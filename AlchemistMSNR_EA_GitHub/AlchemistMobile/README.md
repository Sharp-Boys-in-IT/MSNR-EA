# Alchemist MSNR Mobile Companion (PWA + Python Bridge)

## 1. Start the Bridge Server
```powershell
cd AlchemistMobile
pip install -r requirements.txt
python server.py
```
The server listens on `http://0.0.0.0:8787` (default PIN: `1234`, override with `$env:ALCHEMIST_PIN="yourpin"`).
Run `start_server.bat` to install dependencies and start the bridge. It detects an existing server and opens the app instead of attempting to bind the port twice.

## 2. Enable Sync in MetaTrader 5
1. In MT5: **Tools -> Options -> Expert Advisors** -> check **Allow WebRequest for listed URL** and add:
   `http://127.0.0.1:8787`
2. Compile and attach the updated `AlchemistMSNR_EA.mq5` to the chart you want to control. In its inputs, set `InpEnableMobileSync = true` and `InpBridgePIN = "1234"` (or the same PIN configured on the server).

The app refreshes account balance, equity, margin, free margin, margin level, and all open account positions, including manual trades. Position labels distinguish manual trades, Alchemist EA trades, and other EA trades; select a label to open its strategy summary (including HFT Wave, Speed Scalp, and manual trades). **Start EA** enables new entries, **Stop EA** disables new entries, and **Pause/Resume** temporarily gates new entries. Existing positions continue to be managed while stopped or paused. Remote commands are polled on a timer, so they do not depend on a new market tick.
If the EA reports a WebRequest failure (for example error `5203`), confirm the bridge is listening at `127.0.0.1:8787` and that the exact base URL `http://127.0.0.1:8787` is listed under MT5's allowed WebRequest URLs. The EA uses a five-second request timeout.

The **Buy Only**, **Sell Only**, **Both Sides**, and **Strict Bias** controls update the running EA's execution mode. The app waits for the EA to report the new mode and reports a timeout if it cannot confirm the change. These are runtime settings; they do not rewrite the EA's saved MT5 Inputs and reset to the configured defaults when the EA is reinitialized. Applied changes are also written to the MT5 Experts log.

## EA Live Log

The Live page shows up to 50 recent EA diagnostic messages below Live Account Positions, including scalp entry blockers, order outcomes, and control changes. The log is kept in EA memory and starts fresh when the EA is reinitialized; the EA and bridge must be connected for new messages to appear.

## Close All Positions

The mobile **Close All Positions** action closes every currently open account position, including manual trades and positions on other symbols. It pauses this EA instance to prevent it from opening new trades immediately and cancels pending orders placed by this Alchemist EA. Manually placed pending orders are left untouched. If MT5 or the broker rejects a close request, the EA logs the failure and the app does not confirm the close while positions remain.

## History Report

The **History** tab shows past MT5 deals, current net long/short volume (netted by symbol), gross profit/loss, net trade profit, and a daily account-balance chart with line/bar styles. It also shows leverage reported by the updated EA and closed-deal performance for Speed Scalp and HFT Wave, classified by deal magic number, comment, and position ID. Recompile and reattach the EA if leverage is unavailable or bot history has not yet been backfilled. Filters include today, the past week/month/three months/year, and a custom calendar date range. BUY activity is blue and SELL activity is red; ticket numbers and entry/exit types appear in separate columns. The report can be printed from the browser. The bridge stores synchronized deals locally in `history.sqlite3`; the first MT5 backfill imports the latest 1,000 available deals, and subsequent activity is retained by the bridge. The balance curve is reconstructed from deal history, while current equity is shown separately.

## Speed Scalp Mode

Speed Scalp is disabled by default. It runs alongside MSNR when enabled, opens at most four positions at the configured `0.09` lot size each, and refills an available slot after the two-second cooldown. Buy Only/Sell Only restrict the breakout direction; Both places a buy/sell breakout straddle. Current defaults are a `5.00` account-currency take-profit per position, a money-sized `10.00` account-currency stop per position, and a `35.00` account-currency maximum combined floating loss that closes Speed Scalp positions only. Values are configurable in EA Inputs; the mobile toggle enables/disables the configured mode.

The mode requires a hedging account so separate positions and the order cap remain enforceable. It does not manage or close manual positions. Pending-entry and stop-loss prices are aligned to the symbol's trade tick size, and pending entries are checked against a fresh quote before submission. If broker minimum stop distance forces a wider stop, its loss can exceed the configured money amount. Rejected orders are logged with the broker retcode and reference quote. Stops and basket limits cannot guarantee the exact loss during gaps or execution slippage.
Market scale-ins use a fresh quote and keep the stop beyond the broker's minimum distance from the liquidation-side quote (Bid for buys, Ask for sells) to avoid invalid-stop rejections.

## 3. Open on Your Phone (Installable PWA)
- On the same Wi-Fi (or via Tailscale/VPS IP), open `http://<YOUR_PC_OR_VPS_IP>:8787` in Safari (iOS) or Chrome (Android).
- Tap **Share -> Add to Home Screen** (iOS) or **Install App** (Android).
