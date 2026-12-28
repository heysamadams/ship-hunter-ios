"""Picks the aviation waypoints for the map out of a list of VFR checkpoints: the ones over water, islands and the shore.
python3 -I waypoints.py vfr_checkpoints.kml
needs: pip install pmtiles mapbox-vector-tile shapely pyproj

Writes ../ShipHunter/Map/waypoints.json. The coast and the shipping lanes come from the app's own map, so what it counts as water
and as a lane is what the map shows. `lane` marks the waypoints for the choice Shipping Lanes.
"""
import gzip, json, math, os, sys
import xml.etree.ElementTree as ET
import mapbox_vector_tile
from pmtiles.reader import MmapSource, Reader
from pyproj import Transformer
from shapely import make_valid, transform, union_all
from shapely.geometry import Point, box, shape

NM = 1852
LANE = 1.5          # nm from the edge of a shipping lane (Sam)
LANE_TOO = {'TERRA-NOVA', 'GARRY_POINT'}     # further from a lane, but wanted with those near one (Sam)
SHORE = 0.5         # nm from the sea: on the mainland or Vancouver Island a waypoint this close still counts as on the shore
BIG_LAND = 100      # square nm: a smaller piece of land is an island, where every waypoint counts. Salt Spring Island has 54.
INLAND = {'91_INTERCHANGE'}     # a highway junction that happens to be next to Mud Bay
COAST_ZOOM, LANE_ZOOM = 11, 12

here = os.path.dirname(os.path.abspath(__file__))
app = os.path.join(here, '..', 'ShipHunter', 'Map')

def tile_at(lon, lat, z):
    return (lon + 180) / 360 * 2 ** z, (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * 2 ** z

def shapes(name, layer, z, west, south, east, north, wanted):
    """The wanted shapes of a layer, in degrees, cut off at their tile's edge."""
    with open(os.path.join(app, 'Files', name), 'rb') as f:
        reader = Reader(MmapSource(f))
        (x0, y1), (x1, y0) = tile_at(west, south, z), tile_at(east, north, z)
        for x in range(int(x0), int(x1) + 1):
            for y in range(int(y0), int(y1) + 1):
                data = reader.get(z, x, y)
                if not data: continue
                if data[:2] == b'\x1f\x8b': data = gzip.decompress(data)
                found = mapbox_vector_tile.decode(data, default_options={'y_coord_down': True}).get(layer)
                if not found: continue
                size = found['extent']
                def degrees(points):
                    return [((x + px / size) / 2 ** z * 360 - 180,
                             math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * (y + py / size) / 2 ** z))))) for px, py in points]
                for feature in found['features']:
                    if not wanted(feature): continue
                    s = make_valid(shape(feature['geometry'])).intersection(box(0, 0, size, size))
                    if not s.is_empty: yield transform(s, degrees)

def main(kml):
    ns = {'k': 'http://www.opengis.net/kml/2.2'}
    points = []
    for p in ET.parse(kml).iterfind('.//k:Placemark', ns):
        lon, lat = map(float, p.findtext('.//k:coordinates', None, ns).split(',')[:2])
        points.append((p.findtext('k:name', None, ns), p.findtext('k:description', None, ns), lon, lat))
    lons, lats = [p[2] for p in points], [p[3] for p in points]
    around = min(lons) - .3, min(lats) - .2, max(lons) + .3, max(lats) + .2
    flat = Transformer.from_crs('EPSG:4326', f'+proj=aeqd +lat_0={sum(lats) / len(lats)} +lon_0={sum(lons) / len(lons)}', always_xy=True)
    def metres(s): return transform(s, lambda c: list(zip(*flat.transform(c[:, 0], c[:, 1]))))
    # A metre extra closes the seams between the tiles.
    land = union_all([metres(s).buffer(1) for s in shapes('map-base.pmtiles', 'earth', COAST_ZOOM, *around,
                                                          lambda f: 'Polygon' in f['geometry']['type'])]).geoms
    lanes = union_all([metres(s) for s in shapes('map-marks.pmtiles', 'marks', LANE_ZOOM, *around,
                                                 lambda f: f['properties'].get('k') in ('edge', 'zone'))])
    kept, dropped = [], []
    for name, code, lon, lat in points:
        spot = metres(Point(lon, lat))
        ground = next((g for g in land if g.contains(spot)), None)
        shore = spot.distance(ground.boundary) / NM if ground else 0
        if name in INLAND or ground and ground.area > BIG_LAND * NM ** 2 and shore > SHORE:
            dropped.append(name)
            continue
        away = spot.distance(lanes) / NM
        kept.append({'type': 'Feature', 'properties': {'name': name.replace('_', ' '), 'code': code, 'lane': round(away, 1) <= LANE or name in LANE_TOO},
                     'geometry': {'type': 'Point', 'coordinates': [round(lon, 5), round(lat, 5)]}})
        print(f'{name:18}{away:6.2f} nm from a lane', '  shore' if ground and shore <= SHORE and ground.area > BIG_LAND * NM ** 2 else '')
    with open(os.path.join(app, 'waypoints.json'), 'w', encoding='utf8') as f:
        f.write('{"type": "FeatureCollection", "features": [\n' + ',\n'.join(json.dumps(k) for k in kept) + '\n]}\n')
    print(len(kept), 'waypoints,', sum(k['properties']['lane'] for k in kept), 'near a lane. Inland, left out:', len(dropped), ', '.join(dropped))

if __name__ == '__main__': main(*sys.argv[1:])
