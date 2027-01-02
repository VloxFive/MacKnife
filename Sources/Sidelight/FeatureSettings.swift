import AppKit
import SidelightCore
import SwiftUI

/// Zeile der Seitenleiste mit farbigem Symbol wie in den Systemeinstellungen.
struct SidebarRow: View {
    let page: SettingsPage
    var warn = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: page.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(page.color.gradient, in: RoundedRectangle(cornerRadius: 6))
            Text(page.title).lineLimit(1)
            Spacer(minLength: 0)
            if warn { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityLabel(L("Something is missing", "Hier fehlt etwas")) }
        }
    }
}

/// Bausteine ein- und ausblenden, mit der Maus oder den Pfeilen sortieren.
struct ModuleEditor<M: RawRepresentable & CaseIterable & Equatable & Hashable>: View where M.RawValue == String {
    @Binding var list: ModuleList
    let type: M.Type, title: KeyPath<M, String>
    var symbol: KeyPath<M, String>?

    var body: some View {
        let all = list.all(type)
        ForEach(Array(all.enumerated()), id: \.element) { i, m in
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                if let symbol { Image(systemName: m[keyPath: symbol]).frame(width: 20).foregroundStyle(.secondary) }
                Text(m[keyPath: title])
                Spacer()
                arrow("chevron.up", L("Up", "Nach oben"), i > 0) { list.move(type, from: [i], to: i - 1) }
                arrow("chevron.down", L("Down", "Nach unten"), i < all.count - 1) { list.move(type, from: [i], to: i + 2) }
                Toggle(m[keyPath: title], isOn: Binding(get: { list.isVisible(m) }, set: { list.show(m, $0) })).labelsHidden().controlSize(.small)
            }
            .contentShape(Rectangle())
            .draggable(m.rawValue)
            .dropDestination(for: String.self) { dropped, _ in
                guard let from = dropped.first.flatMap(M.init(rawValue:)).flatMap({ all.firstIndex(of: $0) }), from != i else { return false }
                list.move(type, from: [from], to: from < i ? i + 1 : i)
                return true
            }
        }
    }
    private func arrow(_ symbol: String, _ title: String, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.caption) }.buttonStyle(.borderless).disabled(!on).accessibilityLabel(title)
    }
}

struct AwakeSettings: View {
    @ObservedObject var m: KeepAwake
    var body: some View {
        Section {
            Toggle(L("Keep the screen on too", "Auch den Bildschirm anlassen"), isOn: $m.display)
            if LidSleep.hasLid { Toggle(L("Keep going with the lid closed", "Auch zugeklappt weiterlaufen"), isOn: $m.lid) }
            Text(L("You start it in the menu. While it is on, the menu bar icon is an orange coffee cup.", "Gestartet wird es im Menü. Solange es an ist, ist das Symbol in der Menüleiste eine orange Kaffeetasse.")).small()
        }
        Section(L("Safety", "Sicherheit")) {
            Text(L("It stops by itself at \(Int(KeepAwakePlan.lowBattery * 100))% battery without a power supply, and when the Mac gets too warm. With the lid closed, heat escapes more slowly: do not put the running Mac into a bag. If MacKnife quits or crashes, closing the lid works normally again.",
                   "Bei \(Int(KeepAwakePlan.lowBattery * 100)) % Akku ohne Netzteil und bei zu viel Wärme endet es von selbst. Zugeklappt wird der Mac seine Wärme schlechter los: Steck ihn so nicht in eine Tasche. Endet MacKnife oder stürzt es ab, schläft der Mac beim Zuklappen wieder normal.")).small()
        }
    }
}

