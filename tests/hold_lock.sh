#!/usr/bin/env bash
# hold_lock <lock file> <release file>: holds the lock in the background until
# the release file appears (10 s at most), and returns once it is held.
hold_lock() {
    local lock="$1" release="$2" tries=0
    (
        local turns=0
        flock -w 10 9 || exit 1
        while [ ! -e "$release" ] && [ "$turns" -lt 200 ]; do
            sleep 0.05
            turns=$((turns + 1))
        done
    ) 9> "$lock" > /dev/null 2>&1 &
    while flock -n "$lock" true && [ "$tries" -lt 200 ]; do
        sleep 0.05
        tries=$((tries + 1))
    done
}
