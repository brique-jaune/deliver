#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

TICK="$BIN_DIR/deliver-tick"

issues() {
    local nodes=() spec number status
    for spec in "$@"; do
        number=${spec%%:*}
        status=Ready
        [ "$spec" != "$number" ] && status=${spec#*:}
        nodes+=("$(item_node "$number" "$status")")
    done
    stub_repo
    stub_output gh.api-graphql "$(items_page "${nodes[@]}")"
}

session() {
    printf '{"pid":1,"id":"%s","cwd":"%s","kind":"%s","sessionId":"%s-full","status":"%s","state":"%s"}' "$1" "$2" "$3" "$1" "$4" "$5"
}

sessions() {
    local json
    json=$(IFS=,; echo "$*")
    stub_output claude.agents "[$json]"
}

no_open_pr() {
    stub_output gh.pr-list '[]'
}

# open_pr <mergeable> [comments] [reviews]: the open PR of the branch, created at 10:00.
open_pr() {
    stub_output gh.pr-list "[{\"number\":5,\"mergeable\":\"$1\",\"createdAt\":\"2026-11-30T10:00:00Z\",\"comments\":[${2:-}],\"reviews\":[${3:-}]}]"
}

# issue_comments [comments]: the comments of issue #68, read once before any status change.
issue_comments() {
    stub_output gh.issue-view-68.1 "{\"comments\":[${1:-}]}"
}

# comment <association> <time> <body>
comment() {
    printf '{"author":{"login":"someone"},"authorAssociation":"%s","createdAt":"2026-11-30T%s:00Z","body":"%s"}' "$1" "$2" "$3"
}

# review <association> <time> <state> [body]
review() {
    printf '{"author":{"login":"someone"},"authorAssociation":"%s","submittedAt":"2026-11-30T%s:00Z","state":"%s","body":"%s"}' "$1" "$2" "$3" "${4:-}"
}

# memory_session <id> <kind> <status> <state>: the tidy session, in the main repository.
memory_session() {
    session "$1" "$SANDBOX/main" "$2" "$3" "$4" | jq -c '.name = "deliver memory"'
}

# memory_note: one note in the memory, never tidied, so the tidy is due.
memory_note() {
    printf 'Leçon\n' > "$SANDBOX/note.md"
    "$BIN_DIR/deliver-memory" write lesson "$SANDBOX/note.md" > /dev/null
}

# machine_max <N>: the global ceiling, in the machine settings.
machine_max() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '{"loop": {"maxParallel": %s}}\n' "$1" > "$XDG_CONFIG_HOME/deliver/config.json"
}

transcript_aged() {
    mkdir -p "$AUTO_DELIVER_PROJECTS_DIR/some-project"
    touch -d "$2 minutes ago" "$AUTO_DELIVER_PROJECTS_DIR/some-project/$1-full.jsonl"
}

test_new_issue_is_launched() {
    local output
    issues 68
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude --bg -w deliver-68 -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$SANDBOX/main" "lancement"
    assert_contains "$(stub_log)" "gh project item-add 7 --owner acme --url https://github.com/acme/widgets/issues/68" "ajout au projet"
    assert_contains "$(stub_log)" "$(status_call "In progress")" "statut"
    assert_contains "$output" "#68 lancée" "compte rendu"
}

test_custom_columns_come_from_config() {
    local worktree output
    custom_columns
    config_set '.board.owner = "globex" | .board.number = 12'
    worktree=$(add_worktree deliver-69)
    issues "68:À faire" "69:En cours" "70:Ready" "71:Bloqué"
    sessions "$(session a1 "$worktree" background idle waiting)"
    transcript_aged a1 50
    output=$("$TICK")
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:acme/widgets" Étape globex 12)" "projet et champ configurés"
    assert_contains "$(stub_log)" "gh project item-edit 12 --owner globex --url https://github.com/acme/widgets/issues/68 --field Étape --value En cours" "colonne en cours"
    assert_contains "$(stub_log)" "--field Étape --value Bloqué" "colonne bloquée"
    assert_contains "$(stub_log)" "remets le ticket en « À faire »" "consigne de reprise"
    assert_contains "$output" "#68 lancée" "colonne prête"
    assert_contains "$output" "#69 bloquée depuis 45 min : arrêtée, Bloqué" "session bloquée"
    assert_not_contains "$output" "#70" "Ready n'est plus une colonne"
    assert_not_contains "$output" "#71" "pause sans livraison"
}

test_loop_settings_come_from_config() {
    local output
    config_set '.loop = {stallMinutes: 30}'
    machine_max 1
    issues 68 69
    output=$("$TICK")
    assert_contains "$output" "#68 lancée" "68"
    assert_contains "$output" "#69 en attente (plafond)" "69"
}

test_integer_settings_written_otherwise_still_hold() {
    local worktree output
    printf '%s\n' "$(jq -c 'del(.loop)' "$CONFIG" | sed 's/^{/{"loop":{"maxParallel":2.0,"stallMinutes":45e0},/')" > "$CONFIG"
    worktree=$(add_worktree deliver-70)
    issues 68 71 72 "70:In progress"
    sessions "$(session a1 "$worktree" background idle waiting)"
    transcript_aged a1 50
    output=$("$TICK" 2>&1)
    assert_not_contains "$output" "integer expected" "aucune erreur du shell"
    assert_contains "$output" "#70 bloquée depuis 45 min" "délai de blocage lu"
    assert_contains "$output" "#68 lancée" "68"
    assert_contains "$output" "#71 lancée" "place libérée par l'arrêt"
    assert_contains "$output" "#72 en attente (plafond)" "plafond de deux lu"
}

test_local_file_sets_the_ceiling() {
    local output
    machine_max 3
    printf '%s\n' '{"loop": {"maxParallel": 2}}' > "$SANDBOX/main/.claude/deliver.local.json"
    issues 68 69 70
    output=$("$TICK")
    assert_contains "$output" "#68 lancée" "68"
    assert_contains "$output" "#69 lancée" "69"
    assert_contains "$output" "#70 en attente (plafond)" "70"
}

test_invalid_config_skips_the_repository() {
    local output code=0
    config_set 'del(.statuses.done)'
    issues 68
    mkdir -p "$SANDBOX/tmp"
    output=$(TMPDIR="$SANDBOX/tmp" "$TICK" 2> /dev/null) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_eq "" "$(find "$SANDBOX/tmp" -mindepth 1)" "aucun fichier temporaire laissé"
    assert_contains "$output" "acme/widgets ignoré : configuration invalide (statuses.done" "erreur"
    assert_contains "$output" "à corriger par /deliver:setup dans $SANDBOX/main" "renvoi"
    assert_not_contains "$output" "aucun dépôt suivi" "dépôt inscrit"
    assert_not_contains "$(stub_log)" "gh api" "board non lu"
    assert_not_contains "$(stub_log)" "claude" "aucun appel à claude"
}

test_launch_reports_the_session_id() {
    local output
    issues 68
    sessions
    stub_output claude "backgrounded · 9f3e1c2a · deliver #68"
    output=$("$TICK")
    assert_contains "$output" "#68 lancée (session 9f3e1c2a)" "identifiant"
}

test_relaunch_in_worktree_reports_the_session_id() {
    local output
    add_worktree deliver-68 > /dev/null
    issues 68
    sessions
    stub_output claude "backgrounded · 9f3e1c2a · deliver #68"
    output=$("$TICK")
    assert_contains "$output" "#68 reprise (session 9f3e1c2a)" "identifiant"
}

test_resume_into_a_copy_reports_the_new_id() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    sessions "$(session a1 "$worktree" background idle "done")"
    stub_output claude "note: session a1 is already running in the background, so this started a copy as c3.
backgrounded · c3 · deliver #68"
    output=$("$TICK")
    assert_contains "$output" "#68 reprise (session c3)" "identifiant de la copie"
}

test_launch_without_printed_id_reports_no_id() {
    local output
    issues 68
    output=$("$TICK")
    assert_contains "$output" "#68 lancée" "compte rendu"
    assert_not_contains "$output" "(session" "aucun identifiant"
}

test_running_session_reports_its_id() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    transcript_aged a1 2
    output=$("$TICK")
    assert_contains "$output" "#68 en cours (session a1)" "identifiant"
}

test_paused_session_reports_its_id() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:Needs human"
    sessions "$(session a1 "$worktree" background idle blocked)"
    output=$("$TICK")
    assert_contains "$output" "#68 en pause (Needs human, session a1)" "identifiant"
}

test_existing_worktree_is_resumed() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude --bg -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$worktree" "reprise"
    assert_not_contains "$(stub_log)" "-w deliver-68" "pas de nouveau worktree"
    assert_not_contains "$(stub_log)" "lock-flag-inherited claude --bg" "drapeau du verrou non hérité"
    assert_contains "$(stub_log)" "$(status_call "In progress")" "statut"
    assert_contains "$output" "#68 reprise" "compte rendu"
}

test_needs_human_is_skipped() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:Needs human"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "gh project item-edit" "statut inchangé"
    assert_contains "$output" "#68 en pause (Needs human)" "compte rendu"
}

test_foreign_need_human_is_silent() {
    local output
    issues "68:Needs human"
    output=$("$TICK")
    assert_eq "" "$output" "compte rendu"
}

test_in_progress_without_delivery_is_ignored() {
    local output
    issues "68:In progress"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "gh project item-edit" "statut inchangé"
    assert_eq "" "$output" "compte rendu"
}

test_in_progress_with_dead_session_is_resumed() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude --bg -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$worktree" "reprise"
    assert_not_contains "$(stub_log)" "gh project item-edit" "statut inchangé"
    assert_contains "$output" "#68 reprise" "compte rendu"
}

test_other_statuses_are_ignored() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review" "69:Backlog"
    no_open_pr
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_eq "acme/widgets#68 en revue" "$output" "compte rendu"
}

test_in_review_worktree_reports_its_review_url() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    config_set '.commands.reviewUrl = "printf \"https://review.test/%s\\nignored\\n\" \"$(basename \"$1\")\"; echo \"review @$PWD\" >> \"$STUB_LOG\""'
    issues "68:In review"
    no_open_pr
    output=$("$TICK")
    assert_eq "acme/widgets#68 en revue, à tester sur https://review.test/deliver-68" "$output" "compte rendu"
    assert_contains "$(stub_log)" "review @$worktree" "lancée dans le worktree"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    [ -d "$worktree" ] || fail "worktree supprimé"
}

test_failing_review_url_reports_no_url() {
    local output
    add_worktree deliver-68 > /dev/null
    config_set '.commands.reviewUrl = "echo https://partial.test; exit 1"'
    issues "68:In review"
    no_open_pr
    output=$("$TICK")
    assert_eq "acme/widgets#68 en revue" "$output" "compte rendu"
}

test_in_review_without_worktree_is_silent() {
    local output
    issues "68:In review"
    output=$("$TICK")
    assert_eq "" "$output" "compte rendu"
}

test_items_of_other_repositories_are_ignored() {
    local output
    stub_repo
    stub_output gh.api-graphql "$(items_page "$(item_node 68 Ready acme/other)" '{"content":{"__typename":"PullRequest","number":69},"fieldValueByName":{"name":"Ready"}}' '{"content":{"__typename":"DraftIssue"},"fieldValueByName":{"name":"Ready"}}' '{"content":null,"fieldValueByName":null}')"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_eq "" "$output" "compte rendu"
}

test_open_issues_of_the_repository_are_queried() {
    issues 68
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "gh api graphql --paginate -f query=query(" "requête GraphQL paginée"
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:acme/widgets")" "variables"
}

