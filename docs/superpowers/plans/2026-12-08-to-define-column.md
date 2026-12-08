# Colonne « To be defined » Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** La boucle prépare seule (`/deliver:prepare --auto`) les tickets posés dans une colonne « To be defined », relance sur réponse humaine, et pose en backlog les tickets sans question.

**Architecture:** Deux rôles facultatifs et liés (`toDefine`, `backlog`). Le passage (`deliver-tick`) décide en shell, à partir du corps et des commentaires de l'issue et d'un repère de lancement, s'il faut préparer ; il lance alors une session en arrière-plan dans un worktree détaché jetable `deliver-prepare-<N>`, comptée sous le plafond.

**Tech Stack:** bash, jq, gh, git worktree, claude CLI ; tests shell avec les stubs de `tests/stubs`.

**Spec:** `docs/superpowers/specs/2026-12-08-to-define-column-design.md`

## Global Constraints

- Shell seulement, aucune dépendance ajoutée.
- Textes (compte rendu, commentaires, skills, docs) en français, ton des existants.
- Un dépôt sans `statuses.toDefine` ni `statuses.backlog` se comporte exactement comme avant (aucun appel GitHub de plus, aucun test existant modifié dans son attendu).
- La boucle ne pose jamais `ready`.
- Commentaires de la boucle et de la préparation marqués `<!-- deliver:… -->`. Marqueurs nouveaux : `<!-- deliver:prepare-stalled -->`, `<!-- deliver:prepare-failed -->`.
- Empreinte : `tail -n +2 <fichier> | tr -d '\r' | sed 's/[[:space:]]*$//' | grep -v '^$' | sha256sum | cut -c1-12`.
- Commentaires qui comptent : auteur `OWNER`, `MEMBER` ou `COLLABORATOR`, corps qui ne commence pas par `<!-- deliver:`.
- Vérification : `bash tests/run.sh` et `shellcheck` sur les scripts modifiés (même version que la CI).

## Review Focus

