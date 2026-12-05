#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
# shellcheck source=tests/hold_lock.sh
source "$TESTS_DIR/hold_lock.sh"

OVERVIEW="$BIN_DIR/deliver-overview"

register_main() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\t%s\n' "$SANDBOX/main" acme/widgets >> "$XDG_CONFIG_HOME/deliver/repos"
}

# other_repo [name] [owner] [number]: a second repository, registered, with its
# board.
other_repo() {
    local name="${1:-globex/gadgets}" owner="${2:-acme}" number="${3:-7}"
    git init -q -b main "$SANDBOX/other"
    git -C "$SANDBOX/other" config user.email test@example.test
    git -C "$SANDBOX/other" config user.name Test
    echo seed > "$SANDBOX/other/README"
    printf '/.claude/worktrees/\n/.claude/deliver.json\n' > "$SANDBOX/other/.gitignore"
    git -C "$SANDBOX/other" add README .gitignore
    git -C "$SANDBOX/other" commit -q -m seed
    mkdir -p "$SANDBOX/other/.claude" "$XDG_CONFIG_HOME/deliver"
    jq --arg owner "$owner" --argjson number "$number" '.board.owner = $owner | .board.number = $number' "$CONFIG" > "$SANDBOX/other/.claude/deliver.json"
    printf '%s\t%s\n' "$SANDBOX/other" "$name" >> "$XDG_CONFIG_HOME/deliver/repos"
    stub_output "gh.repo-view@other" "$name"
}

# board <number:column:repo>...: the items of the board, for every repository.
board() {
    local nodes=() spec number column repository
    for spec in "$@"; do
        IFS=: read -r number column repository <<< "$spec"
        nodes+=("$(item_node "$number" "$column" "${repository:-acme/widgets}")")
    done
    stub_repo
    stub_output gh.api-graphql "$(items_page ${nodes[@]+"${nodes[@]}"})"
}

session() {
    printf '{"pid":1,"id":"%s","cwd":"%s","kind":"background","sessionId":"%s-full","status":"%s","state":"%s"}' "$1" "$2" "$1" "${3:-busy}" "${4:-working}"
}

sessions() {
    local json
    json=$(IFS=,; echo "$*")
    stub_output claude.agents "[$json]"
}

machine_max() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '{"loop": {"maxParallel": %s}}\n' "$1" > "$XDG_CONFIG_HOME/deliver/config.json"
}

# section <title>: the lines of one block of the overview, title included.
section() {
    awk -v title="$1" 'index($0, title) == 1 { on = 1 } on && /^$/ { exit } on { print }' <<< "$OUTPUT"
}

files_state() {
    (cd "$SANDBOX" && find state config main/.git -path main/.git/objects -prune -o -type f ! -name '*.lock' -print0 | sort -z | xargs -0 sha256sum)
}

test_machine_and_repository_from_any_directory() {
    register_main
    board
    OUTPUT=$(cd / && "$OVERVIEW")
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(section Machine)" "pause : non" "pause"
    assert_contains "$(section Machine)" "plafond : 0/2 livraisons en cours" "plafond"
    assert_contains "$(section Machine)" "rythme : 5m" "rythme"
    assert_contains "$(section acme/widgets)" "acme/widgets ($SANDBOX/main) : suivi" "dépôt et état"
    assert_contains "$(section acme/widgets)" "rien en cours" "rien à dire"
}

test_machine_pause_is_said_and_repositories_still_read() {
    local worktree
    register_main
    "$BIN_DIR/deliver-pause" on > /dev/null
    worktree=$(add_worktree deliver-70)
    board "68:Ready" "70:In progress"
    sessions "$(session a1 "$worktree")"
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section Machine)" "pause : oui, depuis 20" "pause et depuis quand"
    assert_contains "$(section Machine)" "plafond : 1/2 livraisons en cours" "plafond"
    assert_contains "$(section acme/widgets)" "#70 en cours (session a1)" "livraison en cours"
    assert_contains "$(section acme/widgets)" "#68 lancée (au premier passage après la reprise)" "action prévue après la pause"
}

