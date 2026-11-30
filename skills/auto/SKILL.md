---
name: auto
description: Lance une boucle locale qui livre en parallèle les tickets (issues GitHub ou tickets JIRA) de la colonne « prête » du board configuré (une session `/deliver:manual --auto` en arrière-plan par ticket, chacune dans son worktree), avec pause dans la colonne « besoin d'un humain » seulement quand une livraison a besoin d'une intervention.
argument-hint: "[tick]"
disable-model-invocation: true
---

# /deliver:auto

Entrée : `$ARGUMENTS`

Conception : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`. Toute la logique du tri vit dans `deliver-tick` : ce skill ne fait que le lancer. Configuration : `.claude/deliver.json` du dépôt (`/deliver:setup` l'écrit).

Un ticket est une issue GitHub ou un ticket JIRA, selon `tracker`. `<id>` est son identifiant (`68`, `PROJ-12`), `<réf>` sa forme écrite (`#68`, `PROJ-12`).

## Sessions

Chaque session de livraison s'ouvre avec Remote Control actif (`claude --bg … --remote-control "deliver <réf>"`, comme `/rc`) et lance `/deliver:manual --auto <réf>` : elle se suit et se pilote aussi depuis claude.ai/code ou l'application mobile, sous le nom `deliver <réf>`. Le compte rendu d'un passage donne l'identifiant de la session à chaque lancement, reprise, livraison en cours ou en pause (`<réf> lancée (session <session>)`, `<réf> en cours (session <session>)`, `<réf> en pause (<colonne>, session <session>)`), celui que prennent `claude attach`, `logs` et `stop` ; pour une reprise qui démarre une copie, c'est l'identifiant de la copie. Au plus `loop.maxParallel` livraisons tournent en même temps.

## Statuts

L'état d'une livraison est la colonne du ticket dans le board configuré (`board` : projet GitHub et son champ de statut, ou board JIRA, dont chaque colonne affiche un statut). Chaque colonne a un rôle ; son nom vient de `statuses` (`deliver-config get .statuses.<rôle>`). `deliver-status <id> <rôle>` la change (GitHub : il ajoute l'issue au projet si elle n'y est pas ; JIRA : transition vers ce statut) ; `deliver-status --check` vérifie que le board est lisible et qu'il a les cinq colonnes, et, avec JIRA, que `JIRA_API_TOKEN` est dans l'environnement. Avec GitHub, le jeton `gh` doit porter le scope `project` (`gh auth refresh -s project`). Avec `assignee`, seuls les tickets de cette personne sont lancés.

- `ready` : posé par un humain, le ticket est à livrer. La boucle le prend, plus petit numéro d'abord.
- `inProgress` : une session travaille dessus (posé au lancement). Un ticket dans cette colonne sans worktree `deliver-<id>` ni session `deliver <réf>` est celui d'un humain : la boucle l'ignore. Avec un worktree mais sans session (session morte), la boucle le reprend.
- `needsHuman` : la livraison attend une réponse en commentaire (pause, ou session sans activité depuis `loop.stallMinutes` minutes, signalée par `<!-- deliver:stalled -->`) ; l'humain répond puis remet le ticket dans la colonne du rôle `ready`, et la boucle reprend la livraison au passage suivant. La session en pause reste ouverte ; la boucle l'arrête puis reprend la même conversation (`claude --bg --resume <sessionId>` dans le worktree, avec `/deliver:manual --auto <réf>`), qui garde tout son contexte. Sans identifiant de session, elle lance une nouvelle session dans le worktree. Une session `busy` ou interactive n'est jamais arrêtée pour une reprise.
- `inReview` : posé par `/deliver:manual` une fois la PR ouverte et le rapport posté, sans attendre la CI : les checks de la PR se valident sur GitHub. La session finie est arrêtée, mais le worktree et son environnement restent, démarrés, pour tester avant de fusionner : la boucle continue de suivre le ticket et, si la commande `reviewUrl` est configurée, signale à chaque passage l'adresse de test (`<réf> en revue, à tester sur …`). Le rapport de `/deliver:manual` donne toutes les URLs de test (commande `testUrls`).
- `done` : GitHub, posé à la fusion de la PR ou à la fermeture de l'issue (ou par un humain) ; JIRA, posé par un humain ou une automatisation JIRA, pas par la fusion de la PR. Au passage suivant, le ménage (`deliver-clean`) lance la commande `teardown` si elle est configurée, puis supprime le worktree et sa branche locale ; un échec de `teardown` garde le worktree. C'est le seul rôle qui déclenche ce ménage pour un worktree `deliver-<id>` ; un worktree sans ticket part quand sa PR est fusionnée ou fermée. Jamais un worktree aux changements non commités ou aux commits non poussés. Chaque passage signale un dossier `.claude/worktrees/deliver-*` absent de `git worktree list` (« orphelin <nom> : à supprimer à la main »), sans y toucher.

Une retouche après la PR (revue, CI cassée, conflit) : la signaler en commentaire (ticket ou PR), puis remettre le ticket dans la colonne du rôle `ready`.

## Sans argument : démarrer la boucle

1. Prérequis, chacun dans sa commande : `gh auth status`, `claude --version`. Un échec : s'arrêter en disant lequel et comment le corriger.
2. `deliver-config check`. Un échec : s'arrêter en relayant son message et en renvoyant vers `/deliver:setup`.
3. `deliver-status --check`. Un échec : s'arrêter en relayant son message (scope `project` manquant, avec GitHub : `! gh auth refresh -s project` ; `JIRA_API_TOKEN` absent, avec JIRA : l'exporter dans l'environnement, avec `JIRA_EMAIL` pour JIRA Cloud, puis relancer Claude Code ; colonne absente : l'ajouter au champ de statut du projet GitHub ou au board JIRA, ou relancer `/deliver:setup`).
4. Un premier passage : `deliver-tick`, sortie relayée telle quelle.
5. Lancer la boucle par le skill `loop`, avec pour argument `<intervalle> /deliver:auto tick`, où `<intervalle>` est la valeur de `deliver-config get .loop.interval`.
6. Une ligne pour finir : la boucle vit tant que cette session reste ouverte ; `claude agents` liste les livraisons et `claude attach <session>` en ouvre une.

## `tick` : un passage

Lancer `deliver-tick` et relayer sa sortie telle quelle, en une réponse courte (« Rien à faire. » si elle est vide). Rien d'autre : aucune lecture de code, aucune commande `gh`, `git`, `curl` ou `claude` hors du script, aucune décision à la place du script. Un code de sortie non nul : relayer son message d'erreur, sans réessayer.
