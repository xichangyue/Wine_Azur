#!/usr/bin/env python3
"""Fast source and native-helper checks for the Wine_Azur installer."""

import base64
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile


REPO = Path(__file__).resolve().parents[2]


class InstallerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = Path(tempfile.mkdtemp(prefix="wine-azur-tests."))
        cls.bridge = cls.temp / "AzurRestartBridge"
        subprocess.run([
            "/usr/bin/swiftc", "-O", "-D", "INSTALLER_TESTS",
            "-target", "arm64-apple-macos26.0",
            str(REPO / "installer/RestartBridge.swift"), "-o", str(cls.bridge)
        ], check=True)
        cls.installer = cls.temp / "AzurPromiliaInstaller"
        subprocess.run([
            "/usr/bin/swiftc", "-O", "-D", "INSTALLER_TESTS",
            "-target", "arm64-apple-macos26.0",
            str(REPO / "installer/Installer.swift"), "-o", str(cls.installer)
        ], check=True)
        cls.shortcut = cls.temp / "AzurPromiliaShortcut"
        subprocess.run([
            "/usr/bin/swiftc", "-O", "-target", "arm64-apple-macos26.0",
            str(REPO / "native/shortcut.swift"), "-o", str(cls.shortcut)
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
        self.assertIn('"$launcher_windows" source=3 --disable-gpu',
                      (REPO / "installer/run.sh").read_text())

    def test_prefix_drives_and_game_download_path_are_seeded(self):
        setup = (REPO / "installer/setup.sh").read_text()
        common = (REPO / "installer/common.sh").read_text()
        installation_test = (REPO / "installer/test-installation.sh").read_text()
        installer = (REPO / "installer/Installer.swift").read_text()

        self.assertIn("ln -s '/' \"$PREFIX/dosdevices/z:\"", setup)
        self.assertIn("readlink \"$PREFIX/dosdevices/z:\"", common)
        self.assertIn("readlink \"$DEST/State/prefix/dosdevices/z:\"", installation_test)
        self.assertIn('mkdir -p "$DEST/Game/AzurPromilia_Game"', setup)
        self.assertIn(r'[HKEY_CURRENT_USER\Software\AzurPromilia\35_C000]', setup)
        self.assertIn(
            r'"Path"="C:\\AzurPromilia\\Game\\AzurPromilia_Game"', setup)
        self.assertNotIn(
            "请先正常退出蓝色星原游戏与启动器，再重试。详细原因见日志", installer)
        self.assertIn(r"退出码 \(p.terminationStatus)", installer)

    def test_runtime_configuration(self):
        version = json.loads((REPO / "config/base-runtime-version.json").read_text())
        environment = json.loads((REPO / "config/runtime-environment.json").read_text())
        candidate = json.loads((REPO / "config/dxmt-candidate.json").read_text())
        self.assertEqual(version["version"], "0.2.1-preview")
        self.assertFalse(version["isolation"]["shares_mutable_state_with_endfield"])
        self.assertEqual(environment["DXMT_CONFIG"],
                         "d3d11.coherentEventCompletion = True")
        self.assertEqual(environment["WINE_AZUR_FD_DIAGNOSTICS"], "0")
        self.assertEqual(environment["WINE_AZUR_PROMILIA_ASYNC_SHADER"], "1")
        self.assertIn("kernelbase.dll", version["paired_pe"])
        self.assertIn("userenv.dll", version["paired_pe"])
        self.assertEqual(
            version["pins"]["lib/wine/x86_64-windows/kernelbase.dll"],
            "e3ca4b6c015d9d94490cc2ace0389a752223145a2d1ef6b7ef5b93f53e0a6e91",
        )
        self.assertEqual(
            version["pins"]["lib/wine/x86_64-windows/userenv.dll"],
            "0d2d68bb014d55a6de881c50ce1ae3af72a89463bed1a9a3778bdd4b3939abde",
        )
        self.assertEqual(version["graphics"]["dxmt_head"],
                         candidate["workflow_head_sha"])
        for relative, digest in candidate["modules"].items():
            self.assertEqual(version["pins"][relative], digest)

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

    def test_official_launcher_requires_icu_data(self):
        root = Path(tempfile.mkdtemp(prefix="launcher-resources.", dir=self.temp))
        version = "1.0.2.2"
        directory = root / "Launcher/AzurPromilia" / version
        (directory / "resources").mkdir(parents=True)
        (directory / "res").mkdir()
        (root / "Launcher/.official-version").write_text(version + "\n")
        with (directory / "launcher.exe").open("wb") as target:
            target.truncate(1024 * 1024)
        for relative in (
            "resources.pak", "chrome_100_percent.pak", "chrome_200_percent.pak",
            "snapshot_blob.bin", "v8_context_snapshot.bin", "locales/zh-CN.pak",
            "locales/en-US.pak", "resources/app.asar", "res/app_config.dat",
        ):
            resource = directory / relative
            resource.parent.mkdir(parents=True, exist_ok=True)
            resource.write_bytes(b"resource")

        swift_check = [str(self.installer), "--has-official-launcher", str(root)]
        shell_check = (
            f'source {str(REPO / "installer/common.sh")!r}; '
            'official_launcher'
        )
        environment = {**os.environ, "INSTALL_ROOT": str(root)}
        self.assertNotEqual(subprocess.run(swift_check).returncode, 0)
        self.assertNotEqual(subprocess.run(
            ["/bin/bash", "-c", shell_check], env=environment,
            capture_output=True, text=True
        ).returncode, 0)

        with (directory / "icudtl.dat").open("wb") as target:
            target.truncate(1024 * 1024)
        self.assertEqual(subprocess.run(swift_check).returncode, 0)
        shell = subprocess.run(
            ["/bin/bash", "-c", shell_check], env=environment,
            capture_output=True, text=True
        )
        self.assertEqual(shell.returncode, 0, shell.stderr)
        self.assertEqual(shell.stdout.strip(), str(directory / "launcher.exe"))
        windows_path = subprocess.run(
            ["/bin/bash", "-c", shell_check.replace(
                "official_launcher", "official_launcher_windows_path")],
            env=environment, capture_output=True, text=True
        )
        self.assertEqual(windows_path.returncode, 0, windows_path.stderr)
        self.assertEqual(
            windows_path.stdout.strip(),
            r"C:\AzurPromilia\Launcher\AzurPromilia\1.0.2.2\launcher.exe",
        )

        (directory / "res/app_config.dat").write_bytes(b"")
        self.assertNotEqual(subprocess.run(swift_check).returncode, 0)
        self.assertNotEqual(subprocess.run(
            ["/bin/bash", "-c", shell_check], env=environment,
            capture_output=True, text=True
        ).returncode, 0)
        (directory / "res/app_config.dat").write_bytes(b"resource")

        (directory / "icudtl.dat").write_bytes(b"")
        self.assertNotEqual(subprocess.run(swift_check).returncode, 0)
        self.assertNotEqual(subprocess.run(
            ["/bin/bash", "-c", shell_check], env=environment,
            capture_output=True, text=True
        ).returncode, 0)

    def test_diagnostic_includes_launcher_icu_failure(self):
        root = self.temp / "diagnostic-fixture"
        launcher = root / "Launcher/AzurPromilia/1.0.2.2"
        session = root / "logs/session-20261128-210000.test"
        launcher.mkdir(parents=True)
        session.mkdir(parents=True)
        (root / ".azur-promilia-installer-v1").touch()
        (root / "Launcher/.official-version").write_text("1.0.2.2\n")
        (launcher / "icudtl.dat").write_bytes(b"icu-test-data")
        (session / "run.log").write_text(
            "[ERROR:base\\i18n\\icu_util.cc:223] "
            "Invalid file descriptor to ICU data received.\n"
        )
        (session / "completed").write_text("3\n")

        result = subprocess.run([
            "/bin/bash", str(REPO / "installer/diagnose.sh"), "--root", str(root)
        ], check=True, capture_output=True, text=True)
        archive = Path(result.stdout.strip().split("=", 1)[1])
        with zipfile.ZipFile(archive) as bundle:
            members = {Path(name).name: bundle.read(name).decode(errors="replace")
                       for name in bundle.namelist() if not name.endswith("/")}
        launcher_errors = members["recent-launcher-errors.log"]
        self.assertIn("completed=3", launcher_errors)
        self.assertIn("Invalid file descriptor to ICU data received", launcher_errors)
        self.assertIn("launcher-runtime", members["core-files.tsv"])
        self.assertIn("icudtl.dat", members["core-files.tsv"])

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

    def test_python_restart_bridge_uses_selected_prefix(self):
        root = self.temp / "python-bridge-fixture"
        script = root / "scripts/launch-azur-promilia.py"
        candidate = (root / "runtime/candidates/"
                     "dxmt-coherent-event-async-shader-appcontainer")
        script.parent.mkdir(parents=True)
        candidate.mkdir(parents=True)
        (root / "config").mkdir()
        shutil.copy2(REPO / "scripts/launch-azur-promilia.py", script)
        (root / "config/base-runtime-version.json").write_text("{}\n")
        (root / "config/runtime-environment.json").write_text("{}\n")
        candidate.joinpath("CANDIDATE.json").write_text(json.dumps({
            "name": "selected-candidate",
            "configuration": "d3d11.coherentEventCompletion = True",
            "modules": {},
        }))
        profile = root / "profile"
        probe = """
import importlib.util
import io
import sys

spec = importlib.util.spec_from_file_location("azur_launcher", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
module.select_runtime(True)
events = io.StringIO()
bridge = module.UpdateRestartBridge({}, io.StringIO(), events)
print(bridge.restart_root)
print(events.getvalue(), end="")
"""
        environment = {**os.environ, "AZUR_PROMILIA_PROFILE": str(profile)}
        result = subprocess.run(
            [sys.executable, "-c", probe, str(script)], env=environment,
            check=True, capture_output=True, text=True,
        )
        lines = result.stdout.splitlines()
        expected = (profile / "prefix-dxmt-coherent-pr251/drive_c/users" /
                    (os.environ.get("USER") or Path.home().name) /
                    "AppData/LocalLow/manjuu/AzurPromilia/RestartRequests")
        self.assertEqual(lines[0], str(expected))
        event = json.loads(lines[1])
        self.assertEqual(event["event"], "bridge_started")
        self.assertEqual(event["restart_root"], str(expected))

    def test_logout_transition_detector(self):
        result = subprocess.run([
            str(self.bridge), "--logout-detector-self-test"
        ], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("logout detector self-test passed", result.stdout)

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

    def test_wine_user_folders_are_kept_inside_the_prefix(self):
        root = self.temp / "user-folder-fixture"
        prefix = root / "State/prefix"
        user = prefix / "drive_c/users/tester"
        host = root / "host-library"
        user.mkdir(parents=True)
        host.mkdir()
        host.joinpath("keep.txt").write_text("host data")
        names = ("Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos")
        for name in names:
            user.joinpath(name).symlink_to(host, target_is_directory=True)

        command = (
            f'source {str(REPO / "installer/common.sh")!r}; '
            'isolate_wine_user_folders'
        )
        environment = {
            **os.environ,
            "INSTALL_ROOT": str(root),
            "PREFIX": str(prefix),
            "USER": "tester",
        }
        subprocess.run(["/bin/bash", "-c", command], env=environment, check=True)

        self.assertEqual(host.joinpath("keep.txt").read_text(), "host data")
        for name in names:
            folder = user / name
            self.assertTrue(folder.is_dir())
            self.assertFalse(folder.is_symlink())
        self.assertIn("isolate_wine_user_folders", (REPO / "installer/run.sh").read_text())
        self.assertIn("isolate_wine_user_folders", (REPO / "installer/setup.sh").read_text())

    def test_shortcut_removes_stale_session_lock(self):
        root = self.temp / "shortcut-root"
        state = root / "state"
        state.mkdir(parents=True)
        lock = state / ".wine-session.lock"
        lock.write_text(json.dumps({"pid": 2147483647}))
        marker = root / "shortcut-ran.txt"
        script = root / "fake-launcher.py"
        script.write_text(
            "from pathlib import Path\n"
            "import json, os, sys, time\n"
            f"lock = Path({str(lock)!r})\n"
            "lock.write_text(json.dumps({'pid': os.getpid()}))\n"
            f"Path({str(marker)!r}).write_text(' '.join(sys.argv[1:]))\n"
            "time.sleep(0.5)\n"
            "lock.unlink()\n"
        )

        contents = self.temp / "ShortcutFixture.app/Contents"
        executable = contents / "MacOS/AzurPromiliaShortcut"
        executable.parent.mkdir(parents=True)
        shutil.copy2(self.shortcut, executable)
        with (contents / "Info.plist").open("wb") as target:
            plistlib.dump({
                "CFBundleExecutable": "AzurPromiliaShortcut",
                "CFBundleIdentifier": "test.wineazur.shortcut",
                "CFBundleName": "Wine Azur Shortcut Test",
                "CFBundlePackageType": "APPL",
                "LabRoot": str(root),
                "LabScript": script.name,
                "LabArguments": ["--launcher", "--dxmt-coherent"],
            }, target)

        subprocess.run([str(executable)], check=True, timeout=10)
        deadline = time.monotonic() + 5
        while (not marker.exists() or lock.exists()) and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertTrue(marker.exists())
        self.assertFalse(lock.exists())
        self.assertEqual(marker.read_text(), "--launcher --dxmt-coherent")


if __name__ == "__main__":
    unittest.main(verbosity=2)
