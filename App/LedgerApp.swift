import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import VisionKit
import LedgerCore

@main
struct LedgerApp: App {
    @State private var store = Store.shared
    init() { Alerts.listen() }
    var body: some Scene {
        WindowGroup { ContentView().environment(store).tint(accent) } // one accent everywhere, not system blue
    }
}

let english = Locale(identifier: "en_IN")

/// Teal accent. Light #008069 is ~5:1 on white; dark #00866A is 4.5:1 both as text on black and under white text.
let accent = Color(UIColor { $0.userInterfaceStyle == .dark
    ? UIColor(red: 0, green: 0x86 / 255, blue: 0x6A / 255, alpha: 1)
    : UIColor(red: 0, green: 0x80 / 255, blue: 0x69 / 255, alpha: 1) })

/// Text colours that pass 4.5:1 in both modes (system green and orange are about 2.2:1 on white).
let moneyInColor = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemGreen : UIColor(red: 0, green: 0x7A / 255, blue: 0x33 / 255, alpha: 1) })
let warningColor = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemOrange : UIColor(red: 0xB3 / 255, green: 0x4D / 255, blue: 0, alpha: 1) })
let dangerColor = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.85, green: 0.2, blue: 0.2, alpha: 1)
    : UIColor(red: 0.75, green: 0.1, blue: 0.1, alpha: 1) })
/// Captions: darker than .secondary (3.4:1 over the row fill) so small text stays readable.
let subtle = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.72, alpha: 1) : UIColor(white: 0.36, alpha: 1) })

/// The app's motion, or a short fade with Reduce Motion on.
func motion() -> Animation { UIAccessibility.isReduceMotionEnabled ? .easeInOut(duration: 0.2) : .snappy }

/// How VoiceOver should say an amount: "1,50,000 Indian rupees" rather than "rupee sign 1 comma 50 comma 000".
func spoken(_ value: Decimal?, code: String? = nil) -> String {
    guard let value else { return "amount missing" }
    return value.formatted(.currency(code: code ?? Currency.current.code).locale(Locale(identifier: "en_IN")).presentation(.fullName))
}

/// Devanagari text is tagged Hindi so VoiceOver reads it in a Hindi voice.
func tagged(_ text: String) -> AttributedString {
    var a = AttributedString(text)
    if text.unicodeScalars.contains(where: { (0x0900...0x097F).contains($0.value) }) { a.languageIdentifier = "hi" }
    return a
}

/// A short message over the input bar; deletes carry Undo.
struct Toast: Equatable {
    let id = UUID()
    var text: String
    var undo = false
}

/// A swipe to the right. UIKit's own, so scrolling, taps and closing a row's open Delete button still work.
struct SwipeRight: UIGestureRecognizerRepresentable {
    let action: () -> Void
    func makeUIGestureRecognizer(context: Context) -> UISwipeGestureRecognizer {
        let swipe = UISwipeGestureRecognizer()
        swipe.direction = .right
        return swipe
    }
    func handleUIGestureRecognizerAction(_ recognizer: UISwipeGestureRecognizer, context: Context) { action() }
}

struct ContentView: View {
    @Environment(Store.self) private var store
    @State private var input = ""
    @State private var queue: [QueuedLine] = [] // sent lines still being understood
    @State private var working = false
    @State private var scanning: QueuedLine? // receipt being read
    @State private var filter = Filter.all
    @State private var search = ""
    @AppStorage("recentSearches") private var recentSearches = "" // newest first, one per line, on this phone only
    @State private var askTripName = false
    @State private var tripName = ""
    @State private var notice: String? // shown above the text box when a command found nothing
    @State private var noticeChips: [String] = []
    @State private var showHelp = false
    @State private var showSMS = false
    @State private var showCleanup = false
    @State private var showSort = false
    @State private var toSort: (count: Int, total: Decimal, currency: String?) = (0, 0, nil)
    @State private var showScanner = false
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var editing: Entry?
    @State private var showStatement = false
    @State private var showPicker = false
    @State private var pickerMode = PickerMode.csv // kept after the picker closes, so its result goes to the right place
    @State private var existingBackup: URL? // chosen folder already has a backup: ask before using it
    @State private var splitting: PendingSplit?
    @State private var splitQueue: [PendingSplit] = [] // a second split line waits for the first sheet to close
    @State private var toast: Toast?
    @State private var suggestion: (didYouMean: String?, chips: [String]) = (nil, [])
    @AppStorage("onboarded") private var onboarded = false
    @State private var showIntro = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<UUID>()
    @State private var confirmDelete = false
    // Haptic and symbol-bounce triggers.
    @State private var added = 0
    @State private var justAdded = false // the send arrow shows a tick for a moment
    @State private var flagged = 0
    @State private var deleted = 0
    @FocusState private var inputFocused: Bool
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum PickerMode { case csv, folder }
    enum Filter { case all, needsInput, trip }

