# Changelog

Newest version first, each in English and German. / Neueste Version zuerst, jeweils auf Englisch und Deutsch.

## 1.3 – 2027-01-02

- **Your own menu:** choose what it shows and in which order. Battery, network and the other readings are now in a submenu.
- **Dynamic Notch** (off until you turn it on): live activities next to the camera, your tools when you point at it, in the style of the search window. On request it also shows the notifications of other apps. macOS offers no official way for that, so a banner can flash up for a moment.
- **Arrange the notch** by dragging: stacked or side by side, narrow or wide tiles, your own width and height. Screens without a notch get a notch, a floating island or nothing.
- **Window previews:** hold the pointer over an app in the Dock or press Cmd+Tab to see its windows, with colored buttons to quit, close, minimize, fill the screen or bring a window to this screen. Off until you turn it on.
- **Liquid Glass everywhere:** menu, settings, converter, notch, previews, cards and buttons. Frosted or clear, with your own tint, corners and transparency. The notch, the menu and the settings window can each get their own look.
- **Lid animation:** the desktop folds away while you close the MacBook and comes back as you open it. Two styles, adjustable, including the angle at which it starts. Off until you turn it on.
- **Trackpad edges:** slide along an edge of the trackpad to change the volume, the screen brightness or the keyboard brightness. Areas are adjustable. Off until you turn it on.
- **Terminal in the notch:** type a short command and see its output.
- **Calendar in the notch:** the month and your next events.
- **Transparency and Liquid Glass** are adjustable for the search window, the answer window and the notch.
- **Close button** on the result window, so you can reach what is behind it.
- **Keep Awake:** for 15 minutes up to without end, on request also with the lid closed. The menu bar icon then is an orange coffee cup.
- **Cleaning Mode:** turns the keyboard off so that you can wipe it.
- **File converter** for images, video, audio, documents, tables, archives, 3D models and subtitles. Some formats need FFmpeg or Pandoc, which MacKnife downloads when you ask for it.
- **Copy history** (off until you turn it on), only on your Mac, without content marked as confidential.
- **Volume mixer:** set the volume of each app.
- **AI limits and approvals:** see your Claude Code limits, answer its questions and approve its actions. Only a real click counts. Codex is experimental.
- **New settings** with a sidebar and categories.
- Fixed: after changing to the Classic style, the text field could end up outside the window.

**Deutsch**

