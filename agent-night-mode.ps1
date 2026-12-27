<#
.SYNOPSIS
Keeps a Windows PC quiet, dark and online while AI agents work at night, then puts everything back.
.EXAMPLE
.\agent-night-mode.ps1
.EXAMPLE
.\agent-night-mode.ps1 -Until 07:30
.EXAMPLE
.\agent-night-mode.ps1 -Restore
#>
[CmdletBinding(DefaultParameterSetName = 'Night')]
param(
    [Parameter(ParameterSetName = 'Night')][string]$Until,
    [Parameter(ParameterSetName = 'Night')][string]$Config,
    # Put the settings back after a night that could not do it itself.
    [Parameter(ParameterSetName = 'Restore', Mandatory)][switch]$Restore,
    # Internal: the hidden process that waits for the night to end in any way and restores the settings.
    [Parameter(ParameterSetName = 'Guard', Mandatory)][switch]$Guard
)
$ErrorActionPreference = 'Stop'

$NightPlan = 'a6e47000-0000-4000-8000-00000000a6e4'
$StateDir = Join-Path $env:LOCALAPPDATA 'AgentNightMode'
$StateFile = Join-Path $StateDir 'before-the-night.json'
$RunOnce = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
New-Item -ItemType Directory -Force $StateDir | Out-Null
# Held for the whole night. Windows frees it when the process ends, even if it was killed.
$Mutex = New-Object Threading.Mutex $false, 'Local\AgentNightMode'
$GuardReady = New-Object Threading.EventWaitHandle $false, 'AutoReset', 'Local\AgentNightModeGuard'

function Write-Log($Text) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Text"
    Write-Host $line
    Add-Content (Join-Path $StateDir 'nights.log') $line -Encoding UTF8
}

function Invoke-PowerCfg {
    $out = powercfg @args
    if ($LASTEXITCODE) { throw "powercfg $args failed with exit code $LASTEXITCODE" }
    $out
}

function Enter-Night([int]$Milliseconds) {
    try { $Mutex.WaitOne($Milliseconds) } catch [Threading.AbandonedMutexException] { $true }
}

function Invoke-Own($Command) {
    if (-not $Command) { return }
    # A mistake in it must not stop the night or the way back.
    try { & ([scriptblock]::Create($Command)) | Out-Null } catch { Write-Log "Your command failed: $_" }
}

# Every file in devices knows one kind of hardware: "off" for the night, "on" for the morning.
# It prints what it has done, and nothing if this PC does not have that hardware.
function Invoke-Devices($Kinds, $Action) {
    foreach ($kind in $Kinds) {
        $said = @(foreach ($file in Get-ChildItem (Join-Path $PSScriptRoot "devices\$kind-*.ps1")) {
            try { & $file.FullName $Action } catch { "$($file.BaseName): $_" }
        })
        $said | ForEach-Object { Write-Log $_ }
        if (-not $said -and $Action -eq 'off') { Write-Log "Found no $kind that can be turned off" }
    }
}

# The only way back: after the morning, a key press, an error, a killed process or a reboot.
function Restore-Settings {
    if (-not (Test-Path $StateFile)) { return $false }
    $before = Get-Content $StateFile -Raw | ConvertFrom-Json
    Invoke-PowerCfg /setactive $before.Plan
    if ((Invoke-PowerCfg /list) -match $NightPlan) { Invoke-PowerCfg /delete $NightPlan }
    Invoke-Devices $before.Devices on
    Invoke-Own $before.OnEnd
    Remove-ItemProperty $RunOnce -Name AgentNightMode -ErrorAction SilentlyContinue
    Remove-Item $StateFile
    Write-Log 'Settings are back'
    return $true
}

if ($Guard) {
    $GuardReady.Set() | Out-Null
    Enter-Night -1 | Out-Null
    Restore-Settings | Out-Null
    exit
}

if (-not (Enter-Night 0)) { throw 'Night mode is already on. Press any key or move the mouse to end it.' }

if ($Restore) {
    if (-not (Restore-Settings)) { Write-Host 'Nothing to restore.' }
    exit
}

if (-not $Config) { $Config = Join-Path $PSScriptRoot 'config.psd1' }
$c = Import-PowerShellDataFile $Config
$known = 'Until', 'WaitFor', 'MaxCpu', 'ScreenOff', 'WakeDistance', 'CloseApps', 'CaseFans', 'Lights', 'OnStart', 'OnEnd'
$wrong = @($known | Where-Object { -not $c.ContainsKey($_) }) + @($c.Keys | Where-Object { $_ -notin $known })
if ($wrong) { throw "Missing or unknown in ${Config}: $($wrong -join ', ')" }
if ($c.MaxCpu -isnot [int] -or $c.MaxCpu -lt 10 -or $c.MaxCpu -gt 100) { throw 'MaxCpu must be a number from 10 to 100.' }
if (-not $Until) { $Until = $c.Until }
if ($Until -notmatch '^\d{1,2}:\d{2}(:\d{2})?$') { throw "Until must look like 08:00, not '$Until'." }
$end = [datetime]::Today + [timespan]::Parse($Until)
if ($end -le (Get-Date)) { $end = $end.AddDays(1) }
if ($c.WaitFor -and -not (Get-Process $c.WaitFor -ErrorAction SilentlyContinue)) { throw "None of these is running: $($c.WaitFor -join ', ')" }

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class NightInput {
    [StructLayout(LayoutKind.Sequential)] struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO p);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
    public static uint LastTick() {
        var p = new LASTINPUTINFO(); p.cbSize = (uint)Marshal.SizeOf(p);
        if (!GetLastInputInfo(ref p)) throw new InvalidOperationException("GetLastInputInfo failed");
        return p.dwTime;
    }
    public static POINT Cursor() { POINT p; GetCursorPos(out p); return p; }
    // Any key or mouse button that is down or was pressed since the last call.
    public static bool Pressed() {
        bool any = false;
        for (int key = 1; key < 255; key++) any |= GetAsyncKeyState(key) != 0;
        return any;
    }
    // HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, 2 = off
    public static void ScreenOff() { PostMessage((IntPtr)0xFFFF, 0x0112, (IntPtr)0xF170, (IntPtr)2); }
}
'@

