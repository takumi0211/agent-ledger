import Foundation
import LedgerCore

// Only used by the offscreen renderer. No provider logs or shared database.
extension WorkHistory {
  static func example(_ now: Date, calendar: Calendar) -> Self {
    let team: [(String, String?, String, String, String, Double)] = [
      ("Claude Code1", nil, "Release preparation", "Review release readiness", "Opus", 2),
      ("Codex2", "Claude Code1", "Database migration", "Check the migration plan", "Codex", 4),
      ("Claude Code3", "Claude Code1", "Search index", "Build the search index", "Opus", 3),
      (
        "Antigravity4", "Claude Code3", "Keyboard navigation", "Check each keyboard shortcut",
        "Neon", 1
      ),
      ("Codex5", nil, "Quality assurance", "Verify offline workflows", "Codex", 5),
      ("Claude Code6", "Codex5", "Release notes", "Summarize changes", "Opus", 1),
      ("Antigravity7", "Codex5", "Design review", "Check contrast", "Neon", 2),
      ("Codex8", "Claude Code1", "API reference", "Document the new endpoints", "Codex", 2),
    ]
    var result = Self()
    for (index, item) in team.enumerated() {
      let (id, parent, title, summary, model, cost) = item
      result.rows[id] = WorkRow(
        id: id, parent: parent, title: title, project: "Orchard", summary: summary,
        model: model, start: now.addingTimeInterval(Double(index * 180 - 2600)), end: now,
        status: "done")
      result.charges.append(
        Charge(
          id: id, day: ProviderReport.key(now, calendar: calendar),
          model: model, amount: cost, estimated: false))
    }
    return result
  }
}
