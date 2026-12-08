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

Prérequis sur la machine : `bash`, `git`, `jq`, `flock`, `gh` (connecté, avec le scope `project` : `gh auth refresh -s project`) et `claude`. Pour la boucle par un timer système (facultative) : `systemd --user`, ou un démon `cron` hors WSL. Le dépôt `brique-jaune/deliver` est privé : `git` doit pouvoir le cloner sur chaque machine qui ajoute la marketplace, y compris par le `.claude/settings.json` du dépôt cible (clé SSH, ou `gh auth login` puis `gh auth setup-git` ; une variable `GITHUB_TOKEN` seule ne suffit pas), sinon l'ajout de la marketplace échoue.

### Migration depuis des skills locales

Un dépôt qui livrait déjà par des skills locales (`/deliver`, `/auto-deliver` dans `.claude/skills/`) peut avoir des livraisons en cours, dans des worktrees dont la branche précède l'adoption du plugin : leur `.claude/settings.json` n'active pas le plugin, et la boucle y reprend les sessions par `/deliver:manual --auto #N`. Avant de lancer `/deliver:auto`, au choix :

- installer le plugin au niveau de l'utilisateur (ci-dessus), ce qui suffit ;
- ou fusionner la branche par défaut dans chaque branche de livraison en cours (`git merge origin/main` dans le worktree, puis push), pour qu'elle active le plugin.

Sinon, la session reprise ne trouve pas la commande et s'arrête ; la boucle la signale bloquée au bout de `loop.stallMinutes`.

## Commandes

