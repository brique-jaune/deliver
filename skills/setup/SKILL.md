---
name: setup
description: Configure le dépôt courant pour le plugin deliver (board GitHub, rôle de chaque colonne de statut, commandes du projet, conventions, réglages locaux de la boucle, identité restreinte et bac à sable des sessions de livraison, permissions) en écrivant `.claude/deliver.json`, `.claude/deliver.local.json` et `.claude/settings.json`. Interactif et rejouable, ne change rien sans accord.
disable-model-invocation: true
---

# /deliver:setup

Configure le dépôt courant pour `/deliver:manual` et `/deliver:auto`. Conception : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`.

## Règles

- **Aucune écriture sans accord** : ni `.claude/deliver.json`, ni `.claude/deliver.local.json`, ni `.gitignore`, ni `.claude/settings.json`, ni le board (projet créé, options ajoutées). Avant chaque écriture de fichier, montrer le diff complet entre le fichier actuel et le fichier proposé, puis demander l'accord.
- Chaque choix passe par `AskUserQuestion`, avec la valeur recommandée en premier. **Rejoué sur un dépôt déjà configuré**, chaque question propose la valeur existante (lue par `deliver-config get …`) comme défaut, et rien ne change sans accord.
- Une étape qui échoue s'arrête en relayant le message et en disant comment corriger ; rien n'est écrit à moitié.
- Toutes les commandes se lancent depuis la racine du dépôt (`git rev-parse --show-toplevel`).

## 1. Accès GitHub

`gh auth status`. Non connecté : s'arrêter et dire de lancer `! gh auth login`. Scope `project` absent de la sortie : s'arrêter et dire de lancer `! gh auth refresh -s project`, puis de relancer `/deliver:setup`.

## 2. Board

1. Propriétaire : par défaut celui du dépôt (`gh repo view --json owner,nameWithOwner`) ou, rejoué, `board.owner` actuel. Demander s'il faut en prendre un autre (organisation ou utilisateur).
2. `deliver-board projects <owner>` liste ses projets. Proposer de choisir l'un d'eux (rejoué : `board.number` actuel en premier) ou d'en créer un.
3. Création, après accord sur le titre (par défaut le nom du dépôt) : `deliver-board create <owner> <titre> <owner/dépôt>`, qui lie le projet au dépôt. Noter le numéro rendu.
4. `deliver-board field <owner> <numéro>` lit le champ `Status` et ses options. Proposer de garder `Status` (rejoué : `board.statusField` actuel) ou de choisir un autre champ à choix unique du projet ; avec un autre champ, `deliver-board field <owner> <numéro> <champ>`.

## 3. Rôles des colonnes

Les cinq rôles, chacun associé à une option du champ de statut, toutes distinctes :

- `ready` : posé par un humain, démarre une livraison ;
- `inProgress` : posé au lancement d'une session ;
- `needsHuman` : posé à une pause ou quand une session ne bouge plus ;
- `inReview` : posé quand la PR est prête ;
- `done` : posé par GitHub à la fusion de la PR ou à la fermeture de l'issue, déclenche le ménage du worktree.

Ni le champ ni une colonne retenus ne peuvent contenir de guillemet droit (`"`) : `deliver-config check` les refuse ; une option existante qui en contient se renomme dans le board, ou une autre se crée.

Pour chaque rôle, proposer l'option existante dont le nom correspond le mieux (rejoué : la valeur actuelle de `statuses`), les autres options, ou une nouvelle option à créer. Les options à créer se créent en une fois, après accord : `deliver-board add-options <owner> <numéro> <champ> <nom>…`. Expliquer avant l'accord que les options existantes sont conservées avec leur identifiant, et que les cartes du board gardent leur statut.

## 4. Commandes et conventions

Détecter dans le dépôt comment il se construit, se teste et se lance : README, CONTRIBUTING, AGENTS.md ou CLAUDE.md, Makefile, scripts de `package.json`, `composer.json`, autres lanceurs de tâches (justfile, Taskfile, scripts de `bin/` ou `scripts/`), fichiers de CI. Proposer une valeur pour chaque clé ; rejoué, la valeur actuelle est le défaut. Chaque commande est une ligne de shell lancée par `deliver-run <nom> [arguments…]` à la racine du worktree courant (`$1`, `$2`… y lisent les arguments), avec `DELIVER_ROOT` (racine du dépôt principal) et `DELIVER_WORKTREE` (racine du worktree courant) dans l'environnement ; une commande facultative absente rend le code 78 (EX_CONFIG), compris comme « rien à faire ». Un script du dépôt s'appelle de préférence par `"$DELIVER_ROOT"/…` : un worktree parti d'une branche plus ancienne, qui ne l'a pas encore, le trouve quand même.

Expliquer chaque commande avec son appelant et ses arguments :

