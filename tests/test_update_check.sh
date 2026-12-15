#!/usr/bin/env bash
# Update detection: scripts/check-updates.sh against a local "upstream" git repo, and
# scripts/ci.sh update-check / update-report / keepalive with a fake gh that answers from the
# synthetic API responses in tests/fixtures (releases.json, issues-open.json).
source "$(dirname "$0")/lib.sh"
command -v jq >/dev/null || { echo "FAILED: jq is needed for the fake gh (make deps)"; exit 1; }

R="$TMP/repo"
mkdir -p "$R/scripts" "$R/config" "$TMP/bin"
cp "$ROOT/scripts/lib.sh" "$ROOT/scripts/ci.sh" "$ROOT/scripts/check-updates.sh" "$R/scripts/"
cp "$ROOT/config/nas.env.example" "$R/config/"

# Upstream: a local repo with tags of a synthetic series 9.9 (plus look-alikes that must not count).
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
up="$TMP/upstream"
git init -q "$up"
git -C "$up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
for t in v9.9.8 v9.9.9 v9.9.10 v9.99.1 v9.8.50 v9.9.11-rc1; do git -C "$up" tag "$t"; done

# Settings for every run: the synthetic series and upstream, fixed names; nothing from the developer's config.
settings=(KERNEL_SERIES=9.9 KERNEL_GIT_URL="$up" LOCALVERSION=-kirkwood DEB_REVISION=3 KERNEL_TAG=
          NAS_ENV="$TMP/no-nas.env" OUT_DIR="$TMP/out")
cu() { env -i PATH="$PATH" HOME="$HOME" "${settings[@]}" "$R/scripts/check-updates.sh" "$@"; }

# --- version_newer (lib.sh) --------------------------------------------------------
vn() { bash -c 'source "$1/scripts/lib.sh"; version_newer "$2" "$3"' _ "$ROOT" "$@"; }
expect_rc 0 "9.9.10 is newer than 9.9.9" vn 9.9.10 9.9.9
expect_rc 1 "9.9.9 is not newer than 9.9.10" vn 9.9.9 9.9.10
expect_rc 1 "a version is not newer than itself" vn 9.9.10 9.9.10
expect_rc 0 "9.9.1 is newer than 9.9" vn 9.9.1 9.9

# --- check-updates.sh ---------------------------------------------------------------
expect_rc 10 "older version given" cu --against 9.9.9
expect_out "^newest upstream: v9\.9\.10; compared with: 9\.9\.9$" "names both versions"
expect_out "^UPDATE AVAILABLE: v9\.9\.10$" "newest tag of the series in version order, no look-alikes"
expect_rc 0 "same version given" cu --against 9.9.10
expect_out "^up to date$" "says so"
expect_rc 0 "a leading v is accepted" cu --against v9.9.10
expect_rc 0 "newer version given" cu --against 9.9.11
expect_rc 10 "empty version: nothing released yet" cu --against ''
expect_out "compared with: none$" "says none"
expect_rc 1 "not a version" cu --against 9.9.10-1
expect_out "is not a kernel version" "rejects it"
expect_rc 1 "missing version" cu --against
expect_rc 1 "unknown option" cu --newest
expect_rc 10 "a KERNEL_TAG pin does not hide upstream" \
    env -i PATH="$PATH" HOME="$HOME" "${settings[@]}" KERNEL_TAG=v9.9.8 "$R/scripts/check-updates.sh" --against 9.9.9
expect_out "^UPDATE AVAILABLE: v9\.9\.10$" "reports the newest upstream tag, not the pin"

# Local behaviour without an option: newest kernel built in out/.
expect_rc 10 "nothing built" cu
expect_out "^newest upstream: v9\.9\.10; newest built: none$" "says nothing is built"
mkdir -p "$TMP/out/9.9.9-kirkwood"; touch "$TMP/out/9.9.9-kirkwood/linux-image-9.9.9-kirkwood_9.9.9-1_armel.deb"
expect_rc 10 "older build" cu
expect_out "newest built: 9\.9\.9$" "compares with the build"
mkdir -p "$TMP/out/9.9.10-kirkwood"; touch "$TMP/out/9.9.10-kirkwood/linux-image-9.9.10-kirkwood_9.9.10-1_armel.deb"
expect_rc 0 "newest build" cu
rm -rf "$TMP/out"

