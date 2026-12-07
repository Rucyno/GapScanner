-- Crates.lua: справочник «Перехваченных ящиков» WoW Forever + калькулятор заполнения по живому стакану АН + 2-шаговая покупка
-- Все 30 ящиков и рецепты заполнения лежат в CratesData.lua.
-- Заполненные ящики персональные (Soulbound), поэтому сравниваем только пустые ящики и реагенты для их заполнения.

local _, NS = ...

local Crates = {}
NS.Crates = Crates

local BACKDROP_MAIN = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

-- Внутреннее состояние модуля (все хелперы в H -> ноль проблем с лимитом 60 upvalues в Lua 5.1)
local cState = {
  host = nil,
  mode = "all",          -- "all" (все ящики / рынок) | "bags" (мои ящики в сумках)
  tierFilter = 0,        -- 0=Все, 1=Ученик, 2=Подмастерье, 3=Умелец, 4=Искусник
  qty = 1,                 -- целевое кол-во ящиков в режиме "all"
  deductBagsMarket = false,-- в режиме рынка по умолчанию ВЫКЛ (показываем честную рыночную цену: пуст. ящ. + лучший реагент!)
  deductBagsOwn = true,    -- в режиме «Мои ящики в сумке» по умолчанию ВКЛ (вычитаем реагенты из сумок)
  sortMode = "badge",      -- "badge" | "cost" | "tier" | "badges" | "crate" | "reag"
  sortDesc = false,        -- false = по возрастанию (дешевле сверху), true = по убыванию
  hdrBtns = {},
  expanded = {},         -- [crateId] = true/false
  livePrices = {},       -- [itemId] = levels ({{price, qty, isOwner}, ...})
  selectedCrateId = nil, -- выбранный ящик для правой панели
  selectedReagentId = nil, -- выбранный реагент для правой панели
  lastBoughtCrates = {}, -- [crateId] = сколько ящиков купили в этой сессии (подсказка для шага 2)
  pendingBuy = nil,      -- { step = "crate"|"reagent", itemID, qty, name, crateId, unit, total }
  flatRows = {},         -- кэш отрисованных строк таблицы
  tierBtns = {},
  qtyBtns = {},
  rowPool = {},
}

local cRefs = {}
local H = {}

-- ==================== БЕЗОПАСНЫЕ ОБЁРТКИ WOW API ====================

function H.GetItemCountSafe(id)
  if C_Item and C_Item.GetItemCount then
    return C_Item.GetItemCount(id, false) or 0
  end
  if GetItemCount then
    return GetItemCount(id, false) or 0
  end
  return 0
end

function H.GetItemIconSafe(id)
  if C_Item and C_Item.GetItemIconByID then
    return C_Item.GetItemIconByID(id)
  end
  if GetItemIcon then
    return GetItemIcon(id)
  end
  return 134400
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

  function btn:SetText(txt)
    self.label:SetText(txt)
  end
  function btn:SetBaseColor(nr, ng, nb)
    self._br, self._bg, self._bb = nr, ng, nb
    self:SetBackdropColor(nr, ng, nb, 0.95)
  end
  function btn:SetEnabledVisual(en)
    if en then
      self:Enable()
      self:SetBackdropColor(self._br, self._bg, self._bb, 0.95)
      self.label:SetTextColor(1.0, 1.0, 1.0)
    else
      self:Disable()
      self:SetBackdropColor(0.10, 0.12, 0.16, 0.75)
      self.label:SetTextColor(0.50, 0.56, 0.64)
    end
  end

  btn:SetScript("OnEnter", function(self)
    if self:IsEnabled() then
      self:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
    end
  end)
  btn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.36, 0.46, 1.0)
  end)
  return btn
end

function H.SetMsg(text, r, g, b)
  if cRefs.buyMsg then
    cRefs.buyMsg:SetText(text or "")
    cRefs.buyMsg:SetTextColor(r or 0.72, g or 0.80, b or 0.90)
  end
end

function H.IsDeductActive()
  if cState.mode == "bags" then
    return cState.deductBagsOwn and true or false
  end
  return cState.deductBagsMarket and true or false
end

function H.LoadSettings()
  if not GapScannerDB then return end
  if type(GapScannerDB.cratesQty) == "number" and GapScannerDB.cratesQty >= 1 then
    cState.qty = math.min(999, math.floor(GapScannerDB.cratesQty))
  end
  if GapScannerDB.cratesDeductBagsMarket ~= nil then
    cState.deductBagsMarket = GapScannerDB.cratesDeductBagsMarket and true or false
  end
  if GapScannerDB.cratesDeductBagsOwn ~= nil then
    cState.deductBagsOwn = GapScannerDB.cratesDeductBagsOwn and true or false
  end
  if type(GapScannerDB.cratesTierFilter) == "number" then
    cState.tierFilter = GapScannerDB.cratesTierFilter
  end
  if not GapScannerDB.cratesBadgeSortMigrated then
    cState.sortMode = "badge"
    cState.sortDesc = false
    GapScannerDB.cratesSortMode = "badge"
    GapScannerDB.cratesBadgeSortMigrated = true
  elseif GapScannerDB.cratesSortMode then
    cState.sortMode = GapScannerDB.cratesSortMode
  end
  if GapScannerDB.cratesSortDesc ~= nil then
    cState.sortDesc = GapScannerDB.cratesSortDesc and true or false
  end
end

function H.SaveSettings()
  if not GapScannerDB then return end
  GapScannerDB.cratesQty = cState.qty
  GapScannerDB.cratesDeductBagsMarket = cState.deductBagsMarket
  GapScannerDB.cratesDeductBagsOwn = cState.deductBagsOwn
  GapScannerDB.cratesTierFilter = cState.tierFilter
  GapScannerDB.cratesSortMode = cState.sortMode
  GapScannerDB.cratesSortDesc = cState.sortDesc
end

-- ==================== РАСЧЁТ ЦЕНЫ ПО РЕАЛЬНОМУ СТАКАНУ ====================

function H.GetLevels(itemID)
  local lv = cState.livePrices[itemID]
  if lv and #lv > 0 then return lv, true end
  if cState.host and cState.host.getCachedLevels then
    local cached = cState.host.getCachedLevels(itemID)
    if cached and #cached > 0 then return cached, true end
  end
  return nil, false
end

function H.GetRefPrice(itemID)
  if cState.host and cState.host.getRefPrice then
    local rp = cState.host.getRefPrice(itemID)
    if rp and rp > 0 then return rp end
  end
  return nil
end

-- Считает ЧЕСТНУЮ стоимость выкупа needQty штук по реальным уровням стакана!
-- Возвращает: totalCost (или nil), avgUnit, availQty, isLive, shortQty (сколько не хватило на АН), usedLevels
function H.CalcBookCost(itemID, needQty)
  needQty = math.max(0, math.floor(needQty or 0))
  local levels, isLive = H.GetLevels(itemID)
  if levels and #levels > 0 then
    local avail = 0
    for _, lv in ipairs(levels) do
      avail = avail + (lv.qty or 0)
    end
    if needQty == 0 then
      local minP = levels[1] and levels[1].price or 0
      return 0, minP, avail, true, 0, 0
    end
    local rem = needQty
    local cost = 0
    local usedLevels = 0
    for _, lv in ipairs(levels) do
      local q = lv.qty or 0
      local p = lv.price or 0
      if q > 0 and rem > 0 then
        local take = math.min(rem, q)
        cost = cost + take * p
        rem = rem - take
        usedLevels = usedLevels + 1
      end
      if rem <= 0 then break end
    end
    if rem > 0 then
      -- На аукционе не хватает лотов для полного выкупа needQty!
      -- Возвращаем стоимость того, что есть + shortQty > 0
      local bought = needQty - rem
      local avg = (bought > 0) and math.floor(cost / bought + 0.5) or (levels[1] and levels[1].price or 0)
      return nil, avg, avail, true, rem, usedLevels
    end
    local avg = math.floor(cost / needQty + 0.5)
    return cost, avg, avail, true, 0, usedLevels
  end

  -- Фолбэк: справочная цена из каталога (до нажатия «Обновить цены»)
  local ref = H.GetRefPrice(itemID)
  if ref and ref > 0 then
    if needQty == 0 then
      return 0, ref, nil, false, 0, 0
    end
    return ref * needQty, ref, nil, false, 0, 0
  end
  return nil, nil, nil, false, needQty, 0
end

-- Оценивает один ящик для целевого количества crateQty (в режиме "bags" crateQty = сколько их лежит в сумках)
function H.EvaluateCrate(crate)
  local inBagCrates = H.GetItemCountSafe(crate.id)
  local targetQty = (cState.mode == "bags") and inBagCrates or cState.qty
  if targetQty < 1 then targetQty = 1 end

  local deduct = H.IsDeductActive()
  local buyCrateQty = targetQty
  if cState.mode == "bags" then
    buyCrateQty = 0
  elseif deduct then
    buyCrateQty = math.max(0, targetQty - inBagCrates)
  end

  local crateCost, crateAvg, crateAvail, crateLive, crateShort = H.CalcBookCost(crate.id, buyCrateQty)
  -- Также считаем цену 1 пустого ящика на рынке (для инфо и сортировки, даже если buyCrateQty == 0)
  local unitCrateCost = crateAvg
  if not unitCrateCost then
    local c1 = H.CalcBookCost(crate.id, 1)
    unitCrateCost = c1
  end

  local evalOpts = {}
  local bestOpt = nil
  local bestOptCost = nil

  for _, opt in ipairs(crate.options) do
    local needReag = opt.qty * targetQty
    local haveReag = H.GetItemCountSafe(opt.id)
    local buyReag = deduct and math.max(0, needReag - haveReag) or needReag
    local rCost, rAvg, rAvail, rLive, rShort, rLevels = H.CalcBookCost(opt.id, buyReag)

    local totalCost = nil
    if crateCost ~= nil and rCost ~= nil then
      totalCost = crateCost + rCost
    elseif buyCrateQty == 0 and rCost ~= nil then
      totalCost = rCost
    end

    local e = {
      id = opt.id,
      name = opt.name,
      perCrate = opt.qty,
      needQty = needReag,
      haveQty = haveReag,
      buyQty = buyReag,
      cost = rCost,
      avgUnit = rAvg,
      avail = rAvail,
      isLive = rLive,
      shortQty = rShort,
      usedLevels = rLevels,
      totalCost = totalCost,
      isBest = false,
    }
    table.insert(evalOpts, e)

    -- Выбираем самый дешёвый доступный реагент
    if rCost ~= nil then
      if bestOptCost == nil or rCost < bestOptCost then
        bestOptCost = rCost
        bestOpt = e
      end
    end
  end

  -- Сортируем варианты внутри ящика: сначала самые дешёвые доступные, потом те где не хватает / нет цены
  table.sort(evalOpts, function(a, b)
    local ac = a.cost or 999999999999
    local bc = b.cost or 999999999999
    if ac ~= bc then return ac < bc end
    return (a.name or "") < (b.name or "")
  end)

  if bestOpt then
    bestOpt.isBest = true
  end

  local bestTotal = nil
  if bestOpt and bestOpt.cost ~= nil then
    if cState.mode == "bags" then
      bestTotal = bestOpt.cost
    elseif crateCost ~= nil then
      bestTotal = crateCost + bestOpt.cost
    end
  end

  local badgesEach = crate.badges or 5
  local badgesTotal = badgesEach * targetQty
  local rewardCopperTotal = (crate.rewardCopper or 0) * targetQty
  local costPerBadge = (bestTotal ~= nil and badgesTotal > 0) and math.floor(bestTotal / badgesTotal + 0.5) or nil
  local netCostPerBadge = nil
  if bestTotal ~= nil and badgesTotal > 0 then
    netCostPerBadge = math.floor(math.max(0, bestTotal - rewardCopperTotal) / badgesTotal + 0.5)
  end

  for _, o in ipairs(evalOpts) do
    if o.totalCost ~= nil and badgesTotal > 0 then
      o.costPerBadge = math.floor(o.totalCost / badgesTotal + 0.5)
    end
  end

  return {
    crate = crate,
    targetQty = targetQty,
    inBagCrates = inBagCrates,
    buyCrateQty = buyCrateQty,
    crateCost = crateCost,
    crateAvg = unitCrateCost,
    crateAvail = crateAvail,
    crateLive = crateLive,
    crateShort = crateShort,
    options = evalOpts,
    bestOpt = bestOpt,
    bestTotal = bestTotal,
    perOneTotal = (bestTotal and targetQty > 0) and math.floor(bestTotal / targetQty + 0.5) or nil,
    badgesEach = badgesEach,
    badgesTotal = badgesTotal,
    rewardCopperTotal = rewardCopperTotal,
    costPerBadge = costPerBadge,
    netCostPerBadge = netCostPerBadge,
  }
