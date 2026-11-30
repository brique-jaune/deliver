#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

CLEAN="$BIN_DIR/deliver-clean"

assert_removed() {
    [ -d "$1" ] && fail "worktree $1 encore présent"
    git -C "$SANDBOX/main" rev-parse --verify --quiet "$2" > /dev/null && fail "branche $2 encore présente"
    return 0
}

assert_kept() {
    [ -d "$1" ] || fail "worktree $1 supprimé"
}

done_issues() {
    stub_items "${DONE_COLUMN:-Done}" "$@"
}

test_done_issue_worktree_is_removed() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    done_issues 12 68
    output=$("$CLEAN")
    assert_contains "$(stub_log)" "$(items_call 'is:issue repo:acme/widgets "Status":"Done"')" "requête"
    assert_contains "$(stub_log)" "teardown $worktree @$worktree" "teardown dans le worktree"
    assert_contains "$output" "supprimé deliver-68 (issue en « Done »)" "compte rendu"
    assert_removed "$worktree" worktree-deliver-68
}

test_done_column_comes_from_config() {
    local worktree output
    custom_columns
    config_set '.statuses.done = "Livré en prod"'
    worktree=$(add_worktree deliver-68)
    DONE_COLUMN="Livré en prod" done_issues 68
    output=$("$CLEAN")
    assert_contains "$(stub_log)" "$(items_call 'is:issue repo:acme/widgets "Étape":"Livré en prod"' Étape)" "requête"
    assert_contains "$output" "supprimé deliver-68 (issue en « Livré en prod »)" "compte rendu"
    assert_removed "$worktree" worktree-deliver-68
}

test_done_column_with_percent_is_queried_verbatim() {
    local worktree output
    config_set '.statuses.done = "100%done"'
    worktree=$(add_worktree deliver-68)
    DONE_COLUMN="100%done" done_issues 68
    output=$("$CLEAN")
    assert_contains "$(stub_log)" "$(items_call 'is:issue repo:acme/widgets "Status":"100%done"')" "requête"
    assert_contains "$output" "supprimé deliver-68 (issue en « 100%done »)" "compte rendu"
    assert_removed "$worktree" worktree-deliver-68
}

test_done_items_of_another_column_are_kept() {
    local worktree
    worktree=$(add_worktree deliver-68)
    DONE_COLUMN="In review" done_issues 68
    "$CLEAN"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    assert_kept "$worktree"
}

test_teardown_failure_keeps_the_worktree() {
    local worktree output
    config_set '.commands.teardown = "echo étape 1 >&2; echo; echo \"volume occupé\" >&2; echo >&2; exit 1"'
    worktree=$(add_worktree deliver-68)
    done_issues 68
    output=$("$CLEAN")
    assert_contains "$output" "gardé deliver-68 : teardown en échec (volume occupé)" "compte rendu"
    assert_not_contains "$output" "supprimé" "aucune suppression"
    assert_kept "$worktree"
    git -C "$SANDBOX/main" rev-parse --verify --quiet worktree-deliver-68 > /dev/null || fail "branche supprimée"
}

test_silent_teardown_failure_gives_no_reason() {
    local worktree output
    config_set '.commands.teardown = "exit 1"'
    worktree=$(add_worktree deliver-68)
    done_issues 68
    output=$("$CLEAN")
    assert_eq "gardé deliver-68 : teardown en échec" "$output" "compte rendu"
}

test_teardown_exiting_3_keeps_the_worktree() {
    local worktree output
    config_set '.commands.teardown = "exit 3"'
    worktree=$(add_worktree deliver-68)
    done_issues 68
    output=$("$CLEAN")
    assert_contains "$output" "gardé deliver-68 : teardown en échec" "compte rendu"
    assert_kept "$worktree"
}

test_teardown_uses_the_main_repository_config() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    mkdir -p "$worktree/.claude"
    jq '.commands.teardown = "echo branch-teardown >> \"$STUB_LOG\""' "$CONFIG" > "$worktree/.claude/deliver.json"
    done_issues 68
    output=$("$CLEAN")
    assert_contains "$(stub_log)" "teardown $worktree @$worktree" "teardown du dépôt principal"
    assert_not_contains "$(stub_log)" "branch-teardown" "teardown de la branche ignoré"
    assert_contains "$output" "supprimé deliver-68" "compte rendu"
}

