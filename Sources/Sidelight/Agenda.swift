import EventKit
import SidelightCore
import SwiftUI

/// Termine aus dem Kalender des Macs für die Notch. Sie werden nur gelesen und angezeigt, nie gespeichert oder verschickt.
@MainActor
final class Agenda: ObservableObject {
    struct Event: Identifiable { let id: String, title: String, start: Date, end: Date, allDay: Bool, color: Color }
    enum Access { case unknown, denied, allowed }
    @Published private(set) var access = Access.unknown
    @Published private(set) var events: [Event] = []
    /// Angezeigter Monat.
    @Published private(set) var month = Date()
    /// Angeklickter Tag. nil: heute und was danach kommt.
    @Published private(set) var day: Date?
    private var store = EKEventStore()
    private var watch: Any?
    private let calendar = Calendar.current

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.load() } }
    }
    /// Beim Aufklappen: wieder der heutige Tag, frische Termine.
    func appear() { month = Date(); day = nil; load() }
    func load() {
        #if TESTLAUF
        if sampled { return }
        #endif
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .allowed
        case .notDetermined: access = .unknown
        default: access = .denied
        }
        guard access == .allowed, let shown = calendar.dateInterval(of: .month, for: month) else { events = []; return }
        let today = calendar.startOfDay(for: Date()), ahead = calendar.date(byAdding: .day, value: 14, to: today) ?? today
        // Der gezeigte Monat für die Punkte, dazu die nächsten zwei Wochen für die Liste.
        let spans = [(shown.start, shown.end), (today, ahead)]
        var seen = Set<String>()
        events = spans.flatMap { store.events(matching: store.predicateForEvents(withStart: $0.0, end: $0.1, calendars: nil)) }.compactMap { e in
            guard let start = e.startDate, let end = e.endDate else { return nil }
            // Wiederkehrende Termine teilen sich eine Kennung.
            let id = "\(e.calendarItemIdentifier) \(start.timeIntervalSince1970)"
            guard seen.insert(id).inserted else { return nil }
            return Event(id: id, title: e.title ?? L("Event", "Termin"), start: start, end: end, allDay: e.isAllDay, color: e.calendar.map { Color(nsColor: $0.color) } ?? .red)
        }
        .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }
    func ask() {
        if access == .denied { return SettingsModel.openPrivacy("Privacy_Calendars") }
        // Ein neuer Zugang, sonst sieht der alte nach der Erlaubnis keine Termine.
        Task { _ = try? await EKEventStore().requestFullAccessToEvents(); store = EKEventStore(); load() }
    }
    func turn(_ by: Int) { month = calendar.date(byAdding: .month, value: by, to: month) ?? month; load() }
    func pick(_ d: Date) { day = day.map { calendar.isDate($0, inSameDayAs: d) } == true ? nil : d }
    func on(_ d: Date) -> [Event] {
        guard let span = calendar.dateInterval(of: .day, for: d) else { return [] }
        return events.filter { $0.start < span.end && ($0.end > span.start || $0.start == span.start) }
    }
    /// Für den angeklickten Tag alles, sonst was heute noch läuft oder kommt.
    func list(_ now: Date) -> [Event] { day.map(on) ?? events.filter { $0.end > now && $0.start < now.addingTimeInterval(14 * 86400) } }
    func open() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }
    #if TESTLAUF
    private var sampled = false
    func sample(_ e: [Event], _ a: Access) { sampled = true; access = a; events = e }
    #endif
}

