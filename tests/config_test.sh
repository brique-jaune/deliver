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
    config_set '.board.statusField = "Étape" | .loop = {stallMinutes: 30} | .memory = {tidyDays: 14} | .commands += {worktreeSetup: "make setup", resume: "make start", stop: "make stop", e2e: "make e2e", testUrls: "echo url", reviewUrl: "echo url", custom: "echo"} | .conventions = ["AGENTS.md", "docs/"] | .taskWorktreeLinks = ["node_modules"] | .branchPrefixes = ["feat", "fix"] | .language = "fr"'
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
    assert_invalid '.statuses.inReview = "Ready"' "statuses : les colonnes doivent être distinctes"
    assert_invalid '.loop = 3' "loop : objet attendu"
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
    assert_invalid '.e2e = "false"' "e2e : booléen attendu (true ou false)"
    assert_invalid '.e2e = 0' "e2e : booléen attendu"
    assert_invalid '.e2e = null' "e2e : booléen attendu"
}

test_to_define_and_backlog_are_accepted() {
    config_set '.statuses.toDefine = "To be defined" | .statuses.backlog = "Backlog"'
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "0" "$?" "code de sortie"
}

test_to_define_without_backlog_is_refused() {
    assert_invalid '.statuses.toDefine = "To be defined"' "statuses.toDefine et statuses.backlog : les deux ou aucun"
}

test_backlog_without_to_define_is_refused() {
    assert_invalid '.statuses.backlog = "Backlog"' "statuses.toDefine et statuses.backlog : les deux ou aucun"
}

test_to_define_must_be_distinct() {
    assert_invalid '.statuses.toDefine = "Ready" | .statuses.backlog = "Backlog"' "statuses : les colonnes doivent être distinctes"
    assert_invalid '.statuses.toDefine = "Backlog" | .statuses.backlog = "Backlog"' "statuses : les colonnes doivent être distinctes"
}

test_to_define_with_a_double_quote_is_refused() {
    assert_invalid '.statuses.toDefine = "To \"define\"" | .statuses.backlog = "Backlog"' "statuses.toDefine : chaîne non vide sans guillemet droit"
    assert_invalid '.statuses.toDefine = "To be defined" | .statuses.backlog = ""' "statuses.backlog : chaîne non vide sans guillemet droit"
}

test_every_error_has_its_own_line() {
    local output
    config_set '.board.owner = "" | .loop.stallMinutes = 0 | del(.commands.verify)'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "4" "$(wc -l <<< "$output" | tr -d ' ')" "trois erreurs et le renvoi"
    assert_contains "$(sed -n 1p <<< "$output")" "board.owner" "première"
    assert_contains "$(sed -n 2p <<< "$output")" "loop.stallMinutes" "deuxième"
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
    printf '%s\n' "$(jq -c 'del(.board.number, .loop, .memory)' "$CONFIG" | sed 's/^{/{"loop":{"stallMinutes":45e0},"memory":{"tidyDays":1e1},/; s/"board":{/"board":{"number":7.0,/')" > "$CONFIG"
    "$CONFIG_BIN" check > /dev/null
    assert_eq "0" "$?" "écritures acceptées"
    assert_eq "7" "$("$CONFIG_BIN" get .board.number)" "board.number"
    assert_eq "45" "$("$CONFIG_BIN" get .loop.stallMinutes)" "stallMinutes"
    assert_eq "10" "$("$CONFIG_BIN" get .memory.tidyDays)" "tidyDays"
    printf '%s\n' '{"loop": {"maxParallel": 3.0}}' > "$SANDBOX/main/.claude/deliver.local.json"
    assert_eq "3" "$("$CONFIG_BIN" get .loop.maxParallel)" "réglage local"
    output=$("$CONFIG_BIN" show)
    assert_contains "$output" "memory.tidyDays = 10 (dépôt)" "affichage"
    assert_contains "$output" "loop.maxParallel = 3 (local)" "affichage local"
}

