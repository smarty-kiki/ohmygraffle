#!/usr/bin/env bash
set -euo pipefail

# Build a universal, ad-hoc signed Release of OhMyGraffle and package release artifacts.
# Usage: scripts/build-release.sh [version]
# Artifacts are written to dist/.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="${1:-}"
if [[ -z "$VERSION" ]]; then
  VERSION="$(grep -m1 'MARKETING_VERSION = ' OhMyGraffle.xcodeproj/project.pbxproj | sed -E 's/.*= ([^;]+);/\1/' | tr -d ' ')"
fi
VERSION="${VERSION#v}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]]; then
  echo "error: invalid version '$VERSION'" >&2
  exit 1
fi
BUILD_NUMBER="${BUILD_NUMBER:-1}"

BUILD_DIR="$ROOT/build/release"
DERIVED_DATA="$BUILD_DIR/DerivedData"
DIST_DIR="$ROOT/dist"
APP_NAME="OhMyGraffle"
APP="$DERIVED_DATA/Build/Products/Release/$APP_NAME.app"
DMG_NAME="${APP_NAME}-${VERSION}-macOS-universal.dmg"
ZIP_NAME="${APP_NAME}-${VERSION}-macOS-universal.zip"

rm -rf "$BUILD_DIR" "$DIST_DIR"
mkdir -p "$BUILD_DIR" "$DIST_DIR"

echo "==> Running Core tests"
(cd Core && swift test)

echo "==> Building $APP_NAME $VERSION (Release, arm64 + x86_64)"
xcodebuild \
  -project OhMyGraffle.xcodeproj \
  -scheme OhMyGraffle \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED_DATA" \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="-" \
  DEVELOPMENT_TEAM="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=YES \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  clean build | tee "$BUILD_DIR/xcodebuild.log" | tail -n 30

[[ -d "$APP" ]] || { echo "error: app not found at $APP" >&2; exit 1; }

ACTUAL_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ACTUAL_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/$APP_NAME" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
echo "==> Built $APP_NAME $ACTUAL_VERSION ($ACTUAL_BUILD), architectures: $ARCHS"
[[ "$ACTUAL_VERSION" == "$VERSION" ]] || { echo "error: version mismatch ($ACTUAL_VERSION != $VERSION)" >&2; exit 1; }
[[ "$ARCHS" == *"arm64"* && "$ARCHS" == *"x86_64"* ]] || { echo "error: expected universal binary, got: $ARCHS" >&2; exit 1; }
codesign --verify --deep --strict "$APP"
echo "==> Code signature verified (ad-hoc)"

# Zip archive (preserves bundle structure and symlinks).
echo "==> Creating zip"
ditto -c -k --keepParent "$APP" "$DIST_DIR/$ZIP_NAME"

# Disk image with Applications symlink for drag-to-install.
echo "==> Creating dmg"
STAGING="$BUILD_DIR/dmg-staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DIST_DIR/$DMG_NAME" >/dev/null

# Checksums.
echo "==> Writing SHA256SUMS.txt"
(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt
)

echo "==> Release artifacts in $DIST_DIR"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS.txt"
