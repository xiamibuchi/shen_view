#!/usr/bin/env python3
"""Measure isolated ShenView launches and verify desktop-frame receipts."""
import ctypes
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
PREFIX = 'SHENVIEW_TRACE '
FIXTURES = {
    'jpeg': 'photo_metadata/nokia_8_3.jpg',
    'heic': 'photo_metadata/iphone_13_pro_max.heic',
    'raw': 'formats/raw_nikon_d2h.nef',
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + '\n')


class Clock:
    def __init__(self):
        class Timebase(ctypes.Structure):
            _fields_ = [('numer', ctypes.c_uint32), ('denom', ctypes.c_uint32)]
        self.system = ctypes.CDLL('/usr/lib/libSystem.B.dylib')
        self.system.mach_absolute_time.restype = ctypes.c_uint64
        self.scale = Timebase()
        self.system.mach_timebase_info(ctypes.byref(self.scale))
        self.proc = ctypes.CDLL('/usr/lib/libproc.dylib')

    def now(self):
        return self.system.mach_absolute_time() * self.scale.numer // self.scale.denom // 1000

    def executable(self, pid):
        buffer = ctypes.create_string_buffer(4096)
        count = self.proc.proc_pidpath(pid, buffer, len(buffer))
        return Path(os.fsdecode(buffer.value)).resolve() if count > 0 else None


def app_executable(app):
    with (app / 'Contents/Info.plist').open('rb') as stream:
        name = plistlib.load(stream)['CFBundleExecutable']
    return (app / 'Contents/MacOS' / name).resolve()


def source_snapshot(output):
    import shutil
    roots = ['apps/viewer/lib', 'apps/viewer/macos/Runner',
             'native/performance_probe', 'tool/performance']
    manifest = {}
    for relative in roots:
        for directory, subdirs, names in os.walk(ROOT / relative):
            subdirs[:] = [d for d in subdirs if d not in
                ('build', 'target', '.dart_tool', '.idea', 'ephemeral', '__pycache__')]
            for name in names:
                source = Path(directory) / name
                if source.suffix not in ('.dart', '.swift', '.rs', '.c', '.m', '.h', '.toml', '.lock',
                        '.yaml', '.plist', '.xcconfig', '.pbxproj', '.py', '.sh'):
                    continue
                key = str(source.relative_to(ROOT))
                manifest[key] = digest(source)
                destination = output / 'source-snapshot' / key
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, destination)
    write_json(output / 'sources.json', manifest)
    (output / 'workspace.patch').write_bytes(subprocess.check_output(['git', 'diff'], cwd=ROOT))
    return manifest


def owned_processes(executable, marker, clock):
    # Match both the launch-specific argument and the exact executable before
    # signaling a PID, including launches that never wrote a trace event.
    listing = subprocess.check_output(['/bin/ps', '-axo', 'pid=,command='], text=True)
    found = []
    for line in listing.splitlines():
        fields = line.strip().split(None, 1)
        if len(fields) == 2 and marker in fields[1]:
            pid = int(fields[0])
            if clock.executable(pid) == executable:
                found.append(pid)
    return found


def owned_tree(executable, marker, clock):
    roots = owned_processes(executable, marker, clock)
    owned = {pid: executable for pid in roots}
    listing = subprocess.check_output(['/bin/ps', '-axo', 'pid=,ppid='], text=True)
    pairs = [tuple(map(int, line.split())) for line in listing.splitlines() if line.strip()]
    changed = True
    bundle = executable.parent.parent
    while changed:
        changed = False
        for pid, parent in pairs:
            if parent in owned and pid not in owned:
                path = clock.executable(pid)
                if path and os.path.commonpath([str(path), str(bundle)]) == str(bundle):
                    owned[pid] = path
                    changed = True
    return list(owned.items())


def terminal_event(target, resources=False):
    if resources:
        return 'idle.begin'
    return 'image.first_frame_rasterized' if target else 'flutter.first_frame_rasterized'


