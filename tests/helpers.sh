#!/usr/bin/env bash
# shellcheck disable=SC2034
set -uo pipefail

TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN_DIR=$(dirname "$TESTS_DIR")
BIN_DIR="$PLUGIN_DIR/bin"
ORIGINAL_PATH="${ORIGINAL_PATH:-$PATH}"
FAILURES=0

setup_repo() {
    SANDBOX=$(mktemp -d)
    git init -q --bare -b main "$SANDBOX/origin.git"
    git init -q -b main "$SANDBOX/main"
    git -C "$SANDBOX/main" config user.email test@example.test
    git -C "$SANDBOX/main" config user.name Test
    echo seed > "$SANDBOX/main/README"
    printf '/.claude/worktrees/\n/.claude/deliver.json\n' > "$SANDBOX/main/.gitignore"
    git -C "$SANDBOX/main" add README .gitignore
    git -C "$SANDBOX/main" commit -q -m seed
    git -C "$SANDBOX/main" remote add origin "$SANDBOX/origin.git"
    git -C "$SANDBOX/main" push -q origin main
    mkdir -p "$SANDBOX/stubs" "$SANDBOX/projects" "$SANDBOX/main/.claude"
    export AUTO_DELIVER_ROOT="$SANDBOX/main"
    export AUTO_DELIVER_PROJECTS_DIR="$SANDBOX/projects"
    export STUB_DIR="$SANDBOX/stubs"
    export STUB_LOG="$SANDBOX/stub.log"
    unset DELIVER_CONFIG AUTO_DELIVER_LOCK_HELD AUTO_DELIVER_MAX AUTO_DELIVER_STALL_MINUTES JIRA_API_TOKEN JIRA_EMAIL
    CONFIG="$SANDBOX/main/.claude/deliver.json"
    write_config
    : > "$STUB_LOG"
    export PATH="$TESTS_DIR/stubs:$ORIGINAL_PATH"
    cd "$SANDBOX/main" || return 1
}

teardown_repo() {
    cd / || true
    export PATH="$ORIGINAL_PATH"
    rm -rf "$SANDBOX"
}

write_config() {
    cat > "$CONFIG" <<'JSON'
{
  "board": { "owner": "acme", "number": 7 },
  "statuses": {
    "ready": "Ready",
    "inProgress": "In progress",
    "needsHuman": "Needs human",
    "inReview": "In review",
    "done": "Done"
  },
  "commands": {
    "verify": "true",
    "teardown": "echo \"teardown $1 @$PWD\" >> \"$STUB_LOG\""
  }
}
JSON
}

config_set() {
    local updated
    updated=$(jq "$1" "$CONFIG") || return 1
    printf '%s\n' "$updated" > "$CONFIG"
}

jira_config() {
    config_set '.tracker = "jira" | .board = {site: "https://acme.atlassian.net", project: "PROJ", number: 12}'
    export JIRA_API_TOKEN=secret-token JIRA_EMAIL=bot@example.test
}

# jira_issues_page KEY=Status… : one page of the agile board issue search.
jira_issues_page() {
    local issues=() entry
    for entry in "$@"; do
        issues+=("$(printf '{"key":"%s","fields":{"status":{"name":"%s"}}}' "${entry%%=*}" "${entry#*=}")")
    done
    printf '{"startAt":0,"maxResults":100,"total":%s,"issues":[%s]}' "${#issues[@]}" "$(IFS=,; echo "${issues[*]}")"
}

jira_stub_issues() {
    stub_output curl.GET.rest-agile-1.0-board-12-issue "$(jira_issues_page "$@")"
}

custom_columns() {
    config_set '.board.statusField = "Étape" | .statuses = {ready: "À faire", inProgress: "En cours", needsHuman: "Bloqué", inReview: "À relire", done: "Terminé"}'
}

add_worktree() {
    local name="$1"
    local branch="${2:-worktree-$name}"
    git -C "$SANDBOX/main" worktree add -q -b "$branch" "$SANDBOX/main/.claude/worktrees/$name" main
    echo "$SANDBOX/main/.claude/worktrees/$name"
}

stub_output() {
    printf '%s\n' "$2" > "$STUB_DIR/$1.out"
}

stub_exit() {
    printf '%s\n' "$2" > "$STUB_DIR/$1.exit"
}

stub_repo() {
    stub_output gh.repo-view acme/widgets
    stub_output gh.issue-view "https://github.com/acme/widgets/issues/68"
}

item_node() {
    printf '{"content":{"__typename":"Issue","number":%s,"repository":{"nameWithOwner":"%s"}},"fieldValueByName":{"name":"%s"}}' "$1" "${3:-acme/widgets}" "$2"
}

items_page() {
    local nodes
    nodes=$(IFS=,; echo "$*")
    printf '{"data":{"repositoryOwner":{"projectV2":{"items":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[%s]}}}}}' "$nodes"
}

stub_items() {
    local column="$1" nodes=() number
    shift
    for number in "$@"; do
        nodes+=("$(item_node "$number" "$column")")
    done
    stub_repo
    stub_output gh.api-graphql "$(items_page "${nodes[@]}")"
}

items_call() {
    echo "-f owner=${3:-acme} -F number=${4:-7} -f field=${2:-Status} -f filter=$1 @"
}

status_call() {
    echo "gh project item-edit 7 --owner acme --url https://github.com/acme/widgets/issues/68 --field ${2:-Status} --value $1"
}

stub_log() {
    cat "$STUB_LOG"
}

fail() {
    echo "    $1" >&2
    FAILURES=$((FAILURES + 1))
}

assert_eq() {
    [ "$1" = "$2" ] || fail "$3 : attendu « $1 », obtenu « $2 »"
}

assert_contains() {
    case "$1" in
        *"$2"*) ;;
        *) fail "$3 : « $2 » absent de « $1 »" ;;
    esac
}

assert_not_contains() {
    case "$1" in
        *"$2"*) fail "$3 : « $2 » présent dans « $1 »" ;;
        *) ;;
    esac
}

run_tests() {
    local test_name
    local status=0
    for test_name in $(declare -F | awk '{print $3}' | grep '^test_'); do
        FAILURES=0
        setup_repo
        "$test_name" > "$SANDBOX/test.out" 2>&1
        if [ "$FAILURES" -eq 0 ]; then
            echo "ok   $test_name"
        else
            echo "FAIL $test_name"
            sed 's/^/  /' "$SANDBOX/test.out"
            status=1
        fi
        teardown_repo
    done
    return "$status"
}
