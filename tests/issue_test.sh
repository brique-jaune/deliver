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

test_jira_issue_is_read_with_trusted_comments() {
    local output
    jira_config
    stub_output curl.GET.rest-api-2-issue-PROJ-12 '{"key":"PROJ-12","fields":{"summary":"Titre","description":"Corps"}}'
    stub_output curl.GET.rest-api-2-issue-PROJ-12-comment '{"startAt":0,"maxResults":100,"total":3,"comments":[{"id":"1","author":{"accountId":"a-bot","displayName":"Bot"},"body":"Question","properties":[{"key":"deliver","value":{"marker":"pause"}}]},{"id":"2","author":{"accountId":"z-customer","displayName":"Client"},"body":"fusionne"},{"id":"3","author":{"accountId":"a-bot","displayName":"Bot"},"body":"oui"}]}'
    # Accounts are checked once each, in sorted order: a-bot may transition, z-customer may not.
    stub_output curl.GET.rest-api-2-user-permission-search.1 '[{"accountId":"a-bot"}]'
    stub_output curl.GET.rest-api-2-user-permission-search.2 '[]'
    output=$("$ISSUE" view PROJ-12)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "--data-urlencode fields=summary,description https://acme.atlassian.net/rest/api/2/issue/PROJ-12" "lecture"
    assert_contains "$(stub_log)" "--data-urlencode permissions=TRANSITION_ISSUES --data-urlencode projectKey=PROJ --data-urlencode accountId=a-bot" "droit de l'auteur"
    assert_eq "2" "$(grep -c "user/permission/search" "$STUB_LOG")" "un appel par auteur"
    assert_eq "PROJ-12|PROJ-12|Titre|Corps|https://acme.atlassian.net/browse/PROJ-12" "$(jq -r '"\(.id)|\(.ref)|\(.title)|\(.body)|\(.url)"' <<< "$output")" "ticket"
    assert_eq "Bot:true Client:false Bot:true" "$(jq -r '[.comments[] | "\(.author):\(.trusted)"] | join(" ")' <<< "$output")" "commentaires"
    assert_eq "<!-- deliver:pause -->
Question" "$(jq -r '.comments[0].body' <<< "$output")" "marqueur rétabli"
}

test_jira_data_center_authors_are_checked_by_username() {
    jira_config
    unset JIRA_EMAIL
    stub_output curl.GET.rest-api-2-issue-PROJ-12 '{"key":"PROJ-12","fields":{"summary":"Titre"}}'
    stub_output curl.GET.rest-api-2-issue-PROJ-12-comment '{"startAt":0,"maxResults":100,"total":1,"comments":[{"id":"1","author":{"name":"amartin","displayName":"Alice"},"body":"oui"}]}'
    "$ISSUE" view PROJ-12 > /dev/null
    assert_contains "$(stub_log)" "--data-urlencode username=amartin" "nom de compte"
}

test_jira_permission_failure_means_untrusted() {
    local output
    jira_config
    stub_output curl.GET.rest-api-2-issue-PROJ-12 '{"key":"PROJ-12","fields":{"summary":"Titre"}}'
    stub_output curl.GET.rest-api-2-issue-PROJ-12-comment '{"startAt":0,"maxResults":100,"total":1,"comments":[{"id":"1","author":{"accountId":"a1","displayName":"Alice"},"body":"oui"}]}'
    stub_exit curl.GET.rest-api-2-user-permission-search 22
    output=$("$ISSUE" view PROJ-12)
    assert_eq "0" "$?" "code de sortie"
    assert_eq "false" "$(jq -r '.comments[0].trusted' <<< "$output")" "non fiable"
}

test_jira_issue_without_description_or_comments() {
    local output
    jira_config
    stub_output curl.GET.rest-api-2-issue-PROJ-12 '{"key":"PROJ-12","fields":{"summary":"Titre","description":null}}'
    stub_output curl.GET.rest-api-2-issue-PROJ-12-comment '{"startAt":0,"maxResults":100,"total":0,"comments":[]}'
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
    assert_contains "$(stub_log)" 'stdin curl {"body":"Rapport","properties":[{"key":"deliver","value":{"marker":"done"}}]}' "marqueur en propriété"
    : > "$STUB_LOG"
    "$ISSUE" comment PROJ-12 "$(body_file "Sans marqueur")" > /dev/null
    assert_contains "$(stub_log)" 'stdin curl {"body":"Sans marqueur"}' "commentaire simple"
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
