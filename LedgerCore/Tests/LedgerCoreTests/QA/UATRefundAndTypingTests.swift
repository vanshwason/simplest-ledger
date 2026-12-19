import XCTest
@testable import LedgerCore

/// UAT 2026-12-19: owner-style inputs (Indian bank SMS, Amazon refunds, Hinglish typing, trips).
/// NOT RUN YET (written on Windows). Expected values were traced by hand from ce58fc1.
/// Tests marked "// QA finding uat-N" are expected to FAIL until that finding is fixed.
/// Note: these call LedgerCore only. Store.addFromMessage (dedupe, MessageFilter + parse + match) is mirrored in `receive`.
final class UATRefundAndTypingTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    let now = Date(timeIntervalSince1970: 1_797_724_800) // 2026-12-20 UTC

    /// daysAgo nil keeps the parser's own date ("yesterday", "kal").
    func parse(_ s: String, daysAgo: Double? = nil) -> Entry {
        var e = RuleParser.parse(s, now: now, calendar: cal)
        if let d = daysAgo { e.date = now - d * 86_400 }
        return e
    }

    let amazonCard = "INR 2,499.00 spent using ICICI Bank Card XX5003 on 10-Dec-26 on AMAZON PAY IN E."
    let swiggyUPI = "Rs 700.00 debited from A/c XX4821 for UPI txn to VPA swiggy@ybl. UPI Ref 634512345678"

    /// Mirrors Store.addFromMessage (offline path): filter, 10-minute dedupe, parse, repeat check, then the suggested
    /// purchase applied as if you tapped Apply.
    @discardableResult
    func receive(_ text: String, into ledger: inout [Entry], daysAgo: Double = 0) -> String {
        if let reason = MessageFilter.ignoreReason(text) { return "skipped: \(reason)" }
        let e = parse(text, daysAgo: daysAgo)
        if ledger.contains(where: { $0.raw == text && abs($0.date.timeIntervalSince(e.date)) < 600 }) { return "duplicate" }
        if Refund.isRefund(e), Refund.repeatOf(e, in: ledger) != nil { return "duplicate refund" }
        if Refund.isRefund(e), let p = Refund.match(for: e, in: ledger) {
            let i = ledger.firstIndex { $0.id == p.id }!
            ledger[i] = Refund.apply(e, to: ledger[i]); return "refund applied"
        }
        ledger.append(e); return Refund.isRefund(e) ? "refund needs input" : "added \(e.kind)"
    }

    func ledger() -> [Entry] { [parse(amazonCard, daysAgo: 10), parse(swiggyUPI, daysAgo: 1)] }
    func amazon(_ l: [Entry]) -> Entry { l.first { $0.raw.hasPrefix("INR 2,499.00") }! }

    // Variants that work today (regression guard).
    func testAmazonRefundVariantsThatMatch() {
        for text in ["Refund of Rs.2,499.00 for your Amazon order has been credited to your ICICI Bank Card XX5003",
                     "Refund of Rs.500.00 for your Amazon order has been credited to your ICICI Bank Card XX5003",
                     "Refund of Rs.500.00 from AMZN credited to your ICICI Bank Card XX5003", // card XX5003 decides
                     "Reversal of Rs 500.00 for AMAZON txn credited to your ICICI Bank Card XX5003",
                     "Rs 500 refund for your order has been added to your Amazon Pay balance"] {
            var l = ledger()
            XCTAssertEqual(receive(text, into: &l), "refund applied", text)
            XCTAssertEqual(l.count, 2, text)
        }
    }

    func testRefundMentioningOriginalDebit() { // QA finding uat-1
        var l = ledger()
        receive("Your ICICI Bank Card XX5003 has been credited with INR 500.00 towards refund of transaction debited on 10-Dec-26 at AMAZON.", into: &l)
        XCTAssertEqual(l.count, 2) // today: 3 (a new ₹500 expense)
        XCTAssertEqual(amazon(l).amount, 1999)
    }

    func testCreditedBack() { // QA finding uat-2
        let e = parse("Rs.2,499.00 credited back to your ICICI Bank Card XX5003 for AMAZON order")
        XCTAssertEqual(e.kind, .income) // today: .repaidByMe
        XCTAssertNotEqual(e.person, "Your") // today: "Your"
    }

    func testRefundWithStatementWordIsNotSkipped() { // QA finding uat-3
        XCTAssertNil(MessageFilter.ignoreReason("Rs 500.00 has been credited to your ICICI Bank Credit Card XX5003 as refund from AMAZON on 15-Dec-26. It will reflect in your next statement."))
        // today: "a card statement"
    }

    func testMerchantNoticeAndBankCreditCountOnce() { // QA finding uat-4
        var l = ledger()
        receive("Refund of Rs.500.00 for your Amazon.in order 405-1234567-1234567 has been processed.", into: &l, daysAgo: 2)
        receive("Refund of INR 500.00 from AMAZON credited to your ICICI Bank Card XX5003", into: &l)
        XCTAssertEqual(amazon(l).amount, 1999) // today: 1499
        XCTAssertEqual(amazon(l).refunded, 500) // today: 1000
    }

    func testAmazonAliasOnSameAccount() { // QA finding uat-5
        let upi = parse("Sent Rs.2499.00 From HDFC Bank A/C *4821 To AMAZON PAY INDIA On 10/12/26 Ref 634500001111", daysAgo: 10)
        let swiggy = parse(swiggyUPI, daysAgo: 1)
        let part = parse("Refund of Rs 500.00 from AMZN credited to your A/c XX4821")
        XCTAssertEqual(Refund.card(part.raw), "4821")
        XCTAssertEqual(Refund.card(upi.raw), "4821")
        XCTAssertEqual(Refund.match(for: part, in: [upi, swiggy])?.id, upi.id) // today: nil
    }

    func testIdenticalSecondRefundKept() { // QA finding uat-8
        var l = ledger()
        let text = "Refund of INR 500.00 from AMAZON credited to your ICICI Bank Card XX5003"
        receive(text, into: &l)
        XCTAssertEqual(receive(text, into: &l, daysAgo: -0.1), "refund applied") // today: "duplicate"
    }

    func testRefundAmountIsTheRefundedOne() { // QA finding uat-9
        XCTAssertEqual(parse("For your AMAZON purchase of Rs 2,499.00 on ICICI Bank Card XX5003, a refund of Rs 500.00 has been credited.").amount, 500)
        // today: 2499
    }

    func testTripWithDayCount() { // QA finding uat-10
        XCTAssertEqual(TripCommand.parse("going on goa trip for 3 days"), .start("Goa")) // today: nil (then "Spent ₹3 · Travel")
    }

    func testHinglishOffline() { // QA finding uat-12
        XCTAssertEqual(parse("kal uber 220").date, now - 86_400) // today: now
        let lent = parse("Rahul ko 2000 udhaar diye")
        XCTAssertEqual(lent.kind, .lent); XCTAssertEqual(lent.person, "Rahul") // today: .expense, ""
    }

    func testPrefixCategories() { // QA finding uat-13
        XCTAssertEqual(parse("Rs 649.00 debited from A/c XX1234 towards NETFLIX autopay").category, "Subscriptions") // today: Transport
        XCTAssertEqual(parse("Rs 1,499 debited from A/c XX1234 to BILLDESK*MYNTRA").category, "Online Shopping") // today: Utilities
        XCTAssertNotEqual(parse("car spare parts 2000").category, "Personal Care") // today: Personal Care
    }

    func testTypedAnswerWithoutCategoryCompletes() { // QA finding uat-14
        var e = parse("paid 300"); e.question = e.missingInfo(checkCategory: false) // EditView.save
        let after = e.answered("stuff for home", info: parse("stuff for home"))
        XCTAssertEqual(after.question, "") // today: "What was this spent on?"
    }

    // The five daily entries from the UAT walk: these should pass today.
    func testFiveTypicalEntries() {
        let dinner = parse("dinner 850 with friends via UPI")
        XCTAssertEqual(dinner.amount, 850); XCTAssertEqual(dinner.category, "Dining Out"); XCTAssertEqual(dinner.method, "UPI")
        let uber = parse("uber 220 yesterday")
        XCTAssertEqual(uber.category, "Transport"); XCTAssertEqual(uber.date, cal.date(byAdding: .day, value: -1, to: now))
        let salary = parse("salary 50000 credited")
        XCTAssertEqual(salary.kind, .income); XCTAssertEqual(salary.category, "Salary")
        let lent = parse("lent 2000 to Rahul via UPI")
        XCTAssertEqual(lent.kind, .lent); XCTAssertEqual(lent.person, "Rahul"); XCTAssertEqual(lent.method, "UPI")
        let card = parse("bought shoes 2999 on credit card")
        XCTAssertEqual(card.category, "Shopping"); XCTAssertEqual(card.method, "Credit Card"); XCTAssertFalse(card.needsInput)
        for e in [dinner, uber, salary, lent, card] { XCTAssertFalse(e.needsInput, e.raw) }
    }
}
