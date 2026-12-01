#!/usr/bin/osascript
-- Hide My Mail for Alfred - v2.1
-- Two modes. Both start by quitting System Settings and opening the Hide My Email sheet (NAVIGATION below):
--   create  Alfred keyword `hide`. Creates an iCloud "Hide My Email" address with the given label and copies it to
--           the clipboard; the sheet steps are each version's proven sequence.
--   view    Alfred keyword `hide-view`. Leaves the sheet open and, with a query, types it into the sheet's search
--           field, which filters the address list. Quits System Settings gracefully only: when it does not quit,
--           the run stops and asks the user to close it, so nothing open in it is lost.
-- How the sheet is opened depends on the macOS version (openHideMyEmailSheet):
--   macOS 27 and later   the System Settings deep link in the hide_my_email_url workflow variable. On 27.2,
--                        `reveal pane` reports "ok" but stays on General, and the sidebar has no iCloud row.
--   Sequoia 15, Tahoe 26 the iCloud pane, then the Hide My Email card by its accessibility identifier.
--
-- Alfred runs both keywords through this one External Script (one GUI driver, run sequentially by Alfred) and
-- passes the mode in the hide_my_email_mode variable; argv then holds only the query.
--
-- Usage:  osascript src/hide-my-mail.applescript "My Label"            (create; same as --create "My Label")
--         osascript src/hide-my-mail.applescript --view ["query"]
--         osascript src/hide-my-mail.applescript --selftest | --version | --help

property kVersion : "2.1"
property kMaxTicks : 100 -- 100 x 0.1 s = 10 s per wait
property kPressWaitTicks : 30 -- 3 s after a press before it counts as lost and is repeated
property kMaxPresses : 3 -- presses per button; 3 x 3 s stays within the old 10 s wait
property kIssuesUrl : "https://github.com/Klizzy/alfred-hide-my-mail/issues"
property kDiagnosisFile : "~/Desktop/hide-my-mail-diagnosis.txt"
property kModeVariable : "hide_my_email_mode" -- set by Alfred's Arg and Vars step: "create" (hide) or "view" (hide-view)
property kLinkVariable : "hide_my_email_url" -- workflow configuration: the deep link used on macOS 27 and later
property kDeepLinkFromMajor : 27 -- first macOS major version that opens the sheet by the deep link
-- Declared here, above every handler: a handler that sets a name before its property declaration makes it local.
property linkUrl : "" -- set by prepareRun() from resolveLink()
property captureCount : 0 -- captureDiagnosis calls in this run; the self-test checks it
property captureSkipped : false -- set by the self-test, so no check can overwrite the diagnosis file

-- Button names in every supported language; the first match wins, so no locale detection is needed.
-- en/de: verified by the maintainer on Sequoia. fr/es: Apple support pages, not verified on a live system.
property kCreateNames : {"Create New Address", "Neue Adresse erstellen", "Créer une nouvelle adresse", "Crear nueva dirección"}
property kContinueNames : {"Continue", "Fortfahren", "Continuer", "Continuar"}
property kCopyNames : {"Copy Address", "Adresse kopieren", "Copier l'adresse", "Copiar dirección"}
property kDoneNames : {"Done", "Fertig", "Terminé", "OK", "Listo"}

----------------------------------------------------------------------
-- DEEP LINK (macOS 27 and later) - read from the workflow configuration, never hard-coded here
----------------------------------------------------------------------

-- To change the link, edit "Hide My Email link" under Configure Workflow in Alfred, or its default in info.plist.
-- Where the link comes from; the first one set wins:
--   1. the environment variable Alfred exports from the workflow configuration (every run from Alfred);
--   2. the value Configure Workflow saved in prefs.plist (a terminal run after the link was edited in Alfred);
--   3. the default of the userconfigurationconfig entry in info.plist (a terminal run otherwise).
-- Returns {link, where it came from}; the link is "" when none of the three has one.
on resolveLink()
	set v to my trimText(system attribute kLinkVariable)
	if v is not "" then return {v, "Alfred workflow configuration"}
	set wfDir to my workflowDir()
	set v to my trimText(my plistValue(wfDir & "/prefs.plist", kLinkVariable))
	if v is not "" then return {v, "prefs.plist"}
	set v to my trimText(my configDefault(wfDir & "/info.plist", kLinkVariable))
	if v is not "" then return {v, "info.plist default"}
	return {"", "nowhere"}
end resolveLink

-- One plutil read of a key path ("a.0.b"); "" when the file or the key is missing. Never throws.
on plistValue(plistPath, keyPath)
	try
		return do shell script "/usr/bin/plutil -extract " & quoted form of keyPath & " raw -o - " & quoted form of plistPath
	end try
	return ""
end plistValue

-- The default value of the userconfigurationconfig entry whose variable is varName; "" when there is none.
on configDefault(infoPath, varName)
	repeat with i from 0 to 49
		set entryPath to "userconfigurationconfig." & i
		set v to my plistValue(infoPath, entryPath & ".variable")
		if v is "" then return "" -- past the last entry
		if v is varName then return my plistValue(infoPath, entryPath & ".config.default")
	end repeat
	return ""
end configDefault

----------------------------------------------------------------------
-- NAVIGATION - open the Hide My Email sheet: deep link (27+) or iCloud pane and card (15, 26)
----------------------------------------------------------------------

property kLinkWaitTicks : 50 -- 5 s for the sheet after the window is up, before the link is opened once more

property kICloudPaneId : "com.apple.systempreferences.AppleIDSettings:icloud"
property kTilePrefix : "six-pack-card-"
-- AXIdentifiers of the Hide My Email card in the iCloud+ Features grid. The suffix is the card's visible
-- title, so it is localised, and Apple writes "E‑Mail" with U+2011 NON-BREAKING HYPHEN — both hyphen variants
-- are listed. en/de: from live dumps (Sequoia 15.8, Tahoe 26.6). fr/es: Apple's marketing names, unverified.
property kHideMyEmailTileIds : {"six-pack-card-Hide My Email", "six-pack-card-E‑Mail-Adresse verbergen", "six-pack-card-E-Mail-Adresse verbergen", "six-pack-card-Masquer mon adresse e‑mail", "six-pack-card-Masquer mon adresse e-mail", "six-pack-card-Ocultar mi correo electrónico"}
property kSettleTicks : 10 -- the card count must be unchanged for 10 x 0.1 s before guessing by sheet shape
property kCardWaitTicks : 30 -- 3 s for the known card to appear, and again after each lost press
property kProbeNodes : 12 -- containers the sheet-text probe may visit (4 batched reads each)
property navLog : {}
property navStart : missing value -- set by prepareRun; nav lines then carry [+Ns]

-- One line per navigation step, kept in memory; on failure it goes into the diagnosis file, on success it is dropped.
on navNote(msg)
	set prefix to ""
	if navStart is not missing value then set prefix to "[+" & ((current date) - navStart) & "s] "
	set end of navLog to prefix & (msg as text)
end navNote

on navLogText()
	set AppleScript's text item delimiters to linefeed
	set s to navLog as text
	set AppleScript's text item delimiters to ""
	return s
end navLogText

-- Call at the end of a `repeat with i from 1 to kMaxTicks` wait loop: sleeps 0.1 s, errors on the last tick.
on waitTick(i, stepName)
	if i ≥ kMaxTicks then error "Timeout waiting for " & stepName
	delay 0.1
end waitTick

-- Pure: true when this macOS version opens the sheet by the deep link (kDeepLinkFromMajor and later).
on usesDeepLink(major)
	return major ≥ kDeepLinkFromMajor
end usesDeepLink

