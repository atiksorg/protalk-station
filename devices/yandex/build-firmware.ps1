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

function Invoke-CaptureNative([string]$File, [string]$ArgString) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $File
    $psi.Arguments = $ArgString
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        $null = $proc.Start()
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(15000)) {
            try { $proc.Kill() } catch {}
            return @{
                ExitCode = -2
                StdOut   = ''
                StdErr   = ''
                Text     = ''
                Error    = 'Timed out after 15s'
            }
        }
        $null = $stdoutTask.Wait(5000)
        $null = $stderrTask.Wait(5000)
        $stdout = if ($stdoutTask.Status -eq 'RanToCompletion') { "$($stdoutTask.Result)".Trim() } else { '' }
        $stderr = if ($stderrTask.Status -eq 'RanToCompletion') { "$($stderrTask.Result)".Trim() } else { '' }
        $parts = @()
        if ($stdout) { $parts += $stdout }
        if ($stderr) { $parts += $stderr }
        return @{
            ExitCode = $proc.ExitCode
            StdOut   = $stdout
            StdErr   = $stderr
            Text     = ($parts -join "`n").Trim()
            Error    = ''
        }
    } catch {
        return @{
            ExitCode = -1
            StdOut   = ''
            StdErr   = ''
            Text     = ''
            Error    = $_.Exception.Message
        }
    } finally {
        $proc.Dispose()
    }
}