- `/deliver:setup` : configure le dépôt courant (board, rôle de chaque colonne, commandes du projet, conventions, sessions de livraison restreintes, permissions). Interactif, rejouable : chaque question propose la valeur actuelle, rien n'est écrit sans accord.
- `/deliver:config` : affiche la configuration effective du dépôt courant et celle de la machine, une ligne par valeur avec son origine (`dépôt`, `local`, `machine`, `défaut`, ou `AUTO_DELIVER_MAX` / `AUTO_DELIVER_STALL_MINUTES`), et les clés ignorées. Lecture seule.
- `/deliver:status` : vue d'ensemble de la machine, depuis n'importe quel dossier : pause de la machine (depuis quand), plafond utilisé (`2/3`) et rythme de la boucle, puis un bloc par dépôt inscrit avec son état (suivi, non suivi, ignoré et pourquoi, en pause d'urgence) et ses issues telles que les verrait le prochain passage du worker : livraisons en cours avec leur session (`claude attach <id>`), prêtes en attente du plafond, en pause avec le lien de la question (dernier commentaire `<!-- deliver:pause -->`, `stalled` ou `stopped`), en revue avec leur PR et l'adresse de test (`reviewUrl`) si elle est configurée ; ce que le prochain passage ferait (lancement, reprise, arrêt) est suivi de « (au prochain passage) ». Un board illisible est signalé sous son dépôt sans empêcher l'affichage des autres. Enfin les éléments de l'inbox, avec leur source, la colonne vue et ce que le prochain passage en fera. Lecture seule : ne lance, n'arrête, ne déplace et n'écrit rien. Construite sur le passage à blanc du worker (`deliver-tick --overview`), elle en prend les verrous le temps de la lecture : un passage de la boucle qui tombe à ce moment sort (« passage déjà en cours ») et laisse la place au suivant ; un passage déjà en cours est attendu au plus 30 s (`AUTO_DELIVER_OVERVIEW_WAIT`).
- `/deliver:prepare <#issue>` : réécrit l'issue en ticket prêt à livrer (Contexte, Proposition fonctionnelle et technique, Acceptance criteria à cocher) et pose dans un commentaire de l'issue (`<!-- deliver:questions -->`) les questions dont seul l'humain a la réponse ; à relancer après les réponses, qu'il intègre au ticket. Lecture seule du dépôt, ne touche pas au board et refuse une issue « prête » ou « en cours », que la boucle prendrait pendant la préparation : passer l'issue dans la colonne « prête » reste un geste humain. Interactif : `gh issue edit` demande l'autorisation, il n'a pas d'entrée dans les permissions ci-dessous.
- `/deliver:manual [--auto] <#issue | demande>` : livre une issue ou une demande jusqu'à la PR, dans un worktree `.claude/worktrees/deliver-<N>`. Avant la PR, sauf sur un dépôt qui l'a désactivé (`"e2e": false`), un test E2E, confié à un agent de test s'il y en a un parmi les agents disponibles (sinon `general-purpose`), peuple la base de l'environnement du worktree avec les données que demande la fonctionnalité, essaie chaque acceptance criterion comme un utilisateur, corrige les écarts en 2 tours au plus (correction, rejeu, relecture ; seuls les points majeurs relancent un tour, les mineurs vont dans le rapport) et poste le tableau des essais (critère, procédure, résultat, conformité) dans un commentaire de l'issue (`<!-- deliver:e2e -->`), avec, si la livraison change l'interface, les captures qui le prouvent dans une section dépliable (aucune pour une refacto ou un ajout côté serveur) ; un écart insoluble passe par un humain. Avec `--auto` (lancé par la boucle), aucune validation n'est demandée ; seul un blocage réel passe par l'issue, qui passe dans la colonne « besoin d'un humain ».
- `/deliver:auto [tick | stop [--all] | pause | resume | timer [remove]]` : inscrit le dépôt courant dans le registre de la machine, vérifie les prérequis, la configuration et le board, fait un premier passage, puis, si le timer système de la machine ne tourne pas déjà, propose de l'installer (voir « Boucle par un timer système ») ; sans timer possible, ou si l'utilisateur le refuse, lance `/loop <loop.interval de la machine> /deliver:auto tick`. Chaque passage lance `deliver-tick`, le worker de la machine, qui suit tous les dépôts inscrits (voir « Une boucle par machine ») ; `tick` marche depuis n'importe quel dossier. Refuse de démarrer tant que la machine est en pause. `stop` est l'arrêt d'urgence du dépôt courant, `stop --all` celui de tous les dépôts suivis (voir « Arrêt d'urgence de toute la machine »), `pause` met toute la machine en pause sans couper les sessions en cours, `resume` lève la pause de la machine, jamais l'arrêt d'un dépôt, qui a sa propre levée (`deliver-stop --resume`, voir « Arrêt d'urgence »). `timer` donne l'état du timer système, `timer remove` le retire, après accord.
- `/deliver:memory [--auto]` : trie la mémoire des livraisons (voir plus bas) : fusionne les doublons, retire les notes périmées ou déjà écrites ailleurs, ramène chaque note à des pointeurs, et propose de faire passer les leçons stables dans les conventions du dépôt. Lecture seule du dépôt : une proposition se livre par une issue ou `/deliver:manual`. Interactif ; la boucle le lance seule avec `--auto` tous les `memory.tidyDays` jours.

Toutes, sauf `/deliver:setup` et `/deliver:status` (qui lit la machine, pas un dépôt), refusent de démarrer sans configuration valide et renvoient vers `/deliver:setup`.

## Une boucle par machine

Une seule boucle par machine suit tous les dépôts configurés et leurs boards, et livre leurs issues en parallèle sous un plafond commun. Chaque issue reste livrée dans son propre dépôt, avec sa configuration, ses conventions et ses worktrees.

- **Registre** : `~/.config/deliver/repos` (`$XDG_CONFIG_HOME` s'il est posé), une ligne par dépôt, `<chemin du dépôt principal><TAB><owner>/<repo>`. `/deliver:setup`, `/deliver:auto` et `deliver-tick` lancés dans un dépôt qui a un `.claude/deliver.json` l'inscrivent ; `deliver-repos list` dit quels dépôts sont suivis, `deliver-repos remove [<chemin> | <owner>/<repo>]` en désinscrit un. Un dépôt est suivi s'il est inscrit et que son dépôt principal a un `.claude/deliver.json` valide : sans fichier, il est ignoré (c'est la façon de ne pas le suivre) ; fichier invalide, chemin absent ou plus un dépôt Git : ignoré et signalé à chaque passage. Un seul chemin par dépôt GitHub : inscrire un second clone du même dépôt est refusé. Le nom est lu à l'inscription ; après un renommage ou un transfert du dépôt, le balayage le relit dès que le dépôt ne ramène plus rien du board et met le registre à jour (le compte rendu le dit), et `deliver-repos add` (ou `/deliver:auto`) le relit aussi.
- **Configuration de la machine** : `~/.config/deliver/config.json`, facultative, `{"loop": {"interval": "5m", "maxParallel": 2}}` : rythme de la boucle, du timer système comme de `/loop` (`5m`, `1h`… : non nul, défaut `5m`) et plafond **global** de sessions de livraison sur la machine, tous dépôts confondus (défaut 2). `AUTO_DELIVER_MAX` impose le plafond global. `deliver-config machine [<filtre>]` lit ces valeurs, `deliver-config path --machine` donne le chemin ; `/deliver:setup` les écrit.
- **Inbox** : `~/.local/state/deliver/inbox/` (`$XDG_STATE_HOME` s'il est posé), un fichier par issue à examiner, `<owner>__<repo>__<N>` en minuscules : deux signaux sur la même issue retombent sur le même fichier. Le board reste la vérité : l'inbox dit seulement « telle issue de tel dépôt est à examiner », et le worker ne décide jamais sur son contenu. Vider l'inbox ne perd rien, le balayage suivant la remplit à nouveau. Une source de travail y dépose par `deliver-inbox add <owner>/<repo> <N> <source> [<colonne>]` ; `deliver-inbox list` la montre.
- **Balayage** (`deliver-collect boards`, lancé par chaque passage) : une lecture paginée par board distinct, filtrée côté serveur sur les dépôts suivis qui pointent dessus (`repo:a/x,b/y`). Il dépose chaque issue ouverte d'un dépôt suivi dont la colonne a un rôle actif (`ready`, `inProgress`, `needsHuman`, `inReview`), et chaque issue de la colonne `done` qui a encore un worktree `deliver-<N>`.
- **Worker** (`deliver-tick`) : un passage à la fois sur la machine (verrou `~/.local/state/deliver/worker.lock`) ; balayage, une seule lecture de `claude agents --json`, puis le tri de chaque dépôt sous son verrou (`auto-deliver.lock`, inchangé : un dépôt dont le verrou est tenu ailleurs garde ses issues pour le passage suivant), avec les mêmes règles qu'avant. Seule la colonne lue par le balayage de ce passage est crue ; une issue déposée par une autre source voit sa colonne relue dans le board avant toute action. Les lancements se font sous le plafond global et sous celui du dépôt s'il est réglé (`loop.maxParallel` de `.claude/deliver.local.json`), tour à tour entre les dépôts, plus petit numéro d'abord dans chacun, en commençant à chaque passage par le dépôt qui suit celui qui a lancé en dernier. Les sessions de tous les dépôts inscrits comptent sous le plafond global. Un signal reçu pendant le passage est traité dans le même passage, après le reste. Puis le ménage de chaque dépôt. Chaque ligne du compte rendu est préfixée de son dépôt (`acme/widgets#12 lancée (session …)`).
- **Sessions** : `deliver <repo>#N` (nom du dépôt sans propriétaire), pour les distinguer d'un dépôt à l'autre dans `claude agents` et Remote Control ; l'ancien nom `deliver #N` reste reconnu dans son dépôt.

## Boucle par un timer système

Avec `/loop`, chaque passage coûte un tour de modèle, même quand il n'y a rien à faire, et la boucle s'arrête avec sa session. Un timer du système lance le worker `deliver-tick` directement : un passage vide ne coûte aucun jeton, et la boucle tourne sans session Claude ouverte. Un seul timer pour la machine, qui suit tous les dépôts inscrits : `/deliver:auto` lancé dans un autre dépôt l'inscrit, voit que le timer tourne (`deliver-timer status`) et n'en installe pas un second. Il le propose quand la machine en offre un (`deliver-timer check`) et ne l'installe qu'après accord :

- **`systemd --user`** (Linux, WSL avec systemd) : `~/.config/systemd/user/deliver-tick.service` (`Type=oneshot`, lancé dans `~`) et `deliver-tick.timer`, qui part toutes les `loop.interval` de la machine. Comptes rendus : `journalctl --user -u deliver-tick.service` ; prochain passage : `systemctl --user list-timers deliver-tick.timer`.
- **`cron`**, hors WSL, quand `systemd --user` ne répond pas et qu'un démon `cron` tourne : une ligne de la crontab marquée `# deliver-tick`. Comptes rendus, datés, dans `~/.local/state/deliver/tick.log` (`$XDG_STATE_HOME` s'il est posé), réduit à sa moitié la plus récente au-delà de 1 Mio. Cron n'a que la minute pour pas : un intervalle en secondes part toutes les minutes, et un pas qui ne divise pas l'heure ou le jour s'en approche avec des écarts inégaux (`45m` donne `*/45`, soit 45 puis 15 minutes ; `90m` passe à `0 */2`), ce que l'installation signale. Une crontab illisible n'est jamais réécrite.

Le timer lance `~/.local/bin/deliver-tick-run`, un lanceur stable installé hors du cache des plugins, dont le dossier change à chaque mise à jour : à chaque passage, il lit dans le registre de Claude Code (`~/.claude/plugins/installed_plugins.json`, ou sous `CLAUDE_CONFIG_DIR`) le dossier de la version du plugin installée **pour l'utilisateur**, et lance son `deliver-tick`. Une mise à jour du plugin est donc prise sans réinstallation ; seule une nouvelle version du lanceur lui-même demande de relancer `/deliver:auto`, que `deliver-timer status` signale (code 3). Le plugin doit être installé au niveau de l'utilisateur (`--scope user`, voir « Installation ») : l'installation d'un projet, qui peut figer une autre version pour un seul dépôt, n'est jamais lancée par le timer.

L'environnement du timer est fixé à l'installation : `PATH` fait des dossiers de `gh`, `claude`, `jq`, `git` et `flock`, puis de ceux du `PATH` de l'installation (les outils des commandes des projets, que les sessions lancées par la boucle utilisent), sans les dossiers versionnés des plugins ; `CLAUDE_CONFIG_DIR`, `XDG_CONFIG_HOME` et `XDG_STATE_HOME` s'ils sont posés, pour que le timer lise le même registre, la même pause et le même verrou que les sessions. Avant d'activer le timer, l'installation vérifie dans cet environnement (`systemd-run --user`, ou `env -i` pour cron) que `gh` et `claude` sont connectés hors d'un terminal ; un échec n'installe rien. Aucun agent SSH n'y est transmis : un `git push` des sessions passe par HTTPS (`gh auth setup-git`), et une commande `session.tokenCommand` qui demande un agent (`pass`, `gpg`) échoue, ce que dit le compte rendu du passage (« jeton des sessions illisible ») ; l'installation le rappelle. Après un changement de `loop.interval` ou d'outils, relancer `/deliver:auto` : `deliver-timer status` voit l'écart et l'installation remplace l'ancienne. Une réinstallation ou un changement de mode (`deliver-timer install --systemd` ou `--cron`) qui échoue laisse le timer d'avant en place.

Limites :

- **Redémarrage et « linger »** : sans linger, `systemd --user` ne démarre qu'à la première connexion de l'utilisateur et s'arrête avec la dernière, sous WSL aussi. L'installation du timer `systemd` l'active donc (`loginctl enable-linger <utilisateur> --no-ask-password`, sans invite) : après un redémarrage, le timer repart seul, et son premier passage part une `loop.interval` après le démarrage. Si l'activation est refusée (pas de droit polkit), l'installation le dit et donne la commande à lancer (`sudo loginctl enable-linger <utilisateur>`) ; `deliver-timer status` le rappelle tant qu'il manque, sans pour autant demander une réinstallation. Le retrait du timer laisse linger activé (d'autres services peuvent en dépendre) et dit comment l'enlever.
- **WSL** : les services `systemd` ne gardent pas l'instance allumée ; elle s'éteint environ une minute après la fermeture du dernier terminal qui l'utilise, et le timer avec elle. WSL se reconnaît à `WSL_DISTRO_NAME`, à l'entrée `WSLInterop` (ou `WSLInterop-late`) de `binfmt_misc` ou au nom du noyau. Sous WSL, seul `systemd` est proposé (`[boot] systemd=true` dans `/etc/wsl.conf`, puis `wsl --shutdown`) : sans lui, rien ne relancerait `cron` après l'arrêt de l'instance, et la boucle reste sur `/loop`. Pour garder l'instance allumée sans terminal ouvert, `/deliver:auto` propose ensuite, après accord puisqu'il touche la configuration de Windows, le **maintien de l'instance** (`deliver-timer wsl install`) : une tâche planifiée du compte Windows, `deliver-wsl-<distribution>-<utilisateur>`, déclenchée à l'ouverture de la session Windows, sans limite de durée, sur batterie aussi, qui lance sans fenêtre (`conhost.exe --headless`) `wsl.exe -d <distribution> -u <utilisateur> --exec ~/.local/bin/deliver-wsl-keepalive`, un script qui dort sans fin. Tant qu'il tourne, l'instance reste allumée. `deliver-timer wsl status` dit son état (code 0 : en marche ; 3 : tâche installée, maintien arrêté ; 1 : aucune tâche ; 78 : pas sous WSL), `deliver-timer wsl remove` le retire, et `deliver-timer remove` le retire avec le timer. Limites : après un redémarrage de Windows, la boucle repart à l'ouverture de la session Windows, pas avant (une tâche lancée sans session demanderait de stocker le mot de passe Windows) ; rien ne tourne pendant la veille de Windows. Les réglages `instanceIdleTimeout` et `vmIdleTimeout` de `.wslconfig` ne sont pas touchés.
- `launchd` (macOS) n'est pas pris en charge : `cron` s'y utilise s'il tourne, sinon `/loop`.

Le verrou machine ne change pas : `deliver-tick` le prend lui-même, si bien qu'un `/deliver:auto tick` lancé à la main pendant un passage du timer sort aussitôt (« passage déjà en cours »), et les pauses de la machine et des dépôts valent pour lui comme pour `/loop`. Les sessions de livraison que lance un passage survivent à sa fin (`KillMode=process`). `/deliver:auto timer remove` (`deliver-timer remove`) retire le timer, le lanceur et les dossiers vides qu'avait créés l'installation ; une crontab vidée est supprimée ; le fichier de comptes rendus de cron reste, pour être relu ; les sessions en cours continuent. Pour un arrêt passager, `/deliver:auto pause` garde le timer.

## Arrêt d'urgence

Arrêter la boucle (fermer sa session, supprimer sa tâche planifiée) n'arrête pas les livraisons déjà lancées : elles continuent, poussent et ouvrent leur PR.

**Pause de la machine** : `/deliver:auto pause` (`deliver-pause on`) pose `~/.local/state/deliver/paused` ; tant qu'il existe, chaque passage du worker sort aussitôt en une ligne (« machine en pause depuis … »), même au milieu d'un passage, sans rien lancer, reprendre ni arrêter dans aucun dépôt. Les sessions déjà lancées continuent : `/deliver:auto stop --all` les coupe. `/deliver:auto resume` (`deliver-pause off`) la lève, et nomme les dépôts qui restent en pause par un arrêt d'urgence (« <dépôt> reste en pause par un arrêt d'urgence ») ; `deliver-pause status` la lit. Le hook refuse `deliver-pause on` et `off` aux sessions de livraison.

**Arrêt d'urgence d'un dépôt** : `/deliver:auto stop`, qui lance `deliver-stop`, coupe les livraisons du dépôt courant ; les autres dépôts continuent.

1. Il pose le fichier de pause `<git-common-dir>/deliver.paused` (`.git/deliver.paused` du dépôt principal), qui contient l'heure de la pose, puis les issues que l'arrêt n'a pas encore pu rendre (voir plus bas). Tant qu'il existe, chaque passage de `deliver-tick` le dit en une ligne (« <dépôt> : boucle en pause depuis … ») et ne lance, ne reprend ni n'arrête de session dans ce dépôt, ni n'y fait le ménage, quel que soit son lanceur (`/loop`, cron, timer, passage à la main), même avec une configuration invalide ; ses éléments de l'inbox sont supprimés. `touch` coupe ; `rm` reprend, sans rien vérifier.
2. Il arrête (`claude stop`) toutes les sessions de livraison en arrière-plan de ce dépôt (celles d'une livraison : `cwd` dans un worktree `deliver-*`, ou nom `deliver <repo>#…` ou `deliver #…` ; une autre session du dépôt n'est pas touchée), `busy` comprises : une première fois aussitôt, une seconde fois après avoir attendu (au plus une minute) la fin d'un passage en cours, qui a pu en lancer une. Une session d'un autre dépôt n'est jamais touchée. Restent ouvertes, et signalées : une session interactive (un humain y travaille, et ce peut être celle qui lance la commande) et une session au repos dont l'issue est déjà dans la colonne « besoin d'un humain » (elle ne fait rien, et sa reprise gardera sa conversation), d'après la dernière lecture réussie du board ; si le board ne peut pas être lu, la colonne est inconnue et elle est arrêtée aussi. Une session dont l'arrêt échoue au premier balayage est réessayée au second ; si elle refuse encore, elle est signalée (« à arrêter à la main (claude stop <id>) ») et son issue notée.
3. Il remet dans la colonne « besoin d'un humain » chaque issue coupée qui était « en cours » ou « prête », avec un commentaire `<!-- deliver:stopped -->` qui dit comment la relancer. Il y met aussi, en attente, chaque issue « en cours » dont le worktree `deliver-<N>` n'a plus de session (le premier passage après la reprise la relancerait seul), avec le même repère `<!-- deliver:stopped -->`, dans un commentaire qui dit qu'elle a été mise en attente ; mais seulement si la liste des sessions et les colonnes, relues après l'attente, sont sûres : sinon (passage qui tient encore le verrou après l'attente, seconde lecture des sessions ou du board en échec), elles sont notées (voir plus bas). Une issue coupée en plein travail dans une autre colonne garde sa colonne et reçoit le commentaire.
4. Il liste ce qui reste en place : chaque worktree `deliver-*`, sa branche et sa PR ouverte. Rien n'est supprimé, rien n'est poussé.

Ce que l'arrêt ne peut pas régler sûrement sur le moment est noté dans le fichier de pause, après l'heure : une issue dont la session a été coupée alors que sa colonne était inconnue (board illisible) ou incertaine (verrou encore tenu, seconde lecture du board en échec), ou dont la session refuse de s'arrêter, ou que GitHub a refusé de déplacer ou de commenter (`cut <N> <dû>`) ; une livraison sans session vue quand la liste des sessions ou les colonnes sont incertaines, et, board illisible, chaque worktree `deliver-<N>` sans session (`lone <N> <dû>`). `<dû>` vaut 1 quand le commentaire est dû quelle que soit la colonne : session coupée en plein travail, ou colonne changée mais commentaire refusé. Le `deliver-stop` suivant qui lit le board, verrou pris et sessions relues, règle chacune comme au premier balayage, puis l'efface une fois GitHub d'accord ; une issue dont une session tourne encore reste notée, et une livraison notée dont le worktree a disparu est laissée à l'humain. La fin de la sortie liste toutes les issues notées, `deliver-stop --check` et `deliver-tick` les nomment, et `deliver-stop --resume` refuse de lever la pause tant qu'il en reste : la reprise les relancerait sans commentaire.

Code de sortie 1 si une session n'a pas pu être arrêtée (« à arrêter à la main (claude stop <id>) »), si une colonne ou un commentaire n'a pas pu être posé, si le board, les sessions ou les PR n'ont pas pu être lus (board illisible dès la première lecture : aucune colonne n'est changée ni aucun commentaire posté), si la configuration est invalide, si un passage tenait encore le verrou après l'attente (`AUTO_DELIVER_STOP_WAIT`, 60 s par défaut), ou s'il reste des issues notées : la sortie le dit (« Arrêt incomplet ») ; il faut régler la cause et relancer `deliver-stop` jusqu'au code 0. Si elle persiste : arrêter soi-même les sessions signalées, passer en « besoin d'un humain » celles des issues de la liste finale qui sont « prêtes » ou « en cours », commenter chacune (coupée par l'arrêt d'urgence, et comment la relancer), puis retirer la pause par `rm`. Une pause posée par `touch` reçoit son heure au premier arrêt. La pause reste posée dans tous les cas.

Reprise du dépôt : `deliver-stop --resume`, à lancer soi-même dans le dépôt (qui refuse tant que des issues sont notées), ou `rm` du fichier. `/deliver:auto resume` ne lève que la pause de la machine, jamais l'arrêt d'un dépôt. Au passage suivant, les issues « prêtes » partent, et une PR en revue qui a un conflit ou un nouveau commentaire relance sa retouche. Les issues coupées ou mises en attente restent dans la colonne « besoin d'un humain » : les remettre en « prête » relance leur livraison, qui reprend dans son worktree en relisant ses commits et les commentaires de l'issue, y compris ceux d'avant l'arrêt. Relancer `/deliver:auto` si la boucle ne tourne plus. Lever la pause revient à l'humain : le hook la refuse aux sessions de livraison.

**Arrêt d'urgence de toute la machine** : `/deliver:auto stop --all`, qui lance `deliver-stop --all` depuis n'importe quel dossier, coupe en une commande la boucle et les livraisons de tous les dépôts suivis.

1. Il pose d'abord la pause de la machine (comme `/deliver:auto pause`) : plus aucun passage ne lance, ne reprend ni n'arrête rien, dans aucun dépôt.
2. Pour chaque dépôt inscrit au registre qui a un `.claude/deliver.json` (même invalide), l'un après l'autre, il fait l'arrêt d'urgence du dépôt décrit plus haut : toutes ses sessions de livraison en arrière-plan, `busy` comprises, sous `deliver <repo>#N` comme sous `deliver #N`, les issues coupées remises en « besoin d'un humain » avec le commentaire `<!-- deliver:stopped -->`, ce qui reste en place. Chaque ligne est préfixée par `<owner>/<repo> : `. Une session d'un dépôt non inscrit n'est jamais touchée. Un dépôt absent, qui n'est plus un dépôt Git ou sans `.claude/deliver.json` est signalé et sauté (pour ce dernier, `deliver-stop` dans le dépôt coupe des sessions qui y tourneraient encore).
3. Un dépôt dont l'arrêt échoue (board illisible, `gh` en erreur, configuration invalide, session qui refuse de s'arrêter) n'empêche pas l'arrêt des suivants : il est signalé, la sortie finit par « Arrêt global incomplet (en échec : …) » et le code de sortie est 1. Relancer `deliver-stop --all` (ou `deliver-stop` dans ce dépôt) jusqu'au code 0.

