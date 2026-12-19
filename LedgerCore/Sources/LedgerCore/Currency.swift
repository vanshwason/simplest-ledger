import Foundation

/// The one currency a ledger is kept in. The app picks it from the phone's region and lets you change it.
/// No conversion: an amount in another currency ("USD 12.99 spent") keeps that currency on its entry
/// and is shown apart from the ledger's totals.
public struct Currency {
    public let code: String
    public let symbol: String
    /// "Rs 500", "₹500", "INR 500": an amount in this currency. Balances and limits are skipped by the parser.
    let amountRegex: Regex<AnyRegexOutput>
    /// An amount marked with a different currency.
    let foreignRegex: Regex<AnyRegexOutput>

    /// How amounts are marked in texts and SMS. Other ISO codes work too, via their code and symbol.
    static let marks: [String: (symbol: String, pattern: String)] = [
        "INR": ("₹", #"₹|\brs\.?|\binr"#),
        "USD": ("$", #"\busd|\$"#),
        "EUR": ("€", #"\beur|€"#),
        "GBP": ("£", #"\bgbp|£"#),
    ]

    /// Offered in the app's Currency menu.
    public static let common = ["INR", "USD", "EUR", "GBP", "AED", "AUD", "CAD", "SGD", "JPY"]

    /// Set by the app at launch. INR here keeps the package's tests independent of the machine's region.
    /// Read from the Shortcuts action and the app at once, so access goes through a lock.
    public static var current: Currency {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored = Currency(code: "INR")
    nonisolated(unsafe) private static var made: [String: Currency] = [:]

    /// The currency for a code, built once (each one compiles two regexes).
    public static func of(_ code: String) -> Currency {
        let now = current
        if code == now.code { return now }
        if let c = lock.withLock({ made[code] }) { return c }
        let c = Currency(code: code)
        lock.withLock { made[code] = c }
        return c
    }

    /// The other currency a text is in ("USD 12.99 spent"), with its amount.
    public static func foreignAmount(in text: String) -> (code: String, amount: Decimal)? {
        for code in marks.keys.sorted() where code != current.code {
            let c = of(code)
            if let m = text.firstMatch(of: c.amountRegex),
               let v = RuleParser.value(m: m.output[1].substring, unit: m.output[2].substring) { return (code, v) }
        }
        return nil
    }

    public init(code: String) {
        let code = code.uppercased()
        self.code = code
        let symbol = Self.marks[code]?.symbol
            ?? Locale(identifier: "en_US@currency=\(code)").currencySymbol ?? code // "A$", "CA$", "¥", "AED"
        self.symbol = symbol
        var own = Self.marks[code]?.pattern
            ?? #"\b"# + code.lowercased() + "|" + NSRegularExpression.escapedPattern(for: symbol.lowercased())
        if symbol.contains("$") { own += #"|\$"# } // Australian, Canadian… banks write a plain "$"
        // Other currencies, except ones sharing our symbol (a plain "$" is ours when we're AUD).
        let others = Self.marks.filter { $0.key != code && !symbol.contains($0.value.symbol) }.map(\.value.pattern)
        // "Rs 500", "Rs.500", "Rs:100.00", "INR-500", "₹2.5L"
        amountRegex = try! Regex(#"(?:"# + own + #")[\s.:-]*"# + RuleParser.numberPattern + #"\s*"# + RuleParser.unitPattern
                                 + #"(?![\p{L}\d])"#).ignoresCase()
        foreignRegex = try! Regex(#"(?:"# + (others.isEmpty ? "(?!)" : others.joined(separator: "|")) + #")\s*\d"#).ignoresCase()
    }
}

/// 150000 -> "₹1,50,000" (Indian grouping for rupees), "$150,000" otherwise; 1500.5 -> "₹1,500.50".
/// `code` is an entry's own currency when it isn't the ledger's.
public func money(_ value: Decimal, code: String? = nil) -> String {
    let currency = code.map(Currency.of) ?? Currency.current
    var v = value, r = Decimal()
    NSDecimalRound(&r, &v, 2, .plain)
    let negative = r < 0
    let parts = NSDecimalNumber(decimal: negative ? -r : r).stringValue.split(separator: ".", maxSplits: 1)
    var int = String(parts[0]), grouped = ""
    let group = currency.code == "INR" ? 2 : 3
    if int.count > 3 {
        grouped = "," + int.suffix(3); int = String(int.dropLast(3))
        while int.count > group { grouped = "," + int.suffix(group) + grouped; int = String(int.dropLast(group)) }
    }
    var frac = parts.count > 1 ? String(parts[1]) : ""
    if frac.count == 1 { frac += "0" }
    let symbol = currency.symbol.last?.isLetter == true ? currency.symbol + " " : currency.symbol // "AED 500"
    return (negative ? "-" : "") + symbol + int + grouped + (frac.isEmpty ? "" : "." + frac)
}
