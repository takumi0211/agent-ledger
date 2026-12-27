#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
swiftc -parse-as-library Sources/TokenLedger/{WorkLedger,TaskGroup}.swift scripts/TaskPeriodChecks.swift -o "$build_dir/check"
"$build_dir/check" "$@"
