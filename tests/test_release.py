#!/usr/bin/env python3
import os
import shutil
import hashlib
import tempfile
import unittest
import subprocess

from test_v1_parity import SandboxEnv, UPS_BIN, ROOT_DIR


class TestReleaseAndInstallerM6(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="ups_release_")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_install_sh_checksum_verification_success_and_tamper_rejection(self):
        repo_dir = os.path.join(self.tmp, "repo")
        install_dir = os.path.join(self.tmp, "bin")
        os.makedirs(repo_dir, exist_ok=True)
        os.makedirs(install_dir, exist_ok=True)

        shutil.copy2(UPS_BIN, os.path.join(repo_dir, "ups"))
        shutil.copy2(os.path.join(ROOT_DIR, "ups.sha256"), os.path.join(repo_dir, "ups.sha256"))

        env = os.environ.copy()
        env.update(
            {
                "UPS_BASE_URL": f"file://{repo_dir}",
                "UPS_INSTALL_DIR": install_dir,
            }
        )
        res = subprocess.run(
            [os.path.join(ROOT_DIR, "install.sh")],
            capture_output=True,
            text=True,
            env=env,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertTrue(os.path.isfile(os.path.join(install_dir, "ups")))
        self.assertIn("SHA-256 verified", res.stdout)

        with open(os.path.join(repo_dir, "ups.sha256"), "w") as f:
            f.write("0" * 64 + "  ups\n")

        res_bad = subprocess.run(
            [os.path.join(ROOT_DIR, "install.sh")],
            capture_output=True,
            text=True,
            env=env,
        )
        self.assertNotEqual(res_bad.returncode, 0)
        self.assertIn("Checksum verification failed", res_bad.stderr)

    def test_selfupdate_checksum_verification(self):
        sb = SandboxEnv(ubuntu_version="24.04", codename="noble")
        try:
            repo_dir = os.path.join(self.tmp, "remote")
            os.makedirs(repo_dir, exist_ok=True)
            shutil.copy2(UPS_BIN, os.path.join(repo_dir, "ups"))
            shutil.copy2(os.path.join(ROOT_DIR, "ups.sha256"), os.path.join(repo_dir, "ups.sha256"))

            curl_shim = os.path.join(sb.mock_bin, "curl")
            with open(curl_shim, "w") as f:
                f.write(
                    "#!/usr/bin/env bash\n"
                    "exec /usr/bin/curl \"$@\"\n"
                )
            os.chmod(curl_shim, 0o755)

            with open(os.path.join(sb.etc, "ups.conf"), "w") as f:
                f.write('UPS_REPO="ups-cli/ups"\n')

            r_ok = sb.run_ups(
                "selfupdate",
                extra_env={"UPS_UPDATE_URL": f"file://{repo_dir}"},
            )
            self.assertEqual(r_ok.returncode, 0, r_ok.stderr)
            self.assertIn("SHA-256 checksum verified", r_ok.stdout)

            with open(os.path.join(repo_dir, "ups.sha256"), "w") as f:
                f.write("f" * 64 + "  ups\n")

            r_bad = sb.run_ups(
                "selfupdate",
                extra_env={"UPS_UPDATE_URL": f"file://{repo_dir}"},
            )
            self.assertNotEqual(r_bad.returncode, 0)
            self.assertIn("Checksum verification failed", r_bad.stderr)
        finally:
            sb.cleanup()


if __name__ == "__main__":
    unittest.main()
