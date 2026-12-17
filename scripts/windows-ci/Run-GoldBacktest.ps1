# XAUUSD historical Strategy Tester validation.
# Trading is enabled only inside MT5 Strategy Tester; this script never starts a live chart.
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
  throw "Missing dedicated DEMO account secrets. Configure SMC_MT5_DEMO_LOGIN, SMC_MT5_DEMO_PASSWORD and SMC_MT5_DEMO_SERVER. Do not use live-account credentials."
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
if (-not (Test-Path $sourceEx5)) { throw "Compiled EA not found at $sourceEx5. Compile the EA before running the Gold test." }

$experts = Join-Path $data "MQL5/Experts"
New-Item -ItemType Directory -Force -Path $experts | Out-Null
Copy-Item $sourceEx5 (Join-Path $experts "SMC_OrderBlock_EA.ex5") -Force

$preset = Join-Path $repo "presets/Best set/H1M5_Gold_Swing4.set"
if (-not (Test-Path $preset)) { throw "Gold preset not found: $preset" }

# Load the checked-in H1 -> M5 Gold preset, then pin the safety-critical tester values.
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
}
foreach ($key in $requiredOverrides.Keys) { $inputValues[$key] = $requiredOverrides[$key] }

foreach ($key in @("InpTimeframePair","InpEnableTrading","InpLots","InpRiskPercentMode","InpRunSelfTest","InpCapitalGuards","InpGuardDailyLoss","InpGuardWeeklyLoss","InpGuardMaxConsec","InpGuardEquityStop","InpGuardSpreadPctOfR")) {
  if (-not $inputValues.Contains($key)) { throw "Gold preset/test configuration is missing required input $key." }
}

$reports = Join-Path $repo "build/mt5/reports"
New-Item -ItemType Directory -Force -Path $reports | Out-Null
$reportBase = Join-Path $reports "xauusd-gold-swing4-backtest"
$ini = Join-Path $reports "xauusd-gold-swing4-backtest.ini"

# Credentials are stored only in the disposable runner's MT5 data directory.
# The EA is invoked via the Strategy Tester config below, not attached to a live chart.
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

Write-Host "Starting historical Strategy Tester only: $symbol H1, real ticks, $fromDate through $toDate."
Write-Host "Preset: presets/Best set/H1M5_Gold_Swing4.set; fixed 0.01 lots; 1:1 target; capital guards enabled."
Write-Host "The Strategy Tester simulates orders against historical data. It does not send orders to the broker account."

$started = Get-Date
$p = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$ini") -Wait -PassThru

$logRoots = @(
  (Join-Path $data "Tester"),
  (Join-Path $install "Tester"),
  (Join-Path $data "MQL5/Logs"),
  (Join-Path $env:APPDATA "MetaQuotes/Tester"),
  (Join-Path $env:APPDATA "MetaQuotes/Terminal")
) | Where-Object { $_ -and (Test-Path $_) }

$logs = @()
foreach ($root in $logRoots) {
  $logs += Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $started.AddMinutes(-2) }
}
$logs = $logs | Sort-Object FullName -Unique
if (-not $logs) { throw "No fresh MT5 logs were produced. The XAUUSD tester may not have started or its history may be unavailable." }

# The Agent journal contains the unique tester execution stream. MT5 also writes
# a second copy under Tester/logs; merging both copies would double-count deals.
$agentLogs = @($logs | Where-Object { $_.FullName -match '[\\/]Tester[\\/]Agent-[^\\/]+[\\/]logs[\\/]' })
if ($agentLogs.Count -gt 0) { $logs = $agentLogs }

$combined = ($logs | ForEach-Object {
  "===== $($_.FullName) =====" + [Environment]::NewLine + (Get-Content $_.FullName -Raw)
}) -join [Environment]::NewLine
$combinedPath = Join-Path $reports "combined-xauusd-gold-backtest.log"
$combined | Set-Content -Path $combinedPath

