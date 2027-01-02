import Foundation

/// Finds past SMS entries that today's rules would read differently. Only suggests: nothing changes until you apply it.
public enum Cleanup {
    public enum Fix: Equatable, Sendable {
        case remove(reason: String)
        case refund             // a reversal that was counted as spent
        case same(as: Entry)    // a second telling of this payment
        case transfer(with: Entry)
        case category(String)   // guessed by an older version; today's rules or your own picks say this one

        /// For the test build's log.
        public var name: String {
            switch self {
            case .remove(let reason): "remove: \(reason)"
            case .refund: "refund"
            case .same: "same payment"
            case .transfer: "own transfer"
            case .category(let name): "category: \(name)"
            }
        }
    }
    public struct Item: Identifiable, Equatable, Sendable {
        public let entry: Entry, fix: Fix
        public var id: UUID { entry.id }
    }

    public static func find(in entries: [Entry]) -> [Item] {
        var items: [Item] = [], kept: [Entry] = []
        let memory = Memory(entries)
        for e in entries.filter({ $0.source == "sms" }).sorted(by: { $0.date < $1.date }) {
            let untouched = e.also == nil && e.refunded == nil && e.splitTotal == nil && e.kind != .transfer
            if untouched, let reason = MessageFilter.ignoreReason(e.raw) {
                items.append(Item(entry: e, fix: .remove(reason: reason))); continue
            }
            // ₹0 is a purchase whose refund already came off it, with the refund text kept under it.
            if untouched, e.kind == .expense, e.amount != 0, RuleParser.isRefund(e.raw) {
                items.append(Item(entry: e, fix: .refund)); continue
            }
            let recent = Array(kept.reversed().prefix { gap($0, e) <= Transfer.sureWindow })
            if untouched, let first = Same.payment(e, in: recent) {
                items.append(Item(entry: e, fix: .same(as: first)))
                replace(Same.merged(first, with: e), in: &kept)
            } else if untouched, let half = Transfer.match(e, in: recent) {
                items.append(Item(entry: e, fix: .transfer(with: half)))
                replace(Transfer.merged(half, with: e), in: &kept)
            } else {
                kept.append(e)
                guard e.kind == .expense, e.picked != true, e.question.isEmpty else { continue }
                let better = memory.category(for: e) ?? RuleParser.messageCategory(e.raw, kind: .expense, guess: e.category).category
                // Never "→ Other": that says nothing. Payments that name no shop are sorted by you, see Sorting.
                if better != e.category, better != "Other" { items.append(Item(entry: e, fix: .category(better))) }
            }
        }
        // A move between your own accounts has no category to fix.
        let moved = Set(items.compactMap { item -> UUID? in if case .transfer(let half) = item.fix { half.id } else { nil } })
        return items.filter { if case .category = $0.fix { !moved.contains($0.id) } else { true } }
    }

    /// An OTP with no other text about its payment may be the only record of it, so deleting it is left to you.
    public static func onlyRecord(_ item: Item, in entries: [Entry]) -> Bool {
        item.fix == .remove(reason: "an OTP") && !entries.contains {
            $0.id != item.id && sameMoney($0, item.entry) && gap($0, item.entry) <= Transfer.sureWindow
                && MessageFilter.ignoreReason($0.raw) == nil
        }
    }

    /// Only the moves between your own accounts, with any second telling of either half, so that isn't left behind as spent.
    public static func ownMoves(in entries: [Entry]) -> [Item] {
        let items = find(in: entries)
        var halves = Set<UUID>()
        for item in items { if case .transfer(let half) = item.fix { halves.formUnion([item.id, half.id]) } }
        return items.filter { item in
            switch item.fix {
            case .transfer: true
            case .same(let first): halves.contains(first.id)
            case .remove, .refund, .category: false
            }
        }
    }

    /// The ledger with the chosen fixes made. Entries are looked up again, so an edit made meanwhile isn't lost.
    public static func apply(_ items: [Item], to entries: [Entry]) -> [Entry] {
        var list = entries
        func join(_ first: Entry, _ i: Int, _ merge: (Entry, Entry) -> Entry) {
            guard let f = list.firstIndex(where: { $0.id == first.id }), f != i else { return }
            list[f] = merge(list[f], list[i])
            list.remove(at: i)
        }
        for item in items {
            guard let i = list.firstIndex(where: { $0.id == item.id }) else { continue }
            switch item.fix {
            case .remove: list.remove(at: i)
            case .refund: list[i].kind = .income
            case .category(let name): list[i].category = name
            case .same(let first): join(first, i, Same.merged)
            case .transfer(let half): join(half, i, Transfer.merged)
            }
        }
        return list
    }

    private static func replace(_ e: Entry, in list: inout [Entry]) {
        if let i = list.firstIndex(where: { $0.id == e.id }) { list[i] = e }
    }
}
