"""Adds the Canadian Coast Guard's lights and lit buoys to the map's marks.
python3 -I coast_guard.py <pacvolumee.pdf> <map-marks.pmtiles> <new map-marks.pmtiles>
needs: pip install pdfplumber pmtiles mapbox-vector-tile

It reads the List of Lights, Buoys and Fog Signals, Pacific Coast, and pairs its lights with the ones already on the map.
Where both have the same light, the Coast Guard's position and colour win and the old mark goes, so nothing shows twice.
Its marks carry cg=1, so running this again on the app's own file with a newer list replaces them.

The list is a table. In it, slanted names are buoys, bold names are lights seen from 15 nautical miles or more, and the
rest are other lights. A row starts at its number in the first column and holds one position, to a tenth of a second.
"""
import collections, gzip, json, math, re, sys
import pdfplumber
from mapbox_vector_tile.Mapbox import vector_tile_pb2
from pmtiles.reader import MmapSource, Reader, all_tiles
from pmtiles.tile import zxy_to_tileid
from pmtiles.writer import Writer

# Left edge of each column, in points.
COLUMNS = {'no': 0, 'name': 88, 'place': 166, 'light': 234, 'height': 300, 'range': 334, 'what': 366, 'remarks': 461}
NUMBER = re.compile(r'\d{1,3}(\.\d{1,4})?$')
LIGHT_COLOURS = {'W': 'white', 'R': 'red', 'G': 'green', 'Y': 'yellow'}
PAINT = ('red', 'green', 'yellow', 'white', 'black', 'orange')
SHAPES = ('pillar', 'spar', 'can', 'conical', 'spherical', 'cylindrical', 'barrel')

def column(x):
    return [c for c, left in COLUMNS.items() if x >= left][-1]

def degrees(words, i):
    d, m, s = int(words[i]), int(words[i + 1]), float(words[i + 2])
    assert m < 60 and s < 60, words
    return d + m / 60 + s / 3600

def read(path):
    rows, problems = [], []
    with pdfplumber.open(path) as pdf:
        for page in pdf.pages:
            text = page.extract_text() or ''
            if 'Characteristics' not in text or 'Reading the Tables' in text: continue
            # Small type under the column titles is the table; titles of areas are larger.
            words = [w for w in page.extract_words(extra_attrs=['fontname', 'size']) if 6.5 < w['size'] < 7.5 and w['top'] > 106]
            starts = sorted(w['top'] for w in words if column(w['x0']) == 'no' and NUMBER.match(w['text']))
            for n, top in enumerate(starts):
                end = starts[n + 1] if n + 1 < len(starts) else 740
                cells = collections.defaultdict(list)
                for w in words:
                    if top - 1.5 <= w['top'] < end - 1.5: cells[column(w['x0'])].append(w)
                line = {c: ' '.join(w['text'] for w in ws) for c, ws in cells.items()}
                row = {'no': cells['no'][0]['text'], 'name': line.get('name', '').split(' Racon')[0], 'page': page.page_number}
                place = re.search(r'(\d\d) (\d\d) (\d\d\.\d) (1\d\d) (\d\d) (\d\d\.\d)', line.get('place', ''))
                if not place:
                    problems.append((row, line)); continue
                p = place.groups()
                row['lat'], row['lon'] = round(degrees(p, 0), 6), round(-degrees(p, 3), 6)
                font = cells['name'][0]['fontname'] if cells['name'] else ''
                row['buoy'] = 'Italic' in font or 'Oblique' in font
                row['major'] = 'Bold' in font and not row['buoy']
                row['lights'] = [LIGHT_COLOURS[w['text']] for w in cells['light'] if w['text'] in LIGHT_COLOURS]
                row['light'], row['range'] = line.get('light', ''), line.get('range', '')
                row['what'], row['remarks'] = line.get('what', ''), line.get('remarks', '')
                second = re.search(r'Secondary light: \S+ ([WRGY])\b', row['remarks'])
                if not row['lights'] and second: row['lights'] = [LIGHT_COLOURS[second[1]]]
                if row['buoy']:
                    look = row['what'].lower()
                    row['shape'] = next((s for s in SHAPES if re.search(rf'\b{s}\b', look)), '')
                    before = look.split(row['shape'])[0] if row['shape'] else look
                    painted = re.search(r'marked “([^”]+)”', row['what'])
                    row['painted'] = re.sub(r'\s', '', painted[1]) if painted else None
                    row['paint'] = [c for c in re.findall(r'[a-z]+', before) if c in PAINT]
                rows.append(row)
    return rows, problems

# Numbers of the coast and the rivers ships use. The rest are lakes inland, where some lights are taken in for the winter.
COAST = (66, 812.99)
KINDS = ('light', 'beacon', 'buoy')
FIRST_ZOOM = 9      # chart-style.json draws no lights or buoys further out
# One link, because the map's (i) button lists each piece of text on its own line. Settings › About has the full credit.
CREDIT = ('<a href="https://www.canada.ca/en/canadian-coast-guard/corporate/publications/open-information-licence.html">'
          'Lights: Canadian Coast Guard Open Information Licence</a>')

