// Highlights and notes: read MyClippings.txt (written by the reading apps on the reader, the same
// layout as a Kindle's "My Clippings.txt"), pair notes with their highlights, and export them.
// Pure functions; the page (index.html) draws and selects.
//
// An entry:
//   Title (site, author or "Hacker News comments")
//   - Your Highlight at 42% | Added on Friday, 28 November 2026 14:16:07
//   (blank line)
//   the text
//   ==========
// Kindle writes "- Your Highlight on page 12 | Location 180-182 | Added on ...", notes and
// bookmarks the same way; the apps write "at 42%" or "on a comment by <user>".

import { writeZip } from '../../assets/zip.js';

// entries in file order: { title, source, kind ('highlight' | 'note' | 'bookmark' | ''), pos, by,
// page, loc, locEnd, added, text, order }
export function parse(text) {
  const s = String(text).replace(/^﻿/, '').replace(/\r\n?/g, '\n');
  const out = [];
  for (const chunk of s.split(/\n?==========[ \t]*(?:\n|$)/)) {
    const lines = chunk.replace(/^\n+/, '').split('\n');
    if (lines.length < 2 || !lines[0].trim()) continue;
    const head = lines[0].replace(/^﻿/, '').trim();
    const meta = lines[1].trim();
    const m = head.match(/^(.*\S)\s+\(([^()]*)\)$/);
    const e = { title: m ? m[1] : head, source: m ? m[2] : '', kind: '', pos: null, by: null, page: null, loc: null, locEnd: null,
      added: '', text: lines.slice(2).join('\n').replace(/^\n+/, '').replace(/\s+$/, ''), order: out.length };
    const kind = meta.match(/Your\s+(Highlight|Note|Bookmark|Clip)/i);
    e.kind = kind ? kind[1].toLowerCase() : '';
    const pos = meta.match(/\bat (\d+)%/);
    if (pos) e.pos = +pos[1];
    const by = meta.match(/on a comment by (.+?)\s*(?:\||$)/);
    if (by) e.by = by[1];
    const page = meta.match(/\bpage (\d+)/i);
    if (page) e.page = +page[1];
    const loc = meta.match(/\bLocation (\d+)(?:-(\d+))?/i);
    if (loc) { e.loc = +loc[1]; e.locEnd = loc[2] ? +loc[2] : +loc[1]; }
    const added = meta.match(/Added on (.+)$/);
    if (added) e.added = added[1].trim();
    out.push(e);
  }
  return out;
}

// where an entry is, as people read it
function place(e) {
  if (e.by) return 'comment by ' + e.by;
  if (e.pos !== null) return e.pos + '%';
  const parts = [];
  if (e.page !== null) parts.push('page ' + e.page);
  if (e.loc !== null) parts.push('location ' + e.loc + (e.locEnd !== e.loc ? '-' + e.locEnd : ''));
  return parts.join(', ');
}
// a note belongs to a highlight at the same place (Kindle: at the highlight's last location)
function same_place(h, n) {
  if (h.by || n.by) return h.by === n.by;
  if (h.pos !== null || n.pos !== null) return h.pos === n.pos;
  if (h.loc !== null && n.loc !== null) return n.loc >= h.loc && n.loc <= h.locEnd;
  return false;
}
const sort_key = (it) => (it.pos !== null ? it.pos : it.loc !== null ? it.loc : -1);

// articles and books, the most recent first: { title, source, items: [{ text, note, notes: [{ text,
// added }], place, added, pos, loc, by, page, locEnd }] }; a highlight written twice shows once;
// bookmarks are left out
export function group(entries) {
  const groups = new Map();
  const get = (e) => {
    const key = e.title + '\u0000' + e.source;
    if (!groups.has(key)) groups.set(key, { title: e.title, source: e.source, items: [], last: -1 });
    return groups.get(key);
  };
  for (const e of entries) {
    if (e.kind !== 'highlight' && e.kind !== 'note') continue;
    const g = get(e);
    if (e.kind === 'highlight') {
      if (g.items.some((it) => it.text === e.text && it.text !== '' && it.place === place(e))) continue;
      g.items.push({ text: e.text, note: '', notes: [], place: place(e), added: e.added, pos: e.pos, loc: e.loc, locEnd: e.locEnd,
        by: e.by, page: e.page, order: e.order });
    } else {
      let target = null;
      for (const it of g.items) if (it.text !== '' && same_place(it, e)) target = it;
      if (!target) {
        target = { text: '', note: '', notes: [], place: place(e), added: e.added, pos: e.pos, loc: e.loc, locEnd: e.locEnd,
          by: e.by, page: e.page, order: e.order };
        g.items.push(target);
      }
      target.notes.push({ text: e.text, added: e.added });
      target.note = e.text;
    }
    g.last = Math.max(g.last, e.order);
  }
  const list = [...groups.values()].filter((g) => g.items.length);
  for (const g of list) {
    if (g.items.some((it) => it.by)) continue;                // comments: in the order they came
    g.items.sort((a, b) => sort_key(a) - sort_key(b) || a.order - b.order);
  }
  return list.sort((a, b) => b.last - a.last);
}

