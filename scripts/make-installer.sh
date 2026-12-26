#!/bin/bash
# Builds build/AI-Work.pkg, an installer for both kinds of Mac. It isn't signed: that needs a paid Apple Developer account.
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS="${ARCHS:-arm64 x86_64}" ./scripts/make-app-bundle.sh
APP="build/AI Work.app"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
PACKAGE_ID="$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist").pkg"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/root"
ditto "$APP" "$WORK/root/AI Work.app"

# By default the installer looks for a copy of the app anywhere on the Mac and replaces that one instead.
pkgbuild --quiet --analyze --root "$WORK/root" "$WORK/components.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$WORK/components.plist"

pkgbuild --quiet --root "$WORK/root" --component-plist "$WORK/components.plist" --scripts Resources/installer/scripts \
    --install-location /Applications --identifier "$PACKAGE_ID" --version "$VERSION" "$WORK/app.pkg"
sed -e "s/__PACKAGE_ID__/${PACKAGE_ID}/g" -e "s/__VERSION__/${VERSION}/g" Resources/installer/distribution.xml > "$WORK/distribution.xml"
productbuild --quiet --distribution "$WORK/distribution.xml" --package-path "$WORK" build/AI-Work.pkg
echo "Built build/AI-Work.pkg ($VERSION)"
