import SwiftUI
import LedgerCore

// Tap-to-pick building blocks: icons and chips instead of free-text fields.

let paymentMethods = ["UPI", "Cash", "Credit Card", "Debit Card", "Card", "Bank Transfer"]

/// A tile for every category, in groups; tap one to choose it.
struct CategoryGrid: View {
    @Binding var selection: String
    @ScaledMetric(relativeTo: .caption2) private var tile = 76 // fewer, wider tiles at large text sizes
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(RuleParser.groups, id: \.name) { group in
                Text(group.name).font(.subheadline.weight(.semibold)).foregroundStyle(subtle).accessibilityAddTraits(.isHeader)
                tiles(group.categories)
            }
        }
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func tiles(_ names: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tile), spacing: 8)], spacing: 8) {
            ForEach(names, id: \.self) { name in
                let on = selection == name
                Button { withAnimation(motion()) { selection = name } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: RuleParser.symbol(for: name)).font(.title3).frame(height: 26).accessibilityHidden(true)
                        Text(name).font(.caption2).lineLimit(3).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .padding(.vertical, 4)
                    .background(on ? AnyShapeStyle(accent.opacity(0.18)) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 12))
                    .overlay { if on { RoundedRectangle(cornerRadius: 12).stroke(accent, lineWidth: 2) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// One chip: filled when chosen (white on the accent passes 4.5:1, accent text on a tint didn't), at least 44pt tall.
/// The checkmark is drawn, not read: VoiceOver says "selected" from the trait.
struct Chip: View {
    let title: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Group {
            if on {
                Button(action: action) { label }.buttonStyle(.borderedProminent)
            } else {
                Button(action: action) { label }.buttonStyle(.bordered).tint(.secondary)
            }
        }
        .controlSize(.large)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    private var label: some View {
        HStack(spacing: 4) {
            if on { Image(systemName: "checkmark").font(.caption.bold()) }
            Text(title)
        }
    }
}

/// One-of-many chips (payment method, person). Tapping the chosen one clears it.
struct Chips: View {
    let options: [String]
    @Binding var selection: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let on = selection == option
                    Chip(title: option, on: on) { withAnimation(motion()) { selection = on ? "" : option } }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// Many-of-many chips (who shared a bill).
struct MultiChips: View {
    let options: [String]
    @Binding var selected: [String]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let on = selected.contains(option)
                    Chip(title: option, on: on) {
                        withAnimation(motion()) { if on { selected.removeAll { $0 == option } } else { selected.append(option) } }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// Everything you can type, one tappable example each. Tapping fills the text box.
struct HelpSheet: View {
    let use: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    static let sections: [(title: String, examples: [String])] = [
        ("Add money", ["1500 snacks via UPI", "uber 220 yesterday", "salary 50000 credited", "ordered pizza from zomato 450"]),
        ("Lend and borrow", ["lent 2000 to Rahul", "borrowed 1000 from Amit", "got 2000 back from Rahul"]),
        ("Split a bill", ["split the outing with 3 people", "split wifi, he paid 700", "roommate ne wifi ka aadha de diya",
                          "split 1200 dinner with Rahul and Amit"]),
        ("Refunds", ["amazon refunded 499"]),
        ("Trips", ["going on goa trip", "trip over"]),
        ("Delete", ["delete the latest entry", "delete today's entries", "all entries were test entries, please delete"]),
    ]

    var body: some View {
        NavigationStack {
            List {
                ForEach(Self.sections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.examples, id: \.self) { example in
                            Button(example) { use(example) }.tint(.primary)
                        }
                    }
                }
                Section { Text("Several entries at once: put one per line. Deletes and splits always ask before changing anything.") }
                    .font(.footnote).foregroundStyle(subtle)
            }
            .navigationTitle("What Can I Type?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Settings for reading bank SMS. iOS gives apps no SMS access, so this walks you through the one-time
/// Shortcuts automation that hands matching messages to the app, and lets you test a message first.
struct SMSSetupSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var sample = ""
    @State private var preview: Entry?
    @ScaledMetric(relativeTo: .footnote) private var badge = 22

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        if let last = store.lastMessageAt {
                            Text("Working · last SMS received \(last.formatted(.relative(presentation: .named)))")
                        } else {
                            Text("Not set up yet")
                        }
                    } icon: {
                        Image(systemName: store.lastMessageAt == nil ? "circle.dashed" : "checkmark.circle.fill")
                            .foregroundStyle(store.lastMessageAt == nil ? subtle : accent)
                    }
                } footer: {
                    Text("iPhone doesn't let any app read your messages. A one-time Shortcuts automation sends bank SMS to Simplest Ledger instead, in the background.")
                }

                // One space matches every message: any bank, any currency. The app drops what isn't a transaction.
                // A ready-made shortcut can't be shared: its action is tied to each person's sideloaded app ID.
                Section {
                    step(1, "Shortcuts → + → Automation → Message.")
                    step(2, "Change Sender to Message contains. Type one space.")
                    screenshot("ShortcutTrigger")
                    step(3, "Search Ledger, add Add to Ledger. Message: the blue Message. Show When Run off.")
                    screenshot("ShortcutAction")
                    step(4, "Tap › on Add to Ledger and set Sender to the blue Sender.")
                    step(5, "Tap › next to where. Automation on, Confirm Before Run off.")
                    screenshot("ShortcutRun")
                    Button { openURL(URL(string: "shortcuts://")!) } label: {
                        Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.glassProminent).tint(accent)
                } header: { Text("One-time setup, about a minute") } footer: {
                    Text("Chats and OTPs are ignored automatically. With the Sender set, ads (senders ending in -P) are skipped, and a text from a phone number waits in Needs input instead of being added. On iOS 26: Automation tab → + → Message, then Run Immediately.")
                }

                Section {
                    TextField("Bank SMS", text: $sample, prompt: Text("Paste a bank SMS").foregroundStyle(subtle), axis: .vertical)
                        .lineLimit(2...5)
                    if !sample.trimmingCharacters(in: .whitespaces).isEmpty {
                        if let reason = MessageFilter.ignoreReason(sample) {
                            Label("Would be skipped: looks like \(reason)", systemImage: "nosign").foregroundStyle(subtle)
                        } else if let preview {
                            EntryRow(entry: preview) // preview only, nothing is saved
                        } else {
                            ProgressView()
                        }
                    }
                } header: { Text("Try a message") } footer: {
                    Text("Shows what would be saved, read the same way as a real SMS. Nothing is added from here.")
                }
            }
            // The same reading as a real SMS (Apple Intelligence, shop memory, refunds), once typing pauses.
            .task(id: sample) {
                preview = nil
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, MessageFilter.ignoreReason(sample) == nil,
                      !sample.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                preview = await SmartParser.preview(sample, store: store)
            }
            .task { Alerts.ask() } // SMS that need input arrive as notifications: ask while setting up, not later
            .navigationTitle("Read Bank SMS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func screenshot(_ name: String) -> some View {
        Image(name).resizable().scaledToFit().clipShape(.rect(cornerRadius: 12)).accessibilityHidden(true) // steps say it in words
    }

    private func step(_ n: Int, _ text: String) -> some View {
        Label { Text(text) } icon: {
            Text("\(n)").font(.footnote.bold()).frame(minWidth: badge, minHeight: badge).background(.fill.tertiary, in: .circle)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(n). \(text)")
    }
}

/// Edit an entry by tapping: amount, a category tile, a person chip, a payment chip. Extras hide under "More".
struct EditView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let original: Entry
    @State private var entry: Entry
    @State private var amountText: String
    @State private var newPerson = ""
    @State private var reply = ""
    @State private var confirmDiscard = false
    @State private var showAllPurchases = false
    @FocusState private var focus: Field?

    enum Field { case amount, reply, person, note }

    init(entry: Entry) {
        original = entry
        _entry = State(initialValue: entry)
        _amountText = State(initialValue: entry.amount.map { "\($0)" } ?? "")
    }

    private var draft: Entry {
        var e = entry
        e.amount = RuleParser.number(amountText) // "12,50" is 12.50, "1,500" is 1500
        let typed = newPerson.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty { e.person = typed.capitalized }
        return e
    }

    private var changed: Bool { draft != original || !reply.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Live: the question disappears the moment you tap the answer. A flag (unknown sender, "not an expense")
    /// stays until you Save, which is how you confirm it.
    private var question: String {
        if draft.question == Refund.question { return Refund.question }
        let missing = draft.missingInfo(checkCategory: original.needsInput) // a quiet "Other" isn't asked about
        return missing.isEmpty && Store.flags.contains(draft.question) ? draft.question : missing
    }
    private var isFlag: Bool { Store.flags.contains(question) }

    private var symbol: String { Currency.of(entry.currency ?? store.currency).symbol }

    var body: some View {
        NavigationStack {
            Form {
                if !question.isEmpty {
                    Section {
                        Label { Text(question).font(.headline) } icon: {
                            Image(systemName: "questionmark.circle.fill").foregroundStyle(warningColor)
                        }
                        // Answer in words ("uber to office", "lent to Rahul") and get back to what you were doing.
                        if !isFlag {
                        TextField("Answer", text: $reply,
                                  prompt: Text(question == Refund.question ? "Type the shop, e.g. Amazon" : "Type here").foregroundStyle(subtle))
                            .font(.title3).focused($focus, equals: .reply).submitLabel(.done).onSubmit(save)
                            .padding(10).background(accent.opacity(0.12), in: .rect(cornerRadius: 10))
                        }
                    } footer: { Text(isFlag ? "Save keeps it as it is. Not real? Cancel, then swipe it away." : "Type the answer and Save, or tap one below.") }
                    .transition(.opacity)
                }
                if entry.question == Refund.question { refundSection }
                Section {
                    HStack(spacing: 4) {
                        Text(symbol).font(.largeTitle.bold()).foregroundStyle(subtle).accessibilityHidden(true)
                        TextField("0", text: $amountText)
                            .font(.largeTitle.bold()).keyboardType(.decimalPad).focused($focus, equals: .amount)
                            .accessibilityLabel("Amount")
                    }
                    if !amountText.isEmpty && RuleParser.number(amountText) == nil {
                        Text("That isn't an amount. Use digits, like 499 or 1,500.").font(.caption).foregroundStyle(dangerColor)
                    }
                    Picker("Type", selection: $entry.kind) {
                        ForEach(Kind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if let total = entry.splitTotal { LabeledContent("Your share of", value: money(total, code: entry.currency)) }
                }
                if entry.source == "sms" { messageSection }
                if entry.kind != .transfer { Section("Category") { CategoryGrid(selection: $entry.category) } }
                if entry.kind.needsPerson || !entry.person.isEmpty || (entry.kind != .transfer && Memory.account(entry) != nil) {
                    Section {
                        if !store.people.isEmpty { Chips(options: store.people, selection: $entry.person) }
                        TextField("Someone new", text: $newPerson).textInputAutocapitalization(.words)
                            .focused($focus, equals: .person)
                    } header: { Text("Who") } footer: {
                        if !entry.kind.needsPerson, let account = Memory.account(entry) {
                            Text("The next payment with a/c ••\(account) gets the same name, and the category you pick.")
                        }
                    }
                }
                Section("Paid with") { Chips(options: paymentMethods, selection: $entry.method) }
                Section {
                    DisclosureGroup("More") {
                        DatePicker("Date", selection: $entry.date, displayedComponents: .date)
                        TextField("Note", text: $entry.note).focused($focus, equals: .note)
                        if entry.source != "sms" { LabeledContent("You typed") { Text(tagged(entry.raw)) } }
                    }
                }
            }
            .animation(motion(), value: question)
            .onAppear {
                if question == "How much was it?" { focus = .amount } else if !question.isEmpty && question != Refund.question { focus = .reply }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focus = nil } // every field, not just two
                }
            }
            .navigationTitle("Entry")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(changed) // swipe-down doesn't throw away what you typed
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if changed { confirmDiscard = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).bold().tint(accent) }
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        }
    }

    /// The bank's own words, so you can read what a payment was and set its category. A merged entry shows every text,
    /// with a way to take the merge apart.
    private var messageSection: some View {
        let merged = original.also != nil, moved = original.kind == .transfer
        return Section {
            ForEach(Array(original.texts.enumerated()), id: \.offset) { Text(tagged($0.element)).font(.callout).textSelection(.enabled) }
            if merged {
                Button(moved ? "Not a Transfer" : "These Are Two Payments") {
                    if changed { store.save(edit: draft, from: original) } // keep what you typed
                    withAnimation(motion()) { store.separate(original.id) }
                    dismiss()
                }
            }
        } header: { Text(merged ? "Messages" : "Message") } footer: {
            if merged {
                Text(moved ? "Moved between your own accounts, so it isn't counted as spent or received. The button makes it two entries again."
                           : "One payment, told by \(original.texts.count) messages and counted once. The button makes them separate entries.")
            }
        }
    }

    /// Purchases this refund could be for: the likely one first, each with its date, card and shop.
    @ViewBuilder private var refundSection: some View {
        let suggested = store.suggestedPurchase(for: entry)
        let all = Refund.candidates(for: entry, in: store.entries)
        let ordered = (suggested.map { [$0] } ?? []) + all.filter { $0.id != suggested?.id }
        let list = showAllPurchases ? ordered : Array(ordered.prefix(5))
        Section {
            ForEach(list) { p in
                Button {
                    withAnimation(motion()) { store.applyRefund(entry, to: p) }
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text((Shop.payee(p.raw) ?? p.displayText) + (p.id == suggested?.id ? " · Likely" : ""))
                                .foregroundStyle(.primary).lineLimit(2)
                            Text([p.date.formatted(.dateTime.day().month(.abbreviated).locale(english)),
                                  Refund.card(p.raw).map { "card ••\($0)" } ?? "", p.category].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(subtle)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(p.amount.map { money($0, code: p.currency) } ?? "").monospacedDigit().foregroundStyle(.primary)
                            // What tapping does, before you tap: the purchase after this refund comes off.
                            if let after = Refund.apply(entry, to: p).amount, p.amount != nil {
                                Text("becomes \(money(after, code: p.currency))").font(.caption).monospacedDigit().foregroundStyle(subtle)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if ordered.count > list.count {
                Button("Show all \(ordered.count)") { withAnimation(motion()) { showAllPurchases = true } }
            }
        } header: { Text("Refund for which purchase?") } footer: {
            Text("Tap one to take the refund off it, type the shop above, or Save to keep this as money in.")
        }
    }

    private func save() {
        var e = draft
        let typed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        // A deliberate "Other" is fine once you've saved; a refund keeps its question so a typed shop can match it.
        if typed.isEmpty || e.question != Refund.question { e.question = e.missingInfo(checkCategory: false) }
        withAnimation(motion()) { store.save(edit: e, from: original) }
        if !typed.isEmpty {
            let id = e.id
            Task { if let problem = await store.answer(id, with: typed) { store.error = problem } }
        }
        dismiss()
    }
}

/// Past SMS entries that look wrong by today's rules. Every line starts ticked; nothing changes until you tap Apply.
struct CleanupSheet: View {
    let done: (Int) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Cleanup.Item] = []
    @State private var skipped = Set<UUID>()

    private var chosen: [Cleanup.Item] { items.filter { !skipped.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                group("Not a payment", "The ticked ones are deleted.") { if case .remove = $0 { true } else { false } }
                group("Same payment twice", "The two become one entry, counted once.") { if case .same = $0 { true } else { false } }
                group("Own transfers", "The two become one Transfer, not counted as spent or received.") { if case .transfer = $0 { true } else { false } }
                group("Wrong category", "The ticked ones change. Untick one that is right: later messages then follow it.") { if case .category = $0 { true } else { false } }
                group("Money that came back", "Counted as spent until now. Each asks which purchase it was for.") { $0 == .refund }
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView("Nothing to clean up", systemImage: "checkmark.circle",
                                           description: Text("Your past bank messages all look right."))
                }
            }
            .navigationTitle("Clean Up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(items.isEmpty ? "Done" : "Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if !items.isEmpty {
                        Button("Apply \(chosen.count)") {
                            let count = chosen.count
                            withAnimation(motion()) { store.cleanUp(chosen, unticked: items.filter { skipped.contains($0.id) }) }
                            dismiss(); done(count)
                        }.bold().tint(accent).disabled(chosen.isEmpty)
                    }
                }
            }
        }
        .onAppear {
            items = Cleanup.find(in: store.entries)
            skipped = Set(items.filter { Cleanup.onlyRecord($0, in: store.entries) }.map(\.id))
        }
    }

    @ViewBuilder private func group(_ title: String, _ note: String, _ fits: (Cleanup.Fix) -> Bool) -> some View {
        let list = items.filter { fits($0.fix) }
        if !list.isEmpty {
            Section { ForEach(list) { line($0) } } header: { Text("\(title) (\(list.count))") } footer: { Text(note) }
        }
    }

    private func line(_ item: Cleanup.Item) -> some View {
        let on = !skipped.contains(item.id)
        return Button { if on { skipped.insert(item.id) } else { skipped.remove(item.id) } } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? accent : subtle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(item.entry.date.formatted(.dateTime.day().month(.abbreviated).locale(english))).font(.headline)
                        Spacer()
                        Text(item.entry.amount.map { money($0, code: item.entry.currency) } ?? "?").font(.headline.monospacedDigit())
                    }
                    Text(tagged(item.entry.raw)).font(.caption).foregroundStyle(subtle).lineLimit(3)
                    if let reason = why(item) { Text(reason).font(.caption.weight(.medium)).lineLimit(3) }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func why(_ item: Cleanup.Item) -> String? {
        if Cleanup.onlyRecord(item, in: store.entries) {
            return "Only an OTP, with no other message about this payment. Tick it to delete."
        }
        return switch item.fix {
        case .remove(let reason): "Will be deleted: looks like \(reason)"
        case .same(let e): "Same as: \(e.raw)"
        case .transfer(let e): "Other half: \(e.raw)"
        case .refund: nil
        case .category(let name): "\(item.entry.category) → \(name)"
        }
    }
}

/// Confirms a split before anything changes. One choice up top, then only the fields that choice needs.
struct SplitSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let target: Entry
    enum Mode: Hashable { case equal, paidAmount }
    @State private var mode: Mode
    @State private var request: SplitRequest
    @State private var picked: [String]
    @State private var newName = ""
    @State private var paidText: String

    init(pending: PendingSplit) {
        target = pending.target
        _mode = State(initialValue: pending.request.contributed == nil ? .equal : .paidAmount)
        _request = State(initialValue: pending.request)
        _picked = State(initialValue: pending.request.names)
        _paidText = State(initialValue: pending.request.contributed.map { "\($0)" } ?? "")
    }

    /// A name typed but not yet submitted still counts.
    private var names: [String] {
        let typed = newName.trimmingCharacters(in: .whitespaces).capitalized
        return typed.isEmpty || picked.contains(typed) ? picked : picked + [typed]
    }

    private var current: SplitRequest {
        var r = request
        r.names = names
        r.others = max(r.others, names.count, 1)
        if mode == .paidAmount {
            r.contributed = RuleParser.number(paidText) ?? 0
            r.alreadyPaid = true
        } else {
            r.contributed = nil
        }
        return r
    }

    private var bill: Decimal { target.splitTotal ?? target.amount ?? 0 }

    /// Why Split can't be tapped yet, or nil.
    private var problem: String? {
        guard mode == .paidAmount else { return nil }
        if !paidText.isEmpty && RuleParser.number(paidText) == nil { return "That isn't an amount. Use digits, like 499." }
        let paid = current.contributed ?? 0
        if paid <= 0 { return "Type what they paid." }
        if bill > 0 && paid >= bill { return "They paid the whole bill or more. Use Lent or Borrowed instead." }
        return nil
    }

    private var symbol: String { Currency.of(target.currency ?? store.currency).symbol }

    var body: some View {
        let result = Split.apply(current, to: target)
        NavigationStack {
            Form {
                Section { EntryRow(entry: target) }
                // The result first, so it's visible at the sheet's half height.
                Section {
                    LabeledContent("Your share") {
                        Text(money(result.updated.amount ?? 0, code: target.currency)).font(.title2.bold()).foregroundStyle(.primary)
                    }
                    if mode == .equal && !current.alreadyPaid {
                        LabeledContent("Each owes you", value: money(result.owed.first?.amount ?? 0, code: target.currency))
                    }
                } footer: { Text(problem ?? "Total bill \(money(result.updated.splitTotal ?? 0, code: target.currency))") }
                .contentTransition(.numericText()) // shares roll as you change the choices
                .animation(motion(), value: current)
                Section {
                    Picker("How", selection: $mode.animation(motion())) {
                        Text("Split equally").tag(Mode.equal)
                        Text("They paid \(symbol)…").tag(Mode.paidAmount)
                    }
                    .pickerStyle(.segmented)
                }
                if mode == .equal {
                    Section("With") {
                        // Shows and changes the same number: at least as many as the names picked.
                        Stepper("\(current.others) other\(current.others == 1 ? "" : "s")",
                                value: Binding(get: { current.others }, set: { request.others = $0 }),
                                in: max(1, names.count)...20)
                        let options = (store.people + picked).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                        if !options.isEmpty { MultiChips(options: options, selected: $picked) }
                        TextField("Add a name", text: $newName)
                            .textInputAutocapitalization(.words)
                            .onSubmit {
                                let n = newName.trimmingCharacters(in: .whitespaces).capitalized
                                if !n.isEmpty && !picked.contains(n) { withAnimation(motion()) { picked.append(n) } }
                                newName = ""
                            }
                        Toggle("They already paid me", isOn: $request.alreadyPaid)
                    }
                } else {
                    Section("They paid") {
                        HStack(spacing: 4) {
                            Text(symbol).font(.title2.bold()).foregroundStyle(subtle).accessibilityHidden(true)
                            TextField("0", text: $paidText).font(.title2.bold()).keyboardType(.decimalPad)
                                .accessibilityLabel("Amount they paid")
                        }
                    }
                }
            }
            .navigationTitle("Split")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Split") { withAnimation(motion()) { store.applySplit(current, to: target) }; dismiss() }.bold()
                        .disabled(problem != nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// First launch: three short pages on what the app does, then straight to typing.
struct IntroView: View {
    /// true when they chose to set up bank SMS now.
    let done: (Bool) -> Void
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                card(symbol: "text.bubble", title: "Type it like you'd say it",
                     text: "“1500 snacks via UPI”, “lent 2000 to Rahul”, “uber 220 yesterday”. Hindi and Hinglish work too.").tag(0)
                card(symbol: "message.badge", title: "Bank SMS, added for you",
                     text: "A one-time Shortcuts automation sends bank texts here. OTPs, ads and chats are skipped.").tag(1)
                card(symbol: "bell.badge", title: "Asked only when unsure",
                     text: "If an SMS is unclear or a refund needs its purchase, a notification asks. Answer it right there.").tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            VStack(spacing: 12) {
                if page < 2 {
                    Button { withAnimation(motion()) { page += 1 } } label: { Text("Next").bold().frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent).controlSize(.large)
                    Button("Skip") { done(false) }.frame(minHeight: 44)
                } else {
                    Button { Alerts.ask(); done(true) } label: { Text("Set Up Bank SMS").bold().frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent).controlSize(.large)
                    Button("Later, Just Let Me Type") { done(false) }.frame(minHeight: 44)
                }
            }
            .padding()
        }
        .tint(accent)
    }

    private func card(symbol: String, title: String, text: String) -> some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: symbol).font(.system(size: 64)).foregroundStyle(accent).accessibilityHidden(true)
            Text(title).font(.title.bold()).multilineTextAlignment(.center)
            Text(text).font(.body).foregroundStyle(subtle).multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 32)
        .accessibilityElement(children: .combine)
    }
}
