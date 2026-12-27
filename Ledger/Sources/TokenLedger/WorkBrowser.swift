import LedgerCore
import SwiftUI

enum Breakdown: String, CaseIterable {
  case model = "Model"
  case project = "Project"
  case task = "Task"
}

struct WorkBrowser: View {
  let data: WorkHistory
  let mode: Breakdown
  let day: String
  let total: Double?
  @State private var project: String?
  @State var selected: String?
  var assign: (String, String) async throws -> Void
  @State private var archiveDay = ""
  @State private var versions = [String: WorkRow]()
  @State private var editing = false
  @State private var draft = ""
  @State private var failed = false
  @State private var folded = Set<String>()
  private let accent = Color(red: 0.79, green: 0.76, blue: 0.65)
  private func money(_ n: Double) -> String {
    Charge.money(n)
  }
  private func logo(_ id: String) -> some View {
    let key = id.hasPrefix("Claude Code") ? "claude" : id.hasPrefix("Codex") ? "codex" : "agy"
    return Image(
      nsImage: NSImage(
        contentsOf: Bundle.main.bundleURL.appendingPathComponent(
          "Contents/Resources/" + key + ".png")) ?? NSImage(size: NSSize(width: 17, height: 17))
    ).resizable().scaledToFit().frame(
      width: 17, height: 17)
  }
  typealias Group = TaskGroup
  @State private var showModels = false
  let calendar: Calendar
  private func projectOf(_ group: Group) -> String { data.project(group.id) }
  var body: some View {
    let tasks = TaskGroup.groups(data, day: day, calendar: calendar)
    let projects = Dictionary(grouping: tasks, by: projectOf)
    let shown = project.flatMap { projects[$0] } ?? tasks
    let rest = (total ?? 0) - tasks.reduce(0) { $0 + $1.cost }
    return VStack(alignment: .leading, spacing: 8) {
      if selected != nil || project != nil {
        Button {
          if selected != nil {
            archiveDay = ""
            versions = [:]
            selected = nil
            editing = false
            failed = false
          } else {
            project = nil
          }
        } label: {
          Label(selected == nil ? "Projects" : project ?? "Tasks", systemImage: "chevron.left")
            .lineLimit(1)
        }.foregroundStyle(accent)
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if let selected, let group = tasks.first(where: { $0.id == selected }) {
            let days = Set(
              group.charges.map(\.day)
                + group.members.filter { group.included.contains($0.id) }.map {
                  ProviderReport.key($0.end, calendar: calendar)
                }
            )
            .filter { $0.hasPrefix(day) }.sorted(by: >)
            if days.count > 1 {
              Picker("Snapshot", selection: $archiveDay) {
                Text("Whole period").tag("")
                ForEach(days, id: \.self) { Text($0).tag($0) }
              }.padding(.horizontal, 10).padding(.top, 10)
            }
            detail(snapshot(group))
          } else if mode == .project && project == nil {
            ForEach(
              projects.keys.sorted(by: { cost(projects[$0]) > cost(projects[$1]) }), id: \.self
            ) { name in
              let list = projects[name] ?? []
              Button {
                project = name
              } label: {
                entry(
                  name, "\(list.count) \(list.count == 1 ? "task":"tasks")",
                  list.flatMap(\.charges),
                  icon: Image(systemName: "folder").foregroundStyle(accent))
              }
            }
          } else {
            ForEach(shown) { item in
              let count = item.included.count
              let caption = taskCaption(item, count: count)
              Button {
                selected = item.id
                folded = []
                showModels = false
              } label: {
                entry(
                  data.rows[item.id]?.title ?? "Untitled",
                  caption, item.charges,
                  icon: logo(item.id))
              }
            }
          }
          if tasks.isEmpty {
            Text("No Agent history for this period.").padding(.vertical, 14).foregroundStyle(
              .secondary)
          }
          if rest > 0.00001 && selected == nil && project == nil {
            HStack {
              Text("Unlinked usage")
              Spacer()
              Text(money(rest))
            }
            .padding(12).foregroundStyle(.secondary).help(
              "Costs without a matching Agent session, including earlier history.")
          }
        }
      }.id(selected ?? project ?? mode.rawValue).background(
        .white.opacity(0.032), in: RoundedRectangle(cornerRadius: 14))
      Text("≥ Partial   ·   — Unlinked   ·   API equivalent").font(
        .system(size: 9)
      ).foregroundStyle(.secondary)
    }.buttonStyle(.plain).font(.system(size: 11)).frame(maxWidth: .infinity, maxHeight: .infinity)
      .task(id: archiveDay) {
        let requested = archiveDay
        versions = [:]
        guard !requested.isEmpty else { return }
        let saved = await Task.detached { try? WorkLedger().versions(requested) }.value
        if !Task.isCancelled { versions = saved ?? [:] }
      }
  }
  private func taskCaption(_ item: Group, count: Int) -> String {
    let people = "\(count) \(count==1 ? "agent":"agents")"
    guard let elapsed = item.elapsed else { return people }
    let span = Int(elapsed)
    let duration =
      span >= 3600 ? "\(span/3600)h \(span/60%60)m" : span < 60 ? "\(span)s" : "\(span/60)m"
    let time = item.latest.formatted(
      date: day.count == 10 ? .omitted : .abbreviated, time: .shortened)
    return "\(time)  ·  \(people)  ·  \(duration)"
  }
  private func snapshot(_ group: Group) -> Group {
    guard !archiveDay.isEmpty else { return group }
    let ids = Set(group.members.map(\.id))
    let rows = group.members.map { row -> WorkRow in
      guard var saved = versions[row.id] else { return row }
      if row.id == group.id || !ids.contains(saved.parent ?? "") { saved.parent = row.parent }
      return saved
    }
    return Group.scope(
      id: group.id, rows: rows, parts: group.charges.filter { $0.day == archiveDay },
      period: Group.period(archiveDay, calendar: calendar)) ?? group
  }

  private func cost(_ list: [Group]?) -> Double { list?.reduce(0) { $0 + $1.cost } ?? 0 }
  private func amount(_ parts: [Charge]) -> String {
    guard !parts.isEmpty else { return "—" }
    return money(parts.reduce(0) { $0 + $1.amount })
  }
  private func entry(_ title: String, _ subtitle: String, _ parts: [Charge], icon: some View)
    -> some View
  {
    HStack(spacing: 10) {
      icon.frame(width: 20)
      VStack(alignment: .leading, spacing: 5) {
        Text(title).fontWeight(.medium).lineLimit(1).help(title)
        Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 0)
      Text(amount(parts)).foregroundStyle(accent).monospacedDigit()
      Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.secondary)
    }.padding(12).contentShape(Rectangle()).overlay(alignment: .bottom) {
      Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.leading, 42)
    }
  }
  private func save(_ id: String) {
    Task {
      do {
        try await assign(id, draft)
        editing = false
        failed = false
        project = nil
      } catch { failed = true }
    }
  }
  @ViewBuilder private func detail(_ group: Group) -> some View {
    let prices = Dictionary(grouping: group.charges, by: \.model)
    HStack {
      if editing {
        TextField("Project · blank for automatic", text: $draft).textFieldStyle(.plain)
          .onSubmit { save(group.id) }
        Button("Save") { save(group.id) }
        Button("Cancel") { editing = false }
      } else {
        Button {
          draft = projectOf(group)
          editing = true
          failed = false
        } label: {
          HStack {
            Text(projectOf(group)).lineLimit(1)
            Image(systemName: "pencil")
          }
        }.help("Set a project for this team. Clear to restore automatic classification.")
      }
      Spacer()
      Text(
        "Team  "
          + (group.partial && !group.charges.isEmpty
            ? "≥" : "") + amount(group.charges)
      ).monospacedDigit()
    }.foregroundStyle(accent).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
    if failed { Text("Could not save project").foregroundStyle(.orange) }

    let all = group.tree().filter { !$0.context }
    let counts = Dictionary(grouping: all, by: { $0.depth }).mapValues(\.count)
    HStack(spacing: 7) {
      ForEach(counts.keys.sorted(), id: \.self) { depth in
        let n = counts[depth] ?? 0
        Text("\(n) " + level(depth, n)).foregroundStyle(color(depth))
      }
      Spacer(minLength: 0)
      Button {
        showModels.toggle()
      } label: {
        HStack(spacing: 4) {
          Text("Models")
          Image(systemName: showModels ? "chevron.up" : "chevron.down").font(
            .system(size: 8, weight: .semibold))
        }.padding(.vertical, 4).padding(.horizontal, 7).background(
          .white.opacity(0.065), in: Capsule())
      }.foregroundStyle(accent)
    }.font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
      .padding(.horizontal, 12).padding(.bottom, 8)
    if showModels {
      ForEach(prices.keys.sorted(), id: \.self) { name in
        HStack {
          Text(name)
          Spacer()
          Text(amount(prices[name] ?? []))
        }.foregroundStyle(.secondary).padding(.horizontal, 12).padding(.bottom, 6)
      }
    }
    Divider()
    let charges = Dictionary(grouping: group.charges, by: \.id)
    ForEach(group.tree(folded: folded)) { node in
      treeRow(node, parts: charges[node.id] ?? [])
    }
  }

  private func level(_ depth: Int, _ n: Int) -> String {
    switch depth {
    case 0: return n == 1 ? "lead" : "leads"
    case 1: return n == 1 ? "child" : "children"
    case 2: return n == 1 ? "grandchild" : "grandchildren"
    default: return "L\(depth+1)"
    }
  }
  private func color(_ depth: Int) -> Color {
    switch depth {
    case 0: return accent
    case 1: return Color(red: 0.56, green: 0.80, blue: 0.74)
    default: return Color(red: 0.68, green: 0.72, blue: 0.95)
    }
  }
  private func treeRow(_ node: Group.Node, parts: [Charge]) -> some View {
    let tone = node.context ? Color.secondary : color(node.depth)
    let branch = node.children > 0
    let collapsed = folded.contains(node.id)
    let x = CGFloat(min(node.depth, 6)) * 21
    let title = node.row.title
    let summary = node.row.summary
    let subtitle = summary.isEmpty || summary == title ? node.row.model : summary
    return Button {
      guard branch else { return }
      if !folded.insert(node.id).inserted { folded.remove(node.id) }
    } label: {
      HStack(spacing: 8) {
        logo(node.id).frame(width: 24, height: 24)
          .background(tone.opacity(0.10), in: Circle())
          .overlay(Circle().stroke(tone.opacity(node.depth == 0 ? 0.75 : 0.30), lineWidth: 1))
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 4) {
            Text(title).font(
              .system(
                size: node.depth == 0 ? 12 : 11, weight: node.depth == 0 ? .semibold : .medium)
            ).lineLimit(1)
            if branch {
              Image(systemName: collapsed ? "chevron.right" : "chevron.down").font(
                .system(size: 8, weight: .bold)
              ).foregroundStyle(tone)
              if collapsed {
                Text("+\(node.children)").font(.system(size: 9)).foregroundStyle(tone)
              }
            }
          }
          HStack(spacing: 5) {
            Text(node.role).foregroundStyle(tone).fontWeight(.medium).fixedSize()
            Text(node.context ? "Outside period" : subtitle).foregroundStyle(.secondary).lineLimit(
              1)
          }.font(.system(size: 9.5))
        }
        Spacer(minLength: 0)
        if !node.context {
          Text(amount(parts)).monospacedDigit().foregroundStyle(
            parts.isEmpty ? Color.secondary : accent)
        }
      }.padding(.leading, 11 + x).padding(.trailing, 12).frame(height: 47)
        .background(alignment: .leading) {
          Canvas { ctx, size in
            let mid = size.height / 2
            let height = size.height
            var path = Path()
            for i in 0..<min(node.depth, 6) {
              let rail = CGFloat(23 + i * 21)
              let last = i == min(node.depth, 6) - 1
              if node.rails[i] {
                path.move(to: CGPoint(x: rail, y: 0))
                path.addLine(to: CGPoint(x: rail, y: height))
              }
              if last {
                path.move(to: CGPoint(x: rail, y: 0))
                path.addLine(to: CGPoint(x: rail, y: mid - 6))
                path.addQuadCurve(
                  to: CGPoint(x: rail + 6, y: mid), control: CGPoint(x: rail, y: mid))
                path.addLine(to: CGPoint(x: rail + 9, y: mid))
              }
            }
            if branch && !collapsed {
              path.move(to: CGPoint(x: 23 + x, y: mid + 12))
              path.addLine(to: CGPoint(x: 23 + x, y: height))
            }
            ctx.stroke(path, with: .color(accent.opacity(0.4)), lineWidth: 1)
          }.allowsHitTesting(false)
        }.background(node.depth == 0 ? accent.opacity(0.07) : Color.clear)
        .opacity(node.context ? 0.65 : 1).contentShape(Rectangle())
    }.help([title, summary, node.row.model, node.row.end.formatted()].joined(separator: "\n"))
      .accessibilityLabel(
        "\(node.role), \(title), " + (node.context ? "Outside period" : amount(parts))
      )
      .accessibilityValue(branch ? (collapsed ? "Collapsed" : "Expanded") : "")
  }
}
