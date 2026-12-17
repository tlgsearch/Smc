//+------------------------------------------------------------------+
//|                                      SMC_OB_EntryFilters.mqh     |
//|  Optional, independently switchable Phase 2 entry-quality gates. |
//|  All signal tests use the closed CISD confirmation candle.       |
//+------------------------------------------------------------------+
#ifndef SMC_OB_ENTRYFILTERS_MQH
#define SMC_OB_ENTRYFILTERS_MQH

#include "SMC_Connect_Engine.mqh"
#include "SMC_OB_MarketData.mqh"

//+------------------------------------------------------------------+
//| Read closed-bar ATR and compare it with the mean of older ATRs.  |
//| rates[0] is the latest closed candle; no current/incomplete bar. |
//+------------------------------------------------------------------+
bool SMC_GetClosedATRRatio(const string symbol,const ENUM_TIMEFRAMES timeframe,
                           const int atrPeriod,const int averageBars,double &ratio)
  {
   ratio=0.0;
   if(atrPeriod<1 || averageBars<2)
      return false;

   MqlRates rates[];
   ArraySetAsSeries(rates,true);
   int needed=averageBars+atrPeriod+1;
   int copied=CopyRates(symbol,timeframe,1,needed,rates);
   if(copied<needed)
      return false;

   double current=SMC_ATR(rates,0,copied,atrPeriod);
   if(current<=0.0)
      return false;

   double sum=0.0;
   int valid=0;
   for(int i=1;i<=averageBars;i++)
     {
      double prior=SMC_ATR(rates,i,copied,atrPeriod);
      if(prior>0.0)
        {
         sum+=prior;
         valid++;
        }
     }
   if(valid<averageBars || sum<=0.0)
      return false;

   double average=sum/valid;
   if(average<=0.0)
      return false;
   ratio=current/average;
   return (ratio>0.0 && MathIsValidNumber(ratio));
  }

//+------------------------------------------------------------------+
//| Direction from the last CLOSED second-timeframe close vs EMA.   |
//| Returns 0 when history/indicator data is unavailable or neutral. |
//+------------------------------------------------------------------+
int SMC_EntrySecondTFDirection(const string symbol,const ENUM_TIMEFRAMES timeframe,
                               const int emaPeriod)
  {
   if(timeframe==PERIOD_CURRENT || emaPeriod<2)
      return 0;
   int handle=iMA(symbol,timeframe,emaPeriod,0,MODE_EMA,PRICE_CLOSE);
   if(handle==INVALID_HANDLE)
      return 0;

   double ema[];
   ArraySetAsSeries(ema,true);
   int copied=CopyBuffer(handle,0,1,1,ema);
   IndicatorRelease(handle);
   if(copied!=1 || ema[0]<=0.0)
      return 0;

   double close=iClose(symbol,timeframe,1);
   if(close<=0.0)
      return 0;
   if(close>ema[0])
      return SMC_DIR_BULL;
   if(close<ema[0])
      return SMC_DIR_BEAR;
   return 0;
  }

