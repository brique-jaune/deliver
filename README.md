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

Prérequis sur la machine : `bash`, `git`, `jq`, `flock`, `gh` (connecté, avec le scope `project` : `gh auth refresh -s project`) et `claude`. Le dépôt `brique-jaune/deliver` est privé : `git` doit pouvoir le cloner sur chaque machine qui ajoute la marketplace, y compris par le `.claude/settings.json` du dépôt cible (clé SSH, ou `gh auth login` puis `gh auth setup-git` ; une variable `GITHUB_TOKEN` seule ne suffit pas), sinon l'ajout de la marketplace échoue. Pour la boucle par un timer système (facultative) : `systemd --user`, ou un démon `cron` hors WSL.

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
- `/deliver:auto [tick | stop]` : vérifie les prérequis, la configuration et le board, fait un premier passage, puis propose de confier la boucle à un timer du système (voir « Boucle par un timer système ») ; sans timer possible, ou si l'utilisateur le refuse, lance `/loop <loop.interval> /deliver:auto tick`. Chaque passage lance `deliver-tick`. `tick` fait un seul passage, `stop` retire le timer du dépôt, après accord.

Toutes, sauf `/deliver:setup`, refusent de démarrer sans configuration valide et renvoient vers `/deliver:setup`.

### Boucle par un timer système

Avec `/loop`, chaque passage coûte un tour de modèle, même quand il n'y a rien à faire, et la boucle s'arrête avec sa session. Un timer du système lance `deliver-tick` directement : un passage vide ne coûte aucun jeton, et la boucle tourne sans session Claude ouverte. `/deliver:auto` le propose quand la machine en offre un (`deliver-timer check`) et ne l'installe qu'après accord :

- **`systemd --user`** (Linux, WSL avec systemd) : un service commun `~/.config/systemd/user/deliver-tick@.service`, l'environnement de chaque dépôt dans `deliver-tick@<dépôt>.service.d/environment.conf`, et un timer par dépôt, `deliver-tick@<dépôt>.timer`, qui part toutes les `loop.interval` (`<dépôt>` : chemin du dépôt principal échappé par `systemd-escape --path`). Comptes rendus : `journalctl --user -u 'deliver-tick@<dépôt>.service'` (la commande exacte est donnée à l'installation et par `deliver-timer status`).
- **`cron`**, hors WSL, quand `systemd --user` ne répond pas et qu'un démon `cron` tourne : une ligne de la crontab marquée `# deliver-tick <dépôt>`. Comptes rendus, datés, dans `~/.local/state/deliver/<dépôt>.log`, réduit à sa moitié la plus récente au-delà de 1 Mio. Cron n'a que la minute pour pas : un intervalle en secondes part toutes les minutes, et un pas qui ne divise pas l'heure ou le jour s'en approche (`7m` donne `*/7`, avec un écart plus court à chaque heure pleine ; `90m` passe à `0 */2`).

Le timer lance `~/.local/bin/deliver-tick-run`, un lanceur stable installé hors du cache des plugins, dont le dossier change à chaque mise à jour : à chaque passage, il lit dans le registre de Claude Code (`~/.claude/plugins/installed_plugins.json`, ou sous `CLAUDE_CONFIG_DIR`) le dossier de la version installée du plugin, l'installation du dépôt (`project` ou `local`) avant celle de l'utilisateur, et lance son `deliver-tick` dans le dépôt principal. Le plugin doit donc être installé par Claude Code (voir « Installation »), pas seulement chargé par `--plugin-dir`.

L'environnement du timer est fixé à l'installation : `PATH` fait des dossiers de `gh`, `claude`, `jq`, `git` et `flock`, puis de ceux du `PATH` de l'installation (les outils des commandes du projet, que les sessions lancées par la boucle utilisent), sans les dossiers versionnés des plugins ; `CLAUDE_CONFIG_DIR` s'il est posé. Avant d'activer le timer, l'installation vérifie dans cet environnement (`systemd-run --user`, ou `env -i` pour cron) que `gh` et `claude` sont connectés hors d'un terminal ; un échec n'installe rien et laisse `/loop`. Aucun agent SSH n'y est transmis : un `git push` des sessions passe par HTTPS (`gh auth setup-git`), ou par un agent connu du gestionnaire `systemd --user`. Après un changement de `loop.interval` ou d'outils, relancer `/deliver:auto` : `deliver-timer status` voit l'écart et l'installation remplace l'ancienne.

Limites :

