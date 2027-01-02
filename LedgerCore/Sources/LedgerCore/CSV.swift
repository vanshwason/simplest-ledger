import Foundation

/// Backup format. Opens in Google Sheets, Numbers and Excel.
public enum CSV {
    public struct BadRow: LocalizedError {
        public let line: Int, problem: String
        public var errorDescription: String? { "CSV line \(line): \(problem). Nothing was imported." }
    }

    static let header = ["id", "date", "amount", "kind", "category", "method", "person", "note", "question", "raw",
                         "split_total", "split_of", "trip", "source", "refunded", "currency", "refunds", "also", "picked"]

    /// Starts with a byte-order mark so Excel reads ₹ and Hindi as UTF-8 (Numbers and Sheets ignore it).
    public static func encode(_ entries: [Entry]) -> String {
        let iso = ISO8601DateFormatter()
        var out = "\u{FEFF}" + header.joined(separator: ",") + "\n"
        let json = JSONEncoder()
        json.dateEncodingStrategy = .iso8601
        for e in entries {
            let text = [e.category, e.method, e.person, e.note, e.question, e.raw].map(defuse)
            let refunds = e.refunds.flatMap { try? json.encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let also = e.also.flatMap { try? json.encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let fields = [e.id.uuidString, iso.string(from: e.date), e.amount.map { "\($0)" } ?? "", e.kind.rawValue] + text
                + [e.splitTotal.map { "\($0)" } ?? "", e.splitOf?.uuidString ?? "", defuse(e.trip ?? ""), defuse(e.source ?? ""),
                   e.refunded.map { "\($0)" } ?? "", e.currency ?? "", refunds, also, e.picked == true ? "1" : ""]
            out += fields.map(quote).joined(separator: ",") + "\n"
        }
        return out
    }

    /// "1500", "1,500", "₹1,500.50" (a backup edited in a spreadsheet): the number, or nil if it isn't one.
    static func number(_ text: String) -> Decimal? {
        let digits = text.replacingOccurrences(of: ",", with: "").filter { !$0.isWhitespace && !"₹$€£¥".contains($0) }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              digits.filter({ $0 == "." }).count <= 1 else { return nil }
        return Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX"))
    }

    public static func decode(_ text: String) throws -> [Entry] {
        let all = rows(text).filter { $0 != [""] }
        guard let head = all.first else { return [] }
        let trim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}"))
        let index = Dictionary(head.enumerated().map { ($1.trimmingCharacters(in: trim).lowercased(), $0) },
                               uniquingKeysWith: { first, _ in first })
        let iso = ISO8601DateFormatter()
        return try all.dropFirst().enumerated().map { n, row in
            func value(_ key: String) -> String { restore(index[key].flatMap { $0 < row.count ? row[$0] : nil } ?? "") }
            let line = n + 2
            guard let date = iso.date(from: value("date")) else { throw BadRow(line: line, problem: "bad date '\(value("date"))'") }
            guard let kind = Kind(rawValue: value("kind")) else { throw BadRow(line: line, problem: "bad kind '\(value("kind"))'") }
            let amountText = value("amount")
            let amount = amountText.isEmpty ? nil : number(amountText)
            if !amountText.isEmpty && amount == nil { throw BadRow(line: line, problem: "bad amount '\(amountText)'") }
            var entry = Entry(id: UUID(uuidString: value("id")) ?? UUID(), date: date, raw: value("raw"), amount: amount,
                              kind: kind, category: value("category"), method: value("method"), person: value("person"),
                              note: value("note"), question: value("question"))
            entry.splitTotal = number(value("split_total"))
            entry.refunded = number(value("refunded"))
            entry.currency = value("currency").isEmpty ? nil : value("currency")
            let json = JSONDecoder()
            json.dateDecodingStrategy = .iso8601
            entry.refunds = value("refunds").data(using: .utf8).flatMap { try? json.decode([Entry.RefundNote].self, from: $0) }
            entry.also = value("also").data(using: .utf8).flatMap { try? json.decode([Entry].self, from: $0) }
            entry.picked = value("picked") == "1" ? true : nil
            entry.splitOf = UUID(uuidString: value("split_of"))
            entry.trip = value("trip").isEmpty ? nil : value("trip")
            entry.source = value("source").isEmpty ? nil : value("source")
            return entry
        }
    }

    // An SMS like "=HYPERLINK(...)" would run as a formula when the backup is opened in Excel or Sheets.
    // Full-width ＝＋－＠ too: some spreadsheets read them as the ASCII ones.
    static let formulaStarts: Set<Character> = ["=", "+", "-", "@", "\t", "\r", "＝", "＋", "－", "＠"]
    static func defused(_ s: Substring) -> Bool { s.first.map(formulaStarts.contains) == true }
    /// A quote is added before a formula start, and before your own leading quote that precedes one,
    /// so restoring removes exactly one quote and "'+91 seat" comes back as you typed it.
    static func defuse(_ s: String) -> String {
        defused(s[...]) || (s.first == "'" && defused(s.dropFirst().drop { $0 == "'" })) ? "'" + s : s
    }
    static func restore(_ s: String) -> String {
        s.first == "'" && (defused(s.dropFirst()) || (s.dropFirst().first == "'" && defused(s.dropFirst().drop { $0 == "'" })))
            ? String(s.dropFirst()) : s
    }

    static func quote(_ s: String) -> String {
        // Scalars, not Characters: "\r\n" is one Character that isn't "\n".
        s.unicodeScalars.contains(where: { ",\"\n\r".unicodeScalars.contains($0) })
            ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    /// Walks the text's scalars once (no copy of the whole file into Characters).
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = String.UnicodeScalarView(), inQuotes = false
        let scalars = text.unicodeScalars
        var i = scalars.startIndex
        func endField() { row.append(String(field)); field = String.UnicodeScalarView() }
        while i < scalars.endIndex {
            let c = scalars[i]
            let next = scalars.index(after: i)
            if inQuotes {
                if c == "\"" {
                    if next < scalars.endIndex && scalars[next] == "\"" { field.append("\""); i = next } else { inQuotes = false }
                } else { field.append(c) }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": endField()
                case "\r", "\n":
                    endField(); rows.append(row); row = []
                    if c == "\r", next < scalars.endIndex, scalars[next] == "\n" { i = next }
                default: field.append(c)
                }
            }
            i = scalars.index(after: i)
        }
        if !field.isEmpty || !row.isEmpty { endField(); rows.append(row) }
        return rows
    }
}