- **Dein eigenes Menü:** Du bestimmst, was darin steht und in welcher Reihenfolge. Akku, Netzwerk und die übrigen Werte sind jetzt in einem Untermenü.
- **Dynamic Notch** (aus, bis du sie einschaltest): Live-Aktivitäten neben der Kamera und deine Werkzeuge, wenn du darauf zeigst, im Stil des Suchfensters. Auf Wunsch zeigt sie auch die Mitteilungen anderer Apps. Dafür bietet macOS keinen offiziellen Weg, ein Banner kann deshalb kurz aufblitzen.
- **Notch anordnen** durch Ziehen: übereinander oder nebeneinander, schmale oder breite Bausteine, eigene Breite und Höhe. Bildschirme ohne Notch bekommen eine Notch, eine freistehende Insel oder nichts.
- **Fenster-Vorschau:** Zeiger auf eine App im Dock oder Cmd+Tab zeigt ihre Fenster, mit bunten Knöpfen zum Beenden, Schließen, Minimieren, Maximieren und Holen auf diesen Bildschirm. Aus, bis du sie einschaltest.
- **Liquid Glass überall:** Menü, Einstellungen, Konverter, Notch, Vorschauen, Karten und Knöpfe. Matt oder klar, mit eigenem Farbton, eigener Rundung und Durchsichtigkeit. Notch, Menü und Einstellungsfenster können je ein eigenes Aussehen bekommen.
- **Klapp-Animation:** Der Schreibtisch klappt weg, während du das MacBook schließt, und kommt beim Öffnen zurück. Zwei Stile, einstellbar, auch ab welchem Winkel sie beginnt. Aus, bis du sie einschaltest.
- **Trackpad-Ränder:** am Rand des Trackpads wischen stellt Lautstärke, Bildschirm- oder Tastaturhelligkeit ein. Die Flächen sind anpassbar. Aus, bis du sie einschaltest.
- **Terminal in der Notch:** kurzen Befehl eintippen, Ausgabe ansehen.
- **Kalender in der Notch:** der Monat und deine nächsten Termine.
- **Durchsichtigkeit und Liquid Glass** lassen sich für Suchfenster, Antwortfenster und Notch einstellen.
- **X am Ergebnisfenster**, damit du an das kommst, was dahinter liegt.
- **Keep Awake:** von 15 Minuten bis ohne Ende, auf Wunsch auch zugeklappt. Das Symbol in der Menüleiste ist dann eine orange Kaffeetasse.
- **Putzmodus:** schaltet die Tastatur ab, damit du sie putzen kannst.
- **Datei-Konverter** für Bilder, Video, Audio, Dokumente, Tabellen, Archive, 3D-Modelle und Untertitel. Manche Formate brauchen FFmpeg oder Pandoc, die MacKnife auf deinen Wunsch lädt.
- **Kopierverlauf** (aus, bis du ihn einschaltest), nur auf deinem Mac, ohne als vertraulich Markiertes.
- **Lautstärke-Mixer:** jede App einzeln einstellen.
- **KI-Limits und Freigaben:** deine Claude-Code-Limits sehen, Fragen beantworten und Aktionen freigeben. Nur ein echter Klick zählt. Codex ist experimentell.
- **Neue Einstellungen** mit Seitenleiste und Kategorien.
- Behoben: Nach dem Wechsel auf den Stil Classic konnte das Textfeld außerhalb des Fensters liegen.

## 1.2 – 2027-01-01

- The log no longer contains commands, messages, names, numbers or web addresses, only the kind of action, app, result and duration. Entries are deleted after 30 days. On the first start, MacKnife removes entries written by older versions, because they can contain private texts. Copies in your own backups, such as Time Machine, stay there.
- New section Settings › Privacy: what stays on your Mac, what goes to whom, and buttons to show or delete the log.
- Opening the command bar, selecting an area or speaking no longer connects to the AI provider. That happens only when a request needs the AI.
- The app runs with macOS's Hardened Runtime, which makes it harder for other programs to inject code.
- AI providers that have not been tried with a real key are marked "experimental".
<!-- source -->
- MacKnife is licensed under the GNU GPL, version 3.
<!-- /source -->

**Deutsch**

- Im Protokoll stehen keine Befehle, Nachrichten, Namen, Nummern oder Webadressen mehr, nur noch Art der Aktion, App, Ergebnis und Dauer. Einträge werden nach 30 Tagen gelöscht. Beim ersten Start entfernt MacKnife Einträge älterer Versionen, weil darin private Texte stehen können. Kopien in deinen eigenen Backups, zum Beispiel Time Machine, bleiben dort.
- Neuer Abschnitt Einstellungen › Datenschutz: was auf dem Mac bleibt, was an wen geht, und Knöpfe zum Anzeigen und Löschen des Protokolls.
- Die Leiste öffnen, einen Ausschnitt wählen oder sprechen verbindet nicht mehr mit dem KI-Anbieter. Das passiert erst, wenn ein Auftrag die KI braucht.
- Die App läuft mit der Hardened Runtime von macOS. Andere Programme können ihr damit schwerer fremden Code unterschieben.
- KI-Anbieter, die noch nicht mit einem echten Key ausprobiert wurden, sind als „experimentell“ gekennzeichnet.
<!-- source -->
- MacKnife steht unter der GNU GPL, Version 3.
<!-- /source -->

## 1.1 – 2026-12-31

- New icon: a pocket knife made of a search bar, in light, dark, clear and tinted, with a matching menu bar icon.
- MacKnife appears in the Dock while its settings are open. ⌘W closes the window, ⌘Q quits.

