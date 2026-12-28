#!/bin/bash
# Builds "build/Dozebot.app" from the SwiftPM product and signs it. No paid Apple Developer account is needed.
# ARCHS="arm64 x86_64" builds for both kinds of Mac (needs Xcode). The default is only this one.
# Uses an "Apple Development" certificate if there is one, otherwise signs ad hoc. SIGN_IDENTITY overrides it.
set -euo pipefail
cd "$(dirname "$0")/.."

# The app was called AI Work before 0.3.0. With another id, macOS would forget its settings and permissions.
BUNDLE_ID="${BUNDLE_ID:-io.github.aiwork.app}"
VERSION="${VERSION:-0.3.0}"

FLAGS=(-c release)
for arch in ${ARCHS:-}; do FLAGS+=(--arch "$arch"); done
swift build "${FLAGS[@]}" --product Dozebot
BIN_DIR="$(swift build "${FLAGS[@]}" --show-bin-path)"

APP="build/Dozebot.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Dozebot" "$APP/Contents/MacOS/Dozebot"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
sed -e "s/__BUNDLE_ID__/${BUNDLE_ID}/g" -e "s/__VERSION__/${VERSION}/g" Resources/Info.plist > "$APP/Contents/Info.plist"

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed as \"${IDENTITY:-ad hoc}\")"
