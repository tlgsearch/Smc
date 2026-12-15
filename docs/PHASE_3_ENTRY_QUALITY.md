# Phase 3 — SMC Entry Decision Engine

**Branch:** `feature/phase-3-entry-quality-engine`  
**Base:** Phase 2 branch `feature/phase-2-trade-risk-protection`  
**Status:** Source and documentation changes committed; MetaEditor compilation and MT5 validation remain outstanding.

## Objective

A confirmed HTF Order Block + LTF CISD candidate must pass a configurable quality gate before it reaches `CSMCTradeEngine.OnSignal()`. The confidence score now affects the entry decision. Rejected candidates are logged with the specific reason or reasons.

## Default entry-quality settings

| Setting | Default | Behaviour |
|---|---:|---|
| Minimum confidence | 75/100 | Rejects lower-scoring candidates. Set to 0 to disable this gate. |
| Minimum OB relative strength | 1.5 | Checks the strongest displacement body against the prior average body. |
| Minimum displacement body | 55% | Checks the strongest directional leg candle body divided by range. |
| Minimum net displacement | 2.5 ATR | Checks the OB-to-BOS net move relative to ATR measured at the OB. |
| Maximum OB height | 1.5 ATR | Rejects excessively wide zones. |
| Maximum OB entry age | 60 OB-timeframe bars | The entry gate rejects stale OBs. Set `InpQualityMaxOBAgeBars=0` for no entry-age limit. The separate OB lifecycle input `InpMaxAgeBars` remains 0/unlimited by default and is not changed by this quality filter. |
| Maximum retests | 2 | Rejects third and later retests. Set 0 for unlimited retests. |
| Minimum CISD close-through | 0.05 OB ATR | Requires a close through the CISD confirmation level in the trade direction. |
| Require FVG | Off | Optional hard requirement for a valid FVG in the displacement leg. |
| Minimum FVG size | 0.05 OB ATR | Applied when FVG is required. |
| Reject late FVG | Off | Optional rejection of FVGs linked after OB confirmation. |
| Require liquidity sweep | Off | Optional hard requirement for a preceding liquidity sweep. |
| Maximum sweep age | 10 CISD bars | Applied when a sweep is required. |

A numeric threshold of zero disables its corresponding gate where the input description says so. FVG and liquidity-sweep requirements are optional because the existing strategy can run without those components. To require a sweep, enable the CISD liquidity-sweep component and set **Require liquidity sweep** to true.

## Confidence score changes

The score remains 0–100 and the component maximum values sum to 100. Retest quality and sweep recency now contribute non-zero points. CISD scoring measures a directional close-through rather than absolute distance, and the FVG contribution reflects measured gap size and whether the gap was linked late. OB age uses monitored OB bars where available. The weights remain provisional heuristics, not fitted probabilities or a promise of positive expectancy.

## Entry decision order

1. The connection engine emits a live confirmed HTF OB + LTF CISD event through the existing closed-candle pipeline.
2. The EA loads the referenced OB and calculates the confidence score.
3. Quality gates validate OB data, confidence, relative strength, displacement body, net displacement, zone height, age, retest count and directional CISD close-through.
4. Optional FVG and liquidity-sweep requirements are checked.
5. The EA records QUALITY_ACCEPT or QUALITY_REJECT with all failing conditions. Only ACCEPT candidates are passed to the existing trade engine.
6. Phase 2 risk sizing, margin checks, broker execution confirmation and capital guards still run after the quality decision. Passing Phase 3 does not bypass Phase 2.

## Signal audit

With decision logging enabled, each live confirmed candidate is appended to `SMC_Decisions.csv` in the MT5 Common Files folder. The row records time, symbol, OB ID, direction, QUALITY_ACCEPT/QUALITY_REJECT, decision reason, total score, score band and principal quality measurements. The Journal also prints the decision and reason. The existing `SMC_Confidence.csv` remains the component-level score ledger.

## Validation checklist

| Test | Expected result |
|---|---|
| Score below minimum | Candidate rejected; score and threshold are recorded. |
| Score meets minimum and all other gates pass | Candidate accepted and handed to the Phase 2 trade engine. |
| Relative strength / body / displacement below threshold | Candidate rejected with the failing metric and threshold. |
| OB height exceeds maximum | Candidate rejected. |
| OB reaches 61 monitored bars | The entry-quality gate rejects a new candidate with the default 60-bar entry-age limit. The OB object's lifecycle/visual expiry remains separately controlled by `InpMaxAgeBars`. |
| Third retest | Candidate rejected with default maximum of two. |
| CISD close on the wrong side of its level | Candidate rejected. |
| CISD close-through under 0.05 ATR | Candidate rejected. |
| Required FVG missing, invalid or too small | Candidate rejected. |
| Late FVG with late-FVG rejection enabled | Candidate rejected. |
| Required sweep missing or older than 10 CISD bars | Candidate rejected. |
| Decision log enabled | One audit row per live confirmed candidate, including rejected candidates. |
| Decision log disabled | Journal decision messages remain; CSV output is suppressed. |
| Phase 2 risk guard blocks an accepted signal | It remains blocked by Phase 2; Phase 3 does not override risk protection. |
| Historical scan | Historical events do not send trades; existing historical-mode handling remains unchanged. |

Run the `InpRunSelfTest` decision-gate checks, compile the EA in MetaEditor (F7), then run Strategy Tester and demo checks covering BUY and SELL, each rejection path, and accepted entries. Compare the decision CSV with the trade result CSV to review accepted and rejected candidates. Select a score threshold from forward/out-of-sample evidence, not by optimising only the same test interval.

**Release gate:** source changes are committed, but MetaEditor compilation, Strategy Tester regression and demo execution tests have not been run in this environment. Do not treat this branch as a validated live-trading release.
