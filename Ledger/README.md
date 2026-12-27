# Token Ledger in Agent Ledger

Build both apps from the [suite root](../README.md). The pinned engine patch is in [patches/codexbar.patch](patches/codexbar.patch).

## Agent summaries

The local build reads usage-only Luna receipts from `~/Library/Application Support/Agent/LunaUsage` alongside Codex history. A request can cover several tasks. Older summary timestamps from `Agent/LunaLegacyDates.json` appear separately by period and do not affect cost or token totals.

## Project and task history

**Task** lists each team once under its lead alongside standalone tasks. Children and grandchildren appear only in the team detail. Select a team to inspect the recorded tree and each session’s own cost. **Models** expands the model subtotals. Lead, child and grandchild counts include each session once if its last event or a recorded charge falls in the selected period. Context rows connect active descendants to ancestors outside the period and do not contribute to the count, cost or partial indicator. Folding branches does not change the totals. Run `bash scripts/check-task-periods.sh` to check period and tree behavior. Expand a branch with its chevron. For teams spanning multiple days, use Snapshot to select a date. Use the pencil to override the team project. Clearing the field restores automatic classification.

Agent and Token Ledger share a local SQLite database at `~/Library/Application Support/AgentLedger/work-v1.sqlite`. It contains task and parent IDs, labels, model, project, timestamps, summaries, daily snapshots, cost estimates and recent quota observations. Agent retains the last observation per local day. Older or missing observations may only have the latest known metadata. Closing both apps and removing the AgentLedger directory resets this index and manual project overrides. Native history remains separate.

Individual amounts reflect recorded API equivalents, rounded for display after aggregation. Codex amounts allocate the native model and tier subtotal by estimated relative input, cache and output cost. Long-context and provider-specific pricing may affect individual shares. Claude uses priced request rows. Antigravity reuses the bundled reader on individual conversation databases. Unlinked amounts stay separate, including older usage, imports and unsupported histories. The cache schema is local to this pinned build. The rate uses up to ten minutes of native daily total changes and resets after gaps, corrections and midnight. Quota predictions require five minutes of fresh usage in one reset window and appear only if the limit is projected to run out before reset.