// one row per item: the shape of CSV, JSON and Excel
function rows(groups) {
  const out = [];
  for (const g of groups) {
    for (const it of g.items) out.push({ title: g.title, source: g.source, highlight: it.text, note: it.note, place: it.place, added: it.added });
  }
  return out;
}

export function toMarkdown(groups) {
  let s = '';
  for (const g of groups) {
    s += '# ' + g.title + '\n\n';
    if (g.source) s += '*' + g.source + '*\n\n';
    for (const it of g.items) {
      if (it.text) s += it.text.split('\n').map((l) => '> ' + l).join('\n') + '\n\n';
      if (it.note) s += '**Note:** ' + it.note + '\n\n';
      s += '— ' + [it.place, it.added].filter(Boolean).join(' · ') + '\n\n';
    }
  }
  return s;
}

const csv_cell = (v) => (/[",\r\n]/.test(v) ? '"' + v.replace(/"/g, '""') + '"' : v);
export function toCSV(groups) {
  const head = ['Title', 'Source', 'Highlight', 'Note', 'Place', 'Added'];
  const lines = [head.join(',')];
  for (const r of rows(groups)) lines.push([r.title, r.source, r.highlight, r.note, r.place, r.added].map((v) => csv_cell(String(v ?? ''))).join(','));
  return '﻿' + lines.join('\r\n') + '\r\n';
}

export function toJSON(groups) { return JSON.stringify(rows(groups), null, 2) + '\n'; }

// the Kindle layout again (for another tool, or to keep a part of the file)
function meta_place(it) {
  if (it.by) return 'on a comment by ' + it.by;
  if (it.pos !== null) return 'at ' + it.pos + '%';
  const parts = [];
  if (it.page !== null) parts.push('on page ' + it.page);
  if (it.loc !== null) parts.push('Location ' + it.loc + (it.locEnd !== it.loc ? '-' + it.locEnd : ''));
  return parts.join(' | ');
}
export function toText(groups) {
  let s = '';
  for (const g of groups) {
    const head = g.title + (g.source ? ' (' + g.source + ')' : '');
    for (const it of g.items) {
      const where = meta_place(it);
      if (it.text) s += head + '\n- Your Highlight ' + where + ' | Added on ' + it.added + '\n\n' + it.text + '\n==========\n';
      if (it.note) {
        const n = it.notes[it.notes.length - 1];
        s += head + '\n- Your Note ' + where + ' | Added on ' + (n ? n.added : it.added) + '\n\n' + it.note + '\n==========\n';
      }
    }
  }
  return s;
}

// an Excel workbook (.xlsx): one sheet, a header row, text cells (inline strings)
const xml = (v) => String(v ?? '').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '')
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
export async function toXlsx(groups) {
  const head = ['Title', 'Source', 'Highlight', 'Note', 'Place', 'Added'];
  const all = [head, ...rows(groups).map((r) => [r.title, r.source, r.highlight, r.note, r.place, r.added])];
  const cols = 'ABCDEF';
  const body = all.map((r, i) => `<row r="${i + 1}">` + r.map((v, j) =>
    `<c r="${cols[j]}${i + 1}" t="inlineStr" s="${i === 0 ? 1 : 2}"><is><t xml:space="preserve">${xml(v)}</t></is></c>`).join('') + '</row>').join('');
  const NS = 'http://schemas.openxmlformats.org';
  const files = [
    { name: '[Content_Types].xml', data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      `<Types xmlns="${NS}/package/2006/content-types">` +
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
      '<Default Extension="xml" ContentType="application/xml"/>' +
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>' +
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>' +
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>' +
      '</Types>' },
    { name: '_rels/.rels', data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      `<Relationships xmlns="${NS}/package/2006/relationships">` +
      `<Relationship Id="rId1" Type="${NS}/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>` +
      '</Relationships>' },
    { name: 'xl/workbook.xml', data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      `<workbook xmlns="${NS}/spreadsheetml/2006/main" xmlns:r="${NS}/officeDocument/2006/relationships">` +
      '<sheets><sheet name="Highlights" sheetId="1" r:id="rId1"/></sheets></workbook>' },
    { name: 'xl/_rels/workbook.xml.rels', data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      `<Relationships xmlns="${NS}/package/2006/relationships">` +
      `<Relationship Id="rId1" Type="${NS}/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>` +
      `<Relationship Id="rId2" Type="${NS}/officeDocument/2006/relationships/styles" Target="styles.xml"/>` +
      '</Relationships>' },
    { name: 'xl/styles.xml', data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      `<styleSheet xmlns="${NS}/spreadsheetml/2006/main">` +
      '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>' +
      '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>' +
      '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>' +
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>' +
      '<cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>' +
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>' +
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment wrapText="1" vertical="top"/></xf></cellXfs>' +
      '</styleSheet>' },
    { name: 'xl/worksheets/sheet1.xml', data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      `<worksheet xmlns="${NS}/spreadsheetml/2006/main">` +
      '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>' +
      '<cols><col min="1" max="1" width="40" customWidth="1"/><col min="2" max="2" width="22" customWidth="1"/>' +
      '<col min="3" max="4" width="70" customWidth="1"/><col min="5" max="5" width="16" customWidth="1"/>' +
      '<col min="6" max="6" width="30" customWidth="1"/></cols>' +
      `<sheetData>${body}</sheetData></worksheet>` },
  ];
  return writeZip(files);
}
