import Foundation
import Observation
import LedgerCore

/// Entries live in Documents/ledger.json on the phone. A CSV copy goes to your backup folder after every change.
@Observable @MainActor
final class Store {
    /// One store for the app and the Shortcuts action, so an SMS added in the background shows up live.
    static let shared = Store()

    var entries: [Entry] = []
    var error: String?
    private(set) var backupFolderName = UserDefaults.standard.string(forKey: "backupFolderName")

    private let file = URL.documentsDirectory.appending(path: "ledger.json")
    private let bookmarkKey = "backupBookmark"

    /// The ledger's one currency: the phone region's on first launch, then kept so a region change doesn't relabel it.
    /// A ledger from before currencies existed was always rupees, whatever the phone's region.
    var currency = UserDefaults.standard.string(forKey: "currency")
        ?? (FileManager.default.fileExists(atPath: URL.documentsDirectory.appending(path: "ledger.json").path) ? "INR" : nil)
        ?? Locale.current.currency?.identifier ?? "INR" {
        didSet {
            guard currency != oldValue else { return }
            // Amounts aren't converted: what was saved in the old currency keeps it, so ₹500 never turns into $500.
            for i in entries.indices where entries[i].currency == nil { entries[i].currency = oldValue }
            UserDefaults.standard.set(currency, forKey: "currency"); Currency.current = Currency(code: currency)
            save()
        }
    }

