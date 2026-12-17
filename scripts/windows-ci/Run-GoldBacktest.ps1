# XAUUSD historical Strategy Tester validation.
# Orders are simulated by MT5 Strategy Tester only; no live chart is started.
$ErrorActionPreference = "Stop"

$repo = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$terminal = $env:MT5_TERMINAL_PATH
$data = $env:MT5_DATA_PATH
$install = $env:MT5_INSTALL_PATH

if (-not $terminal -or -not (Test-Path $terminal)) { throw "MT5_TERMINAL_PATH is missing or invalid." }
if (-not $data -or -not (Test-Path $data)) { throw "MT5_DATA_PATH is missing or invalid." }
if (-not $install -or -not (Test-Path $install)) { throw "MT5_INSTALL_PATH is missing or invalid." }

$demoLogin = $env:SMC_MT5_DEMO_LOGIN
$demoPassword = $env:SMC_MT5_DEMO_PASSWORD
$demoServer = $env:SMC_MT5_DEMO_SERVER
if (-not $demoLogin -or $demoLogin -notmatch "^\d+$" -or -not $demoPassword -or -not $demoServer) {
  throw "Missing dedicated DEMO account secrets. Configure SMC_MT5_DEMO_LOGIN, SMC_MT5_DEMO_PASSWORD and SMC_MT5_DEMO_SERVER. Never use live-account credentials."
}

$symbol = $env:SMC_GOLD_TEST_SYMBOL
if ([string]::IsNullOrWhiteSpace($symbol)) { $symbol = "XAUUSD" }
if ($symbol -notmatch "^[A-Za-z0-9._-]{3,32}$") { throw "Invalid tester symbol '$symbol'." }

