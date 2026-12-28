# Fork: Installieren & Überwachen

## iPhone (MacBook, kostenlose Apple-ID)

Im Terminal:

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/aotaifi/opennutritracker/main/tools/iphone/setup.sh)
```

Das Skript installiert alles, fragt nur nach den paar Klicks (Apple-ID in Xcode,
Entwicklermodus, „Vertrauen“) und installiert die App. Danach erneuert der Mac sie
alle ~6 Tage selbst über WLAN (kostenlose Signatur hält nur 7 Tage).

- Klappt etwas nicht → Mitteilung auf dem Mac, Log: `~/Library/Logs/OpenNutriTracker-iPhone/`
- Sofort neu: `tools/iphone/refresh.sh --force` · Abschalten: `tools/iphone/uninstall-refresh.sh`
- Grenzen: max. 3 selbst installierte Apps; Mac und iPhone müssen ab und zu im selben WLAN sein.

⚠️ Noch nicht auf einem echten Mac getestet.

## Android

Diesen Link auf dem Handy öffnen, APK installieren („Aus dieser Quelle erlauben“):

https://github.com/aotaifi/opennutritracker/releases/download/latest-apk/OpenNutriTracker.apk

Wird bei jedem Push auf `main` neu gebaut. Einmalig auf dem Mac
`tools/android/create-sideload-keystore.sh` ausführen (braucht `brew install gh openjdk`,
`gh auth login`) – sonst lässt sich
ein Update nur nach Deinstallieren installieren.

## Preis-Wächter (E-Mail „Price watchdog … failed“)

GitHub prüft alle 6 Stunden, ob Aldi-Süd-Preise noch abrufbar sind.
Eine E-Mail heißt: **Preise in der App fehlen gerade oder sind veraltet** – der Rest
läuft normal. Meist hat Aldi die inoffizielle Schnittstelle geändert; dann muss der
Code angepasst werden. Sobald es wieder geht, kommt keine Mail mehr.
Details: Actions → „Price watchdog“ → letzter Lauf.

Einmalig: im Fork unter **Actions** die Workflows aktivieren (Forks starten deaktiviert).
GitHub schaltet geplante Läufe ab, wenn 60 Tage lang nichts ins Repo gepusht wurde
(vorher kommt eine Warn-Mail) – dann unter Actions → „Price watchdog“ → *Enable workflow*.
