#!/usr/bin/env python3
"""Structural checks on info.plist that `plutil -lint` cannot do.

Catches the v2.0 launch bug: a Run Script node that names a `scriptfile` but
is not in External Script mode (type 8) runs its (empty) inline script instead.
"""
import os
import plistlib
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXTERNAL_SCRIPT = 8

with open(os.path.join(ROOT, "info.plist"), "rb") as fh:
    plist = plistlib.load(fh)

objects = {o["uid"]: o for o in plist["objects"]}
connections = plist.get("connections", {})
errors = []

for uid, obj in objects.items():
    if obj["type"] != "alfred.workflow.action.script":
        continue
    cfg = obj.get("config", {})
    scriptfile = cfg.get("scriptfile", "")
    if not scriptfile:
        errors.append(f"{uid}: Run Script has no scriptfile (inline scripts are not allowed in v2)")
        continue
    if cfg.get("type") != EXTERNAL_SCRIPT:
        errors.append(f"{uid}: scriptfile={scriptfile} but type={cfg.get('type')} (must be {EXTERNAL_SCRIPT} = External Script)")
    if cfg.get("script"):
        errors.append(f"{uid}: inline script must be empty when scriptfile is set")
    if cfg.get("scriptargtype") != 1:
        errors.append(f"{uid}: scriptargtype must be 1 (argv)")
    path = os.path.join(ROOT, scriptfile)
    if not os.path.isfile(path):
        errors.append(f"{uid}: scriptfile {scriptfile} does not exist")
    else:
        if not os.access(path, os.X_OK):
            errors.append(f"{uid}: {scriptfile} is not executable (chmod +x)")
        with open(path, "rb") as fh:
            if not fh.readline().startswith(b"#!/usr/bin/osascript"):
                errors.append(f"{uid}: {scriptfile} must start with #!/usr/bin/osascript")

for src, conns in connections.items():
    if src not in objects:
        errors.append(f"connection from unknown uid {src}")
    for c in conns:
        if c["destinationuid"] not in objects:
            errors.append(f"{src} -> unknown uid {c['destinationuid']}")

keywords = {}
for uid, obj in objects.items():
    if obj["type"] == "alfred.workflow.input.keyword":
        keywords[obj["config"]["keyword"]] = uid
# Each keyword and the hide_my_email_mode value its Arg and Vars step must set.
EXPECTED_KEYWORDS = {"{var:trigger_keyword}": "create", "{var:view_keyword}": "view"}
if sorted(keywords) != sorted(EXPECTED_KEYWORDS):
    errors.append(f"expected keywords {sorted(EXPECTED_KEYWORDS)}, found {sorted(keywords)}")

# One Run Script only: a second Run Script object is a second GUI driver that Alfred does not serialise against
# the first (Running Instances "Sequentially" is per object) — hide-diagnose killed System Settings under hide.
# Every keyword reaches the same External Script and passes its mode in a variable instead.
run_scripts = [o for o in objects.values() if o["type"] == "alfred.workflow.action.script"]
if len(run_scripts) != 1:
    errors.append(f"expected exactly one Run Script (the only GUI driver), found {len(run_scripts)}")
if run_scripts and run_scripts[0]["config"].get("concurrently") is not False:
    errors.append("the Run Script must run instances sequentially (concurrently = false)")


def next_objects(uid):
    return [objects[c["destinationuid"]] for c in connections.get(uid, []) if c["destinationuid"] in objects]


# Each keyword → exactly one Arg and Vars step that sets its mode and passes {query} → the Run Script →
# Notification showing {query}.
for kw, uid in keywords.items():
    step1 = next_objects(uid)
    if len(step1) != 1 or step1[0]["type"] != "alfred.workflow.utility.argument":
        errors.append(f"keyword {kw}: must be wired to exactly one Arg and Vars step (found {[o['type'] for o in step1]})")
        continue
    argvars = step1[0]["config"]
    if argvars.get("argument") != "{query}":
        errors.append(f"keyword {kw}: Arg and Vars must pass {{query}} as the argument")
    want_mode = EXPECTED_KEYWORDS.get(kw)
    if argvars.get("variables", {}).get("hide_my_email_mode") != want_mode:
        errors.append(f"keyword {kw}: Arg and Vars must set hide_my_email_mode to {want_mode!r}")
    step2 = next_objects(step1[0]["uid"])
    if len(step2) != 1 or step2[0]["type"] != "alfred.workflow.action.script":
        errors.append(f"keyword {kw}: Arg and Vars must be wired to exactly one Run Script")
        continue
    step3 = next_objects(step2[0]["uid"])
    if not step3 or step3[0]["type"] != "alfred.workflow.output.notification":
        errors.append(f"keyword {kw}: Run Script not wired to a notification")
        continue
    if step3[0]["config"].get("text") != "{query}":
        errors.append(f"keyword {kw}: notification text must be {{query}} so failures are visible")

# Configure Workflow: both keywords and the deep link the script reads on macOS 27 and later.
config_defaults = {e.get("variable"): e.get("config", {}).get("default", "") for e in plist.get("userconfigurationconfig", [])}
if config_defaults.get("trigger_keyword") != "hide":
    errors.append("trigger_keyword must default to 'hide' (renaming it resets users' custom keyword)")
if config_defaults.get("view_keyword") != "hide-view":
    errors.append("view_keyword must default to 'hide-view'")
if not config_defaults.get("hide_my_email_url", "").startswith("x-apple.systempreferences:"):
    errors.append("hide_my_email_url must default to an x-apple.systempreferences: link")

# No leftovers: every object is a keyword or the target of a connection; every uidata entry names an object.
targets_all = {c["destinationuid"] for conns in connections.values() for c in conns}
for uid, obj in objects.items():
    if obj["type"] != "alfred.workflow.input.keyword" and uid not in targets_all:
        errors.append(f"{uid}: {obj['type']} is not connected to anything")
for uid in plist.get("uidata", {}):
    if uid not in objects:
        errors.append(f"uidata entry {uid} has no object")
if "hide-diagnose" in plist.get("readme", ""):
    errors.append("readme still mentions hide-diagnose")

if plist.get("version") != "2.1":
    errors.append(f"version is {plist.get('version')!r}, expected '2.1'")

if plist.get("category") != "Productivity":
    errors.append(f"category is {plist.get('category')!r}, expected 'Productivity' (Alfred sidebar category of the maintainer's install)")

if errors:
    print("\n".join("FAIL: " + e for e in errors))
    sys.exit(1)
print(f"ok   info.plist structure ({len(objects)} objects, {len(keywords)} keywords)")
