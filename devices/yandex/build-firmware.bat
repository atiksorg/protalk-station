@echo off
setlocal
chcp 65001 >nul

set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%build-firmware.ps1"

if not exist "%PS_SCRIPT%" (
    echo [ERROR] build-firmware.ps1 not found in "%SCRIPT_DIR%".
    pause
    exit /b 1
)

where pwsh.exe >nul 2>nul
if %ERRORLEVEL% EQU 0 (
    set "PS_EXE=pwsh.exe"
) else (
    set "PS_EXE=powershell.exe"
)

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %*
set "EXIT_CODE=%ERRORLEVEL%"

echo.
if %EXIT_CODE% NEQ 0 (
    echo [ERROR] Build failed with exit code %EXIT_CODE%.
)

set "PAUSE_ON_EXIT=1"
for %%A in (%*) do (
    if /i "%%~A"=="-NonInteractive" set "PAUSE_ON_EXIT=0"
    if /i "%%~A"=="--non-interactive" set "PAUSE_ON_EXIT=0"
)
if "%PAUSE_ON_EXIT%"=="1" (
    pause
)

exit /b %EXIT_CODE%
