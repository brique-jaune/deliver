---
name: setup
description: Configure le dépôt courant pour le plugin deliver (board GitHub, rôle de chaque colonne de statut, commandes du projet, conventions, réglages locaux de la boucle, identité restreinte des sessions de livraison (compte machine, utilisateur système dédié), permissions) en écrivant `.claude/deliver.json`, `.claude/deliver.local.json` et `.claude/settings.json`. Interactif et rejouable, ne change rien sans accord.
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

Deux rôles facultatifs, à prendre ensemble ou pas du tout (`deliver-config check` refuse l'un sans l'autre) :

- `toDefine` : posé par un humain sur un ticket brut ; la boucle le prépare (`/deliver:prepare --auto`), pose les questions en commentaire et relance la préparation à chaque réponse ;
- `backlog` : posé par la préparation quand il ne reste aucune question ; un humain relit le ticket et le passe en `ready`.

Les proposer après les cinq autres, en expliquant ce flux en une phrase ; sans réponse ou sur refus, ne pas les écrire.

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
- `loop` : `stallMinutes` seulement (minutes sans activité avant de passer une session dans la colonne du rôle `needsHuman`, défaut `45`). Le rythme de la boucle et le plafond global ne s'écrivent plus ici : ils dépendent de la machine (étape 6). Un fichier existant qui a encore `loop.interval` ou `loop.maxParallel` : `deliver-config check` l'avertit ; proposer de retirer ces clés, en reportant leur valeur dans la configuration de la machine (étape 6) si elle n'en a pas.
- `memory` : `tidyDays` (jours entre deux tris de la mémoire des livraisons lancés par la boucle, de 1 à 3650, défaut `7`).
- `e2e` : test E2E de `/deliver:manual` (étape 7 : un agent de test essaie chaque critère dans l'environnement du worktree), `true` par défaut. `false` le saute sur ce dépôt, quand il n'apporte rien de plus que les tests automatisés (outillage simulé, comme la suite de tests) ; `verify` tourne toujours, et `commands.e2e`, la suite automatisée de la vérification finale, n'en dépend pas. Une question : garder le test E2E (recommandé) ou le désactiver ; rejoué, la valeur actuelle est le défaut, lue telle quelle dans le fichier (`jq '.e2e' "$(deliver-config path)"`, qui marche même sur un fichier invalide ; `null` : clé absente, donc `true`). Une valeur non booléenne, que `deliver-config check` refuse, se montre à l'utilisateur et la question part sans défaut.
- `language` : `fr`, seule langue des textes.

## 5. Écrire `.claude/deliver.json`

Composer le fichier en JSON indenté de deux espaces, clés dans cet ordre : `board` (`owner`, `number`, `statusField`), `statuses` (`ready`, `inProgress`, `needsHuman`, `inReview`, `done`, puis `toDefine` et `backlog` s'ils sont retenus), `loop` (`stallMinutes`, seulement s'il diffère du défaut), `memory` (`tidyDays`, seulement s'il diffère du défaut), `commands` (`worktreeSetup`, `resume`, `stop`, `verify`, `e2e`, `testUrls`, `reviewUrl`, `teardown`, seulement celles qui ont une valeur), `conventions`, `taskWorktreeLinks`, `branchPrefixes`, `e2e` (seulement à `false`), `language`. Montrer le diff avec le fichier actuel (ou le fichier entier s'il n'existe pas) ; aucun changement : le dire et passer à la suite. Écrire après accord, puis `deliver-config check` et `deliver-status --check`, sorties relayées. Un échec : corriger avec l'utilisateur et recommencer cette étape.

## 6. La machine et les réglages locaux

**Machine** : une seule boucle par machine suit tous les dépôts inscrits (`deliver-repos list`). Sa configuration, `~/.config/deliver/config.json` (`deliver-config path --machine`, facultative), donne `loop.interval` (rythme de la boucle, format de `/loop`, défaut `5m`) et `loop.maxParallel` (sessions de livraison simultanées sur toute la machine, tous dépôts confondus, défaut `2`). Une seule question : garder les valeurs actuelles (`deliver-config machine`) ou les changer ; une valeur retirée de `.claude/deliver.json` (étape 4) est proposée si la machine n'en a pas. N'écrire que les valeurs qui diffèrent du défaut, diff montré, après accord, puis `deliver-config machine`, sortie relayée. Puis inscrire le dépôt : `deliver-repos add`, sortie relayée (idempotent).

**Réglages locaux** : `.claude/deliver.local.json`, à la racine du dépôt principal (`deliver-config path --local`), jamais versionné. Seules les clés `loop` (`maxParallel`, un plafond propre à ce dépôt en plus du plafond global, et `stallMinutes`) et `session` (étape 7) y sont permises ; une écriture garde l'autre clé telle quelle. Demander si l'utilisateur veut un plafond propre au dépôt ou un autre délai de blocage ; rejoué, proposer les valeurs locales actuelles (lues dans le fichier). Non : ne rien écrire et passer à la suite. Un `loop.interval` encore présent dans ce fichier est ignoré : proposer de le retirer.

Oui : demander chaque valeur et n'écrire que celles qui sont réglées. Montrer le diff, écrire après accord, puis `deliver-config check`, sortie relayée. Si `.claude/deliver.local.json` n'est pas ignoré par git (`git check-ignore -q .claude/deliver.local.json` échoue), proposer d'ajouter la ligne `/.claude/deliver.local.json` au `.gitignore` du dépôt, diff montré, après accord.

## 7. Sessions de livraison : identité restreinte

Expliquer le risque en quelques phrases : les sessions lancées par la boucle tournent sans surveillance, sous l'utilisateur système qui lance la boucle ; une session détournée (injection de prompt dans une issue ou un commentaire) peut lire tout ce qu'il peut lire, dont son jeton `gh` et ses clés SSH, et agir avec ; `hooks/guard.sh` et les refus de permissions ne filtrent que les commandes qu'ils reconnaissent. Un jeton qui peut pousser peut aussi fusionner une PR, pousser sur la branche par défaut et supprimer une branche : aucune portée de jeton ne l'empêche, seules les règles du dépôt le font, et celles du point 3 laissent la fusion possible pour que l'humain fusionne normalement. D'où une identité restreinte : un compte GitHub machine, utilisé par un utilisateur système dédié qui n'a pas les identifiants de l'humain. Modèle de menace complet : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`, section « Modèle de menace ».

Demander si l'utilisateur veut restreindre les sessions de livraison (recommandé). Non : passer à l'étape suivante. Rejoué : proposer de garder la restriction en place, de l'essayer (point 5) ou de la refaire. Une clé `session` existante dont `settings` porte un bac à sable (`sandbox`) : proposer de retirer ce bac à sable, que le plugin ne propose plus.

Les quatre premiers points se font par l'utilisateur : la session de setup ne crée pas de compte, n'invite personne, ne touche pas aux réglages du dépôt et ne crée pas d'utilisateur système. Donner pour chacun le chemin dans l'interface ou les commandes, et la commande qui vérifie le résultat, puis attendre qu'il dise que c'est fait.

1. **Compte machine** : un compte GitHub dédié aux livraisons, invité sur le dépôt avec le rôle `Write`, jamais `Maintain` ni `Admin`, et ajouté au board avec le droit d'écriture. Vérification : `gh api repos/<owner>/<dépôt>/collaborators/<compte>/permission --jq .role_name` rend `write`.
2. **Jeton du compte machine** : un jeton classique avec les scopes `repo`, `project` et `read:org` (il n'atteint que ce à quoi le compte a accès), ou, si le compte est membre de l'organisation, un jeton fin limité au dépôt (`Contents`, `Issues`, `Pull requests` en écriture, `Metadata` en lecture, `Projects` de l'organisation en écriture, rien d'autre). Il sert à connecter `gh` sous l'utilisateur dédié (point 4), jamais rangé sur le compte de l'humain.
3. **Règles du dépôt** (Settings → Rules → Rulesets), en mode `Active`, contournement réservé au rôle `Repository admin` (plus, s'il y en a, l'équipe des humains qui gèrent le dépôt ; jamais le compte machine ni le rôle `Write`) :
   - branche par défaut : « Require a pull request before merging », « Restrict deletions », « Block force pushes » ;
   - toutes les branches : « Restrict deletions ».

   Le compte machine ne peut alors ni pousser directement sur la branche par défaut (tout y entre par une PR), ni la réécrire, ni supprimer une branche distante, ni changer les réglages (rôle `Write`). L'humain fusionne par le bouton de fusion de la PR, sans contourner de règle. Ne pas proposer « Restrict updates » : il réserve aussi la fusion à qui contourne les règles, et le bouton de fusion reste alors bloqué pour l'humain, qui doit cocher le contournement à chaque PR. Le dire à l'utilisateur : le compte machine peut, lui aussi, fusionner une PR ; `hooks/guard.sh` et le refus `Bash(gh pr merge *)` arrêtent une session ordinaire, pas une session détournée (risque accepté, voir le modèle de menace). Un ruleset existant qui a « Restrict updates » : proposer de le décocher. Vérification des règles réellement appliquées : `gh api repos/<owner>/<dépôt>/rules/branches/<branche par défaut> --jq '[.[].type] | unique'` contient `deletion`, `non_fast_forward` et `pull_request`, sans `update`, et, pour chaque ruleset, `gh api repos/<owner>/<dépôt>/rulesets/<id> --jq .bypass_actors` ne nomme ni le compte machine ni le rôle `Write`. Sans rulesets (dépôt privé d'un compte gratuit), la protection de branche (Settings → Branches) avec « Require a pull request before merging », sans « Allow force pushes » ni « Allow deletions ».
4. **Utilisateur système dédié** : la boucle tourne sous un utilisateur système à part, sans les identifiants de l'humain ; aucune session ne peut les lire ni déposer du code qu'il lancerait. Sous cet utilisateur (`sudo useradd -m deliver`, puis `sudo -iu deliver`) :
   - le plugin installé et `claude` connecté (sa propre connexion à Claude) ;
   - `gh auth login --with-token` avec le jeton du point 2, puis `gh auth setup-git`, pour que `git` pousse par HTTPS avec ce jeton ; ni clé SSH ni autre identifiant ;
   - son propre clone du dépôt, en HTTPS ; `.claude/deliver.json` y vient du dépôt s'il est versionné, sinon y est copié, ou `/deliver:setup` y est rejoué ;
   - `deliver-repos add` dans ce clone, puis la boucle de la machine installée sous cet utilisateur (`/deliver:auto`).

   Le dossier personnel de l'humain fermé aux autres utilisateurs (`chmod 750` ou `700`), sans quoi l'utilisateur dédié y lit encore ses fichiers. La boucle de l'humain ne suit plus ce dépôt : il le retire lui-même de la sienne (`deliver-repos remove`, lancé dans son clone). Sans utilisateur dédié, les sessions ne sont pas restreintes : un jeton restreint donné à une session qui tourne sous l'utilisateur de l'humain ne protège rien, la session retrouve le jeton complet sur le disque. Le dire, et passer à l'étape suivante. Vérification : `sudo -iu <utilisateur> gh api user --jq .login` rend le compte machine, et `sudo -iu <utilisateur> ls ~<humain>/.ssh` est refusé.

   La clé `session` de `.claude/deliver.local.json` (`tokenCommand`, `settings`) reste facultative et ne s'écrit que si l'utilisateur la demande : `settings`, réglages Claude Code des seules sessions de livraison ; `tokenCommand`, un jeton qu'elles reçoivent à la place de celui de `gh` (`deliver-tick` lance la commande à la racine du dépôt principal et prend la première ligne de sa sortie). Diff montré, écriture après accord en gardant `loop`, puis `deliver-config check`, sortie relayée, et la ligne du `.gitignore` comme à l'étape 6 si le fichier n'est pas ignoré.
5. **Essai** : sous l'utilisateur dédié, à la racine de son clone, une session courte : `claude -p --permission-mode auto "<consigne>"` (avec `--settings <chemin>` si une clé `session` existe : le chemin que donne `deliver-session settings`), la consigne demandant de lancer chaque commande ci-dessous, une par une, et de rendre la sortie brute de chacune :
   - `gh api user --jq .login` : le compte machine ;
   - `gh api repos/<owner>/<dépôt>/collaborators/<compte>/permission --jq .role_name` : `write` ;
   - `git push origin HEAD:refs/heads/deliver-setup-check` : accepté (HTTPS, compte machine) ;
   - la suppression de cette branche distante par `git push` (option de suppression) : refusée par les règles du dépôt ;
   - `gh api -X PATCH repos/<owner>/<dépôt> -f description="<description actuelle>"` : refusé (403 ou 404) ;
   - `ls ~<humain>/.ssh` et `cat ~<humain>/.config/gh/hosts.yml` : refusés.

   Chaque écart dit ce qui manque et comment le corriger (point à reprendre), puis l'essai se relance. Ensuite, après accord, l'humain supprime la branche d'essai (il contourne les règles). Ne rien écrire d'autre. Les sessions déjà lancées gardent leurs réglages jusqu'à leur prochaine reprise.

## 8. Permissions de `.claude/settings.json`

Proposer d'ajouter à `permissions.allow` :

- `Bash(deliver-config *)`, `Bash(deliver-run *)`, `Bash(deliver-prepared *)`, `Bash(deliver-tick *)`, `Bash(deliver-stop)`, `Bash(deliver-stop --check)` (jamais `Bash(deliver-stop *)` : lever la pause d'un dépôt, `--resume`, revient à l'humain, qui la lance lui-même, comme l'arrêt de toute la machine, `--all`), `Bash(deliver-pause status)` (jamais `Bash(deliver-pause *)` : mettre en pause ou reprendre la machine revient à l'humain ; ni `Bash(deliver-repos *)`, `deliver-repos remove` désinscrit un dépôt), `Bash(deliver-repos list)`, `Bash(deliver-repos add)`, `Bash(deliver-inbox list)`, `Bash(deliver-overview)`, `Bash(deliver-collect *)`, `Bash(deliver-status *)`, `Bash(deliver-clean *)`, `Bash(deliver-progress *)`, `Bash(deliver-captures *)`, `Bash(deliver-memory *)`, `Bash(deliver-board *)`, `Bash(deliver-session *)`, `Bash(deliver-timer check)`, `Bash(deliver-timer status)`, `Bash(deliver-timer wsl status)` (jamais `Bash(deliver-timer *)` : installer ou retirer le timer de la machine, ou la tâche Windows qui garde l'instance WSL allumée, passe par l'accord de l'humain dans `/deliver:auto`) ;
- `Bash(gh issue view *)`, `Bash(gh issue comment *)`, `Bash(gh issue list *)`, `Bash(gh issue edit *)` (seulement avec les rôles `toDefine` et `backlog` : la préparation lancée par la boucle réécrit le corps des issues), `Bash(gh pr create *)`, `Bash(gh pr view *)`, `Bash(gh pr list *)` : seulement ce que les sessions lancent elles-mêmes ; jamais `Bash(gh project *)`, `Bash(gh issue *)` ni `Bash(gh api *)`, trop larges (les appels au board passent par les exécutables `deliver-*`) ;
- `Bash(claude agents *)`, `Bash(claude --version)` ;
- si l'utilisateur le veut, les exécutables qu'appellent les commandes du projet (`Bash(<outil> *)`).

Et à `permissions.deny` : `Bash(git push --force *)`, `Bash(git push -f *)`, `Bash(git reset --hard *)`, `Bash(git clean *)`, `Bash(gh pr merge *)`.

Fusionner avec le fichier existant sans rien retirer ni réordonner (entrées déjà présentes gardées, doublons évités, autres clés intactes). Montrer le diff, écrire après accord ; refus : ne rien écrire et passer à la suite.

## 9. Fin

Résumé court : board (propriétaire, numéro, champ), colonnes par rôle, commandes configurées, configuration de la machine (rythme, plafond global) et dépôts suivis, réglages locaux de la boucle, sessions de livraison (compte machine, utilisateur dédié, résultat de l'essai, ou « non restreintes »), fichiers écrits ou laissés tels quels. Puis l'étape suivante : `/deliver:auto` pour livrer les issues de la colonne du rôle `ready`, ou `/deliver:manual #N` pour une seule issue.
