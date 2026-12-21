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
NOTARIZE_MODE="auto" # auto | require | skip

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
    --notarize)
      NOTARIZE_MODE="require"
      shift
      ;;
    --skip-notarize)
      NOTARIZE_MODE="skip"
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
WORK_DIR="$(mktemp -d)"
STAGE_DIR="$WORK_DIR/dmg-root"
APP_ZIP="$WORK_DIR/17board-app.zip"
mkdir -p "$STAGE_DIR"
trap 'rm -rf "$WORK_DIR"' EXIT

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

NOTARY_ARGS=()
NOTARY_LABEL=""
resolve_notary_auth() {
  NOTARY_ARGS=()
  NOTARY_LABEL=""
  local profile="${MACOS_NOTARY_PROFILE:-${APPLE_NOTARY_PROFILE:-}}"
  if [[ -n "$profile" ]]; then
    NOTARY_ARGS=(--keychain-profile "$profile")
    NOTARY_LABEL="keychain-profile"
    return 0
  fi
  local key_id="${MACOS_NOTARY_KEY_ID:-${ASC_KEY_ID:-}}"
  local issuer_id="${MACOS_NOTARY_ISSUER_ID:-${ASC_ISSUER_ID:-}}"
  local key_path="${MACOS_NOTARY_KEY_PATH:-${ASC_KEY_PATH:-}}"
  if [[ -z "$key_path" && -n "$key_id" ]]; then
    key_path="$HOME/.appstoreconnect/private_keys/AuthKey_${key_id}.p8"
  fi
  if [[ -n "$key_id" && -n "$issuer_id" && -n "$key_path" && -f "$key_path" ]]; then
    NOTARY_ARGS=(--key "$key_path" --key-id "$key_id" --issuer "$issuer_id")
    NOTARY_LABEL="app-store-connect-api-key"
    return 0
  fi
  return 1
}

DO_NOTARIZE=0
if [[ "$NOTARIZE_MODE" == "skip" ]]; then
  DO_NOTARIZE=0
elif [[ "$IDENTITY" == "-" ]]; then
  if [[ "$NOTARIZE_MODE" == "require" ]]; then
    echo "ERROR: --notarize requires a Developer ID Application signing identity." >&2
    exit 1
  fi
elif resolve_notary_auth; then
  DO_NOTARIZE=1
elif [[ "$NOTARIZE_MODE" == "require" ]]; then
  echo "ERROR: --notarize requires APPLE_NOTARY_PROFILE/MACOS_NOTARY_PROFILE or ASC API key env vars." >&2
  exit 1
fi

retry_cmd() {
  local max_attempts="$1"
  local sleep_sec="$2"
  shift 2
  local attempt=1
  while true; do
    if "$@"; then
      return 0
    fi
    if (( attempt >= max_attempts )); then
      echo "ERROR: Command failed after ${max_attempts} attempts: $*" >&2
      return 1
    fi
    echo "  [WARN] Attempt ${attempt}/${max_attempts} failed, retrying in ${sleep_sec}s..." >&2
    sleep "$sleep_sec"
    attempt=$((attempt + 1))
  done
}

parse_notary_json() {
  python3 - "$1" <<'PY' 2>/dev/null || true
import json, sys
raw = sys.argv[1].strip()
start = raw.find('{')
if start >= 0:
    obj = json.loads(raw[start:])
    print(f"{obj.get('status', '')}|{obj.get('id', '')}|{obj.get('message', '')}")
PY
}

notarize_and_staple() {
  local submit_path="$1"
  local staple_target="$2"
  local label="$3"

  echo "  -> Submitting ${label} to Apple Notary Service (${NOTARY_LABEL})..."
  local submit_json="" parsed="" status="" rest="" sub_id="" rc=0 attempt=1
  while (( attempt <= 4 )); do
    set +e
    submit_json=$(xcrun notarytool submit "$submit_path" "${NOTARY_ARGS[@]}" --output-format json 2>&1)
    rc=$?
    set -e
    parsed="$(parse_notary_json "$submit_json")"
    status="${parsed%%|*}"
    rest="${parsed#*|}"
    sub_id="${rest%%|*}"
    if [[ $rc -eq 0 && -n "$sub_id" ]]; then
      break
    fi
    if (( attempt < 4 )); then
      echo "  [WARN] notarytool submit attempt ${attempt}/4 failed (rc=${rc}), retrying in 4s..." >&2
      sleep 4
    fi
    attempt=$((attempt + 1))
  done

  if [[ -z "$sub_id" ]]; then
    echo "ERROR: Notarization submission failed for ${label} (status=${status:-unknown})" >&2
    echo "$submit_json" >&2
    return 1
  fi

  echo "  -> Submitted ${label} (id=${sub_id}, status=${status:-unknown}); polling..."
  local poll=1
  while [[ "$status" != "Accepted" && "$status" != "Invalid" && "$status" != "Rejected" ]]; do
    if (( poll > 48 )); then
      echo "ERROR: Notarization timed out for ${label} (last status=${status:-unknown}, id=${sub_id})" >&2
      xcrun notarytool log "$sub_id" "${NOTARY_ARGS[@]}" >&2 || true
      return 1
    fi
    sleep 10
    set +e
    local info_json="" info_rc=0 info_parsed="" new_status=""
    info_json=$(xcrun notarytool info "$sub_id" "${NOTARY_ARGS[@]}" --output-format json 2>&1)
    info_rc=$?
    set -e
    info_parsed="$(parse_notary_json "$info_json")"
    new_status="${info_parsed%%|*}"
    if [[ $info_rc -eq 0 && -n "$new_status" ]]; then
      status="$new_status"
      echo "  -> Poll ${poll}/48 (${label}): status=${status}"
    else
      echo "  [WARN] Poll ${poll}/48 transient error (rc=${info_rc}), continuing..." >&2
    fi
    poll=$((poll + 1))
  done

  if [[ "$status" != "Accepted" ]]; then
    echo "ERROR: Notarization failed for ${label} (status=${status:-unknown}, id=${sub_id})" >&2
    xcrun notarytool log "$sub_id" "${NOTARY_ARGS[@]}" >&2 || true
    return 1
  fi

  echo "  -> Accepted (${label}, id=${sub_id}). Stapling ticket..."
  retry_cmd 5 3 xcrun stapler staple "$staple_target"
  xcrun stapler validate "$staple_target"
}

ENTITLEMENTS="$ROOT_DIR/macos/Runner/Release.entitlements"
echo "Signing identity: $IDENTITY (notarize=$DO_NOTARIZE)"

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

  if [[ "$DO_NOTARIZE" -eq 1 ]]; then
    ditto -c -k --keepParent "$APP_STAGE" "$APP_ZIP"
    notarize_and_staple "$APP_ZIP" "$APP_STAGE" "17board.app"
    rm -f "$APP_ZIP"
    spctl -a -vvv -t exec "$APP_STAGE"
  fi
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

  if [[ "$DO_NOTARIZE" -eq 1 ]]; then
    notarize_and_staple "$OUT_DMG" "$OUT_DMG" "$(basename "$OUT_DMG")"
    spctl -a -vvv -t open --context context:primary-signature "$OUT_DMG"
  fi
fi

hdiutil verify "$OUT_DMG"
ls -lh "$OUT_DMG"
shasum -a 256 "$OUT_DMG"
