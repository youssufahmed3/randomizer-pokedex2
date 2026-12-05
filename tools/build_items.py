"""Builds platinum_items.json: every field item (item balls + hidden items) in Pokemon Platinum, keyed to
the ROM slot UPR randomizes (script index in scr_seq file 404 / index in the arm9 hidden item table),
with its location and a walkthrough note + requirements from Bulbapedia. Also lists non-randomized
items (NPC gifts, berries...) per location.

Sources: pret/pokeplatinum decomp (maps, scripts, hidden item table), PokeAPI (item names),
Bulbapedia (descriptions, CC BY-NC-SA 2.5).

Expects, next to this tools/ folder: ext/pokeplatinum (sparse clone of pret/pokeplatinum) and
pokeapi_csv/ (item_names.csv, item_game_indices.csv). Usage: python build_items.py <out.json>"""
import csv, json, os, re, sys, time, unicodedata, urllib.request, urllib.parse

S = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEC = os.path.join(S, 'ext', 'pokeplatinum')
CACHE = os.path.join(S, 'bulba_cache'); os.makedirs(CACHE, exist_ok=True)
OUT = sys.argv[1]

def norm(name):
    n = unicodedata.normalize('NFKD', name).encode('ascii', 'ignore').decode().lower()
    n = re.sub(r'[^a-z0-9]', '', n)
    return {'parlyzheal': 'paralyzeheal', 'thunderstone': 'thunderstone', 'tinymushroom': 'tinymushroom',
            'xdefend': 'xdefense', 'xspecial': 'xspatk', 'brightpowder': 'brightpowder',
            'deepseatooth': 'deepseatooth', 'kingsrock': 'kingsrock', 'blackglasses': 'blackglasses',
            'silverpowder': 'silverpowder', 'twistedspoon': 'twistedspoon', 'nevermeltice': 'nevermeltice',
            'energypowder': 'energypowder', 'balmmushroom': 'balmmushroom', 'lunarwing': 'lunarfeather'}.get(n, n)

# --- item ids -> English names (Gen 4 game indices) ---
P = os.path.join(S, 'pokeapi_csv')
names = {r['item_id']: r['name'] for r in csv.DictReader(open(os.path.join(P, 'item_names.csv'), encoding='utf-8')) if r['local_language_id'] == '9'}
gen4_names = {int(r['game_index']): names.get(r['item_id'], '') for r in csv.DictReader(open(os.path.join(P, 'item_game_indices.csv'))) if r['generation_id'] == '4'}
consts = [l.strip() for l in open(os.path.join(DEC, 'generated', 'items.txt')) if l.strip()]
const_id = {c: i for i, c in enumerate(consts)}
def const_name(c):
    return gen4_names.get(const_id.get(c, -1)) or c.replace('ITEM_', '').replace('_', ' ').title()

# --- maps: script/flag -> map dir -> location name ---
loc_text = {m['id']: m['en_US'] for m in json.load(open(os.path.join(DEC, 'res/text/location_names.json'), encoding='utf-8'))['messages']}
script_map, flag_map, map_loc = {}, {}, {}
mapdir = os.path.join(DEC, 'res/field/maps')
for m in sorted(os.listdir(mapdir)):
    ev = os.path.join(mapdir, m, 'events.json'); hd = os.path.join(mapdir, m, 'header.json')
    if not os.path.exists(ev) or not os.path.exists(hd):
        continue
    map_loc[m] = loc_text.get(json.load(open(hd, encoding='utf-8')).get('locationName', ''), m)
    e = json.load(open(ev, encoding='utf-8'))
    for o in e.get('object_events', []):
        if str(o.get('script', '')).startswith('VisibleItems_'):
            script_map.setdefault(o['script'], m)
    for b in e.get('bg_events', []):
        if b.get('hidden_item'):
            flag_map.setdefault(b['hidden_item'], m)

# --- field items in ROM slot order ---
vis = open(os.path.join(DEC, 'res/field/scripts/visible_items.s'), encoding='utf-8').read()
entries = re.findall(r'ScriptEntry (\w+)', vis)
bodies = dict(re.findall(r'^(VisibleItems_\w+):\s*\n\s*SetVar VAR_0x8008, (ITEM_\w+)', vis, re.M))
field = []
for i, label in enumerate(entries):
    if label not in bodies or 'Unused' in label:
        continue
    m = script_map.get(label)
    if m is None:
        continue
    field.append({'kind': 'ball', 'slot': i, 'map': m, 'vanilla': const_name(bodies[label])})
