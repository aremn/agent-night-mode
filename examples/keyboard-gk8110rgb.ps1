# Turns the light of a GK8110RGB keyboard (Winbond) off for the night and on in the morning.
# In config.psd1:
#   OnStart = "& 'C:\path\to\examples\keyboard-gk8110rgb.ps1' off"
#   OnEnd   = "& 'C:\path\to\examples\keyboard-gk8110rgb.ps1' on"
param([Parameter(Mandatory)][ValidateSet('on', 'off')][string]$Light)
$ErrorActionPreference = 'Stop'

$KeyboardId = 'HID\VID_0416&PID_C345&MI_02\*'
# The keyboard cannot report its current effect, so the one to restore is set here.
# Effects: 0 static, 1 breathing, 2 wave, 3 neon, 5 snake, 6 reactive, 7 aurora, 8 ripple. Brightness and speed: 0-4.
$LightOff = @{ Effect = 0; Brightness = 0; Speed = 2; Rainbow = 0; Color = 0, 0, 0 }
$LightOn  = @{ Effect = 0; Brightness = 4; Speed = 2; Rainbow = 0; Color = 255, 170, 40 }   # RGB, warm yellow

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class NightKeyboard {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WriteFile(SafeFileHandle file, byte[] data, int size, out int written, IntPtr overlapped);
    public static void HidWrite(string path, byte[] report) {
        // GENERIC_WRITE, share read + write, OPEN_EXISTING
        using (var file = CreateFile(path, 0x40000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
            int written;
            if (file.IsInvalid || !WriteFile(file, report, report.Length, out written, IntPtr.Zero))
                throw new System.ComponentModel.Win32Exception();
        }
    }
}
'@

# Command 7 of the protocol described in OpenRGB (WinbondGamingKeyboardController).
function Set-KeyboardLight($Light) {
    $device = Get-PnpDevice -PresentOnly -InstanceId $KeyboardId -ErrorAction SilentlyContinue
    if (-not $device) { throw 'Keyboard is not connected' }
    $path = '\\?\' + $device.InstanceId.Replace('\', '#') + '#{4d1e55b2-f16f-11cf-88cb-001111000030}'
    $report = New-Object byte[] 64
    $report[0] = 1; $report[1] = 7; $report[5] = 14
    $report[6] = $Light.Effect; $report[7] = $Light.Brightness; $report[8] = $Light.Speed
    $report[9], $report[10], $report[11] = $Light.Color
    $report[16] = $Light.Rainbow
    [NightKeyboard]::HidWrite($path, $report)
    "Keyboard light: effect $($Light.Effect), brightness $($Light.Brightness)"
}

Set-KeyboardLight $(if ($Light -eq 'on') { $LightOn } else { $LightOff })
