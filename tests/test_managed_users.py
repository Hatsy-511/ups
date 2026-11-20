#!/usr/bin/env python3
import os
import re
import pty
import time
import shutil
import tarfile
import tempfile
import unittest
import datetime

from test_v1_parity import SandboxEnv
from test_pty_ui import set_pty_size, read_available, UPS_BIN

KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIabcdef user@phone"
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")


def days(n):
    return (datetime.date.today() + datetime.timedelta(days=n)).isoformat()


class UserBase(unittest.TestCase):
    def setUp(self):
        self.sb = SandboxEnv()
        self.homes = os.path.join(self.sb.tmp, "homes")
        os.makedirs(self.homes)
        self.users_dir = os.path.join(self.sb.var, "lib", "ups", "users")

    def tearDown(self):
        self.sb.cleanup()

    def ups(self, *args):
        return self.sb.run_ups(*args, extra_env={"UPS_HOME_DIR": self.homes})

    def calls(self):
        if not os.path.exists(self.sb.calls_log):
            return ""
        with open(self.sb.calls_log) as fh:
            return fh.read()

    def registry(self, user):
        with open(os.path.join(self.users_dir, f"{user}.user")) as fh:
            return fh.read()

    def add_key_user(self, user="amy", exp=None, extra=()):
        r = self.ups("--yes", "user", "add", user, "--key", KEY, "--exp", exp or days(30), *extra)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r


