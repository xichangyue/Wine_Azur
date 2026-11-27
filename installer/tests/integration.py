#!/usr/bin/env python3
"""Fast source and native-helper checks for the Wine_Azur installer."""

import base64
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import time
import unittest


REPO = Path(__file__).resolve().parents[2]


class InstallerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = Path(tempfile.mkdtemp(prefix="wine-azur-tests."))
        cls.bridge = cls.temp / "AzurRestartBridge"
        subprocess.run([
            "/usr/bin/swiftc", "-O", "-target", "arm64-apple-macos26.0",
            str(REPO / "installer/RestartBridge.swift"), "-o", str(cls.bridge)
        ], check=True)
        cls.installer = cls.temp / "AzurPromiliaInstaller"
        subprocess.run([
            "/usr/bin/swiftc", "-O", "-D", "INSTALLER_TESTS",
            "-target", "arm64-apple-macos26.0",
            str(REPO / "installer/Installer.swift"), "-o", str(cls.installer)
        ], check=True)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.temp)

    def test_shell_syntax(self):
        for name in ("setup.sh", "run.sh", "common.sh", "cleanup.sh", "diagnose.sh",
                     "test-installation.sh"):
            subprocess.run(["/bin/bash", "-n", str(REPO / "installer" / name)], check=True)

    def test_product_identifiers_are_isolated(self):
        installer = (REPO / "installer/Installer.swift").read_text()
        setup = (REPO / "installer/setup.sh").read_text()
        cleanup = (REPO / "installer/cleanup.sh").read_text()
        common = (REPO / "installer/common.sh").read_text()
        combined = "\n".join((installer, setup, cleanup, common))
        self.assertIn(".azur-promilia-installer-v1", combined)
        self.assertIn("io.wineazur.installed.Launcher", setup)
        self.assertIn("AZUR_PROMILIA_LOCK_HELD", combined)
        self.assertNotIn(".endfield-installer-v1", combined)
        self.assertNotIn("io.wineendfield", combined)
        self.assertNotIn("ENDFIELD_LOCK_HELD", combined)
        self.assertNotIn("Wine_Endfield", combined)

    def test_runtime_configuration(self):
        version = json.loads((REPO / "config/base-runtime-version.json").read_text())
        environment = json.loads((REPO / "config/runtime-environment.json").read_text())
        self.assertEqual(version["version"], "0.1.1-preview")
        self.assertFalse(version["isolation"]["shares_mutable_state_with_endfield"])
        self.assertEqual(environment["DXMT_CONFIG"],
                         "d3d11.coherentEventCompletion = True")
        self.assertEqual(environment["WINE_AZUR_FD_DIAGNOSTICS"], "0")

    def test_official_download_response_and_url_policy(self):
        valid = (
            "https://syncstation.manjuu.com/azurpromilia/launcher/c000/"
            "20261124220849_kehudsjwjewqwgog/"
            "AzurPromilia_manjuu_installer_1.0.2.2_35_SC000_202611242140.exe"
        )
        response = self.temp / "official-download.json"
        response.write_text(json.dumps({
            "code": 0,
            "data": {"nativeLauncherDownloadUrl": valid},
        }))
        decoded = subprocess.run([
            str(self.installer), "--decode-official-response", str(response)
        ], check=True, capture_output=True, text=True)
        self.assertEqual(decoded.stdout.strip(), valid)

        for rejected in (
            valid.replace("syncstation.manjuu.com", "example.com"),
            valid + "?source=other",
            valid.replace("/launcher/c000/", "/launcher/c001/"),
            valid.replace(".exe", ".zip"),
        ):
            result = subprocess.run([
                str(self.installer), "--validate-official-url", rejected
            ], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0, rejected)

        request_source = (REPO / "installer/Installer.swift").read_text()
        self.assertIn("api-grp.manjuu.com/activity/web/download/info?gameId=35", request_source)
        self.assertIn('request.setValue("350010", forHTTPHeaderField: "grp-app-id")', request_source)
        self.assertIn('timestamp + "gameId=35"', request_source)

    def test_restart_bridge_handshake(self):
        root = self.temp / "bridge-fixture"
        session = root / "logs/session-test"
        wine = root / "Recovery/runtime/Wine Devel.app/Contents/Resources/wine/bin/wine"
        game = root / "Game/AzurPromilia_Game/AzurPromilia.exe"
        requests = (root / "State/prefix/drive_c/users/test/AppData/LocalLow/manjuu/"
                    "AzurPromilia/RestartRequests")
        request = requests / ("a" * 32)
        for directory in (session, wine.parent, game.parent, request):
            directory.mkdir(parents=True, exist_ok=True)
        game.write_bytes(b"synthetic")
        mapping = root / "State/prefix/drive_c/AzurPromilia/Game"
        mapping.parent.mkdir(parents=True, exist_ok=True)
        mapping.symlink_to(root / "Game", target_is_directory=True)
        calls = root / "wine-calls.txt"
        wine.write_text("#!/bin/bash\nprintf '%s\\n' \"$*\" >> \"$AZUR_TEST_CALLS\"\n")
        wine.chmod(0o755)
        encode = lambda text: base64.b64encode(text.encode()).decode()
        request.joinpath("request.dat").write_text("\n".join([
            "4242",
            encode(r"C:\AzurPromilia\Game\AzurPromilia_Game\AzurPromilia.exe"),
            encode(r'-fromUpdate "two words"'),
            encode(r"C:\AzurPromilia\Game\AzurPromilia_Game"),
        ]) + "\n")
        env = {**os.environ, "AZUR_TEST_CALLS": str(calls)}
        process = subprocess.Popen([
            str(self.bridge), "--root", str(root), "--session", str(session)
        ], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            deadline = time.monotonic() + 5
            while not request.joinpath("ready").exists() and time.monotonic() < deadline:
                time.sleep(0.05)
            if not request.joinpath("ready").exists():
                session.joinpath("restart-bridge-stop").touch()
                process.wait(timeout=5)
                stdout, stderr = process.communicate()
                self.fail(f"bridge did not become ready: stdout={stdout!r} stderr={stderr!r}")
            request.joinpath("commit").touch()
            deadline = time.monotonic() + 15
            while not calls.exists() and time.monotonic() < deadline:
                time.sleep(0.1)
            self.assertTrue(calls.exists())
            call = calls.read_text()
            self.assertIn("start /d C:\\AzurPromilia\\Game\\AzurPromilia_Game", call)
            self.assertIn("-fromUpdate two words", call)
            session.joinpath("restart-bridge-stop").touch()
            self.assertEqual(process.wait(timeout=5), 0)
            process.communicate()
            events = [json.loads(line)["event"]
                      for line in session.joinpath("restart-bridge.jsonl").read_text().splitlines()]
            self.assertEqual(events[:2], ["bridge_started", "ready"])
            self.assertIn("armed", events)
            self.assertIn("restarted", events)
            self.assertEqual(events[-1], "bridge_stopped")
            self.assertFalse(request.exists())
        finally:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=5)
            process.communicate()

    def test_cleanup_does_not_touch_unowned_or_other_product(self):
        root = self.temp / "cleanup-fixture"
        root.mkdir(exist_ok=True)
        (root / ".azur-promilia-installer-v1").touch()
        backup = root / ".runtime-backups/20261127-120000-1"
        backup.mkdir(parents=True)
        (backup / ".azur-promilia-backup-v1").touch()
        (backup / "Recovery").mkdir()
        other = root / "Wine_Endfield-do-not-touch"
        other.write_text("keep")
        subprocess.run(["/bin/bash", str(REPO / "installer/cleanup.sh"), str(root)], check=True)
        self.assertFalse(backup.exists())
        self.assertEqual(other.read_text(), "keep")

    def test_process_check_ignores_other_wine_and_detects_blue_star(self):
        root = self.temp / "process-scope-root"
        root.mkdir(exist_ok=True)
        check = (
            f'source {str(REPO / "installer/common.sh")!r}; '
            'wine_busy'
        )
        environment = {**os.environ, "INSTALL_ROOT": str(root)}
        other = subprocess.Popen([
            "/bin/bash", "-c",
            'exec -a "/tmp/Wine_Endfield/runtime/bin/wineserver" /bin/sleep 20'
        ])
        try:
            time.sleep(0.1)
            result = subprocess.run(["/bin/bash", "-c", check], env=environment)
            self.assertEqual(result.returncode, 1)
        finally:
            other.terminate()
            other.wait(timeout=5)
        blue = subprocess.Popen([
            "/bin/bash", "-c",
            r'exec -a "C:\AzurPromilia\Game\AzurPromilia.exe" /bin/sleep 20'
        ])
        try:
            time.sleep(0.1)
            result = subprocess.run(["/bin/bash", "-c", check], env=environment)
            self.assertEqual(result.returncode, 0)
        finally:
            blue.terminate()
            blue.wait(timeout=5)


if __name__ == "__main__":
    unittest.main(verbosity=2)
