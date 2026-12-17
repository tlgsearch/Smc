//+------------------------------------------------------------------+
//|                                            SMC_OB_TradeHooks.mqh |
//|  SPDX-License-Identifier: MIT                                    |
//|  Trade execution and risk sizing layer.                          |
//|                                                                  |
//|  Risk sizing is calculated from account-currency stop loss using |
//|  OrderCalcProfit(). Every volume is rounded DOWN to the broker's |
//|  volume step. Calculation or margin uncertainty fails closed.   |
//|                                                                  |
//|  A CTrade request is counted as a trade only after the server    |
//|  reports DONE / DONE_PARTIAL with a confirmed deal and volume.   |
//+------------------------------------------------------------------+
#ifndef SMC_OB_TRADEHOOKS_MQH
#define SMC_OB_TRADEHOOKS_MQH

#include <Trade\Trade.mqh>
#include "SMC_OB_Engine.mqh"
#include "SMC_OB_Guards.mqh"
#include "SMC_OB_Confidence.mqh"

class CSMCTradeEngine
  {
private:
   CTrade            m_trade;
   bool              m_enabled;
   bool              m_oppExit;
   double            m_rr;
   bool              m_ride;
   bool              m_alerts;
   CSMCCapitalGuard *m_guard;
   bool              m_riskPct;
   double            m_riskPercent;
   bool              m_beEnabled;
   int               m_bePoints;
   bool              m_beUseATR;
   double            m_beATRMult;
   int               m_beBufferPoints;
   bool              m_partialEnabled;
   double            m_partialAtR;
   double            m_partialClosePct;
   bool              m_partialDone;
   bool              m_partialBlockedLogged;
   bool              m_structureTrailEnabled;
   int               m_structureTrailBufferPoints;
   bool              m_exitOnInvalidation;
   int               m_partialCloses;
   int               m_structureTrailMoves;
   int               m_invalidationExits;
   double            m_lots;
   long              m_magic;
   ENUM_TIMEFRAMES   m_obTF;
   bool              m_ready;
   bool              m_warned;
   int               m_sent;
   int               m_closed;
   int               m_beMoved;
   int               m_rideExits;
   int               m_alerted;

   //--- one tracked position, keyed by POSITION_IDENTIFIER (not ticket)
   long              m_openPosId;
   long              m_openObId;
   double            m_openScore;
   double            m_openRiskMoney;
   double            m_openRiskPrice;
   datetime          m_openTime;
   long              m_openCisdId;
   int               m_openDir;
   double            m_openEntryPrice;
   double            m_openInitialSL;
   double            m_openInitialTP;
   double            m_openVolume;
   double            m_openATR;
   double            m_openSpreadPoints;
   int               m_openServerHour;
   double            m_openMAEPrice;
   double            m_openMFEPrice;
   string            m_openMetadataStatus;
   SSMCConfidence    m_openConfidence;
   string            m_closeReasonOverride;
   long              m_closeReasonPositionId;
   string            m_resultFile;
   int               m_resultHandle;
   int               m_skipped;
   string            m_last;
   ulong             m_pendingOrder;
   long              m_pendingObId;
   double            m_pendingScore;
   int               m_pendingDir;
   double            m_pendingStop;
   double            m_pendingTarget;
   long              m_pendingCisdId;
   double            m_pendingATR;
   double            m_pendingSpreadPoints;
   SSMCConfidence    m_pendingConfidence;
   bool              m_orderAttempted;
   bool              m_deferredEntry;
   int               m_deferredAttempts;
   int               m_deferredDir;
   double            m_deferredTop;
   double            m_deferredBottom;
   double            m_deferredScore;
   double            m_deferredATR;
   SSMCConfidence    m_deferredConfidence;
   long              m_deferredObId;
   long              m_deferredCisdId;
   datetime          m_deferredSignalTime;
   datetime          m_deferredExpires;
   datetime          m_deferredNextAttempt;

   //--- Find the open position owned by this EA on this chart symbol.
   bool FindPosition(ulong &ticket,int &dir,datetime &opened) const
     {
      for(int i=PositionsTotal()-1; i>=0; i--)
        {
         ulong t=PositionGetTicket(i);
         if(t==0)
            continue;
         if(PositionGetString(POSITION_SYMBOL)!=_Symbol ||
            PositionGetInteger(POSITION_MAGIC)!=m_magic)
            continue;
         ticket=t;
         dir=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY) ? SMC_DIR_BULL : SMC_DIR_BEAR;
         opened=(datetime)PositionGetInteger(POSITION_TIME);
         return true;
        }
      return false;
     }

   bool PositionIdentifierIsOpen(const long identifier) const
     {
      if(identifier<=0)
         return false;
      for(int i=PositionsTotal()-1; i>=0; i--)
        {
         ulong ticket=PositionGetTicket(i);
         if(ticket==0)
            continue;
         if(PositionGetString(POSITION_SYMBOL)==_Symbol &&
            PositionGetInteger(POSITION_MAGIC)==m_magic &&
            PositionGetInteger(POSITION_IDENTIFIER)==identifier)
            return true;
        }
      return false;
     }

   string PositionStateKey(const long identifier,const string suffix) const
     {
      return StringFormat("SMC_%I64d_%I64d_%I64d_%s",
                          (long)AccountInfoInteger(ACCOUNT_LOGIN),m_magic,identifier,suffix);
     }

   double ReadPositionState(const long identifier,const string suffix,const double fallback=0.0) const
     {
      string key=PositionStateKey(identifier,suffix);
      return GlobalVariableCheck(key) ? GlobalVariableGet(key) : fallback;
     }

   //--- If broker execution succeeded just before a terminal crash, the persisted
   //--- original volume still lets us recognize the completed partial on restart.
   bool PartialVolumeWasReduced(const double originalVolume,const double currentVolume,
                                const double volumeStep) const
     {
      return (originalVolume>0.0 && currentVolume>=0.0 && volumeStep>0.0 &&
              originalVolume-currentVolume>volumeStep*0.5);
     }

   //--- The detector emits live events only after the relevant closed bar is
   //--- processed. Its timestamp is the bar-open time, not the confirmation time,
   //--- so compare event lifecycle/type and the currently open position, not e.time.
   //--- OB creation may legitimately predate the trade entry.
   bool IsEligibleOppositeRetestEvent(const SSMCEvent &e,const int positionDir,
                                      const datetime opened) const
     {
      return (!e.historical && e.type==SMC_EVT_OB_RETEST &&
              (e.dir==SMC_DIR_BULL || e.dir==SMC_DIR_BEAR) &&
              e.dir!=positionDir && opened>0);
     }

   //--- Mitigation is deliberately not invalidation. The live event handler only
   //--- evaluates this after locating the open position; match the original entry OB.
   bool IsEligibleOriginalInvalidationEvent(const SSMCEvent &e,const long originalObId,
                                            const datetime opened) const
     {
      return (!e.historical && e.type==SMC_EVT_OB_INVALIDATED &&
              originalObId>0 && e.obId==originalObId && opened>0);
     }

   void SavePositionState(void) const
     {
      if(m_openPosId<=0)
         return;
      GlobalVariableSet(PositionStateKey(m_openPosId,"OB"),(double)m_openObId);
      GlobalVariableSet(PositionStateKey(m_openPosId,"CISD"),(double)m_openCisdId);
      GlobalVariableSet(PositionStateKey(m_openPosId,"ATR"),m_openATR);
      GlobalVariableSet(PositionStateKey(m_openPosId,"ENTRY"),m_openEntryPrice);
      GlobalVariableSet(PositionStateKey(m_openPosId,"SL"),m_openInitialSL);
      GlobalVariableSet(PositionStateKey(m_openPosId,"TP"),m_openInitialTP);
      GlobalVariableSet(PositionStateKey(m_openPosId,"RISK"),m_openRiskPrice);
      GlobalVariableSet(PositionStateKey(m_openPosId,"MONEY"),m_openRiskMoney);
      GlobalVariableSet(PositionStateKey(m_openPosId,"VOL"),m_openVolume);
      GlobalVariableSet(PositionStateKey(m_openPosId,"TIME"),(double)m_openTime);
      GlobalVariableSet(PositionStateKey(m_openPosId,"PART"),m_partialDone ? 1.0 : 0.0);
      GlobalVariablesFlush();
     }

   void DeletePositionState(const long identifier) const
     {
      if(identifier<=0)
         return;
      string suffixes[]={"OB","CISD","ATR","ENTRY","SL","TP","RISK","MONEY","VOL","TIME","PART"};
      for(int i=0;i<ArraySize(suffixes);i++)
        {
         string key=PositionStateKey(identifier,suffixes[i]);
         if(GlobalVariableCheck(key))
            GlobalVariableDel(key);
        }
      GlobalVariablesFlush();
     }

   bool PartialCloseVolume(const double total,const double percent,
                           const double minimum,const double step,
                           double &closeVolume,double &remainingVolume) const
     {
      closeVolume=0.0;
      remainingVolume=0.0;
      if(total<=0.0 || percent<=0.0 || percent>=100.0 || minimum<=0.0 || step<=0.0)
         return false;
      int digits=VolumeDigits(step);
      double raw=total*percent/100.0;
      double units=raw/step;
      double nearest=MathRound(units);
      // Percentages such as 33.33% of 0.03 lots are 0.009999:
      // effectively one 0.01 lot step, despite a tiny decimal shortfall.
      if(MathAbs(raw-nearest*step)<=step*0.001)
         units=nearest;
      closeVolume=NormalizeDouble(MathFloor(units+1e-9)*step,digits);
      remainingVolume=NormalizeDouble(total-closeVolume,digits);
      if(closeVolume<minimum-1e-9 || remainingVolume<minimum-1e-9 ||
         closeVolume>=total-1e-9)
        {
         closeVolume=0.0;
         remainingVolume=0.0;
         return false;
        }
      return true;
     }

   //--- Treat active orders as exposure too, so a PLACED-but-not-filled
   //--- market request cannot be duplicated by the next signal.
   double ExcursionR(const double excursionPrice,const double initialRiskPrice) const
     {
      if(initialRiskPrice<=0.0 || excursionPrice<0.0)
         return 0.0;
      return excursionPrice/initialRiskPrice;
     }

   double NetTradeProfit(const double gross,const double commission,
                         const double swap,const double fee) const
     {
      return gross+commission+swap+fee;
     }

   string ServerSessionBucket(const int hour) const
     {
      if(hour>=0 && hour<=7)  return "server_00_07";
      if(hour>=8 && hour<=15) return "server_08_15";
      if(hour>=16 && hour<=23) return "server_16_23";
      return "unknown";
     }

   string DealReasonText(const ENUM_DEAL_REASON reason) const
     {
      if(reason==DEAL_REASON_SL) return "stop_loss";
      if(reason==DEAL_REASON_TP) return "take_profit";
      if(reason==DEAL_REASON_SO) return "stop_out";
      if(reason==DEAL_REASON_EXPERT) return "expert_or_ea";
      if(reason==DEAL_REASON_CLIENT) return "client";
      if(reason==DEAL_REASON_MOBILE) return "mobile";
      if(reason==DEAL_REASON_WEB) return "web";
      if(reason==DEAL_REASON_ROLLOVER) return "rollover";
      if(reason==DEAL_REASON_VMARGIN) return "variation_margin";
      if(reason==DEAL_REASON_SPLIT) return "split";
      if(reason==DEAL_REASON_CORPORATE_ACTION) return "corporate_action";
      return "unknown";
     }

   void UpdateOpenExcursions(const double currentPrice)
     {
      if(currentPrice<=0.0 || m_openEntryPrice<=0.0 ||
         (m_openDir!=SMC_DIR_BULL && m_openDir!=SMC_DIR_BEAR))
         return;
      double move=(m_openDir==SMC_DIR_BULL)
                  ? currentPrice-m_openEntryPrice
                  : m_openEntryPrice-currentPrice;
      if(move>m_openMFEPrice)
         m_openMFEPrice=move;
      if(-move>m_openMAEPrice)
         m_openMAEPrice=-move;
     }

   bool HasPosition(void) const
     {
      for(int i=PositionsTotal()-1; i>=0; i--)
        {
         ulong ticket=PositionGetTicket(i);
         if(ticket==0)
            continue;
         if(PositionGetString(POSITION_SYMBOL)==_Symbol &&
            PositionGetInteger(POSITION_MAGIC)==m_magic)
            return true;
        }
      for(int j=OrdersTotal()-1; j>=0; j--)
        {
         ulong order=OrderGetTicket(j);
         if(order==0)
            continue;
         if(OrderGetString(ORDER_SYMBOL)==_Symbol &&
            OrderGetInteger(ORDER_MAGIC)==m_magic)
            return true;
        }
      return false;
     }

   int VolumeDigits(const double step) const
     {
      for(int d=0; d<=8; d++)
         if(MathAbs(step-NormalizeDouble(step,d))<1e-10)
            return d;
      return 8;
     }

   //--- Strictly round DOWN. Never lift a calculated size to broker minimum.
   double NormLotsDown(const double lots) const
     {
      double mn=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
      double mx=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
      double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
      if(!MathIsValidNumber(lots) || lots<=0.0 ||
         mn<=0.0 || mx<mn || step<=0.0)
         return 0.0;

      if(lots<mn-1e-9)
         return 0.0;
      double capped=MathMin(lots,mx);
      // Anchor the step grid at the broker's minimum volume so non-0.01
      // minimum/step combinations remain valid without ever rounding up.
      double units=MathFloor((capped-mn)/step+1e-10);
      double v=NormalizeDouble(mn+units*step,VolumeDigits(step));
      if(v<mn-1e-9 || v>mx+1e-9 || v>lots+1e-9)
         return 0.0;
      return v;
     }

   ENUM_ORDER_TYPE OrderTypeForDir(const int dir) const
     {
      return (dir==SMC_DIR_BULL) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
     }

   //--- Money lost if this volume opens at entry and closes at the SL.
   //--- OrderCalcProfit returns the estimate in the account deposit currency.
   bool LossAtStop(const int dir,const double volume,const double entry,
                   const double stop,double &lossMoney) const
     {
      lossMoney=0.0;
      if(volume<=0.0 || entry<=0.0 || stop<=0.0)
         return false;
      double profit=0.0;
      ResetLastError();
      if(!OrderCalcProfit(OrderTypeForDir(dir),_Symbol,volume,entry,stop,profit))
        {
         PrintFormat("[SMC-TRADE] OrderCalcProfit failed for %s (error %d); refusing entry",
                     _Symbol,GetLastError());
         return false;
        }
      if(!MathIsValidNumber(profit) || profit>=0.0)
        {
         PrintFormat("[SMC-TRADE] stop-loss calculation did not produce a loss (%.2f); refusing entry",profit);
         return false;
        }
      lossMoney=-profit;
      return (lossMoney>0.0);
     }

   //--- Equity-percent sizing. Any failed calculation returns false; fixed-lot
   //--- sizing is never used as a fallback when risk-percent mode is enabled.
   bool LotsForRisk(const int dir,const double entry,const double stop,
                    double &lotsOut,double &riskBudgetOut,double &riskLossOut) const
     {
      lotsOut=0.0;
      riskBudgetOut=0.0;
      riskLossOut=0.0;
      double equity=AccountInfoDouble(ACCOUNT_EQUITY);
      if(equity<=0.0 || m_riskPercent<=0.0 || m_riskPercent>10.0)
        {
         Print("[SMC-TRADE] invalid equity or risk percentage; refusing risk-sized entry");
         return false;
        }

      riskBudgetOut=equity*m_riskPercent/100.0;
      double referenceVolume=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
      double referenceLoss=0.0;
      if(referenceVolume<=0.0 ||
         !LossAtStop(dir,referenceVolume,entry,stop,referenceLoss))
         return false;
      // Normalize a valid minimum-volume calculation to a one-lot loss.
      // This also works where the symbol's maximum permitted volume is below 1.0 lot.
      double oneLotLoss=referenceLoss/referenceVolume;
      if(!MathIsValidNumber(oneLotLoss) || oneLotLoss<=0.0)
         return false;

      double rawLots=riskBudgetOut/oneLotLoss;
      lotsOut=NormLotsDown(rawLots);
      if(lotsOut<=0.0)
        {
         PrintFormat("[SMC-TRADE] risk budget %.2f is below the broker minimum lot for %s; no trade",
                     riskBudgetOut,_Symbol);
         return false;
        }

      if(!LossAtStop(dir,lotsOut,entry,stop,riskLossOut))
         return false;
      if(riskLossOut>riskBudgetOut+MathMax(0.01,riskBudgetOut*0.000001))
        {
         PrintFormat("[SMC-TRADE] rounded volume would exceed risk budget (%.2f > %.2f); refusing entry",
                     riskLossOut,riskBudgetOut);
         lotsOut=0.0;
         return false;
        }
      return true;
     }

   //--- Preflight margin. OrderCalcMargin failure is a hard refusal, never
   //--- permission to send an order whose margin requirement is unknown.
   bool FitMargin(const double requested,const int dir,const double price,double &fitted) const
     {
      fitted=0.0;
      double v=NormLotsDown(requested);
      double mn=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
      double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
      double free=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
      if(v<=0.0 || mn<=0.0 || step<=0.0 || price<=0.0 || free<=0.0)
        {
         Print("[SMC-TRADE] margin preflight has invalid volume, price or free margin; refusing entry");
         return false;
        }

      ENUM_ORDER_TYPE ot=OrderTypeForDir(dir);
      double allowed=free*0.90; // retain a 10% free-margin reserve
      int digits=VolumeDigits(step);
      long maxUnits=(long)MathFloor((v-mn)/step+1e-10);
      if(maxUnits<0)
         return false;

      // Confirm minimum-volume margin first. If this cannot fit, no larger
      // volume can fit under the same symbol/account margin model.
      double minMargin=0.0;
      ResetLastError();
      if(!OrderCalcMargin(ot,_Symbol,mn,price,minMargin) ||
         !MathIsValidNumber(minMargin) || minMargin<0.0)
        {
         PrintFormat("[SMC-TRADE] OrderCalcMargin failed at minimum volume (error %d); refusing entry",
                     GetLastError());
         return false;
        }
      if(minMargin>allowed)
        {
         PrintFormat("[SMC-TRADE] insufficient free margin: minimum volume requires %.2f; reserve is %.2f",
                     minMargin,allowed);
         return false;
        }

      // Binary-search the highest broker-valid volume step that fits the
      // reserve. This is bounded even when a symbol uses tiny volume steps.
      long low=0;
      long high=maxUnits;
      while(low<high)
        {
         long mid=low+(high-low+1)/2;
         double candidate=NormalizeDouble(mn+(double)mid*step,digits);
         double need=0.0;
         ResetLastError();
         if(!OrderCalcMargin(ot,_Symbol,candidate,price,need) ||
            !MathIsValidNumber(need) || need<0.0)
           {
            PrintFormat("[SMC-TRADE] OrderCalcMargin failed during volume search (error %d); refusing entry",
                        GetLastError());
            return false;
           }
         if(need<=allowed)
            low=mid;
         else
            high=mid-1;
        }

      fitted=NormalizeDouble(mn+(double)low*step,digits);
      if(fitted>requested+1e-9 || fitted<mn-1e-9)
        {
         fitted=0.0;
         return false;
        }
      return true;
     }

   bool FilledRetcode(const bool apiOk) const
     {
      if(!apiOk)
         return false;
      uint rc=m_trade.ResultRetcode();
      return ((rc==TRADE_RETCODE_DONE || rc==TRADE_RETCODE_DONE_PARTIAL) &&
              m_trade.ResultDeal()>0 && m_trade.ResultVolume()>0.0);
     }

   bool ModifyConfirmed(const ulong ticket,const double sl,const double tp)
     {
      bool apiOk=m_trade.PositionModify(ticket,sl,tp);
      uint rc=m_trade.ResultRetcode();
      if(!apiOk || (rc!=TRADE_RETCODE_DONE && rc!=TRADE_RETCODE_NO_CHANGES))
         return false;
      if(!PositionSelectByTicket(ticket))
         return false;
      double point=SymbolInfoDouble(_Symbol,SYMBOL_POINT);
      double tolerance=(point>0.0 ? point*0.5 : 1e-8);
      double gotSL=PositionGetDouble(POSITION_SL);
      double gotTP=PositionGetDouble(POSITION_TP);
      if(sl>0.0 && MathAbs(gotSL-sl)>tolerance)
         return false;
      if(tp>0.0 && MathAbs(gotTP-tp)>tolerance)
         return false;
      return true;
     }

   bool CloseConfirmed(const ulong ticket,const long identifier,const string exitReason="")
     {
      bool apiOk=m_trade.PositionClose(ticket);
      uint rc=m_trade.ResultRetcode();
      if(!apiOk || (rc!=TRADE_RETCODE_DONE && rc!=TRADE_RETCODE_DONE_PARTIAL))
         return false;
      bool closed=!PositionIdentifierIsOpen(identifier);
      if(closed && StringLen(exitReason)>0)
        {
         m_closeReasonOverride=exitReason;
         m_closeReasonPositionId=identifier;
        }
      return closed;
     }

   datetime TradeServerClock(void) const
     {
      datetime now=TimeTradeServer();
      if(now<=0)
         now=TimeCurrent();
      return now;
     }

   bool IsMarketClosedRetcode(const uint rc) const
     {
      // Market closure is the only order-entry rejection eligible for deferral.
      return (rc==TRADE_RETCODE_MARKET_CLOSED);
     }

   bool DeferredWindowOpen(const datetime signalTime,const datetime now,
                           const int windowSeconds) const
     {
      if(signalTime<=0 || now<=0 || windowSeconds<=0 || now<signalTime)
         return false;
      return (now<signalTime+windowSeconds);
     }

   bool IsDeferredOBTradable(const SOrderBlock &ob) const
     {
      return (ob.state==SMC_OB_ACTIVE || ob.state==SMC_OB_RETESTED);
     }

   void ClearDeferredEntry(void)
     {
      m_deferredEntry=false;
      m_deferredAttempts=0;
      m_deferredDir=SMC_DIR_BULL;
      m_deferredTop=0.0;
      m_deferredBottom=0.0;
      m_deferredScore=0.0;
      m_deferredATR=0.0;
      ZeroMemory(m_deferredConfidence);
      m_deferredObId=0;
      m_deferredCisdId=0;
      m_deferredSignalTime=0;
      m_deferredExpires=0;
      m_deferredNextAttempt=0;
     }

   void DiscardDeferredEntry(const string reason,const bool countAsSkipped=true)
     {
      if(!m_deferredEntry)
         return;
      if(countAsSkipped)
         m_skipped++;
      m_last=StringFormat("deferred OB #%I64d entry discarded: %s",m_deferredObId,reason);
      Print("[SMC-TRADE] ",m_last);
      ClearDeferredEntry();
     }

   void TrackConfirmedPosition(const ulong deal,const int dir,const double stop,const double target,
                               const double fallbackRisk,const long obId,const long cisdId,
                               const double score,const SSMCConfidence &confidence,
                               const double atr,const double spreadPoints)
     {
      m_openPosId=0;
      if(deal>0 && HistoryDealSelect(deal))
         m_openPosId=(long)HistoryDealGetInteger(deal,DEAL_POSITION_ID);

      ulong ticket=0;
      int posDir=0;
      datetime opened=0;
      double fill=m_trade.ResultPrice();
      double volume=m_trade.ResultVolume();
      double actual=0.0;
      double currentPrice=SymbolInfoDouble(_Symbol,SYMBOL_BID);
      m_openInitialSL=stop;
      m_openInitialTP=target;
      if(FindPosition(ticket,posDir,opened) && PositionSelectByTicket(ticket))
        {
         if(m_openPosId<=0)
            m_openPosId=PositionGetInteger(POSITION_IDENTIFIER);
         fill=PositionGetDouble(POSITION_PRICE_OPEN);
         volume=PositionGetDouble(POSITION_VOLUME);
         m_openInitialSL=PositionGetDouble(POSITION_SL);
         m_openInitialTP=PositionGetDouble(POSITION_TP);
         if(LossAtStop(posDir,volume,fill,stop,actual))
            m_openRiskMoney=actual;
         else
            m_openRiskMoney=fallbackRisk;
         m_openTime=opened;
         m_openDir=posDir;
         currentPrice=PositionGetDouble(POSITION_PRICE_CURRENT);
        }
      else
        {
         if(fill>0.0 && volume>0.0 && LossAtStop(dir,volume,fill,stop,actual))
            m_openRiskMoney=actual;
         else
            m_openRiskMoney=fallbackRisk;
         m_openTime=TradeServerClock();
         m_openDir=dir;
        }

      m_openObId=obId;
      m_openCisdId=cisdId;
      m_openScore=score;
      m_openEntryPrice=fill;
      m_openVolume=volume;
      m_openRiskPrice=MathAbs(fill-stop);
      m_openATR=atr;
      m_openSpreadPoints=spreadPoints;
      m_openInitialSL=stop;
      m_openInitialTP=target;
      m_openMAEPrice=0.0;
      m_openMFEPrice=0.0;
      m_openConfidence=confidence;
      m_openMetadataStatus="complete";
      m_closeReasonOverride="";
      m_closeReasonPositionId=0;
      MqlDateTime openedParts;
      TimeToStruct(m_openTime,openedParts);
      m_openServerHour=openedParts.hour;
      UpdateOpenExcursions(currentPrice);
      m_partialDone=false;
      m_partialBlockedLogged=false;
      SavePositionState();
     }

   bool ManageBreakEven(const ulong ticket,const int dir)
     {
      if(!m_beEnabled || !PositionSelectByTicket(ticket))
         return false;
      double point=SymbolInfoDouble(_Symbol,SYMBOL_POINT);
      if(point<=0.0)
         return false;
      double trigger=m_beUseATR ? m_openATR*m_beATRMult : m_bePoints*point;
      if(trigger<=0.0)
         return false;
      double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
      double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
      double price=(dir==SMC_DIR_BULL) ? bid : ask;
      if(price<=0.0)
         return false;
      double favourable=(dir==SMC_DIR_BULL)
                        ? price-m_openEntryPrice : m_openEntryPrice-price;
      if(favourable<trigger)
         return false;

      int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
      double entry=PositionGetDouble(POSITION_PRICE_OPEN);
      double sl=PositionGetDouble(POSITION_SL);
      double tp=PositionGetDouble(POSITION_TP);
      double buffer=m_beBufferPoints*point;
      double wanted=NormalizeDouble(entry+(dir==SMC_DIR_BULL ? buffer : -buffer),digits);
      if(dir==SMC_DIR_BULL && sl>0.0 && wanted<=sl+point*0.5)
         return false;
      if(dir==SMC_DIR_BEAR && sl>0.0 && wanted>=sl-point*0.5)
         return false;

      double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*point;
      if(dir==SMC_DIR_BULL && wanted>=bid-stops)
         return false;
      if(dir==SMC_DIR_BEAR && wanted<=ask+stops)
         return false;
      if(!ModifyConfirmed(ticket,wanted,tp))
        {
         m_last=StringFormat("break-even modification not confirmed: %u (%s)",
                             m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
         Print("[SMC-TRADE] ",m_last);
         return false;
        }
      m_beMoved++;
      m_last=StringFormat("break-even stop moved to %.*f after %.2f favourable price move; buffer %d points",
                          digits,wanted,favourable,m_beBufferPoints);
      Print("[SMC-TRADE] ",m_last);
      return true;
     }

   bool ManagePartialProfit(void)
     {
      if(!m_partialEnabled || m_partialDone || m_openRiskPrice<=0.0)
         return false;
      ulong ticket=0;
      int dir=0;
      datetime opened=0;
      if(!FindPosition(ticket,dir,opened) || !PositionSelectByTicket(ticket))
         return false;

      double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
      double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
      double price=(dir==SMC_DIR_BULL) ? bid : ask;
      double target=m_openEntryPrice+(dir==SMC_DIR_BULL ? 1.0 : -1.0)*m_openRiskPrice*m_partialAtR;
      if(price<=0.0 || (dir==SMC_DIR_BULL && price<target) || (dir==SMC_DIR_BEAR && price>target))
         return false;

      double current=PositionGetDouble(POSITION_VOLUME);
      double minimum=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
      double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
      double closeVolume=0.0,remaining=0.0;
      if(!PartialCloseVolume(current,m_partialClosePct,minimum,step,closeVolume,remaining))
        {
         if(!m_partialBlockedLogged)
           {
            m_partialBlockedLogged=true;
            m_last=StringFormat("partial take-profit unavailable: %.2f%% of %.4f lots cannot leave a broker-valid remainder (min %.4f, step %.4f)",
                                m_partialClosePct,current,minimum,step);
            Print("[SMC-TRADE] ",m_last);
           }
         return false;
        }

      bool apiOk=m_trade.PositionClosePartial(ticket,closeVolume);
      uint rc=m_trade.ResultRetcode();
      ulong deal=m_trade.ResultDeal();
      double filled=m_trade.ResultVolume();
      if(!apiOk || (rc!=TRADE_RETCODE_DONE && rc!=TRADE_RETCODE_DONE_PARTIAL) ||
         deal==0 || filled<=0.0)
        {
         m_last=StringFormat("partial close not confirmed: API=%s retcode %u (%s), deal %I64u volume %.4f",
                             apiOk ? "true" : "false",rc,m_trade.ResultRetcodeDescription(),deal,filled);
         Print("[SMC-TRADE] ",m_last);
         return false;
        }
      if(!PositionSelectByTicket(ticket))
        {
         m_last="partial close unexpectedly removed the entire position; review broker volume rules";
         Print("[SMC-TRADE][WARNING] ",m_last);
         return false;
        }
      double after=PositionGetDouble(POSITION_VOLUME);
      if(after>=current-step*0.5)
        {
         m_last=StringFormat("partial close response was not reflected in remaining position volume (before %.4f, after %.4f)",
                             current,after);
         Print("[SMC-TRADE][WARNING] ",m_last);
         return false;
        }
      m_partialDone=true;
      m_partialBlockedLogged=false;
      m_partialCloses++;
      SavePositionState();
      m_last=StringFormat("partial take-profit confirmed: closed %.4f lots at %.2fR; %.4f lots remain",
                          filled,m_partialAtR,after);
      Print("[SMC-TRADE] ",m_last);
      return true;
     }

   bool ManageStructureTrail(const CSMCDetector &det)
     {
      if(!m_structureTrailEnabled)
         return false;
      ulong ticket=0;
      int dir=0;
      datetime opened=0;
      if(!FindPosition(ticket,dir,opened) || !PositionSelectByTicket(ticket))
         return false;
      SSwing swing;
      int swingType=(dir==SMC_DIR_BULL) ? SMC_DIR_BEAR : SMC_DIR_BULL;
      if(!det.LatestUnbrokenSwing(swingType,swing) ||
         swing.time<=m_openTime || swing.confirmTime<=m_openTime)
         return false;

      double point=SymbolInfoDouble(_Symbol,SYMBOL_POINT);
      if(point<=0.0)
         return false;
      int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
      double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
      double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
      double currentSL=PositionGetDouble(POSITION_SL);
      double tp=PositionGetDouble(POSITION_TP);
      double wanted=NormalizeDouble(swing.price+
                     (dir==SMC_DIR_BULL ? -1.0 : 1.0)*m_structureTrailBufferPoints*point,digits);
      if(dir==SMC_DIR_BULL && currentSL>0.0 && wanted<=currentSL+point*0.5)
         return false;
      if(dir==SMC_DIR_BEAR && currentSL>0.0 && wanted>=currentSL-point*0.5)
         return false;
      double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*point;
      if(dir==SMC_DIR_BULL && (wanted>=bid-stops || wanted<=0.0))
         return false;
      if(dir==SMC_DIR_BEAR && (wanted<=ask+stops || wanted<=0.0))
         return false;
      if(!ModifyConfirmed(ticket,wanted,tp))
        {
         m_last=StringFormat("structure trailing modification not confirmed: %u (%s)",
                             m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
         Print("[SMC-TRADE] ",m_last);
         return false;
        }
      m_structureTrailMoves++;
      m_last=StringFormat("structure trailing stop moved to %.*f using confirmed swing %s @ %.*f",
                          digits,wanted,dir==SMC_DIR_BULL ? "low" : "high",digits,swing.price);
      Print("[SMC-TRADE] ",m_last);
      return true;
     }

   bool CloseOnSetupInvalidation(const SSMCEvent &e)
     {
      if(!m_exitOnInvalidation || e.obId<=0 || e.obId!=m_openObId)
         return false;
      ulong ticket=0;
      int dir=0;
      datetime opened=0;
      if(!FindPosition(ticket,dir,opened) || !PositionSelectByTicket(ticket))
         return false;
      if(!IsEligibleOriginalInvalidationEvent(e,m_openObId,opened))
         return false;
      long identifier=PositionGetInteger(POSITION_IDENTIFIER);
      if(!CloseConfirmed(ticket,identifier,"setup_invalidated"))
        {
         m_last=StringFormat("original setup invalidation close not confirmed: %u (%s)",
                             m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
         Print("[SMC-TRADE] ",m_last);
         return false;
        }
      m_invalidationExits++;
      m_last=StringFormat("closed position because original Order Block #%I64d was confirmed invalidated",e.obId);
      Print("[SMC-TRADE] ",m_last);
      return true;
     }

public:
                     CSMCTradeEngine(void) : m_enabled(false),m_oppExit(false),m_rr(1.0),
                        m_ride(false),m_alerts(true),m_guard(NULL),m_riskPct(false),
                        m_riskPercent(0.5),m_beEnabled(false),m_bePoints(100),m_beUseATR(false),
                        m_beATRMult(1.0),m_beBufferPoints(0),m_partialEnabled(false),m_partialAtR(0.75),
                        m_partialClosePct(50.0),m_partialDone(false),m_partialBlockedLogged(false),
                        m_structureTrailEnabled(false),m_structureTrailBufferPoints(20),
                        m_exitOnInvalidation(false),m_partialCloses(0),m_structureTrailMoves(0),
                        m_invalidationExits(0),m_lots(0.01),
                        m_magic(0),m_obTF(PERIOD_CURRENT),m_ready(false),m_warned(false),
                        m_sent(0),m_closed(0),m_beMoved(0),m_rideExits(0),m_alerted(0),
                        m_openPosId(0),m_openObId(0),m_openScore(0.0),m_openRiskMoney(0.0),
                        m_openTime(0),m_openCisdId(0),m_openDir(SMC_DIR_BULL),
                        m_openEntryPrice(0.0),m_openInitialSL(0.0),m_openInitialTP(0.0),
                        m_openVolume(0.0),m_openRiskPrice(0.0),m_openATR(0.0),
                        m_openSpreadPoints(0.0),m_openServerHour(-1),m_openMAEPrice(0.0),
                        m_openMFEPrice(0.0),m_openMetadataStatus("unavailable"),
                        m_closeReasonOverride(""),m_closeReasonPositionId(0),
                        m_resultHandle(INVALID_HANDLE),m_skipped(0),m_last(""),
                        m_pendingOrder(0),m_pendingObId(0),m_pendingScore(0.0),
                        m_pendingDir(SMC_DIR_BULL),m_pendingStop(0.0),m_pendingTarget(0.0),m_pendingCisdId(0),
                        m_pendingATR(0.0),m_pendingSpreadPoints(0.0),
                        m_orderAttempted(false),m_deferredEntry(false),m_deferredAttempts(0),
                        m_deferredDir(SMC_DIR_BULL),m_deferredTop(0.0),m_deferredBottom(0.0),
                        m_deferredScore(0.0),m_deferredATR(0.0),m_deferredObId(0),m_deferredCisdId(0),
                        m_deferredSignalTime(0),m_deferredExpires(0),m_deferredNextAttempt(0) {}

   void Init(const bool enabled,const double lots,const long magic,const int slippage,
             const double rr,const bool beEnabled,const int bePoints,const bool ride,
             const bool alerts,const bool riskPct,const double riskPercent)
     {
      m_enabled=enabled;
      m_lots=(lots>0.0 ? lots : 0.01);
      m_rr=(rr>0.0 ? rr : 1.0);
      m_beEnabled=beEnabled;
      m_bePoints=(bePoints>0 ? bePoints : 100);
      m_beUseATR=false;
      m_beATRMult=1.0;
      m_beBufferPoints=0;
      m_partialEnabled=false;
      m_partialAtR=0.75;
      m_partialClosePct=50.0;
      m_partialDone=false;
      m_partialBlockedLogged=false;
      m_structureTrailEnabled=false;
      m_structureTrailBufferPoints=20;
      m_exitOnInvalidation=false;
      m_partialCloses=0;
      m_structureTrailMoves=0;
      m_invalidationExits=0;
      m_ride=ride;
      m_alerts=alerts;
      m_riskPct=riskPct;
      m_riskPercent=riskPercent;
      m_magic=magic;
      m_trade.SetExpertMagicNumber((ulong)magic);
      m_trade.SetDeviationInPoints((ulong)MathMax(0,slippage));
      m_trade.SetTypeFillingBySymbol(_Symbol);
      m_trade.SetAsyncMode(false);
      m_trade.LogLevel(LOG_LEVEL_ERRORS);
      m_ready=true;
      m_warned=false;
      m_sent=0;
      m_closed=0;
      m_beMoved=0;
      m_rideExits=0;
      m_alerted=0;
      m_skipped=0;
      m_last="";
      m_pendingOrder=0;
      m_pendingObId=0;
      m_pendingScore=0.0;
      m_pendingStop=0.0;
      m_pendingTarget=0.0;
      m_pendingCisdId=0;
      m_pendingATR=0.0;
      m_pendingSpreadPoints=0.0;
      ZeroMemory(m_pendingConfidence);
      m_pendingDir=SMC_DIR_BULL;
      m_orderAttempted=false;
      ClearDeferredEntry();
      m_openPosId=0;
      m_openObId=0;
      m_openCisdId=0;
      m_openScore=0.0;
      m_openRiskMoney=0.0;
      m_openRiskPrice=0.0;
      m_openEntryPrice=0.0;
      m_openInitialSL=0.0;
      m_openInitialTP=0.0;
      m_openVolume=0.0;
      m_openATR=0.0;
      m_openSpreadPoints=0.0;
      m_openServerHour=-1;
      m_openMAEPrice=0.0;
      m_openMFEPrice=0.0;
      m_openMetadataStatus="unavailable";
      m_closeReasonOverride="";
      m_closeReasonPositionId=0;
      ZeroMemory(m_openConfidence);
      SyncPositionTracking();
     }

   void SetEnabled(const bool on)
     {
      if(on!=m_enabled)
        {
         m_enabled=on;
         Print("[SMC-TRADE] execution ",on ? "ON" : "OFF");
        }
      if(!on && m_deferredEntry)
         DiscardDeferredEntry("execution was switched off");
     }
   void SetLots(const double lots) { if(lots>0.0) m_lots=lots; }
   void SetOBTimeframe(const ENUM_TIMEFRAMES tf)
     {
      if(tf!=m_obTF && m_deferredEntry)
         DiscardDeferredEntry("the OB timeframe changed");
      m_obTF=tf;
     }
   void SetTargetRR(const double rr) { if(rr>0.0) m_rr=rr; }
   void SetBreakEven(const bool on,const int points)
     {
      if(on!=m_beEnabled)
         Print("[SMC-TRADE] break even ",on ? "ON" : "OFF");
      m_beEnabled=on;
      if(points>0)
         m_bePoints=points;
     }
   void ConfigureManagement(const bool useATRBE,const double atrBE,
                            const int beBufferPoints,const bool partial,
                            const double partialAtR,const double partialPct,
                            const bool structureTrail,const int structureBufferPoints,
                            const bool exitOnInvalidation)
     {
      m_beUseATR=useATRBE;
      m_beATRMult=(atrBE>0.0 ? atrBE : 1.0);
      m_beBufferPoints=MathMax(0,beBufferPoints);
      m_partialEnabled=partial;
      m_partialAtR=(partialAtR>0.0 ? partialAtR : 0.75);
      m_partialClosePct=(partialPct>0.0 && partialPct<100.0 ? partialPct : 50.0);
      m_partialBlockedLogged=false;
      m_structureTrailEnabled=structureTrail;
      m_structureTrailBufferPoints=MathMax(0,structureBufferPoints);
      m_exitOnInvalidation=exitOnInvalidation;
      PrintFormat("[SMC-TRADE] Phase 3 management: BE=%s trigger=%s %.2f ATR / %d pts buffer; partial=%s %.2fR %.1f%%; structure trail=%s buffer=%d; invalidation exit=%s",
                  m_beEnabled ? "ON" : "OFF",m_beUseATR ? "ATR" : "points",m_beATRMult,m_beBufferPoints,
                  m_partialEnabled ? "ON" : "OFF",m_partialAtR,m_partialClosePct,
                  m_structureTrailEnabled ? "ON" : "OFF",m_structureTrailBufferPoints,
                  m_exitOnInvalidation ? "ON" : "OFF");
     }

   int PartialCloses(void) const { return m_partialCloses; }
   int StructureTrailMoves(void) const { return m_structureTrailMoves; }
   int InvalidationExits(void) const { return m_invalidationExits; }

   void SetRideTrend(const bool on)
     {
      if(on!=m_ride)
         Print("[SMC-TRADE] ride the trend ",on ? "ON (no fixed target)" : "OFF");
      m_ride=on;
     }
   void AttachGuard(CSMCCapitalGuard *g) { m_guard=g; }
   void SetRiskPercent(const bool on,const double pct)
     {
      if(on!=m_riskPct)
         Print("[SMC-TRADE] position sizing: ",on ? "percent of equity" : "fixed lots");
      m_riskPct=on;
      if(pct>0.0)
         m_riskPercent=pct;
     }
   bool RiskPercentMode(void) const { return m_riskPct; }
   double RiskPercent(void) const { return m_riskPercent; }
   void SetResultFile(const string f) { m_resultFile=f; }
   void CloseResultFile(void)
     {
      if(m_resultHandle!=INVALID_HANDLE)
        {
         FileFlush(m_resultHandle);
         FileClose(m_resultHandle);
         m_resultHandle=INVALID_HANDLE;
        }
     }
   void SetAlerts(const bool on)
     {
      if(on!=m_alerts)
         Print("[SMC-TRADE] entry alerts ",on ? "ON" : "OFF");
      m_alerts=on;
     }
   bool Alerts(void) const { return m_alerts; }
   int Alerted(void) const { return m_alerted; }
   bool RideTrend(void) const { return m_ride; }
   int RideExits(void) const { return m_rideExits; }
   double TargetRR(void) const { return m_rr; }
   bool BreakEven(void) const { return m_beEnabled; }
   int BreakEvenPoints(void) const { return m_bePoints; }
   int BreakEvenMoved(void) const { return m_beMoved; }
   void SetOppositeExit(const bool on) { if(on!=m_oppExit) { m_oppExit=on; Print("[SMC-TRADE] opposite block exit ",on ? "ON" : "OFF"); } }
   bool OppositeExit(void) const { return m_oppExit; }
   int Closed(void) const { return m_closed; }
   bool IsEnabled(void) const { return m_enabled; }
   double Lots(void) const { return m_lots; }
   int Sent(void) const { return m_sent; }
   int Skipped(void) const { return m_skipped; }
   string LastAction(void) const { return m_last; }
   string StatusText(void) const
     {
      return StringFormat("trading %s | %s | %s | BE %s (%d pts) | opposite exit %s | alerts %s | sent %d | closed %d | skipped %d%s%s",
                          m_enabled ? "ON" : "OFF",
                          m_riskPct ? StringFormat("risk %.2f%%",m_riskPercent) : StringFormat("fixed %.2f lots",m_lots),
                          m_ride ? "ride" : StringFormat("1:%.2f",m_rr),
                          m_beEnabled ? "ON" : "OFF",m_bePoints,m_oppExit ? "ON" : "OFF",
                          m_alerts ? "ON" : "OFF",m_sent,m_closed,m_skipped,
                          m_last=="" ? "" : " | "+m_last,
                          m_deferredEntry ? StringFormat(" | deferred OB#%I64d (%d retries)",m_deferredObId,m_deferredAttempts) : "");
     }

   void EntryAlert(const int dir,const double entry,const double sl,const double tp,
                   const long obId,const bool traded)
     {
      int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
      string side=(dir==SMC_DIR_BULL) ? "BUY" : "SELL";
      string target=(tp>0.0) ? StringFormat("TP %.*f",digits,tp) : "TP at opposite block";
      string message=StringFormat("%s %s %s entry %.*f SL %.*f %s (OB #%I64d)%s",
                                  _Symbol,SMC_TFText(m_obTF),side,digits,entry,digits,sl,
                                  target,obId,traded ? "" : " [signal only]");
      m_alerted++;
      Alert(message);
      Print("[SMC-TRADE][ALERT] ",message);
     }

   //--- Recover a still-open position after EA/terminal restart so its eventual
   //--- close is included in the loss streak and results ledger.
   void SyncPositionTracking(void)
     {
      if(!m_ready)
         return;
      ulong ticket=0;
      int dir=0;
      datetime opened=0;
      if(!FindPosition(ticket,dir,opened) || !PositionSelectByTicket(ticket))
         return;

      long identifier=PositionGetInteger(POSITION_IDENTIFIER);
      bool recovered=(m_openPosId<=0);
      if(!recovered && identifier!=m_openPosId)
         return; // do not attach another position to this trade's result record

      double entry=PositionGetDouble(POSITION_PRICE_OPEN);
      double volume=PositionGetDouble(POSITION_VOLUME);
      double sl=PositionGetDouble(POSITION_SL);
      double tp=PositionGetDouble(POSITION_TP);
      if(recovered)
        {
         m_openPosId=identifier;
         m_openTime=opened;
         m_openDir=dir;
         m_openEntryPrice=entry;
         m_openVolume=volume;
         m_openInitialSL=sl;
         m_openInitialTP=tp;
         m_openRiskPrice=(sl>0.0 ? MathAbs(entry-sl) : 0.0);
         m_openObId=(long)ReadPositionState(identifier,"OB",0.0);
         m_openCisdId=(long)ReadPositionState(identifier,"CISD",0.0);
         m_openScore=0.0;
         m_openATR=ReadPositionState(identifier,"ATR",0.0);
         m_partialDone=(ReadPositionState(identifier,"PART",0.0)>0.5);
         m_partialBlockedLogged=false;
         double savedEntry=ReadPositionState(identifier,"ENTRY",0.0);
         double savedSL=ReadPositionState(identifier,"SL",0.0);
         double savedTP=ReadPositionState(identifier,"TP",0.0);
         double savedRisk=ReadPositionState(identifier,"RISK",0.0);
         double savedMoney=ReadPositionState(identifier,"MONEY",0.0);
         double savedVolume=ReadPositionState(identifier,"VOL",0.0);
         double savedTime=ReadPositionState(identifier,"TIME",0.0);
         bool recoveredPartial=false;
         if(savedEntry>0.0) m_openEntryPrice=savedEntry;
         if(savedSL>0.0) m_openInitialSL=savedSL;
         if(savedTP>0.0) m_openInitialTP=savedTP;
         if(savedRisk>0.0) m_openRiskPrice=savedRisk;
         if(savedMoney>0.0) m_openRiskMoney=savedMoney;
         if(savedVolume>0.0)
           {
            m_openVolume=savedVolume;
            double volumeStep=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
            if(PartialVolumeWasReduced(savedVolume,volume,volumeStep))
              {
               m_partialDone=true;
               recoveredPartial=true;
              }
           }
         if(savedTime>0.0) m_openTime=(datetime)savedTime;
         m_openSpreadPoints=0.0;
         m_openServerHour=-1;
         m_openMAEPrice=0.0;
         m_openMFEPrice=0.0;
         m_openMetadataStatus="recovered_incomplete";
         ZeroMemory(m_openConfidence);
         if(m_pendingOrder>0 && m_pendingObId>0)
           {
            m_openObId=m_pendingObId;
            m_openCisdId=m_pendingCisdId;
            m_openScore=m_pendingScore;
            m_openConfidence=m_pendingConfidence;
            m_openATR=m_pendingATR;
            m_openSpreadPoints=m_pendingSpreadPoints;
            m_openInitialSL=(m_pendingStop>0.0 ? m_pendingStop : sl);
            m_openInitialTP=m_pendingTarget;
            m_openRiskPrice=MathAbs(entry-m_openInitialSL);
            m_openMetadataStatus="pending_order_reconciled";
           }
         double recoveredRisk=0.0;
         if(m_openRiskMoney<=0.0 && m_openInitialSL>0.0 &&
            LossAtStop(dir,volume,entry,m_openInitialSL,recoveredRisk))
            m_openRiskMoney=recoveredRisk;
         MqlDateTime openedParts;
         TimeToStruct(opened,openedParts);
         m_openServerHour=openedParts.hour;
         if(recoveredPartial)
           {
            SavePositionState();
            PrintFormat("[SMC-TRADE] recovered completed partial close for position %I64d from broker volume (original %.4f, remaining %.4f); duplicate partial suppressed",
                        m_openPosId,m_openVolume,volume);
           }
         PrintFormat("[SMC-TRADE] recovered open position %I64d for close tracking; metadata %s, estimated risk %.2f",
                     m_openPosId,m_openMetadataStatus,m_openRiskMoney);
        }

      // Preserve the original risk denominator after break-even/stop movement.
      UpdateOpenExcursions(PositionGetDouble(POSITION_PRICE_CURRENT));
     }

   //--- A signal is sized and margin-checked before an order request is sent.
   bool AttemptSignal(const int dir,const double obTop,const double obBottom,
                      const long obId,const long cisdId,const double score,
                      const SSMCConfidence &confidence,const double atr)
     {
      m_orderAttempted=false;
      if(!m_ready || (!m_enabled && !m_alerts))
         return false;
      if(obTop<=obBottom || (dir!=SMC_DIR_BULL && dir!=SMC_DIR_BEAR))
         return false;

      MqlTick tick;
      if(!SymbolInfoTick(_Symbol,tick) || tick.ask<=0.0 || tick.bid<=0.0)
        {
         m_skipped++;
         m_last="skip: no valid market tick";
         Print("[SMC-TRADE] ",m_last);
         return false;
        }

      int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
      double point=SymbolInfoDouble(_Symbol,SYMBOL_POINT);
      double spreadPoints=(point>0.0 ? (tick.ask-tick.bid)/point : 0.0);
      double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*point;
      double entry=(dir==SMC_DIR_BULL) ? tick.ask : tick.bid;
      double sl=(dir==SMC_DIR_BULL) ? obBottom : obTop;
      sl=NormalizeDouble(sl,digits);
      double risk=(dir==SMC_DIR_BULL) ? entry-sl : sl-entry;
      double tp=m_ride ? 0.0 : ((dir==SMC_DIR_BULL) ? entry+risk*m_rr : entry-risk*m_rr);
      tp=(tp>0.0) ? NormalizeDouble(tp,digits) : 0.0;

      if(point<=0.0 || risk<=0.0 || risk<=stops)
        {
         m_skipped++;
         m_last=StringFormat("skip OB #%I64d: invalid/too-close stop (%.1f points)",obId,
                             risk/(point>0.0 ? point : 1.0));
         Print("[SMC-TRADE] ",m_last);
         if(m_alerts && entry>0.0 && sl>0.0)
            EntryAlert(dir,entry,sl,tp,obId,false);
         return false;
        }

      bool allowed=(m_guard==NULL) ? true : m_guard.AllowNewTrade(risk);
      if(!m_enabled)
        {
         if(m_alerts)
            EntryAlert(dir,entry,sl,tp,obId,false);
         return false;
        }
      if(!allowed)
        {
         m_skipped++;
         m_last=StringFormat("skip OB #%I64d: %s",obId,SMC_GuardName(m_guard.LastBlock()));
         if(m_alerts)
            EntryAlert(dir,entry,sl,tp,obId,false);
         return false;
        }
      if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
        {
         m_skipped++;
         m_last="skip: terminal or EA trading permission is OFF";
         if(!m_warned)
           {
            m_warned=true;
            Print("[SMC-TRADE] ",m_last);
           }
         if(m_alerts)
            EntryAlert(dir,entry,sl,tp,obId,false);
         return false;
        }
      if(HasPosition())
        {
         m_skipped++;
         m_last=StringFormat("skip OB #%I64d: a position or active order already exists",obId);
         if(m_alerts)
            EntryAlert(dir,entry,sl,tp,obId,false);
         return false;
        }

      double lots=0.0;
      double riskBudget=0.0;
      double expectedLoss=0.0;
      if(m_riskPct)
        {
         if(!LotsForRisk(dir,entry,sl,lots,riskBudget,expectedLoss))
           {
            m_skipped++;
            m_last=StringFormat("skip OB #%I64d: risk sizing failed; no fixed-lot fallback",obId);
            Print("[SMC-TRADE] ",m_last);
            if(m_alerts)
               EntryAlert(dir,entry,sl,tp,obId,false);
            return false;
           }
        }
      else
        {
         lots=NormLotsDown(m_lots);
         if(lots<=0.0)
           {
            m_skipped++;
            m_last=StringFormat("skip OB #%I64d: fixed lot is below broker minimum or volume rules",obId);
            Print("[SMC-TRADE] ",m_last);
            if(m_alerts)
               EntryAlert(dir,entry,sl,tp,obId,false);
            return false;
           }
        }

      double marginPrice=(dir==SMC_DIR_BULL) ? tick.ask : tick.bid;
      double marginLots=0.0;
      double requestedLots=lots;
      if(!FitMargin(lots,dir,marginPrice,marginLots))
        {
         m_skipped++;
         m_last=StringFormat("skip OB #%I64d: margin preflight failed",obId);
         Print("[SMC-TRADE] ",m_last);
         if(m_alerts)
            EntryAlert(dir,entry,sl,tp,obId,false);
         return false;
        }
      lots=marginLots;
      if(lots<requestedLots-1e-9)
         PrintFormat("[SMC-TRADE] margin reserve reduced volume from %.8f to %.8f lots",requestedLots,lots);

      if(!LossAtStop(dir,lots,entry,sl,expectedLoss))
        {
         m_skipped++;
         m_last=StringFormat("skip OB #%I64d: final stop-loss risk could not be calculated",obId);
         Print("[SMC-TRADE] ",m_last);
         if(m_alerts)
            EntryAlert(dir,entry,sl,tp,obId,false);
         return false;
        }
      if(m_riskPct && expectedLoss>riskBudget+MathMax(0.01,riskBudget*0.000001))
        {
         m_skipped++;
         m_last=StringFormat("skip OB #%I64d: margin-adjusted volume exceeds risk budget",obId);
         Print("[SMC-TRADE] ",m_last);
         if(m_alerts)
            EntryAlert(dir,entry,sl,tp,obId,false);
         return false;
        }

      string comment=StringFormat("SMC OB#%I64d CISD#%I64d",obId,cisdId);
      m_orderAttempted=true;
      ResetLastError();
      bool apiOk=(dir==SMC_DIR_BULL) ? m_trade.Buy(lots,_Symbol,0.0,sl,tp,comment)
                                      : m_trade.Sell(lots,_Symbol,0.0,sl,tp,comment);
      uint rc=m_trade.ResultRetcode();
      ulong deal=m_trade.ResultDeal();
      ulong order=m_trade.ResultOrder();
      double filledVolume=m_trade.ResultVolume();
      double fillPrice=m_trade.ResultPrice();

      if(FilledRetcode(apiOk))
        {
         TrackConfirmedPosition(deal,dir,sl,tp,expectedLoss,obId,cisdId,score,confidence,atr,spreadPoints);
         m_sent++;
         if(m_alerts)
            EntryAlert(dir,fillPrice>0.0 ? fillPrice : entry,sl,tp,obId,true);
         m_pendingOrder=0;
         if(m_riskPct)
            PrintFormat("[SMC-TRADE] sizing: equity %.2f, budget %.2f (%.2f%%), estimated SL loss %.2f, filled %.4f lots",
                        AccountInfoDouble(ACCOUNT_EQUITY),riskBudget,m_riskPercent,m_openRiskMoney,filledVolume);
         else
            PrintFormat("[SMC-TRADE] fixed volume %.4f lots; estimated account-currency loss at SL %.2f",
                        filledVolume,m_openRiskMoney);
         if(m_riskPct && m_openRiskMoney>riskBudget+MathMax(0.01,riskBudget*0.01))
            PrintFormat("[SMC-TRADE][WARNING] actual fill risk %.2f exceeded the requested budget %.2f; review slippage",
                        m_openRiskMoney,riskBudget);
         m_last=StringFormat("%s %.4f @ %.*f sl %.*f %s (deal %I64u)",
                             dir==SMC_DIR_BULL ? "BUY" : "SELL",filledVolume,digits,
                             (fillPrice>0.0 ? fillPrice : entry),digits,sl,
                             tp>0.0 ? StringFormat("tp %.*f",digits,tp) : "riding",deal);
         Print("[SMC-TRADE] confirmed: ",m_last);
         return true;
        }

      if(apiOk && rc==TRADE_RETCODE_PLACED && order>0)
        {
         m_pendingOrder=order;
         m_pendingObId=obId;
         m_pendingScore=score;
         m_pendingDir=dir;
         m_pendingStop=sl;
         m_pendingTarget=tp;
         m_pendingCisdId=cisdId;
         m_pendingATR=atr;
         m_pendingSpreadPoints=spreadPoints;
         m_pendingConfidence=confidence;
         m_last=StringFormat("order %I64u placed; waiting for broker fill confirmation",order);
         Print("[SMC-TRADE] ",m_last);
         return false;
        }

      if(IsMarketClosedRetcode(rc))
        {
         m_last=StringFormat("market closed: %s request deferred for a short, signal-bound retry window",
                             dir==SMC_DIR_BULL ? "BUY" : "SELL");
         Print("[SMC-TRADE] ",m_last);
         return false;
        }

      m_skipped++;
      m_last=StringFormat("order not confirmed: API=%s retcode %u (%s), deal %I64u, order %I64u, volume %.4f",
                          apiOk ? "true" : "false",rc,m_trade.ResultRetcodeDescription(),
                          deal,order,filledVolume);
      Print("[SMC-TRADE] ",m_last);
      if(m_alerts)
         EntryAlert(dir,entry,sl,tp,obId,false);
      return false;
     }

   //--- A market-closed response may be retried only while the original CISD
   //--- confirmation is still fresh. Every other rejection remains fail-closed.
   bool OnSignal(const int dir,const double obTop,const double obBottom,
                 const long obId,const long cisdId,const double score,
                 const SSMCConfidence &confidence,const double atr,
                 const datetime signalTime=0,const int retryWindowSeconds=0)
     {
      if(m_deferredEntry)
        {
         m_last=StringFormat("skip OB #%I64d: a newer entry is blocked while OB #%I64d awaits its bounded retry",
                             obId,m_deferredObId);
         Print("[SMC-TRADE] ",m_last);
         return false;
        }

      bool placed=AttemptSignal(dir,obTop,obBottom,obId,cisdId,score,confidence,atr);
      if(placed || !m_orderAttempted || !IsMarketClosedRetcode(m_trade.ResultRetcode()))
         return placed;

      datetime now=TradeServerClock();
      datetime origin=(signalTime>0 ? signalTime : now);
      int window=retryWindowSeconds;
      if(window<=0)
         window=300; // conservative fallback when the caller has no CISD period
      if(!DeferredWindowOpen(origin,now,window))
        {
         m_skipped++;
         m_last=StringFormat("market closed: OB #%I64d signal already expired; no retry queued",obId);
         Print("[SMC-TRADE] ",m_last);
         return false;
        }

      m_deferredEntry=true;
      m_deferredDir=dir;
      m_deferredTop=obTop;
      m_deferredBottom=obBottom;
      m_deferredScore=score;
      m_deferredATR=atr;
      m_deferredConfidence=confidence;
      m_deferredObId=obId;
      m_deferredCisdId=cisdId;
      m_deferredSignalTime=origin;
      m_deferredExpires=origin+window;
      m_deferredAttempts=0;
      m_deferredNextAttempt=now+30;
      m_last=StringFormat("OB #%I64d deferred after market closed; next retry in 30 seconds, expires %s",
                          obId,TimeToString(m_deferredExpires,TIME_DATE|TIME_SECONDS));
      Print("[SMC-TRADE] ",m_last);
      return false;
     }

   //--- Retry at most five times, 30 seconds apart, and never after the
   //--- originating CISD timeframe has elapsed. No other retcode is retried.
   void RetryDeferredEntry(const CSMCDetector &detector)
     {
      if(!m_deferredEntry || !m_ready)
         return;
      datetime now=TradeServerClock();
      if(!m_enabled)
        {
         DiscardDeferredEntry("execution is disabled");
         return;
        }
      if(!DeferredWindowOpen(m_deferredSignalTime,now,(int)(m_deferredExpires-m_deferredSignalTime)))
        {
         DiscardDeferredEntry("the CISD retry window expired before market access was restored");
         return;
        }
      if(now<m_deferredNextAttempt)
         return;

      int obIndex=detector.FindById(m_deferredObId);
      SOrderBlock deferredOB;
      if(obIndex<0 || !detector.GetOB(obIndex,deferredOB) || !IsDeferredOBTradable(deferredOB))
        {
         DiscardDeferredEntry("the source Order Block was removed, mitigated, invalidated, expired, or superseded");
         return;
        }

      bool placed=AttemptSignal(m_deferredDir,m_deferredTop,m_deferredBottom,
                                m_deferredObId,m_deferredCisdId,m_deferredScore,
                                m_deferredConfidence,m_deferredATR);
      if(placed || m_pendingOrder>0)
        {
         ClearDeferredEntry();
         return;
        }

      uint rc=m_trade.ResultRetcode();
      if(m_orderAttempted && IsMarketClosedRetcode(rc))
        {
         m_deferredAttempts++;
         if(m_deferredAttempts>=5)
           {
            DiscardDeferredEntry("market remained closed after five bounded retries");
            return;
           }
         m_deferredNextAttempt=now+30;
         m_last=StringFormat("OB #%I64d still market-closed; retry %d/5 scheduled in 30 seconds",
                             m_deferredObId,m_deferredAttempts);
         Print("[SMC-TRADE] ",m_last);
         return;
        }

      string reason=m_last;
      if(StringLen(reason)==0)
         reason="entry preflight or broker execution rejected the setup";
      DiscardDeferredEntry(reason,false);
     }

   bool RunResultJournalSelfTest(void) const
     {
      bool ok=(MathAbs(NetTradeProfit(100.0,-2.0,-3.0,-1.0)-94.0)<1e-9) &&
              (MathAbs(ExcursionR(1.0,2.0)-0.5)<1e-9) &&
              (ExcursionR(1.0,0.0)==0.0) &&
              (ServerSessionBucket(7)=="server_00_07") &&
              (ServerSessionBucket(12)=="server_08_15") &&
              (ServerSessionBucket(20)=="server_16_23") &&
              (DealReasonText(DEAL_REASON_SL)=="stop_loss") &&
              (DealReasonText(DEAL_REASON_TP)=="take_profit");
      Print("[SMC-TRADE][TEST] result journal calculations ",ok ? "PASSED" : "FAILED");
      return ok;
     }

   bool RunManagementSelfTests(void) const
     {
      double closeVolume=0.0,remainingVolume=0.0;
      bool halfClose=PartialCloseVolume(0.02,50.0,0.01,0.01,closeVolume,remainingVolume) &&
                     MathAbs(closeVolume-0.01)<1e-9 &&
                     MathAbs(remainingVolume-0.01)<1e-9;
      double rejectedClose=0.0,rejectedRemaining=0.0;
      bool protectsMinimum=!PartialCloseVolume(0.01,50.0,0.01,0.01,
                                                rejectedClose,rejectedRemaining);
      bool thirds=PartialCloseVolume(0.03,33.33,0.01,0.01,closeVolume,remainingVolume) &&
                  MathAbs(closeVolume-0.01)<1e-9 &&
                  MathAbs(remainingVolume-0.02)<1e-9;
      bool recoversPartial=PartialVolumeWasReduced(0.02,0.01,0.01) &&
                           !PartialVolumeWasReduced(0.02,0.02,0.01);
      SSMCEvent event;
      ZeroMemory(event);
      event.type=SMC_EVT_OB_RETEST;
      event.dir=SMC_DIR_BEAR;
      event.time=(datetime)1200;
      bool postEntryOpposite=IsEligibleOppositeRetestEvent(event,SMC_DIR_BULL,(datetime)1000);
      // Event time is the bar-open timestamp and may precede position open time;
      // the live, just-confirmed event must still be evaluated.
      bool closedBarTimeAccepted=IsEligibleOppositeRetestEvent(event,SMC_DIR_BULL,(datetime)1300);
      bool noPositionRetestIgnored=!IsEligibleOppositeRetestEvent(event,SMC_DIR_BULL,(datetime)0);
      bool sameDirectionIgnored=!IsEligibleOppositeRetestEvent(event,SMC_DIR_BEAR,(datetime)1000);
      event.type=SMC_EVT_OB_MITIGATED;
      bool mitigationNotOppositeExit=!IsEligibleOppositeRetestEvent(event,SMC_DIR_BULL,(datetime)1000);
      event.type=SMC_EVT_OB_INVALIDATED;
      event.obId=42;
      bool originalInvalidation=IsEligibleOriginalInvalidationEvent(event,42,(datetime)1000);
      bool unrelatedInvalidation=!IsEligibleOriginalInvalidationEvent(event,43,(datetime)1000);
      bool noPositionInvalidationIgnored=!IsEligibleOriginalInvalidationEvent(event,42,(datetime)0);
      event.type=SMC_EVT_OB_MITIGATED;
      bool mitigationNotInvalidation=!IsEligibleOriginalInvalidationEvent(event,42,(datetime)1000);
      event.type=SMC_EVT_OB_INVALIDATED;
      event.historical=true;
      bool historicalInvalidationIgnored=!IsEligibleOriginalInvalidationEvent(event,42,(datetime)1000);
      bool validInputs=(m_beATRMult>0.0 && m_partialAtR>0.0 &&
                        m_partialClosePct>0.0 && m_partialClosePct<100.0 &&
                        m_structureTrailBufferPoints>=0);
      bool ok=halfClose && protectsMinimum && thirds && recoversPartial &&
              postEntryOpposite && closedBarTimeAccepted && noPositionRetestIgnored &&
              sameDirectionIgnored && mitigationNotOppositeExit && originalInvalidation &&
              unrelatedInvalidation && noPositionInvalidationIgnored &&
              mitigationNotInvalidation && historicalInvalidationIgnored && validInputs;
      Print("[SMC-TRADE][TEST] Phase 3 management calculations ",
            ok ? "PASSED" : "FAILED",
            " (broker volume rules, restart-safe partials, live closed-bar retests, mitigation/invalidation separation)");
      return ok;
     }

   bool RunDeferredRetrySelfTest(void) const
     {
      bool ok=IsMarketClosedRetcode(TRADE_RETCODE_MARKET_CLOSED) &&
              !IsMarketClosedRetcode(TRADE_RETCODE_DONE) &&
              !IsMarketClosedRetcode(TRADE_RETCODE_REQUOTE) &&
              !IsMarketClosedRetcode(TRADE_RETCODE_PRICE_CHANGED) &&
              !IsMarketClosedRetcode(TRADE_RETCODE_CONNECTION) &&
              !IsMarketClosedRetcode(TRADE_RETCODE_TIMEOUT) &&
              DeferredWindowOpen((datetime)1000,(datetime)1299,300) &&
              !DeferredWindowOpen((datetime)1000,(datetime)1300,300) &&
              !DeferredWindowOpen((datetime)1000,(datetime)999,300);
      SOrderBlock ob;
      ZeroMemory(ob);
      ob.state=SMC_OB_ACTIVE;
      ok=ok && IsDeferredOBTradable(ob);
      ob.state=SMC_OB_RETESTED;
      ok=ok && IsDeferredOBTradable(ob);
      ob.state=SMC_OB_MITIGATED;
      ok=ok && !IsDeferredOBTradable(ob);
      ob.state=SMC_OB_INVALIDATED;
      ok=ok && !IsDeferredOBTradable(ob);
      Print("[SMC-TRADE][TEST] market-closed retry policy ",ok ? "PASSED" : "FAILED");
      return ok;
     }

   //--- Reconcile a previously PLACED order only after its terminal history
   //--- state and actual position/deal history can be inspected.
   void RefreshPendingOrder(void)
     {
      if(m_pendingOrder==0)
         return;
      bool active=false;
      for(int i=OrdersTotal()-1; i>=0; i--)
        {
         ulong t=OrderGetTicket(i);
         if(t==m_pendingOrder)
           {
            active=true;
            break;
           }
        }
      if(active)
         return;

      if(!HistoryOrderSelect(m_pendingOrder))
         return; // history may not have synchronised yet; retry on the next tick

      ulong order=m_pendingOrder;
      ENUM_ORDER_STATE state=(ENUM_ORDER_STATE)HistoryOrderGetInteger(order,ORDER_STATE);
      long positionId=HistoryOrderGetInteger(order,ORDER_POSITION_ID);

      if(positionId>0)
        {
         SyncPositionTracking();

         if(m_openPosId<=0)
           {
            if(!HistorySelectByPosition((ulong)positionId))
               return;
            double totalVolume=0.0;
            double weightedPrice=0.0;
            datetime openTime=0;
            for(int i=0; i<HistoryDealsTotal(); i++)
              {
               ulong deal=HistoryDealGetTicket(i);
               if(deal==0)
                  continue;
               ENUM_DEAL_ENTRY entry=(ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal,DEAL_ENTRY);
               ENUM_DEAL_TYPE type=(ENUM_DEAL_TYPE)HistoryDealGetInteger(deal,DEAL_TYPE);
               if(entry!=DEAL_ENTRY_IN || (type!=DEAL_TYPE_BUY && type!=DEAL_TYPE_SELL))
                  continue;
               double volume=HistoryDealGetDouble(deal,DEAL_VOLUME);
               double price=HistoryDealGetDouble(deal,DEAL_PRICE);
               if(volume<=0.0 || price<=0.0)
                  continue;
               totalVolume+=volume;
               weightedPrice+=volume*price;
               datetime dealTime=(datetime)HistoryDealGetInteger(deal,DEAL_TIME);
               if(openTime==0 || dealTime<openTime)
                  openTime=dealTime;
              }

            if(totalVolume<=0.0)
               return; // keep the pending identifier until entry deals arrive
            m_openPosId=positionId;
            m_openTime=openTime;
            m_openObId=m_pendingObId;
            m_openCisdId=m_pendingCisdId;
            m_openScore=m_pendingScore;
            m_openDir=m_pendingDir;
            m_openEntryPrice=weightedPrice/totalVolume;
            m_openVolume=totalVolume;
            m_openInitialSL=m_pendingStop;
            m_openInitialTP=m_pendingTarget;
            m_openRiskPrice=MathAbs(m_openEntryPrice-m_openInitialSL);
            m_openATR=m_pendingATR;
            m_openSpreadPoints=m_pendingSpreadPoints;
            m_openConfidence=m_pendingConfidence;
            m_openMetadataStatus="pending_order_reconciled_no_live_sample";
            m_openMAEPrice=0.0;
            m_openMFEPrice=0.0;
            MqlDateTime pendingOpenedParts;
            TimeToStruct(openTime,pendingOpenedParts);
            m_openServerHour=pendingOpenedParts.hour;
            double risk=0.0;
            if(LossAtStop(m_pendingDir,totalVolume,weightedPrice/totalVolume,m_pendingStop,risk))
               m_openRiskMoney=risk;
            else
               m_openRiskMoney=0.0;
           }

         if(m_openPosId==positionId)
           {
            m_openObId=m_pendingObId;
            m_openCisdId=m_pendingCisdId;
            m_openScore=m_pendingScore;
            m_openConfidence=m_pendingConfidence;
            m_openATR=m_pendingATR;
            m_openSpreadPoints=m_pendingSpreadPoints;
            if(m_openMetadataStatus!="pending_order_reconciled_no_live_sample")
               m_openMetadataStatus="pending_order_reconciled";
            m_sent++;
            m_last=StringFormat("placed order %I64u confirmed from deal history; position %I64d reconciled",
                                order,positionId);
            Print("[SMC-TRADE] confirmed: ",m_last);
            m_pendingOrder=0;
            m_pendingObId=0;
            m_pendingScore=0.0;
            m_pendingStop=0.0;
            m_pendingTarget=0.0;
            m_pendingCisdId=0;
            m_pendingATR=0.0;
            m_pendingSpreadPoints=0.0;
            ZeroMemory(m_pendingConfidence);
            if(!PositionIdentifierIsOpen(positionId))
               RecordClosedTrade(); // also accounts for a trade closed before the next tick
            return;
           }
        }

      m_last=StringFormat("order %I64u ended without an executed position (state %d)",
                          order,(int)state);
      Print("[SMC-TRADE] ",m_last);
      m_pendingOrder=0;
      m_pendingObId=0;
      m_pendingScore=0.0;
      m_pendingStop=0.0;
      m_pendingTarget=0.0;
     }

   void RecordClosedTrade(void)
     {
      if(m_openPosId<=0 || PositionIdentifierIsOpen(m_openPosId))
         return;
      if(!HistorySelectByPosition((ulong)m_openPosId))
        {
         PrintFormat("[SMC-TRADE] history for closed position %I64d is not ready (error %d); will retry",
                     m_openPosId,GetLastError());
         return;
        }

      double grossProfit=0.0,commission=0.0,swap=0.0,fee=0.0;
      double exitPriceVolume=0.0,exitVolume=0.0;
      datetime closeTime=0;
      ENUM_DEAL_REASON lastCloseReason=(ENUM_DEAL_REASON)-1;
      int deals=HistoryDealsTotal();
      for(int i=0; i<deals; i++)
        {
         ulong deal=HistoryDealGetTicket(i);
         if(deal==0)
            continue;
         grossProfit+=HistoryDealGetDouble(deal,DEAL_PROFIT);
         commission+=HistoryDealGetDouble(deal,DEAL_COMMISSION);
         swap+=HistoryDealGetDouble(deal,DEAL_SWAP);
         fee+=HistoryDealGetDouble(deal,DEAL_FEE);
         ENUM_DEAL_ENTRY entryKind=(ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal,DEAL_ENTRY);
         if(entryKind==DEAL_ENTRY_OUT || entryKind==DEAL_ENTRY_OUT_BY || entryKind==DEAL_ENTRY_INOUT)
           {
            double closeDealVolume=HistoryDealGetDouble(deal,DEAL_VOLUME);
            double closeDealPrice=HistoryDealGetDouble(deal,DEAL_PRICE);
            if(closeDealVolume>0.0 && closeDealPrice>0.0)
              {
               exitPriceVolume+=closeDealPrice*closeDealVolume;
               exitVolume+=closeDealVolume;
              }
            datetime dealTime=(datetime)HistoryDealGetInteger(deal,DEAL_TIME);
            if(dealTime>=closeTime)
              {
               closeTime=dealTime;
               lastCloseReason=(ENUM_DEAL_REASON)HistoryDealGetInteger(deal,DEAL_REASON);
              }
           }
        }

      double netProfit=NetTradeProfit(grossProfit,commission,swap,fee);
      double exitPrice=(exitVolume>0.0 ? exitPriceVolume/exitVolume : 0.0);
      double realisedR=(m_openRiskMoney>0.0 ? netProfit/m_openRiskMoney : 0.0);
      string exitReason=DealReasonText(lastCloseReason);
      if(m_closeReasonPositionId==m_openPosId && StringLen(m_closeReasonOverride)>0)
         exitReason=m_closeReasonOverride;
      int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
      string direction=(m_openDir==SMC_DIR_BULL ? "BUY" : (m_openDir==SMC_DIR_BEAR ? "SELL" : "UNKNOWN"));

      if(StringLen(m_resultFile)>0)
        {
         if(m_resultHandle==INVALID_HANDLE)
           {
            m_resultHandle=FileOpen(m_resultFile,FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_COMMON,',');
            if(m_resultHandle!=INVALID_HANDLE)
               FileSeek(m_resultHandle,0,SEEK_END);
            else
              {
               PrintFormat("[SMC-TRADE] unable to open result journal %s (error %d); close will be retried",
                           m_resultFile,GetLastError());
               return; // do not clear the in-memory position before its result can be written
              }
           }
         if(m_resultHandle!=INVALID_HANDLE)
           {
            if(FileSize(m_resultHandle)==0)
               FileWrite(m_resultHandle,"position_id","open_time","close_time","symbol","direction","volume",
                         "entry_price","initial_sl","initial_tp","exit_price","exit_reason","ob_id","cisd_id",
                         "confidence_score","confidence_trend","confidence_quality","confidence_impulse",
                         "confidence_freshness","confidence_retest","confidence_height","confidence_fvg",
                         "confidence_cisd","confidence_spread","confidence_session","confidence_sweep",
                         "atr","spread_points","server_hour","server_session_bucket","mae_price","mfe_price",
                         "mae_r","mfe_r","risk_money","gross_profit","commission","swap","fee","net_profit",
                         "realised_r","metadata_status","confidence_trend_score","market_trend",
                         "atr_ratio","volatility_band");
            FileSeek(m_resultHandle,0,SEEK_END);
            uint written=FileWrite(m_resultHandle,m_openPosId,
                      TimeToString(m_openTime,TIME_DATE|TIME_SECONDS),
                      TimeToString(closeTime>0 ? closeTime : TimeCurrent(),TIME_DATE|TIME_SECONDS),
                      _Symbol,direction,DoubleToString(m_openVolume,2),
                      DoubleToString(m_openEntryPrice,digits),DoubleToString(m_openInitialSL,digits),
                      DoubleToString(m_openInitialTP,digits),DoubleToString(exitPrice,digits),exitReason,
                      m_openObId,m_openCisdId,DoubleToString(m_openScore,1),
                      DoubleToString(m_openConfidence.trend,2),DoubleToString(m_openConfidence.quality,2),
                      DoubleToString(m_openConfidence.impulse,2),DoubleToString(m_openConfidence.freshness,2),
                      DoubleToString(m_openConfidence.retest,2),DoubleToString(m_openConfidence.height,2),
                      DoubleToString(m_openConfidence.fvg,2),DoubleToString(m_openConfidence.cisd,2),
                      DoubleToString(m_openConfidence.spread,2),DoubleToString(m_openConfidence.session,2),
                      DoubleToString(m_openConfidence.sweep,2),DoubleToString(m_openATR,6),
                      DoubleToString(m_openSpreadPoints,1),m_openServerHour,
                      ServerSessionBucket(m_openServerHour),DoubleToString(m_openMAEPrice,digits),
                      DoubleToString(m_openMFEPrice,digits),DoubleToString(ExcursionR(m_openMAEPrice,m_openRiskPrice),3),
                      DoubleToString(ExcursionR(m_openMFEPrice,m_openRiskPrice),3),
                      DoubleToString(m_openRiskMoney,2),DoubleToString(grossProfit,2),
                      DoubleToString(commission,2),DoubleToString(swap,2),DoubleToString(fee,2),
                      DoubleToString(netProfit,2),DoubleToString(realisedR,3),m_openMetadataStatus,
                      DoubleToString(m_openConfidence.trendScore,3),
                      SMC_ConfidenceTrendDirection(m_openConfidence.trendScore),
                      m_openConfidence.volatilityRatioReady ? DoubleToString(m_openConfidence.volatilityRatio,3) : "",
                      SMC_ConfidenceVolatilityBand(m_openConfidence.volatilityRatioReady,
                                                    m_openConfidence.volatilityRatio));
            FileFlush(m_resultHandle);
            if(written==0)
              {
               PrintFormat("[SMC-TRADE] result journal write failed for position %I64d (error %d); close will be retried",
                           m_openPosId,GetLastError());
               return;
              }
           }
        }

      PrintFormat("[SMC-TRADE] closed OB #%I64d: net %.2f (%.2f R), gross %.2f, costs %.2f, score %.1f, exit %s",
                  m_openObId,netProfit,realisedR,grossProfit,commission+swap+fee,m_openScore,exitReason);
      if(m_guard!=NULL)
         m_guard.OnTradeClosed(netProfit);
      DeletePositionState(m_openPosId);
      m_partialDone=false;
      m_partialBlockedLogged=false;
      m_openPosId=0;
      m_openObId=0;
      m_openCisdId=0;
      m_openScore=0.0;
      m_openRiskMoney=0.0;
      m_openRiskPrice=0.0;
      m_openEntryPrice=0.0;
      m_openInitialSL=0.0;
      m_openInitialTP=0.0;
      m_openVolume=0.0;
      m_openATR=0.0;
      m_openSpreadPoints=0.0;
      m_openServerHour=-1;
      m_openMAEPrice=0.0;
      m_openMFEPrice=0.0;
      m_openMetadataStatus="unavailable";
      ZeroMemory(m_openConfidence);
      m_closeReasonOverride="";
      m_closeReasonPositionId=0;
      m_openTime=0;
     }

   //--- Keep the flatten request armed until the broker confirms the position
   //--- is actually gone. A failed close is retried on the next tick.
   bool FlattenIfAsked(void)
     {
      if(m_guard==NULL || !m_guard.FlattenRequested())
         return false;
      ulong ticket=0;
      int dir=0;
      datetime opened=0;
      if(!FindPosition(ticket,dir,opened))
        {
         m_guard.ClearFlatten();
         return false;
        }
      long identifier=0;
      if(PositionSelectByTicket(ticket))
         identifier=PositionGetInteger(POSITION_IDENTIFIER);
      if(CloseConfirmed(ticket,identifier,"equity_stop"))
        {
         m_guard.ClearFlatten();
         Print("[SMC-TRADE] equity-stop flatten confirmed by broker");
         return true;
        }
      PrintFormat("[SMC-TRADE] equity-stop close not confirmed: retcode %u (%s); retrying",
                  m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
      return false;
     }

   bool ManageOpenPosition(const CSMCDetector &det)
     {
      if(!m_enabled || !m_ready)
         return false;
      ulong ticket=0;
      int dir=0;
      datetime opened=0;
      if(!FindPosition(ticket,dir,opened) || !PositionSelectByTicket(ticket))
         return false;

      bool changed=false;
      if(m_beEnabled && ManageBreakEven(ticket,dir))
         changed=true;
      if(ManagePartialProfit())
         changed=true;
      if(ManageStructureTrail(det))
         changed=true;
      return changed;
     }

   bool RideOpenPosition(const CSMCDetector &det)
     {
      if(!m_enabled || !m_ride || !m_ready)
         return false;
      ulong ticket=0;
      int posDir=0;
      datetime opened=0;
      if(!FindPosition(ticket,posDir,opened) || !PositionSelectByTicket(ticket))
         return false;

      int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
      double point=SymbolInfoDouble(_Symbol,SYMBOL_POINT);
      double entry=PositionGetDouble(POSITION_PRICE_OPEN);
      double sl=PositionGetDouble(POSITION_SL);
      double tp=PositionGetDouble(POSITION_TP);
      double price=PositionGetDouble(POSITION_PRICE_CURRENT);
      long identifier=PositionGetInteger(POSITION_IDENTIFIER);
      int want=(posDir==SMC_DIR_BULL) ? SMC_DIR_BEAR : SMC_DIR_BULL;
      SOrderBlock obs[];
      int n=det.GetLiveOBs(want,obs);
      double target=0.0;
      long tid=0;
      for(int i=0; i<n; i++)
        {
         double edge=(posDir==SMC_DIR_BULL) ? obs[i].bottom : obs[i].top;
         if(posDir==SMC_DIR_BULL && edge<=entry)
            continue;
         if(posDir==SMC_DIR_BEAR && edge>=entry)
            continue;
         if(target==0.0 ||
            (posDir==SMC_DIR_BULL && edge<target) ||
            (posDir==SMC_DIR_BEAR && edge>target))
           {
            target=edge;
            tid=obs[i].id;
           }
        }
      if(target==0.0)
         return false;
      target=NormalizeDouble(target,digits);
      if((posDir==SMC_DIR_BULL && price>=target) ||
         (posDir==SMC_DIR_BEAR && price<=target))
        {
         if(!CloseConfirmed(ticket,identifier,"opposite_ob_target"))
           {
            m_last=StringFormat("ride exit not confirmed: %u (%s)",
                                m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
            Print("[SMC-TRADE] ",m_last);
            return false;
           }
         m_rideExits++;
         m_last=StringFormat("closed at opposite Order Block #%I64d (%.*f)",tid,digits,target);
         Print("[SMC-TRADE] ",m_last);
         return true;
        }
      double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*point;
      if(point<=0.0 || MathAbs(target-price)<=stops)
         return false;
      if(MathAbs(tp-target)<point/2.0)
         return false;
      if(!ModifyConfirmed(ticket,sl,target))
        {
         m_last=StringFormat("ride target modification not confirmed: %u (%s)",
                             m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
         Print("[SMC-TRADE] ",m_last);
         return false;
        }
      m_last=StringFormat("target set at opposite Order Block #%I64d (%.*f)",tid,digits,target);
      Print("[SMC-TRADE] ",m_last);
      return true;
     }

   bool OnOppositeBlockRetest(const SSMCEvent &e,const CSMCDetector &det,const bool zorder)
     {
      if(!m_enabled || !m_oppExit || !m_ready || e.historical || e.type!=SMC_EVT_OB_RETEST)
         return false;
      ulong ticket=0;
      int posDir=0;
      datetime opened=0;
      if(!FindPosition(ticket,posDir,opened) || !PositionSelectByTicket(ticket))
         return false;
      long identifier=PositionGetInteger(POSITION_IDENTIFIER);
      if(!IsEligibleOppositeRetestEvent(e,posDir,opened))
         return false;
      int idx=det.FindById(e.obId);
      SOrderBlock ob;
      if(idx<0 || !det.GetOB(idx,ob))
         return false;
      if(!CloseConfirmed(ticket,identifier,"opposite_ob_retest"))
        {
         m_last=StringFormat("opposite-block close not confirmed: %u (%s)",
                             m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
         Print("[SMC-TRADE] ",m_last);
         return false;
        }
      m_closed++;
      m_last=StringFormat("closed %s on retested opposite %s #%I64d",
                          posDir==SMC_DIR_BULL ? "BUY" : "SELL",
                          zorder ? "ZOrder Block" : "Order Block",e.obId);
      Print("[SMC-TRADE] ",m_last);
      return true;
     }

   void OnDetectorEvent(const SSMCEvent &e,const CSMCDetector &det)
     {
      OnOppositeBlockRetest(e,det,false);
      if(e.type==SMC_EVT_OB_INVALIDATED)
         CloseOnSetupInvalidation(e);
     }
   void OnZOrderEvent(const SSMCEvent &e,const CSMCDetector &zdet)
     {
      OnOppositeBlockRetest(e,zdet,true);
      if(e.type==SMC_EVT_OB_INVALIDATED)
         CloseOnSetupInvalidation(e);
     }
   void OnCISDEvent(const int type,const long id,const int dir,const datetime t,
                    const double price,const bool historical) { }
   void OnConnectionEvent(const int type,const long setupId,const long obId,const int obKind,
                          const int dir,const long cisdId,const datetime t,const double price,
                          const bool historical) { }
   void OnNewBar(const CSMCDetector &det) { }
  };

#endif // SMC_OB_TRADEHOOKS_MQH
