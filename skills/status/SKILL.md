---
name: status
description: Vue d'ensemble de la machine de deliver, depuis n'importe quel dossier : pause de la machine, plafond utilisé et rythme de la boucle, puis chaque dépôt inscrit avec son état et ses livraisons (en cours avec leur session, prêtes en attente du plafond, en pause avec le lien de la question, en revue avec leur PR et leur adresse de test), et les éléments de l'inbox. Lecture seule.
disable-model-invocation: true
---

# /deliver:status

Lecture seule : rien n'est lancé, arrêté, déplacé ni écrit, ni session, ni colonne du board, ni fichier de l'inbox ou du registre. Marche depuis n'importe quel dossier, sans `.claude/deliver.json` : elle lit la machine, pas un dépôt.

1. Lancer `deliver-overview`, avec un délai de 300000 ms pour l'outil Bash : il attend jusqu'à 30 s qu'un passage du worker en cours finisse, puis lit chaque board, les sessions et les PR.
2. Relayer sa sortie telle quelle, dans un bloc de code. Elle donne :
   - **Machine** : la pause de la machine (depuis quand), le plafond utilisé (`2/3` : livraisons en cours sur toute la machine, plafond global), le rythme de la boucle (`loop.interval`) ;
   - **un bloc par dépôt inscrit** : son chemin et son état (suivi, non suivi, ignoré et pourquoi, en pause d'urgence), puis une ligne par issue que le prochain passage du worker regarde, telle que la dit `deliver-tick --overview` : en cours (avec la session), en attente (plafond), en pause (avec le lien de la question), en revue (avec l'adresse de test si `reviewUrl` est configurée, et la PR), une action que le prochain passage ferait étant suivie de « (au prochain passage) » ; un board illisible est signalé sous son dépôt, les autres restent affichés ;
   - **Inbox** : les éléments qui y restent, avec leur heure, leur source, la colonne vue et ce que le prochain passage en fera (`état : …`) ;
   - **Autres messages** : ce que le passage à blanc dit hors de tout dépôt (un passage du worker encore en cours après 30 s, une configuration de la machine invalide, `claude agents` en échec).
3. Rien d'autre : pas de commentaire sur l'état, sauf si l'utilisateur pose une question. Pour ouvrir une session : `claude attach <id>` ; pour agir : `/deliver:auto` (`stop`, `pause`, `resume`), `deliver-repos`, `/deliver:setup`.