test_every_page_of_items_is_read() {
    local output
    machine_max 5
    stub_repo
    stub_output gh.api-graphql "$(items_page "$(item_node 68 Ready)")$(items_page "$(item_node 69 Ready)")"
    output=$("$TICK")
    assert_contains "$output" "#68 lancée" "première page"
    assert_contains "$output" "#69 lancée" "deuxième page"
}

test_unexpected_page_aborts_tick() {
    local output
    stub_repo
    stub_output gh.api-graphql "$(items_page "$(item_node 68 Ready)"){\"data\":{\"repositoryOwner\":{\"projectV2\":null}}}"
    output=$("$TICK" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_status_is_read_from_the_configured_field_only() {
    local output
    custom_columns
    stub_repo
    stub_output gh.api-graphql '{"data":{"repositoryOwner":{"projectV2":{"items":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"content":{"__typename":"Issue","number":68,"repository":{"nameWithOwner":"acme/widgets"}},"status":"À faire","fieldValueByName":null}]}}}}}'
    output=$("$TICK")
    assert_eq "" "$output" "aucune colonne lue hors du champ"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_review_url_uses_the_main_repository_config() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    config_set '.commands.reviewUrl = "echo https://main.test"'
    mkdir -p "$worktree/.claude"
    jq '.commands.reviewUrl = "echo https://branch.test"' "$CONFIG" > "$worktree/.claude/deliver.json"
    issues "68:In review"
    no_open_pr
    output=$("$TICK")
    assert_eq "acme/widgets#68 en revue, à tester sur https://main.test" "$output" "configuration du dépôt principal"
}

test_status_failure_is_reported() {
    local output
    issues 68
    stub_exit gh.project-item-edit 1
    output=$("$TICK")
    assert_contains "$output" "#68 lancée" "lancement"
    assert_contains "$output" "#68 : passage en « In progress » en échec" "signalé"
}

test_running_session_is_left_alone() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    transcript_aged a1 2
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_ceiling_limits_launches() {
    local output
    issues 68 69 70
    output=$(AUTO_DELIVER_MAX=2 "$TICK")
    assert_contains "$output" "#68 lancée" "68"
    assert_contains "$output" "#69 lancée" "69"
    assert_contains "$output" "#70 en attente (plafond)" "70"
    assert_not_contains "$(stub_log)" "deliver widgets#70" "70 non lancée"
}

test_manual_session_counts_toward_ceiling() {
    local worktree output
    worktree=$(add_worktree deliver-12)
    mkdir -p "$worktree/sub"
    issues 68 69
    sessions "$(session "" "$worktree/sub" interactive idle "")"
    output=$("$TICK")
    assert_contains "$output" "#68 lancée" "68"
    assert_contains "$output" "#69 en attente (plafond)" "69"
}

test_stalled_background_session_is_stopped() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background idle waiting)"
    transcript_aged a1 50
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_contains "$(stub_log)" "$(status_call "Needs human")" "statut"
    assert_contains "$(stub_log)" "gh issue comment 68 --body <!-- deliver:stalled -->" "commentaire"
    assert_contains "$(stub_log)" "remets le ticket en « Ready »" "consigne de reprise"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de relance"
    assert_contains "$output" "#68 bloquée depuis 45 min : arrêtée, Needs human" "compte rendu"
}

test_stall_delay_comes_from_config() {
    local worktree output
    config_set '.loop.stallMinutes = 120'
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background idle waiting)"
    transcript_aged a1 50
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_stall_reads_transcripts_of_claude_config_dir() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background idle waiting)"
    export CLAUDE_CONFIG_DIR="$SANDBOX/claude-config"
    export AUTO_DELIVER_PROJECTS_DIR="$CLAUDE_CONFIG_DIR/projects"
    transcript_aged a1 50
    unset AUTO_DELIVER_PROJECTS_DIR
    output=$("$TICK")
    unset CLAUDE_CONFIG_DIR
    assert_contains "$output" "#68 bloquée depuis 45 min" "transcription lue dans CLAUDE_CONFIG_DIR"
}

test_stalled_interactive_session_is_left_alone() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session "" "$worktree" interactive idle "")"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_not_contains "$(stub_log)" "gh project item-edit" "statut inchangé"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_finished_background_session_is_stopped() {
    local worktree
    worktree=$(add_worktree deliver-68)
    issues "68:In review"
    sessions "$(session a1 "$worktree" background idle "done")"
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
}

test_done_session_back_to_ready_is_resumed() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    stub_output claude "backgrounded · b2 · deliver #68"
    sessions "$(session a1 "$worktree" background idle "done")"
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_contains "$(stub_log)" "claude --bg --resume a1-full -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$worktree" "reprise de la conversation"
    assert_contains "$(stub_log)" "$(status_call "In progress")" "statut"
    assert_contains "$output" "#68 reprise (session b2)" "compte rendu"
}

test_paused_session_back_to_ready_is_resumed() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    stub_output claude "backgrounded · b2 · deliver #68"
    sessions "$(session a1 "$worktree" background idle blocked)"
    transcript_aged a1 5
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_contains "$(stub_log)" "claude --bg --resume a1-full -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$worktree" "reprise de la conversation"
    assert_not_contains "$(stub_log)" "-w deliver-68" "pas de nouveau worktree"
    assert_not_contains "$(stub_log)" "lock-flag-inherited claude --bg" "drapeau du verrou non hérité"
    assert_contains "$(stub_log)" "$(status_call "In progress")" "statut"
    assert_contains "$output" "#68 reprise (session b2)" "compte rendu"
}

test_busy_session_back_to_ready_is_left_alone() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    sessions "$(session a1 "$worktree" background busy working)"
    transcript_aged a1 1
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune reprise"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_interactive_session_back_to_ready_is_left_alone() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    sessions "$(session a1 "$worktree" interactive idle blocked)"
    transcript_aged a1 1
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune reprise"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_paused_session_without_id_is_relaunched() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    stub_output claude.agents "[{\"pid\":1,\"id\":\"a1\",\"cwd\":\"$worktree\",\"kind\":\"background\",\"status\":\"idle\",\"state\":\"blocked\"}]"
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_contains "$(stub_log)" "claude --bg -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$worktree" "nouvelle session"
    assert_not_contains "$(stub_log)" "--resume" "aucune reprise de conversation"
    assert_contains "$output" "#68 reprise" "compte rendu"
}

test_resume_failure_is_reported() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    sessions "$(session a1 "$worktree" background idle blocked)"
    transcript_aged a1 5
    stub_output claude.stop ""
    stub_exit claude 1
    output=$("$TICK")
    assert_contains "$output" "#68 : reprise de la session a1-full en échec" "signalé"
    assert_not_contains "$(stub_log)" "gh project item-edit" "statut inchangé"
}

test_finished_session_frees_its_slot() {
    local finished output
    finished=$(add_worktree deliver-12)
    issues 68
    sessions "$(session a1 "$finished" background idle "done")"
    output=$(AUTO_DELIVER_MAX=1 "$TICK")
    assert_contains "$output" "#68 lancée" "place libérée"
}

test_overlapping_tick_exits() {
    local output
    issues 68
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$("$TICK")
    assert_eq "0" "$?" "code de sortie"
    exec 8>&-
    assert_contains "$output" "acme/widgets : passage déjà en cours dans ce dépôt" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucun statut"
    [ -f "$XDG_STATE_HOME/deliver/inbox/acme__widgets__68" ] || fail "issue gardée dans l'inbox"
}

test_overlapping_worker_exits() {
    local output
    issues 68
    mkdir -p "$XDG_STATE_HOME/deliver"
    exec 8> "$XDG_STATE_HOME/deliver/worker.lock"
    flock -n 8
    output=$("$TICK")
    assert_eq "0" "$?" "code de sortie"
    exec 8>&-
    assert_eq "passage déjà en cours" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "gh api" "aucune lecture du board"
    assert_not_contains "$(stub_log)" "claude" "aucun appel à claude"
}

test_gh_failure_changes_nothing() {
    local output
    issues 68
    stub_exit gh.api-graphql 1
    output=$("$TICK" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "gh" "message"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucun statut"
}

test_unexpected_project_shape_aborts_tick() {
    local output
    issues 68
    stub_output gh.api-graphql '{"data":{"repositoryOwner":null}}'
    output=$("$TICK" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "projet 7 de acme" "message"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_agents_failure_changes_nothing() {
    local output
    issues 68
    stub_exit claude.agents 1
    output=$("$TICK" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "claude agents" "message"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_dry_run_changes_nothing() {
    local worktree output
    worktree=$(add_worktree deliver-70)
    issues 68 "70:In progress"
    sessions "$(session a1 "$worktree" background idle waiting)"
    transcript_aged a1 50
    output=$("$TICK" --dry-run)
    assert_contains "$output" "[essai] acme/widgets#68 lancée" "compte rendu"
    assert_contains "$output" "[essai] acme/widgets#70 bloquée" "compte rendu bloquée"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucun statut"
    assert_not_contains "$(stub_log)" "gh project item-add" "aucun ajout au projet"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    assert_not_contains "$(stub_log)" "teardown" "aucun ménage"
}

test_clean_runs_after_triage() {
    local worktree output
    worktree=$(add_worktree deliver-90)
    issues "90:Done"
    output=$("$TICK")
    assert_contains "$output" "supprimé deliver-90 (issue en « Done »)" "ménage"
    assert_contains "$(stub_log)" "teardown $worktree @$worktree" "teardown"
}

test_done_session_still_in_progress_is_flagged_after_stall() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background idle "done")"
    transcript_aged a1 50
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_contains "$(stub_log)" "$(status_call "Needs human")" "statut"
    assert_contains "$(stub_log)" "<!-- deliver:stalled -->" "commentaire"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de relance"
    assert_contains "$output" "#68 bloquée" "compte rendu"
}

test_recent_done_session_still_in_progress_is_left_alone() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background idle "done")"
    transcript_aged a1 5
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de relance"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_done_session_paused_is_stopped() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:Needs human"
    sessions "$(session a1 "$worktree" background idle "done")"
    transcript_aged a1 1
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_contains "$output" "#68 en pause (Needs human)" "compte rendu"
}

test_busy_session_is_never_stalled() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    transcript_aged a1 50
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_subagent_activity_counts_as_progress() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background idle waiting)"
    transcript_aged a1 50
    mkdir -p "$AUTO_DELIVER_PROJECTS_DIR/some-project/a1-full/subagents"
    touch -d "1 minute ago" "$AUTO_DELIVER_PROJECTS_DIR/some-project/a1-full/subagents/agent.jsonl"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_stop_failure_does_not_abort_the_tick() {
    local finished output
    finished=$(add_worktree deliver-12)
    issues 68
    sessions "$(session a1 "$finished" background idle "done")"
    stub_exit claude.stop 1
    output=$("$TICK")
    assert_contains "$output" "arrêt de la session a1 en échec" "signalé"
    assert_contains "$output" "#68 lancée" "suite du passage"
}

test_lock_is_not_inherited_by_children() {
    issues 68
    "$TICK" > /dev/null
    assert_not_contains "$(stub_log)" "fd9-inherited" "verrou non hérité"
}

test_lock_flag_is_not_inherited_by_sessions() {
    issues 68
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "claude --bg -w deliver-68" "lancement"
    assert_not_contains "$(stub_log)" "lock-flag-inherited claude --bg" "drapeau du verrou non hérité"
}

