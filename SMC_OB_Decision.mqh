//+------------------------------------------------------------------+
//|                                           SMC_OB_Decision.mqh    |
//|  Configurable quality gates for confirmed SMC entry candidates.  |
//|  This module is downstream of the closed-bar detection engines.  |
//+------------------------------------------------------------------+
#ifndef SMC_OB_DECISION_MQH
#define SMC_OB_DECISION_MQH

#include "SMC_OB_Confidence.mqh"

struct SSMCQualitySettings
  {
   double minConfidence;
   double minRelativeStrength;
   double minBodyPct;
   double minImpulseATR;
   double maxZoneATR;
   int    maxOBAgeBars;
   int    maxRetests;
   double minCISDBeyondATR;
   bool   requireFVG;
   double minFVGSizeATR;
   bool   rejectLateFVG;
   bool   requireSweep;
   int    maxSweepAgeBars;
  };

struct SSMCQualityDecision
  {
   bool   accepted;
   string reasons;
   double ageBars;
   double fvgSizeATR;
   double zoneATR;
   double cisdBeyondATR;
  };

void SMC_AddQualityReason(string &reasons,const string reason)
  {
   if(reasons!="")
      reasons+="; ";
   reasons+=reason;
  }

bool SMC_EvaluateEntryQuality(const SOrderBlock &ob,const SSMCConfidence &c,
                              const int dir,const double cisdLevel,const double confirmPrice,
                              const datetime sweepTime,const SSMCQualitySettings &s,
                              SSMCQualityDecision &d)
  {
   ZeroMemory(d);
   d.accepted=true;
   d.ageBars=c.ageBars;
   d.zoneATR=(ob.atr>0.0) ? (ob.top-ob.bottom)/ob.atr : 0.0;
   d.fvgSizeATR=(ob.hasFVG && ob.atr>0.0 && ob.fvgTop>ob.fvgBottom)
                ? (ob.fvgTop-ob.fvgBottom)/ob.atr : 0.0;
   d.cisdBeyondATR=c.confirmBeyondATR;

   if(ob.top<=ob.bottom || ob.atr<=0.0)
      SMC_AddQualityReason(d.reasons,"invalid OB price zone or ATR");
   if(s.minConfidence>0.0 && c.total<s.minConfidence)
      SMC_AddQualityReason(d.reasons,StringFormat("confidence %.1f below minimum %.1f",c.total,s.minConfidence));
   if(s.minRelativeStrength>0.0 && ob.relStrength<s.minRelativeStrength)
      SMC_AddQualityReason(d.reasons,StringFormat("OB relative strength %.2f below %.2f",ob.relStrength,s.minRelativeStrength));
   if(s.minBodyPct>0.0 && ob.strongestBodyPct<s.minBodyPct)
      SMC_AddQualityReason(d.reasons,StringFormat("displacement body %.1f%% below %.1f%%",ob.strongestBodyPct,s.minBodyPct));

   double impulseATR=(ob.atr>0.0) ? MathAbs(ob.netMove)/ob.atr : 0.0;
   if(s.minImpulseATR>0.0 && impulseATR<s.minImpulseATR)
      SMC_AddQualityReason(d.reasons,StringFormat("displacement %.2fxATR below %.2fxATR",impulseATR,s.minImpulseATR));
   if(s.maxZoneATR>0.0 && d.zoneATR>s.maxZoneATR)
      SMC_AddQualityReason(d.reasons,StringFormat("OB height %.2fxATR exceeds %.2fxATR",d.zoneATR,s.maxZoneATR));
   if(s.maxOBAgeBars>0 && d.ageBars>s.maxOBAgeBars)
      SMC_AddQualityReason(d.reasons,StringFormat("OB age %.0f bars exceeds %d",d.ageBars,s.maxOBAgeBars));

   if(c.retestNo<1)
      SMC_AddQualityReason(d.reasons,"entry has no confirmed OB retest");
   else if(s.maxRetests>0 && c.retestNo>s.maxRetests)
      SMC_AddQualityReason(d.reasons,StringFormat("OB retest #%d exceeds maximum %d",c.retestNo,s.maxRetests));

   bool directionalClose=(cisdLevel>0.0 && confirmPrice>0.0 &&
                          ((dir==SMC_DIR_BULL && confirmPrice>cisdLevel) ||
                           (dir==SMC_DIR_BEAR && confirmPrice<cisdLevel)));
   if(!directionalClose)
      SMC_AddQualityReason(d.reasons,"CISD confirmation did not close through its level in the trade direction");
   else if(s.minCISDBeyondATR>0.0 && d.cisdBeyondATR<s.minCISDBeyondATR)
      SMC_AddQualityReason(d.reasons,StringFormat("CISD close-through %.3fxATR below %.3fxATR",
                                                  d.cisdBeyondATR,s.minCISDBeyondATR));

   if(s.requireFVG)
     {
      if(!ob.hasFVG || d.fvgSizeATR<=0.0)
         SMC_AddQualityReason(d.reasons,"required FVG is missing or invalid");
      else if(s.minFVGSizeATR>0.0 && d.fvgSizeATR<s.minFVGSizeATR)
         SMC_AddQualityReason(d.reasons,StringFormat("FVG %.3fxATR below minimum %.3fxATR",
                                                     d.fvgSizeATR,s.minFVGSizeATR));
     }
   if(s.rejectLateFVG && ob.hasFVG && ob.fvgLate)
      SMC_AddQualityReason(d.reasons,"late-linked FVG rejected by configuration");

   if(s.requireSweep)
     {
      if(sweepTime<=0 || c.sweepAgeBars<0.0)
         SMC_AddQualityReason(d.reasons,"liquidity sweep confirmation is required but absent");
      else if(s.maxSweepAgeBars>0 && c.sweepAgeBars>s.maxSweepAgeBars)
         SMC_AddQualityReason(d.reasons,StringFormat("liquidity sweep age %.0f bars exceeds %d",
                                                     c.sweepAgeBars,s.maxSweepAgeBars));
     }

   d.accepted=(d.reasons=="");
   if(d.accepted)
      d.reasons="all configured entry-quality checks passed";
   return d.accepted;
  }

