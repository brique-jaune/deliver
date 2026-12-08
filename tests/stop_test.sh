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
    stub_output gh.pr-list '[]'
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
    local busy paused human cut output code=0
    busy=$(add_worktree deliver-68)
    paused=$(add_worktree deliver-69)
    human=$(add_worktree deliver-72)
    cut=$(add_worktree deliver-74)
    mkdir -p "$SANDBOX/main/src"
    issues "68:In progress" "69:Needs human" "70:Ready" "73:In review" "74:Needs human"
    sessions "$(session a1 "$busy" "deliver #68" background busy working)" \
        "$(session a2 "$paused/src" "deliver #69" background idle "done")" \
        "$(session a3 "$SANDBOX/main/src" "deliver #70" background busy working)" \
        "$(session a4 "$SANDBOX/main" "chantier" background busy working)" \
        "$(session a5 "$SANDBOX/other/.claude/worktrees/deliver-68" "deliver #68" background busy working)" \
        "$(session a6 "$SANDBOX/other" "deliver #70" background busy working)" \
        "$(session a7 "$human" "deliver #72" interactive busy working)" \
        "$(session a8 "$SANDBOX/main" "deliver #73" background idle "done")" \
        "$(session a9 "$cut" "deliver #74" background busy working)"
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    [ -f "$(pause_path)" ] || fail "fichier de pause absent"
    assert_contains "$(stub_log)" "claude stop a1" "session busy arrêtée"
    assert_contains "$(stub_log)" "claude stop a3" "session nommée arrêtée"
    assert_contains "$(stub_log)" "claude stop a8" "session finie arrêtée"
    assert_contains "$(stub_log)" "claude stop a9" "session busy d'une issue en pause arrêtée"
    assert_not_contains "$(stub_log)" "claude stop a2" "session en pause gardée pour sa reprise"
    assert_not_contains "$(stub_log)" "claude stop a4" "session hors livraison gardée"
    assert_not_contains "$(stub_log)" "claude stop a5" "worktree d'un autre dépôt gardé"
    assert_not_contains "$(stub_log)" "claude stop a6" "session d'un autre dépôt gardée"
    assert_not_contains "$(stub_log)" "claude stop a7" "session interactive gardée"
    assert_contains "$(stub_log)" "gh issue view 68 --json url" "colonne de 68"
    assert_contains "$(stub_log)" "gh issue view 70 --json url" "colonne de 70"
    assert_not_contains "$(stub_log)" "gh issue view 69" "69 déjà en pause"
    assert_not_contains "$(stub_log)" "gh issue view 73" "73 en revue"
    assert_not_contains "$(stub_log)" "gh issue view 74" "74 déjà en pause"
    assert_contains "$(stub_log)" "$(status_call "Needs human")" "passage en pause"
    assert_contains "$(stub_log)" "gh issue comment 68 --body <!-- deliver:stopped -->" "commentaire sur 68"
    assert_contains "$(stub_log)" "gh issue comment 70 --body <!-- deliver:stopped -->" "commentaire sur 70"
    assert_contains "$(stub_log)" "gh issue comment 74 --body <!-- deliver:stopped -->" "commentaire sur 74, coupée en plein travail"
    assert_contains "$(stub_log)" "La livraison a été coupée par un arrêt d'urgence (\`deliver-stop\`) : sa session est arrêtée" "texte d'une session arrêtée"
    assert_not_contains "$(stub_log)" "gh issue comment 69" "aucun commentaire sur 69"
    assert_not_contains "$(stub_log)" "gh issue comment 73" "aucun commentaire sur 73"
    assert_contains "$(stub_log)" "retire la pause du dépôt (\`deliver-stop --resume\`)" "consigne de reprise"
    assert_not_contains "$(stub_log)" "/deliver:auto resume" "pas la levée de la machine"
    assert_contains "$(stub_log)" "remets le ticket en « Ready »" "colonne de relance"
    assert_contains "$output" "pause posée ($(pause_path))" "pause annoncée"
    assert_contains "$output" "#68 : session a1 arrêtée, issue en « Needs human »" "68"
    assert_contains "$output" "#69 : session a2 en pause, laissée ouverte pour sa reprise" "69"
    assert_contains "$output" "#70 : session a3 arrêtée, issue en « Needs human »" "70"
    assert_contains "$output" "#73 : session a8 arrêtée, issue laissée en « In review »" "73"
    assert_contains "$output" "#74 : session a9 arrêtée, issue laissée en « Needs human », commentaire posté" "74"
    assert_contains "$output" "#72 : session interactive a7 laissée ouverte" "session interactive"
}