test_missing_teardown_still_removes() {
    local worktree output
    config_set 'del(.commands.teardown)'
    worktree=$(add_worktree deliver-68)
    done_issues 68
    output=$("$CLEAN")
    assert_contains "$output" "supprimé deliver-68 (issue en « Done »)" "compte rendu"
    assert_removed "$worktree" worktree-deliver-68
}

test_teardown_receives_the_worktree_and_its_environment() {
    local worktree
    config_set '.commands.teardown = "echo \"env $1 $DELIVER_ROOT $DELIVER_WORKTREE\" >> \"$STUB_LOG\""'
    worktree=$(add_worktree deliver-68)
    done_issues 68
    "$CLEAN" > /dev/null
    assert_contains "$(stub_log)" "env $worktree $SANDBOX/main $worktree" "arguments et environnement"
}

test_invalid_config_removes_nothing() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    done_issues 68
    config_set '.board.number = "sept"'
    output=$("$CLEAN" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "board.number" "erreur"
    assert_contains "$output" "Lance /deliver:setup pour configurer ce dépôt." "renvoi"
    assert_kept "$worktree"
}

test_orphan_directory_is_reported_and_kept() {
    local orphan output
    orphan="$SANDBOX/main/.claude/worktrees/deliver-79"
    mkdir -p "$orphan"
    output=$("$CLEAN")
    assert_contains "$output" "orphelin deliver-79 : à supprimer à la main" "compte rendu"
    assert_not_contains "$(stub_log)" "teardown" "aucun teardown"
    [ -d "$orphan" ] || fail "orphelin supprimé"
}

test_registered_worktree_is_not_reported_as_orphan() {
    local output
    add_worktree deliver-68 > /dev/null
    done_issues 12
    output=$("$CLEAN")
    assert_not_contains "$output" "orphelin" "aucun orphelin"
}

test_in_review_worktree_with_merged_pr_is_kept() {
    local worktree
    worktree=$(add_worktree deliver-68)
    done_issues 12
    stub_output gh.pr-list MERGED
    stub_output gh.issue-view-68 CLOSED
    "$CLEAN"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    assert_kept "$worktree"
}

test_done_lookup_failure_removes_nothing() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    stub_repo
    stub_exit gh.api-graphql 1
    output=$("$CLEAN" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "gh auth refresh -s project" "piste"
    assert_not_contains "$(stub_log)" "teardown" "aucun teardown"
    assert_kept "$worktree"
}

test_topic_worktree_with_merged_pr_is_removed() {
    local worktree output
    worktree=$(add_worktree deliver-auth-fix)
    stub_output gh.pr-list MERGED
    output=$("$CLEAN")
    assert_not_contains "$(stub_log)" "gh api graphql" "aucune lecture du projet"
    assert_contains "$output" "supprimé deliver-auth-fix (PR fusionnée)" "compte rendu"
    assert_removed "$worktree" worktree-deliver-auth-fix
}

test_topic_worktree_with_closed_pr_is_removed() {
    local worktree output
    worktree=$(add_worktree deliver-auth-fix)
    stub_output gh.pr-list CLOSED
    output=$("$CLEAN")
    assert_contains "$output" "supprimé deliver-auth-fix (PR fermée)" "compte rendu"
    assert_removed "$worktree" worktree-deliver-auth-fix
}

test_dirty_worktree_is_kept() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    echo travail > "$worktree/notes.txt"
    done_issues 68
    output=$("$CLEAN")
    assert_contains "$output" "changements non commités" "compte rendu"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    assert_kept "$worktree"
}

test_worktree_with_session_is_kept() {
    local worktree
    worktree=$(add_worktree deliver-68)
    done_issues 68
    stub_output claude.agents "[{\"pid\":1,\"cwd\":\"$worktree\",\"kind\":\"background\",\"sessionId\":\"s1\",\"status\":\"idle\"}]"
    "$CLEAN"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    assert_kept "$worktree"
}

test_topic_worktree_without_pr_is_kept() {
    local worktree
    worktree=$(add_worktree deliver-auth-fix)
    "$CLEAN"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    assert_kept "$worktree"
}

