param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $RepositoryRoot 'tools/PreparationUpdate.Build.ps1')
$dir=Join-Path ([IO.Path]::GetTempPath()) ('update-build-'+[guid]::NewGuid().ToString('N'))
$rsa=New-Object Security.Cryptography.RSACryptoServiceProvider(3072);$rsa.PersistKeyInCsp=$false
$script:checks=0
function Assert($Value,$Message){if(-not $Value){throw $Message};$script:checks++}
function Reject([scriptblock]$Action,$Message){$failed=$false;try{&$Action|Out-Null}catch{$failed=$true};Assert $failed $Message}
function Trust($Key,$Release='holyonefr/All-in-App-Releases'){@{PublicKeyXml=$Key;ReleaseRepository=$Release}|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $dir 'sync/update-trust.json') -Encoding UTF8}
try{
    [void](New-Item -ItemType Directory -Path (Join-Path $dir sync) -Force)
    & git -C $dir init -q
    if($LASTEXITCODE -ne 0){throw 'Fixture git init failed'}
    & git -C $dir remote add origin https://github.com/holyonefr/LDLC-Preparation.git
    if($LASTEXITCODE -ne 0){throw 'Fixture origin failed'}
    Trust ''
    $identity=Get-PreparationUpdateBuildIdentity $dir
    Assert ($identity.Edition -ceq 'LDLC' -and -not $identity.PublicKeyXml -and $identity.ReleaseRepository -ceq 'holyonefr/All-in-App-Releases') 'Empty key must disable updates without mixing edition or distribution'
    Trust ($rsa.ToXmlString($false))
    $identity=Get-PreparationUpdateBuildIdentity $dir
    Assert ($identity.PublicKeyXml -ceq $rsa.ToXmlString($false)) 'Public key not loaded'
    $scriptText=Add-PreparationUpdateIdentity -Content '$script:PreparationUpdateIdentity = $null' -Root $dir
    Assert ($scriptText -notmatch '= \$null$' -and $scriptText -match 'FromBase64String') 'Identity not embedded'
    Trust ($rsa.ToXmlString($true))
    Reject {Get-PreparationUpdateBuildIdentity $dir} 'Private key accepted for embedding'
    Trust ($rsa.ToXmlString($false)) '../evil'
    Reject {Get-PreparationUpdateBuildIdentity $dir} 'Unsafe distribution repo accepted'
    Trust '<RSAKeyValue>broken</RSAKeyValue>'
    Reject {Get-PreparationUpdateBuildIdentity $dir} 'Malformed key accepted'
    Trust ''
    & git -C $dir remote set-url origin https://github.com/unknown/other.git
    Reject {Get-PreparationUpdateBuildIdentity $dir} 'Unknown edition accepted'
    Write-Host "Update build: $script:checks checks passed; public-only trust, private-key refusal, repository separation, safe embedding."
}finally{$rsa.Dispose();Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue}
