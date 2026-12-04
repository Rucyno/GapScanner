-- Disenchant.lua: вкладка «Распыл» — живой сканер зелёнки (UNCOMMON) и синьки (RARE) под распыл!
-- 100% легальный Blizzard C_AuctionHouse API (SendBrowseQuery + SendSearchQuery + PlaceBid по 1 клику).
-- Автоматически подтягивает живые цены 23 реагентов распыла (Скупка / Обновить пыль / База 24/7 / TSM / Каталог)
-- и считает точный математический выход (EV после 5% комиссии) по таблицам Classic 1.12 / WoW Forever.

local _, NS = ...

local DE = {}
NS.Disenchant = DE

local BACKDROP_MAIN = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

-- Все 23 реагента распыла Classic / WoW Forever
local ENCHANT_MATS = {
  { id = 10940, name = "Странная пыль",               short = "Стран. пыль" },
  { id = 11083, name = "Пыль душ",                    short = "Пыль душ" },
  { id = 11137, name = "Пыль провидения",             short = "Пыль пров." },
  { id = 11176, name = "Сонная пыль",                 short = "Сонн. пыль" },
  { id = 16204, name = "Пыль иллюзий",                short = "Пыль иллюз." },
  { id = 10938, name = "Малая магическая субстанция", short = "М. маг. суб." },
  { id = 10939, name = "Великая магическая субст.",   short = "В. маг. суб." },
  { id = 10998, name = "Малая астральная субст.",     short = "М. астр. суб." },
  { id = 11082, name = "Великая астральная субст.",   short = "В. астр. суб." },
  { id = 11134, name = "Малая таинственная субст.",   short = "М. таин. суб." },
  { id = 11135, name = "Великая таинственная субст.", short = "В. таин. суб." },
  { id = 11174, name = "Малая субстанция пустоты",    short = "М. пуст. суб." },
  { id = 11175, name = "Великая субстанция пустоты",  short = "В. пуст. суб." },
  { id = 16202, name = "Малая вечная субстанция",     short = "М. вечн. суб." },
  { id = 16203, name = "Великая вечная субстанция",   short = "В. вечн. суб." },
  { id = 10978, name = "Малый мерцающий осколок",     short = "М. мерц. оск." },
  { id = 11084, name = "Большой мерцающий осколок",   short = "Б. мерц. оск." },
  { id = 11138, name = "Малый сияющий осколок",       short = "М. сияющ. оск." },
  { id = 11139, name = "Большой сияющий осколок",     short = "Б. сияющ. оск." },
  { id = 11177, name = "Малый осколок грез",          short = "М. оск. грез" },
  { id = 11178, name = "Большой осколок грез",        short = "Б. оск. грез" },
  { id = 14343, name = "Малый сверкающий осколок",    short = "М. сверк. оск." },
  { id = 14344, name = "Большой сверкающий осколок",  short = "Б. сверк. оск." },
}

local MAT_NAME_BY_ID = {}
for _, m in ipairs(ENCHANT_MATS) do
  MAT_NAME_BY_ID[m.id] = m.name
end

-- Слоты, которые НЕЛЬЗЯ распылить (накидки, рубашки, сумки, пустой слот)
local NON_DE_EQUIP_LOC = {
  [""] = true,
  INVTYPE_NON_EQUIP = true,
  INVTYPE_NON_EQUIP_IGNORE = true,
  INVTYPE_BODY = true,
  INVTYPE_TABARD = true,
  INVTYPE_BAG = true,
  INVTYPE_QUIVER = true,
  INVTYPE_AMMO = true,
  INVTYPE_RELIC = false,
}

-- Слоты из Misc Armor (classID=4, subClassID=0), которые МОЖНО распылить (кольца/шея/тринкеты/левая рука)
local MISC_ARMOR_DE_ALLOWED = {
  INVTYPE_FINGER = true,
  INVTYPE_NECK = true,
  INVTYPE_TRINKET = true,
  INVTYPE_HOLDABLE = true,
}

local TIME_LEFT_RU = {
  [0] = "Короткий (<30м)",
  [1] = "Средний (<2ч)",
  [2] = "Длинный (<8ч)",
  [3] = "Очень долгий (<24ч)",
}

local deState = {
  host = nil,
  -- Фильтры
  qualityMode = "all",    -- "all" | "green" | "blue"
  gearMode = "all",       -- "all" | "weapon" | "armor"
  minProfitSilver = 5,
  maxBuyGold = 5,
  minReqLevel = 35,       -- пропускаем тысячи копеечных шмоток 1-34 ур. -> сразу в сочный диапазон пыли/субстанций/осколков!
  showNearMiss = true,    -- показывать близкие (до -20s), чтобы всегда видеть живую работу сканера!
  sortKey = "profit",     -- "profit" | "ev" | "price" | "ilvl" | "name"
  sortDesc = true,
  -- Состояние скана
  scanning = false,
  scanPages = 0,
  maxPages = 6,
  scanToken = 0,
  pendingBrowseQuery = nil,
  pendingMorePages = false,
  retryCount = 0,
  scanWatchdog = nil,
  autoRunning = false,
  autoTicker = nil,
  refreshingMats = false,
  matsQueueIdx = 0,
  -- Живые данные
  matPrices = {},         -- [id] = { price = copper, src = "..." }
  rawBrowse = {},         -- [keyStr] = browseEntry
  pendingItemInfo = {},   -- [itemID] = true
  filteredRows = {},
  totalChecked = 0,
  totalProfitable = 0,
  bestNearProfit = nil,
  -- Выбранная шмотка и её живые лоты
  selectedKey = nil,
  selectedRow = nil,
  waitingItemSearch = false,
  liveAuctions = {},      -- { { auctionID, buyout, bid, timeLeft, itemLink, ilvl, evNet, profit }, ... }
  selectedAuctionIdx = 1,
  buyingAuctionID = nil,
  -- UI пулы
  rowPool = {},
  lotLabels = {},
  qualBtns = {},
  gearBtns = {},
  hdrBtns = {},
  refreshThrottled = false,
}

local deRefs = {}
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

function H.GetItemInfoSafe(idOrLink)
  if C_Item and C_Item.GetItemInfo then
    local ok, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13 = pcall(C_Item.GetItemInfo, idOrLink)
    if ok and a1 then
      return a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13
    end
  end
  if GetItemInfo then
    local ok, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13 = pcall(GetItemInfo, idOrLink)
    if ok and a1 then
      return a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11, a12, a13
    end
  end
  return nil
end

function H.GetDetailedILvlSafe(idOrLink, fallback)
  if C_Item and C_Item.GetDetailedItemLevelInfo then
    local ok, lvl = pcall(C_Item.GetDetailedItemLevelInfo, idOrLink)
    if ok and type(lvl) == "number" and lvl > 0 then
      return lvl
    end
  end
  if GetDetailedItemLevelInfo then
    local ok, lvl = pcall(GetDetailedItemLevelInfo, idOrLink)
    if ok and type(lvl) == "number" and lvl > 0 then
      return lvl
    end
  end
  return fallback or 0
end

function H.FormatMoney(c)
  if NS.FormatMoney then return NS.FormatMoney(c) end
  return tostring(c or 0) .. "c"
end

function H.FormatMoneyPlain(c)
  if NS.FormatMoneyPlain then return NS.FormatMoneyPlain(c) end
  return tostring(c or 0) .. "c"
end

function H.MakeKeyStr(itemKey)
  if not itemKey then return "" end
  return string.format("%d:%d:%d", itemKey.itemID or 0, itemKey.itemLevel or 0, itemKey.itemSuffix or 0)
end

-- Определение навыка Наложения чар у текущего персонажа (Classic + Modern fallback)
function H.GetPlayerEnchantingSkill()
  -- 1. Classic GetNumSkillLines / GetSkillLineInfo
  if GetNumSkillLines and GetSkillLineInfo then
    local ok, num = pcall(GetNumSkillLines)
    if ok and type(num) == "number" and num > 0 then
      for i = 1, num do
        local ok2, name, isHeader, _, rank = pcall(GetSkillLineInfo, i)
        if ok2 and not isHeader and type(name) == "string" then
          local low = string.lower(name)
          if string.find(low, "наложение чар", 1, true) or string.find(low, "enchanting", 1, true) then
            return tonumber(rank) or 0
          end
        end
      end
    end
  end
  -- 2. Modern GetProfessions / GetProfessionInfo
  if GetProfessions and GetProfessionInfo then
    local ok, p1, p2 = pcall(GetProfessions)
    if ok then
      local profs = { p1, p2 }
      for _, idx in ipairs(profs) do
        if idx then
          local ok2, name, _, rank, _, _, _, skillLine = pcall(GetProfessionInfo, idx)
          if ok2 and (skillLine == 333 or (type(name) == "string" and (string.find(string.lower(name), "наложение чар", 1, true) or string.find(string.lower(name), "enchanting", 1, true)))) then
            return tonumber(rank) or 0
          end
        end
      end
    end
  end
  return nil
end

-- Минимальный навык Наложения чар для распыла по ilvl (Classic 1.12)
function H.RequiredEnchantSkill(ilvl)
  if ilvl <= 20 then return 1 end
  if ilvl <= 25 then return 25 end
  if ilvl <= 30 then return 50 end
  if ilvl <= 35 then return 75 end
  if ilvl <= 40 then return 100 end
  if ilvl <= 45 then return 125 end
  if ilvl <= 50 then return 150 end
  if ilvl <= 55 then return 175 end
  if ilvl <= 60 then return 200 end
  return 225
end

-- ==================== ЦЕНЫ 23 МАТЕРИАЛОВ РАСПЫЛА ====================

