-- RiskGuard.lua: движок дисциплины и риск-лимитов GapScanner v0.4 «Дисциплина и тишина»
-- Реализует G1–G7, границу торговых суток 04:00, FIFO-оценку заморозки, дневной стоп-лосс (-3g),
-- стоп-лист 48ч (2 минуса подряд или сток > 24ч), анти-churn (отмена >=6ч и >115% рынка),
-- 1-клик модалку подтверждения покупки и окно настроек лимитов.

local _, NS = ...

local RG = {}
NS.RiskGuard = RG

local GetItemCountSafe = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetContainerNumSlotsSafe = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local GetContainerItemIDSafe = (C_Container and C_Container.GetContainerItemID) or function(bag, slot)
  if GetContainerItemInfo then
    local _, _, _, _, _, _, _, _, _, id = GetContainerItemInfo(bag, slot)
    return id
  end
  return nil
end

local BACKDROP_MODAL = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

local function fmtPlain(c)
  if NS.FormatMoneyPlain then return NS.FormatMoneyPlain(c) end
  return tostring(c or 0) .. "c"
end

local function fmtSigned(c)
  local v = math.floor((c or 0) + 0.5)
  if v >= 0 then return "+" .. fmtPlain(v) end
  return "-" .. fmtPlain(math.abs(v))
end

local function makeBtn(parent, w, h, label, r, g, b)
  local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
  btn:SetSize(w, h)
  btn:SetBackdrop(BACKDROP_MODAL)
  btn:SetBackdropColor(r or 0.14, g or 0.22, b or 0.30, 1.0)
  btn:SetBackdropBorderColor(0.28, 0.36, 0.46, 1.0)
  btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  btn.label:SetPoint("CENTER")
  btn.label:SetText(label or "")
  btn:SetScript("OnEnter", function(self)
    if self:IsEnabled() then self:SetBackdropBorderColor(0.0, 0.90, 1.0, 1.0) end
  end)
  btn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.36, 0.46, 1.0)
  end)
  return btn
end

local function makeInput(parent, w, h, initText)
  local eb = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
  eb:SetSize(w, h)
  eb:SetBackdrop(BACKDROP_MODAL)
  eb:SetBackdropColor(0.05, 0.08, 0.12, 1.0)
  eb:SetBackdropBorderColor(0.26, 0.36, 0.48, 1.0)
  eb:SetFontObject("GameFontHighlightSmall")
  eb:SetAutoFocus(false)
  eb:SetJustifyH("CENTER")
  eb:SetText(initText or "")
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return eb
end

-- ==================== ГРАНИЦА ТОРГОВЫХ СУТОК 04:00 ====================

function RG.GetTradingDayStart(nowTs)
  local t = nowTs or time()
  local dt = date("*t", t)
  local dayStart = time({
    year = dt.year,
    month = dt.month,
    day = dt.day,
    hour = 4,
    min = 0,
    sec = 0,
  })
  if dt.hour < 4 then
    dayStart = dayStart - 86400
  end
  return dayStart
end

function RG.GetTradingDayKey(nowTs)
  local ds = RG.GetTradingDayStart(nowTs)
  return date("%Y-%m-%d", ds)
end

-- ==================== ЕДИНЫЙ FIFO-АНАЛИЗ ЖУРНАЛА ====================

