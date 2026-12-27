$ErrorActionPreference='Stop'
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Click {
 public static IntPtr Window(string name){return FindWindow(null,name);}
 public static IntPtr Button(IntPtr h,string name){return FindWindowEx(h,IntPtr.Zero,null,name);}
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent,IntPtr prev,string cls,string text);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd,int msg,IntPtr w,IntPtr l);
}
'@
function Press($window,$button){
    $end=[datetime]::UtcNow.AddSeconds(35)
    do{
        Start-Sleep -Milliseconds 100
        $h=[Click]::Window($window)
        if($h -ne [IntPtr]::Zero){
            $b=[Click]::Button($h,$button)
            if([Click]::IsWindowVisible($b) -and [Click]::PostMessage($b,245,[IntPtr]::Zero,[IntPtr]::Zero)){return}
        }
    }while([datetime]::UtcNow -lt $end)
    throw "Timeout $window / $button"
}
Set-Location $env:RUNNER_TEMP
$old='AllInApp-TEST-2.7.9.exe'
$new='AllInApp-TEST-2.7.10.exe'
$base='https://github.com/holyonefr/LDLC-Preparation-PC-test-app/releases/download/demo-premier-affichage-279/'
(New-Object Net.WebClient).DownloadFile($base+$old,"$PWD\$old")
$dialog='Mise à jour All in App'
$p=Start-Process ".\$old" -PassThru
Press $dialog 'Plus tard'
Press 'All in App TEST 2.7.9.0' 'Quitter'
if(-not $p.WaitForExit(5000) -or (Test-Path $new)){throw 'Defer failed'}
$p=Start-Process ".\$old" -PassThru
Press $dialog 'Mettre à jour maintenant'
$watch=[Diagnostics.Stopwatch]::StartNew()
Press $dialog 'Lancer le All in App'
if($watch.ElapsedMilliseconds -lt 4900){throw 'Progress too fast'}
Press 'All in App TEST 2.7.10.0' 'Quitter'
if((Test-Path $old) -or (Get-Item $new).VersionInfo.FileVersion -ne '2.7.10.0'){throw 'Invalid result'}
Write-Host "::notice::Both public programs passed. Launch at $($watch.ElapsedMilliseconds) ms"
