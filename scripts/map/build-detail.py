"""Builds AlertsMap/Resources/detail.bin for the large map: borders, roads, railways, water, forest, built-up areas and settlements.

    python3 -m venv build/detail/venv && build/detail/venv/bin/pip install pyarrow shapely numpy
    build/detail/venv/bin/python scripts/map/build-detail.py download
    node scripts/map/build-map.mjs
    build/detail/venv/bin/python scripts/map/build-detail.py build

The data is the open release of Overture Maps, made from OpenStreetMap (ODbL) and ESA WorldCover (CC BY 4.0).
The sea and the borders around the country are from Natural Earth (public domain).
The format is described in Packages/AlertsKit/Sources/BaseCore/DetailFile.swift.
"""
import collections
import json
import math
import multiprocessing
import struct
import sys
import time
import urllib.request
from pathlib import Path

import numpy as np
import pyarrow.compute as pc
import pyarrow.parquet as pq
import shapely

RELEASE = "2026-12-16.0"
NATURAL_EARTH = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson"
NEIGHBOURS = ["ne_10m_ocean", "ne_10m_admin_0_boundary_lines_land"]
ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / "build" / "detail"
BORDERS = CACHE / "borders.json"
OUTPUT = ROOT / "AlertsMap" / "Resources" / "detail.bin"

# Web Mercator with y growing downwards. One unit is 10 m at the equator and about 6.5 m in Kyiv.
UNITS = 6378137.0 / 10
WEST, NORTH = 21.0, 53.2
EAST, SOUTH = 41.5, 44.0
# How far the sea and the borders of other countries reach.
AROUND = (12.0, 40.0, 50.0, 58.0)
TOP = math.log(math.tan(math.pi / 4 + math.radians(NORTH) / 2))
METRE = 1 / (10 * math.cos(math.radians(49)))  # units in a metre on the ground

# The largest error of a line in metres, for every level of detail.
LEVELS = [(400, 0), (110, 1), (28, 2)]
KINDS = ["sea", "water", "river", "forest", "urban", "trunk", "primary", "secondary", "tertiary", "rail", "abroad", "region"]
CLASSES = {"hamlet": 0, "village": 1, "town": 2, "city": 3}
CAPITAL = 4  # the main city of an oblast

# Mistakes of the source. Every other town over 5,000 people is spelled as in the state register or was renamed after 2023.
CORRECTIONS = {"Сімферопіль": "Сімферополь"}

LINE, POLYGON, MULTIPOLYGON = 1, 3, 6
started = time.time()


def log(*items):
    print(f"{time.time() - started:5.0f} s", *items, flush=True)


# Download


def download():
    import pyarrow.dataset as ds
    import pyarrow.fs as fs

    CACHE.mkdir(parents=True, exist_ok=True)
    for name in NEIGHBOURS:
        urllib.request.urlretrieve(f"{NATURAL_EARTH}/{name}.geojson", CACHE / f"{name}.geojson")
    f = pc.field
    storage = fs.S3FileSystem(anonymous=True, region="us-west-2")
    wanted = [
        ("divisions", "division", ["subtype", "class", "names", "country", "population", "geometry"], f("subtype") == "locality"),
        ("transportation", "segment", ["class", "subclass", "geometry"],
         f("class").isin(["motorway", "trunk", "primary", "secondary", "tertiary", "standard_gauge"])),
        ("base", "water", ["class", "names", "is_intermittent", "geometry"],
         f("subtype").isin(["lake", "reservoir", "river", "ocean", "canal", "water"])),
        ("base", "land_cover", ["subtype", "cartography", "geometry"], f("subtype").isin(["forest", "urban"])),
    ]
    area = (f("bbox", "xmin") < EAST) & (f("bbox", "xmax") > WEST) & (f("bbox", "ymin") < NORTH) & (f("bbox", "ymax") > SOUTH)
    for theme, kind, columns, condition in wanted:
        if (CACHE / f"{kind}.parquet").exists():
            continue
        source = f"overturemaps-us-west-2/release/{RELEASE}/theme={theme}/type={kind}/"
        table = ds.dataset(source, filesystem=storage, format="parquet").to_table(columns=columns, filter=area & condition)
        pq.write_table(table, CACHE / f"{kind}.parquet", compression="zstd")
        log(kind, table.num_rows)


