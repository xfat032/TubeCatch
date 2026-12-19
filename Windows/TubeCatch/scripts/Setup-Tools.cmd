@echo off
setlocal
cd /d "%~dp0"
set "ELECTRON_RUN_AS_NODE=1"
"TubeCatch.exe" "scripts\fetch-windows-tools.js"
if errorlevel 1 (echo Setup failed. & pause & exit /b 1)
echo Setup complete. Open TubeCatch.exe.
pause
