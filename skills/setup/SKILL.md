---
name: setup
description: Configure le dépôt courant pour le plugin deliver (système de tickets GitHub ou JIRA, board, rôle de chaque colonne de statut, assignee, commandes du projet, conventions, permissions) en écrivant `.claude/deliver.json` et `.claude/settings.json`. Interactif et rejouable, ne change rien sans accord.
disable-model-invocation: true
---

# /deliver:setup

Configure le dépôt courant pour `/deliver:manual` et `/deliver:auto`. Conception : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`.

## Règles

- **Aucune écriture sans accord** : ni `.claude/deliver.json`, ni `.claude/settings.json`, ni le board (projet créé, options ajoutées). Avant chaque écriture de fichier, montrer le diff complet entre le fichier actuel et le fichier proposé, puis demander l'accord.
- Chaque choix passe par `AskUserQuestion`, avec la valeur recommandée en premier. **Rejoué sur un dépôt déjà configuré**, chaque question propose la valeur existante (lue par `deliver-config get …`) comme défaut, et rien ne change sans accord.
- Une étape qui échoue s'arrête en relayant le message et en disant comment corriger ; rien n'est écrit à moitié.
- Toutes les commandes se lancent depuis la racine du dépôt (`git rev-parse --show-toplevel`).

## 1. Système de tickets

GitHub (issues et projet GitHub, recommandé) ou JIRA ; rejoué, la valeur de `deliver-config get .tracker` en premier. Les PR restent sur GitHub dans les deux cas. La suite dit « avec github » ou « avec jira » pour ce qui ne vaut que pour l'un.

## 2. Accès GitHub

`gh auth status`. Non connecté : s'arrêter et dire de lancer `! gh auth login`. Avec github, scope `project` absent de la sortie : s'arrêter et dire de lancer `! gh auth refresh -s project`, puis de relancer `/deliver:setup`.

## 3. Board

### Avec github

1. Propriétaire : par défaut celui du dépôt (`gh repo view --json owner,nameWithOwner`) ou, rejoué, `board.owner` actuel. Demander s'il faut en prendre un autre (organisation ou utilisateur).
2. `deliver-board projects <owner>` liste ses projets. Proposer de choisir l'un d'eux (rejoué : `board.number` actuel en premier) ou d'en créer un.
3. Création, après accord sur le titre (par défaut le nom du dépôt) : `deliver-board create <owner> <titre> <owner/dépôt>`, qui lie le projet au dépôt. Noter le numéro rendu.
4. `deliver-board field <owner> <numéro>` lit le champ `Status` et ses options. Proposer de garder `Status` (rejoué : `board.statusField` actuel) ou de choisir un autre champ à choix unique du projet ; avec un autre champ, `deliver-board field <owner> <numéro> <champ>`.

### Avec jira

1. Site : adresse du site JIRA, `https://…` sans `/` final (rejoué : `board.site` actuel).
2. Jeton : `test -n "${JIRA_API_TOKEN:-}"`, sans jamais afficher sa valeur. Absent : s'arrêter et dire de l'exporter dans l'environnement de la machine (profil du shell, jamais dans un fichier versionné), avec `JIRA_EMAIL` pour JIRA Cloud (sans `JIRA_EMAIL`, le jeton part en `Bearer`, pour JIRA Data Center), puis de relancer Claude Code et `/deliver:setup`.
3. Clé du projet (`PROJ` ; rejoué : `board.project` actuel).
4. `deliver-board jira-boards <site> <projet>` liste ses boards (`id`, `name`, `type`). Proposer de choisir l'un d'eux (rejoué : `board.number` actuel en premier). Aucun board : s'arrêter et dire d'en créer un dans JIRA.
5. `deliver-board jira-columns <site> <board>` lit ses colonnes et les statuts de chacune.

## 4. Rôles des colonnes

Les cinq rôles, chacun associé à une colonne du board, toutes distinctes :

- `ready` : posé par un humain, démarre une livraison ;
- `inProgress` : posé au lancement d'une session ;
- `needsHuman` : posé à une pause ou quand une session ne bouge plus ;
- `inReview` : posé quand la PR est prête ;
- `done` : déclenche le ménage du worktree ; avec github, posé par GitHub à la fusion de la PR ou à la fermeture de l'issue ; avec jira, posé par un humain ou une automatisation JIRA, jamais à la fusion de la PR.

