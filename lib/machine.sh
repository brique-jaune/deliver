#!/usr/bin/env bash
# shellcheck disable=SC2034
# What belongs to the machine rather than to one repository: the registry of
# the repositories it follows, its settings, the inbox of issues to look at and
# the board sweep that fills it. Sourced by lib/deliver.sh.

deliver_config_dir() {
    echo "${XDG_CONFIG_HOME:-$HOME/.config}/deliver"
}

deliver_state_dir() {
    echo "${XDG_STATE_HOME:-$HOME/.local/state}/deliver"
}

registry_file() {
    echo "$(deliver_config_dir)/repos"
}

machine_config_path() {
    echo "$(deliver_config_dir)/config.json"
}

inbox_dir() {
    echo "$(deliver_state_dir)/inbox"
}

global_pause_file() {
    echo "$(deliver_state_dir)/paused"
}

# Prints one line saying the machine is paused, and since when, or fails when it
# is not. The file holds the UTC time it was put at (none when put by touch).
global_pause_notice() {
    local file since
    file=$(global_pause_file)
    [ -e "$file" ] || return 1
    since=$(pause_since "$file")
    echo "machine en pause${since:+ depuis $since} ($file) : aucun passage ne lance, reprend ni arrête rien. Pour reprendre : /deliver:auto resume."
}

# Puts the pause of the machine, with its UTC time. Returns 0 when put now, 3
# when it was already there, 1 when it cannot be written (why, on stderr).
put_global_pause() {
    local file
    file=$(global_pause_file)
    [ ! -e "$file" ] || return 3
    if ! mkdir -p "$(dirname "$file")" 2> /dev/null; then
        echo "dossier $(dirname "$file") non créé" >&2
        return 1
    fi
    # noclobber: of two pauses put at once, the first keeps its time.
    ( set -C; date -u +%Y-%m-%dT%H:%M:%SZ > "$file" ) 2> /dev/null && return 0
    [ ! -e "$file" ] || return 3
    echo "$file non écrit" >&2
    return 1
}

worker_lock_file() {
    echo "$(deliver_state_dir)/worker.lock"
}

lowercase() {
    tr '[:upper:]' '[:lower:]' <<< "$1"
}

# An <owner>/<repo> name as GitHub allows it: the owner without underscore, so
# that the inbox can split its file names.
valid_repo_name() {
    [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+$ ]] && [[ "${1#*/}" != . ]] && [[ "${1#*/}" != .. ]]
}

# Whether $1 is the top of a Git repository (its main repository or a worktree
# of it), not merely a directory inside another one (a versioned home, say).
is_git_repo() {
    local top
    top=$(git -C "$1" rev-parse --show-toplevel 2> /dev/null) && [ -n "$top" ] || return 1
    [ "$(cd "$top" 2> /dev/null && pwd -P)" = "$(cd "$1" 2> /dev/null && pwd -P)" ]
}

# ---------------------------------------------------------------------------
# Registry: one line per repository, "<absolute path of the main
# repository><TAB><owner>/<repo>". Written under a lock, by replacing the file.

registry_lines() {
    local file
    file=$(registry_file)
    [ -f "$file" ] || return 0
    awk -F '\t' 'NF == 2 && $1 ~ /^\// && $2 ~ /^[A-Za-z0-9][A-Za-z0-9-]*\/[A-Za-z0-9._-]+$/ && $2 !~ /\/\.\.?$/' "$file"
}

registry_name_of() {
    registry_lines | awk -F '\t' -v path="$1" '$1 == path { print $2; exit }'
}

# Runs "$@" with the registry locked, so that two registrations at once never
# lose a line.
with_registry_lock() {
    local dir status=0
    dir=$(deliver_config_dir)
    mkdir -p "$dir" || return 1
    (
        flock -w 10 7 || exit 1
        "$@"
    ) 7> "$dir/repos.lock" || status=$?
    return "$status"
}

registry_write() {
    local file temporary
    file=$(registry_file)
    temporary=$(mktemp "$file.XXXXXX") || return 1
    if ! cat > "$temporary" || ! mv -f "$temporary" "$file"; then
        rm -f "$temporary"
        return 1
    fi
}

