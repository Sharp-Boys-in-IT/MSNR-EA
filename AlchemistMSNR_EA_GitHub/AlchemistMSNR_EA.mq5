//+------------------------------------------------------------------+
//|                                             AlchemistMSNR_EA.mq5 |
//|                        Alchemist MSNR + Liquidity Trading System |
//|                                    Pure Price Action & Geometry  |
//+------------------------------------------------------------------+
#property copyright "Alchemist MSNR"
#property version   "1.20"
#property strict

#include <Trade\Trade.mqh>

//--- Enumerations
enum ENUM_OCL_TYPE
{
   OCL_RESISTANCE = 0, // Resistance (A-Formation)
   OCL_SUPPORT    = 1  // Support (V-Formation)
};

enum ENUM_BIAS
{
   BIAS_NONE    = 0,
   BIAS_BULLISH = 1,
   BIAS_BEARISH = -1
};

enum ENUM_ENTRY_MODE
{
   ENTRY_LIMIT_RETEST     = 0, // Limit Order on LTF OCL Retest
   ENTRY_MARKET_ENGULFING = 1  // Market Order on CHoCH/Engulfing Close
};

#define MOBILE_LOG_LIMIT 50

//--- Structures
struct SOpenCloseLevel
{
   double        price;
   datetime      time;
   ENUM_OCL_TYPE type;
   bool          isFlipped;   // True if SBR or RBS
   bool          isMitigated; // True if already tapped/used
   bool          isActive;
};

struct SInducementLevel
{
   double   price;
   datetime time;
   bool     isHigh;
   bool     isSwept;
   datetime sweepTime;
};

struct SSetupState
{
   bool      poiTapped;
   bool      idmSwept;
   double    sweepExtreme;
   double    activePOIPrice;
   ENUM_BIAS direction;
   datetime  tapTime;
};

struct SMobileLogEntry
{
   datetime timestamp;
   string   message;
};

//--- Input Parameters
input group "=== Timeframes ==="
input ENUM_TIMEFRAMES InpHTF          = PERIOD_H1;  // Higher Timeframe (POI & Bias)
input ENUM_TIMEFRAMES InpIDMTimeframe = PERIOD_M15; // Inducement & Sweep Timeframe
input ENUM_TIMEFRAMES InpLTF          = PERIOD_M5;  // Lower Timeframe (CHoCH/QM Trigger)

input group "=== MSNR & OCL Geometry ==="
input int  InpHTFLookback             = 120;   // HTF Lookback Bars for OCLs
input int  InpIDMLookback             = 30;    // IDM Lookback Bars
input int  InpLTFLookback             = 60;    // LTF Lookback Bars for CHoCH
input int  InpPOIBufferPoints         = 200;   // HTF POI Tap Buffer (Points, 200 = $2 on Gold)
input int  InpEqualHLTolerancePoints  = 30;    // Equal High/Low Tolerance (Points)
input int  InpMaxActivePOIs           = 16;    // Max Tracked HTF POIs
input bool InpRequireStrictBias       = false; // Only Trade With HTF Bias (False = Allow Counter-POI Bounces)
input bool InpRequireIDMSweep         = false; // Require IDM Sweep Before Entry (False = Optional)
input int  InpSetupExpiryMinutes      = 180;   // Reset Tapped POI Setup After (Minutes)

input group "=== Execution & Entry ==="
input ENUM_ENTRY_MODE InpEntryMode    = ENTRY_MARKET_ENGULFING; // Entry Execution Mode
input int             InpLimitExpiryBars = 12;                  // Limit Order Expiry (LTF Bars)
input ulong           InpMagicNumber  = 20261209;               // EA Magic Number
input int             InpSlippagePoints = 30;                   // Max Slippage (Points)
input bool            InpDebugLogs    = true;                   // Print Diagnostic Logs in Experts Tab

input group "=== Session Filter (Server Time) ==="
input bool InpUseSessionFilter        = false; // Enable Trading Session Windows (False = 24/5)
input int  InpLondonStartHour         = 7;     // London Killzone Start Hour
input int  InpLondonEndHour           = 11;    // London Killzone End Hour
input int  InpNYStartHour             = 13;    // New York Killzone Start Hour
input int  InpNYEndHour               = 18;    // New York Killzone End Hour

input group "=== Risk & Trade Management ==="
input double InpRiskPercent           = 1.0;  // Risk Per Trade (% of Balance)
input int    InpSLBufferPoints        = 100;  // SL Buffer Beyond Sweep Wick (Points)
input double InpMinRR                 = 3.0;  // Minimum Risk-to-Reward Ratio
input bool   InpUseBreakeven          = true; // Enable Break-Even
input double InpBERatio               = 1.5;  // Break-Even Trigger (RR)
input int    InpBEBufferPoints        = 10;   // Break-Even Lock Buffer (Points)
input bool   InpUsePartialClose       = true; // Enable Partial Close
input double InpPartialRatio          = 2.0;  // Partial Close Trigger (RR)
input double InpPartialPercent        = 50.0; // Partial Close Volume (%)
input double InpMaxDailyDrawdownPct   = 10.0; // Max Daily Drawdown (% Halt)
input int    InpMaxSpreadPoints       = 80;   // Max Allowed Spread (Points)

input group "=== Speed Scalp Mode ==="
input bool            InpEnableSpeedScalp       = false;      // Enable high-frequency scalp entries
input ulong           InpScalpMagicNumber       = 20261210;   // Separate magic number for scalp trades
input int             InpScalpMaxOrders         = 4;          // Maximum concurrent scalp positions
input double          InpScalpLotSize           = 0.09;       // Fixed scalp volume per entry
input double          InpScalpTargetMoney       = 5.0;        // Per-position profit target (account currency)
input double          InpScalpStopLossMoney     = 10.0;       // Per-position stop loss (account currency)
input double          InpScalpBasketProfitTarget = 10.0;      // Close scalp basket when cumulative profit reaches this amount
input double          InpScalpMaxBasketLoss     = 35.0;       // Close scalp basket at this floating loss
input int             InpScalpCooldownSec       = 2;          // Minimum time between scale-in entries
input int             InpStraddleOffsetPoints   = 50;         // Straddle breakout distance (Points)
input int             InpPyramidStepPoints      = 30;         // Profit move to scale in next order (Points)
input int             InpStraddleRefreshSec     = 0;          // Re-center unfilled straddle after (Seconds, 0=Keep Anchored)
input ENUM_TIMEFRAMES InpScalpTimeframe         = PERIOD_M1;  // Momentum candle timeframe in BOTH mode

input group "=== HFT Wave Oscillator Mode ==="
input bool   InpEnableHFTWave      = false;      // Enable HFT Wave Oscillator by default
input ulong  InpHFTMagicNumber     = 20261211;   // Separate magic number for HFT Wave trades
input int    InpHFTMaxOrders       = 4;          // Max concurrent HFT Wave positions
input double InpHFTLotSize         = 0.05;       // Default HFT Wave lot size
input double InpHFTTargetMoney     = 2.0;        // Close HFT position at profit ($)
input int    InpHFTMaxHoldSec      = 30;         // Hold time (sec, closes ONLY if in profit > $0; 0=hold until target)
input int    InpHFTExecIntervalMs  = 1000;       // Execution speed (ms between entries)
input double InpHFTMaxBasketLoss   = 35.0;       // Emergency basket loss cap ($)

input group "=== Mobile Companion Bridge ==="
input bool   InpEnableMobileSync      = true;                       // Enable Mobile App Sync (Allow WebRequest URL!)
input string InpBridgeURL             = "http://127.0.0.1:8787";    // Python Bridge URL
input string InpBridgePIN             = "1234";                     // Security PIN / API Token
input int    InpSyncIntervalSec       = 3;                          // Sync Interval (Seconds)

input group "=== Visuals & Panel ==="
input bool  InpDrawVisuals            = true;          // Show MSNR Lines by Default
input int   InpMaxDrawnHTF            = 4;             // Max Nearest HTF Lines to Draw
input int   InpMaxDrawnIDM            = 3;             // Max Nearest IDM Lines to Draw
input color InpColorRes               = clrCrimson;    // Resistance / SBR Color
input color InpColorSup               = clrDodgerBlue; // Support / RBS Color
input color InpColorIDM               = clrGold;       // Inducement (IDM) Color
input bool  InpShowPanel              = true;          // Show On-Chart Dashboard Panel
input int   InpPanelX                 = 10;            // Panel X Offset (Top-Left)
input int   InpPanelY                 = 85;            // Panel Y Offset (Below One-Click)

//--- Global Variables
CTrade            g_trade;
CTrade            g_scalpTrade;
CTrade            g_hftTrade;
SOpenCloseLevel   g_htfLevels[];
SInducementLevel  g_idmLevels[];
ENUM_BIAS         g_htfBias = BIAS_NONE;
SSetupState       g_setup;

datetime          g_lastHTFBar  = 0;
datetime          g_lastIDMBar  = 0;
datetime          g_lastLTFBar  = 0;
datetime          g_lastLogTime = 0;
datetime          g_currentDay  = 0;
double            g_dayStartBalance = 0.0;
bool              g_dailyHalt = false;
bool              g_isPaused  = false;
bool              g_isRunning = true;
bool              g_scalpEnabled = false;
bool              g_hftEnabled   = false;
double            g_hftLotSize   = 0.05;
double            g_hftTargetMoney = 2.0;
int               g_hftMaxHoldSec  = 30;
int               g_hftExecIntervalMs = 1000;
ulong             g_lastHftEntryMs = 0;
int               g_hftWaveStep  = 0;
bool              g_showLines = true;
string            g_sideMode  = "BOTH"; // BOTH, BUY_ONLY, SELL_ONLY
bool              g_strictBias = false;
ulong             g_partialClosedTickets[];
ulong             g_lastScalpEntryMs = 0;
ulong             g_lastHistorySnapshotMs = 0;
SMobileLogEntry   g_mobileLogs[MOBILE_LOG_LIMIT];
int               g_mobileLogCount = 0;
int               g_mobileLogNextIndex = 0;
datetime          g_lastMobileLogTime = 0;

//--- Panel Constants
#define PANEL_PREFIX "MSNR_PNL_"
#define BTN_PAUSE    "MSNR_PNL_BTN_PAUSE"
#define BTN_LINES    "MSNR_PNL_BTN_LINES"
#define BTN_CLOSEALL "MSNR_PNL_BTN_CLOSE"
#define MOBILE_HISTORY_LIMIT 1000

//+------------------------------------------------------------------+
//| Helper: Throttled Debug Log                                      |
//+------------------------------------------------------------------+
void AppendMobileLog(string msg, bool force)
{
   if(!InpEnableMobileSync)
      return;

   datetime now = TimeCurrent();
   if(!force && g_lastMobileLogTime > 0 && (now - g_lastMobileLogTime) < 60)
      return;

   int slot = g_mobileLogNextIndex;
   g_mobileLogs[slot].timestamp = now;
   g_mobileLogs[slot].message = msg;
   g_mobileLogNextIndex = (slot + 1) % MOBILE_LOG_LIMIT;
   if(g_mobileLogCount < MOBILE_LOG_LIMIT)
      g_mobileLogCount++;
   g_lastMobileLogTime = now;
}

