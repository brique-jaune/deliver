#!/usr/bin/env bash
set -uo pipefail

export ORIGINAL_PATH="$PATH"
unset AUTO_DELIVER_LOCK_HELD DELIVER_CONFIG
tests_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
status=0
for test_file in "$tests_dir"/*_test.sh; do
    echo "# $(basename "$test_file")"
    bash "$test_file" || status=1
done
exit "$status"
