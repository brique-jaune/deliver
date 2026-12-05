# Timer système pour `deliver-tick` (issue #16)

Taille M. Un passage de la boucle ne doit plus coûter de tour de modèle : un timer du système lance `deliver-tick` directement, `/loop` reste le repli.

## Ce qui change

Côté utilisateur :

- `/deliver:auto` regarde d'abord si un timer système est possible (`deliver-timer check`). Oui : il propose de l'installer (recommandé) ou de garder `/loop`. Installé, la boucle tourne sans session Claude ouverte, et le skill dit où lire les comptes rendus.
- `/deliver:auto stop` retire le timer du dépôt, après accord.
- `/deliver:auto` sur un dépôt qui a déjà son timer le signale (état, prochain passage, comptes rendus) au lieu de lancer en plus une `/loop`.
- `/deliver:auto tick` ne change pas : un passage à la main, sous le même verrou.

Côté technique :

- `bin/deliver-timer check | install [--systemd | --cron] | remove | status` :
  - `check` : dit quel timer est possible. `systemd` si `systemctl --user` répond ; sinon, hors WSL, `cron` si `crontab` existe et qu'un démon `cron` ou `crond` tourne ; sinon aucun (code 78 : garder `/loop`). Signale WSL (`WSL_DISTRO_NAME` ou `/proc/sys/fs/binfmt_misc/WSLInterop`) : la boucle ne tourne que tant que l'instance WSL est allumée ; et, hors WSL, l'absence de `Linger` (`loginctl enable-linger` pour qu'elle survive à la déconnexion).
  - `install` : copie le lanceur stable `~/.local/bin/deliver-tick-run`, écrit le service commun `deliver-tick@.service` (`WorkingDirectory=%f`, `KillMode=process` pour que les sessions lancées survivent au passage), l'environnement du dépôt dans `deliver-tick@<chemin échappé>.service.d/environment.conf` (`PATH` explicite : dossiers de `gh`, `claude`, `jq`, `git`, `flock`, puis le `PATH` de l'installation sans les dossiers de plugins de Claude Code ; `DELIVER_PLUGIN` = clé du plugin dans le registre ; `CLAUDE_CONFIG_DIR` s'il est posé) et le timer du dépôt `deliver-tick@<chemin échappé>.timer` (`OnUnitActiveSec=<loop.interval>`), vérifie dans l'environnement du service que `gh` et `claude` sont authentifiés (`deliver-tick-run --check` par `systemd-run --user --wait --pipe`), active le timer. Le premier passage reste celui que `/deliver:auto` lance avant de proposer le timer ; le timer part ensuite tous les `loop.interval`. En `cron` : une ligne marquée `# deliver-tick <dépôt>` dans la crontab, intervalle converti en expression cron, comptes rendus dans `~/.local/state/deliver/<chemin échappé>.log`, vérification par `env -i`. Rejouée, elle remplace l'installation (nouvel intervalle, nouveau `PATH`).
  - `remove` : arrête et supprime le timer du dépôt, ou sa ligne cron ; le service commun et le lanceur restent tant qu'un autre dépôt a son timer.
  - `status` : timer installé, prochain passage, commande pour lire les comptes rendus ; code 0 s'il tourne à l'intervalle de la configuration, 3 s'il est arrêté ou à un autre intervalle, 1 si rien n'est installé.
- `lib/tick-run.sh`, copié en `~/.local/bin/deliver-tick-run` : retrouve à chaque appel le dossier du plugin dans le registre de Claude Code (`${CLAUDE_CONFIG_DIR:-~/.claude}/plugins/installed_plugins.json`, clé `DELIVER_PLUGIN`), en préférant l'entrée `project` ou `local` dont `projectPath` est le dépôt, puis l'entrée `user`, et lance son `bin/deliver-tick`. Jamais le plus grand numéro de version du cache. `--check` vérifie `gh auth status` et `claude auth status`. Avec `DELIVER_TICK_LOG`, écrit l'heure puis la sortie du passage dans ce fichier, réduit quand il dépasse 1 Mio.
- Le verrou `auto-deliver.lock` ne change pas : `deliver-tick` le prend lui-même, quel que soit son lanceur.

Hors périmètre : `launchd` (macOS), garder l'instance WSL allumée (#17), une colonne ou une clé de configuration dédiée au timer.

## Étapes

1. `deliver-timer` et le lanceur, avec leurs tests (`tests/timer_test.sh`, `systemctl`, `systemd-run`, `loginctl`, `pgrep` doublés par le stub, `crontab` par un faux qui garde la table dans un fichier ; `HOME` dans le bac à sable).
2. `/deliver:auto` (démarrage, `stop`, timer déjà installé) et les permissions `Bash(deliver-timer check)` et `Bash(deliver-timer status)` dans `/deliver:setup`.
3. README et `docs/design.md`.
