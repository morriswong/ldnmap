"""Turn a council's controlled-hours text into periods for data/parking/rules.json.

parse_hours("Mon-Fri 8.30am-6.30pm and Sat 9am-1pm")
  -> [{"days": [1,2,3,4,5], "from": "08:30", "to": "18:30"}, {"days": [6], "from": "09:00", "to": "13:00"}]

Returns None whenever any part of the text is not understood, so a zone is shown as
"hours unknown" rather than wrongly coloured. Run this file to self-test it.
"""
import re

DAYS = {'mon': 1, 'tue': 2, 'wed': 3, 'thu': 4, 'fri': 5, 'sat': 6, 'sun': 0}
DAY_RE = r'(mon|tues?|wed(?:nes)?|thu(?:rs)?|fri|sat(?:ur)?|sun)(?:day)?s?\.?'
ALL_WEEK = re.compile(r'\b(every ?day|all week|7 days(?: a week)?|daily|all days|monday ?(?:to|-|–)? ?sunday|mon ?(?:to|-|–) ?sun)\b', re.I)
TIME_RE = r'(\d{1,2})(?:[.:]?(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.|noon|midnight|midday|hrs|hours)?'
RANGE_RE = re.compile(r'(?<![\d.])' + TIME_RE + r'\s*(?:-|–|—|to|until|till)\s*' + TIME_RE + r'(?![\d.])', re.I)
NOISE_RE = re.compile(r'\b(from|between|operates?|operational|hours|controlled|times?|of operation|except bank holidays|'
                      r'excluding bank holidays|including bank holidays|inc(?:luding)? bank hols?|permit required|permit holders only|residents only|only|the|in|on)\b', re.I)
ALL_DAY_RE = re.compile(r'^\s*(?:permit required\s+)?(at any time|at all times|any time|24 ?(?:hours|hrs)(?: a day)?|all day)\b[\s,;]*(.*?)[\s.]*$', re.I)
DAYS_ALL_DAY_RE = re.compile(r'^\s*(.+?)[\s,:;]+(?:at all times|at any time)[\s.]*$', re.I)   # "Mon-Sun At All Times"


def _minutes(h, m, ampm):
    h, m = int(h), int(m or 0)
    a = (ampm or '').lower().replace('.', '')
    if a in ('noon', 'midday'):
        return 12 * 60 + m
    if a == 'midnight':
        return 24 * 60 if h in (0, 12) else None
    if a in ('am', 'pm'):
        if not 1 <= h <= 12:
            return None
        if a == 'pm' and h != 12:
            h += 12
        if a == 'am' and h == 12:
            h = 0
        return h * 60 + m
    # 24-hour clock, e.g. "08:30-18:30" or "0830"
    return h * 60 + m if h <= 24 else None


def _hhmm(mins):
    return f'{mins // 60:02d}:{mins % 60:02d}'


def _days(text):
    """Day numbers named by text like 'Mon-Fri', 'Monday to Saturday', 'Sat', 'every day'."""
    t = text.strip().lower()
    if not t:
        return None
    if ALL_WEEK.search(t):
        return [0, 1, 2, 3, 4, 5, 6]
    out = []
    rng = re.match(r'^\s*' + DAY_RE + r'\s*(?:-|–|—|to|through)\s*' + DAY_RE + r'\s*$', t, re.I)
    if rng:
        a, b = DAYS[rng.group(1)[:3]], DAYS[rng.group(2)[:3]]
        order = [1, 2, 3, 4, 5, 6, 0]
        i, j = order.index(a), order.index(b)
        return order[i:j + 1] if i <= j else None
    parts = re.split(r'\s*(?:,|&|and|/)\s*', t)
    for p in parts:
        m = re.fullmatch(DAY_RE, p.strip(), re.I)
        if not m:
            return None
        out.append(DAYS[m.group(1)[:3]])
    return out or None


