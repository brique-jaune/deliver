# Plan : support de JIRA et filtre par assignee

Spec : `docs/superpowers/specs/2026-11-30-jira-support-design.md`.

Chaque tâche écrit ses tests d'abord (`bash tests/<fichier>_test.sh`), puis le code, puis `shellcheck` sur les fichiers touchés, et se commite à part.

## Tâche 1 : configuration et couche tickets (worktree de la livraison)

- `tests/stubs/curl` (lien vers `stub`) et clé `curl.<méthode>.<chemin>` dans `tests/stubs/stub`, corps de `--data-binary @-` journalisé.
- `lib/deliver.sh` : défaut `tracker`, validation (`tracker`, `board.site`, `board.project`, `board.owner` selon le système, `assignee`), `tracker`, `issue_id_valid`, `issue_ref`, `jira_api`, `project_issues` (assignee), `done_issue_numbers`, `set_status`, `issue_view`, `issue_comment`, `worktree_issue`.
- `bin/deliver-status` (identifiants JIRA, `--check` JIRA), `bin/deliver-issue` (nouveau), `bin/deliver-progress` (JIRA).
- Tests : `config_test.sh`, `status_test.sh`, `progress_test.sh`, nouveau `issue_test.sh`.

## Tâche 2 : boucle et ménage (après la tâche 1)

- `bin/deliver-tick` : identifiants en chaîne (`status_of`, tri `sort -V`), `issue_ref` pour la session et la commande, `issue_of_session` sur les deux formes de nom, commentaire bloqué par `issue_comment`, assignee.
- `bin/deliver-clean` : identifiants JIRA.
- Tests : `tick_test.sh`, `clean_test.sh`.

## Tâche 3 : aides du setup (après la tâche 1, en parallèle de la tâche 2)

- `bin/deliver-board` : `jira-boards`, `jira-columns`, `jira-users`.
- Tests : `board_test.sh`.

## Tâche 4 : skills et documentation (en parallèle des tâches 1 à 3)

- `skills/setup/SKILL.md`, `skills/manual/SKILL.md`, `skills/auto/SKILL.md` selon la spec.
- `README.md`, `docs/design.md` : clés, identifiants JIRA, exécutables, permissions.

## Fin

`deliver-run verify`, relecture, PR.
