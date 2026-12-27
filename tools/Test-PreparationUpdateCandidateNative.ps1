# The candidate process must run in Preview on CI. Never start machine preparation.
param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $RepositoryRoot 'modules/89.AutoUpdate.ps1')
. (Join-Path $RepositoryRoot 'tools/PreparationUpdate.Build.ps1')
$id=Get-PreparationUpdateBuildIdentity $RepositoryRoot
$exe=Get-ChildItem -LiteralPath (Join-Path $RepositoryRoot 'dist') -File -Filter '*.exe'
$version=$exe.VersionInfo.FileVersion
$root=Join-Path ([IO.Path]::GetTempPath()) ('RealUpdater-'+[guid]::NewGuid())
$stage=Join-Path $root 'stage'
$dir=Join-Path $root 'candidate'
[void](New-Item -ItemType Directory -Path $stage,$dir)
$env:DIALOG_TEST=$dir
$server=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$server.Start()
$helper=$null
$destination=Join-Path $dir (Get-PreparationVersionedExecutableName $id.Edition ([version]$version))
try {
    $target=Join-Path $dir 'old.exe'
    Copy-Item -LiteralPath $exe.FullName -Destination $target
    $digest=(Get-FileHash -LiteralPath $target).Hash
    $src=[IO.File]::ReadAllText((Join-Path $RepositoryRoot 'assets/UpdateDialog.cs'))
    $src=$src.Replace('Application.Run(ui);','DialogDriver.Attach(ui); Application.Run(ui);')+[IO.File]::ReadAllText((Join-Path $RepositoryRoot 'tools/UpdateDialog.Driver.cs'))
    $script:PreparationUpdateDialogSource=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($src))
    $code=Get-PreparationUpdateHelper
    $normal='Start-Process -FilePath $path -WorkingDirectory'
    if(-not $code.Contains($normal)){throw 'Launch guard missing'}
    $code=$code.Replace($normal,'Start-Process -FilePath $path -ArgumentList "-Preview" -WorkingDirectory')
    $file=Join-Path $stage 'updater.ps1'
    [IO.File]::WriteAllText($file,$code,[Text.UTF8Encoding]::new($true))
    $url='http://127.0.0.1:'+$server.LocalEndpoint.Port+'/candidate.exe'
    @{Current='2.7.7.0';Edition=$id.Edition;Repository=$id.Repository;Version=$version;Target=$target;Destination=$destination;Downloaded=(Join-Path $stage 'candidate.exe');Hash=$digest;ExpectedOldHash=$digest;ParentId=$PID;ParentStart=0;Url=$url;Size=$exe.Length}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $stage 'job.json') -Encoding UTF8
    $helper=Start-Process powershell.exe -ArgumentList @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"'+$file+'"')) -PassThru -RedirectStandardError (Join-Path $root 'error.txt')
    [void]$helper.Handle
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while(-not $server.Pending() -and -not $helper.HasExited -and $timer.Elapsed.TotalSeconds -lt 30){Start-Sleep -Milliseconds 50}
    if(-not $server.Pending()){throw "HTTP request missing. $(Get-Content (Join-Path $root 'error.txt') -Raw)"}
    $socket=$server.AcceptTcpClient()
    try {
        $stream=$socket.GetStream();$stream.ReadTimeout=5000;$stream.WriteTimeout=10000
        $reader=[IO.StreamReader]::new($stream)
        while($reader.ReadLine()){}
        $head=[Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Length: $($exe.Length)`r`nConnection: close`r`n`r`n")
        $stream.Write($head,0,$head.Length)
        $data=[IO.File]::ReadAllBytes($exe.FullName)
        $stream.Write($data,0,$data.Length)
    }finally{$socket.Dispose()}
    if(-not $helper.WaitForExit(90000) -or $helper.ExitCode -ne 0){throw "Helper failed. $(Get-Content (Join-Path $root 'error.txt') -Raw)"}
    $log=[IO.File]::ReadAllText((Join-Path $dir 'events.txt'))
    if($log -notmatch 'launch' -or $log -match 'error' -or (Test-Path -LiteralPath $target) -or (Test-Path -LiteralPath $stage)){throw "Candidate not installed. $log"}
    if((Get-FileHash -LiteralPath $destination).Hash -ne $digest){throw 'Wrong executable installed'}
    Assert-PreparationUpdateExecutable $destination $id.Edition $id.Repository ([version]$version)
    $process=Get-Process | Where-Object {$_.Path -eq $destination}
    if(-not $process){throw 'Preview was not running after launch'}
    $out=Join-Path $RepositoryRoot 'artifacts/candidate-tests/candidate'
    [void](New-Item -ItemType Directory -Force $out)
    Get-ChildItem -LiteralPath $dir -Filter '*.png'|Copy-Item -Destination $out
    Write-Host "Local HTTP transfer, verified $($id.Edition) $version, renamed and launched in Preview. $log"
} finally {
    $server.Stop()
    if($helper -and -not $helper.HasExited){$helper.Kill();$helper.WaitForExit()}
    Get-Process | Where-Object {$_.Path -eq $destination}|ForEach-Object {$_.Kill();$_.WaitForExit()}
    Remove-Item -LiteralPath $root -Recurse -Force
}
