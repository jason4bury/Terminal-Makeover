@echo off
rem Terminal Makeover - double-click to start it.
rem Each time, this makes (or refreshes) the Terminal Makeover shortcut in this folder and in the Start menu,
rem then starts Terminal Makeover from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Terminal Makeover without a console window.
rem The execution-policy bypass applies to Terminal Makeover's own run only; no Windows settings are changed.
rem If Terminal Makeover doesn't open, run   "Terminal Makeover.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Terminal-Makeover.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-TerminalMakeoverShortcut.ps1" -Launch
if errorlevel 1 pause
