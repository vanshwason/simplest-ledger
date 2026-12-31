import Foundation

/// The same amount in the same currency, before any split or refund.
func sameMoney(_ a: Entry, _ b: Entry) -> Bool {
    let own = Currency.current.code
    return Refund.size(a) > 0 && Refund.size(a) == Refund.size(b) && (a.currency ?? own) == (b.currency ?? own)
}

func gap(_ a: Entry, _ b: Entry) -> TimeInterval { abs(a.date.timeIntervalSince(b.date)) }

/// One payment told twice: Swiggy's "paid" and then your bank's "debited".
public enum Same {
    static let window: TimeInterval = 30 * 60

    /// The entry a new SMS is a second telling of, or nil when it's a payment of its own.
    public static func payment(_ new: Entry, in entries: [Entry]) -> Entry? {
        guard new.source == "sms", new.kind != .transfer else { return nil }
        return entries.filter { e in
            e.id != new.id && e.source == "sms" && e.kind != .transfer && e.kind.isIn == new.kind.isIn
                && gap(e, new) <= window && sameMoney(e, new) && Refund.isRefund(e) == Refund.isRefund(new)
                && e.texts.allSatisfy { !differ($0, new.raw) }
        }.min { gap($0, new) < gap($1, new) }
    }

    /// Proof that two texts are about two payments.
    static func differ(_ a: String, _ b: String) -> Bool {
        let ra = Account.refs(in: a), rb = Account.refs(in: b)
        if !ra.isEmpty && !rb.isEmpty { return ra.isDisjoint(with: rb) }
        // The same wording is one sender telling you about another payment: two Uber rides, the same fare.
        if a.lowercased().filter(\.isLetter) == b.lowercased().filter(\.isLetter) { return true }
        if let x = Account.named(in: a).own, let y = Account.named(in: b).own {
            return x != y || !Refund.sameShop(Shop.words(a), Shop.words(b))
        }
        // Two shop texts, no bank: only the same shop can be the same payment.
        if Account.named(in: a).own == nil, Account.named(in: b).own == nil, Shop.payee(a) != nil, Shop.payee(b) != nil {
            return !Refund.sameShop(Shop.words(a), Shop.words(b))
        }
        return false
    }

    /// The first entry stays, keeps the second text under it, and takes what it was missing.
    public static func merged(_ first: Entry, with second: Entry) -> Entry {
        var e = first
        let asked = !first.question.isEmpty && first.question == first.missingInfo()
        e.keep(second)
        if ["", "Other", "Income"].contains(e.category), !["", "Other"].contains(second.category) { e.category = second.category }
        if e.method.isEmpty { e.method = second.method }
        if e.refundFor == nil { e.refundFor = second.refundFor }
        // Asked for what the second text brought, or whether it was real: a bank's text settles both.
        if asked || e.question == MessageFilter.unknownSenderQuestion { e.question = e.missingInfo() }
        if e.question.isEmpty, second.question == Refund.question { e.question = second.question }
        return e
    }
}

/// Money moved between your own accounts: out of one, into another, neither spent nor received.
public enum Transfer {
    static let sureWindow: TimeInterval = 24 * 3600, likelyWindow: TimeInterval = 3 * 3600, billWindow: TimeInterval = 48 * 3600

    /// The other half of a transfer, when a new SMS completes one.
    public static func match(_ new: Entry, in entries: [Entry]) -> Entry? {
        guard isHalf(new) else { return nil }
        return entries.filter { e in
            e.id != new.id && isHalf(e) && e.kind != new.kind && sameMoney(e, new)
                && (new.kind == .expense ? linked(out: new, in: e) : linked(out: e, in: new))
        }.min { gap($0, new) < gap($1, new) }
    }

    static func isHalf(_ e: Entry) -> Bool {
        e.source == "sms" && (e.kind == .expense || e.kind == .income) && e.splitTotal == nil && e.refunded == nil
            && !e.texts.contains { RuleParser.isRefund($0) || !words($0).isDisjoint(with: ["salary", "interest", "dividend", "cashback"]) }
    }

    static func words(_ text: String) -> Set<String> { MessageFilter.words(text.lowercased()) }

    static func linked(out: Entry, in into: Entry) -> Bool {
        let a = Account.named(in: out), b = Account.named(in: into)
        guard let from = a.own, let to = b.own, from != to, gap(out, into) <= sureWindow else { return false }
        let ra = out.texts.reduce(into: Set<String>()) { $0.formUnion(Account.refs(in: $1)) }
        let rb = into.texts.reduce(into: Set<String>()) { $0.formUnion(Account.refs(in: $1)) }
        if !ra.isDisjoint(with: rb) { return true } // both banks quote the same reference
        // A text that names the other account settles it: yours, or somebody else's.
        if let o = a.other, !Account.same(o, to) { return false }
        if let o = b.other, !Account.same(o, from) { return false }
        if a.other != nil || b.other != nil { return true }
        guard ra.isEmpty || rb.isEmpty else { return false }
        return gap(out, into) <= likelyWindow && !out.texts.contains(where: isShopping)
    }

    /// A card or shop payment can't be half of a transfer, even if a friend sends you the same amount an hour later.
    static func isShopping(_ text: String) -> Bool {
        !words(text).isDisjoint(with: ["spent", "purchase", "card", "withdrawn", "atm", "autopay", "mandate", "merchant"])
            || Shop.payee(text).map { RuleParser.category(ofName: $0) != nil } == true
    }

    /// A bank debit that paid a card's bill. The card's own spends are already counted, so the bill isn't spending again.
    /// `bill` is the card's "payment received" text, read as money in.
    public static func paid(_ bill: Entry, in entries: [Entry]) -> Entry? {
        entries.filter { paysBill($0, bill) }.min { gap($0, bill) < gap($1, bill) }
    }

    public static func paysBill(_ out: Entry, _ bill: Entry) -> Bool {
        guard isHalf(out), out.kind == .expense, sameMoney(out, bill), gap(out, bill) <= billWindow,
              let from = Account.named(in: out).own, from != Account.named(in: bill).own else { return false }
        return !out.texts.contains { !words($0).isDisjoint(with: ["spent", "purchase", "withdrawn", "atm"]) }
    }

    public static func merged(_ first: Entry, with second: Entry) -> Entry {
        var e = first
        e.keep(second)
        e.kind = .transfer; e.question = ""; e.refundFor = nil
        return e
    }

    /// "••416 → ••2416": where the money went, when both texts say.
    public static func route(_ e: Entry) -> String? {
        guard e.kind == .transfer, let half = e.also?.last,
              let mine = Account.named(in: e.raw).own, let its = Account.named(in: half.raw).own else { return nil }
        return half.kind.isIn ? "••\(mine) → ••\(its)" : "••\(its) → ••\(mine)"
    }
}

extension Entry {
    /// Its own text and any second telling kept under it.
    public var texts: [String] { [raw] + (also ?? []).map(\.raw) }

    mutating func keep(_ second: Entry) {
        var s = second
        let more = s.also ?? []
        s.also = nil
        also = (also ?? []) + more + [s] // the last one is the other half of a transfer
    }

    /// Undoes a merge: "these are two payments" or "not a transfer". Everything that was kept becomes its own entry again.
    public func separated() -> [Entry] {
        guard var kept = also, let last = kept.last else { return [self] }
        var e = self
        guard kind == .transfer else { e.also = nil; return [e] + kept }
        kept.removeLast()
        e.kind = last.kind.isIn ? .expense : .income
        e.also = kept.isEmpty ? nil : kept
        return [e, last]
    }
}
