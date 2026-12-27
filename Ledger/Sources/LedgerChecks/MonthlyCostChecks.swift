import Foundation
import LedgerCore

extension LedgerChecks {
    static func monthlyCostChecks() throws {
        let fixture = #"""
        [
          {"provider":"claude","source":"local","currencyCode":"USD","reportingPeriod":"all","historyCoverageIsEstablished":true,"historicalEstimate":{"throughDate":"2026-06-30","totalTokens":9999,"totalCost":9999,"models":[],"pricingDate":"2026-09-15"},"totals":{"totalTokens":4,"totalCost":65},"daily":[{"date":"2026-07-31","totalTokens":1,"totalCost":10},{"date":"2026-08-01","totalTokens":1,"totalCost":20},{"date":"2026-08-31","totalTokens":1,"totalCost":30},{"date":"2026-09-01","totalTokens":1,"totalCost":5}]},
          {"provider":"codex","source":"local","currencyCode":"USD","reportingPeriod":"all","historyCoverageIsEstablished":true,"totals":{"totalTokens":4,"totalCost":650},"daily":[{"date":"2026-07-31","totalTokens":1,"totalCost":100},{"date":"2026-08-01","totalTokens":1,"totalCost":200},{"date":"2026-08-31","totalTokens":1,"totalCost":300},{"date":"2026-09-01","totalTokens":1,"totalCost":50}]}
        ]
        """#
        let now = ISO8601DateFormatter().date(from: "2026-09-15T12:00:00Z")!
        let reports = try UsageSnapshot.decodeEngine(Data(fixture.utf8))
        func series(_ reports: [ProviderReport], captured: Date = now, current: Date = now) -> MonthlyCostSeries {
            MonthlyCostSeries(snapshot: UsageSnapshot(capturedAt: captured, timeZoneID: "Asia/Tokyo", reports: [], allReports: reports), now: current)
        }
        let months = series(reports)
        precondition(months.points.map(\.id) == ["2026-07", "2026-08", "2026-09"])
        precondition(months.points.compactMap { $0.total.cost }.reduce(0, +) == 715)
        precondition(months.points[0].total.partial && months.average == 550 && months.completeMonths.count == 1)
        precondition(months.points.last!.isCurrentPeriod && !months.points.last!.isCompletePeriod)
        precondition(months.points[1].claude.cost == 50 && months.points[1].codex.cost == 500)
        print("PASS All chart groups dated history by calendar month, keeps provider splits, and never allocates undated summary totals")
        let supportedJSON = fixture.replacingOccurrences(of: #""throughDate":"2026-06-30""#,
            with: #""throughDate":"2026-06-30","firstDate":"2026-05-12","monthlyMessageCounts":{"2026-05":1,"2026-06":3}"#)
        let supported = series(try UsageSnapshot.decodeEngine(Data(supportedJSON.utf8)))
        precondition(supported.points.prefix(2).map(\.id) == ["2026-05", "2026-06"])
        precondition(supported.points[0].claude.cost == 2499.75 && supported.points[1].claude.cost == 7499.25)
        precondition(supported.points[0].includesHistoricalEstimate && supported.points[1].total.partial)
        precondition(supported.average == months.average)
        print("PASS Claude monthly estimates conserve the saved subtotal and stay outside the recorded-month average")
        let partialJSON = fixture.replacingOccurrences(of: #"{"date":"2026-07-31","totalTokens":1,"totalCost":10},"#, with: "")
        let partial = series(try UsageSnapshot.decodeEngine(Data(partialJSON.utf8)))
        precondition(partial.points[0].claude.cost == nil && partial.points[0].total.cost == 100 && partial.points[0].total.partial)
        let unpricedJSON = fixture.replacingOccurrences(of: #""totalCost":300}"#,
            with: #""totalCost":0,"modelBreakdowns":[{"modelName":"unpriced","totalTokens":1}]}"#)
        let unpriced = series(try UsageSnapshot.decodeEngine(Data(unpricedJSON.utf8)))
        precondition(unpriced.points[1].total.partial && unpriced.average == nil && unpriced.points[1].total.cost == 250)
        print("PASS missing early provider history and unpriced records remain partial in monthly bars and are excluded from averages")
        let october = ISO8601DateFormatter().date(from: "2026-10-15T12:00:00Z")!
        let stale = series(reports, current: october)
        precondition(stale.points.last!.total.cost == nil && stale.points[2].isCompletePeriod == false && stale.average == 550)
        precondition(MonthlyCostSeries(snapshot: nil, now: now).points.isEmpty)
        let duplicateJSON = fixture.replacingOccurrences(of: #"{"date":"2026-08-01","totalTokens":1,"totalCost":20}"#,
            with: #"{"date":"2026-08-01","totalTokens":1,"totalCost":20},{"date":"2026-08-01","totalTokens":1,"totalCost":999}"#)
        let duplicates = series(try UsageSnapshot.decodeEngine(Data(duplicateJSON.utf8)))
        precondition(duplicates.points[1].total.cost == 550)
        print("PASS stale monthly observations cannot certify future usage; duplicate daily records never double the monthly bar")
    }
}
