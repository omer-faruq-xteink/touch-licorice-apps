// A map file from another app (MBTiles: a SQLite database of tiles) as the map maker's source. The
// reader is a small read-only SQLite B-tree reader that reads only the pages it needs from the File
// (Blob.slice), so a file of several GB works without loading it. It finds the tiles in the layouts
// the common tools write:
//   tiles (zoom_level, tile_column, tile_row, tile_data) with an index or a primary key (the MBTiles
//     spec, tippecanoe, planetiler, MOBAC),
//   map + images joined on tile_id (mbutil),
//   tiles_shallow WITHOUT ROWID + tiles_data on tile_data_id (planetiler --compact),
// and, with no index, by reading the whole table once. Rows are TMS (tile_row counts from the south).
// Vector files (pbf) go through the renderer like a tile server (MbtilesFetcher, gunzipped); image
// files (png, jpg, webp) are turned into black and white tiles by raster.js.

const MAGIC = 'SQLite format 3\0';
const MAX_PAGES = 4096;                 // pages kept in memory

// ------------------------------------------------------------------ bytes and records
function varint(b, p) {
  let v = 0;
  for (let i = 0; i < 8; i++) {
    const c = b[p + i];
    v = v * 128 + (c & 0x7f);
    if (c < 0x80) return [v, p + i + 1];
  }
  return [v * 256 + b[p + 8], p + 9];
}
const u16 = (b, p) => (b[p] << 8) | b[p + 1];
const u32 = (b, p) => ((b[p] << 24) >>> 0) + (b[p + 1] << 16) + (b[p + 2] << 8) + b[p + 3];

function signed(b, p, n) {
  let v = 0;
  for (let i = 0; i < n; i++) v = v * 256 + b[p + i];
  return b[p] & 0x80 ? v - 2 ** (8 * n) : v;
}

// a record -> its values (numbers, strings, Uint8Array, null); values past the bytes given are left out
function record(b, text) {
  const [hs, p0] = varint(b, 0);
  const types = [];
  for (let p = p0; p < hs;) { const [t, q] = varint(b, p); types.push(t); p = q; }
  const out = [];
  let p = hs;
  for (const t of types) {
    let len = 0, v = null;
    if (t >= 1 && t <= 4) len = t;
    else if (t === 5) len = 6;
    else if (t === 6 || t === 7) len = 8;
    else if (t >= 12) len = (t - (t & 1 ? 13 : 12)) / 2;
    if (p + len > b.length) break;
    if (t >= 1 && t <= 6) v = signed(b, p, len);
    else if (t === 7) v = new DataView(b.buffer, b.byteOffset + p, 8).getFloat64(0);
    else if (t === 8) v = 0;
    else if (t === 9) v = 1;
    else if (t >= 12 && t & 1) v = text.decode(b.subarray(p, p + len));
    else if (t >= 12) v = b.subarray(p, p + len);
    out.push(v);
    p += len;
  }
  return out;
}

// SQLite's order: NULL < numbers < text < blob
const rank = (v) => (v === null || v === undefined ? 0 : typeof v === 'number' ? 1 : typeof v === 'string' ? 2 : 3);
function cmp(a, b) {
  const ra = rank(a), rb = rank(b);
  if (ra !== rb) return ra - rb;
  if (ra === 0) return 0;
  if (ra === 3) {
    const n = Math.min(a.length, b.length);
    for (let i = 0; i < n; i++) if (a[i] !== b[i]) return a[i] - b[i];
    return a.length - b.length;
  }
  return a < b ? -1 : a > b ? 1 : 0;
}
// the record against a key of its first key.length values
function cmpPrefix(rec, key) {
  for (let i = 0; i < key.length; i++) {
    const c = cmp(rec[i], key[i]);
    if (c) return c;
  }
  return 0;
}