**Deutsch**

- Neues Icon: ein Taschenmesser aus einer Suchleiste, in hell, dunkel, Glas und getönt, mit passendem Symbol in der Menüleiste.
- MacKnife erscheint im Dock, solange die Einstellungen offen sind. ⌘W schließt das Fenster, ⌘Q beendet MacKnife.

## 1.0.1 – 2026-12-31

- Fixed: after an update, a new API key or Fake Sleep password could not be saved. If saving fails, the settings now show the reason.

**Deutsch**

- Behoben: Nach einem Update ließ sich ein neuer API-Key oder ein neues Passwort für Fake Sleep nicht speichern. Klappt das Speichern nicht, zeigen die Einstellungen jetzt den Grund.

## 1.0 – 2026-12-31

- Sidelight is now called MacKnife. Settings, API keys, the local AI and updates carry over.
- Menu bar values such as CPU, memory, temperatures and network, as numbers or colored bars.
- Overview with all values and an internet speed test. The short menu moved to right-click.
- Styles for the command bar: black gradient, your own colors, or Classic.
- Discord and Root: MacKnife opens the chat and types the text, you press Return yourself.
- Reads windows faster and waits less after clicks.

**Deutsch**

- Sidelight heißt jetzt MacKnife. Einstellungen, API-Keys, die lokale KI und Updates bleiben erhalten.
- Werte in der Menüleiste wie CPU, Arbeitsspeicher, Temperaturen und Netzwerk, als Zahlen oder bunte Balken.
- Übersicht mit allen Werten und einem Internet-Speedtest. Das kurze Menü kommt jetzt mit Rechtsklick.
- Aussehen der Leiste: schwarzer Verlauf, eigene Farben oder Classic.
- Discord und Root: MacKnife öffnet den Chat und tippt den Text, Enter drückst du selbst.
- Liest Fenster schneller und wartet nach Klicks kürzer.

## 0.9 – 2026-12-31

- Calls and messages run in the background. The question before calling or sending can be turned off, separately for each.
- Fake Sleep: black screens and blocked keyboard and mouse while the Mac keeps working.
- The Claude app and Claude Code can use the single tools directly, without an API key.

**Deutsch**

- Anrufe und Nachrichten laufen im Hintergrund. Die Nachfrage davor lässt sich für beides getrennt ausschalten.
- Fake Sleep: schwarze Bildschirme und gesperrte Tastatur und Maus, der Mac arbeitet weiter.
- Die Claude-App und Claude Code können die einzelnen Werkzeuge direkt nutzen, ohne API-Key.

## 0.8 – 2026-12-28

- Choice of AI provider: Claude, ChatGPT, Gemini, Grok, DeepSeek, Perplexity, Muse or the local AI, each with its own key in the Keychain. The six new ones were built from their documentation and checked with simulated answers only.

**Deutsch**

- Auswahl des KI-Anbieters: Claude, ChatGPT, Gemini, Grok, DeepSeek, Perplexity, Muse oder die lokale KI, jeweils mit eigenem Key im Schlüsselbund. Die sechs neuen sind nach ihrer Dokumentation gebaut und nur mit nachgestellten Antworten geprüft.

## 0.7 – 2026-12-28

- The app is in English, German can be chosen in the settings. Typed commands work in both languages.

**Deutsch**

- Die App ist auf Englisch, Deutsch lässt sich in den Einstellungen wählen. Getippte Befehle gehen in beiden Sprachen.

## 0.6 – 2026-12-28

- Built-in local AI without an API key or other software (6.6 GB download).

**Deutsch**

- Eigene lokale KI ohne API-Key und ohne andere Programme (6,6 GB Download).

## 0.5 – 2026-12-28

- Updates inside the app: new versions are offered and installed with one click. Versions 0.4.2 and older have to be replaced by hand once.

**Deutsch**

- Updates in der App: Neue Versionen werden angeboten und mit einem Klick installiert. Version 0.4.2 und ältere musst du einmal von Hand ersetzen.
