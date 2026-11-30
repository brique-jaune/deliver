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
| .branchPrefixes //= []
| .language //= "fr"'

DELIVER_VALIDATION='
def at(f): try f catch null;
def filled: type == "string" and length > 0;
def positive: type == "number" and . == floor and . > 0;
def texts: type == "array" and all(.[]; type == "string");
def check(f; condition; message): if (at(f) | condition) then empty else message end;
def roles: ["ready", "inProgress", "needsHuman", "inReview", "done"];
check(.board.owner; filled; "board.owner : chaîne non vide attendue"),
check(.board.number; positive; "board.number : entier positif attendu"),
check(.board.statusField; filled; "board.statusField : chaîne non vide attendue"),
(roles[] as $role | check(.statuses[$role]; filled; "statuses.\($role) : chaîne non vide attendue")),
((at([roles[] as $role | .statuses[$role]]) // [] | map(select(filled))) as $names
    | if ($names | unique | length) < ($names | length) then "statuses : les cinq colonnes doivent être distinctes" else empty end),
check(.loop.interval; type == "string" and test("^[0-9]+[smhd]$"); "loop.interval : durée au format de /loop attendue (5m, 1h…)"),
check(.loop.maxParallel; positive; "loop.maxParallel : entier positif attendu"),
check(.loop.stallMinutes; positive; "loop.stallMinutes : entier positif attendu"),
check(.commands; type == "object"; "commands : objet attendu"),
check(.commands.verify; filled; "commands.verify : commande obligatoire, chaîne non vide attendue"),
(.commands | objects | to_entries[] | select(.key != "verify" and (.value | type) != "string") | "commands.\(.key) : chaîne attendue"),
check(.conventions; texts; "conventions : tableau de chaînes attendu"),
check(.taskWorktreeLinks; texts; "taskWorktreeLinks : tableau de chaînes attendu"),
check(.branchPrefixes; texts; "branchPrefixes : tableau de chaînes attendu"),
check(.language; type == "string"; "language : chaîne attendue")'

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

config_errors() {
    local file="$1"
    if [ ! -f "$file" ]; then
        echo "configuration absente : $file"
        return
    fi
    if ! jq -e -s 'length == 1 and (.[0] | type) == "object"' "$file" > /dev/null 2>&1; then
        echo "configuration illisible, un objet JSON est attendu : $file"
        return
    fi
    jq -r "$DELIVER_DEFAULTS | $DELIVER_VALIDATION" "$file"
}

config_get() {
    jq -r "$1" <<< "$DELIVER_CONFIG_JSON"
}

load_config() {
    local file errors
    file=$(config_path)
    errors=$(config_errors "$file")
    if [ -n "$errors" ]; then
        printf '%s\n' "$errors" >&2
        echo "$DELIVER_SETUP_HINT" >&2
        return 1
    fi
    DELIVER_CONFIG_FILE=$file
    DELIVER_CONFIG_JSON=$(jq -c "$DELIVER_DEFAULTS" "$file")
    BOARD_OWNER=$(config_get .board.owner)
    BOARD_NUMBER=$(config_get .board.number)
    STATUS_FIELD=$(config_get .board.statusField)
    STATUS_READY=$(config_get .statuses.ready)
    STATUS_IN_PROGRESS=$(config_get .statuses.inProgress)
    STATUS_NEEDS_HUMAN=$(config_get .statuses.needsHuman)
    STATUS_IN_REVIEW=$(config_get .statuses.inReview)
    STATUS_DONE=$(config_get .statuses.done)
}

take_lock() {
    [ -n "${AUTO_DELIVER_LOCK_HELD:-}" ] && return 0
    exec 9> "$(git -C "$(main_root)" rev-parse --path-format=absolute --git-common-dir)/auto-deliver.lock"
    if ! flock -n 9; then
        echo "passage déjà en cours"
        exit 0
    fi
    export AUTO_DELIVER_LOCK_HELD=1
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

sessions_json() {
    local output
    output=$(claude agents --json 9>&-) || return 1
    [ -n "$output" ] || output='[]'
    jq -e 'type == "array"' <<< "$output" > /dev/null 2>&1 || return 1
    jq -c '[.[] | select(type == "object") | .cwd = (.cwd // "") | .name = (.name // "") | .kind = (.kind // "") | .state = (.state // "") | .status = (.status // "")]' <<< "$output"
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

project_items() {
    local format="$1" repo query output
    repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner 9>&-) || return 1
    [ -n "$repo" ] || return 1
    # shellcheck disable=SC2059
    printf -v query "$format" "repo:$repo"
    output=$(gh project item-list "$BOARD_NUMBER" --owner "$BOARD_OWNER" --format json --limit 1000 --query "$query" 9>&-) || return 1
    jq -e '.items | type == "array"' <<< "$output" > /dev/null 2>&1 || return 1
    jq -c --arg repo "$repo" \
        '[.items[] | select(type == "object" and (.content | type) == "object" and .content.type == "Issue" and .content.repository == $repo and (.content.number | type) == "number") | {number: .content.number, status: (.status // "")}]' \
        <<< "$output"
}

project_issues() {
    project_items "is:issue is:open %s"
}

done_issue_numbers() {
    local items status_query
    status_query=$STATUS_DONE
    case "$status_query" in
        *[[:space:]]*) status_query="\"$status_query\"" ;;
    esac
    items=$(project_items "is:issue %s status:$status_query") || return 1
    jq -r --arg column "$STATUS_DONE" '[.[] | select(.status == $column) | .number] | unique | .[]' <<< "$items"
}

review_url() {
    local output
    output=$(cd "$1" && "$DELIVER_BIN/deliver-run" reviewUrl "$1" 2>/dev/null 9>&-) || return 0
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
