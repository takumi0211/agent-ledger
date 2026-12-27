#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
for app in build/Agent.app "build/Token Ledger.app"; do
  [[ -d "$app" ]] || { echo "Build first with ./build.sh" >&2; exit 1; }
  codesign --verify --deep --strict "$app"
done
open build/Agent.app "build/Token Ledger.app"
