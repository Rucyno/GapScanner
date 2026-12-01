-- Trends.lua: вкладка «Тренды» — рыночный календарь по часам (0-23), дням недели (Пн-Вс) и за месяц (30 дн.)
-- Объединяет 2 реальных источника данных:
--   1. Серверная 24/7 база NS.MarketTrends (обновляется фоновым часовым сборщиком из data/auction_tracker.db)
--   2. Личные замеры в игре GapScannerDB.trendLog (копятся автоматически при каждом скане!)

local _, NS = ...

local Trends = {}
NS.Trends = Trends

local BACKDROP_MAIN = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

local DOW_RU = { [1] = "Пн", [2] = "Вт", [3] = "Ср", [4] = "Чт", [5] = "Пт", [6] = "Сб", [7] = "Вс" }

local CAT_DEFS = {
  { key = "all",           label = "Все",           w = 38 },
  { key = "fish",          label = "Рыба",          w = 46 },
  { key = "herbs",         label = "Травы",         w = 50 },
  { key = "consumables",   label = "Фласки/Химия",  w = 94 },
  { key = "ore",           label = "Руда",          w = 44 },
  { key = "crates",        label = "Ящики",         w = 52 },
  { key = "enchant",       label = "Распыл",        w = 56 },
  { key = "cloth_leather", label = "Ткань",         w = 48 },
  { key = "food_buffs",    label = "Еда/Св.",       w = 58 },
}

local FISH_WORDS = {
  "рыб", "лосос", "окун", "тунец", "кальмар", "угр", "угорь", "треск",
  "снеппер", "чернорот", "ночеплав", "солнцечешуй", "омар", "могучерыб",
  "желтохвост", "грязнобрюх", "красножабер", "форел", "шалфейник", "брызгохвост",
  "сельдь", "зубатк", "камбал", "сом", "скумбр",
}

local tState = {
  host = nil,
  cat = "all",          -- "all" | "fish" | "herbs" | "consumables" | "ore" | "crates" | "enchant" | "cloth_leather" | "food_buffs"
  search = "",
  sortMode = "dev",     -- "dev" (откл.%) | "samples" (замеры) | "demand" (спрос) | "price" (цена)
  period = "hours",     -- "hours" (0-23) | "dow" (Пн-Вс) | "month" (30д)
  metric = "price",     -- "price" | "qty"
  selectedId = nil,
  catBtns = {},
  periodBtns = {},
  metricBtns = {},
  rowPool = {},
  chartBars = {},
  mergedCache = {},     -- кэш объединённых трендов для быстрой отрисовки
  catalogSpd = nil,
}

local tRefs = {}
local H = {}

-- ==================== БЕЗОПАСНЫЕ ХЕЛПЕРЫ ====================

function H.GetItemIconSafe(id)
  if C_Item and C_Item.GetItemIconByID then
    return C_Item.GetItemIconByID(id)
  end
  if GetItemIcon then
    return GetItemIcon(id)
  end
  return 134400
end

function H.IsFishName(name)
  if not name then return false end
  local low = string.lower(name)
  for _, kw in ipairs(FISH_WORDS) do
    if string.find(low, kw, 1, true) then
      return true
    end
  end
  return false
end

function H.EnsureCatalogSpd()
  if tState.catalogSpd then return end
  tState.catalogSpd = {}
  if NS.Catalog and NS.Catalog.Categories then
    for _, c in ipairs(NS.Catalog.Categories) do
      for _, it in ipairs(c.items or {}) do
        tState.catalogSpd[it.id] = {
          spd = it.spd or 0,
          rate = it.rate or 0,
          name = it.name,
          cat = (c.key == "food_buffs" and H.IsFishName(it.name)) and "fish" or c.key,
          ref = it.ref or 0,
        }
      end
    end
  end
end

function H.FormatShortMoney(copper)
  copper = tonumber(copper) or 0
  if copper <= 0 then return "0c" end
  if copper >= 10000 then
    return string.format("%.1fg", copper / 10000)
  elseif copper >= 100 then
    return string.format("%ds", math.floor(copper / 100 + 0.5))
  end
  return string.format("%dc", copper)
end

function H.FormatShortQty(q)
  q = tonumber(q) or 0
  if q >= 10000 then
    return string.format("%.0fk", q / 1000)
  elseif q >= 1000 then
    return string.format("%.1fk", q / 1000)
  end
  return tostring(math.floor(q + 0.5))
end

function H.CreateBtn(parent, w, h, label, r, g, b)
  local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
  btn:SetSize(w, h)
  btn:SetBackdrop(BACKDROP_MAIN)
  btn:SetBackdropColor(r, g, b, 0.95)
  btn:SetBackdropBorderColor(0.28, 0.36, 0.46, 1.0)
  btn._br, btn._bg, btn._bb = r, g, b

  local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("CENTER")
  fs:SetText(label)
  btn.label = fs

  function btn:SetText(txt) self.label:SetText(txt) end
  function btn:SetBaseColor(nr, ng, nb)
    self._br, self._bg, self._bb = nr, ng, nb
    self:SetBackdropColor(nr, ng, nb, 0.95)
  end

  btn:SetScript("OnEnter", function(self)
    if self:IsEnabled() then self:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0) end
  end)
  btn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.36, 0.46, 1.0)
  end)
  return btn
end

-- ==================== ЗАПИСЬ ЛИЧНЫХ ИГРОВЫХ ЗАМЕРОВ ====================

