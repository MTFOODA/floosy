"""Build public calendar data. No user/financial data is read or transmitted."""
import json
from datetime import date
from pathlib import Path
from html.parser import HTMLParser
from datetime import timedelta
import re
import urllib.request
import holidays

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / 'assets/data/egypt_work_calendar.json'
OVERRIDES = ROOT / 'tool/egypt-calendar/official-overrides.json'
OFFICIAL_URL = 'https://www.presidency.eg/en/%D9%85%D8%B5%D8%B1/%D8%A7%D9%84%D8%B9%D8%B7%D9%84%D8%A7%D8%AA-%D8%A7%D9%84%D8%B1%D8%B3%D9%85%D9%8A%D8%A9/'

class _Text(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts = []
        self.hidden = 0
    def handle_starttag(self, tag, attrs):
        if tag in ('script', 'style'): self.hidden += 1
    def handle_endtag(self, tag):
        if tag in ('script', 'style'): self.hidden = max(0, self.hidden - 1)
    def handle_data(self, data):
        if not self.hidden: self.parts.append(data)

def parse_official(html):
    parser = _Text()
    parser.feed(html)
    text = ' '.join(' '.join(parser.parts).split())
    heading = re.search(r'National Holidays\s+(20\d{2})', text, re.I)
    if not heading: raise ValueError('Official table year is missing')
    year = int(heading[1])
    if not 2020 <= year <= date.today().year + 1: raise ValueError('Unexpected official year')
    text = text[heading.end():]
    months = 'January February March April May June July August September October November December'.split()
    matches = list(re.finditer(r'\b(\d{1,2})\s+(' + '|'.join(months) + r')\b', text, re.I))
    result = set()
    previous = None
    for match in matches:
        day = date(year, months.index(match[2].title()) + 1, int(match[1]))
        if previous and re.fullmatch(r'\s*[-–—]\s*(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)?\s*', text[previous[1]:match.start()], re.I):
            cursor = previous[0]
            if not 0 <= (day - cursor).days <= 10: raise ValueError('Invalid holiday range')
            while cursor <= day:
                result.add(cursor.isoformat()); cursor += timedelta(days=1)
        result.add(day.isoformat())
        previous = (day, match.end())
    if not 10 <= len(result) <= 50: raise ValueError('Incomplete official table')
    return str(year), {'dates': sorted(result), 'source': OFFICIAL_URL}

def generate():
    official = json.loads(OVERRIDES.read_text(encoding='utf-8'))
    # Persist previously fetched official years when the source is temporarily
    # offline or has advanced to a new annual table. Never downgrade to guesses.
    if OUTPUT.exists():
        prior = json.loads(OUTPUT.read_text(encoding='utf-8'))
        reviewed = set(official)
        for row in prior.get('holidays', []):
            year = row['date'][:4]
            if row.get('confirmed') and year not in reviewed:
                entry = official.setdefault(year, {'dates': [], 'source': row['source']})
                entry['dates'].append(row['date'])
    try:
        request = urllib.request.Request(OFFICIAL_URL, headers={'User-Agent': 'Floosy-PublicCalendar/1.0'})
        with urllib.request.urlopen(request, timeout=15) as response:
            year, table = parse_official(response.read(1500000).decode('utf-8'))
        # Later decrees in the reviewed overrides supersede the annual table.
        if year not in json.loads(OVERRIDES.read_text(encoding='utf-8')): official[year] = table
    except Exception as error:
        print('Official source unavailable; keeping verified cached dates and labelled forecasts:', type(error).__name__)
    years = list(range(2020, max(date.today().year + 6, 2032)))
    result = []
    for year in years:
        override = official.get(str(year))
        if override:
            for day in override['dates']:
                result.append({'date': day, 'confirmed': True, 'source': override.get('additional_source', override['source']) if day == '2026-10-08' else override['source']})
            for row in override.get('bank_dates', []):
                result.append({'date': row['date'], 'confirmed': True, 'source': row['source']})
            continue
        calendar = holidays.country_holidays('EG', years=year, language='en_US', categories=('public', 'government'))
        for day in sorted(calendar):
            result.append({'date': day.isoformat(), 'confirmed': False, 'source': 'https://github.com/vacanza/holidays'})
    payload = {'version': 1, 'country': 'EG', 'timezone': 'Africa/Cairo', 'years': years,
               'provider_version': holidays.__version__, 'holidays': result}
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')

if __name__ == '__main__':
    generate()
