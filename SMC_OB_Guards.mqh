//+------------------------------------------------------------------+
//|                                               SMC_OB_Guards.mqh  |
//|  SPDX-License-Identifier: MIT                                    |
//|  Persistent capital and execution protection.                    |
//|                                                                  |
//|  Daily and weekly limits use account equity from persisted       |
//|  per-account/magic/symbol period baselines; floating P/L counts. |
//|  First install captures the current equity as the active-period  |
//|  baseline. Breaches remain latched until the next server period. |
//+------------------------------------------------------------------+
#ifndef SMC_OB_GUARDS_MQH
#define SMC_OB_GUARDS_MQH

enum ENUM_GUARD_BLOCK
  {
   GUARD_OK = 0,
   GUARD_DAILY_LOSS,
   GUARD_WEEKLY_LOSS,
   GUARD_CONSEC_LOSSES,
   GUARD_EQUITY_STOP,
   GUARD_SPREAD,
   GUARD_VOLATILITY
  };

string SMC_GuardName(const ENUM_GUARD_BLOCK g)
  {
   switch(g)
     {
      case GUARD_DAILY_LOSS:     return "daily equity loss limit";
      case GUARD_WEEKLY_LOSS:    return "weekly equity loss limit";
      case GUARD_CONSEC_LOSSES:  return "consecutive-loss limit";
      case GUARD_EQUITY_STOP:    return "equity high-water stop";
      case GUARD_SPREAD:         return "spread too wide";
      case GUARD_VOLATILITY:     return "volatility data/limit";
     }
   return "none";
  }