Chaque dépôt reçoit d'abord sa propre pause, marquée comme posée par l'arrêt global ; une fois son arrêt complet, cette pause est retirée, pour que la seule pause de la machine tienne tout. Un dépôt garde sa pause, et la sortie le dit, si elle était là avant l'arrêt global (`/deliver:auto stop` du dépôt, ou `touch`), si son arrêt est incomplet ou si la pause de la machine n'a pas pu être posée. Un `deliver-stop` du dépôt qui trouve une pause posée par l'arrêt global la fait sienne : l'arrêt global suivant ne la retire plus. Rien n'est supprimé ni poussé.

Reprise : `/deliver:auto resume` lève la pause de la machine et nomme les dépôts qui gardent la leur (à lever par `deliver-stop --resume` dans chacun) ; puis remettre en « prête » les issues coupées ou mises en attente, dont le commentaire `<!-- deliver:stopped -->` dit de lever la pause de la machine. Le hook refuse `deliver-stop --all` aux sessions de livraison.

Dernier recours, si une session échappe à tout (arrêt en échec, processus hors de contrôle) : révoquer le jeton `gh` qu'elle utilise coupe tout son accès au dépôt (push, PR, commentaires). Tant que les sessions partagent le jeton de l'utilisateur (`gh auth token`), le révoquer coupe aussi l'utilisateur, sur toutes ses machines : révoquer le jeton sur GitHub (Settings › Applications pour le jeton de `gh`, ou Settings › Developer settings pour un jeton personnel), puis `gh auth login` pour en créer un neuf. Un jeton dédié aux sessions rendrait ce recours ciblé.

