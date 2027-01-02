import Foundation

/// Payments whose bank text names no shop ("credited to a/c XX1614"), put together by account so one pick sorts them all.
public enum Sorting {
    public struct Group: Identifiable, Equatable, Sendable {
        public let account: String?, entries: [Entry]
        /// Something to remember the payment by: "3 payments since 26 Nov", "They sent you ₹710 just before".
        public let hint: String
        /// Likeliest categories first. Only offered: nothing is filed until you tap one.
        public let suggestions: [String]
        public var id: UUID { entries[0].id }
        public var total: Decimal { entries.reduce(0) { $0 + ($1.amount ?? 0) } }
        public var currency: String? { entries[0].currency }
    }

    static func isUnnamed(_ e: Entry) -> Bool {
        e.source == "sms" && e.kind == .expense && e.picked != true && e.splitTotal == nil && (e.amount ?? 0) > 0
            && ["", "What was this spent on?"].contains(e.question) && MessageFilter.ignoreReason(e.raw) == nil
            && RuleParser.messageCategory(e.raw, kind: .expense) == ("Other", false)
    }

    /// Biggest first. Another currency than most of them is left out, so the total is one real amount.
    public static func groups(in entries: [Entry]) -> [Group] {
        let found = entries.filter(isUnnamed)
        let code = Dictionary(grouping: found) { $0.currency ?? "" }.max { $0.value.count < $1.value.count }?.key
        let picks = entries.filter { $0.picked == true && $0.kind == .expense && $0.source == "sms" && Shop.payee($0.raw) == nil }
        let received = entries.filter { $0.kind == .income && $0.source == "sms" }.map { (account: Memory.account($0), entry: $0) }
        return Dictionary(grouping: found.filter { ($0.currency ?? "") == code }) { Memory.account($0) ?? $0.id.uuidString }.values.map { list in
            let list = list.sorted { $0.date > $1.date }, account = Memory.account(list[0])
            let theirs = received.filter { account != nil && $0.account == account }.map(\.entry)
            return Group(account: account, entries: list, hint: hint(list, theirs), suggestions: suggestions(list, known: !theirs.isEmpty, picks))
        }.sorted { ($0.total, $0.entries[0].date) > ($1.total, $1.entries[0].date) }
    }

    private static func hint(_ list: [Entry], _ theirs: [Entry]) -> String {
        let newest = list[0], locale = Locale(identifier: "en_IN")
        if let back = theirs.first(where: { $0.amount == newest.amount && $0.date < newest.date && gap($0, newest) < 3 * 86_400 }) {
            return "They sent you \(money(back.amount ?? 0, code: back.currency)) just before"
        }
        if list.count > 1 {
            return "\(list.count) payments since \(list.last!.date.formatted(.dateTime.day().month(.abbreviated).locale(locale)))"
        }
        return newest.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute().locale(locale))
    }

    /// Someone who has paid you too is a person. Then what you picked for similar amounts, then the amount itself.
    private static func suggestions(_ list: [Entry], known: Bool, _ picks: [Entry]) -> [String] {
        let amount = list[0].amount ?? 0
        let near = picks.filter { ($0.amount ?? 0) >= amount / 2 && ($0.amount ?? 0) <= amount * 2 && $0.category != "Other" }
        let yours = Dictionary(grouping: near, by: \.category).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map(\.key)
        let usual = amount <= 100 ? ["Tea & Snacks", "Transport", "Groceries", "Dining Out"]
            : amount < 1000 ? ["Dining Out", "Groceries", "Transport", "Friends & Family"]
            : ["Friends & Family", "House Help", "Shopping", "Rent"]
        var seen = Set<String>()
        return Array(((known ? ["Friends & Family"] : []) + yours + usual).filter { seen.insert($0).inserted }.prefix(4))
    }
}