function H.GetMatPrice(matID)
  -- 1. Свежепросканированные нами в этой сессии (кнопка «Обновить пыль» или вкладка «Скупка»)
  local cached = deState.matPrices[matID]
  if cached and (cached.price or 0) > 0 then
    return cached.price, cached.src
  end
  if deState.host and deState.host.getScannedLevels then
    local levels = deState.host.getScannedLevels(matID)
    if levels and #levels > 0 and (levels[1].price or 0) > 0 then
      return levels[1].price, "живой скан"
    end
  end
  -- 2. Свежая серверная база NS.MarketTrends (24/7 Forever-EU)
  local mt = NS.MarketTrends and NS.MarketTrends.items and NS.MarketTrends.items[matID]
  if mt and (mt.lp or 0) > 0 then
    return mt.lp, "база 24/7"
  end
  -- 3. TSM DBMinBuyout / DBMarket
  if TSM_API and TSM_API.GetCustomPriceValue then
    local ok, val = pcall(TSM_API.GetCustomPriceValue, "DBMinBuyout", "i:" .. tostring(matID))
    if ok and type(val) == "number" and val > 0 then
      return math.floor(val + 0.5), "TSM"
    end
    local ok2, val2 = pcall(TSM_API.GetCustomPriceValue, "DBMarket", "i:" .. tostring(matID))
    if ok2 and type(val2) == "number" and val2 > 0 then
      return math.floor(val2 + 0.5), "TSM"
    end
  end
  -- 4. Ориентир каталога Catalog.lua
  if NS.Catalog and NS.Catalog.Categories then
    for _, c in ipairs(NS.Catalog.Categories) do
      if c.key == "enchant" then
        for _, it in ipairs(c.items or {}) do
          if it.id == matID and (it.ref or 0) > 0 then
            return it.ref, "каталог"
          end
        end
      end
    end
  end
  return 0, "нет цены"
end

function H.UpdateMatBarUI()
  if not deRefs.matBarText then return end
  local pIll = H.GetMatPrice(16204)
  local pGrE = H.GetMatPrice(16203)
  local pGrN = H.GetMatPrice(11175)
  local pDrS = H.GetMatPrice(11178)
  local pBrS = H.GetMatPrice(14344)
  local liveCnt = 0
  for _, m in ipairs(ENCHANT_MATS) do
    local _, src = H.GetMatPrice(m.id)
    if src == "живой скан" then liveCnt = liveCnt + 1 end
  end
  local srcBadge = (liveCnt >= 15) and "|cff34d399[Живые цены AH]|r" or "|cff38bdf8[База 24/7]|r"
  deRefs.matBarText:SetText(string.format(
    "%s  Пыль ил.: |cffffffff%s|r  •  Вечн. суб.: |cff34d399%s|r  •  Пустоты: |cffffffff%s|r  •  Оск. грез: |cff60a5fa%s|r  •  Сверк. оск.: |cff60a5fa%s|r",
    srcBadge,
    H.FormatMoneyPlain(pIll),
    H.FormatMoneyPlain(pGrE),
    H.FormatMoneyPlain(pGrN),
    H.FormatMoneyPlain(pDrS),
    H.FormatMoneyPlain(pBrS)
  ))
end

-- ==================== ТАБЛИЦЫ РАСПЫЛА CLASSIC / FOREVER ====================
-- Возвращает: evNetCopper (после 5% комиссии), worstNetCopper, breakdownArray, isGuaranteedShard
function H.CalcDisenchantEV(quality, classID, ilvl)
  if (quality ~= 2 and quality ~= 3) or not ilvl or ilvl < 5 then
    return 0, 0, {}, false
  end

  local breakdown = {}
  local function addDrop(matID, chancePct, avgQty, minQty)
    local up, src = H.GetMatPrice(matID)
    local contrib = math.floor(up * avgQty * (chancePct / 100.0) + 0.5)
    local minVal = math.floor(up * (minQty or avgQty) + 0.5)
    table.insert(breakdown, {
      id = matID,
      name = MAT_NAME_BY_ID[matID] or ("#" .. tostring(matID)),
      chancePct = chancePct,
      avgQty = avgQty,
      unitPrice = up,
      src = src,
      contrib = contrib,
      minVal = minVal,
    })
  end

  -- СИНЬКА (RARE, quality == 3): 99.5% гарантированный осколок своего ilvl!
  if quality == 3 then
    local shardID
    if ilvl <= 25 then shardID = 10978
    elseif ilvl <= 30 then shardID = 11084
    elseif ilvl <= 35 then shardID = 11138
    elseif ilvl <= 40 then shardID = 11139
    elseif ilvl <= 45 then shardID = 11177
    elseif ilvl <= 50 then shardID = 11178
    elseif ilvl <= 55 then shardID = 14343
    else shardID = 14344
    end
    addDrop(shardID, 100, 1.0, 1.0)
    local gross = breakdown[1].contrib
    local net = math.floor(gross * 0.95)
    return net, net, breakdown, true
  end

  -- ЗЕЛЁНКА (UNCOMMON, quality == 2):
  -- Оружие (classID == 2): 75% Субстанция, 20% Пыль, 5% Осколок
  -- Броня  (classID == 4): 75% Пыль, 20% Субстанция, 5% Осколок
  local isWeapon = (classID == 2)
  local wDust = isWeapon and 20 or 75
  local wEss  = isWeapon and 75 or 20
  local wShd  = 5

  if ilvl <= 15 then
    addDrop(10940, isWeapon and 20 or 80, 1.5, 1)
    addDrop(10938, isWeapon and 80 or 20, 1.5, 1)
  elseif ilvl <= 20 then
    addDrop(10940, wDust, 2.5, 2)
    addDrop(10939, wEss,  1.5, 1)
    addDrop(10978, wShd,  1.0, 1)
  elseif ilvl <= 25 then
    addDrop(10940, wDust, 4.0, 3)
    addDrop(10998, wEss,  1.5, 1)
    addDrop(10978, wShd,  1.0, 1)
  elseif ilvl <= 30 then
    addDrop(11083, wDust, 1.5, 1)
    addDrop(11082, wEss,  1.5, 1)
    addDrop(11084, wShd,  1.0, 1)
  elseif ilvl <= 35 then
    addDrop(11083, wDust, 3.5, 2)
    addDrop(11134, wEss,  1.5, 1)
    addDrop(11138, wShd,  1.0, 1)
  elseif ilvl <= 40 then
    addDrop(11137, wDust, 1.5, 1)
    addDrop(11135, wEss,  1.5, 1)
    addDrop(11139, wShd,  1.0, 1)
  elseif ilvl <= 45 then
    addDrop(11137, wDust, 3.5, 2)
    addDrop(11174, wEss,  1.5, 1)
    addDrop(11177, wShd,  1.0, 1)
  elseif ilvl <= 50 then
    addDrop(11176, wDust, 1.5, 1)
    addDrop(11175, wEss,  1.5, 1)
    addDrop(11178, wShd,  1.0, 1)
  elseif ilvl <= 55 then
    addDrop(11176, wDust, 3.5, 2)
    addDrop(16202, wEss,  1.5, 1)
    addDrop(14343, wShd,  1.0, 1)
  elseif ilvl <= 60 then
    addDrop(16204, wDust, 1.5, 1)
    addDrop(16203, wEss,  1.5, 1)
    addDrop(14344, wShd,  1.0, 1)
  else
    addDrop(16204, wDust, 3.5, 2)
    addDrop(16203, wEss,  2.5, 2)
    addDrop(14344, wShd,  1.0, 1)
  end

  local grossSum = 0
  local worstGross = nil
  for _, d in ipairs(breakdown) do
    grossSum = grossSum + d.contrib
    if d.chancePct >= 20 and d.minVal > 0 then
      if not worstGross or d.minVal < worstGross then
        worstGross = d.minVal
      end
    end
  end
  local netEV = math.floor(grossSum * 0.95)
  local netWorst = math.floor((worstGross or 0) * 0.95)
  return netEV, netWorst, breakdown, false
end

-- ==================== ОБРАБОТКА РЕЗУЛЬТАТОВ BROWSE ====================

function H.IsDisenchantableGear(quality, classID, subClassID, equipLoc, ilvl)
  if quality ~= 2 and quality ~= 3 then return false end
  if classID ~= 2 and classID ~= 4 then return false end
  if not ilvl or ilvl < 5 then return false end
  if not equipLoc or NON_DE_EQUIP_LOC[equipLoc] then return false end
  -- Misc Armor (subClassID == 0): разрешаем только кольца/шеи/тринкеты/левую руку
  if classID == 4 and subClassID == 0 and not MISC_ARMOR_DE_ALLOWED[equipLoc] then
    return false
  end
  return true
end

function H.IngestBrowseResults(results)
  if type(results) ~= "table" then return 0 end
  local maxBuyCopper = math.floor((tonumber(deState.maxBuyGold) or 5) * 10000 + 0.5)
  local maxSeenPrice = 0

  for _, res in ipairs(results) do
    local ik = res.itemKey
    local minP = tonumber(res.minPrice) or 0
    if ik and ik.itemID and ik.itemID > 0 and minP > 0 then
      if minP > maxSeenPrice then maxSeenPrice = minP end
      if maxBuyCopper <= 0 or minP <= maxBuyCopper then
        local kStr = H.MakeKeyStr(ik)
        local rec = deState.rawBrowse[kStr]
        if not rec then
          rec = {
            keyStr = kStr,
            itemKey = {
              itemID = ik.itemID,
              itemLevel = ik.itemLevel or 0,
              itemSuffix = ik.itemSuffix or 0,
              battlePetSpeciesID = ik.battlePetSpeciesID or 0,
            },
            itemID = ik.itemID,
            minPrice = minP,
            totalQty = tonumber(res.totalQuantity) or 1,
            resolved = false,
          }
          deState.rawBrowse[kStr] = rec
        else
          rec.minPrice = minP
          rec.totalQty = tonumber(res.totalQuantity) or rec.totalQty
        end
        H.TryResolveEntry(rec)
      end
    end
  end
  return maxSeenPrice
end

