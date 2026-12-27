import SwiftUI
import LedgerCore

struct LedgerView: View {
    @Bindable var model: LedgerModel
    var previewTask:String? = nil
    @State var mode:Breakdown = .model
    @State private var details: String?
    @State private var information = false
    private let ink = Color(red: 0.92, green: 0.91, blue: 0.87)
    private let muted = Color(red: 0.55, green: 0.55, blue: 0.52)
    private let accent = Color(red: 0.79, green: 0.76, blue: 0.65)
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: TokenGlyph.image).foregroundStyle(accent)
                Text("Token Ledger").font(.system(size: 12, weight: .semibold)).foregroundStyle(ink)
                Spacer()
                HStack(spacing: 2) {
                    ForEach(LedgerPeriod.allCases, id: \.self) { period in
                        Button { withAnimation(.snappy(duration: 0.2)) { model.period = period } } label: {
                            Text(period.rawValue).font(.system(size: 11, weight: .medium))
                                .foregroundStyle(model.period == period ? ink : muted)
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(model.period == period ? 0.11 : 0)))
                        }.buttonStyle(.plain).accessibilityAddTraits(model.period == period ? .isSelected : [])
                    }
                }.padding(3).background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("API EQUIVALENT").font(.system(size: 9, weight: .semibold)).tracking(1.7).foregroundStyle(muted)
                    Text(model.total.money).font(.system(size: 47, weight: .light, design: .rounded))
                        .monospacedDigit().tracking(-1.8).foregroundStyle(ink).contentTransition(.numericText())
                        .minimumScaleFactor(0.65).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(periodCaption).font(.system(size: 11))
                        if model.total.partial, model.snapshot != nil { Text("· Partial").font(.system(size: 9)) }
                    }.foregroundStyle(muted).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                QuotaLimitsView(model: model).frame(width: 112)
            }.padding(.top, 5).padding(.bottom, 2)
            HStack(spacing: 3) {
                ForEach(Breakdown.allCases,id:\.self) { option in
                    Button { mode=option } label: {
                        Text(option.rawValue).font(.system(size:11,weight:.medium))
                            .frame(maxWidth:.infinity).padding(.vertical,5)
                            .foregroundStyle(mode==option ? ink:muted)
                            .background(.white.opacity(mode==option ? 0.105 : 0),in:RoundedRectangle(cornerRadius:7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(mode==option ? .isSelected:[])
                }
            }.padding(3).background(.white.opacity(0.035),in:RoundedRectangle(cornerRadius:10))
            if mode == .model {
            VStack(spacing: 1) {
                providerRow("claude", title: "Claude Code")
                Rectangle().fill(.white.opacity(0.055)).frame(height: 1).padding(.leading, 52)
                providerRow("codex", title: "Codex")
                Rectangle().fill(.white.opacity(0.055)).frame(height: 1).padding(.leading, 52)
                providerRow("agy", title: "Antigravity")
            }.background(.white.opacity(0.032), in: RoundedRectangle(cornerRadius: 17))
            history
            } else {
                let cal=model.snapshot?.calendar ?? .current
                let date=model.period == .all ? "" : ProviderReport.key(Date(),calendar:cal,monthOnly:model.period == .month)
                WorkBrowser(data:model.work,mode:mode,day:date,total:model.total.cost,selected:previewTask,assign:model.assign,calendar:cal)
                    .id(mode.rawValue + date)
            }
            VStack(spacing: 13) {
                Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
                HStack(spacing: 6) {
                    Circle().fill(model.failed ? Color.orange.opacity(0.8) : accent.opacity(0.8)).frame(width: 4, height: 4)
                    Text(model.status).font(.system(size: 10)).foregroundStyle(muted)
                    Spacer()
                    Button { information.toggle() } label: { Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(muted) }
                        .buttonStyle(.plain).help("About these estimates").popover(isPresented: $information) { explanation }
                    Button { model.refreshNow() } label: {
                        RefreshGlyph(isRefreshing: model.refreshing).frame(width: 16, height: 16).accessibilityHidden(true)
                    }.buttonStyle(.plain).disabled(model.refreshing).padding(.leading, 10)
                        .accessibilityLabel("Refresh").help("Refresh local usage")
                }
            }
        }
        .padding(22).frame(width: 384, height: 610)
        .background {
            ZStack(alignment: .topLeading) {
                Color(red: 0.035, green: 0.037, blue: 0.035)
                RadialGradient(colors: [accent.opacity(0.09), .clear], center: .topLeading, startRadius: 0, endRadius: 390)
                LinearGradient(colors: [.white.opacity(0.025), .clear, .black.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(.white.opacity(0.07), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 19)).preferredColorScheme(.dark)
    }
    private var periodCaption: String {
        if model.period == .all { return "All recorded history" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = model.period == .today ? "MMM d" : "MMMM 'to date'"
        f.timeZone = model.snapshot?.calendar.timeZone ?? .current
        return f.string(from: Date())
    }
    private func providerRow(_ id: String, title: String) -> some View {
        let report = model.reports.first(where: { $0.provider == id })
        let metric = report?.metrics(model.period, now: Date(), calendar: model.snapshot?.calendar ?? .current) ?? .unavailable
        let unpriced = report?.hasUnpricedUsage(model.period, now: Date(), calendar: model.snapshot?.calendar ?? .current) == true
        return Button { details = id } label: {
            HStack(spacing: 12) {
                Image(nsImage: providerLogo(id)).resizable().scaledToFit()
                    .frame(width: 27, height: 27).frame(width: 31, height: 34).accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(ink)
                Spacer()
                if unpriced {
                    Text("Unpriced").font(.system(size: 10, weight: .medium)).foregroundStyle(.orange)
                }
                Text(amount(metric.cost)).font(.system(size: 21, weight: .regular, design: .rounded)).monospacedDigit().foregroundStyle(ink)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(muted.opacity(0.6))
            }.padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(unpriced ? "Some tokens have no price. Open the model breakdown." : "Model breakdown")
            .popover(isPresented: Binding(get: { details == id }, set: { if !$0 { details = nil } })) { breakdown(report) }
    }
    private func amount(_ cost: Double?) -> String {
        guard let cost else { return "—" }
        return Charge.money(cost)
    }
    private func providerLogo(_ id: String) -> NSImage {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/\(id).png")
        return NSImage(contentsOf: url) ?? NSImage(size: NSSize(width: 27, height: 27))
    }
    private var history: some View {
        UsageHistoryChart(snapshot: model.snapshot, period: model.period)
    }
    private func legacySummaries() -> Int {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Agent/LunaLegacyDates.json")
        guard let data = try? Data(contentsOf: file),
              let dates = try? JSONDecoder().decode([Date].self, from: data) else { return 0 }
        let calendar = model.snapshot?.calendar ?? .current
        let now = Date()
        return dates.filter { model.period == .all ||
            calendar.isDate($0, equalTo: now, toGranularity: model.period == .today ? .day : .month) }.count
    }

    private func breakdown(_ report: ProviderReport?) -> some View {
        let models: [ModelUsage] = {
            guard let report else { return [] }
            if model.period == .today { return (report.daily?.first(where: { $0.date == ProviderReport.key(Date(), calendar: model.snapshot?.calendar ?? .current) })?.modelBreakdowns ?? []).flatMap(\.displayRows) }
            // Aggregate upstream model subtotals only; pricing stays inside CodexBar.
            var rows: [String: [ModelUsage]] = [:]
            for day in report.daily ?? [] { for item in (day.modelBreakdowns ?? []).flatMap(\.displayRows) {
                rows[item.modelName, default: []].append(item)
            } }
            for item in (report.historicalEstimate?.models ?? []).flatMap(\.displayRows) { rows[item.modelName, default: []].append(item) }
            return rows.keys.sorted().compactMap { name in
                let values = rows[name]!
                let summed = UsageMetrics.combined(values.map { UsageMetrics(tokens: $0.totalTokens, cost: $0.cost, partial: false) })
                return ModelUsage(modelName: name, totalTokens: values.allSatisfy { $0.totalTokens != nil } ? summed.tokens : nil,
                    cost: values.allSatisfy { $0.cost != nil } ? summed.cost : nil)
            }
        }()
        return VStack(alignment: .leading, spacing: 12) {
            Text(report?.title ?? "Usage").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
            if models.isEmpty { Text("No model breakdown available.").foregroundStyle(muted) }
            ForEach(models.sorted { ($0.cost ?? -1) > ($1.cost ?? -1) }) { row in
                HStack(alignment: .top, spacing: 16) {
                    Text(row.modelName).lineLimit(1).help(row.modelName).foregroundStyle(ink)
                    Spacer()
                    Text(row.cost == nil ? "Unpriced" : amount(row.cost))
                        .foregroundStyle(row.cost == nil ? Color.orange : accent).monospacedDigit()
                }
            }
            if report?.provider == "codex" {
                let count = legacySummaries()
                if count > 0 {
                    Text("Luna · \(count) earlier summaries excluded from cost")
                        .font(.system(size: 10)).foregroundStyle(muted)
                        .help("Cached summaries without recorded token counts. A single request can summarize multiple tasks.")
                }
            }
            Text("API equivalent · recorded usage").font(.system(size: 9)).foregroundStyle(muted)
            if model.period == .all, let history = report?.historicalEstimate {
                Text("Includes \(history.firstDate.map { $0 + " to " } ?? "saved usage through ")\(history.throughDate)")
                    .font(.system(size: 9)).foregroundStyle(muted)
            }
        }.font(.system(size: 10)).padding(18).frame(width: 320).preferredColorScheme(.dark)
    }
    private var explanation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("API equivalent").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
            Text("Recorded Claude Code and Codex usage is priced by CodexBar. Antigravity includes desktop, agy, and older Gemini CLI history. These are API-equivalent estimates.")
            Text("Cache pricing is included. History or pricing may be incomplete. Missing data stays unavailable.")
            if let history = model.snapshot?.allReports?.first(where: { $0.provider == "claude" })?.historicalEstimate {
                Text("Claude includes saved usage through \(history.throughDate), repriced at current API rates.")
                if history.monthlyMessageCounts != nil {
                    Text("The monthly chart allocates that saved usage by recorded message counts.")
                }
            }
            Text("Calendar: \(model.snapshot?.timeZoneID ?? TimeZone.current.identifier) · Updated every minute")
            Text("CodexBar 0.77.0 · Peter Steinberger · MIT").font(.system(size: 9)).foregroundStyle(accent)
        }.font(.system(size: 10)).foregroundStyle(muted).padding(18).frame(width: 290).fixedSize(horizontal: false, vertical: true).preferredColorScheme(.dark)
    }
}
