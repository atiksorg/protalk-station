<#
.SYNOPSIS
    Interactive Windows 11 builder for Yandex Station firmware packages (station-armv7.zip / station-arm64.zip).

.DESCRIPTION
    Asks which Yandex Station model / architecture you want to build for, checks and
    auto-installs required cross-compilation tools (Node.js 22+, Rust + ARM targets,
    Zig, CMake, Ninja, Python 3, LLVM for armv7), builds the web panel UI, invokes
    build.ps1, and outputs ready-to-flash station-*.zip archives in devices\yandex\build\release\.

.EXAMPLE
    .\build-firmware.ps1
    Interactive build: choose speaker model / architecture and press Enter for defaults.

.EXAMPLE
    .\build-firmware.ps1 -NonInteractive -Arch armv7 -Version dev -Repo atiksorg/protalk-station
    Unattended build for armv7 only.
#>

[CmdletBinding()]
param(
    [ValidateSet('', 'armv7', 'arm64', 'all')]
    [string]$Arch = '',
    [string]$Version = '',
    [string]$Repo = '',
    [switch]$CopyToSetup,
    [switch]$NoCopyToSetup,
    [switch]$SkipToolInstall,
    [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
    # Modern .NET already enables TLS 1.2/1.3 by default.
}

$MinNodeVersion = [version]'22.17.0'
$MinRustVersion = [version]'1.85.0'

function Write-Banner {
    Write-Host ''
    Write-Host '================================================================' -ForegroundColor Cyan
    Write-Host '  ProTalk Station - Windows Firmware Builder (station-*.zip)' -ForegroundColor Cyan
    Write-Host '================================================================' -ForegroundColor Cyan
    Write-Host ''
}

function Write-Step([string]$Title) {
    Write-Host ''
    Write-Host ">>> $Title" -ForegroundColor Cyan
}

function Write-Ok([string]$Message) {
    Write-Host "  [OK] $Message" -ForegroundColor Green
}

function Write-Info([string]$Message) {
    Write-Host "  [..] $Message" -ForegroundColor Gray
}

function Write-Warn([string]$Message) {
    Write-Host "  [!]  $Message" -ForegroundColor Yellow
}

function Read-PromptDefault([string]$Prompt, [string]$Default) {
    if ($NonInteractive) {
        return $Default
    }
    $hint = if ($Default) { " [$Default]" } else { ' [Enter to skip]' }
    $value = Read-Host "$Prompt$hint"
    if ([string]::IsNullOrWhiteSpace($value)) {
        return $Default
    }
    return $value.Trim()
}

function Read-YesNo([string]$Prompt, [bool]$DefaultYes) {
    if ($NonInteractive) {
        return $DefaultYes
    }
    $hint = if ($DefaultYes) { ' [Y/n]' } else { ' [y/N]' }
    while ($true) {
        $raw = Read-Host "$Prompt$hint"
        if ([string]::IsNullOrWhiteSpace($raw)) {
            return $DefaultYes
        }
        $norm = $raw.Trim().ToLowerInvariant()
        if ($norm -in @('y', 'yes', 'д', 'да')) { return $true }
        if ($norm -in @('n', 'no', 'н', 'нет')) { return $false }
        Write-Warn 'Введите Y (да) или N (нет).'
    }
}

function Invoke-External([string]$File, [string[]]$Arguments) {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $global:LASTEXITCODE = 0
        & $File @Arguments
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevPref
    }
    if ($code -ne 0) {
        throw "Command '$File $($Arguments -join ' ')' exited with code $code"
    }
}

