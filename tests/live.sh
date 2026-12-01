#!/usr/bin/env bash
# LIVE smoke test — maintainer / volunteer testers only. Never run in CI or from an automation agent.
# Needs: a Mac signed into iCloud+ and Accessibility granted to your terminal app.
# It creates ONE real Hide My Email address labelled "hmm-live-<timestamp>", then searches for it with --view twice:
# the second run starts with System Settings still open on the first one's search, as when hide-view is used again.
# Both leave System Settings open on that search. Delete the address afterwards in
# System Settings → Apple Account → iCloud → Hide My Email.
set -uo pipefail
cd "$(dirname "$0")/.."

label="hmm-live-$(date +%Y%m%d-%H%M%S)"
before=$(pbpaste 2>/dev/null || true)

echo "=== Hide My Mail live test ==="
echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), locale $(defaults read -g AppleLocale 2>/dev/null), script v$(osascript src/hide-my-mail.applescript --version)"
echo "label: $label"
start=$(date +%s)
out=$(osascript src/hide-my-mail.applescript "$label" 2>&1); rc=$?
echo "took $(( $(date +%s) - start ))s, osascript exit $rc"
echo "output: $out"
after=$(pbpaste 2>/dev/null || true)

if [[ "$out" == Created* && "$after" == *@* && "$after" != "$before" && "$out" != "Created $after and copied it to your clipboard." ]]; then
  echo "LIVE FAIL (create): the notification does not name the address on the clipboard ($after). Delete the '$label' address in System Settings."
elif [[ "$out" == Created* && "$after" == *@* && "$after" != "$before" ]]; then
  echo "LIVE PASS (create) — clipboard now: $after"
  # View: search for the address just created, twice. Creates nothing; leaves System Settings open on the search.
  for run in view "repeat view"; do
    start=$(date +%s)
    vout=$(osascript src/hide-my-mail.applescript --view "$label" 2>&1); vrc=$?
    echo "$run took $(( $(date +%s) - start ))s, osascript exit $vrc"
    echo "$run output: $vout"
    if [[ "$vout" == "Opened Hide My Email, but found no search field"* ]]; then
      # Sequoia and Tahoe: the list opened, but nothing was searched, so this is not a pass.
      echo "LIVE PARTIAL ($run): no search field, so nothing was searched. Delete the '$label' address in System Settings."
      exit 1
    fi
    if [[ "$vout" == "Opened Hide My Email and typed"* ]]; then
      # The query was typed, but the field could not be read back, so the search is unconfirmed: not a pass.
      echo "LIVE PARTIAL ($run): typed, but the search field could not be read back. Delete the '$label' address in System Settings."
      exit 1
    fi
    [[ "$vout" == "Opened Hide My Email and searched for"* ]] || break
    echo "LIVE PASS ($run)"
    if [ "$run" = "repeat view" ]; then
      echo "Check that System Settings lists '$label', then delete that address there."
      exit 0
    fi
  done
  echo "LIVE FAIL ($run) - delete the '$label' address in System Settings."
else
  echo "LIVE FAIL (create)"
fi
if [ -f "$HOME/Desktop/hide-my-mail-diagnosis.txt" ]; then
  echo "diagnosis written: ~/Desktop/hide-my-mail-diagnosis.txt ($(wc -l < "$HOME/Desktop/hide-my-mail-diagnosis.txt" | tr -d ' ') lines) — attach it to the issue"
fi
exit 1
