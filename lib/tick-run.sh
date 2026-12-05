#!/usr/bin/env bash
# Stable launcher of the machine's worker for a system timer, installed by
# deliver-timer as ~/.local/bin/deliver-tick-run, outside the plugin cache. The
# cache holds one folder per plugin version and changes at every update: at each
# call this launcher looks up, in Claude Code's plugin registry, the folder of
# the version installed for the user now, then runs its deliver-tick, which
# follows every registered repository from any directory.
#
# Environment: DELIVER_PLUGIN, the plugin's key in the registry (deliver@<marketplace>);
# CLAUDE_CONFIG_DIR, Claude Code's folder if it is not ~/.claude; DELIVER_TICK_LOG,
# a file that receives the dated reports (cron), the journal taking them otherwise.
#
# --check: checks that the plugin is found and that gh and claude are signed in,
# in the environment of the timer, without running a pass.
set -uo pipefail

fail() {
    echo "deliver-tick-run : $1" >&2
    exit 1
}

# With cron, the reports go to a file, the launcher's own errors included: they
# would otherwise leave by mail, or nowhere on a machine without one.
log=${DELIVER_TICK_LOG:-}
if [ -n "$log" ] && [ "${1:-}" != "--check" ]; then
    mkdir -p "$(dirname "$log")" || fail "dossier du fichier de comptes rendus impossible à créer : $log"
    # Past 1 MiB, only the most recent half of the reports is kept. Every
    # launcher holds a shared lock on the log while its pass writes, and the
    # trim takes it alone: two cron starts may overlap, and a line written
    # between the copy and the rewrite would be lost. A trim that waits too long
    # is left to a later start.
    exec 8> "$log.lock"
    if [ -f "$log" ] && [ "$(stat -c %s "$log")" -gt 1048576 ] && flock -x -w 30 8; then
        if [ "$(stat -c %s "$log")" -gt 1048576 ] && trimmed=$(mktemp "$log.XXXXXX"); then
            # shellcheck disable=SC2094 # the copy is read whole before the log is rewritten
            tail -c 524288 "$log" | tail -n +2 > "$trimmed" && cat "$trimmed" > "$log"
            rm -f "$trimmed"
        fi
    fi
    flock -s 8
    exec >> "$log" 2>&1
    echo "== $(date '+%Y-%m-%d %H:%M:%S')"
fi

plugin=${DELIVER_PLUGIN:-}
[ -n "$plugin" ] || fail "DELIVER_PLUGIN absent : réinstalle le timer (deliver-timer install)"
registry=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json
[ -f "$registry" ] || fail "registre des plugins introuvable : $registry"

# The machine's loop belongs to no project: only the user's install counts, never
# a project's, which may be an older version pinned by one repository.
install_path=$(jq -r --arg plugin "$plugin" '
    first((.plugins[$plugin] // [])[] | select(.scope == "user") | .installPath) // ""' "$registry" 2> /dev/null) \
    || fail "registre des plugins illisible : $registry"
[ -n "$install_path" ] || fail "plugin $plugin absent du registre $registry pour l'utilisateur : installe-le au niveau de l'utilisateur (claude plugin install $plugin --scope user)"
tick="$install_path/bin/deliver-tick"
[ -x "$tick" ] || fail "$tick introuvable : mets à jour le plugin $plugin, ou réinstalle-le"

if [ "${1:-}" = "--check" ]; then
    status=0
    if ! gh auth status > /dev/null 2>&1; then
        echo "deliver-tick-run : gh n'est pas connecté dans cet environnement (gh auth status)" >&2
        status=1
    fi
    if ! claude auth status > /dev/null 2>&1; then
        echo "deliver-tick-run : claude n'est pas connecté dans cet environnement (claude auth status)" >&2
        status=1
    fi
    [ "$status" -eq 0 ] && echo "deliver-tick-run : $plugin trouvé dans $install_path, gh et claude connectés"
    exit "$status"
fi

# With a log, the launcher stays until the end of the pass, holding its shared
# lock, which the sessions launched by the pass do not inherit.
if [ -n "$log" ]; then
    "$tick" 8>&-
    exit
fi
exec "$tick"
