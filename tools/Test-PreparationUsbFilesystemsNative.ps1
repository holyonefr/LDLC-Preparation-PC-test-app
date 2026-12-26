param([string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'Native Windows storage required.'}
Import-Module Hyper-V -ErrorAction Stop
. (Join-Path $RepositoryRoot 'modules/89.AutoUpdate.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ('AIA-VirtualUSB-'+[guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $root)
$source=Join-Path $root 'new.bin';$bytes=New-Object byte[] 131072;$bytes[0]=77;$bytes[1]=90;$bytes[2]=2;[IO.File]::WriteAllBytes($source,$bytes)
$newHash=(Get-FileHash -LiteralPath $source).Hash
$script:checks=0
function Assert($Value,$Message){if(-not $Value){throw $Message};$script:checks++}
function Reject([scriptblock]$Action,$Message){$failed=$false;try{&$Action|Out-Null}catch{$failed=$true};Assert $failed $Message}
function Assert-OwnedVirtualDisk {
    param([string]$Path,[int]$Number)
    $vhd=Get-VHD -Path $Path -ErrorAction Stop
    $disk=Get-Disk -Number $Number -ErrorAction Stop
    if(-not $vhd.Attached -or $vhd.DiskNumber -ne $Number -or $Number -le 0 -or $disk.IsBoot -or $disk.IsSystem -or $disk.Size -ne 64MB -or [IO.Path]::GetFullPath($vhd.Path) -ine [IO.Path]::GetFullPath($Path)){throw 'Owned virtual disk identity check failed; no physical disk may be changed.'}
}
try{
    foreach($fs in @('FAT32','exFAT','NTFS')){
        $path=Join-Path $root ($fs+'.vhdx');$mounted=$false;$number=$null
        try{
            New-VHD -Path $path -Dynamic -SizeBytes 64MB | Out-Null
            $disk=Mount-VHD -Path $path -NoDriveLetter -PassThru|Get-Disk
            $mounted=$true;$number=[int]$disk.Number
            Assert-OwnedVirtualDisk $path $number
            if($disk.PartitionStyle -ne 'RAW'){throw 'Only the newly created blank virtual disk may be initialized.'}
            Initialize-Disk -Number $number -PartitionStyle MBR|Out-Null
            $partition=New-Partition -DiskNumber $number -UseMaximumSize -AssignDriveLetter
            if($partition.DiskNumber -ne $number -or -not $partition.DriveLetter){throw 'Owned partition identity mismatch.'}
            $label=('AIA'+[guid]::NewGuid().ToString('N').Substring(0,8)).ToUpperInvariant()
            $volume=$partition|Format-Volume -FileSystem $fs -NewFileSystemLabel $label -Force -Confirm:$false
            $drive=([string]$partition.DriveLetter)+':\'
            Assert-OwnedVirtualDisk $path $number
            Assert ((Get-Volume -DriveLetter $partition.DriveLetter).FileSystemLabel -eq $label) 'Owned volume label mismatch'
            $target=Join-Path $drive "portable's app.exe"
            $old=New-Object byte[] 4096;$old[0]=77;$old[1]=90;$old[2]=1;[IO.File]::WriteAllBytes($target,$old)
            $oldHash=(Get-FileHash -LiteralPath $target).Hash
            $settings=Join-Path $drive 'settings.json';[IO.File]::WriteAllText($settings,'keep')
            Assert-OwnedVirtualDisk $path $number
            Set-Disk -Number $number -IsReadOnly $true
            try{
                Reject {Install-PreparationUpdateTransaction $target $source $newHash $oldHash (Join-Path $root ($fs+'-read-only.exe'))} ($fs+': write-protected disk accepted')
                Assert ((Get-FileHash -LiteralPath $target).Hash -eq $oldHash) ($fs+': read-only attempt damaged previous version')
            }finally{Assert-OwnedVirtualDisk $path $number;Set-Disk -Number $number -IsReadOnly $false}
            $filler=Join-Path $drive 'fill.bin';$stream=$null
            try{
                Assert-OwnedVirtualDisk $path $number
                $stream=[IO.File]::Open($filler,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                $large=New-Object byte[] 1048576;$small=New-Object byte[] 4096;$full=$false
                try{for($i=0;$i -lt 80;$i++){$stream.Write($large,0,$large.Length)}}catch [IO.IOException]{$full=$true}
                if(-not $full){throw 'Virtual disk fill exceeded its 64 MB bound.'}
                try{for($i=0;$i -lt 256;$i++){$stream.Write($small,0,$small.Length)}}catch [IO.IOException]{}
            }finally{if($stream){try{$stream.Dispose()}catch [IO.IOException]{}}}
            try{
                Reject {Install-PreparationUpdateTransaction $target $source $newHash $oldHash (Join-Path $root ($fs+'-full.exe'))} ($fs+': full disk accepted')
                Assert ((Get-FileHash -LiteralPath $target).Hash -eq $oldHash) ($fs+': full disk damaged previous version')
            }finally{Remove-Item -LiteralPath $filler -Force}
            $backup=Join-Path $root ($fs+'-previous.exe')
            Install-PreparationUpdateTransaction $target $source $newHash $oldHash $backup
            Assert ((Get-FileHash -LiteralPath $target).Hash -eq $newHash) ($fs+': replacement hash mismatch')
            Assert ((Get-FileHash -LiteralPath $backup).Hash -eq $oldHash) ($fs+': backup corrupt')
            $move = ${function:Move-PreparationUpdateFile}
            $script:corruptOnce = $true
            function Move-PreparationUpdateFile {
                param($Source, $Target)
                & $move $Source $Target
                if ($script:corruptOnce) { $script:corruptOnce = $false; [IO.File]::WriteAllText($Target, 'corrupt') }
            }
            try{
                Reject {Install-PreparationUpdateTransaction $target $backup $oldHash $newHash (Join-Path $root ($fs+'-restore.exe'))} ($fs+': integrity failure not reported')
                Assert ((Get-FileHash -LiteralPath $target).Hash -eq $newHash) ($fs+': rollback did not preserve current version')
            }finally{ Set-Item Function:Move-PreparationUpdateFile -Value $move }
            Assert (@(Get-ChildItem -LiteralPath $drive -Force | Where-Object Name -like 'portable*').Count -eq 1) ($fs+': staging or backup left beside executable')
            Assert ([IO.File]::ReadAllText($settings) -eq 'keep') ($fs+': settings changed')
            Write-Host ('Virtual USB '+$fs+' passed: replacement, flush, exact backup, read-only/full media refusal, rollback, settings. No physical removable device used.')
        }finally{
            if($mounted){Assert-OwnedVirtualDisk $path $number;Set-Disk -Number $number -IsReadOnly $false;Dismount-VHD -Path $path}
            if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}
        }
    }
    Write-Host "Virtual USB filesystems: $script:checks checks passed on owned 64 MB VHDX volumes only; no physical/system disk formatted."
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
