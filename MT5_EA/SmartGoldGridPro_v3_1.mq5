//+------------------------------------------------------------------+
//|                                       SmartGoldGridPro_v3_1.mq5  |
//|   Hardened Grid + Partial Unwind + News + APK Bridge + Telegram  |
//+------------------------------------------------------------------+
#property version   "3.10"
#property description "Smart Gold/FX Grid EA with EMA+RSI entry, ATR spacing, Partial Unwind, DD lock, Native News Filter, Android APK Bridge & Telegram Remote"

#include <Trade\Trade.mqh>

enum ENUM_TRADE_MODE
{
   MODE_SMART_TREND = 0, // اتجاه ذكي (EMA + RSI Pullback)
   MODE_BUY_ONLY    = 1, // شراء فقط
   MODE_SELL_ONLY   = 2  // بيع فقط
};

enum ENUM_GRID_MODE
{
   GRID_ATR_DYNAMIC = 0, // شبكة ديناميكية بـ ATR
   GRID_FIXED_PRICE = 1  // مسافة سعر ثابتة (مثلاً 3.0 = 3 دولار على الذهب)
};

//--- 1. الدخول والاتجاه
input group "=== 1. الدخول والاتجاه ==="
input ENUM_TRADE_MODE InpTradeMode         = MODE_SMART_TREND;
input ENUM_TIMEFRAMES InpSignalTF          = PERIOD_M5;
input int             InpFastEMA           = 21;
input int             InpSlowEMA           = 55;
input int             InpRSIPeriod         = 14;
input double          InpRSIBuyPullback    = 46.0;
input double          InpRSISellPullback   = 54.0;
input bool            InpAllowBothSides    = false;
input ulong           InpMagicNumber       = 202612;
input int             InpSlippagePoints    = 30;
input string          InpComment           = "SmartGoldGridPro";

//--- 2. الشبكة والمضاعف
input group "=== 2. الشبكة والمضاعف (Grid) ==="
input bool            InpUseAutoLot        = false;
input double          InpStartLot          = 0.01;
input double          InpBalancePer001Lot  = 1000.0;
input int             InpInitialCluster    = 1;
input int             InpMaxLayers         = 6;
input double          InpLotMultiplier     = 1.25;
input double          InpMaxSingleLot      = 0.20;
input double          InpMaxTotalLots      = 0.50;
input ENUM_GRID_MODE  InpGridMode          = GRID_ATR_DYNAMIC;
input int             InpATRPeriod         = 14;
input double          InpATRGridMult       = 1.8;
input double          InpFixedGridPrice    = 3.0;
input double          InpMinGridPrice      = 1.5;
input int             InpMinSecBetweenAdds = 30;

//--- 3. جني الأرباح وتفكيك الصفقات
input group "=== 3. جني الأرباح والتفكيك الذكي ==="
input double          InpBasketTP_USD      = 12.0;
input double          InpBasketTP_PerLot   = 250.0;
input bool            InpEnablePartialClose= true;
input int             InpPartialStartLayer = 4;
input double          InpPartialMinProfit  = 2.0;
input int             InpCooldownSeconds   = 60;

//--- 4. الحماية وإدارة المخاطر
input group "=== 4. الحماية والأهداف ==="
input double          InpDailyTargetPct    = 2.0;
input double          InpDailyMaxLossPct   = 5.0;
input double          InpMaxFloatingDDPct  = 18.0;
input int             InpMaxSpreadPoints   = 50;
input int             InpStartHour         = 2;
input int             InpEndHour           = 22;

//--- 5. فلتر الأخبار المدمج في MT5
input group "=== 5. فلتر الأخبار (USD) ==="
input bool            InpUseNewsFilter     = true;
input string          InpNewsCurrency      = "USD";
input int             InpNewsBeforeMin     = 45;
input int             InpNewsAfterMin      = 30;

//--- 6. ربط تطبيق أندرويد (APK Bridge)
input group "=== 6. جسر تطبيق أندرويد (APK Bridge) ==="
input bool            InpUseApkBridge      = true;
input string          InpBridgeBaseUrl     = "http://127.0.0.1:8080";
input string          InpBridgeApiKey      = "CHANGE_ME_SECRET_123";
input int             InpBridgeSyncSec     = 3;

