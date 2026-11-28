#!/bin/bash
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
BASE_ARCHIVE="$1"
OUTPUT="$2"
VERSION="${3:-0.2.0-preview}"
BASE_NAME="Wine-11.16-Endfield-v0.4.2-private.3-source"
TARGET_NAME="Wine-11.16-Azur-$VERSION-source"
BASE_SHA256="4b18e67ee865918dc8be22fc13a29d2b2ce10b676e23360111f5512e5fd79f57"
PATCH_SHA256="e39abe504c294a551cf7796b4811086fb7b86cefc7795930e7383e700b056ce7"

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]] || {
  echo "版本号格式无效：$VERSION" >&2
  exit 2
}
[ -f "$BASE_ARCHIVE" ] || { echo "缺少继承源码附件：$BASE_ARCHIVE" >&2; exit 1; }
actual="$(/usr/bin/shasum -a 256 "$BASE_ARCHIVE" | /usr/bin/awk '{print $1}')"
[ "$actual" = "$BASE_SHA256" ] || { echo "继承源码附件校验失败" >&2; exit 1; }
actual="$(/usr/bin/shasum -a 256 "$REPO/patches/wine-11.16-azur-runtime.patch" |
  /usr/bin/awk '{print $1}')"
[ "$actual" = "$PATCH_SHA256" ] || { echo "蓝色星原累计补丁校验失败" >&2; exit 1; }

mkdir -p "$OUTPUT"
OUTPUT="$(cd "$OUTPUT" && pwd)"
TARGET="$OUTPUT/$TARGET_NAME.tar.xz"
[ ! -e "$TARGET" ] || { echo "输出已存在：$TARGET" >&2; exit 1; }

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/wine-azur-source.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
/usr/bin/tar -xJf "$BASE_ARCHIVE" -C "$STAGE"
mv "$STAGE/$BASE_NAME" "$STAGE/$TARGET_NAME"
ROOT="$STAGE/$TARGET_NAME"

mv "$ROOT/README.zh-CN.md" "$ROOT/INHERITED-BASE-README.zh-CN.md"
mv "$ROOT/SOURCE-SHA256.txt" "$ROOT/INHERITED-BASE-SOURCE-SHA256.txt"
mv "$ROOT/WINE-SHA256.txt" "$ROOT/INHERITED-BASE-WINE-SHA256.txt"
mkdir -p "$ROOT/azur"
cp "$REPO/patches/wine-11.16-azur-runtime.patch" "$ROOT/azur/"
(cd "$ROOT/wine" && /usr/bin/patch -s -p1 <"$ROOT/azur/wine-11.16-azur-runtime.patch")

(cd "$ROOT/wine" && /usr/bin/shasum -a 256 -c - <<'EOF'
85d0081f460516730c30aecf143b44a5e746cd5f097fd5c2dc4481d88f571d59  server/sock.c
88dbd0cefef8247273203c87f98f2d9da2b909ab7e119e40afe53ffd25bc3617  dlls/winemac.drv/window.c
7154ea8c80a19f1ec916556aacf71c64647300ff9319c8f24f42149c71fcbf1b  programs/winedbg/tgt_active.c
c2fa1b6e385182f5d71f9d1679d2572cc333aea8369e81fd78697859b3ab3d7b  dlls/msvcrt/exit.c
ef296cb2e33ea550a4928a8ef866d48e9eb05f7911cfe9becbee1a6bb32d346e  dlls/kernelbase/process.c
1a08ec97819ea71249d8a2cc56aa72668196142d99db835e6ec5252ed5c8095e  dlls/userenv/userenv_main.c
2a02a30f0f1a4db07ba20b6473f712a4e8919c61da41293c6aea079d27561778  dlls/userenv/userenv.spec
07afa95d781bece156cd11d716059407a627bb61326912709dbbb37a02cc175f  dlls/userenv/tests/userenv.c
EOF
)

/bin/cat >"$ROOT/README.zh-CN.md" <<EOF
# Wine_Azur $VERSION 对应 Wine 源码

本附件包含 Wine_Azur $VERSION 运行库所用的完整 Wine 11.16 源码集合、继承模块的
历史源码变体、ACE 兼容补丁、构建记录，以及蓝色星原新增的累计补丁。

