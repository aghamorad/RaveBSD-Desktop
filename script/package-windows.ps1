$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$root = (Get-Location).Path
$nodeVersion = (Get-Content runtime-node.txt -Raw).Trim()
[xml]$plist = Get-Content RaveBSD/Info.plist -Raw
$version = $plist.SelectSingleNode('//key[text()="CFBundleShortVersionString"]/following-sibling::*[1]').InnerText
$finalZip = Join-Path $root "Distribution/RaveBSD-$version-windows-x64.zip"
if ([IO.File]::Exists($finalZip)) { throw "Refusing to overwrite an existing Windows candidate: $finalZip" }
$archiveName = "node-v$nodeVersion-win-x64.zip"
$work = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
New-Item -ItemType Directory $work | Out-Null
try {
  $archive = Join-Path $work $archiveName
  Invoke-WebRequest -Uri "https://nodejs.org/dist/v$nodeVersion/$archiveName" -OutFile $archive
  $expected = Get-Content runtime-node-sha256.txt | Where-Object { $_.EndsWith("  $archiveName") }
  if (-not $expected -or (Get-FileHash $archive -Algorithm SHA256).Hash -ne ($expected -split '\s+')[0]) {
    throw 'Official Node.js archive SHA-256 mismatch.'
  }
  Expand-Archive $archive -DestinationPath $work
  $package = Join-Path $work RaveBSD
  New-Item -ItemType Directory "$package/runtime","$package/engine","$package/notices" | Out-Null
  Copy-Item "$work/node-v$nodeVersion-win-x64/node.exe" "$package/runtime"
  Copy-Item "$work/node-v$nodeVersion-win-x64/LICENSE" "$package/notices/Node-LICENSE.txt"
  Copy-Item LICENSE "$package/notices/RaveBSD-LICENSE.txt"
  Copy-Item desktop/Windows.txt,desktop/windows-launcher.mjs,'desktop/Start RaveBSD.cmd' $package
  & "$package/runtime/node.exe" "$root/script/stage-engine.mjs" "$package/engine"
  if ($LASTEXITCODE -ne 0) { throw 'Reviewed engine staging failed.' }
  Push-Location "$package/engine"
  try {
    npm.cmd ci --include=optional --ignore-scripts --no-audit --no-fund --bin-links=false
    if ($LASTEXITCODE -ne 0) { throw 'Locked dependency restore failed.' }
    & "$package/runtime/node.exe" -e "require('playwright');require('playwright-core')"
    if ($LASTEXITCODE -ne 0) { throw 'Packaged runtime dependencies are incomplete.' }
  } finally { Pop-Location }
  New-Item -ItemType Directory -Force Distribution | Out-Null
  $stagedZip = Join-Path "$root/Distribution" ('.ravebsd-stage-' + [guid]::NewGuid().ToString() + '.zip')
  try {
    Compress-Archive -Path $package -DestinationPath $stagedZip
    [IO.File]::Move($stagedZip, $finalZip)
  } finally { Remove-Item -LiteralPath $stagedZip -Force -ErrorAction SilentlyContinue }
} finally {
  Remove-Item -Recurse -Force $work
}
