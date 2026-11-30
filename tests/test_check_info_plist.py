#!/usr/bin/env python3
"""Tests for tests/check_info_plist.py: each one breaks a copy of the workflow in one way and expects the checker
to name it. Without these, a bug in the checker would let a broken info.plist through CI unnoticed.

Usage: python3 tests/test_check_info_plist.py   (or: python3 -m unittest discover -s tests)
"""
import contextlib
import io
import os
import plistlib
import shutil
import stat
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_info_plist as checker  # noqa: E402

REPO = checker.REPO_ROOT
MAIN = checker.MAIN_SCRIPT
DIAG = checker.DIAG_SCRIPT


class WorkflowCopy:
    """A temporary copy of info.plist and src/ that a test can break."""

    def __init__(self):
        self.root = tempfile.mkdtemp(prefix="hmm-plist-")
        shutil.copy2(os.path.join(REPO, "info.plist"), self.root)
        shutil.copytree(os.path.join(REPO, "src"), os.path.join(self.root, "src"))
        with open(os.path.join(self.root, "info.plist"), "rb") as fh:
            self.plist = plistlib.load(fh)

    def save(self):
        with open(os.path.join(self.root, "info.plist"), "wb") as fh:
            plistlib.dump(self.plist, fh)

    def errors(self):
        self.save()
        return checker.check(self.root)[0]

    def objects(self, type_):
        return [o for o in self.plist["objects"] if o["type"] == type_]

    def keyword(self, name):
        return next(o for o in self.objects("alfred.workflow.input.keyword") if o["config"]["keyword"] == name)

    def argvars_for(self, name):
        dest = self.plist["connections"][self.keyword(name)["uid"]][0]["destinationuid"]
        return next(o for o in self.plist["objects"] if o["uid"] == dest)

    def run_script(self):
        return self.objects("alfred.workflow.action.script")[0]

    def config_entry(self, variable):
        return next(e for e in self.plist["userconfigurationconfig"] if e["variable"] == variable)

    def edit_script(self, rel, old, new):
        path = os.path.join(self.root, rel)
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
        assert text.count(old) == 1, f"{old!r} found {text.count(old)} times in {rel}"
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text.replace(old, new))

    def cleanup(self):
        shutil.rmtree(self.root, ignore_errors=True)


