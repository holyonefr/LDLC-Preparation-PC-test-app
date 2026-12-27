$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type -Path "$PWD/assets/UpdateDialog.cs" -ReferencedAssemblies System.Drawing,System.Windows.Forms
Add-Type 'using System; using System.Runtime.InteropServices; public class WindowSize { [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int width,int height,uint flags); }'
$ctor=[AllInAppUpdateDialog].GetConstructors([Reflection.BindingFlags]'NonPublic,Instance')[0]
$view=$ctor.Invoke([object[]]@('LDLC TEST','2.7.7.0','2.7.8.0',[IO.File]::ReadAllBytes("$PWD/assets/update-brands.jpg")))
$panel=New-Object Windows.Forms.Panel
$panel.Size=[Drawing.Size]::new(2560,1440)
$view.TopLevel=$false
$panel.Controls.Add($view)
[void]$panel.Handle
[void]$view.Handle
$view.Show()
[void][WindowSize]::SetWindowPos($view.Handle,[IntPtr]::Zero,0,0,1250,625,20)
if($view.Width -ne 1250){throw 'Wrong layout size'}
$dir=New-Item -ItemType Directory -Force demo/screens
function Capture($name){
    $bmp=[Drawing.Bitmap]::new(1250,625)
    $view.DrawToBitmap($bmp,$view.ClientRectangle)
    $bmp.Save("$dir/$name.png",[Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return (Get-FileHash "$dir/$name.png").Hash
}
$initial=Capture 'initial'
foreach($name in 'MinimizeWindow','MaximizeWindow','CloseWindow'){
    $b=$view.Controls[$name]
    foreach($event in 'OnMouseEnter','OnMouseLeave'){
        $b.GetType().GetMethod($event,[Reflection.BindingFlags]'NonPublic,Instance').Invoke($b,@([EventArgs]::Empty))
        if($event -eq 'OnMouseEnter'){
            if((Capture $name) -eq $initial){throw "No hover $name"}
        }elseif((Capture 'after') -ne $initial){throw "Residual hover $name"}
    }
}
$panel.Dispose()