test_session_matched_by_name() {
    local output
    issues 68
    sessions "{\"pid\":1,\"id\":\"a1\",\"cwd\":\"$SANDBOX/main\",\"kind\":\"background\",\"name\":\"deliver #68\",\"sessionId\":\"a1-full\",\"status\":\"busy\",\"state\":\"working\"}"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

# named_session <id> <cwd> <name> <kind> <status> <state>
named_session() {
    printf '{"pid":1,"id":"%s","cwd":"%s","kind":"%s","name":"%s","sessionId":"%s-full","status":"%s","state":"%s"}' "$1" "$2" "$4" "$3" "$1" "$5" "$6"
}

pause_loop() {
    echo "2026-12-05T09:00:00Z" > "$SANDBOX/main/.git/deliver.paused"
}

test_paused_loop_does_nothing() {
    local worktree output code=0
    pause_loop
    worktree=$(add_worktree deliver-69)
    issues 68 "69:In progress" "70:Needs human"
    sessions "$(session a1 "$worktree" background idle "done")"
    transcript_aged a1 50
    output=$("$TICK") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_eq "acme/widgets : boucle en pause depuis 2026-12-05T09:00:00Z ($SANDBOX/main/.git/deliver.paused) : rien n'est lancé, repris ni arrêté. Pour reprendre : deliver-stop --resume dans $SANDBOX/main, ou rm $SANDBOX/main/.git/deliver.paused." "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "gh api" "board non lu"
    assert_not_contains "$(stub_log)" "claude" "aucun appel à claude"
    assert_eq "1" "$(git -C "$SANDBOX/main" worktree list | grep -c deliver-69)" "aucun ménage"
}

test_paused_loop_names_the_issues_still_to_hand_back() {
    local output
    printf '2026-12-05T09:00:00Z\ncut 68 1\nlone 70\n' > "$SANDBOX/main/.git/deliver.paused"
    stub_repo
    output=$("$TICK" 2>&1) || true
    assert_contains "$output" "boucle en pause depuis 2026-12-05T09:00:00Z" "heure"
    assert_contains "$output" "(#68 #70) : relance deliver-stop" "issues nommées"
    assert_not_contains "$output" ", ou rm" "pas de rm proposé"
}

test_paused_loop_is_seen_from_a_worktree() {
    local worktree output
    pause_loop
    worktree=$(add_worktree deliver-69)
    issues 68
    output=$(cd "$worktree" && unset AUTO_DELIVER_ROOT && "$TICK")
    assert_contains "$output" "boucle en pause" "pause vue"
    assert_not_contains "$(stub_log)" "claude" "aucun appel à claude"
}

test_paused_loop_says_so_despite_an_invalid_config() {
    local output code=0
    pause_loop
    config_set 'del(.statuses.done)'
    stub_repo
    output=$("$TICK" 2>&1) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$output" "boucle en pause" "pause signalée"
    assert_not_contains "$output" "statuses.done" "configuration non lue"
}

test_paused_dry_run_says_so() {
    local output
    pause_loop
    issues 68
    output=$("$TICK" --dry-run)
    assert_contains "$output" "[essai] acme/widgets : boucle en pause" "compte rendu"
    assert_not_contains "$(stub_log)" "gh api" "board non lu"
    assert_not_contains "$(stub_log)" "claude" "aucun appel à claude"
}

test_session_matched_by_name_in_a_subdirectory_of_the_repo() {
    local output
    mkdir -p "$SANDBOX/main/src"
    issues 68
    sessions "$(named_session a1 "$SANDBOX/main/src" "deliver #68" interactive idle "")"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_same_name_in_another_repo_does_not_block_the_issue() {
    local output
    issues 68
    sessions "$(named_session a1 "$SANDBOX/other" "deliver #68" background busy working)" \
        "$(named_session a2 "$SANDBOX/main-other" "deliver #68" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "#68 lancée" "lancée"
    assert_not_contains "$output" "#68 en cours" "pas vue en cours"
}

test_paused_session_of_another_repo_is_not_stopped() {
    local output
    issues 68
    sessions "$(named_session a1 "$SANDBOX/other/.claude/worktrees/deliver-5" "deliver #5" background idle "done")" \
        "$(named_session a2 "$SANDBOX/other" "deliver #6" background idle "done")"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_contains "$output" "#68 lancée" "lancée"
}

test_sessions_of_another_repo_do_not_count_toward_ceiling() {
    local output
    issues 68
    sessions "$(named_session a1 "$SANDBOX/other/.claude/worktrees/deliver-1" "deliver #1" background busy working)" \
        "$(named_session a2 "$SANDBOX/other" "deliver #2" background busy working)"
    output=$(AUTO_DELIVER_MAX=1 "$TICK")
    assert_contains "$output" "#68 lancée" "place libre"
}

test_paused_session_is_resumed_despite_same_number_in_another_repo() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues 68
    stub_output claude "backgrounded · b2 · deliver #68"
    sessions "$(named_session a2 "$SANDBOX/other/.claude/worktrees/deliver-68" "deliver #68" background idle "done")" \
        "$(named_session a1 "$worktree" "deliver #68" background idle "done")"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop a2" "session de l'autre dépôt gardée"
    assert_contains "$(stub_log)" "claude stop a1" "arrêt de la session en pause"
    assert_contains "$(stub_log)" "claude --bg --resume a1-full -n deliver widgets#68" "reprise de la bonne conversation"
    assert_contains "$output" "#68 reprise (session b2)" "compte rendu"
}

test_session_seen_through_a_symlink_belongs_to_the_repo() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    ln -s "$SANDBOX/main" "$SANDBOX/link"
    issues "68:In progress"
    sessions "$(session a1 "$SANDBOX/link/.claude/worktrees/deliver-68" background busy working)"
    transcript_aged a1 2
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucune seconde session"
    assert_contains "$output" "#68 en cours (session a1)" "compte rendu"
}

test_session_in_a_worktree_outside_the_repo_root_belongs_to_the_repo() {
    local output
    git -C "$SANDBOX/main" worktree add -q -b manual-68 "$SANDBOX/app-68" main
    issues 68
    sessions "$(named_session a1 "$SANDBOX/app-68" "deliver #68" interactive busy "")"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun doublon"
    assert_contains "$output" "#68 en cours" "compte rendu"
}

test_session_of_a_repo_nested_in_the_root_is_ignored() {
    local output
    git init -q -b main "$SANDBOX/main/vendor/lib"
    issues 68
    sessions "$(named_session a1 "$SANDBOX/main/vendor/lib" "deliver #5" background idle "done")" \
        "$(named_session a2 "$SANDBOX/main/vendor/lib" "deliver #68" background busy working)"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_contains "$output" "#68 lancée" "lancée"
}

test_session_without_directory_belongs_to_no_repo() {
    local output
    issues 68
    sessions "{\"pid\":1,\"id\":\"a1\",\"kind\":\"background\",\"name\":\"deliver #68\",\"sessionId\":\"a1-full\",\"status\":\"idle\",\"state\":\"done\"}"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_contains "$output" "#68 lancée" "lancée"
}

test_open_delivery_worktree_is_not_cleaned() {
    local worktree
    worktree=$(add_worktree deliver-68)
    issues 68
    stub_output gh.pr-list CLOSED
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "/deliver:manual --auto #68" "reprise"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    [ -d "$worktree" ] || fail "worktree supprimé"
}

test_unexpected_agents_shape_aborts_tick() {
    issues 68
    stub_output claude.agents '{"agents":[]}'
    "$TICK" > /dev/null 2>&1
    assert_eq "1" "$?" "code de sortie"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_review_conflict_launches_a_touch_up() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In review"
    open_pr CONFLICTING
    issue_comments
    output=$("$TICK")
    assert_contains "$output" "#68 en revue : conflit avec main, retouche lancée" "compte rendu"
    assert_contains "$(stub_log)" "gh pr list --head worktree-deliver-68 --state open" "PR de la branche"
    assert_contains "$(stub_log)" "claude --bg -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$worktree" "reprise dans le worktree"
    assert_contains "$(stub_log)" "$(status_call "In progress")" "statut"
}

test_review_comments_since_last_report_launch_a_touch_up() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    open_pr MERGEABLE "$(comment OWNER 12:00 "renomme ce bouton")" "$(review COLLABORATOR 12:30 CHANGES_REQUESTED)"
    issue_comments "$(comment OWNER 10:30 "<!-- deliver:done -->\\nrapport")"
    output=$("$TICK")
    assert_contains "$output" "#68 en revue : 2 commentaires, retouche lancée" "compte rendu"
    assert_contains "$(stub_log)" "claude --bg" "relance"
}

test_review_comments_before_last_report_are_already_handled() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    open_pr MERGEABLE "$(comment OWNER 11:00 "renomme ce bouton")"
    issue_comments "$(comment OWNER 10:30 "<!-- deliver:done -->\\npremier")","$(comment OWNER 11:30 "<!-- deliver:done -->\\nsecond")"
    output=$("$TICK")
    assert_eq "acme/widgets#68 en revue" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune relance"
}

test_review_ignores_delivery_outsiders_and_bare_approvals() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    open_pr MERGEABLE "$(comment NONE 12:00 "spam")" "$(review OWNER 12:00 APPROVED)","$(review MEMBER 12:00 DISMISSED "vieux")","$(review CONTRIBUTOR 12:00 COMMENTED "avis externe")"
    issue_comments "$(comment OWNER 12:00 "<!-- deliver:progress -->\\nsuivi")","$(comment OWNER 12:05 "<!-- deliver:stalled -->\\nbloquée")"
    output=$("$TICK")
    assert_eq "acme/widgets#68 en revue" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune relance"
}

test_review_issue_comment_without_report_counts_from_pr_creation() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    open_pr UNKNOWN "" "$(review OWNER 12:00 APPROVED "un détail : la marge")"
    issue_comments "$(comment MEMBER 09:00 "avant la PR")","$(comment MEMBER 11:00 "après la PR")"
    output=$("$TICK")
    assert_contains "$output" "#68 en revue : 2 commentaires, retouche lancée" "compte rendu"
}

test_review_touch_up_respects_the_cap() {
    local worktree output
    machine_max 1
    worktree=$(add_worktree deliver-69)
    add_worktree deliver-68 > /dev/null
    issues "68:In review" "69:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    open_pr CONFLICTING
    issue_comments
    output=$("$TICK")
    assert_contains "$output" "#68 en revue : conflit avec main, retouche en attente (plafond)" "plafond"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune relance"
}

test_review_with_open_session_is_not_relaunched() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In review"
    sessions "$(session a1 "$worktree" interactive idle waiting)"
    open_pr CONFLICTING
    issue_comments
    output=$("$TICK")
    assert_eq "acme/widgets#68 en revue" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "gh pr list" "PR non lue"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune relance"
}

test_review_without_open_pr_is_only_reported() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    no_open_pr
    output=$("$TICK")
    assert_eq "acme/widgets#68 en revue" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "gh issue view 68 --json comments" "issue non lue"
}

test_review_read_failure_is_reported() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    stub_exit gh.pr-list 1
    output=$("$TICK")
    assert_eq "acme/widgets#68 en revue ; lecture de la PR en échec, conflits et commentaires non surveillés" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune relance"
}


test_memory_tidy_is_launched_when_due() {
    local output
    memory_note
    issues
    sessions
    stub_output claude "backgrounded · 7c1d2e3f · deliver memory"
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude --bg -n deliver memory --permission-mode auto --remote-control deliver memory /deliver:memory --auto @$SANDBOX/main" "lancement dans le dépôt principal"
    assert_contains "$output" "mémoire : tri lancé (session 7c1d2e3f)" "compte rendu"
    "$BIN_DIR/deliver-memory" due
    assert_eq "1" "$?" "tri marqué au lancement, pas relancé au passage suivant"
}

test_memory_tidy_is_not_launched_when_not_due() {
    local output
    issues
    sessions
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "/deliver:memory" "mémoire vide"
    memory_note
    "$BIN_DIR/deliver-memory" tidied
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "/deliver:memory" "triée à l'instant"
    assert_not_contains "$output" "mémoire" "rien à signaler"
}

