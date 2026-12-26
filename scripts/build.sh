#!/bin/bash
# Builds build/Poof.app.   --universal   also runs on Intel Macs (used for releases)
set -euo pipefail
cd "$(dirname "$0")/.."

archs=("$(uname -m)")
[ "${1:-}" = "--universal" ] && archs=(arm64 x86_64)

binaries=()
for arch in "${archs[@]}"; do
  args=(-c release --product Poof --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch")
  swift build "${args[@]}"
  binaries+=("$(swift build "${args[@]}" --show-bin-path)/Poof")
done

app=build/Poof.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/Poof"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
# The hardened runtime stops other programs from injecting code into Poof.
codesign --force --options runtime --entitlements Resources/Poof.entitlements --sign - "$app"
echo "Built $app"
