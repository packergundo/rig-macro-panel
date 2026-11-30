<#
.SYNOPSIS
    A WinForms button panel that sends CI-V macro commands to a radio over
    a Hamlib rigctld TCP connection - for operators who don't run OmniRig.

.DESCRIPTION
    Same UI and the same macros.json file as the companion omnirig_macros.ps1
    script, but the transport is different: each click opens a fresh TCP
    connection to a rigctld instance and sends the bytes using Hamlib's
    documented raw-command ('w') syntax, instead of going through OmniRig's
    COM interface.

    CAVEAT: not every program that calls itself a "rigctld" actually
    implements the full Hamlib command set. wfview's built-in rigctld, for
    example, supports the common get/set verbs (frequency, mode, PTT) but
    does NOT support the raw 'w' command this script depends on - it accepts
    the command with no error and silently does nothing. This script has
    only been confirmed working against a genuine standalone Hamlib rigctld
    instance. If buttons log "Sent: X" but the rig doesn't respond, check
    this first with a manual test (e.g. `nc <host> <port>` and send the raw
    command by hand) before assuming the script is at fault.

.PARAMETER Layout
    "Vertical" (default) stacks buttons in a single column. "Horizontal"
    arranges them into a fixed-width grid, 2 rows deep regardless of how
    many macros are enabled.

.PARAMETER ShowLog
    Show the send/error log box on startup. Hidden by default to save
    space; a "Show Log"/"Hide Log" button in the grid toggles it live
    either way.

.PARAMETER RigctldHost
    Hostname/IP of the rigctld instance. Defaults to the local machine.

.PARAMETER RigctldPort
    TCP port rigctld is listening on. Defaults to 4532, Hamlib's standard.

.PARAMETER MacrosPath
    Path to the macro definitions file. Defaults to macros.json next to
    this script.

.EXAMPLE
    .\hamlib_macros.ps1 -RigctldHost 127.0.0.1 -RigctldPort 4532 -ShowLog

.NOTES
    Requires a real Hamlib rigctld instance reachable at the given host/port
    - see the CAVEAT above regarding wfview's own rigctld implementation.
