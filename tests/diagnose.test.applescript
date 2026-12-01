#!/usr/bin/osascript
-- Flow tests for src/diagnose.applescript. Headless, and never writes ~/Desktop/hide-my-mail-diagnosis.txt.
--
-- The --selftest inside the script pins the pure planner (planChildren and its helpers). This file runs the real
-- recursive dump (dumpTree, dumpChildren, describeKids) over a fake accessibility tree, and the real `on run` with
-- the file write faked: `path to desktop` ignores $HOME, so a real capture run would overwrite the maintainer's
-- last diagnosis file.
--
-- How: as in tests/hide-my-mail.test.applescript, the script is loaded as a library and each test builds a fake
-- script object on top of a fresh copy. Fake elements are path strings ("w/1/2"); fetchChildren answers from a
-- list of node records instead of System Events.
--
-- Usage: osascript tests/diagnose.test.applescript [repo root]
-- Last line: "TESTS PASS (n checks)" or "TESTS FAIL (k of n checks)".

property results : {}
property srcScpt : ""
property workDir : ""

on run argv
	if (count of argv) ≥ 1 then
		set repoRoot to item 1 of argv
	else
		set repoRoot to do shell script "cd \"$(dirname " & quoted form of POSIX path of (path to me) & ")/..\" && pwd"
	end if
	set workDir to do shell script "mktemp -d -t hmm-diag"
	set srcScpt to workDir & "/diagnose.scpt"
	do shell script "osacompile -o " & quoted form of srcScpt & " " & quoted form of (repoRoot & "/src/diagnose.applescript")

	set results to {}
	repeat with groupName in {"run", "dump", "dumpErrors", "dumpLimits", "writeReport", "pure"}
		set groupName to groupName as text
		try
			if groupName is "run" then my testRun()
			if groupName is "dump" then my testDump()
			if groupName is "dumpErrors" then my testDumpErrors()
			if groupName is "dumpLimits" then my testDumpLimits()
			if groupName is "writeReport" then my testWriteReport()
			if groupName is "pure" then my testPure()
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

-- `on run`: the environment and the dump are faked, and the report goes to a sink folder instead of the Desktop.
-- `run script f` runs a copy of f, so nothing it records in f's properties is visible afterwards: the fake records
-- through files in the sink folder instead (sinkText, sinkWrites, sinkHas).
on newRunFake()
	set lib to my newLib()
	set sink to do shell script "mktemp -d " & quoted form of (workDir & "/run.XXXX")
	script RunFake
		property parent : lib
		property dumpError : ""
		property writeError : "" -- the write itself fails (disk full) after the file is open
		property sinkDir : sink
		on writeBody(fileRef, body)
			if writeError is not "" then error writeError number -34
			continue writeBody(fileRef, body)
		end writeBody
		on environmentSummary()
			return "ENV"
		end environmentSummary
		on dumpSystemSettings()
			do shell script "touch " & quoted form of (sinkDir & "/dumped")
			if dumpError is not "" then error dumpError
			set end of my report to "FAKE DUMP"
		end dumpSystemSettings
		on writeReport(textLines, outPath)
			do shell script "echo x >> " & quoted form of (sinkDir & "/writes")
			continue writeReport({outPath}, sinkDir & "/path.txt")
			continue writeReport(textLines, sinkDir & "/report.txt")
		end writeReport
	end script
	return RunFake
end newRunFake

on sinkText(f, fileName)
	try
		return read (POSIX file ((sinkDir of f) & "/" & fileName)) as «class utf8»
	end try
	return "(no " & fileName & ")"
end sinkText

on sinkWrites(f)
	return (do shell script "cat " & quoted form of ((sinkDir of f) & "/writes") & " 2>/dev/null | wc -l | tr -d ' '") as integer
end sinkWrites

on sinkHas(f, fileName)
	return (do shell script "test -e " & quoted form of ((sinkDir of f) & "/" & fileName) & " && echo yes || echo no") is "yes"
end sinkHas

on joinLines(lst)
	set AppleScript's text item delimiters to linefeed
	set s to lst as text
	set AppleScript's text item delimiters to ""
	return s
end joinLines