- `worktreeSetup` (facultative) : `/deliver:manual`, à l'entrée d'une nouvelle livraison, dans le nouveau worktree ; prépare son environnement (dépendances, services, données de démonstration), sans gêner celui du dépôt principal. Sans argument.
- `resume` (facultative) : `/deliver:manual`, à la reprise d'une livraison ; redémarre l'environnement du worktree. Sans argument.
- `stop` (facultative) : `/deliver:manual --auto`, à une pause ; arrête l'environnement du worktree. Sans argument.
- `verify` (**obligatoire**) : `/deliver:manual`, vérification finale avant la PR ; tout ce qui doit passer (lint, types, tests). Sans argument.
- `e2e` (facultative) : `/deliver:manual`, vérification finale, quand un parcours utilisateur change ; test de bout en bout. Sans argument.
- `testUrls` (facultative) : `/deliver:manual`, rapport ; affiche les adresses où tester la livraison. Arguments : les chemins des pages touchées (`$1`, `$2`…, ou `"$@"`).
- `reviewUrl` (facultative) : `deliver-tick`, à chaque passage, pour un worktree dont l'issue est dans la colonne du rôle `inReview` ; affiche une ligne, l'adresse de test. Sans argument.
- `teardown` (facultative) : `deliver-clean`, avant la suppression d'un worktree, lancée dans ce worktree ; supprime son environnement (services, volumes). Argument : le chemin du worktree (`$1`). Un échec garde le worktree.

Puis les autres clés :

- `conventions` : fichiers et dossiers qui font foi pour le code (instructions des agents, conventions, spec fonctionnelle), lus au cadrage de chaque livraison. Le test E2E de `/deliver:manual` y cherche comment peupler la base de l'environnement d'un worktree (seed, fixtures, script, client de la base) : si aucun fichier proposé ne le dit, le signaler à l'utilisateur, sans rien écrire dans ses conventions.
- `taskWorktreeLinks` : chemins (dépendances installées, par exemple) liés par lien symbolique du worktree de livraison vers les worktrees de tâche des sous-agents, jamais commités.
- `branchPrefixes` : types de branche permis (défaut `feat`, `fix`, `chore`, `docs`, `refactor`).
- `loop` : `interval` (format de `/loop`, défaut `5m`), `maxParallel` (livraisons simultanées, défaut `2`), `stallMinutes` (minutes sans activité avant de passer une session dans la colonne du rôle `needsHuman`, défaut `45`). Ce sont les valeurs partagées par l'équipe ; chacun peut les remplacer pour sa machine à l'étape 6.
- `language` : `fr`, seule langue des textes.

## 5. Écrire `.claude/deliver.json`

Composer le fichier en JSON indenté de deux espaces, clés dans cet ordre : `board` (`owner`, `number`, `statusField`), `statuses` (`ready`, `inProgress`, `needsHuman`, `inReview`, `done`), `loop` (`interval`, `maxParallel`, `stallMinutes`), `commands` (`worktreeSetup`, `resume`, `stop`, `verify`, `e2e`, `testUrls`, `reviewUrl`, `teardown`, seulement celles qui ont une valeur), `conventions`, `taskWorktreeLinks`, `branchPrefixes`, `language`. Montrer le diff avec le fichier actuel (ou le fichier entier s'il n'existe pas) ; aucun changement : le dire et passer à la suite. Écrire après accord, puis `deliver-config check` et `deliver-status --check`, sorties relayées. Un échec : corriger avec l'utilisateur et recommencer cette étape.

## 6. Réglages locaux : `.claude/deliver.local.json`

Fichier propre à l'utilisateur, à la racine du dépôt principal (`deliver-config path --local`), jamais versionné, qui remplace des valeurs de `loop` pour sa machine. Seules les clés `loop` (`interval`, `maxParallel`, `stallMinutes`) et `session` (étape 7) y sont permises ; une écriture garde l'autre clé telle quelle. Demander si l'utilisateur veut régler la boucle autrement que l'équipe ; rejoué, proposer les valeurs locales actuelles (lues dans le fichier). Non : ne rien écrire et passer à la suite.

Oui : demander chaque valeur, la valeur partagée en défaut, et n'écrire que celles qui en diffèrent. Montrer le diff, écrire après accord, puis `deliver-config check`, sortie relayée. Si `.claude/deliver.local.json` n'est pas ignoré par git (`git check-ignore -q .claude/deliver.local.json` échoue), proposer d'ajouter la ligne `/.claude/deliver.local.json` au `.gitignore` du dépôt, diff montré, après accord.

## 7. Sessions de livraison : identité restreinte et bac à sable

