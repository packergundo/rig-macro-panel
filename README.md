# Rig Macro Panel

A small WinForms button panel for sending CAT macro commands (power
levels, mode switches, Tune, etc.) to a transceiver, built as a
lightweight replacement for FLRig's macro-button feature when you don't
need FLRig's full rig-control surface. Nothing about the panel, the
config schema, or either transport is Icom- or CI-V-specific - it sends
whatever raw command bytes you put in `macros.json`, so it works with any
rig your transport (OmniRig or Hamlib) can reach and that accepts a raw
CAT command passthrough. The macro set shipped in this repo's
`macros.json` happens to be CI-V commands for an Icom IC-7300, since
that's the rig it was built against - see **Adapting to a different
rig** below for retargeting it.

Two interchangeable front ends, same UI and the same macro list:

| Script | Transport | Use when... |
|---|---|---|
| `omnirig_macros.ps1` | [OmniRig](https://www.dx4win.com/omnirig/) COM interface | OmniRig is already part of your setup |
| `hamlib_macros.ps1` | Hamlib `rigctld`, over TCP | No OmniRig - Hamlib/rigctld is your rig-control layer |

## Requirements

- Windows with PowerShell and .NET WinForms (present by default on any
  currently supported Windows version).
- **omnirig_macros.ps1**: OmniRig installed and configured, with `Rig1`
  pointed at the radio.
- **hamlib_macros.ps1**: A real Hamlib `rigctld` instance reachable over
  TCP. **Not every program that exposes a `rigctld`-compatible port
  actually implements the full protocol** - see Known Limitations below.

## Usage

```
.\omnirig_macros.ps1 [-Layout Vertical|Horizontal] [-ShowLog] [-MacrosPath <path>]
.\hamlib_macros.ps1  [-Layout Vertical|Horizontal] [-ShowLog] [-RigctldHost <host>] [-RigctldPort <port>] [-MacrosPath <path>]
```

`run_omnirig_macros.bat` / `run_hamlib_macros.bat` launch the matching
script hidden (no console window, no execution-policy prompt) - point a
startup-program setting (e.g. Log4OM) at one of these rather than the
`.ps1` directly. Both pass through any arguments given to them.

Full parameter documentation is in each script's own comment-based help
header (`Get-Help .\omnirig_macros.ps1 -Full`).

## macros.json

Both scripts read their button list from `macros.json` (default: same
folder as the script, override with `-MacrosPath`). One shared file works
for both, since `Bytes` is just a raw hex string handed straight to
whichever transport you're running - not specific to either one, and not
specific to CI-V. The example below is a CI-V frame (what this repo's
own macro set uses, built for an IC-7300); a different rig's command
bytes go in exactly the same way.

```json
{ "Label": "Tune", "Bytes": "FE FE 94 E0 1C 01 02 FD", "Enabled": true }
```

- `Label` - button text.
- `Bytes` - the full raw command as a space-separated hex string, exactly
  as your rig's CAT reference documents it (for CI-V, that's the frame
  including the `FE FE` start and `FD` end bytes, as shown above).
- `Enabled` - `false` hides the macro from the grid without deleting the
  entry. Omit the field (or set `true`) to show it. This is how you trim
  the panel down to just what a given operating mode needs without losing
  the rest of the set.

Window size and the Horizontal layout's column count are both derived
from how many macros are currently enabled, so editing this file never
requires touching either script.

## Adapting to a different rig

Both scripts and the config schema are protocol-agnostic - they split a
hex string on whitespace, convert it to bytes, and hand it to OmniRig or
rigctld's raw-command passthrough unchanged. Nothing reads or interprets
the bytes, so any rig/transport combination that accepts a raw command
write works here, CI-V or otherwise (Kenwood/Yaesu CAT framing, for
example, looks nothing like CI-V and that's fine - the scripts never
parse the frame).

To retarget the shipped macro set to a different rig:

- Pull the equivalent commands from that rig's own CAT/CI-V command
  reference and replace the `Bytes` values in `macros.json`.
- For CI-V rigs specifically, the address byte (`94` throughout this
  repo's macros, right after the two `FE FE` start bytes) is the
  IC-7300's own address - change that one byte in every entry to target
  a different Icom rig.
- Confirm your transport actually supports raw passthrough before
  assuming a macro will work - see Known Limitations below for the one
  documented exception (wfview's `rigctld`).

## Known Limitations

- **wfview's built-in `rigctld` does not support `hamlib_macros.ps1`.**
  It implements the common get/set commands (frequency, mode, PTT) but
  not Hamlib's raw-command (`w`) passthrough that this script depends on
  - it accepts the command with no error and silently does nothing.
  Confirmed working only against a genuine standalone Hamlib `rigctld`
  instance. If a button logs "Sent: X" with no effect on the rig, test
  the `rigctld` endpoint manually (e.g. `nc <host> <port>`, send the raw
  `w ...` command by hand) before suspecting the script.

## Design notes

- Each button's send logic is written inline in its own `Add_Click`
  handler rather than calling a shared named function - a named
  PowerShell function isn't reliably resolvable from inside a
  `.GetNewClosure()`-wrapped event delegate, which was the source of an
  early `"Send-Rig" is not recognized` failure during development.
- `omnirig_macros.ps1` passes a real `[byte[]]` to `SendCustomCommand`,
  not a built string. Building the command as a string and converting it
  via `[char]` previously corrupted the CI-V address byte (`0x94`) into
  `0x3F` through a Windows-1252 Unicode-to-ANSI narrowing step inside
  OmniRig - every macro "succeeded" with no COM error but had no effect
  on the rig. Passing a genuine byte array sidesteps the encoding step
  entirely.
- A fresh COM object / TCP connection is opened on every button click
  rather than held open for the script's lifetime, to avoid relying on a
  long-lived connection that could silently go stale.

## License

MIT - see [LICENSE](LICENSE).
