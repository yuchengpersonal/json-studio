#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p build
if [[ "${1:-}" != --fold-only && "${1:-}" != --viewport-only ]]; then
  if ! 'JSON Studio.app/Contents/MacOS/JSONStudio' --ui-test-mode-position > build/mode-position-tests.log 2>&1; then
    cat build/mode-position-tests.log
    exit 1
  fi
  cat build/mode-position-tests.log
fi
if [[ "${1:-}" == --mode-only ]]; then exit 0; fi
if [[ "${1:-}" != --viewport-only ]]; then
  if ! 'JSON Studio.app/Contents/MacOS/JSONStudio' --ui-test-fold-position > build/fold-position-tests.log 2>&1; then
    cat build/fold-position-tests.log
    exit 1
  fi
  cat build/fold-position-tests.log
fi
if [[ "${1:-}" == --fold-only ]]; then exit 0; fi
task_viewport_dir=$(mktemp -d "$PWD/build/viewport-regression.XXXXXX")
for task_action in close quit; do
  task_args=(--ui-test-viewport)
  if [[ "$task_action" == quit ]]; then task_args+=(--quit-via-menu); fi
  task_log="$task_viewport_dir/$task_action.log"
  if ! env JSON_STUDIO_VIEWPORT_TEST_DIR="$task_viewport_dir" 'JSON Studio.app/Contents/MacOS/JSONStudio' "${task_args[@]}" > "$task_log" 2>&1; then
    cat "$task_log"
    exit 1
  fi
  cat "$task_log"
  python3 - "$task_viewport_dir/$task_action-workspace/tabs" "$task_action" <<'PY'
import json
import plistlib
import sys
from pathlib import Path

directory, action = Path(sys.argv[1]), sys.argv[2]
index = plistlib.loads((directory / 'index.plist').read_bytes())
active = index['active']
ids = index['tabs']
assert len(ids) == 2 and active == ids[1], 'Wrong restored tab order or active tab'
drafts = [plistlib.loads((directory / (tab + '.plist')).read_bytes())['draft']['text'] for tab in ids]
assert json.loads(drafts[0]) == {'firstTab': '草稿'}, 'First draft did not survive exit'
fields = json.loads(drafts[1])
assert len(fields) == 36 and fields['field_36'] == 'marker-36', 'Active draft did not survive exit'
print(f'PASS {action} exits normally and saves both drafts')
PY
done
if [[ "${1:-}" == --viewport-only ]]; then exit 0; fi
mkdir -p build/ui-evidence
rm -f build/ui-evidence/ui-tests.txt
env JSON_STUDIO_TEST_ROOT="$PWD" 'JSON Studio.app/Contents/MacOS/JSONStudio' --ui-test --exit-after-tests > build/ui-evidence/native-launch.log 2>&1
cat build/ui-evidence/ui-tests.txt
if rg -q '^FAIL ' build/ui-evidence/ui-tests.txt; then exit 1; fi
