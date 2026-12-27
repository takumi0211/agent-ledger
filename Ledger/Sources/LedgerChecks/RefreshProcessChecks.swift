import Foundation
import LedgerCore

extension LedgerChecks {
    static func refreshProcessChecks() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ledger-refresh-check-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let now = Date()
        let day = ProviderReport.key(now, calendar: .current)
        let reports: [[String: Any]] = ["codex", "claude"].map {
            ["provider": $0, "source": "local", "currencyCode": "USD", "reportingPeriod": "month-to-date",
             "historyCoverageIsEstablished": true, "totals": ["totalTokens": 10, "totalCost": 1],
             "daily": [["date": day, "totalTokens": 10, "totalCost": 1]]]
        }
        let data = try JSONSerialization.data(withJSONObject: reports)
        let output = root.appendingPathComponent("report.json")
        try data.write(to: output)
        let calls = root.appendingPathComponent("calls.txt")
        let helper = root.appendingPathComponent("fixture-engine")
        let script = "#!/bin/sh\nprintf '%s\\n' \"$*\" >> \"\(calls.path)\"\n/bin/cat \"\(output.path)\"\n"
        try Data(script.utf8).write(to: helper)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let month = try UsageSnapshot.decodeEngine(data)
        let allData = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "month-to-date", with: "all").utf8)
        let all = try UsageSnapshot.decodeEngine(allData)
        var previous = UsageSnapshot(capturedAt: now, reports: month, allReports: all)
        let engine = CodexBarEngine(executable: helper, historySource: root.appendingPathComponent("empty-codex"),
            historyDestination: root.appendingPathComponent("support/CodexHistory"),
            claudeHistorySource: root.appendingPathComponent("empty-claude"))
        for force in [false, false, true] {
            previous = try await engine.loadSnapshot(timeZoneID: previous.timeZoneID, previous: previous, forceRefresh: force)
        }
        let commands = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n")
        precondition(commands.count == 3)
        precondition(commands[0].contains("--refresh") && !commands[1].contains("--refresh") && commands[2].contains("--refresh"))
        precondition(previous.metrics(.today).cost == 2)
        print("PASS manual refresh bypasses the helper cache after initial and scheduled scans, with isolated histories")
        var partialReports = reports
        partialReports[0]["historyCoverageIsEstablished"] = false
        partialReports[0]["totals"] = ["totalTokens": 5, "totalCost": 0.5]
        partialReports[0]["daily"] = [["date": day, "totalTokens": 5, "totalCost": 0.5]]
        try JSONSerialization.data(withJSONObject: partialReports).write(to: output)
        let partial = try await engine.loadSnapshot(timeZoneID: previous.timeZoneID, previous: previous)
        precondition(partial.metrics(.today).cost == 1.5 && partial.metrics(.today).partial)
        precondition(partial.metrics(.all).cost == 2 && partial.metrics(.all).partial)
        let partialCommands = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n")
        precondition(partialCommands.count == 4, "Partial monthly coverage must return after one scan, not loop until timeout")
        print("PASS incomplete Codex coverage cannot block today's Claude usage or erase the all-time baseline")
    }
}
