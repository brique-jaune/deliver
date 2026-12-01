#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

PROGRESS="$BIN_DIR/deliver-progress"

body_file() {
    printf '%s\n' "$1" > "$SANDBOX/progress.md"
    echo "$SANDBOX/progress.md"
}

test_first_update_creates_the_progress_comment() {
    local output
    output=$("$PROGRESS" 68 "$(body_file '### Suivi de la livraison')")
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh api repos/{owner}/{repo}/issues/68/comments --paginate --jq" "recherche"
    assert_contains "$(stub_log)" "gh api -X POST repos/{owner}/{repo}/issues/68/comments -f body=<!-- deliver:progress -->
### Suivi de la livraison" "création"
    assert_not_contains "$(stub_log)" "PATCH" "aucune modification"
    assert_contains "$output" "suivi de #68" "compte rendu"
}

test_later_update_edits_the_same_comment() {
    stub_output gh.api "$(printf '12\n34')"
    "$PROGRESS" 68 "$(body_file '### Suivi de la livraison')" > /dev/null
    assert_contains "$(stub_log)" "gh api -X PATCH repos/{owner}/{repo}/issues/comments/34 -f body=<!-- deliver:progress -->" "modification du dernier"
    assert_not_contains "$(stub_log)" "POST" "aucune création"
}

test_marker_is_not_doubled() {
    "$PROGRESS" 68 "$(body_file "$(printf '<!-- deliver:progress -->\n### Suivi')")" > /dev/null
    assert_contains "$(stub_log)" "body=<!-- deliver:progress -->
### Suivi" "marqueur unique"
}

test_update_time_is_stamped() {
    "$PROGRESS" 68 "$(body_file '### Suivi')" > /dev/null
    assert_contains "$(stub_log)" "_Mis à jour à " "horodatage"
    assert_contains "$(stub_log)" "(heure de Paris)._" "fuseau"
}

test_time_token_is_replaced_by_the_real_time() {
    local output now
    output=$("$PROGRESS" 68 "$(body_file '- ▶ 4. Code (depuis {{heure}}) · démarrée à {{heure}}')")
    now=$(TZ=Europe/Paris date +%H:%M)
    assert_not_contains "$(stub_log)" "{{heure}}" "aucun jeton restant"
    assert_contains "$(stub_log)" "- ▶ 4. Code (depuis $now) · démarrée à $now" "heure réelle"
    assert_contains "$output" "($now)" "compte rendu"
}

test_invalid_arguments_are_refused() {
    local output
    output=$("$PROGRESS" "#68" "$(body_file x)" 2>&1)
    assert_eq "1" "$?" "numéro invalide"
    output=$("$PROGRESS" 68 "$SANDBOX/absent.md" 2>&1)
    assert_eq "1" "$?" "fichier absent"
    assert_not_contains "$(stub_log)" "gh " "aucun appel à gh"
}

test_gh_failure_exits_non_zero() {
    local output
    stub_exit gh.api 1
    output=$("$PROGRESS" 68 "$(body_file x)" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "#68" "message"
}

run_tests
