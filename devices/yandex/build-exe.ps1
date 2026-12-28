<#
.SYNOPSIS
    Automated Windows build script for the ProTalk Station installer (.exe).

.DESCRIPTION
    Checks and installs required build tools (Node.js 22+, Visual Studio C++
    Build Tools, Rust 1.85+ MSVC), builds the installer web UI (Vite + Svelte),
    compiles jarvis-setup in release mode, and outputs the final .exe to
    devices\yandex\build\setup\.

.EXAMPLE
    .\build-exe.ps1
    Interactive build with smart defaults (press Enter to accept defaults).

.EXAMPLE
    .\build-exe.ps1 -NonInteractive -Version dev -Repo atiksorg/protalk-station
    Unattended build with no prompts.
#>

[CmdletBinding()]
param(
    [string]$Version = '',
    [string]$Repo = '',
    [string]$AssetsUrl = '',
    [string]$OutputName = 'ProTalkStationSetup-windows-amd64.exe',
    [switch]$RegisterProtocol,
    [switch]$NoRegisterProtocol,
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
$RequiredRustTarget = 'x86_64-pc-windows-msvc'

function Write-Banner {
    Write-Host ''
    Write-Host '================================================================' -ForegroundColor Cyan
    Write-Host '  ProTalk Station - Windows Installer Builder (.exe)' -ForegroundColor Cyan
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
        if ($norm -in @('y', 'yes')) { return $true }
        if ($norm -in @('n', 'no')) { return $false }
        Write-Warn 'Please enter Y (yes) or N (no).'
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
    $extraDirs = @()
    if ($env:USERPROFILE) { $extraDirs += (Join-Path $env:USERPROFILE '.cargo\bin') }
    if ($env:ProgramFiles) { $extraDirs += (Join-Path $env:ProgramFiles 'nodejs') }
    if (${env:ProgramFiles(x86)}) { $extraDirs += (Join-Path ${env:ProgramFiles(x86)} 'nodejs') }
    if ($env:LOCALAPPDATA) { $extraDirs += (Join-Path $env:LOCALAPPDATA 'Programs\nodejs') }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $result = New-Object 'System.Collections.Generic.List[string]'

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

function Install-NodeJs {
    Write-Info 'Installing Node.js LTS...'
    $installed = $false

    if (Test-HasWinget) {
        Write-Info 'Running winget install OpenJS.NodeJS.LTS...'
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & winget install --id OpenJS.NodeJS.LTS -e --source winget --accept-package-agreements --accept-source-agreements
            if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq -1978335189) {
                $installed = $true
            } else {
                Write-Info 'Trying winget upgrade OpenJS.NodeJS.LTS...'
                & winget upgrade --id OpenJS.NodeJS.LTS -e --source winget --accept-package-agreements --accept-source-agreements
                if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq -1978335189) {
                    $installed = $true
                }
            }
        } finally {
            $ErrorActionPreference = $prevPref
        }
    }

    if (-not $installed) {
        Write-Info 'Downloading official Node.js LTS installer from nodejs.org...'
        $index = Invoke-RestMethod -Uri 'https://nodejs.org/dist/index.json' -UseBasicParsing
        $ltsEntry = $index | Where-Object {
            $_.lts -and ($_.version -match '^v(\d+\.\d+\.\d+)') -and ([version]$Matches[1] -ge $MinNodeVersion)
        } | Select-Object -First 1

        if (-not $ltsEntry) {
            throw "Could not find a suitable Node.js LTS version (>= $MinNodeVersion) on nodejs.org"
        }

        $ver = $ltsEntry.version
        $msiUrl = "https://nodejs.org/dist/$ver/node-$ver-x64.msi"
        $msiPath = Join-Path $env:TEMP "node-$ver-x64.msi"
        Write-Info "Downloading $msiUrl ..."
        Invoke-WebRequest -Uri $msiUrl -OutFile $msiPath -UseBasicParsing
        Write-Info 'Running Node.js MSI installer (a Windows UAC prompt may appear)...'
        $proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i', "`"$msiPath`"", '/passive', '/norestart') -Wait -PassThru
        if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010) {
            throw "Node.js installer exited with code $($proc.ExitCode)"
        }
    }

    Update-SessionPath
    $verAfter = Get-InstalledNodeVersion
    if (-not $verAfter -or $verAfter -lt $MinNodeVersion) {
        throw "Node.js >= $MinNodeVersion was not found after installation. Close this window and run the script again."
    }
    Write-Ok "Node.js v$verAfter installed."
}

