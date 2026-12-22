import os
import sqlite3
import threading
import time
from contextlib import closing
from datetime import date, datetime, timedelta
from typing import List, Tuple
from fastapi import FastAPI, HTTPException, Query
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

PIN = os.getenv("ALCHEMIST_PIN", "1234")
COMMAND_TTL_SEC = 15.0
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
STATIC_DIR = os.path.join(BASE_DIR, "static")
HISTORY_DB = os.path.join(BASE_DIR, "history.sqlite3")

app = FastAPI(title="Alchemist MSNR Mobile Bridge", version="1.0.0")
app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")

latest_state: dict = {
    "symbol": "---",
    "status": "OFFLINE",
    "bias": "NEUTRAL",
    "setup": "Waiting EA Sync...",
    "spread": 0,
    "max_spread": 80,
    "balance": 0.0,
    "equity": 0.0,
    "margin": 0.0,
    "free_margin": 0.0,
    "margin_level": 0.0,
    "account_leverage": 0,
    "currency": "",
    "account_mode": "---",
    "account_type": "---",
    "account_id": "---",
    "account_server": "---",
    "broker_name": "---",
    "positions": [],
    "ea_pending_orders": 0,
    "day_pnl": 0.0,
    "dd_pct": 0.0,
    "open_trades": 0,
    "float_pnl": 0.0,
    "is_paused": False,
    "is_running": False,
    "show_lines": True,
    "bid": 0.0,
    "ask": 0.0,
    "side_mode": "BOTH",
    "strict_bias": False,
    "scalp_enabled": False,
    "scalp_available": False,
    "scalp_open_orders": 0,
    "scalp_float_pnl": 0.0,
    "scalp_max_orders": 4,
    "scalp_lot_size": 0.01,
    "scalp_target_money": 2.0,
    "scalp_stop_loss_money": 4.0,
    "scalp_max_basket_loss": 10.0,
    "scalp_cooldown_sec": 3,
    "hft_enabled": False,
    "hft_lot_size": 0.05,
    "hft_target_money": 2.0,
    "hft_max_hold_sec": 30,
    "hft_exec_ms": 1000,
    "hft_open_orders": 0,
    "hft_max_orders": 4,
    "hft_float_pnl": 0.0,
    "logs": [],
    "last_sync": 0.0,
}
command_queue: List[Tuple[str, float]] = []
state_lock = threading.Lock()

def initialize_history_db():
    with closing(sqlite3.connect(HISTORY_DB)) as connection:
        connection.execute(
            """CREATE TABLE IF NOT EXISTS history_deals (
                account_id TEXT NOT NULL,
                ticket TEXT NOT NULL,
                timestamp INTEGER NOT NULL,
                kind TEXT NOT NULL,
                entry TEXT NOT NULL,
                symbol TEXT NOT NULL,
                volume REAL NOT NULL,
                price REAL NOT NULL,
                profit REAL NOT NULL,
                swap REAL NOT NULL,
                commission REAL NOT NULL,
                fee REAL NOT NULL,
                PRIMARY KEY (account_id, ticket)
            )"""
        )
        columns = {
            row[1]
            for row in connection.execute("PRAGMA table_info(history_deals)").fetchall()
        }
        if "magic" not in columns:
            connection.execute("ALTER TABLE history_deals ADD COLUMN magic INTEGER NOT NULL DEFAULT -1")
        if "comment" not in columns:
            connection.execute("ALTER TABLE history_deals ADD COLUMN comment TEXT NOT NULL DEFAULT ''")
        if "position_id" not in columns:
            connection.execute("ALTER TABLE history_deals ADD COLUMN position_id TEXT NOT NULL DEFAULT ''")
        connection.execute(
            "CREATE INDEX IF NOT EXISTS idx_history_deals_account_position "
            "ON history_deals(account_id, position_id)"
        )
        connection.commit()


initialize_history_db()


class PositionSnapshot(BaseModel):
    ticket: str
    symbol: str
    side: str
    volume: float
    open_price: float
    current_price: float
    sl: float = 0.0
    tp: float = 0.0
    profit: float
    magic: int = -1
    origin: str = "OTHER"


class HistoryDealSnapshot(BaseModel):
    ticket: str
    timestamp: int
    kind: str
    entry: str = ""
    symbol: str = ""
    magic: int = -1
    comment: str = ""
    position_id: str = ""
    volume: float = 0.0
    price: float = 0.0
    profit: float = 0.0
    swap: float = 0.0
    commission: float = 0.0
    fee: float = 0.0


