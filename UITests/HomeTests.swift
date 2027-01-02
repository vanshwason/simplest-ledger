import XCTest

final class HomeTests: XCTestCase {
    /// One launch for all of it: starting the simulator app is the slow part.
    func testPastMoveJoinsAndSwipes() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Saved as an older version would have: one move between your own accounts as two entries, and a payment.
        app.launchArguments = ["-no-keyboard", "-no-alerts",
            "-old-sms", "ICICI Bank Acc XX317 debited Rs. 50,000.00 on 01-Dec-26 InfoBIL*NEFT*IN12.Avl Bal Rs. 50,103.83.",
            "-old-sms", "Dear Customer, there is an NEFT credit of INR 50,000.00 in your account 535xxxx2317 on 01/12/2026.Available Balance:INR 79,451.17 -StanChart"]
        app.launchArguments += ["-old-sms", "Your a/c XX4821 is debited for Rs. 60.00 on 01-12-2026 09:58 and credited to a/c XX0062 (UPI Ref no 671111210001).",
                                "-old-sms", "Your a/c XX4821 is debited for Rs. 90.00 on 02-12-2026 10:58 and credited to a/c XX0062 (UPI Ref no 671111210002).",
                                // Newest, so on top: lower rows sit behind the typing bar.
                                "-old-sms", "Rs.380.00 debited from A/c XX4821 on 01-12-26 to VPA zomato@ybl. UPI Ref 631299880011. -HDFC Bank"]
        app.launch()

        let move = row("••317 → ••2317", in: app), zomato = row("Zomato", in: app)
        XCTAssertTrue(move.waitForExistence(timeout: 30), "the two halves weren't joined on opening")
        XCTAssertFalse(row("NEFT credit", in: app).exists)
        XCTAssertTrue(zomato.exists)
        XCTAssertTrue(row("Sort 2 payments", in: app).waitForExistence(timeout: 20)) // rows have moved down by now

        let home = app.navigationBars["Ledger"], month = app.navigationBars[monthTitle]

        // Left on a row still offers Delete, and swiping it shut again doesn't open Statement.
        zomato.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: zomato.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5)))
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        zomato.swipeRight()
        XCTAssertFalse(month.waitForExistence(timeout: 2), "closing a row's Delete opened Statement")
        XCTAssertTrue(zomato.exists)

        // Right opens Statement, not the entry under the finger.
        zomato.swipeRight()
        XCTAssertTrue(month.waitForExistence(timeout: 5), "swiping right didn't open Statement")
        XCTAssertFalse(app.navigationBars["Entry"].exists)
        month.buttons["Done"].tap()

        // Scrolling and tapping still work.
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        app.swipeUp(); app.swipeDown()
        XCTAssertFalse(month.exists)

        // Two payments to one account, sorted with one pick, undone and picked again.
        row("Sort 2 payments", in: app).tap()
        row("2 payments since", in: app).tap()
        app.buttons["Tea & Snacks"].tap()
        app.buttons["Undo"].firstMatch.tap()
        row("2 payments since", in: app).tap()
        app.buttons["All Categories…"].tap()
        app.buttons["House Help"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["All sorted"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertFalse(row("Sort 2 payments", in: app).waitForExistence(timeout: 2))
        zomato.tap()
        XCTAssertTrue(app.navigationBars["Entry"].waitForExistence(timeout: 5), "a tap no longer opens the entry")
    }

    private func row(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    private var monthTitle: String {
        Date().formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en_IN")))
    }
}
