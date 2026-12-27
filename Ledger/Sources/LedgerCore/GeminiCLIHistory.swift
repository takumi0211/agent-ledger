import Foundation

/// Legacy Gemini CLI session JSON records predate Antigravity's conversation databases.
/// Metered session counters and the dates of older user messages are interpreted.
enum GeminiCLIHistory {
    private struct Session: Decodable {
        let sessionId: String
        let messages: [Message]
    }
    private struct Message: Decodable {
        let id: String
        let timestamp: String
        let type: String
        let model: String?
        let tokens: Tokens?
    }
    private struct LegacyPrompt: Decodable {
        let sessionId: String
        let messageId: Int
        let timestamp: String
        let type: String
    }
    private struct Tokens: Decodable {
        let input: Int64
        let output: Int64
        let cached: Int64
        let thoughts: Int64
        let tool: Int64
        let total: Int64

        var isValid: Bool {
            [input, output, cached, thoughts, tool, total].allSatisfy { $0 >= 0 }
                && cached <= input
                && UsageMetrics.combined([input, output, thoughts, tool].map {
                    UsageMetrics(tokens: $0, cost: 0, partial: false)
                }).tokens == total
        }

        func cost(model: String) -> Double? {
            // Google Standard API rates, per million tokens; input includes cached tokens.
            // https://cloud.google.com/model-garden/pricing#gemini-2.5
            // https://aistudio.google.com/docs/pricing#gemini-3-flash-preview
            let rate: (input: Double, cached: Double, output: Double)
            switch model {
            case "gemini-2.5-pro":
                rate = input > 200_000 ? (2.50, 0.25, 15) : (1.25, 0.125, 10)
            case "gemini-3-flash-preview": rate = (0.50, 0.05, 3)
            case "gemini-2.5-flash": rate = (0.30, 0.03, 2.50)
            case "gemini-2.5-flash-lite": rate = (0.10, 0.01, 0.40)
            default: return nil
            }
            return (Double(input - cached) * rate.input + Double(tool) * rate.input
                + Double(cached) * rate.cached + (Double(output) + Double(thoughts)) * rate.output) / 1_000_000
        }
    }

