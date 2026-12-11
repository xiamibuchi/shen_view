#!/usr/bin/env python3
"""Interleave frozen ShenView product variants using the desktop-frame endpoint."""
import argparse
import json
from pathlib import Path
import platform
import subprocess

from startup_measurement import (ROOT, Clock, app_executable, collect, digest,
                                 prepare, source_snapshot, summarize, write_json)


def variant_order(labels, iteration, warmups):
    rotation = (iteration + warmups) % len(labels)
    order = labels[rotation:] + labels[:rotation]
    if len(order) > 2 and iteration % 2:
        order.reverse()
    return order


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--variant', action='append', required=True, help='label=/absolute/path/App.app')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--rounds', type=int, default=30)
    parser.add_argument('--warmups', type=int, default=3)
    parser.add_argument('--scenarios', nargs='+', choices=['empty', 'jpeg', 'heic', 'raw', 'jpeg_1000'],
                        default=['empty', 'jpeg', 'heic', 'raw', 'jpeg_1000'])
    parser.add_argument('--capture', action='store_true', help='Save first-frame proof; use only in separate visual runs')
    args = parser.parse_args()
    variants = {label: Path(path).resolve() for label, path in (item.split('=', 1) for item in args.variant)}
    if args.rounds < 1 or args.warmups < 0 or len(variants) != len(args.variant):
        parser.error('Require unique variants, positive rounds, nonnegative warmups')
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    cases = prepare(output)
    write_json(output / 'metadata.json', {
        'variants': {label: {'app': str(app), 'binarySha256': digest(app_executable(app))}
                     for label, app in variants.items()},
        'system': platform.platform(),
        'commit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip(),
        'rounds': args.rounds, 'warmups': args.warmups, 'scenarios': args.scenarios,
        'capture': args.capture,
        'screenObserverSha256': digest(ROOT / 'build/startup-measurement/screen_present'),
        'fixtures': {name: digest(cases[name]) for name in args.scenarios if cases[name]},
    })
    source_snapshot(output)
    clock = Clock()
    rows = []
    for iteration in range(-args.warmups, args.rounds):
        for scenario in args.scenarios:
            order = variant_order(list(variants), iteration, args.warmups)
            for label in order:
                trial = ('warmup' if iteration < 0 else 'run') + f'-{iteration + args.warmups:03d}-{scenario}-{label}'
                row = collect(variants[label], scenario, cases[scenario], output / 'runs' / trial,
                              clock, endpoint='presented', timeout=30, capture=args.capture)
                row['arm'] = label
                events = json.loads((output / 'runs' / trial / 'events.json').read_text())
                for event in events:
                    if event['name'] in ('viewer.navigation_ready', 'raw.helper.begin', 'raw.helper.end', 'raw.transfer_encoded'):
                        row['metrics'][event['name'] + 'Ms'] = (event['uptimeUs'] - row['launchUptimeUs']) / 1000
                write_json(output / 'runs' / trial / 'result.json', row)
                if iteration >= 0:
                    rows.append(row)
                    write_json(output / 'results.json', rows)
                    write_json(output / 'summary.json', summarize(rows))
                print(json.dumps({'trial': trial, 'success': row['success'], 'failure': row['failure']}), flush=True)
    if any(not row['success'] for row in rows):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
