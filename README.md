# deliver

Plugin Claude Code qui mène un ticket jusqu'à une PR prête à fusionner, à la main ou en boucle. Les tickets sont des issues GitHub ou des tickets JIRA ; les PR sont toujours sur GitHub. La boucle suit un board (projet GitHub ou board JIRA) : chaque ticket posé dans la colonne « prête » est livré dans son propre worktree, par une session Claude en arrière-plan, plusieurs à la fois. Tout ce qui dépend du dépôt cible (board, noms des colonnes, commandes d'installation, de vérification, de nettoyage, conventions) vit dans un fichier versionné du dépôt cible, `.claude/deliver.json`. Le plugin ne fusionne jamais une PR.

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

Prérequis sur la machine : `bash`, `git`, `jq`, `flock`, `gh` (connecté ; avec les tickets sur GitHub, le scope `project` : `gh auth refresh -s project`) et `claude`. Avec JIRA, aussi `curl` et les variables `JIRA_API_TOKEN` et `JIRA_EMAIL` (voir « JIRA »). Le dépôt `brique-jaune/deliver` est privé : `git` doit pouvoir le cloner sur chaque machine qui ajoute la marketplace, y compris par le `.claude/settings.json` du dépôt cible (clé SSH, ou `gh auth login` puis `gh auth setup-git` ; une variable `GITHUB_TOKEN` seule ne suffit pas), sinon l'ajout de la marketplace échoue.

### Migration depuis des skills locales

Un dépôt qui livrait déjà par des skills locales (`/deliver`, `/auto-deliver` dans `.claude/skills/`) peut avoir des livraisons en cours, dans des worktrees dont la branche précède l'adoption du plugin : leur `.claude/settings.json` n'active pas le plugin, et la boucle y reprend les sessions par `/deliver:manual --auto <réf>`. Avant de lancer `/deliver:auto`, au choix :

- installer le plugin au niveau de l'utilisateur (ci-dessus), ce qui suffit ;
- ou fusionner la branche par défaut dans chaque branche de livraison en cours (`git merge origin/main` dans le worktree, puis push), pour qu'elle active le plugin.

Sinon, la session reprise ne trouve pas la commande et s'arrête ; la boucle la signale bloquée au bout de `loop.stallMinutes`.

## Commandes

- `/deliver:setup` : configure le dépôt courant (système de tickets, board, rôle de chaque colonne, assignee, commandes du projet, conventions, permissions). Interactif, rejouable : chaque question propose la valeur actuelle, rien n'est écrit sans accord.
- `/deliver:manual [--auto] <ticket | demande>` : livre un ticket ou une demande jusqu'à la PR, dans un worktree `.claude/worktrees/deliver-<id>`. Avec `--auto` (lancé par la boucle), aucune validation n'est demandée ; seul un blocage réel passe par le ticket, qui passe dans la colonne « besoin d'un humain ».
- `/deliver:auto [tick]` : vérifie les prérequis, la configuration et le board, fait un premier passage puis lance `/loop <loop.interval> /deliver:auto tick`. Chaque passage lance `deliver-tick`.

Les deux dernières refusent de démarrer sans configuration valide et renvoient vers `/deliver:setup`.

## Configuration : `.claude/deliver.json`

Lue depuis la racine du worktree courant si le fichier y est, sinon depuis la racine du dépôt principal. La variable `DELIVER_CONFIG` impose un autre fichier.

```json
{
  "tracker": "github",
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

Avec JIRA, `tracker`, `board` et les noms de `statuses` changent ; ici, avec `assignee` en plus et la seule commande obligatoire :

```json
{
  "tracker": "jira",
  "board": { "site": "https://mon-org.atlassian.net", "project": "PROJ", "number": 42 },
  "assignee": "@me",
  "statuses": {
    "ready": "Selected for Development",
    "inProgress": "In Progress",
    "needsHuman": "Blocked",
    "inReview": "In Review",
    "done": "Done"
  },
  "commands": { "verify": "make test" }
}
```

| Clé | Obligatoire | Défaut | Rôle |
|---|---|---|---|
| `tracker` | non | `github` | système de tickets : `github` ou `jira` |
| `board.site` | oui avec `jira` | | adresse du site JIRA, `https://…` sans `/` final |
| `board.project` | oui avec `jira` | | clé du projet JIRA (`PROJ`) : seuls ses tickets sont pris |
| `board.number` | oui | | GitHub : numéro du projet ; JIRA : identifiant du board ; entier positif |
| `board.owner` | oui avec `github` | | propriétaire du projet GitHub (utilisateur ou organisation) |
| `board.statusField` | non, `github` seulement | `Status` | champ à choix unique qui porte l'état d'une issue |
| `assignee` | non | absent : tout le monde | seuls les tickets de cette personne sont lancés. GitHub : login, ou `@me` ; JIRA : `accountId`, ou `@me` |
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

