#!/usr/bin/env bash
# Build Pasteport in Release, sign it, install it, and launch it.
# Environment overrides:
#   DERIVED_DATA       Build directory (default: /tmp/pasteport-build)
#   INSTALL_DIR        Destination folder (default: /Applications if writable, else ~/Applications)
#   PASTEPORT_IDENTITY Explicit codesign identity (default: first Apple Development identity, else ad-hoc "-")
#   NO_LAUNCH=1        Install without launching Pasteport.app
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED_DATA="${DERIVED_DATA:-/tmp/pasteport-build}"
APP_NAME="Pasteport"

if [[ -z "${INSTALL_DIR:-}" ]]; then
  if [[ -w "/Applications" ]]; then
    INSTALL_DIR="/Applications"
  else
    INSTALL_DIR="${HOME}/Applications"
  fi
fi
DEST="${INSTALL_DIR}/${APP_NAME}.app"

cd "$ROOT"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is required. Install it with: brew install xcodegen" >&2
  exit 1
fi

xcodegen generate

xcodebuild \
  -project Pasteport.xcodeproj \
  -scheme Pasteport \
  -configuration Release \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  build

APP="$(find "$DERIVED_DATA/Build/Products/Release" -name "${APP_NAME}.app" -type d | head -1)"
if [[ -z "${APP}" || ! -d "${APP}" ]]; then
  echo "Build did not produce ${APP_NAME}.app" >&2
  exit 1
fi

SIGN_ID="${PASTEPORT_IDENTITY:-}"
if [[ -z "${SIGN_ID}" ]]; then
  # First valid "Apple Development" identity; SHA-1 is never stored in the repo.
  DEV_HASH="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/^[[:space:]]*[0-9][0-9]*) \([0-9A-Fa-f][0-9A-Fa-f]*\) "Apple Development:.*/\1/p' | head -1 || true)"
  if [[ -n "${DEV_HASH}" ]]; then
    SIGN_ID="$DEV_HASH"
    echo "Signing with Apple Development identity (${DEV_HASH:0:8}...)."
  else
    SIGN_ID="-"
    echo "No Apple Development identity found; signing ad-hoc." >&2
    echo "Note: ad-hoc signatures change cdhash every rebuild, so macOS may forget Accessibility grants if you enable path typing." >&2
  fi
fi

codesign --force --deep --options runtime --sign "$SIGN_ID" \
  --entitlements "$ROOT/App/Pasteport.entitlements" \
  "$APP"
codesign --verify --strict "$APP"

if [[ "${NO_LAUNCH:-0}" != "1" ]] && pgrep -x "$APP_NAME" >/dev/null 2>&1; then
  pkill -x "$APP_NAME" || true
  sleep 0.4
fi

mkdir -p "$INSTALL_DIR"
rm -rf "$DEST"
cp -R "$APP" "$DEST"
echo "Installed ${DEST}"

if [[ "${NO_LAUNCH:-0}" != "1" ]]; then
  open "$DEST"
fi
