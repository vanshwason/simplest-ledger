import Foundation
import LedgerCore

/// The developer's own test build writes down what each message became and what you then changed, so the reading can be
/// improved. It stays in the app's private folder for 30 days and is only read over a cable.
/// Released builds are compiled without COLLECTOR: there is no log in them, and no setting to turn one on.
@MainActor func collect(_ event: String, _ fields: @autoclosure () -> [String: String]) {
    #if COLLECTOR
    Collector.write(event, fields())
    #endif
}

@MainActor func startCollecting() {
    #if COLLECTOR
    Collector.trim()
    let info = Bundle.main.infoDictionary
    Collector.write("opened", ["version": info?["CFBundleShortVersionString"] as? String ?? "",
                               "picks": "\(Store.shared.entries.filter { $0.picked == true }.count)", "entries": "\(Store.shared.entries.count)"])
    #endif
}

#if COLLECTOR
@MainActor private enum Collector {
    // Over 15 letters on purpose: Swift hides shorter text inside the code, and CI looks for this name in the built app.
    static let file = URL.applicationSupportDirectory.appending(path: "collector-test-build-log.jsonl")

    static func write(_ event: String, _ fields: [String: String]) {
        var line = fields.filter { !$0.value.isEmpty }
        line["event"] = event
        line["at"] = Date().ISO8601Format()
        guard var data = try? JSONEncoder().encode(line) else { return }
        data.append(0x0A)
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else { try? data.write(to: file) }
    }

    /// Drops lines older than 30 days.
    static func trim() {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        let oldest = Date().addingTimeInterval(-30 * 86_400)
        let kept = text.split(separator: "\n").filter { line in
            guard let at = (try? JSONDecoder().decode([String: String].self, from: Data(line.utf8)))?["at"],
                  let date = try? Date(at, strategy: .iso8601) else { return false }
            return date > oldest
        }
        try? Data((kept.joined(separator: "\n") + (kept.isEmpty ? "" : "\n")).utf8).write(to: file, options: .atomic)
    }
}
#endif
