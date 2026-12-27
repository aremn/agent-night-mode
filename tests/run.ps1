# Runs short real nights on this computer with the screen left on, and checks that everything comes back.
# Do not touch the keyboard and the mouse for a minute: that ends a night.
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path $PSScriptRoot) 'agent-night-mode.ps1'
$night = 'a6e47000-0000-4000-8000-00000000a6e4'
$runOnce = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
$dir = Join-Path $env:TEMP "night-test-$PID"
New-Item -ItemType Directory $dir | Out-Null
$env:LOCALAPPDATA = $dir       # the state and the log of the tests stay apart from the real ones
$state = Join-Path $dir 'AgentNightMode\before-the-night.json'
$failed = 0

function Get-Plan { [regex]::Match((powercfg /getactivescheme), '[0-9a-f-]{36}').Value }
function Get-RunOnce { @((Get-Item $runOnce -ErrorAction SilentlyContinue).Property | Sort-Object) -join ',' }
function Test-Night { [bool]((powercfg /list) -match $night) }
function Get-Setting($Name) { $all = @([regex]::Matches((powercfg /qh $night SUB_PROCESSOR $Name | Out-String), '0x[0-9a-f]{8}')); [Convert]::ToInt32($all[-2].Value, 16) }   # plugged in, then battery
function Wait-Until([scriptblock]$Condition) { for ($i = 0; $i -lt 60; $i++) { if (& $Condition) { return $true }; Start-Sleep -Milliseconds 250 }; $false }
function Assert($What, $Ok) { if ($Ok) { "  ok    $What" } else { "  FAIL  $What"; $script:failed++ } }
function New-Config($Changes) {
    $c = @{ Until = "'23:59'"; WaitFor = '@()'; MaxCpu = 40; ScreenOff = '$false'; WakeDistance = 100000; CloseApps = '@()'; CaseFans = '$false'; Lights = '$false'; OnStart = "''"; OnEnd = "''" }
    foreach ($k in $Changes.Keys) { $c[$k] = $Changes[$k] }
    $path = Join-Path $dir "$([guid]::NewGuid()).psd1"
    "@{`n$(($c.Keys | ForEach-Object { "$_ = $($c[$_])" }) -join "`n")`n}" | Set-Content $path
    $path
}
function Start-Night($Arguments, $script = $script) { Start-Process powershell -WindowStyle Hidden -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$script`" $Arguments" }
function Assert-Back {
    Assert 'the plan and the startup entries are back' (Wait-Until { -not (Test-Path $state) -and (Get-Plan) -eq $plan -and -not (Test-Night) -and (Get-RunOnce) -eq $startup })
}

$plan = Get-Plan
$startup = Get-RunOnce
if ($plan -eq $night) { throw 'Night mode is on, end it first.' }

'The night ends in the morning'
$cfg = New-Config @{ OnStart = "'Set-Content ''$dir\start'' 1'"; OnEnd = "'Set-Content ''$dir\end'' 1'" }
$p = Start-Night "-Config `"$cfg`" -Until $((Get-Date).AddSeconds(14).ToString('HH:mm:ss'))"
Assert 'the night plan is on' (Wait-Until { (Get-Plan) -eq $night -and (Test-Path "$dir\start") })
Assert 'the CPU is limited and turbo is off' ((Get-Setting PROCTHROTTLEMAX) -eq 40 -and (Get-Setting PERFBOOSTMODE) -eq 0)
Assert 'a reboot would restore the settings' ((Get-RunOnce) -match 'AgentNightMode')
$second = Start-Night "-Config `"$cfg`""; $second.Handle | Out-Null; $second.WaitForExit()
Assert 'a second night does not start' ($second.ExitCode -ne 0 -and (Get-Plan) -eq $night)
$p.WaitForExit()
Assert-Back
Assert 'the own command ran at the end' (Test-Path "$dir\end")

'The script is killed'
$p = Start-Night "-Config `"$(New-Config @{})`""
Assert 'the night plan is on' (Wait-Until { (Get-Plan) -eq $night })
Stop-Process $p.Id -Force
Assert-Back

'The agents finish'
$agent = Start-Process ping -ArgumentList '-n 8 127.0.0.1' -WindowStyle Hidden -PassThru
$p = Start-Night "-Config `"$(New-Config @{ WaitFor = "@('ping')" })`""
Assert 'the night plan is on' (Wait-Until { (Get-Plan) -eq $night })
$p.WaitForExit()
Assert-Back

'The computer loses power'
$p = Start-Night "-Config `"$(New-Config @{})`""
Assert 'the night plan is on' (Wait-Until { (Get-Plan) -eq $night })
$guard = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id) and Name='powershell.exe'"
Stop-Process $guard.ProcessId -Force; Stop-Process $p.Id -Force; Start-Sleep 1
Assert 'the night plan is still on' ((Get-Plan) -eq $night)
$command = (Get-ItemProperty $runOnce).AgentNightMode      # what Windows runs at the next sign-in
cmd /c $command
Assert-Back

'Fans and lights'
$copy = Join-Path $dir 'copy'      # the same script with pretend hardware
New-Item -ItemType Directory "$copy\devices" | Out-Null
Copy-Item $script $copy
"param(`$Action) Add-Content '$dir\fans' `$Action; 'pretend fans'" | Set-Content "$copy\devices\fans-a.ps1"
"param(`$Action) Add-Content '$dir\broken' `$Action; throw 'pretend error'" | Set-Content "$copy\devices\fans-b.ps1"
"param(`$Action) if (`$Action -eq 'on') { Set-Content '$dir\lights' 1 }" | Set-Content "$copy\devices\lights-a.ps1"
$p = Start-Night "-Config `"$(New-Config @{ CaseFans = '$true'; Lights = '$true' })`"" "$copy\agent-night-mode.ps1"
Assert 'the fans are off, a broken file does not stop the night' (Wait-Until { (Get-Content "$dir\fans", "$dir\broken" -ErrorAction SilentlyContinue).Count -eq 2 -and (Get-Plan) -eq $night })
Assert 'the log says that no lights were found' (Wait-Until { (Get-Content (Join-Path $dir 'AgentNightMode\nights.log') -Raw) -match 'Found no lights' })
Stop-Process $p.Id -Force
Assert-Back
Assert 'everything was turned on again after the script was killed' ("$(Get-Content "$dir\fans")" -eq 'off on' -and "$(Get-Content "$dir\broken")" -eq 'off on' -and (Test-Path "$dir\lights"))

'A mistake in the settings'
$p = Start-Night "-Config `"$(New-Config @{ MaxCpu = 400 })`""; $p.Handle | Out-Null; $p.WaitForExit()
Assert 'nothing starts' ($p.ExitCode -ne 0 -and (Get-Plan) -eq $plan -and -not (Test-Night) -and -not (Test-Path $state))

Get-Content (Join-Path $dir 'AgentNightMode\nights.log') | ForEach-Object { "  log   $_" }
Remove-Item $dir -Recurse
if ($failed) { "$failed failed"; exit 1 }
'All passed'
