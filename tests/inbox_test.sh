#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

INBOX="$BIN_DIR/deliver-inbox"
COLLECT="$BIN_DIR/deliver-collect"

inbox() {
    echo "$XDG_STATE_HOME/deliver/inbox"
}

test_add_writes_one_file_per_issue() {
    "$INBOX" add Acme/Widgets 68 webhook
    "$INBOX" add acme/widgets 68 sweep "In progress"
    assert_eq "acme__widgets__68" "$(cd "$(inbox)" && find . -maxdepth 1 -type f | sed 's|^\./||')" "un seul fichier"
    assert_eq "2" "$(wc -l < "$(inbox)/acme__widgets__68")" "deux signaux"
    [[ "$(head -n 1 "$(inbox)/acme__widgets__68")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\ webhook$ ]] || fail "ligne sans colonne : $(head -n 1 "$(inbox)/acme__widgets__68")"
    [[ "$(tail -n 1 "$(inbox)/acme__widgets__68")" =~ \ sweep\ In\ progress$ ]] || fail "ligne avec colonne : $(tail -n 1 "$(inbox)/acme__widgets__68")"
}

test_add_keeps_underscores_of_the_repository() {
    local output
    "$INBOX" add acme/my__repo 7 webhook
    output=$("$INBOX" list)
    assert_contains "$output" "acme/my__repo#7	" "nom relu"
}

test_add_refuses_bad_input() {
    local code
    for args in "acme 1 webhook" "acme/widgets x webhook" "acme/widgets 0 webhook" "acme/widgets 1 web/hook" "ac_me/widgets 1 webhook" \
        "acme/.. 1 webhook" "acme/. 1 webhook" "acme/widgets 99999999999999999999 webhook" "acme/widgets 1234567890 webhook"; do
        code=0
        # shellcheck disable=SC2086
        "$INBOX" add $args > /dev/null 2>&1 || code=$?
        assert_eq "1" "$code" "refus de « $args »"
    done
    [ ! -d "$(inbox)" ] || assert_eq "" "$(find "$(inbox)" -type f)" "rien d'écrit"
}

test_list_shows_the_last_signal() {
    "$INBOX" add acme/widgets 68 webhook
    "$INBOX" add acme/widgets 9 sweep Ready
    assert_contains "$("$INBOX" list)" "acme/widgets#9	" "issue 9"
    assert_contains "$("$INBOX" list)" "sweep Ready" "dernier signal"
}

test_list_shows_items_being_processed() {
    "$INBOX" add acme/widgets 68 webhook
    mkdir -p "$(inbox)/processing"
    mv "$(inbox)/acme__widgets__68" "$(inbox)/processing/"
    echo junk > "$(inbox)/processing/notes.txt"
    echo junk > "$(inbox)/processing/.hidden"
    echo junk > "$(inbox)/processing/acme__widgets__99999999999999999999"
    assert_contains "$("$INBOX" list)" "acme/widgets#68	" "issue prise"
    assert_contains "$("$INBOX" list)" "webhook (en cours de traitement)" "état"
    assert_eq "1" "$("$INBOX" list | wc -l)" "fichiers étrangers ignorés"
}

test_collect_fails_when_the_done_issues_cannot_be_read() {
    local code=0
    stub_repo
    "$BIN_DIR/deliver-repos" add "$SANDBOX/main" > /dev/null
    add_worktree deliver-90 > /dev/null
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 Ready)")"
    stub_exit gh.api-graphql.2 1
    "$COLLECT" boards > /dev/null 2>&1 || code=$?
    assert_eq "1" "$code" "code de sortie"
    [ -f "$(inbox)/acme__widgets__68" ] || fail "issues actives déposées quand même"
}

test_collect_skips_a_path_that_is_no_repository() {
    local output
    mkdir -p "$SANDBOX/plain/.claude" "$XDG_CONFIG_HOME/deliver"
    cp "$CONFIG" "$SANDBOX/plain/.claude/deliver.json"
    printf '%s\t%s\n' "$SANDBOX/plain" "acme/plain" > "$XDG_CONFIG_HOME/deliver/repos"
    output=$("$COLLECT" boards 2>&1)
    assert_contains "$output" "acme/plain ignoré : $SANDBOX/plain n'est pas un dépôt Git" "signalé"
    assert_not_contains "$(stub_log)" "gh api" "board non lu"
}

test_usage() {
    local code=0
    "$INBOX" add acme/widgets > /dev/null 2>&1 || code=$?
    assert_eq "1" "$code" "code de sortie"
}

register() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\t%s\n' "$SANDBOX/main" "acme/widgets" > "$XDG_CONFIG_HOME/deliver/repos"
}

test_collect_puts_active_issues_in_the_inbox() {
    register
    stub_output gh.api-graphql "$(items_page "$(item_node 68 Ready)" "$(item_node 69 "In progress")" "$(item_node 70 "Needs human")" "$(item_node 71 "In review")" "$(item_node 72 Done)" "$(item_node 73 Backlog)" "$(item_node 74 Ready acme/other)")"
    "$COLLECT" boards
    assert_eq "0" "$?" "code de sortie"
    assert_eq "acme__widgets__68 acme__widgets__69 acme__widgets__70 acme__widgets__71" "$(cd "$(inbox)" && find . -maxdepth 1 -type f | sed 's|^\./||' | sort | tr '\n' ' ' | sed 's/ $//')" "colonnes actives du dépôt"
    assert_contains "$(cat "$(inbox)/acme__widgets__69")" " sweep In progress" "colonne notée"
    assert_contains "$(stub_log)" "$(items_call "is:issue is:open repo:acme/widgets")" "filtre"
}

test_collect_puts_done_issues_with_a_worktree() {
    register
    add_worktree deliver-72 > /dev/null
    stub_output gh.api-graphql "$(items_page "$(item_node 72 Done)" "$(item_node 75 Done)")"
    "$COLLECT" boards
    [ -f "$(inbox)/acme__widgets__72" ] || fail "issue terminée avec worktree"
    [ ! -e "$(inbox)/acme__widgets__75" ] || fail "issue terminée sans worktree"
    assert_contains "$(stub_log)" "$(items_call 'is:issue repo:acme/widgets "Status":"Done"')" "issues terminées lues"
}

test_collect_reports_an_unreadable_board() {
    local output code=0
    register
    stub_exit gh.api-graphql 1
    output=$("$COLLECT" boards 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "lecture du projet 7 de acme en échec" "message"
}

test_collect_without_repository() {
    assert_contains "$("$COLLECT" boards)" "aucun dépôt suivi" "compte rendu"
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_collect_puts_to_define_issues_only_when_configured() {
    register
    stub_output gh.api-graphql "$(items_page "$(item_node 68 "To be defined")" "$(item_node 69 Backlog)")"
    "$COLLECT" boards
    [ ! -f "$(inbox)/acme__widgets__68" ] || fail "colonne sans rôle ignorée"
    config_set '.statuses.toDefine = "To be defined" | .statuses.backlog = "Backlog"'
    "$COLLECT" boards
    assert_contains "$(cat "$(inbox)/acme__widgets__68" 2>/dev/null)" " sweep To be defined" "issue à définir déposée"
    [ ! -f "$(inbox)/acme__widgets__69" ] || fail "backlog pas balayé"
}

run_tests
