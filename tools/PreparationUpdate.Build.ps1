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
            if ($releaseRepository -notmatch '^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw 'Depot de distribution invalide.' }
        }
        if ($key) {
            if ($key.Length -gt 8192) { throw 'Cle publique trop volumineuse.' }
            $xml = New-Object Xml.XmlDocument
            $xml.XmlResolver = $null
            $xml.LoadXml($key)
            $elements = @($xml.DocumentElement.ChildNodes | Where-Object NodeType -EQ ([Xml.XmlNodeType]::Element))
            if ($xml.DocumentType -or $xml.DocumentElement.Name -cne 'RSAKeyValue' -or $xml.DocumentElement.NamespaceURI -or $elements.Count -ne 2 -or
                @($elements | Where-Object { $_.Name -cnotin @('Modulus','Exponent') -or $_.NamespaceURI }).Count -gt 0 -or
                @($elements.Name | Select-Object -Unique).Count -ne 2) { throw 'Seuls Modulus et Exponent publics sont autorises dans la cle de confiance.' }
            $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
            $rsa.PersistKeyInCsp=$false
            try {
                $rsa.FromXmlString($key)
                if ($rsa.KeySize -lt 3072) { throw 'Cle publique RSA 3072 bits minimum requise ; aucune cle privee dans le depot.' }
                $key = $rsa.ToXmlString($false)
            } finally { $rsa.Dispose() }
        }
    }
    return [pscustomobject]@{ Edition=$editions[$repository]; Repository=$repository; ReleaseRepository=$releaseRepository; PublicKeyXml=$key }
}

function Add-PreparationUpdateIdentity {
    param([string]$Content, [string]$Root)
    $identity = Get-PreparationUpdateBuildIdentity -Root $Root | ConvertTo-Json -Compress
    $base64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($identity))
    $Content = $Content.Replace('$script:PreparationUpdateIdentity = $null', ('$script:PreparationUpdateIdentity = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + $base64 + ''')) | ConvertFrom-Json'))
    foreach ($asset in @{
        PreparationUpdateDialogSource = 'UpdateDialog.cs'
        PreparationUpdateDialogBrands = 'update-brands.png'
    }.GetEnumerator()) {
        $marker = '$script:' + $asset.Key + ' = $null'
        if ($Content.Contains($marker)) {
            $bytes = [IO.File]::ReadAllBytes((Join-Path $Root ('assets/' + $asset.Value)))
            $Content = $Content.Replace($marker, ('$script:' + $asset.Key + " = '" + [Convert]::ToBase64String($bytes) + "'"))
        }
    }
    return $Content
}
