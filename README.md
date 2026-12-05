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

- `/deliver:setup` : configure le dépôt courant (board, rôle de chaque colonne, commandes du projet, conventions, sessions de livraison restreintes, permissions). Interactif, rejouable : chaque question propose la valeur actuelle, rien n'est écrit sans accord.
- `/deliver:config` : affiche la configuration effective du dépôt courant, une ligne par valeur avec son origine (`dépôt`, `local`, `défaut`, ou `AUTO_DELIVER_MAX` / `AUTO_DELIVER_STALL_MINUTES`). Lecture seule.
- `/deliver:prepare <#issue>` : réécrit l'issue en ticket prêt à livrer (Contexte, Proposition fonctionnelle et technique, Acceptance criteria à cocher) et pose dans un commentaire de l'issue (`<!-- deliver:questions -->`) les questions dont seul l'humain a la réponse ; à relancer après les réponses, qu'il intègre au ticket. Lecture seule du dépôt, ne touche pas au board et refuse une issue « prête » ou « en cours », que la boucle prendrait pendant la préparation : passer l'issue dans la colonne « prête » reste un geste humain. Interactif : `gh issue edit` demande l'autorisation, il n'a pas d'entrée dans les permissions ci-dessous.
- `/deliver:manual [--auto] <#issue | demande>` : livre une issue ou une demande jusqu'à la PR, dans un worktree `.claude/worktrees/deliver-<N>`. Avant la PR, un test E2E, confié à un agent de test s'il y en a un parmi les agents disponibles (sinon `general-purpose`), peuple la base de l'environnement du worktree avec les données que demande la fonctionnalité, essaie chaque acceptance criterion comme un utilisateur, corrige les écarts en 2 tours au plus (correction, rejeu, relecture ; seuls les points majeurs relancent un tour, les mineurs vont dans le rapport) et poste le tableau des essais (critère, procédure, résultat, conformité) dans un commentaire de l'issue (`<!-- deliver:e2e -->`), avec, si la livraison change l'interface, les captures qui le prouvent dans une section dépliable (aucune pour une refacto ou un ajout côté serveur) ; un écart insoluble passe par un humain. Avec `--auto` (lancé par la boucle), aucune validation n'est demandée ; seul un blocage réel passe par l'issue, qui passe dans la colonne « besoin d'un humain ».
- `/deliver:auto [tick]` : vérifie les prérequis, la configuration et le board, fait un premier passage puis lance `/loop <loop.interval> /deliver:auto tick`. Chaque passage lance `deliver-tick`.
- `/deliver:memory [--auto]` : trie la mémoire des livraisons (voir plus bas) : fusionne les doublons, retire les notes périmées ou déjà écrites ailleurs, ramène chaque note à des pointeurs, et propose de faire passer les leçons stables dans les conventions du dépôt. Lecture seule du dépôt : une proposition se livre par une issue ou `/deliver:manual`. Interactif ; la boucle le lance seule avec `--auto` tous les `memory.tidyDays` jours.

Toutes, sauf `/deliver:setup`, refusent de démarrer sans configuration valide et renvoient vers `/deliver:setup`.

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
| `memory.tidyDays` | non | `7` | jours entre deux tris de la mémoire des livraisons lancés par la boucle, de 1 à 3650 |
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

Chaque utilisateur peut régler la boucle pour sa machine sans toucher au fichier versionné : `.claude/deliver.local.json`, à la racine du dépôt principal, jamais commité (à ajouter au `.gitignore` du dépôt cible). Deux clés s'y règlent : `loop`, dont chaque valeur donnée remplace celle de `.claude/deliver.json` (les autres restent celles du fichier partagé ou les défauts), et `session`, qui ne se règle qu'ici (voir plus bas).

```json
{ "loop": { "interval": "2m", "maxParallel": 4 } }
```

Il est lu depuis le dépôt principal même dans un worktree ; la variable `DELIVER_LOCAL_CONFIG` impose un autre fichier. Ses valeurs suivent les règles du tableau ci-dessus ; une autre clé que `loop` et `session`, ou une clé inconnue dans l'une d'elles, est refusée, comme une clé `session` dans `.claude/deliver.json`. `deliver-config check` le nomme quand il existe, `deliver-config path --local` donne son chemin.

### Sessions de livraison restreintes : clé `session`

Par défaut, une session de livraison agit avec le jeton `gh` de l'humain et peut lire tout ce qu'il peut lire. La clé `session` des réglages locaux la restreint (modèle de menace et raisons : `docs/design.md`, « Modèle de menace » ; `/deliver:setup` guide la mise en place) :

