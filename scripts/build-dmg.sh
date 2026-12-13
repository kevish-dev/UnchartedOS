#!/bin/bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/unchartedos-dmg.XXXXXX")"
trap 'rm -rf "$temp_dir"' EXIT
stage_dir="$temp_dir/stage"
mkdir "$stage_dir"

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
codesign --force --sign - "$app/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

ln -s /Applications "$stage_dir/Applications"
cp "$repo_dir/LICENSE-Atoll" "$stage_dir/LICENSE-Atoll.txt"

for package in swift-srp big-num swift-crypto swift-asn1; do
  sources="$temp_dir/build/SourcePackages/checkouts/$package"
  notices="$stage_dir/Third-Party Licenses/$package"
  mkdir -p "$notices"
  for file in "$sources"/LICENSE* "$sources"/NOTICE*; do
    if [ -f "$file" ]; then cp "$file" "$notices/"; fi
  done
done

version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
name="UnchartedOS-$version-arm64-$(date +%Y%m%d-%H%M%S).dmg"
dmg="$temp_dir/$name"
hdiutil create -srcfolder "$stage_dir" -volname UnchartedOS -fs HFS+ -format UDZO "$dmg"
hdiutil verify "$dmg"

destination="$HOME/Downloads/$name"
if [ -e "$destination" ]; then
  printf 'DMG already exists at %s\n' "$destination" >&2
  exit 1
fi
mv "$dmg" "$destination"
printf 'DMG created at %s\n' "$destination"
open -R "$destination"
