# Timer système de la boucle machine (issue #16)

Taille M. Un passage de la boucle ne doit plus coûter de tour de modèle : un timer du système lance le worker de la machine, `deliver-tick`, directement ; `/loop` reste le repli.

Réécrit après #26 (boucle par machine) : le premier modèle de cette branche, un timer par dépôt (`deliver-tick@.service`, `WorkingDirectory=%f`, journal par dépôt), est abandonné. Restent le lanceur stable hors du cache des plugins, la détection de WSL, le `PATH` explicite de l'unité, la vérification de `gh` et `claude` dans l'environnement du timer et le repli cron.

## Ce qui change

Côté utilisateur :

- `/deliver:auto` regarde, après l'inscription du dépôt et les vérifications, si le timer de la machine tourne déjà (`deliver-timer status`). Oui : il le dit (prochain passage, comptes rendus) et s'arrête, sans second timer ni `/loop` en plus, quel que soit le dépôt d'où il est lancé. Non : premier passage, puis proposition du timer (recommandé) ou de `/loop`, après `deliver-timer check`.
- `/deliver:auto timer` donne l'état du timer ; `/deliver:auto timer remove` le retire, après accord. `/deliver:auto stop` reste l'arrêt d'urgence du dépôt, `pause` et `resume` la pause de la machine, que le worker respecte quel que soit son lanceur.
- `/deliver:auto tick` ne change pas : un passage à la main, sous le verrou machine.

Côté technique :

- `bin/deliver-timer check | install [--systemd | --cron] | remove | status`, lançable depuis n'importe quel dossier :
  - `check` : `systemd` si `systemctl --user` répond ; sinon, hors WSL, `cron` si `crontab` existe et qu'un démon `cron` ou `crond` tourne ; sinon aucun (code 78 : garder `/loop`). Avertit sous WSL (`WSL_DISTRO_NAME` ou `/proc/sys/fs/binfmt_misc/WSLInterop`) et, hors WSL, sans « linger ».
  - `install` : copie le lanceur `~/.local/bin/deliver-tick-run`, vérifie dans l'environnement du timer que `gh` et `claude` sont connectés (`systemd-run --user --wait --pipe`, ou `env -i` pour cron), puis écrit `~/.config/systemd/user/deliver-tick.service` (`Type=oneshot`, `WorkingDirectory=%h`, `PATH`, `DELIVER_PLUGIN`, `CLAUDE_CONFIG_DIR` s'il est posé, `KillMode=process`) et `deliver-tick.timer` (`OnActiveSec` et `OnUnitActiveSec` à `loop.interval` de la machine), et l'active ; ou, en cron, une seule ligne marquée `# deliver-tick`, comptes rendus dans `~/.local/state/deliver/tick.log`. Rejouée, elle remplace l'installation (un seul timer, jamais deux).
  - `remove` : retire le timer (unités ou ligne cron) et le lanceur.
  - `status` : code 0 si le timer tourne à l'intervalle de la machine avec le lanceur de cette version, 3 s'il est arrêté, à un autre intervalle ou avec un lanceur d'une autre version (une installation le remet d'aplomb), 1 si rien n'est installé.
- `lib/tick-run.sh`, copié en `~/.local/bin/deliver-tick-run` : lit à chaque appel le dossier du plugin installé au niveau de l'utilisateur dans le registre de Claude Code (`${CLAUDE_CONFIG_DIR:-~/.claude}/plugins/installed_plugins.json`, clé `DELIVER_PLUGIN`, entrée `user`), jamais le plus grand numéro de version du cache ni une installation d'un projet, et lance son `bin/deliver-tick`. `--check` vérifie `gh auth status` et `claude auth status`. Avec `DELIVER_TICK_LOG`, écrit l'heure puis la sortie du passage dans ce fichier, réduit au-delà de 1 Mio.
- `loop.interval` : non nul, sans zéro en tête (refusé par `deliver-config`).
- `deliver-tick` lit les transcriptions des sessions sous `CLAUDE_CONFIG_DIR` s'il est posé.
- Le hook refuse `deliver-timer install` et `remove` depuis une session de livraison ; `/deliver:setup` propose `Bash(deliver-timer check)` et `Bash(deliver-timer status)`.
- Le verrou machine `worker.lock` ne change pas : `deliver-tick` le prend lui-même, quel que soit son lanceur.

Hors périmètre : `launchd` (macOS), garder l'instance WSL allumée (#17), un rythme de balayage distinct de celui du worker.

## Étapes

1. `deliver-timer` et le lanceur, avec leurs tests (`tests/timer_test.sh` : `systemctl`, `systemd-run`, `loginctl`, `pgrep` doublés par le stub, `crontab` par un faux qui garde la table dans un fichier, `HOME` dans le bac à sable ; lanceur qui suit une mise à jour du registre ; passage refusé par le verrou machine tenu), validation de `loop.interval`, transcriptions sous `CLAUDE_CONFIG_DIR`, hook.
2. `/deliver:auto` (démarrage, `timer`, `timer remove`) et les permissions de `/deliver:setup`.
3. README et `docs/design.md`.
