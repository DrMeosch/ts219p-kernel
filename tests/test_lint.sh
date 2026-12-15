#!/usr/bin/env bash
# Lint every script with shellcheck (skipped with a note when it is not installed).
source "$(dirname "$0")/lib.sh"
if ! command -v shellcheck >/dev/null; then
    echo "shellcheck not installed; skipping"; exit 0
fi
cd "$ROOT" || exit 2
expect_rc 0 "shellcheck clean" shellcheck -x -S warning scripts/*.sh nas/*.sh nas/hooks/* tests/*.sh
for f in scripts/*.sh nas/*.sh nas/hooks/* tests/*.sh; do
    [[ -x "$f" ]] || { echo "FAILED: $f is not executable"; failures=$((failures + 1)); }
done
finish
