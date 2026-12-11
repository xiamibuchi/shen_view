#!/usr/bin/env python3
"""Copy macOS codec workers and their Mach-O dependency closure into an app."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import tempfile


def run(*command):
    return subprocess.check_output(command, text=True).strip()


def dependencies(binary):
    lines = run("otool", "-L", str(binary)).splitlines()[1:]
    return [line.strip().split(" (", 1)[0] for line in lines]


def architectures(binary):
    return set(run("lipo", "-archs", str(binary)).split())


def minimum_os(binary):
    output = run("vtool", "-show-build", str(binary))
    match = re.search(r"\bminos (\d+\.\d+)", output)
    if not match:
        raise RuntimeError(f"Cannot read macOS minimum version: {binary}")
    return tuple(map(int, match.group(1).split(".")))


def source_for(dependency, original):
    if dependency.startswith("@loader_path/"):
        path = original.parent / dependency.removeprefix("@loader_path/")
    elif dependency.startswith("@rpath/"):
        name = dependency.removeprefix("@rpath/")
        candidates = [original.parent / name,
                      Path("/opt/homebrew/lib") / name,
                      Path("/usr/local/lib") / name]
        path = next((candidate for candidate in candidates if candidate.exists()), None)
        if path is None:
            raise RuntimeError(f"Cannot resolve {dependency} used by {original}")
    elif dependency.startswith("/"):
        path = Path(dependency)
    else:
        raise RuntimeError(f"Unsupported dependency {dependency} used by {original}")
    if not path.is_file():
        raise RuntimeError(f"Missing dependency {dependency} used by {original}")
    return path


def copy_notices(app, source, imagemagick, hdr, moltenvk):
    notices = app / "Contents/Resources/codecs/licenses"
    shutil.copytree(hdr / "licenses/hdr", notices / "hdr", dirs_exist_ok=True)
    vulkan = notices / "vulkan"
    vulkan.mkdir(parents=True, exist_ok=True)
    shutil.copy2(moltenvk / "LICENSE", vulkan / "MoltenVK-LICENSE")
    (vulkan / "SOURCES.txt").write_text("MoltenVK: https://github.com/KhronosGroup/MoltenVK\n")
    ffmpeg = notices / "ffmpeg"
    ffmpeg.mkdir(parents=True, exist_ok=True)
    for pattern in ("COPYING*", "LICENSE.md"):
        for file in source.glob(pattern):
            shutil.copy2(file, ffmpeg / file.name)
    recipe = ffmpeg / "build-recipe"
    recipe.mkdir(exist_ok=True)
    lock = Path(__file__).resolve().parents[2] / "third_party/ffmpeg/source.lock.json"
    shutil.copy2(lock, recipe / "source.lock.json")
    shutil.copy2(Path(__file__).resolve().parents[2] / "third_party/ffmpeg/profile.sh",
                 recipe / "profile.sh")
    (ffmpeg / "SOURCES.txt").write_text(
        "FFmpeg 9.0.2 built from the source and playback profile in build-recipe/.\n"
        "Dynamically linked dependencies are listed in manifest.json beside the workers.\n"
        "They were supplied by the build host and redistributed with the app.\n")
    magick = notices / "imagemagick"
    magick.mkdir(parents=True, exist_ok=True)
    shutil.copy2(imagemagick / "LICENSE", magick / "LICENSE")
    (magick / "SOURCES.txt").write_text(
        "ImageMagick runtime and coder modules: https://imagemagick.org/\n"
        "Dynamically linked dependencies are listed in the codec manifest.\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--ffmpeg", type=Path, required=True)
    parser.add_argument("--imagemagick", type=Path, required=True)
    parser.add_argument("--hdr", type=Path, required=True)
    parser.add_argument("--moltenvk", type=Path, required=True)
    parser.add_argument("--archs", nargs="+", required=True)
    parser.add_argument("--min-os", required=True)
    parser.add_argument("--sign", default="-")
    args = parser.parse_args()

    app = args.app.resolve()
    ffmpeg = args.ffmpeg.resolve()
    imagemagick = args.imagemagick.resolve()
    hdr = args.hdr.resolve()
    moltenvk = args.moltenvk.resolve()
    root = app / "Contents/MacOS/codecs"
    libraries = root / "lib"
    resources = app / "Contents/Resources/codecs"
    for binary in (ffmpeg / "install/bin/ffmpeg", ffmpeg / "install/bin/ffprobe",
                   imagemagick / "bin/magick"):
        missing = set(args.archs) - architectures(binary)
        if missing:
            raise RuntimeError(f"{binary} has no {', '.join(sorted(missing))} slice")
        if minimum_os(binary) > tuple(map(int, args.min_os.split(".")[:2])):
            raise RuntimeError(f"{binary} requires macOS {minimum_os(binary)} "
                               f"but the app targets {args.min_os}")
    for managed in (root / "ffmpeg", root / "imagemagick", libraries,
                    resources / "imagemagick", resources / "vulkan"):
        if managed.exists():
            shutil.rmtree(managed)
    libraries.mkdir(parents=True, exist_ok=True)
    pending = []
    visited = set()
    copied = {}
    manifest = []

    def schedule(source, target):
        source = source.resolve()
        if target in visited:
            return
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.exists() or target.is_symlink():
            target.unlink()
        shutil.copy2(source, target)
        pending.append((source, target))
        visited.add(target)

    schedule(ffmpeg / "install/bin/ffmpeg", root / "ffmpeg/ffmpeg")
    schedule(ffmpeg / "install/bin/ffprobe", root / "ffmpeg/ffprobe")
    schedule(imagemagick / "bin/magick", root / "imagemagick/magick")
    schedule(moltenvk / "lib/libMoltenVK.dylib", libraries / "libMoltenVK.dylib")
    driver = resources / "vulkan/icd.d/MoltenVK_icd.json"
    driver.parent.mkdir(parents=True, exist_ok=True)
    icd = json.loads((moltenvk / "etc/vulkan/icd.d/MoltenVK_icd.json").read_text())
    icd["ICD"]["library_path"] = os.path.relpath(libraries / "libMoltenVK.dylib", driver.parent)
    driver.write_text(json.dumps(icd, indent=2) + "\n")
    for helper in ("viewer_avif_animation", "viewer_raw", "viewer_gainmap",
                   "viewer_heif_gainmap"):
        schedule(hdr / "bin" / helper, root / helper)
    modules = imagemagick / "lib/ImageMagick/modules-Q16HDRI"
    required_coders = (
        "bmp", "dds", "dng", "exr", "gif", "hdr", "heic", "icon", "info",
        "jpeg", "jxl", "png", "psd", "rgb", "svg", "tiff", "webp",
    )
    for category in ("coders",):
        module_resources = resources / "imagemagick/modules" / category
        module_resources.mkdir(parents=True, exist_ok=True)
        for name in required_coders:
            module = modules / category / (name + ".so")
            if not module.is_file():
                raise RuntimeError(f"Missing ImageMagick coder: {module}")
            target = root / "imagemagick/modules" / category / module.name
            schedule(module, target)
            (module_resources / (module.stem + ".la")).write_text(
                f"dlname='{module.name}'\n"
                f"library_names='{module.name}'\n"
                "old_library=''\n"
                "dependency_libs=''\n"
                "installed=yes\n"
                "libdir=''\n"
            )
            link = module_resources / module.name
            if link.is_symlink():
                link.unlink()
            link.symlink_to(os.path.relpath(target, module_resources))

    config = imagemagick / "etc/ImageMagick-7"
    if not config.is_dir():
        raise RuntimeError(f"ImageMagick configuration missing: {config}")
    shutil.copytree(config, resources / "imagemagick", dirs_exist_ok=True,
                    ignore=shutil.ignore_patterns("*.la"))

    while pending:
        original, target = pending.pop(0)
        missing = set(args.archs) - architectures(original)
        if missing:
            raise RuntimeError(f"{original} has no {', '.join(sorted(missing))} slice")
        if minimum_os(original) > tuple(map(int, args.min_os.split(".")[:2])):
            raise RuntimeError(f"{original} requires macOS {minimum_os(original)} "
                               f"but the app targets {args.min_os}")
        for dependency in dependencies(original):
            if dependency.startswith(("/usr/lib/", "/System/Library/")):
                continue
            if dependency == str(original) or Path(dependency).name == target.name and \
                    target.suffix == ".dylib":
                continue
            resolved = source_for(dependency, original)
            name = Path(dependency).name
            bundled = libraries / name
            digest = hashlib.sha256(resolved.read_bytes()).hexdigest()
            if name in copied and copied[name] != digest:
                raise RuntimeError(f"Conflicting dylib name: {name}")
            copied[name] = digest
            schedule(resolved, bundled)
            relative = os.path.relpath(bundled, target.parent)
            subprocess.run(["install_name_tool", "-change", dependency,
                            "@loader_path/" + relative, str(target)], check=True)
        if target.suffix == ".dylib":
            subprocess.run(["install_name_tool", "-id",
                            "@loader_path/" + target.name, str(target)], check=True)
        subprocess.run(["codesign", "--force", "--sign", args.sign, str(target)],
                       check=True, stdout=subprocess.DEVNULL)
        manifest.append({"path": str(target.relative_to(root)),
                         "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
                         "archs": sorted(architectures(target)),
                         "minimumMacOS": ".".join(map(str, minimum_os(target)))})

    source = ffmpeg / "source/ffmpeg-9.0.2"
    copy_notices(app, source, imagemagick, hdr, moltenvk)
    (resources / "manifest.json").write_text(json.dumps({"files": sorted(manifest,
        key=lambda entry: entry["path"])}, ensure_ascii=False, indent=2) + "\n")
    for entry in manifest:
        binary = root / entry["path"]
        for dependency in dependencies(binary):
            if dependency.startswith(("/opt/homebrew/", "/usr/local/")):
                raise RuntimeError(f"Host dependency remains in {binary}: {dependency}")
        subprocess.run(["codesign", "--verify", str(binary)], check=True,
                       stdout=subprocess.DEVNULL)

    sample = Path(__file__).resolve().parents[2] / "apps/viewer/testdata/formats/format_static.jpg"
    environment = {**os.environ, "PATH": "/usr/bin:/bin",
                   "MAGICK_CONFIGURE_PATH": str(resources / "imagemagick"),
                   "MAGICK_CODER_MODULE_PATH": str(resources / "imagemagick/modules/coders"),
                   "MAGICK_FILTER_MODULE_PATH": str(resources / "imagemagick/modules/filters")}
    for variable in ("DYLD_LIBRARY_PATH", "DYLD_FALLBACK_LIBRARY_PATH", "MAGICK_HOME"):
        environment.pop(variable, None)
    for variable in list(environment):
        if variable.startswith("VK_"):
            environment.pop(variable)
    environment["VK_DRIVER_FILES"] = str(driver)
    with tempfile.TemporaryDirectory() as smoke_directory:
        decoded = subprocess.run([str(root / "imagemagick/magick"), str(sample),
                                  "-depth", "8", "png32:-"], cwd=smoke_directory,
                                 env=environment, check=True, capture_output=True)
    if not decoded.stdout.startswith(b"\x89PNG\r\n\x1a\n"):
        raise RuntimeError("Bundled ImageMagick did not decode JPEG to PNG")
    fixtures = sample.parent
    with tempfile.TemporaryDirectory() as smoke_directory:
        decoded = subprocess.run([str(root / "imagemagick/magick"),
                                  str(fixtures / "format_static.jxl"),
                                  "-resize", "64x64", "-depth", "8", "png32:-"],
                                 cwd=smoke_directory, env=environment, check=True,
                                 capture_output=True)
        if not decoded.stdout.startswith(b"\x89PNG\r\n\x1a\n"):
            raise RuntimeError("Bundled ImageMagick did not decode JPEG XL")
        for helper, arguments, header in (
            ("viewer_raw", ["decode", str(fixtures / "raw_bayer_no_preview.dng"),
                            "64", "64"], b"FVRAW16 "),
            ("viewer_gainmap", ["decode", str(fixtures / "hdr_gain_map.jpg")],
             b"FVGAIN32 "),
            ("viewer_gainmap", ["decode", str(fixtures / "hdr_gain_map.avif")],
             b"FVGAIN32 "),
            ("viewer_heif_gainmap", ["decode", str(fixtures / "hdr_gain_map.heic")],
             b"FVGAIN32 "),
        ):
            decoded = subprocess.run([str(root / helper), *arguments],
                                     cwd=smoke_directory, env=environment, check=True,
                                     capture_output=True, timeout=60)
            if not decoded.stdout.startswith(header):
                raise RuntimeError(f"Bundled {helper} did not decode {arguments[1]}")
    hdr_sample = Path(__file__).resolve().parents[2] / "apps/viewer/testdata/formats/hdr_gradient.exr"
    with tempfile.TemporaryDirectory() as smoke_directory:
        floated = subprocess.run([str(root / "imagemagick/magick"), str(hdr_sample),
                                  "-format", "FVHDR32 %w %h\n", "-write", "info:-",
                                  "-define", "quantum:format=floating-point",
                                  "-depth", "32", "-endian", "LSB", "rgba:-"],
                                 cwd=smoke_directory, env=environment, check=True,
                                 capture_output=True)
    if not floated.stdout.startswith(b"FVHDR32 512 270\n"):
        raise RuntimeError("Bundled ImageMagick did not emit HDR float pixels")
    probe_sample = Path(__file__).resolve().parents[2] / "apps/viewer/testdata/photo_media/sequence.heic"
    probed = subprocess.run([str(root / "ffmpeg/ffprobe"), "-v", "error",
                             "-show_entries", "stream=codec_name", "-of", "json",
                             str(probe_sample)], env=environment, check=True,
                            capture_output=True)
    if "hevc" not in probed.stdout.decode():
        raise RuntimeError("Bundled FFprobe did not read HEIF video")
    with tempfile.TemporaryDirectory() as smoke_directory:
        vulkan_environment = {**environment, "HOME": smoke_directory}
        frame = subprocess.run([str(root / "ffmpeg/ffmpeg"), "-v", "verbose", "-nostdin",
                                "-threads", "2", "-i", str(fixtures / "hdr_dovi_p81.hevc"),
                                "-map", "0:v:0", "-vf",
                                "libplacebo=w=384:h=192:apply_dolbyvision=1:format=rgba64le:"
                                "colorspace=0:color_primaries=9:color_trc=16:range=2:"
                                "tonemapping=clip:peak_detect=0", "-frames:v", "1", "-an",
                                "-c:v", "rawvideo", "-pix_fmt", "rgba64le", "-f", "rawvideo", "pipe:1"],
                               cwd=smoke_directory, env=vulkan_environment,
                               capture_output=True, timeout=60)
        if frame.returncode:
            stderr = frame.stderr.decode(errors="replace").strip() or "(empty)"
            backtrace = ""
            if frame.returncode < 0 and os.environ.get("GITHUB_ACTIONS") == "true":
                try:
                    diagnostic = subprocess.Popen(
                        ["/usr/bin/lldb", "--no-lldbinit", "--batch",
                         "-o", "process launch -o /dev/null",
                         "-k", "thread backtrace all", "--", *frame.args],
                        cwd=smoke_directory, env=vulkan_environment,
                        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                        start_new_session=True)
                    try:
                        output, errors = diagnostic.communicate(timeout=60)
                        backtrace = "\nLLDB crash diagnostic:\n"
                    except subprocess.TimeoutExpired:
                        os.killpg(diagnostic.pid, signal.SIGKILL)
                        output, errors = diagnostic.communicate()
                        backtrace = "\nLLDB crash diagnostic timed out:\n"
                    backtrace += output.decode(errors="replace") + errors.decode(errors="replace")
                except OSError as error:
                    backtrace = f"\nLLDB crash diagnostic unavailable: {error}"
            raise RuntimeError(
                f"Bundled Vulkan decoder failed: returncode={frame.returncode}, "
                f"output_bytes={len(frame.stdout)}\nstderr:\n{stderr}{backtrace}")
        if len(frame.stdout) != 384 * 192 * 8:
            raise RuntimeError("Bundled MoltenVK did not decode the Dolby Vision frame")
    print(f"Bundled {len(manifest)} macOS codec binaries and libraries")


if __name__ == "__main__":
    main()