function RG.ComputeFIFOState(db, nowTs)
  local now = nowTs or time()
  local dayStart = RG.GetTradingDayStart(now)
  local dayKey = RG.GetTradingDayKey(now)
  local cutoff14d = now - 14 * 86400
  local cutoff3d = now - 3 * 86400

  local clean = {}
  local lastSig, lastTs = nil, 0
  for _, rec in ipairs((db and db.ledger) or {}) do
    if type(rec) == "table" and rec.t and rec.ts then
      local sig = string.format("%s:%s:%d:%d", tostring(rec.t), tostring(rec.name or rec.id or ""), tonumber(rec.qty) or 0, tonumber(rec.total) or 0)
      if not (rec.t == "sell" and sig == lastSig and math.abs((rec.ts or 0) - lastTs) <= 3) then
        table.insert(clean, rec)
        if rec.t == "sell" then
          lastSig = sig
          lastTs = rec.ts or 0
        end
      end
    end
  end
  table.sort(clean, function(a, b) return (a.ts or 0) < (b.ts or 0) end)

  local queues = {}        -- [id] = { { qty, unit, ts }, ... }
  local recentFlips = {}   -- [id] = { { pnl, ts }, ... }
  local loss3dByItem = {}  -- [id] = positive copper lost in last 3d
  local lastSaleByItem = {}-- [id] = { unitPrice, ts, qty }
  local ownSalesByHour = {}-- [0..23] = { count, qty, revenue }
  for h = 0, 23 do ownSalesByHour[h] = { count = 0, qty = 0, revenue = 0 } end

  local daily = {
    dayKey = dayKey,
    dayStart = dayStart,
    flipCount = 0,
    buyCount = 0,
    flipNetPnl = 0,
    burnedDeposits = 0,
    burnedCount = 0,
    realPnl = 0,
  }

  local buyHist = (db and db.buyHistory) or {}

  for _, rec in ipairs(clean) do
    local iid = tonumber(rec.id) or 0
    local ts = tonumber(rec.ts) or 0
    local qty = tonumber(rec.qty) or 0
    local price = tonumber(rec.price) or 0
    local total = tonumber(rec.total) or (qty * price)
    local inToday = (ts >= dayStart)

    if rec.t == "buy" and iid > 0 and qty > 0 and price > 0 then
      queues[iid] = queues[iid] or {}
      table.insert(queues[iid], { qty = qty, unit = price, ts = ts })
      if inToday then
        daily.buyCount = daily.buyCount + 1
      end

    elseif rec.t == "dep_loss" then
      local dep = tonumber(rec.dep) or 0
      if dep > 0 then
        if inToday then
          daily.burnedDeposits = daily.burnedDeposits + dep
          daily.burnedCount = daily.burnedCount + 1
        end
        if ts >= cutoff3d and iid > 0 then
          loss3dByItem[iid] = (loss3dByItem[iid] or 0) + dep
        end
      end

    elseif rec.t == "sell" and qty > 0 and total > 0 then
      local sellUnitNet = math.floor(total / qty + 0.5)
      local sellUnitGross = math.floor(sellUnitNet / 0.95 + 0.5)
      if iid > 0 then
        lastSaleByItem[iid] = { unitPrice = sellUnitGross, netPrice = sellUnitNet, ts = ts, qty = qty }
      end
      if ts >= cutoff14d then
        local hr = tonumber(date("%H", ts)) or 0
        local hb = ownSalesByHour[hr]
        if hb then
          hb.count = hb.count + 1
          hb.qty = hb.qty + qty
          hb.revenue = hb.revenue + total
        end
      end

      -- Списываем из FIFO
      local q = (iid > 0) and queues[iid] or nil
      local matchedQty, matchedCost = 0, 0
      if q and #q > 0 then
        local left = qty
        while left > 0 and #q > 0 do
          local lot = q[1]
          local take = math.min(left, lot.qty)
          matchedQty = matchedQty + take
          matchedCost = matchedCost + take * lot.unit
          lot.qty = lot.qty - take
          left = left - take
          if lot.qty <= 0 then
            table.remove(q, 1)
          end
        end
      end

      local fbUnit = nil
      if matchedQty == 0 and iid > 0 and type(buyHist[iid]) == "table" and (buyHist[iid].avgUnit or 0) > 0 then
        fbUnit = buyHist[iid].avgUnit
      end

      if matchedQty > 0 or fbUnit then
        local costTotal = (matchedQty > 0)
          and (matchedCost + (qty - matchedQty) * math.floor(matchedCost / matchedQty + 0.5))
          or (qty * fbUnit)
        local pnl = total - costTotal
        if iid > 0 then
          recentFlips[iid] = recentFlips[iid] or {}
          table.insert(recentFlips[iid], { pnl = pnl, ts = ts })
          if ts >= cutoff3d and pnl < 0 then
            loss3dByItem[iid] = (loss3dByItem[iid] or 0) + math.abs(pnl)
          end
        end
        if inToday then
          daily.flipCount = daily.flipCount + 1
          daily.flipNetPnl = daily.flipNetPnl + pnl
        end
      end
    end
  end

  daily.realPnl = daily.flipNetPnl - daily.burnedDeposits

  local openLots = {}
  for iid, q in pairs(queues) do
    local remQty, remCost, oldestTs, newestTs = 0, 0, nil, nil
    for _, lot in ipairs(q) do
      if lot.qty > 0 then
        remQty = remQty + lot.qty
        remCost = remCost + lot.qty * lot.unit
        if (not oldestTs) or lot.ts < oldestTs then oldestTs = lot.ts end
        if (not newestTs) or lot.ts > newestTs then newestTs = lot.ts end
      end
    end
    if remQty > 0 then
      openLots[iid] = {
        qty = remQty,
        cost = remCost,
        avgUnit = math.floor(remCost / remQty + 0.5),
        oldestTs = oldestTs or now,
        newestTs = newestTs or now,
        ageHours = math.max(0, (now - (oldestTs or now)) / 3600.0),
      }
    end
  end

  return {
    openLots = openLots,
    recentFlips = recentFlips,
    loss3dByItem = loss3dByItem,
    lastSaleByItem = lastSaleByItem,
    ownSalesByHour = ownSalesByHour,
    daily = daily,
  }
end

-- ==================== G3: ОЦЕНКА ЗАМОРОЖЕННОГО СТОКА ====================

