#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 2 && $# != 3 ]]; then
    echo 'Usage: build_processor.sh hardware.xsa fresh_output_directory [MatchingCandidate|PlatformProbe]' >&2
    exit 2
fi
dds_project_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
dds_xsa=$(realpath -- "$1")
dds_output=$(realpath -m -- "$2")
if [[ -e "$dds_output" ]]; then
    echo "Output already exists: $dds_output" >&2
    exit 2
fi
mkdir -p -- "$dds_output"
dds_vitis=/opt/AMDDesignTools/2025.2/Vitis/bin/vitis
"$dds_vitis" --version > "$dds_output/version.txt" 2>&1
cp -- "$dds_project_root/tools/build_processor.py" "$dds_output/build_processor.py"
cp -- "${BASH_SOURCE[0]}" "$dds_output/build_processor.sh"
export WAVEFORM_PROJECT_ROOT="$dds_project_root"
export WAVEFORM_XSA="$dds_xsa"
export WAVEFORM_VITIS_OUTPUT="$dds_output"
export WAVEFORM_BUILD_PURPOSE="${3:-MatchingCandidate}"
export WAVEFORM_GIT=/usr/bin/git
export WAVEFORM_BUILD_WRAPPER="$dds_output/build_processor.sh"
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8 LANG=C.UTF-8 LC_ALL=C.UTF-8
export CMAKE_VERBOSE_MAKEFILE=1
"$dds_vitis" -s "$dds_output/build_processor.py" > "$dds_output/console.txt" 2>&1
/usr/bin/python3 - "$dds_output" <<'PY'
import json, pathlib, sys
p=pathlib.Path(sys.argv[1]);r=json.loads((p/'build_result.json').read_text())
assert r['status'] in ('MATCHING_VITIS_2025_2_BUILD_PASS','VITIS_2025_2_PLATFORM_PROBE_BUILD_PASS'),r
print(r['status'],r['application_build_id'])
PY
