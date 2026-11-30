<#
.SYNOPSIS
    A WinForms button panel that sends CI-V macro commands to a radio via
    OmniRig's COM interface - a lightweight replacement for FLRig's macro
    buttons when you don't need FLRig's full rig-control feature set.

.DESCRIPTION
    Reads a list of CI-V byte sequences from macros.json (see that file for
    the schema) and renders one button per enabled macro. Clicking a button
    opens a fresh OmniRig.OmniRigX COM object, sends the bytes via
    SendCustomCommand as a real [byte[]] (not a built string - see the inline
    comment at the send call for why that distinction matters), and logs the
    result.

    Companion script hamlib_macros.ps1 provides the same UI and the same
    macros.json file, but sends over a TCP connection to Hamlib's rigctld
    instead of through OmniRig - use that one for setups with no OmniRig
    installed. See that script's own header for its one caveat (not every
    rigctld implementation supports raw command passthrough).

.PARAMETER Layout
    "Vertical" (default) stacks buttons in a single column. "Horizontal"
    arranges them into a fixed-width grid, 2 rows deep regardless of how
    many macros are enabled.

.PARAMETER ShowLog
    Show the send/error log box on startup. Hidden by default to save
    space; a "Show Log"/"Hide Log" button in the grid toggles it live
    either way.

.PARAMETER MacrosPath
    Path to the macro definitions file. Defaults to macros.json next to
    this script.

.EXAMPLE
    .\omnirig_macros.ps1 -Layout Horizontal -ShowLog

.NOTES
    Requires OmniRig (https://www.dx4win.com/omnirig/, by VE3NEA/Afreet
    Software) installed and configured with Rig1 pointed at the radio.
