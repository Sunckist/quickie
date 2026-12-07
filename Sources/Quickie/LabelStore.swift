import Foundation

/// Remembers which label each element of an app got, so it gets the same label next time.
///
/// Each app has its own table from label to element key, so it holds at most one entry per label.
/// When every label is taken, a new element gets the label whose element was seen longest ago.
/// Tables are kept in memory and saved to Application Support/Quickie/labels/<bundle id>.json.
@MainActor
final class LabelStore {
    private struct Entry: Codable {
        var key: String
        var lastSeen: Date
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
    /// Labels saved with letters no longer in `alphabet` are dropped.
    func labels(for keys: [String], app: String, alphabet: LabelAlphabet = .current) -> [String?] {
        var table = table(for: app).filter { alphabet.isValid($0.key) }
        var labelByKey: [String: String] = [:]
        for (label, entry) in table {
            labelByKey[entry.key] = label
        }

        var result = [String?](repeating: nil, count: keys.count)
        var used = Set<String>()
        for (index, key) in keys.enumerated() {
            if let label = labelByKey[key], used.insert(label).inserted {
                result[index] = label
            }
        }

        // Unassigned labels first, in alphabet order so new apps get home-row labels,
        // then labels of elements not on screen now, least recently seen first.
        let unassigned = alphabet.labels.filter { !used.contains($0) && table[$0] == nil }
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
            table[label] = Entry(key: key, lastSeen: now)
        }
        tables[app] = table
        save(table, app: app)
        return result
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
