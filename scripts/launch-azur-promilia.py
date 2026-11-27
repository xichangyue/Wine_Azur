#!/usr/bin/env python3
"""Run Azur Promilia with its independent, pinned Wine runtime."""

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import uuid


sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
MANIFEST_PATH = ROOT / 'config/base-runtime-version.json'
ENVIRONMENT_PATH = ROOT / 'config/runtime-environment.json'
MANIFEST = json.loads(MANIFEST_PATH.read_text())
CURRENT_RUNTIME = ROOT / 'runtime/current/Wine Devel.app/Contents/Resources/wine'
CANDIDATE_ROOT = ROOT / 'runtime/candidates/dxmt-coherent-event-pr251'
CANDIDATE_RUNTIME = CANDIDATE_ROOT / 'Wine Devel.app/Contents/Resources/wine'
CANDIDATE_METADATA = json.loads((CANDIDATE_ROOT / 'CANDIDATE.json').read_text())
WINESERVER_RELATIVE = 'bin/wineserver'
WINESERVER_SHA256 = '33f7a18bf0f0fbfc434a73b74891c10f43fa4318672d33a9f0308dfbb458d50a'
WINEMAC_RELATIVE = 'lib/wine/x86_64-unix/winemac.so'
WINEMAC_SHA256 = 'f1a0bb7708ee00d41b50273000f0bb5ce6b7e5ee265843f8406eb2bcef9b8e13'
WINEDBG_RELATIVE = 'lib/wine/x86_64-windows/winedbg.exe'
WINEDBG_SHA256 = 'a34065b87afb469f27c41962734d36b9b0458b1131aac6e9240a033d2426a9a4'
UCRTBASE_RELATIVE = 'lib/wine/x86_64-windows/ucrtbase.dll'
UCRTBASE_SHA256 = 'b4e80dab60acb6817fc34b1d648256a45d7484d851035bcc590c11aa619898f6'
INSTALLER = Path(os.environ.get(
    'AZUR_PROMILIA_INSTALLER',
    str(Path.home() / 'Downloads/AzurPromilia_manjuu_installer_1.0.1.1_35_SC000_202610282107.exe'),
)).expanduser()
INSTALLER_SHA256 = 'cf4b1f6233af2f2cb2d1c0de12f54d07606c3c84c829390b6caccfb2d0d1f04b'
PROFILE = Path(os.environ.get(
    'AZUR_PROMILIA_PROFILE', str(Path.home() / 'Games/Azur Promilia')
)).expanduser()
CURRENT_PREFIX = PROFILE / 'prefix-v0.4.2-preview-20261120'
CANDIDATE_PREFIX = PROFILE / 'prefix-dxmt-coherent-pr251'
LAUNCHER_ROOT = PROFILE / 'launcher/AzurPromilia'
GAME_ROOT = PROFILE / 'game/AzurPromilia_Game'
SDK_ROOT = GAME_ROOT / 'AzurPromilia_Data/Plugins/mj_sdk'
SDK_WINDOWS = r'C:\AzurPromilia\Game\AzurPromilia_Game\AzurPromilia_Data\Plugins\mj_sdk'
GAME_EXE = GAME_ROOT / 'AzurPromilia.exe'
WINE_USER = os.environ.get('USER') or Path.home().name
RUNTIME = CURRENT_RUNTIME
PREFIX = CURRENT_PREFIX
RUNTIME_VARIANT = 'current'
DXMT_CONFIG = None
RESTART_ROOT = (PREFIX / 'drive_c/users' / WINE_USER /
                'AppData/LocalLow/manjuu/AzurPromilia/RestartRequests')
