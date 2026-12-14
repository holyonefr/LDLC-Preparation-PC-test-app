param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'Windows required for updater startup integration.'}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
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
. $c.Module
$script:PreparationUpdateIdentity=$c.Identity
$script:stagePath='';$script:protected=$false;$script:rules=@();$script:downloads=0
function Test-LDLCRunningAsExecutable {return $true}
function Get-LDLCEntryPointPath {return $c.Target}
function Write-Info($Text){Write-Host $Text}
function Invoke-RestMethod {
    param($Uri,$Headers,$TimeoutSec,$ErrorAction)
    if($c.Case -eq 'offline'){throw 'Network unavailable fixture'}
    return [pscustomobject]@{draft=$false;prerelease=$false;assets=@([pscustomobject]@{name='update-LDLC.json';size=$c.Envelope.Length;browser_download_url='https://github.com/holyonefr/All-in-App-Releases/releases/download/test/update-LDLC.json'})}
}
function Invoke-WebRequest {param([switch]$UseBasicParsing,$Uri,$TimeoutSec,$ErrorAction);return [pscustomobject]@{Content=$c.Envelope}}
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
$accepted=Start-PreparationAutoUpdate
@{Accepted=$accepted;Stage=$script:stagePath;Protected=$script:protected;Rules=$script:rules;Downloads=$script:downloads}|ConvertTo-Json|Set-Content -LiteralPath $c.Result -Encoding UTF8
'@,(New-Object Text.UTF8Encoding($true)))
    foreach($case in @('later','offline','bad-signature','wrong-edition','tamper','now')){
        $directory=Join-Path $root $case;[void](New-Item -ItemType Directory -Path $directory)
        $target=Join-Path $directory "portable's old.exe";Copy-Item -LiteralPath $old -Destination $target
        [IO.File]::WriteAllText((Join-Path $directory 'settings.json'),'keep')
        $m=@{SchemaVersion=1;Edition=$(if($case -eq 'wrong-edition'){'NUMERIKS'}else{'LDLC'});Repository='holyonefr/LDLC-Preparation';Version='9.0.0.0';ExpiresUtc=[datetime]::UtcNow.AddDays(1).ToString('o');Sha256=$newHash;Size=(Get-Item -LiteralPath $new).Length;Url='https://github.com/holyonefr/All-in-App-Releases/releases/download/test/new.exe'}
        $bytes=[Text.Encoding]::UTF8.GetBytes(($m|ConvertTo-Json -Compress))
        $signature=$rsa.SignData($bytes,'SHA256');if($case -eq 'bad-signature'){$signature[0]=$signature[0] -bxor 1}
        $envelope=@{Payload=[Convert]::ToBase64String($bytes);Signature=[Convert]::ToBase64String($signature)}|ConvertTo-Json -Compress
        $resultPath=Join-Path $directory 'result.json';$config=Join-Path $directory 'config.json'
        @{Case=$case;Module=(Join-Path $RepositoryRoot 'modules/89.AutoUpdate.ps1');Target=$target;NewExe=$new;Envelope=$envelope;Result=$resultPath;Identity=@{Edition='LDLC';Repository='holyonefr/LDLC-Preparation';ReleaseRepository='holyonefr/All-in-App-Releases';PublicKeyXml=$rsa.ToXmlString($false)}}|ConvertTo-Json -Depth 6|Set-Content -LiteralPath $config -Encoding UTF8
        $child=Start-Process -FilePath (Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe') -ArgumentList @('-STA','-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$childScript+'"'),('"'+$config+'"')) -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $directory stdout.txt) -RedirectStandardError (Join-Path $directory stderr.txt)
        $clicked=$false;$deadline=[datetime]::UtcNow.AddSeconds(25)
        while(-not $child.HasExited -and [datetime]::UtcNow -lt $deadline){
            if($case -in @('later','tamper','now') -and -not $clicked){
                $conditions=[Windows.Automation.Condition[]]@((New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ProcessIdProperty,$child.Id)),(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,'Mise a jour All in App')))
                $condition=New-Object Windows.Automation.AndCondition(,$conditions)
                $window=[Windows.Automation.AutomationElement]::RootElement.FindFirst([Windows.Automation.TreeScope]::Children,$condition)
                if($window){
                    $name=if($case -eq 'later'){'Plus tard'}else{'Mettre a jour maintenant'}
                    $button=$window.FindFirst([Windows.Automation.TreeScope]::Descendants,(New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,$name)))
                    if($button -and $button.Current.ProcessId -eq $child.Id){$invoke=$button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern);$invoke.Invoke();$clicked=$true}
                }
            }
            Start-Sleep -Milliseconds 100
        }
        if(-not $child.HasExited){throw "$case : startup child did not exit"}
        if($child.ExitCode -ne 0 -or -not(Test-Path -LiteralPath $resultPath)){throw "$case : startup child failed"}
        $result=Get-Content -LiteralPath $resultPath -Raw|ConvertFrom-Json
        if([bool]$result.Accepted -ne ($case -eq 'now')){$detail=Get-Content -LiteralPath (Join-Path $directory stdout.txt) -Raw;throw "$case : unexpected update decision. $detail"}
        if($case -in @('later','tamper','now') -and -not $clicked){throw "$case : real dialog button not exercised"}
        if([int]$result.Downloads -ne [int]($case -in @('tamper','now'))){throw "$case : untrusted or deferred download was performed"}
        if($case -ne 'now' -and $result.Stage -and (Test-Path -LiteralPath $result.Stage)){throw "$case : stage not cleaned"}
        if($result.Downloads -gt 0){
            if(-not $result.Protected -or @($result.Rules|Where-Object {$_ -notin @('S-1-5-18','S-1-5-32-544')}).Count){throw "$case : staging ACL is not private"}
        }
        if($case -eq 'now'){
            $deadline=[datetime]::UtcNow.AddSeconds(45)
            while((-not(Test-Path -LiteralPath (Join-Path $directory 'started.txt')) -or (Test-Path -LiteralPath $result.Stage)) -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 100}
            if((Get-FileHash -LiteralPath $target).Hash -ne $newHash -or -not(Test-Path -LiteralPath (Join-Path $directory 'started.txt')) -or (Test-Path -LiteralPath $result.Stage)){throw 'Now : helper replacement/restart/cleanup not confirmed'}
            $backups=@(Get-ChildItem -LiteralPath $directory -Filter '*.backup-*')
            if($backups.Count -ne 1 -or (Get-FileHash -LiteralPath $backups[0].FullName).Hash -ne $oldHash){throw 'Now : exact previous version missing'}
        }elseif((Get-FileHash -LiteralPath $target).Hash -ne $oldHash){throw "$case : previous executable changed"}
        if([IO.File]::ReadAllText((Join-Path $directory 'settings.json')) -ne 'keep'){throw "$case : settings changed"}
        $child.Dispose();$child=$null;$result=$null
        Write-Host "Updater startup $case passed (simulated GitHub responses; actual UI/files/processes)."
    }
    Write-Host 'Updater startup: 6 scenarios passed; real proposal buttons, offline, bad signature, wrong edition, tampered download, secure staging ACL, backup, relaunch and settings. No live GitHub release or physical USB used.'
}finally{
    if($child -and -not $child.HasExited){$child.Kill();$child.WaitForExit()};if($child){$child.Dispose()}
    if($result -and $result.Stage){
        foreach($process in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue|Where-Object {$_.CommandLine -and $_.CommandLine.Contains((Join-Path $result.Stage 'updater.ps1'))})){Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue}
        Remove-Item -LiteralPath $result.Stage -Recurse -Force -ErrorAction SilentlyContinue
    }
    $rsa.Dispose();Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