class CSMCCapitalGuard
  {
private:
   bool              m_on;
   double            m_dailyPct;
   double            m_weeklyPct;
   int               m_maxConsec;
   double            m_equityStopPct;
   double            m_spreadPctOfR;
   double            m_volSpikeMult;
   int               m_volAvgBars;

   long              m_magic;
   bool              m_ready;
   int               m_atrHandle;
   datetime          m_dayStart;
   datetime          m_weekStart;
   double            m_dayStartEquity;
   double            m_weekStartEquity;
   double            m_dayRealised;
   double            m_weekRealised;
   double            m_peakEquity;
   int               m_consec;
   datetime          m_lastLossTime;
   bool              m_dayHalted;
   bool              m_weekHalted;
   bool              m_halted;
   bool              m_flatten;
   ENUM_GUARD_BLOCK  m_lastBlock;
   int               m_refused;

   uint SymbolHash(void) const
     {
      uint hash=2166136261;
      for(int i=0; i<StringLen(_Symbol); i++)
         hash=(hash^(uint)StringGetCharacter(_Symbol,i))*16777619;
      return hash;
     }

   //--- Keep the name below the 63-character terminal Global Variable limit.
   string GVName(const string key) const
     {
      return StringFormat("SMCG_%I64d_%I64d_%u_%s",
                          AccountInfoInteger(ACCOUNT_LOGIN),m_magic,SymbolHash(),key);
     }

   void Store(const string key,const double value) const
     {
      GlobalVariableSet(GVName(key),value);
     }

   double Load(const string key,const double fallback) const
     {
      double value=0.0;
      if(GlobalVariableGet(GVName(key),value))
         return value;
      return fallback;
     }

   void Persist(const bool flush=true) const
     {
      Store("dayStart",(double)m_dayStart);
      Store("weekStart",(double)m_weekStart);
      Store("dayStartEquity",m_dayStartEquity);
      Store("weekStartEquity",m_weekStartEquity);
      Store("dayPL",m_dayRealised);
      Store("weekPL",m_weekRealised);
      Store("peak",m_peakEquity);
      Store("consec",(double)m_consec);
      Store("lastLoss",(double)m_lastLossTime);
      Store("dayHalted",m_dayHalted ? 1.0 : 0.0);
      Store("weekHalted",m_weekHalted ? 1.0 : 0.0);
      Store("halted",m_halted ? 1.0 : 0.0);
      if(flush)
         GlobalVariablesFlush();
     }

   static datetime DayOf(const datetime t)
     {
      MqlDateTime d;
      TimeToStruct(t,d);
      d.hour=0;
      d.min=0;
      d.sec=0;
      return StructToTime(d);
     }

   //--- Broker server week starts on Monday 00:00. A Sunday session belongs
   //--- to the week about to start, so map Sunday to the following Monday.
   static datetime WeekOf(const datetime t)
     {
      MqlDateTime d;
      TimeToStruct(t,d);
      int back=(d.day_of_week==0) ? -1 : d.day_of_week-1;
      return DayOf(t)-back*86400;
     }

   static bool LossLimitBreached(const double baseline,const double equity,const double pct)
     {
      return (baseline>0.0 && pct>0.0 &&
              equity<=baseline*(1.0-pct/100.0));
     }

   static int NextConsecutiveLossCount(const int current,const double closedProfit)
     {
      return (closedProfit<0.0 ? current+1 : 0);
     }

   static bool ConsecutiveLockActive(const int losses,const int maximum,
                                     const datetime lastLoss,const datetime now)
     {
      return (maximum>0 && losses>=maximum && lastLoss>0 &&
              DayOf(now)<=DayOf(lastLoss));
     }

   void RollPeriods(const datetime now,const double equity)
     {
      if(m_dayStart==0 || DayOf(now)!=m_dayStart)
        {
         m_dayStart=DayOf(now);
         m_dayStartEquity=equity;
         m_dayRealised=0.0;
         m_dayHalted=false;
         PrintFormat("[SMC-GUARD] new server day baseline: equity %.2f",m_dayStartEquity);
        }
      if(m_weekStart==0 || WeekOf(now)!=m_weekStart)
        {
         m_weekStart=WeekOf(now);
         m_weekStartEquity=equity;
         m_weekRealised=0.0;
         m_weekHalted=false;
         PrintFormat("[SMC-GUARD] new server week baseline: equity %.2f",m_weekStartEquity);
        }
     }

public:
                     CSMCCapitalGuard(void) : m_on(false),m_dailyPct(0.0),m_weeklyPct(0.0),
                        m_maxConsec(0),m_equityStopPct(0.0),m_spreadPctOfR(0.0),
                        m_volSpikeMult(0.0),m_volAvgBars(200),m_magic(0),m_ready(false),
                        m_atrHandle(INVALID_HANDLE),m_dayStart(0),m_weekStart(0),
                        m_dayStartEquity(0.0),m_weekStartEquity(0.0),
                        m_dayRealised(0.0),m_weekRealised(0.0),m_peakEquity(0.0),
                        m_consec(0),m_lastLossTime(0),m_dayHalted(false),m_weekHalted(false),
                        m_halted(false),m_flatten(false),m_lastBlock(GUARD_OK),m_refused(0) {}

                    ~CSMCCapitalGuard(void)
     {
      if(m_atrHandle!=INVALID_HANDLE)
         IndicatorRelease(m_atrHandle);
     }

   void Configure(const bool on,const double dailyPct,const double weeklyPct,
                  const int maxConsec,const double equityStopPct,
                  const double spreadPctOfR,const double volSpikeMult,
                  const int volAvgBars,const long magic)
     {
      m_on=on;
      m_dailyPct=MathMax(0.0,dailyPct);
      m_weeklyPct=MathMax(0.0,weeklyPct);
      m_maxConsec=MathMax(0,maxConsec);
      m_equityStopPct=MathMax(0.0,equityStopPct);
      m_spreadPctOfR=MathMax(0.0,spreadPctOfR);
      m_volSpikeMult=MathMax(0.0,volSpikeMult);
      m_volAvgBars=MathMax(20,volAvgBars);
      m_magic=magic;
      m_refused=0;
      m_lastBlock=GUARD_OK;
      m_flatten=false;

      if(m_atrHandle!=INVALID_HANDLE)
        {
         IndicatorRelease(m_atrHandle);
         m_atrHandle=INVALID_HANDLE;
        }
      if(m_volSpikeMult>0.0)
        {
         m_atrHandle=iATR(_Symbol,PERIOD_CURRENT,14);
         if(m_atrHandle==INVALID_HANDLE)
            Print("[SMC-GUARD] ATR handle unavailable; volatility guard will block new trades until data is ready");
        }

      datetime now=TimeCurrent();
      double equity=AccountInfoDouble(ACCOUNT_EQUITY);
      m_dayStart=(datetime)Load("dayStart",0.0);
      m_weekStart=(datetime)Load("weekStart",0.0);
      m_dayRealised=Load("dayPL",0.0);
      m_weekRealised=Load("weekPL",0.0);
      m_dayStartEquity=Load("dayStartEquity",0.0);
      m_weekStartEquity=Load("weekStartEquity",0.0);
      // Older builds kept realised P/L but did not save period-start equity.
      // Reconstruct a conservative starting baseline during the one-time upgrade.
      if(m_dayStartEquity<=0.0 && m_dayStart>0 && DayOf(now)==m_dayStart)
         m_dayStartEquity=MathMax(0.0,equity-m_dayRealised);
      if(m_weekStartEquity<=0.0 && m_weekStart>0 && WeekOf(now)==m_weekStart)
         m_weekStartEquity=MathMax(0.0,equity-m_weekRealised);
      m_peakEquity=Load("peak",0.0);
      m_consec=(int)Load("consec",0.0);
      m_lastLossTime=(datetime)Load("lastLoss",0.0);
      m_dayHalted=(Load("dayHalted",0.0)>0.5);
      m_weekHalted=(Load("weekHalted",0.0)>0.5);
      m_halted=(Load("halted",0.0)>0.5);
      if(equity<=0.0)
         equity=AccountInfoDouble(ACCOUNT_BALANCE);
      if(m_peakEquity<=0.0)
         m_peakEquity=equity;

      if(m_dayStart==0 || DayOf(now)!=m_dayStart || m_dayStartEquity<=0.0)
        {
         m_dayStart=DayOf(now);
         m_dayStartEquity=equity;
         m_dayRealised=0.0;
         m_dayHalted=false;
        }
      if(m_weekStart==0 || WeekOf(now)!=m_weekStart || m_weekStartEquity<=0.0)
        {
         m_weekStart=WeekOf(now);
         m_weekStartEquity=equity;
         m_weekRealised=0.0;
         m_weekHalted=false;
        }
      m_ready=true;
      m_flatten=m_halted;
      Persist();

      if(m_on)
         Print("[SMC-GUARD] capital protection ON: ",Settings()," | ",Status());
      else
         Print("[SMC-GUARD] capital protection OFF");
     }

   //--- Strategy Tester runs are isolated from terminal Global Variables.
   void ResetState(void)
     {
      datetime now=TimeCurrent();
      double equity=AccountInfoDouble(ACCOUNT_EQUITY);
      m_dayStart=DayOf(now);
      m_weekStart=WeekOf(now);
      m_dayStartEquity=equity;
      m_weekStartEquity=equity;
      m_dayRealised=0.0;
      m_weekRealised=0.0;
      m_peakEquity=equity;
      m_consec=0;
      m_lastLossTime=0;
      m_dayHalted=false;
      m_weekHalted=false;
      m_halted=false;
      m_flatten=false;
      m_refused=0;
      m_lastBlock=GUARD_OK;
      Persist();
     }

   //--- Called on ticks and timer events. Daily/weekly triggers are sticky
   //--- for the remainder of their period and include floating P/L.
   bool Update(void)
     {
      if(!m_ready || !m_on)
         return false;
      datetime now=TimeCurrent();
      double equity=AccountInfoDouble(ACCOUNT_EQUITY);
      if(equity<=0.0)
         return false;

      bool changed=false;
      datetime oldDay=m_dayStart;
      datetime oldWeek=m_weekStart;
      RollPeriods(now,equity);
      if(oldDay!=m_dayStart || oldWeek!=m_weekStart)
         changed=true;

      if(equity>m_peakEquity)
        {
         m_peakEquity=equity;
         changed=true;
        }

      if(!m_dayHalted && LossLimitBreached(m_dayStartEquity,equity,m_dailyPct))
        {
         m_dayHalted=true;
         changed=true;
         PrintFormat("[SMC-GUARD] DAILY EQUITY LIMIT: equity %.2f breached %.2f%% from day start %.2f; no new trades until next server day",
                     equity,m_dailyPct,m_dayStartEquity);
        }

      if(!m_weekHalted && LossLimitBreached(m_weekStartEquity,equity,m_weeklyPct))
        {
         m_weekHalted=true;
         changed=true;
         PrintFormat("[SMC-GUARD] WEEKLY EQUITY LIMIT: equity %.2f breached %.2f%% from week start %.2f; no new trades until next server week",
                     equity,m_weeklyPct,m_weekStartEquity);
        }

      if(!m_halted && m_equityStopPct>0.0 && m_peakEquity>0.0 &&
         equity<=m_peakEquity*(1.0-m_equityStopPct/100.0))
        {
         m_halted=true;
         m_flatten=true;
         changed=true;
         PrintFormat("[SMC-GUARD] EQUITY HIGH-WATER STOP: equity %.2f is %.2f%% below peak %.2f; closing EA position and halting new trades",
                     equity,100.0*(m_peakEquity-equity)/m_peakEquity,m_peakEquity);
        }
      if(m_halted)
         m_flatten=true;
      if(changed)
         Persist(m_dayHalted || m_weekHalted || m_halted || oldDay!=m_dayStart || oldWeek!=m_weekStart);
      return m_flatten;
     }

   void OnTradeClosed(const double profit)
     {
      if(!m_ready)
         return;
      m_dayRealised+=profit;
      m_weekRealised+=profit;
      m_consec=NextConsecutiveLossCount(m_consec,profit);
      if(profit<0.0)
        {
         m_lastLossTime=TimeCurrent();
         if(m_on && m_maxConsec>0 && m_consec>=m_maxConsec)
            PrintFormat("[SMC-GUARD] %d consecutive losses reached; no new trades until the next server day",
                        m_consec);
        }
      // A profitable or breakeven close resets the consecutive-loss sequence.
      Persist();
     }

   bool NewSessionSinceLastLoss(void) const
     {
      if(m_lastLossTime==0)
         return true;
      return DayOf(TimeCurrent())>DayOf(m_lastLossTime);
     }

   bool SpreadTooWide(const double riskPrice) const
     {
      if(m_spreadPctOfR<=0.0)
         return false;
      if(riskPrice<=0.0)
         return true;
      MqlTick tick;
      if(!SymbolInfoTick(_Symbol,tick) || tick.ask<=0.0 || tick.bid<=0.0)
         return true; // fail closed when an enabled spread guard cannot read a tick
      double spread=tick.ask-tick.bid;
      return (spread>m_spreadPctOfR/100.0*riskPrice);
     }

   bool VolatilitySpike(void) const
     {
      if(m_volSpikeMult<=0.0)
         return false;
      if(m_atrHandle==INVALID_HANDLE)
         return true;
      double atr[];
      ArraySetAsSeries(atr,true);
      int need=m_volAvgBars;
      if(CopyBuffer(m_atrHandle,0,0,need,atr)<need)
         return true; // enabled guard blocks until enough ATR history exists

      double sum=0.0;
      for(int i=1; i<need; i++)
         sum+=atr[i];
      double average=sum/(need-1);
      if(average<=0.0 || atr[0]<=0.0)
         return true;
      return (atr[0]>m_volSpikeMult*average);
     }

   bool AllowNewTrade(const double riskPrice)
     {
      Update();
      m_lastBlock=GUARD_OK;
      if(!m_ready || !m_on)
         return true;

      if(m_halted)
         m_lastBlock=GUARD_EQUITY_STOP;
      else if(m_dayHalted)
         m_lastBlock=GUARD_DAILY_LOSS;
      else if(m_weekHalted)
         m_lastBlock=GUARD_WEEKLY_LOSS;
      else if(ConsecutiveLockActive(m_consec,m_maxConsec,m_lastLossTime,TimeCurrent()))
         m_lastBlock=GUARD_CONSEC_LOSSES;
      else if(SpreadTooWide(riskPrice))
         m_lastBlock=GUARD_SPREAD;
      else if(VolatilitySpike())
         m_lastBlock=GUARD_VOLATILITY;

      if(m_lastBlock==GUARD_OK)
         return true;
      m_refused++;
      Print("[SMC-GUARD] refused: ",SMC_GuardName(m_lastBlock));
      return false;
     }

   bool FlattenRequested(void) const { return m_flatten; }
   void ClearFlatten(void) { m_flatten=false; }

   bool Enabled(void) const { return m_on; }
   bool Halted(void) const { return m_halted; }
   int Refused(void) const { return m_refused; }
   int ConsecLosses(void) const { return m_consec; }
   double DayPL(void) const { return m_dayRealised; }
   double WeekPL(void) const { return m_weekRealised; }
   ENUM_GUARD_BLOCK LastBlock(void) const { return m_lastBlock; }

   void SetEnabled(const bool on)
     {
      if(on!=m_on)
         Print("[SMC-GUARD] capital protection ",on ? "ON" : "OFF");
      m_on=on;
      Persist();
     }

   bool RunSelfTests(void) const
     {
      datetime lossTime=StringToTime("2026.01.05 10:00:00");
      bool daily=(LossLimitBreached(10000.0,9800.0,2.0) &&
                  !LossLimitBreached(10000.0,9800.01,2.0));
      bool weekly=(LossLimitBreached(10000.0,9600.0,4.0) &&
                   !LossLimitBreached(10000.0,9600.01,4.0));
      bool floatingEquity=LossLimitBreached(10000.0,9790.0,2.0);
      bool streak=(NextConsecutiveLossCount(4,-1.0)==5 &&
                   NextConsecutiveLossCount(4,0.0)==0 &&
                   NextConsecutiveLossCount(4,1.0)==0);
      bool streakPause=(ConsecutiveLockActive(5,5,lossTime,lossTime+3600) &&
                        !ConsecutiveLockActive(5,5,lossTime,lossTime+86400) &&
                        !ConsecutiveLockActive(4,5,lossTime,lossTime+3600));
      bool ok=daily && weekly && floatingEquity && streak && streakPause;
      Print("[SMC-GUARD][TEST] daily 2%, weekly 4%, equity-based breach and consecutive-loss pause ",
            ok ? "PASSED" : "FAILED");
      return ok;
     }

   // Manual period re-arm: only the selected period is rebased. The configured
   // percentage limit and the independent high-water stop are never changed.
   bool ResetDailyLossLock(void)
     {
      if(!m_ready || !m_on || m_halted)
         return false;
      double equity=AccountInfoDouble(ACCOUNT_EQUITY);
      if(equity<=0.0)
         return false;
      m_dayStart=DayOf(TimeCurrent());
      m_dayStartEquity=equity;
      m_dayRealised=0.0;
      m_dayHalted=false;
      Persist();
      PrintFormat("[SMC-GUARD][MANUAL RESET] daily lock reset at %s; equity baseline %.2f; configured daily limit %.2f%% unchanged",
                  TimeToString(TimeCurrent(),TIME_DATE|TIME_SECONDS),equity,m_dailyPct);
      return true;
     }

   bool ResetWeeklyLossLock(void)
     {
      if(!m_ready || !m_on || m_halted)
         return false;
      double equity=AccountInfoDouble(ACCOUNT_EQUITY);
      if(equity<=0.0)
         return false;
      m_weekStart=WeekOf(TimeCurrent());
      m_weekStartEquity=equity;
      m_weekRealised=0.0;
      m_weekHalted=false;
      Persist();
      PrintFormat("[SMC-GUARD][MANUAL RESET] weekly lock reset at %s; equity baseline %.2f; configured weekly limit %.2f%% unchanged",
                  TimeToString(TimeCurrent(),TIME_DATE|TIME_SECONDS),equity,m_weeklyPct);
      return true;
     }

   bool ClearHalt(void)
     {
      if(!m_ready || !m_on || !m_halted)
         return false;
      double equity=AccountInfoDouble(ACCOUNT_EQUITY);
      if(equity<=0.0)
         return false;
      m_halted=false;
      m_flatten=false;
      m_peakEquity=equity;
      PrintFormat("[SMC-GUARD][MANUAL RESET] high-water equity halt cleared at equity %.2f; peak reset to current equity. Daily and weekly locks are unchanged.",equity);
      Persist();
      return true;
     }

   string Settings(void) const
     {
      string s="";
      if(m_dailyPct>0.0)      s+=StringFormat("daily %.1f%% ",m_dailyPct);
      if(m_weeklyPct>0.0)     s+=StringFormat("weekly %.1f%% ",m_weeklyPct);
      if(m_maxConsec>0)       s+=StringFormat("streak %d ",m_maxConsec);
      if(m_equityStopPct>0.0) s+=StringFormat("equity %.1f%% ",m_equityStopPct);
      if(m_spreadPctOfR>0.0)  s+=StringFormat("spread %.1f%%R ",m_spreadPctOfR);
      if(m_volSpikeMult>0.0)  s+=StringFormat("vol %.1fx ",m_volSpikeMult);
      if(StringLen(s)==0)
         s="no limits configured";
      return s;
     }

   string Status(void) const
     {
      if(!m_on)
         return "CAPITAL PROTECTION OFF";
      if(m_halted)
         return StringFormat("CAPITAL PROTECTION HALTED | equity stop %.1f%%",m_equityStopPct);
      return StringFormat("CAPITAL PROTECTION ON | day %.1f%% %s | week %.1f%% %s | losses %d/%d | equity %.1f%% | spread %.1f%%R | refused %d",
                          m_dailyPct,m_dayHalted ? "BLOCKED" : "ready",
                          m_weeklyPct,m_weekHalted ? "BLOCKED" : "ready",
                          m_consec,m_maxConsec,m_equityStopPct,m_spreadPctOfR,m_refused);
     }
  };

#endif // SMC_OB_GUARDS_MQH
