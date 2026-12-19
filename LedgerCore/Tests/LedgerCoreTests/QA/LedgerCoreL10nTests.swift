import XCTest
@testable import LedgerCore

/// QA 2026-12-19 (perf-compat-l10n). Written on Windows, NOT run yet.
/// Copy into LedgerCore/Tests/LedgerCoreTests/ and run: swift test --package-path LedgerCore --filter LedgerCoreL10nTests
///
/// testTrace_* tests assert what the code does TODAY (traced by hand); they should PASS and confirm the finding.
/// Tests marked "// QA finding pcl-n" assert the correct result and are expected to FAIL until that finding is fixed.
final class LedgerCoreL10nTests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    let now = Date(timeIntervalSince1970: 1_795_132_800) // 2026-11-20 UTC

    func parse(_ s: String) -> Entry { RuleParser.parse(s, now: now, calendar: cal) }

    static let unionBank = "A/c *1234 Debited for Rs:100.00 on 15-11-2024 10:20:30 by Mob Bk ref no 123456789012 Avl Bal Rs:12345.67.If not you, Call 1800222243 -Union Bank of India"

    // MARK: pcl-1 amount fallback takes balance / year

    func testTrace_unmarkedAmountFallback() {
        XCTAssertNil(MessageFilter.ignoreReason(Self.unionBank)) // it is accepted as a transaction
        XCTAssertEqual(RuleParser.amount(in: Self.unionBank), Decimal(string: "12345.67")) // the balance
        XCTAssertEqual(RuleParser.amount(in: "A/c XX1234 debited by 15.00 on 25-12-2026"), 2026) // the year
    }

    func testColonRupeeMarkAndDates() { // QA finding pcl-1
        XCTAssertEqual(RuleParser.amount(in: Self.unionBank), 100)
        XCTAssertEqual(parse(Self.unionBank).amount, 100)
        XCTAssertEqual(RuleParser.amount(in: "A/c XX1234 debited by 15.00 on 25-12-2026"), 15)
    }

    // MARK: pcl-2 Indian shorthand

    func testTrace_lakhShorthand() {
        XCTAssertEqual(RuleParser.amount(in: "rent 1.5L"), 1)
        XCTAssertEqual(RuleParser.amount(in: "Rs 1.5L"), 1)
        XCTAssertNil(RuleParser.amount(in: "rent 2L"))
        XCTAssertEqual(RuleParser.amount(in: "car 2 crore"), 2)
        XCTAssertEqual(RuleParser.amount(in: "50 hazaar rent"), 50)
        let e = parse("rent 1.5L")
        XCTAssertEqual(e.category, "Rent"); XCTAssertFalse(e.needsInput) // saved silently as ₹1
    }

    func testLakhCroreHazaar() { // QA finding pcl-2
        XCTAssertEqual(RuleParser.amount(in: "rent 1.5L"), 150_000)
        XCTAssertEqual(RuleParser.amount(in: "Rs 1.5L"), 150_000)
        XCTAssertEqual(RuleParser.amount(in: "rent 2L"), 200_000)
        XCTAssertEqual(RuleParser.amount(in: "car 2 crore"), 20_000_000)
        XCTAssertEqual(RuleParser.amount(in: "50 hazaar rent"), 50_000)
    }

    // MARK: pcl-3 Hinglish (offline parser)

    func testTrace_hinglish() {
        XCTAssertEqual(parse("papa se 5000 mile").kind, .expense)
        XCTAssertEqual(parse("rahul ko 2000 udhaar diye").kind, .expense)
        XCTAssertEqual(parse("rahul ko 2000 wapas diye").kind, .repaidToMe)
        XCTAssertEqual(parse("rahul ko 2000 wapas diye").person, "")
        XCTAssertEqual(parse("kal 200 auto").date, now)
    }

    func testHinglishMoneyWords() { // QA finding pcl-3
        XCTAssertEqual(parse("papa se 5000 mile").kind, .income)
        let lent = parse("rahul ko 2000 udhaar diye")
        XCTAssertEqual(lent.kind, .lent); XCTAssertEqual(lent.person, "Rahul")
        XCTAssertEqual(parse("rahul se 1000 udhaar liye").kind, .borrowed)
        let back = parse("rahul ko 2000 wapas diye")
        XCTAssertEqual(back.kind, .repaidByMe); XCTAssertEqual(back.person, "Rahul")
        XCTAssertEqual(parse("kal 200 auto").date, cal.date(byAdding: .day, value: -1, to: now))
    }

    // MARK: pcl-4 Devanagari script and native digits

    func testProbe_nativeDigits() {
        // Mechanism probe: Swift Regex \d is Unicode-aware; Decimal(string:) is expected to read ASCII digits only.
        print("QA pcl-4 probe: Decimal(string: \"५०\") = \(String(describing: Decimal(string: "५०"))), Decimal(string: \"٥٠\") = \(String(describing: Decimal(string: "٥٠")))")
        print("QA pcl-4 probe: amount(चाय ५०) = \(String(describing: RuleParser.amount(in: "चाय ५०")))")
    }

    func testNativeDigits() { // QA finding pcl-4 (needs CI run)
        XCTAssertEqual(RuleParser.amount(in: "चाय ५०"), 50)
        XCTAssertEqual(RuleParser.amount(in: "chai ٥٠"), 50)
    }

    func testTrace_devanagariWords() {
        let e = parse("राहुल को 2000 उधार दिए")
        XCTAssertEqual(e.kind, .expense); XCTAssertEqual(e.category, "Other"); XCTAssertEqual(e.amount, 2000)
        XCTAssertEqual(parse("दूध 60").category, "Other")
    }

    func testDevanagariWords() { // QA finding pcl-4
        XCTAssertEqual(parse("राहुल को 2000 उधार दिए").kind, .lent)
        XCTAssertEqual(parse("दूध 60").category, "Groceries")
    }

    // MARK: pcl-5 decimal-comma locales

    func testTrace_germanNumbers() {
        defer { Currency.current = Currency(code: "INR") }
        Currency.current = Currency(code: "EUR")
        XCTAssertEqual(RuleParser.amount(in: "€ 1.234,56 bei REWE"), Decimal(string: "1.234"))
        XCTAssertEqual(RuleParser.amount(in: "Kartenzahlung 1.234,56 EUR"), 56)
    }

    func testGermanNumbers() { // QA finding pcl-5
        defer { Currency.current = Currency(code: "INR") }
        Currency.current = Currency(code: "EUR")
        XCTAssertEqual(RuleParser.amount(in: "€ 1.234,56 bei REWE"), Decimal(string: "1234.56"))
        XCTAssertEqual(RuleParser.amount(in: "Kartenzahlung 1.234,56 EUR"), Decimal(string: "1234.56"))
        XCTAssertEqual(RuleParser.amount(in: "12,50 € Kaffee"), Decimal(string: "12.5")) // already works (euro rule)
    }

    // MARK: pcl-13 a bare name does not answer "Who was this with?"

    func testTrace_replyWithName() {
        let e = parse("lent 2000")
        XCTAssertEqual(e.question, "Who was this with?")
        let a = e.answered("Rahul", info: parse("Rahul"))
        XCTAssertEqual(a.person, ""); XCTAssertEqual(a.question, "Who was this with?")
    }

    func testReplyWithNameFillsPerson() { // QA finding pcl-13
        let e = parse("lent 2000")
        let a = e.answered("Rahul", info: parse("Rahul"))
        XCTAssertEqual(a.person, "Rahul"); XCTAssertFalse(a.needsInput)
    }

    // MARK: pcl-11 ISO8601 format style is UTC (App/StatementSections.swift:196 names the shared CSV with it)

    func testSharedCSVNameMonthInIST() { // QA finding pcl-11
        let dec1At0015IST = Date(timeIntervalSince1970: 1_796_064_300) // 2026-11-30 18:45 UTC
        XCTAssertEqual(dec1At0015IST.formatted(.iso8601.year().month()), "2026-12")
    }

    // MARK: Regression guards (expected to PASS today)

    func testIndianGroupingAndRounding() {
        XCTAssertEqual(money(10_000_000), "₹1,00,00,000")
        XCTAssertEqual(money(-150_000), "-₹1,50,000")
        XCTAssertEqual(money(Decimal(string: "0.005")!), "₹0.01")
        XCTAssertEqual(RuleParser.amount(in: "INR 1,50,000.00 debited from A/c XX1234"), 150_000)
        XCTAssertEqual(RuleParser.amount(in: "Rs.640.00 debited from A/c XX4821 on 20-11-26 to VPA blinkit@ybl. UPI Ref 631233445566"), 640)
        XCTAssertEqual(RuleParser.amount(in: "₹1.5 lakh rent"), 150_000)
        defer { Currency.current = Currency(code: "INR") }
        Currency.current = Currency(code: "USD")
        XCTAssertEqual(money(Decimal(string: "1234567.5")!), "$1,234,567.50")
    }

    func testISTMonthBoundary() {
        var ist = Calendar(identifier: .gregorian); ist.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let lateNov = Date(timeIntervalSince1970: 1_796_061_600) // 30 Nov 2026 23:30 IST
        let earlyDec = Date(timeIntervalSince1970: 1_796_064_300) // 1 Dec 2026 00:15 IST
        let a = Entry(date: lateNov, raw: "dinner 500", amount: 500, category: "Dining Out")
        let b = Entry(date: earlyDec, raw: "snacks 70", amount: 70, category: "Dining Out")
        let nov = Statement.summary(for: lateNov, entries: [a, b], calendar: ist)
        XCTAssertEqual(nov.month, "November"); XCTAssertEqual(nov.spent, 500)
        let dec = Statement.summary(for: earlyDec, entries: [a, b], calendar: ist)
        XCTAssertEqual(dec.month, "December"); XCTAssertEqual(dec.spent, 70); XCTAssertEqual(dec.previousSpent, 500)
    }
}