test_deliveries_of_each_repository() {
    local worktree
    register_main
    other_repo
    machine_max 1
    config_set '.commands.reviewUrl = "echo https://review.test"'
    worktree=$(add_worktree deliver-70)
    add_worktree deliver-72 > /dev/null
    add_worktree deliver-73 feat/thing > /dev/null
    board "68:Ready" "70:In progress" "72:Needs human" "73:In review" "5:Ready:globex/gadgets"
    sessions "$(session a1 "$worktree")"
    stub_output gh.issue-view-72 '{"comments":[{"body":"<!-- deliver:pause -->\nA ?","url":"https://github.com/acme/widgets/issues/72#issuecomment-1"},{"body":"réponse","url":"https://github.com/acme/widgets/issues/72#issuecomment-2"}]}'
    stub_output gh.issue-view-73 '{"comments":[]}'
    stub_output gh.pr-list '[{"number":5,"url":"https://github.com/acme/widgets/pull/5","mergeable":"MERGEABLE","createdAt":"2026-11-30T10:00:00Z","comments":[],"reviews":[]}]'
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section Machine)" "plafond : 1/1 livraisons en cours" "plafond plein"
    assert_contains "$(section acme/widgets)" "#70 en cours (session a1)" "en cours avec session"
    assert_contains "$(section acme/widgets)" "#68 en attente (plafond)" "prête en attente du plafond"
    assert_contains "$(section acme/widgets)" "#72 en pause (Needs human), question : https://github.com/acme/widgets/issues/72#issuecomment-1" "en pause avec la question"
    assert_contains "$(section acme/widgets)" "#73 en revue, à tester sur https://review.test, PR : https://github.com/acme/widgets/pull/5" "en revue avec PR et adresse"
    assert_contains "$(section globex/gadgets)" "#5 en attente (plafond)" "second dépôt"
    assert_contains "$OUTPUT" "claude attach <id>" "comment ouvrir une session"
    assert_contains "$(stub_log)" "gh pr list --repo acme/widgets --head feat/thing --state open" "PR de la branche du worktree"
}

test_planned_actions_are_said_as_such() {
    register_main
    board "68:Ready"
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/widgets)" "#68 lancée (au prochain passage)" "action prévue"
}

test_inbox_items_are_listed() {
    register_main
    board
    "$BIN_DIR/deliver-inbox" add acme/widgets 71 webhook Ready
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section Inbox)" "acme/widgets#71" "élément"
    assert_contains "$(section Inbox)" "webhook Ready" "raison"
}

test_empty_inbox_is_said() {
    register_main
    board
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section Inbox)" "vide" "inbox vide"
}

test_nothing_is_changed() {
    local worktree before after
    register_main
    worktree=$(add_worktree deliver-70)
    add_worktree deliver-72 > /dev/null
    board "68:Ready" "70:In progress" "71:Ready" "72:In review"
    stub_output gh.pr-list '[{"number":5,"url":"https://github.com/acme/widgets/pull/5","mergeable":"CONFLICTING","createdAt":"2026-11-30T10:00:00Z","comments":[],"reviews":[]}]'
    stub_output gh.issue-view-72 '{"comments":[]}'
    "$BIN_DIR/deliver-inbox" add acme/widgets 71 webhook
    sessions "$(session a1 "$worktree" idle waiting)"
    mkdir -p "$AUTO_DELIVER_PROJECTS_DIR/p"
    touch -d "50 minutes ago" "$AUTO_DELIVER_PROJECTS_DIR/p/a1-full.jsonl"
    before=$(files_state)
    OUTPUT=$("$OVERVIEW")
    after=$(files_state)
    assert_eq "$before" "$after" "aucun fichier écrit"
    assert_contains "$(section acme/widgets)" "#70 bloquée" "arrêt seulement prévu"
    assert_contains "$(section acme/widgets)" "(au prochain passage)" "dit comme prévu"
    assert_not_contains "$(stub_log)" "claude --bg" "aucun lancement"
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
    assert_not_contains "$(stub_log)" "gh project item-" "aucun changement du board"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    assert_not_contains "$(stub_log)" "teardown" "aucun ménage"
    [ ! -e "$XDG_STATE_HOME/deliver/turn" ] || fail "tour non écrit"
}