class TestManagedUserAdd(UserBase):
    def test_key_login_account_is_locked_down(self):
        self.add_key_user("amy", extra=("--ram", "1024", "--procs", "80", "--cpu", "100"))
        ak = os.path.join(self.homes, "amy", ".ssh", "authorized_keys")
        with open(ak) as fh:
            self.assertEqual(fh.read().strip(), KEY)
        self.assertEqual(oct(os.stat(ak).st_mode & 0o777), "0o600")
        self.assertEqual(oct(os.stat(os.path.dirname(ak)).st_mode & 0o777), "0o700")
        calls = self.calls()
        self.assertIn("passwd -l amy", calls)
        self.assertNotIn("chpasswd", calls)
        self.assertIn("daemon-reload", calls)
        self.assertIn("set-property --runtime user-", calls)
        reg = self.registry("amy")
        self.assertIn("MUSER_AUTH=key", reg)
        self.assertEqual(oct(os.stat(os.path.join(self.users_dir, "amy.user")).st_mode & 0o777), "0o600")
        with open(os.path.join(self.homes, "amy", ".profile")) as fh:
            self.assertIn("TMUX_TMPDIR", fh.read())

    def test_limits_use_cgroups_not_address_space(self):
        self.add_key_user("amy", extra=("--ram", "1000", "--procs", "50", "--cpu", "100"))
        lim = os.path.join(self.sb.etc, "security", "limits.d", "ups-user-amy.conf")
        with open(lim) as fh:
            text = fh.read()
        self.assertIn("amy hard nproc 50", text)
        self.assertNotIn(" as ", text)
        self.assertNotIn(" cpu ", text)
        slices = [
            os.path.join(self.sb.etc, "systemd", "system", d, "ups-limits.conf")
            for d in os.listdir(os.path.join(self.sb.etc, "systemd", "system"))
            if d.startswith("user-") and d.endswith(".slice.d")
        ]
        self.assertEqual(len(slices), 1)
        with open(slices[0]) as fh:
            unit = fh.read()
        for expected in ("MemoryMax=1000M", "MemoryHigh=900M", "CPUQuota=100%", "TasksMax=50"):
            self.assertIn(expected, unit)

    def test_password_mode_forces_change_at_first_login(self):
        r = self.ups("--yes", "user", "add", "bob", days(5), "512", "60")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("chpasswd", self.calls())
        self.assertIn("chage -d 0 bob", self.calls())
        self.assertIn("MUSER_AUTH=password", self.registry("bob"))

    def test_rejects_bad_input(self):
        cases = [
            (("--yes", "user", "add", "Bad Name", "--key", KEY), "Invalid username"),
            (("--yes", "user", "add", "root", "--key", KEY), "Invalid username"),
            (("--yes", "user", "add", "amy", "--key", "not-a-key"), "Invalid SSH public key"),
            (("--yes", "user", "add", "amy", "--key", KEY, "--exp", "2020-01-01"), "in the past"),
            (("--yes", "user", "add", "amy", "--key", KEY, "--exp", "soon"), "Invalid date"),
            (("--yes", "user", "add", "amy", "--key", KEY, "--ram", "10"), "Memory limit"),
            (("--yes", "user", "add", "amy", "--bogus"), "Unknown option"),
        ]
        for args, msg in cases:
            r = self.ups(*args)
            self.assertNotEqual(r.returncode, 0, args)
            self.assertIn(msg, r.stderr, args)
        self.assertNotIn("useradd", self.calls())

    def test_duplicate_is_refused(self):
        self.add_key_user("amy")
        r = self.ups("--yes", "user", "add", "amy", "--key", KEY)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("already a managed user", r.stderr)

    def test_dry_run_changes_nothing(self):
        r = self.ups("--dry-run", "--yes", "user", "add", "amy", "--key", KEY, "--exp", days(3))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("dry-run", r.stdout)
        self.assertNotIn("useradd", self.calls())
        self.assertFalse(os.path.exists(os.path.join(self.users_dir, "amy.user")))

    def test_legacy_prototype_registry_is_migrated(self):
        legacy = os.path.join(self.sb.var, "lib", "ups", "friends")
        os.makedirs(legacy)
        with open(os.path.join(legacy, "old.friend"), "w") as fh:
            fh.write("FRIEND_USER=old\nFRIEND_EXP=" + days(10) + "\nFRIEND_RAM_MB=1536\nFRIEND_PROCS=120\nFRIEND_TMUX_SOCK=/tmp/x\n")
        lim_dir = os.path.join(self.sb.etc, "security", "limits.d")
        os.makedirs(lim_dir)
        with open(os.path.join(lim_dir, "ups-friend-old.conf"), "w") as fh:
            fh.write("old hard nproc 120\nold hard as 1572864\nold hard cpu 60\n")
        r = self.ups("user", "list")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("old", r.stdout)
        self.assertIn("active", r.stdout)
        self.assertFalse(os.path.exists(legacy))
        self.assertTrue(os.path.isdir(legacy + ".migrated"))
        reg = self.registry("old")
        self.assertIn("MUSER_USER=old", reg)
        self.assertNotIn("FRIEND_", reg)
        self.assertNotIn("TMUX_SOCK", reg)
        with open(os.path.join(lim_dir, "ups-user-old.conf")) as fh:
            text = fh.read()
        self.assertIn("old hard nproc 120", text)
        self.assertNotIn(" as ", text)
        self.assertNotIn(" cpu ", text)
        self.assertFalse(os.path.exists(os.path.join(lim_dir, "ups-friend-old.conf")))

    def test_previous_account_layout_is_migrated(self):
        legacy = os.path.join(self.sb.var, "lib", "ups", "accounts")
        os.makedirs(legacy)
        with open(os.path.join(legacy, "mid.account"), "w") as fh:
            fh.write("ACCT_USER=mid\nACCT_EXP=" + days(9) + "\nACCT_AUTH=key\nACCT_RAM_MB=2048\nACCT_PROCS=90\nACCT_CPU=100\nACCT_DISK_MB=4096\nACCT_LOCKED=0\n")
        r = self.ups("user", "list")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("mid", r.stdout)
        reg = self.registry("mid")
        self.assertIn("MUSER_RAM_MB=2048", reg)
        self.assertNotIn("ACCT_", reg)
        self.assertTrue(os.path.isdir(legacy + ".migrated"))


