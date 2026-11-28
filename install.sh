#!/usr/bin/env bash

# Build Post.app and install it to /Applications/Werkzeuge.
# Pass --keep to leave target/ in place for a faster next build.

set -euo pipefail
cd "$(dirname "$0")"

echo "==> Building release binary"
cargo build --release

APP="target/Post.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp target/release/post "$APP/Contents/MacOS/Post"

ICONSET="target/Post.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size assets/icon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) assets/icon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Post.icns"
rm -rf "$ICONSET"

VERSION=$(grep -m1 '^version' Cargo.toml | cut -d'"' -f2)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Post</string>
  <key>CFBundleDisplayName</key><string>Post</string>
  <key>CFBundleIdentifier</key><string>local.post</string>
  <key>CFBundleExecutable</key><string>Post</string>
  <key>CFBundleIconFile</key><string>Post</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc signature. The app is not notarized.
codesign --force --deep --sign - "$APP"
APPS_DIR="${APPS_DIR:-/Applications/Werkzeuge}"
mkdir -p "$APPS_DIR"
rm -rf "$APPS_DIR/Post.app"
cp -R "$APP" "$APPS_DIR/"
echo "==> Installed $APPS_DIR/Post.app"

if [[ "${1:-}" != "--keep" ]]; then
  echo "==> Cleaning build tree"
  cargo clean
fi
