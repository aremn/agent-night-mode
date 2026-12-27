# Stops the case fans for the night on Gigabyte motherboards. See "Add your hardware" in README.md.
# Uses the fan service of GIGABYTE Control Center, which has to be installed. Tested on X870 EAGLE WIFI7.
#
# The motherboard follows the curves by itself: a fan that is off starts when the air in the case gets warm,
# even if this script or Windows hangs.
param(
    [Parameter(Mandatory)][ValidateSet('find', 'off', 'on')][string]$Action,
    # Internal: the elevated process that changes the fans, waits for the night to end and puts them back.
    [string]$NightFile
)
$ErrorActionPreference = 'Stop'
if ($Action -eq 'on') { return }        # the elevated process does it when the night ends

# Temperature in degrees = fan speed in percent. Eight points, as in GIGABYTE Control Center.
$NightCurve = @(@(0, 0), @(20, 0), @(30, 0), @(40, 0), @(45, 40), @(50, 60), @(55, 80), @(60, 100))
# Faster than this is more likely a pump than a case fan.
$MaxCaseRpm = 1800

$dir = Join-Path $env:LOCALAPPDATA 'AgentNightMode'
$ready = New-Object Threading.EventWaitHandle $false, 'AutoReset', 'Local\AgentNightModeFans'

