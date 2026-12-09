from pathlib import Path
import tempfile
import unittest

from affected_ci import select_affected


class AffectedCiTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        tests = self.root / 'apps/viewer/test'
        tests.mkdir(parents=True)
        (tests / 'source_test.dart').write_text(
            "@Tags(['native'])\nlibrary;\n"
            "import 'package:shen_view/source.dart';\n"
            "import 'support/fixture_support.dart';\nvoid main() {}\n"
        )
        (tests / 'support').mkdir()
        (tests / 'support/fixture_support.dart').write_text('const supported = true;\n')
        (tests / 'common_test.dart').write_text(
            "import 'package:shen_view/source.dart';\nvoid main() {}\n"
        )
        (tests / 'gainmap_test.dart').write_text(
            "@Tags(['native'])\nlibrary;\nvoid main() {}\n"
        )
        (tests / 'fixture_test.dart').write_text(
            "@Tags(['native'])\nlibrary;\n"
            "const fixture = 'format_static.png';\nvoid main() {}\n"
        )
        (tests / 'windows_worker_test.dart').write_text(
            "@Tags(['native', 'windows'])\nlibrary;\nvoid main() {}\n"
        )

    def test_source_changes_select_only_importing_desktop_tests(self):
        plan = select_affected(
            ['apps/viewer/lib/source.dart'], 'macos', self.root
        )
        self.assertEqual(plan['flutter_tests'], ['test/source_test.dart'])
        self.assertNotIn('test/windows_worker_test.dart', plan['flutter_tests'])
        windows = select_affected(
            ['apps/viewer/test/windows_worker_test.dart'], 'windows', self.root
        )
        self.assertEqual(windows['flutter_tests'], ['test/windows_worker_test.dart'])
        support = select_affected(
            ['apps/viewer/test/support/fixture_support.dart'], 'macos', self.root
        )
        self.assertEqual(support['flutter_tests'], ['test/source_test.dart'])

    def test_testdata_and_native_domains_select_their_own_suites(self):
        fixture = select_affected(
            ['apps/viewer/testdata/formats/format_static.png'], 'windows', self.root
        )
        self.assertEqual(fixture['flutter_tests'], ['test/fixture_test.dart'])
        hdr = select_affected(
            ['native/hdr_codecs/gainmap_main.cpp'], 'windows', self.root
        )
        self.assertEqual(hdr['flutter_tests'], ['test/gainmap_test.dart'])

    def test_platform_integration_and_packaging_stay_with_their_platform(self):
        macos = select_affected(
            ['apps/viewer/integration_test/macos_menu_acceptance_test.dart'],
            'macos',
            self.root,
        )
        self.assertEqual(
            macos['integration_tests'],
            ['integration_test/macos_menu_acceptance_test.dart'],
        )
        windows = select_affected(
            ['packaging/windows/inno/frontend.iss'], 'windows', self.root
        )
        self.assertTrue(windows['package_smoke'])
        self.assertFalse(windows['integration_tests'])


if __name__ == '__main__':
    unittest.main()
