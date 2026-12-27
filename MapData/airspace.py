"""Airspace around the B.C. coast, from the official lists, as one file the app can draw.
python3 -I airspace.py <dah.pdf> <class_airspace_shape_files folder> <SAA folder> <out.geojson>
needs: pdftotext, pip install shapely pyproj pyshp
"""
import glob,json,math,os,re,subprocess,sys
import xml.etree.ElementTree as ET
import shapefile
from pyproj import Geod
from shapely.geometry import Polygon,box
from shapely.validation import make_valid

pdf, faa, saa, out = sys.argv[1:5]
geod = Geod(ellps='WGS84'); NM = 1852
area = box(-137, 46.9, -121.3, 55.2)      # the coast; what lies wholly outside is left out

# The border's turning points, from the points the handbook and the FAA's Seattle Class E airspace both give.
border = [(-121.2, 49.0007), (-123.32222, 49.00208), (-123.0085, 48.83122), (-123.0085, 48.76711), (-123.2679, 48.694), (-123.2189, 48.5487),
          (-123.1599, 48.4535), (-123.1152, 48.4231), (-123.24844, 48.28403), (-123.5458, 48.2244), (-124.01206, 48.29667), (-124.72722, 48.49333)]

text = subprocess.run(['pdftotext', '-raw', pdf, '-'], capture_output=True, text=True, check=True).stdout
effective = re.search(r'EFFECTIVE 0901Z (.+)', text)[1].title()
following = re.search(r'Next Issue: (.+?)\)', text)[1].title()
text = re.sub(r'DESIGNATED\nAIRSPACE\nHANDBOOK\nEffective.*?Transport\nCanada\n', '', text, flags=re.S)   # page edges
text = re.sub(r'\n(?=[NS]\d\d°)', '\n', text.replace('\f', ''))

POINT = re.compile(r'([NS])(\d+)°(\d+)\'([\d.]+)"\s+([EW])(\d+)°(\d+)\'([\d.]+)"')
def point(m):
    v = [int(m[i]) + int(m[i+1]) / 60 + float(m[i+2]) / 3600 for i in (2, 6)]
    return (-v[1] if m[5] == 'W' else v[1], -v[0] if m[1] == 'S' else v[0])

problems = []
def circle(c, r): return [geod.fwd(*c, a, r * NM)[:2] for a in range(0, 360, 4)]
def arc(a, b, c, r, clockwise, name):
    (h1, _, d1), (h2, _, d2) = geod.inv(*c, *a), geod.inv(*c, *b)
    for d in (d1, d2):
        if abs(d / NM - r) > .15: problems.append(f'{name}: a point is {d/NM:.2f} nm from the centre of a {r} nm arc')
    turn = (h2 - h1) % 360 if clockwise else -((h1 - h2) % 360)
    n = max(2, int(abs(turn) / 3))
    return [geod.fwd(*c, h1 + turn * i / n, d1 + (d2 - d1) * i / n)[:2] for i in range(1, n)]
def along(p, line):
    best = None
    for i, (a, b) in enumerate(zip(line, line[1:])):
        k = math.cos(math.radians(p[1])); dx, dy = (b[0]-a[0])*k, b[1]-a[1]
        t = max(0, min(1, ((p[0]-a[0])*k*dx + (p[1]-a[1])*dy) / (dx*dx + dy*dy)))
        d = math.hypot((p[0]-a[0])*k - t*dx, p[1]-a[1] - t*dy) * 60
        if best is None or d < best[0]: best = d, i + t
    return best
def by_border(a, b, name):
    (d1, s), (d2, e) = along(a, border), along(b, border)
    for d in (d1, d2):
        if d > .15: problems.append(f'{name}: a point is {d:.2f} nm from the border')
    k = range(math.floor(s) + 1, math.ceil(e)) if e > s else range(math.ceil(s) - 1, math.floor(e), -1)
    return [border[i] for i in k]

def ring(block, name):
    """One boundary, written as points with what leads on to the next one after each."""
    whole = re.search(r'circle of:?\s*([\d.]+)\s*miles? radius centred on', block)
    if whole and 'line beginning' not in block[:whole.start()]:
        return circle(point(POINT.search(block, whole.end())), float(whole[1]))
    tangent = re.search(r'lines tangent to circles of:\s*([\d.]+) mile', block)
    if tangent:
        from shapely.geometry import MultiPolygon
        return list(MultiPolygon([Polygon(circle(point(m), float(tangent[1]))) for m in POINT.finditer(block)]).convex_hull.exterior.coords)
    marks = list(POINT.finditer(block)); pts = []; i = 0
    while i < len(marks):
        p = point(marks[i]); pts.append(p)
        lead = block[marks[i].end(): marks[i+1].start() if i + 1 < len(marks) else len(block)]
        if 'point of beginning' in lead: return pts
        m = re.search(r'(counter-)?clockwise (?:along|around) the arc of a\s+circle of\s+([\d.]+)\s*(statute )?miles? radius centred on', lead)
        if m:
            pts += arc(p, point(marks[i+2]), point(marks[i+1]), float(m[2]) * (.868976 if m[3] else 1), not m[1], name); i += 2; continue
        if re.search(r'along the Can/USA bdry', lead): pts += by_border(p, point(marks[i+1]), name)
        elif re.search(r'thence (?!.*(meridian|latitude))', lead, re.S): problems.append(f'{name}: not understood: {" ".join(lead.split())[:90]}')
        i += 1
    problems.append(f'{name}: the boundary never closes'); return pts