    init() {
        UserDefaults.standard.set(currency, forKey: "currency")
        Currency.current = Currency(code: currency)
        guard let data = try? Data(contentsOf: file) else {
            // No ledger but a backup folder from before: the file was lost (deleted in Files, a new install). Don't let the
            // first new entry replace that backup with a nearly empty one; restore from the menu instead.
            if UserDefaults.standard.data(forKey: bookmarkKey) != nil, FileManager.default.fileExists(atPath: file.path) == false {
                protectBackup = true
            }
            refreshCaches()
            return
        }
        do {
            entries = try JSONDecoder().decode([Entry].self, from: data)
        } catch {
            // Keep the unreadable file so the next save can't wipe it, and keep the backup as it is.
            let copy = URL.documentsDirectory.appending(path: "ledger-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: file, to: copy)
            protectBackup = true
            self.error = "Saved data could not be read. A copy was kept as \(copy.lastPathComponent). Your backup won't be replaced until you restore it (… → Choose backup folder → Import It)."
        }
        refreshCaches()
    }

    /// Set when the ledger couldn't be loaded: backups then go to a new dated file instead of replacing the old one.
    private var protectBackup = false

    /// Worked out once per change instead of on every keystroke.
    private(set) var people: [String] = []
    private(set) var needsInputCount = 0
    /// Bumped on every change, so views can cache work that depends on the entries.
    private(set) var version = 0

    private func refreshCaches() {
        var seen = Set<String>()
        people = entries.map(\.person).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        needsInputCount = entries.lazy.filter(\.needsInput).count
        version += 1
    }

    /// While a trip is on, every new entry is tagged with it.
    var activeTrip: String? = UserDefaults.standard.string(forKey: "activeTrip") {
        didSet { UserDefaults.standard.set(activeTrip, forKey: "activeTrip") }
    }

    func add(_ entry: Entry) {
        var entry = entry
        if entry.trip == nil { entry.trip = activeTrip }
        if entry.currency == nil { entry.currency = currency }
        entries.append(entry); save()
    }

    /// Set by a tapped notification; the main screen opens this entry.
    var openEntry: UUID?

    /// When the automation last delivered a message, so the setup screen can say it's working.
    var lastMessageAt = UserDefaults.standard.object(forKey: "lastMessageAt") as? Date {
        didSet { UserDefaults.standard.set(lastMessageAt, forKey: "lastMessageAt") }
    }

    /// Texts being read right now, so a message delivered twice at once is added once.
    private var reading = Set<String>()

    /// Why the last message wasn't added, for the Shortcut's reply.
    private(set) var lastSkip: String?

    /// From the Shortcuts automation (a bank SMS, a shared WhatsApp message). The same text again within 10 minutes is
    /// skipped, since automations can fire more than once for one message; a genuine second one later is kept.
    func addFromMessage(_ text: String, sender: String? = nil) async -> Entry? {
        let entry = await read(text, sender: sender)
        collect("message", ["text": MessageFilter.forLog(text), "sender": MessageFilter.isBankSender(sender) ? sender ?? "" : "(a person)",
                            "result": entry == nil ? "not added: \(lastSkip ?? "")" : "added", "kind": entry?.kind.rawValue ?? "",
                            "category": entry?.category ?? "", "person": entry?.person ?? "", "question": entry?.question ?? ""])
        return entry
    }

    /// Uses what you taught the app: the category you picked for this shop or account before, and the name you gave it.
    func recall(_ entry: inout Entry) {
        let memory = Memory(entries)
        if let category = memory.category(for: entry) {
            entry.category = category
            entry.question = entry.missingInfo()
        }
        if entry.person.isEmpty, !entry.kind.needsPerson, let person = memory.person(for: entry) { entry.person = person }
    }

    private func read(_ text: String, sender: String?) async -> Entry? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        lastMessageAt = Date() // the automation works, whatever the message turns out to be
        lastSkip = nil
        guard !clean.isEmpty else { lastSkip = "empty"; return nil }
        let trusted = MessageFilter.isBankSender(sender)
        if let reason = MessageFilter.ignoreReason(clean, sender: sender) { // OTPs, failed payments, ads…
            lastSkip = reason
            if reason == MessageFilter.cardBill, trusted { noteCardBill(clean) }
            return nil
        }
        // A flood of texts (a prank, an SMS bomber) stops at 60 an hour instead of filling the ledger.
        let hourAgo = Date().addingTimeInterval(-3600)
        guard entries.lazy.filter({ $0.source == "sms" && $0.date > hourAgo }).count < 60 else {
            lastSkip = "one of too many messages this hour"; return nil
        }
        func isRepeat() -> Bool {
            reading.contains(clean) || entries.contains { e in
                ([e] + (e.also ?? [])).contains { $0.raw == clean && Date().timeIntervalSince($0.date) < 600 }
            }
        }
        guard !isRepeat() else { lastSkip = "already added"; return nil }
        reading.insert(clean)
        defer { reading.remove(clean) }
        var entry = await SmartParser.parse(clean, sms: true)
        entry.trip = activeTrip
        if entry.currency == nil { entry.currency = currency }
        recall(&entry)
        if Refund.isRefund(entry), !prepareRefund(&entry) { lastSkip = "a refund that was already taken off its purchase"; return nil }
        // Only a bank's or shop's sender ID may join an entry already here: a stranger's text never hides a payment.
        if trusted {
            if let first = Same.payment(entry, in: entries) {
                update(Same.merged(first, with: entry))
                lastSkip = "the same payment, already counted"
                return nil
            }
            if let half = Transfer.match(entry, in: entries) {
                update(Transfer.merged(half, with: entry))
                lastSkip = "moved between your own accounts, so it isn't counted as spent or received"
                return nil
            }
            if let bill = cardBills.first(where: { Transfer.paysBill(entry, $0) }) {
                cardBills.removeAll { $0.id == bill.id }
                entry = Transfer.merged(entry, with: bill)
            }
        }
        // Anyone can text you; a message from a phone number or email isn't added silently.
        if !trusted, entry.question.isEmpty { entry.question = MessageFilter.unknownSenderQuestion }
        add(entry)
        return entry
    }