- **WSL** : le timer ne tourne que tant que l'instance WSL est allumée, et elle s'éteint environ une minute après la fermeture du dernier terminal qui l'utilise ; les services `systemd` ne la gardent pas allumée, et `loginctl enable-linger` n'y change rien. Sous WSL, seul `systemd` est proposé (`[boot] systemd=true` dans `/etc/wsl.conf`, puis `wsl --shutdown`) : sans lui, rien ne relancerait `cron` après l'arrêt de l'instance, et la boucle reste sur `/loop`.
- **Linux sans « linger »** : `systemd --user` s'arrête à la déconnexion ; `loginctl enable-linger $USER` garde le timer en marche. `deliver-timer check` le signale.
- `launchd` (macOS) n'est pas pris en charge : `cron` s'y utilise s'il tourne, sinon `/loop`.

Le verrou ne change pas : `deliver-tick` le prend lui-même, si bien qu'un `/deliver:auto tick` lancé à la main pendant un passage du timer sort aussitôt (« passage déjà en cours »). Les sessions de livraison que lance un passage survivent à sa fin (`KillMode=process`). `/deliver:auto stop` (`deliver-timer remove`) retire le timer du dépôt ; le service commun, le lanceur et les dossiers vides qu'avait créés l'installation partent avec le dernier timer de la machine, une crontab vidée est supprimée ; le fichier de comptes rendus de cron reste, pour être relu, et se supprime à la main ; les sessions en cours continuent.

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
| `loop.interval` | non | `5m` | intervalle entre deux passages, du timer système ou de `/loop` (`\d+[smhd]`, non nul et sans zéro en tête) |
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
| `deliver-timer check \| install [--systemd \| --cron] \| remove \| status` | timer système de la boucle : dit lequel est possible (code 78 : aucun, garder `/loop`), l'installe pour le dépôt (lanceur, unités ou ligne cron, vérification de `gh` et `claude` dans son environnement), le retire, donne son état (code 0 : il tourne à l'intervalle de la configuration ; 3 : arrêté ou à un autre intervalle ; 1 : aucun) |
| `deliver-tick [--dry-run]` | un passage de la boucle : tri des issues, lancement, reprise, arrêt des sessions, surveillance des PR en revue (conflit avec `main` ou nouveau commentaire : retouche relancée), compte rendu d'une ligne par issue, puis ménage |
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
      "Bash(deliver-status *)",
      "Bash(deliver-clean)",
      "Bash(deliver-progress *)",
      "Bash(deliver-captures *)",
      "Bash(deliver-board *)",
      "Bash(deliver-timer check)",
      "Bash(deliver-timer status)",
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

Seules les commandes que les sessions lancent elles-mêmes y figurent ; `deliver-timer install` et `remove`, qui changent la machine, restent hors de la liste et passent par l'accord demandé dans `/deliver:auto` : les appels à `gh project`, `gh api graphql`, `claude --bg` ou `claude stop` passent par les exécutables du plugin, déjà autorisés. Pas de `Bash(gh project *)`, `Bash(gh issue *)` ni `Bash(gh api *)` : ils ouvriraient l'édition ou la suppression d'issues et de projets, ou toute l'API.

`/deliver:setup` les propose et ne les écrit qu'après accord. Le hook du plugin (`hooks/guard.sh`) refuse en plus, dans un worktree `.claude/worktrees/deliver-*`, toute forme de push forcé, miroir ou de suppression de branche distante (abréviations et grappes d'options courtes comprises, `-fu` par exemple), `git reset --hard` et ses abréviations, `git clean -f` ou `--force`, et `gh pr merge`, même avec des options entre `pr` et `merge`.

## État

Le plugin ne garde rien chez lui. L'état durable est la colonne de chaque issue dans le board ; l'état local reste dans le dépôt cible : worktrees `.claude/worktrees/deliver-<N>`, verrou `flock` sur `<git-common-dir>/auto-deliver.lock` (un seul passage ou ménage à la fois), commentaires d'issue marqués `<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->`, `<!-- deliver:e2e -->`, `<!-- deliver:done -->` et `<!-- deliver:questions -->`, corps d'issue préparé dont la première ligne est `<!-- deliver:prepared sha=… at=… -->`. Sur origin, la branche orpheline `deliver-e2e-captures` garde les captures du test E2E que montrent ces commentaires : ni fusionnée ni supprimée. Seul le timer système, après accord, écrit hors du dépôt, dans le dossier de l'utilisateur : `~/.local/bin/deliver-tick-run`, `~/.config/systemd/user/deliver-tick@*` ou une ligne de la crontab, et `~/.local/state/deliver/` pour les comptes rendus de cron.

## Développement

```
bash tests/run.sh
shellcheck bin/* lib/*.sh hooks/*.sh tests/*.sh tests/stubs/stub
```

Les tests doublent `gh`, `claude`, `systemctl`, `systemd-run`, `loginctl` et `pgrep` par `tests/stubs/stub` sur le `PATH`, et `crontab` par un faux qui garde la table dans un fichier, avec un `HOME` jetable ; git est réel, dans un dépôt jetable. Conception : `docs/design.md`.
