#!/usr/bin/env python3
"""Select tests that directly depend on files changed by a pull request."""

import argparse
import json
from pathlib import Path
import subprocess
import sys

from flutter_tests import inventory

ROOT = Path(__file__).resolve().parents[2]
VIEWER = ROOT / 'apps/viewer'
DESKTOP_TAGS = {'native', 'platform'}

DOMAIN_TESTS = (
    (('native/hdr_codecs/', 'tool/build/build_hdr_codecs'),
     ('hdr', 'raw', 'gainmap', 'avif', 'photo_')),
    (('native/archive_helper/', 'tool/build/build_archive_helper'),
     ('archive', 'comic')),
    (('native/svg_codec/',), ('svg',)),
    (('native/hdr_video/', 'tool/check/hdr_video_smoke.cjs'), ('hdr_video',)),
    (('third_party/ffmpeg/', 'tool/build/build_ffmpeg'), ('photo_media', 'hdr_video', 'ffmpeg')),
)


def changed_files(base, head):
    result = subprocess.run(
        ['git', 'diff', '--name-only', '--no-renames', base, head],
        cwd=ROOT,
        check=True,
        text=True,
        capture_output=True,
    )
    return [line for line in result.stdout.splitlines() if line]


def platform_matches(tags, platform):
    if not tags & DESKTOP_TAGS:
        return False
    return 'windows' not in tags or platform == 'windows'


def integration_matches(path, platform):
    name = Path(path).name
    if name.startswith('macos_'):
        return platform == 'macos'
    if 'windows' in name:
        return platform == 'windows'
    return True


def select_affected(changed, platform, root=ROOT):
    viewer = (root / 'apps/viewer').resolve()
    suites = inventory(viewer / 'test')
    candidates = {}
    for absolute, tags in suites.items():
        if platform_matches(tags, platform):
            candidates['test/' + absolute.relative_to(viewer / 'test').as_posix()] = (
                absolute.read_text(encoding='utf-8')
            )

    selected = set()
    markers = []
    for file in changed:
        if file.startswith('apps/viewer/test/support/'):
            markers.append(file.removeprefix('apps/viewer/test/'))
            markers.append(Path(file).name)
        elif file.startswith('apps/viewer/test/'):
            rel = file.removeprefix('apps/viewer/')
            if rel in candidates:
                selected.add(rel)
        elif file.startswith('apps/viewer/lib/'):
            markers.append('package:shen_view/' + file.removeprefix('apps/viewer/lib/'))
        elif file.startswith('apps/viewer/testdata/'):
            markers.append(file.removeprefix('apps/viewer/testdata/'))
            markers.append(Path(file).name)

        for prefixes, keywords in DOMAIN_TESTS:
            matched = [keyword for keyword in keywords if keyword in file]
            if file.startswith(prefixes) and matched:
                for rel in candidates:
                    if any(keyword in Path(rel).name for keyword in matched):
                        selected.add(rel)

    if markers:
        for rel, source in candidates.items():
            if any(marker in source for marker in markers):
                selected.add(rel)

    integration = [
        file.removeprefix('apps/viewer/')
        for file in changed
        if file.startswith('apps/viewer/integration_test/')
        and file.endswith('_test.dart')
        and integration_matches(file, platform)
    ]

    native_queue = any(file.startswith('native/tests/') for file in changed)
    hdr_video = any(file.startswith('native/hdr_video/') for file in changed)
    package_smoke = platform == 'windows' and any(
        file.startswith('packaging/windows/')
        or file.startswith('apps/viewer/windows/runner/')
        or file.startswith('tool/release/package_windows')
        for file in changed
    )
    return {
        'platform': platform,
        'flutter_tests': sorted(selected),
        'integration_tests': sorted(set(integration)),
        'native_queue': native_queue,
        'hdr_video': hdr_video,
        'package_smoke': package_smoke,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base', required=True)
    parser.add_argument('--head', default='HEAD')
    parser.add_argument('--platform', required=True, choices=('macos', 'windows'))
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    plan = select_affected(changed_files(args.base, args.head), args.platform)
    text = json.dumps(plan, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(text, encoding='utf-8')
    sys.stdout.write(text)


if __name__ == '__main__':
    main()
