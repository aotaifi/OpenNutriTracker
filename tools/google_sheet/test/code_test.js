// Runs Code.gs against small mocks of the Apps Script services.
// Usage: node tools/google_sheet/test/code_test.js
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');

// Copies values out of the script's realm, so deepStrictEqual compares them.
// Like Sheets: digit-only strings become numbers unless ' marks them as
// text. (Formula-like text keeps its ' here, so tests can see the escape.)
const cell = (v) => typeof v !== 'string' ? v
  : /^'[\d.,:\/\-]+$/.test(v) ? v.slice(1) : /^-?\d+(\.\d+)?$/.test(v) ? Number(v) : v;
const plain = (v) => JSON.parse(JSON.stringify(v), (_, x) => cell(x));

function mockSheet() {
  const cells = [];
  const formats = [];
  return {
    cells,
    formats,
    getMaxRows: () => 1000,
    getLastRow: () => cells.length,
    getLastColumn: () => cells.reduce((w, r) => Math.max(w, r.length), 0),
    appendRow: (row) => cells.push(plain(row)),
    clearContents: () => cells.splice(0, cells.length),
    getRange: (row, col, rows, cols) => ({
      setNumberFormat: (format) => formats.push([row, col, rows, cols, format]),
      getValues: () =>
        cells.slice(row - 1, row - 1 + rows).map((r) =>
          Array.from({ length: cols }, (_, i) => (r[col - 1 + i] === undefined ? '' : r[col - 1 + i]))),
      setValues: (values) => plain(values).forEach((v, i) => { cells[row - 1 + i] = v; }),
    }),
  };
}

function load() {
  const sheets = {};
  let locks = 0;
  const context = {
    JSON, Math, Date, String, Number, Array,
    SpreadsheetApp: {
      getActiveSpreadsheet: () => ({
        getSheetByName: (n) => sheets[n] || null,
        insertSheet: (n) => (sheets[n] = mockSheet()),
      }),
    },
    PropertiesService: {
      getScriptProperties: () => ({ getProperty: (k) => (k === 'TOKEN' ? 'secret-token' : null) }),
    },
    LockService: {
      getScriptLock: () => ({ waitLock: () => locks++, releaseLock: () => locks-- }),
    },
    ContentService: {
      MimeType: { JSON: 'json' },
      createTextOutput: (text) => ({ text, setMimeType() { return this; } }),
    },
  };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'Code.gs'), 'utf8'), context);
  const post = (body) => JSON.parse(
    context.doPost({ postData: { contents: typeof body === 'string' ? body : JSON.stringify(body) } }).text);
  return { context, sheets, post, locks: () => locks };
}

const event = (seq, mode = 'add', barcode = '04000417025005') => ({
  schema: 1, id: `scanner1-${seq}`, device: 'scanner1', seq,
  at: `2026-12-29T10:00:0${seq}Z`, mode, barcode, owner: '',
});