def validate_event(event, expected_pid, actual_executable, expected_executable):
    if not isinstance(event, dict) or not isinstance(event.get('pid'), int):
        raise ValueError('Trace has no integer PID')
    if expected_pid is not None and event['pid'] != expected_pid:
        raise ValueError('Trace PID changed')
    if actual_executable != expected_executable:
        raise ValueError('Trace PID does not own the launched executable')
    if not isinstance(event.get('uptimeUs'), int):
        raise ValueError('Trace has no integer uptimeUs')


def presentation_metrics(events, nonce, start, target):
    ready = [e for e in events if e['name'] == 'screen.ready']
    if len(ready) != 1 or ready[0].get('nonce') != nonce or ready[0].get('minimumFrameInterval') != '1/120':
        raise ValueError('Missing or invalid presentation monitor receipt')
    marker = [e for e in events if e['name'] == 'probe.present.marker_ready']
    if len(marker) != 1 or marker[0].get('nonce') != nonce:
        raise ValueError('Missing app marker nonce receipt')
    samples = [e for e in events if e['name'] == 'probe.present.sample']
    for event in samples:
        if event.get('nonce') != nonce or event.get('phase') not in (1, 2):
            raise ValueError('Wrong presentation nonce or phase')
        timestamp = event['uptimeUs']
        if timestamp < start or timestamp < event['acquiredUptimeUs'] - 100 or timestamp > event['observedUptimeUs'] + 50000:
            raise ValueError('Presentation clock mismatch')
    if not samples or (target and not any(e['phase'] == 2 for e in samples)):
        raise ValueError('Missing pixel-verified presented frame')
    metrics = {'launchToUiPresentedMs': (min(e['uptimeUs'] for e in samples) - start) / 1000}
    images = [e['uptimeUs'] for e in samples if e['phase'] == 2]
    if images:
        metrics['launchToImagePresentedMs'] = (min(images) - start) / 1000
    return metrics


