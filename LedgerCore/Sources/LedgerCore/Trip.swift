import Foundation

/// "going on goa trip", "started manali trip", "trip over", "back from trip".
/// Lines with a number are money entries ("goa trip hotel 5000"), never commands.
public enum TripCommand: Equatable, Sendable {
    case start(String)
    case end

    static let startWords: Set<String> = ["start", "started", "starting", "begin", "going", "shuru", "new"]
    static let endWords: Set<String> = ["end", "ended", "over", "finished", "khatam", "done", "back", "stop"]
    static let skip: Set<String> = startWords.union(["trip", "a", "the", "my", "to", "on", "for", "ho", "gaya", "gayi", "hai",
                                                     "kar", "do", "ki", "ka", "i", "am", "we", "are", "is", "our", "days",
                                                     "day", "nights", "night", "week", "weeks", "with", "family", "friends"])

    /// A new trip's name, kept apart from an earlier trip of the same name: "Goa", then "Goa (Dec 2026)".
    public static func uniqueName(_ name: String, existing: Set<String>, now: Date = Date()) -> String {
        guard existing.contains(name) else { return name }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MMM yyyy"
        let dated = "\(name) (\(f.string(from: now)))"
        var n = 2, candidate = dated
        while existing.contains(candidate) { candidate = "\(dated) \(n)"; n += 1 }
        return candidate
    }

    public static func parse(_ text: String) -> TripCommand? {
        // "for 3 days", "on 25th", "2 nights" describe the trip; any other number makes it a money entry.
        let plain = text.lowercased().replacing(#/\d+\s*(?:days?|nights?|din|raat|weeks?|st|nd|rd|th|people|log|of\s+us)(?![a-z])|\d{1,2}[-/]\d{1,2}(?:[-/]\d{2,4})?/#, with: " ")
        let words = plain.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard words.contains("trip"), !words.contains(where: { $0.first?.isNumber == true }) else { return nil }
        if words.contains(where: endWords.contains) { return .end }
        guard words.contains(where: startWords.contains) else { return nil }
        let name = words.filter { !skip.contains($0) }.map(\.capitalized).joined(separator: " ")
        return .start(name.isEmpty ? "Trip" : name)
    }
}

public extension Collection where Element == Entry {
    /// What you spent on a trip (your shares only; money lent to friends isn't your cost), optionally only inside a period.
    func spent(onTrip trip: String, in period: DateInterval? = nil) -> Decimal {
        filter { e in e.trip == trip && e.kind == .expense && (period.map { p in p.start <= e.date && e.date < p.end } ?? true) }
            .compactMap(\.amount).reduce(0, +)
    }
}
