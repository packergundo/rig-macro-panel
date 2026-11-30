@echo off
REM Launches the OmniRig macro panel without a visible PowerShell console or
REM an execution-policy prompt - meant to be double-clicked, or pointed to
REM from another program's "run on startup" setting (e.g. Log4OM).
REM
REM -ExecutionPolicy Bypass applies only to this one process; it does not
REM change the machine-wide policy.
REM %~dp0 resolves to this .bat file's own folder, so it finds
REM omnirig_macros.ps1 correctly regardless of where the pair is copied to,
REM or what directory it's launched from.
REM %* passes through any arguments given to this .bat file (e.g.
REM "run_omnirig_macros.bat -Layout Horizontal -ShowLog") to the script.
powershell -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0omnirig_macros.ps1" %*
