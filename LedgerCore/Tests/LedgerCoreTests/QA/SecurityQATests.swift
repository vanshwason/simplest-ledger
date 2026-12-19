import XCTest
@testable import LedgerCore

/// QA 2026-12-19, security pass. Not run yet: needs `swift test` on a Mac (copy into LedgerCore/Tests/LedgerCoreTests).
/// Expected values were traced by hand from the code at ce58fc1. Tests marked "// QA finding" are expected to FAIL until fixed;
/// the others document current behaviour (characterization) or guard a fix against regressions.
final class SecurityQATests: XCTestCase {
    var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    let now = Date(timeIntervalSince1970: 1_795_132_800) // 2026-11-20 UTC

    func parse(_ s: String, at date: Date? = nil) -> Entry { RuleParser.parse(s, now: date ?? now, calendar: cal) }

    // MARK: sec-14 OTP wordings that slip through and become expenses

    static let otpWordings = [
        "482913 is OTP for txn of INR 2,499.00 at AMAZON on ICICI Bank Credit Card XX1234. Valid for 10 mins. Do not share it with anyone.",
        "OTP for online purchase of Rs. 2000.00 at AMAZON thru State Bank Debit Card ending 1234 is 123456. Do not share this with anyone.",
        "Your OTP for txn of Rs 5000 at FLIPKART is 123456",
    ]

    func testOTPWordingsAreSkipped() {
        for text in Self.otpWordings {
            XCTAssertNotNil(MessageFilter.ignoreReason(text), text) // QA finding sec-14
        }
    }

    /// What happens today to the first wording: a silent, complete expense (no Needs input).
    func testOTPBecomesSilentExpenseToday() {
        let e = parse(Self.otpWordings[0])
        XCTAssertEqual(e.amount, 2499); XCTAssertEqual(e.kind, .expense)
        XCTAssertEqual(e.category, "Online Shopping"); XCTAssertEqual(e.method, "Credit Card")
        XCTAssertFalse(e.needsInput)
    }

    /// Guard for the sec-14 fix: a real debit that only *mentions* OTP must still be kept.
    func testDebitMentioningOTPIsKept() {
        let hdfc = "Rs.640.00 debited from A/c XX4821 on 12-11-26 to VPA blinkit@ybl. UPI Ref 631233445566. Never share OTP/PIN with anyone. -HDFC Bank"
        XCTAssertNil(MessageFilter.ignoreReason(hdfc))
    }

    // MARK: sec-1 spoofed bank text from an ordinary number

    static let spoof = "Rs 49,999 debited from A/c XX1234 for UPI txn to VPA amazon@apl. -HDFC Bank"

    func testSpoofFromPhoneNumberIsNotTrusted() {
        // Decided: not skipped, but not trusted either. The app puts it in Needs input with this question.
        XCTAssertFalse(MessageFilter.isBankSender("+919812345678")) // QA finding sec-1
        XCTAssertFalse(MessageFilter.isBankSender("someone@icloud.com")) // QA finding sec-1 (iMessage)
        XCTAssertTrue(MessageFilter.isBankSender("JD-HDFCBK-S"))
        XCTAssertTrue(MessageFilter.isBankSender(nil))
    }

    func testBankShapedSenderStillTrusted() {
        XCTAssertNil(MessageFilter.ignoreReason(Self.spoof, sender: "JD-HDFCBK-S"))
        XCTAssertNil(MessageFilter.ignoreReason(Self.spoof, sender: "AX-HDFCBK-T"))
    }

    /// Today the spoof is a complete expense, so no notification tells the user.
    func testSpoofIsCompleteExpenseToday() {
        let e = parse(Self.spoof)
        XCTAssertEqual(e.amount, 49_999); XCTAssertEqual(e.kind, .expense)
        XCTAssertEqual(e.category, "Online Shopping"); XCTAssertEqual(e.method, "UPI")
        XCTAssertFalse(e.needsInput)
    }

    // MARK: sec-2 an outsider's refund text edits a real purchase (characterization; the fix belongs in Store.addFromMessage)

    func testOutsiderRefundZeroesRealPurchase() {
        let purchase = parse("Rs.640.00 debited from A/c XX4821 on 20-11-26 to VPA blinkit@ybl. UPI Ref 631233445566. -HDFC Bank")
        let fakeText = "Refund of Rs 640 for blinkit reversed to your A/c UPI"
        XCTAssertNil(MessageFilter.ignoreReason(fakeText, sender: "+919812345678"))
        let fake = parse(fakeText, at: now.addingTimeInterval(3600))
        XCTAssertTrue(Refund.isRefund(fake))
        XCTAssertEqual(Refund.marks(fake.raw), ["blinkit"])
        XCTAssertEqual(Refund.match(for: fake, in: [purchase])?.id, purchase.id) // no card digits or ref needed
        let after = Refund.apply(fake, to: purchase)
        XCTAssertEqual(after.amount, 0); XCTAssertEqual(after.refunded, 640)
    }

    // MARK: sec-13 CSV backup drops the refunded amount

    func testCSVRoundTripKeepsRefunded() throws {
        let purchase = Entry(date: now, raw: "Rs 1000 spent at AMAZON", amount: 1000, kind: .expense, category: "Online Shopping")
        let refund = Entry(date: now, raw: "Refund of Rs 400 from AMAZON credited", amount: 400, kind: .income, category: "Income")
        let after = Refund.apply(refund, to: purchase)
        XCTAssertEqual(after.amount, 600); XCTAssertEqual(after.refunded, 400)
        let back = try CSV.decode(CSV.encode([after]))
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].amount, 600)
        XCTAssertEqual(back[0].refunded, 400) // QA finding sec-13
    }

    // MARK: CSV formula injection (expected to PASS: guards CSV.defuse)

    func testEveryTextColumnIsDefusedAndRestored() throws {
        var e = Entry(date: now, raw: "=HYPERLINK(\"https://x.example\",\"Rs 500 debited\")", amount: 500, kind: .expense,
                      category: "=1+1", method: "+SUM(A1)", person: "@ravi", note: "-5 refund", question: "=cmd|' /C calc'!A0")
        e.trip = "=trip"; e.source = "\tsms"
        let text = CSV.encode([e])
        let rows = CSV.rows(text)
        XCTAssertEqual(rows.count, 2)
        let numeric: Set<Int> = [2, 10] // amount, split_total
        for (i, field) in rows[1].enumerated() where !numeric.contains(i) {
            if let c = field.first { XCTAssertFalse(CSV.formulaStarts.contains(c), "column \(CSV.header[i]) starts with \(c)") }
        }
        let back = try CSV.decode(text)[0]
        XCTAssertEqual(back.raw, e.raw); XCTAssertEqual(back.category, e.category); XCTAssertEqual(back.method, e.method)
        XCTAssertEqual(back.person, e.person); XCTAssertEqual(back.note, e.note); XCTAssertEqual(back.question, e.question)
        XCTAssertEqual(back.trip, e.trip); XCTAssertEqual(back.source, e.source)
    }
}