test_sessions_named_after_the_repository_are_stopped() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    mkdir -p "$SANDBOX/main/src"
    issues "68:In progress" "70:Ready" "71:Ready" "72:Ready"
    sessions "$(session a1 "$worktree" "deliver widgets#68" background busy working)" \
        "$(session a2 "$SANDBOX/main/src" "deliver widgets#70" background busy working)" \
        "$(session a3 "$SANDBOX/main" "deliver other#71" background busy working)" \
        "$(session a4 "$SANDBOX/main" "deliver widgets2#72" background busy working)" \
        "$(session a5 "$SANDBOX/other" "deliver widgets#71" background busy working)"
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$(stub_log)" "claude stop a1" "session du worktree arrêtée"
    assert_contains "$(stub_log)" "claude stop a2" "session nommée d'après le dépôt arrêtée"
    assert_not_contains "$(stub_log)" "claude stop a3" "session nommée d'après un autre dépôt gardée"
    assert_not_contains "$(stub_log)" "claude stop a4" "nom de dépôt qui commence pareil gardé"
    assert_not_contains "$(stub_log)" "claude stop a5" "session hors du dépôt gardée"
    assert_contains "$output" "#68 : session a1 arrêtée, issue en « Needs human »" "68"
    assert_contains "$output" "#70 : session a2 arrêtée, issue en « Needs human »" "70"
    assert_contains "$(stub_log)" "gh issue comment 70 --body <!-- deliver:stopped -->" "commentaire sur 70"
    assert_not_contains "$(stub_log)" "gh issue comment 71" "71 laissée"
    assert_not_contains "$(stub_log)" "gh issue comment 72" "72 laissée"
    assert_not_contains "$output" "#71" "71 absente du compte rendu"
    assert_not_contains "$output" "nom du dépôt illisible" "nom lu"
}

test_repository_name_is_read_from_the_registry() {
    local root output code=0
    root=$(git -C "$SANDBOX/main" rev-parse --show-toplevel)
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\tacme/widgets\n' "$root" > "$XDG_CONFIG_HOME/deliver/repos"
    mkdir -p "$SANDBOX/main/src"
    issues "70:Ready"
    sessions "$(session a2 "$SANDBOX/main/src" "deliver widgets#70" background busy working)"
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$(stub_log)" "claude stop a2" "session nommée d'après le dépôt arrêtée"
    assert_eq "$(grep -c "^gh api graphql" "$STUB_LOG")" "$(grep -c "^gh repo view" "$STUB_LOG")" "nom du dépôt lu dans le registre, GitHub lu seulement pour le projet"
}

test_unreadable_repository_name_still_stops_the_former_names() {
    local output code=0
    mkdir -p "$SANDBOX/main/src"
    issues "70:Ready" "71:Ready"
    stub_exit gh.repo-view 1
    sessions "$(session a1 "$SANDBOX/main" "deliver #70" background busy working)" \
        "$(session a2 "$SANDBOX/main/src" "deliver widgets#71" background busy working)"
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$(stub_log)" "claude stop a1" "ancien nom toujours reconnu"
    assert_not_contains "$(stub_log)" "claude stop a2" "nouveau nom inconnu sans le nom du dépôt"
    assert_contains "$output" "nom du dépôt illisible" "nom illisible annoncé"
    assert_contains "$output" "Arrêt incomplet" "arrêt incomplet"
    [ -f "$(pause_path)" ] || fail "fichier de pause absent"
}

test_sessions_launched_while_waiting_are_stopped_too() {
    local first second output
    first=$(add_worktree deliver-68)
    second=$(add_worktree deliver-69)
    issues "68:In progress" "69:Ready"
    stub_output claude.agents.1 "[$(session a1 "$first" "deliver #68" background busy working)]"
    stub_output claude.agents.2 "[$(session a1 "$first" "deliver #68" background busy working),$(session b2 "$second" "deliver #69" background busy working)]"
    output=$("$STOP")
    assert_eq "1" "$(grep -c "^claude stop a1" "$STUB_LOG")" "a1 arrêtée une fois"
    assert_contains "$(stub_log)" "claude stop b2" "session lancée par le passage en cours"
    assert_contains "$output" "#69 : session b2 arrêtée, issue en « Needs human »" "69"
}

test_delivery_without_session_is_handed_back() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In progress" "69:In progress" "70:Ready"
    sessions
    output=$("$STOP")
    assert_contains "$(stub_log)" "gh issue view 68 --json url" "colonne de 68"
    assert_contains "$(stub_log)" "gh issue comment 68 --body <!-- deliver:stopped -->" "commentaire sur 68"
    assert_not_contains "$(stub_log)" "gh issue view 69" "69 : le travail d'un humain"
    assert_not_contains "$(stub_log)" "gh issue view 70" "70 : rien de lancé"
    assert_contains "$output" "#68 : sans session, issue en « Needs human »" "compte rendu"
    assert_contains "$(stub_log)" "La livraison a été mise en attente par un arrêt d'urgence (\`deliver-stop\`) : elle n'avait plus de session" "commentaire fidèle"
    assert_not_contains "$(stub_log)" "coupée par" "rien de coupé"
    assert_not_contains "$(stub_log)" "sa session est arrêtée" "aucune session arrêtée annoncée"
}

