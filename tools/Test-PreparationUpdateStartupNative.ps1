param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'Windows required for updater startup integration.'}
$root=Join-Path ([IO.Path]::GetTempPath()) ("AllInApp-Startup-'"+[guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $root)
$rsa=New-Object Security.Cryptography.RSACryptoServiceProvider(3072);$rsa.PersistKeyInCsp=$false
$child=$null;$result=$null
try{
    $csc=Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
    $old=Join-Path $root 'old.exe';$new=Join-Path $root 'new.exe'
    $source=Join-Path $root 'fixture.cs'
    [IO.File]::WriteAllText($source,'[assembly:System.Reflection.AssemblyFileVersion("1.0.0.0")]class Fixture{static int Main(){return 0;}}')
    & $csc /nologo /target:exe "/out:$old" $source
    if($LASTEXITCODE -ne 0){throw 'Old fixture compilation failed'}
    [IO.File]::WriteAllText($source,'[assembly:System.Reflection.AssemblyVersion("9.0.0.0")][assembly:System.Reflection.AssemblyFileVersion("9.0.0.0")][assembly:System.Reflection.AssemblyMetadata("AllInAppEdition","LDLC")][assembly:System.Reflection.AssemblyMetadata("AllInAppRepository","holyonefr/LDLC-Preparation")]class Fixture{static int Main(string[] a){if(a.Length>0 && a[0]=="-SelfTest")return 0;if(System.AppDomain.CurrentDomain.BaseDirectory.Contains("rollback"))return 12; System.IO.File.WriteAllText(System.IO.Path.Combine(System.AppDomain.CurrentDomain.BaseDirectory,"started.txt"),"new");return 0;}}')
    & $csc /nologo /target:exe "/out:$new" $source
    if($LASTEXITCODE -ne 0){throw 'New fixture compilation failed'}
    $oldHash=(Get-FileHash -LiteralPath $old).Hash;$newHash=(Get-FileHash -LiteralPath $new).Hash
    $childScript=Join-Path $root 'child.ps1'
    [IO.File]::WriteAllText($childScript,@'
param([string]$ConfigPath)
$ErrorActionPreference='Stop'
$c=Get-Content -LiteralPath $ConfigPath -Raw|ConvertFrom-Json
. $c.Helpers
. $c.Module
$script:PreparationUpdateIdentity=$c.Identity
$script:stagePath='';$script:protected=$false;$script:rules=@();$script:downloads=0
function Test-LDLCRunningAsExecutable {return $true}
function Get-LDLCEntryPointPath {return $c.Target}
function Write-Info($Text){Write-Host $Text}
function Get-PreparationUpdateEnvelope {
    param($Url)
    if($c.Case -eq 'offline'){throw 'Network unavailable fixture'}
    return $c.Envelope
}
$env:DIALOG_TEST=Split-Path -Parent $c.Target
$assets=Get-PreparationDialogAssets
$src=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($assets.Source))
$src=$src.Replace('Application.Run(ui);','DialogDriver.Attach(ui); Application.Run(ui);')+[IO.File]::ReadAllText($c.Driver)
$script:PreparationUpdateDialogSource=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($src))
function Receive-PreparationUpdateFile {
    param($Url,$Path,$ExpectedSize,$ProgressBar)
    $d=$env:DIALOG_TEST
    $config=Get-Content -LiteralPath (Join-Path $d 'config.json') -Raw | ConvertFrom-Json
    $stage=Split-Path -Parent $Path
    $acl=Get-Acl -LiteralPath $stage
    $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])|ForEach-Object {$_.IdentityReference.Value})
    if(-not $acl.AreAccessRulesProtected -or @($rules|Where-Object {$_ -notin @('S-1-5-18','S-1-5-32-544')}).Count){throw 'Insecure workspace'}
    [IO.File]::WriteAllText((Join-Path $d 'stage.txt'),$stage)
    if($config.Case -eq 'slow'){Start-Sleep -Seconds 6}
    Copy-Item -LiteralPath $config.NewExe -Destination $Path
    if($config.Case -eq 'tamper'){[IO.File]::AppendAllText($Path,'corrupt')}
    $ProgressBar.Report('',67)
}
$accepted=Start-PreparationAutoUpdate
@{Accepted=$accepted}|ConvertTo-Json|Set-Content -LiteralPath $c.Result -Encoding UTF8
'@,(New-Object Text.UTF8Encoding($true)))
    foreach($case in @('later','offline','bad-signature','wrong-edition','tamper','now','slow','rollback','migrate')){
        $directory=Join-Path $root $case;[void](New-Item -ItemType Directory -Path $directory)
        $target=Join-Path $directory $(if($case -eq 'migrate'){'AllInApp-LDLC-1.0.0.exe'}else{"portable's old.exe"})
        Copy-Item -LiteralPath $(if($case -eq 'migrate'){$new}else{$old}) -Destination $target
        [IO.File]::WriteAllText((Join-Path $directory 'settings.json'),'keep')
        $m=@{SchemaVersion=1;ReleaseSeries=2;Edition=$(if($case -eq 'wrong-edition'){'NUMERIKS'}else{'LDLC'});Repository='holyonefr/LDLC-Preparation';Version='9.0.0.0';ExpiresUtc=[datetime]::UtcNow.AddDays(1).ToString('o');Sha256=$newHash;Size=(Get-Item -LiteralPath $new).Length;Url='https://github.com/holyonefr/All-in-App-Releases/releases/download/test/new.exe'}
        $bytes=[Text.Encoding]::UTF8.GetBytes(($m|ConvertTo-Json -Compress))
        $signature=$rsa.SignData($bytes,'SHA256');if($case -eq 'bad-signature'){$signature[0]=$signature[0] -bxor 1}
        $envelope=@{Payload=[Convert]::ToBase64String($bytes);Signature=[Convert]::ToBase64String($signature)}|ConvertTo-Json -Compress
        $resultPath=Join-Path $directory 'result.json';$config=Join-Path $directory 'config.json'
        @{Case=$case;Driver=(Join-Path $RepositoryRoot 'tools/UpdateDialog.Driver.cs');Helpers=(Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1');Module=(Join-Path $RepositoryRoot 'modules/89.AutoUpdate.ps1');Target=$target;NewExe=$new;Envelope=$envelope;Result=$resultPath;Identity=@{Edition='LDLC';Repository='holyonefr/LDLC-Preparation';ReleaseRepository='holyonefr/All-in-App-Releases';PublicKeyXml=$rsa.ToXmlString($false)}}|ConvertTo-Json -Depth 6|Set-Content -LiteralPath $config -Encoding UTF8
        $shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $directory 'local.lnk'))
        $shortcut.TargetPath=$target;$shortcut.Save()
        $child=Start-Process -FilePath (Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe') -ArgumentList @('-STA','-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$childScript+'"'),('"'+$config+'"')) -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $directory stdout.txt) -RedirectStandardError (Join-Path $directory stderr.txt)
        [void]$child.Handle
        $deadline=[datetime]::UtcNow.AddSeconds(55)
        while(-not $child.HasExited -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 100}
        if(-not $child.HasExited){$detail=Get-Content -LiteralPath (Join-Path $directory stdout.txt) -Raw;throw "$case : startup child did not exit. $detail"}
        $child.WaitForExit()
        if($child.ExitCode -ne 0 -or -not(Test-Path -LiteralPath $resultPath)){
            $detail=@{Case=$case;ExitCode=$child.ExitCode;ResultExists=(Test-Path -LiteralPath $resultPath);Stdout=(Get-Content -LiteralPath (Join-Path $directory stdout.txt) -Raw);Stderr=(Get-Content -LiteralPath (Join-Path $directory stderr.txt) -Raw)}|ConvertTo-Json -Compress
            Write-Host ('::notice title=Updater test child diagnostic::'+$detail.Replace('%','%25').Replace("`r",'%0D').Replace("`n",'%0A'))
            throw "$case : startup child failed. $detail"
        }
        $result=Get-Content -LiteralPath $resultPath -Raw|ConvertFrom-Json
        $accepted=$case -in @('now','slow','rollback','migrate')
        if([bool]$result.Accepted -ne $accepted){throw "$case : unexpected decision. $(Get-Content -LiteralPath (Join-Path $directory stdout.txt) -Raw)"}
        $destination=Join-Path $directory 'AllInApp-LDLC-9.0.0.exe'
        $marker=Join-Path $directory 'started.txt'
        $stageFile=Join-Path $directory 'stage.txt'
        $stage=if(Test-Path -LiteralPath $stageFile){[IO.File]::ReadAllText($stageFile)}else{''}
        $deadline=[datetime]::UtcNow.AddSeconds(50)
        while($accepted -and [datetime]::UtcNow -lt $deadline){
            if($stage -and [IO.Directory]::Exists($stage)){Start-Sleep -Milliseconds 100;continue}
            if($case -eq 'migrate' -and -not [IO.File]::Exists($marker)){Start-Sleep -Milliseconds 100;continue}
            break
        }
        if($stage -and [IO.Directory]::Exists($stage)){throw "$case : helper timeout or stage not cleaned. $(Get-Content -LiteralPath (Join-Path $directory 'events.txt') -Raw)"}
        $events=[IO.File]::ReadAllText((Join-Path $directory 'events.txt'))
        Write-Host "$case $events"
        if($case -eq 'later' -and $events -ne 'later'){throw 'Defer not exercised'}
        if([bool]$stage -ne ($case -in @('tamper','now','slow','rollback'))){throw "$case : incorrect download decision"}
        if($case -in @('offline','bad-signature','wrong-edition','tamper','rollback') -and $events -notmatch 'error'){throw "$case : missing themed error"}
        $link=(New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $directory 'local.lnk'))
        if($accepted -and $case -ne 'rollback'){
            if($events -notmatch 'launch' -or $link.TargetPath -ine $destination){throw "$case : launch or shortcut failed"}
            if((Get-FileHash -LiteralPath $destination).Hash -ne $newHash -or [IO.File]::Exists($target)){throw "$case : replacement failed"}
            if([IO.File]::ReadAllText($marker) -ne 'new'){throw 'New app not launched by button'}
            . (Join-Path $RepositoryRoot 'modules/89.AutoUpdate.ps1')
            $id=(Get-Content -LiteralPath $config -Raw|ConvertFrom-Json).Identity
            if(Read-PreparationSignedUpdate $envelope $id ([version][Diagnostics.FileVersionInfo]::GetVersionInfo($destination).FileVersion)){throw 'Repeat offer'}
        }else{
            if($link.TargetPath -ine $target -or (Get-FileHash -LiteralPath $target).Hash -ne $oldHash -or [IO.File]::Exists($destination)){throw "$case : original file or shortcut lost"}
            if($case -eq 'rollback' -and $events -notmatch 'launch'){throw 'Rollback not exercised'}
        }
        if(@(Get-ChildItem -LiteralPath $directory -Filter '*.backup-*').Count){throw 'Visible backup'}
        $out=Join-Path $RepositoryRoot "artifacts/candidate-tests/$case"
        [void](New-Item -ItemType Directory -Force $out)
        Get-ChildItem -LiteralPath $directory -Filter '*.png'|Copy-Item -Destination $out
        if([IO.File]::ReadAllText((Join-Path $directory 'settings.json')) -ne 'keep'){throw "$case : settings changed"}
        $child.Dispose();$child=$null;$result=$null
        Write-Host "Updater startup $case passed (simulated GitHub responses; actual UI/files/processes)."
    }
    Write-Host '9 Windows scenarios, simulated repository, real dialogs and processes.'
}finally{
    if($child -and -not $child.HasExited){$child.Kill();$child.WaitForExit()};if($child){$child.Dispose()}
    if($result -and $result.Stage){
        foreach($process in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue|Where-Object {$_.CommandLine -and $_.CommandLine.Contains((Join-Path $result.Stage 'updater.ps1'))})){Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue}
        Remove-Item -LiteralPath $result.Stage -Recurse -Force -ErrorAction SilentlyContinue
    }
    $rsa.Dispose();Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
