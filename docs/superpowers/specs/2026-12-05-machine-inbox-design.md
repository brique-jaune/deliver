# Une boucle par machine : registre de dépôts, inbox et worker unique

Conception de l'issue #26, validée le 2026-12-05 avec l'humain et relue par un relecteur à contexte neuf.

#### Intention

Aujourd'hui, `deliver` tourne avec une boucle par dépôt : chaque dépôt a sa session `/loop` (ou bientôt son timer), lit son board, compte ses livraisons et prend son verrou. Suivre plusieurs boards en parallèle sur une machine demande autant de boucles qui s'ignorent : le plafond `loop.maxParallel` compte par dépôt (deux dépôts à 2 livraisons font 4 sessions sur la machine), il n'y a ni vue d'ensemble ni arrêt global, et chaque nouvelle source de travail (webhooks de #24, rappels) devrait être branchée sur chaque boucle.

On passe à une boucle par machine, sur le modèle de l'article [Building always-on agents](https://claude.com/fr/resources/articles/building-always-on-agents) : des **collecteurs** déposent dans une **inbox** locale les issues à examiner, et un **worker unique** les traite sous un plafond de sessions commun à la machine. Chaque issue reste livrée dans son propre dépôt, avec sa configuration, ses conventions et ses worktrees, exactement comme aujourd'hui.

Écart assumé avec l'article : chez lui, l'inbox est la source de vérité. Ici, **le board reste la vérité** (ce sont les humains qui déplacent les cartes). L'inbox ne dit que « telle issue de tel dépôt est à examiner » ; le worker décide toujours sur l'état du board, jamais sur le contenu d'un élément. Conséquence voulue : vider l'inbox ne perd rien, le balayage suivant la remplit à nouveau.

#### Objectifs

- Une seule installation par machine suit tous les dépôts configurés et leurs boards, et livre leurs issues en parallèle.
- Un plafond de sessions de livraison pour toute la machine.
- Un point d'entrée unique pour toutes les sources de travail : balayage des boards aujourd'hui, webhooks (#24) et rappels demain, sans toucher au worker.
- Un traitement ciblé : une source qui signale une seule issue fait relire cette issue, pas tous les boards (gain d'appels à GitHub, visé par #24).

#### Hors périmètre

- Les collecteurs webhooks (#24) et les rappels : cette conception fixe seulement l'interface par laquelle ils déposent dans l'inbox.
- Le timer système (#16, réécrite ensuite) et l'arrêt d'urgence global (suite de #22).
- Un même dépôt suivi par deux boards : `board` reste un objet unique dans `deliver.json`.
- Un dépôt cloné deux fois sur la machine : on considère que ça n'arrive pas.
- Deux machines qui suivent le même board : déjà non géré aujourd'hui (elles lanceraient chacune la même issue), inchangé.
- Le stockage SQLite : écarté pour l'instant (voir Approches), possible plus tard derrière la même interface.

#### À ne pas faire (en plus de `docs/design.md`)

- Lancer une livraison sur la foi du seul contenu d'un élément de l'inbox, sans état du board récent.
- Dépasser le plafond global, même entre deux dépôts traités dans le même passage.
- Perdre une issue parce qu'un élément a disparu (plantage, inbox vidée) : le balayage doit toujours suffire à tout retrouver.
- Agir sur un dépôt dont la configuration est absente ou invalide.

#### Approches

- **A. Inbox en fichiers (retenue).** Un fichier par issue à examiner, nommé d'après le dépôt et l'issue : deux signaux sur la même issue retombent sur le même fichier. Tout reste en bash, sans dépendance, testable avec les tests et les stubs actuels. Pas de requêtes ni d'historique riche, inutiles au volume actuel.
- **B. Inbox SQLite.** Requêtes, historique, table de rappels. Écartée : `sqlite3` devient une dépendance, schéma à faire évoluer, tests plus lourds, sans besoin au volume actuel. Les collecteurs et le worker ne connaissant que « déposer / prendre », on pourra passer de A à B sans les toucher.
- **C. Pas d'inbox, une passe machine qui lit tous les boards.** Écartée : chaque réveil (webhook compris) relirait tous les boards, sans gain d'appels, et les rappels n'auraient pas d'endroit où vivre.

Choix de l'humain : A. Sur le périmètre : un collecteur par board qui route chaque issue vers son dépôt (couvre « plusieurs dépôts, chacun son board » et « un board pour plusieurs dépôts »).

#### Conception

#### Registre des dépôts

- `~/.config/deliver/repos` (`$XDG_CONFIG_HOME` s'il est posé) : une ligne par dépôt, `<chemin absolu du dépôt principal><TAB><owner>/<repo>`. Le nom du dépôt est mémorisé à l'inscription pour ne pas appeler `gh repo view` à chaque passage (décision de conception).
- Inscription automatique et idempotente : `/deliver:setup`, `/deliver:auto` et `deliver-tick` lancés dans un dépôt qui a un `.claude/deliver.json` l'inscrivent. Ainsi une boucle `/loop … /deliver:auto tick` lancée avant la mise à jour continue de livrer son dépôt sans geste (décision de conception, cohérente avec « suivi = configuré »). Un passage sans aucun dépôt suivi le dit en une ligne. Désinscription par une commande dédiée (par exemple `deliver-repos remove`).
- **Un dépôt est suivi s'il est inscrit et que son dépôt principal a un `.claude/deliver.json` valide.** Sans fichier : ignoré, c'est la façon de ne pas suivre un dépôt (choix de l'humain). Fichier invalide ou chemin absent : ignoré et signalé dans le compte rendu. Un arrêt temporaire passe par la pause du dépôt (#22).
- Les boards à lire se déduisent des `deliver.json` des dépôts suivis ; un board partagé par plusieurs dépôts n'est lu qu'une fois par balayage.

#### Configuration de la machine

- `~/.config/deliver/config.json`, facultatif : `loop.interval` (rythme du balayage, défaut `5m`), `loop.maxParallel` (plafond **global**, défaut 2). `AUTO_DELIVER_MAX` impose le plafond global. Écrit par `/deliver:setup` (une question sur la machine, valeur actuelle proposée) ou à la main.
- `loop.interval` et `loop.maxParallel` ne se lisent plus dans le `.claude/deliver.json` versionné : `docs/design.md` dit déjà que le rythme et le plafond dépendent de la machine, pas du dépôt. Présents dans un fichier existant, ils sont ignorés et signalés par un avertissement de `deliver-config check` et `show` (pas une erreur : un dépôt configuré ne doit pas cesser de livrer) ; `/deliver:setup` ne les écrit plus et propose de les retirer, en reportant leur valeur dans la configuration machine si celle-ci n'en a pas. Les défauts de `DELIVER_DEFAULTS` ne remplissent plus `loop.maxParallel` du dépôt, pour qu'on sache s'il est réglé (décision de conception).
- Un plafond **propre au dépôt**, en plus du global, se règle seulement dans `.claude/deliver.local.json` (`loop.maxParallel`, non versionné), et ne compte que s'il est réglé. `loop.stallMinutes` reste par dépôt, dans l'un ou l'autre fichier.
- `deliver-config show` affiche aussi les valeurs de la machine et leur origine.

#### Inbox

- Dossier `~/.local/state/deliver/inbox/` (`$XDG_STATE_HOME` s'il est posé).
- Un élément = un fichier nommé `<owner>__<repo>__<N>` (owner et repo en minuscules). Le nom porte toute l'identité : déposer deux fois la même issue ne crée pas de doublon.
- Contenu, informatif seulement : une ligne par dépôt du signal, `<heure UTC> <source> [<colonne vue>]`, écrite par ajout (`>>`, une ligne courte reste atomique). Une source qui vient de lire le board (le balayage) note la colonne vue et l'heure de lecture ; une source qui ne la connaît pas (webhook, rappel) n'en met pas.
- Interface unique pour les sources : `deliver-inbox add <owner>/<repo> <N> <source> [<colonne>]`. Aucune source n'écrit le dossier directement.
- Prise par le worker : déplacement atomique (`mv`) dans `inbox/processing/`, suppression une fois l'issue traitée. Au démarrage d'un passage, ce qui reste dans `processing/` (worker mort en route) revient dans l'inbox. Un signal arrivé pendant le traitement d'une issue recrée son fichier dans l'inbox : il sera traité dans le même passage, après le reste.

#### Collecteur : balayage des boards

- `deliver-collect boards` : pour chaque board distinct, une lecture paginée comme aujourd'hui (`gh api graphql`, `fieldValueByName`), sans filtre de dépôt côté serveur si le filtre `items(query:)` n'accepte pas plusieurs `repo:` (à vérifier par le constructeur), avec filtrage côté client sur les dépôts suivis qui pointent sur ce board.
- Dépose chaque issue ouverte d'un dépôt suivi dont la colonne a un rôle actif (`ready`, `inProgress`, `needsHuman`, `inReview`), avec la colonne vue. Dépose aussi les issues en `done` qui ont encore un worktree `deliver-<N>` (pour le ménage).
- Le balayage tourne à chaque passage du timer (`loop.interval`). Quand des collecteurs événementiels existeront (#24), le balayage pourra s'espacer : c'est hors de cette livraison, mais la configuration doit pouvoir distinguer plus tard le rythme du worker et celui du balayage.

#### Worker

`deliver-tick` devient le worker de la machine. Un passage :

1. Verrou machine `flock` non bloquant sur `~/.local/state/deliver/worker.lock` : un second passage sort aussitôt (« passage déjà en cours »). Même règle qu'aujourd'hui pour le descripteur et la variable transmis aux enfants.
2. Pause globale (`~/.local/state/deliver/paused`) : sortie immédiate, signalée en une ligne.
3. Retour de `processing/` dans l'inbox, puis balayage (collecteur ci-dessus).
4. Une seule lecture `claude agents --json`, sessions rattachées à leur dépôt par leur `cwd` (généralisation de `sessions_json` à tous les dépôts suivis ; une session hors de tout dépôt suivi ne compte pour aucun).
5. Traitement des éléments. Pour chacun :
   - dépôt non suivi ou en pause (#22) : élément supprimé, signalé une fois par dépôt ;
   - verrou du dépôt `<git-common-dir>/auto-deliver.lock` pris pendant le traitement de ses issues (nom inchangé, il protège aussi contre un `deliver-clean` ou une ancienne boucle lancés dans ce dépôt) ; s'il est tenu ailleurs, les éléments de ce dépôt restent pour le passage suivant ;
   - colonne : celle de l'élément si elle a été lue pendant ce passage, sinon une relecture ciblée de l'issue dans son board ;
   - mêmes règles de tri qu'aujourd'hui (« Tri à chaque passage », retouches après la PR, session bloquée, reprise), inchangées, dans le dépôt de l'issue ;
   - plafond : global, et du dépôt s'il est réglé. Une livraison compte dans les deux.
6. Ordre de lancement des issues `ready` quand le plafond ne permet pas tout : tour à tour entre les dépôts, plus petit numéro d'abord dans chaque dépôt (décision de conception : aucun dépôt n'affame les autres).
7. Ménage de chaque dépôt suivi, comme aujourd'hui (`deliver-clean` par dépôt, sous son verrou), worktrees sans numéro d'issue compris.

Compte rendu : une ligne par fait, préfixée du dépôt (`owner/repo#N lancée (session …)`).

#### Sessions

- Les sessions gardent leur commande actuelle, lancées depuis le dépôt de l'issue.
- Nom : `deliver <repo>#N` (nom du dépôt sans propriétaire) pour les nouvelles sessions, pour qu'on les distingue dans `claude agents` et Remote Control ; le rattachement accepte aussi l'ancien nom `deliver #N` dans le bon dépôt (décision de conception, revient sur la décision 1 de la PR #23, devenue gênante avec plusieurs dépôts sur une machine).

#### Lancement et commandes

- Cette livraison garde `/loop` comme seul lanceur. Le timer machine unique vient après, par #16 réécrite (lanceur stable hors du cache des plugins, détection de WSL, `PATH` explicite, repli cron, sans `WorkingDirectory` de dépôt).
- `/deliver:auto` lancé dans un dépôt : inscrit le dépôt, vérifie sa configuration et son board, fait un passage, puis lance `/loop`. Il ne peut pas voir une boucle lancée dans une autre session : deux `/loop` restent sans danger grâce au verrou machine, ils doublent seulement le rythme (décision de conception).
- `/deliver:auto tick` lance le worker de la machine, depuis n'importe quel dossier.
- Pause par dépôt : celle de #22, respectée par le worker. Pause globale : `/deliver:auto pause` pose `~/.local/state/deliver/paused`, `/deliver:auto resume` le retire ; le hook refuse ces gestes depuis une session de livraison, comme pour la pause de #22. L'arrêt d'urgence **global** (couper les sessions de tous les dépôts) n'est pas dans cette livraison : suite de #22, dans une issue à part.
- `deliver-stop` (#22) reconnaît les sessions sous les deux noms (`deliver #N` et `deliver <repo>#N`) : à adapter ici, puisque cette livraison introduit le nouveau nom.

#### Ordre

Cette livraison part de `main` **après la fusion de #22** : elle s'appuie sur sa pause par dépôt et sur `deliver-stop`, que sa branche (`feat/emergency-stop`) modifie largement.

#### Contraintes

- Bash, `jq`, `gh`, `git`, `flock`, comme aujourd'hui ; aucune nouvelle dépendance.
- Les règles de `docs/design.md` restent vraies, sauf « Pas d'issue d'un autre dépôt que celui de la boucle », remplacée par le routage vers le dépôt inscrit.
- Ne changer ni les marqueurs de commentaires ni le nom du verrou `auto-deliver.lock`.
- Tests dans `tests/` avec les stubs existants : registre, inbox (dédoublonnage, retour de `processing/`), routage multi-dépôts, plafond global et par dépôt, ordre tour à tour, pauses, verrou de dépôt tenu ailleurs.

#### Effets sur le backlog

- #16 : réécrite pour un timer machine, livrée après celle-ci. Le travail de la branche locale `feat/system-timer` (worktree `deliver-16`) est réutilisable pour le lanceur, WSL et le repli cron ; son modèle par dépôt (`deliver-tick@.service`, journal par dépôt) est abandonné.
- #22 : à fusionner avant celle-ci ; sa pause par dépôt s'intègre au worker. Pause globale ici ; arrêt d'urgence global dans une nouvelle issue, suite de #22.
- #17 : un seul timer à rendre durable.
- #24 : devient un collecteur qui appelle `deliver-inbox add` pour l'issue concernée.
- #20 : le compte rendu couvre plusieurs dépôts.

#### Laissé au constructeur

- Le découpage en exécutables (`deliver-repos`, `deliver-inbox`, `deliver-collect`) et ce qui reste dans `lib/deliver.sh`.
- La requête ciblée qui relit la colonne d'une seule issue.
- Le filtre serveur multi-dépôts de `items(query:)`, s'il existe.
- Le texte exact des lignes de compte rendu, dans le style actuel.

