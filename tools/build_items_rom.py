"""Builds <game>_items.json for HeartGold/SoulSilver, Black/White and Black 2/White 2 from a vanilla ROM:
every item ball and hidden item, keyed to the slot UPR randomizes, with its location and a walkthrough
note + requirements from Bulbapedia (CC BY-NC-SA 2.5). Non-randomized items (gifts, berries...) are
listed per location too.

  python build_items_rom.py hgss <vanilla HeartGold.nds> <pokeheartgold msg_0279.json> <out.json>
  python build_items_rom.py bw   <vanilla Black or White.nds> <out.json>
  python build_items_rom.py b2w2 <vanilla Black 2 or White 2.nds> <out.json>

Slots: item balls = script index in the item ball script file (object script 7000 + slot);
hidden items = HGSS hidden item table index / Gen 5 hidden item script index (bg script 8000 + slot).
Item names: Gen 4 from PokeAPI (pokeapi_csv/ next to tools/), Gen 5 from the ROM's text."""
import csv, json, os, re, sys, time, unicodedata, urllib.parse, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ndslib import Rom, u16, u32, s32, gen5_texts, blz_decompress

S = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(S, 'bulba_cache'); os.makedirs(CACHE, exist_ok=True)

GAMES = {
    'hgss': {'name': 'HeartGold/SoulSilver', 'flags': ['HG', 'SS'], 'region': None},
    'bw': {'name': 'Black/White', 'flags': ['Bl', 'W'], 'region': 'Unova',
           'scripts': 'a/0/5/7', 'balls': 864, 'hidden': 865, 'events': 'a/1/2/5', 'names': 89, 'items': 54},
    'b2w2': {'name': 'Black 2/White 2', 'flags': ['B2', 'W2'], 'region': 'Unova',
             'scripts': 'a/0/5/6', 'balls': 1240, 'hidden': 1241, 'events': 'a/1/2/6', 'names': 109, 'items': 64},
}

# --- ROM side --------------------------------------------------------------------------------------

def script_items(f, at, cmd, var):
    """Item per script in an item script file (None if the script isn't 'SetVar var, item')."""
    out, o, first = [], 0, len(f)
    while o + 4 <= first and u16(f, o) != 0xFD13:
        t = o + 4 + s32(f, o); first = min(first, t); o += 4
        ok = t + at + 6 <= len(f) and u16(f, t + at) == cmd and u16(f, t + at + 2) == var
        out.append(u16(f, t + at + 4) if ok else None)
    return out

def hidden_table(arm9):
    """HGSS/Pt hidden item table: {u16 item, u8 qty, u8 range, u16 pad, u16 flag}; first flags are 0, 1.
    -> [(item, flag)]. A map's hidden item bg event runs script 8000 + flag."""
    for off in range(0, len(arm9) - 64, 4):
        if u16(arm9, off + 6) == 0 and u16(arm9, off + 14) == 1 and u16(arm9, off + 4) == 0 and u16(arm9, off + 12) == 0 \
                and arm9[off + 2] >= 1 and arm9[off + 10] >= 1:
            items, o = [], off
            while u16(arm9, o + 4) == 0 and arm9[o + 2] >= 1:
                items.append((u16(arm9, o), u16(arm9, o + 6))); o += 8
            if len(items) > 150:
                return items
    return []

def placements(events, gen5):
    """events NARC -> ({ball slot: event file}, {hidden slot: event file})"""
    balls, hidden = {}, {}
    for ei, e in enumerate(events):
        if len(e) < 8:
            continue
        if gen5:
            nf, nn = e[4], e[5]; p = 8
            bg = [u16(e, p + i * 20) for i in range(nf)]; p += nf * 20
            objs = [u16(e, p + i * 36 + 10) for i in range(nn)]
        else:
            nbg = u32(e, 0); p = 4
            bg = [u16(e, p + i * 20) for i in range(nbg)]; p += nbg * 20
            nobj = u32(e, p); p += 4
            objs = [u16(e, p + i * 32 + 10) for i in range(nobj)]
        for s in objs:
            if 7000 <= s < 8000: balls.setdefault(s - 7000, ei)
        for s in bg:
            if 8000 <= s < 9000: hidden.setdefault(s - 8000, ei)
    return balls, hidden

