#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
APP_DIR="$PROJECT_DIR/dist/TokenMaxxx.app"
CONTENTS_DIR="$APP_DIR/Contents"

cd "$PROJECT_DIR"
swift build -c release

mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"
cp "$PROJECT_DIR/.build/release/TokenMaxxx" "$CONTENTS_DIR/MacOS/TokenMaxxx"
cp "$PROJECT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
if [[ -d "$PROJECT_DIR/.build/release/TokenMaxxx_TokenMaxxx.bundle" ]]; then
    /usr/bin/ditto \
        "$PROJECT_DIR/.build/release/TokenMaxxx_TokenMaxxx.bundle" \
        "$CONTENTS_DIR/Resources/TokenMaxxx_TokenMaxxx.bundle"
fi

codesign --force --deep --sign - "$APP_DIR"
echo "$APP_DIR"
