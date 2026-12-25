// Builds AlertsMap/Resources/map.bin from the open boundaries of Ukraine,
// and build/detail/borders.json, the same regions with fine borders for build-detail.py.
// Neighbours share their borders while they are simplified, so there are no gaps between them.
// The format is described in Packages/AlertsKit/Sources/BaseCore/MapFile.swift.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { topology } from "topojson-server";
import { merge, feature } from "topojson-client";
import { presimplify, simplify, filter, filterWeight } from "topojson-simplify";

const commit = "811239e43aaefa07e3e23b28770731087d75456c";
const source = `https://raw.githubusercontent.com/slawomirmatuszak/ukrainian_geodata/${commit}`;
const output = join(dirname(fileURLToPath(import.meta.url)), "../../AlertsMap/Resources/map.bin");

// The identifiers of alerts.in.ua.
const oblastUIDs = {
  "Хмельницька область": 3, "Вінницька область": 4, "Рівненська область": 5, "Волинська область": 8, "Дніпропетровська область": 9,
  "Житомирська область": 10, "Закарпатська область": 11, "Запорізька область": 12, "Івано-Франківська область": 13, "Київська область": 14,
  "Кіровоградська область": 15, "Луганська область": 16, "Миколаївська область": 17, "Одеська область": 18, "Полтавська область": 19,
  "Сумська область": 20, "Тернопільська область": 21, "Харківська область": 22, "Херсонська область": 23, "Черкаська область": 24,
  "Чернігівська область": 25, "Чернівецька область": 26, "Львівська область": 27, "Донецька область": 28,
  "Автономна Республіка Крим": 29, "м. Севастополь": 30, "м. Київ": 31,
};
// The boundaries are from 2020, these districts were renamed later.
const renamed = {
  "Володимир-Волинський": "Володимирський", "Новоград-Волинський": "Звягельський", "Новомосковський": "Самарівський",
  "Сєвєродонецький": "Сіверськодонецький", "Червоноградський": "Шептицький", "Красноградський": "Берестинський",
  "Маріупольский": "Маріупольський", // a typo in the source
  "Попаснянський": "Сіверськодонецький", // joined in 2020
};
// Communities renamed after 2020, with the district they are in. A name that is missing here
// still works: the app then marks the whole district.
const renamedCommunities = {
  "Володимирський район/Володимир-Волинська громада": "Володимирська громада",
  "Звягельський район/Новоград-Волинська громада": "Звягельська громада",
  "Самарівський район/Новомосковська громада": "Самарівська громада",
  "Шептицький район/Червоноградська громада": "Шептицька громада",
  "Берестинський район/Красноградська громада": "Берестинська громада",
  "Лозівський район/Первомайська громада": "Златопільська громада",
  "Синельниківський район/Першотравенська громада": "Шахтарська громада",
  "Вознесенський район/Южноукраїнська громада": "Південноукраїнська громада",
  "Одеський район/Южненська громада": "Південнівська громада",
  "Звенигородський район/Ватутінська громада": "Багачевська громада",
};
// Mistakes of the source, by its own number of the community: 341 lies in another district, 1446 has a typo in its name.
const corrected = { 341: { rayon: "Прилуцький район" }, 1446: { hromada: "Андріївська селищна громада" } };
const crimea = "Автономна Республіка Крим";
const read = (name) => JSON.parse(readFileSync(new URL(name, import.meta.url), "utf8"));
// The main town of every region, for the English names and for the search. Two towns if a district has two communities with one name.
const places = read("places.json");