    static func add(to report: ProviderReport, root: URL, calendar: Calendar) -> ProviderReport {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return report }
        let iso = ISO8601DateFormatter()
        iso.formatOptions.insert(.withFractionalSeconds)
        let plain = ISO8601DateFormatter()
        let decoder = JSONDecoder()
        var seen = Set<String>()
        var promptDays: [String: String] = [:]
        var grouped = Dictionary(grouping: report.daily ?? [], by: { $0.date ?? "" })
        var estimated = 0, unpriced = 0
        var complete = true
        let files = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) { _, _ in
            complete = false
            return true
        }
        while let file = files?.nextObject() as? URL {
            if file.lastPathComponent == "logs.json" {
                if let data = try? Data(contentsOf: file), let prompts = try? decoder.decode([LegacyPrompt].self, from: data) {
                    for prompt in prompts where prompt.type == "user" {
                        guard let date = iso.date(from: prompt.timestamp) ?? plain.date(from: prompt.timestamp) else { continue }
                        let day = ProviderReport.key(date, calendar: calendar)
                        // User-supplied $5 estimate for the pre-metering Gemini CLI history.
                        if day >= "2025-06-26", day < "2025-09-20" {
                            promptDays[prompt.sessionId + "/\(prompt.messageId)"] = day
                        }
                    }
                }
                continue
            }
            guard file.lastPathComponent.hasPrefix("session-"), file.pathExtension == "json",
                  file.deletingLastPathComponent().lastPathComponent == "chats" else { continue }
            guard let data = try? Data(contentsOf: file), let session = try? decoder.decode(Session.self, from: data) else {
                complete = false
                continue
            }
            for message in session.messages where message.type == "gemini" {
                guard let tokens = message.tokens, tokens.isValid, let date = iso.date(from: message.timestamp) ?? plain.date(from: message.timestamp) else {
                    complete = false
                    continue
                }
                guard seen.insert(session.sessionId + "/" + message.id).inserted else { continue }
                let model = message.model ?? "Unknown Gemini CLI model"
                let day = ProviderReport.key(date, calendar: calendar)
                let cost = tokens.cost(model: model)
                if cost == nil { unpriced += 1 } else { estimated += 1 }
                var row = UsageRecord(date: day, totalTokens: tokens.total, totalCost: cost)
                row.inputTokens = tokens.input - tokens.cached + tokens.tool
                row.outputTokens = tokens.output + tokens.thoughts
                row.cacheReadTokens = tokens.cached
                row.cacheCreationTokens = 0
                row.modelBreakdowns = [ModelUsage(modelName: model, totalTokens: tokens.total, cost: cost)]
                grouped[day, default: []].append(row)
            }
        }

        if !promptDays.isEmpty {
            let counts = Dictionary(grouping: promptDays.values, by: { $0 }).mapValues(\.count)
            for (day, count) in counts {
                let cost = 5 * Double(count) / Double(promptDays.count)
                // The cost is an estimate; the recorded token subtotal receives no invented tokens.
                var row = UsageRecord(date: day, totalTokens: 0, totalCost: cost)
                row.inputTokens = 0
                row.outputTokens = 0
                row.cacheReadTokens = 0
                row.cacheCreationTokens = 0
                row.modelBreakdowns = [ModelUsage(modelName: "gemini-2.5-pro", totalTokens: nil, cost: cost)]
                grouped[day, default: []].append(row)
            }
            estimated += promptDays.count
        }
        guard !seen.isEmpty || !promptDays.isEmpty || !complete else { return report }
        let days = grouped.keys.sorted().map { day -> UsageRecord in
            let rows = grouped[day]!
            var combined = UsageRecord(date: day, totalTokens: sum(rows, \.totalTokens),
                totalCost: rows.compactMap(\.totalCost).isEmpty ? nil : rows.compactMap(\.totalCost).reduce(0, +))
            combined.inputTokens = sum(rows, \.inputTokens)
            combined.outputTokens = sum(rows, \.outputTokens)
            combined.cacheReadTokens = sum(rows, \.cacheReadTokens)
            combined.cacheCreationTokens = sum(rows, \.cacheCreationTokens)
            combined.incompleteRequestCount = rows.compactMap(\.incompleteRequestCount).reduce(0, +)
            let models = Dictionary(grouping: rows.flatMap { $0.modelBreakdowns ?? [] }, by: \.modelName)
            combined.modelBreakdowns = models.keys.sorted().map { model in
                let values = models[model]!
                let metrics = UsageMetrics.combined(values.map { UsageMetrics(tokens: $0.totalTokens, cost: $0.cost, partial: false) })
                return ModelUsage(modelName: model, totalTokens: metrics.tokens, cost: values.allSatisfy { $0.cost != nil } ? metrics.cost : nil)
            }
            return combined
        }
        let coverage = Coverage(priced: report.coverage?.priced, unpriced: (report.coverage?.unpriced ?? 0) + unpriced,
            unmetered: (report.coverage?.unmetered ?? 0) + (complete ? 0 : 1), estimated: (report.coverage?.estimated ?? 0) + estimated)
        let total = report.regrouped(days, reportingPeriod: "all", keepingHistory: true).totals
        return ProviderReport(historicalEstimate: report.historicalEstimate, historyIncomplete: report.historyIncomplete,
            provider: report.provider, source: report.source, updatedAt: report.updatedAt, currencyCode: report.currencyCode,
            reportingPeriod: report.reportingPeriod, historyCoverageIsEstablished: report.historyCoverageIsEstablished == true && complete,
            totals: total, coverage: coverage, provenance: report.provenance, daily: days, error: report.error,
            incompleteRequestCount: report.incompleteRequestCount)
    }

    private static func sum(_ rows: [UsageRecord], _ key: KeyPath<UsageRecord, Int64?>) -> Int64? {
        guard rows.allSatisfy({ $0[keyPath: key] != nil }) else { return nil }
        return UsageMetrics.combined(rows.map { UsageMetrics(tokens: $0[keyPath: key], cost: 0, partial: false) }).tokens
    }
}
