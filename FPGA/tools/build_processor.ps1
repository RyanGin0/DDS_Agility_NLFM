#requires -Version 7.0
param(
    [Parameter(Mandatory=$true)][string]$Xsa,
    [Parameter(Mandatory=$true)][string]$Output,
    [ValidateSet('MatchingCandidate','PlatformProbe')][string]$Purpose = 'MatchingCandidate',
    [string]$Vitis = $env:WAVEFORM_VITIS,
    [string]$Git = $env:WAVEFORM_GIT
)
# Offline only: build the SDT platform, FSBL, PMUFW and A53 application.
# No bitstream generation, BOOT.BIN packaging, JTAG, or firmware binding changes.
$ErrorActionPreference = 'Stop'
try {
    if (-not (Test-Path -LiteralPath $Xsa -PathType Leaf)) { throw "XSA file does not exist: $Xsa" }
    $Xsa = (Resolve-Path -LiteralPath $Xsa).Path
    $Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
    if (Test-Path -LiteralPath $Output) { throw "Output already exists: $Output" }
    if (-not $Vitis) {
        if ($env:XILINX_VITIS) { $Vitis = Join-Path $env:XILINX_VITIS 'bin\vitis.bat' }
        else { $Vitis = 'vitis.bat' }
    }
    if (-not $Git) { $Git = 'git.exe' }
    $Vitis = (Get-Command $Vitis -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $Git = (Get-Command $Git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
    New-Item -ItemType Directory -Path $Output -ErrorAction Stop | Out-Null
    & $Vitis --version 2>&1 | Out-File -LiteralPath (Join-Path $Output 'version.txt') -Encoding utf8
    $versionExit = $LASTEXITCODE
    $versionText = Get-Content -LiteralPath (Join-Path $Output 'version.txt') -Raw -Encoding UTF8
    # AMD's Windows 2025.2 vitis.bat :echoData explicitly returns exit /b 1.
    # Accept that banner-only convention, never a nonzero build exit status.
    if ($versionExit -notin @(0,1) -or $versionText -notmatch '\bVitis v2025\.2\s') {
        throw "Vitis 2025.2 version check failed with exit code $versionExit"
    }
    $versionExit | Out-File -LiteralPath (Join-Path $Output 'version_exit_code.txt') -Encoding utf8
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'build_processor.py') -Destination $Output
    Copy-Item -LiteralPath $PSCommandPath -Destination (Join-Path $Output 'build_processor.ps1')
    $env:WAVEFORM_PROJECT_ROOT = $projectRoot
    $env:WAVEFORM_XSA = $Xsa
    $env:WAVEFORM_VITIS_OUTPUT = $Output
    $env:WAVEFORM_BUILD_PURPOSE = $Purpose
    $env:WAVEFORM_GIT = $Git
    $env:WAVEFORM_BUILD_WRAPPER = Join-Path $Output 'build_processor.ps1'
    $env:PYTHONUTF8 = '1'
    $env:PYTHONIOENCODING = 'utf-8'
    $env:LANG = 'C.UTF-8'
    $env:LC_ALL = 'C.UTF-8'
    $env:CMAKE_VERBOSE_MAKEFILE = '1'
    & $Vitis -s (Join-Path $Output 'build_processor.py') 2>&1 |
        Out-File -LiteralPath (Join-Path $Output 'console.txt') -Encoding utf8
    if ($LASTEXITCODE -ne 0) { throw "Vitis build failed with exit code $LASTEXITCODE; inspect $Output\console.txt" }
    $result = Get-Content -LiteralPath (Join-Path $Output 'build_result.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $expected = if ($Purpose -eq 'PlatformProbe') { 'VITIS_2025_2_PLATFORM_PROBE_BUILD_PASS' } else { 'MATCHING_VITIS_2025_2_BUILD_PASS' }
    if ($result.status -ne $expected) { throw "Build did not pass: $($result.status)" }
    Write-Output "$($result.status) $($result.application_build_id)"
    exit 0
} catch {
    Write-Error $_ -ErrorAction Continue
    exit 1
}
