// OpenNutriTracker pantry hub: a web app on a private Google Sheet.
//
// Every request is a POST of JSON with the token from the script property
// TOKEN. Actions:
//   scan     {event}            appends to "Scans", once per event id
//   cooked   {cook}             appends to "Gekocht", once per cook id
//   receipt  {receipt}          appends to "Bons" once per fingerprint, and
//                               its events to "Scans" (once per id)
//   events   {since}            rows after since.scans / since.cooked
//   snapshot {inventory, recipes, plan, user, generatedAt}
//                               overwrites "Vorrat", "Rezepte", "Plan", "Info"
// doGet answers nothing: the sheet cannot be read through the script.

var MAX_BODY = 1024 * 1024;
var MAX_ROWS = 5000;
var SCANS = ['id', 'device', 'seq', 'at', 'mode', 'barcode', 'owner', 'received'];
var COOKED = ['id', 'at', 'undoes', 'used', 'received'];
var BONS = ['fingerprint', 'at', 'store', 'total', 'events', 'received'];
var INFO =
  'Vorrat: was zu Hause ist (Packungen = übrige Packungen, 0,5 = halb voll). ' +
  'Rezepte: meine Rezepte; "Fehlt" = Zutaten, die nicht im Vorrat sind. ' +
  'Plan: Tagesziele und die Kochtage dieser Woche. ' +
  'Scans, Gekocht und Bons sind Rohdaten der App; bitte nicht bearbeiten.';

function doGet() {
  return ContentService.createTextOutput('');
}

function doPost(e) {
  var result;
  try {
    result = handle_(e);
  } catch (err) {
    result = { ok: false, error: String((err && err.message) || err) };
  }
  return ContentService.createTextOutput(JSON.stringify(result)).setMimeType(
    ContentService.MimeType.JSON
  );
}

function handle_(e) {
  var body = (e && e.postData && e.postData.contents) || '';
  if (body.length > MAX_BODY) return { ok: false, error: 'too large' };
  var req;
  try {
    req = JSON.parse(body);
  } catch (_) {
    return { ok: false, error: 'json' };
  }
  var token = PropertiesService.getScriptProperties().getProperty('TOKEN');
  if (!req || !token || typeof req.token !== 'string' || !same_(req.token, token)) {
    return { ok: false, error: 'token' };
  }
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    switch (req.action) {
      case 'scan':
        return scan_(req.event);
      case 'cooked':
        return cooked_(req.cook);
      case 'receipt':
        return receipt_(req.receipt);
      case 'events':
        return events_(req.since || {});
      case 'snapshot':
        return snapshot_(req);
      default:
        return { ok: false, error: 'action' };
    }
  } finally {
    lock.releaseLock();
  }
}

