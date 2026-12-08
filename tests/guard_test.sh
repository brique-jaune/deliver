#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

GUARD="$PLUGIN_DIR/hooks/guard.sh"

guard() {
    jq -n --arg command "$2" --arg cwd "$1" '{tool_name: "Bash", tool_input: {command: $command}, cwd: $cwd}' | "$GUARD"
}

delivery_worktree() {
    local worktree
    worktree=$(add_worktree deliver-68)
    mkdir -p "$worktree/sub"
    echo "$worktree"
}

assert_blocked() {
    local output
    output=$(guard "$1" "$2" 2>&1)
    assert_eq "2" "$?" "« $2 » bloqué"
    [ -z "${3:-}" ] || assert_contains "$output" "$3" "message de « $2 »"
}

assert_allowed() {
    guard "$1" "$2" > /dev/null 2>&1
    assert_eq "0" "$?" "« $2 » permis"
}

destructive=("git push --force" "git push origin -f" "git push origin +feat/x" "git push --force-with-lease"
    "git reset --hard" "git -C . reset --hard origin/main" "git clean -fdx" "gh pr merge 12" "git push origin --delete main"
    "git push -fu origin x" "git push -uf origin x" "git push --force-with-lease=main origin x" "git push --force-if-includes"
    "git push --mirror" "git push --mirror=origin" "git push origin :feat/x" "git push -d origin x" "git push -ud origin x"
    "git push --del origin x" "git push --prune origin" "git push --mir origin"
    "git clean --force -d" "git clean -d --force" "git clean -xf" "git clean --forc"
    "git reset --har HEAD~1" "git reset --ha" "git reset --h" "git reset --hard=HEAD"
    "gh pr --repo a/b merge 5" "gh -R a/b pr merge 5" "gh pr merge --squash 5" "git status && gh pr merge 3"
    "deliver-stop --resume" "cd . && deliver-stop --resume" "rm -f ../../../.git/deliver.paused"
    "deliver-pause on" "deliver-pause off" "rm ~/.local/state/deliver/paused")

test_main_repository_is_not_guarded() {
    local command
    for command in "${destructive[@]}"; do
        assert_allowed "$SANDBOX/main" "$command"
    done
}

test_other_worktrees_are_not_guarded() {
    local worktree command
    worktree=$(add_worktree feat-something)
    for command in "${destructive[@]}"; do
        assert_allowed "$worktree" "$command"
    done
}

test_repository_nested_in_a_delivery_worktree_is_not_guarded() {
    local worktree nested
    worktree=$(delivery_worktree)
    nested="$worktree/.claude/worktrees/plugin"
    mkdir -p "$nested"
    git init -q "$nested"
    assert_allowed "$nested" "git push --force"
}

test_outside_any_repository_nothing_is_blocked() {
    mkdir -p "$SANDBOX/plain"
    assert_allowed "$SANDBOX/plain" "git push --force"
    assert_allowed "$SANDBOX/absent" "gh pr merge 12"
}

test_destructive_git_and_merge_are_blocked() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "${destructive[@]}"; do
        assert_blocked "$worktree" "$command"
    done
    assert_blocked "$worktree/sub" "cd .. && git push --force" "--force"
    assert_blocked "$worktree" "gh pr merge 12" "fusion"
}

test_emergency_stop_is_allowed() {
    local worktree
    worktree=$(delivery_worktree)
    assert_allowed "$worktree" "deliver-stop"
    assert_allowed "$worktree" "deliver-stop --check"
    assert_blocked "$worktree" "deliver-stop --resume" "pause"
}

test_machine_pause_is_left_to_the_human() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "deliver-pause on" "deliver-pause off" "/opt/deliver/bin/deliver-pause off" \
        "cd . && deliver-pause on" "deliver-pause status && deliver-pause off" "bash bin/deliver-pause 'on'" \
        "rm ~/.local/state/deliver/paused" "rm -f \"\$XDG_STATE_HOME/deliver/paused\"" "cd /tmp && rm -f /home/me/.local/state/deliver//paused"; do
        assert_blocked "$worktree" "$command" "mettre en pause ou reprendre la machine revient à l'humain (/deliver:auto pause, /deliver:auto resume)."
    done
    for command in "deliver-pause status" "deliver-pause status; echo fini" "deliver-pause status && git status" \
        "cat ~/.local/state/deliver/paused" "rm -f build/deliver-paused.log" "rm -f notes/deliver/pausedness.md" \
        "deliver-pause" "git add bin/deliver-pause" "shellcheck bin/deliver-pause lib/machine.sh" "grep -n on bin/deliver-pause"; do
        assert_allowed "$worktree" "$command"
    done
}

test_global_stop_is_left_to_the_human() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "deliver-stop --all" "cd . && deliver-stop --all" "/opt/deliver/bin/deliver-stop --all" "bash bin/deliver-stop --all 2>&1" \
        "deliver-stop --all; true" "deliver-stop --all|tee out" "deliver-stop --all&" "x=\$(deliver-stop --all)" "deliver-stop \"--all\"" \
        "deliver-stop '--all'" "deliver-stop --all>out" "DELIVER_STOP_ALL=1 deliver-stop" "env DELIVER_STOP_ALL=1 bin/deliver-stop" \
        "export DELIVER_STOP_ALL=1; deliver-stop"; do
        assert_blocked "$worktree" "$command" "arrêter toute la machine revient à l'humain (/deliver:auto stop --all)."
    done
    for command in "deliver-stop" "deliver-stop --check" "git add bin/deliver-stop tests/stop_all_test.sh" "grep -n -- --all bin/deliver-stop" \
        "bash tests/stop_all_test.sh" "grep -n DELIVER_STOP_ALL bin/deliver-stop" "deliver-stop --allow"; do
        assert_allowed "$worktree" "$command"
    done
}

