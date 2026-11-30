@echo off
REM Launches the Hamlib/rigctld macro panel without a visible PowerShell
REM console or an execution-policy prompt - meant to be double-clicked, or
REM pointed to from another program's "run on startup" setting.
REM
REM -ExecutionPolicy Bypass applies only to this one process; it does not
REM change the machine-wide policy.
REM %~dp0 resolves to this .bat file's own folder, so it finds
REM hamlib_macros.ps1 correctly regardless of where the pair is copied to,
REM or what directory it's launched from.
REM %* passes through any arguments given to this .bat file (e.g.
REM "run_hamlib_macros.bat -RigctldPort 4533 -ShowLog") to the script.
powershell -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0hamlib_macros.ps1" %*
