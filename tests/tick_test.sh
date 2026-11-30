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
    output=$("$TICK")
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_eq "#68 en revue" "$output" "compte rendu"
}

test_in_review_worktree_reports_its_review_url() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    config_set '.commands.reviewUrl = "printf \"https://review.test/%s\\nignored\\n\" \"$(basename \"$1\")\"; echo \"review @$PWD\" >> \"$STUB_LOG\""'
    issues "68:In review"
    stub_output gh.pr-list MERGED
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

jira_transitions_to() {
    stub_output "curl.GET.rest-api-2-issue-$1-transitions" '{"transitions":[{"id":"21","to":{"name":"In progress"}},{"id":"41","to":{"name":"Needs human"}}]}'
}

test_github_assignee_limits_launches_only() {
    local worktree output
    config_set '.assignee = "octocat"'
    worktree=$(add_worktree deliver-70)
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 Ready)" "$(item_node 69 Ready)" "$(item_node 70 Ready)")"
    stub_output gh.api-graphql.2 "$(items_page "$(item_node 69 Ready)")"
    output=$("$TICK")
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:acme/widgets")" "lecture de tous les tickets"
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:acme/widgets assignee:octocat")" "filtre d'assignee"
    assert_contains "$output" "#69 lancée" "ticket de l'assignee"
    assert_not_contains "$output" "#68" "ticket d'un autre"
    assert_contains "$output" "#70 reprise" "livraison réassignée reprise"
}

test_jira_ready_ticket_is_launched() {
    local output
    jira_config
    jira_stub_issues PROJ-12=Ready OTHER-3=Ready
    jira_transitions_to PROJ-12
    output=$("$TICK")
    assert_contains "$(stub_log)" "https://acme.atlassian.net/rest/agile/1.0/board/12/issue" "lecture du board"
    assert_contains "$(stub_log)" '--data-urlencode jql=project = "PROJ" AND status in ("Ready", "In progress", "Needs human", "In review") --data-urlencode fields=status' "JQL"
    assert_contains "$(stub_log)" "claude --bg -w deliver-PROJ-12 -n deliver PROJ-12 --permission-mode auto --remote-control deliver PROJ-12 /deliver:manual --auto PROJ-12 @$SANDBOX/main" "lancement"
    assert_contains "$(stub_log)" 'stdin curl {"transition":{"id":"21"}}' "colonne en cours"
    assert_contains "$output" "PROJ-12 lancée" "compte rendu"
    assert_not_contains "$output" "OTHER-3" "autre projet ignoré"
    assert_not_contains "$(stub_log)" "gh " "aucun appel à gh"
}

test_jira_assignee_filters_the_board() {
    jira_config
    config_set '.assignee = "@me"'
    jira_stub_issues
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" 'AND status in ("Ready", "In progress", "Needs human", "In review") --data-urlencode' "lecture de tous les tickets"
    assert_contains "$(stub_log)" 'AND status in ("Ready", "In progress", "Needs human", "In review") AND assignee = currentUser() --data-urlencode' "moi"
    : > "$STUB_LOG"
    config_set '.assignee = "5b10ac8d82e05b22cc7d4ef5"'
    "$TICK" > /dev/null
    assert_contains "$(stub_log)" 'AND assignee = "5b10ac8d82e05b22cc7d4ef5" --data-urlencode' "une personne"
}

test_jira_assignee_limits_launches_only() {
    local worktree output
    jira_config
    config_set '.assignee = "@me"'
    worktree=$(add_worktree deliver-PROJ-3)
    stub_output curl.GET.rest-agile-1.0-board-12-issue.1 "$(jira_issues_page PROJ-1=Ready PROJ-2=Ready "PROJ-3=Ready" "PROJ-4=In review")"
    stub_output curl.GET.rest-agile-1.0-board-12-issue.2 "$(jira_issues_page PROJ-2=Ready)"
    jira_transitions_to PROJ-2
    jira_transitions_to PROJ-3
    output=$("$TICK")
    assert_contains "$output" "PROJ-2 lancée" "ticket de l'assignee"
    assert_not_contains "$output" "PROJ-1" "ticket d'un autre"
    assert_contains "$output" "PROJ-3 reprise" "livraison réassignée reprise"
}

