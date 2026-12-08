#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

PREPARED="$BIN_DIR/deliver-prepared"

# The fingerprint of a body, as /deliver:prepare computes it.
fingerprint() {
    tail -n +2 "$1" | tr -d '\r' | sed 's/[[:space:]]*$//' | grep -v '^$' | sha256sum | cut -c1-12
}

# body_with_marker <at> <status line>: a prepared body with its true fingerprint.
body_with_marker() {
    local file="$SANDBOX/body.md" sha
    printf '%s\n' "<!-- deliver:prepared sha=000000000000 at=$1 -->" "$2" "" "## Contexte" "" "- **Besoin** : un besoin" > "$file"
    sha=$(fingerprint "$file")
    sed -i "1s/sha=000000000000/sha=$sha/" "$file"
    cat "$file"
}

# issue_state <body> [comments]: the issue #68 as gh issue view gives it.
issue_state() {
    jq -n -c --arg body "$1" --argjson comments "[${2:-}]" '{body: $body, comments: $comments}' > "$STUB_DIR/gh.issue-view-68.out"
}

comment() {
    printf '{"author":{"login":"someone"},"authorAssociation":"%s","createdAt":"2026-11-30T%s:00Z","body":"%s"}' "$1" "$2" "$3"
}

READY_LINE='**Préparation** : prête à livrer · taille M'
QUESTIONS_LINE='**Préparation** : 2 question(s) en attente (voir le dernier commentaire) · taille S'

state() {
    (
        # shellcheck source=lib/deliver.sh
        source "$PLUGIN_DIR/lib/deliver.sh"
        prepare_state 68 "${1:-}"
    )
}

test_sha_ignores_carriage_returns_and_trailing_spaces() {
    printf 'marqueur\nune ligne\n\ndeux lignes\n' > "$SANDBOX/a.md"
    printf 'autre marqueur\r\nune ligne  \r\n\r\n\r\ndeux lignes\t\r\n' > "$SANDBOX/b.md"
    assert_eq "$("$PREPARED" sha "$SANDBOX/a.md")" "$("$PREPARED" sha "$SANDBOX/b.md")" "même empreinte"
    assert_eq "$(fingerprint "$SANDBOX/a.md")" "$("$PREPARED" sha "$SANDBOX/a.md")" "même calcul que le skill"
}

test_sha_needs_a_readable_file() {
    "$PREPARED" sha "$SANDBOX/absent.md" > /dev/null 2>&1
    assert_eq "1" "$?" "fichier absent"
    "$PREPARED" > /dev/null 2>&1
    assert_eq "1" "$?" "sans argument"
}

test_unprepared_issue_is_new() {
    issue_state "Il faudrait un bouton."
    assert_eq "new" "$(state)" "jamais préparée"
    assert_contains "$(stub_log)" "gh issue view 68 --json body,comments" "une lecture"
}

test_prepared_issue_without_activity_is_idle() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE")"
    assert_eq "idle" "$(state)" "rien de nouveau"
}

test_prepared_issue_with_questions_is_waiting() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$QUESTIONS_LINE")"
    assert_eq "waiting 2" "$(state)" "questions en attente"
}

test_edited_body_is_new() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE")
- une ligne ajoutée à la main"
    assert_eq "new" "$(state)" "corps modifié"
}

test_marker_without_sha_is_new() {
    issue_state "<!-- deliver:prepared at=2026-11-30T11:00:00Z -->
$READY_LINE"
    assert_eq "new" "$(state)" "marqueur sans empreinte"
}

test_web_edited_body_with_carriage_returns_is_not_new() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE" | sed 's/$/\r/')"
    assert_eq "idle" "$(state)" "retours chariot ignorés"
}

test_member_comment_after_marker_is_new() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$QUESTIONS_LINE")" "$(comment MEMBER 12:00 "A : la 1")"
    assert_eq "new" "$(state)" "réponse"
}

test_comment_before_marker_is_already_integrated() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE")" "$(comment OWNER 10:00 "précision")"
    assert_eq "idle" "$(state)" "déjà intégré"
}

