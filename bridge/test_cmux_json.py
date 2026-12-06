"""Tests for cmux_json.py. Run: python3 -m unittest discover bridge"""
import json
import os
import tempfile
import unittest

from cmux_json import main, set_password_mode, strip_jsonc


def mode(text):
    return json.loads(strip_jsonc(text))["automation"]["socketControlMode"]


class SetPasswordMode(unittest.TestCase):
    def check(self, src, keep=None):
        out = set_password_mode(src)
        self.assertEqual(mode(out), "password", out)
        for k, v in (keep or {}).items():
            self.assertEqual(json.loads(strip_jsonc(out))[k], v, out)
        return out

    def test_compact_empty(self):
        self.check("{}")

    def test_compact_with_member(self):
        self.check('{"theme":"dark"}', keep={"theme": "dark"})

    def test_empty_multiline(self):
        self.check("{\n}\n")

    def test_multiline_with_member(self):
        self.check('{\n  "theme": "dark"\n}\n', keep={"theme": "dark"})

    def test_comment_before_object(self):
        out = self.check('// my settings {\n{ "theme": "dark" }\n', keep={"theme": "dark"})
        self.assertTrue(out.startswith("// my settings {\n"))

    def test_only_comments_in_object(self):
        out = self.check("{\n  // nothing yet\n}\n")
        self.assertIn("// nothing yet", out)

    def test_empty_file(self):
        self.check("")

    def test_existing_mode_replaced(self):
        out = self.check('{\n  // "socketControlMode": "x",\n  "automation": {"socketControlMode": "cmuxOnly"}\n}')
        self.assertIn('// "socketControlMode": "x"', out)

    def test_automation_without_mode(self):
        self.check('{"automation":{"other":1}}', keep={"automation": {"other": 1, "socketControlMode": "password"}})

    def test_automation_empty(self):
        self.check('{"automation":{}}')

    def test_already_set(self):
        self.assertIsNone(set_password_mode('{"automation":{"socketControlMode":"password"}}'))

    def test_backup_only_when_changed(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "cmux.json")
            with open(p, "w") as f:
                f.write('{"theme": "dark"}')
            main(p)
            main(p)  # already set: no second backup
            backups = [n for n in os.listdir(d) if n.startswith("cmux.json.bak.")]
            self.assertEqual(len(backups), 1)
            with open(os.path.join(d, backups[0])) as f:
                self.assertEqual(f.read(), '{"theme": "dark"}')

    def test_missing_file_is_created(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "cmux.json")
            main(p)
            self.assertEqual(mode(open(p).read()), "password")


if __name__ == "__main__":
    unittest.main()
