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
    config_set '.board.statusField = "Étape" | .loop = {interval: "1h", maxParallel: 3, stallMinutes: 30} | .memory = {tidyDays: 14} | .commands += {worktreeSetup: "make setup", resume: "make start", stop: "make stop", e2e: "make e2e", testUrls: "echo url", reviewUrl: "echo url", custom: "echo"} | .conventions = ["AGENTS.md", "docs/"] | .taskWorktreeLinks = ["node_modules"] | .branchPrefixes = ["feat", "fix"] | .language = "fr"'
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
    assert_invalid '.memory = 7' "memory : objet attendu"
    assert_invalid '.memory.tidyDays = 0' "memory.tidyDays"
    assert_invalid '.memory.tidyDays = "7"' "memory.tidyDays"
    assert_invalid '.memory.tidyDays = 3651' "memory.tidyDays : entier de 1 à 3650 attendu"
    assert_invalid '.memory.tidyDays = false' "memory.tidyDays : entier de 1 à 3650 attendu"
    printf '%s\n' "$(jq -c 'del(.memory)' "$CONFIG" | sed 's/^{/{"memory":{"tidyDays":1e-400},/')" > "$CONFIG"
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "1" "$?" "1e-400 refusé"
    assert_invalid '.memory = false' "memory : objet attendu"
    assert_invalid '.memory.tidyDays = 1e18' "memory.tidyDays"
    assert_invalid '.memory.tidyDays = 100000000000000000000' "memory.tidyDays"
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

test_integers_are_read_as_plain_integers() {
    local output
    printf '%s\n' "$(jq -c 'del(.board.number, .loop, .memory)' "$CONFIG" | sed 's/^{/{"loop":{"maxParallel":2.0,"stallMinutes":45e0},"memory":{"tidyDays":1e1},/; s/"board":{/"board":{"number":7.0,/')" > "$CONFIG"
    "$CONFIG_BIN" check > /dev/null
    assert_eq "0" "$?" "écritures acceptées"
    assert_eq "7" "$("$CONFIG_BIN" get .board.number)" "board.number"
    assert_eq "2" "$("$CONFIG_BIN" get .loop.maxParallel)" "maxParallel"
    assert_eq "45" "$("$CONFIG_BIN" get .loop.stallMinutes)" "stallMinutes"
    assert_eq "10" "$("$CONFIG_BIN" get .memory.tidyDays)" "tidyDays"
    printf '%s\n' '{"loop": {"maxParallel": 3.0}}' > "$SANDBOX/main/.claude/deliver.local.json"
    assert_eq "3" "$("$CONFIG_BIN" get .loop.maxParallel)" "réglage local"
    output=$("$CONFIG_BIN" show)
    assert_contains "$output" "memory.tidyDays = 10 (dépôt)" "affichage"
    assert_contains "$output" "loop.maxParallel = 3 (local)" "affichage local"
}

test_large_plain_integers_are_kept_as_written() {
    printf '%s\n' "$(jq -c 'del(.board.number)' "$CONFIG" | sed 's/"board":{/"board":{"number":9007199254740993,/; s/^{/{"loop":{"maxParallel":10000000000000000},/')" > "$CONFIG"
    assert_eq "9007199254740993" "$("$CONFIG_BIN" get .board.number)" "board.number exact"
    assert_eq "10000000000000000" "$("$CONFIG_BIN" get .loop.maxParallel)" "pas de notation exponentielle"
}

