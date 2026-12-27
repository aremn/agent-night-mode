# The window with the settings. "Turn on" saves them to the config file and starts the night.
param([string]$Config = (Join-Path $PSScriptRoot 'config.psd1'))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -Namespace Night -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);'

$Light = @{ Surface = '#F7F7F7'; Ink = '#202020'; Muted = '#555555'; Field = '#FFFFFF'; Edge = '#858585'; Rule = '#D7D7D7'; Accent = '#005FB8'; OnAccent = '#FFFFFF' }
$Dark = @{ Surface = '#202020'; Ink = '#F5F5F5'; Muted = '#C2C2C2'; Field = '#2D2D2D'; Edge = '#929292'; Rule = '#454545'; Accent = '#76B9F5'; OnAccent = '#101820' }

function Find-Hardware($Kind) {
    foreach ($file in Get-ChildItem (Join-Path $PSScriptRoot "devices\$Kind-*.ps1")) { & $file.FullName find }
}

# Changes only the values, so the comments in the file stay.
function Save-Config($Values) {
    $text = Get-Content $Config -Raw -Encoding UTF8
    foreach ($key in $Values.Keys) {
        $line = [regex]"(?m)^(\s*$key\s*=\s*)(@\([^)]*\)|'[^'\r\n]*'|\`$\w+|\d+)"
        if (-not $line.IsMatch($text)) { throw "Cannot change $key in $Config" }
        $value = $Values[$key]
        $text = $line.Replace($text, [Text.RegularExpressions.MatchEvaluator] { param($m) $m.Groups[1].Value + $value }, 1)
    }
    Set-Content $Config $text -Encoding UTF8 -NoNewline
}

try {
    $c = Import-PowerShellDataFile $Config
    $window = [Windows.Markup.XamlReader]::Parse((Get-Content (Join-Path $PSScriptRoot 'window.xaml') -Raw -Encoding UTF8))
    $ui = @{}
    foreach ($name in 'RestoreTime', 'WakeOnMouse', 'ScreenOff', 'StopCaseFans', 'LightsOff', 'CpuLimit', 'AppNames', 'Hardware', 'Problem', 'TurnOn') { $ui[$name] = $window.FindName($name) }

    $isDark = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize').AppsUseLightTheme -eq 0
    $colors = if ($isDark) { $Dark } else { $Light }
    foreach ($key in $colors.Keys) { $window.Resources[$key] = [Windows.Media.BrushConverter]::new().ConvertFrom($colors[$key]) }
    $window.Add_SourceInitialized({
        $value = [int]$isDark      # 20: a dark title bar
        [Night.Dwm]::DwmSetWindowAttribute([Windows.Interop.WindowInteropHelper]::new($window).Handle, 20, [ref]$value, 4) | Out-Null
    })

    $fans = @(Find-Hardware fans)
    $lights = @(Find-Hardware lights)
    $ui.RestoreTime.Text = $c.Until
    $ui.WakeOnMouse.IsChecked = $c.WakeDistance -gt 0
    $ui.ScreenOff.IsChecked = $c.ScreenOff
    $ui.CpuLimit.Text = $c.MaxCpu
    $ui.AppNames.Text = $c.CloseApps -join ', '
    # What this PC does not have cannot be switched, and its setting stays as it is in the file.
    $ui.StopCaseFans.IsEnabled = [bool]$fans
    $ui.StopCaseFans.IsChecked = $fans -and $c.CaseFans
    $ui.LightsOff.IsEnabled = [bool]$lights
    $ui.LightsOff.IsChecked = $lights -and $c.Lights
    $ui.Hardware.Text = "Case fans: $(if ($fans) { $fans -join ', ' } else { 'none that can be stopped' }). Lights: $(if ($lights) { $lights -join ', ' } else { 'none found' })."
    if ($c.OnStart) { $ui.Hardware.Text += ' Your own command also runs.' }

    $script:start = $false
    $ui.TurnOn.Add_Click({
        $time = $ui.RestoreTime.Text.Trim()
        $cpu = $ui.CpuLimit.Text.Trim()
        if ($time -notmatch '^([01]?\d|2[0-3]):[0-5]\d$') { $ui.Problem.Text = 'The time must look like 08:00.'; $ui.RestoreTime.Focus(); return }
        if ($cpu -notmatch '^\d+$' -or [int]$cpu -lt 10 -or [int]$cpu -gt 100) { $ui.Problem.Text = 'The CPU speed must be from 10 to 100.'; $ui.CpuLimit.Focus(); return }
        $apps = $ui.AppNames.Text -split ',' | ForEach-Object { $_.Trim() -replace '\.exe$' } | Where-Object { $_ } | ForEach-Object { "'$($_ -replace "'", "''")'" }
        $values = @{
            Until = "'$time'"
            MaxCpu = $cpu
            ScreenOff = "`$$($ui.ScreenOff.IsChecked)".ToLower()
            WakeDistance = if (-not $ui.WakeOnMouse.IsChecked) { 0 } elseif ($c.WakeDistance) { $c.WakeDistance } else { 150 }
            CloseApps = "@($($apps -join ', '))"
        }
        if ($fans) { $values.CaseFans = "`$$($ui.StopCaseFans.IsChecked)".ToLower() }
        if ($lights) { $values.Lights = "`$$($ui.LightsOff.IsChecked)".ToLower() }
        try { Save-Config $values } catch { $ui.Problem.Text = "$_"; return }
        $script:start = $true
        $window.Close()
    })
    $window.ShowDialog() | Out-Null
    if ($start) { & (Join-Path $PSScriptRoot 'agent-night-mode.ps1') -Config $Config }
} catch {
    [Windows.MessageBox]::Show("$_", 'Agent Night Mode', 'OK', 'Error') | Out-Null
    exit 1
}
