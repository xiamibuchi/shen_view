import unittest

from compare_startup_variants import variant_order


class VariantOrderTest(unittest.TestCase):
    def test_both_variants_take_each_launch_position_equally(self):
        orders = [variant_order(['before', 'after'], iteration, 3)
                  for iteration in range(30)]
        self.assertEqual(sum(order[0] == 'before' for order in orders), 15)
        self.assertEqual(sum(order[0] == 'after' for order in orders), 15)
        self.assertTrue(all(left != right for left, right in zip(orders, orders[1:])))

    def test_each_trial_contains_every_variant_once(self):
        for iteration in range(-3, 30):
            self.assertCountEqual(variant_order(['a', 'b', 'c'], iteration, 3), ['a', 'b', 'c'])


if __name__ == '__main__':
    unittest.main()