- Issue en `toDefine` déjà en cours de livraison (worktree `deliver-<N>` présent) : aucune préparation lancée, ligne de compte rendu qui le dit. Test dans la tâche 4.
- Lecture GitHub de l'issue en échec : rien lancé, rien déplacé, une ligne de compte rendu, le repère gardé. Test dans la tâche 4.
- Worktree `deliver-prepare-<N>` resté d'un plantage : supprimé puis recréé au lancement. Test dans la tâche 4.
- `--dry-run` / `--overview` : aucun worktree créé, aucun repère écrit, aucune colonne changée. Test dans la tâche 4.
- Corps avec retours chariot (édité depuis l'interface web) : même empreinte que le fichier écrit par le skill, pas de relance fantôme. Test dans la tâche 2.

---

### Task 1: Rôles `toDefine` et `backlog` dans la configuration et `deliver-status`

**Files:**
- Modify: `lib/deliver.sh:59-66` (validation), `lib/deliver.sh:203-207` (`load_config`)
- Modify: `bin/deliver-tick:276-280` (`enter_repo`)
- Modify: `bin/deliver-status` (rôles acceptés, `--check`)
- Modify: `README.md` (exemple et tableau des clés, ligne `deliver-status`)
- Test: `tests/config_test.sh`, `tests/status_test.sh`

**Interfaces:**
- Produces: variables `STATUS_TO_DEFINE` et `STATUS_BACKLOG` (chaîne vide quand non configurées), posées par `load_config` et `enter_repo`. `deliver-status <N> toDefine|backlog` (alias `to_define`, `to-define`).

- [ ] **Step 1: Tests de configuration**

Dans `tests/config_test.sh` :
- `test_to_define_and_backlog_are_accepted` : `config_set '.statuses.toDefine = "To be defined" | .statuses.backlog = "Backlog"'` ; `deliver-config check` sort 0.
- `test_to_define_without_backlog_is_refused` : seulement `toDefine` ; sortie d'erreur contient `statuses.toDefine et statuses.backlog : les deux ou aucun`. Même test symétrique pour `backlog` seul (`test_backlog_without_to_define_is_refused`).
- `test_to_define_must_be_distinct` : `toDefine = "Ready"` ; erreur contient `statuses : les colonnes doivent être distinctes`.
- `test_to_define_with_a_double_quote_is_refused` : erreur contient `statuses.toDefine : chaîne non vide sans guillemet droit`.
- Adapter l'attendu existant qui cite « les cinq colonnes doivent être distinctes » au nouveau message.

- [ ] **Step 2: Tests de `deliver-status`**

Dans `tests/status_test.sh` :
- `test_to_define_roles_are_mapped_to_columns` : avec les deux rôles configurés, `deliver-status 68 toDefine` puis `backlog` loguent `$(status_call "To be defined")` et `$(status_call Backlog)`.
- `test_to_define_role_is_refused_when_not_configured` : sans ces rôles, `deliver-status 68 toDefine` sort 1 avec `statut inconnu`.
- `test_check_names_missing_to_define_columns` : rôles configurés, options du champ sans « To be defined » ; `--check` sort 1 et nomme `« To be defined »`. Sans ces rôles, l'attendu de `test_check_accepts_a_complete_project` reste le même.

- [ ] **Step 3: Lancer, constater l'échec**

Run: `bash tests/config_test.sh; bash tests/status_test.sh`
Expected: FAIL sur les nouveaux tests.

- [ ] **Step 4: Implémenter**

`DELIVER_VALIDATION` : rôles obligatoires inchangés ; `toDefine` et `backlog` vérifiés par `check(...; name; ...)` seulement s'ils sont présents ; règle « les deux ou aucun » (message exact `statuses.toDefine et statuses.backlog : les deux ou aucun`) ; unicité sur toutes les colonnes présentes, message `statuses : les colonnes doivent être distinctes`. `load_config` et `enter_repo` : `STATUS_TO_DEFINE=$(config_get '.statuses.toDefine // ""')`, idem `STATUS_BACKLOG`. `deliver-status` : les deux rôles dans la table des alias et dans `statuses`/`checked` seulement s'ils sont non vides. README : clés `statuses.toDefine` et `statuses.backlog` (facultatives, liées, posées par l'humain / par la préparation), une phrase sur le flux.

- [ ] **Step 5: Lancer, constater le succès**

Run: `bash tests/config_test.sh; bash tests/status_test.sh`
Expected: tous `ok`.

- [ ] **Step 6: Commit** — `feat: add the optional toDefine and backlog column roles`

---

### Task 2: État de préparation d'une issue (`prepare_state`) et commande `deliver-prepared`

**Files:**
- Modify: `lib/deliver.sh` (après `review_activity`)
- Create: `bin/deliver-prepared`
- Test: `tests/prepared_test.sh` (nouveau, même structure que les autres)

**Interfaces:**
- Produces:
  - `prepared_sha <fichier>` : imprime l'empreinte (commande des Global Constraints).
  - `prepare_state <numéro> <repère>` : `<repère>` vide, une heure UTC ISO, ou `due`. Lit `gh issue view N --json body,comments` une fois. Imprime une ligne parmi `failed`, `new`, `waiting <n>`, `idle`. Code 1 si GitHub est illisible ou rend une forme inattendue.
  - `deliver-prepared sha <fichier>` : expose `prepared_sha` au skill.

Règles de `prepare_state` (marqueur = première ligne du corps qui commence par `<!-- deliver:prepared`, `sha` et `at` lus dedans ; `since` = `at`, sinon l'heure du dernier commentaire `<!-- deliver:questions -->`, sinon le début des temps) :
1. repère `due` : `new`.
2. repère heure et (pas de marqueur ou `at` < repère) : `failed`.
3. pas de marqueur, ou marqueur sans `sha`, ou `sha` ≠ empreinte du corps actuel, ou un commentaire qui compte après `since`, ou un commentaire `<!-- deliver:prepare-stalled -->` / `<!-- deliver:prepare-failed -->` après `since` : `new`.
4. sinon `waiting <n>` si la deuxième ligne du corps contient `<n> question` (`n` ≥ 1), sinon `idle`.

- [ ] **Step 1: Tests** (dans `tests/prepared_test.sh`, `gh issue view` stubbé par `stub_output gh.issue-view-68 '<json>'` ; une fonction de test `body_with_marker <at> [lignes…]` qui calcule le vrai `sha` avec la commande des Global Constraints) :
- `test_sha_ignores_carriage_returns_and_trailing_spaces` : deux fichiers qui ne diffèrent que par `\r\n`, espaces de fin et lignes vides ont la même `deliver-prepared sha`.
- `test_unprepared_issue_is_new` : corps sans marqueur, repère vide : `new`.
- `test_prepared_issue_without_activity_is_idle` : marqueur juste, deuxième ligne `**Préparation** : prête à livrer · taille M` : `idle`.
- `test_prepared_issue_with_questions_is_waiting` : deuxième ligne `**Préparation** : 2 question(s) en attente (voir le dernier commentaire) · taille S` : `waiting 2`.
- `test_edited_body_is_new` : marqueur avec un `sha` faux : `new`.
- `test_web_edited_body_with_carriage_returns_is_not_new` : corps renvoyé par GitHub avec `\r\n` mais même contenu : `idle`.
- `test_member_comment_after_marker_is_new` / `test_outsider_comment_is_ignored` (`NONE` : `idle`) / `test_marked_comment_is_ignored` (`<!-- deliver:questions -->` après `at` : pas `new`).
- `test_failed_preparation_comment_after_marker_is_new` : commentaire `<!-- deliver:prepare-failed -->` après `at` : `new`.
- `test_launch_without_result_is_failed` : repère `2026-11-30T12:00:00Z`, marqueur `at=2026-11-30T11:00:00Z` : `failed` ; sans marqueur : `failed`.
- `test_launch_with_result_is_not_failed` : repère 12:00, marqueur `at` 12:05 : `idle`.
- `test_due_mark_is_new` : repère `due`, marqueur juste : `new`.
- `test_unreadable_issue_fails` : `stub_exit gh.issue-view-68 1` : code 1.

- [ ] **Step 2: Lancer** — `bash tests/prepared_test.sh` : FAIL.

- [ ] **Step 3: Implémenter** `prepared_sha`, `prepare_state` (corps écrit dans un fichier temporaire pour l'empreinte, puis un seul `jq` pour les règles 2 à 4 avec `--arg sha`), et `bin/deliver-prepared` (`sha <fichier>`, usage sinon, code 1).

- [ ] **Step 4: Lancer** — `bash tests/prepared_test.sh` : tous `ok`.

- [ ] **Step 5: Commit** — `feat: read the preparation state of an issue in shell`

---

### Task 3: Reconnaître les préparations (balayage, sessions, worktrees, ménage, arrêt d'urgence)

**Files:**
- Modify: `lib/machine.sh:392` (`ACTIVE_ROLES`), `lib/machine.sh:495` (`worktree_numbers`)
- Modify: `lib/deliver.sh` (`session_name`, `issue_of_name`, `issue_of_session`, nouveaux helpers)
- Modify: `bin/deliver-clean`, `bin/deliver-stop`
- Test: `tests/tick_test.sh`, `tests/clean_test.sh`, `tests/stop_test.sh`, `tests/guard_test.sh`

**Interfaces:**
- Consumes: `STATUS_TO_DEFINE` (tâche 1).
- Produces:
  - `prepare_session_name <repo> <N>` → `deliver-prepare <repo sans owner>#<N>`.
  - `issue_of_name` et `issue_of_session` rendent `prepare-<N>` pour une session de préparation (nom ci-dessus, ou `cwd` sous `<root>/.claude/worktrees/deliver-prepare-<N>`) ; jamais `<N>`.
  - `prepare_worktree <root> <N>` → `<root>/.claude/worktrees/deliver-prepare-<N>`.
  - `prepare_mark <repo> <N>` → `$(deliver_state_dir)/prepare/$(inbox_key <repo> <N>)` (fichier repère).
  - `worktree_issue` rend vide pour `deliver-prepare-<N>` (inchangé : non numérique).

- [ ] **Step 1: Tests**
- `tick_test` `test_to_define_issue_is_swept` : rôles configurés, une issue en « To be defined » dans le board ; après `deliver-collect boards` (ou un passage), l'inbox a reçu l'issue (même vérification que les tests d'inbox existants). Sans les rôles : rien de nouveau.
- `tick_test` `test_running_preparation_takes_a_place` : plafond 1 (`AUTO_DELIVER_MAX=1`), une session `background busy` dans `deliver-prepare-70`, une issue 68 en `Ready` : `#68 en attente (plafond)`.
- `tick_test` `test_preparation_session_is_not_the_delivery` : session nommée `deliver-prepare widgets#68`, issue 68 en `Ready` : la livraison de 68 est lancée.
- `clean_test` `test_preparation_worktree_is_left_to_the_loop` : worktree détaché `deliver-prepare-68` sans session : pas supprimé, aucun appel `gh pr list`, rien dans la sortie.
- `stop_test` `test_preparation_session_is_stopped_and_marked_due` : session `background busy` dans `deliver-prepare-68`, issue en « To be defined » : `claude stop <id>`, aucune colonne posée, aucun commentaire, fichier repère contient `due`.
- `guard_test` `test_guard_applies_in_a_preparation_worktree` : `gh pr merge 5` lancé avec `cwd` dans `deliver-prepare-68` : bloqué.

- [ ] **Step 2: Lancer** les quatre fichiers : FAIL sur les nouveaux tests.

- [ ] **Step 3: Implémenter**
`ACTIVE_ROLES` inclut `.statuses.toDefine` en filtrant les `null`. `issue_of_session` : `cwd` sous `${prefix}prepare-` → `prepare-<N>` (avant le cas général) ; `issue_of_name` reconnaît `deliver-prepare <repo>#`. `deliver-clean` : saute les `deliver-prepare-*` avant tout appel (le passage s'en charge). `deliver-stop` : une session dont le numéro est `prepare-<N>` est arrêtée comme une livraison, sans colonne ni commentaire ni note `cut` ; une fois arrêtée, `printf 'due\n' > "$(prepare_mark "$repo" N)"` ; le worktree est laissé (le passage le recrée). Guard : déjà couvert par `deliver-*`, le test le prouve.

- [ ] **Step 4: Lancer** — tous `ok`, suite complète `bash tests/run.sh` sans régression.

- [ ] **Step 5: Commit** — `feat: tell preparation sessions and worktrees from deliveries`

---

### Task 4: Tri et lancement des préparations dans `deliver-tick`

**Files:**
- Modify: `bin/deliver-tick` (`triage_repo`, `run_queued`, boucle d'arrêt des sessions finies, nouvelle fonction `launch_prepare`)
- Test: `tests/tick_test.sh`

**Interfaces:**
- Consumes: `prepare_state`, `prepare_session_name`, `prepare_worktree`, `prepare_mark`, `issue_of_session` (`prepare-<N>`), `STATUS_TO_DEFINE`, `STATUS_BACKLOG`.
- Produces: kind de file `prepare <N>` ; `launch_prepare <N>`.

Comportement (spec, « Tri d'une issue en `toDefine` ») :
- Boucle des sessions finies : une session `prepare-<N>` finie (`state: done`) est arrêtée, puis son worktree supprimé (`git worktree remove --force`, puis `git worktree prune`).
- Nouvelle boucle sur `numbers_in "$STATUS_TO_DEFINE"` (seulement si non vide), après celle des issues en revue :
  - worktree `deliver-<N>` présent : `#N à définir, livraison déjà commencée : préparation non lancée`, rien d'autre.
  - session de préparation qui tourne : bloquée (`stalled`) → arrêt, worktree supprimé, repère effacé, `change_status N "$STATUS_NEEDS_HUMAN"`, commentaire `<!-- deliver:prepare-stalled -->` (« La préparation n'avance plus depuis <m> minutes : sa session est arrêtée. Regarde `claude logs`, puis remets le ticket en « <toDefine> » pour la relancer. »), compte rendu `#N préparation bloquée depuis <m> min : arrêtée, <needsHuman>` ; sinon `#N en préparation (session <id>)`.
  - sinon `prepare_state N "$(cat repère 2>/dev/null)"` : échec de lecture → `#N à définir : lecture de l'issue en échec`, repère gardé ; `failed` → needsHuman, commentaire `<!-- deliver:prepare-failed -->` (« La préparation s'est terminée sans mettre le ticket à jour. Regarde `claude logs`, puis remets le ticket en « <toDefine> » pour la relancer. »), repère effacé, compte rendu `#N préparation sans résultat : <needsHuman>` ; `new` → file `prepare N` ; `waiting n` → repère effacé, `#N à définir : <n> question(s) en attente` ; `idle` → repère effacé, `#N à définir : préparée, rien de nouveau (à passer en « <backlog> » ou à commenter)`.
- Repère effacé aussi pour toute issue vue hors de `toDefine` qui en a un, et son worktree de préparation supprimé s'il n'a pas de session.
- File : les `prepare` passent après `launch` et `touchup` du dépôt dans le tour (les ajouter en fin de `R_QUEUE`) ; plafond : `#N préparation en attente (plafond)`.
- `launch_prepare N` : `prepare_session` ; si le worktree existe, le supprimer ; `git fetch -q origin` (échec ignoré) ; base = `git symbolic-ref -q --short refs/remotes/origin/HEAD`, sinon `origin/main` s'il existe, sinon `HEAD` ; `git worktree add -q --detach <worktree> <base>` ; `claude --bg <session_options> -n <nom> --permission-mode auto --remote-control <nom> --disallowedTools Edit Write NotebookEdit "/deliver:prepare --auto #N"` dans le worktree ; repère = `date -u +%Y-%m-%dT%H:%M:%SZ` ; `remember_session` ; compte rendu `#N préparation lancée (session <id>)`. Échec de création du worktree ou du lancement : `#N : lancement de la préparation en échec`, worktree supprimé, pas de repère. Tout passe par `act` (rien en `--dry-run`).

- [ ] **Step 1: Tests** (rôles configurés via `config_set`, issues par `issues "68:To be defined"`, état stubbé par `gh.issue-view-68`) :
- `test_to_define_issue_is_prepared` : corps sans marqueur ; `claude --bg -n deliver-prepare widgets#68 --permission-mode auto --remote-control deliver-prepare widgets#68 --disallowedTools Edit Write NotebookEdit /deliver:prepare --auto #68 @$SANDBOX/main/.claude/worktrees/deliver-prepare-68` dans le log ; worktree détaché présent ; repère écrit ; sortie `#68 préparation lancée` ; aucune colonne posée.
- `test_stale_preparation_worktree_is_recreated` : worktree `deliver-prepare-68` préexistant avec un fichier témoin : témoin absent après le passage, lancement fait.
- `test_waiting_preparation_is_not_relaunched` : `waiting 2` : pas de `claude --bg`, sortie `#68 à définir : 2 question(s) en attente`.
- `test_answer_relaunches_the_preparation` : commentaire `MEMBER` après `at` : lancement.
- `test_running_preparation_is_reported` / `test_stalled_preparation_goes_to_needs_human` (`transcript_aged`, commentaire `<!-- deliver:prepare-stalled -->` posté, `status_call "Needs human"`).
- `test_finished_preparation_is_stopped_and_cleaned` : session `done` dans le worktree : `claude stop`, worktree supprimé.
- `test_preparation_without_result_goes_to_needs_human` : repère 12:00, corps sans marqueur, pas de session : `status_call "Needs human"`, commentaire `<!-- deliver:prepare-failed -->`, repère effacé, pas de lancement.
- `test_due_mark_relaunches_the_preparation` : repère `due`, marqueur juste : lancement.
- `test_preparation_waits_for_a_free_place` : `AUTO_DELIVER_MAX=1`, une livraison en cours : `#68 préparation en attente (plafond)`.
- `test_delivery_goes_before_a_preparation` : `AUTO_DELIVER_MAX=1`, 70 en Ready et 68 en To be defined : 70 lancée, 68 en attente.
- `test_to_define_issue_with_delivery_worktree_is_not_prepared` (Review Focus).
- `test_unreadable_to_define_issue_is_reported` (Review Focus) : `stub_exit gh.issue-view-68 1`, rien lancé, repère gardé.
- `test_dry_run_prepares_nothing` (Review Focus) : `--dry-run` : pas de worktree, pas de repère, pas de `claude --bg`.
- `test_mark_is_dropped_once_the_issue_left_to_define` : issue vue en `Ready` avec un repère : repère effacé (le backlog n'est pas balayé).
- `test_repository_without_to_define_reads_no_issue` : config sans rôles : aucun `gh issue view` de plus que l'existant.

- [ ] **Step 2: Lancer** — `bash tests/tick_test.sh` : FAIL sur les nouveaux.

- [ ] **Step 3: Implémenter** comme décrit ci-dessus.

- [ ] **Step 4: Lancer** — `bash tests/run.sh` : tous `ok` ; `shellcheck bin/* lib/*.sh tests/*.sh`.

- [ ] **Step 5: Commit** — `feat: prepare the issues of the toDefine column from the loop`

---

### Task 5: `/deliver:prepare --auto`, `/deliver:setup` et la documentation

**Files:**
- Modify: `skills/prepare/SKILL.md`, `skills/setup/SKILL.md`, `skills/auto/SKILL.md` (si elle énumère les colonnes), `docs/design.md`, `README.md`
- Modify: `docs/superpowers/specs/2026-12-08-to-define-column-design.md` (arrêt d'urgence : worktree laissé au passage, pas supprimé par `deliver-stop`)

**Interfaces:**
- Consumes: `deliver-prepared sha`, `deliver-status <N> backlog`, marqueurs et textes des tâches 2 à 4.

- [ ] **Step 1: `skills/prepare/SKILL.md`**
`argument-hint: "[--auto] <#issue | URL>"`. Description : plus « ne touche pas au board » mais « ne pose jamais la colonne ready ». Règles : « Lecture seule du dépôt » sans « pas de worktree » ; le board : passage en `backlog` seulement quand l'issue est en `toDefine` et qu'il ne reste aucune question. Étape 1 : `--auto` exige la colonne `toDefine` (`deliver-status --get N` égal à `deliver-config get '.statuses.toDefine // ""'`), sinon s'arrêter sans rien écrire ; en `--auto`, filtrer les commentaires dans le `--jq` (`select(.authorAssociation as $a | ["OWNER","MEMBER","COLLABORATOR"] | index($a))`). Étape 5 : empreinte par `deliver-prepared sha <fichier>`, contrôle refait avant d'écrire inclut `toDefine` en `--auto`. Étape 6 : en `--auto` (et sans `--auto` pour une issue en `toDefine`), dernière ligne du commentaire « Réponds en commentaire : la préparation se relance seule. » ; sans question ouverte et issue en `toDefine` : `deliver-status N backlog`. Étape 7 : en `--auto`, pas de ligne de fin ; sans `--auto` et issue passée en backlog : `#N prête : passée en <backlog>, à relire puis passer en <ready>`.

- [ ] **Step 2: `skills/setup/SKILL.md`** — étape 3 : deux rôles facultatifs, liés, avec une phrase sur le flux ; ordre des clés `statuses` : `ready`, `inProgress`, `needsHuman`, `inReview`, `done`, `toDefine`, `backlog`.

- [ ] **Step 3: `docs/design.md`** — tableau des colonnes (deux lignes), « Tri à chaque passage » (règles de `toDefine`), « Orchestration » (session et worktree de préparation), « Arrêt d'urgence » (préparation arrêtée, repère `due`), « Ménage » (worktrees `deliver-prepare-*` gérés par le passage), section `/deliver:prepare` (supprimer la phrase « Écartée : une colonne « à préparer »… », décrire `--auto`), « Modèle de menace » (worktree jetable sous `guard.sh`, outils d'écriture refusés, commentaires de tiers filtrés, relances par modification du corps acceptées).

- [ ] **Step 4: Vérifier** — `bash tests/run.sh` tous `ok` ; relire les liens croisés entre skills et `docs/design.md`.

- [ ] **Step 5: Commit** — `docs: describe the toDefine column and prepare --auto`
