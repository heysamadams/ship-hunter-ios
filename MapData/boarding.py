"""Puts the pilot boarding stations on the map's marks: a circle and a name each.
python3 -I boarding.py <map-marks.pmtiles> <new map-marks.pmtiles>
needs: pip install pmtiles mapbox-vector-tile

../ShipHunter/Map/boarding.json, which the app reads too (the Station button), holds them under the pilots' codes, with the
position as the source prints it: north, then west, in degrees, minutes and seconds. A helicopter's station has a bigger circle
than a pilot boat's. "approximate" is for one without a published position: ours comes from where the tankers were when their
pilots left, and the map says so.
Running it again replaces the ones on the map.
"""
import json, math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coast_guard import add, load, save, tiles_for
from mapbox_vector_tile.Mapbox import vector_tile_pb2

# The kind of mark, the name, the circle's radius in nautical miles (Sam's picks; no size is published) and the zoom it starts at.
# Two kinds, because the Pilot Stations switch in Settings hides all of them but the ones that are "always" there.
SWITCHED, ALWAYS = 'pilotStation', 'boarding'
BOAT = SWITCHED, 'Pilot Boarding', 0.5, 8     # further out the circle is only a crumb
HELICOPTER = SWITCHED, 'Helicopter Boarding', 1.0, 7
HELICOPTER_ALWAYS = ALWAYS, 'Helicopter Boarding', 1.0, 4

def stations():
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ShipHunter', 'Map', 'boarding.json'), encoding='utf8') as f:
        for code, station in json.load(f).items():
            n = [float(v) for v in station['position'].split()]
            assert len(n) == 6, code
            lat, lon = n[0] + n[1] / 60 + n[2] / 3600, -(n[3] + n[4] / 60 + n[5] / 3600)
            assert 46.5 < lat < 57 and -136 < lon < -122, code
            yield dict(station, code=code, lat=lat, lon=lon)

def circle(lat, lon, radius):
    """Its points, a degree and a half apart on the ring, starting and ending in the north."""
    turns = [math.radians(a * 1.5) for a in range(241)]
    return [(lon + radius / 60 * math.sin(t) / math.cos(math.radians(lat)), lat + radius / 60 * math.cos(t)) for t in turns]

def place(lon, lat, z):
    """Where a point is at this zoom, counted in tiles."""
    return (lon + 180) / 360 * 2 ** z, (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * 2 ** z

def kind(layer, feature):
    return next(layer.values[v].string_value for k, v in zip(feature.tags[::2], feature.tags[1::2]) if layer.keys[k] == 'k')

def add_line(tile, props, line):
    """A line in the layer `marks`. It goes in as a point first, so the names and values are stored the same way."""
    add(tile, 'marks', props, *line[0])
    feature = next(l for l in tile.layers if l.name == 'marks').features[-1]
    feature.type = 2
    feature.geometry.append((len(line) - 1) << 3 | 2)
    for (ax, ay), (bx, by) in zip(line, line[1:]):
        feature.geometry.extend((v << 1) ^ (v >> 31) for v in (bx - ax, by - ay))

def main(marks, out):
    added = list(stations())
    tiles, header, about = load(marks)
    ours = [k + end for k in (SWITCHED, ALWAYS) for end in ('', 'Name')]
    for tile in tiles.values():
        for layer in tile.layers:
            for feature in [f for f in layer.features if kind(layer, f) in ours]: layer.features.remove(feature)
    for s in added:
        mark, title, radius, first_zoom = (HELICOPTER_ALWAYS if s.get('always') else HELICOPTER) if s.get('helicopter') else BOAT
        if s.get('approximate'): title += ' (Approx.)'
        ring = circle(s['lat'], s['lon'], radius)
        for z in range(first_zoom, header['max_zoom'] + 1):
            spots = [place(*p, z) for p in ring]
            # The whole ring goes into each tile it touches, so its dashes meet at the tiles' edges.
            for tx, ty in sorted({(int(x), int(y)) for x, y in spots}):
                line = [(round((x - tx) * 4096), round((y - ty) * 4096)) for x, y in spots]
                line = [p for i, p in enumerate(line) if i == 0 or p != line[i - 1]]
                add_line(tiles.setdefault((z, tx, ty), vector_tile_pb2.tile()), {'k': mark, 'code': s['code']}, line)
            name = {'k': mark + 'Name', 'name': title, 'code': s['code'], **({'season': s['season']} if 'season' in s else {})}
            for zxy, px, py in tiles_for(s['lon'], s['lat'], z):
                add(tiles.setdefault(zxy, vector_tile_pb2.tile()), 'marks', name, px, py)
    about['vector_layers'][0]['fields'].update({'name': 'String', 'code': 'String', 'season': 'String'})
    save(out, tiles, header, about, added)
    print(f'{len(added)} pilot boarding stations')

if __name__ == '__main__': main(*sys.argv[1:])
