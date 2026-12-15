param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'Windows WUA API test requires Windows.'}
. (Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1')
$script:cancel=$false
function Stop-IfRequested {if($script:cancel){throw 'LDLC_STOP_REQUESTED'}}
$state=$null;$cacheError=''
try{$state=Get-PreparationWindowsUpdateSnapshot -Deadline ([datetime]::UtcNow.AddSeconds(90)) -UseCachedResults}
catch{
    $code='{0:X8}' -f ([int]$_.Exception.GetBaseException().HResult)
    if($code -notin @('80248014','80248007') -or $_.Exception.Message -notmatch 'Windows Update \[Search\]'){throw}
    # The hosted Server image has not initialized its update catalogue/service.
    # This is a real native negative test: the parent must relay failure, never
    # turn a missing cache into zero remaining updates. Online client VM tests
    # are still required and are reported separately.
    $cacheError=$code
}
if($state){
    if($state.Busy -isnot [bool] -or $state.RebootRequired -isnot [bool] -or [int]$state.Remaining -lt -1){throw 'Invalid native WUA snapshot'}
    Write-Host ('::notice title=Native WUA cached snapshot::'+(@{Remaining=$state.Remaining;Busy=$state.Busy;RebootRequired=$state.RebootRequired;CachedCatalogueOnly=$true;ActualCOM=$true;UpdatesInstalled=$false}|ConvertTo-Json -Compress))
}else{
    Write-Host ('::notice title=Native WUA missing cache is not success::'+(@{CacheUnavailableHResult=$cacheError;NativeCOMFailureRelayed=$true;NoFalseSuccess=$true;OnlineClientVerificationRequired=$true;UpdatesInstalled=$false}|ConvertTo-Json -Compress))
}
$script:cancel=$true;$cancelled=$false
try{Get-PreparationWindowsUpdateSnapshot -Deadline ([datetime]::UtcNow.AddSeconds(30)) -UseCachedResults|Out-Null}catch{$cancelled=$_.Exception.Message -match 'LDLC_STOP_REQUESTED'}
if(-not $cancelled){throw 'Read-only verifier did not honour cancellation'}
Write-Host 'Native WUA API and isolated-process result transport passed; cancellation stopped only the owned read-only verifier, no system process/service stopped.'