//--- 7. ريموت تليجرام (اختياري)
input group "=== 7. ريموت تليجرام (اختياري) ==="
input bool            InpUseTelegram       = false;
input string          InpTelegramToken     = "";
input string          InpTelegramChatId    = "";
input int             InpTelegramPollSec   = 5;

CTrade   trade;
int      hEmaFast = INVALID_HANDLE;
int      hEmaSlow = INVALID_HANDLE;
int      hRSI     = INVALID_HANDLE;
int      hATR     = INVALID_HANDLE;

bool     g_isPaused         = false;
bool     g_dailyTargetHit   = false;
bool     g_dailyLossHit     = false;
bool     g_ddLockHit        = false;
int      g_currentDayOfYear = -1;
double   g_dayStartBalance  = 0.0;
datetime g_lastCloseTime    = 0;
datetime g_lastAddBuyTime   = 0;
datetime g_lastAddSellTime  = 0;
datetime g_lastBarTime      = 0;
datetime g_lastNewsCheck    = 0;
bool     g_newsBlocked      = false;
string   g_newsName         = "";

long     g_lastUpdateId     = 0;
bool     g_tgOffsetSynced   = false;
int      g_tgPollCounter    = 0;
int      g_bridgeCounter    = 0;
bool     g_bridgeConnected  = false;

string   g_prefix           = "SGGP_";

struct SideStats
{
   int      count;
   double   totalLots;
   double   totalNetPL;
   double   highestPrice;
   double   lowestPrice;
   double   lastLot;
   datetime lastTime;
   ulong    bestTicket;
   double   bestPL;
   ulong    worstTicket;
   double   worstPL;

   void Reset()
   {
      count = 0; totalLots = 0.0; totalNetPL = 0.0;
      highestPrice = -1.0; lowestPrice = DBL_MAX;
      lastLot = 0.0; lastTime = 0;
      bestTicket = 0; bestPL = -DBL_MAX;
      worstTicket = 0; worstPL = DBL_MAX;
   }
};

