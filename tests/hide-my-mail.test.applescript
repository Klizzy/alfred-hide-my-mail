#!/usr/bin/osascript
-- Flow tests for src/hide-my-mail.applescript. Headless: no System Settings, no iCloud, no clipboard writes.
--
-- The --selftest inside the script pins its pure helpers. This file covers what the self-test cannot reach: the
-- orchestration between them (the card press-and-retry loop, the quit escalation, the success rule of create,
-- the order of diagnosis and quit, the deep-link retry, and the `on run` line that reads hide_my_email_mode).
--
-- How: the script is compiled and loaded as a library. Each test builds a fake script object whose parent is a
-- fresh copy of it. The fake overrides the handlers that touch the GUI, the clipboard, or the shell, and the real
-- handler under test reaches those overrides through `my`. Bare property references in the library resolve to
-- the library's own properties, so a test can shorten a wait (set kMaxTicks of f to 2) or read navLog of f.
--
-- Rule for new tests: fake every handler that would launch System Settings, open a link, send a key, kill a
-- process, or write the Desktop diagnosis. Read-only System Events probes (as in --selftest) are allowed.
--
-- Usage: osascript tests/hide-my-mail.test.applescript [repo root]
-- Last line: "TESTS PASS (n checks)" or "TESTS FAIL (k of n checks)".

property results : {}
property srcScpt : "" -- compiled copy of the script under test
property selfScpt : "" -- compiled copy of this file, for the subprocess tests
property workDir : ""
property kSubEnvClear : "/usr/bin/env -u hide_my_email_mode -u hide_my_email_url -u alfred_version "

on run argv
	if (count of argv) ≥ 1 and (item 1 of argv) is "--sub" then return my subRun(argv)

	if (count of argv) ≥ 1 then
		set repoRoot to item 1 of argv
	else
		set repoRoot to do shell script "cd \"$(dirname " & quoted form of POSIX path of (path to me) & ")/..\" && pwd"
	end if
	set workDir to do shell script "mktemp -d -t hmm-flow"
	set srcScpt to workDir & "/hide-my-mail.scpt"
	set selfScpt to workDir & "/harness.scpt"
	do shell script "osacompile -o " & quoted form of srcScpt & " " & quoted form of (repoRoot & "/src/hide-my-mail.applescript")
	do shell script "osacompile -o " & quoted form of selfScpt & " " & quoted form of (repoRoot & "/tests/hide-my-mail.test.applescript")

	set results to {}
	-- The resolveLink and `on run` tests set these per case; an inherited value would change their results.
	my check("environment: hide_my_email_mode and hide_my_email_url are unset (tests/headless.sh clears them)", (system attribute "hide_my_email_mode") is "" and (system attribute "hide_my_email_url") is "")
	repeat with groupName in {"pure", "prepareRun", "routing", "create", "view", "searchSheet", "typeQuery", "waits", "bringToFront", "quit", "tile", "deepLink", "capture", "resolveLink", "runGlue"}
		set groupName to groupName as text
		try
			if groupName is "pure" then my testPure()
			if groupName is "prepareRun" then my testPrepareRun()
			if groupName is "routing" then my testRouting()
			if groupName is "create" then my testCreate()
			if groupName is "view" then my testView()
			if groupName is "searchSheet" then my testSearchSheet()
			if groupName is "typeQuery" then my testTypeQuery()
			if groupName is "waits" then my testWaits()
			if groupName is "bringToFront" then my testBringToFront()
			if groupName is "quit" then my testQuit()
			if groupName is "tile" then my testTile()
			if groupName is "deepLink" then my testDeepLink()
			if groupName is "capture" then my testCapture()
			if groupName is "resolveLink" then my testResolveLink()
			if groupName is "runGlue" then my testRunGlue()
		on error errMsg number errNum
			my check(groupName & " group ran to the end (stopped at error " & errNum & ": " & errMsg & ")", false)
		end try
	end repeat
	do shell script "rm -rf " & quoted form of workDir
	return my summary()
end run

----------------------------------------------------------------------
-- FAKES
----------------------------------------------------------------------

on newLib()
	return load script (POSIX file srcScpt)
end newLib

-- Base of every fake: a call log on top of a fresh library copy.
on newRecorder()
	set lib to my newLib()
	script Recorder
		property parent : lib
		property calls : {}
		on logCall(s)
			set end of calls to s as text
		end logCall
	end script
	return Recorder
end newRecorder

-- createAddress, viewAddresses, prepareRun, openHideMyEmailSheet: everything below them is faked.
on newFlowFake()
	set rec to my newRecorder()
	script FlowFake
		property parent : rec
		property fakeMajor : 26
		property fakeLink : {"x-apple.systempreferences:test", "test"}
		property clipSeq : {"clipboard before"} -- one item per clipboardText call; the last one repeats
		property quitResults : {true}
		property openError : ""
		property runError : ""
		property shown : ""
		property captureNote : "Diagnosis saved to ~/Desktop/hide-my-mail-diagnosis.txt."
		property lastContext : ""
		property searchResult : "SEARCHED"
		property useRealOpen : false -- the routing tests run the real openHideMyEmailSheet over the fakes below
		property axGranted : true -- accessibilityGranted; true keeps the flows running where Accessibility is off (CI)
		on majorVersion()
			return fakeMajor
		end majorVersion
		on accessibilityGranted()
			return axGranted
		end accessibilityGranted
		on resolveLink()
			my logCall("resolveLink")
			return fakeLink
		end resolveLink
		on clipboardText()
			set v to item 1 of clipSeq
			if (count of clipSeq) > 1 then set clipSeq to rest of clipSeq
			return v
		end clipboardText
		on quitSystemSettings(force)
			my logCall("quit " & force)
			set v to item 1 of quitResults
			if (count of quitResults) > 1 then set quitResults to rest of quitResults
			return v
		end quitSystemSettings
		on openHideMyEmailSheet(major)
			if useRealOpen then return continue openHideMyEmailSheet(major)
			my logCall("open " & major)
			if openError is not "" then error openError
		end openHideMyEmailSheet
		on runTahoe(labelText)
			my logCall("runTahoe " & labelText)
			if runError is not "" then error runError
			return shown
		end runTahoe
		on runSequoia(labelText)
			my logCall("runSequoia " & labelText)
			if runError is not "" then error runError
			return shown
		end runSequoia
		on searchSheet(queryText, major)
			my logCall("search " & queryText & " on " & major)
			return searchResult
		end searchSheet
		on captureDiagnosis(context)
			my logCall("capture")
			set lastContext to context
			return captureNote
		end captureDiagnosis
		-- openHideMyEmailSheet's own steps, for the routing tests (which call the real openHideMyEmailSheet).
		on openSheetByLink()
			my logCall("link")
		end openSheetByLink
		on launchSystemSettings()
			my logCall("launch")
		end launchSystemSettings
		on openICloudPane(contentGroupIndex)
			my logCall("pane " & contentGroupIndex)
		end openICloudPane
		on pressHideMyEmailTile(contentGroupIndex, useAXPress)
			my logCall("tile " & contentGroupIndex & " " & useAXPress)
			return "six-pack-card-Hide My Email"
		end pressHideMyEmailTile
	end script
	return FlowFake
end newFlowFake