function Ensure-NodeJs {
    Update-SessionPath
    $ver = Get-InstalledNodeVersion
    if ($ver -and $ver -ge $MinNodeVersion) {
        Write-Ok "Node.js v$ver (required >= $MinNodeVersion)"
        return
    }
    if ($ver) {
        Write-Warn "Found Node.js v$ver, but Vite 8 requires >= $MinNodeVersion."
    } else {
        Write-Warn 'Node.js was not found.'
    }
    if ($SkipToolInstall) {
        throw "Node.js >= $MinNodeVersion is not installed (-SkipToolInstall was set)."
    }
    Install-NodeJs
}

function Test-MsvcBuildTools {
    $vswhereCandidates = @()
    if (${env:ProgramFiles(x86)}) {
        $vswhereCandidates += (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe')
    }
    if ($env:ProgramFiles) {
        $vswhereCandidates += (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\Installer\vswhere.exe')
    }
    $vswhere = $vswhereCandidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1

    if ($vswhere) {
        $installPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
        if ($installPath) {
            $msvcDir = Join-Path $installPath 'VC\Tools\MSVC'
            if (Test-Path -LiteralPath $msvcDir -PathType Container) {
                $linkExe = Get-ChildItem -LiteralPath $msvcDir -Filter 'link.exe' -Recurse -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -match 'Hostx64\\x64\\link\.exe$' } |
                    Select-Object -First 1
                if ($linkExe) {
                    return $linkExe.FullName
                }
            }
        }
    }

    $roots = @()
    if (${env:ProgramFiles(x86)}) { $roots += (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio') }
    if ($env:ProgramFiles) { $roots += (Join-Path $env:ProgramFiles 'Microsoft Visual Studio') }
    foreach ($root in $roots) {
        if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $found = Get-ChildItem -LiteralPath $root -Filter 'link.exe' -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match 'VC\\Tools\\MSVC\\.*\\bin\\Hostx64\\x64\\link\.exe$' } |
            Select-Object -First 1
        if ($found) {
            return $found.FullName
        }
    }

    return $null
}

function Install-MsvcBuildTools {
    Write-Info 'Installing Visual Studio 2022 Build Tools (C++ & Windows SDK)...'
    Write-Warn 'Windows may ask for Administrator approval (UAC). This can take several minutes.'

    $vsArgs = '--passive --wait --norestart --nocache --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended'
    $installed = $false

    if (Test-HasWinget) {
        Write-Info 'Running winget install Microsoft.VisualStudio.2022.BuildTools...'
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & winget install --id Microsoft.VisualStudio.2022.BuildTools -e --source winget --accept-package-agreements --accept-source-agreements --override $vsArgs
            if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010 -or $LASTEXITCODE -eq -1978335189) {
                $installed = $true
            }
        } finally {
            $ErrorActionPreference = $prevPref
        }
    }

    if (-not $installed) {
        $bootstrapper = Join-Path $env:TEMP 'vs_BuildTools.exe'
        Write-Info 'Downloading official vs_BuildTools.exe from aka.ms...'
        Invoke-WebRequest -Uri 'https://aka.ms/vs/17/release/vs_BuildTools.exe' -OutFile $bootstrapper -UseBasicParsing
        Write-Info 'Running vs_BuildTools.exe...'
        $proc = Start-Process -FilePath $bootstrapper -ArgumentList @(
            '--passive', '--wait', '--norestart', '--nocache',
            '--add', 'Microsoft.VisualStudio.Workload.VCTools',
            '--includeRecommended'
        ) -Wait -PassThru
        if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010) {
            throw "Visual Studio Build Tools installer exited with code $($proc.ExitCode)"
        }
    }

    Update-SessionPath
    $linker = Test-MsvcBuildTools
    if (-not $linker) {
        throw 'MSVC C++ Build Tools (link.exe) were not detected after installation. Reboot Windows and run the script again.'
    }
    Write-Ok "Visual Studio Build Tools installed ($linker)."
}

function Ensure-MsvcBuildTools {
    $linker = Test-MsvcBuildTools
    if ($linker) {
        Write-Ok 'Visual Studio C++ Build Tools (MSVC link.exe) found'
        return
    }
    Write-Warn 'Visual Studio Build Tools (C++ / MSVC) were not found - required by Rust to link .exe.'
    if ($SkipToolInstall) {
        throw 'Visual Studio Build Tools (C++) are not installed (-SkipToolInstall was set).'
    }
    Install-MsvcBuildTools
}