int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpSlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);

   hEmaFast = iMA(_Symbol, InpSignalTF, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
   hEmaSlow = iMA(_Symbol, InpSignalTF, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
   hRSI     = iRSI(_Symbol, InpSignalTF, InpRSIPeriod, PRICE_CLOSE);
   hATR     = iATR(_Symbol, InpSignalTF, InpATRPeriod);

   if(hEmaFast == INVALID_HANDLE || hEmaSlow == INVALID_HANDLE ||
      hRSI == INVALID_HANDLE || hATR == INVALID_HANDLE)
      return INIT_FAILED;

   g_dayStartBalance  = AccountInfoDouble(ACCOUNT_BALANCE);
   MqlDateTime dt;
   TimeToStruct(TimeTradeServer(), dt);
   g_currentDayOfYear = dt.day_of_year;
   g_lastBarTime      = iTime(_Symbol, InpSignalTF, 0);

   CreateDashboard();
   EventSetTimer(1);

   if(InpUseTelegram && InpTelegramToken != "" && InpTelegramChatId != "")
      SendTelegramMessage("🚀 SmartGoldGridPro v3.1 يعمل الآن على " + _Symbol);

   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(hEmaFast != INVALID_HANDLE) IndicatorRelease(hEmaFast);
   if(hEmaSlow != INVALID_HANDLE) IndicatorRelease(hEmaSlow);
   if(hRSI     != INVALID_HANDLE) IndicatorRelease(hRSI);
   if(hATR     != INVALID_HANDLE) IndicatorRelease(hATR);
   ObjectsDeleteAll(0, g_prefix);
}

void OnTimer()
{
   UpdateDashboard();

   if(MQLInfoInteger(MQL_TESTER)) return;

   if(InpUseApkBridge && InpBridgeBaseUrl != "")
   {
      g_bridgeCounter++;
      if(g_bridgeCounter >= MathMax(2, InpBridgeSyncSec))
      {
         g_bridgeCounter = 0;
         SyncWithApkBridge();
      }
   }

   if(InpUseTelegram && InpTelegramToken != "" && InpTelegramChatId != "")
   {
      g_tgPollCounter++;
      if(g_tgPollCounter >= MathMax(2, InpTelegramPollSec))
      {
         g_tgPollCounter = 0;
         PollTelegramCommands();
      }
   }
}

void OnTick()
{
   CheckNewTradingDay();

   SideStats buys, sells;
   GetSideStats(POSITION_TYPE_BUY, buys);
   GetSideStats(POSITION_TYPE_SELL, sells);

   if(CheckHardProtection(buys, sells)) return;

   ManageBasketExit(POSITION_TYPE_BUY, buys);
   ManageBasketExit(POSITION_TYPE_SELL, sells);

   GetSideStats(POSITION_TYPE_BUY, buys);
   GetSideStats(POSITION_TYPE_SELL, sells);

   if(!g_isPaused && !g_ddLockHit && !g_dailyTargetHit && !g_dailyLossHit)
   {
      bool spreadOk = ((int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) <= InpMaxSpreadPoints);
      if(spreadOk)
      {
         ManageGridAdd(POSITION_TYPE_BUY, buys);
         ManageGridAdd(POSITION_TYPE_SELL, sells);
      }
   }

   if(!IsNewBar()) return;
   if(g_isPaused || g_ddLockHit || g_dailyTargetHit || g_dailyLossHit) return;
   if(!IsWithinTradingHours()) return;
   if((int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints) return;
   if(CheckNewsBlocked()) return;
   if(TimeCurrent() - g_lastCloseTime < InpCooldownSeconds) return;

   int signal = GetEntrySignal();
   if(signal == 0) return;

   if(signal == 1 && buys.count == 0 && (InpAllowBothSides || sells.count == 0))
      OpenInitialCluster(ORDER_TYPE_BUY);
   else if(signal == -1 && sells.count == 0 && (InpAllowBothSides || buys.count == 0))
      OpenInitialCluster(ORDER_TYPE_SELL);
}

void CheckNewTradingDay()
{
   MqlDateTime dt;
   TimeToStruct(TimeTradeServer(), dt);
   if(dt.day_of_year != g_currentDayOfYear)
   {
      g_currentDayOfYear = dt.day_of_year;
      g_dayStartBalance  = AccountInfoDouble(ACCOUNT_BALANCE);
      g_dailyTargetHit   = false;
      g_dailyLossHit     = false;
   }
   if(g_dayStartBalance <= 0.0)
      g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
}

double GetTodayRealizedPL()
{
   datetime dayStart = StringToTime(TimeToString(TimeTradeServer(), TIME_DATE));
   if(!HistorySelect(dayStart, TimeTradeServer() + 60)) return 0.0;
   double sum = 0.0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0) continue;
      if(HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol) continue;
      if((ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != InpMagicNumber) continue;
      sum += HistoryDealGetDouble(deal, DEAL_PROFIT)
           + HistoryDealGetDouble(deal, DEAL_SWAP)
           + HistoryDealGetDouble(deal, DEAL_COMMISSION);
   }
   return sum;
}

bool CheckHardProtection(const SideStats &buys, const SideStats &sells)
{
   double balance    = AccountInfoDouble(ACCOUNT_BALANCE);
   double floatingPL = buys.totalNetPL + sells.totalNetPL;
   double ddPct      = (balance > 0.0 && floatingPL < 0.0) ? (-floatingPL / balance * 100.0) : 0.0;

   if(InpMaxFloatingDDPct > 0.0 && ddPct >= InpMaxFloatingDDPct && !g_ddLockHit)
   {
      g_ddLockHit = true;
      g_isPaused  = true;
      CloseAllBotPositions();
      SendTelegramMessage("🚨 إغلاق طوارئ بسبب التراجع العائم (" + DoubleToString(ddPct, 2) + "%)");
      return true;
   }

   double todayTotalPL = GetTodayRealizedPL() + floatingPL;
   double todayPct     = (g_dayStartBalance > 0.0) ? (todayTotalPL / g_dayStartBalance * 100.0) : 0.0;

   if(InpDailyTargetPct > 0.0 && !g_dailyTargetHit && todayPct >= InpDailyTargetPct)
   {
      g_dailyTargetHit = true;
      CloseAllBotPositions();
      SendTelegramMessage("✅ تحقق الهدف اليومي: +" + DoubleToString(todayTotalPL, 2) + "$");
      return true;
   }

   if(InpDailyMaxLossPct > 0.0 && !g_dailyLossHit && todayPct <= -InpDailyMaxLossPct)
   {
      g_dailyLossHit = true;
      CloseAllBotPositions();
      SendTelegramMessage("🛑 تم بلوغ حد الخسارة اليومي: " + DoubleToString(todayTotalPL, 2) + "$");
      return true;
   }
   return false;
}

void ManageBasketExit(ENUM_POSITION_TYPE type, SideStats &st)
{
   if(st.count == 0) return;
   double basketTarget = InpBasketTP_USD + (st.totalLots * InpBasketTP_PerLot);
   if(st.totalNetPL >= basketTarget)
   {
      CloseSidePositions(type);
      g_lastCloseTime = TimeCurrent();
      SendTelegramMessage("💰 إغلاق سلة (" + IntegerToString(st.count) + " صفقات) على ربح: +" + DoubleToString(st.totalNetPL, 2) + "$");
      return;
   }
   if(InpEnablePartialClose && st.count >= InpPartialStartLayer &&
      st.bestTicket != 0 && st.worstTicket != 0 && st.bestTicket != st.worstTicket)
   {
      double pairNet = st.bestPL + st.worstPL;
      if(pairNet >= InpPartialMinProfit)
      {
         trade.PositionClose(st.worstTicket);
         trade.PositionClose(st.bestTicket);
         g_lastCloseTime = TimeCurrent();
      }
   }
}

void ManageGridAdd(ENUM_POSITION_TYPE type, const SideStats &st)
{
   if(st.count == 0 || st.count >= InpMaxLayers) return;
   datetime lastAdd = (type == POSITION_TYPE_BUY) ? g_lastAddBuyTime : g_lastAddSellTime;
   if(TimeCurrent() - lastAdd < InpMinSecBetweenAdds) return;

   double stepPrice = GetCurrentGridStep();
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   bool needAdd = false;
   if(type == POSITION_TYPE_BUY && ask <= (st.lowestPrice - stepPrice)) needAdd = true;
   else if(type == POSITION_TYPE_SELL && bid >= (st.highestPrice + stepPrice)) needAdd = true;
   if(!needAdd) return;

   double nextLot = NormalizeLot(st.lastLot * InpLotMultiplier);
   if(st.totalLots + nextLot > InpMaxTotalLots) return;

   ENUM_ORDER_TYPE oType = (type == POSITION_TYPE_BUY) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double price = (type == POSITION_TYPE_BUY) ? ask : bid;
   if(!CheckMarginAvailable(oType, nextLot, price)) return;

   bool ok = (type == POSITION_TYPE_BUY)
             ? trade.Buy(nextLot, _Symbol, price, 0, 0, InpComment + "_L" + IntegerToString(st.count + 1))
             : trade.Sell(nextLot, _Symbol, price, 0, 0, InpComment + "_L" + IntegerToString(st.count + 1));

   if(ok)
   {
      if(type == POSITION_TYPE_BUY) g_lastAddBuyTime = TimeCurrent();
      else                          g_lastAddSellTime = TimeCurrent();
   }
}

double GetCurrentGridStep()
{
   if(InpGridMode == GRID_ATR_DYNAMIC)
   {
      double atrBuf[1];
      if(CopyBuffer(hATR, 0, 1, 1, atrBuf) == 1 && atrBuf[0] > 0.0)
         return MathMax(InpMinGridPrice, atrBuf[0] * InpATRGridMult);
   }
   return MathMax(InpMinGridPrice, InpFixedGridPrice);
}

int GetEntrySignal()
{
   if(InpTradeMode == MODE_BUY_ONLY)  return 1;
   if(InpTradeMode == MODE_SELL_ONLY) return -1;
   double fBuf[1], sBuf[1], rBuf[1];
   if(CopyBuffer(hEmaFast, 0, 1, 1, fBuf) != 1) return 0;
   if(CopyBuffer(hEmaSlow, 0, 1, 1, sBuf) != 1) return 0;
   if(CopyBuffer(hRSI,     0, 1, 1, rBuf) != 1) return 0;
   if(fBuf[0] > sBuf[0] && rBuf[0] <= InpRSIBuyPullback) return 1;
   if(fBuf[0] < sBuf[0] && rBuf[0] >= InpRSISellPullback) return -1;
   return 0;
}

void OpenInitialCluster(ENUM_ORDER_TYPE oType)
{
   double baseLot = CalculateBaseLot();
   int cluster = MathMax(1, MathMin(InpInitialCluster, InpMaxLayers));
   if(baseLot * cluster > InpMaxTotalLots)
      cluster = (int)MathMax(1.0, MathFloor(InpMaxTotalLots / baseLot));

   for(int i = 0; i < cluster; i++)
   {
      double price = (oType == ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
      if(!CheckMarginAvailable(oType, baseLot, price)) break;
      bool ok = (oType == ORDER_TYPE_BUY)
                ? trade.Buy(baseLot, _Symbol, price, 0, 0, InpComment + "_Base")
                : trade.Sell(baseLot, _Symbol, price, 0, 0, InpComment + "_Base");
      if(ok)
      {
         if(oType == ORDER_TYPE_BUY) g_lastAddBuyTime = TimeCurrent();
         else                        g_lastAddSellTime = TimeCurrent();
      }
   }
}

double CalculateBaseLot()
{
   double lot = InpStartLot;
   if(InpUseAutoLot && InpBalancePer001Lot > 0.0)
      lot = (AccountInfoDouble(ACCOUNT_BALANCE) / InpBalancePer001Lot) * 0.01;
   return NormalizeLot(lot);
}

double NormalizeLot(double lot)
{
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = MathMin(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX), InpMaxSingleLot);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(lotStep <= 0.0) lotStep = 0.01;
   if(maxLot < minLot) maxLot = minLot;
   double norm = MathFloor((lot + 1e-12) / lotStep) * lotStep;
   if(norm < minLot) norm = minLot;
   if(norm > maxLot) norm = MathFloor((maxLot + 1e-12) / lotStep) * lotStep;
   int digits = 0;
   double s = lotStep;
   while(s < 1.0 && digits < 8) { s *= 10.0; digits++; }
   return NormalizeDouble(norm, digits);
}

bool CheckMarginAvailable(ENUM_ORDER_TYPE type, double lot, double price)
{
   double reqMargin = 0.0;
   if(!OrderCalcMargin(type, _Symbol, lot, price, reqMargin)) return false;
   return (AccountInfoDouble(ACCOUNT_MARGIN_FREE) > reqMargin * 1.25);
}

void GetSideStats(ENUM_POSITION_TYPE type, SideStats &st)
{
   st.Reset();
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double vol       = PositionGetDouble(POSITION_VOLUME);
      double netPL     = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      datetime oTime   = (datetime)PositionGetInteger(POSITION_TIME);
      st.count++;
      st.totalLots  += vol;
      st.totalNetPL += netPL;
      if(openPrice > st.highestPrice) st.highestPrice = openPrice;
      if(openPrice < st.lowestPrice)  st.lowestPrice  = openPrice;
      if(oTime >= st.lastTime)        { st.lastTime = oTime; st.lastLot = vol; }
      if(netPL > st.bestPL)  { st.bestPL  = netPL; st.bestTicket  = ticket; }
      if(netPL < st.worstPL) { st.worstPL = netPL; st.worstTicket = ticket; }
   }
}

