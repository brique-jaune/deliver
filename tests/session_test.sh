#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

SESSION_BIN="$BIN_DIR/deliver-session"

write_local() {
    printf '%s\n' "$1" > "$SANDBOX/main/.claude/deliver.local.json"
}

test_settings_are_written_and_their_path_printed() {
    local output file
    write_local '{"session": {"tokenCommand": "echo tok-789", "settings": {"sandbox": {"enabled": true}}}}'
    file="$(session_settings_dir)/settings.json"
    output=$("$SESSION_BIN" settings)
    assert_eq "0" "$?" "code de sortie"
    assert_eq "$file" "$output" "chemin"
    assert_not_contains "$output" "$SANDBOX/main/" "hors du dépôt, où les sessions écrivent"
    assert_eq "tok-789" "$(jq -r .env.GH_TOKEN "$file")" "jeton"
    assert_eq "true" "$(jq -r .sandbox.enabled "$file")" "réglages"
}

test_settings_from_a_worktree_go_to_the_main_repository() {
    local worktree
    worktree=$(add_worktree deliver-68)
    write_local '{"session": {"tokenCommand": "echo tok"}}'
    assert_eq "$(session_settings_dir)/settings.json" "$(cd "$worktree" && "$SESSION_BIN" settings)" "chemin"
}

test_failing_token_is_reported() {
    local output
    write_local '{"session": {"tokenCommand": "echo refusé >&2; exit 2"}}'
    output=$("$SESSION_BIN" settings 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_eq "jeton des sessions illisible (session.tokenCommand : refusé)" "$output" "message"
}

test_missing_sandbox_tool_is_reported() {
    local output
    write_local '{"session": {"settings": {"sandbox": {"enabled": true}}}}'
    output=$(DELIVER_SANDBOX_TOOLS="deliver-absent-tool" "$SESSION_BIN" settings 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_eq "bac à sable indisponible (deliver-absent-tool absent)" "$output" "message"
    [ ! -e "$(session_settings_dir)/settings.json" ] || fail "fichier écrit"
}

test_without_session_settings_there_is_nothing_to_do() {
    local output
    output=$("$SESSION_BIN" settings 2>&1)
    assert_eq "78" "$?" "code de sortie"
    assert_contains "$output" "aucun réglage des sessions de livraison (clé session de $SANDBOX/main/.claude/deliver.local.json)" "message"
}

test_path_is_printed_without_writing() {
    write_local '{"session": {"tokenCommand": "touch \"$STUB_DIR/token.ran\"; echo tok"}}'
    assert_eq "$(session_settings_dir)/settings.json" "$("$SESSION_BIN" path)" "chemin"
    [ ! -e "$STUB_DIR/token.ran" ] || fail "commande du jeton lancée"
    [ ! -e "$(session_settings_dir)" ] || fail "dossier créé"
}

test_unknown_subcommand_shows_usage() {
    local output
    output=$("$SESSION_BIN" token 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "usage : deliver-session settings | path" "usage"
}

run_tests