-- Вызывается из UI.lua при каждом скане товара (не чаще 1 раза в час на itemID, хранит до 35 дней)
function Trends.RecordSample(itemID, levels)
  if not itemID or not levels or #levels == 0 then return end
  if not GapScannerDB then return end
  local minP = levels[1] and levels[1].price or 0
  if minP <= 0 then return end
  local totQ = 0
  for _, lv in ipairs(levels) do
    totQ = totQ + (lv.qty or 0)
  end
  local now = time()
  GapScannerDB.trendLog = GapScannerDB.trendLog or {}
  local arr = GapScannerDB.trendLog[itemID]
  if not arr then
    arr = {}
    GapScannerDB.trendLog[itemID] = arr
  end

  -- Дедупликация: если в текущем часе уже есть запись -> мягко обновляем её
  local curHourBucket = math.floor(now / 3600)
  local last = arr[#arr]
  if last and math.floor((last.t or 0) / 3600) == curHourBucket then
    last.p = minP
    last.q = totQ
    last.t = now
  else
    table.insert(arr, { t = now, p = minP, q = totQ })
  end

  -- Ретенция 35 дней (максимум ~180 записей на товар для лёгкости SavedVariables)
  local cutoff = now - 35 * 86400
  while #arr > 0 and ((arr[1].t or 0) < cutoff or #arr > 180) do
    table.remove(arr, 1)
  end
end

-- ==================== ОБЪЕДИНЕНИЕ СЕРВЕРНЫХ + ИГРОВЫХ ДАННЫХ ====================

-- Перевод Lua date("%w") (0=Вс, 1=Пн..6=Сб) -> ISO (1=Пн..7=Вс)
function H.ToIsoDow(ts)
  local w = tonumber(date("%w", ts)) or 0
  if w == 0 then return 7 end
  return w
end

function H.BuildItemTrend(itemID)
  H.EnsureCatalogSpd()
  local srv = NS.MarketTrends and NS.MarketTrends.items and NS.MarketTrends.items[itemID]
  local log = GapScannerDB and GapScannerDB.trendLog and GapScannerDB.trendLog[itemID]
  local catMeta = tState.catalogSpd and tState.catalogSpd[itemID]
  if not srv and not log and not catMeta then return nil end

  local name = (srv and srv.n) or (catMeta and catMeta.name) or ("Предмет #" .. tostring(itemID))
  local cat = (srv and srv.c) or (catMeta and catMeta.cat) or "parts_other"
  if cat == "food_buffs" and H.IsFishName(name) then cat = "fish" end

  -- Копируем агрегаты из серверной базы (если есть) и досыпаем свежие личные замеры поверх
  local hours = {} -- [0..23] = { sumP, sumQ, n }
  local dows = {}  -- [1..7]  = { sumP, sumQ, n }
  local daily = {} -- key "DD.MM" -> { order, lbl, sumP, sumQ, n }
  local dailyOrder = {}

  local totSumP, totSumQ, totN = 0, 0, 0
  local minP, maxP = nil, nil
  local lastP, lastQ, lastTs = 0, 0, 0

  if srv then
    totN = srv.s or 0
    totSumP = (srv.ap or 0) * totN
    totSumQ = (srv.aq or 0) * totN
    minP = srv.minp
    maxP = srv.maxp
    lastP = srv.lp or 0
    lastQ = srv.lq or 0
    lastTs = (NS.MarketTrends and NS.MarketTrends.lastTs) or 0

    for hr, rec in pairs(srv.h or {}) do
      local p, q, n = rec[1] or 0, rec[2] or 0, rec[3] or 0
      if n > 0 then hours[hr] = { p * n, q * n, n } end
    end
    for dw, rec in pairs(srv.d or {}) do
      local p, q, n = rec[1] or 0, rec[2] or 0, rec[3] or 0
      if n > 0 then dows[dw] = { p * n, q * n, n } end
    end
    for idx, rec in ipairs(srv.m or {}) do
      local lbl, p, q, n = rec[1], rec[2] or 0, rec[3] or 0, rec[4] or 0
      if lbl and n > 0 then
        daily[lbl] = { lbl = lbl, sumP = p * n, sumQ = q * n, n = n }
        table.insert(dailyOrder, lbl)
      end
    end
  end

  -- Добавляем личные игровые замеры, сделанные ПОСЛЕ последнего серверного среза (или все, если серверного нет)
  if log and #log > 0 then
    local srvLast = (NS.MarketTrends and NS.MarketTrends.lastTs) or 0
    for _, pt in ipairs(log) do
      local ts, p, q = pt.t or 0, pt.p or 0, pt.q or 0
      if p > 0 and (not srv or ts > srvLast + 1200) then
        totN = totN + 1
        totSumP = totSumP + p
        totSumQ = totSumQ + q
        if not minP or p < minP then minP = p end
        if not maxP or p > maxP then maxP = p end
        if ts >= lastTs then
          lastTs = ts
          lastP = p
          lastQ = q
        end
        local hr = tonumber(date("%H", ts)) or 0
        local dw = H.ToIsoDow(ts)
        local lbl = date("%d.%m", ts)

        local hrR = hours[hr]
        if hrR then hrR[1] = hrR[1] + p; hrR[2] = hrR[2] + q; hrR[3] = hrR[3] + 1
        else hours[hr] = { p, q, 1 } end

        local dwR = dows[dw]
        if dwR then dwR[1] = dwR[1] + p; dwR[2] = dwR[2] + q; dwR[3] = dwR[3] + 1
        else dows[dw] = { p, q, 1 } end

        local dyR = daily[lbl]
        if dyR then dyR.sumP = dyR.sumP + p; dyR.sumQ = dyR.sumQ + q; dyR.n = dyR.n + 1
        else
          daily[lbl] = { lbl = lbl, sumP = p, sumQ = q, n = 1 }
          table.insert(dailyOrder, lbl)
        end
      end
    end
  end

  -- Если по товару вообще нет замеров, но есть каталожный ориентир
  if totN == 0 and catMeta then
    lastP = catMeta.ref or 0
  end

  local avgP = (totN > 0) and math.floor(totSumP / totN + 0.5) or lastP
  local avgQ = (totN > 0) and math.floor(totSumQ / totN + 0.5) or lastQ
  local devPct = (avgP > 0 and lastP > 0) and (((lastP - avgP) / avgP) * 100.0) or 0

  -- Финализируем средние по часам / дням недели / дням месяца + ищем пик и дно
  local hOut, dOut, mOut = {}, {}, {}
  local bestH, lowH, bestHP, lowHP = -1, -1, -1, 999999999999
  for hr = 0, 23 do
    local r = hours[hr]
    if r and r[3] > 0 then
      local ap = math.floor(r[1] / r[3] + 0.5)
      local aq = math.floor(r[2] / r[3] + 0.5)
      hOut[hr] = { p = ap, q = aq, n = r[3] }
      if ap > bestHP then bestHP = ap; bestH = hr end
      if ap < lowHP then lowHP = ap; lowH = hr end
    end
  end

  local bestD, lowD, bestDP, lowDP = 0, 0, -1, 999999999999
  for dw = 1, 7 do
    local r = dows[dw]
    if r and r[3] > 0 then
      local ap = math.floor(r[1] / r[3] + 0.5)
      local aq = math.floor(r[2] / r[3] + 0.5)
      dOut[dw] = { p = ap, q = aq, n = r[3] }
      if ap > bestDP then bestDP = ap; bestD = dw end
      if ap < lowDP then lowDP = ap; lowD = dw end
    end
  end

  local startIdx = math.max(1, #dailyOrder - 29)
  for idx = startIdx, #dailyOrder do
    local lbl = dailyOrder[idx]
    local r = daily[lbl]
    if r and r.n > 0 then
      table.insert(mOut, {
        lbl = r.lbl,
        p = math.floor(r.sumP / r.n + 0.5),
        q = math.floor(r.sumQ / r.n + 0.5),
        n = r.n,
      })
    end
  end

  return {
    id = itemID,
    name = name,
    cat = cat,
    spd = (catMeta and catMeta.spd) or 0,
    samples = totN,
    days = #mOut,
    lastPrice = lastP,
    lastQty = lastQ,
    avgPrice = avgP,
    avgQty = avgQ,
    minPrice = minP or lastP,
    maxPrice = maxP or lastP,
    devPct = devPct,
    bestDow = bestD,
    lowDow = lowD,
    bestHour = bestH,
    lowHour = lowH,
    hours = hOut,
    dows = dOut,
    daily = mOut,
  }
end

-- ==================== ОТРИСОВКА ГРАФИКА В ПРАВОЙ ПАНЕЛИ ====================

function H.RenderChart(tr)
  if not tRefs.chartArea then return end
  -- Скрываем старые столбики
  for _, b in ipairs(tState.chartBars) do
    b:Hide()
  end
  if not tr then
    if tRefs.chartEmpty then
      tRefs.chartEmpty:SetText("Выбери товар слева, чтобы посмотреть график по часам, дням недели и за месяц.")
      tRefs.chartEmpty:Show()
    end
    return
  end

  -- Собираем столбцы для текущего периода и метрики
  local cols = {}
  local nowHour = tonumber(date("%H")) or 0
  local nowDow = H.ToIsoDow(time())
  local nowDay = date("%d.%m")

  if tState.period == "hours" then
    for hr = 0, 23 do
      local rec = tr.hours[hr]
      local val = rec and ((tState.metric == "price") and rec.p or rec.q) or 0
      table.insert(cols, {
        lbl = (hr % 3 == 0) and string.format("%02d", hr) or "",
        fullLbl = string.format("%02d:00–%02d:59", hr, hr),
        val = val,
        p = rec and rec.p or 0,
        q = rec and rec.q or 0,
        n = rec and rec.n or 0,
        isNow = (hr == nowHour),
      })
    end
  elseif tState.period == "dow" then
    for dw = 1, 7 do
      local rec = tr.dows[dw]
      local val = rec and ((tState.metric == "price") and rec.p or rec.q) or 0
      table.insert(cols, {
        lbl = DOW_RU[dw],
        fullLbl = DOW_RU[dw],
        val = val,
        p = rec and rec.p or 0,
        q = rec and rec.q or 0,
        n = rec and rec.n or 0,
        isNow = (dw == nowDow),
      })
    end
  else
    for _, d in ipairs(tr.daily) do
      local val = (tState.metric == "price") and d.p or d.q
      table.insert(cols, {
        lbl = d.lbl,
        fullLbl = d.lbl,
        val = val,
        p = d.p,
        q = d.q,
        n = d.n,
        isNow = (d.lbl == nowDay),
      })
    end
  end

  local maxV, minV, hasAny = 0, 999999999999, false
  for _, c in ipairs(cols) do
    if c.n > 0 then
      hasAny = true
      if c.val > maxV then maxV = c.val end
      if c.val < minV then minV = c.val end
    end
  end

  if not hasAny or #cols == 0 then
    if tRefs.chartEmpty then
      tRefs.chartEmpty:SetText("По этому товару пока нет замеров.\nНажми «Обновить» или запусти фоновый сборщик — график заполнится сам!")
      tRefs.chartEmpty:Show()
    end
    return
  end
  if tRefs.chartEmpty then tRefs.chartEmpty:Hide() end

  local areaW = math.max(260, (tRefs.chartArea:GetWidth() or 340) - 16)
  local areaH = math.max(120, (tRefs.chartArea:GetHeight() or 184) - 34)
  local nCols = #cols
  local gap = (nCols > 14) and 2 or 6
  local barW = math.max(6, math.floor((areaW - gap * (nCols - 1)) / nCols))
  local totalW = barW * nCols + gap * (nCols - 1)
  local startX = 8 + math.floor((areaW - totalW) / 2)

  for i, c in ipairs(cols) do
    local colF = tState.chartBars[i]
    if not colF then
      colF = CreateFrame("Button", nil, tRefs.chartArea)
      colF.fill = colF:CreateTexture(nil, "ARTWORK")
      colF.fill:SetPoint("BOTTOMLEFT", 0, 16)
      colF.fill:SetPoint("BOTTOMRIGHT", 0, 16)
      colF.topTxt = colF:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      colF.topTxt:SetPoint("BOTTOM", colF.fill, "TOP", 0, 2)
      colF.lblTxt = colF:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
      colF.lblTxt:SetPoint("BOTTOM", colF, "BOTTOM", 0, 1)

      colF:SetScript("OnEnter", function(self)
        local d = self._colData
        local itemTr = self._trData
        if not d or not itemTr then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(string.format("%s — %s", itemTr.name, d.fullLbl), 1.0, 0.85, 0.25)
        if d.n > 0 then
          local diffPct = (itemTr.avgPrice > 0) and (((d.p - itemTr.avgPrice) / itemTr.avgPrice) * 100.0) or 0
          local pSign = (diffPct >= 0) and "+" or ""
          GameTooltip:AddDoubleLine("Средняя цена:", NS.FormatMoneyPlain(d.p) .. string.format(" (%s%.1f%%)", pSign, diffPct), 0.85, 0.88, 0.92, 0.30, 0.95, 0.65)
          GameTooltip:AddDoubleLine("Средний объём на АН:", tostring(d.q) .. " шт", 0.85, 0.88, 0.92, 0.35, 0.85, 1.0)
          GameTooltip:AddDoubleLine("Замеров в этом окне:", tostring(d.n), 0.70, 0.76, 0.84, 0.9, 0.9, 0.9)
          if d.isNow then
            GameTooltip:AddLine("Сейчас ты находишься в этом окне!", 1.0, 0.82, 0.0)
          end
        else
          GameTooltip:AddLine("Пока нет замеров для этого окна.", 0.65, 0.72, 0.80)
        end
        GameTooltip:Show()
      end)
      colF:SetScript("OnLeave", function() GameTooltip:Hide() end)
      tState.chartBars[i] = colF
    end

    colF._colData = c
    colF._trData = tr
    colF:ClearAllPoints()
    colF:SetPoint("BOTTOMLEFT", tRefs.chartArea, "BOTTOMLEFT", startX + (i - 1) * (barW + gap), 4)
    colF:SetSize(barW, areaH + 22)

    if c.n > 0 and maxV > 0 then
      local hPx = math.max(6, math.floor((c.val / maxV) * (areaH - 16)))
      colF.fill:SetHeight(hPx)
      if c.val == maxV and maxV > minV then
        colF.fill:SetColorTexture(0.18, 0.84, 0.54, 0.95) -- пик (зелёный)
      elseif c.val == minV and maxV > minV then
        colF.fill:SetColorTexture(0.45, 0.50, 0.96, 0.92) -- дно (индиго)
      elseif c.isNow then
        colF.fill:SetColorTexture(1.00, 0.78, 0.22, 0.95) -- текущий час/день (золото)
      else
        colF.fill:SetColorTexture(0.16, 0.62, 0.86, 0.88)
      end
      if nCols <= 10 then
        colF.topTxt:SetText((tState.metric == "price") and H.FormatShortMoney(c.val) or H.FormatShortQty(c.val))
      else
        colF.topTxt:SetText("")
      end
    else
      colF.fill:SetHeight(3)
      colF.fill:SetColorTexture(0.22, 0.28, 0.36, 0.38)
      colF.topTxt:SetText("")
    end

    local showLbl = c.lbl
    if nCols > 10 and tState.period == "month" then
      local step = math.max(1, math.ceil(nCols / 6))
      if (i - 1) % step ~= 0 and i ~= nCols then showLbl = "" end
    end
    colF.lblTxt:SetText(c.isNow and ("|cffffd100" .. (showLbl ~= "" and showLbl or "*") .. "|r") or showLbl)
    colF:Show()
  end
end

-- ==================== ПРАВАЯ ПАНЕЛЬ (СОВЕТ ФАРМЕРУ И ТРЕЙДЕРУ) ====================

function H.RefreshRightPanel()
  if not tRefs.rightPane then return end
  local tr = tState.selectedId and tState.mergedCache[tState.selectedId]
  if not tr then
    tRefs.selIcon:SetTexture(134400)
    tRefs.selTitle:SetText("|cff94a3b8Выбери товар слева|r")
    tRefs.selSub:SetText("Здесь появятся графики по часам, дням недели и советы, когда фармить/продавать.")
    tRefs.adviceText:SetText("")
    H.RenderChart(nil)
    return
  end

  tRefs.selIcon:SetTexture(H.GetItemIconSafe(tr.id) or 134400)
  tRefs.selTitle:SetText("|cffffd100" .. tr.name .. "|r")
  local dSign = (tr.devPct >= 0) and "+" or ""
  local dClr = (tr.devPct >= 5) and "|cff34d399" or ((tr.devPct <= -5) and "|cff60a5fa" or "|cffcbd5e1")
  tRefs.selSub:SetText(string.format(
    "Сейчас: |cffffffff%s|r (%s%s%.1f%%|r) • Средняя: %s • Замеров: %d (%d дн.)",
    NS.FormatMoneyPlain(tr.lastPrice), dClr, dSign, tr.devPct, NS.FormatMoneyPlain(tr.avgPrice), tr.samples, tr.days
  ))

  H.RenderChart(tr)

  -- Текст-вердикт под графиком
  local peakDow = DOW_RU[tr.bestDow] or "—"
  local lowDow = DOW_RU[tr.lowDow] or "—"
  local peakHr = (tr.bestHour >= 0) and string.format("%02d:00", tr.bestHour) or "—"
  local lowHr = (tr.lowHour >= 0) and string.format("%02d:00", tr.lowHour) or "—"
  local peakPrice = (tr.bestHour >= 0 and tr.hours[tr.bestHour]) and NS.FormatMoneyPlain(tr.hours[tr.bestHour].p) or "—"
  local lowPrice = (tr.lowHour >= 0 and tr.hours[tr.lowHour]) and NS.FormatMoneyPlain(tr.hours[tr.lowHour].p) or "—"

  local verdict
  if tr.samples < 3 then
    verdict = "|cff94a3b8Мало замеров — фоновый часовой сборщик и твои сканы скоро соберут полную картину!|r"
  elseif tr.devPct >= 8 then
    verdict = string.format("|cff34d399СЕЙЧАС НА ПИКЕ (+%.1f%% к средней)!|r Отличное время фармить, крафтить или продавать!", tr.devPct)
  elseif tr.devPct <= -8 then
    verdict = string.format("|cff60a5faСЕЙЧАС НА ДНЕ (%.1f%% к средней)!|r Выгодно скупать впрок или придержать запас до пика.", tr.devPct)
  else
    verdict = string.format("|cffffffffЦена около средней (%s%.1f%%).|r Ориентируйся на пиковое окно ниже.", dSign, tr.devPct)
  end

  local daysHint = (tr.days < 7)
    and string.format("\n|cff94a3b8Накоплено дней: %d (надёжная карта Пн-Вс сформируется за 7 дн. работы сборщика).|r", tr.days)
    or string.format("\n|cff34d399Накоплено %d дней живых данных Forever-EU — статистика надёжная!|r", tr.days)

  tRefs.adviceText:SetText(string.format(
    "%s\n\n|cff34d399Пик продажи:|r %s • %s (около %s)\n|cff818cf8Дно закупки:|r %s • %s (около %s)\n|cffcbd5e1Диапазон:|r %s — %s  •  Сред. объём: ~%s шт%s",
    verdict,
    peakDow, peakHr, peakPrice,
    lowDow, lowHr, lowPrice,
    NS.FormatMoneyPlain(tr.minPrice), NS.FormatMoneyPlain(tr.maxPrice),
    H.FormatShortQty(tr.avgQty),
    daysHint
  ))
end

-- ==================== ТАБЛИЦА СЛЕВА ====================

function H.AcquireRow(idx)
  local row = tState.rowPool[idx]
  if row then return row end

  row = CreateFrame("Button", nil, tRefs.listChild, "BackdropTemplate")
  row:SetSize(514, 24)
  row:SetBackdrop(BACKDROP_MAIN)

  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  row.icon:SetPoint("LEFT", 6, 0)

  row.nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.nameFs:SetPoint("LEFT", 26, 0)
  row.nameFs:SetWidth(182)
  row.nameFs:SetJustifyH("LEFT")
  row.nameFs:SetWordWrap(false)
  if row.nameFs.SetMaxLines then row.nameFs:SetMaxLines(1) end

  row.colNow = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.colNow:SetPoint("LEFT", 210, 0)
  row.colNow:SetWidth(72)
  row.colNow:SetJustifyH("RIGHT")

  row.colAvg = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.colAvg:SetPoint("LEFT", 284, 0)
  row.colAvg:SetWidth(72)
  row.colAvg:SetJustifyH("RIGHT")

  row.colDev = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.colDev:SetPoint("LEFT", 358, 0)
  row.colDev:SetWidth(52)
  row.colDev:SetJustifyH("RIGHT")

  row.colSpd = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.colSpd:SetPoint("LEFT", 412, 0)
  row.colSpd:SetWidth(42)
  row.colSpd:SetJustifyH("RIGHT")

  row.colPeak = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.colPeak:SetPoint("LEFT", 456, 0)
  row.colPeak:SetWidth(54)
  row.colPeak:SetJustifyH("RIGHT")

  row:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.85, 1.0, 0.9)
  end)
  row:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(self._brdrR or 0.14, self._brdrG or 0.20, self._brdrB or 0.28, 0.8)
  end)
  row:SetScript("OnClick", function(self)
    if not self._tr then return end
    tState.selectedId = self._tr.id
    Trends.Refresh()
  end)

  tState.rowPool[idx] = row
  return row
