param(
    [ValidateRange(1,60000)][int]$TrainCount = 100,
    [ValidateRange(1,10000)][int]$TestCount = 100,
    [ValidateRange(1,10000)][int]$Epochs = 1,
    [ValidateRange(2,5)][int[]]$Shifts = @(4,2,3,5),
    [string]$OutputDir = (Join-Path $PSScriptRoot (Get-Date -Format 'sweep784_yyyyMMdd_HHmmss'))
)
$ErrorActionPreference = 'Stop'
$dir = New-Item -ItemType Directory -Path $OutputDir
foreach ($shift in $Shifts) {
    $run = Join-Path $dir.FullName "shift$shift"
    & "$PSScriptRoot\run.ps1" -Inputs 784 -LRShift $shift -TrainCount $TrainCount -TestCount $TestCount -Epochs $Epochs -OutputDir $run
    $report = Get-Content -Raw -LiteralPath (Join-Path $run 'accuracy.json') | ConvertFrom-Json
    if ($report.learningRate -ne [math]::Pow(2,-$shift) -or $report.test.count -ne $TestCount) { throw 'Unexpected simulation result' }
    [pscustomobject]@{
        LRShift=$shift; Rate=$report.learningRate; Epochs=$Epochs; TrainCount=$TrainCount; TestCount=$TestCount
        TrainPct=$report.train.accuracyPct; TestPct=$report.test.accuracyPct; TestMSE=$report.test.mse
        TestTies=$report.test.tieRate; TestSaturation=$report.test.outputSaturation
        W1Change=$report.online[-1].w1Change; W2Change=$report.online[-1].w2Change
    } | Export-Csv -Append -LiteralPath (Join-Path $dir.FullName 'comparison.csv') -Encoding UTF8
}