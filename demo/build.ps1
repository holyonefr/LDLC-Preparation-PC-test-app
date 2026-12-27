$ErrorActionPreference='Stop'
$csc="$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
foreach($v in '2.7.10','2.7.9'){
    $code=[IO.File]::ReadAllText("$PWD/demo/Demo.cs").Replace('VERSION',"$v.0")
    $extra=@()
    if($v -eq '2.7.9'){
        $code=$code.Replace('EXPECTED_HASH',(Get-FileHash AllInApp-TEST-2.7.10.exe).Hash)
        $extra=@('/define:STARTER','/resource:assets\update-brands.jpg,art','assets\UpdateDialog.cs')
    }
    $code | Set-Content -Encoding UTF8 Build.cs
    $result=& $csc /nologo /codepage:65001 /target:winexe /optimize+ /win32icon:logo-ldlc-com.ico /resource:assets\UI_Background.v2.png,home "/out:AllInApp-TEST-$v.exe" @extra Build.cs
    if($LASTEXITCODE){throw ("Compilation failed "+($result -join " "))}
}