# Shapes


def mercator(points):
    y = np.log(np.tan(np.pi / 4 + np.radians(points[:, 1]) / 2))
    return np.column_stack([np.radians(points[:, 0] - WEST) * UNITS, (TOP - y) * UNITS])


def project(shapes):
    return shapely.transform(shapes, mercator)


def shapes(table):
    return project(shapely.from_wkb(np.array(table["geometry"].to_pylist(), dtype=object)))


def parts(value):
    return shapely.get_parts(shapely.get_parts(np.atleast_1d(np.asarray(value, dtype=object))))


def ring_lines(rings):
    return project(shapely.linearrings(np.concatenate(rings), indices=np.repeat(np.arange(len(rings)), [len(ring) for ring in rings])))


def country(borders):
    return shapely.union_all(shapely.make_valid(shapely.polygons(ring_lines(borders["land"]))))


def neighbours(ukraine):
    """The sea outside of the square of the detailed data, and the borders between other countries."""
    read = lambda name: shapely.make_valid(np.array([
        shapely.geometry.shape(f["geometry"]) for f in json.loads((CACHE / f"{name}.geojson").read_text())["features"]], dtype=object))
    sea, borders = [project(shapely.intersection(read(name), shapely.box(*AROUND))) for name in NEIGHBOURS]
    # A small overlap, else a thin line shows where the two seas meet.
    sea = parts(shapely.difference(sea, shapely.buffer(view_box(), -400 * METRE, join_style="mitre")))
    # The source draws a border around Crimea, so nothing near our own border is taken from it.
    borders = parts(shapely.difference(shapely.union_all(borders), shapely.buffer(ukraine, 12000 * METRE)))
    return sea[shapely.get_type_id(sea) == POLYGON], borders[shapely.get_type_id(borders) == LINE]


def view_box():
    return shapely.box(0, 0, *mercator(np.array([[EAST, SOUTH]]))[0])


def lines(source, shortest, tolerance, clip):
    merged = parts(shapely.line_merge(shapely.multilinestrings(source)))
    merged = merged[shapely.length(merged) >= shortest * METRE]
    result = parts(shapely.intersection(shapely.simplify(merged, tolerance * METRE, preserve_topology=False), clip))
    return result[(shapely.get_type_id(result) == LINE) & (shapely.length(result) > 0)]


def polygons(source, smallest, tolerance):
    result = parts(shapely.simplify(source, tolerance * METRE))
    result = result[(shapely.get_type_id(result) == POLYGON) & (shapely.area(result) >= smallest * METRE**2)]
    return np.array([
        shapely.Polygon(p.exterior, [h for h in p.interiors if shapely.Polygon(h).area >= smallest * METRE**2]) for p in result
    ], dtype=object)


def merge_square(job):
    """Joins the pieces in one square. Gaps narrower than two `closing` disappear."""
    pieces, square, closing, tolerance, smallest = job
    pieces, square = shapely.from_wkb(pieces), shapely.from_wkb(square)
    options = {"quad_segs": 1, "join_style": "mitre"}
    if closing:
        pieces = shapely.buffer(shapely.simplify(pieces, tolerance * METRE / 3), closing * METRE, **options)
    joined = shapely.union_all(pieces)
    if closing:
        joined = shapely.buffer(joined, -closing * METRE * 1.05, **options)
    return [shapely.to_wkb(p) for p in polygons(shapely.intersection(joined, square), smallest, tolerance)]


def merge(source, area, side, closing, tolerance, smallest):
    source = source[shapely.area(source) >= smallest * METRE**2 / 12]
    tree = shapely.STRtree(source)
    left, top, right, bottom = area.bounds
    side *= METRE
    jobs = []
    for x in np.arange(left, right, side):
        for y in np.arange(top, bottom, side):
            square = shapely.box(x, y, x + side, y + side)
            found = tree.query(square, predicate="intersects") if area.intersects(square) else []
            if len(found):
                jobs.append((shapely.to_wkb(source[found]), shapely.to_wkb(shapely.intersection(square, area)), closing, tolerance, smallest))
    with multiprocessing.Pool() as pool:
        results = pool.map(merge_square, jobs, chunksize=2)
    return shapely.from_wkb(np.array([p for result in results for p in result], dtype=object))