def title(s):
    s = re.sub(r"[A-Za-z']+", lambda m: m[0].capitalize(), s)
    for a in ('NAS', 'NSA', 'CFB', 'CGAS', 'MOA', 'MTCA', 'TCA'): s = re.sub(rf'\b{a}\b', a, s, flags=re.I)
    return re.sub(r'\b(Of|De|For|And)\b', lambda m: m[0].lower(), s).replace('Mcchord', 'McChord')
features = []
def add(points, **about):
    p = points if hasattr(points, 'geom_type') else Polygon(points)
    if not p.is_valid: p = make_valid(p)
    if about.get('us'): p = p.simplify(.0002)                              # the FAA draws some circles with thousands of points
    if p.is_empty or not p.intersects(area): return
    features.append({'type': 'Feature', 'properties': about, 'geometry': json.loads(json.dumps(p.__geo_interface__), parse_float=lambda x: round(float(x), 5))})

FEET = r'(?:FL\d+|[\d,]+´(?: (?:AGL|ASL))?)'
def feet(s): return None if s is None else int(s[2:]) * 100 if s.startswith('FL') else int(re.sub(r'\D', '', s))
def heights(s):
    s = re.sub(r'\([^)]*AAE\)', '', s); s = re.sub(r'\s+', ' ', s)
    m = re.search(rf'(?:above |from )?({FEET}) to (?:below )?({FEET})', s)
    if m: return m[1], m[2]
    m = re.search(rf'to (?:below )?({FEET})', s)
    if m: return None, m[1]
    m = re.search(rf'(?:above|from) ({FEET})', s)
    return (m[1], None) if m else (None, None)
def tidy(s): return None if s is None else s.replace('´', '').replace(',', '')

# Control zones (3.1.4) and terminal control areas (3.1.3) of the Vancouver region.
def entries(start, stop):
    body = text[text.index('\n' + start) + 1: text.index('\n' + stop)]
    return re.findall(r'(?:^|\n)(3\.1\.\d-\d+) (.*?)(?=\n3\.1\.\d-\d+ |\Z)', body, re.S)
kind = letter = place = None
for start, stop, what in (('3.1.3 TERMINAL', '3.1.4 CONTROL', 'tca'), ('3.1.4 CONTROL', '3.1.5 TRANSP', 'zone')):
    for number, body in entries(start, stop):
        head = body.split('\n')[0]
        if re.fullmatch(r'Class [A-E]', head): letter = head[-1]; continue
        if re.fullmatch(r'.*, BC(?: M?TCA)?:', head): place = head.rstrip(':').replace(', BC', ''); continue
        if not POINT.search(body): continue
        intro = body[:POINT.search(body).start()]
        cls = re.search(r'Class ([A-E]) airspace', intro)
        low, high = heights(intro)
        about = dict(kind=what, name=place, id=number, cls=cls[1] if cls else 'E' if what == 'tca' else letter, floor=tidy(low), top=tidy(high))
        if what == 'zone' and high is None: about['top'] = '3000 AAE'       # what a control zone is unless the handbook says otherwise (1.3)
        about['low'] = feet(low) or 0
        main, *cuts = re.split(r'\nExcluding the class G airspace', body)
        main = main.split('\nNote:')[0]
        shape = Polygon(ring(main, f'{number} {place}'))
        for cut in cuts:                                                   # Class G near the ground under part of a zone
            hole = Polygon(ring(cut, f'{number} {place}, left out')); level = re.search(r'([\d,]+)´', cut)[1].replace(',', '')
            add(shape.intersection(hole), **{**about, 'floor': level, 'low': int(level)})
            shape = shape.difference(hole)
        add(shape, **about)

