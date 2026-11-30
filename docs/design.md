# Conception du plugin `deliver`

## Intention

Poser un ticket dans la colonne « prête » d'un board suffit pour qu'une PR prête à fusionner arrive, sans lancer la livraison à la main ni attendre qu'une livraison finisse pour commencer la suivante. Le ticket est une issue GitHub dans un projet GitHub, ou un ticket JIRA dans un board JIRA (`tracker`) ; la PR est toujours sur GitHub. Quand une livraison a besoin d'un humain, elle le dit sur le ticket et s'arrête ; elle reprend seule une fois la réponse donnée.

Le plugin est générique : il ne connaît ni l'outillage ni les conventions du dépôt cible. Tout ce qui en dépend passe par `.claude/deliver.json` (voir `README.md`).

## Hors périmètre

- Aucune fusion, jamais : la fusion revient à l'humain.
- Pas de passage en `done` par le plugin : sur GitHub, la fusion de la PR ou la fermeture de l'issue le pose ; sur JIRA, l'humain ou une automatisation JIRA.
- Les PR restent sur GitHub : le dépôt de code est toujours un dépôt GitHub, seul le suivi des tickets change de système.
- JIRA : aucune création de board, de colonne ou de statut. Le setup lit le board et ses colonnes ; ce qui manque se crée dans JIRA.
- Pas de conversion Markdown vers le format de JIRA : les commentaires partent en texte brut (API v2), lisibles tels quels.
- Pas d'exécution dans le cloud : la boucle tourne sur la machine qui porte le dépôt. Machine éteinte ou session de la boucle fermée : plus rien ne part, rien ne se perd, la boucle reprend où les colonnes en sont quand on la relance.
- Pas de ticket hors du dépôt de la boucle (GitHub) ou du projet `board.project` (JIRA), même si le board en contient.
- Traduction : les textes (skills, commentaires de ticket, messages) sont en français, `language` vaut `fr`.

## À ne pas faire

- Lancer deux fois le même ticket en même temps.
- Toucher l'arbre de travail du dépôt principal, que l'utilisateur et ses autres sessions utilisent.
- Reprendre un ticket sorti de « besoin d'un humain » sans relire les commentaires : la livraison repart des réponses, pas de son ancienne idée.
- Laisser des worktrees orphelins s'accumuler une fois le ticket terminé.
- Changer un marqueur de commentaire (`<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->`, `<!-- deliver:done -->`) ou le nom du verrou (`auto-deliver.lock`).
- Remplacer la liste des options du champ de statut sans leurs identifiants : la mutation `updateProjectV2Field` remplace toute la liste, et une option renvoyée sans son `id` est recréée, ce qui retire leur statut aux cartes.

## Identifiant d'un ticket

`<id>` est le numéro de l'issue GitHub (`68`) ou la clé du ticket JIRA (`PROJ-12`, motif `^[A-Z][A-Z0-9_]*-[0-9]+$`) ; `<réf>` est sa forme écrite (`#68`, `PROJ-12`). Partout où un ticket se nomme : worktree `deliver-<id>`, session `deliver <réf>`, commande `/deliver:manual --auto <réf>`. Un worktree `deliver-<nom>` dont le nom n'est pas un identifiant du système configuré est une livraison sans ticket.

## Orchestration

Une session Claude en arrière-plan par ticket : `claude --bg -w deliver-<id> -n "deliver <réf>" --permission-mode auto --remote-control "deliver <réf>" "/deliver:manual --auto <réf>"`. C'est une session complète dans son worktree : sous-agents, visible dans `claude agents`, ouvrable à distance. La boucle ne fait que trier et lancer : elle reste légère.

Écartés : les sous-agents de la session de la boucle (un sous-agent ne lance pas de sous-agents, le contexte de la boucle enfle) et l'exécution dans le cloud (pas d'accès à l'outillage local).

## Colonnes du board (seul état durable)

L'état d'une livraison est la colonne du ticket. GitHub : la valeur du champ de statut (`board.statusField`) de l'issue dans le projet. JIRA : le statut du ticket, affiché dans une colonne du board ; poser une colonne, c'est faire la transition vers ce statut. Les colonnes sont désignées par rôle ; leurs noms viennent de la configuration.

