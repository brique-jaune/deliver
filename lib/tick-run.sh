#!/usr/bin/env bash
# Stable launcher of deliver-tick for a system timer, installed by deliver-timer
# as ~/.local/bin/deliver-tick-run, outside the plugin cache. The cache holds one
# folder per plugin version and changes at every update: at each call this
# launcher looks up, in Claude Code's plugin registry, the folder of the version
# installed now, then runs its deliver-tick in the current directory, the main
# repository (WorkingDirectory of the unit, or `cd` of the cron line).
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

plugin=${DELIVER_PLUGIN:-}
[ -n "$plugin" ] || fail "DELIVER_PLUGIN absent : réinstalle le timer (deliver-timer install)"
registry=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json
[ -f "$registry" ] || fail "registre des plugins introuvable : $registry"
dir=$(pwd -P)

# A project or local install for this repository wins over the user's install,
# as in a Claude Code session opened here.
install_path=$(jq -r --arg plugin "$plugin" --arg dir "$dir" '
    (.plugins[$plugin] // []) as $entries
    | first(
        ($entries[] | select((.scope == "project" or .scope == "local") and .projectPath == $dir) | .installPath),
        ($entries[] | select(.scope == "user") | .installPath)
    ) // ""' "$registry" 2> /dev/null) || fail "registre des plugins illisible : $registry"
[ -n "$install_path" ] || fail "plugin $plugin absent du registre $registry : installe-le au niveau de l'utilisateur (claude plugin install $plugin --scope user)"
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

log=${DELIVER_TICK_LOG:-}
if [ -z "$log" ]; then
    exec "$tick"
fi

mkdir -p "$(dirname "$log")" || fail "dossier du fichier de comptes rendus impossible à créer : $log"
# Past 1 MiB, only the most recent half of the reports is kept.
if [ -f "$log" ] && [ "$(stat -c %s "$log")" -gt 1048576 ]; then
    tail -c 524288 "$log" | tail -n +2 > "$log.tmp" && mv "$log.tmp" "$log"
fi
{
    echo "== $(date '+%Y-%m-%d %H:%M:%S')"
    "$tick"
} >> "$log" 2>&1