function Get-InstalledRustVersion {
    $cmd = Get-Command rustc -CommandType Application -ErrorAction SilentlyContinue
    if (-not $cmd) { return $null }
    try {
        $out = (& $cmd.Source --version 2>$null | Select-Object -First 1)
        if ($out -and $out -match 'rustc\s+(\d+\.\d+\.\d+)') {
            return [version]$Matches[1]
        }
    } catch {
        return $null
    }
    return $null
}

function Get-RustHostTriple {
    $cmd = Get-Command rustc -CommandType Application -ErrorAction SilentlyContinue
    if (-not $cmd) { return '' }
    $lines = & $cmd.Source -vV 2>$null
    foreach ($line in $lines) {
        if ($line -match '^host:\s*(\S+)') {
            return $Matches[1].Trim()
        }
    }
    return ''
}

function Ensure-RustToolchain {
    Update-SessionPath
    $rustcVer = Get-InstalledRustVersion
    $hasCargo = $null -ne (Get-Command cargo -CommandType Application -ErrorAction SilentlyContinue)

    if (-not $rustcVer -or -not $hasCargo) {
        Write-Warn 'Rust (cargo/rustc) was not found.'
        if ($SkipToolInstall) {
            throw "Rust >= $MinRustVersion is not installed (-SkipToolInstall was set)."
        }

        $rustupInit = Join-Path $env:TEMP 'rustup-init.exe'
        Write-Info 'Downloading rustup-init.exe from win.rustup.rs...'
        Invoke-WebRequest -Uri 'https://win.rustup.rs/x86_64' -OutFile $rustupInit -UseBasicParsing

        Write-Info "Installing Rust (stable, $RequiredRustTarget)..."
        Invoke-External $rustupInit @('-y', '--default-toolchain', 'stable', '--default-host', $RequiredRustTarget)
        Update-SessionPath
        $rustcVer = Get-InstalledRustVersion
    } elseif ($rustcVer -lt $MinRustVersion) {
        Write-Warn "Found Rust $rustcVer, but Rust edition 2024 requires >= $MinRustVersion."
        if ($SkipToolInstall) {
            throw "Rust >= $MinRustVersion is required (found $rustcVer)."
        }
        $rustup = Get-Command rustup -CommandType Application -ErrorAction SilentlyContinue
        if (-not $rustup) {
            throw "Rust $rustcVer is too old and rustup was not found. Please upgrade Rust to >= $MinRustVersion."
        }
        Write-Info 'Updating Rust via rustup update stable...'
        Invoke-External $rustup.Source @('update', 'stable')
        Invoke-External $rustup.Source @('default', 'stable')
        Update-SessionPath
        $rustcVer = Get-InstalledRustVersion
    }

    if (-not $rustcVer -or $rustcVer -lt $MinRustVersion) {
        throw "Failed to configure Rust >= $MinRustVersion."
    }

    $hostTriple = Get-RustHostTriple
    $rustupCmd = Get-Command rustup -CommandType Application -ErrorAction SilentlyContinue
    if ($hostTriple -ne $RequiredRustTarget) {
        if ($rustupCmd -and -not $SkipToolInstall) {
            Write-Info "Adding Rust target $RequiredRustTarget..."
            Invoke-External $rustupCmd.Source @('target', 'add', $RequiredRustTarget)
        }
    }

    Write-Ok "Rust $rustcVer (host: $hostTriple)"
    return $hostTriple
}

function Register-WindowsAssociations([string]$ExePath) {
    Write-Step 'Registering protalk-station:// URI protocol and .protalk files in Windows'

    New-Item -Path 'HKCU:\Software\Classes\protalk-station' -Force | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\Classes\protalk-station' -Name '(Default)' -Value 'URL:ProTalk Station Protocol'
    Set-ItemProperty -Path 'HKCU:\Software\Classes\protalk-station' -Name 'URL Protocol' -Value ''
    New-Item -Path 'HKCU:\Software\Classes\protalk-station\shell\open\command' -Force | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\Classes\protalk-station\shell\open\command' -Name '(Default)' -Value "`"$ExePath`" `"%1`""

    New-Item -Path 'HKCU:\Software\Classes\.protalk' -Force | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\Classes\.protalk' -Name '(Default)' -Value 'ProTalkStation.Config'
    New-Item -Path 'HKCU:\Software\Classes\ProTalkStation.Config' -Force | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\Classes\ProTalkStation.Config' -Name '(Default)' -Value 'ProTalk Station Config File'
    New-Item -Path 'HKCU:\Software\Classes\ProTalkStation.Config\shell\open\command' -Force | Out-Null
    Set-ItemProperty -Path 'HKCU:\Software\Classes\ProTalkStation.Config\shell\open\command' -Name '(Default)' -Value "`"$ExePath`" --config `"%1`""

    Write-Ok 'Registered protalk-station:// protocol and .protalk file association (current user).'
}

