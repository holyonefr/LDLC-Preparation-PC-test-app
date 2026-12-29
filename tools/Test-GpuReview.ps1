# No network, hardware access, software installation or dashboard writes.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'modules/60.Gpu.ps1')
$script:n=0
function Check($test,$reason){if(!$test){throw $reason};$script:n++}
function Stop-IfRequested {}
function Write-Section {}
function Write-ProgressFile {}
function Write-Step {}
function Write-Info {}
function Write-Ok {}
function Write-Warn($text){$script:warnings+=$text}
function Start-Sleep {}
function Test-LDLCStopRequestError {return $false}
function Invoke-WebRequest {
    if($script:offline){throw 'catalogue indisponible'}
    @{Content="<LookupValueSearch><LookupValues><LookupValue><Name>GeForce RTX 4070 Ti</Name><ParentID>40</ParentID><Value>123</Value></LookupValue><LookupValue><Name>GeForce RTX 4070 Laptop GPU</Name><ParentID>41</ParentID><Value>456</Value></LookupValue>$script:extra</LookupValues></LookupValueSearch>"}
}
function Invoke-RestMethod {
    param($Uri)
    $script:url=$Uri
    @{Success=1;IDS=@(@{downloadInfo=@{DownloadURL='https://download.nvidia.com/fake.exe';NameLocalized='Game Ready';Version='555.55'}})}
}
function New-LDLCOfficialInstallerSource {param($Url,$Provider) [pscustomobject]@{Url=$Url;Provider=$Provider}}
$nv=[pscustomobject]@{Name='NVIDIA GeForce RTX 4070';PNPDeviceID='PCI\VEN_10DE&DEV_2786';AdapterCompatibility='NVIDIA'}
$amd=[pscustomobject]@{Name='AMD Radeon RX 7600';PNPDeviceID='PCI\VEN_1002&DEV_7480';AdapterCompatibility='AMD'}
$intel=[pscustomobject]@{Name='Intel Arc A770';PNPDeviceID='PCI\VEN_8086&DEV_56A0&SUBSYS_12345678\1';AdapterCompatibility='Intel'}
$context=@{GpuName=$nv.Name;PnpDeviceId=$nv.PNPDeviceID}
foreach($offline in $true,$false){
    $script:url=''
    $source=Resolve-LDLCNvidiaDriverOfficialSources $context
    Check ($script:url -match '&deviceID=2786&' -and $script:url -notmatch 'pfid=') 'Wrong desktop variant'
}
$context.PnpDeviceId=''
$threw=$false
try{Resolve-LDLCNvidiaDriverOfficialSources $context|Out-Null}catch{$threw=$true}
Check $threw 'Unverified variant'
$extra='<LookupValue><Name>GeForce RTX 4070</Name><ParentID>42</ParentID><Value>789</Value></LookupValue>'
$source=Resolve-LDLCNvidiaDriverOfficialSources $context
Check ($script:url -match '&pfid=789&') 'Exact match ignored'
$extra+=$extra
$threw=$false
try{Resolve-LDLCNvidiaDriverOfficialSources $context|Out-Null}catch{$threw=$true}
Check $threw 'Duplicate catalogue ID accepted'
function Get-LDLCGpuAdapters {$script:devices}
function Install-LDLCNvidiaStack {param($StartPercent,$GpuName,$PnpDeviceId,[switch]$Professional) $script:called+='NVIDIA'}
function Install-LDLCAmdStack {$script:called+='AMD'}
$script:devices=@($nv,$amd);$script:called=@()
Install-LDLCGpuDriversAndApps 6>$null
Check (($called -join ',') -eq 'NVIDIA,AMD') 'Mixed GPUs'
function New-PreparationWindowsUpdateInstallContext {
    $session=[pscustomobject]@{Busy=$script:busy}
    $session|Add-Member ScriptMethod CreateUpdateInstaller {return @{IsBusy=$this.Busy}}
    $searcher=[pscustomobject]@{Available=$script:available}
    $searcher|Add-Member ScriptMethod Search {param($criteria);$script:query=$criteria;return @{ResultCode=2; Updates=$this.Available}}
    @{Session=$session;Searcher=$searcher;Updates=(New-Object Collections.ArrayList)}
}
function Invoke-LDLCWindowsUpdateDownload {param($Updates) $script:downloads++;@{Updates=$Updates}}
function Invoke-LDLCWindowsUpdateInstall {param($Updates) $script:installs++;@{ResultCode=2;FailedCount=0;RebootRequired=$false}}
function Get-LDLCGpuHardwareRecords {param($ClassName) $script:drivers}
$script:downloads=0;$script:installs=0
$script:devices=@($intel)
$script:available=@(@{DriverClass='Display';DriverProvider='Intel Corporation';DriverHardwareID='PCI\VEN_8086&DEV_56A0';EulaAccepted=$true})
$script:drivers=@(@{DeviceClass='DISPLAY';DeviceID=$intel.PNPDeviceID;IsSigned=$true;DriverProviderName='Intel';DriverVersion='32.0.101.1234'})
$script:warnings=@()
Complete-LDLCGpuReview
Check ($script:query -match "Type='Driver'" -and $script:query -match 'BrowseOnly=0') 'Unexpected update search'
Check ($script:downloads -eq 1 -and $script:installs -eq 1) 'Arc install'
Check ($script:LDLCGpuSummary -match '32.0.101.1234' -and !$script:warnings.Count) 'Arc summary'
$script:available[0].DriverHardwareID='PCI\VEN_8086&DEV_56A1'
Complete-LDLCGpuReview
$script:available[0].DriverHardwareID='PCI\VEN_8086&DEV_56A0'
$script:available[0].DriverClass='SoftwareComponent'
Complete-LDLCGpuReview
$script:available[0].DriverClass='Display'
$script:available+=$script:available
Complete-LDLCGpuReview
$script:available=@()
$script:drivers[0].IsSigned=$false
Complete-LDLCGpuReview
Check ($script:downloads -eq 1 -and $script:installs -eq 1) 'Wrong or ambiguous driver installed'
Check ($script:warnings.Count -ge 2 -and $script:LDLCGpuSummary -match 'non confirme') 'Missing warning'
$script:devices=@($amd,$nv)
$script:drivers=@(@{DeviceID=$amd.PNPDeviceID;DriverProviderName='AMD';DeviceClass='DISPLAY';DriverVersion='31.1';IsSigned=$true},@{DeviceID=$nv.PNPDeviceID;DriverProviderName='NVIDIA';DeviceClass='DISPLAY';DriverVersion='32.1';IsSigned=$true})
$script:LDLCCheckAdrenalin=$true
function Get-LDLCAmdSoftwareInstallation {param([switch]$Refresh) @{DisplayVersion='26.1.1';ExePath='fixture'}}
function Get-LDLCNvidiaAppInstallation {param([switch]$Refresh) @{DisplayVersion='11.2';ExePath='fixture'}}
Complete-LDLCGpuReview
Check ($script:LDLCGpuSummary -match 'Adrenalin 26.1.1' -and $script:LDLCGpuSummary -match 'NVIDIA App 11.2') 'Apps missing from summary'
"OK GPU review $script:n checks"
