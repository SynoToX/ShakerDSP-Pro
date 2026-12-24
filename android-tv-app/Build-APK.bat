@echo off
cd /d "%~dp0"
echo ==========================================================
echo   Shaker-DSP Android TV APK Builder (v1.2)
echo ==========================================================
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Build-ShakerDSP-APK.ps1"
if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [FEHLER] Build wurde mit Fehlercode %ERRORLEVEL% beendet.
    pause
)