```json
{
  "session": {
    "tokenCommand": "cat ~/.config/deliver/token",
    "settings": { "sandbox": { "enabled": true, "allowUnsandboxedCommands": false, "failIfUnavailable": true } }
  }
}
```

| Clé | Rôle |
|---|---|
| `session.tokenCommand` | ligne de shell, lancée à la racine du dépôt principal, dont la première ligne de sortie est le jeton des sessions de livraison : celui d'un compte machine au rôle `Write`, jamais celui de l'humain |
| `session.settings` | réglages Claude Code (objet) des seules sessions de livraison : bac à sable, refus de lecture des identifiants de l'humain, refus d'écriture des fichiers d'où du code tournerait hors du bac à sable ; `env`, s'il est donné, est un objet |

Quand `session` est réglée, `deliver-tick` écrit à chaque passage qui lance ou reprend une session un fichier de réglages privé (dossier `700`, fichier `600`), hors du dépôt où les sessions peuvent écrire : `${XDG_STATE_HOME:-~/.local/state}/deliver/<dépôt>-<empreinte>/settings.json` (`deliver-session path` le donne). Il contient `session.settings` (avec `sandbox.failIfUnavailable` à `true` dès qu'un bac à sable y est donné, sauf `enabled` ou `failIfUnavailable` à `false` : sans ses dépendances, le bac à sable se désactiverait sur un simple avertissement, et la session refuse plutôt de démarrer ; sous Linux, `deliver-tick` vérifie d'abord `bwrap` et `socat`, et arrête le passage s'il en manque un : « passage arrêté : bac à sable indisponible (socat absent) »), plus, avec `tokenCommand`, un bloc `env` qui remplace les mêmes clés de `session.settings.env` : `GH_TOKEN` et `GITHUB_TOKEN` (le jeton restreint), `GH_CONFIG_DIR` (dossier vide à part : `gh` ne lit pas la configuration de l'humain), `GIT_CONFIG_*` (`git` passe par HTTPS avec `gh auth git-credential`, les adresses SSH de GitHub réécrites), `GIT_SSH_COMMAND=false` et `SSH_AUTH_SOCK` vide (ni SSH ni agent SSH de l'humain). Chaque lancement et chaque reprise reçoit `--settings <ce fichier>` : le jeton ne passe jamais dans les arguments d'un processus. Un `tokenCommand` en échec ou à la sortie vide arrête le passage avant tout lancement ou arrêt de session (« passage arrêté : jeton des sessions illisible (session.tokenCommand : <raison>) »). Sans `session`, le fichier est supprimé s'il en reste un.

Un réglage entier (`board.number`, `loop.maxParallel`, `loop.stallMinutes`, `memory.tidyDays`) peut s'écrire `7`, `7.0` ou `7e0` : il est relu en entier simple. Les cinq colonnes doivent être distinctes. Ni `board.statusField` ni les noms de colonnes ne peuvent contenir de guillemet droit (`"`) : ils servent, entre guillemets, de filtre à la lecture du board. Toute autre clé de `commands` doit être une chaîne.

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
| `deliver-tick [--dry-run]` | un passage de la boucle : tri des issues, lancement, reprise, arrêt des sessions, surveillance des PR en revue (conflit avec `main` ou nouveau commentaire : retouche relancée), tri de la mémoire des livraisons quand il est dû, compte rendu d'une ligne par issue, puis ménage |
| `deliver-status <N> <rôle ou colonne>` | pose la colonne d'un rôle (`ready`, `inProgress`, `needsHuman`, `inReview`) sur l'issue, en l'ajoutant au board au besoin |
| `deliver-status --get <N>` | donne la colonne de l'issue dans le board (rien si elle n'y est pas) |
| `deliver-status --check` | vérifie que le board est lisible et que son champ de statut a les cinq colonnes |
| `deliver-clean` | ménage des worktrees `deliver-*` terminés |
| `deliver-progress <N> <fichier>` | écrit ou réécrit le commentaire de suivi de l'issue (`<!-- deliver:progress -->`) |
| `deliver-memory path \| index \| show <nom>... \| write <nom> <fichier> \| remove <nom>... \| proposals [<fichier> \| --count] \| due \| tidied` | lit et écrit la mémoire des livraisons : dossier, index, détail des notes, écriture ou remplacement d'une note (refusée au-delà des plafonds), retrait, propositions du tri pour les conventions (lues, remplacées ou comptées), échéance du tri (code 0 : dû, 1 : rien à trier, 2 : erreur), tri marqué fait |
| `deliver-captures <N> <image>...` | publie les captures du test E2E sur la branche `deliver-e2e-captures` de origin et affiche une URL par image, figée sur le commit, pour le commentaire `<!-- deliver:e2e -->` |
| `deliver-session settings \| path` | écrit le fichier de réglages des sessions de livraison (clé `session`) et affiche son chemin, comme `deliver-tick` avant un lancement (code 78 sans clé `session`), ou donne seulement son chemin ; pour l'essai de `/deliver:setup` |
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
      "Bash(deliver-memory *)",
      "Bash(deliver-board *)",
      "Bash(deliver-session *)",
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