完整源码以已公开的 \`Wine-11.16-Endfield-v0.4.2-private.3-source\` 为固定继承来源，
SHA-256 为 \`$BASE_SHA256\`。本目录的 \`wine/\` 已应用
\`azur/wine-11.16-azur-runtime.patch\`，不要再次应用该补丁。补丁 SHA-256 为
\`$PATCH_SHA256\`。

蓝色星原新增部分包括 wineserver socket 异步队列重绑定、macOS 分层 Qt 弹窗与正常退出、
严格限定到 SDK 浏览器退出阶段的收尾处理、只对游戏进程启用的异步着色器参数，
以及游戏内 Chromium 子进程需要的 AppContainer SID 生成接口。
继承运行库的 ACE、MSync、认证、桌面与
其他 Wine 修改保留在原有 \`compat/\`、\`variants/\`、聚合补丁及构建记录中。

\`INHERITED-BASE-README.zh-CN.md\` 说明继承模块的变体与构建方法；
\`AZUR-SOURCE-PROVENANCE.json\` 记录本版新增源码和发布二进制哈希；
\`SOURCE-SHA256.txt\` 校验本附件内除清单自身外的全部文件。

发布二进制仅移除了调试符号中的本机编译路径并重新签名，可执行代码保持不变。
EOF

/bin/cat >"$ROOT/AZUR-SOURCE-PROVENANCE.json" <<EOF
{
  "schema": 1,
  "release": "$VERSION",
  "wine": "11.16",
  "inherited_source_archive": {
    "name": "$BASE_NAME.tar.xz",
    "sha256": "$BASE_SHA256"
  },
  "azur_patch": {
    "path": "azur/wine-11.16-azur-runtime.patch",
    "sha256": "$PATCH_SHA256",
    "changed_files": {
      "server/sock.c": "85d0081f460516730c30aecf143b44a5e746cd5f097fd5c2dc4481d88f571d59",
      "dlls/winemac.drv/window.c": "88dbd0cefef8247273203c87f98f2d9da2b909ab7e119e40afe53ffd25bc3617",
      "programs/winedbg/tgt_active.c": "7154ea8c80a19f1ec916556aacf71c64647300ff9319c8f24f42149c71fcbf1b",
      "dlls/msvcrt/exit.c": "c2fa1b6e385182f5d71f9d1679d2572cc333aea8369e81fd78697859b3ab3d7b",
      "dlls/kernelbase/process.c": "ef296cb2e33ea550a4928a8ef866d48e9eb05f7911cfe9becbee1a6bb32d346e",
      "dlls/userenv/userenv_main.c": "1a08ec97819ea71249d8a2cc56aa72668196142d99db835e6ec5252ed5c8095e",
      "dlls/userenv/userenv.spec": "2a02a30f0f1a4db07ba20b6473f712a4e8919c61da41293c6aea079d27561778",
      "dlls/userenv/tests/userenv.c": "07afa95d781bece156cd11d716059407a627bb61326912709dbbb37a02cc175f"
    }
  },
  "distributed_modules": {
    "bin/wineserver": "33f7a18bf0f0fbfc434a73b74891c10f43fa4318672d33a9f0308dfbb458d50a",
    "lib/wine/x86_64-unix/winemac.so": "f1a0bb7708ee00d41b50273000f0bb5ce6b7e5ee265843f8406eb2bcef9b8e13",
    "lib/wine/x86_64-windows/winedbg.exe": "a34065b87afb469f27c41962734d36b9b0458b1131aac6e9240a033d2426a9a4",
    "lib/wine/x86_64-windows/ucrtbase.dll": "b4e80dab60acb6817fc34b1d648256a45d7484d851035bcc590c11aa619898f6",
    "lib/wine/x86_64-windows/kernelbase.dll": "e3ca4b6c015d9d94490cc2ace0389a752223145a2d1ef6b7ef5b93f53e0a6e91",
    "lib/wine/x86_64-windows/userenv.dll": "0d2d68bb014d55a6de881c50ce1ae3af72a89463bed1a9a3778bdd4b3939abde"
  },
  "debug_path_sanitization": "passed",
  "complete_corresponding_source": true
}
EOF

python3 - "$ROOT" <<'PY'
import hashlib
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
lines = []
for path in sorted(root.rglob('*')):
    if not path.is_file() or path.name == 'SOURCE-SHA256.txt':
        continue
    digest = hashlib.sha256()
    with path.open('rb') as source:
        for chunk in iter(lambda: source.read(4 * 1024 * 1024), b''):
            digest.update(chunk)
    lines.append(f'{digest.hexdigest()}  ./{path.relative_to(root).as_posix()}')
(root / 'SOURCE-SHA256.txt').write_text('\n'.join(lines) + '\n')
print(f'Indexed {len(lines)} source files')
PY
(cd "$ROOT" && /usr/bin/shasum -a 256 -c SOURCE-SHA256.txt >/dev/null)

ENTRY_LIST="$STAGE/source-entries.txt"
(cd "$STAGE" && LC_ALL=C /usr/bin/find -P "$TARGET_NAME" -print | LC_ALL=C /usr/bin/sort >"$ENTRY_LIST")
PARTIAL="$STAGE/source.tar.xz"
COPYFILE_DISABLE=1 /usr/bin/tar -c -n --uid 0 --gid 0 --uname root --gname wheel \
  --no-xattrs --no-acls --no-fflags --no-mac-metadata -f - -C "$STAGE" -T "$ENTRY_LIST" |
  xz -T2 -6 >"$PARTIAL"
mv "$PARTIAL" "$TARGET"
(cd "$OUTPUT" && /usr/bin/shasum -a 256 "$(basename "$TARGET")" >"$(basename "$TARGET").sha256")
echo "$TARGET"
