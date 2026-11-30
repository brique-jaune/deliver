#!/usr/bin/env bash
# shellcheck disable=SC2034

DELIVER_LIB_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
DELIVER_BIN="$(dirname "$DELIVER_LIB_DIR")/bin"
DELIVER_SETUP_HINT="Lance /deliver:setup pour configurer ce dépôt."
SCOPE_HINT="réseau, authentification ou scope project manquant : gh auth refresh -s project"

JIRA_HINT="réseau, site ou identifiants JIRA manquants : JIRA_API_TOKEN, et JIRA_EMAIL pour JIRA Cloud"

DELIVER_DEFAULTS='
.tracker //= "github"
| .board = ((.board // {}) | if type == "object" then .statusField //= "Status" else . end)
| .loop = ((.loop // {}) | if type == "object" then (.interval //= "5m" | .maxParallel //= 2 | .stallMinutes //= 45) else . end)
| .commands //= {}
| .conventions //= []
| .taskWorktreeLinks //= []
| .branchPrefixes //= ["feat", "fix", "chore", "docs", "refactor"]
| .language //= "fr"'

DELIVER_VALIDATION='
def at(f): try f catch null;
def filled: type == "string" and length > 0;
def name: filled and (contains("\"") | not);
def positive: type == "number" and . == floor and . > 0;
def texts: type == "array" and all(.[]; type == "string");
def check(f; condition; message): if (at(f) | condition) then empty else message end;
def roles: ["ready", "inProgress", "needsHuman", "inReview", "done"];
check(.tracker; . == "github" or . == "jira"; "tracker : github ou jira attendu"),
if .tracker == "jira" then
    check(.board.site; type == "string" and test("^https?://[^/\"[:space:]]+(/[^\"[:space:]]*[^/\"[:space:]])?$"); "board.site : adresse du site JIRA attendue (https://…, sans / final)"),
    check(.board.project; type == "string" and test("^[A-Z][A-Z0-9_]*$"); "board.project : clé de projet JIRA attendue (PROJ)")
else
    check(.board.owner; filled; "board.owner : chaîne non vide attendue"),
    check(.board.statusField; name; "board.statusField : chaîne non vide sans guillemet droit (\") attendue")
end,
check(.board.number; positive; "board.number : entier positif attendu"),
if .tracker == "jira" then
    check(.assignee; . == null or name; "assignee : chaîne non vide sans guillemet droit (\") attendue")
else
    check(.assignee; . == null or (type == "string" and test("^(@me|[A-Za-z0-9][A-Za-z0-9-]*)$")); "assignee : login GitHub ou @me attendu")
end,
(roles[] as $role | check(.statuses[$role]; name; "statuses.\($role) : chaîne non vide sans guillemet droit (\") attendue")),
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
    TRACKER=$(config_get .tracker)
    BOARD_OWNER=$(config_get '.board.owner // ""')
    BOARD_NUMBER=$(config_get .board.number)
    BOARD_SITE=$(config_get '.board.site // ""')
    JIRA_PROJECT=$(config_get '.board.project // ""')
    ASSIGNEE=$(config_get '.assignee // ""')
    STATUS_FIELD=$(config_get .board.statusField)
    if [ "$TRACKER" = jira ]; then
        BOARD_LABEL="board $BOARD_NUMBER du projet JIRA $JIRA_PROJECT"
        SCOPE_HINT=$JIRA_HINT
    else
        BOARD_LABEL="projet $BOARD_NUMBER de $BOARD_OWNER"
    fi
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

# A ticket id: the issue number on GitHub, the issue key of the configured project on JIRA.
issue_id_valid() {
    if [ "$TRACKER" = jira ]; then
        [[ "$1" =~ ^${JIRA_PROJECT}-[0-9]+$ ]]
    else
        [[ "$1" =~ ^[0-9]+$ ]]
    fi
}

# How a ticket is written in session names and commands: #68 on GitHub, PROJ-12 on JIRA.
issue_ref() {
    if [ "$TRACKER" = jira ]; then
        echo "$1"
    else
        echo "#$1"
    fi
}

worktree_issue() {
    local name
    name=$(basename "$1")
    name=${name#deliver-}
    if issue_id_valid "$name"; then
        echo "$name"
    fi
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

jira_credentials() {
    local token=${JIRA_API_TOKEN//\\/\\\\} email=${JIRA_EMAIL:-}
    token=${token//\"/\\\"}
    if [ -n "$email" ]; then
        email=${email//\\/\\\\}
        printf 'user = "%s:%s"\n' "${email//\"/\\\"}" "$token"
    else
        printf 'header = "Authorization: Bearer %s"\n' "$token"
    fi
}

# jira_api <method> <path> [curl options…]: one call to the JIRA REST API of the
# site in BOARD_SITE. The token goes through a curl config read from a file
# descriptor, never as a visible argument.
jira_api() {
    local method="$1" path="$2" site="$BOARD_SITE"
    shift 2
    if [ -z "${JIRA_API_TOKEN:-}" ]; then
        echo "JIRA_API_TOKEN absent de l'environnement." >&2
        return 1
    fi
    curl -sS --fail-with-body -X "$method" -K <(jira_credentials) -H "Accept: application/json" "$@" "$site$path" 9>&-
}

# jira_send <method> <path> <JSON body>
jira_send() {
    jira_api "$1" "$2" -H "Content-Type: application/json" --data-binary @- <<< "$3"
}

jira_assignee_clause() {
    [ -n "$ASSIGNEE" ] || return 0
    if [ "$ASSIGNEE" = "@me" ]; then
        printf ' AND assignee = currentUser()'
    else
        printf ' AND assignee = %s' "$(filter_text "$ASSIGNEE")"
    fi
}

# jira_items <JQL>: the board's issues of the configured project matching the JQL,
# as [{number: key, status}], every page read.
jira_items() {
    local jql="$1" start=0 all="" page count total
    while :; do
        page=$(jira_api GET "/rest/agile/1.0/board/$BOARD_NUMBER/issue" --get \
            --data-urlencode "jql=$jql" --data-urlencode "fields=status" \
            --data-urlencode "startAt=$start" --data-urlencode "maxResults=100") || return 1
        jq -e '(.issues | type) == "array"' <<< "$page" > /dev/null 2>&1 || return 1
        # One item per line, gathered through stdin: a growing list passed as an
        # argument would hit the per-argument size limit on a large project.
        all+=$(jq -c --arg project "$JIRA_PROJECT" \
            '.issues[] | select(type == "object" and (.key | type) == "string" and (.key | test("^" + $project + "-[0-9]+$"))) | {number: .key, status: ((try .fields.status.name catch null) // "" | if type == "string" then . else "" end)}' \
            <<< "$page")$'\n'
        count=$(jq '.issues | length' <<< "$page")
        total=$(jq '.total // 0 | if type == "number" then . else 0 end' <<< "$page")
        start=$((start + count))
        if [ "$count" -eq 0 ] || [ "$start" -ge "$total" ]; then
            break
        fi
    done
    jq -cs . <<< "$all"
}

jira_project_clause() {
    printf 'project = %s' "$(filter_text "$JIRA_PROJECT")"
}

# Tickets the loop sorts: open issues of the repository on GitHub, issues of the
# four watched columns on JIRA. With assignee_only, those of the configured
# assignee only.
project_issues() {
    local assignee_only="${1:-}"
    if [ "$TRACKER" = jira ]; then
        local statuses
        statuses="$(filter_text "$STATUS_READY"), $(filter_text "$STATUS_IN_PROGRESS"), $(filter_text "$STATUS_NEEDS_HUMAN"), $(filter_text "$STATUS_IN_REVIEW")"
        jira_items "$(jira_project_clause) AND status in ($statuses)${assignee_only:+$(jira_assignee_clause)}"
        return
    fi
    project_items "is:open" "${assignee_only:+${ASSIGNEE:+assignee:$ASSIGNEE}}"
}

done_issue_numbers() {
    local items
    if [ "$TRACKER" = jira ]; then
        items=$(jira_items "$(jira_project_clause) AND status = $(filter_text "$STATUS_DONE")") || return 1
    else
        items=$(project_items "" "$(filter_text "$STATUS_FIELD"):$(filter_text "$STATUS_DONE")") || return 1
    fi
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

# On JIRA a column is a status, reached by the transition that leads to it; a
# ticket already there needs none.
jira_set_status() {
    local key="$1" status="$2" transitions id current
    transitions=$(jira_api GET "/rest/api/2/issue/$key/transitions") || return 1
    jq -e '(.transitions | type) == "array"' <<< "$transitions" > /dev/null 2>&1 || return 1
    id=$(jq -r --arg status "$status" 'first(.transitions[] | select(try (.to.name == $status) catch false) | .id) // empty' <<< "$transitions")
    if [ -z "$id" ]; then
        current=$(jira_api GET "/rest/api/2/issue/$key" --get --data-urlencode "fields=status") || return 1
        [ "$(jq -r '(try .fields.status.name catch null) // ""' <<< "$current" 2>/dev/null)" = "$status" ]
        return
    fi
    jira_send POST "/rest/api/2/issue/$key/transitions" "$(jq -cn --arg id "$id" '{transition: {id: $id}}')" > /dev/null
}

set_status() {
    local number="$1"
    local status="$2"
    local url
    if [ "$TRACKER" = jira ]; then
        jira_set_status "$number" "$status"
        return
    fi
    url=$(gh issue view "$number" --json url --jq .url 9>&-) || return 1
    [ -n "$url" ] || return 1
    gh project item-add "$BOARD_NUMBER" --owner "$BOARD_OWNER" --url "$url" > /dev/null 9>&- || return 1
    gh project item-edit "$BOARD_NUMBER" --owner "$BOARD_OWNER" --url "$url" --field "$STATUS_FIELD" --value "$status" > /dev/null 9>&-
}

# JIRA renders comment bodies as wiki markup, which may alter a "<!-- deliver:… -->"
# marker. The marker therefore travels as a comment property ("deliver", value
# {marker}) and is put back at the head of the body when comments are read.

# jira_comment_payload <body>: the comment to send, a leading marker line moved
# into the "deliver" property.
jira_comment_payload() {
    jq -cn --arg body "$1" '
        ($body | split("\n")) as $lines
        | if ($lines[0] | test("^<!-- deliver:[a-z]+ -->$")) then
            {body: ($lines[1:] | join("\n")), properties: [{key: "deliver", value: {marker: ($lines[0] | ltrimstr("<!-- deliver:") | rtrimstr(" -->"))}}]}
        else
            {body: $body}
        end'
}

# jira_comments <key>: the ticket's comments, oldest first, one per line, as
# {id, author, authorId, body}, every page read and markers put back.
jira_comments() {
    local start=0 page count total
    while :; do
        page=$(jira_api GET "/rest/api/2/issue/$1/comment" --get --data-urlencode "expand=properties" \
            --data-urlencode "startAt=$start" --data-urlencode "maxResults=100") || return 1
        jq -e '(.comments | type) == "array"' <<< "$page" > /dev/null 2>&1 || return 1
        jq -c '.comments[] | select(type == "object")
            | (first(.properties[]? | select(.key == "deliver") | .value.marker | strings | select(test("^[a-z]+$"))) // null) as $marker
            | {
                id: (.id | tostring),
                author: (.author.displayName // .author.name // ""),
                authorId: (.author.accountId // .author.name // ""),
                body: ((if $marker then "<!-- deliver:\($marker) -->\n" else "" end) + (.body // "" | if type == "string" then . else "" end))
            }' <<< "$page"
        count=$(jq '.comments | length' <<< "$page")
        total=$(jq '.total // 0 | if type == "number" then . else 0 end' <<< "$page")
        start=$((start + count))
        if [ "$count" -eq 0 ] || [ "$start" -ge "$total" ]; then
            return 0
        fi
    done
}

# jira_may_transition <account>: whether the account may transition the project's
# issues, as a collaborator who could move the ticket back to ready. JIRA Cloud
# names it by accountId, Data Center by username. An error answers no.
jira_may_transition() {
    local parameter=username output
    [ -n "${JIRA_EMAIL:-}" ] && parameter=accountId
    output=$(jira_api GET "/rest/api/2/user/permission/search" --get \
        --data-urlencode "permissions=TRANSITION_ISSUES" --data-urlencode "projectKey=$JIRA_PROJECT" \
        --data-urlencode "$parameter=$1" 2>/dev/null) || return 1
    jq -e 'type == "array" and length > 0' <<< "$output" > /dev/null 2>&1
}

# issue_view <id>: the ticket as {id, ref, title, url, body, comments: [{author, trusted, body}]}.
# A comment is trusted when its author may answer for the repository: owner, member
# or collaborator on GitHub; on JIRA, an account that may transition the project's
# issues (a customer or an outsider who can only comment is not).
issue_view() {
    local output
    if [ "$TRACKER" = jira ]; then
        local comments authors trusted='[]' author
        output=$(jira_api GET "/rest/api/2/issue/$1" --get --data-urlencode "fields=summary,description") || return 1
        jq -e '(.fields | type) == "object"' <<< "$output" > /dev/null 2>&1 || return 1
        comments=$(jira_comments "$1") || return 1
        authors=$(jq -r 'select(.authorId != "") | .authorId' <<< "$comments" | sort -u)
        while read -r author; do
            [ -n "$author" ] || continue
            if jira_may_transition "$author"; then
                trusted=$(jq -c --arg author "$author" '. + [$author]' <<< "$trusted")
            fi
        done <<< "$authors"
        jq -ces --arg id "$1" --arg url "$BOARD_SITE/browse/$1" --argjson trusted "$trusted" '.[0] as $issue | {
            id: $id, ref: $id, title: ($issue.fields.summary // ""), url: $url, body: ($issue.fields.description // ""),
            comments: [.[1:][] | {author, trusted: (.authorId as $author | $trusted | index($author) != null), body}]
        }' <<< "$output"$'\n'"$comments" 2>/dev/null
        return
    fi
    output=$(gh issue view "$1" --json number,title,body,url,comments 9>&-) || return 1
    jq -ce '{
        id: (.number | tostring), ref: ("#" + (.number | tostring)), title, url, body: (.body // ""),
        comments: [(.comments // [])[] | {author: (.author.login // ""), trusted: (.authorAssociation as $role | ["OWNER", "MEMBER", "COLLABORATOR"] | index($role) != null), body: (.body // "")}]
    }' <<< "$output" 2>/dev/null
}

# issue_comment <id> <body>
issue_comment() {
    if [ "$TRACKER" = jira ]; then
        jira_send POST "/rest/api/2/issue/$1/comment" "$(jira_comment_payload "$2")" > /dev/null
        return
    fi
    gh issue comment "$1" --body "$2" > /dev/null 9>&-
}