function H.TryResolveEntry(rec)
  if not rec then return false end
  local iid = rec.itemID
  local name, link, quality, baseIlvl, _, _, _, _, equipLoc, icon, _, classID, subClassID = H.GetItemInfoSafe(iid)

  -- Доп. страховка через C_AuctionHouse.GetItemKeyInfo (имя и иконка приходят сразу даже без кэша!)
  local keyInfo = nil
  if C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo then
    local ok, ki = pcall(C_AuctionHouse.GetItemKeyInfo, rec.itemKey)
    if ok and ki then keyInfo = ki end
  end

  if not name or not classID then
    deState.pendingItemInfo[iid] = true
    if C_Item and C_Item.RequestLoadItemDataByID then
      pcall(C_Item.RequestLoadItemDataByID, iid)
    end
    if keyInfo then
      rec.name = keyInfo.itemName or rec.name
      rec.icon = keyInfo.iconFileID or rec.icon
      rec.quality = keyInfo.quality or rec.quality
    end
    return false
  end

  local ilvl = (rec.itemKey and rec.itemKey.itemLevel and rec.itemKey.itemLevel > 0) and rec.itemKey.itemLevel or H.GetDetailedILvlSafe(link or iid, baseIlvl)
  rec.name = (keyInfo and keyInfo.itemName and keyInfo.itemName ~= "") and keyInfo.itemName or name
  rec.link = link
  rec.quality = (keyInfo and keyInfo.quality and keyInfo.quality > 0) and keyInfo.quality or quality
  rec.ilvl = ilvl or 0
  rec.equipLoc = equipLoc or ""
  rec.icon = icon or (keyInfo and keyInfo.iconFileID) or H.GetItemIconSafe(iid)
  rec.classID = classID
  rec.subClassID = subClassID or 0
  rec.canDE = H.IsDisenchantableGear(rec.quality, rec.classID, rec.subClassID, rec.equipLoc, rec.ilvl)
  rec.resolved = true
  deState.pendingItemInfo[iid] = nil
  return true
end

function H.RebuildFilteredList()
  local rows = {}
  local minProfCopper = math.floor((tonumber(deState.minProfitSilver) or 5) * 100 + 0.5)
  local maxBuyCopper = math.floor((tonumber(deState.maxBuyGold) or 5) * 10000 + 0.5)
  local nearFloor = -2000 -- показываем близкие до -20s если включена галочка
  local checked = 0
  local profCnt = 0
  local bestNear = nil

  for _, rec in pairs(deState.rawBrowse) do
    if not rec.resolved then
      H.TryResolveEntry(rec)
    end
    if rec.resolved and rec.canDE then
      local qOk = (deState.qualityMode == "all")
        or (deState.qualityMode == "green" and rec.quality == 2)
        or (deState.qualityMode == "blue" and rec.quality == 3)
      local gOk = (deState.gearMode == "all")
        or (deState.gearMode == "weapon" and rec.classID == 2)
        or (deState.gearMode == "armor" and rec.classID == 4)
      local pOk = (maxBuyCopper <= 0) or (rec.minPrice <= maxBuyCopper)

      if qOk and gOk and pOk then
        checked = checked + 1
        local evNet, worstNet, breakdown, isGuaranteed = H.CalcDisenchantEV(rec.quality, rec.classID, rec.ilvl)
        local profit = evNet - rec.minPrice
        rec.evNet = evNet
        rec.worstNet = worstNet
        rec.breakdown = breakdown
        rec.isGuaranteed = isGuaranteed
        rec.profit = profit

        if profit >= minProfCopper then
          profCnt = profCnt + 1
          table.insert(rows, rec)
        elseif deState.showNearMiss and profit >= nearFloor then
          table.insert(rows, rec)
        end
        if not bestNear or profit > bestNear then
          bestNear = profit
        end
      end
    end
  end

  local sk = deState.sortKey
  local desc = deState.sortDesc
  table.sort(rows, function(a, b)
    if sk == "name" then
      local na, nb = a.name or "", b.name or ""
      if na ~= nb then return desc and (na > nb) or (na < nb) end
    elseif sk == "ilvl" then
      if (a.ilvl or 0) ~= (b.ilvl or 0) then return desc and ((a.ilvl or 0) > (b.ilvl or 0)) or ((a.ilvl or 0) < (b.ilvl or 0)) end
    elseif sk == "price" then
      if (a.minPrice or 0) ~= (b.minPrice or 0) then return desc and ((a.minPrice or 0) > (b.minPrice or 0)) or ((a.minPrice or 0) < (b.minPrice or 0)) end
    elseif sk == "ev" then
      if (a.evNet or 0) ~= (b.evNet or 0) then return desc and ((a.evNet or 0) > (b.evNet or 0)) or ((a.evNet or 0) < (b.evNet or 0)) end
    end
    if (a.profit or 0) ~= (b.profit or 0) then
      return desc and ((a.profit or 0) > (b.profit or 0)) or ((a.profit or 0) < (b.profit or 0))
    end
    return (a.minPrice or 0) < (b.minPrice or 0)
  end)

  deState.filteredRows = rows
  deState.totalChecked = checked
  deState.totalProfitable = profCnt
  deState.bestNearProfit = bestNear
end

function H.SetStatus(msg, r, g, b)
  if deRefs.statusText then
    deRefs.statusText:SetText(msg or "")
    deRefs.statusText:SetTextColor(r or 0.75, g or 0.85, b or 0.95)
  end
end

function H.SetActionMsg(msg, r, g, b)
  if deRefs.actionMsg then
    deRefs.actionMsg:SetText(msg or "")
    deRefs.actionMsg:SetTextColor(r or 0.85, g or 0.92, b or 1.0)
  end
end

-- ==================== ОТРИСОВКА ТАБЛИЦЫ И ПРАВОЙ КАРТОЧКИ ====================

function H.UpdateHeaderVisuals()
  local titles = {
    name = "Предмет",
    ilvl = "Тип / iLvl",
    price = "Цена",
    ev = "Распыл EV",
    profit = "Выгода",
  }
  for k, btn in pairs(deState.hdrBtns) do
    if btn and btn.label then
      local t = titles[k] or k
      if deState.sortKey == k then
        btn.label:SetText("|cff00e5ff" .. t .. (deState.sortDesc and " v" or " ^") .. "|r")
      else
        btn.label:SetText("|cff94a3b8" .. t .. "|r")
      end
    end
  end
end