end

function H.UpdateButtonsVisual()
  for key, btn in pairs(tState.catBtns) do
    if tState.cat == key then
      btn:SetBaseColor(0.06, 0.44, 0.52)
    else
      btn:SetBaseColor(0.10, 0.14, 0.20)
    end
  end
  for key, btn in pairs(tState.periodBtns) do
    if tState.period == key then
      btn:SetBaseColor(0.08, 0.42, 0.50)
    else
      btn:SetBaseColor(0.10, 0.14, 0.20)
    end
  end
  for key, btn in pairs(tState.metricBtns) do
    if tState.metric == key then
      btn:SetBaseColor(0.10, 0.42, 0.32)
    else
      btn:SetBaseColor(0.10, 0.14, 0.20)
    end
  end
  if tRefs.sortBtn then
    local lbls = {
      dev = "Сорт: Откл.%",
      samples = "Сорт: Замеры",
      demand = "Сорт: Спрос",
      price = "Сорт: Цена",
    }
    tRefs.sortBtn:SetText(lbls[tState.sortMode] or "Сорт: Откл.%")
  end
end

function Trends.Refresh()
  if not tRefs.root then return end
  H.UpdateButtonsVisual()
  H.EnsureCatalogSpd()

  -- Собираем все ID из серверной базы + личного журнала + каталога
  local allIds = {}
  if NS.MarketTrends and NS.MarketTrends.items then
    for iid in pairs(NS.MarketTrends.items) do allIds[iid] = true end
  end
  if GapScannerDB and GapScannerDB.trendLog then
    for iid in pairs(GapScannerDB.trendLog) do allIds[iid] = true end
  end
  for iid in pairs(tState.catalogSpd or {}) do allIds[iid] = true end

  local rows = {}
  local qLow = string.lower(tState.search or "")
  tState.mergedCache = {}

  for iid in pairs(allIds) do
    local tr = H.BuildItemTrend(iid)
    if tr then
      tState.mergedCache[iid] = tr
      local catOk = (tState.cat == "all" or tr.cat == tState.cat)
      local qOk = (qLow == "" or string.find(string.lower(tr.name), qLow, 1, true) ~= nil)
      if catOk and qOk then
        table.insert(rows, tr)
      end
    end
  end

  table.sort(rows, function(a, b)
    if tState.sortMode == "dev" then
      -- Сначала товары с >= 2 замерами (чтобы отклонение было реальным!)
      local aHas = (a.samples >= 2) and 1 or 0
      local bHas = (b.samples >= 2) and 1 or 0
      if aHas ~= bHas then return aHas > bHas end
      if a.devPct ~= b.devPct then return a.devPct > b.devPct end
      return a.spd > b.spd
    elseif tState.sortMode == "samples" then
      if a.samples ~= b.samples then return a.samples > b.samples end
      return a.spd > b.spd
    elseif tState.sortMode == "demand" then
      if a.spd ~= b.spd then return a.spd > b.spd end
      return a.samples > b.samples
    else
      if a.lastPrice ~= b.lastPrice then return a.lastPrice > b.lastPrice end
      return a.spd > b.spd
    end
  end)

  if (not tState.selectedId or not tState.mergedCache[tState.selectedId]) and #rows > 0 then
    tState.selectedId = rows[1].id
  end

  -- Сводка сверху
  local srvSnaps = (NS.MarketTrends and NS.MarketTrends.snapshots) or 0
  local srvDays = (NS.MarketTrends and NS.MarketTrends.daysCovered) or 0
  local srvLast = (NS.MarketTrends and NS.MarketTrends.lastTs) or 0
  local lastStr = (srvLast > 0) and date("%d.%m %H:%M", srvLast) or "нет"
  tRefs.summaryText:SetText(string.format(
    "|cff00e5ffБаза 24/7:|r %d срезов (%d дн., обновл. %s)  •  Показано: %d товаров  •  |cff34d399Зелёный = пик цены (продавать/фармить)|r",
    srvSnaps, srvDays, lastStr, #rows
  ))

  local y = 0
  for i, tr in ipairs(rows) do
    local row = H.AcquireRow(i)
    row._tr = tr
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", tRefs.listChild, "TOPLEFT", 0, -y)
    y = y + 25

    local isSel = (tr.id == tState.selectedId)
    if isSel then
      row:SetBackdropColor(0.08, 0.22, 0.28, 0.96)
      row._brdrR, row._brdrG, row._brdrB = 0.0, 0.78, 0.92
    else
      row:SetBackdropColor(0.05, 0.08, 0.12, 0.94)
      row._brdrR, row._brdrG, row._brdrB = 0.14, 0.20, 0.28
    end
    row:SetBackdropBorderColor(row._brdrR, row._brdrG, row._brdrB, 0.85)

    row.icon:SetTexture(H.GetItemIconSafe(tr.id) or 134400)
    row.nameFs:SetText(tr.name)
    row.colNow:SetText(tr.lastPrice > 0 and NS.FormatMoneyPlain(tr.lastPrice) or "|cff64748b--|r")
    row.colAvg:SetText(tr.avgPrice > 0 and ("|cff94a3b8" .. NS.FormatMoneyPlain(tr.avgPrice) .. "|r") or "|cff64748b--|r")

    if tr.samples >= 2 then
      local sgn = (tr.devPct >= 0) and "+" or ""
      local clr = (tr.devPct >= 5) and "|cff34d399" or ((tr.devPct <= -5) and "|cff60a5fa" or "|cffcbd5e1")
      row.colDev:SetText(string.format("%s%s%.0f%%|r", clr, sgn, tr.devPct))
    else
      row.colDev:SetText("|cff64748b--|r")
    end

    row.colSpd:SetText((tr.spd > 0) and ("|cff38bdf8" .. H.FormatShortQty(tr.spd) .. "|r") or "|cff64748b--|r")

    if tr.bestHour >= 0 and tr.bestDow > 0 then
      row.colPeak:SetText(string.format("|cffffd100%s %02dч|r", DOW_RU[tr.bestDow], tr.bestHour))
    else
      row.colPeak:SetText("|cff64748b--|r")
    end

    row:Show()
  end

  for i = #rows + 1, #tState.rowPool do
    tState.rowPool[i]:Hide()
  end
  tRefs.listChild:SetHeight(math.max(1, y + 6))

  H.RefreshRightPanel()
  if tRefs.renderOwnSalesHoursFn then
    tRefs.renderOwnSalesHoursFn()
  end
