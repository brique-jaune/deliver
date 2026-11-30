#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

CONFIG_BIN="$BIN_DIR/deliver-config"
HINT="Lance /deliver:setup pour configurer ce dépôt."

assert_invalid() {
    local output
    write_config
    config_set "$1"
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "1" "$?" "code de sortie pour $1"
    assert_contains "$output" "$2" "erreur pour $1"
    assert_eq "$HINT" "$(tail -n 1 <<< "$output")" "renvoi pour $1"
}

test_valid_config_passes() {
    local output
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "configuration valide : $CONFIG" "compte rendu"
}

test_full_config_passes() {
    config_set '.board.statusField = "Étape" | .loop = {interval: "1h", maxParallel: 3, stallMinutes: 30} | .commands += {worktreeSetup: "make setup", resume: "make start", stop: "make stop", e2e: "make e2e", testUrls: "echo url", reviewUrl: "echo url", custom: "echo"} | .conventions = ["AGENTS.md", "docs/"] | .taskWorktreeLinks = ["node_modules"] | .branchPrefixes = ["feat", "fix"] | .language = "fr"'
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "0" "$?" "code de sortie"
}

test_each_invalid_value_is_reported() {
    assert_invalid '.board.owner = ""' "board.owner"
    assert_invalid 'del(.board.owner)' "board.owner"
    assert_invalid '.board.number = 0' "board.number"
    assert_invalid '.board.number = "7"' "board.number"
    assert_invalid '.board.number = 1.5' "board.number"
    assert_invalid '.board.statusField = ""' "board.statusField"
    assert_invalid '.board = "acme"' "board.owner"
    assert_invalid 'del(.statuses.ready)' "statuses.ready"
    assert_invalid '.statuses.inProgress = ""' "statuses.inProgress"
    assert_invalid '.statuses.needsHuman = 3' "statuses.needsHuman"
    assert_invalid 'del(.statuses)' "statuses.done"
    assert_invalid '.statuses.inReview = "Ready"' "statuses : les cinq colonnes doivent être distinctes"
    assert_invalid '.loop.interval = "5 minutes"' "loop.interval"
    assert_invalid '.loop.interval = "m5"' "loop.interval"
    assert_invalid '.loop.maxParallel = 0' "loop.maxParallel"
    assert_invalid '.loop.stallMinutes = -1' "loop.stallMinutes"
    assert_invalid '.loop.stallMinutes = "45"' "loop.stallMinutes"
    assert_invalid 'del(.commands.verify)' "commands.verify"
    assert_invalid '.commands.verify = ""' "commands.verify"
    assert_invalid 'del(.commands)' "commands.verify"
    assert_invalid '.commands = []' "commands : objet attendu"
    assert_invalid '.commands.teardown = 1' "commands.teardown : chaîne attendue"
    assert_invalid '.commands.reviewUrl = null' "commands.reviewUrl : chaîne attendue"
    assert_invalid '.conventions = "CLAUDE.md"' "conventions"
    assert_invalid '.taskWorktreeLinks = [1]' "taskWorktreeLinks"
    assert_invalid '.branchPrefixes = {}' "branchPrefixes"
    assert_invalid '.language = 1' "language"
}

test_tracker_defaults_to_github() {
    assert_eq "github" "$("$CONFIG_BIN" get .tracker)" "tracker"
}

test_jira_config_passes() {
    local output
    jira_config
    config_set '.assignee = "5b10:ac8d 82e0"'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "0" "$?" "code de sortie : $output"
    assert_eq "jira" "$("$CONFIG_BIN" get .tracker)" "tracker"
}

test_github_assignee_passes() {
    config_set '.assignee = "octocat"'
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "0" "$?" "code de sortie"
}

test_each_invalid_tracker_value_is_reported() {
    assert_invalid '.tracker = "gitlab"' "tracker : github ou jira attendu"
    assert_invalid '.assignee = ""' "assignee"
    assert_invalid '.assignee = 3' "assignee"
    assert_invalid '.assignee = "a\"b"' "assignee"
    assert_invalid '.assignee = "Jane Doe"' "assignee : login GitHub ou @me attendu"
    assert_invalid '.tracker = "jira" | .board = {site: "https://acme.atlassian.net", project: "PROJ", number: 12} | .assignee = "a\"b"' "assignee"
    assert_invalid '.tracker = "jira" | .board = {project: "PROJ", number: 12}' "board.site"
    assert_invalid '.tracker = "jira" | .board = {site: "acme.atlassian.net", project: "PROJ", number: 12}' "board.site"
    assert_invalid '.tracker = "jira" | .board = {site: "https://acme.atlassian.net/", project: "PROJ", number: 12}' "board.site"
    assert_invalid '.tracker = "jira" | .board = {site: "https://acme.atlassian.net", number: 12}' "board.project"
    assert_invalid '.tracker = "jira" | .board = {site: "https://acme.atlassian.net", project: "proj", number: 12}' "board.project"
    assert_invalid '.tracker = "jira" | .board = {site: "https://acme.atlassian.net", project: "PROJ"}' "board.number"
}

test_jira_board_needs_no_owner() {
    local output
    jira_config
    output=$("$CONFIG_BIN" check 2>&1)
    assert_not_contains "$output" "board.owner" "propriétaire"
}