class TestManagedUserLifecycle(UserBase):
    def test_list_shows_cards_and_states(self):
        self.add_key_user("amy", exp=days(30))
        self.add_key_user("bob", exp=days(2))
        out = ANSI.sub("", self.ups("user", "list").stdout)
        self.assertIn("2 registered", out)
        self.assertRegex(out, r"● amy\s+active · 30d left")
        self.assertRegex(out, r"▲ bob\s+expiring · 2d left")
        self.assertIn("▱", out)
        self.assertIn("1 active · ▲ 1 soon", out.replace("● ", ""))
        for line in out.splitlines():
            self.assertLessEqual(len(line), 40, line)

    def test_extend_edit_lock_unlock(self):
        self.add_key_user("amy", exp=days(10))
        r = self.ups("--yes", "user", "extend", "amy", "5")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(f"MUSER_EXP={days(15)}", self.registry("amy"))
        self.assertIn(f"chage -E {days(16)} amy", self.calls())
        r = self.ups("--yes", "user", "edit", "amy", "--ram", "2048", "--cpu", "200")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("MUSER_RAM_MB=2048", self.registry("amy"))
        self.assertIn("MemoryMax=2048M", self.read_slice())
        r = self.ups("--yes", "user", "lock", "amy")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("chage -E 0 amy", self.calls())
        self.assertIn("terminate-user amy", self.calls())
        self.assertIn("MUSER_LOCKED=1", self.registry("amy"))
        self.assertIn("locked", ANSI.sub("", self.ups("user", "list").stdout))
        r = self.ups("--yes", "user", "unlock", "amy")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("MUSER_LOCKED=0", self.registry("amy"))
        self.assertIn(f"chage -E {days(16)} amy", self.calls())

    def read_slice(self):
        base = os.path.join(self.sb.etc, "systemd", "system")
        for d in os.listdir(base):
            if d.startswith("user-"):
                with open(os.path.join(base, d, "ups-limits.conf")) as fh:
                    return fh.read()
        return ""

    def test_extend_to_none_and_bad_date(self):
        self.add_key_user("amy", exp=days(10))
        self.assertEqual(self.ups("--yes", "user", "extend", "amy", "none").returncode, 0)
        self.assertIn("MUSER_EXP=''", self.registry("amy"))
        self.assertIn("chage -E -1 amy", self.calls())
        r = self.ups("--yes", "user", "extend", "amy", "2020-01-01")
        self.assertNotEqual(r.returncode, 0)

    def test_add_extra_key(self):
        self.add_key_user("amy")
        key2 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIzzzzzz laptop"
        r = self.ups("--yes", "user", "key", "amy", key2)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(os.path.join(self.homes, "amy", ".ssh", "authorized_keys")) as fh:
            self.assertEqual(len(fh.read().strip().splitlines()), 2)

    def test_share_card_has_connection_details_and_no_secret(self):
        self.add_key_user("amy")
        with open(os.path.join(self.sb.etc, "ssh", "sshd_config"), "w") as fh:
            fh.write("Include /etc/ssh/sshd_config.d/*.conf\nPort 2222\n")
        r = self.ups("user", "share", "amy")
        self.assertEqual(r.returncode, 0, r.stderr)
        out = ANSI.sub("", r.stdout)
        self.assertIn("ssh amy@", out)
        self.assertIn("-p 2222", out)
        self.assertIn("ssh key (yours)", out)
        self.assertNotIn("TestPass123", out)

    def test_show_details(self):
        self.add_key_user("amy")
        out = ANSI.sub("", self.ups("user", "show", "amy").stdout)
        for needle in ("login   : key (1 key)", "disk    : 4096M cap", "ram     :"):
            self.assertIn(needle, out)