test_memory_tidy_waits_for_a_free_place() {
    local output
    local worktree
    machine_max 1
    memory_note
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "#68 en cours" "livraison en cours"
    assert_contains "$output" "mémoire : tri en attente (plafond)" "tri en attente"
    assert_not_contains "$(stub_log)" "/deliver:memory" "aucun lancement"
    "$BIN_DIR/deliver-memory" due
    assert_eq "0" "$?" "toujours dû"
}

test_due_memory_tidy_goes_before_a_ready_issue() {
    local output
    machine_max 1
    memory_note
    issues 68
    sessions
    output=$("$TICK")
    assert_contains "$output" "mémoire : tri lancé" "tri d'abord"
    assert_contains "$output" "#68 en attente (plafond)" "livraison au passage suivant"
}

test_running_memory_tidy_takes_a_place() {
    local output
    machine_max 1
    issues 68
    sessions "$(memory_session m1 background busy working)"
    output=$("$TICK")
    assert_contains "$output" "#68 en attente (plafond)" "place prise"
    assert_not_contains "$(stub_log)" "deliver-68" "aucun lancement"
}

test_interactive_session_named_like_the_tidy_is_ignored() {
    local output
    memory_note
    issues
    sessions "$(memory_session m1 interactive idle waiting)"
    stub_output claude "backgrounded · 7c1d2e3f · deliver memory"
    output=$("$TICK")
    assert_contains "$output" "mémoire : tri lancé" "tri lancé"
    assert_not_contains "$(stub_log)" "claude stop m1" "session interactive gardée"
}

test_running_memory_tidy_is_reported() {
    local output
    memory_note
    issues
    sessions "$(memory_session m1 background busy working)"
    output=$("$TICK")
    assert_contains "$output" "mémoire : tri en cours (session m1)" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun second lancement"
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
}

test_finished_memory_tidy_is_stopped() {
    local output
    issues
    sessions "$(memory_session m1 background idle "done")"
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop m1" "arrêt"
    assert_contains "$output" "mémoire : tri fini, session m1 arrêtée" "compte rendu"
    assert_not_contains "$output" "proposition" "aucune proposition"
}

test_finished_memory_tidy_reports_its_proposals() {
    local output
    printf -- '- README.md : une leçon\n- docs/design.md : une autre\n' > "$SANDBOX/proposals.md"
    "$BIN_DIR/deliver-memory" proposals "$SANDBOX/proposals.md" > /dev/null
    issues
    sessions "$(memory_session m1 background idle "done")"
    output=$("$TICK")
    assert_contains "$output" "mémoire : tri fini, session m1 arrêtée ; 2 propositions pour les conventions, à voir avec /deliver:memory" "compte rendu"
}

test_stalled_memory_tidy_is_stopped() {
    local output
    issues
    sessions "$(memory_session m1 background idle waiting)"
    transcript_aged m1 50
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop m1" "arrêt"
    assert_contains "$output" "mémoire : tri bloqué depuis 45 min, session m1 arrêtée" "compte rendu"
}

test_memory_tidy_of_another_repository_is_ignored() {
    local other output
    other=$(mktemp -d)
    git init -q "$other"
    memory_note
    issues
    sessions "$(session m1 "$other" background busy working | jq -c '.name = "deliver memory"')"
    stub_output claude "backgrounded · 7c1d2e3f · deliver memory"
    output=$("$TICK")
    assert_contains "$output" "mémoire : tri lancé" "la session de l'autre dépôt ne compte pas"
    assert_not_contains "$(stub_log)" "claude stop m1" "session de l'autre dépôt gardée"
    rm -rf "$other"
}

test_dry_run_does_not_launch_the_memory_tidy() {
    local output
    memory_note
    issues
    sessions
    output=$("$TICK" --dry-run)
    assert_contains "$output" "[essai] acme/widgets : mémoire : tri lancé" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    "$BIN_DIR/deliver-memory" due
    assert_eq "0" "$?" "toujours dû"
}

write_local() {
    printf '%s\n' "$1" > "$SANDBOX/main/.claude/deliver.local.json"
}

session_settings_file() {
    echo "$(session_settings_dir)/settings.json"
}

test_delivery_session_gets_its_token_and_settings_by_file() {
    local output file
    write_local '{"session": {"tokenCommand": "pwd > \"$STUB_DIR/token.pwd\"; printf \"tok-123\\nignored\\n\"", "settings": {"sandbox": {"enabled": true}, "env": {"FOO": "1"}}}}'
    file=$(session_settings_file)
    issues 68
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude --bg -w deliver-68 --settings $file -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$SANDBOX/main" "lancement avec les réglages"
    assert_not_contains "$(stub_log)" "tok-123" "jeton absent des arguments"
    assert_eq "$SANDBOX/main" "$(cat "$STUB_DIR/token.pwd")" "commande lancée à la racine du dépôt principal"
    assert_eq "tok-123" "$(jq -r .env.GH_TOKEN "$file")" "jeton"
    assert_eq "tok-123" "$(jq -r .env.GITHUB_TOKEN "$file")" "jeton pour les autres outils"
    assert_eq "1" "$(jq -r .env.FOO "$file")" "env des réglages gardé"
    assert_eq "true" "$(jq -r .sandbox.enabled "$file")" "réglages"
    assert_eq "$(session_settings_dir)/gh" "$(jq -r .env.GH_CONFIG_DIR "$file")" "configuration de gh à part"
    assert_eq "700" "$(stat -c %a "$(session_settings_dir)/gh")" "configuration de gh privée"
    assert_eq "" "$(ls -A "$(session_settings_dir)/gh")" "configuration de gh vide"
    assert_eq "4" "$(jq -r .env.GIT_CONFIG_COUNT "$file")" "réglages de git"
    assert_eq "credential.helper= credential.helper=!gh auth git-credential url.https://github.com/.insteadOf=git@github.com: url.https://github.com/.insteadOf=ssh://git@github.com/" \
        "$(jq -r '[range(4) as $i | "\(.env["GIT_CONFIG_KEY_\($i)"])=\(.env["GIT_CONFIG_VALUE_\($i)"])"] | join(" ")' "$file")" "git par HTTPS avec gh"
    assert_eq "600" "$(stat -c %a "$file")" "fichier privé"
    assert_eq "700" "$(stat -c %a "$(dirname "$file")")" "dossier privé"
    assert_contains "$output" "#68 lancée" "compte rendu"
}

test_delivery_session_settings_without_token() {
    local file
    write_local '{"session": {"settings": {"sandbox": {"enabled": true}}}}'
    file=$(session_settings_file)
    issues 68
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "claude --bg -w deliver-68 --settings $file -n deliver widgets#68" "lancement avec les réglages"
    assert_eq '{"sandbox":{"enabled":true,"failIfUnavailable":true}}' "$(jq -c . "$file")" "réglages seuls"
}

test_resumed_session_gets_the_settings_file() {
    local worktree file
    worktree=$(add_worktree deliver-68)
    write_local '{"session": {"tokenCommand": "echo tok-456"}}'
    file=$(session_settings_file)
    issues 68
    sessions "$(session a1 "$worktree" background idle blocked)"
    transcript_aged a1 5
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "claude --bg --resume a1-full --settings $file -n deliver widgets#68" "reprise avec les réglages"
    assert_eq "tok-456" "$(jq -r .env.GH_TOKEN "$file")" "jeton"
}

test_dead_session_is_resumed_with_the_settings_file() {
    local worktree
    worktree=$(add_worktree deliver-68)
    write_local '{"session": {"tokenCommand": "echo tok"}}'
    issues "68:In progress"
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "claude --bg --settings $(session_settings_file) -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$worktree" "reprise avec les réglages"
}

test_review_touch_up_gets_the_settings_file() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    write_local '{"session": {"tokenCommand": "echo tok"}}'
    issues "68:In review"
    open_pr CONFLICTING
    issue_comments
    output=$("$TICK")
    assert_contains "$output" "#68 en revue : conflit avec main, retouche lancée" "compte rendu"
    assert_contains "$(stub_log)" "claude --bg --settings $(session_settings_file) -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$worktree" "retouche avec les réglages"
}

test_memory_tidy_gets_the_settings_file() {
    memory_note
    write_local '{"session": {"tokenCommand": "echo tok"}}'
    issues
    sessions
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "claude --bg --settings $(session_settings_file) -n deliver memory --permission-mode auto --remote-control deliver memory /deliver:memory --auto @$SANDBOX/main" "tri avec les réglages"
}

test_review_touch_up_is_not_reported_launched_without_token() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    write_local '{"session": {"tokenCommand": "exit 4"}}'
    issues "68:In review"
    open_pr CONFLICTING
    issue_comments
    output=$("$TICK" 2>&1)
    assert_not_contains "$output" "retouche lancée" "pas de retouche annoncée"
    assert_contains "$output" "jeton des sessions illisible (session.tokenCommand : code de sortie 4)" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune retouche"
}

test_enabled_sandbox_must_be_available() {
    local file
    write_local '{"session": {"settings": {"sandbox": {"enabled": true}}}}'
    file=$(session_settings_file)
    issues 68
    "$TICK" > /dev/null
    assert_eq "true" "$(jq -r .sandbox.failIfUnavailable "$file")" "session refusée sans bac à sable en état de marche"
}

test_sandbox_availability_choice_is_kept() {
    local file
    write_local '{"session": {"settings": {"sandbox": {"enabled": true, "failIfUnavailable": false}}}}'
    file=$(session_settings_file)
    issues 68
    "$TICK" > /dev/null
    assert_eq "false" "$(jq -r .sandbox.failIfUnavailable "$file")" "choix explicite gardé"
}

test_disabled_sandbox_is_left_alone() {
    local file
    write_local '{"session": {"tokenCommand": "echo tok"}}'
    file=$(session_settings_file)
    issues 68
    "$TICK" > /dev/null
    assert_eq "null" "$(jq -c .sandbox "$file")" "pas de bac à sable ajouté"
    write_local '{"session": {"settings": {"sandbox": {"enabled": false}}}}'
    DELIVER_SANDBOX_TOOLS="deliver-absent-tool" "$TICK" > /dev/null
    assert_eq '{"enabled":false}' "$(jq -c .sandbox "$file")" "bac à sable désactivé laissé tel quel, sans vérification"
}

test_sandbox_without_enabled_must_be_available() {
    local file
    write_local '{"session": {"settings": {"sandbox": {"allowUnsandboxedCommands": false}}}}'
    file=$(session_settings_file)
    issues 68
    "$TICK" > /dev/null
    assert_eq "true" "$(jq -r .sandbox.failIfUnavailable "$file")" "bac à sable activé ailleurs"
}

test_only_an_explicit_false_keeps_the_sandbox_optional() {
    local file
    write_local '{"session": {"settings": {"sandbox": {"enabled": true, "failIfUnavailable": null}}}}'
    file=$(session_settings_file)
    issues 68
    "$TICK" > /dev/null
    assert_eq "true" "$(jq -r .sandbox.failIfUnavailable "$file")" "null remplacé"
}

test_missing_sandbox_tool_launches_nothing() {
    local worktree output status
    worktree=$(add_worktree deliver-69)
    write_local '{"session": {"tokenCommand": "echo tok", "settings": {"sandbox": {"enabled": true}}}}'
    issues 68 69
    sessions "$(session a1 "$worktree" background idle blocked)"
    transcript_aged a1 5
    output=$(DELIVER_SANDBOX_TOOLS="bwrap deliver-absent-tool" "$TICK" 2>&1)
    status=$?
    assert_eq "1" "$status" "code de sortie"
    assert_contains "$output" "passage arrêté : bac à sable indisponible (deliver-absent-tool absent)" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "claude stop" "session en pause gardée"
    assert_not_contains "$(stub_log)" "gh project item-edit" "statut inchangé"
}

