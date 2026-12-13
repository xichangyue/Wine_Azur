#!/bin/bash
set -euo pipefail

RES="$1"
DEST="$2"
EXE="$3"
source "$RES/common.sh"

stage='启动安装'
detail_log=''
reported=0
report_failure() {
  local result="$1"
  [ "$result" != 0 ] || return 0
  [ "$reported" = 0 ] || return 0
  reported=1
  printf '安装失败阶段：%s（退出码 %s）\n' "$stage" "$result" >&2
  if [ -n "$detail_log" ] && [ -f "$detail_log" ]; then
    printf '详细日志：%s\n' "$detail_log" >&2
    /usr/bin/tail -n 25 "$detail_log" >&2 || true
  fi
  echo '安装诊断结束。' >&2
}
trap 'report_failure "$?"' EXIT

printf '系统信息：macOS %s；架构 %s\n' "$(/usr/bin/sw_vers -productVersion)" "$(/usr/bin/uname -m)"
assert_platform
validate_path "$DEST"
INSTALL_ROOT="$DEST"
assert_idle

if [ -e "$DEST" ]; then
  [ -d "$DEST" ] || fail '安装位置不是文件夹。'
  if [ ! -f "$DEST/.azur-promilia-installer-v1" ]; then
    [ -z "$(/bin/ls -A "$DEST")" ] || fail '所选目录有其他文件且不是蓝色星原安装器管理的目录。请选择空文件夹或原安装目录。'
  fi
fi
[ ! -L "$DEST/.azur-promilia-installer-v1" ] || fail '安装标记不能是符号链接。'

launcher_ready=0
if [ -f "$DEST/Launcher/.official-version" ]; then
  existing_version="$(/usr/bin/head -n 1 "$DEST/Launcher/.official-version")"
  if launcher_resources_valid "$DEST" "$existing_version"; then
    launcher_ready=1
  fi
fi
if [ "$launcher_ready" != 1 ]; then
  [ -f "$EXE" ] && [ ! -L "$EXE" ] || fail '新安装需要从游戏官网下载的 Windows 官方启动器 EXE。'
fi

if [ "${AZUR_PROMILIA_LOCK_HELD:-}" != 1 ]; then
  mkdir -p "$DEST"
  touch "$DEST/.azur-promilia-installer-v1"
  DEST="$(cd "$DEST" && pwd -P)"
  exec "$RES/../MacOS/AzurPromiliaInstaller" --with-lock "$DEST" "$RES/setup.sh" "$RES" "$DEST" "$EXE"
fi

DEST="$(cd "$DEST" && pwd -P)"
INSTALL_ROOT="$DEST"
stage='检查安装目录与资源清单'
for name in Recovery State Game Launcher Apps Helpers logs .runtime-backups; do
  [ ! -L "$DEST/$name" ] || fail "受保护目录不能是符号链接：$name"
  [ ! -e "$DEST/$name" ] || [ -d "$DEST/$name" ] || fail "受保护目录不是文件夹：$name"
done
for name in run.sh common.sh cleanup.sh diagnose.sh payload-manifest.tsv; do
  [ ! -L "$DEST/$name" ] || fail "安装元数据不能是符号链接：$name"
done

manifest="$RES/payload-manifest.tsv"
/usr/bin/awk -F '\t' '
  $1=="format" && NF==2 && $2=="2" {f++;next}
  $1=="version" && NF==2 && $2 ~ /^v[0-9][A-Za-z0-9._-]*$/ {v++;next}
  $1=="payload" && NF==4 && $2=="Recovery" && $4 ~ /^[0-9a-f]+$/ && length($4)==64 {p++;next}
  {bad=1} END {exit bad || f!=1 || v!=1 || p!=1}' "$manifest" || fail '安装资源清单无效。'
version="$(/usr/bin/awk -F '\t' '$1=="version" {print $2}' "$manifest")"
printf '安装器版本：%s\n' "$version"
archive_name="$(/usr/bin/awk -F '\t' '$1=="payload" {print $3}' "$manifest")"
archive_hash="$(/usr/bin/awk -F '\t' '$1=="payload" {print $4}' "$manifest")"
[ "$archive_name" = "Wine_Azur-Recovery-$version.tar.xz" ] || fail '资源文件名与版本不一致。'
archive="$RES/$archive_name"
[ -f "$archive" ] &&
  [ "$(/usr/bin/shasum -a 256 "$archive" | /usr/bin/awk '{print $1}')" = "$archive_hash" ] ||
  fail '安装包资源校验失败，请重新获取完整安装器。'
