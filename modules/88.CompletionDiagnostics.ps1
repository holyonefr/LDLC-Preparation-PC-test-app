# Shared completion checks. Event data is evidence, never inferred from an address.
function Start-PreparationCompletionTracking {
    $script:PreparationStartedAt = Get-Date
    $script:PreparationErrors = 0
    $script:PreparationWarnings = 0
    $script:PreparationChecksPerformed = $false
}

function Get-PreparationSettingsCrash {
    param([datetime]$Since)
    try { $events = @(Get-WinEvent -FilterHashtable @{ LogName='Application'; Id=1000,1001; StartTime=$Since } -ErrorAction Stop) }
    catch { if ($_.FullyQualifiedErrorId -match 'NoMatchingEventsFound') { return }; throw }
    foreach ($event in $events) {
        [xml]$xml = $event.ToXml()
        $data = @{}
        foreach ($item in $xml.Event.EventData.Data) { if ($item.Name) { $data[[string]$item.Name] = [string]$item.'#text' } }
        # Application Error uses AppName; WER uses P1. Do not match the free text
        # message (which can mention Settings as an unrelated path).
        $app = if ($data.ContainsKey('AppName')) { $data.AppName } else { $data.P1 }
        if ([IO.Path]::GetFileName([string]$app) -ine 'SystemSettings.exe') { continue }
        [pscustomobject]@{
            TimeCreated=$event.TimeCreated; RecordId=$event.RecordId; EventId=$event.Id
            Provider=$event.ProviderName; Application=$app; ApplicationVersion=$(if ($data.AppVersion) {$data.AppVersion} else {$data.P2})
            Module=$(if ($data.ModuleName) {$data.ModuleName} else {$data.P4}); ModuleVersion=$(if ($data.ModuleVersion) {$data.ModuleVersion} else {$data.P5})
            ExceptionCode=$(if ($data.ExceptionCode) {$data.ExceptionCode} else {$data.P7}); FaultingOffset=$(if ($data.FaultingOffset) {$data.FaultingOffset} else {$data.P8})
            ProcessId=$data.ProcessId; ReportId=$(if ($data.IntegratorReportId) {$data.IntegratorReportId} else {$data.ReportId})
            Data=$data
        }
    }
}

function Complete-PreparationChecks {
    $script:PreparationChecksPerformed = $true
    Write-ProgressFile 98 'Verification des resultats et des incidents Windows...' -IgnoreStopRequest
    try {
        $crashes = @(Get-PreparationSettingsCrash -Since $script:PreparationStartedAt)
        $report = [ordered]@{ StartedAt=$script:PreparationStartedAt; CheckedAt=(Get-Date); Crashes=$crashes }
        $path = Join-Path (Get-LDLCRuntimeRoot) ('Settings-diagnostic-' + $script:PreparationStartedAt.ToString('yyyyMMdd-HHmmss') + '.json')
        $report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop
        if ($crashes.Count) {
            # A temporal correlation alone does not establish a cause or an essential
            # failure. Failed required operations are recorded separately as errors.
            Write-Warn ('SystemSettings.exe a plante pendant la preparation. Rapport : ' + $path)
        }
    } catch {
        # No matching events is normal (Get-WinEvent NoMatchingEventsFound).
        if ($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound') {
            Write-Warn ('Diagnostic des evenements Windows indisponible : ' + $_.Exception.Message)
        }
    }
    if ($script:PreparationErrors -gt 0) { return 'failed' }
    if ($script:PreparationWarnings -gt 0) { return 'warning' }
    return 'success'
}

