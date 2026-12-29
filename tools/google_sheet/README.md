# Google-Tabelle für den Vorrat

Die App und später der Küchen-Scanner schreiben über ein Apps-Script in
eine private Google-Tabelle. Dein ChatGPT liest die Tabelle; die App
schickt nie das Ernährungstagebuch.

1. Neue Google-Tabelle anlegen.
2. Erweiterungen → Apps Script, Inhalt von `Code.gs` einfügen, speichern.
3. Projekteinstellungen → Skripteigenschaften: `TOKEN` = langes Zufallswort
   (z. B. `openssl rand -hex 24`).
4. Bereitstellen → Neue Bereitstellung → Web-App; Ausführen als: ich,
   Zugriff: Jeder. Zugriff erlauben.
5. Web-App-URL und Token in der App unter Einstellungen → Google-Tabelle
   eintragen.

Blätter: `Scans`, `Gekocht` und `Bons` (Rohdaten, nicht bearbeiten), `Vorrat`,
`Rezepte`, `Plan`, `Info` (bei jeder Synchronisierung neu geschrieben).

Datenschutz: Wer URL und Token kennt, kann Scans anhängen und die Tabellen
überschreiben. Lesen kann über das Skript niemand: `doGet` liefert nichts,
`events` nur mit Token. URL und Token nie ins Repo schreiben.

Nach einer Änderung an `Code.gs`: Bereitstellungen verwalten → Bearbeiten →
Neue Version (die URL bleibt gleich).

Test: `node test/code_test.js`; Probe-Scan an die echte Tabelle:
`SHEET_URL=… SHEET_TOKEN=… ./simulate_scan.sh 4000417025005 add`.

Ohne Kopieren bei Updates: statt `Code.gs` einmal `Loader.gs` einfügen (Schlüssel oben eintragen) und bereitstellen. Er lädt `Code.gs` aus `main` dieses Repos.