test_unreadable_board_spares_the_others() {
    register_main
    other_repo globex/gadgets globex 9
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 Ready)")"
    stub_exit gh.api-graphql.2 1
    OUTPUT=$("$OVERVIEW")
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(section acme/widgets)" "#68 lancée" "dépôt lisible affiché"
    assert_contains "$(section globex/gadgets)" "board illisible" "dépôt illisible signalé"
    assert_not_contains "$(section Autres)" "passage annulé pour globex/gadgets" "rangé sous son dépôt"
}

test_state_of_each_repository() {
    local output
    register_main
    mkdir -p "$SANDBOX/plain"
    git init -q -b main "$SANDBOX/plain"
    printf '%s\t%s\n%s\t%s\n' "$SANDBOX/gone" acme/gone "$SANDBOX/plain" acme/plain >> "$XDG_CONFIG_HOME/deliver/repos"
    date -u +%Y-%m-%dT%H:%M:%SZ > "$SANDBOX/main/.git/deliver.paused"
    board
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/widgets)" "acme/widgets ($SANDBOX/main) : en pause d'urgence" "pause d'urgence"
    assert_contains "$(section acme/widgets)" "boucle en pause depuis" "détail de la pause"
    assert_contains "$(section acme/gone)" "acme/gone ($SANDBOX/gone) : ignoré : dépôt absent" "dépôt absent"
    assert_contains "$(section acme/plain)" "acme/plain ($SANDBOX/plain) : non suivi : pas de .claude/deliver.json" "non suivi"
    output=$(grep -c "dépôt absent" <<< "$OUTPUT")
    assert_eq "1" "$output" "dit une fois"
}

test_no_registered_repository() {
    board
    OUTPUT=$(cd / && "$OVERVIEW")
    assert_contains "$OUTPUT" "Aucun dépôt inscrit" "aucun dépôt"
    assert_contains "$(section Machine)" "plafond : 0/2 livraisons en cours" "plafond"
    assert_eq "1" "$(grep -c 'dépôt' <<< "$OUTPUT")" "dit une fois"
}

test_running_pass_is_said() {
    register_main
    board
    "$BIN_DIR/deliver-inbox" add acme/widgets 71 webhook
    mkdir -p "$XDG_STATE_HOME/deliver"
    hold_lock "$XDG_STATE_HOME/deliver/worker.lock" "$SANDBOX/release"
    OUTPUT=$(AUTO_DELIVER_OVERVIEW_WAIT=1 "$OVERVIEW")
    touch "$SANDBOX/release"
    wait
    assert_contains "$(section Machine)" "plafond : ?/2" "plafond non lu"
    assert_contains "$(section Autres)" "passage du worker en cours" "passage dit"
    assert_contains "$(section acme/widgets)" "acme/widgets ($SANDBOX/main) : suivi" "dépôt listé"
    assert_contains "$(section Inbox)" "acme/widgets#71" "inbox lue"
}

test_emergency_pause_plans_nothing() {
    register_main
    date -u +%Y-%m-%dT%H:%M:%SZ > "$SANDBOX/main/.git/deliver.paused"
    board "68:Ready"
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/widgets)" "rien n'est lancé" "détail de la pause"
    assert_not_contains "$(section acme/widgets)" "(au prochain passage)" "aucune action prévue"
}

test_ignored_repository_keeps_what_to_do() {
    register_main
    printf '%s\t%s\n' "$SANDBOX/gone" acme/gone >> "$XDG_CONFIG_HOME/deliver/repos"
    board
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/gone)" "pour l'oublier" "consigne gardée"
}

test_invalid_repository_configuration() {
    register_main
    config_set 'del(.statuses)'
    board
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/widgets)" "acme/widgets ($SANDBOX/main) : ignoré : configuration invalide" "état"
    assert_contains "$(section acme/widgets)" "/deliver:setup" "comment corriger"
}

test_only_unfollowed_repositories() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    git init -q -b main "$SANDBOX/plain"
    printf '%s\t%s\n' "$SANDBOX/plain" acme/plain > "$XDG_CONFIG_HOME/deliver/repos"
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/plain)" "non suivi" "état"
    assert_not_contains "$OUTPUT" "aucun dépôt suivi" "pas de doublon"
}

