@echo off
cd /d "%~dp0"

if exist "override.cfg" (
    ren "override.cfg" "override.cfg.disabled"
    echo [Quickdrive VR MOD] Status: DISABLED (Vanilla mode).
) else if exist "override.cfg.disabled" (
    ren "override.cfg.disabled" "override.cfg"
    echo [Quickdrive VR MOD] Status: ENABLED.
) else (
    echo [Quickdrive VR MOD] Error: override.cfg not found in this folder.
)

echo.
pause
