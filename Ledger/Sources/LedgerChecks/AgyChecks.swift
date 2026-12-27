import Foundation
import LedgerCore

func agyChecks(snapshot: UsageSnapshot, now: Date) async throws {
    let payload = #" [{"provider":"antigravity","source":"local","currencyCode":"USD","reportingPeriod":"all","historyCoverageIsEstablished":true,"coverage":{"priced":0,"estimated":1,"unpriced":1},"totals":{"totalCost":2,"totalTokens":200},"daily":[{"date":"2026-10-18","totalCost":2,"totalTokens":200,"modelBreakdowns":[{"modelName":"gemini-4-neon","cost":2,"totalTokens":100},{"modelName":"unknown","totalTokens":100}]}]}] "#
    let agy = try AgyHistoryReader.decode(Data(payload.utf8))
    precondition(agy.provider == "agy")
    precondition(agy.hasUnpricedUsage(.today, now: now, calendar: snapshot.calendar))
    precondition(!agy.hasUnpricedUsage(.today, now: now.addingTimeInterval(86400), calendar: snapshot.calendar))
    precondition(agy.hasUnpricedUsage(.all, now: now, calendar: snapshot.calendar))
    precondition(agy.metrics(.all, now: now, calendar: snapshot.calendar).cost == 2)
    precondition(agy.metrics(.all, now: now, calendar: snapshot.calendar).partial)
    var combined = snapshot
    combined.agyAllReport = agy
    precondition(combined.metrics(.today, now: now).cost == 6)
    precondition(combined.metrics(.month, now: now).cost == 6.5)
    precondition(combined.displayReports(.month, now: now).count == 3)
    precondition(DailyCostSeries(snapshot: combined, now: now).points.last?.agy?.cost == 2)
    let restored = try JSONDecoder().decode(UsageSnapshot.self, from: JSONEncoder().encode(combined))
    precondition(restored.agyAllReport?.provider == "agy")
    let data = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":1}]},{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":0.74,"reset_time":"2026-10-22T00:00:00Z"},{"window":"5h","remaining_fraction":0.86,"reset_time":"2026-10-17T19:00:00Z"}]}]}}}"#
    let limit = try QuotaReading.decodeAgy(Data(data.utf8), now: now)
    precondition(abs(limit.remainingPercent(now: now)! - 74) < 0.001 && limit.windowMinutes == 10080)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-agy-test-\(UUID())")
    let chats = directory.appendingPathComponent("gemini/tmp/project/chats")
    try FileManager.default.createDirectory(at: chats, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let legacy = #"{"sessionId":"test","messages":[{"id":"model-response","timestamp":"2026-10-18T01:00:00.000Z","type":"gemini","model":"gemini-2.5-pro","tokens":{"input":1000,"cached":400,"output":50,"thoughts":50,"tool":0,"total":1100}}]}"#
    for suffix in ["original", "copy"] {
        try Data(legacy.utf8).write(to: chats.appendingPathComponent("session-\(suffix).json"))
    }
    let prompts = #"[{"sessionId":"old","messageId":1,"timestamp":"2025-06-26T13:11:50.131Z","type":"user"},{"sessionId":"old","messageId":1,"timestamp":"2025-06-26T13:11:50.131Z","type":"user"},{"sessionId":"old","messageId":2,"timestamp":"2025-08-25T10:39:32.276Z","type":"user"},{"sessionId":"old","messageId":3,"timestamp":"2025-09-21T10:39:32.276Z","type":"user"}]"#
    try Data(prompts.utf8).write(to: chats.deletingLastPathComponent().appendingPathComponent("logs.json"))
    let mock = directory.appendingPathComponent("mock-engine")
    let script = "#!/bin/sh\ncat <<'LEDGER_JSON'\n" + payload + "\nLEDGER_JSON\n"
    try Data(script.utf8).write(to: mock)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
    let reader = AgyHistoryReader(executable: mock, conversations: directory.appendingPathComponent("cli"),
        desktopConversations: directory.appendingPathComponent("desktop"), geminiCLIHistory: directory.appendingPathComponent("gemini/tmp"),
        home: directory.appendingPathComponent("engine"))
    let merged = try await reader.report(calendar: snapshot.calendar)
    let legacyModel = merged.daily?.first { $0.date == "2026-10-18" }?.modelBreakdowns?.first { $0.modelName == "gemini-2.5-pro" }
    precondition(legacyModel?.totalTokens == 1100)
    precondition(abs((legacyModel?.cost ?? 0) - 0.0018) < 0.000001)
    precondition(abs((merged.totals?.totalCost ?? 0) - 7.0018) < 0.000001)
    let estimatedDays = merged.daily?.filter { $0.date == "2025-06-26" || $0.date == "2025-08-25" } ?? []
    precondition(estimatedDays.count == 2 && estimatedDays.allSatisfy { $0.totalCost == 2.5 && $0.totalTokens == 0 })
    precondition(estimatedDays.allSatisfy { $0.modelBreakdowns?.first?.modelName == "gemini-2.5-pro" })
    print("PASS Antigravity estimates, legacy Gemini CLI deduplication and pricing, chart totals, snapshot compatibility and Gemini weekly quota")
}
