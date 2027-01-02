#!/usr/bin/env python3
"""Builds assets/map/rail_map.json, the map behind the trip bar.

Everything is OpenStreetMap geometry (ODbL, credited on the map screen): the
tracks between each pair of neighbouring stations, the other main tracks, and
the water. No map tiles, no server and no internet on a ride: the whole map is
in the app.

Rerun after tool/build_stations.py changes a station. The OSM answer is cached
in tool/.osm_map_cache.json; delete it for fresh data.

    python tool/build_map.py
"""

import collections
import heapq
import json
import math
import pathlib
import urllib.parse
import urllib.request

OVERPASS = "https://overpass-api.de/api/interpreter"
BBOX = "(18.80,72.60,20.08,73.56)"  # every station, and some land round it
QUERIES = [
    f'way["railway"="rail"]["service"!~"."]{BBOX};',
    f'way["natural"="coastline"]{BBOX};'
    f'way["natural"="water"]["water"~"river|lake|reservoir|lagoon"]{BBOX};'
    f'relation["natural"="water"]{BBOX};',
]
ROOT = pathlib.Path(__file__).resolve().parent.parent
STATIONS = ROOT / "assets" / "stations" / "mumbai_suburban.json"
OUT = ROOT / "assets" / "map" / "rail_map.json"
CACHE = ROOT / "tool" / ".osm_map_cache.json"

# Kilometres from a corner south west of the network. Flat, which over 130 km
# is out by less than the width of a line on the screen.
LAT0, LNG0 = 18.8, 72.6
KY = 110.6
KX = 111.32 * math.cos(math.radians(19.3))

TRACK_M = 8  # how far a simplified track may stray
RAIL_M = 20
WATER_M = 15
WATER_MIN_KM2 = 0.05


def km(lat, lng):
    return ((lng - LNG0) * KX, (lat - LAT0) * KY)


def dist(a, b):
    return math.hypot(a[0] - b[0], a[1] - b[1])


def points(geometry):
    return [km(p["lat"], p["lon"]) for p in geometry if p]


def fetch():
    if CACHE.exists():
        return json.loads(CACHE.read_text(encoding="utf-8"))
    elements = []
    for query in QUERIES:
        request = urllib.request.Request(
            OVERPASS,
            data=urllib.parse.urlencode(
                {"data": f"[out:json][timeout:90];({query});out geom;"}
            ).encode(),
            headers={"User-Agent": "map-asset-build/1.0"},
        )
        with urllib.request.urlopen(request, timeout=120) as response:
            elements += json.loads(response.read().decode("utf-8"))["elements"]
    CACHE.write_text(json.dumps(elements), encoding="utf-8")
    return elements


def simplify(line, tolerance_m):
    """Douglas-Peucker, without recursion."""
    if len(line) < 3:
        return line
    keep = {0, len(line) - 1}
    todo = [(0, len(line) - 1)]
    while todo:
        a, b = todo.pop()
        (ax, ay), (bx, by) = line[a], line[b]
        dx, dy = bx - ax, by - ay
        length2 = dx * dx + dy * dy
        worst, at = 0, None
        for i in range(a + 1, b):
            px, py = line[i][0] - ax, line[i][1] - ay
            t = (
                0
                if length2 == 0
                else max(0, min(1, (px * dx + py * dy) / length2))
            )
            off = math.hypot(px - t * dx, py - t * dy)
            if off > worst:
                worst, at = off, i
        if worst > tolerance_m / 1000:
            keep.add(at)
            todo += [(a, at), (at, b)]
    return [line[i] for i in sorted(keep)]


def join(ways):
    """Ways that share an end, as the longest lines they make."""
    ends = collections.defaultdict(list)
    for i, way in enumerate(ways):
        ends[way[0]].append(i)
        ends[way[-1]].append(i)
    used, lines = set(), []
    for i, way in enumerate(ways):
        if i in used:
            continue
        used.add(i)
        line = way[:]
        for front in (False, True):
            while line[0] != line[-1]:
                tip = line[0] if front else line[-1]
                j = next((j for j in ends[tip] if j not in used), None)
                if j is None:
                    break
                used.add(j)
                more = ways[j] if ways[j][0] == tip else ways[j][::-1]
                line = more[::-1][:-1] + line if front else line + more[1:]
        lines.append(line)
    return lines


def area(ring):
    return abs(
        sum(p[0] * q[1] - q[0] * p[1] for p, q in zip(ring, ring[1:] + ring[:1]))
    ) / 2


def packed(line):
    """Metres, each point as the step from the one before."""
    out, px, py = [], 0, 0
    for x, y in line:
        x, y = round(x * 1000), round(y * 1000)
        out += [x - px, y - py]
        px, py = x, y
    return out


