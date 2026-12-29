import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'tools'))
from fuel_history import check, with_row


def answer(**k):
    return dict({'area': 'london', 'fuel': 'E10', 'typical_ppl': 147.9, 'warning': None, 'stations': [{}] * 700}, **k)


class FuelHistory(unittest.TestCase):
    def test_good_answer(self):
        self.assertEqual(check('E10', answer()), (147.9, 700))

    def test_bad_answers_are_refused(self):
        for bad in [{'enabled': True}, {'error': 'x'}, answer(warning='may be out of date'), answer(stations=[{}] * 5),
                    answer(typical_ppl=None), answer(typical_ppl=1.479), answer(fuel='E5')]:
            with self.assertRaises(ValueError):
                check('E10', bad)

    def test_one_row_a_day_oldest_first(self):
        rows = with_row([{'date': '2026-12-30', 'E10': 1}, {'date': '2026-12-29', 'E10': 2}], {'date': '2026-12-30', 'E10': 3})
        self.assertEqual([(r['date'], r['E10']) for r in rows], [('2026-12-29', 2), ('2026-12-30', 3)])


if __name__ == '__main__':
    unittest.main()
