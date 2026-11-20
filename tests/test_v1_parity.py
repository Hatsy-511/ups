#!/usr/bin/env python3
import os
import stat
import shutil
import tempfile
import unittest
import subprocess

ROOT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
UPS_BIN = os.path.join(ROOT_DIR, "ups")


class SandboxEnv:
    def __init__(self, ubuntu_version="22.04", codename="jammy"):
        self.tmp = tempfile.mkdtemp(prefix=f"ups_test_{ubuntu_version}_")
        self.etc = os.path.join(self.tmp, "etc")
        self.var = os.path.join(self.tmp, "var")
        self.usr_bin = os.path.join(self.tmp, "usr_bin")
        self.home = os.path.join(self.tmp, "home", "tester")
        self.mock_bin = os.path.join(self.tmp, "mock_bin")
        self.calls_log = os.path.join(self.tmp, "mock_calls.log")

        for d in [
            self.etc,
            os.path.join(self.etc, "ssh", "sshd_config.d"),
            os.path.join(self.var, "log"),
            os.path.join(self.var, "lib", "ups"),
            os.path.join(self.var, "run"),
            self.usr_bin,
            self.home,
            os.path.join(self.home, ".local", "bin"),
            self.mock_bin,
        ]:
            os.makedirs(d, exist_ok=True)

        with open(os.path.join(self.etc, "os-release"), "w") as f:
            f.write(
                f'ID=ubuntu\nVERSION_ID="{ubuntu_version}"\n'
                f'PRETTY_NAME="Ubuntu {ubuntu_version} LTS"\n'
                f"VERSION_CODENAME={codename}\nUBUNTU_CODENAME={codename}\n"
            )

        with open(os.path.join(self.etc, "passwd"), "w") as f:
            f.write(
                "root:x:0:0:root:/root:/bin/bash\n"
                f"tester:x:1000:1000:Tester:{self.home}:/bin/bash\n"
            )

        with open(os.path.join(self.etc, "ssh", "sshd_config"), "w") as f:
            f.write("Include /etc/ssh/sshd_config.d/*.conf\nPort 22\n")

        shutil.copy2(UPS_BIN, os.path.join(self.usr_bin, "ups"))
        self._create_mocks()

    def _create_mocks(self):
        mocks = {
            "apt-get": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "apt-mark": "echo 'git\ntmux\ncurl'",
            "dpkg": "echo amd64",
            "dpkg-reconfigure": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "systemctl": (
                "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"\n"
                "if [[ \"$1\" == \"is-active\" ]]; then echo active; fi\n"
                "exit 0"
            ),
            "timedatectl": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "ufw": (
                "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"\n"
                "if [[ \"$1\" == \"status\" ]]; then echo \"[ 1] 22/tcp ALLOW IN Anywhere\"; fi\n"
                "exit 0"
            ),
            "fail2ban-client": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; echo 'Status for the jail: sshd'; exit 0",
            "sshd": (
                "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"\n"
                "if [[ \"$1\" == \"-T\" ]]; then\n"
                "  echo 'port 22'\n"
                "  echo 'passwordauthentication no'\n"
                "  echo 'permitrootlogin no'\n"
                "  echo 'pubkeyauthentication yes'\n"
                "  echo 'clientaliveinterval 60'\n"
                "fi\n"
                "exit 0"
            ),
            "ss": "echo 'State Recv-Q Send-Q Local Address:Port Peer Address:Port'; exit 0",
            "loginctl": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "pkill": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "useradd": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "userdel": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "usermod": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "chpasswd": "cat >/dev/null; echo \"$0\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "passwd": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "chage": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "gpasswd": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "node": "echo v22.11.0",
            "npm": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; echo 10.9.0",
            "docker": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; echo 'Docker version 27.3.1'",
            "gh": "echo 'gh version 2.60.0'",
            "git-lfs": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; echo 'git-lfs/3.5.1'",
            "php": "echo 'PHP 8.3.6'",
            "composer": "echo 'Composer version 2.8.1'",
            "java": "echo 'openjdk 21.0.5'",
            "pip3": "echo 'pip 24.0'",
            "pipx": "echo '1.6.0'",
            "claude": "echo '1.0.0'",
            "agy": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; echo 'agy 2.0.0'",
            "caddy": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; echo 'v2.8.4'",
            "htop": "echo 'htop 3.3.0'",
            "rsync": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; echo 'rsync version 3.2.7'",
            "journalctl": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; echo 'Nov 18 08:00:00 vps systemd[1]: Started service.'",
            "reboot": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "shutdown": "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"; exit 0",
            "gpg": "cat >/dev/null; exit 0",
            "curl": (
                "echo \"$0 $*\" >> \"$UPS_CALLS_LOG\"\n"
                "prev=\"\"\n"
                "for arg in \"$@\"; do\n"
                "  if [[ \"$prev\" == \"-o\" ]]; then\n"
                "    if [[ \"$*\" == *\"ups.sha256\"* ]]; then\n"
                "      sha256sum \"$UPS_USR_BIN/ups\" | awk '{print $1 \"  ups\"}' > \"$arg\"\n"
                "    else\n"
                "      cp \"$UPS_USR_BIN/ups\" \"$arg\" 2>/dev/null || true\n"
                "    fi\n"
                "  fi\n"
                "  prev=\"$arg\"\n"
                "done\n"
                "echo '#!/usr/bin/env bash'\n"
                "exit 0"
            ),
        }
        for name, body in mocks.items():
            p = os.path.join(self.mock_bin, name)
            with open(p, "w") as f:
                f.write("#!/usr/bin/env bash\n" + body + "\n")
            os.chmod(p, stat.S_IRWXU | stat.S_IRGRP | stat.S_IXGRP | stat.S_IROTH | stat.S_IXOTH)

    def run_ups(self, *args, input_text=None, extra_env=None):
        env = os.environ.copy()
        env.update(
            {
                "UPS_TEST_MODE": "1",
                "UPS_TEST_ROOT": "1",
                "UPS_TEST_USER": "tester",
                "UPS_TEST_HOME": self.home,
                "UPS_TEST_PASS": "TestPass123!",
                "UPS_ETC_DIR": self.etc,
                "UPS_VAR_DIR": self.var,
                "UPS_USR_BIN": self.usr_bin,
                "UPS_CONF_FILE": os.path.join(self.etc, "ups.conf"),
                "UPS_STATE_DIR": os.path.join(self.var, "lib", "ups"),
                "UPS_LOG": os.path.join(self.var, "log", "ups.log"),
                "UPS_CALLS_LOG": self.calls_log,
                "UPS_NOANIM": "1",
                "UPS_NOPAUSE": "1",
                "UPS_NOPAGER": "1",
                "UPS_NO_ATTACH": "1",
                "HOME": self.home,
                "PATH": f"{self.mock_bin}:{self.home}/.local/bin:{env.get('PATH', '')}",
            }
        )
        if extra_env:
            env.update(extra_env)
        return subprocess.run(
            [UPS_BIN, *args],
            input=input_text,
            capture_output=True,
            text=True,
            env=env,
            timeout=20,
        )

    def cleanup(self):
        shutil.rmtree(self.tmp, ignore_errors=True)


