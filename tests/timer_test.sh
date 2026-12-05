#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

TIMER="$BIN_DIR/deliver-timer"
LAUNCHER_SOURCE="$PLUGIN_DIR/lib/tick-run.sh"

# Every test runs with a throwaway home: units, crontab log and the launcher land
# there, never in the real one. The plugin registry points at this checkout.
timer_home() {
    export HOME="$SANDBOX/home"
    unset CLAUDE_CONFIG_DIR WSL_DISTRO_NAME DELIVER_PLUGIN DELIVER_TICK_LOG
    export AUTO_DELIVER_WSL_INTEROP="$SANDBOX/no-wsl-interop"
    export AUTO_DELIVER_PROC_VERSION="$SANDBOX/no-proc-version"
    unset SSH_AUTH_SOCK
    mkdir -p "$HOME/.claude/plugins"
    registry "$(registry_entry user "$PLUGIN_DIR")"
    stub_output loginctl yes
    fake_crontab
    UNITS="$HOME/.config/systemd/user"
    LOG="$XDG_STATE_HOME/deliver/tick.log"
    LAUNCHER="$HOME/.local/bin/deliver-tick-run"
}

registry_entry() {
    if [ -n "${3:-}" ]; then
        printf '{"scope":"%s","installPath":"%s","projectPath":"%s","version":"1.0.0"}' "$1" "$2" "$3"
    else
        printf '{"scope":"%s","installPath":"%s","version":"1.0.0"}' "$1" "$2"
    fi
}

registry() {
    local entries
    entries=$(IFS=,; echo "$*")
    printf '{"version":2,"plugins":{"other@market":[],"deliver@test":[%s]}}\n' "$entries" > "$HOME/.claude/plugins/installed_plugins.json"
}

machine_config() {
    mkdir -p "$XDG_CONFIG_HOME/deliver"
    printf '%s\n' "$1" > "$XDG_CONFIG_HOME/deliver/config.json"
}

fake_plugin() {
    local dir="$SANDBOX/plugins/$1"
    mkdir -p "$dir/bin"
    printf '#!/usr/bin/env bash\necho "passage %s @$PWD"\n' "$1" > "$dir/bin/deliver-tick"
    chmod +x "$dir/bin/deliver-tick"
    echo "$dir"
}

# A crontab kept in a file of the sandbox, so that a test reads the table that
# deliver-timer wrote.
fake_crontab() {
    CRONTAB_FILE="$SANDBOX/crontab"
    export CRONTAB_FILE
    mkdir -p "$SANDBOX/fakebin"
    cat > "$SANDBOX/fakebin/crontab" <<'SCRIPT'
#!/usr/bin/env bash
case "$1" in
    -l)
        [ -z "${CRONTAB_READ_ERROR:-}" ] || { echo "$CRONTAB_READ_ERROR" >&2; exit 1; }
        [ -f "$CRONTAB_FILE" ] || { echo "no crontab for test" >&2; exit 1; }
        cat "$CRONTAB_FILE"
        ;;
    -)
        cat > "$CRONTAB_FILE"
        echo "crontab - @$PWD" >> "$STUB_LOG"
        ;;
    -r)
        [ -f "$CRONTAB_FILE" ] || { echo "no crontab for test" >&2; exit 1; }
        rm -f "$CRONTAB_FILE"
        echo "crontab -r @$PWD" >> "$STUB_LOG"
        ;;
esac
SCRIPT
    chmod +x "$SANDBOX/fakebin/crontab"
    export PATH="$SANDBOX/fakebin:$PATH"
}

crontab_table() {
    printf '%s\n' "$1" > "$CRONTAB_FILE"
}

systemd_available() {
    stub_exit systemctl.show-environment 0
}

no_systemd() {
    stub_exit systemctl.show-environment 1
}

test_check_prefers_systemd() {
    local output
    timer_home
    systemd_available
    output=$("$TIMER" check)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "timer possible : systemd" "mode"
}

test_check_falls_back_to_cron() {
    local output
    timer_home
    no_systemd
    stub_exit pgrep 0
    output=$("$TIMER" check)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "timer possible : cron" "mode"
}