void CloseSidePositions(ENUM_POSITION_TYPE type)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != type) continue;
      trade.PositionClose(ticket);
   }
}

void CloseAllBotPositions()
{
   CloseSidePositions(POSITION_TYPE_BUY);
   CloseSidePositions(POSITION_TYPE_SELL);
}

bool IsNewBar()
{
   datetime barTime = iTime(_Symbol, InpSignalTF, 0);
   if(barTime != g_lastBarTime) { g_lastBarTime = barTime; return true; }
   return false;
}

bool IsWithinTradingHours()
{
   MqlDateTime dt;
   TimeToStruct(TimeTradeServer(), dt);
   if(dt.day_of_week == 0 || dt.day_of_week == 6) return false;
   if(InpStartHour <= InpEndHour) return (dt.hour >= InpStartHour && dt.hour < InpEndHour);
   return (dt.hour >= InpStartHour || dt.hour < InpEndHour);
}

bool CheckNewsBlocked()
{
   if(!InpUseNewsFilter || MQLInfoInteger(MQL_TESTER)) return false;
   datetime now = TimeTradeServer();
   if(now - g_lastNewsCheck < 60) return g_newsBlocked;
   g_lastNewsCheck = now;
   g_newsBlocked   = false;
   g_newsName      = "";

   MqlCalendarValue vals[];
   int total = CalendarValueHistory(vals, now - InpNewsAfterMin * 60, now + InpNewsBeforeMin * 60, NULL, InpNewsCurrency);
   for(int i = 0; i < total; i++)
   {
      MqlCalendarEvent ev;
      if(CalendarEventById(vals[i].event_id, ev) && ev.importance == CALENDAR_IMPORTANCE_HIGH)
      {
         g_newsBlocked = true;
         g_newsName    = ev.name;
         break;
      }
   }
   return g_newsBlocked;
}

