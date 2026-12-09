// An image map file (MBTiles of PNG, JPEG or WebP tiles: topographic maps, scanned maps, satellite) as a
// pack: each tile is scaled to 256 px, turned to gray, and made black and white for the reader's 1-bit
// tiles. Dark gray (text, contour lines drawn dark) stays solid black, light fills (paper, pale green)
// stay white, and the tones between become a 4 x 4 ordered dither laid on the whole map's pixels, so
// the pattern runs on across tile edges. Image maps carry no names: such a pack has no search.
import { bmp1, zlib, isBlank } from './bmpz.js';
import { writePack } from './pack.js';
import { tileRange } from './tiles.js';

const T = 256;
export const DARK = 96;          // luma below this: black
export const LIGHT = 232;        // luma above this: white
// Bayer 4 x 4: the order in which the dots of a cell turn black
const B4 = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
export const bayer = B4.map((k) => ((k + 0.5) / 16) * 255);

// RGBA of a size x size tile whose top left pixel is (gx, gy) on the whole map -> bits, 1 = black
export function toDitherBits(rgba, size, gx, gy) {
  const out = new Uint8Array(size * size);
  const span = LIGHT - DARK;
  for (let y = 0; y < size; y++) {
    const row = ((gy + y) & 3) * 4;
    for (let x = 0; x < size; x++) {
      const i = 4 * (y * size + x);
      const a = rgba[i + 3] / 255;                    // transparent is paper
      const l = (0.299 * rgba[i] + 0.587 * rgba[i + 1] + 0.114 * rgba[i + 2]) * a + 255 * (1 - a);
      let black;
      if (l < DARK) black = 1;
      else if (l > LIGHT) black = 0;
      else black = ((l - DARK) / span) * 255 < bayer[row + ((gx + x) & 3)] ? 1 : 0;
      out[y * size + x] = black;
    }
  }
  return out;
}

// the detail's levels that the file has
export const rasterLevels = (levels, minzoom, maxzoom) => levels.filter((z) => z >= minzoom && z <= maxzoom);

const abortError = () => new DOMException('The run was cancelled.', 'AbortError');

// one image tile -> RGBA at 256 x 256, or null when the browser cannot read it
async function decode(bytes, canvas) {
  let img;
  try {
    img = await createImageBitmap(new Blob([bytes]), { resizeWidth: T, resizeHeight: T, resizeQuality: 'high' });
  } catch { return null; }
  const c = canvas.getContext('2d', { willReadFrequently: true });
  c.fillStyle = '#fff';
  c.fillRect(0, 0, T, T);
  c.drawImage(img, 0, 0, T, T);
  img.close?.();
  return c.getImageData(0, 0, T, T).data;
}

// -> { bytes, stats }
export async function rasterPack({ file, bbox, levels, name, title, onProgress, signal }) {
  const canvas = typeof OffscreenCanvas !== 'undefined' ? new OffscreenCanvas(T, T) : Object.assign(document.createElement('canvas'), { width: T, height: T });
  const plans = [...levels].sort((a, b) => b - a).map((z) => ({ z, range: tileRange(bbox, z) }));
  const total = plans.reduce((s, p) => s + p.range.nx * p.range.ny, 0);
  const t0 = performance.now();
  let done = 0, empty = 0, found = 0, unread = 0;
  const out = [];
  for (const { z, range } of plans) {
    const tiles = new Array(range.nx * range.ny).fill(null);
    for (let x = range.x0; x < range.x0 + range.nx; x++) {
      if (signal?.aborted) throw abortError();
      const col = await file.tilesIn(z, { x0: x, y0: range.y0, nx: 1, ny: range.ny });
      for (let y = range.y0; y < range.y0 + range.ny; y++) {
        const b = col.get(`${z}/${x}/${y}`);
        if (!b) { empty++; continue; }
        found++;
        const rgba = await decode(b, canvas);
        if (!rgba) { unread++; continue; }
        const bits = toDitherBits(rgba, T, x * T, y * T);
        if (isBlank(bits)) { empty++; continue; }
        tiles[(y - range.y0) * range.nx + (x - range.x0)] = await zlib(bmp1(bits));
      }
      done += range.ny;
      const el = (performance.now() - t0) / 1000;
      onProgress?.({ done, total, found, eta: done ? (el / done) * (total - done) : null });
    }
    out.push({ z, x0: range.x0, y0: range.y0, nx: range.nx, ny: range.ny, tiles });
  }
  const meta = { name, bounds: bbox, levels, lang: '', made: new Date().toISOString().slice(0, 10), data_date: '',
    source: 'file', attribution: String(file.meta.attribution || '').replace(/<[^>]*>/g, '').trim(), tool: 1, from: title || '' };
  const bytes = writePack({ meta, levels: out, names: [], near: null });
  return { bytes, stats: { tiles: total, empty, found, unread, names: 0 } };
}
