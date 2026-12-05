#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

STOP="$BIN_DIR/deliver-stop"

pause_path() {
    echo "$SANDBOX/main/.git/deliver.paused"
}

issues() {
    local nodes=() spec
    for spec in "$@"; do
        nodes+=("$(item_node "${spec%%:*}" "${spec#*:}")")
    done
    stub_repo
    stub_output gh.api-graphql "$(items_page "${nodes[@]}")"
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

test_stop_pauses_the_loop_and_stops_every_delivery_session() {
    local busy paused human output code=0
    busy=$(add_worktree deliver-68)
    paused=$(add_worktree deliver-69)
    human=$(add_worktree deliver-72)
    mkdir -p "$SANDBOX/main/src"
    issues "68:In progress" "69:Needs human" "70:Ready" "73:In review"
    sessions "$(session a1 "$busy" "deliver #68" background busy working)" \
        "$(session a2 "$paused/src" "deliver #69" background idle "done")" \
        "$(session a3 "$SANDBOX/main/src" "deliver #70" background busy working)" \
        "$(session a4 "$SANDBOX/main" "chantier" background busy working)" \
        "$(session a5 "$SANDBOX/other/.claude/worktrees/deliver-68" "deliver #68" background busy working)" \
        "$(session a6 "$SANDBOX/other" "deliver #70" background busy working)" \
        "$(session a7 "$human" "deliver #72" interactive busy working)" \
        "$(session a8 "$SANDBOX/main" "deliver #73" background idle "done")"
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    [ -f "$(pause_path)" ] || fail "fichier de pause absent"
    assert_contains "$(stub_log)" "claude stop a1" "session busy arrêtée"
    assert_contains "$(stub_log)" "claude stop a2" "session en pause arrêtée"
    assert_contains "$(stub_log)" "claude stop a3" "session nommée arrêtée"
    assert_contains "$(stub_log)" "claude stop a8" "session finie arrêtée"
    assert_not_contains "$(stub_log)" "claude stop a4" "session hors livraison gardée"
    assert_not_contains "$(stub_log)" "claude stop a5" "worktree d'un autre dépôt gardé"
    assert_not_contains "$(stub_log)" "claude stop a6" "session d'un autre dépôt gardée"
    assert_not_contains "$(stub_log)" "claude stop a7" "session interactive gardée"
    assert_contains "$(stub_log)" "gh issue view 68 --json url" "colonne de 68"
    assert_contains "$(stub_log)" "gh issue view 70 --json url" "colonne de 70"
    assert_not_contains "$(stub_log)" "gh issue view 69" "69 déjà en pause"
    assert_not_contains "$(stub_log)" "gh issue view 73" "73 en revue"
    assert_contains "$(stub_log)" "$(status_call "Needs human")" "passage en pause"
    assert_contains "$(stub_log)" "gh issue comment 68 --body <!-- deliver:stopped -->" "commentaire sur 68"
    assert_contains "$(stub_log)" "gh issue comment 70 --body <!-- deliver:stopped -->" "commentaire sur 70"
    assert_not_contains "$(stub_log)" "gh issue comment 69" "aucun commentaire sur 69"
    assert_not_contains "$(stub_log)" "gh issue comment 73" "aucun commentaire sur 73"
    assert_contains "$(stub_log)" "/deliver:auto resume" "consigne de reprise"
    assert_contains "$(stub_log)" "remets le ticket en « Ready »" "colonne de relance"
    assert_contains "$output" "pause posée ($(pause_path))" "pause annoncée"
    assert_contains "$output" "#68 : session a1 arrêtée, issue en « Needs human »" "68"
    assert_contains "$output" "#69 : session a2 arrêtée, issue laissée en « Needs human »" "69"
    assert_contains "$output" "#70 : session a3 arrêtée, issue en « Needs human »" "70"
    assert_contains "$output" "#73 : session a8 arrêtée, issue laissée en « In review »" "73"
    assert_contains "$output" "#72 : session interactive a7 laissée ouverte" "session interactive"
}

test_stop_lists_what_stays_in_place() {
    local output
    add_worktree deliver-68 feat/widget > /dev/null
    add_worktree deliver-69 > /dev/null
    issues "68:In progress"
    sessions
    stub_output gh.pr-list '[{"number":5,"headRefName":"feat/widget"},{"number":6,"headRefName":"feat/elsewhere"}]'
    output=$("$STOP")
    assert_contains "$output" "aucune session de livraison à arrêter" "aucune session"
    assert_contains "$output" "en place : deliver-68, branche feat/widget, PR #5" "worktree avec PR"
    assert_contains "$output" "en place : deliver-69, branche worktree-deliver-69" "worktree sans PR"
    assert_not_contains "$output" "deliver-69, branche worktree-deliver-69, PR" "pas de PR inventée"
    assert_contains "$output" "Rien n'a été supprimé ni poussé." "rien supprimé"
    assert_contains "$output" "Pour reprendre : /deliver:auto resume" "reprise"
    assert_eq "2" "$(git -C "$SANDBOX/main" worktree list | grep -c deliver-)" "worktrees gardés"
    git -C "$SANDBOX/main" rev-parse -q --verify feat/widget > /dev/null || fail "branche supprimée"
    assert_not_contains "$(stub_log)" "gh pr close" "aucune PR fermée"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucune colonne changée"
}

test_unreadable_prs_are_said() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In progress"
    sessions
    stub_exit gh.pr-list 1
    output=$("$STOP")
    assert_contains "$output" "en place : deliver-68, branche worktree-deliver-68" "worktree"
    assert_contains "$output" "PR ouvertes non lues" "PR non lues"
}

test_failed_stop_is_reported_and_keeps_the_column() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    stub_exit claude.stop 1
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "#68 : arrêt de la session a1 en échec, à arrêter à la main (claude stop a1)" "échec signalé"
    assert_not_contains "$(stub_log)" "gh project item-edit" "colonne gardée"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    [ -f "$(pause_path)" ] || fail "pause posée malgré l'échec"
}

test_two_sessions_of_one_issue_comment_once() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)" \
        "$(session c3 "$worktree" "deliver #68" background idle "done")"
    output=$("$STOP")
    assert_contains "$(stub_log)" "claude stop a1" "a1"
    assert_contains "$(stub_log)" "claude stop c3" "c3"
    assert_eq "1" "$(grep -c "^gh issue comment 68 --body" "$STUB_LOG")" "un seul commentaire"
    assert_eq "1" "$(grep -c "^gh project item-edit" "$STUB_LOG")" "une seule colonne posée"
    assert_contains "$output" "#68 : session c3 arrêtée" "deuxième session"
}

