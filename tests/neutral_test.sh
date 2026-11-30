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

# The README names the plugin's own repository so that its install lines can be
# copied as they are (issue #3). Only that exact reference is tolerated, and only
# in the README: any other mention stays forbidden.
install_repository() {
    echo "brique""-jaune/deliver"
}

listed_files() {
    {
        git -C "$1" ls-files
        git -C "$1" ls-files --others --exclude-standard
    } | sort -u
}

checked_content() {
    local dir=$1 file=$2
    if [[ "$file" == README.md ]]; then
        sed "s#$(install_repository)##g" "$dir/$file"
    else
        cat "$dir/$file"
    fi
}

neutrality_hits() {
    local dir=$1 pattern file line hits=""
    pattern=$(forbidden_pattern)
    while read -r file; do
        [[ -n "$file" && -f "$dir/$file" ]] || continue
        line=$(checked_content "$dir" "$file" | grep -niE -- "$pattern" | head -n 1 | cut -d: -f1)
        [[ -n "$line" ]] && hits="$hits $file:$line"
        if grep -qiE -- "$pattern" <<< "$file"; then
            hits="$hits $file(nom)"
        fi
    done <<< "$(listed_files "$dir")"
    echo "$hits"
}

test_no_file_names_the_original_project() {
    assert_eq "" "$(neutrality_hits "$PLUGIN_DIR")" "fichiers à neutraliser"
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

test_readme_may_name_only_the_install_repository() {
    local dir
    dir=$(mktemp -d)
    git init -q "$dir"
    mkdir -p "$dir/docs"
    printf 'claude plugin marketplace add %s --scope user\n' "$(install_repository)" > "$dir/README.md"
    assert_eq "" "$(neutrality_hits "$dir")" "README qui cite le dépôt d'installation"

    printf 'ok\nvoir %s\n' "brique""-jaune/autre" >> "$dir/README.md"
    printf '%s\n' "$(install_repository)" > "$dir/docs/notes.md"
    assert_eq " README.md:3 docs/notes.md:1" "$(neutrality_hits "$dir")" "autres mentions"
    rm -rf "$dir"
}

run_tests
