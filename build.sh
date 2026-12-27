#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
for tool in brew swiftc python3; do
  command -v "$tool" >/dev/null || { echo "Missing $tool. See README.md." >&2; exit 1; }
done
test -f "$(brew --prefix zstd)/lib/libzstd.1.dylib" || { echo "Run brew install zstd" >&2; exit 1; }
mkdir -p build
if ps -ax -o comm= | grep -F "$PWD/build/" | grep -E '/(Agent|TokenLedger)$' >/dev/null; then
  echo "Quit the running build before updating." >&2
  exit 1
fi
bash Agent/build.sh "$PWD/build"
zsh Ledger/scripts/build.sh
stage=$(mktemp -d "$PWD/build/.ledger.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto "Ledger/build/Token Ledger.app" "$stage/Token Ledger.app"
codesign --verify --strict --deep "$stage/Token Ledger.app"
target="$PWD/build/Token Ledger.app"
if [[ -e "$target" ]]; then
  [[ "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == dev.tkmsod2375.TokenLedger ]] || exit 1
  mv "$target" "$stage/previous.app"
fi
if ! mv "$stage/Token Ledger.app" "$target"; then
  if [[ -d "$stage/previous.app" ]]; then trap - EXIT; mv "$stage/previous.app" "$target"; fi
  exit 1
fi
echo "Run ./start.sh to open both menu bar apps."
