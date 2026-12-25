# Offline A/B test. No application startup, Roblox, real input or settings.
# Example: pwsh -File tests/CompareReels.ps1 -Ramp -Trajectory -Quick [-TracePath path/to/reel-debug.log]
# -Kraken models input transitions lost during forced movement, in both directions.
# -Trajectory isolates the target predictor on the ordinary controller.
# -Resilience compares the same controller with and without verified points.
# -Halibut compares the old target/PID, both Halibut paths, and ordinary fishing.
# -Noiseform compares legacy, fixed departure and adaptive laser timing.
# -Requiem counts covered input transitions after the modeled delivery delay.
# -Noiseform -Observed uses measured delay limits and a simulated 20% bar.
# Add -Alternate to change points, seeds, widths and hardware together.
# -Quick uses one seed and one hardware profile for a rod or -Resilience,
# or just the general preset for the legacy and trajectory comparisons.
param(
    [string]$Ahk = "$env:ProgramFiles\AutoHotkey\v2\AutoHotkey64.exe",
    [string]$TracePath,
    [switch]$Ramp,
    [switch]$Trajectory,
    [switch]$Polling,
    [switch]$Resilience,
    [switch]$Halibut,
    [switch]$Noiseform,
    [switch]$Requiem,
    [switch]$Kraken,
    [switch]$Observed,
    [switch]$Alternate,
    [switch]$Quick
)
$ErrorActionPreference = 'Stop'
if ($Alternate -and !($Resilience -or $Halibut -or $Noiseform -or $Requiem)) { throw '-Alternate requires -Resilience, -Halibut, -Noiseform or -Requiem.' }
if ($Requiem) {
    if ($Kraken -or $Halibut -or $Noiseform -or $Resilience -or $Polling -or $Trajectory -or $TracePath) { throw 'Run -Requiem separately.' }
    $Ramp = $true
}
if ($Observed -and (!$Noiseform -or $Alternate)) { throw '-Observed is only for -Noiseform without -Alternate.' }
if ($Kraken) {
    if ($Halibut -or $Noiseform -or $Resilience -or $Polling -or $Trajectory -or $TracePath) { throw 'Run -Kraken separately.' }
    $Ramp = $true
}
if ($Halibut -or $Noiseform) {
    if (($Halibut -and $Noiseform) -or $Resilience -or $Polling -or $Trajectory -or $TracePath) { throw 'Select a single special rod comparison.' }
    $Ramp = $true
}
if ($Resilience) {
    if ($Polling -or $Trajectory) { throw 'Choose one comparison at a time.' }
    $Ramp = $true
}
$src = Join-Path $PSScriptRoot '..\shared'
$fish = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'Fish.ahk')
$constants = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'Constants.ahk')
function Get-ReelDefinition([string]$Text, [string]$Prefix) {
    # Top-level functions and classes end at the first unindented closing brace.
    $pattern = '(?ms)^' + [regex]::Escape($Prefix) + '.*?^\}\r?$'
    $match = [regex]::Match($Text, $pattern)
    if (!$match.Success) { throw "Missing definition $Prefix" }
    return $match.Value
}
$parts = @(
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'ReelBench.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'KrakenBench.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'HalibutBench.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'NoiseformBench.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'NormalReel.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'RequiemReel.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'KrakenRecovery.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'ReelWallRecovery.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'HalibutReel.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'HalibutWarning.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'NoiseformReel.ahk'))
    (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $src 'NoiseformBeam.ahk'))
    (Get-ReelDefinition $constants 'GetFishingTuningPresetValues(')
)
foreach ($prefix in 'ReelTimedPwm(', 'ComputeReelControl(', 'ApplyReelControl(', 'PublishReelDebugEdge(',
    '_StampReelDebug(', 'ReelDebugExtrasFrom(', 'MergeReelDebugMap(',
    'class FishingController {', 'class NormalFishingController extends', 'class HalibutHarpoonController extends',
    'class NoiseformController extends', 'class RequiemController extends') {
    $parts += (Get-ReelDefinition $fish $prefix).Replace('A_TickCount', 'Bench.now')
}
$script = $parts -join [Environment]::NewLine
if ($script -match '(?im)^\s*(?:#Include|Send(?:Input)?\(|Click\(|DllCall\(|Run\(|MouseMove\(|SetTimer\()') {
    throw 'Unexpected non-simulation code'
}
$arguments = @('/ErrorStdOut=UTF-8', '*', $(if ($Ramp) { 'ramp' } else { 'constant' }))
$mode = if ($Requiem) { 'requiem' } elseif ($Kraken) { 'kraken' } elseif ($Noiseform) { 'noiseform' } elseif ($Halibut) { 'halibut' } elseif ($Resilience) { 'resilience' } elseif ($Polling) { 'polling' } elseif ($Trajectory) { 'trajectory' } else { 'legacy' }
if ($Alternate) { $mode += '-alt' }
if ($Observed) { $mode += '-observed' }
$arguments += $mode
$arguments += $(if ($Quick) { 'quick' } else { 'all' })
if ($TracePath) { $arguments += (Resolve-Path -LiteralPath $TracePath).Path }
$script | & $Ahk @arguments | Out-String | Write-Output
if ($LASTEXITCODE -ne 0) { throw "Reel test failed ($LASTEXITCODE)" }
