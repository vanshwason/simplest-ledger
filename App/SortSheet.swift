import SwiftUI
import LedgerCore

/// Payments that name no shop, by account: tap one, say what it was for, and every payment to that account is filed.
/// Motion only answers a tap: the amount left rolls down, the bar fills, a tick draws, and the finished row folds away.
struct SortSheet: View {
    private struct Filed { let category: String, before: [Entry], token = UUID() }

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var groups: [Sorting.Group] = []
    @State private var start: Decimal = 0
    @State private var open: UUID?
    @State private var filed: [UUID: Filed] = [:]
    @State private var choosing: Sorting.Group?
    @State private var picks = 0
    @State private var loaded = false

    private var left: Decimal { groups.filter { filed[$0.id] == nil }.reduce(0) { $0 + $1.total } }
    private var code: String? { groups.first?.currency }

    var body: some View {
        NavigationStack {
            List {
                if start > 0 { Section { progress }.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 16, trailing: 16)) }
                if !groups.isEmpty {
                    Section { ForEach(groups) { row($0) } } footer: { Text("Your pick covers every payment to that account, and the next one is filed by itself. Anything you skip stays as it is.") }
                } else if loaded {
                    ContentUnavailableView("All sorted", systemImage: "checkmark.circle", description: Text("The next payment to an account you sorted is filed by itself."))
                        .listRowBackground(Color.clear).transition(.opacity)
                }
            }
            .navigationTitle("Sort")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.bold().tint(accent) } }
            .sensoryFeedback(.success, trigger: picks)
            .sheet(item: $choosing) { group in
                CategoryPickSheet(title: name(group)) { file(group, as: $0) }
            }
        }
        .onAppear {
            guard !loaded else { return }
            groups = Sorting.groups(in: store.entries)
            start = left; loaded = true
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-sort-open") { open = groups.first?.id } // CI screenshot
            #endif
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Still to sort").font(.subheadline).foregroundStyle(subtle)
            Text(money(left, code: code)).font(.system(.largeTitle, weight: .bold)).monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
            ProgressView(value: NSDecimalNumber(decimal: (start - left) / start).doubleValue).tint(accent).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ group: Sorting.Group) -> String { group.account.map { "a/c ••\($0)" } ?? "Bank transfer" }

    @ViewBuilder private func row(_ group: Sorting.Group) -> some View {
        if let done = filed[group.id] {
            HStack(spacing: 12) {
                Image(systemName: "checkmark").font(.title3.weight(.semibold)).foregroundStyle(accent).frame(width: 28)
                    .transition(reduceMotion ? .opacity : AnyTransition(.symbolEffect(.drawOn)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(done.category).font(.headline)
                    Text("\(name(group)) · remembered").font(.caption).foregroundStyle(subtle)
                }
                Spacer()
                Button("Undo") { undo(group) }.buttonStyle(.bordered).tint(.primary)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Button { withAnimation(motion()) { open = open == group.id ? nil : group.id } } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name(group)).font(.headline)
                            Text(group.hint).font(.caption).foregroundStyle(subtle)
                        }
                        Spacer()
                        Text(money(group.total, code: group.currency)).font(.headline.monospacedDigit())
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(subtle)
                            .rotationEffect(.degrees(open == group.id ? 180 : 0)).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(open == group.id ? "Closes the choices" : "Shows what it could be")
                if open == group.id {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                        ForEach(group.suggestions, id: \.self) { category in
                            Button { file(group, as: category) } label: {
                                Label(category, systemImage: RuleParser.symbol(for: category)).choice()
                            }
                        }
                        Button { choosing = group } label: { Text("All Categories…").choice() }
                    }
                    .buttonStyle(.bordered).tint(.secondary)
                    .font(.subheadline.weight(.medium))
                    .transition(.opacity)
                }
            }
        }
    }

    private func file(_ group: Sorting.Group, as category: String) {
        let done = Filed(category: category, before: store.sort(group.entries.map(\.id), as: category))
        withAnimation(motion()) { filed[group.id] = done; open = nil }
        picks += 1
        Task {
            try? await Task.sleep(for: .seconds(4)) // long enough to reach Undo
            guard filed[group.id]?.token == done.token else { return }
            withAnimation(motion()) { groups.removeAll { $0.id == group.id } }
        }
    }

    private func undo(_ group: Sorting.Group) {
        guard let done = filed[group.id] else { return }
        store.putBack(done.before)
        withAnimation(motion()) { filed[group.id] = nil }
    }
}

private extension View {
    /// A choice in the grid: same size, one line, full-strength text (the grey tint alone looks switched off).
    func choice() -> some View {
        lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(Color.primary).frame(maxWidth: .infinity, minHeight: 32)
    }
}

/// Every category, for when none of the suggestions fit.
private struct CategoryPickSheet: View {
    let title: String
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView { CategoryGrid(selection: Binding(get: { "" }, set: { pick($0); dismiss() })).padding(.horizontal) }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