def metres(a, b):
    return math.hypot((a['lat'] - b['lat']) * 111320, (a['lon'] - b['lon']) * 111320 * math.cos(math.radians(a['lat'])))

def names(row):
    """A buoy's short name, as painted on it (TA), and where it is (Roberts Bank). Weather buoys go by their place."""
    painted = row['painted']
    place = re.split(r'\s+(?:-\s+)?(?:(?:North|East|South|West) Cardinal|Cautionary|[Bb]ifurcation|ODAS|Speed Control|Traffic Scheme|light)\b',
                     row['name'])[0]
    if 'ODAS' in row['what']: return {'name': place}
    number = re.search(r'#\d+$', row['name'])
    if not painted and number: painted = number[0]
    return {'name': painted, 'place': place} if painted else {'name': place}

def mark(row):
    """What the map draws for a row, in the same words as marks.py. None for a virtual aid: nothing is there to see."""
    if '(V' in row['name']: return None
    colours = row['lights']
    flare = 'white' if 'white' in colours else colours[0] if colours else None
    if row['buoy']:
        shape = 'super' if 'ODAS' in row['what'] else row['shape'] or 'pillar'      # ODAS: the big weather buoys
        out = {'k': 'buoy', 'icon': f"buoy-{shape}-{'_'.join(row['paint']) or 'yellow'}", **names(row)}
    else:
        major = row['major'] and 'range light' not in row['name']   # range lights are bright along one line only
        out = {'k': 'light', 'icon': 'light-major' if major else 'light'}
        if major: out['major'] = 1
        flare = flare or 'white'
    if flare: out['flare'] = flare
    return out

def points(layer, z, x, y, kinds=KINDS):
    """Each point of these kinds in a tile's layer, with its place on earth."""
    for feature in layer.features:
        if feature.type != 1: continue
        if feature.geometry[0] != 9: raise ValueError('more than one point in a mark')
        px, py = ((v >> 1) ^ -(v & 1) for v in feature.geometry[1:3])
        p = {layer.keys[k]: layer.values[v] for k, v in zip(feature.tags[::2], feature.tags[1::2])}
        p = {k: v.string_value or v.uint_value or v.sint_value or v.int_value or v.double_value for k, v in p.items()}
        if p['k'] not in kinds: continue
        p['lon'] = (x + px / layer.extent) / 2 ** z * 360 - 180
        p['lat'] = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * (y + py / layer.extent) / 2 ** z))))
        yield feature, p

def pair(rows, old):
    """Which old mark is which row: the closest first, each used once."""
    def alone(row, o):
        return (not any(q is not o and q['k'] in KINDS and metres(row, q) < 1000 for q in old) and
                not any(q is not row and metres(q, o) < 1000 for q in rows))
    def same(row, o, far):
        if row['mark']['k'] == 'buoy':
            return o['k'] == 'buoy' and (o.get('name') == row['painted'] and far < 5000 or far < 60 or
                far < 250 and o['icon'].split('-')[-1] == row['mark']['icon'].split('-')[-1] or far < 500 and alone(row, o))
        if o['k'] == 'buoy': return far < 25    # a light on shore that the old map has as a buoy
        if o['k'] == 'beacon': return far < 60
        return far < 60 or far < 250 and (o.get('flare') in row['lights'] or alone(row, o))
    near = sorted((metres(r, o), i, j) for i, r in enumerate(rows) for j, o in enumerate(old)
                  if abs(r['lat'] - o['lat']) < .05 and abs(r['lon'] - o['lon']) < .08)
    partner, used = {}, set()
    for far, i, j in near:
        if i in partner or j in used or not same(rows[i], old[j], far): continue
        partner[i] = j; used.add(j)
    return partner

def name_lighthouses(rows, old, gone):
    """Names the lights in lighthouses.json. Old marks that get or lose a name are taken off and put back; those come back as extra rows."""
    here = re.sub(r'[^/]*$', '', __file__)
    left = [o for o in old if o['k'] != 'buoy' and not any(o is g for g in gone)]
    named = {}
    for house in json.load(open(here + 'lighthouses.json', encoding='utf8')):
        lights = [(metres(house, x), i, x) for i, x in enumerate([r for r in rows if r['mark']['k'] != 'buoy'] + left)]
        far, _, x = min(lights)
        if far < 250 and 'mark' in x: x['mark']['name'] = house['name']
        elif far < 250: named[id(x)] = house['name']
        elif 'light' in house:      # not on the map yet; without a colour it is a tower whose light is out
            kind = {'k': 'light', 'icon': 'light', 'flare': house['light']} if house['light'] else {'k': 'beacon', 'icon': 'beacon'}
            rows.append(dict(house, mark=dict(kind, name=house['name'])))
        else: print('no light on the map for', house['name'])
    again = [o for o in left if id(o) in named or 'name' in o]
    gone += again
    return [dict(lat=o['lat'], lon=o['lon'], mark=dict({k: v for k, v in o.items() if k not in ('lat', 'lon', 'name')},
                                                       **({'name': named[id(o)]} if id(o) in named else {}))) for o in again]

