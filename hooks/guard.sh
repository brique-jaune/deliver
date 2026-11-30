#!/usr/bin/env bash
set -uo pipefail

input=$(cat)
command=$(jq -r '.tool_input.command // ""' <<< "$input")
cwd=$(jq -r '.cwd // ""' <<< "$input")

[ -n "$command" ] && [ -d "$cwd" ] || exit 0
toplevel=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || exit 0
case "${toplevel##*/.claude/worktrees/}" in
    */*) exit 0 ;;
    deliver-*) ;;
    *) exit 0 ;;
esac

block() {
    echo "deliver : $1" >&2
    exit 2
}

matches() {
    grep -qP -- "$1" <<< "$command"
}

segment='[^;&|]*'
if matches "\bgit\b$segment\bpush\b$segment(\s(-f|--force|--force-with-lease|--force-if-includes)(\s|=|$)|\s\+\S|\s--delete\b|\s-d(\s|$)|\s:\S)"; then
    block "push forcé ou suppression de branche distante interdits (jamais de --force)."
fi
if matches "\bgit\b$segment\breset\b$segment--hard\b"; then
    block "git reset --hard interdit : commiter plutôt (chore: wip) ou demander."
fi
if matches "\bgit\b$segment\bclean\b$segment\s-[a-zA-Z]*f"; then
    block "git clean -f interdit : il effacerait les fichiers non suivis du worktree (environnement local, dépendances installées)."
fi
if matches '\bgh\s+pr\s+merge\b'; then
    block "jamais de fusion : la fusion revient à l'utilisateur."
fi

exit 0