// Constant-time comparison, so the token cannot be guessed by timing.
function same_(a, b) {
  var diff = a.length ^ b.length;
  for (var i = 0; i < b.length; i++) {
    diff |= (a.charCodeAt(i % (a.length || 1)) || 0) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

// Strings starting like a formula (or with white space before one) are
// stored as text: product and recipe names come from public databases and
// must never run in the sheet. Anything but a number or boolean is text.
function cell_(v) {
  if (v === undefined || v === null) return '';
  if (typeof v === 'number' || typeof v === 'boolean') return v;
  var s = typeof v === 'string' ? v : JSON.stringify(v);
  // Also force digit-only strings (barcodes, dates) to stay text: Sheets
  // would turn "0012345678905" into a number and drop the zeros.
  return /^[=+\-@\s]|^[\d.,:\/\-]+$/.test(s) ? "'" + s : s;
}

function row_(values) {
  return values.map(cell_);
}

// What [cell_] escaped, as it was sent.
function plain_(v) {
  var s = String(v);
  return /^'([=+\-@\s]|[\d.,:\/\-]+$)/.test(s) ? s.substring(1) : s;
}

function text_(v, max) {
  return (typeof v === 'string' || typeof v === 'number') &&
    String(v).length > 0 && String(v).length <= max;
}

function validEvent_(ev) {
  return ev && text_(ev.id, 100) && /^[0-9A-Za-z\-_.:]{1,64}$/.test(String(ev.barcode)) &&
    text_(ev.at, 40) && (ev.mode === 'add' || ev.mode === 'remove');
}

function scan_(ev) {
  if (!validEvent_(ev)) return { ok: false, error: 'event' };
  var sheet = log_('Scans', SCANS);
  if (ids_(sheet).indexOf(String(ev.id)) >= 0) return { ok: true, duplicate: true };
  appendEvent_(sheet, ev);
  return { ok: true, duplicate: false };
}

function appendEvent_(sheet, ev) {
  sheet.appendRow(row_([String(ev.id), String(ev.device || ''), Number(ev.seq) || 0,
    String(ev.at), ev.mode, String(ev.barcode), String(ev.owner || ''),
    new Date().toISOString()]));
}

// A receipt's events are written with it, in one request.
function receipt_(bon) {
  var events = bon && list_(bon.events);
  if (!bon || !text_(bon.fingerprint, 64) || !text_(bon.at, 40) || !events ||
      !events.every(validEvent_)) {
    return { ok: false, error: 'receipt' };
  }
  var bons = log_('Bons', BONS);
  if (ids_(bons).indexOf(String(bon.fingerprint)) >= 0) {
    return { ok: true, duplicate: true, added: 0 };
  }
  var scans = log_('Scans', SCANS);
  var known = ids_(scans);
  var added = 0;
  events.forEach(function (ev) {
    if (known.indexOf(String(ev.id)) >= 0) return;
    appendEvent_(scans, ev);
    known.push(String(ev.id));
    added++;
  });
  bons.appendRow(row_([String(bon.fingerprint), String(bon.at), String(bon.store || ''),
    typeof bon.total === 'number' ? bon.total / 100 : '',
    events.map(function (ev) { return ev.id; }).join(' '), new Date().toISOString()]));
  return { ok: true, duplicate: false, added: added };
}

function cooked_(cook) {
  if (!cook || !text_(cook.id, 100) || !text_(cook.at, 40) ||
      typeof cook.used !== 'object' || cook.used === null) {
    return { ok: false, error: 'cook' };
  }
  var sheet = log_('Gekocht', COOKED);
  if (ids_(sheet).indexOf(String(cook.id)) >= 0) return { ok: true, duplicate: true };
  sheet.appendRow(row_([String(cook.id), String(cook.at), String(cook.undoes || ''),
    JSON.stringify(cook.used), new Date().toISOString()]));
  return { ok: true, duplicate: false };
}

function events_(since) {
  var scans = rows_(log_('Scans', SCANS));
  var cooked = rows_(log_('Gekocht', COOKED));
  return {
    ok: true,
    total: { scans: scans.length, cooked: cooked.length },
    scans: scans.slice(offset_(since.scans)).map(function (r) {
      return { schema: 1, id: plain_(r[0]), device: plain_(r[1]), seq: Number(r[2]),
        at: plain_(r[3]), mode: String(r[4]), barcode: plain_(r[5]), owner: plain_(r[6]) };
    }),
    cooked: cooked.slice(offset_(since.cooked)).map(function (r) {
      var used = {};
      try { used = JSON.parse(String(r[3])); } catch (_) {}
      return { id: plain_(r[0]), at: plain_(r[1]), undoes: plain_(r[2]) || undefined,
        used: used };
    }),
  };
}

function offset_(n) {
  return typeof n === 'number' && n > 0 ? Math.floor(n) : 0;
}

function snapshot_(req) {
  var inventory = list_(req.inventory);
  var recipes = list_(req.recipes);
  var plan = req.plan && typeof req.plan === 'object' ? req.plan : {};
  var days = list_(plan.days);
  if (!inventory || !recipes || !days) return { ok: false, error: 'snapshot' };
  var join = function (v) { return Array.isArray(v) ? v.join(', ') : ''; };
  var vorrat = [['Produkt', 'Barcode', 'Packungen', 'Packung (g)', 'kcal/100 g',
    'Protein/100 g', 'KH/100 g', 'Fett/100 g']].concat(inventory.map(function (i) {
    return [i.name, i.barcode, i.packs, i.packGrams, i.kcal100, i.protein100,
      i.carbs100, i.fat100];
  }));
  var rezepte = [['Rezept', 'Portionen', 'kcal/Portion', 'Protein/Portion (g)',
    'Preis/Portion (€)', 'Zutaten', 'Fehlt']].concat(recipes.map(function (r) {
    return [r.name, r.servings, r.kcalPerPortion, r.proteinPerPortion,
      r.pricePerPortion, join(r.ingredients), join(r.missing)];
  }));
  var planRows = [['Ziel kcal', plan.kcal], ['Ziel KH (g)', plan.carbs],
    ['Ziel Fett (g)', plan.fat], ['Ziel Protein (g)', plan.protein], [],
    ['Datum', 'Koch', 'Rezepte']].concat(days.map(function (d) {
    return [d.date, d.cook, join(d.recipes)];
  }));
  // Barcodes as text, so they keep their leading zeros.
  overwrite_('Vorrat', vorrat, 2);
  overwrite_('Rezepte', rezepte);
  overwrite_('Plan', planRows);
  overwrite_('Info', [['Stand', req.generatedAt], ['Nutzer', req.user],
    ['Hinweis', INFO]]);
  return { ok: true, counts: { Vorrat: inventory.length, Rezepte: recipes.length,
    Plan: days.length } };
}

function list_(v) {
  if (v === undefined || v === null) return [];
  return Array.isArray(v) && v.length <= MAX_ROWS ? v : null;
}

// The sheet [name] with header [columns]; all cells plain text, so
// barcodes keep their leading zeros.
function log_(name, columns) {
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  var sheet = ss.getSheetByName(name);
  if (!sheet) {
    sheet = ss.insertSheet(name);
    sheet.getRange(1, 1, sheet.getMaxRows(), columns.length).setNumberFormat('@');
    sheet.appendRow(columns);
  }
  return sheet;
}

function rows_(sheet) {
  var last = sheet.getLastRow();
  if (last < 2) return [];
  return sheet.getRange(2, 1, last - 1, sheet.getLastColumn()).getValues();
}

function ids_(sheet) {
  return rows_(sheet).map(function (r) { return plain_(r[0]); });
}

function overwrite_(name, rows, textColumn) {
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  var sheet = ss.getSheetByName(name) || ss.insertSheet(name);
  sheet.clearContents();
  var width = rows.reduce(function (w, r) { return Math.max(w, r.length); }, 1);
  var values = rows.map(function (r) {
    var row = [];
    for (var i = 0; i < width; i++) row.push(cell_(r[i]));
    return row;
  });
  if (textColumn) sheet.getRange(1, textColumn, values.length, 1).setNumberFormat('@');
  sheet.getRange(1, 1, values.length, width).setValues(values);
}
