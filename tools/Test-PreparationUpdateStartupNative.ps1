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
    [IO.File]::WriteAllText($source,'[assembly:System.Reflection.AssemblyVersion("9.0.0.0")][assembly:System.Reflection.AssemblyFileVersion("9.0.0.0")][assembly:System.Reflection.AssemblyMetadata("AllInAppEdition","LDLC")][assembly:System.Reflection.AssemblyMetadata("AllInAppRepository","holyonefr/LDLC-Preparation")]class Fixture{static int Main(string[] a){if(a.Length>0 && a[0]=="-SelfTest")return 0;System.IO.File.WriteAllText(System.IO.Path.Combine(System.AppDomain.CurrentDomain.BaseDirectory,"started.txt"),"new");return 0;}}')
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
function Receive-PreparationUpdateFile {
    param($Url,$Path,$ExpectedSize,$ProgressBar)
    $script:downloads++
    $script:stagePath=Split-Path -Parent $Path
    $acl=Get-Acl -LiteralPath $script:stagePath
    $script:protected=$acl.AreAccessRulesProtected
    $script:rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])|ForEach-Object {$_.IdentityReference.Value})
    Copy-Item -LiteralPath $c.NewExe -Destination $Path
    if($c.Case -eq 'tamper'){[IO.File]::AppendAllText($Path,'corrupt')}
    if($ProgressBar){$ProgressBar.Value=100;[Windows.Forms.Application]::DoEvents()}
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Windows.Forms;
public static class UpdateStartupDriver {
    private static Timer timer;
    private static string choice;
    public static string Clicked = "";
    public static string Error = "";
    public static void Start(string target) {
        choice=target; timer=new Timer(); timer.Interval=100;
        timer.Tick += delegate {
            var forms=new List<Form>();
            foreach(Form f in Application.OpenForms) forms.Add(f);
            foreach(Form f in forms) {
                if(f.Name!="AllInAppUpdateDialog") continue;
                try {
                    foreach(Control control in f.Controls) {
                        Button button=control as Button;
                        if(button!=null && button.Name==choice) {
                            if (f.Controls["AvailableVersion"].Text.IndexOf("9.0.0.0", StringComparison.Ordinal) < 0 ||
                                !f.ClientRectangle.Contains(button.Bounds))
                                throw new InvalidOperationException("The update dialog did not show the available version and a reachable action.");
                            string screenshot=Environment.GetEnvironmentVariable("ALL_IN_APP_UPDATE_SCREEN");
                            if (choice=="UpdateNow" && !String.IsNullOrEmpty(screenshot)) {
                                using (var picture=new System.Drawing.Bitmap(f.Width, f.Height)) {
                                    f.DrawToBitmap(picture, new System.Drawing.Rectangle(0, 0, f.Width, f.Height));
                                    picture.Save(screenshot, System.Drawing.Imaging.ImageFormat.Png);
                                }
                            }
                            timer.Stop(); Clicked=choice; button.PerformClick(); return;
                        }
                    }
                } catch(Exception ex) { Error=ex.Message;timer.Stop();f.Close(); }
            }
        };
        timer.Start();
    }
    public static void Stop() {if(timer!=null){timer.Stop();timer.Dispose();}}
}
"@
if($c.Case -ne 'now'){Remove-Item Env:ALL_IN_APP_UPDATE_SCREEN -ErrorAction SilentlyContinue}
if($c.Case -in @('later','tamper','now')){[UpdateStartupDriver]::Start($(if($c.Case -eq 'later'){'UpdateLater'}else{'UpdateNow'}))}
try{$accepted=Start-PreparationAutoUpdate}finally{[UpdateStartupDriver]::Stop()}
@{Clicked=[UpdateStartupDriver]::Clicked;DriverError=[UpdateStartupDriver]::Error;Accepted=$accepted;Stage=$script:stagePath;Protected=$script:protected;Rules=$script:rules;Downloads=$script:downloads}|ConvertTo-Json|Set-Content -LiteralPath $c.Result -Encoding UTF8
'@,(New-Object Text.UTF8Encoding($true)))
    foreach($case in @('later','offline','bad-signature','wrong-edition','tamper','now','migrate')){
        $directory=Join-Path $root $case;[void](New-Item -ItemType Directory -Path $directory)
        $target=Join-Path $directory $(if($case -eq 'migrate'){'AllInApp-LDLC-1.0.0.exe'}else{"portable's old.exe"})
        Copy-Item -LiteralPath $(if($case -eq 'migrate'){$new}else{$old}) -Destination $target
        [IO.File]::WriteAllText((Join-Path $directory 'settings.json'),'keep')
        $m=@{SchemaVersion=1;Edition=$(if($case -eq 'wrong-edition'){'NUMERIKS'}else{'LDLC'});Repository='holyonefr/LDLC-Preparation';Version='9.0.0.0';ExpiresUtc=[datetime]::UtcNow.AddDays(1).ToString('o');Sha256=$newHash;Size=(Get-Item -LiteralPath $new).Length;Url='https://github.com/holyonefr/All-in-App-Releases/releases/download/test/new.exe'}
        $bytes=[Text.Encoding]::UTF8.GetBytes(($m|ConvertTo-Json -Compress))
        $signature=$rsa.SignData($bytes,'SHA256');if($case -eq 'bad-signature'){$signature[0]=$signature[0] -bxor 1}
        $envelope=@{Payload=[Convert]::ToBase64String($bytes);Signature=[Convert]::ToBase64String($signature)}|ConvertTo-Json -Compress
        $resultPath=Join-Path $directory 'result.json';$config=Join-Path $directory 'config.json'
        @{Case=$case;Helpers=(Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1');Module=(Join-Path $RepositoryRoot 'modules/89.AutoUpdate.ps1');Target=$target;NewExe=$new;Envelope=$envelope;Result=$resultPath;Identity=@{Edition='LDLC';Repository='holyonefr/LDLC-Preparation';ReleaseRepository='holyonefr/All-in-App-Releases';PublicKeyXml=$rsa.ToXmlString($false)}}|ConvertTo-Json -Depth 6|Set-Content -LiteralPath $config -Encoding UTF8
        $child=Start-Process -FilePath (Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe') -ArgumentList @('-STA','-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$childScript+'"'),('"'+$config+'"')) -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $directory stdout.txt) -RedirectStandardError (Join-Path $directory stderr.txt)
        [void]$child.Handle
        $deadline=[datetime]::UtcNow.AddSeconds(25)
        while(-not $child.HasExited -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 100}
        if(-not $child.HasExited){$detail=Get-Content -LiteralPath (Join-Path $directory stdout.txt) -Raw;throw "$case : startup child did not exit. $detail"}
        $child.WaitForExit()
        if($child.ExitCode -ne 0 -or -not(Test-Path -LiteralPath $resultPath)){
            $detail=@{Case=$case;ExitCode=$child.ExitCode;ResultExists=(Test-Path -LiteralPath $resultPath);Stdout=(Get-Content -LiteralPath (Join-Path $directory stdout.txt) -Raw);Stderr=(Get-Content -LiteralPath (Join-Path $directory stderr.txt) -Raw)}|ConvertTo-Json -Compress
            Write-Host ('::notice title=Updater test child diagnostic::'+$detail.Replace('%','%25').Replace("`r",'%0D').Replace("`n",'%0A'))
            throw "$case : startup child failed. $detail"
        }
        $result=Get-Content -LiteralPath $resultPath -Raw|ConvertFrom-Json
        if([bool]$result.Accepted -ne ($case -in @('now','migrate'))){$detail=Get-Content -LiteralPath (Join-Path $directory stdout.txt) -Raw;throw "$case : unexpected update decision. $detail"}
        $expectedClick=if($case -eq 'later'){'UpdateLater'}elseif($case -in @('tamper','now')){'UpdateNow'}else{''}
        if($result.DriverError -or $result.Clicked -ne $expectedClick){throw "$case : actual dialog button not exercised. $($result.DriverError)"}
        if([int]$result.Downloads -ne [int]($case -in @('tamper','now'))){throw "$case : untrusted or deferred download was performed"}
        if($case -ne 'now' -and $result.Stage -and (Test-Path -LiteralPath $result.Stage)){throw "$case : stage not cleaned"}
        if($result.Downloads -gt 0){
            if(-not $result.Protected -or @($result.Rules|Where-Object {$_ -notin @('S-1-5-18','S-1-5-32-544')}).Count){throw "$case : staging ACL is not private"}
        }
        if($case -in @('now','migrate')){
            $deadline=[datetime]::UtcNow.AddSeconds(45)
            while(((Test-Path -LiteralPath $target) -or ($result.Stage -and (Test-Path -LiteralPath $result.Stage))) -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 100}
            $destination=Join-Path $directory 'AllInApp-LDLC-9.0.0.exe'
            if((Get-FileHash -LiteralPath $destination).Hash -ne $newHash){throw 'Now : new executable was not installed under its official name'}
            if(Test-Path -LiteralPath $target){throw 'Now : the old executable was not removed'}
            $launchMarker=Join-Path $directory 'started.txt'
            if(-not (Test-Path -LiteralPath $launchMarker) -or [IO.File]::ReadAllText($launchMarker) -ne 'new'){throw 'Now : replacement executable did not launch automatically'}
            if($result.Stage -and (Test-Path -LiteralPath $result.Stage)){throw 'Now : private stage was not cleaned'}
            $backups=@(Get-ChildItem -LiteralPath $directory -Filter '*.backup-*')
            if($backups.Count){throw 'Now : old version left beside the target'}
        }elseif((Get-FileHash -LiteralPath $target).Hash -ne $oldHash){throw "$case : previous executable changed"}
        if([IO.File]::ReadAllText((Join-Path $directory 'settings.json')) -ne 'keep'){throw "$case : settings changed"}
        $child.Dispose();$child=$null;$result=$null
        Write-Host "Updater startup $case passed (simulated GitHub responses; actual UI/files/processes)."
    }
    Write-Host 'Updater startup: 7 scenarios passed; real proposal buttons, offline, bad signature, wrong edition, tamper, secure staging, versioned installation, legacy-name migration, automatic launch, and settings. No live GitHub release or physical USB used.'
}finally{
    if($child -and -not $child.HasExited){$child.Kill();$child.WaitForExit()};if($child){$child.Dispose()}
    if($result -and $result.Stage){
        foreach($process in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue|Where-Object {$_.CommandLine -and $_.CommandLine.Contains((Join-Path $result.Stage 'updater.ps1'))})){Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue}
        Remove-Item -LiteralPath $result.Stage -Recurse -Force -ErrorAction SilentlyContinue
    }
    $rsa.Dispose();Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
