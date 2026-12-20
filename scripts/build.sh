#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
case "$config" in
  debug|release) ;;
  *) echo "Usage: $0 [debug|release]" >&2; exit 2 ;;
esac

out="${DROPBAR_BUILD_DIR:-$PWD/build}"
app="$out/DropBar.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
exe="$app/Contents/MacOS/DropBar"
if [[ "${DROPBAR_UNIVERSAL:-0}" == 1 ]]; then
  # Copy each slice before the next build. Some SwiftPM versions share the output path.
  for arch in arm64 x86_64; do
    ./scripts/package.sh build -c "$config" --arch "$arch" --product DropBar
    bin="$(./scripts/package.sh build -c "$config" --arch "$arch" --show-bin-path)"
    cp "$bin/DropBar" "$out/DropBar-$arch"
    lipo -verify_arch "$arch" "$out/DropBar-$arch"
  done
  lipo -create "$out/DropBar-arm64" "$out/DropBar-x86_64" -output "$exe"
else
  ./scripts/package.sh build -c "$config" --product DropBar
  bin="$(./scripts/package.sh build -c "$config" --show-bin-path)"
  cp "$bin/DropBar" "$exe"
fi

plist="$app/Contents/Info.plist"
cp Resources/Info.plist "$plist"
if [[ -n "${DROPBAR_VERSION:-}" ]]; then
  plutil -replace CFBundleShortVersionString -string "$DROPBAR_VERSION" "$plist"
  plutil -replace CFBundleVersion -string "${DROPBAR_BUILD_NUMBER:?Missing build number}" "$plist"
fi
cp LICENSE "$app/Contents/Resources/LICENSE"
swiftc -parse-as-library scripts/icon.swift Sources/DropBar/PaperMark.swift -o "$out/icon-builder"
"$out/icon-builder" "$out/DropBar.iconset"
iconutil -c icns "$out/DropBar.iconset" -o "$app/Contents/Resources/DropBar.icns"
codesign --force --sign - "$app"
codesign --verify --strict --all-architectures "$app"
echo "$app"