function RG.ComputeFrozenStock(db, host, fifoState)
  local now = time()
  local fs = fifoState or RG.ComputeFIFOState(db, now)
  local dayKey = fs.daily.dayKey

  -- Сбрасываем дневной счётчик закупок в режиме разгрузки в 04:00
  if db then
    if db.unloadBuyDay ~= dayKey then
      db.unloadBuyDay = dayKey
      db.unloadBuyCopper = 0
    end
  end

  local qtyByItem = {}
  -- 1. Сумки (только торговые предметы из каталога / с buyHistory / FIFO, без вендор-мусора!)
  local bagChecked = {}
  for bag = 0, 4 do
    local slots = (GetContainerNumSlotsSafe and GetContainerNumSlotsSafe(bag)) or 0
    for slot = 1, slots do
      local iid = GetContainerItemIDSafe(bag, slot)
      if iid and iid > 0 and not bagChecked[iid] then
        bagChecked[iid] = true
        local ignored = host and host.isIgnoredBagItem and host.isIgnoredBagItem(iid)
        if not ignored then
          -- Считаем в заморозку товары, которые реально покупались на ауке (FIFO или buyHistory)
          local hasFifo = fs.openLots[iid] ~= nil
          local hasBH = db and db.buyHistory and type(db.buyHistory[iid]) == "table" and (db.buyHistory[iid].avgUnit or 0) > 0
          if hasFifo or hasBH then
            local cnt = (GetItemCountSafe and GetItemCountSafe(iid, false)) or 0
            if cnt > 0 then
              qtyByItem[iid] = (qtyByItem[iid] or 0) + cnt
            end
          end
        end
      end
    end
  end

  -- 2. Активные лоты на аукционе (status == 0)
  local ownedLots = (host and host.getOwnedLots and host.getOwnedLots()) or {}
  for _, lot in ipairs(ownedLots) do
    if lot and lot.status == 0 and lot.id and lot.id > 0 and (lot.qty or 0) > 0 then
      qtyByItem[lot.id] = (qtyByItem[lot.id] or 0) + lot.qty
    end
  end

  -- 3. Если активные лоты ещё не загружены в сессии, учитываем хотя бы FIFO-остатки (чтобы лимит работал сразу после /reload!)
  if #ownedLots == 0 then
    for iid, fl in pairs(fs.openLots) do
      if (qtyByItem[iid] or 0) < fl.qty then
        qtyByItem[iid] = fl.qty
      end
    end
  end

  local totalCopper = 0
  local items = {}
  for iid, qty in pairs(qtyByItem) do
    if qty > 0 then
      local fl = fs.openLots[iid]
      local cost = 0
      local oldestTs = now
      if fl and fl.qty > 0 then
        local matched = math.min(qty, fl.qty)
        cost = math.floor(fl.avgUnit * matched + 0.5)
        oldestTs = fl.oldestTs or now
        local extra = qty - matched
        if extra > 0 then
          cost = cost + math.floor(fl.avgUnit * extra + 0.5)
        end
      else
        local bh = db and db.buyHistory and db.buyHistory[iid]
        local unit = (type(bh) == "table" and bh.avgUnit and bh.avgUnit > 0) and bh.avgUnit or 0
        if type(bh) == "table" and bh.ts and bh.ts > 0 then
          oldestTs = bh.ts
        end
        if unit <= 0 then
          local liveMin = host and host.getLiveMinPrice and host.getLiveMinPrice(iid) or 0
          local ref = host and host.getRefPrice and host.getRefPrice(iid) or 0
          if liveMin > 0 and ref > 0 then
            unit = math.min(liveMin, ref)
          else
            unit = math.max(liveMin, ref)
          end
        end
        cost = math.floor(unit * qty + 0.5)
      end

      totalCopper = totalCopper + cost
      items[iid] = {
        qty = qty,
        cost = cost,
        avgUnit = math.floor(cost / qty + 0.5),
        oldestTs = oldestTs,
        ageHours = math.max(0, (now - oldestTs) / 3600.0),
      }
    end
  end

  local limitGold = (db and tonumber(db.freezeLimitGold)) or 30
  local limitCopper = math.max(10000, math.floor(limitGold * 10000 + 0.5))
  local unloadSpent = (db and tonumber(db.unloadBuyCopper)) or 0
  local unloadLimit = 100000 -- 10g в день в режиме разгрузки

  return {
    totalCopper = totalCopper,
    limitCopper = limitCopper,
    isUnloadMode = (totalCopper > limitCopper),
    items = items,
    unloadSpentToday = unloadSpent,
    unloadLimitToday = unloadLimit,
    unloadRemainToday = math.max(0, unloadLimit - unloadSpent),
  }
end

function RG.RecordUnloadBuy(db, costCopper)
  if not db or not costCopper or costCopper <= 0 then return end
  local dayKey = RG.GetTradingDayKey()
  if db.unloadBuyDay ~= dayKey then
    db.unloadBuyDay = dayKey
    db.unloadBuyCopper = 0
  end
  db.unloadBuyCopper = (tonumber(db.unloadBuyCopper) or 0) + math.floor(costCopper + 0.5)
end

-- ==================== G2: ЛИМИТ ПОЗИЦИИ ====================

function RG.ComputePositionCaps(db, cashCopper, frozenInfo)
  local cash = tonumber(cashCopper) or (GetMoney and GetMoney()) or 0
  local pctCap = math.floor(cash * 0.25)
  local hardCap = 60000 -- 6g
  local maxCost = math.min(pctCap, hardCap)
  if maxCost <= 0 and cash > 0 then
    maxCost = math.min(cash, hardCap)
  end
  local userBudget = (db and tonumber(db.maxBudgetGold) or 5) * 10000
  if userBudget > 0 and userBudget < maxCost then
    maxCost = userBudget
  end
  local maxQty = math.max(1, math.floor((db and tonumber(db.maxBuyQty)) or 25))

  if frozenInfo and frozenInfo.isUnloadMode then
    maxCost = math.min(maxCost, 20000) -- <= 2g в режиме разгрузки!
    if (frozenInfo.unloadRemainToday or 0) < maxCost then
      maxCost = math.max(0, frozenInfo.unloadRemainToday or 0)
    end
  end
  return {
    maxCost = math.max(0, math.floor(maxCost)),
    maxQty = maxQty,
  }
end

-- ==================== G4: ДНЕВНОЙ СТОП-ЛОСС (-3g) ====================

function RG.CheckDailyStop(db, dailyStats)
  local ds = dailyStats or RG.ComputeFIFOState(db).daily
  local limitGold = (db and tonumber(db.dailyStopLossGold)) or 3
  local limitCopper = math.max(1000, math.floor(limitGold * 10000 + 0.5))
  local triggered = (ds.realPnl <= -limitCopper)
  local bypassed = (db and db.dailyStopBypassDay == ds.dayKey) and true or false
  return {
    triggered = triggered,
    bypassed = bypassed,
    blocked = triggered and (not bypassed),
    realPnl = ds.realPnl,
    limitCopper = limitCopper,
    dayKey = ds.dayKey,
  }
