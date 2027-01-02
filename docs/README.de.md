# MacKnife – ausführliche Anleitung

Steuere deinen Mac per Sprache oder Text aus der Menüleiste.

Die Oberfläche ist standardmäßig Englisch. Auf Deutsch stellst du sie in den Einstellungen ganz oben unter „Language / Sprache“.
Diese Anleitung nennt die deutschen Bezeichnungen.

MacKnife hieß bis Version 0.9 Sidelight. Updates, Einstellungen, API-Keys und die lokale KI bleiben erhalten. Nach einem Update von Sidelight behält die Datei
im Programme-Ordner ihren alten Namen. Auch interne Namen wie der Datenordner und die Kennung der App heißen weiter `Sidelight`, weil Updates, Einstellungen und gespeicherte Keys daran hängen.

## Bauen und starten

```sh
./build.sh
open ~/Applications/MacKnife.app
```

Xcode ist nicht nötig, die Command Line Tools reichen. Signiert wird mit dem Zertifikat
„Sidelight Self-Signed“ im Anmelde-Schlüsselbund, dadurch bleiben Berechtigungen nach einem neuen Build erhalten.
Fragt macOS beim ersten Signieren nach dem Schlüsselbund: „Immer erlauben“.
Auch beim ersten KI-Befehl nach einem neuen Build fragt macOS einmal nach dem Zugriff auf den API-Key
(bei einem selbstsignierten Zertifikat nicht vermeidbar).

## Erster Start

Das Einstellungsfenster führt dich durch: Mikrofon, Bedienungshilfen, Bildschirmaufnahme (danach App neu starten),
Sprachmodell, Automation. Dann unter „KI“ den Anbieter wählen und dessen API-Key eintragen. Er liegt nur im Schlüsselbund.
Ohne Key geht es auch, siehe „Lokale KI“.
Einfache Befehle funktionieren auch ohne Key.

## Bedienung

| Aktion | Kürzel (änderbar) |
|---|---|
| Textfeld | ⌥Leertaste kurz |
| Sprechen | ⌥Leertaste halten, loslassen führt aus |
| Sprechen ohne Halten | eigenes Sprachkürzel wählen, in den Einstellungen „Einmal drücken“ (Esc bricht ab) |
| Alles stoppen | Esc |
| Nachfrage bestätigen | ⌘↩ oder Knopf |

## Ohne KI (sofort)

Getippt gehen diese Befehle immer auf Deutsch und Englisch („Open Safari“, „Set a timer for 5 minutes“). Gesprochen gilt die Sprache,
die in den Einstellungen bei „Spracherkennung“ steht (Standard: wie die App).

- „Öffne Safari“, „Öffne Safari und geh auf YouTube“, „Geh auf heise.de“
- „lauter“, „leiser“, „Lautstärke auf 30“, „Ton aus“
- „Mach den Dark Mode an“ (fragt nach, ist eine Systemeinstellung)
- „Erstell eine Notiz mit Milch, Brot und Red Bull“
- „Lösch die Datei test.txt auf dem Schreibtisch“ (fragt nach, landet im Papierkorb)
- „Stell einen Timer auf 5 Minuten“, „Timer 1 Stunde und 30 Minuten“, „Timer 5 Minuten löschen“ (nur diesen), „Timer anzeigen“, „Timer stoppen“ (alle; klingelt unten rechts; weg, wenn MacKnife beendet wird; im Ruhezustand erst beim Aufwachen)

Alles andere geht an die KI: erst feste Werkzeuge, dann Bedienungshilfen, zuletzt Screenshot.

## Anrufen und Nachrichten