def load_hgss(rom_path, names_json):
    r = Rom(rom_path)
    arm9 = blz_decompress(r.arm9())
    names = [m['en_US'] for m in json.load(open(names_json, encoding='utf-8'))['messages']]
    balls = script_items(r.narc('a/0/1/2')[141], 0, 0x29, 0x8008)
    table = hidden_table(arm9)
    hidden = [item for item, _ in table]
    ev_loc, o = {}, 0xF6BE0  # map header table (HeartGold U); 24 bytes each: events u16 @16, mapsec u8 @18
    while o + 24 <= len(arm9) and arm9[o + 18] < len(names) and len(ev_loc) < 1000:
        ev_loc.setdefault(u16(arm9, o + 16), names[arm9[o + 18]]); o += 24
    pb, by_flag = placements(r.narc('a/0/3/2'), False)
    ph = {i: by_flag[flag] for i, (_, flag) in enumerate(table) if flag in by_flag}
    P = os.path.join(S, 'pokeapi_csv')
    inames = {r_['item_id']: r_['name'] for r_ in csv.DictReader(open(os.path.join(P, 'item_names.csv'), encoding='utf-8')) if r_['local_language_id'] == '9'}
    gen4 = {int(r_['game_index']): inames.get(r_['item_id'], '') for r_ in csv.DictReader(open(os.path.join(P, 'item_game_indices.csv'))) if r_['generation_id'] == '4'}
    item_names = [gen4.get(i, '') for i in range(max(gen4) + 1)]
    return balls, hidden, pb, ph, ev_loc, item_names