# File


def varint(number, data):
    number = (number << 1) ^ (number >> 63)
    while number > 127:
        data.append(number & 127 | 128)
        number >>= 7
    data.append(number)


def encode(shape, data):
    """The number of lines, then for every line the number of points and the steps between them."""
    if shape.geom_type == "Polygon":
        # Holes run the other way, so shapes that overlap can be filled together.
        shape = shapely.orient_polygons(shape)
        rings = [shape.exterior.coords] + [r.coords for r in shape.interiors]
    else:
        rings = [part.coords for part in getattr(shape, "geoms", [shape])]
    varint(len(rings), data)
    for ring in rings:
        points = np.rint(np.asarray(ring)).astype(np.int64)
        moved = np.concatenate([[True], (np.diff(points, axis=0) != 0).any(axis=1)])
        points = points[moved] if moved.sum() > 1 else points
        varint(len(points), data)
        for x, y in np.diff(points, axis=0, prepend=0).tolist():
            varint(x, data)
            varint(y, data)


def settlements(area):
    """Names are Ukrainian only. In the source the first name of a place in Crimea is Russian, so it is never used there."""
    table = pq.read_table(CACHE / "division.parquet")
    rows = table.drop(["geometry"]).to_pylist()
    points = shapes(table)
    shapely.prepare(area)
    result, skipped = [], collections.Counter()
    capitals = {"Луцьк", "Дніпро", "Ужгород", "Запоріжжя", "Кропивницький", "Київ", "Донецьк", "Луганськ", "Сімферополь", "Севастополь", "Львів", "Одеса",
                "Вінниця", "Житомир", "Івано-Франківськ", "Миколаїв", "Полтава", "Рівне", "Суми", "Тернопіль", "Харків", "Херсон", "Хмельницький",
                "Черкаси", "Чернівці", "Чернігів"}
    for row, point, inside in zip(rows, points, shapely.contains(area, points)):
        # Places without a class are communities, they carry the name of a town a second time.
        if not inside or row["subtype"] != "locality" or row["class"] is None:
            continue
        name = dict(row["names"]["common"] or []).get("uk") or (row["names"]["primary"] if row["country"] == "UA" else None)
        name = CORRECTIONS.get(name, name)
        if name is None or name.endswith("громада") or any(c in "ыэъё" for c in name.lower()) or name.isascii():
            skipped[name] += 1
            continue
        result.append((int(point.x), int(point.y), row["population"] or 0, row["class"] or "", name.replace("’", "'").replace("ʼ", "'")))
    log("settlements", len(result), "skipped", dict(skipped))
    known = {place[4] for place in result}
    for name in ["Київ", "Шептицький", "Звягель", "Самар", "Берестин", "Хрустальний", "Південноукраїнськ", "Дніпро", "Бахмут", "Сіверськодонецьк",
                 "Сімферополь", "Євпаторія", "Феодосія", "Керч", "Севастополь", "Донецьк", "Луганськ", "Чорноморськ", "Подільськ"]:
        assert name in known, f"{name} is missing"
    for name in ["Червоноград", "Новомосковськ", "Красноград", "Сєвєродонецьк", "Новоград-Волинський", "Дніпропетровськ", "Кіровоград"]:
        assert name not in {place[4] for place in result if place[2] > 5000}, f"{name} is an old name"
    result.sort(key=lambda place: (-place[2], place[4], place[0]))
    data = bytearray()
    for x, y, population, kind, name in result:
        is_capital = name in capitals and kind == "city"
        capitals -= {name} if is_capital else set()
        text = name.encode()
        data += struct.pack("<iiIBB", x, y, population, CAPITAL if is_capital else CLASSES.get(kind, 1), len(text)) + text
    assert not capitals, capitals
    return len(result), data


