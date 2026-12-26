"""Puts the official ship anchorages on the map's marks, with their codes.
python3 -I anchorages.py <map-marks.pmtiles> <new map-marks.pmtiles>
needs: pip install pmtiles mapbox-vector-tile

../ShipHunter/Map/anchorages.json, which the app reads too ("English Bay E04" in the ship panel), holds them by area, under the short codes the pilots use, with each position as its source prints it:
north, then west, in degrees and minutes, or in degrees, minutes and seconds.
The map's older anchorages have no names, and some are out of date. Those near an official one go, so nothing shows twice.
Running it again replaces the ones it added before.
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coast_guard import add, load, metres, points, save, tiles_for
from mapbox_vector_tile.Mapbox import vector_tile_pb2

FIRST_ZOOM = 10     # where the map starts to show anchorages
SAME = 2000         # metres. The old marks of a bay lie within this of its official ones; the next harbour's are much further

def official():
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ShipHunter', 'Map', 'anchorages.json'), encoding='utf8') as f:
        for area, places in json.load(f).items():
            for name, position in places.items():
                numbers = [float(n) for n in position.split()]
                half = len(numbers) // 2
                north, west = (sum(n / 60 ** i for i, n in enumerate(part)) for part in (numbers[:half], numbers[half:]))
                assert half in (2, 3) and 46 < north < 57 and 122 < west < 136, (area, name)
                yield {'area': area, 'name': name, 'lat': north, 'lon': -west}

def main(marks, out):
    anchorages = list(official())
    tiles, header, about = load(marks)
    gone = set()
    for zxy, tile in tiles.items():
        for layer in tile.layers:
            for feature, p in list(points(layer, *zxy, kinds=('anchor',))):
                if 'name' not in p and min(metres(p, a) for a in anchorages) > SAME: continue
                layer.features.remove(feature)
                if 'name' not in p and zxy[0] == header['max_zoom']: gone.add((round(p['lat'], 4), round(p['lon'], 4)))
    for a in anchorages:
        for z in range(FIRST_ZOOM, header['max_zoom'] + 1):
            for zxy, px, py in tiles_for(a['lon'], a['lat'], z):
                add(tiles.setdefault(zxy, vector_tile_pb2.tile()), 'marks', {'k': 'anchor', 'name': a['name']}, px, py)
    about['vector_layers'][0]['fields']['name'] = 'String'
    save(out, tiles, header, about, anchorages)
    print(f'{len(anchorages)} official anchorages; {len(gone)} without a name taken off')

if __name__ == '__main__': main(*sys.argv[1:])
