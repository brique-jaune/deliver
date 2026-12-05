#!/usr/bin/env bash
# shellcheck disable=SC2034

DELIVER_LIB_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
DELIVER_BIN="$(dirname "$DELIVER_LIB_DIR")/bin"
DELIVER_SETUP_HINT="Lance /deliver:setup pour configurer ce dépôt."
SCOPE_HINT="réseau, authentification ou scope project manquant : gh auth refresh -s project"

DELIVER_DEFAULTS='
.board = ((.board // {}) | if type == "object" then .statusField //= "Status" else . end)
| .loop = ((.loop // {}) | if type == "object" then (.interval //= "5m" | .maxParallel //= 2 | .stallMinutes //= 45) else . end)
| .commands //= {}
| .conventions //= []
| .taskWorktreeLinks //= []
| .branchPrefixes //= ["feat", "fix", "chore", "docs", "refactor"]
| .language //= "fr"'

DELIVER_RULES='
def at(f): try f catch null;
def filled: type == "string" and length > 0;
def name: filled and (contains("\"") | not);
def positive: type == "number" and . == floor and . > 0;
def texts: type == "array" and all(.[]; type == "string");
def check(f; condition; message): if (at(f) | condition) then empty else message end;
def loop_keys: ["interval", "maxParallel", "stallMinutes"];
def loop_error($key; $value):
    if $key == "interval" then
        if ($value | type == "string" and test("^[0-9]+[smhd]$")) then empty else "loop.interval : durée au format de /loop attendue (5m, 1h…)" end
    elif $key == "maxParallel" or $key == "stallMinutes" then
        if ($value | positive) then empty else "loop.\($key) : entier positif attendu" end
    else "loop.\($key) : clé inconnue" end;'

DELIVER_VALIDATION="$DELIVER_RULES"'
def roles: ["ready", "inProgress", "needsHuman", "inReview", "done"];
check(.board.owner; filled; "board.owner : chaîne non vide attendue"),
check(.board.number; positive; "board.number : entier positif attendu"),
check(.board.statusField; name; "board.statusField : chaîne non vide sans guillemet droit (\") attendue"),
(roles[] as $role | check(.statuses[$role]; name; "statuses.\($role) : chaîne non vide sans guillemet droit (\") attendue")),
((at([roles[] as $role | .statuses[$role]]) // [] | map(select(filled))) as $names
    | if ($names | unique | length) < ($names | length) then "statuses : les cinq colonnes doivent être distinctes" else empty end),
(loop_keys[] as $key | loop_error($key; at(.loop[$key]))),
check(.commands; type == "object"; "commands : objet attendu"),
check(.commands.verify; filled; "commands.verify : commande obligatoire, chaîne non vide attendue"),
(.commands | objects | to_entries[] | select(.key != "verify" and (.value | type) != "string") | "commands.\(.key) : chaîne attendue"),
check(.conventions; texts; "conventions : tableau de chaînes attendu"),
check(.taskWorktreeLinks; texts; "taskWorktreeLinks : tableau de chaînes attendu"),
check(.branchPrefixes; texts; "branchPrefixes : tableau de chaînes attendu"),
check(.language; type == "string"; "language : chaîne attendue")'

DELIVER_LOCAL_VALIDATION="$DELIVER_RULES"'
(keys[] | select(. != "loop") | "\(.) : seule la clé loop se règle localement"),
(select(has("loop")) | .loop
    | if type == "object" then to_entries[] | loop_error(.key; .value) else "loop : objet attendu" end)'

main_root() {
    if [ -n "${AUTO_DELIVER_ROOT:-}" ]; then
        (cd "$AUTO_DELIVER_ROOT" && pwd -P)
        return
    fi
    local common
    common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
    dirname "$common"
}

config_path() {
    if [ -n "${DELIVER_CONFIG:-}" ]; then
        echo "$DELIVER_CONFIG"
        return
    fi
    local top="" root
    if top=$(git rev-parse --show-toplevel 2>/dev/null) && [ -f "$top/.claude/deliver.json" ]; then
        echo "$top/.claude/deliver.json"
        return
    fi
    root=$(main_root) || root=${top:-$PWD}
    echo "$root/.claude/deliver.json"
}

# Per-user settings, never versioned: only the loop is set there, over the
# shared file. Always read from the main repository, since a worktree has no
# copy of an untracked file.
local_config_path() {
    if [ -n "${DELIVER_LOCAL_CONFIG:-}" ]; then
        echo "$DELIVER_LOCAL_CONFIG"
        return
    fi
    local root
    root=$(main_root) || root=$(git rev-parse --show-toplevel 2>/dev/null) || root=$PWD
    echo "$root/.claude/deliver.local.json"
}

json_object() {
    jq -e -s 'length == 1 and (.[0] | type) == "object"' "$1" > /dev/null 2>&1
}

config_errors() {
    local file="$1"
    if [ ! -f "$file" ]; then
        echo "configuration absente : $file"
        return
    fi
    if ! json_object "$file"; then
        echo "configuration illisible, un objet JSON est attendu : $file"
        return
    fi
    jq -r "$DELIVER_DEFAULTS | $DELIVER_VALIDATION" "$file"
}

local_config_errors() {
    local file="$1"
    [ -f "$file" ] || return 0
    if ! json_object "$file"; then
        echo "réglages locaux illisibles, un objet JSON est attendu : $file"
        return
    fi
    jq -r --arg file "$file" "$DELIVER_LOCAL_VALIDATION | \"\\(.) (\\(\$file))\"" "$file"
}

config_get() {
    jq -r "$1" <<< "$DELIVER_CONFIG_JSON"
}

load_config() {
    local file local_file errors
    file=$(config_path)
    local_file=$(local_config_path)
    errors=$(config_errors "$file"; local_config_errors "$local_file")
    if [ -n "$errors" ]; then
        printf '%s\n' "$errors" >&2
        echo "$DELIVER_SETUP_HINT" >&2
        return 1
    fi
    DELIVER_CONFIG_FILE=$file
    DELIVER_LOCAL_CONFIG_FILE=""
    if [ -f "$local_file" ]; then
        DELIVER_LOCAL_CONFIG_FILE=$local_file
        DELIVER_CONFIG_JSON=$(jq -c -s ".[0] * {loop: (.[1].loop // {})} | $DELIVER_DEFAULTS" "$file" "$local_file")
    else
        DELIVER_CONFIG_JSON=$(jq -c "$DELIVER_DEFAULTS" "$file")
    fi
    BOARD_OWNER=$(config_get .board.owner)
    BOARD_NUMBER=$(config_get .board.number)
    STATUS_FIELD=$(config_get .board.statusField)
    STATUS_READY=$(config_get .statuses.ready)
    STATUS_IN_PROGRESS=$(config_get .statuses.inProgress)
    STATUS_NEEDS_HUMAN=$(config_get .statuses.needsHuman)
    STATUS_IN_REVIEW=$(config_get .statuses.inReview)
    STATUS_DONE=$(config_get .statuses.done)
}

lock_file() {
    echo "$(git -C "$(main_root)" rev-parse --path-format=absolute --git-common-dir)/auto-deliver.lock"
}

take_lock() {
    [ -n "${AUTO_DELIVER_LOCK_HELD:-}" ] && return 0
    exec 9> "$(lock_file)"
    if ! flock -n 9; then
        echo "passage déjà en cours"
        exit 0
    fi
    export AUTO_DELIVER_LOCK_HELD=1
}

# Waits at most $1 seconds for the lock, so that a pass already running ends
# before going on; fails when it is still held.
wait_lock() {
    [ -n "${AUTO_DELIVER_LOCK_HELD:-}" ] && return 0
    exec 9> "$(lock_file)"
    flock -w "$1" 9 || return 1
    export AUTO_DELIVER_LOCK_HELD=1
}

# The emergency-stop switch of the loop: while this file exists, no pass
# launches, resumes or stops anything. Next to the lock, in the common git
# directory, so every worktree of the repository sees the same switch.
pause_file() {
    local common
    common=$(git -C "$(main_root)" rev-parse --path-format=absolute --git-common-dir 9>&-) || return 1
    echo "$common/deliver.paused"
}

# The time the pause was put, from the first line of the pause file; empty when
# that line is no time (a pause put by hand with touch).
pause_since() {
    local file="$1" first
    first=$(head -n 1 "$file" 2> /dev/null || true)
    [[ "$first" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T ]] && echo "$first"
    return 0
}

# The issues an emergency stop could not hand back to a human yet, kept in the
# pause file after its time line: "cut <N> <due>" (its session was stopped)
# or "lone <N> <due>" (a delivery seen without session); due: 1 when the
# comment is owed whatever the column (its session was working, or the column
# was changed but the comment refused). Prints one line per issue,
# "<N> <cut|lone> <due>", nothing without a file.
pause_pending() {
    local file="$1"
    [ -e "$file" ] || return 0
    awk '($1 == "cut" || $1 == "lone") && $2 ~ /^[0-9]+$/ {
        n = $2 + 0
        if (!(n in kind) || $1 == "cut") kind[n] = $1
        if ($3 == 1) busy[n] = 1
    }
    END { for (n in kind) print n, kind[n], (n in busy) ? 1 : 0 }' "$file" 2> /dev/null | sort -n || true
}

# Prints one line saying the loop is paused, and since when, or fails when it
# is not.
pause_notice() {
    local file since pending
    file=$(pause_file) || return 1
    [ -e "$file" ] || return 1
    since=$(pause_since "$file")
    pending=$(pause_pending "$file" | awk '{ print "#" $1 }' | tr '\n' ' ')
    if [ -n "$pending" ]; then
        echo "boucle en pause${since:+ depuis $since} ($file) : rien n'est lancé, repris ni arrêté. Des issues coupées par l'arrêt d'urgence attendent d'être rendues à l'humain (${pending% }) : relance deliver-stop, qui les rend, avant de reprendre par /deliver:auto resume."
    else
        echo "boucle en pause${since:+ depuis $since} ($file) : rien n'est lancé, repris ni arrêté. Pour reprendre : /deliver:auto resume, ou rm $file."
    fi
}

delivery_worktrees() {
    local root
    root=$(main_root)
    git -C "$root" worktree list --porcelain | sed -n 's/^worktree //p' | while read -r worktree; do
        case "$worktree" in
            "$root/.claude/worktrees/deliver-"*) echo "$worktree" ;;
        esac
    done
}

# Whether a session's directory belongs to this repository: inside the main
# repository or any of its worktrees, wherever they are and through any symbolic
# link, but not inside another repository nested under it. A directory that no
# longer exists (removed worktree) belongs to it when it lies under the main
# repository. A session without a directory belongs to none.
session_in_repository() {
    local cwd="$1" root="$2" common="$3" own
    [ -n "$cwd" ] || return 1
    if [ -d "$cwd" ]; then
        own=$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2> /dev/null 9>&-) || return 1
        [ "$own" = "$common" ]
        return
    fi
    case "$(realpath -m "$cwd")/" in
        "$root"/*) return 0 ;;
    esac
    return 1
}

# The sessions of this repository only, with their directory resolved:
# `claude agents` lists every session of the machine, and another repository's
# `deliver #N` sessions must never be matched, counted or stopped here.
sessions_json() {
    local output root common session cwd matched=()
    output=$(claude agents --json 9>&-) || return 1
    [ -n "$output" ] || output='[]'
    jq -e 'type == "array"' <<< "$output" > /dev/null 2>&1 || return 1
    output=$(jq -c '.[] | select(type == "object") | .cwd = (.cwd // "" | if type == "string" then . else "" end) | .name = (.name // "") | .kind = (.kind // "") | .state = (.state // "") | .status = (.status // "")' <<< "$output")
    root=$(main_root) || return 1
    common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 9>&-) || return 1
    while IFS= read -r session; do
        [ -n "$session" ] || continue
        cwd=$(jq -r .cwd <<< "$session")
        session_in_repository "$cwd" "$root" "$common" || continue
        matched+=("$(jq -c --arg cwd "$(realpath -m "$cwd")" '.cwd = $cwd' <<< "$session")")
    done <<< "$output"
    printf '%s\n' ${matched[@]+"${matched[@]}"} | jq -c -s .
}

# The issue a session delivers: the number of the worktree `deliver-<N>` its
# directory is in ($2 is the path of these worktrees up to `deliver-`), else the
# one of its name `deliver #N`; nothing for a session that delivers nothing.
issue_of_session() {
    local cwd name number="" prefix="$2"
    cwd=$(jq -r .cwd <<< "$1")
    name=$(jq -r .name <<< "$1")
    case "$cwd" in
        "$prefix"*)
            number=${cwd#"$prefix"}
            number=${number%%/*}
            ;;
    esac
    if [ -z "$number" ]; then
        case "$name" in
            "deliver #"*) number=${name#deliver #} ;;
        esac
    fi
    echo "$number"
}

session_for() {
    local sessions="$1"
    local worktree="$2"
    local name="${3:-}"
    jq -c --arg worktree "$worktree" --arg name "$name" \
        '[.[] | select(.cwd == $worktree or (.cwd | startswith($worktree + "/")) or ($name != "" and .name == $name))] | first // empty' \
        <<< "$sessions"
}

worktree_issue() {
    local name
    name=$(basename "$1")
    name=${name#deliver-}
    case "$name" in
        '' | *[!0-9]*) ;;
        *) echo "$name" ;;
    esac
}

worktree_branch() {
    git -C "$1" rev-parse --abbrev-ref HEAD
}

PROJECT_ITEMS_QUERY='query($owner: String!, $number: Int!, $field: String!, $filter: String!, $endCursor: String) {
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

filter_text() {
    printf '"%s"' "${1//\"/}"
}

project_items() {
    local filter="$1" repo output
    repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner 9>&-) || return 1
    [ -n "$repo" ] || return 1
    output=$(gh api graphql --paginate -f query="$PROJECT_ITEMS_QUERY" \
        -f owner="$BOARD_OWNER" -F number="$BOARD_NUMBER" -f field="$STATUS_FIELD" \
        -f filter="is:issue${filter:+ $filter} repo:$repo${2:+ $2}" 9>&-) || return 1
    jq -e -s 'length > 0 and all(.[]; (try .data.repositoryOwner.projectV2.items.nodes catch null | type) == "array")' \
        <<< "$output" > /dev/null 2>&1 || return 1
    jq -c -s --arg repo "$repo" \
        '[.[].data.repositoryOwner.projectV2.items.nodes[] | select(type == "object" and (.content | type) == "object" and .content.__typename == "Issue" and (try .content.repository.nameWithOwner catch null) == $repo and (.content.number | type) == "number") | {number: .content.number, status: ((try .fieldValueByName.name catch null) // "" | if type == "string" then . else "" end)}]' \
        <<< "$output"
}

project_issues() {
    project_items "is:open"
}

done_issue_numbers() {
    local items
    items=$(project_items "" "$(filter_text "$STATUS_FIELD"):$(filter_text "$STATUS_DONE")") || return 1
    jq -r --arg column "$STATUS_DONE" '[.[] | select(.status == $column) | .number] | unique | .[]' <<< "$items"
}

loop_run() {
    local worktree="$1" config
    shift
    config=${DELIVER_CONFIG:-}
    if [ -z "$config" ] && [ -f "$(main_root)/.claude/deliver.json" ]; then
        config="$(main_root)/.claude/deliver.json"
    fi
    (
        cd "$worktree" || exit 1
        [ -z "$config" ] || export DELIVER_CONFIG="$config"
        exec "$DELIVER_BIN/deliver-run" "$@"
    ) 9>&-
}

review_url() {
    local output
    output=$(loop_run "$1" reviewUrl "$1" 2>/dev/null) || return 0
    head -n 1 <<< "$output"
}

set_status() {
    local number="$1"
    local status="$2"
    local url
    url=$(gh issue view "$number" --json url --jq .url 9>&-) || return 1
    [ -n "$url" ] || return 1
    gh project item-add "$BOARD_NUMBER" --owner "$BOARD_OWNER" --url "$url" > /dev/null 9>&- || return 1
    gh project item-edit "$BOARD_NUMBER" --owner "$BOARD_OWNER" --url "$url" --field "$STATUS_FIELD" --value "$status" > /dev/null 9>&-
}

# Reads what asks for a touch-up on the open PR of a worktree in review: a
# conflict with main, and the comments a human posted on the issue or the PR
# since the last delivery report. Prints "<conflict> <comments>" (conflict: 1 or
# 0), nothing when the branch has no open PR, and fails when GitHub cannot be read.
REVIEW_ACTIVITY_FILTER='
def human: (.authorAssociation as $a | ["OWNER", "MEMBER", "COLLABORATOR"] | index($a) != null)
    and ((.body // "") | test("^\\s*<!-- deliver:") | not);
.pr as $pr | .issue as $issue
| (([$issue.comments[]? | select((.body // "") | test("^\\s*<!-- deliver:done -->")) | .createdAt] | max) // $pr.createdAt) as $since
| ([$issue.comments[]?, $pr.comments[]? | select(human and .createdAt > $since)] | length) as $comments
| ([$pr.reviews[]? | select(human and (.submittedAt // "") > $since and .state != "PENDING" and .state != "DISMISSED" and (.state != "APPROVED" or (.body // "") != ""))] | length) as $reviews
| "\(if $pr.mergeable == "CONFLICTING" then 1 else 0 end) \($comments + $reviews)"'

review_activity() {
    local worktree="$1" number="$2" branch prs issue
    branch=$(worktree_branch "$worktree") || return 1
    prs=$(gh pr list --head "$branch" --state open --limit 1 --json number,mergeable,createdAt,comments,reviews 9>&-) || return 1
    jq -e 'type == "array"' <<< "$prs" > /dev/null 2>&1 || return 1
    [ "$(jq 'length' <<< "$prs")" -gt 0 ] || return 0
    issue=$(gh issue view "$number" --json comments 9>&-) || return 1
    jq -e 'type == "object"' <<< "$issue" > /dev/null 2>&1 || return 1
    jq -n -r --argjson pr "$(jq -c '.[0]' <<< "$prs")" --argjson issue "$issue" \
        "{pr: \$pr, issue: \$issue} | $REVIEW_ACTIVITY_FILTER"
}
