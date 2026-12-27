@{
    # When the night ends, 24-hour clock.
    Until = '08:00'

    # The night can end earlier: when none of these programs is running any more.
    # Names without .exe, for example 'codex', 'node'. Empty: stay until the time above.
    WaitFor = @()

    # The highest CPU speed in percent. Lower is quieter and slower.
    # Agents mostly wait for the network, so 50 is hardly noticeable to them.
    MaxCpu = 50

    # Turn the screen off.
    ScreenOff = $true

    # How far in pixels the mouse has to travel to end the night. A nudged table does not count.
    WakeDistance = 150

    # Programs to close at the start. They are killed, so unsaved work in them is lost,
    # and they are not opened again in the morning.
    CloseApps = @()

    # Your own commands for the start and the end of the night, for example a keyboard light.
    OnStart = ''
    OnEnd   = ''
}
