#!/bin/zsh
# Builds "Photo Borders.app" next to this folder.
set -e
cd "${0:A:h}"; A="../Photo Borders.app"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp AppIcon.icns "$A/Contents/Resources/"
swiftc -O -swift-version 5 -parse-as-library Engine.swift Cutout.swift Text.swift Brush.swift Level.swift Wide.swift App.swift -o "$A/Contents/MacOS/PhotoBorders"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleName</key><string>Photo Borders</string><key>CFBundleIdentifier</key><string>local.photoborders</string>
<key>CFBundleExecutable</key><string>PhotoBorders</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleIconFile</key><string>AppIcon</string><key>LSMinimumSystemVersion</key><string>14.0</string><key>NSHighResolutionCapable</key><true/></dict></plist>
P
codesign --force -s - "$A"
