#!/usr/bin/env bash
# Helpers for the GitHub Actions workflows (.github/workflows/). They also run locally.
# Usage:
#   scripts/ci.sh settings [<ref_type> <ref_name>]   KEY=value lines for $GITHUB_ENV
#   scripts/ci.sh collect [<tag> <deb_revision>]     check out/<release>/; release= and dir= for $GITHUB_OUTPUT
#   scripts/ci.sh summary [<console_log>]            Markdown job summary of the build
#   scripts/ci.sh publish <tag> <dir>                attach <dir> to the GitHub Release <tag> (gh)
#   scripts/ci.sh update-check [--dry-run] [--pretend-released <version>]
#                                                    newer v<series>.N than the newest GitHub Release?
#                                                    open its issue (gh); tag= and issue= for $GITHUB_OUTPUT
#   scripts/ci.sh update-report <issue> <tag> <result>   comment the build result on the issue (gh)
#   scripts/ci.sh keepalive                          re-enable the running workflow (gh)
# ref_type/ref_name default to GITHUB_REF_TYPE/GITHUB_REF_NAME (set by GitHub Actions).
# settings: BUILD_KERNEL_TAG=v<series>.N (from a workflow input) builds that kernel tag with the
# configured DEB_REVISION, whatever the ref is.
# update-check/update-report read GITHUB_REPOSITORY (else gh's current repository), RUN_URL
# (link to the workflow run), BUILD_SUMMARY (update-report: the build job's summary) and
# GITHUB_STEP_SUMMARY; keepalive reads GITHUB_REPOSITORY and GITHUB_WORKFLOW_REF.
source "$(dirname "$0")/lib.sh"

# base_config: nas when config/base holds the snapshot of the known-good kernel, defconfig when
# there is no snapshot yet. A snapshot without a matching known-good kernel name is an error,
# not a silent defconfig build.
base_config() {
    load_env
    if [[ -n "$KNOWN_GOOD_KERNEL" && -f "$BASE_DIR/config-$KNOWN_GOOD_KERNEL" ]]; then
        [[ -f "$STATE_DIR/lsmod.txt" ]] \
            || die "NAS config snapshot without $STATE_DIR/lsmod.txt; the module check would be skipped (commit nas-state/lsmod.txt)"
        echo nas
    elif compgen -G "$BASE_DIR/config-*" >/dev/null; then
        die "config/base has a config snapshot but none for KNOWN_GOOD_KERNEL='$KNOWN_GOOD_KERNEL' (commit nas-state/known-good-kernel.txt)"
    else
        echo defconfig
    fi
}

# Release tags: v<kernel version>-<DEB_REVISION>, e.g. v6.12.122-1.
RELEASE_TAG_RE='^v(([0-9]+\.[0-9]+)(\.[0-9]+)?)-([0-9]+)$'

# parse_release_tag <tag>: v<kernel version>-<DEB_REVISION>, e.g. v6.12.122-1 -> TAG, DEB_REVISION, KERNEL_SERIES.
parse_release_tag() {
    [[ "$1" =~ $RELEASE_TAG_RE ]] \
        || die "tag '$1' is not v<kernel version>-<DEB_REVISION> (e.g. v6.12.122-1)"
    echo "TAG=v${BASH_REMATCH[1]}"
    echo "DEB_REVISION=${BASH_REMATCH[4]}"
    echo "KERNEL_SERIES=${BASH_REMATCH[2]}"
}

