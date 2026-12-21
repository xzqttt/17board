#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PUBSPEC="$ROOT_DIR/pubspec.yaml"
VERSION="$(sed -nE 's/^version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' "$PUBSPEC" | head -n1)"
if [[ -z "$VERSION" ]]; then
  echo "Failed to parse version from $PUBSPEC" >&2
  exit 1
fi

OUT_DMG="$HOME/herdr-files/17board-v${VERSION}-macos.dmg"
DO_BUILD=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output)
      OUT_DMG="$2"
      shift 2
      ;;
    --no-build)
      DO_BUILD=0
      shift
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "$DO_BUILD" -eq 1 ]]; then
  (cd "$ROOT_DIR" && flutter build macos --release)
fi

APP_SRC="$ROOT_DIR/build/macos/Build/Products/Release/17board.app"
if [[ ! -d "$APP_SRC" ]]; then
  echo "Missing app bundle: $APP_SRC" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT_DMG")"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

APP_STAGE="$STAGE_DIR/17board.app"
ditto "$APP_SRC" "$APP_STAGE"
/usr/bin/xattr -cr "$APP_STAGE"

DEFAULT_ID="Developer ID Application: ZhiQuan Xia (4W9A5LZEYC)"
if [[ -n "${MACOS_SIGN_IDENTITY:-}" ]]; then
  IDENTITY="$MACOS_SIGN_IDENTITY"
elif security find-identity -v -p codesigning | grep -Fq "$DEFAULT_ID"; then
  IDENTITY="$DEFAULT_ID"
else
  IDENTITY="-"
fi

ENTITLEMENTS="$ROOT_DIR/macos/Runner/Release.entitlements"
echo "Signing identity: $IDENTITY"

if [[ "$IDENTITY" != "-" ]]; then
  if [[ -d "$APP_STAGE/Contents/Frameworks" ]]; then
    while IFS= read -r -d '' bin; do
      codesign --force --options runtime --timestamp --sign "$IDENTITY" "$bin"
    done < <(find "$APP_STAGE/Contents/Frameworks" -type f \( -name '*.dylib' -o -name '*.so' \) -print0)

    while IFS= read -r -d '' fw; do
      codesign --force --options runtime --timestamp --sign "$IDENTITY" "$fw"
    done < <(find "$APP_STAGE/Contents/Frameworks" -maxdepth 1 -type d -name '*.framework' -print0)
  fi

  codesign --force --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" \
    --sign "$IDENTITY" "$APP_STAGE"
  codesign --verify --deep --strict --verbose=2 "$APP_STAGE"
else
  codesign --force --deep --sign - --entitlements "$ENTITLEMENTS" "$APP_STAGE"
fi

ln -s /Applications "$STAGE_DIR/Applications"
rm -f "$OUT_DMG"
hdiutil create \
  -volname "17board v${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov -format UDZO -imagekey zlib-level=9 \
  "$OUT_DMG"

if [[ "$IDENTITY" != "-" ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$OUT_DMG"
  codesign --verify --verbose=2 "$OUT_DMG"
fi

hdiutil verify "$OUT_DMG"
ls -lh "$OUT_DMG"
shasum -a 256 "$OUT_DMG"