void LogDebug(string msg, bool force = false)
{
   AppendMobileLog(msg, force);
   if(!InpDebugLogs)
      return;
   if(force || (TimeCurrent() - g_lastLogTime) >= 60)
   {
      g_lastLogTime = TimeCurrent();
      Print("[AlchemistMSNR] ", msg);
   }
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   if(InpScalpMagicNumber == InpMagicNumber ||
      InpScalpMaxOrders < 1 ||
      InpScalpLotSize <= 0.0 ||
      InpScalpTargetMoney <= 0.0 ||
      InpScalpStopLossMoney <= 0.0 ||
      InpScalpBasketProfitTarget <= 0.0 ||
      InpScalpMaxBasketLoss <= 0.0 ||
      InpScalpCooldownSec < 1)
   {
      Print("[AlchemistMSNR] Invalid Speed Scalp inputs or duplicate magic number.");
      return(INIT_PARAMETERS_INCORRECT);
   }

   g_trade.SetExpertMagicNumber(InpMagicNumber);
   g_trade.SetDeviationInPoints(InpSlippagePoints);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_scalpTrade.SetExpertMagicNumber(InpScalpMagicNumber);
   g_scalpTrade.SetDeviationInPoints(InpSlippagePoints);
   g_scalpTrade.SetTypeFillingBySymbol(_Symbol);

   g_hftTrade.SetExpertMagicNumber(InpHFTMagicNumber);
   g_hftTrade.SetDeviationInPoints(InpSlippagePoints);
   g_hftTrade.SetTypeFillingBySymbol(_Symbol);

   g_showLines = InpDrawVisuals;
   g_strictBias = InpRequireStrictBias;
   g_scalpEnabled = InpEnableSpeedScalp;
   g_hftEnabled = InpEnableHFTWave;
   g_hftLotSize = InpHFTLotSize;
   g_hftTargetMoney = InpHFTTargetMoney;
   g_hftMaxHoldSec = InpHFTMaxHoldSec;
   g_hftExecIntervalMs = InpHFTExecIntervalMs;
   MathSrand((uint)TimeLocal());
   ResetSetupState();
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_currentDay = iTime(_Symbol, PERIOD_D1, 0);

   ScanHTFLevels();
   UpdateHTFStructure();
   ScanIDMLevels();

   if(InpShowPanel)
      CreatePanel();

   if(InpEnableMobileSync && !MQLInfoInteger(MQL_TESTER) &&
      !EventSetTimer(InpSyncIntervalSec < 1 ? 1 : InpSyncIntervalSec))
      LogDebug(StringFormat("Failed to start mobile sync timer. Error: %d", GetLastError()), true);

   if(g_showLines)
      DrawVisuals();

   UpdatePanel();
   LogDebug(StringFormat("Initialized on %s | HTF Levels: %d | IDM Levels: %d | SessionFilter: %s",
            _Symbol, ArraySize(g_htfLevels), ArraySize(g_idmLevels), InpUseSessionFilter ? "ON" : "OFF"), true);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   ObjectsDeleteAll(0, "MSNR_");
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| Timer keeps the mobile bridge responsive between market ticks    |
//+------------------------------------------------------------------+
void OnTimer()
{
   if(InpEnableMobileSync && !MQLInfoInteger(MQL_TESTER))
      SyncMobileBridge();
}

//+------------------------------------------------------------------+
//| ChartEvent handler for Dashboard Buttons                         |
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK)
      return;

   if(sparam == BTN_PAUSE)
   {
      g_isPaused = !g_isPaused;
      ObjectSetInteger(0, BTN_PAUSE, OBJPROP_STATE, false);
      UpdatePanel();
   }
   else if(sparam == BTN_LINES)
   {
      g_showLines = !g_showLines;
      ObjectSetInteger(0, BTN_LINES, OBJPROP_STATE, false);
      if(g_showLines)
         DrawVisuals();
      else
         ObjectsDeleteAll(0, "MSNR_LVL_");
      UpdatePanel();
      ChartRedraw(0);
   }
   else if(sparam == BTN_CLOSEALL)
   {
      ObjectSetInteger(0, BTN_CLOSEALL, OBJPROP_STATE, false);
      CloseAllPositionsAndOrders();
      UpdatePanel();
   }
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   // 1. Daily Drawdown Guard & Position Management
   CheckDailyDrawdown();
   ManageOpenPositions();
   ManageSpeedScalp();
   ManageHFTWave();

   // Expire stale POI tap setup
   if(g_setup.poiTapped && (TimeCurrent() - g_setup.tapTime) > InpSetupExpiryMinutes * 60)
   {
      LogDebug("Setup expired without CHoCH trigger. Resetting.", true);
      ResetSetupState();
   }

   // 2. New HTF Bar: Merge OCLs, Polarity Flips (SBR/RBS), and Bias
   datetime htfTime = iTime(_Symbol, InpHTF, 0);
   if(htfTime != g_lastHTFBar)
   {
      g_lastHTFBar = htfTime;
      ScanHTFLevels();
      UpdateHTFStructure();
      if(g_showLines)
         DrawVisuals();
   }

   // 3. New IDM Bar: Update Inducement Levels
   datetime idmTime = iTime(_Symbol, InpIDMTimeframe, 0);
   if(idmTime != g_lastIDMBar)
   {
      g_lastIDMBar = idmTime;
      ScanIDMLevels();
      if(g_showLines)
         DrawVisuals();
   }

   // 4. Check Manipulation (IDM Sweep) & POI Tap on every tick
   CheckManipulationAndTap();

   if(InpShowPanel)
      UpdatePanel();

   // 5. Guards for New Entries
   if(!g_isRunning)
      return;
   if(g_isPaused)
      return;
   if(g_dailyHalt)
   {
      LogDebug("Blocked: Daily drawdown limit reached.");
      return;
   }
   if(!IsWithinSession())
   {
      LogDebug("Blocked: Outside configured session hours.");
      return;
   }
   if(!IsSpreadAcceptable())
   {
      LogDebug(StringFormat("Blocked: Spread (%d) > MaxSpread (%d).", SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), InpMaxSpreadPoints));
      return;
   }
   if(HasActiveExposure())
      return;

   // 7. New LTF Bar: Check CHoCH / QM Trigger & Execute
   datetime ltfTime = iTime(_Symbol, InpLTF, 0);
   if(ltfTime != g_lastLTFBar)
   {
      g_lastLTFBar = ltfTime;
      bool idmCondition = InpRequireIDMSweep ? g_setup.idmSwept : true;
      if(g_setup.poiTapped && idmCondition)
      {
         CheckLTFTriggerAndExecute();
      }
   }
}

//+------------------------------------------------------------------+
//| Reset current setup state                                        |
//+------------------------------------------------------------------+
void ResetSetupState()
{
   g_setup.poiTapped      = false;
   g_setup.idmSwept       = false;
   g_setup.sweepExtreme   = 0.0;
   g_setup.activePOIPrice = 0.0;
   g_setup.direction      = BIAS_NONE;
   g_setup.tapTime        = 0;
}

//+------------------------------------------------------------------+
//| Scan HTF for Pure Open/Close A-Formations and V-Formations       |
//+------------------------------------------------------------------+
void ScanHTFLevels()
{
   int bars = MathMin(InpHTFLookback, iBars(_Symbol, InpHTF) - 3);
   if(bars < 5)
      return;

   for(int i = 1; i < bars; i++)
   {
      double openCurr  = iOpen(_Symbol, InpHTF, i);
      double closeCurr = iClose(_Symbol, InpHTF, i);
      double openPrev  = iOpen(_Symbol, InpHTF, i + 1);
      double closePrev = iClose(_Symbol, InpHTF, i + 1);

      // A-Formation (Resistance): Bullish candle followed by Bearish candle
      if(closePrev > openPrev && closeCurr < openCurr)
      {
         double oclPrice = MathMax(closePrev, openCurr);
         AddHTFLevel(oclPrice, iTime(_Symbol, InpHTF, i), OCL_RESISTANCE);
      }
      // V-Formation (Support): Bearish candle followed by Bullish candle
      else if(closePrev < openPrev && closeCurr > openCurr)
      {
         double oclPrice = MathMin(closePrev, openCurr);
         AddHTFLevel(oclPrice, iTime(_Symbol, InpHTF, i), OCL_SUPPORT);
      }
   }
}

//+------------------------------------------------------------------+
//| Add HTF Level if not duplicate (preserves existing states)       |
//+------------------------------------------------------------------+
void AddHTFLevel(double price, datetime time, ENUM_OCL_TYPE type)
{
   double tol = InpPOIBufferPoints * _Point;
   int size = ArraySize(g_htfLevels);
   for(int i = 0; i < size; i++)
   {
      if(MathAbs(g_htfLevels[i].price - price) < tol)
         return;
   }

   if(size >= InpMaxActivePOIs)
   {
      ArrayRemove(g_htfLevels, 0, 1);
      size = ArraySize(g_htfLevels);
   }

   ArrayResize(g_htfLevels, size + 1);
   g_htfLevels[size].price       = price;
   g_htfLevels[size].time        = time;
   g_htfLevels[size].type        = type;
   g_htfLevels[size].isFlipped   = false;
   g_htfLevels[size].isMitigated = false;
   g_htfLevels[size].isActive    = true;
}

//+------------------------------------------------------------------+
//| Update HTF Bias (BOS) and Polarity Flips (SBR / RBS)             |
//+------------------------------------------------------------------+
void UpdateHTFStructure()
{
   double close1 = iClose(_Symbol, InpHTF, 1);
   int size = ArraySize(g_htfLevels);

   for(int i = 0; i < size; i++)
   {
      if(!g_htfLevels[i].isActive)
         continue;

      if(g_htfLevels[i].type == OCL_SUPPORT && close1 < g_htfLevels[i].price)
      {
         g_htfBias = BIAS_BEARISH;
         g_htfLevels[i].type        = OCL_RESISTANCE;
         g_htfLevels[i].isFlipped   = true;
         g_htfLevels[i].isMitigated = false;
      }
      else if(g_htfLevels[i].type == OCL_RESISTANCE && close1 > g_htfLevels[i].price)
      {
         g_htfBias = BIAS_BULLISH;
         g_htfLevels[i].type        = OCL_SUPPORT;
         g_htfLevels[i].isFlipped   = true;
         g_htfLevels[i].isMitigated = false;
      }
   }
}

//+------------------------------------------------------------------+
//| Scan Inducement (IDM) minor swings                               |
//+------------------------------------------------------------------+
void ScanIDMLevels()
{
   ArrayResize(g_idmLevels, 0);
   int bars = MathMin(InpIDMLookback, iBars(_Symbol, InpIDMTimeframe) - 3);
   if(bars < 5)
      return;

   for(int i = 2; i < bars; i++)
   {
      double h0 = iHigh(_Symbol, InpIDMTimeframe, i);
      double h1 = iHigh(_Symbol, InpIDMTimeframe, i - 1);
      double h2 = iHigh(_Symbol, InpIDMTimeframe, i + 1);

      double l0 = iLow(_Symbol, InpIDMTimeframe, i);
      double l1 = iLow(_Symbol, InpIDMTimeframe, i - 1);
      double l2 = iLow(_Symbol, InpIDMTimeframe, i + 1);

      if(h0 > h1 && h0 > h2)
         AddIDMLevel(h0, iTime(_Symbol, InpIDMTimeframe, i), true);

      if(l0 < l1 && l0 < l2)
         AddIDMLevel(l0, iTime(_Symbol, InpIDMTimeframe, i), false);
   }
}

