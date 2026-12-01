# alfred-hide-my-mail

![Download Count](https://img.shields.io/github/downloads/klizzy/alfred-hide-my-mail/total?label=Downloads&style=plastic)
![Last Release](https://img.shields.io/github/v/release/klizzy/alfred-hide-my-mail?label=Latest%20Release&style=plastic)

<p align="center">
  <img src=".assets/hide-my-mail.png" alt="Hide My Mail Logo" width="200">
</p>


### 🎩 Create an iCloud Hide My Email address with your own label from Alfred, and get it copied to your clipboard. Or open the addresses you have and search them.


## Showcase

> The whole process takes a few seconds.

<p align="center">
  <img src=".assets/alfred-command.png" alt="The hide keyword in Alfred" width="623">
  <img src=".assets/complete-workflow.gif" alt="The complete workflow running in System Settings" width="803">
</p>


## Installation

1. Download the latest `.alfredworkflow` file from the [releases page](https://github.com/Klizzy/alfred-hide-my-mail/releases).
2. Double-click the downloaded file to import it into Alfred.


## Usage

1. Open Alfred (default shortcut: `Option + Space`).
2. Type `hide` followed by a label for the new address, for example `hide newsletter`.
3. Press `Enter`.
4. When the notification shows the new address, press `Cmd + V` to paste it.

The workflow opens System Settings, creates the address with your label, copies it to your clipboard, and closes System Settings again.
If System Settings is already open, the workflow closes it first.


### Find an address you already have

Type `hide-view` followed by part of its label or address, for example `hide-view newsletter`, and press `Enter`.
The workflow opens Hide My Email in System Settings, types your text into the list's search field, and leaves the list open.
Type `hide-view` alone to only open the list.

If System Settings is already open, `hide-view` asks it to quit first and never forces it, so nothing you have open there is lost.
If it does not quit (for example, because a dialog is waiting), the notification asks you to close it yourself.

Search is verified on macOS 27.
On Sequoia and Tahoe, if the list has no search field, the workflow opens the list and tells you so.


## Requirements

1. Alfred 5.1 or later
2. Active [iCloud+](https://support.apple.com/guide/icloud/mm9d9012c9e8/icloud) subscription
3. Accessibility permission for Alfred (System Settings → Privacy & Security → Accessibility; see [Troubleshooting](#troubleshooting))
4. macOS:

| macOS        | Supported                | Workflow release                                                                                                                                       |
| ------------ | ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| macOS 27.x   | ✅                       | v2.1 (latest)                                                                                                                                          |
| Tahoe 26.x   | ⚠️ v2.1 not yet verified | [v2.0](https://github.com/Klizzy/alfred-hide-my-mail/releases/tag/v2.0) (last verified) or v2.1 (latest)                                               |
| Sequoia 15.x | ⚠️ v2.1 not yet verified | [v2.0](https://github.com/Klizzy/alfred-hide-my-mail/releases/tag/v2.0) (last verified) or v2.1 (latest)                                               |
| Sonoma 14.x  | ❌                       | [v.1.1](https://github.com/Klizzy/alfred-hide-my-mail/releases/tag/v.1.1) or [v.1.0](https://github.com/Klizzy/alfred-hide-my-mail/releases/tag/v.1.0) |

v2.1 is verified on macOS 27.
On Sequoia and Tahoe, v2.1 keeps the v2.0 navigation path, but it has not been tested there yet.
If v2.1 fails on Sequoia or Tahoe, install [v2.0](https://github.com/Klizzy/alfred-hide-my-mail/releases/tag/v2.0) and open a [GitHub issue](https://github.com/Klizzy/alfred-hide-my-mail/issues) with the diagnosis file (see [Diagnostics](#diagnostics)).

Sonoma is not supported from v1.2 on (v1.2 switched to Sequoia's layout), so use one of the older releases there.

The workflow detects your macOS version and uses the matching navigation path: on macOS 27 and later it opens Hide My Email through a System Settings link, and on Sequoia and Tahoe it goes through the iCloud pane.
Button labels are recognised in English, German, French and Spanish.


## Configuration

To change these settings, open Alfred Preferences, go to `Workflows`, select `Hide My Mail`, and click `Configure Workflow`.

| Setting            | Default     | What it does                                                                                                       |
| ------------------ | ----------- | ------------------------------------------------------------------------------------------------------------------ |
| Create keyword     | `hide`      | Creates an address with the label you type after it.                                                               |
| View keyword       | `hide-view` | Opens your addresses and searches them for the text you type after it.                                             |
| Hide My Email link | (a link)    | macOS 27 and later: the System Settings link that opens Hide My Email. Update it if a macOS update moves the page. |


## Diagnostics

The notification always tells you what really happened: `Created <address> and copied it to your clipboard.`, `Opened Hide My Email …` for `hide-view`, or `Failed: <step> …`.

**When it fails, a diagnosis file is written automatically** to `~/Desktop/hide-my-mail-diagnosis.txt` with the System Settings layout at the moment of failure.
Attach it to a [GitHub issue](https://github.com/Klizzy/alfred-hide-my-mail/issues).
It contains the UI structure and your macOS/locale/Alfred versions.
Long lists such as your saved address labels are shortened to a handful of entries, but the address shown in an open sheet and a `hide-view` search query are included - check the file before posting.
Writing it takes a few seconds; if System Settings stopped responding it gives up after about a minute and says so in the file.

The file is overwritten by the next failure, so nothing piles up on your Desktop.
Nothing is logged when a run succeeds.


## Why?

Some websites do not offer the iCloud+ Hide My Email suggestion in their email field, so you have to create the address yourself in System Settings.
That takes 8-10 clicks; this workflow does them for you.


## Troubleshooting

**"Failed: Timeout waiting for System Settings to start".**
System Settings did not launch within 10 s - just try again; attach the diagnosis file if it keeps happening.

**"Failed: Alfred needs Accessibility permission …" or "Failed: the app that runs osascript … needs Accessibility permission …".**
The workflow checks for Accessibility permission before it touches System Settings, because without it no click goes through.
From Alfred, Alfred needs it; from a terminal, your terminal app does.
Most Alfred users already have it (Snippets and Clipboard History ask for it).
If not, enable it under System Settings → Privacy & Security → Accessibility.
If the app is already listed (for example after an upgrade to Alfred 6), remove and re-add it, or run `tccutil reset Accessibility com.runningwithcrayons.Alfred` in Terminal and trigger the workflow again.

**"Failed: Timeout waiting for System Settings window" or "… iCloud pane" right at the start.**
The Accessibility check passed, but System Settings did not show its window in time.
Try again; if it keeps happening, check the Accessibility entry anyway (see above) and attach the diagnosis file to an issue.

**"Failed: Hide My Email tile not found among the iCloud+ cards (…)".**
Your system language is not in the workflow's identifier table yet and the fallback could not recognise the sheet.
Open an issue and paste the whole notification text - the list in the brackets is exactly what is needed to add your language.

**macOS 27: System Settings opens on the wrong page, then "Failed: Timeout waiting for Hide My Email sheet after opening the Hide My Email link".**
Apple has probably moved Hide My Email in a macOS update.
Update the Hide My Email link under Configure Workflow (see [Configuration](#configuration)), or open an issue.

**`hide-view`: "Failed: System Settings did not quit. Close it, then try again."**
`hide-view` only asks System Settings to quit, so it never discards something you have open there.
Close System Settings yourself (answer any dialog first) and run `hide-view` again.

**`hide-view`: "Opened Hide My Email, but found no search field".**
Your macOS version shows the list without a search field, so the workflow leaves the list open for you to look through.
Searching is verified on macOS 27.

**`hide-view`: "Failed: the search field did not keep the query" or "typed … but could not read it back".**
`hide-view` reads the search field after typing and only says it searched when the field holds your text.
Check the field in System Settings and type the text yourself if it is wrong.
If the "Failed:" message keeps coming back, attach the diagnosis file to an issue.

**Works in Terminal but not from Alfred (or vice versa).**
Accessibility permission is per app.
Grant it to Alfred _and_ to your terminal app if you use both.

**"Failed: … the flow finished but the clipboard did not change" or "… the clipboard holds no address".**
The clicks went through but no new address was copied - usually a UI layout change in a new macOS release.
Attach the diagnosis file to an issue.

**A leftover System Settings window from a previous run.**
`hide` closes System Settings before it starts and after it finishes, including on failure.
`hide-view` leaves it open on purpose, so you can look through the list.


## Building and testing from source

```sh
./package.sh                                  # writes HideMyMail.alfredworkflow (double-click to import into Alfred)
bash tests/headless.sh                        # lint, compile, self-tests, flow tests, info.plist checks, the unzipped bundle; also runs in CI
bash tests/live.sh                            # maintainer smoke test: creates ONE real address, checks the clipboard, then searches for it with --view twice
osascript src/hide-my-mail.applescript --help # terminal usage, including --view
```

`tests/headless.sh` needs `python3` (Xcode Command Line Tools).
The GUI flow itself cannot run in CI (no iCloud account, no Accessibility), so releases are verified by hand: v2.1 on macOS 27, and v2.0 on Sequoia and by testers on Tahoe.

The flow tests (`tests/*.test.applescript`) load each script as a library and replace the handlers that touch System Settings, the clipboard, or the Desktop with fakes.
That way the retry, quit, and failure logic around the GUI steps runs in CI.
`tests/test_check_info_plist.py` breaks copies of `info.plist` in each way `tests/check_info_plist.py` should catch.


## Contact & Support

* [Code & Support](https://github.com/Klizzy/alfred-hide-my-mail)
* [LinkedIn](https://www.linkedin.com/in/steven-zemelka-82807b279/)


## Credits

The main script is heavily inspired by a Shortcut created in [this Reddit thread](https://www.reddit.com/r/shortcuts/comments/yp5817/comment/je8o0or/).

Thanks to [@coryfklein](https://github.com/coryfklein) and [@JosefGvirt](https://github.com/JosefGvirt) for the macOS Tahoe pull requests with working examples - they made Tahoe support possible while I could not yet upgrade and test it myself.
