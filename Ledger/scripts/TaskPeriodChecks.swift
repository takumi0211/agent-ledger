import Foundation

@main struct TaskPeriodChecks {
  static func main() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    let period = TaskGroup.period("2026-12-27", calendar: cal)!
    let today = period.start
    func row(_ id: String, _ parent: String?, _ end: Date) -> WorkRow {
      WorkRow(
        id: id, parent: parent, title: id, project: "Test", summary: "", model: "",
        start: end.addingTimeInterval(-100), end: end, status: "done")
    }
    func price(_ id: String, _ day: String, _ value: Double) -> Charge {
      Charge(id: id, day: day, model: "test", amount: value, estimated: false)
    }
    let rows = [
      row("lead", nil, today.addingTimeInterval(-1)),
      row("child", "lead", today.addingTimeInterval(-1)),
      row("grand", "child", today), row("old", "lead", today.addingTimeInterval(-1)),
      row("next", "lead", period.end), row("priced", "lead", today.addingTimeInterval(-1)),
    ]
    var data = WorkHistory()
    for r in rows { data.rows[r.id] = r }
    data.charges = [
      price("grand", "2026-12-27", 2), price("old", "2026-12-26", 10),
      price("priced", "2026-12-27", 3), price("priced", "2026-12-27", 1),
    ]
    let group = TaskGroup.groups(data, day: "2026-12-27", calendar: cal)[0]
    precondition(group.included == ["grand", "priced"] && group.cost == 6 && !group.partial)
    precondition(group.tree().map(\.depth) == [0, 1, 2, 1])
    precondition(group.tree().filter(\.context).map(\.id) == ["lead", "child"])
    precondition(group.tree(folded: ["child"]).map(\.id) == ["lead", "child", "priced"])
    precondition(group.tree(folded: ["lead"]).count == 1 && group.included.count == 2)
    precondition(TaskGroup.groups(data, day: "2026-11", calendar: cal).isEmpty)
    precondition(TaskGroup.groups(data, day: "2026-12", calendar: cal)[0].included.count == 6)
    precondition(TaskGroup.groups(data, day: "", calendar: cal)[0].cost == 16)
    data.charges = []
    let unpriced = TaskGroup.groups(data, day: "2026-12-27", calendar: cal)[0]
    precondition(unpriced.included == ["grand"] && unpriced.partial)
    data.rows["solo"] = row("solo", nil, today)
    let listed = TaskGroup.groups(data, day: "2026-12-27", calendar: cal)
    precondition(listed.count == 2 && Set(listed.map(\.id)) == ["lead", "solo"])
    precondition(listed.first(where: { $0.id == "lead" })?.tree().map(\.id) == ["lead", "child", "grand"])
    print("PASS solo tasks stay visible and descendants appear only inside their team")
    print("PASS period boundaries, context, branches, fold, priced and unpriced tasks")
    if CommandLine.arguments.contains("--local"),
      let id = ProcessInfo.processInfo.environment["CODEX_THREAD_ID"]
    {
      let history = try WorkLedger().load()
      for day in [WorkLedger.day(Date()), String(WorkLedger.day(Date()).prefix(7)), ""] {
        let groups = TaskGroup.groups(history, day: day, calendar: cal)
        let roots = Set(groups.map(\.id))
        precondition(roots.count == groups.count)
        precondition(groups.allSatisfy { $0.members.allSatisfy { row in !roots.contains(row.id) || history.root(row.id) == row.id } })
        precondition(groups.allSatisfy { group in group.members.allSatisfy { row in row.id == group.id || !roots.contains(row.id) } })
        print("Top-level rows", roots.count, "children listed separately", 0)
        let ids = groups.flatMap(\.included)
        precondition(Set(ids).count == ids.count)
        for group in groups {
          let visible = group.tree().filter { !$0.context }
          precondition(
            Set(visible.map(\.id)) == group.included && visible.count == group.included.count)
          precondition(
            group.charges.allSatisfy { group.included.contains($0.id) && $0.day.hasPrefix(day) })
          if group.id == "Codex" + id {
            print(
              day, visible.count, Dictionary(grouping: visible, by: \.depth).mapValues(\.count),
              group.cost)
          }
        }
      }
      print("PASS local accounting and unique tree membership")
    }
  }
}
