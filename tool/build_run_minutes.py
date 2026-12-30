"""Builds assets/stations/run_minutes.json: the normal minutes from each station
to the next, both ways, for the arrival estimate in Travel Mode.

    python tool/build_run_minutes.py <folder of timetables as markdown>

The railway's public timetables (one markdown table per page, a station per row,
a train per column) are read train by train. A leg's minutes are the MEDIAN over
the trains that call at BOTH of its stations. Published times are whole minutes,
so a single leg is coarse and a sum of legs is not.

A leg no timetable covers is LEFT OUT. The app then shows no estimate for a ride
that crosses it, which is the honest answer.
"""
import collections
import glob
import json
import re
import statistics
import sys

STATIONS = "assets/stations/mumbai_suburban.json"
OUT = "assets/stations/run_minutes.json"
# How the timetables spell or shorten the names. "Dadar" is a
# different station in the Western books, so that one is resolved per book.
ALIASES = {
    "Kalva": "kalwa", "Diva": "diva", "Diwa": "diva", "Umbermalli": "umbermali",
    "Mumbai CSMT": "csmt", "Neral": "neral", "Dadar": "dadar",
    "Ramnagar": "ram_mandir", "Ram nagar": "ram_mandir", "Seweri": "sewri",
    "Khar": "khar_road", "Santacurtz": "santacruz", "Jogeswari": "jogeshwari",
    "King's Circle": "kings_circle", "Kings Circle": "kings_circle",
    "Seawoods Darave Karave": "seawoods", "Seawood Darave Karave": "seawoods",
    "Belapur CBD": "belapur", "GTB Nagar": "gtb_nagar",
    "M'bai Central (L)": "mumbai_central", "Mahalakshmi": "mahalaxmi",
    "Kandivli": "kandivali", "Kandivali": "kandivali",
    "Mahim Jn.": "mahim", "Mahim Jn": "mahim", "Mahim": "mahim",
    "TNA": "thane", "DIGH": "digha", "AIRL": "airoli", "RABE": "rabale",
    "GNSL": "ghansoli", "KPHN": "koparkhairane", "TUH": "turbhe",
    "SNPD": "sanpada", "VSH": "vashi", "JNJ": "juinagar", "NEU": "nerul",
    "SWDV": "seawoods", "BEPR": "belapur", "KHAG": "kharghar",
    "MANR": "mansarovar", "KNDS": "khandeshwar", "PNVL": "panvel",
}


def norm(s):
    return re.sub(r"[^a-z]", "", s.lower())


def minutes(cell):
    m = re.match(r"^(\d{1,2}):(\d\d)$", cell.strip())
    return int(m[1]) * 60 + int(m[2]) if m else None


def split_names(cell, ids):
    """The stations in one cell. A badly read page puts several in one row."""
    words, found = re.sub(r"^Stations", "", cell).split(), []
    while words:
        for n in range(min(5, len(words)), 0, -1):
            station = ids.get(norm("".join(words[:n])))
            if station:
                found.append(station)
                words = words[n:]
                break
        else:
            return []
    return found


def trains(folder, ids):
    for path in sorted(glob.glob(folder + "/*.md")):
        text = open(path, encoding="utf-8").read()
        book = dict(ids)
        if "churchgate" in text.lower():
            book[norm("Dadar")] = "dadar_western"
        block = []
        for line in text.splitlines() + ["end"]:
            rows = []
            if line.startswith("|"):
                cells = line.strip()[1:-1].split("|")
                names = split_names(cells[0], book)
                if not names:
                    continue
                times = [c.split() for c in cells[1:]]
                for i, station in enumerate(names):
                    rows.append((station, [
                        t[i] if len(t) == len(names) else "" for t in times
                    ]))
            elif not line.strip() or line.startswith("*"):
                continue
            if not rows or (block and rows[0][0] == block[0][0]):
                yield from columns(block)
                block = []
            block.extend(rows)


def columns(block):
    if len(block) < 4:
        return
    width = collections.Counter(len(r[1]) for r in block).most_common(1)[0][0]
    rows = [r for r in block if len(r[1]) == width]
    for c in range(width):
        calls = [(s, minutes(r[c])) for s, r in rows]
        calls = [x for x in calls if x[1] is not None]
        if len(calls) < 4:
            continue
        run = [calls[0]]
        for s, t in calls[1:]:
            run.append((s, t + 1440 if t < run[-1][1] - 600 else t))
        # A column that jumps about is a page read wrongly, not a train.
        if all(0 < b[1] - a[1] < 45 for a, b in zip(run, run[1:])):
            yield run


def main():
    data = json.load(open(STATIONS, encoding="utf-8"))
    ids = {norm(s["name"]): s["id"] for s in data["stations"]}
    known = set(ids.values())
    for name, station in ALIASES.items():
        assert station in known, station
        ids[norm(name)] = station
    legs = collections.defaultdict(list)
    for run in trains(sys.argv[1], ids):
        for a, b in zip(run, run[1:]):
            legs[a[0], b[0]].append(b[1] - a[1])
    out, missing = {}, []
    for line in data["lines"]:
        stops = line.get("stationIds") or line["stations"]
        stops = [s if isinstance(s, str) else s["id"] for s in stops]
        for a, b in list(zip(stops, stops[1:])) + list(zip(stops[1:], stops)):
            # The other way serves where a page hid one direction.
            seen = legs.get((a, b), [])
            if len(seen) < 3:
                seen = legs.get((b, a), [])
            if len(seen) >= 3:
                out[f"{a}>{b}"] = statistics.median(seen)
            else:
                missing.append(f"{line['id']} {a}>{b}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        json.dump(dict(sorted(out.items())), f, indent=1)
        f.write("\n")
    print(f"{len(out)} legs. No timetable for {len(missing)}:")
    print("\n".join(missing))


main()
