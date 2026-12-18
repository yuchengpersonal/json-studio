#!/bin/zsh
# Work around a stale, duplicated SwiftBridging module map in some upgraded CLTs.
# A local compiler VFS overlay leaves Apple's installation unchanged.
mkdir -p build/module-cache
python3 - <<'PY'
import json
from pathlib import Path
root = Path.cwd()
old = Path('/Library/Developer/CommandLineTools/usr/include/swift/module.modulemap')
new = old.with_name('bridging.modulemap')
overlay = {'version': 0, 'roots': []}
if old.exists() and new.exists() and 'module SwiftBridging {' in old.read_text():
    empty = root / 'build/legacy-modulemap-empty'
    empty.write_text('// Duplicate legacy SwiftBridging map hidden for this build only.\n')
    overlay['roots'].append({'type': 'file', 'name': str(old), 'external-contents': str(empty)})
(root / 'build/toolchain-overlay.json').write_text(json.dumps(overlay))
PY
