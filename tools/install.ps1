param(
  [string]$PluginDirectory = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$artifactName = "NovaStar VX Series.qplug"
$legacyName = "NovaStar_VX600.qplug"

if ([string]::IsNullOrWhiteSpace($PluginDirectory)) {
  $documents = [Environment]::GetFolderPath("MyDocuments")
  $PluginDirectory = Join-Path $documents "QSC\Q-Sys Designer\Plugins"
}

function Invoke-CheckedCommand {
  param(
    [Parameter(Mandatory = $true)][string]$Label,
    [Parameter(Mandatory = $true)][scriptblock]$Command
  )
  & $Command
  if ($LASTEXITCODE -ne 0) {
    throw "$Label failed with exit code $LASTEXITCODE"
  }
}

Push-Location $root
try {
  if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
    throw "npm was not found in PATH. Install Node.js 18 or newer first."
  }

  Invoke-CheckedCommand "Build" { npm run build }
  Invoke-CheckedCommand "Tests" { npm test }
  Invoke-CheckedCommand "Artifact verification" { npm run verify }

  $source = Join-Path $root (Join-Path "dist" $artifactName)
  if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
    throw "Build artifact was not produced: $source"
  }

  New-Item -ItemType Directory -Path $PluginDirectory -Force | Out-Null
  $target = Join-Path $PluginDirectory $artifactName
  $temporaryTarget = "$target.installing"
  $legacy = Join-Path $PluginDirectory $legacyName
  $legacyHashBefore = $null
  if (Test-Path -LiteralPath $legacy -PathType Leaf) {
    $legacyHashBefore = (Get-FileHash -LiteralPath $legacy -Algorithm SHA256).Hash
  }

  try {
    Copy-Item -LiteralPath $source -Destination $temporaryTarget -Force
    $sourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
    $temporaryHash = (Get-FileHash -LiteralPath $temporaryTarget -Algorithm SHA256).Hash
    if ($sourceHash -ne $temporaryHash) {
      throw "Staged plugin hash does not match the build artifact."
    }
    Move-Item -LiteralPath $temporaryTarget -Destination $target -Force
  }
  finally {
    if (Test-Path -LiteralPath $temporaryTarget) {
      Remove-Item -LiteralPath $temporaryTarget -Force
    }
  }

  $targetHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
  if ($sourceHash -ne $targetHash) {
    throw "Installed plugin hash does not match the build artifact."
  }

  if ($legacyHashBefore) {
    $legacyHashAfter = (Get-FileHash -LiteralPath $legacy -Algorithm SHA256).Hash
    if ($legacyHashBefore -ne $legacyHashAfter) {
      throw "Safety check failed: $legacyName was modified."
    }
    Write-Host "Preserved legacy plugin: $legacy"
  }

  Write-Host "Installed: $target"
  Write-Host "SHA-256: $targetHash"
  if (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match "Q-SYS|QSys" }) {
    Write-Warning "Q-SYS Designer is running. Restart it before loading the plugin."
  }
}
finally {
  Pop-Location
}