hid = re.findall(r'HIDDEN_ITEM_ENTRY\((\w+),\s*\d+,\s*\d+,\s*(\w+)\)', open(os.path.join(DEC, 'include/data/field/hidden_items.h')).read())
for i, (item, flag) in enumerate(hid):
    m = flag_map.get(flag)
    if m is None or 'UNUSED' in flag:
        continue
    field.append({'kind': 'hidden', 'slot': i, 'map': m, 'vanilla': const_name(item)})
print(len(field), 'field items placed;', sum(f['kind'] == 'ball' for f in field), 'balls')

# --- Bulbapedia ---
def page_title(loc):
    if re.match(r'Route \d+$', loc):
        return 'Sinnoh ' + loc
    return {'Pokémon League': 'Pokémon League (Sinnoh)', 'Galactic HQ': 'Team Galactic HQ', "Galactic Eterna Bldg.": "Team Galactic Eterna Building",
            'Survival Area': 'Survival Area', 'Mt. Coronet': 'Mt. Coronet', 'Victory Road': 'Victory Road (Sinnoh)',
            'Fight Area': 'Fight Area', 'Sendoff Spring': 'Sendoff Spring', 'Pal Park': 'Pal Park'}.get(loc, loc)

def fetch(title):
    path = os.path.join(CACHE, re.sub(r'[^A-Za-z0-9]', '_', title) + '.json')
    if not os.path.exists(path):
        url = 'https://bulbapedia.bulbagarden.net/w/api.php?' + urllib.parse.urlencode(
            {'action': 'parse', 'page': title, 'prop': 'wikitext', 'format': 'json', 'formatversion': 2, 'redirects': 1})
        req = urllib.request.Request(url, headers={'User-Agent': 'randomizer-pokedex data build (personal, non-commercial)'})
        data = urllib.request.urlopen(req, timeout=30).read()
        open(path, 'wb').write(data); time.sleep(0.5)
    j = json.load(open(path, encoding='utf-8'))
    return j.get('parse', {}).get('wikitext', '')

def clean(t):
    t = re.sub(r"''+", '', t)
    t = re.sub(r'\{\{TM\|(\d+)\|([^}]*)\}\}', r'TM\1 \2', t)
    t = re.sub(r'\{\{(?:m|ga|p|i|type|DL|pkmn|player|tc|g|ga2|key|pk|ability|a|t|rt|cat|Pokemon|pkmn2|OBP)\|([^}|]*)(?:\|([^}]*))?\}\}',
               lambda m: (m.group(2) or m.group(1)) if m.group(2) and not m.group(2).startswith('Sinnoh') else m.group(1), t)
    t = re.sub(r'\[\[(?:[^\]|]*\|)?([^\]]*)\]\]', r'\1', t)
    t = re.sub(r'\{\{[^}]*\}\}', '', t)
    t = re.sub(r'<[^>]*>', '', t)
    return re.sub(r'\s+', ' ', t).strip(' ;')

REQ_WORDS = ['Surf', 'Cut', 'Rock Smash', 'Strength', 'Rock Climb', 'Waterfall', 'Defog', 'Fly', 'Bicycle', 'Bike']
def requirements(text):
    reqs = []
    for chunk in re.findall(r'requir\w*([^.;)]*)', text, re.I):
        for w in REQ_WORDS:
            if re.search(r'\b' + w + r'\b', chunk):
                w = 'Bicycle' if w == 'Bike' else w
                if w not in reqs:
                    reqs.append(w)
    return reqs

