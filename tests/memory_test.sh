#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

MEMORY="$BIN_DIR/deliver-memory"

memory_dir() {
    echo "$(git -C "$SANDBOX/main" rev-parse --path-format=absolute --git-common-dir)/deliver-memory"
}

note_file() {
    printf '%s\n' "$1" > "$SANDBOX/note.md"
    echo "$SANDBOX/note.md"
}

write_note() {
    "$MEMORY" write "$1" "$(note_file "$2")"
}

test_memory_lives_in_the_common_git_directory() {
    local worktree
    assert_eq "$(memory_dir)" "$("$MEMORY" path)" "dépôt principal"
    worktree=$(add_worktree deliver-12)
    assert_eq "$(memory_dir)" "$(cd "$worktree" && "$MEMORY" path)" "même dossier depuis un worktree"
}

test_a_note_written_in_one_worktree_is_read_from_another() {
    local first second output
    first=$(add_worktree deliver-12)
    second=$(add_worktree deliver-13)
    output=$(cd "$first" && write_note seed-command "$(printf '# make seed efface la base de test\n\nVoir scripts/seed.sh:12 et la revue de #12.')")
    assert_eq "0" "$?" "écriture"
    assert_contains "$output" "seed-command" "compte rendu"
    assert_contains "$(cd "$second" && "$MEMORY" index)" "- \`seed-command\` : make seed efface la base de test" "index lu par la livraison suivante"
    assert_contains "$(cd "$second" && "$MEMORY" show seed-command)" "Voir scripts/seed.sh:12" "détail lu à la demande"
    assert_eq "" "$(git -C "$second" status --porcelain)" "aucun fichier dans l'arbre de travail"
    assert_eq "" "$(git -C "$SANDBOX/main" status --porcelain)" "dépôt principal intact"
}