-- Opens the Hide My Email sheet by this macOS version's path and returns once it is verified on screen.
-- Call it with System Settings quit. Errors (with the step) when the sheet does not open.
on openHideMyEmailSheet(major)
	if my usesDeepLink(major) then
		my navNote("macOS " & major & ": deep link")
		my openSheetByLink()
	else
		set contentGroupIndex to my contentGroupIndexFor(major)
		my navNote("macOS " & major & ": iCloud pane and Hide My Email card")
		my launchSystemSettings()
		my openICloudPane(contentGroupIndex)
		-- `click` works on Sequoia; Tahoe cards ignore it and need AXPress (PR #6).
		my pressHideMyEmailTile(contentGroupIndex, major ≥ 26)
	end if
end openHideMyEmailSheet

-- macOS 27 and later: open the sheet through linkUrl and wait until it is on screen. With System Settings quit,
-- the link launches it straight onto the sheet. A cold start can drop the link and show the last pane instead,
-- so when no sheet at all is up after kLinkWaitTicks the link is opened once more. A sheet that is up but not
-- recognised yet is waited for instead.
on openSheetByLink()
	my openLink(1)
	-- try: right after launch System Events may not know the process yet (-1728); keep polling instead of failing.
	set haveWindow to false
	repeat with i from 1 to kMaxTicks
		try
			tell application "System Events" to tell application process "System Settings"
				set haveWindow to (exists window 1)
			end tell
		end try
		if haveWindow then exit repeat
		my waitTick(i, "System Settings window")
	end repeat
	my navNote("window: " & my windowTitle())
	if my waitForHideMyEmailSheet(kLinkWaitTicks) then
		my navNote("Hide My Email sheet open")
		return
	end if
	if my sheetOpening() then
		my navNote("a sheet is up but does not look like Hide My Email yet; waiting")
	else
		my navNote("no sheet after " & (kLinkWaitTicks / 10) & " s (window: " & my windowTitle() & "); opening the link again")
		my openLink(2)
	end if
	if my waitForHideMyEmailSheet(kMaxTicks) then
		my navNote("Hide My Email sheet open")
		return
	end if
	my navNote("no Hide My Email sheet: window: " & my windowTitle() & "; sheet open: " & (my anySheetOpen() as text) & "; sheet text: " & my sheetFirstText())
	error "Timeout waiting for Hide My Email sheet after opening the Hide My Email link (window: " & my windowTitle() & ")"
end openSheetByLink

on openLink(attempt)
	try
		do shell script "/usr/bin/open " & quoted form of linkUrl
		my navNote("open Hide My Email link (attempt " & attempt & "): ok")
	on error e
		my navNote("open Hide My Email link (attempt " & attempt & "): FAILED (" & e & ")")
	end try
end openLink

-- Content column of the System Settings split view: Sequoia 15 hosts it in group 2, Tahoe 26 in group 3.
on contentGroupIndexFor(major)
	if major ≥ 26 then return 3
	return 2
end contentGroupIndexFor

-- Reveal the iCloud pane and wait until the iCloud+ Features grid is on screen. `exists window 1` is not a
-- readiness signal: on a cold start System Settings still shows the pane it was closed on for a moment.
-- Fallback: select the sidebar row that carries the pane id (locale independent, no positional clicks).
on openICloudPane(contentGroupIndex)
	tell application "System Settings"
		try
			reveal pane id kICloudPaneId
			my navNote("reveal pane " & kICloudPaneId & ": ok")
		on error e
			my navNote("reveal pane " & kICloudPaneId & ": FAILED (" & e & ")")
		end try
	end tell
	-- try: right after launch System Events may not know the process yet (-1728); keep polling instead of failing.
	set haveWindow to false
	repeat with i from 1 to kMaxTicks
		try
			tell application "System Events" to tell application process "System Settings"
				set haveWindow to (exists window 1)
			end tell
		end try
		if haveWindow then exit repeat
		my waitTick(i, "System Settings window")
	end repeat
	my navNote("window: " & my windowTitle())
	if my waitForICloudGrid(contentGroupIndex, 30) then
		my navNote("iCloud+ cards: " & my cardIdsText(contentGroupIndex))
		return
	end if
	my navNote("no iCloud+ grid after reveal (window: " & my windowTitle() & "); selecting the iCloud sidebar row")
	if my selectSidebarRow(kICloudPaneId) then
		my navNote("sidebar row " & kICloudPaneId & " selected")
	else
		my navNote("no sidebar row with id " & kICloudPaneId)
	end if
	if my waitForICloudGrid(contentGroupIndex, kMaxTicks) then
		my navNote("iCloud+ cards: " & my cardIdsText(contentGroupIndex))
		return
	end if
	error "Timeout waiting for iCloud pane (window: " & my windowTitle() & ")"
end openICloudPane

-- Open the Hide My Email sheet and return the pressed card's id.
-- Pass 1 (up to kCardWaitTicks for the card to appear): the card whose id is in kHideMyEmailTileIds, re-pressed if the
-- press is lost. Each press gets a fresh kCardWaitTicks for the card to come back, so a card that renders late
-- still gets kMaxPresses presses; afterPress bounds the presses, so the loop ends.
-- Pass 2 (unknown locale): once the grid stopped changing, press the cards last-to-first and keep the first
-- whose sheet has the Hide My Email shape; dismiss the others. The error lists every card id so the
-- notification alone tells a maintainer which id to add to kHideMyEmailTileIds.
on pressHideMyEmailTile(contentGroupIndex, useAXPress)
	-- Pass 1. On a cold start the grid renders twice; a press on the first render can be lost or throw (-10000).
	-- Nothing after 3 s → re-read the grid and press the current card again (≤ kMaxPresses). A sheet that is
	-- up but not recognised yet is waited for, never pressed through; so is a busy app (sheetOpening).
	set presses to 0
	set lastAid to ""
	set idleReads to 0
	repeat while idleReads < kCardWaitTicks
		set idleReads to idleReads + 1
		repeat with b in my hideMyEmailCandidates(contentGroupIndex)
			set aid to my tileId(b)
			if aid is in kHideMyEmailTileIds then
				set idleReads to 0
				if presses > 0 and my sheetOpening() then
					-- The previous press was slow, not lost: its sheet came up while the grid was re-read.
					my navNote("sheet coming up before press " & (presses + 1) & ": waiting instead of pressing " & aid)
					set sheetUp to my waitForHideMyEmailSheet(kMaxTicks - kPressWaitTicks)
					set nextMove to my afterPress(sheetUp, false, kMaxPresses)
				else
					set presses to presses + 1
					set lastAid to aid
					my navNote("pressing " & aid & " (attempt " & presses & ")")
					try
						my pressTile(b, useAXPress)
					on error e number n
						my navNote("pressing " & aid & " failed (" & n & ": " & e & ")")
					end try
					set sheetUp to my waitForHideMyEmailSheet(kPressWaitTicks)
					set opening to false
					if not sheetUp then set opening to my sheetOpening()
					set nextMove to my afterPress(sheetUp, opening, presses)
					if nextMove is "wait" then
						set sheetUp to my waitForHideMyEmailSheet(kMaxTicks - kPressWaitTicks)
						set nextMove to my afterPress(sheetUp, false, kMaxPresses)
					end if
				end if
				if nextMove is "done" then
					my navNote("Hide My Email sheet open")
					return aid
				end if
				if nextMove is "give up" then my failHideMyEmailSheet(aid, presses)
				exit repeat -- "press again": re-read the grid, the pressed card may have been replaced
			end if
		end repeat
		delay 0.1
	end repeat
	if presses > 0 then my failHideMyEmailSheet(lastAid, presses)

	my navNote("no known Hide My Email id among: " & my cardIdsText(contentGroupIndex) & " — trying the cards by sheet shape")
	my waitForSettledGrid(contentGroupIndex)
	set ids to my cardIdsText(contentGroupIndex)
	set cands to my hideMyEmailCandidates(contentGroupIndex)
	repeat with idx from (count of cands) to 1 by -1
		set b to item idx of cands
		set aid to my tileId(b)
		my pressTile(b, useAXPress)
		repeat 30 times
			if my anySheetOpen() then exit repeat
			delay 0.1
		end repeat
		if my hideMyEmailSheetOpen() then
			my navNote("pressed " & aid & ": sheet shape matches Hide My Email")
			return aid
		end if
		my navNote("pressed " & aid & ": not it (sheet text: " & my sheetFirstText() & ")")
		if my anySheetOpen() then my dismissSheet()
		if not my waitForICloudGrid(contentGroupIndex, 10) then
			-- The card navigated away (e.g. Family). Come back to the iCloud pane.
			try
				tell application "System Settings" to reveal pane id kICloudPaneId
			end try
			if not my waitForICloudGrid(contentGroupIndex, 30) then
				my navNote("no iCloud+ grid after re-reveal; selecting the iCloud sidebar row")
				my selectSidebarRow(kICloudPaneId)
				if not my waitForICloudGrid(contentGroupIndex, kMaxTicks) then error "Timeout waiting for iCloud pane after dismissing " & aid
			end if
		end if
	end repeat
	error "Hide My Email tile not found among the iCloud+ cards (" & ids & ")"
end pressHideMyEmailTile

-- Buttons of the iCloud+ Features grid whose AXIdentifier starts with kTilePrefix, in grid order.
-- {} when the grid is not on screen (other pane, System Settings not running, no Accessibility).
on hideMyEmailCandidates(contentGroupIndex)
	set found to {}
	try
		tell application "System Events" to tell application process "System Settings"
			tell group 3 of scroll area 1 of group 1 of group contentGroupIndex of splitter group 1 of group 1 of window 1
				repeat with b in buttons
					if (my tileId(b)) starts with kTilePrefix then set end of found to contents of b
				end repeat
			end tell
		end tell
	end try
	return found
end hideMyEmailCandidates

on tileId(b)
	try
		tell application "System Events"
			set aid to value of attribute "AXIdentifier" of b
			if aid is missing value then return ""
			return aid as text
		end tell
	end try
	return ""
end tileId

on cardIdsText(contentGroupIndex)
	set ids to {}
	repeat with b in my hideMyEmailCandidates(contentGroupIndex)
		set end of ids to my tileId(b)
	end repeat
	set AppleScript's text item delimiters to ", "
	set s to ids as text
	set AppleScript's text item delimiters to ""
	return s
end cardIdsText

on waitForICloudGrid(contentGroupIndex, maxTicks)
	repeat maxTicks times
		if (count of my hideMyEmailCandidates(contentGroupIndex)) > 0 then return true
		delay 0.1
	end repeat
	return false
end waitForICloudGrid

-- Returns once the card count has been unchanged for kSettleTicks ticks, or after kMaxTicks ticks.
on waitForSettledGrid(contentGroupIndex)
	set lastCount to -1
	set stable to 0
	repeat kMaxTicks times
		set n to count of my hideMyEmailCandidates(contentGroupIndex)
		if n is lastCount then
			set stable to stable + 1
			if stable ≥ kSettleTicks then return
		else
			set stable to 0
			set lastCount to n
		end if
		delay 0.1
	end repeat
end waitForSettledGrid

-- Sidebar row whose static text carries `paneId` as AXIdentifier (the sidebar ids are pane ids).
on selectSidebarRow(paneId)
	try
		tell application "System Events" to tell application process "System Settings"
			tell outline 1 of scroll area 1 of group 1 of splitter group 1 of group 1 of window 1
				repeat with r in rows
					try
						if (value of attribute "AXIdentifier" of static text 1 of UI element 1 of r) is paneId then
							select r
							return true
						end if
					end try
				end repeat
			end tell
		end tell
	end try
	return false
end selectSidebarRow

on windowTitle()
	try
		tell application "System Events" to tell application process "System Settings"
			return (name of window 1) as text
		end tell
	end try
	return "?"
end windowTitle

-- The Hide My Email sheet has `UI element 1 of scroll area 1` directly under the sheet with two nested groups
-- (Sequoia and Tahoe). Other iCloud+ sheets nest their scroll area inside a group (Private Relay) and fail this.
on hideMyEmailSheetOpen()
	try
		with timeout of 2 seconds
			tell application "System Events" to tell application process "System Settings"
				return (exists group 1 of group 1 of UI element 1 of scroll area 1 of sheet 1 of window 1)
			end tell
		end timeout
	end try
	return false
end hideMyEmailSheetOpen

on anySheetOpen()
	try
		with timeout of 2 seconds
			tell application "System Events" to tell application process "System Settings"
				return (exists sheet 1 of window 1)
			end tell
		end timeout
	end try
	return false
end anySheetOpen

-- Card pass 1 and the deep link: anySheetOpen, except that a probe that runs out of its 2 s (-1712, System
-- Settings busy right after a press or the link) counts as a sheet on its way - a busy app is waited for, never
-- pressed again or sent the link again.
-- Other errors (process not there, -1728) stay false.
on sheetOpening()
	try
		with timeout of 2 seconds
			tell application "System Events" to tell application process "System Settings"
				return (exists sheet 1 of window 1)
			end tell
		end timeout
	on error number errNum
		if errNum is -1712 then return true
	end try
	return false
end sheetOpening

-- First non-empty text of sheet 1 — tells the reader which sheet opened. "" if none.
-- Called at the process level on purpose (a partial reference inside a `tell <element>` would chain onto it).
on sheetFirstText()
	try
		tell application "System Events" to tell application process "System Settings"
			return my firstTextIn(sheet 1 of window 1)
		end tell
	end try
	return ""
end sheetFirstText

-- Breadth-first over at most kProbeNodes containers, four batched reads each (the children, then role, name and
-- value of every child), 2 s per read. Returns the first non-empty name or value of an AXStaticText/AXHeading.
-- Best effort: never throws.
-- Replaces the unbounded whole-subtree read, which stalled 5 s and returned "" on the real Hide My Email sheet.
on firstTextIn(axContainer)
	set queue to {axContainer}
	set visited to 0
	try
		repeat while (count of queue) > 0 and visited < kProbeNodes
			set node to item 1 of queue
			set queue to rest of queue
			set visited to visited + 1
			set kids to {}
			set rs to {}
			set ns to {}
			set vs to {}
			try
				with timeout of 2 seconds
					tell application "System Events"
						set kids to every UI element of node
						set rs to role of every UI element of node
						set ns to name of every UI element of node
						set vs to value of every UI element of node
					end tell
				end timeout
			end try
			set n to count of kids
			if n > 0 and (count of rs) is n and (count of ns) is n and (count of vs) is n then
				repeat with i from 1 to n
					set t to ""
					if (item i of rs) is "AXStaticText" then
						set t to my probeText(item i of vs)
						if t is "" then set t to my probeText(item i of ns)
					else if (item i of rs) is "AXHeading" then
						set t to my probeText(item i of ns) -- a heading's value is its level ("1"), not text
					end if
					if t is not "" then return t
				end repeat
			end if
			repeat with k in kids
				set end of queue to contents of k
			end repeat
		end repeat
	end try
	return ""
end firstTextIn

-- missing value → ""; anything else as text; never throws.
on probeText(v)
	try
		if v is missing value then return ""
		return v as text
	end try
	return ""
end probeText

-- Escape closes every iCloud+ sheet. True once no sheet is open.
on dismissSheet()
	tell application "System Settings" to activate
	tell application "System Events" to key code 53
	repeat 30 times
		if not my anySheetOpen() then return true
		delay 0.1
	end repeat
	return false
end dismissSheet

-- `click` works on Sequoia; Tahoe tiles ignore it and need AXPress (PR #6).
on pressTile(b, useAXPress)
	tell application "System Events"
		if useAXPress then
			perform action "AXPress" of b
		else
			click b
		end if
	end tell
end pressTile

-- Next move after a press and its short wait. Pure (no Apple Events) so the self-test pins it.
-- targetReady: the expected screen is up. opening: something else is on its way (a sheet, or the pressed
-- button is gone) — wait for it instead of pressing again, a second press could hit the next screen.
on afterPress(targetReady, opening, presses)
	if targetReady then return "done"
	if opening then return "wait"
	if presses < kMaxPresses then return "press again"
	return "give up"
end afterPress

-- Polls hideMyEmailSheetOpen for up to maxTicks x 0.1 s, by wall clock too, so a slow read cannot stretch it.
on waitForHideMyEmailSheet(maxTicks)
	set t0 to current date
	repeat maxTicks times
		if my hideMyEmailSheetOpen() then return true
		if ((current date) - t0) > (maxTicks / 10) then return false
		delay 0.1
	end repeat
	return false
end waitForHideMyEmailSheet

on failHideMyEmailSheet(aid, presses)
	my navNote("after pressing " & aid & " " & presses & "x: sheet open: " & (my anySheetOpen() as text) & "; sheet text: " & my sheetFirstText())
	error "Timeout waiting for Hide My Email sheet (after pressing " & aid & ")"
end failHideMyEmailSheet

on run argv
	set parsed to my parseArgs(argv, system attribute kModeVariable)
	set runMode to item 1 of parsed
	if runMode is "selftest" then return my runSelfTest()
	if runMode is "version" then return kVersion
	if runMode is "help" then return my usageText()
	if runMode is "view" then return my viewAddresses(item 2 of parsed)
	-- A label of only spaces is no label: it would start a full run that the sheet then rejects.
	if my trimText(item 2 of parsed) is "" then return "Failed: no label given. Type a label after the keyword, for example: hide newsletter"
	return my createAddress(item 2 of parsed)
end run

-- Pure: argv and the hide_my_email_mode variable -> {mode, text}. Modes: create, view, selftest, version, help.
-- From Alfred the variable is "create" or "view" and argv holds only the query, so a label that starts with "--"
-- is still a label. From a terminal the variable is unset and the first argument decides; anything that is not a
-- flag is a label to create (the v2.0 form). The words after it are joined with spaces, so an unquoted
-- `My Label` is one label, not "My". The view query is trimmed; the label is kept as typed.
on parseArgs(argv, alfredMode)
	set arg1 to ""
	if (count of argv) > 0 then set arg1 to (item 1 of argv) as text
	if alfredMode is "view" then return {"view", my trimText(arg1)}
	if alfredMode is "create" then return {"create", arg1}
	if arg1 is "--selftest" then return {"selftest", ""}
	if arg1 is "--version" then return {"version", ""}
	if arg1 is "--help" or arg1 is "-h" then return {"help", ""}
	if arg1 is "--view" then return {"view", my trimText(my joinArgs(argv, 2))}
	if arg1 is "--create" then return {"create", my joinArgs(argv, 2)}
	return {"create", my joinArgs(argv, 1)}
end parseArgs

-- Pure: items firstIdx… of argv joined with single spaces; "" when there are none.
on joinArgs(argv, firstIdx)
	if (count of argv) < firstIdx then return ""
	set AppleScript's text item delimiters to space
	set s to (items firstIdx thru -1 of argv) as text
	set AppleScript's text item delimiters to ""
	return s
end joinArgs

on usageText()
	return "Hide My Mail for Alfred - v" & kVersion & "
Creates an iCloud Hide My Email address, or opens your addresses and searches them, in System Settings.

Usage:
  osascript src/hide-my-mail.applescript <label>           create an address with that label and copy it
  osascript src/hide-my-mail.applescript --create <label>  the same
  osascript src/hide-my-mail.applescript --view [query]    open Hide My Email and search it for the query
  osascript src/hide-my-mail.applescript --selftest        headless checks, no GUI
  osascript src/hide-my-mail.applescript --version | --help

Alfred keywords: hide <label> creates; hide-view [query] opens and searches.

macOS 27 and later open Hide My Email through the " & kLinkVariable & " workflow variable (Alfred Preferences >
Workflows > Hide My Mail > Configure Workflow > Hide My Email link). A terminal run reads it from prefs.plist, else
from info.plist.

Output: one line for the notification. On a failure the System Settings layout is written to " & kDiagnosisFile & "."
end usageText

----------------------------------------------------------------------
-- MAIN FLOW
----------------------------------------------------------------------

-- Shared start of both modes: macOS check, Accessibility check, deep link (27 and later only), fresh navigation
-- log. Returns "" when ready, else the Failed: line for the notification. Touches neither System Settings nor the
-- clipboard, so a run that cannot start leaves both as they were and writes no diagnosis.
on prepareRun(major)
	if my branchForMajor(major) is "unsupported" then
		return "Failed: Hide My Mail v" & kVersion & " needs macOS Sequoia 15 or later (this Mac runs macOS " & major & "). On macOS Sonoma 14, use release v.1.1."
	end if
	-- Alfred exports alfred_version to every script it runs; a terminal run does not have it.
	if not my accessibilityGranted() then return my accessibilityFailure((system attribute "alfred_version") is not "")
	set navLog to {}
	set navStart to current date
	if not my usesDeepLink(major) then return ""
	set linkInfo to my resolveLink()
	set linkUrl to item 1 of linkInfo
	if linkUrl is "" then
		return "Failed: no Hide My Email link set. Add it under Alfred Preferences > Workflows > Hide My Mail > Configure Workflow > Hide My Email link."
	end if
	my navNote("link from " & (item 2 of linkInfo) & ": " & linkUrl)
	return ""
end prepareRun

-- Writes the diagnosis while System Settings is still up and returns the Failed: line that points to it.
on diagnosisFailure(errMsg)
	set diagNote to my captureDiagnosis("Failed: " & errMsg & linefeed & "Navigation log:" & linefeed & my navLogText())
	if diagNote starts with "Diagnosis saved" then
		return "Failed: " & errMsg & ". " & diagNote & " Check it before you attach it to a GitHub issue: " & kIssuesUrl
	end if
	-- No file was written (or only a stale one from an earlier failure): ask for this message instead.
	return "Failed: " & errMsg & ". " & diagNote & " Please paste this message into a GitHub issue: " & kIssuesUrl
end diagnosisFailure

on createAddress(labelText)
	set major to my majorVersion()
	set notReady to my prepareRun(major)
	if notReady is not "" then return notReady
	set branchName to my branchForMajor(major)

	set clipBefore to my clipboardText()
	set shownAddress to ""
	try
		my quitSystemSettings(true)
		my openHideMyEmailSheet(major)
		if branchName is "tahoe" then
			set shownAddress to my runTahoe(labelText)
		else
			set shownAddress to my runSequoia(labelText)
		end if
		delay 0.5
		set clipAfter to my clipboardText()

		-- Quit only on the success path: the error path needs System Settings alive for captureDiagnosis().
		set notCreated to my createOutcome(clipBefore, clipAfter, shownAddress)
		if notCreated is "" then
			my quitSystemSettings(true)
			return "Created " & clipAfter & " and copied it to your clipboard."
		end if
		error notCreated
	on error errMsg
		set failLine to my diagnosisFailure(errMsg)
		my quitSystemSettings(true)
		return failLine
	end try
end createAddress

----------------------------------------------------------------------
-- VIEW (hide-view) - open the sheet, leave it open, search it for the query
----------------------------------------------------------------------

property kFieldNodes : 40 -- containers the search-field lookup may visit (two batched reads each)
property kFrontTicks : 20 -- 2 s for System Settings to come to the front before the query is typed
property kCheckTicks : 20 -- 2 s for the search field to show the query after the keys
property kNoDescendRoles : {"AXList", "AXTable", "AXOutline", "AXStaticText", "AXHeading", "AXButton", "AXLink", "AXImage"}

on viewAddresses(queryText)
	set major to my majorVersion()
	set notReady to my prepareRun(major)
	if notReady is not "" then return notReady
	-- Quit first, as in createAddress, but gracefully only: viewing must never kill System Settings and lose a
	-- sheet or dialog the user has open in it.
	if not my quitSystemSettings(false) then
		my navNote("System Settings did not quit when asked; not forcing it")
		return "Failed: System Settings did not quit. Close it, then try again."
	end if
	try
		my openHideMyEmailSheet(major)
		if queryText is "" then return "Opened Hide My Email."
		return my searchSheet(queryText, major)
	on error errMsg
		-- System Settings stays open on purpose: on the sheet or not, the user can still look by hand.
		return my diagnosisFailure(errMsg)
	end try
end viewAddresses

-- Types the query into the sheet's search field. On macOS 27.2 the sheet is a web page (AXWebArea): a search
-- text field sits above a list with one static text per address, and the page filters the list as the field
-- changes. A missing field fails on 27 and later, where it is verified; on 15 and 26, where no tester has
-- confirmed a field, the run ends with the sheet open and says so. "Searched" is only reported once the field was
-- read back holding the query; a field that cannot be read back is reported as typed but unchecked.
on searchSheet(queryText, major)
	set fieldTicks to kPressWaitTicks
	if my usesDeepLink(major) then set fieldTicks to kMaxTicks
	set searchField to my waitForSearchField(fieldTicks)
	if searchField is missing value then
		if my usesDeepLink(major) then error "no search field in the Hide My Email sheet after " & (fieldTicks div 10) & " s"
		return "Opened Hide My Email, but found no search field for \"" & queryText & "\". Look for it in the list."
	end if
	if my typeQuery(searchField, queryText) is "unreadable" then
		return "Opened Hide My Email and typed \"" & queryText & "\" into the search field, but could not read it back to check it."
	end if
	return "Opened Hide My Email and searched for \"" & queryText & "\"."
end searchSheet

-- Polls findSearchField for up to maxTicks x 0.1 s, by wall clock too, so a slow lookup cannot stretch it.
-- A view is a cold launch, and hideMyEmailSheetOpen sees the sheet's outer groups before the web page inside them
-- has drawn its field. The log line says which lookup found it. Returns missing value on timeout.
on waitForSearchField(maxTicks)
	set t0 to current date
	set lookups to 0
	repeat maxTicks times
		set lookups to lookups + 1
		set f to my findSearchField()
		if f is not missing value then
			my navNote("search field found (lookup " & lookups & ")")
			return f
		end if
		if ((current date) - t0) > (maxTicks / 10) then exit repeat
		delay 0.1
	end repeat
	my navNote("no search field after " & lookups & " lookup(s)")
	return missing value
end waitForSearchField

-- Pure: what the search-field lookup does with a child of role axRole. "found": a text field (AXTextField, or
-- AXSearchField; the web page's field has no AXSearchField subrole). "skip": a list, table, outline, or leaf, never
-- entered (the address list alone has hundreds of children, and reading them took over 90 s). "enter": the rest.
on fieldLookupStep(axRole)
	if axRole is "AXTextField" or axRole is "AXSearchField" then return "found"
	if axRole is in kNoDescendRoles then return "skip"
	return "enter"
end fieldLookupStep

-- Breadth-first over sheet 1 for its first text field (see fieldLookupStep), at most kFieldNodes containers with
-- two batched reads each. Returns missing value when there is none. Never throws.
on findSearchField()
	set queue to {}
	try
		tell application "System Events" to tell application process "System Settings"
			set queue to {sheet 1 of window 1}
		end tell
	end try
	set visited to 0
	try
		repeat while (count of queue) > 0 and visited < kFieldNodes
			set node to item 1 of queue
			set queue to rest of queue
			set visited to visited + 1
			set kids to {}
			set rs to {}
			try
				with timeout of 2 seconds
					tell application "System Events"
						set kids to every UI element of node
						set rs to role of every UI element of node
					end tell
				end timeout
			end try
			if (count of rs) is (count of kids) then
				repeat with i from 1 to (count of kids)
					set stepKind to my fieldLookupStep(item i of rs)
					if stepKind is "found" then return item i of kids
					if stepKind is "enter" then set end of queue to item i of kids
				end repeat
			end if
		end repeat
	end try
	return missing value
end findSearchField

-- Pure: what typeQuery does after the accessibility write. Keys go to the frontmost app and to whatever has focus
-- there, so none are sent unless System Settings is in front ("not in front") and the field has focus ("no focus"):
-- a space on a focused button would press it. Both end the run as a failure, because the write alone may leave
-- the list unfiltered. Otherwise "nudge" (space, then delete) when the write stuck, else "type" the query.
on typeQueryPlan(wrote, hasFocus, inFront)
	if not inFront then return "not in front"
	if not hasFocus then return "no focus"
	if wrote then return "nudge"
	return "type"
end typeQueryPlan

-- Puts the query into the search field and returns "match" (read back holding the query) or "unreadable" (could
-- not be read back), or errors. The accessibility write is safe with any input method; the space and delete after
-- it (by key code, so the keyboard layout does not matter) turn it into a real key edit, because the web page's
-- filter may not react to an accessibility write alone. When the write does not stick, the query is typed instead.
-- See typeQueryPlan for when no key is sent. The System Events work is in writeSearchField, sendSearchKeys, and
-- searchFieldValue, so the flow tests can fake it and run this handler's guards for real.
on typeQuery(searchField, queryText)
	my bringSettingsToFront()
	delay 0.2
	set fieldState to my writeSearchField(searchField, queryText)
	set wrote to item 1 of fieldState
	set hasFocus to item 2 of fieldState
	-- Asked again: focus can move away while the field is written to.
	set inFront to my bringSettingsToFront()
	set plan to my typeQueryPlan(wrote, hasFocus, inFront)
	my navNote("search field: write stuck " & wrote & ", focused " & hasFocus & ", System Settings in front " & inFront & ": " & plan)
	if plan is "not in front" then error "System Settings was not in front, so the query was not typed"
	if plan is "no focus" then error "the search field did not take focus, so the list may not be filtered"
	my sendSearchKeys(plan, queryText)
	set checked to my waitForSearchValue(searchField, queryText)
	if checked is "mismatch" then error "the search field did not keep the query after the keys, so the list may not be filtered"
	return checked
end typeQuery

-- The accessibility write: focus the field, set its value, and read it back. Returns {write stuck, field focused}.
-- Never throws.
on writeSearchField(searchField, queryText)
	set wrote to false
	set hasFocus to false
	tell application "System Events"
		try
			set focused of searchField to true
		end try
		try
			set value of searchField to queryText
			set wrote to ((value of searchField) as text) is queryText
		end try
		try
			set hasFocus to (focused of searchField) as boolean
		end try
	end tell
	return {wrote, hasFocus}
end writeSearchField

-- The only handler that sends keys, and only for the two plans that allow it; any other plan is an error, so a
-- wrong call can never type into whatever has focus.
on sendSearchKeys(plan, queryText)
	if plan is "nudge" then
		tell application "System Events"
			key code 49 -- space
			key code 51 -- delete
		end tell
	else if plan is "type" then
		tell application "System Events" to keystroke queryText
	else
		error "sendSearchKeys: no keys for plan " & plan
	end if
end sendSearchKeys

-- The field's value as text, or missing value when it cannot be read (2 s bound). Never throws.
on searchFieldValue(searchField)
	try
		with timeout of 2 seconds
			tell application "System Events" to set v to value of searchField
		end timeout
		if v is missing value then return missing value
		return v as text
	end try
	return missing value
end searchFieldValue

-- Pure: "match" when the field holds the query (compared as AppleScript compares text by default, ignoring case),
-- "unreadable" when the read failed (missing value), else "mismatch".
on searchCheck(fieldValue, queryText)
	if fieldValue is missing value then return "unreadable"
	if fieldValue is queryText then return "match"
	return "mismatch"
end searchCheck

-- Reads the field until it holds the query, for up to kCheckTicks x 0.1 s (wall clock too): the keys reach the page
-- after they are sent, so an early read can still show the text from before them, or the space before the delete.
-- Returns "match"; else "mismatch" when any read returned text, or "unreadable" when none did. Logs the result.
on waitForSearchValue(searchField, queryText)
	set t0 to current date
	set lastText to missing value
	set reads to 0
	repeat kCheckTicks times
		set reads to reads + 1
		set v to my searchFieldValue(searchField)
		if my searchCheck(v, queryText) is "match" then
			my navNote("search field holds the query (read " & reads & ")")
			return "match"
		end if
		if v is not missing value then set lastText to v
		if ((current date) - t0) > (kCheckTicks / 10) then exit repeat
		delay 0.1
	end repeat
	if lastText is missing value then
		my navNote("search field could not be read back after " & reads & " read(s)")
		return "unreadable"
	end if
	my navNote("search field holds \"" & lastText & "\", not the query, after " & reads & " read(s)")
	return "mismatch"
end waitForSearchValue

on settingsFrontmost()
	try
		tell application "System Events" to return frontmost of application process "System Settings"
	end try
	return false
end settingsFrontmost

-- Asks for System Settings to come to the front until it is there, for up to kFrontTicks x 0.1 s (wall clock
-- too). One request and a 0.2 s pause was not enough on a first launch: 1 of 5 cold runs on macOS 27.2 ended
-- "not in front". Returns whether it is in front; logs how many requests it took when any were needed.
on bringSettingsToFront()
	set t0 to current date
	set requests to 0
	repeat kFrontTicks times
		if my settingsFrontmost() then
			if requests > 0 then my navNote("System Settings in front after " & requests & " request(s)")
			return true
		end if
		set requests to requests + 1
		my askSettingsToFront()
		if ((current date) - t0) > (kFrontTicks / 10) then exit repeat
		delay 0.1
	end repeat
	set inFront to my settingsFrontmost()
	my navNote("System Settings in front after " & requests & " request(s) in " & (kFrontTicks / 10) & " s: " & inFront)
	return inFront
end bringSettingsToFront

on askSettingsToFront()
	try
		tell application "System Events" to set frontmost of application process "System Settings" to true
	end try
end askSettingsToFront

----------------------------------------------------------------------
-- SEQUOIA 15.x — sheet opened by openHideMyEmailSheet (card by identifier), then v1.2's proven sheet sequence
-- (click + positional) with timeouts.
----------------------------------------------------------------------

on runSequoia(labelText)
	set shownAddress to ""
	-- 1+2. The Hide My Email sheet is open and verified: openHideMyEmailSheet ran before this.
	tell application "System Events"
		tell application process "System Settings"
			-- 3. Sheet: Create New Address (by name in any language; v1.2's UI element 5 only after 3 s).
			tell UI element 1 of scroll area 1 of sheet 1 of window 1
				tell group 1 of group 1
					set createBtn to missing value
					repeat with i from 1 to kMaxTicks
						try
							set createBtn to my pickNamed(buttons of group 1, kCreateNames)
							if createBtn is missing value and i ≥ 30 and (exists UI element 5 of group 1) then set createBtn to UI element 5 of group 1
						end try
						if createBtn is not missing value then exit repeat
						my waitTick(i, "Create New Address button")
					end repeat
					click createBtn

					-- 4. Label field.
					repeat with i from 1 to kMaxTicks
						if (exists text field 1 of group 4) then exit repeat
						my waitTick(i, "label field")
					end repeat
					click text field 1 of group 4
					set value of text field 1 of group 4 to labelText
				end tell
			end tell

			-- The generated address is usually visible on this screen; grab it for the notification (best effort).
			-- Called at the process level on purpose: passed from inside a `tell <element>` block this partial
			-- reference would chain onto that element and System Events would throw -1728 at the call site.
			try
				set shownAddress to my addressShownIn(sheet 1 of window 1)
			end try

			-- 5. v1.2's four confirmation clicks, alternating group 2 / group 1. Stops early if the sheet closes.
			tell UI element 1 of scroll area 1 of sheet 1 of window 1
				tell group 1 of group 2 of group 1
					repeat with stepNo from 1 to 4
						repeat with i from 1 to kMaxTicks
							if not (my sheetOpen(1)) then exit repeat
							if stepNo mod 2 is 1 then
								if (exists UI element 1 of group 2) then exit repeat
							else
								if (exists UI element 1 of group 1) then exit repeat
							end if
							my waitTick(i, "confirmation step " & stepNo)
						end repeat
						if not (my sheetOpen(1)) then exit repeat
						if stepNo mod 2 is 1 then
							click UI element 1 of group 2
						else
							click UI element 1 of group 1
						end if
						delay 0.3
					end repeat
				end tell
			end tell
		end tell
	end tell
	return shownAddress
end runSequoia

----------------------------------------------------------------------
-- TAHOE 26.x and macOS 27 — sheet opened by openHideMyEmailSheet (card on 26, deep link on 27), then PR #6's
-- sequence (AXPress, named buttons) plus PR #7's sheet-index detection and address scrape. Positional fallback
-- for Create is the main group's button 1 (tahoeFirstButton); the other positional fallbacks are v1.2's indices.
----------------------------------------------------------------------

on runTahoe(labelText)
	set shownAddress to ""
	tell application "System Events"
		tell application process "System Settings"
			-- 1. The Hide My Email sheet is open and verified: openHideMyEmailSheet ran before this.

			-- 2. Create New Address: by name; after 3 s the main group's first button (untranslated locales).
			set createBtn to missing value
			set createHow to "named"
			repeat with i from 1 to kMaxTicks
				set createBtn to my tahoeNamedCreateButton()
				if createBtn is missing value and i ≥ 30 then
					set createBtn to my tahoeFirstButton()
					if createBtn is not missing value then set createHow to "button 1"
				end if
				if createBtn is not missing value then exit repeat
				my waitTick(i, "Create New Address button")
			end repeat

			-- 3. Press it and find the sheet with the label field (on 26.6.x the create dialog may be sheet 2, PR #7).
			-- A press with no effect after 3 s is repeated (≤ kMaxPresses), but only while the *named* Create
			-- button is still there and no second sheet is opening — never into the create form.
			set createSheet to 0
			set presses to 0
			repeat
				set presses to presses + 1
				my navNote("pressing Create New Address (" & createHow & ", attempt " & presses & ")")
				try
					perform action "AXPress" of createBtn
				on error e number n
					my navNote("pressing Create New Address failed (" & n & ": " & e & ")")
				end try
				set createSheet to my waitForLabelField(kPressWaitTicks)
				if createSheet > 0 then exit repeat
				set againBtn to my tahoeNamedCreateButton()
				set btnGone to (againBtn is missing value)
				set opening to btnGone or my secondSheetOpening()
				my navNote("after Create press " & presses & ": named button gone: " & btnGone & ", second sheet/busy: " & opening)
				set nextMove to my afterPress(false, opening, presses)
				if nextMove is "wait" then set createSheet to my waitForLabelField(kMaxTicks - kPressWaitTicks)
				if nextMove is not "press again" then exit repeat
				set createBtn to againBtn
				set createHow to "named"
			end repeat
			if createSheet is 0 then error "Timeout waiting for label field"
			my navNote("label field in sheet " & createSheet)

			tell UI element 1 of scroll area 1 of sheet createSheet of window 1
				-- 4. Label.
				tell text field 1 of group 4 of group 1 of group 1
					set focused to true
					set value to labelText
				end tell
			end tell

			-- The generated address is usually visible on this screen; grab it for the notification (best effort).
			-- Called at the process level on purpose: passed from inside a `tell <element>` block this partial
			-- reference would chain onto that element and System Events would throw -1728 at the call site.
			try
				set shownAddress to my addressShownIn(sheet createSheet of window 1)
			end try
			delay 0.3

			tell UI element 1 of scroll area 1 of sheet createSheet of window 1
				tell group 1 of group 2 of group 1
					-- 5. Continue (group 2).
					set btn to my pickNamed(buttons of group 2, kContinueNames)
					if btn is missing value then set btn to UI element 1 of group 2
					perform action "AXPress" of btn

					-- 6. Copy Address on the "All Set" screen (group 1). Named first; positional after 3 s.
					set btn to missing value
					repeat with i from 1 to kMaxTicks
						try
							set btn to my pickNamed(buttons of group 1, kCopyNames)
							if btn is missing value and i ≥ 30 and (exists UI element 1 of group 1) then set btn to UI element 1 of group 1
						end try
						if btn is not missing value then exit repeat
						my waitTick(i, "Copy Address button")
					end repeat
					perform action "AXPress" of btn
					delay 0.3

					-- 7. Done (group 2). Best effort: the sheet may already have closed after Copy,
					-- and on 26.6.x closing it can make `buttons of group 2` error. Copy already succeeded.
					try
						if my sheetOpen(createSheet) then
							set btn to my pickNamed(buttons of group 2, kDoneNames)
							if btn is missing value and (exists UI element 1 of group 2) then set btn to UI element 1 of group 2
							if btn is not missing value then perform action "AXPress" of btn
						end if
					end try
				end tell
			end tell
		end tell
	end tell
	return shownAddress
end runTahoe

----------------------------------------------------------------------
-- HEADLESS SELF-TEST (no GUI, no iCloud)
----------------------------------------------------------------------

on runSelfTest()
	set captureSkipped to true -- no check may overwrite the diagnosis file
	set report to {}
	set major to my majorVersion()
	my check(report, "majorVersion() is a plausible integer", (major ≥ 14 and major ≤ 40))
	my check(report, "branchForMajor(15) is sequoia", my branchForMajor(15) is "sequoia")
	my check(report, "branchForMajor(26) is tahoe", my branchForMajor(26) is "tahoe")
	my check(report, "branchForMajor(27) is tahoe (newest branch for unknown newer versions)", my branchForMajor(27) is "tahoe")
	my check(report, "branchForMajor(14) is unsupported", my branchForMajor(14) is "unsupported")
	my check(report, "usesDeepLink: 15 and 26 keep the iCloud pane and card", not my usesDeepLink(15) and not my usesDeepLink(26))
	my check(report, "usesDeepLink: 27 and newer open the deep link", my usesDeepLink(27) and my usesDeepLink(28))
	-- Accessibility.
	my check(report, "isAccessibilityError: -25211 and -1719 mean no Accessibility; a timeout or a missing process does not", my isAccessibilityError(-25211) and my isAccessibilityError(-1719) and not my isAccessibilityError(-1712) and not my isAccessibilityError(-1728))
	my check(report, "accessibilityFailure: from Alfred it names Alfred, from a terminal the app that runs osascript", (my accessibilityFailure(true)) starts with "Failed: Alfred needs Accessibility permission" and (my accessibilityFailure(false)) starts with "Failed: the app that runs osascript")
	my check(report, "accessibilityFailure: both lines name the Accessibility pane and fit on one line", (my accessibilityFailure(true)) contains "Privacy & Security > Accessibility" and (my accessibilityFailure(false)) contains "Privacy & Security > Accessibility" and (my accessibilityFailure(true)) does not contain linefeed)
	set t0 to current date
	my check(report, "accessibilityGranted returns a boolean within its 5 s bound", class of (my accessibilityGranted()) is boolean and ((current date) - t0) ≤ 6)
	-- Deep link.
	set linkInfo to my resolveLink()
	my check(report, "resolveLink finds a System Settings deep link (" & (item 2 of linkInfo) & ")", (item 1 of linkInfo) starts with "x-apple.systempreferences:")
	my check(report, "info.plist declares the " & kLinkVariable & " workflow variable", (my configDefault(my workflowDir() & "/info.plist", kLinkVariable)) starts with "x-apple.systempreferences:")
	my check(report, "configDefault of an unknown variable is \"\"", my configDefault(my workflowDir() & "/info.plist", "no_such_variable") is "")
	my check(report, "plistValue of a missing file is \"\"", my plistValue("/nonexistent/prefs.plist", kLinkVariable) is "")
	-- Arguments: from a terminal (no mode variable) and from Alfred (mode variable set).
	my check(report, "parseArgs: a bare label creates (v2.0 form)", my parseArgs({"Shop"}, "") = {"create", "Shop"})
	my check(report, "parseArgs: --create <label>", my parseArgs({"--create", "Shop"}, "") = {"create", "Shop"})
	my check(report, "parseArgs: no arguments give an empty label", my parseArgs({}, "") = {"create", ""} and my parseArgs({"--create"}, "") = {"create", ""})
	my check(report, "parseArgs: --view <query> trims the query", my parseArgs({"--view", "  net flix "}, "") = {"view", "net flix"})
	my check(report, "parseArgs: --view alone opens the sheet", my parseArgs({"--view"}, "") = {"view", ""})
	my check(report, "parseArgs: an unquoted label or query is joined, not cut at the first word", my parseArgs({"My", "Label"}, "") = {"create", "My Label"} and my parseArgs({"--create", "My", "Label"}, "") = {"create", "My Label"} and my parseArgs({"--view", "net", "flix"}, "") = {"view", "net flix"})
	my check(report, "parseArgs: --selftest, --version, --help, and -h", my parseArgs({"--selftest"}, "") = {"selftest", ""} and my parseArgs({"--version"}, "") = {"version", ""} and my parseArgs({"--help"}, "") = {"help", ""} and my parseArgs({"-h"}, "") = {"help", ""})
	my check(report, "parseArgs from Alfred: hide takes the query as the label, even one that looks like a flag", my parseArgs({"--help"}, "create") = {"create", "--help"} and my parseArgs({}, "create") = {"create", ""})
	my check(report, "parseArgs from Alfred: hide-view trims the query and ignores flags", my parseArgs({" --view x "}, "view") = {"view", "--view x"} and my parseArgs({}, "view") = {"view", ""})
	my check(report, "usageText names both modes and the link variable", (my usageText()) contains "--view" and (my usageText()) contains "--create" and (my usageText()) contains kLinkVariable)
	my check(report, "trimText strips spaces, tabs, and linefeeds", my trimText(" " & tab & "a b" & linefeed) is "a b")
	my check(report, "trimText of blanks is \"\"", my trimText("   ") is "")
	-- View search.
	set t0 to current date
	set probeField to my findSearchField()
	my check(report, "findSearchField never throws and returns within its bound", ((current date) - t0) ≤ 5)
	my check(report, "fieldLookupStep: a text field or search field is the search field", my fieldLookupStep("AXTextField") is "found" and my fieldLookupStep("AXSearchField") is "found")
	my check(report, "fieldLookupStep: the address list and other lists, tables, and outlines are never entered", my fieldLookupStep("AXList") is "skip" and my fieldLookupStep("AXTable") is "skip" and my fieldLookupStep("AXOutline") is "skip")
	my check(report, "fieldLookupStep: leaves (static text, button, link) are never entered", my fieldLookupStep("AXStaticText") is "skip" and my fieldLookupStep("AXButton") is "skip" and my fieldLookupStep("AXLink") is "skip")
	my check(report, "fieldLookupStep: groups, the web area, and scroll areas are entered", my fieldLookupStep("AXGroup") is "enter" and my fieldLookupStep("AXWebArea") is "enter" and my fieldLookupStep("AXScrollArea") is "enter")
	my check(report, "typeQueryPlan: without focus no keys and no success, even when the write stuck", my typeQueryPlan(true, false, true) is "no focus" and my typeQueryPlan(false, false, true) is "no focus")
	my check(report, "typeQueryPlan: no keys while System Settings is not in front", my typeQueryPlan(true, true, false) is "not in front")
	my check(report, "typeQueryPlan: focused, write stuck → nudge; write lost → type", my typeQueryPlan(true, true, true) is "nudge" and my typeQueryPlan(false, true, true) is "type")
	my check(report, "searchCheck: the query is a match; an emptied or doubled query is not; a failed read is unreadable", my searchCheck("net", "net") is "match" and my searchCheck("", "net") is "mismatch" and my searchCheck("netnet", "net") is "mismatch" and my searchCheck(missing value, "net") is "unreadable")
	my check(report, "searchFieldValue never throws: missing value for a non-element", my searchFieldValue(missing value) is missing value)
	-- Failure line, with the capture counted and skipped (captureSkipped).
	set navLog to {"step one"}
	set navStart to missing value
	set captureCount to 0
	set failLine to my diagnosisFailure("boom")
	my check(report, "diagnosisFailure: one capture and a one-line Failed: with the issue link", captureCount is 1 and failLine starts with "Failed: boom. " and failLine contains kIssuesUrl and failLine does not contain linefeed)
	my check(report, "contentGroupIndexFor(15) is 2 (Sequoia content column)", my contentGroupIndexFor(15) is 2)
	my check(report, "contentGroupIndexFor(26) is 3 (Tahoe content column)", my contentGroupIndexFor(26) is 3)
	my check(report, "contentGroupIndexFor(27) is 3 (newer versions use the newest layout)", my contentGroupIndexFor(27) is 3)
	my check(report, "kHideMyEmailTileIds has the English id", "six-pack-card-Hide My Email" is in kHideMyEmailTileIds)
	my check(report, "kHideMyEmailTileIds has the German id with U+2011", ("six-pack-card-E" & (character id 8209) & "Mail-Adresse verbergen") is in kHideMyEmailTileIds)
	my check(report, "kHideMyEmailTileIds has the German id with ASCII hyphen", "six-pack-card-E-Mail-Adresse verbergen" is in kHideMyEmailTileIds)
	my check(report, "every tile id starts with kTilePrefix", my allStartWith(kHideMyEmailTileIds, kTilePrefix))
	set navLog to {}
	set navStart to missing value
	my navNote("first")
	my navNote("second")
	my check(report, "navNote/navLogText join with linefeed", my navLogText() is "first" & linefeed & "second")
	set navLog to {}
	set navStart to current date
	my navNote("x")
	my check(report, "navNote prefixes elapsed seconds while navStart is set", my navLogText() starts with "[+" and my navLogText() ends with "s] x")
	set navLog to {}
	set navStart to missing value
	my check(report, "settingsGone returns a boolean", class of (my settingsGone()) is boolean)
	my check(report, "afterPress: target up → done", my afterPress(true, false, 1) is "done")
	my check(report, "afterPress: something opening → wait, never press again", my afterPress(false, true, 1) is "wait")
	my check(report, "afterPress: something opening on the last press → still wait", my afterPress(false, true, kMaxPresses) is "wait")
	my check(report, "afterPress: nothing happened → press again", my afterPress(false, false, 1) is "press again")
	my check(report, "afterPress: nothing happened after kMaxPresses → give up", my afterPress(false, false, kMaxPresses) is "give up")
	set t0 to current date
	set sheetSeen to my waitForHideMyEmailSheet(3)
	my check(report, "waitForHideMyEmailSheet(3) returns a boolean within 3 s", class of sheetSeen is boolean and ((current date) - t0) ≤ 3)
	my check(report, "labelFieldSheet never throws and returns an integer", class of (my labelFieldSheet()) is integer)
	set t0 to current date
	set sheetSeen to my secondSheetOpening()
	my check(report, "secondSheetOpening returns a boolean within its 2 s bound", class of sheetSeen is boolean and ((current date) - t0) ≤ 3)
	set probeBtn to my tahoeNamedCreateButton()
	set probeBtn to my tahoeFirstButton()
	my check(report, "tahoeNamedCreateButton / tahoeFirstButton never throw", true)
	set t0 to current date
	set sheetSeen to my sheetOpening()
	my check(report, "sheetOpening returns a boolean within its 2 s bound", class of sheetSeen is boolean and ((current date) - t0) ≤ 3)
	my check(report, "firstTextIn is best effort: returns \"\" on a non-element", my firstTextIn(missing value) is "")
	my check(report, "hideMyEmailCandidates returns a list even without System Settings", class of (my hideMyEmailCandidates(2)) is list)
	my check(report, "looksLikeAddress accepts x.y@icloud.com", my looksLikeAddress("x.y@icloud.com"))
	my check(report, "looksLikeAddress rejects plain text", not my looksLikeAddress("hello world"))
	my check(report, "looksLikeAddress rejects text with spaces", not my looksLikeAddress("a b@icloud.com"))
	my check(report, "looksLikeAddress rejects empty", not my looksLikeAddress(""))
	my check(report, "looksLikeAddress rejects text with a linefeed", not my looksLikeAddress("a@b.c" & linefeed & "d@e.f"))
	my check(report, "looksLikeAddress rejects a CR, a tab, or another control character", not my looksLikeAddress("a@b.c" & (character id 13)) and not my looksLikeAddress("a@b.c" & tab & "x") and not my looksLikeAddress("a@b" & (character id 1) & ".c"))
	my check(report, "looksLikeAddress rejects a missing local part, two @, and a dot at either end of the domain", not my looksLikeAddress("@.") and not my looksLikeAddress("@b.c") and not my looksLikeAddress("a@b@c.d") and not my looksLikeAddress("a@.bc") and not my looksLikeAddress("a@bc."))
	my check(report, "looksLikeAddress rejects text longer than any address", not my looksLikeAddress((my repeatText("a", 250)) & "@b.cd"))
	my check(report, "createOutcome: a new address on the clipboard is success", my createOutcome("old", "x.y@icloud.com", "") is "")
	my check(report, "createOutcome: an address that only changed case is new", my createOutcome("X.Y@icloud.com", "x.y@icloud.com", "") is "")
	my check(report, "createOutcome: an unchanged clipboard, with and without an address on the sheet", my createOutcome("a@b.c", "a@b.c", "") is "the flow finished but the clipboard did not change" and my createOutcome("a@b.c", "a@b.c", "s@b.c") is "the address s@b.c was shown but nothing new was copied to the clipboard")
	my check(report, "createOutcome: a clipboard that changed to something that is not an address says so", my createOutcome("old", "Shop", "") is "the flow finished but the clipboard holds no address" and my createOutcome("old", "Shop", "s@b.c") is "the address s@b.c was shown but the clipboard holds no address")
	my check(report, "addressShownIn is best effort: returns \"\" instead of throwing on a non-element", my addressShownIn(missing value) is "")
	my check(report, "name tables are non-empty", ((count of kCreateNames) > 0 and (count of kContinueNames) > 0 and (count of kCopyNames) > 0 and (count of kDoneNames) > 0))
	my check(report, "scriptDir() is a directory", my fileExists(my scriptDir(), "-d"))
	my check(report, "diagnose.applescript sits next to this script", my fileExists(my scriptDir() & "/diagnose.applescript", "-f"))
	my check(report, "info.plist sits in workflowDir()", my fileExists(my workflowDir() & "/info.plist", "-f"))
	my check(report, "clipboardText() returns text", class of (my clipboardText()) is text)

	set fails to 0
	repeat with ln in report
		if (ln as text) starts with "FAIL" then set fails to fails + 1
	end repeat
	set AppleScript's text item delimiters to linefeed
	set body to report as text
	set AppleScript's text item delimiters to ""
	if fails is 0 then return body & linefeed & "SELFTEST PASS (" & (count of report) & " checks)"
	return body & linefeed & "SELFTEST FAIL (" & fails & " of " & (count of report) & " checks)"
end runSelfTest

on check(report, label, cond)
	if cond then
		set end of report to "PASS " & label
	else
		set end of report to "FAIL " & label
	end if
end check

on fileExists(posixPath, testFlag)
	return (do shell script "test " & testFlag & " " & quoted form of posixPath & " && echo yes || echo no") is "yes"
end fileExists

on repeatText(t, n)
	set s to ""
	repeat n times
		set s to s & t
	end repeat
	return s
end repeatText

on allStartWith(textList, prefix)
	repeat with t in textList
		if (t as text) does not start with prefix then return false
	end repeat
	return (count of textList) > 0
end allStartWith

----------------------------------------------------------------------
-- ENVIRONMENT
----------------------------------------------------------------------

on majorVersion()
	return (do shell script "sw_vers -productVersion | cut -d. -f1") as integer
end majorVersion

-- 15 → Sequoia branch. 26 and anything newer → Tahoe branch (newest known layout). Older → unsupported.
on branchForMajor(major)
	if major ≥ 26 then return "tahoe"
	if major is 15 then return "sequoia"
	return "unsupported"
end branchForMajor

-- True unless System Events refuses this process's UI reads for lack of the Accessibility permission, which macOS
-- grants per app: Alfred, or the terminal app that runs osascript. Without it every UI read fails, and the waits,
-- which treat a failed read as "not on screen yet", end in a 10 s timeout that names the wrong step ("Timeout
-- waiting for System Settings window"). The probe reads the Dock, which always runs. Any other error (no Dock
-- process, a timeout) counts as granted, so this check never blocks a run that would work.
on accessibilityGranted()
	try
		with timeout of 5 seconds
			tell application "System Events" to count UI elements of application process "Dock"
		end timeout
	on error number errNum
		return not my isAccessibilityError(errNum)
	end try
	return true
end accessibilityGranted

-- Pure: true for the error numbers of a UI read without the Accessibility permission ("osascript is not allowed
-- assistive access"): -25211 on macOS 27, -1719 on older releases.
on isAccessibilityError(errNum)
	return errNum is in {-25211, -1719}
end isAccessibilityError

-- Pure: the Failed: line for a missing Accessibility permission. fromAlfred: the run came from Alfred, which then
-- needs the permission; from a terminal it is the terminal app. An Alfred upgrade can leave a stale entry that is
-- on but no longer works, hence the remove-and-add hint.
on accessibilityFailure(fromAlfred)
	set paneName to "System Settings > Privacy & Security > Accessibility"
	if fromAlfred then return "Failed: Alfred needs Accessibility permission to click through System Settings. Turn on Alfred under " & paneName & " (if it is already on, remove it and add it again), then try again."
	return "Failed: the app that runs osascript (for example your terminal app) needs Accessibility permission to click through System Settings. Turn it on under " & paneName & ", then try again."
end accessibilityFailure

-- Directory this script lives in (works from Alfred External Script and from `osascript path`).
on scriptDir()
	try
		set p to POSIX path of (path to me)
		return do shell script "dirname " & quoted form of p
	on error
		return (do shell script "pwd") & "/src"
	end try
end scriptDir

-- The workflow folder (holds info.plist and, once the workflow is configured in Alfred, prefs.plist).
on workflowDir()
	return do shell script "dirname " & quoted form of my scriptDir()
end workflowDir

-- Pure: t without leading and trailing spaces, tabs, linefeeds, and returns.
on trimText(t)
	set t to t as text
	set blanks to {space, tab, linefeed, character id 13}
	repeat while t is not "" and (character 1 of t) is in blanks
		if (length of t) is 1 then return ""
		set t to text 2 thru -1 of t
	end repeat
	repeat while t is not "" and (character -1 of t) is in blanks
		if (length of t) is 1 then return ""
		set t to text 1 thru -2 of t
	end repeat
	return t
end trimText

----------------------------------------------------------------------
-- CLIPBOARD
----------------------------------------------------------------------

on clipboardText()
	try
		return (the clipboard as text)
	on error
		return ""
	end try
end clipboardText

-- Pure: one local part, one "@", and a domain with a dot inside it; no blank or control character anywhere.
-- Longer than 254 characters (the longest valid address) is not an address, which also keeps a large clipboard
-- from being scanned.
on looksLikeAddress(t)
	set t to t as text
	if t is "" or (length of t) > 254 then return false
	repeat with n from 1 to 32
		if t contains (character id n) then return false
	end repeat
	if t contains (character id 127) then return false
	set AppleScript's text item delimiters to "@"
	set parts to text items of t
	set AppleScript's text item delimiters to ""
	if (count of parts) is not 2 then return false
	set domainPart to item 2 of parts
	if (item 1 of parts) is "" or domainPart does not contain "." then return false
	if domainPart starts with "." or domainPart ends with "." then return false
	return true
end looksLikeAddress

-- Pure: why a finished create flow did not succeed, "" when it did (a new address is on the clipboard).
-- Compared with case: a clipboard that only changed case still changed.
on createOutcome(clipBefore, clipAfter, shownAddress)
	considering case
		set unchanged to (clipAfter is clipBefore)
	end considering
	if not unchanged and my looksLikeAddress(clipAfter) then return ""
	if unchanged then
		if shownAddress is not "" then return "the address " & shownAddress & " was shown but nothing new was copied to the clipboard"
		return "the flow finished but the clipboard did not change"
	end if
	if shownAddress is not "" then return "the address " & shownAddress & " was shown but the clipboard holds no address"
	return "the flow finished but the clipboard holds no address"
end createOutcome

----------------------------------------------------------------------
-- WAITS AND LOOKUPS
----------------------------------------------------------------------

-- First element in `candidates` (a list of buttons) whose title or description is in nameList, else missing value.
-- Bounded to 2 s total and never throws (Sequoia calls this unguarded).
on pickNamed(candidates, nameList)
	try
		with timeout of 2 seconds
			tell application "System Events"
				repeat with b in candidates
					try
						if (name of b) is in nameList then return contents of b
					end try
					try
						if (description of b) is in nameList then return contents of b
					end try
				end repeat
			end tell
		end timeout
	end try
	return missing value
end pickNamed

-- The Tahoe sheet's main group (AXLandmarkMain): group 1 of group 1 of group 1 of UI element 1 of scroll area 1.
-- Each lookup is one bounded read and never throws.
on tahoeNamedCreateButton()
	try
		with timeout of 2 seconds
			tell application "System Events" to tell application process "System Settings"
				tell group 1 of group 1 of group 1 of UI element 1 of scroll area 1 of sheet 1 of window 1
					return my pickNamed(buttons, kCreateNames)
				end tell
			end tell
		end timeout
	end try
	return missing value
end tahoeNamedCreateButton

-- Positional fallback for untranslated locales: the first button of the main group. On 26.7 that is Create
-- ("UI element 4 | button 1"); UI element 5 is group 3 (the options pop-up), which v1.2's index pointed at.
on tahoeFirstButton()
	try
		with timeout of 2 seconds
			tell application "System Events" to tell application process "System Settings"
				tell group 1 of group 1 of group 1 of UI element 1 of scroll area 1 of sheet 1 of window 1
					if (exists button 1) then return button 1
				end tell
			end tell
		end timeout
	end try
	return missing value
end tahoeFirstButton

-- Index of the sheet that holds the label field (on 26.6.x the create dialog can be sheet 2, PR #7), 0 if none.
on labelFieldSheet()
	try
		with timeout of 2 seconds
			tell application "System Events" to tell application process "System Settings"
				repeat with s from 1 to (count of sheets of window 1)
					if (exists text field 1 of group 4 of group 1 of group 1 of UI element 1 of scroll area 1 of sheet s of window 1) then return s
				end repeat
			end tell
		end timeout
	end try
	return 0
end labelFieldSheet

-- Polls labelFieldSheet for up to maxTicks x 0.1 s (wall clock too). 0 on timeout.
on waitForLabelField(maxTicks)
	set t0 to current date
	repeat maxTicks times
		set s to my labelFieldSheet()
		if s > 0 then return s
		if ((current date) - t0) > (maxTicks / 10) then return 0
		delay 0.1
	end repeat
	return 0
end waitForLabelField

-- After a Create press: true while a second sheet is up (the create dialog on 26.6.x, PR #7), and — like
-- sheetOpening — when the read runs out of its 2 s (-1712): a busy app is waited for, never pressed again.
-- Other errors (process not there, -1728) are false.
on secondSheetOpening()
	try
		with timeout of 2 seconds
			tell application "System Events" to tell application process "System Settings"
				return (count of sheets of window 1) > 1
			end tell
		end timeout
	on error number errNum
		if errNum is -1712 then return true
	end try
	return false
end secondSheetOpening

-- Best effort: first static text under `axContainer` whose value looks like an address. "" if none.
-- The parameter must NOT be named `container`: that is System Events terminology and would shadow the
-- parameter inside the tell block below, making this handler always return "".
on addressShownIn(axContainer)
	try
		with timeout of 5 seconds
			tell application "System Events"
				repeat with el in (entire contents of axContainer)
					try
						if (role of el) is "AXStaticText" then
							set v to value of el
							if v is not missing value and my looksLikeAddress(v as text) then return v as text
						end if
					end try
				end repeat
			end tell
		end timeout
	end try
	return ""
end addressShownIn

-- Index-aware: on Tahoe 26.6.x the create dialog can be sheet 2, so callers pass the sheet they work on.
on sheetOpen(sheetIndex)
	tell application "System Events" to tell application process "System Settings"
		return (exists sheet sheetIndex of window 1)
	end tell
end sheetOpen

----------------------------------------------------------------------
-- SYSTEM SETTINGS LIFECYCLE
----------------------------------------------------------------------

-- LaunchServices can report a dying instance as gone while its process still answers System Events; ask both.
-- pgrep -U: only this user's process counts — another logged-in user's instance is out of killall's reach.
on settingsGone()
	if application "System Settings" is running then return false
	return (do shell script "pgrep -x -U \"$(id -u)\" 'System Settings' >/dev/null && echo alive || echo gone") is "gone"
end settingsGone

-- Polls settingsGone every 0.1 s for up to `ticks` ticks. Returns at once when System Settings is not running.
on waitUntilGone(ticks)
	repeat ticks times
		if my settingsGone() then return true
		delay 0.1
	end repeat
	return my settingsGone()
end waitUntilGone

-- Graceful quit first (lets a finished sheet commit). With force (create), then killall, then kill -9: a hung
-- instance ignores SIGTERM, and the next launch would otherwise activate into it while it dies (-1728 on the
-- process). Without force (view), the graceful quit is all: a view must not discard what the user has open.
-- Returns true once System Settings is gone.
on quitSystemSettings(force)
	if my settingsGone() then return true
	my askSettingsToQuit()
	if my waitUntilGone(20) then return true
	if not force then return false
	my killSettings("")
	if my waitUntilGone(30) then return true
	my killSettings("-9")
	return my waitUntilGone(20)
end quitSystemSettings

on askSettingsToQuit()
	try
		with timeout of 3 seconds
			tell application "System Settings" to quit
		end timeout
	end try
end askSettingsToQuit

-- signalFlag: "" for SIGTERM, "-9" for SIGKILL.
on killSettings(signalFlag)
	do shell script "killall " & signalFlag & " 'System Settings' 2>/dev/null || true"
end killSettings

-- Sequoia 15 and Tahoe 26: launch (System Settings already quit by the caller), front, wait until System Events
-- sees the process. The pane is opened by openICloudPane, which also waits for the iCloud+ grid instead of
-- trusting `exists window 1`.
on launchSystemSettings()
	tell application "System Settings"
		activate
		delay 0.5
	end tell
	set started to false
	repeat with i from 1 to kMaxTicks
		try
			tell application "System Events" to set started to (exists application process "System Settings")
		end try
		if started then exit repeat
		my waitTick(i, "System Settings to start")
	end repeat
	my navNote("System Settings started")
end launchSystemSettings

----------------------------------------------------------------------
-- FAILURE DIAGNOSIS
----------------------------------------------------------------------

-- Runs diagnose.applescript in capture mode (no UI changes) and returns a one-line note for the notification.
on captureDiagnosis(context)
	set captureCount to captureCount + 1
	if captureSkipped then return "(diagnosis skipped: self-test)"
	try
		set diagPath to my scriptDir() & "/diagnose.applescript"
		if not my fileExists(diagPath, "-f") then return "No diagnosis file was written (diagnose.applescript is missing)."
		return do shell script "/usr/bin/osascript " & quoted form of diagPath & " --capture " & quoted form of context
	on error e
		return "No diagnosis file was written (" & e & ")."
	end try
end captureDiagnosis
