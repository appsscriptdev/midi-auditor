#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Easy Control Edit"
BUNDLE_DIR="$PROJECT_DIR/$APP_NAME.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "1/4 Building native Apple Silicon Release binary..."
cd "$PROJECT_DIR"
CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
SWIFTPM_MODULECACHE_OVERRIDE=/tmp/spm-module-cache \
swift build -c release --product EasyControlEdit --disable-sandbox

BIN_PATH="$PROJECT_DIR/.build/release/EasyControlEdit"
if [[ ! -f "$BIN_PATH" ]]; then
    BIN_PATH="$(find "$PROJECT_DIR/.build" -type f -name "EasyControlEdit" -perm +111 | head -n 1)"
fi

echo "2/4 Packaging '$APP_NAME.app'..."
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/EasyControlEdit"
chmod +x "$MACOS_DIR/EasyControlEdit"

echo "3/4 Generating custom macOS AppIcon.icns..."
xcrun swift -module-cache-path /tmp/swift-module-cache "$PROJECT_DIR/Scripts/generate_easy_control_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Easy Control Edit</string>
    <key>CFBundleExecutable</key>
    <string>EasyControlEdit</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.worlde.easycontroledit.arm64</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Easy Control Edit</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

echo "4/4 Ad-hoc signing '$APP_NAME.app'..."
codesign --force --deep --sign - "$BUNDLE_DIR"

echo "Done! Built standalone native app at: $BUNDLE_DIR"
