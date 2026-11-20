#!/usr/bin/env python3
import os
import re
import pty
import shutil
import tempfile
import unittest

from test_pty_ui import set_pty_size, read_available, UPS_BIN

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")


def spawn(rows, cols, extra=None):
    tmp = tempfile.mkdtemp(prefix="ups_ui_")
    state = os.path.join(tmp, "state")
    etc = os.path.join(tmp, "etc")
    home = os.path.join(tmp, "home")
    for d in (state, etc, home):
        os.makedirs(d, exist_ok=True)
    master, slave = pty.openpty()
    set_pty_size(slave, rows, cols)
    pid = os.fork()
    if pid == 0:
        os.setsid()
        for fd in (0, 1, 2):
            os.dup2(slave, fd)
        os.close(master)
        env = os.environ.copy()
        env.update(
            {
                "UPS_TEST_MODE": "1", "UPS_TEST_ROOT": "1", "UPS_TEST_USER": "tester",
                "UPS_TEST_HOME": home, "UPS_ETC_DIR": etc, "UPS_STATE_DIR": state,
                "UPS_CONF_FILE": os.path.join(etc, "ups.conf"), "UPS_NOANIM": "1",
                "UPS_ROWS": str(rows), "UPS_COLS": str(cols), "HOME": home,
                "TERM": "xterm-256color",
            }
        )
        if extra:
            env.update(extra)
        os.execve(UPS_BIN, [UPS_BIN], env)
    os.close(slave)
    return pid, master, tmp


def last_frame(raw):
    frames = ANSI.sub("", raw.replace("\x1b[H\x1b[J", "\x00")).split("\x00")
    frames = [f.replace("\r", "") for f in frames if f.strip()]
    return frames[-1]


class UiSession:
    def __init__(self, rows, cols, extra=None):
        self.pid, self.fd, self.tmp = spawn(rows, cols, extra)
        self.frame = last_frame(read_available(self.fd, 1.5))

    def press(self, data):
        os.write(self.fd, data)
        self.frame = last_frame(read_available(self.fd, 1.0))
        return self.frame

    def close(self):
        try:
            os.kill(self.pid, 9)
        except OSError:
            pass
        try:
            os.waitpid(self.pid, 0)
        except ChildProcessError:
            pass
        os.close(self.fd)
        shutil.rmtree(self.tmp, ignore_errors=True)


class TestUiLayout(unittest.TestCase):
    def test_main_menu_is_framed_and_fits_every_size(self):
        for rows, cols in ((14, 40), (12, 36), (10, 30), (24, 60), (30, 40)):
            ui = UiSession(rows, cols)
            try:
                lines = ui.frame.split("\n")
                self.assertLessEqual(len(lines), rows - 1, (rows, cols, ui.frame))
                for line in lines:
                    self.assertLessEqual(len(line.rstrip()), cols, (rows, cols, line))
                self.assertTrue(lines[0].startswith("╭"), ui.frame)
                self.assertIn("╰", ui.frame)
                self.assertRegex(ui.frame, r"❯\s+1\s")
                self.assertIn("0  Exit", ui.frame)
            finally:
                ui.close()

    def test_dashboard_header_shows_resource_bars(self):
        ui = UiSession(14, 40)
        try:
            self.assertIn("ups v2.0.0", ui.frame)
            self.assertRegex(ui.frame, r"ram [▰▱]{6} \d+%  disk [▰▱]{6} \d+%")
        finally:
            ui.close()

    def test_scroll_indicator_when_list_exceeds_window(self):
        ui = UiSession(14, 40)
        try:
            self.assertRegex(ui.frame, r"▼ \d+ ─╯")
            for _ in range(9):
                ui.press(b"\x1b[B")
            self.assertIn("▲", ui.frame.splitlines()[-3])
            self.assertIn("System & Safety", ui.frame)
        finally:
            ui.close()

    def test_category_tabs_switch_with_arrow_keys(self):
        ui = UiSession(14, 40)
        try:
            frame = ui.press(b"6")
            self.assertIn("Users & Accounts", frame.splitlines()[0])
            self.assertIn("[◉]", frame)
            self.assertIn("6/10", frame.splitlines()[0])
            frame = ui.press(b"\x1b[C")
            self.assertIn("Continuity & Backups", frame.splitlines()[0])
            self.assertIn("[▼]", frame)
            ui.press(b"\x1b[D")
            frame = ui.press(b"\x1b[D")
            self.assertIn("Security & Firewall", frame.splitlines()[0])
            for _ in range(4):
                frame = ui.press(b"\x1b[D")
            self.assertIn("1/10", frame.splitlines()[0])
            frame = ui.press(b"\x1b[D")
            self.assertIn("10/10", frame.splitlines()[0])
            for line in frame.split("\n"):
                self.assertLessEqual(len(line.rstrip()), 40, line)
        finally:
            ui.close()

    def test_main_selection_is_restored_after_back(self):
        ui = UiSession(14, 40)
        try:
            ui.press(b"6")
            frame = ui.press(b"0")
            self.assertRegex(frame, r"❯\s+6\s+◉")
        finally:
            ui.close()

    def test_two_digit_index_keeps_columns_aligned(self):
        ui = UiSession(30, 40)
        try:
            rows = {ln.split("│")[1].strip()[:3]: ln for ln in ui.frame.splitlines() if "│" in ln}
            nine = next(ln for ln in ui.frame.splitlines() if "Monitor & Diagnostics" in ln)
            ten = next(ln for ln in ui.frame.splitlines() if "System & Safety" in ln)
            self.assertEqual(nine.index("◐"), ten.index("■"))
            self.assertTrue(rows)
        finally:
            ui.close()

    def test_mono_classic_theme_falls_back_to_ascii_borders(self):
        ui = UiSession(14, 40, {"UPS_THEME": "mono-classic"})
        try:
            self.assertTrue(ui.frame.startswith("+-"), ui.frame)
            self.assertNotIn("╭", ui.frame)
            self.assertIn("|", ui.frame)
        finally:
            ui.close()


if __name__ == "__main__":
    unittest.main()
