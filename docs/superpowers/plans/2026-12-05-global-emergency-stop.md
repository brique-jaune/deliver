# Arrêt d'urgence global (#27) : plan

Taille M : nouveau contrat (`deliver-stop --all`, `/deliver:auto stop --all`), qui touche le script d'arrêt, la pause de la machine, le garde-fou des sessions, le skill `auto` et la documentation.

## Ce qui change

- `deliver-stop --all` (derrière `/deliver:auto stop --all`), lancé de n'importe où :
  1. pose la pause de la machine (`~/.local/state/deliver/paused`), comme `deliver-pause on` ;
  2. pour chaque dépôt inscrit au registre qui a un `.claude/deliver.json` (même invalide : ses sessions s'arrêtent quand même), lance l'arrêt du dépôt (`deliver-stop` dans ce dépôt), dont chaque ligne de compte rendu est préfixée par `<owner>/<repo> : ` ; un dépôt absent ou qui n'est plus un dépôt Git est signalé et sauté ; un dépôt en échec n'empêche pas les suivants ;
  3. une fois l'arrêt d'un dépôt complet (code 0), retire la pause du dépôt qu'il vient de poser, pour que la seule pause de la machine tienne tout et que `/deliver:auto resume` suffise à reprendre ; une pause du dépôt posée avant l'arrêt global, ou un arrêt incomplet (issues notées), garde la pause du dépôt, et le compte rendu le dit ; si la pause de la machine n'a pas pu être posée, les pauses des dépôts restent toutes ;
  4. finit par un bilan : dépôts arrêtés, dépôts en échec (code 1), et comment reprendre.
- Le commentaire `<!-- deliver:stopped -->` dit comment relancer selon l'état réel : machine en pause, il demande de lever la pause de la machine (`/deliver:auto resume`) et celle du dépôt s'il en reste une, puis de remettre le ticket en « prête ». Un arrêt lancé par `--all` se nomme `deliver-stop --all` dans le commentaire.
- La pose de la pause de la machine devient une fonction de `lib/machine.sh`, partagée par `deliver-pause on` et `deliver-stop --all`. Le message de `deliver-pause on` renvoie vers `/deliver:auto stop --all` pour couper les sessions en cours.
- Garde-fou (`hooks/guard.sh`) : une session de livraison ne lance pas `deliver-stop --all`, qui met la machine en pause (même règle que `deliver-pause on`).

Hors périmètre : la levée de la pause de la machine ne change pas (`deliver-pause off`) ; aucune suppression de worktree, branche ou PR ; pas de reprise automatique des issues coupées.

## Étapes

1. **Script** : `lib/machine.sh` (pose de la pause de la machine), `bin/deliver-pause` (s'en sert), `bin/deliver-stop` (`--all`, commentaire selon la pause de la machine), `hooks/guard.sh`. Tests d'abord : `tests/stop_all_test.sh` (nouveau : plusieurs dépôts inscrits, deux noms de session, sessions d'un dépôt non inscrit gardées, dépôt en échec qui n'empêche pas les autres, pauses des dépôts retirées ou gardées, rien de supprimé), compléments dans `tests/stop_test.sh`, `tests/pause_test.sh` et `tests/guard_test.sh`.
2. **Skill** : `skills/auto/SKILL.md` (`stop --all`, argument-hint, description, délai de l'outil Bash).
3. **Documentation** (étape 6 de la livraison) : README et `docs/design.md`, arrêt global et reprise.
