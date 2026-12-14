#!/bin/bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/unchartedos-dmg.XXXXXX")"
stage_dir="$temp_dir/stage"
mount_dir="$temp_dir/mounted"
mounted=false
cleanup() {
  if "$mounted"; then
    hdiutil detach -quiet "$mount_dir" || return
  fi
  rm -rf "$temp_dir"
}
trap cleanup EXIT
mkdir "$stage_dir" "$mount_dir"

xcodebuild \
  -project "$repo_dir/UnchartedOS.xcodeproj" \
  -scheme UnchartedOS \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$temp_dir/build" \
  CODE_SIGNING_ALLOWED=NO \
  build

app="$stage_dir/UnchartedOS.app"
ditto "$temp_dir/build/Build/Products/Release/UnchartedOS.app" "$app"
licenses="$app/Contents/Resources/Third-Party Licenses"
mkdir -p "$licenses"
cp "$repo_dir/LICENSE-Atoll" "$licenses/LICENSE-Atoll.txt"

for package in swift-srp big-num swift-crypto swift-asn1; do
  sources="$temp_dir/build/SourcePackages/checkouts/$package"
  notices="$licenses/$package"
  mkdir -p "$notices"
  for file in "$sources"/LICENSE* "$sources"/NOTICE*; do
    if [ -f "$file" ]; then cp "$file" "$notices/"; fi
  done
done

codesign --force --sign - "$app/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

ln -s /Applications "$stage_dir/Applications"
mkdir "$stage_dir/.background"
xcrun swift "$repo_dir/scripts/dmg-background.swift" "$stage_dir/.background/Installer.png"

version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
name="UnchartedOS-$version-arm64-$(date +%Y%m%d-%H%M%S).dmg"
dmg="$temp_dir/$name"
writable_dmg="$temp_dir/layout.dmg"
hdiutil create -srcfolder "$stage_dir" -volname UnchartedOS -fs HFS+ -format UDRW "$writable_dmg"
hdiutil attach -readwrite -noautoopen -mountpoint "$mount_dir" "$writable_dmg"
mounted=true
osascript "$repo_dir/scripts/dmg-layout.applescript" "$mount_dir"
for attempt in {1..10}; do
  if [ -s "$mount_dir/.DS_Store" ]; then break; fi
  sleep 1
done
if [ ! -s "$mount_dir/.DS_Store" ]; then
  printf 'Finder did not save the installer layout.\n' >&2
  exit 1
fi
hdiutil detach "$mount_dir"
mounted=false
hdiutil convert "$writable_dmg" -format UDZO -o "$dmg"
hdiutil verify "$dmg"

destination="$HOME/Downloads/$name"
if [ -e "$destination" ]; then
  printf 'DMG already exists at %s\n' "$destination" >&2
  exit 1
fi
mv "$dmg" "$destination"
printf 'DMG created at %s\n' "$destination"
open -R "$destination"