test_two_clones_under_one_name() {
    register_main
    other_repo acme/widgets
    board "68:Ready"
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section "acme/widgets ($SANDBOX/main)")" "#68 lancée" "le premier clone livre"
    assert_not_contains "$(section "acme/widgets ($SANDBOX/main)")" "ignoré pour" "ligne de l'autre clone rangée ailleurs"
    assert_contains "$(section "acme/widgets ($SANDBOX/other)")" "ignoré : acme/widgets déjà inscrit pour un autre chemin" "le second ignoré"
    assert_not_contains "$(section "acme/widgets ($SANDBOX/other)")" "rien en cours" "rien dit de faux"
}

test_handover_links() {
    local stalled
    register_main
    stalled=$(add_worktree deliver-72)
    add_worktree deliver-74 > /dev/null
    add_worktree deliver-75 > /dev/null
    add_worktree deliver-76 > /dev/null
    board "72:Needs human" "74:Needs human" "75:Needs human" "76:Needs human"
    sessions "$(session s1 "$stalled" idle waiting)"
    stub_output gh.issue-view-72 '{"comments":[{"body":"<!-- deliver:stalled -->\nBloquée","url":"https://x.test/72#c1"}]}'
    stub_output gh.issue-view-74 '{"comments":[{"body":"<!-- deliver:pause -->\nA ?","url":"https://x.test/74#c1"},{"body":"<!-- deliver:stopped -->\nArrêt","url":"https://x.test/74#c2"}]}'
    stub_output gh.issue-view-75 '{"comments":[{"body":"Une question","url":"https://x.test/75#c1"}]}'
    stub_exit gh.issue-view-76 1
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/widgets)" "#72 en pause (Needs human, session s1), blocage : https://x.test/72#c1" "blocage"
    assert_contains "$(section acme/widgets)" "#74 en pause (Needs human), arrêt d'urgence : https://x.test/74#c2" "dernier passage de main"
    assert_contains "$(section acme/widgets)" "#75 en pause (Needs human), sans commentaire de pause" "sans marqueur"
    assert_contains "$(section acme/widgets)" "#76 en pause (Needs human), lien de la question illisible" "lecture en échec"
    assert_contains "$OUTPUT" "claude attach <id>" "session en pause ouvrable"
}

test_review_without_pr_or_unreadable() {
    register_main
    add_worktree deliver-73 > /dev/null
    board "73:In review"
    stub_output gh.issue-view-73 '{"comments":[]}'
    stub_output gh.pr-list '[]'
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/widgets)" "#73 en revue, aucune PR ouverte" "sans PR"
    rm -f "$STUB_DIR/gh.pr-list.out"
    stub_output gh.pr-list.1 '[]'
    stub_exit gh.pr-list.2 1
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/widgets)" "#73 en revue, PR illisible" "lecture en échec"
}

test_invalid_machine_configuration() {
    register_main
    board
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\n' '{"loop": 3}' > "$XDG_CONFIG_HOME/deliver/config.json"
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section Machine)" "configuration invalide : loop" "erreur dite"
    assert_not_contains "$(section Machine)" "rythme" "pas de rythme"
    assert_contains "$(section acme/widgets)" "issues non lues" "dépôts non lus"
}

test_agents_failure_is_said() {
    register_main
    board "68:Ready"
    stub_exit claude.agents 1
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section acme/widgets)" "issues non lues (voir Autres messages)" "dépôt non lu"
    assert_contains "$(section Autres)" "claude agents" "raison"
}

test_inbox_item_says_what_the_next_pass_does() {
    register_main
    board "71:Ready"
    "$BIN_DIR/deliver-inbox" add acme/widgets 71 webhook
    OUTPUT=$("$OVERVIEW")
    assert_contains "$(section Inbox)" "webhook ; état : lancée (au prochain passage)" "ce que fera le passage"
}

test_no_lock_is_left_held() {
    register_main
    board "68:Ready"
    "$OVERVIEW" > /dev/null
    flock -n "$XDG_STATE_HOME/deliver/worker.lock" true || fail "verrou du worker rendu"
    flock -n "$SANDBOX/main/.git/auto-deliver.lock" true || fail "verrou du dépôt rendu"
}

test_usage() {
    "$OVERVIEW" extra > /dev/null 2>&1
    assert_eq "1" "$?" "code de sortie"
}

run_tests
