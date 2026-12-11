#!/usr/bin/env python3
"""Measure an instrumented macOS Release without touching the user's settings."""
import argparse
import ctypes
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import signal
import shutil
import subprocess
import time

ROOT = Path(__file__).resolve().parents[2]
PREFIX = 'SHENVIEW_TRACE '

class Timebase(ctypes.Structure):
    _fields_ = [('numer', ctypes.c_uint32), ('denom', ctypes.c_uint32)]


SYSTEM = ctypes.CDLL('/usr/lib/libSystem.B.dylib')
SYSTEM.mach_absolute_time.restype = ctypes.c_uint64
TIMEBASE = Timebase()
SYSTEM.mach_timebase_info(ctypes.byref(TIMEBASE))


def uptime_us():
    # Python 3.9's macOS monotonic clock has a process-local origin. Use the
    # same Mach uptime clock as DispatchTime instead of subtracting epochs.
    return SYSTEM.mach_absolute_time() * TIMEBASE.numer // TIMEBASE.denom // 1000

FIXTURES = {
    'jpeg': 'photo_metadata/nokia_8_3.jpg',
    'heic': 'photo_metadata/iphone_13_pro_max.heic',
    'raw': 'formats/raw_nikon_d2h.nef',
    'hdr': 'formats/hdr_highlights.hdr',
    'archive': 'formats/format_comic.cbz',
}
PAIRS = {
    'engineCreateMs': ('native.window.begin', 'native.engine.created'),
    'pluginsMs': ('native.plugins.begin', 'native.plugins.end'),
    'associationsMs': ('native.associations.begin', 'native.associations.end'),
    'audioInitMs': ('native.audio.begin', 'native.audio.end'),
    'hdrInitMs': ('native.hdr.begin', 'native.hdr.end'),
    'settingsMs': ('dart.settings.begin', 'dart.settings.end'),
    'instancesMs': ('dart.instances.begin', 'dart.instances.end'),
    'windowReadyMs': ('dart.window_ready.begin', 'dart.window_ready.end'),
    'placementMs': ('dart.placement.begin', 'dart.placement.end'),
    'indexMs': ('viewer.index.begin', 'viewer.index.end'),
    'runAppToFirstRasterMs': ('dart.run_app', 'flutter.first_frame_rasterized'),
    'firstRasterToImageMs': ('flutter.first_frame_rasterized', 'image.first_frame_rasterized'),
    'decodeToImageMs': ('image.decode_ready', 'image.first_frame_rasterized'),
}