-- The recursive dump over `tree`, a list of node records from mkNode.
on newDumpFake(tree)
	set lib to my newLib()
	script DumpFake
		property parent : lib
		property nodes : tree
		property fetched : {}
		property throwAt : "" -- fetchChildren of this element throws
		property batchFails : false -- the `properties` batch fails: describeOne per child
		property idsFail : false -- the AXIdentifier batch fails: readIdentifier per child
		on nodeOf(nodeId)
			repeat with n in nodes
				if (nid of n) is nodeId then return contents of n
			end repeat
			return missing value
		end nodeOf
		on fetchChildren(el)
			set end of fetched to el
			if el is throwAt then error "boom" number -10000
			set n to my nodeOf(el)
			if n is missing value then return {kids:{}, props:missing value, ids:missing value, readError:""}
			set ps to {}
			set idList to {}
			repeat with k in (kidIds of n)
				set kn to my nodeOf(contents of k)
				set end of ps to (pr of kn)
				set end of idList to (aid of kn)
			end repeat
			if batchFails then set ps to missing value
			if idsFail then set idList to missing value
			return {kids:(kidIds of n), props:ps, ids:idList, readError:(rerr of n)}
		end fetchChildren
		on describeOne(el)
			return {axRole:"AXButton", descLine:"AXButton  read alone: " & el}
		end describeOne
		on readIdentifier(el)
			return "id-" & el
		end readIdentifier
	end script
	set elementCount of DumpFake to 0
	set failedReads of DumpFake to 0
	set report of DumpFake to {}
	set dumpStart of DumpFake to missing value
	set dumpStopped of DumpFake to ""
	set timeoutsSeen of DumpFake to 0
	return DumpFake
end newDumpFake

-- One fake element. kidIds: its children's ids. The `properties` record uses System Events' own keys, as the
-- real batch does, so describeFromProps reads it unchanged.
on mkNode(nodeId, kidIds, axRole, axName, axValue, axId, readErr)
	tell application "System Events" to set pr to {role:axRole, name:axName, value:axValue}
	return {nid:nodeId, kidIds:kidIds, pr:pr, aid:axId, rerr:readErr}
end mkNode

on dumpWindow(f, windowId)
	f's dumpTree(windowId, 0, "window 1", "AXWindow", "AXWindow  title=\"Settings\"")
	return report of f
end dumpWindow

----------------------------------------------------------------------
-- `on run`
----------------------------------------------------------------------

on testRun()
	set f to my newRunFake()
	set ctx to "Failed: boom" & linefeed & "Navigation log:" & linefeed & "[+0s] step"
	set r to run script f with parameters {"--capture", ctx}
	set header to "=== Hide My Mail diagnosis (v" & (kVersion of f) & ", mode: capture) ==="
	my checkEq("run --capture: the notification note", r, "Diagnosis saved to ~/Desktop/hide-my-mail-diagnosis.txt.")
	my checkEq("run --capture: one write", my sinkWrites(f), 1)
	my check("run --capture: the file is ~/Desktop/hide-my-mail-diagnosis.txt", my sinkText(f, "path.txt") ends with "/Desktop/hide-my-mail-diagnosis.txt")
	my checkEq("run --capture: header, privacy note, environment, context, blank line, dump", my sinkText(f, "report.txt"), my joinLines({header, kPrivacyNote of f, "ENV", "Context: " & ctx, "", "FAKE DUMP"}))

	repeat with argv in {{}, {"--capture"}}
		set f to my newRunFake()
		run script f with parameters (contents of argv)
		my checkEq("run " & my showValue(contents of argv) & ": no Context line", my sinkText(f, "report.txt"), my joinLines({header, kPrivacyNote of f, "ENV", "", "FAKE DUMP"}))
	end repeat

	set f to my newRunFake()
	set dumpError of f to "System Events got an error: boom"
	run script f with parameters {"--capture", "ctx"}
	my check("run: a dump error is written into the file, not lost", my sinkText(f, "report.txt") ends with (linefeed & "ERROR while dumping: System Events got an error: boom"))
	my checkEq("run: the file is still written after a dump error", my sinkWrites(f), 1)

	-- A failed write must fail the run: hide-my-mail.applescript then says no file was written, not "Diagnosis saved".
	set f to my newRunFake()
	set writeError of f to "Disk full."
	try
		set r to run script f with parameters {"--capture", "ctx"}
		my check("run: a failed write fails the run instead of returning " & my showValue(r), false)
	on error e number n
		my checkEq("run: a failed write fails the run with the write's error", {e, n}, {"Disk full.", -34})
	end try

	repeat with bad in {"--bogus", "label", "--Capture-typo"}
		set f to my newRunFake()
		try
			run script f with parameters {contents of bad, "ctx"}
			my check("run " & bad & ": rejected", false)
		on error e
			my checkEq("run " & bad & ": rejected with usage hint", e, "Unknown argument: " & bad & ". Nothing was written. Run with --help for usage.")
		end try
		my check("run " & bad & ": nothing dumped and nothing written", (my sinkWrites(f)) is 0 and not (my sinkHas(f, "dumped")))
	end repeat

	repeat with flag in {"--help", "-h"}
		set f to my newRunFake()
		set r to run script f with parameters {contents of flag}
		my check("run " & flag & ": usage text", r starts with "Hide My Mail diagnosis - v")
		my check("run " & flag & ": nothing dumped and nothing written", (my sinkWrites(f)) is 0 and not (my sinkHas(f, "dumped")))
	end repeat
