# Current contract replaces the historical forced Explorer restart.
[CmdletBinding()]
param([string]$ModuleRoot='')
$ErrorActionPreference='Stop'
if(-not $ModuleRoot){$ModuleRoot=Join-Path (Split-Path -Parent $PSScriptRoot) 'modules'}
. (Join-Path $ModuleRoot '70.DefaultApps.ps1')
. (Join-Path $ModuleRoot '72.ChromeTaskbar.ps1')
$script:checks=0
function Assert($Value,$Message){if(-not $Value){throw $Message};$script:checks++}
function Write-Section($Text){}
function Write-ProgressFile($Percent,$Text){}
function Write-Info($Text){}
function Write-Ok($Text){}
function Write-Warn($Text){$script:warnings++}
function Stop-IfRequested {if($script:cancel){throw [OperationCanceledException]::new('fixture stop')}}
function Test-LDLCStopRequestError($ErrorRecord){return $ErrorRecord.Exception -is [OperationCanceledException]}
function Get-LDLCChromeExecutablePath {if($script:missing){return $null};return 'C:\Fixture\chrome.exe'}
function Stop-Process {throw 'Never kill a system process'}
function Start-Process {throw 'Never restart a system process'}
function Send-PreparationShellRefresh {$script:refresh++;if($script:refreshFailure){throw 'fixture notification failure'}}
function Get-LDLCChromeTaskbarPinState {throw 'Unexpected pin confirmation'}
$previous=$env:LOCALAPPDATA
$temp=Join-Path ([IO.Path]::GetTempPath()) ('Chrome-SafeRefresh-'+[guid]::NewGuid().ToString('N'))
try {
    foreach($case in @('normal','missing','write-failure','refresh-failure','cancel')) {
        $env:LOCALAPPDATA=Join-Path $temp $case;[void][IO.Directory]::CreateDirectory($env:LOCALAPPDATA)
        $layout=Join-Path $env:LOCALAPPDATA 'Microsoft/Windows/Shell/LayoutModification.xml'
        $script:missing=$case -eq 'missing';$script:refreshFailure=$case -eq 'refresh-failure';$script:cancel=$case -eq 'cancel';$script:refresh=0;$script:warnings=0
        if($case -eq 'write-failure'){[void][IO.Directory]::CreateDirectory($layout)}
        $stopped=$false;$result=$false
        try {$result=Invoke-LDLCChromeTaskbarPinBeforeWindowsUpdate -ProgressPercent 90} catch {if(Test-LDLCStopRequestError $_){$stopped=$true}else{throw}}
        if($case -eq 'cancel'){Assert $stopped 'Cancellation lost';continue}
        Assert ($result -eq ($case -in @('normal','refresh-failure'))) ($case+': wrong result')
        Assert ($script:refresh -eq [int]($case -in @('normal','refresh-failure'))) ($case+': wrong refresh count')
        Assert ($script:warnings -eq [int]($case -ne 'normal')) ($case+': warning mismatch')
        if(Test-Path -LiteralPath $layout -PathType Leaf){
            [xml]$xml=[IO.File]::ReadAllText($layout)
            $ns=New-Object Xml.XmlNamespaceManager($xml.NameTable)
            $ns.AddNamespace('l','http://schemas.microsoft.com/Start/2014/LayoutModification');$ns.AddNamespace('t','http://schemas.microsoft.com/Start/2014/TaskbarLayout')
            Assert ($xml.SelectSingleNode('//l:CustomTaskbarLayoutCollection',$ns).PinListPlacement -eq 'Append') 'Existing pins must be preserved'
            Assert ($xml.SelectSingleNode('//t:DesktopApp',$ns).DesktopApplicationID -eq 'Chrome') 'Wrong app in layout'
        }
    }
    $source=(Get-Content -LiteralPath (Join-Path $ModuleRoot '70.DefaultApps.ps1') -Raw)+(Get-Content -LiteralPath (Join-Path $ModuleRoot '72.ChromeTaskbar.ps1') -Raw)
    Assert ($source -notmatch 'Get-Process explorer[^\r\n]*Stop-Process') 'Forced shell restart remains'
    Write-Host "Chrome taskbar: $script:checks checks passed; XML preserved, shell notification simulated; visual pin is not claimed."
} finally {[Environment]::SetEnvironmentVariable('LOCALAPPDATA',$previous,'Process');if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}
