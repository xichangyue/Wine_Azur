#!/bin/bash
# Package the fixed Blue Star runtime without a Wine prefix, game or launcher.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
FROZEN="$1"
OUT="$2"
VERSION="${3:-v0.1.0-private}"
[[ "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]] ||
  { echo '版本号格式无效' >&2; exit 2; }
FROZEN="$(cd "$FROZEN" && pwd)"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
TARGET="$OUT/Wine_Azur-Recovery-$VERSION.tar.xz"
[ ! -e "$TARGET" ] || { echo "输出已存在，拒绝覆盖：$TARGET" >&2; exit 1; }
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/wine-azur-recovery.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
PAYLOAD="$STAGE/Recovery"
mkdir -p "$PAYLOAD/runtime" "$PAYLOAD/bin" "$PAYLOAD/licenses"

python3 - "$FROZEN" "$VERSION" <<'PY'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
requested = sys.argv[2]
app = root / 'runtime/Wine Devel.app'
assert app.is_dir() and not app.is_symlink(), 'Missing physical frozen Wine app'
manifest = json.loads((root / 'runtime-manifest.json').read_text())
records = {r['path']: r for r in manifest['files'] if r['path'].startswith('Wine Devel.app/')}
seen = set()
for path in app.rglob('*'):
    relative = path.relative_to(root / 'runtime').as_posix()
    if path.is_dir() and not path.is_symlink():
        continue
    record = records.get(relative)
    assert record is not None, f'Unrecorded runtime entry: {relative}'
    if path.is_symlink():
        assert path.resolve(strict=True).is_relative_to(app.resolve()), f'External runtime link: {relative}'
        assert record.get('symlink') == path.readlink().as_posix(), f'Changed link: {relative}'
    elif path.is_file():
        assert hashlib.sha256(path.read_bytes()).hexdigest() == record.get('sha256'), f'Changed file: {relative}'
    else:
        raise RuntimeError(f'Unsupported runtime entry: {relative}')
    seen.add(relative)
assert seen == set(records), 'Frozen runtime inventory mismatch'
version = json.loads((root / 'version.json').read_text())
assert requested == 'v' + version['version'], (requested, version['version'])
for relative, digest in version['pins'].items():
    path = root / version['runtime_relative'] / relative
    assert hashlib.sha256(path.read_bytes()).hexdigest() == digest, f'Pin mismatch: {relative}'
print(f'Frozen runtime verified: {len(seen)} files and links')
PY

/usr/bin/ditto --noextattr --norsrc "$FROZEN/runtime/Wine Devel.app" "$PAYLOAD/runtime/Wine Devel.app"
cp "$REPO/third_party/bin/7zz" "$PAYLOAD/bin/7zz"
/usr/bin/ditto --noextattr --norsrc "$REPO/third_party/licenses" "$PAYLOAD/licenses"
cp "$FROZEN/version.json" "$PAYLOAD/version.json"
cp "$REPO/installer/fonts.reg" "$PAYLOAD/fonts.reg"
cp "$REPO/LICENSE" "$PAYLOAD/licenses/Installer-MIT.txt"
/bin/cat >"$PAYLOAD/PACKAGE-NOTICE.txt" <<EOF
Wine_Azur recovery runtime — $VERSION

This package contains the pinned Wine compatibility runtime and the unmodified
7-Zip utility. It contains no game, official launcher, Wine prefix, account
data, user cache, or private session log.

Wine and modified Wine components remain under LGPL-2.1-or-later. DXMT retains
MIT and dependency licenses. Inherited MoltenVK/SPIRV-Cross components retain
Apache-2.0 and their original dependency licenses. 7-Zip retains its upstream
LGPL, BSD and unRAR terms. See licenses/ and these release source attachments:

  Wine-11.16-Azur-0.1.0-private-source.tar.xz
  dxmt-pr251-8c928226-source.tar.gz
  MoltenVK-1.4.2-Endfield-v0.4.2-private.1-source.tar.xz
  7z2603-src.tar.xz
EOF

python3 - "$FROZEN" "$PAYLOAD" <<'PY'
import hashlib, json, pathlib, re, shlex, sys
frozen, payload = map(pathlib.Path, sys.argv[1:])
environment = json.loads((frozen / 'environment.json').read_text())
lines = ['#!/bin/bash', '# Generated from the pinned Blue Star runtime profile.']
for key, value in environment.items():
    assert re.fullmatch(r'[A-Z][A-Z0-9_]*', key), key
    if '__SESSION__' in value:
        assert value.startswith('__SESSION__/') and value.count('__SESSION__') == 1, value
        suffix = value[len('__SESSION__'):]
        assert re.fullmatch(r'/[A-Za-z0-9_./-]+', suffix), value
        encoded = '"${SESSION:?SESSION is required}' + suffix + '"'
    else:
        encoded = shlex.quote(value)
    lines.append(f'export {key}={encoded}')
(payload / 'environment.sh').write_text('\n'.join(lines) + '\n')
version = json.loads((frozen / 'version.json').read_text())
(payload / 'CORE-SHA256.txt').write_text(''.join(
    f'{digest}  ./{relative}\n' for relative, digest in version['pins'].items()))
checksums = []
for path in sorted((payload / 'runtime').rglob('*')):
    if path.is_symlink():
        assert path.resolve(strict=True).is_relative_to(payload.resolve()), str(path)
    elif path.is_file():
        relative = path.relative_to(payload / 'runtime').as_posix()
        assert '\n' not in relative and '\r' not in relative and '\\' not in relative
        checksums.append(f'{hashlib.sha256(path.read_bytes()).hexdigest()}  ./{relative}')
(payload / 'RUNTIME-SHA256.txt').write_text('\n'.join(checksums) + '\n')
(payload / 'PROFILE-SHA256.txt').write_text(''.join(
    f'{hashlib.sha256((payload / name).read_bytes()).hexdigest()}  ./{name}\n'
    for name in ('environment.sh', 'fonts.reg', 'version.json', 'CORE-SHA256.txt')))
print(f'Packaged {len(environment)} settings and {len(checksums)} runtime hashes')
PY

(cd "$PAYLOAD/runtime" && /usr/bin/shasum -a 256 -c ../RUNTIME-SHA256.txt >/dev/null)
/bin/bash -n "$PAYLOAD/environment.sh"
PARTIAL="$STAGE/payload.tar.xz"
ENTRY_LIST="$STAGE/payload-entries.txt"
(cd "$STAGE" && LC_ALL=C /usr/bin/find -P Recovery -print | LC_ALL=C /usr/bin/sort >"$ENTRY_LIST")
tar_flags=(-c -n --uid 0 --gid 0 --uname root --gname wheel
  --no-xattrs --no-acls --no-fflags --no-mac-metadata)
if command -v xz >/dev/null 2>&1; then
  COPYFILE_DISABLE=1 /usr/bin/tar "${tar_flags[@]}" -f - -C "$STAGE" -T "$ENTRY_LIST" |
    xz -T2 -3 >"$PARTIAL"
else
  COPYFILE_DISABLE=1 /usr/bin/tar "${tar_flags[@]}" -J -f "$PARTIAL" -C "$STAGE" -T "$ENTRY_LIST"
fi
mv "$PARTIAL" "$TARGET"
(cd "$OUT" && /usr/bin/shasum -a 256 "$(basename "$TARGET")" >"$(basename "$TARGET").sha256")
echo "$TARGET"