function Update-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $priorityDirs = @()
    $extraDirs = @()

    if ($env:LOCALAPPDATA) {
        $pyRoot = Join-Path $env:LOCALAPPDATA 'Programs\Python'
        if (Test-Path -LiteralPath $pyRoot -PathType Container) {
            Get-ChildItem -LiteralPath $pyRoot -Directory -Filter 'Python3*' -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending |
                ForEach-Object { $priorityDirs += $_.FullName }
        }
        $extraDirs += (Join-Path $env:LOCALAPPDATA 'Programs\nodejs')
        $extraDirs += (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links')
    }
    if ($env:ProgramFiles) {
        Get-ChildItem -LiteralPath $env:ProgramFiles -Directory -Filter 'Python3*' -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            ForEach-Object { $priorityDirs += $_.FullName }
        $extraDirs += (Join-Path $env:ProgramFiles 'nodejs')
        $extraDirs += (Join-Path $env:ProgramFiles 'CMake\bin')
        $extraDirs += (Join-Path $env:ProgramFiles 'LLVM\bin')
        $extraDirs += (Join-Path $env:ProgramFiles 'Ninja')
    }
    if (${env:ProgramFiles(x86)}) {
        $extraDirs += (Join-Path ${env:ProgramFiles(x86)} 'nodejs')
        $extraDirs += (Join-Path ${env:ProgramFiles(x86)} 'CMake\bin')
    }
    if ($env:USERPROFILE) {
        $extraDirs += (Join-Path $env:USERPROFILE '.cargo\bin')
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $result = New-Object 'System.Collections.Generic.List[string]'

    foreach ($dir in $priorityDirs) {
        if ($dir -and (Test-Path -LiteralPath $dir -PathType Container) -and $seen.Add($dir)) {
            $result.Add($dir)
        }
    }
    foreach ($chunk in @($env:Path, $machinePath, $userPath)) {
        if (-not $chunk) { continue }
        foreach ($entry in ($chunk -split ';')) {
            $trimmed = $entry.Trim()
            if ($trimmed -and $seen.Add($trimmed)) {
                $result.Add($trimmed)
            }
        }
    }
    foreach ($dir in $extraDirs) {
        if ($dir -and (Test-Path -LiteralPath $dir -PathType Container) -and $seen.Add($dir)) {
            $result.Add($dir)
        }
    }

    $env:Path = $result -join ';'
}

function Test-HasWinget {
    return $null -ne (Get-Command winget -CommandType Application -ErrorAction SilentlyContinue)
}

function Install-WingetPackage([string]$PackageId, [string]$DisplayName) {
    if ($SkipToolInstall) {
        throw "$DisplayName is not installed (-SkipToolInstall was set)."
    }
    if (-not (Test-HasWinget)) {
        throw "$DisplayName is not installed and winget is unavailable. Please install $DisplayName manually and re-run."
    }
    Write-Info "Installing $DisplayName via winget ($PackageId)..."
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & winget install --id $PackageId -e --source winget --accept-package-agreements --accept-source-agreements
        $code = $LASTEXITCODE
        if ($code -ne 0 -and $code -ne -1978335189) {
            Write-Info "Trying winget upgrade $PackageId..."
            & winget upgrade --id $PackageId -e --source winget --accept-package-agreements --accept-source-agreements
            $code = $LASTEXITCODE
            if ($code -ne 0 -and $code -ne -1978335189) {
                throw "winget failed to install $DisplayName ($PackageId), exit code $code"
            }
        }
    } finally {
        $ErrorActionPreference = $prevPref
    }
    Update-SessionPath
}

function Get-InstalledNodeVersion {
    $cmd = Get-Command node -CommandType Application -ErrorAction SilentlyContinue
    if (-not $cmd) { return $null }
    try {
        $out = (& $cmd.Source -v 2>$null | Select-Object -First 1)
        if ($out -and $out -match '^v?(\d+\.\d+\.\d+)') {
            return [version]$Matches[1]
        }
    } catch {
        return $null
    }
    return $null
}

function Ensure-NodeJs {
    Update-SessionPath
    $ver = Get-InstalledNodeVersion
    if ($ver -and $ver -ge $MinNodeVersion) {
        Write-Ok "Node.js v$ver (required >= $MinNodeVersion)"
        return
    }
    if ($ver) {
        Write-Warn "Found Node.js v$ver, required >= $MinNodeVersion."
    } else {
        Write-Warn 'Node.js was not found.'
    }
    Install-WingetPackage 'OpenJS.NodeJS.LTS' 'Node.js LTS'
    $verAfter = Get-InstalledNodeVersion
    if (-not $verAfter -or $verAfter -lt $MinNodeVersion) {
        throw "Node.js >= $MinNodeVersion was not found after installation. Close this window and run build-firmware.bat again."
    }
    Write-Ok "Node.js v$verAfter ready."
}