test_check_without_timer_keeps_loop() {
    local output status
    timer_home
    no_systemd
    stub_exit pgrep 1
    output=$("$TIMER" check)
    status=$?
    assert_eq "78" "$status" "code de sortie"
    assert_contains "$output" "/loop" "repli"
}

test_check_warns_on_wsl() {
    local output
    timer_home
    systemd_available
    export WSL_DISTRO_NAME=Ubuntu
    stub_output loginctl no
    output=$("$TIMER" check)
    unset WSL_DISTRO_NAME
    assert_contains "$output" "WSL" "avertissement WSL"
    assert_contains "$output" "instance" "instance allumée"
    assert_contains "$output" "enable-linger" "linger, que l'instance allumée ne remplace pas"
}

test_check_on_wsl_without_systemd_keeps_loop() {
    local output status
    timer_home
    no_systemd
    stub_exit pgrep 0
    export WSL_DISTRO_NAME=Ubuntu
    output=$("$TIMER" check)
    status=$?
    unset WSL_DISTRO_NAME
    assert_eq "78" "$status" "code de sortie"
    assert_contains "$output" "systemd=true" "piste"
    assert_not_contains "$output" "ni démon cron actif" "cron tourne, il n'est seulement pas proposé"
}

test_check_detects_wsl_by_interop_file() {
    local output
    timer_home
    systemd_available
    touch "$AUTO_DELIVER_WSL_INTEROP"
    output=$("$TIMER" check)
    assert_contains "$output" "WSL" "avertissement WSL"
    rm "$AUTO_DELIVER_WSL_INTEROP"
    touch "$AUTO_DELIVER_WSL_INTEROP-late"
    output=$("$TIMER" check)
    assert_contains "$output" "WSL" "entrée WSLInterop-late"
}

test_check_detects_wsl_by_kernel_name() {
    local output
    timer_home
    no_systemd
    stub_exit pgrep 0
    echo "Linux version 6.6.87.2-microsoft-standard-WSL2 (root@host)" > "$AUTO_DELIVER_PROC_VERSION"
    output=$("$TIMER" check)
    assert_eq "78" "$?" "cron non proposé sous WSL"
    assert_contains "$output" "systemd=true" "piste"
}

test_check_warns_without_linger() {
    local output
    timer_home
    systemd_available
    stub_output loginctl no
    output=$("$TIMER" check)
    assert_contains "$output" "loginctl enable-linger" "linger"
}

test_install_systemd_writes_one_timer_for_the_machine() {
    local output service timer
    timer_home
    systemd_available
    output=$("$TIMER" install)
    assert_eq "0" "$?" "code de sortie"
    service="$UNITS/deliver-tick.service"
    timer="$UNITS/deliver-tick.timer"
    [ -f "$service" ] || fail "service absent"
    [ -f "$timer" ] || fail "timer absent : $timer"
    [ -x "$LAUNCHER" ] || fail "lanceur absent"
    cmp -s "$LAUNCHER_SOURCE" "$LAUNCHER" || fail "lanceur différent de la source"
    assert_contains "$(cat "$service")" "WorkingDirectory=%h" "aucun dossier de dépôt"
    assert_not_contains "$(cat "$service")" "$SANDBOX/main" "aucun dépôt nommé"
    assert_contains "$(cat "$service")" "ExecStart=%h/.local/bin/deliver-tick-run" "lanceur"
    assert_contains "$(cat "$service")" "KillMode=process" "sessions lancées gardées"
    assert_contains "$(cat "$service")" "DELIVER_PLUGIN=deliver@test" "clé du plugin"
    assert_contains "$(cat "$service")" "XDG_STATE_HOME=$XDG_STATE_HOME" "état de la machine (pause, verrou, inbox)"
    assert_contains "$(cat "$service")" "XDG_CONFIG_HOME=$XDG_CONFIG_HOME" "registre et réglages de la machine"
    assert_contains "$(stub_log)" "-E XDG_STATE_HOME=$XDG_STATE_HOME" "vérification dans le même environnement"
    assert_contains "$(cat "$service")" "$TESTS_DIR/stubs" "PATH de gh et claude"
    assert_contains "$(cat "$timer")" "OnActiveSec=5m" "premier passage après démarrage"
    assert_contains "$(cat "$timer")" "OnUnitActiveSec=5m" "intervalle par défaut de la machine"
    assert_contains "$(cat "$timer")" "WantedBy=timers.target" "activé au démarrage"
    assert_eq "2" "$(find "$UNITS" -maxdepth 1 -type f | wc -l | tr -d ' ')" "deux unités en tout"
    assert_contains "$(stub_log)" "systemd-run --user --wait --pipe" "vérification dans l'environnement du service"
    assert_contains "$(stub_log)" "deliver-tick-run --check" "vérification de gh et claude"
    assert_contains "$(stub_log)" "systemctl daemon-reload --user" "rechargement"
    assert_contains "$(stub_log)" "systemctl enable --user deliver-tick.timer" "activation"
    assert_contains "$(stub_log)" "systemctl restart --user deliver-tick.timer" "nouvel intervalle appliqué"
    assert_contains "$output" "journalctl --user -u deliver-tick.service" "comptes rendus"
}

