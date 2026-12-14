param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1')
$script:warnings=New-Object 'Collections.Generic.List[string]'
$script:queries=New-Object 'Collections.Generic.List[string]'
function Stop-IfRequested {}
function Test-LDLCStopRequestError($ErrorRecord){return $false}
function Write-Info($Text){}
function Write-Warn($Text){$script:warnings.Add($Text)}
function Get-LDLCDefaultAppState {
    param($Application)
    $script:queries.Add($Application)
    if($script:denied){throw 'Association query denied'}
    [pscustomobject]@{Confirmed=($Application -ne $script:missing);Associations=@([pscustomobject]@{Association='.html';ProgId='MSEdgeHTM';Executable='msedge.exe';Error=''})}
}
Confirm-PreparationDefaultApplications
if($script:queries.Count -ne 2 -or $script:warnings.Count){throw 'Healthy defaults yielded a warning'}
$script:queries.Clear();$script:missing='Chrome'
Confirm-PreparationDefaultApplications
if($script:warnings.Count -ne 1 -or $script:warnings[0] -notmatch 'MSEdgeHTM'){throw 'Actual failed Chrome defaults not reported'}
$script:warnings.Clear();$script:queries.Clear();$script:missing='Adobe'
Confirm-PreparationDefaultApplications -Applications Chrome
if($script:queries.Count -ne 1 -or $script:queries[0] -ne 'Chrome' -or $script:warnings.Count){throw 'ADDON falsely required Adobe'}
$script:denied=$true
Confirm-PreparationDefaultApplications -Applications Chrome
if($script:warnings.Count -ne 1 -or $script:warnings[0] -notmatch 'denied'){throw 'Unreadable state silently accepted'}
Write-Host 'Final settings: healthy defaults, real Chrome mismatch, ADDON without Adobe, unreadable state passed; native association API uses existing edition module.'
