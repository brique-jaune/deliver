# /deliver:status : vue d'ensemble de la machine (#33)

Taille M : un nouvel exécutable, un mode du worker, un skill, la doc.

## Ce qui change

- **Pour l'utilisateur** : `/deliver:status`, depuis n'importe quel dossier, affiche en lecture seule la machine (pause, plafond utilisé `2/3`, rythme), chaque dépôt inscrit avec son état (suivi, non suivi, ignoré et pourquoi, en pause d'urgence) et ce qui s'y passe (livraisons en cours avec leur session, prêtes en attente du plafond, en pause avec le lien de la question, en revue avec la PR et l'adresse de test), puis l'inbox.
- **Côté technique** :
  - `deliver-tick --overview` : le passage à blanc de `--dry-run` (aucune nouvelle logique de tri), avec trois différences : il ignore la pause de la machine (la vue la dit elle-même), il attend le verrou du worker au plus `AUTO_DELIVER_OVERVIEW_WAIT` secondes (défaut 30) au lieu de renoncer aussitôt, et il dit le plafond utilisé (`plafond : 2/3`, et `<dépôt> : plafond du dépôt 1/2` quand un dépôt en règle un). Il ne prend pas en compte le dépôt courant non inscrit, et ses lignes n'ont pas le préfixe `[essai]`.
  - `deliver-overview` : assemble la vue. Machine (pause, plafond lu dans la sortie du worker, `loop.interval`), inbox lue avant le passage (`deliver-inbox list`), puis les lignes du passage à blanc rangées sous leur dépôt (préfixe `<owner>/<repo>`), une action prévue suivie de « (au prochain passage) », une issue en pause complétée du lien de son dernier commentaire `<!-- deliver:pause -->`, `stalled` ou `stopped`, une issue en revue complétée de l'URL de sa PR ouverte. Les lignes qui ne nomment aucun dépôt inscrit vont sous « Autres messages ».
  - `registry_state` (`lib/machine.sh`) : l'état d'un dépôt inscrit, partagé entre `deliver-repos list` et `deliver-overview`.
  - `skills/status/SKILL.md` : lance `deliver-overview`, relaie sa sortie telle quelle.

## Hors périmètre

- Aucune nouvelle source : pas de suivi des issues `needsHuman` sans worktree ni session (ce ne sont pas des livraisons), pas de lecture des checks de PR.
- Pas de rafraîchissement continu (`/loop` le permet déjà).

## Étapes

1. `lib/machine.sh` (`registry_state`), `deliver-repos list` qui l'utilise ; `deliver-tick --overview` ; tests du worker (`tests/tick_test.sh`).
2. `bin/deliver-overview`, tests (`tests/overview_test.sh`) : machine, dépôts, liens, inbox, lecture seule, board illisible, verrou tenu.
3. `skills/status/SKILL.md`, README (commandes, exécutables, permissions), `docs/design.md`, liste des permissions de `/deliver:setup`.
