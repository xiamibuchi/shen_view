import unittest

from macos_startup_baseline import summarize


class SummaryTest(unittest.TestCase):
    def test_failed_attempts_remain_counted_and_do_not_bias_percentiles(self):
        results = [
            {'scenario': 'jpeg', 'success': True, 'metrics': {'imageMs': n}}
            for n in range(1, 31)
        ]
        results.append({'scenario': 'jpeg', 'success': False,
                        'metrics': {'imageMs': 99999}})
        summary = summarize(results)['jpeg']
        self.assertEqual(summary['attempts'], 31)
        self.assertEqual(summary['failed'], 1)
        self.assertEqual(summary['metrics']['imageMs']['p50'], 15)
        self.assertEqual(summary['metrics']['imageMs']['p95'], 29)

    def test_missing_resource_measurements_are_not_reported_as_zero(self):
        result = summarize([{'scenario': 'jpeg', 'success': True,
                             'metrics': {'rssBytes': None}}])
        self.assertNotIn('rssBytes', result['jpeg']['metrics'])


if __name__ == '__main__':
    unittest.main()
