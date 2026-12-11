import json
from pathlib import Path
import tempfile
import unittest

from flutter_tests import annotation, inventory, select_files, select_suites, summarize, VIEWER


class TestGroupsTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)

    def suite(self, name, tags=(), body='void main() {}'):
        file = self.root / f'{name}_test.dart'
        annotation = f'@Tags({list(tags)!r})\nlibrary;\n' if tags else ''
        file.write_text(annotation + body)
        return file.resolve()

    def test_groups_partition_all_suites_on_each_supported_host(self):
        common = self.suite('common')
        native = self.suite('decoder', ['native'])
        platform = self.suite('locking', ['platform'])
        windows = self.suite('worker', ['native', 'windows'])
        suites = inventory(self.root)
        for system in ('win32', 'darwin'):
            shared = set(select_suites(suites, 'common', system))
            desktop = set(select_suites(suites, 'platform', system))
            self.assertFalse(shared & desktop)
            self.assertEqual(shared | desktop, set(select_suites(suites, 'all', system)))
            self.assertEqual(shared, {common})
            self.assertEqual(desktop, {native, platform, windows} if system == 'win32' else {native, platform})

    def test_explicit_files_select_only_the_affected_suites(self):
        first = self.suite('first')
        second = self.suite('second', ['platform'])
        suites = inventory(self.root)
        self.assertEqual(select_files(suites, ['first_test.dart', 'second_test.dart'], self.root),
                         [first, second])
        with self.assertRaises(ValueError):
            select_files(suites, ['missing_test.dart'], self.root)

    def test_invalid_or_unclassified_optional_dependencies_fail(self):
        for tags, body in [
            (['naitve'], 'void main() {}'),
            (['native', 'platform'], 'void main() {}'),
            (['windows'], 'void main() {}'),
            ([], "void main() { markTestSkipped('needs helper'); }"),
            ([], "void main() { CodecProcess.locate('ffmpeg', 'SHENVIEW_FFMPEG'); }"),
            (['platform'], "void main() { CodecProcess.locate('ffmpeg', 'SHENVIEW_FFMPEG'); }"),
            ([], 'void main() { ZipEncoder(); controller.openArchive(file); }'),
            (['platform'], 'void main() { TarEncoder(); ArchiveService(); }'),
        ]:
            with self.subTest(tags=tags, body=body):
                self.suite('bad', tags, body)
                with self.assertRaises(ValueError):
                    inventory(self.root)

    def test_iterable_skip_does_not_make_a_test_platform_dependent(self):
        file = self.suite('parser', body='void main() { bytes.skip(8); }')
        self.assertEqual(inventory(self.root), {file: set()})

    def test_archive_fixture_encoding_and_mocked_failure_stay_portable(self):
        encoder = self.suite('fixture', body='void main() { ZipEncoder(); }')
        mocked = self.suite('failure', body='void main() { _FailingArchiveService(); controller.openArchive(file); }')
        self.assertEqual(inventory(self.root), {encoder: set(), mocked: set()})

    def report(self, file, skipped=False, result='success', completed=True, extra_pass=False):
        events = [
            {'type': 'suite', 'suite': {'id': 1, 'path': str(file)}},
            {'type': 'testStart', 'test': {'id': 1, 'suiteID': 1, 'groupIDs': [0], 'name': 'decodes pixels'}},
            {'type': 'testDone', 'testID': 1, 'result': result, 'skipped': skipped},
        ]
        if extra_pass:
            events.extend([
                {'type': 'testStart', 'test': {'id': 2, 'suiteID': 1, 'groupIDs': [0], 'name': 'independent check'}},
                {'type': 'testDone', 'testID': 2, 'result': 'success', 'skipped': False},
            ])
        if completed:
            events.append({'type': 'done', 'success': result == 'success'})
        report = self.root / 'report.jsonl'
        report.write_text(''.join(json.dumps(event) + '\n' for event in events))
        return report

    def test_required_native_skip_fails_but_local_optional_run_is_reported(self):
        file = self.suite('decoder', ['native'])
        report = self.report(file, skipped=True, extra_pass=True)
        suites = {file: {'native'}}
        self.assertTrue(summarize(report, suites, 'platform', True)['errors'])
        local = summarize(report, suites, 'all', False)
        self.assertEqual(local['skipped'], 1)
        self.assertFalse(local['errors'])

    def test_common_skip_incomplete_run_and_failure_are_rejected(self):
        file = self.suite('common')
        for options in ({'skipped': True}, {'completed': False}, {'result': 'error'}):
            with self.subTest(options=options):
                report = self.report(file, **options)
                self.assertTrue(summarize(report, {file: set()}, 'common', False)['errors'])
        report = self.report(file)
        self.assertEqual(summarize(report, {file: set()}, 'common', False)['passed'], 1)

    def test_empty_or_unexpected_test_selection_cannot_pass(self):
        file = self.suite('common')
        report = self.report(file)
        self.assertTrue(summarize(report, {}, 'common', False)['errors'])
        report.write_text(json.dumps({'type': 'done', 'success': True}) + '\n')
        self.assertTrue(summarize(report, {file: set()}, 'common', False)['errors'])

    def test_loading_named_cases_count_but_suite_loader_does_not(self):
        file = self.suite('common')
        report = self.report(file)
        content = report.read_text().replace('decodes pixels', 'loading state keeps input responsive')
        loader = {'type': 'testStart', 'test': {'id': 9, 'suiteID': 1, 'groupIDs': [], 'name': f'loading {file}'}}
        setup = {'type': 'testStart', 'test': {'id': 10, 'suiteID': 1, 'groupIDs': [0], 'name': '(setUpAll)'}}
        done = {'type': 'testDone', 'testID': 10, 'result': 'success', 'skipped': False, 'hidden': True}
        report.write_text(''.join(json.dumps(e) + '\n' for e in (loader, setup, done)) + content)
        summary = summarize(report, {file: set()}, 'common', False)
        self.assertEqual(summary['passed'], 1)
        self.assertFalse(summary['errors'])

    def test_missing_selected_suite_and_all_skipped_runs_are_rejected(self):
        file = self.suite('common')
        missing = self.suite('missing')
        report = self.report(file)
        summary = summarize(report, {file: set(), missing: set()}, 'common', False)
        self.assertTrue(any('missing_test.dart' in error for error in summary['errors']))
        report = self.report(file, skipped=True)
        self.assertTrue(summarize(report, {file: {'platform'}}, 'platform', False)['errors'])

    def test_failures_retain_case_details_and_escape_workflow_commands(self):
        file = self.suite('failed')
        report = self.report(file, result='error')
        error = {'type': 'error', 'testID': 1, 'error': 'Expected: true\nActual: false', 'stackTrace': 'test/failed_test.dart:21'}
        report.write_text(json.dumps(error) + '\n' + report.read_text())
        summary = summarize(report, {file: set()}, 'common', False)
        self.assertEqual(summary['failedTests'][0]['name'], 'decodes pixels')
        self.assertIn('Actual: false', summary['failedTests'][0]['message'])
        self.assertIn('test/failed_test.dart:21', summary['failedTests'][0]['message'])
        line = annotation('bad%0A\n::warning::injected', 'test/a,b.dart')
        self.assertEqual(line, '::error file=test/a%2Cb.dart::bad%250A%0A::warning::injected')
        self.assertNotIn('\n', line)

    def test_repository_inventory_has_no_unclassified_optional_tests(self):
        suites = inventory(VIEWER / 'test')
        for system in ('win32', 'darwin'):
            common = set(select_suites(suites, 'common', system))
            desktop = set(select_suites(suites, 'platform', system))
            self.assertFalse(common & desktop)
            self.assertEqual(common | desktop, set(select_suites(suites, 'all', system)))


if __name__ == '__main__':
    unittest.main()
