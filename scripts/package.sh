#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
task_version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
task_bundle_version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' 'JSON Studio.app/Contents/Info.plist')
[[ "$task_version" == "$task_bundle_version" ]]
task_archive="JSON-Studio-$task_version.zip"
task_verify_dir=$(mktemp -d "$PWD/build/archive-verification.XXXXXX")
trap 'rm -rf "$task_verify_dir"' EXIT
codesign --verify --deep --strict 'JSON Studio.app'
ditto -c -k --sequesterRsrc --keepParent 'JSON Studio.app' "$task_archive"
shasum -a 256 "$task_archive" > "$task_archive.sha256"
ditto -x -k "$task_archive" "$task_verify_dir"
codesign --verify --deep --strict "$task_verify_dir/JSON Studio.app"
python3 - "$task_verify_dir" "$task_archive" <<'PY'
import hashlib
import json
import plistlib
import sys
from pathlib import Path

root = Path.cwd()
original = root / 'JSON Studio.app'
unpacked = Path(sys.argv[1]) / 'JSON Studio.app'
archive = root / sys.argv[2]

def manifest(bundle):
    return {str(p.relative_to(bundle)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(bundle.rglob('*')) if p.is_file()}

expected, actual = manifest(original), manifest(unpacked)
if expected != actual:
    raise SystemExit('FAIL: extracted bundle differs from tested application')
info = plistlib.loads((original / 'Contents/Info.plist').read_bytes())
report = {
    'version': info['CFBundleShortVersionString'],
    'build': info['CFBundleVersion'],
    'archive': archive.name,
    'archiveBytes': archive.stat().st_size,
    'archiveSHA256': hashlib.sha256(archive.read_bytes()).hexdigest(),
    'identicalExtractedFiles': True,
    'originalAndExtractedAdHocSignatureVerified': True,
    'files': expected,
}
version = info['CFBundleShortVersionString']
audit_version = version.removesuffix('.0')
evidence = root / 'evidence' / f'v{audit_version}-audit'
evidence.mkdir(parents=True, exist_ok=True)
(evidence / 'package-verification.json').write_text(json.dumps(report, indent=2) + '\n')
print(f"Verified {len(expected)} files; packaged {archive.name} ({archive.stat().st_size:,} bytes)")
PY
shasum -a 256 -c "$task_archive.sha256"
