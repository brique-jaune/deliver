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
end='(?=\s|=|$)'
if matches "\bgit\b$segment\bpush\b$segment\s(-[a-zA-Z0-9]*[fd][a-zA-Z0-9]*|--force[a-z-]*|--forc?|--m(i(r(r(o(r)?)?)?)?)?|--de(l(e(t(e)?)?)?)?|--pr(u(n(e)?)?)?)$end|\bgit\b$segment\bpush\b$segment\s[+:]\S"; then
    block "push forcé, miroir ou suppression de branche distante interdits (jamais de --force)."
fi
if matches "\bgit\b$segment\breset\b$segment\s--h(a(r(d)?)?)?$end"; then
    block "git reset --hard interdit : commiter plutôt (chore: wip) ou demander."
fi
if matches "\bgit\b$segment\bclean\b$segment\s(-[a-zA-Z]*f[a-zA-Z]*|--f(o(r(c(e)?)?)?)?)$end"; then
    block "git clean -f interdit : il effacerait les fichiers non suivis du worktree (environnement local, dépendances installées)."
fi
if matches '\bgh\b[^;&|]*\bpr(\s+-{1,2}[^\s=]+((=|\s+)(?!-)[^\s;&|]+)?)*\s+merge\b'; then
    block "jamais de fusion : la fusion revient à l'utilisateur."
fi

if matches "\bdeliver-stop\b$segment\s--resume$end|\brm\b$segment\bdeliver\.paused\b"; then
    block "lever la pause de l'arrêt d'urgence revient à l'humain (deliver-stop --resume)."
fi
# The pause of the whole machine: only reading it (status) is left; naming the
# file of the command (git add, shellcheck) is no use of it.
if matches "\bdeliver-pause\s+['\"]?(on|off)['\"]?(?=\s|$|[;&|)])|\brm\b$segment\bdeliver/+paused\b"; then
    block "mettre en pause ou reprendre la machine revient à l'humain (/deliver:auto pause, /deliver:auto resume)."
fi
# The stop of the whole machine, and the variable that marks the stop of a
# repository as part of it (its pause would then be removed by the next one).
if matches "\bdeliver-stop\b$segment\s['\"]?--all['\"]?(?=\s|=|$|[;&|)<>])|\bDELIVER_STOP_ALL="; then
    block "arrêter toute la machine revient à l'humain (/deliver:auto stop --all)."
fi
# The repositories the machine follows.
if matches "\bdeliver-repos\s+['\"]?remove['\"]?(?=\s|$|[;&|)])"; then
    block "désinscrire un dépôt de la machine revient à l'humain (deliver-repos remove)."
fi
# The system timer of the machine and the keepalive of the WSL instance: only
# reading them is left (deliver-timer check, status or wsl status, systemctl
# status, crontab -l, schtasks /Query), whatever the tool. Any task of the
# Windows scheduler counts: its names are the user's.
timer_files="(systemd/+user/+deliver-tick\b|\.local/+bin/+deliver-tick-run\b|\.local/+bin/+deliver-wsl-keepalive\b)"
if matches "\bdeliver-timer\s+(['\"]?wsl['\"]?\s+)?['\"]?(install|remove)['\"]?(?=\s|$|[;&|)])" \
    || matches "(?i)\bschtasks(\.exe)?\b$segment\s[/-](create|delete|change|end|run)\b" \
    || matches "(?i)\b(register|unregister|set|start|stop|disable|enable)-ScheduledTask\b" \
    || matches "\b(pkill|killall|kill)\b$segment(deliver-)?wsl-keepalive\b" \
    || matches "(?i)\btaskkill(\.exe)?\b$segment\b(wsl|conhost)" \
    || matches "\bwsl(\.exe)?\b$segment\s(--shutdown|--terminate|-t)(?=\s|$)" \
    || matches "\bloginctl\b$segment\b(disable-linger|terminate-user|kill-user)\b" \
    || matches "\bchmod\b$segment$timer_files" \
    || matches "\bsystemctl\b$segment\b(disable|stop|mask|kill|enable|reenable|start|restart|try-restart|reload|reload-or-restart|edit|revert|link|preset|set-property)\b$segment\bdeliver-tick\b" \
    || matches "\b(rm|mv|cp|ln|truncate|unlink|tee|sed)\b$segment$timer_files|>\s*['\"]?\S*$timer_files" \
    || matches "(^|[;&|(]|\\$\\()\s*(sudo\s+)?(\S*/)?crontab\b(?!\s+-l\b)"; then
    block "installer, arrêter ou retirer le timer de la machine revient à l'humain (/deliver:auto, /deliver:auto timer remove)."
fi

exit 0
