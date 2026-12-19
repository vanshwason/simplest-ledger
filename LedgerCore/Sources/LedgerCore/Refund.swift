import Foundation

/// A refund or reversal SMS lowers the purchase it belongs to instead of counting as new money in.
public enum Refund {
    public static let question = "Which purchase was this refund for?"
    /// Words every bank text shares, so they can't tell purchases apart.
    static let common: Set<String> = [
        "refund", "refunded", "reversed", "reversal", "credited", "debited", "your", "with", "from", "been", "have",
        "this", "that", "for", "the", "account", "bank", "card", "credit", "debit", "transaction", "txn", "upi",
        "vpa", "failed", "amount", "available", "balance", "bal", "towards", "against", "dear", "customer", "info",
        "ref", "hdfc", "icici", "axis", "kotak", "yes", "idfc", "federal", "canara", "union", "baroda", "india",
        "state", "first", "paytm", "payments", "call", "not", "you", "done", "days", "will", "within", "sms",
        "block", "never",
        "share", "anyone", "otp", "otps", "pin", "secret", "disclose", "user", "refno", "back", "order", "orders",
        "business", "processed", "reflect", "reflected", "shortly", "working", "using", "spent", "sent", "thru",
        "through", "inr", "rupees", "valid", "details", "please", "contact", "immediately", "report", "fraud",
        "here", "issued", "limit", "avbl", "avl", "lmt", "has", "was", "are", "next", "statement", "visit", "www",
        "http", "https"]
    /// Other spellings of a shop: "AMZN MKTP", "AMAZONPAY", "amazonupi", "Amazon.in".
    static let aliases = ["amzn": "amazon", "amazonpay": "amazon", "amazonupi": "amazon", "flipkartpay": "flipkart",
                          "zomatoltd": "zomato", "swiggyinstamart": "swiggy"]

    public static func isRefund(_ e: Entry) -> Bool {
        e.kind == .income && e.amount != nil && RuleParser.isRefund(e.raw)
    }

