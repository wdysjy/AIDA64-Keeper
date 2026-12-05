# panel-keeper.config.psd1
#
# Settings for panel-keeper.ps1. Delete or rename this file to fall back to the built-in
# defaults. Command line parameters always win over this file.
#
# Easiest way to fill this in: run learn.cmd, drag the window where you want it, press
# Enter. It rewrites this file with the right monitor, anchor and offset.
#
# After any manual edit, restart the task:
#   Stop-ScheduledTask 'AIDA64 Panel Keeper'; Start-ScheduledTask 'AIDA64 Panel Keeper'

@{
    # Which monitor to pin to.
    #   '3840x1100'      -> first monitor with that size (recommended: survives KVM switches)
    #   ''               -> the primary monitor
    # Ignored when TargetDevice is set.
    TargetResolution = '3840x1100'

    # Pin by device name instead of size, e.g. '\\.\DISPLAY6' or 'DISPLAY6'.
    # More precise, but device names can change after display switches. Leave empty normally.
    TargetDevice     = ''

    # Where the window sits inside that monitor:
    #   TopLeft, TopCenter, TopRight, CenterLeft, Center, CenterRight,
    #   BottomLeft, BottomCenter, BottomRight
    # Use Center (for example) when the panel is smaller than the screen.
    Anchor           = 'TopLeft'

    # Extra pixels added after the anchor. Negative values are allowed.
    # Example: Anchor='Center', OffsetX=0, OffsetY=-40 nudges it 40px up from center.
    OffsetX          = 0
    OffsetY          = 0

    # Process that owns the window, without ".exe".
    ProcessName      = 'aida64'

    # Case-insensitive substring of the window title.
    WindowTitle      = 'SensorPanel'

    # Poll interval in seconds. 2 is responsive and cheap; 5 is fine if you never need
    # the window back within a couple of seconds.
    IntervalSeconds  = 2

    # Write a status line at least this often so the log shows the keeper is alive.
    HeartbeatSeconds = 300

    # Rotate the log at this size (keeps a single .1 file). 512 KB is weeks of heartbeats;
    # rotation keeps the folder bounded no matter how long it runs.
    MaxLogKB         = 512

    # Consecutive mismatching polls required before the window is moved. Prevents jitter
    # while Windows is still re-enumerating displays.
    SettleTicks      = 2

    # Also un-hide the window if it is not visible.
    ShowIfHidden     = $false
}
