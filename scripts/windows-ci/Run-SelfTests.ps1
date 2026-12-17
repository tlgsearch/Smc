# CI trigger: validate the repository's configured MT5 demo environment secrets.
$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$terminal = $env:MT5_TERMINAL_PATH
$data = $env:MT5_DATA_PATH
$install = $env:MT5_INSTALL_PATH

# The self-test harness runs synthetic, deterministic checks. Use the repository's
# established XAUUSD test symbol only to bootstrap the MT5 Strategy Tester; do
# not require EURUSD history or deep market history for the deterministic suite.
$symbol = $env:SMC_GOLD_TEST_SYMBOL
if ([string]::IsNullOrWhiteSpace($symbol)) { $symbol = "XAUUSD" }
if ($symbol -notmatch "^[A-Za-z0-9._-]{3,32}$") { throw "Invalid self-test symbol '$symbol'." }
$fromDate = "2025.05.27"
$toDate = "2025.06.03"

if (-not $terminal -or -not (Test-Path $terminal)) { throw "MT5_TERMINAL_PATH is missing or invalid." }
if (-not $data -or -not (Test-Path $data)) { throw "Set MT5_DATA_PATH to the active MT5 portable data directory." }
if (-not $install -or -not (Test-Path $install)) { throw "MT5_INSTALL_PATH is missing or invalid." }

# MT5 Strategy Tester uses a dedicated DEMO login. Trading remains disabled in
# the test preset; these credentials are not used to place chart or live trades.
$demoLogin = $env:SMC_MT5_DEMO_LOGIN
$demoPassword = $env:SMC_MT5_DEMO_PASSWORD
$demoServer = $env:SMC_MT5_DEMO_SERVER
if (-not $demoLogin -or $demoLogin -notmatch "^\d+$" -or -not $demoPassword -or -not $demoServer) {
  throw "Missing demo-account configuration. Add GitHub Actions secrets SMC_MT5_DEMO_LOGIN, SMC_MT5_DEMO_PASSWORD, and SMC_MT5_DEMO_SERVER for a dedicated DEMO account. Do not use a live account."
}

# Compile-EA.ps1 writes the verified EX5 into build/mt5.
$sourceEx5 = Join-Path $repo "build/mt5/SMC_OrderBlock_EA.ex5"
if (-not (Test-Path $sourceEx5)) { throw "Compiled EA not found at $sourceEx5. Compile the EA before running self-tests." }

$experts = Join-Path $data "MQL5/Experts"
New-Item -ItemType Directory -Force -Path $experts | Out-Null
Copy-Item $sourceEx5 (Join-Path $experts "SMC_OrderBlock_EA.ex5") -Force

$reports = Join-Path $repo "build/mt5/reports"
New-Item -ItemType Directory -Force -Path $reports | Out-Null
$report = Join-Path $reports "smc-selftest"
$ini = Join-Path $reports "smc-selftest.ini"
$started = Get-Date

# MT5 reads the active account from config/common.ini, not Tester/Login.
# This file exists only on the ephemeral GitHub-hosted runner and is never uploaded.
$configDir = Join-Path $data "config"
New-Item -ItemType Directory -Force -Path $configDir | Out-Null
$commonIni = Join-Path $configDir "common.ini"
$commonContent = "[Common]`r`nLogin=$demoLogin`r`nServer=$demoServer`r`nPassword=$demoPassword`r`n"
[System.IO.File]::WriteAllText($commonIni, $commonContent, [System.Text.UTF8Encoding]::new($false))

# Synthetic unit checks are the pass/fail gate. The CopyRates-based real-market
# parity checks are covered separately by the XAUUSD historical workflows.
@"
[Tester]
Expert=SMC_OrderBlock_EA.ex5
Symbol=$symbol
Period=H1
Model=1
ExecutionMode=0
Optimization=0
FromDate=$fromDate
ToDate=$toDate
ForwardMode=0
Deposit=10000
Currency=USD
Leverage=100
Visual=0
UseLocal=1
UseRemote=0
UseCloud=0
Report=$report
ReplaceReport=1
ShutdownTerminal=1
[TesterInputs]
InpEnableTrading=false
InpRunSelfTest=true
InpSelfTestBars=0
InpEnableCISD=true
InpConnEnable=true
InpTrendFilter=false
InpConnMitigationStops=false
"@ | Set-Content -Path $ini -Encoding ASCII

Write-Host "Running deterministic MT5 self-tests on $symbol H1 ($fromDate-$toDate)."
Write-Host "Trading is disabled; market-data parity checks are intentionally excluded from this deterministic pass."
$p = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$ini") -PassThru
if (-not $p.WaitForExit(600000)) {
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
  throw "MT5 deterministic self-test did not finish within 10 minutes."
}
$p.Refresh()

# MT5 stores tester agent logs separately from the terminal's portable data tree.
$logRoots = @(
  (Join-Path $data "Tester"),
  (Join-Path $install "Tester"),
  (Join-Path $data "MQL5/Logs"),
  (Join-Path $env:APPDATA "MetaQuotes/Tester"),
  (Join-Path $env:APPDATA "MetaQuotes/Terminal")
) | Where-Object { Test-Path $_ }
$logs = @()
foreach ($root in $logRoots) {
  $logs += Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $started.AddMinutes(-2) }
}
$logs = $logs | Sort-Object FullName -Unique
if (-not $logs) { throw "No fresh MT5 tester/terminal logs were produced. Tester may not have started or history was unavailable." }
$combined = ($logs | ForEach-Object { "===== $($_.FullName) =====" + [Environment]::NewLine + (Get-Content $_.FullName -Raw) }) -join [Environment]::NewLine
$combined | Set-Content (Join-Path $reports "combined-selftest.log")
$combined | Write-Host

# Required synthetic suites must pass. Optional real-data checks may log SKIP because they are intentionally excluded here.
$required = @(
  @{ Name = "Order Block"; Pattern = "\[SMC-OB\]\[TEST\].*ALL PASSED" },
  @{ Name = "CISD"; Pattern = "\[SMC-CISD\]\[TEST\].*ALL PASSED" },
  @{ Name = "Connection"; Pattern = "\[SMC-CONN\]\[TEST\].*PASSED.*[0-9]+ checks passed, 0 failed" },
  @{ Name = "CISD panel wiring"; Pattern = "\[SMC-CISD\]\[TEST\] Panel wiring ALL PASSED" },
  @{ Name = "Connection panel wiring"; Pattern = "\[SMC-CONN\]\[TEST\] panel wiring ALL PASSED" },
  @{ Name = "Phase 3 trade-management calculations"; Pattern = "\[SMC-TRADE\]\[TEST\] Phase 3 management calculations PASSED" },
  @{ Name = "Phase 4 confidence classification and optional gate"; Pattern = "\[SMC-SCORE\]\[TEST\] Phase 4 confidence classification and optional gate PASSED" }
)
foreach ($suite in $required) {
  if ($combined -notmatch $suite.Pattern) { throw "$($suite.Name) self-test did not produce its required passing summary. Check combined-selftest.log." }
}
if ($combined -match "\[SMC-(OB|CISD|CONN)\]\[TEST\]\s+(FAIL\b|.*\bFAILURES\b)") {
  throw "One or more SMC self-tests reported failures. Inspect combined-selftest.log."
}
if ($p.ExitCode -ne 0) { throw "MT5 terminal exited with code $($p.ExitCode)." }
Write-Host "PASS: Order Block, CISD, connection, Phase 3 management and Phase 4 confidence self-tests completed with zero failures."