# Danger, restricted and advisory areas (5), and prisons and bases (6.1).
body = text[text.index('\n5.1 DANGER AREAS'):text.index('\n6.1 VANCOUVER')]
for head, rest in re.findall(r'\n(CY[DRA]1\d\d(?:\(\w\))* [^\n]*, BC[^\n]*)\n(.*?)(?=\nCY[DRA]\d{3}|\n5\.\d |\Z)', body, re.S):
    code, name = head.split(' ', 1); code, use = re.match(r'(CY[DRA]\d+)(.*)', code).groups()
    levels = [' '.join(x.split()) for x in re.findall(r'Designated Altitude – (.*?)(?=\nTime of)', rest, re.S)]
    times = [' '.join(x.split()) for x in re.findall(r'Time of Designation – (.*?)(?=\n(?:User|Controlling|Operating|Designated)|\Z)', rest, re.S)]
    where = rest.split('Designated Altitude')[0]
    low = 0 if levels[0].startswith('Surface') else feet(re.search(FEET, levels[0])[0])
    tops = re.findall(FEET, levels[0])[0 if low == 0 else 1:]              # none: no upper limit
    most = max(re.findall(FEET, ' '.join(levels)) or ['0´'], key=feet)     # some go higher at times, by NOTAM
    add(ring(where, head), kind={'D': 'danger', 'R': 'restricted', 'A': 'advisory'}[code[2]], id=code, use=use.strip('()').replace(')(', ''), name=title(re.split(r',| \(', name)[0]),
        heights=[x.replace('´', "'") for x in levels], times=times, floor=None if low == 0 else str(low), top=tidy(tops[0]) if tops else None, low=low, higher=tidy(most) if tops and feet(most) > feet(tops[0]) else None,
        notam=all('NOTAM' in t for t in times))
body = text[text.index('\n6.1 VANCOUVER') + 5:text.index('\n6.2 ')]
for number, head, rest in re.findall(r'\n(6\.1\.0-\d+) ([^\n]*)\n(.*?)(?=\n6\.1\.0-\d+ |\Z)', body, re.S):
    level = re.search(rf'Surface to ({FEET})', rest)[1]
    add(ring(re.split(r'\nExcluding|Designated Altitude', rest)[0], number + head), kind='restricted', id='', name=title(re.split(r',| \(', head)[0]), heights=[f"Surface to {level}".replace('´', "'")],
        times=['Cont'], floor=None, top=tidy(level), low=0, notam=False)

# The Washington side, from the FAA: Class B, C and D, and Class E from the ground.
for s in shapefile.Reader(glob.glob(os.path.join(faa, '**', 'Class_Airspace.shp'), recursive=True)[0]).iterShapeRecords():
    r = s.record.as_dict()
    if r['LOCAL_TYPE'] not in ('CLASS_B', 'CLASS_C', 'CLASS_D', 'CLASS_E2') or not box(*s.shape.bbox).intersects(box(-125.5, 46.9, -121.3, 49.1)): continue
    low, high = float(r['LOWER_VAL'] or 0), float(r['UPPER_VAL'] or 0)
    parts = list(s.shape.parts) + [len(s.shape.points)]
    add(Polygon(s.shape.points[parts[0]:parts[1]], [s.shape.points[a:b] for a, b in zip(parts[1:], parts[2:])]),
        kind='zone' if low <= 0 else 'tca', id=r['IDENT'], name=title(r['NAME'].split(' CLASS')[0]), cls=r['CLASS'],
        floor=None if low <= 0 else f'{low:.0f}', top=f'{high:.0f}' if high > 0 else None, low=max(0, int(low)), us=True)
# Its prohibited, restricted, alert and military operations areas.
def tag(e): return e.tag.rsplit('}', 1)[-1]
for f in sorted(glob.glob(os.path.join(saa, '**', '*, WA.xml'), recursive=True)):
    for space in (e for e in ET.parse(f).iter() if tag(e) == 'Airspace'):
        get = lambda e, t: next((x.text for x in e.iter() if tag(x) == t and x.text), None)
        name = os.path.basename(f)[:-8]
        for vol in (e for e in space.iter() if tag(e) == 'AirspaceVolume'):
            pts = [tuple(map(float, x.text.split()[:2])) for x in vol.iter() if tag(x) == 'pos']
            if len(pts) < 3:
                if any(tag(x) in ('CircleByCenterPoint', 'ArcByCenterPoint') for x in vol.iter()): problems.append(f'{name}: circle not read')
                continue
            low, high = get(vol, 'lowerLimit') or 'GND', get(vol, 'upperLimit') or ''
            level = lambda v, ref: 'FL' + v.lstrip('0') if get(vol, ref) == 'STD' else v.lstrip('0') or None
            low = 0 if low == 'GND' or not int(low) else feet(level(low, 'lowerLimitReference'))
            add(pts, kind='advisory' if name.startswith('A-') or 'MOA' in name else 'danger' if name.startswith('W-') else 'restricted', id=name.split()[0] if '-' in name.split()[0] else '', name=title(re.sub(r'^[A-Z]+-\d+\w* ', '', name)),
                floor=str(low) if low else None, top=level(high, 'upperLimitReference') if high.isdigit() else None, low=low, us=True)

json.dump({'type': 'FeatureCollection', 'effective': effective, 'next': following, 'features': features}, open(out, 'w'), ensure_ascii=False, separators=(',', ':'))
print(f'{len(features)} areas, effective {effective}, next issue {following}, {os.path.getsize(out)/1024:.0f} KB')
print('\n'.join(problems) or 'every arc and border point fits')
