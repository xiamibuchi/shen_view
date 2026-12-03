#!/usr/bin/env python3
"""Identify and verify reusable macOS native outputs; CMake trees stay local."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import stat
import subprocess

ROOT = Path(__file__).resolve().parents[2]
COMMON = ["tool/build/macos_native_cache.py", "tool/paths.sh"]
COMPONENTS = {
    "hdr": {
        "root": "build/hdr-codecs", "source": "native/hdr_codecs",
        "inputs": ["native/hdr_codecs/CMakeLists.txt", "third_party/cmake",
                   "third_party/dependencies.lock.json", "third_party/native-sdk",
                   "tool/build/build_hdr_codecs_macos.sh"],
        "directories": ["bin", "licenses"],
        "required": ["bin/viewer_raw", "bin/viewer_gainmap", "bin/viewer_heif_gainmap",
                     "bin/viewer_avif_animation", "licenses/hdr/LibRaw-LICENSE.CDDL",
                     "licenses/hdr/libavif-LICENSE", "licenses/hdr/libaom-LICENSE",
                     "licenses/hdr/libultrahdr-LICENSE", "licenses/hdr/lcms2-LICENSE",
                     "licenses/hdr/libjpeg-turbo-LICENSE.md"],
    },
    "archive": {
        "root": "build/archive-helper", "source": "native/archive_helper",
        "inputs": ["native/archive_helper/CMakeLists.txt", "third_party/cmake",
                   "third_party/dependencies.lock.json", "tool/build/build_archive_helper.sh"],
        "directories": ["bin", "licenses"],
        "required": ["bin/viewer_archive", "bin/7z.so", "licenses/7zip/License.txt",
                     "licenses/7zip/unRarLicense.txt", "licenses/7zip/LGPL-2.1.txt"],
    },
    "ffmpeg": {
        "root": "build/ffmpeg/macos", "source": "third_party/ffmpeg",
        "inputs": ["third_party/ffmpeg", "tool/build/build_ffmpeg_macos.sh"],
        "directories": ["install"],
        "required": ["install/bin/ffmpeg", "install/bin/ffprobe",
                     "install/lib/libavcodec.dylib", "install/lib/libavfilter.dylib",
                     "install/lib/libavformat.dylib", "install/lib/libavutil.dylib"],
    },
}


def digest(value):
    return hashlib.sha256(value).hexdigest()


def command(*args):
    return subprocess.check_output(args, text=True).strip()


def toolchain():
    architecture = os.environ.get("ARCHS", platform.machine()).strip()
    if architecture != "arm64" or platform.machine() != "arm64":
        raise RuntimeError("macOS native caches require an arm64 host and target")
    return {
        "architecture": architecture,
        "workspace": str(ROOT),
        "deployment": os.environ.get("MACOSX_DEPLOYMENT_TARGET", "15.0"),
        "xcode": command("xcodebuild", "-version"),
        "sdk": command("xcrun", "--show-sdk-version"),
        "compiler": command("xcrun", "clang", "--version"),
        "cmake": command("cmake", "--version"),
        "brew": sorted(command("brew", "list", "--versions").splitlines()),
        "flags": {name: os.environ.get(name, "")
                  for name in ("CC", "CXX", "CFLAGS", "CXXFLAGS", "CPPFLAGS", "LDFLAGS")},
    }


def input_records(root, inputs):
    records = {}
    for name in inputs:
        path = root / name
        files = sorted(p for p in path.rglob("*") if p.is_file()) if path.is_dir() else [path]
        for file in files:
            records[file.relative_to(root).as_posix()] = digest(file.read_bytes())
    return records


def identity(root, component, environment):
    spec = COMPONENTS[component]
    dependencies = input_records(root, [*COMMON, *spec["inputs"]])
    context = digest(json.dumps([environment, dependencies], sort_keys=True).encode())
    sources = input_records(root, [spec["source"]])
    key = digest(json.dumps([context, sources], sort_keys=True).encode())
    return key, context


def output_records(root, spec):
    records = {}
    for directory in spec["directories"]:
        path = root / directory
        if not path.is_dir() or path.is_symlink():
            raise ValueError(f"Missing native output directory: {path}")
        for file in sorted(path.rglob("*")):
            if file.is_symlink():
                target = file.resolve(strict=True)
                if not target.is_file() or not target.is_relative_to(root.resolve()):
                    raise ValueError(f"Native output symlink escapes its component: {file}")
                record = {"link": os.readlink(file)}
            elif file.is_file():
                record = {"sha256": digest(file.read_bytes()),
                          "executable": stat.S_IMODE(file.stat().st_mode) & 0o111}
            else:
                continue
            records[file.relative_to(root).as_posix()] = record
    if not records or not all(name in records for name in spec["required"]):
        raise ValueError("Native cache is missing required binaries or licenses")
    return records


def verified(root, spec, key):
    try:
        manifest = json.loads((root / "native-cache.json").read_text())
        return (manifest["schema"] == 1 and manifest["key"] == key and
                manifest["files"] == output_records(root, spec))
    except (OSError, ValueError, KeyError, TypeError):
        return False


def save(root, spec, key, context):
    records = output_records(root, spec)
    manifest = {"schema": 1, "key": key, "files": records}
    (root / "native-cache.json").write_text(json.dumps(manifest, sort_keys=True, indent=2) + "\n")
    (root / "native-build.json").write_text(json.dumps({"context": context}) + "\n")


def prepare(root, spec, context):
    try:
        previous = json.loads((root / "native-build.json").read_text())["context"]
        previous_key = json.loads((root / "native-cache.json").read_text())["key"]
    except (OSError, ValueError, KeyError, TypeError):
        previous, previous_key = None, None
    if root.exists() and (previous != context or not (root / "CMakeCache.txt").exists() or
                          not verified(root, spec, previous_key)):
        if root.is_symlink() or not root.resolve().is_relative_to((ROOT / "build").resolve()):
            raise ValueError(f"Invalid native build cleanup path: {root}")
        shutil.rmtree(root)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("keys", "check", "save", "prepare", "verify"))
    parser.add_argument("component", choices=COMPONENTS, nargs="?")
    args = parser.parse_args()
    if args.action in ("check", "save", "prepare") and not args.component:
        parser.error("component is required")
    environment = toolchain()
    if args.action == "keys":
        lines = []
        for component in COMPONENTS:
            key, _ = identity(ROOT, component, environment)
            lines.append(f"{component}=macos-arm64-{component}-v1-{key}\n")
        compiler_key = digest(json.dumps(environment, sort_keys=True).encode())
        lines.append(f"compiler=macos-arm64-ccache-v1-{compiler_key}\n")
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            output.writelines(lines)
        print("".join(lines), end="")
        return
    for component in [args.component] if args.component else COMPONENTS:
        spec = COMPONENTS[component]
        root = ROOT / spec["root"]
        key, context = identity(ROOT, component, environment)
        if args.action in ("check", "verify"):
            if not verified(root, spec, key):
                if args.action == "check":
                    raise SystemExit(1)
                raise RuntimeError(f"Invalid macOS native cache: {component}")
            print(f"{component} native outputs verified; compilation not needed")
        elif args.action == "save":
            save(root, spec, key, context)
        else:
            prepare(root, spec, context)


if __name__ == "__main__":
    main()
