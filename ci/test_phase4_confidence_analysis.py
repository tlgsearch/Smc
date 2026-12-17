import sys
import unittest
from datetime import datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "research"))
import phase4_confidence_analysis as analysis


def sample(index, score, r, direction="BUY", session="server_08_15",
           trend="bullish", ratio=1.0, volatility="normal"):
    opened = datetime(2026, 1, 1) + timedelta(days=index)
    return {
        "open_time": opened,
        "close_time": opened + timedelta(hours=1),
        "direction": direction,
        "score": score,
        "session": session,
        "realised_r": r,
        "net_profit": r * 10.0,
        "market_trend": trend,
        "atr_ratio": ratio,
        "volatility_band": volatility,
        "metadata_status": "complete",
        "symbol": "XAUUSD",
    }


class Phase4ConfidenceAnalysisTests(unittest.TestCase):
    def test_score_bucket_boundaries(self):
        self.assertEqual(analysis.score_bucket(0), "0-59.9")
        self.assertEqual(analysis.score_bucket(59.99), "0-59.9")
        self.assertEqual(analysis.score_bucket(60), "60-69.9")
        self.assertEqual(analysis.score_bucket(70), "70-79.9")
        self.assertEqual(analysis.score_bucket(80), "80-89.9")
        self.assertEqual(analysis.score_bucket(90), "90-100")
        self.assertEqual(analysis.score_bucket(100), "90-100")
        self.assertEqual(analysis.score_bucket(100.1), "invalid")

    def test_volatility_buckets_match_ea_limits(self):
        self.assertEqual(analysis.volatility_bucket(None), "unavailable")
        self.assertEqual(analysis.volatility_bucket(0), "unavailable")
        self.assertEqual(analysis.volatility_bucket(0.799), "low")
        self.assertEqual(analysis.volatility_bucket(0.8), "normal")
        self.assertEqual(analysis.volatility_bucket(1.2), "normal")
        self.assertEqual(analysis.volatility_bucket(1.201), "high")

    def test_metrics_include_cost_adjusted_realised_r(self):
        rows = [sample(0, 60, 1.0), sample(1, 80, -0.5), sample(2, 70, 0.0)]
        metrics = analysis.trade_metrics(rows)
        self.assertEqual(metrics["trades"], 3)
        self.assertEqual(metrics["wins"], 1)
        self.assertEqual(metrics["losses"], 1)
        self.assertEqual(metrics["breakeven"], 1)
        self.assertAlmostEqual(metrics["win_rate_pct"], 100.0 / 3.0)
        self.assertAlmostEqual(metrics["profit_factor_r"], 2.0)
        self.assertAlmostEqual(metrics["expectancy_r"], 0.5 / 3.0)
        self.assertAlmostEqual(metrics["net_profit"], 5.0)
        self.assertAlmostEqual(metrics["max_drawdown_r"], 0.5)

    def test_chronological_split_uses_close_time(self):
        rows = [sample(2, 80, 1), sample(0, 60, 1), sample(1, 70, -1), sample(3, 90, 1)]
        train, holdout = analysis.chronological_split(rows, 0.75)
        self.assertEqual(len(train), 3)
        self.assertEqual(len(holdout), 1)
        self.assertLess(train[-1]["close_time"], holdout[0]["close_time"])

    def test_threshold_sweep_does_not_mutate_or_drop_baseline(self):
        rows = [sample(0, 55, 1), sample(1, 65, -1), sample(2, 85, 1), sample(3, 95, -1)]
        sweep = analysis.threshold_sweep(rows, thresholds=(0, 70, 90))
        base = [x for x in sweep if x["threshold"] == 0 and x["sample"] == "all"][0]
        strict = [x for x in sweep if x["threshold"] == 90 and x["sample"] == "all"][0]
        self.assertEqual(base["trades"], 4)
        self.assertEqual(strict["trades"], 1)
        self.assertEqual(strict["expectancy_r"], -1.0)
        self.assertEqual(len(rows), 4)

    def test_normalize_row_derives_labels_and_validates_direction(self):
        raw = {
            "open_time": "2026.01.01 00:00:00",
            "close_time": "2026.01.01 01:00:00",
            "direction": "sell",
            "confidence_score": "75.6",
            "server_session_bucket": "server_16_23",
            "realised_r": "-1.0",
            "net_profit": "-12.5",
            "market_trend": "bearish",
            "atr_ratio": "1.25",
            "volatility_band": "high",
        }
        row = analysis.normalize_row(raw, 2)
        self.assertEqual(row["direction"], "SELL")
        self.assertEqual(row["volatility_band"], "high")
        self.assertEqual(row["market_trend"], "bearish")
        raw["direction"] = "LONG"
        with self.assertRaises(ValueError):
            analysis.normalize_row(raw, 3)

    def test_recovered_trade_without_confidence_is_not_bucketed_as_zero(self):
        raw = {
            "open_time": "2026.01.01 00:00:00",
            "close_time": "2026.01.01 01:00:00",
            "direction": "BUY",
            "confidence_score": "0.0",
            "server_session_bucket": "server_08_15",
            "realised_r": "1.0",
            "net_profit": "10.0",
            "market_trend": "neutral_or_unfiltered",
            "atr_ratio": "",
            "volatility_band": "unavailable",
            "metadata_status": "recovered_incomplete",
        }
        row = analysis.normalize_row(raw, 2)
        self.assertIsNone(row["score"])
        self.assertEqual(analysis.score_bucket(row["score"]), "unavailable")
        sweep = analysis.threshold_sweep([row], thresholds=(0, 60))
        self.assertEqual(next(x for x in sweep if x["threshold"] == 0 and x["sample"] == "all")["trades"], 1)
        self.assertEqual(next(x for x in sweep if x["threshold"] == 60 and x["sample"] == "all")["trades"], 0)

    def test_report_contains_all_required_context_views(self):
        rows = [
            sample(0, 64.4, 1.0, "BUY", "server_08_15", "bullish", 0.7, "low"),
            sample(1, 85.0, -1.0, "SELL", "server_16_23", "bearish", 1.4, "high"),
            sample(2, 63.2, 0.5, "BUY", "server_00_07", "neutral_or_unfiltered", 1.0, "normal"),
        ]
        report, tables = analysis.build_report(rows, "sample.csv")
        for heading in ("Score bands", "BUY and SELL", "Trading session", "Market volatility",
                        "Trend direction", "minimum-score sensitivity"):
            self.assertIn(heading, report)
        self.assertEqual({x["group"] for x in tables["score_bands"]}, {"60-69.9", "80-89.9"})
        self.assertEqual(len(tables["threshold_sweep"]), 30)


if __name__ == "__main__":
    unittest.main()
