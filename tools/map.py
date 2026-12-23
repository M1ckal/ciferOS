"""Turns Natural Earth outlines (public domain) into the dotted map of the Proof panel.

  python3 tools/map.py ne_110m_land.geojson ne_110m_admin_0_countries.geojson > app/Sources/ciferOS/MapData.swift
"""
import json
import sys

STEP, WEST, NORTH, COLS, ROWS = 2.5, -180, 78, 144, 54


def rings(path):
    for f in json.load(open(path))['features']:
        g = f['geometry']
        for poly in g['coordinates'] if g['type'] == 'MultiPolygon' else [g['coordinates']]:
            yield from poly


def inside(x, y, ring):
    hit = False
    for (x1, y1), (x2, y2) in zip(ring, ring[1:] + ring[:1]):
        if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
            hit = not hit
    return hit


land = list(rings(sys.argv[1]))
rows = []
for r in range(ROWS):
    y = NORTH - (r + .5) * STEP
    bits = 0
    for c in range(COLS):
        x = WEST + (c + .5) * STEP
        bits = bits << 1 | (sum(inside(x, y, ring) for ring in land) % 2)
    rows.append('%0*x' % (COLS // 4, bits))
places = {}
for f in json.load(open(sys.argv[2]))['features']:
    p = f['properties']
    code = p['ISO_A2_EH'] if p['ISO_A2_EH'] != '-99' else p['WB_A2']
    if code != '-99':
        places[code] = (round(p['LABEL_X'], 1), round(p['LABEL_Y'], 1))
# Small places the outlines leave out, and where relays are common.
places.update({'SG': (103.8, 1.4), 'HK': (114.2, 22.3), 'LI': (9.5, 47.2), 'MT': (14.4, 35.9), 'AD': (1.5, 42.5), 'SC': (55.5, -4.7), 'MC': (7.4, 43.7)})
print('// Made by tools/map.py from Natural Earth 1:110m, public domain. One bit per dot, 2.5 degrees apart.')
print('enum MapData {')
print('    static let step = %s, west = %s.0, north = %s.0, columns = %d' % (STEP, WEST, NORTH, COLS))
print('    static let rows = [\n        ' + ',\n        '.join('"%s"' % r for r in rows) + ']')
print('    static let places: [String: (lon: Double, lat: Double)] = [')
line = ['"%s": (%s, %s)' % (k, *places[k]) for k in sorted(places)]
for i in range(0, len(line), 7):
    print('        ' + ', '.join(line[i:i + 7]) + ',')
print('    ]\n}')
