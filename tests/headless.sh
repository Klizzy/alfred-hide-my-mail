#!/usr/bin/env bash
# Headless checks — safe to run anywhere (no GUI, no iCloud, no Accessibility). Runs locally and in CI.
set -euo pipefail
cd "$(dirname "$0")/.."
# A shell started from Alfred can inherit these; the tests set them per case where they matter.
unset hide_my_email_mode hide_my_email_url

fail() { echo "FAIL: $*" >&2; exit 1; }
ok()   { echo "ok   $*"; }

# Runs a test file whose last line is "<WORD> PASS (…)". Prints everything except the PASS lines, so a failure shows
# its expected/actual detail and a pass shows only the count.
suite() {
  local name="$1"; shift
  local out
  out=$("$@" 2>&1) || { echo "$out" | sed 's/^/     /'; fail "$name did not run to the end"; }
  grep -v '^PASS ' <<<"$out" | sed 's/^/     /'
  tail -1 <<<"$out" | grep -qE '^[A-Z]+ PASS ' || fail "$name"
  ok "$name"
}

v_plist=$(plutil -extract version raw info.plist)

plutil -lint info.plist >/dev/null || fail "info.plist does not lint"
ok "info.plist lints"

for f in src/hide-my-mail.applescript src/diagnose.applescript; do
  [ -f "$f" ] || fail "$f missing"
  head -1 "$f" | grep -q '^#!/usr/bin/osascript$' || fail "$f: first line must be #!/usr/bin/osascript"
  [ -x "$f" ] || fail "$f is not executable"
  osacompile -o /dev/null "$f" || fail "$f does not compile"
  ok "$f: shebang, executable, compiles"
done

# Terminology guard: an identifier that collides with System Events terminology (e.g. a parameter named
# `container`) compiles fine but resolves to the application's term at runtime. osacompile→osadecompile
# round-trips the source through the compiler's terminology, so a collision shows up as the raw term.
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
for f in src/hide-my-mail.applescript src/diagnose.applescript; do
  scpt="$tmpdir/$(basename "$f" .applescript).scpt"
  osacompile -o "$scpt" "$f" || fail "$f does not compile to $scpt"
  if osadecompile "$scpt" | grep -qE ' of container|container of '; then
    fail "$f: identifier resolves to System Events' 'container' terminology — rename it (e.g. axContainer)"
  fi
  ok "$f: no System Events terminology collision after compile/decompile round-trip"
done

# Every class name the diagnosis prints must be a System Events element class, or an address copied from the file
# would not compile (System Events has no `cell`, hence no AXCell entry). Compile one reference per class, then
# check each survives a decompile unchanged (a near miss such as `sheets` compiles, but as `sheet`).
classes=$(sed -n '/^on roleToClass/,/^end roleToClass/p' src/diagnose.applescript | grep -oE 'return "[^"]+"' | sed -E 's/return "(.*)"/\1/')
n_classes=$(wc -l <<<"$classes" | tr -d ' ')
[ "$n_classes" -ge 20 ] || fail "roleToClass: found only $n_classes class names in diagnose.applescript"
{
  printf 'on probe()\n\ttell application "System Events" to tell application process "System Settings"\n'
  while IFS= read -r c; do printf '\t\tget %s 1 of window 1\n' "$c"; done <<<"$classes"
  printf '\tend tell\nend probe\n'
} > "$tmpdir/classes.applescript"
osacompile -o "$tmpdir/classes.scpt" "$tmpdir/classes.applescript" || fail "roleToClass: a class name is not System Events terminology"
decompiled=$(osadecompile "$tmpdir/classes.scpt")
while IFS= read -r c; do
  grep -qF "get $c 1 of window 1" <<<"$decompiled" || fail "roleToClass: '$c' compiles to a different class"
done <<<"$classes"
ok "roleToClass: all $n_classes class names compile as System Events element classes"
rm -rf "$tmpdir"
trap - EXIT

# Apple's German card id contains U+2011 NON-BREAKING HYPHEN. An editor that normalises it breaks the match silently.
grep -q $'six-pack-card-E\xe2\x80\x91Mail-Adresse verbergen' src/hide-my-mail.applescript || fail "hide-my-mail.applescript: German Hide My Email card id lost its U+2011 hyphen"
ok "German Hide My Email card id keeps U+2011"