test_install_runs_from_any_directory() {
    timer_home
    systemd_available
    mkdir -p "$SANDBOX/ailleurs"
    (cd "$SANDBOX/ailleurs" && "$TIMER" install > /dev/null)
    assert_eq "0" "$?" "code de sortie hors d'un dépôt"
    [ -f "$UNITS/deliver-tick.timer" ] || fail "timer absent"
}

test_install_twice_keeps_one_timer() {
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    machine_config '{"loop":{"interval":"2m"}}'
    mkdir -p "$SANDBOX/second"
    (cd "$SANDBOX/second" && "$TIMER" install > /dev/null)
    assert_eq "2" "$(find "$UNITS" -maxdepth 1 -type f | wc -l | tr -d ' ')" "toujours deux unités"
    assert_contains "$(cat "$UNITS/deliver-tick.timer")" "OnUnitActiveSec=2m" "intervalle remplacé"
}

test_install_uses_the_machine_interval() {
    timer_home
    systemd_available
    machine_config '{"loop":{"interval":"2m"}}'
    config_set '.loop.interval = "9m"'
    "$TIMER" install > /dev/null
    assert_contains "$(cat "$UNITS/deliver-tick.timer")" "OnUnitActiveSec=2m" "intervalle de la machine, pas du dépôt"
}

test_install_drops_leading_zeros_of_the_interval() {
    local output
    timer_home
    systemd_available
    machine_config '{"loop":{"interval":"05m"}}'
    "$TIMER" install > /dev/null
    assert_contains "$(cat "$UNITS/deliver-tick.timer")" "OnUnitActiveSec=5m" "intervalle"
    stub_output systemctl.is-active active
    output=$("$TIMER" status)
    assert_eq "0" "$?" "même intervalle pour status : $output"
}

test_install_finds_the_plugin_through_a_link() {
    timer_home
    systemd_available
    ln -s "$PLUGIN_DIR" "$SANDBOX/plugin-link"
    registry "$(registry_entry user "$SANDBOX/plugin-link")"
    "$TIMER" install > /dev/null 2>&1
    assert_eq "0" "$?" "code de sortie"
    [ -f "$UNITS/deliver-tick.timer" ] || fail "timer absent"
}

test_install_copies_the_launcher_of_the_user_install() {
    local user output
    timer_home
    systemd_available
    user=$(fake_plugin user)
    mkdir -p "$user/lib"
    { cat "$LAUNCHER_SOURCE"; echo "# version de l'utilisateur"; } > "$user/lib/tick-run.sh"
    registry "$(registry_entry user "$user")" "$(registry_entry project "$PLUGIN_DIR" "$SANDBOX/main")"
    "$TIMER" install > /dev/null
    cmp -s "$user/lib/tick-run.sh" "$LAUNCHER" || fail "lanceur d'une autre version que celle du timer"
    stub_output systemctl.is-active active
    output=$("$TIMER" status)
    assert_eq "0" "$?" "lanceur à jour pour status : $output"
}

test_install_warns_about_the_ssh_agent() {
    local output
    timer_home
    systemd_available
    output=$(SSH_AUTH_SOCK="$SANDBOX/agent" "$TIMER" install)
    assert_contains "$output" "agent SSH" "agent SSH absent du timer"
    assert_contains "$output" "tokenCommand" "jeton des sessions"
}

