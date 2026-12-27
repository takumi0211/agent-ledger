import Foundation
import LedgerCore

extension LedgerChecks {
    static func refreshChecks() throws {
        let json = #"""
        [{"provider":"codex","source":"local","currencyCode":"USD","reportingPeriod":"all","historyCoverageIsEstablished":true,"totals":{"totalTokens":130,"totalCost":13},"daily":[{"date":"2026-09-30","totalTokens":100,"totalCost":10},{"date":"2026-10-01","totalTokens":10,"totalCost":1},{"date":"2026-10-02","totalTokens":20,"totalCost":2}]},
        {"provider":"claude","source":"local","currencyCode":"USD","reportingPeriod":"all","historyCoverageIsEstablished":true,"historicalEstimate":{"throughDate":"2026-08-18","totalTokens":1000,"totalCost":100,"models":[],"pricingDate":"2026-10-02"},"totals":{"totalTokens":260,"totalCost":26},"daily":[{"date":"2026-09-30","totalTokens":200,"totalCost":20},{"date":"2026-10-01","totalTokens":20,"totalCost":2},{"date":"2026-10-02","totalTokens":40,"totalCost":4}]}]
        """#
        let now = ISO8601DateFormatter().date(from: "2026-10-02T12:00:00Z")!
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let all = try UsageSnapshot.decodeEngine(Data(json.utf8))
        let month = all.map { $0.monthToDate(now: now, calendar: calendar) }
        let snapshot = UsageSnapshot(capturedAt: now, timeZoneID: "Asia/Tokyo", reports: month, allReports: all)
        precondition(snapshot.metrics(.month, now: now).cost == 9 && snapshot.metrics(.all, now: now).cost == 139)
        precondition(month.allSatisfy { $0.historicalEstimate == nil && $0.historyIncomplete == nil })
        let changed = try UsageSnapshot.decodeEngine(Data(json.replacingOccurrences(of: #""date":"2026-10-02","totalTokens":20,"totalCost":2}"#, with: #""date":"2026-10-02","totalTokens":20,"totalCost":5}"#).utf8))
        let latest = changed.map { $0.monthToDate(now: now, calendar: calendar) }
        let merged = try snapshot.updatingCurrentMonth(latest, now: now.addingTimeInterval(60))
        precondition(merged.metrics(.all, now: now).cost == 142 && merged.metrics(.month, now: now).cost == 12)
        let again = try merged.updatingCurrentMonth(latest, now: now.addingTimeInterval(120))
        precondition(again.metrics(.all, now: now).cost == 142 && again.historyReconciledAt == snapshot.historyReconciledAt)
        precondition(again.allReports?.first { $0.provider == "codex" }?.daily?.first?.date == "2026-09-30")
        print("PASS fast refresh replaces the current month without double-counting; past days and the saved summary remain intact")
        let unpriced = json.replacingOccurrences(of: #""date":"2026-10-02","totalTokens":20,"totalCost":2}"#, with: #""date":"2026-10-02","totalTokens":20,"totalCost":0,"modelBreakdowns":[{"modelName":"unknown","totalTokens":20}]}"#)
        let unknown = try UsageSnapshot.decodeEngine(Data(unpriced.utf8)).map { $0.monthToDate(now: now, calendar: calendar) }
        precondition(unknown[0].metrics(.month, now: now, calendar: calendar).partial)
        precondition(unknown[0].metrics(.today, now: now, calendar: calendar).cost == nil)
        let tomorrow = now.addingTimeInterval(86400)
        precondition(snapshot.canUpdateCurrentMonth(now: tomorrow, timeZoneID: "Asia/Tokyo"))
        precondition(snapshot.needsHistoryReconciliation(now: tomorrow))
        precondition(snapshot.metrics(.today, now: tomorrow).cost == nil)
        let nextDay = try snapshot.updatingCurrentMonth(latest, now: tomorrow)
        precondition(nextDay.metrics(.today, now: tomorrow).cost == 0)
        precondition(nextDay.metrics(.month, now: tomorrow).cost == 12 && nextDay.metrics(.all, now: tomorrow).cost == 142)
        precondition(nextDay.historyReconciledAt == snapshot.historyReconciledAt)
        precondition(!snapshot.canUpdateCurrentMonth(now: calendar.date(byAdding: .month, value: 1, to: now)!, timeZoneID: "Asia/Tokyo"))
        precondition(!snapshot.canUpdateCurrentMonth(now: now, timeZoneID: "UTC"))
        do { _ = try snapshot.updatingCurrentMonth([latest[0]], now: now); preconditionFailure("Missing provider accepted") }
        catch { precondition(error is LedgerError) }
        print("PASS midnight updates Month and Today without waiting for All; an unobserved day never appears as $0")
        let recovered = try UsageSnapshot.decodeEngine(Data(json.replacingOccurrences(of: #""date":"2026-09-30","totalTokens":100,"totalCost":10}"#, with: #""date":"2026-09-30","totalTokens":100,"totalCost":17}"#).utf8))
        let full = UsageSnapshot(capturedAt: tomorrow.addingTimeInterval(30), timeZoneID: "Asia/Tokyo",
            reports: recovered.map { $0.monthToDate(now: tomorrow, calendar: calendar) }, allReports: recovered)
        let concurrentMonth = try nextDay.updatingCurrentMonth(latest, now: tomorrow.addingTimeInterval(60))
        let historyFirst = try full.acceptingRefresh(concurrentMonth)
        let monthFirst = try concurrentMonth.acceptingRefresh(full)
        for result in [historyFirst, monthFirst] {
            precondition(result.metrics(.all, now: tomorrow).cost == 149 && result.metrics(.month, now: tomorrow).cost == 12)
            precondition(result.capturedAt == concurrentMonth.capturedAt && result.historyReconciledAt == full.historyReconciledAt)
            precondition(!result.needsHistoryReconciliation(now: tomorrow))
        }
        print("PASS independent Month and All refreshes retain the latest history and monthly rows in either completion order")
        let degraded = try UsageSnapshot.decodeEngine(Data(json.replacingOccurrences(of: #""historyCoverageIsEstablished":true"#, with: #""historyCoverageIsEstablished":false"#).utf8))
        let incomplete = UsageSnapshot(capturedAt: tomorrow, timeZoneID: "Asia/Tokyo",
            reports: degraded.map { $0.monthToDate(now: tomorrow, calendar: calendar) }, allReports: degraded)
        precondition(!incomplete.canUpdateCurrentMonth(now: tomorrow, timeZoneID: "Asia/Tokyo"))
        precondition(!UsageSnapshot(capturedAt: tomorrow, timeZoneID: "Asia/Tokyo", reports: latest, allReports: [all[0]])
            .canUpdateCurrentMonth(now: tomorrow, timeZoneID: "Asia/Tokyo"))
        print("PASS incomplete or missing-provider full scans cannot qualify to replace the complete baseline")
        var partialMonth = latest
        partialMonth[0] = degraded[0].monthToDate(now: now, calendar: calendar)
        let partialRefresh = try snapshot.updatingCurrentMonth(partialMonth, now: now.addingTimeInterval(60))
        precondition(partialRefresh.metrics(.today, now: now).cost == 6)
        precondition(partialRefresh.metrics(.today, now: now).partial)
        precondition(partialRefresh.metrics(.all, now: now).cost == 139)
        precondition(partialRefresh.metrics(.all, now: now).partial)
        precondition(partialRefresh.allReports?[0].totals?.totalCost == all[0].totals?.totalCost)
        let completed = try partialRefresh.updatingCurrentMonth(latest, now: now.addingTimeInterval(120))
        precondition(completed.metrics(.all, now: now).cost == 142)
        precondition(completed.metrics(.all, now: now).partial == merged.metrics(.all, now: now).partial)
        precondition(!completed.metrics(.today, now: now).partial)
        print("PASS partial monthly scans show today's known subtotal, preserve certified All history and recover on completion")
        let legacyPricing = UsageSnapshot(capturedAt: now, timeZoneID: "Asia/Tokyo", reports: month,
            allReports: all, historyPricingVersion: nil)
        precondition(legacyPricing.needsHistoryReconciliation(now: now))
        let migrating = try legacyPricing.updatingCurrentMonth(latest, now: now.addingTimeInterval(60))
        precondition(migrating.historyPricingVersion == nil && migrating.needsHistoryReconciliation(now: now))
        precondition(migrating.metrics(.month, now: now).cost == 12 && migrating.metrics(.all, now: now).partial)
        let repriced = try migrating.acceptingRefresh(full)
        precondition(repriced.historyPricingVersion == UsageSnapshot.currentHistoryPricingVersion)
        precondition(!repriced.needsHistoryReconciliation(now: tomorrow))
        print("PASS pricing migration refreshes Today and Month first, then certifies All only after a full speed-aware scan")
        print("PASS month/timezone changes invalidate the fast baseline; missing providers and unpriced records stay explicit")
    }
}
