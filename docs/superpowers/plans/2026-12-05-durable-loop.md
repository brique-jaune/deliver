# Boucle durable après redémarrage (#17)

## Point de départ

#37 a livré le timer système de la machine (`deliver-timer`) : un seul timer `systemd --user` (ou une ligne `cron` hors WSL), activé au démarrage (`WantedBy=timers.target`), un premier passage `OnActiveSec` après l'activation, `/deliver:auto` qui voit un timer déjà actif au lieu d'en lancer un second, et `/deliver:auto timer remove` pour l'arrêter. Restent deux trous qui empêchent la boucle de repartir seule après un redémarrage :

1. **Linger** : sans lui, `systemd --user` ne démarre qu'à la première connexion de l'utilisateur. Aujourd'hui l'installation le signale seulement.
2. **WSL** (commentaire de l'issue) : un timer `systemd --user` ne garde pas l'instance allumée ; elle s'éteint environ une minute après le dernier terminal, et rien ne la rallume après un redémarrage de Windows.

## Ce qui change

- `deliver-timer install` (mode `systemd`) active le linger s'il manque (`loginctl enable-linger <utilisateur> --no-ask-password`, sans invite) ; un refus est dit, avec la commande `sudo` à lancer. Le retrait du timer ne le désactive pas (d'autres services peuvent en dépendre), ce que la sortie dit.
- Nouvelle sous-commande `deliver-timer wsl [status | install | remove]`, seulement sous WSL (code 78 ailleurs) : une tâche planifiée Windows de l'utilisateur, `deliver-wsl-<distribution>-<utilisateur>`, déclenchée à l'ouverture de sa session Windows, qui lance sans fenêtre `wsl.exe -d <distribution> -u <utilisateur> --exec ~/.local/bin/deliver-wsl-keepalive` (un script qui dort sans fin). Tant qu'il tourne, l'instance reste allumée, donc le timer aussi.
  - `install` : écrit le script, crée la tâche par `schtasks.exe /Create /XML` (XML en UTF-16 : déclencheur à l'ouverture de session de l'utilisateur, aucune limite de durée, sur batterie aussi, redémarrage en cas d'échec, une seule instance), puis la lance tout de suite si le script ne tourne pas déjà.
  - `status` : 0 tâche présente et script en marche, 3 tâche présente mais script arrêté, 1 aucune tâche.
  - `remove` : supprime la tâche, arrête le script, retire le fichier.
  - `deliver-timer remove` retire aussi ce maintien sous WSL ; `deliver-timer status` ajoute une ligne qui dit son état ; l'avertissement WSL de `check` et `install` pointe vers `deliver-timer wsl install`.
- `/deliver:auto` : sous WSL, une fois le timer installé ou trouvé actif, `deliver-timer wsl status` ; absent ou arrêté, demander l'accord (il touche la configuration Windows) puis `deliver-timer wsl install`. `timer remove` le mentionne.
- `hooks/guard.sh` : `deliver-timer wsl install|remove`, `schtasks` qui crée, change, lance, arrête ou supprime une tâche, et les gestes sur le script de maintien sont refusés aux sessions de livraison.
- README, `docs/design.md`, permissions proposées par `/deliver:setup` (`deliver-timer wsl status`).

## Hors périmètre

- Les réglages `instanceIdleTimeout` et `vmIdleTimeout` de `.wslconfig` : documentés seulement par des sources communautaires, et contredits par le bug WSL #40363 sans processus long ; la tâche planifiée suffit seule.
- Démarrer WSL avant toute ouverture de session Windows (tâche « au démarrage ») : elle demanderait de stocker le mot de passe Windows dans le planificateur. Après un redémarrage de Windows, la boucle repart à l'ouverture de session.
- La veille de Windows : rien ne tourne pendant la veille ; le timer monotone reprend au réveil.
- `launchd` (macOS), toujours hors périmètre.

## Étapes

1. `deliver-timer` : linger à l'installation, sous-commande `wsl`, retrait et état ; tests dans `tests/timer_test.sh` (faux `schtasks.exe`, `whoami.exe`, `wslpath`, `pkill`).
2. Hook : refus des gestes du maintien WSL ; tests dans `tests/guard_test.sh`.
3. Skills `auto` et `setup`, README, `docs/design.md`.