Les cinq colonnes doivent être distinctes. Ni `board.statusField` ni les noms de colonnes ne peuvent contenir de guillemet droit (`"`) : ils servent, entre guillemets, de filtre à la lecture du board. `assignee`, s'il est là, est un login GitHub ou `@me` avec GitHub, une chaîne non vide sans guillemet droit avec JIRA. Toute autre clé de `commands` doit être une chaîne.

Avec JIRA, chaque nom de `statuses` est celui d'un statut JIRA affiché dans une colonne du board : poser une colonne, c'est faire la transition vers ce statut. Le filtre d'`assignee` ne vaut que pour lancer une nouvelle livraison : une livraison déjà commencée continue (pause, reprise, revue, ménage) même si son ticket change d'assignee.

### JIRA

Les identifiants vivent dans l'environnement de la machine qui fait tourner la boucle (profil du shell qui lance Claude Code), jamais dans le fichier versionné :

- `JIRA_API_TOKEN` (obligatoire) ;
- `JIRA_EMAIL` : présent, authentification de base `email:jeton` (JIRA Cloud) ; absent, jeton personnel en `Authorization: Bearer` (JIRA Data Center).

Le plugin ne crée ni board, ni colonne, ni statut JIRA : `/deliver:setup` lit le board et dit de créer dans JIRA ce qui manque. Les commentaires partent en texte brut. Le marqueur d'un commentaire (`<!-- deliver:… -->`) n'est pas écrit dans son texte, que le format de JIRA pourrait altérer, mais dans une propriété du commentaire (`deliver`) ; `deliver-issue view` et `deliver-progress` le remettent en tête du corps à la lecture. La colonne `done` est posée par l'humain ou par une automatisation JIRA, pas par la fusion de la PR.

### Identifiant d'un ticket

| | GitHub | JIRA |
|---|---|---|
| identifiant (`<id>`) | numéro : `68` | clé : `PROJ-12` |
| forme écrite (`<réf>`) | `#68` | `PROJ-12` |
| worktree `deliver-<id>` | `deliver-68` | `deliver-PROJ-12` |
| session `deliver <réf>` | `deliver #68` | `deliver PROJ-12` |

Un worktree `deliver-<nom>` dont le nom n'est pas un identifiant du système configuré est une livraison sans ticket : il part quand sa PR est fusionnée ou fermée.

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
| `verify` | `/deliver:manual` | étape 7, avant la PR |
| `e2e` | `/deliver:manual` | étape 7, si un parcours change |
| `testUrls` | `/deliver:manual` | rapport final, chemins touchés en arguments |
| `reviewUrl` | `deliver-tick` | à chaque passage, pour chaque worktree en revue (première ligne de la sortie ; rien si elle échoue) |
| `teardown` | `deliver-clean` | avant la suppression d'un worktree, lancée dans ce worktree avec son chemin en `$1` ; un échec garde le worktree, avec la dernière ligne non vide de sa sortie d'erreur pour raison |