    /// One motion style for the whole app: short and springy, or a plain fade with Reduce Motion on.
    private func animate(_ change: () -> Void) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.35), change)
    }

    private var barTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    private var shown: [Entry] {
        // "540" or "₹5,40" also finds the amount as stored (540), not only as shown.
        let digits = search.filter { $0.isNumber || $0 == "." }
        let onlyAmount = !digits.isEmpty && search.allSatisfy { $0.isNumber || ".,₹ ".contains($0) }
        let inFilter = store.entries.filter { e in
            switch filter {
            case .all: true
            case .needsInput: e.needsInput
            case .trip: e.trip != nil && e.trip == store.activeTrip
            }
        }
        guard !search.isEmpty else { return inFilter }
        let fields: (Entry) -> [String] = { e in
            [e.raw, e.category, e.person, e.method, e.note, e.trip ?? "", e.amount.map { money($0, code: e.currency) } ?? "",
             e.date.formatted(.dateTime.day().month().year().locale(english))]
        }
        let exact = inFilter.filter { e in
            if onlyAmount, let a = e.amount, "\(a)".hasPrefix(digits) { return true }
            return fields(e).contains { $0.localizedCaseInsensitiveContains(search) }
        }
        // Nothing matches as typed: allow one wrong letter per word, so "amzon" still finds Amazon.
        return exact.isEmpty ? inFilter.filter { Suggest.loosely(fields($0).joined(separator: " "), matches: search) } : exact
    }

    private var recent: [String] { recentSearches.split(separator: "\n").map(String.init) }

    private func rememberSearch() {
        let typed = search.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return }
        recentSearches = ([typed] + recent.filter { $0.caseInsensitiveCompare(typed) != .orderedSame }).prefix(5).joined(separator: "\n")
    }

    private func startTrip(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        // A trip name used before gets the month added, so two Goa trips don't merge.
        let unique = TripCommand.uniqueName(clean.isEmpty ? "Trip" : clean, existing: Set(store.entries.compactMap(\.trip)))
        animate { store.activeTrip = unique; filter = .trip }
    }

    private func show(_ text: String, undo: Bool = false) {
        animate { toast = Toast(text: text, undo: undo) }
        AccessibilityNotification.Announcement(text).post()
    }

    private func delete(_ ids: [UUID]) {
        animate { store.delete(ids: ids) }
        deleted += 1
        show(ids.count == 1 ? "Deleted" : "Deleted \(ids.count) entries", undo: true)
    }

    private func endTrip() { animate { store.activeTrip = nil; if filter == .trip { filter = .all } } }

    /// "🧳 Goa · ₹12,400 · End": the running trip, always one tap away.
    @ViewBuilder private var tripBanner: some View {
        if let trip = store.activeTrip {
            HStack {
                Text("🧳").font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(trip).font(.headline)
                    Text("\(money(store.entries.spent(onTrip: trip))) spent · new entries go here")
                        .font(.caption).foregroundStyle(subtle)
                        .contentTransition(.numericText())
                }
                Spacer()
                Button("End Trip", action: endTrip).buttonStyle(.bordered)
            }
            .transition(barTransition)
        }
    }

    /// A month: one section per ten days, the first one carrying the month's name and what you spent in it.
    private func monthRows(_ month: Periods.Month) -> some View {
        ForEach(month.parts) { part in
            Section {
                ForEach(part.entries) { e in
                    Group {
                        if editMode.isEditing { EntryRow(entry: e) } // tap selects while selecting
                        else { Button { editing = e } label: { EntryRow(entry: e) }.tint(.primary) }
                    }
                        .matchedTransitionSource(id: e.id, in: zoom) // the edit sheet zooms out of this row
                        .contextMenu { rowMenu(e) } // long-press actions
                }
                // Swipe-to-delete off while selecting, so rows show only the checkmark.
                .onDelete(perform: editMode.isEditing ? nil : { offsets in delete(offsets.map { part.entries[$0].id }) })
            } header: {
                PeriodHeader(month: month, part: part)
            }
        }
    }

    /// The list with its toolbar and sheets; `body` adds the file pickers and dialogs (split so it type-checks).
    private var content: some View {
            List(selection: $selection) {
                tripBanner
                filterPicker
                .listRowBackground(Color.clear)
                if toSort.count > 0, filter == .all, search.isEmpty, !editMode.isEditing { Section { sortRow }.transition(.opacity) }

                // Sent lines waiting to be understood; newest on top, each becomes its entry in place.
                ForEach(([scanning].compactMap { $0 } + queue).reversed()) { line in
                    ReadingRow(text: line.text)
                        .selectionDisabled()
                        .transition(barTransition)
                }

                ForEach(Periods.months(shown)) { monthRows($0) }

                // A row, not an overlay: an overlay centers on the screen and slides onto the filter when the keyboard opens.
                if store.entries.isEmpty && queue.isEmpty && scanning == nil {
                    ContentUnavailableView("No entries yet", systemImage: "text.bubble",
                        description: Text("Type what happened below, like “1500 snacks via UPI”. Anything unclear goes to Needs input."))
                        .listRowBackground(Color.clear)
                        .selectionDisabled()
                        .transition(.opacity)
                } else if shown.isEmpty && queue.isEmpty && scanning == nil {
                    Group {
                        if !search.isEmpty { ContentUnavailableView.search(text: search) }
                        else if filter == .needsInput { ContentUnavailableView("Nothing to check", systemImage: "checkmark.circle",
                                                                               description: Text("Every entry has what it needs.")) }
                        else { ContentUnavailableView("Nothing on this trip yet", systemImage: "suitcase",
                                                     description: Text("What you add now goes here.")) }
                    }
                    .listRowBackground(Color.clear)
                    .selectionDisabled()
                }
            }
            .id(store.currency) // amounts read the currency directly, so redraw them when it changes
            .environment(\.editMode, $editMode)
            .sensoryFeedback(.success, trigger: added)
            .sensoryFeedback(.warning, trigger: flagged)
            .sensoryFeedback(.impact(weight: .medium), trigger: deleted)
            .sensoryFeedback(.selection, trigger: selection)
            .scrollDismissesKeyboard(.interactively)
            .gesture(SwipeRight { if !editMode.isEditing { showStatement = true } })
            // Search sits under the title so the bottom edge belongs to the input bar.
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic))
            .searchSuggestions {
                if search.isEmpty && !recent.isEmpty {
                    ForEach(recent, id: \.self) { Label($0, systemImage: "clock.arrow.circlepath").searchCompletion($0) }
                    Button("Clear Recent Searches", role: .destructive) { recentSearches = "" }
                }
            }
            .onSubmit(of: .search, rememberSearch)
            .animation(motion(), value: shown.map(\.id)) // rows glide to their new place when an answer or edit moves them
            .safeAreaBar(edge: .bottom) { // safeAreaBar adds the scroll edge fade under the glass
                ZStack { // the input bar and delete bar slide past each other
                    if editMode.isEditing { deleteBar.transition(barTransition) } else { inputBar.transition(barTransition) }
                }
            }
            // No focus at launch: the keyboard would cover the ledger. Tap the box to type.
            .onChange(of: input) { if !input.isEmpty { notice = nil } } // typing replaces the fix-it hint
            // Suggestions are worked out once typing pauses, not on every keystroke.
            .task(id: input) {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                suggestion = Suggest.forInput(input, entries: store.entries, activeTrip: store.activeTrip)
            }
            .onChange(of: showStatement || editing != nil || showPicker || splitting != nil || editMode.isEditing
                      || showSMS || showHelp || showCleanup || showSort) { _, open in
                if open { inputFocused = false }
            }
            // A second split line opens its sheet once the first is done.
            .onChange(of: splitting == nil) { _, closed in
                guard closed, !splitQueue.isEmpty else { return }
                Task { try? await Task.sleep(for: .milliseconds(400)); splitting = splitQueue.removeFirst() }
            }
            .task(id: toast?.id) {
                guard toast != nil else { return }
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { animate { toast = nil } }
            }
            .navigationTitle("Ledger")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if editMode.isEditing {
                        let allSelected = !shown.isEmpty && selection.count == shown.count
                        Button(allSelected ? "Deselect All" : "Select All") {
                            animate { selection = allSelected ? [] : Set(shown.map(\.id)) }
                        }
                    } else {
                        Button("Statement") { showStatement = true }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if editMode.isEditing {
                        Button("Done") { animate { editMode = .inactive; selection = [] } }.bold()
                    } else {
                        moreMenu
                    }
                }
            }
            .sheet(item: $editing) { EditView(entry: $0).navigationTransition(.zoom(sourceID: $0.id, in: zoom)) }
            .sheet(isPresented: $showStatement) { StatementView { animate { filter = .needsInput } } }
            .sheet(item: $splitting) { SplitSheet(pending: $0) }
            .fullScreenCover(isPresented: $showIntro) {
                IntroView { setUpSMS in onboarded = true; showIntro = false; if setUpSMS { showSMS = true } }
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScanner { images in showScanner = false; readReceipt(images) }.ignoresSafeArea()
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data)?.cgImage {
                        readReceipt([image])
                    } else {
                        notice = "Couldn't open that picture. Try another, or type the amount."
                        noticeChips = []
                    }
                    photoItem = nil
                }
            }
    }

    var body: some View {
        NavigationStack {
            content
            .sheet(isPresented: $showSMS) { SMSSetupSheet() }
            .sheet(isPresented: $showSort) { SortSheet() }
            .task(id: store.version) { // off the main thread: it reads every bank text
                let entries = store.entries
                let groups = await Task.detached { Sorting.groups(in: entries) }.value
                guard !Task.isCancelled else { return }
                animate { toSort = (groups.reduce(0) { $0 + $1.entries.count }, groups.reduce(0) { $0 + $1.total }, groups.first?.currency) }
            }
            .sheet(isPresented: $showCleanup) {
                CleanupSheet { n in show("Cleaned up \(n) \(n == 1 ? "entry" : "entries")", undo: true) }
            }
            .sheet(isPresented: $showHelp) { HelpSheet { input = $0; notice = nil; showHelp = false; inputFocused = true } }
            .fileImporter(isPresented: $showPicker,
                          allowedContentTypes: pickerMode == .folder ? [.folder] : [.commaSeparatedText, .plainText]) { result in
                guard case .success(let url) = result else { return }
                if pickerMode == .folder {
                    if store.existingBackup(in: url) != nil { existingBackup = url } else { store.setBackupFolder(url) }
                    return
                }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                do {
                    let r = try store.importCSV(String(contentsOf: url, encoding: .utf8))
                    show("Imported \(r.added) \(r.added == 1 ? "entry" : "entries")" + (r.kept > 0 ? ", \(r.kept) already here left as they are" : ""))
                } catch {
                    store.error = error.localizedDescription
                }
            }
            .confirmationDialog("This folder already has a backup",
                                isPresented: Binding(get: { existingBackup != nil }, set: { if !$0 { existingBackup = nil } }),
                                titleVisibility: .visible, presenting: existingBackup) { url in
                Button("Import It") { store.setBackupFolder(url, importExisting: true) }
                Button("Keep It, Save a New File Beside It") { store.setBackupFolder(url) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Import adds the entries this phone doesn't have; entries already here stay as they are. The old backup file isn't changed either way.")
            }
            .onChange(of: store.importResult) { _, text in if let text { show(text); store.importResult = nil } }
            .alert("Start a Trip", isPresented: $askTripName) {
                TextField("Where? e.g. Goa", text: $tripName)
                Button("Start") { startTrip(tripName) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Everything you add until you end it is grouped under this trip.") }
            .alert("Problem", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                Button("OK") {}
            } message: { Text(store.error ?? "") }
            // ledger://add?text=... (a Shortcut, WhatsApp's Share menu) only fills the box: any app or web page can open
            // a link, so nothing is added until you tap send.
            .onOpenURL { url in
                guard url.host() == "add",
                      let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                        .queryItems?.first(where: { $0.name == "text" })?.value else { return }
                input = String(text.prefix(2000)); notice = "From a link. Check it, then tap ↑ to add."; noticeChips = []
                inputFocused = true
            }
            // A tapped "needs input" notification opens that entry, closing whatever sheet was open first.
            .onChange(of: store.openEntry, initial: true) { _, id in
                guard let id, let e = store.entries.first(where: { $0.id == id }) else { return }
                store.openEntry = nil
                let busy = showStatement || splitting != nil || showSMS || showHelp || showCleanup || showSort || editing != nil || showIntro
                showStatement = false; splitting = nil; showSMS = false; showHelp = false; editing = nil; showIntro = false
                showCleanup = false; showSort = false
                if busy { Task { try? await Task.sleep(for: .milliseconds(500)); editing = e } } else { editing = e }
            }
            .task {
                if store.lastMessageAt != nil { Alerts.ask() } // SMS users from before alerts existed
                Alerts.setButtons(store.topCategories(2))
                if !onboarded {
                    if store.entries.isEmpty { showIntro = true } else { onboarded = true } // existing users skip it
                }
                #if DEBUG
                await runTestHooks()
                #endif
                startCollecting()
                let moves = store.joinPastMoves()
                if moves > 0 { show("Joined \(moves) \(moves == 1 ? "move" : "moves") between your own accounts", undo: true) }
            }
        }
    }

    #if DEBUG
    /// CI simulator screenshots: `-add "line1\nline2"`, `-statement`, `-sms "…"`. Debug builds only.
    private func runTestHooks() async {
        let args = ProcessInfo.processInfo.arguments
        if args.count > 1 && !args.contains("-intro") { showIntro = false; onboarded = true }
        if args.contains("-focus") { inputFocused = true }
        if let i = args.firstIndex(of: "-add"), i + 1 < args.count { input = args[i + 1]; add() }
        showStatement = args.contains("-statement")
        showSMS = args.contains("-sms-setup")
        if args.contains("-edit-first") { editing = store.entries.first(where: \.needsInput) ?? store.entries.first }
        for i in args.indices where args[i] == "-sms" && i + 1 < args.count { _ = await store.addFromMessage(args[i + 1]) }
        // Entries as an older version would have saved them, for the clean-up screen.
        for i in args.indices where args[i] == "-old-sms" && i + 1 < args.count {
            var e = RuleParser.parse(args[i + 1]); e.source = "sms"
            if let c = args.firstIndex(of: "-old-category"), c + 1 < args.count { e.category = args[c + 1]; e.question = "" }
            store.add(e)
        }
        showCleanup = args.contains("-cleanup")
        showSort = args.contains("-sort")
        if args.contains("-edit-merged") { editing = store.entries.first { $0.also != nil } }
        if let i = args.firstIndex(of: "-prefill"), i + 1 < args.count { input = args[i + 1] }
    }
    #endif

    private func enqueue(_ split: PendingSplit) {
        if splitting == nil { splitting = split } else { splitQueue.append(split) }
    }

    /// Long-press actions on a row (its own function so the list type-checks quickly).
    @ViewBuilder private func rowMenu(_ e: Entry) -> some View {
        Button { editing = e } label: { Label("Edit", systemImage: "pencil") }
        Button { animate { selection = [e.id]; editMode = .active } } label: {
            Label("Select", systemImage: "checkmark.circle")
        }
        Menu {
            ForEach(RuleParser.groups, id: \.name) { group in
                Section(group.name) {
                    ForEach(group.categories, id: \.self) { name in
                        // setCategory keeps a refund's "which purchase?" question.
                        Button { animate { store.setCategory(e.id, to: name) } } label: { Label(name, systemImage: RuleParser.symbol(for: name)) }
                    }
                }
            }
        } label: { Label("Category", systemImage: "tag") }
        if e.kind == .expense {
            Button { enqueue(PendingSplit(request: SplitRequest(), target: e)) } label: {
                Label("Split…", systemImage: "person.2")
            }
        }
        // This phone only, cleared after 2 minutes: bank texts shouldn't sync to other devices' clipboards.
        Button {
            UIPasteboard.general.setItems([[UTType.plainText.identifier: e.raw]],
                                          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        } label: { Label("Copy Text", systemImage: "doc.on.doc") }
        Button(role: .destructive) { delete([e.id]) } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    /// Payments that name no shop, waiting for you to say what they were. Gone once they're sorted.
    private var sortRow: some View {
        Button { showSort = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "questionmark.folder").font(.title3).foregroundStyle(accent).accessibilityHidden(true)
                Text("Sort \(toSort.count) \(toSort.count == 1 ? "payment" : "payments")").font(.headline)
                Spacer()
                Text(money(toSort.total, code: toSort.currency)).font(.subheadline.monospacedDigit()).foregroundStyle(subtle)
                    .contentTransition(.numericText())
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(subtle).accessibilityHidden(true)
            }
            .frame(minHeight: 32)
            .accessibilityElement(children: .combine)
        }
        .tint(.primary)
        .selectionDisabled()
    }

    /// Segmented when it fits; a menu at the largest text sizes, where three segments would cut off.
    @ViewBuilder private var filterPicker: some View {
        let picker = Picker("Show", selection: $filter.animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy)) {
            Text("All").tag(Filter.all)
            Text("Needs input (\(store.needsInputCount))").tag(Filter.needsInput)
            if store.activeTrip != nil { Text("Trip").tag(Filter.trip) }
        }
        if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
    }

    private var moreMenu: some View {
        Menu {
            Button { showHelp = true } label: { Label("What Can I Type?", systemImage: "questionmark.circle") }
            Button { showSMS = true } label: { Label("Read Bank SMS…", systemImage: "message.badge") }
            Button { animate { editMode = .active } } label: { Label("Select Entries", systemImage: "checkmark.circle") }
            Button { showCleanup = true } label: { Label("Clean Up Past Messages…", systemImage: "checklist") }
            if store.activeTrip == nil {
                Button { tripName = ""; askTripName = true } label: { Label("Start a Trip…", systemImage: "suitcase") }
            } else {
                Button(action: endTrip) { Label("End Trip", systemImage: "suitcase.fill") }
            }
            ShareLink(item: CSVExport(entries: store.entries), preview: SharePreview("ledger.csv")) {
                Label("Export CSV", systemImage: "square.and.arrow.up")
            }
            Button { pickerMode = .csv; showPicker = true } label: { Label("Import CSV", systemImage: "square.and.arrow.down") }
            Button { pickerMode = .folder; showPicker = true } label: {
                Label(store.backupFolderName.map { "Backup folder: \($0)" } ?? "Choose backup folder",
                      systemImage: store.backupProblem == nil ? "externaldrive" : "exclamationmark.triangle")
                if let problem = store.backupProblem { Text(problem) }
            }
            if store.backupFolderName != nil {
                Button(role: .destructive) { store.stopBackup() } label: { Label("Stop Backing Up", systemImage: "externaldrive.badge.xmark") }
            }
            currencyPicker
        } label: { Image(systemName: "ellipsis.circle") }
    }

    private var currencyPicker: some View {
        let codes: [String] = Currency.common.contains(store.currency) ? Currency.common : [store.currency] + Currency.common
        return Picker(selection: Binding(get: { store.currency }, set: { store.currency = $0 })) {
            ForEach(codes, id: \.self) { code in Text("\(Currency(code: code).symbol)  \(code)").tag(code) }
        } label: {
            Label("Currency: \(store.currency)", systemImage: "banknote")
            Text("For new entries. Saved amounts keep their currency.")
        }
        .pickerStyle(.menu)
    }

    /// The app's one custom glass surface: a floating input bar with the view's single prominent action.
    private var inputBar: some View {
        let chips = notice != nil ? noticeChips : (inputFocused && !input.isEmpty ? suggestion.chips : [])
        let label = notice ?? (input.isEmpty ? nil : suggestion.didYouMean)
        return GlassEffectContainer(spacing: 8) {
          VStack(alignment: .leading, spacing: 8) {
            if let toast {
                HStack(spacing: 12) {
                    Text(toast.text).font(.footnote.weight(.medium))
                    if toast.undo {
                        Button("Undo") { animate { store.undoDelete(); self.toast = nil } }.bold()
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .glassEffect(.regular.tint(Color(.systemBackground).opacity(0.7)), in: .capsule)
                .transition(.opacity)
            }
            if let label {
                HStack(spacing: 6) {
                    Text(label).font(.footnote.weight(.medium))
                    if notice != nil {
                        Button { animate { notice = nil; noticeChips = [] } } label: { Image(systemName: "xmark").font(.footnote.bold()) }
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("Dismiss")
                    }
                }
                .padding(.leading, 12).padding(.trailing, notice == nil ? 12 : 0).padding(.vertical, notice == nil ? 6 : 0)
                .glassEffect(.regular.tint(Color(.systemBackground).opacity(0.7)), in: .capsule) // readable over busy rows
                .transition(.opacity)
                .onAppear { if let notice { AccessibilityNotification.Announcement(notice).post() } }
            }
            if !chips.isEmpty { // tap to fill the box; you still send it yourself
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chips, id: \.self) { chip in
                            Button { input = chip; notice = nil; inputFocused = true } label: { Text(chip).frame(minHeight: 30) }
                                .buttonStyle(.glass) // about 44pt tall with the glass padding
                        }
                    }
                }
                .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: 8) {
                HStack(alignment: .bottom, spacing: 4) {
                    TextField("New entry", text: $input, prompt: Text("e.g. 1500 spent on snacks").foregroundStyle(subtle), axis: .vertical)
                        .lineLimit(1...6)
                        .focused($inputFocused)
                        .padding(.vertical, 12)
                    Menu {
                        if VNDocumentCameraViewController.isSupported {
                            Button { showScanner = true } label: { Label("Scan Receipt", systemImage: "doc.viewfinder") }
                        }
                        Button { showPhotos = true } label: { Label("Choose Photo or Screenshot", systemImage: "photo") }
                    } label: {
                        Image(systemName: "doc.viewfinder").font(.title3).foregroundStyle(subtle)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Scan receipt")
                }
                .padding(.leading, 16).padding(.trailing, 4)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                Button(action: add) { // always ready: progress shows in the list, not here
                    Image(systemName: justAdded ? "checkmark" : "arrow.up").font(.body.bold())
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .symbolEffect(.bounce.up, value: added)
                }
                .task(id: added) { // the button stays usable; only its icon confirms the entry went in
                    guard added > 0 else { return }
                    justAdded = true
                    try? await Task.sleep(for: .seconds(1.2))
                    justAdded = false
                }
                .buttonStyle(.glassProminent)
                .tint(accent)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Add entry")
            }
          }
          .padding(.horizontal).padding(.bottom, 8)
          .animation(.snappy, value: chips)
        }
    }

    /// Replaces the input bar while selecting. Deleting always asks first.
    private var deleteBar: some View {
        Button(role: .destructive) { confirmDelete = true } label: {
            Text(selection.isEmpty ? "Select entries to delete"
                 : "Delete \(selection.count) \(selection.count == 1 ? "Entry" : "Entries")")
                .bold().frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .tint(dangerColor) // white on system red is 3.7:1
        .controlSize(.large)
        .disabled(selection.isEmpty)
        .padding(.horizontal).padding(.bottom, 8)
        .confirmationDialog("Delete \(selection.count) \(selection.count == 1 ? "entry" : "entries")?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let ids = Array(selection)
                animate { selection = []; editMode = .inactive }
                delete(ids)
            }
        } message: { Text("You can undo for a few seconds.") }
    }

    /// Reads the receipt on-device and puts a sentence in the box for you to check, then tap ↑.
    private func readReceipt(_ images: [CGImage]) {
        guard !images.isEmpty else { return }
        let placeholder = QueuedLine(text: "Scanned receipt")
        animate { scanning = placeholder }
        Task {
            let sentence = await ReceiptText.sentence(from: images)
            animate { scanning = nil }
            if let sentence {
                input = sentence; inputFocused = true
            } else {
                notice = "Couldn't find a total on that receipt. Type it instead, like “540 dominos”."
                noticeChips = []
            }
        }
    }

    /// Sends right away: each line shows as a "Reading…" row while it's understood, and you can keep typing.
    private func add() {
        let lines = input.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        input = ""
        animate { queue += lines.map { QueuedLine(text: $0) } }
        processQueue()
    }

    /// Works through the queue one line at a time, in order, so a later "split" sees the earlier expense.
    private func processQueue() {
        guard !working else { return }
        working = true
        Task {
            while let next = queue.first {
                let entry = await handle(next.text)
                animate { // the "Reading…" row turns into the real entry in one motion
                    queue.removeAll { $0.id == next.id }
                    if let entry { store.add(entry) }
                }
                if let entry {
                    if entry.needsInput { flagged += 1 } else { added += 1 }
                    let what = [entry.amount.map { money($0, code: entry.currency) } ?? "", entry.category]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    show(entry.needsInput ? "Added \(what). \(entry.question)" : "Added \(what)")
                }
            }
            working = false
        }
    }

    /// One line: a command (trip, delete, split) or a new entry to add, which it returns.
    private func handle(_ line: String) async -> Entry? {
        switch TripCommand.parse(line) {
        case .start(let name)?: startTrip(name); return nil
        case .end?: endTrip(); return nil
        case nil: break
        }
        // "delete all test entries" only selects; you confirm with the Delete button.
        if let request = DeleteCommand.parse(line) {
            let ids = DeleteCommand.matches(request, in: store.entries)
            if request.unsupported {
                notice = "Deleting “all except …” isn't supported. Tap Select Entries in the … menu and pick them."
                noticeChips = []
            } else if ids.isEmpty {
                notice = "No entries match “\(line)”. Try one of these:"
                noticeChips = Suggest.fixes(forFailed: line, entries: store.entries)
            } else {
                animate { filter = .all; search = ""; selection = Set(ids); editMode = .active }
            }
            return nil
        }
        guard let request = Split.parse(line) else {
            var entry = await SmartParser.parse(line)
            // A typed refund ("amazon refunded 499") waits for you to pick its purchase, like an SMS one.
            if Refund.isRefund(entry), !store.prepareRefund(&entry) {
                notice = "That refund was already taken off its purchase."; noticeChips = []
                return nil
            }
            return entry
        }
        // A split line edits an earlier expense, or adds the bill first when it names a new amount.
        if let target = Split.target(for: request, in: store.entries) {
            if ProcessInfo.processInfo.arguments.contains("-auto-split") { // CI screenshot of the result
                animate { store.applySplit(request, to: target) }
            } else {
                enqueue(PendingSplit(request: request, target: target))
            }
        } else if request.amount != nil {
            var bill = await SmartParser.parse(line)
            bill.kind = .expense; bill.person = ""
            if bill.category == "Loan" { bill.category = "Other" }
            bill.question = bill.missingInfo()
            // Saved only if you tap Split (applySplit adds it); Cancel leaves no stray entry.
            enqueue(PendingSplit(request: request, target: bill))
        } else {
            notice = "There's no expense to split yet. Try one of these:"
            noticeChips = Suggest.fixes(forFailed: line, entries: store.entries)
        }
        return nil
    }
}

struct QueuedLine: Identifiable {
    let id = UUID()
    let text: String
}

/// Placeholder row while a line (or a scanned receipt) is being understood.
struct ReadingRow: View {
    let text: String
    @ScaledMetric(relativeTo: .title3) private var icon = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ProgressView()
                .frame(width: icon, height: icon)
                .background(.fill.tertiary, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text("Reading…").font(.headline).foregroundStyle(subtle)
                    .phaseAnimator(reduceMotion ? [1.0] : [0.45, 1.0]) { view, opacity in view.opacity(opacity) }
                    animation: { _ in .easeInOut(duration: 0.8) }
                Text(text).font(.caption).foregroundStyle(subtle).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Reading \(text)")
    }
}

struct PendingSplit: Identifiable {
    let id = UUID()
    var request: SplitRequest
    var target: Entry
}

/// "DECEMBER 2026 … Spent ₹62,410" above a month's first group, then "21 – 31 Dec" above each.
struct PeriodHeader: View {
    let month: Periods.Month
    let part: Periods.Part
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if part.id == month.parts.first?.id {
                let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
                line {
                    Text(month.start.formatted(.dateTime.month(.wide).year().locale(english))).textCase(.uppercase)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Text("Spent \(money(month.spent))").monospacedDigit().contentTransition(.numericText())
                        .accessibilityLabel("Spent \(spoken(month.spent))")
                }
                .font(.headline).foregroundStyle(.primary)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            Text("\(part.from) – \(part.to) \(month.start.formatted(.dateTime.month(.abbreviated).locale(english)))")
                .font(.subheadline).foregroundStyle(subtle)
                .accessibilityLabel("\(part.from) to \(part.to) \(month.start.formatted(.dateTime.month(.wide).locale(english)))")
                .accessibilityAddTraits(.isHeader)
        }
        .textCase(nil)
    }
}

