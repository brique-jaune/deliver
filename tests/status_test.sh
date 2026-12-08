#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

STATUS="$BIN_DIR/deliver-status"

fields() {
    stub_output gh.project-field-list "{\"fields\":[{\"id\":\"F1\",\"name\":\"Title\",\"type\":\"ProjectV2Field\"},{\"id\":\"F2\",\"name\":\"${2:-Status}\",\"type\":\"ProjectV2SingleSelectField\",\"options\":[$1]}],\"totalCount\":2}"
}

all_options='{"id":"o1","name":"Ready"},{"id":"o2","name":"In progress"},{"id":"o3","name":"Needs human"},{"id":"o4","name":"In review"},{"id":"o5","name":"Done"}'
custom_options='{"id":"o1","name":"À faire"},{"id":"o2","name":"En cours"},{"id":"o3","name":"Bloqué"},{"id":"o4","name":"À relire"},{"id":"o5","name":"Terminé"}'

test_status_is_set_on_the_project_item() {
    local output
    stub_repo
    output=$("$STATUS" 68 "In review")
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh issue view 68 --json url --jq .url" "adresse de l'issue"
    assert_contains "$(stub_log)" "gh project item-add 7 --owner acme --url https://github.com/acme/widgets/issues/68" "ajout au projet"
    assert_contains "$(stub_log)" "$(status_call "In review")" "statut"
    assert_contains "$output" "#68 : In review" "compte rendu"
}

test_roles_are_mapped_to_columns() {
    local role output
    stub_repo
    custom_columns
    for role in ready inProgress in_progress in-progress needsHuman needs_human inReview in_review; do
        : > "$STUB_LOG"
        output=$("$STATUS" 68 "$role")
        assert_eq "0" "$?" "code de sortie de $role"
        case "$role" in
            ready) assert_contains "$(stub_log)" "$(status_call "À faire" Étape)" "$role" ;;
            in*P* | in*_p* | in-p*) assert_contains "$(stub_log)" "$(status_call "En cours" Étape)" "$role" ;;
            needs*) assert_contains "$(stub_log)" "$(status_call "Bloqué" Étape)" "$role" ;;
            *) assert_contains "$(stub_log)" "$(status_call "À relire" Étape)" "$role" ;;
        esac
    done
    output=$("$STATUS" 68 "À relire")
    assert_eq "#68 : À relire" "$output" "nom de colonne"
}

test_unknown_status_is_refused() {
    local status output
    stub_repo
    for status in Done "done" "In Review" "Backlog"; do
        output=$("$STATUS" 68 "$status" 2>&1)
        assert_eq "1" "$?" "code de sortie de $status"
        assert_contains "$output" "statut inconnu" "message de $status"
    done
    assert_not_contains "$(stub_log)" "gh project" "aucun appel au projet"
}

test_default_column_names_are_refused_when_customized() {
    local output
    stub_repo
    custom_columns
    output=$("$STATUS" 68 "Ready" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "statut inconnu" "message"
}

test_invalid_issue_number_is_refused() {
    local output
    output=$("$STATUS" "#68" "ready" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_not_contains "$(stub_log)" "gh " "aucun appel à gh"
}

test_invalid_config_is_refused() {
    local output
    rm "$CONFIG"
    output=$("$STATUS" 68 ready 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "Lance /deliver:setup pour configurer ce dépôt." "renvoi"
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_edit_failure_exits_non_zero() {
    local output
    stub_repo
    stub_exit gh.project-item-edit 1
    output=$("$STATUS" 68 needsHuman 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "#68" "message"
    assert_contains "$output" "gh auth refresh -s project" "piste"
}

test_check_accepts_a_complete_project() {
    local output
    fields "$all_options"
    output=$("$STATUS" --check 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh project field-list 7 --owner acme --format json --limit 100" "lecture de tous les champs"
}

test_check_reads_the_configured_field() {
    local output
    custom_columns
    fields "$custom_options" Étape
    output=$("$STATUS" --check 2>&1)
    assert_eq "0" "$?" "code de sortie"
    fields "$custom_options"
    output=$("$STATUS" --check 2>&1)
    assert_eq "1" "$?" "champ absent"
    assert_contains "$output" "champ « Étape » absent" "message"
}

test_check_names_missing_statuses() {
    local output
    fields '{"id":"o1","name":"Ready"},{"id":"o2","name":"In Progress"}'
    output=$("$STATUS" --check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "« In progress »" "statut absent"
    assert_contains "$output" "« Needs human »" "statut absent"
    assert_contains "$output" "« In review »" "statut absent"
    assert_contains "$output" "« Done »" "statut absent"
    assert_not_contains "$output" "« Ready »" "statut présent"
}

to_define_columns() {
    config_set '.statuses.toDefine = "To be defined" | .statuses.backlog = "Backlog"'
}

test_to_define_roles_are_mapped_to_columns() {
    local role
    stub_repo
    to_define_columns
    for role in toDefine to_define to-define; do
        : > "$STUB_LOG"
        "$STATUS" 68 "$role" > /dev/null
        assert_eq "0" "$?" "code de sortie de $role"
        assert_contains "$(stub_log)" "$(status_call "To be defined")" "$role"
    done
    : > "$STUB_LOG"
    "$STATUS" 68 backlog > /dev/null
    assert_eq "0" "$?" "code de sortie de backlog"
    assert_contains "$(stub_log)" "$(status_call Backlog)" "backlog"
}

test_to_define_role_is_refused_when_not_configured() {
    local role output
    stub_repo
    for role in toDefine backlog; do
        output=$("$STATUS" 68 "$role" 2>&1)
        assert_eq "1" "$?" "code de sortie de $role"
        assert_contains "$output" "statut inconnu" "message de $role"
    done
}

test_check_names_missing_to_define_columns() {
    local output
    to_define_columns
    fields "$all_options"',{"id":"o6","name":"Backlog"}'
    output=$("$STATUS" --check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "« To be defined »" "colonne absente"
    assert_not_contains "$output" "« Backlog »" "colonne présente"
    fields "$all_options"',{"id":"o6","name":"Backlog"},{"id":"o7","name":"To be defined"}'
    "$STATUS" --check > /dev/null 2>&1
    assert_eq "0" "$?" "projet complet"
}

test_check_reports_unreadable_project() {
    local output
    stub_exit gh.project-field-list 1
    output=$("$STATUS" --check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "gh auth refresh -s project" "piste"
}

test_get_prints_the_column_of_the_issue() {
    local output
    stub_repo
    stub_output gh.api-graphql "$(items_page "$(item_node 12 Ready)" "$(item_node 123 "In progress")")"
    output=$("$STATUS" --get 12)
    assert_eq "0" "$?" "code de sortie"
    assert_eq "Ready" "$output" "colonne"
    assert_contains "$(stub_log)" "$(items_call "is:issue repo:acme/widgets")" "lecture du board"
}

test_get_prints_nothing_for_an_issue_off_the_board() {
    local output
    stub_repo
    stub_output gh.api-graphql "$(items_page "$(item_node 123 Ready)" "$(item_node 12 Ready acme/other)")"
    output=$("$STATUS" --get 12)
    assert_eq "0" "$?" "code de sortie"
    assert_eq "" "$output" "aucune colonne"
}

test_get_refuses_an_invalid_issue_number() {
    local output
    output=$("$STATUS" --get 12a 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "numéro d'issue invalide" "message"
}

test_get_reports_an_unreadable_board() {
    local output
    stub_repo
    stub_exit gh.api-graphql 1
    output=$("$STATUS" --get 12 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "gh auth refresh -s project" "piste"
}

run_tests
