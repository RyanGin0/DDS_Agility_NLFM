# Behavioral simulation only. Never connects to or programs hardware.
[CmdletBinding()]
param(
 [string]$Vivado='D:\AMDDesignTools\2025.2\Vivado',
 [string]$OutputDirectory=(Join-Path ([IO.Path]::GetTempPath()) ('dds-rtl-'+[guid]::NewGuid().ToString('N'))),
 [string]$DdsWrapper='', [string]$Python='python', [string]$GeneralNlfmFrame='',
 [string[]]$Tests=@('tb_support_modules_audit','tb_clock_domain_session_audit','tb_dac_stream_fanout_audit','tb_physical_clock_audit','tb_channel_correction_memory_audit','tb_engine_bounds_audit','tb_axi_mailbox_audit','tb_command_decoder_audit','tb_parallel_phase','tb_frequency_hopping','tb_rf_envelope','tb_hop_random')
)
$ErrorActionPreference='Stop'
$Root=Split-Path $PSScriptRoot -Parent
$markers=@{
 tb_support_modules_audit='PASS tb_support_modules_audit';tb_clock_domain_session_audit='PASS tb_clock_domain_session_audit'
 tb_dac_stream_fanout_audit='PASS tb_dac_stream_fanout_audit';tb_physical_clock_audit='PASS tb_physical_clock_audit'
 tb_channel_correction_memory_audit='PASS tb_channel_correction_memory_audit';tb_engine_bounds_audit='PASS tb_engine_bounds_audit'
 tb_axi_mailbox_audit='PASS tb_axi_mailbox_audit';tb_command_decoder_audit='PASS tb_command_decoder_audit'
 tb_parallel_phase='V108_COMPACT_PHASE_PASS';tb_frequency_hopping='CW_INTEGRATED_PASS'
 tb_rf_envelope='RF_ENVELOPE_PASS cases=6';tb_hop_random='CW256_PASS'
 tb_general_nlfm='GENERAL_NLFM_RTL_PASS masks=64 words=80000 pulses=2'
}
foreach($test in $Tests){if(!$markers.ContainsKey($test)){throw "Unknown test: $test"}}
if(!$Tests.Count){throw 'Select at least one test'}
if($Tests -contains 'tb_general_nlfm'){
 if(!$GeneralNlfmFrame){throw 'Run test_general_nlfm(outputDir) in MATLAB first and pass pressure.bin.'}
 $GeneralNlfmFrame=(Resolve-Path -LiteralPath $GeneralNlfmFrame).Path
}
# Resolve caller-relative inputs before changing working directory.
if($DdsWrapper){$DdsWrapper=(Resolve-Path -LiteralPath $DdsWrapper).Path}
if(Test-Path -LiteralPath $OutputDirectory){throw 'OutputDirectory must be new to prevent stale simulation results'}
$Out=(New-Item -ItemType Directory -Path $OutputDirectory).FullName
$records=[Collections.Generic.List[object]]::new()
$summary=[ordered]@{status='RUNNING';scope='Behavioral simulation only. Board top is syntax checked, not elaborated. No timing/CDC signoff, hardware or analog measurement.';tests=$Tests;records=$records;vivado=$Vivado;output=$Out}
function Save-Summary {$summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Out 'verification.json') -Encoding utf8}
function Run-Checked([string]$exe,[string[]]$arguments,[string]$logName){
 $log=Join-Path $Out $logName
 & $exe @arguments > $log 2>&1
 $code=$LASTEXITCODE
 $content=Get-Content -LiteralPath $log -Raw
 if($code -ne 0 -or $content -match '(?im)\bFatal:|\bError:|\bERROR\s*:|\$fatal'){throw "Tool failure ($code): $exe; see $log"}
 return $content
}
function Tool([string]$name){
 $path=Join-Path $Vivado "bin/$name.bat"
 if(!(Test-Path -LiteralPath $path)){throw "Missing Vivado tool: $path"}
 return $path
}
Push-Location $Out
try {
 Save-Summary
 if($Tests -contains 'tb_general_nlfm'){
  Copy-Item -LiteralPath $GeneralNlfmFrame -Destination 'pressure.bin'
 }
 if(!$DdsWrapper){
  $config=Get-Content -LiteralPath (Join-Path $Root 'fpga/ip/dds_sine_generator_config.json') -Raw | ConvertFrom-Json
  $properties=foreach($property in $config.PSObject.Properties){
   if($property.Value -match '[{}\r\n]'){throw "Unsupported Tcl property value: $($property.Name)"}
   'CONFIG.'+$property.Name+' {'+[string]$property.Value+'}'
  }
  @('create_project dds_verification ./dds_ip -part xczu47dr-ffve1156-2-e -force',
   'create_ip -name dds_compiler -vendor xilinx.com -library ip -version 6.0 -module_name dds_sine_generator',
   ('set_property -dict [list '+($properties -join ' ')+'] [get_ips dds_sine_generator]'),
   'generate_target simulation [get_ips dds_sine_generator]','exit') | Set-Content -LiteralPath (Join-Path $Out 'generate_dds.tcl') -Encoding ascii
  $null=Run-Checked (Tool 'vivado') @('-mode','batch','-source','generate_dds.tcl','-notrace') 'generate_dds.log'
  $wrappers=@(Get-ChildItem -LiteralPath (Join-Path $Out 'dds_ip') -Recurse -Filter 'dds_sine_generator.vhd' | Where-Object {$_.Directory.Name -eq 'sim'})
  if($wrappers.Count -ne 1){throw 'Expected exactly one generated DDS simulation wrapper'}
  $DdsWrapper=$wrappers[0].FullName
 }
 $vhdl=Get-Content -LiteralPath $DdsWrapper -Raw
 $match=[regex]::Match($vhdl,'(?i)LIBRARY\s+(dds_compiler_v\w+)\s*;')
 if(!$match.Success){throw 'DDS vendor library not found in VHDL wrapper'}
 $ddsLibrary=$match.Groups[1].Value
 $summary.dds_wrapper=$DdsWrapper;$summary.dds_library=$ddsLibrary
 $null=Run-Checked (Tool 'xvhdl') @('--work','work',$DdsWrapper) 'compile_dds.log'
 $null=Run-Checked (Tool 'xvlog') @('--sv','--work','xpm',(Join-Path $Vivado 'data/ip/xpm/xpm_cdc/hdl/xpm_cdc.sv'),(Join-Path $Vivado 'data/ip/xpm/xpm_memory/hdl/xpm_memory.sv')) 'compile_xpm.log'
 $sources=@(Get-ChildItem (Join-Path $Root 'fpga/rtl/*') -File | Where-Object {$_.Extension -in '.v','.sv'} | Sort-Object Name | ForEach-Object {$_.FullName})
 $sources+=@(Get-ChildItem (Join-Path $Root 'tests/rtl/*.sv') -File | Sort-Object Name | ForEach-Object {$_.FullName})
 $sources+=Join-Path $Vivado 'data/verilog/src/glbl.v'
 $null=Run-Checked (Tool 'xvlog') (@('--sv','--work','work')+$sources) 'compile_rtl.log'
 if($Tests -contains 'tb_rf_envelope'){
  $null=Run-Checked $Python @((Join-Path $Root 'tools/prepare_envelope_fixtures.py'),(Join-Path $Out 'fixtures')) 'fixtures.log'
  Copy-Item (Join-Path $Out 'fixtures/*.mem') -Destination $Out
 }
 if($Tests -contains 'tb_hop_random'){
  # Same independent oracle cases as verify_hop_random.py; no Linux launcher.
  @'
from pathlib import Path
sizes=[2,3,5,127,129,255,256,3,129]
counts=[10000,150000,150000,150000,150000,150000,240000,1000,1000]
seeds=[1]*7+[123,0xffffffff]
lines=0
with Path('random_expected.mem').open('w') as f:
    for n,count,state in zip(sizes,counts,seeds):
        last=None
        for _ in range(count):
            limit=n-(last is not None)
            mask=(1<<(limit-1).bit_length())-1
            for attempt in range(1024):
                state^=(state<<13)&0xffffffff
                state^=state>>17
                state^=(state<<5)&0xffffffff
                point=(state>>24)&mask
                if point<limit: break
            else: raise AssertionError('random watchdog')
            if last is not None and point>=last: point+=1
            assert point!=last
            last=point
            f.write(f'{state:08x}{point:02x}\n')
            lines+=1
assert lines==1002000
print('ORACLE_PASS',lines)
'@ | Set-Content -LiteralPath (Join-Path $Out 'random_oracle.py') -Encoding utf8
  $null=Run-Checked $Python @((Join-Path $Out 'random_oracle.py')) 'oracle.log'
 }
 foreach($test in $Tests){
  $null=Run-Checked (Tool 'xelab') @("work.$test",'work.glbl','-L',$ddsLibrary,'-L','xpm','-L','unisims_ver','-s',$test,'-debug','typical','-mt','off') ($test+'.elaborate.log')
  $logName=$test+'.run.log'
  $content=Run-Checked (Tool 'xsim') @($test,'--runall') $logName
  if(!$content.Contains($markers[$test])){throw "Missing PASS marker for $test; see $logName"}
  $records.Add([ordered]@{test=$test;status='PASS';log=$logName;marker=$markers[$test]})
  Save-Summary;Write-Host "$test PASS"
 }
 $summary.status='PASS';Save-Summary
 Write-Host "Verification: $(Join-Path $Out 'verification.json')"
} catch {
 $summary.status='FAIL';$summary.error=$_.Exception.Message;Save-Summary
 throw
} finally {Pop-Location}

