#!/usr/bin/env python3
"""Structural checks on info.plist that `plutil -lint` cannot do.

Catches the v2.0 launch bug: a Run Script node that names a `scriptfile` but
is not in External Script mode (type 8) runs its (empty) inline script instead.

Usage: python3 tests/check_info_plist.py [workflow root]
The root (default: the repo) holds info.plist and src/. tests/test_check_info_plist.py
points it at mutated copies to prove that each check fails when it should.
"""
import os
import plistlib
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXTERNAL_SCRIPT = 8
MAIN_SCRIPT = "src/hide-my-mail.applescript"
DIAG_SCRIPT = "src/diagnose.applescript"
# Alfred keyword argumenttype: 0 = argument required, 1 = argument optional, 2 = no argument.
ARG_REQUIRED, ARG_OPTIONAL = 0, 1


def script_property(root, script, name):
    """The text value of `property <name> : "<value>"` in an AppleScript source, or None."""
    try:
        with open(os.path.join(root, script), encoding="utf-8") as fh:
            m = re.search(r'^property ' + re.escape(name) + r' : "([^"]*)"', fh.read(), re.M)
    except OSError:
        return None
    return m.group(1) if m else None


def header_version(root, script):
    """The version in the script's second line (`-- Hide My Mail ... - v2.1`), or None."""
    try:
        with open(os.path.join(root, script), encoding="utf-8") as fh:
            fh.readline()
            m = re.search(r" - v(\S+)\s*$", fh.readline())
    except OSError:
        return None
    return m.group(1) if m else None


def check(root):
    """Returns (errors, object count, keyword count) for the workflow at root."""
    with open(os.path.join(root, "info.plist"), "rb") as fh:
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
        path = os.path.join(root, scriptfile)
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
            keywords[obj.get("config", {}).get("keyword")] = uid
    # Each keyword: the hide_my_email_mode value its Arg and Vars step must set, and its argument type. hide needs a
    # label; hide-view alone opens the list (README), so its argument is optional.
    EXPECTED_KEYWORDS = {"{var:trigger_keyword}": ("create", ARG_REQUIRED), "{var:view_keyword}": ("view", ARG_OPTIONAL)}
    if sorted(keywords, key=str) != sorted(EXPECTED_KEYWORDS):
        errors.append(f"expected keywords {sorted(EXPECTED_KEYWORDS)}, found {sorted(keywords, key=str)}")

    # One Run Script only: a second Run Script object is a second GUI driver that Alfred does not serialise against
    # the first (Running Instances "Sequentially" is per object) — hide-diagnose killed System Settings under hide.
    # Every keyword reaches the same External Script and passes its mode in a variable instead.
    run_scripts = [o for o in objects.values() if o["type"] == "alfred.workflow.action.script"]
    if len(run_scripts) != 1:
        errors.append(f"expected exactly one Run Script (the only GUI driver), found {len(run_scripts)}")
    if run_scripts and run_scripts[0]["config"].get("concurrently") is not False:
        errors.append("the Run Script must run instances sequentially (concurrently = false)")

    # The variable names the script reads must be the ones info.plist sets.
    mode_var = script_property(root, MAIN_SCRIPT, "kModeVariable")
    link_var = script_property(root, MAIN_SCRIPT, "kLinkVariable")
    if mode_var is None or link_var is None:
        errors.append(f"{MAIN_SCRIPT}: kModeVariable or kLinkVariable property not found")

    def next_objects(uid):
        return [objects[c["destinationuid"]] for c in connections.get(uid, []) if c["destinationuid"] in objects]

    # Each keyword → exactly one Arg and Vars step that sets its mode and passes {query} → the Run Script →
    # Notification showing {query}.
    for kw, uid in keywords.items():
        want_mode, want_argtype = EXPECTED_KEYWORDS.get(kw, (None, None))
        kw_cfg = objects[uid].get("config", {})
        # withspace: Alfred needs a space after the keyword. Without it, "hide" also matches "hide-view …" and
        # creates an address labelled "-view …".
        if kw_cfg.get("withspace") is not True:
            errors.append(f"keyword {kw}: withspace must be true (a space after the keyword)")
        if want_argtype is not None and kw_cfg.get("argumenttype") != want_argtype:
            errors.append(f"keyword {kw}: argumenttype must be {want_argtype}, found {kw_cfg.get('argumenttype')}")
        step1 = next_objects(uid)
        if len(step1) != 1 or step1[0]["type"] != "alfred.workflow.utility.argument":
            errors.append(f"keyword {kw}: must be wired to exactly one Arg and Vars step (found {[o['type'] for o in step1]})")
            continue
        argvars = step1[0]["config"]
        if argvars.get("argument") != "{query}":
            errors.append(f"keyword {kw}: Arg and Vars must pass {{query}} as the argument")
        if mode_var and argvars.get("variables", {}).get(mode_var) != want_mode:
            errors.append(f"keyword {kw}: Arg and Vars must set {mode_var} to {want_mode!r}")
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
    if link_var and not config_defaults.get(link_var, "").startswith("x-apple.systempreferences:"):
        errors.append(f"{link_var} must default to an x-apple.systempreferences: link")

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

    # One version everywhere: info.plist, both scripts' kVersion, and their header lines. The CHANGELOG is compared
    # in tests/headless.sh.
    version = plist.get("version")
    for script in (MAIN_SCRIPT, DIAG_SCRIPT):
        if script_property(root, script, "kVersion") != version:
            errors.append(f"{script}: kVersion is {script_property(root, script, 'kVersion')!r}, info.plist version is {version!r}")
        if header_version(root, script) != version:
            errors.append(f"{script}: header line says v{header_version(root, script)}, info.plist version is {version!r}")

    if plist.get("category") != "Productivity":
        errors.append(f"category is {plist.get('category')!r}, expected 'Productivity' (Alfred sidebar category of the maintainer's install)")

    return errors, len(objects), len(keywords)


def main(argv):
    root = os.path.abspath(argv[1]) if len(argv) > 1 else REPO_ROOT
    errors, n_objects, n_keywords = check(root)
    if errors:
        print("\n".join("FAIL: " + e for e in errors))
        return 1
    print(f"ok   info.plist structure ({n_objects} objects, {n_keywords} keywords)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