//+------------------------------------------------------------------+
//| Evaluate optional filters independently. Entry distance uses   |
//| the executable ask/bid sampled at the signal decision point.    |
//+------------------------------------------------------------------+
bool SMC_EntryFiltersPass(const SOrderBlock &ob,const SConnEvent &event,
                          const SCISD &cisd,const int obPeriodSeconds,
                          const int cisdPeriodSeconds,
                          const double entryReferencePrice,
                          const bool requireSweep,
                          const bool requireStrongCISD,
                          const double minConfirmBeyondATR,
                          const int minSeriesCandles,
                          const bool requireFreshOB,
                          const int maxOBAgeBars,
                          const bool useEntryDistance,
                          const double maxEntryDistanceATR,
                          const bool useVolatilityFilter,
                          const double minATRRatio,
                          const double maxATRRatio,
                          const bool atrRatioReady,
                          const double atrRatio,
                          const bool useSecondTF,
                          const int secondTFDirection,
                          const int secondTFPeriodSeconds,
                          string &reason)
  {
   reason="passed";

   if(requireSweep && event.sweepTime<=0)
     {
      reason="liquidity sweep missing";
      return false;
     }

   if(requireStrongCISD)
     {
      //--- Diagnose each gate independently. A short but valid one-candle
      //--- CISD series is not a metadata failure; it is measured against the
      //--- explicit minimum-series input below.
      if(cisdPeriodSeconds<=0)
        {
         reason="CISD timeframe duration is invalid";
         return false;
        }
      if(cisd.id<=0)
        {
         reason=StringFormat("confirmed CISD hit not found for sequence #%I64d / CISD #%I64d",
                             event.seqId,event.cisdId);
         return false;
        }
      if(cisd.id!=event.cisdId)
        {
         reason=StringFormat("CISD identity mismatch: hit #%I64d, event #%I64d",
                             cisd.id,event.cisdId);
         return false;
        }
      if(cisd.dir!=event.dir)
        {
         reason=StringFormat("CISD direction mismatch: hit %s, event %s",
                             SMC_DirText(cisd.dir),SMC_DirText(event.dir));
         return false;
        }
      if(cisd.confirmTime!=event.time)
        {
         reason=StringFormat("CISD confirmation-time mismatch: hit %s, event %s",
                             TimeToString(cisd.confirmTime),TimeToString(event.time));
         return false;
        }
      if(minSeriesCandles<1 || cisd.seriesCount<minSeriesCandles)
        {
         reason=StringFormat("CISD series has %d candle(s); configured minimum is %d",
                             cisd.seriesCount,minSeriesCandles);
         return false;
        }
      if(ob.atr<=0.0)
        {
         reason="Order Block ATR unavailable for CISD extension normalisation";
         return false;
        }

      double extension=(double)event.dir*(cisd.confirmPrice-cisd.level)/ob.atr;
      if(extension<minConfirmBeyondATR)
        {
         reason=StringFormat("CISD close extension %.3f ATR is below %.3f ATR (series %d candle(s))",
                             extension,minConfirmBeyondATR,cisd.seriesCount);
         return false;
        }
      reason=StringFormat("passed: CISD series %d candle(s), close extension %.3f ATR",
                          cisd.seriesCount,extension);
     }

   if(requireFreshOB)
     {
      bool live=(ob.state==SMC_OB_ACTIVE || ob.state==SMC_OB_RETESTED);
      if(!live || ob.mitigatedTime>0 || ob.invalidatedTime>0 || ob.expiredTime>0)
        {
         reason="Order Block is no longer fresh and tradable";
         return false;
        }
      if(event.retestNo!=1)
        {
         reason="fresh Order Block filter accepts only the first retest";
         return false;
        }
      if(obPeriodSeconds<=0 || event.time<ob.confirmTime || maxOBAgeBars<1)
        {
         reason="Order Block age could not be validated";
         return false;
        }
      double ageBars=(double)(event.time-ob.confirmTime)/(double)obPeriodSeconds;
      if(ageBars>(double)maxOBAgeBars)
        {
         reason=StringFormat("Order Block age %.1f bars exceeds %d bars",
                             ageBars,maxOBAgeBars);
         return false;
        }
     }

   if(useEntryDistance)
     {
      if(ob.atr<=0.0 || entryReferencePrice<=0.0)
        {
         reason="Order Block ATR or executable quote is unavailable for entry-distance check";
         return false;
        }
      double distance=0.0;
      if(event.dir==SMC_DIR_BULL)
        {
         if(entryReferencePrice<ob.bottom)
           {
            reason="bullish executable quote is below the Order Block";
            return false;
           }
         distance=MathMax(0.0,entryReferencePrice-ob.top);
        }
      else if(event.dir==SMC_DIR_BEAR)
        {
         if(entryReferencePrice>ob.top)
           {
            reason="bearish executable quote is above the Order Block";
            return false;
           }
         distance=MathMax(0.0,ob.bottom-entryReferencePrice);
        }
      else
        {
         reason="invalid signal direction";
         return false;
        }
      double distanceATR=distance/ob.atr;
      if(distanceATR>maxEntryDistanceATR)
        {
         reason=StringFormat("executable quote is %.3f ATR from the Order Block; maximum is %.3f ATR",
                             distanceATR,maxEntryDistanceATR);
         return false;
        }
     }

   if(useVolatilityFilter)
     {
      if(!atrRatioReady || atrRatio<=0.0)
        {
         reason="ATR volatility ratio unavailable; entry blocked safely";
         return false;
        }
      if(atrRatio<minATRRatio || atrRatio>maxATRRatio)
        {
         reason=StringFormat("ATR volatility ratio %.3f is outside %.3f..%.3f",
                             atrRatio,minATRRatio,maxATRRatio);
         return false;
        }
     }

   if(useSecondTF)
     {
      if(secondTFPeriodSeconds<=cisdPeriodSeconds || secondTFDirection==0)
        {
         reason="second-timeframe confirmation data is unavailable or timeframe is not higher";
         return false;
        }
      if(secondTFDirection!=event.dir)
        {
         reason="second-timeframe EMA direction does not agree with the CISD";
         return false;
        }
     }

   return true;
  }