end

-- ==================== G5: КУЛДАУН / СТОП-ЛИСТ 48ч ====================

function RG.SyncStopList(db, fifoState, frozenInfo)
  if not db then return end
  db.stopList = db.stopList or {}
  db.stopUnbannedAt = db.stopUnbannedAt or {}
  local now = time()

  -- 1. Чистим истёкшие записи
  for iid, rec in pairs(db.stopList) do
    if type(rec) ~= "table" or (tonumber(rec.untilTs) or 0) <= now then
      db.stopList[iid] = nil
    end
  end

  -- 2. 2 минусовых флипа подряд
  if fifoState and fifoState.recentFlips then
    for iid, arr in pairs(fifoState.recentFlips) do
      local n = #arr
      if n >= 2 then
        local a, b = arr[n - 1], arr[n]
        if (a.pnl or 0) < 0 and (b.pnl or 0) < 0 then
          local untilTs = (b.ts or now) + 48 * 3600
          local unbanAt = tonumber(db.stopUnbannedAt[iid]) or 0
          if untilTs > now and unbanAt < (b.ts or now) then
            db.stopList[iid] = {
              untilTs = untilTs,
              reason = "2 минуса подряд",
              at = b.ts or now,
            }
          end
        end
      end
    end
  end

  -- 3. Сток старше 24ч
  if frozenInfo and frozenInfo.items then
    for iid, it in pairs(frozenInfo.items) do
      if (it.ageHours or 0) > 24.0 then
        local unbanAt = tonumber(db.stopUnbannedAt[iid]) or 0
        if (now - unbanAt) > 48 * 3600 then
          local existing = db.stopList[iid]
          if not existing then
            db.stopList[iid] = {
              untilTs = now + 48 * 3600,
              reason = string.format("Сток %.0fч (>24ч)", it.ageHours),
              at = now,
            }
          end
        end
      end
    end
  end

  -- S2: авто-удаление из вотчлиста товаров в стоп-листе + неактивных 7 дней (только авто-записи)
  if db.watchlist then
    for iid, wrec in pairs(db.watchlist) do
      if db.stopList[iid] then
        db.watchlist[iid] = nil
      elseif type(wrec) == "table" and wrec.source == "scan" then
        local addedAt = tonumber(wrec.addedAt) or now
        local lastBuy = tonumber(wrec.lastBuyAt) or 0
        local lastSale = (fifoState and fifoState.lastSaleByItem and fifoState.lastSaleByItem[iid] and fifoState.lastSaleByItem[iid].ts) or 0
        local lastAct = math.max(addedAt, lastBuy, lastSale)
        if (now - lastAct) > 7 * 86400 then
          db.watchlist[iid] = nil
        end
      end
    end
  end
end

function RG.IsStopped(db, itemID)
  if not db or not db.stopList or not itemID then return false, nil, 0 end
  local rec = db.stopList[itemID]
  if type(rec) ~= "table" then return false, nil, 0 end
  local now = time()
  local rem = (tonumber(rec.untilTs) or 0) - now
  if rem <= 0 then
    db.stopList[itemID] = nil
    return false, nil, 0
  end
  return true, rec.reason or "Стоп-лист 48ч", rem / 3600.0
end

function RG.UnbanItem(db, itemID)
  if not db or not itemID then return end
  db.stopList = db.stopList or {}
  db.stopUnbannedAt = db.stopUnbannedAt or {}
  db.stopList[itemID] = nil
  db.stopUnbannedAt[itemID] = time()
end

-- ==================== ЕДИНАЯ ПРОВЕРКА ПЕРЕД ПОКУПКОЙ (G2 + G3 + G4 + G5) ====================

