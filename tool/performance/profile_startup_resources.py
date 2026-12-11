#!/usr/bin/env python3
"""Separate, intrusive RSS sampling of isolated product launches; not a timing run."""
import argparse
import json
from pathlib import Path
import subprocess
import threading
import time

from startup_measurement import Clock, app_executable, collect, digest, prepare, source_snapshot, write_json
from compare_startup_variants import variant_order


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--variant', action='append', required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--rounds', type=int, default=3)
    parser.add_argument('--scenarios', nargs='+', choices=['empty', 'jpeg', 'raw', 'jpeg_1000'],
                        default=['empty', 'jpeg', 'raw', 'jpeg_1000'])
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    cases = prepare(output)
    variants = {label: Path(app).resolve() for label, app in (value.split('=', 1) for value in args.variant)}
    write_json(output / 'metadata.json', {
        'variants': {label: {'app': str(app), 'binarySha256': digest(app_executable(app))}
                     for label, app in variants.items()},
        'rounds': args.rounds, 'pollDelaySeconds': .02,
        'scenarios': args.scenarios,
        'stopAt': 'idle.begin, five seconds after the first frame timing receipt',
    })
    source_snapshot(output)
    clock = Clock()
    results = []
    for iteration in range(args.rounds):
        for scenario in args.scenarios:
            for label in variant_order(list(variants), iteration, 0):
                app = variants[label]
                directory = output / f'{iteration}-{scenario}-{label}'
                samples = []
                stop = threading.Event()
                executable = app_executable(app)

                def observe():
                    root_pid = None
                    while not stop.is_set():
                        stdout = directory / 'stdout.log'
                        if root_pid is None and stdout.exists():
                            for line in stdout.read_text(errors='replace').splitlines():
                                if 'SHENVIEW_TRACE ' in line:
                                    try:
                                        candidate = json.loads(line.split('SHENVIEW_TRACE ', 1)[1])['pid']
                                        if clock.executable(candidate) == executable:
                                            root_pid = candidate
                                            break
                                    except (ValueError, KeyError):
                                        pass
                        if root_pid:
                            listing = subprocess.check_output(['/bin/ps', '-axo', 'pid=,ppid=,rss='], text=True)
                            processes = [tuple(map(int, line.split())) for line in listing.splitlines() if line.strip()]
                            owned = {root_pid}
                            changed = True
                            while changed:
                                changed = False
                                for pid, parent, _ in processes:
                                    if parent in owned and pid not in owned:
                                        path = clock.executable(pid)
                                        if path and str(path).startswith(str(app / 'Contents') + '/'):
                                            owned.add(pid)
                                            changed = True
                            values = {pid: rss * 1024 for pid, _, rss in processes if pid in owned}
                            if values and clock.executable(root_pid) == executable:
                                samples.append({'uptimeUs': clock.now(), 'mainRssBytes': values.get(root_pid, 0),
                                                'aggregateRssBytes': sum(values.values()), 'processes': values})
                        stop.wait(.02)

                worker = threading.Thread(target=observe)
                worker.start()
                try:
                    row = collect(app, scenario, cases[scenario], directory, clock, resources=True, timeout=30)
                finally:
                    stop.set()
                    worker.join()
                write_json(directory / 'rss-samples.json', samples)
                window = row['windowState']
                active = window.get('active') and not window.get('hidden') and bool(window.get('windows'))
                result = {'variant': label, 'scenario': scenario, 'iteration': iteration,
                          'success': row['success'] and bool(active) and bool(samples),
                          'failure': row['failure'] or (None if active and samples else 'Missing foreground window or RSS samples'),
                          'windowState': window, 'samples': len(samples),
                          'sampledPeakAggregateRssBytes': max((s['aggregateRssBytes'] for s in samples), default=None),
                          'sampledPeakMainRssBytes': max((s['mainRssBytes'] for s in samples), default=None)}
                results.append(result)
                write_json(output / 'results.json', results)
                print(json.dumps(result), flush=True)
    if any(not row['success'] for row in results):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
