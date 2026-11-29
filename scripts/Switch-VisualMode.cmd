@echo off
rem Double-click to switch Visual between native loading and AddinLoader.
rem Usage: Switch-VisualMode.cmd [year ...]   e.g. Switch-VisualMode.cmd 2025   or   2024 2025
rem Without a year it asks for one. Each year is toggled to whichever mode is not active.
rem For -Mode Native, Loader or Status, or for -WhatIf, run Switch-VisualMode.ps1 directly.
setlocal
set "SCRIPT=%~dp0Switch-VisualMode.ps1"
set "YEARS=%*"
if "%~1"=="" set /p "YEARS=Revit year(s) to switch, e.g. 2025 or 2024 2025: "
if not defined YEARS (
    echo No Revit year given. Nothing was changed.
    pause
    exit /b 1
)

set "FAILED=0"
for %%Y in (%YEARS%) do (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -RevitVersion %%~Y
    if errorlevel 1 set "FAILED=1"
)

echo.
pause
exit /b %FAILED%
