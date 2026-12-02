"""Evaluate the travel detector prototype on real trips and synthetic softer desks.

Usage: python3 -I scripts/travel-prototype/evaluate.py [--nolid]
Run from the repository root. Needs numpy.
"""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common, travel

root = os.getcwd()
# Ground truth from the strong original recordings: (start seconds, direction)
truth = {
    'A': [(8.3, 'down')], 'B': [(14.7, 'up')], 'C': [(28.0, 'up')], 'D': [(12.5, 'down')],
    'lid': [(18.1, 'up'), (38.6, 'down')],
}
files = {k: f'{root}/recordings/desk-trips/{k}.csv' for k in 'ABCD'}
files['lid'] = f'{root}/recordings/lid-and-desk/rise-lower-lid.csv'
data = {k: common.load(v) for k, v in files.items()}

# ramp: seconds over which launch and stop are spread; vib: motor vibration scale; speed: travel speed scale
variants = [(r, v, sp) for sp in (1.0, 0.6) for r in (0, 1, 2, 3) for v in (1.0, 0.2, 0.0)]
nolid = '--nolid' in sys.argv
print('ramp_s vib speed | found/6  wrong_dir  false_trips  false_hints  hint_delay_s  speeds_mm/s')
total = 0
for ramp, vib, speed in variants:
    found = wrong = false = fh = 0; delays = []; speeds = []
    for k, s in data.items():
        if nolid: s = [[x[0], x[1], x[2], None] for x in s]
        x = common.soften(s, ramp, vib, speed) if (ramp, vib, speed) != (0, 1.0, 1.0) else s
        d = travel.run(x)
        trips = [e for e in d.events if e[0] in ('up', 'down')]
        for e in trips:
            match = [tt for tt in truth[k] if abs(float(e[2]['start']) - tt[0]) < 4 + ramp]
            if not match: false += 1
            elif match[0][1] != e[0]: wrong += 1
            else:
                found += 1; speeds.append(abs(e[2]['speed']))
                h = [hh for hh in d.hints if hh[0] > e[2]['start']]
                if h: delays.append(h[0][0] - e[2]['start'])
        for hh in d.hints:
            if not any(e[2]['start'] - 1 <= hh[0] <= e[2]['start'] + e[2]['dur'] for e in trips): fh += 1
    total += found
    dl = '%.1f' % (sum(delays) / len(delays)) if delays else '-'
    sp = '%.0f-%.0f' % (min(speeds), max(speeds)) if speeds else '-'
    print(f'{ramp:>4} {vib:>5} {speed:>4} | {found}/6 {wrong:>8} {false:>11} {fh:>11} {dl:>12}  {sp}')
print(f'total found {total}/{6 * len(variants)}')
