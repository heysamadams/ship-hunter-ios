"""Draws the map the way the app does (same engine, the app's own files), to look at without an iPad.
python3 -I preview.py <out.png> <lon> <lat> <zoom> [turn] [night] [airspace] [waypoints | lanewaypoints]      needs: pip install pymgl
"""
import json,os,re,shutil,sys,tempfile
from pymgl import Map

here = os.path.dirname(os.path.abspath(__file__))
app = os.path.join(here, '..', 'ShipHunter', 'Map')
out, lon, lat, zoom = sys.argv[1], *map(float, sys.argv[2:5])
turn = float(sys.argv[5]) if sys.argv[5:] and sys.argv[5] not in ('night', 'airspace', 'waypoints', 'lanewaypoints') else 0
night = 'night' in sys.argv

# Like in the built app: every file side by side in a folder with a space in its name.
bundle = os.path.join(tempfile.mkdtemp(), 'Ship Hunter.app')
os.makedirs(bundle)
for folder, _, files in os.walk(app):
    for f in files:
        if not f.endswith('.swift'): os.symlink(os.path.abspath(os.path.join(folder, f)), os.path.join(bundle, f))

style = json.loads(open(os.path.join(bundle, 'chart-style.json'), encoding='utf8').read()
                   .replace('{app}/', 'file://' + bundle.replace(' ', '%20') + '/'))
layers = {l['id']: l for l in style['layers']}
swift = open(os.path.join(app, 'Chart.swift'), encoding='utf8').read()
if night:   # what MapController.applyAppearance does
    for k, lo, hi, sat in re.findall(r'"(\w+)": \(min: ([\d.]+), max: ([\d.]+), saturation: ([-\d.]+)\)', swift):
        layers[k]['paint'].update({'raster-brightness-min': float(lo), 'raster-brightness-max': float(hi), 'raster-saturation': float(sat), 'raster-hue-rotate': 180})
for name, day, dark, halo in re.findall(r'Paint\(layer: "(\w+)", day: "(#\w+)", night: "(#\w+)"(.*)\)', swift):
    l = layers[name]; p = l['paint']; halos = re.findall(r'#\w+', halo)
    key = {'symbol': 'text-color', 'line': 'line-color', 'fill': 'fill-color', 'background': 'background-color'}[l['type']]
    if p[key].upper() != day.upper(): print('day colour differs from chart-style.json:', name, p[key], day)
    p[key] = dark if night else day
    if halos: p['text-halo-color'] = halos[night]
for name, d, n in re.findall(r'"(\w+)": \(day: ([\d.]+), night: ([\d.]+)\)', swift):
    if layers[name]['paint']['fill-opacity'] != float(d): print('day opacity differs from chart-style.json:', name)
    layers[name]['paint']['fill-opacity'] = float(n if night else d)
twins = dict(re.findall(r'"(\w+)": "(\w+)"', re.search(r'nightSymbols = \[([^\]]*)\]', swift)[1]))
for dark, light in twins.items():
    layers[dark]['layout']['visibility'], layers[light]['layout']['visibility'] = ('none', 'visible') if night else ('visible', 'none')
for name in re.findall(r'"(\w+)"', ' '.join(re.findall(r'(?:laneLayers|seamarkLayers|pilotStationLayers|airspaceLayers|depthLayers|reliefLayers|nightSymbols) = \[([^\]]*)\]', swift))):
    if name not in layers: print('no such layer in chart-style.json:', name)
if 'airspace' in sys.argv:   # off to start with
    for name, l in layers.items():
        if name.startswith('airspace'): l['layout']['visibility'] = 'visible'
if 'waypoints' in sys.argv or 'lanewaypoints' in sys.argv: layers['waypointsLane']['layout']['visibility'] = 'visible'
if 'waypoints' in sys.argv: layers['waypointsOther']['layout']['visibility'] = 'visible'
with Map(json.dumps(style), 744, 1133, 2, lon, lat, zoom, provider=None) as m:
    m.setBearing(turn)
    open(out, 'wb').write(m.renderPNG())
shutil.rmtree(os.path.dirname(bundle))
