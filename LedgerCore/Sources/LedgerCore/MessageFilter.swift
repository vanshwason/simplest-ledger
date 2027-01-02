import Foundation

/// Bank texts that mention money but aren't a transaction that happened: OTPs, failed or scheduled payments,
/// offers, statements, payment requests, card-bill receipts (counting those would double-count your spends).
public enum MessageFilter {
    // "OTP is 1234", "Your Apple Account Code is: 190600", "482913 is your OTP"
    static let otp = try! Regex(#"(?:otp|code|passcode)\b[\s:]*(?:is|for)?[\s:]*\d{4,8}|\d{4,8}\s+is\s+(?:the|your)\s+(?:otp|code)|one[- ]?time\s+pass(?:word|code)"#).ignoresCase()

    static let moneyVerbs: Set<String> = ["debited", "credited", "spent", "paid", "sent", "received", "withdrawn", "deducted",
                                          "debit", "credit", "dr", "cr", "refund", "refunded", "refunds", "reversed", "reversal",
                                          "reversals", "txn", "transaction", "purchase", "payment", "withdrawal", "withdraw",
                                          "charged", "transferred", "trf"]
    /// "XX1234", "*4821", "ending 2210", "A/c": an account or card mask, which chats never have.
    static let maskRegex = try! Regex(#"a/c|[x*]{1,}\d{3,}|ending\s+(?:in\s+|with\s+)?\d{4}"#).ignoresCase()

    static func words(_ t: String) -> Set<String> {
        Set(t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
    }

    /// A bank or payment message: an amount, a money verb, and a currency mark or an account/card mask.
    /// Lets one broad automation ("message contains Rs") pass everything while chats like "sent you 500 on UPI" are dropped.
    public static func looksLikeTransaction(_ text: String) -> Bool {
        let t = text.lowercased()
        let hasAmount = RuleParser.amount(in: text) != nil || t.contains(RuleParser.foreignRegex) // "USD 12.99 spent"
        guard hasAmount, !words(t).isDisjoint(with: moneyVerbs) else { return false }
        return t.contains(RuleParser.currencyRegex) || t.contains(RuleParser.foreignRegex) || t.contains(maskRegex)
    }

    /// Money that moved. Checked after future phrases are cut out, so "will be debited" doesn't count.
    static let doneVerbs: Set<String> = ["debited", "spent", "withdrawn", "deducted", "credited", "refunded", "reversed",
                                         "charged", "paid", "sent", "received", "transferred"]
    static let refundWords: Set<String> = ["refund", "refunded", "reversed", "reversal"]
    static let failWords: Set<String> = ["declined", "failed", "unsuccessful", "rejected", "failure", "unsuccessfull"]
    /// "will be debited", "to be credited", "if debited": money that hasn't moved.
    static let futureRegex = try! Regex(#"(?:will\s+be|to\s+be|shall\s+be|would\s+be|if|once)\s+(?:\w+\s+)?(?:debited|credited|refunded|reversed|deducted|charged|paid)"#).ignoresCase()
    static let beneficiary = try! Regex(#"credited\s+to\s+(?:the\s+|your\s+)?beneficiary"#).ignoresCase()
    static let otpWords = try! Regex(#"\b(?:otp|otps|one[- ]?time\s+pass(?:word|code)|passcode|verification\s+code)\b"#).ignoresCase()

    /// Since May 2025 Indian senders end in -P (promotional), -S (service), -T (transactional) or -G (government).
    /// Bank alerts are -S or -T, so a -P sender is an ad, whatever its text says.
    public static func isPromo(sender: String?) -> Bool {
        sender?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().hasSuffix("-P") == true
    }

    public static let unknownSenderQuestion = "Not from a bank's sender ID. Is this real?"

    /// Bank and shop SMS come from sender IDs like "JD-HDFCBK-S" or "AXISBK"; a phone number, email or iMessage handle
    /// is a person, who could type anything. nil (the Shortcut didn't pass a sender) counts as a bank.
    public static func isBankSender(_ sender: String?) -> Bool {
        guard let s = sender?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return true }
        if s.contains("@") { return false }
        let digits = s.filter(\.isNumber).count
        if s.allSatisfy({ $0.isNumber || "+ -()".contains($0) }) { return digits <= 6 } // short codes like 57575 are services
        return s.contains(where: \.isLetter)
    }

    public static let cardBill = "a card bill payment (your spends are already counted)"
    /// "Rs.1,100 off coupon received! Your code is DEALRUSH, valid only for 6 hours": two of these make an ad.
    static let adSigns = [#"\bcoupon|\bvoucher|promo\s*code"#, #"\d\s*%?\s*off\b"#, #"\bup\s?to\s+(?:rs|inr|₹|\d)"#,
                          #"\bcode\s+is\b|\buse\s+code\b|\bcode:"#, #"\bvalid\s+(?:only|till|for|upto)\b"#, #"\bshop\s+now\b|\bhurry\b"#]
        .map { try! Regex($0).ignoresCase() }

    /// The card saying it got your money: "We have received your payment of Rs 9,301 on Card ending 1007".
    static func isCardBill(_ t: String, _ w: Set<String>) -> Bool {
        if t.contains("received towards") || t.contains("payment towards your") { return true }
        return w.contains("payment") && w.contains("card") && !w.isDisjoint(with: ["received", "credited"])
            && w.isDisjoint(with: ["debited", "spent", "refund", "refunded", "reversed", "reversal", "order", "from", "via", "using"])
    }

    /// A message as the test build's log keeps it: codes hidden, and a private message not kept at all.
    public static func forLog(_ text: String) -> String {
        let t = text.lowercased()
        guard looksLikeTransaction(text) || t.contains(otpWords) || t.contains(otp) || t.contains(maskRegex) else { return "(private message, not kept)" }
        return t.contains(otpWords) || t.contains(otp) ? text.replacing(try! Regex(#"\d{4,}"#), with: "••••") : text
    }

    /// Why the message should be skipped, or nil if it's a real transaction.
    public static func ignoreReason(_ text: String, sender: String? = nil) -> String? {
        if isPromo(sender: sender) { return "a promotional message" }
        if !looksLikeTransaction(text) { return "a normal message, not a bank transaction" }
        let t = text.lowercased()
        let now = t.replacing(futureRegex, with: " ") // what already happened
        let w = words(now)
        let done = !w.isDisjoint(with: doneVerbs)
        func any(_ phrases: [String]) -> Bool { phrases.contains { now.contains($0) } }
        // A real spend may end "never share your OTP"; an OTP text never says the money already moved.
        if !done && (t.contains(otpWords) || t.contains(otp)) { return "an OTP" }
        if !w.isDisjoint(with: failWords) && w.isDisjoint(with: refundWords) { return "a failed payment" }
        if any(["insufficient"]) && !done { return "a failed payment" }
        if !done {
            // "Refund of Rs 499 to be credited in 5 days": only announced. The credit itself comes later.
            if t.contains(futureRegex) || any(["will be", "scheduled", "pre-debit", "e-mandate", "mandate", "due on"]) {
                return "a payment that hasn't happened yet"
            }
            if any(["requested money", "has requested", "collect request"]) { return "a payment request" }
            if w.contains("due") { return "a payment reminder" }
            if any(["eligible", "pre-approved", "apply now", "offer", "congratulations"]) { return "an offer" }
        }
        if any(["amt due", "amount due", "min due", "minimum due"]) || (any(["statement"]) && !done) { return "a card statement" }
        if isCardBill(now, w) { return cardBill }
        // An ad says "received" too, but names no account and no money leaving it.
        if !t.contains(maskRegex), w.isDisjoint(with: ["debited", "spent", "paid", "charged", "deducted", "sent"]),
           adSigns.filter({ t.contains($0) }).count >= 2 { return "an offer" }
        // The second text of a NEFT or IMPS you sent: "credited to the beneficiary".
        if w.isDisjoint(with: ["debited", "deducted"]), now.contains(beneficiary) { return "the confirmation of a transfer that was already counted" }
        return nil
    }
}
