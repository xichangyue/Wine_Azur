#!/usr/bin/env python3
"""Run bounded D3D11 probes against an isolated DXMT runtime and prefix."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import uuid


sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
CURRENT = ROOT / 'runtime/current/Wine Devel.app/Contents/Resources/wine'
CANDIDATE_ROOT = ROOT / 'runtime/candidates/dxmt-coherent-event-pr251'
CANDIDATE = CANDIDATE_ROOT / 'Wine Devel.app/Contents/Resources/wine'
CANDIDATE_METADATA = json.loads((CANDIDATE_ROOT / 'CANDIDATE.json').read_text())
PROBES = (
    (ROOT / 'tests/bin/probe-d3d11.exe', 'PASS: shader triangle, 180 frames presented'),
    (ROOT / 'tests/bin/probe-d3d11-event-order.exe',
     'event completions included every prior timestamp'),
)
PAIRED_MODULES = (
    'lib/wine/x86_64-windows/d3d11.dll',
    'lib/wine/x86_64-windows/dxgi.dll',
    'lib/wine/x86_64-windows/winemetal.dll',
)


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as source:
        for chunk in iter(lambda: source.read(4 * 1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def runtime_for(variant):
    return CURRENT if variant == 'current' else CANDIDATE


def validate(variant, runtime):
    for probe, _ in PROBES:
        require(probe.is_file(), 'Missing probe: ' + str(probe))
    if variant == 'coherent':
        for relative, digest in CANDIDATE_METADATA['modules'].items():
            path = runtime / relative
            require(path.is_file() and sha256(path) == digest,
                    'Candidate module changed: ' + relative)


def environment(runtime, prefix, session, variant, initializing=False):
    families = ('WINE', 'ENDFIELD_', 'DYLD_', 'MVK_', 'MTL_', 'VK_', 'VULKAN_',
                'MOLTENVK_', 'DXMT_', 'QT_', 'QTWEBENGINE_', 'QSG_', 'QML', 'ROSETTA_')
    env = {key: value for key, value in os.environ.items() if not key.startswith(families)}
    overrides = 'd3d11,dxgi,winemetal=b;winemenubuilder.exe=d'
    if initializing:
        overrides += ';mscoree,mshtml='
    env.update(
        WINEPREFIX=str(prefix),
        WINESERVER=str(runtime / 'bin/wineserver'),
        WINEARCH='win64',
        WINEMSYNC='1',
        WINEDLLOVERRIDES=overrides,
        WINEDEBUG='-all,err+all',
        ROSETTA_ADVERTISE_AVX='1',
        MTL_CAPTURE_ENABLED='0',
        MTL_DEBUG_LAYER='0',
        MTL_SHADER_VALIDATION='0',
        DXMT_LOG_LEVEL='debug',
        DXMT_LOG_PATH=str(session),
        DXMT_SHADER_CACHE_PATH=str(session / 'shader-cache'),
    )
    if variant == 'coherent':
        env['DXMT_CONFIG'] = CANDIDATE_METADATA['configuration']
    return env


def run_command(argv, env, log, timeout):
    started = time.monotonic()
    result = subprocess.run(argv, env=env, stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=timeout)
    log.write_text(result.stdout + result.stderr)
    return {
        'argv': [str(value) for value in argv],
        'exit_code': result.returncode,
        'seconds': time.monotonic() - started,
        'stdout': result.stdout,
        'stderr': result.stderr,
    }


def synchronize_prefix(runtime, prefix):
    system32 = prefix / 'drive_c/windows/system32'
    for relative in PAIRED_MODULES:
        source = runtime / relative
        target = system32 / source.name
        temporary = target.with_name(target.name + '.candidate-update')
        shutil.copy2(source, temporary)
        os.replace(temporary, target)


def main(variant):
    runtime = runtime_for(variant)
    validate(variant, runtime)
    prefix = ROOT / 'tests/fixtures' / ('dxmt-' + variant + '-prefix')
    session = ROOT / 'tests/results' / (
        variant + '-' + time.strftime('%Y%m%d-%H%M%S') + '-' + uuid.uuid4().hex[:8])
    session.mkdir(parents=True)
    prefix.mkdir(parents=True, exist_ok=True)

    init_env = environment(runtime, prefix, session, variant, initializing=True)
    initialize = run_command([runtime / 'bin/wineboot', '-u'], init_env,
                             session / 'wineboot.log', 60)
    require(initialize['exit_code'] == 0, 'wineboot failed')
    wait = run_command([runtime / 'bin/wineserver', '-w'], init_env,
                       session / 'wineboot-wait.log', 30)
    require(wait['exit_code'] == 0, 'wineserver did not finish after wineboot')
    synchronize_prefix(runtime, prefix)

    env = environment(runtime, prefix, session, variant)
    results = []
    for probe, marker in PROBES:
        result = run_command([runtime / 'bin/wine', probe], env,
                             session / (probe.stem + '.log'), 180)
        require(result['exit_code'] == 0, probe.name + ' failed')
        require(marker in result['stdout'], probe.name + ' did not report PASS')
        results.append({
            'probe': probe.name,
            'exit_code': result['exit_code'],
            'seconds': result['seconds'],
            'pass_marker': marker,
        })

    shutdown = run_command([runtime / 'bin/wineboot', '-e', '-s'], env,
                           session / 'shutdown.log', 30)
    require(shutdown['exit_code'] == 0, 'normal Wine shutdown failed')
    wait = run_command([runtime / 'bin/wineserver', '-w'], env,
                       session / 'shutdown-wait.log', 30)
    require(wait['exit_code'] == 0, 'wineserver did not finish after shutdown')

    report = {
        'variant': variant,
        'runtime': str(runtime),
        'prefix': str(prefix),
        'dxmt_config': env.get('DXMT_CONFIG'),
        'results': results,
        'passed': True,
    }
    (session / 'result.json').write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps(report, ensure_ascii=False, indent=2))
    print('Logs: ' + str(session))


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('variant', choices=('current', 'coherent'))
    arguments = parser.parse_args()
    try:
        main(arguments.variant)
    except Exception as exc:
        print('DXMT candidate test failed: ' + str(exc), file=sys.stderr)
        raise SystemExit(1)
