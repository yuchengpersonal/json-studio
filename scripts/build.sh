#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p build/module-cache
source scripts/prepare-toolchain.sh
SDK=$(xcrun --show-sdk-path)
task_package_dir=$(mktemp -d "$PWD/build/package.XXXXXX")
task_app="$task_package_dir/JSON Studio.app"
# Keep the previous complete bundle available until the new package passes checks.
function cleanup_package() {
  if [[ ! -d 'JSON Studio.app' && -d "$task_package_dir/previous.bundle" ]]; then
    mv "$task_package_dir/previous.bundle" 'JSON Studio.app'
  fi
  rm -rf "$task_package_dir"
}
trap cleanup_package EXIT
mkdir -p "$task_app/Contents/MacOS" "$task_app/Contents/Resources"
cp Resources/Info.plist "$task_app/Contents/Info.plist"
plutil -lint "$task_app/Contents/Info.plist"
test -s Resources/AppIcon.icns
cp Resources/AppIcon.icns "$task_app/Contents/Resources/JSONStudioIcon.icns"
printf 'APPL????' > "$task_app/Contents/PkgInfo"
swiftc -O -sdk "$SDK" -target arm64-apple-macosx13.0 -vfsoverlay "$PWD/build/toolchain-overlay.json" -module-cache-path build/overlay-module-cache Sources/WorkCancellation.swift Sources/OutputPresentation.swift Sources/PresentationActions.swift Sources/JSONCore.swift Sources/JSONSyntax.swift Sources/ReadingProjection.swift Sources/SyntaxHighlighter.swift Sources/FoldProjection.swift Sources/StringFoldProjection.swift Sources/StringFoldActions.swift Sources/SessionStore.swift Sources/ImportHistory.swift Sources/WorkspaceActions.swift Sources/WorkspaceTabBar.swift Sources/HistoryActions.swift Sources/HistoryPanel.swift Sources/FileActions.swift Sources/EditorActions.swift Sources/ResultEditing.swift Sources/ReadingActions.swift Sources/UITests.swift Sources/ReadingUITests.swift Sources/PerformanceUITests.swift Sources/StabilityUITests.swift Sources/StringFoldUITests.swift Sources/WorkspaceUITests.swift Sources/main.swift -o "$task_app/Contents/MacOS/JSONStudio" -framework AppKit -framework UniformTypeIdentifiers
codesign --force --sign - "$task_app"
codesign --verify --deep --strict "$task_app"
touch "$task_app"
if [[ -d 'JSON Studio.app' ]]; then mv 'JSON Studio.app' "$task_package_dir/previous.bundle"; fi
mv "$task_app" 'JSON Studio.app'
echo 'Built JSON Studio.app (Apple Silicon, macOS 13+)'
