# Turns off everything that supports the open HID LampArray standard, the one behind Windows Dynamic Lighting:
# many newer keyboards, mice, headsets, motherboards and light strips. No administrator rights.
# In the morning each device gets its own effect back.
# Written from the standard (HID Usage Tables 1.4, page 0x59). Not tried on a real device yet.
param([Parameter(Mandatory)][ValidateSet('find', 'off', 'on')][string]$Action)
$ErrorActionPreference = 'Stop'

$devices = @(Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'HID%'" | Where-Object { $_.HardwareID -match 'UP:0059_U:0001' })
if (-not $devices) { return }
if ($Action -eq 'find') { return $devices.Name }

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class NightLamps {
    [StructLayout(LayoutKind.Sequential)] struct Caps {
        public ushort Usage, UsagePage, InputLength, OutputLength, FeatureLength;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)] public ushort[] Reserved;
        public ushort Nodes, InputButtons, InputValues, InputData, OutputButtons, OutputValues, OutputData, FeatureButtons, FeatureValues, FeatureData;
    }
    [StructLayout(LayoutKind.Sequential)] struct Node {
        public ushort Usage, UsagePage, Parent, Children, NextSibling, FirstChild;
        public uint Type;
        public IntPtr Context;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
    [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_GetPreparsedData(SafeFileHandle device, out IntPtr data);
    [DllImport("hid.dll")] static extern bool HidD_FreePreparsedData(IntPtr data);
    [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_GetFeature(SafeFileHandle device, byte[] report, int length);
    [DllImport("hid.dll", SetLastError = true)] static extern bool HidD_SetFeature(SafeFileHandle device, byte[] report, int length);
    [DllImport("hid.dll")] static extern int HidP_GetCaps(IntPtr data, out Caps caps);
    [DllImport("hid.dll")] static extern int HidP_GetLinkCollectionNodes([Out] Node[] nodes, ref uint length, IntPtr data);
    [DllImport("hid.dll")] static extern int HidP_SetUsageValue(int type, ushort page, ushort link, ushort usage, uint value, IntPtr data, byte[] report, uint length);
    [DllImport("hid.dll")] static extern int HidP_GetUsageValue(int type, ushort page, ushort link, ushort usage, out uint value, IntPtr data, byte[] report, uint length);

    const int Feature = 2, Success = 0x00110000;
    const ushort Page = 0x59, Attributes = 0x02, LampCount = 0x03, RangeUpdate = 0x60, Control = 0x70;

    static void Check(int status) { if (status != Success) throw new InvalidOperationException("HID status 0x" + status.ToString("X8")); }

    // Fills a report from pairs of usage and value. Windows takes its number and layout from the device.
    static byte[] Report(IntPtr data, Node[] nodes, int size, ushort collection, params uint[] pairs) {
        int link = Array.FindIndex(nodes, n => n.UsagePage == Page && n.Usage == collection);
        if (link < 0) throw new InvalidOperationException("the device has no lamp report 0x" + collection.ToString("X2"));
        var report = new byte[size];
        for (int i = 0; i < pairs.Length; i += 2) Check(HidP_SetUsageValue(Feature, Page, (ushort)link, (ushort)pairs[i], pairs[i + 1], data, report, (uint)size));
        return report;
    }

    public static uint Set(string path, bool on) {
        // GENERIC_READ | GENERIC_WRITE, share read + write, OPEN_EXISTING
        using (var device = CreateFile(path, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
            IntPtr data;
            if (device.IsInvalid || !HidD_GetPreparsedData(device, out data)) throw new Win32Exception();
            try {
                Caps caps; Check(HidP_GetCaps(data, out caps));
                var nodes = new Node[caps.Nodes]; uint length = caps.Nodes;
                Check(HidP_GetLinkCollectionNodes(nodes, ref length, data));
                int size = caps.FeatureLength;
                var info = Report(data, nodes, size, Attributes, LampCount, 0);
                if (!HidD_GetFeature(device, info, size)) throw new Win32Exception();
                uint count; Check(HidP_GetUsageValue(Feature, Page, 0, LampCount, out count, data, info, (uint)size));
                if (count == 0) return 0;
                // 0x71 autonomous mode: 1 the device plays its own effect, 0 it waits for the computer
                if (!HidD_SetFeature(device, Report(data, nodes, size, Control, 0x71, on ? 1u : 0u), size)) throw new Win32Exception();
                // 0x61 first lamp, 0x62 last lamp, 0x51-0x54 red, green, blue, intensity, 0x55 flag 1: show it now
                if (!on && !HidD_SetFeature(device, Report(data, nodes, size, RangeUpdate, 0x61, 0, 0x62, count - 1, 0x51, 0, 0x52, 0, 0x53, 0, 0x54, 0, 0x55, 1), size)) throw new Win32Exception();
                return count;
            } finally { HidD_FreePreparsedData(data); }
        }
    }
}
'@

foreach ($d in $devices) {
    $path = '\\?\' + $d.DeviceID.Replace('\', '#') + '#{4d1e55b2-f16f-11cf-88cb-001111000030}'
    try { "Lights: $($d.Name), $([NightLamps]::Set($path, $Action -eq 'on')) lamps $Action" } catch { "Lights: $($d.Name) did not answer. $($_.Exception.InnerException.Message)" }
}