# Fails with 3, saying so, when the name is already registered for another path:
# two clones of one GitHub repository would share its board, and only one of
# them would ever be triaged.
registry_put() {
    local path="$1" name="$2" other
    other=$(registry_lines | awk -F '\t' -v path="$path" -v name="$(lowercase "$name")" '$1 != path && tolower($2) == name { print $1; exit }')
    if [ -n "$other" ]; then
        echo "$name est déjà inscrit pour $other : un seul clone par dépôt GitHub (deliver-repos remove $other d'abord, pour inscrire $path)" >&2
        return 3
    fi
    { registry_lines | awk -F '\t' -v path="$path" '$1 != path'; printf '%s\t%s\n' "$path" "$name"; } | registry_write
}

# Adds or updates a repository; prints nothing when the same line is there.
registry_add() {
    local path="$1" name="$2"
    [ "$(registry_name_of "$path")" != "$name" ] || return 0
    with_registry_lock registry_put "$path" "$name"
}

registry_drop() {
    local target="$1" lowered
    lowered=$(lowercase "$target")
    registry_lines | awk -F '\t' -v path="$target" -v name="$lowered" '$1 != path && tolower($2) != name' | registry_write
}

# Removes a repository by its path or its name; fails when none matches.
registry_remove() {
    local target="$1" lowered
    lowered=$(lowercase "$target")
    registry_lines | awk -F '\t' -v path="$target" -v name="$lowered" '$1 == path || tolower($2) == name { found = 1 } END { exit !found }' || return 1
    with_registry_lock registry_drop "$target"
}

# The <owner>/<repo> of the current repository: from the registry, else from
# GitHub. Cached for the process.
REPO_NAME_CACHE=""
repo_name_with_owner() {
    local root name
    if [ -n "$REPO_NAME_CACHE" ]; then
        echo "$REPO_NAME_CACHE"
        return
    fi
    root=$(main_root) || return 1
    name=$(registry_name_of "$root")
    if [ -z "$name" ]; then
        name=$(cd "$root" && gh repo view --json nameWithOwner --jq .nameWithOwner 9>&-) || return 1
    fi
    valid_repo_name "$name" || return 1
    REPO_NAME_CACHE=$name
    echo "$name"
}

# Registers the repository of the current directory when it has a
# .claude/deliver.json (the main repository's). Prints one line when it was not
# registered yet; fails, saying why, when its name cannot be read.
register_here() {
    local root name
    root=$(main_root 2> /dev/null) || return 0
    [ -n "$root" ] && [ -f "$root/.claude/deliver.json" ] || return 0
    [ -z "$(registry_name_of "$root")" ] || return 0
    if ! name=$(cd "$root" && gh repo view --json nameWithOwner --jq .nameWithOwner 9>&-) || ! valid_repo_name "$name"; then
        echo "inscription de $root impossible : nom du dépôt illisible ($SCOPE_HINT)" >&2
        return 1
    fi
    local status=0
    with_registry_lock registry_put "$root" "$name" || status=$?
    if [ "$status" -ne 0 ]; then
        [ "$status" -eq 3 ] || echo "inscription de $root impossible : registre $(registry_file) non écrit" >&2
        return 1
    fi
    echo "dépôt inscrit : $name ($root)"
}

# The configuration of a registered repository, read from its main repository
# whatever DELIVER_CONFIG says. Prints the effective configuration as one JSON
# line, or the errors on stderr.
repo_config_json() {
    (
        unset DELIVER_CONFIG DELIVER_LOCAL_CONFIG
        export AUTO_DELIVER_ROOT="$1"
        cd "$1" 2> /dev/null || exit 1
        errors=$(mktemp) || exit 1
        if load_config 2> "$errors"; then
            rm -f "$errors"
            printf '%s\n' "$DELIVER_CONFIG_JSON"
            exit 0
        fi
        grep -v -x -F "$DELIVER_SETUP_HINT" "$errors" | grep -v '^[[:space:]]*$' | head -n 1 >&2
        rm -f "$errors"
        exit 1
    ) 9>&-
}

# The state of a registered repository ($1: the path of its main repository):
# suivi, non suivi or ignoré, and why, in one line.
registry_state() {
    local path="$1" errors
    if [ ! -d "$path" ]; then
        echo "ignoré : dépôt absent"
    elif ! is_git_repo "$path"; then
        echo "ignoré : pas un dépôt Git"
    elif [ ! -f "$path/.claude/deliver.json" ]; then
        echo "non suivi : pas de .claude/deliver.json"
    elif errors=$(repo_config_json "$path" 2>&1 > /dev/null); then
        echo "suivi"
    else
        echo "ignoré : configuration invalide${errors:+ ($errors)}"
    fi
}

