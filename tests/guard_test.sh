#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

GUARD="$PLUGIN_DIR/hooks/guard.sh"

guard() {
    jq -n --arg command "$2" --arg cwd "$1" '{tool_name: "Bash", tool_input: {command: $command}, cwd: $cwd}' | "$GUARD"
}

delivery_worktree() {
    local worktree
    worktree=$(add_worktree deliver-68)
    mkdir -p "$worktree/sub"
    echo "$worktree"
}

assert_blocked() {
    local output
    output=$(guard "$1" "$2" 2>&1)
    assert_eq "2" "$?" "« $2 » bloqué"
    [ -z "${3:-}" ] || assert_contains "$output" "$3" "message de « $2 »"
}

assert_allowed() {
    guard "$1" "$2" > /dev/null 2>&1
    assert_eq "0" "$?" "« $2 » permis"
}

destructive=("git push --force" "git push origin -f" "git push origin +feat/x" "git push --force-with-lease"
    "git reset --hard" "git -C . reset --hard origin/main" "git clean -fdx" "gh pr merge 12" "git push origin --delete main")

test_main_repository_is_not_guarded() {
    local command
    for command in "${destructive[@]}"; do
        assert_allowed "$SANDBOX/main" "$command"
    done
}

test_other_worktrees_are_not_guarded() {
    local worktree command
    worktree=$(add_worktree feat-something)
    for command in "${destructive[@]}"; do
        assert_allowed "$worktree" "$command"
    done
}

test_repository_nested_in_a_delivery_worktree_is_not_guarded() {
    local worktree nested
    worktree=$(delivery_worktree)
    nested="$worktree/.claude/worktrees/plugin"
    mkdir -p "$nested"
    git init -q "$nested"
    assert_allowed "$nested" "git push --force"
}

test_outside_any_repository_nothing_is_blocked() {
    mkdir -p "$SANDBOX/plain"
    assert_allowed "$SANDBOX/plain" "git push --force"
    assert_allowed "$SANDBOX/absent" "gh pr merge 12"
}

test_destructive_git_and_merge_are_blocked() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "${destructive[@]}"; do
        assert_blocked "$worktree" "$command"
    done
    assert_blocked "$worktree/sub" "cd .. && git push --force" "--force"
    assert_blocked "$worktree" "gh pr merge 12" "fusion"
}

test_ordinary_commands_are_allowed() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "git push -u origin feat/x" "git commit -m 'fix: reset hard edge case'" "gh pr create --base main" "git status" "git clean -n"; do
        assert_allowed "$worktree" "$command"
    done
}

run_tests
