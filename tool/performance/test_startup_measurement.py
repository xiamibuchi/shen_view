import unittest
from pathlib import Path
import tempfile
import plistlib
from unittest.mock import Mock, patch
from startup_measurement import (collect, owned_processes, prepare, summarize,
                                 terminal_event, validate_event, presentation_metrics)


class StartupMeasurementTest(unittest.TestCase):
    def test_product_fixtures_need_no_prototype_decoder(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fixtures = {'jpeg': 'photo.jpg', 'heic': 'photo.heic', 'raw': 'photo.nef'}
            for name, relative in fixtures.items():
                source = root / 'apps/viewer/testdata' / relative
                source.parent.mkdir(parents=True, exist_ok=True)
                source.write_bytes(name.encode())
            with patch('startup_measurement.ROOT', root), \
                 patch('startup_measurement.FIXTURES', fixtures), \
                 patch('startup_measurement.subprocess.run') as process:
                cases = prepare(root / 'run')
            self.assertEqual(set(cases), {'empty', 'jpeg', 'heic', 'raw', 'jpeg_1000'})
            self.assertEqual(cases['jpeg_1000'].stat().st_ino, cases['jpeg'].stat().st_ino)
            self.assertEqual(len(list(cases['jpeg_1000'].parent.iterdir())), 1000)
            process.assert_not_called()

    def test_presented_endpoint_selects_earliest_timestamp_not_callback_order(self):
        ready = {'name': 'screen.ready', 'nonce': 7,
                 'minimumFrameInterval': '1/120'}
        def sample(timestamp, phase):
            return {'name': 'probe.present.sample', 'nonce': 7, 'phase': phase,
                    'uptimeUs': timestamp, 'acquiredUptimeUs': 1000, 'observedUptimeUs': 9000}
        events = [ready, {'name': 'probe.present.marker_ready', 'nonce': 7}, sample(4000, 2), sample(2000, 1), sample(3000, 2)]
        self.assertEqual(presentation_metrics(events, 7, 1000, True),
                         {'launchToUiPresentedMs': 1, 'launchToImagePresentedMs': 2})
        self.assertEqual(presentation_metrics([ready, {'name': 'probe.present.marker_ready', 'nonce': 7}, sample(3000, 2)], 7, 1000, True),
                         {'launchToUiPresentedMs': 2, 'launchToImagePresentedMs': 2})

    def test_presented_endpoint_rejects_wrong_run_missing_image_and_clock(self):
        ready = {'name': 'screen.ready', 'nonce': 7,
                 'minimumFrameInterval': '1/120'}
        event = {'name': 'probe.present.sample', 'nonce': 7, 'phase': 1,
                 'uptimeUs': 2000, 'acquiredUptimeUs': 1000, 'observedUptimeUs': 3000}
        for events in ([ready, event], [ready, dict(event, nonce=8, phase=2)],
                       [ready, dict(event, uptimeUs=500, phase=2)],
                       [ready, dict(event, uptimeUs=100000, phase=2)],
                       [event], [dict(ready, minimumFrameInterval='1/60'), dict(event, phase=2)]):
            with self.assertRaises(ValueError):
                presentation_metrics([{'name': 'probe.present.marker_ready', 'nonce': 7}, *events], 7, 1000, True)

    def test_product_frame_and_resource_endpoints_remain_distinct(self):
        self.assertEqual(terminal_event(True), 'image.first_frame_rasterized')
        self.assertEqual(terminal_event(False), 'flutter.first_frame_rasterized')
        self.assertEqual(terminal_event(False, True), 'idle.begin')

    def test_missing_or_wrong_pid_and_executable_are_rejected(self):
        executable = Path('/app/probe')
        valid = {'pid': 7, 'uptimeUs': 100}
        validate_event(valid, 7, executable, executable)
        for event, pid, actual in [({}, 7, executable), (valid, 8, executable),
                                   (valid, 7, Path('/other')), ({'pid': 7}, 7, executable)]:
            with self.assertRaises(ValueError):
                validate_event(event, pid, actual, executable)

    def test_failed_or_missing_frame_samples_do_not_become_fast_successes(self):
        rows = [{'arm': 'after', 'scenario': 'jpeg', 'success': True, 'metrics': {'launchToImagePresentedMs': 100}},
                {'arm': 'after', 'scenario': 'jpeg', 'success': False, 'metrics': {'launchToImagePresentedMs': 1}}]
        summary = summarize(rows)['after/jpeg']
        self.assertEqual(summary['failed'], 1)
        self.assertEqual(summary['metrics']['launchToImagePresentedMs']['p50'], 100)

    def test_process_cleanup_requires_marker_and_exact_binary(self):
        clock = Mock()
        clock.executable.side_effect = lambda pid: Path('/probe/App') if pid == 7 else Path('/other/App')
        listing = '7 /probe/App --run=unique\n8 /other/App --run=unique\n9 /probe/App --run=another\n'
        with patch('startup_measurement.subprocess.check_output', return_value=listing):
            self.assertEqual(owned_processes(Path('/probe/App'), '--run=unique', clock), [7])

    def test_no_trace_timeout_still_cleans_only_owned_parent_and_helper(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / 'Probe.app'
            (app / 'Contents/MacOS').mkdir(parents=True)
            with (app / 'Contents/Info.plist').open('wb') as stream:
                plistlib.dump({'CFBundleExecutable': 'Probe'}, stream)
            executable = (app / 'Contents/MacOS/Probe').resolve()
            helper = app / 'Contents/Resources/viewer_raw'
            clock = Mock()
            clock.now.return_value = 100
            clock.executable.side_effect = lambda pid: {7: executable, 8: helper}.get(pid)
            wrapper = Mock()
            wrapper.wait.return_value = 0
            with patch('startup_measurement.subprocess.Popen', return_value=wrapper), \
                 patch('startup_measurement.owned_tree', return_value=[(7, executable), (8, helper)]), \
                 patch('startup_measurement.owned_processes', return_value=[]), \
                 patch('startup_measurement.os.kill') as kill:
                result = collect(app, 'empty', None, root / 'run', clock, timeout=0)
            self.assertFalse(result['success'])
            self.assertIn('missing flutter.first_frame_rasterized', result['failure'])
            self.assertEqual([call.args[0] for call in kill.call_args_list], [8, 7])


if __name__ == '__main__':
    unittest.main()
