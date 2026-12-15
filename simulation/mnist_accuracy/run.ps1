param(
    [ValidateRange(1,60000)][int]$TrainCount = 100,
    [ValidateRange(1,10000)][int]$TestCount = 10000,
    [ValidateRange(1,10000)][int]$Epochs = 1,
    [ValidateSet(784)][int]$Inputs = 784,
    [ValidateRange(2,5)][int]$LRShift = 4,
    [string]$VivadoBin = 'C:\Xilinx\Vivado\2024.2\bin',
    [string]$OutputDir = (Join-Path $PSScriptRoot (Get-Date -Format 'run_yyyyMMdd_HHmmss'))
)
$ErrorActionPreference = 'Stop'
$code = (Resolve-Path (Join-Path $PSScriptRoot '..\..\code')).Path
$core = Join-Path $code 'mac_test2\mac_test2.srcs\sources_1\new'
$shared = 'DFF','full_adder','serial_online_adder_block','parallel_online_adder_block','parallel_online_adder',
    'MSDF_ADD','vector_append','selector','append_and_select','output_and_update','output_and_update_0',
    'MSDF_MUL','MSDF_MUL_ADD','serializer','deserializer'
$shared += 'parallel_online_adder_4','parallel_online_adder_4_with_obuf','MSDF_MUL_ADD_8'
$tbArgs = @('-d','BP784','-i',$PSScriptRoot)
$genericArgs = @('--mt','off','--O1','--stats','-generic_top',('"LR_SHIFT={0}"' -f $LRShift))
$digits = 37
$network = 'RELU_MSDF','output_DERIVATIVE','output_GRADIENT','addtree_10','addtree_12',
    'hidden_neuron_784_input','output_neuron','hidden_error_calc_node','weight_bit_plane_mem','bp_784_12_10'
$sources = @($shared | ForEach-Object { Join-Path $code "new\$_.v" })
$sources += @($network | ForEach-Object { Join-Path $core "$_.v" })
$bench = Join-Path $PSScriptRoot 'TB_MNIST.sv'
$prepare = Join-Path $PSScriptRoot 'prepare.mjs'
$score = Join-Path $PSScriptRoot 'score.mjs'
$inputsToHash = $sources + @($bench,$prepare,$score,'images.mem','labels.mem')
if ($Inputs -eq 784) { $inputsToHash += (Join-Path $PSScriptRoot 'monitor784.svh') }
$run = New-Item -ItemType Directory -Path $OutputDir
Push-Location $run.FullName
try {
    & node $prepare . $TrainCount $TestCount $Inputs
    if ($LASTEXITCODE) { throw 'MNIST conversion failed' }
    Get-FileHash -LiteralPath $inputsToHash -Algorithm SHA256 | Export-Csv -Path 'run_sources.csv'
    & "$VivadoBin\xvlog.bat" @sources
    if ($LASTEXITCODE) { throw 'RTL compilation failed' }
    & "$VivadoBin\xvlog.bat" --sv @tbArgs $bench
    if ($LASTEXITCODE) { throw 'Testbench compilation failed' }
    & "$VivadoBin\xelab.bat" work.TB_MNIST -generic_top ('"TRAIN_COUNT={0}"' -f $TrainCount) `
        -generic_top ('"TEST_COUNT={0}"' -f $TestCount) -generic_top ('"EPOCHS={0}"' -f $Epochs) @genericArgs -s accuracy
    if ($LASTEXITCODE) { throw 'Elaboration failed' }
    & "$VivadoBin\xsim.bat" accuracy -R -log accuracy.log
    if ($LASTEXITCODE -or !(Select-String -Quiet -LiteralPath accuracy.log -SimpleMatch "MNIST_ACCURACY_PASS train=$TrainCount epochs=$Epochs test=$TestCount digits=$digits")) {
        throw 'Simulation incomplete; do not report partial accuracy'
    }
    if ($Inputs -eq 784 -and !(Select-String -Quiet -LiteralPath accuracy.log -SimpleMatch "BP784 shift=$LRShift")) {
        throw 'Unexpected or missing learning rate in simulation'
    }
    & node $score .
    if ($LASTEXITCODE) { throw 'Scoring failed' }
    Write-Output "Results: $($run.FullName)"
} finally {
    Pop-Location
}