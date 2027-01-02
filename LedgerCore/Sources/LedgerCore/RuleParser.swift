import Foundation

/// Offline keyword parser. Always runs; the on-device AI (in the app) refines its result.
public enum RuleParser {
    /// First match wins, so delivery apps come before dish names ("pizza from zomato" is delivery).
    public static let categories: [(name: String, symbol: String, words: [String])] = [
        ("Food Delivery", "takeoutbag.and.cup.and.straw", ["swiggy", "zomato", "eatsure", "delivery"]),
        ("Groceries", "cart", ["grocer", "vegetable", "sabzi", "milk", "doodh", "blinkit", "zepto", "bigbasket", "instamart",
                            "dmart", "fruit", "ration", "atta", "दूध", "सब्जी", "राशन", "फल", "आटा"]),
        ("Dining Out", "fork.knife", ["restaurant", "cafe", "dinner", "lunch", "breakfast", "dosa", "idli", "chai", "tea", "coffee",
                              "pizza", "burger", "biryani", "samosa", "snack", "juice", "food", "khana", "starbucks",
                              "mcdonald", "kfc", "dhaba", "momos", "maggi", "icecream", "sweets", "mithai", "खाना", "चाय", "नाश्ता"]),
        ("Tea & Snacks", "cup.and.saucer", []), // yours to pick: "chai" and "snacks" stay under Dining Out
        ("Utilities", "bolt", ["electricity", "bijli", "wifi", "internet", "broadband", "water", "gas", "cylinder", "recharge",
                            "dth", "postpaid", "airtel", "jio", "cable", "बिजली", "पानी"]),
        ("Rent", "house", ["rent", "kiraya", "maintenance", "किराया"]),
        ("ATM Cash", "banknote", ["atm", "wdl", "withdrawal", "withdrawn"]),
        ("Transport", "car", ["uber", "uberindia", "ola", "rapido", "auto", "cab", "taxi", "metro", "bus", "petrol", "diesel", "fuel",
                            "parking", "toll", "fastag", "पेट्रोल", "ऑटो"]),
        ("Online Shopping", "shippingbox", ["amazon", "amzn", "flipkart", "myntra", "meesho", "ajio", "nykaa", "online"]),
        ("Shopping", "bag", ["clothes", "shoes", "shirt", "jeans", "shopping", "mall"]),
        ("Subscriptions", "play.rectangle", ["netflix", "spotify", "prime", "hotstar", "youtube", "icloud", "chatgpt", "subscription"]),
        ("Entertainment", "ticket", ["movie", "game", "party", "concert", "outing", "pvr", "bookmyshow"]),
        ("Health", "cross.case", ["medicine", "dawai", "doctor", "hospital", "pharmacy", "chemist", "apollo", "gym", "दवाई", "दवा"]),
        ("Personal Care", "comb", ["salon", "haircut", "parlour", "spa", "grooming"]),
        ("Travel", "airplane", ["flight", "hotel", "train", "irctc", "trip", "travel", "makemytrip"]),
        ("Education", "book", ["course", "book", "fees", "tuition", "school", "college"]),
        ("EMI & Insurance", "building.columns", ["emi", "insurance", "premium"]),
        ("Salary", "briefcase", ["salary", "paycheck", "stipend"]),
        ("Friends & Family", "person.2", []),
        ("House Help", "hands.sparkles", ["maid"]),
        ("Gift", "gift", ["gift"]),
    ]
    static let extraSymbols = ["Loan": "person.line.dotted.person", "Income": "arrow.down.circle", "Split": "person.3", "Other": "tag",
                               "Food": "fork.knife", "Bills": "doc.text"] // last two: entries saved before categories were split up
    public static var categoryNames: [String] { categories.map(\.name) + ["Loan", "Income", "Split", "Other"] }

