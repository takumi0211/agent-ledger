import Foundation

/// A period's contributors and just the ancestors needed to connect them.
struct TaskGroup: Identifiable {
  let id: String
  let members: [WorkRow]
  let included: Set<String>
  let charges: [Charge]
  let latest: Date
  let elapsed: TimeInterval?
  var cost: Double { charges.reduce(0) { $0 + $1.amount } }
  var partial: Bool { !included.isSubset(of: Set(charges.map(\.id))) }

  static func period(_ key: String, calendar: Calendar) -> DateInterval? {
    guard !key.isEmpty else { return nil }
    let fields = key.split(separator: "-").compactMap { Int($0) }
    guard fields.count == 2 || fields.count == 3,
      let date = calendar.date(
        from: DateComponents(
          year: fields[0], month: fields[1], day: fields.count == 3 ? fields[2] : 1))
    else { return nil }
    return calendar.dateInterval(of: fields.count == 3 ? .day : .month, for: date)
  }

  static func groups(_ data: WorkHistory, day: String, calendar: Calendar) -> [Self] {
    let paid = Dictionary(
      grouping: data.charges.filter { $0.day.hasPrefix(day) }, by: { data.root($0.id) })
    let teams = Dictionary(grouping: data.rows.values, by: { data.root($0.id) })
    let period = period(day, calendar: calendar)
    return teams.compactMap { root, rows in
      scope(id: root, rows: rows, parts: paid[root] ?? [], period: period)
    }.sorted { $0.latest == $1.latest ? $0.id < $1.id : $0.latest > $1.latest }
  }

  static func scope(id: String, rows: [WorkRow], parts: [Charge], period: DateInterval?) -> Self? {
    let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    let timed = rows.filter { row in
      guard let period else { return true }
      return row.end >= period.start && row.end < period.end
    }
    let included = Set(timed.map(\.id)).union(parts.map(\.id)).intersection(byID.keys)
    guard !included.isEmpty else { return nil }
    var visible = included
    var stack = Array(included)
    while let child = stack.popLast() {
      if let parent = byID[child]?.parent, visible.insert(parent).inserted { stack.append(parent) }
    }
    let latest = timed.map(\.end).max()
    let start = timed.map(\.start).min().map { max($0, period?.start ?? .distantPast) }
    return Self(
      id: id, members: rows.filter { visible.contains($0.id) }, included: included, charges: parts,
      latest: latest ?? .distantPast,
      elapsed: latest.flatMap { end in start.map { max(0, end.timeIntervalSince($0)) } })
  }

  struct Node: Identifiable {
    let row: WorkRow
    let rails: [Bool]
    let children: Int
    let context: Bool
    var id: String { row.id }
    var depth: Int { rails.count }
    var role: String {
      if context { return "Context" }
      switch depth {
      case 0: return "Lead"
      case 1: return "Child"
      case 2: return "Grandchild"
      default: return "Level \(depth+1)"
      }
    }
  }

  func tree(folded: Set<String> = []) -> [Node] {
    let records = Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0) })
    let children = Dictionary(grouping: members, by: { $0.parent ?? "" })
    var stack: [(String, [Bool])] = [(id, [])]
    var seen = Set<String>()
    var nodes = [Node]()
    while let (key, rails) = stack.popLast() {
      guard seen.insert(key).inserted, let row = records[key] else { continue }
      let next = (children[key] ?? []).sorted { a, b in
        let branchA = children[a.id] != nil
        let branchB = children[b.id] != nil
        if branchA != branchB { return branchA }
        return a.start == b.start ? a.id < b.id : a.start < b.start
      }
      nodes.append(
        Node(row: row, rails: rails, children: next.count, context: !included.contains(key)))
      if !folded.contains(key) {
        for i in next.indices.reversed() {
          stack.append((next[i].id, rails + [i + 1 < next.count]))
        }
      }
    }
    return nodes
  }
}
