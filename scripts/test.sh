#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p build/module-cache evidence
source scripts/prepare-toolchain.sh
swiftc -O -sdk "$(xcrun --show-sdk-path)" -target arm64-apple-macosx13.0 -vfsoverlay "$PWD/build/toolchain-overlay.json" -module-cache-path build/overlay-module-cache Sources/WorkCancellation.swift Sources/JSONCore.swift Sources/JSONSyntax.swift Sources/ReadingProjection.swift Sources/FoldProjection.swift Sources/StringFoldProjection.swift Sources/SessionStore.swift Sources/ImportHistory.swift Tests/CoreTests.swift Tests/ReadingTests.swift Tests/PerformanceCoreTests.swift Tests/StringFoldTests.swift Tests/WorkspaceTests.swift -o build/CoreTests
./build/CoreTests | tee build/core-tests.txt