class LogEntrySnapshot(BaseModel):
    timestamp: int
    message: str


class SyncPayload(BaseModel):
    pin: str
    symbol: str
    status: str
    bias: str
    setup: str
    spread: int
    max_spread: int
    balance: float
    equity: float
    margin: float = 0.0
    free_margin: float = 0.0
    margin_level: float = 0.0
    account_leverage: int = 0
    currency: str = ""
    account_mode: str = "---"
    account_type: str = "---"
    account_id: str = "---"
    account_server: str = "---"
    broker_name: str = "---"
    positions: List[PositionSnapshot] = Field(default_factory=list)
    ea_pending_orders: int = 0
    history_deals: List[HistoryDealSnapshot] = Field(default_factory=list)
    day_pnl: float
    dd_pct: float
    open_trades: int
    float_pnl: float
    is_paused: bool
    is_running: bool = True
    show_lines: bool
    bid: float = 0.0
    ask: float = 0.0
    side_mode: str = "BOTH"
    strict_bias: bool = False
    scalp_enabled: bool = False
    scalp_available: bool = False
    scalp_open_orders: int = 0
    scalp_float_pnl: float = 0.0
    scalp_max_orders: int = 4
    scalp_lot_size: float = 0.01
    scalp_target_money: float = 2.0
    scalp_stop_loss_money: float = 4.0
    scalp_max_basket_loss: float = 10.0
    scalp_cooldown_sec: int = 3
    hft_enabled: bool = False
    hft_lot_size: float = 0.05
    hft_target_money: float = 2.0
    hft_max_hold_sec: int = 30
    hft_exec_ms: int = 1000
    hft_open_orders: int = 0
    hft_max_orders: int = 4
    hft_float_pnl: float = 0.0
    logs: List[LogEntrySnapshot] = Field(default_factory=list)


class CommandPayload(BaseModel):
    pin: str
    command: str


@app.get("/")
def serve_index():
    return FileResponse(
        os.path.join(STATIC_DIR, "index.html"),
        headers={"Cache-Control": "no-store, no-cache, must-revalidate, max-age=0"},
    )


@app.get("/positions")
def serve_positions():
    return FileResponse(
        os.path.join(STATIC_DIR, "positions.html"),
        headers={"Cache-Control": "no-store, no-cache, must-revalidate, max-age=0"},
    )