function Get-InstalledRustVersion {
    $cmd = Get-Command rustc -CommandType Application -ErrorAction SilentlyContinue
    if (-not $cmd) { return $null }
    try {
        $out = (& $cmd.Source -V 2>$null | Select-Object -First 1)
        if ($out -and $out -match 'rustc\s+(\d+\.\d+\.\d+)') {
            return [version]$Matches[1]
        }
    } catch {
        return $null
    }
    return $null
}

function Ensure-RustAndTargets([string[]]$Arches) {
    Update-SessionPath
    $ver = Get-InstalledRustVersion
    if (-not $ver -or $ver -lt $MinRustVersion) {
        if ($ver) {
            Write-Warn "Found Rust $ver, required >= $MinRustVersion."
            $rustup = Get-Command rustup -CommandType Application -ErrorAction SilentlyContinue
            if ($rustup -and -not $SkipToolInstall) {
                Write-Info 'Updating Rust toolchain (rustup update stable)...'
                Invoke-External $rustup.Source @('update', 'stable')
                $ver = Get-InstalledRustVersion
            }
        }
        if (-not $ver -or $ver -lt $MinRustVersion) {
            if ($SkipToolInstall) {
                throw "Rust >= $MinRustVersion is not installed (-SkipToolInstall was set)."
            }
            Write-Info 'Installing Rust via rustup-init.exe...'
            $rustupInit = Join-Path $env:TEMP 'rustup-init.exe'
            Invoke-WebRequest -Uri 'https://win.rustup.rs/x86_64' -OutFile $rustupInit -UseBasicParsing
            Invoke-External $rustupInit @('-y', '--profile', 'minimal', '--default-toolchain', 'stable')
            Update-SessionPath
            $ver = Get-InstalledRustVersion
            if (-not $ver -or $ver -lt $MinRustVersion) {
                throw "Rust >= $MinRustVersion was not found after installation. Close this window and run build-firmware.bat again."
            }
        }
    }
    Write-Ok "Rust $ver"

    $rustupCmd = Get-Command rustup -CommandType Application -ErrorAction SilentlyContinue
    if (-not $rustupCmd) {
        throw 'rustup was not found in PATH. Cannot install ARM cross-compilation targets.'
    }

    $neededTargets = New-Object 'System.Collections.Generic.List[string]'
    if ($Arches -contains 'arm64') {
        $neededTargets.Add('aarch64-unknown-linux-musl')
        $neededTargets.Add('armv7-unknown-linux-gnueabihf')
    }
    if ($Arches -contains 'armv7') {
        $neededTargets.Add('armv7-unknown-linux-musleabihf')
        if (-not ($neededTargets -contains 'armv7-unknown-linux-gnueabihf')) {
            $neededTargets.Add('armv7-unknown-linux-gnueabihf')
        }
    }

    $installed = @(& $rustupCmd.Source target list --installed 2>$null)
    foreach ($t in $neededTargets) {
        if ($installed -contains $t) {
            Write-Ok "Rust target $t"
        } else {
            if ($SkipToolInstall) {
                throw "Rust target $t is missing. Run: rustup target add $t"
            }
            Write-Info "Installing Rust target $t..."
            Invoke-External $rustupCmd.Source @('target', 'add', $t)
            Write-Ok "Rust target $t installed"
        }
    }
}

function Ensure-CommandTool([string]$CommandName, [string]$WingetId, [string]$DisplayName) {
    Update-SessionPath
    $cmd = Get-Command $CommandName -CommandType Application -ErrorAction SilentlyContinue
    if ($cmd) {
        Write-Ok "$DisplayName ($($cmd.Source))"
        return
    }
    Write-Warn "$DisplayName ($CommandName) was not found."
    Install-WingetPackage $WingetId $DisplayName
    $cmd = Get-Command $CommandName -CommandType Application -ErrorAction SilentlyContinue
    if (-not $cmd) {
        throw "$DisplayName was not found in PATH after installation. Close this window and run build-firmware.bat again."
    }
    Write-Ok "$DisplayName ($($cmd.Source))"
}