// ------------------------------------------------------------------ the database
class Db {
  static async open(file) {
    const db = new Db(file);
    const h = await db.read(0, 100);
    if (h.length < 100 || new TextDecoder('latin1').decode(h.subarray(0, 16)) !== MAGIC) throw new Error('This is not an MBTiles map file (not a SQLite database).');
    db.pageSize = u16(h, 16) === 1 ? 65536 : u16(h, 16);
    db.usable = db.pageSize - h[20];
    const enc = u32(h, 56);
    db.text = new TextDecoder(enc === 2 ? 'utf-16le' : enc === 3 ? 'utf-16be' : 'utf-8');
    return db;
  }

  constructor(file) {
    this.file = file;
    this.pages = new Map();
  }

  async read(off, len) {
    return new Uint8Array(await this.file.slice(off, off + len).arrayBuffer());
  }

  async page(n) {
    let p = this.pages.get(n);
    if (p) { this.pages.delete(n); this.pages.set(n, p); return p; }
    p = await this.read((n - 1) * this.pageSize, this.pageSize);
    if (p.length < this.pageSize) throw new Error('The map file is cut short (copied only in part?).');
    this.pages.set(n, p);
    if (this.pages.size > MAX_PAGES) this.pages.delete(this.pages.keys().next().value);
    return p;
  }

  // a page's header -> { type, cells: [cell offsets], right }
  async node(n) {
    const b = await this.page(n);
    const h = n === 1 ? 100 : 0;
    const type = b[h], interior = type === 2 || type === 5;
    const count = u16(b, h + 3), at = h + (interior ? 12 : 8);
    const cells = [];
    for (let i = 0; i < count; i++) cells.push(u16(b, at + 2 * i));
    return { b, type, cells, right: interior ? u32(b, h + 8) : 0 };
  }

  // the whole payload of a cell whose size is P and whose local part starts at p
  async payload(b, p, P, table) {
    const U = this.usable;
    const X = table ? U - 35 : Math.floor(((U - 12) * 64) / 255) - 23;
    if (P <= X) return b.subarray(p, p + P);
    const M = Math.floor(((U - 12) * 32) / 255) - 23;
    const K = M + ((P - M) % (U - 4));
    const local = K <= X ? K : M;
    const out = new Uint8Array(P);
    out.set(b.subarray(p, p + local));
    let at = local, next = u32(b, p + local);
    while (at < P && next) {
      const o = await this.page(next);
      const n = Math.min(U - 4, P - at);
      out.set(o.subarray(4, 4 + n), at);
      at += n;
      next = u32(o, 0);
    }
    return out;
  }

  // a table B-tree: every row as [rowid, values], in rowid order
  async *rows(root) {
    const { b, type, cells, right } = await this.node(root);
    if (type === 5) {
      for (const c of cells) yield* this.rows(u32(b, c));
      yield* this.rows(right);
    } else if (type === 13) {
      for (const c of cells) {
        const [P, p1] = varint(b, c);
        const [rowid, p2] = varint(b, p1);
        yield [rowid, record(await this.payload(b, p2, P, true), this.text)];
      }
    } else throw new Error(`The map file has a page of an unknown kind (${type}).`);
  }

  // a table B-tree: the row with this rowid, or null
  async row(root, rowid) {
    let n = root;
    for (;;) {
      const { b, type, cells, right } = await this.node(n);
      if (type === 5) {
        let child = right;
        for (const c of cells) { if (rowid <= varint(b, c + 4)[0]) { child = u32(b, c); break; } }
        n = child;
      } else {
        for (const c of cells) {
          const [P, p1] = varint(b, c);
          const [id, p2] = varint(b, p1);
          if (id === rowid) return record(await this.payload(b, p2, P, true), this.text);
        }
        return null;
      }
    }
  }

  // an index B-tree (or a WITHOUT ROWID table): the records from lo to hi (compared on their first
  // lo.length / hi.length values), in order
  async *range(root, lo, hi) {
    const { b, type, cells, right } = await this.node(root);
    const rec = async (c) => {
      const [P, p] = varint(b, c);
      return record(await this.payload(b, p, P, false), this.text);
    };
    if (type === 2) {
      for (const c of cells) {
        const r = await rec(c + 4);
        if (cmpPrefix(r, lo) >= 0) yield* this.range(u32(b, c), lo, hi);
        if (cmpPrefix(r, hi) > 0) return;
        if (cmpPrefix(r, lo) >= 0) yield r;
      }
      yield* this.range(right, lo, hi);
    } else if (type === 10) {
      for (const c of cells) {
        const r = await rec(c);
        if (cmpPrefix(r, hi) > 0) return;
        if (cmpPrefix(r, lo) >= 0) yield r;
      }
    } else throw new Error(`The map file has a page of an unknown kind (${type}).`);
  }
}

