# Mémoire partagée entre livraisons (#19) : plan

Taille M : un nouvel exécutable (contrat de fichiers), une clé de configuration, un passage de la boucle, un nouveau skill et les étapes 2 et 10 de `/deliver:manual`.

## Ce qui change

- Pour l'utilisateur : chaque livraison lit au cadrage ce que les précédentes ont appris sur le dépôt (pièges de l'outillage, retours de revue récurrents, conventions implicites), et en laisse à son tour au rapport ou après une retouche demandée en revue. `/deliver:memory` trie cette mémoire (doublons, notes périmées) et propose de faire passer les leçons stables dans les conventions ; la boucle le lance seule tous les `memory.tidyDays` jours.
- Côté technique :
  - mémoire dans `<git-common-dir>/deliver-memory/` du dépôt cible : hors des worktrees et de tout arbre de travail, jamais versionnée, partagée par tous les worktrees ; une note par fichier `<nom>.md` (première ligne : le résumé), et `index.md` régénéré à chaque écriture ;
  - `bin/deliver-memory path | index | show <nom>… | write <nom> <fichier> | remove <nom>… | proposals [<fichier> | --count] | due | tidied` ; plafonds : 30 notes, résumé de 150 caractères au plus, note de 1 500 octets au plus ; écritures sous verrou `flock` ;
  - propositions du tri pour les conventions dans `proposals.md`, une ligne `- ` par proposition, 4 000 octets au plus : ni une note, ni dans l'index ;
  - `memory.tidyDays` (défaut 7, de 1 à 3650) dans `.claude/deliver.json` ; les réglages entiers sont relus en entiers simples au chargement, quelle que soit leur écriture JSON (`7.0`, `1e1`) ;
  - `deliver-tick` : session `deliver memory` en arrière-plan lancée dans le dépôt principal (`/deliver:memory --auto`) quand le tri est dû et qu'une place est libre sous le plafond, avant les issues à lancer ; elle occupe une place tant qu'elle tourne, est arrêtée une fois finie (avec le nombre de propositions au compte rendu) ou bloquée ;
  - `skills/memory/SKILL.md` (`/deliver:memory [--auto]`) ;
  - `/deliver:manual` : lecture de l'index au cadrage, notes à l'étape 10 ;
  - README et `docs/design.md`, permission `Bash(deliver-memory *)` dans `/deliver:setup`.

## Hors périmètre

- Écriture automatique dans les conventions du dépôt : le tri propose, l'humain décide (et livre le changement par une issue ou `/deliver:manual`).
- Mémoire partagée entre machines : elle vit dans le clone local.

## Étapes

1. `deliver-memory` et `tests/memory_test.sh`, plus `memory.tidyDays` dans la configuration (`lib/deliver.sh`, `tests/config_test.sh`).
2. `deliver-tick` : lancement, suivi et arrêt de la session de tri (`tests/tick_test.sh`).
3. Skills (`memory`, `manual`, `auto`, `setup`) et documentation.