if (-not $NightFile) {
    $NightFile = Join-Path $dir 'before-the-night.json'
    $board = Get-CimInstance Win32_BaseBoard
    if ($board.Manufacturer -notmatch 'Gigabyte') { return }
    if (-not (Get-Service EasyTuneEngineService -ErrorAction SilentlyContinue)) {
        if ($Action -eq 'off') { 'Case fans: install GIGABYTE Control Center with its Fan Control to stop them' }
        return
    }
    if ($Action -eq 'find') { return "Gigabyte $($board.Product)" }
    Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" off -NightFile `"$NightFile`""
    if (-not $ready.WaitOne(60000)) { throw "no answer, see fans.log in $dir" }
    return (Get-Content (Join-Path $dir 'fans.log') -Tail 1 -Encoding UTF8).Substring(21)
}

$beforeFile = Join-Path $dir 'fans-before-the-night.json'
function Write-Log($Text) { Add-Content (Join-Path $dir 'fans.log') "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Text" -Encoding UTF8 }

function Get-Curve([int]$Index) {
    $set = New-Object Gigabyte.EnvironmentControl.Common.CoolingDevice.Fan.CoordinateSystem.SmartFanDataPointSet
    $fan.Get($Index, [ref]$set)
    @{ Index = $Index; Mode = [int]$set.Mode; Delta = $set.DeltaTemperature; Speed = $set.FanSpeed; Points = @($set.DataPoints | ForEach-Object { , @($_.X, $_.Y) }) }
}

function Set-Curve($Curve) {
    $set = New-Object Gigabyte.EnvironmentControl.Common.CoolingDevice.Fan.CoordinateSystem.SmartFanDataPointSet
    $set.Mode = $Curve.Mode; $set.DeltaTemperature = $Curve.Delta; $set.FanSpeed = $Curve.Speed
    $set.DataPoints = New-Object 'Collections.Generic.List[Gigabyte.EnvironmentControl.Common.CoolingDevice.Fan.CoordinateSystem.SmartFanDataPoint]'
    foreach ($p in $Curve.Points) {
        $point = New-Object Gigabyte.EnvironmentControl.Common.CoolingDevice.Fan.CoordinateSystem.SmartFanDataPoint
        $point.X = $p[0]; $point.Y = $p[1]
        $set.DataPoints.Add($point)
    }
    $fan.Set($Curve.Index, $set)
    $now = Get-Curve $Curve.Index
    if ("$($now.Points | ForEach-Object { $_ })" -ne "$($Curve.Points | ForEach-Object { $_ })") { throw "Fan $($Curve.Index) did not accept the curve" }
}

# Only fans that are surely case fans. Without a doubt or not at all.
function Find-CaseFans {
    $degrees = New-Object 'Collections.Generic.List[single]'; $rpm = New-Object 'Collections.Generic.List[single]'
    $fan.GetHardwareMonitorDatas([ref]$degrees, [ref]$rpm)
    $cpu = @(0..($count - 1) | Where-Object { (Get-Title Control $_) -eq 'CPU' })
    if (-not $cpu.Count -or $rpm[$cpu[0]] -eq 0) { throw 'Nothing spins on the CPU fan header, so this may be water cooling' }
    $found = @(0..($count - 1) | Where-Object { (Get-Title Control $_) -match '^System \d+$' -and $rpm[$_] -gt 0 })
    $fast = @($found | Where-Object { $rpm[$_] -gt $MaxCaseRpm })
    if ($fast.Count) { throw "$(Get-Title Control $fast[0]) spins at $([int]$rpm[$fast[0]]) rpm and may be a pump" }
    if (-not $found.Count) { throw 'No case fan is connected to the motherboard' }
    # The curve must follow the air in the case, otherwise the fan would not start in time.
    foreach ($i in $found) { $s = 0; $fan.GetTemperatureInputSelection($i, [ref]$s); if ((Get-Title Temperature $s) -notmatch '^System') { throw "$(Get-Title Control $i) does not follow the temperature of the case" } }
    $found
}

function Write-Sensors($When) {
    $degrees = New-Object 'Collections.Generic.List[single]'; $rpm = New-Object 'Collections.Generic.List[single]'
    $fan.GetHardwareMonitorDatas([ref]$degrees, [ref]$rpm)
    $all = foreach ($i in 0..($degrees.Count - 1)) { "$(Get-Title Temperature $i) $([int]$degrees[$i]) C" }
    $all += foreach ($i in 0..($rpm.Count - 1)) { if ($i -lt $count) { "$(Get-Title Fan $i) $([int]$rpm[$i]) rpm" } }
    Write-Log "${When}: $($all -join ', ')"
}
function Get-Title($Type, $Index) { $t = ''; $fan.GetSensorTitle($Type, $Index, [ref]$t); $t }

$service = Get-Service EasyTuneEngineService
$wasRunning = $service.Status -eq 'Running'
$before = $null
try {
    if (-not $wasRunning) { Start-Service $service }
    $lib = Join-Path $env:ProgramFiles 'GIGABYTE\Control Center\Lib\MBEasyTune\mb'
    foreach ($f in 'Gigabyte.EnvironmentControl.Common.dll', 'Gigabyte.Engine.EnvironmentControl.dll') { [void][Reflection.Assembly]::LoadFrom("$lib\$f") }
    $fan = New-Object Gigabyte.Engine.EnvironmentControl.CoolingDevice.Fan.SmartGuardianFanControlCoordinateSystemModule
    if (-not $fan.IsSupported) { throw 'GIGABYTE Control Center does not support fan control on this motherboard' }
    $count = $fan.HardwareInfo.FanControlCount

    # The file is there only if the last night could not put the curves back.
    if (-not (Test-Path $beforeFile)) {
        $own = @(Find-CaseFans | ForEach-Object { Get-Curve $_ })
        ConvertTo-Json $own -Depth 5 | Set-Content $beforeFile -Encoding UTF8
    }
    $before = @(Get-Content $beforeFile -Raw | ConvertFrom-Json | ForEach-Object { $_ })
    Write-Sensors 'Before'
    foreach ($b in $before) {     # mode 1 follows the points
        $points = @($NightCurve | ForEach-Object { , @($_[0], [Math]::Round($_[1] * 2.55)) })
        Set-Curve @{ Index = $b.Index; Mode = 1; Delta = $b.Delta; Speed = $b.Speed; Points = $points }
    }
    Write-Log "Case fans: stopped $(($before | ForEach-Object { Get-Title Control $_.Index }) -join ', '), they start when it gets warm"
    [void]$ready.Set()
    $next = (Get-Date).AddSeconds(30)
    while (Test-Path $NightFile) {
        Start-Sleep 1
        if ((Get-Date) -ge $next) { Write-Sensors 'Night'; $next = (Get-Date).AddMinutes(10) }
    }
} catch { Write-Log "Case fans: left alone. $_"; [void]$ready.Set() }
finally {
    try {
        if ($before) {
            foreach ($b in $before) { Set-Curve $b }
            Remove-Item $beforeFile
            Write-Log 'Your curves are back'
        }
    } catch { Write-Log "Your curves are NOT back, restart the PC: $_" }
    finally { if (-not $wasRunning) { Stop-Service $service } }
}
