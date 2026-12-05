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

transcript_aged() {
    mkdir -p "$AUTO_DELIVER_PROJECTS_DIR/some-project"
    touch -d "$2 minutes ago" "$AUTO_DELIVER_PROJECTS_DIR/some-project/$1-full.jsonl"
}

test_new_issue_is_launched() {
    local output
    issues 68
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude --bg -w deliver-68 -n deliver #68 --permission-mode auto --remote-control deliver #68 /deliver:manual --auto #68 @$SANDBOX/main" "lancement"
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
    config_set '.loop = {interval: "10m", maxParallel: 1, stallMinutes: 30}'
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
    config_set '.loop.maxParallel = 1'
    printf '%s\n' '{"loop": {"maxParallel": 2}}' > "$SANDBOX/main/.claude/deliver.local.json"
    issues 68 69 70
    output=$("$TICK")
    assert_contains "$output" "#68 lancée" "68"
    assert_contains "$output" "#69 lancée" "69"
    assert_contains "$output" "#70 en attente (plafond)" "70"
}

test_invalid_config_aborts_before_anything() {
    local output
    config_set 'del(.statuses.done)'
    issues 68
    output=$("$TICK" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "statuses.done" "erreur"
    assert_contains "$output" "Lance /deliver:setup pour configurer ce dépôt." "renvoi"
    assert_eq "" "$(stub_log)" "aucun appel"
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
    assert_contains "$(stub_log)" "claude --bg -n deliver #68 --permission-mode auto --remote-control deliver #68 /deliver:manual --auto #68 @$worktree" "reprise"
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
    assert_contains "$(stub_log)" "claude --bg -n deliver #68 --permission-mode auto --remote-control deliver #68 /deliver:manual --auto #68 @$worktree" "reprise"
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
    assert_eq "#68 en revue" "$output" "compte rendu"
}

test_in_review_worktree_reports_its_review_url() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    config_set '.commands.reviewUrl = "printf \"https://review.test/%s\\nignored\\n\" \"$(basename \"$1\")\"; echo \"review @$PWD\" >> \"$STUB_LOG\""'
    issues "68:In review"
    no_open_pr
    output=$("$TICK")
    assert_eq "#68 en revue, à tester sur https://review.test/deliver-68" "$output" "compte rendu"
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
    assert_eq "#68 en revue" "$output" "compte rendu"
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
    config_set '.loop.maxParallel = 5'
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
    assert_eq "#68 en revue, à tester sur https://main.test" "$output" "configuration du dépôt principal"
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
    assert_not_contains "$(stub_log)" "deliver #70" "70 non lancée"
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
    assert_contains "$(stub_log)" "claude --bg --resume a1-full -n deliver #68 --permission-mode auto --remote-control deliver #68 /deliver:manual --auto #68 @$worktree" "reprise de la conversation"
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
    assert_contains "$(stub_log)" "claude --bg --resume a1-full -n deliver #68 --permission-mode auto --remote-control deliver #68 /deliver:manual --auto #68 @$worktree" "reprise de la conversation"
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
    assert_contains "$(stub_log)" "claude --bg -n deliver #68 --permission-mode auto --remote-control deliver #68 /deliver:manual --auto #68 @$worktree" "nouvelle session"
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
    assert_contains "$output" "passage déjà en cours" "compte rendu"
    assert_not_contains "$(stub_log)" "gh " "aucun appel à gh"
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
    assert_contains "$output" "[essai] #68 lancée" "compte rendu"
    assert_contains "$output" "[essai] #70 bloquée" "compte rendu bloquée"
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
    assert_contains "$(stub_log)" "claude --bg --resume a1-full -n deliver #68" "reprise de la bonne conversation"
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
    assert_contains "$(stub_log)" "claude --bg -n deliver #68 --permission-mode auto --remote-control deliver #68 /deliver:manual --auto #68 @$worktree" "reprise dans le worktree"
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
    assert_eq "#68 en revue" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune relance"
}

test_review_ignores_delivery_outsiders_and_bare_approvals() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    open_pr MERGEABLE "$(comment NONE 12:00 "spam")" "$(review OWNER 12:00 APPROVED)","$(review MEMBER 12:00 DISMISSED "vieux")","$(review CONTRIBUTOR 12:00 COMMENTED "avis externe")"
    issue_comments "$(comment OWNER 12:00 "<!-- deliver:progress -->\\nsuivi")","$(comment OWNER 12:05 "<!-- deliver:stalled -->\\nbloquée")"
    output=$("$TICK")
    assert_eq "#68 en revue" "$output" "compte rendu"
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
    config_set '.loop.maxParallel = 1'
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
    assert_eq "#68 en revue" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "gh pr list" "PR non lue"
    assert_not_contains "$(stub_log)" "claude --bg" "aucune relance"
}

test_review_without_open_pr_is_only_reported() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    no_open_pr
    output=$("$TICK")
    assert_eq "#68 en revue" "$output" "compte rendu"
    assert_not_contains "$(stub_log)" "gh issue view 68 --json comments" "issue non lue"
}

test_review_read_failure_is_reported() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In review"
    stub_exit gh.pr-list 1
    output=$("$TICK")
    assert_eq "#68 en revue ; lecture de la PR en échec, conflits et commentaires non surveillés" "$output" "compte rendu"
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
    config_set '.loop.maxParallel = 1'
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
    config_set '.loop.maxParallel = 1'
    memory_note
    issues 68
    sessions
    output=$("$TICK")
    assert_contains "$output" "mémoire : tri lancé" "tri d'abord"
    assert_contains "$output" "#68 en attente (plafond)" "livraison au passage suivant"
}

test_running_memory_tidy_takes_a_place() {
    local output
    config_set '.loop.maxParallel = 1'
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
    assert_contains "$output" "[essai] mémoire : tri lancé" "compte rendu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    "$BIN_DIR/deliver-memory" due
    assert_eq "0" "$?" "toujours dû"
}

run_tests
