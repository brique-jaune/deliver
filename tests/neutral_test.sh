#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

forbidden_pattern() {
    local words=("qoo""ize" "cas""tor" "brique""-jaune" "doc""ker")
    local board="pro""ject(_number)?[ =:]*3\\b"
    local joined
    joined=$(IFS='|'; echo "${words[*]}")
    echo "$joined|$board"
}

plugin_files() {
    {
        git -C "$PLUGIN_DIR" ls-files
        git -C "$PLUGIN_DIR" ls-files --others --exclude-standard
    } | sort -u
}

test_no_file_names_the_original_project() {
    local pattern file hits=""
    pattern=$(forbidden_pattern)
    while read -r file; do
        [ -n "$file" ] && [ -f "$PLUGIN_DIR/$file" ] || continue
        if grep -qiE -- "$pattern" "$PLUGIN_DIR/$file"; then
            hits="$hits $file:$(grep -niE -- "$pattern" "$PLUGIN_DIR/$file" | head -n 1 | cut -d: -f1)"
        fi
        if grep -qiE -- "$pattern" <<< "$file"; then
            hits="$hits $file(nom)"
        fi
    done <<< "$(plugin_files)"
    assert_eq "" "$hits" "fichiers à neutraliser"
}

test_pattern_catches_each_forbidden_word() {
    local pattern sample
    pattern=$(forbidden_pattern)
    for sample in "Qoo""ize" "CAS""TOR dev" "brique""-jaune/deliver" "doc""ker compose" "pro""ject 3" "pro""ject_number=3" "pro""ject: 3"; do
        grep -qiE -- "$pattern" <<< "$sample" || fail "« $sample » non détecté"
    done
    for sample in "project 30" "projet 3" "project 7"; do
        grep -qiE -- "$pattern" <<< "$sample" && fail "« $sample » détecté à tort"
    done
    return 0
}

run_tests