def load_gen5(rom_path, g):
    r = Rom(rom_path)
    sc = r.narc(g['scripts']); strs = r.narc('a/0/0/2')
    names = gen5_texts(strs[g['names']]); item_names = gen5_texts(strs[g['items']])
    balls = script_items(sc[g['balls']], 2, 0x28, 0x800C)
    hidden = script_items(sc[g['hidden']], 2, 0x2A, 0x8000)
    hdr = r.narc('a/0/1/2')[0]
    ev_loc = {}
    for m in range(len(hdr) // 48):
        ev_loc.setdefault(u16(hdr, m * 48 + 22), names[hdr[m * 48 + 26]])
    pb, ph = placements(r.narc(g['events']), True)
    return balls, hidden, pb, ph, ev_loc, item_names

# --- Bulbapedia side -------------------------------------------------------------------------------

def norm(name):
    n = unicodedata.normalize('NFKD', name).encode('ascii', 'ignore').decode().lower()
    n = re.sub(r'[^a-z0-9]', '', n)
    return {'parlyzheal': 'paralyzeheal', 'xdefend': 'xdefense', 'xspecial': 'xspatk', 'lunarwing': 'lunarfeather',
            'thunderstone': 'thunderstone', 'kingsrock': 'kingsrock', 'balmmushroom': 'balmmushroom'}.get(n, n)

def fetch(title):
    path = os.path.join(CACHE, re.sub(r'[^A-Za-z0-9]', '_', title) + '.json')
    if not os.path.exists(path):
        url = 'https://bulbapedia.bulbagarden.net/w/api.php?' + urllib.parse.urlencode(
            {'action': 'parse', 'page': title, 'prop': 'wikitext', 'format': 'json', 'formatversion': 2, 'redirects': 1})
        req = urllib.request.Request(url, headers={'User-Agent': 'randomizer-pokedex data build (personal, non-commercial)'})
        open(path, 'wb').write(urllib.request.urlopen(req, timeout=30).read()); time.sleep(0.5)
    return json.load(open(path, encoding='utf-8')).get('parse', {}).get('wikitext', '')

def clean(t):
    t = re.sub(r"''+", '', t)
    t = re.sub(r'\{\{[Bb]adge\|([^}|]*)[^}]*\}\}', r'\1 Badge', t)
    t = re.sub(r'\{\{TM\|(\d+)\|([^}]*)\}\}', r'TM\1 \2', t)
    t = re.sub(r'\{\{sup/\d\|[^}]*\}\}', '', t)
    t = re.sub(r'\{\{(?:m|ga|p|i|type|DL|pkmn|player|tc|g|ga2|key|pk|ability|a|t|rt|cat|Pokemon|pkmn2|OBP|gdis)\|([^}|]*)(?:\|([^}]*))?\}\}',
               lambda m: (m.group(2) or m.group(1)) if m.group(2) and not re.match(r'(Sinnoh|Johto|Kanto|Unova)', m.group(2)) else m.group(1), t)
    t = re.sub(r'\[\[(?:[^\]|]*\|)?([^\]]*)\]\]', r'\1', t)
    t = re.sub(r'\{\{[^}]*\}\}', '', t)
    t = re.sub(r'<[^>]*>', '', t)
    return re.sub(r'\s+', ' ', t).strip(' ;')

REQ_WORDS = ['Surf', 'Cut', 'Rock Smash', 'Strength', 'Rock Climb', 'Waterfall', 'Whirlpool', 'Dive', 'Flash',
             'Defog', 'Fly', 'Bicycle', 'Bike', 'Squirt Bottle', 'SquirtBottle']
def requirements(text):
    reqs = []
    for chunk in re.findall(r'requir\w*([^.;)]*)', text, re.I):
        for w in REQ_WORDS:
            if re.search(r'\b' + w + r'\b', chunk):
                w = {'Bike': 'Bicycle', 'SquirtBottle': 'Squirt Bottle'}.get(w, w)
                if w not in reqs:
                    reqs.append(w)
    return reqs

def page_titles(loc, game):
    loc = loc.replace('’', "'")
    loc = re.sub(r"(?<![A-Za-z])([A-Z]{3,})(?![A-Za-z])", lambda m: m.group(1).capitalize(), loc)  # SLOWPOKE Well
    loc = {'Lighthouse': 'Glitter Lighthouse', 'PWT': 'Pokémon World Tournament',
           'Victory Road': {'hgss': 'Victory Road (Kanto)', 'bw': 'Victory Road (Black and White)', 'b2w2': 'Victory Road (Black 2 and White 2)'}[game],
           "Diglett's Cave": "Diglett's Cave", 'Team Rocket HQ': 'Team Rocket HQ', 'Pokemon League': 'Indigo Plateau'}.get(loc, loc)
    m = re.match(r'Route (\d+)$', loc)
    if m:
        n = int(m.group(1))
        region = GAMES[game]['region'] or ('Kanto' if n <= 28 else 'Johto')
        return ['%s Route %d' % (region, n)]
    region = GAMES[game]['region'] or 'Johto'
    return [loc, '%s (%s)' % (loc, region), '%s (Kanto)' % loc]

# Places whose items Bulbapedia keeps on separate pages
EXTRA_PAGES = {'Goldenrod City': ['Goldenrod Tunnel', 'Goldenrod Department Store', 'Goldenrod Radio Tower'],
               'Castelia City': ['Castelia Sewers'], 'Celadon City': ['Celadon Department Store']}

def bulba_items(loc, game):
    rows = _page_items(loc, game)
    for extra in EXTRA_PAGES.get(loc, []):
        rows += _page_items(extra, game)
    return rows

def _page_items(loc, game):
    text = ''
    for title in page_titles(loc, game):
        text = fetch(title)
        if text and '{{disambig' not in text.lower() and not text.lstrip().lower().startswith('#redirect'):
            break
    start = re.search(r'^==+ ?Items ?==+\s*$', text, re.M)
    if not start:
        return []
    level = start.group(0).count('=') // 2
    rest = text[start.end():]
    end = re.search(r'^={2,%d}[^=].*[^=]={2,%d}\s*$' % (level, level), rest, re.M)
    rest = rest[:end.start()] if end else rest
    flags = GAMES[game]['flags']
    rows, section, section_reqs, lines, buf = [], '', [], [], ''
    for line in rest.splitlines():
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
        if not any(kv.get(f, '').strip() == 'yes' for f in flags) or len(pos) < 2 or pos[0].strip() == 'None':
            continue
        disp = kv.get('display', '')
        tm = re.search(r'\{\{(TM|HM)\|(\d+)', disp)
        if tm:
            name = '%s%s' % (tm.group(1), tm.group(2))
        elif disp:
            name = clean(re.sub(r'\s*(?:×|×)\s*\d+', '', disp))
        else:
            name = re.sub(r' (BDSP|III|IV|VIII|Dream|SV|HGSS|BW)$', '', pos[0].strip())
        name = re.sub(r'^.*\|', '', name).strip()
        qty = re.search(r'(?:×|×)\s*(\d+)', disp)
        spots = [b for b in re.split(r'\n\s*\*\s*', pos[1]) if b.strip()]
        for spot in spots:
            desc = clean(spot)
            hidden = '(hidden)' in desc.lower()
            desc = re.sub(r'\s*\(hidden\)', '', desc, flags=re.I).strip()
            rows.append({'name': name, 'n': norm(name), 'desc': desc, 'area': section, 'hidden': hidden,
                         'req': section_reqs + [r for r in requirements(desc) if r not in section_reqs],
                         'qty': 1 if len(spots) > 1 else (int(qty.group(1)) if qty else 1)})
    return rows

# --- join ------------------------------------------------------------------------------------------

def main():
    game = sys.argv[1]
    if game == 'hgss':
        balls, hidden, pb, ph, ev_loc, item_names = load_hgss(sys.argv[2], sys.argv[3]); out_path = sys.argv[4]
    else:
        balls, hidden, pb, ph, ev_loc, item_names = load_gen5(sys.argv[2], GAMES[game]); out_path = sys.argv[3]
    field = []
    for slot, item in enumerate(balls):
        if item is not None and slot in pb and 0 < item < len(item_names):
            field.append({'kind': 'ball', 'slot': slot, 'loc': ev_loc.get(pb[slot], '?'), 'vanilla': item_names[item]})
    for slot, item in enumerate(hidden):
        if item is not None and slot in ph and 0 < item < len(item_names):
            field.append({'kind': 'hidden', 'slot': slot, 'loc': ev_loc.get(ph[slot], '?'), 'vanilla': item_names[item]})
    print(game, 'balls', len(balls), 'hidden', len(hidden), 'placed', len(field))

    locations, order = {}, []
    for f in field:
        if f['loc'] not in locations:
            locations[f['loc']] = []; order.append(f['loc'])
        locations[f['loc']].append(f)
    out, unmatched, misses = [], 0, []
    for loc in order:
        rows = bulba_items(loc, game)
        if not rows:
            misses.append(loc)
        used, items = set(), []
        for f in locations[loc]:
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
    json.dump({'game': GAMES[game]['name'],
               'credits': 'Item locations read from the game; descriptions from Bulbapedia (CC BY-NC-SA 2.5).',
               'ball_count': len(balls), 'hidden_count': len(hidden),
               'item_names': item_names, 'locations': out},
              open(out_path, 'w', encoding='utf-8'), ensure_ascii=False, separators=(',', ':'))
    print('locations', len(out), 'unmatched field items', unmatched, 'no Bulbapedia items:', misses)

if __name__ == '__main__':
    main()