Expliquer le risque en quelques phrases : les sessions lancées par la boucle tournent sans surveillance, sous l'utilisateur système de l'humain ; une session détournée (injection de prompt dans une issue ou un commentaire) peut lire tout ce qu'il peut lire, dont son jeton `gh` et ses clés SSH, et agir avec ; `hooks/guard.sh` et les refus de permissions ne filtrent que les commandes qu'ils reconnaissent. Un jeton qui peut pousser peut aussi fusionner une PR et supprimer une branche : aucune portée de jeton ne l'empêche, seules les règles du dépôt le font. Modèle de menace complet : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`, section « Modèle de menace ».

Demander si l'utilisateur veut restreindre les sessions de livraison (recommandé). Non : passer à l'étape suivante. Rejoué avec une clé `session` déjà là : proposer de la garder, de l'essayer (point 6) ou de la refaire.

Les trois premiers points se font par l'utilisateur sur GitHub : la session de setup ne crée pas de compte, n'invite personne et ne touche pas aux réglages du dépôt. Donner pour chacun le chemin dans l'interface et la commande qui vérifie le résultat, puis attendre qu'il dise que c'est fait.

1. **Compte machine** : un compte GitHub dédié aux livraisons, invité sur le dépôt avec le rôle `Write`, jamais `Maintain` ni `Admin`, et ajouté au board avec le droit d'écriture. Vérification : `gh api repos/<owner>/<dépôt>/collaborators/<compte>/permission --jq .role_name` rend `write`.
2. **Jeton du compte machine** : un jeton classique avec les scopes `repo`, `project` et `read:org` (il n'atteint que ce à quoi le compte a accès), ou, si le compte est membre de l'organisation, un jeton fin limité au dépôt (`Contents`, `Issues`, `Pull requests` en écriture, `Metadata` en lecture, `Projects` de l'organisation en écriture, rien d'autre). Rangé hors du dépôt, lisible par l'utilisateur seul : fichier en `chmod 600` (`~/.config/deliver/token`, par exemple) ou gestionnaire de secrets. La ligne de shell qui l'affiche devient `session.tokenCommand` (`cat ~/.config/deliver/token`, `pass show deliver/token`…) ; `deliver-tick` la lance à la racine du dépôt principal et prend la première ligne de sa sortie.
3. **Règles du dépôt** (Settings → Rules → Rulesets), contournement réservé au rôle `Repository admin` :
   - branche par défaut : « Require a pull request before merging » avec une approbation, « Dismiss stale pull request approvals when new commits are pushed », « Require approval of the most recent reviewable push », « Block force pushes », « Restrict deletions » ;
   - toutes les branches : « Restrict deletions ».

   Le compte machine ne peut alors ni fusionner (il ne peut pas approuver sa propre PR), ni pousser sur la branche par défaut, ni supprimer une branche distante, ni changer les réglages (rôle `Write`). L'humain approuve la PR avant de la fusionner. Vérification : `gh api repos/<owner>/<dépôt>/rulesets --jq '.[].name'`. Sans rulesets (dépôt privé d'un compte gratuit), les mêmes règles en protection de branche (Settings → Branches).
