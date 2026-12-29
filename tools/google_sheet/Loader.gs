// Paste once instead of Code.gs: it runs the current Code.gs from GitHub,
// so updates need no copy-paste or redeploy (they apply within 10 min).
// Whoever can push to this repository's main branch decides what runs here.

var TOKEN = ''; // your key
var SOURCE =
  'https://raw.githubusercontent.com/aotaifi/OpenNutriTracker/main/tools/google_sheet/Code.gs';

function doGet() {
  return ContentService.createTextOutput('');
}

function doPost(e) {
  var props = PropertiesService.getScriptProperties();
  if (TOKEN && props.getProperty('TOKEN') !== TOKEN) props.setProperty('TOKEN', TOKEN);
  return new Function(source_() + '\nreturn doPost;')()(e);
}

function source_() {
  var cache = CacheService.getScriptCache();
  var code = cache.get('code');
  if (!code) {
    var res = UrlFetchApp.fetch(SOURCE, { muteHttpExceptions: true });
    if (res.getResponseCode() !== 200) throw new Error('source ' + res.getResponseCode());
    code = res.getContentText();
    cache.put('code', code, 600);
  }
  return code;
}

// Never called: names the services Code.gs uses, so Google asks for them.
function scopes_() {
  SpreadsheetApp.getActiveSpreadsheet();
  LockService.getScriptLock();
}
