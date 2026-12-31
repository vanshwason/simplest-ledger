import XCTest
@testable import LedgerCore

/// QA 2026-12-19, accessibility. NOT RUN (written on Windows). Copy into LedgerCore/Tests/LedgerCoreTests and run `swift test`.
/// These pin the exact strings VoiceOver receives, since the app uses money()/labels as plain Text with no accessibilityLabel.
/// Expected values were derived by tracing Currency.swift:44-59 and Entry.swift by hand.
final class AccessibilityStringsTests: XCTestCase {
    override func setUp() { Currency.current = Currency(code: "INR") }
    // Currency.current is a global: put INR back so later test classes in the same `swift test` run are not affected.
    override func tearDown() { Currency.current = Currency(code: "INR") }

    // a11y-8: lakh grouping reaches VoiceOver as-is; a spoken form must be added in the app layer.
    func testMoneyStringsSpokenByVoiceOver() {
        XCTAssertEqual(money(150000), "₹1,50,000")
        XCTAssertEqual(money(Decimal(string: "150000.5")!), "₹1,50,000.50")
        XCTAssertEqual(money(1200), "₹1,200")
        XCTAssertEqual(money(0), "₹0")
    }

    /// Negative values use ASCII hyphen-minus (U+002D), not U+2212. Listed so a change of sign character is noticed.
    func testNegativeMoneyUsesHyphenMinus() {
        let s = money(-500)
        XCTAssertEqual(s, "-₹500")
        XCTAssertEqual(s.unicodeScalars.first?.value, 0x2D)
    }

    /// Letter symbols get a space ("AED 500"), symbol currencies do not.
    func testOtherCurrencySymbols() {
        Currency.current = Currency(code: "AED")
        XCTAssertEqual(money(500), "AED 500")
        Currency.current = Currency(code: "USD")
        XCTAssertEqual(money(150000), "$150,000")
    }

    /// Kind labels are the first words VoiceOver reads in a row (LedgerApp.swift:529) and carry in/out meaning without colour.
    func testKindLabelsCarryDirectionWithoutColour() {
        XCTAssertEqual(Kind.allCases.map(\.label), ["Spent", "Received", "Lent", "Borrowed", "Got back", "Paid back", "Transfer"])
        XCTAssertEqual(Kind.allCases.filter(\.isIn), [.income, .borrowed, .repaidToMe])
    }

    // a11y-20: Devanagari input is shown (and read) as the English note; the Hindi stays only in raw.
    func testDevanagariDisplaysEnglishNote() {
        var e = Entry(date: Date(), raw: "दूध 60", amount: 60)
        XCTAssertEqual(e.displayText, "दूध 60") // no note yet: raw shown
        e.note = "Milk 60"
        XCTAssertEqual(e.displayText, "Milk 60")
        // Hinglish is Latin script, so it is shown as typed (and spoken by the English voice).
        let h = Entry(date: Date(), raw: "roommate ne wifi ka aadha de diya", amount: nil, note: "Roommate paid half the wifi")
        XCTAssertEqual(h.displayText, "roommate ne wifi ka aadha de diya")
    }
}