struct ClipSettings: View {
    @ObservedObject var m: ClipStore
    var body: some View {
        Section {
            Toggle(L("Remember what I copy", "Merken, was ich kopiere"), isOn: $m.on)
            Picker(L("Keep for", "Aufheben"), selection: $m.days) {
                Text(L("1 day", "1 Tag")).tag(1); Text(L("7 days", "7 Tage")).tag(7); Text(L("30 days", "30 Tage")).tag(30); Text(L("Forever", "Immer")).tag(0)
            }
            Picker(L("At most", "Höchstens"), selection: $m.limit) { ForEach([20, 50, 100, 200], id: \.self) { Text(L("\($0) entries", "\($0) Einträge")).tag($0) } }
        }
        Section(L("Stored", "Gespeichert")) {
            HStack {
                Text(L("\(m.history.clips.count) entries", "\(m.history.clips.count) Einträge"))
                Spacer()
                Button(L("Delete All …", "Alles löschen …"), role: .destructive) { m.askClear = true }.disabled(m.history.clips.isEmpty)
            }
            .confirmationDialog(L("Delete the copy history?", "Kopierverlauf löschen?"), isPresented: $m.askClear) {
                Button(L("Delete", "Löschen"), role: .destructive) { m.clear(keepPinned: false) }
            }
            Text(L("Only on this Mac, readable only for your user account, never in backups. Skipped: everything that apps mark as confidential, and everything copied in known password managers. A password you copy from a web page or a note carries no such mark and would be saved.",
                   "Nur auf diesem Mac, nur für dein Benutzerkonto lesbar, nie im Backup. Ausgelassen wird, was Programme als vertraulich markieren, und alles aus bekannten Passwort-Programmen. Ein Passwort, das du auf einer Webseite oder in einer Notiz kopierst, trägt keine Markierung und würde gespeichert.")).small()
        }
    }
}

struct AgentSettings: View {
    @ObservedObject var m: Agents
    var body: some View {
        Section(L("Answer AI programs in MacKnife", "KI-Programmen in MacKnife antworten")) {
            ForEach(AgentService.allCases, id: \.self) { s in
                let there = Agents.isInstalled(s), on = m.connected.contains(s)
                HStack {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? .green : .secondary)
                    VStack(alignment: .leading) {
                        Text(s.title)
                        Text(!there ? L("Not found on this Mac", "Auf diesem Mac nicht gefunden") : s == .codex ? L("Experimental: built from the documentation, not yet tested", "Experimentell: nach der Dokumentation gebaut, noch nicht getestet") : L("Questions, plans and permissions", "Fragen, Pläne und Freigaben")).small()
                    }
                    Spacer()
                    Button(on ? L("Disconnect", "Trennen") : L("Connect", "Verbinden")) { m.connect(s, !on) }.disabled(!there && !on)
                }
            }
            if !m.note.isEmpty { Text(m.note) }
            Text(L("This adds a hook to the settings of the program and keeps a backup of the old file next to it. You can still answer in the program itself. MacKnife never approves anything on its own: only a real click counts, clicks made by other programs need Touch ID.",
                   "Das trägt einen Hook in die Einstellungen des Programms ein, die alte Datei bleibt als Sicherung daneben. Antworten kannst du weiterhin auch im Programm selbst. MacKnife gibt nie von selbst etwas frei: Nur ein echter Klick zählt, bei Klicken anderer Programme kommt Touch ID.")).small()
        }
        .onAppear { m.refreshConnected() }
    }
}

struct ConverterSettings: View {
    let open: () -> Void
    var body: some View {
        Section {
            HStack { Text(L("Convert files", "Dateien umwandeln")); Spacer(); Button(L("Open Converter", "Konverter öffnen"), action: open) }
            ForEach(ConvertPlan.Group.allCases, id: \.self) { g in
                LabeledContent { Text(ConvertPlan.inputs.filter { ConvertPlan.group($0) == g }.joined(separator: ", ")).font(.caption).multilineTextAlignment(.trailing) } label: { Label(g.title, systemImage: g.symbol) }
            }
        }
        Section(L("Extra tools", "Zusätzliche Werkzeuge")) {
            ToolRow(t: .ffmpeg, why: L("for MP3, WebP, MKV, AVI, WebM and other video and audio formats", "für MP3, WebP, MKV, AVI, WebM und andere Video- und Ton-Formate"))
            ToolRow(t: .pandoc, why: L("for Markdown, EPUB, LaTeX, PowerPoint and other documents", "für Markdown, EPUB, LaTeX, PowerPoint und andere Dokumente"))
            Text(L("Free programs, downloaded once from their makers and checked before use. Your files stay on this Mac.", "Kostenlose Programme, einmal von den Herstellern geladen und vor dem Benutzen geprüft. Deine Dateien bleiben auf diesem Mac.")).small()
        }
    }
}
struct ToolRow: View {
    @ObservedObject var t: ConvertTool
    let why: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: t.ready ? "checkmark.circle.fill" : "circle").foregroundStyle(t.ready ? .green : .secondary)
                VStack(alignment: .leading) { Link(t.title, destination: t.source); Text("\(why) · \(t.license)").small() }
                Spacer()
                if t.ready { Button(L("Delete", "Löschen"), action: t.remove) }
                else if t.progress != nil { Button(L("Cancel", "Abbrechen"), action: t.cancel) }
                else { Button(L("Download", "Laden") + " (\(t.file.size / 1_000_000) MB)", action: t.install) }
            }
            if let p = t.progress { ProgressView(value: p) }
            if !t.error.isEmpty { Text(t.error).font(.caption).foregroundStyle(.red) }
        }
    }
}

