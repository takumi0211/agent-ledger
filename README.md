# Agent Ledger

[![macOS checks](https://github.com/takumi0211/agent-ledger/actions/workflows/macos.yml/badge.svg)](https://github.com/takumi0211/agent-ledger/actions/workflows/macos.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Follow an AI task from its first tool call to its team's estimated cost. Agent Ledger pairs two macOS menu bar apps through a shared local history.

<p align="center">
  <img src="Agent/docs/team.png" width="560" alt="Agent showing a live team with nested workers">
  <img src="docs/team-cost.png" width="242" alt="Token Ledger showing the cost tree for the same task">
</p>
<p align="center"><sub>Example data. Release preparation costs $12 across five sessions. Quality assurance adds $8, bringing today’s total to $20.</sub></p>

**Agent** shows running tasks, approval requests and delegation across Claude Code, Codex and Antigravity. Hover over a node for its cost, or select it to inspect token counts and cache reuse.

**Token Ledger** groups recorded spending by model, project and task. Open a task to see its lead, children and grandchildren. Team costs include each linked session once. A standalone task has its own row.

## Where the $20 went

<p align="center">
  <img src="Agent/docs/approval.png" width="560" alt="Database migration costs $4 with 120k input, 1.08M cached and 48k output tokens">
  <img src="docs/model-cost.png" width="242" alt="Daily spending by provider and remaining quota for each reset window">
</p>

The **$4** database migration is part of the **$12** release team. Its 1.08M cached tokens and 120k uncached input tokens give a **90% cache hit rate**. It generated 48k output tokens.

The same day grouped by provider comes to **$11 for Codex**, **$6 for Claude Code** and **$3 for Antigravity**. The bars show remaining quota in each provider’s own reset window, independent of the dollar estimates.

## Get started

Use macOS 15 or later with Swift 6.2 or later, Python 3, Git and Homebrew. The first build downloads pinned [CodexBar](https://github.com/steipete/CodexBar) source and its dependencies. Allow several minutes.

```sh
brew install zstd
git clone https://github.com/takumi0211/agent-ledger.git
cd agent-ledger
./build.sh
./start.sh
```

The build creates two locally signed bundles in `build/`. To install, quit any existing copies, then move **Agent.app** and **Token Ledger.app** into the same Applications folder. Right-click either menu bar item to open the other app. Both can run independently. Avoid running the standalone and integrated copies of the same app together.

If your default compiler is older, set `SWIFT_TOOLCHAIN` to the root of a Swift 6.2 toolchain for the CodexBar build. The app targets use the selected system toolchain.

## Explore a team

1. Start a supported coding session. Agent polls local records every five seconds. Use the [delegation guide](Agent/docs/delegation.md) to link new CLI workers across providers.
2. Open **Task** in Token Ledger. Only the top-level thread and standalone tasks appear in the list. Expand a team and choose **Models** to see its breakdown. The first cost refresh can take a minute or longer.
3. Switch between **Today**, **Month** and **All**. A session counts once if it has a recorded charge or last event in the period. Dimmed ancestors provide context only. Use **Snapshot** to inspect a recorded day.
4. Use the pencil to assign a project. Clear the field to restore automatic classification. Project labels can come from a workspace, a majority of named workers or optional Luna summaries.

## What the numbers mean

Dollar amounts are API-equivalent estimates. Subscription billing and quota windows are separate. The display rounds after summing. **≥** indicates incomplete coverage and **—** means no linked value.

- **Self** covers one session. **Team** includes its descendants, even when folded.
- **Cost/h** uses up to ten minutes of changes in native daily spending. It waits for two fresh readings. A depletion forecast requires five minutes of quota observations in the same reset window.
- Codex session costs allocate daily model and service-tier totals using input, cache and output weights. Claude uses priced request rows. Antigravity uses the bundled reader for each linked conversation. Unlinked usage stays separate. See [accounting details](Ledger/README.md).

## Privacy

The apps use local session logs and existing provider sign-ins. Quota checks can contact providers. The shared SQLite index in `~/Library/Application Support/AgentLedger/` retains titles, project labels, summaries, relationships, daily snapshots and cost data beyond the live view. Token Ledger also caches usage history in `~/Library/Application Support/TokenLedger/`. Treat both directories as private.

Luna is **off by default**. Enabling it sends masked task excerpts and tool names through the authenticated Codex CLI, consumes quota and saves usage receipts locally. Review [data sources and retention](Agent/docs/reference.md) before enabling it. Some controls and summaries are in Japanese.

## Development

Run `./test.sh` for fixture tests without model calls. The two apps use the same [SQLite contract](Ledger/Sources/TokenLedger/WorkLedger.swift) through a source symlink. Keep that link intact when checking out the repository. See the [Agent guide](Agent/README.md) and [Ledger guide](Ledger/README.md).

Prefer a standalone app? The original [Agent Monitor](https://github.com/takumi0211/agent-monitor) and [Token Ledger](https://github.com/takumi0211/Token-Ledger) remain available separately.

## License

[MIT](LICENSE) © 2026 takumi0211. This independent project includes a patch for CodexBar and provider icons. See the [upstream license](Ledger/ThirdParty/CodexBar-LICENSE), [third-party notices](Ledger/ThirdParty/NOTICES.txt) and [icon provenance](Ledger/Assets/provenance.json). Provider names and marks belong to their respective owners.