def build():
    borders = json.loads(BORDERS.read_text())
    ukraine = country(borders)
    clip = shapely.simplify(shapely.buffer(ukraine, 400 * METRE), 200 * METRE)
    shapely.prepare(clip)
    layers = {}

    def add(kind, level, result):
        layers[kind, level] = result
        log(kind, level, len(result), "shapes", int(shapely.get_num_coordinates(result).sum()), "points")

    table = pq.read_table(CACHE / "segment.parquet")
    kinds = np.array(table["class"].to_pylist())
    is_link = np.array(table["subclass"].to_pylist(), dtype=object) == "link"
    roads = shapes(table)
    used = shapely.intersects(clip, roads) & ~is_link
    of = lambda *names: roads[used & np.isin(kinds, names)]
    for tolerance, level in LEVELS:
        add("trunk", level, lines(of("motorway", "trunk"), 3 * tolerance, tolerance, clip))
        if level >= 1:
            add("primary", level, lines(of("primary"), 3 * tolerance, tolerance, clip))
            add("secondary", level, lines(of("secondary"), 3 * tolerance, tolerance, clip))
            add("rail", level, lines(of("standard_gauge"), 1500 if level == 1 else 700, tolerance, clip))
        if level == 2:
            add("tertiary", level, lines(of("tertiary"), 300, tolerance, clip))

    table = pq.read_table(CACHE / "water.parquet")
    kinds = np.array(table["class"].to_pylist())
    lasting = ~np.array([bool(value) for value in table["is_intermittent"].to_pylist()])
    named = np.array([value is not None for value in table["names"].to_pylist()])
    water = shapes(table)
    kind_of_shape = shapely.get_type_id(water)
    inside = shapely.intersects(clip, water)
    bodies = shapely.make_valid(water[inside & lasting & np.isin(kind_of_shape, (POLYGON, MULTIPOLYGON)) & np.isin(
        kinds, ["water", "lake", "reservoir", "oxbow", "lagoon", "river", "canal", "tidal_channel", "water_storage", "basin"])])
    streams = water[inside & named & (kind_of_shape == LINE) & (kinds == "river")]
    ocean = shapely.intersection(shapely.make_valid(water[kinds == "ocean"]), view_box())
    far_sea, far_borders = neighbours(ukraine)
    add("abroad", 0, lines(far_borders, 0, 400, shapely.box(-1e6, -1e6, 1e6, 1e6)))
    for (tolerance, level), smallest, shortest in zip(LEVELS, (6e6, 4e5, 2.5e4), (60000, 15000, 3000)):
        add("water", level, merge(bodies, clip, 60000, 0, tolerance, smallest))
        add("river", level, lines(streams, shortest, tolerance, clip))
        add("sea", level, np.concatenate([polygons(ocean, 1e6, tolerance), polygons(far_sea, 1e7, 400)]))

    table = pq.read_table(CACHE / "land_cover.parquet")
    table = table.filter(pc.equal(pc.struct_field(table["cartography"], "min_zoom"), 8))
    kinds = np.array(table["subtype"].to_pylist())
    cover = shapely.make_valid(shapes(table))
    inside = shapely.intersects(clip, cover)
    for kind, smallest in (("forest", (1.2e6, 1.5e5, 1.2e7)), ("urban", (6e5, 8e4, 5e6))):
        source = cover[inside & (kinds == kind)]
        add(kind, 0, merge(source, clip, 120000, 500, 450, smallest[2]))
        add(kind, 1, merge(source, clip, 60000, 220, 120, smallest[0]))
        add(kind, 2, merge(source, clip, 30000, 70, 45, smallest[1]))

    data, index = bytearray(), []

    def write(kind, level, region, shape):
        start = len(data)
        encode(shape, data)
        box = [math.floor(v) for v in shape.bounds[:2]] + [math.ceil(v) for v in shape.bounds[2:]]
        index.append(struct.pack("<BBHiiiiII", KINDS.index(kind), level, region, *box, start, len(data) - start))

    for (kind, level), result in layers.items():
        for shape in result:
            write(kind, level, 0, shape)
    # One item for every region of map.bin, in the same order.
    for number, rings in enumerate(borders["regions"]):
        write("region", 2, number, shapely.multilinestrings([ring for ring in ring_lines(rings)]))
    count, places = settlements(ukraine)
    OUTPUT.write_bytes(struct.pack("<4sIIIIddd", b"DET1", len(index), len(data), count, len(borders["regions"]), WEST, TOP, UNITS) + b"".join(index) + data + places)
    log(OUTPUT, OUTPUT.stat().st_size // 1000, "KB")


if __name__ == "__main__":
    {"download": download, "build": build}[sys.argv[1]]()
