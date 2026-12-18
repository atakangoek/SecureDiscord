@echo off
rem Double-click launcher for running SecureDiscord from source (no compile).
rem Elevates (UAC) and opens the GUI. %~dp0 ends in a backslash, so it is kept
rem INSIDE the single-quoted PowerShell string, never at the end of a quote.
set "HERE=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'powershell' -Verb RunAs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + [char]34 + '%HERE%SecureDiscord-GUI.ps1' + [char]34)"
