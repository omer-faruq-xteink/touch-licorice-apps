// The Highlights and notes tool's parsing, pairing and exports (site/tools/clippings/clippings.js).
//   node site/test/test_clippings.mjs
import assert from 'node:assert/strict';
import { parse, group, toMarkdown, toCSV, toJSON, toText, toXlsx } from '../tools/clippings/clippings.js';
import { readZip } from '../assets/zip.js';

const OURS = '﻿' + [
  'Fox (ex.com)', '- Your Highlight at 42% | Added on Friday, 28 November 2026 14:16:07', '', 'quick brown', '==========',
  'Fox (ex.com)', '- Your Highlight at 70% | Added on Friday, 28 November 2026 14:17:00', '', 'lazy dog', '==========',
  'Fox (ex.com)', '- Your Note at 42% | Added on Friday, 28 November 2026 14:18:00', '', 'Worth remembering.', '==========',
  'Fox (ex.com)', '- Your Note at 42% | Added on Friday, 28 November 2026 14:19:00', '', 'Even better.', '==========',
  'Story (Hacker News comments)', '- Your Highlight on a comment by pg | Added on Saturday, 29 November 2026 09:00:00', '', 'point "quoted", here', '==========',
  'Story (Hacker News comments)', '- Your Note on a comment by pg | Added on Saturday, 29 November 2026 09:01:00', '', 'line one\nline two', '==========',
  'Fox (ex.com)', '- Your Highlight at 70% | Added on Friday, 28 November 2026 14:20:00', '', 'lazy dog', '==========',
  '',
].join('\r\n');

const KINDLE = [
  'Dune (Frank Herbert)', '- Your Highlight on page 12 | Location 180-182 | Added on Monday, 1 January 2024 10:00:00', '', 'Fear is the mind-killer.', '==========',
  'Dune (Frank Herbert)', '- Your Note on page 12 | Location 182 | Added on Monday, 1 January 2024 10:01:00', '', 'Classic.', '==========',
  'Dune (Frank Herbert)', '- Your Bookmark on page 40 | Location 600 | Added on Monday, 1 January 2024 10:02:00', '', '', '==========',
  '',
].join('\n');

// ---- parse
const e = parse(OURS);
assert.equal(e.length, 7);
assert.deepEqual([e[0].title, e[0].source, e[0].kind, e[0].pos, e[0].text], ['Fox', 'ex.com', 'highlight', 42, 'quick brown']);
assert.equal(e[0].added, 'Friday, 28 November 2026 14:16:07');
assert.deepEqual([e[4].kind, e[4].by, e[4].source], ['highlight', 'pg', 'Hacker News comments']);
assert.equal(e[5].text, 'line one\nline two');
const k = parse(KINDLE);
assert.deepEqual(k.map((x) => x.kind), ['highlight', 'note', 'bookmark']);
assert.deepEqual([k[0].title, k[0].source, k[0].page, k[0].loc, k[0].locEnd], ['Dune', 'Frank Herbert', 12, 180, 182]);

// ---- group: notes on their highlights (latest version), the same highlight once, newest first
let g = group(e);
assert.deepEqual(g.map((x) => x.title), ['Story', 'Fox']);
const fox = g[1];
assert.deepEqual(fox.items.map((x) => x.text), ['quick brown', 'lazy dog']);          // by place
assert.equal(fox.items[0].note, 'Even better.');
assert.deepEqual(fox.items[0].notes.map((n) => n.text), ['Worth remembering.', 'Even better.']);
assert.equal(fox.items[1].note, '');
assert.equal(g[0].items[0].note, 'line one\nline two');
g = group(k);
assert.equal(g[0].items.length, 1);                                                   // the bookmark left out
assert.equal(g[0].items[0].note, 'Classic.');                                          // Kindle: note at the end location
// a note with no highlight stays, on its own
const lone = group(parse('A (b)\n- Your Note at 5% | Added on x\n\nalone\n==========\n'));
assert.deepEqual([lone[0].items[0].text, lone[0].items[0].note], ['', 'alone']);

// ---- exports
g = group(e);
const md = toMarkdown(g);
assert.ok(md.startsWith('# Story\n\n*Hacker News comments*\n\n> point "quoted", here\n\n'), md.slice(0, 120));
assert.ok(md.includes('> quick brown\n\n**Note:** Even better.\n\n'), md);
assert.ok(md.includes('— 42% · Friday, 28 November 2026 14:16:07'), md);
const csv = toCSV(g);
assert.ok(csv.startsWith('﻿Title,Source,Highlight,Note,Place,Added\r\n'), csv.slice(0, 60));
assert.ok(csv.includes('Story,Hacker News comments,"point ""quoted"", here","line one\nline two",comment by pg,'), csv);
const js = JSON.parse(toJSON(g));
assert.equal(js.length, 3);
assert.deepEqual(Object.keys(js[0]), ['title', 'source', 'highlight', 'note', 'place', 'added']);
const txt = toText(g);
assert.equal(parse(txt).length, 5);                                                   // 3 highlights + 2 notes, round trip
const xl = await toXlsx(g);
const files = await readZip(xl);
const names = files.map((f) => f.name).sort();
for (const n of ['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml', 'xl/_rels/workbook.xml.rels', 'xl/worksheets/sheet1.xml']) {
  assert.ok(names.includes(n), n);
}
const sheet = new TextDecoder().decode(files.find((f) => f.name === 'xl/worksheets/sheet1.xml').bytes);
assert.ok(sheet.includes('<t xml:space="preserve">point &quot;quoted&quot;, here</t>') || sheet.includes('<t xml:space="preserve">point "quoted", here</t>'), sheet.slice(0, 400));
assert.ok(sheet.includes('<row r="4">'), 'a header and three rows');
console.log('clippings tests passed');
