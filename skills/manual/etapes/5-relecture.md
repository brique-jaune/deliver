# 5. Relecture

Fichier de `/deliver:manual` (étape 5), lu à l'entrée de l'étape. Les règles permanentes et le mode `--auto` de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md` s'appliquent.

La session a écrit le code : elle ne le relit pas elle-même, son contexte (plan, arbitrages, justifications) l'ancrerait sur ses propres choix. La relecture part dans un sous-agent à contexte neuf, à toutes les tailles.

- Une seule relecture de toute la branche contre `origin/main`, par un sous-agent lancé pour l'occasion, sans `model` : il garde celui de la session.
- La session attend le retour du reviewer avant toute autre action : sous-agent lancé au premier plan, ou attente de sa notification de fin s'il tourne en arrière-plan. Rien de l'étape 6 ni des suivantes (documentation, test E2E, vérification, PR, rapport) ne commence pendant la relecture, et l'étape 5 ne se marque faite qu'une fois chaque point corrigé ou écarté.
- Son brief ne donne que la matière brute : le numéro de l'issue (ou la demande d'origine, telle quelle), la commande `git diff origin/main...HEAD` à lancer dans le worktree, les chemins de la spec ou du plan s'il y en a, les fichiers de `conventions` du sujet. Jamais de résumé de ce qui a été fait, de justification d'un choix ni d'avis sur ce qui serait solide ou fragile : le reviewer se fait son idée seul, depuis le code.
- Mission du reviewer : lancer le skill `code-review` au niveau `high` sur la branche contre `origin/main`, puis compléter avec ce que ce skill ne voit pas seul, les écarts à l'issue, à la spec et aux conventions. Si le skill ne peut pas tourner (indisponible, échec), il fait la même relecture lui-même : bugs, écarts, cas oubliés, tests manquants, et le signale dans son retour. Lecture seule : il ne modifie rien, ne commite pas, ne pousse pas, et le skill ne corrige rien (ni `--fix` ni `--comment`). Il rend une liste de points, chacun avec sa criticité (majeur, mineur), `fichier:ligne`, le défaut et un scénario concret qui le déclenche.
- La session principale corrige tous les points, mineurs compris, sans demander. Un point écarté l'est avec sa raison, reportée dans la PR.
- Après les corrections, seulement les tests touchés.