$savedEnv = @{}
function Set-ScopedEnv([string]$Name, [string]$Value) {
    if (-not $savedEnv.ContainsKey($Name)) {
        $savedEnv[$Name] = [Environment]::GetEnvironmentVariable($Name)
    }
    if ($null -eq $Value -or $Value -eq '') {
        Remove-Item -LiteralPath "Env:$Name" -ErrorAction SilentlyContinue
    } else {
        [Environment]::SetEnvironmentVariable($Name, $Value)
    }
}

Write-Banner

$yandexRoot = $PSScriptRoot
$workspaceDir = Join-Path $yandexRoot 'jarvis'
$uiOutDir = Join-Path $yandexRoot 'build\ui\installer'
$setupOutDir = Join-Path $yandexRoot 'build\setup'

if (-not (Test-Path -LiteralPath (Join-Path $yandexRoot 'package.json') -PathType Leaf)) {
    throw "package.json not found in $yandexRoot. Run this script from devices\yandex."
}
if (-not (Test-Path -LiteralPath (Join-Path $workspaceDir 'Cargo.toml') -PathType Leaf)) {
    throw "jarvis\Cargo.toml not found in $workspaceDir."
}

# 1. Build parameters
$defaultVersion = if ($env:JARVIS_VERSION) { $env:JARVIS_VERSION } else { 'dev' }
$defaultRepo = if ($env:JARVIS_REPO) { $env:JARVIS_REPO } else { 'atiksorg/protalk-station' }
$defaultAssetsUrl = if ($env:JARVIS_SETUP_ASSETS) { $env:JARVIS_SETUP_ASSETS } else { '' }

if (-not $NonInteractive) {
    Write-Host 'Configure build options (press Enter to keep default values):' -ForegroundColor White
    Write-Host ''
}

if (-not $Version) {
    $Version = Read-PromptDefault 'Build version (dev = fetch latest firmware release)' $defaultVersion
}
$Version = $Version -creplace '^v', ''

if (-not $Repo) {
    $Repo = Read-PromptDefault 'GitHub repo for firmware releases (owner/repo)' $defaultRepo
}

if (-not $AssetsUrl) {
    $AssetsUrl = Read-PromptDefault 'Custom firmware assets base URL (optional)' $defaultAssetsUrl
}

$shouldRegister = $true
if ($RegisterProtocol) {
    $shouldRegister = $true
} elseif ($NoRegisterProtocol) {
    $shouldRegister = $false
} else {
    $shouldRegister = Read-YesNo 'Register protalk-station:// protocol and .protalk files after build?' $true
}

Write-Host ''
Write-Info "Project dir : $yandexRoot"
Write-Info "Version     : $Version"
Write-Info "Repository  : $Repo"
if ($AssetsUrl) {
    Write-Info "Assets URL  : $AssetsUrl"
}
Write-Info "Output exe  : $(Join-Path $setupOutDir $OutputName)"

# 2. Check and install build tools
Write-Step 'Step 1/4 - Checking and installing tools (Node.js, MSVC C++, Rust)'
Ensure-NodeJs
Ensure-MsvcBuildTools
$rustHost = Ensure-RustToolchain

