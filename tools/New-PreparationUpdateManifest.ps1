# Run offline/on the trusted release machine after Windows validation.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][ValidateSet('LDLC','NUMERIKS','ADDON','BETA')][string]$Edition,
    [Parameter(Mandatory)][string]$Tag,
    [Parameter(Mandatory)][string]$PrivateKeyXmlPath,
    [Parameter(Mandatory)][string]$OutputPath,
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$')][string]$ReleaseRepository,
    [string]$NativeValidationPath,
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9_.-]*\.exe$')][string]$AssetName,
    [datetime]$ExpiresUtc = [datetime]::UtcNow.AddDays(90)
)
$ErrorActionPreference='Stop'
$repos=@{LDLC='holyonefr/LDLC-Preparation';NUMERIKS='holyonefr/Numerik-s-Preparation-PC';ADDON='holyonefr/LDLC-Preparation-Addon';BETA='holyonefr/LDLC-Preparation-PC-test-app'}
if (-not $ReleaseRepository) { $ReleaseRepository=$repos[$Edition] }
$path=(Resolve-Path -LiteralPath $Executable).Path
$version=[Diagnostics.FileVersionInfo]::GetVersionInfo($path).FileVersion
if (-not $version -or [version]$version -le [version]'0.0.0.0') { throw 'Version EXE invalide.' }
if (-not $AssetName) { $AssetName=[IO.Path]::GetFileName($path) }
$payload=[ordered]@{
    SchemaVersion=1;ReleaseSeries=2;Edition=$Edition;Repository=$repos[$Edition];Version=$version
    Url=('https://github.com/'+$ReleaseRepository+'/releases/download/'+[uri]::EscapeDataString($Tag)+'/'+[uri]::EscapeDataString($AssetName))
    Size=(Get-Item -LiteralPath $path).Length;Sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    ExpiresUtc=$ExpiresUtc.ToUniversalTime().ToString('o')
}
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules/89.AutoUpdate.ps1')
if($NativeValidationPath){
    $proof=Get-Content -LiteralPath $NativeValidationPath -Raw -Encoding UTF8|ConvertFrom-Json
    $files=@($proof.Files|Where-Object Name -CEQ ([IO.Path]::GetFileName($path)))
    if($proof.Repository -cne $repos[$Edition] -or $proof.Commit -notmatch '^[a-f0-9]{40}$' -or $proof.NativeBuildRunId -notmatch '^\d+$' -or -not $proof.BinaryIdentityVerified -or
        $files.Count -ne 1 -or $files[0].Sha256 -ine $payload.Sha256 -or [version]$files[0].Version -ne [version]$version){throw 'Preuve native de validation incompatible avec le binaire ou cette edition.'}
}
if($env:OS -eq 'Windows_NT'){
    Assert-PreparationUpdateExecutable -Path $path -Edition $Edition -Repository $repos[$Edition] -Version ([version]$version)
}elseif(-not $NativeValidationPath){throw 'Signature hors Windows : preuve de validation native de l identite et du SHA256 obligatoire.'}
$bytes=[Text.Encoding]::UTF8.GetBytes(($payload|ConvertTo-Json -Compress))
$rsa=New-Object Security.Cryptography.RSACryptoServiceProvider
$rsa.PersistKeyInCsp=$false
try {
    $rsa.FromXmlString([IO.File]::ReadAllText((Resolve-Path -LiteralPath $PrivateKeyXmlPath).Path))
    if ($rsa.KeySize -lt 3072 -or $rsa.PublicOnly) { throw 'Cle privee RSA 3072 bits minimum requise.' }
    $signature=$rsa.SignData($bytes,'SHA256')
    @{Payload=[Convert]::ToBase64String($bytes);Signature=[Convert]::ToBase64String($signature)} | ConvertTo-Json | Set-Content -LiteralPath $OutputPath -Encoding UTF8
} finally { $rsa.Dispose() }
