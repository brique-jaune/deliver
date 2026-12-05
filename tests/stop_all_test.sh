#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

STOP="$BIN_DIR/deliver-stop"

machine_pause_path() {
    echo "$XDG_STATE_HOME/deliver/paused"
}

repo_pause_path() {
    echo "$SANDBOX/$1/.git/deliver.paused"
}

# A second configured repository, next to the main one: $SANDBOX/<name>.
other_repo() {
    local name="$1"
    git init -q -b main "$SANDBOX/$name"
    git -C "$SANDBOX/$name" config user.email test@example.test
    git -C "$SANDBOX/$name" config user.name Test
    printf '/.claude/worktrees/\n/.claude/deliver.json\n' > "$SANDBOX/$name/.gitignore"
    git -C "$SANDBOX/$name" add .gitignore
    git -C "$SANDBOX/$name" commit -q -m seed
    mkdir -p "$SANDBOX/$name/.claude" "$SANDBOX/$name/src"
    cp "$CONFIG" "$SANDBOX/$name/.claude/deliver.json"
}

repo_worktree() {
    git -C "$SANDBOX/$1" worktree add -q -b "worktree-$2" "$SANDBOX/$1/.claude/worktrees/$2" main
    echo "$SANDBOX/$1/.claude/worktrees/$2"
}

# register <directory> <owner>/<repo>...: the registry of the machine, in order.
register() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    : > "$XDG_CONFIG_HOME/deliver/repos"
    while [ "$#" -gt 0 ]; do
        printf '%s\t%s\n' "$1" "$2" >> "$XDG_CONFIG_HOME/deliver/repos"
        shift 2
    done
}

