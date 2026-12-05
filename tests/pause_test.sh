#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

PAUSE="$BIN_DIR/deliver-pause"

global_pause_path() {
    echo "$XDG_STATE_HOME/deliver/paused"
}

notice() {
    (
        # shellcheck source=lib/deliver.sh
        source "$PLUGIN_DIR/lib/deliver.sh"
        global_pause_notice
    )
}

test_on_puts_the_pause_with_its_time() {
    local output code=0
    output=$("$PAUSE" on) || code=$?
    assert_eq "0" "$code" "code de sortie"
    [ -f "$(global_pause_path)" ] || fail "fichier de pause absent"
    [[ "$(cat "$(global_pause_path)")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || fail "heure UTC attendue, obtenu « $(cat "$(global_pause_path)") »"
    assert_contains "$output" "machine en pause ($(global_pause_path))" "pause annoncée"
    assert_contains "$output" "/deliver:auto resume" "reprise indiquée"
    assert_contains "$output" "pour les couper toutes, /deliver:auto stop --all" "arrêt global indiqué"
    assert_eq "" "$(stub_log)" "ni gh ni claude"
}

test_off_names_the_repositories_still_paused() {
    local output
    mkdir -p "$XDG_CONFIG_HOME/deliver" "$SANDBOX/other"
    git init -q -b main "$SANDBOX/other"
    printf '%s\tacme/widgets\n%s\tacme/other\n' "$SANDBOX/main" "$SANDBOX/other" > "$XDG_CONFIG_HOME/deliver/repos"
    echo "2026-12-05T09:00:00Z" > "$SANDBOX/main/.git/deliver.paused"
    "$PAUSE" on > /dev/null
    output=$("$PAUSE" off)
    assert_contains "$output" "acme/widgets reste en pause par un arrêt d'urgence : deliver-stop --resume dans $SANDBOX/main" "dépôt en pause nommé"
    assert_not_contains "$output" "acme/other" "dépôt sans pause tu"
}

test_on_says_why_the_pause_cannot_be_put() {
    local output code=0
    printf 'pas un dossier\n' > "$XDG_STATE_HOME"
    output=$("$PAUSE" on 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_eq "pause de la machine non posée : dossier $XDG_STATE_HOME/deliver non créé." "$output" "message"
}

test_on_twice_keeps_the_time() {
    local output code=0
    mkdir -p "$(dirname "$(global_pause_path)")"
    echo "2026-01-02T03:04:05Z" > "$(global_pause_path)"
    output=$("$PAUSE" on) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_eq "2026-01-02T03:04:05Z" "$(cat "$(global_pause_path)")" "heure gardée"
    assert_eq "machine déjà en pause depuis 2026-01-02T03:04:05Z ($(global_pause_path))." "$output" "pause déjà posée annoncée"
}

test_on_keeps_a_pause_put_by_touch() {
    local output
    mkdir -p "$(dirname "$(global_pause_path)")"
    touch "$(global_pause_path)"
    output=$("$PAUSE" on)
    assert_eq "" "$(cat "$(global_pause_path)")" "fichier inchangé"
    assert_eq "machine déjà en pause ($(global_pause_path))." "$output" "pause déjà posée annoncée"
}

test_off_removes_the_pause() {
    local output code=0
    "$PAUSE" on > /dev/null
    output=$("$PAUSE" off) || code=$?
    assert_eq "0" "$code" "code de sortie"
    [ ! -e "$(global_pause_path)" ] || fail "fichier de pause encore là"
    assert_contains "$output" "pause de la machine retirée ($(global_pause_path))" "levée annoncée"
}

test_off_without_pause_says_so() {
    local output code=0
    output=$("$PAUSE" off) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_eq "aucune pause de la machine à retirer ($(global_pause_path))." "$output" "rien à retirer"
}

test_status_says_nothing_without_pause() {
    local output code=0
    output=$("$PAUSE" status 2>&1) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_eq "" "$output" "silence"
}

test_status_fails_while_paused() {
    local output code=0
    mkdir -p "$(dirname "$(global_pause_path)")"
    echo "2026-01-02T03:04:05Z" > "$(global_pause_path)"
    output=$("$PAUSE" status) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_eq "machine en pause depuis 2026-01-02T03:04:05Z ($(global_pause_path)) : aucun passage ne lance, reprend ni arrête rien. Pour reprendre : /deliver:auto resume." "$output" "ligne de pause"
}

test_status_of_a_pause_put_by_touch() {
    local output code=0
    mkdir -p "$(dirname "$(global_pause_path)")"
    touch "$(global_pause_path)"
    output=$("$PAUSE" status) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_eq "machine en pause ($(global_pause_path)) : aucun passage ne lance, reprend ni arrête rien. Pour reprendre : /deliver:auto resume." "$output" "ligne de pause sans heure"
}

test_on_status_off_round_trip() {
    local code=0
    "$PAUSE" on > /dev/null
    "$PAUSE" status > /dev/null || code=$?
    assert_eq "1" "$code" "en pause après on"
    "$PAUSE" off > /dev/null
    code=0
    "$PAUSE" status > /dev/null || code=$?
    assert_eq "0" "$code" "hors pause après off"
}

test_works_outside_any_repository_without_configuration() {
    local home output code=0
    home="$SANDBOX/home"
    mkdir -p "$SANDBOX/plain" "$home"
    rm -f "$CONFIG"
    cd "$SANDBOX/plain" || return 1
    output=$(env -u XDG_STATE_HOME HOME="$home" "$PAUSE" on) || code=$?
    assert_eq "0" "$code" "code de sortie de on"
    [ -f "$home/.local/state/deliver/paused" ] || fail "pause absente du dossier d'état par défaut"
    assert_contains "$output" "machine en pause ($home/.local/state/deliver/paused)" "pause annoncée"
    code=0
    env -u XDG_STATE_HOME HOME="$home" "$PAUSE" status > /dev/null || code=$?
    assert_eq "1" "$code" "code de sortie de status"
    code=0
    env -u XDG_STATE_HOME HOME="$home" "$PAUSE" off > /dev/null || code=$?
    assert_eq "0" "$code" "code de sortie de off"
    [ ! -e "$home/.local/state/deliver/paused" ] || fail "pause encore là"
    assert_eq "" "$(stub_log)" "ni gh ni claude"
}

test_the_pause_of_a_repository_is_another_switch() {
    "$PAUSE" on > /dev/null
    [ ! -e "$SANDBOX/main/.git/deliver.paused" ] || fail "pause du dépôt posée"
    touch "$SANDBOX/main/.git/deliver.paused"
    "$PAUSE" off > /dev/null
    [ -e "$SANDBOX/main/.git/deliver.paused" ] || fail "pause du dépôt retirée"
}

test_usage_is_refused() {
    local args output code
    for args in "" "pause" "on off" "--resume"; do
        code=0
        # shellcheck disable=SC2086
        output=$("$PAUSE" $args 2>&1) || code=$?
        assert_eq "1" "$code" "code de sortie de « $args »"
        assert_contains "$output" "usage : deliver-pause on | off | status" "usage de « $args »"
    done
    [ ! -e "$(global_pause_path)" ] || fail "pause posée par un usage refusé"
}

test_global_pause_notice() {
    local output code=0
    output=$(notice) || code=$?
    assert_eq "1" "$code" "échec hors pause"
    assert_eq "" "$output" "silence hors pause"
    "$PAUSE" on > /dev/null
    code=0
    output=$(notice) || code=$?
    assert_eq "0" "$code" "réussite en pause"
    assert_contains "$output" "machine en pause depuis " "ligne de pause"
    assert_contains "$output" "($(global_pause_path)) : aucun passage ne lance, reprend ni arrête rien. Pour reprendre : /deliver:auto resume." "fin de la ligne"
}

run_tests