test_optional_sandbox_needs_no_tool() {
    write_local '{"session": {"settings": {"sandbox": {"enabled": true, "failIfUnavailable": false}}}}'
    issues 68
    DELIVER_SANDBOX_TOOLS="deliver-absent-tool" "$TICK" > /dev/null
    assert_contains "$(stub_log)" "claude --bg -w deliver-68 --settings" "lancement"
}

test_session_environment_overrides_the_given_one() {
    local file
    write_local '{"session": {"tokenCommand": "echo tok-real", "settings": {"env": {"GH_TOKEN": "tok-given", "GIT_CONFIG_COUNT": "1", "SSH_AUTH_SOCK": "/agent"}}}}'
    file=$(session_settings_file)
    issues 68
    "$TICK" > /dev/null
    assert_eq "tok-real" "$(jq -r .env.GH_TOKEN "$file")" "jeton"
    assert_eq "4" "$(jq -r .env.GIT_CONFIG_COUNT "$file")" "réglages de git"
    assert_eq "" "$(jq -r .env.SSH_AUTH_SOCK "$file")" "agent SSH de l'humain coupé"
    assert_eq "false" "$(jq -r .env.GIT_SSH_COMMAND "$file")" "SSH refusé à git"
}

test_settings_file_is_removed_once_the_sessions_are_not_set() {
    local file
    file=$(session_settings_file)
    mkdir -p "$(dirname "$file")"
    echo '{"env": {"GH_TOKEN": "tok-old"}}' > "$file"
    issues 68
    "$TICK" > /dev/null
    [ ! -e "$file" ] || fail "ancien fichier de réglages, avec son jeton, gardé"
    assert_contains "$(stub_log)" "claude --bg -w deliver-68 -n deliver widgets#68" "lancement sans réglages"
}

test_previous_settings_file_is_replaced() {
    local file
    write_local '{"session": {"tokenCommand": "echo tok-new"}}'
    file=$(session_settings_file)
    mkdir -p "$(dirname "$file")"
    echo '{"env": {"GH_TOKEN": "tok-old", "STALE": "1"}}' > "$file"
    chmod 644 "$file"
    issues 68
    "$TICK" > /dev/null
    assert_eq "tok-new" "$(jq -r .env.GH_TOKEN "$file")" "nouveau jeton"
    assert_eq "null" "$(jq -r .env.STALE "$file")" "ancien contenu retiré"
    assert_eq "600" "$(stat -c %a "$file")" "fichier privé"
}

test_failing_token_command_launches_nothing() {
    local output status
    write_local '{"session": {"tokenCommand": "echo first >&2; echo trousseau verrouillé >&2; exit 3"}}'
    issues 68 69
    output=$("$TICK" 2>&1)
    status=$?
    assert_eq "1" "$status" "code de sortie"
    assert_contains "$output" "passage arrêté : jeton des sessions illisible (session.tokenCommand : trousseau verrouillé)" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "gh project item-edit" "statut inchangé"
    assert_eq "" "$(ls "$(session_settings_dir)" 2> /dev/null)" "aucun fichier de réglages"
}

test_empty_token_launches_nothing() {
    local output
    write_local '{"session": {"tokenCommand": "true"}}'
    issues 68
    output=$("$TICK" 2>&1)
    assert_contains "$output" "jeton des sessions illisible (session.tokenCommand : sortie vide)" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_failing_token_command_stops_no_paused_session() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    write_local '{"session": {"tokenCommand": "exit 1"}}'
    issues 68
    sessions "$(session a1 "$worktree" background idle blocked)"
    transcript_aged a1 5
    output=$("$TICK" 2>&1)
    assert_not_contains "$(stub_log)" "claude stop" "session gardée"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune reprise"
    assert_contains "$output" "jeton des sessions illisible (session.tokenCommand : code de sortie 1)" "compte rendu"
}

test_dry_run_reads_no_token() {
    local output
    write_local '{"session": {"tokenCommand": "touch \"$STUB_DIR/token.ran\"; echo tok"}}'
    issues 68
    output=$("$TICK" --dry-run)
    [ ! -e "$STUB_DIR/token.ran" ] || fail "commande du jeton lancée à l'essai"
    assert_eq "" "$(ls "$(session_settings_dir)" 2> /dev/null)" "aucun fichier de réglages"
    assert_contains "$output" "[essai] acme/widgets#68 lancée" "compte rendu"
}

test_token_command_is_not_run_without_launch() {
    local worktree
    worktree=$(add_worktree deliver-68)
    write_local '{"session": {"tokenCommand": "touch \"$STUB_DIR/token.ran\"; echo tok"}}'
    issues "68:In progress"
    sessions "$(session a1 "$worktree" background busy running)"
    "$TICK" > /dev/null
    [ ! -e "$STUB_DIR/token.ran" ] || fail "commande du jeton lancée sans lancement"
}


# ---------------------------------------------------------------------------
# Several repositories on one machine.

# other_repo [<owner/repo>] [<board owner> <board number>]: a second
# repository, configured and registered, at $SANDBOX/other.
other_repo() {
    local name="${1:-globex/gadgets}" owner="${2:-acme}" number="${3:-7}"
    git init -q -b main "$SANDBOX/other"
    git -C "$SANDBOX/other" config user.email test@example.test
    git -C "$SANDBOX/other" config user.name Test
    echo seed > "$SANDBOX/other/README"
    printf '/.claude/worktrees/\n/.claude/deliver.json\n' > "$SANDBOX/other/.gitignore"
    git -C "$SANDBOX/other" add README .gitignore
    git -C "$SANDBOX/other" commit -q -m seed
    mkdir -p "$SANDBOX/other/.claude" "$XDG_CONFIG_HOME/deliver"
    jq --arg owner "$owner" --argjson number "$number" '.board.owner = $owner | .board.number = $number' "$CONFIG" > "$SANDBOX/other/.claude/deliver.json"
    printf '%s\t%s\n' "$SANDBOX/other" "$name" >> "$XDG_CONFIG_HOME/deliver/repos"
    stub_output "gh.repo-view@other" "$name"
}

# board <number:column:repo>...: the items of the board, for every repository.
board() {
    local nodes=() spec number column repository
    for spec in "$@"; do
        IFS=: read -r number column repository <<< "$spec"
        nodes+=("$(item_node "$number" "$column" "$repository")")
    done
    stub_repo
    stub_output gh.api-graphql "$(items_page "${nodes[@]}")"
}

test_issues_of_two_repositories_are_delivered() {
    local output
    other_repo
    board "68:Ready:acme/widgets" "5:Ready:globex/gadgets"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "premier dépôt"
    assert_contains "$output" "globex/gadgets#5 lancée" "second dépôt"
    assert_contains "$(stub_log)" "claude --bg -w deliver-68 -n deliver widgets#68 --permission-mode auto --remote-control deliver widgets#68 /deliver:manual --auto #68 @$SANDBOX/main" "lancée dans son dépôt"
    assert_contains "$(stub_log)" "claude --bg -w deliver-5 -n deliver gadgets#5 --permission-mode auto --remote-control deliver gadgets#5 /deliver:manual --auto #5 @$SANDBOX/other" "lancée dans l'autre dépôt"
}

test_a_shared_board_is_read_once() {
    other_repo
    board "68:Ready:acme/widgets"
    "$TICK" > /dev/null
    assert_eq "1" "$(grep -c -- '-f filter=is:issue is:open' "$STUB_LOG")" "une seule lecture"
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:acme/widgets,globex/gadgets")" "filtre des deux dépôts"
}

test_each_board_is_read_for_its_repositories() {
    other_repo globex/gadgets globex 9
    board "68:Ready:acme/widgets" "5:Ready:globex/gadgets"
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:acme/widgets")" "board du premier dépôt"
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:globex/gadgets" Status globex 9)" "board du second dépôt"
}

test_global_ceiling_takes_repositories_in_turn() {
    local output
    machine_max 2
    other_repo
    board "68:Ready:acme/widgets" "69:Ready:acme/widgets" "5:Ready:globex/gadgets" "6:Ready:globex/gadgets"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "premier du premier dépôt"
    assert_contains "$output" "globex/gadgets#5 lancée" "premier du second dépôt"
    assert_contains "$output" "acme/widgets#69 en attente (plafond)" "plafond global"
    assert_contains "$output" "globex/gadgets#6 en attente (plafond)" "plafond global, second dépôt"
}

test_sessions_of_every_repository_count_toward_the_global_ceiling() {
    local output
    machine_max 2
    other_repo
    board "68:Ready:acme/widgets" "69:Ready:acme/widgets" "1:In progress:globex/gadgets"
    sessions "$(named_session a1 "$SANDBOX/other" "deliver gadgets#1" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "globex/gadgets#1 en cours (session a1)" "session de l'autre dépôt"
    assert_contains "$output" "acme/widgets#68 lancée" "une place restante"
    assert_contains "$output" "acme/widgets#69 en attente (plafond)" "plafond atteint"
}

test_repository_ceiling_holds_under_the_global_one() {
    local output
    machine_max 3
    other_repo
    printf '%s\n' '{"loop": {"maxParallel": 1}}' > "$SANDBOX/main/.claude/deliver.local.json"
    board "68:Ready:acme/widgets" "69:Ready:acme/widgets" "5:Ready:globex/gadgets" "6:Ready:globex/gadgets"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "premier"
    assert_contains "$output" "acme/widgets#69 en attente (plafond)" "plafond du dépôt"
    assert_contains "$output" "globex/gadgets#5 lancée" "autre dépôt"
    assert_contains "$output" "globex/gadgets#6 lancée" "place globale restante"
}

test_paused_repository_leaves_the_others_running() {
    local output
    other_repo
    echo "2026-12-05T09:00:00Z" > "$SANDBOX/main/.git/deliver.paused"
    board "68:Ready:acme/widgets" "5:Ready:globex/gadgets"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets : boucle en pause" "pause du dépôt"
    assert_not_contains "$output" "acme/widgets#68" "rien dans le dépôt en pause"
    assert_contains "$output" "globex/gadgets#5 lancée" "l'autre dépôt livre"
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:globex/gadgets")" "board lu pour l'autre dépôt seulement"
}

