param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'Windows required for the native helper test.'}
. (Join-Path $RepositoryRoot 'modules/89.AutoUpdate.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ("AllInApp-Native-'USB-"+[guid]::NewGuid().ToString('N'))
$stage=Join-Path $root 'stage';$usb=Join-Path $root 'usb'
[void](New-Item -ItemType Directory -Path $stage,$usb -Force)
$helperProcess=$null;$oldProcess=$null;$busyProcess=$null;$orphanHandle=$null
try {
    $csc=Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
    $oldSource=Join-Path $root 'old.cs';$newSource=Join-Path $root 'new.cs'
    [IO.File]::WriteAllText($oldSource,'class Fixture { static int Main(string[] args) { if(args.Length>0 && args[0]=="-HoldPreparation") { using(var m=new System.Threading.Mutex(false,"Global\\AllInAppPreparationBusy")) { if(!m.WaitOne(0)) return 3; System.IO.File.WriteAllText(System.IO.Path.Combine(System.AppDomain.CurrentDomain.BaseDirectory,"busy-ready.txt"),"ready"); try { System.Threading.Thread.Sleep(30000); } finally { m.ReleaseMutex(); } } return 0; } System.Threading.Thread.Sleep(2000); return 0; } }')
    [IO.File]::WriteAllText($newSource,'[assembly:System.Reflection.AssemblyVersion("9.0.0.0")][assembly:System.Reflection.AssemblyFileVersion("9.0.0.0")][assembly:System.Reflection.AssemblyMetadata("AllInAppEdition","LDLC")][assembly:System.Reflection.AssemblyMetadata("AllInAppRepository","holyonefr/LDLC-Preparation")] class Fixture { static int Main(string[] args) { if (args.Length > 0 && args[0] == "-SelfTest") return 0; System.IO.File.WriteAllText(System.IO.Path.Combine(System.AppDomain.CurrentDomain.BaseDirectory,"started.txt"),"new"); return 0; } }')
    $target=Join-Path $usb "Numerik's portable.exe";$downloaded=Join-Path $stage 'candidate.exe'
    & $csc /nologo /target:exe "/out:$target" $oldSource
    if($LASTEXITCODE -ne 0){throw 'Old fixture compilation failed'}
    & $csc /nologo /target:exe "/out:$downloaded" $newSource
    if($LASTEXITCODE -ne 0){throw 'New fixture compilation failed'}
    Assert-PreparationUpdateExecutable -Path $downloaded -Edition LDLC -Repository holyonefr/LDLC-Preparation -Version ([version]'9.0.0.0')
    $rejected=$false; try { Assert-PreparationUpdateExecutable -Path $downloaded -Edition NUMERIKS -Repository holyonefr/Numerik-s-Preparation-PC -Version ([version]'9.0.0.0') } catch { $rejected=$true }
    if (-not $rejected) { throw 'Binary cross-edition substitution accepted' }
    $busyProcess=Start-Process -FilePath $target -ArgumentList '-HoldPreparation' -PassThru -WindowStyle Hidden
    $deadline=[datetime]::UtcNow.AddSeconds(10)
    while(-not (Test-Path -LiteralPath (Join-Path $usb 'busy-ready.txt')) -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 100}
    if(-not (Test-Path -LiteralPath (Join-Path $usb 'busy-ready.txt'))){throw 'Busy-worker fixture not ready'}
    if(-not (Test-PreparationExecutionBusy)){throw 'Orphaned preparation worker was not detected'}
    $orphanHandle=[Threading.Mutex]::OpenExisting('Global\AllInAppPreparationBusy')
    $busyProcess.Kill();$busyProcess.WaitForExit()
    if(Test-PreparationExecutionBusy){throw 'Abandoned preparation lock falsely blocks future work'}
    $oldHash=(Get-FileHash -LiteralPath $target).Hash;$newHash=(Get-FileHash -LiteralPath $downloaded).Hash
    $settings=Join-Path $usb 'settings.json';[IO.File]::WriteAllText($settings,'keep')
    $oldProcess=Start-Process -FilePath $target -PassThru
    $destination=Join-Path $usb 'AllInApp-LDLC-9.0.0.exe'
    @{Current='1.0.0.0';Edition='LDLC';Repository='holyonefr/LDLC-Preparation';Version='9.0.0.0';Target=$target;Destination=$destination;Downloaded=$downloaded;Hash=$newHash;ExpectedOldHash=$oldHash;ParentId=$oldProcess.Id;ParentStart=$oldProcess.StartTime.ToUniversalTime().Ticks}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $stage 'job.json') -Encoding UTF8
    $env:DIALOG_TEST=$usb
    $src=[IO.File]::ReadAllText((Join-Path $RepositoryRoot 'assets/UpdateDialog.cs'))
    $src=$src.Replace('Application.Run(ui);','DialogDriver.Attach(ui); Application.Run(ui);')+[IO.File]::ReadAllText((Join-Path $RepositoryRoot 'tools/UpdateDialog.Driver.cs'))
    $script:PreparationUpdateDialogSource=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($src))
    [IO.File]::Move($downloaded,(Join-Path $root 'input.exe'))
    function Receive-PreparationUpdateFile {
        param($Url,$Path,$ExpectedSize,$ProgressBar)
        [IO.File]::Copy((Join-Path (Split-Path -Parent $root) 'input.exe'),$Path)
    }
    $helper=Join-Path $stage 'updater.ps1'
    [IO.File]::WriteAllText($helper,((Get-PreparationUpdateHelper).Replace('$errorText=$_.Exception.Message','[IO.File]::AppendAllText((Join-Path $env:DIALOG_TEST "debug.txt"),($_.Exception.Message+" "+$_.ScriptStackTrace))')),(New-Object Text.UTF8Encoding($true)))
    $helperProcess=Start-Process -FilePath (Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe') -ArgumentList @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"'+$helper+'"')) -PassThru -RedirectStandardError (Join-Path $root stderr.txt)
    [void]$helperProcess.Handle
    if(-not $helperProcess.WaitForExit(30000)){throw 'Independent helper did not exit (possible diagnostic dialog).'}
    if($helperProcess.ExitCode -ne 0){throw ('Helper failed: '+$helperProcess.ExitCode+' '+([IO.File]::ReadAllText((Join-Path $root 'stderr.txt')) -replace '\s+',' '))}
    if(-not $oldProcess.HasExited){throw 'Parent was not awaited'}
    if(-not [IO.File]::Exists($destination)){
        $debug=(Get-ChildItem -LiteralPath $usb -Filter '*.txt' | ForEach-Object {[IO.File]::ReadAllText($_.FullName)}) -join ' '
        throw ("Missing EXE. "+($debug -replace '\s+',' '))
    }
    if((Get-FileHash -LiteralPath $destination).Hash -ne $newHash){throw 'Versioned executable hash mismatch'}
    if(Test-Path -LiteralPath $target){throw 'Old executable still exists'}
    if(@(Get-ChildItem -LiteralPath $usb -Filter '*.backup-*' -Force).Count){throw 'Visible backup created beside the target'}
    if([IO.File]::ReadAllText($settings) -ne 'keep'){throw 'Settings changed'}
    if([IO.File]::ReadAllText((Join-Path $usb 'started.txt')) -ne 'new'){throw 'Updated executable did not restart'}
    if(Test-Path -LiteralPath $stage){throw 'Private stage not cleaned'}
    Write-Host 'Native independent helper passed: preparation guard, parent awaited, versioned installation, button launch, old executable removed, settings preserved, stage cleanup. Disk folder simulates USB.'
} finally {
    foreach($process in @($helperProcess,$oldProcess,$busyProcess)){if($process -and -not $process.HasExited){$process.Kill();$process.WaitForExit()};if($process){$process.Dispose()}}
    if($orphanHandle){$orphanHandle.Dispose()}
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