void AddIDMLevel(double price, datetime time, bool isHigh)
{
   int size = ArraySize(g_idmLevels);
   ArrayResize(g_idmLevels, size + 1);
   g_idmLevels[size].price     = price;
   g_idmLevels[size].time      = time;
   g_idmLevels[size].isHigh    = isHigh;
   g_idmLevels[size].isSwept   = false;
   g_idmLevels[size].sweepTime = 0;
}

//+------------------------------------------------------------------+
//| Check Liquidity Sweep (IDM) and Live HTF POI Tap (bar[0] & [1])  |
//+------------------------------------------------------------------+
void CheckManipulationAndTap()
{
   double high0  = MathMax(iHigh(_Symbol, InpLTF, 0), iHigh(_Symbol, InpLTF, 1));
   double low0   = MathMin(iLow(_Symbol, InpLTF, 0),  iLow(_Symbol, InpLTF, 1));
   double bid    = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double buffer = InpPOIBufferPoints * _Point;

   if(g_setup.poiTapped)
   {
      if(g_setup.direction == BIAS_BULLISH)
         g_setup.sweepExtreme = MathMin(g_setup.sweepExtreme, iLow(_Symbol, InpLTF, 0));
      else if(g_setup.direction == BIAS_BEARISH)
         g_setup.sweepExtreme = MathMax(g_setup.sweepExtreme, iHigh(_Symbol, InpLTF, 0));
   }

   // Check IDM Sweeps
   int idmCount = ArraySize(g_idmLevels);
   for(int i = 0; i < idmCount; i++)
   {
      if(g_idmLevels[i].isSwept)
         continue;

      if(g_idmLevels[i].isHigh && high0 > g_idmLevels[i].price)
      {
         g_idmLevels[i].isSwept   = true;
         g_idmLevels[i].sweepTime = TimeCurrent();
         g_setup.idmSwept         = true;
         g_setup.sweepExtreme     = MathMax(g_setup.sweepExtreme, high0);
      }
      else if(!g_idmLevels[i].isHigh && low0 < g_idmLevels[i].price)
      {
         g_idmLevels[i].isSwept   = true;
         g_idmLevels[i].sweepTime = TimeCurrent();
         g_setup.idmSwept         = true;
         g_setup.sweepExtreme     = (g_setup.sweepExtreme == 0.0) ? low0 : MathMin(g_setup.sweepExtreme, low0);
      }
   }

   if(g_setup.poiTapped)
      return;

   int poiCount = ArraySize(g_htfLevels);
   for(int i = 0; i < poiCount; i++)
   {
      if(!g_htfLevels[i].isActive || g_htfLevels[i].isMitigated)
         continue;

      bool allowBull = (g_sideMode != "SELL_ONLY") && (!g_strictBias || (g_htfBias == BIAS_BULLISH || g_htfBias == BIAS_NONE));
      bool allowBear = (g_sideMode != "BUY_ONLY")  && (!g_strictBias || (g_htfBias == BIAS_BEARISH || g_htfBias == BIAS_NONE));

      // Bullish POI (Support / RBS)
      if(g_htfLevels[i].type == OCL_SUPPORT && allowBull)
      {
         if(low0 <= g_htfLevels[i].price + buffer && bid >= g_htfLevels[i].price - buffer)
         {
            g_setup.poiTapped      = true;
            g_setup.activePOIPrice = g_htfLevels[i].price;
            g_setup.direction      = BIAS_BULLISH;
            g_setup.tapTime        = TimeCurrent();
            g_setup.sweepExtreme   = (g_setup.sweepExtreme == 0.0) ? low0 : MathMin(g_setup.sweepExtreme, low0);
            LogDebug(StringFormat("Bullish POI Tapped at %.2f (SweepExtreme: %.2f). Waiting M5 CHoCH...",
                     g_setup.activePOIPrice, g_setup.sweepExtreme), true);
            break;
         }
      }
      // Bearish POI (Resistance / SBR)
      else if(g_htfLevels[i].type == OCL_RESISTANCE && allowBear)
      {
         if(high0 >= g_htfLevels[i].price - buffer && bid <= g_htfLevels[i].price + buffer)
         {
            g_setup.poiTapped      = true;
            g_setup.activePOIPrice = g_htfLevels[i].price;
            g_setup.direction      = BIAS_BEARISH;
            g_setup.tapTime        = TimeCurrent();
            g_setup.sweepExtreme   = MathMax(g_setup.sweepExtreme, high0);
            LogDebug(StringFormat("Bearish POI Tapped at %.2f (SweepExtreme: %.2f). Waiting M5 CHoCH...",
                     g_setup.activePOIPrice, g_setup.sweepExtreme), true);
            break;
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Check LTF CHoCH / QM Break and Execute Trade                     |
//+------------------------------------------------------------------+
void CheckLTFTriggerAndExecute()
{
   double close1 = iClose(_Symbol, InpLTF, 1);
   double open1  = iOpen(_Symbol, InpLTF, 1);

   double recentLTFHighOCL = 0.0;
   double recentLTFLowOCL  = 0.0;

   int bars = MathMin(InpLTFLookback, iBars(_Symbol, InpLTF) - 3);
   for(int i = 2; i < bars; i++)
   {
      double oC = iOpen(_Symbol, InpLTF, i);
      double cC = iClose(_Symbol, InpLTF, i);
      double oP = iOpen(_Symbol, InpLTF, i + 1);
      double cP = iClose(_Symbol, InpLTF, i + 1);

      if(recentLTFHighOCL == 0.0 && cP > oP && cC < oC)
         recentLTFHighOCL = MathMax(cP, oC);

      if(recentLTFLowOCL == 0.0 && cP < oP && cC > oC)
         recentLTFLowOCL = MathMin(cP, oC);

      if(recentLTFHighOCL > 0.0 && recentLTFLowOCL > 0.0)
         break;
   }

   if(g_setup.direction == BIAS_BULLISH && g_sideMode != "SELL_ONLY" && recentLTFHighOCL > 0.0)
   {
      if(close1 > recentLTFHighOCL && close1 > open1)
      {
         LogDebug(StringFormat("Bullish CHoCH Confirmed! Close1(%.2f) > LTF HighOCL(%.2f). Executing BUY...", close1, recentLTFHighOCL), true);
         if(ExecuteTrade(ORDER_TYPE_BUY, recentLTFHighOCL))
            MarkPOIMitigated(g_setup.activePOIPrice);
         ResetSetupState();
      }
   }
   else if(g_setup.direction == BIAS_BEARISH && g_sideMode != "BUY_ONLY" && recentLTFLowOCL > 0.0)
   {
      if(close1 < recentLTFLowOCL && close1 < open1)
      {
         LogDebug(StringFormat("Bearish CHoCH Confirmed! Close1(%.2f) < LTF LowOCL(%.2f). Executing SELL...", close1, recentLTFLowOCL), true);
         if(ExecuteTrade(ORDER_TYPE_SELL, recentLTFLowOCL))
            MarkPOIMitigated(g_setup.activePOIPrice);
         ResetSetupState();
      }
   }
}

void MarkPOIMitigated(double price)
{
   int size = ArraySize(g_htfLevels);
   for(int i = 0; i < size; i++)
   {
      if(MathAbs(g_htfLevels[i].price - price) < _Point * 5)
      {
         g_htfLevels[i].isMitigated = true;
         break;
      }
   }
}

//+------------------------------------------------------------------+
//| Execute Market or Limit Order with Dynamic Risk & TP/SL          |
//+------------------------------------------------------------------+
bool ExecuteTrade(ENUM_ORDER_TYPE dir, double retestPrice)
{
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   double entryPrice = (InpEntryMode == ENTRY_MARKET_ENGULFING)
                       ? (dir == ORDER_TYPE_BUY ? ask : bid)
                       : NormalizeDouble(retestPrice, digits);

   double sl = 0.0;
   double spread = ask - bid;

   if(dir == ORDER_TYPE_BUY)
      sl = NormalizeDouble(g_setup.sweepExtreme - InpSLBufferPoints * _Point, digits);
   else
      sl = NormalizeDouble(g_setup.sweepExtreme + InpSLBufferPoints * _Point + spread, digits);

   double slDist = MathAbs(entryPrice - sl);
   if(slDist <= _Point * 10)
   {
      LogDebug(StringFormat("Trade skipped: SL distance too small (%.2f).", slDist), true);
      return false;
   }

   double minTP = (dir == ORDER_TYPE_BUY)
                  ? NormalizeDouble(entryPrice + slDist * InpMinRR, digits)
                  : NormalizeDouble(entryPrice - slDist * InpMinRR, digits);

   double tp = minTP;
   double opposingLevel = FindOpposingHTFLevel(dir, entryPrice);
   if(opposingLevel > 0.0)
   {
      double oppDist = MathAbs(opposingLevel - entryPrice);
      if(oppDist >= slDist * InpMinRR)
         tp = NormalizeDouble(opposingLevel, digits);
   }

   double lots = CalculateLotSize(slDist);
   if(lots <= 0.0)
   {
      LogDebug("Trade skipped: Calculated lot size is 0.", true);
      return false;
   }

   datetime expiry = TimeCurrent() + InpLimitExpiryBars * PeriodSeconds(InpLTF);
   bool ok = false;

   if(InpEntryMode == ENTRY_MARKET_ENGULFING)
   {
      if(dir == ORDER_TYPE_BUY)
         ok = g_trade.Buy(lots, _Symbol, ask, sl, tp, "MSNR_Buy");
      else
         ok = g_trade.Sell(lots, _Symbol, bid, sl, tp, "MSNR_Sell");
   }
   else
   {
      if(dir == ORDER_TYPE_BUY && entryPrice < ask)
         ok = g_trade.BuyLimit(lots, entryPrice, _Symbol, sl, tp, ORDER_TIME_SPECIFIED, expiry, "MSNR_BuyLimit");
      else if(dir == ORDER_TYPE_SELL && entryPrice > bid)
         ok = g_trade.SellLimit(lots, entryPrice, _Symbol, sl, tp, ORDER_TIME_SPECIFIED, expiry, "MSNR_SellLimit");
      else
      {
         if(dir == ORDER_TYPE_BUY)
            ok = g_trade.Buy(lots, _Symbol, ask, sl, tp, "MSNR_Buy");
         else
            ok = g_trade.Sell(lots, _Symbol, bid, sl, tp, "MSNR_Sell");
      }
   }

   if(!ok)
      LogDebug(StringFormat("Order FAILED! Retcode: %d (%s)", g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription()), true);
   else
      LogDebug(StringFormat("Order SUCCESS! Lots: %.2f | SL: %.2f | TP: %.2f", lots, sl, tp), true);

   return ok;
}

//+------------------------------------------------------------------+
//| Find Next Opposing Unmitigated HTF MSNR Level                    |
//+------------------------------------------------------------------+
double FindOpposingHTFLevel(ENUM_ORDER_TYPE dir, double entryPrice)
{
   double bestPrice = 0.0;
   double minDist   = DBL_MAX;
   int size = ArraySize(g_htfLevels);

   for(int i = 0; i < size; i++)
   {
      if(!g_htfLevels[i].isActive)
         continue;

      if(dir == ORDER_TYPE_BUY && g_htfLevels[i].type == OCL_RESISTANCE && g_htfLevels[i].price > entryPrice)
      {
         double d = g_htfLevels[i].price - entryPrice;
         if(d < minDist) { minDist = d; bestPrice = g_htfLevels[i].price; }
      }
      else if(dir == ORDER_TYPE_SELL && g_htfLevels[i].type == OCL_SUPPORT && g_htfLevels[i].price < entryPrice)
      {
         double d = entryPrice - g_htfLevels[i].price;
         if(d < minDist) { minDist = d; bestPrice = g_htfLevels[i].price; }
      }
   }
   return bestPrice;
}

//+------------------------------------------------------------------+
//| Dynamic Position Sizing Based on Account Balance Risk %          |
//+------------------------------------------------------------------+
double CalculateLotSize(double slDistance)
{
   double balance    = AccountInfoDouble(ACCOUNT_BALANCE);
   double riskAmount = balance * (InpRiskPercent / 100.0);
   double tickValue  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize   = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);

   if(tickValue <= 0.0 || tickSize <= 0.0 || slDistance <= 0.0)
      return 0.0;

   double rawLots = riskAmount / ((slDistance / tickSize) * tickValue);
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   double lots = MathFloor(rawLots / stepLot) * stepLot;
   lots = MathMax(minLot, MathMin(maxLot, lots));
   return NormalizeDouble(lots, 2);
}

//+------------------------------------------------------------------+
//| Manage Open Positions: Break-Even & Partial Close                |
//+------------------------------------------------------------------+
void ManageOpenPositions()
{
   int total = PositionsTotal();
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);

   for(int i = total - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))
         continue;

      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl        = PositionGetDouble(POSITION_SL);
      double tp        = PositionGetDouble(POSITION_TP);
      double volume    = PositionGetDouble(POSITION_VOLUME);
      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

      double currentPrice = (type == POSITION_TYPE_BUY)
                            ? SymbolInfoDouble(_Symbol, SYMBOL_BID)
                            : SymbolInfoDouble(_Symbol, SYMBOL_ASK);

      double slDist = MathAbs(openPrice - sl);
      if(slDist <= 0.0)
         continue;

      double profitDist = (type == POSITION_TYPE_BUY) ? (currentPrice - openPrice) : (openPrice - currentPrice);
      double currentRR  = profitDist / slDist;

      if(InpUseBreakeven && currentRR >= InpBERatio)
      {
         double beSL = (type == POSITION_TYPE_BUY)
                       ? NormalizeDouble(openPrice + InpBEBufferPoints * _Point, digits)
                       : NormalizeDouble(openPrice - InpBEBufferPoints * _Point, digits);

         bool needModify = (type == POSITION_TYPE_BUY && (sl < beSL || sl == 0.0)) ||
                           (type == POSITION_TYPE_SELL && (sl > beSL || sl == 0.0));
         if(needModify)
            g_trade.PositionModify(ticket, beSL, tp);
      }

      if(InpUsePartialClose && currentRR >= InpPartialRatio && !IsPartialClosed(ticket))
      {
         double stepLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
         double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
         double closeVol = MathFloor((volume * (InpPartialPercent / 100.0)) / stepLot) * stepLot;

         if(closeVol >= minLot && (volume - closeVol) >= minLot)
         {
            if(g_trade.PositionClosePartial(ticket, closeVol))
               MarkPartialClosed(ticket);
         }
      }
   }
}