# Returns why the night is over.
function Wait-Morning {
    $tick = [NightInput]::LastTick()
    $origin = [NightInput]::Cursor()
    [NightInput]::Pressed() | Out-Null          # forget the keys that started the night
    $nextCheck = Get-Date
    while ($true) {
        Start-Sleep -Milliseconds 250
        if ((Get-Date) -ge $end) { return 'it is morning' }
        if ([NightInput]::Pressed()) { return 'somebody is at the computer' }
        $now = [NightInput]::Cursor()
        if ($c.WakeDistance -and [Math]::Abs($now.X - $origin.X) + [Math]::Abs($now.Y - $origin.Y) -gt $c.WakeDistance) { return 'somebody is at the computer' }
        if ($c.WaitFor -and (Get-Date) -ge $nextCheck) {
            if (-not (Get-Process $c.WaitFor -ErrorAction SilentlyContinue)) { return 'the agents have finished' }
            $nextCheck = (Get-Date).AddSeconds(5)
        }
        if ($c.ScreenOff -and [NightInput]::LastTick() -ne $tick) {
            # Windows has turned the screen on. Wait for the movement to end before deciding.
            Start-Sleep -Milliseconds 750
            $moved = [NightInput]::Cursor()
            if ($moved.X -ne $now.X -or $moved.Y -ne $now.Y) { continue }
            [NightInput]::ScreenOff()
            $origin = $moved
            $tick = [NightInput]::LastTick()
        }
    }
}

if (Restore-Settings) { Write-Log 'The last night had not put them back, done now' }

# The night plan is a copy of the current one with a few changes. It is deleted in the morning.
$plan = [regex]::Match((Invoke-PowerCfg /getactivescheme), '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}').Value
$devices = @(if ($c.CaseFans) { 'fans' }; if ($c.Lights) { 'lights' })
@{ Plan = $plan; Devices = $devices; OnEnd = $c.OnEnd } | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
if (-not (Test-Path $RunOnce)) { New-Item $RunOnce | Out-Null }   # -Force would wipe what others keep there
Set-ItemProperty $RunOnce -Name AgentNightMode -Value "powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Restore"
Start-Process powershell -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Guard"
if (-not $GuardReady.WaitOne(20000)) { throw 'The process that restores the settings did not start.' }

Invoke-PowerCfg /duplicatescheme $plan $NightPlan | Out-Null
Invoke-PowerCfg /changename $NightPlan 'Agent Night Mode' 'Temporary, deleted when the night ends'
$settings = @(
    @('SUB_SLEEP', 'STANDBYIDLE', 0),                 # never sleep, so the network and the agents stay alive
    @('SUB_SLEEP', 'HIBERNATEIDLE', 0),
    @('SUB_PROCESSOR', 'PERFBOOSTMODE', 0),           # no turbo boost
    @('SUB_PROCESSOR', 'PROCTHROTTLEMIN', 5),
    @('SUB_PROCESSOR', 'PROCTHROTTLEMIN1', 5),        # the settings with 1 are for the fast cores of hybrid CPUs
    @('SUB_PROCESSOR', 'PROCTHROTTLEMAX', $c.MaxCpu),
    @('SUB_PROCESSOR', 'PROCTHROTTLEMAX1', $c.MaxCpu),
    @('SUB_PROCESSOR', 'PERFEPP', 100),               # prefer low clocks: less heat, slower fans
    @('SUB_PROCESSOR', 'PERFEPP1', 100),
    # Wi-Fi without power saving
    @('19cbb8fa-5279-450e-9fac-8a3d5fedd0c1', '12bbebe6-58d6-4636-95bb-3217ef867c1a', 0)
)
foreach ($s in $settings) { Invoke-PowerCfg /setacvalueindex $NightPlan $s[0] $s[1] $s[2] }

Invoke-PowerCfg /setactive $NightPlan
if ($c.CloseApps) { Get-Process $c.CloseApps -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction Continue }
Invoke-Devices $devices off
Invoke-Own $c.OnStart
Write-Log "Night until $($end.ToString('HH:mm')), CPU up to $($c.MaxCpu)%. Any key ends it."
if ($c.ScreenOff) {
    Start-Sleep -Seconds 2                            # let the click or key that started it settle
    [NightInput]::ScreenOff()
    Start-Sleep -Seconds 1
}
Write-Log "Good morning: $(Wait-Morning)"
# The guard takes over from here.