end testRun

----------------------------------------------------------------------
-- The recursive dump
----------------------------------------------------------------------

-- Window: a sidebar group holding a list of 20 addresses, and a sheet with one text.
on sampleTree()
	set tree to {}
	set end of tree to my mkNode("w", {"w/1", "w/2"}, "AXWindow", "Settings", missing value, missing value, "")
	set end of tree to my mkNode("w/1", {"w/1/1"}, "AXGroup", "Sidebar", missing value, "sidebar", "")
	set rows to {}
	repeat with i from 1 to 20
		set end of rows to "w/1/1/" & i
	end repeat
	set end of tree to my mkNode("w/1/1", rows, "AXList", missing value, missing value, missing value, "")
	repeat with i from 1 to 20
		set end of tree to my mkNode("w/1/1/" & i, {}, "AXStaticText", missing value, "a" & i & "@icloud.com", missing value, "")
	end repeat
	set end of tree to my mkNode("w/2", {"w/2/1"}, "AXSheet", missing value, missing value, missing value, "")
	set end of tree to my mkNode("w/2/1", {}, "AXStaticText", missing value, "Hide My Email", missing value, "")
	return tree
end sampleTree

on testDump()
	set f to my newDumpFake(my sampleTree())
	set want to {"[window 1]  AXWindow  title=\"Settings\"", ¬
		"  [UI element 2 | sheet 1]  AXSheet", ¬
		"    [UI element 1 | static text 1]  AXStaticText  value=\"Hide My Email\"", ¬
		"  [UI element 1 | group 1]  AXGroup  id=\"sidebar\"  title=\"Sidebar\"", ¬
		"    [UI element 1 | list 1]  AXList"}
	repeat with i from 1 to 6
		set end of want to "      [UI element " & i & " | static text " & i & "]  AXStaticText  value=\"a" & i & "@icloud.com\""
	end repeat
	set end of want to "      [UI element 7…19 | static text 7…19]  … 13 more static texts not listed"
	set end of want to "      [UI element 20 | static text 20]  AXStaticText  value=\"a20@icloud.com\""
	my checkLines("dump: sheet first, composable labels, indents, the long list shortened", my dumpWindow(f, "w"), want)
	my checkEq("dump: elementCount counts the listed elements", elementCount of f, 12)
	my checkEq("dump: no failed reads", failedReads of f, 0)
	set skipped to 0
	repeat with i from 7 to 19
		if (fetched of f) contains ("w/1/1/" & i) then set skipped to skipped + 1
	end repeat
	my checkEq("dump: shortened rows are never read (the address list took over 90 s)", skipped, 0)
	my check("dump: the last row is read", (fetched of f) contains "w/1/1/20")

	-- The `properties` batch failed: each child is described on its own.
	set f to my newDumpFake(my sampleTree())
	set batchFails of f to true
	set dumpLines to my dumpWindow(f, "w")
	my checkEq("dump, properties batch failed: children described one by one", item 2 of dumpLines, "  [UI element 1 | button 1]  AXButton  read alone: w/1")

	-- The AXIdentifier batch failed: ids are read one by one.
	set f to my newDumpFake(my sampleTree())
	set idsFail of f to true
	set dumpLines to my dumpWindow(f, "w")
	my checkEq("dump, id batch failed: ids read one by one", item 4 of dumpLines, "  [UI element 1 | group 1]  AXGroup  id=\"id-w/1\"  title=\"Sidebar\"")