#>
param(
    [ValidateSet("Vertical", "Horizontal")]
    [string]$Layout = "Vertical",
    [switch]$ShowLog,
    [string]$RigctldHost = "127.0.0.1",
    [int]$RigctldPort = 4532,   # Hamlib's standard rigctld TCP port
    [string]$MacrosPath = (Join-Path $PSScriptRoot "macros.json")
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---- Macro table: loaded from an external JSON file so macros can be added,
# removed, or edited without touching this script. Shared format with the
# OmniRig version - same file works for both, since the bytes are plain CI-V
# frames, not transport-specific.
if (-not (Test-Path $MacrosPath)) {
    [System.Windows.Forms.MessageBox]::Show("Macro file not found: $MacrosPath", "Hamlib Macros") | Out-Null
    exit 1
}
try {
    $macroDefs = Get-Content -Raw -Path $MacrosPath | ConvertFrom-Json
} catch {
    [System.Windows.Forms.MessageBox]::Show("Couldn't parse $MacrosPath : $($_.Exception.Message)", "Hamlib Macros") | Out-Null
    exit 1
}
$macros = @()
foreach ($md in $macroDefs) {
    # "Enabled": false (or absent -> treated as enabled) hides a macro from
    # the grid without deleting its definition - lets you trim the button
    # set down to just what a given op mode needs.
    if (($md.PSObject.Properties.Name -contains 'Enabled') -and ($md.Enabled -eq $false)) { continue }
    $bytes = [byte[]]($md.Bytes -split '\s+' | Where-Object { $_ -ne '' } | ForEach-Object { [Convert]::ToByte($_, 16) })
    $macros += @{ Label = $md.Label; Bytes = $bytes }
}

$btnHeight = 28
$btnMargin = 6        # 3px each side
$minBtnWidth = 90     # narrowest a button is allowed to shrink to in Horizontal

# Total grid buttons = macros + layout toggle + log toggle. Column count is
# derived from that, not hardcoded, so editing macros.json never requires
# touching this layout math.
$totalButtons = $macros.Count + 2
$horizCols = [Math]::Ceiling($totalButtons / 2)

$horizFormW = ($horizCols * ($minBtnWidth + $btnMargin)) + 40
$vertFormH = [Math]::Min(800, ($totalButtons * ($btnHeight + 6)) + 40)

$initialSizes = @{
    Horizontal = @{ FormW = $horizFormW; FormH = 260 }
    Vertical   = @{ FormW = 220; FormH = $vertFormH }
}

# ---- Form setup ----
$form = New-Object System.Windows.Forms.Form
$form.Text = "Hamlib Macros (rigctld @ $($RigctldHost):$RigctldPort)"
$form.Tag = $Layout   # shared layout state via a real .NET property, not a
                       # PowerShell scope lookup - safe across separate
                       # GetNewClosure() delegates
$form.FormBorderStyle = 'Sizable'
$form.BackColor = [System.Drawing.Color]::FromArgb(30,30,30)
$form.StartPosition = 'Manual'
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea

$initSize = $initialSizes[$Layout]
$form.Width = $initSize.FormW
$form.Height = $initSize.FormH
$form.Location = New-Object System.Drawing.Point(($screen.Width - $initSize.FormW - 10), ($screen.Height - $initSize.FormH - 10))

$flow = New-Object System.Windows.Forms.FlowLayoutPanel
$flow.WrapContents = $true
$flow.AutoScroll = $true
$flow.HorizontalScroll.Enabled = $true
$flow.HorizontalScroll.Visible = $true
$flow.VerticalScroll.Enabled = $true
$flow.VerticalScroll.Visible = $true
$flow.Dock = 'Fill'
$flow.BackColor = $form.BackColor
$form.Controls.Add($flow)

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Multiline = $true
$logBox.ScrollBars = 'Vertical'
$logBox.ReadOnly = $true
$logBox.Dock = 'Bottom'
$logBox.Height = 80
$logBox.BackColor = [System.Drawing.Color]::FromArgb(17,17,17)
$logBox.ForeColor = [System.Drawing.Color]::FromArgb(150,200,150)
$logBox.Visible = $ShowLog.IsPresent   # hidden by default - a hidden Dock='Bottom'
                                         # control takes no layout space
$form.Controls.Add($logBox)

$allButtons = @()

foreach ($m in $macros) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $m.Label
    $btn.Height = $btnHeight
    $btn.Margin = New-Object System.Windows.Forms.Padding(3)
    $btn.BackColor = [System.Drawing.Color]::FromArgb(50,50,50)
    $btn.ForeColor = [System.Drawing.Color]::White

    $bytesCopy = $m.Bytes
    $labelCopy = $m.Label

    # Send logic inlined directly in the closure - a separate named function
    # isn't reliably resolvable from inside a GetNewClosure() delegate.
    $btn.Add_Click({
        $client = $null
        try {
            # Build rigctld's raw-command ('w') syntax: each byte written as
            # \0xNN with no separators, one line terminated by a newline.
            # This is Hamlib's own documented escape format for binary
            # protocols like CI-V - not something invented here.
            $hexEscaped = ($bytesCopy | ForEach-Object { "\0x{0:X2}" -f $_ }) -join ''
            $cmdLine = "w $hexEscaped`n"

            # Fresh connection per button press, same reasoning as the
            # OmniRig version re-acquiring a fresh COM object each click:
            # avoids any stale/dropped-connection state biting a long-running
            # GUI session.
            $client = New-Object System.Net.Sockets.TcpClient
            $client.Connect($RigctldHost, $RigctldPort)
            $stream = $client.GetStream()
            $stream.ReadTimeout = 500

            $outBytes = [System.Text.Encoding]::ASCII.GetBytes($cmdLine)
            $stream.Write($outBytes, 0, $outBytes.Length)
            $stream.Flush()

            $reply = ""
            try {
                $buf = New-Object byte[] 256
                $n = $stream.Read($buf, 0, $buf.Length)
                if ($n -gt 0) {
                    $reply = " -> " + [System.Text.Encoding]::ASCII.GetString($buf, 0, $n).Trim()
                }
            } catch [System.IO.IOException] {
                # Read timeout with nothing more to say - rigctld doesn't
                # always send a reply for a raw 'w' command. Not an error.
            }

            $logBox.AppendText("Sent: $labelCopy$reply`r`n")
        } catch {
            $logBox.AppendText("ERROR sending $labelCopy : $($_.Exception.Message)`r`n")
        } finally {
            if ($client) { $client.Close() }
        }
        $logBox.SelectionStart = $logBox.Text.Length
        $logBox.ScrollToCaret()
    }.GetNewClosure())

    $flow.Controls.Add($btn)
    $allButtons += $btn
}