test_every_error_has_its_own_line() {
    local output
    config_set '.board.owner = "" | .loop.maxParallel = 0 | del(.commands.verify)'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "4" "$(wc -l <<< "$output" | tr -d ' ')" "trois erreurs et le renvoi"
    assert_contains "$(sed -n 1p <<< "$output")" "board.owner" "première"
    assert_contains "$(sed -n 2p <<< "$output")" "loop.maxParallel" "deuxième"
    assert_contains "$(sed -n 3p <<< "$output")" "commands.verify" "troisième"
}

test_errors_go_to_stderr() {
    local output
    config_set '.board.owner = ""'
    output=$("$CONFIG_BIN" check 2>/dev/null)
    assert_eq "" "$output" "sortie standard"
}

test_missing_file_points_to_setup() {
    local output
    rm "$CONFIG"
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "configuration absente : $CONFIG" "message"
    assert_eq "$HINT" "$(tail -n 1 <<< "$output")" "renvoi"
}

test_unreadable_json_points_to_setup() {
    local content output
    for content in '{"board":' '[]' '"text"' '{} {}' ''; do
        printf '%s' "$content" > "$CONFIG"
        output=$("$CONFIG_BIN" check 2>&1)
        assert_eq "1" "$?" "code de sortie pour « $content »"
        assert_contains "$output" "configuration illisible" "message pour « $content »"
        assert_eq "$HINT" "$(tail -n 1 <<< "$output")" "renvoi pour « $content »"
    done
}

test_defaults_fill_missing_keys() {
    assert_eq "Status" "$("$CONFIG_BIN" get .board.statusField)" "statusField"
    assert_eq "5m" "$("$CONFIG_BIN" get .loop.interval)" "interval"
    assert_eq "2" "$("$CONFIG_BIN" get .loop.maxParallel)" "maxParallel"
    assert_eq "45" "$("$CONFIG_BIN" get .loop.stallMinutes)" "stallMinutes"
    assert_eq "fr" "$("$CONFIG_BIN" get .language)" "language"
    assert_eq "[]" "$("$CONFIG_BIN" get '.conventions | tojson')" "conventions"
    assert_eq "[]" "$("$CONFIG_BIN" get '.taskWorktreeLinks | tojson')" "taskWorktreeLinks"
    assert_eq '["feat","fix","chore","docs","refactor"]' "$("$CONFIG_BIN" get '.branchPrefixes | tojson')" "branchPrefixes"
}

test_double_quotes_in_board_names_are_refused() {
    assert_invalid '.board.statusField = "Mon \"statut\""' "board.statusField"
    assert_invalid '.statuses.done = "Fini \"pour de bon\""' "statuses.done"
    assert_invalid '.statuses.ready = "\"Ready\""' "statuses.ready"
}

test_percent_in_column_names_is_accepted() {
    config_set '.statuses.done = "100%done" | .board.statusField = "État %s"'
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "0" "$?" "code de sortie"
}

test_partial_loop_keeps_other_defaults() {
    config_set '.loop = {maxParallel: 4}'
    assert_eq "4" "$("$CONFIG_BIN" get .loop.maxParallel)" "valeur donnée"
    assert_eq "5m" "$("$CONFIG_BIN" get .loop.interval)" "interval"
    assert_eq "45" "$("$CONFIG_BIN" get .loop.stallMinutes)" "stallMinutes"
}

test_get_prints_raw_values() {
    assert_eq "acme" "$("$CONFIG_BIN" get .board.owner)" "chaîne brute"
    assert_eq "true" "$("$CONFIG_BIN" get .commands.verify)" "commande"
}

test_get_refuses_an_invalid_config() {
    local output
    config_set '.board.owner = ""'
    output=$("$CONFIG_BIN" get .board.number 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "$HINT" "renvoi"
}

test_path_prefers_the_worktree_config() {
    local worktree
    worktree=$(add_worktree deliver-68)
    assert_eq "$CONFIG" "$(cd "$worktree" && "$CONFIG_BIN" path)" "repli sur le dépôt principal"
    mkdir -p "$worktree/.claude"
    cp "$CONFIG" "$worktree/.claude/deliver.json"
    assert_eq "$worktree/.claude/deliver.json" "$(cd "$worktree" && "$CONFIG_BIN" path)" "configuration du worktree"
    assert_eq "$CONFIG" "$("$CONFIG_BIN" path)" "dépôt principal"
}

test_worktree_config_is_the_one_read() {
    local worktree
    worktree=$(add_worktree deliver-68)
    mkdir -p "$worktree/.claude"
    jq '.board.owner = "globex"' "$CONFIG" > "$worktree/.claude/deliver.json"
    assert_eq "globex" "$(cd "$worktree" && "$CONFIG_BIN" get .board.owner)" "worktree"
    assert_eq "acme" "$("$CONFIG_BIN" get .board.owner)" "dépôt principal"
}

test_environment_variable_imposes_the_file() {
    jq '.board.owner = "initech"' "$CONFIG" > "$SANDBOX/other.json"
    assert_eq "$SANDBOX/other.json" "$(DELIVER_CONFIG="$SANDBOX/other.json" "$CONFIG_BIN" path)" "chemin"
    assert_eq "initech" "$(DELIVER_CONFIG="$SANDBOX/other.json" "$CONFIG_BIN" get .board.owner)" "valeur"
}

test_unknown_subcommand_shows_usage() {
    local output
    output=$("$CONFIG_BIN" frobnicate 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "usage" "usage"
}

run_tests