    /// How the picker shows them. Every category is in exactly one group.
    public static let groups: [(name: String, categories: [String])] = [
        ("Food", ["Food Delivery", "Groceries", "Dining Out", "Tea & Snacks"]),
        ("People", ["Friends & Family", "House Help", "Gift", "Split", "Loan"]),
        ("Home", ["Rent", "Utilities"]),
        ("Getting Around", ["Transport", "Travel"]),
        ("Shopping", ["Online Shopping", "Shopping"]),
        ("Fun", ["Entertainment", "Subscriptions"]),
        ("Wellbeing", ["Health", "Personal Care", "Education"]),
        ("Money", ["Salary", "Income", "EMI & Insurance", "ATM Cash", "Other"]),
    ]

    /// The category's SF Symbol.
    public static func symbol(for category: String) -> String {
        categories.first { $0.name == category }?.symbol ?? extraSymbols[category] ?? "tag"
    }

    /// Credit and Debit Card are decided in `parse` (they need "card" too: SMS say "has a debit" or "credited").
    public static let methods: [(name: String, words: [String])] = [
        ("UPI", ["upi", "vpa", "gpay", "googlepay", "phonepe", "paytm", "bhim"]),
        ("Cash", ["cash"]),
        ("Bank Transfer", ["neft", "imps", "rtgs"]), // plain "bank" is in every bank SMS; "bank transfer" is handled in parse
        ("Card", ["card"]),
    ]

    static let stopWords: Set<String> = ["me", "my", "the", "a", "an", "via", "through", "using", "by", "on", "for",
                                         "of", "some", "rs", "rupees", "inr", "card", "credit", "debit", "upi", "cash",
                                         "bank", "back", "him", "her", "them", "his", "account", "today", "yesterday",
                                         "your", "you", "i", "we", "he", "she", "they", "it", "to", "from", "with", "kal",
                                         "aaj", "parso", "ko", "se", "ne", "ka", "ki", "ke", "को", "से", "ने", "मैंने"]

