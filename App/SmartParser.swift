import Foundation
import FoundationModels
import LedgerCore

@Generable
struct AIEntry {
    @Guide(description: "Amount as a plain number. 0 if the text gives no amount.")
    var amount: Double
    @Guide(description: "Type of transaction from the writer's point of view",
           .anyOf(["expense", "income", "lent", "borrowed", "repaid_to_me", "repaid_by_me"]))
    var kind: String
    // Keep in sync with RuleParser.categoryNames.
    @Guide(description: "Spending category. Dining Out = eating or drinking at a place; Food Delivery = Swiggy, Zomato or ordered in; Groceries = food to cook at home; Utilities = electricity, wifi, water, gas, phone recharge; Friends & Family = money given to someone close; House Help = maid, cook, driver; Online Shopping = Amazon, Flipkart and similar. Other when the text doesn't say what it was for; never guess.",
           .anyOf(["Food Delivery", "Groceries", "Dining Out", "Utilities", "Rent", "ATM Cash", "Transport", "Online Shopping",
                   "Shopping", "Subscriptions", "Entertainment", "Health", "Personal Care", "Travel", "Education",
                   "EMI & Insurance", "Salary", "Gift", "Loan", "Income", "Other", "Tea & Snacks", "Friends & Family", "House Help"]))
    var category: String
    @Guide(description: "How it was paid. Unknown unless the text says so.",
           .anyOf(["Credit Card", "Debit Card", "UPI", "Cash", "Bank Transfer", "Card", "Unknown"]))
    var method: String
    @Guide(description: "First name of the other person when money was lent, borrowed or repaid. Empty otherwise.")
    var person: String
    @Guide(description: "A short English note, for example 'snacks' or 'cab to office'.")
    var note: String
    @Guide(description: "The whole input rewritten as one short plain-English sentence, e.g. 'Spent 1500 on snacks via UPI'.")
    var english: String
}

/// Rules first (instant, offline), then Apple's on-device model refines when it is available.
/// On the main actor, so it reads the ledger's currency where the app sets it; the model call itself still runs elsewhere.
@MainActor
enum SmartParser {
    /// `sms`: a bank or shop text. Its own words decide the type and category; the model only fills what they leave open.
    static func parse(_ text: String, sms: Bool = false) async -> Entry {
        var entry = RuleParser.parse(text)
        if sms { entry.source = "sms" }
        var guess: String?
        if SystemLanguageModel.default.isAvailable, let ai = try? await ask(text, like: Memory(Store.shared.entries).examples(for: text)) {
            collect("ai", ["text": MessageFilter.forLog(text), "kind": ai.kind, "category": ai.category, "method": ai.method])
            // An amount in another currency stays empty for you to fill in; the model would copy it as is.
            if entry.amount == nil, ai.amount > 0, !text.lowercased().contains(RuleParser.foreignRegex) {
                entry.amount = Decimal(string: String(ai.amount))
            }
            // A refund or reversal the rules caught stays money in; the model reads "transaction of INR…" as spent.
            if sms {
                if !Refund.isRefund(entry), !RuleParser.saysDirection(text), ai.kind == "income" { entry.kind = .income }
                guess = ai.category
            } else if !Refund.isRefund(entry) { entry.kind = Kind(rawValue: ai.kind) ?? entry.kind }
            if !sms, !entry.kind.needsPerson, ai.category != "Other" || entry.category == "Other" { entry.category = ai.category }
            if entry.method.isEmpty, ai.method != "Unknown" { entry.method = ai.method }
            if !ai.person.isEmpty, entry.kind.needsPerson { entry.person = ai.person } // "to VPA test@ybl" isn't a person
            entry.note = ai.note
            // Hindi typed or dictated: keep your words in `raw`, show this English sentence instead.
            if entry.displayText == entry.raw, !ai.english.isEmpty,
               text.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value >= 0x250 }) {
                entry.note = ai.english
            }
        }
        var ask = true
        if sms { (entry.category, ask) = RuleParser.messageCategory(text, kind: entry.kind, guess: guess) }
        entry.question = entry.missingInfo(checkCategory: ask)
        return entry
    }

    /// What an SMS would become, without saving it: the same reading, shop memory and refund check as a real one.
    static func preview(_ text: String, store: Store) async -> Entry {
        var entry = await parse(text, sms: true)
        store.recall(&entry)
        if Refund.isRefund(entry) { _ = store.prepareRefund(&entry) }
        return entry
    }

    /// `examples`: your own earlier picks for similar entries, from this phone.
    private static func ask(_ text: String, like examples: [(text: String, category: String)]) async throws -> AIEntry {
        let picks = examples.map { "\"\($0.text)\" is \($0.category)." }.joined(separator: "\n")
        let session = LanguageModelSession(instructions: """
            You read one line from a personal money ledger kept in \(Currency.current.code). The line may be in \
            English, Hindi, Hinglish or another language. Extract the single transaction it describes. Always write the note and names in English.
            """ + (picks.isEmpty ? "" : "\nThe writer chose these categories before. Use the same category for the same kind of thing:\n" + picks))
        return try await session.respond(to: text, generating: AIEntry.self).content
    }
}
