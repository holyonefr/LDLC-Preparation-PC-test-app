# Shared updater. Identity and trust are embedded at build time, never read from USB.
$script:UpdateSurface = $null
$script:PreparationUpdateIdentity = $null
$script:PreparationUpdateDialogSource = $null
$script:PreparationUpdateDialogBrands = $null

function Read-PreparationSignedUpdate {
    param([string]$Envelope, $Identity, [version]$CurrentVersion, [switch]$IncludeCurrent)
    if (-not $Identity.PublicKeyXml) { throw 'Cle publique de mise a jour non configuree.' }
    $signed = $Envelope.TrimStart([char]0xfeff) | ConvertFrom-Json -ErrorAction Stop
    $bytes = [Convert]::FromBase64String($signed.Payload)
    if ($bytes.Length -gt 16384) { throw 'Manifeste trop volumineux.' }
    $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
    $rsa.PersistKeyInCsp=$false
    try {
        $rsa.FromXmlString($Identity.PublicKeyXml)
        if ($rsa.KeySize -lt 3072 -or -not $rsa.VerifyData($bytes, 'SHA256', [Convert]::FromBase64String($signed.Signature))) { throw 'Signature de mise a jour invalide.' }
    } finally { $rsa.Dispose() }
    $m = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json -ErrorAction Stop
    if ($m.SchemaVersion -ne 1 -or $m.Edition -cne $Identity.Edition -or $m.Repository -cne $Identity.Repository) { throw 'Edition ou depot de mise a jour incorrect.' }
    # Pre-reset manifests (including 2.7.8) belong to the previous numbering series.
    if (-not $m.PSObject.Properties['ReleaseSeries'] -or $m.ReleaseSeries -ne 2) { return $null }
    if ([version]$m.Version -lt $CurrentVersion -or ([version]$m.Version -eq $CurrentVersion -and -not $IncludeCurrent)) { return $null }
    if ([datetime]::Parse($m.ExpiresUtc).ToUniversalTime() -le [datetime]::UtcNow) { throw 'Manifeste expire.' }
    if ($m.Sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or [long]$m.Size -lt 1024 -or [long]$m.Size -gt 134217728) { throw 'Empreinte ou taille invalide.' }
    $uri = [uri]$m.Url
    $releaseRepository = if ($Identity.ReleaseRepository) { $Identity.ReleaseRepository } else { $Identity.Repository }
    $prefix = '/' + $releaseRepository + '/releases/download/'
    if ($uri.Scheme -cne 'https' -or $uri.Host -cne 'github.com' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or -not $uri.AbsolutePath.StartsWith($prefix, [StringComparison]::Ordinal) -or -not $uri.AbsolutePath.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { throw 'Source de mise a jour non autorisee.' }
    return $m
}

function Assert-PreparationUpdateExecutable {
    param([string]$Path, [string]$Edition, [string]$Repository, [version]$Version)
    $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
    if (-not $info.FileVersion -or [version]$info.FileVersion -ne $Version) { throw 'Version du binaire differente du manifeste signe.' }
    if ($info.ProductName -ceq 'LDLC Preparation PC ADDON') {
        $actualEdition='ADDON'; $actualRepository='holyonefr/LDLC-Preparation-Addon'
    } else {
        # Reflection-only reads attributes without running foreign code or its
        # attribute constructors. It is intentionally the Windows Framework API.
        # .NET Framework refuses a second reflection-only load of the same
        # assembly in one AppDomain. Reuse metadata only for identical bytes.
        $bytes=[IO.File]::ReadAllBytes($Path)
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $digest=[Convert]::ToBase64String($sha.ComputeHash($bytes)) } finally { $sha.Dispose() }
        if ($script:PreparationMetadataDigest -cne $digest) {
            $script:PreparationMetadataAssembly=[Reflection.Assembly]::ReflectionOnlyLoad($bytes)
            $script:PreparationMetadataDigest=$digest
        }
        $assembly=$script:PreparationMetadataAssembly
        $metadata = @{}
        foreach ($attribute in $assembly.GetCustomAttributesData()) {
            if ($attribute.AttributeType.FullName -eq 'System.Reflection.AssemblyMetadataAttribute') {
                $metadata[[string]$attribute.ConstructorArguments[0].Value] = [string]$attribute.ConstructorArguments[1].Value
            }
        }
        $actualEdition=$metadata.AllInAppEdition; $actualRepository=$metadata.AllInAppRepository
    }
    if ($actualEdition -cne $Edition -or $actualRepository -cne $Repository) { throw 'Identite interne du binaire incompatible avec cette edition.' }
}

