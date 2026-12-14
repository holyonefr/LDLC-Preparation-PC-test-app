param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $RepositoryRoot 'modules/88.CompletionDiagnostics.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ('AllInApp-WuaCancel-'+[guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $root)
$child=$null
try{
 $childFile=Join-Path $root 'commit.ps1'
 [IO.File]::WriteAllText($childFile,@'
param([string]$Root)
$lock=New-Object Threading.Mutex($false,'Global\AllInAppWindowsUpdateCommit')
$held=$false
try{
 $held=$lock.WaitOne(0)
 if(-not $held){throw 'Fixture commit mutex unavailable'}
 [IO.File]::WriteAllText((Join-Path $Root 'ready'),'ready')
 $deadline=[datetime]::UtcNow.AddSeconds(25)
 while(-not(Test-Path (Join-Path $Root 'release')) -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 50}
 $lock.ReleaseMutex();$held=$false
 [IO.File]::WriteAllText((Join-Path $Root 'released'),'released')
 while(-not(Test-Path (Join-Path $Root 'exit')) -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 50}
}finally{if($held){$lock.ReleaseMutex()};$lock.Dispose()}
'@)
 $psExe=if($env:OS -eq 'Windows_NT'){Join-Path $env:WINDIR 'System32/WindowsPowerShell/v1.0/powershell.exe'}else{(Get-Process -Id $PID).Path}
 $child=Start-Process -FilePath $psExe -ArgumentList @('-NoProfile','-File',('"'+$childFile+'"'),('"'+$root+'"')) -PassThru
 [void]$child.Handle
 $deadline=[datetime]::UtcNow.AddSeconds(10)
 while(-not(Test-Path (Join-Path $root 'ready')) -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 50}
 if(-not(Test-Path (Join-Path $root 'ready')) -or -not(Test-PreparationWindowsUpdateCommitActive)){throw 'Actual cross-process commit guard not observed'}
 $ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $RepositoryRoot 'modules/99.UI.ps1'),[ref]$null,[ref]$null)
 $tick=$ast.Find({param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Member.Value -eq 'Add_Tick' -and $n.Expression.VariablePath.UserPath -eq 'timer'},$true)
 $body=$tick.Arguments[0].ScriptBlock.Extent.Text
 $handler=[scriptblock]::Create($body.Substring(1,$body.Length-2))
 $Preview=$false;$script:mainUiLayoutReady=$false;$script:LDLCCompactUiState=$false;$script:LDLCCompactForm=$null
 $script:closing=$true;$script:proc=$child;$script:percent=98;$script:message='Waiting';$script:stopFileCreated=$true
 $script:forceStopDone=$false;$script:closeRequestedAt=(Get-Date).AddSeconds(-30);$script:gracefulStopTimeoutSeconds=8;$script:closeAfterForceSeconds=10
 $script:forceCalled=$false;$script:allowFormClose=$false;$script:runtimeRoot=$root
 $form=[pscustomobject]@{Cursor='Default';Closed=$false};$form|Add-Member ScriptMethod Close {$this.Closed=$true}
 $overlay=[pscustomobject]@{Invalidated=$false};$overlay|Add-Member ScriptMethod Invalidate {$this.Invalidated=$true}
 function Read-LDLCProgressFile {}
 function Update-LDLCCompactUi {}
 function Test-LDLCUiFinalizationReady {return $false}
 function Stop-LDLCProcessTree {param($ProcessId);$script:forceCalled=$true}
 & $handler
 if($script:forceCalled -or $script:forceStopDone -or $form.Closed -or $child.HasExited -or $script:message -notmatch 'attente securisee' -or -not $overlay.Invalidated){throw 'Actual UI timer forced/closed a live Windows Update commit or did not display safe waiting'}
 [IO.File]::WriteAllText((Join-Path $root 'release'),'release')
 $deadline=[datetime]::UtcNow.AddSeconds(5)
 while(-not(Test-Path (Join-Path $root 'released')) -and [datetime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 50}
 if(Test-PreparationWindowsUpdateCommitActive){throw 'Commit mutex leaked after native return'}
 & $handler
 if(-not $script:forceCalled -or -not $script:forceStopDone -or -not $form.Closed){throw 'Normal cancellation did not resume after commit returned'}
 [IO.File]::WriteAllText((Join-Path $root 'exit'),'exit')
 if(-not $child.WaitForExit(5000) -or $child.ExitCode -ne 0){throw 'Owned fixture worker did not exit normally'}
 Write-Host 'Actual production UI timer and cross-process mutex: native transaction is not killed/closed after cancellation deadline; cancellation resumes on return. No Windows update installed.'
}finally{
 if($child){if(-not $child.HasExited){$child.Kill();$child.WaitForExit()};$child.Dispose()}
 Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
