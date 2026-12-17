# One-time out-of-sample validation of calibrated strong-CISD thresholds.
# Threshold candidates were fixed from the pre-holdout baseline confidence sample.
# Tester orders are simulated only; this script never launches a live chart.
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

# The first 23 baseline setups (through 2025-05-26) are the development sample.
# This holdout starts at the broker's synchronized XAUUSD real-tick window.
$fromDate = "2025.05.27"
$toDate = "2026.12.14"
$fromParsed = [datetime]::ParseExact($fromDate, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
$toParsed = [datetime]::ParseExact($toDate, "yyyy.MM.dd", [Globalization.CultureInfo]::InvariantCulture)
if ($fromParsed -ge $toParsed) { throw "CISD out-of-sample date window is invalid." }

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
foreach ($key in $required.Keys) {
  if (-not $baseValues.Contains($key)) { throw "Gold baseline preset is missing $key." }
  $baseValues[$key] = $required[$key]
}

$reports = Join-Path $repo "build/mt5/phase2-cisd-oos"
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
function Get-ReasonCounts {
  param([string]$Journal)
  $rejects = @($Journal -split '\r?\n' | Where-Object { $_ -match '\[SMC-ENTRY-FILTER\]\s+REJECTED' })
  return [pscustomobject]@{
    Rejected = $rejects.Count
    SeriesLength = @($rejects | Where-Object { $_ -match 'series has \d+ candle' }).Count
    Extension = @($rejects | Where-Object { $_ -match 'close extension .* below .* ATR' }).Count
    MissingHit = @($rejects | Where-Object { $_ -match 'confirmed CISD hit not found' }).Count
    IdentityMismatch = @($rejects | Where-Object { $_ -match 'identity mismatch' }).Count
    DirectionMismatch = @($rejects | Where-Object { $_ -match 'direction mismatch' }).Count
    TimeMismatch = @($rejects | Where-Object { $_ -match 'confirmation-time mismatch' }).Count
  }
}

$variants = @(
  [pscustomobject]@{ Label="A"; Name="Baseline"; Strong=$false; Extension=0.10; Series=1 },
  [pscustomobject]@{ Label="C_Original"; Name="Original strict 2 candles / 0.10 ATR"; Strong=$true; Extension=0.10; Series=2 },
  [pscustomobject]@{ Label="C_025"; Name="One candle / 0.025 ATR"; Strong=$true; Extension=0.025; Series=1 },
  [pscustomobject]@{ Label="C_050"; Name="One candle / 0.050 ATR"; Strong=$true; Extension=0.050; Series=1 },
  [pscustomobject]@{ Label="C_075"; Name="One candle / 0.075 ATR"; Strong=$true; Extension=0.075; Series=1 }
)
$results = @()
foreach ($variant in $variants) {
  $values = [ordered]@{}
  foreach ($key in $baseValues.Keys) { $values[$key] = $baseValues[$key] }
  $values["InpEntryRequireStrongCISD"] = if ($variant.Strong) { "true" } else { "false" }
  $values["InpEntryCISDMinConfirmATR"] = $variant.Extension.ToString([Globalization.CultureInfo]::InvariantCulture)
  $values["InpEntryCISDMinSeriesCandles"] = [string]$variant.Series
  $values["InpConfidenceFile"] = "SMC_Confidence_CISD_OOS_$($variant.Label).csv"
  $values["InpResultFile"] = "SMC_Results_v2_CISD_OOS_$($variant.Label).csv"

  $ini = Join-Path $reports ("cisd-oos-" + $variant.Label.ToLowerInvariant() + ".ini")
  $report = Join-Path $reports ("cisd-oos-" + $variant.Label.ToLowerInvariant())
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

  Write-Host "OOS $($variant.Label): $($variant.Name), $symbol H1, $fromDate-$toDate, fixed 0.01 lots, RR 1:1."
  Write-Host "All trades are simulated in MT5 Strategy Tester; no live or demo-chart orders are sent."
  $prior = Get-PriorLogLineCounts
  $started = Get-Date
  $process = Start-Process -FilePath $terminal -ArgumentList @("/portable", "/config:$ini") -PassThru
  if (-not $process.WaitForExit(900000)) {
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    throw "OOS $($variant.Label) MT5 Strategy Tester pass did not finish within 15 minutes."
  }
  $process.Refresh()
  $journal = Get-TesterJournalText -Started $started -PriorLineCounts $prior
  $journalPath = Join-Path $reports ("cisd-oos-" + $variant.Label.ToLowerInvariant() + ".log")
  $journal | Set-Content -Path $journalPath
  if ($process.ExitCode -ne 0) { throw "OOS $($variant.Label) tester exited with code $($process.ExitCode)." }
  if ($journal -notmatch '(?i)Test passed in') { throw "OOS $($variant.Label) did not log a completed Strategy Tester run." }

  $stats = Get-TesterSummary -Journal $journal -Label "OOS $($variant.Label)"
  $reasons = Get-ReasonCounts -Journal $journal
  $accepts = ([regex]::Matches($journal, '\[SMC-ENTRY-FILTER\]\s+ACCEPTED')).Count
  $results += [pscustomobject]@{
    Test = $variant.Label
    Configuration = $variant.Name
    StrongCISD = $variant.Strong
    MinSeriesCandles = $variant.Series
    MinExtensionATR = $variant.Extension
    NetProfit = $stats.Profit
    Trades = $stats.Trades
    WinRatePct = $stats.WinRate
    ProfitFactor = $stats.ProfitFactor
    EquityDrawdown = $stats.EquityDrawdown
    EquityDrawdownPct = $stats.EquityDrawdownPct
    Expectancy = $stats.Expectancy
    AcceptedSetups = $accepts
    RejectedSetups = $reasons.Rejected
    RejectedSeriesLength = $reasons.SeriesLength
    RejectedExtension = $reasons.Extension
    MissingCISDHit = $reasons.MissingHit
    IdentityMismatch = $reasons.IdentityMismatch
    DirectionMismatch = $reasons.DirectionMismatch
    ConfirmationTimeMismatch = $reasons.TimeMismatch
    Journal = (Split-Path -Leaf $journalPath)
    Report = (Split-Path -Leaf ($report + ".htm"))
  }
  Write-Host ("{0}: profit={1:N2} trades={2} winrate={3:N2}% PF={4:N3} DD={5:N2} ({6:N2}%) expectancy={7:N2}; accepted/rejected={8}/{9}; series/extension rejects={10}/{11}" -f
    $variant.Label,$stats.Profit,$stats.Trades,$stats.WinRate,$stats.ProfitFactor,$stats.EquityDrawdown,$stats.EquityDrawdownPct,$stats.Expectancy,$accepts,$reasons.Rejected,$reasons.SeriesLength,$reasons.Extension)
}

$csv = Join-Path $reports "cisd-oos-comparison.csv"
$markdown = Join-Path $reports "cisd-oos-comparison.md"
$results | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
$rows = @(
  "# Stronger CISD — untouched XAUUSD out-of-sample comparison",
  "",
  "Window: $fromDate to $toDate. The window is separate from the development sample, which ended 2025.05.26.",
  "Instrument/timeframes: $symbol, H1 OB -> M5 CISD. Fixed 0.01 lot, $10,000 deposit, 1:1 RR, identical capital guards and tester model.",
  "All candidates and thresholds were fixed before this OOS run: original 2-candle/0.10 ATR; and 1-candle minimum with 0.025, 0.050 and 0.075 ATR extension. A is the unchanged baseline.",
  "",
  "| Test | Filter | Net profit | Trades | Win rate | PF | Equity DD | Expectancy | Accepted / rejected | Series rejects | Extension rejects |",
  "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
)
foreach ($r in $results) {
  $rows += "| $($r.Test) | $($r.Configuration) | $([math]::Round($r.NetProfit,2)) | $($r.Trades) | $([math]::Round($r.WinRatePct,2))% | $([math]::Round($r.ProfitFactor,3)) | $([math]::Round($r.EquityDrawdown,2)) ($([math]::Round($r.EquityDrawdownPct,2))%) | $([math]::Round($r.Expectancy,2)) | $($r.AcceptedSetups) / $($r.RejectedSetups) | $($r.RejectedSeriesLength) | $($r.RejectedExtension) |"
}
$rows += ""
$rows += "The OOS window is a holdout evaluation, not a parameter-optimisation window. Do not re-tune against these same dates; any candidate selected here still requires a later forward/demo validation."
$rows += ""
$rows += "Historical Strategy Tester simulations only; no live or demo-chart trades were placed. Small trade counts are inconclusive."
$rows | Set-Content -Path $markdown -Encoding UTF8

$commonFiles = Join-Path $env:APPDATA "MetaQuotes/Terminal/Common/Files"
if (Test-Path $commonFiles) {
  Get-ChildItem -Path $commonFiles -File -Filter "*CISD_OOS_*.csv" -ErrorAction SilentlyContinue |
    Copy-Item -Destination $reports -Force
}
Write-Host "PASS: five predefined CISD variants completed on the untouched XAUUSD OOS window."
Write-Host "Comparison CSV: $csv"
Write-Host "Comparison report: $markdown"
