import Foundation

public struct UsageImport: Codable, Sendable {
    struct Row: Codable, Sendable {
        enum Provider: String, Codable, Sendable {
            case codex, claude, gemini
            var ledgerID: String { self == .gemini ? "agy" : rawValue }
        }
        enum Tier: String, Codable, Sendable {
            case standard, fast, ultrafast, unknown

            func label(for model: String) -> String {
                switch self {
                case .standard, .unknown: return model
                case .fast: return model + " · Fast"
                case .ultrafast: return model + " · Ultrafast"
                }
            }
        }
        struct Day: Hashable { let date: String; let provider: Provider }
        struct Key: Hashable { let day: Day; let model: String; let tier: Tier }

        let date: String
        let provider: Provider
        let model: String
        let tier: Tier
        let costUSD: Double?
        let totalTokens: Int64?

        var day: Day { Day(date: date, provider: provider) }
        var key: Key { Key(day: day, model: model, tier: tier) }
    }

    let schemaVersion: Int
    public let source: String
    let timeZone: String
    let rows: [Row]

    public static func decode(_ data: Data, timeZoneID: String) throws -> UsageImport {
        guard data.count <= 10 * 1024 * 1024 else { throw LedgerError.invalidReport }
        let value = try JSONDecoder().decode(Self.self, from: data)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let zone = TimeZone(identifier: value.timeZone), zone == TimeZone(identifier: timeZoneID) else {
            throw LedgerError.invalidReport
        }
        formatter.timeZone = zone
        let today = formatter.string(from: Date())
        guard value.schemaVersion == 1, !value.rows.isEmpty,
              value.source.range(of: "^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$", options: .regularExpression) != nil,
              Set(value.rows.map(\.key)).count == value.rows.count else { throw LedgerError.invalidReport }
        for row in value.rows {
            guard let date = formatter.date(from: row.date), formatter.string(from: date) == row.date,
                  row.date <= today, row.date >= "2000-01-01",
                  row.model.range(of: "^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,127}$", options: .regularExpression) != nil,
                  row.costUSD.map({ $0.isFinite && $0 >= 0 }) ?? true,
                  row.totalTokens.map({ $0 >= 0 }) ?? true else { throw LedgerError.invalidReport }
        }
        guard value.rows.compactMap(\.costUSD).reduce(0, +).isFinite else { throw LedgerError.invalidReport }
        return value
    }

    public func merging(_ update: UsageImport) throws -> UsageImport {
        guard source == update.source, timeZone == update.timeZone else { throw LedgerError.invalidReport }
        let days = Set(update.rows.map(\.day))
        return UsageImport(schemaVersion: schemaVersion, source: source, timeZone: timeZone,
                           rows: rows.filter { !days.contains($0.day) } + update.rows)
    }

    func applying(to reports: [ProviderReport], period: LedgerPeriod, now: Date, calendar: Calendar) -> [ProviderReport] {
        guard TimeZone(identifier: timeZone) == calendar.timeZone else { return reports }
        let month = ProviderReport.key(now, calendar: calendar, monthOnly: true)
        let byProvider = Dictionary(grouping: rows.filter { period == .all || $0.date.hasPrefix(month + "-") }) { $0.provider.ledgerID }
        let ids = reports.map(\.provider) + byProvider.keys.filter { id in !reports.contains { $0.provider == id } }.sorted()
        return ids.compactMap { id in
            let local = reports.first { $0.provider == id }
            guard let rows = byProvider[id] else { return local }
            return Self.combine(local, provider: id, rows: rows, period: period)
        }
    }

    private static func combine(_ local: ProviderReport?, provider: String, rows: [Row], period: LedgerPeriod) -> ProviderReport {
        let dates = Dictionary(grouping: rows, by: \.date)
        let localByDay = Dictionary((local?.daily ?? []).compactMap { row in row.date.map { ($0, row) } },
                                    uniquingKeysWith: { first, _ in first })
        let days = Set(localByDay.keys).union(dates.keys).sorted().compactMap { date -> UsageRecord? in
            let existing = localByDay[date]
            guard let new = dates[date] else { return existing }
            let remote = subtotal(new)
            var day = adding(remote, to: existing)
            day.date = date
            let models = (existing?.modelBreakdowns ?? []).flatMap(\.displayRows) + new.map {
                ModelUsage(modelName: $0.tier.label(for: $0.model), totalTokens: $0.totalTokens, cost: $0.costUSD)
            }
            day.modelBreakdowns = Dictionary(grouping: models, by: \.modelName).map { model, values in
                let total = UsageMetrics.combined(values.map { UsageMetrics(tokens: $0.totalTokens, cost: $0.cost, partial: false) })
                return ModelUsage(modelName: model, totalTokens: total.tokens, cost: total.cost)
            }.sorted { $0.modelName < $1.modelName }
            return day
        }
        var localTotals = local?.totals
        // Some upstream reports represent an entirely unpriced subtotal as zero.
        if let local, (local.coverage?.unpriced ?? 0) > 0, (local.coverage?.priced ?? 0) + (local.coverage?.estimated ?? 0) == 0 {
            localTotals?.totalCost = nil
        }
        let unknown = rows.filter { $0.costUSD == nil }.count
        let coverage = Coverage(priced: (local?.coverage?.priced ?? 0) + rows.count - unknown,
                                unpriced: (local?.coverage?.unpriced ?? 0) + unknown,
                                unmetered: local?.coverage?.unmetered, estimated: local?.coverage?.estimated)
        return ProviderReport(historicalEstimate: local?.historicalEstimate, historyIncomplete: local?.historyIncomplete,
            provider: provider, source: "local", updatedAt: local?.updatedAt, currencyCode: "USD",
            reportingPeriod: period == .all ? "all" : "month-to-date",
            historyCoverageIsEstablished: local?.historyCoverageIsEstablished,
            totals: adding(subtotal(rows), to: localTotals), coverage: coverage, provenance: local?.provenance,
            daily: days, error: nil, incompleteRequestCount: local?.incompleteRequestCount)
    }

    private static func subtotal(_ rows: [Row]) -> UsageRecord {
        let total = UsageMetrics.combined(rows.map { UsageMetrics(tokens: $0.totalTokens, cost: $0.costUSD, partial: false) })
        var record = UsageRecord(totalTokens: total.tokens, totalCost: total.cost)
        record.incompleteRequestCount = rows.filter { $0.costUSD == nil }.count
        return record
    }

    private static func adding(_ remote: UsageRecord, to local: UsageRecord?) -> UsageRecord {
        var merged = local ?? UsageRecord()
        let sum = UsageMetrics.combined([merged, remote].map { UsageMetrics(tokens: $0.totalTokens, cost: $0.totalCost, partial: false) })
        merged.totalCost = sum.cost
        merged.totalTokens = sum.tokens
        merged.incompleteRequestCount = (local?.incompleteRequestCount ?? 0) + (remote.incompleteRequestCount ?? 0)
        return merged
    }
}
