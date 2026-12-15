#!/usr/bin/env bash
# Tiny assertion helpers for tests. Source this file.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC2034  # used by the tests that source this file
FIX="$ROOT/tests/fixtures"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
failures=0

expect_rc() {   # expect_rc <expected-rc> <description> <command...>
    local want="$1" desc="$2"; shift 2
    "$@" >"$TMP/.cmd-output" 2>&1; local got=$?
    if [[ $got -ne $want ]]; then
        echo "FAILED: $desc (exit $got, expected $want)"; sed 's/^/    /' "$TMP/.cmd-output"; failures=$((failures + 1))
    fi
}
expect_out() {  # expect_out <regex> <description>   (checks output of the previous expect_rc)
    if ! grep -qE -- "$1" "$TMP/.cmd-output"; then
        echo "FAILED: $2 (output lacks /$1/)"; sed 's/^/    /' "$TMP/.cmd-output"; failures=$((failures + 1))
    fi
}
finish() { [[ $failures -eq 0 ]]; }
