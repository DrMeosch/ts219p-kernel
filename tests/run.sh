#!/usr/bin/env bash
# Run all offline tests (no NAS, no kernel build needed). Exit 1 if any test fails.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
pass=0; fail=0
for t in tests/test_*.sh; do
    if out="$(bash "$t" 2>&1)"; then
        printf 'PASS  %s\n' "$t"; pass=$((pass + 1))
    else
        printf 'FAIL  %s\n%s\n' "$t" "$(sed 's/^/      /' <<<"$out")"; fail=$((fail + 1))
    fi
done
printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