function Send-PreparationShellRefresh {
    # Notify the existing shell, without killing Explorer or any Settings host.
    if (-not ('PreparationShellNotify' -as [type])) {
        Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PreparationShellNotify {
    [DllImport("shell32.dll")] public static extern void SHChangeNotify(uint e, uint f, IntPtr a, IntPtr b);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern IntPtr SendMessageTimeout(IntPtr w, uint m, IntPtr p, string s, uint flags, uint timeout, out IntPtr result);
}
'@
    }
    $result = [IntPtr]::Zero
    [void][PreparationShellNotify]::SendMessageTimeout([IntPtr]0xffff, 0x1a, [IntPtr]::Zero, 'TraySettings', 2, 2000, [ref]$result)
    [PreparationShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
    Write-Info 'Notification des reglages envoyee au shell ; aucun processus systeme arrete. Le layout peut necessiter une nouvelle session Windows.'
}

function New-PreparationPrivateWorkspace {
    param([ValidatePattern('^[A-Za-z0-9-]+$')][string]$Prefix)
    $path=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) ($Prefix+'-'+[guid]::NewGuid().ToString('N'))
    $acl=New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true,$false)
    foreach($sid in @('S-1-5-18','S-1-5-32-544')){
        $rule=New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        $acl.AddAccessRule($rule)
    }
    return [IO.Directory]::CreateDirectory($path,$acl).FullName
}

