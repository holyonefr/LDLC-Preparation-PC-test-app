$ErrorActionPreference='Stop'
. "$PSScriptRoot/../modules/30.Applications.ps1"
. "$PSScriptRoot/../modules/60.Gpu.ps1"
function Start-Sleep {param($Seconds)}
function Write-Step {}
function Write-Warn {}
function Write-Err {}
function Write-Ok {}
function Ensure-LDLCGpuDesktopShortcut {}
function Write-ProgressFile {param($p,$msg) $script:messages+=$msg}
function Invoke-WebRequest {
    [pscustomobject]@{Content='https://download.nvidia.com/NVIDIA_app_v11.2.exe https://baddownload.nvidia.com/NVIDIA_app_v99.2.exe https://us.download.nvidia.com/NVIDIA_app_v11.10.exe https://us.download.nvidia.com/NVIDIA_app_v11.10.exe'}
}
$s=@(Resolve-LDLCNvidiaAppOfficialSources)
if($s.Count -ne 2 -or $s[0].Version -ne '11.10'){throw 'Catalogue NVIDIA'}
foreach($len in -1,12,13){
    $script:messages=@()
    $output=[IO.MemoryStream]::new()
    $failed=$false
    try {Copy-LDLCGpuStream ([IO.MemoryStream]::new([byte[]]::new(12))) $output $len test 80 10}
    catch {if($_ -notlike '*Transfert incomplet*'){throw};$failed=$true}
    if($failed -ne ($len -eq 13) -or $output.Length -ne 12 -or ($messages[0] -match '%') -ne ($len -gt 0) -or $messages[0] -match '100%'){throw 'Stream'}
}
$script:n=0
$path=[IO.Path]::GetTempFileName()
Invoke-LDLCGpuRequest test { $script:n++;if($script:n -lt 3){throw 'interruption'} } $path
if($n -ne 3 -or (Test-Path $path)){throw 'Retry'}
$script:n=0
try {Invoke-LDLCGpuRequest test {$script:n++;Receive-LDLCGpuFile 'https://download.nvidia.com.invalid/x' $path 10};throw 'Allowed'}
catch [Security.SecurityException] {}
if($n -ne 1){throw 'Rejected domain retried'}
function Get-LDLCNvidiaAppLatestSource { @{Version=$script:target;Url='https://download.nvidia.com/test.exe'} }
function Get-LDLCNvidiaAppInstallation {if($script:installed){@{DisplayVersion=$script:installed}}}
function Invoke-LDLCOfficialInstaller {param($ValidationScript) $script:installed=$script:after;@{Success=(& $ValidationScript)}}
foreach($case in @(
    @('','11.0','11.0',$false),@('11.0','','',$false),@('11.0','10.0','10.1',$false),
    @('11.0','10.0','unknown',$false),@('11.0','','11.0',$true),@('11.0','11.1','',$true)
)){
    $script:target,$script:installed,$script:after,$wanted=$case
    if((Install-LDLCNvidiaAppIfNeeded) -ne $wanted){throw "Version NVIDIA $case"}
}
'OK GPU transfers, retries, catalogue and NVIDIA App validation'