function Receive-PreparationUpdateFile {
    param([string]$Url, [string]$Path, [long]$ExpectedSize, $ProgressBar)
    $request = [Net.HttpWebRequest]::Create($Url)
    $request.UserAgent = 'All-in-App-Updater/1'
    $request.Timeout = 5000
    $request.ReadWriteTimeout = 10000
    $response = $null; $inputStream = $null; $outputStream = $null
    try {
        $response = $request.GetResponse()
        $inputStream = $response.GetResponseStream()
        $outputStream = [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $buffer = New-Object byte[] 65536
        $total = 0L
        $deadline = [datetime]::UtcNow.AddMinutes(10)
        while (($read = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $total += $read
            if ($total -gt $ExpectedSize -or [datetime]::UtcNow -gt $deadline) { throw 'Taille ou duree du telechargement depassee.' }
            $outputStream.Write($buffer, 0, $read)
            if ($ProgressBar) { $ProgressBar.Report('',(3 + [int](64 * $total / $ExpectedSize))) }
        }
        if ($total -ne $ExpectedSize) { throw 'Telechargement incomplet.' }
        $outputStream.Flush($true)
    } finally {
        if ($outputStream) { $outputStream.Dispose() }; if ($inputStream) { $inputStream.Dispose() }; if ($response) { $response.Dispose() }
    }
}

function Get-PreparationVersionedExecutableName {
    param([ValidateSet('LDLC','NUMERIKS','ADDON','BETA')][string]$Edition, [version]$Version)
    return ('AllInApp-' + $Edition.ToUpperInvariant() + '-' + $Version.ToString(3) + '.exe')
}

function Move-PreparationUpdateFile {
    param([string]$Source, [string]$Target)
    # A same-volume rename publishes the complete file without replacing an existing entry.
    [IO.File]::Move($Source, $Target)
}

function Set-PreparationUpdateFile {
    param([string]$Source, [string]$Target, [string]$Hash)
    $staged = $Target + '.update-' + [guid]::NewGuid().ToString('N')
    try {
        [IO.File]::Copy($Source, $staged)
        $copyStream = [IO.File]::Open($staged, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::Read)
        try { $copyStream.Flush($true) } finally { $copyStream.Dispose() }
        if ((Get-FileHash -LiteralPath $staged -Algorithm SHA256).Hash -ine $Hash) { throw 'Copie USB corrompue.' }
        if ($script:UpdateSurface) { $script:UpdateSurface.Report('Renommage du fichier .exe…',86) }
        Move-PreparationUpdateFile -Source $staged -Target $Target
    } finally { if (Test-Path -LiteralPath $staged) { Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue } }
}

function Install-PreparationUpdateTransaction {
    param([string]$Target, [string]$Downloaded, [string]$Hash, [string]$ExpectedOldHash, [string]$Destination)
    if ((Get-FileHash -LiteralPath $Downloaded -Algorithm SHA256).Hash -ine $Hash) { throw 'Empreinte du telechargement invalide.' }
    if ((Get-FileHash -LiteralPath $Target -Algorithm SHA256).Hash -ine $ExpectedOldHash) { throw 'Executable modifie depuis la verification.' }

    Set-PreparationUpdateFile -Source $Downloaded -Target $Destination -Hash $Hash
    try {
        if ($script:UpdateSurface) { $script:UpdateSurface.Report('Vérification de la nouvelle version…',91) }
        if ((Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash -ine $Hash) { throw 'Verification apres installation en echec.' }
    } catch {
        [IO.File]::Delete($Destination)
        throw
    }
}

function Get-PreparationUpdateEnvelope {
    param([string]$Url)
    $request=[Net.HttpWebRequest]::Create($Url)
    $request.UserAgent='All-in-App-Updater/1'
    $request.Timeout=5000;$request.ReadWriteTimeout=5000
    $request.Headers['Cache-Control']='no-cache'
    $response=$null;$stream=$null;$memory=New-Object IO.MemoryStream
    $deadline=[datetime]::UtcNow.AddSeconds(10)
    try{
        $response=$request.GetResponse()
        if($response.ContentLength -gt 32768){throw 'Manifeste trop volumineux.'}
        $stream=$response.GetResponseStream();$buffer=New-Object byte[] 4096
        while(($read=$stream.Read($buffer,0,$buffer.Length)) -gt 0){
            if($memory.Length+$read -gt 32768 -or [datetime]::UtcNow -gt $deadline){throw 'Manifeste trop volumineux ou delai depasse.'}
            $memory.Write($buffer,0,$read)
        }
        return [Text.Encoding]::UTF8.GetString($memory.ToArray()).TrimStart([char]0xfeff)
    }finally{if($stream){$stream.Dispose()};if($response){$response.Dispose()};$memory.Dispose()}
}

function Test-PreparationExecutionBusy {
    $lock=New-Object Threading.Mutex($false, 'Global\AllInAppPreparationBusy')
    $held=$false
    try {
        try {$held=$lock.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        return (-not $held)
    }finally{if($held){$lock.ReleaseMutex()};$lock.Dispose()}
}


function Get-PreparationDialogAssets {
    $source = if ($script:PreparationUpdateDialogSource) {
        $script:PreparationUpdateDialogSource
    } else { [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '../assets/UpdateDialog.cs'))) }
    $art = if ($script:PreparationUpdateDialogBrands) {
        $script:PreparationUpdateDialogBrands
    } else { [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '../assets/update-brands.jpg'))) }
    return @{Source=$source;Art=$art}
}

