#!/bin/zsh
# Redraws the app icon into src/AppIcon.icns.
set -e
cd "${0:A:h}"; T="$(mktemp -d)"; mkdir "$T/AppIcon.iconset"
swiftc -swift-version 5 draw.swift -o "$T/draw"
"$T/draw" "$T/AppIcon.iconset"
iconutil -c icns "$T/AppIcon.iconset" -o ../src/AppIcon.icns
cp "$T/AppIcon.iconset/icon_512x512.png" icon.png