test_other_worktrees_are_ignored() {
    local worktree
    worktree=$(add_worktree feat-something)
    stub_output gh.pr-list MERGED
    "$CLEAN"
    assert_kept "$worktree"
}

test_unexpected_agents_shape_aborts() {
    local worktree
    worktree=$(add_worktree deliver-68)
    done_issues 68
    stub_output claude.agents '{"agents":[]}'
    "$CLEAN" 2>&1
    assert_eq "1" "$?" "code de sortie"
    assert_not_contains "$(stub_log)" "teardown" "aucun teardown"
    assert_kept "$worktree"
}

test_session_without_cwd_is_tolerated() {
    local worktree
    worktree=$(add_worktree deliver-68)
    done_issues 68
    stub_output claude.agents "[{\"kind\":\"interactive\"},{\"cwd\":\"$worktree\",\"kind\":\"interactive\"}]"
    "$CLEAN"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    assert_kept "$worktree"
}

test_unpushed_commits_are_kept() {
    local worktree output
    worktree=$(add_worktree deliver-68 fix/board-timeout)
    echo change > "$worktree/change.txt"
    git -C "$worktree" add change.txt
    git -C "$worktree" -c user.email=t@t.test -c user.name=T commit -q -m change
    done_issues 68
    stub_output gh.pr-list MERGED
    output=$("$CLEAN")
    assert_contains "$output" "commits non poussés" "compte rendu"
    assert_not_contains "$(stub_log)" "teardown" "worktree gardé"
    assert_kept "$worktree"
}

test_unpushed_commits_matching_the_pr_are_removed() {
    local worktree head
    worktree=$(add_worktree deliver-68 fix/board-timeout)
    echo change > "$worktree/change.txt"
    git -C "$worktree" add change.txt
    git -C "$worktree" -c user.email=t@t.test -c user.name=T commit -q -m change
    head=$(git -C "$worktree" rev-parse HEAD)
    done_issues 68
    stub_output gh.pr-list "OPEN $head"
    "$CLEAN"
    assert_removed "$worktree" fix/board-timeout
}

test_locked_worktree_is_removed() {
    local worktree
    worktree=$(add_worktree deliver-68)
    git -C "$SANDBOX/main" worktree lock "$worktree"
    done_issues 68
    "$CLEAN"
    assert_removed "$worktree" worktree-deliver-68
}

test_standalone_clean_waits_for_no_tick() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    done_issues 68
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$("$CLEAN")
    exec 8>&-
    assert_contains "$output" "passage déjà en cours" "compte rendu"
    assert_not_contains "$(stub_log)" "teardown" "aucun teardown"
    assert_kept "$worktree"
}

test_jira_done_ticket_worktree_is_removed() {
    local worktree kept output
    jira_config
    config_set '.assignee = "@me"'
    worktree=$(add_worktree deliver-PROJ-12)
    kept=$(add_worktree deliver-PROJ-13)
    jira_stub_issues PROJ-12=Done "PROJ-13=In review"
    output=$("$CLEAN")
    assert_contains "$(stub_log)" '--data-urlencode jql=project = "PROJ" AND status = "Done" --data-urlencode' "requête sans filtre d'assignee"
    assert_not_contains "$(stub_log)" "currentUser" "aucun filtre d'assignee"
    assert_contains "$output" "supprimé deliver-PROJ-12 (issue en « Done »)" "compte rendu"
    assert_removed "$worktree" worktree-deliver-PROJ-12
    assert_kept "$kept"
}

test_jira_worktree_of_another_project_waits_for_its_pr() {
    local worktree output
    jira_config
    worktree=$(add_worktree deliver-OTHER-3)
    jira_stub_issues OTHER-3=Done
    output=$("$CLEAN")
    assert_not_contains "$output" "supprimé" "gardé"
    assert_kept "$worktree"
}

test_jira_unreadable_board_interrupts_the_cleanup() {
    local worktree output
    jira_config
    worktree=$(add_worktree deliver-PROJ-12)
    stub_exit curl.GET.rest-agile-1.0-board-12-issue 22
    output=$("$CLEAN" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "ménage interrompu : lecture des issues « Done » du board 12 du projet JIRA PROJ en échec" "message"
    assert_kept "$worktree"
}

run_tests
