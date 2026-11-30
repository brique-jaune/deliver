#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

RUN="$BIN_DIR/deliver-run"

test_arguments_are_passed_to_the_command() {
    local output
    config_set '.commands.testUrls = "printf \"[%s]\" \"$0\" \"$@\""'
    output=$("$RUN" testUrls /a "b c" 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_eq "[deliver][/a][b c]" "$output" "arguments"
}

test_exit_code_is_forwarded() {
    config_set '.commands.verify = "exit 7"'
    "$RUN" verify > /dev/null 2>&1
    assert_eq "7" "$?" "code de sortie"
}

test_missing_optional_command_exits_78() {
    local output
    output=$("$RUN" e2e 2>&1)
    assert_eq "78" "$?" "code de sortie"
    assert_eq "commande e2e non configurée" "$output" "message"
}

test_command_runs_at_the_worktree_root() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    mkdir -p "$worktree/deep/er"
    config_set '.commands.stop = "pwd"'
    output=$(cd "$worktree/deep/er" && "$RUN" stop)
    assert_eq "$worktree" "$output" "racine du worktree"
    output=$("$RUN" stop)
    assert_eq "$SANDBOX/main" "$output" "racine du dépôt principal"
}

test_root_and_worktree_are_exported() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    mkdir -p "$worktree/deep"
    config_set '.commands.resume = "echo \"$DELIVER_ROOT|$DELIVER_WORKTREE\""'
    output=$(cd "$worktree/deep" && "$RUN" resume)
    assert_eq "$SANDBOX/main|$worktree" "$output" "dans un worktree"
    output=$("$RUN" resume)
    assert_eq "$SANDBOX/main|$SANDBOX/main" "$output" "dans le dépôt principal"
}

test_root_is_found_without_override() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    config_set '.commands.resume = "echo \"$DELIVER_ROOT\""'
    output=$(cd "$worktree" && env -u AUTO_DELIVER_ROOT "$RUN" resume)
    assert_eq "$SANDBOX/main" "$output" "racine du dépôt principal"
}

test_invalid_config_is_refused() {
    local output
    config_set 'del(.board)'
    output=$("$RUN" verify 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "board.owner" "erreur"
    assert_contains "$output" "Lance /deliver:setup pour configurer ce dépôt." "renvoi"
}

test_missing_name_shows_usage() {
    local output
    output=$("$RUN" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "usage" "usage"
}

run_tests