-- searchSheet and the waits: the lookups are faked, the loops are real.
on newSearchFake()
	set rec to my newRecorder()
	script SearchFake
		property parent : rec
		property fieldSeq : {"FIELD"} -- findSearchField / waitForSearchField results; the last one repeats
		property typeError : ""
		property typeResult : "match" -- what typeQuery returns: "match" or "unreadable"
		property sheetSeq : {false} -- hideMyEmailSheetOpen results
		property labelSeq : {0} -- labelFieldSheet results
		property gridSeq : {{}} -- hideMyEmailCandidates results
		property frontSeq : {true} -- settingsFrontmost results
		property useRealWait : false
		on waitForSearchField(maxTicks)
			if useRealWait then return continue waitForSearchField(maxTicks)
			my logCall("wait " & maxTicks)
			return item 1 of fieldSeq
		end waitForSearchField
		on findSearchField()
			my logCall("find")
			set v to item 1 of fieldSeq
			if (count of fieldSeq) > 1 then set fieldSeq to rest of fieldSeq
			return v
		end findSearchField
		on typeQuery(searchField, queryText)
			my logCall("type " & searchField & " " & queryText)
			if typeError is not "" then error typeError
			return typeResult
		end typeQuery
		on hideMyEmailSheetOpen()
			my logCall("sheet?")
			set v to item 1 of sheetSeq
			if (count of sheetSeq) > 1 then set sheetSeq to rest of sheetSeq
			return v
		end hideMyEmailSheetOpen
		on labelFieldSheet()
			my logCall("label?")
			set v to item 1 of labelSeq
			if (count of labelSeq) > 1 then set labelSeq to rest of labelSeq
			return v
		end labelFieldSheet
		on hideMyEmailCandidates(contentGroupIndex)
			my logCall("grid")
			set v to item 1 of gridSeq
			if (count of gridSeq) > 1 then set gridSeq to rest of gridSeq
			return v
		end hideMyEmailCandidates
		on settingsFrontmost()
			set v to item 1 of frontSeq
			if (count of frontSeq) > 1 then set frontSeq to rest of frontSeq
			return v
		end settingsFrontmost
		on askSettingsToFront()
			my logCall("ask front")
		end askSettingsToFront
	end script
	return SearchFake
end newSearchFake

-- typeQuery: the real handler and its guards run; the System Events work below it is faked, so no key is ever sent.
on newTypeFake()
	set rec to my newRecorder()
	script TypeFake
		property parent : rec
		property frontSeq : {true} -- bringSettingsToFront results; the last one repeats
		property writeResult : {true, true} -- writeSearchField: {write stuck, field focused}
		property valueSeq : {"net"} -- searchFieldValue results; the last one repeats
		on bringSettingsToFront()
			my logCall("front")
			set v to item 1 of frontSeq
			if (count of frontSeq) > 1 then set frontSeq to rest of frontSeq
			return v
		end bringSettingsToFront
		on writeSearchField(searchField, queryText)
			my logCall("write " & queryText)
			return writeResult
		end writeSearchField
		on sendSearchKeys(plan, queryText)
			my logCall("keys " & plan & " " & queryText)
		end sendSearchKeys
		on searchFieldValue(searchField)
			my logCall("read")
			set v to item 1 of valueSeq
			if (count of valueSeq) > 1 then set valueSeq to rest of valueSeq
			return v
		end searchFieldValue
	end script
	return TypeFake
end newTypeFake

-- quitSystemSettings and waitUntilGone: the process checks and signals are faked.
on newQuitFake()
	set rec to my newRecorder()
	script QuitFake
		property parent : rec
		property goneSeq : {false} -- settingsGone results
		property waitResults : {false} -- waitUntilGone results
		property useRealWaitUntilGone : false
		on settingsGone()
			my logCall("gone?")
			set v to item 1 of goneSeq
			if (count of goneSeq) > 1 then set goneSeq to rest of goneSeq
			return v
		end settingsGone
		on askSettingsToQuit()
			my logCall("ask quit")
		end askSettingsToQuit
		on waitUntilGone(ticks)
			if useRealWaitUntilGone then return continue waitUntilGone(ticks)
			my logCall("wait " & ticks)
			set v to item 1 of waitResults
			if (count of waitResults) > 1 then set waitResults to rest of waitResults
			return v
		end waitUntilGone
		on killSettings(signalFlag)
			my logCall("kill [" & signalFlag & "]")
		end killSettings
	end script
	return QuitFake
end newQuitFake

-- pressHideMyEmailTile. A fake card is text "<AXIdentifier>#<render>": the same id on a later render is a new
-- element, as after the cold-start redraw.
on newTileFake()
	set rec to my newRecorder()
	script TileFake
		property parent : rec
		property gridSeq : {{"six-pack-card-Hide My Email#1"}} -- one card list per grid read; the last one repeats
		property sheetSeq : {true} -- waitForHideMyEmailSheet results
		property openingSeq : {false} -- sheetOpening results
		property pressErrors : {} -- press numbers that throw -10000
		property shapeIds : {} -- pass 2: ids whose sheet has the Hide My Email shape
		property pressed : {}
		property lastPressedId : ""
		on hideMyEmailCandidates(contentGroupIndex)
			set v to item 1 of gridSeq
			if (count of gridSeq) > 1 then set gridSeq to rest of gridSeq
			return v
		end hideMyEmailCandidates
		on tileId(b)
			set s to (contents of b) as text
			set AppleScript's text item delimiters to "#"
			set idPart to text item 1 of s
			set AppleScript's text item delimiters to ""
			return idPart
		end tileId
		on pressTile(b, useAXPress)
			set end of pressed to (contents of b) as text
			set lastPressedId to my tileId(b)
			my logCall("press " & ((contents of b) as text) & " ax " & useAXPress)
			if (count of pressed) is in pressErrors then error "lost press" number -10000
		end pressTile
		on waitForHideMyEmailSheet(maxTicks)
			my logCall("wait " & maxTicks)
			set v to item 1 of sheetSeq
			if (count of sheetSeq) > 1 then set sheetSeq to rest of sheetSeq
			return v
		end waitForHideMyEmailSheet
		on sheetOpening()
			my logCall("opening?")
			set v to item 1 of openingSeq
			if (count of openingSeq) > 1 then set openingSeq to rest of openingSeq
			return v
		end sheetOpening
		on anySheetOpen()
			return true
		end anySheetOpen
		on sheetFirstText()
			return "fake sheet text"
		end sheetFirstText
		on hideMyEmailSheetOpen()
			return lastPressedId is in shapeIds
		end hideMyEmailSheetOpen
		on dismissSheet()
			my logCall("dismiss")
			return true
		end dismissSheet
		on waitForICloudGrid(contentGroupIndex, maxTicks)
			return true -- never let pass 2 reach its real `reveal pane`
		end waitForICloudGrid
		on waitForSettledGrid(contentGroupIndex)
			my logCall("settle")
		end waitForSettledGrid
		on selectSidebarRow(paneId)
			return true
		end selectSidebarRow
	end script
	return TileFake
end newTileFake

-- openSheetByLink (macOS 27 and later).
on newLinkFake()
	set rec to my newRecorder()
	script LinkFake
		property parent : rec
		property sheetSeq : {true} -- waitForHideMyEmailSheet results
		property openingResult : false
		on openLink(attempt)
			my logCall("open link " & attempt)
		end openLink
		on waitTick(i, stepName)
			-- Never times out: the window probe before it is a real (read-only) System Events read.
		end waitTick
		on windowTitle()
			return "Fake Window"
		end windowTitle
		on waitForHideMyEmailSheet(maxTicks)
			my logCall("wait " & maxTicks)
			set v to item 1 of sheetSeq
			if (count of sheetSeq) > 1 then set sheetSeq to rest of sheetSeq
			return v
		end waitForHideMyEmailSheet
		on sheetOpening()
			my logCall("opening?")
			return openingResult
		end sheetOpening
		on anySheetOpen()
			return false
		end anySheetOpen
		on sheetFirstText()
			return ""
		end sheetFirstText
	end script
	return LinkFake
end newLinkFake

-- captureDiagnosis, diagnosisFailure, resolveLink: the script's folder and the workflow folder are faked.
on newDirFake(dirPath)
	set rec to my newRecorder()
	script DirFake
		property parent : rec
		property fakeDir : dirPath
		on scriptDir()
			return fakeDir
		end scriptDir
		on workflowDir()
			return fakeDir
		end workflowDir
	end script
	return DirFake
end newDirFake

----------------------------------------------------------------------
-- PURE HELPERS (edges the --selftest leaves open)
----------------------------------------------------------------------