class TestManagedUserRemoveAndSweep(UserBase):
    def test_remove_only_touches_registered_users(self):
        for name in ("root", "tester"):
            r = self.ups("--yes", "user", "remove", name)
            self.assertNotEqual(r.returncode, 0)
        self.assertNotIn("userdel", self.calls())

    def test_remove_archives_home_and_cleans_state(self):
        self.add_key_user("amy")
        with open(os.path.join(self.homes, "amy", "notes.txt"), "w") as fh:
            fh.write("keep me")
        r = self.ups("--yes", "user", "remove", "amy")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("userdel -r amy", self.calls())
        backups = os.path.join(self.sb.home, "backups")
        archives = [f for f in os.listdir(backups) if f.startswith("user-amy-")]
        self.assertEqual(len(archives), 1)
        path = os.path.join(backups, archives[0])
        self.assertEqual(oct(os.stat(path).st_mode & 0o777), "0o600")
        with tarfile.open(path) as tf:
            self.assertTrue(any(n.endswith("notes.txt") for n in tf.getnames()))
        self.assertFalse(os.path.exists(os.path.join(self.users_dir, "amy.user")))
        self.assertFalse(os.path.exists(os.path.join(self.sb.etc, "security", "limits.d", "ups-user-amy.conf")))
        base = os.path.join(self.sb.etc, "systemd", "system")
        self.assertEqual([d for d in os.listdir(base) if d.startswith("user-")], [])

    def test_remove_no_archive(self):
        self.add_key_user("amy")
        r = self.ups("--yes", "user", "remove", "amy", "--no-archive")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.isdir(os.path.join(self.sb.home, "backups")) and
                         any(f.startswith("user-amy") for f in os.listdir(os.path.join(self.sb.home, "backups"))))

    def expire(self, user, days_ago):
        path = os.path.join(self.users_dir, f"{user}.user")
        with open(path) as fh:
            text = fh.read()
        text = re.sub(r"MUSER_EXP=\S+", f"MUSER_EXP={days(-days_ago)}", text)
        with open(path, "w") as fh:
            fh.write(text)

    def test_sweep_reports_and_purges_after_grace(self):
        self.add_key_user("amy")
        self.add_key_user("bob")
        self.expire("amy", 2)
        self.expire("bob", 20)
        out = ANSI.sub("", self.ups("--yes", "user", "sweep").stdout)
        self.assertIn("2 expired", out)
        self.assertTrue(os.path.exists(os.path.join(self.users_dir, "bob.user")))
        r = self.ups("--yes", "user", "sweep", "--purge")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.users_dir, "bob.user")))
        self.assertTrue(os.path.exists(os.path.join(self.users_dir, "amy.user")))
        self.assertIn("1 purged", ANSI.sub("", r.stdout))

    def test_timer_on_off(self):
        sysd = os.path.join(self.sb.etc, "systemd", "system")
        r = self.ups("user", "timer", "on")
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(os.path.join(sysd, "ups-user-sweep.service")) as fh:
            self.assertIn("user sweep", fh.read())
        self.assertIn("enable --now ups-user-sweep.timer", self.calls())
        self.assertIn("on", self.ups("user", "timer", "status").stdout)
        self.assertEqual(self.ups("user", "timer", "off").returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(sysd, "ups-user-sweep.timer")))


class TestManagedUserPtyMenu(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="ups_user_pty_")
        self.state = os.path.join(self.tmp, "state")
        self.etc = os.path.join(self.tmp, "etc")
        self.home = os.path.join(self.tmp, "home")
        for d in (self.state, self.etc, self.home, os.path.join(self.state, "users")):
            os.makedirs(d, exist_ok=True)
        with open(os.path.join(self.state, "users", "amy.user"), "w") as fh:
            fh.write(
                "MUSER_USER=amy\nMUSER_UID=2001\n"
                f"MUSER_EXP={days(30)}\nMUSER_RAM_MB=1024\nMUSER_PROCS=80\n"
                "MUSER_CPU=150\nMUSER_DISK_MB=4096\nMUSER_AUTH=key\nMUSER_LOCKED=0\n"
            )

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def spawn(self, rows, cols):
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
                    "UPS_TEST_HOME": self.home, "UPS_ETC_DIR": self.etc, "UPS_STATE_DIR": self.state,
                    "UPS_CONF_FILE": os.path.join(self.etc, "ups.conf"), "UPS_NOANIM": "1",
                    "UPS_ROWS": str(rows), "UPS_COLS": str(cols), "HOME": self.home,
                    "TERM": "xterm-256color",
                }
            )
            os.execve(UPS_BIN, [UPS_BIN, "user"], env)
        os.close(slave)
        return pid, master

    def last_frame(self, text):
        frames = ANSI.sub("", text.replace("\x1b[H\x1b[J", "\x00")).split("\x00")
        return [f for f in frames if f.strip()][-1]

    def test_menu_and_detail_fit_40x14(self):
        pid, fd = self.spawn(14, 40)
        try:
            main = self.last_frame(read_available(fd, 1.2))
            self.assertIn("users", main)
            self.assertIn("+ add user", main)
            self.assertIn("amy", main)
            for line in main.splitlines():
                self.assertLessEqual(len(line.rstrip()), 40, line)
            os.write(fd, b"2")
            detail = self.last_frame(read_available(fd, 1.2))
            self.assertIn("amy", detail)
            self.assertIn("ram", detail)
            self.assertIn("share access card", detail)
            self.assertLessEqual(len(detail.splitlines()), 14)
            for line in detail.splitlines():
                self.assertLessEqual(len(line.rstrip()), 40, line)
            os.write(fd, b"0")
            back = self.last_frame(read_available(fd, 1.0))
            self.assertIn("+ add user", back)
            os.write(fd, b"0")
            time.sleep(0.5)
        finally:
            try:
                os.kill(pid, 9)
            except OSError:
                pass
            os.waitpid(pid, 0)
            os.close(fd)


if __name__ == "__main__":
    unittest.main()