test_large_plain_integers_are_kept_as_written() {
    printf '%s\n' "$(jq -c 'del(.board.number)' "$CONFIG" | sed 's/"board":{/"board":{"number":9007199254740993,/')" > "$CONFIG"
    write_local '{"loop": {"maxParallel": 10000000000000000}}'
    assert_eq "9007199254740993" "$("$CONFIG_BIN" get .board.number)" "board.number exact"
    assert_eq "10000000000000000" "$("$CONFIG_BIN" get .loop.maxParallel)" "pas de notation exponentielle"
}

test_defaults_fill_missing_keys() {
    assert_eq "Status" "$("$CONFIG_BIN" get .board.statusField)" "statusField"
    assert_eq '{"stallMinutes":45}' "$("$CONFIG_BIN" get '.loop | tojson')" "loop sans rythme ni plafond"
    assert_eq "7" "$("$CONFIG_BIN" get .memory.tidyDays)" "tidyDays"
    assert_eq "fr" "$("$CONFIG_BIN" get .language)" "language"
    assert_eq "true" "$("$CONFIG_BIN" get .e2e)" "e2e"
    assert_eq "[]" "$("$CONFIG_BIN" get '.conventions | tojson')" "conventions"
    assert_eq "[]" "$("$CONFIG_BIN" get '.taskWorktreeLinks | tojson')" "taskWorktreeLinks"
    assert_eq '["feat","fix","chore","docs","refactor"]' "$("$CONFIG_BIN" get '.branchPrefixes | tojson')" "branchPrefixes"
}

test_e2e_switch_is_kept_as_written() {
    local output
    config_set '.e2e = false'
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "0" "$?" "false accepté"
    assert_eq "false" "$("$CONFIG_BIN" get .e2e)" "false gardé, pas remplacé par le défaut"
    output=$("$CONFIG_BIN" show 2>&1)
    assert_contains "$output" 'e2e = false (dépôt)' "affichage de false"
    config_set '.e2e = true'
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "0" "$?" "true accepté"
    assert_eq "true" "$("$CONFIG_BIN" get .e2e)" "true"
    output=$("$CONFIG_BIN" show 2>&1)
    assert_contains "$output" 'e2e = true (dépôt)' "affichage de true"
}