$summaryPattern = '\[TESTER_STATS\]\s+profit=([-+]?\d+(?:\.\d+)?)\s+trades=(\d+)\s+winrate=([-+]?\d+(?:\.\d+)?)\s+pf=([-+]?\d+(?:\.\d+)?)\s+rf=([-+]?\d+(?:\.\d+)?)\s+dd=([-+]?\d+(?:\.\d+)?)\s+ddpc=([-+]?\d+(?:\.\d+)?)'
$summaryMatches = [regex]::Matches($combined, $summaryPattern)
if ($summaryMatches.Count -lt 1) {
  throw "The XAUUSD run produced no [TESTER_STATS] summary. Check combined-xauusd-gold-backtest.log for missing history, symbol, or tester startup errors."
}
$summary = $summaryMatches[$summaryMatches.Count - 1]
$profit = [double]::Parse($summary.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
$trades = [int]::Parse($summary.Groups[2].Value, [Globalization.CultureInfo]::InvariantCulture)
$winRate = [double]::Parse($summary.Groups[3].Value, [Globalization.CultureInfo]::InvariantCulture)
$profitFactor = [double]::Parse($summary.Groups[4].Value, [Globalization.CultureInfo]::InvariantCulture)
$drawdown = [double]::Parse($summary.Groups[6].Value, [Globalization.CultureInfo]::InvariantCulture)
$drawdownPct = [double]::Parse($summary.Groups[7].Value, [Globalization.CultureInfo]::InvariantCulture)

$confirmedLines = @($combined -split '\r?\n' | Where-Object { $_ -match '\[SMC-TRADE\]\s+confirmed:' })
$confirmedDealIds = @($confirmedLines | ForEach-Object {
  if ($_ -match '\(deal\s+(\d+)\)') { $Matches[1] }
} | Sort-Object -Unique)
$confirmedEntries = $confirmedDealIds.Count
$confirmedWithSLTP = @($confirmedLines | Where-Object { $_ -match '\bsl\s+-?\d+(?:\.\d+)?\s+tp\s+-?\d+(?:\.\d+)?' }).Count
$fixedLotChecks = @($combined -split '\r?\n' | Where-Object { $_ -match '\[SMC-TRADE\]\s+fixed volume 0\.0100 lots; estimated account-currency loss at SL' }).Count
if ($p.ExitCode -ne 0) { throw "MT5 Strategy Tester terminal exited with code $($p.ExitCode)." }
if ($combined -notmatch '(?i)Test passed in') { throw "MT5 did not log a completed Strategy Tester pass for $symbol. Inspect the combined tester log." }
if ($combined -notmatch '\[SMC-GUARD\]\s+capital protection ON') { throw "Gold test did not confirm capital-protection initialisation." }
if ($trades -lt 1 -or $confirmedEntries -lt 1) {
  throw "XAUUSD tester completed but did not confirm any executed EA entries (STAT_TRADES=$trades, confirmed entries=$confirmedEntries). This is inconclusive, not a strategy pass; inspect symbol history, broker contract settings and signal logs."
}
if ($confirmedWithSLTP -lt $confirmedEntries) {
  throw "At least one confirmed XAUUSD entry is missing a logged stop-loss/take-profit pair (confirmed=$confirmedEntries, with SL/TP=$confirmedWithSLTP)."
}
if ($fixedLotChecks -lt 1) { throw "No filled fixed-volume sizing confirmation was found for the 0.01-lot Gold preset." }

$reportFiles = Get-ChildItem -Path $reports -File -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -like "xauusd-gold-swing4-backtest*" }
Write-Host "XAUUSD Strategy Tester summary: profit=$profit trades=$trades winrate=$winRate% PF=$profitFactor equityDD=$drawdown ($drawdownPct%)."
Write-Host "Confirmed entries=$confirmedEntries; entries with logged SL+TP=$confirmedWithSLTP; fixed-0.01-lot confirmations=$fixedLotChecks."
if ($reportFiles) { Write-Host "Gold test report/log files: $($reportFiles.Name -join ', ')" }
Write-Host "PASS: XAUUSD historical tester completed with confirmed simulated entries, 0.01-lot sizing and SL/TP evidence. Profitability is not certified by this test."


