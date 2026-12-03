---
name: config
description: Affiche la configuration effective de deliver pour le dépôt courant, `.claude/deliver.json`, réglages locaux de `.claude/deliver.local.json`, défauts et variables d'environnement appliqués, avec l'origine de chaque valeur. Lecture seule.
disable-model-invocation: true
---

# /deliver:config

Lecture seule : rien n'est écrit, ni fichier ni board.

1. Lancer `deliver-config show` depuis le répertoire courant (dans un worktree, c'est la configuration que ce worktree lit).
2. Relayer sa sortie telle quelle, dans un bloc de code. Chaque ligne donne `clé = valeur (origine)`, l'origine étant `dépôt` (`.claude/deliver.json`), `local` (`.claude/deliver.local.json`), `défaut`, ou la variable d'environnement `AUTO_DELIVER_MAX` / `AUTO_DELIVER_STALL_MINUTES` qui l'impose à `deliver-tick`.
3. Un code de sortie non nul : relayer le message d'erreur et renvoyer vers `/deliver:setup`, sans réessayer.

Rien d'autre : pas de commentaire sur les valeurs, sauf si l'utilisateur pose une question. Pour changer une valeur partagée, `/deliver:setup` ; pour régler la boucle sur sa seule machine, `.claude/deliver.local.json` (voir `${CLAUDE_PLUGIN_ROOT}/README.md`).