    /// Card "payment received" texts still waiting for the bank debit that paid them (it can come later), for 2 days.
    private var cardBills: [Entry] = Store.savedCardBills() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(cardBills), forKey: "cardBills") }
    }

    private static func savedCardBills() -> [Entry] {
        UserDefaults.standard.data(forKey: "cardBills").flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// The card got its money. The bank's debit for it isn't spending: the card's own spends are already counted.
    private func noteCardBill(_ text: String) {
        var bill = RuleParser.parse(text)
        bill.kind = .income; bill.source = "sms"; bill.question = ""
        if bill.currency == nil { bill.currency = currency }
        guard bill.amount != nil, !entries.contains(where: { $0.texts.contains(text) }) else { return }
        if let out = Transfer.paid(bill, in: entries) {
            update(Transfer.merged(out, with: bill))
        } else {
            cardBills = cardBills.filter { $0.raw != text && Date().timeIntervalSince($0.date) < 48 * 3600 } + [bill]
        }
    }

    /// "These are two payments" or "Not a transfer": puts back everything a merge joined.
    func separate(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        collect("separated", ["text": entries[i].texts.map(MessageFilter.forLog).joined(separator: "\n")])
        entries.replaceSubrange(i...i, with: entries[i].separated())
        save()
    }

    /// Makes the clean-up fixes you kept. Undo puts every touched entry back.
    /// A category you unticked was right: that counts as your pick, so it isn't asked again and later messages follow it.
    func cleanUp(_ items: [Cleanup.Item], unticked: [Cleanup.Item] = []) {
        let right = unticked.filter { if case .category = $0.fix { true } else { false } }
        var touched = Set((items + right).map(\.id))
        for (ticked, list) in [(true, items), (false, unticked)] {
            for item in list {
                collect("cleanup", ["text": MessageFilter.forLog(item.entry.raw), "ticked": "\(ticked)", "fix": item.fix.name, "was": item.entry.category])
            }
        }
        for item in items {
            switch item.fix {
            case .same(let e), .transfer(let e): touched.insert(e.id)
            case .remove, .refund, .category: break
            }
        }
        lastDeleted = entries.filter { touched.contains($0.id) }
        entries = Cleanup.apply(items, to: entries)
        for item in right { if let i = entries.firstIndex(where: { $0.id == item.id }) { entries[i].picked = true } }
        for item in items where item.fix == .refund {
            guard var e = entries.first(where: { $0.id == item.id }) else { continue }
            entries.removeAll { $0.id == e.id }
            if prepareRefund(&e) { entries.append(e) } // now asks which purchase it was for
        }
        Alerts.clear(Array(touched))
        save()
    }

    /// Moves between your own accounts that an older version logged as two entries become one. Runs once, so one you
    /// separate by hand stays separate. Returns how many it joined; Undo puts them back.
    func joinPastMoves() -> Int {
        guard !entries.isEmpty, !UserDefaults.standard.bool(forKey: "joinedPastMoves") else { return 0 }
        let items = Cleanup.ownMoves(in: entries)
        if !items.isEmpty { cleanUp(items) }
        UserDefaults.standard.set(true, forKey: "joinedPastMoves")
        return items.filter { if case .transfer = $0.fix { true } else { false } }.count
    }

    /// A refund never changes a purchase by itself: it waits in Needs input with its likely purchase suggested,
    /// and you tap Apply. Returns false when it's a repeat of a refund already taken off (merchant notice, then the bank's).
    func prepareRefund(_ entry: inout Entry) -> Bool {
        if Refund.repeatOf(entry, in: entries) != nil { return false }
        let candidates = Refund.candidates(for: entry, in: entries)
        guard !candidates.isEmpty else { return true } // nothing to take it off: plain money in
        entry.question = Refund.question
        entry.refundFor = Refund.match(for: entry, in: entries)?.id
        return true
    }

    static let notExpenseQuestion = "You said this isn't an expense. Delete it, or change its Type."
    /// Questions that flag an entry rather than ask for missing info: Save clears them.
    static let flags: Set<String> = [MessageFilter.unknownSenderQuestion, notExpenseQuestion]

    /// "Not an expense" on a notification: kept in Needs input to fix or delete in the app (with Undo there),
    /// rather than deleted from a lock-screen button.
    func flagNotExpense(_ id: UUID) {
        guard var e = entries.first(where: { $0.id == id }) else { return }
        e.question = Self.notExpenseQuestion
        if let i = entries.firstIndex(where: { $0.id == id }) { entries[i] = e }
        save()
    }

    /// The purchase a refund is likely for.
    func suggestedPurchase(for refund: Entry) -> Entry? {
        refund.refundFor.flatMap { id in entries.first { $0.id == id } }
    }

    /// A reply typed on a "needs input" notification or in the entry: the shop for a refund, or what the money was for.
    /// Returns what happened, for a refund reply that matched nothing.
    @discardableResult
    func answer(_ id: UUID, with reply: String) async -> String? {
        let reply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty, let entry = entries.first(where: { $0.id == id }) else { return nil }
        if entry.question == Refund.question {
            guard let p = Refund.pick(reply, among: Refund.candidates(for: entry, in: entries)) else {
                return "No single purchase matches “\(reply)”. Tap one in the list."
            }
            applyRefund(entry, to: p)
            return nil
        }
        let info = await SmartParser.parse(reply)
        // Re-read after the wait: a tap or an SMS may have changed the entry meanwhile.
        guard let current = entries.first(where: { $0.id == id }) else { return nil }
        let answered = current.answered(reply, info: info)
        collect("answered", ["text": MessageFilter.forLog(current.raw), "reply": reply, "from": current.category, "to": answered.category])
        update(answered)
        return nil
    }

    /// A category picked from a notification button or the long-press menu. A refund keeps asking which purchase.
    func setCategory(_ id: UUID, to category: String) {
        guard var e = entries.first(where: { $0.id == id }) else { return }
        collect("picked", ["text": MessageFilter.forLog(e.raw), "from": e.category, "to": category])
        e.category = category
        e.picked = true
        if e.question != Refund.question { e.question = e.missingInfo(checkCategory: false) }
        update(e)
    }

    /// One pick for every payment to an account. Returns them as they were, for Undo.
    func sort(_ ids: [UUID], as category: String) -> [Entry] {
        let chosen = Set(ids)
        var before: [Entry] = []
        for i in entries.indices where chosen.contains(entries[i].id) {
            before.append(entries[i])
            entries[i].category = category; entries[i].picked = true
            entries[i].question = entries[i].missingInfo(checkCategory: false)
        }
        collect("sorted", ["account": before.first.flatMap(Memory.account) ?? "", "payments": "\(before.count)", "from": before.first?.category ?? "", "to": category])
        Alerts.clear(ids)
        save()
        return before
    }

    func putBack(_ old: [Entry]) {
        for e in old { if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i] = e } }
        collect("sort undone", ["payments": "\(old.count)"])
        save()
    }

    /// Your most used spending categories lately, for the notification buttons.
    func topCategories(_ n: Int) -> [String] {
        let since = Date().addingTimeInterval(-90 * 86_400)
        var counts: [String: Int] = [:]
        for e in entries where e.kind == .expense && e.date > since && e.category != "Other" && !e.category.isEmpty {
            counts[e.category, default: 0] += 1
        }
        let top = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        return Array((top + ["Food Delivery", "Groceries", "Online Shopping"].filter { !top.contains($0) }).prefix(n))
    }

    /// Takes a refund off its purchase, keeps the message under it, and drops the separate refund entry.
    /// On a split bill, friends' shares come down by their part too.
    func applyRefund(_ refund: Entry, to purchase: Entry) {
        entries.removeAll { $0.id == refund.id }
        Alerts.clear([refund.id])
        guard let i = entries.firstIndex(where: { $0.id == purchase.id }) else { save(); return }
        let before = entries[i]
        entries[i] = Refund.apply(refund, to: before)
        if let total = before.splitTotal {
            let owed = entries.filter { $0.splitOf == before.id }
            for e in Refund.spread(refund, over: owed, total: total) {
                if let j = entries.firstIndex(where: { $0.id == e.id }) { entries[j] = e }
            }
        }
        save()
    }

    func update(_ entry: Entry) {
        guard let i = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[i] = entry
        if !entry.needsInput { Alerts.clear([entry.id]) }
        save()
    }

    /// Saves what you changed in the entry sheet onto the entry as it is now, so a refund or tap that landed while the
    /// sheet was open isn't undone by the copy the sheet started from.
    func save(edit: Entry, from original: Entry) {
        guard var e = entries.first(where: { $0.id == edit.id }) else { return }
        if edit.amount != original.amount { e.amount = edit.amount }
        if edit.kind != original.kind { e.kind = edit.kind }
        if edit.category != original.category { e.category = edit.category; e.picked = true }
        if edit.method != original.method { e.method = edit.method }
        if edit.person != original.person { e.person = edit.person }
        if edit.note != original.note { e.note = edit.note }
        if edit.date != original.date { e.date = edit.date }
        e.question = edit.question
        collect("edited", ["text": MessageFilter.forLog(e.raw), "from": "\(original.kind.rawValue) · \(original.category) · \(original.method) · \(original.person)",
                           "to": "\(e.kind.rawValue) · \(e.category) · \(e.method) · \(e.person)", "amount": edit.amount == original.amount ? "same" : "changed"])
        update(e)
    }

    /// The last delete or clean-up, so it can be undone for a few seconds.
    private(set) var lastDeleted: [Entry] = []

    /// Deleting a split bill also deletes the friends' shares of it.
    func delete(ids: [UUID]) {
        let gone = Set(ids)
        lastDeleted = entries.filter { gone.contains($0.id) || $0.splitOf.map(gone.contains) == true }
        for e in lastDeleted { collect("deleted", ["text": MessageFilter.forLog(e.raw), "category": e.category]) }
        entries.removeAll { gone.contains($0.id) || $0.splitOf.map(gone.contains) == true }
        Alerts.clear(lastDeleted.map(\.id))
        save()
    }

    func undoDelete() {
        collect("undo", ["entries": "\(lastDeleted.count)"])
        let back = Set(lastDeleted.map(\.id)) // a clean-up also changes entries it keeps: those go back as they were
        entries.removeAll { back.contains($0.id) }
        entries += lastDeleted; lastDeleted = []; save()
    }

    /// Splitting again replaces the earlier shares, so a later "it was 4 of us" edits instead of piling up.
    func applySplit(_ request: SplitRequest, to target: Entry) {
        let base = entries.first { $0.id == target.id } ?? target
        let (updated, owed) = Split.apply(request, to: base)
        entries.removeAll { $0.splitOf == base.id }
        if let i = entries.firstIndex(where: { $0.id == base.id }) { entries[i] = updated } else {
            var bill = updated; if bill.trip == nil { bill.trip = activeTrip }
            entries.append(bill)
        }
        entries += owed.map { var e = $0; e.trip = updated.trip ?? activeTrip; return e }
        save()
    }

    /// Adds rows this phone doesn't have. Rows it already has (same id) are left as they are on the phone.
    @discardableResult
    func importCSV(_ text: String) throws -> (added: Int, kept: Int) {
        var index = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var added = 0, kept = 0
        for e in try CSV.decode(text) {
            if index[e.id] != nil { kept += 1; continue }
            index[e.id] = entries.count; entries.append(e); added += 1
        }
        protectBackup = false // restored: backups are safe to replace again
        save()
        return (added, kept)
    }

    private var backupFileName: String { UserDefaults.standard.string(forKey: "backupFileName") ?? "ledger-backup.csv" }

    /// The newest backup file in a folder: "ledger-backup.csv" or a dated "ledger-backup 2026-12-01 1015.csv" beside it.
    nonisolated static func newestBackup(in folder: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("ledger-backup") && $0.pathExtension.lowercased() == "csv" }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da < db
            }
    }

    /// The folder backups go to now, if it can still be reached.
    private var currentFolder: URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
    }

    /// The backup a chosen folder already holds (another install, a reinstall), so the app asks before using it.
    /// nil when there's none, or when it's the folder you already back up to.
    func existingBackup(in url: URL) -> URL? {
        if let current = currentFolder, current.standardizedFileURL == url.standardizedFileURL { return nil }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        return Self.newestBackup(in: url)
    }

    /// Stops backing up; the files already in the folder stay.
    func stopBackup() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: "backupFolderName")
        UserDefaults.standard.removeObject(forKey: "backupFileName")
        backupFolderName = nil; backupProblem = nil
        backupTask?.cancel()
    }

    /// Why the last backup failed; shown in the menu, and as an alert only the first time.
    private(set) var backupProblem: String?
    /// "Imported 12 entries…", shown once after an import.
    var importResult: String?

    /// importExisting: merge the backup already in the folder, then keep backing up to it.
    /// Otherwise an existing backup is left untouched and a new file is written beside it.
    func setBackupFolder(_ url: URL, importExisting: Bool = false) {
        if let current = currentFolder, current.standardizedFileURL == url.standardizedFileURL {
            backupProblem = nil; backup(); return // the same folder again: keep using the same file
        }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let existing = Self.newestBackup(in: url)
        let hasExisting = existing != nil
        do {
            // Import first: if the file can't be read, nothing changes and it isn't overwritten.
            if let existing, importExisting {
                let r = try importCSV(String(contentsOf: existing, encoding: .utf8))
                importResult = "Imported \(r.added) \(r.added == 1 ? "entry" : "entries") from \(existing.lastPathComponent)"
                    + (r.kept > 0 ? ". \(r.kept) already on this phone were left as they are." : ".")
            }
            var name = existing?.lastPathComponent ?? "ledger-backup.csv"
            if hasExisting && !importExisting {
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HHmm"
                name = "ledger-backup \(f.string(from: Date())).csv"
            }
            UserDefaults.standard.set(try url.bookmarkData(), forKey: bookmarkKey)
            UserDefaults.standard.set(url.lastPathComponent, forKey: "backupFolderName")
            UserDefaults.standard.set(name, forKey: "backupFileName")
            backupFolderName = url.lastPathComponent
            backupProblem = nil
            backup()
        } catch {
            self.error = "Could not use that folder: \(error.localizedDescription)"
        }
    }

    private func save() {
        entries.sort { $0.date > $1.date }
        do {
            try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        } catch {
            self.error = "Could not save: \(error.localizedDescription)"
        }
        refreshCaches()
        backup()
    }

    private var backupTask: Task<Void, Never>?

    /// Writes the CSV off the main thread, half a second after the last change, so typing never waits on iCloud Drive.
    private func backup() {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        let snapshot = entries, name = backupFileName, key = bookmarkKey, protect = protectBackup
        backupTask?.cancel()
        backupTask = Task {
            try? await Task.sleep(for: .milliseconds(500)) // a burst of saves writes once
            guard !Task.isCancelled else { return }
            let result = await Task.detached {
                Store.write(CSV.encode(snapshot), count: snapshot.count, named: name, bookmark: bookmark, key: key, protect: protect)
            }.value
            if let newName = result.renamed { UserDefaults.standard.set(newName, forKey: "backupFileName") }
            // Say it once; the menu keeps showing it until a backup works again.
            if let failure = result.error, failure != backupProblem { error = failure }
            backupProblem = result.error
        }
    }

    /// Waits for a pending backup; the Shortcuts action calls this so the CSV is written before iOS suspends the app.
    func finishBackup() async { await backupTask?.value }

    /// Writes the backup. When the ledger couldn't be loaded, or this would shrink the file to under half its rows,
    /// a new dated file is written beside it instead, so the backup can never be wiped by a lost ledger.
    nonisolated private static func write(_ csv: String, count: Int, named name: String, bookmark: Data, key: String,
                                          protect: Bool) -> (error: String?, renamed: String?) {
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
            return ("Backup folder is not reachable. Pick it again, or stop backing up, from the … menu.", nil)
        }
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        var target = name, renamed: String?
        let old = folder.appending(path: name)
        if let text = try? String(contentsOf: old, encoding: .utf8) {
            let oldRows = text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 } - 1
            if protect || (oldRows > 4 && count < oldRows / 2) {
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HHmm"
                target = "ledger-backup \(f.string(from: Date())).csv"; renamed = target
            }
        }
        var coordError: NSError?, writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: folder.appending(path: target), options: .forReplacing, error: &coordError) { url in
            do { try csv.write(to: url, atomically: true, encoding: .utf8) } catch { writeError = error }
        }
        if stale, let fresh = try? folder.bookmarkData() { UserDefaults.standard.set(fresh, forKey: key) }
        return ((coordError ?? writeError).map { "Backup failed: \($0.localizedDescription)" }, renamed)
    }
}
