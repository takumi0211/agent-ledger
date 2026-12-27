import Foundation
import Darwin

/// Use CodexBar's native Antigravity SQLite reader in an isolated home containing
/// the CLI and desktop conversation databases. The reader decodes generation metadata
/// and calculates API price estimates without querying an AI model.
public actor AgyHistoryReader {
    private let executable: URL
    private let conversations: URL
    private let desktopConversations: URL
    private let geminiCLIHistory: URL
    private let home: URL
    private var inFlight: Task<ProviderReport, Error>?

    public init(executable: URL, conversations: URL, desktopConversations: URL, geminiCLIHistory: URL, home: URL) {
        self.executable = executable
        self.conversations = conversations
        self.desktopConversations = desktopConversations
        self.geminiCLIHistory = geminiCLIHistory
        self.home = home
    }

    public func report(calendar: Calendar) async throws -> ProviderReport {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await self.read(calendar: calendar) }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    private func read(calendar: Calendar) async throws -> ProviderReport {
        let fm = FileManager.default
        for (name, databaseDirectory) in [("antigravity-cli", conversations), ("antigravity", desktopConversations)] {
            guard fm.fileExists(atPath: databaseDirectory.path) else { continue }
            let profile = home.appendingPathComponent(".gemini/\(name)")
            try fm.createDirectory(at: profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let source = profile.appendingPathComponent("conversations")
            if let destination = try? fm.destinationOfSymbolicLink(atPath: source.path) {
                guard destination == databaseDirectory.path else { throw LedgerError.invalidReport }
            } else {
                try fm.createSymbolicLink(at: source, withDestinationURL: databaseDirectory)
            }
        }
        let work = fm.temporaryDirectory.appendingPathComponent("ledger-agy-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let output = work.appendingPathComponent("cost.json")
        let config = work.appendingPathComponent("config.json")
        try Data(#"{"version":1,"providers":[{"id":"antigravity","enabled":true}]}"#.utf8).write(to: config)
        fm.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["cost", "--provider", "antigravity", "--period", "all", "--format", "json", "--provider-native-only", "--refresh"]
        process.environment = ["HOME": home.path, "CFFIXED_USER_HOME": home.path, "PATH": "/usr/bin:/bin",
                               "LANG": "en_US.UTF-8", "TZ": calendar.timeZone.identifier, "CODEXBAR_CONFIG": config.path]
        process.currentDirectoryURL = work
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        try process.run()
        do {
            let deadline = Date().addingTimeInterval(60)
            while process.isRunning {
                try Task.checkCancellation()
                guard Date() < deadline else { throw LedgerError.timedOut }
                let size = (try? fm.attributesOfItem(atPath: output.path)[.size] as? NSNumber)?.intValue ?? 0
                guard size <= 16 * 1024 * 1024 else { throw LedgerError.invalidReport }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        } catch {
            if process.isRunning { process.terminate(); try? await Task.sleep(nanoseconds: 200_000_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            throw error
        }
        try handle.close()
        guard process.terminationStatus == 0 else { throw LedgerError.failed }
        let native = try Self.decode(Data(contentsOf: output))
        return GeminiCLIHistory.add(to: native, root: geminiCLIHistory, calendar: calendar)
    }

    public static var unavailable: ProviderReport {
        ProviderReport(historicalEstimate: nil, historyIncomplete: true, provider: "agy", source: "local",
            updatedAt: nil, currencyCode: "USD", reportingPeriod: "all", historyCoverageIsEstablished: false,
            totals: nil, coverage: nil, provenance: nil, daily: [], error: nil, incompleteRequestCount: nil)
    }

    public static func decode(_ data: Data) throws -> ProviderReport {
        let reports = try JSONDecoder().decode([ProviderReport].self, from: data)
        guard reports.count == 1, let report = reports.first, report.provider == "antigravity",
              report.available, report.reportingPeriod == "all" else { throw LedgerError.invalidReport }
        return ProviderReport(historicalEstimate: nil, historyIncomplete: nil, provider: "agy", source: report.source,
            updatedAt: report.updatedAt, currencyCode: report.currencyCode, reportingPeriod: report.reportingPeriod,
            historyCoverageIsEstablished: report.historyCoverageIsEstablished, totals: report.totals,
            coverage: report.coverage, provenance: report.provenance, daily: report.daily,
            error: report.error, incompleteRequestCount: report.incompleteRequestCount)
    }
}
