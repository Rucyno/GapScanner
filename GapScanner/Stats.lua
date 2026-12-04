local ADDON_NAME, NS = ...

NS.Stats = {}
local Stats = NS.Stats

-- Защитное чтение gross (наследие v0.1: в старых строках ledger gross хранил qty)
local function SafeGross(rec)
  local qty = tonumber(rec.qty) or 0
  local total = tonumber(rec.total) or 0
  local fee = tonumber(rec.fee) or 0
  local g = tonumber(rec.gross) or 0
  if g < qty or g < total then
    return total + fee
  end
  return g
end

-- Строит честную статистику по GapScannerDB.ledger за выбранный период (days = 1 | 7 | nil = всё время).
-- Разделяет продажи на 2 списка:
--   1) flips — купленные на ауке и перепроданные (честный FIFO + fallback на известную цену покупки)
--   2) farmed — нафармленные и проданные без покупки
function Stats.Compute(ledger, periodDays, getKnownBuyPriceFn, customCutoff)
  local now = time()
  local cutoff = 0
  if customCutoff and customCutoff > 0 then
    cutoff = customCutoff
  elseif periodDays == "today" and NS.RiskGuard and NS.RiskGuard.GetTradingDayStart then
    cutoff = NS.RiskGuard.GetTradingDayStart(now)
  elseif type(periodDays) == "number" and periodDays > 0 then
    cutoff = now - periodDays * 86400
  end

  -- 1. Фильтруем случайные дубли почты из старых версий (одинаковые name+qty+total в окне 3 сек)
  local clean = {}
  local lastSig = nil
  local lastTs = 0
  for _, rec in ipairs(ledger or {}) do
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

  -- Сортируем по времени (старые -> новые) для честного FIFO
  table.sort(clean, function(a, b)
    return (a.ts or 0) < (b.ts or 0)
  end)

  local fifoQueues = {} -- [key] = { { qty = n, unit = copper }, ... }
  local function ItemKey(rec)
    if rec.id and rec.id > 0 then
      return "id:" .. tostring(rec.id)
    end
    return "nm:" .. tostring(rec.name or "?")
  end

  local flipRows = {}
  local farmRows = {}
  local burnedRows = {}

  local totals = {
    periodDays = periodDays,
    boughtTotal = 0,
    boughtQty = 0,
    flipSoldTotal = 0,
    flipCostTotal = 0,
    flipEarned = 0,     -- сумма по плюсовым флипам («заработано»)
    flipWasted = 0,     -- сумма убытков по минусовым флипам («потрачено зря», положительное число)
    flipNetPnl = 0,     -- итог флипов до сгоревших депозитов (flipEarned - flipWasted)
    flipCount = 0,
    farmSoldTotal = 0,
    farmQty = 0,
    farmCount = 0,
    postDeposits = 0,
    postCount = 0,
    burnedDeposits = 0, -- реально сгоревшие депозиты (отмены + истёкшие лоты)
    burnedCount = 0,
    realFlipNetPnl = 0, -- честный чистый итог флипов (flipNetPnl - burnedDeposits)
  }

  for _, rec in ipairs(clean) do
    local key = ItemKey(rec)
    local ts = rec.ts or 0
    local inWindow = (ts >= cutoff)
    local qty = tonumber(rec.qty) or 0
    local price = tonumber(rec.price) or 0
    local total = tonumber(rec.total) or (qty * price)

    if rec.t == "buy" and qty > 0 and price > 0 then
      fifoQueues[key] = fifoQueues[key] or {}
      table.insert(fifoQueues[key], { qty = qty, unit = price })
      if inWindow then
        totals.boughtTotal = totals.boughtTotal + total
        totals.boughtQty = totals.boughtQty + qty
      end

    elseif rec.t == "post" then
      if inWindow then
        totals.postCount = totals.postCount + 1
        totals.postDeposits = totals.postDeposits + (tonumber(rec.dep) or 0)
      end

    elseif rec.t == "dep_loss" then
      local lostDep = tonumber(rec.dep) or 0
      if inWindow and lostDep > 0 then
        totals.burnedCount = totals.burnedCount + 1
        totals.burnedDeposits = totals.burnedDeposits + lostDep
        table.insert(burnedRows, {
          id = rec.id or 0,
          name = (rec.name and rec.name ~= "") and rec.name or ("Предмет #" .. tostring(rec.id or 0)),
          qty = qty,
          dep = lostDep,
          reason = rec.reason or "expired",
          ts = ts,
        })
      end

    elseif rec.t == "sell" and qty > 0 and total > 0 then
      local sellUnit = math.floor(total / qty + 0.5)
      local q = fifoQueues[key]

      -- Списываем из FIFO-очереди покупок
      local matchedQty = 0
      local matchedCost = 0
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

      -- Если FIFO пуст, но предмет покупался ранее (например, есть в buyHistory / TSM avgBuy)
      local fallbackBuyUnit = nil
      if matchedQty == 0 and getKnownBuyPriceFn and rec.id and rec.id > 0 then
        local kb = getKnownBuyPriceFn(rec.id)
        if kb and kb > 0 then
          fallbackBuyUnit = kb
        end
      end

      if inWindow then
        if matchedQty > 0 or fallbackBuyUnit then
          local costTotal = (matchedQty > 0)
            and (matchedCost + (qty - matchedQty) * math.floor(matchedCost / matchedQty + 0.5))
            or (qty * fallbackBuyUnit)
          local avgBuyUnit = math.floor(costTotal / qty + 0.5)
          local pnl = total - costTotal
          local pnlPerUnit = math.floor(pnl / qty)

          totals.flipCount = totals.flipCount + 1
          totals.flipSoldTotal = totals.flipSoldTotal + total
          totals.flipCostTotal = totals.flipCostTotal + costTotal
          totals.flipNetPnl = totals.flipNetPnl + pnl
          if pnl >= 0 then
            totals.flipEarned = totals.flipEarned + pnl
          else
            totals.flipWasted = totals.flipWasted + math.abs(pnl)
          end

          table.insert(flipRows, {
            id = rec.id or 0,
            name = (rec.name and rec.name ~= "") and rec.name or ("Предмет #" .. tostring(rec.id or 0)),
            qty = qty,
            buyUnit = avgBuyUnit,
            sellUnit = sellUnit,
            costTotal = costTotal,
            sellTotal = total,
            pnl = pnl,
            pnlPerUnit = pnlPerUnit,
            ts = ts,
            isFlip = true,
          })
        else
          totals.farmCount = totals.farmCount + 1
          totals.farmQty = totals.farmQty + qty
          totals.farmSoldTotal = totals.farmSoldTotal + total

          table.insert(farmRows, {
            id = rec.id or 0,
            name = (rec.name and rec.name ~= "") and rec.name or ("Предмет #" .. tostring(rec.id or 0)),
            qty = qty,
            buyUnit = 0,
            sellUnit = sellUnit,
            costTotal = 0,
            sellTotal = total,
            pnl = total,
            pnlPerUnit = sellUnit,
            ts = ts,
            isFlip = false,
          })
        end
      end
    end
  end

  totals.realFlipNetPnl = totals.flipNetPnl - totals.burnedDeposits

  -- Короткий дайджест: лучший флип, главный провал, лучший товар по суммарной прибыли и винрейт
  local bestFlip = nil
  local worstFlip = nil
  local winCount = 0
  local byItem = {}
  for _, r in ipairs(flipRows) do
    if r.pnl >= 0 then
      winCount = winCount + 1
      if (not bestFlip) or r.pnl > bestFlip.pnl then
        bestFlip = r
      end
    else
      if (not worstFlip) or r.pnl < worstFlip.pnl then
        worstFlip = r
      end
    end
    local nm = r.name or "?"
    byItem[nm] = (byItem[nm] or 0) + (r.pnl or 0)
  end

  local topItemName, topItemPnl = nil, nil
  for nm, sumPnl in pairs(byItem) do
    if (not topItemPnl) or sumPnl > topItemPnl then
      topItemName = nm
      topItemPnl = sumPnl
    end
  end

  local winRatePct = (#flipRows > 0) and math.floor((winCount / #flipRows) * 100 + 0.5) or 0
  local digest = {
    bestFlip = bestFlip,
    worstFlip = worstFlip,
    winCount = winCount,
    totalFlips = #flipRows,
    winRatePct = winRatePct,
    topItemName = topItemName,
    topItemPnl = topItemPnl or 0,
  }

  -- Самые свежие сделки сверху
  table.sort(flipRows, function(a, b) return a.ts > b.ts end)
  table.sort(farmRows, function(a, b) return a.ts > b.ts end)
  table.sort(burnedRows, function(a, b) return a.ts > b.ts end)

  return {
    totals = totals,
    digest = digest,
    flips = flipRows,
    farmed = farmRows,
    burned = burnedRows,
  }
end

local MONTH_NAMES_RU = {
  "Янв", "Фев", "Мар", "Апр", "Май", "Июн",
  "Июл", "Авг", "Сен", "Окт", "Ноя", "Дек",
}

-- Группирует сделки в столбики для динамического графика:
-- mode = "hours" (последние 24ч, шаг 2ч = 12 бакетов)
--      | "days"  (последние 14 дней = 14 бакетов)
--      | "weeks" (последние 8 недель = 8 бакетов)
--      | "months"(последние 6 месяцев = 6 бакетов)
function Stats.BuildChartBuckets(ledger, mode, getKnownBuyPriceFn)
  local now = time()
  local spanDays = nil
  if mode == "hours" then
    spanDays = 2
  elseif mode == "days" then
    spanDays = 16
  elseif mode == "weeks" then
    spanDays = 60
  else
    spanDays = 200
  end

  local model = Stats.Compute(ledger, spanDays, getKnownBuyPriceFn)
  local buckets = {}
  local bucketMap = {}

  if mode == "hours" then
    -- 12 бакетов по 2 часа (последние 24 часа)
    local curSlot = math.floor(now / 7200)
    for i = 11, 0, -1 do
      local slot = curSlot - i
      local slotTs = slot * 7200
      local b = {
        key = slot,
        label = date("%H", slotTs),
        title = date("%d.%m %H:00–", slotTs) .. date("%H:00", slotTs + 7200),
        flipNet = 0,
        farmTotal = 0,
        burnedDep = 0,
        dealsCount = 0,
      }
      table.insert(buckets, b)
      bucketMap[slot] = b
    end
  elseif mode == "days" then
    -- 14 последних дней
    local tNow = date("*t", now)
    tNow.hour, tNow.min, tNow.sec = 12, 0, 0
    local noonToday = time(tNow)
    for i = 13, 0, -1 do
      local dayTs = noonToday - i * 86400
      local key = date("%Y-%m-%d", dayTs)
      local b = {
        key = key,
        label = date("%d", dayTs),
        title = date("%d.%m.%Y", dayTs),
        flipNet = 0,
        farmTotal = 0,
        burnedDep = 0,
        dealsCount = 0,
      }
      table.insert(buckets, b)
      bucketMap[key] = b
    end
  elseif mode == "weeks" then
    -- 8 последних недель (по 7 дней назад от сегодня)
    local tNow = date("*t", now)
    tNow.hour, tNow.min, tNow.sec = 23, 59, 59
    local endToday = time(tNow)
    for i = 7, 0, -1 do
      local wEnd = endToday - i * 7 * 86400
      local wStart = wEnd - 7 * 86400 + 1
      local key = 8 - i
      local b = {
        key = key,
        startTs = wStart,
        endTs = wEnd,
        label = "Н" .. tostring(key),
        title = date("%d.%m", wStart) .. " – " .. date("%d.%m", wEnd),
        flipNet = 0,
        farmTotal = 0,
        burnedDep = 0,
        dealsCount = 0,
      }
      table.insert(buckets, b)
      bucketMap[key] = b
    end
  else
    -- 6 последних месяцев
    local tNow = date("*t", now)
    local curY, curM = tNow.year, tNow.month
    for i = 5, 0, -1 do
      local m = curM - i
      local y = curY
      while m <= 0 do
        m = m + 12
        y = y - 1
      end
      local key = string.format("%04d-%02d", y, m)
      local b = {
        key = key,
        label = MONTH_NAMES_RU[m] or tostring(m),
        title = (MONTH_NAMES_RU[m] or tostring(m)) .. " " .. tostring(y),
        flipNet = 0,
        farmTotal = 0,
        burnedDep = 0,
        dealsCount = 0,
      }
      table.insert(buckets, b)
      bucketMap[key] = b
    end
  end

  local function FindBucket(ts)
    if not ts or ts <= 0 then return nil end
    if mode == "hours" then
      return bucketMap[math.floor(ts / 7200)]
    elseif mode == "days" then
      return bucketMap[date("%Y-%m-%d", ts)]
    elseif mode == "weeks" then
      for _, b in ipairs(buckets) do
        if ts >= b.startTs and ts <= b.endTs then return b end
      end
      return nil
    else
      return bucketMap[date("%Y-%m", ts)]
    end
  end

  for _, r in ipairs(model.flips or {}) do
    local b = FindBucket(r.ts)
    if b then
      b.flipNet = b.flipNet + (r.pnl or 0)
      b.dealsCount = b.dealsCount + 1
    end
  end
  for _, r in ipairs(model.farmed or {}) do
    local b = FindBucket(r.ts)
    if b then
      b.farmTotal = b.farmTotal + (r.sellTotal or 0)
      b.dealsCount = b.dealsCount + 1
    end
  end
  for _, r in ipairs(model.burned or {}) do
    local b = FindBucket(r.ts)
    if b then
      b.burnedDep = b.burnedDep + (r.dep or 0)
      b.flipNet = b.flipNet - (r.dep or 0)
    end
  end

  return buckets
end

-- B1: Потолок и ориентир цены по СВОЕЙ истории продаж за последние days дней (по умолчанию 14).
-- itemKey может быть числовым itemID или строковым ключом ("id:123" / "nm:...").
-- Возвращает { p50 = copper, p80 = copper, units = count } по валовой цене 1 шт (до 5% комиссии).
function Stats.OwnSaleStats(ledger, itemKey, days)
  local spanDays = (days and days > 0) and days or 14
  local now = time()
  local cutoff = now - spanDays * 86400
  local targetId = (type(itemKey) == "number") and itemKey or nil
  local targetStr = (type(itemKey) == "string") and itemKey or nil

  local samples = {}
  local totalUnits = 0
  local lastSig = nil
  local lastTs = 0

  for _, rec in ipairs(ledger or {}) do
    if type(rec) == "table" and rec.t == "sell" and (rec.ts or 0) >= cutoff then
      local sig = string.format("%s:%s:%d:%d", tostring(rec.t), tostring(rec.name or rec.id or ""), tonumber(rec.qty) or 0, tonumber(rec.total) or 0)
      if not (sig == lastSig and math.abs((rec.ts or 0) - lastTs) <= 3) then
        lastSig = sig
        lastTs = rec.ts or 0
        local matched = false
        if targetId and rec.id and rec.id == targetId then
          matched = true
        elseif targetStr then
          local rk = (rec.id and rec.id > 0) and ("id:" .. tostring(rec.id)) or ("nm:" .. tostring(rec.name or "?"))
          matched = (rk == targetStr)
        end
        if matched then
          local qty = tonumber(rec.qty) or 0
          local gross = SafeGross(rec)
          if qty > 0 and gross > 0 then
            -- В ledger для t=="sell" записана ЧИСТАЯ выручка с почты (уже после 5% комиссии АН).
            -- Восстанавливаем реальную цену выставления на аукционе (/ 0.95), чтобы не вычитать 5% дважды!
            local unitNet = gross / qty
            local unitListPrice = math.floor(unitNet / 0.95 + 0.5)
            table.insert(samples, { unit = unitListPrice, qty = qty })
            totalUnits = totalUnits + qty
          end
        end
      end
    end
  end

  if totalUnits <= 0 then
    return { p50 = 0, p80 = 0, units = 0 }
  end

  table.sort(samples, function(a, b) return a.unit < b.unit end)

  local p50, p80 = 0, 0
  local t50 = totalUnits * 0.50
  local t80 = totalUnits * 0.80
  local acc = 0
  for _, s in ipairs(samples) do
    acc = acc + s.qty
    if p50 == 0 and acc >= t50 then p50 = s.unit end
    if p80 == 0 and acc >= t80 then p80 = s.unit end
  end
  if p50 == 0 then p50 = samples[#samples].unit end
  if p80 == 0 then p80 = samples[#samples].unit end

  return { p50 = p50, p80 = p80, units = totalUnits }
end

-- B5: Сумма и количество сожжённых депозитов (dep_loss) по конкретному itemID за последние days дней (по умолчанию 7).
function Stats.ItemBurnedDeposits(ledger, itemID, days)
  if not itemID or itemID <= 0 then return 0, 0 end
  local spanDays = (days and days > 0) and days or 7
  local cutoff = time() - spanDays * 86400
  local sumDep = 0
  local cnt = 0
  for _, rec in ipairs(ledger or {}) do
    if type(rec) == "table" and rec.t == "dep_loss" and rec.id == itemID and (rec.ts or 0) >= cutoff then
      local d = tonumber(rec.dep) or 0
      if d > 0 then
        sumDep = sumDep + d
        cnt = cnt + 1
      end
    end
  end
  return sumDep, cnt
end

-- B4: Экспорт журнала сделок в чистый CSV (для Excel / Google Таблиц)
local function CsvEscape(val)
  local s = tostring(val or "")
  if s:find('[,"\r\n]') then
    s = '"' .. s:gsub('"', '""') .. '"'
  end
  return s
end

function Stats.ExportLedgerCSV(ledger)
  local lines = { "ts,type,id,name,qty,price,total,fee,dep,reason" }
  for _, rec in ipairs(ledger or {}) do
    if type(rec) == "table" and rec.t then
      local qty = tonumber(rec.qty) or 0
      local price = tonumber(rec.price) or 0
      local total = tonumber(rec.total) or (qty * price)
      local fee = tonumber(rec.fee) or 0
      local dep = tonumber(rec.dep) or 0
      local tsStr = date("%Y-%m-%d %H:%M:%S", rec.ts or 0)
      table.insert(lines, table.concat({
        CsvEscape(tsStr),
        CsvEscape(rec.t),
        tostring(rec.id or 0),
        CsvEscape(rec.name or ""),
        tostring(qty),
        tostring(price),
        tostring(total),
        tostring(fee),
        tostring(dep),
        CsvEscape(rec.reason or ""),
      }, ","))
    end
  end
  return table.concat(lines, "\n")
end
