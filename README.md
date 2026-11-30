# deliver

Plugin Claude Code qui mène une issue GitHub jusqu'à une PR prête à fusionner, à la main ou en boucle. La boucle suit un projet GitHub (board) : chaque issue posée dans la colonne « prête » est livrée dans son propre worktree, par une session Claude en arrière-plan, plusieurs à la fois. Tout ce qui dépend du dépôt cible (board, noms des colonnes, commandes d'installation, de vérification, de nettoyage, conventions) vit dans un fichier versionné du dépôt cible, `.claude/deliver.json`. Le plugin ne fusionne jamais une PR.

## Installation

Dans le `.claude/settings.json` du dépôt cible :

```json
{
  "extraKnownMarketplaces": {
    "deliver": {
      "source": { "source": "github", "repo": "<propriétaire>/deliver" }
    }
  },
  "enabledPlugins": {
    "deliver@deliver": true
  }
}
```

Ou, dans Claude Code :

```
/plugin marketplace add <propriétaire>/deliver
/plugin install deliver@deliver
```

Prérequis sur la machine : `bash`, `git`, `jq`, `flock`, `gh` (connecté, avec le scope `project` : `gh auth refresh -s project`) et `claude`.

## Commandes

- `/deliver:setup` : configure le dépôt courant (board, rôle de chaque colonne, commandes du projet, conventions, permissions). Interactif, rejouable : chaque question propose la valeur actuelle, rien n'est écrit sans accord.
- `/deliver:manual [--auto] <#issue | demande>` : livre une issue ou une demande jusqu'à la PR, dans un worktree `.claude/worktrees/deliver-<N>`. Avec `--auto` (lancé par la boucle), aucune validation n'est demandée ; seul un blocage réel passe par l'issue, qui passe dans la colonne « besoin d'un humain ».
- `/deliver:auto [tick]` : vérifie les prérequis, la configuration et le board, fait un premier passage puis lance `/loop <loop.interval> /deliver:auto tick`. Chaque passage lance `deliver-tick`.

Les deux dernières refusent de démarrer sans configuration valide et renvoient vers `/deliver:setup`.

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
| `branchPrefixes` | non | `[]` | préfixes de branche permis (`type/sujet-court`) |
| `language` | non | `fr` | langue des textes ; seul `fr` existe |

Les cinq colonnes doivent être distinctes. Toute autre clé de `commands` doit être une chaîne.

### Commandes du projet

`deliver-run <nom> [arguments…]` lance `bash -c "<commande>" deliver <arguments…>` à la racine du worktree courant : `$1`, `$2`… sont lisibles dans la commande, et le code de sortie est rendu tel quel. Une commande facultative absente donne « commande <nom> non configurée » et le code 3, compris comme « rien à faire ».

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
| `teardown` | `deliver-clean` | avant la suppression d'un worktree, lancée dans ce worktree avec son chemin en `$1` ; un échec garde le worktree |

## Exécutables

Les exécutables de `bin/` sont sur le `PATH` de l'outil Bash tant que le plugin est actif ; les skills les appellent par leur nom nu.

| Exécutable | Rôle |
|---|---|
| `deliver-config check \| get <filtre jq> \| path` | valide la configuration (une erreur par ligne, puis « Lance /deliver:setup pour configurer ce dépôt. »), lit une valeur avec les défauts appliqués, donne le fichier lu |
| `deliver-run <nom> [arguments…]` | lance une commande du projet |
| `deliver-tick [--dry-run]` | un passage de la boucle : tri des issues, lancement, reprise, arrêt des sessions, compte rendu d'une ligne par issue, puis ménage |
| `deliver-status <N> <rôle ou colonne>` | pose la colonne d'un rôle (`ready`, `inProgress`, `needsHuman`, `inReview`) sur l'issue, en l'ajoutant au board au besoin |
| `deliver-status --check` | vérifie que le board est lisible et que son champ de statut a les cinq colonnes |
| `deliver-clean` | ménage des worktrees `deliver-*` terminés |
| `deliver-progress <N> <fichier>` | écrit ou réécrit le commentaire de suivi de l'issue (`<!-- deliver:progress -->`) |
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
      "Bash(deliver-status *)",
      "Bash(deliver-clean)",
      "Bash(deliver-progress *)",
      "Bash(deliver-board *)",
      "Bash(gh project *)",
      "Bash(gh issue *)",
      "Bash(gh pr create *)",
      "Bash(gh pr view *)",
      "Bash(gh pr list *)",
      "Bash(claude agents *)",
      "Bash(claude --bg *)",
      "Bash(claude stop *)"
    ],
    "deny": [
      "Bash(git push --force *)",
      "Bash(git reset --hard *)",
      "Bash(git clean *)",
      "Bash(gh pr merge *)"
    ]
  }
}
```

`/deliver:setup` les propose et ne les écrit qu'après accord. Le hook du plugin (`hooks/guard.sh`) refuse en plus, dans un worktree `.claude/worktrees/deliver-*`, toute forme de push forcé ou de suppression de branche distante, `git reset --hard`, `git clean -f` et `gh pr merge`.

## État

Le plugin ne garde rien chez lui. L'état durable est la colonne de chaque issue dans le board ; l'état local reste dans le dépôt cible : worktrees `.claude/worktrees/deliver-<N>`, verrou `flock` sur `<git-common-dir>/auto-deliver.lock` (un seul passage ou ménage à la fois), commentaires d'issue marqués `<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->` et `<!-- deliver:done -->`.

## Développement

```
bash tests/run.sh
shellcheck bin/* lib/*.sh hooks/*.sh tests/*.sh tests/stubs/stub
```

Les tests doublent `gh` et `claude` par `tests/stubs/stub` sur le `PATH` ; git est réel, dans un dépôt jetable. Conception : `docs/design.md`.