int CountScalpPositions(double &floatingProfit)
{
   int count = 0;
   floatingProfit = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpScalpMagicNumber)
         continue;

      count++;
      floatingProfit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return count;
}

bool NormalizeScalpVolume(double &volume)
{
   double minVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(stepVolume <= 0.0 || volume < minVolume || volume > maxVolume)
      return false;

   volume = NormalizeDouble(MathFloor((volume + 1e-10) / stepVolume) * stepVolume, 8);
   return volume >= minVolume && volume <= maxVolume;
}

double NormalizeScalpPriceToTick(double price, bool roundUp)
{
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0)
      return 0.0;

   double tickUnits = price / tickSize;
   double roundedUnits = roundUp ? MathCeil(tickUnits - 1e-10) : MathFloor(tickUnits + 1e-10);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   return NormalizeDouble(roundedUnits * tickSize, digits);
}

bool CalculateScalpStopLoss(ENUM_ORDER_TYPE orderType, double volume, double entryPrice, double &stopLoss,
                            bool marketOrder = false)
{
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0.0 || tickValue <= 0.0 || volume <= 0.0)
      return false;

   double lossPerTick = tickValue * volume;
   long ticks = (long)MathFloor(InpScalpStopLossMoney / lossPerTick);
   if(ticks < 1)
      return false;

   double distance = ticks * tickSize;
   double minDistance = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double safetyBuffer = MathMax(_Point * 10, tickSize);
   if(distance < minDistance)
      distance = minDistance + safetyBuffer;

   double rawStop = (orderType == ORDER_TYPE_BUY)
                    ? entryPrice - distance
                    : entryPrice + distance;
   stopLoss = NormalizeScalpPriceToTick(rawStop, orderType == ORDER_TYPE_SELL);

   if(marketOrder)
   {
      MqlTick quote;
      if(!SymbolInfoTick(_Symbol, quote) || quote.bid <= 0.0 || quote.ask <= 0.0)
         return false;

      double brokerDistance = minDistance + safetyBuffer;
      if(orderType == ORDER_TYPE_BUY)
      {
         double highestValidStop = NormalizeScalpPriceToTick(quote.bid - brokerDistance, false);
         if(stopLoss > highestValidStop)
            stopLoss = highestValidStop;
      }
      else
      {
         double lowestValidStop = NormalizeScalpPriceToTick(quote.ask + brokerDistance, true);
         if(stopLoss < lowestValidStop)
            stopLoss = lowestValidStop;
      }
   }

   return stopLoss > 0.0;
}

void CloseAllScalpPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpScalpMagicNumber)
         continue;

      if(!g_scalpTrade.PositionClose(ticket))
         LogDebug(StringFormat("Failed to close scalp position %I64u: %s",
                              ticket, g_scalpTrade.ResultRetcodeDescription()), true);
   }
}

int CountScalpPendingOrders()
{
   int count = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || !OrderSelect(ticket))
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpScalpMagicNumber)
         count++;
   }
   return count;
}

void CancelScalpPendingOrders()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || !OrderSelect(ticket))
         continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == InpScalpMagicNumber)
         g_scalpTrade.OrderDelete(ticket);
   }
}

bool GetLatestScalpPositionInfo(ENUM_POSITION_TYPE &dir, double &latestOpenPrice)
{
   datetime latestTime = 0;
   bool found = false;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpScalpMagicNumber)
         continue;

      datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(!found || openTime >= latestTime)
      {
         latestTime = openTime;
         dir = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         latestOpenPrice = PositionGetDouble(POSITION_PRICE_OPEN);
         found = true;
      }
   }
   return found;
}

ulong g_lastStraddlePlaceMs = 0;