end testDump

on errorTree()
	return {my mkNode("e", {"e/1", "e/2"}, "AXWindow", missing value, missing value, missing value, ""), ¬
		my mkNode("e/1", {}, "AXGroup", missing value, missing value, missing value, "? [err -1719: Invalid index.]"), ¬
		my mkNode("e/2", {}, "AXButton", "OK", missing value, missing value, "")}
end errorTree

on testDumpErrors()
	set f to my newDumpFake(my errorTree())
	my checkLines("dump: unreadable children cost one line, siblings go on", my dumpWindow(f, "e"), {"[window 1]  AXWindow  title=\"Settings\"", "  [UI element 1 | group 1]  AXGroup", "    (children unavailable: ? [err -1719: Invalid index.])", "  [UI element 2 | button 1]  AXButton  title=\"OK\""})
	my checkEq("dump: the unreadable children are counted", failedReads of f, 1)

	set tree to my errorTree()
	set rerr of item 2 of tree to ""
	set f to my newDumpFake(tree)
	set throwAt of f to "e/1"
	my checkLines("dump: an error below a child costs one line, siblings go on", my dumpWindow(f, "e"), {"[window 1]  AXWindow  title=\"Settings\"", "  [UI element 1 | group 1]  AXGroup", "  [UI element 1]  ? [err -10000: boom]", "  [UI element 2 | button 1]  AXButton  title=\"OK\""})
	my checkEq("dump: that error is counted", failedReads of f, 1)
end testDumpErrors

