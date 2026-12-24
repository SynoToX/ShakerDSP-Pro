@echo off
cd /d "%~dp0"
echo Starte Shaker-DSP Pro Updater (v1.9.2)...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ShakerDSP-Pro-Backup.ps1"
if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [FEHLER] PowerShell wurde mit Fehlercode %ERRORLEVEL% beendet.
    pause
)