function Open-PreparationDialog {
    param($Assets,$Edition,$Current,$Version)
    Add-Type -AssemblyName System.Windows.Forms,System.Drawing
    if (-not ('AllInAppUpdateDialog' -as [type])) {
        $source=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Assets.Source))
        Add-Type -TypeDefinition $source -ReferencedAssemblies System.Windows.Forms,System.Drawing
    }
    return [AllInAppUpdateDialog]::Open($Edition,$Current,$Version,[Convert]::FromBase64String($Assets.Art))
}

function Start-PreparationAutoUpdate {
    # Called only by the interactive main UI after obtaining the preparation mutex,
    # before its worker exists. Workers/tests/preview never reach this hook.
    $identity = $script:PreparationUpdateIdentity
    if (-not $identity -or -not $identity.PublicKeyXml -or -not (Test-LDLCRunningAsExecutable)) { return $false }
    while ($true) {
        $stage = $null; $current=$null; $problem="Impossible de vérifier les mises à jour. Vérifiez la connexion."
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            if (Test-PreparationExecutionBusy) { Write-Info 'Preparation active : aucune mise a jour proposee.'; return $false }
            $target = Get-LDLCEntryPointPath
            $current = [version][Diagnostics.FileVersionInfo]::GetVersionInfo($target).FileVersion
            # Querying GitHub itself is the Internet check: ICMP/captive portal probes
            # would give misleading results. Offline users can continue with the current version.
            $releaseRepository = if ($identity.ReleaseRepository) { $identity.ReleaseRepository } else { $identity.Repository }
            # GitHub's latest/download route selects only official non-prereleases.
            # It avoids unauthenticated API rate limits shared by technicians on one NAT.
            $name='update-'+$identity.Edition+'.json'
            $envelope=Get-PreparationUpdateEnvelope -Url ('https://github.com/'+$releaseRepository+'/releases/latest/download/'+$name)
            $fileName = [IO.Path]::GetFileName($target)
            $currentName = Get-PreparationVersionedExecutableName $identity.Edition $current
            # Older updaters may install this exact release under its former official name.
            $oldNamePattern = '^AllInApp-' + [regex]::Escape($identity.Edition) + '-([0-9]+\.[0-9]+\.[0-9]+)\.exe$'
            $renamedByLegacyUpdater = $fileName -match $oldNamePattern -and [version]$Matches[1] -lt [version]$current.ToString(3)
            $problem='Manifeste invalide ou expiré. Mise à jour refusée.'
            $manifest = Read-PreparationSignedUpdate -Envelope $envelope -Identity $identity -CurrentVersion $current -IncludeCurrent:$renamedByLegacyUpdater
            if (-not $manifest) { return $false }
            $migration = [version]$manifest.Version -eq $current
            $expectedOldHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
            if ($migration -and $expectedOldHash -ine $manifest.Sha256) { return $false }
            $destinationName = if ($migration) { $currentName } else { Get-PreparationVersionedExecutableName $identity.Edition ([version]$manifest.Version) }
            $destination = Join-Path (Split-Path -Parent $target) $destinationName
            $problem="Impossible de démarrer la mise à jour. Vérifiez les autorisations Windows."
            $stage = New-PreparationPrivateWorkspace -Prefix AllInAppUpdate
            $job = @{
                Edition=$identity.Edition; Repository=$identity.Repository; Version=$manifest.Version
                Current=$current.ToString(); Url=$manifest.Url; Size=$manifest.Size; Migration=$migration
                Target=$target; Destination=$destination; Downloaded=(Join-Path $stage 'candidate.exe')
                Hash=$manifest.Sha256; ExpectedOldHash=$expectedOldHash; ParentId=$PID
                ParentStart=(Get-Process -Id $PID).StartTime.ToUniversalTime().Ticks
            }
            $job | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stage 'job.json') -Encoding UTF8
            $helperPath = Join-Path $stage 'updater.ps1'
            [IO.File]::WriteAllText($helperPath,(Get-PreparationUpdateHelper),(New-Object Text.UTF8Encoding($true)))
            $ps = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $child=Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"'+$helperPath+'"')) -WindowStyle Hidden -PassThru -ErrorAction Stop
            [void]$child.Handle
            try {
                # The interactive app keeps its mutex until the helper has a trusted download.
                $signal=Join-Path $stage 'release-parent'
                while (-not $child.WaitForExit(80)) {
                    if ([IO.File]::Exists($signal)) { $stage=$null; return $true }
                }
                if ($child.ExitCode -ne 0) { throw $problem }
                return $false
            } finally { $child.Dispose() }
        } catch {
            Write-Info ('Mise a jour non effectuee : ' + $_.Exception.Message)
            if (-not $current) { return $false }
            try { $errorView=Open-PreparationDialog (Get-PreparationDialogAssets) $identity.Edition $current.ToString() '' }
            catch { Write-Info $_.Exception.Message; return $false }
            try {
                $errorView.Fail($problem,$true)
                if ($errorView.WaitChoice() -ne 'install') { return $false }
            } finally { $errorView.Shutdown() }
        } finally {
            if ($stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

function Update-PreparationLinks {
    param($Job,$Saved)
    $shell=New-Object -ComObject WScript.Shell
    $folders=@((Split-Path -Parent $Job.Target))
    foreach ($place in 'DesktopDirectory','CommonDesktopDirectory','StartMenu','CommonStartMenu') {
        $folders+=[Environment]::GetFolderPath($place)
    }
    foreach ($folder in ($folders | Select-Object -Unique)) {
        if (-not $folder -or -not [IO.Directory]::Exists($folder)) { continue }
        $deep=$folder -ne (Split-Path -Parent $Job.Target)
        foreach ($file in (Get-ChildItem -LiteralPath $folder -Filter '*.lnk' -File -Recurse:$deep -ErrorAction SilentlyContinue)) {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            try { $link=$shell.CreateShortcut($file.FullName) } catch { continue }
            if ($link.TargetPath -ine $Job.Target) { continue }
            $Saved[$file.FullName]=[IO.File]::ReadAllBytes($file.FullName)
            $link.TargetPath=$Job.Destination
            if ($link.IconLocation.Split(',')[0] -ieq $Job.Target) { $link.IconLocation=$Job.Destination+',0' }
            $link.Save()
            if ($shell.CreateShortcut($file.FullName).TargetPath -ine $Job.Destination) { throw 'Raccourci non enregistré.' }
        }
    }
}

function Get-PreparationUpdateHelper {
    $assets=Get-PreparationDialogAssets
    $definitions = foreach ($name in @('Open-PreparationDialog','Receive-PreparationUpdateFile','Get-PreparationVersionedExecutableName',
        'Assert-PreparationUpdateExecutable','Move-PreparationUpdateFile','Set-PreparationUpdateFile',
        'Install-PreparationUpdateTransaction','Update-PreparationLinks')) {
        'function ' + $name + ' {' + (Get-Item -LiteralPath ('Function:' + $name)).ScriptBlock.ToString() + "`n}"
    }
    $header='$assets=@{Source="'+$assets.Source+'";Art="'+$assets.Art+'"}'
    return $header + "`n" + ($definitions -join "`n") + "`n" + @'
$ErrorActionPreference='Stop'
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$root=$PSScriptRoot
$job=Get-Content -LiteralPath (Join-Path $root 'job.json') -Raw | ConvertFrom-Json
$ui=Open-PreparationDialog $assets $job.Edition $job.Current $job.Version
$script:UpdateSurface=$ui
$released=$false
$recovery=Join-Path $root 'previous.bin'
$preserve=$false
function Confirm-Image($path,$hash) {
    if (-not [IO.File]::Exists($path) -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $hash) { throw 'Fichier absent ou modifié.' }
}
function Start-VerifiedApplication($path,$hash) {
    $guard=[IO.File]::Open($path,'Open','Read','Read')
    try {
        Confirm-Image $path $hash
        $app=Start-Process -FilePath $path -WorkingDirectory (Split-Path -Parent $path) -WindowStyle Normal -PassThru -ErrorAction Stop
        [void]$app.Handle
        try { if ($app.WaitForExit(3000) -and $app.ExitCode -ne 0) { throw 'Échec du lancement.' } }
        finally { $app.Dispose() }
    } finally { $guard.Dispose() }
}
try {
    if ($job.Migration) { $ui.BeginMigration() }
    while ($true) {
        $choice=$ui.WaitChoice()
        if ($choice -ne 'install') {
            if ($released -and $choice -eq 'later') {
                try { Start-VerifiedApplication $job.Target $job.ExpectedOldHash }
                catch { $ui.Fail("Windows bloque le lancement. Vérifiez les autorisations.",$true); continue }
            }
            break
        }
        $locks=@(); $saved=@{}; $installed=$false; $removed=$false
        try {
            $problem='Le fichier de destination existe déjà. Vérifiez le dossier.'
            if (Test-Path -LiteralPath $job.Destination) { throw $problem }
            $expected=Get-PreparationVersionedExecutableName $job.Edition ([version]$job.Version)
            if ((Join-Path (Split-Path -Parent $job.Target) $expected) -cne $job.Destination) { throw 'Nom incorrect.' }
            $problem='Téléchargement interrompu. Vérifiez votre connexion.'
            [IO.File]::Delete($job.Downloaded)
            if ($job.Migration) { [IO.File]::Copy($job.Target,$job.Downloaded) }
            else {
                $ui.Report('Téléchargement de la mise à jour…',3)
                Receive-PreparationUpdateFile $job.Url $job.Downloaded $job.Size $ui
            }
            $problem="Fichier corrompu ou version incompatible. Installation annulée."
            Confirm-Image $job.Downloaded $job.Hash
            Assert-PreparationUpdateExecutable $job.Downloaded $job.Edition $job.Repository ([version]$job.Version)
            $ui.Report('Installation de la mise à jour…',71)
            $problem="L’application est encore ouverte. Fermez-la puis réessayez."
            if (-not $released) {
                $parent=Get-Process -Id $job.ParentId -ErrorAction SilentlyContinue
                [IO.File]::WriteAllText((Join-Path $root 'release-parent'),'ready')
                $released=$true
                if ($parent -and $parent.StartTime.ToUniversalTime().Ticks -eq $job.ParentStart -and -not $parent.WaitForExit(60000)) { throw $problem }
            }
            foreach ($name in 'LDLC_PREPTOOL_MUTEX','Global\AllInAppPreparationBusy') {
                $lock=New-Object Threading.Mutex($false,$name)
                try { $held=$lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held=$true }
                if (-not $held) { $lock.Dispose(); throw $problem }
                $locks+=$lock
            }
            $problem="Windows a refusé le contrôle de démarrage du nouvel EXE."
            $probe=Start-Process -FilePath $job.Downloaded -ArgumentList '-SelfTest' -PassThru -ErrorAction Stop
            [void]$probe.Handle
            try {
                if (-not $probe.WaitForExit(60000)) { $probe.Kill(); throw $problem }
                if ($probe.ExitCode -ne 0) { throw $problem }
            } finally { $probe.Dispose() }
            $problem="Installation impossible. Vérifiez l’espace, les droits et les fichiers ouverts."
            [IO.File]::Copy($job.Target,$recovery,$true)
            Confirm-Image $recovery $job.ExpectedOldHash
            Install-PreparationUpdateTransaction $job.Target $job.Downloaded $job.Hash $job.ExpectedOldHash $job.Destination
            $installed=$true
            $problem='Nom, édition ou version du fichier installé incorrects.'
            if ((Get-Item -LiteralPath $job.Destination).Name -cne $expected) { throw $problem }
            Assert-PreparationUpdateExecutable $job.Destination $job.Edition $job.Repository ([version]$job.Version)
            $problem='Impossible de mettre à jour un raccourci. Vérifiez les droits.'
            Update-PreparationLinks $job $saved
            $problem="Ancien EXE verrouillé ou modifié. Fermez-le et réessayez."
            Confirm-Image $job.Target $job.ExpectedOldHash
            Confirm-Image $job.Destination $job.Hash
            [IO.File]::Delete($job.Downloaded)
            [IO.File]::Delete($job.Target)
            $removed=$true
            if ([IO.File]::Exists($job.Target)) { throw $problem }
            Confirm-Image $job.Destination $job.Hash
            foreach ($mutex in $locks) { $mutex.ReleaseMutex(); $mutex.Dispose() }
            $locks=@()
            $ui.Complete()
            if ($ui.WaitChoice() -eq 'launch') {
                $problem="Lancement refusé par Windows. Vérifiez les autorisations."
                Start-VerifiedApplication $job.Destination $job.Hash
            }
            break
        } catch {
            $errorText=$_.Exception.Message
            if ($_.Exception.GetBaseException() -is [UnauthorizedAccessException]) {
                $problem="Accès refusé. Vérifiez les droits sur le dossier de l’application."
            }
            try {
                $script:UpdateSurface=$null
                if ($removed) { Set-PreparationUpdateFile $recovery $job.Target $job.ExpectedOldHash }
                Confirm-Image $job.Target $job.ExpectedOldHash
                foreach ($path in $saved.Keys) { [IO.File]::WriteAllBytes($path,$saved[$path]) }
                if ($installed) {
                    Confirm-Image $job.Destination $job.Hash
                    [IO.File]::Delete($job.Destination)
                }
                $ui.Fail($problem,$true)
            } catch {
                $preserve=[IO.File]::Exists($recovery)
                $ui.Fail("Restauration incomplète. Vérifiez le dossier de l’application.",$false)
                [void]$ui.WaitChoice()
                break
            } finally { $script:UpdateSurface=$ui }
        } finally {
            foreach ($mutex in $locks) { $mutex.ReleaseMutex(); $mutex.Dispose() }
        }
    }
} finally {
    $ui.Shutdown()
    if (-not $preserve) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
}
'@
}
