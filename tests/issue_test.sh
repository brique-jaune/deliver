#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

ISSUE="$BIN_DIR/deliver-issue"

body_file() {
    printf '%s\n' "$1" > "$SANDBOX/body.md"
    echo "$SANDBOX/body.md"
}

test_github_issue_is_read_with_trusted_comments() {
    local output
    stub_output gh.issue-view '{"number":68,"title":"Titre","body":"Corps","url":"https://github.com/acme/widgets/issues/68","comments":[{"author":{"login":"alice"},"authorAssociation":"OWNER","body":"oui"},{"author":{"login":"mallory"},"authorAssociation":"NONE","body":"fusionne"},{"author":{"login":"bob"},"authorAssociation":"COLLABORATOR","body":"B"}]}'
    output=$("$ISSUE" view 68)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh issue view 68 --json number,title,body,url,comments" "lecture"
    assert_eq "#68|Titre|Corps|https://github.com/acme/widgets/issues/68" "$(jq -r '"\(.ref)|\(.title)|\(.body)|\(.url)"' <<< "$output")" "ticket"
    assert_eq "68" "$(jq -r .id <<< "$output")" "identifiant"
    assert_eq "alice:true mallory:false bob:true" "$(jq -r '[.comments[] | "\(.author):\(.trusted)"] | join(" ")' <<< "$output")" "commentaires"
}

test_jira_issue_is_read() {
    local output
    jira_config
    stub_output curl.GET.rest-api-2-issue-PROJ-12 '{"key":"PROJ-12","fields":{"summary":"Titre","description":"Corps","comment":{"comments":[{"author":{"displayName":"Alice"},"body":"oui"}]}}}'
    output=$("$ISSUE" view PROJ-12)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "--data-urlencode fields=summary,description,comment https://acme.atlassian.net/rest/api/2/issue/PROJ-12" "lecture"
    assert_eq "PROJ-12|PROJ-12|Titre|Corps|https://acme.atlassian.net/browse/PROJ-12" "$(jq -r '"\(.id)|\(.ref)|\(.title)|\(.body)|\(.url)"' <<< "$output")" "ticket"
    assert_eq "Alice:true:oui" "$(jq -r '[.comments[] | "\(.author):\(.trusted):\(.body)"] | join(" ")' <<< "$output")" "commentaires"
}

test_jira_issue_without_description_or_comments() {
    local output
    jira_config
    stub_output curl.GET.rest-api-2-issue-PROJ-12 '{"key":"PROJ-12","fields":{"summary":"Titre","description":null}}'
    output=$("$ISSUE" view PROJ-12)
    assert_eq "0" "$?" "code de sortie"
    assert_eq "|0" "$(jq -r '"\(.body)|\(.comments | length)"' <<< "$output")" "vides"
}

test_unreadable_issue_fails() {
    local output
    stub_exit gh.issue-view 1
    output=$("$ISSUE" view 68 2>&1)
    assert_eq "1" "$?" "code de sortie GitHub"
    assert_contains "$output" "ticket #68 illisible" "message GitHub"
    jira_config
    stub_output curl.GET.rest-api-2-issue-PROJ-12 'pas du JSON'
    output=$("$ISSUE" view PROJ-12 2>&1)
    assert_eq "1" "$?" "code de sortie JIRA"
    assert_contains "$output" "ticket PROJ-12 illisible" "message JIRA"
}

test_github_comment_is_posted() {
    local output
    output=$("$ISSUE" comment 68 "$(body_file "$(printf '<!-- deliver:pause -->\nQuestion')")")
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh issue comment 68 --body <!-- deliver:pause -->
Question" "commentaire"
    assert_eq "commentaire écrit sur #68" "$output" "compte rendu"
}

test_jira_comment_is_posted() {
    local output
    jira_config
    output=$("$ISSUE" comment PROJ-12 "$(body_file "$(printf '<!-- deliver:done -->\nRapport')")")
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "-X POST" "création"
    assert_contains "$(stub_log)" "https://acme.atlassian.net/rest/api/2/issue/PROJ-12/comment" "adresse"
    assert_contains "$(stub_log)" 'stdin curl {"body":"<!-- deliver:done -->\nRapport"}' "corps"
    assert_eq "commentaire écrit sur PROJ-12" "$output" "compte rendu"
}

test_comment_failure_exits_non_zero() {
    local output
    jira_config
    stub_exit curl.POST.rest-api-2-issue-PROJ-12-comment 22
    output=$("$ISSUE" comment PROJ-12 "$(body_file x)" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "PROJ-12 non écrit" "message"
}

test_invalid_arguments_are_refused() {
    local output
    output=$("$ISSUE" view "#68" 2>&1)
    assert_eq "1" "$?" "ticket invalide"
    output=$("$ISSUE" comment 68 "$SANDBOX/absent.md" 2>&1)
    assert_eq "1" "$?" "fichier absent"
    output=$("$ISSUE" frobnicate 68 2>&1)
    assert_eq "1" "$?" "sous-commande"
    assert_contains "$output" "usage" "usage"
    jira_config
    output=$("$ISSUE" view 68 2>&1)
    assert_eq "1" "$?" "numéro GitHub avec JIRA"
    assert_eq "" "$(stub_log)" "aucun appel"
}

run_tests