function H.RefreshTable()
  H.UpdateHeaderVisuals()
  if deRefs.summaryLine then
    local nearTxt = ""
    if deState.totalChecked > 0 and deState.totalProfitable == 0 and deState.bestNearProfit then
      local sign = deState.bestNearProfit >= 0 and "+" or "-"
      nearTxt = string.format("  •  Ближайшая: |cffffd100%s%s|r", sign, H.FormatMoneyPlain(math.abs(deState.bestNearProfit)))
    end
    local profClr = (deState.totalProfitable > 0) and "|cff34d399" or "|cff94a3b8"
    deRefs.summaryLine:SetText(string.format(
      "Проверено шмота: |cffffffff%d|r  •  В плюсе: %s%d|r  •  В списке: |cffffffff%d|r%s",
      deState.totalChecked, profClr, deState.totalProfitable, #deState.filteredRows, nearTxt
    ))
  end

  local sc = deRefs.scrollChild
  if not sc then return end
  local rowH = 26
  local rows = deState.filteredRows
  sc:SetHeight(math.max(1, #rows * rowH + 8))

  local minProfCopper = math.floor((tonumber(deState.minProfitSilver) or 5) * 100 + 0.5)

  for i, rec in ipairs(rows) do
    local row = deState.rowPool[i]
    if not row then
      row = CreateFrame("Button", nil, sc, "BackdropTemplate")
      row:SetHeight(rowH - 2)
      row:SetBackdrop(BACKDROP_MAIN)
      row.icon = row:CreateTexture(nil, "ARTWORK")
      row.icon:SetSize(18, 18)
      row.icon:SetPoint("LEFT", 5, 0)

      row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.nameText:SetPoint("LEFT", 28, 0)
      row.nameText:SetWidth(194)
      row.nameText:SetJustifyH("LEFT")
      row.nameText:SetWordWrap(false)
      if row.nameText.SetMaxLines then row.nameText:SetMaxLines(1) end

      row.typeText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.typeText:SetPoint("LEFT", 226, 0)
      row.typeText:SetWidth(74)
      row.typeText:SetJustifyH("RIGHT")

      row.qtyText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.qtyText:SetPoint("LEFT", 304, 0)
      row.qtyText:SetWidth(30)
      row.qtyText:SetJustifyH("RIGHT")

      row.priceText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.priceText:SetPoint("LEFT", 338, 0)
      row.priceText:SetWidth(72)
      row.priceText:SetJustifyH("RIGHT")

      row.evText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.evText:SetPoint("LEFT", 414, 0)
      row.evText:SetWidth(72)
      row.evText:SetJustifyH("RIGHT")

      row.profText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.profText:SetPoint("LEFT", 490, 0)
      row.profText:SetWidth(78)
      row.profText:SetJustifyH("RIGHT")

      row:SetScript("OnClick", function(self)
        if not self._rec then return end
        deState.selectedKey = self._rec.keyStr
        deState.selectedRow = self._rec
        deState.liveAuctions = {}
        deState.selectedAuctionIdx = 1
        H.RefreshTable()
        H.RefreshRightPanel()
        H.QuerySelectedItemAuctions()
      end)
      row:SetScript("OnEnter", function(self)
        if not self._rec then return end
        self:SetBackdropBorderColor(0.0, 0.90, 1.0, 1.0)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self._rec.link then
          pcall(GameTooltip.SetHyperlink, GameTooltip, self._rec.link)
        elseif self._rec.itemID then
          pcall(GameTooltip.SetItemByID, GameTooltip, self._rec.itemID)
        end
        GameTooltip:Show()
      end)
      row:SetScript("OnLeave", function(self)
        GameTooltip:Hide()
        if self._rec and deState.selectedKey == self._rec.keyStr then
          self:SetBackdropBorderColor(0.0, 0.90, 1.0, 1.0)
        else
          self:SetBackdropBorderColor(0.14, 0.20, 0.28, 0.5)
        end
      end)
      deState.rowPool[i] = row
    end

    row._rec = rec
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", sc, "TOPLEFT", 2, -2 - (i - 1) * rowH)
    row:SetPoint("TOPRIGHT", sc, "TOPRIGHT", -2, -2 - (i - 1) * rowH)

    local isSel = (deState.selectedKey == rec.keyStr)
    if isSel then
      row:SetBackdropColor(0.08, 0.26, 0.36, 0.95)
      row:SetBackdropBorderColor(0.0, 0.90, 1.0, 1.0)
    elseif (rec.profit or 0) >= minProfCopper then
      row:SetBackdropColor(0.06, 0.16, 0.14, 0.92)
      row:SetBackdropBorderColor(0.14, 0.36, 0.28, 0.75)
    else
      local bg = (i % 2 == 0) and 0.06 or 0.08
      row:SetBackdropColor(bg, bg + 0.02, bg + 0.05, 0.90)
      row:SetBackdropBorderColor(0.14, 0.20, 0.28, 0.5)
    end

    row.icon:SetTexture(rec.icon or H.GetItemIconSafe(rec.itemID))
    local qClr = (rec.quality == 3) and "|cff38bdf8" or "|cff4ade80"
    local tag = (rec.quality == 3) and "[С] " or "[З] "
    row.nameText:SetText(qClr .. tag .. (rec.name or ("#" .. tostring(rec.itemID))) .. "|r")

    local kindTxt = (rec.classID == 2) and "Оруж" or "Брон"
    local kindClr = (rec.classID == 2) and "|cfffbbf24" or "|cff94a3b8"
    row.typeText:SetText(string.format("%s%s|r i%d", kindClr, kindTxt, rec.ilvl or 0))
    row.qtyText:SetText("|cffcbd5e1" .. tostring(rec.totalQty or 1) .. "|r")
    row.priceText:SetText(H.FormatMoney(rec.minPrice or 0))
    row.evText:SetText("|cffc084fc" .. H.FormatMoneyPlain(rec.evNet or 0) .. "|r")

    local p = rec.profit or 0
    if p >= minProfCopper then
      row.profText:SetText("|cff34d399+" .. H.FormatMoneyPlain(p) .. "|r")
    elseif p >= 0 then
      row.profText:SetText("|cfffbbf24+" .. H.FormatMoneyPlain(p) .. "|r")
    else
      row.profText:SetText("|cffff7849-" .. H.FormatMoneyPlain(math.abs(p)) .. "|r")
    end
    row:Show()
  end

  for i = #rows + 1, #deState.rowPool do
    deState.rowPool[i]:Hide()
  end

  if deRefs.emptyHint then
    if #rows == 0 then
      if deState.scanning then
        deRefs.emptyHint:SetText("|cff38bdf8Сканирую дешёвую зелёнку и синьку на аукционе...|r")
      elseif deState.totalChecked > 0 then
        deRefs.emptyHint:SetText("|cff94a3b8Проверено " .. tostring(deState.totalChecked) .. " шмоток — сейчас всё дороже своего распыла.\nВключи «Авто 20с», чтобы поймать дешёвый дроп со звуком!|r")
      else
        deRefs.emptyHint:SetText("|cff94a3b8Нажми «Сканировать шмот» сверху, чтобы проверить\nзелёнку и синьку на аукционе против живых цен распыла!|r")
      end
      deRefs.emptyHint:Show()
    else
      deRefs.emptyHint:Hide()
    end
  end
end

function H.RefreshRightPanel()
  local rec = deState.selectedRow
  if not rec then
    if deRefs.rIcon then deRefs.rIcon:SetTexture(136244) end
    if deRefs.rTitle then deRefs.rTitle:SetText("|cffc084fcВыбери шмотку в таблице слева|r") end
    if deRefs.rSub then
      local mySkill = H.GetPlayerEnchantingSkill()
      if mySkill then
        deRefs.rSub:SetText(string.format("|cff34d399Твой навык Наложения чар: %d|r  •  Жми «Сканировать шмот»!", mySkill))
      else
        deRefs.rSub:SetText("|cff94a3b8На этом персонаже нет Наложения чар (можно пересылать почтой альту-чарователю!)|r")
      end
    end
    if deRefs.rBreakdown then
      deRefs.rBreakdown:SetText(
        "|cffcbd5e1Как это работает:\n" ..
        "1. Нажми |cff00e5ff«Сканировать шмот»|r (или включи |cfffbbf24«Авто 20с»|r).\n" ..
        "2. Аддон проверяет дешёвую |cff4ade80зелёнку|r и |cff38bdf8синьку|r по живым ценам пыли/субстанций/осколков.\n" ..
        "3. |cfffbbf24Зелёное оружие|r даёт 75% шанс субстанции (самое жирное!).\n" ..
        "4. |cff38bdf8Синька|r даёт почти 100% гарантированный осколок.\n" ..
        "5. Все расчёты уже с вычетом |cffff78495% комиссии|r аукциона!|r"
      )
    end
    for _, lb in ipairs(deState.lotLabels) do lb:Hide() end
    if deRefs.buyBtn then
      deRefs.buyBtn:SetText("Выбери шмотку слева")
      deRefs.buyBtn:Disable()
    end
    if deRefs.openAhBtn then deRefs.openAhBtn:Disable() end
    return
  end

  if deRefs.rIcon then deRefs.rIcon:SetTexture(rec.icon or H.GetItemIconSafe(rec.itemID)) end
  local qClr = (rec.quality == 3) and "|cff38bdf8" or "|cff4ade80"
  local qWord = (rec.quality == 3) and "Синька" or "Зелёнка"
  local kindWord = (rec.classID == 2) and "Оружие" or "Броня"
  if deRefs.rTitle then
    deRefs.rTitle:SetText(qClr .. (rec.name or ("#" .. tostring(rec.itemID))) .. "|r")
  end

  local reqSkill = H.RequiredEnchantSkill(rec.ilvl or 0)
  local mySkill = H.GetPlayerEnchantingSkill()
  local skillTxt
  if mySkill then
    if mySkill >= reqSkill then
      skillTxt = string.format("|cff34d399Навык %d/%d OK|r", mySkill, reqSkill)
    else
      skillTxt = string.format("|cffff6b6bНужен навык %d (у тебя %d)|r", reqSkill, mySkill)
    end
  else
    skillTxt = string.format("|cff94a3b8Навык чар: %d (альту)|r", reqSkill)
  end
  if deRefs.rSub then
    deRefs.rSub:SetText(string.format("%s • %s • iLvl %d • %s", qWord, kindWord, rec.ilvl or 0, skillTxt))
  end

  -- Берём live ilvl / EV от выбранного конкретного лота, если он уже загрузился
  local selLot = deState.liveAuctions[deState.selectedAuctionIdx]
  local useIlvl = (selLot and selLot.ilvl and selLot.ilvl > 0) and selLot.ilvl or (rec.ilvl or 0)
  local evNet, worstNet, breakdown, isGuaranteed = H.CalcDisenchantEV(rec.quality, rec.classID, useIlvl)
  local usePrice = (selLot and selLot.buyout) or (rec.minPrice or 0)
  local useProfit = evNet - usePrice

  -- Таблица выпадения распыла
  local lines = {}
  table.insert(lines, "|cffffd100Что выпадет при распыле (учтено -5% АН):|r")
  for _, d in ipairs(breakdown) do
    local qtyStr = (d.avgQty == 1.0) and "1 шт" or string.format("~%.1f шт", d.avgQty)
    table.insert(lines, string.format(
      "  |cff38bdf8%3d%%|r  %s x |cffffffff%s|r (%s) -> |cffcbd5e1%s|r",
      d.chancePct, qtyStr, d.name, H.FormatMoneyPlain(d.unitPrice), H.FormatMoneyPlain(d.contrib)
    ))
  end
  table.insert(lines, "")
  local profClr = (useProfit >= 0) and "|cff34d399+" or "|cffff6b6b-"
  table.insert(lines, string.format(
    "Средний выход: |cffc084fc%s|r  |  Выгода: %s%s|r",
    H.FormatMoneyPlain(evNet), profClr, H.FormatMoneyPlain(math.abs(useProfit))
  ))
  if isGuaranteed then
    table.insert(lines, "|cff38bdf8ГАРАНТИЯ ОСКОЛКА (99.5%): почти без рандома!|r")
  else
    table.insert(lines, string.format("|cff94a3b8Худший прок: %s (профит виден на дистанции)|r", H.FormatMoneyPlain(worstNet)))
  end
  if deRefs.rBreakdown then
    deRefs.rBreakdown:SetText(table.concat(lines, "\n"))
  end

  -- Живые индивидуальные лоты на аукционе
  for i = 1, 5 do
    local lb = deState.lotLabels[i]
    local lot = deState.liveAuctions[i]
    if lb then
      if lot then
        local lp = evNet - lot.buyout
        local lpClr = (lp >= 0) and "|cff34d399+" or "|cffff7849-"
        local tl = TIME_LEFT_RU[lot.timeLeft or 2] or ""
        local selMark = (i == deState.selectedAuctionIdx) and "|cff00e5ff> |r" or "  "
        lb.txt:SetText(string.format(
          "%s%d. %s  |cff94a3b8(%s)|r  -> %s%s|r",
          selMark, i, H.FormatMoney(lot.buyout), tl, lpClr, H.FormatMoneyPlain(math.abs(lp))
        ))
        if i == deState.selectedAuctionIdx then
          lb:SetBackdropColor(0.08, 0.24, 0.34, 0.95)
          lb:SetBackdropBorderColor(0.0, 0.85, 1.0, 0.9)
        else
          lb:SetBackdropColor(0.06, 0.09, 0.13, 0.85)
          lb:SetBackdropBorderColor(0.16, 0.22, 0.30, 0.6)
        end
        lb:Show()
      elseif i == 1 then
        lb:SetBackdropColor(0.06, 0.09, 0.13, 0.5)
        lb:SetBackdropBorderColor(0.16, 0.22, 0.30, 0.3)
        if deState.waitingItemSearch then
          lb.txt:SetText("|cff38bdf8Загружаю живые лоты с аукциона...|r")
        else
          lb.txt:SetText("|cff94a3b8Живых лотов с выкупом нет (или уже выкупили).|r")
        end
        lb:Show()
      else
        lb:Hide()
      end
    end
  end

  -- Кнопка покупки 1 кликом
  if deRefs.openAhBtn then
    deRefs.openAhBtn:SetEnabled(deState.host and deState.host.isAHOpen and deState.host.isAHOpen() or false)
  end
  if deRefs.buyBtn then
    local ahOpen = deState.host and deState.host.isAHOpen and deState.host.isAHOpen()
    local cash = GetMoney and GetMoney() or 0
    if selLot and ahOpen and selLot.auctionID and selLot.buyout > 0 then
      local canAfford = (cash >= selLot.buyout)
      local lp = evNet - selLot.buyout
      local pSign = lp >= 0 and "+" or "-"
      deRefs.buyBtn:SetText(string.format("Купить (%s • %s%s)", H.FormatMoneyPlain(selLot.buyout), pSign, H.FormatMoneyPlain(math.abs(lp))))
      if lp >= 0 then
        deRefs.buyBtn:SetBackdropColor(0.08, 0.46, 0.30, 1.0)
      else
        deRefs.buyBtn:SetBackdropColor(0.46, 0.22, 0.16, 1.0)
      end
      deRefs.buyBtn:SetEnabled(canAfford and (deState.buyingAuctionID == nil))
    else
      deRefs.buyBtn:SetText(deState.waitingItemSearch and "Загрузка лота..." or "Нет лота для покупки")
      deRefs.buyBtn:SetBackdropColor(0.18, 0.22, 0.28, 1.0)
      deRefs.buyBtn:Disable()
    end
  end
end

-- ==================== СЕТЕВЫЕ ЗАПРОСЫ К C_AuctionHouse ====================

function H.CancelWatchdog()
  if deState.scanWatchdog and deState.scanWatchdog.Cancel then
    pcall(deState.scanWatchdog.Cancel, deState.scanWatchdog)
  end
  deState.scanWatchdog = nil
end

function H.ArmWatchdog(sec)
  H.CancelWatchdog()
  local tok = deState.scanToken
  if C_Timer and C_Timer.NewTimer then
    deState.scanWatchdog = C_Timer.NewTimer(sec or 5.0, function()
      deState.scanWatchdog = nil
      if not deState.scanning or deState.scanToken ~= tok then return end
      -- Если ответ не пришёл за 5с — аккуратно завершаем с тем, что уже собрали (никогда не висим вечно!)
      H.FinishGearScan(true)
    end)
  end
end

function H.IsAHThrottleReady()
  if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
    local ok, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    if ok then return ready and true or false end
  end
  return true
end

function H.FlushThrottledAction()
  if not deState.scanning then return end
  if not (deState.host and deState.host.isAHOpen and deState.host.isAHOpen()) then
    H.StopScan(true)
    return
  end
  if not H.IsAHThrottleReady() then return end

  if deState.pendingBrowseQuery then
    local q = deState.pendingBrowseQuery
    deState.pendingBrowseQuery = nil
    local ok, err = pcall(C_AuctionHouse.SendBrowseQuery, q)
    if not ok then
      H.StopScan(true)
      H.SetStatus("Не удалось запустить поиск шмота: " .. tostring(err), 1.0, 0.45, 0.45)
      return
    end
    H.ArmWatchdog(5.5)
  elseif deState.pendingMorePages then
    deState.pendingMorePages = false
    if C_AuctionHouse and C_AuctionHouse.RequestMoreBrowseResults then
      local ok = pcall(C_AuctionHouse.RequestMoreBrowseResults)
      if not ok then
        H.FinishGearScan()
        return
      end
      H.ArmWatchdog(5.0)
    else
      H.FinishGearScan()
    end
  end
end

function H.StopScan(silent)
  deState.scanning = false
  deState.pendingBrowseQuery = nil
  deState.pendingMorePages = false
  deState.scanToken = (deState.scanToken or 0) + 1
  H.CancelWatchdog()
  if deRefs.scanBtn then
    deRefs.scanBtn:SetText("Сканировать шмот")
    deRefs.scanBtn:SetBackdropColor(0.42, 0.16, 0.56, 1.0)
  end
  if not silent then
    H.SetStatus("Скан распыла остановлен.", 1.0, 0.82, 0.35)
  end
end

function H.StopAuto(silent)
  deState.autoRunning = false
  if deState.autoTicker then
    deState.autoTicker:Cancel()
    deState.autoTicker = nil
  end
  if deRefs.autoBtn then
    deRefs.autoBtn:SetText("Авто 20с")
    deRefs.autoBtn:SetBackdropColor(0.16, 0.24, 0.34, 1.0)
  end
  if not silent then
    H.SetStatus("Авто-снайпер распыла выключен.", 0.8, 0.85, 0.95)
  end
end

function H.StartGearScan(fromAuto)
  if not (deState.host and deState.host.isAHOpen and deState.host.isAHOpen()) then
    H.SetStatus("Открой окно аукциона у аукциониста, чтобы сканировать шмот!", 1.0, 0.45, 0.45)
    H.StopAuto(true)
    return
  end
  if NS.Scanner and NS.Scanner.IsRunning and NS.Scanner.IsRunning() then
    if not fromAuto then
      H.SetStatus("Сейчас идёт скан в «Скупке» — дождись его или нажми Стоп там!", 1.0, 0.78, 0.30)
    end
    return
  end
  if deState.refreshingMats then
    if not fromAuto then
      H.SetStatus("Дождись обновления цен пыли (осталась пара секунд)!", 1.0, 0.78, 0.30)
    end
    return
  end
  if not (C_AuctionHouse and C_AuctionHouse.SendBrowseQuery) then
    H.SetStatus("API аукциона SendBrowseQuery недоступен в этом клиенте.", 1.0, 0.4, 0.4)
    return
  end

  -- Считаем свежие значения из полей
  if deRefs.minProfInput then
    local mp = tonumber(deRefs.minProfInput:GetText())
    if mp and mp >= 0 then deState.minProfitSilver = mp end
  end
  if deRefs.maxBuyInput then
    local mb = tonumber(deRefs.maxBuyInput:GetText())
    if mb and mb >= 0 then deState.maxBuyGold = mb end
  end
  if deRefs.minLvlInput then
    local ml = tonumber(deRefs.minLvlInput:GetText())
    if ml and ml >= 0 then deState.minReqLevel = math.floor(ml) end
  end

  deState.scanning = true
  deState.scanPages = 0
  deState.retryCount = 0
  deState.scanToken = (deState.scanToken or 0) + 1
  deState.pendingBrowseQuery = nil
  deState.pendingMorePages = false
  deState.rawBrowse = {}
  deState.pendingItemInfo = {}

  if deRefs.scanBtn then
    deRefs.scanBtn:SetText("Стоп")
    deRefs.scanBtn:SetBackdropColor(0.62, 0.16, 0.18, 1.0)
  end

  -- ТОЧНЫЕ константы Blizzard ModernAH: UncommonQuality и RareQuality!
  local filters = {}
  if Enum and Enum.AuctionHouseFilter then
    local fGreen = Enum.AuctionHouseFilter.UncommonQuality or Enum.AuctionHouseFilter.UncommonOnly
    local fBlue  = Enum.AuctionHouseFilter.RareQuality or Enum.AuctionHouseFilter.RareOnly
    if (deState.qualityMode == "all" or deState.qualityMode == "green") and fGreen then
      table.insert(filters, fGreen)
    end
    if (deState.qualityMode == "all" or deState.qualityMode == "blue") and fBlue then
      table.insert(filters, fBlue)
    end
  end

  local clsWeapon = (Enum and Enum.ItemClass and Enum.ItemClass.Weapon) or 2
  local clsArmor  = (Enum and Enum.ItemClass and Enum.ItemClass.Armor) or 4
  local classFilters = {}
  if deState.gearMode == "all" or deState.gearMode == "weapon" then
    table.insert(classFilters, { classID = clsWeapon })
  end
  if deState.gearMode == "all" or deState.gearMode == "armor" then
    table.insert(classFilters, { classID = clsArmor })
  end

  local minLvl = (deState.minReqLevel and deState.minReqLevel > 0) and deState.minReqLevel or nil
  local priceOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
  local query = {
    searchString = "",
    minLevel = minLvl,
    maxLevel = nil,
    filters = filters,
    itemClassFilters = classFilters,
    sorts = { { sortOrder = priceOrder, reverseSort = false } },
  }

  deState.pendingBrowseQuery = query
  H.SetStatus(fromAuto and "Авто-проверка зелёнки и синьки..." or "Сканирую самую дешёвую зелёнку и синьку на аукционе...", 0.35, 0.85, 1.0)
  H.RefreshTable()
  H.ArmWatchdog(6.0)
  H.FlushThrottledAction()
end

function H.FinishGearScan(timedOut)
  local wasAuto = deState.autoRunning
  H.StopScan(true)
  H.RebuildFilteredList()
  H.RefreshTable()
  H.RefreshRightPanel()

  if deState.totalProfitable > 0 then
    if PlaySound then
      pcall(PlaySound, (SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN) or 5274, "Master")
    end
    H.SetStatus(string.format("НАЙДЕНО %d выгодных шмоток под распыл (проверено %d)! Кликай и забирай!", deState.totalProfitable, deState.totalChecked), 0.25, 0.95, 0.55)
  elseif timedOut and deState.totalChecked == 0 then
    H.SetStatus("Сервер аукциона не ответил вовремя (троттлинг) — нажми «Сканировать шмот» ещё раз!", 1.0, 0.72, 0.35)
  else
    local tail = wasAuto and " Авто-снайпер продолжает караулить каждые 20с." or " Попробуй «Авто 20с» или проверь позже."
    H.SetStatus(string.format("Готово! Проверено %d шмоток (стр. %d) — в плюсе сейчас 0.%s", deState.totalChecked, deState.scanPages, tail), 0.85, 0.88, 0.95)
  end
end

function H.RequestNextBrowsePage()
  if not deState.scanning then return end
  if not (deState.host and deState.host.isAHOpen and deState.host.isAHOpen()) then
    H.StopScan(true)
    return
  end
  local hasFull = C_AuctionHouse.HasFullBrowseResults and C_AuctionHouse.HasFullBrowseResults()
  if hasFull or deState.scanPages >= deState.maxPages then
    H.FinishGearScan(false)
    return
  end
  if C_AuctionHouse.RequestMoreBrowseResults then
    deState.pendingMorePages = true
    H.ArmWatchdog(5.5)
    H.FlushThrottledAction()
  else
    H.FinishGearScan(false)
  end
end

function H.QuerySelectedItemAuctions()
  local rec = deState.selectedRow
  if not rec or not rec.itemKey then return end
  if not (deState.host and deState.host.isAHOpen and deState.host.isAHOpen()) then
    H.SetActionMsg("Открой аукцион, чтобы загрузить живые лоты!", 1.0, 0.45, 0.45)
    return
  end
  if not (C_AuctionHouse and C_AuctionHouse.SendSearchQuery) then return end

  deState.waitingItemSearch = true
  deState.liveAuctions = {}
  deState.selectedAuctionIdx = 1
  H.RefreshRightPanel()

  local buyoutOrder = (Enum and Enum.AuctionHouseSortOrder and (Enum.AuctionHouseSortOrder.Buyout or Enum.AuctionHouseSortOrder.Price)) or 4
  local ok, err = pcall(C_AuctionHouse.SendSearchQuery, rec.itemKey, { { sortOrder = buyoutOrder, reverseSort = false } }, false)
  if not ok then
    deState.waitingItemSearch = false
    H.SetActionMsg("Ошибка загрузки лотов: " .. tostring(err), 1.0, 0.45, 0.45)
    H.RefreshRightPanel()
  end
end

function H.ReadSelectedItemAuctions()
  local rec = deState.selectedRow
  if not rec or not rec.itemKey then return end
  if not (C_AuctionHouse and C_AuctionHouse.GetNumItemSearchResults and C_AuctionHouse.GetItemSearchResultInfo) then return end

  local okN, num = pcall(C_AuctionHouse.GetNumItemSearchResults, rec.itemKey)
  if not okN or type(num) ~= "number" then num = 0 end

  local lots = {}
  for i = 1, math.min(num, 15) do
    local okI, info = pcall(C_AuctionHouse.GetItemSearchResultInfo, rec.itemKey, i)
    if okI and info and info.buyoutAmount and info.buyoutAmount > 0 and info.auctionID then
      local realIlvl = info.itemLink and H.GetDetailedILvlSafe(info.itemLink, rec.ilvl) or rec.ilvl
      table.insert(lots, {
        auctionID = info.auctionID,
        buyout = info.buyoutAmount,
        bid = info.bidAmount or 0,
        timeLeft = info.timeLeft or 2,
        itemLink = info.itemLink,
        ilvl = realIlvl or rec.ilvl,
      })
    end
  end
  table.sort(lots, function(a, b) return a.buyout < b.buyout end)
  deState.liveAuctions = lots
  deState.selectedAuctionIdx = 1
  deState.waitingItemSearch = false

  -- Обновим цену и реальный ilvl в самой строке таблицы
  if #lots > 0 then
    rec.minPrice = lots[1].buyout
    if lots[1].ilvl and lots[1].ilvl > 0 then
      rec.ilvl = lots[1].ilvl
    end
    local evNet, worstNet, breakdown, isGuaranteed = H.CalcDisenchantEV(rec.quality, rec.classID, rec.ilvl)
    rec.evNet = evNet
    rec.worstNet = worstNet
    rec.breakdown = breakdown
    rec.isGuaranteed = isGuaranteed
    rec.profit = evNet - rec.minPrice
  end

  H.RefreshTable()
  H.RefreshRightPanel()
end

-- Быстрое обновление живых цен всех 23 материалов распыла через NS.Scanner.ScanSingle
function H.StartRefreshMatPrices()
  if not (deState.host and deState.host.isAHOpen and deState.host.isAHOpen()) then
    H.SetStatus("Открой аукцион, чтобы обновить живые цены пыли и осколков!", 1.0, 0.45, 0.45)
    return
  end
  if deState.scanning then
    H.SetStatus("Сначала дождись конца скана шмота!", 1.0, 0.78, 0.30)
    return
  end
  if NS.Scanner and NS.Scanner.IsRunning and NS.Scanner.IsRunning() then
    H.SetStatus("Подожди завершения скана в «Скупке»!", 1.0, 0.78, 0.30)
    return
  end
  if not (NS.Scanner and NS.Scanner.ScanSingle) then return end

  deState.refreshingMats = true
  deState.matsQueueIdx = 0
  if deRefs.refreshMatsBtn then
    deRefs.refreshMatsBtn:SetText("Обновляю...")
    deRefs.refreshMatsBtn:Disable()
  end

  local function nextMat()
    if not deState.refreshingMats then return end
    if not (deState.host and deState.host.isAHOpen and deState.host.isAHOpen()) then
      deState.refreshingMats = false
      if deRefs.refreshMatsBtn then
        deRefs.refreshMatsBtn:SetText("Обновить пыль (23)")
        deRefs.refreshMatsBtn:Enable()
      end
      return
    end
    deState.matsQueueIdx = deState.matsQueueIdx + 1
    local m = ENCHANT_MATS[deState.matsQueueIdx]
    if not m then
      deState.refreshingMats = false
      if deRefs.refreshMatsBtn then
        deRefs.refreshMatsBtn:SetText("Обновить пыль (23)")
        deRefs.refreshMatsBtn:Enable()
      end
      H.UpdateMatBarUI()
      H.RebuildFilteredList()
      H.RefreshTable()
      H.RefreshRightPanel()
      H.SetStatus("Живые цены всех 23 реагентов распыла обновлены!", 0.25, 0.95, 0.55)
      return
    end
    H.SetStatus(string.format("Обновляю цены распыла (%d/%d): %s...", deState.matsQueueIdx, #ENCHANT_MATS, m.short), 0.35, 0.85, 1.0)
    NS.Scanner.ScanSingle({ id = m.id, name = m.name, cat = "enchant" }, function(item, levels)
      if levels and #levels > 0 and (levels[1].price or 0) > 0 then
        deState.matPrices[item.id] = { price = levels[1].price, src = "живой скан" }
        if deState.host and deState.host.saveScannedLevels then
          deState.host.saveScannedLevels(item.id, item.name, levels)
        end
      end
      if C_Timer and C_Timer.After then
        C_Timer.After(0.05, nextMat)
      else
        nextMat()
      end
    end)
  end

  nextMat()
end

-- ==================== СОБЫТИЯ BLIZZARD AH ====================

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
eventFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
eventFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_FAILURE")
eventFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
eventFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
eventFrame:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
eventFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
eventFrame:RegisterEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")

eventFrame:SetScript("OnEvent", function(_, event, arg1)
  if event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
    if deState.scanning and (deState.pendingBrowseQuery or deState.pendingMorePages) then
      H.FlushThrottledAction()
    end

  elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" or event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
    if not deState.scanning then return end
    if deState.retryCount < 1 then
      deState.retryCount = deState.retryCount + 1
      deState.pendingMorePages = (deState.scanPages > 0)
      H.SetStatus("Аукцион попросил паузу — повторяю запрос...", 1.0, 0.82, 0.35)
      if C_Timer and C_Timer.After then
        C_Timer.After(0.9, function()
          if deState.scanning then H.FlushThrottledAction() end
        end)
      end
    else
      H.FinishGearScan(true)
    end

  elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
    if not deState.scanning then return end
    H.CancelWatchdog()
    local resList
    if event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" and type(arg1) == "table" then
      resList = arg1
    elseif C_AuctionHouse and C_AuctionHouse.GetBrowseResults then
      local ok, r = pcall(C_AuctionHouse.GetBrowseResults)
      if ok then resList = r end
    end
    deState.scanPages = deState.scanPages + 1
    local maxSeen = H.IngestBrowseResults(resList or {})
    local maxBuyCopper = math.floor((tonumber(deState.maxBuyGold) or 5) * 10000 + 0.5)

    H.RebuildFilteredList()
    H.RefreshTable()
    H.SetStatus(string.format("Скан стр. %d/%d • проверено %d шмоток • в плюсе: %d...", deState.scanPages, deState.maxPages, deState.totalChecked, deState.totalProfitable), 0.35, 0.85, 1.0)

    -- Так как сортировка по цене (от дешёвых к дорогим), как только цена превысила наш потолок или пришла пустая страница — завершаем!
    if (not resList or #resList == 0) or (maxBuyCopper > 0 and maxSeen > maxBuyCopper) then
      H.FinishGearScan(false)
    else
      H.RequestNextBrowsePage()
    end

  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
    if not deState.waitingItemSearch then return end
    H.ReadSelectedItemAuctions()

  elseif event == "GET_ITEM_INFO_RECEIVED" then
    local iid = tonumber(arg1)
    if iid and deState.pendingItemInfo[iid] then
      deState.pendingItemInfo[iid] = nil
      if not deState.refreshThrottled and C_Timer and C_Timer.After then
        deState.refreshThrottled = true
        C_Timer.After(0.25, function()
          deState.refreshThrottled = false
          H.RebuildFilteredList()
          H.RefreshTable()
          if deState.selectedRow then H.RefreshRightPanel() end
        end)
      end
    end

  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
    if deState.buyingAuctionID then
      deState.buyingAuctionID = nil
      H.SetActionMsg("Куплено! Забери шмотку с почты и распыли её!", 0.25, 0.95, 0.55)
      if C_Timer and C_Timer.After then
        C_Timer.After(0.35, function()
          H.QuerySelectedItemAuctions()
        end)
      end
    end
  end
end)

-- ==================== ВИЗУАЛЬНЫЕ КНОПКИ ФИЛЬТРОВ ====================

function H.UpdateFilterButtonsVisual()
  for k, b in pairs(deState.qualBtns) do
    if deState.qualityMode == k then
      b:SetBackdropColor(0.38, 0.16, 0.52, 1.0)
      b:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
    else
      b:SetBackdropColor(0.10, 0.14, 0.20, 1.0)
      b:SetBackdropBorderColor(0.24, 0.30, 0.38, 1.0)
    end
  end
  for k, b in pairs(deState.gearBtns) do
    if deState.gearMode == k then
      b:SetBackdropColor(0.08, 0.36, 0.44, 1.0)
      b:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
    else
      b:SetBackdropColor(0.10, 0.14, 0.20, 1.0)
      b:SetBackdropBorderColor(0.24, 0.30, 0.38, 1.0)
    end
  end
end

-- ==================== СБОРКА ИНТЕРФЕЙСА ВКЛАДКИ ====================

function DE.Build(panel, host)
  deState.host = host
  local mkBtn = host.createFlatButton
  local mkInput = host.createInputBox

  -- Верхняя панель фильтров (ряд 1)
  local topBar = CreateFrame("Frame", nil, panel)
  topBar:SetPoint("TOPLEFT", panel, "TOPLEFT", 6, -6)
  topBar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -6, -6)
  topBar:SetHeight(58)

  local x = 4
  local qualDefs = {
    { key = "all",   label = "Все (З+С)", w = 72 },
    { key = "green", label = "|cff4ade80Зелёнка|r", w = 64 },
    { key = "blue",  label = "|cff38bdf8Синька|r",  w = 58 },
  }
  for _, qd in ipairs(qualDefs) do
    local b = mkBtn(topBar, qd.w, 24, qd.label, 0.10, 0.14, 0.20)
    b:SetPoint("TOPLEFT", topBar, "TOPLEFT", x, -2)
    b:SetScript("OnClick", function()
      deState.qualityMode = qd.key
      H.UpdateFilterButtonsVisual()
      H.RebuildFilteredList()
      H.RefreshTable()
    end)
    deState.qualBtns[qd.key] = b
    x = x + qd.w + 3
  end

  x = x + 6
  local gearDefs = {
    { key = "all",    label = "Оруж+Брон", w = 78 },
    { key = "weapon", label = "Оружие",    w = 58 },
    { key = "armor",  label = "Броня",     w = 50 },
  }
  for _, gd in ipairs(gearDefs) do
    local b = mkBtn(topBar, gd.w, 24, gd.label, 0.10, 0.14, 0.20)
    b:SetPoint("TOPLEFT", topBar, "TOPLEFT", x, -2)
    b:SetScript("OnClick", function()
      deState.gearMode = gd.key
      H.UpdateFilterButtonsVisual()
      H.RebuildFilteredList()
      H.RefreshTable()
    end)
    deState.gearBtns[gd.key] = b
    x = x + gd.w + 3
  end

  -- Поля «Профит >=» и «Макс цена»
  local mpLbl = topBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  mpLbl:SetPoint("TOPLEFT", topBar, "TOPLEFT", x + 8, -8)
  mpLbl:SetText("Плюс >=")

  deRefs.minProfInput = mkInput(topBar, 32, 22, tostring(deState.minProfitSilver))
  deRefs.minProfInput:SetPoint("LEFT", mpLbl, "RIGHT", 4, 0)
  deRefs.minProfInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    local v = tonumber(self:GetText())
    if v and v >= 0 then
      deState.minProfitSilver = v
      H.RebuildFilteredList()
      H.RefreshTable()
    end
  end)
  local mpUnit = topBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  mpUnit:SetPoint("LEFT", deRefs.minProfInput, "RIGHT", 2, 0)
  mpUnit:SetText("s")

  local mbLbl = topBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  mbLbl:SetPoint("LEFT", mpUnit, "RIGHT", 8, 0)
  mbLbl:SetText("Цена <=")

  deRefs.maxBuyInput = mkInput(topBar, 30, 22, tostring(deState.maxBuyGold))
  deRefs.maxBuyInput:SetPoint("LEFT", mbLbl, "RIGHT", 4, 0)
  deRefs.maxBuyInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    local v = tonumber(self:GetText())
    if v and v >= 0 then
      deState.maxBuyGold = v
      H.RebuildFilteredList()
      H.RefreshTable()
    end
  end)
  local mbUnit = topBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  mbUnit:SetPoint("LEFT", deRefs.maxBuyInput, "RIGHT", 2, 0)
  mbUnit:SetText("g")

  local mlLbl = topBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  mlLbl:SetPoint("LEFT", mbUnit, "RIGHT", 7, 0)
  mlLbl:SetText("Ур>=")

  deRefs.minLvlInput = mkInput(topBar, 26, 22, tostring(deState.minReqLevel))
  deRefs.minLvlInput:SetPoint("LEFT", mlLbl, "RIGHT", 3, 0)
  deRefs.minLvlInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    local v = tonumber(self:GetText())
    if v and v >= 0 then
      deState.minReqLevel = math.floor(v)
    end
  end)

  local nearCb = CreateFrame("CheckButton", nil, topBar, "UICheckButtonTemplate")
  nearCb:SetSize(22, 22)
  nearCb:SetPoint("LEFT", deRefs.minLvlInput, "RIGHT", 6, 0)
  nearCb:SetChecked(deState.showNearMiss)
  local nearLbl = nearCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  nearLbl:SetPoint("LEFT", nearCb, "RIGHT", 1, 0)
  nearLbl:SetText("Близкие")
  nearCb:SetScript("OnClick", function(self)
    deState.showNearMiss = self:GetChecked() and true or false
    H.RebuildFilteredList()
    H.RefreshTable()
  end)
  nearCb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Показывать близкие шмотки (до -20s)", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("Удобно, чтобы видеть живую картину рынка, даже если в плюсе 0.", 0.9, 0.9, 0.9)
    GameTooltip:Show()
  end)
  nearCb:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- Кнопки справа: Сканировать + Авто 20с
  deRefs.scanBtn = mkBtn(topBar, 128, 24, "Сканировать шмот", 0.42, 0.16, 0.56)
  deRefs.scanBtn:SetPoint("TOPRIGHT", topBar, "TOPRIGHT", -4, -2)
  deRefs.scanBtn:SetScript("OnClick", function()
    if deState.scanning then
      H.StopScan(false)
    else
      H.StartGearScan(false)
    end
  end)

  deRefs.autoBtn = mkBtn(topBar, 76, 24, "Авто 20с", 0.16, 0.24, 0.34)
  deRefs.autoBtn:SetPoint("RIGHT", deRefs.scanBtn, "LEFT", -6, 0)
  deRefs.autoBtn:SetScript("OnClick", function()
    if deState.autoRunning then
      H.StopAuto(false)
    else
      if not (deState.host and deState.host.isAHOpen and deState.host.isAHOpen()) then
        H.SetStatus("Открой аукцион, чтобы включить авто-снайпер распыла!", 1.0, 0.45, 0.45)
        return
      end
      deState.autoRunning = true
      deRefs.autoBtn:SetText("Стоп авто")
      deRefs.autoBtn:SetBackdropColor(0.56, 0.24, 0.08, 1.0)
      H.StartGearScan(true)
      if C_Timer and C_Timer.NewTicker then
        deState.autoTicker = C_Timer.NewTicker(20, function()
          if not deState.autoRunning then return end
          if not deState.scanning and not deState.refreshingMats then
            H.StartGearScan(true)
          end
        end)
      end
    end
  end)
  deRefs.autoBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Авто-снайпер распыла (каждые 20 сек)", 1.0, 0.85, 0.25)
    GameTooltip:AddLine("Тихо проверяет дешёвую зелёнку и синьку и подаёт звук,", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("как только кто-то выставит шмотку дешевле её распыла!", 0.35, 0.95, 0.60)
    GameTooltip:Show()
  end)
  deRefs.autoBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- Ряд 2: полоса живых цен пыли/субстанций/осколков + кнопка «Обновить пыль (23)»
  local matStrip = CreateFrame("Frame", nil, topBar, "BackdropTemplate")
  matStrip:SetPoint("TOPLEFT", topBar, "TOPLEFT", 2, -32)
  matStrip:SetPoint("TOPRIGHT", topBar, "TOPRIGHT", -142, -32)
  matStrip:SetHeight(24)
  matStrip:SetBackdrop(BACKDROP_MAIN)
  matStrip:SetBackdropColor(0.06, 0.08, 0.13, 0.92)
  matStrip:SetBackdropBorderColor(0.18, 0.26, 0.36, 0.8)
  matStrip:EnableMouse(true)

  deRefs.matBarText = matStrip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  deRefs.matBarText:SetPoint("LEFT", matStrip, "LEFT", 8, 0)
  deRefs.matBarText:SetPoint("RIGHT", matStrip, "RIGHT", -8, 0)
  deRefs.matBarText:SetJustifyH("LEFT")
  deRefs.matBarText:SetWordWrap(false)
  if deRefs.matBarText.SetMaxLines then deRefs.matBarText:SetMaxLines(1) end

  matStrip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Текущие цены всех 23 материалов распыла", 0.78, 0.55, 1.0)
    for _, m in ipairs(ENCHANT_MATS) do
      local p, src = H.GetMatPrice(m.id)
      GameTooltip:AddDoubleLine(m.name, H.FormatMoneyPlain(p) .. "  |cff94a3b8(" .. src .. ")|r", 0.9, 0.9, 0.9, 0.4, 0.95, 0.7)
    end
    GameTooltip:Show()
  end)
  matStrip:SetScript("OnLeave", function() GameTooltip:Hide() end)

  deRefs.refreshMatsBtn = mkBtn(topBar, 132, 24, "Обновить пыль (23)", 0.10, 0.32, 0.42)
  deRefs.refreshMatsBtn:SetPoint("TOPRIGHT", topBar, "TOPRIGHT", -4, -32)
  deRefs.refreshMatsBtn:SetScript("OnClick", H.StartRefreshMatPrices)

  -- ==================== ОСНОВНАЯ ОБЛАСТЬ (ЛЕВО: ТАБЛИЦА | ПРАВО: КАРТОЧКА + ПОКУПКА) ====================

  local leftBox = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  leftBox:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -68)
  leftBox:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 8, 28)
  leftBox:SetWidth(600)
  leftBox:SetBackdrop(BACKDROP_MAIN)
  leftBox:SetBackdropColor(0.05, 0.07, 0.11, 0.94)
  leftBox:SetBackdropBorderColor(0.16, 0.24, 0.34, 1.0)

  deRefs.summaryLine = leftBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  deRefs.summaryLine:SetPoint("TOPLEFT", leftBox, "TOPLEFT", 8, -7)
  deRefs.summaryLine:SetPoint("TOPRIGHT", leftBox, "TOPRIGHT", -8, -7)
  deRefs.summaryLine:SetJustifyH("LEFT")

  -- Заголовки колонок
  local colDefs = {
    { key = "name",   title = "Предмет",    x = 28,  w = 194, align = "LEFT" },
    { key = "ilvl",   title = "Тип / iLvl", x = 226, w = 74,  align = "RIGHT" },
    { key = "price",  title = "Цена",       x = 338, w = 72,  align = "RIGHT" },
    { key = "ev",     title = "Распыл EV",  x = 414, w = 72,  align = "RIGHT" },
    { key = "profit", title = "Выгода",     x = 490, w = 78,  align = "RIGHT" },
  }
  local qtyHdr = leftBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  qtyHdr:SetPoint("TOPLEFT", leftBox, "TOPLEFT", 304, -26)
  qtyHdr:SetWidth(30)
  qtyHdr:SetJustifyH("RIGHT")
  qtyHdr:SetText("Шт")

  for _, cd in ipairs(colDefs) do
    local hb = CreateFrame("Button", nil, leftBox)
    hb:SetPoint("TOPLEFT", leftBox, "TOPLEFT", cd.x, -24)
    hb:SetSize(cd.w, 18)
    hb.label = hb:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hb.label:SetAllPoints(hb)
    hb.label:SetJustifyH(cd.align)
    hb:SetScript("OnClick", function()
      if deState.sortKey == cd.key then
        deState.sortDesc = not deState.sortDesc
      else
        deState.sortKey = cd.key
        deState.sortDesc = (cd.key ~= "name" and cd.key ~= "price")
      end
      H.RebuildFilteredList()
      H.RefreshTable()
    end)
    deState.hdrBtns[cd.key] = hb
  end

  local scrollFrame = CreateFrame("ScrollFrame", nil, leftBox, "UIPanelScrollFrameTemplate")
  scrollFrame:SetPoint("TOPLEFT", leftBox, "TOPLEFT", 4, -44)
  scrollFrame:SetPoint("BOTTOMRIGHT", leftBox, "BOTTOMRIGHT", -24, 4)

  local scrollChild = CreateFrame("Frame", nil, scrollFrame)
  scrollChild:SetWidth(570)
  scrollChild:SetHeight(1)
  scrollFrame:SetScrollChild(scrollChild)
  deRefs.scrollChild = scrollChild

  deRefs.emptyHint = leftBox:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  deRefs.emptyHint:SetPoint("CENTER", leftBox, "CENTER", -10, 0)
  deRefs.emptyHint:SetJustifyH("CENTER")

  -- Правая карточка детализации и 1-клик покупки
  local rightBox = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  rightBox:SetPoint("TOPLEFT", leftBox, "TOPRIGHT", 8, 0)
  rightBox:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -8, 28)
  rightBox:SetBackdrop(BACKDROP_MAIN)
  rightBox:SetBackdropColor(0.05, 0.07, 0.11, 0.94)
  rightBox:SetBackdropBorderColor(0.24, 0.18, 0.38, 1.0)

  deRefs.rIcon = rightBox:CreateTexture(nil, "ARTWORK")
  deRefs.rIcon:SetSize(30, 30)
  deRefs.rIcon:SetPoint("TOPLEFT", rightBox, "TOPLEFT", 10, -10)

  deRefs.rTitle = rightBox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  deRefs.rTitle:SetPoint("TOPLEFT", deRefs.rIcon, "TOPRIGHT", 8, -1)
  deRefs.rTitle:SetPoint("TOPRIGHT", rightBox, "TOPRIGHT", -10, -11)
  deRefs.rTitle:SetJustifyH("LEFT")
  deRefs.rTitle:SetWordWrap(false)
  if deRefs.rTitle.SetMaxLines then deRefs.rTitle:SetMaxLines(1) end

  deRefs.rSub = rightBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  deRefs.rSub:SetPoint("TOPLEFT", deRefs.rIcon, "TOPRIGHT", 8, -17)
  deRefs.rSub:SetPoint("TOPRIGHT", rightBox, "TOPRIGHT", -10, -27)
  deRefs.rSub:SetJustifyH("LEFT")
  deRefs.rSub:SetWordWrap(false)
  if deRefs.rSub.SetMaxLines then deRefs.rSub:SetMaxLines(1) end

  local breakBox = CreateFrame("Frame", nil, rightBox, "BackdropTemplate")
  breakBox:SetPoint("TOPLEFT", rightBox, "TOPLEFT", 10, -48)
  breakBox:SetPoint("TOPRIGHT", rightBox, "TOPRIGHT", -10, -48)
  breakBox:SetHeight(148)
  breakBox:SetBackdrop(BACKDROP_MAIN)
  breakBox:SetBackdropColor(0.06, 0.09, 0.14, 0.92)
  breakBox:SetBackdropBorderColor(0.22, 0.28, 0.38, 0.9)

  deRefs.rBreakdown = breakBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  deRefs.rBreakdown:SetPoint("TOPLEFT", breakBox, "TOPLEFT", 8, -8)
  deRefs.rBreakdown:SetPoint("BOTTOMRIGHT", breakBox, "BOTTOMRIGHT", -8, 8)
  deRefs.rBreakdown:SetJustifyH("LEFT")
  deRefs.rBreakdown:SetJustifyV("TOP")
  deRefs.rBreakdown:SetSpacing(3)

  local lotsHdr = rightBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  lotsHdr:SetPoint("TOPLEFT", breakBox, "BOTTOMLEFT", 0, -10)
  lotsHdr:SetText("|cff00e5ffЖивые лоты на аукционе (кликни нужный):|r")

  local reloadLotsBtn = mkBtn(rightBox, 76, 20, "Обновить", 0.14, 0.22, 0.30)
  reloadLotsBtn:SetPoint("TOPRIGHT", breakBox, "BOTTOMRIGHT", 0, -7)
  reloadLotsBtn:SetScript("OnClick", H.QuerySelectedItemAuctions)

  for i = 1, 5 do
    local lb = CreateFrame("Button", nil, rightBox, "BackdropTemplate")
    lb:SetPoint("TOPLEFT", breakBox, "BOTTOMLEFT", 0, -30 - (i - 1) * 24)
    lb:SetPoint("TOPRIGHT", breakBox, "BOTTOMRIGHT", 0, -30 - (i - 1) * 24)
    lb:SetHeight(22)
    lb:SetBackdrop(BACKDROP_MAIN)
    lb.txt = lb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lb.txt:SetPoint("LEFT", 6, 0)
    lb.txt:SetPoint("RIGHT", -6, 0)
    lb.txt:SetJustifyH("LEFT")
    lb:SetScript("OnClick", function()
      if deState.liveAuctions[i] then
        deState.selectedAuctionIdx = i
        H.RefreshRightPanel()
      end
    end)
    lb:Hide()
    deState.lotLabels[i] = lb
  end

  deRefs.actionMsg = rightBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  deRefs.actionMsg:SetPoint("BOTTOMLEFT", rightBox, "BOTTOMLEFT", 10, 44)
  deRefs.actionMsg:SetPoint("BOTTOMRIGHT", rightBox, "BOTTOMRIGHT", -10, 44)
  deRefs.actionMsg:SetJustifyH("LEFT")

  deRefs.openAhBtn = mkBtn(rightBox, 96, 30, "Открыть в AH", 0.14, 0.18, 0.24)
  deRefs.openAhBtn:SetPoint("BOTTOMRIGHT", rightBox, "BOTTOMRIGHT", -10, 8)
  deRefs.openAhBtn:Disable()
  deRefs.openAhBtn:SetScript("OnClick", function()
    local rec = deState.selectedRow
    if not rec or not rec.itemKey or not AuctionHouseFrame then return end
    if AuctionHouseFrame.SelectBrowseResult then
      if deState.host and deState.host.hideMainFrame then deState.host.hideMainFrame() end
      if deState.host and deState.host.restoreBlizzardAH then deState.host.restoreBlizzardAH() end
      pcall(AuctionHouseFrame.SelectBrowseResult, AuctionHouseFrame, { itemKey = rec.itemKey })
    end
  end)

  deRefs.buyBtn = mkBtn(rightBox, 180, 30, "Выбери шмотку слева", 0.18, 0.22, 0.28)
  deRefs.buyBtn:SetPoint("BOTTOMLEFT", rightBox, "BOTTOMLEFT", 10, 8)
  deRefs.buyBtn:SetPoint("BOTTOMRIGHT", deRefs.openAhBtn, "BOTTOMLEFT", -6, 0)
  deRefs.buyBtn:Disable()
  deRefs.buyBtn:SetScript("OnClick", function()
    local lot = deState.liveAuctions[deState.selectedAuctionIdx]
    if not lot or not lot.auctionID or not lot.buyout or lot.buyout <= 0 then return end
    if not (deState.host and deState.host.isAHOpen and deState.host.isAHOpen()) then
      H.SetActionMsg("Аукцион закрыт!", 1.0, 0.4, 0.4)
      return
    end
    -- G4: Дневной стоп-лосс (-3g) блокирует покупки во всех вкладках
    if NS.RiskGuard and NS.RiskGuard.CheckDailyStop then
      local ds = NS.RiskGuard.CheckDailyStop(GapScannerDB)
      if ds and ds.blocked then
        H.SetActionMsg("ДНЕВНОЙ СТОП-ЛОСС: покупки заблокированы до 04:00!", 1.0, 0.30, 0.30)
        return
      end
    end
    local cash = GetMoney and GetMoney() or 0
    if cash < lot.buyout then
      H.SetActionMsg("Не хватает золота на покупку этого лота!", 1.0, 0.4, 0.4)
      return
    end
    if not (C_AuctionHouse and C_AuctionHouse.PlaceBid) then
      H.SetActionMsg("C_AuctionHouse.PlaceBid недоступен.", 1.0, 0.4, 0.4)
      return
    end
    deState.buyingAuctionID = lot.auctionID
    deRefs.buyBtn:Disable()
    local ok, err = pcall(C_AuctionHouse.PlaceBid, lot.auctionID, lot.buyout)
    if ok then
      H.SetActionMsg("Покупаю лот на аукционе...", 0.35, 0.85, 1.0)
      -- Страховочный сброс флага, если лот успели перекупить до нас
      if C_Timer and C_Timer.After then
        C_Timer.After(2.0, function()
          if deState.buyingAuctionID == lot.auctionID then
            deState.buyingAuctionID = nil
            H.QuerySelectedItemAuctions()
          end
        end)
      end
    else
      deState.buyingAuctionID = nil
      H.SetActionMsg("Не удалось купить: " .. tostring(err), 1.0, 0.45, 0.45)
      H.RefreshRightPanel()
    end
  end)

  -- Нижняя строка статуса вкладки
  deRefs.statusText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  deRefs.statusText:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12, 8)
  deRefs.statusText:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 8)
  deRefs.statusText:SetJustifyH("LEFT")

  H.UpdateFilterButtonsVisual()
  H.UpdateMatBarUI()
  H.RefreshTable()
  H.RefreshRightPanel()
  H.SetStatus("Вкладка «Распыл»: жми «Сканировать шмот» или включи «Авто 20с» — поймаем дешёвую зелёнку/синьку!", 0.78, 0.55, 1.0)
end

function DE.Refresh()
  H.UpdateMatBarUI()
  H.RebuildFilteredList()
  H.RefreshTable()
  H.RefreshRightPanel()
end

function DE.OnAHClosed()
  deState.refreshingMats = false
  deState.waitingItemSearch = false
  deState.buyingAuctionID = nil
  H.StopScan(true)
  H.StopAuto(true)
  if deRefs.refreshMatsBtn then
    deRefs.refreshMatsBtn:SetText("Обновить пыль (23)")
    deRefs.refreshMatsBtn:Enable()
  end
end
