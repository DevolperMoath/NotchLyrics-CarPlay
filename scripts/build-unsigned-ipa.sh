#!/usr/bin/env bash
# Build on an Apple-hosted or GitHub-hosted macOS machine using the iOS SDK.
# No Apple account, certificate, push entitlement, GitHub secret or client secret is required.
# The resulting IPA must be signed with the user's own Apple ID before installation.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
PROJECT="$ROOT/NotchLyrics.xcodeproj"
DERIVED="$ROOT/.build-ipa"
OUT="$ROOT/artifacts"
STAGE="$DERIVED/ipa"
IPA="$OUT/NotchLyrics-unsigned.ipa"

if [[ "$(uname -s)" != Darwin ]]; then
  echo "This script must run on a macOS runner with Xcode installed." >&2
  exit 1
fi

xcodebuild -version
xcodebuild -showsdks
IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-version)"
if (( ${IOS_SDK%%.*} < 26 )); then
  echo "An iOS SDK version of at least 26 is required (found $IOS_SDK)." >&2
  exit 1
fi

rm -rf "$DERIVED"
mkdir -p "$OUT" "$STAGE/Payload"
rm -f "$IPA"

# Build a physical-device binary, not a simulator build.
xcodebuild \
  -project "$PROJECT" \
  -scheme NotchLyrics \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  ONLY_ACTIVE_ARCH=NO \
  build

APP="$DERIVED/Build/Products/Release-iphoneos/NotchLyrics.app"
EXT="$APP/PlugIns/NotchLyricsWidget.appex"
test -d "$APP"
test -d "$EXT"
test -f "$APP/NotchLyrics"
test -f "$EXT/NotchLyricsWidget"

# Validate the compiled package and the embedded WidgetKit extension.
APP_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
EXT_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$EXT/Info.plist")"
[[ "$EXT_ID" == "$APP_ID".* ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :NSSupportsLiveActivities' "$APP/Info.plist")" == true ]]
xcrun lipo -verify_arch arm64 "$APP/NotchLyrics"
xcrun lipo -verify_arch arm64 "$EXT/NotchLyricsWidget"

# Preserve the app/extension hierarchy and resources. The installer will sign both.
ditto "$APP" "$STAGE/Payload/NotchLyrics.app"
(
    cd "$STAGE"
    /usr/bin/zip -q -r -y "$IPA" Payload
)
unzip -tq "$IPA"
test -s "$IPA"
echo "Unsigned device IPA: $IPA"
