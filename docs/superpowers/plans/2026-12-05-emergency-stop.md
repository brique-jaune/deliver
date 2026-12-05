# Arrêt d'urgence de la livraison automatique (#22)

Taille M : la boucle (`deliver-tick`), un nouvel exécutable (`deliver-stop`), les skills `auto` et `manual`, la documentation.

## Ce qui change

- **Interrupteur** : le fichier `<git-common-dir>/deliver.paused` du dépôt cible. Présent, `deliver-tick` sort aussitôt (code 0) en une ligne, avant même de lire la configuration puis de nouveau après le verrou, avant toute lecture du board ou des sessions : ni lancement, ni reprise, ni arrêt, ni ménage. `--dry-run` aussi.
- **`deliver-stop`** (derrière `/deliver:auto stop`) :
  1. pose le fichier de pause (contenu : heure UTC de la pose, puis les issues notées, voir 4) ;
  2. arrête aussitôt les sessions (point 3), puis attend le verrou de la boucle (au plus 60 s) pour qu'un passage en cours finisse, et arrête celles qu'il a lancées ; au-delà, continue en le signalant (après relecture : attendre d'abord laissait travailler les sessions pendant l'attente) ;
  3. arrête (`claude stop`) chaque session en arrière-plan de ce dépôt qui est une livraison (`cwd` dans un worktree `deliver-*`, ou nom `deliver #N`), `busy` comprises ; une session interactive n'est pas arrêtée (un humain y est, et ce peut être la session qui lance la commande) : elle est signalée ;
  4. pour chaque session arrêtée dont l'issue est dans la colonne `inProgress` ou `ready` : issue passée en `needsHuman` et commentaire `<!-- deliver:stopped -->` qui dit comment relancer ; une issue dans une autre colonne (`needsHuman`, `inReview`…) garde sa colonne, et reçoit le commentaire si sa session était `busy`. Ajouts de la relecture : une session au repos dont l'issue est déjà en `needsHuman` reste ouverte (sa reprise garde sa conversation) ; une issue en `inProgress` dont le worktree n'a plus de session est aussi rendue (« mise en attente »), mais seulement si la liste des sessions et les colonnes sont sûres (verrou pris, sessions et board relus après l'attente ; sinon les sessions sont arrêtées et leur issue notée dans le fichier de pause, comme les livraisons sans session, puis réglées par l'arrêt suivant ; sont aussi notées les issues dont la session refuse de s'arrêter ou que GitHub a refusé de rendre, et, board illisible, chaque worktree sans session ; `--resume` refuse tant qu'une issue reste notée) ; des PR illisibles donnent le code 1 ;
  5. liste ce qui reste en place : chaque worktree `deliver-*`, sa branche et sa PR ouverte s'il y en a une ; rien n'est supprimé ni poussé.
  Code 1 si un arrêt, un changement de colonne, un commentaire ou une lecture a échoué, ou si le verrou est resté tenu ; 0 sinon.
- **`deliver-stop --check`** : code 0 sans rien dire hors pause ; code 1 avec une ligne (depuis quand, comment reprendre) en pause.
- **`deliver-stop --resume`** : retire le fichier de pause, et le dit (ou dit qu'il n'y en avait pas) ; refuse (code 1) tant que des issues y sont notées.
- **`/deliver:auto`** : refuse de démarrer tant que `deliver-stop --check` échoue ; nouveaux arguments `stop` et `resume`.
- **`/deliver:manual`** : le marqueur `<!-- deliver:stopped -->` déclenche une reprise, comme `pause` et `stalled`.
- **Documentation** : README (commande, exécutable, permissions, état, marqueurs), `docs/design.md` (section « Arrêt d'urgence », dernier recours par révocation du jeton), skill `setup` (permission `deliver-stop`).

## Hors périmètre

- Le timer système et la boucle durable : elles lisent la même pause, rien à faire de plus ici.
- Le jeton dédié aux sessions : seule la révocation du jeton actuel est documentée.

## Étapes

1. `lib/deliver.sh` : `pause_file`, et `issue_of_session` déplacée depuis `deliver-tick` pour être partagée. `deliver-tick` sort sur la pause. Tests dans `tests/tick_test.sh`.
2. `bin/deliver-stop` et `tests/stop_test.sh` : arrêt, colonnes et commentaires, sessions d'un autre dépôt intactes, `--check`, `--resume`, ce qui reste en place.
3. Skills `auto`, `manual`, `setup`, README et `docs/design.md`.