const load = async (name) => {
  const response = await fetch(`${source}/${name}.geojson`);
  if (!response.ok) throw new Error(`${name}: HTTP ${response.status}`);
  return (await response.json()).features;
};
const clean = (text) => text.replace(/[’ʼ`]/g, "'").trim();
const raionName = (text) => {
  const base = clean(text).replace(/ район$/, "");
  return `${renamed[base] ?? base} район`;
};

// Leaves out the words "city" and "territorial" in the name of a hromada.
const communityName = (text) => `${clean(text).replace(/\s+(сільська|селищна|міська|територіальна)\s.*$/, "").replace(/ громада$/, "")} громада`;

const [raions, hromadas, regions] = await Promise.all(["rayony", "hromady", "regiony"].map(load));
for (const f of hromadas) Object.assign(f.properties, corrected[f.properties.id]);
const inCrimea = (f) => /крим/i.test(f.properties.region);
const oblastOf = new Map(hromadas.filter((f) => !inCrimea(f)).map((f) => [raionName(f.properties.rayon), f.properties.region]));

const districts = raions.map((f) => {
  const name = raionName(f.properties.rayon);
  return { type: "Feature", geometry: f.geometry, properties: { name, oblast: oblastOf.get(name) ?? crimea } };
});
const city = (f, name) => ({ type: "Feature", geometry: f.geometry, properties: { name, oblast: name } });
districts.push(city(hromadas.find((f) => f.properties.region === "Київ"), "м. Київ"));
districts.push(city(regions.find((f) => f.properties.region === "Севастополь"), "м. Севастополь"));
const communities = hromadas.filter((f) => !inCrimea(f) && f.properties.region !== "Київ").map((f) => ({
  type: "Feature", geometry: f.geometry,
  properties: { name: communityName(f.properties.hromada), raion: raionName(f.properties.rayon), oblast: f.properties.region },
}));
for (const { properties: p } of communities) p.name = renamedCommunities[`${p.raion}/${p.name}`] ?? p.name;

// Web Mercator, scaled to 16000 units of width. Integers fit into Int16.
const radians = Math.PI / 180;
const mercator = (lat) => Math.log(Math.tan(Math.PI / 4 + (lat * radians) / 2));
let west = 180, east = -180, south = 90, north = -90;
const visit = (c, use) => (typeof c[0] === "number" ? use(c) : c.forEach((part) => visit(part, use)));
for (const f of districts) visit(f.geometry.coordinates, ([x, y]) => {
  west = Math.min(west, x); east = Math.max(east, x); south = Math.min(south, y); north = Math.max(north, y);
});
const width = 16000;
const scale = width / ((east - west) * radians);
const height = Math.ceil((mercator(north) - mercator(south)) * scale);
// `fine` divides every unit into so many parts.
const projected = (features, fine) => {
  const project = (c) => typeof c[0] === "number"
    ? [Math.round((c[0] - west) * radians * scale * fine), Math.round((mercator(north) - mercator(c[1])) * scale * fine)]
    : c.map(project);
  return features.map((f) => ({ ...f, geometry: { type: f.geometry.type, coordinates: project(f.geometry.coordinates) } }));
};

const reduce = (features, area) => {
  let result = presimplify(topology({ all: { type: "FeatureCollection", features } }));
  result = simplify(result, area);
  return filter(result, filterWeight(result, area));
};
// The communities in the source do not touch everywhere. The cracks and crumbs between them would look like dirt.
// The mean width of a ring in units; one point of the panel is about 39 units.
const meanWidth = (ring) => {
  let area = 0, length = 0;
  for (let i = 1; i < ring.length; i += 1) {
    const [x1, y1] = ring[i - 1], [x2, y2] = ring[i];
    area += x1 * y2 - x2 * y1;
    length += Math.hypot(x2 - x1, y2 - y1);
  }
  return length ? Math.abs(area) / length : 0;
};
const rings = (geometry, least = 25) => {
  const polygons = geometry.type === "Polygon" ? [geometry.coordinates] : geometry.type === "MultiPolygon" ? geometry.coordinates : [];
  const largest = Math.max(0, ...polygons.map(([outer]) => meanWidth(outer)));
  return polygons.filter(([outer]) => meanWidth(outer) >= Math.min(least, largest))
    .flatMap(([outer, ...holes]) => [outer, ...holes.filter((hole) => meanWidth(hole) >= least)]);
};
// All regions in the order of the file: oblasts, raions, communities. A parent always comes before its parts.
const raionUIDs = read("raions.json");
const build = (fine, largeArea, smallArea) => {
  const main = reduce(projected(districts, fine), largeArea), smallSource = projected(communities, fine), small = reduce(smallSource, smallArea);
  const records = [];
  const add = (kind, uid, parent, name, town, geometry) => {
    if (town === undefined) throw new Error(`No town: ${name}`);
    const shape = rings(geometry, 25 * fine);
    if (!shape.length) throw new Error(`No shape: ${name}`);
    records.push({ kind, uid, parent, name, town, rings: shape });
    return records.length - 1;
  };
  const parts = main.objects.all.geometries;
  const oblastIndex = new Map();
  for (const [name, uid] of Object.entries(oblastUIDs)) {
    oblastIndex.set(name, add(0, uid, -1, name, places.oblasts[name], merge(main, parts.filter((g) => g.properties.oblast === name))));
  }
  const raionIndex = new Map();
  for (const g of parts) {
    const { name, oblast } = g.properties;
    if (oblastUIDs[name]) continue;
    if (raionUIDs[name] === undefined && oblast !== crimea) throw new Error(`No identifier: ${name}`);
    raionIndex.set(name, add(1, raionUIDs[name] ?? 0, oblastIndex.get(oblast), name, places.raions[name], feature(main, g).geometry));
  }
  for (const name of Object.keys(raionUIDs)) if (!raionIndex.has(name)) throw new Error(`No boundary: ${name}`);
  const simplified = new Map(small.objects.all.geometries.map((g) => [g.properties, feature(small, g).geometry]));
  const used = new Map();
  for (const f of smallSource) {
    const { name, raion } = f.properties;
    if (!raionIndex.has(raion)) throw new Error(`No district: ${raion}`);
    const town = places.communities[raion][name.replace(/ громада$/, "")], key = `${raion}/${name}`, turn = used.get(key) ?? 0;
    used.set(key, turn + 1);
    // A community that is too small to be simplified keeps its original shape.
    add(2, 0, raionIndex.get(raion), name, Array.isArray(town) ? town[turn] : town, simplified.get(f.properties) ?? f.geometry);
  }
  return { records, land: rings(merge(main, parts), 25 * fine) };
};
// The panel shows 16000 units in about 840 pixels, so details below one pixel are left out.
const { records, land } = build(1, 260, 160);

const bytes = [];
const u8 = (v) => bytes.push(v & 255);
const u16 = (v) => { if (v < 0 || v > 65535) throw new Error(`Out of range: ${v}`); u8(v); u8(v >> 8); };
const f64 = (v) => bytes.push(...new Uint8Array(new Float64Array([v]).buffer));
const i16 = (v) => { if (v < -32768 || v > 32767) throw new Error(`Out of range: ${v}`); u16(v & 65535); };
const line = (points) => { u16(points.length); for (const [x, y] of points) { i16(x); i16(y); } };
for (const c of "AMP2") u8(c.charCodeAt(0));
u16(width); u16(height); f64(west); f64(mercator(north)); f64(scale); u16(records.length);
for (const r of records) {
  u8(r.kind); u16(r.uid); i16(r.parent);
  for (const text of [r.name, r.town]) { const name = new TextEncoder().encode(text); u8(name.length); name.forEach(u8); }
  u16(r.rings.length); r.rings.forEach(line);
}
u16(land.length); land.forEach(line);

mkdirSync(dirname(output), { recursive: true });
writeFileSync(output, Uint8Array.from(bytes));
const points = records.map((r) => r.rings.reduce((n, ring) => n + ring.length, 0));
const sum = (kind) => records.reduce((n, r, i) => n + (r.kind === kind ? points[i] : 0), 0);
console.log(`${width}×${height}, ${bytes.length} bytes`);
for (const kind of [0, 1, 2]) console.log(["oblasts", "raions", "hromadas"][kind], records.filter((r) => r.kind === kind).length, "points", sum(kind));

// Fine borders, one unit is about 8 m. The large map shows at most 50 m in a point.
const fine = build(10, 150, 150);
if (fine.records.some((r, i) => r.name !== records[i].name || r.kind !== records[i].kind)) throw new Error("The order of the regions differs");
const back = (rings) => rings.map((ring) => ring.map(([x, y]) => [
  +(west + x / 10 / scale / radians).toFixed(6), +((2 * Math.atan(Math.exp(mercator(north) - y / 10 / scale)) - Math.PI / 2) / radians).toFixed(6),
]));
const borders = join(dirname(fileURLToPath(import.meta.url)), "../../build/detail/borders.json");
mkdirSync(dirname(borders), { recursive: true });
writeFileSync(borders, JSON.stringify({ regions: fine.records.map((r) => back(r.rings)), land: back(fine.land) }));
console.log("fine points", fine.records.reduce((n, r) => n + r.rings.reduce((m, ring) => m + ring.length, 0), 0));
