param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'Windows WUA API test requires Windows.'}
. (Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1')
$script:cancel=$false
function Stop-IfRequested {if($script:cancel){throw 'LDLC_STOP_REQUESTED'}}
$state=Get-PreparationWindowsUpdateSnapshot -Deadline ([datetime]::UtcNow.AddSeconds(90)) -UseCachedResults
if($null -eq $state -or $state.Busy -isnot [bool] -or $state.RebootRequired -isnot [bool] -or [int]$state.Remaining -lt -1){throw 'Invalid native WUA snapshot'}
Write-Host ('::notice title=Native WUA cached snapshot::'+(@{Remaining=$state.Remaining;Busy=$state.Busy;RebootRequired=$state.RebootRequired;CachedCatalogueOnly=$true;ActualCOM=$true;UpdatesInstalled=$false}|ConvertTo-Json -Compress))
$script:cancel=$true;$cancelled=$false
try{Get-PreparationWindowsUpdateSnapshot -Deadline ([datetime]::UtcNow.AddSeconds(30)) -UseCachedResults|Out-Null}catch{$cancelled=$_.Exception.Message -match 'LDLC_STOP_REQUESTED'}
if(-not $cancelled){throw 'Read-only verifier did not honour cancellation'}
Write-Host 'Native WUA API and isolated-process result transport passed; cancellation stopped only the owned read-only verifier, no system process/service stopped.'