//--- Append one audit row for each live confirmed candidate, including rejections.
void SMC_QualityDecisionLog(const string file,const long obId,const int dir,
                            const datetime signalTime,const SSMCConfidence &c,
                            const SSMCQualityDecision &d)
  {
   if(file=="")
      return;
   int h=FileOpen(file,FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_COMMON,',');
   if(h==INVALID_HANDLE)
     {
      PrintFormat("[SMC-DECISION] cannot open %s (error %d)",file,GetLastError());
      return;
     }
   if(FileSize(h)==0)
      FileWrite(h,"time","symbol","ob_id","direction","decision","reason","score","score_band",
                "ob_age_bars","relative_strength","body_pct","impulse_atr","zone_atr","retest_no",
                "fvg_size_atr","cisd_beyond_atr","sweep_age_bars");
   FileSeek(h,0,SEEK_END);
   FileWrite(h,TimeToString(signalTime,TIME_DATE|TIME_SECONDS),_Symbol,obId,
             dir==SMC_DIR_BULL ? "BUY" : "SELL",d.accepted ? "ACCEPT" : "REJECT",d.reasons,
             DoubleToString(c.total,1),SMC_ConfidenceBand(c.total),DoubleToString(d.ageBars,1),
             DoubleToString(c.relStrength,3),DoubleToString(c.bodyPct,2),DoubleToString(c.impulseATR,3),
             DoubleToString(d.zoneATR,3),c.retestNo,DoubleToString(d.fvgSizeATR,3),
             DoubleToString(d.cisdBeyondATR,3),DoubleToString(c.sweepAgeBars,1));
   FileFlush(h);
   FileClose(h);
  }

