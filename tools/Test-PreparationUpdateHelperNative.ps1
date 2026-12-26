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
    @{Edition='LDLC';Repository='holyonefr/LDLC-Preparation';Version='9.0.0.0';Target=$target;Downloaded=$downloaded;Hash=$newHash;ExpectedOldHash=$oldHash;ParentId=$oldProcess.Id;ParentStart=$oldProcess.StartTime.ToUniversalTime().Ticks}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $stage 'job.json') -Encoding UTF8
    $helper=Join-Path $stage 'updater.ps1'
    $driver = @'
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @"
using System.IO;
using System.Windows.Forms;
public static class UpdateCompletionDriver {
    private static Timer timer;
    public static void Start(string targetDirectory, string workspace) {
        timer = new Timer();
        timer.Interval = 100;
        timer.Tick += delegate {
            foreach (Form form in Application.OpenForms) {
                if (form.Text != "Mise à jour terminée.") continue;
                foreach (Control control in form.Controls) {
                    Button button = control as Button;
                    if (button == null || button.Text != "Lancer All in App") continue;
                    timer.Stop();
                    bool ready = !File.Exists(Path.Combine(targetDirectory, "started.txt"))
                        && File.Exists(Path.Combine(workspace, "previous.exe"))
                        && Directory.GetFiles(targetDirectory, "*.backup-*").Length == 0;
                    File.WriteAllText(Path.Combine(targetDirectory, "completion-click.txt"), ready ? "verified" : "invalid");
                    button.PerformClick();
                    return;
                }
            }
        };
        timer.Start();
    }
}
"@
$testJob = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'job.json') -Raw | ConvertFrom-Json
[UpdateCompletionDriver]::Start((Split-Path -Parent $testJob.Target), $PSScriptRoot)
'@
    [IO.File]::WriteAllText($helper,($driver + "`n" + (Get-PreparationUpdateHelper)),(New-Object Text.UTF8Encoding($true)))
    $helperProcess=Start-Process -FilePath (Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe') -ArgumentList @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"'+$helper+'"')) -PassThru
    if(-not $helperProcess.WaitForExit(30000)){throw 'Independent helper did not exit (possible diagnostic dialog).'}
    if($helperProcess.ExitCode -ne 0){throw ('Helper failed: '+$helperProcess.ExitCode)}
    if(-not $oldProcess.HasExited){throw 'Parent was not awaited'}
    if((Get-FileHash -LiteralPath $target).Hash -ne $newHash){throw 'Target hash mismatch'}
    if(@(Get-ChildItem -LiteralPath $usb -Filter '*.backup-*' -Force).Count){throw 'Visible backup created beside the target'}
    if([IO.File]::ReadAllText((Join-Path $usb 'completion-click.txt')) -ne 'verified'){throw 'Completion button did not precede the application launch'}
    if([IO.File]::ReadAllText($settings) -ne 'keep'){throw 'Settings changed'}
    if([IO.File]::ReadAllText((Join-Path $usb 'started.txt')) -ne 'new'){throw 'Updated executable did not restart'}
    if(Test-Path -LiteralPath $stage){throw 'Private stage not cleaned'}
    Write-Host 'Native independent helper passed: preparation guard, parent awaited, real EXE replacement, private temporary recovery, real completion button before launch, settings preserved, stage cleanup. Disk folder simulates USB.'
} finally {
    foreach($process in @($helperProcess,$oldProcess,$busyProcess)){if($process -and -not $process.HasExited){$process.Kill();$process.WaitForExit()};if($process){$process.Dispose()}}
    if($orphanHandle){$orphanHandle.Dispose()}
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
