import Foundation

/// Remembers which label each element of an app got, so it gets the same label next time.
///
/// Each app has its own table from label to element key, so it holds at most one entry per label.
/// When every label is taken, a new element gets the label whose element was seen longest ago.
/// Each entry also holds when its label was last used, which the overlay shows (see LabelUsage).
/// Tables are kept in memory and saved to Application Support/Quickie/labels/<bundle id>.json.
@MainActor
final class LabelStore {
    private struct Entry: Codable {
        var key: String
        var lastSeen: Date
        /// When the label was last selected for this key; nil if never. Optional, so tables saved
        /// before it was kept still read.
        var lastUsed: Date?
    }

    private let directory: URL?
    private let saveQueue = DispatchQueue(label: "quickie.labels", qos: .utility)
    /// Label to entry, per app.
    private var tables: [String: [String: Entry]] = [:]

    /// `directory` holds the tables; nil keeps them in memory only.
    init(directory: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Quickie/labels", isDirectory: true)) {
        self.directory = directory
    }

    /// Returns a label for each key, in order. Keys must be unique. Keys past the capacity get nil.
    /// Labels saved with letters no longer in `alphabet` are dropped. Labels in `excluding`, taken by
    /// another table, are not given. With `fromEnd`, new keys get labels from the end of the alphabet,
    /// leaving its home-row labels to other tables.
    func labels(
        for keys: [String], app: String, alphabet: LabelAlphabet = .current, excluding: Set<String> = [],
        fromEnd: Bool = false
    ) -> [String?] {
        var table = table(for: app).filter { alphabet.isValid($0.key) }
        var labelByKey: [String: String] = [:]
        for (label, entry) in table {
            labelByKey[entry.key] = label
        }

        var result = [String?](repeating: nil, count: keys.count)
        var used = excluding
        for (index, key) in keys.enumerated() {
            if let label = labelByKey[key], used.insert(label).inserted {
                result[index] = label
            }
        }

        // Unassigned labels first, in alphabet order so new apps get home-row labels,
        // then labels of elements not on screen now, least recently seen first.
        let unassigned = (fromEnd ? alphabet.labels.reversed() : alphabet.labels)
            .filter { !used.contains($0) && table[$0] == nil }
        let reusable = table
            .filter { !used.contains($0.key) }
            .sorted { $0.value.lastSeen < $1.value.lastSeen }
            .map(\.key)
        var pool = (unassigned + reusable).makeIterator()
        for index in result.indices where result[index] == nil {
            guard let label = pool.next() else { break }
            result[index] = label
        }

        let now = Date()
        for (index, key) in keys.enumerated() {
            guard let label = result[index] else { continue }
            // A label given to another element starts unused.
            let lastUsed = table[label].flatMap { $0.key == key ? $0.lastUsed : nil }
            table[label] = Entry(key: key, lastSeen: now, lastUsed: lastUsed)
        }
        tables[app] = table
        save(table, app: app)
        return result
    }

    /// Records that `label` was selected in `app`.
    func markUsed(_ label: String, app: String, at date: Date = Date()) {
        var table = table(for: app)
        guard table[label] != nil else { return }
        table[label]?.lastUsed = date
        tables[app] = table
        save(table, app: app)
    }

    /// How recently `label` was used in `app`, as of `now`.
    func usage(of label: String, app: String, now: Date = Date()) -> LabelUsage {
        LabelUsage(lastUsed: table(for: app)[label]?.lastUsed, now: now)
    }

    private func table(for app: String) -> [String: Entry] {
        if let table = tables[app] { return table }
        var table: [String: Entry] = [:]
        if let url = fileURL(for: app), let data = try? Data(contentsOf: url) {
            do {
                table = try JSONDecoder().decode([String: Entry].self, from: data)
            } catch {
                Log.app.error("unreadable label table \(url.path, privacy: .public): \(error)")
            }
        }
        tables[app] = table
        return table
    }

    private func save(_ table: [String: Entry], app: String) {
        guard let url = fileURL(for: app) else { return }
        saveQueue.async {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                // Written next to the table and renamed over it, so a reader never sees half a file.
                // Unlike .atomic, this needs no access to the system's item replacement folder.
                let temporary = url.appendingPathExtension("tmp")
                try encoder.encode(table).write(to: temporary)
                guard rename(temporary.path, url.path) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            } catch {
                Log.app.error("could not save label table \(url.path, privacy: .public): \(error)")
            }
        }
    }

    private func fileURL(for app: String) -> URL? {
        let name = app.replacingOccurrences(of: "/", with: "_")
        return directory?.appendingPathComponent("\(name).json")
    }
}

/// How recently a label was used, most recent first. The overlay shows the recently used labels
/// first, and draws labels fainter the longer ago they were used.
enum LabelUsage: Int, Comparable {
    /// Used within the last week.
    case recent
    /// Used, but not within the last week.
    case stale
    case never

    static func < (a: LabelUsage, b: LabelUsage) -> Bool { a.rawValue < b.rawValue }

    static let staleAfter: TimeInterval = 7 * 24 * 60 * 60

    init(lastUsed: Date?, now: Date) {
        guard let lastUsed else {
            self = .never
            return
        }
        self = now.timeIntervalSince(lastUsed) > Self.staleAfter ? .stale : .recent
    }
}
