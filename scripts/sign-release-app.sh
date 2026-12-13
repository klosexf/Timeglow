#!/bin/bash
# Resign Sparkle inside-out when distributing a Release build without Xcode Export.
set -euo pipefail
app="${1:?Pass a staged copy of the signed Release app}"
app=$(cd "$app" && pwd)
test ! -e "$app/Contents/MacOS/Timeglow.debug.dylib"
framework="$app/Contents/Frameworks/Sparkle.framework"
helpers="$framework/Versions/B"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/timeglow-sign.XXXXXXXX")
(cd "$tmp" && codesign --display --extract-certificates "$app")
identity=$(shasum -a 1 "$tmp/codesign0" | awk '{print $1}')
test -n "$identity"
codesign -d --entitlements :- "$app" > "$tmp/app.plist" 2>/dev/null
if /usr/libexec/PlistBuddy -c "Print :com.apple.security.get-task-allow" "$tmp/app.plist" 2>/dev/null | grep -q true; then
    echo "Refusing to sign a debuggable build." >&2
    exit 1
fi
sign=(codesign --force --sign "$identity" --options runtime --timestamp=none)
"${sign[@]}" "$helpers/XPCServices/Installer.xpc"
"${sign[@]}" --preserve-metadata=entitlements "$helpers/XPCServices/Downloader.xpc"
"${sign[@]}" "$helpers/Autoupdate"
"${sign[@]}" "$helpers/Updater.app"
"${sign[@]}" "$framework"
"${sign[@]}" --entitlements "$tmp/app.plist" "$app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements :- "$app" 2>/dev/null | cmp - "$tmp/app.plist"