cmd_settings() {
    local ref_type="${1:-${GITHUB_REF_TYPE:-}}" ref_name="${2:-${GITHUB_REF_NAME:-}}" base
    local kernel_tag="${BUILD_KERNEL_TAG:-}"
    base="$(base_config)"
    echo "BASE_CONFIG=$base"
    if [[ -n "$kernel_tag" ]]; then
        [[ "$kernel_tag" =~ ^v(([0-9]+\.[0-9]+)(\.[0-9]+)?)$ ]] \
            || die "BUILD_KERNEL_TAG '$kernel_tag' is not a kernel tag (e.g. v6.12.122)"
        local series="${BASH_REMATCH[2]}"
        load_env
        echo "TAG=$kernel_tag"
        echo "DEB_REVISION=$DEB_REVISION"
        echo "KERNEL_SERIES=$series"
    elif [[ "$ref_type" == tag ]]; then
        parse_release_tag "$ref_name"
    fi
}

# info <file> <key>: value of key= in build-info.txt
info() { sed -n "s/^$2=//p" "$1" | head -n1; }

# check_dir <dir> [<tag> <deb_revision>]: everything a release needs is there and consistent.
check_dir() {
    local dir="$1" tag="${2:-}" rev="${3:-}" f
    for f in "$dir"/linux-image-*_armel.deb "$dir"/linux-headers-*_armel.deb \
             "$dir/SHA256SUMS" "$dir/uImage-check.txt" "$dir/build-info.txt"; do
        [[ -f "$f" ]] || die "missing in $dir: $(basename "$f")"
    done
    if compgen -G "$dir/linux-libc-dev*" >/dev/null; then
        die "$dir contains linux-libc-dev; it must never be shipped (it would replace Debian's)"
    fi
    grep -q '^OK: fits' "$dir/uImage-check.txt" || die "$dir/uImage-check.txt does not say the kernel fits"
    (cd "$dir" && sha256sum --quiet -c SHA256SUMS) || die "checksum mismatch in $dir"
    for f in "$dir"/*.deb; do
        grep -qF "  ./$(basename "$f")" "$dir/SHA256SUMS" || die "$(basename "$f") is not in SHA256SUMS"
    done
    if [[ "$(info "$dir/build-info.txt" base_config)" == nas* ]]; then
        grep -q '^OK: all ' "$dir/module-check.txt" 2>/dev/null \
            || die "$dir/module-check.txt does not say the NAS modules are all available"
    fi
    if [[ -n "$tag" ]]; then
        [[ "$(info "$dir/build-info.txt" tag)" == "$tag" ]] \
            || die "built tag '$(info "$dir/build-info.txt" tag)' is not $tag"
        [[ "$(info "$dir/build-info.txt" package_version)" == "${tag#v}-$rev" ]] \
            || die "package version '$(info "$dir/build-info.txt" package_version)' is not ${tag#v}-$rev"
    fi
}

# built_dirs: out/<release>/ directories that hold a linux-image .deb
built_dirs() { built_releases | sed "s|^|$OUT_DIR/|"; }

cmd_collect() {
    local -a dirs
    mapfile -t dirs < <(built_dirs)
    [[ ${#dirs[@]} -eq 1 ]] || die "expected one built release in $OUT_DIR, found ${#dirs[@]}: ${dirs[*]}"
    check_dir "${dirs[0]}" "$@"
    ok "$(basename "${dirs[0]}") is complete and consistent"
    echo "release=$(basename "${dirs[0]}")"
    echo "dir=${dirs[0]}"
}

# size_rows <uImage-check.txt or console log>: table rows from the last size check in it.
size_rows() {
    local line part
    line="$(grep -E -- '-> uImage [0-9]+ bytes' "$1" | tail -n1)"
    part="$(grep -E '^partition [0-9]+ bytes: ' "$1" | tail -n1)"
    [[ -n "$line" && -n "$part" ]] || return 0
    [[ "$line" =~ uImage\ ([0-9]+)\ bytes ]] && echo "| uImage | ${BASH_REMATCH[1]} bytes |"
    [[ "$part" =~ ^partition\ ([0-9]+)\ bytes:\ ([0-9.]+%)\ used,\ (-?[0-9]+)\ bytes\ free\ \(margin\ required:\ ([0-9]+)\) ]] \
        && echo "| Flash partition | ${BASH_REMATCH[1]} bytes, ${BASH_REMATCH[2]} used |" \
        && echo "| Free | ${BASH_REMATCH[3]} bytes (margin required: ${BASH_REMATCH[4]}) |"
    if grep -q 'TOO BIG' "$1"; then echo "| Size check | **TOO BIG** |"
    elif grep -q '^OK: fits' "$1"; then echo "| Size check | OK: fits |"; fi
}

# module_row <module-check.txt or console log>: table row from the module check in it.
module_row() {
    local okline missing
    okline="$({ grep -E '^OK: all [0-9]+ modules' "$1" || true; } | tail -n1)"
    missing="$(sed -n 's/^MISSING: //p' "$1" | sort -u | paste -sd, - | sed 's/,/, /g')"
    if [[ -n "$missing" ]]; then echo "| Module check | **missing:** $missing |"
    elif [[ -n "$okline" ]]; then echo "| Module check | $okline |"; fi
}

cmd_summary() {
    local console="${1:-}" dir bi base f rows=''
    dir="$(built_dirs | tail -n1)"
    if [[ -z "$dir" ]]; then
        if [[ -n "$console" && -f "$console" ]]; then rows="$(size_rows "$console"; module_row "$console")"; fi
        echo "## Kernel build failed"
        echo
        if [[ -n "$console" && -f "$console" ]] && grep -q 'TOO BIG' "$console"; then
            echo "The kernel does not fit the flash partition; nothing deployable was produced."
            echo "See docs/size-budget.md."
        elif [[ -n "$console" && -f "$console" ]] && grep -q '^MISSING: ' "$console"; then
            echo "Modules loaded on the NAS are missing from this kernel; nothing deployable was produced."
            echo "Fix the config, or list a module that is really gone in config/modules-ignore.list with the reason."
        else
            echo "No packages were produced; see the job log."
        fi
        if [[ -n "$rows" ]]; then
            echo
            echo "| | |"
            echo "|---|---|"
            echo "$rows"
        fi
        return 0
    fi
    bi="$dir/build-info.txt"
    base="$(info "$bi" base_config)"
    [[ "$base" == defconfig* ]] && base="defconfig (upstream mvebu_v5_defconfig + fragments; no NAS config snapshot in config/base yet)"
    echo "## Kernel $(basename "$dir")"
    echo
    echo "| | |"
    echo "|---|---|"
    echo "| Tag | $(info "$bi" tag) |"
    echo "| Package version | $(info "$bi" package_version) |"
    echo "| DEB_REVISION | $(info "$bi" deb_revision) |"
    echo "| Base config | $base |"
    echo "| Fragments | $(info "$bi" fragments) |"
    echo "| Compiler | $(info "$bi" compiler) |"
    size_rows "$dir/uImage-check.txt"
    if [[ -f "$dir/module-check.txt" ]]; then module_row "$dir/module-check.txt"
    else echo "| Module check | skipped (no nas-state/lsmod.txt) |"; fi
    echo
    echo "| File | Bytes |"
    echo "|---|---|"
    for f in "$dir"/*; do echo "| $(basename "$f") | $(stat -c %s "$f") |"; done
}

cmd_publish() {
    local tag="${1:-}" dir="${2:-}" parsed notes
    [[ -n "$tag" && -d "$dir" ]] || die "usage: ci.sh publish <tag> <dir>"
    parsed="$(parse_release_tag "$tag")"
    check_dir "$dir" "$(sed -n 's/^TAG=//p' <<<"$parsed")" "$(sed -n 's/^DEB_REVISION=//p' <<<"$parsed")"
    need_cmds gh
    notes="$(mktemp)"
    {
        echo "Kernel $(info "$dir/build-info.txt" release) for the QNAP TS-219P+ (Debian trixie, armel)."
        echo "Install and flash with \`make deploy\` (docs/procedure.md); verify with \`sha256sum -c SHA256SUMS\`."
        echo
        echo '```'
        cat "$dir/build-info.txt"
        echo
        cat "$dir/uImage-check.txt"
        echo '```'
    } > "$notes"
    local -a files=("$dir"/*)
    if gh release view "$tag" >/dev/null 2>&1; then
        log "release $tag exists; replacing its files"
        gh release upload "$tag" "${files[@]}" --clobber
        gh release edit "$tag" --notes-file "$notes"
    else
        log "creating release $tag"
        gh release create "$tag" "${files[@]}" --verify-tag --title "$tag" --notes-file "$notes"
    fi
    rm -f "$notes"
    ok "release $tag has $(basename "$dir")"
}

# --- update detection (.github/workflows/update-check.yml) ---------------------------------

# Title of the issue the update check opens for a kernel tag; one issue (any state) per title.
update_title() { printf 'Kernel %s is available\n' "$1"; }
UPDATE_TITLE_RE='^Kernel v([0-9]+\.[0-9]+(\.[0-9]+)?) is available$'

# gh_repo: owner/name of the repository (GITHUB_REPOSITORY in Actions, else gh's current one).
gh_repo() {
    if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then echo "$GITHUB_REPOSITORY"; return; fi
    gh repo view --json nameWithOwner --jq .nameWithOwner
}

# newest_release <repo>: "<kernel version> <tag>" of the newest published (not draft) GitHub
# Release of KERNEL_SERIES whose tag is v<kernel version>-<DEB_REVISION>; nothing when there is none. Fails when
# the API call fails: an unreadable release list must never look like "no release yet".
newest_release() {
    local tags tag
    load_env
    # Explicit: errexit does not reach into the $(...) this function runs in.
    tags="$(gh api --paginate "repos/$1/releases" --jq '.[] | select(.draft | not) | .tag_name')" \
        || die "cannot read the releases of $1"
    while IFS= read -r tag; do
        [[ -n "$tag" ]] || continue
        if [[ "$tag" =~ $RELEASE_TAG_RE ]]; then
            if [[ "${BASH_REMATCH[2]}" == "$KERNEL_SERIES" ]]; then printf '%s %s\n' "${BASH_REMATCH[1]}" "$tag"; fi
        else warn "release $tag is not v<kernel version>-<DEB_REVISION>; ignored"; fi
    done <<<"$tags" | sort -V | tail -n1
}

# update_issue_body <repo> <tag> <newest release> <run url>: Markdown body of the update issue.
update_issue_body() {
    local repo="$1" tag="$2" released="$3" run="$4" ver rel rtag docs
    load_env
    ver="${tag#v}"; rel="$ver$LOCALVERSION"; rtag="$tag-$DEB_REVISION"
    docs="${GITHUB_SERVER_URL:-https://github.com}/$repo/blob/HEAD/docs"
    echo "Linux **$tag** is out. The newest release of this repository: $released."
    echo
    echo "Opened by the scheduled update check ([procedure, section G]($docs/procedure.md#g-update-detection-github-actions))."
    echo "It never tags, releases or deploys: every step below is manual."
    if [[ -n "$run" ]]; then
        echo
        echo "The packages for $tag are being built in $run; the result follows as a comment."
    fi
    cat <<EOF

## Next steps

1. Wait for the build comment: the uImage must fit the flash partition (\`OK: fits\`) and the
   module check must pass. If not, fix that on \`main\` first ([size budget]($docs/size-budget.md)).
2. Release ([procedure, section F, Release]($docs/procedure.md#release)): from \`main\` with green CI,
   \`\`\`bash
   git tag -a $rtag -m "$rel, revision $DEB_REVISION"
   git push origin $rtag
   \`\`\`
   The release appears when the CI run of the tag is green.
3. Install on the NAS ([procedure, sections B and F]($docs/procedure.md#b-every-update)):
   \`\`\`bash
   gh release download $rtag -D out/$rel
   (cd out/$rel && sha256sum -c SHA256SUMS)
   make deploy RELEASE=$rel
   ssh root@<nas> reboot
   scripts/verify.sh --wait
   \`\`\`
4. Record the result in \`docs/kernel-history.md\`, then close this issue.

Closing this issue, with or without a release, skips $tag: the check does not open it again.
A newer $KERNEL_SERIES.y release closes this issue (if still open) and opens one for that version.
EOF
}

cmd_update_check() {
    local dry='' pretend='' existing='' est='' st='' repo newest released label out rc=0 tag title issues n t url pointer body
    local -a older=()
    local summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run) dry=1 ;;
            --pretend-released) [[ $# -ge 2 ]] || die "--pretend-released needs a kernel version"
                                pretend="${2#v}"; shift ;;
            *) die "usage: ci.sh update-check [--dry-run] [--pretend-released <version>]" ;;
        esac
        shift
    done
    if [[ -n "$pretend" ]]; then
        [[ -n "$dry" ]] || die "--pretend-released only works with --dry-run"
        [[ "$pretend" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "'$pretend' is not a kernel version (e.g. 6.12.100)"
    fi
    need_cmds gh
    repo="$(gh_repo)"
    if [[ -n "$pretend" ]]; then
        released="$pretend"; label="v$pretend (pretended for this dry run)"
    else
        newest="$(newest_release "$repo")"
        released="${newest%% *}"; label="${newest#* }"
        [[ -n "$newest" ]] || label="none yet"
    fi
    log "newest release of $repo: $label"
    out="$("$REPO_ROOT/scripts/check-updates.sh" --against "$released")" || rc=$?
    printf '%s\n' "$out" >&2
    {
        echo "## Kernel update check${dry:+ (dry run)}"
        echo
        echo "Newest upstream: $(sed -n 's/^newest upstream: \([^;]*\);.*/\1/p' <<<"$out"). Newest release: $label."
        echo
    } >> "$summary"
    if [[ $rc -eq 0 ]]; then
        ok "up to date; nothing to do"
        echo "Up to date; nothing to do." >> "$summary"
        return 0
    fi
    [[ $rc -eq 10 ]] || die "check-updates.sh failed (exit $rc)"
    tag="$(sed -n 's/^UPDATE AVAILABLE: //p' <<<"$out")"
    [[ "$tag" =~ ^v[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "unexpected check-updates.sh output: $out"
    echo "tag=$tag"
    title="$(update_title "$tag")"

    # Update issues in any state: the one for this tag (exact title; a closed one counts, it skips
    # the version) and the open older ones it supersedes.
    issues="$(gh issue list --repo "$repo" --state all --limit 1000 --json number,state,title \
        --jq '.[] | "\(.number)\t\(.state)\t\(.title)"')"
    while IFS=$'\t' read -r n st t; do
        [[ -n "$n" ]] || continue
        if [[ "$t" == "$title" ]]; then
            if [[ -z "$existing" || "$n" -lt "$existing" ]]; then existing="$n"; est="${st,,}"; fi
        elif [[ "$st" == OPEN && "$t" =~ $UPDATE_TITLE_RE ]] && version_newer "${tag#v}" "${BASH_REMATCH[1]}"; then
            older+=("$n")
        fi
    done <<<"$issues"

    if [[ -n "$existing" ]]; then
        ok "issue #$existing \"$title\" exists ($est); nothing to open or build"
        echo "Issue #$existing \"$title\" exists ($est); nothing to open or build." >> "$summary"
        pointer="#$existing"
    else
        body="$(update_issue_body "$repo" "$tag" "$label" "${RUN_URL:-}")"
        if [[ -n "$dry" ]]; then
            log "dry run: would open issue \"$title\" in $repo with this body:"
            printf -- '-----\n%s\n-----\n' "$body" >&2
            { echo "Dry run: would open issue \"$title\":"; echo; printf '%s\n' "$body"; } >> "$summary"
            pointer="the new issue"
        else
            url="$(gh issue create --repo "$repo" --title "$title" --body-file - <<<"$body")"
            n="${url##*/}"
            [[ "$n" =~ ^[0-9]+$ ]] || die "gh issue create did not return an issue URL: $url"
            ok "opened issue #$n: $url"
            echo "Opened issue #$n \"$title\": $url" >> "$summary"
            echo "issue=$n"
            pointer="#$n"
        fi
    fi
    for n in "${older[@]}"; do
        if [[ -n "$dry" ]]; then
            log "dry run: would close issue #$n (superseded by $pointer)"
            echo "Dry run: would close issue #$n (superseded by $pointer)." >> "$summary"
        else
            if gh issue close "$n" --repo "$repo" --comment "Superseded by $pointer: $tag is available." >/dev/null; then
                ok "closed issue #$n (superseded by $pointer)"
                echo "Closed issue #$n (superseded by $pointer)." >> "$summary"
            else
                warn "could not close issue #$n; close it by hand"
                echo "Could not close issue #$n (superseded by $pointer); close it by hand." >> "$summary"
            fi
        fi
    done
}

cmd_update_report() {
    local issue="${1:-}" tag="${2:-}" result="${3:-}" repo body
    [[ "$issue" =~ ^[0-9]+$ && -n "$tag" && -n "$result" ]] || die "usage: ci.sh update-report <issue> <tag> <result>"
    need_cmds gh
    repo="$(gh_repo)"
    body="$(
        case "$result" in
            success) echo "The packages for **$tag** built and passed the flash size and module checks." ;;
            failure) echo "The build of **$tag** **failed**; nothing deployable was produced. Fix the cause on \`main\` before tagging; the push build of \`main\` checks the fix. \"Re-run failed jobs\" only helps for a transient failure (runner or network): it rebuilds the same commit." ;;
            *)       echo "The build of **$tag** did not finish ($result). If the cause was transient (runner or network), \"Re-run failed jobs\" in the run builds it again." ;;
        esac
        echo
        if [[ -n "${BUILD_SUMMARY:-}" ]]; then printf '%s\n' "$BUILD_SUMMARY"
        else echo "The build left no summary; see the run."; fi
        echo
        echo "Run: ${RUN_URL:-(unknown)}"
    )"
    gh issue comment "$issue" --repo "$repo" --body-file - <<<"$body" >/dev/null
    ok "reported the build of $tag ($result) on issue #$issue"
}

