#!/bin/bash
# Remove only transactional backups created by this product's installer.
set -euo pipefail

ROOT="$1"
[ -d "$ROOT" ] && [ ! -L "$ROOT" ] || { echo '安装目录无效。' >&2; exit 1; }
[ -f "$ROOT/.azur-promilia-installer-v1" ] && [ ! -L "$ROOT/.azur-promilia-installer-v1" ] ||
  { echo '拒绝清理不受蓝色星原安装器管理的目录。' >&2; exit 1; }

removed=0
backups="$ROOT/.runtime-backups"
if [ -d "$backups" ] && [ ! -L "$backups" ]; then
  for item in "$backups"/*; do
    [ -e "$item" ] || continue
    [ -d "$item" ] && [ ! -L "$item" ] || continue
    [ -f "$item/.azur-promilia-backup-v1" ] && [ ! -L "$item/.azur-promilia-backup-v1" ] || continue
    # Launcher and Game contain official/user data and are never valid cleanup
    # members. Preserve the whole backup if either unexpectedly appears.
    if [ -e "$item/Launcher" ] || [ -L "$item/Launcher" ] ||
       [ -e "$item/Game" ] || [ -L "$item/Game" ]; then
      echo "清理提醒：备份含官方或游戏数据，已保留：$item"
      continue
    fi
    rm -rf -- "$item"
    removed=$((removed + 1))
  done
  rmdir "$backups" 2>/dev/null || true
fi

echo "蓝色星原旧运行环境清理完成：移除 $removed 份事务备份；未扫描或修改其他 Wine 项目。"