end

-- ==================== ПОКУПКА (2 ШАГА, 100% ЛЕГАЛЬНО) ====================

function H.CancelBuy(silent)
  local wasPending = (cState.pendingBuy ~= nil)
  cState.pendingBuy = nil
  if wasPending and C_AuctionHouse and C_AuctionHouse.CancelCommoditiesPurchase then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  end
  if cRefs.crateConfirmBtn then cRefs.crateConfirmBtn:Hide() end
  if cRefs.crateCancelBtn then cRefs.crateCancelBtn:Hide() end
  if cRefs.crateBuyBtn then cRefs.crateBuyBtn:Show() end
  if cRefs.reagConfirmBtn then cRefs.reagConfirmBtn:Hide() end
  if cRefs.reagCancelBtn then cRefs.reagCancelBtn:Hide() end
  if cRefs.reagBuyBtn then cRefs.reagBuyBtn:Show() end
  if not silent and wasPending then
    H.SetMsg("Покупка отменена.", 1.0, 0.78, 0.35)
  end
end

function H.StartStepBuy(step, itemID, qty, name, crateId)
  local isOpen = cState.host and cState.host.isAHOpen and cState.host.isAHOpen()
  if not isOpen then
    H.SetMsg("Сначала подойди к аукционисту и открой аукцион!", 1.0, 0.42, 0.42)
    return
  end
  qty = math.floor(tonumber(qty) or 0)
  if qty <= 0 then
    H.SetMsg("Количество должно быть больше 0!", 1.0, 0.42, 0.42)
    return
  end
  H.CancelBuy(true)
  cState.pendingBuy = {
    step = step,
    itemID = itemID,
    qty = qty,
    name = name,
    crateId = crateId,
  }
  H.SetMsg(string.format("Запрашиваю цену АН: %d шт (%s)...", qty, name), 0.3, 0.85, 1.0)
  local ok = pcall(C_AuctionHouse.StartCommoditiesPurchase, itemID, qty)
  if not ok then
    cState.pendingBuy = nil
    H.SetMsg("Не удалось начать покупку (аукцион занят или нет лотов).", 1.0, 0.42, 0.42)
  end
end

function H.ConfirmStepBuy()
  local pb = cState.pendingBuy
  if not pb then return end
  H.SetMsg("Подтверждаю выкуп...", 0.3, 0.85, 1.0)
  local ok = pcall(C_AuctionHouse.ConfirmCommoditiesPurchase, pb.itemID, pb.qty)
  if not ok then
    H.CancelBuy(true)
    H.SetMsg("Ошибка подтверждения покупки.", 1.0, 0.42, 0.42)
  end
end

-- ==================== СКАНИРОВАНИЕ ЦЕН ====================