# keepalive: re-enable the workflow this job runs in. GitHub disables a public repository's
# scheduled workflows after 60 days without repository activity; enabling it again through
# the API on every run keeps the schedule from stopping silently (docs/procedure.md, section G).
cmd_keepalive() {
    local file="${GITHUB_WORKFLOW_REF:-}" repo
    file="${file%%@*}"; file="${file##*/}"
    [[ "$file" =~ ^[A-Za-z0-9._-]+\.ya?ml$ ]] || die "GITHUB_WORKFLOW_REF='${GITHUB_WORKFLOW_REF:-}' names no workflow file"
    need_cmds gh
    repo="$(gh_repo)"
    gh api -X PUT "repos/$repo/actions/workflows/$file/enable" >/dev/null
    ok "workflow $file is enabled"
}

case "${1:-}" in
    settings) shift; cmd_settings "$@" ;;
    collect)  shift; cmd_collect "$@" ;;
    summary)  shift; cmd_summary "$@" ;;
    publish)  shift; cmd_publish "$@" ;;
    update-check)  shift; cmd_update_check "$@" ;;
    update-report) shift; cmd_update_report "$@" ;;
    keepalive)     shift; cmd_keepalive "$@" ;;
    *) die "usage: ci.sh settings|collect|summary|publish|update-check|update-report|keepalive ... (see the header of $0)" ;;
esac
