import Foundation

/// Wie lange der Mac wach bleibt und wann sicherheitshalber Schluss ist.
public enum AwakeDuration: Hashable, Sendable {
    case minutes(Int), forever
    public static let choices: [AwakeDuration] = [15, 30, 60, 120, 240, 480].map(AwakeDuration.minutes) + [.forever]
    public var title: String {
        switch self {
        case .forever: return "∞"
        case .minutes(let m): return m < 60 ? "\(m)m" : "\(m / 60)h"
        }
    }
    public func end(from now: Date) -> Date? {
        if case .minutes(let m) = self { return now.addingTimeInterval(Double(m) * 60) }
        return nil
    }
}

public enum KeepAwakePlan {
    /// „Bis 8:00“ meint die nächste 8:00 Uhr, notfalls morgen.
    public static func next(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
    }

    public enum Stop: Equatable, Sendable { case time, battery, heat }
    public static let lowBattery = 0.1

    /// `lidClosed`: Zugeklappt kann der Mac Wärme schlechter abgeben, deshalb dort früher abbrechen.
    public static func stop(now: Date, end: Date?, lidClosed: Bool, battery: Double?, plugged: Bool, heat: ProcessInfo.ThermalState) -> Stop? {
        if let end, now >= end { return .time }
        if let battery, !plugged, battery <= lowBattery { return .battery }
        if heat == .critical || lidClosed && heat == .serious { return .heat }
        return nil
    }

    /// „1:05 h“ oder „4:30“.
    public static func left(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d h", s / 3600, s % 3600 / 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
