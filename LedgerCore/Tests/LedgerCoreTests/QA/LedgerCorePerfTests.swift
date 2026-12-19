import XCTest
@testable import LedgerCore

/// QA 2026-12-19 (perf-compat-l10n). Written on Windows, NOT run yet.
/// Copy into LedgerCore/Tests/LedgerCoreTests/ and run:
///   swift test --package-path LedgerCore --filter LedgerCorePerfTests
/// `swift test` builds debug, so absolute times are pessimistic; compare 10k vs 100k and read the memory metric.
///
/// Ledgers of 10,000 and 100,000 entries shaped like the owner's: 70% bank SMS (shop VPA, masked account,
/// 12-digit UPI ref, helpline), typed lines, loans, salary, some trips; about 3 entries a day, newest first
/// (the order App/Store.swift:192 keeps).
final class LedgerCorePerfTests: XCTestCase {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c
    }()
    static let end = Date(timeIntervalSince1970: 1_795_132_800) // 2026-11-20 05:30 IST

    static let shops = ["SWIGGY", "ZOMATO", "BLINKIT", "AMAZON", "FLIPKART", "NETFLIX", "UBER", "IRCTC", "APOLLO", "DMART",
                        "STARBUCKS", "MYNTRA", "AIRTEL", "JIO", "RAPIDO", "BIGBASKET", "ZEPTO", "PVR", "NYKAA", "SPOTIFY"]
    static let shopCategory = Dictionary(uniqueKeysWithValues: shops.map { ($0, RuleParser.parse($0).category) })
    static let people = ["Rahul", "Amit", "Neha", "Priya", "Vikram"]

    /// Deterministic (fixed LCG seed): the same ledger on every run.
    static func ledger(_ n: Int) -> [Entry] {
        var seed: UInt64 = 42
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        var out: [Entry] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            let date = end.addingTimeInterval(-Double(i) * 28_800 - Double(next(3_600)))
            let shop = shops[next(shops.count)]
            let amount = Decimal(50 + next(5_000))
            var e: Entry
            switch i % 10 {
            case 0..<7:
                let raw = "Rs.\(amount).00 debited from A/c XX\(1001 + next(3)) on 20-11-26 to VPA \(shop.lowercased())@ybl. "
                    + "UPI Ref \(600_000_000_000 + next(99_999_999)). Not you? Call 18002586161 -HDFC Bank"
                e = Entry(date: date, raw: raw, amount: amount, kind: .expense,
                          category: shopCategory[shop] ?? "Other", method: "UPI")
                e.source = "sms"
            case 7:
                e = Entry(date: date, raw: "\(amount) \(shop.lowercased()) via upi", amount: amount, kind: .expense,
                          category: "Other", method: "UPI", question: "What was this spent on?")
            case 8:
                let p = people[next(people.count)]
                e = Entry(date: date, raw: "lent \(amount) to \(p)", amount: amount, kind: .lent, category: "Loan", person: p)
            default:
                e = Entry(date: date, raw: "salary \(amount * 10) credited", amount: amount * 10, kind: .income, category: "Salary")
            }
            if i % 97 < 5 { e.trip = "Trip \(i / 97 % 20)" }
            out.append(e)
        }
        return out
    }

    static let small = ledger(10_000)
    static let big = ledger(100_000)

    let metrics: [XCTMetric] = [XCTClockMetric(), XCTMemoryMetric()]
    func options(_ n: Int = 3) -> XCTMeasureOptions { let o = XCTMeasureOptions(); o.iterationCount = n; return o }

    func testGeneratorShape() {
        XCTAssertEqual(Self.small.count, 10_000)
        XCTAssertEqual(Self.big.count, 100_000)
        XCTAssertTrue(Self.big.first!.date > Self.big.last!.date) // newest first, like Store.save
    }

    // MARK: Statement (QA finding pcl-8: ~12 full passes + Recurring tokenises all history, per StatementView body)

    func testStatementSummary10k() {
        let e = Self.small
        measure(metrics: metrics, options: options()) { _ = Statement.summary(for: Self.end, entries: e, calendar: Self.cal) }
    }

    func testStatementSummary100k() {
        let e = Self.big
        measure(metrics: metrics, options: options()) { _ = Statement.summary(for: Self.end, entries: e, calendar: Self.cal) }
    }

    /// ShareStatementSheet rebuilds this on every Include toggle (App/StatementSections.swift:199).
    func testStatementText100k() {
        let e = Self.big
        measure(metrics: metrics, options: options()) { _ = Statement.text(for: Self.end, entries: e, calendar: Self.cal) }
    }

    func testRecurringFind100k() {
        let e = Self.big
        measure(metrics: metrics, options: options()) { _ = Recurring.find(in: e) }
    }

    // MARK: Per incoming SMS (QA finding pcl-6): App/Store.swift:69-84 runs these on the main actor

    func testShopLastCategoryPerSMS100k() {
        let e = Self.big
        let sms = RuleParser.parse("Rs.499.00 debited from A/c XX1001 on 20-11-26 to VPA swiggy@ybl. UPI Ref 631233445566 -HDFC Bank",
                                   now: Self.end, calendar: Self.cal)
        measure(metrics: metrics, options: options()) { _ = Shop.lastCategory(for: sms, in: e) }
    }

    func testRefundMatchPerSMS100k() {
        let e = Self.big
        let refund = RuleParser.parse("Refund of Rs.499.00 for your AMAZON order credited to your account XX1002",
                                      now: Self.end, calendar: Self.cal)
        XCTAssertTrue(Refund.isRefund(refund))
        measure(metrics: metrics, options: options()) { _ = Refund.match(for: refund, in: e) }
    }

    /// The duplicate check at App/Store.swift:70-71, copied (Store is app code).
    func testDuplicateCheckPerSMS100k() {
        let e = Self.big, clean = "Rs.499.00 debited from A/c XX1001 to VPA swiggy@ybl"
        measure(metrics: metrics, options: options()) {
            _ = e.contains { ($0.raw == clean && Self.end.timeIntervalSince($0.date) < 86_400) || $0.raw.hasSuffix("Refund: " + clean) }
        }
    }

    // MARK: What App/Store.swift:191-206 does on the main actor for EVERY change (QA finding pcl-6)

    func testSaveCostPerChange10k() {
        let e = Self.small
        measure(metrics: metrics, options: options()) {
            let sorted = e.sorted { $0.date > $1.date }
            _ = try! JSONEncoder().encode(sorted)
            _ = CSV.encode(sorted)
        }
    }

    func testSaveCostPerChange100k() {
        let e = Self.big
        measure(metrics: metrics, options: options()) {
            let sorted = e.sorted { $0.date > $1.date }
            _ = try! JSONEncoder().encode(sorted)
            _ = CSV.encode(sorted)
        }
    }

    /// Launch: App/Store.swift:31 decodes the whole ledger.json synchronously on the main thread.
    func testLaunchDecode100k() throws {
        let data = try JSONEncoder().encode(Self.big)
        print("QA pcl: ledger.json for 100k entries = \(data.count / 1_000_000) MB")
        measure(metrics: metrics, options: options()) { _ = try! JSONDecoder().decode([Entry].self, from: data) }
    }

    // MARK: Per keystroke (QA finding pcl-7)

    func testSuggestPerKeystroke100k() {
        let e = Self.big
        measure(metrics: metrics, options: options(5)) { _ = Suggest.forInput("spl", entries: e, activeTrip: nil) }
    }

    /// App/Store.swift:46-49 `people`, read twice per EditView body (App/Sheets.swift:251).
    func testPeopleListPerKeystroke100k() {
        let e = Self.big
        measure(metrics: metrics, options: options(5)) {
            var seen = Set<String>()
            _ = e.sorted { $0.date > $1.date }.map(\.person).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        }
    }

    /// App/LedgerApp.swift:69-79 search over 6 fields per keystroke.
    func testSearchPerKeystroke100k() {
        let e = Self.big
        measure(metrics: metrics, options: options(5)) {
            _ = e.filter { x in [x.raw, x.category, x.person, x.method, x.note, x.trip ?? ""].contains { $0.localizedCaseInsensitiveContains("swig") } }
        }
    }

    // MARK: Commands

    func testDeleteMatches100k() {
        let e = Self.big
        let r = DeleteCommand.parse("delete the swiggy entries")!
        measure(metrics: metrics, options: options()) { _ = DeleteCommand.matches(r, in: e, now: Self.end, calendar: Self.cal) }
    }

    func testSplitTarget100k() {
        let e = Self.big
        let r = Split.parse("split the outing with Rahul and Amit")!
        measure(metrics: metrics, options: options()) { _ = Split.target(for: r, in: e) }
    }

    // MARK: CSV backup and restore (QA finding pcl-9)

    func testCSVEncode100k() {
        let e = Self.big
        measure(metrics: metrics, options: options()) { _ = CSV.encode(e) }
    }

    /// CSV.rows copies the text into [Character] first (16 bytes per character): watch the memory metric.
    func testCSVDecode100k() {
        let text = CSV.encode(Self.big)
        print("QA pcl: backup CSV for 100k entries = \(text.utf8.count / 1_000_000) MB")
        measure(metrics: metrics, options: options()) { _ = try! CSV.decode(text) }
    }

    /// App/Store.swift:150-155 merge, copied (Store is app code): firstIndex per imported row.
    static func mergeLikeStore(_ rows: [Entry], into start: [Entry]) -> [Entry] {
        var entries = start
        for e in rows {
            if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i] = e } else { entries.append(e) }
        }
        return entries
    }

    func testImportMergeScalesLinearly() { // QA finding pcl-9: expected to FAIL (quadratic)
        func time(_ n: Int) -> Double {
            let rows = Array(Self.big.prefix(n))
            let start = Date()
            XCTAssertEqual(Self.mergeLikeStore(rows, into: []).count, n)
            return Date().timeIntervalSince(start)
        }
        _ = time(2_000) // warm up
        let t10 = time(10_000), t30 = time(30_000)
        print("QA pcl: import merge 10k = \(t10) s, 30k = \(t30) s, ratio \(t30 / t10)")
        // Linear would be about 3x for 3x the rows; the firstIndex merge is about 9x.
        XCTAssertLessThan(t30 / t10, 5, "import merge is quadratic: 3x rows took \(t30 / t10)x the time")
    }
}
