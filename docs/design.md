# Conception du plugin `deliver`

## Intention

Poser une issue GitHub dans la colonne « prête » d'un projet GitHub suffit pour qu'une PR prête à fusionner arrive, sans lancer la livraison à la main ni attendre qu'une livraison finisse pour commencer la suivante. Quand une livraison a besoin d'un humain, elle le dit sur l'issue et s'arrête ; elle reprend seule une fois la réponse donnée.

Le plugin est générique : il ne connaît ni l'outillage ni les conventions du dépôt cible. Tout ce qui en dépend passe par `.claude/deliver.json` (voir `README.md`).

## Hors périmètre

- Aucune fusion, jamais : la fusion revient à l'humain.
- Pas d'exécution dans le cloud : la boucle tourne sur la machine qui porte le dépôt. Machine éteinte ou session de la boucle fermée : plus rien ne part, rien ne se perd, la boucle reprend où les colonnes en sont quand on la relance.
- Pas d'issue d'un autre dépôt que celui de la boucle, même si le board en contient.
- Traduction : les textes (skills, commentaires d'issue, messages) sont en français, `language` vaut `fr`.

## À ne pas faire

- Lancer deux fois la même issue en même temps.
- Toucher l'arbre de travail du dépôt principal, que l'utilisateur et ses autres sessions utilisent.
- Reprendre une issue sortie de « besoin d'un humain » sans relire les commentaires : la livraison repart des réponses, pas de son ancienne idée.
- Laisser des worktrees orphelins s'accumuler une fois l'issue terminée.
- Changer un marqueur de commentaire (`<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->`, `<!-- deliver:stopped -->`, `<!-- deliver:e2e -->`, `<!-- deliver:done -->`, `<!-- deliver:questions -->`, et `<!-- deliver:prepared sha=… at=… -->` en tête d'un corps d'issue), le nom du verrou (`auto-deliver.lock`) ou celui du fichier de pause (`deliver.paused`).
- Supprimer, réécrire ou renommer la branche des captures (`deliver-e2e-captures`) : les commentaires de test E2E déjà postés pointent sur ses commits.
- Remplacer la liste des options du champ de statut sans leurs identifiants : la mutation `updateProjectV2Field` remplace toute la liste, et une option renvoyée sans son `id` est recréée, ce qui retire leur statut aux cartes.

## Orchestration

Une session Claude en arrière-plan par issue : `claude --bg -w deliver-<N> -n "deliver #<N>" --permission-mode auto --remote-control "deliver #<N>" "/deliver:manual --auto #<N>"`. C'est une session complète dans son worktree : sous-agents, visible dans `claude agents`, ouvrable à distance. La boucle ne fait que trier et lancer : elle reste légère.

Écartés : les sous-agents de la session de la boucle (un sous-agent ne lance pas de sous-agents, le contexte de la boucle enfle) et l'exécution dans le cloud (pas d'accès à l'outillage local).

## Colonnes du board (seul état durable)

L'état d'une livraison est la valeur du champ de statut (`board.statusField`) de l'issue dans le board. Les colonnes sont désignées par rôle ; leurs noms viennent de la configuration.

| Rôle | Posé par | Sens |
|---|---|---|
| `ready` | l'humain | à livrer |
| `inProgress` | la boucle, au lancement, et `/deliver:manual` à l'entrée | une session travaille dessus |
| `needsHuman` | `/deliver:manual --auto` devant un blocage réel, ou la boucle sur une session bloquée | besoin d'une intervention : questions en commentaire, attente d'une réponse |
| `inReview` | `/deliver:manual`, PR prête | à tester puis fusionner : la session s'arrête, le worktree reste en place, la boucle signale son adresse de test (`reviewUrl`) à chaque passage et relance une retouche sur un conflit ou un commentaire |
| `done` | GitHub à la fusion de la PR ou à la fermeture de l'issue, ou l'humain | terminé : le passage suivant supprime le worktree |

`/deliver:auto` vérifie au démarrage que le board est lisible et que les cinq colonnes existent (`deliver-status --check`). Une colonne se pose par `deliver-status <N> <rôle>`, qui ajoute l'issue au board si elle n'y est pas.

## Tri à chaque passage

Avant tout, même avant de lire la configuration, puis de nouveau une fois le verrou pris, `deliver-tick` sort en une ligne si la boucle est en pause (voir « Arrêt d'urgence »). Sinon, il lit les issues ouvertes du dépôt dans le board et les sessions (`claude agents --json`). Cette liste couvre toute la machine : seules restent les sessions du dépôt, celles dont le `cwd` est dans le même dépôt Git (dépôt principal ou l'un de ses worktrees, où qu'il soit et même par un lien symbolique, mais pas un autre dépôt imbriqué dessous), ou sous le dépôt principal quand ce dossier n'existe plus. Une session sans `cwd` n'appartient à aucun dépôt. Ainsi la boucle d'un dépôt ne rattache, ne compte et n'arrête jamais la session `deliver #N` d'un autre dépôt, qui a pu prendre le même numéro. Le filtre vit dans `sessions_json`, que le ménage partage. Parmi ces sessions, une session compte pour une issue si son `cwd` est dans le worktree `deliver-<N>` ou si elle s'appelle `deliver #N`, qu'elle soit interactive ou en arrière-plan : une livraison lancée à la main n'est jamais doublée.

- `needsHuman` : ignorée (le compte rendu dit « en pause », avec la session s'il y en a une).
- `inProgress` sans worktree `deliver-<N>` ni session : le travail d'un humain, ignoré.
- `inProgress` avec worktree mais sans session : la session est morte (machine redémarrée, plantage). Elle est relancée comme une reprise.
- `inProgress` avec session : rien, sauf si elle est bloquée (voir plus bas).
- `ready` : à lancer, nouvelle livraison si le worktree n'existe pas, reprise sinon, dans la limite du plafond, plus petit numéro d'issue d'abord ; l'issue passe en `inProgress`.
- Une session en pause reste ouverte (`claude agents` la liste, en `blocked` ou `done`) : quand son issue revient en `ready`, si elle tourne en arrière-plan et n'est pas `busy`, la boucle l'arrête et reprend la même conversation (`claude --bg --resume <sessionId>` dans le worktree) au lieu d'en ouvrir une nouvelle ; elle occupe déjà sa place sous le plafond. Une session interactive ou `busy` n'est jamais arrêtée pour une reprise.
- Toute autre colonne : ignorée. Une session en arrière-plan finie (`state: done`) dont l'issue n'est ni `inProgress` ni `ready` est arrêtée (`claude stop`), ce qui libère sa place.

Lecture du board : `gh api graphql --paginate` sur `repositoryOwner(login:)` (organisation ou utilisateur, par le fragment `ProjectV2Owner`), `projectV2(number:)`, `items(query:)` par pages de 100, avec pour chaque élément le numéro et le dépôt de l'issue et la valeur du champ de statut par `fieldValueByName(name: board.statusField)`. Pas de `gh project item-list` : il nomme les champs d'après leur nom en camelCase (`status` pour `Status`), ce qui casse sur un champ personnalisé ou non ASCII. Les filtres restent côté serveur : `is:issue is:open repo:<dépôt>` pour le tri, `is:issue repo:<dépôt> "<champ>":"<colonne done>"` pour le ménage, champ et colonne entre guillemets (la configuration refuse un `"` dans ces noms) ; la colonne est revérifiée ensuite dans la réponse. Une erreur de `gh`, une page sans liste d'éléments ou un propriétaire introuvable font échouer la lecture, et le passage s'arrête sans rien changer.

Plafond : `loop.maxParallel` livraisons actives, c'est-à-dire des worktrees `deliver-*` avec une session, qu'elle vienne de la boucle ou d'une livraison manuelle, plus les sessions du dépôt nommées `deliver #N` ailleurs que dans ces worktrees, une place par numéro d'issue. Une autre session du dépôt principal ne compte pas, ni aucune session d'un autre dépôt.

Retouches après la PR : tant que la PR est ouverte et qu'aucune session ne tourne sur l'issue, chaque passage lit son état de fusion et ses commentaires (`gh pr list --head <branche>`, `gh issue view N --json comments`). Un conflit avec `main`, ou un commentaire d'un humain (`OWNER`, `MEMBER`, `COLLABORATOR`, sans marqueur `<!-- deliver:… -->`) ou une revue autre qu'une approbation sans texte postés après le dernier rapport `<!-- deliver:done -->`, relance la livraison dans son worktree et passe l'issue en `inProgress`. Le dernier rapport sert de repère : la reprise en poste un nouveau, même quand rien ne change, et relit les commentaires juste avant pour n'en perdre aucun. C'est pourquoi la livraison ne poste que des commentaires marqués et ne répond jamais dans les fils de revue. La CI n'est pas surveillée : une CI cassée se signale en commentaire. Remettre l'issue en `ready` relance aussi une reprise. La reprise lit les commentaires de l'issue, la revue et les commentaires de la PR, corrige et pousse sur la même PR (jamais de push forcé, conflits par fusion de la branche principale), puis remet l'issue en `inReview` avec un nouveau rapport.

## Test E2E

Avant la PR (étape 7 de `/deliver:manual`, après la documentation et avant la vérification finale), la livraison essaie sa fonctionnalité comme un utilisateur, dans l'environnement de son worktree : elle peuple la base de cet environnement avec les données qu'il faut pour atteindre chaque critère (par les moyens du projet que disent les conventions, sinon par son code), essaie chaque acceptance criterion (critères déduits de l'issue si elle n'est pas préparée) par le chemin de l'utilisateur, et constate le résultat. Un écart se corrige (test qui le reproduit, puis code), se rejoue, et les corrections passent par une relecture à contexte neuf ; un écart insoluble est un blocage réel (question, ou « Pause » en `--auto`). Le tableau des essais (AC testé, procédure, résultat, conformité) part dans un nouveau commentaire de l'issue marqué `<!-- deliver:e2e -->`, que la boucle ne compte pas comme une demande de retouche ; chaque passage de l'étape en poste un nouveau. Les données restent dans l'environnement du worktree pour les essais de l'humain.

Les données et les essais partent dans un sous-agent à contexte neuf, pour la même raison que la relecture : la session qui a écrit le code s'ancrerait sur ses choix. Elle prend parmi les agents disponibles celui qui se présente comme un agent de test (E2E, recette, QA, acceptance), qui connaît souvent mieux l'outillage d'essai du dépôt, et à défaut `general-purpose` ; l'agent ne touche pas au code, la session corrige les écarts et relance un nouvel agent pour les rejouer.

Une livraison qui change l'interface laisse des captures de preuve, montrées dans une section dépliable du commentaire ; une refacto ou un ajout côté serveur n'en a pas, même essayé par une page : rien de visible n'a changé, la capture ne prouverait rien de plus que le tableau. GitHub n'offre aucune API pour joindre une image à un commentaire : `deliver-captures` les pousse sur une seule branche orpheline de origin, `deliver-e2e-captures` (dossier `issue-<N>/<heure UTC>/`), construite par la plomberie de git dans un index temporaire pour ne toucher ni la branche du travail ni son index, et rend des URLs figées sur le commit (`blob/<sha>/…?raw=true`, affichées aussi dans un dépôt privé pour qui y a accès). La branche n'est jamais fusionnée ni supprimée par le ménage : un ancien commentaire garderait des images cassées. Écartés : commiter les captures sur la branche du travail (elles finiraient dans `main`), une branche par issue (le dépôt se couvrirait de branches), les assets de release.

Placé avant la vérification finale pour que `verify` couvre les corrections qu'il entraîne. Aucune commande de configuration dédiée : les données dépendent du ticket, pas du dépôt, et le moyen de les écrire relève des conventions du dépôt cible ; `commands.e2e` reste la suite automatisée du projet, lancée à la vérification finale.

## Session bloquée

Une session en arrière-plan, pas `busy`, dont la transcription et celles de ses sous-agents n'ont pas bougé depuis `loop.stallMinutes` minutes (attente d'une permission, refus du mode `auto`, fin sans pause ni PR) est arrêtée ; l'issue passe en `needsHuman` et reçoit un commentaire marqué `<!-- deliver:stalled -->` qui dit de la remettre dans la colonne `ready` pour la relancer. La reprise suit ensuite la règle habituelle.

## Arrêt d'urgence

Arrêter la boucle n'arrête pas les sessions déjà lancées, et sortir une issue de la colonne `ready` ne tue pas celle qui y travaille : il faut un moyen sûr de tout couper avant de rendre la boucle autonome. L'interrupteur est un fichier, `<git-common-dir>/deliver.paused`, à côté du verrou : tous les worktrees du dépôt le voient, et il marche quel que soit le lanceur de `deliver-tick` (`/loop`, cron, timer, passage à la main), sans rien changer à ce lanceur. Présent, chaque passage sort aussitôt en le disant, avant même de lire la configuration : une configuration cassée ne masque pas la pause. Il contient l'heure UTC de sa pose (écrite aussi sur un fichier posé par `touch`, dès qu'un arrêt y passe), puis les issues que l'arrêt n'a pas encore pu rendre.

`deliver-stop` (derrière `/deliver:auto stop`) :

1. pose le fichier, en premier, avant tout ce qui peut échouer ;
2. arrête aussitôt les sessions de livraison en arrière-plan du dépôt (celles que voit `sessions_json`, rattachées à une issue comme dans le tri), `busy` comprises ; puis attend le verrou (au plus 60 s, `AUTO_DELIVER_STOP_WAIT`) pour qu'un passage commencé avant la pause finisse, relit les sessions et arrête celles qu'il a lancées. Attendre avant d'arrêter laisserait travailler et pousser les sessions pendant l'attente. Restent ouvertes : une session interactive, où un humain travaille et qui peut être celle qui lance la commande, et une session au repos dont l'issue est déjà en `needsHuman`, qui ne fait rien et que la boucle reprendra avec toute sa conversation (`--resume`) ;
3. pour chaque issue coupée en `inProgress` ou `ready`, et chaque issue en `inProgress` dont le worktree n'a plus aucune session (le premier passage après la reprise la relancerait seule ; son commentaire dit « mise en attente » plutôt que « coupée ») : colonne `needsHuman` et commentaire `<!-- deliver:stopped -->` qui dit de lever la pause puis de remettre l'issue en `ready` ; une issue coupée en plein travail dans une autre colonne garde sa colonne et reçoit le commentaire. Une issue en `inProgress` sans worktree ni session reste celle d'un humain. Une livraison sans session n'est rendue que si la liste des sessions et les colonnes sont sûres (verrou pris, sessions et board relus après l'attente) : sinon un passage encore en cours a pu la relancer ou changer sa colonne, elle est notée d'après la première lecture du board, et une session lancée pendant l'attente est arrêtée, son issue notée ;
4. liste les worktrees `deliver-*`, leur branche et leur PR ouverte : rien n'est supprimé ni poussé.

Board illisible dès la première lecture : la colonne de chaque issue est inconnue, toutes les sessions de livraison en arrière-plan sont arrêtées, celles en pause comprises. Seconde lecture en échec : la première décide encore des sessions en pause gardées et des livraisons sans session.

Ce que l'arrêt ne peut pas régler sûrement est noté dans le fichier de pause, après l'heure, sous le même verrou que ses écritures (`flock` sur le fichier, deux arrêts pouvant tourner ensemble) : `cut <N> <dû>` pour une issue dont la session a été coupée sur une colonne inconnue ou incertaine, dont la session refuse de s'arrêter (ou n'a pas d'identifiant), ou que GitHub a refusé de déplacer ou de commenter ; `lone <N> <dû>` pour une livraison sans session vue sur une liste incertaine, ou pour chaque worktree `deliver-<N>` sans session quand le board n'a pas pu être lu. `<dû>` vaut 1 quand le commentaire est dû quelle que soit la colonne : session coupée en plein travail, ou colonne déjà changée mais commentaire refusé. Le `deliver-stop` suivant qui lit le board, verrou pris et sessions relues, règle chaque `cut` comme au premier balayage (colonne `needsHuman` et commentaire d'une issue coupée si elle était en `inProgress` ou `ready`, commentaire seul si `<dû>`) et chaque `lone` comme une livraison sans session (commentaire seul si `<dû>`, rendue si elle est en `inProgress` avec son worktree, oubliée sinon), puis efface l'entrée, seulement si GitHub a accepté ; une issue dont une session tourne encore (interactive, ou qui refuse de s'arrêter) reste notée. Une entrée d'une issue que cet arrêt a rendue est effacée même si les colonnes sont devenues incertaines ensuite. Une session qui refusait l'arrêt et que le second balayage laisse ouverte (en pause) ou ne voit plus (finie) n'est pas signalée : son issue suit le sort d'une session arrêtée. La fin de la sortie liste toutes les entrées, et le code est 1 tant qu'il en reste. `--resume` lit le fichier sous le même verrou et refuse tant qu'il en reste : lever la pause relancerait ces issues sans commentaire ; `--check` et `deliver-tick` les nomment au lieu de proposer `rm`. Un arrêt qui trouve le fichier sans heure (posé par `touch`) l'y écrit en tête ; un fichier retiré pendant l'arrêt est reposé dès qu'une issue doit y être notée. Écartés : un fichier d'état séparé (deux fichiers à retirer pour reprendre), et rendre ces issues sur une colonne périmée.

Une session dont l'arrêt échoue au premier balayage est réessayée au second ; si elle refuse encore, elle est signalée une fois (« à arrêter à la main ») et son issue notée ; le code de sortie est alors 1, comme pour une colonne ou un commentaire non posés, un board, des sessions ou des PR illisibles, ou un verrou encore tenu après l'attente. « Arrêt incomplet » dit alors quoi faire si la cause persiste : arrêter soi-même les sessions signalées, passer en `needsHuman` celles des issues notées qui sont en `ready` ou `inProgress`, commenter chaque issue notée, puis `rm`. `deliver-stop --check` (code 1 en pause) fait refuser le démarrage à `/deliver:auto` ; `deliver-stop --resume` retire le fichier quand il ne reste rien de noté. Lever la pause revient à l'humain : le hook le refuse aux sessions de livraison, et les permissions proposées n'autorisent que `deliver-stop` et `deliver-stop --check`.

À la reprise, `/deliver:manual` traite `<!-- deliver:stopped -->` comme une reprise, mais pas comme un repère : il relit les commentaires depuis le dernier `pause`, `stalled` ou `done`, pour ne pas perdre les réponses données avant l'arrêt.

Dernier recours : révoquer le jeton `gh` que les sessions utilisent coupe tout leur accès au dépôt, même à une session hors de contrôle. Tant qu'elles partagent celui de l'utilisateur, le révoquer le coupe aussi ; un jeton dédié aux sessions rendrait ce recours ciblé.

Écartés : une colonne « en pause » du board (la boucle durable doit pouvoir être coupée sans réseau ni GitHub), une variable d'environnement (invisible d'un lanceur à l'autre).

## Ménage

À la fin de chaque passage, et seul par `deliver-clean` :

- un worktree `deliver-<N>` dont l'issue est dans la colonne `done` (lecture du board ci-dessus), ou un worktree `deliver-<sujet>` sans numéro d'issue dont la PR est fusionnée ou fermée,
- sans session,
- sans changement non commité,
- sans commit non poussé, sauf si le dernier commit est celui de la PR,

voit `teardown` lancé dans le worktree (chemin en `$1`), puis le worktree et sa branche locale supprimés. Un échec de `teardown` garde le worktree, signalé avec la dernière ligne non vide de sa sortie d'erreur (« gardé <nom> : teardown en échec (<raison>) ») ; une commande absente (code 78) n'empêche pas la suppression, un code 3 rendu par une commande configurée est un échec comme un autre. Un worktree gardé est signalé dans le compte rendu. Chaque passage signale aussi un dossier `.claude/worktrees/deliver-*` absent de `git worktree list` (« orphelin <nom> : à supprimer à la main »), sans y toucher.

`teardown` et `reviewUrl`, lancées par la boucle, lisent la configuration du dépôt principal (`DELIVER_CONFIG` posé sur son `.claude/deliver.json` s'il existe, sauf si `DELIVER_CONFIG` est déjà imposé) : le fichier versionné de la branche d'un worktree peut être plus ancien.

## Verrou

`deliver-tick` et `deliver-clean` prennent un verrou `flock` non bloquant sur `<git-common-dir>/auto-deliver.lock` du dépôt cible : un second passage ou ménage simultané sort aussitôt (« passage déjà en cours »). `deliver-stop` l'attend, au plus 60 s, après un premier arrêt des sessions. Le descripteur du verrou n'est transmis à aucun processus enfant, et les sessions lancées ne reçoivent pas la variable qui signale le verrou tenu.

## Configuration

`.claude/deliver.json` est lu par `jq` depuis la racine du worktree courant si le fichier y est, sinon depuis la racine du dépôt principal ; `DELIVER_CONFIG` l'impose. Les réglages locaux de `.claude/deliver.local.json` (dépôt principal, jamais versionné, `DELIVER_LOCAL_CONFIG` l'impose) remplacent les valeurs de `loop`, et seulement elles : le rythme et le plafond de la boucle dépendent de la machine, pas du dépôt. Les deux fichiers sont validés chacun de leur côté, puis fusionnés. `deliver-config show` (derrière `/deliver:config`) liste chaque valeur effective avec son origine : `dépôt`, `local`, `défaut`, ou `AUTO_DELIVER_MAX` / `AUTO_DELIVER_STALL_MINUTES`, que `deliver-tick` lit avant la configuration. `deliver-config check` valide le fichier (règles et défauts dans `README.md`) ; tous les exécutables qui lisent le board le valident d'abord et renvoient vers `/deliver:setup` en cas d'erreur.

Les commandes du projet passent par `deliver-run`, lancé à la racine du worktree courant, avec `DELIVER_ROOT` et `DELIVER_WORKTREE` exportés ; une commande facultative absente rend le code 78 (EX_CONFIG, choisi pour ne pas se confondre avec le code d'une commande configurée), que les skills et `deliver-clean` comprennent comme « rien à faire ».

## `/deliver:setup`

1. `gh auth status` et scope `project` (sinon `gh auth refresh -s project`).
2. Board : `deliver-board projects <propriétaire>` liste les projets ; choix ou création (`deliver-board create <propriétaire> <titre> <dépôt>`, qui lie le projet au dépôt) ; `deliver-board field <propriétaire> <numéro> [<champ>]` lit les options du champ de statut.
3. Rôles : chaque rôle associé à une colonne existante, ou à créer par `deliver-board add-options`, qui renvoie toutes les options existantes avec leur `id`, leur couleur et leur description, plus les nouvelles.
4. Commandes, conventions, préfixes de branche : détectés ou demandés, valeurs actuelles en défaut.
5. Écriture du fichier après accord sur le diff affiché, puis `deliver-config check` et `deliver-status --check`.
6. Réglages locaux de la boucle, s'ils diffèrent des valeurs partagées : `.claude/deliver.local.json` écrit après accord, et sa ligne proposée au `.gitignore` s'il n'est pas ignoré.
7. Permissions et refus proposés pour `.claude/settings.json`, écrits après accord.

## `/deliver:prepare`

Pour qu'une issue posée en « prête » se livre sans pause ni question en cours de route, `/deliver:prepare #N` réécrit son corps en ticket : marqueur `<!-- deliver:prepared sha=<empreinte> at=<horodatage> -->` (empreinte du corps écrit, sans espaces de fin ni lignes vides, et heure du passage prise par `date -u` avant la lecture des commentaires), ligne d'état (prête ou questions en attente, taille estimée S, M ou L), Contexte (besoin, existant avec `chemin:ligne`, hors périmètre, hypothèses), Proposition fonctionnelle et technique, Acceptance criteria à cocher, et la demande d'origine conservée telle quelle dans un bloc replié.

Une inconnue dont une réponse se défend devient une hypothèse écrite dans le ticket ; une inconnue sans réponse défendable part dans un commentaire `<!-- deliver:questions -->` aux questions lettrées. On relance la commande après les réponses : une empreinte différente signale une modification humaine du corps, qui compte comme une réponse ; les réponses sont les commentaires `OWNER`, `MEMBER` ou `COLLABORATOR`, sans marqueur `<!-- deliver:… -->`, postés après l'heure du marqueur. Même empreinte et aucune réponse : rien n'est réécrit ni reposté. Elle refuse une issue fermée, dont la livraison a commencé (worktree `deliver-<N>`) ou dans la colonne `ready` ou `inProgress` (`deliver-status --get`), que la boucle prendrait pendant la préparation avec l'ancien corps, et refait ce contrôle juste avant d'écrire.

Lecture seule du dépôt, sans worktree ni branche ; le board n'est pas touché, car passer l'issue en `ready` lancerait la livraison. `/deliver:manual` part du ticket préparé au cadrage, essaie chaque acceptance criterion au test E2E et les reprend dans le « Test plan » de la PR, sans cocher le corps de l'issue.

Écartée : une colonne « à préparer » traitée par `deliver-tick`, plus automatique, mais qui touchait la configuration, `/deliver:setup`, la boucle et leurs tests.

## Hook

`hooks/guard.sh` (PreToolUse, Bash) ne s'applique que si la racine Git du `cwd` de l'appel est un worktree `…/.claude/worktrees/deliver-*`. Il y refuse (code 2) le push forcé, miroir ou qui supprime une branche distante (toute grappe d'options courtes qui contient `f` ou `d`, `--force*`, `--mirror`, `--delete`, `--prune` et leurs abréviations, refspec `+…` ou `:…`), `git reset --hard` (et `--h`, `--ha`, `--har`), `git clean -f` (grappe qui contient `f`, `--force` et ses abréviations) et `gh pr merge`, options entre `pr` et `merge` comprises (`gh pr --repo a/b merge 5`), et la levée de la pause d'un arrêt d'urgence (`deliver-stop --resume`, `rm` d'un chemin qui nomme `deliver.paused`). Hors d'un tel worktree, rien n'est bloqué.

## Tests

Shell seulement, sans dépendance ajoutée : `gh` et `claude` doublés par un script sur le `PATH` (sortie et code de sortie par clé de sous-commande, séquences d'appels, corps lu sur l'entrée standard), git réel dans un dépôt jetable. Un test vérifie qu'aucun fichier du plugin ne nomme le dépôt d'origine ni son outillage. Seule exception : le `README.md` peut citer le dépôt qui héberge le plugin, en référence entière (`<propriétaire>/deliver`, sans suffixe), pour que ses commandes d'installation se copient telles quelles ; toute autre mention reste interdite, dans le README comme ailleurs.