def bulba_items(loc):
    title = page_title(loc).replace('’', "'")
    text = fetch(title)
    if '{{disambig' in text.lower() or not text:
        text = fetch(title + ' (Sinnoh)')
    start = re.search(r'^==+ ?Items ?==+\s*$', text, re.M)
    if not start:
        return []
    level = start.group(0).count('=') // 2
    rest = text[start.end():]
    end = re.search(r'^={2,%d}[^=].*[^=]={2,%d}\s*$' % (level, level), rest, re.M)
    rest = rest[:end.start()] if end else rest
    rows, section, section_reqs = [], '', []
    lines, buf = [], ''
    for line in rest.splitlines():  # join templates that span several lines
        buf = (buf + chr(10) + line) if buf else line
        if buf.count('{{') <= buf.count('}}'):
            lines.append(buf); buf = ''
    for line in lines:
        h = re.match(r'^(=+)\s*(.*?)\s*\1\s*$', line)
        if h:
            section, section_reqs = clean(h.group(2)), []
            continue
        if not line.startswith('{{') and 'requir' in line:
            section_reqs = requirements(clean(line))
            continue
        m = re.match(r'\{\{[Ii]temlist\|(.*)\}\}\s*$', line.strip(), re.S)
        if not m:
            continue
        parts = re.split(r'\|(?![^{]*\}\})(?![^\[]*\]\])', m.group(1))
        kv = {p.split('=', 1)[0].strip(): p.split('=', 1)[1] for p in parts if re.match(r'^\s*\w+\s*=', p)}
        pos = [p for p in parts if not re.match(r'^\s*\w+\s*=', p)]
        if kv.get('Pt', '').strip() != 'yes' or len(pos) < 2 or pos[0].strip() == 'None':
            continue
        disp = kv.get('display', '')
        tm = re.search(r'\{\{(TM|HM)\|(\d+)', disp)
        name = '%s%s' % (tm.group(1), tm.group(2)) if tm else clean(re.sub(r'\s*×\d+|\s*�\d+', '', disp)) if disp else re.sub(r' (BDSP|III|IV|VIII|Dream|SV)$', '', pos[0].strip())
        name = re.sub(r'^.*\|', '', name).strip()
        qty = re.search(r'(?:×|×|�)\s*(\d+)', disp)
        spots = [b for b in re.split(r'\n\s*\*\s*', pos[1]) if b.strip()]  # one bullet per spot
        for spot in spots:
            desc = clean(spot)
            hidden = '(hidden)' in desc.lower()
            desc = re.sub(r'\s*\(hidden\)', '', desc, flags=re.I).strip()
            rows.append({'name': name, 'n': norm(name), 'desc': desc, 'area': section, 'hidden': hidden,
                         'req': section_reqs + [r for r in requirements(desc) if r not in section_reqs],
                         'qty': 1 if len(spots) > 1 else (int(qty.group(1)) if qty else 1)})
    return rows

# --- join ---
locations = {}
order = []
for f in sorted(field, key=lambda f: (f['kind'] != 'ball', f['slot'])):
    loc = map_loc[f['map']]
    if loc not in locations:
        locations[loc] = []; order.append(loc)
    locations[loc].append(f)

out, unmatched, misses = [], 0, []
for loc in order:
    rows = bulba_items(loc)
    if not rows:
        misses.append(loc)
    used = set()
    items = []
    for f in sorted(locations[loc], key=lambda f: (f['kind'] != 'ball', f['slot'])):
        n = norm(f['vanilla'])
        cand = [i for i, r in enumerate(rows) if i not in used and r['n'] == n and r['hidden'] == (f['kind'] == 'hidden')] or \
               [i for i, r in enumerate(rows) if i not in used and r['n'] == n]
        e = {'kind': f['kind'], 'slot': f['slot'], 'vanilla': f['vanilla'], 'desc': '', 'area': '', 'req': []}
        if cand:
            r = rows[cand[0]]; used.add(cand[0])
            e.update(desc=r['desc'], area=r['area'], req=r['req'])
        else:
            unmatched += 1
        items.append(e)
    for i, r in enumerate(rows):
        if i not in used and not r['hidden']:
            items.append({'kind': 'other', 'vanilla': r['name'] + (' x%d' % r['qty'] if r['qty'] > 1 else ''),
                          'desc': r['desc'], 'area': r['area'], 'req': r['req']})
    out.append({'name': loc, 'items': items})

json.dump({'game': 'Platinum',
           'credits': 'Item locations from the pret/pokeplatinum decompilation; descriptions from Bulbapedia (CC BY-NC-SA 2.5).',
           'item_names': [gen4_names.get(i, '') or '' for i in range(max(gen4_names) + 1)],
           'locations': out}, open(OUT, 'w', encoding='utf-8'), ensure_ascii=False, separators=(',', ':'))
print('locations', len(out), 'unmatched field items', unmatched, 'pages without items:', misses)