class TestV1ParityAcrossUbuntuVersions(unittest.TestCase):
    def _run_parity_suite_for_distro(self, version, codename):
        sb = SandboxEnv(ubuntu_version=version, codename=codename)
        try:
            r = sb.run_ups("--yes", "setup")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("Initial setup wizard finished", r.stdout)

            r = sb.run_ups("update")
            self.assertEqual(r.returncode, 0, r.stderr)

            r = sb.run_ups("tools")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("Node.js", r.stdout)
            self.assertIn("Antigravity", r.stdout)
            self.assertIn("Claude Code", r.stdout)

            for cmd in ["node", "python", " --yes docker", " --yes git", "php", "java", "devtools"]:
                parts = cmd.strip().split()
                r = sb.run_ups(*parts)
                self.assertEqual(r.returncode, 0, f"{cmd} failed: {r.stderr}")

            for opt in ["1", "2"]:
                r = sb.run_ups("agents", opt)
                self.assertEqual(r.returncode, 0, r.stderr)

            skill_src = os.path.join(sb.tmp, "sample-skill")
            os.makedirs(skill_src, exist_ok=True)
            with open(os.path.join(skill_src, "SKILL.md"), "w") as f:
                f.write("---\nname: sample\ndescription: A sample skill for testing\n---\n")

            r = sb.run_ups("--yes", "skills", "2", "3", skill_src)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertTrue(
                os.path.isfile(
                    os.path.join(sb.home, ".gemini", "antigravity-cli", "skills", "sample-skill", "SKILL.md")
                )
            )
            r = sb.run_ups("skills", "2", "4")
            self.assertEqual(r.returncode, 0)
            self.assertIn("sample-skill", r.stdout)

            r = sb.run_ups("--yes", "skills", "2", "5", "sample-skill")
            self.assertEqual(r.returncode, 0)

            r = sb.run_ups("tmuxconf")
            self.assertEqual(r.returncode, 0)
            tconf = os.path.join(sb.etc, "tmux.conf")
            self.assertTrue(os.path.isfile(tconf))
            with open(tconf) as f:
                self.assertIn("set -g mouse on", f.read())

            pubkey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl tester@phone"
            r = sb.run_ups("sshkey", "tester", pubkey)
            self.assertEqual(r.returncode, 0, r.stderr)
            ak = os.path.join(sb.home, ".ssh", "authorized_keys")
            self.assertTrue(os.path.isfile(ak))
            self.assertEqual(oct(os.stat(ak).st_mode & 0o777), "0o600")

            r = sb.run_ups("--yes", "sshharden")
            self.assertEqual(r.returncode, 0, r.stderr)
            dropin = os.path.join(sb.etc, "ssh", "sshd_config.d", "00-ups.conf")
            self.assertTrue(os.path.isfile(dropin))
            with open(dropin) as f:
                content = f.read()
                self.assertIn("PasswordAuthentication no", content)
                self.assertIn("ClientAliveInterval 60", content)

            for scmd in [
                ["sshstatus"],
                ["ports", "1", "8080/tcp"],
                ["ports", "2", "1"],
                ["fail2ban"],
                ["secupdates"],
            ]:
                r = sb.run_ups("--yes", *scmd)
                self.assertEqual(r.returncode, 0, f"{scmd} failed: {r.stderr}")

            for ucmd in [
                ["users"],
                ["--yes", "useradd", "alice"],
                ["--yes", "userdel", "alice"],
                ["passwd", "tester"],
                ["logins"],
            ]:
                r = sb.run_ups(*ucmd)
                self.assertEqual(r.returncode, 0, f"{ucmd} failed: {r.stderr}")

            with open(os.path.join(sb.home, "project.txt"), "w") as f:
                f.write("important data\n")
            with open(os.path.join(sb.home, ".env"), "w") as f:
                f.write("SECRET_TOKEN=12345\n")

            r = sb.run_ups("--yes", "backup", sb.home)
            self.assertEqual(r.returncode, 0, r.stderr)
            bdir = os.path.join(sb.home, "backups")
            archives = [x for x in os.listdir(bdir) if x.startswith("ups-") and x.endswith(".tar.gz")]
            self.assertEqual(len(archives), 1)

            r = sb.run_ups("sendbackup", "user@remote:/tmp/")
            self.assertEqual(r.returncode, 0, r.stderr)

            r = sb.run_ups("--yes", "wipe")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertFalse(os.path.exists(os.path.join(sb.home, ".env")))

            r = sb.run_ups("--yes", "cleanup")
            self.assertEqual(r.returncode, 0, r.stderr)

            for mcmd in ["usage", "listen", "health", "logs", "procs", "ip"]:
                r = sb.run_ups(mcmd)
                self.assertEqual(r.returncode, 0, f"{mcmd} failed: {r.stderr}")

            for syscmd in [
                ["--yes", "reboot"],
                ["--yes", "shutdown"],
                ["about"],
            ]:
                r = sb.run_ups(*syscmd)
                self.assertEqual(r.returncode, 0, f"{syscmd} failed: {r.stderr}")

            with open(os.path.join(sb.etc, "ups.conf"), "w") as f:
                f.write('UPS_REPO="ups-cli/ups"\n')
            r = sb.run_ups("selfupdate")
            self.assertEqual(r.returncode, 0, r.stderr)

            r = sb.run_ups("--yes", "uninstall")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertFalse(os.path.exists(os.path.join(sb.usr_bin, "ups")))
        finally:
            sb.cleanup()

    def test_ubuntu_22_04_jammy_parity(self):
        self._run_parity_suite_for_distro("22.04", "jammy")

    def test_ubuntu_24_04_noble_parity(self):
        self._run_parity_suite_for_distro("24.04", "noble")


if __name__ == "__main__":
    unittest.main()