## Configuration : `.claude/deliver.json`

Lue depuis la racine du worktree courant si le fichier y est, sinon depuis la racine du dépôt principal. La variable `DELIVER_CONFIG` impose un autre fichier, sauf pour le worker `deliver-tick`, qui lit toujours celui du dépôt principal de chaque dépôt inscrit.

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
  "loop": { "stallMinutes": 45 },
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
  "e2e": true,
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
| `statuses.toDefine` | non, avec `backlog` | | colonne « à définir », posée par l'humain : la boucle y prépare chaque ticket (`/deliver:prepare --auto`) et relance la préparation à chaque réponse |
| `statuses.backlog` | non, avec `toDefine` | | colonne où la préparation pose un ticket sans question ouverte, à relire par un humain avant de le passer en `ready` |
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
| `e2e` | non | `true` | test E2E de `/deliver:manual` (étape 7), booléen ; `false` le saute sur ce dépôt, quand il n'apporte rien de plus que les tests automatisés : étape marquée sautée dans le suivi, ni agent de test, ni données, ni commentaire `<!-- deliver:e2e -->`, et le rapport dit qu'aucun test E2E n'a été fait. `commands.verify` et `commands.e2e` tournent toujours. Lue dans le fichier du dépôt principal (`deliver-config get --main .e2e`) |
| `language` | non | `fr` | langue des textes ; seul `fr` existe |