def collect(app, scenario, target, directory, clock, resources=False, timeout=20,
            capture=False, theme='dark', endpoint='framework',
            initial_config=None):
    directory.mkdir(parents=True, exist_ok=False)
    home = directory / 'home'
    config = home / 'Library/Application Support/ShenView/settings.json'
    config.parent.mkdir(parents=True)
    launch_config = {'settings': {'openRecentOnNewWindow': True,
        'themeMode': theme, 'showThumbnails': True, 'showInfoPanel': False,
        'instanceMode': 'singleProcess'}}
    if initial_config:
        launch_config['settings'].update(initial_config.get('settings', {}))
        launch_config.update({key: value for key, value in initial_config.items() if key != 'settings'})
    write_json(config, launch_config)
    marker = '--shenview-probe-run=' + uuid.uuid4().hex
    executable = app_executable(app)
    stdout = directory / 'stdout.log'
    stderr = directory / 'stderr.log'
    stdout.touch(); stderr.touch()
    env = {'HOME': str(home), 'SHENVIEW_STARTUP_TRACE': '1',
           'NSUnbufferedIO': 'YES',
           'SHENVIEW_STARTUP_IDLE_SECONDS': '1' if resources else ''}
    nonce = int(uuid.uuid4().hex[:8], 16)
    if endpoint == 'presented':
        env.update(SHENVIEW_PRESENT_TRACE='1', SHENVIEW_PRESENT_NONCE=f'{nonce:08x}', SHENVIEW_PRESENT_SCALE='2')
    command = ['/usr/bin/open', '-n', '-W', '-a', str(app),
               '--stdout', str(stdout), '--stderr', str(stderr)]
    for key, value in env.items():
        command += ['--env', key + '=' + value]
    if target:
        command.append(str(target))
    command += ['--args', '--new-window', marker]
    terminal = terminal_event(target, resources)
    if endpoint == 'presented':
        terminal = 'probe.present.sample'
    terminal_seen = None
    events, failure, pid, offset, pending = [], None, None, 0, b''
    window_state = {}
    observer = None
    screen_log = directory / 'screen.jsonl'
    screen_count = 0
    if endpoint == 'presented':
        with screen_log.open('w') as screen_out, (directory / 'screen.stderr').open('w') as screen_err:
            observer_command = [str(ROOT / 'build/startup-measurement/screen_present'), f'{nonce:08x}']
            if capture:
                observer_command += [str(directory / 'first-frame.png'), '2' if target else '1']
            observer = subprocess.Popen(observer_command, stdout=screen_out, stderr=screen_err)
        ready_deadline = time.monotonic() + 10
        while time.monotonic() < ready_deadline:
            lines = screen_log.read_text().splitlines()
            if any(json.loads(line)['name'] == 'screen.ready' for line in lines):
                break
            if observer.poll() is not None:
                raise RuntimeError('Screen observer failed: ' + screen_log.read_text())
            time.sleep(.01)
        else:
            observer.terminate()
            observer.wait(timeout=5)
            raise RuntimeError('Screen observer did not become ready')
    start = clock.now()
    with (directory / 'launcher.log').open('w') as log:
        wrapper = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                with stdout.open('rb') as stream:
                    stream.seek(offset)
                    chunk = stream.read()
                offset += len(chunk)
                pending += chunk
                while b'\n' in pending:
                    line, pending = pending.split(b'\n', 1)
                    if PREFIX.encode() not in line:
                        continue
                    event = json.loads(line.split(PREFIX.encode(), 1)[1])
                    validate_event(event, pid, clock.executable(event.get('pid', 0)), executable)
                    pid = event['pid']
                    event['collectedUptimeUs'] = clock.now()
                    event.setdefault('observedUptimeUs', event['collectedUptimeUs'])
                    events.append(event)
                    first_target = not any(e['name'] == 'probe.target' for e in events[:-1])
                    if event['name'] == 'probe.target' and first_target and event.get('path') != str(target):
                        raise ValueError('Target path does not match the launch fixture')
                    if event['name'] == 'probe.present.error':
                        raise ValueError('Presentation monitor failed: ' + str(event.get('error')))
                    if event['name'] == 'probe.error':
                        raise ValueError('Image failed: ' + str(event.get('error')))
                if endpoint == 'presented':
                    lines = screen_log.read_text().splitlines(keepends=True)
                    complete = [line for line in lines if line.endswith('\n')]
                    for line in complete[screen_count:]:
                        event = json.loads(line)
                        if event['name'] == 'screen.error':
                            raise ValueError('Screen observer failed: ' + str(event))
                        event['observerPid'] = observer.pid
                        events.append(event)
                    screen_count = len(complete)
                    if observer.poll() is not None:
                        raise RuntimeError('Screen observer exited during trial')
                    valid = [e for e in events if e['name'] == terminal and (not target or e.get('phase') == 2)]
                    if valid and terminal_seen is None:
                        terminal_seen = time.monotonic()
                    if terminal_seen is not None and time.monotonic() - terminal_seen >= .25:
                        break
                elif any(event['name'] == terminal for event in events):
                    break
                if wrapper.poll() is not None:
                    raise RuntimeError('App exited before the required frame/resource event')
                time.sleep(.01)
            else:
                failure = 'timeout: missing ' + terminal
        except Exception as error:
            failure = str(error)
        finally:
            if observer:
                observer.terminate()
                observer.wait(timeout=5)
            if pid and (resources or capture or endpoint == 'presented') and clock.executable(pid) == executable:
                helper = ROOT / 'build/startup-measurement/window_state'
                state = subprocess.run([str(helper), str(pid)], capture_output=True, text=True)
                if state.returncode == 0:
                    window_state = json.loads(state.stdout)
                    if capture and window_state.get('windows'):
                        window_id = window_state['windows'][0]['id']
                        captured = subprocess.run(['/usr/sbin/screencapture', '-x', '-l',
                            str(window_id), str(directory / 'window.png')], capture_output=True, text=True)
                        window_state['capture'] = {'exitCode': captured.returncode, 'stderr': captured.stderr}
                else:
                    window_state = {'error': state.stderr, 'exitCode': state.returncode}
            owned = owned_tree(executable, marker, clock)
            for child, path in reversed(owned):
                if clock.executable(child) != path:
                    continue
                try: os.kill(child, signal.SIGTERM)
                except ProcessLookupError: pass
            try:
                wrapper.wait(timeout=5)
            except subprocess.TimeoutExpired:
                for child, path in reversed(owned):
                    if clock.executable(child) == path:
                        try: os.kill(child, signal.SIGKILL)
                        except ProcessLookupError: pass
                wrapper.terminate()
                wrapper.wait(timeout=5)
            if owned_processes(executable, marker, clock):
                failure = 'owned application process survived cleanup'
    by_name = {event['name']: event for event in events}
    if target and endpoint == 'presented' and 'probe.target' not in by_name:
        failure = failure or 'missing target association'
    names = [terminal_event(target), 'image.decode_ready', 'viewer.index.end']
    metrics = {name + 'Ms': (by_name[name]['uptimeUs'] - start) / 1000
               for name in names if name in by_name}
    if endpoint == 'presented':
        try:
            metrics = presentation_metrics(events, nonce, start, target)
        except ValueError as error:
            failure = failure or str(error)
    resource = by_name.get(terminal, {}) if resources else {}
    for name in ('rssBytes', 'footprintBytes', 'cpuUs'):
        if name in resource:
            metrics[name] = resource[name]
    result = {'arm': 'A', 'scenario': scenario, 'success': failure is None,
        'failure': failure, 'pid': pid, 'terminal': terminal, 'launchUptimeUs': start,
        'target': str(target) if target else None, 'metrics': metrics,
        'resources': resource, 'windowState': window_state,
        'frameSemantics': 'Flutter rasterFinish'}
    if endpoint == 'presented':
        result['frameSemantics'] = 'ScreenCaptureKit desktop frame displayTime; pixel-verified run nonce and image phase'
        result['presentationSamples'] = [e for e in events if e['name'] == 'probe.present.sample']
        if capture and not any(e['name'] == 'screen.proof' and e.get('saved') for e in events):
            result.update(success=False, failure='First eligible desktop frame proof was not saved')
        result['presentationMonitor'] = by_name.get('screen.ready')
        if not window_state.get('active') or window_state.get('hidden') or not window_state.get('windows'):
            result.update(success=False, failure='Required foreground visible window was not confirmed')
    write_json(directory / 'events.json', events)
    write_json(directory / 'result.json', result)
    return result


