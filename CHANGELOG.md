# Changelog


## v2.1


### macOS 27 support, search your addresses with `hide-view`

**Changes:**

* **macOS 27.x support.**
  On macOS 27.2 the iCloud pane cannot be opened any more (`reveal pane` reports success but stays on General, and the sidebar has no iCloud row), so v2.0 fails there.
  On macOS 27 and later the workflow now opens Hide My Email directly through a System Settings link, then runs the Tahoe sheet steps.
  Sequoia 15.x and Tahoe 26.x keep v2.0's iCloud pane and card navigation unchanged, but v2.1 has not been tested there yet: if it fails on Sequoia or Tahoe, install [v2.0](https://github.com/Klizzy/alfred-hide-my-mail/releases/tag/v2.0) (the last verified release there) and open an [issue](https://github.com/Klizzy/alfred-hide-my-mail/issues) with the diagnosis file.
* **The Hide My Email link is a setting.**
  It lives under Configure Workflow (_Hide My Email link_, variable `hide_my_email_url`), so when a macOS update moves the page, the link can be fixed without a new release.
  A run from the terminal reads the same value.
* **New `hide-view` keyword.**
  `hide-view <query>` opens Hide My Email in System Settings, types the query into the list's search field, and leaves the list open.
  `hide-view` alone only opens the list.
  It asks System Settings to quit first and never forces it, so nothing open there is lost; if it does not quit, the notification asks you to close it.
  Search is verified on macOS 27.2; on Sequoia and Tahoe, if the list has no search field, the workflow opens the list and says so.
  The notification says it searched only after the query is read back from the search field; a field that loses the query fails, and one that cannot be read back is reported as typed but unchecked.
* **One GUI driver.**
  Both keywords run through the same External Script (the mode is passed in the `hide_my_email_mode` variable), so Alfred runs them one at a time and a `hide-view` cannot quit System Settings in the middle of a `hide`.
* **Diagnosis:** reports the running Alfred and its version (Alfred 6 included) instead of reading `/Applications/Alfred 5.app`, adds `--help`, and rejects unknown arguments without overwriting the last diagnosis file.
  The privacy note now mentions the search query.
  A failed write is reported as "No diagnosis file was written" instead of "Diagnosis saved", a carriage return in a title no longer breaks a line of the dump, and System Events errors are shortened in every system language, not only English and German.
* **Script:** `--create <label>`, `--view [query]`, and `--help` for terminal runs; a bare label still creates an address, as in v2.0, and an unquoted label of several words is now one label instead of its first word.
  A label of only spaces is reported as no label instead of starting a run.
* **A missing Accessibility permission is reported up front.**
  Both keywords check it before they touch System Settings or the clipboard.
  Earlier releases waited 10 s and failed with "Timeout waiting for System Settings window", which named the wrong cause.
  Now the notification says which app needs the permission (Alfred, or the terminal app on a terminal run) and where to turn it on, and no diagnosis file is written, since it could not read System Settings anyway.
* **Create:** on Sequoia and Tahoe, a Hide My Email card that appears late still gets all three presses.
  A clipboard that changed to something other than an address now fails with "the clipboard holds no address" instead of "the clipboard did not change", and text with a line break, tab, or a second `@` no longer counts as an address.

The `hide` keyword, its setting, and the bundle ID are unchanged, so an update keeps a custom keyword.


## v2.0


### macOS Tahoe support, honest results, built-in diagnostics

**Changes:**

* **macOS Tahoe 26.x support.**
  Navigation based on [#6](https://github.com/Klizzy/alfred-hide-my-mail/pull/6) by [@coryfklein](https://github.com/coryfklein) (iCloud pane id, `six-pack-card-Hide My Email` tile, `AXPress`, Continue → Copy Address → Done), confirmed by [@kboyington](https://github.com/kboyington) and [@DrBones](https://github.com/DrBones).
  Sheet-index detection and reading the generated address from the sheet based on [#7](https://github.com/Klizzy/alfred-hide-my-mail/pull/7) by [@JosefGvirt](https://github.com/JosefGvirt) (verified on 26.6.2).
* **Sequoia 15.x: position-independent navigation.**
  The Hide My Email card is now found by its `six-pack-card-…` accessibility identifier instead of a fixed position (the iCloud+ grid gained an _Apple Invites_ card in 15.3), the opened sheet is verified before anything is typed, and System Settings is opened directly on the iCloud pane instead of clicking through Apple Account.
* **The notification tells the truth.**
  Success is only reported when a new address really landed on the clipboard; the notification shows the address.
  Failures name the step.
* **Automatic diagnosis on failure.**
  `~/Desktop/hide-my-mail-diagnosis.txt` is written with the System Settings layout at the moment of failure.
  It includes the navigation log of the failed run; the next failure overwrites it.
  The open sheet is listed first, long lists (your saved address labels) are shortened to a few entries plus a count, and an element System Settings could not read shows the error (`? [err -1719: …]`) instead of a bare `?`.
  If System Settings stops responding, the dump stops after 3 timeouts or 60 s instead of waiting minutes.
  The diagnosis's navigation log shows the seconds since the start on every line.
* **Localised button names and card identifiers** (English, German, French, Spanish) with positional fallbacks for buttons; for an unknown language the card is found by the shape of the sheet it opens, and a failure lists the card identifiers seen so they can be added.
* **Robustness:** clean restart of System Settings (a hung instance from a previous run is force-quit and the new one is waited for), waits for the iCloud pane to really be on screen before clicking, a lost press on the Hide My Email card (the grid redraws once on a cold start) is repeated and so is a lost press on "Create New Address" (at most 3 presses, giving up after roughly 10-20 s), most steps bounded by a 10 s timeout, cleanup on every exit path, no stale window references.
* **Project:** scripts live in `src/` as executable `.applescript` files run by Alfred's External Script mode, `package.sh` builds the bundle, `tests/headless.sh` runs in GitHub Actions, `tests/live.sh` for manual smoke tests.

**Removed:** the embedded script copy in `info.plist`; Sonoma 14 support (use v.1.1 or v.1.0).


## v1.2


### macOS Sequoia Support

Fixed the AppleScript GUI automation to work with macOS Sequoia 15.x, which changed the UI element hierarchy in System Settings.

**Changes:**

* Updated the Hide My Mail tile index in the iCloud+ features grid (`UI element 2` → `UI element 5`)
* Updated the Create New Address button index in the Hide My Mail sheet (`UI element 4` → `UI element 5`)

Resolves [#4](https://github.com/Klizzy/alfred-hide-my-mail/issues/4).
Thanks to [@DrBones](https://github.com/DrBones) for identifying the required changes and sharing a working fix.


## v1.1

* The script no longer depends on the system language (the separate German script was removed)
* Fixed issues when starting the workflow


## v1.0

* Initial release with macOS Sonoma 14.1+ support
