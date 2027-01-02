# Prepares a Windows computer to build and run an application: build tools, Bun, submodules and locked packages.
# An application runs its own copy of this file, because the shared repository is not there before the first run. Keep the copies equal to tools/project-setup.ps1 in karatala-ts.
# scripts/setup.conf in the application names the application, its Bun version and the parts it needs. tools/AGENTS.md in karatala-ts describes the file.
# It needs no Bun at the start. Installed parts are skipped, so it is safe to run it again.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/setup.ps1 [-Check]
#   -Check  shows what is installed and what is missing, and changes nothing. The exit code is 1 when something is missing.
param([switch]$Check)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

function Stop-Setup([string]$Reason) { Write-Host ""; Write-Host "Setup stopped: $Reason" -ForegroundColor Red; exit 1 }
function Test-Command([string]$Name) { return [bool](Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue) }
function Update-SessionPath { $env:Path = (@([Environment]::GetEnvironmentVariable("Path", "Machine"), [Environment]::GetEnvironmentVariable("Path", "User"), $env:Path) | Where-Object { $_ }) -join ";" }

$configuration = Join-Path $PSScriptRoot "setup.conf"
if (-not (Test-Path -LiteralPath $configuration)) { Stop-Setup "The file scripts/setup.conf is missing. Clone the complete project with Git and run setup again." }
function Get-Setting([string]$Name) {
  $match = Select-String -LiteralPath $configuration -Pattern "^$Name=(.*)$" | Select-Object -First 1
  if ($match) { return $match.Matches[0].Groups[1].Value.Trim() }
  return ""
}
$application = Get-Setting "name"
$bunVersion = Get-Setting "bun"
if (-not $application -or -not $bunVersion) { Stop-Setup "scripts/setup.conf has no name or no Bun version. Add both lines, for example name=KoMandir and bun=1.4.4, and run setup again." }
$cmakeVersion = Get-Setting "cmake"
$needed = @((Get-Setting "windows") -split "\s+" | Where-Object { $_ })
if ($needed -contains "cmake" -and -not $cmakeVersion) { Stop-Setup "scripts/setup.conf asks for cmake without its version. Add a line such as cmake=3.25 and run setup again." }
$arm = $env:PROCESSOR_ARCHITECTURE -eq "ARM64" -or $env:PROCESSOR_ARCHITEW6432 -eq "ARM64"
$compiler = if ($arm) { "Microsoft.VisualStudio.Component.VC.Tools.ARM64" } else { "Microsoft.VisualStudio.Component.VC.Tools.x86.x64" }
$workload = "--add Microsoft.VisualStudio.Workload.VCTools --add $compiler --includeRecommended"
$installerFolder = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer"