| Rôle | Posé par | Sens |
|---|---|---|
| `ready` | l'humain | à livrer |
| `inProgress` | la boucle, au lancement, et `/deliver:manual` à l'entrée | une session travaille dessus |
| `needsHuman` | `/deliver:manual --auto` devant un blocage réel, ou la boucle sur une session bloquée | besoin d'une intervention : questions en commentaire, attente d'une réponse |
| `inReview` | `/deliver:manual`, PR prête | à tester puis fusionner : la session s'arrête, le worktree reste en place, la boucle signale son adresse de test (`reviewUrl`) à chaque passage |
| `done` | GitHub : à la fusion de la PR ou à la fermeture de l'issue, ou l'humain. JIRA : l'humain ou une automatisation JIRA, pas la fusion de la PR | terminé : le passage suivant supprime le worktree |

`/deliver:auto` vérifie au démarrage que le board est lisible et que les cinq colonnes existent (`deliver-status --check` ; JIRA : configuration du board par `GET /rest/agile/1.0/board/<id>/configuration`, les cinq statuts parmi ceux de ses colonnes, noms par `GET /rest/api/2/status`). Une colonne se pose par `deliver-status <id> <rôle>`. GitHub : l'issue s'ajoute au board si elle n'y est pas. JIRA : `GET /rest/api/2/issue/<clé>/transitions`, la transition dont `to.name` est la colonne, puis `POST` ; aucune transition mais le ticket y est déjà : succès ; sinon échec.

## Tri à chaque passage

`deliver-tick` lit les tickets ouverts du board et les sessions (`claude agents --json`). Une session compte pour un ticket si son `cwd` est dans le worktree `deliver-<id>` ou si elle s'appelle `deliver <réf>` avec un identifiant du système configuré (`deliver #68`, `deliver PROJ-12` ; `deliver docs` ne compte pas), qu'elle soit interactive ou en arrière-plan : une livraison lancée à la main n'est jamais doublée.