function RG.CheckBuyAllowed(db, itemID, costCopper, qty, itemMeta, contextMode, host)
  local fs = RG.ComputeFIFOState(db)
  local frozen = RG.ComputeFrozenStock(db, host, fs)
  RG.SyncStopList(db, fs, frozen)
  local dStop = RG.CheckDailyStop(db, fs.daily)

  -- Мягкий режим (по умолчанию): все цифры и предупреждения видны, но кнопки не блокируются!
  if db and db.softMode ~= false then
    return true, nil, nil, fs, frozen, dStop
  end

  -- G4: Дневной стоп-лосс блокирует покупки ВО ВСЕХ вкладках
  if dStop.blocked then
    return false, "DAILY_STOP", string.format(
      "ДНЕВНОЙ СТОП (%s <= -%s): покупки закрыты до 04:00!",
      fmtSigned(dStop.realPnl), fmtPlain(dStop.limitCopper)
    ), fs, frozen, dStop
  end

  -- G5: Стоп-лист 48ч (для выкупа хвоста в Мои лоты / Продажа не блокируем, только новые закупки!)
  if contextMode == "gaps" or contextMode == "sniper" then
    local stopped, sReason, remH = RG.IsStopped(db, itemID)
    if stopped then
      return false, "STOPLIST", string.format("Стоп-лист (%s, осталось %.0fч) — открой «Лимиты» для разбана.", sReason, remH), fs, frozen, dStop
    end
  end

  -- G3: Режим разгрузки (Заморожено > 30g)
  if frozen.isUnloadMode then
    if contextMode == "gaps" then
      return false, "UNLOAD_GAPS", string.format(
        "Режим разгрузки: заморожено %s > лимита %s — сначала разморозь сток!",
        fmtPlain(frozen.totalCopper), fmtPlain(frozen.limitCopper)
      ), fs, frozen, dStop
    elseif contextMode == "sniper" then
      if (costCopper or 0) > 20000 then
        return false, "UNLOAD_DEAL_CAP", "Режим разгрузки: сделка в «Скальпинге» не должна превышать 2g!", fs, frozen, dStop
      end
      if (frozen.unloadSpentToday + (costCopper or 0)) > frozen.unloadLimitToday then
        return false, "UNLOAD_DAY_CAP", string.format(
          "Режим разгрузки: дневной лимит 10g исчерпан (потрачено %s, осталось %s до 04:00)!",
          fmtPlain(frozen.unloadSpentToday), fmtPlain(frozen.unloadRemainToday)
        ), fs, frozen, dStop
      end
      local rate = (itemMeta and tonumber(itemMeta.rate)) or 0
      if rate > 0 and rate < 60 then
        return false, "UNLOAD_RATE", string.format("Режим разгрузки: разрешены только товары с выкупом >= 60%% (тут %d%%).", rate), fs, frozen, dStop
      end
    end
  end

  -- G2: Лимит позиции (для новых закупок в Скупке и Скальпинге)
  if contextMode == "gaps" or contextMode == "sniper" then
    local cash = (GetMoney and GetMoney()) or 0
    local caps = RG.ComputePositionCaps(db, cash, frozen)
    if (qty or 0) > caps.maxQty then
      return false, "QTY_CAP", string.format("Лимит количества: не более %d шт за сделку!", caps.maxQty), fs, frozen, dStop
    end
    if caps.maxCost > 0 and (costCopper or 0) > caps.maxCost then
      return false, "POS_CAP", string.format(
        "Лимит позиции: %s > макс. %s (min(25%% налички, 6g))!",
        fmtPlain(costCopper), fmtPlain(caps.maxCost)
      ), fs, frozen, dStop
    end
  end

  return true, nil, nil, fs, frozen, dStop
end

-- ==================== G6: АНТИ-CHURN (ОТМЕНА ЛОТА) ====================

function RG.CanCancelLot(lot, minMarketPrice, db)
  if not lot or lot.status ~= 0 then
    return false, "Лот уже продан или неактивен.", 0
  end
  local now = time()
  local ageHours = nil

  -- 1. Точное время выставления из нашей записи
  local postedAt = lot.postedAt
  if (not postedAt) and db and db.lotPostTimes and lot.auctionID then
    postedAt = db.lotPostTimes[lot.auctionID]
  end
  if postedAt and postedAt > 0 and now >= postedAt then
    ageHours = (now - postedAt) / 3600.0
  end

  -- 2. Оценка возраста по оставшемуся времени (timeLeftSeconds)
  if ageHours == nil then
    local rem = tonumber(lot.timeLeftSeconds)
    if rem and rem > 0 then
      if rem <= 7200 then
        -- 2-часовой лот (или конец 8ч/24ч) -> если выставлялся на 2ч, возраст < 2ч
        local inferredDur = (lot.durationSec and lot.durationSec > 0) and lot.durationSec or 7200
        ageHours = math.max(0, (inferredDur - rem) / 3600.0)
      elseif rem <= 28800 then
        ageHours = math.max(0, (28800 - rem) / 3600.0)
      else
        ageHours = math.max(0, (86400 - rem) / 3600.0)
      end
    else
      ageHours = 0
    end
  end

  local myPrice = tonumber(lot.price) or 0
  local minP = tonumber(minMarketPrice) or 0
  local overMarket = (minP > 0) and (myPrice > math.floor(minP * 1.15 + 0.5)) or false

  if ageHours >= 6.0 and overMarket then
    return true, string.format("Можно снять: возраст %.1fч (>=6ч) и цена > +15%% от рынка.", ageHours), ageHours
  end

  local detail
  if ageHours < 6.0 then
    detail = string.format("Возраст лота ~%.1fч (нужно >6ч) — отмена сожжёт депозит, жди или выкупи хвост!", ageHours)
  else
    detail = "Твоя цена в пределах +15% от минимума рынка — отмена сожжёт депозит, жди или выкупи хвост!"
  end
  return false, "Отмена сожжёт депозит — жди или выкупи хвост.\n" .. detail, ageHours
end

-- ==================== G7: МОДАЛКА ПОДТВЕРЖДЕНИЯ ПОКУПКИ ====================

local buyModal = nil

