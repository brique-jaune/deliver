#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

REPOS="$BIN_DIR/deliver-repos"

registry() {
    cat "$XDG_CONFIG_HOME/deliver/repos" 2> /dev/null
}

test_add_registers_the_current_repository() {
    local output
    stub_repo
    output=$("$REPOS" add)
    assert_eq "0" "$?" "code de sortie"
    assert_eq "dépôt inscrit : acme/widgets ($SANDBOX/main)" "$output" "compte rendu"
    assert_eq "$SANDBOX/main	acme/widgets" "$(registry)" "registre"
}

test_add_is_idempotent() {
    local output
    stub_repo
    "$REPOS" add > /dev/null
    output=$("$REPOS" add)
    assert_eq "déjà inscrit : acme/widgets ($SANDBOX/main)" "$output" "compte rendu"
    assert_eq "1" "$(registry | wc -l)" "une seule ligne"
}

test_add_updates_a_renamed_repository() {
    local output
    stub_repo
    "$REPOS" add > /dev/null
    stub_output gh.repo-view acme/gadgets
    output=$("$REPOS" add)
    assert_eq "nom mis à jour : acme/widgets → acme/gadgets ($SANDBOX/main)" "$output" "compte rendu"
    assert_eq "$SANDBOX/main	acme/gadgets" "$(registry)" "registre"
}

test_add_refuses_a_second_clone() {
    local output code=0
    stub_repo
    "$REPOS" add > /dev/null
    git clone -q "$SANDBOX/main" "$SANDBOX/clone"
    mkdir -p "$SANDBOX/clone/.claude"
    cp "$CONFIG" "$SANDBOX/clone/.claude/deliver.json"
    output=$("$REPOS" add "$SANDBOX/clone" 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_eq "acme/widgets est déjà inscrit pour $SANDBOX/main : un seul clone par dépôt GitHub (deliver-repos remove $SANDBOX/main d'abord, pour inscrire $SANDBOX/clone)" "$output" "message"
    assert_eq "$SANDBOX/main	acme/widgets" "$(registry)" "registre inchangé"
}

test_add_says_when_the_registry_cannot_be_written() {
    local output code=0
    stub_repo
    "$REPOS" add > /dev/null
    stub_output gh.repo-view acme/gadgets
    chmod 555 "$XDG_CONFIG_HOME/deliver"
    output=$("$REPOS" add 2>&1) || code=$?
    chmod 755 "$XDG_CONFIG_HOME/deliver"
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "registre $XDG_CONFIG_HOME/deliver/repos non écrit" "message"
}

test_add_from_a_worktree_registers_the_main_repository() {
    local worktree
    stub_repo
    worktree=$(add_worktree deliver-5)
    (cd "$worktree" && unset AUTO_DELIVER_ROOT && "$REPOS" add > /dev/null)
    assert_eq "$SANDBOX/main	acme/widgets" "$(registry)" "dépôt principal"
}

test_add_a_path() {
    stub_repo
    (cd / && "$REPOS" add "$SANDBOX/main/.claude" > /dev/null)
    assert_eq "$SANDBOX/main	acme/widgets" "$(registry)" "chemin donné"
}

test_add_refuses_a_repository_without_config() {
    local output code=0
    rm "$CONFIG"
    stub_repo
    output=$("$REPOS" add 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "n'a pas de .claude/deliver.json" "message"
    assert_eq "" "$(registry)" "rien d'inscrit"
}

test_add_refuses_an_unreadable_name() {
    local output code=0
    stub_exit gh.repo-view 1
    output=$("$REPOS" add 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "nom du dépôt illisible" "message"
    assert_eq "" "$(registry)" "rien d'inscrit"
}

test_remove_by_name_or_path() {
    stub_repo
    "$REPOS" add > /dev/null
    mkdir -p "$SANDBOX/b"
    printf '%s\t%s\n' "$SANDBOX/b" "globex/Gadgets" >> "$XDG_CONFIG_HOME/deliver/repos"
    assert_eq "désinscrit : globex/gadgets" "$("$REPOS" remove globex/gadgets)" "par nom, casse ignorée"
    assert_eq "$SANDBOX/main	acme/widgets" "$(registry)" "l'autre reste"
    "$REPOS" remove > /dev/null
    assert_eq "" "$(registry)" "dépôt courant retiré"
}

test_remove_unknown_fails() {
    local code=0
    "$REPOS" remove acme/nothing > /dev/null 2>&1 || code=$?
    assert_eq "1" "$code" "code de sortie"
}

test_list_says_which_repositories_are_followed() {
    local output
    stub_repo
    "$REPOS" add > /dev/null
    mkdir -p "$SANDBOX/plain" "$SANDBOX/broken/.claude" "$SANDBOX/nogit/.claude"
    git init -q "$SANDBOX/plain"
    git init -q "$SANDBOX/broken"
    echo '{}' > "$SANDBOX/broken/.claude/deliver.json"
    cp "$CONFIG" "$SANDBOX/nogit/.claude/deliver.json"
    printf '%s\t%s\n%s\t%s\n%s\t%s\n%s\t%s\n' "$SANDBOX/plain" "acme/plain" "$SANDBOX/broken" "acme/broken" "$SANDBOX/gone" "acme/gone" "$SANDBOX/nogit" "acme/nogit" >> "$XDG_CONFIG_HOME/deliver/repos"
    output=$("$REPOS" list)
    assert_contains "$output" "acme/widgets	$SANDBOX/main	suivi" "suivi"
    assert_contains "$output" "acme/plain	$SANDBOX/plain	non suivi : pas de .claude/deliver.json" "sans configuration"
    assert_contains "$output" "acme/broken	$SANDBOX/broken	ignoré : configuration invalide (board.owner" "configuration invalide"
    assert_contains "$output" "acme/gone	$SANDBOX/gone	ignoré : dépôt absent" "dépôt absent"
    assert_contains "$output" "acme/nogit	$SANDBOX/nogit	ignoré : pas un dépôt Git" "hors Git"
    mkdir -p "$SANDBOX/main/sub/.claude"
    cp "$CONFIG" "$SANDBOX/main/sub/.claude/deliver.json"
    printf '%s\t%s\n' "$SANDBOX/main/sub" "acme/sub" >> "$XDG_CONFIG_HOME/deliver/repos"
    assert_contains "$("$REPOS" list)" "acme/sub	$SANDBOX/main/sub	ignoré : pas un dépôt Git" "dossier d'un autre dépôt"
}

test_list_without_registry() {
    assert_contains "$("$REPOS" list)" "aucun dépôt inscrit" "compte rendu"
}

test_dot_names_are_skipped() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\t%s\n%s\t%s\n' "$SANDBOX/main" "acme/.." "$SANDBOX/main" "acme/." > "$XDG_CONFIG_HOME/deliver/repos"
    assert_eq "aucun dépôt inscrit ($XDG_CONFIG_HOME/deliver/repos)" "$("$REPOS" list)" "lignes ignorées"
}

test_malformed_lines_are_skipped() {
    local output
    stub_repo
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf 'garbage\nrelative\tacme/x\n' > "$XDG_CONFIG_HOME/deliver/repos"
    "$REPOS" add > /dev/null
    output=$("$REPOS" list)
    assert_eq "acme/widgets	$SANDBOX/main	suivi" "$output" "lignes invalides ignorées"
}

test_usage() {
    local code=0
    "$REPOS" frobnicate > /dev/null 2>&1 || code=$?
    assert_eq "1" "$code" "code de sortie"
}

run_tests
