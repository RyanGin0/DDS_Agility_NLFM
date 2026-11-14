#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 2 && $# != 3 ]]; then
    echo 'Usage: build_processor.sh hardware.xsa fresh_output_directory [MatchingCandidate|PlatformProbe]' >&2
    exit 2
fi
dds_purpose="${3:-MatchingCandidate}"
if [[ "$dds_purpose" != MatchingCandidate && "$dds_purpose" != PlatformProbe ]]; then
    echo "Unknown build purpose: $dds_purpose" >&2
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
dds_vitis="${WAVEFORM_VITIS:-${XILINX_VITIS:-/opt/AMDDesignTools/2025.2/Vitis}/bin/vitis}"
dds_version_exit=0
"$dds_vitis" --version > "$dds_output/version.txt" 2>&1 || dds_version_exit=$?
if [[ "$dds_version_exit" != 0 && "$dds_version_exit" != 1 ]] ||
   ! grep -Eq 'Vitis v2025\.2([[:space:]]|$)' "$dds_output/version.txt"; then
    echo "Vitis 2025.2 version check failed with exit code $dds_version_exit" >&2
    exit 1
fi
printf '%s\n' "$dds_version_exit" > "$dds_output/version_exit_code.txt"
cp -- "$dds_project_root/tools/build_processor.py" "$dds_output/build_processor.py"
cp -- "${BASH_SOURCE[0]}" "$dds_output/build_processor.sh"
export WAVEFORM_PROJECT_ROOT="$dds_project_root"
export WAVEFORM_XSA="$dds_xsa"
export WAVEFORM_VITIS_OUTPUT="$dds_output"
export WAVEFORM_BUILD_PURPOSE="$dds_purpose"
export WAVEFORM_GIT="${WAVEFORM_GIT:-git}"
export WAVEFORM_BUILD_WRAPPER="$dds_output/build_processor.sh"
export PYTHONUTF8=1 PYTHONIOENCODING=utf-8 LANG=C.UTF-8 LC_ALL=C.UTF-8
export CMAKE_VERBOSE_MAKEFILE=1
"$dds_vitis" -s "$dds_output/build_processor.py" > "$dds_output/console.txt" 2>&1
"${WAVEFORM_PYTHON:-python3}" - "$dds_output" "$dds_purpose" <<'PY'
import json, pathlib, sys
p=pathlib.Path(sys.argv[1]);r=json.loads((p/'build_result.json').read_text())
expected={'MatchingCandidate':'MATCHING_VITIS_2025_2_BUILD_PASS',
          'PlatformProbe':'VITIS_2025_2_PLATFORM_PROBE_BUILD_PASS'}[sys.argv[2]]
assert r['status']==expected,r
print(r['status'],r['application_build_id'])
PY