# The repositories this machine follows: registered, and whose main repository
# has a valid .claude/deliver.json. Prints one JSON object per line ({path,
# name, config}); a missing path, a path that is no Git repository or an
# invalid file is reported on stderr, one line per repository; a repository
# without file is silently left out.
tracked_repos() {
    local path name config errors file
    file=$(mktemp) || return 1
    while IFS=$'\t' read -r path name; do
        [ -n "$path" ] || continue
        if [ ! -d "$path" ]; then
            echo "$name ignoré : dépôt absent ($path), deliver-repos remove $path pour l'oublier" >&2
            continue
        fi
        if ! is_git_repo "$path"; then
            echo "$name ignoré : $path n'est pas un dépôt Git, deliver-repos remove $path pour l'oublier" >&2
            continue
        fi
        [ -f "$path/.claude/deliver.json" ] || continue
        if ! config=$(repo_config_json "$path" 2> "$file"); then
            errors=$(cat "$file")
            echo "$name ignoré : configuration invalide${errors:+ ($errors)}" >&2
            continue
        fi
        jq -c -n --arg path "$path" --arg name "$name" --argjson config "$config" '{path: $path, name: $name, config: $config}'
    done <<< "$(registry_lines)"
    rm -f "$file"
}

# ---------------------------------------------------------------------------
# Machine settings: ~/.config/deliver/config.json, optional.

MACHINE_DEFAULTS='.loop = ((.loop // {}) | if type == "object" then (.interval //= "5m" | .maxParallel //= 2) else . end)'

MACHINE_VALIDATION="$DELIVER_RULES"'
(keys[] | select(. != "loop") | "\(.) : seule la clé loop se règle pour la machine"),
(select(has("loop")) | .loop
    | if type == "object" then to_entries[] | select(.key != "stallMinutes") | loop_error(.key; .value)
      else "loop : objet attendu" end),
(select(.loop | type == "object" and has("stallMinutes")) | "loop.stallMinutes : se règle par dépôt, dans .claude/deliver.json ou .claude/deliver.local.json")'

machine_config_errors() {
    local file
    file=$(machine_config_path)
    [ -f "$file" ] || return 0
    if ! json_object "$file"; then
        echo "configuration de la machine illisible, un objet JSON est attendu : $file"
        return
    fi
    jq -r --arg file "$file" "$MACHINE_VALIDATION | \"\\(.) (\\(\$file))\"" "$file"
}

# Loads the machine settings into MACHINE_CONFIG_JSON (defaults filled in);
# fails, printing the errors, on an invalid file.
load_machine_config() {
    local file errors
    file=$(machine_config_path)
    errors=$(machine_config_errors)
    if [ -n "$errors" ]; then
        printf '%s\n' "$errors" >&2
        return 1
    fi
    if [ -f "$file" ]; then
        MACHINE_CONFIG_JSON=$(jq -c "$MACHINE_DEFAULTS | .loop.maxParallel |= (if (tostring | test(\"^[0-9]+\$\")) then . else floor end)" "$file")
    else
        MACHINE_CONFIG_JSON=$(jq -c -n "{} | $MACHINE_DEFAULTS")
    fi
}

machine_get() {
    jq -r "$1" <<< "$MACHINE_CONFIG_JSON"
}

# ---------------------------------------------------------------------------
# Inbox: one file per issue to look at, named <owner>__<repo>__<N> in lower
# case; each line "<UTC time> <source> [<column seen>]", informative only.

