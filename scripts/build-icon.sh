#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source scripts/prepare-toolchain.sh
sips -s format png -z 1024 1024 Resources/icon-master.svg --out Resources/icon-master.png >/dev/null
swiftc -O -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macosx13.0 -vfsoverlay "$PWD/build/toolchain-overlay.json" -module-cache-path build/overlay-module-cache scripts/generate-icon.swift -o build/GenerateIcon -framework AppKit
rm -rf build/AppIcon.iconset
./build/GenerateIcon build/AppIcon.iconset Resources/icon-master.png
iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
