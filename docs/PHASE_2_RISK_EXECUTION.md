# Phase 2 — Trade Execution and Risk Protection

**Project:** PrimeSecure SMC MT5 Expert Advisor  
**Implementation branch:** `feature/phase-2-trade-risk-protection`  
**Status:** Source and configuration changes committed; MetaEditor compilation and MT5 regression testing are still required.

## Objective

Make the EA fail safely when it cannot calculate account-currency risk, determine broker margin requirements, or confirm that an order was actually filled. Make capital-protection limits enabled, persistent and visible.

## 1. Risk-based volume calculation

When **Risk % sizing** is selected, the EA now:

1. Reads current account equity and computes the risk budget as `equity × riskPercent / 100`.
2. Calls `OrderCalcProfit()` for the broker's minimum valid volume on the proposed BUY or SELL from entry to the actual block-edge stop. It normalizes that result to a per-lot account-currency loss. This avoids assuming that a symbol permits a 1.0-lot request.
3. Computes raw volume as `risk budget / normalized one-lot stop loss`.
4. Rounds volume **down** to `SYMBOL_VOLUME_STEP`.
5. Rejects a calculated volume below `SYMBOL_VOLUME_MIN`; it does not increase it to the minimum.
6. Recalculates the expected loss using the rounded volume and refuses the entry if that result exceeds the budget.

If equity, stop-loss calculation, symbol volume metadata or the final risk calculation is invalid, the risk-sized entry is refused. It **does not fall back to the fixed-lot setting**.

The fixed-lot option remains available as a separate explicit mode. Risk-percent mode remains a selectable setting; the historical Phase 1 tester run used fixed 0.01 lots and is not silently changed by this phase.

### Risk estimate limitation

`OrderCalcProfit()` estimates the price-based profit/loss in account currency using the current market environment. Actual fill price can differ from the requested price. The EA recalculates risk from the confirmed fill/position where possible and logs a warning if the fill-based stop-loss estimate exceeds the original risk budget. Gaps, slippage, commission, swaps and execution conditions can still make realised loss differ from the pre-trade estimate. The calculation is not a guaranteed maximum-loss amount.

## 2. Margin validation

Before submitting an order, the EA calls `OrderCalcMargin()` at the current bid/ask for the proposed direction and volume.

- It retains a 10% free-margin reserve.
- If the requested volume does not fit, it uses a bounded binary search over the broker's valid volume steps to find the largest size that fits, without rounding up.
- It refuses the entry if even the minimum permitted volume cannot fit.
- If the margin calculation itself fails or returns invalid data, the EA refuses the entry. It does not pass an unverified volume to the broker.

The final margin-adjusted volume is checked again against the risk budget when risk-percent mode is active.

## 3. Broker execution confirmation

A successful `CTrade.Buy()` or `CTrade.Sell()` method return is not treated by itself as proof of a filled trade.

The execution layer reads the server retcode, deal ticket, order ticket, filled volume and confirmed price. A request is counted as a confirmed fill only for `TRADE_RETCODE_DONE` or `TRADE_RETCODE_DONE_PARTIAL` with a deal ticket and non-zero confirmed volume.

A `TRADE_RETCODE_PLACED` response is tracked as pending and is not counted as a completed fill at that point. Active orders are included in the one-position/one-active-order check to prevent duplicate entries while a request is pending.

Position close and stop/target modification paths also check the server retcode and, where possible, verify that the position state actually changed. The equity-stop close request remains armed and is retried when the broker has not confirmed the close.

## 4. Capital protection

The master `InpCapitalGuards` setting is now **true by default**. The same is enabled in all shipped `.set` presets.

| Protection | Phase 2 default | Behaviour |
|---|---:|---|
| Daily equity loss | 2% | Blocks new entries for the rest of the broker server day after equity reaches the limit below the period baseline. Floating P/L counts. |
| Weekly equity loss | 4% | Blocks new entries for the rest of the broker server week after equity reaches the limit below the period baseline. Floating P/L counts. |
| Consecutive losses | 5 | Blocks new entries until the next broker server day after five consecutive losing closes. A win or breakeven close resets the streak. |
| Equity high-water stop | 12% | Latches a halt and requests closure of this EA's position on the chart symbol/magic when equity falls this far below the persisted peak. |
| Spread | 3% of R | Refuses new entry when live ask/bid spread exceeds 3% of entry-to-stop distance. |
| Volatility | Off (0) | Optional ATR spike filter. If enabled, unavailable ATR data blocks new entries until enough data is available. |

Daily and weekly breaches are latched until their next period even if equity recovers in the meantime. On first initialization in an already-running day or week, the baseline is the account equity at that initialization; it is refreshed on the first tick after each server-period rollover and persisted across restarts. Thus, installing or enabling protection halfway through a period starts measuring from that point rather than reconstructing earlier same-day drawdown.

State is stored in terminal Global Variables with account login, magic number and a short symbol hash in the key. The prior guard keys did not include account login, so they are deliberately not imported: carrying an unscoped key into a different account could transfer an old halt or loss counter to the wrong account. The new account-scoped state starts from current equity on the first initialization.

Each chart-symbol/magic instance has its own baseline and consecutive-loss counter while reading account equity. This is not a central portfolio-level risk manager: separate symbol instances do not share one common period baseline or losing-streak ledger. The high-water stop requests closure only of the EA position on that chart symbol/magic; it does not liquidate other symbols or other EAs.

**Manual re-arm after a high-water halt:** in MT5 press F3 (Global Variables), find this EA instance's account/magic/symbol-hash entries ending in `_halted` and `_peak`, delete those two entries, then reinitialize the EA. The peak will be seeded from current equity. Do not delete the daily/weekly baseline or consecutive-loss variables unless you deliberately intend to reset those controls too.

