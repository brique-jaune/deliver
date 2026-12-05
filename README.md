# deliver

Plugin Claude Code qui mène une issue GitHub jusqu'à une PR prête à fusionner, à la main ou en boucle. La boucle suit un projet GitHub (board) : chaque issue posée dans la colonne « prête » est livrée dans son propre worktree, par une session Claude en arrière-plan, plusieurs à la fois. Tout ce qui dépend du dépôt cible (board, noms des colonnes, commandes d'installation, de vérification, de nettoyage, conventions) vit dans un fichier versionné du dépôt cible, `.claude/deliver.json`. Le plugin ne fusionne jamais une PR.

## Installation

Dans le `.claude/settings.json` du dépôt cible :

```json
{
  "extraKnownMarketplaces": {
    "deliver": {
      "source": { "source": "github", "repo": "brique-jaune/deliver" }
    }
  },
  "enabledPlugins": {
    "deliver@deliver": true
  }
}
```

Et, sur la machine qui fait tourner la boucle, installer aussi le plugin au niveau de l'utilisateur, dans Claude Code (`/plugin install deliver@deliver`, portée « user ») ou en ligne de commande :

```
claude plugin marketplace add brique-jaune/deliver --scope user
claude plugin install deliver@deliver --scope user
```

L'installation au niveau de l'utilisateur rend `/deliver:manual` connu de toute session, quel que soit le `.claude/settings.json` de la branche où elle s'ouvre. Sans elle, une session lancée ou reprise dans un worktree dont la branche n'active pas encore le plugin (partie de la branche par défaut avant sa configuration) ne connaît pas `/deliver:manual`.

Prérequis sur la machine : `bash`, `git`, `jq`, `flock`, `gh` (connecté, avec le scope `project` : `gh auth refresh -s project`) et `claude`. Le dépôt `brique-jaune/deliver` est privé : `git` doit pouvoir le cloner sur chaque machine qui ajoute la marketplace, y compris par le `.claude/settings.json` du dépôt cible (clé SSH, ou `gh auth login` puis `gh auth setup-git` ; une variable `GITHUB_TOKEN` seule ne suffit pas), sinon l'ajout de la marketplace échoue.

### Migration depuis des skills locales

Un dépôt qui livrait déjà par des skills locales (`/deliver`, `/auto-deliver` dans `.claude/skills/`) peut avoir des livraisons en cours, dans des worktrees dont la branche précède l'adoption du plugin : leur `.claude/settings.json` n'active pas le plugin, et la boucle y reprend les sessions par `/deliver:manual --auto #N`. Avant de lancer `/deliver:auto`, au choix :

- installer le plugin au niveau de l'utilisateur (ci-dessus), ce qui suffit ;
- ou fusionner la branche par défaut dans chaque branche de livraison en cours (`git merge origin/main` dans le worktree, puis push), pour qu'elle active le plugin.

Sinon, la session reprise ne trouve pas la commande et s'arrête ; la boucle la signale bloquée au bout de `loop.stallMinutes`.

## Commandes

