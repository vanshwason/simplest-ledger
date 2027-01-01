import Foundation

/// The accounts and reference numbers a bank text names.
public enum Account {
    /// "XX2416", "*4821", "...4821", "a/c no. XXXXXXX8598", "ending 1007", "Card XX5003", "535xxxx2416". The x's must start
    /// a word or follow the account's first digits, so "BIL*123456" (a bill number) isn't an account.
    static let maskRegex = try! Regex(#"(?:(?:^|[^a-z0-9*])(?:[x*]+|\d{2,6}[x*]{2,})|\.{2,}|ending(?:\s+(?:in|with))?\s*|(?:a/c|acct?|card)\s*(?:no\.?\s*)?[x*]+|a/c\s*(?:no\.?\s*)?)(\d{3,})\b"#).ignoresCase()
    static let refRegex = try! Regex(#"\b(?:ref(?:no|erence)?|rrn|utr)\b[^\d]{0,12}(\d{6,})"#).ignoresCase()

    /// `own` comes first in every bank text ("Your a/c XX2416 is debited … credited to a/c XX1614"); `other` is who it moved with.
    public static func named(in text: String) -> (own: String?, other: String?) {
        var seen: [String] = []
        for m in text.matches(of: maskRegex) {
            if let d = m.output[1].substring.map(String.init), !seen.contains(d) { seen.append(d) }
        }
        return (seen.first, seen.count > 1 ? seen[1] : nil)
    }

    static func named(in entry: Entry) -> (own: String?, other: String?) {
        entry.texts.lazy.map { named(in: $0) }.first { $0.own != nil } ?? (nil, nil)
    }

    static func refs(in text: String) -> Set<String> {
        Set(text.matches(of: refRegex).compactMap { $0.output[1].substring.map(String.init) })
    }

    /// Banks show 3 to 6 digits of the same account: "416" and "2416" can be one.
    static func same(_ a: String, _ b: String) -> Bool { a.hasSuffix(b) || b.hasSuffix(a) }
}
