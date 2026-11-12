param([string]$ProjectRoot = $PSScriptRoot, [switch]$ValidateOnly)
$ErrorActionPreference = 'Stop'
try {
    Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1') -Force
    $ProjectRoot = (Resolve-Path -LiteralPath $ProjectRoot).Path
    $manifest = Get-Content -LiteralPath (Join-Path $ProjectRoot 'paths.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    function Resolve-ProjectPath([string]$Value) {
        if ([IO.Path]::IsPathRooted($Value)) { return $Value }
        return [IO.Path]::GetFullPath((Join-Path $ProjectRoot $Value))
    }
    $candidates = @()
    $registeredCandidates = @()
    $userCandidates = @()
    $explicitExecutable = [string]$manifest.matlab_startup.matlab_executable
    if ($explicitExecutable) {
        $candidates += Resolve-ProjectPath $explicitExecutable
    } else {
        # MATLAB is 64-bit; use the same registry view from either PowerShell host.
        foreach ($hive in @([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryHive]::CurrentUser)) {
            $registry = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive,[Microsoft.Win32.RegistryView]::Registry64)
            $key = $registry.OpenSubKey('SOFTWARE\MathWorks\MATLAB')
            try {
                if ($key) {
                    foreach ($name in $key.GetSubKeyNames()) {
                        $versionKey=$key.OpenSubKey($name)
                        try { $installation=[string]$versionKey.GetValue('MATLABROOT') } finally { $versionKey.Dispose() }
                        if ($installation) {
                            $candidate=Join-Path $installation 'bin\matlab.exe'
                            $candidates += $candidate; $registeredCandidates += $candidate
                            if ($hive -eq [Microsoft.Win32.RegistryHive]::CurrentUser) { $userCandidates += $candidate }
                        }
                    }
                }
            } finally {
                if ($key) { $key.Dispose() }; $registry.Dispose()
            }
        }
        $command = Get-Command matlab.exe -CommandType Application -ErrorAction SilentlyContinue
        if ($command) { $candidates += $command.Source }
    }
    $preferredRelease = 'R2024b'
    if ($manifest.matlab_startup.preferred_release) { $preferredRelease = [string]$manifest.matlab_startup.preferred_release }
    $installedVersions = @(
        foreach ($candidate in ($candidates | Select-Object -Unique)) {
            if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
            $directory = Split-Path -Parent $candidate
            for ($level = 0; $level -lt 3; $level++) {
                $infoFile = Join-Path $directory 'VersionInfo.xml'
                if (Test-Path -LiteralPath $infoFile) { break }
                $directory = Split-Path -Parent $directory
            }
            if (Test-Path -LiteralPath $infoFile) {
                [xml]$info = Get-Content -LiteralPath $infoFile -Raw
                $release = [string]$info.MathWorks_version_info.release
                $version = [version]$info.MathWorks_version_info.version
                if ($version -ge [version]'9.10') {
                    $priority=0
                    if ($candidate -in $registeredCandidates) { $priority=1 }
                    if ($candidate -in $userCandidates) { $priority=2 }
                    [pscustomobject]@{ Executable=$candidate; Release=$release; Version=$version; Preferred=($release -eq $preferredRelease); RegistrationPriority=$priority }
                }
            }
        }
    )
    $selected = $installedVersions | Sort-Object -Property @{Expression='Preferred';Descending=$true}, @{Expression='Version';Descending=$true}, @{Expression='RegistrationPriority';Descending=$true} | Select-Object -First 1
    if (-not $selected) { throw 'MATLAB R2021a or newer was not found. Set matlab_startup.matlab_executable in paths.json.' }
    $signature = Get-AuthenticodeSignature -LiteralPath $selected.Executable
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike '*MathWorks*') {
        throw "MATLAB executable signature validation failed: $($selected.Executable)"
    }
    if ($ValidateOnly) {
        $selected | Select-Object Executable,Release,@{Name='Version';Expression={$_.Version.ToString()}} | ConvertTo-Json
        exit 0
    }
    $preferences = [string]$manifest.matlab_startup.preferences_dir
    if ($preferences) {
        $preferences = Join-Path (Resolve-ProjectPath $preferences) $selected.Release
        $preferences = Join-Path $preferences ('computer_' + [Environment]::MachineName)
        New-Item -ItemType Directory -Path $preferences -Force | Out-Null
        $env:MATLAB_PREFDIR = $preferences
    }
    $logDirectory = Resolve-ProjectPath ([string]$manifest.paths.log_dir)
    New-Item -ItemType Directory -Path $logDirectory -Force | Out-Null
    $logFile = Join-Path $logDirectory ('matlab_startup_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.log')
    $entrypoint = (Join-Path $ProjectRoot 'open_lab.m').Replace("'", "''")
    $expression = "try,fprintf('RadarLab runtime: %s\n',version);run('$entrypoint');waitfor(directApp.Figure);catch failure,disp(getReport(failure,'extended'));exit(1);end;exit(0);"
    $arguments = @('-nodesktop','-nosplash','-logfile',('"'+$logFile+'"'),'-r',('"'+$expression+'"'))
    if ($manifest.matlab_startup.single_comp_thread -eq $true) {
        $arguments = @('-singleCompThread') + $arguments
    }
    Start-Process -FilePath $selected.Executable -ArgumentList $arguments -WorkingDirectory $ProjectRoot -WindowStyle Hidden | Out-Null
} catch {
    if ($ValidateOnly) { Write-Error $_; exit 1 }
    Add-Type -AssemblyName PresentationFramework
    [System.Windows.MessageBox]::Show($_.Exception.Message, 'RadarLab startup failed') | Out-Null
    exit 1
}