function Get-PreparationWindowsUpdateSnapshot {
    param([datetime]$Deadline, [switch]$UseCachedResults)
    # WUA asynchronous BeginSearch with a null callback is not reliable through
    # PowerShell COM automation. A separate read-only process performs Search;
    # the parent remains cancellable and never kills a Windows system service.
    $workspace=New-PreparationPrivateWorkspace -Prefix AllInAppWuaVerify
    $resultPath=Join-Path $workspace 'result.json'
    $process=$null
    $scriptText=@'
$ErrorActionPreference='Stop'
$resultPath=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__RESULT__'))
$stage='SystemInfo'
try{
    $systemInfo=New-Object -ComObject Microsoft.Update.SystemInfo
    $stage='Session'
    $session=New-Object -ComObject Microsoft.Update.Session
    $stage='InstallerState'
    $installer=$session.CreateUpdateInstaller()
    $busy=[bool]$installer.IsBusy
    $reboot=[bool]$systemInfo.RebootRequired
    if($busy -or $reboot){$state=@{RebootRequired=$reboot;Busy=$busy;Remaining=$(if($busy){-1}else{0})}}
    else{
        $stage='Searcher'
        $searcher=$session.CreateUpdateSearcher()
        $searcher.Online=__ONLINE__
        $stage='Search'
        $search=$searcher.Search("IsInstalled=0 and IsHidden=0 and BrowseOnly=0 and Type='Software'")
        if([int]$search.ResultCode -ne 2){throw ('Recherche Windows Update incomplete : code '+$search.ResultCode)}
        $stage='Result'
        $state=@{RebootRequired=[bool]$systemInfo.RebootRequired;Busy=[bool]$installer.IsBusy;Remaining=[int]$search.Updates.Count}
    }
    $payload=@{Success=$true;Stage=$stage;State=$state}
}catch{
    $failure=$_.Exception.GetBaseException()
    $payload=@{Success=$false;Stage=$stage;Error=$failure.Message;HResult=[int]$failure.HResult}
}
$payload|ConvertTo-Json -Depth 5|Set-Content -LiteralPath ($resultPath+'.tmp') -Encoding UTF8
Move-Item -LiteralPath ($resultPath+'.tmp') -Destination $resultPath -Force
'@
    $scriptText=$scriptText.Replace('__RESULT__',[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($resultPath))).Replace('__ONLINE__',$(if($UseCachedResults){'$false'}else{'$true'}))
    try{
        $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($scriptText))
        $exe=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $process=Start-Process -FilePath $exe -ArgumentList @('-STA','-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$encoded) -PassThru -WindowStyle Hidden -ErrorAction Stop
        while(-not $process.HasExited){
            Stop-IfRequested
            if([datetime]::UtcNow -ge $Deadline){throw 'Delai de verification Windows Update depasse ; recherche non terminee.'}
            Start-Sleep -Milliseconds 250
        }
        Stop-IfRequested
        if($process.ExitCode -ne 0 -or -not(Test-Path -LiteralPath $resultPath)){throw 'Le processus de verification Windows Update ne retourne aucun resultat valide.'}
        $payload=Get-Content -LiteralPath $resultPath -Raw -Encoding UTF8|ConvertFrom-Json
        if(-not $payload.Success){throw [Runtime.InteropServices.COMException]::new(('Windows Update ['+$payload.Stage+'] : '+$payload.Error),[int]$payload.HResult)}
        if($null -eq $payload.State -or [int]$payload.State.Remaining -lt -1){throw 'Etat Windows Update invalide.'}
        return $payload.State
    }finally{
        if($process){
            if(-not $process.HasExited){$process.Kill();[void]$process.WaitForExit(5000)}
            $process.Dispose()
        }
        Remove-Item -LiteralPath $workspace -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-PreparationWindowsUpdateCommitActive {
    $lock=New-Object Threading.Mutex($false, 'Global\AllInAppWindowsUpdateCommit')
    $held=$false
    try{
        try{$held=$lock.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        return (-not $held)
    }finally{if($held){$lock.ReleaseMutex()};$lock.Dispose()}
}

function New-PreparationWindowsUpdateInstallContext {
    $session=New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID='All in App final verification'
    $searcher=$session.CreateUpdateSearcher()
    $searcher.Online=$true
    return [pscustomobject]@{Session=$session;Searcher=$searcher;Updates=(New-Object -ComObject Microsoft.Update.UpdateColl)}
}

function Install-PreparationRequiredWindowsUpdates {
    # Native USO commands are requests, not installation results. The real client
    # campaign left five mandatory updates pending. Complete these explicitly.
    # The preparation worker keeps its machine lock throughout. The UI defers
    # forced cancellation while this documented WUA transaction is in progress.
    Stop-IfRequested
    $lock=New-Object Threading.Mutex($false, 'Global\AllInAppWindowsUpdateCommit')
    $held=$false
    try{
        try{$held=$lock.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){return [pscustomobject]@{Busy=$true;RebootRequired=$false}}
        $context=New-PreparationWindowsUpdateInstallContext
        $installer=$context.Session.CreateUpdateInstaller()
        if($installer.IsBusy){return [pscustomobject]@{Busy=$true;RebootRequired=$false}}
        $search=$context.Searcher.Search("IsInstalled=0 and IsHidden=0 and BrowseOnly=0 and Type='Software'")
        if([int]$search.ResultCode -ne 2){throw 'Windows Update : recherche obligatoire incomplete avant installation.'}
        foreach($update in $search.Updates){
            Stop-IfRequested
            Write-Info ('Windows Update : mise a jour obligatoire detectee : '+[string]$update.Title)
            if(-not $update.EulaAccepted){$update.AcceptEula()}
            [void]$context.Updates.Add($update)
        }
        if($context.Updates.Count -eq 0){return [pscustomobject]@{Busy=$false;RebootRequired=$false}}
        Stop-IfRequested
        $download=Invoke-LDLCWindowsUpdateDownload -UpdateSession $context.Session -Updates $context.Updates -Label 'des mises a jour logicielles obligatoires' -ProgressPercent 98
        if($download.Updates.Count -ne $context.Updates.Count){throw 'Windows Update : telechargement obligatoire incomplet.'}
        Stop-IfRequested
        $result=Invoke-LDLCWindowsUpdateInstall -UpdateSession $context.Session -Updates $download.Updates -Label 'des mises a jour logicielles obligatoires' -ProgressPercent 98
        if($result.FailedCount -gt 0){throw ('Windows Update : '+$result.FailedCount+' installation(s) obligatoire(s) en echec.')}
        if([int]$result.ResultCode -notin @(2,3) -and -not $result.RebootRequired){throw ('Windows Update : installation incomplete, code '+$result.ResultCode)}
        return [pscustomobject]@{Busy=$false;RebootRequired=[bool]$result.RebootRequired}
    }finally{
        if($held){$lock.ReleaseMutex()};$lock.Dispose()
    }
}

function Test-PreparationWindowsUpdateBusyError {
    param($ErrorRecord)
    $exception=$ErrorRecord.Exception
    while($exception){
        if(('{0:X8}' -f ([int]$exception.HResult)) -in @('80240009','80240016')){return $true}
        $exception=$exception.InnerException
    }
    return $false
}

function Wait-PreparationWindowsUpdateCompletion {
    param([ValidateRange(1,7200)][int]$TimeoutSeconds=1800, [ValidateRange(1,30000)][int]$PollMilliseconds=10000)
    # Observe native kickoff and explicitly install mandatory software only when idle.
    # Never kill Windows Update, reboot, or equate command submission with success.
    $deadline=[datetime]::UtcNow.AddSeconds($TimeoutSeconds)
    $confirmedEmpty=0
    $lastState=''
    while ([datetime]::UtcNow -lt $deadline) {
        Stop-IfRequested
        try {$state=Get-PreparationWindowsUpdateSnapshot -Deadline $deadline}
        catch {
            if(-not (Test-PreparationWindowsUpdateBusyError $_)){throw}
            $state=[pscustomobject]@{RebootRequired=$false;Busy=$true;Remaining=-1}
        }
        $stateText='Windows Update : Busy='+$state.Busy+'; Remaining='+$state.Remaining+'; RebootRequired='+$state.RebootRequired
        if($stateText -ne $lastState){Write-Info $stateText;$lastState=$stateText}
        if(-not $state.Busy -and -not $state.RebootRequired -and $state.Remaining -gt 0){
            $started=[datetime]::UtcNow
            try{$installation=Install-PreparationRequiredWindowsUpdates}
            catch{if(Test-PreparationWindowsUpdateBusyError $_){$installation=[pscustomobject]@{Busy=$true;RebootRequired=$false}}else{throw}}
            # Never kill a native commit at the observation deadline. The bounded
            # observation budget excludes the actual Windows installation time.
            $deadline=$deadline.Add([datetime]::UtcNow-$started)
            if ($installation.RebootRequired) {
                # The installation adapter already recorded the reboot warning.
                $script:PendingReboot = $true
                Write-Info 'Windows Update : verification finale a reprendre apres redemarrage.'
                return
            }
            $confirmedEmpty = 0
            Start-Sleep -Milliseconds $PollMilliseconds
            continue
        }
        if ($state.RebootRequired -and -not $state.Busy) {
            $script:PendingReboot=$true
            Write-Warn 'Windows Update : redemarrage requis ; verification finale des mises a jour a reprendre apres redemarrage.'
            return
        }
        if (-not $state.Busy -and $state.Remaining -eq 0) { $confirmedEmpty++ } else { $confirmedEmpty=0 }
        if ($confirmedEmpty -ge 2) { Write-Info 'Windows Update : aucune mise a jour logicielle obligatoire restante, installation inactive.'; return }
        $message=if($state.Remaining -lt 0){'Windows Update : operation Windows en cours, attente de sa fin...'}else{'Windows Update : '+$state.Remaining+' mise(s) a jour restante(s), verification en cours...'}
        Write-ProgressFile 98 $message
        Start-Sleep -Milliseconds $PollMilliseconds
    }
    throw 'Windows Update non termine dans le delai de verification (30 minutes par defaut). Preparation non validee ; les services Windows continuent normalement.'
}

function Confirm-PreparationDefaultApplications {
    param([ValidateSet('Chrome','Adobe')][string[]]$Applications=@('Chrome','Adobe'))
    foreach ($application in $Applications) {
        Stop-IfRequested
        try {
            $state=Get-LDLCDefaultAppState -Application $application
            if ($state.Confirmed) { Write-Info ('[FINAL-CHECK] '+$application+' : associations effectives confirmees par Windows.'); continue }
            $details=@($state.Associations | ForEach-Object { $_.Association+'='+$_.ProgId+' ['+$_.Executable+'] '+$_.Error }) -join '; '
            Write-Warn ('[FINAL-CHECK] '+$application+' : associations effectives non confirmees en fin de preparation. '+$details)
        } catch {
            if (Test-LDLCStopRequestError $_) { throw }
            Write-Warn ('[FINAL-CHECK] '+$application+' : verification finale impossible. '+$_.Exception.Message)
        }
    }
}

function Enter-PreparationExecutionLock {
    $lock=New-Object Threading.Mutex($false, 'Global\AllInAppPreparationBusy')
    $held=$false
    try {
        try {$held=$lock.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if(-not $held){throw 'Une preparation ou une mise a jour All in App est deja active sur ce PC.'}
        return $lock
    }catch{$lock.Dispose();throw}
}

function Exit-PreparationExecutionLock {
    param($Lock)
    if($Lock){try{$Lock.ReleaseMutex()}finally{$Lock.Dispose()}}
}