//--- Pure decision-gate checks. No orders or account state are touched.
void SMC_RunQualityDecisionSelfTest(void)
  {
   int pass=0,fail=0;
   SOrderBlock ob;
   SSMCConfidence c;
   SSMCQualitySettings s;
   SSMCQualityDecision d;
   ZeroMemory(ob); ZeroMemory(c); ZeroMemory(s);
   ob.atr=1.0; ob.top=101.0; ob.bottom=100.0; ob.relStrength=2.0;
   ob.strongestBodyPct=70.0; ob.netMove=3.0; ob.barsMonitored=10;
   ob.hasFVG=true; ob.fvgTop=101.2; ob.fvgBottom=101.0;
   c.total=82.0; c.ageBars=10.0; c.retestNo=1; c.confirmBeyondATR=0.20;
   c.relStrength=ob.relStrength; c.bodyPct=ob.strongestBodyPct; c.impulseATR=3.0; c.sweepAgeBars=2.0;
   s.minConfidence=75.0; s.minRelativeStrength=1.5; s.minBodyPct=55.0;
   s.minImpulseATR=2.5; s.maxZoneATR=1.5; s.maxOBAgeBars=60; s.maxRetests=2;
   s.minCISDBeyondATR=0.05; s.minFVGSizeATR=0.05; s.maxSweepAgeBars=10;

   if(SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,s,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] valid candidate rejected: ",d.reasons); }

   SSMCConfidence t=c; t.total=50.0;
   if(!SMC_EvaluateEntryQuality(ob,t,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,s,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] low confidence accepted"); }

   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,99.9,TimeCurrent()-120,s,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] wrong-side CISD close accepted"); }

   SSMCQualitySettings tset=s; tset.maxOBAgeBars=5;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] stale OB accepted"); }

   tset=s; tset.maxRetests=1; t=c; t.retestNo=2;
   if(!SMC_EvaluateEntryQuality(ob,t,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] excess retest accepted"); }

   tset=s; tset.requireFVG=true; ob.hasFVG=false;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] missing required FVG accepted"); }
   ob.hasFVG=true;

   tset=s; tset.requireSweep=true;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,0,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] missing required sweep accepted"); }

   tset=s; tset.minRelativeStrength=2.5;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] weak OB relative strength accepted"); }

   tset=s; tset.minBodyPct=75.0;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] weak displacement body accepted"); }

   tset=s; tset.minImpulseATR=3.5;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] weak net displacement accepted"); }

   tset=s; tset.maxZoneATR=0.5;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] oversized OB zone accepted"); }

   tset=s; tset.minCISDBeyondATR=0.3;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] weak CISD close-through accepted"); }

   tset=s; tset.requireFVG=true; tset.minFVGSizeATR=0.3;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] undersized required FVG accepted"); }

   tset=s; tset.rejectLateFVG=true; ob.fvgLate=true;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] late-linked FVG accepted when prohibited"); }
   ob.fvgLate=false;

   tset=s; tset.requireSweep=true; tset.maxSweepAgeBars=1;
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BULL,100.0,100.2,TimeCurrent()-120,tset,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] stale liquidity sweep accepted"); }

   ob.dir=SMC_DIR_BEAR;
   if(SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BEAR,100.0,99.8,TimeCurrent()-120,s,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] valid bearish CISD confirmation rejected: ",d.reasons); }
   if(!SMC_EvaluateEntryQuality(ob,c,SMC_DIR_BEAR,100.0,100.2,TimeCurrent()-120,s,d)) pass++;
   else { fail++; Print("[SMC-DECISION][TEST] wrong-side bearish CISD close accepted"); }

   PrintFormat("[SMC-DECISION][TEST] %s: %d passed, %d failed",("[SMC-DECISION][TEST] %s: %d passed, %d failed",
               fail==0 ? "ALL PASSED" : "FAILURES",pass,fail);
  }

#endif // SMC_OB_DECISION_MQH