function Find-VisualStudio([string[]]$Requires) {
  $finder = Join-Path $installerFolder "vswhere.exe"
  if (-not (Test-Path -LiteralPath $finder)) { return $null }
  return & $finder -version "[17.0,18.0)" -products * @Requires -property installationPath | Select-Object -First 1
}
function Find-Bun {
  $command = Get-Command bun -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($command) { return $command.Source }
  $folder = if ($env:BUN_INSTALL) { $env:BUN_INSTALL } else { Join-Path $env:USERPROFILE ".bun" }
  $path = Join-Path $folder "bin\bun.exe"
  if (Test-Path -LiteralPath $path) { return $path }
  return $null
}
function Test-Bun { $path = Find-Bun; return [bool]($path -and [version]((& $path --version) -replace "[^0-9.].*$") -ge [version]$bunVersion) }
function Test-Rust {
  # A terminal that was open before the installation does not know this folder yet.
  $folder = Join-Path $(if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE ".cargo" }) "bin"
  if (-not (Test-Command "cargo") -and (Test-Path -LiteralPath $folder)) { $env:Path = "$folder;$env:Path" }
  if (-not (Test-Command "cargo")) { return $false }
  & cargo --version | Out-Null
  return $LASTEXITCODE -eq 0
}
function Test-CMake { return (Test-Command "cmake") -and (& cmake --version | Select-Object -First 1) -match "(\d+\.\d+)" -and [version]$Matches[1] -ge [version]$cmakeVersion }
function Test-WebView {
  $client = "Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
  foreach ($path in "HKLM:\SOFTWARE\WOW6432Node\$client", "HKLM:\SOFTWARE\$client", "HKCU:\SOFTWARE\$client") {
    $version = (Get-ItemProperty -Path $path -Name pv -ErrorAction SilentlyContinue).pv
    if ($version -and $version -ne "0.0.0.0") { return $true }
  }
  return $false
}
function Install-Package([string]$Id, [string]$Options) {
  $arguments = @("install", "--id", $Id, "--exact", "--source", "winget", "--accept-package-agreements", "--accept-source-agreements")
  if ($Options) { $arguments += @("--override", $Options) }
  & winget @arguments | Out-Host
}
function Install-VisualStudio {
  $existing = Find-VisualStudio @()
  if (-not $existing) { Install-Package "Microsoft.VisualStudio.2022.BuildTools" "--passive --wait --norestart $workload"; return }
  # Visual Studio 2022 is installed without the C++ tools, so only add them.
  Start-Process -FilePath (Join-Path $installerFolder "setup.exe") -ArgumentList "modify --installPath `"$existing`" --passive --norestart $workload" -Verb RunAs -Wait
}
function Install-Bun {
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $installer = Invoke-RestMethod "https://bun.sh/install.ps1"
  & ([scriptblock]::Create($installer)) -Version $bunVersion | Out-Host
}

function Install-Rust {
  if (-not (Test-Command "rustup")) { Install-Package "Rustlang.Rustup"; Update-SessionPath }
  if (-not (Test-Rust)) { & rustup default stable | Out-Host }
}

$known = @(
  @{ Name = "Git"; Winget = $true; Link = "https://git-scm.com/download/win"; Test = { Test-Command "git" }; Install = { Install-Package "Git.Git" } }
  @{ Part = "cmake"; Name = "CMake $cmakeVersion or newer"; Winget = $true; Link = "https://cmake.org/download/"; Test = { Test-CMake }; Install = { Install-Package "Kitware.CMake" } }
  @{ Part = "cpp"; Name = "Visual Studio 2022 Build Tools with C++ and the Windows SDK"; Winget = $true; Link = "https://aka.ms/vs/17/release/vs_BuildTools.exe (select Desktop development with C++)"; Test = { [bool](Find-VisualStudio @("-requires", $compiler)) }; Install = { Install-VisualStudio } }
  @{ Part = "webview"; Name = "Microsoft Edge WebView2 Runtime"; Winget = $true; Link = "https://developer.microsoft.com/microsoft-edge/webview2/"; Test = { Test-WebView }; Install = { Install-Package "Microsoft.EdgeWebView2Runtime" } }
  @{ Part = "rust"; Name = "Rust"; Winget = $true; Link = "https://rustup.rs"; Test = { Test-Rust }; Install = { Install-Rust } }
  @{ Name = "Bun $bunVersion or newer"; Winget = $false; Link = "https://bun.sh"; Test = { Test-Bun }; Install = { Install-Bun } }
)
$names = @($known | Where-Object { $_.Part } | ForEach-Object { $_.Part })
foreach ($part in $needed) { if ($names -notcontains $part) { Stop-Setup "scripts/setup.conf has the part '$part', which setup does not know on Windows. Known parts: $($names -join ', ')." } }
$parts = @($known | Where-Object { -not $_.Part -or $needed -contains $_.Part })

Set-Location -LiteralPath $root
Write-Host "Tools:"
$missing = @()
foreach ($part in $parts) {
  if (& $part.Test) { Write-Host "  [ok]      $($part.Name)" } else { Write-Host "  [missing] $($part.Name)"; $missing += $part }
}
Write-Host "Project:"
$submodules = (Test-Command "git") -and -not (& git -c submodule.recurse=false submodule status --recursive | Where-Object { $_ -match "^-" })
$packages = Test-Path -LiteralPath "node_modules"
Write-Host "  $(if ($submodules) { '[ok]     ' } else { '[missing]' }) submodules"
Write-Host "  $(if ($packages) { '[ok]     ' } else { '[missing]' }) packages (node_modules)"
Write-Host ""

if ($Check) {
  if (-not $missing -and $submodules -and $packages) { Write-Host "Everything is installed."; exit 0 }
  Write-Host "Some parts are missing. To install them, run: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/setup.ps1"
  exit 1
}

if (($missing | Where-Object { $_.Winget }) -and -not (Test-Command "winget")) {
  $links = ($missing | Where-Object { $_.Winget } | ForEach-Object { "  $($_.Name): $($_.Link)" }) -join "`n"
  Stop-Setup "Windows has no winget, so these parts cannot be installed automatically. Install them from the official pages, or install App Installer from Microsoft Store, then run setup again.`n$links"
}
Write-Host "Setup will do this:"
foreach ($part in $missing) { Write-Host "  - install $($part.Name)" }
Write-Host "  - download missing submodules and install the locked packages"
Write-Host "Windows can ask for permission.$(if ($missing | Where-Object { $_.Part -eq 'cpp' }) { ' Visual Studio Build Tools need several gigabytes.' })"
Write-Host ""
foreach ($part in $missing) {
  Write-Host "Installing $($part.Name)..."
  try { & $part.Install } catch { Write-Host $_.Exception.Message }
  Update-SessionPath
  if (-not (& $part.Test)) { Stop-Setup "$($part.Name) was not installed. Read the message above. Restart Windows if the installer asked for it, or install it from $($part.Link), then run setup again." }
}

$bun = Find-Bun
$env:Path = "$(Split-Path -Parent $bun);$env:Path"
& $bun run setup
if ($LASTEXITCODE -ne 0) { Stop-Setup "The project was not prepared. Follow the message above and run setup again." }
Write-Host ""
Write-Host "Done. Build tools, Bun $(& $bun --version), submodules and project packages are ready."
if ($missing) { Write-Host "Close VS Code and all terminals and open them again, so that they find the new programs." }
Write-Host "Next: run the task ${application}: Build (desktop) in VS Code."