string GetBotStateCode()
{
   if(g_ddLockHit)      return "LOCKED_DD";
   if(g_dailyTargetHit) return "DONE_TARGET";
   if(g_dailyLossHit)   return "STOP_LOSS";
   if(g_isPaused)       return "PAUSED";
   return "ACTIVE";
}

string EscapeJson(const string s)
{
   string res = s;
   StringReplace(res, "\\", "\\\\");
   StringReplace(res, "\"", "\\\"");
   StringReplace(res, "\r", "");
   StringReplace(res, "\n", "\\n");
   return res;
}

string ExtractJsonString(const string &src, const string key, int startPos, int endPos)
{
   int p = StringFind(src, key, startPos);
   if(p < 0 || p >= endPos) return "";
   p += StringLen(key);
   while(p < endPos && StringGetCharacter(src, p) != '"') p++;
   if(p >= endPos) return "";
   p++;
   string out = "";
   while(p < endPos)
   {
      ushort ch = StringGetCharacter(src, p);
      if(ch == '\\' && p + 1 < endPos) { p++; out += ShortToString(StringGetCharacter(src, p)); }
      else if(ch == '"') break;
      else out += ShortToString(ch);
      p++;
   }
   return out;
}

long ExtractJsonLong(const string &src, const string key, int startPos, int endPos)
{
   int p = StringFind(src, key, startPos);
   if(p < 0 || p >= endPos) return 0;
   p += StringLen(key);
   while(p < endPos)
   {
      ushort ch = StringGetCharacter(src, p);
      if(ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' || ch == ':') p++;
      else break;
   }
   string num = "";
   if(p < endPos && StringGetCharacter(src, p) == '-') { num += "-"; p++; }
   while(p < endPos)
   {
      ushort ch = StringGetCharacter(src, p);
      if(ch >= '0' && ch <= '9') { num += ShortToString(ch); p++; }
      else break;
   }
   return (StringLen(num) > 0) ? StringToInteger(num) : 0;
}

//+------------------------------------------------------------------+
//| مزامنة فورية مع جسر تطبيق أندرويد (APK Bridge)                   |
//+------------------------------------------------------------------+
void SyncWithApkBridge()
{
   SideStats b, s;
   GetSideStats(POSITION_TYPE_BUY, b);
   GetSideStats(POSITION_TYPE_SELL, s);

   double bal   = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq    = AccountInfoDouble(ACCOUNT_EQUITY);
   double fl    = b.totalNetPL + s.totalNetPL;
   double ddPct = (bal > 0.0 && fl < 0.0) ? (-fl / bal * 100.0) : 0.0;
   double dayPL = GetTodayRealizedPL() + fl;
   int    spr   = (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);

   string json = "{"
      "\"symbol\":\"" + EscapeJson(_Symbol) + "\","
      "\"account\":" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + ","
      "\"state\":\"" + GetBotStateCode() + "\","
      "\"balance\":" + DoubleToString(bal, 2) + ","
      "\"equity\":" + DoubleToString(eq, 2) + ","
      "\"today_pl\":" + DoubleToString(dayPL, 2) + ","
      "\"floating_pl\":" + DoubleToString(fl, 2) + ","
      "\"dd_pct\":" + DoubleToString(ddPct, 2) + ","
      "\"orders\":" + IntegerToString(b.count + s.count) + ","
      "\"buy_orders\":" + IntegerToString(b.count) + ","
      "\"sell_orders\":" + IntegerToString(s.count) + ","
      "\"lots\":" + DoubleToString(b.totalLots + s.totalLots, 2) + ","
      "\"grid_step\":" + DoubleToString(GetCurrentGridStep(), _Digits) + ","
      "\"spread\":" + IntegerToString(spr) + ","
      "\"news_blocked\":" + (g_newsBlocked ? "true" : "false") + ","
      "\"news_name\":\"" + EscapeJson(g_newsName) + "\""
   "}";

   string url = InpBridgeBaseUrl + "/api/heartbeat";
   string headers = "Content-Type: application/json\r\nX-API-Key: " + InpBridgeApiKey + "\r\n";

   char postData[], result[];
   string resHeaders;
   int len = StringToCharArray(json, postData, 0, WHOLE_ARRAY, CP_UTF8);
   if(len > 0) ArrayResize(postData, len - 1);

   ResetLastError();
   int code = WebRequest("POST", url, headers, 3000, postData, result, resHeaders);
   if(code == 200)
   {
      g_bridgeConnected = true;
      string resp = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
      string cmd  = ExtractJsonString(resp, "\"command\":", 0, StringLen(resp));
      StringToLower(cmd);
      if(cmd == "pause")    { g_isPaused = true; }
      else if(cmd == "resume") { g_isPaused = false; g_ddLockHit = false; }
      else if(cmd == "closeall") { CloseAllBotPositions(); g_isPaused = true; }
   }
   else
   {
      g_bridgeConnected = false;
   }
}

void SendTelegramMessage(const string text)
{
   if(!InpUseTelegram || MQLInfoInteger(MQL_TESTER)) return;
   if(InpTelegramToken == "" || InpTelegramChatId == "") return;
   string url  = "https://api.telegram.org/bot" + InpTelegramToken + "/sendMessage";
   string body = "{\"chat_id\":\"" + InpTelegramChatId + "\",\"text\":\"" + EscapeJson(text) + "\"}";
   char postData[], result[];
   string resHeaders;
   int len = StringToCharArray(body, postData, 0, WHOLE_ARRAY, CP_UTF8);
   if(len > 0) ArrayResize(postData, len - 1);
   WebRequest("POST", url, "Content-Type: application/json\r\n", 4000, postData, result, resHeaders);
}

void PollTelegramCommands()
{
   string url = "https://api.telegram.org/bot" + InpTelegramToken + "/getUpdates?timeout=0";
   if(g_lastUpdateId > 0) url += "&offset=" + IntegerToString(g_lastUpdateId);
   char emptyData[], result[];
   string resHeaders;
   ArrayResize(emptyData, 0);
   if(WebRequest("GET", url, "", 4000, emptyData, result, resHeaders) != 200) return;

   string json = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
   int pos = 0;
   while(true)
   {
      int cur = StringFind(json, "\"update_id\":", pos);
      if(cur < 0) break;
      int next = StringFind(json, "\"update_id\":", cur + 12);
      int chunkEnd = (next > 0) ? next : StringLen(json);
      long uid = ExtractJsonLong(json, "\"update_id\":", cur, chunkEnd);
      if(uid >= g_lastUpdateId) g_lastUpdateId = uid + 1;

      if(g_tgOffsetSynced)
      {
         int chatPos = StringFind(json, "\"chat\":{", cur);
         if(chatPos >= 0 && chatPos < chunkEnd)
         {
            long chatId = ExtractJsonLong(json, "\"id\":", chatPos, chunkEnd);
            if(IntegerToString(chatId) == InpTelegramChatId)
            {
               string cmd = ExtractJsonString(json, "\"text\":", cur, chunkEnd);
               StringTrimLeft(cmd); StringTrimRight(cmd); StringToLower(cmd);
               if(cmd == "/pause") { g_isPaused = true; SendTelegramMessage("⏸ تم الإيقاف المؤقت."); }
               else if(cmd == "/resume") { g_isPaused = false; g_ddLockHit = false; SendTelegramMessage("▶️ تم استئناف البوت."); }
               else if(cmd == "/closeall") { CloseAllBotPositions(); g_isPaused = true; SendTelegramMessage("🛑 تم إغلاق كل الصفقات وإيقاف البوت."); }
               else if(cmd == "/status")
               {
                  SideStats b, s; GetSideStats(POSITION_TYPE_BUY, b); GetSideStats(POSITION_TYPE_SELL, s);
                  SendTelegramMessage("📊 " + _Symbol + " | الحالة: " + GetBotStateCode() +
                                      "\nالرصيد: $" + DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE), 2) +
                                      " | العائم: $" + DoubleToString(b.totalNetPL + s.totalNetPL, 2) +
                                      "\nالصفقات: " + IntegerToString(b.count + s.count));
               }
            }
         }
      }
      pos = chunkEnd;
   }
   g_tgOffsetSynced = true;
}

