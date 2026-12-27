import Foundation
import LedgerCore

@main struct LedgerChecks {
    static func main() async throws {
        if let index = CommandLine.arguments.firstIndex(of: "--quota-live"), CommandLine.arguments.count > index + 1 {
            let engine = QuotaEngine(executable: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
            let result = await engine.load()
            let readings = result.compactMap(\.reading)
            for item in result { print("LIMIT \(item.provider): \(item.reading?.remainingPercent().map { String(format: "%.0f%% remaining", $0) } ?? "Unavailable")") }
            try JSONEncoder().encode(readings).write(to: URL(fileURLWithPath: "evidence/limits-live.json"), options: .atomic)
            precondition(readings.count == 3, "Expected Claude, Codex and Gemini weekly quota")
            return
        }
        let benchmarkFlag = CommandLine.arguments.contains("--benchmark-refresh") ? "--benchmark-refresh" : "--benchmark"
        if let index = CommandLine.arguments.firstIndex(of: benchmarkFlag), CommandLine.arguments.count > index + 1 {
            let engine = CodexBarEngine(executable: URL(fileURLWithPath: CommandLine.arguments[index + 1]),
                archiveLibrary: URL(fileURLWithPath: ProcessInfo.processInfo.environment["LEDGER_ZSTD"] ?? "/opt/homebrew/opt/zstd/lib/libzstd.1.dylib"))
            var previous: UsageSnapshot?
            if let data = try? Data(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TokenLedger/usage.json")) {
                previous = try? JSONDecoder().decode(UsageSnapshot.self, from: data)
            }
            for round in 1...3 {
                if benchmarkFlag == "--benchmark-refresh" {
                    let start = Date()
                    let snapshot = try await engine.loadSnapshot(timeZoneID: TimeZone.current.identifier, previous: previous)
                    previous = snapshot
                    precondition(snapshot.reports.count == 2 && snapshot.allReports?.count == 2)
                    print("BENCH refresh round=\(round) seconds=\(String(format: "%.3f", Date().timeIntervalSince(start))) month=\(snapshot.metrics(.month).money) all=\(snapshot.metrics(.all).money)")
                    continue
                }
                for allTime in [true, false] {
                    let start = Date()
                    let reports = try await engine.load(allTime: allTime)
                    print("BENCH round=\(round) period=\(allTime ? "All" : "Month") seconds=\(String(format: "%.3f", Date().timeIntervalSince(start))) providers=\(reports.count)")
                }
            }
            return
        }
        let fixture = #"""
        [
          {"provider":"codex","source":"local","currencyCode":"USD","reportingPeriod":"month-to-date","historyCoverageIsEstablished":true,"totals":{"totalTokens":1500,"totalCost":1.5},"daily":[{"date":"2026-10-17","totalTokens":500,"totalCost":0.5},{"date":"2026-10-18","inputTokens":900,"cacheReadTokens":850,"outputTokens":100,"totalTokens":1000,"totalCost":1.0}],"projects":[{"path":"/fictional/private/project"}]},
          {"provider":"claude","source":"local","currencyCode":"USD","reportingPeriod":"month-to-date","historyCoverageIsEstablished":true,"totals":{"totalTokens":3000,"totalCost":3},"daily":[{"date":"2026-10-18","inputTokens":10,"cacheReadTokens":2500,"cacheCreationTokens":190,"outputTokens":300,"totalTokens":3000,"totalCost":3}]}
        ]
        """#
        let reports = try UsageSnapshot.decodeEngine(Data(fixture.utf8))
        let now = ISO8601DateFormatter().date(from: "2026-10-17T15:05:00Z")!
        let snapshot = UsageSnapshot(capturedAt: now, timeZoneID: "Asia/Tokyo", reports: reports)
        precondition(snapshot.metrics(.today, now: now).tokens == 4000)
        precondition(snapshot.metrics(.today, now: now).cost == 4)
        print("PASS local midnight selects JST day; cache categories are not counted twice")
        precondition(snapshot.metrics(.month, now: now).tokens == 4500 && snapshot.metrics(.month, now: now).cost == 4.5)
        print("PASS month-to-date uses the upstream calendar-month totals")
        let allFixture = fixture.replacingOccurrences(of: "month-to-date", with: "all").replacingOccurrences(of: "2026-10-17", with: "2026-09-17")
        let allReports = try UsageSnapshot.decodeEngine(Data(allFixture.utf8))
        let withAll = UsageSnapshot(capturedAt: now, timeZoneID: "Asia/Tokyo", reports: reports, allReports: allReports)
        precondition(withAll.metrics(.all, now: ISO8601DateFormatter().date(from: "2026-11-01T00:00:00Z")!).tokens == 4500 && withAll.metrics(.all, now: now).cost == 4.5)
        precondition(snapshot.metrics(.all, now: now).tokens == nil)
        precondition(allReports[0].metrics(.month, now: now, calendar: snapshot.calendar).tokens == nil)
        print("PASS all-time uses distinct upstream totals, includes older months, and never substitutes a monthly subtotal")
        let cached = String(data: try JSONEncoder().encode(snapshot), encoding: .utf8)!
        precondition(!cached.contains("/fictional/private") && !cached.contains("projects"))
        print("PASS persisted snapshots exclude project paths and session content")
        let nextMonth = ISO8601DateFormatter().date(from: "2026-11-01T00:00:00Z")!
        precondition(snapshot.metrics(.month, now: nextMonth).cost == nil)
        print("PASS old-month cache never appears as the current month's usage")
        let unknown = #"[{"provider":"codex","source":"local","currencyCode":"USD","reportingPeriod":"month-to-date","historyCoverageIsEstablished":false,"coverage":{"priced":0,"unpriced":1},"totals":{"totalTokens":100,"totalCost":0},"daily":[{"date":"2026-10-18","totalTokens":100,"totalCost":0,"modelBreakdowns":[{"modelName":"fixture-unknown-model","totalTokens":100}]}]}]"#
        let missing = UsageSnapshot(capturedAt: now, timeZoneID: "Asia/Tokyo", reports: try UsageSnapshot.decodeEngine(Data(unknown.utf8)))
        precondition(missing.metrics(.today, now: now).cost == nil && missing.metrics(.month, now: now).cost == nil)
        precondition(missing.metrics(.today, now: now).tokens == 100 && missing.metrics(.today, now: now).partial)
        print("PASS unpriced usage stays unavailable, not a false $0")
        let tomorrow = snapshot.calendar.date(byAdding: .day, value: 1, to: now)!
        precondition(reports[0].metrics(.today, now: tomorrow, calendar: snapshot.calendar).cost == 0)
        precondition(missing.reports[0].metrics(.today, now: tomorrow, calendar: snapshot.calendar).cost == nil)
        print("PASS certified empty days differ from missing or partial history")
        let partial = UsageMetrics.combined([UsageMetrics(tokens: 100, cost: 2, partial: false), .unavailable])
        precondition(partial.cost == 2 && partial.partial && partial.money == "$2")
        print("PASS partial coverage is retained without a suffix on the amount")
        do { _ = try UsageSnapshot.decodeEngine(Data("[\(fixture.dropFirst().dropLast()),\(fixture.dropFirst().dropLast())]".utf8)); preconditionFailure("Duplicate provider accepted") }
        catch { precondition(error is LedgerError) }
        print("PASS duplicate sources cannot silently double the total")
        let overflow = UsageMetrics.combined([.init(tokens: Int64.max, cost: 1, partial: false), .init(tokens: 1, cost: 1, partial: false)])
        precondition(overflow.tokens == nil && overflow.partial)
        print("PASS invalid token overflow fails closed")
        precondition(UsageMetrics(tokens: 285_800_000, cost: 91.42, partial: false).money == "$91")
        precondition(UsageMetrics.compact(285_800_000) == "286M" && UsageMetrics.compact(5_910_000_000) == "6B")
        print("PASS money and compact tokens display no decimal places")
        for (cost, expected) in [(108.0, "$108"), (999.0, "$999"), (999.96, "$1K"), (2576.0, "$2.6K"),
                                 (9950.0, "$10K"), (28170.0, "$28K"), (999_499.0, "$999K"), (999_500.0, "$1M"),
                                 (999_960.0, "$1M"), (2_576_000.0, "$2.6M"), (999_960_000.0, "$1B")] {
            precondition(UsageMetrics(tokens: nil, cost: cost, partial: false).compactMoney == expected)
        }
        precondition(UsageMetrics.unavailable.compactMoney == "—")
        print("PASS compact menu amounts handle K/M/B rounding boundaries and missing data")
        try await agyChecks(snapshot: snapshot, now: now)
        let labJSON = #"""
        {"schemaVersion":1,"source":"lab-pc","timeZone":"Asia/Tokyo","rows":[
          {"date":"2026-10-18","provider":"codex","model":"gpt-6.3-astra","tier":"fast","costUSD":2,"totalTokens":10},
          {"date":"2026-10-18","provider":"claude","model":"claude-opus-5-6","tier":"standard","costUSD":3,"totalTokens":20},
          {"date":"2026-10-18","provider":"gemini","model":"gemini-4-neon","tier":"standard","costUSD":4,"totalTokens":30},
          {"date":"2026-09-17","provider":"codex","model":"gpt-6.2-sol","tier":"unknown","costUSD":null,"totalTokens":15}
        ]}
        """#
        let lab = try UsageImport.decode(Data(labJSON.utf8), timeZoneID: "Asia/Tokyo")
        var withLab = withAll
        withLab.importedUsage = try lab.merging(lab)
        precondition(withLab.metrics(.today, now: now).cost == 13)
        precondition(withLab.metrics(.month, now: now).cost == 13.5)
        precondition(withLab.metrics(.all, now: now).cost == 13.5 && withLab.metrics(.all, now: now).partial)
        precondition(DailyCostSeries(snapshot: withLab, now: now).points.last?.agy?.cost == 4)
        precondition(MonthlyCostSeries(snapshot: withLab, now: now).points.last?.agy?.cost == 4)
        print("PASS external usage across all providers, periods and charts without doubling a repeated import")
        try dailyCostChecks()
        try monthlyCostChecks()
        try refreshChecks()
        try await refreshProcessChecks()
        let modeFixture = #"{"modelName":"gpt-6.1-sol","totalTokens":300,"cost":5,"standardCostUSD":1,"priorityCostUSD":4,"standardTokens":100,"priorityTokens":200}"#
        let mixed = try JSONDecoder().decode(ModelUsage.self, from: Data(modeFixture.utf8))
        precondition(mixed.displayRows.map(\.modelName) == ["gpt-6.1-sol", "gpt-6.1-sol · Fast"])
        precondition(mixed.displayRows.compactMap(\.cost).reduce(0, +) == mixed.cost)
        precondition(mixed.displayRows.compactMap(\.totalTokens).reduce(0, +) == mixed.totalTokens)
        let restored = try JSONDecoder().decode(ModelUsage.self, from: JSONEncoder().encode(mixed))
        precondition(restored.displayRows.last?.cost == 4)
        var fastOnly = mixed; fastOnly.standardCostUSD = nil; fastOnly.standardTokens = nil; fastOnly.priorityCostUSD = 5
        precondition(fastOnly.displayRows.count == 1 && fastOnly.displayRows[0].modelName.hasSuffix(" · Fast"))
        var mismatch = mixed; mismatch.priorityCostUSD = 10
        precondition(mismatch.displayRows.count == 1 && mismatch.displayRows[0].modelName == mixed.modelName)
        let legacyModel = ModelUsage(modelName: "fixture-model", totalTokens: 10, cost: 1)
        precondition(legacyModel.displayRows.count == 1 && legacyModel.displayRows[0].modelName == "fixture-model")
        print("PASS recorded Fast and standard model subtotals display separately, survive caching and conserve dollars and tokens")
        try quotaChecks()
        try archiveChecks()
        try claudeChecks()
        if CommandLine.arguments.count > 1 {
            let engine = CodexBarEngine(executable: URL(fileURLWithPath: CommandLine.arguments[1]))
            let all = try await engine.load(allTime: true)
            let real = try await engine.load()
            precondition(all.allSatisfy { $0.reportingPeriod == "all" && $0.available })
            precondition(real.contains(where: { $0.provider == "codex" }) && real.contains(where: { $0.provider == "claude" }))
            let afterMonth = try await engine.load(allTime: true)
            let before = all.first { $0.provider == "codex" }!
            let after = afterMonth.first { $0.provider == "codex" }!
            let currentMonth = ProviderReport.key(Date(), calendar: .current, monthOnly: true)
            for day in before.daily ?? [] where !(day.date ?? "").hasPrefix(currentMonth) {
                let retained = after.daily?.first { $0.date == day.date }
                precondition(retained?.totalTokens == day.totalTokens)
                if let cost = day.totalCost { precondition(abs((retained?.totalCost ?? -1) - cost) < 0.000001) }
            }
            if let monthCost = real.first(where: { $0.provider == "codex" })?.totals?.totalCost, let allCost = after.totals?.totalCost { precondition(allCost >= monthCost) }
            print("PASS Month refresh cannot erase prior months from All; All includes the monthly subtotal")
            let claudeBefore = all.first { $0.provider == "claude" }!
            let claudeAfter = afterMonth.first { $0.provider == "claude" }!
            precondition(real.first { $0.provider == "claude" }?.historicalEstimate == nil)
            if let historical = claudeBefore.historicalEstimate {
                precondition(claudeAfter.historicalEstimate?.totalTokens == historical.totalTokens)
                precondition(claudeAfter.daily?.allSatisfy { ($0.date ?? "") > historical.throughDate } == true)
                let metric = claudeAfter.metrics(.all, now: Date(), calendar: .current)
                precondition(metric.partial)
                if let raw = claudeAfter.totals?.totalCost, let saved = claudeAfter.historicalEstimate?.totalCost {
                    precondition(abs((metric.cost ?? -1) - (raw + saved)) < 0.000001)
                }
            }
            print("PASS Claude saved summary is added once to All, remains partial, and cannot enter Month or daily history")
            let live = UsageSnapshot(reports: real, allReports: afterMonth)
            let data = try JSONEncoder().encode(live)
            try data.write(to: URL(fileURLWithPath: "evidence/live-snapshot.json"), options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: "evidence/live-snapshot.json")
            print("PASS pinned CodexBar engine reads both real local histories with isolated configuration")
            for period in LedgerPeriod.allCases { let value = live.metrics(period); print("LIVE \(period.rawValue): \(value.tokenText) tokens · \(value.money) API equivalent") }
        }
        print("All ledger checks passed. Pricing and token attribution are delegated to CodexBar.")
    }
}
