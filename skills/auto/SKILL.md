---
name: auto
description: Lance une boucle locale qui livre en parallèle les issues GitHub de la colonne « prête » du board configuré (une session `/deliver:manual --auto` en arrière-plan par issue, chacune dans son worktree), avec pause dans la colonne « besoin d'un humain » seulement quand une livraison a besoin d'une intervention. La boucle tourne par un timer du système (systemd ou cron, sans session ni jeton) ou, à défaut, par /loop ; `stop` retire le timer.
argument-hint: "[tick | stop]"
disable-model-invocation: true
---

# /deliver:auto

Entrée : `$ARGUMENTS`

Conception : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`. Toute la logique du tri vit dans `deliver-tick` : ce skill ne fait que le lancer, ou le confier à un timer du système. Configuration : `.claude/deliver.json` du dépôt (`/deliver:setup` l'écrit).

## Deux façons de faire tourner la boucle

- **Timer système** (recommandé quand la machine en offre un) : `deliver-timer` installe un timer `systemd --user`, ou à défaut une ligne `cron`, qui lance `deliver-tick` toutes les `loop.interval` dans le dépôt principal, sans session Claude : un passage vide ne coûte aucun jeton, et la boucle tourne même sans session ouverte. Les comptes rendus vont dans le journal (`journalctl --user -u 'deliver-tick@<dépôt>.service'`) ou, avec `cron`, dans `~/.local/state/deliver/<dépôt>.log`.
- **`/loop`** (repli, quand ni `systemd --user` ni un démon `cron` ne tournent) : la session qui a lancé `/deliver:auto` relance `/deliver:auto tick` toutes les `loop.interval`, un tour de modèle par passage, tant qu'elle reste ouverte.

Les deux passent par le même verrou (`auto-deliver.lock`) : un `/deliver:auto tick` lancé à la main pendant un passage du timer sort aussitôt (« passage déjà en cours »).

## Sessions

Chaque session de livraison s'ouvre avec Remote Control actif (`claude --bg … --remote-control "deliver #N"`, comme `/rc`) et lance `/deliver:manual --auto #N` : elle se suit et se pilote aussi depuis claude.ai/code ou l'application mobile, sous le nom `deliver #N`. Le compte rendu d'un passage donne l'identifiant de la session à chaque lancement, reprise, livraison en cours ou en pause (`#N lancée (session <id>)`, `#N en cours (session <id>)`, `#N en pause (<colonne>, session <id>)`), celui que prennent `claude attach`, `logs` et `stop` ; pour une reprise qui démarre une copie, c'est l'identifiant de la copie. Au plus `loop.maxParallel` livraisons tournent en même temps.

## Statuts

L'état d'une livraison est la colonne de l'issue dans le board configuré (`board` : propriétaire, numéro du projet GitHub, champ de statut). Chaque colonne a un rôle ; son nom vient de `statuses` (`deliver-config get .statuses.<rôle>`). `deliver-status <N> <rôle>` la change (il ajoute l'issue au projet si elle n'y est pas) ; `deliver-status --check` vérifie que le board est lisible et que le champ a les cinq colonnes. Le jeton `gh` doit porter le scope `project` (`gh auth refresh -s project`).