function H.StartScanItems(itemsList, labelDone)
  local isOpen = cState.host and cState.host.isAHOpen and cState.host.isAHOpen()
  if not isOpen then
    H.SetMsg("Сначала подойди к аукционисту и открой аукцион!", 1.0, 0.42, 0.42)
    return
  end
  if NS.Scanner.IsRunning() then
    NS.Scanner.Stop()
    if cRefs.scanBtn then cRefs.scanBtn:SetText("Обновить цены") end
    H.SetMsg("Сканирование остановлено.", 1.0, 0.78, 0.35)
    return
  end
  if #itemsList == 0 then
    H.SetMsg("Нет предметов для сканирования (в сумках пусто).", 1.0, 0.78, 0.35)
    return
  end
  if cRefs.scanBtn then cRefs.scanBtn:SetText("Стоп (" .. #itemsList .. ")") end
  H.SetMsg(string.format("Сканирую %d позиций на аукционе...", #itemsList), 0.3, 0.85, 1.0)

  NS.Scanner.StartBatch(
    itemsList,
    function(item, levels)
      cState.livePrices[item.id] = levels
      if cState.host and cState.host.saveScannedLevels then
        cState.host.saveScannedLevels(item.id, item.name, levels)
      end
      Crates.Refresh()
    end,
    function(idx, total, item)
      if cRefs.scanBtn then cRefs.scanBtn:SetText(string.format("Стоп (%d/%d)", idx, total)) end
      H.SetMsg(string.format("Скан %d / %d: %s", idx, total, item.name or ""), 0.3, 0.85, 1.0)
    end,
    function(stopped)
      if cRefs.scanBtn then cRefs.scanBtn:SetText("Обновить цены") end
      Crates.Refresh()
      if stopped then
        H.SetMsg("Скан остановлен.", 1.0, 0.78, 0.35)
      else
        H.SetMsg(labelDone or "Готово! Все цены ящиков и реагентов обновлены!", 0.25, 0.95, 0.55)
      end
    end
  )
end

function H.ScanCurrentView()
  local list = {}
  local seen = {}
  local crates = NS.CratesData or {}
  for _, cr in ipairs(crates) do
    local include = false
    if cState.mode == "bags" then
      include = (H.GetItemCountSafe(cr.id) > 0)
    else
      include = (cState.tierFilter == 0 or cr.tier == cState.tierFilter)
    end
    if include then
      if cState.mode == "all" and not seen[cr.id] then
        seen[cr.id] = true
        table.insert(list, { id = cr.id, name = cr.name, cat = "crates" })
      end
      for _, opt in ipairs(cr.options) do
        if not seen[opt.id] then
          seen[opt.id] = true
          table.insert(list, { id = opt.id, name = opt.name, cat = "crates_reag" })
        end
      end
    end
  end
  H.StartScanItems(
    list,
    (cState.mode == "bags")
      and "Готово! Цены наполнения для всех твоих ящиков в сумках обновлены!"
      or "Готово! Актуальные цены ящиков и реагентов загружены!"
  )
end

function H.ScanSingleCrate(crateId)
  local cr = NS.CratesById and NS.CratesById[crateId]
  if not cr then return end
  local list = {}
  if cState.mode == "all" then
    table.insert(list, { id = cr.id, name = cr.name, cat = "crates" })
  end
  for _, opt in ipairs(cr.options) do
    table.insert(list, { id = opt.id, name = opt.name, cat = "crates_reag" })
  end
  H.StartScanItems(list, string.format("Обновил стакан: %s!", cr.shortName))
end

-- ==================== ОБНОВЛЕНИЕ ПРАВОЙ ПАНЕЛИ (ПЛАН ПОКУПКИ) ====================

function H.FormatMoneyCell(copper, isLive)
  if copper == nil then
    return "|cff64748b--|r"
  end
  if copper == 0 then
    return "|cff34d3990c (есть!)|r"
  end
  local txt = NS.FormatMoneyPlain(copper)
  if not isLive then
    return "|cff94a3b8~" .. txt .. "|r"
  end
  return txt
end

function H.BuildBookPreviewText(itemID, buyQty)
  local levels = H.GetLevels(itemID)
  if not levels or #levels == 0 then
    local rp = H.GetRefPrice(itemID)
    if rp then
      return string.format("|cff94a3b8Нет живого скана (каталог ~%s/шт). Жми «Обновить»!|r", NS.FormatMoneyPlain(rp))
    end
    return "|cff94a3b8Нет данных стакана — нажми «Обновить цены».|r"
  end
  local lines = {}
  local rem = math.max(0, buyQty or 0)
  local maxShow = math.min(4, #levels)
  for i = 1, maxShow do
    local lv = levels[i]
    local q = lv.qty or 0
    local p = lv.price or 0
    local mark = ""
    if rem > 0 then
      local take = math.min(rem, q)
      rem = rem - take
      mark = string.format(" |cff34d399(берём %d)|r", take)
    end
    table.insert(lines, string.format("  %d. %d шт x %s%s", i, q, NS.FormatMoneyPlain(p), mark))
  end
  if #levels > maxShow then
    table.insert(lines, string.format("  |cff64748b...ещё уровней: %d|r", #levels - maxShow))
  end
  return table.concat(lines, "\n")
end

function H.RefreshRightPanel()
  if not cRefs.rightPane then return end

  local cr = cState.selectedCrateId and NS.CratesById and NS.CratesById[cState.selectedCrateId]
  if not cr then
    cRefs.selCrateIcon:SetTexture(134400)
    cRefs.selCrateTitle:SetText("|cff94a3b8Выбери ящик или реагент слева|r")
    cRefs.selCrateSub:SetText("Кликни по любому ящику слева, чтобы раскрыть варианты заполнения и купить в 2 шага.")
    cRefs.crateInfoText:SetText("")
    cRefs.crateBookText:SetText("")
    cRefs.reagInfoText:SetText("")
    cRefs.reagBookText:SetText("")
    cRefs.totalSummaryText:SetText("")
    cRefs.crateBuyBtn:SetEnabledVisual(false)
    cRefs.reagBuyBtn:SetEnabledVisual(false)
    cRefs.scanOneBtn:SetEnabledVisual(false)
    cRefs.syncBoughtBtn:Hide()
    return
  end

  cRefs.scanOneBtn:SetEnabledVisual(true)
  local ev = H.EvaluateCrate(cr)

  -- Подбираем выбранный реагент (если не задан или не принадлежит этому ящику -> берём самый дешёвый)
  local selOpt = nil
  if cState.selectedReagentId then
    for _, o in ipairs(ev.options) do
      if o.id == cState.selectedReagentId then
        selOpt = o
        break
      end
    end
  end
  if not selOpt then
    selOpt = ev.bestOpt or ev.options[1]
    if selOpt then
      cState.selectedReagentId = selOpt.id
    end
  end

  cRefs.selCrateIcon:SetTexture(H.GetItemIconSafe(cr.id) or 134400)
  local qClr = (cr.quality == 2) and "|cff34d399" or "|cffffd100"
  cRefs.selCrateTitle:SetText(qClr .. cr.shortName .. "|r")
  local qWord = (cr.quality == 2) and "|cff34d399Зелёный x2|r" or "|cffffffffБелый|r"
  local bh = GapScannerDB and GapScannerDB.buyHistory and GapScannerDB.buyHistory[cr.id]
  local avgBuyU = (type(bh) == "table" and (bh.avgUnit or 0) > 0) and bh.avgUnit or 0
  local fs = (NS.RiskGuard and NS.RiskGuard.ComputeFIFOState and GapScannerDB) and NS.RiskGuard.ComputeFIFOState(GapScannerDB) or nil
  local lastSale = fs and fs.lastSaleByItem and fs.lastSaleByItem[cr.id] or nil
  local liveMin = ev.crateAvg or 0
  local histBits = { string.format("%s • |cff38bdf8%d бадж.|r • Деп 1c", qWord, ev.badgesEach) }
  if avgBuyU > 0 then
    table.insert(histBits, "Ср.закуп: " .. NS.FormatMoneyPlain(avgBuyU))
  end
  if lastSale and (lastSale.unitPrice or 0) > 0 then
    local ageH = math.max(0, math.floor((time() - (lastSale.ts or time())) / 3600))
    local margin = (liveMin > 0) and (math.floor(lastSale.unitPrice * 0.95) - liveMin) or nil
    local mStr = ""
    if margin then
      mStr = string.format(" (%s%s)", margin >= 0 and "|cff34d399+" or "|cffff6b6b-", NS.FormatMoneyPlain(math.abs(margin)) .. "|r")
    end
    table.insert(histBits, string.format("Посл.прод: %s (%dч назад)%s", NS.FormatMoneyPlain(lastSale.unitPrice), ageH, mStr))
  end
  cRefs.selCrateSub:SetText(table.concat(histBits, " • "))
  if cRefs.goToBuyCrateBtn then cRefs.goToBuyCrateBtn:SetEnabledVisual(true) end

  -- ===== ШАГ 1: ПУСТЫЕ ЯЩИКИ =====
  local pending = cState.pendingBuy
  local isCratePending = pending and pending.step == "crate"
  local isReagPending = pending and pending.step == "reagent"

  if not isCratePending then
    cRefs.crateQtyInput:SetText(tostring(ev.buyCrateQty))
  end

  if ev.buyCrateQty == 0 then
    cRefs.crateInfoText:SetText(string.format(
      "|cff34d399Ящики уже в сумке (%d шт)! Покупать пустые не нужно — сразу к Шагу 2.|r",
      ev.inBagCrates
    ))
    cRefs.crateBuyBtn:SetText("Ящики уже есть")
    cRefs.crateBuyBtn:SetEnabledVisual(false)
  else
    local cPriceTxt = ev.crateCost and NS.FormatMoneyPlain(ev.crateCost) or "|cffff6b6bмало на АН / нет цены|r"
    local cAvailTxt = ev.crateAvail and (ev.crateAvail .. " шт") or "?"
    if ev.crateShort and ev.crateShort > 0 and ev.crateAvail then
      cPriceTxt = string.format("|cffff6b6bНа АН только %d из %d шт!|r", ev.crateAvail, ev.buyCrateQty)
    end
    cRefs.crateInfoText:SetText(string.format(
      "Докупить: |cffffffff%d шт|r (на АН: %s) • Сумма: %s",
      ev.buyCrateQty, cAvailTxt, cPriceTxt
    ))
    cRefs.crateBuyBtn:SetText(string.format("1. Купить ящики (%d)", ev.buyCrateQty))
    local ahOpen = cState.host and cState.host.isAHOpen and cState.host.isAHOpen()
    cRefs.crateBuyBtn:SetEnabledVisual(ahOpen and true or false)
  end
  cRefs.crateBookText:SetText(H.BuildBookPreviewText(cr.id, ev.buyCrateQty))

  -- Если в сумке/недавней покупке есть другое число ящиков (например, купил 6 вместо 7!) -> показываем быструю кнопку синхронизации!
  local boughtNow = cState.lastBoughtCrates[cr.id] or 0
  local effectiveOwned = math.max(ev.inBagCrates, boughtNow)
  if cState.mode == "all" and effectiveOwned > 0 and effectiveOwned ~= ev.targetQty then
    cRefs.syncBoughtBtn:SetText(string.format("Пересчитать под %d ящ.", effectiveOwned))
    cRefs.syncBoughtBtn:Show()
  else
    cRefs.syncBoughtBtn:Hide()
  end

  -- ===== ШАГ 2: РЕАГЕНТ =====
  if selOpt then
    cRefs.selReagIcon:SetTexture(H.GetItemIconSafe(selOpt.id) or 134400)
    local bestBadge = selOpt.isBest and " |cff34d399[ЛУЧШИЙ]|r" or ""
    cRefs.selReagTitle:SetText("|cff38bdf8" .. selOpt.name .. "|r" .. bestBadge)

    if not isReagPending then
      cRefs.reagQtyInput:SetText(tostring(selOpt.buyQty))
    end

    local rAvailTxt = selOpt.avail and (selOpt.avail .. " шт") or "?"
    if selOpt.buyQty == 0 then
      cRefs.reagInfoText:SetText(string.format(
        "|cff34d399Хватает в сумках! (надо %d, есть %d шт)|r",
        selOpt.needQty, selOpt.haveQty
      ))
      cRefs.reagBuyBtn:SetText("Реагента хватает")
      cRefs.reagBuyBtn:SetEnabledVisual(false)
    else
      local rPriceTxt = selOpt.cost and NS.FormatMoneyPlain(selOpt.cost) or "|cffff6b6bмало на АН / нет цены|r"
      if selOpt.shortQty and selOpt.shortQty > 0 and selOpt.avail then
        rPriceTxt = string.format("|cffff6b6bНа АН только %d из %d шт!|r", selOpt.avail, selOpt.buyQty)
      end
      cRefs.reagInfoText:SetText(string.format(
        "Надо %d (%d/ящ) • В сумке: %d • Купить: |cffffffff%d|r (АН: %s)\nСумма: %s",
        selOpt.needQty, selOpt.perCrate, selOpt.haveQty, selOpt.buyQty, rAvailTxt, rPriceTxt
      ))
      cRefs.reagBuyBtn:SetText(string.format("2. Купить реагент (%d)", selOpt.buyQty))
      local ahOpen = cState.host and cState.host.isAHOpen and cState.host.isAHOpen()
      cRefs.reagBuyBtn:SetEnabledVisual(ahOpen and true or false)
    end
    cRefs.reagBookText:SetText(H.BuildBookPreviewText(selOpt.id, selOpt.buyQty))

    -- Итого по связке (явно показываем: пуст. ящ. + реагент = ИТОГО и цену за 1 бадж!)
    if selOpt.totalCost ~= nil then
      local liveMark = (selOpt.isLive and (ev.buyCrateQty == 0 or ev.crateLive)) and "" or " |cff94a3b8(~)|r"
      local cpb = selOpt.costPerBadge and string.format(" • |cff34d399%s/бадж|r", NS.FormatMoneyPlain(selOpt.costPerBadge)) or ""
      if cState.mode == "all" and ev.crateCost ~= nil and ev.buyCrateQty > 0 then
        cRefs.totalSummaryText:SetText(string.format(
          "|cffffffffИтого (%d шт):|r %s + %s = |cffffd100%s|r%s%s",
          ev.targetQty, NS.FormatMoneyPlain(ev.crateCost), NS.FormatMoneyPlain(selOpt.cost or 0),
          NS.FormatMoneyPlain(selOpt.totalCost), cpb, liveMark
        ))
      else
        cRefs.totalSummaryText:SetText(string.format(
          "|cffffffffИтого (%d шт • %d бадж.):|r |cffffd100%s|r%s%s",
          ev.targetQty, ev.badgesTotal, NS.FormatMoneyPlain(selOpt.totalCost), cpb, liveMark
        ))
      end
    else
      cRefs.totalSummaryText:SetText("|cff94a3b8Нажми «Обновить цены», чтобы посчитать точную смету по стакану.|r")
    end
  end
end

-- ==================== ПОСТРОЕНИЕ И ОТРИСОВКА ТАБЛИЦЫ (АККОРДЕОН) ====================

function H.AcquireRow(idx)
  local row = cState.rowPool[idx]
  if row then return row end

  row = CreateFrame("Button", nil, cRefs.listChild, "BackdropTemplate")
  row:SetSize(568, 26)
  row:SetBackdrop(BACKDROP_MAIN)

  row.accent = row:CreateTexture(nil, "ARTWORK")
  row.accent:SetWidth(3)
  row.accent:SetPoint("TOPLEFT", 0, 0)
  row.accent:SetPoint("BOTTOMLEFT", 0, 0)

  row.toggleFs = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.toggleFs:SetPoint("LEFT", 6, 0)
  row.toggleFs:SetWidth(20)
  row.toggleFs:SetJustifyH("CENTER")

  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(18, 18)
  row.icon:SetPoint("LEFT", 28, 0)

  row.nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.nameFs:SetPoint("LEFT", 48, 0)
  row.nameFs:SetWidth(166)
  row.nameFs:SetJustifyH("LEFT")
  row.nameFs:SetWordWrap(false)
  if row.nameFs.SetMaxLines then row.nameFs:SetMaxLines(1) end

  row.col1 = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.col1:SetPoint("LEFT", 216, 0)
  row.col1:SetWidth(42)
  row.col1:SetJustifyH("RIGHT")

  row.col2 = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.col2:SetPoint("LEFT", 260, 0)
  row.col2:SetWidth(72)
  row.col2:SetJustifyH("RIGHT")

  row.col3 = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.col3:SetPoint("LEFT", 334, 0)
  row.col3:SetWidth(78)
  row.col3:SetJustifyH("RIGHT")

  row.col4 = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.col4:SetPoint("LEFT", 414, 0)
  row.col4:SetWidth(76)
  row.col4:SetJustifyH("RIGHT")

  row.col5 = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.col5:SetPoint("LEFT", 492, 0)
  row.col5:SetWidth(72)
  row.col5:SetJustifyH("RIGHT")

  row:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.85, 1.0, 0.9)
    local d = self._data
    if not d then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if d.kind == "crate" then
      local ev = d.ev
      local qTxt = (ev.crate.quality == 2) and "Необычный (Зелёный, x2 баджей)" or "Обычный (Белый, сырьё)"
      GameTooltip:AddLine(ev.crate.name, ev.crate.quality == 2 and 0.25 or 1.0, ev.crate.quality == 2 and 0.95 or 0.82, ev.crate.quality == 2 and 0.55 or 0.0)
      GameTooltip:AddLine(string.format("%s • %s (требуется %d ур.)", qTxt, ev.crate.tierLabel, ev.crate.reqLvl), 0.7, 0.8, 0.9)
      GameTooltip:AddDoubleLine(
        "Награда (Благосклонность торговцев):",
        string.format("%d бадж./шт (всего: %d бадж.)", ev.badgesEach, ev.badgesTotal),
        0.85, 0.88, 0.92, 0.35, 0.88, 1.0
      )
      if ev.costPerBadge then
        GameTooltip:AddDoubleLine(
          "Цена за 1 бадж:",
          NS.FormatMoneyPlain(ev.costPerBadge),
          0.85, 0.88, 0.92, 0.25, 0.95, 0.55
        )
        if ev.rewardCopperTotal > 0 and ev.netCostPerBadge then
          GameTooltip:AddDoubleLine(
            string.format("С учётом возврата от NPC (%s):", NS.FormatMoneyPlain(ev.rewardCopperTotal)),
            NS.FormatMoneyPlain(ev.netCostPerBadge) .. "/бадж",
            0.70, 0.78, 0.86, 1.0, 0.88, 0.35
          )
        end
      end
      GameTooltip:AddLine(string.format("Расчёт на: %d шт | В сумке: %d шт | На АН: %s", ev.targetQty, ev.inBagCrates, ev.crateAvail and (ev.crateAvail .. " шт") or "--"), 0.9, 0.9, 0.9)
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("Варианты заполнения (от самого дешёвого):", 0.3, 0.95, 0.7)
      for _, o in ipairs(ev.options) do
        local pStr = o.cost and NS.FormatMoneyPlain(o.cost) or (o.shortQty and o.shortQty > 0 and "мало на АН" or "--")
        local cpbStr = o.costPerBadge and (" (" .. NS.FormatMoneyPlain(o.costPerBadge) .. "/б)") or ""
        local bestStr = o.isBest and " [ЛУЧШИЙ]" or ""
        local bagStr = (H.IsDeductActive() and o.haveQty > 0) and string.format(" (в сумке %d)", o.haveQty) or ""
        GameTooltip:AddDoubleLine(
          string.format("  %dx %s%s%s", o.needQty, o.name, bagStr, bestStr),
          pStr .. cpbStr,
          o.isBest and 0.25 or 0.9, o.isBest and 0.95 or 0.9, o.isBest and 0.55 or 0.9,
          1.0, 0.88, 0.4
        )
      end
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("ЛКМ — развернуть/свернуть список реагентов и выбрать ящик.", 0.6, 0.75, 0.85)
    elseif d.kind == "reagent" then
      local ev = d.ev
      local opt = d.opt
      GameTooltip:AddLine(opt.name, 0.25, 0.85, 1.0)
      GameTooltip:AddLine(string.format("Для ящика: %s (%d бадж./шт)", ev.crate.shortName, ev.badgesEach), 0.85, 0.85, 0.85)
      GameTooltip:AddLine(string.format("На 1 ящик: %d шт | На %d ящ.: %d шт", opt.perCrate, ev.targetQty, opt.needQty), 0.9, 0.9, 0.9)
      GameTooltip:AddLine(string.format("В сумке: %d шт | Докупить: %d шт", opt.haveQty, opt.buyQty), 0.35, 0.95, 0.65)
      if opt.avail then
        GameTooltip:AddLine(string.format("Доступно на АН: %d шт (уровней стакана для выкупа: %d)", opt.avail, opt.usedLevels or 0), 0.6, 0.85, 1.0)
      end
      if opt.cost then
        GameTooltip:AddLine("Цена выкупа реагента: " .. NS.FormatMoneyPlain(opt.cost), 1.0, 0.85, 0.2)
      end
      if opt.totalCost then
        local cpbTxt = opt.costPerBadge and string.format(" (%s / бадж)", NS.FormatMoneyPlain(opt.costPerBadge)) or ""
        GameTooltip:AddLine("ИТОГО (ящики + реагент): " .. NS.FormatMoneyPlain(opt.totalCost) .. cpbTxt, 0.25, 0.95, 0.55)
      end
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("ЛКМ — выбрать этот реагент для покупки в правой панели!", 0.6, 0.75, 0.85)
    end
    GameTooltip:Show()
  end)

  row:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(self._brdrR or 0.14, self._brdrG or 0.20, self._brdrB or 0.28, 0.8)
    GameTooltip:Hide()
  end)

  row:SetScript("OnClick", function(self)
    local d = self._data
    if not d then return end
    H.CancelBuy(true)
    if d.kind == "crate" then
      local cid = d.ev.crate.id
      cState.expanded[cid] = not cState.expanded[cid]
      cState.selectedCrateId = cid
      cState.selectedReagentId = d.ev.bestOpt and d.ev.bestOpt.id or (d.ev.options[1] and d.ev.options[1].id)
      Crates.Refresh()
    elseif d.kind == "reagent" then
      cState.selectedCrateId = d.ev.crate.id
      cState.selectedReagentId = d.opt.id
      Crates.Refresh()
    end
  end)

  cState.rowPool[idx] = row
  return row
end

function H.UpdateTopControlsVisual()
  -- Кнопки режима
  if cRefs.modeAllBtn and cRefs.modeBagsBtn then
    local totalBagCrates = 0
    local bagTypes = 0
    for _, cr in ipairs(NS.CratesData or {}) do
      local cnt = H.GetItemCountSafe(cr.id)
      if cnt > 0 then
        totalBagCrates = totalBagCrates + cnt
        bagTypes = bagTypes + 1
      end
    end
    cRefs.modeBagsBtn:SetText(string.format("Мои ящики в сумке (%d)", totalBagCrates))

    if cState.mode == "all" then
      cRefs.modeAllBtn:SetBaseColor(0.06, 0.44, 0.42)
      cRefs.modeBagsBtn:SetBaseColor(0.10, 0.14, 0.20)
    else
      cRefs.modeAllBtn:SetBaseColor(0.10, 0.14, 0.20)
      cRefs.modeBagsBtn:SetBaseColor(0.14, 0.42, 0.26)
    end
  end

  -- Тиры и пресеты кол-ва
  local isMarket = (cState.mode == "all")
  for tierKey, tb in pairs(cState.tierBtns) do
    if isMarket then tb:Show() else tb:Hide() end
    if cState.tierFilter == tierKey then
      tb:SetBaseColor(0.08, 0.38, 0.48)
    else
      tb:SetBaseColor(0.10, 0.14, 0.20)
    end
  end

  for qVal, qb in pairs(cState.qtyBtns) do
    if isMarket then qb:Show() else qb:Hide() end
    if cState.qty == qVal then
      qb:SetBaseColor(0.08, 0.42, 0.36)
    else
      qb:SetBaseColor(0.10, 0.14, 0.20)
    end
  end
  if cRefs.qtyLabel then if isMarket then cRefs.qtyLabel:Show() else cRefs.qtyLabel:Hide() end end
  if cRefs.qtyInput then
    if isMarket then
      cRefs.qtyInput:Show()
      if not cRefs.qtyInput:HasFocus() then
        cRefs.qtyInput:SetText(tostring(cState.qty))
      end
    else
      cRefs.qtyInput:Hide()
    end
  end

  if cRefs.sortBtn then
    local lblMap = {
      badge = "Сорт: Цена/бадж",
      cost = "Сорт: Итого",
      tier = "Сорт: Уровень",
      badges = "Сорт: Баджи",
      crate = "Сорт: Пуст. ящ.",
      reag = "Сорт: Реагент",
    }
    cRefs.sortBtn:SetText(lblMap[cState.sortMode] or "Сорт: Цена/бадж")
  end
  for k, hb in pairs(cState.hdrBtns or {}) do
    if hb and hb.fs then
      if cState.sortMode == k then
        local dirMark = cState.sortDesc and " (-)" or " (+)"
        hb.fs:SetText("|cff00e5ff" .. hb._baseTitle .. dirMark .. "|r")
      else
        hb.fs:SetText("|cffffd100" .. hb._baseTitle .. "|r")
      end
    end
  end
  if cRefs.deductCb then
    cRefs.deductCb:SetChecked(H.IsDeductActive())
  end
  if cRefs.deductLbl then
    if isMarket then
      cRefs.deductLbl:SetText("Вычитать из сумок (показать только докупку)")
    else
      cRefs.deductLbl:SetText("Вычитать реагенты из сумок")
    end
  end
end

function Crates.Refresh()
  if not cRefs.root then return end
  H.UpdateTopControlsVisual()

  -- 1. Оцениваем видимые ящики
  local evaluated = {}
  local bagCratesTotal = 0
  local bagBadgesTotal = 0
  local bagFillGrandTotal = 0
  local bagHasAllPrices = true
  local liveScannedCount = 0

  for _, cr in ipairs(NS.CratesData or {}) do
    local inBag = H.GetItemCountSafe(cr.id)
    if inBag > 0 then
      bagCratesTotal = bagCratesTotal + inBag
      bagBadgesTotal = bagBadgesTotal + inBag * (cr.badges or 5)
    end

    local pass = false
    if cState.mode == "bags" then
      pass = (inBag > 0)
    else
      pass = (cState.tierFilter == 0 or cr.tier == cState.tierFilter)
    end
    if pass then
      local ev = H.EvaluateCrate(cr)
      table.insert(evaluated, ev)
      if ev.crateLive or (ev.bestOpt and ev.bestOpt.isLive) then
        liveScannedCount = liveScannedCount + 1
      end
      if cState.mode == "bags" then
        if ev.bestTotal ~= nil then
          bagFillGrandTotal = bagFillGrandTotal + ev.bestTotal
        else
          bagHasAllPrices = false
        end
      end
    end
  end

  -- 2. Сортировка ящиков (по умолчанию — минимальная цена за 1 бадж!)
  local desc = cState.sortDesc and true or false
  local sm = cState.sortMode or "badge"
  local function GetSortMetric(ev)
    if sm == "badge" then return ev.costPerBadge
    elseif sm == "cost" then return ev.bestTotal
    elseif sm == "badges" then return ev.badgesTotal
    elseif sm == "crate" then return ev.crateCost
    elseif sm == "reag" then return ev.bestOpt and ev.bestOpt.cost or nil
    else return ev.crate.tier * 1000000 + (ev.costPerBadge or 999999)
    end
  end
  table.sort(evaluated, function(a, b)
    local va = GetSortMetric(a)
    local vb = GetSortMetric(b)
    if va == nil and vb == nil then return a.crate.id < b.crate.id end
    if va == nil then return false end
    if vb == nil then return true end
    if va ~= vb then
      if desc then return va > vb else return va < vb end
    end
    local ac = a.costPerBadge or 999999999999
    local bc = b.costPerBadge or 999999999999
    if ac ~= bc then return ac < bc end
    return a.crate.id < b.crate.id
  end)

  -- Автовыбор первого ящика если ещё ничего не выбрано
  if (not cState.selectedCrateId) and #evaluated > 0 then
    cState.selectedCrateId = evaluated[1].crate.id
    cState.selectedReagentId = evaluated[1].bestOpt and evaluated[1].bestOpt.id or nil
  end

  -- 3. Верхняя строка сводки (Summary) с учётом баджей!
  if cState.mode == "bags" then
    if #evaluated == 0 then
      cRefs.summaryText:SetText("|cff94a3b8В сумках сейчас нет пустых «Перехваченных ящиков». Переключись на «Все ящики (рынок)» чтобы прицениться!|r")
    else
      local totStr = bagHasAllPrices
        and ("|cff34d399" .. NS.FormatMoneyPlain(bagFillGrandTotal) .. "|r")
        or ("|cffffd100" .. NS.FormatMoneyPlain(bagFillGrandTotal) .. "+ (жми «Обновить цены»)|r")
      local avgCpb = (bagBadgesTotal > 0 and bagFillGrandTotal > 0)
        and string.format(" (~%s/бадж)", NS.FormatMoneyPlain(math.floor(bagFillGrandTotal / bagBadgesTotal + 0.5)))
        or ""
      cRefs.summaryText:SetText(string.format(
        "|cffffffffМои ящики:|r %d вид. (%d шт = |cff38bdf8%d бадж.|r)  •  Наполнение ВСЕХ: %s%s",
        #evaluated, bagCratesTotal, bagBadgesTotal, totStr, avgCpb
      ))
    end
  else
    -- Ищем лучший по цене за 1 бадж среди отсканированных/доступных
    local topBadge = nil
    for _, ev in ipairs(evaluated) do
      if ev.costPerBadge ~= nil and (not topBadge or ev.costPerBadge < topBadge.costPerBadge) then
        topBadge = ev
      end
    end
    local bestLine = "|cff94a3b8Жми «Обновить цены» для живого расчёта цены за 1 бадж!|r"
    if topBadge then
      bestLine = string.format(
        "|cff34d399ТОП по баджам:|r |cffffd100%s|r (%s) = %s -> |cff34d399%s/бадж|r (|cff38bdf8%d бадж.|r)",
        topBadge.crate.shortName,
        topBadge.bestOpt and topBadge.bestOpt.name or "?",
        NS.FormatMoneyPlain(topBadge.bestTotal),
        NS.FormatMoneyPlain(topBadge.costPerBadge),
        topBadge.badgesTotal
      )
    end
    cRefs.summaryText:SetText(string.format(
      "Ящиков: %d (живых: %d)  •  %s",
      #evaluated, liveScannedCount, bestLine
    ))
  end

  -- 4. Разворачиваем плоский список строк (ящик + если развёрнут -> его реагенты)
  local flat = {}
  for _, ev in ipairs(evaluated) do
    table.insert(flat, { kind = "crate", ev = ev })
    if cState.expanded[ev.crate.id] then
      for _, opt in ipairs(ev.options) do
        table.insert(flat, { kind = "reagent", ev = ev, opt = opt })
      end
    end
  end
  cState.flatRows = flat

  -- Баннер пустого списка (например, нет ящиков в сумке)
  if #flat == 0 then
    cRefs.emptyBanner:SetText(
      "В сумках не найдено ни одного пустого «Перехваченного ящика».\n\nНажми «Все ящики (рынок)» сверху, чтобы посмотреть все 30 ящиков и сравнить цены!"
    )
    cRefs.emptyBanner:Show()
  else
    cRefs.emptyBanner:Hide()
  end

  -- 5. Отрисовываем строки пула
  local y = 0
  for i, item in ipairs(flat) do
    local row = H.AcquireRow(i)
    row._data = item
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", cRefs.listChild, "TOPLEFT", 0, -y)

    if item.kind == "crate" then
      local ev = item.ev
      local isExp = cState.expanded[ev.crate.id] and true or false
      local isSel = (cState.selectedCrateId == ev.crate.id)

      row:SetHeight(27)
      y = y + 29

      if isSel then
        row:SetBackdropColor(0.08, 0.22, 0.26, 0.96)
        row._brdrR, row._brdrG, row._brdrB = 0.0, 0.72, 0.86
      else
        row:SetBackdropColor(0.07, 0.10, 0.15, 0.95)
        row._brdrR, row._brdrG, row._brdrB = 0.16, 0.23, 0.32
      end
      row:SetBackdropBorderColor(row._brdrR, row._brdrG, row._brdrB, 0.85)

      local tierColors = {
        [1] = { 0.55, 0.75, 0.55 },
        [2] = { 0.30, 0.78, 0.95 },
        [3] = { 0.65, 0.48, 0.98 },
        [4] = { 1.00, 0.72, 0.20 },
      }
      local tc = tierColors[ev.crate.tier] or { 0.5, 0.7, 0.9 }
      row.accent:SetColorTexture(tc[1], tc[2], tc[3], 0.95)

      row.toggleFs:ClearAllPoints()
      row.toggleFs:SetPoint("LEFT", 5, 0)
      row.toggleFs:SetText(isExp and "|cff00e5ff[-]|r" or "|cff94a3b8[+]|r")
      row.icon:ClearAllPoints()
      row.icon:SetPoint("LEFT", 26, 0)
      row.icon:SetSize(18, 18)
      row.icon:SetTexture(H.GetItemIconSafe(ev.crate.id) or 134400)

      row.nameFs:ClearAllPoints()
      row.nameFs:SetPoint("LEFT", 48, 0)
      row.nameFs:SetWidth(166)
      local bagBadge = (ev.inBagCrates > 0) and string.format(" |cff38bdf8(%d)|r", ev.inBagCrates) or ""
      local nmClr = (ev.crate.quality == 2) and "|cff4ade80" or "|cffffffff"
      row.nameFs:SetText(nmClr .. ev.crate.shortName .. "|r" .. bagBadge)

      -- Кол.1: Баджи (Благосклонность торговцев за targetQty ящиков)
      local bClr = (ev.crate.quality == 2) and "|cff34d399" or "|cff38bdf8"
      row.col1:SetText(string.format("%s%d|r", bClr, ev.badgesTotal))

      -- Кол.2: Стоимость пустых ящиков
      if cState.mode == "bags" then
        row.col2:SetText("|cff34d399В сумке|r")
      elseif ev.buyCrateQty == 0 then
        row.col2:SetText("|cff34d399В сумке|r")
      elseif ev.crateShort and ev.crateShort > 0 and ev.crateAvail then
        row.col2:SetText("|cffff6b6bМало|r")
      else
        row.col2:SetText(H.FormatMoneyCell(ev.crateCost, ev.crateLive))
      end

      -- Кол.3: Лучший реагент + его цена
      if ev.bestOpt then
        local rTxt = H.FormatMoneyCell(ev.bestOpt.cost, ev.bestOpt.isLive)
        row.col3:SetText(rTxt)
      else
        row.col3:SetText("|cff64748b--|r")
      end

      -- Кол.4: ИТОГО (пуст. ящ. + лучший реагент)
      if ev.bestTotal ~= nil then
        local isLiveAll = (ev.bestOpt and ev.bestOpt.isLive) and (ev.buyCrateQty == 0 or ev.crateLive)
        local totClr = isLiveAll and "|cffffd100" or "|cff94a3b8~"
        row.col4:SetText(totClr .. NS.FormatMoneyPlain(ev.bestTotal) .. "|r")
      else
        row.col4:SetText("|cff64748b--|r")
      end

      -- Кол.5: Цена за 1 бадж (главная метрика топ-выгоды!)
      if ev.costPerBadge ~= nil then
        local isLiveAll = (ev.bestOpt and ev.bestOpt.isLive) and (ev.buyCrateQty == 0 or ev.crateLive)
        local cpbClr = isLiveAll and "|cff34d399" or "|cff94a3b8~"
        row.col5:SetText(cpbClr .. NS.FormatMoneyPlain(ev.costPerBadge) .. "|r")
      else
        row.col5:SetText("|cff64748b--|r")
      end

    elseif item.kind == "reagent" then
      local ev = item.ev
      local opt = item.opt
      local isSel = (cState.selectedCrateId == ev.crate.id and cState.selectedReagentId == opt.id)

      row:SetHeight(23)
      y = y + 24

      if isSel then
        row:SetBackdropColor(0.07, 0.24, 0.20, 0.96)
        row._brdrR, row._brdrG, row._brdrB = 0.16, 0.85, 0.58
      else
        row:SetBackdropColor(0.04, 0.06, 0.10, 0.92)
        row._brdrR, row._brdrG, row._brdrB = 0.11, 0.16, 0.22
      end
      row:SetBackdropBorderColor(row._brdrR, row._brdrG, row._brdrB, 0.7)

      if opt.isBest then
        row.accent:SetColorTexture(0.18, 0.85, 0.55, 0.95)
      else
        row.accent:SetColorTexture(0.18, 0.28, 0.38, 0.65)
      end

      row.toggleFs:ClearAllPoints()
      row.toggleFs:SetPoint("LEFT", 16, 0)
      row.toggleFs:SetText(opt.isBest and "|cff34d399*|r" or "|cff475569-|r")
      row.icon:ClearAllPoints()
      row.icon:SetPoint("LEFT", 36, 0)
      row.icon:SetSize(15, 15)
      row.icon:SetTexture(H.GetItemIconSafe(opt.id) or 134400)

      row.nameFs:ClearAllPoints()
      row.nameFs:SetPoint("LEFT", 55, 0)
      row.nameFs:SetWidth(159)
      local qtyNote
      if H.IsDeductActive() and opt.haveQty > 0 then
        if opt.buyQty == 0 then
          qtyNote = string.format(" |cff34d399(%d/%d)|r", opt.haveQty, opt.needQty)
        else
          qtyNote = string.format(" |cff38bdf8(куп.%d)|r", opt.buyQty)
        end
      else
        qtyNote = string.format(" |cff94a3b8(x%d)|r", opt.needQty)
      end
      local nameClr = opt.isBest and "|cff6ee7b7" or "|cffcbd5e1"
      row.nameFs:SetText(nameClr .. opt.name .. "|r" .. qtyNote)

      -- Кол.1: Доступно реагента на АН
      if opt.avail then
        local aClr = (opt.avail < opt.buyQty) and "|cffff6b6b" or "|cff94a3b8"
        row.col1:SetText(aClr .. tostring(opt.avail) .. "|r")
      else
        row.col1:SetText("|cff64748b--|r")
      end

      -- Кол.2: Бейдж ЛУЧШИЙ или цена за 1 шт
      if opt.isBest then
        row.col2:SetText("|cff34d399ЛУЧШИЙ|r")
      elseif opt.avgUnit then
        row.col2:SetText("|cff64748b" .. NS.FormatMoneyPlain(opt.avgUnit) .. "|r")
      else
        row.col2:SetText("")
      end

      -- Кол.3: Цена выкупа реагента
      if opt.buyQty == 0 then
        row.col3:SetText("|cff34d399Хватает!|r")
      elseif opt.shortQty and opt.shortQty > 0 and opt.avail then
        row.col3:SetText("|cffff6b6bМало|r")
      else
        row.col3:SetText(H.FormatMoneyCell(opt.cost, opt.isLive))
      end

      -- Кол.4: Итого (ящик + этот реагент)
      if opt.totalCost ~= nil then
        local liveAll = opt.isLive and (ev.buyCrateQty == 0 or ev.crateLive)
        local cClr = opt.isBest and "|cff34d399" or (liveAll and "|cffcbd5e1" or "|cff64748b~")
        row.col4:SetText(cClr .. NS.FormatMoneyPlain(opt.totalCost) .. "|r")
      else
        row.col4:SetText("|cff64748b--|r")
      end

      -- Кол.5: Цена за 1 бадж с этим реагентом
      if opt.costPerBadge ~= nil then
        local liveAll = opt.isLive and (ev.buyCrateQty == 0 or ev.crateLive)
        local cClr = opt.isBest and "|cff34d399" or (liveAll and "|cff94a3b8" or "|cff64748b~")
        row.col5:SetText(cClr .. NS.FormatMoneyPlain(opt.costPerBadge) .. "|r")
      else
        row.col5:SetText("|cff64748b--|r")
      end
    end

    row:Show()
  end

  for i = #flat + 1, #cState.rowPool do
    cState.rowPool[i]:Hide()
  end
  cRefs.listChild:SetHeight(math.max(1, y + 6))

  H.RefreshRightPanel()
end

-- ==================== ПОСТРОЕНИЕ UI ВКЛАДКИ «ЯЩИКИ» ====================

function Crates.Build(parent, hostCallbacks)
  if cRefs.root then return end
  cState.host = hostCallbacks or {}
  cRefs.root = parent
  H.LoadSettings()

  -- ===== ВЕРХНЯЯ ПАНЕЛЬ 1: Режим + Уровни + Обновить цены =====
  local topBar1 = CreateFrame("Frame", nil, parent)
  topBar1:SetPoint("TOPLEFT", 8, -8)
  topBar1:SetPoint("TOPRIGHT", -8, -8)
  topBar1:SetHeight(24)

  local modeAllBtn = H.CreateBtn(topBar1, 134, 22, "Все ящики (рынок)", 0.06, 0.44, 0.42)
  modeAllBtn:SetPoint("LEFT", topBar1, "LEFT", 0, 0)
  cRefs.modeAllBtn = modeAllBtn
  modeAllBtn:SetScript("OnClick", function()
    H.CancelBuy(true)
    cState.mode = "all"
    cState.selectedCrateId = nil
    cState.selectedReagentId = nil
    Crates.Refresh()
  end)

  local modeBagsBtn = H.CreateBtn(topBar1, 152, 22, "Мои ящики в сумке (0)", 0.10, 0.14, 0.20)
  modeBagsBtn:SetPoint("LEFT", modeAllBtn, "RIGHT", 6, 0)
  cRefs.modeBagsBtn = modeBagsBtn
  modeBagsBtn:SetScript("OnClick", function()
    H.CancelBuy(true)
    cState.mode = "bags"
    cState.selectedCrateId = nil
    cState.selectedReagentId = nil
    -- В режиме «Мои ящики» удобно сразу раскрыть имеющиеся ящики!
    for _, cr in ipairs(NS.CratesData or {}) do
      if H.GetItemCountSafe(cr.id) > 0 then
        cState.expanded[cr.id] = true
      end
    end
    Crates.Refresh()
  end)

  local tierDefs = {
    { key = 0, label = "Все",       w = 38 },
    { key = 1, label = "Ученик",    w = 56 },
    { key = 2, label = "Подмаст.",  w = 64 },
    { key = 3, label = "Умелец",    w = 56 },
    { key = 4, label = "Искусник",  w = 64 },
  }
  local tx = 298
  for _, td in ipairs(tierDefs) do
    local tb = H.CreateBtn(topBar1, td.w, 22, td.label, 0.10, 0.14, 0.20)
    tb:SetPoint("LEFT", topBar1, "LEFT", tx, 0)
    tx = tx + td.w + 4
    local tk = td.key
    tb:SetScript("OnClick", function()
      cState.tierFilter = tk
      H.SaveSettings()
      Crates.Refresh()
    end)
    cState.tierBtns[tk] = tb
  end

  local scanBtn = H.CreateBtn(topBar1, 128, 22, "Обновить цены", 0.0, 0.48, 0.58)
  scanBtn:SetPoint("RIGHT", topBar1, "RIGHT", 0, 0)
  cRefs.scanBtn = scanBtn
  scanBtn:SetScript("OnClick", function()
    H.ScanCurrentView()
  end)

  local expAllBtn = H.CreateBtn(topBar1, 86, 22, "Разв. / Св.", 0.14, 0.20, 0.30)
  expAllBtn:SetPoint("RIGHT", scanBtn, "LEFT", -6, 0)
  expAllBtn:SetScript("OnClick", function()
    local anyOpen = false
    for _, cr in ipairs(NS.CratesData or {}) do
      if cState.expanded[cr.id] then anyOpen = true break end
    end
    for _, cr in ipairs(NS.CratesData or {}) do
      cState.expanded[cr.id] = not anyOpen
    end
    Crates.Refresh()
  end)

  -- ===== ВЕРХНЯЯ ПАНЕЛЬ 2: Кол-во ящиков (1/5/10/15/20 + своё) + Вычитать из сумок + Сортировка =====
  local topBar2 = CreateFrame("Frame", nil, parent)
  topBar2:SetPoint("TOPLEFT", 8, -36)
  topBar2:SetPoint("TOPRIGHT", -8, -36)
  topBar2:SetHeight(24)

  local qtyLabel = topBar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  qtyLabel:SetPoint("LEFT", topBar2, "LEFT", 0, 0)
  qtyLabel:SetText("Ящиков:")
  cRefs.qtyLabel = qtyLabel

  local qx = 56
  for _, qv in ipairs({ 1, 5, 10, 15, 20 }) do
    local qb = H.CreateBtn(topBar2, 32, 22, tostring(qv), 0.10, 0.14, 0.20)
    qb:SetPoint("LEFT", topBar2, "LEFT", qx, 0)
    qx = qx + 36
    local val = qv
    qb:SetScript("OnClick", function()
      H.CancelBuy(true)
      cState.qty = val
      H.SaveSettings()
      Crates.Refresh()
    end)
    cState.qtyBtns[val] = qb
  end

  local qtyInp = CreateFrame("EditBox", nil, topBar2, "BackdropTemplate")
  qtyInp:SetPoint("LEFT", topBar2, "LEFT", qx + 2, 0)
  qtyInp:SetSize(44, 22)
  qtyInp:SetAutoFocus(false)
  qtyInp:SetFontObject(GameFontHighlightSmall)
  qtyInp:SetJustifyH("CENTER")
  qtyInp:SetNumeric(true)
  qtyInp:SetMaxLetters(3)
  qtyInp:SetBackdrop(BACKDROP_MAIN)
  qtyInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  qtyInp:SetBackdropBorderColor(0.24, 0.38, 0.52, 1.0)
  qtyInp:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    local v = tonumber(self:GetText())
    if v and v >= 1 then
      H.CancelBuy(true)
      cState.qty = math.min(999, math.floor(v))
      H.SaveSettings()
      Crates.Refresh()
    else
      self:SetText(tostring(cState.qty))
    end
  end)
  qtyInp:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
    self:SetText(tostring(cState.qty))
  end)
  qtyInp:SetScript("OnEditFocusLost", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 1 and math.floor(v) ~= cState.qty then
      H.CancelBuy(true)
      cState.qty = math.min(999, math.floor(v))
      H.SaveSettings()
      Crates.Refresh()
    else
      self:SetText(tostring(cState.qty))
    end
  end)
  cRefs.qtyInput = qtyInp

  -- Чекбокс «Вычитать из сумок»
  local deductCb = CreateFrame("CheckButton", nil, topBar2, "UICheckButtonTemplate")
  deductCb:SetSize(22, 22)
  deductCb:SetPoint("LEFT", topBar2, "LEFT", 296, 0)
  deductCb:SetChecked(H.IsDeductActive())
  deductCb:SetScript("OnClick", function(self)
    local val = self:GetChecked() and true or false
    if cState.mode == "bags" then
      cState.deductBagsOwn = val
    else
      cState.deductBagsMarket = val
    end
    H.SaveSettings()
    Crates.Refresh()
  end)
  cRefs.deductCb = deductCb

  local deductLbl = topBar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  deductLbl:SetPoint("LEFT", deductCb, "RIGHT", 2, 0)
  deductLbl:SetText("Вычитать из сумок (показать только докупку)")
  cRefs.deductLbl = deductLbl

  local sortBtn = H.CreateBtn(topBar2, 118, 22, "Сорт: Цена/бадж", 0.12, 0.24, 0.34)
  sortBtn:SetPoint("RIGHT", topBar2, "RIGHT", 0, 0)
  cRefs.sortBtn = sortBtn
  sortBtn:SetScript("OnClick", function()
    cState.sortDesc = false
    if cState.sortMode == "badge" then
      cState.sortMode = "cost"
    elseif cState.sortMode == "cost" then
      cState.sortMode = "tier"
    else
      cState.sortMode = "badge"
    end
    H.SaveSettings()
    Crates.Refresh()
  end)

  -- ===== СВОДНАЯ ПЛАШКА (SUMMARY) =====
  local sumBg = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  sumBg:SetPoint("TOPLEFT", 8, -66)
  sumBg:SetPoint("TOPRIGHT", -8, -66)
  sumBg:SetHeight(24)
  sumBg:SetBackdrop(BACKDROP_MAIN)
  sumBg:SetBackdropColor(0.06, 0.10, 0.14, 0.95)
  sumBg:SetBackdropBorderColor(0.16, 0.32, 0.42, 1.0)

  cRefs.summaryText = sumBg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cRefs.summaryText:SetPoint("LEFT", 10, 0)
  cRefs.summaryText:SetPoint("RIGHT", -10, 0)
  cRefs.summaryText:SetJustifyH("LEFT")
  cRefs.summaryText:SetWordWrap(false)
  if cRefs.summaryText.SetMaxLines then cRefs.summaryText:SetMaxLines(1) end

  -- ===== ЛЕВАЯ ПАНЕЛЬ: АККОРДЕОН-ТАБЛИЦА ЯЩИКОВ =====
  local listPanel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  listPanel:SetPoint("TOPLEFT", 8, -96)
  listPanel:SetPoint("BOTTOMLEFT", 8, 8)
  listPanel:SetWidth(596)
  listPanel:SetBackdrop(BACKDROP_MAIN)
  listPanel:SetBackdropColor(0.04, 0.06, 0.09, 0.95)
  listPanel:SetBackdropBorderColor(0.16, 0.24, 0.34, 1.0)

  local hdrBar = CreateFrame("Frame", nil, listPanel)
  hdrBar:SetPoint("TOPLEFT", 4, -2)
  hdrBar:SetPoint("TOPRIGHT", -24, -2)
  hdrBar:SetHeight(20)
  local colDefs = {
    { k = "tier",   t = "Ящик / Реагент", x = 26,  w = 188, a = "LEFT",  defDesc = false },
    { k = "badges", t = "Баджи",          x = 216, w = 42,  a = "RIGHT", defDesc = true },
    { k = "crate",  t = "Пуст. ящ.",      x = 260, w = 72,  a = "RIGHT", defDesc = false },
    { k = "reag",   t = "Реагент",        x = 334, w = 78,  a = "RIGHT", defDesc = false },
    { k = "cost",   t = "Итого",          x = 414, w = 76,  a = "RIGHT", defDesc = false },
    { k = "badge",  t = "Цена/бадж",      x = 492, w = 72,  a = "RIGHT", defDesc = false },
  }
  for _, cd in ipairs(colDefs) do
    local hb = CreateFrame("Button", nil, hdrBar)
    hb:SetPoint("LEFT", hdrBar, "LEFT", cd.x, 0)
    hb:SetSize(cd.w, 20)
    local fs = hb:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetAllPoints()
    fs:SetJustifyH(cd.a)
    fs:SetText(cd.t)
    hb.fs = fs
    hb._baseTitle = cd.t
    local ck, defD = cd.k, cd.defDesc
    hb:SetScript("OnClick", function()
      if cState.sortMode == ck then
        cState.sortDesc = not cState.sortDesc
      else
        cState.sortMode = ck
        cState.sortDesc = defD
      end
      H.SaveSettings()
      Crates.Refresh()
    end)
    hb:SetScript("OnEnter", function(self)
      self.fs:SetTextColor(0.2, 0.95, 1.0)
    end)
    hb:SetScript("OnLeave", function()
      H.UpdateTopControlsVisual()
    end)
    cState.hdrBtns[ck] = hb
  end

  local listScroll = CreateFrame("ScrollFrame", nil, listPanel, "UIPanelScrollFrameTemplate")
  listScroll:SetPoint("TOPLEFT", 4, -24)
  listScroll:SetPoint("BOTTOMRIGHT", -24, 4)
  local listChild = CreateFrame("Frame", nil, listScroll)
  listChild:SetWidth(568)
  listChild:SetHeight(1)
  listScroll:SetScrollChild(listChild)
  cRefs.listChild = listChild

  local emptyBanner = listPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  emptyBanner:SetPoint("CENTER", listPanel, "CENTER", -8, 0)
  emptyBanner:SetWidth(440)
  emptyBanner:SetJustifyH("CENTER")
  emptyBanner:SetTextColor(0.55, 0.78, 0.92)
  emptyBanner:Hide()
  cRefs.emptyBanner = emptyBanner

  -- ===== ПРАВАЯ ПАНЕЛЬ: 2-ШАГОВЫЙ ПЛАНИРОВЩИК ПОКУПКИ =====
  local rightPane = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  rightPane:SetPoint("TOPLEFT", listPanel, "TOPRIGHT", 8, 0)
  rightPane:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -8, 8)
  rightPane:SetBackdrop(BACKDROP_MAIN)
  rightPane:SetBackdropColor(0.05, 0.07, 0.11, 0.96)
  rightPane:SetBackdropBorderColor(0.16, 0.28, 0.36, 1.0)
  cRefs.rightPane = rightPane

  -- Шапка выбранного ящика
  cRefs.selCrateIcon = rightPane:CreateTexture(nil, "ARTWORK")
  cRefs.selCrateIcon:SetSize(26, 26)
  cRefs.selCrateIcon:SetPoint("TOPLEFT", 10, -10)
  cRefs.selCrateIcon:SetTexture(134400)

  cRefs.selCrateTitle = rightPane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  cRefs.selCrateTitle:SetPoint("TOPLEFT", cRefs.selCrateIcon, "TOPRIGHT", 8, 2)
  cRefs.selCrateTitle:SetPoint("RIGHT", rightPane, "RIGHT", -84, 0)
  cRefs.selCrateTitle:SetJustifyH("LEFT")
  cRefs.selCrateTitle:SetWordWrap(false)
  if cRefs.selCrateTitle.SetMaxLines then cRefs.selCrateTitle:SetMaxLines(1) end

  local scanOneBtn = H.CreateBtn(rightPane, 66, 22, "Обновить", 0.12, 0.28, 0.38)
  scanOneBtn:SetPoint("TOPRIGHT", -8, -10)
  cRefs.scanOneBtn = scanOneBtn
  scanOneBtn:SetScript("OnClick", function()
    if cState.selectedCrateId then
      H.ScanSingleCrate(cState.selectedCrateId)
    end
  end)

  local goToBuyCrateBtn = H.CreateBtn(rightPane, 76, 22, "В Скупку ->", 0.06, 0.44, 0.48)
  goToBuyCrateBtn:SetPoint("RIGHT", scanOneBtn, "LEFT", -4, 0)
  cRefs.goToBuyCrateBtn = goToBuyCrateBtn
  goToBuyCrateBtn:SetScript("OnClick", function()
    if cState.selectedCrateId and cState.host and cState.host.openInBuyTab then
      cState.host.openInBuyTab(cState.selectedCrateId)
    end
  end)

  cRefs.selCrateSub = rightPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cRefs.selCrateSub:SetPoint("TOPLEFT", cRefs.selCrateIcon, "TOPRIGHT", 8, -14)
  cRefs.selCrateSub:SetPoint("RIGHT", rightPane, "RIGHT", -8, 0)
  cRefs.selCrateSub:SetJustifyH("LEFT")
  cRefs.selCrateSub:SetWordWrap(false)

  -- ----- БЛОК ШАГ 1: ПУСТЫЕ ЯЩИКИ -----
  local step1Box = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  step1Box:SetPoint("TOPLEFT", 8, -46)
  step1Box:SetPoint("TOPRIGHT", -8, -46)
  step1Box:SetHeight(146)
  step1Box:SetBackdrop(BACKDROP_MAIN)
  step1Box:SetBackdropColor(0.06, 0.09, 0.14, 0.94)
  step1Box:SetBackdropBorderColor(0.20, 0.34, 0.46, 0.95)

  local s1Hdr = step1Box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  s1Hdr:SetPoint("TOPLEFT", 8, -6)
  s1Hdr:SetText("|cff00e5ffШАГ 1 — Пустые ящики:|r")

  local syncBoughtBtn = H.CreateBtn(step1Box, 134, 18, "Пересчитать под 0 ящ.", 0.22, 0.30, 0.14)
  syncBoughtBtn:SetPoint("TOPRIGHT", -6, -4)
  syncBoughtBtn:Hide()
  cRefs.syncBoughtBtn = syncBoughtBtn
  syncBoughtBtn:SetScript("OnClick", function()
    local cid = cState.selectedCrateId
    if not cid then return end
    local own = math.max(H.GetItemCountSafe(cid), cState.lastBoughtCrates[cid] or 0)
    if own > 0 then
      cState.qty = own
      H.SaveSettings()
      Crates.Refresh()
      H.SetMsg(string.format("Пересчитал реагенты ровно под %d ящ.!", own), 0.25, 0.95, 0.55)
    end
  end)

  cRefs.crateInfoText = step1Box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cRefs.crateInfoText:SetPoint("TOPLEFT", 8, -24)
  cRefs.crateInfoText:SetPoint("TOPRIGHT", -8, -24)
  cRefs.crateInfoText:SetJustifyH("LEFT")

  cRefs.crateBookText = step1Box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cRefs.crateBookText:SetPoint("TOPLEFT", 8, -44)
  cRefs.crateBookText:SetPoint("TOPRIGHT", -8, -44)
  cRefs.crateBookText:SetJustifyH("LEFT")
  cRefs.crateBookText:SetJustifyV("TOP")

  local cQLbl = step1Box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cQLbl:SetPoint("BOTTOMLEFT", 8, 12)
  cQLbl:SetText("Шт:")

  local cQInp = CreateFrame("EditBox", nil, step1Box, "BackdropTemplate")
  cQInp:SetPoint("LEFT", cQLbl, "RIGHT", 4, 0)
  cQInp:SetSize(44, 24)
  cQInp:SetAutoFocus(false)
  cQInp:SetFontObject(GameFontHighlightSmall)
  cQInp:SetJustifyH("CENTER")
  cQInp:SetNumeric(true)
  cQInp:SetBackdrop(BACKDROP_MAIN)
  cQInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  cQInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  cQInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  cRefs.crateQtyInput = cQInp

  local crateBuyBtn = H.CreateBtn(step1Box, 166, 26, "1. Купить ящики", 0.08, 0.44, 0.52)
  crateBuyBtn:SetPoint("LEFT", cQInp, "RIGHT", 6, 0)
  cRefs.crateBuyBtn = crateBuyBtn
  crateBuyBtn:SetScript("OnClick", function()
    local cr = cState.selectedCrateId and NS.CratesById and NS.CratesById[cState.selectedCrateId]
    if not cr then return end
    if NS.RiskGuard and NS.RiskGuard.CheckDailyStop and GapScannerDB then
      local ds = NS.RiskGuard.CheckDailyStop(GapScannerDB)
      if ds and ds.blocked then
        H.SetMsg("ДНЕВНОЙ СТОП (-" .. tostring(GapScannerDB.dailyStopLossGold or 3) .. "g): покупки закрыты до 04:00!", 1.0, 0.35, 0.35)
        return
      end
    end
    H.StartStepBuy("crate", cr.id, cQInp:GetText(), cr.shortName, cr.id)
  end)

  local crateConfirmBtn = H.CreateBtn(step1Box, 140, 26, "ПОДТВЕРДИТЬ", 0.10, 0.62, 0.26)
  crateConfirmBtn:SetPoint("LEFT", cQInp, "RIGHT", 6, 0)
  crateConfirmBtn:Hide()
  cRefs.crateConfirmBtn = crateConfirmBtn
  crateConfirmBtn:SetScript("OnClick", function() H.ConfirmStepBuy() end)

  local crateCancelBtn = H.CreateBtn(step1Box, 52, 26, "Отмена", 0.48, 0.16, 0.16)
  crateCancelBtn:SetPoint("LEFT", crateConfirmBtn, "RIGHT", 4, 0)
  crateCancelBtn:Hide()
  cRefs.crateCancelBtn = crateCancelBtn
  crateCancelBtn:SetScript("OnClick", function() H.CancelBuy(false) end)

  -- ----- БЛОК ШАГ 2: РЕАГЕНТ -----
  local step2Box = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  step2Box:SetPoint("TOPLEFT", step1Box, "BOTTOMLEFT", 0, -8)
  step2Box:SetPoint("TOPRIGHT", step1Box, "BOTTOMRIGHT", 0, -8)
  step2Box:SetHeight(170)
  step2Box:SetBackdrop(BACKDROP_MAIN)
  step2Box:SetBackdropColor(0.05, 0.11, 0.10, 0.94)
  step2Box:SetBackdropBorderColor(0.16, 0.44, 0.34, 0.95)

  local s2Hdr = step2Box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  s2Hdr:SetPoint("TOPLEFT", 8, -6)
  s2Hdr:SetText("|cff34d399ШАГ 2 — Реагент для заполнения:|r")

  cRefs.selReagIcon = step2Box:CreateTexture(nil, "ARTWORK")
  cRefs.selReagIcon:SetSize(20, 20)
  cRefs.selReagIcon:SetPoint("TOPLEFT", 8, -24)
  cRefs.selReagIcon:SetTexture(134400)

  cRefs.selReagTitle = step2Box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  cRefs.selReagTitle:SetPoint("LEFT", cRefs.selReagIcon, "RIGHT", 6, 0)
  cRefs.selReagTitle:SetPoint("RIGHT", step2Box, "RIGHT", -8, 0)
  cRefs.selReagTitle:SetJustifyH("LEFT")
  cRefs.selReagTitle:SetWordWrap(false)
  if cRefs.selReagTitle.SetMaxLines then cRefs.selReagTitle:SetMaxLines(1) end

  cRefs.reagInfoText = step2Box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cRefs.reagInfoText:SetPoint("TOPLEFT", 8, -48)
  cRefs.reagInfoText:SetPoint("TOPRIGHT", -8, -48)
  cRefs.reagInfoText:SetJustifyH("LEFT")

  cRefs.reagBookText = step2Box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cRefs.reagBookText:SetPoint("TOPLEFT", 8, -76)
  cRefs.reagBookText:SetPoint("TOPRIGHT", -8, -76)
  cRefs.reagBookText:SetJustifyH("LEFT")
  cRefs.reagBookText:SetJustifyV("TOP")

  local rQLbl = step2Box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  rQLbl:SetPoint("BOTTOMLEFT", 8, 12)
  rQLbl:SetText("Шт:")

  local rQInp = CreateFrame("EditBox", nil, step2Box, "BackdropTemplate")
  rQInp:SetPoint("LEFT", rQLbl, "RIGHT", 4, 0)
  rQInp:SetSize(48, 24)
  rQInp:SetAutoFocus(false)
  rQInp:SetFontObject(GameFontHighlightSmall)
  rQInp:SetJustifyH("CENTER")
  rQInp:SetNumeric(true)
  rQInp:SetBackdrop(BACKDROP_MAIN)
  rQInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  rQInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  rQInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  cRefs.reagQtyInput = rQInp

  local reagBuyBtn = H.CreateBtn(step2Box, 166, 26, "2. Купить реагент", 0.08, 0.48, 0.32)
  reagBuyBtn:SetPoint("LEFT", rQInp, "RIGHT", 6, 0)
  cRefs.reagBuyBtn = reagBuyBtn
  reagBuyBtn:SetScript("OnClick", function()
    local cr = cState.selectedCrateId and NS.CratesById and NS.CratesById[cState.selectedCrateId]
    if not cr or not cState.selectedReagentId then return end
    local rName = "Реагент"
    for _, o in ipairs(cr.options) do
      if o.id == cState.selectedReagentId then rName = o.name break end
    end
    H.StartStepBuy("reagent", cState.selectedReagentId, rQInp:GetText(), rName, cr.id)
  end)

  local reagConfirmBtn = H.CreateBtn(step2Box, 140, 26, "ПОДТВЕРДИТЬ", 0.10, 0.62, 0.26)
  reagConfirmBtn:SetPoint("LEFT", rQInp, "RIGHT", 6, 0)
  reagConfirmBtn:Hide()
  cRefs.reagConfirmBtn = reagConfirmBtn
  reagConfirmBtn:SetScript("OnClick", function() H.ConfirmStepBuy() end)

  local reagCancelBtn = H.CreateBtn(step2Box, 52, 26, "Отмена", 0.48, 0.16, 0.16)
  reagCancelBtn:SetPoint("LEFT", reagConfirmBtn, "RIGHT", 4, 0)
  reagCancelBtn:Hide()
  cRefs.reagCancelBtn = reagCancelBtn
  reagCancelBtn:SetScript("OnClick", function() H.CancelBuy(false) end)

  -- ----- ИТОГО И СТАТУС ВНИЗУ ПРАВОЙ ПАНЕЛИ -----
  cRefs.totalSummaryText = rightPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cRefs.totalSummaryText:SetPoint("TOPLEFT", step2Box, "BOTTOMLEFT", 2, -10)
  cRefs.totalSummaryText:SetPoint("TOPRIGHT", step2Box, "BOTTOMRIGHT", -2, -10)
  cRefs.totalSummaryText:SetJustifyH("LEFT")

  cRefs.buyMsg = rightPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cRefs.buyMsg:SetPoint("BOTTOMLEFT", 10, 10)
  cRefs.buyMsg:SetPoint("BOTTOMRIGHT", -10, 10)
  cRefs.buyMsg:SetJustifyH("LEFT")
  cRefs.buyMsg:SetText("Выбери кол-во ящиков и жми «Обновить цены» — посчитаю реальный выкуп по стакану!")

  Crates.Refresh()
