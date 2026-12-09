// The MBTiles reader of the map maker (site/tools/offlinemap/mbtiles.js): a read-only SQLite reader that
// reads only the pages it needs from a File, so a file of several GB works in a browser. The files are
// made here with node:sqlite in the layouts tools write: a plain tiles table with an index (MBTiles
// spec, tippecanoe, MOBAC), map + images (mbutil), tiles_shallow WITHOUT ROWID + tiles_data
// (planetiler --compact), and one with no index at all.   node site/test/test_mbtiles.mjs
import { DatabaseSync } from 'node:sqlite';
import { openAsBlob, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { gzipSync } from 'node:zlib';
import { openMbtiles, MbtilesFetcher, schemaOfLayers } from '../tools/offlinemap/mbtiles.js';
import { bayer, toDitherBits, rasterLevels } from '../tools/offlinemap/raster.js';

let bad = 0, n = 0;
function check(name, ok, info = '') {
  n++;
  if (ok) console.log('ok   ', name);
  else { bad++; console.log('FAIL ', name, info); }
}
const DIR = mkdtempSync(join(tmpdir(), 'mbt-'));

// a tile's bytes: tells z/x/y apart, and long enough (size) to need overflow pages when asked
const body = (z, x, y, size = 40) => {
  const b = Buffer.alloc(size);
  b.write(`t${z}/${x}/${y};`);
  for (let i = 12; i < size; i++) b[i] = (z * 31 + x * 7 + y * 13 + i) & 255;
  return b;
};
const tms = (z, y) => 2 ** z - 1 - y;
const META = (fmt, extra = {}) => ({ name: 'Test map', format: fmt, bounds: '28.9,40.9,29.1,41.1', minzoom: '10', maxzoom: '12', ...extra });
// every tile at z 10..12 in a small square around Istanbul (XYZ), the big ones at z12
const WANT = [];
for (const z of [10, 11, 12]) {
  const s = 2 ** (z - 10);
  for (let x = 595 * s; x < 597 * s; x++) for (let y = 383 * s; y < 385 * s; y++) WANT.push([z, x, y]);
}
const sizeOf = (z) => (z === 12 ? 5000 : 40);

function make(name, layout, { pageSize = 1024, fmt = 'png', meta = {} } = {}) {
  const path = join(DIR, name);
  const db = new DatabaseSync(path);
  db.exec(`PRAGMA page_size=${pageSize};`);
  db.exec('CREATE TABLE metadata (name text, value text);');
  const m = db.prepare('INSERT INTO metadata VALUES (?, ?)');
  for (const [k, v] of Object.entries(META(fmt, meta))) m.run(k, v);
  if (layout === 'plain' || layout === 'noindex' || layout === 'pk') {
    db.exec(layout === 'pk'   // planetiler, MOBAC: the key as a table constraint (an automatic index, no sql)
      ? 'CREATE TABLE tiles (zoom_level integer, tile_column integer, tile_row int, tile_data blob, primary key(zoom_level, tile_column, tile_row));'
      : 'CREATE TABLE tiles (zoom_level integer, tile_column integer, tile_row integer, tile_data blob);');
    if (layout === 'plain') db.exec('CREATE UNIQUE INDEX tile_index on tiles (zoom_level, tile_column, tile_row);');
    const ins = db.prepare('INSERT INTO tiles VALUES (?, ?, ?, ?)');
    for (const [z, x, y] of WANT) ins.run(z, x, tms(z, y), body(z, x, y, sizeOf(z)));
    // other tiles around, so the trees have more than one level and a range must be cut out of them
    for (let x = 0; x < 300; x++) ins.run(11, 1000 + x, 7, body(11, 1000 + x, 7));
  } else if (layout === 'mbutil') {
    db.exec(`CREATE TABLE map (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_id TEXT, grid_id TEXT);
      CREATE TABLE images (tile_data blob, tile_id text);
      CREATE UNIQUE INDEX map_index on map (zoom_level, tile_column, tile_row);
      CREATE UNIQUE INDEX images_id on images (tile_id);
      CREATE VIEW tiles AS SELECT map.zoom_level AS zoom_level, map.tile_column AS tile_column, map.tile_row AS tile_row,
        images.tile_data AS tile_data FROM map JOIN images ON images.tile_id = map.tile_id;`);
    const im = db.prepare('INSERT INTO images VALUES (?, ?)'), mp = db.prepare('INSERT INTO map VALUES (?, ?, ?, ?, NULL)');
    for (const [z, x, y] of WANT) { const id = `h${z}x${x}y${y}`; im.run(body(z, x, y, sizeOf(z)), id); mp.run(z, x, tms(z, y), id); }
    for (let x = 0; x < 300; x++) { im.run(body(11, 1000 + x, 7), `o${x}`); mp.run(11, 1000 + x, 7, `o${x}`); }
  } else if (layout === 'compact') {
    db.exec(`CREATE TABLE tiles_shallow (zoom_level integer, tile_column integer, tile_row integer, tile_data_id integer,
        primary key(zoom_level, tile_column, tile_row)) without rowid;
      CREATE TABLE tiles_data (tile_data_id integer primary key, tile_data blob);
      CREATE VIEW tiles AS SELECT tiles_shallow.zoom_level AS zoom_level, tiles_shallow.tile_column AS tile_column,
        tiles_shallow.tile_row AS tile_row, tiles_data.tile_data AS tile_data
        FROM tiles_shallow JOIN tiles_data ON tiles_shallow.tile_data_id = tiles_data.tile_data_id;`);
    const dt = db.prepare('INSERT INTO tiles_data VALUES (?, ?)'), sh = db.prepare('INSERT INTO tiles_shallow VALUES (?, ?, ?, ?)');
    let id = 1;
    for (const [z, x, y] of WANT) { dt.run(id, body(z, x, y, sizeOf(z))); sh.run(z, x, tms(z, y), id++); }
    for (let x = 0; x < 300; x++) { dt.run(id, body(11, 1000 + x, 7)); sh.run(11, 1000 + x, 7, id++); }
  }
  db.close();
  return path;
}

async function open(path) { return openMbtiles(await openAsBlob(path)); }
const same = (a, b) => a && b && a.length === b.length && Buffer.from(a).equals(Buffer.from(b));

for (const layout of ['plain', 'pk', 'mbutil', 'compact', 'noindex']) {
  for (const pageSize of [1024, 4096, 65536]) {
    const f = await open(make(`${layout}-${pageSize}.mbtiles`, layout, { pageSize }));
    const tag = `${layout}, ${pageSize} B pages`;
    check(`${tag}: metadata`, f.meta.name === 'Test map' && f.format === 'png' && f.kind === 'raster' && f.minzoom === 10 && f.maxzoom === 12
      && f.bounds.join() === '28.9,40.9,29.1,41.1', JSON.stringify([f.meta, f.format, f.kind, f.minzoom, f.maxzoom, f.bounds]));
    let wrong = [];
    for (const [z, x, y] of WANT) {
      const t = await f.tile(z, x, y);
      if (!same(t, body(z, x, y, sizeOf(z)))) wrong.push(`${z}/${x}/${y}: ${t ? t.length : t}`);
    }
    check(`${tag}: every tile reads back (XYZ rows; 5000 B tiles over overflow pages)`, wrong.length === 0, wrong.slice(0, 4).join('; '));
    check(`${tag}: a missing tile is null`, (await f.tile(12, 1, 1)) === null && (await f.tile(9, 297, 191)) === null);
    const r = { x0: 2386, y0: 1534, nx: 3, ny: 2 };   // the last 2 x 2 of the square and a column past it
    const got = await f.tilesIn(12, r);
    const keys = [...got.keys()].sort();
    check(`${tag}: tilesIn gives the tiles of a range and no others`, keys.join() === ['12/2386/1534', '12/2386/1535', '12/2387/1534', '12/2387/1535'].sort().join()
      && same(got.get('12/2387/1535'), body(12, 2387, 1535, 5000)), keys.join());
  }
}

// only the pages needed are read: a tile from a file of a few MB reads a few KB
{
  const path = make('reads.mbtiles', 'plain', { pageSize: 4096 });
  const blob = await openAsBlob(path);
  let bytes = 0;
  const counted = { size: blob.size, slice: (a, b) => { bytes += b - a; return blob.slice(a, b); } };
  const f = await openMbtiles(counted);
  const before = bytes;
  await f.tile(11, 1192, 768);
  check('one tile reads a handful of pages, not the file', bytes - before <= 8 * 4096, `${bytes - before} of ${blob.size}`);
}

// vector files: the layout of their layers names the schema; tiles are gunzipped for MapLibre
{
  check('OpenMapTiles layers', schemaOfLayers([{ id: 'transportation' }, { id: 'water' }, { id: 'place' }]) === 'openmaptiles');
  check('Shortbread layers', schemaOfLayers([{ id: 'streets' }, { id: 'water_polygons' }, { id: 'place_labels' }]) === 'shortbread');
  check('other layers: not supported', schemaOfLayers([{ id: 'roads' }]) === null);
  const json = JSON.stringify({ vector_layers: [{ id: 'transportation' }, { id: 'water' }] });
  const path = join(DIR, 'vector.mbtiles');
  const db = new DatabaseSync(path);
  db.exec('CREATE TABLE metadata (name text, value text); CREATE TABLE tiles (zoom_level integer, tile_column integer, tile_row integer, tile_data blob); CREATE UNIQUE INDEX tile_index on tiles (zoom_level, tile_column, tile_row);');
  for (const [k, v] of Object.entries(META('pbf', { json, attribution: '© OSM' }))) db.prepare('INSERT INTO metadata VALUES (?, ?)').run(k, v);
  db.prepare('INSERT INTO tiles VALUES (?, ?, ?, ?)').run(11, 1192, tms(11, 768), gzipSync(Buffer.from('PBF-11')));
  db.prepare('INSERT INTO tiles VALUES (?, ?, ?, ?)').run(11, 1193, tms(11, 768), Buffer.from('RAW-PBF'));
  db.close();
  const f = await open(path);
  check('a pbf file is a vector map with its schema', f.kind === 'vector' && f.schema === 'openmaptiles', `${f.kind} ${f.schema}`);
  const src = f.source('vector.mbtiles');
  check('its source: no download limits, its own maxzoom and attribution', src.maxzoom === 12 && src.limits.maxVectorTiles === Infinity && src.attribution === '© OSM' && src.schema === 'openmaptiles');
  const fe = new MbtilesFetcher(f);
  await fe.resolve();
  const a = await fe.get(11, 1192, 768), b = await fe.get(11, 1193, 768), c = await fe.get(11, 1, 1);
  check('the fetcher gunzips a gzipped tile', Buffer.from(a).toString() === 'PBF-11', a && Buffer.from(a).toString());
  check('and passes a plain one as it is', Buffer.from(b).toString() === 'RAW-PBF');
  check('and a missing one is empty paper (null)', c === null && fe.count === 2 && !fe.busy());
}

// not an MBTiles file
{
  let msg = '';
  try { await openMbtiles(new Blob([new Uint8Array(4096)])); } catch (e) { msg = e.message; }
  check('a file that is not SQLite: a clear error', /not an MBTiles/i.test(msg), msg);
  const path = join(DIR, 'empty.sqlite');
  const db = new DatabaseSync(path);
  db.exec('CREATE TABLE other (a);');
  db.close();
  msg = '';
  try { await open(path); } catch (e) { msg = e.message; }
  check('a SQLite file with no tiles table: a clear error', /no tiles/i.test(msg), msg);
}

// image maps: dithering by the pixel's place on the whole map (no seams), levels from the file and the detail
{
  const T = 256, rgba = new Uint8Array(T * T * 4);
  const fill = (v) => { for (let i = 0; i < T * T; i++) rgba.set([v, v, v, 255], i * 4); };
  fill(255);
  check('white stays white', toDitherBits(rgba, T, 0, 0).every((b) => b === 0));
  fill(0);
  check('black stays black', toDitherBits(rgba, T, 0, 0).every((b) => b === 1));
  fill(164);                       // halfway between the darkest gray kept black and the lightest kept white
  const bits = toDitherBits(rgba, T, 0, 0), black = bits.reduce((s, b) => s + b, 0) / (T * T);
  check('a middle gray: about half the dots black', black > 0.35 && black < 0.65, black);
  const left = toDitherBits(rgba, T, 0, 0), right = toDitherBits(rgba, T, T, 0);
  check('the pattern runs on across a tile edge (same phase every 4 px)', left.every((b, i) => b === right[i]));
  fill(240);
  check('a light fill (paper, light green) stays white', toDitherBits(rgba, T, 0, 0).every((b) => b === 0));
  fill(80);
  check('dark gray text stays solid black', toDitherBits(rgba, T, 0, 0).every((b) => b === 1));
  check('bayer 4x4 thresholds are 16 distinct steps', new Set(bayer).size === 16);
  check('levels: the detail within the file', rasterLevels([10, 11, 12, 13, 14, 15, 16, 17], 5, 15).join() === '10,11,12,13,14,15');
  check('levels: none when the file has none of them', rasterLevels([8, 9], 12, 16).length === 0);
}

rmSync(DIR, { recursive: true, force: true });
console.log(`\n${bad ? bad + ' FAILED' : 'all passed'} (${n})`);
process.exit(bad ? 1 : 0);
