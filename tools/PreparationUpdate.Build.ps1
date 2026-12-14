function Get-PreparationUpdateBuildIdentity {
    param([string]$Root)
    $repository = (& git -C $Root remote get-url origin).Trim() -replace '^https://github.com/', '' -replace '\.git$', ''
    $editions = @{
        'holyonefr/LDLC-Preparation'='LDLC'
        'holyonefr/Numerik-s-Preparation-PC'='NUMERIKS'
        'holyonefr/LDLC-Preparation-Addon'='ADDON'
        'holyonefr/LDLC-Preparation-PC-test-app'='BETA'
    }
    if (-not $editions.ContainsKey($repository)) { throw 'Depot de mise a jour inconnu ; build refuse.' }
    $key = ''
    $releaseRepository = $repository
    $trustPath = Join-Path $Root 'sync/update-trust.json'
    if (Test-Path -LiteralPath $trustPath) {
        $trust = Get-Content -LiteralPath $trustPath -Raw | ConvertFrom-Json
        $key = [string]$trust.PublicKeyXml
        if ($trust.ReleaseRepository) {
            $releaseRepository = [string]$trust.ReleaseRepository
            if ($releaseRepository -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw 'Depot de distribution invalide.' }
        }
        if ($key) {
            $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
            try {
                $rsa.FromXmlString($key)
                if ($rsa.KeySize -lt 3072 -or $key -match '<(?:D|P|Q|DP|DQ|InverseQ)>') { throw 'Cle publique RSA 3072 bits minimum requise ; aucune cle privee dans le depot.' }
            } finally { $rsa.Dispose() }
        }
    }
    return [pscustomobject]@{ Edition=$editions[$repository]; Repository=$repository; ReleaseRepository=$releaseRepository; PublicKeyXml=$key }
}

function Add-PreparationUpdateIdentity {
    param([string]$Content, [string]$Root)
    $identity = Get-PreparationUpdateBuildIdentity -Root $Root | ConvertTo-Json -Compress
    $base64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($identity))
    return $Content.Replace('$script:PreparationUpdateIdentity = $null', ('$script:PreparationUpdateIdentity = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + $base64 + ''')) | ConvertFrom-Json'))
}