end

-- ==================== СОБЫТИЯ ПОКУПКИ (ВЫЗЫВАЮТСЯ ИЗ UI.lua) ====================

function Crates.IsBuyPending()
  return cState.pendingBuy ~= nil
end

function Crates.OnPriceUpdated(unitPrice, totalPrice)
  local pb = cState.pendingBuy
  if not pb then return false end
  pb.unit = unitPrice
  pb.total = totalPrice
  local lbl = "КУПИТЬ (" .. NS.FormatMoneyPlain(totalPrice or 0) .. ")"
  if pb.step == "crate" then
    if cRefs.crateBuyBtn then cRefs.crateBuyBtn:Hide() end
    if cRefs.crateConfirmBtn then
      cRefs.crateConfirmBtn:SetText(lbl)
      cRefs.crateConfirmBtn:Show()
    end
    if cRefs.crateCancelBtn then cRefs.crateCancelBtn:Show() end
  else
    if cRefs.reagBuyBtn then cRefs.reagBuyBtn:Hide() end
    if cRefs.reagConfirmBtn then
      cRefs.reagConfirmBtn:SetText(lbl)
      cRefs.reagConfirmBtn:Show()
    end
    if cRefs.reagCancelBtn then cRefs.reagCancelBtn:Show() end
  end
  H.SetMsg(string.format("Сервер подтвердил: %d шт за %s — жми КУПИТЬ!", pb.qty, NS.FormatMoneyPlain(totalPrice or 0)), 0.25, 0.95, 0.55)
  return true
