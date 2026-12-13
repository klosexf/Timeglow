#!/bin/bash
# Build a signed DMG + signed Sparkle feed. Does not publish or install anything.
set -euo pipefail
umask 022
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
derived="${TIMEGLOW_DERIVED_DIR:-${TMPDIR:-/tmp}/timeglow-release}"
out="${1:?Pass a new output directory for this release}"
mkdir -p "$out"
test ! -e "$out/appcast.xml"
xcrun xcodebuild -project Timeglow.xcodeproj -scheme Timeglow -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" -disableAutomaticPackageResolution build
tools="$derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
work=$(mktemp -d "${TMPDIR:-/tmp}/timeglow-distribution.XXXXXXXX")
mkdir "$work/volume"
app="$work/volume/Timeglow.app"
ditto "$derived/Build/Products/Release/Timeglow.app" "$app"
bash scripts/sign-release-app.sh "$app"
plist="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
build=$(plutil -extract CFBundleVersion raw -o - "$plist")
account=$(plutil -extract CFBundleIdentifier raw -o - "$plist")
minimum=$(plutil -extract LSMinimumSystemVersion raw -o - "$plist")
test "$account" = com.xiaofengchen.Timeglow
[[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ && "$build" =~ ^[0-9]+$ ]]
test "$("$tools/generate_keys" --account "$account" -p)" = "$(plutil -extract SUPublicEDKey raw -o - "$plist")"
for key in SUVerifyUpdateBeforeExtraction SURequireSignedFeed SUEnableInstallerLauncherService; do
    test "$(plutil -extract "$key" raw -o - "$plist")" = true
done
for key in SUEnableAutomaticChecks SUAutomaticallyUpdate; do
    test "$(plutil -extract "$key" raw -o - "$plist")" = false
done
ln -s /Applications "$work/volume/Applications"
name="Timeglow-$version.dmg"
dmg="$out/$name"
feed="$out/appcast.xml"
test ! -e "$dmg"
hdiutil create -volname "Timeglow $version" -fs HFS+ -srcfolder "$work/volume" -format UDZO -imagekey zlib-level=9 "$dmg"
hdiutil verify "$dmg"
signature=$("$tools/sign_update" --account "$account" -p "$dmg")
cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Timeglow</title>
    <item>
      <title>Timeglow $version</title>
      <link>https://github.com/klosexf/Timeglow/releases/tag/v$version</link>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/klosexf/Timeglow/releases/download/v$version/$name" type="application/octet-stream" length="$(stat -f %z "$dmg")" sparkle:edSignature="$signature" />
    </item>
  </channel>
</rss>
XML
"$tools/sign_update" --account "$account" "$feed"
xcrun swift scripts/verify-update.swift "$plist" "$feed" "$dmg"
xmllint --noout "$feed"
shasum -a 256 "$dmg" "$feed"
echo "Staging directory: $work"