void CreateLabel(string name, int x, int y, string txt, color clr, int fontSize = 9)
{
   string obj = g_prefix + name;
   ObjectCreate(0, obj, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, obj, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, obj, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, obj, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, obj, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, obj, OBJPROP_FONTSIZE, fontSize);
   ObjectSetString(0, obj, OBJPROP_FONT, "Arial Bold");
   ObjectSetString(0, obj, OBJPROP_TEXT, txt);
}

void CreateDashboard()
{
   string bg = g_prefix + "BG";
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 12);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 24);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, 280);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, 195);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'18,22,30');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_COLOR, C'45,180,120');

   CreateLabel("TITLE", 24, 34, "SmartGoldGridPro v3.1", C'70,220,145', 10);
   CreateLabel("L1", 24, 58, "State:", clrWhite);
   CreateLabel("L2", 24, 78, "Bal / Eq:", clrLightGray);
   CreateLabel("L3", 24, 98, "Today P/L:", clrLightGray);
   CreateLabel("L4", 24, 118, "Float / DD%:", clrLightGray);
   CreateLabel("L5", 24, 138, "Orders / Lots:", clrLightGray);
   CreateLabel("L6", 24, 158, "Grid Step:", clrLightGray);
   CreateLabel("L7", 24, 178, "Spread / News:", clrLightGray);
   CreateLabel("L8", 24, 198, "APK Bridge:", clrLightGray);
   ChartRedraw(0);
}