inbox_key() {
    local name number
    name=$(lowercase "$1")
    number=$((10#$2))
    echo "${name%%/*}__${name#*/}__$number"
}

# Prints "<owner>/<repo> <N>" for an inbox file name, or fails.
inbox_parse() {
    local key="$1" owner rest repo number
    [[ "$key" =~ ^[a-z0-9][a-z0-9-]*__.+__[0-9]{1,9}$ ]] || return 1
    owner=${key%%__*}
    rest=${key#*__}
    number=${rest##*__}
    repo=${rest%__*}
    echo "$owner/$repo $number"
}

inbox_add() {
    local name="$1" number="$2" source="$3" column="${4:-}" dir line
    valid_repo_name "$name" || { echo "dépôt invalide : $name (<owner>/<repo> attendu)" >&2; return 1; }
    if ! [[ "$number" =~ ^[0-9]{1,9}$ ]] || [ "$((10#$number))" -eq 0 ]; then
        echo "numéro d'issue invalide : $number (entier positif de 1 à 9 chiffres)" >&2
        return 1
    fi
    [[ "$source" =~ ^[A-Za-z0-9._:-]+$ ]] || { echo "source invalide : $source (lettres, chiffres, . _ : -)" >&2; return 1; }
    case "$column" in
        *$'\n'*) echo "colonne invalide : saut de ligne" >&2; return 1 ;;
    esac
    dir=$(inbox_dir)
    mkdir -p "$dir/processing" || return 1
    line="$(date -u +%Y-%m-%dT%H:%M:%SZ) $source${column:+ $column}"
    printf '%s\n' "$line" >> "$dir/$(inbox_key "$name" "$number")"
}

# The inbox files waiting (or those of the directory $1, such as processing/),
# one name per line, in no particular order.
inbox_keys() {
    local dir file
    dir=${1:-$(inbox_dir)}
    [ -d "$dir" ] || return 0
    for file in "$dir"/*; do
        [ -f "$file" ] || continue
        inbox_parse "${file##*/}" > /dev/null || continue
        echo "${file##*/}"
    done
}

# Moves back to the inbox what a dead worker left in processing/.
inbox_requeue() {
    local dir file
    dir=$(inbox_dir)
    [ -d "$dir/processing" ] || return 0
    for file in "$dir/processing"/*; do
        [ -f "$file" ] || continue
        inbox_release "${file##*/}"
    done
}

# Takes an item: moved, atomically, to processing/.
inbox_take() {
    local dir
    dir=$(inbox_dir)
    mkdir -p "$dir/processing" && mv -f "$dir/$1" "$dir/processing/$1" 2> /dev/null
}

# Puts an item taken back in the inbox, keeping a signal that came meanwhile.
inbox_release() {
    local dir
    dir=$(inbox_dir)
    [ -f "$dir/processing/$1" ] || return 0
    if [ -f "$dir/$1" ]; then
        cat "$dir/processing/$1" >> "$dir/$1" && rm -f "$dir/processing/$1"
    else
        mv -f "$dir/processing/$1" "$dir/$1"
    fi
}

inbox_done() {
    rm -f "$(inbox_dir)/processing/$1"
}

# ---------------------------------------------------------------------------
# Board sweep.

# The columns of the roles a worker acts on.
ACTIVE_ROLES='[.statuses.ready, .statuses.inProgress, .statuses.needsHuman, .statuses.inReview, .statuses.toDefine | strings]'

# Reads again the name of a registered repository ($1: its path, $2: the name
# registered) on GitHub; when it changed (renamed, moved to another owner),
# updates the registry, unless REGISTRY_READ_ONLY is set (a dry run), and prints
# "note<TAB><what happened>". Says nothing when the name cannot be read.
check_repo_name() {
    local path="$1" name="$2" actual status=0 errors
    actual=$(cd "$path" && gh repo view --json nameWithOwner --jq .nameWithOwner 2> /dev/null 9>&-) || return 0
    valid_repo_name "$actual" || return 0
    [ "$(lowercase "$actual")" != "$(lowercase "$name")" ] || return 0
    if [ -n "${REGISTRY_READ_ONLY:-}" ]; then
        printf 'note\t%s\n' "$name est devenu $actual sur GitHub : le registre sera mis à jour au premier vrai passage"
        return 0
    fi
    errors=$(with_registry_lock registry_put "$path" "$actual" 2>&1) || status=$?
    if [ "$status" -eq 0 ]; then
        printf 'note\t%s\n' "$name est devenu $actual sur GitHub : registre mis à jour, suivi sous ce nom dès le passage suivant"
    elif [ "$status" -eq 3 ]; then
        printf 'note\t%s\n' "$name est devenu $actual sur GitHub, registre non mis à jour : $errors"
    else
        printf 'note\t%s\n' "$name est devenu $actual sur GitHub, registre $(registry_file) non écrit : deliver-repos add dans $path"
    fi
}

# Reads every board the tracked repositories ($1: their lines, from
# tracked_repos) point to, once per board, and puts in the inbox each open issue
# of a repository on that board whose column has an active role, plus each issue
# in the done column that still has a delivery worktree. Prints on stdout one
# line "seen<TAB><owner>/<repo><TAB><N><TAB><column>" per issue put in the
# inbox, the only columns the worker trusts without reading the board again,
# "failed<TAB><path>" for each repository of a board that could not be read
# (said on stderr), so that the worker leaves them alone, and
# "note<TAB><message>" for a repository found renamed (see check_repo_name).
collect_boards() {
    local tracked="$1" boards board repos repo owner number field filter items failed=0 done_column numbers with_worktrees
    [ -n "$tracked" ] || return 0
    boards=$(jq -c -s 'group_by([.config.board.owner, .config.board.number, .config.board.statusField])[]
        | {owner: .[0].config.board.owner, number: .[0].config.board.number, field: .[0].config.board.statusField, repos: .}' <<< "$tracked")
    while IFS= read -r board; do
        [ -n "$board" ] || continue
        owner=$(jq -r .owner <<< "$board")
        number=$(jq -r .number <<< "$board")
        field=$(jq -r .field <<< "$board")
        repos=$(jq -r '[.repos[].name] | sort | join(",")' <<< "$board")
        filter="is:issue is:open repo:$repos"
        if ! items=$(board_items "$owner" "$number" "$field" "$filter"); then
            echo "lecture du projet $number de $owner en échec ou réponse inattendue ($SCOPE_HINT)" >&2
            jq -r '.repos[].path | "failed\t\(.)"' <<< "$board"
            failed=1
            continue
        fi
        # A repository with no item may have been renamed or moved: the board
        # then answers under its new name, which the filter does not ask for.
        while IFS=$'\t' read -r repo_path repo_name; do
            [ -n "$repo_path" ] || continue
            check_repo_name "$repo_path" "$repo_name"
        done <<< "$(jq -r --argjson board "$board" '([.[].repo | ascii_downcase]) as $seen
            | $board.repos[] | select((.name | ascii_downcase) as $name | $seen | index($name) | not) | "\(.path)\t\(.name)"' <<< "$items")"
        jq -r --argjson board "$board" "
            (\$board.repos | map({key: (.name | ascii_downcase), value: .}) | from_entries) as \$repos
            | .[] | . as \$item | \$repos[.repo | ascii_downcase] as \$repo
            | select(\$repo != null and ((\$repo.config | $ACTIVE_ROLES) | index(\$item.status)) != null)
            | \"\(\$repo.name)\t\(.number)\t\(.status)\"" <<< "$items" \
            | while IFS=$'\t' read -r name issue column; do
                inbox_add "$name" "$issue" sweep "$column" && printf 'seen\t%s\t%s\t%s\n' "$name" "$issue" "$column"
            done
        # The done issues that still have a delivery worktree, for the cleanup.
        while IFS= read -r done_column; do
            [ -n "$done_column" ] || continue
            with_worktrees=()
            while IFS= read -r repo; do
                [ -n "$repo" ] || continue
                numbers=$(worktree_numbers "$(jq -r .path <<< "$repo")")
                [ -n "$numbers" ] || continue
                with_worktrees+=("$(jq -c --arg numbers "$numbers" '. + {worktrees: ($numbers | split(" ") | map(tonumber))}' <<< "$repo")")
            done <<< "$(jq -c --arg column "$done_column" '.repos[] | select(.config.statuses.done == $column)' <<< "$board")"
            [ "${#with_worktrees[@]}" -gt 0 ] || continue
            with_worktrees=("$(printf '%s\n' "${with_worktrees[@]}" | jq -c -s .)")
            repos=$(jq -r '[.[].name] | join(",")' <<< "${with_worktrees[0]}")
            if ! items=$(board_items "$owner" "$number" "$field" "is:issue repo:$repos $(filter_text "$field"):$(filter_text "$done_column")"); then
                echo "lecture des issues « $done_column » du projet $number de $owner en échec ($SCOPE_HINT)" >&2
                failed=1
                continue
            fi
            jq -r --argjson repos "${with_worktrees[0]}" --arg column "$done_column" '
                ($repos | map({key: (.name | ascii_downcase), value: .}) | from_entries) as $map
                | .[] | . as $item | $map[.repo | ascii_downcase] as $repo
                | select($repo != null and $item.status == $column and ($repo.worktrees | index($item.number)) != null)
                | "\($repo.name)\t\(.number)"' <<< "$items" \
                | while IFS=$'\t' read -r name issue; do
                    inbox_add "$name" "$issue" sweep "$done_column" && printf 'seen\t%s\t%s\t%s\n' "$name" "$issue" "$done_column"
                done
        done <<< "$(jq -r '[.repos[].config.statuses.done] | unique | .[]' <<< "$board")"
    done <<< "$boards"
    return "$failed"
}

# The issue numbers of the delivery worktrees of a main repository, space
# separated.
worktree_numbers() {
    git -C "$1" worktree list --porcelain 9>&- | sed -n 's/^worktree //p' | while read -r worktree; do
        case "$worktree" in
            "$1/.claude/worktrees/deliver-"*) worktree_issue "$worktree" ;;
        esac
    done | sort -n | tr '\n' ' ' | sed 's/ $//'
}

BOARD_ITEMS_QUERY='query($owner: String!, $number: Int!, $field: String!, $filter: String!, $endCursor: String) {
  repositoryOwner(login: $owner) {
    ... on ProjectV2Owner {
      projectV2(number: $number) {
        items(first: 100, after: $endCursor, query: $filter) {
          pageInfo { hasNextPage endCursor }
          nodes {
            content { __typename ... on Issue { number repository { nameWithOwner } } }
            fieldValueByName(name: $field) { ... on ProjectV2ItemFieldSingleSelectValue { name } }
          }
        }
      }
    }
  }
}'