## 5. Visibility and configuration

- Capital protection has its own **Capital Protection** group in the EA Inputs.
- The control-panel status now displays whether protection is ON, the daily and weekly settings/state, losing-streak count/limit, equity-stop setting, spread setting and number of refused entries.
- The Journal records when a limit is reached, when entries are refused, and when the equity-stop close is confirmed or is being retried. Period baselines start when protection is first initialized if the EA is installed mid-period; they are not back-calculated from earlier account activity.
- `README.md`, `presets/PACKAGES.md`, `presets/Guards/README.md` and `RISK_FRAMEWORK.md` have been updated to describe the new behaviour.

**Trading itself is still enabled by the EA's existing default and by the shipped presets.** Capital protection being enabled does not make the EA signal-only. Use the Trade execution switch to turn order placement off while observing signals, and complete demo testing before considering any live use.

## 6. Files changed

- `SMC_OB_TradeHooks.mqh` — OrderCalcProfit sizing, strict round-down, fail-closed margin preflight, broker retcode/fill checks, position reconciliation and confirmed close/modify handling.
- `SMC_OB_Guards.mqh` — equity-based daily/weekly limits, persistent high-water halt, consecutive-loss enforcement, live spread checks and fail-closed configured volatility guard.
- `SMC_OrderBlock_EA.mq5` — enabled protection defaults, validation, tick/timer guard and position reconciliation updates, panel status.
- `presets/**/*.set` — protection enabled in the shipped presets.
- `README.md`, `RISK_FRAMEWORK.md`, `presets/PACKAGES.md`, `presets/Guards/README.md` — updated behaviour and configuration notes.

No order-block detection, CISD signal, trend-filter, entry trigger, stop placement or take-profit rule was intentionally redesigned in this phase.

## 7. Required MetaTrader 5 validation

The GitHub edits do not execute MetaEditor or MT5 Strategy Tester. Before this phase is treated as complete, compile the branch in MetaEditor and run the checks below on a demo/test environment.

| Test | Setup / action | Expected result |
|---|---|---|
| Clean compile | Open the updated `SMC_OrderBlock_EA.mq5` and press F7 | 0 errors; address every warning |
| Normal risk sizing | Risk % mode, valid symbol/tick/SL and sufficient margin | Lots calculated with OrderCalcProfit and floored to volume step |
| Below-minimum risk budget | Use a small risk budget or wide stop so raw lots fall below minimum | No order; no forced minimum volume; no fixed-lot fallback |
| Profit calculation failure | Simulate invalid/unavailable pricing or symbol calculation failure where testable | No order; clear Journal reason |
| Volume-step boundary | Use a symbol with a non-0.01 volume step and a raw lot value between steps | Selected volume is the lower valid step |
| Fixed-lot mode | Select fixed lots explicitly | Fixed lot is floored to broker step; invalid/below-minimum size is refused |
| Margin calculation failure | Use an environment where margin preflight can be forced to fail, if available | No order; calculation failure is not bypassed |
| Insufficient margin | Set free margin low enough that requested volume cannot fit | Volume reduced by steps or entry refused if minimum lot cannot fit |
| Server rejection | Use a controlled invalid request/test environment | Request not counted as filled; Journal records retcode/description |
| Filled order | Run a valid demo trade | Confirmed deal, filled volume and price recorded |
| Partial fill / pending | Use a broker/test setup that can return partial or placed states | Pending state is not mistaken for a completed fill; actual position volume is reconciled |
| Daily equity breach | Create a controlled floating or realised equity drawdown beyond 2% | New entries blocked until the next server day |
| Weekly equity breach | Create a controlled equity drawdown beyond 4% | New entries blocked until the next server week |
| Consecutive losses | Close five tracked positions at a loss | New entries blocked until the next server day; a win or breakeven resets the streak |
| Equity high-water breach | Draw equity down 12% from persisted peak | Halt latches and EA position close is requested |
| Failed close | Use a test setup where broker refuses close | Flatten request stays pending and is retried |
| Restart persistence | Restart terminal/EA after a guard has latched | Applicable daily/weekly/equity/streak state is recovered |
| Panel visibility | Attach EA with control panel enabled | Protection ON/OFF and active limits are readable in status |
| Preset sweep | Load each shipped preset | `InpCapitalGuards=true` and configured guard values are populated |

For any test that deliberately creates losses or margin failures, use a demo or Strategy Tester environment only.

## 8. Phase 2 completion gate

**Code implementation:** committed on the Phase 2 branch.  
**Preset and documentation updates:** committed on the Phase 2 branch.  
**MetaEditor compile:** not yet run in this environment.  
**MT5 regression / failure-path tests:** not yet run in this environment.

Do not merge or deploy this branch as a live-trading release until MetaEditor compilation succeeds and the above Strategy Tester/demo checks have been reviewed. Phase 3 should begin only after Phase 2's execution and protection tests pass.


## 9. Manual daily / weekly lock reset

The control panel now provides separate **Reset Daily Lock** and **Reset Weekly Lock** buttons under **Manual Risk Protection Reset**. Each action displays a confirmation dialog before changing state.

On confirmation, only the selected period is re-armed: its baseline is set to current account equity, its realised-period accumulator is cleared, and its sticky loss-lock flag is cleared. The action is timestamped and the equity baseline is written to the MT5 Journal and persisted terminal Global Variables. The configured daily/weekly percentage is not modified. The other period remains untouched.

The manual reset is refused if the master capital-protection setting is off, the guard is not initialized, equity is invalid, or the independent high-water halt is active. These buttons do not clear the consecutive-loss control, do not close or modify positions, and cannot clear the 12% high-water stop. The high-water stop remains a separate manual recovery procedure.