/// Breit: Monatsblatt und Termine. Schmal: das heutige Datum groß und die nächsten Termine.
struct AgendaView: View {
    @ObservedObject var m: Agenda
    @Environment(\.narrow) private var narrow
    @Environment(\.tile) private var tile
    private let calendar = Calendar.current
    private var locale: Locale { AppLanguage.current.locale }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { c in
            if narrow {
                VStack(alignment: .leading, spacing: 8) { today(c.date); list(c.date) }
            } else {
                HStack(alignment: .top, spacing: 14) { sheet(c.date).frame(width: 154); list(c.date) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: tile ? .infinity : nil, alignment: .topLeading)
        .onAppear { m.appear() }
    }

    private func today(_ now: Date) -> some View {
        Button { m.open() } label: {
            HStack(spacing: 9) {
                Text("\(calendar.component(.day, from: now))").font(.system(size: 34, weight: .semibold)).monospacedDigit()
                VStack(alignment: .leading, spacing: 0) {
                    Text(text(now, .dateTime.weekday(.wide))).font(.callout.weight(.semibold)).foregroundStyle(.red)
                    Text(text(now, .dateTime.month(.wide))).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(L("Open Calendar", "Kalender öffnen")).accessibilityLabel(text(now, .dateTime.weekday(.wide).day().month(.wide)))
    }

    private func sheet(_ now: Date) -> some View {
        let weeks = MonthGrid.weeks(of: m.month, calendar)
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text(text(m.month, .dateTime.month(.wide).year())).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                arrow("chevron.left", L("Previous month", "Voriger Monat"), -1)
                arrow("chevron.right", L("Next month", "Nächster Monat"), 1)
            }
            HStack(spacing: 0) {
                ForEach(Array(MonthGrid.order(symbols, calendar).enumerated()), id: \.offset) { Text($1).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
            }
            .accessibilityHidden(true)
            VStack(spacing: 1) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) { ForEach(0..<7, id: \.self) { i in if let d = week[i] { cell(d, now, weeks.count) } else { Color.clear.frame(maxWidth: .infinity).frame(height: 1) } } }
                }
            }
        }
    }
    private var symbols: [String] { var c = calendar; c.locale = locale; return c.veryShortStandaloneWeekdaySymbols }
    private func cell(_ d: Date, _ now: Date, _ weeks: Int) -> some View {
        let isToday = calendar.isDate(d, inSameDayAs: now), chosen = m.day.map { calendar.isDate($0, inSameDayAs: d) } == true, busy = !m.on(d).isEmpty
        // Sechs Wochen müssen in dieselbe Höhe passen wie fünf.
        let side: CGFloat = weeks > 5 ? 16 : 19
        return Button { m.pick(d) } label: {
            Text("\(calendar.component(.day, from: d))").font(.system(size: 10.5, weight: isToday || chosen ? .bold : .regular)).monospacedDigit()
                .foregroundStyle(isToday ? .white : .primary)
                .frame(width: side, height: side)
                .background(isToday ? AnyShapeStyle(.red) : chosen ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: Circle())
                .overlay(alignment: .bottom) { if busy { Circle().fill(isToday ? .white : .red).frame(width: 3, height: 3).offset(y: isToday ? -1 : 0.5) } }
                .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(text(d, .dateTime.weekday(.wide).day().month(.wide)) + (busy ? L(", has events", ", mit Terminen") : "")).accessibilityAddTraits(chosen ? .isSelected : [])
    }
    private func arrow(_ symbol: String, _ title: String, _ by: Int) -> some View {
        Button { m.turn(by) } label: { Image(systemName: symbol).font(.system(size: 9, weight: .bold)).frame(width: 18, height: 16).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(title)
    }

    @ViewBuilder private func list(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !narrow { Text(m.day.map { text($0, .dateTime.weekday(.wide).day().month(.abbreviated)) } ?? L("Coming up", "Nächste Termine")).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8) }
            switch m.access {
            case .allowed:
                let found = m.list(now)
                if found.isEmpty { Text(m.day == nil ? L("Nothing in the next two weeks.", "Nichts in den nächsten zwei Wochen.") : L("No events.", "Keine Termine.")).small() }
                else if tile { ScrollView { rows(found.prefix(20), now) }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never) }
                else { rows(found.prefix(narrow ? 3 : 4), now) }
            case .unknown:
                Text(L("MacKnife can show your next events here.", "Hier kann MacKnife deine nächsten Termine zeigen.")).small()
                Button(L("Allow …", "Erlauben …"), action: m.ask).buttonStyle(.borderedProminent).controlSize(.small)
            case .denied:
                Text(L("Calendar access is off.", "Der Zugriff auf den Kalender ist aus.")).small()
                Button(L("Open Settings", "Einstellungen öffnen"), action: m.ask).controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func rows(_ found: ArraySlice<Agenda.Event>, _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(found) { e in
                Button { m.open() } label: {
                    HStack(spacing: 7) {
                        Capsule().fill(e.color).frame(width: 3, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.title).font(.callout.weight(.medium)).lineLimit(1)
                            Text(when(e, now)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(L("Open Calendar", "Kalender öffnen"))
            }
        }
    }
    private func when(_ e: Agenda.Event, _ now: Date) -> String {
        let time = e.allDay ? L("all day", "ganztägig") : e.start <= now && e.end > now ? L("now, until \(AppLanguage.time(e.end))", "jetzt, bis \(AppLanguage.time(e.end))") : "\(AppLanguage.time(e.start)) – \(AppLanguage.time(e.end))"
        guard m.day == nil, e.start > now, !calendar.isDate(e.start, inSameDayAs: now) else { return time }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now).map { calendar.isDate(e.start, inSameDayAs: $0) } == true
        return (tomorrow ? L("Tomorrow", "Morgen") : text(e.start, .dateTime.weekday(.abbreviated).day().month(.abbreviated))) + ", " + time
    }
    private func text(_ d: Date, _ style: Date.FormatStyle) -> String { d.formatted(style.locale(locale)) }
}
