#!/bin/bash
# Shared by setup.sh, run.sh and the installed diagnostic entry.

fail() { echo "$*" >&2; exit 1; }

assert_platform() {
  [ "$(/usr/bin/uname -m)" = arm64 ] || fail '此运行库需要 Apple Silicon Mac。'
  local major
  major="$(/usr/bin/sw_vers -productVersion | /usr/bin/cut -d. -f1)"
  [[ "$major" =~ ^[0-9]+$ ]] && [ "$major" -ge 26 ] || fail '此运行库需要 macOS 26 或更新版本。'
  /usr/bin/arch -x86_64 /usr/bin/true || fail '请先按 macOS 提示安装 Rosetta 2。'
}

# Scope process checks to this product. Another Wine game must not block
# installation or launch and must never be terminated here.
wine_busy() {
  local snapshot uid root wine_root prefix
  uid="$(/usr/bin/id -u)" || return 2
  snapshot="$(/bin/ps -ww -axo uid=,pid=,command=)" || return 2
  [ -n "$snapshot" ] || return 2
  root="${INSTALL_ROOT:-${DEST:-}}"
  wine_root="${WINE_ROOT:-}"
  prefix="${PREFIX:-}"
  /usr/bin/awk -v uid="$uid" -v root="$root" -v wine_root="$wine_root" -v prefix="$prefix" '
    function lower(s) { return tolower(s) }
    $1 == uid {
      $1=""; $2=""; sub(/^ +/, ""); command=lower($0)
      scoped=(root!="" && index(command,lower(root))) ||
             (wine_root!="" && index(command,lower(wine_root))) ||
             (prefix!="" && index(command,lower(prefix))) ||
             index(command,"c:\\\\azurpromilia\\\\") || index(command,"c:/azurpromilia/")
      product=(command ~ /azurpromilia\.exe([ ]|$)/ ||
               command ~ /manjuu_sdk_browser\.exe([ ]|$)/)
      host=index(command,"/bin/wine ") || index(command,"/bin/wine-") ||
           index(command,"/bin/wine64 ") || index(command,"/bin/wineserver") ||
           index(command,"wineboot.exe") || index(command,"launcher.exe")
      if (product || (scoped && host)) found=1
    }
    END { exit found ? 0 : 1 }' <<< "$snapshot"
}

assert_idle() {
  local status=0
  wine_busy || status=$?
  case "$status" in
    1) ;;
    0) fail '请先正常退出蓝色星原游戏和官方启动器，再继续。';;
    *) fail '无法核验蓝色星原进程状态，已停止。';;
  esac
}

