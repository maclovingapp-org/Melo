#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$PROJECT_ROOT"

# 1. Ensure static FFmpeg libraries exist
if [[ ! -f "Vendor/ffmpeg/lib/libavcodec.a" ]]; then
    ./Scripts/build_ffmpeg.sh
fi

# 2. Ensure AppIcon asset catalog exists
if [[ ! -f "Melo/Resources/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" ]]; then
    swift Scripts/generate_icon.swift
fi

# 3. Generate Melo.xcodeproj from project.yml
echo "==> Generating Melo.xcodeproj..."
xcodegen generate --spec project.yml

# 4. Build Release Melo.app
echo "==> Building Release Melo.app..."
DERIVED_DIR="$PROJECT_ROOT/.build/DerivedData"
xcodebuild \
    -project Melo.xcodeproj \
    -scheme Melo \
    -configuration Release \
    -scmProvider system \
    -derivedDataPath "$DERIVED_DIR" \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_ALLOWED=YES \
    build

APP_SRC="$DERIVED_DIR/Build/Products/Release/Melo.app"
APP_DST="$PROJECT_ROOT/build/Melo.app"
mkdir -p "$PROJECT_ROOT/build"
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"

# Ad-hoc sign final bundle cleanly
codesign --force --deep --sign - "$APP_DST"

echo "==> Verifying dynamic library dependencies (should be Apple system libs only):"
otool -L "$APP_DST/Contents/MacOS/Melo"

echo "==> Built standalone app bundle:"
du -sh "$APP_DST"
echo "    $APP_DST"