test_index_file_is_kept_in_step_with_the_notes() {
    write_note b-note "B résumé" > /dev/null
    write_note a-note "# A résumé" > /dev/null
    assert_eq "# Mémoire des livraisons

- \`a-note\` : A résumé
- \`b-note\` : B résumé" "$(cat "$(memory_dir)/index.md")" "index trié"
    write_note a-note "A corrigé" > /dev/null
    assert_contains "$("$MEMORY" index)" "- \`a-note\` : A corrigé" "note remplacée"
    "$MEMORY" remove b-note > /dev/null
    assert_eq "0" "$?" "suppression"
    assert_not_contains "$("$MEMORY" index)" "b-note" "note retirée de l'index"
    [ ! -e "$(memory_dir)/b-note.md" ] || fail "fichier de la note supprimé"
}

test_empty_memory_has_an_empty_index() {
    local output
    output=$("$MEMORY" index)
    assert_eq "0" "$?" "code de sortie"
    assert_eq "" "$output" "rien à lire"
}

test_index_is_capped() {
    local i output
    for i in $(seq 1 30); do
        write_note "note-$i" "Leçon $i" > /dev/null || fail "note $i refusée"
    done
    output=$(write_note note-31 "Leçon 31" 2>&1)
    assert_eq "1" "$?" "trente et unième note refusée"
    assert_contains "$output" "mémoire pleine" "message"
    assert_contains "$output" "/deliver:memory" "renvoi vers le tri"
    write_note note-3 "Leçon 3 revue" > /dev/null
    assert_eq "0" "$?" "une note existante se remplace encore"
    assert_eq "32" "$("$MEMORY" index | wc -l | tr -d ' ')" "titre, ligne vide et trente notes"
}

test_long_summary_or_note_is_refused() {
    local output
    output=$(write_note long-summary "$(printf 'é%.0s' $(seq 1 151))" 2>&1)
    assert_eq "1" "$?" "résumé trop long"
    assert_contains "$output" "150" "plafond du résumé"
    write_note max-summary "$(printf 'é%.0s' $(seq 1 150))" > /dev/null
    assert_eq "0" "$?" "150 caractères accentués acceptés"
    output=$(write_note long-note "$(printf 'Résumé\n\n%s' "$(head -c 1500 /dev/zero | tr '\0' x)")" 2>&1)
    assert_eq "1" "$?" "note trop longue"
    assert_contains "$output" "1500" "plafond de la note"
    [ ! -e "$(memory_dir)/long-note.md" ] || fail "note refusée non écrite"
}

test_invalid_notes_are_refused() {
    local output
    output=$(write_note "Bad Name" "Résumé" 2>&1)
    assert_eq "1" "$?" "nom invalide"
    output=$(write_note ../escape "Résumé" 2>&1)
    assert_eq "1" "$?" "chemin refusé"
    output=$(write_note index "Résumé" 2>&1)
    assert_eq "1" "$?" "nom réservé"
    output=$(write_note empty "" 2>&1)
    assert_eq "1" "$?" "résumé vide"
    output=$("$MEMORY" write absent "$SANDBOX/absent.md" 2>&1)
    assert_eq "1" "$?" "fichier absent"
    output=$("$MEMORY" show absent 2>&1)
    assert_eq "1" "$?" "note absente"
    assert_contains "$output" "absent" "message"
    output=$("$MEMORY" remove absent 2>&1)
    assert_eq "1" "$?" "suppression d'une note absente"
    output=$("$MEMORY" nothing 2>&1)
    assert_eq "1" "$?" "sous-commande inconnue"
    assert_contains "$output" "usage" "usage"
}

test_tidy_is_due_after_the_configured_days() {
    "$MEMORY" due
    assert_eq "1" "$?" "mémoire vide : rien à trier"
    write_note lesson "Leçon" > /dev/null
    "$MEMORY" due
    assert_eq "0" "$?" "jamais triée"
    "$MEMORY" tidied
    "$MEMORY" due
    assert_eq "1" "$?" "triée à l'instant"
    echo $(($(date +%s) - 8 * 86400)) > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "0" "$?" "triée il y a huit jours, défaut de sept"
    config_set '.memory.tidyDays = 10'
    "$MEMORY" due
    assert_eq "1" "$?" "plafond de dix jours"
    printf '%s\n' "$(jq -c 'del(.memory)' "$CONFIG" | sed 's/^{/{"memory":{"tidyDays":1e1},/')" > "$CONFIG"
    "$MEMORY" tidied
    "$MEMORY" due
    assert_eq "1" "$?" "1e1 : pas dû juste après le tri"
    echo $(($(date +%s) - 8 * 86400)) > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "1" "$?" "1e1 lu comme dix : pas dû après huit jours"
    echo $(($(date +%s) - 11 * 86400)) > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "0" "$?" "1e1 : dû après onze jours"
    printf '%s\n' "$(jq -c 'del(.memory)' "$CONFIG" | sed 's/^{/{"memory":{"tidyDays":7.0},/')" > "$CONFIG"
    echo $(($(date +%s) - 6 * 86400)) > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "1" "$?" "7.0 : pas dû après six jours"
    echo $(($(date +%s) - 8 * 86400)) > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "0" "$?" "7.0 lu comme sept : dû après huit jours"
    config_set '.memory.tidyDays = 3650'
    "$MEMORY" tidied
    "$MEMORY" due
    assert_eq "1" "$?" "plus grand délai permis : pas dû juste après le tri"
    rm "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "0" "$?" "plus grand délai permis, jamais triée : dû"
    config_set '.memory.tidyDays = 0'
    "$MEMORY" due 2> /dev/null
    assert_eq "2" "$?" "configuration invalide : erreur, pas « rien à trier »"
}

test_odd_tidy_stamps_make_the_tidy_due() {
    write_note lesson "Leçon" > /dev/null
    printf '%s\n' "$(printf '%010d' $(($(date +%s) - 86400)))" > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "1" "$?" "zéros en tête lus en base dix"
    printf '%s\n' "$(printf '%020d' $(($(date +%s) - 86400)))" > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "1" "$?" "long seulement par ses zéros en tête : lu"
    echo 0089 > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "0" "$?" "0089 : très ancien, dû"
    echo 99999999999999999999 > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "0" "$?" "tampon trop long : dû"
    echo $(($(date +%s) + 60)) > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "1" "$?" "horloge reculée d'une minute : triée à l'instant"
    echo $(($(date +%s) + 30 * 86400)) > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "0" "$?" "tampon loin dans le futur : dû"
    echo abc > "$(memory_dir)/.tidied"
    "$MEMORY" due
    assert_eq "0" "$?" "tampon illisible : dû"
}

test_outside_a_repository_fails_instead_of_guessing() {
    local output
    output=$(cd "$SANDBOX" && AUTO_DELIVER_ROOT="$SANDBOX/stubs" "$MEMORY" index 2>&1)
    assert_eq "2" "$?" "code de sortie"
    assert_contains "$output" "dépôt" "message"
    [ ! -e /deliver-memory ] || fail "aucun dossier à la racine"
}

test_proposals_are_kept_apart_from_the_index() {
    local output
    write_note lesson "Leçon" > /dev/null
    printf -- '- README.md : la base de test se remet à zéro par make seed (note seed-command)\n' > "$SANDBOX/proposals.md"
    output=$("$MEMORY" proposals "$SANDBOX/proposals.md")
    assert_eq "0" "$?" "écriture"
    assert_contains "$output" "1 proposition" "compte rendu"
    assert_contains "$("$MEMORY" proposals)" "README.md : la base de test" "relecture"
    assert_not_contains "$("$MEMORY" index)" "README.md" "hors de l'index chargé à chaque livraison"
    assert_eq "1" "$("$MEMORY" proposals --count)" "compte"
    : > "$SANDBOX/proposals.md"
    "$MEMORY" proposals "$SANDBOX/proposals.md" > /dev/null
    assert_eq "" "$("$MEMORY" proposals)" "propositions vidées"
    assert_eq "0" "$("$MEMORY" proposals --count)" "compte nul"
    printf -- '- README.md : une leçon\n' > "$SANDBOX/proposals.md"
    "$MEMORY" proposals "$SANDBOX/proposals.md" > /dev/null
    write_note other "Autre leçon" > /dev/null
    assert_not_contains "$("$MEMORY" index)" "proposals" "index régénéré sans les propositions"
    assert_contains "$(write_note other "Autre" 2>&1)" "(2/30)" "les propositions ne prennent pas de place"
    output=$(write_note proposals "Résumé" 2>&1)
    assert_eq "1" "$?" "nom réservé aux propositions"
    output=$("$MEMORY" show proposals 2>&1)
    assert_eq "1" "$?" "les propositions ne se lisent pas comme une note"
    "$MEMORY" remove lesson other > /dev/null
    "$MEMORY" due
    assert_eq "1" "$?" "des propositions sans note : rien à trier"
    head -c 4001 /dev/zero | tr '\0' x > "$SANDBOX/proposals.md"
    output=$("$MEMORY" proposals "$SANDBOX/proposals.md" 2>&1)
    assert_eq "1" "$?" "propositions trop longues"
}

run_tests
