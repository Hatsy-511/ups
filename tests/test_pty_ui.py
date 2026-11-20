#!/usr/bin/env python3
import os
import pty
import time
import fcntl
import struct
import select
import signal
import termios
import tempfile
import shutil
import unittest

ROOT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
UPS_BIN = os.path.join(ROOT_DIR, "ups")


def set_pty_size(fd, rows, cols):
    winsize = struct.pack("HHHH", rows, cols, 0, 0)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, winsize)


def read_available(fd, timeout=0.6):
    chunks = []
    end = time.time() + timeout
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], max(0.05, end - time.time()))
        if not r:
            break
        try:
            data = os.read(fd, 4096)
            if not data:
                break
            chunks.append(data.decode("utf-8", errors="replace"))
        except OSError:
            break
    return "".join(chunks)


class TestPtyMobileUI(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="ups_pty_")
        self.home = os.path.join(self.tmp, "home")
        self.state = os.path.join(self.tmp, "state")
        self.etc = os.path.join(self.tmp, "etc")
        os.makedirs(self.home, exist_ok=True)
        os.makedirs(self.state, exist_ok=True)
        os.makedirs(self.etc, exist_ok=True)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def spawn_ups_pty(self, rows, cols, args=None):
        master_fd, slave_fd = pty.openpty()
        set_pty_size(slave_fd, rows, cols)
        pid = os.fork()
        if pid == 0:
            os.setsid()
            os.dup2(slave_fd, 0)
            os.dup2(slave_fd, 1)
            os.dup2(slave_fd, 2)
            if slave_fd > 2:
                os.close(slave_fd)
            os.close(master_fd)
            env = os.environ.copy()
            env.update(
                {
                    "UPS_TEST_MODE": "1",
                    "UPS_TEST_ROOT": "1",
                    "UPS_TEST_USER": "tester",
                    "UPS_TEST_HOME": self.home,
                    "UPS_ETC_DIR": self.etc,
                    "UPS_STATE_DIR": self.state,
                    "UPS_CONF_FILE": os.path.join(self.etc, "ups.conf"),
                    "UPS_NOANIM": "1",
                    "UPS_NO_FZF": "1",
                    "UPS_ROWS": str(rows),
                    "UPS_COLS": str(cols),
                    "HOME": self.home,
                    "TERM": "xterm-256color",
                }
            )
            cmd = [UPS_BIN] + (args or [])
            os.execve(UPS_BIN, cmd, env)
        os.close(slave_fd)
        return pid, master_fd

    def test_pty_40x30_navigation_and_exit(self):
        pid, fd = self.spawn_ups_pty(30, 40)
        try:
            out = read_available(fd, timeout=0.8)
            self.assertIn("ups", out)
            self.assertIn("Workspaces & Agents", out)
            self.assertIn("tip:", out)

            os.write(fd, b"\x1b[B")
            out2 = read_available(fd, timeout=0.5)
            self.assertIn("❯", out2)

            os.write(fd, b"2")
            out3 = read_available(fd, timeout=0.5)
            self.assertIn("Getting Started", out3)
            self.assertIn("Initial setup wizard", out3)

            os.write(fd, b"\x1b")
            out4 = read_available(fd, timeout=0.5)
            self.assertIn("Workspaces & Agents", out4)

            os.write(fd, b"0")
            out5 = read_available(fd, timeout=0.5)
            self.assertIn("Session closed", out5)
        finally:
            os.close(fd)
            try:
                os.waitpid(pid, 0)
            except ChildProcessError:
                pass

    def test_pty_40x14_compact_keyboard_viewport_and_shortcuts(self):
        pid, fd = self.spawn_ups_pty(14, 40)
        try:
            out = read_available(fd, timeout=0.8)
            self.assertIn("ups", out)
            self.assertNotIn("tip:", out)

            os.write(fd, b"?")
            out_help = read_available(fd, timeout=0.5)
            self.assertIn("Quick Shortcuts", out_help)

            os.write(fd, b"\n")
            read_available(fd, timeout=0.4)

            os.write(fd, b"/")
            out_pal = read_available(fd, timeout=0.5)
            self.assertIn("Fuzzy Command & Workspace Palette", out_pal)

            os.write(fd, b"about\r")
            out_about = read_available(fd, timeout=1.0)
            self.assertIn("ups v2.0.0", out_about)

            os.write(fd, b"\r")
            read_available(fd, timeout=0.5)

            os.write(fd, b"q")
            out_end = read_available(fd, timeout=0.5)
            self.assertIn("Session closed", out_end)
        finally:
            os.close(fd)
            try:
                os.waitpid(pid, 0)
            except ChildProcessError:
                pass


if __name__ == "__main__":
    unittest.main()
