import Foundation

public enum Kind: String, Codable, CaseIterable, Sendable {
    case expense, income, lent, borrowed
    case repaidToMe = "repaid_to_me"
    case repaidByMe = "repaid_by_me"
    case transfer

    public var label: String {
        switch self {
        case .expense: return "Spent"
        case .income: return "Received"
        case .lent: return "Lent"
        case .borrowed: return "Borrowed"
        case .repaidToMe: return "Got back"
        case .repaidByMe: return "Paid back"
        case .transfer: return "Transfer"
        }
    }

    /// Money coming into your pocket.
    public var isIn: Bool { self == .income || self == .borrowed || self == .repaidToMe }

    /// Money leaving your pocket. Moving it between your own accounts is neither in nor out.
    public var isOut: Bool { !isIn && self != .transfer }

    /// Kinds that only make sense with another person.
    public var needsPerson: Bool { self == .lent || self == .borrowed || self == .repaidToMe || self == .repaidByMe }
}

public struct Entry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    /// Exactly what you typed.
    public var raw: String
    public var amount: Decimal?
    public var kind: Kind
    public var category: String
    public var method: String
    public var person: String
    public var note: String
    /// Non-empty while the entry needs more input from you.
    public var question: String
    /// Set on an expense you split: the full bill before your share was taken out.
    public var splitTotal: Decimal?
    /// Set on the "they owe you" entries a split creates, pointing at the split expense.
    public var splitOf: UUID?
    /// Trip the entry belongs to, e.g. "Goa". Optional so ledgers saved before trips still load.
    public var trip: String?
    /// Where it came from when not typed: "sms" for the bank SMS automation.
    public var source: String?
    /// Total refunded on a purchase so far; `amount` is what's left. Optional so older ledgers load.
    public var refunded: Decimal?
    /// Each refund taken off this purchase, so a repeat of one isn't counted twice.
    public var refunds: [RefundNote]?
    /// On a refund waiting in Needs input: the purchase it most likely came off, suggested for one-tap Apply.
    public var refundFor: UUID?
    /// Currency of the amount, e.g. "USD". nil means the ledger's own currency (entries saved before currencies).
    public var currency: String?
    /// Other SMS about the same payment, or the other half of a transfer, kept whole so a merge can be undone.
    public var also: [Entry]?
    /// You chose this category yourself. Only these teach the app about later messages; its own guesses never do.
    public var picked: Bool?

    public struct RefundNote: Codable, Equatable, Sendable {
        public var date: Date, amount: Decimal, text: String
        public init(date: Date, amount: Decimal, text: String) { self.date = date; self.amount = amount; self.text = text }
    }

    public var needsInput: Bool { !question.isEmpty }

    /// What to show: your words, or the English version when you typed or dictated in another script (e.g. Hindi).
    public var displayText: String {
        let nonLatin = raw.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value >= 0x250 }
        return nonLatin && !note.isEmpty ? note : raw
    }

    public init(id: UUID = UUID(), date: Date, raw: String, amount: Decimal?, kind: Kind = .expense,
                category: String = "Other", method: String = "", person: String = "", note: String = "",
                question: String = "") {
        self.id = id; self.date = date; self.raw = raw; self.amount = amount; self.kind = kind
        self.category = category; self.method = method; self.person = person; self.note = note
        self.question = question
    }

    /// Your reply to "needs input" ("groceries for home", "lent it to Rahul"), read as `info`, fills in what was missing.
    /// The bank's amount and method stay unless the entry had none.
    public func answered(_ reply: String, info: Entry) -> Entry {
        var e = self
        if e.amount == nil { e.amount = info.amount }
        if info.kind.needsPerson { e.kind = info.kind }
        if info.category != "Other" && !info.category.isEmpty { e.category = info.category; e.picked = true }
        if e.method.isEmpty { e.method = info.method }
        if !info.person.isEmpty { e.person = info.person }
        // "Rahul" alone answers "Who was this with?".
        if e.kind.needsPerson && e.person.isEmpty, question == "Who was this with?",
           let name = reply.split(whereSeparator: { !$0.isLetter }).first(where: { w in
               w.count >= 2 && !RuleParser.stopWords.contains(w.lowercased()) && !RuleParser.keywords.contains(w.lowercased()) }) {
            e.person = String(name).capitalized
        }
        e.note = [e.note, reply].filter { !$0.isEmpty }.joined(separator: " · ")
        // You answered: a reply with no category word ("stuff for home") keeps Other rather than asking again.
        e.question = e.missingInfo(checkCategory: false)
        return e
    }

    /// What we still need to know, or "" when the entry is complete.
    /// `checkCategory` is off after you save by hand, so a deliberate "Other" stays.
    public func missingInfo(checkCategory: Bool = true) -> String {
        // ₹0 is complete when a refund or a split made it so (refunded in full, or others paid the whole bill).
        guard let amount, amount > 0 || (refunded ?? 0) > 0 || (splitTotal ?? 0) > 0 else { return "How much was it?" }
        if kind.needsPerson && person.isEmpty { return "Who was this with?" }
        if checkCategory && kind == .expense && category == "Other" { return "What was this spent on?" }
        return ""
    }
}