def parse_hours(text):
    """Periods for the text, or None if any part is not understood."""
    if not text:
        return None
    t = text.replace(' ', ' ').replace('–', '-').replace('—', '-')
    t = t.replace('â€“', '-').replace('â€”', '-')        # mis-encoded dashes in some council data
    t = re.sub(r'\(.*?\)', ' ', t)          # drop asides like "(except bank holidays)"
    t = re.sub(r'(?<=[A-Za-z]):', ' ', t)    # "Monday to Friday: 2pm" -> "Monday to Friday 2pm"
    t = re.sub(r'\s*(&|and)\s+(bank|public)\s+holidays?', '', t, flags=re.I)   # "Sun & Bank Holidays"
    # "8:30am and 6:30pm" (a single "between … and …" range): only when no other range is written
    if not RANGE_RE.search(t):
        t = re.sub(r'(\d(?:[.:]\d\d)?\s*(?:am|pm|noon))\s+and\s+(\d)', r'\1 to \2', t, flags=re.I)
    t = re.sub(r'(?<!\d)(?<!\d\s)\b(midnight|noon|midday)\b', r'12 \1', t, flags=re.I)   # bare "midnight"
    m = ALL_DAY_RE.match(t)
    if m:
        # "At any time", "24 hrs Mon-Sun", "Permit required at all times, Monday to Saturday"
        rest = re.sub(r'^\s*(every ?day|daily|all week)\s*$', '', m.group(2), flags=re.I)
        days = [0, 1, 2, 3, 4, 5, 6] if not rest.strip() else _days(rest)
        return [{'days': sorted(days), 'from': '00:00', 'to': '24:00'}] if days else None
    m = DAYS_ALL_DAY_RE.match(t)
    if m:
        days = _days(m.group(1))        # only when everything before it is days
        return [{'days': sorted(days), 'from': '00:00', 'to': '24:00'}] if days else None
    t = NOISE_RE.sub(' ', t)
    t = re.sub(r'\s+', ' ', t).strip(' .')
    # Each range may carry its days before it ("Mon-Fri 9am-5pm") or after it ("9am-5pm Mon-Fri").
    ranges = list(RANGE_RE.finditer(t))
    if not ranges:
        return None
    gaps = []   # text between consecutive ranges, plus the tail
    for i, m in enumerate(ranges):
        end = ranges[i + 1].start() if i + 1 < len(ranges) else len(t)
        gaps.append(t[m.end():end])
    head = t[:ranges[0].start()]

    def gap_days(text):
        text = re.sub(r'^[\s,;&-]*(and|plus)?[\s,;&-]*', '', text, flags=re.I)
        text = re.sub(r'[\s,;&-]*(and|plus)?[\s,;&-]*$', '', text, flags=re.I)
        if not text:
            return 'empty'
        return _days(text)

    n = len(ranges)
    prefix, postfix = [None] * n, [None] * n
    hd = gap_days(head)
    if hd is None:
        return None
    if hd != 'empty':
        prefix[0] = hd
    tail_days = None
    for i, g in enumerate(gaps):
        gd = gap_days(g)
        if gd is None:
            return None
        if gd == 'empty':
            continue
        if i == n - 1:
            # Days after the last range: its own, or (if it already has some) the earlier ranges'.
            if prefix[i] is None:
                postfix[i] = gd
            else:
                tail_days = gd
            continue
        # "& Sat-Sun 10am…" or "…; Sat 10am…": a new clause
        lead = re.match(r'^\s*;|^[\s,;]*(&|\b(and|plus)\b)', g, re.I) is not None
        trail = re.search(r'(\b(and|plus)|&)[\s,;]*$', g, re.I) is not None   # "Mon-Fri and 9am…": closes this one
        if lead and not trail:
            prefix[i + 1] = gd
        elif trail and not lead:
            postfix[i] = gd
        elif prefix[i] is None and any(prefix[:i]) and not gaps[-1].strip(' ,;.&-'):
            # "Mon-Fri 10am-4pm & 7pm-11pm, Sat 9am…": days come first here, so these are the next range's.
            prefix[i + 1] = gd
        elif prefix[i] is None:
            postfix[i] = gd
        else:
            prefix[i + 1] = gd
    found = []
    for i, m in enumerate(ranges):
        start = _minutes(m.group(1), m.group(2), m.group(3))
        end = _minutes(m.group(4), m.group(5), m.group(6))
        if start is None or end is None:
            return None
        end_ampm = (m.group(6) or '').lower().replace('.', '')
        if m.group(3) is None and end_ampm in ('am', 'pm') and int(m.group(1)) <= 12:
            # Only the second time says am or pm. The first shares it when the range then runs
            # forwards ("2-4pm" is 2pm to 4pm); otherwise it is a morning time ("8.30-6.30pm").
            start = int(m.group(1)) % 12 * 60 + int(m.group(2) or 0)
            if end_ampm == 'pm' and start + 12 * 60 < end:
                start += 12 * 60
        if end == 23 * 60 + 59:
            end = 24 * 60       # "00:00-23:59" is the whole day, with no free minute at the end
        if not 0 <= start < end <= 24 * 60:
            return None
        found.append([prefix[i] if prefix[i] is not None else postfix[i], start, end])
    # Ranges still without days take the previous range's, else the next range's.
    for i, f in enumerate(found):
        if f[0] is None:
            prev = next((g[0] for g in reversed(found[:i]) if g[0] is not None), None)
            nxt = next((g[0] for g in found[i + 1:] if g[0] is not None), None)
            f[0] = tail_days if tail_days is not None else (prev if prev is not None else nxt)
    if any(f[0] is None for f in found):
        return None
    return [{'days': sorted(f[0]), 'from': _hhmm(f[1]), 'to': _hhmm(f[2])} for f in found]