Push-Location -LiteralPath $yandexRoot
try {
    Set-ScopedEnv 'JARVIS_VERSION' $Version
    Set-ScopedEnv 'JARVIS_REPO' $Repo
    Set-ScopedEnv 'JARVIS_SETUP_ASSETS' $AssetsUrl
    Set-ScopedEnv 'JARVIS_SETUP_UI' $uiOutDir

    # 3. Build installer web UI
    Write-Step 'Step 2/4 - Building installer web UI (Vite + Svelte)'
    $viteBin = Join-Path $yandexRoot 'node_modules\.bin\vite.cmd'
    $packageLock = Join-Path $yandexRoot 'package-lock.json'
    if (-not (Test-Path -LiteralPath $viteBin -PathType Leaf)) {
        if (Test-Path -LiteralPath $packageLock -PathType Leaf) {
            Write-Info 'Installing npm dependencies (npm ci)...'
            Invoke-External 'npm.cmd' @('ci', '--no-audit', '--no-fund')
        } else {
            Write-Info 'Installing npm dependencies (npm install)...'
            Invoke-External 'npm.cmd' @('install', '--no-audit', '--no-fund')
        }
    } else {
        Write-Info 'npm dependencies already installed (node_modules found).'
    }

    Write-Info 'Building installer UI (npm run build:installer)...'
    Invoke-External 'npm.cmd' @('run', 'build:installer')

    if (-not (Test-Path -LiteralPath (Join-Path $uiOutDir 'index.html') -PathType Leaf)) {
        throw "Build completed but index.html was not found at $(Join-Path $uiOutDir 'index.html')"
    }
    Write-Ok "Installer UI built in $uiOutDir"

    # 4. Build Rust release binary
    Write-Step 'Step 3/4 - Compiling jarvis-setup in release mode (first build takes 3-8 min)'
    $cargoTargetDir = $env:CARGO_TARGET_DIR
    if (-not $cargoTargetDir) {
        $cargoTargetDir = Join-Path $workspaceDir 'target'
    } elseif (-not [IO.Path]::IsPathRooted($cargoTargetDir)) {
        $cargoTargetDir = Join-Path $workspaceDir $cargoTargetDir
    }

    $cargoArgs = @('build', '--release', '-p', 'jarvis-setup')
    $builtExe = Join-Path $cargoTargetDir 'release\jarvis-setup.exe'
    if ($rustHost -ne $RequiredRustTarget) {
        $cargoArgs += @('--target', $RequiredRustTarget)
        $builtExe = Join-Path $cargoTargetDir "$RequiredRustTarget\release\jarvis-setup.exe"
    }

    Push-Location -LiteralPath $workspaceDir
    try {
        Invoke-External 'cargo' $cargoArgs
    } finally {
        Pop-Location
    }

    if (-not (Test-Path -LiteralPath $builtExe -PathType Leaf)) {
        throw "Expected binary was not found: $builtExe"
    }
    Write-Ok "Compiled binary: $builtExe"

    # 5. Copy output .exe and compute SHA-256
    Write-Step 'Step 4/4 - Saving final .exe and SHA-256 checksum'
    $null = [IO.Directory]::CreateDirectory($setupOutDir)
    $finalExe = Join-Path $setupOutDir $OutputName
    Copy-Item -LiteralPath $builtExe -Destination $finalExe -Force

    $fileInfo = Get-Item -LiteralPath $finalExe
    $sizeMb = [Math]::Round($fileInfo.Length / 1MB, 2)
    $sha256 = (Get-FileHash -LiteralPath $finalExe -Algorithm SHA256).Hash.ToLowerInvariant()
    $shaFile = "$finalExe.sha256"
    [IO.File]::WriteAllText($shaFile, "$sha256  $OutputName`n", (New-Object System.Text.UTF8Encoding($false)))

    if ($shouldRegister) {
        Register-WindowsAssociations -ExePath $finalExe
    }

    Write-Host ''
    Write-Host '================================================================' -ForegroundColor Green
    Write-Host '  BUILD SUCCEEDED!' -ForegroundColor Green
    Write-Host '================================================================' -ForegroundColor Green
    Write-Host ''
    Write-Host "  File    : $finalExe" -ForegroundColor White
    Write-Host "  Size    : $sizeMb MB" -ForegroundColor White
    Write-Host "  SHA-256 : $sha256" -ForegroundColor White
    Write-Host ''
    Write-Host '  Usage examples:' -ForegroundColor Gray
    Write-Host "    `"$finalExe`"" -ForegroundColor Gray
    Write-Host "    `"$finalExe`" --config C:\path\to\bot.protalk" -ForegroundColor Gray
    Write-Host "    `"$finalExe`" --uri `"protalk-station://install?token=...`"" -ForegroundColor Gray
    Write-Host ''
} finally {
    foreach ($name in $savedEnv.Keys) {
        if ($null -eq $savedEnv[$name]) {
            Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
        } else {
            [Environment]::SetEnvironmentVariable($name, $savedEnv[$name])
        }
    }
    Pop-Location
}
