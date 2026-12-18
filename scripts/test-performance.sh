#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
task_label=${1:-optimized-1.6}
[[ "$task_label" =~ '^[a-zA-Z0-9][a-zA-Z0-9._-]*$' ]] || { print -u2 'Start with a letter or digit; use only letters, digits, dots, underscores or hyphens.'; exit 2; }
mkdir -p evidence/v1.6-performance build
task_report="evidence/v1.6-performance/$task_label.json"
rm -f "$task_report"
env JSON_STUDIO_TEST_ROOT="$PWD" JSON_STUDIO_PERF_LABEL="$task_label" \
  'JSON Studio.app/Contents/MacOS/JSONStudio' --perf-test > "build/performance-$task_label.log" 2>&1
cat "build/performance-$task_label.log"
python3 - "$task_report" <<'PY'
import json
import sys
from pathlib import Path

report = json.loads(Path(sys.argv[1]).read_text())
measurements = report['measurements']
assert report['bytes'] == 5_175_001
assert len(measurements) == 24, 'Performance run did not complete'
assert measurements[-1] == {'operation': 'final-integrity', 'passed': True}, 'Rendered content differs from expected JSON'
assert all(m.get('validDocument') and m['settledSeconds'] < 15 for m in measurements[:-1]), 'Incomplete presentation or timeout'
assert all(m.get('tailVisible', True) for m in measurements), 'The end of the document was not visible after scrolling'
by_operation = {m['operation']: m for m in measurements}
reading_units = by_operation['unfold-one']['visibleUnits']
json_units = by_operation['switch-JSON-cold']['visibleUnits']
assert 0 < by_operation['fold-string-cold']['visibleUnits'] < reading_units, 'String fold did not hide the body'
assert 0 < by_operation['switch-JSON-with-folded-string']['visibleUnits'] < json_units, 'JSON mode lost the string fold'
assert 0 < by_operation['switch-reading-with-folded-string']['visibleUnits'] < reading_units, 'Reading mode lost the string fold'
assert by_operation['unfold-string']['visibleUnits'] == reading_units, 'String unfold did not restore the full view'
print('PASS: all 23 operations completed; original input and decoded output match exactly.')
PY