//+------------------------------------------------------------------+
//| Pure deterministic checks for each optional entry filter.       |
//+------------------------------------------------------------------+
bool SMC_RunEntryFilterSelfTests(void)
  {
   int passed=0,failed=0;
   SOrderBlock ob;
   SConnEvent event;
   SCISD cisd;
   ZeroMemory(ob);
   ZeroMemory(event);
   ZeroMemory(cisd);

   ob.id=10;
   ob.dir=SMC_DIR_BULL;
   ob.top=101.0;
   ob.bottom=99.0;
   ob.atr=2.0;
   ob.confirmTime=(datetime)1000;
   ob.state=SMC_OB_RETESTED;
   event.type=CONN_EVT_CONFIRMED;
   event.seqId=7;
   event.obId=10;
   event.cisdId=4;
   event.dir=SMC_DIR_BULL;
   event.retestNo=1;
   event.time=(datetime)1120;
   event.price=101.2;
   event.sweepTime=(datetime)1050;
   cisd.id=4;
   cisd.dir=SMC_DIR_BULL;
   cisd.confirmTime=event.time;
   cisd.confirmPrice=101.4;
   cisd.level=101.0;
   cisd.seriesCount=2;

   string why;
   bool ok;
   double entryReferencePrice=101.2;

   ok=SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                           false,false,0.10,2,false,10,
                           false,0.50,false,0.50,2.00,true,1.0,
                           false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL baseline/no filters: ",why); }

   ok=SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                           true,false,0.10,2,false,10,
                           false,0.50,false,0.50,2.00,true,1.0,
                           false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL sweep-present case: ",why); }
   event.sweepTime=0;
   ok=!SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                            true,false,0.10,2,false,10,
                            false,0.50,false,0.50,2.00,true,1.0,
                            false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL missing-sweep rejection"); }
   event.sweepTime=(datetime)1050;

   ok=SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                           false,true,0.10,2,false,10,
                           false,0.50,false,0.50,2.00,true,1.0,
                           false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL strong-CISD valid case: ",why); }
   cisd.confirmPrice=101.1;
   ok=!SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                            false,true,0.10,2,false,10,
                            false,0.50,false,0.50,2.00,true,1.0,
                            false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL weak-CISD rejection"); }
   cisd.confirmPrice=101.4;

   //--- Calibration regression: one-candle CISDs are valid records. A 0.05 ATR
   //--- threshold must pass a 0.05 ATR extension when the configured series
   //--- minimum is one; requiring two candles must report a series-length gate.
   cisd.seriesCount=1;
   cisd.confirmPrice=101.12;
   ok=SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                           false,true,0.05,1,false,10,
                           false,0.50,false,0.50,2.00,true,1.0,
                           false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL one-candle CISD at 0.05 ATR: ",why); }

   ok=!SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                            false,true,0.05,2,false,10,
                            false,0.50,false,0.50,2.00,true,1.0,
                            false,SMC_DIR_BULL,14400,why);
   if(ok && StringFind(why,"series has 1 candle")>=0) passed++;
   else { failed++; Print("[SMC-ENTRY][TEST] FAIL explicit series-length diagnostic: ",why); }

   cisd.seriesCount=2;
   cisd.confirmTime++;
   ok=!SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                            false,true,0.05,1,false,10,
                            false,0.50,false,0.50,2.00,true,1.0,
                            false,SMC_DIR_BULL,14400,why);
   if(ok && StringFind(why,"confirmation-time mismatch")>=0) passed++;
   else { failed++; Print("[SMC-ENTRY][TEST] FAIL explicit confirmation-time diagnostic: ",why); }
   cisd.confirmTime=event.time;
   cisd.confirmPrice=101.4;

   ok=SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                           false,false,0.10,2,true,10,
                           false,0.50,false,0.50,2.00,true,1.0,
                           false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL fresh-OB valid case: ",why); }
   event.retestNo=2;
   ok=!SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                            false,false,0.10,2,true,10,
                            false,0.50,false,0.50,2.00,true,1.0,
                            false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL later-retest rejection"); }
   event.retestNo=1;

   ok=SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                           false,false,0.10,2,false,10,
                           true,0.50,false,0.50,2.00,true,1.0,
                           false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL entry-distance valid case: ",why); }
   entryReferencePrice=103.0;
   ok=!SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                            false,false,0.10,2,false,10,
                            true,0.50,false,0.50,2.00,true,1.0,
                            false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL excessive-distance rejection"); }
   entryReferencePrice=101.2;

   ok=SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                           false,false,0.10,2,false,10,
                           false,0.50,true,0.50,2.00,true,1.0,
                           false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL ATR-range valid case: ",why); }
   ok=!SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                            false,false,0.10,2,false,10,
                            false,0.50,true,0.50,2.00,true,2.50,
                            false,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL ATR-spike rejection"); }

   ok=SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                           false,false,0.10,2,false,10,
                           false,0.50,false,0.50,2.00,true,1.0,
                           true,SMC_DIR_BULL,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL second-TF aligned case: ",why); }
   ok=!SMC_EntryFiltersPass(ob,event,cisd,3600,300,entryReferencePrice,
                            false,false,0.10,2,false,10,
                            false,0.50,false,0.50,2.00,true,1.0,
                            true,SMC_DIR_BEAR,14400,why);
   if(ok) passed++; else { failed++; Print("[SMC-ENTRY][TEST] FAIL second-TF disagreement rejection"); }

   PrintFormat("[SMC-ENTRY][TEST] entry filter checks %s: %d passed, %d failed",
               failed==0 ? "PASSED" : "FAILED",passed,failed);
   return failed==0;
  }

#endif // SMC_OB_ENTRYFILTERS_MQH