def command(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def prepare(output):
    fixtures = output / 'fixtures'
    cases = {'empty': None}
    for name, relative in FIXTURES.items():
        source = ROOT / 'apps/viewer/testdata' / relative
        if source.read_bytes()[:80].startswith(b'version https://git-lfs'):
            raise RuntimeError(f'Missing LFS fixture: {source}')
        destination = fixtures / name / source.name
        destination.parent.mkdir(parents=True, exist_ok=True)
        if not destination.exists():
            shutil.copy2(source, destination)
        cases[name] = destination
    directory = fixtures / 'jpeg_1000'
    directory.mkdir(parents=True, exist_ok=True)
    for index in range(1000):
        destination = directory / f'{index:04d}.jpg'
        if not destination.exists():
            os.link(cases['jpeg'], destination)
    cases['jpeg_1000'] = directory / '0500.jpg'
    return cases


def collect(app, output, scenario, target, iteration, timeout, idle, capture=False):
    run = output / 'runs' / f'{scenario}-{iteration:03d}'
    run.mkdir(parents=True, exist_ok=True)
    home = run / 'home'
    config = home / 'Library/Application Support/ShenView/settings.json'
    config.parent.mkdir(parents=True, exist_ok=True)
    config.write_text(json.dumps({'settings': {
        'openRecentOnNewWindow': True, 'themeMode': 'dark',
        'showThumbnails': True, 'showInfoPanel': False,
        'instanceMode': 'singleProcess',
    }}))
    env = dict(os.environ, HOME=str(home), SHENVIEW_STARTUP_TRACE='1',
               NSUnbufferedIO='YES')
    env.pop('SHENVIEW_STARTUP_IDLE_SECONDS', None)
    if idle:
        env['SHENVIEW_STARTUP_IDLE_SECONDS'] = str(idle)
    stdout_path = run / 'stdout.log'
    stderr_path = run / 'stderr.log'
    stdout_path.write_bytes(b'')
    stderr_path.write_bytes(b'')
    arguments = ['/usr/bin/open', '-n', '-W', '-a', str(app),
                 '--stdout', str(stdout_path), '--stderr', str(stderr_path)]
    for key in ('HOME', 'SHENVIEW_STARTUP_TRACE', 'NSUnbufferedIO',
                'SHENVIEW_STARTUP_IDLE_SECONDS'):
        arguments += ['--env', key + '=' + env.get(key, '')]
    if target:
        arguments += [str(target)]
    arguments += ['--args', '--new-window']
    start = uptime_us()
    wrapper_log = (run / 'launcher.log').open('w')
    process = subprocess.Popen(arguments, stdout=wrapper_log,
                               stderr=subprocess.STDOUT)
    app_pid = None
    events, lines = [], []
    offset = 0
    pending = b''
    expected = ('image.first_frame_rasterized' if target
                else 'flutter.first_frame_rasterized')
    terminal = 'idle.end' if idle else expected + '.resources'
    deadline = time.monotonic() + timeout + (idle + 5 if idle else 0)
    success = False
    try:
        while time.monotonic() < deadline:
            with stdout_path.open('rb') as stream:
                stream.seek(offset)
                chunk = stream.read()
            if not chunk:
                if process.poll() is not None:
                    break
                time.sleep(.01)
                continue
            offset += len(chunk)
            pending += chunk
            while b'\n' in pending:
                raw, pending = pending.split(b'\n', 1)
                line = raw.decode('utf-8', errors='replace')
                lines.append(line)
                if PREFIX in line:
                    event = json.loads(line.split(PREFIX, 1)[1])
                    if app_pid is None:
                        app_pid = int(event['pid'])
                    elif event['pid'] != app_pid:
                        raise RuntimeError('Trace contains a different application process')
                    event['observedUptimeUs'] = uptime_us()
                    events.append(event)
                    if event['name'] == terminal:
                        success = True
            if success:
                break
        if success and capture:
            snapshot = next((e for e in reversed(events) if 'windowNumber' in e), None)
            if snapshot:
                screenshot = subprocess.run(
                    ['/usr/sbin/screencapture', '-x', '-l', str(snapshot['windowNumber']),
                     str(run / 'window.png')], capture_output=True, text=True)
                (run / 'screenshot-result.json').write_text(json.dumps({
                    'exitCode': screenshot.returncode, 'stderr': screenshot.stderr}))
    finally:
        if app_pid is not None:
            try:
                os.kill(app_pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        else:
            raise RuntimeError(f'No application PID was recorded; inspect {run}')
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.terminate()
            process.wait(timeout=5)
        wrapper_log.close()
    (run / 'events.json').write_text(json.dumps(events, indent=2))
    by_name = {e['name']: e for e in events}
    metrics = {}
    for name in ('native.window.begin', 'dart.window_shown',
                 'flutter.first_frame_rasterized', 'image.first_frame_rasterized',
                 'native.hdr.first_presented'):
        if name in by_name:
            value = (by_name[name]['uptimeUs'] - start) / 1000
            if value < 0 or value > (timeout + idle + 5) * 1000:
                raise RuntimeError('Host and trace monotonic clocks are inconsistent')
            metrics['launchTo.' + name + 'Ms'] = value
    for name, (begin, end) in PAIRS.items():
        if begin in by_name and end in by_name:
            metrics[name] = (by_name[end]['uptimeUs'] - by_name[begin]['uptimeUs']) / 1000
    aligned = by_name.get('dart.clock_aligned', {})
    metrics['clockCalibrationSpanUs'] = aligned.get('calibrationSpanUs')
    snapshot = by_name.get(expected + '.resources', {})
    if snapshot and expected in by_name:
        metrics['afterRaster.snapshotDelayMs'] = (snapshot['uptimeUs'] - by_name[expected]['uptimeUs']) / 1000
    for key in ('rssBytes', 'footprintBytes', 'cpuUs'):
        if key in snapshot:
            metrics['afterRaster.' + key] = snapshot[key]
    if 'idle.begin' in by_name and 'idle.end' in by_name:
        before, after = by_name['idle.begin'], by_name['idle.end']
        elapsed = after['uptimeUs'] - before['uptimeUs']
        metrics['idleCpuPercentOneCore'] = (after['cpuUs'] - before['cpuUs']) / elapsed * 100
        metrics['idleDurationSeconds'] = elapsed / 1e6
        metrics['idleEndRssBytes'] = after.get('rssBytes')
        metrics['idleEndFootprintBytes'] = after.get('footprintBytes')
    result = {'scenario': scenario, 'iteration': iteration, 'pid': app_pid,
              'success': success, 'expected': expected, 'terminal': terminal,
              'launchUptimeUs': start, 'metrics': metrics,
              'windowState': {key: snapshot.get(key) for key in (
                  'windowIsKey', 'windowIsVisible', 'windowIsMiniaturized',
                  'screenScale', 'edrHeadroom')},
              'eventFile': str((run / 'events.json').relative_to(output))}
    (run / 'result.json').write_text(json.dumps(result, indent=2))
    return result


def summarize(results):
    summary = {}
    for scenario in sorted({r['scenario'] for r in results}):
        rows = [r for r in results if r['scenario'] == scenario]
        valid = [r for r in rows if r['success']]
        values = {}
        for key in sorted({k for r in valid for k in r['metrics']}):
            data = sorted(r['metrics'][key] for r in valid
                          if r['metrics'].get(key) is not None)
            if data:
                values[key] = {'samples': len(data), 'p50': data[math.ceil(len(data)*.5)-1],
                               'p95': data[math.ceil(len(data)*.95)-1],
                               'min': data[0], 'max': data[-1]}
        summary[scenario] = {'attempts': len(rows), 'passed': len(valid),
                             'failed': len(rows)-len(valid), 'metrics': values}
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=ROOT / 'apps/viewer/build/macos/Build/Products/Release/ShenView.app')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--rounds', type=int, default=30)
    parser.add_argument('--scenarios', nargs='+', default=['empty', *FIXTURES, 'jpeg_1000'])
    parser.add_argument('--timeout', type=float, default=30)
    parser.add_argument('--idle-seconds', type=int, default=0)
    parser.add_argument('--capture', action='store_true', help='Capture each window after timing has completed')
    args = parser.parse_args()
    if platform.system() != 'Darwin':
        parser.error('Requires macOS')
    if args.rounds < 1 or args.idle_seconds < 0 or args.idle_seconds > 600:
        parser.error('Invalid rounds or idle duration')
    args.app = args.app.resolve()
    args.output = args.output.resolve()
    args.output.mkdir(parents=True, exist_ok=True)
    cases = prepare(args.output)
    for name in args.scenarios:
        if name not in cases:
            parser.error(f'Unknown scenario: {name}')
    metadata = {
        'createdAt': time.strftime('%Y-%m-%dT%H:%M:%S%z'),
        'measurementScriptSha256': hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        'commit': command('git', 'rev-parse', 'HEAD'),
        'status': command('git', 'status', '--short'),
        'trackedDiffSha256': hashlib.sha256(command('git', 'diff', 'HEAD').encode()).hexdigest(),
        'macOS': command('sw_vers', '-productVersion'), 'arch': platform.machine(),
        'cpu': command('sysctl', '-n', 'machdep.cpu.brand_string'),
        'physicalMemoryBytes': int(command('sysctl', '-n', 'hw.memsize')),
        'app': str(args.app),
        'executableSha256': hashlib.sha256((args.app / 'Contents/MacOS/ShenView').read_bytes()).hexdigest(),
        'appFrameworkSha256': hashlib.sha256((args.app / 'Contents/Frameworks/App.framework/Versions/A/App').read_bytes()).hexdigest(),
        'launchMode': 'LaunchServices via open -n -W -a; target file delivered as open-document event; OS/file caches not purged',
        'config': 'fresh isolated HOME per attempt, dark, thumbnails on, info panel off',
        'instrumentationSources': {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in [ROOT/'apps/viewer/lib/main.dart',
                      *sorted((ROOT/'apps/viewer/lib/src').rglob('*.dart')),
                      *sorted((ROOT/'apps/viewer/macos/Runner').glob('*.swift'))]},
        'build': 'flutter build macos --release --no-pub --dart-define=SHENVIEW_STARTUP_TRACE=true',
        'fixtures': {name: {'path': str(path), 'bytes': path.stat().st_size,
                            'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}
                     for name, path in cases.items() if path},
    }
    (args.output / 'metadata.json').write_text(json.dumps(metadata, indent=2))
    results = []
    # Interleave scenarios to reduce systematic ordering and thermal bias.
    for iteration in range(1, args.rounds + 1):
        for scenario in args.scenarios:
            result = collect(args.app, args.output, scenario, cases[scenario],
                             iteration, args.timeout, args.idle_seconds, args.capture)
            results.append(result)
            (args.output / 'results.json').write_text(json.dumps(results, indent=2))
            (args.output / 'summary.json').write_text(json.dumps(summarize(results), indent=2))
            print(json.dumps(result), flush=True)
    if any(not row['success'] for row in results):
        raise SystemExit('Some attempts failed; inspect run logs. Failures were retained.')


if __name__ == '__main__':
    main()