    /// "5k", "50 hazaar", "1.5 lakh", "2.5L", "2 crore": Indian and English multipliers.
    static let unitPattern = #"(k|thousand|hazaa?r|hajaa?r|hazzar|lakhs?|lacs?|lkh|lk|l|crores?|cr)?"#
    /// "1,500", "1,50,000.50", "1.234,56": digits with grouping and a decimal part, ending in a digit.
    static let numberPattern = #"(\d(?:[\d,.]*\d)?)"#
    static let amountRegex = try! Regex(numberPattern + #"\s*"# + unitPattern + #"(?![\p{L}\d])"#).ignoresCase()

    /// Dates, times, durations and counts that aren't money: "5:30", "25/11", "12-Nov-26", "3 days", "25th".
    static let notMoneyRegex = try! Regex(#"\d{1,2}:\d{2}(?::\d{2})?|\d{1,4}[-/.]\d{1,2}[-/.]\d{2,4}|\d{1,2}[-/]\d{1,2}(?!\d)|\d{1,2}\s*-?\s*(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)(?![a-z])\s*-?\s*\d{0,4}|\d+\s*(?:st|nd|rd|th|days?|nights?|din|raat|hrs?|hours?|mins?|minutes?|secs?|months?|years?|yrs?|people|persons?|log|km|kg|pcs|items?|ml|gm|litres?|liters?)(?![\p{L}])"#).ignoresCase()
    /// "Avl Bal Rs 900", "Avl Lmt INR 50,000.00": numbers that are what's left, not what moved.
    static let balanceRegex = try! Regex(#"(?:bal|balance|limit|lmt)[^\d]{0,14}\d(?:[\d,.]*\d)?"#).ignoresCase()

    static let endingRegex = try! Regex(#"ending\s+(?:in\s+|with\s+)?\d{3,6}\b"#).ignoresCase()

    /// StanChart never says "credited": "there is an NEFT credit of INR 50,000.00 in your account".
    static let creditOfRegex = try! Regex(#"\bcredit\s+of\s+(?:rs|inr|₹)"#).ignoresCase()

    static let refundWords = ["refund", "refunded", "refunds", "reversal", "reversed", "cashback"]
    /// "got 2000 back", "paid me back", "wapas diye": a loan coming home. A plain "back" ("flight back to Delhi") isn't one.
    static let repayRegex = try! Regex(#"\b(?:paid|pay|pays|got|get|gave|give|given|returned|return|sent|send|received|receive|de|diye|diya|di|mila|mile|liye|liya)\b(?:\s+\S+){0,3}?\s+back\b"#).ignoresCase()

    public static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Entry {
        let lower = asciiDigits(text).lowercased()
        let words = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        func has(_ list: [String]) -> Bool { words.contains { list.contains($0) } }
        func index(_ list: [String]) -> Int? { words.firstIndex { list.contains($0) } }
        // Bank SMS shorthand ("A/c XX12 Dr Rs 500", "Cr Rs 1,000") only counts in bank-style text.
        let bankText = lower.contains("a/c") || lower.contains("acct") || lower.contains("account")
        let bankish = bankText || has(["card", "upi", "vpa"])

        let lendWords = ["lent", "lend", "loaned"], borrowWords = ["borrowed", "borrow"]
        let udhaar = has(["udhaar", "udhar", "udhari", "udhaari", "उधार"])
        let gave = has(["diye", "diya", "di", "de", "dena", "दिए", "दिया", "दी"])
        let took = has(["liye", "liya", "li", "le", "lena", "लिए", "लिया", "ली"])
        let repayAt = lower.firstMatch(of: repayRegex).map { lower.distance(from: lower.startIndex, to: $0.range.lowerBound) }
        let wapas = has(["repaid", "wapas", "vapas", "वापस"]) || (has(["returned"]) && !bankish)
        let loanAt = [lendWords, borrowWords].compactMap { l in
            words.firstIndex { l.contains($0) }.flatMap { i in lower.range(of: words[i]).map { lower.distance(from: lower.startIndex, to: $0.lowerBound) } }
        }.min()
        let repay = (repayAt != nil || wapas) && !(loanAt != nil && (repayAt ?? 0) > loanAt!)

        var kind: Kind
        if isRefund(text) {
            kind = .income // a refund or reversal, even when it mentions the original debit
        } else if repay {
            let toMe = has(["me", "mujhe", "from", "got", "received", "se", "mila", "mile", "mili", "liye", "liya", "से", "मिले", "मिला"])
            let byMe = has(["to", "ko", "diye", "diya", "i", "को", "दिए", "दिया"])
            kind = toMe ? .repaidToMe : byMe ? .repaidByMe : .repaidToMe
        } else if has(lendWords) || (udhaar && gave) {
            kind = .lent
        } else if has(borrowWords) || (udhaar && took) {
            kind = .borrowed
        } else if creditedFirst(lower) {
            kind = .income // "Your a/c XX2416 is credited … and debited from a/c XX7418": theirs was debited
        } else if has(["received"]) && !has(["credited"]) && lower.contains(yourPaymentRegex) {
            kind = .expense // a shop's "we've received your payment"
        } else if has(["debited", "spent", "deducted", "withdrawn", "खर्च"]) || (bankText && has(["dr"])) {
            kind = .expense // bank SMS often says "debited from you … credited to them"
        } else if has(["received", "got", "salary", "income", "credited", "earned", "mila", "mile", "mili", "मिले", "मिला"])
                    || (bankText && (has(["cr"]) || lower.contains(creditOfRegex))) {
            kind = .income
        } else {
            kind = .expense
        }

        var category = category(of: words) ?? "Other"
        if kind.needsPerson { category = "Loan" }
        if kind == .income && category == "Other" { category = "Income" }

        let method = has(["cc"]) || (has(["credit"]) && has(["card"])) ? "Credit Card"
            : has(["debit"]) && has(["card"]) ? "Debit Card"
            : has(["bank"]) && has(["transfer"]) ? "Bank Transfer"
            : methods.first { m in has(m.words) }?.name
            ?? (lower.contains(#/@[a-z]{2,}(?![a-z.])/#) ? "UPI" : "") // a UPI handle like test@ybl, not an email

        var person = ""
        if kind.needsPerson {
            func nameLike(_ w: String) -> Bool { !stopWords.contains(w) && !(startsWithDigit(w)) && !keywords.contains(w) }
            if let i = index(["to", "from", "with"]) {
                person = words[(i + 1)...].first(where: nameLike) ?? ""
            }
            // "Rahul ko 2000 udhaar diye", "papa se mile", "Rahul returned 500": the name comes first.
            if person.isEmpty, let i = index(["ko", "se", "को", "से"]) ?? index(["returned", "repaid", "paid", "gave", "lent"]), i > 0 {
                person = words[..<i].last(where: nameLike) ?? ""
            }
            person = person.capitalized
        }

        let days = has(["parso", "परसों"]) || lower.contains("day before yesterday") ? -2
            : has(["yesterday", "kal", "कल"]) ? -1 : 0
        let date = days == 0 ? now : calendar.date(byAdding: .day, value: days, to: now) ?? now
        var entry = Entry(date: date, raw: text, amount: amount(in: text), kind: kind,
                          category: category, method: method, person: person)
        // "USD 12.99 spent" in a rupee ledger: kept in dollars, shown apart from your rupee totals.
        if entry.amount == nil, let foreign = Currency.foreignAmount(in: asciiDigits(text)) {
            entry.amount = foreign.amount; entry.currency = foreign.code
        }
        entry.question = entry.missingInfo()
        return entry
    }

    static let creditedRegex = try! Regex(#"(?:a/c|acct|account)\s*(?:no\.?\s*)?[x*]*\d*\s+(?:is\s+|has\s+been\s+|was\s+)?credited"#).ignoresCase()
    static let yourPaymentRegex = try! Regex(#"your\s+(?:payment|order|booking|bill|recharge|ticket|policy)"#).ignoresCase()

    static func creditedFirst(_ lower: String) -> Bool {
        guard let c = lower.firstMatch(of: creditedRegex) else { return false }
        return lower.range(of: "debited").map { c.range.lowerBound < $0.lowerBound } ?? true
    }

    /// The text says which way the money went, so there's nothing for the on-device model to guess.
    public static func saysDirection(_ text: String) -> Bool {
        !MessageFilter.words(text.lowercased()).isDisjoint(with: ["debited", "spent", "deducted", "withdrawn", "credited", "received"])
            || text.contains(creditOfRegex)
    }

    /// A shop name's category: "BOOK MY SHOW" also counts as "bookmyshow".
    static func category(ofName name: String) -> String? {
        if name.lowercased().contains(shoeShopRegex) { return "Shopping" }
        let words = name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return category(of: [words.joined()]) ?? category(of: words)
    }

    /// Metro the shoe shop, not the train.
    static let shoeShopRegex = try! Regex(#"\bmetro\s*(?:brand|shoe)"#)

    /// Where a bank text turns into the bank's own advice: "To convert this txn to EMI", "Enjoy Zero Forex Markup".
    static let adviceRegex = try! Regex(#"\b(?:to\s+convert|to\s+dispute|if\s+not|know\s+more|enjoy)\b.*"#).ignoresCase().dotMatchesNewlines()

    /// An SMS entry's category: the shop's name first, then the bank's wording, then the model's `guess`, but only when
    /// the text names a shop to guess from. With no shop it's Other, and `ask` is false: it isn't worth a question.
    public static func messageCategory(_ text: String, kind: Kind, guess: String? = nil) -> (category: String, ask: Bool) {
        if kind.needsPerson { return ("Loan", true) }
        let shop = Shop.payee(text)
        if let c = shop.flatMap(category(ofName:)) { return (c, true) }
        let words = text.lowercased().replacing(adviceRegex, with: "")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { !generic.contains($0) }
        if let c = category(of: words) { return (c, true) }
        if kind == .income { return ("Income", true) }
        guard shop != nil else { return ("Other", false) }
        let fits = guess.map { categoryNames.contains($0) && !["Loan", "Income", "Salary", "Split"].contains($0) } ?? false
        return (fits ? guess! : "Other", true)
    }

    /// "refund", "reversal", "credited back", "returned to your account": money coming back from a purchase.
    public static func isRefund(_ text: String) -> Bool {
        let lower = text.lowercased()
        let words = Set(lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        let bankish = lower.contains("a/c") || lower.contains("acct") || !words.isDisjoint(with: ["account", "card", "upi", "vpa"])
        return !words.isDisjoint(with: refundWords) || (words.contains("credited") && words.contains("back"))
            || (words.contains("returned") && bankish)
    }

    static func startsWithDigit(_ w: String) -> Bool { w.first?.isNumber ?? true }

    /// Words that steer the parser, so they're never taken as a person's name.
    static let keywords: Set<String> = Set(["lent", "lend", "loaned", "borrowed", "borrow", "udhaar", "udhar", "diye", "diya",
        "liye", "liya", "returned", "repaid", "wapas", "paid", "got", "gave", "received", "mila", "mile", "back", "rupaye",
        "rupay", "rupee", "उधार", "दिए", "दिया", "लिए", "लिया", "वापस", "रुपये", "रुपए"] + categories.flatMap(\.words))

    /// Brands and specific words first ("ordered shoes from myntra" is shopping), generic ones only if nothing else fits.
    /// A keyword matches a whole word or its plural; long keywords also match as a stem ("grocer" → "groceries").
    static let generic: Set<String> = ["delivery", "online", "food", "shopping", "snack", "outing"]
    static func category(of words: [String]) -> String? {
        func hit(_ w: String, _ k: String) -> Bool { w == k || w == k + "s" || w == k + "es" || (k.count >= 5 && w.hasPrefix(k)) }
        for pass in [false, true] {
            if let c = categories.first(where: { c in
                words.contains { w in c.words.contains { k in generic.contains(k) == pass && hit(w, k) } }
            }) { return c.name }
        }
        return nil
    }

    /// "५००", "٥٠٠" → "500": Decimal only reads ASCII digits.
    static func asciiDigits(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { u in
            if let d = u.properties.numericType == .decimal ? u.properties.numericValue : nil, !(0x30...0x39).contains(u.value) {
                return Unicode.Scalar(UInt8(48 + Int(d)))
            }
            return u
        }))
    }

    static var currencyRegex: Regex<AnyRegexOutput> { Currency.current.amountRegex }

    /// The amount in the text. An amount marked with the ledger's currency (₹/Rs/INR for rupees) wins, skipping balances and limits, so a bank SMS like
    /// "Rs 500 debited from A/c XX1234 … Avl Bal Rs 25,340" gives 500. In a refund that also names the purchase, the amount next to
    /// "refund" wins. Otherwise the largest number that isn't a date, time, count, balance or ID, so "2 samosa 40" gives 40.
    /// Understands 5k, 50 hazaar, 1.5 lakh, 2.5L, 2 crore, 1,500, 1.234,56.
    public static func amount(in original: String) -> Decimal? {
        let text = asciiDigits(original)
        let lower = text.lowercased()
        let bankish = lower.contains("a/c") || lower.contains("acct") || lower.contains("account") || lower.contains("card")
        let marked = text.matches(of: currencyRegex).filter { m in
            // Only the words since the last number: "Avl Bal Rs 900. Rs 120 spent" keeps the 120.
            let window = text[..<m.range.lowerBound].suffix(14).lowercased()
            let before = window.lastIndex(where: \.isNumber).map { String(window[window.index(after: $0)...]) } ?? window
            return !before.contains("bal") && !before.contains("limit") && !before.contains("lmt")
        }
        let values = marked.compactMap { m in
            value(m: m.output[1].substring, unit: m.output[2].substring, bank: bankish).map { (m.range, $0) }
        }
        if values.count > 1, refundWords.contains(where: lower.contains) {
            // "purchase of Rs 2,499 … a refund of Rs 500 has been credited": the refunded amount.
            func near(_ r: Range<String.Index>) -> Bool {
                let around = (text[..<r.lowerBound].suffix(25) + text[r.upperBound...].prefix(25)).lowercased()
                return refundWords.contains(where: around.contains) || around.contains("credited")
            }
            if let best = values.first(where: { near($0.0) }) { return best.1 }
        }
        if let first = values.first { return first.1 }
        // "USD 12.99 spent…" in a rupee ledger: not our currency; leave it empty so Needs input asks.
        if lower.contains(foreignRegex) { return nil }
        let plain = text.replacing(balanceRegex, with: " ").replacing(notMoneyRegex, with: " ")
            .replacing(endingRegex, with: " ") // "Card ending 1007 is due": a card, not an amount
        return plain.matches(of: amountRegex).compactMap { m -> Decimal? in
            let digits = m.output[1].substring ?? ""
            // Skip account masks (XX1234, *4821) and long IDs, phone and reference numbers.
            if let prev = plain[..<m.range.lowerBound].last, prev.isLetter || prev == "*" { return nil }
            if !digits.contains("."), !digits.contains(","), digits.count >= 7 { return nil }
            return value(m: digits, unit: m.output[2].substring, bank: bankish)
        }.max()
    }

    public static var foreignRegex: Regex<AnyRegexOutput> { Currency.current.foreignRegex }

    /// A typed amount field: "1,500", "12,50" (decimal comma), "1.234,56", "₹ 540". nil when it isn't a number.
    public static func number(_ text: String) -> Decimal? {
        let digits = text.filter { $0.isNumber || $0 == "," || $0 == "." }
        guard !digits.isEmpty, digits.first?.isNumber == true || digits.first == "." else { return nil }
        return value(m: Substring(asciiDigits(digits)), unit: nil)
    }

    static func value(m digits: Substring?, unit: Substring?, bank: Bool = false) -> Decimal? {
        guard let digits else { return nil }
        let commas = digits.filter { $0 == "," }.count, dots = digits.filter { $0 == "." }.count
        var plain = String(digits)
        if commas > 0 && dots > 0 {
            // Whichever comes last is the decimal mark: "1,234.56" or "1.234,56".
            let comma = digits.lastIndex(of: ",")!, dot = digits.lastIndex(of: ".")!
            plain = comma > dot ? plain.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                                : plain.replacingOccurrences(of: ",", with: "")
        } else if commas > 0 {
            // "12,50" is a decimal comma (euro style): no thousands grouping ends in two digits.
            plain = digits.wholeMatch(of: #/\d{1,3},\d{2}/#) != nil ? plain.replacingOccurrences(of: ",", with: ".")
                                                                     : plain.replacingOccurrences(of: ",", with: "")
        } else if dots > 1 {
            guard digits.wholeMatch(of: #/\d{1,3}(?:\.\d{3})+/#) != nil else { return nil } // "1.234.567"
            plain = plain.replacingOccurrences(of: ".", with: "")
        }
        guard let value = Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let u = unit.map(String.init)
        switch u?.lowercased() {
        case "k"?, "thousand"?: return value * 1000
        case let s? where s.hasPrefix("haz") || s.hasPrefix("haj"): return value * 1000
        case let s? where s.hasPrefix("lakh") || s.hasPrefix("lac") || s == "lkh" || s == "lk": return value * 100_000
        // A lone "L" is lakh only as a capital stuck to the number ("2.5L"); "1l milk" is a litre.
        case "l"?: return u == "L" ? value * 100_000 : value
        case let s? where s.hasPrefix("crore"): return value * 10_000_000
        // "Rs 1,000.00 Cr" in a bank text is a credit, not a crore.
        case "cr"?: return bank || digits.contains(".") ? value : value * 10_000_000
        default: return value
        }
    }
}
