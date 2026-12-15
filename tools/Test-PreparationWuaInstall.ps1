param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1')
$script:checks=0
function Assert($Value,$Text){if(-not $Value){throw $Text};$script:checks++}
function Stop-IfRequested {if($script:cancel){throw 'LDLC_STOP_REQUESTED'}}
function Write-Info($Text){}
function New-PreparationWindowsUpdateInstallContext {
 $installer=[pscustomobject]@{IsBusy=$script:busy}
 $session=[pscustomobject]@{Installer=$installer};$session|Add-Member ScriptMethod CreateUpdateInstaller {$this.Installer}
 $update=[pscustomobject]@{Title='Required software fixture';EulaAccepted=$false};$update|Add-Member ScriptMethod AcceptEula {$this.EulaAccepted=$true;$script:eula++}
 $search=[pscustomobject]@{ResultCode=$script:searchCode;Updates=@($update)}
 $searcher=[pscustomobject]@{Result=$search};$searcher|Add-Member ScriptMethod Search {param($Criteria);$script:criteria=$Criteria;$this.Result}
 [pscustomobject]@{Session=$session;Searcher=$searcher;Updates=(New-Object Collections.ArrayList)}
}
function Invoke-LDLCWindowsUpdateDownload {
 param($UpdateSession,$Updates,$Label,$ProgressPercent)
 $script:downloads++;Assert ($ProgressPercent -lt 100) 'Download was declared complete prematurely'
 $downloaded=@($Updates)
 if($script:partial){$downloaded=@()}
 [pscustomobject]@{Updates=$downloaded}
}
function Invoke-LDLCWindowsUpdateInstall {
 param($UpdateSession,$Updates,$Label,$ProgressPercent)
 $script:installs++;Assert ($ProgressPercent -lt 100) 'Install was declared complete prematurely'
 if($script:installThrow){throw 'Native installer failure fixture'}
 [pscustomobject]@{FailedCount=$script:failed;ResultCode=2;RebootRequired=$script:reboot}
}
$script:searchCode=2;$script:busy=$false;$script:downloads=0;$script:installs=0;$script:eula=0
$result=Install-PreparationRequiredWindowsUpdates
Assert ($script:downloads -eq 1 -and $script:installs -eq 1 -and $script:eula -eq 1) 'Required work was not downloaded/installed/licensed'
Assert ($script:criteria -ceq "IsInstalled=0 and IsHidden=0 and BrowseOnly=0 and Type='Software'") 'Drivers or optional packages were selected'
Assert (-not $result.Busy -and -not $result.RebootRequired) 'False busy/reboot result'
$script:busy=$true;$result=Install-PreparationRequiredWindowsUpdates
Assert ($result.Busy -and $script:downloads -eq 1 -and $script:installs -eq 1) 'Competing installer was started'
$script:busy=$false;$script:partial=$true;$before=$script:installs;$rejected=$false
try{Install-PreparationRequiredWindowsUpdates|Out-Null}catch{$rejected=$_.Exception.Message -match 'incomplet'}
Assert ($rejected -and $script:installs -eq $before) 'Partial download became an install/success'
$script:partial=$false;$script:failed=1;$rejected=$false
try{Install-PreparationRequiredWindowsUpdates|Out-Null}catch{$rejected=$_.Exception.Message -match 'en echec'}
Assert $rejected 'Required install failure became success'
$script:failed=0;$script:installThrow=$true;$rejected=$false
try{Install-PreparationRequiredWindowsUpdates|Out-Null}catch{$rejected=$_.Exception.Message -match 'Native installer failure'}
Assert $rejected 'Native installation exception was swallowed'
$script:installThrow=$false;$script:reboot=$true;$result=Install-PreparationRequiredWindowsUpdates
Assert $result.RebootRequired 'Real reboot dependency lost'
$script:searchCode=3;$rejected=$false
try{Install-PreparationRequiredWindowsUpdates|Out-Null}catch{$rejected=$_.Exception.Message -match 'recherche obligatoire incomplete'}
Assert $rejected 'Partial search became complete'
$script:searchCode=2;$script:cancel=$true;$rejected=$false
try{Install-PreparationRequiredWindowsUpdates|Out-Null}catch{$rejected=$_.Exception.Message -match 'LDLC_STOP_REQUESTED'}
Assert $rejected 'Cancellation between native phases lost'
Assert (-not (Test-PreparationWindowsUpdateCommitActive)) 'Critical lock leaked after result/failure'
Write-Host "Mandatory Windows Update installation: $script:checks checks passed with simulated COM/results; no Windows update installed by this fixture."