const tests = {
  'rejects a wrong or missing token'() {
    const { post, sheets } = load();
    assert.deepStrictEqual(post({ token: 'secret-tokem', action: 'scan', event: event(1) }),
      { ok: false, error: 'token' });
    assert.deepStrictEqual(post({ token: 'secret', action: 'scan', event: event(1) }),
      { ok: false, error: 'token' });
    assert.deepStrictEqual(post({ action: 'events' }), { ok: false, error: 'token' });
    assert.strictEqual(sheets.Scans, undefined);
  },
  'compares tokens without an early exit'() {
    const { context } = load();
    assert.strictEqual(context.same_('abc', 'abc'), true);
    assert.strictEqual(context.same_('', 'abc'), false);
    assert.strictEqual(context.same_('abcd', 'abc'), false);
    assert.strictEqual(context.same_('abd', 'abc'), false);
  },
  'rejects bodies over 1 MB and broken JSON'() {
    const { post } = load();
    const big = JSON.stringify({ token: 'secret-token', action: 'events', pad: 'x'.repeat(1024 * 1024) });
    assert.deepStrictEqual(post(big), { ok: false, error: 'too large' });
    assert.deepStrictEqual(post('{nope'), { ok: false, error: 'json' });
  },
  'appends a scan once per id, keeping leading zeros'() {
    const { post, sheets, locks } = load();
    assert.deepStrictEqual(post({ token: 'secret-token', action: 'scan', event: event(1) }),
      { ok: true, duplicate: false });
    assert.deepStrictEqual(post({ token: 'secret-token', action: 'scan', event: event(1) }),
      { ok: true, duplicate: true });
    assert.strictEqual(sheets.Scans.cells.length, 2);
    assert.strictEqual(sheets.Scans.cells[1][5], '04000417025005');
    assert.strictEqual(locks(), 0);
  },
  'rejects an incomplete event'() {
    const { post } = load();
    assert.deepStrictEqual(post({ token: 'secret-token', action: 'scan', event: { ...event(1), mode: 'eat' } }),
      { ok: false, error: 'event' });
  },
  'appends a cook once per id and returns rows after since'() {
    const { post } = load();
    for (const seq of [1, 2, 3]) post({ token: 'secret-token', action: 'scan', event: event(seq) });
    const cook = { id: 'c1', at: '2026-12-29T12:00:00Z', used: { '04000417025005': 0.5 } };
    assert.strictEqual(post({ token: 'secret-token', action: 'cooked', cook }).duplicate, false);
    assert.strictEqual(post({ token: 'secret-token', action: 'cooked', cook }).duplicate, true);
    const all = post({ token: 'secret-token', action: 'events', since: {} });
    assert.deepStrictEqual(all.total, { scans: 3, cooked: 1 });
    assert.deepStrictEqual(all.scans[0], event(1));
    assert.deepStrictEqual(all.cooked, [{ id: 'c1', at: cook.at, used: cook.used }]);
    const later = post({ token: 'secret-token', action: 'events', since: { scans: 2, cooked: 1 } });
    assert.deepStrictEqual(later.scans.map((s) => s.id), ['scanner1-3']);
    assert.deepStrictEqual(later.cooked, []);
  },
  'snapshot overwrites the four tables'() {
    const { post, sheets } = load();
    const snapshot = (n) => ({
      token: 'secret-token', action: 'snapshot', user: 'Ali', generatedAt: '2026-12-29T12:00:00Z',
      inventory: Array.from({ length: n }, (_, i) => ({ name: `P${i}`, barcode: `0${i}`, packs: 1.5 })),
      recipes: [{ name: 'Curry', servings: 2, ingredients: ['Reis 120 g', 'Milch 200 g'], missing: ['Milch'] }],
      plan: { kcal: 2200, protein: 140, days: [{ date: '2026-12-30', cook: 'Ali', recipes: ['Curry'] }] },
    });
    assert.deepStrictEqual(post(snapshot(3)).counts, { Vorrat: 3, Rezepte: 1, Plan: 1 });
    assert.strictEqual(post(snapshot(1)).ok, true);
    assert.strictEqual(sheets.Vorrat.cells.length, 2);
    assert.deepStrictEqual(sheets.Vorrat.cells[1].slice(0, 3), ['P0', '00', 1.5]);
    assert.deepStrictEqual(sheets.Rezepte.cells[1].slice(5), ['Reis 120 g, Milch 200 g', 'Milch']);
    assert.deepStrictEqual(sheets.Plan.cells[0], ['Ziel kcal', 2200, '']);
    assert.deepStrictEqual(sheets.Plan.cells[6], ['2026-12-30', 'Ali', 'Curry']);
    assert.strictEqual(sheets.Info.cells[0][1], '2026-12-29T12:00:00Z');
  },
  'stores formula-like text as text and rejects odd barcodes'() {
    const { post, sheets } = load();
    const bad = { ...event(1), barcode: '=IMPORTXML("https://x.example","//a")' };
    assert.deepStrictEqual(post({ token: 'secret-token', action: 'scan', event: bad }),
      { ok: false, error: 'event' });
    const owner = { ...event(2), owner: '=HYPERLINK("x")' };
    assert.strictEqual(post({ token: 'secret-token', action: 'scan', event: owner }).ok, true);
    assert.strictEqual(sheets.Scans.cells[1][6], "'=HYPERLINK(\"x\")");
    const read = post({ token: 'secret-token', action: 'events', since: {} });
    assert.strictEqual(read.scans[0].owner, '=HYPERLINK("x")');
    assert.strictEqual(post({ token: 'secret-token', action: 'scan', event: owner }).duplicate, true);

    post({
      token: 'secret-token', action: 'snapshot',
      inventory: [{ name: '=IMPORTXML("https://x.example","//a")', barcode: '0400', packs: 1 }],
      recipes: [{ name: '+cmd', ingredients: ['@x 1 g'], missing: ['-y'] }],
      plan: { days: [{ date: '2026-12-30', cook: '\tAli', recipes: [] }] },
    });
    assert.strictEqual(sheets.Vorrat.cells[1][0], '\'=IMPORTXML("https://x.example","//a")');
    assert.strictEqual(sheets.Vorrat.cells[1][1], '0400');
    assert.deepStrictEqual(sheets.Vorrat.formats, [[1, 2, 2, 1, '@']]);
    assert.deepStrictEqual(sheets.Rezepte.cells[1].slice(0, 1).concat(sheets.Rezepte.cells[1].slice(5)),
      ["'+cmd", "'@x 1 g", "'-y"]);
    assert.strictEqual(sheets.Plan.cells[6][1], "'\tAli");

    post({
      token: 'secret-token', action: 'snapshot', user: ' =X()',
      inventory: [{ name: ['=X()'], barcode: '\n=Y()', packs: { f: '=Z()' } }],
    });
    assert.deepStrictEqual(sheets.Vorrat.cells[1].slice(0, 3),
      ['["=X()"]', "'\n=Y()", '{"f":"=Z()"}']);
    assert.strictEqual(sheets.Info.cells[1][1], "' =X()");
  },
  'imports a receipt once with its events'() {
    const { post, sheets } = load();
    post({ token: 'secret-token', action: 'scan', event: { ...event(1), id: 'fp1-2' } });
    const bon = (n) => ({
      token: 'secret-token', action: 'receipt',
      receipt: {
        fingerprint: 'fp1', at: '2026-12-28T17:31:00Z', store: 'aldi', total: 503,
        events: Array.from({ length: n }, (_, i) => ({ ...event(i + 1), id: `fp1-${i + 1}`, device: 'bon-fp1', barcode: 'bon:haferfl_zart' })),
      },
    });
    assert.deepStrictEqual(post(bon(3)), { ok: true, duplicate: false, added: 2 });
    assert.deepStrictEqual(post(bon(3)), { ok: true, duplicate: true, added: 0 });
    assert.strictEqual(sheets.Scans.cells.length, 4);
    assert.deepStrictEqual(sheets.Bons.cells[1].slice(0, 5), ['fp1', '2026-12-28T17:31:00Z', 'aldi', 5.03, 'fp1-1 fp1-2 fp1-3']);
    const bad = bon(1);
    bad.receipt.events[0].barcode = '=X()';
    bad.receipt.fingerprint = 'fp2';
    assert.deepStrictEqual(post(bad), { ok: false, error: 'receipt' });
  },
  'refuses unknown actions and answers GET with nothing'() {
    const { post, context } = load();
    assert.deepStrictEqual(post({ token: 'secret-token', action: 'dump' }), { ok: false, error: 'action' });
    assert.strictEqual(context.doGet().text, '');
  },
};

let failed = 0;
for (const [name, test] of Object.entries(tests)) {
  try {
    test();
    console.log(`ok - ${name}`);
  } catch (e) {
    failed++;
    console.log(`not ok - ${name}\n${e.stack}`);
  }
}
console.log(`${Object.keys(tests).length - failed}/${Object.keys(tests).length} passed`);
process.exit(failed ? 1 : 0);