- `/deliver:setup` : configure le dépôt courant (board, rôle de chaque colonne, commandes du projet, conventions, permissions). Interactif, rejouable : chaque question propose la valeur actuelle, rien n'est écrit sans accord.
- `/deliver:config` : affiche la configuration effective du dépôt courant, une ligne par valeur avec son origine (`dépôt`, `local`, `défaut`, ou `AUTO_DELIVER_MAX` / `AUTO_DELIVER_STALL_MINUTES`). Lecture seule.
- `/deliver:prepare <#issue>` : réécrit l'issue en ticket prêt à livrer (Contexte, Proposition fonctionnelle et technique, Acceptance criteria à cocher) et pose dans un commentaire de l'issue (`<!-- deliver:questions -->`) les questions dont seul l'humain a la réponse ; à relancer après les réponses, qu'il intègre au ticket. Lecture seule du dépôt, ne touche pas au board et refuse une issue « prête » ou « en cours », que la boucle prendrait pendant la préparation : passer l'issue dans la colonne « prête » reste un geste humain. Interactif : `gh issue edit` demande l'autorisation, il n'a pas d'entrée dans les permissions ci-dessous.
- `/deliver:manual [--auto] <#issue | demande>` : livre une issue ou une demande jusqu'à la PR, dans un worktree `.claude/worktrees/deliver-<N>`. Avant la PR, un test E2E, confié à un agent de test s'il y en a un parmi les agents disponibles (sinon `general-purpose`), peuple la base de l'environnement du worktree avec les données que demande la fonctionnalité, essaie chaque acceptance criterion comme un utilisateur, corrige les écarts et poste le tableau des essais (critère, procédure, résultat, conformité) dans un commentaire de l'issue (`<!-- deliver:e2e -->`), avec, si la livraison change l'interface, les captures qui le prouvent dans une section dépliable (aucune pour une refacto ou un ajout côté serveur) ; un écart insoluble passe par un humain. Avec `--auto` (lancé par la boucle), aucune validation n'est demandée ; seul un blocage réel passe par l'issue, qui passe dans la colonne « besoin d'un humain ».
- `/deliver:auto [tick | stop | resume]` : vérifie les prérequis, la configuration et le board, fait un premier passage puis lance `/loop <loop.interval> /deliver:auto tick`. Chaque passage lance `deliver-tick`. Refuse de démarrer tant qu'un arrêt d'urgence est en cours. `stop` est l'arrêt d'urgence, `resume` le lève (voir « Arrêt d'urgence »).

Toutes, sauf `/deliver:setup`, refusent de démarrer sans configuration valide et renvoient vers `/deliver:setup`.

## Arrêt d'urgence

Arrêter la boucle (fermer sa session, supprimer sa tâche planifiée) n'arrête pas les livraisons déjà lancées : elles continuent, poussent et ouvrent leur PR. Une seule commande coupe tout : `/deliver:auto stop`, qui lance `deliver-stop`.

1. Il pose le fichier de pause `<git-common-dir>/deliver.paused` (`.git/deliver.paused` du dépôt principal), qui contient l'heure de la pose, puis les issues que l'arrêt n'a pas encore pu rendre (voir plus bas). Tant qu'il existe, chaque passage de `deliver-tick` sort aussitôt en une ligne (« boucle en pause depuis … »), sans lancer, reprendre ni arrêter de session, ni faire le ménage, quel que soit son lanceur (`/loop`, cron, timer, passage à la main), même avec une configuration invalide. `touch` coupe ; `rm` reprend, sans rien vérifier.
2. Il arrête (`claude stop`) toutes les sessions de livraison en arrière-plan de ce dépôt (celles d'une livraison : `cwd` dans un worktree `deliver-*`, ou nom `deliver #…` ; une autre session du dépôt n'est pas touchée), `busy` comprises : une première fois aussitôt, une seconde fois après avoir attendu (au plus une minute) la fin d'un passage en cours, qui a pu en lancer une. Une session d'un autre dépôt n'est jamais touchée. Restent ouvertes, et signalées : une session interactive (un humain y travaille, et ce peut être celle qui lance la commande) et une session au repos dont l'issue est déjà dans la colonne « besoin d'un humain » (elle ne fait rien, et sa reprise gardera sa conversation), d'après la dernière lecture réussie du board ; si le board ne peut pas être lu, la colonne est inconnue et elle est arrêtée aussi. Une session dont l'arrêt échoue au premier balayage est réessayée au second ; si elle refuse encore, elle est signalée (« à arrêter à la main (claude stop <id>) ») et son issue notée.
3. Il remet dans la colonne « besoin d'un humain » chaque issue coupée qui était « en cours » ou « prête », avec un commentaire `<!-- deliver:stopped -->` qui dit comment la relancer. Il y met aussi, en attente, chaque issue « en cours » dont le worktree `deliver-<N>` n'a plus de session (le premier passage après la reprise la relancerait seul), avec le même repère `<!-- deliver:stopped -->`, dans un commentaire qui dit qu'elle a été mise en attente ; mais seulement si la liste des sessions et les colonnes, relues après l'attente, sont sûres : sinon (passage qui tient encore le verrou après l'attente, seconde lecture des sessions ou du board en échec), elles sont notées (voir plus bas). Une issue coupée en plein travail dans une autre colonne garde sa colonne et reçoit le commentaire.
4. Il liste ce qui reste en place : chaque worktree `deliver-*`, sa branche et sa PR ouverte. Rien n'est supprimé, rien n'est poussé.

Ce que l'arrêt ne peut pas régler sûrement sur le moment est noté dans le fichier de pause, après l'heure : une issue dont la session a été coupée alors que sa colonne était inconnue (board illisible) ou incertaine (verrou encore tenu, seconde lecture du board en échec), ou dont la session refuse de s'arrêter, ou que GitHub a refusé de déplacer ou de commenter (`cut <N> <dû>`) ; une livraison sans session vue quand la liste des sessions ou les colonnes sont incertaines, et, board illisible, chaque worktree `deliver-<N>` sans session (`lone <N> <dû>`). `<dû>` vaut 1 quand le commentaire est dû quelle que soit la colonne : session coupée en plein travail, ou colonne changée mais commentaire refusé. Le `deliver-stop` suivant qui lit le board, verrou pris et sessions relues, règle chacune comme au premier balayage, puis l'efface une fois GitHub d'accord ; une issue dont une session tourne encore reste notée, et une livraison notée dont le worktree a disparu est laissée à l'humain. La fin de la sortie liste toutes les issues notées, `deliver-stop --check` et `deliver-tick` les nomment, et `/deliver:auto resume` refuse de lever la pause tant qu'il en reste : la reprise les relancerait sans commentaire.

Code de sortie 1 si une session n'a pas pu être arrêtée (« à arrêter à la main (claude stop <id>) »), si une colonne ou un commentaire n'a pas pu être posé, si le board, les sessions ou les PR n'ont pas pu être lus (board illisible dès la première lecture : aucune colonne n'est changée ni aucun commentaire posté), si la configuration est invalide, si un passage tenait encore le verrou après l'attente (`AUTO_DELIVER_STOP_WAIT`, 60 s par défaut), ou s'il reste des issues notées : la sortie le dit (« Arrêt incomplet ») ; il faut régler la cause et relancer `deliver-stop` jusqu'au code 0. Si elle persiste : arrêter soi-même les sessions signalées, passer en « besoin d'un humain » celles des issues de la liste finale qui sont « prêtes » ou « en cours », commenter chacune (coupée par l'arrêt d'urgence, et comment la relancer), puis retirer la pause par `rm`. Une pause posée par `touch` reçoit son heure au premier arrêt. La pause reste posée dans tous les cas.

Reprise : `/deliver:auto resume` (`deliver-stop --resume`, qui refuse tant que des issues sont notées) ou `rm` du fichier. Au passage suivant, les issues « prêtes » partent, et une PR en revue qui a un conflit ou un nouveau commentaire relance sa retouche. Les issues coupées ou mises en attente restent dans la colonne « besoin d'un humain » : les remettre en « prête » relance leur livraison, qui reprend dans son worktree en relisant ses commits et les commentaires de l'issue, y compris ceux d'avant l'arrêt. Relancer `/deliver:auto` si la boucle ne tourne plus. Lever la pause revient à l'humain : le hook la refuse aux sessions de livraison.

Dernier recours, si une session échappe à tout (arrêt en échec, processus hors de contrôle) : révoquer le jeton `gh` qu'elle utilise coupe tout son accès au dépôt (push, PR, commentaires). Tant que les sessions partagent le jeton de l'utilisateur (`gh auth token`), le révoquer coupe aussi l'utilisateur, sur toutes ses machines : révoquer le jeton sur GitHub (Settings › Applications pour le jeton de `gh`, ou Settings › Developer settings pour un jeton personnel), puis `gh auth login` pour en créer un neuf. Un jeton dédié aux sessions rendrait ce recours ciblé.

## Configuration : `.claude/deliver.json`

Lue depuis la racine du worktree courant si le fichier y est, sinon depuis la racine du dépôt principal. La variable `DELIVER_CONFIG` impose un autre fichier.

```json
{
  "board": { "owner": "mon-org", "number": 12, "statusField": "Status" },
  "statuses": {
    "ready": "Ready",
    "inProgress": "In progress",
    "needsHuman": "Needs human",
    "inReview": "In review",
    "done": "Done"
  },
  "loop": { "interval": "5m", "maxParallel": 2, "stallMinutes": 45 },
  "commands": {
    "worktreeSetup": "make setup",
    "resume": "make start",
    "stop": "make stop",
    "verify": "make test",
    "e2e": "make e2e",
    "testUrls": "\"$DELIVER_ROOT/scripts/test-urls.sh\" \"$@\"",
    "reviewUrl": "\"$DELIVER_ROOT/scripts/review-url.sh\"",
    "teardown": "\"$DELIVER_ROOT/scripts/teardown.sh\" \"$1\""
  },
  "conventions": ["CLAUDE.md", "docs/conventions/"],
  "taskWorktreeLinks": ["node_modules"],
  "branchPrefixes": ["feat", "fix", "chore", "docs", "refactor"],
  "language": "fr"
}
```

| Clé | Obligatoire | Défaut | Rôle |
|---|---|---|---|
| `board.owner` | oui | | propriétaire du projet GitHub (utilisateur ou organisation) |
| `board.number` | oui | | numéro du projet, entier positif |
| `board.statusField` | non | `Status` | champ à choix unique qui porte l'état d'une issue |
| `statuses.ready` | oui | | colonne « à livrer », posée par l'humain |
| `statuses.inProgress` | oui | | colonne « une session travaille dessus » |
| `statuses.needsHuman` | oui | | colonne « besoin d'une intervention » |
| `statuses.inReview` | oui | | colonne « PR prête, à tester puis fusionner » |
| `statuses.done` | oui | | colonne « terminé », qui déclenche le ménage du worktree |
| `loop.interval` | non | `5m` | intervalle de `/loop` (`\d+[smhd]`) |
| `loop.maxParallel` | non | `2` | nombre maximal de livraisons actives |
| `loop.stallMinutes` | non | `45` | minutes sans activité avant qu'une session soit déclarée bloquée |
| `commands.verify` | oui | | vérification complète avant la PR |
| `commands.worktreeSetup` | non | | préparation d'un nouveau worktree |
| `commands.resume` | non | | remise en route d'un worktree existant |
| `commands.stop` | non | | mise au repos d'un worktree en pause |
| `commands.e2e` | non | | test de bout en bout, quand un parcours change |
| `commands.testUrls` | non | | adresses de test du rapport, chemins touchés en arguments |
| `commands.reviewUrl` | non | | une ligne : l'adresse de test d'un worktree en revue |
| `commands.teardown` | non | | nettoyage avant la suppression d'un worktree, son chemin en `$1` |
| `conventions` | non | `[]` | fichiers ou dossiers de conventions à lire avant de coder |
| `taskWorktreeLinks` | non | `[]` | chemins liés par lien symbolique vers les worktrees des sous-agents (dépendances installées), jamais commités |
| `branchPrefixes` | non | `["feat", "fix", "chore", "docs", "refactor"]` | préfixes de branche permis (`type/sujet-court`) |
| `language` | non | `fr` | langue des textes ; seul `fr` existe |

### Réglages locaux : `.claude/deliver.local.json`

Chaque utilisateur peut régler la boucle pour sa machine sans toucher au fichier versionné : `.claude/deliver.local.json`, à la racine du dépôt principal, jamais commité (à ajouter au `.gitignore` du dépôt cible). Seule la clé `loop` s'y règle ; chaque valeur donnée remplace celle de `.claude/deliver.json`, les autres restent celles du fichier partagé ou les défauts.

```json
{ "loop": { "interval": "2m", "maxParallel": 4 } }
```

Il est lu depuis le dépôt principal même dans un worktree ; la variable `DELIVER_LOCAL_CONFIG` impose un autre fichier. Ses valeurs suivent les règles du tableau ci-dessus ; une clé hors de `loop`, ou inconnue dans `loop`, est refusée. `deliver-config check` le nomme quand il existe, `deliver-config path --local` donne son chemin.

Les cinq colonnes doivent être distinctes. Ni `board.statusField` ni les noms de colonnes ne peuvent contenir de guillemet droit (`"`) : ils servent, entre guillemets, de filtre à la lecture du board. Toute autre clé de `commands` doit être une chaîne.

### Commandes du projet

`deliver-run <nom> [arguments…]` lance `bash -c "<commande>" deliver <arguments…>` à la racine du worktree courant : `$1`, `$2`… sont lisibles dans la commande, et le code de sortie est rendu tel quel. Une commande facultative absente donne « commande <nom> non configurée » et le code 78 (EX_CONFIG), compris comme « rien à faire ».

Deux variables sont exportées vers la commande :

- `DELIVER_ROOT` : chemin absolu de la racine du dépôt principal ;
- `DELIVER_WORKTREE` : chemin absolu de la racine du worktree courant, où la commande tourne.

Un script du dépôt cible s'appelle de préférence par `"$DELIVER_ROOT/scripts/…"` : un worktree créé depuis une branche plus ancienne, qui n'a pas encore ce script, fonctionne quand même.

| Commande | Appelée par | Quand |
|---|---|---|
| `worktreeSetup` | `/deliver:manual` | étape 1, nouvelle livraison |
| `resume` | `/deliver:manual` | étape 1, reprise |
| `stop` | `/deliver:manual --auto` | pause « besoin d'un humain » |
| `verify` | `/deliver:manual` | étape 8, avant la PR |
| `e2e` | `/deliver:manual` | étape 8, si un parcours change |
| `testUrls` | `/deliver:manual` | rapport final, chemins touchés en arguments |
| `reviewUrl` | `deliver-tick` | à chaque passage, pour chaque worktree en revue (première ligne de la sortie ; rien si elle échoue) |
| `teardown` | `deliver-clean` | avant la suppression d'un worktree, lancée dans ce worktree avec son chemin en `$1` ; un échec garde le worktree, avec la dernière ligne non vide de sa sortie d'erreur pour raison |

`reviewUrl` et `teardown`, lancées par la boucle, prennent la commande du `.claude/deliver.json` du dépôt principal (s'il existe et sauf `DELIVER_CONFIG` imposé), pas celle de la branche du worktree, qui peut être plus ancienne.

## Exécutables

Les exécutables de `bin/` sont sur le `PATH` de l'outil Bash tant que le plugin est actif ; les skills les appellent par leur nom nu.

| Exécutable | Rôle |
|---|---|
| `deliver-config check \| get <filtre jq> \| show \| path [--local]` | valide la configuration et les réglages locaux (une erreur par ligne, puis « Lance /deliver:setup pour configurer ce dépôt. »), lit une valeur avec les réglages locaux et les défauts appliqués, liste chaque valeur effective avec son origine, donne le fichier lu (`--local` : celui des réglages locaux) |
| `deliver-run <nom> [arguments…]` | lance une commande du projet |
| `deliver-tick [--dry-run]` | un passage de la boucle : tri des issues, lancement, reprise, arrêt des sessions, surveillance des PR en revue (conflit avec `main` ou nouveau commentaire : retouche relancée), compte rendu d'une ligne par issue, puis ménage |
| `deliver-stop` | arrêt d'urgence : pose la pause, arrête les sessions de livraison du dépôt, rend les issues coupées à l'humain, liste ce qui reste en place |
| `deliver-stop --check` | code 1 et une ligne (depuis quand, comment reprendre) si la boucle est en pause, 0 sans rien dire sinon |
| `deliver-stop --resume` | retire la pause, sauf s'il reste des issues notées par l'arrêt (code 1, issues nommées) |
| `deliver-status <N> <rôle ou colonne>` | pose la colonne d'un rôle (`ready`, `inProgress`, `needsHuman`, `inReview`) sur l'issue, en l'ajoutant au board au besoin |
| `deliver-status --get <N>` | donne la colonne de l'issue dans le board (rien si elle n'y est pas) |
| `deliver-status --check` | vérifie que le board est lisible et que son champ de statut a les cinq colonnes |
| `deliver-clean` | ménage des worktrees `deliver-*` terminés |
| `deliver-progress <N> <fichier>` | écrit ou réécrit le commentaire de suivi de l'issue (`<!-- deliver:progress -->`) |
| `deliver-captures <N> <image>...` | publie les captures du test E2E sur la branche `deliver-e2e-captures` de origin et affiche une URL par image, figée sur le commit, pour le commentaire `<!-- deliver:e2e -->` |
| `deliver-board projects \| create \| field \| add-options` | aides de `/deliver:setup` (projets d'un propriétaire, création et lien au dépôt, options du champ de statut, ajout d'options en gardant leurs identifiants) |

## Permissions

Pour que les sessions de la boucle tournent sans surveillance, le `.claude/settings.json` du dépôt cible autorise par exemple :

```json
{
  "permissions": {
    "allow": [
      "Bash(deliver-config *)",
      "Bash(deliver-run *)",
      "Bash(deliver-tick *)",
      "Bash(deliver-tick)",
      "Bash(deliver-stop)",
      "Bash(deliver-stop --check)",
      "Bash(deliver-status *)",
      "Bash(deliver-clean)",
      "Bash(deliver-progress *)",
      "Bash(deliver-captures *)",
      "Bash(deliver-board *)",
      "Bash(gh issue view *)",
      "Bash(gh issue comment *)",
      "Bash(gh issue list *)",
      "Bash(gh pr create *)",
      "Bash(gh pr view *)",
      "Bash(gh pr list *)",
      "Bash(claude agents *)",
      "Bash(claude --version)"
    ],
    "deny": [
      "Bash(git push --force *)",
      "Bash(git push -f *)",
      "Bash(git reset --hard *)",
      "Bash(git clean *)",
      "Bash(gh pr merge *)"
    ]
  }
}
```

Seules les commandes que les sessions lancent elles-mêmes y figurent : les appels à `gh project`, `gh api graphql`, `claude --bg` ou `claude stop` passent par les exécutables du plugin, déjà autorisés. Pas de `Bash(gh project *)`, `Bash(gh issue *)` ni `Bash(gh api *)` : ils ouvriraient l'édition ou la suppression d'issues et de projets, ou toute l'API. Pas de `Bash(deliver-stop *)` non plus : `deliver-stop --resume` lève la pause, ce qui revient à l'humain.

`/deliver:setup` les propose et ne les écrit qu'après accord. Le hook du plugin (`hooks/guard.sh`) refuse en plus, dans un worktree `.claude/worktrees/deliver-*`, toute forme de push forcé, miroir ou de suppression de branche distante (abréviations et grappes d'options courtes comprises, `-fu` par exemple), `git reset --hard` et ses abréviations, `git clean -f` ou `--force`, `gh pr merge`, même avec des options entre `pr` et `merge`, et la levée de la pause d'un arrêt d'urgence (`deliver-stop --resume`, `rm` de `deliver.paused`).

## État

Le plugin ne garde rien chez lui. L'état durable est la colonne de chaque issue dans le board ; l'état local reste dans le dépôt cible : worktrees `.claude/worktrees/deliver-<N>`, verrou `flock` sur `<git-common-dir>/auto-deliver.lock` (un seul passage ou ménage à la fois), fichier de pause `<git-common-dir>/deliver.paused` (arrêt d'urgence), commentaires d'issue marqués `<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->`, `<!-- deliver:stopped -->`, `<!-- deliver:e2e -->`, `<!-- deliver:done -->` et `<!-- deliver:questions -->`, corps d'issue préparé dont la première ligne est `<!-- deliver:prepared sha=… at=… -->`. Sur origin, la branche orpheline `deliver-e2e-captures` garde les captures du test E2E que montrent ces commentaires : ni fusionnée ni supprimée.

## Développement

```
bash tests/run.sh
shellcheck bin/* lib/*.sh hooks/*.sh tests/*.sh tests/stubs/stub
```

Les tests doublent `gh` et `claude` par `tests/stubs/stub` sur le `PATH` ; git est réel, dans un dépôt jetable. Conception : `docs/design.md`.