function Test-WorkingPython {
    $cmd = Get-Command python -CommandType Application -ErrorAction SilentlyContinue
    if (-not $cmd) { return $false }
    if ($cmd.Source -like '*\WindowsApps\python.exe') { return $false }
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = (& $cmd.Source --version 2>&1 | Select-Object -First 1)
        return ($LASTEXITCODE -eq 0 -and $out -match 'Python\s+3\.')
    } catch {
        return $false
    } finally {
        $ErrorActionPreference = $prevPref
    }
}

function Ensure-Python3 {
    Update-SessionPath
    if (Test-WorkingPython) {
        $cmd = Get-Command python -CommandType Application
        Write-Ok "Python 3 ($($cmd.Source))"
        return
    }
    Write-Warn 'Working Python 3 was not found in PATH (ignoring Microsoft Store stub).'
    Install-WingetPackage 'Python.Python.3.12' 'Python 3.12'
    if (-not (Test-WorkingPython)) {
        throw 'Python 3 was not found in PATH after installation. Close this window and run build-firmware.bat again.'
    }
    $cmd = Get-Command python -CommandType Application
    Write-Ok "Python 3 ($($cmd.Source))"
}

function Find-LibClangDir {
    $candidates = @()
    if ($env:LIBCLANG_PATH) { $candidates += $env:LIBCLANG_PATH }
    if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles 'LLVM\bin') }
    if (${env:ProgramFiles(x86)}) { $candidates += (Join-Path ${env:ProgramFiles(x86)} 'LLVM\bin') }
    foreach ($dir in $candidates) {
        if ($dir -and (Test-Path -LiteralPath (Join-Path $dir 'libclang.dll') -PathType Leaf)) {
            return $dir
        }
    }
    return $null
}

function Ensure-LlvmForArmv7 {
    $dir = Find-LibClangDir
    if ($dir) {
        Write-Ok "LLVM libclang.dll ($dir)"
        return $dir
    }
    Write-Warn 'LLVM (libclang.dll) is required to build armv7 firmware and was not found.'
    Install-WingetPackage 'LLVM.LLVM' 'LLVM (libclang)'
    $dir = Find-LibClangDir
    if (-not $dir) {
        throw 'libclang.dll was not found after installing LLVM. Close this window and run build-firmware.bat again.'
    }
    Write-Ok "LLVM libclang.dll ($dir)"
    return $dir
}

function Select-Architecture {
    if ($Arch) {
        switch ($Arch) {
            'armv7' { return @('armv7') }
            'arm64' { return @('arm64') }
            'all'   { return @('arm64', 'armv7') }
        }
    }
    if ($NonInteractive) {
        return @('arm64', 'armv7')
    }

    Write-Host 'Выберите вашу Яндекс Колонку (или архитектуру из лога установщика):' -ForegroundColor White
    Write-Host ''
    Write-Host '  [1] armv7 — Станция Миди (или если установщик показал: armv7)' -ForegroundColor Yellow
    Write-Host '  [2] arm64 — Лайт, Лайт 2, Мини 1/2/3/3 Про, Станция 2, Станция 3, Стрит, Fiero' -ForegroundColor Yellow
    Write-Host '  [3] Обе архитектуры (arm64 + armv7) — подойдёт для любой колонки [по умолчанию]' -ForegroundColor Green
    Write-Host ''

    while ($true) {
        $choice = Read-Host 'Введите номер [1 / 2 / 3] или нажмите Enter (по умолчанию 3)'
        if ([string]::IsNullOrWhiteSpace($choice)) {
            return @('arm64', 'armv7')
        }
        switch ($choice.Trim().ToLowerInvariant()) {
            '1'     { return @('armv7') }
            'armv7' { return @('armv7') }
            '32'    { return @('armv7') }
            'midi'  { return @('armv7') }
            '2'     { return @('arm64') }
            'arm64' { return @('arm64') }
            '64'    { return @('arm64') }
            '3'     { return @('arm64', 'armv7') }
            'all'   { return @('arm64', 'armv7') }
            'both'  { return @('arm64', 'armv7') }
            default { Write-Warn 'Введите 1 (armv7), 2 (arm64) или 3 (обе архитектуры).' }
        }
    }
}

