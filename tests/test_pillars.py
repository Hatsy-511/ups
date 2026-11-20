#!/usr/bin/env python3
import os
import time
import tarfile
import tempfile
import shutil
import unittest
import subprocess

from test_v1_parity import SandboxEnv, UPS_BIN


class TestPillarsM2ToM5(unittest.TestCase):
    def setUp(self):
        self.sb = SandboxEnv(ubuntu_version="22.04", codename="jammy")
        self.tmux_sessions = os.path.join(self.sb.tmp, "tmux_sessions.txt")
        open(self.tmux_sessions, "w").close()

        tmux_shim = os.path.join(self.sb.mock_bin, "tmux")
        with open(tmux_shim, "w") as f:
            f.write(
                "#!/usr/bin/env bash\n"
                f"SFILE={self.tmux_sessions!r}\n"
                "case \"$1\" in\n"
                "  new-session)\n"
                "    for ((i=1; i<=$#; i++)); do\n"
                "      if [[ \"${!i}\" == \"-s\" ]]; then n=$((i+1)); echo \"${!n}\" >> \"$SFILE\"; fi\n"
                "    done\n"
                "    exit 0 ;;\n"
                "  has-session)\n"
                "    grep -qxF \"$3\" \"$SFILE\" 2>/dev/null && exit 0 || exit 1 ;;\n"
                "  list-sessions)\n"
                "    awk '{print $1 \": 1 windows\"}' \"$SFILE\" ;;\n"
                "  list-panes)\n"
                "    echo \"agy\" ;;\n"
                "  rename-session)\n"
                "    sed -i \"s/^$3$/$4/\" \"$SFILE\" ;;\n"
                "  kill-session)\n"
                "    sed -i \"/^$3$/d\" \"$SFILE\" ;;\n"
                "  *)\n"
                "    exit 0 ;;\n"
                "esac\n"
            )
        os.chmod(tmux_shim, 0o755)

    def tearDown(self):
        self.sb.cleanup()

    def test_m2_workspace_new_go_sessions_and_palette(self):
        r = self.sb.run_ups("--yes", "new", "alpha", "", "agy")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Workspace 'alpha' is ready in tmux", r.stdout)
        self.assertTrue(os.path.isdir(os.path.join(self.sb.home, "projects", "alpha")))

        with open(self.tmux_sessions) as f:
            self.assertIn("alpha", f.read().splitlines())

        r_go = self.sb.run_ups("--yes", "go", "alpha")
        self.assertEqual(r_go.returncode, 0, r_go.stderr)

        r_sess = self.sb.run_ups("ws_sessions", "2", "alpha", "beta")
        self.assertEqual(r_sess.returncode, 0, r_sess.stderr)
        self.assertIn("Renamed workspace/session 'alpha' to 'beta'", r_sess.stdout)

        r_pal = self.sb.run_ups("/", "beta")
        self.assertEqual(r_pal.returncode, 0, r_pal.stderr)
        self.assertIn("Workspace 'beta' is ready in tmux", r_pal.stdout)

        r_aa = self.sb.run_ups("ws_autoattach", "on")
        self.assertEqual(r_aa.returncode, 0)
        with open(os.path.join(self.sb.home, ".bashrc")) as f:
            self.assertIn("__ups_autoattach_start__", f.read())

        r_aa_off = self.sb.run_ups("ws_autoattach", "off")
        self.assertEqual(r_aa_off.returncode, 0)
        with open(os.path.join(self.sb.home, ".bashrc")) as f:
            self.assertNotIn("__ups_autoattach_start__", f.read())

    def test_m3_shell_comfort_reversible_diff_and_prompt_speed(self):
        bashrc = os.path.join(self.sb.home, ".bashrc")
        inputrc = os.path.join(self.sb.home, ".inputrc")
        original_bashrc = "export PATH=\"$HOME/bin:$PATH\"\nalias mycustom='echo hi'\n"
        original_inputrc = "set bell-style none\n"
        with open(bashrc, "w") as f:
            f.write(original_bashrc)
        with open(inputrc, "w") as f:
            f.write(original_inputrc)

        r_in = self.sb.run_ups("shell", "install")
        self.assertEqual(r_in.returncode, 0, r_in.stderr)
        with open(bashrc) as f:
            installed_text = f.read()
        self.assertIn("__ups_comfort_start__", installed_text)
        self.assertIn("alias mycustom='echo hi'", installed_text)

        r_rm = self.sb.run_ups("shell", "remove")
        self.assertEqual(r_rm.returncode, 0, r_rm.stderr)
        with open(bashrc) as f:
            after_bashrc = f.read()
        with open(inputrc) as f:
            after_inputrc = f.read()
        self.assertEqual(after_bashrc, original_bashrc)
        self.assertEqual(after_inputrc, original_inputrc)

        t0 = time.monotonic()
        iterations = 10
        for _ in range(iterations):
            rp = subprocess.run(
                [UPS_BIN, "prompt", "0", "3200"],
                capture_output=True,
                text=True,
                check=True,
            )
        avg_ms = ((time.monotonic() - t0) * 1000.0) / iterations
        self.assertLess(avg_ms, 50.0, f"Prompt average latency {avg_ms:.1f}ms exceeded 50ms")
        self.assertIn("3s", rp.stdout)
        self.assertIn("✓", rp.stdout)

        for th in ["soft", "mono-high", "mono-dim", "mono-classic"]:
            rt = self.sb.run_ups("theme", th)
            self.assertEqual(rt.returncode, 0)
            self.assertIn(th, rt.stdout)

    def test_m4_continuity_export_excludes_secrets_and_restore(self):
        self.sb.run_ups("shell", "install")
        self.sb.run_ups("--yes", "new", "webapp", "", "none")

        secret_env = os.path.join(self.sb.home, ".env")
        with open(secret_env, "w") as f:
            f.write("OPENAI_API_KEY=sk-secret99999999999999999999\n")
        os.makedirs(os.path.join(self.sb.home, ".ssh"), exist_ok=True)
        with open(os.path.join(self.sb.home, ".ssh", "id_ed25519"), "w") as f:
            f.write("PRIVATE KEY DATA\n")

        export_tar = os.path.join(self.sb.tmp, "env-export.tar.gz")
        r_exp = self.sb.run_ups("--yes", "export", export_tar)
        self.assertEqual(r_exp.returncode, 0, r_exp.stderr)
        self.assertIn("Detected", r_exp.stdout)
        self.assertTrue(os.path.isfile(export_tar))

        with tarfile.open(export_tar, "r:gz") as tf:
            names = tf.getnames()
        self.assertTrue(any("manifest.env" in n for n in names))
        self.assertTrue(any(".bashrc" in n for n in names))
        self.assertFalse(any(".env" == os.path.basename(n) for n in names))
        self.assertFalse(any("id_ed25519" in n for n in names))

        sb_fresh = SandboxEnv(ubuntu_version="24.04", codename="noble")
        try:
            r_dry = sb_fresh.run_ups("--dry-run", "restore", export_tar)
            self.assertEqual(r_dry.returncode, 0, r_dry.stderr)
            self.assertIn("Restore Execution Plan", r_dry.stdout)
            self.assertIn("[dry-run] Would execute:", r_dry.stdout)

            r_res = sb_fresh.run_ups("--yes", "restore", export_tar)
            self.assertEqual(r_res.returncode, 0, r_res.stderr)
            self.assertIn("Environment restored successfully", r_res.stdout)
            self.assertTrue(os.path.isfile(os.path.join(sb_fresh.home, ".bashrc")))
            self.assertTrue(os.path.isdir(os.path.join(sb_fresh.home, "projects", "webapp")))
        finally:
            sb_fresh.cleanup()

        r_exp_dt = self.sb.run_ups("expiry", "2026-12-31")
        self.assertEqual(r_exp_dt.returncode, 0)
        self.assertIn("exp", r_exp_dt.stdout)
        r_exp_clr = self.sb.run_ups("expiry", "clear")
        self.assertEqual(r_exp_clr.returncode, 0)

    def test_m5_apps_users_undo_and_doctor(self):
        r_app = self.sb.run_ups(
            "--yes", "app", "add", "demoapi", "/tmp/demoapi", "python3 -m http.server 8090", "", "8090"
        )
        self.assertEqual(r_app.returncode, 0, r_app.stderr)
        unit_path = os.path.join(self.sb.etc, "systemd", "system", "ups-app-demoapi.service")
        self.assertTrue(os.path.isfile(unit_path))

        r_list = self.sb.run_ups("app", "list")
        self.assertEqual(r_list.returncode, 0)
        self.assertIn("demoapi", r_list.stdout)

        r_proxy = self.sb.run_ups("--yes", "proxy", "demo.example.com", "8090")
        self.assertEqual(r_proxy.returncode, 0, r_proxy.stderr)
        caddyfile = os.path.join(self.sb.etc, "caddy", "Caddyfile")
        self.assertTrue(os.path.isfile(caddyfile))
        with open(caddyfile) as f:
            self.assertIn("reverse_proxy 127.0.0.1:8090", f.read())

        r_user = self.sb.run_ups("--yes", "user", "add", "bob", "2026-12-01", "1024", "80")
        self.assertEqual(r_user.returncode, 0, r_user.stderr)
        lim_file = os.path.join(self.sb.etc, "security", "limits.d", "ups-user-bob.conf")
        self.assertTrue(os.path.isfile(lim_file))
        with open(lim_file) as f:
            lim_txt = f.read()
            self.assertIn("bob hard nproc 80", lim_txt)
            self.assertNotIn(" as ", lim_txt)
            self.assertNotIn(" cpu ", lim_txt)

        tconf = os.path.join(self.sb.etc, "tmux.conf")
        with open(tconf, "w") as f:
            f.write("original-tmux-setting\n")
        self.sb.run_ups("tmuxconf")
        with open(tconf) as f:
            self.assertIn("set -g mouse on", f.read())

        r_undo = self.sb.run_ups("--yes", "undo")
        self.assertEqual(r_undo.returncode, 0, r_undo.stderr)
        with open(tconf) as f:
            self.assertEqual(f.read(), "original-tmux-setting\n")

        bashrc = os.path.join(self.sb.home, ".bashrc")
        with open(bashrc, "wb") as f:
            f.write(b"export FOO=bar\r\n")
        ssh_dir = os.path.join(self.sb.home, ".ssh")
        os.makedirs(ssh_dir, exist_ok=True)
        ak_file = os.path.join(ssh_dir, "authorized_keys")
        with open(ak_file, "w") as f:
            f.write("ssh-ed25519 AAAA test\n")
        os.chmod(ssh_dir, 0o755)
        os.chmod(ak_file, 0o644)

        r_doc_bad = self.sb.run_ups("doctor", extra_env={"PATH": "/usr/bin:/bin"})
        self.assertNotEqual(r_doc_bad.returncode, 0)
        self.assertIn("CRLF", r_doc_bad.stdout)
        self.assertIn("missing from PATH", r_doc_bad.stdout)
        self.assertIn("insecure permissions", r_doc_bad.stdout)

        r_doc_fix = self.sb.run_ups("doctor", "--fix", extra_env={"PATH": "/usr/bin:/bin"})
        self.assertEqual(r_doc_fix.returncode, 0, r_doc_fix.stdout)
        with open(bashrc, "rb") as f:
            self.assertNotIn(b"\r", f.read())
        self.assertEqual(oct(os.stat(ssh_dir).st_mode & 0o777), "0o700")
        self.assertEqual(oct(os.stat(ak_file).st_mode & 0o777), "0o600")


if __name__ == "__main__":
    unittest.main()
