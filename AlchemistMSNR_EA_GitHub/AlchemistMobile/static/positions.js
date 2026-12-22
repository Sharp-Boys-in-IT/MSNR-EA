(function (global) {
  const positionDescriptions = {
    "HFT WAVE": {
      title: "HFT Wave Oscillator",
      description: "When both sides are allowed, the EA chooses BUY or SELL from a sine-wave value with a randomized component. It manages positions using the configured profit target, maximum hold time (only closes after the hold limit when still profitable), and emergency basket-loss cap."
    },
    "SPEED SCALP": {
      title: "Speed Scalp",
      description: "The EA starts with a breakout straddle and can add scale-in entries as price moves in its favor. Per-position stop and target settings plus a basket-loss limit govern the scalp positions."
    },
    "MANUAL": {
      title: "Manual Trade",
      description: "Manual trade placed by the trader."
    },
    "ALCHEMIST EA": {
      title: "Alchemist MSNR",
      description: "Opened by the core Alchemist MSNR strategy using its higher-timeframe bias and price-action setup rules."
    },
    "OTHER": {
      title: "Other Position",
      description: "This position was not identified as a manual trade, Speed Scalp, HFT Wave, or core Alchemist MSNR trade."
    }
  };

  function showPositionInfo(origin) {
    const key = String(origin || "OTHER").toUpperCase();
    const info = positionDescriptions[key] || positionDescriptions.OTHER;
    const dialog = document.getElementById("positionInfoDialog");
    if (!dialog) return;

    document.getElementById("positionInfoTitle").textContent = info.title;
    document.getElementById("positionInfoDescription").textContent = info.description;
    const note = document.getElementById("positionInfoNote");
    note.textContent = key === "MANUAL"
      ? "This label identifies who placed the trade; it does not change or close the position."
      : "Strategy context only. It does not predict results or guarantee execution at a target or loss limit.";
    if (!dialog.open) dialog.showModal();
  }

  document.addEventListener("click", (event) => {
    const target = event.target;
    if (!(target instanceof Element)) return;
    const closeButton = target.closest("[data-close-position-info]");
    if (closeButton) {
      document.getElementById("positionInfoDialog").close();
    } else if (target.id === "positionInfoDialog") {
      target.close();
    }
  });

  document.addEventListener("keydown", (event) => {
    if (event.key !== "Escape") return;
    const dialog = document.getElementById("positionInfoDialog");
    if (dialog && dialog.open) {
      event.preventDefault();
      dialog.close();
    }
  }, true);

  function fmtPrice(val) {
    const n = Number(val);
    if (!Number.isFinite(n) || n <= 0) return "--";
    return n >= 100 ? n.toFixed(2) : n.toFixed(5);
  }

  function renderMT5Positions(container, countEl, positions, onCloseTicket) {
    if (!container) return;
    const list = Array.isArray(positions) ? positions : [];
    if (countEl) {
      countEl.textContent = `${list.length} position${list.length === 1 ? "" : "s"}`;
    }
    container.replaceChildren();

    if (!list.length) {
      const empty = document.createElement("div");
      empty.className = "brand-sub";
      empty.textContent = "No open positions.";
      container.appendChild(empty);
      return;
    }

    list.forEach((pos) => {
      const isBuy = (pos.side || "").toUpperCase() === "BUY";
      const row = document.createElement("div");
      row.className = "position-row mt5-pos-row";

      const left = document.createElement("div");
      const head = document.createElement("div");
      head.className = "position-heading";

      const sym = document.createElement("div");
      sym.className = "position-symbol";
      sym.textContent = `${pos.symbol}, `;

      const sideSpan = document.createElement("span");
      sideSpan.style.color = isBuy ? "#2f81f7" : "#ef4444";
      sideSpan.textContent = `${(pos.side || "").toLowerCase()} ${Number(pos.volume).toFixed(2)}`;
      sym.appendChild(sideSpan);

      const origin = document.createElement("button");
      origin.type = "button";
      origin.className = "position-origin position-origin-button";
      origin.textContent = pos.origin || "OTHER";
      origin.setAttribute("aria-haspopup", "dialog");
      origin.setAttribute("aria-label", `About ${origin.textContent.toLowerCase()} trade origin`);
      origin.addEventListener("click", () => showPositionInfo(pos.origin));
      head.append(sym, origin);

      const prices = document.createElement("div");
      prices.className = "position-detail";
      prices.textContent = `${fmtPrice(pos.open_price)} → ${fmtPrice(pos.current_price)}`;

      const sltp = document.createElement("div");
      sltp.className = "position-detail";
      sltp.textContent = `S/L: ${fmtPrice(pos.sl)}  T/P: ${fmtPrice(pos.tp)}  #${pos.ticket}`;

      left.append(head, prices, sltp);

      const right = document.createElement("div");
      right.style.display = "flex";
      right.style.alignItems = "center";
      right.style.gap = "10px";

      const profit = document.createElement("div");
      profit.className = "position-profit";
      profit.style.fontSize = "15px";
      const pVal = Number(pos.profit || 0);
      profit.textContent = pVal.toFixed(2);
      profit.style.color = pVal >= 0 ? "#2f81f7" : "#ef4444";

      right.appendChild(profit);

      if (typeof onCloseTicket === "function") {
        const closeBtn = document.createElement("button");
        closeBtn.className = "tool-btn";
        closeBtn.title = `Close #${pos.ticket}`;
        closeBtn.textContent = "✕";
        closeBtn.style.flex = "0 0 auto";
        closeBtn.style.padding = "5px 9px";
        closeBtn.style.color = "#ef4444";
        closeBtn.onclick = () => onCloseTicket(pos);
        right.appendChild(closeBtn);
      }

      row.append(left, right);
      container.appendChild(row);
    });
  }

  global.AlchemistPositions = { render: renderMT5Positions, showInfo: showPositionInfo };
})(window);
