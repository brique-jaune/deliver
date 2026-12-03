#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

CAPTURES="$BIN_DIR/deliver-captures"
BRANCH=deliver-e2e-captures

image() {
    mkdir -p "$SANDBOX/shots"
    printf 'PNG %s\n' "$1" > "$SANDBOX/shots/$1"
    echo "$SANDBOX/shots/$1"
}

remote_tip() {
    git -C "$SANDBOX/origin.git" rev-parse -q --verify "refs/heads/$BRANCH"
}

remote_files() {
    git -C "$SANDBOX/origin.git" ls-tree -r --name-only "refs/heads/$BRANCH"
}

test_images_are_pushed_to_the_captures_branch() {
    local output tip
    stub_repo
    output=$("$CAPTURES" 68 "$(image ac1-list.png)" "$(image ac2-form.jpg)")
    assert_eq "0" "$?" "code de sortie"
    tip=$(remote_tip)
    [ -n "$tip" ] || fail "branche $BRANCH absente de origin"
    assert_contains "$(remote_files)" "issue-68/" "dossier de l'issue"
    assert_contains "$(remote_files)" "/ac1-list.png" "première image"
    assert_contains "$(remote_files)" "/ac2-form.jpg" "seconde image"
    assert_eq "2" "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" "une URL par image"
    assert_contains "$(printf '%s\n' "$output" | head -n 1)" "https://github.com/acme/widgets/blob/$tip/issue-68/" "URL figée sur le commit"
    assert_contains "$(printf '%s\n' "$output" | head -n 1)" "/ac1-list.png?raw=true" "URL de la première image"
    assert_contains "$(printf '%s\n' "$output" | tail -n 1)" "/ac2-form.jpg?raw=true" "URL de la seconde image, dans l'ordre"
    assert_eq "PNG ac1-list.png" "$(git -C "$SANDBOX/origin.git" show "$tip:$(remote_files | grep ac1-list.png)")" "contenu de l'image"
}

test_work_branch_index_and_tree_are_left_alone() {
    local head
    stub_repo
    head=$(git rev-parse HEAD)
    echo pending > "$SANDBOX/main/pending.txt"
    git add pending.txt
    "$CAPTURES" 68 "$(image ac1.png)" > /dev/null
    assert_eq "$head" "$(git rev-parse HEAD)" "HEAD inchangé"
    assert_eq "main" "$(git rev-parse --abbrev-ref HEAD)" "branche inchangée"
    assert_eq "A  pending.txt" "$(git status --porcelain | grep pending)" "index inchangé"
    assert_eq "" "$(git ls-files | grep ac1.png)" "image hors de l'index du travail"
}

test_later_publication_builds_on_the_remote_branch() {
    local first second
    stub_repo
    git clone -q "$SANDBOX/origin.git" "$SANDBOX/other"
    git -C "$SANDBOX/other" config user.email test@example.test
    git -C "$SANDBOX/other" config user.name Test
    (cd "$SANDBOX/other" && "$CAPTURES" 12 "$(image other.png)" > /dev/null)
    first=$(remote_tip)
    "$CAPTURES" 68 "$(image ac1.png)" > /dev/null
    assert_eq "0" "$?" "code de sortie"
    second=$(remote_tip)
    assert_eq "$first" "$(git -C "$SANDBOX/origin.git" rev-parse "$second^")" "commit précédent gardé en parent"
    assert_contains "$(remote_files)" "issue-12/" "captures précédentes gardées"
    assert_contains "$(remote_files)" "issue-68/" "nouvelles captures"
}

test_invalid_arguments_are_refused() {
    local output
    stub_repo
    output=$("$CAPTURES" "#68" "$(image a.png)" 2>&1)
    assert_eq "1" "$?" "numéro invalide"
    output=$("$CAPTURES" 68 2>&1)
    assert_eq "1" "$?" "aucune image"
    output=$("$CAPTURES" 68 "$SANDBOX/absent.png" 2>&1)
    assert_eq "1" "$?" "fichier absent"
    assert_contains "$output" "absent.png" "message du fichier absent"
    printf 'x' > "$SANDBOX/notes.txt"
    output=$("$CAPTURES" 68 "$SANDBOX/notes.txt" 2>&1)
    assert_eq "1" "$?" "pas une image"
    mkdir -p "$SANDBOX/b"
    printf 'x' > "$SANDBOX/b/a.png"
    output=$("$CAPTURES" 68 "$(image a.png)" "$SANDBOX/b/a.png" 2>&1)
    assert_eq "1" "$?" "noms en double"
    [ -z "$(remote_tip)" ] || fail "rien ne doit être poussé"
}

test_unknown_repository_exits_non_zero() {
    local output
    stub_exit gh.repo-view 1
    output=$("$CAPTURES" 68 "$(image a.png)" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "#68" "message"
    [ -z "$(remote_tip)" ] || fail "rien ne doit être poussé"
}

run_tests