/usr/bin/tar -tf "$archive" | /usr/bin/awk '
  /^\// || /(^|\/)\.\.(\/|$)/ {bad=1}
  $0!="Recovery" && $0!="Recovery/" && index($0,"Recovery/")!=1 {bad=1}
  /^Recovery\/(local|prefix|State|Game|Launcher)(\/|$)/ {bad=1}
  END {exit bad}' || fail '资源目录结构不正确。'

source_state=''
if [ -f "$DEST/State/prefix/system.reg" ]; then
  [ ! -L "$DEST/State" ] && [ ! -L "$DEST/State/prefix" ] || fail '旧 Wine 环境不能是符号链接。'
  source_state="$DEST/State"
fi

required_kb=$(( $(/usr/bin/stat -f %z "$archive") / 1024 * 4 + 1048576 ))
if [ -n "$source_state" ]; then
  required_kb=$(( required_kb + $(/usr/bin/du -sk "$source_state" | /usr/bin/awk '{print $1}') ))
fi
free_kb="$(/bin/df -Pk "$DEST" | /usr/bin/awk 'NR==2 {print $4}')"
[ "$free_kb" -ge "$required_kb" ] ||
  fail "空间不足：安装及事务副本至少需要约 $(( (required_kb+1048575)/1048576 )) GB 可用空间；游戏资源另计。"

mkdir -p "$DEST/logs"
work="$(mktemp -d "$DEST/.azur-setup-work.XXXXXX")"
mkdir "$work/new" "$work/backup"
touched=()
committed=0
game_created=0
game_target_created=0
wine_started=0

