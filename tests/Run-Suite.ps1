# Runs AutoHotkey test suites or checks so that nothing shows on the desktop: warnings and errors (also at load time) go to the console.
# Every suite gets /ErrorStdOut and tests/CliWarnings.ahk (#Warn All, StdOut), runs hidden, and is stopped after the time limit.
# Use:  powershell -File tests/Run-Suite.ps1 HotkeyModesTests.ahk [More.ahk ...]
#       powershell -File tests/Run-Suite.ps1 -Validate Haribol!.ahk   (a load check only, of a script of the project)
param(
  [Parameter(Position = 0, ValueFromRemainingArguments = $true)][string[]]$Scripts,
  [switch]$Validate,
  [int]$Seconds = 120
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$ahk = $env:HARIBOL_AHK
if (-not $ahk) {
  $settings = Join-Path $root '.vscode/settings.json'
  if (Test-Path $settings) { $ahk = (Get-Content $settings -Raw | ConvertFrom-Json).'haribol.paths.ahkRuntime' }
}
if (-not $ahk -or -not (Test-Path $ahk)) { throw 'AutoHotkey v2 was not found. Set HARIBOL_AHK or haribol.paths.ahkRuntime in .vscode/settings.json.' }
$warnings = Join-Path $PSScriptRoot 'CliWarnings.ahk'
$failed = $false
foreach ($script in $Scripts) {
  $path = if (Test-Path $script) { (Resolve-Path $script).Path } else { Join-Path $PSScriptRoot $script }
  $out = [IO.Path]::GetTempFileName(); $err = [IO.Path]::GetTempFileName()
  $arguments = if ($Validate) { @('/Validate', '/ErrorStdOut=UTF-8', '/include', "`"$warnings`"", "`"$path`"") } else { @('/ErrorStdOut=UTF-8', '/include', "`"$warnings`"", "`"$path`"", '--cli') }
  $process = Start-Process -FilePath $ahk -ArgumentList $arguments -WorkingDirectory (Split-Path $path) -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
  $null = $process.Handle  # without it PowerShell 5 loses the exit code
  if (-not $process.WaitForExit($Seconds * 1000)) {
    Stop-Process -Id $process.Id -Force
    Write-Output "FAIL $script did not end in $Seconds s and was stopped"
    $failed = $true
  }
  $text = (Get-Content $out -Raw -Encoding UTF8) + (Get-Content $err -Raw -Encoding UTF8)
  Remove-Item $out, $err
  Write-Output "=== $script (exit $($process.ExitCode))"
  Write-Output $text
  $bad = $process.ExitCode -ne 0 -or $text -match '(?m)^(FAIL|Warning|Error)|==>'
  if (-not $Validate -and $text -notmatch 'PASS') { $bad = $true }
  if ($bad) { $failed = $true }
}
if ($failed) { exit 1 }
