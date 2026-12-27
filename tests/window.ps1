# Opens the window for a few seconds, fills it in and checks what it saves. No night starts, the real settings stay.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$root = Split-Path $PSScriptRoot
$dir = Join-Path $env:TEMP "window-test-$PID"
New-Item -ItemType Directory "$dir\devices" | Out-Null
Copy-Item "$root\window.ps1", "$root\window.xaml", "$root\config.psd1" $dir
"param(`$Config) Set-Content '$dir\started' `$Config" | Set-Content "$dir\agent-night-mode.ps1"
"param(`$Action) 'pretend board'" | Set-Content "$dir\devices\fans-a.ps1"
"param(`$Action)" | Set-Content "$dir\devices\lights-a.ps1"
$failed = 0
function Assert($What, $Ok) { if ($Ok) { "  ok    $What" } else { "  FAIL  $What"; $script:failed++ } }

$p = Start-Process powershell -WindowStyle Hidden -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$dir\window.ps1`""
$type = [Windows.Automation.AutomationElement]
function New-Condition($Property, $Value) { New-Object Windows.Automation.PropertyCondition $Property, $Value }
$mine = New-Object Windows.Automation.AndCondition (New-Condition $type::ProcessIdProperty $p.Id), (New-Condition $type::NameProperty 'Agent Night Mode')
for ($i = 0; $i -lt 80 -and -not $window; $i++) { Start-Sleep -Milliseconds 250; $window = $type::RootElement.FindFirst('Children', $mine) }
function Get-Element($Id) { $window.FindFirst('Descendants', (New-Condition $type::AutomationIdProperty $Id)) }
function Set-Text($Id, $Text) { (Get-Element $Id).GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($Text) }
function Switch-Box($Id) { (Get-Element $Id).GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern).Toggle() }
function Start-Night { (Get-Element TurnOn).GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); Start-Sleep -Milliseconds 500 }

'The window'
Assert 'it shows the hardware' ((Get-Element Hardware).Current.Name -eq 'Case fans: pretend board. Lights: none found.')
Assert 'lights that were not found cannot be switched' (-not (Get-Element LightsOff).Current.IsEnabled -and (Get-Element StopCaseFans).Current.IsEnabled)
Set-Text RestoreTime '25:00'; Start-Night
Assert 'a wrong time does not start the night' ((Get-Element Problem).Current.Name -match 'time' -and -not (Test-Path "$dir\started"))
Set-Text RestoreTime '7:15'; Set-Text CpuLimit '400'; Start-Night
Assert 'a wrong CPU speed does not start the night' ((Get-Element Problem).Current.Name -match 'CPU' -and -not (Test-Path "$dir\started"))
Set-Text CpuLimit '60'; Set-Text AppNames "Discord.exe, O'Brien,"
Switch-Box WakeOnMouse; Switch-Box StopCaseFans; Start-Night
if (-not $p.WaitForExit(10000)) { Stop-Process $p.Id }
Assert 'the night starts with this file' ((Get-Content "$dir\started") -eq "$dir\config.psd1")
$c = Import-PowerShellDataFile "$dir\config.psd1"
Assert 'the settings are saved' ($c.Until -eq '7:15' -and $c.MaxCpu -eq 60 -and $c.WakeDistance -eq 0 -and -not $c.CaseFans -and ($c.CloseApps -join '|') -eq "Discord|O'Brien")
$changed = @(Compare-Object (Get-Content "$root\config.psd1") (Get-Content "$dir\config.psd1") | Where-Object SideIndicator -eq '=>').Count
Assert 'the rest of the file is the same' ($changed -eq 5 -and $c.Lights)

Remove-Item $dir -Recurse
if ($failed) { "$failed failed"; exit 1 }
'All passed'