if __name__ == '__main__':
    WK = [1, 2, 3, 4, 5]
    ALL = [0, 1, 2, 3, 4, 5, 6]
    cases = {
        'Mon-Fri 8.30am-6.30pm': [{'days': WK, 'from': '08:30', 'to': '18:30'}],
        'Monday to Friday 9am to 5pm': [{'days': WK, 'from': '09:00', 'to': '17:00'}],
        'Monday to Saturday 8:30am – 6:30pm': [{'days': [1, 2, 3, 4, 5, 6], 'from': '08:30', 'to': '18:30'}],
        'Mon-Fri 9.30am-12.30pm & 4.30pm-6.30pm; Sat 9.30am-12.30pm': [{'days': WK, 'from': '09:30', 'to': '12:30'}, {'days': WK, 'from': '16:30', 'to': '18:30'}, {'days': [6], 'from': '09:30', 'to': '12:30'}],
        'Mon-Fri 8.30am-6.30pm and Sat 9am-1pm': [{'days': WK, 'from': '08:30', 'to': '18:30'}, {'days': [6], 'from': '09:00', 'to': '13:00'}],
        'Monday to Sunday 8.30am to 10pm': [{'days': ALL, 'from': '08:30', 'to': '22:00'}],
        'Every day 8am-midnight': [{'days': ALL, 'from': '08:00', 'to': '24:00'}],
        'Mon - Fri 10am - 12 noon': [{'days': WK, 'from': '10:00', 'to': '12:00'}],
        'Monday to Friday 8.30 - 6.30pm': [{'days': WK, 'from': '08:30', 'to': '18:30'}],
        'Mon - Fri 2 - 4pm': [{'days': WK, 'from': '14:00', 'to': '16:00'}],      # not 2am to 4pm
        'Mon - Fri 1 - 2pm': [{'days': WK, 'from': '13:00', 'to': '14:00'}],
        'Mon - Fri 2 -3 pm': [{'days': WK, 'from': '14:00', 'to': '15:00'}],
        'Mon - Fri 12 - 1pm': [{'days': WK, 'from': '12:00', 'to': '13:00'}],
        'Mon - Fri 10 - 12pm': [{'days': WK, 'from': '10:00', 'to': '12:00'}],
        'Mon - Sat 9 - 5pm': [{'days': [1, 2, 3, 4, 5, 6], 'from': '09:00', 'to': '17:00'}],
        'Mon - Fri 10 - 11am': [{'days': WK, 'from': '10:00', 'to': '11:00'}],
        'Mon - Fri 10:30 - 11:30am': [{'days': WK, 'from': '10:30', 'to': '11:30'}],
        'Mon - Fri 11 - 1am': None,     # runs backwards
        'Mon-Fri 0830-1830': [{'days': WK, 'from': '08:30', 'to': '18:30'}],
        'Mon-Fri 08:30-18:30, Sat 08:30-13:30': [{'days': WK, 'from': '08:30', 'to': '18:30'}, {'days': [6], 'from': '08:30', 'to': '13:30'}],
        'Monday to Friday 11am-12 noon and 3pm-4pm': [{'days': WK, 'from': '11:00', 'to': '12:00'}, {'days': WK, 'from': '15:00', 'to': '16:00'}],
        'Mon–Sat 9am–5pm (except bank holidays)': [{'days': [1, 2, 3, 4, 5, 6], 'from': '09:00', 'to': '17:00'}],
        '10am - 3pm Mon - Fri': [{'days': WK, 'from': '10:00', 'to': '15:00'}],
        '10am - 11am & 2pm - 3pm Mon - Fri': [{'days': WK, 'from': '10:00', 'to': '11:00'}, {'days': WK, 'from': '14:00', 'to': '15:00'}],
        '10am-11am & 2pm-3pm & Sat-Sun 10am-11am Mon-Fri ': [{'days': WK, 'from': '10:00', 'to': '11:00'}, {'days': WK, 'from': '14:00', 'to': '15:00'}, {'days': [0, 6], 'from': '10:00', 'to': '11:00'}],
        'At Any Time (Council Grounds vehicle permits only)': [{'days': ALL, 'from': '00:00', 'to': '24:00'}],
        '8-6.30 Mon - Sat': None,       # no am/pm: ambiguous
        '7am - Midnight': None,         # no days
        'MON-SAT 9am-5pm SUN 9am-6pm': [{'days': [1, 2, 3, 4, 5, 6], 'from': '09:00', 'to': '17:00'}, {'days': [0], 'from': '09:00', 'to': '18:00'}],
        'Monday - Friday Noon till 9pm': [{'days': WK, 'from': '12:00', 'to': '21:00'}],
        'Event days only Noon till 9pm': None,
        'Monday to Friday 10am to 12 Noon ': [{'days': WK, 'from': '10:00', 'to': '12:00'}],
        '0830 - 1830 Mon - Fri and 0830 - 1330 Sat': [{'days': WK, 'from': '08:30', 'to': '18:30'}, {'days': [6], 'from': '08:30', 'to': '13:30'}],
        '24 hours everyday (incl. Bank/Public Holidays)': [{'days': ALL, 'from': '00:00', 'to': '24:00'}],
        '24 hours Monday to Sunday': [{'days': ALL, 'from': '00:00', 'to': '24:00'}],
        'Monday to Friday: 2pm to 4pm': [{'days': WK, 'from': '14:00', 'to': '16:00'}],
        'Monday to Sunday, 11am â€“ 1pm': [{'days': ALL, 'from': '11:00', 'to': '13:00'}],
        'Mon-Sat 8:30am - 11:00pm; Sun & Bank Holidays 2:00pm - 6:00pm': [{'days': [1, 2, 3, 4, 5, 6], 'from': '08:30', 'to': '23:00'}, {'days': [0], 'from': '14:00', 'to': '18:00'}],
        '24 hrs Mon-Sun': [{'days': ALL, 'from': '00:00', 'to': '24:00'}],
        'Permit required at all times, Monday to Saturday': [{'days': [1, 2, 3, 4, 5, 6], 'from': '00:00', 'to': '24:00'}],
        'Permit required at all times': [{'days': ALL, 'from': '00:00', 'to': '24:00'}],
        'Mon-Sun At All Times': [{'days': ALL, 'from': '00:00', 'to': '24:00'}],
        'Mon-Fri at any time': [{'days': WK, 'from': '00:00', 'to': '24:00'}],
        'Match days at all times': None,
        'Monday to Friday, 8:30am and 6:30pm': [{'days': WK, 'from': '08:30', 'to': '18:30'}],
        'mon-fri 10:00 - 16:00 & 19:00 - 23:00, sat & sun 09:30-23:00': [{'days': WK, 'from': '10:00', 'to': '16:00'}, {'days': WK, 'from': '19:00', 'to': '23:00'}, {'days': [0, 6], 'from': '09:30', 'to': '23:00'}],
        'Mon-Fri 9am-11am & 2pm-4pm Sat 9am-1pm': [{'days': WK, 'from': '09:00', 'to': '11:00'}, {'days': WK, 'from': '14:00', 'to': '16:00'}, {'days': [6], 'from': '09:00', 'to': '13:00'}],
        'Mon-Fri 00:00-23:59; Sat 00:00-23:59': [{'days': WK, 'from': '00:00', 'to': '24:00'}, {'days': [6], 'from': '00:00', 'to': '24:00'}],
        'See signs': None,
        'Mon-Fri 2 hours': None,
        'Monday to Friday 8.30am to 6.30pm, match days 8.30am to 9.30pm': None,   # ambiguous: left for a person
        '': None,
    }
    bad = 0
    for text, want in cases.items():
        got = parse_hours(text)
        if got != want:
            bad += 1
            print('FAIL', repr(text), '->', got, 'wanted', want)
    print('parse_hours:', len(cases) - bad, 'of', len(cases), 'cases pass')
    raise SystemExit(1 if bad else 0)
