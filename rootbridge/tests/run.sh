#!/usr/bin/env bash
# run.sh [-j N] [test ...] - runs the tests side by side (default: all of them, 4 at a time) and sums up: one line for each test,
# the end of the output of those that failed, exit 1 when one failed. The whole outputs stay in the folder it names.
set -u
cd "$(dirname "$0")/.." || exit 1
jobs=4
if [ "${1:-}" = -j ]; then jobs="${2:?-j braucht eine Zahl}"; shift 2; fi
[ $# -gt 0 ] || set -- tests/test_*.sh tests/test_*.py
umask 022   # the tests check modes of files they create
RUN_OUT="$(mktemp -d)" || exit 1
export RUN_OUT

run_one() {
    local name="${1##*/}" start=$SECONDS status
    case "$name" in
        *.py) python3 -I -m unittest discover -s tests -p "$name" ;;
        *)    bash "tests/$name" ;;
    esac > "$RUN_OUT/$name.log" 2>&1 < /dev/null
    status=$?
    if [ "$status" = 0 ]; then
        echo "ok     $name ($((SECONDS - start)) s)"
    else
        echo "$name" >> "$RUN_OUT/failed"
        echo "FEHLER $name ($((SECONDS - start)) s, Status $status)"
    fi
}
export -f run_one

printf '%s\0' "$@" | xargs -0 -n 1 -P "$jobs" bash -c 'run_one "$1"' _
echo "Ausgaben: $RUN_OUT"
[ -e "$RUN_OUT/failed" ] || { echo "Alle $# Tests bestanden"; exit 0; }
while IFS= read -r name; do
    echo "=== $name"
    grep -E 'FAIL|FEHLER|ERROR' "$RUN_OUT/$name.log" | head -n 20
    tail -n 15 "$RUN_OUT/$name.log"
done < "$RUN_OUT/failed"
exit 1