// ------------------------------------------------------------------ the schema
const unquote = (s) => s.trim().replace(/^["'`[]|["'`\]]$/g, '').toLowerCase();
function splitTop(s) {                    // a list at depth 0, split on commas
  const out = [];
  let depth = 0, cur = '';
  for (const ch of s) {
    if (ch === '(') depth++;
    if (ch === ')') depth--;
    if (ch === ',' && depth === 0) { out.push(cur); cur = ''; } else cur += ch;
  }
  if (cur.trim()) out.push(cur);
  return out;
}
const inside = (sql) => sql.slice(sql.indexOf('(') + 1, sql.lastIndexOf(')'));
const listOf = (s) => splitTop(s).map((c) => unquote(c.trim().split(/\s+/)[0]));

// CREATE TABLE sql -> { cols, alias (the INTEGER PRIMARY KEY column), pk, withoutRowid }
function tableInfo(sql) {
  const cols = [], uniques = [];
  let alias = null, pk = null;
  for (const def of splitTop(inside(sql))) {
    const d = def.trim();
    const m = /^(primary\s+key|unique)\s*\(([^)]*)\)/i.exec(d);
    if (m) { const l = listOf(m[2]); if (/^primary/i.test(m[1])) pk = l; else uniques.push(l); continue; }
    if (/^(constraint|check|foreign)\b/i.test(d)) continue;
    const name = unquote(d.split(/\s+/)[0]);
    cols.push(name);
    if (/primary\s+key/i.test(d)) { pk = [name]; if (/^\S+\s+integer\s+primary\s+key/i.test(d)) alias = name; }
  }
  const withoutRowid = /\)\s*without\s+rowid\s*;?\s*$/i.test(sql);
  return { cols, alias: withoutRowid ? null : alias, pk, uniques, withoutRowid };
}

export function schemaOfLayers(layers) {
  const ids = new Set((layers || []).map((l) => l.id));
  if (ids.has('transportation') || ids.has('transportation_name')) return 'openmaptiles';
  if (ids.has('streets') || ids.has('street_labels')) return 'shortbread';
  return null;
}

const VECTOR = new Set(['pbf', 'mvt']);
const IMAGE = new Set(['png', 'jpg', 'jpeg', 'webp']);
const stripTags = (s) => String(s || '').replace(/<[^>]*>/g, '').replace(/&copy;/g, '©').replace(/&amp;/g, '&').trim();

