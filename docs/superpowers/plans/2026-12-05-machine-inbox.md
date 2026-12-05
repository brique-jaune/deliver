# Une boucle par machine (#26) : plan

Taille L. Conception : `docs/superpowers/specs/2026-12-05-machine-inbox-design.md`.

## Vérifié avant d'écrire le plan

- Le filtre `items(query:)` d'un board accepte plusieurs dépôts sous la forme `repo:a/x,b/y` (OU) ; deux `repo:` séparés se combinent en ET et ne rendent rien. Le balayage garde donc le filtre côté serveur, avec la liste des dépôts suivis qui pointent sur ce board.
- La relecture ciblée d'une issue passe par `repository(owner:, name:) { issue(number:) { state projectItems { project { number owner { login } } fieldValueByName } } }`.

## Découpage

- `lib/machine.sh` (sourcé par `lib/deliver.sh`) : chemins de la machine (`~/.config/deliver/…`, `~/.local/state/deliver/…`, `XDG_*` respectés), registre, configuration de la machine, inbox, balayage, relecture ciblée.
- `bin/deliver-repos` : `add [<chemin>]`, `remove [<chemin> | <owner>/<repo>]`, `list`.
- `bin/deliver-inbox` : `add <owner>/<repo> <N> <source> [<colonne>]`, `list`.
- `bin/deliver-collect` : `boards`.
- `bin/deliver-pause` : `on`, `off`, `status` (pause globale).
- `bin/deliver-tick` : le worker de la machine.
- `bin/deliver-config` : configuration de la machine (`machine`, `path --machine`), avertissements sur `loop.interval` et `loop.maxParallel` du fichier versionné, plafond propre au dépôt seulement en local.
- `bin/deliver-stop` et `lib/deliver.sh` : sessions reconnues sous `deliver #N` et `deliver <repo>#N`.
- `hooks/guard.sh` : refuse `deliver-pause` et le retrait du fichier de pause globale depuis une session de livraison.

## Worker : un passage

1. Pause globale : sortie en une ligne. Inscription du dépôt courant s'il a un `.claude/deliver.json` (pas en `--dry-run`, qui le prend seulement en compte).
2. Verrou machine : `flock(1)` relance le worker en lui tenant le verrou, sans transmettre le descripteur ; un second passage sort aussitôt (« passage déjà en cours »).
3. Dépôts suivis (registre + configuration valide), configuration de la machine, retour de `processing/`, balayage, une lecture de `claude agents --json`.
4. Tri, dépôt par dépôt, sous le verrou du dépôt (non bloquant ; tenu ailleurs : ses éléments restent pour le passage suivant) : pause du dépôt, sessions finies, session bloquée, en pause, en cours, retouches lues ; chaque action qui demande une place (tri de la mémoire, lancement, reprise d'une session morte, retouche) rejoint la file du dépôt, dans l'ordre d'aujourd'hui.
5. Lancements : tour à tour entre les files des dépôts, sous le plafond global et celui du dépôt s'il est réglé ; le verrou du dépôt est repris pour chaque lancement, sa pause revérifiée.
6. Éléments arrivés pendant le passage : traités après le reste (deux tours au plus), une issue déjà lancée dans ce passage comptant comme en cours.
7. Ménage de chaque dépôt suivi, sous son verrou.

Compte rendu : chaque ligne d'une issue préfixée `owner/repo#N`, les autres `owner/repo : …`.

## Étapes

1. Fondations : `lib/machine.sh` (chemins, registre, inbox), `deliver-repos`, `deliver-inbox`, noms de session dans `lib/deliver.sh`. Tests `repos_test.sh`, `inbox_test.sh`.
2. En parallèle :
   - configuration de la machine et `deliver-config` (tests `config_test.sh`) ;
   - `deliver-stop` sous les deux noms, `deliver-pause`, hook (tests `stop_test.sh`, `pause_test.sh`, `guard_test.sh`) ;
   - balayage et relecture ciblée, `deliver-collect` (tests `collect_test.sh`).
3. Worker `deliver-tick`, tests `tick_test.sh` adaptés (préfixe, nom de session) et nouveaux : routage multi-dépôts, plafond global et du dépôt, tour à tour, pauses, verrou de dépôt tenu ailleurs, éléments ciblés.
4. Skills `auto`, `setup`, `config`, `manual` (nom de session), README, `docs/design.md`.
