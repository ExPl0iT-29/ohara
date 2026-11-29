<#
.SYNOPSIS
  Frees disk space by deleting generated build output in the Ohara repo.

.DESCRIPTION
  Run from anywhere inside the repo (it finds the root itself). Deletes only a fixed list of
  generated folders; source code, git history and committed files are never touched.
  Everything removed is recreated by the next build, install or test run.

  Default      Android/Gradle build output, native (.cxx) builds, Expo/Metro caches, test caches.
  -Deep        Also deletes mobile\node_modules (reinstall with: cd mobile; npm install).
  -Gradle      Also deletes the shared Gradle cache in %USERPROFILE%\.gradle\caches (re-downloaded
               on the next build; shared by ALL your Gradle projects).
  -DryRun      Shows what would be deleted and how big it is, deletes nothing.

.EXAMPLE
  .\scripts\clean.ps1 -DryRun
  .\scripts\clean.ps1
  .\scripts\clean.ps1 -Deep -Gradle
#>
[CmdletBinding()]
param(
  [switch]$Deep,
  [switch]$Gradle,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# --- find and verify the repo root -------------------------------------------------------------
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not ((Test-Path (Join-Path $root 'openspec')) -and (Test-Path (Join-Path $root 'mobile\package.json')))) {
  throw "This does not look like the Ohara repo root: $root"
}
Set-Location $root

function Get-FolderBytes([string]$path) {
  $sum = (Get-ChildItem -LiteralPath $path -Recurse -Force -File -ErrorAction SilentlyContinue |
          Measure-Object -Property Length -Sum).Sum
  if ($null -eq $sum) { 0 } else { [int64]$sum }
}
function Format-Size([int64]$b) {
  if ($b -ge 1GB) { '{0:N2} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b / 1MB) } else { '{0:N0} KB' -f ($b / 1KB) }
}

# --- targets (relative to the repo root) -------------------------------------------------------
$targets = @(
  'mobile\android\build',
  'mobile\android\app\build',
  'mobile\android\app\.cxx',
  'mobile\android\.gradle',
  'mobile\android\.kotlin',
  'mobile\.expo',
  'mobile\dist',
  'mobile\web-build',
  'mobile\.metro-cache',
  'mobile\tsconfig.tsbuildinfo',
  '.pytest_cache',
  'backend\.pytest_cache',
  'backend\.ruff_cache',
  'backend\.mypy_cache'
)
if ($Deep) { $targets += 'mobile\node_modules' }

# Any __pycache__ under backend (legacy Python code)
if (Test-Path 'backend') {
  $targets += (Get-ChildItem -Path 'backend' -Recurse -Force -Directory -Filter '__pycache__' -ErrorAction SilentlyContinue |
               ForEach-Object { $_.FullName.Substring($root.Length + 1) })
}

# Native modules that ship their own build/ and .cxx/ folders inside node_modules
if (-not $Deep -and (Test-Path 'mobile\node_modules')) {
  $targets += (Get-ChildItem -Path 'mobile\node_modules' -Recurse -Force -Directory -Include 'build', '.cxx' -Depth 4 -ErrorAction SilentlyContinue |
               Where-Object { $_.FullName -match '\\android\\(build|\.cxx|app\\build|app\\\.cxx)$' } |
               ForEach-Object { $_.FullName.Substring($root.Length + 1) })
}

$gradleCache = Join-Path $env:USERPROFILE '.gradle\caches'
$extra = @()
if ($Gradle -and (Test-Path $gradleCache)) { $extra += $gradleCache }

# --- stop Gradle so Windows does not hold file locks -------------------------------------------
if (-not $DryRun) {
  $gradlew = Join-Path $root 'mobile\android\gradlew.bat'
  if (Test-Path $gradlew) {
    Write-Host 'Stopping Gradle daemons...' -ForegroundColor DarkGray
    try { & $gradlew --stop 2>&1 | Out-Null } catch { }
  }
}

# --- delete ------------------------------------------------------------------------------------
$total = [int64]0
$targets = @($targets | Where-Object { $_ } | Sort-Object -Unique)
$rows = @(foreach ($rel in $targets) {
  $full = Join-Path $root $rel
  if (-not (Test-Path -LiteralPath $full)) { continue }
  # Safety: never leave the repo
  if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
  $size = if ((Get-Item -LiteralPath $full -Force).PSIsContainer) { Get-FolderBytes $full } else { (Get-Item -LiteralPath $full -Force).Length }
  $status = 'would delete'
  if (-not $DryRun) {
    try { Remove-Item -LiteralPath $full -Recurse -Force -ErrorAction Stop; $status = 'deleted' }
    catch { $status = 'FAILED (in use? close Android Studio / Metro and retry)'; $size = 0 }
  }
  $total += $size
  [pscustomobject]@{ Path = $rel; Size = Format-Size $size; Status = $status }
})
foreach ($full in $extra) {
  $size = Get-FolderBytes $full
  $status = 'would delete'
  if (-not $DryRun) {
    try { Remove-Item -LiteralPath $full -Recurse -Force -ErrorAction Stop; $status = 'deleted' }
    catch { $status = 'FAILED (in use?)'; $size = 0 }
  }
  $total += $size
  $rows += [pscustomobject]@{ Path = $full; Size = Format-Size $size; Status = $status }
}

if ($rows.Count -gt 0) { $rows | Format-Table -AutoSize } else { Write-Host 'Nothing to clean.' -ForegroundColor Green }
$verb = if ($DryRun) { 'Would free' } else { 'Freed' }
Write-Host ("{0}: {1}" -f $verb, (Format-Size $total)) -ForegroundColor Green
if ($DryRun) { Write-Host 'Dry run only. Run again without -DryRun to delete.' -ForegroundColor Yellow }
if ($Deep -and -not $DryRun) { Write-Host 'Reinstall dependencies with: cd mobile; npm install' -ForegroundColor Yellow }