# Run a second, strict real-tick-only validation over the broker's actual synchronized
# tick-history window. The earlier full-range run can use generated ticks before
# the broker's first available real tick date; this second run excludes that period.
$tickPattern = 'Ticks\s+' + [regex]::Escape($symbol) + ':\s+history ticks synchronized from (\d{4}\.\d{2}\.\d{2}) to (\d{4}\.\d{2}\.\d{2})'
$tickMatch = [regex]::Match($combined, $tickPattern)
if (-not $tickMatch.Success) {
  throw "The full-range Gold run did not log the broker's actual $symbol tick-history date range. Refusing to label any result real-tick-only."
}
$tickFrom = [datetime]::ParseExact($tickMatch.Groups[1].Value, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
$tickTo = [datetime]::ParseExact($tickMatch.Groups[2].Value, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
if ($tickFrom -lt $fromParsed -or $tickTo -gt $toParsed -or $tickFrom -ge $tickTo) {
  throw "Broker tick-history window $($tickFrom.ToString('yyyy.MM.dd'))-$($tickTo.ToString('yyyy.MM.dd')) is outside the configured Gold test range."
}

$strictReportBase = Join-Path $reports "xauusd-real-ticks-backtest"
$strictIni = Join-Path $reports "xauusd-real-ticks-backtest.ini"
$strictPriorLineCounts = @{}
foreach ($root in $logRoots) {
  Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue | ForEach-Object {
    $strictPriorLineCounts[$_.FullName] = (Get-Content $_.FullName).Count
  }
}
$strictIniLines = @($iniLines | ForEach-Object {
  if ($_ -like "FromDate=*") { "FromDate=$($tickFrom.ToString('yyyy.MM.dd'))" }
  elseif ($_ -like "ToDate=*") { "ToDate=$($tickTo.ToString('yyyy.MM.dd'))" }
  elseif ($_ -like "Report=*") { "Report=$strictReportBase" }
  else { $_ }
})
Set-Content -Path $strictIni -Value $strictIniLines -Encoding ASCII

Write-Host "Starting strict real-tick-only XAUUSD test: $symbol H1, $($tickFrom.ToString('yyyy.MM.dd')) through $($tickTo.ToString('yyyy.MM.dd'))."
$strictStarted = Get-Date
$strictProcess = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$strictIni") -Wait -PassThru

$strictLogs = @()
foreach ($root in $logRoots) {
  $strictLogs += Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $strictStarted.AddMinutes(-2) }
}
$strictLogs = $strictLogs | Sort-Object FullName -Unique
if (-not $strictLogs) { throw "Strict real-tick XAUUSD run produced no fresh MT5 logs." }
$strictAgentLogs = @($strictLogs | Where-Object { $_.FullName -match '[\\/]Tester[\\/]Agent-[^\\/]+[\\/]logs[\\/]' })
if ($strictAgentLogs.Count -gt 0) { $strictLogs = $strictAgentLogs }

# Agent logs may append multiple tests to the same daily file. Keep only lines
# appended after the full-period pass so strict-run stats/deals are not duplicated.
$strictParts = foreach ($file in $strictLogs) {
  $allLines = @(Get-Content $file.FullName)
  $skipLines = 0
  if ($strictPriorLineCounts.ContainsKey($file.FullName)) {
    $skipLines = [int]$strictPriorLineCounts[$file.FullName]
  }
  if ($skipLines -lt $allLines.Count) {
    "===== $($file.FullName) (strict real-tick segment) ====="
    $allLines | Select-Object -Skip $skipLines
  }
}
$strictCombined = $strictParts -join [Environment]::NewLine
$strictCombinedPath = Join-Path $reports "combined-xauusd-real-ticks-backtest.log"
$strictCombined | Set-Content -Path $strictCombinedPath

$strictSummaryMatches = [regex]::Matches($strictCombined, $summaryPattern)
if ($strictSummaryMatches.Count -lt 1) {
  throw "Strict real-tick XAUUSD run produced no [TESTER_STATS] summary."
}
$strictSummary = $strictSummaryMatches[$strictSummaryMatches.Count - 1]
$strictProfit = [double]::Parse($strictSummary.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictTrades = [int]::Parse($strictSummary.Groups[2].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictWinRate = [double]::Parse($strictSummary.Groups[3].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictProfitFactor = [double]::Parse($strictSummary.Groups[4].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictDrawdown = [double]::Parse($strictSummary.Groups[6].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictDrawdownPct = [double]::Parse($strictSummary.Groups[7].Value, [Globalization.CultureInfo]::InvariantCulture)

$strictModelMatch = [regex]::IsMatch($strictCombined, [regex]::Escape("$symbol,H1") + '.*generating based on real ticks')
$strictDateMatch = [regex]::IsMatch($strictCombined,
  'testing of Experts\\SMC_OrderBlock_EA\.ex5 from ' +
  [regex]::Escape($tickFrom.ToString('yyyy.MM.dd')) +
  ' 00:00 to ' + [regex]::Escape($tickTo.ToString('yyyy.MM.dd')) + ' 00:00')
$strictConfirmedLines = [regex]::Matches($strictCombined, '(?m)^.*\[SMC-TRADE\]\s+confirmed:.*?\(deal\s+(\d+)\).*$')
$strictDealIds = @($strictConfirmedLines | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$strictConfirmedWithSLTP = [regex]::Matches($strictCombined, '(?m)^.*\[SMC-TRADE\]\s+confirmed:.*\bsl\s+-?\d+(?:\.\d+)?\s+tp\s+-?\d+(?:\.\d+)?.*$').Count
$strictFixedLot = [regex]::Matches($strictCombined, '(?m)^.*\[SMC-TRADE\]\s+fixed volume 0\.0100 lots; estimated account-currency loss at SL').Count

if ($strictProcess.ExitCode -ne 0) { throw "Strict real-tick MT5 tester exited with code $($strictProcess.ExitCode)." }
if ($strictCombined -notmatch '(?i)Test passed in') { throw "Strict XAUUSD real-tick tester did not log a completed pass." }
if (-not $strictModelMatch -or -not $strictDateMatch) {
  throw "Strict XAUUSD run did not confirm real-tick modelling over the exact synchronized tick-history date window."
}
if ($strictTrades -lt 1 -or $strictDealIds.Count -lt 1) {
  throw "Strict real-tick XAUUSD test completed without confirmed simulated entries (STAT_TRADES=$strictTrades, confirmed entries=$($strictDealIds.Count)). Treat as inconclusive."
}
if ($strictConfirmedWithSLTP -lt $strictDealIds.Count -or $strictFixedLot -lt $strictDealIds.Count) {
  throw "Strict real-tick XAUUSD test did not log fixed 0.01-lot sizing and SL/TP for every unique confirmed entry."
}

Write-Host "Broker real-tick coverage: $($tickFrom.ToString('yyyy.MM.dd')) through $($tickTo.ToString('yyyy.MM.dd')). The full-period run begins before this window and therefore includes generated ticks outside real-tick coverage."
Write-Host "Strict real-tick XAUUSD summary: profit=$strictProfit trades=$strictTrades winrate=$strictWinRate% PF=$strictProfitFactor equityDD=$strictDrawdown ($strictDrawdownPct%)."
Write-Host "Strict real-tick confirmed entries=$($strictDealIds.Count), with SL+TP=$strictConfirmedWithSLTP, fixed-0.01-lot sizing confirmations=$strictFixedLot."
Write-Host "PASS: full-period XAUUSD and strict broker real-tick-window historical tests completed with confirmed simulated entries. These are historical simulations, not proof of future profitability."
)
$confirmedDealIds = @($confirmedLines | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$confirmedEntries = $confirmedDealIds.Count
$confirmedWithSLTP = [regex]::Matches($combined, '(?m)^.*\[SMC-TRADE\]\s+confirmed:.*\bsl\s+-?\d+(?:\.\d+)?\s+tp\s+-?\d+(?:\.\d+)?').Count
$fixedLotChecks = [regex]::Matches($combined, '(?m)^.*\[SMC-TRADE\]\s+fixed volume 0\.0100 lots; estimated account-currency loss at SL').Count

if ($p.ExitCode -ne 0) { throw "MT5 Strategy Tester terminal exited with code $($p.ExitCode)." }
if ($combined -notmatch '(?i)Test passed in') { throw "MT5 did not log a completed Strategy Tester pass for $symbol. Inspect the combined tester log." }
if ($combined -notmatch '\[SMC-GUARD\]\s+capital protection ON') { throw "Gold test did not confirm capital-protection initialisation." }
if ($trades -lt 1 -or $confirmedEntries -lt 1) {
  throw "XAUUSD tester completed but did not confirm any executed EA entries (STAT_TRADES=$trades, confirmed entries=$confirmedEntries). This is inconclusive, not a strategy pass; inspect symbol history, broker contract settings and signal logs."
}
if ($confirmedWithSLTP -lt $confirmedEntries) {
  throw "At least one confirmed XAUUSD entry is missing a logged stop-loss/take-profit pair (confirmed=$confirmedEntries, with SL/TP=$confirmedWithSLTP)."
}
if ($fixedLotChecks -lt 1) { throw "No filled fixed-volume sizing confirmation was found for the 0.01-lot Gold preset." }

$reportFiles = Get-ChildItem -Path $reports -File -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -like "xauusd-gold-swing4-backtest*" }
Write-Host "XAUUSD Strategy Tester summary: profit=$profit trades=$trades winrate=$winRate% PF=$profitFactor equityDD=$drawdown ($drawdownPct%)."
Write-Host "Confirmed entries=$confirmedEntries; entries with logged SL+TP=$confirmedWithSLTP; fixed-0.01-lot confirmations=$fixedLotChecks."
if ($reportFiles) { Write-Host "Gold test report/log files: $($reportFiles.Name -join ', ')" }
Write-Host "PASS: XAUUSD historical tester completed with confirmed simulated entries, 0.01-lot sizing and SL/TP evidence. Profitability is not certified by this test."


# Run a second, strict real-tick-only validation over the broker's actual synchronized
# tick-history window. The earlier full-range run can use generated ticks before
# the broker's first available real tick date; this second run excludes that period.
$tickPattern = 'Ticks\s+' + [regex]::Escape($symbol) + ':\s+history ticks synchronized from (\d{4}\.\d{2}\.\d{2}) to (\d{4}\.\d{2}\.\d{2})'
$tickMatch = [regex]::Match($combined, $tickPattern)
if (-not $tickMatch.Success) {
  throw "The full-range Gold run did not log the broker's actual $symbol tick-history date range. Refusing to label any result real-tick-only."
}
$tickFrom = [datetime]::ParseExact($tickMatch.Groups[1].Value, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
$tickTo = [datetime]::ParseExact($tickMatch.Groups[2].Value, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
if ($tickFrom -lt $fromParsed -or $tickTo -gt $toParsed -or $tickFrom -ge $tickTo) {
  throw "Broker tick-history window $($tickFrom.ToString('yyyy.MM.dd'))-$($tickTo.ToString('yyyy.MM.dd')) is outside the configured Gold test range."
}

$strictReportBase = Join-Path $reports "xauusd-real-ticks-backtest"
$strictIni = Join-Path $reports "xauusd-real-ticks-backtest.ini"
$strictPriorLineCounts = @{}
foreach ($root in $logRoots) {
  Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue | ForEach-Object {
    $strictPriorLineCounts[$_.FullName] = (Get-Content $_.FullName).Count
  }
}
$strictIniLines = @($iniLines | ForEach-Object {
  if ($_ -like "FromDate=*") { "FromDate=$($tickFrom.ToString('yyyy.MM.dd'))" }
  elseif ($_ -like "ToDate=*") { "ToDate=$($tickTo.ToString('yyyy.MM.dd'))" }
  elseif ($_ -like "Report=*") { "Report=$strictReportBase" }
  else { $_ }
})
Set-Content -Path $strictIni -Value $strictIniLines -Encoding ASCII

Write-Host "Starting strict real-tick-only XAUUSD test: $symbol H1, $($tickFrom.ToString('yyyy.MM.dd')) through $($tickTo.ToString('yyyy.MM.dd'))."
$strictStarted = Get-Date
$strictProcess = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$strictIni") -Wait -PassThru

$strictLogs = @()
foreach ($root in $logRoots) {
  $strictLogs += Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $strictStarted.AddMinutes(-2) }
}
$strictLogs = $strictLogs | Sort-Object FullName -Unique
if (-not $strictLogs) { throw "Strict real-tick XAUUSD run produced no fresh MT5 logs." }
$strictAgentLogs = @($strictLogs | Where-Object { $_.FullName -match '[\\/]Tester[\\/]Agent-[^\\/]+[\\/]logs[\\/]' })
if ($strictAgentLogs.Count -gt 0) { $strictLogs = $strictAgentLogs }

# Agent logs may append multiple tests to the same daily file. Keep only lines
# appended after the full-period pass so strict-run stats/deals are not duplicated.
$strictParts = foreach ($file in $strictLogs) {
  $allLines = @(Get-Content $file.FullName)
  $skipLines = 0
  if ($strictPriorLineCounts.ContainsKey($file.FullName)) {
    $skipLines = [int]$strictPriorLineCounts[$file.FullName]
  }
  if ($skipLines -lt $allLines.Count) {
    "===== $($file.FullName) (strict real-tick segment) ====="
    $allLines | Select-Object -Skip $skipLines
  }
}
$strictCombined = $strictParts -join [Environment]::NewLine
$strictCombinedPath = Join-Path $reports "combined-xauusd-real-ticks-backtest.log"
$strictCombined | Set-Content -Path $strictCombinedPath

$strictSummaryMatches = [regex]::Matches($strictCombined, $summaryPattern)
if ($strictSummaryMatches.Count -lt 1) {
  throw "Strict real-tick XAUUSD run produced no [TESTER_STATS] summary."
}
$strictSummary = $strictSummaryMatches[$strictSummaryMatches.Count - 1]
$strictProfit = [double]::Parse($strictSummary.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictTrades = [int]::Parse($strictSummary.Groups[2].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictWinRate = [double]::Parse($strictSummary.Groups[3].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictProfitFactor = [double]::Parse($strictSummary.Groups[4].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictDrawdown = [double]::Parse($strictSummary.Groups[6].Value, [Globalization.CultureInfo]::InvariantCulture)
$strictDrawdownPct = [double]::Parse($strictSummary.Groups[7].Value, [Globalization.CultureInfo]::InvariantCulture)

$strictModelMatch = [regex]::IsMatch($strictCombined, [regex]::Escape("$symbol,H1") + '.*generating based on real ticks')
$strictDateMatch = [regex]::IsMatch($strictCombined,
  'testing of Experts\\SMC_OrderBlock_EA\.ex5 from ' +
  [regex]::Escape($tickFrom.ToString('yyyy.MM.dd')) +
  ' 00:00 to ' + [regex]::Escape($tickTo.ToString('yyyy.MM.dd')) + ' 00:00')
$strictConfirmedLines = [regex]::Matches($strictCombined, '(?m)^.*\[SMC-TRADE\]\s+confirmed:.*?\(deal\s+(\d+)\).*$')
$strictDealIds = @($strictConfirmedLines | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$strictConfirmedWithSLTP = [regex]::Matches($strictCombined, '(?m)^.*\[SMC-TRADE\]\s+confirmed:.*\bsl\s+-?\d+(?:\.\d+)?\s+tp\s+-?\d+(?:\.\d+)?.*$').Count
$strictFixedLot = [regex]::Matches($strictCombined, '(?m)^.*\[SMC-TRADE\]\s+fixed volume 0\.0100 lots; estimated account-currency loss at SL').Count

if ($strictProcess.ExitCode -ne 0) { throw "Strict real-tick MT5 tester exited with code $($strictProcess.ExitCode)." }
if ($strictCombined -notmatch '(?i)Test passed in') { throw "Strict XAUUSD real-tick tester did not log a completed pass." }
if (-not $strictModelMatch -or -not $strictDateMatch) {
  throw "Strict XAUUSD run did not confirm real-tick modelling over the exact synchronized tick-history date window."
}
if ($strictTrades -lt 1 -or $strictDealIds.Count -lt 1) {
  throw "Strict real-tick XAUUSD test completed without confirmed simulated entries (STAT_TRADES=$strictTrades, confirmed entries=$($strictDealIds.Count)). Treat as inconclusive."
}
if ($strictConfirmedWithSLTP -lt $strictDealIds.Count -or $strictFixedLot -lt $strictDealIds.Count) {
  throw "Strict real-tick XAUUSD test did not log fixed 0.01-lot sizing and SL/TP for every unique confirmed entry."
}

Write-Host "Broker real-tick coverage: $($tickFrom.ToString('yyyy.MM.dd')) through $($tickTo.ToString('yyyy.MM.dd')). The full-period run begins before this window and therefore includes generated ticks outside real-tick coverage."
Write-Host "Strict real-tick XAUUSD summary: profit=$strictProfit trades=$strictTrades winrate=$strictWinRate% PF=$strictProfitFactor equityDD=$strictDrawdown ($strictDrawdownPct%)."
Write-Host "Strict real-tick confirmed entries=$($strictDealIds.Count), with SL+TP=$strictConfirmedWithSLTP, fixed-0.01-lot sizing confirmations=$strictFixedLot."
Write-Host "PASS: full-period XAUUSD and strict broker real-tick-window historical tests completed with confirmed simulated entries. These are historical simulations, not proof of future profitability."