function Update-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $priorityDirs = @()
    $extraDirs = @()

    if ($env:LOCALAPPDATA) {
        $extraDirs += (Join-Path $env:LOCALAPPDATA 'Programs\nodejs')
        $extraDirs += (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links')
    }
    if ($env:ProgramFiles) {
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

    $detectedPyDir = Find-Python3Dir
    if ($detectedPyDir) {
        $priorityDirs += $detectedPyDir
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

function Get-FirstCommand([string]$Name) {
    return (Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)
}

function Test-HasWinget {
    return $null -ne (Get-FirstCommand 'winget')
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
    $cmd = Get-FirstCommand 'node'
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
    $cmd = Get-FirstCommand 'rustc'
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
            $rustup = Get-FirstCommand 'rustup'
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

    $rustupCmd = Get-FirstCommand 'rustup'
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
    $cmd = Get-FirstCommand $CommandName
    if ($cmd) {
        Write-Ok "$DisplayName ($($cmd.Source))"
        return
    }
    Write-Warn "$DisplayName ($CommandName) was not found."
    Install-WingetPackage $WingetId $DisplayName
    $cmd = Get-FirstCommand $CommandName
    if (-not $cmd) {
        throw "$DisplayName was not found in PATH after installation. Close this window and run build-firmware.bat again."
    }
    Write-Ok "$DisplayName ($($cmd.Source))"
}

function Get-Python3Version([string]$ExePath) {
    if (-not $ExePath) { return $null }
    if (-not (Test-Path -LiteralPath $ExePath -PathType Leaf -ErrorAction SilentlyContinue)) { return $null }
    if ($ExePath -like '*\WindowsApps\python*.exe') { return $null }
    $res = Invoke-CaptureNative $ExePath '--version'
    if ($res.ExitCode -eq 0 -and $res.Text -match 'Python\s+(3\.\d+(?:\.\d+)?)') {
        try {
            return [version]$Matches[1]
        } catch {
            return [version]'3.0.0'
        }
    }
    return $null
}

function Find-Python3Dir {
    $candidates = New-Object 'System.Collections.Generic.List[string]'

    $allPython = @(Get-Command python -All -CommandType Application -ErrorAction SilentlyContinue)
    foreach ($p in $allPython) {
        if ($p.Source -and ($p.Source -notlike '*\WindowsApps\python*.exe')) {
            $candidates.Add((Split-Path -Parent $p.Source))
        }
    }

    $pyLaunchers = New-Object 'System.Collections.Generic.List[string]'
    $pyCmd = Get-FirstCommand 'py'
    if ($pyCmd) { $pyLaunchers.Add($pyCmd.Source) }
    if ($env:WINDIR) { $pyLaunchers.Add((Join-Path $env:WINDIR 'py.exe')) }
    if ($env:LOCALAPPDATA) { $pyLaunchers.Add((Join-Path $env:LOCALAPPDATA 'Programs\Python\Launcher\py.exe')) }

    foreach ($launcher in $pyLaunchers) {
        if (-not $launcher -or -not (Test-Path -LiteralPath $launcher -PathType Leaf -ErrorAction SilentlyContinue)) { continue }
        $res = Invoke-CaptureNative $launcher '-3 -c "import os,sys; print(os.path.dirname(sys.executable))"'
        if ($res.ExitCode -eq 0 -and $res.StdOut) {
            $firstLine = ($res.StdOut -split '\r?\n')[0].Trim()
            if ($firstLine) {
                $candidates.Add($firstLine)
            }
        }
    }

    foreach ($regRoot in @('HKCU:\Software\Python\PythonCore', 'HKLM:\Software\Python\PythonCore', 'HKLM:\SOFTWARE\WOW6432Node\Python\PythonCore')) {
        if (Test-Path -LiteralPath $regRoot) {
            Get-ChildItem -LiteralPath $regRoot -ErrorAction SilentlyContinue |
                ForEach-Object {
                    $ip = Join-Path $_.PSPath 'InstallPath'
                    if (Test-Path -LiteralPath $ip) {
                        $key = Get-Item -LiteralPath $ip -ErrorAction SilentlyContinue
                        if ($key) {
                            $defVal = $key.GetValue('')
                            if ($defVal) { $candidates.Add("$defVal".TrimEnd('\')) }
                            $exeVal = $key.GetValue('ExecutablePath')
                            if ($exeVal) { $candidates.Add((Split-Path -Parent "$exeVal")) }
                        }
                    }
                }
        }
    }

    foreach ($uninstRoot in @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )) {
        if (-not (Test-Path -LiteralPath $uninstRoot)) { continue }
        Get-ChildItem -LiteralPath $uninstRoot -ErrorAction SilentlyContinue | ForEach-Object {
            $props = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue
            if ($props -and $props.DisplayName -and ($props.DisplayName -like 'Python 3*')) {
                if ($props.InstallLocation) { $candidates.Add("$($props.InstallLocation)".TrimEnd('\')) }
                if ($props.DisplayIcon) {
                    $iconPath = ("$($props.DisplayIcon)" -split ',')[0].Trim().Trim('"')
                    if ($iconPath -and (Test-Path -LiteralPath $iconPath -PathType Leaf -ErrorAction SilentlyContinue)) {
                        $candidates.Add((Split-Path -Parent $iconPath))
                    }
                }
            }
        }
    }

    $searchBases = New-Object 'System.Collections.Generic.List[string]'
    if ($env:LOCALAPPDATA) {
        $searchBases.Add((Join-Path $env:LOCALAPPDATA 'Programs\Python'))
        $searchBases.Add((Join-Path $env:LOCALAPPDATA 'Python'))
    }
    if ($env:ProgramFiles) { $searchBases.Add($env:ProgramFiles) }
    if (${env:ProgramFiles(x86)}) { $searchBases.Add(${env:ProgramFiles(x86)}) }
    $searchBases.Add('C:\')

    foreach ($base in $searchBases) {
        if ($base -and (Test-Path -LiteralPath $base -PathType Container)) {
            Get-ChildItem -LiteralPath $base -Directory -Filter 'Python*' -ErrorAction SilentlyContinue |
                ForEach-Object { $candidates.Add($_.FullName) }
            Get-ChildItem -LiteralPath $base -Directory -Filter 'pythoncore-3*' -ErrorAction SilentlyContinue |
                ForEach-Object { $candidates.Add($_.FullName) }
        }
    }

    if ($env:LOCALAPPDATA) {
        $wingetPkgs = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
        if (Test-Path -LiteralPath $wingetPkgs -PathType Container) {
            Get-ChildItem -LiteralPath $wingetPkgs -Directory -Filter 'Python*' -ErrorAction SilentlyContinue | ForEach-Object {
                Get-ChildItem -LiteralPath $_.FullName -Filter 'python.exe' -File -Recurse -ErrorAction SilentlyContinue |
                    ForEach-Object { $candidates.Add($_.DirectoryName) }
            }
        }
    }

    $checked = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $bestDir = $null
    $bestVer = $null
    foreach ($dir in $candidates) {
        if (-not $dir) { continue }
        $normDir = $dir.Trim().TrimEnd('\')
        if (-not $normDir -or -not $checked.Add($normDir)) { continue }
        $exe = Join-Path $normDir 'python.exe'
        $ver = Get-Python3Version $exe
        if ($ver -and (-not $bestVer -or $ver -gt $bestVer)) {
            $bestVer = $ver
            $bestDir = $normDir
        }
    }
    return $bestDir
}

function Test-WorkingPython {
    $cmd = Get-FirstCommand 'python'
    if (-not $cmd) { return $false }
    return ($null -ne (Get-Python3Version $cmd.Source))
}

function Ensure-Python3 {
    Update-SessionPath
    $pyDir = Find-Python3Dir
    if ($pyDir) {
        $env:Path = "$pyDir;$env:Path"
    }
    if (Test-WorkingPython) {
        $cmd = Get-FirstCommand 'python'
        $ver = Get-Python3Version $cmd.Source
        Write-Ok "Python $ver ($($cmd.Source))"
        return
    }
    Write-Warn 'Working Python 3 was not found in PATH (ignoring Microsoft Store stub).'
    Install-WingetPackage 'Python.Python.3.12' 'Python 3.12'
    $pyDir = Find-Python3Dir
    if ($pyDir) {
        $env:Path = "$pyDir;$env:Path"
    }
    if (-not (Test-WorkingPython)) {
        $foundAll = @(Get-Command python -All -CommandType Application -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
        foreach ($p in $foundAll) {
            if ($p -like '*\WindowsApps\python*.exe') { continue }
            $probe = Invoke-CaptureNative $p '--version'
            Write-Warn "Probe $p -> exit=$($probe.ExitCode) out='$($probe.StdOut)' err='$($probe.StdErr)' ex='$($probe.Error)'"
        }
        throw 'Python 3 was not found in PATH after installation. Close this window and run build-firmware.bat again.'
    }
    $cmd = Get-FirstCommand 'python'
    $ver = Get-Python3Version $cmd.Source
    Write-Ok "Python $ver ($($cmd.Source))"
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

    Write-Host 'Select your Yandex Station model / target architecture:' -ForegroundColor White
    Write-Host ''
    Write-Host '  [1] armv7 - Station Midi / 32-bit (if installer reported: armv7)' -ForegroundColor Yellow
    Write-Host '  [2] arm64 - Lite, Lite 2, Mini 1/2/3/3 Pro, Station 2/3, Street, Fiero' -ForegroundColor Yellow
    Write-Host '  [3] Both (arm64 + armv7) - builds both archives [default]' -ForegroundColor Green
    Write-Host ''

    while ($true) {
        $choice = Read-Host 'Enter 1, 2, or 3 (press Enter for default 3)'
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
            default { Write-Warn 'Please enter 1 (armv7), 2 (arm64), or 3 (both).' }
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
    $Version = Read-PromptDefault 'Build version (dev or e.g. 0.11.8)' $defaultVersion
}
$Version = $Version -creplace '^v', ''

if (-not $Repo) {
    $Repo = Read-PromptDefault 'GitHub repo for OTA updates (owner/repo)' $defaultRepo
}

$hasSetupExe = Test-Path -LiteralPath (Join-Path $setupOutDir 'ProTalkStationSetup-windows-amd64.exe') -PathType Leaf
$shouldCopy = $false
if ($CopyToSetup) {
    $shouldCopy = $true
} elseif ($NoCopyToSetup) {
    $shouldCopy = $false
} elseif ($hasSetupExe) {
    $shouldCopy = Read-YesNo 'Copy station-*.zip and SHA256SUMS next to ProTalkStationSetup-windows-amd64.exe?' $true
}

Write-Host ''
Write-Info "Project dir  : $yandexRoot"
Write-Info "Targets      : $archesString"
Write-Info "Version      : $Version"
Write-Info "Repository   : $Repo"
Write-Info "Output dir   : $releaseOutDir"

# Step 1: Check and install all build tools
Write-Step 'Step 1/3 - Checking and installing tools (Node.js, Rust, Zig, CMake, Ninja, Python, LLVM)'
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
    Write-Step 'Step 2/3 - Building speaker web panel UI (Vite + Svelte)'
    $viteBin = Join-Path $yandexRoot 'node_modules\.bin\vite.cmd'
    $packageLock = Join-Path $yandexRoot 'package-lock.json'
    if (-not (Test-Path -LiteralPath $viteBin -PathType Leaf)) {
        if (Test-Path -LiteralPath $packageLock -PathType Leaf) {
            Write-Info 'Installing npm dependencies (npm ci)...'
            Invoke-External 'npm.cmd' @('ci')
        } else {
            Write-Info 'Installing npm dependencies (npm install)...'
            Invoke-External 'npm.cmd' @('install')
        }
    }
    Invoke-External 'npm.cmd' @('run', 'build:panel')
    if (-not (Test-Path -LiteralPath (Join-Path $panelUiDir 'index.html') -PathType Leaf)) {
        throw "Panel build output not found: $panelUiDir\index.html"
    }
    Write-Ok "Web panel built: $panelUiDir"

    # Step 3: Cross-compile firmware via build.ps1
    Write-Step "Step 3/3 - Cross-compiling firmware ($archesString) via build.ps1"
    Write-Info 'First build may take 5-15 minutes while compiling Rust crates for ARM.'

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
            throw "Expected archive was not found: $zipPath"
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
        Write-Ok "Copied to $setupOutDir"
    }

    Write-Host ''
    Write-Host '================================================================' -ForegroundColor Green
    Write-Host '  Firmware build succeeded!' -ForegroundColor Green
    Write-Host '================================================================' -ForegroundColor Green
    Write-Host ''
    foreach ($zipPath in $producedZips) {
        $sizeMb = [Math]::Round((Get-Item -LiteralPath $zipPath).Length / 1MB, 2)
        Write-Host "  Archive : $zipPath ($sizeMb MB)" -ForegroundColor White
    }
    if (Test-Path -LiteralPath $sumsPath -PathType Leaf) {
        Write-Host "  Hashes  : $sumsPath" -ForegroundColor Gray
    }
    Write-Host ''
    Write-Host '  How to flash this archive:' -ForegroundColor White
    Write-Host '    1. Run ProTalkStationSetup-windows-amd64.exe' -ForegroundColor Gray
    Write-Host '    2. On Settings step, click "Select station-*.zip" and pick the archive above' -ForegroundColor Gray
    Write-Host '       (or keep station-*.zip + SHA256SUMS next to the .exe for auto-detect)' -ForegroundColor DarkGray
    Write-Host ''
} finally {
    Restore-ScopedEnv
    Pop-Location
}
