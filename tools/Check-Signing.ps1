param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ProofPath,
    [Parameter(Mandatory)][string]$Commit,
    [Parameter(Mandatory)][string]$RunId,
    [switch]$Signed
)
$ErrorActionPreference = 'Stop'
$proof = Get-Content -LiteralPath $ProofPath -Raw -Encoding UTF8 | ConvertFrom-Json
$files = @(Get-ChildItem -LiteralPath $Root -File -Filter '*.exe')
if ($files.Count -ne 1 -or @($proof.Files).Count -ne 1 -or
    $proof.Commit -cne $Commit -or $proof.NativeBuildRunId -ne $RunId -or
    $proof.Repository -cne $env:GITHUB_REPOSITORY -or !$proof.BinaryIdentityVerified -or !$proof.UpdateTrustConfigured) {
    throw 'Build provenance mismatch'
}
$file = $files[0]
$entry = @($proof.Files)[0]
if ($entry.Name -cne $file.Name -or $entry.Version -ne $file.VersionInfo.FileVersion) { throw 'Wrong executable' }
$hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
$sig = Get-AuthenticodeSignature -LiteralPath $file.FullName
if (!$Signed) {
    if ($entry.Sha256 -ne $hash -or $sig.Status -ne 'NotSigned') { throw 'Unexpected signing input' }
    return
}
if ($sig.Status -ne 'Valid' -or $sig.SignatureType -ne 'Authenticode' -or !$sig.TimeStamperCertificate -or
    !$env:EXPECTED_PUBLISHER -or $sig.SignerCertificate.GetNameInfo('SimpleName',$false) -cne $env:EXPECTED_PUBLISHER) {
    throw 'Missing or invalid publisher signature or timestamp'
}
if ($entry.Sha256 -eq $hash) { throw 'Signing left file unchanged' }
$proof | Add-Member -NotePropertyName Authenticode -NotePropertyValue @{
    Publisher=$sig.SignerCertificate.Subject
    Thumbprint=$sig.SignerCertificate.Thumbprint
    UnsignedSha256=$entry.Sha256
    TimestampAuthority=$sig.TimeStamperCertificate.Subject
}
$entry.Sha256 = $hash
$proof | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Root 'windows-validation.json') -Encoding UTF8
"$hash *$($file.Name)" | Set-Content -LiteralPath (Join-Path $Root 'SHA256SUMS.txt') -Encoding ASCII
