#!/usr/bin/env bash
# shellcheck source=tests/helpers.sh
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

TIMER="$BIN_DIR/deliver-timer"
LAUNCHER_SOURCE="$PLUGIN_DIR/lib/tick-run.sh"

# Every test runs with a throwaway home: units, crontab log and the launcher land
# there, never in the real one. The plugin registry points at this checkout.
timer_home() {
    export HOME="$SANDBOX/home"
    unset CLAUDE_CONFIG_DIR WSL_DISTRO_NAME DELIVER_PLUGIN DELIVER_TICK_LOG XDG_STATE_HOME
    export AUTO_DELIVER_WSL_INTEROP="$SANDBOX/no-wsl-interop"
    mkdir -p "$HOME/.claude/plugins"
    registry "$(registry_entry user "$PLUGIN_DIR")"
    stub_output loginctl yes
    fake_crontab
    ROOT=$(cd "$SANDBOX/main" && pwd -P)
    INSTANCE=$(escaped "$ROOT")
    UNITS="$HOME/.config/systemd/user"
}

escaped() {
    bash -c 'source "$1/lib/deliver.sh"; escape_path "$2"' _ "$PLUGIN_DIR" "$1"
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

test_escape_path_matches_systemd() {
    assert_eq "home-user-projet" "$(escaped /home/user/projet)" "chemin simple"
    assert_eq 'a\x20b-c\x2dd.e' "$(escaped "/a b/c-d.e")" "espace et tiret"
    assert_eq '\x2ex-\xc3\xa9' "$(escaped "/.x/é")" "point de tête et caractère non ASCII"
    assert_eq "-" "$(escaped /)" "racine"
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
    assert_contains "$output" "WSL" "avertissement WSL"
    assert_contains "$output" "instance" "instance allumée"
    assert_not_contains "$output" "enable-linger" "linger sans effet sous WSL"
}

test_check_on_wsl_without_systemd_keeps_loop() {
    local output status
    timer_home
    no_systemd
    stub_exit pgrep 0
    export WSL_DISTRO_NAME=Ubuntu
    output=$("$TIMER" check)
    status=$?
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
}

test_check_warns_without_linger() {
    local output
    timer_home
    systemd_available
    stub_output loginctl no
    output=$("$TIMER" check)
    assert_contains "$output" "loginctl enable-linger" "linger"
}

test_install_systemd_writes_units() {
    local output service timer
    timer_home
    systemd_available
    output=$("$TIMER" install)
    assert_eq "0" "$?" "code de sortie"
    service="$UNITS/deliver-tick@.service"
    timer="$UNITS/deliver-tick@$INSTANCE.timer"
    [ -f "$service" ] || fail "service absent"
    [ -f "$timer" ] || fail "timer absent : $timer"
    [ -x "$HOME/.local/bin/deliver-tick-run" ] || fail "lanceur absent"
    cmp -s "$LAUNCHER_SOURCE" "$HOME/.local/bin/deliver-tick-run" || fail "lanceur différent de la source"
    assert_contains "$(cat "$service")" "WorkingDirectory=%f" "dossier du dépôt"
    assert_contains "$(cat "$service")" "ExecStart=%h/.local/bin/deliver-tick-run" "lanceur"
    assert_contains "$(cat "$service")" "KillMode=process" "sessions lancées gardées"
    assert_not_contains "$(cat "$service")" "Environment=" "service commun sans environnement d'un dépôt"
    assert_contains "$(cat "$UNITS/deliver-tick@$INSTANCE.service.d/environment.conf")" "DELIVER_PLUGIN=deliver@test" "clé du plugin"
    assert_contains "$(cat "$UNITS/deliver-tick@$INSTANCE.service.d/environment.conf")" "$TESTS_DIR/stubs" "PATH de gh et claude"
    assert_contains "$(cat "$timer")" "OnActiveSec=5m" "premier passage après démarrage"
    assert_contains "$(cat "$timer")" "OnUnitActiveSec=5m" "intervalle"
    assert_contains "$(cat "$timer")" "WantedBy=timers.target" "activé au démarrage"
    assert_contains "$(stub_log)" "systemd-run --user --wait --pipe" "vérification dans l'environnement du service"
    assert_contains "$(stub_log)" "deliver-tick-run --check" "vérification de gh et claude"
    assert_contains "$(stub_log)" "systemctl daemon-reload --user" "rechargement"
    assert_contains "$(stub_log)" "systemctl enable --user deliver-tick@$INSTANCE.timer" "activation"
    assert_contains "$(stub_log)" "systemctl restart --user deliver-tick@$INSTANCE.timer" "nouvel intervalle appliqué"
    assert_contains "$output" "journalctl --user -u 'deliver-tick@$INSTANCE.service'" "comptes rendus"
}

test_install_uses_the_local_interval() {
    timer_home
    systemd_available
    printf '{"loop":{"interval":"2m"}}\n' > "$SANDBOX/main/.claude/deliver.local.json"
    "$TIMER" install > /dev/null
    assert_contains "$(cat "$UNITS/deliver-tick@$INSTANCE.timer")" "OnUnitActiveSec=2m" "intervalle local"
}

test_install_passes_claude_config_dir() {
    timer_home
    systemd_available
    mkdir -p "$SANDBOX/claude-config/plugins"
    mv "$HOME/.claude/plugins/installed_plugins.json" "$SANDBOX/claude-config/plugins/"
    export CLAUDE_CONFIG_DIR="$SANDBOX/claude-config"
    "$TIMER" install > /dev/null
    assert_contains "$(cat "$UNITS/deliver-tick@$INSTANCE.service.d/environment.conf")" "CLAUDE_CONFIG_DIR=$SANDBOX/claude-config" "dossier de Claude"
}

test_install_keeps_the_user_path_without_plugin_folders() {
    local environment
    timer_home
    systemd_available
    mkdir -p "$SANDBOX/tools" "$HOME/.claude/plugins/cache/m/deliver/1.0.0/bin"
    PATH="$SANDBOX/fakebin:$TESTS_DIR/stubs:/usr/bin:/bin:$SANDBOX/tools:$HOME/.claude/plugins/cache/m/deliver/1.0.0/bin" "$TIMER" install > /dev/null
    environment=$(cat "$UNITS/deliver-tick@$INSTANCE.service.d/environment.conf")
    assert_contains "$environment" "$SANDBOX/tools" "outils de l'utilisateur gardés pour les sessions"
    assert_not_contains "$environment" "plugins/cache" "dossiers versionnés du plugin écartés"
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
    [ -e "$UNITS/deliver-tick@$INSTANCE.timer" ] && fail "timer gardé"
    [ -e "$UNITS/deliver-tick@$INSTANCE.service.d" ] && fail "environnement gardé"
}

test_install_fails_when_the_service_cannot_reach_gh_or_claude() {
    local output
    timer_home
    systemd_available
    stub_exit systemd-run 1
    output=$("$TIMER" install 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "gh" "piste"
    [ -f "$UNITS/deliver-tick@$INSTANCE.timer" ] && fail "timer écrit malgré l'échec"
    assert_not_contains "$(stub_log)" "enable --now" "timer non activé"
}

test_install_needs_the_plugin_in_the_registry() {
    local output
    timer_home
    systemd_available
    registry "$(registry_entry user /ailleurs)"
    output=$("$TIMER" install 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "registre" "message"
    [ -e "$UNITS/deliver-tick@.service" ] && fail "service écrit"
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
*/3 * * * * old # deliver-tick $ROOT
*/5 * * * * other # deliver-tick ${ROOT}2"
    output=$("$TIMER" install 2>&1)
    assert_eq "0" "$?" "code de sortie"
    table=$(cat "$CRONTAB_FILE")
    assert_eq "MAILTO=me" "$(head -n 1 "$CRONTAB_FILE")" "variables gardées"
    assert_contains "$table" "0 1 * * * backup" "autre tâche gardée"
    assert_contains "$table" "other # deliver-tick ${ROOT}2" "autre dépôt gardé"
    assert_not_contains "$table" "old # deliver-tick" "ancienne ligne remplacée"
    assert_contains "$table" "*/5 * * * * cd '$ROOT' && " "intervalle et dépôt"
    assert_contains "$table" "DELIVER_PLUGIN='deliver@test'" "clé du plugin"
    assert_contains "$table" "DELIVER_TICK_LOG='$HOME/.local/state/deliver/$INSTANCE.log'" "fichier de comptes rendus"
    assert_contains "$table" "'$HOME/.local/bin/deliver-tick-run' # deliver-tick $ROOT" "lanceur et marque"
    # The check runs under `env -i`, as cron would: the stubs lose STUB_LOG there,
    # so only the launcher's own report tells that it ran.
    assert_contains "$output" "gh et claude connectés" "vérification dans l'environnement de cron"
    assert_contains "$output" "$HOME/.local/state/deliver/$INSTANCE.log" "comptes rendus"
}

test_install_cron_converts_intervals() {
    local interval expected
    timer_home
    no_systemd
    stub_exit pgrep 0
    while read -r interval expected; do
        config_set ".loop.interval = \"$interval\""
        "$TIMER" install > /dev/null
        assert_contains "$(cat "$CRONTAB_FILE")" "$expected cd " "$interval"
        assert_eq "1" "$(grep -c "deliver-tick $ROOT\$" "$CRONTAB_FILE")" "$interval : une seule ligne"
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
    git init -q "$SANDBOX/100%"
    mkdir -p "$SANDBOX/100%/.claude"
    cp "$CONFIG" "$SANDBOX/100%/.claude/deliver.json"
    export AUTO_DELIVER_ROOT="$SANDBOX/100%"
    (cd "$SANDBOX/100%" && "$TIMER" install --cron > /dev/null)
    assert_contains "$(cat "$CRONTAB_FILE")" 'cd '"'$SANDBOX/100\\%'" "pourcentage protégé"
}

test_install_switches_mode() {
    timer_home
    systemd_available
    stub_exit pgrep 0
    crontab_table "*/5 * * * * x # deliver-tick $ROOT"
    "$TIMER" install > /dev/null
    assert_eq "" "$(cat "$CRONTAB_FILE")" "ligne cron retirée"
    [ -f "$UNITS/deliver-tick@$INSTANCE.timer" ] || fail "timer systemd absent"
}

test_remove_systemd_keeps_shared_files_for_other_repos() {
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    touch "$UNITS/deliver-tick@autre.timer"
    "$TIMER" remove > /dev/null
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$(stub_log)" "systemctl disable --user --now deliver-tick@$INSTANCE.timer" "arrêt"
    [ -e "$UNITS/deliver-tick@$INSTANCE.timer" ] && fail "timer gardé"
    [ -e "$UNITS/deliver-tick@$INSTANCE.service.d" ] && fail "environnement gardé"
    [ -f "$UNITS/deliver-tick@.service" ] || fail "service commun supprimé"
    [ -x "$HOME/.local/bin/deliver-tick-run" ] || fail "lanceur supprimé"
}

test_remove_last_timer_removes_shared_files() {
    local output
    timer_home
    systemd_available
    "$TIMER" install > /dev/null
    output=$("$TIMER" remove)
    assert_contains "$output" "retiré" "compte rendu"
    [ -e "$UNITS" ] && fail "dossier des unités vide gardé"
    [ -e "$UNITS/deliver-tick@.service" ] && fail "service commun gardé"
    [ -e "$HOME/.local/bin/deliver-tick-run" ] && fail "lanceur gardé"
}

test_remove_cron_line() {
    timer_home
    no_systemd
    crontab_table "0 1 * * * backup
*/5 * * * * x # deliver-tick $ROOT"
    "$TIMER" remove > /dev/null
    assert_eq "0 1 * * * backup" "$(cat "$CRONTAB_FILE")" "ligne retirée, autre tâche gardée"
}

test_remove_only_cron_line_removes_the_crontab() {
    timer_home
    no_systemd
    crontab_table "*/5 * * * * x # deliver-tick $ROOT"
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
    stub_output systemctl.list-timers "Mon 2026-12-07 10:05:00 CET 4min 12s Mon 2026-12-07 10:00:00 CET 47s ago deliver-tick@$INSTANCE.timer deliver-tick@$INSTANCE.service"
    stub_output systemctl.is-active active
    output=$("$TIMER" status)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "systemd" "mode"
    assert_contains "$output" "5m" "intervalle"
    assert_contains "$output" "prochain passage : Mon 2026-12-07 10:05:00 CET" "prochain passage"
    assert_contains "$output" "journalctl --user -u 'deliver-tick@$INSTANCE.service'" "comptes rendus"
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
    config_set '.loop.interval = "2m"'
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
    crontab_table "*/5 * * * * x # deliver-tick $ROOT"
    "$TIMER" status > /dev/null
    status=$?
    assert_eq "3" "$status" "code de sortie"
}

test_status_cron() {
    local output
    timer_home
    no_systemd
    stub_exit pgrep 0
    crontab_table "*/5 * * * * x # deliver-tick $ROOT"
    output=$("$TIMER" status)
    assert_eq "0" "$?" "code de sortie"
    assert_contains "$output" "cron" "mode"
    assert_contains "$output" "$INSTANCE.log" "comptes rendus"
}

test_status_without_timer() {
    local output
    timer_home
    no_systemd
    output=$("$TIMER" status)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "aucun timer" "compte rendu"
}

test_launcher_prefers_the_project_install() {
    local user project output
    timer_home
    user=$(fake_plugin user)
    project=$(fake_plugin project)
    registry "$(registry_entry user "$user")" "$(registry_entry project "$project" /ailleurs)" "$(registry_entry project "$project" "$ROOT")"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE")
    assert_eq "passage project @$ROOT" "$output" "installation du dépôt"
    registry "$(registry_entry user "$user")" "$(registry_entry project "$project" /ailleurs)"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE")
    assert_eq "passage user @$ROOT" "$output" "installation de l'utilisateur"
}

test_launcher_fails_without_the_plugin() {
    local output
    timer_home
    registry
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE" 2>&1)
    assert_eq "1" "$?" "code de sortie"
    assert_contains "$output" "deliver@test" "message"
    registry "$(registry_entry user "$SANDBOX/disparu")"
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE" 2>&1)
    assert_eq "1" "$?" "code de sortie, dossier disparu"
    assert_contains "$output" "$SANDBOX/disparu" "message, dossier disparu"
}

test_launcher_writes_the_log() {
    local log
    timer_home
    registry "$(registry_entry user "$(fake_plugin user)")"
    log="$SANDBOX/state/deliver/x.log"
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
    assert_eq "passage user @$ROOT" "$(tail -n 1 "$log")" "dernier passage gardé"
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

test_launcher_tick_respects_the_lock() {
    local output
    timer_home
    exec 8> "$SANDBOX/main/.git/auto-deliver.lock"
    flock -n 8
    output=$(DELIVER_PLUGIN=deliver@test bash "$LAUNCHER_SOURCE")
    assert_eq "0" "$?" "code de sortie"
    exec 8>&-
    assert_contains "$output" "passage déjà en cours" "verrou partagé avec /deliver:auto tick"
    assert_not_contains "$(stub_log)" "gh " "aucun appel à gh"
}

run_tests