function RG.OpenBuyConfirmModal(info, db, onConfirm)
  if not buyModal then
    buyModal = CreateFrame("Frame", "GapScannerBuyConfirmModal", UIParent, "BackdropTemplate")
    buyModal:SetSize(410, 260)
    buyModal:SetPoint("CENTER")
    buyModal:SetFrameStrata("FULLSCREEN_DIALOG")
    buyModal:SetBackdrop(BACKDROP_MODAL)
    buyModal:SetBackdropColor(0.05, 0.08, 0.12, 0.98)
    buyModal:SetBackdropBorderColor(0.0, 0.85, 1.0, 1.0)
    buyModal:EnableMouse(true)
    buyModal:SetMovable(true)
    buyModal:RegisterForDrag("LeftButton")
    buyModal:SetScript("OnDragStart", buyModal.StartMoving)
    buyModal:SetScript("OnDragStop", buyModal.StopMovingOrSizing)
    buyModal:Hide()

    buyModal.title = buyModal:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    buyModal.title:SetPoint("TOPLEFT", 14, -12)
    buyModal.title:SetText("|cff00e5ffПодтверждение покупки|r")

    buyModal.body = buyModal:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    buyModal.body:SetPoint("TOPLEFT", 14, -40)
    buyModal.body:SetPoint("TOPRIGHT", -14, -40)
    buyModal.body:SetJustifyH("LEFT")
    buyModal.body:SetSpacing(4)

    buyModal.skipCb = CreateFrame("CheckButton", nil, buyModal, "UICheckButtonTemplate")
    buyModal.skipCb:SetSize(22, 22)
    buyModal.skipCb:SetPoint("BOTTOMLEFT", 12, 48)
    buyModal.skipLbl = buyModal.skipCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    buyModal.skipLbl:SetPoint("LEFT", buyModal.skipCb, "RIGHT", 4, 0)
    buyModal.skipLbl:SetText("Не показывать для ящиков (деп 1c)")

    buyModal.okBtn = makeBtn(buyModal, 180, 30, "Подтвердить покупку", 0.08, 0.48, 0.30)
    buyModal.okBtn:SetPoint("BOTTOMLEFT", 14, 12)

    buyModal.cancelBtn = makeBtn(buyModal, 110, 30, "Отмена", 0.36, 0.14, 0.16)
    buyModal.cancelBtn:SetPoint("BOTTOMRIGHT", -14, 12)
    buyModal.cancelBtn:SetScript("OnClick", function() buyModal:Hide() end)
  end

  local cash = (GetMoney and GetMoney()) or 1
  local cost = tonumber(info.cost) or 0
  local cashPct = math.min(100, math.floor((cost / math.max(1, cash)) * 100 + 0.5))
  local frozenBefore = tonumber(info.frozenBefore) or 0
  local frozenAfter = frozenBefore + cost
  local freezeLimit = tonumber(info.freezeLimit) or 300000
  local frozenPct = math.floor((frozenAfter / math.max(1, freezeLimit)) * 100 + 0.5)
  local dep = tonumber(info.deposit) or 0
  local durLabel = info.durLabel or "8ч"

  local lines = {
    string.format("Товар: |cffffffff%s|r  (%d шт на |cffffd100%s|r)", info.name or "?", info.qty or 1, fmtPlain(cost)),
    string.format("Доля от налички: |cff38bdf8%d%%|r (налички: %s)", cashPct, fmtPlain(cash)),
    string.format("Заморозка после покупки: |cfffbbf24%s|r -> |cffffffff%s|r (%d%% от лимита %s)",
      fmtPlain(frozenBefore), fmtPlain(frozenAfter), frozenPct, fmtPlain(freezeLimit)),
    string.format("Депозит на %s (%d шт): |cffcbd5e1%s|r", durLabel, info.qty or 1, fmtPlain(dep)),
  }
  if (info.loss3d or 0) > 0 then
    table.insert(lines, string.format("|cffff6b6bУбыток по этому товару за 3д: -%s!|r", fmtPlain(info.loss3d)))
  end
  if (info.lastStockAgeH or 0) > 0 then
    table.insert(lines, string.format("|cfffbbf24Возраст открытого стока этого товара: %.1fч|r", info.lastStockAgeH))
  end

  buyModal.body:SetText(table.concat(lines, "\n"))
  buyModal.skipCb:SetChecked(db and db.skipBuyConfirmCrates and true or false)
  buyModal.skipCb:SetScript("OnClick", function(self)
    if db then db.skipBuyConfirmCrates = self:GetChecked() and true or false end
  end)
  buyModal.okBtn:SetScript("OnClick", function()
    buyModal:Hide()
    if onConfirm then onConfirm() end
  end)
  buyModal:Show()
end

-- ==================== G4: ДВОЙНОЕ ПОДТВЕРЖДЕНИЕ ОБХОДА ДНЕВНОГО СТОПА ====================

local bypassModal = nil

function RG.OpenDailyStopBypassModal(db, dailyStats, onBypassed)
  if not bypassModal then
    bypassModal = CreateFrame("Frame", "GapScannerDailyStopModal", UIParent, "BackdropTemplate")
    bypassModal:SetSize(440, 210)
    bypassModal:SetPoint("CENTER")
    bypassModal:SetFrameStrata("FULLSCREEN_DIALOG")
    bypassModal:SetBackdrop(BACKDROP_MODAL)
    bypassModal:SetBackdropColor(0.10, 0.04, 0.05, 0.98)
    bypassModal:SetBackdropBorderColor(1.0, 0.30, 0.30, 1.0)
    bypassModal:EnableMouse(true)
    bypassModal:Hide()

    bypassModal.title = bypassModal:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    bypassModal.title:SetPoint("TOPLEFT", 14, -12)
    bypassModal.title:SetText("|cffff4d4dДНЕВНОЙ СТОП-ЛОСС АКТИВЕН|r")

    bypassModal.body = bypassModal:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bypassModal.body:SetPoint("TOPLEFT", 14, -40)
    bypassModal.body:SetPoint("TOPRIGHT", -14, -40)
    bypassModal.body:SetJustifyH("LEFT")
    bypassModal.body:SetSpacing(3)

    bypassModal.cb = CreateFrame("CheckButton", nil, bypassModal, "UICheckButtonTemplate")
    bypassModal.cb:SetSize(22, 22)
    bypassModal.cb:SetPoint("BOTTOMLEFT", 12, 54)
    bypassModal.cbLbl = bypassModal.cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bypassModal.cbLbl:SetPoint("LEFT", bypassModal.cb, "RIGHT", 4, 0)
    bypassModal.cbLbl:SetText("|cffffd100Шаг 1: подтверждаю ручной обход лимита на сегодня|r")

    bypassModal.okBtn = makeBtn(bypassModal, 310, 28, "Я осознаю, что нарушаю дневной лимит убытков", 0.55, 0.14, 0.14)
    bypassModal.okBtn:SetPoint("BOTTOMLEFT", 14, 14)

    bypassModal.cancelBtn = makeBtn(bypassModal, 94, 28, "Закрыть", 0.16, 0.22, 0.30)
    bypassModal.cancelBtn:SetPoint("BOTTOMRIGHT", -14, 14)
    bypassModal.cancelBtn:SetScript("OnClick", function() bypassModal:Hide() end)
  end

  local ds = dailyStats or RG.ComputeFIFOState(db).daily
  local lim = (db and tonumber(db.dailyStopLossGold)) or 3
  bypassModal.body:SetText(string.format(
    "Сегодняшний итог: |cffff6b6b%s|r (лимит остановки: -%dg).\nПокупки заблокированы во всех вкладках до 04:00, чтобы защитить твой банк от тильта.\nЕсли всё же хочешь снять блок — поставь галочку и нажми кнопку ниже:",
    fmtSigned(ds.realPnl), lim
  ))
  bypassModal.cb:SetChecked(false)
  bypassModal.okBtn:Disable()
  bypassModal.cb:SetScript("OnClick", function(self)
    if self:GetChecked() then bypassModal.okBtn:Enable() else bypassModal.okBtn:Disable() end
  end)
  bypassModal.okBtn:SetScript("OnClick", function()
    if not bypassModal.cb:GetChecked() then return end
    if db then db.dailyStopBypassDay = ds.dayKey end
    bypassModal:Hide()
    if onBypassed then onBypassed() end
  end)
  bypassModal:Show()