- `ready` : posé par un humain, l'issue est à livrer. La boucle la prend, plus petit numéro d'abord.
- `inProgress` : une session travaille dessus (posé au lancement). Une issue dans cette colonne sans worktree `deliver-<N>` ni session `deliver #N` de ce dépôt est celle d'un humain : la boucle l'ignore. La boucle ne voit que les sessions du dépôt (`cwd` dans le dépôt principal ou l'un de ses worktrees) : la session `deliver #N` d'un autre dépôt n'est jamais rattachée, comptée ni arrêtée. Avec un worktree mais sans session (session morte), la boucle la reprend.
- `needsHuman` : la livraison attend une réponse en commentaire (pause, ou session sans activité depuis `loop.stallMinutes` minutes, signalée par `<!-- deliver:stalled -->`) ; l'humain répond puis remet l'issue dans la colonne du rôle `ready`, et la boucle reprend la livraison au passage suivant. La session en pause reste ouverte ; la boucle l'arrête puis reprend la même conversation (`claude --bg --resume <sessionId>` dans le worktree, avec `/deliver:manual --auto #N`), qui garde tout son contexte. Sans identifiant de session, elle lance une nouvelle session dans le worktree. Une session `busy` ou interactive n'est jamais arrêtée pour une reprise.
- `inReview` : posé par `/deliver:manual` une fois la PR ouverte et le rapport posté, sans attendre la CI : les checks de la PR se valident sur GitHub. La session finie est arrêtée, mais le worktree et son environnement restent, démarrés, pour tester avant de fusionner : la boucle continue de suivre l'issue, relance une retouche sur un conflit ou un commentaire (voir plus bas) et, si la commande `reviewUrl` est configurée, signale à chaque passage l'adresse de test (`#N en revue, à tester sur …`). Le rapport de `/deliver:manual` donne toutes les URLs de test (commande `testUrls`).
- `done` : posé par GitHub à la fusion de la PR ou à la fermeture de l'issue (ou par un humain). Au passage suivant, le ménage (`deliver-clean`) lance la commande `teardown` si elle est configurée, puis supprime le worktree et sa branche locale ; un échec de `teardown` garde le worktree. C'est le seul rôle qui déclenche ce ménage pour un worktree `deliver-<N>` ; un worktree sans numéro d'issue part quand sa PR est fusionnée ou fermée. Jamais un worktree aux changements non commités ou aux commits non poussés. Chaque passage signale un dossier `.claude/worktrees/deliver-*` absent de `git worktree list` (« orphelin <nom> : à supprimer à la main »), sans y toucher.

Surveillance de la PR (rôle `inReview`), tant qu'elle est ouverte et qu'aucune session ne tourne sur l'issue, à chaque passage et sur deux points seulement :

- un conflit avec `main` (état de fusion `CONFLICTING`) ;
- un commentaire d'un humain (auteur `OWNER`, `MEMBER` ou `COLLABORATOR`, corps sans marqueur `<!-- deliver:… -->`) sur l'issue ou la PR, ou une revue autre qu'une approbation sans texte, postés après le dernier commentaire `<!-- deliver:done -->` de l'issue (après l'ouverture de la PR s'il n'y en a pas).

L'un des deux relance la livraison en reprise dans son worktree (`#N en revue : conflit avec main, 2 commentaires, retouche lancée`), sous le plafond `loop.maxParallel`, et repasse l'issue en `inProgress` ; la reprise résout le conflit ou traite les commentaires, pousse sur la même PR et poste un nouveau rapport. La CI n'est pas surveillée : une CI cassée se signale en commentaire. PR fusionnée ou fermée : plus rien à surveiller. Remettre l'issue dans la colonne du rôle `ready` relance aussi une reprise.

## Sans argument : démarrer la boucle

1. Prérequis, chacun dans sa commande : `gh auth status`, `claude --version`. Un échec : s'arrêter en disant lequel et comment le corriger.
2. `deliver-config check`. Un échec : s'arrêter en relayant son message et en renvoyant vers `/deliver:setup`.
3. `deliver-status --check`. Un échec : s'arrêter en relayant son message (scope `project` manquant : `! gh auth refresh -s project` ; colonne absente : l'ajouter au champ de statut du board, ou relancer `/deliver:setup`).
4. `deliver-timer status`. Code 0 : un timer tourne déjà pour ce dépôt, à l'intervalle de la configuration. Relayer sa sortie, dire que la boucle tourne déjà sans session et que `/deliver:auto stop` la retire, puis s'arrêter : pas de premier passage, pas de `/loop` en plus. Code 3 : un timer est installé mais ne tourne pas, ou tourne à un autre intervalle que `loop.interval` ; relayer sa sortie et continuer : l'installation de l'étape 7 le remplace. Code 1 : aucun timer, continuer.
5. Un premier passage : `deliver-tick`, sortie relayée telle quelle.
6. `deliver-timer check`. Code 78 : aucun timer système ; relayer sa sortie et passer à l'étape 8. Code 0 : relayer sa sortie (mode possible et avertissements, WSL ou « linger ») et demander par `AskUserQuestion` : « Timer système (recommandé) » (la boucle tourne sans session ni jeton pour un passage vide, comptes rendus dans le journal ou un fichier) ou « `/loop` dans cette session ». Rien ne s'installe sans cet accord.
7. Timer accepté : `deliver-timer install`. Code 0 : relayer sa sortie telle quelle (où lire les comptes rendus, comment le retirer, avertissements), puis une ligne pour finir : la boucle tourne sans cette session, qui peut se fermer ; `claude agents` liste les livraisons et `claude attach <id>` en ouvre une. Fin. Un échec (vérification de `gh` ou `claude` hors d'un terminal, plugin absent du registre) : relayer son message, puis passer à l'étape 8 en le disant.
8. `/loop` : lancer la boucle par le skill `loop`, avec pour argument `<intervalle> /deliver:auto tick`, où `<intervalle>` est la valeur de `deliver-config get .loop.interval`. Une ligne pour finir : la boucle vit tant que cette session reste ouverte ; `claude agents` liste les livraisons et `claude attach <id>` en ouvre une.

## `stop` : retirer le timer

1. `deliver-timer status`. Code 1 : aucun timer pour ce dépôt ; le dire (une boucle `/loop` s'arrête avec la session qui l'a lancée), et s'arrêter.
2. Sinon, relayer sa sortie et demander l'accord par `AskUserQuestion` (« Retirer le timer » ou « Le garder »).
3. Accord : `deliver-timer remove`, sortie relayée. Les sessions de livraison en cours continuent ; plus aucun passage ne part tant que `/deliver:auto` n'est pas relancé.

## `tick` : un passage

Lancer `deliver-tick` et relayer sa sortie telle quelle, en une réponse courte (« Rien à faire. » si elle est vide). Rien d'autre : aucune lecture de code, aucune commande `gh`, `git` ou `claude` hors du script, aucune décision à la place du script. Un code de sortie non nul : relayer son message d'erreur, sans réessayer.
