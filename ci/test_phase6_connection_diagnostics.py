from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASELINE_PATH = ROOT / "presets" / "Phase5" / "RR_Forward_Baseline_1R.set"
RUNNER_PATH = ROOT / "scripts" / "windows-ci" / "Run-Phase6-Connection-Diagnostics.ps1"
ENGINE_PATH = ROOT / "SMC_Connect_Engine.mqh"
WORKFLOW_PATH = ROOT / ".github" / "workflows" / "smc-windows-mt5-ci.yml"


def read_set(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8-sig").splitlines():
        line = raw.strip()
        if not line or line.startswith((";", "#")):
            continue
        key, value = (part.strip() for part in line.split("=", 1))
        if key in values:
            raise AssertionError(f"duplicate preset key {key} in {path}")
        values[key] = value
    return values


def phase6_values(baseline: dict[str, str], variant: str) -> dict[str, str]:
    values = dict(baseline)
    overrides = {
        "baseline": {},
        "trend-off": {"InpTrendFilter": "false"},
        "mitigation-off": {"InpConnMitigationStops": "false"},
        "multi-retest": {"InpConnRetestMode": "1"},
    }
    if variant not in overrides:
        raise ValueError(variant)
    values.update(overrides[variant])
    values["InpLogLevel"] = "2"
    values["InpConfidenceFile"] = f"SMC_Confidence_Phase6_{variant}.csv"
    values["InpResultFile"] = f"SMC_Results_Phase6_{variant}.csv"
    values["InpConfigProfile"] = f"phase6-{variant}"
    return values


class Phase6ConnectionVariantTests(unittest.TestCase):
    def setUp(self) -> None:
        self.assertTrue(BASELINE_PATH.is_file())
        self.baseline = read_set(BASELINE_PATH)

    def test_four_runs_use_the_approved_phase5_baseline(self) -> None:
        self.assertEqual(self.baseline["InpTrendFilter"], "true")
        self.assertEqual(self.baseline["InpTrendATRMult"], "2.5")
        self.assertEqual(self.baseline["InpConnMitigationStops"], "true")
        self.assertEqual(self.baseline["InpConnRetestMode"], "0")
        self.assertEqual(self.baseline["InpTargetRR"], "1.0")
        self.assertEqual(self.baseline["InpLots"], "0.01")
        self.assertEqual(self.baseline["InpRiskPercentMode"], "false")
        self.assertEqual(self.baseline["InpRequireDemoAccount"], "true")

    def test_each_comparison_changes_exactly_one_strategy_variable(self) -> None:
        common = phase6_values(self.baseline, "baseline")
        for variant, expected in (
            ("trend-off", {"InpTrendFilter"}),
            ("mitigation-off", {"InpConnMitigationStops"}),
            ("multi-retest", {"InpConnRetestMode"}),
        ):
            candidate = phase6_values(self.baseline, variant)
            differences = {
                key for key in common
                if common[key] != candidate[key]
                and key not in {"InpConfidenceFile", "InpResultFile", "InpConfigProfile"}
            }
            self.assertEqual(differences, expected, variant)
            self.assertEqual(candidate["InpTargetRR"], "1.0")
            self.assertEqual(candidate["InpLots"], "0.01")
            self.assertEqual(candidate["InpRiskPercentMode"], "false")
            self.assertEqual(candidate["InpGuardDailyLoss"], "2.0")
            self.assertEqual(candidate["InpGuardWeeklyLoss"], "4.0")
            self.assertEqual(candidate["InpGuardMaxConsec"], "5")
            self.assertEqual(candidate["InpGuardEquityStop"], "12.0")

    def test_variants_have_distinct_report_journals_and_baseline_lane(self) -> None:
        variants = ("baseline", "trend-off", "mitigation-off", "multi-retest")
        confidence = [phase6_values(self.baseline, v)["InpConfidenceFile"] for v in variants]
        results = [phase6_values(self.baseline, v)["InpResultFile"] for v in variants]
        self.assertEqual(len(set(confidence)), len(variants))
        self.assertEqual(len(set(results)), len(variants))
        self.assertEqual(phase6_values(self.baseline, "baseline")["InpTrendFilter"], "true")

    def test_runner_reports_all_requested_metrics_and_is_tester_only(self) -> None:
        self.assertTrue(RUNNER_PATH.is_file())
        runner = RUNNER_PATH.read_text(encoding="utf-8")
        for required in (
            "trend-off", "mitigation-off", "multi-retest",
            "Model=4", "[TESTER_STATS]", "rawCISD=",
            "SMC-ENTRY-FILTER", "CompletedTrades", "WinRatePct",
            "ProfitFactor", "EquityDrawdownPct",
            "2023.10.01", "2026.12.15", "1500000",
            "ShutdownTerminal=1",
        ):
            self.assertIn(required, runner)
        self.assertIn("Strategy Tester simulations", runner)
        self.assertIn("InpRequireDemoAccount", runner)

    def test_connection_engine_counts_confirmations_before_trend_rejection(self) -> None:
        self.assertTrue(ENGINE_PATH.is_file())
        engine = ENGINE_PATH.read_text(encoding="utf-8")
        self.assertIn("int               cisdConfirmedRaw;", engine)
        self.assertIn("m_st.cisdConfirmedRaw++;", engine)
        self.assertIn("rawCISD=%d trendAccepted=%d trendRejected=%d", engine)
        increment = engine.index("m_st.cisdConfirmedRaw++;")
        trend = engine.index("if(!TrendOK(m_seq[q].dir, c.confirmTime, tscore))", increment)
        self.assertLess(increment, trend)

    def test_workflow_has_manual_and_tagged_phase6_trigger(self) -> None:
        self.assertTrue(WORKFLOW_PATH.is_file())
        workflow = WORKFLOW_PATH.read_text(encoding="utf-8")
        self.assertIn("run_phase6_connection_diagnostics", workflow)
        self.assertIn("[phase6-connection-diagnostics]", workflow)
        self.assertIn("Run-Phase6-Connection-Diagnostics.ps1", workflow)


if __name__ == "__main__":
    unittest.main()
