# Checkliste vor einer Veröffentlichung

Von Hand, denn das können die Tests nicht prüfen. Am besten mit der Testversion (`TESTLAUF=1 ./build.sh`), sie rührt die installierte App nicht an.
Sie braucht eigene Berechtigungen und einen eigenen API-Key und hat keine Tastenkürzel: Befehle über das Menü (Rechtsklick auf ihr Symbol) eingeben.
Punkte mit (1.x) gehen nur mit der fertigen Version, am besten auf einem zweiten Benutzerkonto.

## Berechtigungen mit Hardened Runtime

- [ ] Mikrofon: im Textfeld das Mikrofon-Symbol gedrückt halten, sprechen, der Text kommt an
- [ ] Kontakte: „Ruf [Name] an“ findet die Nummer, dann **abbrechen**
- [ ] Automation: Notiz erstellen, Dark Mode umschalten, Nachricht an dich selbst
- [ ] Bedienungshilfen: eine App über die KI bedienen
- [ ] (1.x) Bildschirmaufnahme: ⌥S und eine Frage zum Ausschnitt
- [ ] Lokale KI startet und antwortet
- [ ] Fake Sleep über das Menü an und wieder aus (endet in der Testversion nach 60 Sekunden von selbst)
- [ ] (1.x) Claude-App: ein Werkzeug aufrufen, Touch ID erscheint

## Neu in 1.3

- [ ] Keep Awake mit „Auch zugeklappt weiterlaufen“: Deckel zwei Minuten zu, danach steht keine Notiz über Schlaf im Menü
- [ ] Nach „Beenden“ schläft der Mac beim Zuklappen wieder
- [ ] Putzmodus: keine Taste kommt an, Halten des Knopfes beendet ihn
- [ ] Lautstärke-Mixer: zwei Apps mit Ton, eine leiser stellen, mit Lautsprecher und mit Bluetooth
- [ ] Notch: auf- und zuklappen, Mitteilung kommt an, das Banner verschwindet, die Mitteilungszentrale öffnet danach normal
- [ ] Notch: Bausteine im Abbild umordnen, schmal machen, herausnehmen, Breite ziehen; übereinander und nebeneinander
- [ ] Liquid Glass: hell und dunkel, matt und klar, Farbton Gelb und Dunkelblau, jeden Bereich einmal aus
- [ ] Klapp-Animation mit echtem Deckel: langsam und schnell zu und auf, halb offen stehen lassen, nach Ruhezustand und Entsperren, mit externem Monitor
- [ ] Trackpad-Ränder mit echten Fingern: alle vier Ränder, Zeiger steht still und ist danach frei; Blättern, Tippen und Zeigen lösen nichts aus; nach Ruhezustand und Sperren geht es wieder
- [ ] Terminal in der Notch: `ls`, `cd`, Stoppen; Notch bleibt nach dem Tippen offen
- [ ] Fenster-Vorschau: Dock und Cmd+Tab, alle Knöpfe; im Passwortfeld kommt der Umschalter von macOS; nichts zu sehen bei Fake Sleep; mit zweitem Bildschirm holen
- [ ] Kalender in der Notch: erlauben, Termine stimmen mit der Kalender-App überein, Tag und Monat wechseln
- [ ] Externer Bildschirm: Nichts, Notch und Island, abstecken und wieder anstecken
- [ ] Durchsichtigkeit ganz links und ganz rechts: Suchfenster, Antwortfenster und Notch bleiben lesbar
- [ ] X am Ergebnisfenster schließt es, die nächste Antwort erscheint wieder
- [ ] Claude Code verbinden, eine Aktion erlauben und eine ablehnen, dann trennen: in `~/.claude/settings.json` steht danach dasselbe wie vorher (nur die Reihenfolge kann anders sein)
- [ ] Einmal echt auf „Später“ klicken, dann „Erlauben“ per Bedienungshilfen auslösen (`--druecke`): Touch ID muss kommen
- [ ] Kopierverlauf: ein Passwort aus dem Passwort-Programm taucht nicht auf
- [ ] Konverter: FFmpeg und Pandoc laden, je eine Datei umwandeln, Werkzeuge löschen

## Datenschutz

- [ ] Nach diesen Versuchen das Protokoll öffnen: keine Texte, Namen, Nummern oder Adressen
- [ ] Einstellungen › Datenschutz auf Deutsch und Englisch lesen: Stimmt jeder Satz noch?
- [ ] „Protokoll löschen …“ leert die Datei

## Update

- [ ] Auf einem zweiten Benutzerkonto oder Mac die vorige Version installieren und das Update in der App laden
- [ ] Berechtigungen, Einstellungen und API-Keys sind danach noch da

## Veröffentlichen

- [ ] Ab 1.2 zuerst den Quellcode öffentlich machen (siehe unten), dann veröffentlichen: In App und DMG liegt der GPL-Text, und der verspricht den Quellcode
- [ ] Branch nach `main` übernommen, nichts Offenes in `git status`
- [ ] Abschnitt `## VERSION` in `public/CHANGELOG.md`, ohne Datum (setzt `release.sh`)
- [ ] `public/README.md`: Englisch und Deutsch sagen dasselbe
- [ ] Im Repo `MacKnife-Updates`: Settings › Advanced Security › Private vulnerability reporting ist an
- [ ] `./check-private.sh` meldet nichts
- [ ] `./release.sh VERSION "Was ist neu"`
- [ ] Danach: DMG von der Seite laden, `shasum -a 256` mit den Versionsnotizen vergleichen, Links auf der Seite anklicken

## Bevor der Quellcode öffentlich wird

- [ ] `./check-private.sh`, dazu Actions-Protokolle, Artefakte und alte Releases dieses Repos ansehen: Sie werden mit öffentlich
- [ ] Danach `release.sh` laufen lassen: Erst dann nennt die Download-Seite Quellcode und GPL