# Layout toggle - one more button in the same grid.
$toggleBtn = New-Object System.Windows.Forms.Button
$toggleBtn.Text = "Layout: $Layout"
$toggleBtn.Height = $btnHeight
$toggleBtn.Margin = New-Object System.Windows.Forms.Padding(3)
$toggleBtn.BackColor = [System.Drawing.Color]::FromArgb(70,70,90)
$toggleBtn.ForeColor = [System.Drawing.Color]::White
$flow.Controls.Add($toggleBtn)
$allButtons += $toggleBtn

# Log toggle - hidden by default to save space, one click to bring it back.
$logToggleBtn = New-Object System.Windows.Forms.Button
$logToggleBtn.Text = if ($ShowLog.IsPresent) { "Hide Log" } else { "Show Log" }
$logToggleBtn.Height = $btnHeight
$logToggleBtn.Margin = New-Object System.Windows.Forms.Padding(3)
$logToggleBtn.BackColor = [System.Drawing.Color]::FromArgb(70,70,90)
$logToggleBtn.ForeColor = [System.Drawing.Color]::White
$logToggleBtn.Add_Click({
    $logBox.Visible = -not $logBox.Visible
    $logToggleBtn.Text = if ($logBox.Visible) { "Hide Log" } else { "Show Log" }
}.GetNewClosure())
$flow.Controls.Add($logToggleBtn)
$allButtons += $logToggleBtn

$layoutLogic = {
    $flow.FlowDirection = if ($form.Tag -eq 'Horizontal') { 'LeftToRight' } else { 'TopDown' }

    $availWidth = $flow.ClientSize.Width
    if ($availWidth -lt 50) { $availWidth = 50 }

    if ($form.Tag -eq 'Vertical') {
        $cols = 1
    } else {
        $cols = $horizCols
    }

    $perBtnWidth = [Math]::Floor($availWidth / $cols) - $btnMargin
    if ($perBtnWidth -lt $minBtnWidth) { $perBtnWidth = $minBtnWidth }

    foreach ($b in $allButtons) { $b.Width = $perBtnWidth }

    $toggleBtn.Text = "Layout: $($form.Tag)"

    $flow.PerformLayout()
}

$form.Add_Resize({ & $layoutLogic }.GetNewClosure())

$toggleBtn.Add_Click({
    $form.Tag = if ($form.Tag -eq "Horizontal") { "Vertical" } else { "Horizontal" }
    $sz = $initialSizes[[string]$form.Tag]
    $form.Width = $sz.FormW
    $form.Height = $sz.FormH
    & $layoutLogic
}.GetNewClosure())

& $layoutLogic
$form.Add_Shown({ & $layoutLogic }.GetNewClosure())

[System.Windows.Forms.Application]::Run($form)
