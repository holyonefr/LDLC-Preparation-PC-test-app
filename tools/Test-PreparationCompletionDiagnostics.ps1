param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1')
. (Join-Path $RepositoryRoot 'modules/00.Core.ps1')
$script:checks=0
function Assert($Condition,[string]$Message) { if(-not $Condition){throw $Message};$script:checks++ }
$dir=Join-Path ([IO.Path]::GetTempPath()) ('completion-test-'+[guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $dir)
function Get-LDLCRuntimeRoot { return $dir }
function Write-ProgressFile { param($Percent,$Message) }
function Write-LDLCLocalLog { param($Level,$Text) }
function Add-LDLCTelemetryEvent { param($Message,$Severity) }
function Test-LDLCTelemetryInformationalWarningMessage { param($Message) return $Message -eq 'Informational fixture' }
function Get-WinEvent {
    param($FilterHashtable,$ErrorAction)
    Assert ($FilterHashtable.StartTime -eq $script:PreparationStartedAt) 'Events not scoped to current run'
    foreach($name in @('SystemSettings.exe','Other.exe')) {
        $event=[pscustomobject]@{TimeCreated=Get-Date;RecordId=42;Id=1000;ProviderName='Application Error';FixtureName=$name}
        $event|Add-Member ScriptMethod ToXml { '<Event><EventData><Data Name="AppName">'+$this.FixtureName+'</Data><Data Name="ModuleName">SettingsHandlers.dll</Data><Data Name="ExceptionCode">c0000005</Data></EventData></Event>' }
        $event
    }
}
try {
    Start-PreparationCompletionTracking
    $events=@(Get-PreparationSettingsCrash -Since $script:PreparationStartedAt)
    Assert ($events.Count -eq 1) 'Unrelated crash counted'
    Assert ($events[0].Module -eq 'SettingsHandlers.dll') 'Faulting module missing'
    Assert ((Complete-PreparationChecks) -eq 'warning') 'Settings crash silently marked successful'
    Assert (@(Get-ChildItem -LiteralPath $dir -Filter 'Settings-diagnostic-*.json').Count -eq 1) 'Evidence missing'
    function Get-WinEvent { param($FilterHashtable,$ErrorAction) }
    Start-PreparationCompletionTracking
    Assert ((Complete-PreparationChecks) -eq 'success') 'No crashes not successful'
    Write-Warn 'Informational fixture'
    Assert ((Complete-PreparationChecks) -eq 'success') 'False warning'
    Write-Warn 'Real nonblocking anomaly'
    Assert ((Complete-PreparationChecks) -eq 'warning') 'Real warning lost'
    Write-Err 'Required operation failed'
    Assert ((Complete-PreparationChecks) -eq 'failed') 'Essential failure lost'
    Start-PreparationCompletionTracking
    function Get-WinEvent { param($FilterHashtable,$ErrorAction) throw 'Access denied fixture' }
    Assert ((Complete-PreparationChecks) -eq 'warning') 'Unreadable logs treated as proof of no crash'
    $settings=Get-Content -LiteralPath (Join-Path $RepositoryRoot 'modules/70.DefaultApps.ps1') -Raw
    $taskbar=Get-Content -LiteralPath (Join-Path $RepositoryRoot 'modules/72.ChromeTaskbar.ps1') -Raw
    Assert (($settings+$taskbar) -notmatch 'Get-Process explorer[^\r\n]*Stop-Process') 'Forced shell restart remains'
    Write-Host "Completion diagnostics: $script:checks checks passed. Windows Event Log and UI remain native tests."
} finally { Remove-Item -LiteralPath $dir -Recurse -Force }
