import XCTest
@testable import LedgerCore

/// QA 2026-12-19 (unit-core). Expected values traced by hand from LedgerCore at ce58fc1; NOT run yet.
/// Copy into LedgerCore/Tests/LedgerCoreTests/ and run `swift test`.
/// Tests marked "// QA finding core-N" are expected to FAIL until that finding is fixed.
final class LedgerCoreQATests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    let now = Date(timeIntervalSince1970: 1_795_132_800) // 2026-11-20 UTC

    func parse(_ s: String) -> Entry { RuleParser.parse(s, now: now, calendar: cal) }
    func at(_ s: String, daysAgo: Double) -> Entry { var e = parse(s); e.date = now - daysAgo * 86_400; return e }
    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    // MARK: RuleParser amounts

    func testAmountIndianGroupingWithoutSymbol() { XCTAssertEqual(RuleParser.amount(in: "rent 1,50,000"), 150_000) }
    func testAmountRsDotNoSpace() { XCTAssertEqual(RuleParser.amount(in: "Rs.500 chai"), 500) }
    func testAmountRupeeSymbolWithSpace() { XCTAssertEqual(RuleParser.amount(in: "₹ 500 lunch"), 500) }
    func testAmountINRNoSpace() { XCTAssertEqual(RuleParser.amount(in: "INR500 debited"), 500) }
    func testAmountSlashDash() { XCTAssertEqual(RuleParser.amount(in: "paid rs. 1,500/- for tuition"), 1500) }
    func testAmountRupeesWord() { XCTAssertEqual(RuleParser.amount(in: "500 rupees petrol"), 500) }
    func testAmountDecimal() { XCTAssertEqual(RuleParser.amount(in: "Rs 99.50 chai"), Decimal(string: "99.5")) }
    func testAmountLakhLacThousand() {
        XCTAssertEqual(RuleParser.amount(in: "1.5 lakh car"), 150_000)
        XCTAssertEqual(RuleParser.amount(in: "2 lacs deposit"), 200_000)
        XCTAssertEqual(RuleParser.amount(in: "5 thousand rent"), 5000)
    }
    func testAmountLargestBareNumber() { XCTAssertEqual(RuleParser.amount(in: "3 coffee 450"), 450) }
    func testAmountNegativeSignIgnored() { XCTAssertEqual(RuleParser.amount(in: "-500 adjustment"), 500) }
    func testAmountZeroNeedsInput() { XCTAssertEqual(parse("0 spent on snacks").question, "How much was it?") }
    func testAmountHugeMarked() { XCTAssertEqual(RuleParser.amount(in: "₹12,34,567 car"), 1_234_567) }
    func testAmountAccountMaskSkipped() { XCTAssertEqual(RuleParser.amount(in: "debited 50 from A/c XX123456"), 50) }
    func testAmountPhoneSkipped() { XCTAssertEqual(RuleParser.amount(in: "call 9876543210 paid 300"), 300) }
    func testAmountOrdinalSkipped() { XCTAssertEqual(RuleParser.amount(in: "on the 21st paid 300 for gas"), 300) }
    func testAmountKmIsNotThousand() { XCTAssertEqual(RuleParser.amount(in: "5 km auto 120"), 120) }
    func testAmountBalanceAfterIsSkipped() {
        XCTAssertEqual(RuleParser.amount(in: "Rs 120 spent on card XX1234 at CAFE. Avl Bal Rs 900"), 120)
    }

    func testAmountHugeUnmarked() { // QA finding core-21
        XCTAssertEqual(RuleParser.amount(in: "flat booking 15,00,000"), 1_500_000)
    }
    func testAmountTimeIsNotAmount() { // QA finding core-11
        XCTAssertEqual(RuleParser.amount(in: "chai 20 at 5:30"), 20)
    }
    func testAmountDateIsNotAmount() { // QA finding core-11
        XCTAssertEqual(RuleParser.amount(in: "chai 20 on 25/11"), 20)
    }
    func testAmountHazaar() { // QA finding core-12
        XCTAssertEqual(RuleParser.amount(in: "2 hazaar ka petrol"), 2000)
    }
    func testAmountLakhShorthandL() { // QA finding core-31
        XCTAssertEqual(RuleParser.amount(in: "₹2.5L car down payment"), 250_000)
    }
    func testAmountBalanceFirstShortBalance() { // QA finding core-13
        XCTAssertEqual(RuleParser.amount(in: "Avl Bal Rs 900. Rs 120 spent on card XX1234 at CAFE"), 120)
    }

    // MARK: RuleParser kind, person, date

    func testDebitedIsExpense() { XCTAssertEqual(parse("Rs 500 debited from A/c XX1234").kind, .expense) }
    func testCreditedIsIncome() {
        let e = parse("Rs 500 credited to A/c XX1234")
        XCTAssertEqual(e.kind, .income); XCTAssertEqual(e.category, "Income")
    }
    func testLentBorrowedPaidBack() {
        let lent = parse("lent 500 to Amit")
        XCTAssertEqual(lent.kind, .lent); XCTAssertEqual(lent.person, "Amit")
        let borrowed = parse("borrowed 1000 from Neha")
        XCTAssertEqual(borrowed.kind, .borrowed); XCTAssertEqual(borrowed.person, "Neha")
        let back = parse("paid back 2000 to Rahul")
        XCTAssertEqual(back.kind, .repaidByMe); XCTAssertEqual(back.person, "Rahul"); XCTAssertEqual(back.amount, 2000)
    }
    func testGotSalary() {
        let e = parse("got salary 50000")
        XCTAssertEqual(e.kind, .income); XCTAssertEqual(e.category, "Salary")
    }
    func testFlightBackIsTravelExpense() { // QA finding core-10
        let e = parse("flight back to Delhi 5400")
        XCTAssertEqual(e.kind, .expense); XCTAssertEqual(e.category, "Travel"); XCTAssertEqual(e.person, "")
    }
    func testUberBackHomeIsExpense() { // QA finding core-10
        XCTAssertEqual(parse("uber back home 250").kind, .expense)
    }
    func testNameBeforeReturned() { // QA finding core-10
        let e = parse("Rahul returned 500")
        XCTAssertEqual(e.kind, .repaidToMe)
        XCTAssertEqual(e.person, "Rahul")
    }
    func testDayBeforeYesterday() { // QA finding core-32
        XCTAssertEqual(parse("day before yesterday auto 100").date, cal.date(byAdding: .day, value: -2, to: now))
    }

    // MARK: RuleParser categories and methods

    func testCategoriesThatWork() {
        XCTAssertEqual(parse("petrol 500").category, "Transport")
        XCTAssertEqual(parse("medicine 200").category, "Health")
        XCTAssertEqual(parse("haircut 300").category, "Personal Care")
        XCTAssertEqual(parse("irctc 1200").category, "Travel")
        XCTAssertEqual(parse("gift 1000").category, "Gift")
    }
    func testOrderedShoesIsShopping() { // QA finding core-15
        XCTAssertEqual(parse("ordered shoes from myntra 1999").category, "Online Shopping")
    }
    func testHospitalBillIsHealth() { // QA finding core-15
        XCTAssertEqual(parse("hospital bill 5000").category, "Health")
    }
    func testTeacherFeesIsEducation() { // QA finding core-15
        XCTAssertEqual(parse("tuition teacher fees 3000").category, "Education")
    }
    func testNetflixAutopayIsSubscription() { // QA finding core-15
        XCTAssertEqual(parse("Rs 649 debited from A/c XX1234 to NETFLIX on autopay").category, "Subscriptions")
    }
    func testMethods() {
        XCTAssertEqual(parse("500 via gpay for lunch").method, "UPI")
        XCTAssertEqual(parse("500 cash for lunch").method, "Cash")
        XCTAssertEqual(parse("imps 5000 rent").method, "Bank Transfer")
        XCTAssertEqual(parse("bank transfer 5000 rent").method, "Bank Transfer")
        XCTAssertEqual(parse("paid by debit card 300 lunch").method, "Debit Card")
        XCTAssertEqual(parse("cc 2000 shoes").method, "Credit Card")
    }

    // MARK: MessageFilter

    func testOTPIsFormStillCaught() {
        XCTAssertEqual(MessageFilter.ignoreReason("Your OTP is 123456 for txn of Rs 500"), "an OTP")
    }
    func testPromoSenderTrimmed() { XCTAssertTrue(MessageFilter.isPromo(sender: " AD-AMAZON-P ")) }
    func testBalanceOnlyIsNotTransaction() {
        XCTAssertNotNil(MessageFilter.ignoreReason("Your A/c XX1234 balance is Rs 5,000"))
    }
    func testRefundedWordIsTransaction() { // QA finding core-1
        XCTAssertNil(MessageFilter.ignoreReason("Rs 649 refunded to your card XX1234 for your Amazon order"))
    }
    func testReversalWordIsTransaction() { // QA finding core-1
        XCTAssertNil(MessageFilter.ignoreReason("Reversal of Rs 500 for Amazon order on card XX1234"))
    }
    func testOTPForPurchaseIsForm() { // QA finding core-6
        XCTAssertEqual(MessageFilter.ignoreReason("OTP for online purchase of Rs. 2,499.00 at AMAZON thru State Bank Debit Card ending 1234 is 482913. Do not share it with anyone."), "an OTP")
    }
    func testOTPDigitsIsOTPForm() { // QA finding core-6
        XCTAssertEqual(MessageFilter.ignoreReason("482913 is OTP for INR 2,499.00 txn on ICICI Bank Card XX5003 at AMAZON"), "an OTP")
    }
    func testDeclinedIsFailed() { // QA finding core-7
        XCTAssertEqual(MessageFilter.ignoreReason("Txn of Rs 2,000.00 on HDFC Bank Card XX1234 at AMAZON declined due to incorrect PIN."), "a failed payment")
    }
    func testPlainFailedIsFailed() { // QA finding core-7
        XCTAssertEqual(MessageFilter.ignoreReason("UPI transaction of Rs 300.00 to blinkit@ybl failed."), "a failed payment")
    }
    func testExecutedEMandateIsKept() { // QA finding core-19
        XCTAssertNil(MessageFilter.ignoreReason("Rs 649.00 debited from A/c XX1234 on 05-12-26 towards e-mandate for NETFLIX. -HDFC Bank"))
    }
    func testChatWithUPIIsNotTransaction() { // QA finding core-20
        XCTAssertNotNil(MessageFilter.ignoreReason("Sent you 500 on UPI, check"))
    }
    func testAtmosphereIsNotATM() { // QA finding core-20
        XCTAssertNotNil(MessageFilter.ignoreReason("great atmosphere at the party, paid 500 for drinks"))
    }

    // MARK: Refund (the open Amazon refund bug)

    func testAmazonFullRefundMatches() {
        let purchase = at("Rs 1,499.00 spent on HDFC Bank Card XX1234 at AMAZON", daysAgo: 3)
        let text = "Refund of Rs.1,499.00 for your Amazon order 402-1234567-1234567 has been credited to your card XX1234"
        XCTAssertNil(MessageFilter.ignoreReason(text))
        let refund = parse(text)
        XCTAssertTrue(Refund.isRefund(refund)); XCTAssertEqual(refund.amount, 1499)
        XCTAssertEqual(Refund.match(for: refund, in: [purchase])?.id, purchase.id)
    }
    func testAmazonPayBalanceRefundMatches() {
        let purchase = at("Rs 649.00 spent on HDFC Bank Card XX1234 at AMAZON", daysAgo: 3)
        let text = "Refund of Rs 649.00 for your Amazon order has been credited to your Amazon Pay balance"
        XCTAssertNil(MessageFilter.ignoreReason(text))
        XCTAssertEqual(Refund.match(for: parse(text), in: [purchase])?.id, purchase.id)
    }
    func testPartialRefundSameBankFooter() { // QA finding core-2
        let p1 = at("Rs.2,499.00 debited from A/c XX4821 on 25-11-26 to VPA amazon@apl. UPI Ref 633011112222. Never share OTP/PIN with anyone. -HDFC Bank", daysAgo: 3)
        let p2 = at("Rs.640.00 debited from A/c XX4821 on 26-11-26 to VPA blinkit@ybl. UPI Ref 633022223333. Never share OTP/PIN with anyone. -HDFC Bank", daysAgo: 2)
        let text = "Rs.500.00 credited to A/c XX4821 on 28-11-26 for refund from amazon@apl. UPI Ref 633099998888. Never share OTP/PIN with anyone. -HDFC Bank"
        XCTAssertNil(MessageFilter.ignoreReason(text))
        let refund = parse(text)
        XCTAssertTrue(Refund.isRefund(refund)); XCTAssertEqual(refund.amount, 500)
        XCTAssertEqual(Refund.match(for: refund, in: [p1, p2])?.id, p1.id)
    }
    func testRefundNeverGoesToOtherCard() { // QA finding core-3
        let a = at("INR 1,999.00 spent using ICICI Bank Card XX5003 on 25-Nov-26 on AMZN MKTP IN.", daysAgo: 2)
        let b = at("Rs 3,000.00 spent on HDFC Bank Card XX4821 at AMAZON", daysAgo: 20)
        let refund = parse("Refund of INR 500.00 from AMAZON credited to your ICICI Bank Card XX5003")
        XCTAssertNotEqual(Refund.match(for: refund, in: [a, b])?.id, b.id)
    }
    func testCreditedBackIsRefund() { // QA finding core-4
        XCTAssertTrue(Refund.isRefund(parse("Rs.500.00 credited back to your HDFC Bank Card XX1234 as refund from Amazon")))
    }
    func testReversalMentioningDebitedIsIncome() { // QA finding core-5
        let e = parse("Your A/c XX1234 has been credited with Rs 500.00 on 20-11-26 towards reversal of amount debited for UPI txn Ref 632011112222")
        XCTAssertEqual(e.kind, .income)
    }
    func testRefundOnSplitPurchaseIsCandidate() { // QA finding core-16
        let bought = at("Rs 3,000.00 spent on HDFC Bank Card XX4821 at AMAZON", daysAgo: 2)
        let split = Split.apply(SplitRequest(others: 2), to: bought).updated
        XCTAssertEqual(split.amount, 1000); XCTAssertEqual(split.splitTotal, 3000)
        let refund = parse("Refund of Rs 1,500.00 from AMAZON credited to your HDFC Bank Card XX4821")
        XCTAssertTrue(Refund.candidates(for: refund, in: [split]).contains { $0.id == split.id })
    }
    func testCardForms() {
        XCTAssertEqual(Refund.card("debited from A/c XX4821 on"), "4821")
        XCTAssertEqual(Refund.card("on your Card ending in 1007 at"), "1007")
        XCTAssertEqual(Refund.card("debited from a/c **3301 at"), "3301")
    }
    func testCardEndingWith() { // QA finding core-27
        XCTAssertEqual(Refund.card("Refund of Rs 500 credited to your SBI Card ending with 4321"), "4321")
    }
    func testApplyNeverNegative() {
        let p = Entry(date: now, raw: "shoes", amount: 500)
        let r = Entry(date: now, raw: "refund", amount: 800, kind: .income)
        let after = Refund.apply(r, to: p)
        XCTAssertEqual(after.amount, 0); XCTAssertEqual(after.refunded, 800)
    }
    func testFullRefundIsComplete() { // QA finding core-17
        let swiggy = parse("Rs 799.00 debited from A/c XX3301 to VPA swiggy@ybl. UPI Ref 631277665544")
        let back = parse("Rs 799.00 reversed to your Axis Bank A/c XX3301 on 12-11-26 for failed UPI txn Ref 631277665544")
        let after = Refund.apply(back, to: swiggy)
        XCTAssertEqual(after.amount, 0)
        XCTAssertEqual(after.missingInfo(checkCategory: false), "")
    }
    func testCandidatesSixtyDayWindow() {
        let old = Entry(date: now - 61 * 86_400, raw: "x at AMAZON", amount: 1000)
        let recent = Entry(date: now - 59 * 86_400, raw: "y at AMAZON", amount: 1000)
        let refund = Entry(date: now, raw: "Refund from AMAZON", amount: 500, kind: .income)
        XCTAssertEqual(Refund.candidates(for: refund, in: [old, recent]).map(\.id), [recent.id])
    }

    // MARK: Split

    func testSplit1000ThreeWaysAddsBack() {
        let (me, owed) = Split.apply(SplitRequest(others: 2), to: Entry(date: now, raw: "dinner", amount: 1000))
        XCTAssertEqual(me.amount, Decimal(string: "333.34"))
        XCTAssertEqual(owed.map(\.amount), [Decimal(string: "333.33"), Decimal(string: "333.33")])
        XCTAssertEqual(owed.compactMap(\.amount).reduce(me.amount!, +), 1000)
    }
    func testSplit100SevenWaysAddsBack() {
        let (me, owed) = Split.apply(SplitRequest(others: 6), to: Entry(date: now, raw: "cab", amount: 100))
        XCTAssertEqual(owed.first?.amount, Decimal(string: "14.29"))
        XCTAssertEqual(me.amount, Decimal(string: "14.26"))
        XCTAssertEqual(owed.compactMap(\.amount).reduce(me.amount!, +), 100)
    }
    func testSplitWays() { XCTAssertEqual(Split.parse("split dinner 3 ways")?.others, 2) }
    func testSplitHeGave() { XCTAssertEqual(Split.parse("split the cab, he gave 200")?.contributed, 200) }
    func testSplitIPaidMeansMe() { // QA finding core-8
        let r = Split.parse("I paid 1200 for dinner, split with Rahul")!
        XCTAssertNil(r.contributed); XCTAssertFalse(r.alreadyPaid)
        let (me, owed) = Split.apply(r, to: Entry(date: now, raw: "dinner 1200", amount: 1200, category: "Dining Out"))
        XCTAssertEqual(me.amount, 600); XCTAssertEqual(owed.count, 1)
    }
    func testSplitIPaidAtEnd() { // QA finding core-8
        XCTAssertEqual(Split.parse("split 1200 dinner with Rahul, I paid")?.alreadyPaid, false)
    }
    func testSplitACIsNotASplit() { // QA finding core-26
        XCTAssertNil(Split.parse("split AC service 600"))
    }

    // MARK: Currency and money()

    func testMoneyIndianGrouping() {
        XCTAssertEqual(money(12_345_678), "₹1,23,45,678")
        XCTAssertEqual(money(999), "₹999"); XCTAssertEqual(money(1000), "₹1,000")
        XCTAssertEqual(money(Decimal(string: "0.5")!), "₹0.50")
        XCTAssertEqual(money(Decimal(string: "1.005")!), "₹1.01")
    }
    func testMoneyUSDGrouping() {
        defer { Currency.current = Currency(code: "INR") }
        Currency.current = Currency(code: "USD")
        XCTAssertEqual(money(Decimal(string: "1234567.5")!), "$1,234,567.50")
    }
    func testGBPLedger() {
        defer { Currency.current = Currency(code: "INR") }
        Currency.current = Currency(code: "GBP")
        XCTAssertEqual(RuleParser.amount(in: "£45.20 spent at TESCO"), Decimal(string: "45.2"))
        XCTAssertNil(RuleParser.amount(in: "Rs 500 debited from A/c XX1234"))
    }
    func testINRLedgerForeignIsEmpty() { XCTAssertNil(RuleParser.amount(in: "USD 12.99 spent at NETFLIX")) }

    // MARK: Statement

    func testStatementRefundLowersSpent() {
        let shoes = parse("1000 spent on shoes")
        let after = Refund.apply(Entry(date: now, raw: "refund", amount: 400, kind: .income), to: shoes)
        let s = Statement.summary(for: now, entries: [after], calendar: cal)
        XCTAssertEqual(s.spent, 600); XCTAssertEqual(s.categories, [Statement.Line(name: "Shopping", amount: 600)])
    }
    func testStatementEmptyMonth() {
        let s = Statement.summary(for: date(2026, 9, 10), entries: [], calendar: cal)
        XCTAssertEqual(s.sentence, "No entries in September."); XCTAssertEqual(s.spent, 0)
    }
    func testPaceFebruaryHas28Days() {
        XCTAssertEqual(Statement.summary(for: date(2026, 2, 15), entries: [], calendar: cal).pace.count, 28)
    }
    func testPeopleBalanceRunsAcrossMonths() {
        let lent = Entry(date: date(2026, 10, 10), raw: "lent", amount: 500, kind: .lent, category: "Loan", person: "Rahul")
        let back = Entry(date: date(2026, 11, 5), raw: "got back", amount: 200, kind: .repaidToMe, category: "Loan", person: "Rahul")
        XCTAssertEqual(Statement.summary(for: date(2026, 10, 15), entries: [lent, back], calendar: cal).people,
                       [Statement.Line(name: "Rahul", amount: 500)])
        XCTAssertEqual(Statement.summary(for: now, entries: [lent, back], calendar: cal).people,
                       [Statement.Line(name: "Rahul", amount: 300)])
    }
    func testTripLineIsThisMonthOnly() { // QA finding core-22
        var nov = Entry(date: date(2026, 11, 10), raw: "hotel", amount: 5000, category: "Travel"); nov.trip = "Goa"
        var dec = Entry(date: date(2026, 12, 2), raw: "cab", amount: 3000, category: "Transport"); dec.trip = "Goa"
        XCTAssertEqual(Statement.summary(for: now, entries: [nov, dec], calendar: cal).trips, [Statement.Line(name: "Goa", amount: 5000)])
    }
    func testMidnightBelongsToOneMonth() { // QA finding core-23 (needs CI run: DateInterval.contains end-inclusive)
        let midnight = Entry(date: date(2026, 12, 1, 0), raw: "dinner", amount: 700, category: "Dining Out")
        XCTAssertEqual(Statement.summary(for: now, entries: [midnight], calendar: cal).spent, 0)
    }

    // MARK: Trip, Suggest, DeleteCommand

    func testTripStartAndEndPhrases() {
        XCTAssertEqual(TripCommand.parse("trip to goa starting"), .start("Goa"))
        XCTAssertEqual(TripCommand.parse("my trip is over"), .end)
    }
    func testSuggestDistance() {
        XCTAssertEqual(Suggest.distance("delte", "delete"), 1)
        XCTAssertEqual(Suggest.distance("", "abc"), 3)
    }
    func testSentIsNotATypoOfLent() { // QA finding core-24
        XCTAssertNil(Suggest.forInput("sent 500 to Rahul", entries: [], activeTrip: nil).didYouMean)
    }
    func testDeleteYesterdaysSnacks() {
        var old = parse("1500 spent on snacks"); old.date = cal.date(byAdding: .day, value: -1, to: now)!
        let uber = parse("200 uber")
        let r = DeleteCommand.parse("delete yesterday's snacks")!
        XCTAssertEqual(r.dayOffset, -1)
        XCTAssertEqual(DeleteCommand.matches(r, in: [old, uber], now: now, calendar: cal), [old.id])
    }
    func testDeleteCurlyApostrophe() {
        var old = parse("1500 spent on snacks"); old.date = cal.date(byAdding: .day, value: -1, to: now)!
        let uber = parse("200 uber")
        let r = DeleteCommand.parse("delete today’s entries")!
        XCTAssertEqual(DeleteCommand.matches(r, in: [old, uber], now: now, calendar: cal), [uber.id])
    }
    func testDeleteExceptSelectsNothing() { // QA finding core-25
        let rent = parse("rent 15000"), uber = parse("200 uber")
        let r = DeleteCommand.parse("delete everything except rent")!
        XCTAssertFalse(DeleteCommand.matches(r, in: [rent, uber], now: now, calendar: cal) == [rent.id])
    }

    // MARK: Shop memory

    func testFooterWordsAreNotAShop() { // QA finding core-14
        var blinkit = parse("Rs.640.00 debited from A/c XX4821 on 12-11-26 to VPA blinkit@ybl. UPI Ref 631233445566. Never share OTP/PIN with anyone. -HDFC Bank")
        blinkit.category = "Groceries"; blinkit.picked = true
        let ramesh = parse("Rs.250.00 debited from A/c XX4821 on 13-11-26 to VPA ramesh.k@okicici. UPI Ref 631299887766. Never share OTP/PIN with anyone. -HDFC Bank")
        XCTAssertNil(Shop.lastCategory(for: ramesh, in: [blinkit]))
    }

    // MARK: CSV

    func testCSVUnicodeCommasQuotesNewlines() throws {
        var e = parse("दूध 60"); e.note = "café, \"Amul\"\nline 2 ₹"
        let back = try XCTUnwrap(CSV.decode(CSV.encode([e])).first)
        XCTAssertEqual(back.raw, "दूध 60"); XCTAssertEqual(back.note, e.note)
    }
    func testCSVDefusesTabAndCR() throws {
        var e = parse("\r=cmd()"); e.note = "\t=1+1"
        let csv = CSV.encode([e])
        XCTAssertFalse(csv.contains(",\t") || csv.contains(",\"\r"))
        let back = try XCTUnwrap(CSV.decode(csv).first)
        XCTAssertEqual(back.note, "\t=1+1"); XCTAssertEqual(back.raw, "\r=cmd()")
    }
    func testCSVEmptyAndHeaderOnly() throws {
        XCTAssertTrue(try CSV.decode("").isEmpty)
        XCTAssertTrue(try CSV.decode("id,date,amount,kind\n").isEmpty)
    }
    func testCSVMissingAmountStaysNil() throws {
        XCTAssertNil(try CSV.decode(CSV.encode([parse("spent on snacks")])).first?.amount)
    }
    func testCSVBadKindThrows() {
        XCTAssertThrowsError(try CSV.decode("date,kind\n2026-11-20T00:00:00Z,spent"))
    }
    func testCSVReorderedColumnsAndBOM() throws {
        let a = try XCTUnwrap(CSV.decode("kind,date,amount\nexpense,2026-11-20T10:00:00Z,250").first)
        XCTAssertEqual(a.amount, 250); XCTAssertEqual(a.kind, .expense)
        let b = try XCTUnwrap(CSV.decode("\u{FEFF}id,date,amount,kind\n,2026-11-20T10:00:00Z,99,income").first)
        XCTAssertEqual(b.amount, 99); XCTAssertEqual(b.kind, .income)
    }
    func testCSVLeadingApostropheKept() throws { // QA finding core-28
        var e = parse("1500 seat"); e.note = "'+91 seat booked"
        XCTAssertEqual(try CSV.decode(CSV.encode([e])).first?.note, "'+91 seat booked")
    }
    func testCSVWindowsLineBreak() throws { // QA finding core-33
        var e = parse("1500 spent on snacks"); e.note = "a\r\nb"
        XCTAssertEqual(try CSV.decode(CSV.encode([e])).first?.note, "a\r\nb")
    }
    func testCSVFullWidthEqualsDefused() { // QA finding core-34 (needs CI run: spreadsheet behaviour)
        var e = parse("1500 snacks"); e.note = "＝HYPERLINK(\"https://x.example\")"
        XCTAssertFalse(CSV.encode([e]).contains(",＝"))
    }
    func testCSVGroupedAmountNotTruncated() { // QA finding core-30 (needs CI run: Decimal(string:) prefix parsing)
        do {
            let e = try CSV.decode("date,kind,amount\n2026-11-20T10:00:00Z,expense,\"1,500\"")
            XCTAssertEqual(e.first?.amount, 1500) // 1 would be silent data loss; a thrown BadRow is acceptable
        } catch {}
    }
}
