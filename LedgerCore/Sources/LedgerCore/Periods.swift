import Foundation

/// The home list's headings: months, and inside each the 1st to 10th, 11th to 20th, and 21st to the end.
public enum Periods {
    public struct Part: Identifiable, Equatable, Sendable {
        public let id: String, from: Int, to: Int
        public var entries: [Entry]
    }
    public struct Month: Identifiable, Equatable, Sendable {
        public let id: String, start: Date
        /// Spent in the ledger's own currency, like the statement's total.
        public var spent: Decimal = 0
        public var parts: [Part] = []
    }

    /// Keeps the order it's given (the ledger's newest first). Only months and parts with entries appear.
    public static func months(_ entries: [Entry], calendar: Calendar = .current) -> [Month] {
        var months: [Month] = [], monthAt: [String: Int] = [:]
        let own = Currency.current.code
        for e in entries {
            let c = calendar.dateComponents([.year, .month, .day], from: e.date)
            let key = "\(c.year ?? 0)-\(c.month ?? 0)", third = min(((c.day ?? 1) - 1) / 10, 2)
            let m: Int
            if let found = monthAt[key] { m = found } else {
                m = months.count; monthAt[key] = m
                months.append(Month(id: key, start: calendar.dateInterval(of: .month, for: e.date)?.start ?? e.date))
            }
            if e.kind == .expense, e.currency == nil || e.currency == own { months[m].spent += e.amount ?? 0 }
            let id = "\(key)-\(third)"
            if let p = months[m].parts.firstIndex(where: { $0.id == id }) { months[m].parts[p].entries.append(e) } else {
                let last = calendar.range(of: .day, in: .month, for: e.date)?.count ?? 31
                months[m].parts.append(Part(id: id, from: third * 10 + 1, to: third == 2 ? last : third * 10 + 10, entries: [e]))
            }
        }
        return months
    }
}
