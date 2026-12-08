#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="release"
APP_NAME="Proofly"
if (( $# != 1 )); then
    cat >&2 <<'USAGE'
Usage: bash Scripts/build-app.sh -
       bash Scripts/build-app.sh "<code-signing identity>"

Pass a single dash to sign ad hoc, which needs no certificate.
To list your certificates: security find-identity -v -p codesigning
USAGE
    exit 2
fi
SIGN_IDENTITY="$1"
BUILD_ROOT="${PROOFLY_BUILD_DIR:-.build}"
SWIFT_ARGS=(--scratch-path "$BUILD_ROOT")

BUILD_INPUTS="$(python3 -B Scripts/build_inputs.py)"
bash Scripts/build-icons.sh

echo "==> Building $APP_NAME ($CONFIG)"
swift build "${SWIFT_ARGS[@]}" -c "$CONFIG" --product "$APP_NAME"
BUILD_DIR="$(swift build "${SWIFT_ARGS[@]}" -c "$CONFIG" --show-bin-path)"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"

echo "==> Assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
mkdir -p "$APP_BUNDLE/Contents/Frameworks"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
# SwiftPM release products can still include local source and object paths in
# their debug symbols. Strip only the app copy, before creating its signature.
xcrun strip -S -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "Sources/$APP_NAME/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$BUILD_ROOT/icon-assets/Proofly.icns" "$APP_BUNDLE/Contents/Resources/Proofly.icns"
cp "$BUILD_ROOT/icon-assets/MenuBarIconTemplate.png" "$APP_BUNDLE/Contents/Resources/MenuBarIconTemplate.png"

cp LICENSE "$APP_BUNDLE/Contents/Resources/LICENSE"
cp ThirdParty/llama.cpp-LICENSE "$APP_BUNDLE/Contents/Resources/llama.cpp-LICENSE"
cp ThirdParty/Gemma-MODEL-NOTICE.txt "$APP_BUNDLE/Contents/Resources/Gemma-MODEL-NOTICE.txt"
ditto "$BUILD_DIR/llama.framework" "$APP_BUNDLE/Contents/Frameworks/llama.framework"
codesign --force --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/Frameworks/llama.framework"

if [[ "$BUILD_INPUTS" != "$(python3 -B Scripts/build_inputs.py)" ]]; then
    echo "The source files changed during compilation. Run the build again." >&2
    exit 1
fi
printf '%s\n' "$BUILD_INPUTS" > "$APP_BUNDLE/Contents/Resources/build-inputs.sha256"

echo "==> Code signing with identity: $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" \
    --entitlements "Sources/$APP_NAME/$APP_NAME.entitlements" \
    "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Done: $APP_BUNDLE"
echo "    Run:  open \"$APP_BUNDLE\""
