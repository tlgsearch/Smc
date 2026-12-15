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
   bool              m_beUseR;
   double            m_beAtR;
   int               m_beOffsetPoints;
   double            m_slBufferATR;
   int               m_slATRPeriod;
   bool              m_structureTP;
   int               m_structureBufferPoints;
   ENUM_SMC_TRAIL_MODE m_trailMode;
   double            m_trailStartR;
   int               m_trailATRPeriod;
   double            m_trailATRMult;
   int               m_trailSwingBars;
   int               m_trailStepPoints;
   bool              m_partialEnabled;
   double            m_partialAtR;
   double            m_partialPercent;
   double            m_oppExitMinProfitR;
   int               m_oppExitMinHoldBars;
   string            m_managementFile;
   int               m_managementHandle;
   double            m_openRiskPrice;
   bool              m_partialDone;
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
   datetime          m_openTime;
   string            m_resultFile;
   int               m_resultHandle;
   int               m_skipped;
   string            m_last;
   ulong             m_pendingOrder;
   long              m_pendingObId;
   double            m_pendingScore;
   int               m_pendingDir;
   double            m_pendingStop;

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

   //--- Treat active orders as exposure too, so a PLACED-but-not-filled
   //--- market request cannot be duplicated by the next signal.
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

   bool CloseConfirmed(const ulong ticket,const long identifier)
     {
      bool apiOk=m_trade.PositionClose(ticket);
      uint rc=m_trade.ResultRetcode();
      if(!apiOk || (rc!=TRADE_RETCODE_DONE && rc!=TRADE_RETCODE_DONE_PARTIAL))
         return false;
      return !PositionIdentifierIsOpen(identifier);
     }

   void TrackConfirmedPosition(const ulong deal,const int dir,const double stop,
                               const double fallbackRisk,const long obId,const double score)
     {
      m_openPosId=0;
      m_openRiskPrice=0.0;
      m_partialDone=false;
      if(deal>0 && HistoryDealSelect(deal))
         m_openPosId=(long)HistoryDealGetInteger(deal,DEAL_POSITION_ID);

      ulong ticket=0;
      int posDir=0;
      datetime opened=0;
      if(FindPosition(ticket,posDir,opened) && PositionSelectByTicket(ticket))
        {
         if(m_openPosId<=0)
            m_openPosId=PositionGetInteger(POSITION_IDENTIFIER);
         double fill=PositionGetDouble(POSITION_PRICE_OPEN);
         double volume=PositionGetDouble(POSITION_VOLUME);
         double actual=0.0;
         if(LossAtStop(posDir,volume,fill,stop,actual))
            m_openRiskMoney=actual;
         else
            m_openRiskMoney=fallbackRisk;
         m_openRiskPrice=MathAbs(fill-stop);
         m_partialDone=false;
         m_openTime=opened;
        }
      else
        {
         double fill=m_trade.ResultPrice();
         double volume=m_trade.ResultVolume();
         double actual=0.0;
         if(fill>0.0 && volume>0.0 && LossAtStop(dir,volume,fill,stop,actual))
            m_openRiskMoney=actual;
         else
            m_openRiskMoney=fallbackRisk;
         m_openRiskPrice=MathAbs(fill-stop);
         m_partialDone=false;
         m_openTime=TimeCurrent();
        }
      m_openObId=obId;
      m_openScore=score;
     }

   bool RecentATR(const int period,double &atr) const
     {
      atr=0.0;
      if(period<1 || m_obTF==PERIOD_CURRENT)
         return false;
      MqlRates rates[];
      ArraySetAsSeries(rates,true);
      int need=period+1;
      int got=CopyRates(_Symbol,m_obTF,1,need,rates);
      if(got<need)
         return false;
      double sum=0.0;
      for(int i=0; i<period; i++)
        {
         double tr1=rates[i].high-rates[i].low;
         double tr2=MathAbs(rates[i].high-rates[i+1].close);
         double tr3=MathAbs(rates[i].low-rates[i+1].close);
         sum+=MathMax(tr1,MathMax(tr2,tr3));
        }
      atr=sum/period;
      return (MathIsValidNumber(atr) && atr>0.0);
     }

   double NearestOppositeTarget(const CSMCDetector &det,const int dir,
                                const double entry,long &targetId) const
     {
      targetId=0;
      int want=(dir==SMC_DIR_BULL) ? SMC_DIR_BEAR : SMC_DIR_BULL;
      SOrderBlock obs[];
      int n=det.GetLiveOBs(want,obs);
      double target=0.0;
      for(int i=0; i<n; i++)
        {
         double edge=(dir==SMC_DIR_BULL) ? obs[i].bottom : obs[i].top;
         if((dir==SMC_DIR_BULL && edge<=entry) || (dir==SMC_DIR_BEAR && edge>=entry))
            continue;
         if(target==0.0 || (dir==SMC_DIR_BULL && edge<target) ||
            (dir==SMC_DIR_BEAR && edge>target))
           {
            target=edge;
            targetId=obs[i].id;
           }
        }
      return target;
     }

   void LogManagement(const string action,const string reason,const ulong ticket,
                      const int dir,const double price,const double slBefore,
                      const double slAfter,const double tp,const double rMultiple)
     {
      if(StringLen(m_managementFile)==0)
         return;
      if(m_managementHandle==INVALID_HANDLE)
        {
         m_managementHandle=FileOpen(m_managementFile,FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_COMMON,',');
         if(m_managementHandle==INVALID_HANDLE)
            return;
         if(FileSize(m_managementHandle)==0)
            FileWrite(m_managementHandle,"time","symbol","position_id","ticket","action","reason",
                      "direction","price","sl_before","sl_after","tp","r_multiple");
         FileSeek(m_managementHandle,0,SEEK_END);
        }
      FileWrite(m_managementHandle,TimeToString(TimeCurrent(),TIME_DATE|TIME_SECONDS),_Symbol,
                m_openPosId,ticket,action,reason,dir==SMC_DIR_BULL ? "BUY" : "SELL",
                DoubleToString(price,_Digits),DoubleToString(slBefore,_Digits),
                DoubleToString(slAfter,_Digits),DoubleToString(tp,_Digits),DoubleToString(rMultiple,3));
      FileFlush(m_managementHandle);
     }

   bool HasExitDealForPosition(const long identifier)
     {
      if(identifier<=0 || !HistorySelectByPosition((ulong)identifier))
         return false;
      for(int i=0; i<HistoryDealsTotal(); i++)
        {
         ulong deal=HistoryDealGetTicket(i);
         if(deal==0)
            continue;
         ENUM_DEAL_ENTRY entry=(ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal,DEAL_ENTRY);
         if(entry==DEAL_ENTRY_OUT || entry==DEAL_ENTRY_OUT_BY)
            return true;
        }
      return false;
     }

