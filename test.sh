#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash Agent/test.sh
cd Ledger
export LEDGER_ZSTD="$(brew --prefix zstd)/lib/libzstd.1.dylib"
export LEDGER_ZSTD_BIN="$(brew --prefix zstd)/bin/zstd"
bash scripts/check-task-periods.sh
swift run -c release LedgerChecks
