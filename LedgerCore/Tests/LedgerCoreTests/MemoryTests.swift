import XCTest
@testable import LedgerCore

/// The app learns from what you pick on this phone, and from nothing else.
final class MemoryTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_796_000_000)

    func sms(_ text: String, day: Double = 0, category: String? = nil, picked: Bool? = nil, person: String = "") -> Entry {
        var e = RuleParser.parse(text, now: start.addingTimeInterval(day * 86_400))
        e.source = "sms"; e.category = category ?? RuleParser.messageCategory(text, kind: e.kind).category
        e.picked = picked; e.person = person; e.question = ""
        return e
    }
    func upi(_ account: String, ref: Int) -> String {
        "Your a/c XX2417 is debited for Rs. 60.00 on 14-12-2026 10:15 and credited to a/c XX\(account) (UPI Ref no 6711112\(ref)).Plz call 18001112222 if not done by you."
    }
    func zepto(_ amount: String) -> String {
        "AMEX: A transaction of INR \(amount) was made on your Card ending 1008 at ZEPTO MARKETPLACE PR on 14-12-2026. Call 18004190691 if this was not made by you."
    }

    func testOnlyYourPicksTeach() {
        let new = sms(zepto("415.00"), day: 2)
        XCTAssertEqual(new.category, "Groceries")
        // The model's old guess doesn't spread; your pick does, and the newest one wins.
        XCTAssertNil(Memory([sms(zepto("351.00"), category: "Online Shopping")]).category(for: new))
        let picks = [sms(zepto("351.00"), category: "Online Shopping", picked: true), sms(zepto("99.00"), day: 1, category: "Health", picked: true)]
        XCTAssertEqual(Memory(picks).category(for: new), "Health")
    }

    func testAnAccountYouNamed() {
        let named = sms(upi("0062", ref: 10001), category: "Dining Out", picked: true, person: "Ramesh Tea")
        let next = sms(upi("0062", ref: 10002), day: 1), other = sms(upi("3952", ref: 10003), day: 1)
        XCTAssertEqual(next.category, "Other")
        XCTAssertEqual(Memory.account(next), "0062")
        let memory = Memory([named])
        XCTAssertEqual(memory.category(for: next), "Dining Out"); XCTAssertEqual(memory.person(for: next), "Ramesh Tea")
        XCTAssertNil(memory.category(for: other)); XCTAssertNil(memory.person(for: other))
        // A name alone teaches the name, not the guessed category. A debt's name isn't a shop's.
        let nameOnly = Memory([sms(upi("0062", ref: 10001), category: "Food Delivery", person: "Ramesh Tea")])
        XCTAssertNil(nameOnly.category(for: next)); XCTAssertEqual(nameOnly.person(for: next), "Ramesh Tea")
        var lent = named; lent.kind = .lent; lent.picked = nil
        XCTAssertNil(Memory([lent]).person(for: next))
        XCTAssertNil(Memory.account(new())) // a card payment names a shop, not an account
    }
    private func new() -> Entry { sms(zepto("10.00")) }

    func testExamplesForTheModel() {
        var chai = Entry(date: start, raw: "chaiwala evening 40", amount: 40, category: "Dining Out"); chai.picked = true
        var gym = Entry(date: start, raw: "gym evening batch 900", amount: 900, category: "Health"); gym.picked = true
        var guess = Entry(date: start, raw: "chaiwala morning 20", amount: 20, category: "Groceries"); guess.picked = nil
        let found = Memory([gym, chai, guess]).examples(for: "chaiwala evening snack 60")
        XCTAssertEqual(found.map(\.category), ["Dining Out", "Health"]) // closest first, guesses left out
        XCTAssertTrue(Memory([gym, chai]).examples(for: "petrol 500").isEmpty)
    }

    func testAnsweringAndBackupKeepThePick() throws {
        var info = Entry(date: start, raw: "", amount: nil); info.category = "Groceries"
        let answered = sms(upi("0062", ref: 10001)).answered("groceries", info: info)
        XCTAssertEqual(answered.picked, true)
        let back = try CSV.decode(CSV.encode([answered, sms(upi("0073", ref: 10002))]))
        XCTAssertEqual(back.map(\.picked), [true, nil])
        // A ledger saved before this still loads.
        let old = try JSONEncoder().encode(sms(upi("0073", ref: 10002)))
        XCTAssertFalse(String(data: old, encoding: .utf8)!.contains("picked"))
        XCTAssertNil(try JSONDecoder().decode(Entry.self, from: old).picked)
    }

    func testCleanupOffersBetterCategories() {
        let food = sms(upi("3952", ref: 10001), category: "Food Delivery")          // no shop named: left for you, see Sorting
        let shop = sms(zepto("351.00"), day: 1, category: "Online Shopping")        // the rules know this shop
        let yours = sms(zepto("99.00"), day: -40, category: "Shopping", picked: true) // your pick is left alone...
        let right = sms("AMEX: A transaction of INR 75.00 was made on your Card ending 1008 at UBER on 16-12-2026.", day: 2)
        XCTAssertEqual(Cleanup.find(in: [food, shop, right]).map(\.fix), [.category("Groceries")])
        let items = Cleanup.find(in: [food, shop, yours, right])
        XCTAssertEqual(items.map(\.fix), [.category("Shopping")]) // ...and beats the rules
        XCTAssertEqual(Cleanup.apply(items, to: [food, shop, yours, right]).map(\.category), ["Food Delivery", "Shopping", "Shopping", "Transport"])
        XCTAssertEqual(Cleanup.ownMoves(in: [food, shop]), [])
        // Half of a move between your own accounts isn't also offered a new category.
        let out = sms("ICICI Bank Acc XX317 debited Rs. 50,000.00 on 01-Dec-26 InfoBIL*NEFT*IN12.", category: "Online Shopping")
        let into = sms("Your a/c no. XXXXXXX2417 is credited for Rs. 50000.00 on 01-12-2026 12:24 and debited from a/c no. XXXXXXX8317 (UPI Ref no 670371546893)", day: 0.01)
        XCTAssertEqual(Cleanup.find(in: [out, into]).map(\.fix), [.transfer(with: out)])
    }

    func testSortingByAccount() {
        let one = sms(upi("0062", ref: 10001), category: "Food Delivery"), two = sms(upi("0062", ref: 10002), day: 2)
        let back = sms(upi("3952", ref: 10003), day: 1)
        let sent = sms("Your a/c no. XX2417 is credited for Rs. 60.00 on 13-12-2026 14:38 and debited from a/c no. XX3952 (UPI Ref no 671111210009)", day: 0.8)
        var mine = sms(upi("0073", ref: 10004)); mine.picked = true; mine.category = "House Help"
        let all = [one, two, back, sent, mine, sms(zepto("75.00"))]
        XCTAssertEqual(sent.kind, .income)
        let groups = Sorting.groups(in: all)
        XCTAssertEqual(groups.map(\.account), ["0062", "3952"]) // biggest first; a shop and one you picked aren't asked about
        XCTAssertEqual(groups[0].entries.map(\.id), [two.id, one.id]); XCTAssertEqual(groups[0].total, 120)
        XCTAssertTrue(groups[0].hint.hasPrefix("2 payments since"))
        XCTAssertTrue(groups[1].hint.hasPrefix("They sent you"))
        XCTAssertEqual(groups[1].suggestions.first, "Friends & Family") // has paid you too
        XCTAssertEqual(groups[0].suggestions.first, "House Help") // what you picked for a similar amount
        XCTAssertEqual(groups.map(\.suggestions.count), [4, 4])
    }

    func testEveryCategoryIsInOneGroup() {
        let grouped = RuleParser.groups.flatMap(\.categories)
        XCTAssertEqual(grouped.sorted(), RuleParser.categoryNames.sorted())
    }

    func testMetroTheShoeShop() {
        func category(_ shop: String) -> String {
            sms("INR 999.00 spent using ICICI Bank Card XX5004 on 09-Dec-26 on \(shop). Avl Limit: INR 7,00,000.00.").category
        }
        XCTAssertEqual(category("METRO BRANDS LI"), "Shopping")
        XCTAssertEqual(category("METRO SHOES"), "Shopping")
        XCTAssertEqual(category("DELHI METRO RAIL"), "Transport")
    }

    func testLogHidesCodesAndPrivateMessages() {
        XCTAssertFalse(MessageFilter.forLog("768455 is One-Time Password for INR 2150.00 transaction towards AMAZON using ICICI Bank Credit Card XX5004.").contains("768455"))
        XCTAssertFalse(MessageFilter.forLog("Your Apple Account Code is: 190600. Don't share it with anyone.").contains("190600"))
        XCTAssertEqual(MessageFilter.forLog("Happy birthday! See you at 8, love mom"), "(private message, not kept)")
        XCTAssertEqual(MessageFilter.forLog(zepto("10.00")), zepto("10.00"))
    }
}
