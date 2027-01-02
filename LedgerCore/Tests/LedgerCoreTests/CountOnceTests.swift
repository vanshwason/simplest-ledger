import XCTest
@testable import LedgerCore

/// Wording from real bank and shop texts; numbers, names and accounts are made up.
final class CountOnceTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_795_000_000)

    func sms(_ text: String, min: Double = 0) -> Entry {
        var e = RuleParser.parse(text, now: start.addingTimeInterval(min * 60))
        e.source = "sms"
        let (category, ask) = RuleParser.messageCategory(text, kind: e.kind)
        e.category = category
        e.question = e.missingInfo(checkCategory: ask)
        return e
    }

    // MARK: Same payment, two texts

    func testShopThenBankIsOnePayment() throws {
        let shop = sms("Payment of Rs 450.00 for your Swiggy order is successful.")
        let bank = sms("Your a/c XX2417 is debited for Rs. 450.00 on 22-11-2026 20:58 and credited to a/c XX1615 (UPI Ref no 221146002958).", min: 1)
        XCTAssertEqual(Same.payment(bank, in: [shop])?.id, shop.id)
        XCTAssertEqual(Same.payment(shop, in: [bank])?.id, bank.id) // either order
        let one = Same.merged(bank, with: shop)
        XCTAssertEqual(one.amount, 450); XCTAssertEqual(one.category, "Food Delivery"); XCTAssertEqual(one.texts.count, 2)
        XCTAssertEqual(one.separated().map(\.raw), [bank.raw, shop.raw])
        XCTAssertNil(Same.payment(sms(bank.raw, min: 45), in: [shop])) // too far apart
    }

    func testGatewayThenCard() {
        let gateway = sms("Transaction No. 32573112999 for Rs. 999.00 done for BLOOMS SERVICES PRIVAT... has succeeded Team PayU")
        let card = sms("All Stocked Up! INR 999.00 spent on your IDFC FIRST Bank Credit Card ending XX3754 at BLOOMS SERVICE on 29 DEC 2026 at 12:09 PM. Avbl Limit: INR 283263.", min: 0.1)
        XCTAssertEqual(Same.payment(card, in: [gateway])?.id, gateway.id)
    }

    func testShopSayingItReceivedYourPaymentIsSpending() {
        XCTAssertEqual(sms("We have received your payment of Rs 450 for order 8812.").kind, .expense)
    }

    func testOfficeNoticesOfOneDebit() {
        let a = sms("YOUR ETICKET DEBIT FOR PNR 2266416499 JOURNEY DATE 19-NOV-26 FOR RS. 532/- RECEIVED ON 09-DEC-26. REGARDS PAY OFFICE")
        let b = sms("YOUR DEBIT DOCUMENT OF R-E-TKT FOR RS 532/- RECEIVED ON 09-DEC-26. REGARDS PAY OFFICE", min: 0.1)
        XCTAssertEqual(Same.payment(b, in: [a])?.id, a.id)
    }

    func testTwoRealPaymentsStayTwo() {
        let ride = "AMEX: A transaction of INR 242.00 was made on your Card ending 1008 at UBER on 28-11-2026. Call 18004190691 if this was not made by you."
        XCTAssertNil(Same.payment(sms(ride, min: 12), in: [sms(ride)])) // the same fare twice
        let upi = { (ref: String, to: String) in "Your a/c XX2417 is debited for Rs. 60.00 on 18-12-2026 09:58 and credited to a/c \(to) (UPI Ref no \(ref))." }
        XCTAssertNil(Same.payment(sms(upi("671818222179", "XX5001"), min: 3), in: [sms(upi("671818222111", "XX3842"))]))
        XCTAssertNil(Same.payment(sms("INR 180.00 spent using ICICI Bank Card XX5004 on 18-Dec-26 on MYNTRA.", min: 2),
                                  in: [sms("Rs 180 debited from A/c XX2417 to VPA zepto@ybl")])) // different accounts
        XCTAssertNil(Same.payment(sms("Paid Rs 200 to Zomato successfully", min: 2), in: [sms("Payment of Rs 200 to Blinkit done")]))
        XCTAssertNil(Same.payment(sms("Rs 500 credited to A/c XX2417", min: 1), in: [sms("Rs 500 debited from A/c XX2417")]))
    }

    func testTwoOrdersEachWithTheirBankText() {
        let shop = "Payment of Rs 450.00 for your Swiggy order is successful."
        let bank = { (ref: String) in "Rs 450.00 debited from A/c XX2417 to VPA swiggy@icici (UPI Ref \(ref))" }
        let first = Same.merged(sms(shop), with: sms(bank("432112345111"), min: 1))
        XCTAssertNil(Same.payment(sms(shop, min: 15), in: [first]))
        let second = sms(shop, min: 15)
        XCTAssertEqual(Same.payment(sms(bank("432112345222"), min: 16), in: [first, second])?.id, second.id)
    }

    // MARK: Own transfers

    let out = "ICICI Bank Acc XX317 debited Rs. 50,000.00 on 01-Dec-26 InfoBIL*NEFT*IN12.Avl Bal Rs. 50,103.83.To dispute call 18002662 or SMS BLOCK 317 to 9215676766"
    let into = "Your a/c no. XXXXXXX2417 is credited for Rs. 50000.00 on 01-12-2026 12:24 and debited from a/c no. XXXXXXX8317 (UPI Ref no 670371546893)"

    func testSalaryMovedToAnotherAccountIsOneTransfer() throws {
        let salary = sms("ICICI Bank Acc XX317 is credited with salary of Rs. 50,000.00 on 30-Nov-26. Info: NEFT-U000000012.", min: -60)
        let a = sms(out), b = sms(into, min: 600)
        XCTAssertEqual(salary.kind, .income); XCTAssertEqual(a.kind, .expense); XCTAssertEqual(b.kind, .income)
        XCTAssertEqual(Transfer.match(b, in: [salary, a])?.id, a.id)
        XCTAssertNil(Transfer.match(a, in: [salary])) // salary is never half of a transfer
        let moved = Transfer.merged(a, with: b)
        XCTAssertEqual(moved.kind, .transfer); XCTAssertEqual(moved.question, "")
        XCTAssertEqual(Transfer.route(moved), "••317 → ••2417")
        XCTAssertEqual(Transfer.route(Transfer.merged(b, with: a)), "••317 → ••2417") // the credit came first
        XCTAssertEqual(moved.separated().map(\.kind), [.expense, .income])
        let s = Statement.summary(for: start, entries: [salary, moved])
        XCTAssertEqual(s.spent, 0); XCTAssertEqual(s.moneyIn, 50_000); XCTAssertEqual(s.moneyOut, 0); XCTAssertEqual(s.moved, 50_000)
    }

    /// StanChart masks the middle of the number ("535xxxx2317"), and both accounts can end in the same digits.
    func testNEFTIntoAnAccountMaskedInTheMiddle() {
        let credit = sms("Dear Customer, there is an NEFT credit of INR 50,000.00 in your account 535xxxx2317 on 01/12/2026.Available Balance:INR 79,451.17 -StanChart", min: 14)
        let a = sms(out)
        XCTAssertEqual(credit.kind, .income); XCTAssertTrue(RuleParser.saysDirection(credit.raw))
        XCTAssertEqual(Account.named(in: credit.raw).own, "2317")
        XCTAssertEqual(Transfer.match(credit, in: [a])?.id, a.id)
        XCTAssertEqual(Transfer.match(a, in: [credit])?.id, credit.id)
        XCTAssertEqual(Transfer.route(Transfer.merged(a, with: credit)), "••317 → ••2317")
        XCTAssertEqual(Cleanup.find(in: [a, credit]).map(\.fix), [.transfer(with: a)])
        XCTAssertNil(Account.named(in: "Info BIL*123456 and 2x500 offer").own)
    }

    /// An old wrong category on one NEFT debit doesn't carry over to the next: the text names no shop.
    func testBankWordingIsNotAShop() {
        var old = sms(out, min: -3000)
        old.category = "Online Shopping"; old.picked = true
        XCTAssertNil(Shop.lastCategory(for: sms(out), in: [old]))
        XCTAssertEqual(RuleParser.messageCategory(out, kind: .expense, guess: "Online Shopping").category, "Other")
    }

    func testNotTransfers() {
        // The credit names somebody else's account.
        XCTAssertNil(Transfer.match(sms(into.replacingOccurrences(of: "8317", with: "9470"), min: 30), in: [sms(out)]))
        // A shop paid from one account, a friend's same amount into another.
        XCTAssertNil(Transfer.match(sms("Rs 850 credited to A/c XX2417 by IMPS", min: 40), in: [sms("INR 850.00 spent using ICICI Bank Card XX5004 on 18-Dec-26 on MYNTRA.")]))
        XCTAssertNil(Transfer.match(sms("Rs 850 credited to A/c XX2417 by IMPS", min: 40), in: [sms("Rs 850 debited from A/c XX317 to VPA swiggy@ybl")]))
        // Into the same account it left.
        XCTAssertNil(Transfer.match(sms("Rs 850 credited to A/c XX317", min: 40), in: [sms("Rs 850 debited from A/c XX317")]))
        // No names, and hours apart.
        XCTAssertNil(Transfer.match(sms("Rs 850 credited to A/c XX2417", min: 300), in: [sms("Rs 850 debited from A/c XX317")]))
        XCTAssertNotNil(Transfer.match(sms("Rs 850 credited to A/c XX2417", min: 60), in: [sms("Rs 850 debited from A/c XX317")]))
    }

    func testCardBillIsNotSpending() {
        let text = "We have received your payment of Rs 9,301.00 on your Amex Card ending 1008. Thank you."
        XCTAssertEqual(MessageFilter.ignoreReason(text), MessageFilter.cardBill)
        XCTAssertEqual(MessageFilter.ignoreReason("Dear Customer, a payment of INR 14,128.00 was received on your Amex Card 1008 on 27/12/2026. It may take 24-48 hours for your payment to be credited. Thank you."), MessageFilter.cardBill)
        XCTAssertNil(MessageFilter.ignoreReason("Payment of Rs 401.00 using your card is successful at Amazon."))
        let bill = sms(text, min: 900)
        let debit = sms("Your a/c XX2417 is debited for Rs. 9301.00 on 03-12-2026 12:10 and credited to a/c XXIPAY (UPI Ref no 670455554927).")
        XCTAssertEqual(Transfer.paid(bill, in: [debit])?.id, debit.id)
        XCTAssertNil(Transfer.paid(bill, in: [sms("Rs 9,301.00 spent on ICICI Bank Card XX5004 on 03-Dec-26 at MYNTRA.")]))
    }

    func testMergedEntriesSurviveABackup() throws {
        let moved = Transfer.merged(sms(out), with: sms(into, min: 5))
        let back = try XCTUnwrap(CSV.decode(CSV.encode([moved])).first)
        XCTAssertEqual(back.kind, .transfer); XCTAssertEqual(back.texts, moved.texts)
        XCTAssertEqual(back.separated().map(\.amount), [50_000, 50_000])
    }

    // MARK: Ads, reminders, categories

    func testAdsAndReminders() {
        XCTAssertEqual(MessageFilter.ignoreReason("Up to Rs.1,100 off coupon received in your Tira account! Your code is DEALRUSH Valid only for 6 hours!"), "an offer")
        XCTAssertNil(MessageFilter.ignoreReason("You paid Rs 450 to Swiggy. Rs 50 off with coupon SAVE50."))
        let due = "AMEX: The payment on your Amex Card ending 1008  is due. Please visit https://go.amex/x to pay or ignore if already paid."
        XCTAssertNotNil(MessageFilter.ignoreReason(due))
        XCTAssertNil(RuleParser.amount(in: due))
        XCTAssertNotNil(MessageFilter.ignoreReason("NEFT of Rs 17,000.00 with Ref N335261234 has been credited to the beneficiary account."))
        XCTAssertNil(MessageFilter.ignoreReason("Rs 500 debited from A/c XX317 and credited to beneficiary XX22"))
    }

    func testCategoryIsOnlyGuessedWhenAShopIsNamed() {
        func c(_ t: String, _ guess: String?) -> String { RuleParser.messageCategory(t, kind: .expense, guess: guess).category }
        let upi = "Your a/c XX2417 is debited for Rs. 70.00 on 22-11-2026 20:58 and credited to a/c XX1615 (UPI Ref no 221146002958).Plz call 18002586465 if not done by you."
        XCTAssertEqual(c(upi, "Food Delivery"), "Other")
        XCTAssertFalse(RuleParser.messageCategory(upi, kind: .expense).ask)
        XCTAssertEqual(c("INR 299.00 spent using ICICI Bank Card XX5004 on 20-Dec-26 on YOUTUBE CYBS. Avl Limit: INR 7,69,788.00.", "Entertainment"), "Subscriptions")
        let pub = "Delicious Purchase! INR 5151.00 spent on your IDFC FIRST Bank Credit Card ending XX3754 at KOKO GASTROPUB on 06 DEC 2026 at 10:45 PM. Enjoy Zero Forex Markup."
        XCTAssertEqual(c(pub, "Dining Out"), "Dining Out")
        XCTAssertEqual(c(pub, "Salary"), "Other")
        XCTAssertEqual(c("AMEX: A transaction of INR 1,277.82 was made on your Card ending 1008 at TATA1MGHEALTH on 27-11-2026.", "Health"), "Health")
        XCTAssertEqual(c("Rs 900 spent on ICICI Bank Card XX5004 on 22-Nov-26 at LAKSHITA. To convert this txn to EMI give a missed call", "Shopping"), "Shopping")
    }

    func testShopNames() {
        XCTAssertEqual(Shop.payee("A transaction of INR 2,464.00 was made on your Card ending 1008 at Myntra on 01-12-2026."), "Myntra")
        XCTAssertEqual(Shop.payee("INR 299.00 spent using ICICI Bank Card XX5004 on 20-Dec-26 on YOUTUBE CYBS. Avl Limit"), "Youtube Cybs")
        XCTAssertEqual(Account.named(in: into).own, "2417"); XCTAssertEqual(Account.named(in: into).other, "8317")
        XCTAssertNil(Account.named(in: "Info: BIL*123456 paid").own)
    }

    // MARK: Home list headings

    func testMonthsAndTenDays() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        func on(_ m: Int, _ d: Int, _ amount: Decimal, _ kind: Kind = .expense) throws -> Entry {
            Entry(date: try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: 0, minute: 5))), raw: "x", amount: amount, kind: kind)
        }
        let months = Periods.months([try on(12, 31, 10), try on(12, 21, 20), try on(12, 20, 5, .transfer), try on(12, 11, 1), try on(12, 10, 2), try on(11, 30, 7)], calendar: cal)
        XCTAssertEqual(months.map(\.spent), [33, 7])
        XCTAssertEqual(months[0].parts.map { "\($0.from)-\($0.to):\($0.entries.count)" }, ["21-31:2", "11-20:2", "1-10:1"])
        XCTAssertEqual(months[1].parts.map { "\($0.from)-\($0.to)" }, ["21-30"])
    }

    // MARK: Clean-up

    func testCleanupSuggestsAndApplies() {
        let otp = sms("977611 is One-Time Password for INR 2195.00 transaction towards AMAZON using ICICI Bank Credit Card XX5004.", min: 0)
        let buy = sms("INR 2,195.00 spent using ICICI Bank Card XX5004 on 27-Nov-26 on AMAZON PAY IN E.", min: 1)
        let shop = sms("Payment of Rs 450.00 for your Swiggy order is successful.", min: 100)
        let bank = sms("Rs 450.00 debited from A/c XX2417 to VPA swiggy@icici (UPI Ref 432112345678)", min: 101)
        var back = sms("AMEX: A transaction of INR 242.77 at UBER on 28-11-2026 has been reversed on your Card ending 1008.", min: 200)
        back.kind = .expense
        let a = sms(out, min: 300), b = sms(into, min: 310)
        var typed = Entry(date: start, raw: "chai 40", amount: 40); typed.category = "Dining Out"
        // An older version kept a full refund's text under its purchase, at ₹0: already right.
        var zero = sms("AMEX: A transaction of INR 420.00 was made on your Card ending 1008 at UBER.\n\nRefund: AMEX: A transaction of INR 420.00 at UBER has been reversed on your Card ending 1008.", min: 250)
        zero.kind = .expense; zero.amount = 0
        let all = [otp, buy, shop, bank, back, zero, a, b, typed]
        let items = Cleanup.find(in: all.shuffled())
        XCTAssertEqual(items.map(\.id), [otp.id, bank.id, back.id, b.id])
        let clean = Cleanup.apply(items, to: all)
        XCTAssertEqual(clean.map(\.id), [buy.id, shop.id, back.id, zero.id, a.id, typed.id])
        XCTAssertEqual(clean.map(\.kind), [.expense, .expense, .income, .expense, .transfer, .expense])
        XCTAssertEqual(Cleanup.find(in: clean), []) // nothing left to suggest
        XCTAssertEqual(Cleanup.apply([], to: all), all)
        // What the app does by itself on opening: only the own-account move, the rest waits for you.
        XCTAssertEqual(Cleanup.ownMoves(in: all).map(\.id), [b.id])
    }

    /// An OTP is only safe to delete when the payment itself is here too.
    func testOTPThatIsTheOnlyRecord() {
        let otp = sms("768211 is One-Time Password for INR 2213.00 transaction towards AMAZON using ICICI Bank Credit Card XX5004.")
        let resent = sms("768212 is One-Time Password for INR 2213.00 transaction towards AMAZON using ICICI Bank Credit Card XX5004.", min: 1)
        let buy = sms("INR 2,213.00 spent using ICICI Bank Card XX5004 on 01-Dec-26 on AMAZON PAY IN E.", min: 2)
        let item = Cleanup.Item(entry: otp, fix: .remove(reason: "an OTP"))
        XCTAssertEqual(Cleanup.find(in: [otp]), [item])
        XCTAssertTrue(Cleanup.onlyRecord(item, in: [otp, resent]))
        XCTAssertFalse(Cleanup.onlyRecord(item, in: [otp, resent, buy]))
    }

    /// A debit told twice, then its credit: all three become one Transfer, and nothing stays behind as spent.
    func testOwnMovesTakeASecondTellingAlong() {
        let a = sms(out), again = sms("Payment of Rs 50000.00 to your beneficiary is successful.", min: 2), b = sms(into, min: 10)
        let chai = sms("Rs 40.00 debited from A/c XX317 to VPA chaiwala@ybl", min: 5)
        let all = [a, again, chai, b]
        let clean = Cleanup.apply(Cleanup.ownMoves(in: all), to: all)
        XCTAssertEqual(clean.map(\.id), [a.id, chai.id])
        XCTAssertEqual(clean.map(\.kind), [.transfer, .expense])
    }
}