end

-- ==================== ОКНО НАСТРОЕК ЛИМИТОВ И СТОП-ЛИСТА 48ч ====================

local settingsModal = nil
local stopRows = {}

function RG.OpenSettingsModal(db, host, onChanged)
  if not settingsModal then
    settingsModal = CreateFrame("Frame", "GapScannerLimitsModal", UIParent, "BackdropTemplate")
    settingsModal:SetSize(480, 492)
    settingsModal:SetPoint("CENTER")
    settingsModal:SetFrameStrata("DIALOG")
    settingsModal:SetBackdrop(BACKDROP_MODAL)
    settingsModal:SetBackdropColor(0.05, 0.08, 0.12, 0.98)
    settingsModal:SetBackdropBorderColor(0.0, 0.85, 1.0, 1.0)
    settingsModal:EnableMouse(true)
    settingsModal:SetMovable(true)
    settingsModal:RegisterForDrag("LeftButton")
    settingsModal:SetScript("OnDragStart", settingsModal.StartMoving)
    settingsModal:SetScript("OnDragStop", settingsModal.StopMovingOrSizing)
    settingsModal:Hide()

    local ttl = settingsModal:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    ttl:SetPoint("TOPLEFT", 14, -12)
    ttl:SetText("|cff00e5ffНастройки дисциплины и стоп-лист 48ч (v0.4)|r")

    local closeBtn = makeBtn(settingsModal, 24, 24, "X", 0.36, 0.14, 0.14)
    closeBtn:SetPoint("TOPRIGHT", -10, -10)
    closeBtn:SetScript("OnClick", function() settingsModal:Hide() end)

    local function addRow(y, label, initVal)
      local l = settingsModal:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      l:SetPoint("TOPLEFT", 16, y)
      l:SetText(label)
      local inp = makeInput(settingsModal, 54, 22, initVal)
      inp:SetPoint("TOPRIGHT", -16, y + 4)
      return inp
    end

    settingsModal.freezeInp = addRow(-46, "Лимит замороженного стока (g, Режим разгрузки > лимита):", "30")
    settingsModal.stopInp   = addRow(-74, "Дневной стоп-лосс (g, блок покупок до 04:00):", "3")
    settingsModal.wlMaxInp  = addRow(-102, "Потолок списка «Скальпинг» (25..40 шт):", "25")
    settingsModal.scalpInp  = addRow(-130, "Интервал «Скальпинга» (сек, 5..60):", "15")

    settingsModal.autoDurCb = CreateFrame("CheckButton", nil, settingsModal, "UICheckButtonTemplate")
    settingsModal.autoDurCb:SetSize(22, 22)
    settingsModal.autoDurCb:SetPoint("TOPLEFT", 12, -158)
    local lDur = settingsModal.autoDurCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lDur:SetPoint("LEFT", settingsModal.autoDurCb, "RIGHT", 4, 0)
    lDur:SetText("Авто-срок: ящики/задания (1c) -> 24ч, остальные -> 8ч")

    settingsModal.skipCratesCb = CreateFrame("CheckButton", nil, settingsModal, "UICheckButtonTemplate")
    settingsModal.skipCratesCb:SetSize(22, 22)
    settingsModal.skipCratesCb:SetPoint("TOPLEFT", 12, -184)
    local lCr = settingsModal.skipCratesCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lCr:SetPoint("LEFT", settingsModal.skipCratesCb, "RIGHT", 4, 0)
    lCr:SetText("Не показывать подтверждение покупки для ящиков (деп 1c)")

    settingsModal.softModeCb = CreateFrame("CheckButton", nil, settingsModal, "UICheckButtonTemplate")
    settingsModal.softModeCb:SetSize(22, 22)
    settingsModal.softModeCb:SetPoint("TOPLEFT", 12, -210)
    local lSoft = settingsModal.softModeCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lSoft:SetPoint("LEFT", settingsModal.softModeCb, "RIGHT", 4, 0)
    lSoft:SetText("|cff34d399Мягкий режим (только подсказки, не блокировать кнопки)|r")

    settingsModal.saveBtn = makeBtn(settingsModal, 160, 26, "Сохранить лимиты", 0.08, 0.48, 0.30)
    settingsModal.saveBtn:SetPoint("TOPLEFT", 14, -242)

    local slHdr = settingsModal:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    slHdr:SetPoint("TOPLEFT", 14, -280)
    slHdr:SetText("|cffff7849Стоп-лист 48ч (2 минуса подряд или сток >24ч):|r")

    local sf = CreateFrame("ScrollFrame", nil, settingsModal, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 14, -302)
    sf:SetPoint("BOTTOMRIGHT", -32, 14)
    local sc = CreateFrame("Frame", nil, sf)
    sc:SetWidth(420)
    sc:SetHeight(1)
    sf:SetScrollChild(sc)
    settingsModal.sc = sc

    settingsModal.emptyLbl = settingsModal:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    settingsModal.emptyLbl:SetPoint("TOPLEFT", 18, -312)
    settingsModal.emptyLbl:SetText("Стоп-лист пуст — все товары доступны!")
  end

  local fs = RG.ComputeFIFOState(db)
  local frozen = RG.ComputeFrozenStock(db, host, fs)
  RG.SyncStopList(db, fs, frozen)

  settingsModal.freezeInp:SetText(tostring(db.freezeLimitGold or 30))
  settingsModal.stopInp:SetText(tostring(db.dailyStopLossGold or 3))
  settingsModal.wlMaxInp:SetText(tostring(db.watchlistMax or 25))
  settingsModal.scalpInp:SetText(tostring(db.scalpIntervalSec or db.sniperInterval or 15))
  settingsModal.autoDurCb:SetChecked(db.sellDurationAuto ~= false)
  settingsModal.skipCratesCb:SetChecked(db.skipBuyConfirmCrates and true or false)
  settingsModal.softModeCb:SetChecked(db.softMode ~= false)

  settingsModal.saveBtn:SetScript("OnClick", function()
    local f = tonumber(settingsModal.freezeInp:GetText())
    if f and f >= 5 then db.freezeLimitGold = math.floor(f) end
    local s = tonumber(settingsModal.stopInp:GetText())
    if s and s >= 1 then db.dailyStopLossGold = s end
    local w = tonumber(settingsModal.wlMaxInp:GetText())
    if w and w >= 10 then db.watchlistMax = math.min(40, math.floor(w)) end
    local iv = tonumber(settingsModal.scalpInp:GetText())
    if iv and iv >= 5 then
      local cl = math.min(60, math.floor(iv))
      db.scalpIntervalSec = cl
      db.sniperInterval = cl
    end
    db.sellDurationAuto = settingsModal.autoDurCb:GetChecked() and true or false
    db.skipBuyConfirmCrates = settingsModal.skipCratesCb:GetChecked() and true or false
    db.softMode = settingsModal.softModeCb:GetChecked() and true or false
    if onChanged then onChanged() end
    settingsModal:Hide()
  end)

  -- Отрисовка стоп-листа
  local list = {}
  local now = time()
  for iid, rec in pairs(db.stopList or {}) do
    if type(rec) == "table" and (tonumber(rec.untilTs) or 0) > now then
      local nm = (host and host.getItemName and host.getItemName(iid)) or ("#" .. tostring(iid))
      table.insert(list, { id = iid, name = nm, reason = rec.reason or "Стоп 48ч", remH = (rec.untilTs - now) / 3600.0 })
    end
  end
  table.sort(list, function(a, b) return a.remH > b.remH end)

  settingsModal.sc:SetHeight(math.max(1, #list * 28 + 4))
  if #list == 0 then settingsModal.emptyLbl:Show() else settingsModal.emptyLbl:Hide() end

  for i, it in ipairs(list) do
    local row = stopRows[i]
    if not row then
      row = CreateFrame("Frame", nil, settingsModal.sc, "BackdropTemplate")
      row:SetHeight(24)
      row:SetBackdrop(BACKDROP_MODAL)
      row:SetBackdropColor(0.10, 0.06, 0.08, 0.9)
      row:SetBackdropBorderColor(0.40, 0.16, 0.18, 0.8)
      row.txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.txt:SetPoint("LEFT", 6, 0)
      row.txt:SetPoint("RIGHT", -78, 0)
      row.txt:SetJustifyH("LEFT")
      row.btn = makeBtn(row, 68, 20, "Разбанить", 0.14, 0.34, 0.24)
      row.btn:SetPoint("RIGHT", -4, 0)
      stopRows[i] = row
    end
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", settingsModal.sc, "TOPLEFT", 0, -(i - 1) * 28)
    row:SetPoint("TOPRIGHT", settingsModal.sc, "TOPRIGHT", -2, -(i - 1) * 28)
    row.txt:SetText(string.format("|cffffffff%s|r |cffff8a65(%s • %.0fч)|r", it.name, it.reason, it.remH))
    row.btn:SetScript("OnClick", function()
      RG.UnbanItem(db, it.id)
      if onChanged then onChanged() end
      RG.OpenSettingsModal(db, host, onChanged)
    end)
    row:Show()
  end
  for i = #list + 1, #stopRows do
    stopRows[i]:Hide()
  end

  settingsModal:Show()
end

function RG.HideModals()
  if buyModal then buyModal:Hide() end
  if bypassModal then bypassModal:Hide() end
  if settingsModal then settingsModal:Hide() end
end