void ManageSpeedScalp()
{
   double basketProfit = 0.0;
   int openCount = CountScalpPositions(basketProfit);

   if(openCount > 0 && basketProfit >= InpScalpBasketProfitTarget)
   {
      CloseAllScalpPositions();
      CancelScalpPendingOrders();
      g_lastScalpEntryMs = GetTickCount64();
      LogDebug(StringFormat("Speed Scalp basket profit target reached: %.2f; basket closed and restraddle cycle reset.",
                            basketProfit), true);
      return;
   }

   if(openCount > 0 && basketProfit <= -InpScalpMaxBasketLoss)
   {
      CloseAllScalpPositions();
      CancelScalpPendingOrders();
      g_lastScalpEntryMs = GetTickCount64();
      LogDebug(StringFormat("Speed Scalp basket loss limit reached: %.2f", basketProfit), true);
      return;
   }

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpScalpMagicNumber)
         continue;

      double positionProfit = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(positionProfit >= InpScalpTargetMoney && !g_scalpTrade.PositionClose(ticket))
         LogDebug(StringFormat("Failed to close scalp target position %I64u: %s",
                              ticket, g_scalpTrade.ResultRetcodeDescription()), true);
   }

   openCount = CountScalpPositions(basketProfit);
   if(!g_scalpEnabled || !g_isRunning || g_isPaused || g_dailyHalt)
   {
      if(CountScalpPendingOrders() > 0)
         CancelScalpPendingOrders();
      if(!g_scalpEnabled)
         LogDebug("Speed Scalp entries blocked: scalp mode is disabled.");
      else if(!g_isRunning)
         LogDebug("Speed Scalp entries blocked: the EA is stopped.");
      else if(g_isPaused)
         LogDebug("Speed Scalp entries blocked: the EA is paused.");
      else
         LogDebug("Speed Scalp entries blocked: daily drawdown limit reached.");
      return;
   }

   // OCO: As soon as a breakout position is open, cancel any remaining straddle pending order
   if(openCount > 0 && CountScalpPendingOrders() > 0)
      CancelScalpPendingOrders();

   if(openCount >= InpScalpMaxOrders)
      return;

   if(!IsWithinSession())
   {
      LogDebug("Speed Scalp entries blocked: outside the configured trading session.");
      return;
   }
   if(!IsSpreadAcceptable())
   {
      LogDebug(StringFormat("Speed Scalp entries blocked: spread %d exceeds limit %d.",
                            SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), InpMaxSpreadPoints));
      return;
   }
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
   {
      LogDebug("Speed Scalp entries blocked: Algo Trading is disabled in the terminal.");
      return;
   }
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
   {
      LogDebug("Speed Scalp entries blocked: EA trading is not allowed.");
      return;
   }

   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
   {
      LogDebug("Speed Scalp entries require a hedging account.");
      return;
   }

   double volume = InpScalpLotSize;
   if(!NormalizeScalpVolume(volume))
   {
      LogDebug("Speed Scalp lot size is outside this symbol's volume limits.");
      return;
   }

   ulong nowMs = GetTickCount64();
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.ask <= 0.0 || tick.bid <= 0.0)
   {
      LogDebug("Speed Scalp entries blocked: no valid market quote is available.");
      return;
   }
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0)
   {
      LogDebug("Speed Scalp entries blocked: the symbol has no valid tick size.");
      return;
   }
   double ask = tick.ask;
   double bid = tick.bid;
   double minStopDist = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double minEntryDistance = MathMax(minStopDist, tickSize) + tickSize;

   // Phase 1: No open scalp positions -> Place/Maintain OCO Breakout Straddle
   if(openCount == 0)
   {
      int pending = CountScalpPendingOrders();
      if(pending > 0)
      {
         if(InpStraddleRefreshSec > 0 && g_lastStraddlePlaceMs > 0 && (nowMs - g_lastStraddlePlaceMs) >= (ulong)InpStraddleRefreshSec * 1000)
         {
            CancelScalpPendingOrders();
            pending = 0;
         }
         else
            return;
      }

      if(g_lastScalpEntryMs > 0 && nowMs - g_lastScalpEntryMs < (ulong)InpScalpCooldownSec * 1000)
         return;

      double offsetDist = MathMax(InpStraddleOffsetPoints * _Point, minEntryDistance);
      int acceptedOrders = 0;

      if(g_sideMode != "SELL_ONLY")
      {
         double buyPrice = NormalizeScalpPriceToTick(ask + offsetDist, true);
         double buySL = 0.0;
         if(buyPrice <= 0.0 || !CalculateScalpStopLoss(ORDER_TYPE_BUY, volume, buyPrice, buySL))
            LogDebug("Speed Scalp BUY stop skipped: could not calculate a valid stop loss.");
         else
         {
            double reqMargin = 0.0;
            MqlTick latestTick;
            if(!SymbolInfoTick(_Symbol, latestTick) || latestTick.ask <= 0.0 ||
               buyPrice < latestTick.ask + minEntryDistance)
               LogDebug("Speed Scalp BUY stop skipped: quote moved into the entry buffer; retrying on the next tick.");
            else if(!OrderCalcMargin(ORDER_TYPE_BUY, _Symbol, volume, buyPrice, reqMargin))
               LogDebug("Speed Scalp BUY stop skipped: unable to calculate required margin.");
            else if(reqMargin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
               LogDebug("Speed Scalp BUY stop skipped: insufficient free margin.");
            else
            {
               MqlTick sendTick;
               if(!SymbolInfoTick(_Symbol, sendTick) || sendTick.ask <= 0.0 ||
                  buyPrice < sendTick.ask + minEntryDistance)
                  LogDebug("Speed Scalp BUY stop skipped: quote moved into the entry buffer; retrying on the next tick.");
               else
               {
                  bool sent = g_scalpTrade.BuyStop(volume, buyPrice, _Symbol, buySL, 0.0,
                                                   ORDER_TIME_GTC, 0, "Alchemist Straddle Buy");
                  uint retcode = g_scalpTrade.ResultRetcode();
                  if(sent && (retcode == TRADE_RETCODE_PLACED ||
                              retcode == TRADE_RETCODE_DONE ||
                              retcode == TRADE_RETCODE_DONE_PARTIAL))
                     acceptedOrders++;
                  else
                     LogDebug(StringFormat("Speed Scalp BUY stop rejected (retcode %d, price %.8f, ask %.8f): %s",
                                           (int)retcode, buyPrice, sendTick.ask,
                                           g_scalpTrade.ResultRetcodeDescription()));
               }
            }
         }
      }

      if(g_sideMode != "BUY_ONLY")
      {
         double sellPrice = NormalizeScalpPriceToTick(bid - offsetDist, false);
         double sellSL = 0.0;
         if(sellPrice <= 0.0 || !CalculateScalpStopLoss(ORDER_TYPE_SELL, volume, sellPrice, sellSL))
            LogDebug("Speed Scalp SELL stop skipped: could not calculate a valid stop loss.");
         else
         {
            double reqMargin = 0.0;
            MqlTick latestTick;
            if(!SymbolInfoTick(_Symbol, latestTick) || latestTick.bid <= 0.0 ||
               sellPrice > latestTick.bid - minEntryDistance)
               LogDebug("Speed Scalp SELL stop skipped: quote moved into the entry buffer; retrying on the next tick.");
            else if(!OrderCalcMargin(ORDER_TYPE_SELL, _Symbol, volume, sellPrice, reqMargin))
               LogDebug("Speed Scalp SELL stop skipped: unable to calculate required margin.");
            else if(reqMargin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
               LogDebug("Speed Scalp SELL stop skipped: insufficient free margin.");
            else
            {
               MqlTick sendTick;
               if(!SymbolInfoTick(_Symbol, sendTick) || sendTick.bid <= 0.0 ||
                  sellPrice > sendTick.bid - minEntryDistance)
                  LogDebug("Speed Scalp SELL stop skipped: quote moved into the entry buffer; retrying on the next tick.");
               else
               {
                  bool sent = g_scalpTrade.SellStop(volume, sellPrice, _Symbol, sellSL, 0.0,
                                                    ORDER_TIME_GTC, 0, "Alchemist Straddle Sell");
                  uint retcode = g_scalpTrade.ResultRetcode();
                  if(sent && (retcode == TRADE_RETCODE_PLACED ||
                              retcode == TRADE_RETCODE_DONE ||
                              retcode == TRADE_RETCODE_DONE_PARTIAL))
                     acceptedOrders++;
                  else
                     LogDebug(StringFormat("Speed Scalp SELL stop rejected (retcode %d, price %.8f, bid %.8f): %s",
                                           (int)retcode, sellPrice, sendTick.bid,
                                           g_scalpTrade.ResultRetcodeDescription()));
               }
            }
         }
      }

      if(acceptedOrders > 0)
      {
         g_lastStraddlePlaceMs = nowMs;
         LogDebug(StringFormat("Straddle accepted: %d pending order(s), %.2f-point offset, %.2f lot.",
                               acceptedOrders, offsetDist / _Point, volume), true);
      }
      return;
   }

   // Phase 2: Breakout active -> Scale-in concurrently only as price moves in profit
   if(g_lastScalpEntryMs > 0 && nowMs - g_lastScalpEntryMs < (ulong)InpScalpCooldownSec * 1000)
      return;

   ENUM_POSITION_TYPE activeDir = POSITION_TYPE_BUY;
   double latestOpen = 0.0;
   if(!GetLatestScalpPositionInfo(activeDir, latestOpen))
      return;

   double stepDist = InpPyramidStepPoints * _Point;
   ENUM_ORDER_TYPE scaleType = ORDER_TYPE_BUY;
   double entryPrice = 0.0;

   if(activeDir == POSITION_TYPE_BUY)
   {
      if(ask < latestOpen + stepDist)
         return;
      scaleType = ORDER_TYPE_BUY;
      entryPrice = ask;
   }
   else
   {
      if(bid > latestOpen - stepDist)
         return;
      scaleType = ORDER_TYPE_SELL;
      entryPrice = bid;
   }

   MqlTick sendTick;
   if(!SymbolInfoTick(_Symbol, sendTick) || sendTick.bid <= 0.0 || sendTick.ask <= 0.0)
   {
      LogDebug("Speed Scalp scale-in skipped: no valid quote before order submission.");
      return;
   }
   entryPrice = scaleType == ORDER_TYPE_BUY ? sendTick.ask : sendTick.bid;
   if((scaleType == ORDER_TYPE_BUY && sendTick.ask < latestOpen + stepDist) ||
      (scaleType == ORDER_TYPE_SELL && sendTick.bid > latestOpen - stepDist))
      return;

   double stopLoss = 0.0;
   if(entryPrice <= 0.0 || !CalculateScalpStopLoss(scaleType, volume, entryPrice, stopLoss, true))
   {
      LogDebug("Speed Scalp scale-in skipped: could not calculate a valid stop loss.");
      return;
   }

   double requiredMargin = 0.0;
   if(!OrderCalcMargin(scaleType, _Symbol, volume, entryPrice, requiredMargin))
   {
      LogDebug("Speed Scalp scale-in skipped: unable to calculate required margin.");
      return;
   }
   if(requiredMargin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
   {
      LogDebug("Speed Scalp scale-in skipped: insufficient free margin.");
      return;
   }

   g_lastScalpEntryMs = nowMs;
   bool sent = scaleType == ORDER_TYPE_BUY
               ? g_scalpTrade.Buy(volume, _Symbol, 0.0, stopLoss, 0.0, "Alchemist Straddle Scale")
               : g_scalpTrade.Sell(volume, _Symbol, 0.0, stopLoss, 0.0, "Alchemist Straddle Scale");
   uint retcode = g_scalpTrade.ResultRetcode();
   if(sent && (retcode == TRADE_RETCODE_DONE ||
               retcode == TRADE_RETCODE_DONE_PARTIAL ||
               retcode == TRADE_RETCODE_PLACED))
      LogDebug(StringFormat("Straddle Scale-In #%d opened %s %.2f lot.", openCount + 1, scaleType == ORDER_TYPE_BUY ? "BUY" : "SELL", volume), true);
   else
      LogDebug(StringFormat("Speed Scalp scale-in rejected (retcode %d, SL %.8f, bid %.8f, ask %.8f): %s",
                            (int)retcode, stopLoss, sendTick.bid, sendTick.ask,
                            g_scalpTrade.ResultRetcodeDescription()), true);
}

int CountHFTPositions(double &basketProfit)
{
   int count = 0;
   basketProfit = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpHFTMagicNumber)
         continue;
      count++;
      basketProfit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return count;
}

void CloseAllHFTPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpHFTMagicNumber)
         continue;
      g_hftTrade.PositionClose(ticket);
   }
}

