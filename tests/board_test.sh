#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

BOARD="$BIN_DIR/deliver-board"

fields() {
    stub_output gh.project-field-list '{"fields":[{"id":"F1","name":"Title","type":"ProjectV2Field"},{"id":"F2","name":"Status","type":"ProjectV2SingleSelectField","options":[{"id":"o1","name":"Todo"},{"id":"o2","name":"Done"}]},{"id":"F3","name":"Size","type":"ProjectV2SingleSelectField","options":[{"id":"s1","name":"S"}]}],"totalCount":3}'
}

graphql_options() {
    printf '%s\n' '{"data":{"node":{"options":[{"id":"o1","name":"Todo","color":"GREEN","description":"À prendre"},{"id":"o2","name":"Done","color":"PURPLE","description":""}]}}}' > "$STUB_DIR/gh.api-graphql.1.out"
}

graphql_updated() {
    printf '%s\n' '{"data":{"updateProjectV2Field":{"projectV2Field":{"id":"F2","name":"Status","options":[{"id":"o1","name":"Todo"},{"id":"o2","name":"Done"},{"id":"n1","name":"Ready"},{"id":"n2","name":"Needs human"}]}}}}' > "$STUB_DIR/gh.api-graphql.2.out"
}

mutation_input() {
    sed -n 's/^stdin gh //p' "$STUB_LOG" | jq -c '.variables.input'
}

test_projects_are_listed() {
    local output
    stub_output gh.project-list '{"projects":[{"number":7,"title":"Livraisons","url":"https://github.com/orgs/acme/projects/7","id":"P1","closed":false}],"totalCount":1}'
    output=$("$BOARD" projects acme)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh project list --owner acme --format json" "appel"
    assert_eq '[{"number":7,"title":"Livraisons","url":"https://github.com/orgs/acme/projects/7"}]' "$output" "sortie"
}

test_project_is_created_and_linked() {
    local output
    stub_output gh.project-create '{"number":9,"url":"https://github.com/orgs/acme/projects/9","id":"P9"}'
    output=$("$BOARD" create acme "Livraisons" acme/widgets)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh project create --owner acme --title Livraisons --format json" "création"
    assert_contains "$(stub_log)" "gh project link 9 --owner acme --repo acme/widgets" "lien"
    assert_eq '{"number":9,"url":"https://github.com/orgs/acme/projects/9"}' "$output" "sortie"
}

test_project_created_without_repository_is_not_linked() {
    stub_output gh.project-create '{"number":9,"url":"https://github.com/orgs/acme/projects/9"}'
    "$BOARD" create acme "Livraisons" > /dev/null
    assert_not_contains "$(stub_log)" "gh project link" "aucun lien"
}

test_link_failure_is_reported() {
    local output
    stub_output gh.project-create '{"number":9,"url":"https://github.com/orgs/acme/projects/9"}'
    stub_exit gh.project-link 1
    output=$("$BOARD" create acme "Livraisons" acme/widgets 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "projet 9 de acme créé" "message"
}

test_field_is_described() {
    local output
    fields
    output=$("$BOARD" field acme 7)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh project field-list 7 --owner acme --format json --limit 100" "lecture de tous les champs"
    assert_eq '{"id":"F2","name":"Status","options":[{"id":"o1","name":"Todo"},{"id":"o2","name":"Done"}]}' "$output" "champ Status"
    output=$("$BOARD" field acme 7 Size)
    assert_eq '{"id":"F3","name":"Size","options":[{"id":"s1","name":"S"}]}' "$output" "champ nommé"
}

test_absent_field_fails() {
    local output
    fields
    output=$("$BOARD" field acme 7 Étape 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "champ à choix unique « Étape » absent du projet 7 de acme" "message"
    output=$("$BOARD" field acme 7 Title 2>&1)
    assert_eq "1" "$?" "champ qui n'est pas à choix unique"
}

test_add_options_keeps_existing_ids() {
    local output input
    fields
    graphql_options
    graphql_updated
    output=$("$BOARD" add-options acme 7 Status Ready Done "Needs human" Ready)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh api graphql -f query=" "lecture des options"
    assert_contains "$(stub_log)" "-f id=F2" "nœud du champ"
    input=$(mutation_input)
    assert_eq "F2" "$(jq -r .fieldId <<< "$input")" "champ"
    assert_eq '[{"id":"o1","name":"Todo","color":"GREEN","description":"À prendre"},{"id":"o2","name":"Done","color":"PURPLE","description":""},{"name":"Ready","color":"GRAY","description":""},{"name":"Needs human","color":"GRAY","description":""}]' \
        "$(jq -c .singleSelectOptions <<< "$input")" "options existantes avec leur id, puis les nouvelles"
    assert_contains "$(sed -n 's/^stdin gh //p' "$STUB_LOG")" "updateProjectV2Field" "mutation"
    assert_eq '{"id":"F2","name":"Status","options":[{"id":"o1","name":"Todo"},{"id":"o2","name":"Done"},{"id":"n1","name":"Ready"},{"id":"n2","name":"Needs human"}]}' "$output" "sortie"
}

test_add_options_skips_present_names() {
    local output
    fields
    graphql_options
    output=$("$BOARD" add-options acme 7 Status Todo Done)
    assert_eq "0" "$?" "code de sortie"
    assert_not_contains "$(stub_log)" "--input" "aucune mutation"
    assert_eq '{"id":"F2","name":"Status","options":[{"id":"o1","name":"Todo"},{"id":"o2","name":"Done"}]}' "$output" "champ inchangé"
}

test_add_options_on_absent_field_fails() {
    local output
    fields
    output=$("$BOARD" add-options acme 7 Étape Ready 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "« Étape » absent" "message"
    assert_not_contains "$(stub_log)" "gh api graphql" "aucun appel GraphQL"
}

test_add_options_aborts_on_unreadable_options() {
    local output
    fields
    printf '%s\n' '{"data":{"node":null}}' > "$STUB_DIR/gh.api-graphql.1.out"
    output=$("$BOARD" add-options acme 7 Status Ready 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_not_contains "$(stub_log)" "--input" "aucune mutation"
}

test_add_options_reports_mutation_failure() {
    local output
    fields
    graphql_options
    printf '1\n' > "$STUB_DIR/gh.api-graphql.2.exit"
    output=$("$BOARD" add-options acme 7 Status Ready 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "ajout des options au champ « Status » en échec" "message"
}

test_usage_is_shown_on_bad_arguments() {
    local output
    output=$("$BOARD" 2>&1)
    assert_eq "1" "$?" "sans argument"
    assert_contains "$output" "usage" "usage"
    "$BOARD" add-options acme 7 Status > /dev/null 2>&1
    assert_eq "1" "$?" "sans nom d'option"
    assert_eq "" "$(stub_log)" "aucun appel"
}

run_tests
