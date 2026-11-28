#!/bin/bash
set -euo pipefail

INSTALL_ROOT="$(cd "$(dirname "$0")" && pwd -P)"
source "$INSTALL_ROOT/common.sh"
case "${1:-Launcher}" in Launcher|--check) ;; *) fail '未知启动操作。';; esac

RECOVERY="$INSTALL_ROOT/Recovery"
WINE_ROOT="$RECOVERY/runtime/Wine Devel.app/Contents/Resources/wine"
PREFIX="$INSTALL_ROOT/State/prefix"
assert_platform
validate_path "$INSTALL_ROOT"
verify_installation

if [ "${1:-}" = --check ]; then
  echo '配置检查通过：蓝色星原独立 Wine 环境、DXMT 事件顺序修正及更新重启组件均已就绪。'
  exit 0
fi

if [ "${AZUR_PROMILIA_LOCK_HELD:-}" != 1 ]; then
  exec "$INSTALL_ROOT/Apps/蓝色星原.app/Contents/MacOS/AzurPromiliaInstaller" \
    --with-lock "$INSTALL_ROOT" "$INSTALL_ROOT/run.sh" Launcher
fi

assert_idle
mkdir -p "$INSTALL_ROOT/logs"
SESSION="$(mktemp -d "$INSTALL_ROOT/logs/session-$(date +%Y%m%d-%H%M%S).XXXXXX")"
mkdir "$SESSION/capture"
isolate_wine_user_folders

# Retain the five most recent completed sessions. Never traverse links.
completed=()
for dir in "$INSTALL_ROOT"/logs/session-*; do
  [ -d "$dir" ] && [ ! -L "$dir" ] && [ -f "$dir/completed" ] && completed+=("$dir")
done
for (( i=0; i<${#completed[@]}-4; i++ )); do rm -rf -- "${completed[$i]}"; done

load_environment
launcher="$(official_launcher)"
launcher_windows="$(official_launcher_windows_path)"
bridge="$INSTALL_ROOT/Helpers/AzurRestartBridge"
stop_file="$SESSION/restart-bridge-stop"
status=0
server_pid=''
bridge_pid=''
bootstrap_pid=''

finish() {
  local result=$?
  trap - EXIT INT TERM
  touch "$stop_file"
  if [ -n "$bridge_pid" ]; then wait "$bridge_pid" || true; fi
  if [ -n "$bootstrap_pid" ]; then wait "$bootstrap_pid" || true; fi
  printf '%s\n' "$status" >"$SESSION/completed"
  exit "$result"
}
trap finish EXIT

echo "正在使用蓝色星原专用环境打开官方启动器。本次日志：$SESSION/run.log"
"$bridge" --root "$INSTALL_ROOT" --session "$SESSION" >"$SESSION/restart-bridge.log" 2>&1 &
bridge_pid=$!

"$WINE_ROOT/bin/wineserver" -f >"$SESSION/server.log" 2>&1 &
server_pid=$!
/bin/sleep 0.25
/bin/kill -0 "$server_pid" 2>/dev/null || fail 'Wine 服务提前结束，请查看本次 server.log。'

cd "$(dirname "$launcher")"
"$WINE_ROOT/bin/wine" "$launcher_windows" source=3 --disable-gpu >"$SESSION/run.log" 2>&1 &
bootstrap_pid=$!

wait "$server_pid" || status=$?
wait "$bootstrap_pid" || {
  bootstrap_status=$?
  [ "$status" != 0 ] || status="$bootstrap_status"
}
"$WINE_ROOT/bin/wineserver" -w >>"$SESSION/server.log" 2>&1 || {
  wait_status=$?
  [ "$status" != 0 ] || status="$wait_status"
}
exit "$status"