    /// Shop names and long reference numbers: what ties a refund to its purchase.
    /// Phone and helpline numbers (1800…, 10-digit mobiles) are left out: every text from that bank has them.
    static func marks(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).compactMap { w -> String? in
            if w.allSatisfy(\.isLetter) { return w.count >= 4 && !common.contains(w) ? aliases[w] ?? w : nil }
            guard w.allSatisfy(\.isNumber), w.count >= 8, !w.hasPrefix("1800"), !(w.count == 10 && "6789".contains(w.first!)) else { return nil }
            return w
        })
    }

    /// Two sets of marks name the same shop: a shared word, or one long name inside another ("amazon" / "amazonseller").
    static func sameShop(_ a: Set<String>, _ b: Set<String>) -> Bool {
        if !a.isDisjoint(with: b) { return true }
        return a.contains { x in x.count >= 5 && x.allSatisfy(\.isLetter) && b.contains { y in
            y.count >= 5 && y.allSatisfy(\.isLetter) && (x.hasPrefix(y) || y.hasPrefix(x)) } }
    }

    /// What a purchase came to before any split or refund: friends' shares and earlier refunds still count.
    static func size(_ e: Entry) -> Decimal { e.splitTotal ?? e.amount ?? 0 }

    /// Expenses from the 60 days before that are at least the refund, newest first.
    /// A purchase on a different card or account than the refund names is never one.
    public static func candidates(for refund: Entry, in entries: [Entry]) -> [Entry] {
        guard let amount = refund.amount else { return [] }
        let start = refund.date.addingTimeInterval(-60 * 86_400), card = card(refund.raw)
        return entries.filter { $0.kind == .expense && $0.id != refund.id && size($0) >= amount
            && $0.date >= start && $0.date <= refund.date.addingTimeInterval(60)
            && (card == nil || self.card($0.raw) == nil || self.card($0.raw) == card) }
            .sorted { $0.date > $1.date }
    }

    /// The purchase, when it's clear: the only one sharing a shop name or reference, else the only one with the same amount.
    public static func match(for refund: Entry, in entries: [Entry]) -> Entry? {
        let all = candidates(for: refund, in: entries), mine = marks(refund.raw), card = card(refund.raw)
        let named = all.filter { sameShop(mine, marks($0.raw + " " + $0.note)) }
        if named.count == 1 { return named[0] }
        var pool = named.isEmpty ? all : named
        // Several from the same shop: the same card or account narrows it, then the same amount.
        if let card {
            let onCard = pool.filter { self.card($0.raw) == card }
            if onCard.count == 1 { return onCard[0] }
            if !onCard.isEmpty { pool = onCard }
        }
        let same = pool.filter { size($0) == refund.amount || $0.amount == refund.amount }
        return same.count == 1 ? same[0] : nil
    }

    /// Last 4 digits of the card or account: "XX5003", "**1234", "...4821", "ending 1007", "ending in 1007", "ending with 4321".
    static let cardRegex = try! Regex(#"(?:[x*]+|\.{2,}|ending(?:\s+(?:in|with))?\s*|a/c\s*(?:no\.?\s*)?)(\d{4})\b"#).ignoresCase()
    /// The last 4 digits of the card or account a bank text names.
    public static func card(_ text: String) -> String? {
        guard let m = text.firstMatch(of: cardRegex), let d = m.output[1].substring else { return nil }
        return String(d)
    }

    /// A refund already counted: the same text delivered again within 10 minutes, or the same amount for the same
    /// shop or card within 10 days (Amazon's "refund processed" and then the bank's "credited").
    /// The purchase it was taken off, or nil when it's new.
    public static func repeatOf(_ refund: Entry, in entries: [Entry]) -> Entry? {
        guard let amount = refund.amount else { return nil }
        let mine = marks(refund.raw), card = card(refund.raw)
        return entries.first { p in
            (p.refunds ?? []).contains { r in
                let gap = abs(r.date.timeIntervalSince(refund.date))
                if r.text == refund.raw { return gap <= 600 }
                return r.amount == amount && gap <= 10 * 86_400
                    && (sameShop(mine, marks(r.text)) || (card != nil && self.card(r.text) == card))
            }
        }
    }

    static let replyStopWords: Set<String> = ["the", "for", "was", "one", "it", "its", "this", "that", "order", "from",
                                               "purchase", "refund", "of", "on", "my", "a", "an", "and", "to", "in"]

    /// A typed answer to "Which purchase was this refund for?" ("the amazon one"): the purchase whose shop it names.
    /// Whole words only, so "the" never matches "Other". nil when nothing or more than one purchase fits.
    public static func pick(_ reply: String, among candidates: [Entry]) -> Entry? {
        let words = Set(reply.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { $0.count >= 3 && !replyStopWords.contains($0) }.map { aliases[$0] ?? $0 })
        guard !words.isEmpty else { return nil }
        let hits = candidates.filter { c in
            let theirs = Set(c.raw.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
                .map { aliases[$0] ?? $0 } + [c.category.lowercased()])
            return sameShop(words, theirs)
        }
        return hits.count == 1 ? hits[0] : nil
    }

    /// The purchase with the refund taken off and the refund message kept under it.
    /// On a split bill the refund is shared the way the bill was: your part comes off your share.
    public static func apply(_ refund: Entry, to purchase: Entry) -> Entry {
        var p = purchase
        let back = refund.amount ?? 0
        if let total = p.splitTotal, total > 0 {
            let mine = min(back * (p.amount ?? 0) / total, p.amount ?? 0)
            p.amount = max(0, (p.amount ?? 0) - mine)
            p.splitTotal = max(0, total - back)
            p.refunded = (p.refunded ?? 0) + mine
        } else {
            p.amount = max(0, (p.amount ?? 0) - back)
            p.refunded = (p.refunded ?? 0) + back
        }
        p.refunds = (p.refunds ?? []) + [Entry.RefundNote(date: refund.date, amount: back, text: refund.raw)]
        p.raw += "\n\nRefund: " + refund.raw
        if p.question == "How much was it?" { p.question = p.missingInfo() }
        return p
    }

    /// Friends' "Lent" shares of a split bill, lowered by their part of the refund.
    public static func spread(_ refund: Entry, over owed: [Entry], total: Decimal) -> [Entry] {
        guard total > 0, let back = refund.amount else { return owed }
        return owed.map { e in
            var e = e
            e.amount = max(0, (e.amount ?? 0) - back * (e.amount ?? 0) / total)
            return e
        }
    }
}
