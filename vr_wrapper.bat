@echo off
setlocal EnableDelayedExpansion
cd /d "%~dp0"

set "EXE_PATH=%~1"
if "%EXE_PATH%"=="" (
    set "EXE_PATH=%~dp0Quickdrive.exe"
) else (
    shift
)

set "ARGS="
set "IS_VR=0"

:parse_loop
if "%~1"=="" goto parse_done
set "TOK=%~1"
if /I "%TOK%"=="vulkan" set "IS_VR=1"
if /I "%TOK%"=="--vr-mod" set "IS_VR=1"
set "ARGS=!ARGS! %1"
shift
goto parse_loop

:parse_done
if not "%IS_VR%"=="1" goto run_flat

rem Check if active OpenXR runtime is SteamVR and prompt only if SteamVR is not running yet
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0mods\wait_steamvr.ps1"
if errorlevel 20 goto run_flat

:run_vr
"%EXE_PATH%"!ARGS! --xr-mode on -- --vr-mod
goto done

:run_flat
"%EXE_PATH%"!ARGS! --xr-mode off -- --novr

:done
endlocal
