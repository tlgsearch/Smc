//+------------------------------------------------------------------+
//| SMC_Phase6_Ledger.mqh                                            |
//| Phase 6 diagnostic exporter for the frozen original EA.          |
//| Does not place, modify or close trades.                          |
//+------------------------------------------------------------------+
#ifndef SMC_PHASE6_LEDGER_MQH
#define SMC_PHASE6_LEDGER_MQH

struct SSMCPhase6Position
  {
   long              positionId;
   string            symbol;
   int               direction;       // +1 BUY, -1 SELL
   datetime          openTime;
   datetime          closeTime;
   double            entryVolume;
   double            entryValue;
   double            exitVolume;
   double            exitValue;
   double            initialStop;
   double            grossProfit;
   double            commission;
   double            swap;
   double            fees;
  };

int SMC_Phase6FindPosition(SSMCPhase6Position &items[],const long positionId)
  {
   for(int i=0; i<ArraySize(items); i++)
      if(items[i].positionId==positionId)
         return i;
   return -1;
  }

// Call once from the baseline EA's OnDeinit after the tester run.
// The output uses the same header as the Phase 6 improved-EA ledger.
bool SMC_Phase6ExportTradeLedger(const string fileName,const long magic,
                                 const ENUM_TIMEFRAMES obTF)
  {
   if(StringLen(fileName)==0)
     {
      Print("[PHASE6] result file name is blank; baseline export skipped");
      return false;
     }
   ResetLastError();
   if(!HistorySelect(0,TimeCurrent()))
     {
      PrintFormat("[PHASE6] HistorySelect failed (%d)",GetLastError());
      return false;
     }

   SSMCPhase6Position positions[];
   int total=HistoryDealsTotal();
   for(int i=0; i<total; i++)
     {
      ulong deal=HistoryDealGetTicket(i);
      if(deal==0 || HistoryDealGetInteger(deal,DEAL_MAGIC)!=magic)
         continue;

      ENUM_DEAL_TYPE dealType=(ENUM_DEAL_TYPE)HistoryDealGetInteger(deal,DEAL_TYPE);
      if(dealType!=DEAL_TYPE_BUY && dealType!=DEAL_TYPE_SELL)
         continue;
      long positionId=HistoryDealGetInteger(deal,DEAL_POSITION_ID);
      if(positionId<=0)
         continue;
      string symbol=HistoryDealGetString(deal,DEAL_SYMBOL);
      int index=SMC_Phase6FindPosition(positions,positionId);
      if(index<0)
        {
         index=ArraySize(positions);
         if(ArrayResize(positions,index+1)!=index+1)
           {
            Print("[PHASE6] Could not resize position ledger");
            return false;
           }
         positions[index].positionId=positionId;
         positions[index].symbol=symbol;
         positions[index].direction=0;
         positions[index].openTime=0;
         positions[index].closeTime=0;
         positions[index].entryVolume=0.0;
         positions[index].entryValue=0.0;
         positions[index].exitVolume=0.0;
         positions[index].exitValue=0.0;
         positions[index].initialStop=0.0;
         positions[index].grossProfit=0.0;
         positions[index].commission=0.0;
         positions[index].swap=0.0;
         positions[index].fees=0.0;
        }

      double volume=HistoryDealGetDouble(deal,DEAL_VOLUME);
      double price=HistoryDealGetDouble(deal,DEAL_PRICE);
      datetime dealTime=(datetime)HistoryDealGetInteger(deal,DEAL_TIME);
      ENUM_DEAL_ENTRY entry=(ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal,DEAL_ENTRY);
      positions[index].grossProfit+=HistoryDealGetDouble(deal,DEAL_PROFIT);
      positions[index].commission+=HistoryDealGetDouble(deal,DEAL_COMMISSION);
      positions[index].swap+=HistoryDealGetDouble(deal,DEAL_SWAP);
      positions[index].fees+=HistoryDealGetDouble(deal,DEAL_FEE);

      if(entry==DEAL_ENTRY_IN)
        {
         positions[index].entryVolume+=volume;
         positions[index].entryValue+=volume*price;
         positions[index].direction=(dealType==DEAL_TYPE_BUY ? 1 : -1);
         if(positions[index].openTime==0 || dealTime<positions[index].openTime)
            positions[index].openTime=dealTime;
         if(positions[index].initialStop<=0.0)
            positions[index].initialStop=HistoryDealGetDouble(deal,DEAL_SL);
        }
      else if(entry==DEAL_ENTRY_OUT || entry==DEAL_ENTRY_OUT_BY || entry==DEAL_ENTRY_INOUT)
        {
         positions[index].exitVolume+=volume;
         positions[index].exitValue+=volume*price;
         if(dealTime>positions[index].closeTime)
            positions[index].closeTime=dealTime;
        }
     }

   int handle=FileOpen(fileName,FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_COMMON,',');
   if(handle==INVALID_HANDLE)
     {
      PrintFormat("[PHASE6] Cannot create %s (error %d)",fileName,GetLastError());
      return false;
     }

   FileWrite(handle,"open_time","close_time","broker_company","broker_server",
             "account_currency","symbol","ob_timeframe","direction","entry_volume",
             "entry_price","exit_price","initial_risk_price","risk_money","gross_profit",
             "commission","swap","fees","net_profit","realised_r","ob_id","score");

   int written=0;
   int skipped=0;
   string company=AccountInfoString(ACCOUNT_COMPANY);
   string server=AccountInfoString(ACCOUNT_SERVER);
   string currency=AccountInfoString(ACCOUNT_CURRENCY);
   for(int i=0; i<ArraySize(positions); i++)
     {
      SSMCPhase6Position p=positions[i];
      // Exclude positions still open at the end of the test, including partial
      // exits. They are not closed-trade observations.
      if(p.direction==0 || p.entryVolume<=0.0 || p.closeTime<=0 ||
         MathAbs(p.exitVolume-p.entryVolume)>1e-8 || p.initialStop<=0.0)
        {
         skipped++;
         continue;
        }

      double entryPrice=p.entryValue/p.entryVolume;
      double exitPrice=(p.exitVolume>0.0 ? p.exitValue/p.exitVolume : 0.0);
      double initialRiskPrice=MathAbs(entryPrice-p.initialStop);
      ENUM_ORDER_TYPE orderType=(p.direction>0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL);
      double resultAtStop=0.0;
      ResetLastError();
      if(initialRiskPrice<=0.0 ||
         !OrderCalcProfit(orderType,p.symbol,p.entryVolume,entryPrice,p.initialStop,resultAtStop) ||
         !MathIsValidNumber(resultAtStop) || resultAtStop>=0.0)
        {
         PrintFormat("[PHASE6] Risk calculation failed for position %I64d / %s (error %d)",
                     p.positionId,p.symbol,GetLastError());
         skipped++;
         continue;
        }

      double riskMoney=-resultAtStop;
      double netProfit=p.grossProfit+p.commission+p.swap+p.fees;
      double realisedR=(riskMoney>0.0 ? netProfit/riskMoney : 0.0);
      FileWrite(handle,TimeToString(p.openTime,TIME_DATE|TIME_SECONDS),
                TimeToString(p.closeTime,TIME_DATE|TIME_SECONDS),
                company,server,currency,p.symbol,EnumToString(obTF),
                p.direction>0 ? "BUY" : "SELL",
                DoubleToString(p.entryVolume,8),DoubleToString(entryPrice,_Digits),
                DoubleToString(exitPrice,_Digits),DoubleToString(initialRiskPrice,_Digits),
                DoubleToString(riskMoney,2),DoubleToString(p.grossProfit,2),
                DoubleToString(p.commission,2),DoubleToString(p.swap,2),
                DoubleToString(p.fees,2),DoubleToString(netProfit,2),
                DoubleToString(realisedR,5),0,0.0);
      written++;
     }
   FileFlush(handle);
   FileClose(handle);
   PrintFormat("[PHASE6] Baseline trade export %s: %d closed positions written, %d skipped",
               fileName,written,skipped);
   return (written>0);
  }

#endif // SMC_PHASE6_LEDGER_MQH