$savedEnv = @{}
function Set-ScopedEnv([string]$Name, [string]$Value) {
    if (-not $savedEnv.ContainsKey($Name)) {
        $savedEnv[$Name] = [Environment]::GetEnvironmentVariable($Name, 'Process')
    }
    if ([string]::IsNullOrEmpty($Value)) {
        Remove-Item -LiteralPath "Env:$Name" -ErrorAction SilentlyContinue
    } else {
        [Environment]::SetEnvironmentVariable($Name, $Value, 'Process')
    }
}

function Restore-ScopedEnv {
    foreach ($key in $savedEnv.Keys) {
        if ($null -eq $savedEnv[$key]) {
            Remove-Item -LiteralPath "Env:$key" -ErrorAction SilentlyContinue
        } else {
            [Environment]::SetEnvironmentVariable($key, $savedEnv[$key], 'Process')
        }
    }
}

# ==============================================================================
# Main
# ==============================================================================
Write-Banner

$yandexRoot = $PSScriptRoot
$buildPs1 = Join-Path $yandexRoot 'build.ps1'
$releaseOutDir = Join-Path $yandexRoot 'build\release'
$setupOutDir = Join-Path $yandexRoot 'build\setup'
$panelUiDir = Join-Path $yandexRoot 'build\ui\panel'

if (-not (Test-Path -LiteralPath $buildPs1 -PathType Leaf)) {
    throw "build.ps1 not found in $yandexRoot."
}

$selectedArches = Select-Architecture
$archesString = $selectedArches -join ' '

$defaultVersion = if ($env:VERSION) { $env:VERSION } else { 'dev' }
$defaultRepo = if ($env:REPO) { $env:REPO } else { 'atiksorg/protalk-station' }

if (-not $Version) {
    $Version = Read-PromptDefault 'Версия сборки (dev или, например, 0.11.8)' $defaultVersion
}
$Version = $Version -creplace '^v', ''

if (-not $Repo) {
    $Repo = Read-PromptDefault 'GitHub-репозиторий для OTA-обновлений (owner/repo)' $defaultRepo
}

$hasSetupExe = Test-Path -LiteralPath (Join-Path $setupOutDir 'ProTalkStationSetup-windows-amd64.exe') -PathType Leaf
$shouldCopy = $false
if ($CopyToSetup) {
    $shouldCopy = $true
} elseif ($NoCopyToSetup) {
    $shouldCopy = $false
} elseif ($hasSetupExe) {
    $shouldCopy = Read-YesNo 'Скопировать готовые station-*.zip и SHA256SUMS рядом с ProTalkStationSetup-windows-amd64.exe?' $true
}

Write-Host ''
Write-Info "Папка проекта : $yandexRoot"
Write-Info "Архитектуры   : $archesString"
Write-Info "Версия        : $Version"
Write-Info "Репозиторий   : $Repo"
Write-Info "Папка вывода  : $releaseOutDir"

# Step 1: Check and install all build tools
Write-Step 'Шаг 1/3 - Проверка и установка инструментов (Node.js, Rust, Zig, CMake, Ninja, Python, LLVM)'
Ensure-NodeJs
Ensure-RustAndTargets $selectedArches
Ensure-CommandTool 'zig' 'zig.zig' 'Zig'
Ensure-CommandTool 'cmake' 'Kitware.CMake' 'CMake'
Ensure-CommandTool 'ninja' 'Ninja-build.Ninja' 'Ninja'
Ensure-Python3
$libclangDir = $null
if ($selectedArches -contains 'armv7') {
    $libclangDir = Ensure-LlvmForArmv7
}