void ManageHFTWave()
{
   double basketProfit = 0.0;
   int openCount = CountHFTPositions(basketProfit);

   // Emergency basket cap
   if(openCount > 0 && InpHFTMaxBasketLoss > 0.0 && basketProfit <= -InpHFTMaxBasketLoss)
   {
      CloseAllHFTPositions();
      g_lastHftEntryMs = GetTickCount64();
      LogDebug(StringFormat("HFT Wave emergency basket cap reached: %.2f", basketProfit), true);
      return;
   }

   // Profit-Tap ("Blues Only") + Max Hold Timeout (only closes if profit > $0.01)
   datetime nowTime = TimeCurrent();
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpHFTMagicNumber)
         continue;

      double posProfit = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      long holdSec = (long)(nowTime - (datetime)PositionGetInteger(POSITION_TIME));
      bool hitTarget = (posProfit >= g_hftTargetMoney);
      bool hitBlueHold = (g_hftMaxHoldSec > 0 && holdSec >= g_hftMaxHoldSec && posProfit > 0.01);

      if(hitTarget || hitBlueHold)
      {
         if(g_hftTrade.PositionClose(ticket))
            LogDebug(StringFormat("HFT Wave closed #%I64u in blue (+%.2f, held %ds).", ticket, posProfit, (int)holdSec), true);
      }
   }

   openCount = CountHFTPositions(basketProfit);
   if(!g_hftEnabled || !g_isRunning || g_isPaused || g_dailyHalt || openCount >= InpHFTMaxOrders)
      return;

   if(!IsWithinSession() || !IsSpreadAcceptable() ||
      !TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
      return;

   ulong nowMs = GetTickCount64();
   int execMs = MathMax(100, g_hftExecIntervalMs);
   if(g_lastHftEntryMs > 0 && (nowMs - g_lastHftEntryMs) < (ulong)execMs)
      return;

   double volume = g_hftLotSize;
   if(!NormalizeScalpVolume(volume))
      return;

   // Wave Oscillation + Randomized Buy/Sell
   ENUM_ORDER_TYPE dir = ORDER_TYPE_BUY;
   if(g_sideMode == "BUY_ONLY")
      dir = ORDER_TYPE_BUY;
   else if(g_sideMode == "SELL_ONLY")
      dir = ORDER_TYPE_SELL;
   else
   {
      g_hftWaveStep++;
      double wave = MathSin(g_hftWaveStep * 1.15) + ((MathRand() % 2 == 0) ? 0.35 : -0.35);
      dir = (wave >= 0.0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   }

   double entryPrice = (dir == ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(entryPrice <= 0.0)
      return;

   double reqMargin = 0.0;
   if(!OrderCalcMargin(dir, _Symbol, volume, entryPrice, reqMargin) || reqMargin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
      return;

   g_lastHftEntryMs = nowMs;
   bool sent = (dir == ORDER_TYPE_BUY)
               ? g_hftTrade.Buy(volume, _Symbol, entryPrice, 0.0, 0.0, "Alchemist HFT Wave")
               : g_hftTrade.Sell(volume, _Symbol, entryPrice, 0.0, 0.0, "Alchemist HFT Wave");
   if(sent)
      LogDebug(StringFormat("HFT Wave opened %s %.2f lot (Target: +%.2f, Hold: %ds).",
                            dir == ORDER_TYPE_BUY ? "BUY" : "SELL", volume, g_hftTargetMoney, g_hftMaxHoldSec), true);
}

void CloseAllPositionsAndOrders()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket))
         if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
            g_trade.PositionClose(ticket);
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(OrderSelect(ticket))
         if(OrderGetString(ORDER_SYMBOL) == _Symbol && OrderGetInteger(ORDER_MAGIC) == InpMagicNumber)
            g_trade.OrderDelete(ticket);
   }
   CloseAllScalpPositions();
   CloseAllHFTPositions();
}

void CloseAllAccountPositions()
{
   int closeFailures = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;

      string symbol = PositionGetString(POSITION_SYMBOL);
      g_trade.SetTypeFillingBySymbol(symbol);
      if(!g_trade.PositionClose(ticket, InpSlippagePoints) ||
         (g_trade.ResultRetcode() != TRADE_RETCODE_DONE &&
          g_trade.ResultRetcode() != TRADE_RETCODE_DONE_PARTIAL))
      {
         closeFailures++;
         LogDebug(StringFormat("Failed to close account position %I64u (%s): %s",
                               ticket, symbol, g_trade.ResultRetcodeDescription()), true);
      }
   }

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || !OrderSelect(ticket))
         continue;

      long magic = OrderGetInteger(ORDER_MAGIC);
      if(magic != (long)InpMagicNumber && magic != (long)InpScalpMagicNumber)
         continue;
      if(!g_trade.OrderDelete(ticket) ||
         (g_trade.ResultRetcode() != TRADE_RETCODE_DONE &&
          g_trade.ResultRetcode() != TRADE_RETCODE_PLACED))
      {
         closeFailures++;
         LogDebug(StringFormat("Failed to cancel Alchemist pending order %I64u: %s",
                               ticket, g_trade.ResultRetcodeDescription()), true);
      }
   }

   g_trade.SetTypeFillingBySymbol(_Symbol);
   LogDebug(StringFormat("Mobile close-all completed with %d failed operations; EA entries paused.",
                         closeFailures), true);
}

bool IsPartialClosed(ulong ticket)
{
   int size = ArraySize(g_partialClosedTickets);
   for(int i = 0; i < size; i++)
      if(g_partialClosedTickets[i] == ticket)
         return true;
   return false;
}

void MarkPartialClosed(ulong ticket)
{
   int size = ArraySize(g_partialClosedTickets);
   ArrayResize(g_partialClosedTickets, size + 1);
   g_partialClosedTickets[size] = ticket;
}

void CheckDailyDrawdown()
{
   datetime today = iTime(_Symbol, PERIOD_D1, 0);
   if(today != g_currentDay)
   {
      g_currentDay      = today;
      g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      g_dailyHalt       = false;
   }

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double ddPct  = ((g_dayStartBalance - equity) / g_dayStartBalance) * 100.0;
   if(ddPct >= InpMaxDailyDrawdownPct)
      g_dailyHalt = true;
}

bool IsWithinSession()
{
   if(!InpUseSessionFilter)
      return true;

   MqlDateTime dt;
   TimeCurrent(dt);
   int h = dt.hour;

   bool inLondon = (h >= InpLondonStartHour && h < InpLondonEndHour);
   bool inNY     = (h >= InpNYStartHour && h < InpNYEndHour);
   return (inLondon || inNY);
}

bool IsSpreadAcceptable()
{
   long spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   return (spread <= InpMaxSpreadPoints);
}

bool HasActiveExposure()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket))
         if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
            return true;
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(OrderSelect(ticket))
         if(OrderGetString(ORDER_SYMBOL) == _Symbol && OrderGetInteger(ORDER_MAGIC) == InpMagicNumber)
            return true;
   }
   return false;
}

string HistoryDealKind(long dealType)
{
   if(dealType == DEAL_TYPE_BUY) return "BUY";
   if(dealType == DEAL_TYPE_SELL) return "SELL";
   if(dealType == DEAL_TYPE_BALANCE) return "BALANCE";
   if(dealType == DEAL_TYPE_CREDIT) return "CREDIT";
   if(dealType == DEAL_TYPE_CHARGE) return "CHARGE";
   if(dealType == DEAL_TYPE_CORRECTION) return "CORRECTION";
   if(dealType == DEAL_TYPE_BONUS) return "BONUS";
   if(dealType == DEAL_TYPE_COMMISSION) return "COMMISSION";
   if(dealType == DEAL_TYPE_COMMISSION_DAILY) return "COMMISSION";
   if(dealType == DEAL_TYPE_COMMISSION_MONTHLY) return "COMMISSION";
   if(dealType == DEAL_TYPE_INTEREST) return "INTEREST";
   return "OTHER";
}

string HistoryDealEntry(long dealEntry)
{
   if(dealEntry == DEAL_ENTRY_IN) return "IN";
   if(dealEntry == DEAL_ENTRY_OUT) return "OUT";
   if(dealEntry == DEAL_ENTRY_INOUT) return "INOUT";
   if(dealEntry == DEAL_ENTRY_OUT_BY) return "OUT_BY";
   return "";
}

string EscapeJsonText(string value)
{
   StringReplace(value, "\\", "\\\\");
   StringReplace(value, "\"", "\\\"");
   StringReplace(value, "\r", "\\r");
   StringReplace(value, "\n", "\\n");
   StringReplace(value, "\t", "\\t");
   return value;
}

string BuildMobileLogsJson()
{
   string logsJson = "";
   int first = (g_mobileLogNextIndex - g_mobileLogCount + MOBILE_LOG_LIMIT) % MOBILE_LOG_LIMIT;
   for(int i = 0; i < g_mobileLogCount; i++)
   {
      int slot = (first + i) % MOBILE_LOG_LIMIT;
      if(logsJson != "")
         logsJson += ",";
      logsJson += StringFormat("{\"timestamp\":%I64d,\"message\":\"%s\"}",
                               (long)g_mobileLogs[slot].timestamp,
                               EscapeJsonText(g_mobileLogs[slot].message));
   }
   return logsJson;
}

string BuildHistoryDealsJson()
{
   datetime toTime = TimeCurrent();
   if(!HistorySelect(0, toTime))
   {
      LogDebug(StringFormat("Unable to select MT5 history. Error: %d", GetLastError()), true);
      return "";
   }

   int total = HistoryDealsTotal();
   int first = total > MOBILE_HISTORY_LIMIT ? total - MOBILE_HISTORY_LIMIT : 0;
   string dealsJson = "";
   for(int i = first; i < total; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         continue;

      if(dealsJson != "")
         dealsJson += ",";

      long dealType = HistoryDealGetInteger(ticket, DEAL_TYPE);
      string symbol = HistoryDealGetString(ticket, DEAL_SYMBOL);
      StringReplace(symbol, "\\", "\\\\");
      StringReplace(symbol, "\"", "\\\"");
      string comment = EscapeJsonText(HistoryDealGetString(ticket, DEAL_COMMENT));
      dealsJson += StringFormat(
         "{\"ticket\":\"%I64u\",\"timestamp\":%I64d,\"kind\":\"%s\",\"entry\":\"%s\",\"symbol\":\"%s\",\"magic\":%I64d,\"comment\":\"%s\",\"position_id\":\"%I64d\",\"volume\":%.2f,\"price\":%.8f,\"profit\":%.2f,\"swap\":%.2f,\"commission\":%.2f,\"fee\":%.2f}",
         ticket,
         HistoryDealGetInteger(ticket, DEAL_TIME),
         HistoryDealKind(dealType),
         HistoryDealEntry(HistoryDealGetInteger(ticket, DEAL_ENTRY)),
         symbol,
         HistoryDealGetInteger(ticket, DEAL_MAGIC),
         comment,
         HistoryDealGetInteger(ticket, DEAL_POSITION_ID),
         HistoryDealGetDouble(ticket, DEAL_VOLUME),
         HistoryDealGetDouble(ticket, DEAL_PRICE),
         HistoryDealGetDouble(ticket, DEAL_PROFIT),
         HistoryDealGetDouble(ticket, DEAL_SWAP),
         HistoryDealGetDouble(ticket, DEAL_COMMISSION),
         HistoryDealGetDouble(ticket, DEAL_FEE)
      );
   }
   return dealsJson;
}

