import Foundation
import LedgerCore

extension LedgerChecks {
    static func claudeChecks() throws {
        func check(_ value: Bool) { precondition(value) }
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent("ledger-claude-check-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let source = base.appendingPathComponent("source"), destination = base.appendingPathComponent("usage")
        let parent = source.appendingPathComponent("projects/project/parent.jsonl")
        try fm.createDirectory(at: parent.deletingLastPathComponent(), withIntermediateDirectories: true)
        let raw = #"{"type": "assistant", "timestamp": "2026-09-19T10:00:00Z", "sessionId": "session", "requestId": "request", "isSidechain": false, "message": {"id": "message", "model": "claude-opus-4-6", "content": [{"text":"PRIVATE_CONVERSATION"}], "usage": {"input_tokens": 10,"cache_read_input_tokens": 1000,"cache_creation_input_tokens": 50,"output_tokens": 20}, "stop_reason":"end_turn"}}"#
        try Data((raw + "\n").utf8).write(to: parent)
        let stats = #"{"firstSessionDate":"2026-04-10T00:00:00Z","lastComputedDate":"2026-08-18","modelUsage":{"claude-opus-4-6":{"inputTokens":100,"outputTokens":200,"cacheReadInputTokens":300,"cacheCreationInputTokens":400,"costUSD":0}}}"#
        try Data(stats.utf8).write(to: source.appendingPathComponent("stats-cache.json"))
        let adapter = ClaudeHistoryProjection(source: source, destination: destination)
        let saved = try adapter.prepare()!
        let withActivity = stats.replacingOccurrences(of: #""modelUsage":"#, with:
            #""dailyActivity":[{"date":"2026-04-10","messageCount":30},{"date":"2026-08-01","messageCount":10}],"modelUsage":"#)
        try Data(withActivity.utf8).write(to: source.appendingPathComponent("stats-cache.json"))
        let enriched = try adapter.prepare()
        precondition(enriched?.firstDate == "2026-04-10")
        precondition(enriched?.monthlyMessageCounts == ["2026-04": 30, "2026-08": 10])
        let result = try Data(contentsOf: destination.appendingPathComponent("projects/project/parent.jsonl"))
        let text = String(decoding: result, as: UTF8.self)
        precondition(!text.contains("PRIVATE_CONVERSATION") && text.contains("\"type\":\"assistant\""))
        let row = try JSONSerialization.jsonObject(with: result) as! [String: Any]
        let message = row["message"] as! [String: Any]
        precondition((row["requestId"] as? String) == "request" && (message["id"] as? String) == "message")
        check(try Data(contentsOf: parent) == Data((raw + "\n").utf8))
        let changed = raw.replacingOccurrences(of: "\"output_tokens\": 20", with: "\"output_tokens\": 25")
        try Data((changed + "\n").utf8).write(to: parent)
        _ = try adapter.prepare()
        let newer = try Data(contentsOf: destination.appendingPathComponent("projects/project/parent.jsonl"))
        precondition(String(decoding: newer, as: UTF8.self).contains("\"output_tokens\":25"))
        try Data((changed + "\n" + #"{"type":"assistant","message":{"usage":{"input_tokens":8"#).utf8).write(to: parent)
        _ = try adapter.prepare()
        check(try Data(contentsOf: destination.appendingPathComponent("projects/project/parent.jsonl")) == newer)
        try fm.removeItem(at: parent)
        _ = try adapter.prepare()
        check(try Data(contentsOf: destination.appendingPathComponent("projects/project/parent.jsonl")) == newer)
        print("PASS Claude usage removes content, preserves request identity and completed chunks, and survives original log cleanup")
        let fixture = #"[{"provider":"claude","source":"local","currencyCode":"USD","reportingPeriod":"all","historyCoverageIsEstablished":true,"totals":{"totalTokens":100,"totalCost":1},"daily":[{"date":"2026-09-19","totalTokens":100,"totalCost":1}]}]"#
        var report = try UsageSnapshot.decodeEngine(Data(fixture.utf8))[0]
        precondition(saved.canAdd(to: report))
        let overlapping = try JSONDecoder().decode(ClaudeSavedStats.self, from: Data(stats.replacingOccurrences(of: "2026-08-18", with: "2026-09-20").utf8))
        precondition(!overlapping.canAdd(to: report))
        try Data(stats.replacingOccurrences(of: "2026-08-18", with: "2026-10-18").utf8).write(to: source.appendingPathComponent("stats-cache.json"))
        check(try adapter.prepare()?.lastComputedDate == "2026-08-18")
        print("PASS overlapping cumulative summaries cannot double-count raw logs; an accepted older summary survives stats-cache replacement")
        let pricingHome = try adapter.pricingHome(for: saved)
        let pricingRow = try JSONSerialization.jsonObject(with: Data(contentsOf: pricingHome.appendingPathComponent("projects/saved-summary/pricing-input.jsonl"))) as! [String: Any]
        let usage = (pricingRow["message"] as! [String: Any])["usage"] as! [String: Int]
        precondition(usage == ["input_tokens":100,"output_tokens":200,"cache_read_input_tokens":300,"cache_creation_input_tokens":400])
        let date = ISO8601DateFormatter().date(from: "2026-10-18T10:00:00Z")!
        report.historicalEstimate = HistoricalUsageEstimate(throughDate: saved.lastComputedDate, report: report, pricingDate: "2026-10-18")
        let combined = report.metrics(.all, now: date, calendar: .current)
        precondition(combined.cost == 2 && combined.tokens == 200 && combined.partial)
        precondition(report.daily?.count == 1 && report.daily?.first?.date == "2026-09-19")
        print("PASS saved stats preserve all token categories for upstream pricing; historical estimates stay partial and never fabricate daily history")
    }
}