end

-- ==================== СКАН КАТЕГОРИИ / 1 ТОВАРА ДЛЯ ПОПОЛНЕНИЯ ЗАМЕРОВ ====================

function H.ScanItems(list, doneMsg)
  local isOpen = tState.host and tState.host.isAHOpen and tState.host.isAHOpen()
  if not isOpen then
    if tRefs.scanStatus then tRefs.scanStatus:SetText("|cffff6b6bОткрой аукцион у аукциониста!|r") end
    return
  end
  if NS.Scanner.IsRunning() then
    NS.Scanner.Stop()
    if tRefs.scanCatBtn then tRefs.scanCatBtn:SetText("Скан категории") end
    if tRefs.scanStatus then tRefs.scanStatus:SetText("|cffffd100Скан остановлен.|r") end
    return
  end
  if #list == 0 then return end
  if tRefs.scanCatBtn then tRefs.scanCatBtn:SetText("Стоп (" .. #list .. ")") end
  NS.Scanner.StartBatch(
    list,
    function(item, levels)
      Trends.RecordSample(item.id, levels)
      if tState.host and tState.host.saveScannedLevels then
        tState.host.saveScannedLevels(item.id, item.name, levels)
      end
      Trends.Refresh()
    end,
    function(idx, tot, item)
      if tRefs.scanCatBtn then tRefs.scanCatBtn:SetText(string.format("Стоп (%d/%d)", idx, tot)) end
      if tRefs.scanStatus then
        tRefs.scanStatus:SetText(string.format("|cff38bdf8Скан %d/%d: %s|r", idx, tot, item.name or ""))
      end
    end,
    function(stopped)
      if tRefs.scanCatBtn then tRefs.scanCatBtn:SetText("Скан категории") end
      Trends.Refresh()
      if tRefs.scanStatus then
        tRefs.scanStatus:SetText(stopped and "|cffffd100Остановлено.|r" or ("|cff34d399" .. (doneMsg or "Готово! Замеры сохранены!") .. "|r"))
      end
    end
  )
end

-- ==================== ПОСТРОЕНИЕ UI ВКЛАДКИ «ТРЕНДЫ» ====================

function Trends.Build(parent, hostCallbacks)
  if tRefs.root then return end
  tState.host = hostCallbacks or {}
  tRefs.root = parent

  -- Верхняя панель 1: Категории (Рыба, Травы, Фласки/Химия, Руда, Ящики...)
  local bar1 = CreateFrame("Frame", nil, parent)
  bar1:SetPoint("TOPLEFT", 8, -8)
  bar1:SetPoint("TOPRIGHT", -8, -8)
  bar1:SetHeight(24)

  local cx = 0
  for _, cd in ipairs(CAT_DEFS) do
    local b = H.CreateBtn(bar1, cd.w, 22, cd.label, 0.10, 0.14, 0.20)
    b:SetPoint("LEFT", bar1, "LEFT", cx, 0)
    cx = cx + cd.w + 4
    local k = cd.key
    b:SetScript("OnClick", function()
      tState.cat = k
      tState.selectedId = nil
      Trends.Refresh()
    end)
    tState.catBtns[k] = b
  end

  local scanCatBtn = H.CreateBtn(bar1, 122, 22, "Скан категории", 0.0, 0.46, 0.56)
  scanCatBtn:SetPoint("RIGHT", bar1, "RIGHT", 0, 0)
  tRefs.scanCatBtn = scanCatBtn
  scanCatBtn:SetScript("OnClick", function()
    local list = {}
    for _, tr in pairs(tState.mergedCache) do
      if tState.cat == "all" or tr.cat == tState.cat then
        table.insert(list, { id = tr.id, name = tr.name, cat = tr.cat })
      end
      if #list >= 50 then break end
    end
    H.ScanItems(list, string.format("Обновил замеры (%d товаров)!", #list))
  end)

  -- Верхняя панель 2: Поиск + Сортировка + Статус
  local bar2 = CreateFrame("Frame", nil, parent)
  bar2:SetPoint("TOPLEFT", 8, -36)
  bar2:SetPoint("TOPRIGHT", -8, -36)
  bar2:SetHeight(24)

  local sLbl = bar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sLbl:SetPoint("LEFT", 0, 0)
  sLbl:SetText("Поиск:")

  local sInp = CreateFrame("EditBox", nil, bar2, "BackdropTemplate")
  sInp:SetPoint("LEFT", sLbl, "RIGHT", 6, 0)
  sInp:SetSize(200, 22)
  sInp:SetAutoFocus(false)
  sInp:SetFontObject(GameFontHighlightSmall)
  sInp:SetTextInsets(6, 6, 0, 0)
  sInp:SetBackdrop(BACKDROP_MAIN)
  sInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  sInp:SetBackdropBorderColor(0.24, 0.36, 0.48, 1.0)
  sInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  sInp:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  sInp:SetScript("OnTextChanged", function(self)
    tState.search = self:GetText() or ""
    Trends.Refresh()
  end)

  local sortBtn = H.CreateBtn(bar2, 114, 22, "Сорт: Откл.%", 0.12, 0.24, 0.34)
  sortBtn:SetPoint("LEFT", sInp, "RIGHT", 8, 0)
  tRefs.sortBtn = sortBtn
  sortBtn:SetScript("OnClick", function()
    local order = { dev = "samples", samples = "demand", demand = "price", price = "dev" }
    tState.sortMode = order[tState.sortMode] or "dev"
    Trends.Refresh()
  end)

  tRefs.scanStatus = bar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  tRefs.scanStatus:SetPoint("LEFT", sortBtn, "RIGHT", 12, 0)
  tRefs.scanStatus:SetPoint("RIGHT", bar2, "RIGHT", 0, 0)
  tRefs.scanStatus:SetJustifyH("RIGHT")
  tRefs.scanStatus:SetText("|cff94a3b8Автосборщик обновляет базу 24/7 + веб-календарь в exports/|r")

  -- Сводная плашка
  local sumBg = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  sumBg:SetPoint("TOPLEFT", 8, -66)
  sumBg:SetPoint("TOPRIGHT", -8, -66)
  sumBg:SetHeight(24)
  sumBg:SetBackdrop(BACKDROP_MAIN)
  sumBg:SetBackdropColor(0.06, 0.10, 0.14, 0.95)
  sumBg:SetBackdropBorderColor(0.16, 0.32, 0.42, 1.0)

  tRefs.summaryText = sumBg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  tRefs.summaryText:SetPoint("LEFT", 10, 0)
  tRefs.summaryText:SetPoint("RIGHT", -10, 0)
  tRefs.summaryText:SetJustifyH("LEFT")
  tRefs.summaryText:SetWordWrap(false)
  if tRefs.summaryText.SetMaxLines then tRefs.summaryText:SetMaxLines(1) end

  -- Левая таблица товаров (542px)
  local listPanel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  listPanel:SetPoint("TOPLEFT", 8, -96)
  listPanel:SetPoint("BOTTOMLEFT", 8, 8)
  listPanel:SetWidth(542)
  listPanel:SetBackdrop(BACKDROP_MAIN)
  listPanel:SetBackdropColor(0.04, 0.06, 0.09, 0.95)
  listPanel:SetBackdropBorderColor(0.16, 0.24, 0.34, 1.0)

  local hdrBar = CreateFrame("Frame", nil, listPanel)
  hdrBar:SetPoint("TOPLEFT", 4, -2)
  hdrBar:SetPoint("TOPRIGHT", -24, -2)
  hdrBar:SetHeight(20)
  local cols = {
    { t = "Товар",    x = 26,  w = 182, a = "LEFT" },
    { t = "Сейчас",   x = 210, w = 72,  a = "RIGHT" },
    { t = "Средняя",  x = 284, w = 72,  a = "RIGHT" },
    { t = "Откл.",    x = 358, w = 52,  a = "RIGHT" },
    { t = "Спрос",    x = 412, w = 42,  a = "RIGHT" },
    { t = "Пик",      x = 456, w = 54,  a = "RIGHT" },
  }
  for _, cd in ipairs(cols) do
    local fs = hdrBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("LEFT", hdrBar, "LEFT", cd.x, 0)
    fs:SetWidth(cd.w)
    fs:SetJustifyH(cd.a)
    fs:SetText(cd.t)
  end

  local listScroll = CreateFrame("ScrollFrame", nil, listPanel, "UIPanelScrollFrameTemplate")
  listScroll:SetPoint("TOPLEFT", 4, -24)
  listScroll:SetPoint("BOTTOMRIGHT", -24, 4)
  local listChild = CreateFrame("Frame", nil, listScroll)
  listChild:SetWidth(514)
  listChild:SetHeight(1)
  listScroll:SetScrollChild(listChild)
  tRefs.listChild = listChild

  -- Правая панель: график + совет фармеру
  local rightPane = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  rightPane:SetPoint("TOPLEFT", listPanel, "TOPRIGHT", 8, 0)
  rightPane:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -8, 8)
  rightPane:SetBackdrop(BACKDROP_MAIN)
  rightPane:SetBackdropColor(0.05, 0.07, 0.11, 0.96)
  rightPane:SetBackdropBorderColor(0.16, 0.28, 0.36, 1.0)
  tRefs.rightPane = rightPane

  tRefs.selIcon = rightPane:CreateTexture(nil, "ARTWORK")
  tRefs.selIcon:SetSize(26, 26)
  tRefs.selIcon:SetPoint("TOPLEFT", 10, -10)
  tRefs.selIcon:SetTexture(134400)

  tRefs.selTitle = rightPane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  tRefs.selTitle:SetPoint("TOPLEFT", tRefs.selIcon, "TOPRIGHT", 8, 2)
  tRefs.selTitle:SetPoint("RIGHT", rightPane, "RIGHT", -84, 0)
  tRefs.selTitle:SetJustifyH("LEFT")
  tRefs.selTitle:SetWordWrap(false)

  local scanOneBtn = H.CreateBtn(rightPane, 72, 22, "Обновить", 0.12, 0.28, 0.38)
  scanOneBtn:SetPoint("TOPRIGHT", -8, -10)
  scanOneBtn:SetScript("OnClick", function()
    local tr = tState.selectedId and tState.mergedCache[tState.selectedId]
    if tr then
      H.ScanItems({ { id = tr.id, name = tr.name, cat = tr.cat } }, "Замер обновлён: " .. tr.name)
    end
  end)

  tRefs.selSub = rightPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  tRefs.selSub:SetPoint("TOPLEFT", tRefs.selIcon, "TOPRIGHT", 8, -14)
  tRefs.selSub:SetPoint("RIGHT", rightPane, "RIGHT", -8, 0)
  tRefs.selSub:SetJustifyH("LEFT")

  -- Кнопки периода (Часы / Пн-Вс / Месяц) и метрики (Цена / Объём)
  local ctrlRow = CreateFrame("Frame", nil, rightPane)
  ctrlRow:SetPoint("TOPLEFT", 10, -46)
  ctrlRow:SetPoint("TOPRIGHT", -10, -46)
  ctrlRow:SetHeight(24)

  local pDefs = {
    { key = "hours", label = "Часы (0–23)", w = 78 },
    { key = "dow",   label = "Дни (Пн–Вс)", w = 78 },
    { key = "month", label = "Месяц (30д)", w = 78 },
  }
  local px = 0
  for _, pd in ipairs(pDefs) do
    local b = H.CreateBtn(ctrlRow, pd.w, 22, pd.label, 0.10, 0.14, 0.20)
    b:SetPoint("LEFT", ctrlRow, "LEFT", px, 0)
    px = px + pd.w + 4
    local k = pd.key
    b:SetScript("OnClick", function()
      tState.period = k
      Trends.Refresh()
    end)
    tState.periodBtns[k] = b
  end

  local mQtyBtn = H.CreateBtn(ctrlRow, 56, 22, "Объём", 0.10, 0.14, 0.20)
  mQtyBtn:SetPoint("RIGHT", ctrlRow, "RIGHT", 0, 0)
  mQtyBtn:SetScript("OnClick", function()
    tState.metric = "qty"
    Trends.Refresh()
  end)
  tState.metricBtns["qty"] = mQtyBtn

  local mPriceBtn = H.CreateBtn(ctrlRow, 50, 22, "Цена", 0.10, 0.42, 0.32)
  mPriceBtn:SetPoint("RIGHT", mQtyBtn, "LEFT", -4, 0)
  mPriceBtn:SetScript("OnClick", function()
    tState.metric = "price"
    Trends.Refresh()
  end)
  tState.metricBtns["price"] = mPriceBtn

  -- Область графика
  local chartArea = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  chartArea:SetPoint("TOPLEFT", 10, -76)
  chartArea:SetPoint("TOPRIGHT", -10, -76)
  chartArea:SetHeight(210)
  chartArea:SetBackdrop(BACKDROP_MAIN)
  chartArea:SetBackdropColor(0.03, 0.05, 0.08, 0.96)
  chartArea:SetBackdropBorderColor(0.18, 0.28, 0.40, 1.0)
  tRefs.chartArea = chartArea
  chartArea:SetScript("OnSizeChanged", function()
    local tr = tState.selectedId and tState.mergedCache[tState.selectedId]
    if tr then H.RenderChart(tr) end
  end)

  local chartEmpty = chartArea:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  chartEmpty:SetPoint("CENTER")
  chartEmpty:SetWidth(300)
  chartEmpty:SetJustifyH("CENTER")
  tRefs.chartEmpty = chartEmpty

  -- Карточка «Когда лучше продавать (мои продажи, 14д)» с гистограммой и ТОП-3 часами зелёным (S5)
  local sellHrBox = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  sellHrBox:SetPoint("TOPLEFT", chartArea, "BOTTOMLEFT", 0, -8)
  sellHrBox:SetPoint("TOPRIGHT", chartArea, "BOTTOMRIGHT", 0, -8)
  sellHrBox:SetHeight(110)
  sellHrBox:SetBackdrop(BACKDROP_MAIN)
  sellHrBox:SetBackdropColor(0.04, 0.08, 0.11, 0.94)
  sellHrBox:SetBackdropBorderColor(0.14, 0.36, 0.44, 0.95)
  tRefs.sellHrBox = sellHrBox

  local sellHrHdr = sellHrBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  sellHrHdr:SetPoint("TOPLEFT", 8, -6)
  sellHrHdr:SetText("|cff34d399Когда лучше продавать (мои продажи, 14д — ТОП-3 часа зелёным):|r")
  tRefs.sellHrHdr = sellHrHdr

  local openDemandBtn = H.CreateBtn(sellHrBox, 82, 18, "Спрос ->", 0.08, 0.36, 0.30)
  openDemandBtn:SetPoint("TOPRIGHT", -6, -4)
  openDemandBtn:SetScript("OnClick", function()
    if tState.host and tState.host.openDemandTab then
      tState.host.openDemandTab()
    end
  end)

  tRefs.sellHrSummary = sellHrBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  tRefs.sellHrSummary:SetPoint("TOPLEFT", 8, -22)
  tRefs.sellHrSummary:SetPoint("TOPRIGHT", -8, -22)
  tRefs.sellHrSummary:SetJustifyH("LEFT")

  tRefs.sellHrBars = {}
  for h = 0, 23 do
    local col = CreateFrame("Frame", nil, sellHrBox)
    col:SetSize(14, 62)
    col:EnableMouse(true)
    local fill = col:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("BOTTOMLEFT", col, "BOTTOMLEFT", 1, 14)
    fill:SetPoint("BOTTOMRIGHT", col, "BOTTOMRIGHT", -1, 14)
    fill:SetHeight(2)
    fill:SetColorTexture(0.20, 0.42, 0.58, 0.85)
    col.fill = fill
    local lbl = col:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    lbl:SetPoint("BOTTOM", col, "BOTTOM", 0, 1)
    lbl:SetText((h % 3 == 0) and string.format("%02d", h) or "")
    col.lbl = lbl
    col.hourIdx = h
    col:SetScript("OnEnter", function(self)
      if not self._info then return end
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(string.format("Час %02d:00–%02d:59 (за 14 дней)", self.hourIdx, self.hourIdx), 0.2, 0.95, 0.55)
      GameTooltip:AddLine(string.format("Продаж: %d (%d шт)", self._info.count or 0, self._info.qty or 0), 0.9, 0.9, 0.9)
      GameTooltip:AddLine("Выручка: " .. NS.FormatMoneyPlain(self._info.revenue or 0), 1.0, 0.85, 0.25)
      GameTooltip:Show()
    end)
    col:SetScript("OnLeave", function() GameTooltip:Hide() end)
    tRefs.sellHrBars[h] = col
  end

  local function RenderOwnSalesHours()
    if not (tRefs.sellHrBox and NS.RiskGuard and NS.RiskGuard.ComputeFIFOState) then return end
    local fs = NS.RiskGuard.ComputeFIFOState(GapScannerDB)
    local byH = fs and fs.ownSalesByHour or {}
    local maxRev, totalSales = 0, 0
    local ranked = {}
    for h = 0, 23 do
      local b = byH[h] or { count = 0, qty = 0, revenue = 0 }
      totalSales = totalSales + (b.count or 0)
      if (b.revenue or 0) > maxRev then maxRev = b.revenue end
      if (b.count or 0) > 0 then
        table.insert(ranked, { h = h, rev = b.revenue or 0, cnt = b.count or 0 })
      end
    end
    table.sort(ranked, function(a, b) return a.rev > b.rev end)
    local top3 = {}
    local topTxt = {}
    for i = 1, math.min(3, #ranked) do
      top3[ranked[i].h] = true
      table.insert(topTxt, string.format("|cff34d399%02dч|r (%s)", ranked[i].h, NS.FormatMoneyPlain(ranked[i].rev)))
    end
    if tRefs.sellHrSummary then
      if #topTxt > 0 then
        tRefs.sellHrSummary:SetText("ТОП-3 часа продаж: " .. table.concat(topTxt, "  •  "))
      else
        tRefs.sellHrSummary:SetText("|cff94a3b8Пока нет своих продаж за 14д — статистика появится после первых писем с аука.|r")
      end
    end
    local w = math.max(240, (tRefs.sellHrBox:GetWidth() or 380) - 16)
    local step = w / 24
    for h = 0, 23 do
      local col = tRefs.sellHrBars[h]
      local b = byH[h] or { count = 0, qty = 0, revenue = 0 }
      col._info = b
      col:ClearAllPoints()
      col:SetPoint("BOTTOMLEFT", tRefs.sellHrBox, "BOTTOMLEFT", 8 + h * step, 4)
      col:SetWidth(math.max(8, step - 1))
      local ratio = (maxRev > 0) and ((b.revenue or 0) / maxRev) or 0
      col.fill:SetHeight(math.max(2, math.floor(ratio * 46 + 0.5)))
      if top3[h] then
        col.fill:SetColorTexture(0.18, 0.85, 0.48, 0.95)
      elseif (b.count or 0) > 0 then
        col.fill:SetColorTexture(0.22, 0.48, 0.68, 0.85)
      else
        col.fill:SetColorTexture(0.16, 0.22, 0.30, 0.45)
      end
    end
  end
  tRefs.renderOwnSalesHoursFn = RenderOwnSalesHours
  sellHrBox:SetScript("OnSizeChanged", RenderOwnSalesHours)

  -- Карточка совета фармеру и крафтеру под гистограммой
  local advBox = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  advBox:SetPoint("TOPLEFT", sellHrBox, "BOTTOMLEFT", 0, -8)
  advBox:SetPoint("BOTTOMRIGHT", rightPane, "BOTTOMRIGHT", -10, 10)
  advBox:SetBackdrop(BACKDROP_MAIN)
  advBox:SetBackdropColor(0.05, 0.10, 0.10, 0.92)
  advBox:SetBackdropBorderColor(0.16, 0.40, 0.34, 0.95)

  local advHdr = advBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  advHdr:SetPoint("TOPLEFT", 10, -8)
  advHdr:SetText("|cff34d399Совет фармеру / крафтеру (реальные замеры):|r")

  tRefs.adviceText = advBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  tRefs.adviceText:SetPoint("TOPLEFT", 10, -26)
  tRefs.adviceText:SetPoint("BOTTOMRIGHT", -10, 8)
  tRefs.adviceText:SetJustifyH("LEFT")
  tRefs.adviceText:SetJustifyV("TOP")

  Trends.Refresh()
  RenderOwnSalesHours()
end
