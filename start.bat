@echo off
chcp 65001 >nul
cd /d "%~dp0"
rem Harden state/ ACLs (Windows needs WRITE_DAC; the directory owner normally has it,
rem so no UAC prompt in the usual case). This NEVER blocks startup: if it cannot get
rem permission it prints a copy-pasteable command and exits 0.
rem See docs/guides/SECURITY_BASELINE.md ("secrets at rest").
node scripts\harden-state-acl.mjs --quiet
:loop
rem Redirect stdout/stderr to a FILE instead of the console.
rem Windows console "QuickEdit" (clicking/selecting text in the window) freezes any
rem process that writes to it — that made the bridge stop answering and miss the
rem 22:00 diary while looking "alive". A file handle can never block like that.
node src/bridge.js >> "%~dp0state\bridge-console.log" 2>&1
set code=%errorlevel%
if "%code%"=="2" (
    echo [%date% %time%] bridge already running in another window. Exiting.
    pause
    exit /b 2
)
echo [%date% %time%] bridge exited (code %code%), restarting in 5 seconds...
timeout /t 5 /nobreak >nul
goto loop