test_delivery_with_an_open_session_is_not_handed_back() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a7 "$worktree" "deliver #68" interactive busy working)"
    output=$("$STOP")
    assert_not_contains "$(stub_log)" "gh project item-edit" "colonne gardée"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    assert_not_contains "$output" "sans session" "pas vue sans session"
}

test_failed_column_change_is_reported() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    stub_exit gh.project-item-edit 1
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "#68 : session a1 arrêtée, passage en « Needs human » en échec" "compte rendu"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
}

test_failed_comment_is_reported() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    stub_exit gh.issue-comment 1
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "#68 : session a1 arrêtée, issue en « Needs human », commentaire en échec" "compte rendu"
}

test_leading_zero_number_does_not_break_the_stop() {
    local worktree output code=0
    worktree=$(add_worktree deliver-07)
    issues "7:In progress"
    sessions "$(session a1 "$worktree" "deliver #07" background busy working)"
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$(stub_log)" "claude stop a1" "arrêt"
    assert_contains "$output" "Rien n'a été supprimé ni poussé." "rapport complet"
}

test_removed_worktree_directory_does_not_cut_the_report() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    rm -rf "$worktree"
    issues "68:Needs human"
    sessions
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$output" "deliver-68 : dossier absent" "worktree sans dossier"
    assert_contains "$output" "Rien n'a été supprimé ni poussé." "rapport complet"
}

test_stop_lists_what_stays_in_place() {
    local output
    add_worktree deliver-68 feat/widget > /dev/null
    add_worktree deliver-69 > /dev/null
    issues "68:In review"
    sessions
    stub_output gh.pr-list '[{"number":5,"headRefName":"feat/widget"},{"number":6,"headRefName":"feat/elsewhere"}]'
    output=$("$STOP")
    assert_contains "$output" "aucune session de livraison à arrêter" "aucune session"
    assert_contains "$output" "en place : deliver-68, branche feat/widget, PR #5" "worktree avec PR"
    assert_contains "$output" "en place : deliver-69, branche worktree-deliver-69" "worktree sans PR"
    assert_not_contains "$output" "deliver-69, branche worktree-deliver-69, PR" "pas de PR inventée"
    assert_contains "$output" "Rien n'a été supprimé ni poussé." "rien supprimé"
    assert_contains "$output" "Pour reprendre : deliver-stop --resume dans ce dépôt (ou rm" "reprise"
    assert_eq "2" "$(git -C "$SANDBOX/main" worktree list | grep -c deliver-)" "worktrees gardés"
    git -C "$SANDBOX/main" rev-parse -q --verify feat/widget > /dev/null || fail "branche supprimée"
    assert_not_contains "$(stub_log)" "gh pr close" "aucune PR fermée"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucune colonne changée"
}

test_unreadable_prs_are_said() {
    local output code
    add_worktree deliver-68 > /dev/null
    issues "68:In progress"
    sessions
    stub_exit gh.pr-list 1
    code=0
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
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
    assert_contains "$output" "un passage de la boucle tient encore le verrou après 1 s" "verrou signalé"
    assert_contains "$output" "relance deliver-stop" "consigne"
    assert_contains "$(stub_log)" "claude stop a1" "arrêt quand même"
}

test_unfinished_sweep_hands_back_no_delivery_without_session() {
    local output code=0
    add_worktree deliver-68 > /dev/null
    issues "68:In progress"
    sessions
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$(AUTO_DELIVER_STOP_WAIT=1 "$STOP" 8>&-) || code=$?
    exec 8>&-
    assert_eq "1" "$code" "code de sortie"
    assert_not_contains "$(stub_log)" "gh project item-edit" "colonne gardée"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    assert_contains "$output" "#68 : sans session vue, liste des sessions ou colonnes incertaines : issue notée, à rendre par le prochain deliver-stop" "compte rendu"
    assert_contains "$(cat "$(pause_path)")" "lone 68" "livraison notée"
    assert_contains "$output" "pas encore rendues à l'humain : #68" "liste finale"
}