Aucun nom retenu (champ, colonne ou statut) ne peut contenir de guillemet droit (`"`) : `deliver-config check` les refuse ; il se renomme dans le board, ou un autre se crée.

Avec github, pour chaque rôle, proposer l'option existante du champ de statut dont le nom correspond le mieux (rejoué : la valeur actuelle de `statuses`), les autres options, ou une nouvelle option à créer. Les options à créer se créent en une fois, après accord : `deliver-board add-options <owner> <numéro> <champ> <nom>…`. Expliquer avant l'accord que les options existantes sont conservées avec leur identifiant, et que les cartes du board gardent leur statut.

Avec jira, chaque rôle prend le nom d'un statut des colonnes du board : proposer celui dont le nom correspond le mieux (rejoué : la valeur actuelle de `statuses`), puis les autres. Poser une colonne, c'est faire la transition vers ce statut. Un statut manquant se crée dans JIRA et s'ajoute à une colonne du board, puis `/deliver:setup` se relance : le plugin ne le crée pas.

## 5. Assignee

Tickets que la boucle lance : tout le monde (recommandé, clé `assignee` absente), moi (`@me`), ou une personne ; rejoué, la valeur actuelle en premier. Une personne : avec github, son login ; avec jira, `deliver-board jira-users <site> <recherche>` propose les comptes (`accountId`, `displayName`), et l'`accountId` choisi est écrit. Avec github, un login ou `@me` seulement (`deliver-config check` refuse le reste). Le filtre ne vaut que pour lancer une nouvelle livraison : une livraison commencée continue si son ticket change d'assignee.

## 6. Commandes et conventions

Détecter dans le dépôt comment il se construit, se teste et se lance : README, CONTRIBUTING, AGENTS.md ou CLAUDE.md, Makefile, scripts de `package.json`, `composer.json`, autres lanceurs de tâches (justfile, Taskfile, scripts de `bin/` ou `scripts/`), fichiers de CI. Proposer une valeur pour chaque clé ; rejoué, la valeur actuelle est le défaut. Chaque commande est une ligne de shell lancée par `deliver-run <nom> [arguments…]` à la racine du worktree courant (`$1`, `$2`… y lisent les arguments), avec `DELIVER_ROOT` (racine du dépôt principal) et `DELIVER_WORKTREE` (racine du worktree courant) dans l'environnement ; une commande facultative absente rend le code 78 (EX_CONFIG), compris comme « rien à faire ». Un script du dépôt s'appelle de préférence par `"$DELIVER_ROOT"/…` : un worktree parti d'une branche plus ancienne, qui ne l'a pas encore, le trouve quand même.

Expliquer chaque commande avec son appelant et ses arguments :

- `worktreeSetup` (facultative) : `/deliver:manual`, à l'entrée d'une nouvelle livraison, dans le nouveau worktree ; prépare son environnement (dépendances, services, données de démonstration), sans gêner celui du dépôt principal. Sans argument.
- `resume` (facultative) : `/deliver:manual`, à la reprise d'une livraison ; redémarre l'environnement du worktree. Sans argument.
- `stop` (facultative) : `/deliver:manual --auto`, à une pause ; arrête l'environnement du worktree. Sans argument.
- `verify` (**obligatoire**) : `/deliver:manual`, vérification finale avant la PR ; tout ce qui doit passer (lint, types, tests). Sans argument.
- `e2e` (facultative) : `/deliver:manual`, vérification finale, quand un parcours utilisateur change ; test de bout en bout. Sans argument.
- `testUrls` (facultative) : `/deliver:manual`, rapport ; affiche les adresses où tester la livraison. Arguments : les chemins des pages touchées (`$1`, `$2`…, ou `"$@"`).
- `reviewUrl` (facultative) : `deliver-tick`, à chaque passage, pour un worktree dont le ticket est dans la colonne du rôle `inReview` ; affiche une ligne, l'adresse de test. Sans argument.
- `teardown` (facultative) : `deliver-clean`, avant la suppression d'un worktree, lancée dans ce worktree ; supprime son environnement (services, volumes). Argument : le chemin du worktree (`$1`). Un échec garde le worktree.