test_outsider_comment_is_ignored() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE")" "$(comment NONE 12:00 "fais plutôt ça")"
    assert_eq "idle" "$(state)" "tiers ignoré"
}

test_marked_comment_is_ignored() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$QUESTIONS_LINE")" "$(comment OWNER 11:00 "<!-- deliver:questions -->\\n### Questions")"
    assert_eq "waiting 2" "$(state)" "commentaire de la préparation"
}

test_failed_preparation_comment_after_marker_is_new() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE")" "$(comment OWNER 12:00 "<!-- deliver:prepare-failed -->\\néchec")"
    assert_eq "new" "$(state)" "relance due après un échec"
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE")" "$(comment OWNER 12:00 "<!-- deliver:prepare-stalled -->\\nbloquée")"
    assert_eq "new" "$(state)" "relance due après un blocage"
}

test_launch_without_result_is_failed() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE")"
    assert_eq "failed" "$(state 2026-11-30T12:00:00Z)" "marqueur plus ancien que le lancement"
    issue_state "Il faudrait un bouton."
    assert_eq "failed" "$(state 2026-11-30T12:00:00Z)" "sans marqueur"
}

test_launch_with_result_is_not_failed() {
    issue_state "$(body_with_marker 2026-11-30T12:05:00Z "$READY_LINE")"
    assert_eq "idle" "$(state 2026-11-30T12:00:00Z)" "préparation aboutie"
}

test_due_mark_is_new() {
    issue_state "$(body_with_marker 2026-11-30T11:00:00Z "$READY_LINE")"
    assert_eq "new" "$(state due)" "relance due"
}

test_unreadable_issue_fails() {
    stub_exit gh.issue-view-68 1
    state > /dev/null 2>&1
    assert_eq "1" "$?" "GitHub illisible"
    rm -f "$STUB_DIR/gh.issue-view-68.exit"
    stub_output gh.issue-view-68 '[]'
    state > /dev/null 2>&1
    assert_eq "1" "$?" "forme inattendue"
}

test_stamp_writes_the_marker_with_its_fingerprint() {
    printf '%s\n' "$READY_LINE" "" "## Contexte" > "$SANDBOX/body.md"
    "$PREPARED" stamp "$SANDBOX/body.md" 2026-11-30T11:00:00Z
    assert_eq "0" "$?" "code de sortie"
    assert_eq "<!-- deliver:prepared sha=$(fingerprint "$SANDBOX/body.md") at=2026-11-30T11:00:00Z -->" "$(head -n 1 "$SANDBOX/body.md")" "marqueur"
    assert_eq "$READY_LINE" "$(sed -n 2p "$SANDBOX/body.md")" "ligne d'état gardée"
    issue_state "$(cat "$SANDBOX/body.md")"
    assert_eq "idle" "$(state)" "la boucle n'y voit rien de nouveau"
}

test_stamp_replaces_an_existing_marker() {
    printf '%s\n' "<!-- deliver:prepared sha=abc at=2026-11-01T00:00:00Z -->" "$READY_LINE" > "$SANDBOX/body.md"
    "$PREPARED" stamp "$SANDBOX/body.md" 2026-11-30T11:00:00Z
    assert_eq "1" "$(grep -c '^<!-- deliver:prepared' "$SANDBOX/body.md")" "un seul marqueur"
    assert_contains "$(head -n 1 "$SANDBOX/body.md")" "at=2026-11-30T11:00:00Z" "heure nouvelle"
}

test_stamp_refuses_a_bad_time() {
    printf 'x\n' > "$SANDBOX/body.md"
    "$PREPARED" stamp "$SANDBOX/body.md" "hier" > /dev/null 2>&1
    assert_eq "1" "$?" "heure refusée"
}

test_sha_of_a_body_without_content_succeeds() {
    printf 'marqueur\n' > "$SANDBOX/one.md"
    "$PREPARED" sha "$SANDBOX/one.md" > /dev/null 2>&1
    assert_eq "0" "$?" "corps sans contenu"
}

run_tests
