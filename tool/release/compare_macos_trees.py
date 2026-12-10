#!/usr/bin/env python3
"""Compare two directory trees including symlinks, modes and file contents."""

from __future__ import annotations

import hashlib
import json
import os
import stat
import sys
from pathlib import Path


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def manifest(root: Path) -> dict[str, dict[str, object]]:
    entries: dict[str, dict[str, object]] = {}

    def visit(path: Path) -> None:
        relative = path.relative_to(root).as_posix()
        info = path.lstat()
        if stat.S_ISLNK(info.st_mode):
            entries[relative] = {'type': 'symlink', 'target': os.readlink(path)}
            return
        if stat.S_ISDIR(info.st_mode):
            entries[relative] = {
                'type': 'dir',
                'mode': stat.S_IMODE(info.st_mode),
            }
            for child in sorted(path.iterdir(), key=lambda item: item.name):
                visit(child)
            return
        if stat.S_ISREG(info.st_mode):
            entries[relative] = {
                'type': 'file',
                'mode': stat.S_IMODE(info.st_mode),
                'size': info.st_size,
                'sha256': file_sha256(path),
            }
            return
        entries[relative] = {
            'type': 'other',
            'mode': stat.S_IMODE(info.st_mode),
        }

    if not root.is_dir():
        raise SystemExit(f'not a directory: {root}')
    for child in sorted(root.iterdir(), key=lambda item: item.name):
        visit(child)
    return entries


def main() -> int:
    if len(sys.argv) != 3:
        print(f'usage: {sys.argv[0]} <source> <destination>', file=sys.stderr)
        return 2
    source = Path(sys.argv[1])
    destination = Path(sys.argv[2])
    before = manifest(source)
    after = manifest(destination)
    only_source = sorted(set(before) - set(after))
    only_destination = sorted(set(after) - set(before))
    changed = sorted(
        relative
        for relative in set(before) & set(after)
        if before[relative] != after[relative]
    )
    identical = not only_source and not only_destination and not changed
    result = {
        'identical': identical,
        'entries': len(before),
        'source': str(source),
        'destination': str(destination),
        'onlySource': only_source[:50],
        'onlyDestination': only_destination[:50],
        'changed': changed[:50],
    }
    print(json.dumps(result, indent=2))
    return 0 if identical else 1


if __name__ == '__main__':
    raise SystemExit(main())