# --- fake gh -------------------------------------------------------------------------
# Logs every call (one line) to $GH_LOG; answers --jq queries by running jq on a fixture;
# keeps the bodies passed on stdin in $GH_LOG.<create|comment>.
cat > "$TMP/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
jqexpr() { while [ $# -gt 0 ]; do [ "$1" = --jq ] && { echo "$2"; return; }; shift; done; }
case "$1 $2" in
    "repo view") echo "fake-owner/fake-repo" ;;
    "api --paginate") [ -z "${GH_FAIL_API:-}" ] || { echo "HTTP 502" >&2; exit 1; }
                      jq -r "$(jqexpr "$@")" "$GH_RELEASES" ;;
    "api -X") ;;
    "issue list") jq -r "$(jqexpr "$@")" "$GH_ISSUES" ;;
    "issue create") cat > "$GH_LOG.create"; echo "https://github.com/fake-owner/fake-repo/issues/42" ;;
    "issue comment") cat > "$GH_LOG.comment" ;;
    "issue close") [ -z "${GH_FAIL_CLOSE:-}" ] || { echo "HTTP 502" >&2; exit 1; } ;;
    *) echo "fake gh: unexpected call: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$TMP/bin/gh"
echo '[]' > "$TMP/none.json"
GH_ISSUES_FILE="$FIX/issues-open.json"
GH_RELEASES_FILE="$FIX/releases.json"
run_ci() {
    : > "$TMP/gh.log"; rm -f "$TMP/gh.log.create" "$TMP/gh.log.comment"; : > "$TMP/summary.md"
    env -i PATH="$TMP/bin:$PATH" HOME="$HOME" "${settings[@]}" GH_LOG="$TMP/gh.log" \
        GH_RELEASES="$GH_RELEASES_FILE" GH_ISSUES="$GH_ISSUES_FILE" GITHUB_STEP_SUMMARY="$TMP/summary.md" \
        GITHUB_REPOSITORY=fake-owner/fake-repo "$@"
}
uc() { run_ci RUN_URL=https://example.invalid/run/1 "$R/scripts/ci.sh" update-check "$@"; }
gh_called() {   # gh_called <regex> <description>: some gh call in the last run matches
    grep -qE -- "$1" "$TMP/gh.log" || { echo "FAILED: $2 (no gh call /$1/)"; sed 's/^/    /' "$TMP/gh.log"; failures=$((failures + 1)); }
}
gh_not_called() {
    if grep -qE -- "$1" "$TMP/gh.log"; then echo "FAILED: $2 (gh call /$1/)"; sed 's/^/    /' "$TMP/gh.log"; failures=$((failures + 1)); fi
}
no_line() {     # no_line <regex> <description>: the last run's output has no such line
    if grep -qE -- "$1" "$TMP/.cmd-output"; then echo "FAILED: $2"; sed 's/^/    /' "$TMP/.cmd-output"; failures=$((failures + 1)); fi
}

# --- update-check: newer upstream than the newest release, no issue for it yet -------------
expect_rc 0 "update available" uc
expect_out "newest release of fake-owner/fake-repo: v9\.9\.8-2$" "newest published release; drafts, other tags and other series (v9.10.1-1) ignored"
expect_out "release nightly is not v<kernel version>-<DEB_REVISION>; ignored" "warns about a foreign tag"
expect_out "^tag=v9\.9\.10$" "tag output"
expect_out "^issue=42$" "issue output names the opened issue"
gh_called "^issue create --repo fake-owner/fake-repo --title Kernel v9\.9\.10 is available --body-file -$" "opens the issue"
gh_called "^issue close 6 --repo fake-owner/fake-repo --comment Superseded by #42: v9\.9\.10 is available\.$" "closes the older update issue #6"
gh_called "^issue close 3 .*Superseded by #42" "closes the older update issue #3"
gh_not_called "^issue close (4|5|7) " "leaves other issues and a newer update issue alone"
body="$TMP/gh.log.create"
for re in '^Linux \*\*v9\.9\.10\*\* is out\. The newest release of this repository: v9\.9\.8-2\.$' \
          'being built in https://example\.invalid/run/1;' \
          '^   git tag -a v9\.9\.10-3 -m "9\.9\.10-kirkwood, revision 3"$' \
          '^   git push origin v9\.9\.10-3$' \
          '^   gh release download v9\.9\.10-3 -D out/9\.9\.10-kirkwood$' \
          '^   make deploy RELEASE=9\.9\.10-kirkwood$' \
          'https://github\.com/fake-owner/fake-repo/blob/HEAD/docs/procedure\.md#release' \
          'never tags, releases or deploys'; do
    grep -qE -- "$re" "$body" || { echo "FAILED: issue body lacks /$re/"; sed 's/^/    /' "$body"; failures=$((failures + 1)); }
done
grep -q "^Opened issue #42 " "$TMP/summary.md" || { echo "FAILED: job summary lacks the decision"; failures=$((failures + 1)); }

# --- the issue for this version is already open: no duplicate, no build ---------------------
jq '. + [{"number": 41, "state": "OPEN", "title": "Kernel v9.9.10 is available"}, {"number": 44, "state": "OPEN", "title": "Kernel v9.9.10 is available"}]' \
    "$FIX/issues-open.json" > "$TMP/issues-with-current.json"
GH_ISSUES_FILE="$TMP/issues-with-current.json"
expect_rc 0 "daily repeat" uc
expect_out "issue #41 \"Kernel v9\.9\.10 is available\" exists \(open\)" "finds the open issue by its exact title"
expect_out "^tag=v9\.9\.10$" "tag output"
no_line "^issue=" "no issue output, so no build"
gh_not_called "^issue create" "opens no duplicate"
gh_called "^issue close 6 .*Superseded by #41:" "still closes older update issues, pointing to the open one"

# A closed issue with the exact title skips the version: no new issue, no build, and closed
# older update issues are not closed again.
jq '. + [{"number": 45, "state": "CLOSED", "title": "Kernel v9.9.10 is available"}, {"number": 2, "state": "CLOSED", "title": "Kernel v9.9.1 is available"}]' \
    "$FIX/issues-open.json" > "$TMP/issues-closed-current.json"
GH_ISSUES_FILE="$TMP/issues-closed-current.json"
expect_rc 0 "the issue for this version was closed" uc
expect_out "issue #45 \"Kernel v9\.9\.10 is available\" exists \(closed\)" "finds the closed issue"
no_line "^issue=" "no issue output, so no build"
gh_not_called "^issue create" "opens no new issue"
gh_not_called "^issue close 2 " "does not close a closed issue again"
GH_ISSUES_FILE="$FIX/issues-open.json"

# A failing close of a superseded issue never cancels the build.
expect_rc 0 "closing a superseded issue fails" run_ci GH_FAIL_CLOSE=1 RUN_URL=https://example.invalid/run/1 "$R/scripts/ci.sh" update-check
expect_out "^issue=42$" "still names the opened issue"
expect_out "could not close issue #6" "warns"

# --- dry run: decide and render, write nothing -----------------------------------------------
expect_rc 0 "dry run" uc --dry-run
expect_out "dry run: would open issue \"Kernel v9\.9\.10 is available\"" "says what it would open"
expect_out "^   git tag -a v9\.9\.10-3 " "prints the body"
expect_out "dry run: would close issue #6 \(superseded by the new issue\)" "says what it would close"
no_line "^issue=" "no issue output, so no build"
gh_not_called "^issue (create|close|comment)|^api -X" "writes nothing"
grep -q "^## Kernel update check (dry run)$" "$TMP/summary.md" || { echo "FAILED: dry-run summary"; failures=$((failures + 1)); }

expect_rc 0 "dry run pretending an older release" uc --dry-run --pretend-released 9.9.9
expect_out "newest release of fake-owner/fake-repo: v9\.9\.9 \(pretended for this dry run\)$" "uses the pretended release"
expect_out "would open issue \"Kernel v9\.9\.10 is available\"" "renders the issue"
gh_not_called "^api --paginate" "does not need the real release list"
gh_not_called "^issue (create|close|comment)" "writes nothing"
expect_rc 0 "dry run pretending the newest release" uc --dry-run --pretend-released v9.9.10
expect_out "^up to date$" "up to date"
no_line "^tag=" "no tag output"
expect_rc 1 "pretending without a dry run" uc --pretend-released 9.9.9
expect_out "only works with --dry-run" "refuses"
gh_not_called "^issue" "and does nothing"
expect_rc 1 "pretending a non-version" uc --dry-run --pretend-released latest
expect_rc 1 "unknown option" uc --force

# --- other release states ---------------------------------------------------------------------
GH_RELEASES_FILE="$TMP/none.json"
expect_rc 0 "no release yet" uc
expect_out "newest release of fake-owner/fake-repo: none yet$" "says none"
expect_out "^issue=42$" "opens the issue"
grep -q "The newest release of this repository: none yet\.$" "$TMP/gh.log.create" \
    || { echo "FAILED: body does not say there is no release"; failures=$((failures + 1)); }

jq '. + [{"tag_name": "v9.9.10-1", "draft": false, "prerelease": false}]' "$FIX/releases.json" > "$TMP/released.json"
GH_RELEASES_FILE="$TMP/released.json"
expect_rc 0 "newest version released" uc
expect_out "^up to date$" "up to date"
no_line "^(tag|issue)=" "no outputs"
gh_not_called "^issue" "touches no issue"
grep -q "Up to date; nothing to do\.$" "$TMP/summary.md" || { echo "FAILED: up-to-date summary"; failures=$((failures + 1)); }
GH_RELEASES_FILE="$FIX/releases.json"

expect_rc 1 "release list unreadable" run_ci GH_FAIL_API=1 "$R/scripts/ci.sh" update-check
gh_not_called "^issue" "an API failure never looks like 'no release yet'"

expect_rc 0 "repository from gh when GITHUB_REPOSITORY is unset" \
    run_ci GITHUB_REPOSITORY= "$R/scripts/ci.sh" update-check --dry-run
gh_called "^repo view " "asks gh"

# --- update-report ------------------------------------------------------------------------------
ur() { run_ci RUN_URL=https://example.invalid/run/1 BUILD_SUMMARY="${SUMMARY:-}" "$R/scripts/ci.sh" update-report "$@"; }
SUMMARY=$'## Kernel 9.9.10-kirkwood\n| Free | 1 bytes |' expect_rc 0 "successful build" ur 42 v9.9.10 success
gh_called "^issue comment 42 --repo fake-owner/fake-repo --body-file -$" "comments on the issue"
for re in '^The packages for \*\*v9\.9\.10\*\* built and passed' '^## Kernel 9\.9\.10-kirkwood$' '^Run: https://example\.invalid/run/1$'; do
    grep -qE -- "$re" "$TMP/gh.log.comment" || { echo "FAILED: success comment lacks /$re/"; sed 's/^/    /' "$TMP/gh.log.comment"; failures=$((failures + 1)); }
done
expect_rc 0 "failed build without a summary" ur 42 v9.9.10 failure
for re in '\*\*failed\*\*' 'left no summary' '^Run: https://example\.invalid/run/1$'; do
    grep -qE -- "$re" "$TMP/gh.log.comment" || { echo "FAILED: failure comment lacks /$re/"; sed 's/^/    /' "$TMP/gh.log.comment"; failures=$((failures + 1)); }
done
expect_rc 0 "cancelled build" ur 42 v9.9.10 cancelled
grep -q "did not finish (cancelled)" "$TMP/gh.log.comment" || { echo "FAILED: cancelled comment"; failures=$((failures + 1)); }
expect_rc 1 "no issue number" ur x v9.9.10 success
gh_not_called "^issue" "comments nothing"

# --- keepalive ------------------------------------------------------------------------------------
expect_rc 0 "keepalive" run_ci GITHUB_WORKFLOW_REF=fake-owner/fake-repo/.github/workflows/update-check.yml@refs/heads/main \
    "$R/scripts/ci.sh" keepalive
gh_called "^api -X PUT repos/fake-owner/fake-repo/actions/workflows/update-check\.yml/enable$" "enables the running workflow"
expect_rc 1 "keepalive outside Actions" run_ci "$R/scripts/ci.sh" keepalive
expect_out "names no workflow file" "says why"
gh_not_called "^api" "calls nothing"
finish