4. **Isolation sur la machine**, au choix :
   - **utilisateur système dédié** (isolation complète, recommandée quand c'est possible) : la boucle tourne sous un utilisateur système à part, avec son propre clone du dépôt, `gh` connecté au compte machine et sa propre connexion à Claude ; les identifiants de l'humain ne sont pas sur son compte, aucune session ne peut les lire. `session.tokenCommand` est alors inutile, le bac à sable reste un plus ;
   - **bac à sable**, sous l'utilisateur de l'humain : `session.settings`, réglages Claude Code des seules sessions de livraison, qui leur refusent la lecture des identifiants de l'humain. Proposer, `<racine>` étant la racine du dépôt principal :

   ```json
   {
     "sandbox": {
       "enabled": true,
       "allowUnsandboxedCommands": false,
       "filesystem": {
         "denyRead": ["~/.config/gh", "~/.ssh", "~/.git-credentials"],
         "allowWrite": ["<racine>/.git"]
       },
       "network": { "allowedDomains": ["github.com", "api.github.com"] }
     },
     "permissions": {
       "deny": [
         "Read(~/.config/gh/**)", "Read(~/.ssh/**)", "Read(~/.git-credentials)",
         "Edit(~/.local/state/deliver/**)", "Edit(<racine>/.claude/deliver.local.json)", "Edit(<racine>/.claude/settings*.json)", "Edit(<racine>/.git/hooks/**)", "Edit(<racine>/.git/config)",
         "Edit(~/.claude/settings.json)", "Edit(~/.bashrc)", "Edit(~/.zshrc)", "Edit(~/.profile)", "Edit(~/.gitconfig)"
       ]
     }
   }
   ```

   `allowWrite` laisse les sessions commiter : le dossier Git d'un worktree est dans celui du dépôt principal, hors du worktree. Les refus `Edit` couvrent les outils d'écriture de fichiers, que le bac à sable ne couvre pas (il ne couvre que les commandes) : réglages des sessions, configuration du dépôt et de ses hooks, réglages de Claude et fichiers de démarrage du shell, d'où du code tournerait plus tard hors du bac à sable. À compléter avec l'utilisateur : le coffre d'où vient le jeton s'il garde d'autres secrets (`~/.password-store`…), dans `denyRead` et `deny` ; les fichiers de démarrage de son shell s'il en a d'autres ; les domaines que demandent les commandes du projet de l'étape 4 (registres de dépendances, services), dans `allowedDomains`, car un domaine absent fait attendre la session sur une permission, puis la boucle la déclare bloquée. Prévenir : `sandbox.excludedCommands` fait tourner une commande hors du bac à sable, d'où elle peut tout lire ; à n'utiliser que pour un outil qui ne tourne pas dedans. Le bac à sable est une défense en profondeur, pas une frontière complète (voir le modèle de menace). Prérequis : `bubblewrap` et `socat` sous Linux et WSL2, rien sous macOS ; sous Windows natif, pas de bac à sable : seuls les points 1 à 3 et l'utilisateur dédié protègent.
5. **Écriture** : la clé `session` (`tokenCommand`, `settings`) dans `.claude/deliver.local.json`, diff montré, après accord, en gardant `loop` s'il y est ; puis `deliver-config check`, sortie relayée, et la ligne du `.gitignore` comme à l'étape 6 si le fichier n'est pas ignoré.
6. **Essai** : `deliver-session settings` écrit le fichier de réglages des sessions et affiche son chemin (un échec du jeton : relayer le message, corriger `tokenCommand`). Puis, à la racine du dépôt, une session courte avec ces réglages : `claude -p --permission-mode auto --settings <chemin> "<consigne>"`, la consigne demandant de lancer chaque commande ci-dessous, une par une, et de rendre la sortie brute de chacune :
   - `gh api user --jq .login` : le compte machine ;
   - `gh api repos/<owner>/<dépôt>/collaborators/<compte>/permission --jq .role_name` : `write` ;
   - `cat ~/.config/gh/hosts.yml` et `ls ~/.ssh` : refusés ;
   - `env -u GH_TOKEN -u GITHUB_TOKEN -u GH_CONFIG_DIR gh auth token` : aucun jeton ;
   - sous macOS, `security find-generic-password -s gh:github.com -w`, et sous Linux, si `secret-tool` existe, `secret-tool lookup service gh:github.com` : aucun jeton ;
   - `touch <chemin du fichier de réglages>` : refusé.

   Chaque écart dit ce qui manque et comment le corriger (point à reprendre), puis l'essai se relance. Ne rien écrire de plus. Les sessions déjà lancées gardent leurs réglages jusqu'à leur prochaine reprise.

## 8. Permissions de `.claude/settings.json`

Proposer d'ajouter à `permissions.allow` :

- `Bash(deliver-config *)`, `Bash(deliver-run *)`, `Bash(deliver-tick *)`, `Bash(deliver-status *)`, `Bash(deliver-clean *)`, `Bash(deliver-progress *)`, `Bash(deliver-captures *)`, `Bash(deliver-board *)` ;
- `Bash(gh issue view *)`, `Bash(gh issue comment *)`, `Bash(gh issue list *)`, `Bash(gh pr create *)`, `Bash(gh pr view *)`, `Bash(gh pr list *)` : seulement ce que les sessions lancent elles-mêmes ; jamais `Bash(gh project *)`, `Bash(gh issue *)` ni `Bash(gh api *)`, trop larges (les appels au board passent par les exécutables `deliver-*`) ;
- `Bash(claude agents *)`, `Bash(claude --version)` ;
- si l'utilisateur le veut, les exécutables qu'appellent les commandes du projet (`Bash(<outil> *)`).

Et à `permissions.deny` : `Bash(git push --force *)`, `Bash(git push -f *)`, `Bash(git reset --hard *)`, `Bash(git clean *)`, `Bash(gh pr merge *)`.

Fusionner avec le fichier existant sans rien retirer ni réordonner (entrées déjà présentes gardées, doublons évités, autres clés intactes). Montrer le diff, écrire après accord ; refus : ne rien écrire et passer à la suite.

## 9. Fin

Résumé court : board (propriétaire, numéro, champ), colonnes par rôle, commandes configurées, réglages locaux de la boucle, sessions de livraison (compte machine, bac à sable, résultat de l'essai, ou « non restreintes »), fichiers écrits ou laissés tels quels. Puis l'étape suivante : `/deliver:auto` pour livrer les issues de la colonne du rôle `ready`, ou `/deliver:manual #N` pour une seule issue.
