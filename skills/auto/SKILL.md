---
name: auto
description: Lance la boucle de la machine, qui livre en parallèle les issues GitHub de la colonne « prête » des boards de tous les dépôts inscrits (une session `/deliver:manual --auto` en arrière-plan par issue, chacune dans son worktree, sous un plafond commun à la machine), avec pause dans la colonne « besoin d'un humain » seulement quand une livraison a besoin d'une intervention. `stop` coupe les livraisons du dépôt courant (levée à part, par l'humain : `deliver-stop --resume`), `stop --all` celles de tous les dépôts suivis en mettant la machine en pause, `pause` et `resume` arrêtent ou relancent toute la machine.
argument-hint: "[tick | stop [--all] | pause | resume]"
disable-model-invocation: true
---

# /deliver:auto

Entrée : `$ARGUMENTS`

Conception : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`. Toute la logique du tri vit dans `deliver-tick`, le worker de la machine : ce skill ne fait que le lancer. Configuration : `.claude/deliver.json` de chaque dépôt (`/deliver:setup` l'écrit), et `~/.config/deliver/config.json` pour la machine (rythme `loop.interval`, plafond global `loop.maxParallel`).

## Une boucle par machine

Une seule boucle suit tous les dépôts inscrits dans le registre de la machine (`~/.config/deliver/repos`, `deliver-repos list`) et leurs boards. Un dépôt est suivi s'il est inscrit et que son dépôt principal a un `.claude/deliver.json` valide ; `/deliver:setup`, `/deliver:auto` et `deliver-tick` lancés dans un dépôt configuré l'inscrivent. `deliver-repos remove` le désinscrit ; retirer son `.claude/deliver.json` cesse aussi de le suivre.

À chaque passage, `deliver-tick` lit une fois chaque board (balayage), dépose dans l'inbox de la machine (`~/.local/state/deliver/inbox/`) les issues à examiner, puis les traite chacune dans son dépôt, avec sa configuration et ses worktrees. Le compte rendu préfixe chaque ligne de son dépôt (`acme/widgets#12 lancée (session …)`). Une autre source peut déposer une issue par `deliver-inbox add <owner>/<repo> <N> <source>` : le passage suivant relit sa colonne avant d'agir.

## Sessions

Chaque session de livraison s'ouvre avec Remote Control actif (`claude --bg … --remote-control "deliver <repo>#N"`, comme `/rc`) et lance `/deliver:manual --auto #N` : elle se suit et se pilote aussi depuis claude.ai/code ou l'application mobile, sous le nom `deliver <repo>#N` (nom du dépôt sans propriétaire ; l'ancien nom `deliver #N` reste reconnu). Le compte rendu d'un passage donne l'identifiant de la session à chaque lancement, reprise, livraison en cours ou en pause (`<owner>/<repo>#N lancée (session <id>)`, `… en cours (session <id>)`, `… en pause (<colonne>, session <id>)`), celui que prennent `claude attach`, `logs` et `stop` ; pour une reprise qui démarre une copie, c'est l'identifiant de la copie. Au plus `loop.maxParallel` de la machine livraisons tournent en même temps, tous dépôts confondus, et au plus `loop.maxParallel` de `.claude/deliver.local.json` dans un dépôt qui en règle un. Quand le plafond ne permet pas tout, les lancements se font tour à tour entre les dépôts, plus petit numéro d'abord dans chacun.

Avec la clé `session` de `.claude/deliver.local.json` d'un dépôt, chaque session de livraison de ce dépôt reçoit `--settings <fichier>` : le jeton du compte machine et ses réglages (bac à sable). Un jeton illisible arrête le passage pour ce dépôt (« <dépôt> : passage arrêté : jeton des sessions illisible (…) ») : relayer le message, sans réessayer. Mise en place : `/deliver:setup` ; modèle de menace : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`.

## Statuts

L'état d'une livraison est la colonne de l'issue dans le board de son dépôt (`board` : propriétaire, numéro du projet GitHub, champ de statut). Chaque colonne a un rôle ; son nom vient de `statuses` (`deliver-config get .statuses.<rôle>`). `deliver-status <N> <rôle>` la change (il ajoute l'issue au projet si elle n'y est pas) ; `deliver-status --check` vérifie que le board est lisible et que le champ a les cinq colonnes. Le jeton `gh` doit porter le scope `project` (`gh auth refresh -s project`).

- `ready` : posé par un humain, l'issue est à livrer. La boucle la prend, plus petit numéro d'abord dans chaque dépôt.
- `inProgress` : une session travaille dessus (posé au lancement). Une issue dans cette colonne sans worktree `deliver-<N>` ni session `deliver <repo>#N` (ou `deliver #N`) de ce dépôt est celle d'un humain : la boucle l'ignore. Une session appartient au dépôt où est son `cwd` (dépôt principal ou l'un de ses worktrees) : la session d'un autre dépôt n'est jamais rattachée à cette issue, mais compte sous le plafond global. Avec un worktree mais sans session (session morte), la boucle la reprend.
- `needsHuman` : la livraison attend une réponse en commentaire (pause, ou session sans activité depuis `loop.stallMinutes` minutes, signalée par `<!-- deliver:stalled -->`) ; l'humain répond puis remet l'issue dans la colonne du rôle `ready`, et la boucle reprend la livraison au passage suivant. La session en pause reste ouverte ; la boucle l'arrête puis reprend la même conversation (`claude --bg --resume <sessionId>` dans le worktree, avec `/deliver:manual --auto #N`), qui garde tout son contexte. Sans identifiant de session, elle lance une nouvelle session dans le worktree. Une session `busy` ou interactive n'est jamais arrêtée pour une reprise.
- `inReview` : posé par `/deliver:manual` une fois la PR ouverte et le rapport posté, sans attendre la CI : les checks de la PR se valident sur GitHub. La session finie est arrêtée, mais le worktree et son environnement restent, démarrés, pour tester avant de fusionner : la boucle continue de suivre l'issue, relance une retouche sur un conflit ou un commentaire (voir plus bas) et, si la commande `reviewUrl` est configurée, signale à chaque passage l'adresse de test (`<owner>/<repo>#N en revue, à tester sur …`). Le rapport de `/deliver:manual` donne toutes les URLs de test (commande `testUrls`).
- `done` : posé par GitHub à la fusion de la PR ou à la fermeture de l'issue (ou par un humain). Au passage suivant, le ménage (`deliver-clean`, dépôt par dépôt) lance la commande `teardown` si elle est configurée, puis supprime le worktree et sa branche locale ; un échec de `teardown` garde le worktree. C'est le seul rôle qui déclenche ce ménage pour un worktree `deliver-<N>` ; un worktree sans numéro d'issue part quand sa PR est fusionnée ou fermée. Jamais un worktree aux changements non commités ou aux commits non poussés. Chaque passage signale un dossier `.claude/worktrees/deliver-*` absent de `git worktree list` (« orphelin <nom> : à supprimer à la main »), sans y toucher.

Surveillance de la PR (rôle `inReview`), tant qu'elle est ouverte et qu'aucune session ne tourne sur l'issue, à chaque passage et sur deux points seulement :

- un conflit avec `main` (état de fusion `CONFLICTING`) ;
- un commentaire d'un humain (auteur `OWNER`, `MEMBER` ou `COLLABORATOR`, corps sans marqueur `<!-- deliver:… -->`) sur l'issue ou la PR, ou une revue autre qu'une approbation sans texte, postés après le dernier commentaire `<!-- deliver:done -->` de l'issue (après l'ouverture de la PR s'il n'y en a pas).

L'un des deux relance la livraison en reprise dans son worktree (`<owner>/<repo>#N en revue : conflit avec main, 2 commentaires, retouche lancée`), sous les plafonds, et repasse l'issue en `inProgress` ; la reprise résout le conflit ou traite les commentaires, pousse sur la même PR et poste un nouveau rapport. La CI n'est pas surveillée : une CI cassée se signale en commentaire. PR fusionnée ou fermée : plus rien à surveiller. Remettre l'issue dans la colonne du rôle `ready` relance aussi une reprise.

## Mémoire des livraisons

Les livraisons partagent une mémoire du dépôt (`deliver-memory`), lue au cadrage et complétée au rapport. Tous les `memory.tidyDays` jours (défaut 7), si elle a des notes et qu'une place est libre sous les plafonds, la boucle lance son tri dans une session `deliver memory` en arrière-plan, dans le dépôt principal (`/deliver:memory --auto`). Le tri passe avant les issues à lancer de son dépôt, pour qu'une file continue ne le retarde pas sans fin, et occupe une place tant qu'il tourne ; une session interactive du même nom n'est pas le tri. Le compte rendu dit `<dépôt> : mémoire : tri lancé`, `en cours`, `en attente (plafond)`, puis `tri fini`, avec le nombre de propositions pour les conventions s'il y en a : elles attendent un `/deliver:memory` lancé à la main. Une session de tri bloquée depuis `loop.stallMinutes` minutes est arrêtée. Le tri compte comme fait dès son lancement : le suivant part `memory.tidyDays` jours plus tard, même après un échec.

## Sans argument : démarrer la boucle

1. Prérequis, chacun dans sa commande : `gh auth status`, `claude --version`. Un échec : s'arrêter en disant lequel et comment le corriger.
2. `deliver-config check`. Un échec : s'arrêter en relayant son message et en renvoyant vers `/deliver:setup`. Des lignes `avertissement :` : les relayer et continuer.
3. `deliver-repos add` : inscrit le dépôt courant s'il ne l'est pas, sortie relayée. Un échec : s'arrêter en relayant son message.
4. `deliver-pause status`. Un échec : la machine est en pause ; s'arrêter en relayant son message, sans rien lancer : `/deliver:auto resume` la relance.
5. `deliver-stop --check`. Un échec : les livraisons de ce dépôt sont coupées par un arrêt d'urgence ; le dire en relayant son message (l'humain lève l'arrêt du dépôt par `deliver-stop --resume`, que `/deliver:auto resume` ne fait pas) et continuer : les autres dépôts livrent.
6. `deliver-status --check`. Un échec : s'arrêter en relayant son message (scope `project` manquant : `! gh auth refresh -s project` ; colonne absente : l'ajouter au champ de statut du board, ou relancer `/deliver:setup`).
7. Un premier passage : `deliver-tick`, sortie relayée telle quelle.
8. Lancer la boucle par le skill `loop`, avec pour argument `<intervalle> /deliver:auto tick`, où `<intervalle>` est la valeur de `deliver-config machine .loop.interval`. Cette session ne peut pas voir une boucle lancée dans une autre : deux boucles restent sans danger (un seul passage à la fois sur la machine), elles doublent seulement le rythme. Si une autre boucle tourne déjà, l'inscription suffisait.
9. Une ligne pour finir : la boucle vit tant que cette session reste ouverte et suit tous les dépôts inscrits (`deliver-repos list`) ; `claude agents` liste les livraisons et `claude attach <id>` en ouvre une ; `/deliver:auto stop` coupe les livraisons de ce dépôt, `/deliver:auto stop --all` celles de tous les dépôts suivis, `/deliver:auto pause` met toute la machine en pause sans couper les sessions en cours.

## `tick` : un passage

Lancer `deliver-tick`, depuis n'importe quel dossier, et relayer sa sortie telle quelle, en une réponse courte (« Rien à faire. » si elle est vide). Rien d'autre : aucune lecture de code, aucune commande `gh`, `git` ou `claude` hors du script, aucune décision à la place du script. Un code de sortie non nul : relayer son message d'erreur, sans réessayer.

## `stop` : arrêt d'urgence du dépôt

Lancer `deliver-stop` avec un délai de 300000 ms pour l'outil Bash (il attend jusqu'à une minute la fin d'un passage en cours dans ce dépôt), et relayer sa sortie telle quelle. Il pose le fichier de pause du dépôt (`<git-common-dir>/deliver.paused`), que chaque passage du worker respecte : rien n'est lancé, repris ni arrêté dans ce dépôt, les autres dépôts continuent ; arrête toutes les sessions de livraison en arrière-plan du dépôt (sous `deliver <repo>#N` comme sous `deliver #N`), `busy` comprises, aussitôt, puis attend la fin d'un passage en cours et arrête une seconde fois celles qu'il a lancées, sans toucher à celles d'un autre dépôt, aux sessions interactives (signalées) ni à une session au repos dont l'issue est déjà dans la colonne du rôle `needsHuman` (gardée pour reprendre sa conversation) ; remet dans la colonne du rôle `needsHuman` les issues coupées qui étaient en `inProgress` ou `ready`, et celles en `inProgress` dont le worktree n'a plus de session (seulement si la liste des sessions et les colonnes, relues après l'attente, sont sûres), avec un commentaire `<!-- deliver:stopped -->` qui dit comment les relancer (une issue coupée en plein travail dans une autre colonne garde sa colonne et reçoit le commentaire). Ce qu'il ne peut pas régler sûrement (colonne inconnue ou incertaine, session qui refuse de s'arrêter, refus de GitHub) est noté dans le fichier de pause et réglé par l'arrêt suivant ; la fin de la sortie liste ces issues notées, et `deliver-stop --resume` refuse tant qu'il en reste ; puis liste les worktrees, branches et PR restés en place. Rien n'est supprimé ni poussé.

Ne pas supprimer la tâche planifiée de la boucle : elle sert aussi les autres dépôts, et la pause du dépôt suffit. Rien d'autre : aucune suppression de worktree, de branche ni de PR, aucune commande `gh`, `git` ou `claude` hors du script. Un code de sortie non nul : relayer les lignes en échec (session à arrêter à la main, colonne ou commentaire non posés, board, sessions ou PR illisibles, verrou encore tenu, issues notées « à rendre par le prochain deliver-stop » et leur liste finale) et la ligne « Arrêt incomplet », sans réessayer : relancer l'arrêt, ou passer soi-même une issue en `needsHuman`, revient à l'humain, à qui le dire.

## `stop --all` : arrêt d'urgence de toute la machine

Lancer `deliver-stop --all` avec un délai de 600000 ms pour l'outil Bash (l'arrêt de chaque dépôt peut attendre jusqu'à une minute la fin d'un passage en cours), depuis n'importe quel dossier, et relayer sa sortie telle quelle. Il pose d'abord la pause de la machine (`~/.local/state/deliver/paused`, comme `pause`), puis fait l'arrêt d'urgence de `stop` dans chaque dépôt inscrit au registre qui a un `.claude/deliver.json` (même invalide : ses sessions s'arrêtent quand même), l'un après l'autre, chaque ligne préfixée par `<owner>/<repo> : ` : toutes ses sessions de livraison en arrière-plan, `busy` comprises, sous `deliver <repo>#N` comme sous `deliver #N`, jamais celles d'un dépôt non inscrit ; les issues remises en `needsHuman` avec le commentaire `<!-- deliver:stopped -->` ; ce qui reste en place, dépôt par dépôt. Un dépôt dont l'arrêt échoue (board illisible, `gh` en erreur) n'arrête pas les suivants : il est signalé, et la commande finit en code 1. Un dépôt absent est signalé et sauté.

Une fois l'arrêt d'un dépôt complet, la pause du dépôt qu'il vient de poser est retirée : la pause de la machine tient tous les dépôts, et `/deliver:auto resume` suffit à reprendre. Une pause du dépôt posée avant (par un `stop` du dépôt, ou à la main), un arrêt incomplet (issues notées) ou une pause de la machine qui n'a pas pu être posée gardent la pause du dépôt, et la sortie le dit : celle-là se lève par `deliver-stop --resume` dans le dépôt. Rien n'est supprimé ni poussé.

Comme pour `stop` : garder la tâche planifiée de la boucle, aucune commande `gh`, `git` ou `claude` hors du script ; un code de sortie non nul se relaie (lignes en échec, dépôts en échec, « Arrêt global incomplet »), sans réessayer : relancer l'arrêt revient à l'humain.

## `pause` : mettre la machine en pause

Lancer `deliver-pause on` et relayer sa sortie telle quelle. Il pose `~/.local/state/deliver/paused` : chaque passage du worker sort aussitôt en le disant, quel que soit son lanceur, et ne lance, reprend ni arrête rien dans aucun dépôt. Les sessions déjà lancées continuent : pour les couper toutes, `/deliver:auto stop --all` (ou `/deliver:auto stop` dans un dépôt). Si cette session a lancé la boucle (skill `loop`, avec `/deliver:auto tick`), la garder : la pause suffit.

## `resume` : lever la pause de la machine

`deliver-pause off`, sortie relayée : retire la pause de la machine s'il y en a une. Après un `stop --all`, les dépôts dont il a posé la pause n'en gardent plus ; ceux qui en gardent une (posée avant l'arrêt global, ou arrêt incomplet) sont nommés par la sortie (« <dépôt> reste en pause par un arrêt d'urgence ») : les relayer, leur levée revient à l'humain. Les issues coupées repartent quand l'humain les remet dans la colonne du rôle `ready`. Rien d'autre : l'arrêt d'urgence d'un dépôt a sa propre levée, séparée, `deliver-stop --resume`, que l'humain lance lui-même dans ce dépôt (`! deliver-stop --resume`) ; si `deliver-stop --check` est en échec ici, le dire, sans lancer `deliver-stop --resume` ni retirer le fichier soi-même. Ne pas relancer la boucle : `/deliver:auto` sans argument le fait.
