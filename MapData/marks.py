"""Shipping lanes, buoys, lights, marinas and anchorages out of OpenStreetMap, plus the helicopter boarding station."""
import json,math,re,sys
from shapely.geometry import shape
SHAPE={'barrel':'can','super-buoy':'super','disc':'spherical','pillar':'pillar','can':'can','conical':'conical','spherical':'spherical','spar':'spar'}
COL={'red','green','yellow','white','black','orange'}
out=[]; seen=set(); combos=set()
def add(k,g,**p): out.append({'type':'Feature','properties':{'k':k,**{a:b for a,b in p.items() if b is not None}},'geometry':g})
def cols(v,default):
    c=[x.strip() for x in (v or '').replace(',',';').split(';')]; c=[x for x in c if x in COL]; return ';'.join(c) or default
KIND=re.compile(r'(?i)\s*\b(lighted|light|bell|gong|whistle|cautionary|(north|east|south|west) cardinal|bifurcation|junction|odas|research|environmental|danger|traffic (lane|separation|scheme)|shoal warning)\b.*')
def buoy_name(p):
    """What is painted on a buoy (RA), and where it is (Rosario Strait), out of names like "Rosario Strait Traffic Lane Separation Buoy RA."."""
    both=[p[k].split(';')[0].strip(' .') for k in ('seamark:name','name') if p.get(k)]
    t=next((x for x in both if 'ODAS' in x),None) or next((x for x in reversed(both) if 'uoy' in x),None) or (both[0] if both else p.get('ref') or '')
    first=re.match(r'(\w{1,4}) - (.+)',t)
    if first: return {'name':first[1],'place':KIND.sub('',re.sub(r'(?i)\s*buoy.*','',first[2])) or None}
    m=re.match(r'(?i)(.*?)\s*\bbuoy\s*(\S*)$',t)
    if not m: return {'name':t or None}
    place=KIND.sub('',m[1]) or None
    return {'name':place} if 'ODAS' in t or not m[2] else {'name':m[2],'place':place}
def flare(p):
    for k in ('seamark:light:colour','seamark:light:1:colour','seamark:light:2:colour'):
        v=(p.get(k) or '').split(';')[0]
        if v in ('red','green','white','yellow'): return v
        if v: return 'white'
    return None
for l in open(sys.argv[1]):
    d=json.loads(l); p=d['properties']; t=p.get('seamark:type'); g=d['geometry']; kind=g['type']; i=(p['@type'],p['@id'])
    if not t: continue
    pt=g if kind=='Point' else None
    def centre():
        c=shape(g).representative_point(); return {'type':'Point','coordinates':[round(c.x,6),round(c.y,6)]}
    once=lambda k:(i+(k,)) not in seen and not seen.add(i+(k,))
    if t=='separation_zone' and kind=='MultiPolygon': add('zone',g)
    elif t in ('separation_boundary','separation_line','precautionary_area','separation_crossing','separation_roundabout') and kind=='LineString': add('edge',g)
    elif t=='separation_lane' and kind=='LineString': add('lane',g)
    elif t.startswith('buoy_') and pt:
        s=SHAPE.get(p.get(f'seamark:{t}:shape'),'pillar'); c=cols(p.get(f'seamark:{t}:colour'),{'buoy_lateral':{'port':'green','starboard':'red'}.get(p.get(f'seamark:{t}:category'),'red'),'buoy_cardinal':'yellow;black','buoy_isolated_danger':'black;red;black','buoy_safe_water':'red;white'}.get(t,'yellow'))
        combos.add((s,c)); add('buoy',pt,**buoy_name(p),icon='buoy-'+s+'-'+c.replace(';','_'),flare=flare(p),small=1 if t=='buoy_special_purpose' and s in ('can','spherical') and 'orange' in c else None)
    elif t.startswith('beacon_') and pt:
        c=cols(p.get(f'seamark:{t}:colour'),'').split(';')[0]
        if t=='beacon_lateral' and not c: c={'port':'green','starboard':'red'}.get(p.get(f'seamark:{t}:category'),'')
        f=flare(p); add('beacon',pt,icon='beacon-'+c if c in ('red','green') else 'beacon',flare=f)
    elif t in ('light_minor','light_major') or (t=='landmark' and flare(p)):
        if once('light'): add('light',pt or centre(),major=1 if t=='light_major' else None,icon='light-major' if t=='light_major' else 'light',flare=flare(p) or 'white')
    elif t=='harbour' and str(p.get('seamark:harbour:category','')).startswith('marina'):
        if once('marina'): add('marina',pt or centre())
    elif t in ('anchorage','anchor_berth'):
        if once('anchor'): add('anchor',pt or centre(),berth=1 if t=='anchor_berth' else None)
    elif t in ('rock','wreck') and once('rock'): add('hazard',pt or centre(),icon=t)
# North helicopter boarding station: 54°19.0'N 131°02.5'W, Pacific Pilotage Authority Notices to Industry 08/2015, 01/2025 and 03/2025.
# No size is published; the 1 nm radius is Sam's pick.
lat,lon,r=54+19/60,-(131+2.5/60),1.0
ring=[]
for a in range(0,361,3):
    b=math.radians(a); ring.append([round(lon+r/60*math.sin(b)/math.cos(math.radians(lat)),6),round(lat+r/60*math.cos(b),6)])
add('boarding',{'type':'LineString','coordinates':ring}); add('boardingName',{'type':'Point','coordinates':[round(lon,6),round(lat,6)]},name='Helicopter Boarding')
with open(sys.argv[2],'w') as f:
    for o in out: f.write(json.dumps(o,separators=(',',':'))+'\n')
json.dump(sorted(combos),open(sys.argv[3],'w'))
import collections; print(collections.Counter(o['properties']['k'] for o in out),len(combos))