on testDumpLimits()
	-- Depth: a chain of 20 nested groups stops after depth kMaxDepth.
	set tree to {}
	repeat with i from 0 to 19
		set end of tree to my mkNode("c" & i, {"c" & (i + 1)}, "AXGroup", missing value, missing value, missing value, "")
	end repeat
	set f to my newDumpFake(tree)
	set dumpLines to my dumpWindow(f, "c0")
	my checkEq("dump: depth 0 to kMaxDepth are listed", count of dumpLines, (kMaxDepth of f) + 1)
	my check("dump: nothing below kMaxDepth is read", (fetched of f) does not contain ("c" & ((kMaxDepth of f) + 1)))

	-- Element cap.
	set kidIds to {}
	repeat with i from 1 to 10
		set end of kidIds to "g/" & i
	end repeat
	set tree to {my mkNode("g", kidIds, "AXWindow", missing value, missing value, missing value, "")}
	repeat with k in kidIds
		set end of tree to my mkNode(contents of k, {}, "AXGroup", missing value, missing value, missing value, "")
	end repeat
	set f to my newDumpFake(tree)
	set kMaxElements of f to 5
	my checkEq("dump: stops at kMaxElements lines", count of (my dumpWindow(f, "g")), 5)

	-- Early stop: System Settings stopped answering, or the deadline passed. Nothing more is read.
	set f to my newDumpFake(my sampleTree())
	set dumpStart of f to current date
	set timeoutsSeen of f to kMaxTimeouts of f
	my checkEq("dump: after kMaxTimeouts AppleEvent timeouts nothing is dumped", my dumpWindow(f, "w"), {})
	my check("dump: ... and the reason is kept for the file", (dumpStopped of f) starts with "System Settings stopped answering")

	set f to my newDumpFake(my sampleTree())
	set dumpStart of f to (current date) - ((kDumpDeadline of f) + 1)
	my checkEq("dump: past kDumpDeadline nothing is dumped", my dumpWindow(f, "w"), {})
	my check("dump: ... and the reason names the time limit", (dumpStopped of f) contains "time limit")

	-- The real describeOne (DumpFake replaces it) on a stopped dump: no Apple Event, a marker line instead.
	set g to my newLib()
	set dumpStart of g to current date
	set timeoutsSeen of g to kMaxTimeouts of g
	set dumpStopped of g to ""
	my checkEq("describeOne reads nothing once the dump has stopped", g's describeOne("x"), {axRole:"", descLine:"? [not read: dump stopped]"})
end testDumpLimits

----------------------------------------------------------------------
-- writeReport (real file writes in a temporary folder)
----------------------------------------------------------------------

on testWriteReport()
	set f to my newLib()
	set p to workDir & "/report.txt"
	do shell script "printf '%0300d' 0 > " & quoted form of p
	f's writeReport({"short"}, p)
	my checkEq("writeReport replaces a longer file completely", read (POSIX file p) as «class utf8», "short")

	f's writeReport({"E" & (character id 8209) & "Mail …"}, p)
	my checkEq("writeReport writes UTF-8 (U+2011 and the ellipsis)", do shell script "od -An -tx1 " & quoted form of p & " | tr -d ' \\n'", "45e280914d61696c20e280a6")

	-- The write fails after the file is open (disk full): the error reaches the caller, and the file is closed,
	-- or a second open for writing in this process would fail with -49 (file already open).
	script FailingWrite
		property parent : f
		on writeBody(fileRef, body)
			error "Disk full." number -34
		end writeBody
	end script
	set fullPath to workDir & "/full.txt"
	try
		FailingWrite's writeReport({"x"}, fullPath)
		my check("writeReport passes a failed write on", false)
	on error e number n
		my checkEq("writeReport passes a failed write on", {e, n}, {"Disk full.", -34})
	end try
	try
		set fh to open for access (POSIX file fullPath) with write permission
		close access fh
		my check("writeReport closes the file after a failed write", true)
	on error e number n
		my check("writeReport closes the file after a failed write (" & n & ": " & e & ")", false)
	end try

	set ro to workDir & "/read-only.txt"
	do shell script "echo old > " & quoted form of ro & " && chmod 444 " & quoted form of ro
	try
		f's writeReport({"x"}, ro)
		my check("writeReport to a file it cannot open fails, so the caller reports no file", false)
	on error
		my check("writeReport to a file it cannot open fails, so the caller reports no file", true)
	end try
end testWriteReport

----------------------------------------------------------------------
-- Pure helpers (edges the --selftest leaves open)
----------------------------------------------------------------------

on testPure()
	set f to my newLib()
	my checkEq("shorten keeps text of exactly maxLen", f's shorten("abcde", 5), "abcde")
	my checkEq("indent is two spaces per level", f's indent(3), "      ")
	my checkEq("errorTag with an empty message", f's errorTag(-1712, ""), "? [err -1712: ]")
	my checkEq("parseMode: --capture with extra arguments still captures", f's parseMode({"--capture", "a", "b"}), "capture")
	my checkEq("parseMode: an empty first argument is rejected", f's parseMode({""}), "unknown")
	my checkEq("bundleOfExecutable: a nested app's own bundle", f's bundleOfExecutable("/A/Alfred 6.app/Contents/MacOS/Alfred"), "/A/Alfred 6.app")
	my checkEq("bundleOfExecutable: a helper inside Contents/MacOS of a framework is not an app", f's bundleOfExecutable("/A/X.framework/Contents/MacOS/x"), "")
end testPure

----------------------------------------------------------------------
-- TEST HELPERS (same as in tests/hide-my-mail.test.applescript)
----------------------------------------------------------------------

on check(label, cond)
	if cond then
		set end of results to "PASS " & label
	else
		set end of results to "FAIL " & label
	end if
end check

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

-- Like checkEq for lists of lines, but a failure shows the first line that differs.
on checkLines(label, actual, expected)
	set same to false
	considering case
		try
			set same to (actual = expected)
		end try
	end considering
	if same then
		set end of results to "PASS " & label
		return
	end if
	set n to count of actual
	if (count of expected) > n then set n to count of expected
	repeat with i from 1 to n
		set a to "(none)"
		set e to "(none)"
		if i ≤ (count of actual) then set a to item i of actual
		if i ≤ (count of expected) then set e to item i of expected
		considering case
			set lineSame to (a = e)
		end considering
		if not lineSame then
			set end of results to "FAIL " & label & " (line " & i & " of " & (count of actual) & ")" & linefeed & "       expected: " & my showValue(e) & linefeed & "       actual:   " & my showValue(a)
			return
		end if
	end repeat
end checkLines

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
