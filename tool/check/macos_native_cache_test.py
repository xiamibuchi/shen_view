import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "macos_native_cache", Path(__file__).resolve().parents[1] / "build/macos_native_cache.py")
cache = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(cache)


class NativeCacheTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.repo = Path(self.temporary.name)
        self.spec = {
            "root": "build/test", "source": "native/test",
            "inputs": ["native/test/CMakeLists.txt", "third_party/lock.json"],
            "directories": ["bin", "licenses"],
            "required": ["bin/helper", "licenses/LICENSE"],
        }
        self.root = self.repo / self.spec["root"]
        self.environment = {"compiler": "clang 17", "architecture": "arm64", "deployment": "15.0"}
        for name in [*cache.COMMON, *self.spec["inputs"], "native/test/main.cpp"]:
            path = self.repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(name)
        for name in self.spec["required"]:
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(name)
        (self.root / "bin/helper").chmod(0o755)
        self.addCleanup(patch.stopall)
        patch.object(cache, "ROOT", self.repo).start()
        patch.dict(cache.COMPONENTS, {"test": self.spec}).start()

    def identity(self, environment=None):
        return cache.identity(self.repo, "test", environment or self.environment)

    def save(self):
        key, context = self.identity()
        cache.save(self.root, self.spec, key, context)
        return key, context

    def test_valid_outputs_can_be_reused_without_a_build_tree(self):
        key, _ = self.save()
        self.assertFalse((self.root / "CMakeCache.txt").exists())
        self.assertTrue(cache.verified(self.root, self.spec, key))

    def test_binary_corruption_permissions_extra_files_and_missing_license_reject_reuse(self):
        key, _ = self.save()
        binary = self.root / "bin/helper"
        binary.write_text("corrupt")
        self.assertFalse(cache.verified(self.root, self.spec, key))
        key, _ = self.save()
        binary.chmod(0o644)
        self.assertFalse(cache.verified(self.root, self.spec, key))
        key, _ = self.save()
        extra = self.root / "bin/unlisted"
        extra.write_text("extra")
        self.assertFalse(cache.verified(self.root, self.spec, key))
        extra.unlink()
        (self.root / "licenses/LICENSE").unlink()
        self.assertFalse(cache.verified(self.root, self.spec, key))
        with self.assertRaises(ValueError):
            self.save()

    def test_source_changes_invalidate_outputs_but_keep_local_incremental_context(self):
        key, context = self.save()
        (self.root / "CMakeCache.txt").write_text("configured")
        (self.repo / "native/test/main.cpp").write_text("changed source")
        changed_key, changed_context = self.identity()
        self.assertNotEqual(key, changed_key)
        self.assertEqual(context, changed_context)
        self.assertFalse(cache.verified(self.root, self.spec, changed_key))
        cache.prepare(self.root, self.spec, changed_context)
        self.assertTrue((self.root / "CMakeCache.txt").exists())

    def test_recipe_and_toolchain_changes_invalidate_and_reset_cmake_tree(self):
        key, context = self.save()
        (self.root / "CMakeCache.txt").write_text("configured")
        for name in ["native/test/CMakeLists.txt", "third_party/lock.json", cache.COMMON[0]]:
            path = self.repo / name
            previous = path.read_text()
            path.write_text("changed recipe")
            changed_key, changed_context = self.identity()
            self.assertNotEqual((key, context), (changed_key, changed_context))
            self.assertNotEqual(context, changed_context)
            path.write_text(previous)
        for field, value in [("compiler", "clang 18"), ("architecture", "x86_64"), ("deployment", "16.0")]:
            changed_key, changed_context = self.identity({**self.environment, field: value})
            self.assertNotEqual((key, context), (changed_key, changed_context))
            self.assertFalse(cache.verified(self.root, self.spec, changed_key))
        cache.prepare(self.root, self.spec, changed_context)
        self.assertFalse(self.root.exists())

    def test_internal_dylib_symlinks_are_checked_and_external_links_rejected(self):
        link = self.root / "bin/library.dylib"
        link.symlink_to("helper")
        key, _ = self.save()
        self.assertTrue(cache.verified(self.root, self.spec, key))
        link.unlink()
        outside = self.repo / "external"
        outside.write_text("external")
        link.symlink_to(outside)
        self.assertFalse(cache.verified(self.root, self.spec, key))
        with self.assertRaises(ValueError):
            self.save()

    def test_malformed_manifest_and_wrong_identity_cannot_authorize_reuse(self):
        key, _ = self.save()
        self.assertFalse(cache.verified(self.root, self.spec, "other key"))
        for value in ["broken JSON", "null", "[]", '{"schema":2}', '{"schema":1,"key":"x"}']:
            (self.root / "native-cache.json").write_text(value)
            self.assertFalse(cache.verified(self.root, self.spec, key))

    def test_cleanup_refuses_external_or_symlinked_build_directories(self):
        outside = self.repo / "outside"
        outside.mkdir()
        with self.assertRaises(ValueError):
            cache.prepare(outside, self.spec, "context")
        alias = self.repo / "build/alias"
        alias.symlink_to(outside, target_is_directory=True)
        with self.assertRaises(ValueError):
            cache.prepare(alias, self.spec, "context")
        self.assertTrue(outside.is_dir())

    def test_corrupt_outputs_reset_an_otherwise_matching_local_build_tree(self):
        _, context = self.save()
        (self.root / "CMakeCache.txt").write_text("configured")
        (self.root / "bin/helper").write_text("corrupt")
        cache.prepare(self.root, self.spec, context)
        self.assertFalse(self.root.exists())


if __name__ == "__main__":
    unittest.main()
