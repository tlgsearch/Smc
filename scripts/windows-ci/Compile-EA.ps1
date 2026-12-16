$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$build = Join-Path $repo "build/mt5"
New-Item -ItemType Directory -Force -Path $build | Out-Null

$editor = $env:METAEDITOR_PATH
$terminal = $env:MT5_TERMINAL_PATH
$install = $env:MT5_INSTALL_PATH
if (-not $editor -or -not (Test-Path $editor)) { throw "METAEDITOR_PATH is missing or invalid." }
if (-not $terminal -or -not (Test-Path $terminal)) { throw "MT5_TERMINAL_PATH is missing or invalid." }
if (-not $install -or -not (Test-Path $install)) { throw "MT5_INSTALL_PATH is missing or invalid." }

# Start MT5 once in portable mode so it creates/initializes its own data tree.
# This is a disposable GitHub-hosted runner; no broker account is configured.
$portableInclude = Join-Path $install "MQL5/Include"
$portableTrade = Join-Path $portableInclude "Trade/Trade.mqh"
if (-not (Test-Path $portableTrade)) {
  Write-Host "Initializing the terminal's portable data environment..."
  $terminalProcess = Start-Process -FilePath $terminal -ArgumentList "/portable" -PassThru
  try {
    $deadline = (Get-Date).AddSeconds(45)
    do {
      Start-Sleep -Seconds 3
      if (Test-Path $portableTrade) { break }
      $terminalProcess.Refresh()
    } while ((Get-Date) -lt $deadline -and -not $terminalProcess.HasExited)
  }
  finally {
    if (-not $terminalProcess.HasExited) {
      Stop-Process -Id $terminalProcess.Id -Force -ErrorAction SilentlyContinue
    }
  }
}

# Some unattended MT5 installers place the standard MQL5 libraries in the
# roaming terminal data directory rather than beside terminal64.exe. Reuse
# the real MetaQuotes library; never create a stub or alter EA trade logic.
if (-not (Test-Path $portableTrade)) {
  $candidates = @()
  foreach ($base in @(
    (Join-Path $env:APPDATA "MetaQuotes/Terminal"),
    (Join-Path $env:LOCALAPPDATA "MetaQuotes/Terminal"),
    $install
  )) {
    if (Test-Path $base) {
      $candidates += Get-ChildItem -Path $base -Filter "Trade.mqh" -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match "[\\/]MQL5[\\/]Include[\\/]Trade[\\/]Trade\.mqh$" }
    }
  }
  $library = $candidates | Select-Object -First 1
  if ($library) {
    $includeRoot = Split-Path -Parent (Split-Path -Parent $library.FullName)
    New-Item -ItemType Directory -Force -Path $portableInclude | Out-Null
    Copy-Item -Path (Join-Path $includeRoot "*") -Destination $portableInclude -Recurse -Force
    Write-Host "Copied the installed MetaQuotes MQL5 Include library from $includeRoot"
  }
}

if (-not (Test-Path $portableTrade)) {
  $searched = @(
    (Join-Path $install "MQL5/Include"),
    (Join-Path $env:APPDATA "MetaQuotes/Terminal"),
    (Join-Path $env:LOCALAPPDATA "MetaQuotes/Terminal")
  )
  throw "MT5 standard library is unavailable: Trade.mqh was not found after terminal initialization. Searched: $($searched -join '; '). Refusing to compile against a stub."
}

# Force MetaEditor to use the same portable data tree initialized above.
$env:MT5_DATA_PATH = $install
$source = Join-Path $repo "SMC_OrderBlock_EA.mq5"
$log = Join-Path $build "metaeditor-compile.log"
$destination = Join-Path $build "SMC_OrderBlock_EA.ex5"
if (Test-Path $destination) { Remove-Item $destination -Force }
if (Test-Path $log) { Remove-Item $log -Force }

Write-Host "Using standard library: $portableTrade"
Write-Host "Compiling $source"
$p = Start-Process -FilePath $editor -ArgumentList @("/portable", "/compile:$source", "/log:$log") -Wait -PassThru
Start-Sleep -Seconds 2
if (-not (Test-Path $log)) { throw "MetaEditor did not produce a compile log. Check terminal initialization and permissions." }
$logText = Get-Content $log -Raw
$logText | Write-Host
if ($logText -match "(?im)\\b[1-9][0-9]*\\s+errors?\\b") { throw "MetaEditor reported compilation errors." }
if ($logText -notmatch "(?im)0\\s+errors?") { throw "Could not confirm zero MetaEditor compilation errors." }

$sourceEx5 = [System.IO.Path]::ChangeExtension($source, ".ex5")
if (-not (Test-Path $sourceEx5)) { throw "Compiled EX5 was not created: $sourceEx5" }
Copy-Item $sourceEx5 $destination -Force
Write-Host "PASS: compiled EX5 copied to $destination"
Write-Host "MetaEditor process exit code: $($p.ExitCode)"
