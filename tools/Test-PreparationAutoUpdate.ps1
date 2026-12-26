param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $RepositoryRoot 'modules/89.AutoUpdate.ps1')
$script:checks=0
function Assert($Condition,[string]$Message) { if (-not $Condition) { throw $Message }; $script:checks++ }
function Reject([scriptblock]$Action,[string]$Message) { $failed=$false; try { & $Action | Out-Null } catch { $failed=$true }; Assert $failed $Message }
$rsa=New-Object Security.Cryptography.RSACryptoServiceProvider(3072)
$identity=[pscustomobject]@{Edition='LDLC';Repository='holyonefr/LDLC-Preparation';PublicKeyXml=$rsa.ToXmlString($false)}
$m=@{SchemaVersion=1;Edition='LDLC';Repository=$identity.Repository;Version='9.0.0.0';ExpiresUtc=[datetime]::UtcNow.AddDays(1).ToString('o');Sha256=('a'*64);Size=1024;Url='https://github.com/holyonefr/LDLC-Preparation/releases/download/v9/app.exe'}
function Sign($Payload) {
    $bytes=[Text.Encoding]::UTF8.GetBytes(($Payload|ConvertTo-Json -Compress))
    return (@{Payload=[Convert]::ToBase64String($bytes);Signature=[Convert]::ToBase64String($rsa.SignData($bytes,'SHA256'))}|ConvertTo-Json -Compress)
}
try {
    $good=Sign $m
    Assert ((Read-PreparationSignedUpdate $good $identity ([version]'1.0')).Version -eq '9.0.0.0') 'Valid signature refused'
    Assert ($null -eq (Read-PreparationSignedUpdate $good $identity ([version]'9.0.0.0'))) 'Equal version not ignored'
    Assert ($null -eq (Read-PreparationSignedUpdate $good $identity ([version]'10.0.0.0'))) 'Downgrade accepted'
    $wrong=[pscustomobject]@{Edition='ADDON';Repository=$identity.Repository;PublicKeyXml=$identity.PublicKeyXml}
    Reject { Read-PreparationSignedUpdate $good $wrong ([version]'1.0') } 'Cross edition accepted'
    $wrong.Repository='holyonefr/LDLC-Preparation-Addon';$wrong.Edition='LDLC'
    Reject { Read-PreparationSignedUpdate $good $wrong ([version]'1.0') } 'Cross repository accepted'
    $tampered=$good|ConvertFrom-Json;$tampered.Payload=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{}'))
    Reject { Read-PreparationSignedUpdate ($tampered|ConvertTo-Json) $identity ([version]'1.0') } 'Tamper accepted'
    $m.ExpiresUtc=[datetime]::UtcNow.AddDays(-1).ToString('o')
    Reject { Read-PreparationSignedUpdate (Sign $m) $identity ([version]'1.0') } 'Expired manifest accepted'
    $m.ExpiresUtc=[datetime]::UtcNow.AddDays(1).ToString('o')
    foreach($url in @('http://github.com/holyonefr/LDLC-Preparation/releases/download/v9/app.exe','https://evil.invalid/app.exe','https://github.com/holyonefr/LDLC-Preparation-Addon/releases/download/v9/app.exe','https://github.com/holyonefr/LDLC-Preparation/releases/download/v9/app.zip')) {
        $m.Url=$url;Reject { Read-PreparationSignedUpdate (Sign $m) $identity ([version]'1.0') } 'Wrong URL accepted'
    }
    $dir=Join-Path ([IO.Path]::GetTempPath()) ('update-test-'+[guid]::NewGuid().ToString('N'))
    $volume=Join-Path $dir 'volume';$stage=Join-Path $dir 'stage'
    [void](New-Item -ItemType Directory -Path $volume,$stage -Force)
    $target=Join-Path $volume "Numerik's portable.exe";$download=Join-Path $stage 'new.exe'
    $backup=Join-Path $stage 'previous.exe'
    [IO.File]::WriteAllText($target,'previous');[IO.File]::WriteAllText($download,'new')
    $old=(Get-FileHash -LiteralPath $target).Hash;$hash=(Get-FileHash -LiteralPath $download).Hash
    Reject { Install-PreparationUpdateTransaction $target $download ('0'*64) $old $backup } 'Bad hash accepted'
    Assert ([IO.File]::ReadAllText($target) -eq 'previous') 'Bad hash mutated target'
    Reject { Install-PreparationUpdateTransaction $target $download $hash ('0'*64) (Join-Path $stage 'wrong-version.exe') } 'Concurrent replacement accepted'
    Assert ([IO.File]::ReadAllText($target) -eq 'previous') 'Wrong previous version mutated target'
    $config=Join-Path $volume 'settings.json';[IO.File]::WriteAllText($config,'keep')
    Install-PreparationUpdateTransaction $target $download $hash $old $backup
    Assert ([IO.File]::ReadAllText($target) -eq 'new') 'Target not updated'
    Assert ([IO.File]::ReadAllText($backup) -eq 'previous') 'Backup not preserved'
    Assert (@(Get-ChildItem -LiteralPath $volume -Force).Count -eq 2) 'Visible update files left on target volume'
    Assert ([IO.File]::ReadAllText($config) -eq 'keep') 'Settings changed'
    # Inject a failed rename and an integrity failure after successful replacement.
    [IO.File]::WriteAllText($target,'previous')
    $move = ${function:Move-PreparationUpdateFile}
    function Move-PreparationUpdateFile {
        param($Source, $Target)
        throw 'Injected USB write failure'
    }
    Reject { Install-PreparationUpdateTransaction $target $download $hash $old (Join-Path $stage 'rename.exe') } 'USB failure not reported'
    Assert ([IO.File]::ReadAllText($target) -eq 'previous') 'Failed rename changed target'
    $script:corruptOnce = $true
    function Move-PreparationUpdateFile {
        param($Source, $Target)
        & $move $Source $Target
        if ($script:corruptOnce) { $script:corruptOnce = $false; [IO.File]::WriteAllText($Target, 'corrupt') }
    }
    Reject { Install-PreparationUpdateTransaction $target $download $hash $old (Join-Path $stage 'restore.exe') } 'Integrity failure not reported'
    Assert ([IO.File]::ReadAllText($target) -eq 'previous') 'Rollback failed'
    Assert (@(Get-ChildItem -LiteralPath $volume -Force).Count -eq 2) 'Rollback left files beside the target'
    Write-Host "Auto-update: $script:checks checks passed (cryptography, edition, version, tamper, USB rollback, settings)."
} finally { $rsa.Dispose(); if($dir){Remove-Item -LiteralPath $dir -Recurse -Force} }
