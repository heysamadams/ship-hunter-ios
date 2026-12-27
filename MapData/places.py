"""Makes the list of airports and helipads the flight log knows by name: ../ShipHunter/Map/landing-places.json.
python3 -I places.py <airports.csv>
The list: https://raw.githubusercontent.com/davidmegginson/ourairports-data/main/airports.csv (OurAirports, public domain)

The B.C. coast and Fraser Valley, Washington north of Seattle, and the south end of Alaska. Water aerodromes are left out: a helicopter doesn't land there.
Each place has its official code (CBC7, CYVR), which is what the log shows, a name for where there is none, and how far from its middle a landing still
counts as there, in metres. Lighthouses go by name, as most have no code.
"""
import csv, json, os, re, sys

REACH = {'large_airport': 2500, 'medium_airport': 2000, 'small_airport': 1000, 'heliport': 250}
# (south, north, west, east)
AREAS = {'CA-BC': (48.2, 56.0, -134.0, -121.3), 'US-WA': (47.9, 49.1, -125.0, -121.9), 'US-AK': (54.5, 56.0, -134.0, -129.9)}
SKIP = {'CA-0323', 'CA-0812', 'CA-0728'}      # a private strip with no name, a model aircraft field, a rescue spot on a cliff
NAMES = {
    'CYXT': 'Terrace Airport', 'CYXS': 'Prince George Airport', 'CYQQ': 'Comox Airport', 'CYAZ': 'Tofino Airport', 'CYHE': 'Hope Airport',
    'CBBC': 'Bella Bella Airport', 'CZML': '108 Mile Airport', 'CCI9': 'Cortes Island Airport', 'CAK3': 'Delta Heritage Airpark',
    'CBC7': 'Vancouver Harbour Heliport', 'CA-0724': 'Sea Island Coast Guard', 'CA-0725': 'HMCS Discovery', 'CA-0726': 'Jug Island Helipad',
    'CAK7': "BC Children's Hospital", 'CBF6': 'Seal Cove Heliport', 'CBY5': 'Seal Cove Coast Guard', 'CBU4': 'Prince Rupert Hydro',
    'CBF7': 'Camel Point Heliport', 'CBZ7': 'Shoal Point Heliport', 'CA-0747': 'Colwood Heliport', 'CA-1390': 'Nanoose Bay Test Range',
    'CBJ9': 'San Juan Point Coast Guard', 'CBR7': 'Tofino Coast Guard', 'CBK5': 'West Coast General Hospital', 'CBK8': 'Royal Jubilee Hospital',
    'CBG5': 'Nanaimo General Hospital', 'CBP4': "Sechelt Hospital", 'CBV8': "St. Joseph's Hospital, Comox", 'CAL7': 'Lady Minto Hospital',
    'CAT6': 'Campbell River Hospital', 'CAZ4': 'Quesnel Hospital', 'CBU5': 'Mills Memorial Hospital', 'CDH4': 'Cowichan Hospital', 'CA-CAB5': 'Abbotsford Hospital',
    'CNW9': 'Royal Columbian Hospital', 'CGB4': 'Gabriola Health Clinic', 'CGL6': 'Global BC, Burnaby', 'CFR6': 'Coquitlam Fire and Rescue',
    'CBF5': 'Mayne Island Heliport', 'CBE9': 'Whistler Heliport', 'CBG8': 'Pacific Western Helicopters', 'CGR2': 'E & B Helicopters, Gold River', 'CCR6': 'E & B Helicopters',
    'CNH9': 'West Coast Heliport', 'CTK8': 'Teck Heliport', 'CA-0729': 'Squamish Terminals', 'CA-0730': 'Woodfibre Heliport',
}

def code(a):
    # Not the source's own numbers (CA-0724), nor the three-character ones it has for a few places in Canada (AN2).
    if re.search(r'Light', a['name'], re.I) or 'Lighthouse' in short(a['name']): return None
    known = [a['icao_code'], a['gps_code'], a['ident'], a['local_code']]
    if a['iso_country'] == 'CA': good = r'C[A-Z]{3}|C[A-Z]{2}\d'
    else:
        good = r'[KP][A-Z]{3}|\d{1,2}[A-Z]{2}|\d[A-Z]{2}\d|[A-Z]{2}\d{1,2}|\d{2}[A-Z]|\d[A-Z]\d|[A-Z]\d{2}'
        if a['ident'] == 'KCA2': return None      # two different ones in the source
    return next((c for c in known if re.fullmatch(good, c)), None)

def short(name):
    name = re.sub(r'\s*\(Canadian\)', '', name)
    name = re.sub(r'\s*Light ?(station|house)?\s+(Helipad|Heliport)$', ' Lighthouse', name, flags=re.I)
    name = re.sub(r'\b(International|Regional) Airport', 'Airport', name)
    if 'Hospital' in name: name = re.sub(r'\s*(Heliport|Helipad|Helistop)$', '', name)
    name = re.sub(r'\s*\(([^)]*)\)', r' \1', name)
    if ' / ' in name: name = name.split(' / ')[-1]
    name = name.replace('AIrport', 'Airport')
    return re.sub(r'\s+', ' ', name).strip()

def main(source):
    places = []
    with open(source, encoding='utf8') as f:
        for a in csv.DictReader(f):
            box, reach = AREAS.get(a['iso_region']), REACH.get(a['type'])
            if not box or not reach or a['ident'] in SKIP: continue
            lat, lon = float(a['latitude_deg']), float(a['longitude_deg'])
            if not (box[0] <= lat <= box[1] and box[2] <= lon <= box[3]): continue
            c = code(a)
            places.append({**({'code': c} if c else {}), 'name': NAMES.get(a['ident']) or short(a['name']), 'lat': round(lat, 5), 'lon': round(lon, 5), 'reach': reach})
    places.sort(key=lambda p: p['name'])
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ShipHunter', 'Map', 'landing-places.json')
    with open(out, 'w', encoding='utf8') as f:
        f.write('[\n' + ',\n'.join(json.dumps(p, ensure_ascii=False) for p in places) + '\n]\n')
    codes = [p['code'] for p in places if 'code' in p]
    assert len(codes) == len(set(codes))
    print(len(places), 'places,', len(codes), 'with a code')

if __name__ == '__main__': main(*sys.argv[1:])