test_unreadable_board_still_stops_sessions() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    stub_repo
    stub_exit gh.api-graphql 1
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_not_contains "$(stub_log)" "gh project item-edit" "colonne inconnue, non changée"
    assert_contains "$output" "#68 : session a1 arrêtée, colonne non lue" "compte rendu"
}

test_unreadable_sessions_abort_with_the_pause_set() {
    local output code=0
    issues "68:In progress"
    stub_exit claude.agents 1
    output=$("$STOP" 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    [ -f "$(pause_path)" ] || fail "pause posée"
    assert_contains "$output" "aucune session arrêtée" "compte rendu"
    assert_contains "$output" "claude stop <id>" "consigne"
}

test_stop_waits_for_a_running_pass() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$(AUTO_DELIVER_STOP_WAIT=1 "$STOP" 8>&-) || code=$?
    exec 8>&-
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "un passage de la boucle tient encore le verrou" "verrou signalé"
    assert_contains "$output" "relance deliver-stop" "consigne"
    assert_contains "$(stub_log)" "claude stop a1" "arrêt quand même"
}

test_stop_does_not_hand_down_the_lock() {
    local worktree
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    "$STOP" > /dev/null
    assert_not_contains "$(stub_log)" "fd9-inherited" "descripteur du verrou non transmis"
}

test_stop_again_keeps_the_first_pause_time() {
    local output
    echo "2026-12-05T09:00:00Z" > "$(pause_path)"
    issues "68:In progress"
    sessions
    output=$("$STOP")
    assert_eq "2026-12-05T09:00:00Z" "$(cat "$(pause_path)")" "heure gardée"
    assert_contains "$output" "pause déjà posée depuis 2026-12-05T09:00:00Z" "compte rendu"
}

test_tick_after_stop_does_nothing() {
    local output
    issues "68:Ready"
    sessions
    "$STOP" > /dev/null
    : > "$STUB_LOG"
    output=$("$BIN_DIR/deliver-tick")
    assert_contains "$output" "boucle en pause" "passage inerte"
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_check_passes_without_pause() {
    local output code=0
    output=$("$STOP" --check 2>&1) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_eq "" "$output" "silencieux"
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_check_fails_during_pause() {
    local output code=0
    echo "2026-12-05T09:00:00Z" > "$(pause_path)"
    output=$("$STOP" --check 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "boucle en pause depuis 2026-12-05T09:00:00Z" "message"
    assert_contains "$output" "/deliver:auto resume" "consigne"
}

test_check_sees_the_pause_from_a_worktree() {
    local worktree code=0
    worktree=$(add_worktree deliver-68)
    echo "2026-12-05T09:00:00Z" > "$(pause_path)"
    (cd "$worktree" && unset AUTO_DELIVER_ROOT && "$STOP" --check > /dev/null 2>&1) || code=$?
    assert_eq "1" "$code" "pause vue depuis le worktree"
}

test_resume_removes_the_pause() {
    local output
    echo "2026-12-05T09:00:00Z" > "$(pause_path)"
    output=$("$STOP" --resume)
    [ ! -e "$(pause_path)" ] || fail "fichier de pause encore là"
    assert_contains "$output" "pause retirée" "compte rendu"
    assert_contains "$output" "« Ready »" "consigne de relance"
    assert_eq "" "$(stub_log)" "aucun appel"
}

test_resume_without_pause_says_so() {
    local output code=0
    output=$("$STOP" --resume) || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$output" "aucune pause à retirer" "compte rendu"
}

test_unknown_argument_is_refused() {
    local output code=0
    output=$("$STOP" --force 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "usage : deliver-stop" "usage"
    [ ! -e "$(pause_path)" ] || fail "aucune pause posée"
}

test_invalid_config_still_pauses_and_stops() {
    local worktree output code=0
    config_set 'del(.statuses.done)'
    worktree=$(add_worktree deliver-68)
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    output=$("$STOP" 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    [ -f "$(pause_path)" ] || fail "pause posée"
    assert_contains "$output" "Lance /deliver:setup" "renvoi"
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_not_contains "$(stub_log)" "gh project" "aucune lecture ni écriture du board"
    assert_not_contains "$(stub_log)" "gh issue" "aucun commentaire"
    assert_contains "$output" "#68 : session a1 arrêtée, colonne non lue" "compte rendu"
}

run_tests