def add(tile, name, props, px, py):
    layer = next((l for l in tile.layers if l.name == name), None)
    if layer is None: layer = tile.layers.add(name=name, version=2, extent=4096)
    feature = layer.features.add(type=1, geometry=[9] + [(v << 1) ^ (v >> 31) for v in (px, py)])
    for key, value in props.items():
        if key not in layer.keys: layer.keys.append(key)
        v = vector_tile_pb2.tile.value()
        if isinstance(value, str): v.string_value = value
        else: v.uint_value = value
        if v not in layer.values: layer.values.append(v)
        feature.tags.extend((list(layer.keys).index(key), list(layer.values).index(v)))

def tiles_for(lon, lat, z, edge=80):
    """The tile a point is in, and the ones it is within a few pixels of, so a symbol on the edge isn't cut."""
    x = (lon + 180) / 360 * 2 ** z
    y = (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * 2 ** z
    for tx in {int(x + d / 4096) for d in (-edge, edge)}:
        for ty in {int(y + d / 4096) for d in (-edge, edge)}:
            yield (z, tx, ty), round((x - tx) * 4096), round((y - ty) * 4096)

def load(path):
    """All tiles of a map file, opened up, with its header and its description."""
    with open(path, 'rb') as f:
        source = MmapSource(f); reader = Reader(source)
        tiles = {}
        for zxy, data in all_tiles(source):
            tiles[zxy] = vector_tile_pb2.tile(); tiles[zxy].ParseFromString(gzip.decompress(data))
        return tiles, reader.header(), reader.metadata()

def save(path, tiles, header, about, added):
    """Writes the tiles as a map file. Its bounds grow to hold the added points."""
    header = {k: v for k, v in header.items() if not k.endswith(('_offset', '_length', '_count'))}
    for side, edge in (('lon', min), ('lat', min), ('lon', max), ('lat', max)):
        key = f'{edge.__name__}_{side}_e7'
        header[key] = edge([header[key]] + [round(r[side] * 1e7) for r in added])
    about.pop('tilestats', None)
    with open(path, 'wb') as f:
        writer = Writer(f)
        for zxy in sorted(tiles, key=lambda t: zxy_to_tileid(*t)):
            if any(layer.features for layer in tiles[zxy].layers):
                writer.write_tile(zxy_to_tileid(*zxy), gzip.compress(tiles[zxy].SerializeToString(), mtime=0))
        writer.finalize(header, about)

def main(pdf, marks, out):
    listed, problems = read(pdf)
    for row, line in problems: print('no position:', row, line)
    rows = [dict(r, mark=dict(mark(r), cg=1)) for r in listed if COAST[0] <= float(r['no']) <= COAST[1] and mark(r)]
    tiles, header, about = load(marks)
    top = header['max_zoom']
    old = {}
    for (z, x, y), tile in tiles.items():
        if z != top: continue
        for layer in tile.layers:
            for _, p in points(layer, z, x, y): old[(p['k'], round(p['lon'], 5), round(p['lat'], 5))] = p
    old = list(old.values())
    partner = pair(rows, old)
    for i, j in partner.items():    # lighthouses the map already draws large stay large
        if old[j].get('major') and rows[i]['mark']['k'] == 'light': rows[i]['mark'].update(icon='light-major', major=1)
    gone = [old[j] for j in partner.values()] + [o for o in old if o.get('cg')]
    gone += [o for o in old if o['k'] == 'light' and o not in gone and     # the old map had some lights twice
             any(r['mark']['k'] == 'light' and o.get('flare') in r['lights'] and metres(r, o) < 25 for r in rows)]
    rows += name_lighthouses(rows, old, gone)
    for (z, x, y), tile in tiles.items():
        pixel = 40075017 * math.cos(math.radians(50)) / 2 ** z / 4096
        for layer in tile.layers:
            for feature, p in list(points(layer, z, x, y)):
                if any(p['k'] == g['k'] and p.get('icon') == g.get('icon') and metres(p, g) < 2 * pixel for g in gone):
                    layer.features.remove(feature)
    for r in rows:
        for z in range(FIRST_ZOOM, top + 1):
            for zxy, px, py in tiles_for(r['lon'], r['lat'], z):
                add(tiles.setdefault(zxy, vector_tile_pb2.tile()), 'marks', r['mark'], px, py)
    if CREDIT not in about['attribution']: about['attribution'] += ' ' + CREDIT
    about['vector_layers'][0]['fields'].update(cg='Number', name='String', place='String')
    save(out, tiles, header, about, rows)
    symbols = json.load(open(re.sub(r'[^/]*$', '', __file__) + '../ShipHunter/Map/Files/map-symbols.json'))
    for icon in sorted({r['mark']['icon'] for r in rows} - set(symbols)): print('no such symbol:', icon)
    kinds = collections.Counter(r['mark']['k'] for r in rows if r['mark'].get('cg'))
    print(f"{kinds['light']} lights and {kinds['buoy']} buoys in the list; {len(partner)} of them were on the map already")

if __name__ == '__main__': main(*sys.argv[1:])