# hide-diagnose was removed: it drove System Settings in parallel with hide (Alfred serialises per Run Script only).
if grep -n 'hide-diagnose' README.md info.plist src/*.applescript; then fail "hide-diagnose is still mentioned"; fi
ok "no hide-diagnose leftovers"

# The tile index drifted twice (2 → 5 → 6). Cards are selected by AXIdentifier; no bare positional click may return.
for f in src/hide-my-mail.applescript src/diagnose.applescript; do
  if grep -nE 'click UI element [0-9]+$' "$f"; then fail "$f: positional grid click found — use pressHideMyEmailTile"; fi
done
ok "no positional grid clicks"

! grep -q "entire contents" src/diagnose.applescript || fail "diagnose.applescript uses 'entire contents' (unbounded, stalled 5 s per probe) — use batched per-parent reads"
ok "no 'entire contents' in diagnose.applescript"

out=$(osascript src/hide-my-mail.applescript --selftest)
echo "$out" | sed 's/^/     /'
echo "$out" | tail -1 | grep -q '^SELFTEST PASS' || fail "hide-my-mail self-test"
ok "hide-my-mail self-test"

out=$(osascript src/diagnose.applescript --selftest)
echo "$out" | sed 's/^/     /'
echo "$out" | tail -1 | grep -q '^SELFTEST PASS' || fail "diagnose self-test"
ok "diagnose self-test"

# Flow tests: the orchestration the self-tests cannot reach, with the GUI, clipboard, and Desktop faked.
suite "hide-my-mail flow tests" osascript tests/hide-my-mail.test.applescript "$PWD"
suite "diagnose flow tests" osascript tests/diagnose.test.applescript "$PWD"

no_label="Failed: no label given. Type a label after the keyword, for example: hide newsletter"
[ "$(osascript src/hide-my-mail.applescript --version)" = "$v_plist" ] || fail "--version is not info.plist's $v_plist"
[ "$(osascript src/hide-my-mail.applescript)" = "$no_label" ] || fail "no-argument message changed"
[ "$(osascript src/hide-my-mail.applescript --create)" = "$no_label" ] || fail "--create without a label: message changed"
# From Alfred (hide keyword) with an empty query: pins the no-label message. This check passes even if the script
# ignores hide_my_email_mode, because an empty label gives the same message either way. The parseArgs self-test
# checks cover the mode logic; no headless check covers the line in `on run` that reads the variable.
[ "$(hide_my_email_mode=create osascript src/hide-my-mail.applescript '')" = "$no_label" ] || fail "hide with an empty query: message changed"
osascript src/hide-my-mail.applescript --help | grep -q -- '--view' || fail "--help does not describe --view"
ok "CLI contract (--version, --help, no-label message from the terminal and from Alfred)"

osascript src/diagnose.applescript --help | grep -q -- '--capture' || fail "diagnose --help does not describe --capture"
if osascript src/diagnose.applescript --bogus >/dev/null 2>&1; then fail "diagnose accepted an unknown argument"; fi
ok "diagnose CLI contract (--help, unknown arguments rejected before the dump)"

python3 tests/check_info_plist.py || fail "info.plist structure"
out=$(python3 tests/test_check_info_plist.py 2>&1) || { echo "$out" | sed 's/^/     /'; fail "check_info_plist.py tests"; }
ok "check_info_plist.py flags each way of breaking info.plist ($(grep -oE '^Ran [0-9]+ tests' <<<"$out"))"

v_changelog=$(grep -m1 -E '^## v' CHANGELOG.md | sed 's/^## v//')
[ "$v_plist" = "$v_changelog" ] || fail "version mismatch: info.plist=$v_plist CHANGELOG=$v_changelog"
ok "version $v_plist consistent between info.plist and CHANGELOG"

./package.sh >/dev/null
# Read the listing once: `zipinfo | grep -q` under pipefail fails when grep exits early and zipinfo gets SIGPIPE.
bundle_list=$(zipinfo -1 HideMyMail.alfredworkflow)
bundle_long=$(zipinfo HideMyMail.alfredworkflow)
for want in info.plist icon.png alfred-command.png src/hide-my-mail.applescript src/diagnose.applescript; do
  grep -qx "$want" <<<"$bundle_list" || fail "bundle missing $want"
done
[ "$(wc -l <<<"$bundle_list" | tr -d ' ')" = "5" ] || fail "bundle has unexpected extra files: $(tr '\n' ' ' <<<"$bundle_list")"
[ "$(grep -cE '^-rwx.*src/.*\.applescript$' <<<"$bundle_long")" = "2" ] || fail "bundled scripts lost their executable bit"
ok "bundle: exactly the 5 expected files, scripts executable"

# Run what ships: unzip the bundle into a folder shaped like Alfred's (its path has spaces; this one also has an
# apostrophe) and self-test it there, so the scripts find info.plist and each other from the bundle's own layout.
bundle_dir=$(mktemp -d)
trap 'rm -rf "$bundle_dir"' EXIT
wf="$bundle_dir/Application Support/Alfred/Alfred.alfredpreferences/workflows/user.workflow.TEST it's"
mkdir -p "$wf"
unzip -q HideMyMail.alfredworkflow -d "$wf"
while IFS= read -r f; do cmp -s "$f" "$wf/$f" || fail "bundle: $f differs from the source"; done <<<"$bundle_list"
[ -x "$wf/src/hide-my-mail.applescript" ] && [ -x "$wf/src/diagnose.applescript" ] || fail "unzipped scripts are not executable"
for s in hide-my-mail diagnose; do
  out=$(osascript "$wf/src/$s.applescript" --selftest)
  tail -1 <<<"$out" | grep -q '^SELFTEST PASS' || { grep -v '^PASS ' <<<"$out" | sed 's/^/     /'; fail "$s self-test from the unzipped bundle"; }
done
[ "$(osascript "$wf/src/hide-my-mail.applescript" --version)" = "$v_plist" ] || fail "unzipped --version"
rm -rf "$bundle_dir"
trap - EXIT
ok "bundle runs: unzipped into a path with spaces, files match the sources, both self-tests pass there"

git check-ignore -q hide-my-mail-diagnosis.txt || fail "hide-my-mail-diagnosis*.txt must be gitignored (maintainer copies dumps into the repo root)"
ok "diagnosis dumps are gitignored"

echo "ALL HEADLESS CHECKS PASSED"