class CheckerTest(unittest.TestCase):
    def setUp(self):
        self.wf = WorkflowCopy()
        self.addCleanup(self.wf.cleanup)

    def assertFlags(self, fragment):
        errors = self.wf.errors()
        self.assertTrue(any(fragment in e for e in errors), f"no error mentions {fragment!r}; errors: {errors}")

    # Baseline -----------------------------------------------------------------------------------------------

    def test_repo_workflow_passes(self):
        errors, n_objects, n_keywords = checker.check(REPO)
        self.assertEqual(errors, [])
        self.assertEqual((n_objects, n_keywords), (6, 2))

    def test_untouched_copy_passes(self):
        self.assertEqual(self.wf.errors(), [])

    # The Run Script (v2.0 launch bug, one GUI driver) ------------------------------------------------------

    def test_run_script_not_external(self):
        self.wf.run_script()["config"]["type"] = 0
        self.assertFlags("must be 8 = External Script")

    def test_run_script_inline_code(self):
        self.wf.run_script()["config"]["script"] = "display dialog 1"
        self.assertFlags("inline script must be empty")

    def test_run_script_without_scriptfile(self):
        self.wf.run_script()["config"]["scriptfile"] = ""
        self.assertFlags("has no scriptfile")

    def test_run_script_arg_as_query(self):
        self.wf.run_script()["config"]["scriptargtype"] = 0
        self.assertFlags("scriptargtype must be 1")

    def test_run_script_concurrent(self):
        self.wf.run_script()["config"]["concurrently"] = True
        self.assertFlags("sequentially")

    def test_second_run_script(self):
        extra = dict(self.wf.run_script(), uid="EXTRA-RUN-SCRIPT")
        self.wf.plist["objects"].append(extra)
        self.wf.plist["connections"]["EXTRA-RUN-SCRIPT"] = []
        self.wf.plist["connections"][self.wf.keyword("{var:trigger_keyword}")["uid"]].append({"destinationuid": "EXTRA-RUN-SCRIPT"})
        self.assertFlags("expected exactly one Run Script")

    def test_scriptfile_missing(self):
        os.remove(os.path.join(self.wf.root, MAIN))
        self.assertFlags("does not exist")

    def test_scriptfile_not_executable(self):
        path = os.path.join(self.wf.root, MAIN)
        os.chmod(path, os.stat(path).st_mode & ~(stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH))
        self.assertFlags("is not executable")

    def test_scriptfile_without_shebang(self):
        self.wf.edit_script(MAIN, "#!/usr/bin/osascript\n", "-- no shebang\n")
        self.assertFlags("must start with #!/usr/bin/osascript")

    # Keywords and their wiring ------------------------------------------------------------------------------

    def test_extra_keyword(self):
        kw = dict(self.wf.keyword("{var:trigger_keyword}"), uid="EXTRA-KEYWORD")
        kw["config"] = dict(kw["config"], keyword="hide-diagnose")
        self.wf.plist["objects"].append(kw)
        self.assertFlags("expected keywords")

    def test_keyword_without_space(self):
        self.wf.keyword("{var:trigger_keyword}")["config"]["withspace"] = False
        self.assertFlags("withspace must be true")

    def test_view_keyword_argument_required(self):
        self.wf.keyword("{var:view_keyword}")["config"]["argumenttype"] = 0
        self.assertFlags("{var:view_keyword}: argumenttype must be 1")

    def test_create_keyword_argument_optional(self):
        self.wf.keyword("{var:trigger_keyword}")["config"]["argumenttype"] = 1
        self.assertFlags("{var:trigger_keyword}: argumenttype must be 0")

    def test_modes_swapped(self):
        self.wf.argvars_for("{var:trigger_keyword}")["config"]["variables"]["hide_my_email_mode"] = "view"
        self.assertFlags("must set hide_my_email_mode to 'create'")

    def test_mode_variable_renamed_in_plist_only(self):
        variables = self.wf.argvars_for("{var:view_keyword}")["config"]["variables"]
        variables["mode"] = variables.pop("hide_my_email_mode")
        self.assertFlags("must set hide_my_email_mode to 'view'")

    def test_mode_variable_renamed_in_script_only(self):
        self.wf.edit_script(MAIN, 'property kModeVariable : "hide_my_email_mode"', 'property kModeVariable : "hmm_mode"')
        self.assertFlags("must set hmm_mode to")

    def test_argvars_does_not_pass_query(self):
        self.wf.argvars_for("{var:view_keyword}")["config"]["argument"] = ""
        self.assertFlags("must pass {query}")

    def test_keyword_skips_argvars(self):
        kw_uid = self.wf.keyword("{var:trigger_keyword}")["uid"]
        self.wf.plist["connections"][kw_uid] = [{"destinationuid": self.wf.run_script()["uid"]}]
        self.assertFlags("must be wired to exactly one Arg and Vars step")

    def test_notification_not_query(self):
        self.wf.objects("alfred.workflow.output.notification")[0]["config"]["text"] = "Done"
        self.assertFlags("notification text must be {query}")

    def test_notification_disconnected(self):
        self.wf.plist["connections"][self.wf.run_script()["uid"]] = []
        self.assertFlags("Run Script not wired to a notification")
        self.assertFlags("alfred.workflow.output.notification is not connected to anything")

    def test_connection_to_unknown_uid(self):
        self.wf.plist["connections"][self.wf.run_script()["uid"]].append({"destinationuid": "NO-SUCH-UID"})
        self.assertFlags("-> unknown uid NO-SUCH-UID")

    def test_orphan_uidata(self):
        self.wf.plist["uidata"]["NO-SUCH-UID"] = {"xpos": 0, "ypos": 0}
        self.assertFlags("uidata entry NO-SUCH-UID has no object")

    # Configure Workflow -------------------------------------------------------------------------------------

    def test_create_keyword_default_renamed(self):
        self.wf.config_entry("trigger_keyword")["config"]["default"] = "hidemail"
        self.assertFlags("trigger_keyword must default to 'hide'")

    def test_view_keyword_default_renamed(self):
        self.wf.config_entry("view_keyword")["config"]["default"] = "hideview"
        self.assertFlags("view_keyword must default to 'hide-view'")

    def test_link_default_not_settings_link(self):
        self.wf.config_entry("hide_my_email_url")["config"]["default"] = "https://example.com"
        self.assertFlags("hide_my_email_url must default to an x-apple.systempreferences: link")

    def test_link_variable_renamed_in_script_only(self):
        self.wf.edit_script(MAIN, 'property kLinkVariable : "hide_my_email_url"', 'property kLinkVariable : "hmm_link"')
        self.assertFlags("hmm_link must default to an x-apple.systempreferences: link")

    # Leftovers and metadata ---------------------------------------------------------------------------------

    def test_readme_mentions_hide_diagnose(self):
        self.wf.plist["readme"] += "\nRun hide-diagnose when it fails."
        self.assertFlags("readme still mentions hide-diagnose")

    def test_category_changed(self):
        self.wf.plist["category"] = "Tools"
        self.assertFlags("category is 'Tools'")

    def test_plist_version_bumped_alone(self):
        self.wf.plist["version"] = "9.9"
        self.assertFlags(f"{MAIN}: kVersion is")
        self.assertFlags(f"{DIAG}: kVersion is")

    def test_diagnose_version_left_behind(self):
        version = self.wf.plist["version"]
        self.wf.edit_script(DIAG, f'property kVersion : "{version}"', 'property kVersion : "0.0"')
        self.assertFlags(f"{DIAG}: kVersion is '0.0'")

    def test_header_version_left_behind(self):
        version = self.wf.plist["version"]
        self.wf.edit_script(MAIN, f"-- Hide My Mail for Alfred - v{version}\n", "-- Hide My Mail for Alfred - v0.0\n")
        self.assertFlags(f"{MAIN}: header line says v0.0")


