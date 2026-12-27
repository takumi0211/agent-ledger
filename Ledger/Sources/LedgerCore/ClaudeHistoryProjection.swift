import Foundation
import ArchiveReader

public struct ClaudeSavedStats: Codable, Sendable, Equatable {
    public struct Model: Codable, Sendable, Equatable {
        public let inputTokens: Int64
        public let outputTokens: Int64
        public let cacheReadInputTokens: Int64
        public let cacheCreationInputTokens: Int64
        var valid: Bool { [inputTokens, outputTokens, cacheReadInputTokens, cacheCreationInputTokens].allSatisfy { $0 >= 0 } }
    }
    struct Activity: Codable, Sendable, Equatable {
        let date: String
        let messageCount: Int
    }
    public let firstSessionDate: String?
    public let lastComputedDate: String
    public let modelUsage: [String: Model]
    let dailyActivity: [Activity]?
    public var firstDate: String? {
        firstSessionDate.flatMap { value in
            let day = String(value.prefix(10))
            return day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil ? day : nil
        }
    }
    public var monthlyMessageCounts: [String: Int]? {
        guard let firstDate, let dailyActivity else { return nil }
        var uniqueDays = Set<String>()
        var counts: [String: Int] = [:]
        for row in dailyActivity where row.date >= firstDate && row.date <= lastComputedDate {
            guard row.date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
                  uniqueDays.insert(row.date).inserted,
                  (0...1_000_000_000).contains(row.messageCount) else { return nil }
            if row.messageCount > 0 {
                counts[String(row.date.prefix(7)), default: 0] += row.messageCount
            }
        }
        return counts.isEmpty ? nil : counts
    }
    public var valid: Bool {
        lastComputedDate.count == 10 && !modelUsage.isEmpty && modelUsage.values.allSatisfy(\.valid)
    }
    public func canAdd(to report: ProviderReport) -> Bool {
        guard valid, let firstDay = report.daily?.compactMap(\.date).min() else { return false }
        return lastComputedDate < firstDay
    }
}