# The issues of a board matching a filter: [{number, repo, status}].
board_items() {
    local owner="$1" number="$2" field="$3" filter="$4" output
    output=$(gh api graphql --paginate -f query="$BOARD_ITEMS_QUERY" \
        -f owner="$owner" -F number="$number" -f field="$field" -f filter="$filter" 9>&-) || return 1
    jq -e -s 'length > 0 and all(.[]; (try .data.repositoryOwner.projectV2.items.nodes catch null | type) == "array")' \
        <<< "$output" > /dev/null 2>&1 || return 1
    jq -c -s '[.[].data.repositoryOwner.projectV2.items.nodes[] | select(type == "object" and (.content | type) == "object" and .content.__typename == "Issue" and ((try .content.repository.nameWithOwner catch null) | type) == "string" and (.content.number | type) == "number") | {number: .content.number, repo: .content.repository.nameWithOwner, status: ((try .fieldValueByName.name catch null) // "" | if type == "string" then . else "" end)}]' \
        <<< "$output"
}

ISSUE_COLUMN_QUERY='query($owner: String!, $name: String!, $number: Int!, $field: String!) {
  repository(owner: $owner, name: $name) {
    issue(number: $number) {
      state
      projectItems(first: 50) {
        nodes {
          project { number owner { __typename ... on Organization { login } ... on User { login } } }
          fieldValueByName(name: $field) { ... on ProjectV2ItemFieldSingleSelectValue { name } }
        }
      }
    }
  }
}'

# The column of one issue in the configured board (loaded configuration): empty
# when it is not on the board, or closed outside the done column. Fails when
# GitHub cannot be read.
issue_column() {
    local name="$1" number="$2" output
    output=$(gh api graphql -f query="$ISSUE_COLUMN_QUERY" -f owner="${name%%/*}" -f name="${name#*/}" \
        -F number="$((10#$number))" -f field="$STATUS_FIELD" 9>&-) || return 1
    jq -e '(try .data.repository.issue catch null) | type == "object" or . == null' <<< "$output" > /dev/null 2>&1 || return 1
    jq -r --arg owner "$BOARD_OWNER" --argjson board "$BOARD_NUMBER" --arg finished "$STATUS_DONE" '
        (try .data.repository.issue catch null) as $issue
        | if $issue == null then ""
          else ([$issue.projectItems.nodes[]? | select((try .project.number catch null) == $board and ((try .project.owner.login catch null) // "" | ascii_downcase) == ($owner | ascii_downcase)) | (try .fieldValueByName.name catch null) // ""] | first // "") as $column
            | if $issue.state == "OPEN" or $column == $finished then $column else "" end
          end' <<< "$output"
}
