# Recommended settings packages

Each package ships two files:

* `<name>.set` - MT5 input preset. Load it in the EA properties dialog (Load button)
  or in the Strategy Tester Inputs tab. It carries every input, including the trend gate.
* `<name>.cfg` - runtime profile for the on-chart panel. Type the package name in the
  panel's CONFIGURATION field and press Load.

**Trading is ON in every package.** Every shipped `.set` preset also enables the Phase 2 capital
protection stack: 2% daily equity loss, 4% weekly equity loss, five consecutive losses, 12% equity
high-water stop and spread capped at 3% of R. The optional volatility guard remains off. These
limits block new entries; the high-water stop also requests closure of the EA position. They are
safeguards, not evidence of profitability or a guarantee against gaps, slippage or broker failure.

Load packages on a demo account first, or switch Trade execution off in the panel for signal-only
use. Opposite-block exit remains OFF because it was not part of the tested rule set.

| Package | Swing | Displacement | Trend gate | Instruments |
|---|---|---|---|---|
| SMC_1_BestOverall | 4 | 2.0 ATR | 1.5 ATR | all 19 instruments |
| SMC_2_Forex | 4 | 2.0 ATR | 1.5 ATR | FX majors: EURUSD GBPUSD USDJPY USDCHF AUDUSD USDCAD NZDUSD |
| SMC_3_Metals | 4 | 1.5 ATR | 1.5 ATR | XAUUSD only (silver showed no edge) |
| SMC_4_Indices | 4 | 2.0 ATR | 1.5 ATR | US500 GER30 UK100 US30 |
| SMC_5_Safest | 5 | 2.0 ATR | 2.0 ATR | all 19 instruments |
| SMC_6_HighestExpectancy | 4 | 1.5 ATR | 1.5 ATR | XAUUSD only |
| SMC_7_HighestRobustness | 4 | 2.0 ATR | 1.5 ATR | all 19 instruments |


## Phase 3 entry quality defaults

All 39 shipped `.set` presets now include the Phase 3 entry-quality controls: minimum confidence 75/100, relative strength 1.5, displacement body 55%, net impulse 2.5 ATR, maximum OB height 1.5 ATR, maximum entry age 60 OB-timeframe bars, maximum retests 2, and a 0.05 ATR directional CISD close-through. FVG and sweep are optional hard requirements and remain OFF by default. Decision logging is enabled to `SMC_Decisions.csv`. The entry-age filter is separate from `InpMaxAgeBars`, which retains its original unlimited lifecycle default. Historical performance figures documented in package notes were measured before this Phase 3 gate and must be re-tested with these settings; do not assume those figures carry over.

## Notes per package

* **SMC_1_BestOverall** - Best overall AND highest robustness. IS +0.143 R / OOS +0.144 R, PF 1.34, DD 12 R, 565 trades.
* **SMC_2_Forex** - Same parameters as package 1, restricted to FX majors: +0.167 R, PF 1.40, DD 8 R.
* **SMC_3_Metals** - Gold: +0.422 R, PF 2.46, DD 3 R on 45 trades. Strong sign, uncertain level.
* **SMC_4_Indices** - Strongest asset class at disp 2.00: +0.241 R, PF 1.64, DD 4 R, 4 of 4 symbols positive.
* **SMC_5_Safest** - Fewest trades, smallest drawdown: +0.158 R, PF 1.38, DD 11 R, ~200 trades/year.
* **SMC_6_HighestExpectancy** - Highest expectancy found (+0.422 R) but it rests on one instrument and 45 trades.
* **SMC_7_HighestRobustness** - Identical to package 1 - the best performer is also the most stable configuration.

Packages 1, 2, 4 and 7 share the same parameters and differ only in which
instruments you attach them to; packages 3 and 6 are likewise identical.
Four distinct parameter sets in total.


## Phase 4 — Trend and directional filtering

All shipped presets now include the Phase 4 trend controls. Each preset retains its existing `InpTrendBars`, `InpTrendATRMult` and `InpTrendFilter` values; the independent trend ATR period defaults to 14. The new choppiness/efficiency, higher-timeframe confirmation and structure-alignment filters default OFF so they can be evaluated one at a time. `InpTestDirectionMode=0` keeps BOTH BUY and SELL active. The optional BUY-only and SELL-only values are for controlled Strategy Tester comparisons, not automatic production restrictions. The historical performance figures above predate Phases 3 and 4; re-test with the updated presets before relying on them.
