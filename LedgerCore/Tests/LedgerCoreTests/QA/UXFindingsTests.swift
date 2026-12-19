import XCTest
@testable import LedgerCore

// QA 2026-12-19, ui-ux. Not run (written on Windows). Copy into LedgerCore/Tests/LedgerCoreTests to run with `swift test`.
// Expected values traced by hand from Entry.swift, Refund.swift and Split.swift at ce58fc1.
final class UXFindingsTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_795_132_800) // 2026-11-20 UTC

    override func setUp() { Currency.current = Currency(code: "INR") }

    private func purchase(_ amount: Decimal) -> Entry {
        Entry(date: now.addingTimeInterval(-86_400), raw: "Rs.1200 spent on Myntra card XX1234", amount: amount,
              category: "Shopping", method: "Credit Card")
    }

    private func refund(_ amount: Decimal) -> Entry {
        Entry(date: now, raw: "Refund of Rs.\(amount) for Myntra credited to card XX1234", amount: amount, kind: .income,
              category: "Income")
    }

    // QA finding ux-30: a fully refunded purchase (amount 0) is treated as "How much was it?",
    // so opening it in the edit sheet and tapping Save moves it to Needs input.
    func testFullyRefundedPurchaseDoesNotAskForAmount() {
        let p = Refund.apply(refund(1200), to: purchase(1200))
        XCTAssertEqual(p.amount, 0)
        XCTAssertEqual(p.refunded, 1200)
        XCTAssertEqual(p.missingInfo(), "")                       // FAILS today: "How much was it?"
        XCTAssertEqual(p.missingInfo(checkCategory: false), "")   // FAILS today: EditView.save path
    }

    // Control: a partial refund keeps the purchase complete (expected to pass).
    func testPartialRefundStaysComplete() {
        let p = Refund.apply(refund(500), to: purchase(1200))
        XCTAssertEqual(p.amount, 700)
        XCTAssertEqual(p.refunded, 500)
        XCTAssertEqual(p.missingInfo(), "")
    }

    // QA finding ux-9: "They paid ₹1500" on a ₹1200 bill gives your share 0 and flags the bill
    // "How much was it?"; the Split sheet should block this instead of writing it.
    func testSplitWhereOthersPaidMoreThanBill() {
        let bill = Entry(date: now, raw: "1200 spent on outing by credit card", amount: 1200, category: "Entertainment")
        let r = SplitRequest(others: 1, alreadyPaid: true, contributed: 1500)
        let (updated, owed) = Split.apply(r, to: bill)
        XCTAssertEqual(updated.amount, 0)
        XCTAssertTrue(owed.isEmpty)
        XCTAssertEqual(updated.question, "")                     // FAILS today: "How much was it?"
    }

    // Control for ux-4: the split note exists in the model but EntryRow shows raw, not note (expected to pass).
    func testSplitNoteIsWritten() {
        let bill = Entry(date: now, raw: "1200 spent on outing by credit card", amount: 1200, category: "Entertainment")
        let (updated, owed) = Split.apply(SplitRequest(names: ["Rahul", "Amit", "Neha"], others: 3), to: bill)
        XCTAssertEqual(updated.amount, 300)
        XCTAssertEqual(updated.splitTotal, 1200)
        XCTAssertEqual(updated.note, "Your share of ₹1,200, split 4 ways")
        XCTAssertEqual(updated.displayText, "1200 spent on outing by credit card") // what the row shows
        XCTAssertEqual(owed.count, 3)
    }
}
