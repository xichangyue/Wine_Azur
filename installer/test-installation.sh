#!/bin/bash
# Read-only checks; never start Wine or update official/game files.
set -euo pipefail
DEST="$(cd "$1" && pwd -P)"

test -f "$DEST/.azur-promilia-installer-v1"
test -f "$DEST/Launcher/.official-version"
version="$(/usr/bin/head -n 1 "$DEST/Launcher/.official-version")"
test -f "$DEST/Launcher/AzurPromilia/$version/launcher.exe"
test -r "$DEST/Launcher/AzurPromilia/$version/icudtl.dat"
test "$(/usr/bin/stat -f %z "$DEST/Launcher/AzurPromilia/$version/icudtl.dat")" -ge 1048576
test -f "$DEST/payload-manifest.tsv"
test -x "$DEST/diagnose.sh"
test -x "$DEST/Helpers/AzurRestartBridge"
/bin/bash "$DEST/run.sh" --check
test "$(readlink "$DEST/State/prefix/drive_c/AzurPromilia/Launcher")" = '../../../../Launcher'
test "$(readlink "$DEST/State/prefix/drive_c/AzurPromilia/Game")" = '../../../../Game'
test "$(readlink "$DEST/State/prefix/dosdevices/c:")" = '../drive_c'
test "$(readlink "$DEST/State/prefix/dosdevices/z:")" = '/'
test -d "$DEST/Game/AzurPromilia_Game"
test -f "$DEST/State/prefix/drive_c/AzurPromilia/Launcher/AzurPromilia/$version/launcher.exe"
(cd "$DEST/Recovery/runtime" && /usr/bin/shasum -a 256 -c ../RUNTIME-SHA256.txt) >/dev/null
(cd "$DEST/Recovery" && /usr/bin/shasum -a 256 -c PROFILE-SHA256.txt) >/dev/null
for name in '蓝色星原' '蓝色星原兼容诊断'; do
  app="$DEST/Apps/$name.app"
  test -d "$app"
  /usr/bin/codesign --verify --strict "$app"
  "$app/Contents/MacOS/AzurPromiliaInstaller" --check
done
echo 'Installed Blue Star runtime, relative mappings, isolation, and application entry checks PASS'
