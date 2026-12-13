#!/bin/zsh
# Redraws Resources/ebieb.icns from scripts/icon.swift. Only needed after changing the drawing.
set -e
cd "${0:A:h:h}"
source scripts/env.sh
mkdir -p build/icon/ebieb.iconset Resources
swiftc scripts/icon.swift -o build/icon/draw
build/icon/draw build/icon/ebieb.iconset
iconutil -c icns build/icon/ebieb.iconset -o Resources/ebieb.icns