def summarize(results):
    summary = {}
    for row in results:
        key = row['arm'] + '/' + row['scenario']
        summary.setdefault(key, []).append(row)
    output = {}
    for key, rows in sorted(summary.items()):
        passed = [row for row in rows if row['success']]
        metrics = {}
        for name in sorted({key for row in passed for key in row['metrics']}):
            values = sorted(row['metrics'][name] for row in passed if name in row['metrics'])
            metrics[name] = {'samples': len(values), 'p50': values[math.ceil(len(values)*.5)-1],
                'p95': values[math.ceil(len(values)*.95)-1], 'max': max(values)}
        output[key] = {'attempts': len(rows), 'passed': len(passed),
                       'failed': len(rows)-len(passed), 'metrics': metrics}
    return output


def prepare(output):
    import shutil
    fixtures = output / 'fixtures'
    cases = {'empty': None}
    for name, relative in FIXTURES.items():
        source = ROOT / 'apps/viewer/testdata' / relative
        if source.read_bytes()[:80].startswith(b'version https://git-lfs'):
            raise ValueError('Missing LFS fixture: ' + str(source))
        target = fixtures / name / source.name
        target.parent.mkdir(parents=True)
        shutil.copy2(source, target)
        cases[name] = target
    folder = fixtures / 'jpeg_1000'
    folder.mkdir()
    for index in range(1000):
        os.link(cases['jpeg'], folder / f'{index:04d}.jpg')
    cases['jpeg_1000'] = folder / '0500.jpg'
    return cases
