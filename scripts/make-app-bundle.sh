#!/bin/bash
# Builds "build/AI Work.app" from the SwiftPM product and signs it. No paid Apple Developer account is needed.
# Uses an "Apple Development" certificate if there is one, otherwise signs ad hoc. SIGN_IDENTITY overrides it.
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="${BUNDLE_ID:-io.github.aiwork.app}"
VERSION="${VERSION:-0.2.0}"

swift build -c release --product AIWork
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/AI Work.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/AIWork" "$APP/Contents/MacOS/AIWork"
sed -e "s/__BUNDLE_ID__/${BUNDLE_ID}/g" -e "s/__VERSION__/${VERSION}/g" Resources/Info.plist > "$APP/Contents/Info.plist"

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed as \"${IDENTITY:-ad hoc}\")"
