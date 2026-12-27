# Agent Night Mode

Leave your AI agents working overnight on a Windows PC that is dark and quiet. In the morning everything goes back to how it was.

- **The screen turns off** and stays off if somebody bumps the table.
- **The processor runs slower and cooler**, so the fans have less to do.
- **The case fans stop and the lights go out**, on the hardware it knows.
- **The PC does not sleep**, so the network and the agents stay alive.
- **It always puts your settings back**: in the morning, when you press a key, when the agents finish, after a crash and after a reboot.

No installation, only PowerShell scripts for Windows 10 and 11. Administrator rights are needed only to stop the fans.

If you only need the PC to stay awake, [PowerToys Awake](https://learn.microsoft.com/windows/powertoys/awake) does that.

## Start

Download the folder and double-click `Start night.cmd`. To end the night, press any key or move the mouse.

From a terminal:

```powershell
.\agent-night-mode.ps1               # until the time in config.psd1
.\agent-night-mode.ps1 -Until 07:30
.\agent-night-mode.ps1 -Restore      # put the settings back by hand
```

If Windows does not let you run scripts, start it with `powershell -ExecutionPolicy Bypass -File agent-night-mode.ps1`.

## Settings

All of them are in [`config.psd1`](config.psd1).

| Setting | Default | What it does |
| --- | --- | --- |
| `Until` | `08:00` | When the night ends |
| `WaitFor` | none | End earlier, when none of these programs is running any more: `@('codex', 'node')` |
| `MaxCpu` | `50` | The highest processor speed in percent. Lower is quieter |
| `ScreenOff` | `$true` | Turn the screen off |
| `WakeDistance` | `150` | How far in pixels the mouse has to move to end the night |
| `CloseApps` | none | Programs to close at the start. They are killed, so save your work first |
| `CaseFans` | `$true` | Stop the case fans, if that is safe on this motherboard |
| `Lights` | `$true` | Turn off every light it can find |
| `OnStart`, `OnEnd` | none | Your own commands, for example [a keyboard light](examples/keyboard-gk8110rgb.ps1) |

To keep several sets of settings, copy the file and pass it with `-Config`.

## How it puts everything back

```mermaid
flowchart LR
    S[Start] --> C[Copy the current power plan<br/>and change the copy]
    C --> N[Night]
    N -->|morning, a key, agents done,<br/>error, killed process| G[Hidden guard process]
    N -->|power cut, reboot| R[Next sign-in]
    G --> B[Your plan is back,<br/>the copy is deleted]
    R --> B
```

Your own power plan is never edited. The night runs on a temporary copy of it. A second process starts before anything changes and waits for the first one to end in any way. If both are gone, a one-time startup entry does the same at the next sign-in.

`%LOCALAPPDATA%\AgentNightMode\nights.log` shows when each night began and why it ended.

## Fans and lights

At the start of the night the script looks for fans and lights by itself. What it found, and what it left alone and why, is in `nights.log`.

| Hardware | State |
| --- | --- |
| Case fans on Gigabyte motherboards with GIGABYTE Control Center | Works on one board, X870 EAGLE WIFI7, for a whole night. The checks that decide when to leave the fans alone are newer and so far tested only on a simulated board |
| Lights with the open HID LampArray standard, the one behind Windows Dynamic Lighting | Written from the standard, **not tried on a real device yet** |
| GK8110RGB keyboard | Works, but has to be [turned on by hand](examples/keyboard-gk8110rgb.ps1): it cannot report the light it had before |
| Case fans on ASUS, MSI, ASRock and other motherboards | Not yet. Set a quiet fan curve in the BIOS once |
| Lights that only work with their maker's program: Corsair iCUE, Razer Synapse, ASUS Aura, RGB Fusion | Not yet |
| Graphics card fans | Not touched. Most cards stop them by themselves when they are cool |

**A stopped fan must be able to start again.** The script does not hold a fan at zero. It gives the motherboard a curve that is zero up to 40 °C in the case and rises to 100% at 60 °C. The motherboard follows it even if Windows hangs. Your own curves come back when the night ends.

It leaves all fans alone if something looks unusual: nothing spins on the CPU header, a fan is so fast that it may be a pump, or a fan does not follow the temperature of the case. The CPU fan is never changed. **With water cooling set `CaseFans = $false`**: a slow pump on a case fan header cannot be told from a fan.

## Add your hardware

One file in [`devices`](devices) is one kind of hardware. Its name starts with `fans-` or `lights-`, and the script runs it with one word:

- `off` when the night starts. Print one line about what you turned off. Print nothing if the PC does not have this hardware.
- `on` when the night ends, also after a crash. Put back what was there before.

Nothing else has to be registered. For fans there is one more rule: they must start by themselves when it gets warm, without your script.

Most wanted:

- somebody with a Dynamic Lighting device to try `lights-lamparray.ps1`
- lights through [OpenRGB](https://openrgb.org), which knows most brands
- fan curves on ASUS and MSI motherboards
- a check on a laptop

## Good to know

- A laptop has to be plugged in and open. On battery Windows uses its own settings and may sleep.
- Windows Update can restart the PC at night and stop your agents. Pause updates or set active hours.
- The PC stays unlocked. Whoever presses a key sees your desktop.
- Tested on one desktop with Windows 11. Laptops with Modern Standby are not tested.

## Test

```powershell
powershell -ExecutionPolicy Bypass -File tests\run.ps1
```

Runs six short real nights with the screen on: a morning, a killed script, finished agents, a power cut, fans and lights, and a mistake in the settings. Your real fans and lights are not touched. Do not touch the keyboard for half a minute.