- `needsHuman` : ignoré (le compte rendu dit « en pause », avec la session s'il y en a une).
- `inProgress` sans worktree `deliver-<id>` ni session : le travail d'un humain, ignoré.
- `inProgress` avec worktree mais sans session : la session est morte (machine redémarrée, plantage). Elle est relancée comme une reprise.
- `inProgress` avec session : rien, sauf si elle est bloquée (voir plus bas).
- `ready` : à lancer, nouvelle livraison si le worktree n'existe pas, reprise sinon, dans la limite du plafond, plus petit numéro d'abord (identifiants triés par `sort -V` : `PROJ-9` avant `PROJ-10`) ; le ticket passe en `inProgress`.
- Une session en pause reste ouverte (`claude agents` la liste, en `blocked` ou `done`) : quand son ticket revient en `ready`, si elle tourne en arrière-plan et n'est pas `busy`, la boucle l'arrête et reprend la même conversation (`claude --bg --resume <sessionId>` dans le worktree) au lieu d'en ouvrir une nouvelle ; elle occupe déjà sa place sous le plafond. Une session interactive ou `busy` n'est jamais arrêtée pour une reprise.
- Toute autre colonne : ignorée. Une session en arrière-plan finie (`state: done`) dont le ticket n'est ni `inProgress` ni `ready` est arrêtée (`claude stop`), ce qui libère sa place.

Assignee : avec `assignee`, une nouvelle livraison (ticket `ready` sans worktree ni session) ne part que pour un ticket de cette personne (`@me` : le compte connecté). Le passage lit tous les tickets, puis, à part, ceux de l'assignee : une livraison déjà commencée continue (pause, reprise, revue, ménage) même si son ticket change d'assignee, par exemple quand l'humain se l'attribue pour répondre.

Lecture du board GitHub : `gh api graphql --paginate` sur `repositoryOwner(login:)` (organisation ou utilisateur, par le fragment `ProjectV2Owner`), `projectV2(number:)`, `items(query:)` par pages de 100, avec pour chaque élément le numéro et le dépôt de l'issue et la valeur du champ de statut par `fieldValueByName(name: board.statusField)`. Pas de `gh project item-list` : il nomme les champs d'après leur nom en camelCase (`status` pour `Status`), ce qui casse sur un champ personnalisé ou non ASCII. Les filtres restent côté serveur : `is:issue is:open repo:<dépôt>` pour le tri (et la même lecture avec `assignee:<login>` pour les lancements), `is:issue repo:<dépôt> "<champ>":"<colonne done>"` pour le ménage, champ et colonne entre guillemets (la configuration refuse un `"` dans ces noms) ; la colonne est revérifiée ensuite dans la réponse. Une erreur de `gh`, une page sans liste d'éléments ou un propriétaire introuvable font échouer la lecture, et le passage s'arrête sans rien changer.

Lecture du board JIRA : `GET /rest/agile/1.0/board/<id>/issue`, paginé par `startAt`, avec la JQL `project = "<clé>" AND status in (<ready>, <inProgress>, <needsHuman>, <inReview>)` pour le tri (et la même avec `AND assignee = "<accountId>"`, ou `currentUser()` pour `@me`, pour les lancements), et `project = "<clé>" AND status = "<done>"` pour le ménage. Les pages se rassemblent par l'entrée standard de `jq`, jamais en argument : un gros projet dépasserait la taille permise d'un argument. Tous les appels passent par `jira_api <méthode> <chemin>` (corps JSON sur l'entrée), sur `curl -sS --fail-with-body`. Une erreur HTTP, une réponse non JSON ou une clé attendue absente font échouer la lecture, et le passage s'arrête sans rien changer.

Commentaires JIRA : le marqueur d'un commentaire (`<!-- deliver:… -->`) voyage dans une propriété du commentaire (`deliver`, valeur `{"marker": "<nom>"}`), pas dans son texte, que le format wiki de JIRA peut altérer (`--` en tiret, par exemple) ; la lecture (`expand=properties`) le remet en tête du corps, si bien que les skills et `deliver-progress` le voient comme sur GitHub. Un commentaire compte comme réponse (`trusted`) si son auteur a la permission `TRANSITION_ISSUES` sur le projet (`GET /rest/api/2/user/permission/search`, par `accountId` avec JIRA Cloud, `username` avec JIRA Data Center), celle qu'il faut pour remettre le ticket en `ready` ; une erreur vaut « non fiable ».

Plafond : `loop.maxParallel` livraisons actives, c'est-à-dire des worktrees `deliver-*` avec une session, qu'elle vienne de la boucle ou d'une livraison manuelle. Le dépôt principal ne compte pas.

Retouches après la PR : l'humain signale ce qu'il faut reprendre en commentaire (ticket ou PR) et remet le ticket en `ready`. La reprise lit les commentaires du ticket, la revue et les commentaires de la PR, corrige et pousse sur la même PR (jamais de push forcé, conflits par fusion de la branche principale), puis remet le ticket en `inReview` avec un nouveau rapport.

## Session bloquée

Une session en arrière-plan, pas `busy`, dont la transcription et celles de ses sous-agents n'ont pas bougé depuis `loop.stallMinutes` minutes (attente d'une permission, refus du mode `auto`, fin sans pause ni PR) est arrêtée ; le ticket passe en `needsHuman` et reçoit un commentaire marqué `<!-- deliver:stalled -->` qui dit de le remettre dans la colonne `ready` pour le relancer. La reprise suit ensuite la règle habituelle.

## Ménage

À la fin de chaque passage, et seul par `deliver-clean` :

- un worktree `deliver-<id>` dont le ticket est dans la colonne `done` (lecture du board ci-dessus, sans filtre d'assignee), ou un worktree `deliver-<sujet>` sans identifiant de ticket dont la PR est fusionnée ou fermée,
- sans session,
- sans changement non commité,
- sans commit non poussé, sauf si le dernier commit est celui de la PR,

voit `teardown` lancé dans le worktree (chemin en `$1`), puis le worktree et sa branche locale supprimés. Un échec de `teardown` garde le worktree, signalé avec la dernière ligne non vide de sa sortie d'erreur (« gardé <nom> : teardown en échec (<raison>) ») ; une commande absente (code 78) n'empêche pas la suppression, un code 3 rendu par une commande configurée est un échec comme un autre. Un worktree gardé est signalé dans le compte rendu. Chaque passage signale aussi un dossier `.claude/worktrees/deliver-*` absent de `git worktree list` (« orphelin <nom> : à supprimer à la main »), sans y toucher.

`teardown` et `reviewUrl`, lancées par la boucle, lisent la configuration du dépôt principal (`DELIVER_CONFIG` posé sur son `.claude/deliver.json` s'il existe, sauf si `DELIVER_CONFIG` est déjà imposé) : le fichier versionné de la branche d'un worktree peut être plus ancien.

## Verrou

`deliver-tick` et `deliver-clean` prennent un verrou `flock` non bloquant sur `<git-common-dir>/auto-deliver.lock` du dépôt cible : un second passage ou ménage simultané sort aussitôt (« passage déjà en cours »). Le descripteur du verrou n'est transmis à aucun processus enfant, et les sessions lancées ne reçoivent pas la variable qui signale le verrou tenu.

## Configuration

`.claude/deliver.json` est lu par `jq` depuis la racine du worktree courant si le fichier y est, sinon depuis la racine du dépôt principal ; `DELIVER_CONFIG` l'impose. `deliver-config check` valide le fichier (règles et défauts dans `README.md`) ; tous les exécutables qui lisent le board le valident d'abord et renvoient vers `/deliver:setup` en cas d'erreur.

Identifiants JIRA dans l'environnement, jamais dans le fichier versionné : `JIRA_API_TOKEN` (obligatoire) ; `JIRA_EMAIL` présent, authentification de base `email:jeton` (JIRA Cloud), absent, jeton personnel en `Authorization: Bearer` (JIRA Data Center). Le jeton passe à `curl` par un fichier de configuration lu sur un descripteur (`-K <(…)`), jamais en argument visible. Le site vient de `board.site`, ou de l'argument `<site>` des aides du setup, qui tournent avant toute configuration. La recherche de comptes passe par `query` avec JIRA Cloud (`JIRA_EMAIL` présent) et par `username` avec JIRA Data Center, dont le nom de compte tient lieu d'`accountId`.

Les commandes du projet passent par `deliver-run`, lancé à la racine du worktree courant, avec `DELIVER_ROOT` et `DELIVER_WORKTREE` exportés ; une commande facultative absente rend le code 78 (EX_CONFIG, choisi pour ne pas se confondre avec le code d'une commande configurée), que les skills et `deliver-clean` comprennent comme « rien à faire ».

## `/deliver:setup`

1. Système de tickets : GitHub (recommandé) ou JIRA ; rejoué, la valeur actuelle de `tracker`.
2. `gh auth status` (les PR sont sur GitHub) ; avec GitHub, scope `project` (sinon `gh auth refresh -s project`).
3. Board. GitHub : `deliver-board projects <propriétaire>` liste les projets ; choix ou création (`deliver-board create <propriétaire> <titre> <dépôt>`, qui lie le projet au dépôt) ; `deliver-board field <propriétaire> <numéro> [<champ>]` lit les options du champ de statut. JIRA : site, présence de `JIRA_API_TOKEN` (sinon arrêt, avec la façon de l'exporter), clé du projet, choix du board (`deliver-board jira-boards <site> <projet>`), colonnes et leurs statuts (`deliver-board jira-columns <site> <board>`).
4. Rôles : chaque rôle associé à une colonne existante. GitHub : ou à créer par `deliver-board add-options`, qui renvoie toutes les options existantes avec leur `id`, leur couleur et leur description, plus les nouvelles. JIRA : un statut des colonnes du board ; un statut manquant se crée dans JIRA.
5. Assignee : tout le monde (clé absente), `@me`, ou une personne (login GitHub ; JIRA : `accountId` trouvé par `deliver-board jira-users <site> <recherche>`).
6. Commandes, conventions, préfixes de branche : détectés ou demandés, valeurs actuelles en défaut.
7. Écriture du fichier après accord sur le diff affiché, puis `deliver-config check` et `deliver-status --check`.
8. Permissions et refus proposés pour `.claude/settings.json`, écrits après accord.

## Hook

`hooks/guard.sh` (PreToolUse, Bash) ne s'applique que si la racine Git du `cwd` de l'appel est un worktree `…/.claude/worktrees/deliver-*`. Il y refuse (code 2) le push forcé, miroir ou qui supprime une branche distante (toute grappe d'options courtes qui contient `f` ou `d`, `--force*`, `--mirror`, `--delete`, `--prune` et leurs abréviations, refspec `+…` ou `:…`), `git reset --hard` (et `--h`, `--ha`, `--har`), `git clean -f` (grappe qui contient `f`, `--force` et ses abréviations) et `gh pr merge`, options entre `pr` et `merge` comprises (`gh pr --repo a/b merge 5`). Hors d'un tel worktree, rien n'est bloqué.

## Tests

Shell seulement, sans dépendance ajoutée : `gh`, `claude` et `curl` doublés par un script sur le `PATH` (sortie et code de sortie par clé de sous-commande, séquences d'appels, corps lu sur l'entrée standard), git réel dans un dépôt jetable. La clé de `curl` est `curl.<méthode>.<chemin>`, le chemin de l'URL sans le site ni la requête, `/` remplacé par `-` (`curl.GET.rest-agile-1.0-board-12-issue`) ; le corps lu sur l'entrée (`--data-binary @-`) est journalisé comme `--input -`. Un test vérifie qu'aucun fichier du plugin ne nomme le dépôt d'origine ni son outillage. Seule exception : le `README.md` peut citer le dépôt qui héberge le plugin, en référence entière (`<propriétaire>/deliver`, sans suffixe), pour que ses commandes d'installation se copient telles quelles ; toute autre mention reste interdite, dans le README comme ailleurs.
