#!/usr/bin/env bash
# shellcheck disable=SC2034

DELIVER_LIB_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
DELIVER_BIN="$(dirname "$DELIVER_LIB_DIR")/bin"
DELIVER_SETUP_HINT="Lance /deliver:setup pour configurer ce dépôt."
SCOPE_HINT="réseau, authentification ou scope project manquant : gh auth refresh -s project"

# e2e is defaulted on its absence: //= would also replace an explicit false.
DELIVER_DEFAULTS='
.board = ((.board // {}) | if type == "object" then .statusField //= "Status" else . end)
| .loop = ((.loop // {}) | if type == "object" then .stallMinutes //= 45 else . end)
| .memory = ((if .memory == null then {} else .memory end) | if type == "object" and .tidyDays == null then .tidyDays = 7 else . end)
| .commands //= {}
| .conventions //= []
| .taskWorktreeLinks //= []
| .branchPrefixes //= ["feat", "fix", "chore", "docs", "refactor"]
| .language //= "fr"
| if has("e2e") then . else .e2e = true end'

# The validation takes 7.0 or 1e1 for an integer, and jq prints a number as it
# was written: every integer setting written otherwise is read back as a plain
# integer, which the shell can compare. One written as plain digits is kept as
# written, since floor would turn a large one into 1E+16 or round it. The
# repository's own cap stays absent when it is not set.
DELIVER_INTEGERS='
def plain: if (tostring | test("^[0-9]+$")) then . else floor end;
.board.number |= plain
| (.loop | select(has("maxParallel")) | .maxParallel) |= plain
| .loop.stallMinutes |= plain
| .memory.tidyDays |= plain'

# The effective settings, from [shared file, local file]: the pace of the loop
# and the global cap belong to the machine, never to a repository, so
# loop.interval is read from neither file and loop.maxParallel only from the
# local one, as a cap of the repository's own; loop.stallMinutes from either,
# the local file first; session from the local file only.
DELIVER_MERGE='
.[0] as $shared | (.[1] // {}) as $local
| $shared
| .loop = (($shared.loop // {}) | with_entries(select(.key == "stallMinutes")))
    + (($local.loop // {}) | with_entries(select(.key == "stallMinutes" or .key == "maxParallel")))
| if $local | has("session") then .session = $local.session else . end'

DELIVER_RULES='
def at(f): try f catch null;
def filled: type == "string" and length > 0;
def name: filled and (contains("\"") | not);
def positive: type == "number" and . == floor and . >= 1;
def texts: type == "array" and all(.[]; type == "string");
def check(f; condition; message): if (at(f) | condition) then empty else message end;
def loop_error($key; $value):
    if $key == "interval" then
        if ($value | type == "string" and test("^0*[1-9][0-9]*[smhd]$")) then empty else "loop.interval : durée non nulle au format de /loop attendue (5m, 1h…)" end
    elif $key == "maxParallel" or $key == "stallMinutes" then
        if ($value | positive) then empty else "loop.\($key) : entier positif attendu" end
    else "loop.\($key) : clé inconnue" end;'

DELIVER_VALIDATION="$DELIVER_RULES"'
def roles: ["ready", "inProgress", "needsHuman", "inReview", "done"];
def optional_roles: ["toDefine", "backlog"];
def present($role): (.statuses | type) == "object" and (.statuses | has($role));
check(.board.owner; filled; "board.owner : chaîne non vide attendue"),
check(.board.number; positive; "board.number : entier positif attendu"),
check(.board.statusField; name; "board.statusField : chaîne non vide sans guillemet droit (\") attendue"),
(roles[] as $role | check(.statuses[$role]; name; "statuses.\($role) : chaîne non vide sans guillemet droit (\") attendue")),
(optional_roles[] as $role | select(present($role)) | check(.statuses[$role]; name; "statuses.\($role) : chaîne non vide sans guillemet droit (\") attendue")),
(if present("toDefine") != present("backlog") then "statuses.toDefine et statuses.backlog : les deux ou aucun" else empty end),
((at([(roles + optional_roles)[] as $role | .statuses[$role]]) // [] | map(select(filled))) as $names
    | if ($names | unique | length) < ($names | length) then "statuses : les colonnes doivent être distinctes" else empty end),
(.loop | if type == "object" then loop_error("stallMinutes"; .stallMinutes) else "loop : objet attendu" end),
check(.memory; type == "object"; "memory : objet attendu"),
check(.memory.tidyDays; positive and . <= 3650; "memory.tidyDays : entier de 1 à 3650 attendu"),
check(.commands; type == "object"; "commands : objet attendu"),
check(.commands.verify; filled; "commands.verify : commande obligatoire, chaîne non vide attendue"),
(.commands | objects | to_entries[] | select(.key != "verify" and (.value | type) != "string") | "commands.\(.key) : chaîne attendue"),
check(.conventions; texts; "conventions : tableau de chaînes attendu"),
check(.taskWorktreeLinks; texts; "taskWorktreeLinks : tableau de chaînes attendu"),
check(.branchPrefixes; texts; "branchPrefixes : tableau de chaînes attendu"),
check(.language; type == "string"; "language : chaîne attendue"),
check(.e2e; type == "boolean"; "e2e : booléen attendu (true ou false)"),
(select(has("session")) | "session : se règle dans .claude/deliver.local.json, jamais dans le fichier partagé")'

DELIVER_LOCAL_VALIDATION="$DELIVER_RULES"'
def session_error($key; $value):
    if $key == "tokenCommand" then
        if ($value | filled) then empty else "session.tokenCommand : chaîne non vide attendue" end
    elif $key == "settings" then
        if ($value | type != "object") then "session.settings : objet attendu"
        elif ($value | has("env") and (.env | type) != "object") then "session.settings.env : objet attendu"
        else empty end
    else "session.\($key) : clé inconnue" end;
(keys[] | select(. != "loop" and . != "session") | "\(.) : seules les clés loop et session se règlent localement"),
(select(has("loop")) | .loop
    | if type == "object" then to_entries[] | select(.key != "interval") | loop_error(.key; .value) else "loop : objet attendu" end),
(select(has("session")) | .session
    | if type == "object" then to_entries[] | session_error(.key; .value) else "session : objet attendu" end)'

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

# Per-user settings, never versioned: the loop, over the shared file (with the
# repository's own cap, which only this file sets), and the delivery sessions
# (token, Claude Code settings), which only this file sets too.
# Always read from the main repository, since a worktree has no copy of an
# untracked file.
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

# Prints, on stderr, one warning per loop setting that a repository file still
# holds but that belongs to the machine: ignored rather than refused, so that a
# configured repository keeps delivering. Not printed by load_config, which every
# executable runs at each pass; deliver-config check and show print them.
config_warnings() {
    local file="${1:-$(config_path)}" local_file="${2:-$(local_config_path)}" machine key
    machine=$(machine_config_path)
    if [ -f "$file" ]; then
        for key in $(jq -r '.loop | objects | keys_unsorted[] | select(. == "interval" or . == "maxParallel")' "$file" 2>/dev/null); do
            if [ "$key" = interval ]; then
                echo "avertissement : loop.interval ignoré ($file) : le rythme de la boucle est celui de la machine. Retire la clé, et règle-le dans $machine par /deliver:setup." >&2
            else
                echo "avertissement : loop.maxParallel ignoré ($file) : le plafond global est celui de la machine. Retire la clé, et règle-le dans $machine par /deliver:setup ; un plafond propre au dépôt se règle dans .claude/deliver.local.json." >&2
            fi
        done
    fi
    if [ -f "$local_file" ] && jq -e '.loop | objects | has("interval")' "$local_file" > /dev/null 2>&1; then
        echo "avertissement : loop.interval ignoré ($local_file) : le rythme de la boucle est celui de la machine. Retire la clé, et règle-le dans $machine par /deliver:setup." >&2
    fi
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
    [ ! -f "$local_file" ] || DELIVER_LOCAL_CONFIG_FILE=$local_file
    DELIVER_CONFIG_JSON=$(jq -c -s "$DELIVER_MERGE | $DELIVER_DEFAULTS | $DELIVER_INTEGERS" "$file" ${DELIVER_LOCAL_CONFIG_FILE:+"$DELIVER_LOCAL_CONFIG_FILE"})
    BOARD_OWNER=$(config_get .board.owner)
    BOARD_NUMBER=$(config_get .board.number)
    STATUS_FIELD=$(config_get .board.statusField)
    STATUS_READY=$(config_get .statuses.ready)
    STATUS_IN_PROGRESS=$(config_get .statuses.inProgress)
    STATUS_NEEDS_HUMAN=$(config_get .statuses.needsHuman)
    STATUS_IN_REVIEW=$(config_get .statuses.inReview)
    STATUS_DONE=$(config_get .statuses.done)
    STATUS_TO_DEFINE=$(config_get '.statuses.toDefine // ""')
    STATUS_BACKLOG=$(config_get '.statuses.backlog // ""')
}

lock_file() {
    echo "$(git -C "$(main_root)" rev-parse --path-format=absolute --git-common-dir)/auto-deliver.lock"
}

# Outside the repository, which the sessions may write to (the Git folder of
# the main repository holds their commits): a session must not be able to
# change the settings of its next resume. One folder per repository.
session_settings_path() {
    local root common
    root=$(main_root) || return 1
    common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir) || return 1
    echo "${XDG_STATE_HOME:-$HOME/.local/state}/deliver/$(basename "$root")-$(printf '%s' "$common" | sha256sum | cut -c1-12)/settings.json"
}

# Writes the delivery sessions' settings to a private file (folder 700, file
# 600): the Claude Code settings of session.settings, plus, with
# session.tokenCommand, the restricted token in their environment. gh then reads
# an empty configuration folder of its own instead of the human's, and git goes
# through HTTPS with gh's credential helper, never through SSH nor the human's
# SSH agent, so that both act with that token. The token goes through the
# environment, never a process's arguments. A sandbox given there, unless
# disabled, must work: by default Claude Code runs the commands without it when
# a dependency is missing, and a background session would warn no one; the
# session refuses to start instead, unless failIfUnavailable is false. Prints
# why on failure.
write_session_settings() {
    local file="$1" dir command errors token status reason temporary
    dir=$(dirname "$file")
    command=$(config_get '.session.tokenCommand // ""')
    token=""
    if [ -n "$command" ]; then
        errors=$(mktemp)
        if token=$(cd "$(main_root)" && bash -c "$command" < /dev/null 2> "$errors"); then
            status=0
        else
            status=$?
        fi
        reason=$(sed '/^[[:space:]]*$/d' "$errors" | tail -n 1)
        rm -f "$errors"
        token=$(head -n 1 <<< "$token" | tr -d '[:space:]')
        if [ "$status" -ne 0 ] || [ -z "$token" ]; then
            if [ "$status" -eq 0 ]; then
                reason="sortie vide"
            elif [ -z "$reason" ]; then
                reason="code de sortie $status"
            fi
            echo "jeton des sessions illisible (session.tokenCommand : $reason)"
            return 1
        fi
    fi
    if ! { (umask 077 && mkdir -p "$dir/gh") && chmod 700 "$dir" "$dir/gh" && temporary=$(mktemp "$dir/settings.XXXXXX"); }; then
        echo "réglages des sessions non écrits ($dir)"
        return 1
    fi
    if ! DELIVER_SESSION_TOKEN="$token" DELIVER_SESSION_GH="$dir/gh" jq '.session.settings // {}
        | if (.sandbox | type) == "object" and .sandbox.enabled != false and .sandbox.failIfUnavailable != false then
            .sandbox.failIfUnavailable = true
          else . end
        | if env.DELIVER_SESSION_TOKEN != "" then
            .env = ((.env // {}) + {
                GH_TOKEN: env.DELIVER_SESSION_TOKEN,
                GITHUB_TOKEN: env.DELIVER_SESSION_TOKEN,
                GH_CONFIG_DIR: env.DELIVER_SESSION_GH,
                GIT_SSH_COMMAND: "false",
                SSH_AUTH_SOCK: "",
                GIT_CONFIG_COUNT: "4",
                GIT_CONFIG_KEY_0: "credential.helper", GIT_CONFIG_VALUE_0: "",
                GIT_CONFIG_KEY_1: "credential.helper", GIT_CONFIG_VALUE_1: "!gh auth git-credential",
                GIT_CONFIG_KEY_2: "url.https://github.com/.insteadOf", GIT_CONFIG_VALUE_2: "git@github.com:",
                GIT_CONFIG_KEY_3: "url.https://github.com/.insteadOf", GIT_CONFIG_VALUE_3: "ssh://git@github.com/"
            })
          else . end' <<< "$DELIVER_CONFIG_JSON" > "$temporary" || ! mv -f "$temporary" "$file"; then
        rm -f "$temporary"
        echo "réglages des sessions non écrits ($file)"
        return 1
    fi
}

# Whether the delivery sessions require a working sandbox (see
# write_session_settings), and, on Linux, which of its tools is missing: a
# session would refuse to start, so nothing is launched. Prints the first
# missing tool and fails, or prints nothing.
missing_sandbox_tool() {
    local tool
    [ "$(config_get '(.session.settings.sandbox | type) == "object" and .session.settings.sandbox.enabled != false and .session.settings.sandbox.failIfUnavailable != false')" = "true" ] || return 0
    [ "$(uname -s)" = "Linux" ] || return 0
    for tool in ${DELIVER_SANDBOX_TOOLS:-bwrap socat}; do
        if ! command -v "$tool" > /dev/null; then
            echo "$tool"
            return 1
        fi
    done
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
        echo "boucle en pause${since:+ depuis $since} ($file) : rien n'est lancé, repris ni arrêté. Des issues coupées par l'arrêt d'urgence attendent d'être rendues à l'humain (${pending% }) : relance deliver-stop, qui les rend, avant de reprendre par deliver-stop --resume."
    else
        echo "boucle en pause${since:+ depuis $since} ($file) : rien n'est lancé, repris ni arrêté. Pour reprendre : deliver-stop --resume dans $(dirname "$(dirname "$file")"), ou rm $file."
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

# The name of a new delivery session: `deliver <repo>#N`, the repository
# without its owner ($1), so that the sessions of several repositories on one
# machine tell apart in `claude agents` and Remote Control.
session_name() {
    echo "deliver ${1#*/}#$2"
}

# The session that prepares an issue ($2) of a repository ($1, with or without
# owner): /deliver:prepare --auto, launched by the loop.
prepare_session_name() {
    echo "deliver-prepare ${1#*/}#$2"
}

# The issue a preparation works on, from what issue_of_session gives
# ($1, `prepare-<N>`); fails for anything else, such as the topic worktree
# `deliver-prepare-release` of a delivery without issue.
prepared_issue() {
    case "$1" in
        prepare-*[!0-9]* | prepare-) return 1 ;;
        prepare-*) echo "${1#prepare-}" ;;
        *) return 1 ;;
    esac
}

# The throwaway worktree, detached, where an issue ($2) of a main repository
# ($1) is prepared: under hooks/guard.sh like the deliveries, away from the
# human's working tree.
prepare_worktree() {
    echo "$1/.claude/worktrees/deliver-prepare-$2"
}

# The launch mark of the preparation of an issue ($2) of a repository ($1): the
# UTC time of the last launch, or "due" when a preparation is owed (stopped by
# an emergency stop).
prepare_mark() {
    echo "$(deliver_state_dir)/prepare/$(inbox_key "$1" "$2")"
}

# The number in a session name, `deliver <repo>#N` for this repository ($2,
# with or without owner) or the former `deliver #N`; nothing otherwise.
issue_of_name() {
    local name="$1" repo="${2#*/}" number=""
    case "$name" in
        "deliver #"*) number=${name#deliver #} ;;
        "deliver-prepare $repo#"*)
            [ -z "$repo" ] || number="prepare-${name#"deliver-prepare $repo#"}"
            ;;
        *)
            if [ -n "$repo" ]; then
                case "$name" in
                    "deliver $repo#"*) number=${name#"deliver $repo#"} ;;
                esac
            fi
            ;;
    esac
    echo "$number"
}

# The issue a session delivers: the number of the worktree `deliver-<N>` its
# directory is in ($2 is the path of these worktrees up to `deliver-`), else the
# one of its name (see issue_of_name, $3 the repository); nothing for a session
# that delivers nothing.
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
    [ -n "$number" ] || number=$(issue_of_name "$name" "${3:-}")
    echo "$number"
}

# The session of a delivery: in its worktree, or named after its issue ($3,
# with the repository in $4: either name, see issue_of_name).
session_for() {
    local sessions="$1"
    local worktree="$2"
    local number="${3:-}"
    local repo="${4:-}"
    local new=""
    [ -n "$number" ] && [ -n "$repo" ] && new=$(session_name "$repo" "$number")
    jq -c --arg worktree "$worktree" --arg old "${number:+deliver #$number}" --arg new "$new" \
        '[.[] | select(.cwd == $worktree or (.cwd | startswith($worktree + "/")) or ($old != "" and .name == $old) or ($new != "" and .name == $new))] | first // empty' \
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

# The fingerprint of a prepared issue body (the file $1), first line (the
# marker) left out, as /deliver:prepare writes it in its marker: carriage
# returns, trailing spaces and blank lines do not count, so that GitHub's
# normalisations do not change it.
prepared_sha() {
    [ -f "$1" ] || return 1
    tail -n +2 "$1" | tr -d '\r' | sed 's/[[:space:]]*$//' | { grep -v '^$' || true; } | sha256sum | cut -c1-12
}

# Writes the marker of a prepared body (the file $1) on its first line, with
# its fingerprint and the time of the preparation ($2, UTC, as date -u
# +%Y-%m-%dT%H:%M:%SZ gives it), replacing a marker already there: the model
# never assembles it, so that the loop's fingerprint always matches.
stamp_prepared() {
    local file="$1" at="$2" body sha
    [ -f "$file" ] || return 1
    [[ "$at" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || return 1
    body=$(mktemp) || return 1
    if head -n 1 "$file" | grep -q '^<!-- deliver:prepared'; then
        tail -n +2 "$file" > "$body"
    else
        cat "$file" > "$body"
    fi
    { echo "<!-- deliver:prepared -->"; cat "$body"; } > "$file"
    rm -f "$body"
    sha=$(prepared_sha "$file") || return 1
    sed -i "1s/.*/<!-- deliver:prepared sha=$sha at=$at -->/" "$file"
}

# What the loop does with an issue of the toDefine column (see "Tri d'une
# issue en toDefine" in docs/design.md). $2 is the launch mark: empty, the UTC
# time of the last launch, or "due". Reads the issue once and prints failed (a
# launch left no newer marker), new (to prepare), "waiting <n>" (questions
# pending) or idle; fails when GitHub cannot be read.
PREPARE_STATE_FILTER='
def human: (.authorAssociation as $a | ["OWNER", "MEMBER", "COLLABORATOR"] | index($a) != null)
    and ((.body // "") | test("^\\s*<!-- deliver:") | not);
def failure: (.body // "") | test("^\\s*<!-- deliver:prepare-(stalled|failed) -->");
((.body // "") | gsub("\r"; "") | split("\n")) as $lines
| ($lines[0] // "") as $first
| (if ($first | startswith("<!-- deliver:prepared")) then
        {sha: ($first | capture("sha=(?<v>[0-9a-f]+)").v // null), at: ($first | capture("at=(?<v>[^ ]+)").v // null)}
    else null end) as $marker
| if $mark == "due" then "new"
  elif $mark != "" and ($marker == null or ($marker.at // "") < $mark) then "failed"
  elif $marker == null or $marker.sha == null or $marker.sha != $sha then "new"
  elif [.comments[]? | select(.createdAt > ($marker.at // "") and (human or failure))] | length > 0 then "new"
  else (($lines[1] // "") | capture("(?<n>[0-9]+) question").n // null) as $n
    | if $n != null and ($n | tonumber) > 0 then "waiting \($n | tonumber)" else "idle" end
  end'

prepare_state() {
    local number="$1" mark="${2:-}" issue file sha
    issue=$(gh issue view "$number" --json body,comments 9>&-) || return 1
    jq -e 'type == "object"' <<< "$issue" > /dev/null 2>&1 || return 1
    file=$(mktemp) || return 1
    jq -r '.body // ""' <<< "$issue" > "$file"
    sha=$(prepared_sha "$file")
    rm -f "$file"
    jq -r --arg mark "$mark" --arg sha "$sha" "$PREPARE_STATE_FILTER" <<< "$issue"
}

# shellcheck source=lib/machine.sh
source "$DELIVER_LIB_DIR/machine.sh"