test_unfinished_sweep_says_nothing_without_such_delivery() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    issues "68:In progress" "69:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$(AUTO_DELIVER_STOP_WAIT=1 "$STOP" 8>&-) || code=$?
    exec 8>&-
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "#68 : session a1 arrêtée, issue en « Needs human »" "session rendue"
    assert_not_contains "$output" "sans session" "aucune livraison sans session annoncée"
    assert_not_contains "$(stub_log)" "gh issue view 69" "69 non touchée"
    assert_not_contains "$(stub_log)" "gh issue comment 69" "aucun commentaire sur 69"
}

test_columns_are_read_again_after_the_wait() {
    local output code
    add_worktree deliver-68 > /dev/null
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 "In progress")")"
    stub_output gh.api-graphql.2 "$(items_page "$(item_node 68 "In review")")"
    stub_output gh.pr-list '[]'
    sessions
    code=0
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_not_contains "$(stub_log)" "gh issue comment 68" "colonne fraîche : rien à rendre"
    assert_not_contains "$output" "#68" "68 non touchée"
    assert_not_contains "$output" "Arrêt incomplet" "arrêt complet"
}

test_failed_second_board_read_hands_back_nothing() {
    local output code=0
    add_worktree deliver-68 > /dev/null
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 "In progress")")"
    stub_exit gh.api-graphql.2 1
    stub_output gh.pr-list '[]'
    sessions
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "seconde lecture du projet 7 de acme en échec" "compte rendu"
    assert_contains "$output" "#68 : sans session vue, liste des sessions ou colonnes incertaines : issue notée" "livraison sans session nommée"
    assert_contains "$output" "Arrêt incomplet : règle la cause signalée plus haut puis relance deliver-stop" "consigne"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    assert_not_contains "$(stub_log)" "gh project item-edit" "aucune colonne changée"
}

test_session_launched_while_columns_are_unsure_is_stopped_only() {
    local first second output code=0
    first=$(add_worktree deliver-68)
    second=$(add_worktree deliver-69)
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 "In progress")" "$(item_node 69 "Ready")" "$(item_node 70 "Needs human")")"
    stub_exit gh.api-graphql.2 1
    stub_output gh.pr-list '[]'
    stub_output claude.agents.1 "[$(session a1 "$first" "deliver #68" background busy working)]"
    stub_output claude.agents.2 "[$(session a1 "$first" "deliver #68" background busy working),$(session b2 "$second" "deliver #69" background busy working),$(session c3 "$SANDBOX/main" "deliver #70" background idle "done")]"
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "#68 : session a1 arrêtée, issue en « Needs human »" "première lecture sûre"
    assert_contains "$(stub_log)" "claude stop b2" "session lancée pendant l'attente arrêtée"
    assert_contains "$output" "#69 : session b2 arrêtée, colonne incertaine : issue notée, à rendre par le prochain deliver-stop" "compte rendu"
    assert_not_contains "$(stub_log)" "gh issue comment 69" "aucun commentaire sur une colonne périmée"
    assert_not_contains "$(stub_log)" "claude stop c3" "session en pause gardée d'après la première lecture"
}

test_issues_cut_on_an_unreadable_board_are_handed_back_by_the_next_stop() {
    local a b c d output code=0
    a=$(add_worktree deliver-68)
    b=$(add_worktree deliver-69)
    c=$(add_worktree deliver-70)
    d=$(add_worktree deliver-71)
    stub_repo
    stub_exit gh.api-graphql 1
    stub_output gh.pr-list '[]'
    sessions "$(session a1 "$a" "deliver #68" background busy working)" \
        "$(session a2 "$b" "deliver #69" background idle blocked)" \
        "$(session a3 "$c" "deliver #70" background busy working)" \
        "$(session a4 "$d" "deliver #71" background idle "done")"
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "premier arrêt incomplet"
    assert_contains "$output" "#68 : session a1 arrêtée, colonne non lue : issue notée, à rendre par le prochain deliver-stop" "68 en attente"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire au premier arrêt"
    rm -f "$STUB_DIR/gh.api-graphql.exit"
    issues "68:In progress" "69:Ready" "70:In review" "71:In review"
    sessions
    : > "$STUB_LOG"
    code=0
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "second arrêt complet"
    assert_contains "$output" "#68 : session coupée par un arrêt précédent, issue en « Needs human »" "68 rendue"
    assert_contains "$output" "#69 : session coupée par un arrêt précédent, issue en « Needs human »" "69 rendue"
    assert_contains "$output" "#70 : session coupée par un arrêt précédent, issue laissée en « In review », commentaire posté" "70 commentée"
    assert_contains "$output" "#71 : session coupée par un arrêt précédent, issue laissée en « In review »" "71 finie, sans commentaire"
    assert_not_contains "$(stub_log)" "gh issue comment 71" "aucun commentaire sur 71"
    assert_contains "$(stub_log)" "La livraison a été coupée par un arrêt d'urgence" "texte d'une issue coupée"
    assert_not_contains "$(stub_log)" "mise en attente" "pas vue comme une livraison sans session"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "plus rien en attente"
}

