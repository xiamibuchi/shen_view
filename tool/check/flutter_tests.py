#!/usr/bin/env python3
"""Run the shared or desktop test set and retain a machine-readable result."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
VIEWER = ROOT / 'apps/viewer'
TAGS = {'native', 'platform', 'windows'}


def inventory(directory):
    result = {}
    for file in sorted(directory.rglob('*_test.dart')):
        source = file.read_text(encoding='utf-8')
        annotation = re.search(r'@Tags\(\[([^]]*)\]\)', source)
        if '@Tags' in source and annotation is None:
            raise ValueError(f'Use a literal library @Tags list: {file}')
        tags = set(re.findall(r"'([^']+)'", annotation[1])) if annotation else set()
        if tags - TAGS or {'native', 'platform'} <= tags:
            raise ValueError(f'Invalid test group: {file}: {sorted(tags)}')
        if 'windows' in tags and not tags & {'native', 'platform'}:
            raise ValueError(f'Windows test needs a native/platform group: {file}')
        # Optional codecs must not disappear as skips in the dependency-free job.
        if re.search(r'\bmarkTestSkipped\s*\(|CodecProcess\.locate\(|await rasterizeSvg\(', source):
            if 'native' not in tags:
                raise ValueError(f'Test with optional native dependencies needs the native group: {file}')
        if re.search(r'\bskip\s*:', source) and not tags & {'native', 'platform'}:
            raise ValueError(f'Conditional test needs a native/platform group: {file}')
        # Even ZIP/TAR sessions use the native archive helper, including calls
        # through ViewerController. Constructing fixture bytes alone is portable.
        encoded_archive = re.search(r'\b(?:ZipEncoder|TarEncoder)\(', source)
        archive_backend = re.search(r'\bArchiveService\(|\.openArchive(?:Entry)?\(', source)
        if encoded_archive and archive_backend and 'native' not in tags:
            raise ValueError(f'Real archive sessions need the native group: {file}')
        result[file.resolve()] = tags
    if not result:
        raise ValueError('No test suites found')
    return result


def select_suites(suites, group, system):
    selected = []
    for file, tags in suites.items():
        desktop = bool(tags & {'native', 'platform'})
        if (group == 'common' and desktop) or (group == 'platform' and not desktop):
            continue
        if 'windows' in tags and system != 'win32':
            continue
        selected.append(file)
    if not selected:
        raise ValueError(f'No suites selected for {group} on {system}')
    return selected


def select_files(suites, files, viewer):
    selected = []
    for name in files:
        path = Path(name)
        absolute = (path if path.is_absolute() else viewer / path).resolve()
        if absolute not in suites:
            raise ValueError(f'Unknown test file: {name}')
        selected.append(absolute)
    if not selected:
        raise ValueError('No test files selected')
    return selected


def summarize(report, suites, group, require_native):
    suite_paths, tests, outcomes, messages = {}, {}, {}, {}
    completed = False
    errors = []
    for line in report.read_text(encoding='utf-8').splitlines():
        event = json.loads(line)
        if event['type'] == 'suite':
            suite = event['suite']
            suite_paths[suite['id']] = Path(suite['path']).resolve()
        elif event['type'] == 'testStart':
            test = event['test']
            if test['groupIDs']:
                tests[test['id']] = test
        elif event['type'] == 'testDone':
            outcomes[event['testID']] = event
        elif event['type'] == 'error':
            messages.setdefault(event['testID'], []).append(
                f'{event["error"]}\n{event.get("stackTrace", "")}'.strip())
        elif event['type'] == 'done':
            completed = event['success'] is True
    counts = {'passed': 0, 'failed': 0, 'skipped': 0}
    skipped = []
    failed = []
    covered = set()
    for identifier, test in tests.items():
        file = suite_paths[test['suiteID']]
        if file not in suites:
            errors.append(f'Unexpected suite in report: {file}')
        outcome = outcomes.get(identifier)
        if outcome is None:
            errors.append(f'Test did not finish: {test["name"]}')
            continue
        if outcome.get('hidden', False):
            continue
        covered.add(file)
        if outcome['skipped']:
            counts['skipped'] += 1
            skipped.append({'file': str(file), 'name': test['name']})
            if group == 'common' or (require_native and 'native' in suites.get(file, set())):
                errors.append(f'Required test skipped: {file.name}: {test["name"]}')
        elif outcome['result'] == 'success':
            counts['passed'] += 1
        else:
            counts['failed'] += 1
            failed.append({'file': str(file), 'name': test['name'],
                           'message': '\n'.join(messages.get(identifier, []))[:8000]})
    for file in suites.keys() - covered:
        errors.append(f'No test cases reported for selected suite: {file}')
    if not completed or not counts['passed'] or counts['failed']:
        errors.append('Test run did not complete successfully')
    return {'group': group, **counts, 'failedTests': failed, 'skippedTests': skipped, 'errors': errors}


def annotation(message, file=None):
    def escape(value):
        return value.replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A')

    location = ''
    if file is not None:
        location = ' file=' + escape(Path(file).as_posix()).replace(':', '%3A').replace(',', '%2C')
    return f'::error{location}::{escape(message)}'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--group', choices=('all', 'common', 'platform'), default='all')
    parser.add_argument('--files', nargs='+', metavar='PATH')
    parser.add_argument('--flutter', default='flutter')
    parser.add_argument('--report', type=Path)
    parser.add_argument('--inventory', action='store_true')
    parser.add_argument('--require-native', action='store_true')
    args = parser.parse_args()
    suites = inventory(VIEWER / 'test')
    group = 'files' if args.files else args.group
    selected = (
        select_files(suites, args.files, VIEWER)
        if args.files
        else select_suites(suites, group, sys.platform)
    )
    print(json.dumps({'group': group, 'suites': [str(p.relative_to(VIEWER)) for p in selected]}, indent=2), flush=True)
    if args.inventory:
        return 0
    flutter = shutil.which(args.flutter)
    if flutter is None:
        raise ValueError(f'Flutter not found: {args.flutter}')
    report = (args.report or ROOT / f'artifacts/ci/flutter-{group}.jsonl').resolve()
    report.parent.mkdir(parents=True, exist_ok=True)
    report.unlink(missing_ok=True)
    report.with_suffix('.summary.json').unlink(missing_ok=True)
    command = [flutter, 'test', '--no-pub', '--reporter', 'expanded',
               '--file-reporter', f'json:{report}',
               *[str(p.relative_to(VIEWER)) for p in selected]]
    result = subprocess.run(command, cwd=VIEWER, check=False)
    if not report.is_file():
        raise ValueError(f'Flutter produced no test report: {report}')
    summary = summarize(report, {p: suites[p] for p in selected}, group, args.require_native)
    report.with_suffix('.summary.json').write_text(json.dumps(summary, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(summary, indent=2))
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        for failure in summary['failedTests'][:10]:
            print(annotation(f'{failure["name"]}\n{failure["message"]}', failure['file']))
        for error in summary['errors'][:10]:
            print(annotation(error))
    return result.returncode or int(bool(summary['errors']))


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (ValueError, OSError) as error:
        sys.exit(str(error))