# board <directory> <owner>/<repo> <N>:<column>...: the open issues the board
# gives for the repository of that directory.
board() {
    local place="$1" name="$2" nodes=() spec
    shift 2
    for spec in "$@"; do
        nodes+=("$(item_node "${spec%%:*}" "${spec#*:}" "$name")")
    done
    stub_output "gh.repo-view@$place" "$name"
    stub_output "gh.api-graphql@$place" "$(items_page "${nodes[@]}")"
}

# session <id> <cwd> <name> <kind> <status> <state>
session() {
    printf '{"pid":1,"id":"%s","cwd":"%s","kind":"%s","name":"%s","sessionId":"%s-full","status":"%s","state":"%s"}' "$1" "$2" "$4" "$3" "$1" "$5" "$6"
}

sessions() {
    local json
    json=$(IFS=,; echo "$*")
    stub_output claude.agents "[$json]"
}

# Runs the global stop from outside any repository.
stop_all() {
    (cd / && unset AUTO_DELIVER_ROOT && "$STOP" --all "$@" 2>&1)
}

two_repositories() {
    other_repo gadgets
    register "$SANDBOX/gadgets" acme/gadgets "$SANDBOX/main" acme/widgets
    mkdir -p "$SANDBOX/main/src"
    stub_output gh.pr-list '[]'
    stub_output gh.issue-view "https://github.com/acme/any/issues/1"
}

test_all_pauses_the_machine_and_stops_every_tracked_repository() {
    local widgets gadgets outsider output code=0
    two_repositories
    widgets=$(add_worktree deliver-68)
    gadgets=$(repo_worktree gadgets deliver-6)
    other_repo outside
    outsider=$(repo_worktree outside deliver-9)
    board main acme/widgets "68:In progress" "70:Ready"
    board gadgets acme/gadgets "5:In progress" "6:Ready"
    sessions "$(session a1 "$widgets" "deliver #68" background busy working)" \
        "$(session a2 "$SANDBOX/main/src" "deliver widgets#70" background busy working)" \
        "$(session a3 "$SANDBOX/main" "deliver gadgets#5" background busy working)" \
        "$(session b1 "$SANDBOX/gadgets/src" "deliver gadgets#5" background busy working)" \
        "$(session b2 "$gadgets" "deliver #6" background idle "done")" \
        "$(session c1 "$outsider" "deliver #9" background busy working)" \
        "$(session c2 "$SANDBOX/outside" "deliver outside#10" background busy working)"
    output=$(stop_all) || code=$?
    assert_eq "0" "$code" "code de sortie"
    [ -f "$(machine_pause_path)" ] || fail "pause de la machine absente"
    assert_contains "$output" "machine en pause ($(machine_pause_path))" "pause de la machine annoncée"
    assert_contains "$(stub_log)" "claude stop a1" "worktree de widgets"
    assert_contains "$(stub_log)" "claude stop a2" "nom deliver widgets#N"
    assert_contains "$(stub_log)" "claude stop b1" "nom deliver gadgets#N"
    assert_contains "$(stub_log)" "claude stop b2" "ancien nom deliver #N"
    assert_not_contains "$(stub_log)" "claude stop a3" "session de widgets au nom d'un autre dépôt gardée"
    assert_not_contains "$(stub_log)" "claude stop c1" "dépôt non inscrit gardé"
    assert_not_contains "$(stub_log)" "claude stop c2" "dépôt non inscrit gardé"
    assert_contains "$output" "acme/widgets : #68 : session a1 arrêtée, issue en « Needs human »" "68"
    assert_contains "$output" "acme/widgets : #70 : session a2 arrêtée, issue en « Needs human »" "70"
    assert_contains "$output" "acme/gadgets : #5 : session b1 arrêtée, issue en « Needs human »" "5"
    assert_contains "$output" "acme/gadgets : #6 : session b2 arrêtée, issue en « Needs human »" "6"
    assert_contains "$(stub_log)" "gh issue comment 68 --body <!-- deliver:stopped -->" "commentaire sur 68"
    assert_contains "$(stub_log)" "gh issue comment 5 --body <!-- deliver:stopped -->" "commentaire sur 5"
    assert_contains "$(stub_log)" "par un arrêt d'urgence de la machine (\`deliver-stop --all\`)" "arrêt global nommé"
    assert_contains "$(stub_log)" "lève la pause de la machine (\`/deliver:auto resume\`)" "consigne de reprise de la machine"
    assert_contains "$(stub_log)" "remets le ticket en « Ready »" "colonne de relance"
    [ ! -e "$(repo_pause_path main)" ] || fail "pause de widgets encore là"
    [ ! -e "$(repo_pause_path gadgets)" ] || fail "pause de gadgets encore là"
    assert_contains "$output" "acme/widgets : pause du dépôt retirée" "levée de la pause de widgets annoncée"
    assert_contains "$output" "acme/widgets : pause posée ($(repo_pause_path main))" "pause du dépôt annoncée"
    assert_contains "$output" "acme/widgets : Rien n'a été supprimé ni poussé. Issues coupées ou mises en attente à remettre en « Ready »" "fin de l'arrêt du dépôt"
    assert_contains "$output" "acme/widgets : en place : deliver-68, branche worktree-deliver-68" "ce qui reste dans widgets"
    assert_contains "$output" "acme/gadgets : en place : deliver-6, branche worktree-deliver-6" "ce qui reste dans gadgets"
    assert_contains "$output" "2 dépôts arrêtés" "bilan"
    assert_contains "$output" "/deliver:auto resume" "reprise"
    if [ ! -d "$widgets" ] || [ ! -d "$gadgets" ]; then fail "worktree supprimé"; fi
    git -C "$SANDBOX/gadgets" rev-parse -q --verify worktree-deliver-6 > /dev/null || fail "branche supprimée"
    assert_not_contains "$(stub_log)" "gh pr close" "aucune PR fermée"
    assert_not_contains "$(stub_log)" "fd9-inherited" "descripteur du verrou non transmis"
}

test_gadgets_is_stopped_before_widgets_in_registry_order() {
    local output
    two_repositories
    board main acme/widgets
    board gadgets acme/gadgets
    sessions
    output=$(stop_all)
    [ "$(grep -n '^acme/gadgets : ' <<< "$output" | head -n 1 | cut -d: -f1)" -lt "$(grep -n '^acme/widgets : ' <<< "$output" | head -n 1 | cut -d: -f1)" ] \
        || fail "ordre du registre : $output"
}

test_a_failed_repository_does_not_prevent_the_others() {
    local widgets gadgets output code=0
    two_repositories
    widgets=$(add_worktree deliver-68)
    gadgets=$(repo_worktree gadgets deliver-6)
    board main acme/widgets "68:In progress"
    stub_output gh.repo-view@gadgets acme/gadgets
    stub_output gh.api-graphql@gadgets '{}'
    sessions "$(session a1 "$widgets" "deliver #68" background busy working)" \
        "$(session b1 "$gadgets" "deliver #6" background busy working)"
    output=$(stop_all) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$(stub_log)" "claude stop b1" "sessions de gadgets arrêtées malgré le board illisible"
    assert_contains "$(stub_log)" "claude stop a1" "widgets arrêté après l'échec de gadgets"
    assert_contains "$output" "acme/gadgets : lecture du projet 7 de acme en échec" "échec signalé"
    assert_contains "$output" "acme/widgets : #68 : session a1 arrêtée, issue en « Needs human »" "widgets traité"
    [ -e "$(repo_pause_path gadgets)" ] || fail "pause de gadgets retirée malgré l'échec"
    [ ! -e "$(repo_pause_path main)" ] || fail "pause de widgets encore là"
    assert_contains "$output" "acme/gadgets : pause du dépôt gardée : son arrêt est incomplet." "pause gardée annoncée"
    assert_contains "$output" "1 dépôt arrêté." "seul le dépôt arrêté compté"
    assert_contains "$output" "Arrêt global incomplet (en échec : acme/gadgets)" "dépôt en échec nommé dans le bilan"
    [ -f "$(machine_pause_path)" ] || fail "pause de la machine absente"
}

test_global_stop_again_lifts_the_pause_its_failed_run_put() {
    local gadgets output code=0
    two_repositories
    board main acme/widgets
    gadgets=$(repo_worktree gadgets deliver-6)
    stub_output gh.repo-view@gadgets acme/gadgets
    stub_output gh.api-graphql@gadgets '{}'
    sessions "$(session b1 "$gadgets" "deliver #6" background busy working)"
    stop_all > /dev/null
    [ -e "$(repo_pause_path gadgets)" ] || fail "pause de gadgets retirée malgré l'échec"
    board gadgets acme/gadgets "6:In progress"
    sessions
    output=$(stop_all) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$output" "acme/gadgets : #6 : session coupée par un arrêt précédent, issue en « Needs human »" "issue notée rendue"
    [ ! -e "$(repo_pause_path gadgets)" ] || fail "pause posée par l'arrêt global précédent encore là"
    assert_contains "$output" "acme/gadgets : pause du dépôt retirée" "levée annoncée"
}

test_a_repository_stop_takes_over_the_pause_of_a_global_stop() {
    local gadgets output
    two_repositories
    board main acme/widgets
    gadgets=$(repo_worktree gadgets deliver-6)
    stub_output gh.repo-view@gadgets acme/gadgets
    stub_output gh.api-graphql@gadgets '{}'
    sessions "$(session b1 "$gadgets" "deliver #6" background busy working)"
    stop_all > /dev/null
    board gadgets acme/gadgets "6:In progress"
    sessions
    (cd "$SANDBOX/gadgets" && AUTO_DELIVER_ROOT="$SANDBOX/gadgets" "$STOP" > /dev/null 2>&1)
    output=$(stop_all)
    [ -e "$(repo_pause_path gadgets)" ] || fail "pause reprise par l'arrêt du dépôt retirée"
    assert_contains "$output" "acme/gadgets : pause du dépôt gardée : posée avant cet arrêt global" "pause gardée annoncée"
}

test_a_repository_paused_before_keeps_its_pause() {
    local output code=0
    two_repositories
    board main acme/widgets
    board gadgets acme/gadgets
    sessions
    echo "2026-12-05T09:00:00Z" > "$(repo_pause_path main)"
    output=$(stop_all) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_eq "2026-12-05T09:00:00Z" "$(cat "$(repo_pause_path main)")" "pause de widgets gardée"
    [ ! -e "$(repo_pause_path gadgets)" ] || fail "pause de gadgets encore là"
    assert_contains "$output" "acme/widgets : pause du dépôt gardée : posée avant cet arrêt global, par un arrêt du dépôt ou à la main" "pause d'avant gardée annoncée"
    assert_contains "$output" "deliver-stop --resume" "levée de la pause du dépôt indiquée"
}

test_repository_pauses_stay_when_the_machine_pause_cannot_be_put() {
    local output code=0
    two_repositories
    board main acme/widgets
    board gadgets acme/gadgets
    add_worktree deliver-68 > /dev/null
    board main acme/widgets "68:In progress"
    sessions "$(session a1 "$SANDBOX/main/.claude/worktrees/deliver-68" "deliver #68" background busy working)"
    printf 'pas un dossier\n' > "$XDG_STATE_HOME"
    output=$(stop_all) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "pause de la machine non posée" "échec annoncé"
    assert_contains "$output" "acme/widgets : pause du dépôt gardée : la machine n'est pas en pause." "pause gardée annoncée"
    assert_contains "$(stub_log)" "retire la pause du dépôt (\`deliver-stop --resume\`)" "consigne de reprise du seul dépôt"
    assert_not_contains "$(stub_log)" "/deliver:auto resume" "pas de pause de la machine à lever"
    [ -e "$(repo_pause_path main)" ] || fail "pause de widgets retirée sans pause de la machine"
    [ -e "$(repo_pause_path gadgets)" ] || fail "pause de gadgets retirée sans pause de la machine"
    assert_contains "$output" "Arrêt global incomplet" "bilan en échec"
}

test_machine_already_paused_keeps_its_time() {
    local output
    two_repositories
    board main acme/widgets
    board gadgets acme/gadgets
    sessions
    mkdir -p "$(dirname "$(machine_pause_path)")"
    echo "2026-12-05T08:00:00Z" > "$(machine_pause_path)"
    output=$(stop_all)
    assert_eq "2026-12-05T08:00:00Z" "$(cat "$(machine_pause_path)")" "heure gardée"
    assert_contains "$output" "machine déjà en pause depuis 2026-12-05T08:00:00Z" "compte rendu"
}

test_missing_and_unconfigured_repositories_are_skipped() {
    local output code=0
    other_repo plain
    rm "$SANDBOX/plain/.claude/deliver.json"
    register "$SANDBOX/absent" acme/absent "$SANDBOX/plain" acme/plain "$SANDBOX/main" acme/widgets
    board main acme/widgets
    stub_output gh.pr-list '[]'
    sessions
    output=$(stop_all) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$output" "acme/absent ignoré : dépôt absent ($SANDBOX/absent)" "dépôt absent signalé"
    assert_not_contains "$output" "acme/plain :" "dépôt sans configuration sauté"
    assert_contains "$output" "acme/plain ignoré : pas de .claude/deliver.json dans $SANDBOX/plain" "dépôt sans configuration signalé"
    [ ! -e "$(repo_pause_path plain)" ] || fail "dépôt sans configuration mis en pause"
    assert_contains "$output" "1 dépôt arrêté" "bilan"
}

test_invalid_configuration_still_stops_the_repository() {
    local gadgets output code=0
    two_repositories
    board main acme/widgets
    gadgets=$(repo_worktree gadgets deliver-6)
    printf '{"board": 1}\n' > "$SANDBOX/gadgets/.claude/deliver.json"
    sessions "$(session b1 "$gadgets" "deliver #6" background busy working)"
    output=$(stop_all) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$(stub_log)" "claude stop b1" "sessions arrêtées malgré la configuration"
    assert_contains "$output" "Arrêt global incomplet" "bilan en échec"
}

test_no_registered_repository_only_pauses_the_machine() {
    local output code=0
    sessions
    output=$(stop_all) || code=$?
    assert_eq "0" "$code" "code de sortie"
    [ -f "$(machine_pause_path)" ] || fail "pause de la machine absente"
    assert_contains "$output" "aucun dépôt inscrit" "compte rendu"
    assert_not_contains "$(stub_log)" "claude stop" "aucun arrêt"
}

test_all_takes_no_other_argument() {
    local output code=0
    output=$(stop_all --resume) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "usage : deliver-stop" "usage"
    [ ! -e "$(machine_pause_path)" ] || fail "aucune pause posée"
}

test_comment_names_the_machine_pause_for_a_repository_stop() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    stub_repo
    stub_output gh.api-graphql "$(items_page "$(item_node 68 "In progress")")"
    stub_output gh.pr-list '[]'
    mkdir -p "$(dirname "$(machine_pause_path)")"
    echo "2026-12-05T08:00:00Z" > "$(machine_pause_path)"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    output=$("$STOP")
    assert_contains "$output" "La machine est aussi en pause : /deliver:auto resume la lève." "pause de la machine rappelée"
    assert_contains "$(stub_log)" "par un arrêt d'urgence (\`deliver-stop\`)" "arrêt du dépôt nommé"
    assert_contains "$(stub_log)" "lève la pause de la machine (\`/deliver:auto resume\`)" "pause de la machine à lever"
    assert_contains "$(stub_log)" "\`deliver-stop --resume\`" "pause du dépôt à lever"
}

run_tests