test_resume_is_refused_while_cut_issues_are_pending() {
    local output code=0
    printf '2026-12-05T09:00:00Z\ncut 68 1\ncut 69 0\n' > "$(pause_path)"
    output=$("$STOP" --resume 2>&1) || code=$?
    assert_eq "1" "$code" "code de sortie"
    [ -e "$(pause_path)" ] || fail "pause retirée malgré les issues en attente"
    assert_contains "$output" "(#68 #69)" "issues nommées"
    assert_contains "$output" "Relance deliver-stop" "consigne"
}

test_check_still_reads_the_pause_time_with_pending_issues() {
    local output
    printf '2026-12-05T09:00:00Z\ncut 68 1\n' > "$(pause_path)"
    output=$("$STOP" --check 2>&1) || true
    assert_contains "$output" "boucle en pause depuis 2026-12-05T09:00:00Z (" "heure de la pose"
}

test_session_launched_while_the_lock_is_held_is_stopped_only() {
    local first second output code=0
    first=$(add_worktree deliver-68)
    second=$(add_worktree deliver-69)
    issues "68:In progress" "69:Ready"
    stub_output claude.agents.1 "[$(session a1 "$first" "deliver #68" background busy working)]"
    stub_output claude.agents.2 "[$(session a1 "$first" "deliver #68" background busy working),$(session b2 "$second" "deliver #69" background busy working)]"
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$(AUTO_DELIVER_STOP_WAIT=1 "$STOP" 8>&-) || code=$?
    exec 8>&-
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$(stub_log)" "claude stop b2" "session lancée pendant l'attente arrêtée"
    assert_contains "$output" "#69 : session b2 arrêtée, colonne incertaine : issue notée, à rendre par le prochain deliver-stop" "compte rendu"
    assert_not_contains "$(stub_log)" "gh issue comment 69" "aucun commentaire"
    assert_contains "$(cat "$(pause_path)")" "cut 69 1" "issue notée"
}

test_issue_already_handed_back_is_not_said_unsure() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 "In progress")")"
    stub_exit gh.api-graphql.2 1
    stub_output gh.pr-list '[]'
    stub_output claude.agents.1 "[$(session a1 "$worktree" "deliver #68" background busy working)]"
    stub_output claude.agents.2 "[$(session b2 "$worktree" "deliver #68" background busy working)]"
    output=$("$STOP") || true
    assert_contains "$output" "#68 : session a1 arrêtée, issue en « Needs human »" "rendue"
    assert_contains "$output" "#68 : session b2 arrêtée" "seconde session"
    assert_not_contains "$output" "incertaine" "déjà rendue"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "rien en attente"
}

test_failed_stop_is_tried_again_by_the_second_sweep() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    stub_exit claude.stop-a1.1 1
    stub_exit claude.stop-a1.2 0
    code=0
    output=$("$STOP") || code=$?
    assert_eq "2" "$(grep -c "^claude stop a1" "$STUB_LOG")" "arrêt réessayé"
    assert_contains "$output" "#68 : session a1 arrêtée, issue en « Needs human »" "rendue au second balayage"
    assert_eq "0" "$code" "arrêt complet"
    assert_not_contains "$output" "à arrêter à la main" "pas d'échec annoncé"
}

test_session_that_never_stops_is_counted_and_its_issue_kept() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    stub_exit claude.stop-a1 1
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "#68 : arrêt de la session a1 en échec, à arrêter à la main (claude stop a1)" "échec signalé une fois"
    assert_eq "1" "$(grep -c "arrêt de la session a1 en échec" <<< "$output")" "une seule ligne"
    assert_not_contains "$output" "aucune session de livraison" "session comptée"
    assert_not_contains "$(stub_log)" "gh issue comment 68" "issue non rendue pendant que sa session tourne"
    assert_contains "$(cat "$(pause_path)")" "cut 68 1" "issue notée"
}

test_pending_issue_with_a_running_session_is_kept() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    printf '2026-12-05T09:00:00Z\ncut 68 1\n' > "$(pause_path)"
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" interactive busy working)"
    output=$("$STOP") || true
    assert_contains "$output" "#68 : une session de l'issue tourne encore, issue gardée" "compte rendu"
    assert_not_contains "$(stub_log)" "gh issue comment 68" "pas de commentaire"
    assert_contains "$(cat "$(pause_path)")" "cut 68 1" "entrée gardée"
}

