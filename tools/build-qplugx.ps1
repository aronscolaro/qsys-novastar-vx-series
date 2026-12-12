param(
  [string]$PluginToolDirectory = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$repository = "https://github.com/qsys-plugins/PluginEncryptionTool.git"
$pinnedCommit = "a3e0917ce61afb8d122bd17765027f712d514df7"
$expectedToolHash = "11F4D11029E0E4C8D47AC7EC2993148B01EB949D742589B6B5C9A3BA6C2BD03B"
$inputName = "NovaStar VX Series.qplug"
$outputName = "NovaStar VX Series.qplugx"

function Invoke-CheckedCommand {
  param(
    [Parameter(Mandatory = $true)][string]$Label,
    [Parameter(Mandatory = $true)][scriptblock]$Command
  )
  & $Command
  if ($LASTEXITCODE -ne 0) { throw "$Label failed with exit code $LASTEXITCODE" }
}

if ([string]::IsNullOrWhiteSpace($PluginToolDirectory)) {
  $toolRoot = Join-Path $env:LOCALAPPDATA (Join-Path "QSysPluginEncryptionTool" $pinnedCommit)
  $PluginToolDirectory = Join-Path $toolRoot "release"
  if (-not (Test-Path -LiteralPath $toolRoot)) {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
      throw "Git was not found. Install Git or pass -PluginToolDirectory with the official Q-SYS Plugin Encryption Tool release folder."
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $toolRoot) -Force | Out-Null
    Invoke-CheckedCommand "Clone Q-SYS Plugin Encryption Tool" { git clone $repository $toolRoot }
    Invoke-CheckedCommand "Checkout pinned encryption-tool commit" { git -C $toolRoot checkout --detach $pinnedCommit }
  }
}

$tool = Join-Path $PluginToolDirectory "plugin_tool_release.exe"
if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
  throw "Q-SYS Plugin Encryption Tool not found: $tool"
}

$actualToolHash = (Get-FileHash -LiteralPath $tool -Algorithm SHA256).Hash
if ($actualToolHash -ne $expectedToolHash) {
  throw "Unexpected Plugin Encryption Tool SHA-256. Expected $expectedToolHash, received $actualToolHash."
}

Push-Location $root
try {
  Invoke-CheckedCommand "Project checks" { npm run check }
  $inputFile = Join-Path $root (Join-Path "dist" $inputName)
  $outputFile = Join-Path $root (Join-Path "dist" $outputName)
  if (-not (Test-Path -LiteralPath $inputFile -PathType Leaf)) {
    throw "Input qplug was not generated: $inputFile"
  }

  Push-Location $PluginToolDirectory
  try {
    Invoke-CheckedCommand "Q-SYS plugin encryption" { & $tool encrypt $inputFile $outputFile }
  }
  finally {
    Pop-Location
  }

  if (-not (Test-Path -LiteralPath $outputFile -PathType Leaf)) {
    throw "Encrypted qplugx was not generated: $outputFile"
  }
  $outputBytes = [IO.File]::ReadAllBytes($outputFile)
  if ($outputBytes.Length -eq 0) { throw "Generated qplugx is empty." }

  $decoded = [Text.Encoding]::UTF8.GetString($outputBytes)
  if ($decoded.Contains("PluginInfo") -or
      $decoded.Contains("eaeb202d-477f-42f6-b0d5-afd856adca1a")) {
    throw "Generated qplugx still exposes plaintext plugin source markers."
  }

  try { $package = $decoded | ConvertFrom-Json }
  catch { throw "Generated qplugx is not valid JSON: $($_.Exception.Message)" }
  $propertyNames = @($package.PSObject.Properties.Name)
  $sortedPropertyNames = (($propertyNames | Sort-Object) -join ",")
  if ($sortedPropertyNames -ne "data,iv,key") {
    throw "Generated qplugx does not contain the expected key/iv/data envelope."
  }
  foreach ($name in @("key", "iv", "data")) {
    $value = $package.$name
    if ([string]::IsNullOrWhiteSpace($value)) { throw "Generated qplugx has an empty $name field." }
    try { $null = [Convert]::FromBase64String($value) }
    catch { throw "Generated qplugx field $name is not valid Base64." }
  }

  $inputHash = (Get-FileHash -LiteralPath $inputFile -Algorithm SHA256).Hash
  $outputHash = (Get-FileHash -LiteralPath $outputFile -Algorithm SHA256).Hash
  Write-Host "Generated: $outputFile"
  Write-Host "Bytes: $($outputBytes.Length)"
  Write-Host "Source qplug SHA-256: $inputHash"
  Write-Host "QPLUGX SHA-256: $outputHash"
  Write-Host "Encryption tool: 1.0.0.0 / $actualToolHash"
}
finally {
  Pop-Location
}