on testPure()
	set f to my newLib()
	set cr to character id 13
	my checkEq("trimText: empty stays empty", f's trimText(""), "")
	my checkEq("trimText: one non-blank character is kept", f's trimText("a"), "a")
	my checkEq("trimText: one blank is empty", f's trimText(" "), "")
	my checkEq("trimText: CR and CRLF are blanks too", f's trimText(cr & linefeed & "x" & cr & linefeed), "x")
	my checkEq("trimText: inner blanks are kept", f's trimText("  a " & tab & " b  "), "a " & tab & " b")
	my checkEq("trimText: a number becomes text", f's trimText(42), "42")

	my check("looksLikeAddress accepts a relay address", f's looksLikeAddress("x.y_z-1@privaterelay.appleid.com"))
	my check("looksLikeAddress rejects text without @", not f's looksLikeAddress("x.icloud.com"))
	my check("looksLikeAddress rejects text without a dot", not f's looksLikeAddress("x@icloud"))

	my checkEq("parseArgs from a terminal: --view joins an unquoted query and trims it", f's parseArgs({"--view", "a", "b "}, ""), {"view", "a b"})
	my checkEq("parseArgs from Alfred: only the query is read, even if more arguments came", f's parseArgs({"a", "b"}, "create"), {"create", "a"})
	my checkEq("parseArgs from a terminal: --create keeps the label's own spaces", f's parseArgs({"--create", "  two  words "}, ""), {"create", "  two  words "})
	my checkEq("parseArgs from Alfred: hide keeps the label as typed", f's parseArgs({" Café ✉︎ \"x\" it's "}, "create"), {"create", " Café ✉︎ \"x\" it's "})
	my checkEq("parseArgs from Alfred: hide-view with a blank query only opens the list", f's parseArgs({"   "}, "view"), {"view", ""})
	my checkEq("parseArgs from Alfred: hide-view never runs a flag", f's parseArgs({"--selftest"}, "view"), {"view", "--selftest"})

	my checkEq("branchForMajor(13) is unsupported", f's branchForMajor(13), "unsupported")
	my checkEq("branchForMajor(40) is tahoe (newest known layout)", f's branchForMajor(40), "tahoe")
	my checkEq("afterPress: past kMaxPresses still gives up", f's afterPress(false, false, (kMaxPresses of f) + 1), "give up")

	-- typeQueryPlan, whole truth table: "not in front" wins over "no focus", so no key is ever sent to another app.
	set plans to {}
	repeat with w in {true, false}
		repeat with h in {true, false}
			repeat with i in {true, false}
				set end of plans to f's typeQueryPlan(contents of w, contents of h, contents of i)
			end repeat
		end repeat
	end repeat
	my checkEq("typeQueryPlan truth table (wrote, focus, front)", plans, {"nudge", "not in front", "no focus", "not in front", "type", "not in front", "no focus", "not in front"})

	my checkEq("searchCheck: the query, in any case, is a match", {f's searchCheck("net", "net"), f's searchCheck("NET", "net")}, {"match", "match"})
	my checkEq("searchCheck: an emptied, doubled, or padded query is a mismatch", {f's searchCheck("", "net"), f's searchCheck("netnet", "net"), f's searchCheck("net ", "net")}, {"mismatch", "mismatch", "mismatch"})
	my checkEq("searchCheck: a failed read is unreadable", f's searchCheck(missing value, "net"), "unreadable")

	my checkEq("fieldLookupStep: headings and images are leaves", {f's fieldLookupStep("AXHeading"), f's fieldLookupStep("AXImage")}, {"skip", "skip"})
	my checkEq("fieldLookupStep: an unknown role is entered", f's fieldLookupStep("AXSomethingNew"), "enter")
	my check("every kNoDescendRoles role is skipped", my allMap(f, kNoDescendRoles of f, "skip"))
end testPure

on allMap(f, roles, want)
	repeat with r in roles
		if f's fieldLookupStep(r as text) is not want then return false
	end repeat
	return true
end allMap

----------------------------------------------------------------------
-- prepareRun and openHideMyEmailSheet
----------------------------------------------------------------------

on testPrepareRun()
	set f to my newFlowFake()
	my checkEq("prepareRun(15): ready", f's prepareRun(15), "")
	my checkEq("prepareRun(15): the link is not read below macOS 27", calls of f, {})
	my check("prepareRun starts the navigation clock", (navStart of f) is not missing value)

	set f to my newFlowFake()
	set navLog of f to {"stale line from an earlier run"}
	my checkEq("prepareRun(27): ready with a link", f's prepareRun(27), "")
	my checkEq("prepareRun(27): sets linkUrl", linkUrl of f, "x-apple.systempreferences:test")
	my check("prepareRun(27): a fresh navigation log that says where the link came from", my navTail(f) ends with "link from test: x-apple.systempreferences:test")
	my checkEq("prepareRun(27): the old navigation log is gone", count of (navLog of f), 1)

	set f to my newFlowFake()
	set fakeLink of f to {"", "nowhere"}
	my checkEq("prepareRun(27) without a link", f's prepareRun(27), "Failed: no Hide My Email link set. Add it under Alfred Preferences > Workflows > Hide My Mail > Configure Workflow > Hide My Email link.")

	set f to my newFlowFake()
	my checkEq("prepareRun(14): unsupported, names the version and the old release", f's prepareRun(14), "Failed: Hide My Mail v" & (kVersion of f) & " needs macOS Sequoia 15 or later (this Mac runs macOS 14). On macOS Sonoma 14, use release v.1.1.")

	-- Without Accessibility every UI read fails; the run must stop here with that cause, not time out later.
	set f to my newFlowFake()
	set axGranted of f to false
	set r to f's prepareRun(27)
	my check("prepareRun(27) without Accessibility: the Accessibility line", r is f's accessibilityFailure(true) or r is f's accessibilityFailure(false))
	my checkEq("prepareRun(27) without Accessibility: stops before the link is read", calls of f, {})

	set f to my newFlowFake()
	set axGranted of f to false
	my check("prepareRun(14) without Accessibility: the unsupported line comes first", f's prepareRun(14) starts with "Failed: Hide My Mail v")
end testPrepareRun

on testRouting()
	repeat with pair in {{15, {"launch", "pane 2", "tile 2 false"}}, {26, {"launch", "pane 3", "tile 3 true"}}, {27, {"link"}}, {28, {"link"}}}
		set major to item 1 of pair
		set f to my newFlowFake()
		set useRealOpen of f to true
		f's openHideMyEmailSheet(major)
		my checkEq("openHideMyEmailSheet(" & major & ") takes its version's path", calls of f, item 2 of pair)
	end repeat
end testRouting

----------------------------------------------------------------------
-- createAddress
----------------------------------------------------------------------

on testCreate()
	-- Success needs a new address on the clipboard; System Settings is quit before and after.
	set f to my newFlowFake()
	set fakeMajor of f to 15
	set clipSeq of f to {"old clipboard", "abc.def@icloud.com"}
	my checkEq("create on 15: success line", f's createAddress("Shop"), "Created abc.def@icloud.com and copied it to your clipboard.")
	my checkEq("create on 15: quit, open, Sequoia steps, quit; no diagnosis", calls of f, {"quit true", "open 15", "runSequoia Shop", "quit true"})

	set f to my newFlowFake()
	set clipSeq of f to {"old clipboard", "abc.def@icloud.com"}
	f's createAddress("Shop")
	my checkEq("create on 26: Tahoe steps", calls of f, {"quit true", "open 26", "runTahoe Shop", "quit true"})

	set f to my newFlowFake()
	set fakeMajor of f to 27
	set clipSeq of f to {"old clipboard", "abc.def@icloud.com"}
	f's createAddress("Shop")
	my checkEq("create on 27: link first, then Tahoe steps", calls of f, {"resolveLink", "quit true", "open 27", "runTahoe Shop", "quit true"})

	set f to my newFlowFake()
	set typedLabel to "  it's \"Café\" ✉︎  "
	set clipSeq of f to {"old", "abc@icloud.com"}
	f's createAddress(typedLabel)
	my checkEq("create passes the label through as typed", item 3 of (calls of f), "runTahoe " & typedLabel)

	-- Failures: the diagnosis is captured while System Settings is still up, then System Settings is quit.
	set f to my newFlowFake()
	set clipSeq of f to {"same@icloud.com"}
	set r to f's createAddress("Shop")
	my checkEq("create: an unchanged clipboard is a failure, even when it holds an address", r, "Failed: the flow finished but the clipboard did not change. Diagnosis saved to ~/Desktop/hide-my-mail-diagnosis.txt. Check it before you attach it to a GitHub issue: " & (kIssuesUrl of f))
	my checkEq("create failure: capture before the final quit", calls of f, {"quit true", "open 26", "runTahoe Shop", "capture", "quit true"})

	set f to my newFlowFake()
	set shown of f to "shown.addr@icloud.com"
	set r to f's createAddress("Shop")
	my check("create: an address on the sheet but not on the clipboard names that address", r starts with "Failed: the address shown.addr@icloud.com was shown but nothing new was copied to the clipboard. ")

	set f to my newFlowFake()
	set clipSeq of f to {"old", "Shop"}
	set r to f's createAddress("Shop")
	my check("create: a clipboard that changed to something that is not an address says so", r starts with "Failed: the flow finished but the clipboard holds no address. Diagnosis saved")
	my checkEq("create: ... and is captured before the final quit", calls of f, {"quit true", "open 26", "runTahoe Shop", "capture", "quit true"})

	set f to my newFlowFake()
	set clipSeq of f to {"old", "abc@icloud.com" & (character id 13)}
	my check("create: an address with a trailing CR on the clipboard is not a success", f's createAddress("Shop") starts with "Failed: ")

	set f to my newFlowFake()
	set openError of f to "Timeout waiting for iCloud pane (window: )"
	set r to f's createAddress("Shop")
	my check("create: a navigation error becomes the Failed: line", r starts with "Failed: Timeout waiting for iCloud pane (window: ). Diagnosis saved")
	my checkEq("create: after a navigation error no sheet step runs; capture, then quit", calls of f, {"quit true", "open 26", "capture", "quit true"})
	my check("create: the diagnosis context holds the error and the navigation log", (lastContext of f) starts with ("Failed: Timeout waiting for iCloud pane (window: )" & linefeed & "Navigation log:" & linefeed))

	set f to my newFlowFake()
	set runError of f to "Timeout waiting for label field"
	set r to f's createAddress("Shop")
	my checkEq("create: a sheet-step error is captured, then System Settings is quit", calls of f, {"quit true", "open 26", "runTahoe Shop", "capture", "quit true"})

	set f to my newFlowFake()
	set captureNote of f to "No diagnosis file was written (diagnose.applescript is missing)."
	set r to f's createAddress("Shop")
	my check("create: without a diagnosis file the line asks for the message itself", r ends with ("Please paste this message into a GitHub issue: " & (kIssuesUrl of f)))

	-- Nothing is touched when the run cannot start.
	set f to my newFlowFake()
	set fakeMajor of f to 14
	set r to f's createAddress("Shop")
	my check("create on 14: unsupported line", r starts with "Failed: Hide My Mail v" and r contains "macOS 14")
	my checkEq("create on 14: System Settings and the clipboard are never touched", calls of f, {})

	set f to my newFlowFake()
	set fakeMajor of f to 27
	set fakeLink of f to {"", "nowhere"}
	set r to f's createAddress("Shop")
	my check("create on 27 without a link: the no-link line", r starts with "Failed: no Hide My Email link set.")
	my checkEq("create on 27 without a link: System Settings is never touched", calls of f, {"resolveLink"})

	set f to my newFlowFake()
	set fakeMajor of f to 27
	set axGranted of f to false
	set r to f's createAddress("Shop")
	my check("create without Accessibility: the Accessibility line, not a timeout or a diagnosis", r contains "needs Accessibility permission" and r does not contain "Timeout" and r does not contain "iagnosis")
	my checkEq("create without Accessibility: System Settings is never touched and no diagnosis is captured", calls of f, {})
end testCreate

----------------------------------------------------------------------
-- viewAddresses
----------------------------------------------------------------------

on testView()
	set f to my newFlowFake()
	set quitResults of f to {false}
	my checkEq("view: System Settings refuses to quit", f's viewAddresses("net"), "Failed: System Settings did not quit. Close it, then try again.")
	my checkEq("view: only a graceful quit was asked, nothing was opened", calls of f, {"quit false"})

	set f to my newFlowFake()
	my checkEq("view without a query: only opens the list", f's viewAddresses(""), "Opened Hide My Email.")
	my checkEq("view without a query: no search, System Settings left open", calls of f, {"quit false", "open 26"})

	set f to my newFlowFake()
	my checkEq("view with a query returns searchSheet's line", f's viewAddresses("net"), "SEARCHED")
	my checkEq("view with a query: graceful quit, open, search", calls of f, {"quit false", "open 26", "search net on 26"})

	set f to my newFlowFake()
	set fakeMajor of f to 27
	f's viewAddresses("q")
	my checkEq("view on 27: link first, then search with the version", calls of f, {"resolveLink", "quit false", "open 27", "search q on 27"})

	set f to my newFlowFake()
	set openError of f to "Timeout waiting for Hide My Email sheet after opening the Hide My Email link (window: General)"
	set r to f's viewAddresses("net")
	my check("view: a navigation error becomes the Failed: line", r starts with "Failed: Timeout waiting for Hide My Email sheet after opening the Hide My Email link")
	my checkEq("view failure: diagnosis captured and System Settings left open (no quit after)", calls of f, {"quit false", "open 26", "capture"})

	set f to my newFlowFake()
	set fakeMajor of f to 14
	f's viewAddresses("net")
	my checkEq("view on 14: System Settings is never touched", calls of f, {})

	set f to my newFlowFake()
	set fakeMajor of f to 27
	set axGranted of f to false
	set r to f's viewAddresses("net")
	my check("view without Accessibility: the Accessibility line, not a timeout or a diagnosis", r contains "needs Accessibility permission" and r does not contain "Timeout" and r does not contain "iagnosis")
	my checkEq("view without Accessibility: System Settings is not asked to quit and no diagnosis is captured", calls of f, {})
end testView

----------------------------------------------------------------------
-- searchSheet
----------------------------------------------------------------------

on testSearchSheet()
	set f to my newSearchFake()
	my checkEq("searchSheet on 27: types into the field", f's searchSheet("net flix", 27), "Opened Hide My Email and searched for \"net flix\".")
	my checkEq("searchSheet on 27: waits kMaxTicks for the field, then types", calls of f, {"wait " & (kMaxTicks of f), "type FIELD net flix"})

	set f to my newSearchFake()
	set fieldSeq of f to {missing value}
	try
		f's searchSheet("x", 27)
		my check("searchSheet on 27 without a field fails (it is verified there)", false)
	on error e
		my checkEq("searchSheet on 27 without a field fails (it is verified there)", e, "no search field in the Hide My Email sheet after " & ((kMaxTicks of f) div 10) & " s")
	end try

	repeat with major in {15, 26}
		set f to my newSearchFake()
		set fieldSeq of f to {missing value}
		my checkEq("searchSheet on " & major & " without a field: leaves the list open and says so", f's searchSheet("x", contents of major), "Opened Hide My Email, but found no search field for \"x\". Look for it in the list.")
		my checkEq("searchSheet on " & major & ": waits only kPressWaitTicks and types nothing", calls of f, {"wait " & (kPressWaitTicks of f)})
	end repeat

	set f to my newSearchFake()
	set typeError of f to "System Settings was not in front, so the query was not typed"
	try
		f's searchSheet("x", 27)
		my check("searchSheet passes a typeQuery error on", false)
	on error e
		my checkEq("searchSheet passes a typeQuery error on", e, "System Settings was not in front, so the query was not typed")
	end try

	set f to my newSearchFake()
	set typeResult of f to "unreadable"
	my checkEq("searchSheet: a field that cannot be read back is reported as typed, not searched", f's searchSheet("net", 27), "Opened Hide My Email and typed \"net\" into the search field, but could not read it back to check it.")
end testSearchSheet

----------------------------------------------------------------------
-- typeQuery: no key without System Settings in front and a focused field; "searched" only once read back
----------------------------------------------------------------------

on testTypeQuery()
	set notInFront to "System Settings was not in front, so the query was not typed"
	set noFocus to "the search field did not take focus, so the list may not be filtered"
	set notKept to "the search field did not keep the query after the keys, so the list may not be filtered"

	-- {label, front results, write result, expected error}: every case where no key may be sent.
	set cases to {¬
		{"not in front after the write", {true, false}, {true, true}, notInFront}, ¬
		{"not in front, field not focused either", {false}, {true, false}, notInFront}, ¬
		{"field not focused after a write that stuck", {true}, {true, false}, noFocus}, ¬
		{"field not focused and the write lost", {true}, {false, false}, noFocus}}
	repeat with c in cases
		set f to my newTypeFake()
		set frontSeq of f to item 2 of c
		set writeResult of f to item 3 of c
		set e to ""
		try
			f's typeQuery("FIELD", "net")
		on error e
		end try
		my checkEq("typeQuery, " & item 1 of c & ": fails", e, item 4 of c)
		my checkEq("typeQuery, " & item 1 of c & ": no key sent", my countPrefix(calls of f, "keys "), 0)
	end repeat

	-- Write stuck, focused, in front: one nudge, after the second front check, then the read-back.
	set f to my newTypeFake()
	my checkEq("typeQuery, write stuck: the field read back holds the query", f's typeQuery("FIELD", "net"), "match")
	my checkEq("typeQuery, write stuck: front, write, front again, one nudge, read", calls of f, {"front", "write net", "front", "keys nudge net", "read"})

	-- Write lost: the query is typed, and early reads that still show the old text are waited out.
	set f to my newTypeFake()
	set writeResult of f to {false, true}
	set valueSeq of f to {"", "ne", "net"}
	my checkEq("typeQuery, write lost: typed, then read back", f's typeQuery("FIELD", "net"), "match")
	my checkEq("typeQuery, write lost: one keystroke of the query", my countPrefix(calls of f, "keys type net"), 1)
	my checkEq("typeQuery, write lost: read until the field holds the query", my countOf(calls of f, "read"), 3)

	-- The keys left the field empty, or with the query twice: a failure, not "searched".
	repeat with leftOver in {"", "netnet", "net "}
		set f to my newTypeFake()
		set kCheckTicks of f to 3
		set valueSeq of f to {contents of leftOver}
		set e to ""
		try
			f's typeQuery("FIELD", "net")
		on error e
		end try
		my checkEq("typeQuery: a field left holding \"" & leftOver & "\" fails", e, notKept)
		my check("typeQuery: ... and the log says what the field held", my navTail(f) starts with ("search field holds \"" & leftOver & "\""))
	end repeat

	-- A field that cannot be read back: typed, but not claimed as searched.
	set f to my newTypeFake()
	set kCheckTicks of f to 3
	set valueSeq of f to {missing value}
	my checkEq("typeQuery: a field that cannot be read back is \"unreadable\"", f's typeQuery("FIELD", "net"), "unreadable")
	my check("typeQuery: ... read at most kCheckTicks times", my countOf(calls of f, "read") ≤ 3)

	-- One unreadable read among text reads still counts the text.
	set f to my newTypeFake()
	set kCheckTicks of f to 3
	set valueSeq of f to {"x", missing value}
	set e to ""
	try
		f's typeQuery("FIELD", "net")
	on error e
	end try
	my checkEq("typeQuery: text, then unreadable reads, is still a mismatch", e, notKept)
end testTypeQuery

on countPrefix(lst, prefix)
	set n to 0
	repeat with x in lst
		if (contents of x) starts with prefix then set n to n + 1
	end repeat
	return n
end countPrefix

----------------------------------------------------------------------
-- Wait loops (real loops over faked probes)
----------------------------------------------------------------------

on testWaits()
	set f to my newSearchFake()
	set useRealWait of f to true
	set fieldSeq of f to {missing value, missing value, "FIELD"}
	my checkEq("waitForSearchField: returns the field on the third lookup", f's waitForSearchField(10), "FIELD")
	my checkEq("waitForSearchField: logs which lookup found it", my navTail(f), "search field found (lookup 3)")

	-- The loops are also bounded by `current date`, which has 1 s resolution: a short wait can end a few ticks
	-- early when a second boundary passes, so the miss cases check the bound, not an exact count.
	set f to my newSearchFake()
	set useRealWait of f to true
	set fieldSeq of f to {missing value}
	my check("waitForSearchField: missing value when no field comes", f's waitForSearchField(3) is missing value)
	set n to my countOf(calls of f, "find")
	my check("waitForSearchField: 1 to maxTicks lookups (" & n & ")", n ≥ 1 and n ≤ 3)
	my checkEq("waitForSearchField: logs the miss with the lookup count", my navTail(f), "no search field after " & n & " lookup(s)")

	set f to my newSearchFake()
	set sheetSeq of f to {false, false, true}
	my check("waitForHideMyEmailSheet: true once the sheet is up", f's waitForHideMyEmailSheet(10))
	my checkEq("waitForHideMyEmailSheet: stops polling once it is up", my countOf(calls of f, "sheet?"), 3)

	set f to my newSearchFake()
	set t0 to current date
	my check("waitForHideMyEmailSheet: false when it never comes", not f's waitForHideMyEmailSheet(5))
	set n to my countOf(calls of f, "sheet?")
	my check("waitForHideMyEmailSheet: 1 to maxTicks polls (" & n & ")", n ≥ 1 and n ≤ 5)
	my check("waitForHideMyEmailSheet(5) returns within about 0.5 s", ((current date) - t0) ≤ 2)

	set f to my newSearchFake()
	set labelSeq of f to {0, 0, 2}
	my checkEq("waitForLabelField: returns the sheet that holds the label field (sheet 2 on 26.6)", f's waitForLabelField(10), 2)
	set f to my newSearchFake()
	my checkEq("waitForLabelField: 0 on timeout", f's waitForLabelField(3), 0)

	set f to my newSearchFake()
	set kSettleTicks of f to 3
	set gridSeq of f to {{"a"}, {"a", "b"}, {"a", "b"}, {"a", "b"}, {"a", "b"}, {"a", "b", "c"}}
	f's waitForSettledGrid(3)
	my checkEq("waitForSettledGrid: returns once the card count held for kSettleTicks reads", my countOf(calls of f, "grid"), 5)

	set f to my newSearchFake()
	set kMaxTicks of f to 6
	set gridSeq of f to {{"a"}, {"a", "b"}, {"a"}, {"a", "b"}, {"a"}, {"a", "b"}, {"a"}, {"a", "b"}}
	f's waitForSettledGrid(3)
	my checkEq("waitForSettledGrid: a grid that never settles is read at most kMaxTicks times", my countOf(calls of f, "grid"), 6)
end testWaits

on testBringToFront()
	set f to my newSearchFake()
	my check("bringSettingsToFront: true at once when already in front", f's bringSettingsToFront())
	my checkEq("bringSettingsToFront: no request when already in front", calls of f, {})
	my checkEq("bringSettingsToFront: nothing logged when already in front", navLog of f, {})

	set f to my newSearchFake()
	set frontSeq of f to {false, false, true}
	my check("bringSettingsToFront: true after two requests", f's bringSettingsToFront())
	my checkEq("bringSettingsToFront: two requests", my countOf(calls of f, "ask front"), 2)
	my checkEq("bringSettingsToFront: logs the request count", my navTail(f), "System Settings in front after 2 request(s)")

	set f to my newSearchFake()
	set frontSeq of f to {false}
	set kFrontTicks of f to 5
	my check("bringSettingsToFront: false when it never comes to the front", not f's bringSettingsToFront())
	my check("bringSettingsToFront: at most kFrontTicks requests", my countOf(calls of f, "ask front") ≤ 5)
	my check("bringSettingsToFront: logs the miss", my navTail(f) ends with ": false")
end testBringToFront

----------------------------------------------------------------------
-- quitSystemSettings: create may force, view never does
----------------------------------------------------------------------

on testQuit()
	set f to my newQuitFake()
	set goneSeq of f to {true}
	my check("quit: true at once when System Settings is not running", f's quitSystemSettings(true))
	my checkEq("quit: nothing is asked when it is not running", calls of f, {"gone?"})

	set f to my newQuitFake()
	set waitResults of f to {true}
	my check("quit: a graceful quit is enough", f's quitSystemSettings(true))
	my checkEq("quit: graceful only, no signal", calls of f, {"gone?", "ask quit", "wait 20"})

	set f to my newQuitFake()
	my check("quit without force (view): false when the graceful quit fails", not f's quitSystemSettings(false))
	my checkEq("quit without force (view): never sends a signal", calls of f, {"gone?", "ask quit", "wait 20"})

	set f to my newQuitFake()
	set waitResults of f to {false, true}
	my check("quit with force: SIGTERM after the graceful quit fails", f's quitSystemSettings(true))
	my checkEq("quit with force: graceful, then SIGTERM; no SIGKILL needed", calls of f, {"gone?", "ask quit", "wait 20", "kill []", "wait 30"})

	set f to my newQuitFake()
	set waitResults of f to {false, false, true}
	my check("quit with force: SIGKILL last", f's quitSystemSettings(true))
	my checkEq("quit with force: graceful, SIGTERM, SIGKILL, in that order", calls of f, {"gone?", "ask quit", "wait 20", "kill []", "wait 30", "kill [-9]", "wait 20"})

	set f to my newQuitFake()
	set waitResults of f to {false}
	my check("quit with force: false when even SIGKILL does not end it", not f's quitSystemSettings(true))

	set f to my newQuitFake()
	set useRealWaitUntilGone of f to true
	set goneSeq of f to {false, false, true}
	my check("waitUntilGone: true once settingsGone turns true", f's waitUntilGone(20))
	my checkEq("waitUntilGone: stops polling then", my countOf(calls of f, "gone?"), 3)

	set f to my newQuitFake()
	set useRealWaitUntilGone of f to true
	my check("waitUntilGone: false after its ticks", not f's waitUntilGone(3))
	my checkEq("waitUntilGone: ticks reads plus one last read", my countOf(calls of f, "gone?"), 4)
end testQuit

----------------------------------------------------------------------
-- pressHideMyEmailTile: the card press-and-retry loop (Sequoia 15, Tahoe 26)
----------------------------------------------------------------------

on testTile()
	set hme to "six-pack-card-Hide My Email"

	set f to my newTileFake()
	set gridSeq of f to {{"six-pack-card-Family#1", hme & "#1", "six-pack-card-Private Relay#1"}}
	my checkEq("tile: returns the pressed card's id", f's pressHideMyEmailTile(3, true), hme)
	my checkEq("tile: presses only the Hide My Email card, once, with AXPress on Tahoe, then waits kPressWaitTicks", calls of f, {"press " & hme & "#1 ax true", "wait " & (kPressWaitTicks of f)})

	set f to my newTileFake()
	f's pressHideMyEmailTile(2, false)
	my checkEq("tile on Sequoia: plain click (useAXPress false) passed through", item 1 of (calls of f), "press " & hme & "#1 ax false")

	-- A lost press is repeated on the current render of the card, at most kMaxPresses times.
	set f to my newTileFake()
	set gridSeq of f to {{hme & "#1"}, {hme & "#2"}, {hme & "#3"}}
	set sheetSeq of f to {false, false, true}
	my checkEq("tile: two lost presses, the third opens the sheet", f's pressHideMyEmailTile(3, true), hme)
	my checkEq("tile: each repeat presses the card of the latest render", pressed of f, {hme & "#1", hme & "#2", hme & "#3"})

	set f to my newTileFake()
	set sheetSeq of f to {false}
	try
		f's pressHideMyEmailTile(3, true)
		my check("tile: gives up when every press is lost", false)
	on error e
		my checkEq("tile: gives up when every press is lost", e, "Timeout waiting for Hide My Email sheet (after pressing " & hme & ")")
	end try
	my checkEq("tile: exactly kMaxPresses presses before giving up", count of (pressed of f), kMaxPresses of f)

	-- A card that renders near the end of the first kCardWaitTicks still gets every press (it once got 2 of 3).
	set f to my newTileFake()
	set kCardWaitTicks of f to 5
	set gridSeq of f to {{}, {}, {}, {hme & "#1"}}
	set sheetSeq of f to {false}
	try
		f's pressHideMyEmailTile(3, true)
	end try
	my checkEq("tile: a card that appears late still gets kMaxPresses presses", count of (pressed of f), kMaxPresses of f)

	-- A card that does not come back after a lost press: give up once kCardWaitTicks pass without it.
	set f to my newTileFake()
	set kCardWaitTicks of f to 5
	set gridSeq of f to {{hme & "#1"}, {}}
	set sheetSeq of f to {false}
	try
		f's pressHideMyEmailTile(3, true)
		my check("tile: a card that never comes back after a lost press is a failure", false)
	on error e
		my checkEq("tile: a card that never comes back after a lost press is a failure", e, "Timeout waiting for Hide My Email sheet (after pressing " & hme & ")")
	end try
	my checkEq("tile: ... after the one press", count of (pressed of f), 1)
	my check("tile: ... without falling back to the sheet-shape pass", (calls of f) does not contain "settle")

	-- A slow sheet is waited for, never pressed through.
	set f to my newTileFake()
	set sheetSeq of f to {false, true}
	set openingSeq of f to {true}
	my checkEq("tile: a sheet still opening after the first wait is waited for", f's pressHideMyEmailTile(3, true), hme)
	my checkEq("tile: no second press while a sheet is opening", count of (pressed of f), 1)
	my check("tile: the long wait is kMaxTicks - kPressWaitTicks", (calls of f) contains ("wait " & ((kMaxTicks of f) - (kPressWaitTicks of f))))

	set f to my newTileFake()
	set sheetSeq of f to {false}
	set openingSeq of f to {true}
	try
		f's pressHideMyEmailTile(3, true)
		my check("tile: a sheet that opens but never matches ends in a failure", false)
	on error e
		my check("tile: a sheet that opens but never matches ends in a failure", e starts with "Timeout waiting for Hide My Email sheet")
	end try
	my checkEq("tile: ... after one press only", count of (pressed of f), 1)

	set f to my newTileFake()
	set gridSeq of f to {{hme & "#1"}, {hme & "#2"}}
	set sheetSeq of f to {false, true}
	set openingSeq of f to {false, true}
	my checkEq("tile: a sheet that comes up just before the repeat press is waited for", f's pressHideMyEmailTile(3, true), hme)
	my checkEq("tile: ... and the repeat press is skipped", pressed of f, {hme & "#1"})

	set f to my newTileFake()
	set pressErrors of f to {1}
	my checkEq("tile: a press that throws (-10000) still waits for the sheet", f's pressHideMyEmailTile(3, true), hme)
	my check("tile: the thrown press is in the navigation log", (navLog of f as text) contains "failed (-10000")

	set f to my newTileFake()
	set deId to "six-pack-card-E" & (character id 8209) & "Mail-Adresse verbergen"
	set gridSeq of f to {{"six-pack-card-iCloud-Mail#1", deId & "#1"}}
	my checkEq("tile: the German id with U+2011 is known in pass 1", f's pressHideMyEmailTile(3, true), deId)
	my check("tile: ... without the sheet-shape pass", (calls of f) does not contain "settle")

	-- Pass 2, unknown locale: cards last to first, the first sheet of Hide My Email's shape wins.
	-- kCardWaitTicks is shortened: pass 1 only has to find no known id.
	set f to my newTileFake()
	set kCardWaitTicks of f to 3
	set gridSeq of f to {{"six-pack-card-A#1", "six-pack-card-B#1", "six-pack-card-C#1"}}
	set shapeIds of f to {"six-pack-card-B"}
	my checkEq("tile, unknown locale: finds the card by its sheet's shape", f's pressHideMyEmailTile(3, true), "six-pack-card-B")
	my checkEq("tile, unknown locale: presses last to first and stops at the match", pressed of f, {"six-pack-card-C#1", "six-pack-card-B#1"})
	my checkEq("tile, unknown locale: the wrong sheet is dismissed", my countOf(calls of f, "dismiss"), 1)
	my checkEq("tile, unknown locale: waits for a settled grid once", my countOf(calls of f, "settle"), 1)

	set f to my newTileFake()
	set kCardWaitTicks of f to 3
	set gridSeq of f to {{"six-pack-card-A#1", "six-pack-card-B#1"}}
	try
		f's pressHideMyEmailTile(3, true)
		my check("tile, unknown locale, no match: the error lists every card id", false)
	on error e
		my checkEq("tile, unknown locale, no match: the error lists every card id", e, "Hide My Email tile not found among the iCloud+ cards (six-pack-card-A, six-pack-card-B)")
	end try
end testTile

----------------------------------------------------------------------
-- openSheetByLink (macOS 27 and later)
----------------------------------------------------------------------

on testDeepLink()
	set f to my newLinkFake()
	set kMaxTicks of f to 2 -- the window probe loop; its waitTick is faked
	f's openSheetByLink()
	my checkEq("link: the sheet is up after the first open", calls of f, {"open link 1", "wait " & (kLinkWaitTicks of f)})

	set f to my newLinkFake()
	set kMaxTicks of f to 2
	set sheetSeq of f to {false, true}
	f's openSheetByLink()
	my checkEq("link: no sheet at all, so the link is opened once more", calls of f, {"open link 1", "wait " & (kLinkWaitTicks of f), "opening?", "open link 2", "wait 2"})

	set f to my newLinkFake()
	set kMaxTicks of f to 2
	set sheetSeq of f to {false, true}
	set openingResult of f to true
	f's openSheetByLink()
	my checkEq("link: a sheet on its way is waited for, the link is not opened again", calls of f, {"open link 1", "wait " & (kLinkWaitTicks of f), "opening?", "wait 2"})

	set f to my newLinkFake()
	set kMaxTicks of f to 2
	set sheetSeq of f to {false}
	try
		f's openSheetByLink()
		my check("link: no sheet after the second open is a failure", false)
	on error e
		my checkEq("link: no sheet after the second open is a failure", e, "Timeout waiting for Hide My Email sheet after opening the Hide My Email link (window: Fake Window)")
	end try
	my checkEq("link: opened at most twice", my countOf(calls of f, "open link 1") + my countOf(calls of f, "open link 2"), 2)
end testDeepLink

----------------------------------------------------------------------
-- captureDiagnosis and diagnosisFailure (real, against a fake diagnose.applescript)
----------------------------------------------------------------------

on testCapture()
	set d to do shell script "mktemp -d " & quoted form of (workDir & "/capture.XXXX")

	set f to my newDirFake(d)
	my checkEq("capture: a missing diagnose.applescript is reported", f's captureDiagnosis("ctx"), "No diagnosis file was written (diagnose.applescript is missing).")
	my checkEq("capture: every call is counted", captureCount of f, 1)

	set f to my newDirFake(d)
	set captureSkipped of f to true
	my checkEq("capture: skipped in self-test mode", f's captureDiagnosis("ctx"), "(diagnosis skipped: self-test)")

	-- The fake diagnose writes the argv it got to argv.txt next to itself, joined by <|>.
	set sep to "<|>"
	my writeText(d & "/diagnose.applescript", "on run argv
	set d to do shell script \"dirname \" & quoted form of POSIX path of (path to me)
	set AppleScript's text item delimiters to \"<|>\"
	set body to ((count of argv) as text) & \"<|>\" & (argv as text)
	set AppleScript's text item delimiters to \"\"
	set fh to open for access (POSIX file (d & \"/argv.txt\")) with write permission
	set eof of fh to 0
	write body to fh as «class utf8»
	close access fh
	return \"Diagnosis saved to ~/Desktop/hide-my-mail-diagnosis.txt.\"
end run")
	set nasty to "Failed: it's \"quoted\" $(touch " & d & "/PWNED) `touch " & d & "/PWNED2` ; echo x" & linefeed & "Navigation log:" & linefeed & "[+1s] E" & (character id 8209) & "Mail … é"
	set f to my newDirFake(d)
	my checkEq("capture: returns diagnose's note", f's captureDiagnosis(nasty), "Diagnosis saved to ~/Desktop/hide-my-mail-diagnosis.txt.")
	set got to read (POSIX file (d & "/argv.txt")) as «class utf8»
	my checkEq("capture: diagnose gets --capture and the context as one argument, byte for byte", got, "2" & sep & "--capture" & sep & nasty)
	my checkEq("capture: nothing in the context ran in the shell", do shell script "ls " & quoted form of d & " | grep -c PWNED || true", "0")

	set f to my newDirFake(d)
	set navLog of f to {"step one", "step two"}
	my checkEq("diagnosisFailure: with a file, the line asks to check it before attaching", f's diagnosisFailure("boom"), "Failed: boom. Diagnosis saved to ~/Desktop/hide-my-mail-diagnosis.txt. Check it before you attach it to a GitHub issue: " & (kIssuesUrl of f))
	set got to read (POSIX file (d & "/argv.txt")) as «class utf8»
	my checkEq("diagnosisFailure: the context is the error, then the navigation log", got, "2" & sep & "--capture" & sep & "Failed: boom" & linefeed & "Navigation log:" & linefeed & "step one" & linefeed & "step two")

	my writeText(d & "/diagnose.applescript", "on run argv
	error \"disk full\"
end run")
	set f to my newDirFake(d)
	set r to f's captureDiagnosis("ctx")
	my check("capture: a diagnose error becomes a no-file note with the reason", r starts with "No diagnosis file was written (" and r contains "disk full")
	set f to my newDirFake(d)
	my check("diagnosisFailure: without a file, the line asks for the message itself", f's diagnosisFailure("boom") ends with ("Please paste this message into a GitHub issue: " & (kIssuesUrl of f)))
end testCapture

----------------------------------------------------------------------
-- resolveLink: environment, then prefs.plist, then the info.plist default
----------------------------------------------------------------------

on testResolveLink()
	-- Alfred's real workflow folder has spaces in its path; this one also has an apostrophe.
	set d to workDir & "/Alfred's prefs/user.workflow TEST"
	do shell script "mkdir -p " & quoted form of d
	set infoJson to "{\"userconfigurationconfig\":[{\"variable\":\"trigger_keyword\",\"config\":{\"default\":\"hide\"}},{\"variable\":\"view_keyword\",\"config\":{\"default\":\"hide-view\"}},{\"variable\":\"hide_my_email_url\",\"config\":{\"default\":\"x-apple.systempreferences:default?a=1&b=2\"}}]}"
	my writePlist(d & "/info.plist", infoJson)

	set f to my newDirFake(d)
	my checkEq("resolveLink: the info.plist default (third entry), with ? and & intact", f's resolveLink(), {"x-apple.systempreferences:default?a=1&b=2", "info.plist default"})

	my writePlist(d & "/prefs.plist", "{\"hide_my_email_url\":\"  x-apple.systempreferences:custom  \"}")
	set f to my newDirFake(d)
	my checkEq("resolveLink: prefs.plist wins over the default, trimmed", f's resolveLink(), {"x-apple.systempreferences:custom", "prefs.plist"})

	my writePlist(d & "/prefs.plist", "{\"hide_my_email_url\":\"   \"}")
	set f to my newDirFake(d)
	my checkEq("resolveLink: a blank prefs.plist value falls back to the default", item 2 of f's resolveLink(), "info.plist default")

	set r to my sub("hide_my_email_url=' x-apple.systempreferences:env '", {"link", srcScpt, d})
	my checkEq("resolveLink: the Alfred variable wins over prefs.plist and the default, trimmed", r, "x-apple.systempreferences:env|Alfred workflow configuration")

	my writePlist(d & "/info.plist", "{\"userconfigurationconfig\":[{\"variable\":\"trigger_keyword\",\"config\":{\"default\":\"hide\"}}]}")
	do shell script "rm -f " & quoted form of (d & "/prefs.plist")
	set f to my newDirFake(d)
	my checkEq("resolveLink: no link anywhere", f's resolveLink(), {"", "nowhere"})
	my checkEq("configDefault: an unknown variable past the last entry is \"\"", f's configDefault(d & "/info.plist", "hide_my_email_url"), "")

	do shell script "rm -f " & quoted form of (d & "/info.plist")
	set f to my newDirFake(d)
	my checkEq("resolveLink: no info.plist either", f's resolveLink(), {"", "nowhere"})
end testResolveLink

----------------------------------------------------------------------
-- `on run`: the hide_my_email_mode variable decides from Alfred, the flags from a terminal
----------------------------------------------------------------------

on testRunGlue()
	set noLabel to "Failed: no label given. Type a label after the keyword, for example: hide newsletter"
	set f to my newLib()
	set ver to kVersion of f
	-- {environment, argv, expected}. CREATE/VIEW/SELFTEST: which mode handler `on run` reached, with its text.
	set cases to {¬
		{"hide_my_email_mode=create", {"--version"}, "CREATE:[--version]"}, ¬
		{"hide_my_email_mode=create", {"--selftest"}, "CREATE:[--selftest]"}, ¬
		{"hide_my_email_mode=create", {""}, noLabel}, ¬
		{"hide_my_email_mode=create", {}, noLabel}, ¬
		{"hide_my_email_mode=create", {"   "}, noLabel}, ¬
		{"hide_my_email_mode=create", {tab & " "}, noLabel}, ¬
		{"hide_my_email_mode=create", {"  Shop "}, "CREATE:[  Shop ]"}, ¬
		{"hide_my_email_mode=view", {"  net flix "}, "VIEW:[net flix]"}, ¬
		{"hide_my_email_mode=view", {"--help"}, "VIEW:[--help]"}, ¬
		{"hide_my_email_mode=view", {""}, "VIEW:[]"}, ¬
		{"", {"--version"}, ver}, ¬
		{"hide_my_email_mode=", {"--version"}, ver}, ¬
		{"", {"--selftest"}, "SELFTEST"}, ¬
		{"", {"--view", "q"}, "VIEW:[q]"}, ¬
		{"", {"Shop"}, "CREATE:[Shop]"}, ¬
		{"", {"--create", "Shop"}, "CREATE:[Shop]"}, ¬
		{"", {"My", "Label"}, "CREATE:[My Label]"}, ¬
		{"", {"--create", "  "}, noLabel}, ¬
		{"", {}, noLabel}}
	repeat with c in cases
		set envText to item 1 of c
		set argvList to item 2 of c
		set r to my sub(envText, {"run", srcScpt} & argvList)
		my checkEq("on run with [" & envText & "] and argv " & my showValue(argvList), r, item 3 of c)
	end repeat

	-- prepareRun reads alfred_version to name the app that needs Accessibility.
	my checkEq("prepareRun without Accessibility from Alfred (alfred_version set) names Alfred", my sub("alfred_version=6.0.3", {"ax", srcScpt}), f's accessibilityFailure(true))
	my checkEq("prepareRun without Accessibility from a terminal names the app that runs osascript", my sub("", {"ax", srcScpt}), f's accessibilityFailure(false))
end testRunGlue

-- Runs this harness in a fresh osascript with a clean environment plus envText, for the code that reads
-- `system attribute`. Returns its stdout, or "ERROR: …" when it fails.
on sub(envText, args)
	set cmd to kSubEnvClear & envText & " /usr/bin/osascript " & quoted form of selfScpt & " --sub"
	repeat with a in args
		set cmd to cmd & " " & quoted form of (a as text)
	end repeat
	try
		return do shell script cmd
	on error e
		return "ERROR: " & e
	end try
end sub

-- --sub run <scpt> [argv…]: the script's own `on run`, with the mode handlers replaced by markers.
-- --sub link <scpt> <dir>: resolveLink with the workflow folder at dir.
-- --sub ax <scpt>: prepareRun(26) with the Accessibility check failing.
on subRun(argv)
	set lib to load script (POSIX file (item 3 of argv))
	if (item 2 of argv) is "link" then return my linkSub(lib, item 4 of argv)
	if (item 2 of argv) is "ax" then return my axSub(lib)
	return my runSub(lib, argv)
end subRun

on axSub(lib)
	script AxSub
		property parent : lib
		on accessibilityGranted()
			return false
		end accessibilityGranted
	end script
	return AxSub's prepareRun(26)
end axSub

on linkSub(lib, dirPath)
	script LinkSub
		property parent : lib
		property fakeDir : dirPath
		on workflowDir()
			return fakeDir
		end workflowDir
	end script
	set r to LinkSub's resolveLink()
	return (item 1 of r) & "|" & (item 2 of r)
end linkSub

on runSub(lib, argv)
	script RunSub
		property parent : lib
		on createAddress(labelText)
			return "CREATE:[" & labelText & "]"
		end createAddress
		on viewAddresses(queryText)
			return "VIEW:[" & queryText & "]"
		end viewAddresses
		on runSelfTest()
			return "SELFTEST"
		end runSelfTest
	end script
	set scriptArgs to {}
	if (count of argv) > 3 then set scriptArgs to items 4 thru -1 of argv
	return run script RunSub with parameters scriptArgs
end runSub

----------------------------------------------------------------------
-- TEST HELPERS
----------------------------------------------------------------------

on check(label, cond)
	if cond then
		set end of results to "PASS " & label
	else
		set end of results to "FAIL " & label
	end if
end check

-- Case-sensitive: AppleScript's `=` ignores case by default, which would let "Done" pass for "done".
on checkEq(label, actual, expected)
	set same to false
	considering case
		try
			set same to (actual = expected)
		end try
	end considering
	if same then
		set end of results to "PASS " & label
	else
		set end of results to "FAIL " & label & linefeed & "       expected: " & my showValue(expected) & linefeed & "       actual:   " & my showValue(actual)
	end if
end checkEq

on showValue(v)
	if v is missing value then return "missing value"
	if class of v is list then
		set parts to {}
		repeat with x in v
			set end of parts to my showValue(contents of x)
		end repeat
		set AppleScript's text item delimiters to ", "
		set s to "{" & (parts as text) & "}"
		set AppleScript's text item delimiters to ""
		return s
	end if
	if class of v is text then return "\"" & v & "\""
	try
		return v as text
	end try
	return "«" & (class of v as text) & "»"
end showValue

on countOf(lst, s)
	set n to 0
	repeat with x in lst
		if (contents of x) is s then set n to n + 1
	end repeat
	return n
end countOf

on navTail(f)
	set lg to navLog of f
	if (count of lg) is 0 then return ""
	return item -1 of lg
end navTail

on writeText(posixPath, s)
	set fh to open for access (POSIX file posixPath) with write permission
	try
		set eof of fh to 0
		write s to fh as «class utf8»
	on error e number n
		close access fh
		error e number n
	end try
	close access fh
end writeText

on writePlist(posixPath, jsonText)
	my writeText(posixPath & ".json", jsonText)
	do shell script "/usr/bin/plutil -convert xml1 -o " & quoted form of posixPath & " " & quoted form of (posixPath & ".json") & " && rm " & quoted form of (posixPath & ".json")
end writePlist

on summary()
	set fails to 0
	repeat with ln in results
		if (ln as text) starts with "FAIL" then set fails to fails + 1
	end repeat
	set AppleScript's text item delimiters to linefeed
	set body to results as text
	set AppleScript's text item delimiters to ""
	if fails is 0 then return body & linefeed & "TESTS PASS (" & (count of results) & " checks)"
	return body & linefeed & "TESTS FAIL (" & fails & " of " & (count of results) & " checks)"
end summary