Puis les autres clés :

- `conventions` : fichiers et dossiers qui font foi pour le code (instructions des agents, conventions, spec fonctionnelle), lus au cadrage de chaque livraison.
- `taskWorktreeLinks` : chemins (dépendances installées, par exemple) liés par lien symbolique du worktree de livraison vers les worktrees de tâche des sous-agents, jamais commités.
- `branchPrefixes` : types de branche permis (défaut `feat`, `fix`, `chore`, `docs`, `refactor`).
- `loop` : `interval` (format de `/loop`, défaut `5m`), `maxParallel` (livraisons simultanées, défaut `2`), `stallMinutes` (minutes sans activité avant de passer une session dans la colonne du rôle `needsHuman`, défaut `45`).
- `language` : `fr`, seule langue des textes.

## 7. Écrire `.claude/deliver.json`

Composer le fichier en JSON indenté de deux espaces, clés dans cet ordre : `tracker`, `board` (avec github : `owner`, `number`, `statusField` ; avec jira : `site`, `project`, `number`), `assignee` s'il y en a un, `statuses` (`ready`, `inProgress`, `needsHuman`, `inReview`, `done`), `loop` (`interval`, `maxParallel`, `stallMinutes`), `commands` (`worktreeSetup`, `resume`, `stop`, `verify`, `e2e`, `testUrls`, `reviewUrl`, `teardown`, seulement celles qui ont une valeur), `conventions`, `taskWorktreeLinks`, `branchPrefixes`, `language`. Montrer le diff avec le fichier actuel (ou le fichier entier s'il n'existe pas) ; aucun changement : le dire et passer à la suite. Écrire après accord, puis `deliver-config check` et `deliver-status --check`, sorties relayées. Un échec : corriger avec l'utilisateur et recommencer cette étape.

## 8. Permissions de `.claude/settings.json`

Proposer d'ajouter à `permissions.allow` :

- `Bash(deliver-config *)`, `Bash(deliver-run *)`, `Bash(deliver-tick *)`, `Bash(deliver-status *)`, `Bash(deliver-clean *)`, `Bash(deliver-progress *)`, `Bash(deliver-board *)`, `Bash(deliver-issue *)` ;
- `Bash(gh pr create *)`, `Bash(gh pr view *)`, `Bash(gh pr list *)` : seulement ce que les sessions lancent elles-mêmes ; jamais `Bash(gh project *)`, `Bash(gh issue *)`, `Bash(gh api *)` ni `Bash(curl *)`, trop larges (les appels au board et aux tickets passent par les exécutables `deliver-*`) ;
- `Bash(claude agents *)`, `Bash(claude --version)` ;
- si l'utilisateur le veut, les exécutables qu'appellent les commandes du projet (`Bash(<outil> *)`).

`Bash(deliver-issue *)` remplace `Bash(gh issue view *)`, `Bash(gh issue comment *)` et `Bash(gh issue list *)` : les sessions lisent et commentent le ticket par `deliver-issue`. Déjà présentes, ces anciennes entrées restent ; le dire, l'utilisateur peut les retirer lui-même.

Et à `permissions.deny` : `Bash(git push --force *)`, `Bash(git push -f *)`, `Bash(git reset --hard *)`, `Bash(git clean *)`, `Bash(gh pr merge *)`.

Fusionner avec le fichier existant sans rien retirer ni réordonner (entrées déjà présentes gardées, doublons évités, autres clés intactes). Montrer le diff, écrire après accord ; refus : ne rien écrire et passer à la suite.

## 9. Fin

Résumé court : système de tickets, board (avec github : propriétaire, numéro, champ ; avec jira : site, projet, board), colonnes par rôle, assignee, commandes configurées, fichiers écrits ou laissés tels quels. Puis l'étape suivante : `/deliver:auto` pour livrer les tickets de la colonne du rôle `ready`, ou `/deliver:manual <réf>` (`#68`, `PROJ-12`) pour un seul ticket.
