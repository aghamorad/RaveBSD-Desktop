$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
[xml]$plist = Get-Content RaveBSD/Info.plist -Raw
$version = $plist.SelectSingleNode('//key[text()="CFBundleShortVersionString"]/following-sibling::*[1]').InnerText
$archive = Get-Item -LiteralPath "Distribution/RaveBSD-$version-windows-x64.zip"
if (-not $archive) { throw 'Windows release ZIP is missing.' }
$work = Join-Path ([IO.Path]::GetTempPath()) ('RaveBSD smoke ' + [guid]::NewGuid())
New-Item -ItemType Directory $work | Out-Null
$process = $null
$originalLocalData = $env:LOCALAPPDATA
try {
  $checked = Join-Path $work 'tested.zip'
  Copy-Item -LiteralPath $archive.FullName -Destination $checked
  $testedHash = (Get-FileHash $checked -Algorithm SHA256).Hash.ToLowerInvariant()
  Expand-Archive $checked -DestinationPath $work
  $package = Join-Path $work RaveBSD
  $env:LOCALAPPDATA = Join-Path $work 'Fresh User Data'
  $log = Join-Path $work stdout.txt
  $err = Join-Path $work stderr.txt
  $process = Start-Process cmd.exe -ArgumentList ('/d /s /c ""' + $package + '\Start RaveBSD.cmd" --no-open"') -PassThru -RedirectStandardOutput $log -RedirectStandardError $err
  $match = $null
  for ($i = 0; $i -lt 100; $i++) {
    $process.Refresh()
    if ($process.HasExited) { throw 'Windows launcher quit before readiness.' }
    $line = Select-String -Path $log -Pattern '^RaveBSD is ready: (http://127\.0\.0\.1:\d+/)$' | Select-Object -First 1
    if ($line) { $match = $line.Matches[0].Groups[1].Value; break }
    Start-Sleep -Milliseconds 300
  }
  if (-not $match) { throw 'Could not get an address from the Windows launcher.' }
  $health = Invoke-WebRequest -UseBasicParsing -Uri ($match + 'health') -TimeoutSec 5
  $page = Invoke-WebRequest -UseBasicParsing -Uri $match -TimeoutSec 5
  if ($health.StatusCode -ne 200 -or $page.StatusCode -ne 200 -or $page.Content -notmatch 'RaveBSD') {
    throw 'Packaged Windows runtime failed health or homepage smoke test.'
  }
  if (-not (Test-Path (Join-Path $env:LOCALAPPDATA 'RaveBSD/runtime-data'))) {
    throw 'Packaged Windows runtime did not create its isolated data folder.'
  }
  $receipt = "$($archive.FullName).smoke.sha256"
  $hash = (Get-FileHash $archive.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($hash -cne $testedHash) { throw 'Windows candidate changed during smoke check.' }
  Set-Content -Encoding ascii -LiteralPath $receipt -Value "$hash  $($archive.Name)"
  Write-Host 'PASS: extracted ZIP from a path with spaces, started .cmd with bundled node.exe, got loopback /health and home page, isolated user data.'
} finally {
  if ($process -and -not $process.HasExited) { taskkill.exe /PID $process.Id /T /F | Out-Host }
  $env:LOCALAPPDATA = $originalLocalData
  Start-Sleep -Milliseconds 400
  Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