test_pending_entry_stays_when_its_hand_back_fails() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    printf '2026-12-05T09:00:00Z\ncut 68 1\n' > "$(pause_path)"
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background idle "done")"
    stub_exit gh.project-item-edit 1
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "passage en « Needs human » en échec" "échec signalé"
    assert_contains "$(cat "$(pause_path)")" "cut 68" "entrée gardée"
    code=0
    "$STOP" --resume > /dev/null 2>&1 || code=$?
    assert_eq "1" "$code" "reprise refusée"
}

test_pending_busy_cut_gets_its_comment_even_with_an_idle_session() {
    local worktree output
    worktree=$(add_worktree deliver-70)
    printf '2026-12-05T09:00:00Z\ncut 70 1\n' > "$(pause_path)"
    issues "70:In review"
    sessions "$(session a3 "$worktree" "deliver #70" background idle "done")"
    output=$("$STOP")
    assert_contains "$output" "#70 : session a3 arrêtée, issue laissée en « In review », commentaire posté" "commentaire dû posté"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "entrée effacée"
}

test_pending_entries_wait_while_the_lock_is_held() {
    local output
    printf '2026-12-05T09:00:00Z\ncut 68 1\n' > "$(pause_path)"
    issues "68:In progress"
    sessions
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$(AUTO_DELIVER_STOP_WAIT=1 "$STOP" 8>&-) || true
    exec 8>&-
    assert_not_contains "$(stub_log)" "gh issue comment 68" "rien rendu"
    assert_contains "$(cat "$(pause_path)")" "cut 68 1" "entrée gardée"
    assert_contains "$output" "pas encore rendues à l'humain : #68" "liste finale"
    assert_not_contains "$output" "Pour reprendre : deliver-stop --resume dans ce dépôt (ou rm" "pas de reprise proposée"
}

test_pause_put_by_touch_keeps_the_pending_issues() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    : > "$(pause_path)"
    stub_repo
    stub_exit gh.api-graphql 1
    stub_output gh.pr-list '[]'
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    "$STOP" > /dev/null || true
    [[ "$(head -n 1 "$(pause_path)")" =~ ^[0-9]{4}- ]] || fail "heure absente de la première ligne"
    assert_contains "$(cat "$(pause_path)")" "cut 68 1" "issue notée"
    output=$("$STOP" --resume 2>&1) || code=$?
    assert_eq "1" "$code" "reprise refusée"
    output=$("$STOP" --check 2>&1) || true
    assert_contains "$output" "(#68)" "notice nomme l'issue"
    assert_not_contains "$output" "depuis cut" "heure lue sur la bonne ligne"
}

test_pause_removed_during_the_stop_is_put_again_for_a_cut_issue() {
    local first second output code=0
    first=$(add_worktree deliver-68)
    second=$(add_worktree deliver-69)
    issues "68:In progress" "69:Ready"
    stub_output claude.agents.1 "[$(session a1 "$first" "deliver #68" background busy working)]"
    stub_output claude.agents.2 "[$(session b2 "$second" "deliver #69" background busy working)]"
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    (sleep 0.5; rm -f "$(pause_path)") &
    output=$(AUTO_DELIVER_STOP_WAIT=2 "$STOP" 8>&-) || code=$?
    wait
    exec 8>&-
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "Rien n'a été supprimé ni poussé" "compte rendu jusqu'au bout"
    [[ "$(head -n 1 "$(pause_path)")" =~ ^[0-9]{4}- ]] || fail "pause non reposée avec son heure"
    assert_contains "$(cat "$(pause_path)")" "cut 69 1" "issue notée"
}

test_unreadable_board_notes_the_deliveries_without_session() {
    local output code=0
    add_worktree deliver-68 > /dev/null
    add_worktree deliver-73 > /dev/null
    stub_repo
    stub_exit gh.api-graphql 1
    stub_output gh.pr-list '[]'
    sessions
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_contains "$output" "#68 : worktree sans session, colonne non lue : issue notée" "68 notée"
    rm -f "$STUB_DIR/gh.api-graphql.exit"
    issues "68:In progress" "73:In review"
    sessions
    : > "$STUB_LOG"
    code=0
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "second arrêt complet"
    assert_contains "$output" "#68 : sans session, issue en « Needs human »" "68 mise en attente"
    assert_contains "$(stub_log)" "mise en attente" "texte d'une livraison sans session"
    assert_not_contains "$(stub_log)" "gh issue comment 73" "73 en revue, rien à rendre"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "plus rien en attente"
}