test_unregistering_a_repository_is_left_to_the_human() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "deliver-repos remove" "deliver-repos remove acme/widgets" "cd . && deliver-repos 'remove'"; do
        assert_blocked "$worktree" "$command" "désinscrire un dépôt de la machine revient à l'humain (deliver-repos remove)."
    done
    for command in "deliver-repos list" "deliver-repos add" "git add bin/deliver-repos"; do
        assert_allowed "$worktree" "$command"
    done
}

test_system_timer_is_left_to_the_human() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "deliver-timer install" "deliver-timer install --cron" "deliver-timer remove" "cd . && deliver-timer 'remove'" "/opt/deliver/bin/deliver-timer install --systemd" \
        "systemctl --user disable --now deliver-tick.timer" "systemctl --user stop deliver-tick.timer" "systemctl --user mask deliver-tick.service" \
        "rm ~/.config/systemd/user/deliver-tick.timer" "rm -f \"\$HOME/.local/bin/deliver-tick-run\"" "echo > ~/.config/systemd/user/deliver-tick.service" \
        "crontab -r" "crontab -e" "crontab /tmp/table" "echo x | crontab -" "cd . && crontab -r" "/usr/bin/crontab -r"; do
        assert_blocked "$worktree" "$command" "installer, arrêter ou retirer le timer de la machine revient à l'humain (/deliver:auto, /deliver:auto timer remove)."
    done
    for command in "deliver-timer check" "deliver-timer status" "git add bin/deliver-timer" "shellcheck bin/deliver-timer" \
        "systemctl --user status deliver-tick.timer" "systemctl --user list-timers deliver-tick.timer" "journalctl --user -u deliver-tick.service" \
        "crontab -l" "crontab -l | grep deliver" "grep -n crontab README.md" "git add lib/tick-run.sh" "systemctl --user restart pipewire"; do
        assert_allowed "$worktree" "$command"
    done
}

test_wsl_keepalive_is_left_to_the_human() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "deliver-timer wsl install" "deliver-timer wsl remove" "deliver-timer 'wsl' 'remove'" "/opt/deliver/bin/deliver-timer wsl install" \
        "schtasks.exe /Delete /TN deliver-wsl-Ubuntu /F" "schtasks.exe /create /TN x /XML f" "/mnt/c/Windows/System32/schtasks.exe /End /TN deliver-wsl-Ubuntu" \
        "schtasks /Change /TN deliver-wsl-Ubuntu /DISABLE" "schtasks.exe -run -tn deliver-wsl-Ubuntu" \
        "powershell.exe -Command Unregister-ScheduledTask deliver-wsl-Ubuntu" "powershell.exe -c 'Stop-ScheduledTask -TaskName deliver-wsl-Ubuntu'" \
        "pkill -f deliver-wsl-keepalive" "pkill -f \"\$HOME/.local/bin/deliver-wsl-keepalive\"" "killall deliver-wsl-keepalive" \
        "rm ~/.local/bin/deliver-wsl-keepalive" "echo > ~/.local/bin/deliver-wsl-keepalive" "chmod -x ~/.local/bin/deliver-wsl-keepalive" \
        "kill \$(pgrep -f deliver-wsl-keepalive)" "pkill -f wsl-keepalive" "taskkill.exe /IM wsl.exe /F" "wsl.exe --terminate Ubuntu" "wsl --shutdown" "wsl.exe -t Ubuntu" \
        "loginctl disable-linger \$USER" "loginctl terminate-user jdoe"; do
        assert_blocked "$worktree" "$command" "installer, arrêter ou retirer le timer de la machine revient à l'humain (/deliver:auto, /deliver:auto timer remove)."
    done
    for command in "deliver-timer wsl" "deliver-timer wsl status" "schtasks.exe /Query /TN deliver-wsl-Ubuntu" "pgrep -f deliver-wsl-keepalive" \
        "grep -n schtasks bin/deliver-timer" "git add tests/stubs/pkill" "pkill -f my-dev-server" "loginctl show-user jdoe -p Linger --value" \
        "wsl.exe -d Ubuntu --exec true" "wslpath -w /" "kill %1" "chmod +x bin/deliver-timer"; do
        assert_allowed "$worktree" "$command"
    done
}

test_ordinary_commands_are_allowed() {
    local worktree command
    worktree=$(delivery_worktree)
    for command in "git push -u origin feat/x" "git commit -m 'fix: reset hard edge case'" "gh pr create --base main" "git status" "git clean -n" \
        "git push origin feat-d" "git push --dry-run origin fix/x" "git push --follow-tags origin x" "git push -o ci.skip origin x" \
        "git reset --soft HEAD~1" "git reset --mixed" "git clean -nd" "gh pr create --title 'fix: merge conflict'" "gh pr view 5" \
        "git merge origin/main" "gh pr list --search 'is:merged'"; do
        assert_allowed "$worktree" "$command"
    done
}

test_guard_applies_in_a_preparation_worktree() {
    local worktree
    worktree="$SANDBOX/main/.claude/worktrees/deliver-prepare-68"
    git -C "$SANDBOX/main" worktree add -q --detach "$worktree" main
    assert_blocked "$worktree" "gh pr merge 5" "jamais de fusion"
    assert_blocked "$worktree" "git reset --hard"
}

run_tests
