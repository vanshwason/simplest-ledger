import Foundation

/// Shop names inside bank texts ("SWIGGY", "netflix"), so a fix you make once carries over and repeat payments show up.
public enum Shop {
    /// Bank-text words that aren't shops, on top of the refund list.
    static let boilerplate: Set<String> = ["sent", "paid", "spent", "using", "made", "purchase", "merchant", "limit", "avbl",
        "dated", "date", "time", "rupees", "alert", "alerts", "report", "fraud", "netbanking", "mobile", "help", "helpline",
        "care", "dial", "reply", "message", "ending", "linked", "value", "mandate", "autopay", "onwards", "immediately",
        "unauthorised", "unauthorized", "contact", "visit", "issue", "issued", "number", "total", "thank", "thanks", "team",
        "regards", "debit", "withdrawn", "withdrawal", "deducted", "charged", "transferred", "payment", "received", "update",
        "hsbc", "citi", "indusind", "sbicard", "rbl", "bandhan", "amex", "visa", "mastercard", "rupay", "wallet", "sbiinb",
        "dispute", "mob", "mobile", "banking", "net", "vpa", "acct", "dear", "user", "refno", "kindly", "beneficiary",
        "payee", "your", "card", "ending", "india", "pvt", "ltd", "limited", "private", "online", "convert"]

    /// "to VPA blinkit@ybl", "trf to UBER INDIA", "at AMAZON PAY IN", "; BLINKIT credited", "Info: BIL*ONL*ELECTRICITY":
    /// "on 20-Nov-26 on YOUTUBE CYBS" (ICICI cards): where a bank text names who was paid. The rest of a bank text is the bank's own wording.
    static let payeeRegex = try! Regex(#"([a-z][\w.\-]*)@[a-z]+|(?:\bto|\bat|\btowards|\binfo:?|\bfrom|\bfor)\s+(?:vpa\s+)?([a-z][\w&*.\-]*(?:\s+[a-z][\w&*.\-]*){0,2})|;\s*([a-z][\w ]{2,30}?)\s+credited|\d-[a-z]{3}-\d{2,4}\s+on\s+([a-z][\w&*.\-]*(?:\s+[a-z][\w&*.\-]*){0,2})"#).ignoresCase()

    /// Letter-only words that can name a shop. Reference numbers are left out: they never repeat.
    /// In a bank text only the payee counts, so "Dear UPI user … Refno" never ties two different shops together.
    public static func words(_ text: String) -> Set<String> {
        let lower = text.lowercased()
        let bank = lower.contains("a/c") || lower.contains("acct") || lower.contains(" acc ") || ["account", "card", "upi", "vpa", "refno"].contains { lower.contains($0) }
        let source = bank ? lower.matches(of: payeeRegex).map { m in
            (1...4).compactMap { i in m.output[i].substring.map(String.init) }.joined(separator: " ")
        }.joined(separator: " ") : text
        return Refund.marks(source).filter { $0.allSatisfy(\.isLetter) && !boilerplate.contains($0) }
    }

    /// Who a bank text says was paid, for showing in the list instead of the SMS's start: "blinkit", "UBER INDIA".
    public static func payee(_ text: String) -> String? {
        let lower = text.lowercased()
        for m in lower.matches(of: payeeRegex) {
            for i in 1...4 {
                guard let found = m.output[i].substring else { continue }
                // "at MYNTRA on 22-11", "towards AMAZON using ICICI": the name ends there.
                let all = found.split(separator: " ").drop { ["your", "the", "my"].contains($0) } // "for your Swiggy order"
                let name = all.dropFirst().firstIndex { ["on", "via", "using", "from", "for", "avl", "order"].contains($0) }.map { all[..<$0] } ?? all
                let phrase = name.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                // "TATA1MGHEALTHCARE", "ONE97COMMUNICATIONS": a name with digits in it, not a reference number.
                let mixed = phrase.prefix { $0.isLetter }.count >= 3 && phrase.split(separator: " ")[0].contains(where: \.isNumber)
                if mixed || !words(phrase).isEmpty { return phrase.capitalized }
            }
        }
        return nil
    }

    /// Words seen on entries of 3 or more categories are part of the bank's wording, not a shop.
    static func generic(in entries: [Entry]) -> Set<String> {
        var cats: [String: Set<String>] = [:]
        for e in entries { for w in words(e.raw) { cats[w, default: []].insert(e.category) } }
        return Set(cats.filter { $0.value.count >= 3 }.keys)
    }

    /// The category you last gave this kind of entry from the same shop, if any.
    public static func lastCategory(for entry: Entry, in entries: [Entry]) -> String? {
        let mine = words(entry.raw).subtracting(generic(in: entries))
        guard !mine.isEmpty else { return nil }
        return entries.filter { $0.id != entry.id && $0.kind == entry.kind && !$0.category.isEmpty && $0.category != "Other"
                                && !mine.isDisjoint(with: words($0.raw)) }
            .max { $0.date < $1.date }?.category
    }
}

/// Payments that come back every month: subscriptions, rent, SIPs, EMIs.
public enum Recurring {
    public struct Item: Identifiable, Equatable, Sendable {
        public let name: String, amount: Decimal, next: Date
        public var id: String { name }
    }

    /// The same shop at least 3 times, 25–35 days apart, each amount within 10% of the latest. Newest amount, next date guessed.
    public static func find(in entries: [Entry]) -> [Item] {
        let spends = entries.filter { $0.kind == .expense && ($0.amount ?? 0) > 0 }
        var byWord: [String: [Entry]] = [:]
        for e in spends { for w in words(e) { byWord[w, default: []].append(e) } }
        var seen = Set<UUID>(), items: [Item] = []
        // The rarest word first, so "netflix" names the payment rather than the bank's name in the same text.
        for (word, list) in byWord.sorted(by: { ($0.value.count, $0.key) < ($1.value.count, $1.key) }) {
            let last = Array(list.sorted { $0.date < $1.date }.suffix(3))
            guard last.count == 3, let latest = last.last, let amount = latest.amount, !seen.contains(latest.id) else { continue }
            let gaps = zip(last, last.dropFirst()).map { $1.date.timeIntervalSince($0.date) / 86_400 }
            guard gaps.allSatisfy({ (25...35).contains($0) }),
                  last.allSatisfy({ abs(($0.amount ?? 0) - amount) <= amount / 10 }) else { continue }
            seen.insert(latest.id)
            let gap = gaps.reduce(0, +) / Double(gaps.count)
            items.append(Item(name: word.prefix(1).uppercased() + word.dropFirst(), amount: amount,
                              next: latest.date.addingTimeInterval(gap * 86_400)))
        }
        return items.sorted { $0.next < $1.next }
    }

    /// Typed entries ("netflix 649") have no bank wording, so their words count too.
    static func words(_ e: Entry) -> Set<String> { Shop.words(e.raw + " " + e.note) }
}
