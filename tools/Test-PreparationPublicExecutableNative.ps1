param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'Windows process validation required.'}
. (Join-Path $RepositoryRoot 'tools/PreparationUpdate.Build.ps1')
$identity=Get-PreparationUpdateBuildIdentity $RepositoryRoot
$exe=@(Get-ChildItem -LiteralPath (Join-Path $RepositoryRoot dist) -Filter '*.exe' -File)
if($exe.Count -ne 1){throw 'One edition EXE expected.'}
$dir=Join-Path ([IO.Path]::GetTempPath()) ('AIA-Public-'+[guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $dir)
$version=([version]$exe[0].VersionInfo.FileVersion).ToString(3)
$name='AllInApp-'+$identity.Edition+'-'+$version+'.exe';$target=Join-Path $dir $name
$process=$null
$saved=@{};foreach($n in @('LDLC_TELEMETRY_DISABLED','ProgramData','TEMP','TMP')){$saved[$n]=[Environment]::GetEnvironmentVariable($n,'Process')}
try{
    Copy-Item -LiteralPath $exe[0].FullName -Destination $target
    # Only the standalone EXE is copied: no runtime .config or source files.
    $env:LDLC_TELEMETRY_DISABLED='1';$env:ProgramData=$dir;$env:TEMP=$dir;$env:TMP=$dir
    $process=Start-Process -FilePath $target -ArgumentList '-SelfTest' -PassThru -WindowStyle Hidden
    [void]$process.Handle
    if(-not $process.WaitForExit(60000)){throw 'Publicly named standalone EXE failed to finish SelfTest'}
    if($process.ExitCode -ne 0){throw ('Publicly named EXE SelfTest failed: '+$process.ExitCode)}
    if((Get-FileHash -LiteralPath $target).Hash -ne (Get-FileHash -LiteralPath $exe[0].FullName).Hash){throw 'Public delivery copy changed'}
    Write-Host ('Standalone public delivery name passed: '+$name+'; actual process SelfTest, no companion configuration or sources copied. No preparation performed.')
}finally{
    if($process -and -not $process.HasExited){$process.Kill();$process.WaitForExit()};if($process){$process.Dispose()}
    foreach($n in $saved.Keys){[Environment]::SetEnvironmentVariable($n,$saved[$n],'Process')}
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