- „Ruf Mama an“ (Audio), „FaceTime Mama“ oder „Videoanruf mit Mama“ (Video). Nummer oder E-Mail gehen auch.
- „Schreib Mama: Ich komme später“ schickt den Text nach dem Doppelpunkt genau so. „Schreib Mama, dass ich später komme“ formuliert die KI.
- Beides läuft im Hintergrund, dein Fenster bleibt vorne. Den Anrufen-Knopf von macOS drückt MacKnife selbst (braucht Bedienungshilfen).
- MacKnife fragt vorher und zeigt Name und Nummer. Bei mehreren passenden Kontakten passiert nichts.
- Ohne Nachfrage: Einstellungen › „Anrufe und Nachrichten“, je ein Schalter. Gefragt wird trotzdem, wenn der Auftrag aus der Claude-App kommt
  oder die KI deinen Bildschirm oder das Internet gelesen hat.
- „Gesendet“ heißt: Die App Nachrichten hat den Text angenommen. Ob er ankam, siehst du dort.
- Beim ersten Mal fragt macOS nach dem Zugriff auf die Kontakte.
- Das Aufwachwort hört während eines Gesprächs weiter mit.

## Discord und Root

- „Schreib Max auf Discord: Bin unterwegs“, „Schreib auf Root an Max: hi“, „Schreib in Discord an #general: Hallo“. Braucht Bedienungshilfen.
- MacKnife öffnet die App, sucht den Namen, prüft, ob wirklich dieser Chat offen ist, und tippt erst dann. Ist es unsicher, tippt es nichts.
- **Enter drückt MacKnife dabei nie, das machst du.** Discord [erlaubt bei normalen Konten keine Programme, die für dich handeln](https://support.discord.com/hc/de/articles/115002192352-Automatisierte-Benutzeraccounts-Self-Bots),
  und kann Konten dafür schließen. Tippen über die App nennt Discord dort nicht, ein kleines Risiko bleibt also.
- Nennst du keinen Dienst, gilt der Haupt-Messenger aus Einstellungen › „Messenger“. Ein zweiter kann einspringen, wenn die Person im ersten fehlt.
- Heißen in Discord zwei Personen gleich, nimm den Benutzernamen: „Schreib @max_99 auf Discord: Hi“.
- In beiden Apps auf einem Mac im Dezember 2026 ausprobiert: Der richtige Chat ging auf, der Text stand drin, nicht abgeschickt. In Root geht das bei Personen, mit denen du schon einen Direktchat hast, und immer in einer Zeile. Nach einem Update der App kann es ausfallen, dann tippt MacKnife nichts.

## Werte in der Menüleiste und Übersicht

In den Einstellungen unter „Werte in der Menüleiste“ einschalten: CPU, GPU, Arbeitsspeicher, Temperaturen, Akku, Netzwerk, Festplatte, Leistung, Lüfter und mehr, als Zahlen oder Balken.
Balken gibt es für CPU, GPU, Arbeitsspeicher und Festplatte; die Farbe wechselt ab 65 % und 85 % (änderbar). Linksklick öffnet die Übersicht, Rechtsklick das Menü.
Was dein Mac nicht liefert, steht als fehlend da und wird nie geschätzt.

Der Speedtest in der Übersicht nutzt `networkQuality` von macOS und Apples Server. Er läuft nur auf Klick, dauert etwa 12 Sekunden und kann mehrere
hundert Megabyte verbrauchen, also besser nicht über einen Handy-Hotspot.

## Menü anpassen

Unter **Einstellungen › Menü** legst du fest, was im Menü steht und in welcher Reihenfolge. Bereiche mit Pfeil klappen auf, MacKnife merkt sich, was offen war. Offene Fragen deiner KI stehen immer oben.

## Keep Awake

Im Menü einschalten oder unter **Optionen** eine Dauer wählen. Solange es an ist, ist das Symbol in der Menüleiste eine orange Kaffeetasse. Bei 10 % Akku ohne Netzteil und bei zu viel Wärme endet es von selbst.

**Auch zugeklappt weiterlaufen** geht ohne Admin-Passwort. Zugeklappt wird der Mac seine Wärme schlechter los, steck ihn so nicht in eine Tasche. Endet MacKnife oder stürzt es ab, schläft der Mac beim Zuklappen wieder normal.

## Putzmodus

Schaltet die Tastatur ab, damit du sie putzen kannst. Zum Beenden den Knopf auf dem Bildschirm eine Sekunde halten, mit Trackpad oder Maus. Nach zwei Minuten endet er von selbst. Die Taste mit Touch ID nicht gedrückt halten: Nach einigen Sekunden geht der Mac aus, das kann keine App verhindern.

## Dynamic Notch

Einschalten unter **Einstellungen › Dynamic Notch**. Sie hat denselben Stil wie das Suchfenster, und wächst aus der echten Notch heraus, wenn du mit dem Zeiger darauf gehst.

- **Anordnen:** übereinander oder nebeneinander. Im Abbild ziehst du die Bausteine an ihren Platz, machst sie schmal oder breit und ziehst am Rand die Breite. Auch die Höhe lässt sich einstellen.
- **Durchsichtigkeit:** von deckend bis durchsichtig, mit mattem oder klarem Liquid Glass. Gilt für Suchfenster, Antwortfenster und Notch.
- **Andere Bildschirme:** Für Bildschirme ohne Notch wählst du eine Notch, eine freistehende Insel oder nichts.
- **Terminal:** kurzen Befehl eintippen, Ausgabe ansehen. Die Notch bleibt nach dem Tippen länger offen (einstellbar). Programme, die ein ganzes Fenster oder dein Passwort brauchen, etwa vim oder sudo, gehören in die Terminal-App, ein Knopf öffnet sie im selben Ordner. Befehle startet dort nur deine eigene Tastatur, keine KI. Befehle und Ausgaben werden nicht gespeichert.
- **Kalender:** der Monat und deine nächsten Termine aus der Kalender-App deines Macs. Klick auf einen Tag zeigt dessen Termine. Sie werden nur angezeigt, nie gespeichert oder verschickt.
- **Live-Aktivitäten:** Fragen der KI, KI arbeitet oder ist fertig, Musik und Videos, auch aus dem Browser, Timer, Keep Awake, Umwandlungen, Downloads, Speedtest, nächster Termin, Laden, Tonausgabe, Laufwerke, Internet, Mikrofon in Benutzung.
- **Mitteilungen:** Dafür bietet macOS keinen offiziellen Weg. MacKnife liest das Banner über die Bedienungshilfen, schiebt es aus dem Bild und zeigt es in der Notch. Es kann kurz aufblitzen und bleibt in der Mitteilungszentrale. Banner, die MacKnife nicht lesen kann, bleiben sichtbar. Ein Update von macOS kann das stören.
- Benutzt du schon eine andere App für die Notch, schalte eine von beiden aus.

## Datei-Konverter

Dateien auf die Notch oder das Konverterfenster ziehen oder im Menü auswählen und ein Format wählen. Alles passiert auf deinem Mac, das Original bleibt, wie es ist.

- **Eingebaut:** Bilder samt RAW, SVG, HEIC, AVIF, PSD und Icons, PDF, Word, RTF, HTML, Excel, CSV, JSON, Archive, 3D-Modelle, Untertitel, übliche Tonformate und MP4/MOV.
- **Mit FFmpeg** (28,6 MB, freiwilliger Download): MP3, Ogg, Opus, WebP, MKV, AVI, WebM und weitere Video- und Tonformate.
- **Mit Pandoc** (46,5 MB, freiwilliger Download): Markdown, EPUB, LaTeX, PowerPoint und weitere Dokumente.
- **Geht nicht:** geschützte Dateien (DRM), Pages, Numbers und Keynote, MOBI, glTF, Schriften.

## Fenster-Vorschau

Aus, bis du sie unter Einstellungen › Fenster-Vorschau einschaltest: am Dock, bei Cmd+Tab oder beides.

- **Dock:** Zeiger auf eine App halten, dann siehst du ihre Fenster.
- **Cmd+Tab:** ersetzt den App-Umschalter von macOS und zeigt alle Fenster. Cmd gedrückt halten, mit Tab, Pfeiltasten oder Maus wählen, dann loslassen. Esc bricht ab.
- **Bunte Knöpfe** auf jeder Vorschau: App beenden, Fenster schließen, minimieren, maximieren und auf diesen Bildschirm holen, wenn es auf einem anderen liegt. Welche erscheinen und in welcher Reihenfolge, bestimmst du.
- Grenzen: Fenster auf anderen Schreibtischen haben keine Vorschau, wähl die App, macOS bringt dich hin. Ein minimiertes Fenster zeigt sein letztes Bild oder das Symbol der App. Solange du in ein Passwortfeld tippst, gilt der Umschalter von macOS. macOS fragt ab und zu, ob MacKnife den Bildschirm weiter aufnehmen darf.
- Die Bilder bleiben im Arbeitsspeicher und werden nie gespeichert oder verschickt.

## Trackpad-Ränder

Aus, bis du sie unter Einstellungen › Trackpad-Ränder einschaltest. Setz einen Finger am Rand auf und gleite daran entlang, um Lautstärke, Bildschirm- oder Tastaturhelligkeit einzustellen. Der Zeiger bleibt dabei stehen.

- Was jeder der vier Ränder einstellt, wie breit seine Fläche ist und wo sie anfängt und endet, bestimmst du. Das Bild in den Einstellungen zeigt deine Finger live.
- Blättern mit zwei Fingern, Klicken und Zeigerbewegungen über einen Rand hinweg ändern nichts. Direkt nach dem Tippen warten die Ränder kurz.
- Die Bildschirmhelligkeit gilt für den Bildschirm, auf dem der Zeiger steht. Ein externer Monitor muss das zulassen (DDC), und es darf nur einer angeschlossen sein.
- macOS hat keinen offiziellen Weg, das Trackpad auszulesen. MacKnife nutzt einen internen Teil von macOS, deshalb kann ein macOS-Update die Funktion stören. Wo deine Finger liegen, wird nie gespeichert oder verschickt.

## Liquid Glass

MacKnife nutzt überall Liquid Glass: Such- und Antwortfenster, Menü, Notch, Einstellungen, Konverter, Fenster-Vorschau und die Anzeige am Trackpadrand, samt Karten und Knöpfen. Unter Einstellungen › Stil und Glas wählst du matt oder klar, Durchsichtigkeit, Rundung und einen Farbton, und du kannst das Glas für einzelne Bereiche ausschalten. Notch, Menü und Einstellungsfenster können je ein eigenes Aussehen bekommen.

- Die geschlossene Notch und der Streifen neben der Kamera bleiben schwarz, damit sie mit dem Gerät verschmelzen. Der Stil Classic bleibt absichtlich matt.
- Ist in macOS „Transparenz reduzieren“ an, bleiben Einstellungen und Konverter deckend.

## Klapp-Animation

Aus, bis du sie unter Einstellungen › Klapp-Animation einschaltest. Wie bei einem Falt-iPhone kippt der Schreibtisch, verschwimmt und wird dunkel, während du das MacBook zuklappst, und kommt beim Öffnen zurück. Das folgt dem echten Winkel des Deckels.

- Zwei Stile, Glas und Falte. Startwinkel, Tiefe, Unschärfe, Dunkelheit, Weichheit und Hintergrundfarbe sind einstellbar, und du kannst alles in den Einstellungen ausprobieren, ohne den Deckel zu bewegen.
- Bleibt der Deckel halb offen stehen, ist das Bild nach zwei Sekunden wieder normal. Sperrbildschirm und externe Monitore bleiben, wie sie sind. Nach dem Aufklappen läuft die Animation deshalb, sobald du entsperrt hast.
- Braucht die Bildschirmaufnahme und ein MacBook mit Winkelsensor. Das Bild wird nur neu gezeichnet, nie gespeichert oder verschickt.

## Kopierverlauf

Aus, bis du ihn einschaltest. Er bleibt auf deinem Mac, ist nur für dein Benutzerkonto lesbar und kommt nicht ins Backup. Ausgelassen wird, was Programme als vertraulich markieren, und alles aus bekannten Passwort-Programmen. Ein Passwort, das du auf einer Webseite oder in einer Notiz kopierst, trägt keine Markierung und würde gespeichert.

## Lautstärke-Mixer

Stellt jede App, die gerade Ton abspielt, einzeln ein. macOS fragt einmal, ob MacKnife den Ton anderer Apps umleiten darf. Aufgenommen oder gespeichert wird nichts.

## KI-Limits und Freigaben

- **Limits:** Für Claude Code zeigt MacKnife, was `/usage` meldet. Codex ist experimentell. API-Anbieter zeigen nur Limits, wenn sie sie mit einer Antwort mitschicken. Sonst bleibt das Feld leer, geschätzt wird nichts.
- **Fragen und Freigaben:** unter **Einstellungen › KI** auf **Verbinden** klicken. Das trägt einen Hook in die Einstellungen des KI-Programms ein, die alte Datei bleibt als Sicherung daneben. Antworten kannst du weiterhin auch im Programm selbst.
- **MacKnife gibt nie von selbst etwas frei.** Nur ein echter Klick zählt, bei Klicken anderer Programme kommt Touch ID.

## Aussehen

Einstellungen › „Aussehen des Suchfensters“: schwarzer Verlauf, eigener Verlauf (zwei Farben mit Deckkraft) oder „Classic“ wie das frühere Spotlight.
Das ändert nur das Aussehen, keine Apple-KI.

## Fake Sleep

⌃⌥⌘F, das Menü oder „Fake Sleep“ macht alle Bildschirme schwarz und sperrt Tastatur und Maus, der Mac arbeitet weiter. Eine Taste drücken,
dann Touch ID oder eigenes Passwort. Leg das Passwort in den Einstellungen fest, falls Touch ID einmal nicht geht.
Kein Ersatz für die echte Bildschirmsperre: Ein Neustart umgeht es. Läuft die eigene App FakeSleep noch, beende sie zuerst.

## KI-Anbieter

Einstellungen › KI › Anbieter: Claude, ChatGPT, Gemini, Grok, DeepSeek, Perplexity, Muse oder die lokale KI. Jeder Anbieter hat
eine eigene Modellauswahl und einen eigenen Key im Schlüsselbund, der nur an ihn geht. Nachfragen vor riskanten Aktionen gelten bei allen gleich.

- **Ein Abo ist kein API-Zugang**. ChatGPT Plus, Gemini, Claude Pro und ähnliche Abos enthalten ihn normalerweise nicht. Abgerechnet
  wird jeder Auftrag über das API-Konto. Den Link zum Key zeigen die Einstellungen.
- Gemini hat für gemini-helium ein begrenztes kostenloses Kontingent, ohne Websuche. Im EWR, in der Schweiz und in
  Großbritannien verlangen [Googles Bedingungen](https://ai.google.dev/gemini-api/terms) für Apps wie diese einen bezahlten Key.
- DeepSeek speichert Daten in China. Perplexity reicht Aufträge an den Hersteller des gewählten Modells weiter. Außerhalb von EWR,
  Schweiz und Großbritannien darf Google Inhalte mit kostenlosem Gemini-Key zur Produktverbesserung nutzen.
- Mit echtem Zugang getestet sind bisher nur Claude und die lokale KI. Die anderen stehen in den Einstellungen als „experimentell“: Sie sind nach der offiziellen Dokumentation gebaut und mit
  nachgestellten Antworten geprüft.
- Technik: `Provider.swift` enthält Modelle, Adressen und Texte, `CloudAPI.swift` übersetzt zwischen dem Format von Claude und dem der Anbieter.

## Fragen und Websuche

Stell einfach eine Frage, getippt oder gesprochen. Die KI sucht bei Bedarf selbst im Internet (ohne Browser) und zeigt
die Antwort mit Quellen oben rechts; Esc schließt sie. Die Suche läuft beim gewählten Anbieter und kostet zusätzlich
(10 $ je 1.000 Suchen, höchstens 3 je Anfrage). Der Browser öffnet sich nur, wenn du es verlangst. Hat die KI gesucht,
fragt die App vor dem Öffnen einer Adresse nach.

## Lokale KI

In den Einstellungen bei „Modell“ „Lokale KI“ wählen und auf „Laden“ klicken. MacKnife lädt einmalig Qwen 3.5 9B (6,6 GB),
prüft die Prüfsumme und startet das Modell selbst mit llama.cpp. Weder API-Key noch andere Programme sind nötig.

- Arbeitsspeicher: etwa 7 GB, solange sie läuft. Nach 10 Minuten ohne Auftrag beendet MacKnife sie. Empfohlen ab 16 GB RAM.
- Speicherort: `~/Library/Application Support/Sidelight/KI`. „Löschen …“ in den Einstellungen entfernt alles wieder.
- Aufträge bleiben auf dem Mac. Auch bei Fehlern wird nie auf eine KI im Internet gewechselt.
- Grenzen: keine Websuche, der erste Befehl dauert länger, und bei mehreren Schritten mehr Fehler als die Modelle im Internet.

Modelle aus LM Studio oder Ollama (ungetestet) gehen auch: „Suchen“ anklicken und auswählen.

## Bildschirmausschnitt und App-Vorschläge

- **⌥S:** Bereich mit der Maus markieren (Esc bricht ab), dann die Frage tippen und Enter. Nur dieser Ausschnitt geht
  an die API; die Zwischendatei wird sofort gelöscht. Braucht die Berechtigung „Bildschirmaufnahme“. ⌥S ist fest.
- **App-Vorschläge:** Im Textfeld genügen die ersten Buchstaben einer App. Apps, die du oft so öffnest, rücken nach oben
  (nur auf deinem Mac gespeichert, in den Einstellungen löschbar). Enter oder Tab öffnet den markierten Vorschlag,
  ↑ und ↓ wechseln.

## Aufwachwort

In den Einstellungen „Auf einen Namen hören“ einschalten (Standard „Jarvis“, frei änderbar), dann z. B. „Jarvis, öffne Safari“ sagen. Nach kurzer Stille läuft der
Befehl. Die Erkennung bleibt auf dem Mac, das Mikrofon ist dabei dauerhaft an. Auch Ton aus Lautsprechern kann
den Namen auslösen; riskante Aktionen fragen trotzdem nach (nur per Tastatur oder Klick bestätigbar).

## Claude und Claude Code

Claude steuert deinen Mac über MacKnife mit einzelnen Werkzeugen (App öffnen, klicken, Nachricht senden …), ohne API-Key.
`run_on_mac` gibt stattdessen einen ganzen Auftrag an die KI, die in MacKnife eingestellt ist.

```sh
claude plugin marketplace add .   # im Projektordner
claude plugin install macknife@macknife-lokal
```

Bis 0.9 hieß das Plugin `sidelight`. Das alte geht nach dem Update weiter. Entferne es, wenn du das neue installierst, sonst sieht Claude jedes Werkzeug doppelt.

Für die Claude-App in `~/Library/Application Support/Claude/claude_desktop_config.json` unter `mcpServers` dasselbe
eintragen wie in `claude-plugin/.mcp.json`, dann Claude neu starten.

- Vor dem ersten Auftrag fragt Touch ID (ersatzweise Passwort) und zeigt den Auftrag. Danach gilt das 10 Minuten
  für diese Sitzung. Esc beendet den Auftrag und die Freigabe.
- Riskante Aktionen, Anrufe und Nachrichten verlangen jedes Mal Touch ID, auch das Öffnen einer Webadresse.
- Terminals, Code-Editoren, Claude und MacKnife selbst kann Claude darüber nicht bedienen. Ein Browser ist nicht gesperrt.
- Bei `run_on_mac` laufen einfache Befehle ohne KI. Alles andere nutzt den eingestellten Anbieter und kostet dort, falls er einen API-Key braucht.

## Rückfragen

Unter jeder Antwort der KI ist ein Feld zum Antworten oder Nachfragen. Deine nächste Eingabe (getippt oder gesprochen) ist die Antwort darauf. Das Gespräch bleibt
bis zu 10 Minuten offen, auch für Nachfragen zu einer Antwort; Esc oder „Schließen“ beendet es. Ein eindeutiger neuer Befehl wie „Öffne Safari“ läuft trotzdem sofort.

## Updates

MacKnife sucht einmal am Tag nach einer neuen Version und fragt vor dem Installieren. Selbst suchen: im Menü „Nach Updates suchen …“.
Abschalten: in den Einstellungen unter „Updates“. Einstellungen und Berechtigungen bleiben erhalten. Nach dem API-Schlüssel kann macOS
nach jedem Update einmal fragen: „Immer erlauben“. Timer, die gerade laufen, gehen beim Neustart verloren.

Version 0.4.2 und ältere können das noch nicht: einmal von Hand durch die aktuelle DMG ersetzen. Ab 0.5 kommen Updates in der App.

## Übersetzen

`[Text] auf/in [Sprache]` eintippen oder sagen, z. B. „Wie geht es dir auf Englisch“ oder „Good morning in German“. „Kopieren“ legt die Übersetzung in die
Zwischenablage. Braucht eine eingerichtete KI.

## Sicherheit

Die Regeln stehen in `Sources/SidelightCore/Safety.swift` und gelten unabhängig vom Modell.

- Nachfrage vor Löschen, Senden, Kaufen, Installieren, Systemeinstellungen, Kurzbefehlen und AppleScript der KI.
- Nachfrage auch bei Klicks ohne Beschriftung, „OK“/„Weiter“, Enter außerhalb von Such- und Adressfeldern
  (hat die KI schon Bildschirminhalt gelesen, bei jedem Enter)
  und bei jeder Eingabe in Terminal oder Systemeinstellungen.
- Notizen löscht die KI nur über den exakten Titel (nach „Zuletzt gelöscht“). Bei gleichen Namen wird nichts gelöscht.
- Passwortfelder werden nie gelesen oder gefüllt. Es gibt kein Werkzeug für Shell-Befehle.
- Maximal 25 Schritte pro Auftrag.
- Protokoll: `~/Library/Application Support/Sidelight/protokoll.jsonl` (Menü „Protokoll öffnen“), siehe „Datenschutz“.

**Grenzen:** Ob ein Klick riskant ist, erkennt die App an Beschriftung, Rolle und Programm. Ein irreführend
beschrifteter Knopf kann durchrutschen. Screenshots zeigen, was auf dem Bildschirm steht, und gehen an die API.

## Datenschutz

Steht auch in den Einstellungen unter „Datenschutz“.

- Auf dem Mac bleiben Spracherkennung, einfache Befehle, Einstellungen, gelernte Apps und das Protokoll. API-Keys liegen im Schlüsselbund und gehen nur an den eigenen Anbieter.
- KI-Aufträge gehen an den gewählten Anbieter, und nur, wenn ein Auftrag die KI braucht. Die Leiste zu öffnen oder zu sprechen verbindet noch nicht. Mit der lokalen KI bleiben Aufträge auf dem Mac.
- Mit dem Claude-Plugin gehen die Fenstertexte und Screenshots, die Claude anfordert, an Claude, auch wenn die lokale KI gewählt ist.
- Andere Verbindungen: GitHub (Suche nach Updates), huggingface.co und GitHub (Laden der lokalen KI), Apple (Sprachmodell, Speedtest auf Klick).
- Das Protokoll enthält nur Art der Aktion, App, Ergebnis und Dauer, keine Befehle, Texte, Namen, Nummern oder Webadressen. Einträge werden nach 30 Tagen gelöscht.
  In den Einstellungen lässt es sich anzeigen und löschen. Einträge aus Versionen vor 1.2 entfernt MacKnife beim ersten Start.

## Berechtigungen

| Berechtigung | Wofür | Ohne sie |
|---|---|---|
| Bedienungshilfen | Fenster lesen, klicken, tippen, Anrufen-Knopf, Putzmodus, Mitteilungen in der Notch, Fenster-Vorschau | Keine Bedienung in Apps, keine Anrufe, kein Discord und Root, kein Putzmodus |
| Mikrofon | Sprachbefehle | Tippen geht |
| Bildschirmaufnahme | Ausschnitte, Fenster-Vorschau, Klapp-Animation, und Screenshots, wenn die KI ein Fenster nicht lesen kann | Alles andere geht |
| Automation | Notizen, Nachrichten, System Events und andere Apps steuern | Keine Notizen, keine Nachrichten, kein Dark Mode |
| Kontakte | Nummer für Anruf oder Nachricht finden (fragt beim ersten Mal) | Nummer oder E-Mail-Adresse geht |
| Dateien & Ordner | Dateien umwandeln oder in den Papierkorb legen (fragt bei Bedarf) | Alles andere geht |
| Ton anderer Apps | Lautstärke-Mixer (fragt, wenn du ihn einschaltest) | Nur die Gesamtlautstärke |
| Kalender | Deine Termine in der Notch (fragt, wenn du es dort oder in den Einstellungen erlaubst) | Keine Termine in der Notch |

## Tempo

Nach jedem Auftrag zeigt das Overlay die Zeiten (Sprache, KI, Aktion, gesamt), sie stehen auch im Protokoll.

## Weitergeben

`./dmg.sh` baut `dist/MacKnife.dmg` (nur Apple-Chip, nicht von Apple notarisiert; Schritte in `Resources/Anleitung.txt`, englisch in `Resources/Read Me.txt`).

## Tests

```sh
swift test
TESTLAUF=1 ./build.sh   # eigene Test-App, rührt die installierte nicht an
```

## Veröffentlichen

`./release.sh 0.2 "Was ist neu"` testet, baut, signiert das Update, prüft auf private Daten, lädt den Code hoch und stellt DMG und
`appcast.xml` ins öffentliche Repo `MacKnife-Updates`. Davor kommt der Inhalt von `public/` (Seite, Änderungsliste, Sicherheitshinweise) als eigener Commit dorthin,
die SHA-256 der DMG steht in den Versionsnotizen. Was von Hand zu prüfen ist, steht in [`release-checklist.md`](release-checklist.md). Dort finden es alle installierten Versionen ab 0.5. Versionen bis 0.9 suchen noch unter dem alten Namen `Sidelight-Updates`, GitHub leitet sie weiter. Deshalb nie ein neues Repo mit diesem Namen anlegen.
Braucht die [GitHub CLI](https://cli.github.com), einmal angemeldet mit `gh auth login`.

**Zwei Dinge sicher aufbewahren, nie ins Repo:** den Update-Schlüssel (Schlüsselbund, Konto `sidelight`) und das Zertifikat
„Sidelight Self-Signed“. Ohne den Update-Schlüssel nehmen installierte Versionen keine Updates mehr an. Ohne das Zertifikat müssen
alle ihre Berechtigungen neu erteilen.

## Icon

Das Icon liegt als Ebenen in `Resources/MacKnife.icon` (hell, dunkel, Glas, getönt). Nach einer Änderung übersetzt GitHub Actions es;
das Ergebnis (`Assets.car`, `MacKnife.icns`) aus dem Lauf „Icon“ laden und nach `Resources/Icon` kopieren.

## Lizenz

© 2026 VloxFive. MacKnife steht unter der [GNU General Public License, Version 3](../LICENSE). Enthalten ist
[Sparkle 2.11.1](https://github.com/sparkle-project/Sparkle/blob/2.11.1/LICENSE) (nach Art der MIT-Lizenz, dort stehen auch weitere Bestandteile). Mit der lokalen KI werden
[llama.cpp](https://github.com/ggml-org/llama.cpp/blob/b13745/LICENSE) (MIT) und [Qwen 3.5 9B](https://huggingface.co/Qwen/Qwen3.5-9B) (Apache 2.0,
[umgewandelt von Unsloth](https://huggingface.co/unsloth/Qwen3.5-9B-GGUF)) geladen.
