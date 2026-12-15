[CmdletBinding()]
param(
    [Parameter(Mandatory)][datetime]$Since,
    [string]$OutputDirectory=(Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) ('AllInApp-Diagnostic-'+(Get-Date -Format yyyyMMdd-HHmmss)))
)
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'Collecte a executer sur le Windows concerne, apres le plantage.'}
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules/88.CompletionDiagnostics.ps1')
[void](New-Item -ItemType Directory -Path $OutputDirectory -Force)
$errors=New-Object 'Collections.Generic.List[string]'
$events=@();$reliability=@();$reports=@();$os=$null
try {$events=@(Get-PreparationSettingsCrash -Since $Since)}catch{$errors.Add('Application Event Log: '+$_.Exception.Message)}
try {
    $reliability=@(Get-CimInstance Win32_ReliabilityRecords -ErrorAction Stop | Where-Object { $_.TimeGenerated -ge $Since -and $_.ProductName -match '(?i)^SystemSettings(?:\.exe)?$' } | Select-Object TimeGenerated,SourceName,EventIdentifier,ProductName,Message)
}catch{$errors.Add('Reliability: '+$_.Exception.Message)}
foreach($werRoot in @((Join-Path $env:ProgramData 'Microsoft/Windows/WER/ReportArchive'),(Join-Path $env:ProgramData 'Microsoft/Windows/WER/ReportQueue'))){
    if(-not(Test-Path -LiteralPath $werRoot)){continue}
    try {
        foreach($report in @(Get-ChildItem -LiteralPath $werRoot -Filter Report.wer -Recurse -File -ErrorAction Stop | Where-Object LastWriteTime -GE $Since)){
            $lines=Get-Content -LiteralPath $report.FullName -ErrorAction Stop
            if(-not @($lines|Where-Object {$_ -match '^(AppName|Sig\[0\]\.Value)=SystemSettings\.exe$'}).Count){continue}
            # Keep crash signatures only. Do not copy dumps, attachments, paths,
            # account names or the complete WER file into a shareable report.
            $signature=@($lines|Where-Object {$_ -match '^(EventType|ReportIdentifier|AppName|AppVersion|Sig\[\d+\]\.(Name|Value))='})
            $reports+=@{LastWriteTime=$report.LastWriteTime;Signature=$signature}
        }
    }catch{$errors.Add('WER: '+$_.Exception.Message)}
}
try{$os=Get-CimInstance Win32_OperatingSystem -ErrorAction Stop|Select-Object Caption,Version,BuildNumber}catch{$errors.Add('OS: '+$_.Exception.Message)}
$path=Join-Path $OutputDirectory 'SystemSettings-evidence.json'
@{Since=$Since;CollectedAt=Get-Date;OS=$os;ApplicationEvents=$events;Reliability=$reliability;WER=$reports;CollectionErrors=@($errors.ToArray());Conclusion='Correlation temporelle uniquement : examiner module, versions, code, chronologie et reproduction avant attribution.'}|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $path -Encoding UTF8
Write-Host "Rapport local : $path"