Push-Location -LiteralPath $yandexRoot
try {
    # Step 2: Build Web Panel UI
    Write-Step 'Шаг 2/3 - Сборка веб-панели колонки (Vite + Svelte)'
    $viteBin = Join-Path $yandexRoot 'node_modules\.bin\vite.cmd'
    $packageLock = Join-Path $yandexRoot 'package-lock.json'
    if (-not (Test-Path -LiteralPath $viteBin -PathType Leaf)) {
        if (Test-Path -LiteralPath $packageLock -PathType Leaf) {
            Write-Info 'Устанавливаю npm-зависимости (npm ci)...'
            Invoke-External 'npm.cmd' @('ci')
        } else {
            Write-Info 'Устанавливаю npm-зависимости (npm install)...'
            Invoke-External 'npm.cmd' @('install')
        }
    }
    Invoke-External 'npm.cmd' @('run', 'build:panel')
    if (-not (Test-Path -LiteralPath (Join-Path $panelUiDir 'index.html') -PathType Leaf)) {
        throw "Не найдена собранная веб-панель: $panelUiDir\index.html"
    }
    Write-Ok "Веб-панель собрана: $panelUiDir"

    # Step 3: Cross-compile firmware via build.ps1
    Write-Step "Шаг 3/3 - Кросс-компиляция прошивки ($archesString) через build.ps1"
    Write-Info 'Первая сборка может занять 5–15 минут (компилируются Rust-крейты под ARM).'

    Set-ScopedEnv 'STATION_ARCHES' $archesString
    Set-ScopedEnv 'VERSION' $Version
    Set-ScopedEnv 'REPO' $Repo
    Set-ScopedEnv 'JARVIS_UI' $panelUiDir
    if ($libclangDir) {
        Set-ScopedEnv 'LIBCLANG_PATH' $libclangDir
    }

    & $buildPs1
    if ($LASTEXITCODE -ne 0) {
        throw "build.ps1 exited with code $LASTEXITCODE"
    }

    $producedZips = @()
    foreach ($a in $selectedArches) {
        $zipPath = Join-Path $releaseOutDir "station-$a.zip"
        if (-not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
            throw "Ожидаемый архив не найден: $zipPath"
        }
        $producedZips += $zipPath
    }
    $sumsPath = Join-Path $releaseOutDir 'SHA256SUMS'

    if ($shouldCopy) {
        $null = New-Item -ItemType Directory -Force -Path $setupOutDir
        foreach ($zipPath in $producedZips) {
            Copy-Item -LiteralPath $zipPath -Destination $setupOutDir -Force
        }
        if (Test-Path -LiteralPath $sumsPath -PathType Leaf) {
            Copy-Item -LiteralPath $sumsPath -Destination $setupOutDir -Force
        }
        Write-Ok "Скопировано в $setupOutDir"
    }

    Write-Host ''
    Write-Host '================================================================' -ForegroundColor Green
    Write-Host '  Сборка прошивки успешно завершена!' -ForegroundColor Green
    Write-Host '================================================================' -ForegroundColor Green
    Write-Host ''
    foreach ($zipPath in $producedZips) {
        $sizeMb = [Math]::Round((Get-Item -LiteralPath $zipPath).Length / 1MB, 2)
        Write-Host "  Архив : $zipPath ($sizeMb МБ)" -ForegroundColor White
    }
    if (Test-Path -LiteralPath $sumsPath -PathType Leaf) {
        Write-Host "  Хеши  : $sumsPath" -ForegroundColor Gray
    }
    Write-Host ''
    Write-Host '  Как прошить колонку этим файлом:' -ForegroundColor White
    Write-Host '    1. Запустите ProTalkStationSetup-windows-amd64.exe' -ForegroundColor Gray
    Write-Host '    2. На шаге «Настройки» нажмите «Выбрать station-*.zip» и укажите архив выше' -ForegroundColor Gray
    Write-Host '    (либо оставьте архив вместе с SHA256SUMS в папке с .exe — установщик подхватит его сам)' -ForegroundColor DarkGray
    Write-Host ''
} finally {
    Restore-ScopedEnv
    Pop-Location
}
