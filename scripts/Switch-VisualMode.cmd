@echo off
rem Double-click to switch Visual between native loading and AddinLoader.
rem Usage: Switch-VisualMode.cmd [year ...]   e.g. Switch-VisualMode.cmd 2025   or   2024 2025
rem Without a year it asks for one. Each year is toggled to whichever mode is not active.
rem For -Mode Native, Loader or Status, or for -WhatIf, run Switch-VisualMode.ps1 directly.
setlocal DisableDelayedExpansion
set "SCRIPT=%~dp0Switch-VisualMode.ps1"
set "YEARS=%*"
if not defined YEARS set /p "YEARS=Revit year(s) to switch, e.g. 2025 or 2024 2025: "
if not defined YEARS (
    echo No Revit year given. Nothing was changed.
    pause
    exit /b 1
)

rem Check all input before running anything: only 4-digit years, separated by spaces or commas.
rem Delayed expansion keeps special characters in the input from being run or globbed.
setlocal EnableDelayedExpansion
set "OK=1"
set "REST=x!YEARS!"
for %%D in (0 1 2 3 4 5 6 7 8 9) do set "REST=!REST:%%D=!"
set "REST=!REST:,=!"
set "REST=!REST: =!"
if not "!REST!"=="x" set "OK="
set "COUNT=0"
if defined OK (
    for %%Y in (!YEARS!) do (
        set "TOKEN=%%Y"
        if not "!TOKEN:~4!"=="" set "OK="
        if "!TOKEN:~3!"=="" set "OK="
        set /a COUNT+=1
    )
)
if "!COUNT!"=="0" set "OK="
endlocal & set "OK=%OK%"
if not defined OK (
    echo Enter 4-digit Revit years only, for example 2025 or 2024 2025. Nothing was changed.
    pause
    exit /b 1
)

set "FAILED=0"
for %%Y in (%YEARS%) do (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -RevitVersion %%Y
    if errorlevel 1 set "FAILED=1"
)

echo.
pause
exit /b %FAILED%