SESSIONS = ROOT / 'logs'
SESSION_LOCK = ROOT / 'state/.wine-session.lock'


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as source:
        for chunk in iter(lambda: source.read(4 * 1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def select_runtime(coherent_event):
    global RUNTIME, PREFIX, RUNTIME_VARIANT, DXMT_CONFIG, RESTART_ROOT
    if coherent_event:
        RUNTIME = CANDIDATE_RUNTIME
        PREFIX = CANDIDATE_PREFIX
        RUNTIME_VARIANT = CANDIDATE_METADATA['name']
        DXMT_CONFIG = CANDIDATE_METADATA['configuration']
    else:
        RUNTIME = CURRENT_RUNTIME
        PREFIX = CURRENT_PREFIX
        RUNTIME_VARIANT = 'current'
        DXMT_CONFIG = None
    RESTART_ROOT = (PREFIX / 'drive_c/users' / WINE_USER /
                    'AppData/LocalLow/manjuu/AzurPromilia/RestartRequests')


def runtime_pins():
    pins = dict(MANIFEST['pins'])
    pins[WINESERVER_RELATIVE] = WINESERVER_SHA256
    pins[WINEMAC_RELATIVE] = WINEMAC_SHA256
    if RUNTIME_VARIANT != 'current':
        pins.update(CANDIDATE_METADATA['modules'])
    return pins


def wine_processes():
    lines = subprocess.check_output(['/bin/ps', '-ww', '-axo', 'pid=,command='], text=True).splitlines()
    processes = []
    runtime_paths = (str(CURRENT_RUNTIME).lower(), str(CANDIDATE_RUNTIME).lower())
    profile_path = str(PROFILE).lower()
    for line in lines:
        fields = line.strip().split(None, 1)
        if len(fields) != 2:
            continue
        command = fields[1]
        lowered = command.lower()
        runtime_host = (any(path in lowered for path in runtime_paths)
                        and re.search(r'/(?:wine(?:64)?|wineserver(?:64)?)(?:\s|$)', lowered))
        installed_process = profile_path in lowered and '.exe' in lowered
        game_process = re.search(r'(^|[\\/])azurpromilia\.exe(?:\s|$)', lowered)
        sdk_process = re.search(r'(^|[\\/])manjuu_sdk_browser\.exe(?:\s|$)', lowered)
        if runtime_host or installed_process or game_process or sdk_process:
            processes.append({'pid': int(fields[0]), 'name': command})
    return processes


def game_processes():
    lines = subprocess.check_output(['/bin/ps', '-ww', '-axo', 'pid=,comm='], text=True).splitlines()
    processes = []
    for line in lines:
        fields = line.strip().split(None, 1)
        if len(fields) != 2:
            continue
        name = fields[1].replace('\\', '/').rstrip('/').lower()
        if name == 'azurpromilia.exe' or name.endswith('/azurpromilia.exe'):
            processes.append({'pid': int(fields[0]), 'name': fields[1]})
    return processes


def split_windows_command_line(command):
    """Split the command line using the Windows C runtime quoting rules."""
    arguments = []
    index = 0
    while index < len(command):
        while index < len(command) and command[index] in ' \t':
            index += 1
        if index == len(command):
            break
        argument = []
        quoted = False
        while index < len(command):
            if command[index] in ' \t' and not quoted:
                break
            if command[index] == '\\':
                start = index
                while index < len(command) and command[index] == '\\':
                    index += 1
                slash_count = index - start
                if index < len(command) and command[index] == '"':
                    argument.extend('\\' * (slash_count // 2))
                    if slash_count % 2:
                        argument.append('"')
                        index += 1
                    elif quoted and index + 1 < len(command) and command[index + 1] == '"':
                        argument.append('"')
                        index += 2
                    else:
                        quoted = not quoted
                        index += 1
                else:
                    argument.extend('\\' * slash_count)
                continue
            if command[index] == '"':
                if quoted and index + 1 < len(command) and command[index + 1] == '"':
                    argument.append('"')
                    index += 2
                else:
                    quoted = not quoted
                    index += 1
                continue
            argument.append(command[index])
            index += 1
        arguments.append(''.join(argument))
        while index < len(command) and command[index] in ' \t':
            index += 1
    return arguments


def windows_path_to_local(value):
    match = re.fullmatch(r'([A-Za-z]):[\\/](.*)', value)
    require(match is not None, '重启请求中的程序路径不是绝对 Windows 路径。')
    drive, remainder = match.groups()
    parts = [part for part in re.split(r'[\\/]+', remainder) if part and part != '.']
    require('..' not in parts, '重启请求中的程序路径包含上级目录。')
    if drive.lower() == 'c':
        base = PREFIX / 'drive_c'
    elif drive.lower() == 'z':
        base = Path('/')
    else:
        raise RuntimeError('重启请求使用了未支持的 Windows 盘符。')
    return base.joinpath(*parts).resolve()


def local_path_to_z_drive(path):
    return 'Z:' + str(path.resolve()).replace('/', '\\')


class UpdateRestartBridge:
    """Complete the game's PowerShell restart handshake on Wine."""

    def __init__(self, env, program_log, event_log, process_probe=game_processes,
                 restart_root=RESTART_ROOT, launch=None, clock=time.monotonic):
        self.env = env
        self.program_log = program_log
        self.event_log = event_log
        self.process_probe = process_probe
        self.restart_root = restart_root
        self.launch = launch or self._launch
        self.clock = clock
        self.active = None

    def _event(self, name, **details):
        record = {'unix': time.time(), 'event': name, **details}
        self.event_log.write(json.dumps(record, ensure_ascii=False) + '\n')
        self.event_log.flush()

    @staticmethod
    def _decode(value):
        return base64.b64decode(value, validate=True).decode('utf-8')

    def _read_request(self, request_dir):
        lines = (request_dir / 'request.dat').read_text(encoding='utf-8-sig').splitlines()
        require(len(lines) == 4, '重启请求应当正好包含四行。')
        parent_id = int(lines[0])
        require(parent_id > 0, '重启请求中的父进程编号无效。')
        executable_windows = self._decode(lines[1])
        executable = windows_path_to_local(executable_windows)
        arguments = self._decode(lines[2])
        working_directory_windows = self._decode(lines[3])
        working_directory = windows_path_to_local(working_directory_windows)
        require(executable == GAME_EXE.resolve(), '重启请求指向的不是蓝色星原主程序。')
        require(working_directory == GAME_ROOT.resolve(), '重启请求中的工作目录与游戏目录不一致。')
        require('\0' not in arguments and '\r' not in arguments and '\n' not in arguments,
                '重启请求中的参数包含非法字符。')
        argv = split_windows_command_line(arguments)
        return {'parent_id': parent_id, 'executable': executable,
                'executable_windows': executable_windows,
                'working_directory': working_directory,
                'working_directory_windows': working_directory_windows, 'argv': argv}

    @staticmethod
    def _marker(request_dir, name):
        marker = request_dir / name
        try:
            marker.touch(exist_ok=False)
        except FileExistsError:
            pass

    def _fail(self, message):
        if self.active is not None:
            self._marker(self.active['directory'], 'failed')
            self._event('failed', reason=message, state=self.active['state'])
        self.active = None

    def _finish(self, result, **details):
        request_dir = self.active['directory']
        self._event(result, **details)
        for name in ('request.dat', 'ready', 'commit', 'armed', 'failed', 'cancel'):
            try:
                (request_dir / name).unlink()
            except FileNotFoundError:
                pass
        try:
            request_dir.rmdir()
        except OSError:
            pass
        self.active = None

    def _launch(self, payload):
        self.program_log.flush()
        return subprocess.Popen(
            [str(RUNTIME / 'bin/wine'), 'start', '/d', payload['working_directory_windows'],
             payload['executable_windows'], *payload['argv']],
            env=self.env, cwd=payload['working_directory'], stdin=subprocess.DEVNULL,
            stdout=self.program_log, stderr=self.program_log, start_new_session=True)

    def _begin(self, request_dir):
        payload = self._read_request(request_dir)
        self._marker(request_dir, 'ready')
        self.active = {'directory': request_dir, 'payload': payload,
                       'state': 'waiting_commit', 'deadline': self.clock() + 20}
        self._event('ready', request=request_dir.name,
                    parent_id=payload['parent_id'], argument_count=len(payload['argv']))

    def _scan(self):
        if not self.restart_root.is_dir():
            return
        candidates = []
        for request_dir in self.restart_root.iterdir():
            if (request_dir.is_dir() and re.fullmatch(r'[0-9a-fA-F]{32}', request_dir.name)
                    and (request_dir / 'request.dat').is_file()
                    and not (request_dir / 'cancel').exists()
                    and not (request_dir / 'failed').exists()):
                candidates.append(request_dir)
        for request_dir in sorted(candidates, key=lambda path: path.stat().st_mtime):
            try:
                self._begin(request_dir)
                return
            except Exception as exc:
                self.active = {'directory': request_dir, 'state': 'validating'}
                self._fail(str(exc))

    def poll(self):
        if self.active is None:
            self._scan()
            return
        request_dir = self.active['directory']
        if (request_dir / 'cancel').exists():
            self._event('cancelled', state=self.active['state'])
            self.active = None
            return
        now = self.clock()
        state = self.active['state']
        if state == 'waiting_commit':
            if (request_dir / 'commit').exists():
                self._marker(request_dir, 'armed')
                self.active.update(state='waiting_game_exit', deadline=now + 65)
                self._event('armed')
            elif now >= self.active['deadline']:
                self._fail('等待游戏确认重启超时。')
        elif state == 'waiting_game_exit':
            if not self.process_probe():
                self.active.update(state='restart_delay', deadline=now + 8)
                self._event('game_exited')
            elif now >= self.active['deadline']:
                self._fail('等待游戏退出超时。')
        elif state == 'restart_delay':
            if now < self.active['deadline']:
                return
            existing = self.process_probe()
            if existing:
                self._finish('restart_skipped_existing_game', pid=existing[0]['pid'])
                return
            try:
                child = self.launch(self.active['payload'])
            except Exception as exc:
                self._fail('重新启动游戏失败：' + str(exc))
                return
            self._finish('restarted', pid=child.pid)


def validate_runtime():
    require(INSTALLER.is_file(), '找不到蓝色星原官方安装器。')
    require(sha256(INSTALLER) == INSTALLER_SHA256, '蓝色星原安装器已改变，请重新核对。')
    for name, expected in runtime_pins().items():
        require((RUNTIME / name).is_file() and sha256(RUNTIME / name) == expected,
                '蓝色星原测试运行库已改变：' + name)
    require((RUNTIME / WINEDBG_RELATIVE).is_file() and
            sha256(RUNTIME / WINEDBG_RELATIVE) == WINEDBG_SHA256,
            '蓝色星原测试运行库已改变：' + WINEDBG_RELATIVE)
    require((RUNTIME / UCRTBASE_RELATIVE).is_file() and
            sha256(RUNTIME / UCRTBASE_RELATIVE) == UCRTBASE_SHA256,
            '蓝色星原测试运行库已改变：' + UCRTBASE_RELATIVE)


def validate_prefix():
    if not (PREFIX / 'system.reg').is_file():
        return False
    ucrtbase = PREFIX / 'drive_c/windows/system32/ucrtbase.dll'
    if not ucrtbase.is_file() or sha256(ucrtbase) != UCRTBASE_SHA256:
        return False
    for name in MANIFEST['paired_pe']:
        target = PREFIX / 'drive_c/windows/system32' / name
        expected = runtime_pins()['lib/wine/x86_64-windows/' + name]
        require(target.is_file() and sha256(target) == expected, '独立环境文件与运行库不配套：' + name)
    return True


def synchronize_prefix_component(relative, digest):
    if not (PREFIX / 'system.reg').is_file():
        return False
    source = RUNTIME / relative
    target = PREFIX / 'drive_c/windows/system32' / Path(relative).name
    if target.is_file() and sha256(target) == digest:
        return False
    temporary = target.with_name(target.name + '.codex-update')
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, temporary)
    os.replace(temporary, target)
    return True


def synchronize_paired_prefix():
    if not (PREFIX / 'system.reg').is_file():
        return []
    updated = []
    pins = runtime_pins()
    for name in MANIFEST['paired_pe']:
        relative = 'lib/wine/x86_64-windows/' + name
        if synchronize_prefix_component(relative, pins[relative]):
            updated.append(name)
    return updated


def installed_launcher():
    candidates = []
    if LAUNCHER_ROOT.is_dir():
        for executable in LAUNCHER_ROOT.glob('*/launcher.exe'):
            try:
                version = tuple(int(part) for part in executable.parent.name.split('.'))
            except ValueError:
                continue
            candidates.append((version, executable))
    return max(candidates, key=lambda value: value[0])[1] if candidates else None


def launcher_command(program, arguments):
    require((SDK_ROOT / 'Qt5Svg.dll').is_file(), '游戏 SDK 缺少 Qt5Svg.dll，请先校验游戏文件。')
    require((SDK_ROOT / 'plugins/imageformats/qsvg.dll').is_file(), '游戏 SDK 缺少 qsvg.dll，请先校验游戏文件。')
    return [str(RUNTIME / 'bin/wine'), str(program), *arguments]


def environment(session, initializing=False):
    families = ('WINE', 'ENDFIELD_', 'DYLD_', 'MVK_', 'MTL_', 'VK_', 'VULKAN_',
                'MOLTENVK_', 'DXMT_', 'QT_', 'QTWEBENGINE_', 'QSG_', 'QML', 'ROSETTA_')
    env = {key: value for key, value in os.environ.items() if not key.startswith(families)}
    frozen = json.loads(ENVIRONMENT_PATH.read_text())
    env.update({key: value.replace('__SESSION__', str(session)) for key, value in frozen.items()})
    shader_cache = ROOT / 'state/dxmt-cache' / RUNTIME_VARIANT
    shader_cache.mkdir(parents=True, exist_ok=True)
    overrides = frozen['WINEDLLOVERRIDES'] + ';winemenubuilder.exe=d'
    if initializing:
        overrides += ';mscoree,mshtml='
    env.update(WINEPREFIX=str(PREFIX), WINESERVER=str(RUNTIME / 'bin/wineserver'),
               WINEARCH='win64', WINEDLLOVERRIDES=overrides,
               DXMT_SHADER_CACHE_PATH=str(shader_cache), DXMT_LOG_PATH=str(session))
    if DXMT_CONFIG:
        env['DXMT_CONFIG'] = DXMT_CONFIG
    return env


def save(path, value):
    with path.open('x') as target:
        json.dump(value, target, ensure_ascii=False, indent=2)
        target.write('\n')


def initialize_prefix(session):
    ucrtbase_updated = synchronize_prefix_component(UCRTBASE_RELATIVE, UCRTBASE_SHA256)
    paired_updated = synchronize_paired_prefix()
    if validate_prefix():
        return {'initialized': False, 'ucrtbase_updated': ucrtbase_updated,
                'paired_updated': paired_updated}
    PREFIX.mkdir(parents=True, exist_ok=True)
    init_env = environment(session, initializing=True)
    with (session / 'wineboot.log').open('x') as log:
        boot = subprocess.run([str(RUNTIME / 'bin/wineboot'), '-u'], env=init_env,
                              stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        require(boot.returncode == 0, '独立 Wine 环境初始化失败，请查看 wineboot.log。')
        waiter = subprocess.run([str(RUNTIME / 'bin/wineserver'), '-w'], env=init_env,
                                stdin=subprocess.DEVNULL, stdout=log, stderr=log, timeout=30)
        require(waiter.returncode == 0, '初始化后的 Wine 服务未正常结束。')
    paired_updated.extend(synchronize_paired_prefix())
    require(validate_prefix(), '独立 Wine 环境初始化后校验失败。')
    return {'initialized': True, 'ucrtbase_updated': ucrtbase_updated,
            'paired_updated': paired_updated}


def check():
    validate_runtime()
    report = {
        'runtime_version': MANIFEST['version'],
        'runtime_variant': RUNTIME_VARIANT,
        'dxmt_config': DXMT_CONFIG,
        'runtime': str(RUNTIME),
        'separate_prefix': str(PREFIX),
        'separate_dxmt_cache': str(ROOT / 'state/dxmt-cache' / RUNTIME_VARIANT),
        'prefix_initialized': validate_prefix(),
        'installer': str(INSTALLER),
        'installer_sha256': INSTALLER_SHA256,
        'installed_launcher': str(installed_launcher()) if installed_launcher() else None,
        'game_sdk': str(SDK_ROOT),
        'qt_svg_available': (SDK_ROOT / 'Qt5Svg.dll').is_file(),
        'mac_layered_popup_fix': True,
        'mac_graceful_quit_fix': True,
        'mac_sdk_browser_exit_breakpoint_filter': True,
        'mac_sdk_browser_purecall_filter': True,
        'mac_update_restart_bridge': True,
        'mac_wineserver_socket_fd_rebind_fix': True,
        'restart_requests': str(RESTART_ROOT),
        'wineserver_sha256': WINESERVER_SHA256,
        'winemac_sha256': WINEMAC_SHA256,
        'winedbg_sha256': WINEDBG_SHA256,
        'ucrtbase_sha256': UCRTBASE_SHA256,
        'wine_processes': wine_processes(),
        'endfield_runtime_independent': True,
        'session_lock': str(SESSION_LOCK),
        'read_only': True,
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))


def run_program(program, mode, arguments=()):
    validate_runtime()
    require(program.is_file(), '找不到要运行的蓝色星原程序：' + str(program))
    require(not wine_processes(), '已有蓝色星原 Wine、游戏或启动器正在运行，请正常退出后再测试。')
    require(not SESSION_LOCK.exists(), '已有蓝色星原会话占用当前运行库。')
    PROFILE.mkdir(parents=True, exist_ok=True)
    SESSIONS.mkdir(parents=True, exist_ok=True)
    stamp = time.strftime('%Y%m%d-%H%M%S')
    session = SESSIONS / ('session-' + stamp + '-' + uuid.uuid4().hex[:8])
    session.mkdir()
    (session / 'capture').mkdir()
    owner = {'pid': os.getpid(), 'purpose': str(PROFILE),
             'application': 'Azur Promilia ' + mode,
             'runtime_variant': RUNTIME_VARIANT, 'session': str(session)}
    save(SESSION_LOCK, owner)
    server = installer = None
    result = {'started_unix': time.time(), 'session': str(session),
              'runtime_shared': False, 'prefix_shared': False,
              'runtime_variant': RUNTIME_VARIANT}
    exit_code = 1
    try:
        prefix_change = initialize_prefix(session)
        env = environment(session)
        if mode == 'launcher':
            graceful_exit_marker = session / 'graceful-app-quit'
            env['WINEPATH'] = SDK_WINDOWS
            env['WINE_MAC_KEEP_LAYERED_POPUP_ON_SETPARENT'] = '1'
            env['WINE_MAC_GRACEFUL_APP_QUIT'] = '1'
            env['WINE_MAC_GRACEFUL_APP_QUIT_MARKER'] = str(graceful_exit_marker)
            env['WINE_AZUR_GRACEFUL_EXIT_MARKER'] = local_path_to_z_drive(graceful_exit_marker)
            env['WINE_AZUR_IGNORE_SDK_BROWSER_EXIT_BREAKPOINT'] = '1'
            env['WINE_AZUR_SUPPRESS_SDK_BROWSER_PURECALL'] = '1'
            env['WINE_AZUR_FD_DIAGNOSTICS'] = '1'
        profile = {
            'runtime': str(RUNTIME),
            'runtime_version': MANIFEST['version'],
            'runtime_variant': RUNTIME_VARIANT,
            'dxmt_config': DXMT_CONFIG,
            'dxmt_shader_cache': env['DXMT_SHADER_CACHE_PATH'],
            'prefix': str(PREFIX),
            'installer': str(INSTALLER),
            'installer_sha256': INSTALLER_SHA256,
            'program': str(program),
            'mode': mode,
            'arguments': list(arguments),
            'windows_path_prepend': SDK_WINDOWS if mode == 'launcher' else None,
            'mac_layered_popup_fix': mode == 'launcher',
            'mac_graceful_quit_fix': mode == 'launcher',
            'mac_sdk_browser_exit_breakpoint_filter': mode == 'launcher',
            'mac_sdk_browser_purecall_filter': mode == 'launcher',
            'graceful_exit_marker': str(graceful_exit_marker) if mode == 'launcher' else None,
            'mac_update_restart_bridge': mode == 'launcher',
            'mac_wineserver_socket_fd_rebind_fix': True,
            'wineserver_sha256': WINESERVER_SHA256,
            'restart_requests': str(RESTART_ROOT) if mode == 'launcher' else None,
            'prefix_initialized_now': prefix_change['initialized'],
            'prefix_ucrtbase_updated_now': prefix_change['ucrtbase_updated'],
            'prefix_paired_modules_updated_now': prefix_change['paired_updated'],
            'environment_source': str(ENVIRONMENT_PATH),
            'endfield_runtime_independent': True,
        }
        save(session / 'profile.json', profile)
        print('正在使用蓝色星原专用 Wine 运行库打开' + ('游戏启动器。' if mode == 'launcher' else '安装器。'), flush=True)
        print('独立环境：' + str(PREFIX), flush=True)
        print('本次日志：' + str(session), flush=True)
        with (session / 'server.log').open('x') as server_log, \
                (session / 'program.log').open('x') as program_log, \
                (session / 'restart-bridge.jsonl').open('x') as restart_log:
            server = subprocess.Popen([str(RUNTIME / 'bin/wineserver'), '-f'], env=env,
                                      stdin=subprocess.DEVNULL, stdout=server_log,
                                      stderr=server_log, start_new_session=True)
            time.sleep(.25)
            require(server.poll() is None, 'Wine 服务提前结束，请查看 server.log。')
            command = launcher_command(program, arguments) if mode == 'launcher' else [
                str(RUNTIME / 'bin/wine'), str(program), *arguments]
            installer = subprocess.Popen(command, env=env,
                                         cwd=program.parent, stdin=subprocess.DEVNULL,
                                         stdout=program_log, stderr=program_log,
                                         start_new_session=True)
            result.update(server_pid=server.pid, installer_pid=installer.pid)
            save(session / 'launch.json', result)
            restart_bridge = (UpdateRestartBridge(env, program_log, restart_log)
                              if mode == 'launcher' else None)
            while server.poll() is None:
                if restart_bridge is not None:
                    restart_bridge.poll()
                if installer.poll() is not None and 'installer_bootstrap_exit' not in result:
                    result['installer_bootstrap_exit'] = installer.returncode
                    result['installer_bootstrap_seconds'] = time.time() - result['started_unix']
                time.sleep(.2)
            result['server_exit'] = server.wait(timeout=5)
            result['installer_exit'] = installer.wait(timeout=5)
            with (session / 'wait.log').open('x') as wait_log:
                waiter = subprocess.run([str(RUNTIME / 'bin/wineserver'), '-w'], env=env,
                                        stdin=subprocess.DEVNULL, stdout=wait_log,
                                        stderr=wait_log, timeout=20)
            result['wait_exit'] = waiter.returncode
            exit_code = 0 if result['server_exit'] == result['installer_exit'] == result['wait_exit'] == 0 else 1
    except KeyboardInterrupt:
        result['observer_interrupted'] = True
        exit_code = 130
        print('\n已停止观察；不会强制关闭仍在运行的安装器。', flush=True)
    except Exception as exc:
        result['error'] = str(exc)
        print('安装测试未完成：' + str(exc), file=sys.stderr, flush=True)
    finally:
        result['wine_after'] = wine_processes()
        result['seconds'] = time.time() - result['started_unix']
        done = all(process is None or process.poll() is not None for process in (server, installer))
        result['lock_released'] = False
        if done and not result['wine_after'] and SESSION_LOCK.exists():
            current = json.loads(SESSION_LOCK.read_text())
            if current == owner:
                SESSION_LOCK.unlink()
                result['lock_released'] = True
        save(session / 'result.json', result)
        if not result['lock_released']:
            print('Wine 会话仍在运行，已保留独占记录。', flush=True)
    return exit_code


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='使用蓝色星原独立 Wine 运行库。')
    parser.add_argument('--check', action='store_true', help='只读检查运行库、安装器和独立环境')
    parser.add_argument('--launcher', action='store_true', help='打开已经安装的蓝色星原启动器')
    parser.add_argument('--dxmt-coherent', action='store_true',
                        help='使用独立前缀测试 DXMT 事件顺序修正候选')
    args = parser.parse_args()
    try:
        select_runtime(args.dxmt_coherent)
        if args.check:
            check()
        else:
            program = installed_launcher() if args.launcher else INSTALLER
            require(program is not None, '尚未找到已经安装的蓝色星原启动器。')
            mode = 'launcher' if args.launcher else 'installer'
            raise SystemExit(run_program(program, mode, ('source=3',) if args.launcher else ()))
    except Exception as exc:
        print('无法开始测试：' + str(exc), file=sys.stderr)
        raise SystemExit(1)