cleanup() {
  local result=$? i name busy_status=0 cleanup_note=''
  trap - EXIT
  if [ "$committed" != 1 ] && [ "$result" = 0 ]; then result=1; fi
  report_failure "$result"
  if [ "$wine_started" = 1 ]; then
    wine_busy || busy_status=$?
    if [ "$busy_status" != 1 ]; then
      echo "蓝色星原 Wine 尚未完全退出，保留准备目录供排查：$work；未切换安装。" >&2
      exit 1
    fi
  fi
  if [ "$committed" = 0 ]; then
    for (( i=${#touched[@]}-1; i>=0; i-- )); do
      name="${touched[$i]}"
      rm -rf -- "$DEST/$name"
      [ ! -e "$work/backup/$name" ] && [ ! -L "$work/backup/$name" ] ||
        mv "$work/backup/$name" "$DEST/$name"
    done
    [ "$game_target_created" != 1 ] || rmdir "$DEST/Game/AzurPromilia_Game" 2>/dev/null || true
    [ "$game_created" != 1 ] || rmdir "$DEST/Game" 2>/dev/null || true
    echo '安装未完成，原有蓝色星原环境已保留或恢复；可在同一目录重试。' >&2
  elif [ -n "$(/bin/ls -A "$work/backup")" ]; then
    backup="$DEST/.runtime-backups/$(date +%Y%m%d-%H%M%S)-$$"
    if mkdir -p "$DEST/.runtime-backups" &&
       touch "$work/backup/.azur-promilia-backup-v1" &&
       mv "$work/backup" "$backup"; then
      echo "已暂存待清理的旧版本：$backup"
    else
      cleanup_note="清理提醒：新环境已安装成功，旧版本暂存失败，已保留安装现场：$work"
    fi
  fi
  if [ "$committed" = 1 ] && [ "$result" = 0 ]; then
    if [ -z "$cleanup_note" ] && ! rm -rf -- "$work"; then
      cleanup_note="清理提醒：新环境已安装成功，临时目录未完全删除：$work"
    fi
    if ! /bin/bash "$RES/cleanup.sh" "$DEST" >"$DEST/logs/installer-cleanup.log" 2>&1; then
      echo '清理提醒：新环境已安装成功，部分旧文件未能清理。详见 logs/installer-cleanup.log。'
    fi
    [ -z "$cleanup_note" ] || echo "$cleanup_note" >>"$DEST/logs/installer-cleanup.log"
    /bin/cat "$DEST/logs/installer-cleanup.log" || true
    echo "蓝色星原环境 $version 安装完成。"
  else
    rm -rf -- "$work"
  fi
  exit "$result"
}
trap cleanup EXIT

stage='解压修复运行库'
echo "正在校验并准备蓝色星原运行库 ${version}……"
/usr/bin/tar -xf "$archive" -C "$work/new"
RECOVERY="$work/new/Recovery"
stage='校验修复运行库'
detail_log="$DEST/logs/installer-verify.log"
(verify_payload "$RECOVERY") >"$detail_log" 2>&1
detail_log=''
[ -x "$RECOVERY/bin/7zz" ] || fail '缺少官方安装包解压工具。'
printf '%s %s\n' "$version" "$archive_hash" >"$RECOVERY/.payload-id"

launcher_root="$DEST/Launcher"
official_version=''
if [ "$launcher_ready" = 1 ]; then
  official_version="$existing_version"
else
  stage='提取官方启动器'
  echo '正在读取蓝色星原官方启动器安装包……'
  seven="$RECOVERY/bin/7zz"
  [ "$(/usr/bin/shasum -a 256 "$seven" | /usr/bin/awk '{print $1}')" = 74b0910e50ea44d9760a57fada2192cfd530ba8bffbe7b47c412a464b796cabf ] ||
    fail '7-Zip 资源校验失败。'
  base="$(basename "$EXE")"
  if [[ "$base" =~ installer_([0-9]+(\.[0-9]+){1,3})_ ]]; then
    official_version="${BASH_REMATCH[1]}"
  else
    exe_hash="$(/usr/bin/shasum -a 256 "$EXE" | /usr/bin/awk '{print $1}')"
    official_version="0.0.0-${exe_hash:0:12}"
  fi
  [[ "$official_version" =~ ^[0-9][A-Za-z0-9._-]*$ ]] || fail '官方版本目录无效。'
  target="$work/new/Launcher/AzurPromilia/$official_version"
  mkdir -p "$target"
  detail_log="$DEST/logs/installer-extract.log"
  "$seven" x "$EXE" "-o$target" -y >"$detail_log" 2>&1
  detail_log=''
  launcher_resources_valid "$work/new" "$official_version" ||
    fail '官方安装包结构不支持：缺少 launcher.exe、ICU 数据或启动器资源。'
  printf '%s\n' "$official_version" >"$work/new/Launcher/.official-version"
  launcher_root="$work/new/Launcher"
fi

if [ ! -d "$DEST/Game" ]; then mkdir "$DEST/Game"; game_created=1; fi
if [ ! -d "$DEST/Game/AzurPromilia_Game" ]; then
  mkdir -p "$DEST/Game/AzurPromilia_Game"
  game_target_created=1
fi

stage='准备 Wine 用户环境'
echo '正在准备独立 Wine 环境；已有游戏、账号环境与启动器数据保持保留……'
if [ -n "$source_state" ]; then
  /usr/bin/ditto "$source_state" "$work/new/State"
else
  mkdir -p "$work/new/State/prefix"
fi
PREFIX="$work/new/State/prefix"
WINE_ROOT="$RECOVERY/runtime/Wine Devel.app/Contents/Resources/wine"
SESSION="$work/session"
mkdir -p "$SESSION/capture" "$PREFIX/drive_c/AzurPromilia" "$PREFIX/dosdevices"
isolate_wine_user_folders

if [ -L "$PREFIX/dosdevices/c:" ]; then rm "$PREFIX/dosdevices/c:"
elif [ -e "$PREFIX/dosdevices/c:" ]; then fail 'Wine C: 映射位置已有实体目录。'; fi
ln -s '../drive_c' "$PREFIX/dosdevices/c:"
if [ -L "$PREFIX/dosdevices/z:" ]; then rm "$PREFIX/dosdevices/z:"
elif [ -e "$PREFIX/dosdevices/z:" ]; then fail 'Wine Z: 映射位置已有实体目录。'; fi
ln -s '/' "$PREFIX/dosdevices/z:"
for mapping in Launcher Game; do
  path="$PREFIX/drive_c/AzurPromilia/$mapping"
  if [ -L "$path" ]; then rm "$path"
  elif [ -e "$path" ]; then fail "Wine 映射位置已有实体文件或目录：$path"; fi
done
ln -s "$launcher_root" "$PREFIX/drive_c/AzurPromilia/Launcher"
ln -s "$DEST/Game" "$PREFIX/drive_c/AzurPromilia/Game"

load_environment
export DXMT_SHADER_CACHE_PATH="$work/new/State/dxmt-cache"
stage='初始化 Wine 环境'
detail_log="$DEST/logs/installer-prefix.log"
: >"$detail_log"
wine_started=1
mkdir -p "$PREFIX/drive_c/windows/system32"
for dll in wineboot.exe lsass.exe; do
  rm -f "$PREFIX/drive_c/windows/system32/$dll"
  cp "$WINE_ROOT/lib/wine/x86_64-windows/$dll" "$PREFIX/drive_c/windows/system32/$dll"
done
WINEDLLOVERRIDES="$WINEDLLOVERRIDES;mscoree,mshtml=" \
  "$WINE_ROOT/bin/wine" wineboot.exe -u >>"$detail_log" 2>&1
isolate_wine_user_folders

samss_query="$work/samss-query.log"
if ! "$WINE_ROOT/bin/wine" sc.exe query SamSs >"$samss_query" 2>&1; then
  /bin/cat "$samss_query" >>"$detail_log"
  fail 'SamSs 服务查询失败。'
fi
/bin/cat "$samss_query" >>"$detail_log"
LC_ALL=C /usr/bin/tr -d '\r' <"$samss_query" |
  /usr/bin/grep -Eq 'STATE[[:space:]]*:[[:space:]]*4([[:space:]]|$)' ||
  fail 'SamSs 服务未进入运行状态。'
"$WINE_ROOT/bin/wineserver" -w >>"$detail_log" 2>&1

stage='配对 Wine 系统组件'
detail_log=''
for dll in ntoskrnl.exe wineboot.exe kernel32.dll kernelbase.dll userenv.dll lsass.exe sechost.dll secur32.dll msv1_0.dll d3d11.dll dxgi.dll winemetal.dll ucrtbase.dll; do
  rm -f "$PREFIX/drive_c/windows/system32/$dll"
  cp "$WINE_ROOT/lib/wine/x86_64-windows/$dll" "$PREFIX/drive_c/windows/system32/$dll"
done

stage='配置字体和官方启动器记录'
detail_log="$DEST/logs/installer-prefix.log"
"$WINE_ROOT/bin/wine" reg.exe import "$RECOVERY/fonts.reg" >>"$detail_log" 2>&1
install_uuid="$(/usr/bin/uuidgen | /usr/bin/tr -d '-' | /usr/bin/tr '[:upper:]' '[:lower:]')"
registry="$work/azur-launcher.reg"
/bin/cat >"$registry" <<'REG'
Windows Registry Editor Version 5.00

[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Uninstall\AzurPromilia_35_C000]
"DisplayIcon"="C:\\AzurPromilia\\Launcher\\AzurPromilia\\__VERSION__\\launcher.exe"
"DisplayName"="Azur Promilia"
"DisplayVersion"="__VERSION__"
"ExeName"="launcher.exe"
"InstallLocation"="C:\\AzurPromilia\\Launcher\\AzurPromilia"
"InstallUUID"="__UUID__"
"Publisher"="Manjuu Network Technology"
"UninstallString"="\"C:\\AzurPromilia\\Launcher\\AzurPromilia\\__VERSION__\\uninstall.exe\" source=3"

[HKEY_CURRENT_USER\Software\AzurPromilia\35_C000]
"Exe"="AzurPromilia.exe"
"Path"="C:\\AzurPromilia\\Game\\AzurPromilia_Game"
REG
/usr/bin/sed -i '' -e "s/__VERSION__/$official_version/g" -e "s/__UUID__/$install_uuid/g" "$registry"
"$WINE_ROOT/bin/wine" reg.exe import "$registry" >>"$detail_log" 2>&1
"$WINE_ROOT/bin/wineserver" -w >>"$detail_log" 2>&1
assert_idle
wine_started=0

stage='核验 Wine 环境与相对路径'
detail_log=''
for dll in ntoskrnl.exe wineboot.exe kernel32.dll kernelbase.dll userenv.dll lsass.exe sechost.dll secur32.dll msv1_0.dll d3d11.dll dxgi.dll winemetal.dll ucrtbase.dll; do
  /usr/bin/cmp -s "$WINE_ROOT/lib/wine/x86_64-windows/$dll" "$PREFIX/drive_c/windows/system32/$dll" ||
    fail "Wine 环境配对失败：$dll"
done
rm "$PREFIX/drive_c/AzurPromilia/Launcher" "$PREFIX/drive_c/AzurPromilia/Game"
ln -s '../../../../Launcher' "$PREFIX/drive_c/AzurPromilia/Launcher"
ln -s '../../../../Game' "$PREFIX/drive_c/AzurPromilia/Game"
while IFS= read -r -d '' link; do
  case "$(readlink "$link")" in "$work"/*) fail "Wine 环境留下临时路径映射：$link";; esac
done < <(/usr/bin/find "$work/new/State" -type l -print0)
rm -f "$work/new/State/installed-version" "$work/new/State/migration-source"
printf '%s\n' "$version" >"$work/new/State/installed-version"
printf '%s\n' "$([ -n "$source_state" ] && echo State || echo fresh)" >"$work/new/State/migration-source"

stage='创建与签名应用入口'
cp "$RES/run.sh" "$RES/common.sh" "$RES/cleanup.sh" "$RES/diagnose.sh" "$manifest" "$work/new/"
mkdir -p "$work/new/Helpers" "$work/new/Apps"
cp "$RES/AzurRestartBridge" "$work/new/Helpers/AzurRestartBridge"
chmod 755 "$work/new/Helpers/AzurRestartBridge"

for entry in '蓝色星原:Launcher:io.wineazur.installed.Launcher' \
             '蓝色星原兼容诊断:Diagnose:io.wineazur.installed.Diagnose'; do
  IFS=: read -r name launch_mode bundle_id <<<"$entry"
  old="$DEST/Apps/$name.app"
  if [ -e "$old" ] || [ -L "$old" ]; then
    [ -d "$old" ] && [ ! -L "$old" ] || fail "已有同名入口不是本安装器创建的应用：$name"
    id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$old/Contents/Info.plist" 2>/dev/null || true)"
    [ "$id" = "$bundle_id" ] || fail "已有同名应用不属于蓝色星原安装器：$name"
  fi
  app="$work/new/Apps/$name.app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$RES/../MacOS/AzurPromiliaInstaller" "$app/Contents/MacOS/AzurPromiliaInstaller"
  [ ! -f "$RES/AzurPromilia.icns" ] || cp "$RES/AzurPromilia.icns" "$app/Contents/Resources/AzurPromilia.icns"
  plist="$app/Contents/Info.plist"
  /usr/bin/plutil -create xml1 "$plist"
  /usr/bin/plutil -insert CFBundleExecutable -string AzurPromiliaInstaller "$plist"
  /usr/bin/plutil -insert CFBundleIdentifier -string "$bundle_id" "$plist"
  /usr/bin/plutil -insert CFBundleName -string "$name" "$plist"
  /usr/bin/plutil -insert CFBundlePackageType -string APPL "$plist"
  /usr/bin/plutil -insert CFBundleShortVersionString -string "${version#v}" "$plist"
  /usr/bin/plutil -insert LSMinimumSystemVersion -string 26.0 "$plist"
  [ ! -f "$RES/AzurPromilia.icns" ] || /usr/bin/plutil -insert CFBundleIconFile -string AzurPromilia.icns "$plist"
  /usr/bin/plutil -insert InstallRoot -string "$DEST" "$plist"
  /usr/bin/plutil -insert LaunchMode -string "$launch_mode" "$plist"
  /usr/bin/codesign --force --sign - "$app"
  /usr/bin/codesign --verify --strict "$app"
done

assert_idle
stage='切换到新版本'
commit_names=(Recovery State run.sh common.sh cleanup.sh diagnose.sh payload-manifest.tsv Apps Helpers)
[ "$launcher_ready" = 1 ] || commit_names+=(Launcher)
for name in "${commit_names[@]}"; do
  [ -e "$work/new/$name" ] || continue
  if [ -e "$DEST/$name" ]; then mv "$DEST/$name" "$work/backup/$name"; fi
  touched+=("$name")
  mv "$work/new/$name" "$DEST/$name"
done

RECOVERY="$DEST/Recovery"
PREFIX="$DEST/State/prefix"
WINE_ROOT="$RECOVERY/runtime/Wine Devel.app/Contents/Resources/wine"
stage='验证安装结果'
verify_installation
committed=1
echo "蓝色星原环境 $version 已完成配置与校验，正在清理旧版本残留……"