struct EntryRow: View {
    let entry: Entry
    @ScaledMetric(relativeTo: .title3) private var icon = 40
    @Environment(\.dynamicTypeSize) private var typeSize

    /// For SMS: who it was with ("To Blinkit", "To a/c ••1725", "••416 → ••2416"), not the bank's opening words.
    private var text: String {
        guard entry.source == "sms" else { return entry.displayText }
        if let route = Transfer.route(entry) { return "Moved \(route)" }
        let toOrFrom = entry.kind.isIn ? "From" : "To"
        if let name = entry.texts.lazy.compactMap({ Shop.payee($0) }).first { return "\(toOrFrom) \(name)" }
        return Account.named(in: entry.raw).other.map { "\(toOrFrom) a/c ••\($0)" } ?? entry.displayText
    }

    /// What the details line shows, and what VoiceOver says instead of the emoji.
    private var details: [(shown: String, spoken: String)] {
        [(entry.source == "sms" ? "📩 SMS" : "", "from SMS"),
         (entry.kind == .transfer ? "" : entry.category, entry.category), (entry.method, entry.method),
         (entry.trip.map { "🧳 \($0)" } ?? "", entry.trip.map { "trip \($0)" } ?? ""),
         (entry.date.formatted(.dateTime.day().month().year().locale(english)), entry.date.formatted(date: .long, time: .omitted))]
            .filter { !$0.shown.isEmpty }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
        Image(systemName: entry.kind == .transfer ? "arrow.left.arrow.right" : RuleParser.symbol(for: entry.category)) // the category's name is in the text below
            .font(.title3)
            .frame(width: icon, height: icon)
            .background(.fill.tertiary, in: .rect(cornerRadius: 10))
            .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
            // Side by side normally; stacked at the largest text sizes so neither part is cut off.
            let header = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
            header {
                Text(entry.kind.label + (entry.person.isEmpty ? "" : " · \(entry.person)")).font(.headline)
                if !typeSize.isAccessibilitySize { Spacer() }
                // "+" marks money in; system green text on white is ~2.2:1, below the 3:1 bold minimum.
                Text((entry.kind.isIn ? "+" : "") + (entry.amount.map { money($0, code: entry.currency) } ?? "?"))
                    .font(.headline.monospacedDigit())
                    .contentTransition(.numericText()) // e.g. ₹1,200 rolls down to ₹300 after a split
                    .accessibilityLabel((entry.kind.isIn ? "received " : "") + spoken(entry.amount, code: entry.currency))
            }
            Text(details.map { $0.shown }.joined(separator: " · "))
                .font(.caption).foregroundStyle(subtle)
                .accessibilityLabel(details.map { $0.spoken }.joined(separator: ", "))
            Text(tagged(text)).font(.caption).foregroundStyle(subtle).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            if entry.also != nil, entry.kind != .transfer {
                Text("\(entry.texts.count) messages, counted once").font(.caption).foregroundStyle(subtle)
            }
            if let total = entry.splitTotal {
                Text("Your share of \(money(total, code: entry.currency))").font(.caption).foregroundStyle(subtle)
            }
            if let back = entry.refunded, back > 0 {
                Text("↩︎ \(money(back, code: entry.currency)) refunded of \(money(back + (entry.amount ?? 0), code: entry.currency))")
                    .font(.caption).foregroundStyle(subtle)
                    .accessibilityLabel("\(spoken(back, code: entry.currency)) refunded")
            }
            if entry.needsInput {
                Label { Text(entry.question) } icon: {
                    Image(systemName: "questionmark.circle.fill").foregroundStyle(warningColor)
                }.font(.caption.weight(.medium))
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityLabel("Needs input: \(entry.question)")
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] } // separator starts under the text on every row
        }
        .accessibilityElement(children: .combine) // one stop per entry, in lists and sheets alike
    }
}