test_comment_refused_after_the_move_is_posted_by_the_next_stop() {
    local worktree output
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background idle "done")"
    stub_exit gh.issue-comment.1 1
    "$STOP" > /dev/null || true
    assert_contains "$(cat "$(pause_path)")" "cut 68 1" "commentaire dû noté"
    issues "68:Needs human"
    sessions
    : > "$STUB_LOG"
    output=$("$STOP")
    assert_contains "$output" "#68 : session coupée par un arrêt précédent, issue laissée en « Needs human », commentaire posté" "commentaire posté"
    assert_contains "$(stub_log)" "La livraison a été coupée" "texte d'une issue coupée"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "entrée effacée"
}

test_lone_comment_refused_after_the_move_is_posted_by_the_next_stop() {
    local output
    add_worktree deliver-68 > /dev/null
    issues "68:In progress"
    sessions
    stub_exit gh.issue-comment.1 1
    "$STOP" > /dev/null || true
    assert_contains "$(cat "$(pause_path)")" "lone 68 1" "commentaire dû noté"
    issues "68:Needs human"
    : > "$STUB_LOG"
    output=$("$STOP")
    assert_contains "$output" "#68 : sans session, issue laissée en « Needs human », commentaire posté" "commentaire posté"
    assert_contains "$(stub_log)" "mise en attente" "texte d'une livraison sans session"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "entrée effacée"
}

test_entry_settled_by_the_first_sweep_is_dropped_even_if_the_lock_stays() {
    local worktree
    worktree=$(add_worktree deliver-68)
    printf '2026-12-05T09:00:00Z\ncut 68 1\n' > "$(pause_path)"
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #68" background busy working)"
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    AUTO_DELIVER_STOP_WAIT=1 "$STOP" 8>&- > /dev/null || true
    exec 8>&-
    assert_eq "1" "$(grep -c "^gh issue comment 68" "$STUB_LOG")" "un seul commentaire"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "entrée effacée"
}

test_unstopped_session_left_paused_by_the_second_sweep_is_not_reported() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    stub_repo
    stub_output gh.api-graphql.1 "$(items_page "$(item_node 68 "In review")")"
    stub_output gh.api-graphql.2 "$(items_page "$(item_node 68 "Needs human")")"
    stub_output gh.pr-list '[]'
    stub_output claude.agents.1 "[$(session a1 "$worktree" "deliver #68" background busy working)]"
    stub_output claude.agents.2 "[$(session a1 "$worktree" "deliver #68" background idle "done")]"
    stub_exit claude.stop-a1 1
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_not_contains "$output" "à arrêter à la main" "pas d'échec"
    assert_contains "$output" "#68 : session a1 en pause, laissée ouverte" "laissée ouverte"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "rien de noté"
}

test_unstopped_session_gone_by_the_second_sweep_is_settled() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    stub_output claude.agents.1 "[$(session a1 "$worktree" "deliver #68" background busy working)]"
    stub_output claude.agents.2 '[]'
    stub_exit claude.stop-a1 1
    output=$("$STOP") || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_contains "$output" "#68 : session a1 terminée d'elle-même, issue en « Needs human »" "rendue"
    assert_not_contains "$output" "à arrêter à la main" "pas d'échec"
}

test_session_without_id_is_reported_once_and_its_issue_noted() {
    local worktree output code=0
    worktree=$(add_worktree deliver-68)
    issues "68:In progress"
    sessions "$(session "" "$worktree" "deliver #68" background busy working)"
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_eq "1" "$(grep -c "session sans identifiant" <<< "$output")" "une seule ligne"
    assert_contains "$(cat "$(pause_path)")" "cut 68 1" "issue notée"
}

test_lone_entry_waits_when_the_sessions_are_unsure() {
    add_worktree deliver-40 > /dev/null
    printf '2026-12-05T09:00:00Z\nlone 40 0\n' > "$(pause_path)"
    issues "40:In progress"
    stub_output claude.agents.1 '[]'
    stub_exit claude.agents.2 1
    "$STOP" > /dev/null || true
    assert_not_contains "$(stub_log)" "gh issue comment 40" "rien rendu"
    assert_contains "$(cat "$(pause_path)")" "lone 40" "entrée gardée"
}

test_lone_entry_without_worktree_is_left_to_the_human() {
    local code=0
    printf '2026-12-05T09:00:00Z\nlone 7 0\n' > "$(pause_path)"
    issues "7:In progress"
    sessions
    "$STOP" > /dev/null || code=$?
    assert_eq "0" "$code" "code de sortie"
    assert_not_contains "$(stub_log)" "gh issue comment 7" "rien rendu"
    assert_eq "1" "$(wc -l < "$(pause_path)")" "entrée effacée"
}

test_pause_put_by_touch_gets_its_time() {
    : > "$(pause_path)"
    issues
    sessions
    "$STOP" > /dev/null
    [[ "$(head -n 1 "$(pause_path)")" =~ ^[0-9]{4}- ]] || fail "heure absente"
}

