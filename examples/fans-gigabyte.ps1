# Stops the case fans for the night on Gigabyte motherboards and puts your fan curves back when it ends.
# Uses the fan service of GIGABYTE Control Center, which has to be installed. Tested on X870 EAGLE WIFI7.
# In config.psd1:
#   OnStart = "& 'C:\path\to\examples\fans-gigabyte.ps1'"
# Windows asks for administrator rights every evening, because the service needs them.
#
# The motherboard follows the curves by itself: a fan that is off starts when it gets warm,
# even if this script or Windows hangs.
param(
    # Internal: the elevated process that changes the fans and waits for the night to end.
    [string]$NightFile
)
$ErrorActionPreference = 'Stop'

# Temperature in degrees = fan speed in percent. Eight points, as in GIGABYTE Control Center.
$Case = @(@(0, 0), @(20, 0), @(30, 0), @(40, 0), @(45, 40), @(50, 60), @(55, 80), @(60, 100))
# Fans that are not listed keep their curves. Never stop the CPU fan or a pump.
$Quiet = @{ 'System 1' = $Case; 'System 2' = $Case; 'System 3' = $Case }

$dir = Join-Path $env:LOCALAPPDATA 'AgentNightMode'
$ready = New-Object Threading.EventWaitHandle $false, 'AutoReset', 'Local\AgentNightModeFans'

if (-not $NightFile) {
    $NightFile = Join-Path $dir 'before-the-night.json'
    if (-not (Test-Path $NightFile)) { throw 'Night mode is not on.' }
    Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -NightFile `"$NightFile`""
    if (-not $ready.WaitOne(60000)) { throw "The fans did not change, see fans.log in $dir" }
    return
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
        $own = @(foreach ($i in 0..($count - 1)) { if ($Quiet.ContainsKey((Get-Title Control $i))) { Get-Curve $i } })
        ConvertTo-Json $own -Depth 5 | Set-Content $beforeFile -Encoding UTF8
    }
    $before = Get-Content $beforeFile -Raw | ConvertFrom-Json
    Write-Sensors 'Before'
    foreach ($b in $before) {
        $points = @($Quiet[(Get-Title Control $b.Index)] | ForEach-Object { , @($_[0], [Math]::Round($_[1] * 2.55)) })
        Set-Curve @{ Index = $b.Index; Mode = $b.Mode; Delta = $b.Delta; Speed = $b.Speed; Points = $points }
    }
    [void]$ready.Set()
    Write-Log 'Quiet curves are on'
    $next = (Get-Date).AddSeconds(30)
    while (Test-Path $NightFile) {
        Start-Sleep 1
        if ((Get-Date) -ge $next) { Write-Sensors 'Night'; $next = (Get-Date).AddMinutes(10) }
    }
} catch { Write-Log "Failed: $_" }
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