struct StatementView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var month = Date()
    @State private var forward = true
    @State private var sharing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Worked out when the month or the entries change, not on every redraw.
    @State private var summary = Statement.Summary()
    private let openNeedsInput: () -> Void

    init(openNeedsInput: @escaping () -> Void = {}) { self.openNeedsInput = openNeedsInput }

    private var isThisMonth: Bool { Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month) }

    var body: some View {
        NavigationStack {
            List {
                StatementSections(s: summary, openNeedsInput: { dismiss(); openNeedsInput() })
            }
            .task(id: "\(month.timeIntervalSince1970)-\(store.version)") {
                let fresh = Statement.summary(for: month, entries: store.entries)
                withAnimation(motion()) { summary = fresh } // the totals roll to their new values
            }
            .id(month) // a new month pushes in from the side you tapped
            .transition(reduceMotion ? .opacity : .push(from: forward ? .trailing : .leading))
            .sensoryFeedback(.selection, trigger: month)
            .navigationTitle(month.formatted(.dateTime.month(.wide).year().locale(english)))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $sharing) { ShareStatementSheet(month: month).presentationDetents([.medium, .large]) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { sharing = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } // on the right, as on every sheet
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { shift(-1) } label: { Label("Previous month", systemImage: "chevron.left") }
                    Spacer()
                    Button { shift(1) } label: { Label("Next month", systemImage: "chevron.right") }
                        .disabled(isThisMonth) // months that haven't happened are empty
                }
            }
        }
    }

    private func shift(_ by: Int) {
        forward = by > 0
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy) {
            month = Calendar.current.date(byAdding: .month, value: by, to: month) ?? month
        }
    }
}

struct CSVExport: Transferable {
    let entries: [Entry]
    var name = "ledger.csv"
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { item in
            let url = FileManager.default.temporaryDirectory.appending(path: item.name)
            try CSV.encode(item.entries).write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}