test_incomplete_stop_asks_for_the_comment() {
    local output
    stub_repo
    stub_exit gh.api-graphql 1
    stub_output gh.pr-list '[]'
    sessions
    output=$("$STOP") || true
    assert_contains "$output" "commente chaque issue notée" "recours complet"
}

test_unreadable_board_says_no_comment_is_posted() {
    local output
    stub_repo
    stub_exit gh.api-graphql 1
    sessions
    output=$("$STOP") || true
    assert_contains "$output" "ni aucun commentaire posté" "compte rendu"
}

test_failed_second_read_hands_back_no_delivery_without_session() {
    local output code=0
    add_worktree deliver-68 > /dev/null
    issues "68:In progress"
    stub_output claude.agents.1 "[]"
    stub_exit claude.agents.2 1
    output=$("$STOP") || code=$?
    assert_eq "1" "$code" "code de sortie"
    assert_not_contains "$(stub_log)" "gh project item-edit" "colonne gardée"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    assert_contains "$output" "#68 : sans session vue, liste des sessions ou colonnes incertaines : issue notée" "compte rendu"
}

test_busy_session_of_an_issue_off_the_board() {
    local worktree output
    worktree=$(add_worktree deliver-80)
    issues "68:In progress"
    sessions "$(session a1 "$worktree" "deliver #80" background busy working)"
    output=$("$STOP")
    assert_contains "$output" "#80 : session a1 arrêtée, issue laissée en « hors du projet », commentaire posté" "compte rendu"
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
    assert_contains "$output" "acme/widgets : boucle en pause" "passage inerte"
    assert_not_contains "$(stub_log)" "gh api" "board non lu"
    assert_not_contains "$(stub_log)" "claude" "aucun appel à claude"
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
    assert_contains "$output" "Pour reprendre : deliver-stop --resume dans $SANDBOX/main, ou rm" "consigne"
    assert_not_contains "$output" "/deliver:auto resume" "pas la levée de la machine"
    assert_contains "$output" "rm $(pause_path)" "autre consigne"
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
    assert_contains "$output" "retouche" "relances automatiques annoncées"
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

test_preparation_session_is_stopped_and_marked_due() {
    local worktree output
    worktree="$SANDBOX/main/.claude/worktrees/deliver-prepare-68"
    git -C "$SANDBOX/main" worktree add -q --detach "$worktree" main
    config_set '.statuses.toDefine = "To be defined" | .statuses.backlog = "Backlog"'
    issues "68:To be defined"
    sessions "$(session p1 "$worktree" "deliver-prepare widgets#68" background busy working)"
    output=$("$STOP")
    assert_contains "$(stub_log)" "claude stop p1" "préparation arrêtée"
    assert_contains "$output" "#68 : préparation arrêtée (session p1), relancée à la reprise" "compte rendu"
    assert_not_contains "$(stub_log)" "gh project item-edit" "colonne gardée"
    assert_not_contains "$(stub_log)" "gh issue comment" "aucun commentaire"
    assert_eq "due" "$(cat "$XDG_STATE_HOME/deliver/prepare/acme__widgets__68" 2>/dev/null)" "relance due"
    [ -d "$worktree" ] || fail "worktree laissé au passage"
}

test_topic_session_named_prepare_is_not_a_preparation() {
    local worktree output
    worktree=$(add_worktree deliver-prepare-release)
    issues
    sessions "$(session t1 "$worktree" "" background busy working)"
    output=$("$STOP" 2>&1)
    assert_contains "$(stub_log)" "claude stop t1" "session arrêtée"
    assert_not_contains "$output" "préparation arrêtée" "pas une préparation"
    [ ! -d "$XDG_STATE_HOME/deliver/prepare" ] || assert_eq "" "$(find "$XDG_STATE_HOME/deliver/prepare" -type f)" "aucun repère"
}

test_finished_preparation_session_owes_no_relaunch() {
    local worktree
    worktree="$SANDBOX/main/.claude/worktrees/deliver-prepare-68"
    git -C "$SANDBOX/main" worktree add -q --detach "$worktree" main
    config_set '.statuses.toDefine = "To be defined" | .statuses.backlog = "Backlog"'
    issues "68:To be defined"
    sessions "$(session p1 "$worktree" "deliver-prepare widgets#68" background idle "done")"
    "$STOP" > /dev/null 2>&1
    assert_contains "$(stub_log)" "claude stop p1" "session arrêtée"
    [ ! -e "$XDG_STATE_HOME/deliver/prepare/acme__widgets__68" ] || fail "relance due après une préparation finie"
}

run_tests
