# Shared updater. Identity and trust are embedded at build time, never read from USB.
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
        $assembly = [Reflection.Assembly]::ReflectionOnlyLoad([IO.File]::ReadAllBytes($Path))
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
            if ($ProgressBar) { $ProgressBar.Value = [math]::Min(100, [int](100 * $total / $ExpectedSize)); [Windows.Forms.Application]::DoEvents() }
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
        Move-PreparationUpdateFile -Source $staged -Target $Target
    } finally { if (Test-Path -LiteralPath $staged) { Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue } }
}

function Install-PreparationUpdateTransaction {
    param([string]$Target, [string]$Downloaded, [string]$Hash, [string]$ExpectedOldHash, [string]$Destination)
    if ((Get-FileHash -LiteralPath $Downloaded -Algorithm SHA256).Hash -ine $Hash) { throw 'Empreinte du telechargement invalide.' }
    if ((Get-FileHash -LiteralPath $Target -Algorithm SHA256).Hash -ine $ExpectedOldHash) { throw 'Executable modifie depuis la verification.' }

    Set-PreparationUpdateFile -Source $Downloaded -Target $Destination -Hash $Hash
    try {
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

function Show-PreparationUpdateDialog {
    param([string]$Edition, [version]$Version)
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    if (-not ('AllInAppUpdateDialog' -as [type])) {
        $source = if ($script:PreparationUpdateDialogSource) {
            [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($script:PreparationUpdateDialogSource))
        } else {
            Get-Content -LiteralPath (Join-Path $PSScriptRoot '../assets/UpdateDialog.cs') -Raw
        }
        Add-Type -TypeDefinition $source -ReferencedAssemblies System.Windows.Forms, System.Drawing
    }
    [byte[]]$brands = if ($script:PreparationUpdateDialogBrands) {
        [Convert]::FromBase64String($script:PreparationUpdateDialogBrands)
    } else {
        [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot '../assets/update-brands.png'))
    }
    $editionName = switch ($Edition) {
        'NUMERIKS' { "Numerik's" }
        'BETA' { 'Bêta' }
        default { $Edition }
    }
    $dialog = [AllInAppUpdateDialog]::new($editionName, $Version.ToString(), $brands)
    try { return $dialog.ShowDialog() -eq 'OK' } finally { $dialog.Dispose() }
}

function Start-PreparationAutoUpdate {
    # Called only by the interactive main UI after obtaining the preparation mutex,
    # before its worker exists. Workers/tests/preview never reach this hook.
    $identity = $script:PreparationUpdateIdentity
    if (-not $identity -or -not $identity.PublicKeyXml -or -not (Test-LDLCRunningAsExecutable)) { return $false }
    $stage = $null; $form = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        if (Test-PreparationExecutionBusy) { Write-Info 'Preparation active : aucune mise a jour proposee.'; return $false }
        $target = Get-LDLCEntryPointPath
        $current = [version][Diagnostics.FileVersionInfo]::GetVersionInfo($target).FileVersion
        # Querying GitHub itself is the Internet check: ICMP/captive portal probes
        # would give misleading results. Offline/timeout never blocks preparation.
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
        $manifest = Read-PreparationSignedUpdate -Envelope $envelope -Identity $identity -CurrentVersion $current -IncludeCurrent:$renamedByLegacyUpdater
        if (-not $manifest) { return $false }
        $migration = [version]$manifest.Version -eq $current
        $expectedOldHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
        if ($migration -and $expectedOldHash -ine $manifest.Sha256) { return $false }
        $destinationName = if ($migration) { $currentName } else { Get-PreparationVersionedExecutableName $identity.Edition ([version]$manifest.Version) }
        $destination = Join-Path (Split-Path -Parent $target) $destinationName
        if (Test-Path -LiteralPath $destination) {
            Write-Info ('Mise a jour non effectuee : le fichier existe deja : ' + $destinationName)
            return $false
        }
        if (-not $migration -and -not (Show-PreparationUpdateDialog -Edition $identity.Edition -Version ([version]$manifest.Version))) {
            return $false
        }
        # Private staging under ProgramData. Never execute a helper from a shared
        # writable TEMP directory in an elevated process.
        $stage = New-PreparationPrivateWorkspace -Prefix AllInAppUpdate
        $downloaded = Join-Path $stage 'candidate.exe'
        if ($migration) {
            [IO.File]::Copy($target, $downloaded)
        } else {
            $form=New-Object Windows.Forms.Form; $form.Text='Telechargement de la mise a jour'; $form.Width=440; $form.Height=110; $form.ControlBox=$false; $form.StartPosition='CenterScreen'
            $bar=New-Object Windows.Forms.ProgressBar; $bar.SetBounds(20,20,380,25); $form.Controls.Add($bar); $form.Show()
            Receive-PreparationUpdateFile -Url $manifest.Url -Path $downloaded -ExpectedSize $manifest.Size -ProgressBar $bar
        }
        if ((Get-FileHash -LiteralPath $downloaded -Algorithm SHA256).Hash -ine $manifest.Sha256) { throw 'Empreinte du binaire invalide.' }
        Assert-PreparationUpdateExecutable -Path $downloaded -Edition $identity.Edition -Repository $identity.Repository -Version ([version]$manifest.Version)
        $job = @{ Edition=$identity.Edition; Repository=$identity.Repository; Version=$manifest.Version; Target=$target; Destination=$destination; Downloaded=$downloaded; Hash=$manifest.Sha256; ExpectedOldHash=$expectedOldHash; ParentId=$PID; ParentStart=(Get-Process -Id $PID).StartTime.ToUniversalTime().Ticks }
        $job | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stage 'job.json') -Encoding UTF8
        $helper = Get-PreparationUpdateHelper
        $helperPath = Join-Path $stage 'updater.ps1'
        [IO.File]::WriteAllText($helperPath,$helper,(New-Object Text.UTF8Encoding($true)))
        $ps = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        [void](Start-Process -FilePath $ps -ArgumentList @('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',('"'+$helperPath+'"')) -WindowStyle Hidden -ErrorAction Stop)
        $stage = $null # helper now owns cleanup
        return $true
    } catch {
        Write-Info ('Mise a jour non effectuee : ' + $_.Exception.Message)
        return $false
    } finally {
        if ($form) { $form.Dispose() }
        if ($stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Get-PreparationUpdateHelper {
    $definitions = foreach ($name in @('Assert-PreparationUpdateExecutable', 'Move-PreparationUpdateFile', 'Set-PreparationUpdateFile', 'Install-PreparationUpdateTransaction')) {
        'function ' + $name + ' {' + (Get-Item -LiteralPath ('Function:' + $name)).ScriptBlock.ToString() + "`n}"
    }
    return '$ErrorActionPreference = "Stop"' + "`n" + ($definitions -join "`n") + "`n" + @'
$root = $PSScriptRoot
$job = Get-Content -LiteralPath (Join-Path $root 'job.json') -Raw | ConvertFrom-Json
$lock = $null; $held = $false; $busyLock=$null; $busyHeld=$false
try {
    $parent = Get-Process -Id $job.ParentId -ErrorAction SilentlyContinue
    if ($parent -and $parent.StartTime.ToUniversalTime().Ticks -eq $job.ParentStart) {
        if (-not $parent.WaitForExit(60000)) { throw 'Application encore active ; mise a jour annulee.' }
    }
    $lock = New-Object Threading.Mutex($false, 'LDLC_PREPTOOL_MUTEX')
    try { $held = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held = $true }
    if (-not $held) { throw 'Preparation active ; mise a jour annulee.' }
    $busyLock=New-Object Threading.Mutex($false, 'Global\AllInAppPreparationBusy')
    try {$busyHeld=$busyLock.WaitOne(0)}catch [Threading.AbandonedMutexException]{$busyHeld=$true}
    if(-not $busyHeld){throw 'Un worker de preparation est toujours actif ; mise a jour annulee.'}
    if ((Get-FileHash -LiteralPath $job.Downloaded -Algorithm SHA256).Hash -ine $job.Hash) { throw 'Binaire corrompu avant autotest.' }
    Assert-PreparationUpdateExecutable -Path $job.Downloaded -Edition $job.Edition -Repository $job.Repository -Version ([version]$job.Version)
    # Every supported edition has a side-effect-free SelfTest startup contract.
    $probe = Start-Process -FilePath $job.Downloaded -ArgumentList '-SelfTest' -PassThru -ErrorAction Stop
    if (-not $probe.WaitForExit(60000)) { $probe.Kill(); throw 'Autotest du nouveau binaire bloque.' }
    if ($probe.ExitCode -ne 0) { throw ('Autotest du nouveau binaire en echec : ' + $probe.ExitCode) }
    Install-PreparationUpdateTransaction -Target $job.Target -Downloaded $job.Downloaded -Hash $job.Hash -ExpectedOldHash $job.ExpectedOldHash -Destination $job.Destination
    $lock.ReleaseMutex(); $held=$false
    $busyLock.ReleaseMutex(); $busyHeld=$false
    try {
        $launched = Start-Process -FilePath $job.Destination -WorkingDirectory (Split-Path -Parent $job.Destination) -WindowStyle Normal -PassThru -ErrorAction Stop
        if ($launched.WaitForExit(3000) -and $launched.ExitCode -ne 0) { throw ('Demarrage en echec : ' + $launched.ExitCode) }
    }
    catch {
        if ((Get-FileHash -LiteralPath $job.Destination -ErrorAction SilentlyContinue).Hash -ieq $job.Hash) {
            [IO.File]::Delete($job.Destination)
        }
        throw
    }
    if ((Get-FileHash -LiteralPath $job.Target).Hash -ine $job.ExpectedOldHash) {
        throw 'Ancien fichier modifie ; il a ete conserve.'
    }
    [IO.File]::Delete($job.Target)
} catch {
    $failure=$_.Exception.Message
    try { [IO.File]::AppendAllText(($job.Target+'.update-error.log'), ([datetime]::UtcNow.ToString('o')+' '+$failure+[Environment]::NewLine)) } catch {}
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show(('Mise à jour interrompue. ' + $failure), 'All in App')
} finally {
    if ($held) { $lock.ReleaseMutex() }; if ($lock) { $lock.Dispose() }
    if($busyHeld){$busyLock.ReleaseMutex()};if($busyLock){$busyLock.Dispose()}
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
'@
}
