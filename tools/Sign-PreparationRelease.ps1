# Optional, on the publisher's Windows workstation, BEFORE signing the update manifest.
[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{40}$')][string]$Thumbprint,
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][uri]$TimestampServer
)
$ErrorActionPreference='Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Windows required.' }
if ($TimestampServer.Scheme -notin 'http','https' -or !$TimestampServer.Host) { throw 'Invalid timestamp service URL.' }
$file=Get-Item -LiteralPath $Executable
if ($file.Extension -ne '.exe' -or $file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Expected a local EXE.' }
$cert=Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Where-Object Thumbprint -eq $Thumbprint
if (!$cert -or !$cert.HasPrivateKey -or !$cert.Verify()) { throw 'Trusted code signing identity with private key required.' }
if ((Get-AuthenticodeSignature -LiteralPath $file.FullName).Status -ne 'NotSigned') { throw 'Existing signature, refusing to replace.' }
if (!$PSCmdlet.ShouldProcess($file.FullName,'Sign, timestamp and verify release executable')) { return }
$copy=Join-Path $file.DirectoryName ([guid]::NewGuid().ToString('N')+'.exe')
try {
    [IO.File]::Copy($file.FullName,$copy)
    $null=Set-AuthenticodeSignature -LiteralPath $copy -Certificate $cert -TimestampServer $TimestampServer.AbsoluteUri -HashAlgorithm SHA256
    $s=Get-AuthenticodeSignature -LiteralPath $copy
    if ($s.Status -ne 'Valid' -or !$s.TimeStamperCertificate -or $s.SignerCertificate.Thumbprint -ne $Thumbprint) { throw 'Publisher or timestamp verification failed.' }
    [IO.File]::Replace($copy,$file.FullName,$null)
    $hash=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    $sums=Join-Path $file.DirectoryName 'SHA256SUMS.txt'
    if (Test-Path -LiteralPath $sums) {
        $lines=Get-Content -LiteralPath $sums | ForEach-Object {
            if ($_ -match ('^[a-f0-9]{64} [ *]'+[regex]::Escape($file.Name)+'$')) { $hash+$_.Substring(64) } else { $_ }
        }
        $lines | Set-Content -LiteralPath $sums -Encoding Ascii
    }
    Write-Output "$hash *$($file.Name)"
} finally {
    if (Test-Path -LiteralPath $copy) { Remove-Item -LiteralPath $copy -Force }
}
