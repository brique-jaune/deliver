# 4. Code

Fichier de `/deliver:manual` (étape 4), lu à l'entrée de l'étape. Les règles permanentes et le mode `--auto` de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md` s'appliquent.

- Test d'abord : écrire le test, constater son échec, puis le code.
- Seulement les tests des fichiers touchés, lancés comme le disent les conventions (filtre du lanceur de tests, lint de la partie touchée).
- Un commit par étape cohérente.

## Mode sous-agents : paralléliser tout ce qui peut l'être

Tout ce qui ne dépend pas d'un autre résultat part dans **le même message** :

- Explorations de départ : une par partie du code concernée, en parallèle.
- **Tâches qui partagent une ressource** (selon les conventions, par exemple une base de test commune) : dans le worktree de la livraison seulement, sur son environnement, une à la fois.
- **Autres tâches indépendantes** : chacune dans son propre worktree de tâche (`git worktree add <racine du dépôt principal>/.claude/worktrees/<nom>-<tâche> -b <branche>-<tâche>`), chaque chemin de `deliver-config get '.taskWorktreeLinks[]'` en lien symbolique vers celui du worktree de la livraison, jamais commité. Ces tâches tournent en parallèle entre elles et en parallèle des tâches du worktree de la livraison. Dans ces worktrees de tâche, aucune commande de l'environnement du projet (`deliver-run` compris) : seulement les tests et le lint de la tâche.
- La relecture d'une tâche du plan tourne en parallèle de la tâche suivante du plan. Ce parallélisme s'arrête à l'étape 4 : toutes les tâches et leurs relectures sont rendues et intégrées avant l'étape 5.
- Intégration : fusion ou cherry-pick des branches de worktree dans la branche du travail, puis suppression des worktrees et des branches temporaires, en laissant intacts les chemins de `taskWorktreeLinks` du worktree de la livraison.
- Explorations et tâches partent avec `model: "sonnet"` ; une relecture de tâche (en L) garde le modèle de la session, sans `model`.
- Brief de chaque agent : objectif, fichiers, fichiers de convention à lire, tests ciblés à lancer, commits conventionnels avec attribution, et interdiction de pousser ou de fusionner dans la branche du travail.
- Pas de relecture par tâche en M. En L, seulement pour une tâche risquée : concurrence, verrou, sécurité, migration, données personnelles.