validate_path() {
  local path="$1" parent="$1" volume device info kind
  [[ "$path" = /* && "$path" != / && "$path" != *$'\n'* && "$path" != *$'\r'* && "$path" != *$'\t'* ]] || fail '请选择有效的完整安装路径。'
  [ ! -L "$path" ] || fail '安装目录本身不能是符号链接。'
  case "$path" in /Volumes/*)
    volume="${path#/Volumes/}"; volume="/Volumes/${volume%%/*}"
    /usr/sbin/diskutil info -plist "$volume" >/dev/null 2>&1 || fail '移动硬盘未挂载，请先连接并解锁磁盘。'
    ;;
  esac
  while [ ! -d "$parent" ]; do
    [ ! -e "$parent" ] || fail '安装路径的父级不是文件夹。'
    parent="$(dirname "$parent")"
  done
  device="$(/bin/df -Pk "$parent" | /usr/bin/awk 'NR==2 {print $1}')"
  info="$(/usr/sbin/diskutil info -plist "$device")" || fail '无法确认目标磁盘格式，请选择本地 APFS 或 Mac OS 扩展格式磁盘。'
  kind="$(/usr/bin/plutil -extract FilesystemType raw -o - - <<< "$info")" || fail '无法读取磁盘格式。'
  case "$kind" in apfs|hfs) ;; *) fail "目标磁盘格式为 ${kind}。Wine 环境需要 APFS 或 Mac OS 扩展格式；不会格式化磁盘。";; esac
  [ "$(/usr/bin/plutil -extract WritableVolume raw -o - - <<< "$info")" = true ] || fail '目标磁盘为只读，请选择可写入的位置。'
  [ -w "$parent" ] || fail '没有安装目录的写入权限，请选择当前用户可写入的位置。'
}

isolate_wine_user_folders() {
  local wine_user user_root name path
  wine_user="${USER:-$(/usr/bin/id -un)}"
  user_root="$PREFIX/drive_c/users/$wine_user"
  mkdir -p "$user_root"
  for name in Desktop Documents Downloads Music Pictures Videos; do
    path="$user_root/$name"
    [ ! -L "$path" ] || rm -- "$path"
    [ ! -e "$path" ] || [ -d "$path" ] || fail "独立 Wine 用户目录中存在同名文件：$path"
    mkdir -p "$path"
  done
}

to_wine_z_path() {
  printf 'Z:%s' "$1" | /usr/bin/sed 's|/|\\|g'
}

load_environment() {
  local key sdk marker
  # Use the frozen profile and do not inherit renderer/debug overrides from the
  # shell or from another Wine project.
  for key in $(compgen -e); do
    case "$key" in WINE*|ENDFIELD_*|AZUR_*|DYLD_*|MVK_*|MTL_*|VK_*|VULKAN_*|MOLTENVK_*|DXMT_*|QT_*|QTWEBENGINE_*|QSG_*|QML*|ROSETTA_*|LAB_COMBINED_*) unset "$key";; esac
  done
  source "$RECOVERY/environment.sh"
  export WINEPREFIX="$PREFIX" WINESERVER="$WINE_ROOT/bin/wineserver" WINEARCH=win64
  export DXMT_SHADER_CACHE_PATH="$INSTALL_ROOT/State/dxmt-cache"
  export DXMT_LOG_PATH="$SESSION"
  export WINEDLLOVERRIDES="${WINEDLLOVERRIDES};winemenubuilder.exe=d"
  export WINE_MAC_KEEP_LAYERED_POPUP_ON_SETPARENT=1
  export WINE_MAC_GRACEFUL_APP_QUIT=1
  marker="$SESSION/graceful-app-quit"
  export WINE_MAC_GRACEFUL_APP_QUIT_MARKER="$marker"
  export WINE_AZUR_GRACEFUL_EXIT_MARKER="$(to_wine_z_path "$marker")"
  export WINE_AZUR_IGNORE_SDK_BROWSER_EXIT_BREAKPOINT=1
  export WINE_AZUR_SUPPRESS_SDK_BROWSER_PURECALL=1
  sdk='C:\AzurPromilia\Game\AzurPromilia_Game\AzurPromilia_Data\Plugins\mj_sdk'
  if [ -f "$INSTALL_ROOT/Game/AzurPromilia_Game/AzurPromilia_Data/Plugins/mj_sdk/Qt5Svg.dll" ]; then
    export WINEPATH="$sdk"
  fi
}

launcher_resources_valid() {
  local root="$1" version="$2" directory file size
  [[ "$version" =~ ^[0-9][A-Za-z0-9._-]*$ ]] || return 1
  directory="$root/Launcher/AzurPromilia/$version"
  for file in launcher.exe icudtl.dat resources.pak chrome_100_percent.pak chrome_200_percent.pak \
              snapshot_blob.bin v8_context_snapshot.bin locales/zh-CN.pak locales/en-US.pak \
              resources/app.asar res/app_config.dat; do
    [ -f "$directory/$file" ] && [ ! -L "$directory/$file" ] && [ -r "$directory/$file" ] || return 1
    size="$(/usr/bin/stat -f %z "$directory/$file" 2>/dev/null)" || return 1
    [ "$size" -gt 0 ] || return 1
  done
  size="$(/usr/bin/stat -f %z "$directory/launcher.exe" 2>/dev/null)" || return 1
  [ "$size" -ge 1048576 ] || return 1
  size="$(/usr/bin/stat -f %z "$directory/icudtl.dat" 2>/dev/null)" || return 1
  [ "$size" -ge 1048576 ] || return 1
}

official_launcher() {
  local version
  [ -f "$INSTALL_ROOT/Launcher/.official-version" ] || return 1
  version="$(/usr/bin/head -n 1 "$INSTALL_ROOT/Launcher/.official-version")"
  launcher_resources_valid "$INSTALL_ROOT" "$version" || return 1
  printf '%s\n' "$INSTALL_ROOT/Launcher/AzurPromilia/$version/launcher.exe"
}

official_launcher_windows_path() {
  local version
  [ -f "$INSTALL_ROOT/Launcher/.official-version" ] || return 1
  version="$(/usr/bin/head -n 1 "$INSTALL_ROOT/Launcher/.official-version")"
  launcher_resources_valid "$INSTALL_ROOT" "$version" || return 1
  printf 'C:\\AzurPromilia\\Launcher\\AzurPromilia\\%s\\launcher.exe\n' "$version"
}

verify_payload() {
  local payload="$1" name
  [ -d "$payload/runtime/Wine Devel.app/Contents/Resources/wine" ] || fail '缺少修复运行库。'
  for name in environment.sh CORE-SHA256.txt PROFILE-SHA256.txt RUNTIME-SHA256.txt fonts.reg version.json; do
    [ -f "$payload/$name" ] && [ ! -L "$payload/$name" ] || fail "缺少运行配置：$name"
  done
  (cd "$payload" && /usr/bin/shasum -a 256 -c PROFILE-SHA256.txt) >/dev/null || fail '运行配置校验失败。'
  (cd "$payload/runtime" && /usr/bin/shasum -a 256 -c ../RUNTIME-SHA256.txt) >/dev/null || fail '运行库完整校验失败。'
}

verify_installation() {
  [ -f "$INSTALL_ROOT/.azur-promilia-installer-v1" ] && [ ! -L "$INSTALL_ROOT/.azur-promilia-installer-v1" ] || fail '这不是受管理的蓝色星原安装目录。'
  official_launcher >/dev/null || fail '官方启动器或 ICU 数据不完整，请在原目录运行安装器修复。'
  [ -f "$PREFIX/system.reg" ] || fail 'Wine 环境尚未配置完成。'
  [ -x "$INSTALL_ROOT/Helpers/AzurRestartBridge" ] || fail '缺少游戏更新重启组件，请运行安装器修复。'
  (cd "$RECOVERY" && /usr/bin/shasum -a 256 -c PROFILE-SHA256.txt) >/dev/null || fail '运行配置已变化，请重新安装修复。'
  (cd "$WINE_ROOT" && /usr/bin/shasum -a 256 -c "$RECOVERY/CORE-SHA256.txt") >/dev/null || fail '核心运行库校验失败，请重新安装修复。'
  local name
  for name in ntoskrnl.exe wineboot.exe kernel32.dll kernelbase.dll userenv.dll lsass.exe sechost.dll secur32.dll msv1_0.dll d3d11.dll dxgi.dll winemetal.dll ucrtbase.dll; do
    /usr/bin/cmp -s "$WINE_ROOT/lib/wine/x86_64-windows/$name" "$PREFIX/drive_c/windows/system32/$name" || fail "环境组件不配套：${name}。请运行安装器修复。"
  done
  [ "$(readlink "$PREFIX/drive_c/AzurPromilia/Launcher")" = '../../../../Launcher' ] && [ -d "$PREFIX/drive_c/AzurPromilia/Launcher" ] || fail '启动器映射已变化，请运行安装器修复。'
  [ "$(readlink "$PREFIX/drive_c/AzurPromilia/Game")" = '../../../../Game' ] && [ -d "$PREFIX/drive_c/AzurPromilia/Game" ] || fail '游戏下载位置已变化，请恢复 C:\AzurPromilia\Game。'
  [ "$(readlink "$PREFIX/dosdevices/c:")" = '../drive_c' ] || fail 'Wine C: 映射已变化。'
  [ "$(readlink "$PREFIX/dosdevices/z:")" = '/' ] || fail 'Wine Z: 映射已变化，请运行安装器修复。'
}