@app.post("/api/ea/sync")
def ea_sync(payload: SyncPayload):
    if payload.pin != PIN:
        raise HTTPException(status_code=401, detail="Invalid PIN")

    data = payload.model_dump(exclude={"pin", "history_deals"})
    now = time.time()
    data["last_sync"] = now
    with state_lock:
        latest_state.update(data)
        if payload.history_deals:
            with closing(sqlite3.connect(HISTORY_DB)) as connection:
                connection.executemany(
                    """INSERT OR REPLACE INTO history_deals
                    (account_id, ticket, timestamp, kind, entry, symbol, volume, price,
                     profit, swap, commission, fee, magic, comment, position_id)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                    [
                        (
                            payload.account_id, deal.ticket, deal.timestamp, deal.kind, deal.entry,
                            deal.symbol, deal.volume, deal.price, deal.profit,
                            deal.swap, deal.commission, deal.fee, deal.magic,
                            deal.comment, deal.position_id,
                        )
                        for deal in payload.history_deals
                    ],
                )
                connection.commit()
        while command_queue and now - command_queue[0][1] >= COMMAND_TTL_SEC:
            command_queue.pop(0)
        cmds = [command_queue.pop(0)[0]] if command_queue else []
    return {"ok": True, "commands": cmds}


@app.get("/api/state")
def get_state(pin: str = Query(...)):
    if pin != PIN:
        raise HTTPException(status_code=401, detail="Invalid PIN")

    with state_lock:
        state = dict(latest_state)
    age = time.time() - state.get("last_sync", 0.0)
    state["online"] = age < 15.0
    state["sync_age_sec"] = round(age, 1) if state.get("last_sync", 0.0) > 0 else None
    return state


@app.get("/api/history")
def get_history(
    pin: str = Query(...),
    days: int = Query(90, ge=1, le=365),
    from_date: date | None = Query(None),
    to_date: date | None = Query(None),
):
    if pin != PIN:
        raise HTTPException(status_code=401, detail="Invalid PIN")

    today = datetime.now().date()
    if (from_date is None) != (to_date is None):
        raise HTTPException(status_code=400, detail="Both custom dates are required.")
    if from_date is not None and to_date is not None:
        if from_date > to_date:
            raise HTTPException(status_code=400, detail="Start date must be on or before end date.")
        start_day = from_date
        end_day = to_date
        days = (end_day - start_day).days + 1
    else:
        start_day = today - timedelta(days=days - 1)
        end_day = today

    start_timestamp = int(datetime.combine(start_day, datetime.min.time()).timestamp())
    end_timestamp = int(datetime.combine(end_day + timedelta(days=1), datetime.min.time()).timestamp())
    with state_lock:
        state = dict(latest_state)
        account_id = state.get("account_id", "---")
        with closing(sqlite3.connect(HISTORY_DB)) as connection:
            connection.row_factory = sqlite3.Row
            total_records = connection.execute(
                "SELECT COUNT(*) FROM history_deals WHERE account_id = ? AND timestamp >= ? AND timestamp < ?",
                (account_id, start_timestamp, end_timestamp),
            ).fetchone()[0]
            summary = connection.execute(
                """SELECT
                       COALESCE(SUM(CASE WHEN kind IN ('BUY', 'SELL', 'COMMISSION')
                           THEN profit + swap + commission + fee ELSE 0 END), 0),
                       COALESCE(SUM(CASE WHEN kind IN ('BUY', 'SELL')
                           AND entry IN ('OUT', 'OUT_BY', 'INOUT') AND profit > 0
                           THEN profit ELSE 0 END), 0),
                       COALESCE(SUM(CASE WHEN kind IN ('BUY', 'SELL')
                           AND entry IN ('OUT', 'OUT_BY', 'INOUT') AND profit < 0
                           THEN profit ELSE 0 END), 0)
                   FROM history_deals WHERE account_id = ? AND timestamp >= ? AND timestamp < ?""",
                (account_id, start_timestamp, end_timestamp),
            ).fetchone()
            daily_rows = connection.execute(
                """SELECT date(timestamp, 'unixepoch', 'localtime'), SUM(profit + swap + commission + fee)
                   FROM history_deals WHERE account_id = ? AND timestamp >= ? AND timestamp < ?
                   GROUP BY date(timestamp, 'unixepoch', 'localtime')
                   ORDER BY date(timestamp, 'unixepoch', 'localtime')""",
                (account_id, start_timestamp, end_timestamp),
            ).fetchall()
            rows = connection.execute(
                """SELECT ticket, timestamp, kind, entry, symbol, volume, price,
                          profit, swap, commission, fee, magic, comment, position_id
                   FROM history_deals
                   WHERE account_id = ? AND timestamp >= ? AND timestamp < ?
                   ORDER BY timestamp DESC, ticket DESC
                   LIMIT 1000""",
                (account_id, start_timestamp, end_timestamp),
            ).fetchall()
            bot_rows = connection.execute(
                """SELECT magic, comment, position_id, profit, swap, commission, fee
                   FROM history_deals
                   WHERE account_id = ? AND timestamp >= ? AND timestamp < ?
                     AND kind IN ('BUY', 'SELL')
                     AND entry IN ('OUT', 'OUT_BY', 'INOUT')""",
                (account_id, start_timestamp, end_timestamp),
            ).fetchall()
            bot_entry_rows = connection.execute(
                """SELECT position_id, magic, comment
                   FROM history_deals
                   WHERE account_id = ? AND position_id != ''
                     AND kind IN ('BUY', 'SELL')
                     AND entry IN ('IN', 'INOUT')""",
                (account_id,),
            ).fetchall()

    activity = []
    for row in rows:
        deal = dict(row)
        deal["timestamp"] = int(deal["timestamp"])
        activity.append(deal)

    bot_performance = {}
    bot_names = {
        "speed_scalp": "Speed Scalp",
        "hft_wave": "HFT Wave Oscillator",
    }

    def classify_bot(magic, comment):
        comment_text = str(comment or "").casefold()
        try:
            magic_number = int(magic)
        except (TypeError, ValueError):
            magic_number = -1
        if (magic_number == 20261210 or "straddle" in comment_text
                or "speed scalp" in comment_text):
            return "speed_scalp"
        if magic_number == 20261211 or "hft wave" in comment_text:
            return "hft_wave"
        return None

    bot_by_position = {}
    for row in bot_entry_rows:
        bot_key = classify_bot(row["magic"], row["comment"])
        if bot_key:
            bot_by_position[str(row["position_id"])] = bot_key

    for bot_key, bot_name in bot_names.items():
        net_values = []
        for row in bot_rows:
            row_bot = classify_bot(row["magic"], row["comment"])
            if not row_bot and row["position_id"]:
                row_bot = bot_by_position.get(str(row["position_id"]))
            if row_bot == bot_key:
                net_values.append(
                    float(row["profit"]) + float(row["swap"])
                    + float(row["commission"]) + float(row["fee"])
                )
        wins = sum(value > 0 for value in net_values)
        losses = sum(value < 0 for value in net_values)
        gross_profit = sum(value for value in net_values if value > 0)
        gross_loss = sum(value for value in net_values if value < 0)
        trade_count = len(net_values)
        bot_performance[bot_key] = {
            "name": bot_name,
            "trades": trade_count,
            "wins": wins,
            "losses": losses,
            "win_rate": round((wins / trade_count * 100.0) if trade_count else 0.0, 2),
            "gross_profit": float(gross_profit),
            "gross_loss": float(gross_loss),
            "net_profit": float(gross_profit + gross_loss),
        }
    daily_changes = {row[0]: row[1] for row in daily_rows}
    net_profit, gross_profit, gross_loss = summary

    positions = state.get("positions", [])
    volumes_by_symbol = {}
    for position in positions:
        symbol = position["symbol"]
        volumes = volumes_by_symbol.setdefault(symbol, [0.0, 0.0])
        volumes[0 if position["side"] == "BUY" else 1] += float(position["volume"])
    long_volume = sum(max(volumes[0] - volumes[1], 0.0) for volumes in volumes_by_symbol.values())
    short_volume = sum(max(volumes[1] - volumes[0], 0.0) for volumes in volumes_by_symbol.values())

    balance = float(state.get("balance", 0.0)) - sum(daily_changes.values())
    chart = []
    if state.get("last_sync", 0.0) > 0:
        chart.append({"date": start_day.isoformat(), "balance": balance})
        for date_key in sorted(daily_changes):
            balance += daily_changes[date_key]
            chart.append({"date": date_key, "balance": balance})
        if chart[-1]["date"] != end_day.isoformat():
            chart.append({"date": end_day.isoformat(), "balance": balance})

    oldest = min((int(row["timestamp"]) for row in rows), default=None)
    return {
        "days": days,
        "from_date": start_day.isoformat(),
        "to_date": end_day.isoformat(),
        "currency": state.get("currency", ""),
        "online": time.time() - state.get("last_sync", 0.0) < 15.0,
        "current_balance": float(state.get("balance", 0.0)),
        "current_equity": float(state.get("equity", 0.0)),
        "total_margin": float(state.get("margin", 0.0)),
        "free_margin": float(state.get("free_margin", 0.0)),
        "account_leverage": int(state.get("account_leverage", 0)),
        "net_long_volume": long_volume,
        "net_short_volume": short_volume,
        "gross_profit": float(gross_profit),
        "gross_loss": float(gross_loss),
        "net_profit": float(net_profit),
        "activity": activity,
        "bot_performance": bot_performance,
        "chart": chart,
        "oldest_activity": oldest,
        "activity_truncated": total_records > len(activity),
        "history_note": "The initial MT5 backfill imports the latest 1,000 deals; new activity is stored by the bridge.",
    }


@app.post("/api/command")
def send_command(payload: CommandPayload):
    if payload.pin != PIN:
        raise HTTPException(status_code=401, detail="Invalid PIN")

    allowed = {"START", "STOP", "PAUSE", "RESUME", "RESET_DD", "CLOSE_ALL", "TOGGLE_LINES", "SIDE_BOTH", "SIDE_BUY", "SIDE_SELL", "TOGGLE_STRICT", "STRICT_ON", "STRICT_OFF", "SCALP_ON", "SCALP_OFF", "HFT_ON", "HFT_OFF"}
    is_close_ticket = payload.command.startswith("CLOSE_TICKET:") and payload.command[13:].isdigit()
    is_set_hft = payload.command.startswith("SET_HFT:")
    if payload.command not in allowed and not is_close_ticket and not is_set_hft:
        raise HTTPException(status_code=400, detail="Unsupported command")

    now = time.time()
    with state_lock:
        if payload.command == "SCALP_ON":
            last_sync = latest_state.get("last_sync", 0.0)
            if now - last_sync >= 15.0:
                raise HTTPException(status_code=409, detail="EA is not syncing; Speed Scalp stays off.")
            if not latest_state.get("scalp_available", False):
                raise HTTPException(status_code=409, detail="Speed Scalp requires a hedging account.")

        command_queue.append((payload.command, now))
    return {"ok": True, "queued": payload.command, "expires_in_sec": int(COMMAND_TTL_SEC)}


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8787)
