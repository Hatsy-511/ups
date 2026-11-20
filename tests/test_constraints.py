#!/usr/bin/env python3
import os
import re
import sys
import glob
import unittest
import subprocess

ROOT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

ALLOWED_NON_ASCII = set(
    "◆◇■□▣◈◉○●▲△▼◐▸❯›·✓✗↑↓←→▰▱╭╮╰╯─│├┤"
    "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
    "—…‹›"
)


class TestHardConstraints(unittest.TestCase):
    def get_all_code_files(self):
        files = [
            os.path.join(ROOT_DIR, "ups"),
            os.path.join(ROOT_DIR, "install.sh"),
            os.path.join(ROOT_DIR, "scripts", "build.sh"),
            os.path.join(ROOT_DIR, ".github", "workflows", "ci.yml"),
        ]
        files.extend(sorted(glob.glob(os.path.join(ROOT_DIR, "src", "*.sh"))))
        files.extend(sorted(glob.glob(os.path.join(ROOT_DIR, "tests", "*.py"))))
        return [f for f in files if os.path.isfile(f)]

    def test_zero_comments_in_all_code_and_scripts(self):
        for path in self.get_all_code_files():
            with open(path, "r", encoding="utf-8") as fh:
                lines = fh.readlines()
            for idx, line in enumerate(lines, start=1):
                stripped = line.lstrip()
                if idx == 1 and stripped.startswith("#!"):
                    continue
                self.assertFalse(
                    stripped.startswith("#"),
                    f"Comment line found in {path}:{idx}: {line.strip()}",
                )
                if path.endswith(".sh") or os.path.basename(path) == "ups":
                    self.assertIsNone(
                        re.search(r"(?<=\s)#(?![A-Za-z0-9_}{\[\]\"'\\])", line),
                        f"Inline comment found in {path}:{idx}: {line.strip()}",
                    )

    def test_zero_emojis_only_safe_monochrome_symbols(self):
        for path in self.get_all_code_files():
            with open(path, "r", encoding="utf-8") as fh:
                content = fh.read()
            for ch in content:
                if ord(ch) > 127:
                    self.assertIn(
                        ch,
                        ALLOWED_NON_ASCII,
                        f"Disallowed non-ASCII / emoji character {ch!r} (U+{ord(ch):04X}) in {path}",
                    )

    def test_ups_always_lowercase_in_user_facing_output(self):
        res = subprocess.run(
            [os.path.join(ROOT_DIR, "ups"), "--help"],
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertIn("ups v2.0.0", res.stdout)
        self.assertNotIn("UPS ", res.stdout)

        res_ver = subprocess.run(
            [os.path.join(ROOT_DIR, "ups"), "--version"],
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertEqual(res_ver.stdout.strip(), "ups 2.0.0")

    def test_no_gemini_cli_offered(self):
        with open(os.path.join(ROOT_DIR, "ups"), "r", encoding="utf-8") as fh:
            text = fh.read()
        self.assertNotIn("Gemini CLI", text)
        self.assertNotIn("gemini-cli", text)


if __name__ == "__main__":
    unittest.main()