test_jira_tickets_are_taken_in_number_order() {
    local output
    jira_config
    config_set '.loop.maxParallel = 1'
    jira_stub_issues PROJ-10=Ready PROJ-9=Ready
    jira_transitions_to PROJ-9
    output=$("$TICK")
    assert_contains "$output" "PROJ-9 lancée" "plus petit numéro"
    assert_contains "$output" "PROJ-10 en attente (plafond)" "suivant"
}

test_jira_board_pages_are_all_read() {
    local output
    jira_config
    stub_output curl.GET.rest-agile-1.0-board-12-issue.1 '{"startAt":0,"maxResults":1,"total":2,"issues":[{"key":"PROJ-1","fields":{"status":{"name":"Needs human"}}}]}'
    stub_output curl.GET.rest-agile-1.0-board-12-issue.2 '{"startAt":1,"maxResults":1,"total":2,"issues":[{"key":"PROJ-2","fields":{"status":{"name":"Ready"}}}]}'
    jira_transitions_to PROJ-2
    output=$("$TICK")
    assert_contains "$(stub_log)" "--data-urlencode startAt=1" "deuxième page"
    assert_contains "$output" "PROJ-2 lancée" "ticket de la deuxième page"
}

test_jira_running_session_is_matched_by_worktree_and_name() {
    local worktree output
    jira_config
    worktree=$(add_worktree deliver-PROJ-12)
    jira_stub_issues "PROJ-12=In progress" "PROJ-13=In progress"
    sessions "$(session a1 "$worktree" background busy working)" '{"pid":2,"id":"b2","cwd":"/elsewhere","kind":"interactive","name":"deliver PROJ-13","status":"idle","state":""}'
    transcript_aged a1 2
    output=$("$TICK")
    assert_contains "$output" "PROJ-12 en cours (session a1)" "par le worktree"
    assert_contains "$output" "PROJ-13 en cours (session b2)" "par le nom"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

test_jira_unrelated_session_names_are_not_deliveries() {
    local output
    jira_config
    config_set '.loop.maxParallel = 1'
    jira_stub_issues PROJ-12=Ready
    jira_transitions_to PROJ-12
    sessions '{"pid":2,"id":"b2","cwd":"/elsewhere","kind":"background","name":"deliver docs","status":"idle","state":"done"}' '{"pid":3,"id":"c3","cwd":"/elsewhere","kind":"interactive","name":"deliver #68","status":"idle","state":""}'
    output=$("$TICK")
    assert_contains "$output" "PROJ-12 lancée" "plafond libre"
    assert_not_contains "$(stub_log)" "claude stop" "aucune session arrêtée"
}

test_jira_stalled_session_is_stopped_with_a_comment() {
    local worktree output
    jira_config
    worktree=$(add_worktree deliver-PROJ-12)
    jira_stub_issues "PROJ-12=In progress"
    jira_transitions_to PROJ-12
    sessions "$(session a1 "$worktree" background idle waiting)"
    transcript_aged a1 50
    output=$("$TICK")
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_contains "$(stub_log)" 'stdin curl {"transition":{"id":"41"}}' "colonne besoin d'un humain"
    assert_contains "$(stub_log)" "https://acme.atlassian.net/rest/api/2/issue/PROJ-12/comment" "commentaire"
    assert_contains "$(stub_log)" '"properties":[{"key":"deliver","value":{"marker":"stalled"}}]}' "marqueur"
    assert_contains "$output" "PROJ-12 bloquée depuis 45 min : arrêtée, Needs human" "compte rendu"
}

test_jira_in_review_worktree_reports_its_review_url() {
    local worktree output
    jira_config
    worktree=$(add_worktree deliver-PROJ-12)
    config_set '.commands.reviewUrl = "echo https://review.test/$(basename \"$1\")"'
    jira_stub_issues "PROJ-12=In review"
    output=$("$TICK")
    assert_contains "$output" "PROJ-12 en revue, à tester sur https://review.test/deliver-PROJ-12" "compte rendu"
}

test_jira_unreadable_board_aborts() {
    local output
    jira_config
    stub_exit curl.GET.rest-agile-1.0-board-12-issue 22
    output=$("$TICK" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "lecture du board 12 du projet JIRA PROJ en échec" "message"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
}

run_tests
