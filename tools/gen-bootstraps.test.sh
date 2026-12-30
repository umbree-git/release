#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail=0
check_contains() { case "$2" in *"$3"*) echo "ok: $1";; *) echo "FAIL: $1 — missing '$3'"; fail=1;; esac; }
check_lacks() { case "$2" in *"$3"*) echo "FAIL: $1 — unwanted '$3'"; fail=1;; *) echo "ok: $1";; esac; }
check() { if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAIL: $1 — got '$2' want '$3'"; fail=1; fi; }

FAKE_STAMP="$ROOT/versions/umbree.beta.stamp"
[ ! -e "$FAKE_STAMP" ] || { echo "SKIP-REFUSED: $FAKE_STAMP exists — a beta cycle is open; this suite fabricates that file and will not touch a real one"; exit 1; }
cleanup() {
    rm -f "$FAKE_STAMP" "$ROOT/umbree/beta.install.sh" "$ROOT/umbree/beta.upgrade.sh" "$ROOT/umbree/beta.version.js"
    ( cd "$ROOT" && git checkout -q -- umbree/install.sh umbreed/install.sh umbree/upgrade.sh umbreed/upgrade.sh 2>/dev/null ) || true
}
trap cleanup EXIT

echo "# stable renders"
"$ROOT/tools/gen-bootstraps.sh" >/dev/null || { echo "FAIL: generator exited non-zero"; exit 1; }
for comp in umbree umbreed; do
    for mode in install upgrade; do
        if [ ! -f "$ROOT/$comp/$mode.sh" ]; then
            echo "FAIL: MISSING $comp/$mode.sh"; fail=1
        fi
    done
    check_contains "$comp/install.sh names its mode" "$(cat "$ROOT/$comp/install.sh")" 'MODE="install"'
    check_contains "$comp/upgrade.sh names its mode" "$(cat "$ROOT/$comp/upgrade.sh")" 'MODE="upgrade"'
    check_contains "$comp/upgrade.sh names itself" "$(cat "$ROOT/$comp/upgrade.sh")" 'SELF="upgrade.sh"'
    check_contains "$comp/install.sh refuses an argument" "$(cat "$ROOT/$comp/install.sh")" 'takes no arguments'
    check "$comp: both modes bake the same pubkey" "$(grep '^PUBKEY=' "$ROOT/$comp/upgrade.sh")" "$(grep '^PUBKEY=' "$ROOT/$comp/install.sh")"
    check "$comp: both modes bake the same floor" "$(grep '^MIN_VERSION=' "$ROOT/$comp/upgrade.sh")" "$(grep '^MIN_VERSION=' "$ROOT/$comp/install.sh")"
done
[ "$fail" -eq 0 ] && echo "ok: an install and an upgrade bootstrap per component"
stable="$(cat "$ROOT/umbree/install.sh")"
check_contains "stable bakes CHANNEL=stable" "$stable" 'CHANNEL="stable"'
check_contains "stable bakes the floor from versions/umbree.stamp" "$stable" "MIN_VERSION=\"$(tr -d '[:space:]' < "$ROOT/versions/umbree.stamp")\""
stable_re="$(eval "$(printf '%s\n' "$stable" | sed -n '/^COMP=/,/^MIN_VERSION=/p')"; printf '%s' "$TAG_RE")"
check_contains "stable TAG_RE is the stable shape" "$stable_re" 'umbree/v[0-9]+'
check_lacks "stable TAG_RE has no beta" "$stable_re" "beta"
check_lacks "no twin while no cycle is open" "$(ls "$ROOT/umbree" 2>/dev/null)" "beta.install.sh"

echo "# the twin appears with the beta stamp"
printf 'v0.2.0.beta.2026.09.05.deadbeef\n' > "$FAKE_STAMP"
out="$("$ROOT/tools/gen-bootstraps.sh" 2>&1)" || { echo "FAIL: generator exited non-zero with a beta stamp: $out"; fail=1; }
check_contains "generator wrote the twin" "$out" "wrote $ROOT/umbree/beta.install.sh"
check_contains "generator wrote the upgrade twin" "$out" "wrote $ROOT/umbree/beta.upgrade.sh"
check_contains "upgrade twin names itself beta.upgrade.sh" "$(cat "$ROOT/umbree/beta.upgrade.sh" 2>/dev/null)" 'SELF="beta.upgrade.sh"'
check_contains "upgrade twin bakes CHANNEL=beta" "$(cat "$ROOT/umbree/beta.upgrade.sh" 2>/dev/null)" 'CHANNEL="beta"'
if [ -f "$ROOT/umbree/beta.install.sh" ]; then
    echo "ok: umbree/beta.install.sh exists"
    twin="$(cat "$ROOT/umbree/beta.install.sh")"
    check_contains "twin bakes CHANNEL=beta" "$twin" 'CHANNEL="beta"'
    check_contains "twin names itself beta.install.sh" "$twin" 'SELF="beta.install.sh"'
    check_contains "twin bakes the beta stamp as its floor" "$twin" 'MIN_VERSION="v0.2.0.beta.2026.09.05.deadbeef"'
    check_contains "twin TAG_RE carries the beta infix" "$twin" '\.beta\.[0-9]{4}'
    check_contains "twin bakes the downloads base" "$twin" 'DOWNLOADS_BASE="${UMBREE_DOWNLOADS_BASE-https://'
    check_lacks "twin has no unsubstituted placeholder" "$twin" '@CHANNEL@'
    check_lacks "twin has no unsubstituted floor" "$twin" '@MIN_VERSION@'
else
    echo "FAIL: umbree/beta.install.sh not rendered"; fail=1
fi
check_lacks "umbreed (no stamp) got no twin" "$(ls "$ROOT/umbreed")" "beta.install.sh"
check_lacks "umbreed (no stamp) got no upgrade twin" "$(ls "$ROOT/umbreed")" "beta.upgrade.sh"
stable_again="$(cat "$ROOT/umbree/install.sh")"
[ "$stable_again" = "$stable" ] && echo "ok: the stable render is unchanged by an open cycle" || { echo "FAIL: stable render changed when the twin was rendered"; fail=1; }

echo "# the twin is swept when the stamp goes (beta.version.js with it)"
rm -f "$FAKE_STAMP"
printf 'x\n' > "$ROOT/umbree/beta.version.js"
out="$("$ROOT/tools/gen-bootstraps.sh" 2>&1)" || { echo "FAIL: generator exited non-zero on the sweep: $out"; fail=1; }
check_contains "sweep says what it removed" "$out" "removed stale: beta.install.sh"
check_lacks "twin is gone" "$(ls "$ROOT/umbree")" "beta.install.sh"
check_contains "sweep removes the upgrade twin" "$out" "beta.upgrade.sh"
check_lacks "upgrade twin is gone" "$(ls "$ROOT/umbree")" "beta.upgrade.sh"
check_contains "sweep also removes beta.version.js" "$out" "beta.version.js"
check_lacks "beta.version.js is gone" "$(ls "$ROOT/umbree")" "beta.version.js"

echo "# the manifest is the only source"
outside_minisign() { awk '/^# BEGIN (install-minisign-common|require-minisign)$/ { skip = 1 } !skip { print } /^# END (install-minisign-common|require-minisign)$/ { skip = 0 }' "$1"; }
for gen in "$ROOT"/umbree/install.sh "$ROOT"/umbreed/install.sh "$ROOT"/umbree/upgrade.sh "$ROOT"/umbreed/upgrade.sh; do
    comp="${gen#"$ROOT"/}"
    check_lacks "no github in generated bootstraps: $comp has no api.github.com" "$(cat "$gen")" "api.github.com"
    check_lacks "no github in generated bootstraps: $comp names no release repo" "$(cat "$gen")" "umbree-git/release"
    check_lacks "no github in generated bootstraps: $comp downloads no GitHub release" "$(outside_minisign "$gen" | grep -E 'github\.com/.*/releases')" "github.com"
    check_lacks "no gh-proxy in generated bootstraps: $comp" "$(tr 'A-Z' 'a-z' < "$gen")" "gh-proxy"
    check "no gh-proxy in generated bootstraps: $comp pins the mirror list empty" "$(grep -E '^GH_PROXIES=' "$gen")" 'GH_PROXIES=""'
    check_contains "downloads base baked and https: $comp" "$(cat "$gen")" 'DOWNLOADS_BASE="${UMBREE_DOWNLOADS_BASE-https://'
    check_contains "downloads base baked and https: $comp pins curl to https, redirects too" "$(grep -E '^CURL=' "$gen")" "--proto =https --proto-redir =https --tlsv1.2"
    check "downloads base baked and https: $comp has one curl line" "$(grep -cE '^ *CURL=' "$gen")" "1"
    check_lacks "committed bootstraps carry no test seam: $comp allow-http" "$(cat "$gen")" "UMBREE_TEST_ALLOW_HTTP"
    check_lacks "committed bootstraps carry no test seam: $comp download hook" "$(cat "$gen")" "UMBREE_DL_BASE"
    check_lacks "committed bootstraps carry no test seam: $comp placeholder" "$(cat "$gen")" "@TEST_SEAM@"
    check_lacks "committed bootstraps carry no test seam: $comp has no http curl" "$(cat "$gen")" "--proto =http "
    check_lacks "committed bootstraps carry no test seam: $comp names no test umbreed" "$(cat "$gen")" "UMBREE_TEST_UMBREED_EXEC"
    check_contains "committed bootstraps restart the canonical umbreed: $comp" "$(cat "$gen")" 'UMBREED_EXEC="/usr/local/umbree/bin/umbreed"'
    check_contains "committed bootstraps carry no test seam: $comp pins the hooks off" "$(cat "$gen")" "$(printf 'DL_BASE=""\nGH_PROXIES=""\nALLOW_LOOPBACK_HTTP=0')"
done

echo "# a test build"
W="$(mktemp -d)"
trap 'cleanup; rm -rf "$W"' EXIT
snapshot() { ( cd "$ROOT" && git status --porcelain --untracked-files=all && find . -path ./.git -prune -o -type f -newer "$W/mark" -print ); }
: > "$W/mark"; sleep 1
before="$(snapshot)"
mkdir -p "$W/build"
out="$("$ROOT/tools/gen-bootstraps.sh" --test-build "$W/build" 2>&1)"; rc=$?
check "test build writes only into its dir: exit 0" "$rc" "0"
for comp in umbree umbreed; do
    tb="$W/build/$comp/install.sh"
    if [ -f "$tb" ]; then echo "ok: test build writes only into its dir: $comp rendered"; else echo "FAIL: test build wrote no $tb: $out"; fail=1; continue; fi
    check_contains "test build writes only into its dir: $comp carries the seam" "$(cat "$tb")" "UMBREE_TEST_ALLOW_HTTP"
    check_lacks "test build writes only into its dir: $comp has no placeholder left" "$(cat "$tb")" "@TEST_SEAM@"
    check_contains "test build: $comp/upgrade.sh takes the test umbreed" "$(cat "$W/build/$comp/upgrade.sh" 2>/dev/null)" "UMBREE_TEST_UMBREED_EXEC"
done
check "test build writes only into its dir: the repo is untouched" "$(snapshot)" "$before"

mkdir -p "$ROOT/umbree/tb-inside"
out="$("$ROOT/tools/gen-bootstraps.sh" --test-build "$ROOT/umbree/tb-inside" 2>&1)"; rc=$?
check "test build refuses a dir inside the repo: exit 2" "$rc" "2"
check_contains "test build refuses a dir inside the repo: says why" "$out" "inside the repository"
check "test build refuses a dir inside the repo: wrote nothing there" "$(ls -A "$ROOT/umbree/tb-inside")" ""
rmdir "$ROOT/umbree/tb-inside"
out="$("$ROOT/tools/gen-bootstraps.sh" --test-build "$ROOT" 2>&1)"; rc=$?
check "test build refuses a dir inside the repo: the root itself" "$rc" "2"

ln -s "$ROOT" "$W/link-root"
ln -s "$ROOT/umbreed" "$W/link-sub"
for link in link-root link-sub; do
    out="$("$ROOT/tools/gen-bootstraps.sh" --test-build "$W/$link" 2>&1)"; rc=$?
    check "test build refuses a symlink into the repo: $link exit 2" "$rc" "2"
    check_contains "test build refuses a symlink into the repo: $link says why" "$out" "inside the repository"
done
check "test build refuses a symlink into the repo: the repo is untouched" "$(snapshot)" "$before"

mkdir -p "$W/planted"; ln -s "$ROOT/umbree" "$W/planted/umbree"
out="$("$ROOT/tools/gen-bootstraps.sh" --test-build "$W/planted" 2>&1)"; rc=$?
check "test build writes only into its dir: a planted component symlink is refused" "$rc" "2"
check "test build writes only into its dir: nothing written through it" "$(snapshot)" "$before"
for base in "" "http://downloads.example"; do
    mkdir -p "$W/base"
    out="$(UMBREE_R2_DOWNLOADS_BASE="$base" "$ROOT/tools/gen-bootstraps.sh" --test-build "$W/base" 2>&1)"; rc=$?
    check "downloads base baked and https: '$base' is refused" "$rc" "1"
    check "downloads base baked and https: '$base' renders nothing" "$(ls -A "$W/base")" ""
done
out="$("$ROOT/tools/gen-bootstraps.sh" --test-build "$W/absent" 2>&1)"; rc=$?
check "test build refuses a missing dir" "$rc" "2"
out="$("$ROOT/tools/gen-bootstraps.sh" --test-build 2>&1)"; rc=$?
check "test build without a dir is a usage error" "$rc" "2"
check_contains "…and prints the usage" "$out" "Usage: tools/gen-bootstraps.sh"
out="$("$ROOT/tools/gen-bootstraps.sh" --bogus 2>&1)"; rc=$?
check "an unknown argument is a usage error" "$rc" "2"
out="$("$ROOT/tools/gen-bootstraps.sh" --help 2>/dev/null)"; rc=$?
check "--help exits 0" "$rc" "0"
check_contains "--help prints the usage" "$out" "--test-build <dir>"

echo "# module comments are stripped from the render"
"$ROOT/tools/gen-bootstraps.sh" >/dev/null || { echo "FAIL: generator exited non-zero"; fail=1; }
for comp in umbree umbreed; do
    left="$(awk '/^# BEGIN [a-z0-9-]+$/ { d++; next } /^# END [a-z0-9-]+$/ { d--; next } d > 0 && /^[ \t]*#/ && !/^[ \t]*# shellcheck [^ \t]+=/' "$ROOT/$comp/install.sh")"
    check "no module comment line survives in $comp/install.sh" "$left" ""
    check_contains "…the module's shellcheck directive survives" "$(cat "$ROOT/$comp/install.sh")" '        # shellcheck disable=SC2086
        $CURL'
    check_lacks "…without its prose tail" "$(cat "$ROOT/$comp/install.sh")" 'is a command plus its flags'
    check_contains "…and the splice markers" "$(cat "$ROOT/$comp/install.sh")" "# BEGIN verify-checksum"
done
echo "# a comment after a continued line is refused, not stripped"
FX="$(mktemp -d)"
mkdir -p "$FX/tools/modules" "$FX/versions" "$FX/stub"
cp "$ROOT/tools/gen-bootstraps.sh" "$FX/tools/"
cp "$ROOT/umbree-release.pub" "$FX/"
printf '#!/bin/sh\n@INCLUDE:edge@\n' > "$FX/tools/bootstrap.template.sh"
printf 'v0.1.0.2026.10.09.0a1b2c3d\n' > "$FX/versions/umbree.stamp"; cp "$FX/versions/umbree.stamp" "$FX/versions/umbreed.stamp"
printf '#!/bin/sh\necho umbree\necho umbreed\n' > "$FX/stub/go"; chmod +x "$FX/stub/go"
printf 'set -- a \\\n# gone\necho "n=$#"\n' > "$FX/tools/modules/edge.sh"
out="$(cd "$FX" && PATH="$FX/stub:$PATH" sh tools/gen-bootstraps.sh 2>&1)"; rc=$?
check "a continued line before a stripped comment refuses" "$([ "$rc" -ne 0 ] && echo refused)" "refused"
check_contains "…naming the continuation" "$out" "continuation"
check "…and writes no bootstrap" "$([ -e "$FX/umbree/install.sh" ] && echo written)" ""
printf 'set -- a \\\n  b\n# goes\necho "n=$#"\n' > "$FX/tools/modules/edge.sh"
out="$(cd "$FX" && PATH="$FX/stub:$PATH" sh tools/gen-bootstraps.sh 2>&1)"; rc=$?
check "keep-control: a continued line ended by code renders" "$rc" "0"
check "…with the comment stripped" "$(grep -c '^# goes$' "$FX/umbree/install.sh" 2>/dev/null)" "0"
rm -rf "$FX"

echo "# the bootstrap carries platform-detect v4"
H="$(mktemp -d)"
printf '#!/bin/sh\ncase "$1" in -s) echo Darwin ;; -m) echo "$FAKE_MACHINE" ;; esac\n' > "$H/uname"
printf '#!/bin/sh\necho "$FAKE_SW_VERS"\n' > "$H/sw_vers"
chmod +x "$H/uname" "$H/sw_vers"
ln -s "$(command -v cut)" "$H/cut"
zip_on() {
    { grep '^COMP=' "$1"; sed -n '/^# BEGIN platform-detect$/,/^# END platform-detect$/p' "$1"; grep '^ZIP=' "$1"; echo 'printf "%s" "$ZIP" >&3'; } > "$H/probe.sh"
    FAKE_MACHINE="$2" FAKE_SW_VERS="$3" PATH="$H" /bin/sh -c 'exec 3>&1; fail() { printf "REFUSED: %s" "$*" >&3; exit 1; }; . "$1" >/dev/null 2>&1' _ "$H/probe.sh"
}
for comp in umbree umbreed; do
    check_contains "$comp/install.sh splices platform-detect" "$(cat "$ROOT/$comp/install.sh")" "# BEGIN platform-detect"
    check "$comp on an Intel Mac at 11.7 fetches the legacy zip" "$(zip_on "$ROOT/$comp/install.sh" x86_64 11.7.10)" "$comp-darwin-amd64-legacy.zip"
    check "$comp on an Intel Mac at 12.7 fetches the legacy zip" "$(zip_on "$ROOT/$comp/install.sh" x86_64 12.7.6)" "$comp-darwin-amd64-legacy.zip"
    check "$comp on an Intel Mac at 14.6 fetches the stock zip" "$(zip_on "$ROOT/$comp/install.sh" x86_64 14.6)" "$comp-darwin-amd64.zip"
    check "$comp on Apple Silicon at 14.6 fetches the stock zip" "$(zip_on "$ROOT/$comp/install.sh" arm64 14.6)" "$comp-darwin-arm64.zip"
    check_contains "$comp on Apple Silicon at 11.7 is refused" "$(zip_on "$ROOT/$comp/install.sh" arm64 11.7.10)" "REFUSED: macOS 11 on Apple Silicon is not supported"
    check_contains "$comp on Apple Silicon at 12.7 is refused" "$(zip_on "$ROOT/$comp/install.sh" arm64 12.7.6)" "REFUSED: macOS 12 on Apple Silicon is not supported"
done
rm -rf "$H"

echo "# tree clean"
cleanup
dirty="$(cd "$ROOT" && git status --porcelain -- umbree umbreed versions)"
[ -z "$dirty" ] && echo "ok: tree clean after the suite" || { echo "FAIL: tree dirty after the suite:"; echo "$dirty"; fail=1; }

echo
[ "$fail" -eq 0 ] && echo "ALL OK"
exit "$fail"