test_defaults_fill_missing_keys() {
    assert_eq "Status" "$("$CONFIG_BIN" get .board.statusField)" "statusField"
    assert_eq "5m" "$("$CONFIG_BIN" get .loop.interval)" "interval"
    assert_eq "2" "$("$CONFIG_BIN" get .loop.maxParallel)" "maxParallel"
    assert_eq "45" "$("$CONFIG_BIN" get .loop.stallMinutes)" "stallMinutes"
    assert_eq "7" "$("$CONFIG_BIN" get .memory.tidyDays)" "tidyDays"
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

write_local() {
    printf '%s\n' "$1" > "$SANDBOX/main/.claude/deliver.local.json"
}

assert_local_invalid() {
    local output
    write_local "$1"
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "1" "$?" "code de sortie pour $1"
    assert_contains "$output" "$2" "erreur pour $1"
    assert_contains "$output" "$SANDBOX/main/.claude/deliver.local.json" "fichier nommé pour $1"
    assert_eq "$HINT" "$(tail -n 1 <<< "$output")" "renvoi pour $1"
}

test_local_file_overrides_the_loop() {
    config_set '.loop = {interval: "10m", maxParallel: 3, stallMinutes: 30}'
    write_local '{"loop": {"maxParallel": 5}}'
    assert_eq "5" "$("$CONFIG_BIN" get .loop.maxParallel)" "valeur locale"
    assert_eq "10m" "$("$CONFIG_BIN" get .loop.interval)" "valeur partagée"
    assert_eq "30" "$("$CONFIG_BIN" get .loop.stallMinutes)" "autre valeur partagée"
}

test_local_file_overrides_the_defaults() {
    write_local '{"loop": {"interval": "2m", "stallMinutes": 90}}'
    assert_eq "2m" "$("$CONFIG_BIN" get .loop.interval)" "interval"
    assert_eq "90" "$("$CONFIG_BIN" get .loop.stallMinutes)" "stallMinutes"
    assert_eq "2" "$("$CONFIG_BIN" get .loop.maxParallel)" "défaut"
}

test_check_names_the_local_file() {
    local output
    output=$("$CONFIG_BIN" check 2>&1)
    assert_not_contains "$output" "deliver.local.json" "sans fichier local"
    write_local '{"loop": {"maxParallel": 1}}'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "configuration valide : $CONFIG" "fichier partagé"
    assert_contains "$output" "réglages locaux : $SANDBOX/main/.claude/deliver.local.json" "fichier local"
}

test_each_invalid_local_value_is_reported() {
    assert_local_invalid '{"loop": {"maxParallel": 0}}' "loop.maxParallel : entier positif attendu"
    assert_local_invalid '{"loop": {"interval": "5 minutes"}}' "loop.interval"
    assert_local_invalid '{"loop": {"stallMinutes": "45"}}' "loop.stallMinutes"
    assert_local_invalid '{"loop": {"parallel": 3}}' "loop.parallel : clé inconnue"
    assert_local_invalid '{"loop": 3}' "loop : objet attendu"
    assert_local_invalid '[]' "réglages locaux illisibles"
    assert_local_invalid '{"loop":' "réglages locaux illisibles"
}

test_local_file_sets_the_delivery_sessions() {
    write_local '{"session": {"tokenCommand": "cat token", "settings": {"sandbox": {"enabled": true}}}}'
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "0" "$?" "code de sortie"
    assert_eq "cat token" "$("$CONFIG_BIN" get .session.tokenCommand)" "commande du jeton"
    assert_eq "true" "$("$CONFIG_BIN" get .session.settings.sandbox.enabled)" "réglages des sessions"
}

test_delivery_sessions_are_refused_in_the_shared_file() {
    assert_invalid '.session = {tokenCommand: "cat shared"}' "session : se règle dans .claude/deliver.local.json, jamais dans le fichier partagé"
}

test_each_invalid_session_value_is_reported() {
    assert_local_invalid '{"session": 3}' "session : objet attendu"
    assert_local_invalid '{"session": {"tokenCommand": ""}}' "session.tokenCommand : chaîne non vide attendue"
    assert_local_invalid '{"session": {"tokenCommand": 3}}' "session.tokenCommand : chaîne non vide attendue"
    assert_local_invalid '{"session": {"settings": []}}' "session.settings : objet attendu"
    assert_local_invalid '{"session": {"settings": {"env": "x"}}}' "session.settings.env : objet attendu"
    assert_local_invalid '{"session": {"token": "x"}}' "session.token : clé inconnue"
    assert_local_invalid '{"board": {"owner": "globex"}}' "board : seules les clés loop et session se règlent localement"
}

test_shared_file_is_validated_without_the_local_one() {
    local output
    config_set '.loop.maxParallel = 0'
    write_local '{"loop": {"maxParallel": 4}}'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "loop.maxParallel" "erreur du fichier partagé"
}

test_local_file_is_read_from_the_main_repository() {
    local worktree
    worktree=$(add_worktree deliver-68)
    write_local '{"loop": {"maxParallel": 6}}'
    assert_eq "6" "$(cd "$worktree" && "$CONFIG_BIN" get .loop.maxParallel)" "depuis un worktree"
    assert_eq "$SANDBOX/main/.claude/deliver.local.json" "$(cd "$worktree" && "$CONFIG_BIN" path --local)" "chemin"
}

test_environment_variable_imposes_the_local_file() {
    printf '%s\n' '{"loop": {"maxParallel": 7}}' > "$SANDBOX/mine.json"
    assert_eq "$SANDBOX/mine.json" "$(DELIVER_LOCAL_CONFIG="$SANDBOX/mine.json" "$CONFIG_BIN" path --local)" "chemin"
    assert_eq "7" "$(DELIVER_LOCAL_CONFIG="$SANDBOX/mine.json" "$CONFIG_BIN" get .loop.maxParallel)" "valeur"
}

test_show_lists_files_and_effective_values_with_their_origin() {
    local output
    config_set '.loop = {interval: "10m", maxParallel: 3} | .conventions = ["AGENTS.md", "docs/"]'
    write_local '{"loop": {"maxParallel": 5}}'
    output=$("$CONFIG_BIN" show 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "configuration : $CONFIG" "fichier partagé"
    assert_contains "$output" "réglages locaux : $SANDBOX/main/.claude/deliver.local.json" "fichier local"
    assert_contains "$output" 'board.owner = "acme" (dépôt)' "valeur du dépôt"
    assert_contains "$output" 'board.statusField = "Status" (défaut)' "défaut"
    assert_contains "$output" 'loop.interval = "10m" (dépôt)' "loop du dépôt"
    assert_contains "$output" 'loop.maxParallel = 5 (local)' "surcharge locale"
    assert_contains "$output" 'loop.stallMinutes = 45 (défaut)' "défaut de loop"
    assert_contains "$output" 'memory.tidyDays = 7 (défaut)' "défaut de memory"
    assert_contains "$output" 'conventions = ["AGENTS.md","docs/"] (dépôt)' "tableau"
    assert_contains "$output" 'commands.verify = "true" (dépôt)' "commande"
}

test_show_gives_the_delivery_sessions_a_local_origin() {
    local output
    write_local '{"session": {"tokenCommand": "cat token", "settings": {"sandbox": {"enabled": true}}}}'
    output=$("$CONFIG_BIN" show 2>&1)
    assert_contains "$output" 'session.tokenCommand = "cat token" (local)' "commande du jeton"
    assert_contains "$output" 'session.settings.sandbox.enabled = true (local)' "réglages des sessions"
}

test_show_without_local_file_says_so() {
    local output
    output=$("$CONFIG_BIN" show 2>&1)
    assert_contains "$output" "réglages locaux : aucun ($SANDBOX/main/.claude/deliver.local.json absent)" "absence"
    assert_contains "$output" 'loop.maxParallel = 2 (défaut)' "défaut"
}

test_show_reports_environment_overrides() {
    local output
    write_local '{"loop": {"maxParallel": 5}}'
    output=$(AUTO_DELIVER_MAX=8 AUTO_DELIVER_STALL_MINUTES=10 "$CONFIG_BIN" show 2>&1)
    assert_contains "$output" 'loop.maxParallel = 8 (AUTO_DELIVER_MAX)' "plafond imposé"
    assert_contains "$output" 'loop.stallMinutes = 10 (AUTO_DELIVER_STALL_MINUTES)' "délai imposé"
}

test_show_refuses_an_invalid_config() {
    local output
    write_local '{"loop": {"maxParallel": 0}}'
    output=$("$CONFIG_BIN" show 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "loop.maxParallel" "erreur"
    assert_eq "$HINT" "$(tail -n 1 <<< "$output")" "renvoi"
}

test_unknown_subcommand_shows_usage() {
    local output
    output=$("$CONFIG_BIN" frobnicate 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "usage" "usage"
}

run_tests