/// Eigenes Fenster: bleibt offen, wenn das Menü zugeht.
struct ConverterView: View {
    @ObservedObject var m: Converter
    @ObservedObject var hub: Hub
    @ObservedObject var ffmpeg = ConvertTool.ffmpeg
    @ObservedObject var pandoc = ConvertTool.pandoc
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if m.items.isEmpty {
                Button(action: m.choose) {
                    VStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 38)).foregroundStyle(.indigo)
                        Text(L("Drop files here or click", "Dateien hier ablegen oder klicken")).font(.title3.weight(.medium))
                        Text(L("\(ConvertPlan.inputs.count) formats: images, RAW photos, video, audio, documents, e-books, tables, data, archives, 3D, subtitles",
                               "\(ConvertPlan.inputs.count) Formate: Bilder, RAW-Fotos, Video, Audio, Dokumente, E-Books, Tabellen, Daten, Archive, 3D, Untertitel")).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(20)
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [7]))).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                ScrollView { LazyVStack(spacing: 6) { ForEach(m.items) { row($0) } } }
                HStack {
                    Picker(L("Convert to", "Umwandeln in"), selection: $m.target) { ForEach(m.targets) { Text($0.ext.uppercased()).tag($0.ext) } }.fixedSize().disabled(m.running)
                    Spacer()
                    Menu(m.folder.map { L("To: ", "Nach: ") + $0.lastPathComponent } ?? L("Next to the original", "Neben das Original")) {
                        Button(L("Next to the original", "Neben das Original")) { m.folder = nil }
                        Button(L("Choose Folder …", "Ordner wählen …"), action: m.chooseFolder)
                    }
                    .fixedSize().disabled(m.running)
                }
                ForEach(m.missingTools, id: \.title) { t in ToolRow(t: t, why: L("needed for this format", "für dieses Format nötig")).card() }
                HStack {
                    Button(L("Add …", "Hinzufügen …"), action: m.choose).disabled(m.running)
                    Button(L("Clear", "Leeren"), action: m.clear).disabled(m.running)
                    Spacer()
                    if m.running { ProgressView(value: m.total).frame(width: 120); Button(L("Cancel", "Abbrechen"), action: m.cancel) }
                    else { Button(L("Convert", "Umwandeln"), action: m.start).prominent().keyboardShortcut(.defaultAction).disabled(!m.missingTools.isEmpty || m.target.isEmpty) }
                }
            }
            if !m.hint.isEmpty { Text(m.hint).font(.callout).foregroundStyle(.orange) }
        }
        .padding(16).frame(minWidth: 460, maxWidth: .infinity, minHeight: 340, maxHeight: .infinity)
        .acceptsFiles { m.add($0) }
        .windowGlass(hub.style.at(.windows))
        .glassRoot(hub.style.at(.windows))
    }
    private func row(_ i: Converter.Item) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: i.url.path)).resizable().frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(i.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                switch i.state {
                case .failed(let why): Text(why).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                case .done(let url): Text(url.lastPathComponent).small()
                case .working: if let p = i.progress { ProgressView(value: p) } else { ProgressView().controlSize(.mini) }
                case .waiting: EmptyView()
                }
            }
            Spacer()
            if case .done(let url) = i.state { Button(L("Show", "Zeigen")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }.controlSize(.small) }
            else if !m.running { Button { m.remove(i) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel(L("Remove", "Entfernen")) }
        }
        .card()
    }
}