void UpdateDashboard()
{
   SideStats b, s;
   GetSideStats(POSITION_TYPE_BUY, b);
   GetSideStats(POSITION_TYPE_SELL, s);

   double bal   = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq    = AccountInfoDouble(ACCOUNT_EQUITY);
   double fl    = b.totalNetPL + s.totalNetPL;
   double ddPct = (bal > 0.0 && fl < 0.0) ? (-fl / bal * 100.0) : 0.0;
   double dayPL = GetTodayRealizedPL() + fl;
   int    spr   = (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   string st    = GetBotStateCode();

   ObjectSetString(0, g_prefix + "L1", OBJPROP_TEXT, "State: " + st);
   ObjectSetInteger(0, g_prefix + "L1", OBJPROP_COLOR, (st == "ACTIVE") ? C'70,220,145' : C'245,166,35');
   ObjectSetString(0, g_prefix + "L2", OBJPROP_TEXT, "Bal: $" + DoubleToString(bal, 2) + " | Eq: $" + DoubleToString(eq, 2));
   ObjectSetString(0, g_prefix + "L3", OBJPROP_TEXT, "Today P/L: $" + DoubleToString(dayPL, 2));
   ObjectSetInteger(0, g_prefix + "L3", OBJPROP_COLOR, (dayPL >= 0) ? C'70,220,145' : C'255,95,95');
   ObjectSetString(0, g_prefix + "L4", OBJPROP_TEXT, "Float: $" + DoubleToString(fl, 2) + " | DD: " + DoubleToString(ddPct, 1) + "%");
   ObjectSetString(0, g_prefix + "L5", OBJPROP_TEXT, "Orders: " + IntegerToString(b.count + s.count) + " | Lots: " + DoubleToString(b.totalLots + s.totalLots, 2));
   ObjectSetString(0, g_prefix + "L6", OBJPROP_TEXT, "Grid Step: " + DoubleToString(GetCurrentGridStep(), _Digits));
   ObjectSetString(0, g_prefix + "L7", OBJPROP_TEXT, "Spread: " + IntegerToString(spr) + " | News: " + (g_newsBlocked ? "BLOCKED" : "OK"));
   ObjectSetString(0, g_prefix + "L8", OBJPROP_TEXT, "APK Bridge: " + (g_bridgeConnected ? "CONNECTED" : "OFFLINE"));
   ObjectSetInteger(0, g_prefix + "L8", OBJPROP_COLOR, g_bridgeConnected ? C'70,220,145' : C'255,95,95');
   ChartRedraw(0);
}
