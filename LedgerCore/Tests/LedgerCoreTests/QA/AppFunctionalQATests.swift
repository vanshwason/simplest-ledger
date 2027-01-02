import XCTest
@testable import LedgerCore

/// QA 2026-12-19, key app-functional. Copy into LedgerCore/Tests/LedgerCoreTests/ and run `swift test --package-path LedgerCore`.
/// Expected values were traced by hand from the code at ce58fc1; nothing here has been run yet.
/// Tests marked "// QA finding app-N" are expected to FAIL until that finding is fixed.
final class AppFunctionalQATests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    let now = Date(timeIntervalSince1970: 1_795_132_800) // 2026-11-20 UTC, same as LedgerCoreTests

    func parse(_ s: String) -> Entry { RuleParser.parse(s, now: now, calendar: cal) }
    func bought(_ s: String, daysAgo: Double) -> Entry { var e = parse(s); e.date = now - daysAgo * 86_400; return e }

    // MARK: app-1 shop memory: bank boilerplate words tie unrelated SMS together

    func testShopMemoryIgnoresSBIBoilerplate() {
        var blinkit = bought("Dear UPI user A/C X4821 debited by 640.0 on date 20Nov26 trf to BLINKIT Refno 631233445566. If not u? call 1800111109. -SBI", daysAgo: 1)
        blinkit.category = "Groceries"; blinkit.picked = true
        let uber = parse("Dear UPI user A/C X4821 debited by 250.0 on date 20Nov26 trf to UBER INDIA Refno 631299887766. If not u? call 1800111109. -SBI")
        XCTAssertEqual(uber.amount, Decimal(string: "250.0"))
        XCTAssertEqual(uber.category, "Transport")
        XCTAssertEqual(Shop.words(uber.raw), ["uber"]) // only the payee, not the bank's words
        XCTAssertNil(Shop.lastCategory(for: uber, in: [blinkit])) // QA finding app-1 (today: "Groceries")
        // Control: the same shop on the same bank still remembers its category.
        let blinkit2 = parse("Dear UPI user A/C X4821 debited by 90.0 on date 20Nov26 trf to BLINKIT Refno 631200000001. If not u? call 1800111109. -SBI")
        XCTAssertEqual(Shop.lastCategory(for: blinkit2, in: [blinkit]), "Groceries")
    }

    func testShopMemoryIgnoresICICIBoilerplate() {
        var blinkit = bought("ICICI Bank Acct XX821 debited for Rs 640.00 on 20-Nov-26; BLINKIT credited. UPI:631233445566. Call 18002662 for dispute. SMS BLOCK 821 to 9215676766.", daysAgo: 1)
        blinkit.category = "Groceries"; blinkit.picked = true
        let uber = parse("ICICI Bank Acct XX821 debited for Rs 250.00 on 20-Nov-26; UBER INDIA credited. UPI:631299887766. Call 18002662 for dispute. SMS BLOCK 821 to 9215676766.")
        XCTAssertEqual(uber.amount, 250)
        XCTAssertEqual(uber.kind, .expense)
        XCTAssertNil(Shop.lastCategory(for: uber, in: [blinkit])) // QA finding app-1 (today: "Groceries" via "acct"/"dispute")
    }

    // MARK: app-2 refund SMS that the rules do not read as money in (offline parser)

    func testCreditedBackRefundIsMoneyIn() {
        let e = parse("Rs 449.00 credited back to your Card XX1234 for your Amazon refund")
        XCTAssertEqual(e.amount, 449)
        XCTAssertEqual(e.kind, .income) // QA finding app-2 (today: .repaidByMe, person "Your")
        XCTAssertTrue(Refund.isRefund(e)) // QA finding app-2
    }

    func testRefundMentioningDebitedTxnIsMoneyIn() {
        let e = parse("Refund of Rs 449.00 for txn debited on 01-12-26 at AMAZON credited to your Card XX1234")
        XCTAssertEqual(e.amount, 449)
        XCTAssertEqual(e.kind, .income) // QA finding app-2 (today: .expense, Online Shopping)
        XCTAssertTrue(Refund.isRefund(e)) // QA finding app-2
    }

    func testReturnedRefundIsMoneyIn() {
        let e = parse("Rs 449 returned to your A/c XX4821 for Amazon order")
        XCTAssertEqual(e.kind, .income) // QA finding app-2 (today: .repaidByMe)
    }

    /// Control: the plain Amazon wording already works end to end in LedgerCore.
    func testPlainAmazonRefundMatches() {
        let purchase = bought("Rs.449.00 spent on HDFC Bank Card XX1234 at AMAZON", daysAgo: 5)
        let refund = parse("Refund of Rs 449.00 from AMAZON credited to your Card XX1234")
        XCTAssertNil(MessageFilter.ignoreReason(refund.raw))
        XCTAssertTrue(Refund.isRefund(refund))
        XCTAssertEqual(Refund.match(for: refund, in: [purchase])?.id, purchase.id)
        XCTAssertEqual(Refund.apply(refund, to: purchase).amount, 0)
    }

    // MARK: app-3 refund SMS dropped by MessageFilter

    func testRefundedWordingIsNotDropped() {
        XCTAssertNil(MessageFilter.ignoreReason("Rs 449.00 refunded to your A/c XX4821 for Amazon order 402-1234567-1234567")) // QA finding app-3
        XCTAssertNil(MessageFilter.ignoreReason("Reversal of Rs 449.00 to your A/c XX4821 for AMAZON order")) // QA finding app-3
    }

    func testCreditedRefundWithStatementNoteIsNotDropped() {
        XCTAssertNil(MessageFilter.ignoreReason(
            "Refund of Rs 449.00 from AMAZON has been credited to your HDFC Bank Credit Card XX1234. It will be reflected in your next statement.")) // QA finding app-3
        // Control: a refund that has not happened yet is still skipped.
        XCTAssertNotNil(MessageFilter.ignoreReason("Refund of Rs 499 to be credited to your A/c XX1234 in 5 days"))
    }

    // MARK: app-7 / app-15 split picks the wrong expense

    func testSplitWithAmountAndNewHintIsANewBill() throws {
        let outing = bought("1200 spent on outing by credit card", daysAgo: 10)
        let request = try XCTUnwrap(Split.parse("split 1200 dinner with Rahul and Amit"))
        XCTAssertEqual(request.amount, 1200)
        XCTAssertEqual(request.hint, ["dinner"])
        XCTAssertEqual(request.names, ["Rahul", "Amit"])
        XCTAssertNil(Split.target(for: request, in: [outing])) // QA finding app-7 (today: the outing)
    }

    func testSplitHintNotFoundDoesNotFallBackToLatest() throws {
        let snacks = bought("300 snacks", daysAgo: 0)
        let request = try XCTUnwrap(Split.parse("split wifi, he paid 700"))
        XCTAssertEqual(request.hint, ["wifi"])
        XCTAssertEqual(request.contributed, 700)
        XCTAssertNil(Split.target(for: request, in: [snacks])) // QA finding app-15 (today: snacks)
    }

    // MARK: app-8 refund of a split purchase

    func testFullRefundOfSplitPurchaseMatches() {
        let bill = bought("Rs 1,200.00 spent on HDFC Bank Card XX1234 at AMAZON", daysAgo: 5)
        let (mine, owed) = Split.apply(SplitRequest(names: ["Rahul"], others: 1), to: bill)
        XCTAssertEqual(mine.amount, 600); XCTAssertEqual(mine.splitTotal, 1200); XCTAssertEqual(owed.first?.amount, 600)
        let full = parse("Refund of Rs 1,200.00 from AMAZON credited to your Card XX1234")
        XCTAssertTrue(Refund.isRefund(full))
        XCTAssertEqual(Refund.match(for: full, in: [mine] + owed)?.id, mine.id) // QA finding app-8 (today: nil, 600 < 1,200)
    }

    // MARK: app-10 OTP rule drops real spends

    func testSpendWithSafetyFooterIsNotAnOTP() {
        XCTAssertNil(MessageFilter.ignoreReason(
            "Rs.1,250.00 debited from A/c XX4821 on 19-12-26 to VPA swiggy@icici. UPI Ref 635512345678. Never share your One Time Password or PIN with anyone. -Bank")) // QA finding app-10
        XCTAssertNil(MessageFilter.ignoreReason(
            "Rs 2,000.00 spent on ICICI Bank Card XX5003 at CROMA on 19-Dec-26. Approval code 012345")) // QA finding app-10
        // Control: a real OTP is still skipped.
        XCTAssertEqual(MessageFilter.ignoreReason("482913 is your OTP for txn of Rs 500 at AMAZON"), "an OTP")
    }

    // MARK: app-16 OTP texts with the code at the end are saved as spends

    func testOTPWithCodeLastIsSkipped() {
        let otps = ["OTP for online purchase of Rs. 500.00 at AMAZON thru State Bank Debit Card ending 1234 is 482913. Do not share this with anyone.",
                    "482913 is OTP for txn of INR 500.00 at AMAZON on ICICI Bank card XX1234",
                    "Your OTP for txn of Rs 500 at AMAZON is 482913"]
        for t in otps {
            XCTAssertEqual(RuleParser.parse(t).amount, 500, t) // today each becomes a ₹500 Online Shopping spend
            XCTAssertNotNil(MessageFilter.ignoreReason(t), t) // QA finding app-16
        }
    }

    // MARK: app-13 statement trips per month

    func testTripTotalIsPerMonth() {
        var a = Entry(date: now + 8 * 86_400, raw: "hotel 5000", amount: 5000, category: "Travel") // 28 Nov
        var b = Entry(date: now + 12 * 86_400, raw: "hotel 3000", amount: 3000, category: "Travel") // 2 Dec
        a.trip = "Goa"; b.trip = "Goa"
        let nov = Statement.summary(for: now, entries: [a, b], calendar: cal)
        XCTAssertEqual(nov.spent, 5000)
        XCTAssertEqual(nov.trips.first?.amount, 5000) // QA finding app-13 (today: 8000)
    }

    // MARK: no finding: amounts with paise survive the ledger.json round trip (Store.swift:31, :194)

    func testJSONRoundTripKeepsPaise() throws {
        let e = parse("Rs.1,499.99 spent at AMAZON")
        XCTAssertEqual(e.amount, Decimal(string: "1499.99"))
        let back = try JSONDecoder().decode([Entry].self, from: JSONEncoder().encode([e]))
        XCTAssertEqual(back.first?.amount, e.amount) // if this fails, refund/split/delete matching by amount breaks after relaunch
    }
}