test_e2e_switch_is_set_in_the_shared_file_only() {
    local output
    write_local '{"e2e": false}'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "e2e : seules les clés loop et session se règlent localement" "message"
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
    config_set '.loop = {}'
    write_local '{"loop": {"maxParallel": 4}}'
    assert_eq "4" "$("$CONFIG_BIN" get .loop.maxParallel)" "valeur donnée"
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

test_get_main_reads_the_main_repository_config() {
    local worktree
    worktree=$(add_worktree deliver-68)
    mkdir -p "$worktree/.claude"
    jq '.e2e = true' "$CONFIG" > "$worktree/.claude/deliver.json"
    config_set '.e2e = false'
    assert_eq "true" "$(cd "$worktree" && "$CONFIG_BIN" get .e2e)" "get lit le worktree"
    assert_eq "false" "$(cd "$worktree" && "$CONFIG_BIN" get --main .e2e)" "get --main lit le dépôt principal"
    jq '.e2e = "non"' "$CONFIG" > "$SANDBOX/other.json"
    mv "$SANDBOX/other.json" "$CONFIG"
    (cd "$worktree" && "$CONFIG_BIN" get --main .e2e > /dev/null 2>&1)
    assert_eq "1" "$?" "configuration du dépôt principal invalide"
}

test_get_main_falls_back_without_a_main_config() {
    local worktree
    worktree=$(add_worktree deliver-68)
    mkdir -p "$worktree/.claude"
    jq '.e2e = false' "$CONFIG" > "$worktree/.claude/deliver.json"
    rm "$CONFIG"
    assert_eq "false" "$(cd "$worktree" && "$CONFIG_BIN" get --main .e2e)" "repli sur le worktree"
}

test_get_main_keeps_the_imposed_file() {
    jq '.e2e = false' "$CONFIG" > "$SANDBOX/other.json"
    assert_eq "false" "$(DELIVER_CONFIG="$SANDBOX/other.json" "$CONFIG_BIN" get --main .e2e)" "DELIVER_CONFIG prime"
    "$CONFIG_BIN" get --main > /dev/null 2>&1
    assert_eq "1" "$?" "filtre manquant"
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
    config_set '.loop = {stallMinutes: 30}'
    write_local '{"loop": {"stallMinutes": 90}}'
    assert_eq "90" "$("$CONFIG_BIN" get .loop.stallMinutes)" "valeur locale"
    write_local '{"loop": {"maxParallel": 5}}'
    assert_eq "5" "$("$CONFIG_BIN" get .loop.maxParallel)" "plafond du dépôt"
    assert_eq "30" "$("$CONFIG_BIN" get .loop.stallMinutes)" "valeur partagée"
}

test_local_file_overrides_the_defaults() {
    write_local '{"loop": {"stallMinutes": 90}}'
    assert_eq "90" "$("$CONFIG_BIN" get .loop.stallMinutes)" "stallMinutes"
    assert_eq "false" "$("$CONFIG_BIN" get '.loop | has("maxParallel")')" "plafond du dépôt absent s'il n'est pas réglé"
}

test_machine_keys_of_the_shared_file_are_ignored_with_a_warning() {
    local output errors
    config_set '.loop = {interval: "5 minutes", maxParallel: 0, stallMinutes: 30}'
    output=$("$CONFIG_BIN" check 2> "$SANDBOX/errors")
    assert_eq "0" "$?" "pas une erreur"
    errors=$(cat "$SANDBOX/errors")
    assert_contains "$output" "configuration valide : $CONFIG" "compte rendu"
    assert_not_contains "$output" "avertissement" "sortie standard"
    assert_eq "2" "$(grep -c '^avertissement : ' <<< "$errors")" "un avertissement par clé"
    assert_contains "$errors" "avertissement : loop.interval ignoré ($CONFIG)" "rythme"
    assert_contains "$errors" "avertissement : loop.maxParallel ignoré ($CONFIG)" "plafond"
    assert_contains "$errors" "Retire la clé, et règle-le dans $SANDBOX/config/deliver/config.json par /deliver:setup" "quoi faire"
    assert_contains "$errors" "un plafond propre au dépôt se règle dans .claude/deliver.local.json" "plafond du dépôt"
    assert_eq '{"stallMinutes":30}' "$("$CONFIG_BIN" get '.loop | tojson')" "valeurs ignorées"
    assert_eq "acme" "$("$CONFIG_BIN" get .board.owner 2>&1)" "get sans avertissement"
    output=$("$CONFIG_BIN" show 2>&1)
    assert_eq "0" "$?" "show"
    assert_contains "$output" "avertissement : loop.interval ignoré" "avertissement de show"
    assert_eq "0" "$(grep -c '^loop\.\(interval\|maxParallel\) ' <<< "$output")" "absentes de show"
}

test_valid_config_has_no_warning() {
    write_local '{"loop": {"maxParallel": 3, "stallMinutes": 10}}'
    "$CONFIG_BIN" check > /dev/null 2> "$SANDBOX/errors"
    assert_eq "" "$(cat "$SANDBOX/errors")" "check"
    "$CONFIG_BIN" show > /dev/null 2> "$SANDBOX/errors"
    assert_eq "" "$(cat "$SANDBOX/errors")" "show"
}

test_local_interval_is_ignored_with_a_warning() {
    local output errors
    write_local '{"loop": {"interval": "5 minutes", "maxParallel": 3}}'
    output=$("$CONFIG_BIN" check 2> "$SANDBOX/errors")
    assert_eq "0" "$?" "pas une erreur"
    errors=$(cat "$SANDBOX/errors")
    assert_contains "$output" "configuration valide" "compte rendu"
    assert_contains "$errors" "avertissement : loop.interval ignoré ($SANDBOX/main/.claude/deliver.local.json) : le rythme de la boucle est celui de la machine" "avertissement"
    assert_eq "1" "$(grep -c '^avertissement : ' <<< "$errors")" "le plafond local n'est pas signalé"
    assert_eq "null" "$("$CONFIG_BIN" get .loop.interval)" "valeur ignorée"
    assert_eq "3" "$("$CONFIG_BIN" get .loop.maxParallel)" "plafond du dépôt"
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
    config_set '.loop.stallMinutes = 0'
    write_local '{"loop": {"stallMinutes": 4}}'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "loop.stallMinutes" "erreur du fichier partagé"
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
    config_set '.loop = {stallMinutes: 30} | .conventions = ["AGENTS.md", "docs/"]'
    write_local '{"loop": {"maxParallel": 5}}'
    output=$("$CONFIG_BIN" show 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "configuration : $CONFIG" "fichier partagé"
    assert_contains "$output" "réglages locaux : $SANDBOX/main/.claude/deliver.local.json" "fichier local"
    assert_contains "$output" 'board.owner = "acme" (dépôt)' "valeur du dépôt"
    assert_contains "$output" 'board.statusField = "Status" (défaut)' "défaut"
    assert_contains "$output" "configuration de la machine : aucune ($SANDBOX/config/deliver/config.json absent)" "fichier de la machine"
    assert_contains "$output" 'machine loop.interval = "5m" (défaut)' "rythme de la machine"
    assert_contains "$output" 'machine loop.maxParallel = 2 (défaut)' "plafond de la machine"
    assert_contains "$output" 'loop.stallMinutes = 30 (dépôt)' "loop du dépôt"
    assert_contains "$output" $'\nloop.maxParallel = 5 (local)' "plafond du dépôt"
    assert_contains "$output" 'memory.tidyDays = 7 (défaut)' "défaut de memory"
    assert_contains "$output" 'e2e = true (défaut)' "défaut du test E2E"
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
    assert_contains "$output" 'loop.stallMinutes = 45 (défaut)' "défaut"
    assert_eq "0" "$(grep -c '^loop\.maxParallel' <<< "$output")" "plafond du dépôt absent s'il n'est pas réglé"
}

test_show_reports_environment_overrides() {
    local output
    write_local '{"loop": {"maxParallel": 5}}'
    output=$(AUTO_DELIVER_MAX=8 AUTO_DELIVER_STALL_MINUTES=10 "$CONFIG_BIN" show 2>&1)
    assert_contains "$output" 'machine loop.maxParallel = 8 (AUTO_DELIVER_MAX)' "plafond global imposé"
    assert_contains "$output" $'\nloop.maxParallel = 5 (local)' "plafond du dépôt"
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

machine_file() {
    mkdir -p "$SANDBOX/config/deliver"
    printf '%s\n' "$1" > "$SANDBOX/config/deliver/config.json"
}

test_show_gives_the_machine_values_their_origin() {
    local output
    machine_file '{"loop": {"maxParallel": 3}}'
    output=$("$CONFIG_BIN" show 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "configuration de la machine : $SANDBOX/config/deliver/config.json" "fichier de la machine"
    assert_contains "$output" 'machine loop.interval = "5m" (défaut)' "défaut"
    assert_contains "$output" 'machine loop.maxParallel = 3 (machine)' "valeur de la machine"
    assert_eq 'machine loop.interval' "$(grep '^machine ' <<< "$output" | head -n 1 | cut -d ' ' -f 1-2)" "rythme d'abord"
    output=$(AUTO_DELIVER_MAX=6 "$CONFIG_BIN" show 2>&1)
    assert_contains "$output" 'machine loop.maxParallel = 6 (AUTO_DELIVER_MAX)' "variable"
}

test_machine_prints_the_defaults_outside_any_repository() {
    mkdir "$SANDBOX/elsewhere"
    rm "$CONFIG"
    assert_eq "5m" "$(cd "$SANDBOX/elsewhere" && env -u AUTO_DELIVER_ROOT "$CONFIG_BIN" machine .loop.interval)" "rythme"
    assert_eq "2" "$(cd "$SANDBOX/elsewhere" && env -u AUTO_DELIVER_ROOT "$CONFIG_BIN" machine .loop.maxParallel)" "plafond"
    assert_eq '{"loop":{"interval":"5m","maxParallel":2}}' "$("$CONFIG_BIN" machine | jq -c .)" "filtre par défaut"
}

test_machine_reads_its_file() {
    machine_file '{"loop": {"interval": "1h", "maxParallel": 3.0}}'
    assert_eq "1h" "$("$CONFIG_BIN" machine .loop.interval)" "rythme"
    assert_eq "3" "$("$CONFIG_BIN" machine .loop.maxParallel)" "plafond relu en entier"
    machine_file '{"loop": {"maxParallel": 4}}'
    assert_eq "5m" "$("$CONFIG_BIN" machine .loop.interval)" "défaut à côté d'une valeur donnée"
}

test_machine_refuses_an_invalid_file() {
    local content output
    for content in '{"loop": {"interval": "5 minutes"}}' '{"loop": {"interval": "0m"}}' '{"loop": {"interval": "00m"}}' '{"loop": {"maxParallel": 0}}' '{"loop": {"stallMinutes": 3}}' '{"board": {}}' '{"loop": 3}' '[]' '{"loop":'; do
        machine_file "$content"
        output=$("$CONFIG_BIN" machine .loop.interval 2>&1)
        assert_eq "1" "$?" "code de sortie pour $content"
        assert_contains "$output" "$SANDBOX/config/deliver/config.json" "fichier nommé pour $content"
        assert_eq "Lance /deliver:setup pour configurer la machine." "$(tail -n 1 <<< "$output")" "renvoi pour $content"
        "$CONFIG_BIN" check > /dev/null 2>&1
        assert_eq "1" "$?" "check pour $content"
        "$CONFIG_BIN" show > /dev/null 2>&1
        assert_eq "1" "$?" "show pour $content"
    done
    machine_file '{"loop": {"interval": "05m"}}'
    "$CONFIG_BIN" check > /dev/null 2>&1
    assert_eq "0" "$?" "zéro en tête accepté"
    machine_file '{"loop": {"interval": "5 minutes"}}'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_contains "$output" "loop.interval : durée non nulle au format de /loop attendue" "erreur de check"
}

test_check_names_the_machine_file() {
    local output
    output=$("$CONFIG_BIN" check 2>&1)
    assert_not_contains "$output" "configuration de la machine" "sans fichier"
    machine_file '{"loop": {"interval": "10m"}}'
    output=$("$CONFIG_BIN" check 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "configuration de la machine : $SANDBOX/config/deliver/config.json" "fichier nommé"
}

test_path_gives_the_machine_file() {
    assert_eq "$SANDBOX/config/deliver/config.json" "$("$CONFIG_BIN" path --machine)" "chemin"
    assert_eq "/x/deliver/config.json" "$(XDG_CONFIG_HOME=/x "$CONFIG_BIN" path --machine)" "XDG_CONFIG_HOME"
}

test_unknown_subcommand_shows_usage() {
    local output
    output=$("$CONFIG_BIN" frobnicate 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "machine [<filtre jq>]" "usage"
    "$CONFIG_BIN" machine .a .b > /dev/null 2>&1
    assert_eq "1" "$?" "trop d'arguments pour machine"
    "$CONFIG_BIN" path --other > /dev/null 2>&1
    assert_eq "1" "$?" "option inconnue de path"
}

run_tests