`loop.interval` et `loop.maxParallel` ne se lisent plus dans ce fichier : le rythme et le plafond global dépendent de la machine (voir « Une boucle par machine »). Présents, ils sont ignorés et signalés par un avertissement de `deliver-config check` et `show`, sans erreur ; `/deliver:setup` propose de les retirer.

### Réglages locaux : `.claude/deliver.local.json`

Chaque utilisateur peut régler un dépôt pour sa machine sans toucher au fichier versionné : `.claude/deliver.local.json`, à la racine du dépôt principal, jamais commité (à ajouter au `.gitignore` du dépôt cible). Deux clés s'y règlent : `loop`, avec `maxParallel` (un plafond propre au dépôt, en plus du plafond global, qui ne compte que s'il est réglé) et `stallMinutes` (qui remplace celui de `.claude/deliver.json`), et `session`, qui ne se règle qu'ici (voir plus bas). Un `loop.interval` y est ignoré, avec un avertissement.

```json
{ "loop": { "maxParallel": 1, "stallMinutes": 60 } }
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

Le bac à sable ne convient pas à un projet qui passe par un démon local réservé à un groupe, comme un moteur de conteneurs : il retire aux commandes les groupes secondaires de l'utilisateur, si bien que tout outil, script ou hook Git qui ouvre un socket réservé à l'un d'eux (celui d'un moteur de conteneurs, par exemple) y est refusé. `sandbox.excludedCommands` n'y remédie pas : une commande n'en sort que si elle correspond tout entière au motif, or une session enchaîne presque toujours (`… | tail -15`, `… ; echo rc=$?`, `git status ; git push`) et la commande reste alors dans le bac à sable ; une commande qui en sort tourne, elle, sans aucune restriction, et un moteur de conteneurs donne de toute façon les droits de la machine. Pour un tel projet, `tokenCommand` seul, ou un utilisateur système dédié (`docs/design.md`, « Modèle de menace »).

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
| `deliver-config check \| get [--main] <filtre jq> \| show \| machine [<filtre jq>] \| path [--local \| --machine]` | valide la configuration, les réglages locaux et la configuration de la machine (une erreur par ligne, puis « Lance /deliver:setup pour configurer ce dépôt. » ; les clés ignorées en avertissement), lit une valeur avec les réglages locaux et les défauts appliqués (`--main` : dans le fichier du dépôt principal s'il existe, plutôt que dans la copie du worktree), liste chaque valeur effective avec son origine, lit une valeur de la machine, donne le fichier lu (`--local` : celui des réglages locaux, `--machine` : celui de la machine) |
| `deliver-run <nom> [arguments…]` | lance une commande du projet |
| `deliver-tick [--dry-run \| --overview]` | un passage du worker de la machine, depuis n'importe quel dossier : balayage des boards, puis pour chaque dépôt suivi tri des issues, lancement, reprise, arrêt des sessions, surveillance des PR en revue (conflit avec `main` ou nouveau commentaire : retouche relancée), tri de la mémoire des livraisons quand il est dû, compte rendu d'une ligne par issue préfixée de son dépôt, puis ménage. `--dry-run` travaille sur une copie de l'inbox et ne change ni l'inbox, ni le registre, ni le board, ni aucune session (seuls les fichiers de verrou sont ouverts). `--overview`, le passage à blanc de `/deliver:status` : `--dry-run` sans le préfixe `[essai]`, qui passe outre la pause de la machine, attend au plus `AUTO_DELIVER_OVERVIEW_WAIT` secondes (défaut 30) un passage en cours, laisse de côté le dépôt courant s'il n'est pas inscrit, et dit le plafond utilisé avant tout arrêt prévu (`plafond : 2/3`, et `<dépôt> : plafond du dépôt 1/2` pour un dépôt qui en règle un) |
| `deliver-overview` | la vue de `/deliver:status` : machine (pause, plafond utilisé, rythme), un bloc par dépôt inscrit (état, lignes de `deliver-tick --overview` qui le nomment, avec le lien de la question d'une issue en pause et la PR d'une issue en revue), inbox, puis les messages qui ne nomment aucun dépôt. Lecture seule |
| `deliver-timer check \| install [--systemd \| --cron] \| remove \| status` | timer système de la machine, depuis n'importe quel dossier : dit lequel est possible (code 78 : aucun, garder `/loop`), l'installe (lanceur, unités ou ligne cron, vérification de `gh` et `claude` dans son environnement ; remplace un timer déjà là, jamais un second), le retire, donne son état (code 0 : il tourne à l'intervalle de la machine avec le lanceur de la version installée ; 3 : arrêté, à un autre intervalle, avec un autre lanceur ou installé en partie ; 1 : aucun). L'installation `systemd` active linger ; le retrait retire aussi le maintien de l'instance WSL |
| `deliver-timer wsl [status \| install \| remove]` | sous WSL seulement (code 78 ailleurs) : maintien de l'instance par une tâche planifiée Windows à l'ouverture de la session Windows ; `status` (défaut) dit son état (0 : en marche, 3 : tâche sans maintien en marche, 1 : aucune), `install` la crée (ou la remplace) et la lance (code 3 si le maintien ne démarre pas), `remove` la retire |
| `deliver-repos add [<chemin>] \| remove [<chemin> \| <owner>/<repo>] \| list` | registre des dépôts de la machine : inscrit le dépôt (ou relit son nom), le désinscrit, liste chaque dépôt inscrit et son état (suivi, non suivi, ignoré et pourquoi) |
| `deliver-inbox add <owner>/<repo> <N> <source> [<colonne>] \| list` | dépose une issue à examiner dans l'inbox de la machine (la colonne n'est qu'une indication, jamais crue), liste l'inbox |
| `deliver-collect boards` | balaie une fois chaque board des dépôts suivis et dépose dans l'inbox les issues à examiner (code 1 si un board n'a pas pu être lu) ; dit le dépôt trouvé renommé ou transféré, et met le registre à jour |
| `deliver-pause on \| off \| status` | met la machine en pause, la lève, ou dit si elle l'est (code 1 et une ligne quand elle l'est) |
| `deliver-stop` | arrêt d'urgence du dépôt courant : pose sa pause, arrête ses sessions de livraison, rend les issues coupées à l'humain, liste ce qui reste en place |
| `deliver-stop --all` | arrêt d'urgence de toute la machine : pose la pause de la machine, fait l'arrêt de chaque dépôt inscrit (un dépôt en échec n'arrête pas les suivants, code 1), retire les pauses de dépôt qu'il a posées une fois leur arrêt complet |
| `deliver-stop --check` | code 1 et une ligne (depuis quand, comment reprendre) si la boucle est en pause, 0 sans rien dire sinon |
| `deliver-stop --resume` | retire la pause, sauf s'il reste des issues notées par l'arrêt (code 1, issues nommées) |
| `deliver-status <N> <rôle ou colonne>` | pose la colonne d'un rôle (`ready`, `inProgress`, `needsHuman`, `inReview`, et `toDefine`, `backlog` s'ils sont configurés) sur l'issue, en l'ajoutant au board au besoin |
| `deliver-status --get <N>` | donne la colonne de l'issue dans le board (rien si elle n'y est pas) |
| `deliver-status --check` | vérifie que le board est lisible et que son champ de statut a les cinq colonnes, plus `toDefine` et `backlog` s'ils sont configurés |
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
      "Bash(deliver-stop)",
      "Bash(deliver-stop --check)",
      "Bash(deliver-status *)",
      "Bash(deliver-clean)",
      "Bash(deliver-progress *)",
      "Bash(deliver-captures *)",
      "Bash(deliver-memory *)",
      "Bash(deliver-board *)",
      "Bash(deliver-session *)",
      "Bash(deliver-pause status)",
      "Bash(deliver-repos list)",
      "Bash(deliver-repos add)",
      "Bash(deliver-inbox list)",
      "Bash(deliver-overview)",
      "Bash(deliver-collect *)",
      "Bash(deliver-timer check)",
      "Bash(deliver-timer status)",
      "Bash(deliver-timer wsl status)",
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

Seules les commandes que les sessions lancent elles-mêmes y figurent : les appels à `gh project`, `gh api graphql`, `claude --bg` ou `claude stop` passent par les exécutables du plugin, déjà autorisés. Pas de `Bash(gh project *)`, `Bash(gh issue *)` ni `Bash(gh api *)` : ils ouvriraient l'édition ou la suppression d'issues et de projets, ou toute l'API. Pas de `Bash(deliver-stop *)` non plus : `deliver-stop --resume` lève la pause, ce qui revient à l'humain ; ni `Bash(deliver-pause *)` (mettre en pause ou reprendre la machine revient à l'humain), ni `Bash(deliver-repos *)` (`remove` désinscrit un dépôt), ni `Bash(deliver-inbox *)` (une session n'a pas à déposer dans l'inbox), ni `Bash(deliver-timer *)` (installer ou retirer le timer de la machine passe par l'accord demandé dans `/deliver:auto`). La configuration de la machine (`~/.config/deliver/`) est refusée en écriture aux sessions de livraison restreintes.

`/deliver:setup` les propose et ne les écrit qu'après accord. Le hook du plugin (`hooks/guard.sh`) refuse en plus, dans un worktree `.claude/worktrees/deliver-*`, toute forme de push forcé, miroir ou de suppression de branche distante (abréviations et grappes d'options courtes comprises, `-fu` par exemple), `git reset --hard` et ses abréviations, `git clean -f` ou `--force`, `gh pr merge`, même avec des options entre `pr` et `merge`, la levée de la pause d'un arrêt d'urgence (`deliver-stop --resume`, `rm` de `deliver.paused`), la pause et la reprise de la machine (`deliver-pause on` ou `off`, `rm` de `deliver/paused`) la désinscription d'un dépôt (`deliver-repos remove`) et tout geste sur le timer de la machine (`deliver-timer install` ou `remove`, `systemctl` qui arrête, active ou modifie `deliver-tick`, écriture ou suppression de ses unités ou du lanceur, `crontab` autre que `crontab -l`).

Ces filtres ne reconnaissent que des formes de commandes : une session détournée les contourne (`gh api` vers l'API de fusion, par exemple). Ce qui l'en empêche vraiment, c'est l'identité restreinte et l'isolation de la clé `session`, avec les règles du dépôt que guide `/deliver:setup`.

## État

Le plugin ne garde rien chez lui. L'état durable d'une livraison est la colonne de son issue dans le board. La machine garde le registre et sa configuration dans `${XDG_CONFIG_HOME:-~/.config}/deliver/` (`repos`, `config.json`), et dans `${XDG_STATE_HOME:-~/.local/state}/deliver/` l'inbox (`inbox/`, éléments en cours de traitement dans `inbox/processing/`, remis dans l'inbox au passage suivant si un passage s'interrompt), le verrou du worker (`worker.lock`), la pause de la machine (`paused`) et le dernier dépôt servi (`turn`), tous jetables sauf le registre. Seul le timer système, après accord, écrit ailleurs dans le dossier de l'utilisateur : `~/.local/bin/deliver-tick-run`, `~/.config/systemd/user/deliver-tick.service` et `.timer` ou une ligne de la crontab, et, avec cron, `tick.log` (et son `tick.log.lock`) dans `${XDG_STATE_HOME:-~/.local/state}/deliver/`. L'état local d'un dépôt reste dans le dépôt cible : worktrees `.claude/worktrees/deliver-<N>`, verrou `flock` sur `<git-common-dir>/auto-deliver.lock` (un seul passage ou ménage à la fois), fichier de pause `<git-common-dir>/deliver.paused` (arrêt d'urgence), commentaires d'issue marqués `<!-- deliver:progress -->`, `<!-- deliver:pause -->`, `<!-- deliver:stalled -->`, `<!-- deliver:stopped -->`, `<!-- deliver:e2e -->`, `<!-- deliver:done -->` et `<!-- deliver:questions -->`, corps d'issue préparé dont la première ligne est `<!-- deliver:prepared sha=… at=… -->`. Avec la clé `session`, le fichier de réglages des sessions de livraison vit dans `${XDG_STATE_HOME:-~/.local/state}/deliver/`, hors du dépôt, réécrit à chaque passage qui lance une session. Sur origin, la branche orpheline `deliver-e2e-captures` garde les captures du test E2E que montrent ces commentaires : ni fusionnée ni supprimée.

### Mémoire des livraisons

Ce qu'une livraison apprend sur le dépôt et qu'on ne peut relire nulle part ailleurs (piège de l'outillage, commande qui échoue, convention implicite, retour de revue qui reviendrait) sert aux suivantes. La mémoire vit dans `<git-common-dir>/deliver-memory/` du dépôt cible (`deliver-memory path`) : hors de tout arbre de travail, jamais versionnée, commune au dépôt principal et à ses worktrees, propre à la machine. Une note par fichier `<nom>.md`, dont la première ligne est le résumé ; `index.md`, régénéré à chaque écriture, liste les résumés ; `proposals.md` garde les propositions du tri pour les conventions, hors de l'index.

- `/deliver:manual` lit l'index au cadrage, puis le détail des seules notes du sujet ; avant son rapport, à chaque livraison et à chaque retouche après la PR, il note ce qu'il aurait voulu savoir avant de commencer, en pointeurs (`chemin:ligne`, `#N`, PR, commande), jamais en copie.
- Plafonds, tenus par `deliver-memory write` : 30 notes, résumé de 150 caractères, note de 1 500 octets. Mémoire pleine : la leçon rejoint une note proche, ou attend le tri.
- `/deliver:memory` trie : à la main, ou par la boucle tous les `memory.tidyDays` jours (session `deliver memory` en arrière-plan dans le dépôt principal, qui occupe une place sous le plafond global et celui du dépôt, et passe avant les issues de ce dépôt à lancer).

## Développement

```
bash tests/run.sh
shellcheck bin/* lib/*.sh hooks/*.sh tests/*.sh tests/stubs/stub
```

Les tests doublent `gh`, `claude`, `systemctl`, `systemd-run`, `loginctl`, `pgrep` et `pkill` par `tests/stubs/stub` sur le `PATH`, `crontab` par un faux qui garde la table dans un fichier, et le côté Windows de WSL (`schtasks.exe`, `whoami.exe`, `wslpath`) par des faux qui gardent les tâches dans des fichiers, avec un `HOME` jetable ; git est réel, dans un dépôt jetable. Conception : `docs/design.md`.