Seules les commandes que les sessions lancent elles-mêmes y figurent : les appels à `gh project`, `gh api graphql`, `claude --bg` ou `claude stop` passent par les exécutables du plugin, déjà autorisés. Pas de `Bash(gh project *)`, `Bash(gh issue *)` ni `Bash(gh api *)` : ils ouvriraient l'édition ou la suppression d'issues et de projets, ou toute l'API.

`/deliver:setup` les propose et ne les écrit qu'après accord. Le hook du plugin (`hooks/guard.sh`) refuse en plus, dans un worktree `.claude/worktrees/deliver-*`, toute forme de push forcé, miroir ou de suppression de branche distante (abréviations et grappes d'options courtes comprises, `-fu` par exemple), `git reset --hard` et ses abréviations, `git clean -f` ou `--force`, et `gh pr merge`, même avec des options entre `pr` et `merge`.

Ces filtres ne reconnaissent que des formes de commandes : une session détournée les contourne (`gh api` vers l'API de fusion, par exemple). Ce qui l'en empêche vraiment, c'est l'identité restreinte et l'isolation de la clé `session`, avec les règles du dépôt que guide `/deliver:setup`.

## État

Le plugin ne garde rien chez lui. L'état durable d'une livraison est la colonne de son issue dans le board ; l'état local reste dans le dépôt cible : worktrees `.claude/worktrees/deliver-<N>`, verrou `flock` sur `<git-common-dir>/auto-deliver.lock` (un seul passage ou ménage à la fois), commentaires d'issue marqués `<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->`, `<!-- deliver:e2e -->`, `<!-- deliver:done -->` et `<!-- deliver:questions -->`, corps d'issue préparé dont la première ligne est `<!-- deliver:prepared sha=… at=… -->`. Avec la clé `session`, le fichier de réglages des sessions de livraison vit dans `${XDG_STATE_HOME:-~/.local/state}/deliver/`, hors du dépôt, réécrit à chaque passage qui lance une session. Sur origin, la branche orpheline `deliver-e2e-captures` garde les captures du test E2E que montrent ces commentaires : ni fusionnée ni supprimée.

### Mémoire des livraisons

Ce qu'une livraison apprend sur le dépôt et qu'on ne peut relire nulle part ailleurs (piège de l'outillage, commande qui échoue, convention implicite, retour de revue qui reviendrait) sert aux suivantes. La mémoire vit dans `<git-common-dir>/deliver-memory/` du dépôt cible (`deliver-memory path`) : hors de tout arbre de travail, jamais versionnée, commune au dépôt principal et à ses worktrees, propre à la machine. Une note par fichier `<nom>.md`, dont la première ligne est le résumé ; `index.md`, régénéré à chaque écriture, liste les résumés ; `proposals.md` garde les propositions du tri pour les conventions, hors de l'index.

- `/deliver:manual` lit l'index au cadrage, puis le détail des seules notes du sujet ; avant son rapport, à chaque livraison et à chaque retouche après la PR, il note ce qu'il aurait voulu savoir avant de commencer, en pointeurs (`chemin:ligne`, `#N`, PR, commande), jamais en copie.
- Plafonds, tenus par `deliver-memory write` : 30 notes, résumé de 150 caractères, note de 1 500 octets. Mémoire pleine : la leçon rejoint une note proche, ou attend le tri.
- `/deliver:memory` trie : à la main, ou par la boucle tous les `memory.tidyDays` jours (session `deliver memory` en arrière-plan dans le dépôt principal, qui occupe une place sous `loop.maxParallel` et passe avant les issues à lancer).

## Développement

```
bash tests/run.sh
shellcheck bin/* lib/*.sh hooks/*.sh tests/*.sh tests/stubs/stub
```

Les tests doublent `gh` et `claude` par `tests/stubs/stub` sur le `PATH` ; git est réel, dans un dépôt jetable. Conception : `docs/design.md`.
