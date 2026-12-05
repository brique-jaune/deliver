---
name: config
description: Affiche la configuration effective de deliver pour le dépôt courant, `.claude/deliver.json`, réglages locaux de `.claude/deliver.local.json`, configuration de la machine, défauts et variables d'environnement appliqués, avec l'origine de chaque valeur. Lecture seule.
disable-model-invocation: true
---

# /deliver:config

Lecture seule : rien n'est écrit, ni fichier ni board.

1. Lancer `deliver-config show` depuis le répertoire courant (dans un worktree, c'est la configuration que ce worktree lit).
2. Relayer sa sortie telle quelle, dans un bloc de code. Chaque ligne donne `clé = valeur (origine)`, l'origine étant `dépôt` (`.claude/deliver.json`), `local` (`.claude/deliver.local.json`), `défaut`, ou la variable d'environnement `AUTO_DELIVER_STALL_MINUTES` qui l'impose à `deliver-tick` ; les lignes `machine …` donnent la configuration de la machine (`~/.config/deliver/config.json`, origine `machine`, `défaut` ou `AUTO_DELIVER_MAX`). Les lignes `avertissement :` signalent des clés ignorées (rythme ou plafond global encore dans `.claude/deliver.json`) : les relayer aussi.
3. Un code de sortie non nul : relayer le message d'erreur et renvoyer vers `/deliver:setup`, sans réessayer.

Rien d'autre : pas de commentaire sur les valeurs, sauf si l'utilisateur pose une question. Pour changer une valeur partagée ou la configuration de la machine, `/deliver:setup` ; pour un plafond propre au dépôt, `.claude/deliver.local.json` (voir `${CLAUDE_PLUGIN_ROOT}/README.md`). Les dépôts que suit la machine : `deliver-repos list`.