// a File (or anything with size and slice) -> the map file: { meta, format, kind, schema, bounds,
// minzoom, maxzoom, tile(z, x, y), tilesIn(z, range), source(title) }
export async function openMbtiles(file) {
  const db = await Db.open(file);
  const tables = new Map(), indexes = [];
  for await (const [, r] of db.rows(1)) {
    const [type, name, tbl, root, sql] = r;
    if (type === 'table') tables.set(String(name).toLowerCase(), { name, root, ...tableInfo(sql || '') });
    else if (type === 'index') indexes.push({ name: String(name), tbl: String(tbl).toLowerCase(), root, sql });
  }
  for (const ix of indexes) {
    const t = tables.get(ix.tbl);
    if (ix.sql) ix.cols = listOf(inside(ix.sql));
    else if (t) {                       // an automatic index: the table's key or its first UNIQUE
      const k = Number(/_(\d+)$/.exec(ix.name)?.[1] || 1);
      ix.cols = (t.pk && !t.alias ? [t.pk, ...t.uniques] : t.uniques)[k - 1] || null;
    }
  }

  // values of a rowid table's row by column name
  const valueOf = (t, rowid, rec, col) => (col === t.alias ? rowid : rec[t.cols.indexOf(col)]);
  // a WITHOUT ROWID table stores its key columns first
  const wrOrder = (t) => [...t.pk, ...t.cols.filter((c) => !t.pk.includes(c))];

  const meta = {};
  const mt = tables.get('metadata');
  if (mt) for await (const [rowid, rec] of db.rows(mt.root)) meta[String(valueOf(mt, rowid, rec, 'name'))] = valueOf(mt, rowid, rec, 'value');

  // the table holding zoom_level, tile_column, tile_row, and where the bytes are
  const KEY = ['zoom_level', 'tile_column', 'tile_row'];
  const hasKey = (t) => KEY.every((c) => t.cols.includes(c));
  const shallow = tables.get('tiles') && hasKey(tables.get('tiles')) ? tables.get('tiles') : [...tables.values()].find(hasKey);
  if (!shallow) throw new Error('This file has no tiles: it is not an MBTiles map file.');
  let data = null, idCol = null;
  if (!shallow.cols.includes('tile_data')) {
    for (const t of tables.values()) {
      if (t === shallow || !t.cols.includes('tile_data')) continue;
      idCol = t.cols.find((c) => c !== 'tile_data' && shallow.cols.includes(c));
      if (idCol) { data = t; break; }
    }
    if (!data) throw new Error('This file has no tile data table that this tool can read.');
  }

  // the shallow table's rows at z with tile_column in [x0, x1] and tile_row in [r0, r1] -> [{x, row, rec-getter}]
  const ixKey = indexes.find((ix) => ix.tbl === shallow.name.toLowerCase() && ix.cols && ix.cols[0] === 'zoom_level' && ix.cols[1] === 'tile_column');
  let scanned = null;                  // no index: every row, read once
  async function* keyRows(z, x0, x1, r0, r1) {
    const keyOf = (cols) => {
      const lo = [z, x0], hi = [z, x1];
      if (x0 === x1 && cols[2] === 'tile_row') { lo.push(r0); hi.push(r1); }
      return [lo, hi];
    };
    if (shallow.withoutRowid && shallow.pk && shallow.pk[0] === 'zoom_level' && shallow.pk[1] === 'tile_column') {
      const order = wrOrder(shallow), [lo, hi] = keyOf(shallow.pk);
      const at = (c) => order.indexOf(c);
      for await (const r of db.range(shallow.root, lo, hi)) {
        const x = r[at('tile_column')], row = r[at('tile_row')];
        if (row >= r0 && row <= r1) yield { x, row, get: async (c) => r[at(c)] };
      }
    } else if (ixKey) {
      const [lo, hi] = keyOf(ixKey.cols);
      const at = (c) => ixKey.cols.indexOf(c);
      for await (const r of db.range(ixKey.root, lo, hi)) {
        const x = r[at('tile_column')], row = r[at('tile_row')], rowid = r[r.length - 1];
        if (row >= r0 && row <= r1) {
          yield { x, row, get: async (c) => valueOf(shallow, rowid, await db.row(shallow.root, rowid), c) };
        }
      }
    } else {
      if (!scanned) {
        scanned = new Map();
        const rows = shallow.withoutRowid ? db.range(shallow.root, [], []) : db.rows(shallow.root);
        const order = shallow.withoutRowid ? wrOrder(shallow) : null;
        for await (const item of rows) {
          const [rowid, rec] = shallow.withoutRowid ? [null, item] : item;
          const v = (c) => (order ? rec[order.indexOf(c)] : valueOf(shallow, rowid, rec, c));
          const k = `${v('zoom_level')}/${v('tile_column')}/${v('tile_row')}`;
          scanned.set(k, data ? v(idCol) : v('tile_data'));
        }
      }
      for (let x = x0; x <= x1; x++) {
        for (let row = r0; row <= r1; row++) {
          const k = `${z}/${x}/${row}`;
          if (scanned.has(k)) yield { x, row, get: async () => scanned.get(k) };
        }
      }
    }
  }

  // the data table's bytes for an id
  const dataIx = data && indexes.find((ix) => ix.tbl === data.name.toLowerCase() && ix.cols && ix.cols[0] === idCol);
  let dataScanned = null;
  async function bytesFor(id) {
    if (data.alias === idCol) return valueOf(data, id, await db.row(data.root, id) || [], 'tile_data') ?? null;
    if (data.withoutRowid && data.pk[0] === idCol) {
      const order = wrOrder(data);
      for await (const r of db.range(data.root, [id], [id])) return r[order.indexOf('tile_data')];
      return null;
    }
    if (dataIx) {
      for await (const r of db.range(dataIx.root, [id], [id])) {
        const rowid = r[r.length - 1];
        return valueOf(data, rowid, await db.row(data.root, rowid), 'tile_data');
      }
      return null;
    }
    if (!dataScanned) {
      dataScanned = new Map();
      for await (const [rowid, rec] of db.rows(data.root)) dataScanned.set(valueOf(data, rowid, rec, idCol), valueOf(data, rowid, rec, 'tile_data'));
    }
    return dataScanned.get(id) ?? null;
  }
  const bytesOf = async (k) => {
    const v = data ? await bytesFor(await k.get(idCol)) : await k.get('tile_data');
    return v instanceof Uint8Array && v.length ? v : null;
  };

  const fmt = String(meta.format || '').toLowerCase();
  let layers = [];
  try { layers = JSON.parse(meta.json || '{}').vector_layers || []; } catch { layers = []; }
  const kind = VECTOR.has(fmt) || (!fmt && layers.length) ? 'vector' : IMAGE.has(fmt) || !fmt ? 'raster' : 'unknown';
  const num = (v, d) => (v === undefined || v === null || v === '' || Number.isNaN(Number(v)) ? d : Number(v));
  const b = String(meta.bounds || '').split(',').map(Number);
  const f = {
    meta, format: fmt || null, kind, layers,
    schema: kind === 'vector' ? schemaOfLayers(layers) : null,
    bounds: b.length === 4 && b.every(Number.isFinite) ? b : null,
    minzoom: num(meta.minzoom, 0), maxzoom: num(meta.maxzoom, 22),
    // one tile (XYZ), or null
    async tile(z, x, y) {
      const row = 2 ** z - 1 - y;
      for await (const k of keyRows(z, x, x, row, row)) if (k.x === x && k.row === row) return bytesOf(k);
      return null;
    },
    // the tiles of a range at z -> Map 'z/x/y' -> bytes (XYZ); ask a column at a time for big ranges
    async tilesIn(z, r) {
      const out = new Map(), top = 2 ** z - 1;
      const r0 = top - (r.y0 + r.ny - 1), r1 = top - r.y0;
      for await (const k of keyRows(z, r.x0, r.x0 + r.nx - 1, r0, r1)) {
        const t = await bytesOf(k);
        if (t) out.set(`${z}/${k.x}/${top - k.row}`, t);
      }
      return out;
    },
    // a vector file as the renderer's source (sources.js shape)
    source(title) {
      return { id: 'file', title, schema: f.schema, maxzoom: Math.min(f.maxzoom, 14), attribution: stripTags(meta.attribution),
        limits: { maxVectorTiles: Infinity, parallel: 8 }, enabled: true };
    },
  };
  return f;
}

// ------------------------------------------------------------------ the renderer's fetcher
async function unpack(b) {
  const gz = b[0] === 0x1f && b[1] === 0x8b, zl = b[0] === 0x78 && ((b[0] << 8) | b[1]) % 31 === 0;
  if (!gz && !zl) return b;
  const s = new Blob([b]).stream().pipeThrough(new DecompressionStream(gz ? 'gzip' : 'deflate'));
  return new Uint8Array(await new Response(s).arrayBuffer());
}

// what TileFetcher offers the renderer (fetcher.js), read from the file
export class MbtilesFetcher {
  constructor(file) {
    this.file = file;
    this.count = 0;
    this.fromCache = 0;
    this.dataDate = null;
    this.active = 0;
  }

  resolve() { return Promise.resolve(); }

  busy() { return this.active > 0; }

  async get(z, x, y) {
    this.active++;
    try {
      const t = await this.file.tile(z, x, y);
      if (!t) return null;
      this.count++;
      return await unpack(t);
    } finally {
      this.active--;
    }
  }
}
