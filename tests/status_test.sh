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

test_check_reports_unreadable_project() {
    local output
    stub_exit gh.project-field-list 1
    output=$("$STATUS" --check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "gh auth refresh -s project" "piste"
}

jira_transitions() {
    stub_output curl.GET.rest-api-2-issue-PROJ-12-transitions '{"transitions":[{"id":"21","name":"Start","to":{"name":"In progress"}},{"id":"31","name":"Review","to":{"name":"In review"}}]}'
}

jira_board_config() {
    stub_output curl.GET.rest-agile-1.0-board-12-configuration '{"id":12,"columnConfig":{"columns":[{"name":"To do","statuses":[{"id":"1"}]},{"name":"Doing","statuses":[{"id":"2"},{"id":"3"}]},{"name":"Review","statuses":[{"id":"4"}]},{"name":"Done","statuses":[{"id":"5"}]}]}}'
}

jira_statuses() {
    stub_output curl.GET.rest-api-2-status "[{\"id\":\"1\",\"name\":\"Ready\"},{\"id\":\"2\",\"name\":\"In progress\"},{\"id\":\"3\",\"name\":\"Needs human\"},{\"id\":\"4\",\"name\":\"In review\"},{\"id\":\"5\",\"name\":\"${1:-Done}\"},{\"id\":\"9\",\"name\":\"Elsewhere\"}]"
}

test_jira_status_is_set_by_transition() {
    local output
    jira_config
    jira_transitions
    output=$("$STATUS" PROJ-12 inReview)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "curl -sS --fail-with-body -X GET" "lecture des transitions"
    assert_contains "$(stub_log)" "https://acme.atlassian.net/rest/api/2/issue/PROJ-12/transitions" "adresse"
    assert_contains "$(stub_log)" "-X POST" "transition"
    assert_contains "$(stub_log)" 'stdin curl {"transition":{"id":"31"}}' "transition choisie"
    assert_not_contains "$(stub_log)" "secret-token" "jeton jamais en argument"
    assert_not_contains "$(stub_log)" "gh " "aucun appel à gh"
    assert_eq "PROJ-12 : In review" "$output" "compte rendu"
}

test_jira_status_already_set_needs_no_transition() {
    local output
    jira_config
    jira_transitions
    stub_output curl.GET.rest-api-2-issue-PROJ-12 '{"key":"PROJ-12","fields":{"status":{"name":"Needs human"}}}'
    output=$("$STATUS" PROJ-12 needsHuman)
    assert_eq "0" "$?" "code de sortie"
    assert_not_contains "$(stub_log)" "-X POST" "aucune transition"
}

test_jira_status_without_transition_fails() {
    local output
    jira_config
    jira_transitions
    stub_output curl.GET.rest-api-2-issue-PROJ-12 '{"key":"PROJ-12","fields":{"status":{"name":"Ready"}}}'
    output=$("$STATUS" PROJ-12 needsHuman 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "JIRA_API_TOKEN" "piste"
}

test_jira_ids_of_other_projects_are_refused() {
    local id output
    jira_config
    for id in 68 OTHER-12 proj-12 PROJ-; do
        output=$("$STATUS" "$id" ready 2>&1)
        assert_eq "1" "$?" "code de sortie de $id"
    done
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_jira_without_token_fails() {
    local output
    jira_config
    unset JIRA_API_TOKEN
    output=$("$STATUS" PROJ-12 ready 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "JIRA_API_TOKEN absent" "message"
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_jira_bearer_token_without_email() {
    jira_config
    unset JIRA_EMAIL
    jira_transitions
    "$STATUS" PROJ-12 inProgress > /dev/null 2>&1
    assert_eq "0" "$?" "code de sortie"
}

test_jira_check_accepts_a_complete_board() {
    local output
    jira_config
    jira_board_config
    jira_statuses
    output=$("$STATUS" --check 2>&1)
    assert_eq "0" "$?" "code de sortie : $output"
    assert_contains "$output" "board 12 du projet JIRA PROJ" "compte rendu"
}

test_jira_check_reads_a_large_status_list() {
    local output padding statuses id
    jira_config
    jira_board_config
    padding=$(printf 'x%.0s' {1..400})
    statuses='{"id":"1","name":"Ready"},{"id":"2","name":"In progress"},{"id":"3","name":"Needs human"},{"id":"4","name":"In review"},{"id":"5","name":"Done"}'
    for id in $(seq 100 500); do
        statuses+=",{\"id\":\"$id\",\"name\":\"Statut $id\",\"description\":\"$padding\"}"
    done
    stub_output curl.GET.rest-api-2-status "[$statuses]"
    output=$("$STATUS" --check 2>&1)
    assert_eq "0" "$?" "code de sortie : $output"
}

test_jira_check_names_statuses_missing_from_the_board() {
    local output
    jira_config
    jira_board_config
    jira_statuses Closed
    output=$("$STATUS" --check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "« Done »" "statut absent"
    assert_not_contains "$output" "« Ready »" "statut présent"
}

test_jira_check_reports_unreadable_board() {
    local output
    jira_config
    stub_exit curl.GET.rest-agile-1.0-board-12-configuration 22
    output=$("$STATUS" --check 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "board 12 du projet JIRA PROJ illisible" "message"
}

run_tests
