#!/bin/sh
# Builds Tuck.app and the tuck CLI.
#
#   scripts/build-app.sh [version]        universal release build into dist/
#   ARCHS=arm64 scripts/build-app.sh      one architecture (faster, for local use)
#
# Signing: set DEVELOPER_ID ("Developer ID Application: Name (TEAMID)") to sign
# with hardened runtime; otherwise the app is signed ad hoc. To notarize, also
# set NOTARY_PROFILE (a keychain profile from `xcrun notarytool store-credentials`).
set -eu
cd "$(dirname "$0")/.."

VERSION=${1:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}
VERSION=${VERSION:-0.0.0}
VERSION=${VERSION#v}
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
ARCHS=${ARCHS:-"arm64 x86_64"}

arch_flags=""
for a in $ARCHS; do arch_flags="$arch_flags --arch $a"; done

echo "==> swift build ($ARCHS), version $VERSION"
# shellcheck disable=SC2086
swift build -c release $arch_flags --product TuckApp
# shellcheck disable=SC2086
swift build -c release $arch_flags --product tuck
BIN=$(swift build -c release $arch_flags --show-bin-path)

APP=dist/Tuck.app
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN/TuckApp" "$APP/Contents/MacOS/TuckApp"
cp "$BIN/tuck" "$APP/Contents/Helpers/tuck"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
mkdir -p "$APP/Contents/Resources/completions"
for sh in zsh bash fish; do
  case $sh in zsh) f=_tuck ;; bash) f=tuck.bash ;; fish) f=tuck.fish ;; esac
  "$BIN/tuck" completion "$sh" > "$APP/Contents/Resources/completions/$f"
done

if [ -n "${DEVELOPER_ID:-}" ]; then
  echo "==> signing with $DEVELOPER_ID"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP/Contents/Helpers/tuck"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP"
else
  echo "==> signing ad hoc (set DEVELOPER_ID to sign for distribution)"
  codesign --force --sign - "$APP/Contents/Helpers/tuck"
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

ZIP="dist/Tuck-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

if [ -n "${DEVELOPER_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "==> notarizing"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
fi

shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
echo "==> $APP"
