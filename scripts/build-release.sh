#!/usr/bin/env bash
set -euo pipefail

# Build a universal, ad-hoc signed Release of OhMyGraffle (with bundled Agent SKILL + omg CLI)
# and package release artifacts. Usage: scripts/build-release.sh [version]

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
OMG_ZIP_NAME="${APP_NAME}-${VERSION}-macOS-universal-omg.zip"
SKILL_ZIP_NAME="${APP_NAME}-${VERSION}-ohmygraffle-skill.zip"
LATEST_DMG_NAME="${APP_NAME}-latest-macOS-universal.dmg"
LATEST_ZIP_NAME="${APP_NAME}-latest-macOS-universal.zip"
LATEST_OMG_ZIP_NAME="${APP_NAME}-latest-macOS-universal-omg.zip"
LATEST_SKILL_ZIP_NAME="${APP_NAME}-latest-ohmygraffle-skill.zip"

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

# Universal headless CLI (`omg`) built from OhMyGraffleCore.
echo "==> Building omg CLI (Release, arm64 + x86_64)"
SWIFT_SCRATCH="$BUILD_DIR/swiftpm"
(cd "$ROOT/Core" && swift build -c release --product omg --arch arm64 --arch x86_64 --scratch-path "$SWIFT_SCRATCH")
CLI_BIN_DIR="$(cd "$ROOT/Core" && swift build -c release --product omg --arch arm64 --arch x86_64 --scratch-path "$SWIFT_SCRATCH" --show-bin-path)"
CLI_BIN="$CLI_BIN_DIR/omg"
[[ -x "$CLI_BIN" ]] || { echo "error: omg CLI not found at $CLI_BIN" >&2; exit 1; }
CLI_ARCHS="$(lipo -archs "$CLI_BIN" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')"
[[ "$CLI_ARCHS" == *"arm64"* && "$CLI_ARCHS" == *"x86_64"* ]] || { echo "error: expected universal omg, got: $CLI_ARCHS" >&2; exit 1; }
codesign --force --sign - --timestamp=none "$CLI_BIN"
codesign --verify --strict "$CLI_BIN"

# Bundle SKILL + omg CLI inside the app so the one-click install prompt is self-contained.
echo "==> Bundling Agent SKILL and omg CLI into app resources"
SKILL_APP_DIR="$APP/Contents/Resources/AgentSkill/ohmygraffle"
OMG_APP_DIR="$APP/Contents/Resources/omg"
rm -rf "$SKILL_APP_DIR" "$OMG_APP_DIR"
mkdir -p "$SKILL_APP_DIR" "$OMG_APP_DIR"
ditto --norsrc --noextattr "$ROOT/skill/ohmygraffle" "$SKILL_APP_DIR"
cp "$CLI_BIN" "$OMG_APP_DIR/omg"
chmod +x "$OMG_APP_DIR/omg"

# Resources changed after Xcode's ad-hoc signing, so re-sign and verify the app bundle.
codesign --force --preserve-metadata=entitlements --sign - --timestamp=none "$APP" 2>/dev/null || codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
echo "==> App + CLI signatures verified (ad-hoc)"

# Zip archive (preserves bundle structure and symlinks).
echo "==> Creating zip"
ditto --norsrc --noextattr -c -k --keepParent "$APP" "$DIST_DIR/$ZIP_NAME"

# Disk image with Applications symlink for drag-to-install.
echo "==> Creating dmg"
STAGING="$BUILD_DIR/dmg-staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
ditto --norsrc --noextattr "$APP" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DIST_DIR/$DMG_NAME" >/dev/null

# Standalone CLI package for agents.
echo "==> Packaging omg CLI ($CLI_ARCHS)"
(cd "$CLI_BIN_DIR" && zip -q -X "$DIST_DIR/$OMG_ZIP_NAME" omg)

# Standalone SKILL package for Agent runtimes.
SKILL_STAGING="$BUILD_DIR/skill-staging"
rm -rf "$SKILL_STAGING"
mkdir -p "$SKILL_STAGING"
ditto --norsrc --noextattr "$ROOT/skill/ohmygraffle" "$SKILL_STAGING/ohmygraffle"
ditto --norsrc --noextattr -c -k --keepParent "$SKILL_STAGING/ohmygraffle" "$DIST_DIR/$SKILL_ZIP_NAME"

# Stable "latest" aliases: identical bytes under version-less names, so the website can
# link to /releases/latest/download/<name> and always get the newest release.
echo "==> Writing latest-* aliases"
cp "$DIST_DIR/$DMG_NAME" "$DIST_DIR/$LATEST_DMG_NAME"
cp "$DIST_DIR/$ZIP_NAME" "$DIST_DIR/$LATEST_ZIP_NAME"
cp "$DIST_DIR/$OMG_ZIP_NAME" "$DIST_DIR/$LATEST_OMG_ZIP_NAME"
cp "$DIST_DIR/$SKILL_ZIP_NAME" "$DIST_DIR/$LATEST_SKILL_ZIP_NAME"

# Checksums.
echo "==> Writing SHA256SUMS.txt"
(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" "$OMG_ZIP_NAME" "$SKILL_ZIP_NAME" \
    "$LATEST_DMG_NAME" "$LATEST_ZIP_NAME" "$LATEST_OMG_ZIP_NAME" "$LATEST_SKILL_ZIP_NAME" > SHA256SUMS.txt
)

echo "==> Release artifacts in $DIST_DIR"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS.txt"
