import Foundation
import LedgerCore
import SQLite3

// Token Ledger's daily model amounts are the ceiling. Never distribute missing
// sessions, other machines or unsupported models over the visible agents.
actor Attribution {
  let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Application Support/TokenLedger/EngineHome-v3-speed/Month/Library/Caches/CodexBar")
  struct Bucket: Hashable { let provider: String, date: String, model: String }
  struct Weight {
    let id: String
    let value: Double
    let tokens: Int64
  }
  typealias Weights = [Bucket: [Weight]]
  private struct ClaudeFile: Decodable { let claudeRows: [Message]? }
  private struct ClaudeCache: Decodable { let files: [String: ClaudeFile] }
  private struct Message: Decodable {
    let s: String?, i: String?, r: String?, m: String, d: String, c: Double?, speed: String?
  }
  func claude() throws -> Weights {
    let data = try Data(contentsOf: base.appendingPathComponent("cost-usage/claude-v6.json"))
    let files = try JSONDecoder().decode(ClaudeCache.self, from: data).files
    var result = Weights()
    var seen = Set<String>()
    for path in files.keys.sorted() {
      let file = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
      for row in files[path]?.claudeRows ?? [] {
        guard let s = row.s, let c = row.c, c >= 0 else { continue }
        if let msg = row.i, !seen.insert(msg + "/" + (row.r ?? "")).inserted { continue }
        let id = "Claude Code" + s + (file.hasPrefix("agent-") ? "/" + file : "")
        let key = Bucket(
          provider: "claude", date: row.d, model: row.m + (row.speed == "fast" ? " · Fast" : ""))
        result[key, default: []].append(Weight(id: id, value: c / 1e9, tokens: 0))
      }
    }
    return result
  }
  func codex() throws -> Weights {
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard
      sqlite3_open_v2(
        base.appendingPathComponent("cost-usage/cost-usage.sqlite").path, &db, SQLITE_OPEN_READONLY,
        nil) == SQLITE_OK
    else { throw WorkLedger.Failure.database }
    sqlite3_busy_timeout(db, 1000)
    let sql = """
      SELECT f.session_id,a.day,a.model,standard_input_tokens,standard_cached_tokens,standard_output_tokens,
      priority_input_tokens,priority_cached_tokens,priority_output_tokens
      FROM file_day_aggregates a JOIN files f ON f.id=a.file_id WHERE f.session_id IS NOT NULL
      """
    var q: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK else {
      throw WorkLedger.Failure.database
    }
    defer { sqlite3_finalize(q) }
    let catalog =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: base.appendingPathComponent("model-pricing/models-dev-v1.json")))
      as? NSDictionary
    let models = catalog?.value(forKeyPath: "catalog.providers.openai.models") as? [String: Any]
    func text(_ i: Int32) -> String { String(cString: sqlite3_column_text(q, i)) }
    var result = Weights()
    var status = sqlite3_step(q)
    while status == SQLITE_ROW {
      let name = text(2)
      let id = "Codex" + text(0)
      let price = (models?[name] as? [String: Any])?["cost"] as? [String: Any]
      for offset: Int32 in [3, 6] {
        let input = sqlite3_column_int64(q, offset)
        let cached = sqlite3_column_int64(q, offset + 1)
        let output = sqlite3_column_int64(q, offset + 2)
        guard input + output > 0 else { continue }
        let key = Bucket(
          provider: "codex", date: text(1), model: name + (offset == 6 ? " · Fast" : ""))
        let w =
          Double(max(0, input - cached)) * (price?["input"] as? Double ?? 1)
          + Double(cached) * (price?["cache_read"] as? Double ?? 1)
          + Double(output) * (price?["output"] as? Double ?? 1)
        result[key, default: []].append(Weight(id: id, value: w, tokens: input + output))
      }
      status = sqlite3_step(q)
    }
    guard status == SQLITE_DONE else { throw WorkLedger.Failure.database }
    return result
  }

  // Isolate a single changed conversation for the same native pricing engine.
  struct AgyResult: Codable {
    let stamp: Date
    let parts: [Charge]
  }
  func agy(_ history: WorkHistory, db: WorkLedger, calendar: Calendar) async throws -> Weights {
    var result = Weights()
    let fm = FileManager.default
    let exe = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CodexBarCLI")
    var budget = 12
    for row in history.rows.values.sorted(by: { $0.end > $1.end })
    where row.id.hasPrefix("Antigravity") {
      let raw = String(row.id.dropFirst("Antigravity".count))
      guard UUID(uuidString: raw) != nil else { continue }
      let key = "agy/" + row.id
      var cached = try db.get(key, as: AgyResult.self)
      if cached?.stamp != row.end && budget > 0 {
        let paths = ["antigravity-cli", "antigravity"].map {
          fm.homeDirectoryForCurrentUser.appendingPathComponent(
            ".gemini/" + $0 + "/conversations/" + raw + ".db")
        }
        if let path = paths.first(where: { fm.fileExists(atPath: $0.path) }) {
          budget -= 1
          let dir = fm.temporaryDirectory.appendingPathComponent(
            "LedgerSession-" + UUID().uuidString)
          defer { try? fm.removeItem(at: dir) }
          let input = dir.appendingPathComponent("input")
          let missing = dir.appendingPathComponent("missing")
          try fm.createDirectory(
            at: input, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
          try fm.createSymbolicLink(
            at: input.appendingPathComponent(path.lastPathComponent), withDestinationURL: path)
          let reader = AgyHistoryReader(
            executable: exe, conversations: input, desktopConversations: missing,
            geminiCLIHistory: missing, home: dir)
          if let report = try? await reader.report(calendar: calendar) {
            var parts = [Charge]()
            for day in report.daily ?? [] {
              for item in day.modelBreakdowns ?? [] {
                if let value = item.cost, let date = day.date {
                  parts.append(
                    Charge(
                      id: row.id, day: date, model: item.modelName, amount: value, estimated: false)
                  )
                }
              }
            }
            cached = AgyResult(stamp: row.end, parts: parts)
            try db.put(key, cached)
          }
        }
      }
      for part in cached?.parts ?? [] {
        result[Bucket(provider: "agy", date: part.day, model: part.model), default: []].append(
          Weight(id: row.id, value: part.amount, tokens: 0))
      }
    }
    return result
  }

  // A summary can cover several unrelated teams. Attribute only confirmed
  // local receipts, once, to their own accounting row rather than any team.
  private func linkReceipts(_ weights: inout Weights, history: inout WorkHistory, db: WorkLedger)
    throws
  {
    let fm = FileManager.default
    let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support/Agent/LunaUsage")
    guard let files = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return }
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.timeZone = TimeZone(secondsFromGMT: 0)
    parser.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
    var dates = [String: Date]()
    for case let file as URL in files where file.pathExtension == "jsonl" {
      let stem = file.deletingPathExtension().lastPathComponent
      guard stem.hasPrefix("rollout-"), let uuid = UUID(uuidString: String(stem.suffix(36))),
        let date = parser.date(from: String(stem.dropFirst(8).prefix(19)))
      else { continue }
      dates["Codex" + uuid.uuidString.lowercased()] = date
    }
    var rows = [WorkRow]()
    for key in Array(weights.keys) where key.provider == "codex" && key.model == "gpt-6-luna" {
      let id = "Codex:summary:" + key.date
      var times = [Date]()
      weights[key] = weights[key]?.map { item in
        guard let stamp = dates[item.id] else { return item }
        times.append(stamp)
        return Weight(id: id, value: item.value, tokens: item.tokens)
      }
      guard let start = times.min(), let end = times.max() else { continue }
      let row = WorkRow(
        id: id, parent: nil, title: "Luna summaries", project: "Agent Monitor",
        summary: "\(times.count) recorded requests", model: key.model, start: start, end: end,
        status: "done")
      if history.rows[id] != row {
        rows.append(row)
        history.rows[id] = row
      }
    }
    try db.save(rows)
  }

  func refresh(_ snapshot: UsageSnapshot) async throws -> WorkHistory {
    let db = try WorkLedger()
    var history = try db.load()
    var weights = Weights()
    let fm = FileManager.default
    if fm.fileExists(atPath: base.appendingPathComponent("cost-usage/cost-usage.sqlite").path) {
      weights = try codex()
    }
    if fm.fileExists(atPath: base.appendingPathComponent("cost-usage/claude-v6.json").path) {
      weights.merge(try claude(), uniquingKeysWith: +)
    }
    weights.merge(try await agy(history, db: db, calendar: snapshot.calendar), uniquingKeysWith: +)
    try linkReceipts(&weights, history: &history, db: db)
    let now = snapshot.capturedAt
    let today = ProviderReport.key(now, calendar: snapshot.calendar)
    var amounts = [Charge]()
    var current = 0.0
    for report in snapshot.reports + [snapshot.agyAllReport].compactMap({ $0 }) {
      for day in report.daily ?? [] {
        guard let date = day.date else { continue }
        if date == today { current += day.totalCost ?? 0 }
        for item in (day.modelBreakdowns ?? []).flatMap(\.displayRows) {
          guard let price = item.cost, price.isFinite, price >= 0 else { continue }
          let bucket = Bucket(provider: report.provider, date: date, model: item.modelName)
          guard let values = weights[bucket] else { continue }
          let total = values.reduce(0) { $0 + $1.value }
          guard total > 0 else { continue }
          let estimated = report.provider == "codex"
          let tokens = values.reduce(Int64(0)) { $0 + $1.tokens }
          let coverage =
            estimated ? min(1, Double(tokens) / Double(max(1, item.totalTokens ?? tokens))) : 1
          let multiplier = estimated ? coverage * price / total : min(1, price / total)
          for (id, parts) in Dictionary(grouping: values, by: \.id) where history.rows[id] != nil {
            amounts.append(
              Charge(
                id: id, day: date, model: item.modelName,
                amount: parts.reduce(0) { $0 + $1.value } * multiplier,
                estimated: estimated || multiplier < 0.99999))
          }
        }
      }
    }
    let prior = try db.get("prices", as: AccountState.self)
    if let prior, prior.date > now { return history }
    let month = String(today.prefix(7))
    let existing = Set(amounts.map { [$0.id, $0.day, $0.model] })
    amounts += (prior?.charges ?? []).filter {
      $0.day < month && !existing.contains([$0.id, $0.day, $0.model])
    }
    var samples = (prior?.samples ?? []).filter {
      now.timeIntervalSince($0.date) <= 600 && snapshot.calendar.isDate($0.date, inSameDayAs: now)
    }
    if let last = samples.last, current < last.total || now.timeIntervalSince(last.date) > 180 {
      samples = []
    }
    if samples.last?.date != now { samples.append(SpendPoint(date: now, total: current)) }
    var rate: Double?
    if let first = samples.first, now.timeIntervalSince(first.date) >= 45 {
      rate = (current - first.total) * 3600 / now.timeIntervalSince(first.date)
    }
    try db.put("prices", AccountState(date: now, charges: amounts, hourly: rate, samples: samples))
    return try db.load()
  }
  func observe(_ readings: [QuotaReading]) throws -> WorkHistory {
    let db = try WorkLedger()
    var series = try db.get("limits", as: [String: [LimitPoint]].self) ?? [:]
    for item in readings {
      guard let reset = item.resetsAt, item.remainingPercent() != nil else { continue }
      var points = (series[item.provider] ?? []).filter {
        abs($0.reset.timeIntervalSince(reset)) < 60
          && item.capturedAt.timeIntervalSince($0.date) < 1800
      }
      if let last = points.last {
        guard last.date < item.capturedAt else { continue }
        if last.used > item.usedPercent || item.capturedAt.timeIntervalSince(last.date) > 240 {
          points = []
        }
      }
      points.append(LimitPoint(date: item.capturedAt, used: item.usedPercent, reset: reset))
      series[item.provider] = points
    }
    try db.put("limits", series)
    return try db.load()
  }
}