#>
param(
    [ValidateSet("Vertical", "Horizontal")]
    [string]$Layout = "Vertical",
    [switch]$ShowLog,
    [string]$MacrosPath = (Join-Path $PSScriptRoot "macros.json")
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---- Macro table: loaded from an external JSON file so macros can be added,
# removed, or edited without touching this script. Shared format with the
# Hamlib version - same file works for both, since the bytes are plain CI-V
# frames, not transport-specific.
if (-not (Test-Path $MacrosPath)) {
    [System.Windows.Forms.MessageBox]::Show("Macro file not found: $MacrosPath", "OmniRig Macros") | Out-Null
    exit 1
}
try {
    $macroDefs = Get-Content -Raw -Path $MacrosPath | ConvertFrom-Json
} catch {
    [System.Windows.Forms.MessageBox]::Show("Couldn't parse $MacrosPath : $($_.Exception.Message)", "OmniRig Macros") | Out-Null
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
# touching this layout math - keeps the "2 rows deep" Horizontal look
# regardless of how many macros are defined.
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
$form.Text = "OmniRig Macros"
$form.Tag = $Layout   # shared layout state, read/written via $form.Tag -
                       # a real .NET property on a shared object reference,
                       # not a PowerShell scope lookup, so it can't go stale
                       # or diverge across separate GetNewClosure() delegates
$form.FormBorderStyle = 'Sizable'
$form.BackColor = [System.Drawing.Color]::FromArgb(30,30,30)
$form.StartPosition = 'Manual'
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea

$initSize = $initialSizes[$Layout]
$form.Width = $initSize.FormW
$form.Height = $initSize.FormH
$form.Location = New-Object System.Drawing.Point(($screen.Width - $initSize.FormW - 10), ($screen.Height - $initSize.FormH - 10))

# Flow panel holds the macro buttons (plus the layout toggle, as one more
# button in the same grid) and wraps them automatically.
# Dock='Fill' so it grows/shrinks with the window itself.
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

# Log box created BEFORE the buttons, so each button's closure captures a
# real, already-existing control reference (not a null snapshotted early).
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

$allButtons = @()   # every button in the grid, macros + the layout toggle -
                     # used so the resize logic sizes all of them uniformly

foreach ($m in $macros) {
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $m.Label
    $btn.Height = $btnHeight
    $btn.Margin = New-Object System.Windows.Forms.Padding(3)
    $btn.BackColor = [System.Drawing.Color]::FromArgb(50,50,50)
    $btn.ForeColor = [System.Drawing.Color]::White

    $bytesCopy = $m.Bytes
    $labelCopy = $m.Label

    # Send logic is inlined here, not a separate function - a separate
    # named function isn't reliably resolvable from inside a .NET event
    # delegate created via GetNewClosure().
    $btn.Add_Click({
        try {
            $omni = New-Object -ComObject OmniRig.OmniRigX
            $rig = $omni.Rig1   # Rig2 if your IC-7300 is configured as the second rig
            Start-Sleep -Milliseconds 100
            # Pass a real [byte[]] - .NET COM interop marshals this as a
            # proper VT_UI1 SAFEARRAY, matching the branch of OmniRig's own
            # code that copies bytes directly with no text/encoding step.
            # (An earlier string-building approach silently corrupted 0x94
            # - the rig's own CI-V address - into 0x3F via a Unicode/ANSI
            # narrowing step inside OmniRig, which is why every macro sent
            # without error but never did anything to the rig.)
            [byte[]]$cmdBytes = $bytesCopy
            $rig.SendCustomCommand($cmdBytes, 0, "")
            $logBox.AppendText("Sent: $labelCopy`r`n")
        } catch {
            $logBox.AppendText("ERROR sending $labelCopy : $($_.Exception.Message)`r`n")
        }
        $logBox.SelectionStart = $logBox.Text.Length
        $logBox.ScrollToCaret()
    }.GetNewClosure())

    $flow.Controls.Add($btn)
    $allButtons += $btn
}

# Layout toggle - just another button in the same grid (the 14th), instead
# of a dedicated bar that ate its own row and could overlap macro buttons.
$toggleBtn = New-Object System.Windows.Forms.Button
$toggleBtn.Text = "Layout: $Layout"
$toggleBtn.Height = $btnHeight
$toggleBtn.Margin = New-Object System.Windows.Forms.Padding(3)
$toggleBtn.BackColor = [System.Drawing.Color]::FromArgb(70,70,90)
$toggleBtn.ForeColor = [System.Drawing.Color]::White
$flow.Controls.Add($toggleBtn)
$allButtons += $toggleBtn

# Log toggle - hidden by default to save space, one click to bring it back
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

# Resizes every button to fill the current window width. Vertical is always
# a single full-width column; Horizontal is fixed at $horizCols columns
# (14 buttons -> exactly 2 rows) and sizes buttons to fill each row exactly,
# so the whole grid stretches as the window is resized.
# Inlined (not a named function) for the same closure-resolution reason as
# the send logic above - this runs from both the resize event and the
# toggle button's click event.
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

    # Force the scroll region to recalculate - AutoScroll's bounds can go
    # stale after manually resizing child controls like this.
    $flow.PerformLayout()
}

$form.Add_Resize({ & $layoutLogic }.GetNewClosure())

$toggleBtn.Add_Click({
    $form.Tag = if ($form.Tag -eq "Horizontal") { "Vertical" } else { "Horizontal" }
    # Resize the window itself to a sensible starting size for the new
    # layout - button widths alone aren't enough; Horizontal needs more
    # width and less height than Vertical, and vice versa. Still freely
    # resizable by hand afterward.
    $sz = $initialSizes[[string]$form.Tag]
    $form.Width = $sz.FormW
    $form.Height = $sz.FormH
    & $layoutLogic
}.GetNewClosure())

# Apply once before showing, and once more after Shown (ClientSize isn't
# always final until the form has actually been laid out and displayed).
& $layoutLogic
$form.Add_Shown({ & $layoutLogic }.GetNewClosure())

[System.Windows.Forms.Application]::Run($form)
