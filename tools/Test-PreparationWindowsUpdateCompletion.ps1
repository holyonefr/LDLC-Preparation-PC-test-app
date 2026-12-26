param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1')
$script:checks=0
function Assert($Value,$Message){if(-not $Value){throw $Message};$script:checks++}
function Write-Info($Text){}
function Write-Warn($Text){$script:warnings++}
function Write-ProgressFile($Percent,$Text){Assert ($Percent -lt 100) '100 before completion'}
function Stop-IfRequested {if($script:cancel){throw 'LDLC_STOP_REQUESTED'}}
function Start-Sleep {param($Milliseconds)}
function Get-PreparationWindowsUpdateSnapshot {
    param($Deadline)
    if($script:busyErrorsLeft -gt 0){$script:busyErrorsLeft--;throw [Exception]::new('COM wrapper fixture',[Runtime.InteropServices.COMException]::new('Windows operation already in progress', -2145124343))}
    $index=[math]::Min($script:index,$script:states.Count-1);$script:index++
    if($script:queryFailure){throw 'WUA query denied'}
    return $script:states[$index]
}
function Install-PreparationRequiredWindowsUpdates {
    $script:installCalls++
    if ($script:installReboot) { Write-Warn 'The installation adapter requires a reboot.' }
    [pscustomobject]@{ Busy = $false; RebootRequired = [bool]$script:installReboot }
}
function State($Busy,$Remaining,$Reboot=$false){[pscustomobject]@{Busy=$Busy;Remaining=$Remaining;RebootRequired=$Reboot}}
$script:index=0;$script:warnings=0;$script:states=@((State $true 2),(State $false 1),(State $false 0),(State $false 0))
Wait-PreparationWindowsUpdateCompletion -PollMilliseconds 1
Assert ($script:index -eq 4) 'Did not wait for real completion'
Assert ($script:installCalls -eq 1) 'Pending idle updates were not explicitly installed'
Assert ($script:warnings -eq 0) 'False warning for completed updates'
$script:index=0;$script:states=@((State $true 0 $true),(State $false 0 $true));$script:PendingReboot=$false
Wait-PreparationWindowsUpdateCompletion -PollMilliseconds 1
Assert ($script:index -eq 2) 'Pending reboot bypassed active installation'
Assert ($script:PendingReboot -and $script:warnings -eq 1) 'Reboot dependency lost'
$script:index=0;$script:warnings=0;$script:installReboot=$true;$script:PendingReboot=$false
$script:states=@((State $false 1),(State $false 0))
Wait-PreparationWindowsUpdateCompletion -PollMilliseconds 1
Assert ($script:PendingReboot -and $script:warnings -eq 1 -and $script:index -eq 1) 'Installation reboot was lost or counted twice'
$script:installReboot=$false
$script:index=0;$script:warnings=0;$script:busyErrorsLeft=2;$script:states=@((State $false 0),(State $false 0))
Wait-PreparationWindowsUpdateCompletion -PollMilliseconds 1
Assert ($script:busyErrorsLeft -eq 0 -and $script:index -eq 2) 'Transient WUA busy not awaited'
Assert ($script:warnings -eq 0) 'Transient WUA busy became a false warning'
$script:queryFailure=$true;$failed=$false
try{Wait-PreparationWindowsUpdateCompletion -PollMilliseconds 1}catch{$failed=$true}
Assert $failed 'Unreadable WUA state became success'
$script:queryFailure=$false;$script:cancel=$true;$failed=$false
try{Wait-PreparationWindowsUpdateCompletion -PollMilliseconds 1}catch{$failed=$_.Exception.Message -match 'LDLC_STOP_REQUESTED'}
Assert $failed 'Cancellation lost'
Write-Host "Windows Update completion: $script:checks checks passed; native WUA snapshot not executed."