test_install_refuses_an_invalid_machine_config() {
    local output
    timer_home
    systemd_available
    machine_config '{"loop":{"interval":"0m"}}'
    output=$("$TIMER" install 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "loop.interval" "message"
    [ -e "$UNITS/deliver-tick.timer" ] && fail "timer écrit"
}

test_install_passes_claude_config_dir() {
    timer_home
    systemd_available
    mkdir -p "$SANDBOX/claude-config/plugins"
    mv "$HOME/.claude/plugins/installed_plugins.json" "$SANDBOX/claude-config/plugins/"
    export CLAUDE_CONFIG_DIR="$SANDBOX/claude-config"
    "$TIMER" install > /dev/null
    unset CLAUDE_CONFIG_DIR
    assert_contains "$(cat "$UNITS/deliver-tick.service")" "CLAUDE_CONFIG_DIR=$SANDBOX/claude-config" "dossier de Claude"
}

test_install_keeps_the_user_path_without_plugin_folders() {
    local service
    timer_home
    systemd_available
    mkdir -p "$SANDBOX/tools" "$HOME/.claude/plugins/cache/m/deliver/1.0.0/bin"
    PATH="$SANDBOX/fakebin:$TESTS_DIR/stubs:/usr/bin:/bin:$SANDBOX/tools:$HOME/.claude/plugins/cache/m/deliver/1.0.0/bin" "$TIMER" install > /dev/null
    service=$(cat "$UNITS/deliver-tick.service")
    assert_contains "$service" "$SANDBOX/tools" "outils de l'utilisateur gardés pour les sessions"
    assert_not_contains "$service" "plugins/cache" "dossiers versionnés du plugin écartés"
}

test_install_fails_loudly_when_enable_fails() {
    local output
    timer_home
    systemd_available
    stub_output systemctl.enable "Failed to enable unit: invalid name"
    stub_exit systemctl.enable 1
    output=$("$TIMER" install 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "activation" "message"
    assert_contains "$output" "invalid name" "cause relayée"
    [ -e "$UNITS/deliver-tick.timer" ] && fail "timer gardé"
    [ -e "$UNITS/deliver-tick.service" ] && fail "service gardé"
    [ -e "$LAUNCHER" ] && fail "lanceur gardé"
}

test_install_fails_when_the_service_cannot_reach_gh_or_claude() {
    local output
    timer_home
    systemd_available
    stub_exit systemd-run 1
    output=$("$TIMER" install 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "gh" "piste"
    [ -f "$UNITS/deliver-tick.timer" ] && fail "timer écrit malgré l'échec"
    [ -e "$LAUNCHER" ] && fail "lanceur gardé"
    assert_not_contains "$(stub_log)" "systemctl enable" "timer non activé"
}

test_install_needs_the_plugin_installed_for_the_user() {
    local output
    timer_home
    systemd_available
    registry "$(registry_entry user /ailleurs)"
    output=$("$TIMER" install 2>&1)
    assert_eq "1" "$?" "code de sortie, plugin inconnu"
    assert_contains "$output" "registre" "message"
    registry "$(registry_entry project "$PLUGIN_DIR" "$SANDBOX/main")"
    output=$("$TIMER" install 2>&1)
    assert_eq "1" "$?" "code de sortie, plugin d'un projet seulement"
    assert_contains "$output" "--scope user" "piste"
    [ -e "$UNITS/deliver-tick.service" ] && fail "service écrit"
}

test_install_of_an_unavailable_mode_names_the_other() {
    local output
    timer_home
    no_systemd
    stub_exit pgrep 0
    output=$("$TIMER" install --systemd 2>&1)
    assert_eq "78" "$?" "code de sortie"
    assert_contains "$output" "deliver-timer install --cron" "mode possible"
    assert_not_contains "$output" "ni démon cron actif" "pas de message faux"
}

test_failed_switch_keeps_the_running_timer() {
    local output
    timer_home
    no_systemd
    stub_exit pgrep 0
    "$TIMER" install --cron > /dev/null
    systemd_available
    stub_exit systemctl.enable 1
    output=$("$TIMER" install --systemd 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "reste en place" "message"
    assert_contains "$(cat "$CRONTAB_FILE")" "# deliver-tick" "ligne cron gardée"
    [ -x "$LAUNCHER" ] || fail "lanceur supprimé"
    [ -e "$UNITS/deliver-tick.timer" ] && fail "unités gardées"
}

test_failed_reinstall_keeps_the_running_timer() {
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    machine_config '{"loop":{"interval":"2m"}}'
    stub_exit systemctl.enable 1
    "$TIMER" install > /dev/null 2>&1
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$(cat "$UNITS/deliver-tick.timer")" "OnUnitActiveSec=5m" "timer d'avant remis"
    [ -f "$UNITS/deliver-tick.service" ] || fail "service d'avant supprimé"
    [ -x "$LAUNCHER" ] || fail "lanceur supprimé"
}

test_install_never_overwrites_an_unreadable_crontab() {
    local output
    timer_home
    no_systemd
    stub_exit pgrep 0
    crontab_table "0 1 * * * backup"
    export CRONTAB_READ_ERROR="crontab: cannot open /var/spool/cron: permission denied"
    output=$("$TIMER" install --cron 2>&1)
    assert_eq "1" "$?" "code de sortie"
    unset CRONTAB_READ_ERROR
    assert_contains "$output" "crontab illisible" "message"
    assert_eq "0 1 * * * backup" "$(cat "$CRONTAB_FILE")" "table gardée"
    [ -e "$LAUNCHER" ] && fail "lanceur gardé"
}

test_install_cron_warns_about_uneven_intervals() {
    local output
    timer_home
    no_systemd
    stub_exit pgrep 0
    machine_config '{"loop":{"interval":"45m"}}'
    output=$("$TIMER" install)
    assert_contains "$output" "inégaux" "45m"
    machine_config '{"loop":{"interval":"15m"}}'
    output=$("$TIMER" install)
    assert_not_contains "$output" "inégaux" "15m"
}

test_install_without_timer_fails() {
    local output status
    timer_home
    no_systemd
    stub_exit pgrep 1
    output=$("$TIMER" install 2>&1)
    status=$?
    assert_eq "78" "$status" "code de sortie"
    assert_contains "$output" "/loop" "repli"
}

test_install_cron_keeps_other_lines() {
    local output table
    timer_home
    no_systemd
    stub_exit pgrep 0
    crontab_table "MAILTO=me
0 1 * * * backup
*/3 * * * * old # deliver-tick"
    output=$("$TIMER" install 2>&1)
    assert_eq "0" "$?" "code de sortie"
    table=$(cat "$CRONTAB_FILE")
    assert_eq "MAILTO=me" "$(head -n 1 "$CRONTAB_FILE")" "variables gardées"
    assert_contains "$table" "0 1 * * * backup" "autre tâche gardée"
    assert_not_contains "$table" "old # deliver-tick" "ancienne ligne remplacée"
    assert_eq "1" "$(grep -c '# deliver-tick$' "$CRONTAB_FILE")" "une seule ligne"
    assert_contains "$table" "*/5 * * * * PATH=" "intervalle"
    assert_not_contains "$table" "cd " "aucun dossier de dépôt"
    assert_contains "$table" "DELIVER_PLUGIN='deliver@test'" "clé du plugin"
    assert_contains "$table" "XDG_STATE_HOME='$XDG_STATE_HOME'" "état de la machine"
    assert_contains "$table" "XDG_CONFIG_HOME='$XDG_CONFIG_HOME'" "registre et réglages de la machine"
    assert_contains "$table" "DELIVER_TICK_LOG='$LOG'" "fichier de comptes rendus"
    assert_contains "$table" "'$LAUNCHER' # deliver-tick" "lanceur et marque"
    # The check runs under `env -i`, as cron would: the stubs lose STUB_LOG there,
    # so only the launcher's own report tells that it ran.
    assert_contains "$output" "gh et claude connectés" "vérification dans l'environnement de cron"
    assert_contains "$output" "$LOG" "comptes rendus"
}

test_install_cron_converts_intervals() {
    local interval expected
    timer_home
    no_systemd
    stub_exit pgrep 0
    while read -r interval expected; do
        machine_config "{\"loop\":{\"interval\":\"$interval\"}}"
        "$TIMER" install > /dev/null
        assert_contains "$(cat "$CRONTAB_FILE")" "$expected PATH=" "$interval"
        assert_eq "1" "$(grep -c '# deliver-tick$' "$CRONTAB_FILE")" "$interval : une seule ligne"
    done <<'EOF'
30s * * * * *
1m * * * * *
15m */15 * * * *
60m 0 * * * *
2h 0 */2 * * *
90m 0 */2 * * *
1d 0 0 * * *
3d 0 0 */3 * *
EOF
}

test_install_cron_escapes_percent() {
    timer_home
    no_systemd
    stub_exit pgrep 0
    export XDG_STATE_HOME="$SANDBOX/100%"
    "$TIMER" install --cron > /dev/null
    assert_contains "$(cat "$CRONTAB_FILE")" "DELIVER_TICK_LOG='$SANDBOX/100\\%/deliver/tick.log'" "pourcentage protégé"
}

test_install_switches_mode() {
    timer_home
    systemd_available
    stub_exit pgrep 0
    crontab_table "*/5 * * * * x # deliver-tick"
    "$TIMER" install > /dev/null
    [ -e "$CRONTAB_FILE" ] && fail "ligne cron gardée"
    [ -f "$UNITS/deliver-tick.timer" ] || fail "timer systemd absent"
    "$TIMER" install --cron > /dev/null
    [ -e "$UNITS/deliver-tick.timer" ] && fail "timer systemd gardé"
    assert_contains "$(cat "$CRONTAB_FILE")" "# deliver-tick" "ligne cron"
}

test_remove_systemd_timer() {
    local output
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    output=$("$TIMER" remove)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "retiré" "compte rendu"
    assert_contains "$(stub_log)" "systemctl disable --user --now deliver-tick.timer" "arrêt"
    [ -e "$UNITS" ] && fail "dossier des unités vide gardé"
    [ -e "$LAUNCHER" ] && fail "lanceur gardé"
}

test_remove_keeps_other_units() {
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    touch "$UNITS/autre.service"
    "$TIMER" remove > /dev/null
    [ -e "$UNITS/deliver-tick.timer" ] && fail "timer gardé"
    [ -f "$UNITS/autre.service" ] || fail "autre unité supprimée"
}

test_remove_cron_line() {
    timer_home
    no_systemd
    crontab_table "0 1 * * * backup
*/5 * * * * x # deliver-tick"
    "$TIMER" remove > /dev/null
    assert_eq "0 1 * * * backup" "$(cat "$CRONTAB_FILE")" "ligne retirée, autre tâche gardée"
}

test_remove_only_cron_line_removes_the_crontab() {
    timer_home
    no_systemd
    crontab_table "*/5 * * * * x # deliver-tick"
    "$TIMER" remove > /dev/null
    [ -e "$CRONTAB_FILE" ] && fail "crontab vide gardée"
    assert_contains "$(stub_log)" "crontab -r" "crontab supprimée"
}

test_remove_without_timer() {
    local output
    timer_home
    no_systemd
    output=$("$TIMER" remove)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "aucun timer" "compte rendu"
    assert_not_contains "$(stub_log)" "crontab -" "crontab non réécrite"
}

test_status_systemd() {
    local output
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    stub_output systemctl.list-timers "Mon 2026-12-07 10:05:00 CET 4min 12s Mon 2026-12-07 10:00:00 CET 47s ago deliver-tick.timer deliver-tick.service"
    stub_output systemctl.is-active active
    mkdir -p "$SANDBOX/ailleurs"
    output=$(cd "$SANDBOX/ailleurs" && "$TIMER" status)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "systemd" "mode"
    assert_contains "$output" "machine" "un timer pour la machine"
    assert_contains "$output" "5m" "intervalle"
    assert_contains "$output" "prochain passage : Mon 2026-12-07 10:05:00 CET" "prochain passage"
    assert_contains "$output" "journalctl --user -u deliver-tick.service" "comptes rendus"
}

test_status_stopped_timer() {
    local output status
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    stub_output systemctl.is-active inactive
    stub_exit systemctl.is-active 3
    output=$("$TIMER" status)
    status=$?
    assert_eq "3" "$status" "code de sortie"
    assert_contains "$output" "ne tourne pas" "compte rendu"
}

test_status_without_systemd_reports_stopped() {
    local status
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    no_systemd
    "$TIMER" status > /dev/null
    status=$?
    assert_eq "3" "$status" "code de sortie"
}

test_status_with_another_interval() {
    local output status
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    stub_output systemctl.is-active active
    machine_config '{"loop":{"interval":"2m"}}'
    output=$("$TIMER" status)
    status=$?
    assert_eq "3" "$status" "code de sortie"
    assert_contains "$output" "2m" "intervalle de la configuration"
}

test_status_with_a_launcher_of_another_version() {
    local output status
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    stub_output systemctl.is-active active
    echo "# ancienne version" >> "$LAUNCHER"
    output=$("$TIMER" status)
    status=$?
    assert_eq "3" "$status" "code de sortie"
    assert_contains "$output" "lanceur" "compte rendu"
}

test_status_partial_install() {
    local output status
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    rm "$UNITS/deliver-tick.timer"
    output=$("$TIMER" status)
    status=$?
    assert_eq "3" "$status" "code de sortie"
    assert_contains "$output" "en partie" "compte rendu"
    "$TIMER" remove > /dev/null
    [ -e "$UNITS/deliver-tick.service" ] && fail "service gardé"
    [ -e "$LAUNCHER" ] && fail "lanceur gardé"
}

test_status_cron_with_another_interval() {
    local output status
    timer_home
    no_systemd
    stub_exit pgrep 0
    "$TIMER" install --cron > /dev/null
    machine_config '{"loop":{"interval":"2m"}}'
    output=$("$TIMER" status)
    status=$?
    assert_eq "3" "$status" "code de sortie"
    assert_contains "$output" "2m" "intervalle de la configuration"
}

test_status_cron_without_daemon() {
    local status
    timer_home
    no_systemd
    stub_exit pgrep 1
    crontab_table "*/5 * * * * x # deliver-tick"
    "$TIMER" status > /dev/null
    status=$?
    assert_eq "3" "$status" "code de sortie"
}

test_status_cron() {
    local output
    timer_home
    no_systemd
    stub_exit pgrep 0
    "$TIMER" install --cron > /dev/null
    output=$("$TIMER" status)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "cron" "mode"
    assert_contains "$output" "$LOG" "comptes rendus"
}

test_status_without_timer() {
    local output
    timer_home
    no_systemd
    output=$("$TIMER" status)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "aucun timer" "compte rendu"
}

test_launcher_runs_the_user_install() {
    local user project output
    timer_home
    user=$(fake_plugin user)
    project=$(fake_plugin project)
    registry "$(registry_entry project "$project" "$SANDBOX/main")" "$(registry_entry user "$user")"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE")
    assert_eq "passage user @$SANDBOX/main" "$output" "installation de l'utilisateur, jamais celle d'un projet"
}

test_launcher_follows_a_plugin_update() {
    local old new output
    timer_home
    old=$(fake_plugin 1.0.0)
    new=$(fake_plugin 2.0.0)
    registry "$(registry_entry user "$old")"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE")
    assert_contains "$output" "passage 1.0.0" "avant la mise à jour"
    registry "$(registry_entry user "$new")"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE")
    assert_contains "$output" "passage 2.0.0" "après la mise à jour, sans réinstallation"
}

test_launcher_ignores_the_highest_cached_version() {
    local output
    timer_home
    fake_plugin 9.9.9 > /dev/null
    registry "$(registry_entry user "$(fake_plugin 1.0.0)")"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE")
    assert_contains "$output" "passage 1.0.0" "version du registre"
}

test_launcher_fails_without_the_plugin() {
    local output
    timer_home
    registry
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "deliver@test" "message"
    registry "$(registry_entry project "$(fake_plugin project)" "$SANDBOX/main")"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE" 2>&1)
    assert_eq "1" "$?" "code de sortie, installation d'un projet seulement"
    assert_contains "$output" "--scope user" "piste"
    registry "$(registry_entry user "$SANDBOX/disparu")"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE" 2>&1)
    assert_eq "1" "$?" "code de sortie, dossier disparu"
    assert_contains "$output" "$SANDBOX/disparu" "message, dossier disparu"
}

test_launcher_writes_the_log() {
    local log
    timer_home
    registry "$(registry_entry user "$(fake_plugin user)")"
    log="$SANDBOX/state/deliver/tick.log"
    DELIVER_PLUGIN=deliver@test DELIVER_TICK_LOG="$log" bash "$LAUNCHER_SOURCE"
    DELIVER_PLUGIN=deliver@test DELIVER_TICK_LOG="$log" bash "$LAUNCHER_SOURCE"
    assert_eq "2" "$(grep -c '^== ' "$log")" "un en-tête daté par passage"
    assert_eq "2" "$(grep -c "^passage user" "$log")" "sortie des passages"
}

test_launcher_logs_its_own_errors() {
    local log
    timer_home
    registry
    log="$SANDBOX/x.log"
    DELIVER_PLUGIN=deliver@test DELIVER_TICK_LOG="$log" bash "$LAUNCHER_SOURCE"
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$(cat "$log")" "absent du registre" "erreur dans les comptes rendus"
}

test_launcher_trims_a_big_log() {
    local log
    timer_home
    registry "$(registry_entry user "$(fake_plugin user)")"
    log="$SANDBOX/x.log"
    yes "ligne ancienne de compte rendu" | head -n 60000 > "$log"
    DELIVER_PLUGIN=deliver@test DELIVER_TICK_LOG="$log" bash "$LAUNCHER_SOURCE"
    [ "$(stat -c %s "$log")" -lt 1048576 ] || fail "fichier non réduit"
    assert_eq "passage user @$SANDBOX/main" "$(tail -n 1 "$log")" "dernier passage gardé"
}

test_launcher_trims_the_log_once_when_starts_overlap() {
    local log
    timer_home
    registry "$(registry_entry user "$(fake_plugin user)")"
    log="$SANDBOX/x.log"
    yes "ligne ancienne de compte rendu" | head -n 60000 > "$log"
    DELIVER_PLUGIN=deliver@test DELIVER_TICK_LOG="$log" bash "$LAUNCHER_SOURCE" &
    DELIVER_PLUGIN=deliver@test DELIVER_TICK_LOG="$log" bash "$LAUNCHER_SOURCE"
    wait
    [ "$(stat -c %s "$log")" -lt 1048576 ] || fail "fichier non réduit"
    assert_eq "2" "$(grep -c "^passage user" "$log")" "deux passages gardés"
    assert_eq "" "$(find "$SANDBOX" -maxdepth 1 -name 'x.log.??????')" "aucun fichier temporaire laissé"
}

test_launcher_check_verifies_gh_and_claude() {
    local output
    timer_home
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE" --check 2>&1)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "gh auth status" "gh"
    assert_contains "$(stub_log)" "claude auth status" "claude"
    assert_not_contains "$(stub_log)" "gh api" "aucun passage"
    stub_exit claude.auth 1
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE" --check 2>&1)
    assert_eq "1" "$?" "code de sortie, claude déconnecté"
    assert_contains "$output" "claude" "message"
}

# The timer and a manual /deliver:auto tick share the machine's lock: a pass
# started by the launcher while another runs leaves at once.
test_launcher_pass_respects_the_machine_lock() {
    local output release
    timer_home
    mkdir -p "$XDG_STATE_HOME/deliver" "$SANDBOX/ailleurs"
    release="$SANDBOX/release"
    hold_lock "$XDG_STATE_HOME/deliver/worker.lock" "$release"
    output=$(cd "$SANDBOX/ailleurs" && env -u AUTO_DELIVER_ROOT DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE")
    assert_eq "0" "$?" "code de sortie"
    touch "$release"
    wait
    assert_contains "$output" "passage déjà en cours" "verrou partagé avec /deliver:auto tick"
    assert_not_contains "$(stub_log)" "gh " "aucun appel à gh"
}

# shellcheck source=tests/hold_lock.sh
source "$TESTS_DIR/hold_lock.sh"

run_tests
