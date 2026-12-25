"""Adds island names around Prince Rupert to the map's marks, from the official lists of Canada and the U.S.
python3 -I islands.py <cgn_bc_csv_eng.csv> <DomesticNames_AK.txt> <map-base.pmtiles> <map-marks.pmtiles> <new map-marks.pmtiles>
needs: pip install pmtiles mapbox-vector-tile

map-base.pmtiles has only some of the islands' names there, and shows many of them only when zoomed far in. This adds the ones
it lacks, and shows the better known ones it does have sooner: those marks stop (`until`) at the zoom where its own name starts.
Running it again replaces the names it added before.
"""
import csv, gzip, math, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coast_guard import add, load, metres, save, tiles_for
from mapbox_vector_tile.Mapbox import vector_tile_pb2
from pmtiles.reader import MmapSource, all_tiles

PRINCE_RUPERT = {'lat': 54.315, 'lon': -130.32}
REACH = 50 * 1852
FIRST_ZOOM = 10     # where the names start
CREDIT = '<a href="https://open.canada.ca/en/open-government-licence-canada">Island names: Open Government Licence – Canada</a>'

def near(place, reach=REACH):
    return metres(place, PRINCE_RUPERT) <= reach

def corner(z, x, y):
    """Where a tile's top left corner is on earth."""
    return {'lon': x / 2 ** z * 360 - 180, 'lat': math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / 2 ** z))))}

def canada(path):
    for r in csv.DictReader(open(path, encoding='utf-8-sig')):
        if r['Concise Code'] == 'ISL':
            yield {'name': r['Geographical Name'], 'lat': float(r['Latitude']), 'lon': float(r['Longitude']),
                   'small': int(r['Relevance at Scale']) < 250000}      # not on maps of 1:250,000: gives way to the others

def alaska(path):
    """The U.S. list doesn't say how well known an island is, so those called a rock count as small."""
    for r in csv.DictReader(open(path, encoding='utf-8-sig'), delimiter='|', quoting=csv.QUOTE_NONE):
        if r['feature_class'] == 'Island':
            yield {'name': r['feature_name'], 'lat': float(r['prim_lat_dec']), 'lon': float(r['prim_long_dec']),
                   'small': bool(re.search(r'\bRocks?$', r['feature_name']))}

def on_base(path):
    """The island names in map-base.pmtiles around Prince Rupert, each with the first zoom it shows at."""
    names = []
    with open(path, 'rb') as f:
        for (z, x, y), data in all_tiles(MmapSource(f)):    # much quicker than asking for the tiles one by one
            if z < 6 or not near(corner(z, x + .5, y + .5), REACH * 1.3 + 40075017 / 2 ** z): continue
            tile = vector_tile_pb2.tile(); tile.ParseFromString(gzip.decompress(data))
            for layer in tile.layers:
                if layer.name != 'earth': continue
                for feature in layer.features:
                    if feature.type != 1: continue
                    p = {layer.keys[k]: layer.values[v].string_value for k, v in zip(feature.tags[::2], feature.tags[1::2])}
                    px, py = ((v >> 1) ^ -(v & 1) for v in feature.geometry[1:3])
                    names.append({'name': p.get('name:en') or p.get('name'), 'zoom': z,
                                  **corner(z, x + px / layer.extent, y + py / layer.extent)})
    return names

def main(cgn, gnis, base, marks, out):
    islands = [i for i in [*canada(cgn), *alaska(gnis)] if near(i)]
    shown = on_base(base)
    for i in islands: i['from'] = FIRST_ZOOM
    for i in islands:
        zooms = [b['zoom'] for b in shown if b['name'] == i['name'] and metres(b, i) < 20000]
        i['on map'] = bool(zooms)
        if zooms: i['until'] = min(zooms)
        # Some groups are listed at the spot of one of their islands: first the group's name shows, then, one zoom in, the island's.
        for group in islands:
            if group is not i and group['name'].endswith(i['name'].split()[-2] + ' Islands') and metres(group, i) < 100:
                group['until'] = i['from'] = FIRST_ZOOM + 1
    added = [i for i in islands if i['from'] < i.get('until', 99)]
    tiles, header, about = load(marks)
    for tile in tiles.values():
        for layer in tile.layers:
            kind = list(layer.keys).index('k')
            for feature in [f for f in layer.features if layer.values[dict(zip(f.tags[::2], f.tags[1::2]))[kind]].string_value == 'island']:
                layer.features.remove(feature)
    for i in added:
        mark = {'k': 'island', 'name': i['name'], **({'small': 1} if i['small'] else {}), **({'until': i['until']} if 'until' in i else {})}
        for z in range(i['from'], min(header['max_zoom'], i.get('until', 99) - 1) + 1):
            for zxy, px, py in tiles_for(i['lon'], i['lat'], z):
                add(tiles.setdefault(zxy, vector_tile_pb2.tile()), 'marks', mark, px, py)
    if CREDIT not in about['attribution']: about['attribution'] += ' ' + CREDIT
    about['vector_layers'][0]['fields'].update({'name': 'String', 'small': 'Number', 'until': 'Number'})
    about['vector_layers'][0]['fields'].pop('from', None)
    save(out, tiles, header, about, added)
    print(f"{len(islands)} islands within 50 nm: {sum(not i['on map'] for i in islands)} weren't on the map, "
          f"{sum(i['on map'] for i in added)} of the others now show sooner")

if __name__ == '__main__': main(*sys.argv[1:])
