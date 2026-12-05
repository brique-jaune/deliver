# Conception du plugin `deliver`

## Intention

Poser une issue GitHub dans la colonne « prête » d'un projet GitHub suffit pour qu'une PR prête à fusionner arrive, sans lancer la livraison à la main ni attendre qu'une livraison finisse pour commencer la suivante. Quand une livraison a besoin d'un humain, elle le dit sur l'issue et s'arrête ; elle reprend seule une fois la réponse donnée.

Le plugin est générique : il ne connaît ni l'outillage ni les conventions du dépôt cible. Tout ce qui en dépend passe par `.claude/deliver.json` (voir `README.md`).

## Hors périmètre

- Aucune fusion, jamais : la fusion revient à l'humain.
- Pas d'exécution dans le cloud : la boucle tourne sur la machine qui porte le dépôt. Machine éteinte ou session de la boucle fermée : plus rien ne part, rien ne se perd, la boucle reprend où les colonnes en sont quand on la relance.
- Pas d'issue d'un autre dépôt que celui de la boucle, même si le board en contient.
- Traduction : les textes (skills, commentaires d'issue, messages) sont en français, `language` vaut `fr`.

## À ne pas faire

- Lancer deux fois la même issue en même temps.
- Toucher l'arbre de travail du dépôt principal, que l'utilisateur et ses autres sessions utilisent.
- Reprendre une issue sortie de « besoin d'un humain » sans relire les commentaires : la livraison repart des réponses, pas de son ancienne idée.
- Laisser des worktrees orphelins s'accumuler une fois l'issue terminée.
- Changer un marqueur de commentaire (`<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->`, `<!-- deliver:stopped -->`, `<!-- deliver:e2e -->`, `<!-- deliver:done -->`, `<!-- deliver:questions -->`, et `<!-- deliver:prepared sha=… at=… -->` en tête d'un corps d'issue), le nom du verrou (`auto-deliver.lock`) ou celui du fichier de pause (`deliver.paused`).
- Changer le dossier de la mémoire (`deliver-memory/` dans le dossier Git commun) ou le nom de la session de tri (`deliver memory`) : les notes déjà écrites seraient perdues, et une session de tri en cours ne serait plus reconnue.
- Supprimer, réécrire ou renommer la branche des captures (`deliver-e2e-captures`) : les commentaires de test E2E déjà postés pointent sur ses commits.
- Remplacer la liste des options du champ de statut sans leurs identifiants : la mutation `updateProjectV2Field` remplace toute la liste, et une option renvoyée sans son `id` est recréée, ce qui retire leur statut aux cartes.

## Orchestration

Une session Claude en arrière-plan par issue : `claude --bg -w deliver-<N> -n "deliver #<N>" --permission-mode auto --remote-control "deliver #<N>" "/deliver:manual --auto #<N>"`. C'est une session complète dans son worktree : sous-agents, visible dans `claude agents`, ouvrable à distance. La boucle ne fait que trier et lancer : elle reste légère.

Écartés : les sous-agents de la session de la boucle (un sous-agent ne lance pas de sous-agents, le contexte de la boucle enfle) et l'exécution dans le cloud (pas d'accès à l'outillage local).

Avec la clé `session` des réglages locaux, chaque lancement et chaque reprise reçoit aussi `--settings <fichier>`, le fichier de réglages des sessions de livraison (voir « Modèle de menace »).

## Colonnes du board (seul état durable)

L'état d'une livraison est la valeur du champ de statut (`board.statusField`) de l'issue dans le board. Les colonnes sont désignées par rôle ; leurs noms viennent de la configuration.

| Rôle | Posé par | Sens |
|---|---|---|
| `ready` | l'humain | à livrer |
| `inProgress` | la boucle, au lancement, et `/deliver:manual` à l'entrée | une session travaille dessus |
| `needsHuman` | `/deliver:manual --auto` devant un blocage réel, ou la boucle sur une session bloquée | besoin d'une intervention : questions en commentaire, attente d'une réponse |
| `inReview` | `/deliver:manual`, PR prête | à tester puis fusionner : la session s'arrête, le worktree reste en place, la boucle signale son adresse de test (`reviewUrl`) à chaque passage et relance une retouche sur un conflit ou un commentaire |
| `done` | GitHub à la fusion de la PR ou à la fermeture de l'issue, ou l'humain | terminé : le passage suivant supprime le worktree |

`/deliver:auto` vérifie au démarrage que le board est lisible et que les cinq colonnes existent (`deliver-status --check`). Une colonne se pose par `deliver-status <N> <rôle>`, qui ajoute l'issue au board si elle n'y est pas.

## Tri à chaque passage

Avant tout, même avant de lire la configuration, puis de nouveau une fois le verrou pris, `deliver-tick` sort en une ligne si la boucle est en pause (voir « Arrêt d'urgence »). Sinon, il lit les issues ouvertes du dépôt dans le board et les sessions (`claude agents --json`). Cette liste couvre toute la machine : seules restent les sessions du dépôt, celles dont le `cwd` est dans le même dépôt Git (dépôt principal ou l'un de ses worktrees, où qu'il soit et même par un lien symbolique, mais pas un autre dépôt imbriqué dessous), ou sous le dépôt principal quand ce dossier n'existe plus. Une session sans `cwd` n'appartient à aucun dépôt. Ainsi la boucle d'un dépôt ne rattache, ne compte et n'arrête jamais la session `deliver #N` d'un autre dépôt, qui a pu prendre le même numéro. Le filtre vit dans `sessions_json`, que le ménage partage. Parmi ces sessions, une session compte pour une issue si son `cwd` est dans le worktree `deliver-<N>` ou si elle s'appelle `deliver #N`, qu'elle soit interactive ou en arrière-plan : une livraison lancée à la main n'est jamais doublée.

- `needsHuman` : ignorée (le compte rendu dit « en pause », avec la session s'il y en a une).
- `inProgress` sans worktree `deliver-<N>` ni session : le travail d'un humain, ignoré.
- `inProgress` avec worktree mais sans session : la session est morte (machine redémarrée, plantage). Elle est relancée comme une reprise.
- `inProgress` avec session : rien, sauf si elle est bloquée (voir plus bas).
- `ready` : à lancer, nouvelle livraison si le worktree n'existe pas, reprise sinon, dans la limite du plafond, plus petit numéro d'issue d'abord ; l'issue passe en `inProgress`.
- Une session en pause reste ouverte (`claude agents` la liste, en `blocked` ou `done`) : quand son issue revient en `ready`, si elle tourne en arrière-plan et n'est pas `busy`, la boucle l'arrête et reprend la même conversation (`claude --bg --resume <sessionId>` dans le worktree) au lieu d'en ouvrir une nouvelle ; elle occupe déjà sa place sous le plafond. Une session interactive ou `busy` n'est jamais arrêtée pour une reprise.
- Toute autre colonne : ignorée. Une session en arrière-plan finie (`state: done`) dont l'issue n'est ni `inProgress` ni `ready` est arrêtée (`claude stop`), ce qui libère sa place.

Lecture du board : `gh api graphql --paginate` sur `repositoryOwner(login:)` (organisation ou utilisateur, par le fragment `ProjectV2Owner`), `projectV2(number:)`, `items(query:)` par pages de 100, avec pour chaque élément le numéro et le dépôt de l'issue et la valeur du champ de statut par `fieldValueByName(name: board.statusField)`. Pas de `gh project item-list` : il nomme les champs d'après leur nom en camelCase (`status` pour `Status`), ce qui casse sur un champ personnalisé ou non ASCII. Les filtres restent côté serveur : `is:issue is:open repo:<dépôt>` pour le tri, `is:issue repo:<dépôt> "<champ>":"<colonne done>"` pour le ménage, champ et colonne entre guillemets (la configuration refuse un `"` dans ces noms) ; la colonne est revérifiée ensuite dans la réponse. Une erreur de `gh`, une page sans liste d'éléments ou un propriétaire introuvable font échouer la lecture, et le passage s'arrête sans rien changer.

Plafond : `loop.maxParallel` livraisons actives, c'est-à-dire des worktrees `deliver-*` avec une session, qu'elle vienne de la boucle ou d'une livraison manuelle, plus les sessions du dépôt nommées `deliver #N` ailleurs que dans ces worktrees, une place par numéro d'issue, plus la session de tri de la mémoire en arrière-plan quand elle tourne (voir « Mémoire des livraisons »). Une autre session du dépôt principal ne compte pas, ni aucune session d'un autre dépôt.

Retouches après la PR : tant que la PR est ouverte et qu'aucune session ne tourne sur l'issue, chaque passage lit son état de fusion et ses commentaires (`gh pr list --head <branche>`, `gh issue view N --json comments`). Un conflit avec `main`, ou un commentaire d'un humain (`OWNER`, `MEMBER`, `COLLABORATOR`, sans marqueur `<!-- deliver:… -->`) ou une revue autre qu'une approbation sans texte postés après le dernier rapport `<!-- deliver:done -->`, relance la livraison dans son worktree et passe l'issue en `inProgress`. Le dernier rapport sert de repère : la reprise en poste un nouveau, même quand rien ne change, et relit les commentaires juste avant pour n'en perdre aucun. C'est pourquoi la livraison ne poste que des commentaires marqués et ne répond jamais dans les fils de revue. La CI n'est pas surveillée : une CI cassée se signale en commentaire. Remettre l'issue en `ready` relance aussi une reprise. La reprise lit les commentaires de l'issue, la revue et les commentaires de la PR, corrige et pousse sur la même PR (jamais de push forcé, conflits par fusion de la branche principale), puis remet l'issue en `inReview` avec un nouveau rapport.

## Test E2E

Avant la PR (étape 7 de `/deliver:manual`, après la documentation et avant la vérification finale), la livraison essaie sa fonctionnalité comme un utilisateur, dans l'environnement de son worktree : elle peuple la base de cet environnement avec les données qu'il faut pour atteindre chaque critère (par les moyens du projet que disent les conventions, sinon par son code), essaie chaque acceptance criterion (critères déduits de l'issue si elle n'est pas préparée) par le chemin de l'utilisateur, et constate le résultat. Un écart se corrige (test qui le reproduit, puis code), se rejoue, et les corrections passent par une relecture à contexte neuf ; un écart insoluble est un blocage réel (question, ou « Pause » en `--auto`). Le tableau des essais (AC testé, procédure, résultat, conformité) part dans un nouveau commentaire de l'issue marqué `<!-- deliver:e2e -->`, que la boucle ne compte pas comme une demande de retouche ; chaque passage de l'étape en poste un nouveau. Les données restent dans l'environnement du worktree pour les essais de l'humain.

Les corrections tournent en tours bornés : un tour traite tous les écarts ouverts (correction, rejeu, relecture à contexte neuf des seules corrections du tour), et l'étape en fait au plus 2 après le premier passage. Seuls un critère encore non conforme et un point majeur de la relecture ouvrent le tour suivant ; un point majeur, c'est un critère non tenu, une régression, une perte de données ou un risque de sécurité, définition donnée au relecteur dans son brief. Un point mineur ne se corrige pas, ne se rejoue pas, ne se relit pas : il va dans le rapport, sous « Suites possibles ». Au bout du tour 2, l'étape se clôt sans ouvrir de tour de plus (seule une correction que `verify` exige à la vérification finale peut encore toucher un critère, rejoué sans relecture) : un critère encore non tenu garde « Non conforme » (aucune PR ne le dit conforme) et va, avec les points majeurs restants, dans la PR et le rapport, sous « Défauts connus » ; la PR dit alors `Refs #N` au lieu de `Closes #N`, et l'humain tranche avant de fusionner. Les critères déduits d'une issue non préparée décrivent un comportement que l'utilisateur voit, jamais toutes les entrées possibles d'un réglage, et un écart sur un cas limite que l'issue ne nomme pas va lui aussi sous « Suites possibles » sans ouvrir de tour. La comparaison visuelle de la vérification finale a le même plafond, compté à part, et le commentaire de suivi affiche le tour en cours (« tour 2/2 »). Raison : un relecteur à contexte neuf trouve presque toujours un nouveau cas limite, et sans plafond deux livraisons ont enchaîné sept et huit corrections de détail sur des critères déjà conformes, jusqu'à ce que l'humain les arrête.

Les données et les essais partent dans un sous-agent à contexte neuf, pour la même raison que la relecture : la session qui a écrit le code s'ancrerait sur ses choix. Elle prend parmi les agents disponibles celui qui se présente comme un agent de test (E2E, recette, QA, acceptance), qui connaît souvent mieux l'outillage d'essai du dépôt, et à défaut `general-purpose` ; l'agent ne touche pas au code, la session corrige les écarts et relance un nouvel agent pour les rejouer.

Une livraison qui change l'interface laisse des captures de preuve, montrées dans une section dépliable du commentaire ; une refacto ou un ajout côté serveur n'en a pas, même essayé par une page : rien de visible n'a changé, la capture ne prouverait rien de plus que le tableau. GitHub n'offre aucune API pour joindre une image à un commentaire : `deliver-captures` les pousse sur une seule branche orpheline de origin, `deliver-e2e-captures` (dossier `issue-<N>/<heure UTC>/`), construite par la plomberie de git dans un index temporaire pour ne toucher ni la branche du travail ni son index, et rend des URLs figées sur le commit (`blob/<sha>/…?raw=true`, affichées aussi dans un dépôt privé pour qui y a accès). La branche n'est jamais fusionnée ni supprimée par le ménage : un ancien commentaire garderait des images cassées. Écartés : commiter les captures sur la branche du travail (elles finiraient dans `main`), une branche par issue (le dépôt se couvrirait de branches), les assets de release.

Placé avant la vérification finale pour que `verify` couvre les corrections qu'il entraîne. Aucune commande de configuration dédiée : les données dépendent du ticket, pas du dépôt, et le moyen de les écrire relève des conventions du dépôt cible ; `commands.e2e` reste la suite automatisée du projet, lancée à la vérification finale.

## Mémoire des livraisons

Chaque livraison repartait de zéro : ce qu'une session apprenait sur le dépôt (piège de l'outillage, commande qui échoue, convention implicite, retour de revue récurrent) se perdait. Une mémoire durable, découpée en fichiers, le garde pour les suivantes, avec une règle : ne garder que ce qu'on ne peut pas relire ailleurs.

- **Où** : `<git-common-dir>/deliver-memory/` du dépôt cible, comme le verrou : hors de tout arbre de travail (le dépôt principal n'est jamais touché), jamais versionné, commun au dépôt principal et à tous ses worktrees, sans ligne à ajouter au `.gitignore`. Tout passe par `deliver-memory`, qui écrit sous un verrou `flock` propre au dossier : les sessions n'écrivent jamais dans ce dossier elles-mêmes. Écartés : un dossier non versionné à la racine du dépôt principal (il apparaît dans l'arbre de travail de l'utilisateur), la mémoire automatique de Claude Code (rangée par dossier de session, donc par worktree).
- **Forme** : une note par fichier `<nom>.md`, première ligne le résumé ; `index.md`, régénéré à chaque écriture ou retrait, liste les résumés et se lit à chaque cadrage ; le détail ne se lit qu'à la demande. Les plafonds (30 notes, résumé de 150 caractères, note de 1 500 octets) gardent l'index court et forcent les pointeurs (`chemin:ligne`, `#N`, PR) plutôt que la copie ; une note de plus est refusée tant que le tri n'a pas fait de place.
- **Écriture** : `/deliver:manual`, avant son rapport, à chaque livraison et à chaque retouche après la PR, note ce qu'il aurait voulu savoir avant de commencer, ou rien ; il réécrit une note du même sujet plutôt que d'en créer une autre, et corrige ou retire une note que la livraison a trouvée fausse.
- **Tri** (`/deliver:memory`) : fusionne les doublons, retire ce qui est périmé sur `origin/main` ou déjà écrit dans les conventions, le README ou le code, ramène chaque note à ses pointeurs, et repère les motifs d'une note à l'autre. Une leçon stable devient une proposition pour un fichier de `conventions`, gardée dans `proposals.md`, hors de l'index : le tri ne modifie jamais le dépôt, l'humain livre la proposition, et le tri suivant retire la note une fois le texte dans les conventions.
- **Tri périodique** : à chaque passage, `deliver-tick` lance `/deliver:memory --auto` dans une session `deliver memory` en arrière-plan, dans le dépôt principal, quand la mémoire a des notes et que le dernier tri date d'au moins `memory.tidyDays` jours (`deliver-memory due`). Le tri compte comme fait dès son lancement, pour qu'un échec ne le relance pas à chaque passage. L'heure du dernier tri (`.tidied`, en secondes) se lit en base dix ; illisible, trop longue ou en avance de plus d'un jour, elle compte comme aucun tri, et le tri est dû plutôt que retenu indéfiniment ; en avance de moins d'un jour (horloge reculée), elle compte comme un tri à l'instant. Il passe avant les issues à lancer, sinon une file continue le retarderait sans fin et la mémoire resterait pleine, et occupe une place sous le plafond tant qu'il tourne. Fini, il est arrêté et le compte rendu donne le nombre de propositions qui attendent un `/deliver:memory` lancé à la main ; bloqué depuis `loop.stallMinutes`, il est arrêté. Une session interactive du même nom n'est pas le tri. Avec la clé `session`, elle part avec les mêmes réglages que les livraisons (`--settings`, identité restreinte et bac à sable) : le bac à sable doit lui laisser écrire `<git-common-dir>/deliver-memory/`.

## Session bloquée

Une session en arrière-plan, pas `busy`, dont la transcription et celles de ses sous-agents n'ont pas bougé depuis `loop.stallMinutes` minutes (attente d'une permission, refus du mode `auto`, fin sans pause ni PR) est arrêtée ; l'issue passe en `needsHuman` et reçoit un commentaire marqué `<!-- deliver:stalled -->` qui dit de la remettre dans la colonne `ready` pour la relancer. La reprise suit ensuite la règle habituelle.

## Arrêt d'urgence

Arrêter la boucle n'arrête pas les sessions déjà lancées, et sortir une issue de la colonne `ready` ne tue pas celle qui y travaille : il faut un moyen sûr de tout couper avant de rendre la boucle autonome. L'interrupteur est un fichier, `<git-common-dir>/deliver.paused`, à côté du verrou : tous les worktrees du dépôt le voient, et il marche quel que soit le lanceur de `deliver-tick` (`/loop`, cron, timer, passage à la main), sans rien changer à ce lanceur. Présent, chaque passage sort aussitôt en le disant, avant même de lire la configuration : une configuration cassée ne masque pas la pause. Il contient l'heure UTC de sa pose (écrite aussi sur un fichier posé par `touch`, dès qu'un arrêt y passe), puis les issues que l'arrêt n'a pas encore pu rendre.

`deliver-stop` (derrière `/deliver:auto stop`) :

1. pose le fichier, en premier, avant tout ce qui peut échouer ;
2. arrête aussitôt les sessions de livraison en arrière-plan du dépôt (celles que voit `sessions_json`, rattachées à une issue comme dans le tri), `busy` comprises ; puis attend le verrou (au plus 60 s, `AUTO_DELIVER_STOP_WAIT`) pour qu'un passage commencé avant la pause finisse, relit les sessions et arrête celles qu'il a lancées. Attendre avant d'arrêter laisserait travailler et pousser les sessions pendant l'attente. Restent ouvertes : une session interactive, où un humain travaille et qui peut être celle qui lance la commande, et une session au repos dont l'issue est déjà en `needsHuman`, qui ne fait rien et que la boucle reprendra avec toute sa conversation (`--resume`) ;
3. pour chaque issue coupée en `inProgress` ou `ready`, et chaque issue en `inProgress` dont le worktree n'a plus aucune session (le premier passage après la reprise la relancerait seule ; son commentaire dit « mise en attente » plutôt que « coupée ») : colonne `needsHuman` et commentaire `<!-- deliver:stopped -->` qui dit de lever la pause puis de remettre l'issue en `ready` ; une issue coupée en plein travail dans une autre colonne garde sa colonne et reçoit le commentaire. Une issue en `inProgress` sans worktree ni session reste celle d'un humain. Une livraison sans session n'est rendue que si la liste des sessions et les colonnes sont sûres (verrou pris, sessions et board relus après l'attente) : sinon un passage encore en cours a pu la relancer ou changer sa colonne, elle est notée d'après la première lecture du board, et une session lancée pendant l'attente est arrêtée, son issue notée ;
4. liste les worktrees `deliver-*`, leur branche et leur PR ouverte : rien n'est supprimé ni poussé.

Board illisible dès la première lecture : la colonne de chaque issue est inconnue, toutes les sessions de livraison en arrière-plan sont arrêtées, celles en pause comprises. Seconde lecture en échec : la première décide encore des sessions en pause gardées et des livraisons sans session.

Ce que l'arrêt ne peut pas régler sûrement est noté dans le fichier de pause, après l'heure, sous le même verrou que ses écritures (`flock` sur le fichier, deux arrêts pouvant tourner ensemble) : `cut <N> <dû>` pour une issue dont la session a été coupée sur une colonne inconnue ou incertaine, dont la session refuse de s'arrêter (ou n'a pas d'identifiant), ou que GitHub a refusé de déplacer ou de commenter ; `lone <N> <dû>` pour une livraison sans session vue sur une liste incertaine, ou pour chaque worktree `deliver-<N>` sans session quand le board n'a pas pu être lu. `<dû>` vaut 1 quand le commentaire est dû quelle que soit la colonne : session coupée en plein travail, ou colonne déjà changée mais commentaire refusé. Le `deliver-stop` suivant qui lit le board, verrou pris et sessions relues, règle chaque `cut` comme au premier balayage (colonne `needsHuman` et commentaire d'une issue coupée si elle était en `inProgress` ou `ready`, commentaire seul si `<dû>`) et chaque `lone` comme une livraison sans session (commentaire seul si `<dû>`, rendue si elle est en `inProgress` avec son worktree, oubliée sinon), puis efface l'entrée, seulement si GitHub a accepté ; une issue dont une session tourne encore (interactive, ou qui refuse de s'arrêter) reste notée. Une entrée d'une issue que cet arrêt a rendue est effacée même si les colonnes sont devenues incertaines ensuite. Une session qui refusait l'arrêt et que le second balayage laisse ouverte (en pause) ou ne voit plus (finie) n'est pas signalée : son issue suit le sort d'une session arrêtée. La fin de la sortie liste toutes les entrées, et le code est 1 tant qu'il en reste. `--resume` lit le fichier sous le même verrou et refuse tant qu'il en reste : lever la pause relancerait ces issues sans commentaire ; `--check` et `deliver-tick` les nomment au lieu de proposer `rm`. Un arrêt qui trouve le fichier sans heure (posé par `touch`) l'y écrit en tête ; un fichier retiré pendant l'arrêt est reposé dès qu'une issue doit y être notée. Écartés : un fichier d'état séparé (deux fichiers à retirer pour reprendre), et rendre ces issues sur une colonne périmée.

Une session dont l'arrêt échoue au premier balayage est réessayée au second ; si elle refuse encore, elle est signalée une fois (« à arrêter à la main ») et son issue notée ; le code de sortie est alors 1, comme pour une colonne ou un commentaire non posés, un board, des sessions ou des PR illisibles, ou un verrou encore tenu après l'attente. « Arrêt incomplet » dit alors quoi faire si la cause persiste : arrêter soi-même les sessions signalées, passer en `needsHuman` celles des issues notées qui sont en `ready` ou `inProgress`, commenter chaque issue notée, puis `rm`. `deliver-stop --check` (code 1 en pause) fait refuser le démarrage à `/deliver:auto` ; `deliver-stop --resume` retire le fichier quand il ne reste rien de noté. Lever la pause revient à l'humain : le hook le refuse aux sessions de livraison, et les permissions proposées n'autorisent que `deliver-stop` et `deliver-stop --check`.

À la reprise, `/deliver:manual` traite `<!-- deliver:stopped -->` comme une reprise, mais pas comme un repère : il relit les commentaires depuis le dernier `pause`, `stalled` ou `done`, pour ne pas perdre les réponses données avant l'arrêt.

Dernier recours : révoquer le jeton `gh` que les sessions utilisent coupe tout leur accès au dépôt, même à une session hors de contrôle. Tant qu'elles partagent celui de l'utilisateur, le révoquer le coupe aussi ; un jeton dédié aux sessions rendrait ce recours ciblé.

Écartés : une colonne « en pause » du board (la boucle durable doit pouvoir être coupée sans réseau ni GitHub), une variable d'environnement (invisible d'un lanceur à l'autre).

## Ménage

À la fin de chaque passage, et seul par `deliver-clean` :

- un worktree `deliver-<N>` dont l'issue est dans la colonne `done` (lecture du board ci-dessus), ou un worktree `deliver-<sujet>` sans numéro d'issue dont la PR est fusionnée ou fermée,
- sans session,
- sans changement non commité,
- sans commit non poussé, sauf si le dernier commit est celui de la PR,

voit `teardown` lancé dans le worktree (chemin en `$1`), puis le worktree et sa branche locale supprimés. Un échec de `teardown` garde le worktree, signalé avec la dernière ligne non vide de sa sortie d'erreur (« gardé <nom> : teardown en échec (<raison>) ») ; une commande absente (code 78) n'empêche pas la suppression, un code 3 rendu par une commande configurée est un échec comme un autre. Un worktree gardé est signalé dans le compte rendu. Chaque passage signale aussi un dossier `.claude/worktrees/deliver-*` absent de `git worktree list` (« orphelin <nom> : à supprimer à la main »), sans y toucher.

`teardown` et `reviewUrl`, lancées par la boucle, lisent la configuration du dépôt principal (`DELIVER_CONFIG` posé sur son `.claude/deliver.json` s'il existe, sauf si `DELIVER_CONFIG` est déjà imposé) : le fichier versionné de la branche d'un worktree peut être plus ancien.

## Verrou

`deliver-tick` et `deliver-clean` prennent un verrou `flock` non bloquant sur `<git-common-dir>/auto-deliver.lock` du dépôt cible : un second passage ou ménage simultané sort aussitôt (« passage déjà en cours »). `deliver-stop` l'attend, au plus 60 s, après un premier arrêt des sessions. Le descripteur du verrou n'est transmis à aucun processus enfant, et les sessions lancées ne reçoivent pas la variable qui signale le verrou tenu.

## Configuration

`.claude/deliver.json` est lu par `jq` depuis la racine du worktree courant si le fichier y est, sinon depuis la racine du dépôt principal ; `DELIVER_CONFIG` l'impose. Les réglages locaux de `.claude/deliver.local.json` (dépôt principal, jamais versionné, `DELIVER_LOCAL_CONFIG` l'impose) remplacent les valeurs de `loop`, et règlent seuls `session` : le rythme et le plafond de la boucle, comme le jeton et le bac à sable des sessions de livraison, dépendent de la machine, pas du dépôt. Une clé `session` dans le fichier versionné est refusée plutôt qu'ignorée : une équipe qui croirait y régler le bac à sable lancerait des sessions sans. Les deux fichiers sont validés chacun de leur côté, puis fusionnés. `deliver-config show` (derrière `/deliver:config`) liste chaque valeur effective avec son origine : `dépôt`, `local`, `défaut`, ou `AUTO_DELIVER_MAX` / `AUTO_DELIVER_STALL_MINUTES`, que `deliver-tick` lit avant la configuration. `deliver-config check` valide le fichier (règles et défauts dans `README.md`) ; tous les exécutables qui lisent le board le valident d'abord et renvoient vers `/deliver:setup` en cas d'erreur.

Les commandes du projet passent par `deliver-run`, lancé à la racine du worktree courant, avec `DELIVER_ROOT` et `DELIVER_WORKTREE` exportés ; une commande facultative absente rend le code 78 (EX_CONFIG, choisi pour ne pas se confondre avec le code d'une commande configurée), que les skills et `deliver-clean` comprennent comme « rien à faire ».

## `/deliver:setup`

1. `gh auth status` et scope `project` (sinon `gh auth refresh -s project`).
2. Board : `deliver-board projects <propriétaire>` liste les projets ; choix ou création (`deliver-board create <propriétaire> <titre> <dépôt>`, qui lie le projet au dépôt) ; `deliver-board field <propriétaire> <numéro> [<champ>]` lit les options du champ de statut.
3. Rôles : chaque rôle associé à une colonne existante, ou à créer par `deliver-board add-options`, qui renvoie toutes les options existantes avec leur `id`, leur couleur et leur description, plus les nouvelles.
4. Commandes, conventions, préfixes de branche : détectés ou demandés, valeurs actuelles en défaut.
5. Écriture du fichier après accord sur le diff affiché, puis `deliver-config check` et `deliver-status --check`.
6. Réglages locaux de la boucle, s'ils diffèrent des valeurs partagées : `.claude/deliver.local.json` écrit après accord, et sa ligne proposée au `.gitignore` s'il n'est pas ignoré.
7. Sessions de livraison : compte machine, son jeton, règles du dépôt, faits par l'humain sur GitHub (la session de setup ne touche ni aux membres ni aux réglages du dépôt) ; utilisateur système dédié ou bac à sable ; clé `session` écrite après accord ; essai par une session courte lancée avec le fichier de `deliver-session settings`, qui tente ce que les règles doivent refuser.
8. Permissions et refus proposés pour `.claude/settings.json`, écrits après accord.

## `/deliver:prepare`

Pour qu'une issue posée en « prête » se livre sans pause ni question en cours de route, `/deliver:prepare #N` réécrit son corps en ticket : marqueur `<!-- deliver:prepared sha=<empreinte> at=<horodatage> -->` (empreinte du corps écrit, sans espaces de fin ni lignes vides, et heure du passage prise par `date -u` avant la lecture des commentaires), ligne d'état (prête ou questions en attente, taille estimée S, M ou L), Contexte (besoin, existant avec `chemin:ligne`, hors périmètre, hypothèses), Proposition fonctionnelle et technique, Acceptance criteria à cocher, et la demande d'origine conservée telle quelle dans un bloc replié.

Une inconnue dont une réponse se défend devient une hypothèse écrite dans le ticket ; une inconnue sans réponse défendable part dans un commentaire `<!-- deliver:questions -->` aux questions lettrées. On relance la commande après les réponses : une empreinte différente signale une modification humaine du corps, qui compte comme une réponse ; les réponses sont les commentaires `OWNER`, `MEMBER` ou `COLLABORATOR`, sans marqueur `<!-- deliver:… -->`, postés après l'heure du marqueur. Même empreinte et aucune réponse : rien n'est réécrit ni reposté. Elle refuse une issue fermée, dont la livraison a commencé (worktree `deliver-<N>`) ou dans la colonne `ready` ou `inProgress` (`deliver-status --get`), que la boucle prendrait pendant la préparation avec l'ancien corps, et refait ce contrôle juste avant d'écrire.

Lecture seule du dépôt, sans worktree ni branche ; le board n'est pas touché, car passer l'issue en `ready` lancerait la livraison. `/deliver:manual` part du ticket préparé au cadrage, essaie chaque acceptance criterion au test E2E et les reprend dans le « Test plan » de la PR, sans cocher le corps de l'issue.

Écartée : une colonne « à préparer » traitée par `deliver-tick`, plus automatique, mais qui touchait la configuration, `/deliver:setup`, la boucle et leurs tests.

## Hook

`hooks/guard.sh` (PreToolUse, Bash) ne s'applique que si la racine Git du `cwd` de l'appel est un worktree `…/.claude/worktrees/deliver-*`. Il y refuse (code 2) le push forcé, miroir ou qui supprime une branche distante (toute grappe d'options courtes qui contient `f` ou `d`, `--force*`, `--mirror`, `--delete`, `--prune` et leurs abréviations, refspec `+…` ou `:…`), `git reset --hard` (et `--h`, `--ha`, `--har`), `git clean -f` (grappe qui contient `f`, `--force` et ses abréviations) et `gh pr merge`, options entre `pr` et `merge` comprises (`gh pr --repo a/b merge 5`), et la levée de la pause d'un arrêt d'urgence (`deliver-stop --resume`, `rm` d'un chemin qui nomme `deliver.paused`). Hors d'un tel worktree, rien n'est bloqué.

## Modèle de menace

Une session de livraison lit des issues et des commentaires écrits par d'autres, et tourne sans surveillance : une injection de prompt peut la détourner. Ce qu'elle doit ne jamais pouvoir faire, même détournée : fusionner, pousser sur la branche par défaut, supprimer une branche distante, changer les réglages du dépôt, et mettre la main sur les identifiants de l'humain.

Ce qu'une session peut faire, par défaut : tout ce que peut l'utilisateur système qui la lance. Elle a son jeton `gh` (scopes `repo` et `project`, souvent administrateur du dépôt), le lit sur le disque ou par `gh auth token`, a ses clés et son agent SSH. `hooks/guard.sh` et les refus de permissions ne filtrent que des formes de commandes : `gh api -X PUT …/pulls/N/merge` ou un script les contourne.

Constats qui fixent la conception :

- Aucune portée de jeton n'empêche de fusionner : pousser une branche (`Contents: write`, scope `repo`) suffit pour fusionner une PR, pousser sur la branche par défaut et supprimer une branche. Seules les règles du dépôt l'empêchent, et elles ne retiennent pas qui peut les contourner : un administrateur, donc tout jeton d'un administrateur. Il faut une autre identité.
- Un jeton restreint donné à une session qui tourne sous l'utilisateur de l'humain ne protège rien seul : la session retrouve le jeton complet sur le disque. Il faut aussi l'isoler de ses identifiants.
- Un proxy local qui garde le jeton (l'option 2 de l'issue d'origine) ne cache rien de plus sous le même utilisateur système, qui peut lire les fichiers du proxy, et demanderait un serveur HTTP ou un relais de commandes, hors de la règle « shell seulement ». Écarté.

Ce qui l'en empêche, en trois verrous, chacun nécessaire :

1. **Identité restreinte** : un compte machine, collaborateur du dépôt avec le rôle `Write` et membre du board ; son jeton (`session.tokenCommand`) est le seul que reçoit la session. Le rôle `Write` ne change pas les réglages du dépôt.
2. **Règles du dépôt** : rulesets actifs, contournables par les administrateurs seuls. Branche par défaut : mise à jour (donc fusion), poussée forcée et suppression réservées ; toutes les branches : suppression réservée. Le compte machine pousse ses branches et ouvre ses PR ; l'humain fusionne en contournant les règles. Une approbation obligatoire ne suffirait pas : le rôle `Write` fusionne une PR approuvée, et la boucle relance une session sur une approbation commentée.
3. **Isolation sur la machine** :
   - un utilisateur système dédié à la boucle, avec son clone, `gh` connecté au compte machine et sa connexion à Claude : les identifiants de l'humain ne sont pas là. Isolation complète, recommandée ;
   - sinon, le bac à sable de Claude Code par `session.settings` : lecture refusée de `~/.config/gh`, `~/.ssh`, `~/.git-credentials` aux commandes, sans échappatoire (`allowUnsandboxedCommands: false`) ; mêmes refus `Read` pour les outils de fichiers ; refus `Edit` sur ce que lancent ensuite l'humain ou la boucle hors du bac à sable (réglages des sessions, `deliver.json`, réglages Claude du dépôt et des worktrees, hooks et configuration Git, fichiers de démarrage du shell) ; écriture des commits permise dans le dossier Git du dépôt principal, sauf ses hooks et sa configuration. Défense en profondeur seulement : les outils d'écriture de fichiers ne sont pas dans le bac à sable, et un chemin oublié dans les refus reste une porte de sortie. Un bac à sable demandé doit marcher : sans ses dépendances (`bubblewrap`, `socat` sous Linux), Claude Code lance par défaut les commandes sans lui, sur un avertissement que personne ne lit dans une session en arrière-plan. Dès que `session.settings` donne un bac à sable (sauf `enabled` à `false`), `deliver-tick` pose donc `sandbox.failIfUnavailable` à `true` (sauf `false` explicite), pour que la session refuse de démarrer plutôt que de tourner sans, et, sous Linux, vérifie d'abord `bwrap` et `socat` : s'il en manque un, le passage s'arrête avant tout lancement ou arrêt de session (« passage arrêté : bac à sable indisponible (socat absent) »), comme pour un jeton illisible, au lieu de lancer une session qui mourrait sans rien dire et laisserait l'issue « en cours ». Une livraison qui ne part pas vaut mieux qu'une livraison sans protection. Reste un cas que rien ne détecte avant le lancement : outils présents mais bac à sable qui ne s'initialise pas (espaces de noms utilisateur bloqués par AppArmor) ; la session démarre, chaque commande est refusée, et la boucle la déclare bloquée au bout de `loop.stallMinutes`. `/deliver:setup` vérifie les dépendances avant de proposer le bac à sable, et son essai le montre en marche.

Le fichier de réglages des sessions vit hors du dépôt (`${XDG_STATE_HOME:-~/.local/state}/deliver/<dépôt>-<empreinte>/settings.json`, privé) : les sessions écrivent dans le dossier Git du dépôt principal, et une session ne doit pas pouvoir changer les réglages de sa prochaine reprise. Il est réécrit avant chaque passage qui lance ou reprend une session, et supprimé quand `session` disparaît. Le jeton passe par l'environnement, jamais par les arguments d'un processus ; dans la session, `gh` lit un dossier de configuration vide à part, et `git` pousse par HTTPS avec ce jeton, jamais par SSH.

Ce qui reste hors de ces verrous, à la charge de l'humain :

- **Commandes de la boucle** : `reviewUrl` et `teardown` tournent dans la boucle, avec les droits de l'humain. Elles ne doivent lancer que des scripts du dépôt principal, protégés en écriture, jamais du code du worktree, que la session peut réécrire.
- **CI** : une branche poussée par le compte machine déclenche les workflows du dépôt sur du code écrit par la session, avec les secrets que ces workflows reçoivent. Les secrets qui donnent plus que le compte machine vont dans des environnements protégés, réservés à la branche par défaut.
- **Jeton du compte machine** : lisible par la session (environnement, fichier de réglages). Sa portée est celle du compte : un dépôt, le board, le rôle `Write`. Une session détournée peut commenter, ouvrir des PR, pousser des branches et déplacer des cartes : c'est le travail de la livraison, et rien ne fusionne sans l'humain.
- **Sessions lancées à la main** : `/deliver:manual` sans `--auto` tourne dans la session de l'humain, avec ses droits, sous ses yeux.

## Tests

Shell seulement, sans dépendance ajoutée : `gh` et `claude` doublés par un script sur le `PATH` (sortie et code de sortie par clé de sous-commande, séquences d'appels, corps lu sur l'entrée standard), git réel dans un dépôt jetable. Un test vérifie qu'aucun fichier du plugin ne nomme le dépôt d'origine ni son outillage. Seule exception : le `README.md` peut citer le dépôt qui héberge le plugin, en référence entière (`<propriétaire>/deliver`, sans suffixe), pour que ses commandes d'installation se copient telles quelles ; toute autre mention reste interdite, dans le README comme ailleurs.