test_machine_pause_does_nothing() {
    local output code=0
    other_repo
    "$BIN_DIR/deliver-pause" on > /dev/null
    board "68:Ready:acme/widgets" "5:Ready:globex/gadgets"
    output=$("$TICK") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$output" "machine en pause depuis" "pause annoncée"
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_unreadable_board_leaves_the_other_boards_running() {
    local output code=0
    other_repo globex/gadgets globex 9
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 Ready acme/widgets)")"
    stub_exit gh.api-graphql.2 1
    output=$("$TICK" 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "lecture du projet 9 de globex en échec" "board illisible"
    assert_contains "$output" "acme/widgets#68 lancée" "l'autre board livre"
}

test_repository_without_config_is_not_followed() {
    local output
    other_repo
    rm "$SANDBOX/other/.claude/deliver.json"
    board "68:Ready:acme/widgets" "5:Ready:globex/gadgets"
    "$BIN_DIR/deliver-inbox" add globex/gadgets 5 webhook
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "dépôt suivi"
    assert_not_contains "$output" "gadgets#5 lancée" "dépôt sans configuration"
    assert_contains "$output" "globex/gadgets : dépôt non suivi, 1 élément(s) de l'inbox supprimé(s)" "élément supprimé"
    [ ! -e "$XDG_STATE_HOME/deliver/inbox/globex__gadgets__5" ] || fail "élément gardé"
}

test_missing_repository_is_reported() {
    local output
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\t%s\n' "$SANDBOX/gone" "globex/gone" >> "$XDG_CONFIG_HOME/deliver/repos"
    issues 68
    output=$("$TICK")
    assert_contains "$output" "globex/gone ignoré : dépôt absent ($SANDBOX/gone), deliver-repos remove $SANDBOX/gone pour l'oublier" "dépôt absent"
    assert_contains "$output" "acme/widgets#68 lancée" "l'autre dépôt livre"
}

test_no_repository_followed_says_so() {
    local output
    rm "$CONFIG"
    output=$(cd "$SANDBOX" && unset AUTO_DELIVER_ROOT && "$TICK")
    assert_contains "$output" "aucun dépôt suivi" "compte rendu"
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_tick_registers_its_repository() {
    issues 68
    "$TICK" > /dev/null
    assert_eq "$SANDBOX/main	acme/widgets" "$(cat "$XDG_CONFIG_HOME/deliver/repos")" "dépôt inscrit"
    "$TICK" > /dev/null
    assert_eq "1" "$(grep -c 'gh repo view' "$STUB_LOG")" "nom lu une seule fois"
}

test_tick_runs_from_any_directory() {
    local output
    issues 68
    "$BIN_DIR/deliver-repos" add "$SANDBOX/main" > /dev/null
    output=$(cd / && unset AUTO_DELIVER_ROOT && "$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "dépôt inscrit livré"
}

test_dry_run_registers_nothing() {
    local output
    issues 68
    output=$("$TICK" --dry-run)
    assert_contains "$output" "[essai] acme/widgets#68 lancée" "dépôt courant pris en compte"
    [ ! -e "$XDG_CONFIG_HOME/deliver/repos" ] || fail "registre écrit à l'essai"
    [ ! -e "$XDG_STATE_HOME/deliver/inbox/acme__widgets__68" ] || fail "inbox écrite à l'essai"
}

test_item_from_another_source_reads_its_column() {
    local output
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page)"
    stub_output gh.api-graphql.2 '{"data":{"repository":{"issue":{"state":"OPEN","projectItems":{"nodes":[{"project":{"number":3,"owner":{"login":"acme"}},"fieldValueByName":{"name":"In review"}},{"project":{"number":7,"owner":{"login":"ACME"}},"fieldValueByName":{"name":"Ready"}}]}}}}}'
    "$BIN_DIR/deliver-inbox" add acme/widgets 68 webhook
    output=$("$TICK")
    assert_contains "$(stub_log)" "-f owner=acme -f name=widgets -F number=68 -f field=Status" "relecture ciblée"
    assert_contains "$output" "acme/widgets#68 lancée" "colonne relue"
    [ ! -e "$XDG_STATE_HOME/deliver/inbox/acme__widgets__68" ] || fail "élément gardé"
}

test_closed_item_from_another_source_is_left_alone() {
    local output
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page)"
    stub_output gh.api-graphql.2 '{"data":{"repository":{"issue":{"state":"CLOSED","projectItems":{"nodes":[{"project":{"number":7,"owner":{"login":"acme"}},"fieldValueByName":{"name":"Ready"}}]}}}}}'
    "$BIN_DIR/deliver-inbox" add acme/widgets 68 webhook
    output=$("$TICK")
    assert_not_contains "$output" "#68" "issue fermée"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_unreadable_column_keeps_the_item() {
    local output
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page)"
    stub_exit gh.api-graphql.2 1
    "$BIN_DIR/deliver-inbox" add acme/widgets 68 webhook
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 : lecture de sa colonne en échec" "compte rendu"
    [ -f "$XDG_STATE_HOME/deliver/inbox/acme__widgets__68" ] || fail "élément perdu"
}

test_item_left_in_processing_is_taken_back() {
    issues 68
    mkdir -p "$XDG_STATE_HOME/deliver/inbox/processing"
    echo "2026-12-05T09:00:00Z webhook" > "$XDG_STATE_HOME/deliver/inbox/processing/acme__widgets__69"
    stub_output gh.api-graphql.2 '{"data":{"repository":{"issue":{"state":"OPEN","projectItems":{"nodes":[{"project":{"number":7,"owner":{"login":"acme"}},"fieldValueByName":{"name":"Ready"}}]}}}}}'
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 Ready)")"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "issue du balayage"
    assert_contains "$output" "acme/widgets#69 lancée" "élément repris"
    assert_eq "" "$(ls -A "$XDG_STATE_HOME/deliver/inbox/processing")" "processing vidé"
}

test_inbox_is_emptied_once_looked_at() {
    issues 68 "69:Needs human" "70:Done"
    "$TICK" > /dev/null
    assert_eq "" "$(find "$XDG_STATE_HOME/deliver/inbox" -type f)" "inbox vide"
}

test_new_session_name_counts_as_running() {
    local output
    issues 68
    sessions "$(named_session a1 "$SANDBOX/main" "deliver widgets#68" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 en cours (session a1)" "session reconnue"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de second lancement"
}

test_new_name_of_another_repository_is_not_this_issue() {
    local output
    issues 68
    sessions "$(named_session a1 "$SANDBOX/main" "deliver gadgets#68" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "autre nom ignoré"
}

test_done_issue_with_a_worktree_is_swept_for_the_cleanup() {
    local worktree
    worktree=$(add_worktree deliver-90)
    stub_repo
    stub_output gh.api-graphql "$(items_page "$(item_node 90 Done)")"
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "$(items_call 'is:issue repo:acme/widgets "Status":"Done"')" "issues terminées lues"
}

test_repository_lock_held_elsewhere_keeps_its_items() {
    local output
    other_repo
    board "68:Ready:acme/widgets" "5:Ready:globex/gadgets"
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$("$TICK")
    exec 8>&-
    assert_contains "$output" "acme/widgets : passage déjà en cours dans ce dépôt" "dépôt verrouillé"
    assert_contains "$output" "globex/gadgets#5 lancée" "l'autre dépôt livre"
    [ -f "$XDG_STATE_HOME/deliver/inbox/acme__widgets__68" ] || fail "élément perdu"
}

test_machine_settings_set_the_global_ceiling() {
    local output
    machine_max 1
    issues 68 69
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "68"
    assert_contains "$output" "acme/widgets#69 en attente (plafond)" "69"
}

test_ceiling_env_overrides_the_machine_settings() {
    local output
    machine_max 1
    issues 68 69
    output=$(AUTO_DELIVER_MAX=2 "$TICK")
    assert_contains "$output" "acme/widgets#69 lancée" "plafond de la variable"
}

test_shared_file_ceiling_is_ignored() {
    local output
    config_set '.loop.maxParallel = 1'
    issues 68 69
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#69 lancée" "plafond du fichier partagé ignoré"
}

test_invalid_machine_settings_abort_the_pass() {
    local output code=0
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    echo '{"loop": {"maxParallel": 0}}' > "$XDG_CONFIG_HOME/deliver/config.json"
    issues 68
    output=$("$TICK" 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "configuration de la machine invalide" "message"
    assert_not_contains "$(stub_log)" "claude" "aucun appel à claude"
}


# ---------------------------------------------------------------------------
# What the review found.

# claude_hook <subcommand> <shell code>: runs the code the first time claude is
# called with that subcommand (as a signal arriving while the pass runs), then
# behaves as the stub.
claude_hook() {
    mkdir -p "$SANDBOX/hook"
    ln -sf "$TESTS_DIR/stubs/stub" "$SANDBOX/hook/claude-stub"
    mkdir -p "$SANDBOX/hook/real"
    ln -sf "$TESTS_DIR/stubs/stub" "$SANDBOX/hook/real/claude"
    cat > "$SANDBOX/hook/claude" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "$1" ] && [ ! -e "$SANDBOX/hook/done" ]; then
    touch "$SANDBOX/hook/done"
    $2
fi
exec "$SANDBOX/hook/real/claude" "\$@"
EOF
    chmod +x "$SANDBOX/hook/claude"
    export PATH="$SANDBOX/hook:$PATH"
}

test_signal_during_the_pass_is_looked_at_in_the_same_pass() {
    local output
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 Ready)")"
    stub_output gh.api-graphql "$(jq -c -n '{data: {repository: {issue: {state: "OPEN", projectItems: {nodes: [{project: {number: 7, owner: {login: "acme"}}, fieldValueByName: {name: "Ready"}}]}}}}}')"
    claude_hook --bg "\"$BIN_DIR/deliver-inbox\" add acme/widgets 70 webhook; \"$BIN_DIR/deliver-inbox\" add acme/widgets 68 webhook"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "issue du balayage"
    assert_contains "$output" "acme/widgets#70 lancée" "signal reçu pendant le passage"
    assert_contains "$output" "acme/widgets#68 en cours" "issue lancée au premier tour vue en cours"
    assert_eq "1" "$(grep -c -- '--remote-control deliver widgets#68 ' "$STUB_LOG")" "68 lancée une seule fois"
    assert_eq "" "$(find "$XDG_STATE_HOME/deliver/inbox" -type f)" "inbox vide"
}

test_column_written_by_a_source_is_not_trusted() {
    local output
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page)"
    stub_output gh.api-graphql "$(jq -c -n '{data: {repository: {issue: {state: "OPEN", projectItems: {nodes: []}}}}}')"
    claude_hook agents "\"$BIN_DIR/deliver-inbox\" add acme/widgets 99 evil Ready"
    "$BIN_DIR/deliver-inbox" add acme/widgets 98 evil Ready
    output=$("$TICK")
    assert_contains "$(stub_log)" "-f owner=acme -f name=widgets -F number=98" "colonne de 98 relue"
    assert_contains "$(stub_log)" "-f owner=acme -f name=widgets -F number=99" "colonne de 99 relue"
    assert_not_contains "$output" "lancée" "rien lancé sur la foi de l'élément"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_turn_moves_from_one_pass_to_the_next() {
    local output
    machine_max 1
    other_repo
    board "68:Ready:acme/widgets" "5:Ready:globex/gadgets" "6:Ready:globex/gadgets" "7:Ready:globex/gadgets"
    output=$("$TICK")
    assert_contains "$output" "globex/gadgets#5 lancée" "premier passage : premier inscrit"
    assert_contains "$output" "acme/widgets#68 en attente (plafond)" "premier passage : en attente"
    board "68:Ready:acme/widgets" "5:In review:globex/gadgets" "6:Ready:globex/gadgets" "7:Ready:globex/gadgets"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "second passage : l'autre dépôt"
    assert_contains "$output" "globex/gadgets#6 en attente (plafond)" "second passage : en attente"
}

test_sessions_of_an_ignored_repository_still_count() {
    local output
    machine_max 1
    other_repo
    echo '{' > "$SANDBOX/other/.claude/deliver.json"
    board "68:Ready:acme/widgets"
    sessions "$(named_session a1 "$SANDBOX/other" "deliver gadgets#5" background busy working)"
    output=$("$TICK" 2>&1)
    assert_contains "$output" "globex/gadgets ignoré : configuration invalide" "dépôt ignoré"
    assert_contains "$output" "acme/widgets#68 en attente (plafond)" "sa session compte"
}

test_sessions_of_an_unconfigured_repository_still_count() {
    local output
    machine_max 1
    other_repo
    rm "$SANDBOX/other/.claude/deliver.json"
    board "68:Ready:acme/widgets"
    sessions "$(named_session a1 "$SANDBOX/other/.claude/worktrees/deliver-5" "deliver gadgets#5" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 en attente (plafond)" "sa session compte"
}

test_registered_path_that_is_no_repository_is_reported() {
    local output
    mkdir -p "$SANDBOX/plain/.claude" "$XDG_CONFIG_HOME/deliver"
    cp "$CONFIG" "$SANDBOX/plain/.claude/deliver.json"
    printf '%s\t%s\n' "$SANDBOX/plain" "globex/plain" >> "$XDG_CONFIG_HOME/deliver/repos"
    issues 68
    output=$("$TICK")
    assert_contains "$output" "globex/plain ignoré : $SANDBOX/plain n'est pas un dépôt Git" "signalé"
    assert_contains "$output" "acme/widgets#68 lancée" "les autres livrent"
}