class CommandLineTest(unittest.TestCase):
    def main_output(self, argv):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = checker.main(argv)
        return code, out.getvalue()

    def test_main_reports_and_exits_nonzero(self):
        wf = WorkflowCopy()
        self.addCleanup(wf.cleanup)
        wf.run_script()["config"]["type"] = 0
        wf.save()
        code, out = self.main_output(["check_info_plist.py", wf.root])
        self.assertEqual(code, 1)
        self.assertTrue(out.startswith("FAIL: "), out)

    def test_main_defaults_to_the_repo(self):
        code, out = self.main_output(["check_info_plist.py"])
        self.assertEqual(code, 0)
        self.assertTrue(out.startswith("ok   info.plist structure"), out)


class SourceAssumptionsTest(unittest.TestCase):
    """The checker reads properties from the script text; make sure the patterns still find them."""

    def test_properties_found_in_the_repo_scripts(self):
        for name in ("kVersion", "kModeVariable", "kLinkVariable"):
            self.assertIsNotNone(checker.script_property(REPO, MAIN, name), name)
        self.assertIsNotNone(checker.script_property(REPO, DIAG, "kVersion"))
        self.assertIsNotNone(checker.header_version(REPO, MAIN))
        self.assertIsNotNone(checker.header_version(REPO, DIAG))

    def test_script_property_ignores_comments_and_locals(self):
        root = tempfile.mkdtemp(prefix="hmm-prop-")
        self.addCleanup(shutil.rmtree, root, True)
        os.makedirs(os.path.join(root, "src"))
        with open(os.path.join(root, MAIN), "w", encoding="utf-8") as fh:
            fh.write('#!/usr/bin/osascript\n-- property kVersion : "commented"\n\tset kVersion to "local"\nproperty kVersion : "1.2"\n')
        self.assertEqual(checker.script_property(root, MAIN, "kVersion"), "1.2")
        self.assertIsNone(checker.script_property(root, MAIN, "kMissing"))
        self.assertIsNone(checker.script_property(root, "src/absent.applescript", "kVersion"))


if __name__ == "__main__":
    unittest.main(verbosity=1)