end

function Crates.OnPurchaseSucceeded()
  local pb = cState.pendingBuy
  if not pb then return false end
  local step, q, nm, cid = pb.step, pb.qty or 0, pb.name or "", pb.crateId
  cState.pendingBuy = nil
  H.CancelBuy(true)

  if step == "crate" and cid then
    cState.lastBoughtCrates[cid] = (cState.lastBoughtCrates[cid] or 0) + q
    -- Если пользователь купил меньше/больше ящиков чем было в поле — сразу подсвечиваем кнопку пересчёта реагентов!
    H.SetMsg(string.format("Куплено %d ящ. (%s)! Теперь жми Шаг 2 (купить реагент).", q, nm), 0.25, 0.95, 0.55)
  else
    H.SetMsg(string.format("Куплено %d шт (%s)! Забери всё с почты и заполняй ящики!", q, nm), 0.25, 0.95, 0.55)
  end
  C_Timer.After(0.35, Crates.Refresh)
  return true
end

function Crates.OnPurchaseFailed(msg)
  if not cState.pendingBuy then return false end
  H.CancelBuy(true)
  H.SetMsg(msg or "Покупка не прошла.", 1.0, 0.42, 0.42)
  return true
end

function Crates.CancelPending()
  H.CancelBuy(true)
end
