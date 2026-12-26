#!/bin/bash
# Installs Poof in Applications. Needs no password and changes nothing else.
#   From the web:       curl -fsSL https://raw.githubusercontent.com/volpierre/poof/main/install.sh | bash
#   From this folder:   ./install.sh
set -euo pipefail

# Everything is inside main, so a download that stops halfway runs nothing.
main() {
  local releases="https://github.com/volpierre/poof/releases/latest/download"
  local here app target
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT

  here="$(cd "$(dirname "${BASH_SOURCE[0]:-/nonexistent}")" 2>/dev/null && pwd || true)"
  if [ -n "$here" ] && [ -f "$here/Package.swift" ] && [ -x "$here/scripts/build.sh" ]; then
    xcode-select -p >/dev/null 2>&1 || { echo "Building needs Apple's free tools. Run: xcode-select --install"; exit 1; }
    echo "Building Poof (about a minute the first time)..."
    "$here/scripts/build.sh" >/dev/null
    app="$here/build/Poof.app"
  else
    echo "Downloading Poof..."
    curl --proto '=https' --tlsv1.2 -fsSL "$releases/Poof.zip" -o "$work/Poof.zip"
    curl --proto '=https' --tlsv1.2 -fsSL "$releases/Poof.zip.sha256" -o "$work/Poof.zip.sha256"
    (cd "$work" && shasum -a 256 -c Poof.zip.sha256 >/dev/null) || { echo "The download is damaged. Please try again."; exit 1; }
    ditto -xk "$work/Poof.zip" "$work"
    app="$work/Poof.app"
  fi
  codesign --verify --strict "$app" || { echo "The app is damaged, so it was not installed."; exit 1; }

  target="${POOF_DIR:-/Applications}"
  [ -w "$target" ] || target="$HOME/Applications"
  mkdir -p "$target"
  pkill -f "$target/Poof.app/Contents/MacOS/Poof" 2>/dev/null || true
  rm -rf "$target/Poof.app"
  ditto "$app" "$target/Poof.app"
  echo "Done. Poof is in $target"
  [ -n "${POOF_NO_OPEN:-}" ] || open "$target/Poof.app"
}

main