//+------------------------------------------------------------------+
//| Sync Telemetry & Remote Commands with Mobile Python Bridge       |
//+------------------------------------------------------------------+
void SyncMobileBridge()
{
   string statusText = "ACTIVE";
   if(!g_isRunning) statusText = "STOPPED";
   else if(g_isPaused) statusText = "PAUSED";
   else if(g_dailyHalt) statusText = "HALTED (DD)";
   else if(!IsWithinSession()) statusText = "OUT OF SESSION";
   else if(!IsSpreadAcceptable()) statusText = "HIGH SPREAD";

   string biasText  = (g_htfBias == BIAS_BULLISH) ? "BULLISH" : ((g_htfBias == BIAS_BEARISH) ? "BEARISH" : "NEUTRAL");
   string setupText = g_setup.poiTapped ? StringFormat("POI Tapped (%.2f)", g_setup.activePOIPrice) : "Waiting POI";

   int posCount = 0;
   double floatPL = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket))
         if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         {
            posCount++;
            floatPL += PositionGetDouble(POSITION_PROFIT);
         }
   }

   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   double margin  = AccountInfoDouble(ACCOUNT_MARGIN);
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   double marginLevel = AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   long accountLeverage = AccountInfoInteger(ACCOUNT_LEVERAGE);
   double dayPL   = equity - g_dayStartBalance;
   double ddPct   = (g_dayStartBalance > 0) ? MathMax(0.0, ((g_dayStartBalance - equity) / g_dayStartBalance) * 100.0) : 0.0;
   long spread    = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   double bid     = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask     = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   string currency = AccountInfoString(ACCOUNT_CURRENCY);
   long   accountId = AccountInfoInteger(ACCOUNT_LOGIN);
   string brokerName = AccountInfoString(ACCOUNT_COMPANY);
   StringReplace(brokerName, "\\", "\\\\");
   StringReplace(brokerName, "\"", "\\\"");
   string accountServer = AccountInfoString(ACCOUNT_SERVER);
   StringReplace(accountServer, "\\", "\\\\");
   StringReplace(accountServer, "\"", "\\\"");

   ENUM_ACCOUNT_MARGIN_MODE marginMode = (ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE);
   string accountMode = (marginMode == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING) ? "HEDGING" : "NETTING";

   ENUM_ACCOUNT_TRADE_MODE tradeMode = (ENUM_ACCOUNT_TRADE_MODE)AccountInfoInteger(ACCOUNT_TRADE_MODE);
   string accountType = (tradeMode == ACCOUNT_TRADE_MODE_REAL) ? "LIVE" : ((tradeMode == ACCOUNT_TRADE_MODE_CONTEST) ? "CONTEST" : "DEMO");

   double scalpFloatPL = 0.0;
   int scalpOpenCount = CountScalpPositions(scalpFloatPL);
   bool scalpAvailable = (marginMode == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);

   double hftFloatPL = 0.0;
   int hftOpenCount = CountHFTPositions(hftFloatPL);

   string positionsJson = "";
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;

      if(positionsJson != "")
         positionsJson += ",";

      string side = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? "BUY" : "SELL";
      long positionMagic = PositionGetInteger(POSITION_MAGIC);
      string origin = "OTHER";
      if(positionMagic == 0)
         origin = "MANUAL";
      else if((ulong)positionMagic == InpScalpMagicNumber)
         origin = "SPEED SCALP";
      else if((ulong)positionMagic == InpHFTMagicNumber)
         origin = "HFT WAVE";
      else if((ulong)positionMagic == InpMagicNumber)
         origin = "ALCHEMIST EA";

      positionsJson += StringFormat(
         "{\"ticket\":\"%I64u\",\"symbol\":\"%s\",\"side\":\"%s\",\"volume\":%.2f,\"open_price\":%.8f,\"current_price\":%.8f,\"sl\":%.8f,\"tp\":%.8f,\"profit\":%.2f,\"magic\":%I64d,\"origin\":\"%s\"}",
         ticket, PositionGetString(POSITION_SYMBOL), side,
         PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PRICE_OPEN),
         PositionGetDouble(POSITION_PRICE_CURRENT), PositionGetDouble(POSITION_SL),
         PositionGetDouble(POSITION_TP), PositionGetDouble(POSITION_PROFIT),
         positionMagic, origin
      );
   }

   int eaPendingOrders = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || !OrderSelect(ticket))
         continue;
      long magic = OrderGetInteger(ORDER_MAGIC);
      if(magic == (long)InpMagicNumber || magic == (long)InpScalpMagicNumber)
         eaPendingOrders++;
   }

   ulong historyNowMs = GetTickCount64();
   string historyDealsJson = "";
   if(g_lastHistorySnapshotMs == 0 ||
      historyNowMs - g_lastHistorySnapshotMs >= 60000)
   {
      historyDealsJson = BuildHistoryDealsJson();
      g_lastHistorySnapshotMs = historyNowMs;
   }
   string mobileLogsJson = BuildMobileLogsJson();

   string json = StringFormat(
      "{\"pin\":\"%s\",\"symbol\":\"%s\",\"status\":\"%s\",\"bias\":\"%s\",\"setup\":\"%s\",\"spread\":%d,\"max_spread\":%d,\"balance\":%.2f,\"equity\":%.2f,\"margin\":%.2f,\"free_margin\":%.2f,\"margin_level\":%.2f,\"account_leverage\":%I64d,\"currency\":\"%s\",\"account_mode\":\"%s\",\"account_type\":\"%s\",\"account_id\":\"%I64d\",\"account_server\":\"%s\",\"broker_name\":\"%s\",\"day_pnl\":%.2f,\"dd_pct\":%.2f,\"open_trades\":%d,\"float_pnl\":%.2f,\"is_paused\":%s,\"is_running\":%s,\"show_lines\":%s,\"bid\":%.2f,\"ask\":%.2f,\"side_mode\":\"%s\",\"strict_bias\":%s,\"scalp_enabled\":%s,\"scalp_available\":%s,\"scalp_open_orders\":%d,\"scalp_float_pnl\":%.2f,\"scalp_max_orders\":%d,\"scalp_lot_size\":%.2f,\"scalp_target_money\":%.2f,\"scalp_stop_loss_money\":%.2f,\"scalp_max_basket_loss\":%.2f,\"scalp_cooldown_sec\":%d,\"hft_enabled\":%s,\"hft_lot_size\":%.2f,\"hft_target_money\":%.2f,\"hft_max_hold_sec\":%d,\"hft_exec_ms\":%d,\"hft_open_orders\":%d,\"hft_max_orders\":%d,\"hft_float_pnl\":%.2f,\"ea_pending_orders\":%d,\"positions\":[%s],\"history_deals\":[%s],\"logs\":[%s]}",
      InpBridgePIN, _Symbol, statusText, biasText, setupText, spread, InpMaxSpreadPoints,
      balance, equity, margin, freeMargin, marginLevel, accountLeverage, currency,
      accountMode, accountType, accountId, accountServer, brokerName,
      dayPL, ddPct, posCount, floatPL,
      g_isPaused ? "true" : "false", g_isRunning ? "true" : "false", g_showLines ? "true" : "false",
      bid, ask, g_sideMode, g_strictBias ? "true" : "false",
      g_scalpEnabled ? "true" : "false", scalpAvailable ? "true" : "false",
      scalpOpenCount, scalpFloatPL, InpScalpMaxOrders, InpScalpLotSize, InpScalpTargetMoney,
      InpScalpStopLossMoney, InpScalpMaxBasketLoss, InpScalpCooldownSec,
      g_hftEnabled ? "true" : "false", g_hftLotSize, g_hftTargetMoney, g_hftMaxHoldSec, g_hftExecIntervalMs,
      hftOpenCount, InpHFTMaxOrders, hftFloatPL,
      eaPendingOrders, positionsJson, historyDealsJson, mobileLogsJson
   );

   char postData[];
   char resultData[];
   string resultHeaders;
   StringToCharArray(json, postData, 0, WHOLE_ARRAY, CP_UTF8);
   ArrayResize(postData, ArraySize(postData) - 1); // strip null terminator

   string headers = "Content-Type: application/json\r\n";
   ResetLastError();
   int res = WebRequest("POST", InpBridgeURL + "/api/ea/sync", headers, 5000, postData, resultData, resultHeaders);
   int requestError = GetLastError();
   if(res == 200)
   {
      string resp = CharArrayToString(resultData, 0, WHOLE_ARRAY, CP_UTF8);
      if(StringFind(resp, "\"START\"") >= 0)
      {
         g_isRunning = true;
         g_isPaused = false;
         LogDebug("EA started from Mobile Controller.", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"STOP\"") >= 0)
      {
         g_isRunning = false;
         LogDebug("EA stopped from Mobile Controller.", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"PAUSE\"") >= 0)
      {
         g_isPaused = true;
         LogDebug("EA paused from Mobile Controller.", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"RESUME\"") >= 0)
      {
         g_isPaused = false;
         LogDebug("EA resumed from Mobile Controller.", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"RESET_DD\"") >= 0)
      {
         g_dayStartBalance = AccountInfoDouble(ACCOUNT_EQUITY);
         g_dailyHalt = false;
         LogDebug(StringFormat("Daily DD baseline reset to %.2f from Mobile Controller.", g_dayStartBalance), true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"CLOSE_ALL\"") >= 0)
      {
         g_isPaused = true;
         CloseAllAccountPositions();
         UpdatePanel();
      }
      int ctPos = 0;
      while((ctPos = StringFind(resp, "\"CLOSE_TICKET:", ctPos)) >= 0)
      {
         int startIdx = ctPos + 14;
         int endIdx   = StringFind(resp, "\"", startIdx);
         if(endIdx > startIdx)
         {
            ulong tkt = (ulong)StringToInteger(StringSubstr(resp, startIdx, endIdx - startIdx));
            if(tkt > 0 && PositionSelectByTicket(tkt))
            {
               if(!g_trade.PositionClose(tkt))
                  LogDebug(StringFormat("Failed to close ticket %I64u: %s", tkt, g_trade.ResultRetcodeDescription()), true);
               else
                  LogDebug(StringFormat("Closed ticket %I64u from Mobile Controller.", tkt), true);
            }
         }
         ctPos = (endIdx > startIdx) ? endIdx : startIdx;
      }
      if(StringFind(resp, "\"SIDE_BOTH\"") >= 0)
      {
         g_sideMode = "BOTH";
         LogDebug("Mobile execution mode applied: BOTH", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"SIDE_BUY\"") >= 0)
      {
         g_sideMode = "BUY_ONLY";
         LogDebug("Mobile execution mode applied: BUY_ONLY", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"SIDE_SELL\"") >= 0)
      {
         g_sideMode = "SELL_ONLY";
         LogDebug("Mobile execution mode applied: SELL_ONLY", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"STRICT_ON\"") >= 0)
      {
         g_strictBias = true;
         LogDebug("Mobile strict bias applied: ON", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"STRICT_OFF\"") >= 0)
      {
         g_strictBias = false;
         LogDebug("Mobile strict bias applied: OFF", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"SCALP_ON\"") >= 0)
      {
         g_scalpEnabled = true;
         LogDebug("Speed Scalp enabled from Mobile Controller.", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"SCALP_OFF\"") >= 0)
      {
         g_scalpEnabled = false;
         LogDebug("Speed Scalp disabled from Mobile Controller.", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"HFT_ON\"") >= 0)
      {
         g_hftEnabled = true;
         LogDebug("HFT Wave Oscillator enabled from Mobile Controller.", true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"HFT_OFF\"") >= 0)
      {
         g_hftEnabled = false;
         LogDebug("HFT Wave Oscillator disabled from Mobile Controller.", true);
         UpdatePanel();
      }
      int hftCfgPos = StringFind(resp, "\"SET_HFT:");
      if(hftCfgPos >= 0)
      {
         int sIdx = hftCfgPos + 9;
         int eIdx = StringFind(resp, "\"", sIdx);
         if(eIdx > sIdx)
         {
            string parts[];
            if(StringSplit(StringSubstr(resp, sIdx, eIdx - sIdx), ':', parts) >= 4)
            {
               double newLot = StringToDouble(parts[0]);
               int newHold   = (int)StringToInteger(parts[1]);
               int newExec   = (int)StringToInteger(parts[2]);
               double newTgt = StringToDouble(parts[3]);
               if(newLot > 0.0) g_hftLotSize = newLot;
               if(newHold >= 0) g_hftMaxHoldSec = newHold;
               if(newExec >= 100) g_hftExecIntervalMs = newExec;
               if(newTgt > 0.0) g_hftTargetMoney = newTgt;
               LogDebug(StringFormat("HFT Wave updated: %.2f lot | Hold %ds | Speed %dms | Target +%.2f",
                                     g_hftLotSize, g_hftMaxHoldSec, g_hftExecIntervalMs, g_hftTargetMoney), true);
            }
         }
      }
      if(StringFind(resp, "\"TOGGLE_STRICT\"") >= 0)
      {
         g_strictBias = !g_strictBias;
         LogDebug(StringFormat("Mobile strict bias applied: %s", g_strictBias ? "ON" : "OFF"), true);
         UpdatePanel();
      }
      if(StringFind(resp, "\"TOGGLE_LINES\"") >= 0)
      {
         g_showLines = !g_showLines;
         if(g_showLines) DrawVisuals(); else ObjectsDeleteAll(0, "MSNR_LVL_");
         UpdatePanel();
      }
   }
   else
      LogDebug(StringFormat("Mobile bridge sync failed. WebRequest result: %d, error: %d",
                            res, requestError));
}