/// Retains only Claude usage records, including subagents. Source cleanup must not erase All.
/// Saved stats are kept separately: their aggregate counts are never presented as dated requests.
public struct ClaudeHistoryProjection: Sendable {
    public let source: URL
    public let destination: URL
    private struct Stamp: Codable, Equatable { let size: Int64; let modified: Double }
    public init(source: URL, destination: URL) { self.source = source; self.destination = destination }
    public func prepare() throws -> ClaudeSavedStats? {
        let fm = FileManager.default, root = source.appendingPathComponent("projects")
        let projects = destination.appendingPathComponent("projects")
        try fm.createDirectory(at: projects, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let manifestURL = destination.appendingPathComponent("manifest-v1.json")
        var manifest = (try? Data(contentsOf: manifestURL)).flatMap { try? JSONDecoder().decode([String: Stamp].self, from: $0) } ?? [:]
        let previous = manifest
        if let files = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let file as URL in files where file.pathExtension == "jsonl" {
                try Task.checkCancellation()
                let logicalFile = file.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(file.lastPathComponent)
                let logicalRoot = root.resolvingSymlinksInPath()
                let relative = String(logicalFile.path.dropFirst(logicalRoot.path.count + 1))
                let target = projects.appendingPathComponent(relative)
                let attrs = try fm.attributesOfItem(atPath: file.path)
                let stamp = Stamp(size: (attrs[.size] as? NSNumber)?.int64Value ?? -1, modified: (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1)
                if manifest[relative] == stamp, fm.fileExists(atPath: target.path) { continue }
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try project(file, to: target)
                manifest[relative] = stamp
            }
        }
        if previous != manifest || !fm.fileExists(atPath: manifestURL.path) { try Self.write(try JSONEncoder().encode(manifest), to: manifestURL) }
        // Keep an accepted older summary if Claude later overwrites its stats cache.
        let savedURL = destination.appendingPathComponent("saved-stats.json")
        var saved = (try? Data(contentsOf: savedURL)).flatMap { try? JSONDecoder().decode(ClaudeSavedStats.self, from: $0) }
        let incoming = (try? Data(contentsOf: source.appendingPathComponent("stats-cache.json"))).flatMap { try? JSONDecoder().decode(ClaudeSavedStats.self, from: $0) }
        if let incoming, incoming.valid, saved == nil || (
            saved?.monthlyMessageCounts == nil && incoming.monthlyMessageCounts != nil &&
            saved?.firstSessionDate == incoming.firstSessionDate &&
            saved?.lastComputedDate == incoming.lastComputedDate && saved?.modelUsage == incoming.modelUsage
        ) {
            saved = incoming; try Self.write(try JSONEncoder().encode(incoming), to: savedURL)
        }
        return saved
    }
    public func pricingHome(for stats: ClaudeSavedStats, now: Date = Date()) throws -> URL {
        let home = destination.appendingPathComponent("summary-pricing-input")
        let directory = home.appendingPathComponent("projects/saved-summary")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let timestamp = ISO8601DateFormatter().string(from: now)
        var lines = Data()
        for (index, pair) in stats.modelUsage.sorted(by: { $0.key < $1.key }).enumerated() {
            let (model, count) = pair
            // Internal pricing input, not reconstructed requests or historical daily usage.
            // Current API list prices; the source summary has no cache-lifetime/date breakdown.
            let row: [String: Any] = ["type": "assistant", "timestamp": timestamp,
                "sessionId": "ledger-saved-stats-\(stats.lastComputedDate)", "requestId": "saved-stats-\(index)",
                "message": ["id": "saved-stats-\(index)", "model": model, "stop_reason": "end_turn", "usage": [
                    "input_tokens": count.inputTokens, "output_tokens": count.outputTokens,
                    "cache_read_input_tokens": count.cacheReadInputTokens, "cache_creation_input_tokens": count.cacheCreationInputTokens]]]
            lines.append(try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])); lines.append(10)
        }
        try Self.write(lines, to: directory.appendingPathComponent("pricing-input.jsonl"))
        return home
    }
    private func project(_ input: URL, to target: URL) throws {
        guard let reader = ledger_plain_open(input.path) else { throw LedgerError.archiveUnreadable }
        defer { ledger_archive_close(reader) }
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".usage-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: temporary) }
        let handle = try FileHandle(forWritingTo: temporary); defer { try? handle.close() }
        var pointer: UnsafePointer<UInt8>?, buffer = Data()
        while true {
            try Task.checkCancellation()
            let count = ledger_archive_next(reader, &pointer)
            guard count >= 0 else { throw LedgerError.archiveUnreadable }; if count == 0 { break }
            let row = try autoreleasepool { () throws -> Data? in
                let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: pointer!), count: count, deallocator: .none)
                do { return try Self.usageLine(data) }
                catch { if data.last != 10 { return nil }; throw error }
            }
            if let row { buffer.append(row) }
            if buffer.count > 256 * 1024 { try handle.write(contentsOf: buffer); buffer.removeAll(keepingCapacity: true) }
        }
        try handle.write(contentsOf: buffer); try handle.close()
        guard rename(temporary.path, target.path) == 0 else { throw LedgerError.archiveUnreadable }
    }
    public static func usageLine(_ data: Data) throws -> Data? {
        guard data.range(of: Data("\"usage\"".utf8)) != nil else { return nil }
        guard let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any], decoded["type"] as? String == "assistant",
              var message = decoded["message"] as? [String: Any], message["usage"] is [String: Any] else { return nil }
        var row = decoded.filter { ["type", "timestamp", "requestId", "sessionId", "session_id", "isSidechain", "uuid", "provider", "apiProvider"].contains($0.key) }
        message = message.filter { ["id", "model", "usage", "stop_reason"].contains($0.key) }
        row["message"] = message
        return try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) + Data([10])
    }
    private static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
