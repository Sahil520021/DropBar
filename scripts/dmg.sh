#!/bin/bash
# Build in isolation so packaging cannot replace a developer's running app.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# != 2 || ! ${1:-} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! ${2:-} =~ ^[1-9][0-9]*$ ]]; then
  echo "Usage: $0 <version, e.g. 0.1.0> <positive build number>" >&2
  exit 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/DropBar.XXXXXXXX")"
mount="$work/mount"
mounted=0
cleanup() {
  # Never walk into a mounted image if detach fails.
  if (( mounted )); then
    hdiutil detach "$mount" -quiet || return 1
  fi
  rm -rf "$work"
}
trap cleanup EXIT

DROPBAR_VERSION="$1" DROPBAR_BUILD_NUMBER="$2" DROPBAR_UNIVERSAL=1 \
  DROPBAR_BUILD_DIR="$work/build" ./scripts/build.sh release

mkdir "$work/volume"
ditto --noextattr --noqtn "$work/build/DropBar.app" "$work/volume/DropBar.app"
ln -s /Applications "$work/volume/Applications"
hdiutil create -volname DropBar -fs HFS+ -format UDZO -srcfolder "$work/volume" "$work/DropBar.dmg"
hdiutil verify "$work/DropBar.dmg"
hdiutil attach "$work/DropBar.dmg" -readonly -nobrowse -mountpoint "$mount"
mounted=1

app="$mount/DropBar.app"
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/DropBar"
if [[ "$(readlink "$mount/Applications")" != /Applications || ! -x "$binary" ]]; then
  echo "Missing Applications shortcut or DropBar executable" >&2
  exit 1
fi
check_plist() {
  if [[ "$(plutil -extract "$1" raw "$plist")" != "$2" ]]; then
    echo "Incorrect $1 in packaged application. Expected $2" >&2
    exit 1
  fi
}
check_plist CFBundleIdentifier com.shiftora.dropbar
check_plist CFBundleExecutable DropBar
check_plist CFBundleShortVersionString "$1"
check_plist CFBundleVersion "$2"
lipo "$binary" -verify_arch arm64
lipo "$binary" -verify_arch x86_64
cmp LICENSE "$app/Contents/Resources/LICENSE"
codesign --verify --strict --all-architectures "$app"
hdiutil detach "$mount"
mounted=0

(cd "$work" && shasum -a 256 DropBar.dmg > DropBar.dmg.sha256)
mkdir -p dist
mv "$work/DropBar.dmg" "$work/DropBar.dmg.sha256" dist/
(cd dist && shasum -a 256 -c DropBar.dmg.sha256)