//+------------------------------------------------------------------+
//| Clean Chart Mode: Nearest HTF & IDM Levels + Right-Side Labels   |
//+------------------------------------------------------------------+
void DrawVisuals()
{
   ObjectsDeleteAll(0, "MSNR_LVL_");
   if(!g_showLines)
      return;

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   datetime labelTime = TimeCurrent() + PeriodSeconds(_Period) * 4;

   int htfCount = ArraySize(g_htfLevels);
   bool drawnHTF[];
   ArrayResize(drawnHTF, htfCount);
   ArrayInitialize(drawnHTF, false);

   for(int n = 0; n < MathMin(InpMaxDrawnHTF, htfCount); n++)
   {
      int bestIdx = -1;
      double bestDist = DBL_MAX;
      for(int i = 0; i < htfCount; i++)
      {
         if(drawnHTF[i] || !g_htfLevels[i].isActive || g_htfLevels[i].isMitigated)
            continue;
         double d = MathAbs(g_htfLevels[i].price - bid);
         if(d < bestDist) { bestDist = d; bestIdx = i; }
      }
      if(bestIdx < 0)
         break;
      drawnHTF[bestIdx] = true;

      string name = "MSNR_LVL_HTF_" + IntegerToString(bestIdx);
      color  col  = (g_htfLevels[bestIdx].type == OCL_RESISTANCE) ? InpColorRes : InpColorSup;
      ENUM_LINE_STYLE style = g_htfLevels[bestIdx].isFlipped ? STYLE_SOLID : STYLE_DOT;

      ObjectCreate(0, name, OBJ_HLINE, 0, 0, g_htfLevels[bestIdx].price);
      ObjectSetInteger(0, name, OBJPROP_COLOR, col);
      ObjectSetInteger(0, name, OBJPROP_STYLE, style);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, g_htfLevels[bestIdx].isFlipped ? 2 : 1);

      string tag = (g_htfLevels[bestIdx].type == OCL_RESISTANCE)
                   ? (g_htfLevels[bestIdx].isFlipped ? "SBR" : "Res")
                   : (g_htfLevels[bestIdx].isFlipped ? "RBS" : "Sup");
      string lblName = name + "_LBL";
      ObjectCreate(0, lblName, OBJ_TEXT, 0, labelTime, g_htfLevels[bestIdx].price);
      ObjectSetString(0, lblName, OBJPROP_TEXT, " " + tag + " (" + DoubleToString(g_htfLevels[bestIdx].price, digits) + ")");
      ObjectSetInteger(0, lblName, OBJPROP_COLOR, col);
      ObjectSetInteger(0, lblName, OBJPROP_FONTSIZE, 8);
      ObjectSetString(0, lblName, OBJPROP_FONT, "Consolas");
   }

   int idmCount = ArraySize(g_idmLevels);
   bool drawnIDM[];
   ArrayResize(drawnIDM, idmCount);
   ArrayInitialize(drawnIDM, false);

   for(int n = 0; n < MathMin(InpMaxDrawnIDM, idmCount); n++)
   {
      int bestIdx = -1;
      double bestDist = DBL_MAX;
      for(int i = 0; i < idmCount; i++)
      {
         if(drawnIDM[i] || g_idmLevels[i].isSwept)
            continue;
         double d = MathAbs(g_idmLevels[i].price - bid);
         if(d < bestDist) { bestDist = d; bestIdx = i; }
      }
      if(bestIdx < 0)
         break;
      drawnIDM[bestIdx] = true;

      string name = "MSNR_LVL_IDM_" + IntegerToString(bestIdx);
      ObjectCreate(0, name, OBJ_TREND, 0, g_idmLevels[bestIdx].time, g_idmLevels[bestIdx].price, TimeCurrent(), g_idmLevels[bestIdx].price);
      ObjectSetInteger(0, name, OBJPROP_COLOR, InpColorIDM);
      ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DASH);
      ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);

      string lblName = name + "_LBL";
      ObjectCreate(0, lblName, OBJ_TEXT, 0, labelTime, g_idmLevels[bestIdx].price);
      ObjectSetString(0, lblName, OBJPROP_TEXT, " IDM (" + DoubleToString(g_idmLevels[bestIdx].price, digits) + ")");
      ObjectSetInteger(0, lblName, OBJPROP_COLOR, InpColorIDM);
      ObjectSetInteger(0, lblName, OBJPROP_FONTSIZE, 8);
      ObjectSetString(0, lblName, OBJPROP_FONT, "Consolas");
   }
}

//+------------------------------------------------------------------+
//| Create On-Chart Dashboard & Control Panel                        |
//+------------------------------------------------------------------+
void CreatePanel()
{
   int x = InpPanelX;
   int y = InpPanelY;
   int w = 250;
   int h = 195;

   string bg = PANEL_PREFIX + "BG";
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'22,26,34');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_COLOR, C'60,70,88');

   CreateLabel(PANEL_PREFIX + "TITLE", x + 10, y + 8, "ALCHEMIST MSNR v1.2", clrWhite, 9, true);
   CreateLabel(PANEL_PREFIX + "STATUS", x + 10, y + 30, "Status: ---", clrLime, 8, false);
   CreateLabel(PANEL_PREFIX + "BIAS",   x + 10, y + 48, "HTF Bias: ---", clrSilver, 8, false);
   CreateLabel(PANEL_PREFIX + "SETUP",  x + 10, y + 66, "Setup: Waiting POI", clrSilver, 8, false);
   CreateLabel(PANEL_PREFIX + "SPREAD", x + 10, y + 84, "Spread: ---", clrSilver, 8, false);
   CreateLabel(PANEL_PREFIX + "DD",     x + 10, y + 102, "Daily P/L: ---", clrSilver, 8, false);
   CreateLabel(PANEL_PREFIX + "POS",    x + 10, y + 120, "Open Trades: 0", clrSilver, 8, false);

   CreateButton(BTN_PAUSE,    x + 10,  y + 148, 72, 32, "PAUSE", C'45,55,72', clrWhite);
   CreateButton(BTN_LINES,    x + 88,  y + 148, 72, 32, "LINES", C'45,55,72', clrWhite);
   CreateButton(BTN_CLOSEALL, x + 166, y + 148, 74, 32, "CLOSE", C'150,35,45', clrWhite);
}

void CreateLabel(string name, int x, int y, string text, color col, int size, bool bold)
{
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, col);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
   ObjectSetString(0, name, OBJPROP_FONT, bold ? "Arial Bold" : "Consolas");
}

void CreateButton(string name, int x, int y, int w, int h, string text, color bgCol, color txtCol)
{
   ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bgCol);
   ObjectSetInteger(0, name, OBJPROP_COLOR, txtCol);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 8);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial Bold");
}

void UpdatePanel()
{
   if(!InpShowPanel)
      return;

   string statusText = "ACTIVE";
   color  statusCol  = clrLime;
   if(!g_isRunning)             { statusText = "STOPPED";        statusCol = clrSilver; }
   else if(g_isPaused)          { statusText = "PAUSED";         statusCol = clrOrange; }
   else if(g_dailyHalt)         { statusText = "HALTED (DD)";    statusCol = clrRed; }
   else if(!IsWithinSession())  { statusText = "OUT OF SESSION"; statusCol = clrGold; }
   else if(!IsSpreadAcceptable()){ statusText = "HIGH SPREAD";   statusCol = clrGold; }
   ObjectSetString(0, PANEL_PREFIX + "STATUS", OBJPROP_TEXT, "Status: " + statusText + " | " + g_sideMode + (g_scalpEnabled ? " | SCALP" : ""));
   ObjectSetInteger(0, PANEL_PREFIX + "STATUS", OBJPROP_COLOR, statusCol);

   string biasText = (g_htfBias == BIAS_BULLISH) ? "BULLISH" : ((g_htfBias == BIAS_BEARISH) ? "BEARISH" : "NEUTRAL");
   color  biasCol  = (g_htfBias == BIAS_BULLISH) ? clrDodgerBlue : ((g_htfBias == BIAS_BEARISH) ? clrCrimson : clrSilver);
   ObjectSetString(0, PANEL_PREFIX + "BIAS", OBJPROP_TEXT, "HTF Bias: " + biasText);
   ObjectSetInteger(0, PANEL_PREFIX + "BIAS", OBJPROP_COLOR, biasCol);

   string setupText = "Waiting POI";
   if(g_setup.poiTapped)
      setupText = "POI Tapped -> Wait CHoCH";
   ObjectSetString(0, PANEL_PREFIX + "SETUP", OBJPROP_TEXT, "Setup: " + setupText);

   long spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   ObjectSetString(0, PANEL_PREFIX + "SPREAD", OBJPROP_TEXT, "Spread: " + IntegerToString(spread) + " / " + IntegerToString(InpMaxSpreadPoints) + " pts");

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double pnl    = equity - g_dayStartBalance;
   double ddPct  = (g_dayStartBalance > 0) ? ((g_dayStartBalance - equity) / g_dayStartBalance) * 100.0 : 0.0;
   ObjectSetString(0, PANEL_PREFIX + "DD", OBJPROP_TEXT, StringFormat("Day P/L: %.2f (DD %.1f%%)", pnl, MathMax(0.0, ddPct)));
   ObjectSetInteger(0, PANEL_PREFIX + "DD", OBJPROP_COLOR, pnl >= 0 ? clrLime : clrTomato);

   int posCount = 0;
   double floatPL = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(PositionSelectByTicket(ticket))
         if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         {
            posCount++;
            floatPL += PositionGetDouble(POSITION_PROFIT);
         }
   }
   ObjectSetString(0, PANEL_PREFIX + "POS", OBJPROP_TEXT, StringFormat("Trades: %d (%.2f)", posCount, floatPL));

   ObjectSetString(0, BTN_PAUSE, OBJPROP_TEXT, g_isPaused ? "RESUME" : "PAUSE");
   ObjectSetString(0, BTN_LINES, OBJPROP_TEXT, g_showLines ? "LINES:ON" : "LINES:OFF");
}
//+------------------------------------------------------------------+