`reviewUrl` et `teardown`, lancées par la boucle, prennent la commande du `.claude/deliver.json` du dépôt principal (s'il existe et sauf `DELIVER_CONFIG` imposé), pas celle de la branche du worktree, qui peut être plus ancienne.

## Exécutables

Les exécutables de `bin/` sont sur le `PATH` de l'outil Bash tant que le plugin est actif ; les skills les appellent par leur nom nu.

| Exécutable | Rôle |
|---|---|
| `deliver-config check \| get <filtre jq> \| path` | valide la configuration (une erreur par ligne, puis « Lance /deliver:setup pour configurer ce dépôt. »), lit une valeur avec les défauts appliqués, donne le fichier lu |
| `deliver-run <nom> [arguments…]` | lance une commande du projet |
| `deliver-tick [--dry-run]` | un passage de la boucle : tri des tickets, lancement, reprise, arrêt des sessions, compte rendu d'une ligne par ticket, puis ménage |
| `deliver-status <id> <rôle ou colonne>` | pose la colonne d'un rôle (`ready`, `inProgress`, `needsHuman`, `inReview`) sur le ticket : GitHub, en ajoutant l'issue au board au besoin ; JIRA, par la transition vers ce statut |
| `deliver-status --check` | vérifie que le board est lisible et qu'il a les cinq colonnes (GitHub : options du champ de statut ; JIRA : statuts des colonnes du board) |
| `deliver-clean` | ménage des worktrees `deliver-*` terminés |
| `deliver-issue view <id>` | lit un ticket : JSON `{"id", "ref", "title", "url", "body", "comments": [{"author", "trusted", "body"}]}` ; `trusted` vaut vrai pour un auteur `OWNER`, `MEMBER` ou `COLLABORATOR` (GitHub), ou qui a le droit de faire passer les tickets du projet d'un statut à l'autre (JIRA : permission `TRANSITION_ISSUES`, celle qu'il faut pour remettre le ticket dans la colonne `ready` ; un client ou un compte qui peut seulement commenter n'est pas fiable) |
| `deliver-issue comment <id> <fichier>` | poste le fichier en commentaire du ticket |
| `deliver-progress <id> <fichier>` | écrit ou réécrit le commentaire de suivi du ticket (`<!-- deliver:progress -->`) |
| `deliver-board projects \| create \| field \| add-options` | aides GitHub de `/deliver:setup` (projets d'un propriétaire, création et lien au dépôt, options du champ de statut, ajout d'options en gardant leurs identifiants) |
| `deliver-board jira-boards <site> <projet> \| jira-columns <site> <board> \| jira-users <site> <recherche>` | aides JIRA de `/deliver:setup` (boards d'un projet, colonnes d'un board et leurs statuts, comptes et leur `accountId`) |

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
      "Bash(deliver-status *)",
      "Bash(deliver-clean)",
      "Bash(deliver-progress *)",
      "Bash(deliver-board *)",
      "Bash(deliver-issue *)",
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

Seules les commandes que les sessions lancent elles-mêmes y figurent : les appels à `gh issue`, `gh project`, `gh api graphql`, `curl`, `claude --bg` ou `claude stop` passent par les exécutables du plugin, déjà autorisés. `Bash(deliver-issue *)` remplace `Bash(gh issue view *)`, `Bash(gh issue comment *)` et `Bash(gh issue list *)` : les sessions lisent et commentent le ticket par `deliver-issue`, quel que soit le système, et n'appellent plus `gh issue` elles-mêmes. Pas de `Bash(gh project *)`, `Bash(gh issue *)`, `Bash(gh api *)` ni `Bash(curl *)` : ils ouvriraient l'édition ou la suppression d'issues et de projets, toute l'API, ou n'importe quelle adresse.

`/deliver:setup` les propose et ne les écrit qu'après accord. Le hook du plugin (`hooks/guard.sh`) refuse en plus, dans un worktree `.claude/worktrees/deliver-*`, toute forme de push forcé, miroir ou de suppression de branche distante (abréviations et grappes d'options courtes comprises, `-fu` par exemple), `git reset --hard` et ses abréviations, `git clean -f` ou `--force`, et `gh pr merge`, même avec des options entre `pr` et `merge`.

## État

Le plugin ne garde rien chez lui. L'état durable est la colonne de chaque ticket : valeur du champ de statut dans le projet GitHub, ou statut du ticket JIRA. L'état local reste dans le dépôt cible : worktrees `.claude/worktrees/deliver-<id>`, verrou `flock` sur `<git-common-dir>/auto-deliver.lock` (un seul passage ou ménage à la fois), commentaires de ticket marqués `<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->` et `<!-- deliver:done -->`.

## Développement

```
bash tests/run.sh
shellcheck bin/* lib/*.sh hooks/*.sh tests/*.sh tests/stubs/stub
```

Les tests doublent `gh`, `claude` et `curl` par `tests/stubs/stub` sur le `PATH` ; git est réel, dans un dépôt jetable. Conception : `docs/design.md`.
