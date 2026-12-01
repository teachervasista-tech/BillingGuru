<#
.SYNOPSIS
  Builds the Katha Pustakam Windows installer (Inno Setup).

.DESCRIPTION
  1. flutter build windows --release (skip with -SkipBuild)
  2. Stages the build plus the Visual C++ runtime DLLs in build\installer\stage
  3. Compiles installer\KathaPustakam.iss into
     KathaPustakam-<version>-windows-x64-setup-<yyyy-MM-dd>.exe at the repo root

  Needs Inno Setup 6 (https://jrsoftware.org/isdl.php) and Visual Studio with
  the C++ desktop workload (already required to build Flutter for Windows).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\build_windows_installer.ps1
#>
[CmdletBinding()]
param(
  [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# Version from pubspec.yaml ("version: 2.6.0+9" -> "2.6.0").
$versionLine = Select-String -Path pubspec.yaml -Pattern '^version:\s*([0-9.]+)' | Select-Object -First 1
if (-not $versionLine) { throw 'No version found in pubspec.yaml.' }
$version = $versionLine.Matches[0].Groups[1].Value

if (-not $SkipBuild) {
  Write-Host "Building Windows release $version..."
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed.' }
}
$release = Join-Path $root 'build\windows\x64\runner\Release'
if (-not (Test-Path (Join-Path $release 'billing_guru.exe'))) {
  throw "No release build in $release. Run without -SkipBuild."
}

# Stage the build together with the Visual C++ runtime. Flutter does not ship
# it, and a PC that never had it installed cannot start the app. Copying the
# DLLs next to the exe (app-local deployment) needs no admin rights.
$stage = Join-Path $root 'build\installer\stage'
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item -Recurse -Force "$release\*" $stage

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $vswhere)) { throw 'Visual Studio not found (vswhere.exe missing).' }
$vs = & $vswhere -latest -products * -property installationPath
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory |
  Sort-Object FullName -Descending | Select-Object -First 1
if (-not $crt) { throw "Visual C++ runtime not found under $vs\VC\Redist\MSVC." }
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
  Copy-Item (Join-Path $crt.FullName $dll) $stage
}
Write-Host "Staged build + C++ runtime from $($crt.FullName)"

# Find the Inno Setup compiler.
$iscc = @(
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) {
  $cmd = Get-Command iscc -ErrorAction SilentlyContinue
  if ($cmd) { $iscc = $cmd.Source } else { throw 'Inno Setup 6 (ISCC.exe) not found.' }
}

$outputBase = "KathaPustakam-$version-windows-x64-setup-$(Get-Date -Format yyyy-MM-dd)"
& $iscc /Q "/DAppVersion=$version" "/DSourceDir=$stage" "/DOutputDir=$root" `
  "/DOutputBase=$outputBase" (Join-Path $root 'installer\KathaPustakam.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compile failed.' }

$setup = Join-Path $root "$outputBase.exe"
Write-Host ("Installer: {0} ({1:N1} MB)" -f $setup, ((Get-Item $setup).Length / 1MB))
