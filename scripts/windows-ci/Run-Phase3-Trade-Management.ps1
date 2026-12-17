# Controlled historical Phase 3 trade-management comparison.
# Strategy Tester only: all orders are simulated and no live/demo-chart orders are sent.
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
  throw "Missing dedicated DEMO account secrets. Configure SMC_MT5_DEMO_LOGIN, SMC_MT5_DEMO_PASSWORD and SMC_MT5_DEMO_SERVER. Live-account credentials must never be used."
}
$symbol = $env:SMC_GOLD_TEST_SYMBOL
if ([string]::IsNullOrWhiteSpace($symbol)) { $symbol = "XAUUSD" }
if ($symbol -notmatch "^[A-Za-z0-9._-]{3,32}$") { throw "Invalid tester symbol '$symbol'." }

# This is an exploratory Phase 3 comparison on the historical period previously used by Phase 2.
# It is not a fresh, untouched holdout and must not be presented as independent out-of-sample proof.
$fromDate = "2025.05.27"
$toDate = "2026.12.14"
$fromParsed = [datetime]::ParseExact($fromDate, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
$toParsed = [datetime]::ParseExact($toDate, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
if ($fromParsed -ge $toParsed) { throw "Phase 3 test date window is invalid." }

$sourceEx5 = Join-Path $repo "build/mt5/SMC_OrderBlock_EA.ex5"
if (-not (Test-Path $sourceEx5)) { throw "Compiled EA not found: $sourceEx5" }
$experts = Join-Path $data "MQL5/Experts"
New-Item -ItemType Directory -Force -Path $experts | Out-Null
Copy-Item $sourceEx5 (Join-Path $experts "SMC_OrderBlock_EA.ex5") -Force

$preset = Join-Path $repo "presets/Best set/H1M5_Gold_Swing4.set"
if (-not (Test-Path $preset)) { throw "Gold Swing 4 baseline preset not found." }
$baseValues = [ordered]@{}
foreach ($line in Get-Content -Path $preset) {
  if ($line -match '^\s*(Inp[A-Za-z0-9_]+)\s*=\s*(.*?)\s*$') {
    $baseValues[$Matches[1]] = $Matches[2]
  }
}
$required = [ordered]@{
  InpTimeframePair = "1"
  InpEnableTrading = "true"
  InpLots = "0.02"                 # permits a 50% partial at a 0.01 min-lot / step
  InpRiskPercentMode = "false"
  InpRunSelfTest = "false"
  InpCapitalGuards = "true"
  InpGuardDailyLoss = "2.0"
  InpGuardWeeklyLoss = "4.0"
  InpGuardMaxConsec = "5"
  InpGuardEquityStop = "12.0"
  InpGuardSpreadPctOfR = "3.0"
  InpGuardVolSpike = "0.0"
  InpEntryAlert = "false"
  InpConfidenceLog = "true"
  InpEntryRequireStrongCISD = "false"
  InpBreakEven = "false"
  InpBreakEvenUseATR = "false"
  InpBreakEvenATRMult = "1.0"
  InpBreakEvenBufferPoints = "20"
  InpPartialProfitTaking = "false"
  InpPartialProfitAtR = "0.75"
  InpPartialProfitClosePercent = "50.0"
  InpStructureTrailing = "false"
  InpStructureTrailBufferPoints = "20"
  InpOppositeBlockExit = "false"
  InpExitOnSetupInvalidation = "false"
}
foreach ($key in $required.Keys) {
  $newKeys = @("InpEntryRequireStrongCISD","InpBreakEvenUseATR","InpBreakEvenATRMult","InpBreakEvenBufferPoints","InpPartialProfitTaking","InpPartialProfitAtR","InpPartialProfitClosePercent","InpStructureTrailing","InpStructureTrailBufferPoints","InpExitOnSetupInvalidation")
  if (-not $baseValues.Contains($key) -and $key -notin $newKeys) {
    throw "Gold baseline preset is missing $key."
  }
  $baseValues[$key] = $required[$key]
}

$reports = Join-Path $repo "build/mt5/phase3-trade-management"
New-Item -ItemType Directory -Force -Path $reports | Out-Null
$configDir = Join-Path $data "config"
New-Item -ItemType Directory -Force -Path $configDir | Out-Null
$commonIni = Join-Path $configDir "common.ini"
$commonLines = @("[Common]", ("Login=" + $demoLogin), ("Server=" + $demoServer), ("Password=" + $demoPassword))
[System.IO.File]::WriteAllText($commonIni, ($commonLines -join [Environment]::NewLine), [System.Text.UTF8Encoding]::new($false))

$logRoots = @(
  (Join-Path $data "Tester"),
  (Join-Path $install "Tester"),
  (Join-Path $data "MQL5/Logs"),
  (Join-Path $env:APPDATA "MetaQuotes/Tester"),
  (Join-Path $env:APPDATA "MetaQuotes/Terminal")
) | Where-Object { $_ -and (Test-Path $_) }

function Get-PriorLogLineCounts {
  $counts = @{}
  foreach ($root in $logRoots) {
    Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue | ForEach-Object {
      $counts[$_.FullName] = (Get-Content $_.FullName).Count
    }
  }
  return $counts
}
function Get-TesterJournalText {
  param([datetime]$Started, [hashtable]$PriorLineCounts)
  $files = @()
  foreach ($root in $logRoots) {
    $files += Get-ChildItem -Path $root -Recurse -File -Filter "*.log" -ErrorAction SilentlyContinue |
      Where-Object { $_.LastWriteTime -ge $Started.AddMinutes(-3) }
  }
  $files = @($files | Sort-Object FullName -Unique)
  $agentFiles = @($files | Where-Object { $_.FullName -match '[\\/]Tester[\\/]Agent-[^\\/]+[\\/]logs[\\/]' })
  if ($agentFiles.Count -gt 0) { $files = $agentFiles }
  if ($files.Count -eq 0) { throw "No fresh MT5 tester journal was produced." }
  $parts = foreach ($file in $files) {
    $allLines = @(Get-Content $file.FullName)
    $skip = 0
    if ($PriorLineCounts.ContainsKey($file.FullName)) { $skip = [int]$PriorLineCounts[$file.FullName] }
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
  $pattern = '\[TESTER_STATS\]\s+profit=([-+]?\d+(?:\.\d+)?)\s+trades=(\d+)\s+winrate=([-+]?\d+(?:\.\d+)?)\s+pf=([-+]?\d+(?:\.\d+)?)\s+rf=([-+]?\d+(?:\.\d+)?)\s+dd=([-+]?\d+(?:\.\d+)?)\s+ddpc=([-+]?\d+(?:\.\d+)?)\s+sharpe=([-+]?\d+(?:\.\d+)?)\s+expect=([-+]?\d+(?:\.\d+)?)'
  $matches = [regex]::Matches($Journal, $pattern)
  if ($matches.Count -lt 1) { throw "$Label did not produce a [TESTER_STATS] summary." }
  $m = $matches[$matches.Count - 1]
  $culture = [Globalization.CultureInfo]::InvariantCulture
  return [pscustomobject]@{
    Profit = [double]::Parse($m.Groups[1].Value, $culture)
    Trades = [int]::Parse($m.Groups[2].Value, $culture)
    WinRate = [double]::Parse($m.Groups[3].Value, $culture)
    ProfitFactor = [double]::Parse($m.Groups[4].Value, $culture)
    EquityDrawdown = [double]::Parse($m.Groups[6].Value, $culture)
    EquityDrawdownPct = [double]::Parse($m.Groups[7].Value, $culture)
    Expectancy = [double]::Parse($m.Groups[9].Value, $culture)
  }
}

$variants = @(
  [pscustomobject]@{ Label="Baseline_1R"; Name="Existing 1:1 exit"; RR=1.0; BE=$false; BEATR=$false; Partial=$false; Opposite=$false; Trail=$false; Invalidate=$false },
  [pscustomobject]@{ Label="Target_125R"; Name="1.25:1 target"; RR=1.25; BE=$false; BEATR=$false; Partial=$false; Opposite=$false; Trail=$false; Invalidate=$false },
  [pscustomobject]@{ Label="Target_150R"; Name="1.5:1 target"; RR=1.5; BE=$false; BEATR=$false; Partial=$false; Opposite=$false; Trail=$false; Invalidate=$false },
  [pscustomobject]@{ Label="BE_ATR_1R"; Name="ATR break-even with 20-point buffer"; RR=1.0; BE=$true; BEATR=$true; Partial=$false; Opposite=$false; Trail=$false; Invalidate=$false },
  [pscustomobject]@{ Label="Partial_075R_50"; Name="50% partial at 0.75R"; RR=1.0; BE=$false; BEATR=$false; Partial=$true; Opposite=$false; Trail=$false; Invalidate=$false },
  [pscustomobject]@{ Label="Opposite_OB_Exit"; Name="Opposite OB retest exit"; RR=1.0; BE=$false; BEATR=$false; Partial=$false; Opposite=$true; Trail=$false; Invalidate=$false },
  [pscustomobject]@{ Label="Structure_Trail"; Name="Confirmed-swing structure trailing stop"; RR=1.0; BE=$false; BEATR=$false; Partial=$false; Opposite=$false; Trail=$true; Invalidate=$false },
  [pscustomobject]@{ Label="Setup_Invalidation"; Name="Close on original setup invalidation"; RR=1.0; BE=$false; BEATR=$false; Partial=$false; Opposite=$false; Trail=$false; Invalidate=$true }
)

$results = @()
$commonFiles = Join-Path $env:APPDATA "MetaQuotes/Terminal/Common/Files"
foreach ($variant in $variants) {
  $values = [ordered]@{}
  foreach ($key in $baseValues.Keys) { $values[$key] = $baseValues[$key] }
  $values["InpTargetRR"] = $variant.RR.ToString([Globalization.CultureInfo]::InvariantCulture)
  $values["InpBreakEven"] = if ($variant.BE) { "true" } else { "false" }
  $values["InpBreakEvenUseATR"] = if ($variant.BEATR) { "true" } else { "false" }
  $values["InpBreakEvenATRMult"] = "1.0"
  $values["InpBreakEvenBufferPoints"] = "20"
  $values["InpPartialProfitTaking"] = if ($variant.Partial) { "true" } else { "false" }
  $values["InpPartialProfitAtR"] = "0.75"
  $values["InpPartialProfitClosePercent"] = "50.0"
  $values["InpStructureTrailing"] = if ($variant.Trail) { "true" } else { "false" }
  $values["InpStructureTrailBufferPoints"] = "20"
  $values["InpOppositeBlockExit"] = if ($variant.Opposite) { "true" } else { "false" }
  $values["InpExitOnSetupInvalidation"] = if ($variant.Invalidate) { "true" } else { "false" }
  $values["InpConfidenceFile"] = "SMC_Phase3_Confidence_$($variant.Label).csv"
  $values["InpResultFile"] = "SMC_Phase3_Results_$($variant.Label).csv"

  $ini = Join-Path $reports ("phase3-" + $variant.Label.ToLowerInvariant() + ".ini")
  $report = Join-Path $reports ("phase3-" + $variant.Label.ToLowerInvariant())
  $inputLines = foreach ($key in $values.Keys) { "$key=$($values[$key])" }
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
    ("Report=" + $report),
    "ReplaceReport=1",
    "ShutdownTerminal=1",
    "[TesterInputs]"
  ) + $inputLines
  Set-Content -Path $ini -Value $iniLines -Encoding ASCII

  Write-Host "Phase 3 $($variant.Label): $($variant.Name), $symbol H1, $fromDate-$toDate, fixed 0.02 lots, RR $($variant.RR):1."
  Write-Host "Historical Strategy Tester only; no live or demo-chart orders are sent."
  $prior = Get-PriorLogLineCounts
  $started = Get-Date
  $process = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$ini") -PassThru
  if (-not $process.WaitForExit(900000)) {
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    throw "Phase 3 $($variant.Label) Strategy Tester pass did not finish within 15 minutes."
  }
  $process.Refresh()
  $journal = Get-TesterJournalText -Started $started -PriorLineCounts $prior
  $journalPath = Join-Path $reports ("phase3-" + $variant.Label.ToLowerInvariant() + ".log")
  $journal | Set-Content -Path $journalPath
  if ($process.ExitCode -ne 0) { throw "Phase 3 $($variant.Label) tester exited with code $($process.ExitCode)." }
  if ($journal -notmatch '(?i)Test passed in') { throw "Phase 3 $($variant.Label) did not log a completed Strategy Tester run." }

  $stats = Get-TesterSummary -Journal $journal -Label "Phase 3 $($variant.Label)"
  $beMoves = ([regex]::Matches($journal, 'break-even stop moved')).Count
  $partialCloses = ([regex]::Matches($journal, 'partial take-profit confirmed')).Count
  $partialUnavailable = ([regex]::Matches($journal, 'partial take-profit unavailable')).Count
  $trailMoves = ([regex]::Matches($journal, 'structure trailing stop moved')).Count
  $oppositeExits = ([regex]::Matches($journal, 'closed .* on retested opposite')).Count
  $invalidationExits = ([regex]::Matches($journal, 'closed position because original Order Block .* confirmed invalidated')).Count

  $tradeCsv = Join-Path $commonFiles $values["InpResultFile"]
  $avgR = $null
  $journalTrades = 0
  if (Test-Path $tradeCsv) {
    $copy = Join-Path $reports $values["InpResultFile"]
    Copy-Item $tradeCsv $copy -Force
    $tradeRows = @(Import-Csv -Path $tradeCsv)
    $journalTrades = $tradeRows.Count
    $rValues = @($tradeRows | ForEach-Object {
      $parsed = 0.0
      if ([double]::TryParse($_.realised_r, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) { $parsed }
    })
    if ($rValues.Count -gt 0) { $avgR = ($rValues | Measure-Object -Average).Average }
  }

  $results += [pscustomobject]@{
    Test = $variant.Label
    Configuration = $variant.Name
    TargetRR = $variant.RR
    NetProfit = $stats.Profit
    Trades = $stats.Trades
    JournalClosedTrades = $journalTrades
    WinRatePct = $stats.WinRate
    ProfitFactor = $stats.ProfitFactor
    EquityDrawdown = $stats.EquityDrawdown
    EquityDrawdownPct = $stats.EquityDrawdownPct
    Expectancy = $stats.Expectancy
    AverageRealisedR = $avgR
    BreakEvenMoves = $beMoves
    PartialCloses = $partialCloses
    PartialUnavailable = $partialUnavailable
    StructureTrailMoves = $trailMoves
    OppositeOBExits = $oppositeExits
    SetupInvalidationExits = $invalidationExits
    Journal = (Split-Path -Leaf $journalPath)
  }
  Write-Host ("{0}: profit={1:N2} trades={2} winrate={3:N2}% PF={4:N3} DD={5:N2} ({6:N2}%) expect={7:N2}; avgR={8}; BE/partial/trail/opposite/invalidation={9}/{10}/{11}/{12}/{13}" -f
    $variant.Label,$stats.Profit,$stats.Trades,$stats.WinRate,$stats.ProfitFactor,$stats.EquityDrawdown,$stats.EquityDrawdownPct,$stats.Expectancy,
    ($avgR -as [string]),$beMoves,$partialCloses,$trailMoves,$oppositeExits,$invalidationExits)
}

$csv = Join-Path $reports "phase3-management-comparison.csv"
$markdown = Join-Path $reports "phase3-management-comparison.md"
$results | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
$rows = @(
  "# Phase 3 — Historical trade-management comparison",
  "",
  "Instrument/timeframes: $symbol, H1 Order Blocks -> M5 CISD. Historical window: $fromDate to $toDate.",
  "All variants use fixed 0.02 lots, $10,000 USD deposit, identical guards, tick model 4 and the unchanged entry filters. The 0.02 lot size permits a 50% close when the broker minimum/step is 0.01.",
  "IMPORTANT: this date window was previously used in Phase 2 and is not a fresh independent holdout. Treat these runs as exploratory historical comparisons, not untouched out-of-sample proof.",
  "",
  "| Test | Configuration | Profit | Trades | Win rate | PF | Equity DD | Expectancy | Avg realised R | BE moves | Partial closes | Trail moves | Opposite exits | Invalidation exits |",
  "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
)
foreach ($r in $results) {
  $avg = if ($null -eq $r.AverageRealisedR) { "n/a" } else { [math]::Round($r.AverageRealisedR,3).ToString() }
  $rows += "| $($r.Test) | $($r.Configuration) | $([math]::Round($r.NetProfit,2)) | $($r.Trades) | $([math]::Round($r.WinRatePct,2))% | $([math]::Round($r.ProfitFactor,3)) | $([math]::Round($r.EquityDrawdown,2)) ($([math]::Round($r.EquityDrawdownPct,2))%) | $([math]::Round($r.Expectancy,2)) | $avg | $($r.BreakEvenMoves) | $($r.PartialCloses) | $($r.StructureTrailMoves) | $($r.OppositeOBExits) | $($r.SetupInvalidationExits) |"
}
$rows += ""
$rows += "The EA result journal's realised R uses the original position risk denominator and aggregates partial-close deals with the final close."
$rows += "The report counts actual management actions from tester logs. A zero count means the feature did not trigger in that pass; it does not prove the feature is defective."
$rows += "Partial profit-taking may be unavailable on a broker/symbol whose volume minimum or step does not permit both the close volume and remaining volume."
$rows += "Mitigation is deliberately not an exit trigger. Setup invalidation exit reacts only to the original OB's confirmed invalidation event."
$rows += "These historical tests do not change the EA's defaults. Every Phase 3 management feature remains optional and OFF unless configured."
$rows | Set-Content -Path $markdown -Encoding UTF8

Write-Host "PASS: all eight predefined Phase 3 trade-management variants completed."
Write-Host "Comparison CSV: $csv"
Write-Host "Comparison report: $markdown"
