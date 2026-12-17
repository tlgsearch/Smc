#!/usr/bin/env python3
"""Fast, dependency-free CI checks for the SMC MQL5 repository."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
EA = ROOT / "SMC_OrderBlock_EA.mq5"
REQUIRED = [
    EA,
    ROOT / "SMC_OB_SelfTest.mqh",
    ROOT / "SMC_OB_TradeHooks.mqh",
    ROOT / "SMC_OB_EntryFilters.mqh",
    ROOT / "SMC_CISD_SelfTest.mqh",
    ROOT / "SMC_Connect_SelfTest.mqh",
    ROOT / "SMC_OB_PanelTest.mqh",
    ROOT / "SMC_OrderBlock_EA.ex5",
]

def fail(message: str) -> None:
    print(f"FAIL: {message}")
    raise SystemExit(1)

def count_mql_arguments(fragment: str) -> int:
    """Count top-level comma-separated MQL arguments, respecting strings/calls."""
    depth = 0
    quoted = False
    escaped = False
    count = 1
    for char in fragment:
        if quoted:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                quoted = False
            continue
        if char == '"':
            quoted = True
        elif char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
        elif char == "," and depth == 0:
            count += 1
    return count

def main() -> None:
    for path in REQUIRED:
        if not path.is_file():
            fail(f"required project file missing: {path.relative_to(ROOT)}")
    print("PASS: required EA, compiled artifact and self-test files exist")

    source = EA.read_text(encoding="utf-8", errors="replace")
    declared_inputs = set(re.findall(
        r"^\s*input\s+(?!group\b)[A-Za-z_][A-Za-z0-9_<>]*\s+([A-Za-z_][A-Za-z0-9_]*)\s*=",
        source,
        re.MULTILINE,
    ))
    if not declared_inputs:
        fail("no EA input declarations were detected")

    include_names = re.findall(r'^\s*#include\s+"([^"]+)"', source, re.MULTILINE)
    missing = [name for name in include_names if not (ROOT / name).is_file()]
    if missing:
        fail("missing local MQL5 include(s): " + ", ".join(missing))
    print(f"PASS: all {len(include_names)} local MQL5 includes resolve")

    for test_name in ("CSMCSelfTest", "CSMCCISDSelfTest", "CSMCConnSelfTest"):
        if test_name not in source:
            fail(f"EA does not wire expected self-test suite: {test_name}")
    if "InpRunSelfTest" not in source:
        fail("EA self-test switch InpRunSelfTest is missing")
    print("PASS: core deterministic self-test suites are wired into the EA")

    entry_filter_source = (ROOT / "SMC_OB_EntryFilters.mqh").read_text(encoding="utf-8", errors="replace")
    phase2_requirements = (
        "SMC_EntryFiltersPass",
        "SMC_RunEntryFilterSelfTests",
        "SMC_GetClosedATRRatio",
        "SMC_EntrySecondTFDirection",
        "liquidity sweep missing",
        "confirmed CISD hit not found",
        "fresh and tradable",
        "ATR volatility ratio unavailable",
    )
    missing_phase2 = [item for item in phase2_requirements if item not in entry_filter_source]
    if missing_phase2:
        fail("Phase 2 entry filter implementation is incomplete: " + ", ".join(missing_phase2))
    if "SMC_RunEntryFilterSelfTests()" not in source:
        fail("Phase 2 entry-filter self-tests are not wired into EA startup")
    call_match = re.search(r"SMC_EntryFiltersPass\(ob,e,setupCISD,PeriodSeconds\(g_obTF\),PeriodSeconds\(g_cisdTF\),([\s\S]*?)\);", source)
    if not call_match or not call_match.group(1).lstrip().startswith("entryReferencePrice,"):
        fail("Phase 2 entry-distance filter must use the same executable quote as order entry")
    if "double entryPx = entryReferencePrice;" not in source:
        fail("Phase 2 executable quote must be shared with confidence scoring")
    phase2_toggles = (
        "InpEntryRequireLiquiditySweep",
        "InpEntryRequireStrongCISD",
        "InpEntryRequireFreshOB",
        "InpEntryDistanceFilter",
        "InpEntryVolatilityFilter",
        "InpEntrySecondTF",
    )
    for name in phase2_toggles:
        if not re.search(rf"^\s*input\s+bool\s+{name}\s*=\s*false\s*;", source, re.MULTILINE):
            fail(f"Phase 2 filter {name} must be an independently switchable OFF-by-default input")
    print("PASS: six independent Phase 2 entry filters are implemented, self-tested and OFF by default")

    trade_source = (ROOT / "SMC_OB_TradeHooks.mqh").read_text(encoding="utf-8", errors="replace")
    guard_source = (ROOT / "SMC_OB_Guards.mqh").read_text(encoding="utf-8", errors="replace")
    panel_source = (ROOT / "SMC_OB_Panel.mqh").read_text(encoding="utf-8", errors="replace")
    demo_requirements = (
        "InpRequireDemoAccount = true",
        "SMC_LogDemoPreflight(tester)",
        "ACCOUNT_TRADE_MODE_DEMO",
        "SYMBOL_TRADE_STOPS_LEVEL",
        "SYMBOL_TRADE_FREEZE_LEVEL",
        "g_executionSafetyAllowed",
        "InpEnableTrading && g_executionSafetyAllowed",
        "g_trade.SetEnabled(p.tradeEnabled && g_executionSafetyAllowed)",
        "g_guard.RunSelfTests()",
        "g_guard.ClearHalt()",
        "risk_reset_equity",
    )
    for required in demo_requirements:
        if required not in source:
            fail(f"Phase 5 demo-only execution preflight is incomplete: {required}")
    if "risk_reset_equity" not in panel_source:
        fail("Phase 5 manual equity reset control is missing from the risk panel")
    if "GlobalVariablesFlush()" not in guard_source or "GlobalVariablesFlush()" not in trade_source:
        fail("Phase 5 persisted risk and open-position state must be flushed to terminal storage")
    for required in ("LossLimitBreached", "NextConsecutiveLossCount", "ConsecutiveLockActive",
                     "RunSelfTests", "2.0", "4.0"):
        if required not in guard_source:
            fail(f"Phase 5 deterministic capital-guard coverage missing: {required}")
    print("PASS: Phase 5 demo-only execution gate, broker preflight, durable state and risk guard tests are wired")

    retry_requirements = (
        "TRADE_RETCODE_MARKET_CLOSED",
        "m_deferredNextAttempt=now+30",
        "m_deferredAttempts>=5",
        "DeferredWindowOpen(m_deferredSignalTime",
        "RunDeferredRetrySelfTest",
        "IsDeferredOBTradable",
        "detector.FindById(m_deferredObId)",
    )
    missing_retry = [item for item in retry_requirements if item not in trade_source]
    if missing_retry:
        fail("market-closed retry safety is incomplete: " + ", ".join(missing_retry))
    if source.count("g_trade.RetryDeferredEntry(g_detector);") != 2:
        fail("bounded market-closed retries must be serviced by both OnTick and OnTimer with Order Block state validation")
    if "e.time, PeriodSeconds(g_cisdTF)" not in source:
        fail("deferred entries must expire against the original CISD confirmation window")
    print("PASS: market-closed entry retries are bounded, signal-expiring, and serviced on tick/timer")

    journal_fields = (
        "position_id", "open_time", "close_time", "symbol", "direction", "volume",
        "entry_price", "initial_sl", "initial_tp", "exit_price", "exit_reason", "ob_id",
        "cisd_id", "confidence_score", "confidence_trend", "confidence_quality",
        "confidence_impulse", "confidence_freshness", "confidence_retest", "confidence_height",
        "confidence_fvg", "confidence_cisd", "confidence_spread", "confidence_session",
        "confidence_sweep", "atr", "spread_points", "server_hour", "server_session_bucket",
        "mae_price", "mfe_price", "mae_r", "mfe_r", "risk_money", "gross_profit",
        "commission", "swap", "fee", "net_profit", "realised_r", "metadata_status",
        "confidence_trend_score", "market_trend", "atr_ratio", "volatility_band",
    )
    missing_journal = [field for field in journal_fields if f'"{field}"' not in trade_source]
    if missing_journal:
        fail("detailed trade journal is missing fields: " + ", ".join(missing_journal))

    header_call = re.search(
        r'FileWrite\(m_resultHandle,("position_id"[\s\S]*?)\);',
        trade_source,
    )
    row_call = re.search(
        r'uint written=FileWrite\(m_resultHandle,([\s\S]*?)\);\s*FileFlush',
        trade_source,
    )
    if not header_call or not row_call:
        fail("trade journal header or data-row FileWrite call is missing")
    actual_header = re.findall(r'"([^"]+)"', header_call.group(1))
    if tuple(actual_header) != journal_fields:
        fail("trade journal header order does not match the documented 45-column schema")
    if count_mql_arguments(row_call.group(1)) != len(journal_fields):
        fail("trade journal data row does not write exactly one value per header column")
    if len(set(actual_header)) != len(actual_header):
        fail("trade journal header contains duplicate columns")
    for required in (
        "RunResultJournalSelfTest", "UpdateOpenExcursions", "DealReasonText",
        "DEAL_FEE", "m_openRiskPrice", "equity_stop", "opposite_ob_target",
        "opposite_ob_retest", "SMC_Results_v3.csv",
    ):
        haystack = trade_source + source
        if required not in haystack:
            fail(f"trade journal diagnostic requirement missing: {required}")
    if "g_trade.RunResultJournalSelfTest()" not in source:
        fail("result journal self-test is not wired into the EA startup self-test")
    print("PASS: detailed trade journal covers entry/exit, score components, excursions and trading costs")

    confidence_source = (ROOT / "SMC_OB_Confidence.mqh").read_text(encoding="utf-8", errors="replace")
    confidence_requirements = (
        'input bool                       InpConfidenceMinScoreEnabled = false;',
        'input double                     InpConfidenceMinScore = 60.0;',
        'SMC_ConfidencePasses(setupScore,InpConfidenceMinScoreEnabled,InpConfidenceMinScore)',
        'SMC_RunConfidenceSelfTests()',
        'SMC_GetClosedATRRatio(_Symbol,g_cisdTF,InpATRPeriod,InpEntryATRAvgBars,atrRatio)',
        'SMC_ConfidenceTrendDirection',
        'SMC_ConfidenceVolatilityBand',
        '"market_trend", "atr_ratio", "volatility_band"',
    )
    for required in confidence_requirements:
        if required not in source + trade_source + confidence_source:
            fail(f"Phase 4 confidence scoring requirement missing: {required}")
    if "InpConfidenceMinScoreEnabled = false" not in source:
        fail("Phase 4 minimum score restriction must remain disabled by default")
    analysis_script = ROOT / "research" / "phase4_confidence_analysis.py"
    analysis_tests = ROOT / "ci" / "test_phase4_confidence_analysis.py"
    if not analysis_script.is_file() or not analysis_tests.is_file():
        fail("Phase 4 confidence analysis script or unit tests are missing")
    analysis_source = analysis_script.read_text(encoding="utf-8", errors="replace")
    for required in ("chronological_holdout", "profit_factor_r", "server_session_bucket",
                     "volatility_band", "market_trend", "score_bucket"):
        if required not in analysis_source:
            fail(f"Phase 4 analysis missing required view or metric: {required}")
    print("PASS: Phase 4 confidence metadata, disabled-by-default score gate and analysis tooling are wired")

    presets = sorted((ROOT / "presets").rglob("*.set"))
    if not presets:
        fail("no MT5 .set presets found")
    checked = 0
    for preset in presets:
        seen = set()
        for line_number, raw in enumerate(preset.read_text(encoding="utf-8-sig", errors="replace").splitlines(), 1):
            line = raw.strip()
            if not line or line.startswith((";", "#")):
                continue
            if "=" not in line:
                fail(f"{preset.relative_to(ROOT)}:{line_number}: expected key=value")
            key, value = (part.strip() for part in line.split("=", 1))
            if not key or not value:
                fail(f"{preset.relative_to(ROOT)}:{line_number}: empty key or value")
            if key in seen:
                fail(f"{preset.relative_to(ROOT)}:{line_number}: duplicate setting {key}")
            if key not in declared_inputs:
                fail(f"{preset.relative_to(ROOT)}:{line_number}: unknown EA input {key}")
            seen.add(key)
        checked += 1
    print(f"PASS: {checked} MT5 presets contain valid, unique EA input names")

    phase2_expected = {
        "A_Baseline.set": (False, False, False),
        "B_LiquiditySweep.set": (True, False, False),
        "C_StrongerCISD.set": (False, True, False),
        "D_FreshOB.set": (False, False, True),
    }
    sweep_key = "InpEntryRequireLiquiditySweep"
    strong_key = "InpEntryRequireStrongCISD"
    fresh_key = "InpEntryRequireFreshOB"
    extra_keys = ("InpEntryDistanceFilter", "InpEntryVolatilityFilter", "InpEntrySecondTF")
    for filename, expected in phase2_expected.items():
        path = ROOT / "presets" / "Phase2" / filename
        if not path.is_file():
            fail(f"Phase 2 comparison preset missing: {path.relative_to(ROOT)}")
        values = {}
        for raw in path.read_text(encoding="utf-8-sig", errors="replace").splitlines():
            line = raw.strip()
            if line and not line.startswith((";", "#")) and "=" in line:
                key, value = (part.strip() for part in line.split("=", 1))
                values[key] = value.lower()
        actual = tuple(values.get(key) == "true" for key in (sweep_key, strong_key, fresh_key))
        if actual != expected:
            fail(f"{filename} does not enable only its designated A-D experiment: {actual}")
        if any(values.get(key) != "false" for key in extra_keys):
            fail(f"{filename} must leave entry-distance, volatility and second-timeframe filters OFF")
    print("PASS: Phase 2 A-D presets isolate one filter at a time; E is not preselected")

    # Phase 5 paired demo presets differ only by target RR and lane-isolation metadata.
    phase5_dir = ROOT / "presets" / "Phase5"
    phase5_files = {
        "RR_Forward_Baseline_1R.set": {"InpTargetRR": "1.0", "InpMagic": "2026121705"},
        "RR_Forward_Comparison_125R.set": {"InpTargetRR": "1.25", "InpMagic": "2026121706"},
    }
    phase5_values = {}
    for filename, expected_values in phase5_files.items():
        path = phase5_dir / filename
        if not path.is_file():
            fail(f"Phase 5 forward preset missing: {path.relative_to(ROOT)}")
        values = {}
        for raw in path.read_text(encoding="utf-8-sig", errors="replace").splitlines():
            line = raw.strip()
            if line and not line.startswith((";", "#")) and "=" in line:
                key, value = (part.strip() for part in line.split("=", 1))
                values[key] = value
        for key, expected_value in expected_values.items():
            if values.get(key) != expected_value:
                fail(f"{filename} expected {key}={expected_value}")
        for key, expected_value in {
            "InpRequireDemoAccount": "true", "InpEnableTrading": "true", "InpLots": "0.01",
            "InpRiskPercentMode": "false", "InpCapitalGuards": "true",
            "InpGuardDailyLoss": "2.0", "InpGuardWeeklyLoss": "4.0",
            "InpGuardMaxConsec": "5", "InpGuardEquityStop": "12.0",
        }.items():
            if values.get(key) != expected_value:
                fail(f"{filename} expected shared demo/risk setting {key}={expected_value}")
        for key in ("InpEntryRequireLiquiditySweep", "InpEntryRequireStrongCISD",
                    "InpEntryRequireFreshOB", "InpEntryDistanceFilter",
                    "InpEntryVolatilityFilter", "InpEntrySecondTF"):
            if values.get(key) != "false":
                fail(f"{filename} must leave strategy filter {key} OFF for isolated RR comparison")
        phase5_values[filename] = values
    phase5_diff = {key for key in phase5_values["RR_Forward_Baseline_1R.set"]
                   if phase5_values["RR_Forward_Baseline_1R.set"][key] !=
                   phase5_values["RR_Forward_Comparison_125R.set"][key]}
    expected_diff = {"InpMagic", "InpTargetRR", "InpConfidenceFile", "InpResultFile", "InpConfigProfile"}
    if phase5_diff != expected_diff:
        fail(f"Phase 5 paired presets differ beyond allowed lane isolation fields: {sorted(phase5_diff)}")
    rr_report_tool = ROOT / "research" / "forward-validation" / "compare_rr_forward.py"
    rr_report_tests = ROOT / "ci" / "test_phase5_forward_configs.py"
    if not rr_report_tool.is_file() or not rr_report_tests.is_file():
        fail("Phase 5 forward comparison tool or tests are missing")
    print("PASS: Phase 5 1:1/1.25:1 demo presets have matched risk, distinct magic/journals and isolated RR setting")

    # Stronger-CISD calibration must distinguish missing event metadata from a
    # genuine one-candle series rejection and must be evaluated on a disjoint holdout.
    for required in (
        "confirmed CISD hit not found",
        "CISD identity mismatch",
        "CISD direction mismatch",
        "CISD confirmation-time mismatch",
        "CISD series has %d candle(s)",
        "CISD close extension %.3f ATR",
    ):
        if required not in entry_filter_source:
            fail(f"strong-CISD diagnostics are missing: {required}")
    if "g_conn.HitsOfSeq(e.seqId,matchingHits)" not in source:
        fail("strong-CISD filter must retrieve its immutable matching hit snapshot by sequence")
    if "one-candle CISD at 0.05 ATR" not in entry_filter_source:
        fail("strong-CISD self-tests must cover a one-candle CISD at a lower threshold")
    oos_runner = ROOT / "scripts" / "windows-ci" / "Run-Phase2-CISD-OOS.ps1"
    if not oos_runner.is_file():
        fail("strong-CISD OOS comparison runner is missing")
    oos_source = oos_runner.read_text(encoding="utf-8", errors="replace")
    for required in (
        '$fromDate = "2025.05.27"',
        '$toDate = "2026.12.14"',
        'Extension=0.025; Series=1',
        'Extension=0.050; Series=1',
        'Extension=0.075; Series=1',
        'Extension=0.10; Series=2',
        'Model=4',
        'SMC_Results_v2_CISD_OOS_',
        'SMC_Confidence_CISD_OOS_',
    ):
        if required not in oos_source:
            fail(f"strong-CISD OOS runner is missing a required holdout/control setting: {required}")
    if "run_phase2_cisd_oos" not in (ROOT / ".github" / "workflows" / "smc-windows-mt5-ci.yml").read_text(encoding="utf-8"):
        fail("strong-CISD holdout comparison is not wired into the Windows MT5 workflow")
    selftest_runner = (ROOT / "scripts" / "windows-ci" / "Run-SelfTests.ps1").read_text(encoding="utf-8", errors="replace")
    if "WaitForExit(600000)" not in selftest_runner:
        fail("MT5 deterministic self-test process must have a bounded ten-minute timeout")
    if "WaitForExit(900000)" not in oos_source:
        fail("each stronger-CISD OOS tester pass must have a bounded fifteen-minute timeout")
    print("PASS: stronger-CISD diagnostics, exact hit lookup, one-candle tests, disjoint OOS matrix and bounded MT5 process timeouts are wired")

    # Phase 6 one-factor-at-a-time H1 OB -> M5 CISD connection diagnostics.
    phase6_runner = ROOT / "scripts" / "windows-ci" / "Run-Phase6-Connection-Diagnostics.ps1"
    phase6_tests = ROOT / "ci" / "test_phase6_connection_diagnostics.py"
    phase6_docs = ROOT / "docs" / "PHASE_6_CONNECTION_DIAGNOSTICS.md"
    if not phase6_runner.is_file() or not phase6_tests.is_file() or not phase6_docs.is_file():
        fail("Phase 6 connection-diagnostic runner, tests or documentation are missing")
    phase6_source = phase6_runner.read_text(encoding="utf-8", errors="replace")
    for required in (
        "RR_Forward_Baseline_1R.set",
        "trend-off", "mitigation-off", "multi-retest",
        "InpTrendFilter", "InpConnMitigationStops", "InpConnRetestMode",
        "InpTargetRR", "InpLots", "InpGuardDailyLoss", "InpGuardWeeklyLoss",
        "InpGuardMaxConsec", "InpGuardEquityStop",
        "[TESTER_STATS]", "rawCISD=", "SMC-ENTRY-FILTER",
        "WinRatePct", "ProfitFactor", "EquityDrawdownPct",
        "Model=4", "2023.10.01", "2026.12.15",
    ):
        if required not in phase6_source:
            fail(f"Phase 6 connection-diagnostic runner is missing required control or metric: {required}")
    connection_source = (ROOT / "SMC_Connect_Engine.mqh").read_text(encoding="utf-8", errors="replace")
    if "m_st.cisdConfirmedRaw++;" not in connection_source:
        fail("Phase 6 raw confirmed-CISD diagnostic counter is not incremented")
    if not re.search(r"rawCISD=%d trendAccepted=%d trendRejected=%d", connection_source):
        fail("Phase 6 connection summary does not expose raw, trend-accepted and trend-rejected CISD counts")
    print("PASS: Phase 6 connection-diagnostic matrix, raw CISD instrumentation and Strategy Tester metrics are wired")

    print("NOTE: MetaEditor compilation and Strategy Tester execution require a Windows MT5 environment; this Linux CI job does not claim to perform either.")
    print("PASS: SMC repository validation completed")

if __name__ == "__main__":
    main()