$fromDate = "2023.10.01"
$toDate = "2026.12.15"
$fromParsed = [datetime]::ParseExact($fromDate, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
$toParsed = [datetime]::ParseExact($toDate, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
if ($fromParsed -ge $toParsed) { throw "Gold tester date range is invalid." }

$sourceEx5 = Join-Path $repo "build/mt5/SMC_OrderBlock_EA.ex5"
if (-not (Test-Path $sourceEx5)) { throw "Compiled EA not found at $sourceEx5." }
$experts = Join-Path $data "MQL5/Experts"
New-Item -ItemType Directory -Force -Path $experts | Out-Null
Copy-Item $sourceEx5 (Join-Path $experts "SMC_OrderBlock_EA.ex5") -Force

$preset = Join-Path $repo "presets/Best set/H1M5_Gold_Swing4.set"
if (-not (Test-Path $preset)) { throw "Gold preset not found: $preset" }

# Preserve the checked-in Gold preset, pinning only safety-critical test settings.
$inputValues = [ordered]@{}
foreach ($line in Get-Content -Path $preset) {
  if ($line -match '^\s*(Inp[A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') {
    $inputValues[$Matches[1]] = $Matches[2]
  }
}
$requiredOverrides = [ordered]@{
  InpTimeframePair = "1"
  InpEnableTrading = "true"
  InpLots = "0.01"
  InpRiskPercentMode = "false"
  InpRunSelfTest = "false"
  InpCapitalGuards = "true"
  InpGuardDailyLoss = "2.0"
  InpGuardWeeklyLoss = "4.0"
  InpGuardMaxConsec = "5"
  InpGuardEquityStop = "12.0"
  InpGuardSpreadPctOfR = "3.0"
  InpGuardVolSpike = "0.0"
  InpShowControlPanel = "false"
  InpApplyTheme = "false"
  InpEntryAlert = "false"
  InpConfidenceLog = "true"
  InpConfidenceFile = "SMC_Confidence_v2.csv"
  InpResultFile = "SMC_Results_v3.csv"
  InpConfidenceMinScoreEnabled = "false"
}
foreach ($key in $requiredOverrides.Keys) { $inputValues[$key] = $requiredOverrides[$key] }
foreach ($key in @("InpTimeframePair","InpEnableTrading","InpLots","InpRiskPercentMode","InpRunSelfTest","InpCapitalGuards","InpGuardDailyLoss","InpGuardWeeklyLoss","InpGuardMaxConsec","InpGuardEquityStop","InpGuardSpreadPctOfR")) {
  if (-not $inputValues.Contains($key)) { throw "Gold preset/test configuration is missing required input $key." }
}

$reports = Join-Path $repo "build/mt5/reports"
New-Item -ItemType Directory -Force -Path $reports | Out-Null
$commonFiles = Join-Path $env:APPDATA "MetaQuotes/Terminal/Common/Files"
New-Item -ItemType Directory -Force -Path $commonFiles | Out-Null
$phase4ResultJournal = Join-Path $commonFiles "SMC_Results_v3.csv"
$phase4ConfidenceJournal = Join-Path $commonFiles "SMC_Confidence_v2.csv"
$phase4Analyzer = Join-Path $repo "research/phase4_confidence_analysis.py"
if (-not (Test-Path $phase4Analyzer)) { throw "Phase 4 confidence analyser not found: $phase4Analyzer" }

function Clear-Phase4Journals {
  foreach ($file in @($phase4ResultJournal, $phase4ConfidenceJournal)) {
    if (Test-Path $file) { Remove-Item -Path $file -Force }
  }
}

function Export-Phase4Report {
  param([string]$Label, [string]$DirectoryName)
  if (-not (Test-Path $phase4ResultJournal) -or (Get-Item $phase4ResultJournal).Length -le 0) {
    throw "$Label did not produce a non-empty $([IO.Path]::GetFileName($phase4ResultJournal)) trade journal."
  }
  $destination = Join-Path $reports $DirectoryName
  New-Item -ItemType Directory -Force -Path $destination | Out-Null
  $journalCopy = Join-Path $destination "SMC_Results_v3.csv"
  Copy-Item $phase4ResultJournal $journalCopy -Force
  $output = Join-Path $destination "analysis"
  & python $phase4Analyzer $journalCopy --output-dir $output
  if ($LASTEXITCODE -ne 0) { throw "Phase 4 confidence analysis failed for $Label (exit $LASTEXITCODE)." }
  if (-not (Test-Path (Join-Path $output "phase4-confidence-summary.md"))) {
    throw "Phase 4 confidence report was not created for $Label."
  }
  Write-Host "PASS: Phase 4 confidence analysis produced $Label report at $output."
}

$reportBase = Join-Path $reports "xauusd-gold-swing4-backtest"
$ini = Join-Path $reports "xauusd-gold-swing4-backtest.ini"

# Credentials are held only in the disposable runner's MT5 data directory.
$configDir = Join-Path $data "config"
New-Item -ItemType Directory -Force -Path $configDir | Out-Null
$commonIni = Join-Path $configDir "common.ini"
$commonLines = @("[Common]", ("Login=" + $demoLogin), ("Server=" + $demoServer), ("Password=" + $demoPassword))
[System.IO.File]::WriteAllText($commonIni, ($commonLines -join [Environment]::NewLine), [System.Text.UTF8Encoding]::new($false))

$testerInputLines = foreach ($key in $inputValues.Keys) { "$key=$($inputValues[$key])" }
$iniLines = @(
  "[Tester]",
  "Expert=SMC_OrderBlock_EA.ex5",
  ("Symbol=" + $symbol),
  "Period=H1",
  "Model=4",
  "ExecutionMode=0",
  "Optimization=0",
  ("FromDate=" + $fromDate),
  ("ToDate=" + $toDate),
  "ForwardMode=0",
  "Deposit=10000",
  "Currency=USD",
  "Leverage=100",
  "Visual=0",
  "UseLocal=1",
  "UseRemote=0",
  "UseCloud=0",
  ("Report=" + $reportBase),
  "ReplaceReport=1",
  "ShutdownTerminal=1",
  "[TesterInputs]"
) + $testerInputLines
Set-Content -Path $ini -Value $iniLines -Encoding ASCII

$logRoots = @(
  (Join-Path $data "Tester"),
  (Join-Path $install "Tester"),
  (Join-Path $data "MQL5/Logs"),
  (Join-Path $env:APPDATA "MetaQuotes/Tester"),
  (Join-Path $env:APPDATA "MetaQuotes/Terminal")
) | Where-Object { $_ -and (Test-Path $_) }

function Get-TesterJournalText {
  param([datetime]$Started, [hashtable]$PriorLineCounts = @{})
  $files = @()
  foreach ($root in $logRoots) {
    $files += Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue |
      Where-Object { $_.LastWriteTime -ge $Started.AddMinutes(-2) }
  }
  $files = @($files | Sort-Object FullName -Unique)
  if ($files.Count -eq 0) { throw "No fresh MT5 tester journal was produced." }

  # Prefer the tester Agent journal. Tester/logs contains a duplicate copy.
  $agentFiles = @($files | Where-Object { $_.FullName -match '[\\/]Tester[\\/]Agent-[^\\/]+[\\/]logs[\\/]' })
  if ($agentFiles.Count -gt 0) { $files = $agentFiles }

  $parts = foreach ($file in $files) {
    $allLines = @(Get-Content $file.FullName)
    $skip = 0
    if ($PriorLineCounts.ContainsKey($file.FullName)) {
      $skip = [int]$PriorLineCounts[$file.FullName]
    }
    if ($skip -lt $allLines.Count) {
      "===== $($file.FullName) ====="
      $allLines | Select-Object -Skip $skip
    }
  }
  $result = $parts -join [Environment]::NewLine
  if ([string]::IsNullOrWhiteSpace($result)) { throw "MT5 tester produced no new journal lines." }
  return $result
}

function Get-TesterSummary {
  param([string]$Journal, [string]$Label)
  $pattern = '\[TESTER_STATS\]\s+profit=([-+]?\d+(?:\.\d+)?)\s+trades=(\d+)\s+winrate=([-+]?\d+(?:\.\d+)?)\s+pf=([-+]?\d+(?:\.\d+)?)\s+rf=([-+]?\d+(?:\.\d+)?)\s+dd=([-+]?\d+(?:\.\d+)?)\s+ddpc=([-+]?\d+(?:\.\d+)?)'
  $matches = [regex]::Matches($Journal, $pattern)
  if ($matches.Count -lt 1) { throw "$Label produced no [TESTER_STATS] summary." }
  $m = $matches[$matches.Count - 1]
  return [pscustomobject]@{
    Profit = [double]::Parse($m.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
    Trades = [int]::Parse($m.Groups[2].Value, [Globalization.CultureInfo]::InvariantCulture)
    WinRate = [double]::Parse($m.Groups[3].Value, [Globalization.CultureInfo]::InvariantCulture)
    ProfitFactor = [double]::Parse($m.Groups[4].Value, [Globalization.CultureInfo]::InvariantCulture)
    Drawdown = [double]::Parse($m.Groups[6].Value, [Globalization.CultureInfo]::InvariantCulture)
    DrawdownPct = [double]::Parse($m.Groups[7].Value, [Globalization.CultureInfo]::InvariantCulture)
  }
}

function Assert-TradeEvidence {
  param([string]$Journal, [string]$Label, [int]$TesterTrades)
  $lines = @($Journal -split '\r?\n')
  $confirmed = @($lines | Where-Object { $_ -match '\[SMC-TRADE\]\s+confirmed:' })
  $dealIds = @($confirmed | ForEach-Object {
    if ($_ -match '\(deal\s+(\d+)\)') { $Matches[1] }
  } | Sort-Object -Unique)
  $withSLTP = @($confirmed | Where-Object { $_ -match '\bsl\s+-?\d+(?:\.\d+)?\s+tp\s+-?\d+(?:\.\d+)?' }).Count
  $fixedLot = @($lines | Where-Object { $_ -match '\[SMC-TRADE\]\s+fixed volume 0\.0100 lots; estimated account-currency loss at SL' }).Count

  if ($TesterTrades -lt 1 -or $dealIds.Count -lt 1) {
    throw "$Label completed without confirmed simulated entries (tester trades=$TesterTrades, confirmed entries=$($dealIds.Count)). Treat as inconclusive."
  }
  if ($withSLTP -lt $dealIds.Count) {
    throw "$Label is missing SL/TP evidence on one or more confirmed entries (confirmed=$($dealIds.Count), with SL/TP=$withSLTP)."
  }
  if ($fixedLot -lt $dealIds.Count) {
    throw "$Label is missing 0.01-lot sizing evidence on one or more confirmed entries (confirmed=$($dealIds.Count), sizing confirmations=$fixedLot)."
  }
  return [pscustomobject]@{ Entries = $dealIds.Count; WithSLTP = $withSLTP; FixedLot = $fixedLot }
}

# PASS 1: broad available XAUUSD historical interval. Earlier portions can be
# modelled with generated ticks where the broker has no real tick history.
Clear-Phase4Journals
Write-Host "Starting full-period historical Strategy Tester: $symbol H1, $fromDate through $toDate."
Write-Host "Gold Swing 4 preset; fixed 0.01 lots; 1:1 target; capital protection enabled."
Write-Host "Phase 4 score-floor gate OFF; score, BUY/SELL, session, volatility and trend context will be journalled."
Write-Host "All trading is simulated inside Strategy Tester; no broker order is sent."
$started = Get-Date
$process = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$ini") -Wait -PassThru
$combined = Get-TesterJournalText -Started $started
$combinedPath = Join-Path $reports "combined-xauusd-gold-backtest.log"
$combined | Set-Content -Path $combinedPath
$fullStats = Get-TesterSummary -Journal $combined -Label "Full-period XAUUSD run"
$fullEvidence = Assert-TradeEvidence -Journal $combined -Label "Full-period XAUUSD run" -TesterTrades $fullStats.Trades
if ($process.ExitCode -ne 0) { throw "Full-period XAUUSD Strategy Tester exited with code $($process.ExitCode)." }
if ($combined -notmatch '(?i)Test passed in') { throw "MT5 did not log a completed full-period XAUUSD tester pass." }
if ($combined -notmatch '\[SMC-GUARD\]\s+capital protection ON') { throw "Full-period Gold test did not confirm capital-protection initialization." }

Write-Host "Full-period XAUUSD summary: profit=$($fullStats.Profit) trades=$($fullStats.Trades) winrate=$($fullStats.WinRate)% PF=$($fullStats.ProfitFactor) equityDD=$($fullStats.Drawdown) ($($fullStats.DrawdownPct)%)."
Write-Host "Unique confirmed entries=$($fullEvidence.Entries); entries with SL+TP=$($fullEvidence.WithSLTP); 0.01-lot sizing confirmations=$($fullEvidence.FixedLot)."
Export-Phase4Report -Label "full-period XAUUSD" -DirectoryName "phase4-confidence-full-period"

# Identify the broker's actual tick-history dates from MT5's tester journal.
$tickPattern = 'Ticks\s+' + [regex]::Escape($symbol) + ':\s+history ticks synchronized from (\d{4}\.\d{2}\.\d{2}) to (\d{4}\.\d{2}\.\d{2})'
$tickMatch = [regex]::Match($combined, $tickPattern)
if (-not $tickMatch.Success) {
  throw "MT5 did not log the broker's actual $symbol tick-history date range; strict real-tick test cannot be configured safely."
}
$tickFrom = [datetime]::ParseExact($tickMatch.Groups[1].Value, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
$tickTo = [datetime]::ParseExact($tickMatch.Groups[2].Value, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
if ($tickFrom -lt $fromParsed -or $tickTo -gt $toParsed -or $tickFrom -ge $tickTo) {
  throw "Broker tick-history window $($tickFrom.ToString('yyyy.MM.dd'))-$($tickTo.ToString('yyyy.MM.dd')) is outside the configured Gold test interval."
}

# PASS 2: restrict tester dates to the synchronized broker tick-history window.
$strictReportBase = Join-Path $reports "xauusd-real-ticks-backtest"
$strictIni = Join-Path $reports "xauusd-real-ticks-backtest.ini"
$strictIniLines = @($iniLines | ForEach-Object {
  if ($_ -like "FromDate=*") { "FromDate=$($tickFrom.ToString('yyyy.MM.dd'))" }
  elseif ($_ -like "ToDate=*") { "ToDate=$($tickTo.ToString('yyyy.MM.dd'))" }
  elseif ($_ -like "Report=*") { "Report=$strictReportBase" }
  else { $_ }
})
Set-Content -Path $strictIni -Value $strictIniLines -Encoding ASCII

# Record existing journal line counts to isolate the second run if the Agent
# appends it to the same date-named log file.
$priorLineCounts = @{}
foreach ($root in $logRoots) {
  Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue | ForEach-Object {
    $priorLineCounts[$_.FullName] = (Get-Content $_.FullName).Count
  }
}

Clear-Phase4Journals
Write-Host "Starting XAUUSD real-tick-window test: $symbol H1, $($tickFrom.ToString('yyyy.MM.dd')) through $($tickTo.ToString('yyyy.MM.dd'))."
$strictStarted = Get-Date
$strictProcess = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$strictIni") -Wait -PassThru
$strictCombined = Get-TesterJournalText -Started $strictStarted -PriorLineCounts $priorLineCounts
$strictCombinedPath = Join-Path $reports "combined-xauusd-real-ticks-backtest.log"
$strictCombined | Set-Content -Path $strictCombinedPath

$strictStats = Get-TesterSummary -Journal $strictCombined -Label "Real-tick-window XAUUSD run"
$strictEvidence = Assert-TradeEvidence -Journal $strictCombined -Label "Strict real-tick XAUUSD run" -TesterTrades $strictStats.Trades
if ($strictProcess.ExitCode -ne 0) { throw "Real-tick-window XAUUSD tester exited with code $($strictProcess.ExitCode)." }
if ($strictCombined -notmatch '(?i)Test passed in') { throw "Real-tick-window XAUUSD tester did not log a completed test." }
if ($strictCombined -notmatch ([regex]::Escape("$symbol,H1") + '.*generating based on real ticks')) {
  throw "Real-tick-window XAUUSD tester did not confirm the real-tick modelling mode."
}
$expectedDates = "from {0} 00:00 to {1} 00:00" -f $tickFrom.ToString('yyyy.MM.dd'), $tickTo.ToString('yyyy.MM.dd')
$testStartLine = @($strictCombined -split '\r?\n' | Where-Object {
  $_.Contains("$symbol,H1: testing of Experts") -and $_.Contains($expectedDates)
})
if ($testStartLine.Count -lt 1) {
  throw "Real-tick-window XAUUSD tester journal does not show the exact synchronized tick-history date window ($expectedDates)."
}

# MT5 can generate ticks for minute gaps even within its synchronized tick window.
# Measure and report those gaps rather than claiming 100% real-tick coverage.
$gapPattern = 'Ticks\s+' + [regex]::Escape($symbol) + '\s+:.*real ticks absent for (\d+) minutes of (\d+) total minute bars, every tick generation used'
$gapMatch = [regex]::Match($strictCombined, $gapPattern)
if (-not $gapMatch.Success) {
  throw "The real-tick-window journal did not provide missing-tick coverage statistics."
}
$missingTickMinutes = [int]::Parse($gapMatch.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
$totalTickMinutes = [int]::Parse($gapMatch.Groups[2].Value, [Globalization.CultureInfo]::InvariantCulture)
if ($totalTickMinutes -le 0 -or $missingTickMinutes -lt 0 -or $missingTickMinutes -gt $totalTickMinutes) {
  throw "MT5 reported invalid real-tick coverage statistics."
}
$realTickCoveragePct = 100.0 * (1.0 - ($missingTickMinutes / [double]$totalTickMinutes))
if ($realTickCoveragePct -lt 99.0) {
  throw "Real-tick-window coverage is only $([math]::Round($realTickCoveragePct, 3))%, below the required 99.0% threshold."
}

Write-Host "Broker real-tick history available: $($tickFrom.ToString('yyyy.MM.dd')) through $($tickTo.ToString('yyyy.MM.dd'))."
Write-Host "Full-period XAUUSD result may include generated ticks before this window; the second run is restricted to the synchronized tick dates."
Write-Host "Real-tick-window coverage: $([math]::Round($realTickCoveragePct, 3))% ($missingTickMinutes missing minutes out of $totalTickMinutes minute bars; MT5 generated ticks for those gaps)."
Write-Host "Real-tick-window XAUUSD summary: profit=$($strictStats.Profit) trades=$($strictStats.Trades) winrate=$($strictStats.WinRate)% PF=$($strictStats.ProfitFactor) equityDD=$($strictStats.Drawdown) ($($strictStats.DrawdownPct)%)."
Write-Host "Real-tick-window unique confirmed entries=$($strictEvidence.Entries); entries with SL+TP=$($strictEvidence.WithSLTP); 0.01-lot sizing confirmations=$($strictEvidence.FixedLot)."
Export-Phase4Report -Label "real-tick-window XAUUSD" -DirectoryName "phase4-confidence-real-tick-window"
Write-Host "PASS: full-period and at-least-99%-real-tick-window XAUUSD historical simulations and Phase 4 confidence reports completed. These are simulations, not proof of future profitability."