test_machine_paused_during_the_pass_launches_nothing() {
    local output code=0
    issues 68
    claude_hook agents "\"$BIN_DIR/deliver-pause\" on > /dev/null"
    output=$("$TICK") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$output" "machine en pause" "pause vue"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    [ -f "$XDG_STATE_HOME/deliver/inbox/acme__widgets__68" ] || [ -f "$XDG_STATE_HOME/deliver/inbox/processing/acme__widgets__68" ] || fail "élément perdu"
}

test_column_names_keep_their_spaces() {
    local output worktree
    config_set '.statuses.inProgress = "In  progress"'
    worktree=$(add_worktree deliver-68)
    issues "68:In  progress"
    sessions "$(session a1 "$worktree" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 en cours (session a1)" "colonne reconnue"
}

test_invalid_ceiling_variable_aborts_the_pass() {
    local output code=0
    issues 68
    output=$(AUTO_DELIVER_MAX=two "$TICK" 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "AUTO_DELIVER_MAX doit être un entier positif" "message"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

# ---------------------------------------------------------------------------
# What the review of the pull request found.

# shellcheck source=tests/hold_lock.sh
source "$TESTS_DIR/hold_lock.sh"

test_renamed_repository_is_followed_under_its_new_name() {
    local output
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\t%s\n' "$SANDBOX/main" "acme/old-widgets" > "$XDG_CONFIG_HOME/deliver/repos"
    board "68:Ready:acme/widgets"
    output=$("$TICK")
    assert_contains "$output" "acme/old-widgets est devenu acme/widgets sur GitHub : registre mis à jour" "écart dit"
    assert_eq "$SANDBOX/main	acme/widgets" "$(cat "$XDG_CONFIG_HOME/deliver/repos")" "registre"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "suivi sous son nouveau nom"
}

test_renamed_repository_is_not_rewritten_by_a_dry_run() {
    local output
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\t%s\n' "$SANDBOX/main" "acme/old-widgets" > "$XDG_CONFIG_HOME/deliver/repos"
    board "68:Ready:acme/widgets"
    output=$(cd / && "$TICK" --dry-run)
    assert_contains "$output" "acme/old-widgets est devenu acme/widgets sur GitHub : le registre sera mis à jour" "écart dit"
    assert_eq "$SANDBOX/main	acme/old-widgets" "$(cat "$XDG_CONFIG_HOME/deliver/repos")" "registre inchangé"
}

test_repository_with_items_keeps_its_name_unread() {
    board "68:Ready:acme/widgets"
    "$BIN_DIR/deliver-repos" add "$SANDBOX/main" > /dev/null
    : > "$STUB_LOG"
    "$TICK" > /dev/null
    assert_not_contains "$(stub_log)" "gh repo view" "nom pas relu"
}

test_renamed_to_a_registered_name_is_said() {
    local output
    other_repo globex/gadgets
    stub_output "gh.repo-view@other" acme/widgets
    "$BIN_DIR/deliver-repos" add "$SANDBOX/main" > /dev/null
    board "68:Ready:acme/widgets"
    output=$("$TICK")
    assert_contains "$output" "globex/gadgets est devenu acme/widgets sur GitHub, registre non mis à jour : acme/widgets est déjà inscrit pour $SANDBOX/main" "écart dit"
    assert_contains "$(cat "$XDG_CONFIG_HOME/deliver/repos")" "$SANDBOX/other	globex/gadgets" "registre inchangé"
}

test_second_clone_in_the_registry_is_skipped() {
    local output
    other_repo acme/widgets
    "$BIN_DIR/deliver-repos" add "$SANDBOX/main" > /dev/null 2>&1 || true
    printf '%s\t%s\n' "$SANDBOX/main" "acme/widgets" >> "$XDG_CONFIG_HOME/deliver/repos"
    board "68:Ready:acme/widgets"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets ignoré pour $SANDBOX/main : déjà inscrit pour un autre chemin" "second clone signalé"
    assert_eq "1" "$(grep -c -- '--remote-control deliver widgets#68 ' "$STUB_LOG")" "lancée une fois"
    assert_contains "$(grep -- '--remote-control deliver widgets#68 ' "$STUB_LOG")" "@$SANDBOX/other" "dans le premier clone inscrit"
}

test_cleanup_runs_once_the_lock_is_released() {
    local output worktree
    other_repo
    worktree=$(add_worktree deliver-90)
    board "90:Done:acme/widgets" "5:Ready:globex/gadgets"
    hold_lock "$SANDBOX/main/.git/auto-deliver.lock" "$SANDBOX/release"
    claude_hook --bg "touch \"$SANDBOX/release\"; flock -w 5 \"$SANDBOX/main/.git/auto-deliver.lock\" true"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets : passage déjà en cours dans ce dépôt" "verrou tenu au tri"
    assert_contains "$output" "globex/gadgets#5 lancée" "l'autre dépôt livre"
    assert_contains "$(stub_log)" "teardown $worktree @$worktree" "ménage fait une fois le verrou rendu"
}

test_lock_held_at_the_second_round_is_said_once() {
    local output
    other_repo
    board "5:Ready:globex/gadgets"
    claude_hook --bg "\"$BIN_DIR/deliver-inbox\" add acme/widgets 69 webhook; source \"$TESTS_DIR/hold_lock.sh\"; hold_lock \"$SANDBOX/main/.git/auto-deliver.lock\" \"$SANDBOX/release\""
    output=$("$TICK")
    touch "$SANDBOX/release"
    assert_contains "$output" "globex/gadgets#5 lancée" "premier tour"
    assert_not_contains "$output" "passage déjà en cours" "rien dit au second tour"
    [ -f "$XDG_STATE_HOME/deliver/inbox/acme__widgets__69" ] || fail "élément gardé pour le passage suivant"
}

# ---------------------------------------------------------------------------
# The overview of /deliver:status (--overview).

register_main() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\t%s\n' "$SANDBOX/main" acme/widgets >> "$XDG_CONFIG_HOME/deliver/repos"
}

test_overview_says_the_ceiling_used() {
    local worktree output
    register_main
    worktree=$(add_worktree deliver-70)
    issues 68 "70:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    output=$(cd / && "$TICK" --overview)
    assert_contains "$output" "plafond : 1/2" "plafond utilisé"
    assert_contains "$output" "acme/widgets#70 en cours (session a1)" "en cours"
    assert_contains "$output" "acme/widgets#68 lancée" "lancement prévu"
    assert_not_contains "$output" "[essai]" "sans préfixe"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_overview_says_the_ceiling_used_before_any_planned_stop() {
    local running finished output
    register_main
    running=$(add_worktree deliver-70)
    finished=$(add_worktree deliver-71)
    issues "70:In progress" "71:In review"
    sessions "$(session a1 "$running" background busy working)" "$(session a2 "$finished" background idle "done")"
    no_open_pr
    output=$("$TICK" --overview)
    assert_contains "$output" "plafond : 2/2" "places prises maintenant"
}

test_overview_says_the_ceiling_of_a_repository() {
    local worktree output
    register_main
    printf '%s\n' '{"loop": {"maxParallel": 1}}' > "$SANDBOX/main/.claude/deliver.local.json"
    worktree=$(add_worktree deliver-70)
    issues 68 "70:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    output=$("$TICK" --overview)
    assert_contains "$output" "acme/widgets : plafond du dépôt 1/1" "plafond du dépôt"
    assert_contains "$output" "acme/widgets#68 en attente (plafond)" "en attente"
}

test_overview_goes_on_while_the_machine_is_paused() {
    local worktree output
    register_main
    "$BIN_DIR/deliver-pause" on > /dev/null
    worktree=$(add_worktree deliver-70)
    issues "70:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    output=$("$TICK" --overview)
    assert_contains "$output" "acme/widgets#70 en cours (session a1)" "dépôt lu malgré la pause"
    assert_not_contains "$output" "machine en pause" "pause laissée à la vue"
}

test_overview_counts_the_sessions_of_a_paused_repository() {
    local worktree output
    register_main
    date -u +%Y-%m-%dT%H:%M:%SZ > "$SANDBOX/main/.git/deliver.paused"
    worktree=$(add_worktree deliver-70)
    issues "70:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    output=$("$TICK" --overview)
    assert_contains "$output" "acme/widgets : boucle en pause" "pause du dépôt"
    assert_contains "$output" "plafond : 1/2" "sessions comptées"
}

test_overview_leaves_out_an_unregistered_repository() {
    local output
    issues 68
    output=$("$TICK" --overview)
    assert_contains "$output" "aucun dépôt suivi" "dépôt courant non inscrit laissé de côté"
    assert_contains "$output" "plafond : 0/2" "plafond"
    assert_not_contains "$output" "#68" "aucune issue"
}

test_overview_waits_for_a_running_pass() {
    local output
    register_main
    issues 68
    mkdir -p "$XDG_STATE_HOME/deliver"
    hold_lock "$XDG_STATE_HOME/deliver/worker.lock" "$SANDBOX/release"
    ( sleep 0.5; touch "$SANDBOX/release" ) &
    output=$(AUTO_DELIVER_OVERVIEW_WAIT=8 "$TICK" --overview)
    wait
    assert_contains "$output" "acme/widgets#68 lancée" "lu une fois le passage fini"
}

test_overview_gives_up_on_a_long_pass() {
    local output
    register_main
    issues 68
    mkdir -p "$XDG_STATE_HOME/deliver"
    hold_lock "$XDG_STATE_HOME/deliver/worker.lock" "$SANDBOX/release"
    output=$(AUTO_DELIVER_OVERVIEW_WAIT=1 "$TICK" --overview)
    touch "$SANDBOX/release"
    wait
    assert_contains "$output" "passage du worker en cours, pas fini après 1 s" "renonce"
    assert_not_contains "$(stub_log)" "gh api" "aucune lecture du board"
}

test_overview_changes_nothing() {
    local worktree output before after
    register_main
    worktree=$(add_worktree deliver-70)
    add_worktree deliver-72 > /dev/null
    issues 68 "70:In progress" "71:Ready" "72:In review"
    open_pr CONFLICTING
    "$BIN_DIR/deliver-inbox" add acme/widgets 71 webhook
    sessions "$(session a1 "$worktree" background idle waiting)"
    transcript_aged a1 50
    memory_note
    before=$(cd "$SANDBOX" && find state config main/.git/worktrees -type f ! -name '*.lock' -exec sha256sum {} + | sort)
    output=$("$TICK" --overview)
    after=$(cd "$SANDBOX" && find state config main/.git/worktrees -type f ! -name '*.lock' -exec sha256sum {} + | sort)
    assert_eq "$before" "$after" "aucun fichier écrit"
    assert_contains "$output" "acme/widgets#70 bloquée" "arrêt prévu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucun statut"
    assert_not_contains "$(stub_log)" "gh project item-add" "aucun ajout au projet"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    assert_not_contains "$(stub_log)" "teardown" "aucun ménage"
}

prepare_worktree_of() {
    git -C "$SANDBOX/main" worktree add -q --detach "$SANDBOX/main/.claude/worktrees/deliver-prepare-$1" main
    echo "$SANDBOX/main/.claude/worktrees/deliver-prepare-$1"
}

test_running_preparation_takes_a_place() {
    local worktree output
    worktree=$(prepare_worktree_of 70)
    issues 68
    sessions "$(named_session p1 "$worktree" "deliver-prepare widgets#70" background busy working)"
    output=$(AUTO_DELIVER_MAX=1 "$TICK")
    assert_contains "$output" "#68 en attente (plafond)" "place prise par la préparation"
    assert_not_contains "$(stub_log)" "claude stop p1" "préparation laissée"
}

test_preparation_session_is_not_the_delivery() {
    local output
    issues 68
    sessions "$(named_session p1 "$SANDBOX/main" "deliver-prepare widgets#68" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 lancée" "livraison lancée malgré la préparation"
}

to_define_columns() {
    config_set '.statuses.toDefine = "To be defined" | .statuses.backlog = "Backlog"'
}

prepare_mark_file() {
    echo "$XDG_STATE_HOME/deliver/prepare/acme__widgets__68"
}

set_prepare_mark() {
    mkdir -p "$(dirname "$(prepare_mark_file)")"
    printf '%s\n' "$1" > "$(prepare_mark_file)"
}

# prepared_body <at> <status line>: a prepared body with its true fingerprint.
prepared_body() {
    local file="$SANDBOX/body.md" sha
    printf '%s\n' "<!-- deliver:prepared sha=000000000000 at=$1 -->" "$2" "" "## Contexte" > "$file"
    sha=$(tail -n +2 "$file" | tr -d '\r' | sed 's/[[:space:]]*$//' | grep -v '^$' | sha256sum | cut -c1-12)
    sed -i "1s/sha=000000000000/sha=$sha/" "$file"
    cat "$file"
}

# to_define_state <body> [comments]: issue #68 as prepare_state reads it, once
# (a later gh issue view gives its address).
to_define_state() {
    jq -n -c --arg body "$1" --argjson comments "[${2:-}]" '{body: $body, comments: $comments}' > "$STUB_DIR/gh.issue-view-68.1.out"
}

PREPARE_WORKTREE_68() {
    echo "$SANDBOX/main/.claude/worktrees/deliver-prepare-68"
}

QUESTIONS='**Préparation** : 2 question(s) en attente (voir le dernier commentaire) · taille S'
READY_LINE='**Préparation** : prête à livrer · taille M'

test_to_define_issue_is_prepared() {
    local output worktree
    worktree=$(PREPARE_WORKTREE_68)
    to_define_columns
    issues "68:To be defined"
    to_define_state "Il faudrait un bouton."
    sessions
    stub_output claude "backgrounded · 9a8b7c6d · deliver-prepare widgets#68"
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude --bg -n deliver-prepare widgets#68 --permission-mode auto --remote-control deliver-prepare widgets#68 --disallowedTools Edit Write NotebookEdit -- /deliver:prepare --auto #68 @$worktree" "lancement dans le worktree jetable"
    assert_contains "$output" "acme/widgets#68 préparation lancée (session 9a8b7c6d)" "compte rendu"
    assert_eq "" "$(git -C "$worktree" symbolic-ref -q HEAD)" "worktree détaché"
    [[ "$(cat "$(prepare_mark_file)" 2>/dev/null)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]] || fail "repère de lancement : $(cat "$(prepare_mark_file)" 2>/dev/null)"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucune colonne posée"
}

test_stale_preparation_worktree_is_recreated() {
    local worktree
    to_define_columns
    worktree=$(prepare_worktree_of 68)
    touch "$worktree/témoin"
    issues "68:To be defined"
    to_define_state "Il faudrait un bouton."
    "$TICK" > /dev/null
    [ ! -e "$worktree/témoin" ] || fail "ancien worktree gardé"
    assert_contains "$(stub_log)" "/deliver:prepare --auto #68 @$worktree" "lancement"
}

test_waiting_preparation_is_not_relaunched() {
    local output
    to_define_columns
    issues "68:To be defined"
    to_define_state "$(prepared_body 2026-11-30T11:00:00Z "$QUESTIONS")"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "pas de relance"
    assert_contains "$output" "acme/widgets#68 à définir : 2 question(s) en attente" "compte rendu"
}

test_idle_preparation_says_where_to_go() {
    local output
    to_define_columns
    issues "68:To be defined"
    to_define_state "$(prepared_body 2026-11-30T11:00:00Z "$READY_LINE")"
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "pas de relance"
    assert_contains "$output" "acme/widgets#68 à définir : préparée, rien de nouveau (à passer en « Backlog » ou à commenter)" "compte rendu"
}

test_answer_relaunches_the_preparation() {
    to_define_columns
    issues "68:To be defined"
    to_define_state "$(prepared_body 2026-11-30T11:00:00Z "$QUESTIONS")" "$(comment MEMBER 12:00 "A : la 1")"
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "/deliver:prepare --auto #68" "relance sur réponse"
}

test_running_preparation_is_reported() {
    local output worktree
    to_define_columns
    worktree=$(prepare_worktree_of 68)
    issues "68:To be defined"
    sessions "$(named_session p1 "$worktree" "deliver-prepare widgets#68" background busy working)"
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 en préparation (session p1)" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de second lancement"
    assert_not_contains "$(stub_log)" "gh issue view 68 --json body,comments" "aucune lecture"
}

test_stalled_preparation_goes_to_needs_human() {
    local output worktree
    to_define_columns
    worktree=$(prepare_worktree_of 68)
    set_prepare_mark 2026-11-30T12:00:00Z
    issues "68:To be defined"
    sessions "$(named_session p1 "$worktree" "deliver-prepare widgets#68" background idle waiting)"
    transcript_aged p1 50
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop p1" "arrêt"
    assert_contains "$(stub_log)" "$(status_call "Needs human")" "colonne"
    assert_contains "$(stub_log)" "gh issue comment 68 --body <!-- deliver:prepare-stalled -->" "commentaire"
    assert_contains "$output" "acme/widgets#68 préparation bloquée depuis 45 min : arrêtée, Needs human" "compte rendu"
    [ ! -e "$(prepare_mark_file)" ] || fail "repère gardé"
    [ ! -d "$worktree" ] || fail "worktree gardé"
}

test_finished_preparation_is_stopped_and_cleaned() {
    local worktree
    to_define_columns
    worktree=$(prepare_worktree_of 68)
    set_prepare_mark 2026-11-30T12:00:00Z
    issues "68:Backlog"
    sessions "$(named_session p1 "$worktree" "deliver-prepare widgets#68" background idle "done")"
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "claude stop p1" "arrêt"
    [ ! -d "$worktree" ] || fail "worktree gardé"
}

test_preparation_without_result_goes_to_needs_human() {
    local output
    to_define_columns
    set_prepare_mark 2026-11-30T12:00:00Z
    issues "68:To be defined"
    to_define_state "Il faudrait un bouton."
    output=$("$TICK")
    assert_contains "$(stub_log)" "$(status_call "Needs human")" "colonne"
    assert_contains "$(stub_log)" "gh issue comment 68 --body <!-- deliver:prepare-failed -->" "commentaire"
    assert_contains "$output" "acme/widgets#68 préparation sans résultat : Needs human" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de relance"
    [ ! -e "$(prepare_mark_file)" ] || fail "repère gardé"
}

test_preparation_with_result_drops_its_mark() {
    to_define_columns
    set_prepare_mark 2026-11-30T12:00:00Z
    issues "68:To be defined"
    to_define_state "$(prepared_body 2026-11-30T12:05:00Z "$QUESTIONS")"
    "$TICK" > /dev/null
    [ ! -e "$(prepare_mark_file)" ] || fail "repère gardé"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de relance"
}

test_due_mark_relaunches_the_preparation() {
    to_define_columns
    set_prepare_mark due
    issues "68:To be defined"
    to_define_state "$(prepared_body 2026-11-30T11:00:00Z "$QUESTIONS")"
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" "/deliver:prepare --auto #68" "relance due"
}

test_preparation_waits_for_a_free_place() {
    local output worktree
    to_define_columns
    worktree=$(add_worktree deliver-70)
    issues "68:To be defined" "70:In progress"
    sessions "$(session a1 "$worktree" background busy working)"
    to_define_state "Il faudrait un bouton."
    output=$(AUTO_DELIVER_MAX=1 "$TICK")
    assert_contains "$output" "acme/widgets#68 préparation en attente (plafond)" "compte rendu"
    assert_not_contains "$(stub_log)" "/deliver:prepare" "pas de lancement"
    [ ! -d "$(PREPARE_WORKTREE_68)" ] || fail "worktree créé sans lancement"
}

test_delivery_goes_before_a_preparation() {
    local output
    to_define_columns
    issues "68:To be defined" 70
    to_define_state "Il faudrait un bouton."
    output=$(AUTO_DELIVER_MAX=1 "$TICK")
    assert_contains "$output" "acme/widgets#70 lancée" "livraison d'abord"
    assert_contains "$output" "acme/widgets#68 préparation en attente (plafond)" "préparation ensuite"
}

test_to_define_issue_with_delivery_worktree_is_not_prepared() {
    local output
    to_define_columns
    add_worktree deliver-68 > /dev/null
    issues "68:To be defined"
    to_define_state "Il faudrait un bouton."
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 à définir, livraison déjà commencée : préparation non lancée" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de lancement"
}

test_unreadable_to_define_issue_is_reported() {
    local output
    to_define_columns
    set_prepare_mark 2026-11-30T12:00:00Z
    issues "68:To be defined"
    stub_exit gh.issue-view-68 1
    output=$("$TICK")
    assert_contains "$output" "acme/widgets#68 à définir : lecture de l'issue en échec" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "pas de lancement"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucune colonne"
    [ -e "$(prepare_mark_file)" ] || fail "repère perdu"
}

test_dry_run_prepares_nothing() {
    local output
    to_define_columns
    issues "68:To be defined"
    to_define_state "Il faudrait un bouton."
    output=$("$TICK" --dry-run)
    assert_not_contains "$(stub_log)" "claude --bg" "pas de lancement"
    [ ! -d "$(PREPARE_WORKTREE_68)" ] || fail "worktree créé"
    [ ! -e "$(prepare_mark_file)" ] || fail "repère écrit"
}

test_mark_is_dropped_once_the_issue_left_to_define() {
    local worktree
    to_define_columns
    worktree=$(prepare_worktree_of 68)
    set_prepare_mark 2026-11-30T12:00:00Z
    issues "68:In review"
    "$TICK" > /dev/null
    [ ! -e "$(prepare_mark_file)" ] || fail "repère gardé"
    [ ! -d "$worktree" ] || fail "worktree gardé"
}

test_repository_without_to_define_reads_no_issue() {
    issues "68:To be defined"
    "$TICK" > /dev/null
    assert_not_contains "$(stub_log)" "gh issue view 68 --json body,comments" "aucune lecture"
    assert_not_contains "$(stub_log)" "/deliver:prepare" "aucune préparation"
}

test_topic_worktree_named_prepare_is_not_a_preparation() {
    local worktree output
    worktree=$(add_worktree deliver-prepare-release)
    touch "$worktree/travail-en-cours"
    issues
    sessions "$(session t1 "$worktree" background idle "done")"
    output=$("$TICK" 2>&1)
    [ -e "$worktree/travail-en-cours" ] || fail "worktree de sujet supprimé"
    assert_not_contains "$output" "value too great" "numéro non numérique"
}

test_registered_but_missing_preparation_worktree_is_recreated() {
    local worktree
    to_define_columns
    worktree=$(prepare_worktree_of 68)
    rm -rf "$worktree"
    issues "68:To be defined"
    to_define_state "Il faudrait un bouton."
    "$TICK" > /dev/null
    [ -d "$worktree" ] || fail "worktree non recréé"
    assert_contains "$(stub_log)" "/deliver:prepare --auto #68 @$worktree" "lancement"
}

test_failed_move_posts_no_comment_and_keeps_the_mark() {
    local output
    to_define_columns
    set_prepare_mark 2026-11-30T12:00:00Z
    issues "68:To be defined"
    to_define_state "Il faudrait un bouton."
    stub_exit gh.project-item-edit 1
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "gh issue comment 68" "aucun commentaire sans déplacement"
    [ -e "$(prepare_mark_file)" ] || fail "repère perdu"
    assert_contains "$output" "passage en « Needs human » en échec" "compte rendu"
}

run_tests
