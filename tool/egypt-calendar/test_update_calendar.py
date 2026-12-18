import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('calendar_update', Path(__file__).parents[1] / 'update_egypt_calendar.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class OfficialCalendarParsing(unittest.TestCase):
    def test_annual_table_expands_ranges_and_ignores_scripts(self):
        html = '<script>National Holidays 2099 99 January</script><h1>National Holidays 2026</h1>'
        html += '<div>Thursday 19 March - Monday 23 March</div>'
        html += ''.join(f'<div>{day} January</div>' for day in range(1, 9))
        year, table = module.parse_official(html)
        self.assertEqual(year, '2026')
        self.assertIn('2026-03-22', table['dates'])
        self.assertEqual(len(table['dates']), 13)
    def test_incomplete_or_missing_table_is_rejected(self):
        for html in ['unavailable', 'National Holidays 2026 7 January', 'National Holidays 2026 99 January']:
            with self.assertRaises(ValueError): module.parse_official(html)

if __name__ == '__main__': unittest.main()