public:
                     CSMCTradeEngine(void) : m_enabled(false),m_oppExit(false),m_rr(1.0),
                        m_ride(false),m_alerts(true),m_guard(NULL),m_riskPct(false),
                        m_riskPercent(0.5),m_beEnabled(false),m_bePoints(100),
                        m_beUseR(true),m_beAtR(1.0),m_beOffsetPoints(0),
                        m_slBufferATR(0.0),m_slATRPeriod(14),m_structureTP(false),
                        m_structureBufferPoints(0),m_trailMode(SMC_TRAIL_OFF),
                        m_trailStartR(1.0),m_trailATRPeriod(14),m_trailATRMult(2.0),
                        m_trailSwingBars(5),m_trailStepPoints(10),
                        m_partialEnabled(false),m_partialAtR(1.0),m_partialPercent(50.0),
                        m_oppExitMinProfitR(0.0),m_oppExitMinHoldBars(0),
                        m_managementFile("SMC_Management_Decisions.csv"),m_managementHandle(INVALID_HANDLE),
                        m_openRiskPrice(0.0),m_partialDone(false),
                        m_lots(0.01),m_magic(0),m_obTF(PERIOD_CURRENT),m_ready(false),m_warned(false),
                        m_sent(0),m_closed(0),m_beMoved(0),m_rideExits(0),m_alerted(0),
                        m_openPosId(0),m_openObId(0),m_openScore(0.0),m_openRiskMoney(0.0),
                        m_openTime(0),m_resultHandle(INVALID_HANDLE),m_skipped(0),m_last(""),
                        m_pendingOrder(0),m_pendingObId(0),m_pendingScore(0.0),
                        m_pendingDir(SMC_DIR_BULL),m_pendingStop(0.0) {}

   void Init(const bool enabled,const double lots,const long magic,const int slippage,
             const double rr,const bool beEnabled,const int bePoints,const bool ride,
             const bool alerts,const bool riskPct,const double riskPercent)
     {
      m_enabled=enabled;
      m_lots=(lots>0.0 ? lots : 0.01);
      m_rr=(rr>0.0 ? rr : 1.0);
      m_beEnabled=beEnabled;
      m_bePoints=(bePoints>0 ? bePoints : 100);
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
      m_pendingDir=SMC_DIR_BULL;
      m_openPosId=0;
      m_openRiskPrice=0.0;
      m_partialDone=false;
      if(m_managementHandle!=INVALID_HANDLE)
        {
         FileClose(m_managementHandle);
         m_managementHandle=INVALID_HANDLE;
        }
      SyncPositionTracking();
     }

   void ConfigureManagement(const bool beUseR,const double beAtR,const int beOffsetPoints,
                            const double slBufferATR,const int slATRPeriod,
                            const bool structureTP,const int structureBufferPoints,
                            const ENUM_SMC_TRAIL_MODE trailMode,const double trailStartR,
                            const int trailATRPeriod,const double trailATRMult,
                            const int trailSwingBars,const int trailStepPoints,
                            const bool partialEnabled,const double partialAtR,
                            const double partialPercent,const double oppositeMinProfitR,
                            const int oppositeMinHoldBars,const string managementFile)
     {
      m_beUseR=beUseR;
      m_beAtR=MathMax(0.01,beAtR);
      m_beOffsetPoints=MathMax(0,beOffsetPoints);
      m_slBufferATR=MathMax(0.0,slBufferATR);
      m_slATRPeriod=MathMax(1,slATRPeriod);
      m_structureTP=structureTP;
      m_structureBufferPoints=MathMax(0,structureBufferPoints);
      m_trailMode=trailMode;
      m_trailStartR=MathMax(0.0,trailStartR);
      m_trailATRPeriod=MathMax(1,trailATRPeriod);
      m_trailATRMult=MathMax(0.1,trailATRMult);
      m_trailSwingBars=MathMax(2,trailSwingBars);
      m_trailStepPoints=MathMax(0,trailStepPoints);
      m_partialEnabled=partialEnabled;
      m_partialAtR=MathMax(0.01,partialAtR);
      m_partialPercent=MathMax(1.0,MathMin(90.0,partialPercent));
      m_oppExitMinProfitR=MathMax(0.0,oppositeMinProfitR);
      m_oppExitMinHoldBars=MathMax(0,oppositeMinHoldBars);
      m_managementFile=managementFile;
      if(m_managementHandle!=INVALID_HANDLE)
        {
         FileClose(m_managementHandle);
         m_managementHandle=INVALID_HANDLE;
        }
     }

   void CloseManagementFile(void)
     {
      if(m_managementHandle!=INVALID_HANDLE)
        {
         FileClose(m_managementHandle);
         m_managementHandle=INVALID_HANDLE;
        }
     }

   void SetEnabled(const bool on) { if(on!=m_enabled) { m_enabled=on; Print("[SMC-TRADE] execution ",on ? "ON" : "OFF"); } }
   void SetLots(const double lots) { if(lots>0.0) m_lots=lots; }
   void SetOBTimeframe(const ENUM_TIMEFRAMES tf) { m_obTF=tf; }
   void SetTargetRR(const double rr) { if(rr>0.0) m_rr=rr; }
   void SetBreakEven(const bool on,const int points)
     {
      if(on!=m_beEnabled)
         Print("[SMC-TRADE] break even ",on ? "ON" : "OFF");
      m_beEnabled=on;
      if(points>0)
         m_bePoints=points;
     }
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
      return StringFormat("trading %s | %s | %s | BE %s (%d pts) | opposite exit %s | alerts %s | sent %d | closed %d | skipped %d%s",
                          m_enabled ? "ON" : "OFF",
                          m_riskPct ? StringFormat("risk %.2f%%",m_riskPercent) : StringFormat("fixed %.2f lots",m_lots),
                          m_ride ? "ride" : StringFormat("1:%.2f",m_rr),
                          m_beEnabled ? "ON" : "OFF",m_bePoints,m_oppExit ? "ON" : "OFF",
                          m_alerts ? "ON" : "OFF",m_sent,m_closed,m_skipped,
                          m_last=="" ? "" : " | "+m_last);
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

      if(recovered)
        {
         m_openPosId=identifier;
         m_openTime=opened;
         m_openObId=0;
         m_openScore=0.0;
        }

      // Preserve the original R denominator after stop changes and partial closes.
      // If this EA restarted, reconstruct it only when the current stop is still on the loss side.
      double sl=PositionGetDouble(POSITION_SL);
      double entry=PositionGetDouble(POSITION_PRICE_OPEN);
      double volume=PositionGetDouble(POSITION_VOLUME);
      if(m_openRiskPrice<=0.0 && sl>0.0 &&
         ((dir==SMC_DIR_BULL && sl<entry) || (dir==SMC_DIR_BEAR && sl>entry)))
         m_openRiskPrice=MathAbs(entry-sl);
      if(m_openRiskMoney<=0.0 && sl>0.0)
        {
         double initialRisk=0.0;
         if(LossAtStop(dir,volume,entry,sl,initialRisk))
            m_openRiskMoney=initialRisk;
        }
      if(recovered)
         m_partialDone=HasExitDealForPosition(identifier);
      if(recovered)
         PrintFormat("[SMC-TRADE] recovered open position %I64d; risk estimate %.2f (%.5f price)",
                     m_openPosId,m_openRiskMoney,m_openRiskPrice);
     }

   //--- A signal is sized and margin-checked before an order request is sent.
   bool OnSignal(const int dir,const double obTop,const double obBottom,
                 const long obId,const long cisdId,const CSMCDetector &det,
                 const double score=0.0)
     {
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
      double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*point;
      double entry=(dir==SMC_DIR_BULL) ? tick.ask : tick.bid;
      double sl=(dir==SMC_DIR_BULL) ? obBottom : obTop;
      if(m_slBufferATR>0.0)
        {
         double atr=0.0;
         if(!RecentATR(m_slATRPeriod,atr))
           {
            m_skipped++;
            m_last="skip: closed-bar ATR unavailable for initial stop buffer";
            Print("[SMC-TRADE] ",m_last);
            return false;
           }
         sl+=(dir==SMC_DIR_BULL ? -atr*m_slBufferATR : atr*m_slBufferATR);
        }
      sl=NormalizeDouble(sl,digits);
      double risk=(dir==SMC_DIR_BULL) ? entry-sl : sl-entry;
      double tp=m_ride ? 0.0 : ((dir==SMC_DIR_BULL) ? entry+risk*m_rr : entry-risk*m_rr);
      tp=(tp>0.0) ? NormalizeDouble(tp,digits) : 0.0;
      if(!m_ride && m_structureTP)
        {
         long targetId=0;
         double target=NearestOppositeTarget(det,dir,entry,targetId);
         if(target>0.0)
           {
            target+=(dir==SMC_DIR_BULL ? -1.0 : 1.0)*m_structureBufferPoints*point;
            target=NormalizeDouble(target,digits);
            bool ahead=(dir==SMC_DIR_BULL ? target-entry>stops : entry-target>stops);
            if(ahead)
              {
               tp=target;
               PrintFormat("[SMC-TRADE] structure TP selected at opposite OB #%I64d (%.*f)",
                           targetId,digits,tp);
              }
            else
               Print("[SMC-TRADE] opposing OB target is too close; fixed R:R target retained");
           }
         else
            Print("[SMC-TRADE] no opposing OB target ahead; fixed R:R target retained");
        }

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
         TrackConfirmedPosition(deal,dir,sl,expectedLoss,obId,score);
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
         m_last=StringFormat("order %I64u placed; waiting for broker fill confirmation",order);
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
            m_openScore=m_pendingScore;
            double risk=0.0;
            if(LossAtStop(m_pendingDir,totalVolume,weightedPrice/totalVolume,m_pendingStop,risk))
               m_openRiskMoney=risk;
            else
               m_openRiskMoney=0.0;
           }

         if(m_openPosId==positionId)
           {
            m_openObId=m_pendingObId;
            m_openScore=m_pendingScore;
            m_sent++;
            m_last=StringFormat("placed order %I64u confirmed from deal history; position %I64d reconciled",
                                order,positionId);
            Print("[SMC-TRADE] confirmed: ",m_last);
            m_pendingOrder=0;
            m_pendingObId=0;
            m_pendingScore=0.0;
            m_pendingStop=0.0;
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

      // Position history is the source of truth. Include every entry/exit deal so
      // partial closes, commission, swap and fees are reflected in the final net.
      double grossProfit=0.0;
      double commission=0.0;
      double swap=0.0;
      double fees=0.0;
      double entryVolume=0.0;
      double entryValue=0.0;
      double exitVolume=0.0;
      double exitValue=0.0;
      datetime closeTime=0;
      string direction="UNKNOWN";
      int deals=HistoryDealsTotal();
      for(int i=0; i<deals; i++)
        {
         ulong deal=HistoryDealGetTicket(i);
         if(deal==0)
            continue;
         ENUM_DEAL_TYPE dealType=(ENUM_DEAL_TYPE)HistoryDealGetInteger(deal,DEAL_TYPE);
         ENUM_DEAL_ENTRY dealEntry=(ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal,DEAL_ENTRY);
         double volume=HistoryDealGetDouble(deal,DEAL_VOLUME);
         double price=HistoryDealGetDouble(deal,DEAL_PRICE);
         grossProfit+=HistoryDealGetDouble(deal,DEAL_PROFIT);
         commission+=HistoryDealGetDouble(deal,DEAL_COMMISSION);
         swap+=HistoryDealGetDouble(deal,DEAL_SWAP);
         fees+=HistoryDealGetDouble(deal,DEAL_FEE);

         if(dealEntry==DEAL_ENTRY_IN &&
            (dealType==DEAL_TYPE_BUY || dealType==DEAL_TYPE_SELL))
           {
            entryVolume+=volume;
            entryValue+=volume*price;
            direction=(dealType==DEAL_TYPE_BUY) ? "BUY" : "SELL";
           }
         else if((dealEntry==DEAL_ENTRY_OUT || dealEntry==DEAL_ENTRY_OUT_BY ||
                  dealEntry==DEAL_ENTRY_INOUT) &&
                 (dealType==DEAL_TYPE_BUY || dealType==DEAL_TYPE_SELL))
           {
            exitVolume+=volume;
            exitValue+=volume*price;
           }

         datetime dealTime=(datetime)HistoryDealGetInteger(deal,DEAL_TIME);
         if(dealTime>closeTime)
            closeTime=dealTime;
        }

      double netProfit=grossProfit+commission+swap+fees;
      double entryPrice=(entryVolume>0.0) ? entryValue/entryVolume : 0.0;
      double exitPrice=(exitVolume>0.0) ? exitValue/exitVolume : 0.0;
      double realisedR=(m_openRiskMoney>0.0) ? netProfit/m_openRiskMoney : 0.0;
      string brokerCompany=AccountInfoString(ACCOUNT_COMPANY);
      string brokerServer=AccountInfoString(ACCOUNT_SERVER);
      string accountCurrency=AccountInfoString(ACCOUNT_CURRENCY);

      if(StringLen(m_resultFile)>0)
        {
         if(m_resultHandle==INVALID_HANDLE)
           {
            m_resultHandle=FileOpen(m_resultFile,FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_COMMON,',');
            if(m_resultHandle!=INVALID_HANDLE)
               FileSeek(m_resultHandle,0,SEEK_END);
           }
         if(m_resultHandle!=INVALID_HANDLE)
           {
            if(FileSize(m_resultHandle)==0)
               FileWrite(m_resultHandle,"open_time","close_time","broker_company","broker_server",
                         "account_currency","symbol","ob_timeframe","direction","entry_volume",
                         "entry_price","exit_price","initial_risk_price","risk_money","gross_profit",
                         "commission","swap","fees","net_profit","realised_r","ob_id","score");
            FileSeek(m_resultHandle,0,SEEK_END);
            FileWrite(m_resultHandle,TimeToString(m_openTime,TIME_DATE|TIME_SECONDS),
                      TimeToString(closeTime>0 ? closeTime : TimeCurrent(),TIME_DATE|TIME_SECONDS),
                      brokerCompany,brokerServer,accountCurrency,_Symbol,EnumToString(m_obTF),direction,
                      DoubleToString(entryVolume,8),DoubleToString(entryPrice,_Digits),
                      DoubleToString(exitPrice,_Digits),DoubleToString(m_openRiskPrice,_Digits),
                      DoubleToString(m_openRiskMoney,2),DoubleToString(grossProfit,2),
                      DoubleToString(commission,2),DoubleToString(swap,2),DoubleToString(fees,2),
                      DoubleToString(netProfit,2),DoubleToString(realisedR,5),
                      m_openObId,DoubleToString(m_openScore,1));
            FileFlush(m_resultHandle);
           }
        }
      PrintFormat("[SMC-TRADE] closed OB #%I64d %s: net %.2f (gross %.2f, costs %.2f, %.3f R), score %.1f",
                  m_openObId,direction,netProfit,grossProfit,commission+swap+fees,realisedR,m_openScore);
      if(m_guard!=NULL)
         m_guard.OnTradeClosed(netProfit);
      m_openPosId=0;
      m_openObId=0;
      m_openScore=0.0;
      m_openRiskMoney=0.0;
      m_openRiskPrice=0.0;
      m_partialDone=false;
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
      if(CloseConfirmed(ticket,identifier))
        {
         m_guard.ClearFlatten();
         Print("[SMC-TRADE] equity-stop flatten confirmed by broker");
         return true;
        }
      PrintFormat("[SMC-TRADE] equity-stop close not confirmed: retcode %u (%s); retrying",
                  m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
      return false;
     }

   bool ManageOpenPosition(void)
     {
      // Management remains active when entry execution is switched off.
      if(!m_ready)
         return false;
      ulong ticket=0;
      int dir=0;
      datetime opened=0;
      if(!FindPosition(ticket,dir,opened) || !PositionSelectByTicket(ticket))
         return false;
      MqlTick tick;
      if(!SymbolInfoTick(_Symbol,tick))
         return false;
      double point=SymbolInfoDouble(_Symbol,SYMBOL_POINT);
      if(point<=0.0 || tick.bid<=0.0 || tick.ask<=0.0)
         return false;
      int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
      double entry=NormalizeDouble(PositionGetDouble(POSITION_PRICE_OPEN),digits);
      double sl=PositionGetDouble(POSITION_SL);
      double tp=PositionGetDouble(POSITION_TP);
      double price=(dir==SMC_DIR_BULL ? tick.bid : tick.ask);
      double move=(dir==SMC_DIR_BULL ? price-entry : entry-price);
      double rPrice=m_openRiskPrice;
      if(rPrice<=0.0 && sl>0.0 &&
         ((dir==SMC_DIR_BULL && sl<entry) || (dir==SMC_DIR_BEAR && sl>entry)))
         rPrice=MathAbs(entry-sl);
      double r=(rPrice>0.0 ? move/rPrice : 0.0);

      if(m_partialEnabled && !m_partialDone && rPrice>0.0 && r>=m_partialAtR)
        {
         double volume=PositionGetDouble(POSITION_VOLUME);
         double minVol=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
         double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
         if(AccountInfoInteger(ACCOUNT_MARGIN_MODE)!=ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
           {
            m_partialDone=true;
            LogManagement("PARTIAL_SKIPPED","partial close requires hedging account",ticket,dir,
                          price,sl,sl,tp,r);
           }
         else if(step>0.0 && minVol>0.0)
           {
            double closeVol=NormLotsDown(volume*m_partialPercent/100.0);
            double remain=NormalizeDouble(volume-closeVol,VolumeDigits(step));
            double validRemain=NormLotsDown(remain);
            if(closeVol<minVol-1e-9 || remain<minVol-1e-9 ||
               validRemain<=0.0 || MathAbs(validRemain-remain)>step*1e-6)
              {
               m_partialDone=true;
               LogManagement("PARTIAL_SKIPPED","broker volume cannot be split into valid parts",
                             ticket,dir,price,sl,sl,tp,r);
              }
            else
              {
               bool ok=m_trade.PositionClosePartial(ticket,closeVol);
               uint rc=m_trade.ResultRetcode();
               if(ok && (rc==TRADE_RETCODE_DONE || rc==TRADE_RETCODE_DONE_PARTIAL) &&
                  PositionSelectByTicket(ticket) &&
                  PositionGetDouble(POSITION_VOLUME)<volume-1e-9)
                 {
                  m_partialDone=true;
                  LogManagement("PARTIAL_CLOSE","R threshold reached",ticket,dir,price,sl,sl,tp,r);
                 }
               else
                  LogManagement("PARTIAL_FAILED",m_trade.ResultRetcodeDescription(),ticket,dir,
                                price,sl,sl,tp,r);
              }
           }
        }

      if(!PositionSelectByTicket(ticket))
         return false;
      sl=PositionGetDouble(POSITION_SL);
      tp=PositionGetDouble(POSITION_TP);
      double desired=sl;
      bool be=false,trail=false;
      string action="";
      bool beReady=(m_beEnabled && ((m_beUseR && rPrice>0.0 && r>=m_beAtR) ||
                                   (!m_beUseR && move>=m_bePoints*point)));
      if(beReady)
        {
         double beSL=NormalizeDouble(entry+(dir==SMC_DIR_BULL ? 1.0 : -1.0)*m_beOffsetPoints*point,digits);
         bool tighter=(dir==SMC_DIR_BULL ? (desired<=0.0 || beSL>desired+point*0.5)
                                            : (desired<=0.0 || beSL<desired-point*0.5));
         if(tighter)
           {
            desired=beSL;
            be=true;
            action="BREAK_EVEN";
           }
        }

      if(m_trailMode!=SMC_TRAIL_OFF && rPrice>0.0 && r>=m_trailStartR)
        {
         double candidate=0.0;
         bool found=false;
         if(m_trailMode==SMC_TRAIL_ATR)
           {
            double atr=0.0;
            if(RecentATR(m_trailATRPeriod,atr))
              {
               candidate=(dir==SMC_DIR_BULL ? price-atr*m_trailATRMult : price+atr*m_trailATRMult);
               found=true;
              }
           }
         else if(m_trailMode==SMC_TRAIL_SWING)
           {
            if(dir==SMC_DIR_BULL)
              {
               int sh=iLowest(_Symbol,m_obTF,MODE_LOW,m_trailSwingBars,1);
               if(sh>=1){candidate=iLow(_Symbol,m_obTF,sh);found=(candidate>0.0);}
              }
            else
              {
               int sh=iHighest(_Symbol,m_obTF,MODE_HIGH,m_trailSwingBars,1);
               if(sh>=1){candidate=iHigh(_Symbol,m_obTF,sh);found=(candidate>0.0);}
              }
           }
         if(found)
           {
            candidate=NormalizeDouble(candidate,digits);
            double step=MathMax(1,m_trailStepPoints)*point;
            bool tighter=(dir==SMC_DIR_BULL ? (desired<=0.0 || candidate>desired+step)
                                               : (desired<=0.0 || candidate<desired-step));
            if(tighter)
              {
               desired=candidate;
               trail=true;
               action=(action=="" ? "TRAIL" : action+"+TRAIL");
              }
           }
        }

      if(desired<=0.0 || MathAbs(desired-sl)<point*0.5)
         return false;
      double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*point;
      double freeze=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL)*point;
      double minDist=MathMax(stops,freeze);
      bool valid=(dir==SMC_DIR_BULL ? desired<tick.bid-minDist : desired>tick.ask+minDist);
      if(!valid)
         return false;
      if(!ModifyConfirmed(ticket,desired,tp))
        {
         LogManagement("STOP_MODIFY_FAILED",m_trade.ResultRetcodeDescription(),ticket,dir,
                       price,sl,desired,tp,r);
         return false;
        }
      if(be)
         m_beMoved++;
      LogManagement(action,"broker modification confirmed",ticket,dir,price,sl,desired,tp,r);
      m_last=StringFormat("%s stop updated at %.2f R",action,r);
      Print("[SMC-MANAGE] ",m_last);
      return (be || trail);
     }

   bool RideOpenPosition(const CSMCDetector &det)
     {
      if(!m_ride || !m_ready)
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
         if(!CloseConfirmed(ticket,identifier))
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
      if(!m_oppExit || !m_ready || e.historical || e.type!=SMC_EVT_OB_RETEST)
         return false;
      ulong ticket=0;
      int posDir=0;
      datetime opened=0;
      if(!FindPosition(ticket,posDir,opened) || !PositionSelectByTicket(ticket))
         return false;
      long identifier=PositionGetInteger(POSITION_IDENTIFIER);
      if(e.dir==posDir)
         return false;
      int idx=det.FindById(e.obId);
      SOrderBlock ob;
      if(idx<0 || !det.GetOB(idx,ob) || ob.confirmTime<=opened)
         return false;
      int heldBars=iBarShift(_Symbol,m_obTF,opened,false);
      if(m_oppExitMinHoldBars>0 && heldBars>=0 && heldBars<m_oppExitMinHoldBars)
        {
         LogManagement("OPPOSITE_EXIT_SUPPRESSED","minimum holding bars not reached",ticket,
                       posDir,PositionGetDouble(POSITION_PRICE_CURRENT),PositionGetDouble(POSITION_SL),
                       PositionGetDouble(POSITION_SL),PositionGetDouble(POSITION_TP),0.0);
         return false;
        }
      if(m_oppExitMinProfitR>0.0 && m_openRiskPrice>0.0)
        {
         MqlTick q;
         if(SymbolInfoTick(_Symbol,q))
           {
            double entryPrice=PositionGetDouble(POSITION_PRICE_OPEN);
            double px=(posDir==SMC_DIR_BULL ? q.bid : q.ask);
            double moved=(posDir==SMC_DIR_BULL ? px-entryPrice : entryPrice-px);
            double liveR=moved/m_openRiskPrice;
            if(liveR<m_oppExitMinProfitR)
              {
               LogManagement("OPPOSITE_EXIT_SUPPRESSED","minimum profit R not reached",ticket,
                             posDir,px,PositionGetDouble(POSITION_SL),PositionGetDouble(POSITION_SL),
                             PositionGetDouble(POSITION_TP),liveR);
               return false;
              }
           }
        }
      if(!CloseConfirmed(ticket,identifier))
        {
         m_last=StringFormat("opposite-block close not confirmed: %u (%s)",
                             m_trade.ResultRetcode(),m_trade.ResultRetcodeDescription());
         Print("[SMC-TRADE] ",m_last);
         LogManagement("OPPOSITE_BLOCK_EXIT_FAILED",m_trade.ResultRetcodeDescription(),ticket,
                       posDir,0.0,0.0,0.0,0.0,0.0);
         return false;
        }
      LogManagement("OPPOSITE_BLOCK_EXIT","confirmed retest of new opposite OB",ticket,
                    posDir,0.0,0.0,0.0,0.0,0.0);
      m_closed++;
      m_last=StringFormat("closed %s on retested opposite %s #%I64d",
                          posDir==SMC_DIR_BULL ? "BUY" : "SELL",
                          zorder ? "ZOrder Block" : "Order Block",e.obId);
      Print("[SMC-TRADE] ",m_last);
      return true;
     }

   void OnDetectorEvent(const SSMCEvent &e,const CSMCDetector &det) { OnOppositeBlockRetest(e,det,false); }
   void OnZOrderEvent(const SSMCEvent &e,const CSMCDetector &zdet) { OnOppositeBlockRetest(e,zdet,true); }
   void OnCISDEvent(const int type,const long id,const int dir,const datetime t,
                    const double price,const bool historical) { }
   void OnConnectionEvent(const int type,const long setupId,const long obId,const int obKind,
                          const int dir,const long cisdId,const datetime t,const double price,
                          const bool historical) { }
   void OnNewBar(const CSMCDetector &det) { }
  };

#endif // SMC_OB_TRADEHOOKS_MQH
