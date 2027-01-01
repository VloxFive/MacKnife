import Foundation

/// Tage eines Monats in Wochen, so wie ein Kalenderblatt sie zeigt.
public enum MonthGrid {
    /// Tage aus dem vorigen oder nächsten Monat sind nil.
    public static func weeks(of date: Date, _ calendar: Calendar = .current) -> [[Date?]] {
        guard let month = calendar.dateInterval(of: .month, for: date), let count = calendar.range(of: .day, in: .month, for: date)?.count else { return [] }
        let lead = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: lead)
        days += (0..<count).map { calendar.date(byAdding: .day, value: $0, to: month.start) }
        while days.count % 7 != 0 { days.append(nil) }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<$0 + 7]) }
    }
    /// Wochentage ab dem ersten Tag der Woche.
    public static func order(_ symbols: [String], _ calendar: Calendar = .current) -> [String] {
        let i = calendar.firstWeekday - 1
        return symbols.indices.contains(i) ? Array(symbols[i...] + symbols[..<i]) : symbols
    }
}