class Tracks:
    def __init__(self, ways):
        self.next = collections.defaultdict(list)
        self.grid = collections.defaultdict(list)
        ends = set()
        for way in ways:
            ends |= {way[0], way[-1]}
            for a, b in zip(way, way[1:]):
                self.link(a, b, dist(a, b))
        for p in list(self.next):
            self.grid[self.cell(p)].append(p)
        # Ways that almost meet. Dear, so that a real connection wins.
        for a in ends:
            for b in self.near(a, 0.03):
                if a != b:
                    self.link(a, b, dist(a, b) * 6 + 0.02)

    def link(self, a, b, cost):
        self.next[a].append((b, cost))
        self.next[b].append((a, cost))

    @staticmethod
    def cell(p):
        return int(p[0] * 2), int(p[1] * 2)

    def near(self, p, reach):
        cx, cy = self.cell(p)
        return [
            q
            for i in (-1, 0, 1)
            for j in (-1, 0, 1)
            for q in self.grid[cx + i, cy + j]
            if dist(p, q) < reach
        ]

    def between(self, a, b):
        """The shortest way by rail. Any track at either station will do, at a
        price, because the nearest one may belong to another line."""
        cost = {p: dist(a, p) * 3 for p in self.near(a, 0.3)}
        goal = {p: dist(b, p) * 3 for p in self.near(b, 0.3)}
        before, heap = {}, [(c, p) for p, c in cost.items()]
        heapq.heapify(heap)
        limit = dist(a, b) * 1.5 + 2
        best, last = limit, None
        while heap:
            c, p = heapq.heappop(heap)
            if c >= best:
                break
            if c > cost[p]:
                continue
            if p in goal and c + goal[p] < best:
                best, last = c + goal[p], p
            for q, step in self.next[p]:
                if c + step < cost.get(q, limit):
                    cost[q] = c + step
                    before[q] = p
                    heapq.heappush(heap, (c + step, q))
        if last is None:
            return None
        line = [last]
        while line[-1] in before:
            line.append(before[line[-1]])
        return line[::-1]


def main():
    elements = fetch()
    data = json.loads(STATIONS.read_text(encoding="utf-8"))
    at = {s["id"]: km(s["lat"], s["lng"]) for s in data["stations"]}

    def ways(key, value):
        return [
            points(e["geometry"])
            for e in elements
            if e["type"] == "way" and e.get("tags", {}).get(key) == value
        ]

    rails = ways("railway", "rail")
    tracks = Tracks(rails)
    legs = {}
    for line in data["lines"]:
        for a, b in zip(line["stationIds"], line["stationIds"][1:]):
            if f"{a}|{b}" in legs or f"{b}|{a}" in legs:
                continue
            path = tracks.between(at[a], at[b])
            if path is None:
                print(f"NO TRACK {a} to {b}: the map draws it straight")
                continue
            length = sum(dist(p, q) for p, q in zip(path, path[1:]))
            if length > dist(at[a], at[b]) * 1.35 + 0.3:
                print(f"LONG {a} to {b}: {length:.1f} km of track")
            legs[f"{a}|{b}"] = simplify(path, TRACK_M)

    # One line for the two, four or six tracks that run side by side. The legs
    # claim their ground first, so the background follows them.
    claimed, rail = set(), []

    def cell(p):
        return int(p[0] / 0.06), int(p[1] / 0.06)

    for line in list(legs.values()) + sorted(join(rails), key=len, reverse=True):
        dense = [line[0]]
        for a, b in zip(line, line[1:]):
            n = max(1, int(dist(a, b) / 0.05))
            dense += [
                (a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n)
                for i in range(1, n + 1)
            ]
        run, mine = [], set()
        for p in dense + [None]:
            if p and not any(
                (cell(p)[0] + i, cell(p)[1] + j) in claimed
                for i in (-1, 0, 1)
                for j in (-1, 0, 1)
            ):
                run.append(p)
                mine.add(cell(p))
                continue
            # To the line it runs into, or a junction shows a gap.
            if p and run:
                run.append(p)
            if len(run) > 8:
                rail.append(simplify(run, RAIL_M))
            run = [p] if p else []
        claimed |= mine

    water = []
    for e in elements:
        if e.get("tags", {}).get("natural") != "water":
            continue
        if e["type"] == "way":
            rings = [points(e["geometry"])]
        else:
            rings = join(
                [points(m["geometry"]) for m in e["members"] if m.get("geometry")]
            )
        rings = [r for r in rings if area(r) > WATER_MIN_KM2]
        rings = [simplify(r, WATER_M) for r in rings]
        if rings:
            water.append([packed(r) for r in rings])

    # OSM keeps the land on the LEFT of a coastline, so this coast runs south.
    coast = sorted(join(ways("natural", "coastline")), key=len, reverse=True)
    mainland = coast[0]
    print(
        f"coast from ({mainland[0][0]:.1f}, {mainland[0][1]:.1f}) "
        f"to ({mainland[-1][0]:.1f}, {mainland[-1][1]:.1f}) km"
    )
    sea = simplify(mainland, WATER_M) + [
        (mainland[-1][0], -60), (-60, -60), (-60, 200), (mainland[0][0], 200),
    ]
    islands = [
        simplify(c, WATER_M)
        for c in coast[1:]
        if c[0] == c[-1] and area(c) > WATER_MIN_KM2
    ]
    for c in coast[1:]:
        if c[0] != c[-1]:
            print(f"OPEN COAST left out: {len(c)} points at {c[0]}")

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(
        json.dumps(
            {
                "note": "Generated by tool/build_map.py from OpenStreetMap "
                "(ODbL). Metres east and north of the corner, each point as "
                "the step from the one before. Do not hand-edit.",
                "corner": [LAT0, LNG0],
                "kmPerDegree": [KY, round(KX, 4)],
                "legs": {k: packed(v) for k, v in legs.items()},
                "rail": [packed(r) for r in rail],
                "sea": packed(sea),
                "islands": [packed(i) for i in islands],
                "water": water,
            },
            separators=(",", ":"),
        ),
        encoding="utf-8",
    )
    print(
        f"{len(legs)} legs, {len(rail)} rail, {len(water)} water, "
        f"{len(islands)} islands, {OUT.stat().st_size // 1024} KB"
    )


if __name__ == "__main__":
    main()
