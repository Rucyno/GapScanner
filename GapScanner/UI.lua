local ADDON_NAME, NS = ...

local UI = {}
NS.UI = UI
local H = {} -- таблица внутренних хелперов (защита от лимита 60 upvalues Lua 5.1 и forward-вызовов)

-- Безопасные обёртки для WoW API (совместимость Forever / Classic / Retail)
local GetItemCountSafe = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetItemIconSafe = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
local GetItemInfoInstantSafe = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local GetContainerNumSlotsSafe = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local GetContainerItemIDSafe = (C_Container and C_Container.GetContainerItemID) or function(bag, slot)
  local _, _, _, _, _, _, _, _, _, id = GetContainerItemInfo(bag, slot)
  return id
end

local BACKDROP_MAIN = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

local DEFAULT_DB = {
  minProfitSilver = 2,
  minProfitPct = 10,  -- Запас по марже % от цены продажи после 5% комиссии (дефолт 10%)
  maxBudgetGold = 5,
  maxBuyQty = 25,
  minWallQty = 5,     -- Мин. стена для обычных товаров (< 1g)
  minWallQtyRich = 3, -- Мин. стена для дорогих товаров (>= 1g)
  autoLimit = true,   -- Сбалансированный авто-лимит под спрос (~11% от 8ч оборота + анти-перезакуп)
  skipCheap = true,   -- Пропускать нежизнеспособную мелочь для ускорения скана
  onlyHot = true,     -- Фильтр «Только ходовые» (spd >= 250 и выкуп >= 40%, все ящики)
  noHighs = true,     -- Защита «Без хаёв»: умный порог (>+30% по базе 3+ дней/TSM, >+65% если данных мало)
  -- Параметры режима и статистики (старые GapScannerDB загружаются без сброса!)
  freezeLimitGold = 30,
  dailyStopLossGold = 3,
  scalpIntervalSec = 0,      -- Мин. пауза между товарами в «Скальпинге» (0..5с, 0 = макс. скорость по троттлингу)
  watchlistMax = 25,
  sellDurationAuto = true,   -- Авто-срок: vendor=0 (1c) -> 24ч; остальные -> 8ч (кнопки 2ч/8ч/24ч всегда ручные)
  showAdvanced = false,
  skipBuyConfirmCrates = false,
  safeCategories = { crates = true, ore = true, consumables = true, herbs = true, food_buffs = true },
  stopList = {},
  stopUnbannedAt = {},
  lotPostTimes = {},         -- [auctionID] = ts выставления (для колонки «Возраст»)
  unloadBuyDay = nil,
  unloadBuyCopper = 0,
  dailyStopBypassDay = nil,
  autoOpen = true,    -- Автоматически открывать окно GapScanner при открытии аукциона
  uiScale = 1.15,     -- Масштаб всего окна (иконок, шрифтов, кнопок): 0.80 .. 1.50
  winWidth = 1040,    -- Ширина рабочей области окна (тянется правым нижним уголком)
  winHeight = 666,    -- Высота рабочей области окна
  colWidths = nil,    -- Ручные / автоподстроенные ширины столбцов (как в Excel)
  sellDuration = 2,   -- 1 = 2ч, 2 = 8ч, 3 = 24ч (точные сроки WoW Forever!)
  sniperInterval = 0, -- Мин. пауза между товарами в «Скальпинге» (0..5 сек, 0 = макс. скорость)
  autoAddBoughtToSniper = false, -- не засорять «Скальпинг» случайными разовыми покупками
  autoFeedScalpFromScan = true,  -- после полного скана собирать лучшие дырки в «Скальпинг»
  watchlist = {},     -- [itemID] = { name, addedAt, buys, cat, source } — список «Скальпинг»
  priceHistory = {},  -- [itemID][dayKey] = { min, p50, n } — локальная история цен (30д + сжатие)
  buyHistory = {},    -- [itemID] = { avgUnit = copper, lastUnit = copper, qty = n, ts = time() }
  vendorBought = {},  -- [itemID] = true — предметы, купленные у NPC-вендоров (не лезут в «Сумку»)
  ledger = {},        -- Журнал сделок (buy/sell/post/dep_loss)
  categories = {
    crates = true,
    enchant = false,
    ore = true,
    herbs = true,
    cloth_leather = false,
    consumables = true,
    food_buffs = true,
    parts_other = false,
  },
}

local state = {
  db = nil,
  scannedData = {},    -- [itemID] = { item = ..., levels = ... } (вкладка «Скупка»)
  bagScannedData = {}, -- [itemID] = { item = ..., levels = ... } (вкладка «Продажа» — не затирает «Скупку»!)
  deals = {},          -- отфильтрованные и отсортированные сделки / строки
  viewMode = "gaps",   -- "gaps" | "bag" | "active" | "demand" | "stats" | "profs"
  sortKey = "smart",   -- "smart" | "name" | "demand" | "qty" | "from" | "wall" | "cost" | "profit" | "total"
  sortDesc = true,
  statsDays = "today", -- "today" = сегодня с 06:00, 1 = 24ч, 7 = 7д, 0 = всё время
  statsSortKey = "demand",
  statsSortDesc = true,
  statsExpanded = { flips = true, farmed = true },
  statsData = nil,
  selectedStatRow = nil,
  ownedLots = {},
  activeExpanded = { selling = true, sold = true },
  activeSortKey = "demand",
  activeSortDesc = true,
  selectedOwnedLot = nil,
  selectedItemID = nil,
  pendingPurchase = nil,
  autoPausedForBuy = false,
  pendingPost = false,
  pendingPostInfo = nil,
  pendingPostConfirm = nil,    -- если PostCommodity вернул true (требует ConfirmPostCommodity)
  postAllSkippedIds = {},      -- проблемные itemID, на которых сервер вернул ошибку в текущей сессии скана рюкзака
  userTouchedDuration = false, -- A4: ставится true, если игрок сам переключил 2ч/8ч/24ч в эту сессию
  sniperRunning = false,       -- B2: активен ли режим «Снайпер» по вотчлисту
  sniperIdx = 0,
  sniperBusy = false,
  sniperBusySince = 0,
  sniperLastDone = 0,
  sniperLapStart = 0,
  sniperLastLapSec = nil,
  sniperLapDeals = {},
  sniperLapRejects = {},
  sniperTicker = nil,
  sniperFlashTicker = nil,
  isAHOpen = false,
  demandSyncTime = nil,
  demandSyncSource = "встроенная база",
  demandSyncCount = 0,
}

local mainFrame = nil
local toggleBtn = nil
local rowPool = {}
local levelLabels = {}
local catCheckboxes = {}
local profitPresetBtns = {}
local colHeaderBtns = {}
local colSplitters = {}
local sideTabBtns = {}
local lastColLayout = nil
local refs = {}
local SwitchPage = nil

-- Автообновление данных спроса (шт/день, % выкупа, рыночная цена) напрямую из живого TSM_API, если TSM включён!
function H.RefreshLiveDemandData()
  if not (TSM_API and TSM_API.GetCustomPriceValue) then
    state.demandSyncTime = date("%H:%M")
    state.demandSyncSource = "встроенная база Forever-EU"
    state.demandSyncCount = 0
    return 0
  end
  local updated = 0
  local seen = {}
  for _, cat in ipairs(NS.Catalog.Categories) do
    for _, it in ipairs(cat.items) do
      if it.id and not seen[it.id] then
        seen[it.id] = true
        local iStr = "i:" .. tostring(it.id)
        local ok1, spdRaw = pcall(TSM_API.GetCustomPriceValue, "DBRegionSoldPerDay * 1000", iStr)
        local ok2, rateRaw = pcall(TSM_API.GetCustomPriceValue, "DBRegionSaleRate * 1000", iStr)
        local ok3, mktRaw = pcall(TSM_API.GetCustomPriceValue, "DBMarket", iStr)
        local ok4, lotsRaw = pcall(TSM_API.GetCustomPriceValue, "DBNumAuctions", iStr)
        local changed = false
        if ok1 and type(spdRaw) == "number" and spdRaw > 0 then
          it.spd = math.floor(spdRaw / 1000 + 0.5)
          changed = true
        end
        if ok2 and type(rateRaw) == "number" and rateRaw > 0 then
          it.rate = math.min(100, math.floor(rateRaw / 10 + 0.5))
          changed = true
        end
        if ok3 and type(mktRaw) == "number" and mktRaw > 0 then
          it.ref = math.floor(mktRaw + 0.5)
        end
        if ok4 and type(lotsRaw) == "number" and lotsRaw >= 0 then
          it.lots = math.floor(lotsRaw + 0.5)
        end
        if changed then updated = updated + 1 end
      end
    end
  end
  state.demandSyncTime = date("%H:%M")
  state.demandSyncSource = (updated > 0) and "живой TSM (Forever-EU)" or "встроенная база Forever-EU"
  state.demandSyncCount = updated
  if refs.demandSyncText then
    refs.demandSyncText:SetText(string.format(
      "|cff94a3b8Источник: %s • обновлено в %s|r",
      state.demandSyncSource, state.demandSyncTime
    ))
  end
  return updated
end

function H.FormatCompactSpd(spd)
  if not spd or spd <= 0 then return "—" end
  if spd >= 10000 then
    return string.format("%dk", math.floor(spd / 1000 + 0.5))
  elseif spd >= 1000 then
    return string.format("%.1fk", spd / 1000)
  else
    return tostring(spd)
  end
end

function H.IsHotItem(it)
  if not it then return false end
  -- Все 30 ящиков (деп 1c) — всегда в основном широком скане!
  if it.cat == "crates" then return true end
  local spd = it.spd or 0
  local rate = it.rate or 0
  if spd > 0 then
    return spd >= 250 and rate >= 40
  end
  return (it.lots or 0) >= 80
end

function H.FormatDemandCell(it)
  if not it then return "—" end
  local spd = it.spd or 0
  local rate = it.rate or 0
  if spd > 0 then
    local txt = H.FormatCompactSpd(spd)
    if spd >= 1000 and rate >= 55 then
      return "|cff34d399" .. txt .. "|r"
    elseif spd >= 250 and rate >= 40 then
      return "|cff38bdf8" .. txt .. "|r"
    elseif spd >= 80 and rate >= 25 then
      return "|cfffbbf24" .. txt .. "|r"
    else
      return "|cffff7849" .. txt .. "|r"
    end
  end
  local lots = it.lots or 0
  if lots >= 80 then return "|cff34d399выс|r" end
  if lots >= 30 then return "|cfffbbf24сред|r" end
  return "|cff94a3b8—|r"
end

-- Инициализация SavedVariables
function H.EnsureDB()
  GapScannerDB = GapScannerDB or {}
  for k, v in pairs(DEFAULT_DB) do
    if GapScannerDB[k] == nil then
      if type(v) == "table" then
        GapScannerDB[k] = {}
        for ck, cv in pairs(v) do
          GapScannerDB[k][ck] = cv
        end
      else
        GapScannerDB[k] = v
      end
    end
  end
  GapScannerDB.categories = GapScannerDB.categories or {}
  for ck, cv in pairs(DEFAULT_DB.categories) do
    if GapScannerDB.categories[ck] == nil then
      GapScannerDB.categories[ck] = cv
    end
  end
  GapScannerDB.buyHistory = GapScannerDB.buyHistory or {}
  GapScannerDB.vendorBought = GapScannerDB.vendorBought or {}
  GapScannerDB.ledger = GapScannerDB.ledger or {}
  GapScannerDB.watchlist = GapScannerDB.watchlist or {}
  GapScannerDB.priceHistory = GapScannerDB.priceHistory or {}
  if GapScannerDB.noHighs == nil then GapScannerDB.noHighs = true end
  if GapScannerDB.autoFeedScalpFromScan == nil then GapScannerDB.autoFeedScalpFromScan = true end
  if GapScannerDB.freezeLimitGold == nil then GapScannerDB.freezeLimitGold = 30 end
  if GapScannerDB.dailyStopLossGold == nil then GapScannerDB.dailyStopLossGold = 3 end
  if GapScannerDB.scalpIntervalSec == nil then GapScannerDB.scalpIntervalSec = 0 end
  if not GapScannerDB.scalpFastLapMigrated then
    GapScannerDB.scalpFastLapMigrated = true
    if (tonumber(GapScannerDB.scalpIntervalSec) or 0) >= 5 then
      GapScannerDB.scalpIntervalSec = 0
      GapScannerDB.sniperInterval = 0
    end
  end
  if GapScannerDB.watchlistMax == nil then GapScannerDB.watchlistMax = 25 end
  if GapScannerDB.sellDurationAuto == nil then GapScannerDB.sellDurationAuto = true end
  if GapScannerDB.showAdvanced == nil then GapScannerDB.showAdvanced = false end
  if GapScannerDB.skipBuyConfirmCrates == nil then GapScannerDB.skipBuyConfirmCrates = false end
  GapScannerDB.safeCategories = GapScannerDB.safeCategories or { crates = true, ore = true, consumables = true, herbs = true }
  GapScannerDB.stopList = GapScannerDB.stopList or {}
  GapScannerDB.stopUnbannedAt = GapScannerDB.stopUnbannedAt or {}
  GapScannerDB.lotPostTimes = GapScannerDB.lotPostTimes or {}

  -- Одноразовая миграция v0.4 «Дисциплина и тишина» (старый ledger/buyHistory НЕ сбрасывается!)
  if not GapScannerDB.v04DisciplineApplied then
    GapScannerDB.v04DisciplineApplied = true
    GapScannerDB.calmScalpV2Applied = true
    GapScannerDB.calmPresetV03Applied = true
    GapScannerDB.minProfitSilver = 3
    GapScannerDB.maxBudgetGold = 5
    GapScannerDB.maxBuyQty = 25
    GapScannerDB.skipCheap = true
    GapScannerDB.onlyHot = true
    GapScannerDB.autoLimit = true
    GapScannerDB.noHighs = true
    GapScannerDB.freezeLimitGold = 30
    GapScannerDB.dailyStopLossGold = 3
    GapScannerDB.scalpIntervalSec = 15
    GapScannerDB.sniperInterval = 15
    GapScannerDB.watchlistMax = 25
    GapScannerDB.sellDuration = 2
    GapScannerDB.sellDurationAuto = true
    GapScannerDB.autoAddBoughtToSniper = false
    GapScannerDB.autoFeedScalpFromScan = true
    GapScannerDB.safeCategories = { crates = true, ore = true, consumables = true, herbs = true }
    for ck in pairs(DEFAULT_DB.categories) do
      GapScannerDB.categories[ck] = GapScannerDB.safeCategories[ck] and true or false
    end
    if NS.Sniper and NS.Sniper.ApplyGoldenPreset then
      NS.Sniper.ApplyGoldenPreset(GapScannerDB)
    end
  end

  state.db = GapScannerDB
end

-- Базовый список популярных вендорских расходников для кача (вода, еда, свечи, реагенты NPC),
-- чтобы они не мешались в «Сумке» даже без TSM и до первой покупки у торговца
local KNOWN_VENDOR_ITEMS = {
  [159]=true, [1179]=true, [1205]=true, [1708]=true, [1645]=true, [8766]=true, -- Вода (ключевая, молоко, дынный, сладкий нектар, сок луноягоды, кристальная)
  [117]=true, [2287]=true, [3770]=true, [3771]=true, [4599]=true, [8952]=true, -- Мясо вендора
  [4540]=true, [4541]=true, [4542]=true, [4544]=true, [4601]=true, [8950]=true, -- Хлеб вендора
  [4536]=true, [4537]=true, [4538]=true, [4539]=true, [4602]=true, [8953]=true, -- Фрукты вендора
  [2070]=true, [414]=true, [422]=true, [1707]=true, [3927]=true, [8932]=true,  -- Сыр вендора
  [4604]=true, [4605]=true, [4606]=true, [4607]=true, [4608]=true, [8948]=true,-- Грибы вендора
  [17020]=true, [17021]=true, [17026]=true, [17028]=true, [17029]=true, [17030]=true, -- Свечи/реагенты классов
  [17031]=true, [17032]=true, [17033]=true, [17034]=true, [17035]=true, [17036]=true, [17037]=true, [17038]=true,
  [5565]=true, [16583]=true, [21177]=true, [22147]=true, [4470]=true, [3371]=true, [3372]=true, [8925]=true,
  [2320]=true, [2321]=true, [4291]=true, [8343]=true, [14341]=true, [2324]=true, [2325]=true, [4340]=true,
  [4341]=true, [4342]=true, [6260]=true, [6261]=true, [2604]=true, [2605]=true, [2678]=true, [2692]=true, [3713]=true,
  [17056]=true, [17057]=true, [17058]=true,
  -- Костры, дрова, кремень и трут, наживки/поплавки/ползуны для рыбалки, инструменты профессий и вендор-флюсы
  [4471]=true, -- Кремень и трут (костёр!)
  [6529]=true, [6530]=true, [6532]=true, [6533]=true, [6811]=true, [34861]=true, -- Блестящая безделушка, Ночной ползун, Яркая блесна, Аттрактор
  [6256]=true, [6365]=true, [6366]=true, [6367]=true, [12225]=true, -- Удочки
  [2901]=true, [5956]=true, [7005]=true, [6218]=true, [6219]=true, [6339]=true, [11130]=true, [11145]=true, [16207]=true, [9149]=true, -- Инструменты проф
  [2880]=true, [3466]=true, [18567]=true, [4399]=true, [4400]=true, [10647]=true, [10648]=true, -- Плавни/флюсы/деревяшки вендора
}

function H.IsVendorPurchasedItem(itemID, itemName)
  if not itemID then return false end
  H.EnsureDB()
  if state.db.vendorBought[itemID] then return true end
  if KNOWN_VENDOR_ITEMS[itemID] then return true end
  -- Если стоит TSM, он точно знает цену покупки у вендора (VendorBuy)
  if TSM_API and TSM_API.GetCustomPriceValue then
    local ok, vbuy = pcall(TSM_API.GetCustomPriceValue, "VendorBuy", "i:" .. tostring(itemID))
    if ok and type(vbuy) == "number" and vbuy > 0 then
      return true
    end
  end
  -- Вода/еда, костры, дрова, кремень и трут, рыболовные наживки/ползуны/поплавки и инструменты
  if itemName then
    local nl = H.NormalizeItemName(itemName)
    if nl:find("сок луноягод", 1, true) or nl:find("сладкий нектар", 1, true) or nl:find("колодец маны", 1, true)
      or nl:find("ароматная свеча", 1, true) or nl:find("похлебк", 1, true) or nl:find("ключевая вода", 1, true)
      or nl:find("кристальная вода", 1, true) or nl:find("дынный сок", 1, true) or nl:find("ледяное молоко", 1, true)
      or nl:find("костер", 1, true) or nl:find("дрова", 1, true) or nl:find("кремень и трут", 1, true)
      or nl:find("ползун", 1, true) or nl:find("блесна", 1, true) or nl:find("безделушк", 1, true)
      or nl:find("поплав", 1, true) or nl:find("аттрактор", 1, true) or nl:find("удочк", 1, true)
      or nl:find("наживк", 1, true) or nl:find("приманк", 1, true)
      or nl:find("кузнечный молот", 1, true) or nl:find("горняцкая кирка", 1, true) or nl:find("нож для снятия шкур", 1, true)
      or nl:find("слабый плавень", 1, true) or nl:find("сильный плавень", 1, true) or nl:find("пряности", 1, true)
    then
      return true
    end
  end
  return false
end

local nameToIdCache = nil
local normNameToIdCache = nil
local idToNameCache = nil
local idToItemCache = nil

-- A10: Нормализация имени предмета (trim, нижний регистр, ё->е, схлопывание пробелов)
function H.NormalizeItemName(s)
  if not s then return "" end
  local out = tostring(s):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
  out = out:gsub("Ё", "е"):gsub("ё", "е")
  return string.lower(out)
end

function H.EnsureCatalogMaps()
  if nameToIdCache then return end
  nameToIdCache = {}
  normNameToIdCache = {}
  idToNameCache = {}
  idToItemCache = {}
  if NS.Catalog and NS.Catalog.Categories then
    for _, cat in ipairs(NS.Catalog.Categories) do
      for _, it in ipairs(cat.items) do
        nameToIdCache[it.name] = it.id
        normNameToIdCache[H.NormalizeItemName(it.name)] = it.id
        idToNameCache[it.id] = it.name
        idToItemCache[it.id] = it
      end
    end
  end
  if NS.Catalog and NS.Catalog.Aliases then
    for alias, iid in pairs(NS.Catalog.Aliases) do
      normNameToIdCache[H.NormalizeItemName(alias)] = iid
    end
  end
end

-- A10: Устойчивое сопоставление имени из почты с itemID каталога (точное -> нормализованное/алиас -> вхождение >=8 символов)
function H.ResolveItemIDByName(itemName)
  if not itemName or itemName == "" then return 0 end
  H.EnsureCatalogMaps()
  if nameToIdCache[itemName] then return nameToIdCache[itemName] end
  local norm = H.NormalizeItemName(itemName)
  if normNameToIdCache[norm] then return normNameToIdCache[norm] end
  if string.len(norm) >= 8 then
    for kNorm, iid in pairs(normNameToIdCache) do
      if string.len(kNorm) >= 8 and (kNorm:find(norm, 1, true) or norm:find(kNorm, 1, true)) then
        return iid
      end
    end
  end
  return 0
end

-- Проверка плоского депозита 1 медь (30 «Перехваченных ящиков» + запечатанные задания + vendor==0)
local FLAT_1C_IDS = {
  [248206]=true, [262887]=true, [262888]=true, [262889]=true, [262890]=true,
}
function H.IsFlatOneCopperItem(itemID)
  if not itemID or itemID <= 0 then return false end
  if (itemID >= 248682 and itemID <= 248699) or (itemID >= 248702 and itemID <= 248713) or FLAT_1C_IDS[itemID] then
    return true
  end
  H.EnsureCatalogMaps()
  local it = idToItemCache and idToItemCache[itemID]
  if it and it.cat == "crates" then return true end
  if GetItemInfo then
    local _, _, _, _, _, _, _, _, _, _, sellPrice = GetItemInfo(itemID)
    if sellPrice ~= nil and sellPrice == 0 then
      return true
    end
  end
  return false
end

-- B3: Локальная история цен (min, p50, n по первым 8 уровням, 30д + сжатие старше 30д в недельные)
function H.RecordPriceHistory(itemID, levels)
  if not itemID or itemID <= 0 or not levels or #levels == 0 then return end
  H.EnsureDB()
  if NS.Trends and NS.Trends.RecordSample then
    NS.Trends.RecordSample(itemID, levels)
  end
  local ph = state.db.priceHistory
  local itemHist = ph[itemID]
  if not itemHist then
    itemHist = {}
    ph[itemID] = itemHist
  end

  local nLevels = math.min(#levels, 8)
  local minP = levels[1].price or 0
  if minP <= 0 then return end
  local totalQ = 0
  for i = 1, nLevels do
    totalQ = totalQ + (levels[i].qty or 1)
  end
  local p50 = minP
  local half = totalQ * 0.50
  local acc = 0
  for i = 1, nLevels do
    acc = acc + (levels[i].qty or 1)
    if acc >= half then
      p50 = levels[i].price or minP
      break
    end
  end

  local now = time()
  local dayKey = date("%Y-%m-%d", now)
  local rec = itemHist[dayKey]
  if not rec then
    itemHist[dayKey] = { min = minP, p50 = p50, n = 1, ts = now }
  else
    local oldN = rec.n or 1
    local newN = oldN + 1
    rec.min = math.min(rec.min or minP, minP)
    rec.p50 = math.floor(((rec.p50 or p50) * oldN + p50) / newN + 0.5)
    rec.n = newN
    rec.ts = now
  end

  -- Сжимаем дневные записи старше 30 дней в недельные средние (WYYYY-WW)
  local cutoff30 = now - 30 * 86400
  local toRemove = nil
  for k, v in pairs(itemHist) do
    if type(k) == "string" and not k:match("^W") and type(v) == "table" and (v.ts or 0) > 0 and v.ts < cutoff30 then
      local wKey = "W" .. date("%Y-%W", v.ts)
      local wr = itemHist[wKey]
      if not wr then
        itemHist[wKey] = { min = v.min or v.p50, p50 = v.p50 or v.min, n = v.n or 1, ts = v.ts }
      else
        local wn = wr.n or 1
        local vn = v.n or 1
        wr.min = math.min(wr.min or v.min, v.min or wr.min)
        wr.p50 = math.floor(((wr.p50 or 0) * wn + (v.p50 or 0) * vn) / math.max(1, wn + vn) + 0.5)
        wr.n = wn + vn
      end
      toRemove = toRemove or {}
      table.insert(toRemove, k)
    end
  end
  if toRemove then
    for _, k in ipairs(toRemove) do itemHist[k] = nil end
  end
end

-- B3: Эффективный ref (если TSM выключен и встроенная база старше 7 дней — fallback на локальную priceHistory)
function H.GetEffectiveRefPrice(item)
  if not item then return 0 end
  local baseRef = item.ref or 0
  local builtAt = (NS.Catalog and NS.Catalog.BuiltAt) or 0
  local isStale = (state.demandSyncCount == 0) and (builtAt > 0) and ((time() - builtAt) > 7 * 86400)
  if (isStale or baseRef <= 0) and state.db and state.db.priceHistory and item.id then
    local hist = state.db.priceHistory[item.id]
    if hist then
      local bestTs, bestP50 = 0, 0
      for _, rec in pairs(hist) do
        if type(rec) == "table" and (rec.p50 or 0) > 0 and (rec.ts or 0) >= bestTs then
          bestTs = rec.ts or 0
          bestP50 = rec.p50
        end
      end
      if bestP50 > 0 then return bestP50 end
    end
  end
  return baseRef
end

function H.AppendLedgerEntry(entry)
  H.EnsureDB()
  local ledger = state.db.ledger
  table.insert(ledger, entry)
  -- Ограничиваем размер журнала последними 5000 записями, чтобы SavedVariables оставался быстрым
  if #ledger > 5000 then
    table.remove(ledger, 1)
  end
end

-- Запись факта покупки для точного расчёта профита при выставлении и для ВЕЧЕР.bat
function H.RecordPurchase(itemID, qty, totalCopper)
  if not itemID or not qty or qty <= 0 or not totalCopper or totalCopper <= 0 then return end
  H.EnsureDB()
  H.EnsureCatalogMaps()
  local unit = math.ceil(totalCopper / qty)
  local prev = state.db.buyHistory[itemID]
  local now = time()
  -- Проверяем, остались ли ещё нераспроданные штуки из прошлой партии (в сумке или активные лоты на АН)
  local ownedNow = (GetItemCountSafe and GetItemCountSafe(itemID, false)) or 0
  for _, lot in ipairs(state.ownedAuctions or {}) do
    if lot and lot.status == 0 and lot.id == itemID then
      ownedNow = ownedNow + (lot.qty or 0)
    end
  end
  -- Усредняем только если прошлая запись свежая (< 48ч) И у игрока реально остались штуки от прошлой партии!
  if prev and prev.ts and (now - prev.ts) < 172800 and prev.qty and prev.qty > 0 and ownedNow > 0 then
    local carryQty = math.min(prev.qty, ownedNow)
    local totalQ = carryQty + qty
    local avg = math.ceil(((prev.avgUnit * carryQty) + totalCopper) / totalQ)
    state.db.buyHistory[itemID] = { avgUnit = avg, lastUnit = unit, qty = totalQ, ts = now }
  else
    state.db.buyHistory[itemID] = { avgUnit = unit, lastUnit = unit, qty = qty, ts = now }
  end

  local nm = (idToNameCache and idToNameCache[itemID])
    or ((C_Item and C_Item.GetItemNameByID) and C_Item.GetItemNameByID(itemID))
    or (GetItemInfo and GetItemInfo(itemID))
    or ""
  H.AppendLedgerEntry({
    t = "buy",
    id = itemID,
    qty = qty,
    price = unit,
    total = totalCopper,
    ts = now,
    name = nm,
  })
end

-- Запись продаж с аукциона при заборе золота с почты (работает даже без TSM!)
-- A3: счётчик писем в текущей сессии лута предотвращает схлопывание двух одинаковых продаж в 1 сек,
-- а флаг inAutoLoot защищает от дубля между AutoLootMailItem и внутренним TakeInboxMoney.
local lastMailRecordSig = nil
local lastMailRecordTime = 0
local mailLootSeq = 0
local inAutoLootMail = false

function H.RecordMailAuctionSale(mailIndex, fromAutoLoot)
  if not mailIndex or not GetInboxInvoiceInfo or not GetInboxHeaderInfo then return end
  if inAutoLootMail and not fromAutoLoot then return end
  local invoiceType, itemName, _, bid, buyout, deposit, consignment, _, _, _, count = GetInboxInvoiceInfo(mailIndex)
  if invoiceType ~= "seller" then return end
  local _, _, _, _, money = GetInboxHeaderInfo(mailIndex)
  if not money or money <= 0 then return end

  local qty = (count and count > 0) and count or 1
  local dep = (deposit and deposit > 0) and deposit or 0
  local fee = (consignment and consignment > 0) and consignment or 0
  -- Точная чистая выручка на руки после 5% комиссии = money - возвращённый депозит
  local netTotal = math.max(0, money - dep)
  if netTotal <= 0 then
    netTotal = money
  end
  local grossTotal = netTotal + fee

  local now = time()
  mailLootSeq = mailLootSeq + 1
  local sig = string.format("%s:%d:%d:%d", tostring(itemName or ""), qty, money, mailLootSeq)
  if sig == lastMailRecordSig and (now - lastMailRecordTime) <= 3 then
    return
  end
  lastMailRecordSig = sig
  lastMailRecordTime = now

  local itemID = H.ResolveItemIDByName(itemName)
  local netUnit = math.floor(netTotal / qty + 0.5)
  H.AppendLedgerEntry({
    t = "sell",
    id = itemID,
    qty = qty,
    price = netUnit,
    gross = grossTotal,
    fee = fee,
    dep = dep,
    total = netTotal,
    ts = now,
    name = itemName or "",
  })

  -- A11: декрементируем buyHistory.qty при сопоставимой продаже (не ниже 0), чтобы средняя цена не «плыла»
  if itemID and itemID > 0 and state.db and state.db.buyHistory and state.db.buyHistory[itemID] then
    local bh = state.db.buyHistory[itemID]
    if bh.qty and bh.qty > 0 then
      bh.qty = math.max(0, bh.qty - qty)
    end
  end
end

-- Безопасный расчёт серверного депозита Blizzard (работает по чистому itemID, даже без предмета в сумке)
function H.CalcDepositSafe(itemID, duration, qty)
  if not itemID or not qty or qty <= 0 then return 0 end
  if C_AuctionHouse and C_AuctionHouse.CalculateCommodityDeposit then
    local ok, dep = pcall(C_AuctionHouse.CalculateCommodityDeposit, itemID, duration, qty)
    if ok and type(dep) == "number" then
      return dep
    end
  end
  return 0
end

-- A1: Точный расчёт сгорающего депозита (для ящиков/заданий и dep==1 всегда 1c; иначе серверный CalcDepositSafe)
function H.EstimateLostDeposit(itemID, qty)
  local q = (qty and qty > 0) and qty or 1
  if H.IsFlatOneCopperItem(itemID) then
    return 1
  end
  local foundRec = nil
  if state.db and state.db.ledger and itemID and itemID > 0 then
    local now = time()
    for i = #state.db.ledger, 1, -1 do
      local rec = state.db.ledger[i]
      if rec and rec.t == "post" and rec.id == itemID and (now - (rec.ts or 0)) <= 172800 then
        foundRec = rec
        break
      end
    end
  end
  if foundRec then
    local pQty = tonumber(foundRec.qty) or 0
    local pDep = tonumber(foundRec.dep) or 0
    if pDep == 1 then
      return 1
    end
    local dur = tonumber(foundRec.dur) or (state.db and state.db.sellDuration) or 2
    local srvDep = H.CalcDepositSafe(itemID, dur, q)
    if srvDep and srvDep > 0 then
      return srvDep
    end
    if pQty > 0 and pDep > 0 then
      if pQty == q then return pDep end
      return math.max(1, math.floor(pDep * (q / pQty) + 0.5))
    end
  end
  local dur = (state.db and state.db.sellDuration) or 2
  return H.CalcDepositSafe(itemID, dur, q)
end

-- Кэш активных и проданных собственных аукционов (для вкладки «Мои лоты» и учёта депозитов при отмене)
local ownedAuctionsCache = {}
local ownedMoreRetries = 0
local ownedQueryPending = false

-- Безопасный запрос всех своих лотов с автоповтором при троттлинге сервера (чтобы не терялись после серии выставлений/покупок!)
function H.SafeQueryOwnedAuctions(retryCount)
  if not (state.isAHOpen and C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions) then return end
  local tries = retryCount or 0
  if C_AuctionHouse.IsThrottledMessageSystemReady then
    local okR, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    if okR and ready == false and tries < 5 then
      if not ownedQueryPending and C_Timer and C_Timer.After then
        ownedQueryPending = true
        C_Timer.After(0.65, function()
          ownedQueryPending = false
          H.SafeQueryOwnedAuctions(tries + 1)
        end)
      end
      return
    end
  end
  ownedMoreRetries = 0
  local sorts = {}
  if Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Status then
    sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Status, reverseSort = false } }
  end
  local ok = pcall(C_AuctionHouse.QueryOwnedAuctions, sorts)
  if not ok then
    pcall(C_AuctionHouse.QueryOwnedAuctions, {})
  end
end

function H.RefreshOwnedAuctionsCache()
  if not C_AuctionHouse then return end
  local rawList = nil
  if C_AuctionHouse.GetOwnedAuctions then
    local okA, arr = pcall(C_AuctionHouse.GetOwnedAuctions)
    if okA and type(arr) == "table" then
      rawList = arr
    end
  end
  if not rawList then
    if not (C_AuctionHouse.GetNumOwnedAuctions and C_AuctionHouse.GetOwnedAuctionInfo) then return end
    local okN, num = pcall(C_AuctionHouse.GetNumOwnedAuctions)
    if not okN or not num then return end
    rawList = {}
    for i = 1, num do
      local okI, info = pcall(C_AuctionHouse.GetOwnedAuctionInfo, i)
      if okI and info then
        table.insert(rawList, info)
      end
    end
  end
  H.EnsureCatalogMaps()
  wipe(ownedAuctionsCache)
  wipe(state.ownedLots)
  local SOLD_STATUS = (Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold) or 1
  local nowCancelChk = time()
  state.confirmedCanceledIds = state.confirmedCanceledIds or {}
  for caid, cts in pairs(state.confirmedCanceledIds) do
    if (nowCancelChk - (cts or 0)) > 4 then
      state.confirmedCanceledIds[caid] = nil
    end
  end
  for _, info in ipairs(rawList) do
    if info and info.auctionID and info.itemKey and info.itemKey.itemID and not state.confirmedCanceledIds[info.auctionID] then
      local iid = info.itemKey.itemID
      local qty = math.max(1, info.quantity or 1)
      local rawAmt = info.buyoutAmount or info.bidAmount or 0
      local st = (info.status == SOLD_STATUS) and 1 or 0 -- 0 = активен, 1 = продан (ждёт доставку на почту)
      -- ВАЖНО (особенность WoW API): для проданных лотов (status == 1) buyoutAmount — это ОБЩАЯ сумма за всю пачку,
      -- а для активных биржевых лотов (status == 0) — цена за 1 штуку!
      local price, grossTotal
      if st == 1 then
        grossTotal = rawAmt
        price = math.floor(rawAmt / qty + 0.5)
      else
        price = rawAmt
        grossTotal = rawAmt * qty
      end
      local dep = H.EstimateLostDeposit(iid, qty)
      local nm = (idToNameCache and idToNameCache[iid])
        or ((C_Item and C_Item.GetItemNameByID) and C_Item.GetItemNameByID(iid))
        or (GetItemInfo and GetItemInfo(iid))
        or ("Предмет #" .. tostring(iid))
      if st == 0 then
        ownedAuctionsCache[info.auctionID] = {
          id = iid,
          qty = qty,
          dep = dep,
        }
      end
      local mailEtaAt, mailEtaApprox = nil, false
      if st == 1 then
        H.EnsureDB()
        state.db.soldMailEta = state.db.soldMailEta or {}
        local nowTs = time()
        local aidKey = info.auctionID and tostring(info.auctionID) or nil
        if info.timeLeftSeconds and info.timeLeftSeconds > 0 and info.timeLeftSeconds <= 3700 then
          mailEtaAt = nowTs + info.timeLeftSeconds
          mailEtaApprox = false
          if aidKey then
            state.db.soldMailEta[aidKey] = { eta = mailEtaAt, approx = false, seen = nowTs }
          end
        elseif aidKey and state.db.soldMailEta[aidKey] and state.db.soldMailEta[aidKey].eta then
          mailEtaAt = state.db.soldMailEta[aidKey].eta
          mailEtaApprox = state.db.soldMailEta[aidKey].approx and true or false
        else
          mailEtaAt = nowTs + 3600
          mailEtaApprox = true
          if aidKey then
            state.db.soldMailEta[aidKey] = { eta = mailEtaAt, approx = true, seen = nowTs }
          end
        end
      end
      local expiresAt = nil
      if st == 0 and info.timeLeftSeconds and info.timeLeftSeconds > 0 then
        expiresAt = time() + info.timeLeftSeconds
      end
      table.insert(state.ownedLots, {
        auctionID = info.auctionID,
        id = iid,
        name = nm,
        qty = qty,
        price = price,
        grossTotal = grossTotal,
        status = st,
        rawStatus = info.status,
        dep = dep,
        timeLeftSeconds = info.timeLeftSeconds,
        timeLeft = info.timeLeft,
        expiresAt = expiresAt,
        mailEtaAt = mailEtaAt,
        mailEtaApprox = mailEtaApprox,
      })
    end
  end
  -- Чистим устаревшие таймеры проданных лотов (> 2 часов)
  if state.db and state.db.soldMailEta then
    local cutoff = time() - 7200
    for k, rec in pairs(state.db.soldMailEta) do
      if type(rec) ~= "table" or (rec.seen or 0) < cutoff then
        state.db.soldMailEta[k] = nil
      end
    end
  end
end

-- Запись сгоревшего депозита при заборе ИСТЁКШЕГО (непроданного) лота с почты
local lastExpiredSig = nil
local lastExpiredTime = 0
function H.RecordExpiredAuctionMail(mailIndex, itemIndex, fromAutoLoot)
  if not mailIndex or not GetInboxHeaderInfo then return end
  if inAutoLootMail and not fromAutoLoot then return end
  if GetInboxInvoiceInfo then
    local invType = GetInboxInvoiceInfo(mailIndex)
    if invType == "seller" or invType == "buyer" then return end
  end
  local _, _, sender, subject, money, _, _, hasItem = GetInboxHeaderInfo(mailIndex)
  if (money and money > 0) or not hasItem or hasItem <= 0 then return end
  local subjLow = string.lower(tostring(subject or ""))
  local isExpired = subjLow:find("истек", 1, true)
    or subjLow:find("expired", 1, true)
    or subjLow:find("не продан", 1, true)
    or subjLow:find("срок действия аукциона", 1, true)
  if not isExpired then return end

  local attachIdx = itemIndex or 1
  local itemName, itemID, _, count
  if GetInboxItem then
    itemName, itemID, _, count = GetInboxItem(mailIndex, attachIdx)
  end
  if (not itemID or itemID == 0) and itemName then
    itemID = H.ResolveItemIDByName(itemName)
  end
  local qty = (count and count > 0) and count or 1
  local now = time()
  mailLootSeq = mailLootSeq + 1
  local sig = string.format("%s:%d:%d:%d", tostring(itemName or itemID or ""), qty, attachIdx, mailLootSeq)
  if sig == lastExpiredSig and (now - lastExpiredTime) <= 3 then
    return
  end
  lastExpiredSig = sig
  lastExpiredTime = now

  local lostDep = H.EstimateLostDeposit(itemID, qty)
  if lostDep and lostDep > 0 then
    H.AppendLedgerEntry({
      t = "dep_loss",
      reason = "expired",
      id = itemID or 0,
      qty = qty,
      dep = lostDep,
      ts = now,
      name = itemName or "",
    })
  end
end

-- Отслеживание покупок, выставлений и отмен, сделанных даже вне GapScanner (например, в стандартном AH или TSM!)
local externalBuy = nil

if hooksecurefunc then
  if TakeInboxMoney then
    hooksecurefunc("TakeInboxMoney", function(mailIndex)
      H.RecordMailAuctionSale(mailIndex, false)
    end)
  end
  if TakeInboxItem then
    hooksecurefunc("TakeInboxItem", function(mailIndex, itemIndex)
      H.RecordExpiredAuctionMail(mailIndex, itemIndex, false)
    end)
  end
  if AutoLootMailItem then
    hooksecurefunc("AutoLootMailItem", function(mailIndex)
      inAutoLootMail = true
      H.RecordMailAuctionSale(mailIndex, true)
      H.RecordExpiredAuctionMail(mailIndex, 1, true)
      inAutoLootMail = false
    end)
  end
  if C_AuctionHouse and C_AuctionHouse.PostCommodity then
    hooksecurefunc(C_AuctionHouse, "PostCommodity", function(itemLocation, duration, qty, unitPrice)
      if state.pendingPost then return end -- выставления из GapScanner пишутся по AUCTION_HOUSE_AUCTION_CREATED
      if not itemLocation or not qty or qty <= 0 then return end
      local okId, itemID = pcall(C_Item and C_Item.GetItemID or function() return nil end, itemLocation)
      if okId and itemID and itemID > 0 then
        local dur = duration or 2
        local depEst = H.CalcDepositSafe(itemID, dur, qty)
        H.EnsureCatalogMaps()
        local nm = (idToNameCache and idToNameCache[itemID])
          or ((C_Item and C_Item.GetItemNameByID) and C_Item.GetItemNameByID(itemID))
          or ""
        H.AppendLedgerEntry({
          t = "post",
          id = itemID,
          qty = qty,
          price = unitPrice or 0,
          dep = depEst,
          dur = dur,
          ts = time(),
          name = nm,
        })
      end
    end)
  end
  if C_AuctionHouse and C_AuctionHouse.CancelAuction then
    hooksecurefunc(C_AuctionHouse, "CancelAuction", function(auctionID)
      local info = auctionID and ownedAuctionsCache[auctionID]
      if info and info.dep and info.dep > 0 then
        H.EnsureCatalogMaps()
        local nm = (idToNameCache and idToNameCache[info.id])
          or ((C_Item and C_Item.GetItemNameByID) and C_Item.GetItemNameByID(info.id))
          or ""
        H.AppendLedgerEntry({
          t = "dep_loss",
          reason = "cancel",
          id = info.id or 0,
          qty = info.qty or 1,
          dep = info.dep,
          ts = time(),
          name = nm,
        })
        ownedAuctionsCache[auctionID] = nil
      end
    end)
  end
  if C_AuctionHouse and C_AuctionHouse.StartCommoditiesPurchase then
    hooksecurefunc(C_AuctionHouse, "StartCommoditiesPurchase", function(itemID, qty)
      if not state.pendingPurchase and itemID and qty and qty > 0 then
        externalBuy = { itemID = itemID, qty = qty, confirmedTotal = nil }
      end
    end)
  end
  if C_AuctionHouse and C_AuctionHouse.CancelCommoditiesPurchase then
    hooksecurefunc(C_AuctionHouse, "CancelCommoditiesPurchase", function()
      if not state.pendingPurchase then
        externalBuy = nil
      end
    end)
  end
  -- Запоминаем любые покупки у NPC-вендоров, чтобы они никогда не лезли в список «Сумка»!
  if BuyMerchantItem then
    hooksecurefunc("BuyMerchantItem", function(index)
      if not index or not GetMerchantItemID then return end
      local ok, itemID = pcall(GetMerchantItemID, index)
      if ok and itemID and itemID > 0 then
        H.EnsureDB()
        state.db.vendorBought[itemID] = true
      end
    end)
  end
end

-- Получение цены покупки товара: сначала своя свежая история GapScanner, затем TSM avgBuy
-- Справедливая рыночная цена товара: возвращает (fair, src, isReliable)
-- isReliable = true только если есть многодневная база 24/7 (3+ дней и 6+ снимков), TSM DBMarket или 5+ записей истории.
-- При малом числе данных (например, 1-2 ночных снимка или разовая цена каталога) isReliable = false,
-- чтобы фильтр «Без хаёв» не вырезал нормальные дневные сделки из-за ночного минимума.
function H.GetFairMarketPrice(itemID, itemMeta)
  if not itemID or itemID <= 0 then return nil, nil, false end
  local mt = NS.MarketTrends and NS.MarketTrends.items and NS.MarketTrends.items[itemID]
  if mt and (mt.dc or 0) >= 3 and (mt.s or 0) >= 6 and (mt.ap or 0) > 0 then
    return mt.ap, "база 24/7", true
  end
  if TSM_API and TSM_API.GetCustomPriceValue then
    local ok, val = pcall(TSM_API.GetCustomPriceValue, "DBMarket", "i:" .. tostring(itemID))
    if ok and type(val) == "number" and val > 0 then
      return math.floor(val + 0.5), "TSM", true
    end
  end
  if H.GetPriceHistoryMedian then
    local med, cnt = H.GetPriceHistoryMedian(itemID)
    if med and med > 0 and (cnt or 0) >= 5 then
      return med, "история", true
    end
  end
  if mt and (mt.ap or 0) > 0 then
    return mt.ap, "база 24/7 (мало дней)", false
  end
  if H.GetPriceHistoryMedian then
    local med, cnt = H.GetPriceHistoryMedian(itemID)
    if med and med > 0 and (cnt or 0) >= 2 then
      return med, "история (мало)", false
    end
  end
  local ref = itemMeta and itemMeta.ref or 0
  if ref > 0 then
    return ref, "каталог", false
  end
  return nil, nil, false
end

-- Оценка риска «покупки на хаях»: возвращает (fair, src, overPct, isHigh, isLow, isWarm, isReliable)
-- Надёжная база (3+ дня / TSM / 5+ сканов): скрываем только пики > +30%, а +15%..+30% помечаем жёлтым [+X%].
-- Мало данных (1-2 ночных снимка / каталог): скрываем только явные аномалии > +65%, а +30%..+65% помечаем жёлтым.
function H.EvalHighsRisk(itemID, itemMeta, avgBuyUnit)
  if not avgBuyUnit or avgBuyUnit <= 0 then return nil, nil, 0, false, false, false, false end
  local fair, src, isReliable = H.GetFairMarketPrice(itemID, itemMeta)
  if not fair or fair <= 0 then return nil, nil, 0, false, false, false, false end
  local overPct = ((avgBuyUnit - fair) / fair) * 100.0
  local hideThresh = isReliable and 30.0 or 65.0
  local warmThresh = isReliable and 15.0 or 30.0
  local lowThresh = isReliable and -10.0 or -15.0
  local isHigh = (overPct > hideThresh)
  local isWarm = (not isHigh) and (overPct > warmThresh)
  local isLow = (overPct <= lowThresh)
  return fair, src, overPct, isHigh, isLow, isWarm, isReliable
end

function H.GetKnownBuyPrice(itemID)
  if not itemID then return nil, nil end
  H.EnsureDB()
  local rec = state.db.buyHistory[itemID]
  if rec and rec.avgUnit and rec.avgUnit > 0 and rec.ts and (time() - rec.ts) < (7 * 86400) then
    return rec.avgUnit, "покупка в GapScanner"
  end
  if TSM_API and TSM_API.GetCustomPriceValue then
    local itemStr = "i:" .. tostring(itemID)
    local ok1, val1 = pcall(TSM_API.GetCustomPriceValue, "avgBuy", itemStr)
    if ok1 and type(val1) == "number" and val1 > 0 then
      return math.floor(val1 + 0.5), "история TSM (avgBuy)"
    end
    local ok2, val2 = pcall(TSM_API.GetCustomPriceValue, "SmartAvgBuy", itemStr)
    if ok2 and type(val2) == "number" and val2 > 0 then
      return math.floor(val2 + 0.5), "история TSM (SmartAvgBuy)"
    end
  end
  return nil, nil
end

local DURATION_LABELS = { [1] = "2ч", [2] = "8ч", [3] = "24ч" }

-- Показывает подробный тултип расчёта прибыли/убытка с учётом цены покупки, 5% комиссии и депозита на выбранный срок
-- Сколько штук выставлять из сумки (читает поле «Шт» и мягко ограничивает 1..bagCount)
function H.GetSelectedSellQty(itemID)
  local id = itemID or state.selectedItemID
  local bagQty = (id and GetItemCountSafe and GetItemCountSafe(id, false)) or 0
  if bagQty <= 0 then return 0, 0 end
  local raw = refs.sellQtyInput and tonumber(refs.sellQtyInput:GetText())
  if raw and raw >= 1 then
    return math.min(bagQty, math.floor(raw)), bagQty
  end
  return bagQty, bagQty
end

function H.ShowSellProfitTooltip(ownerFrame, previewDuration)
  local itemID = state.selectedItemID
  if not itemID then return end

  local selQty, qty = H.GetSelectedSellQty(itemID)
  local calcQty = selQty > 0 and selQty or 1
  local rawPrice = (refs.sellPriceInput and refs.sellPriceInput:GetText() or ""):gsub(",", "."):gsub("%s+", "")
  local silverVal = tonumber(rawPrice)
  local sellUnit = (silverVal and silverVal > 0) and math.floor(silverVal * 100 + 0.5) or 0
  local dur = previewDuration or (state.db and state.db.sellDuration) or 2
  local durText = DURATION_LABELS[dur] or "24ч"

  GameTooltip:SetOwner(ownerFrame, "ANCHOR_LEFT")
  GameTooltip:ClearLines()
  GameTooltip:AddLine(string.format("Расчёт выставления (%d шт • %s)", calcQty, durText), 0.0, 0.9, 1.0)

  if qty <= 0 then
    GameTooltip:AddLine("В сумке сейчас 0 шт — расчёт показан для 1 шт.", 0.75, 0.75, 0.75)
  end

  if sellUnit <= 0 then
    GameTooltip:AddLine("Введи цену продажи в поле «Цена (s)».", 1.0, 0.5, 0.5)
    GameTooltip:Show()
    return
  end

  local grossTotal = sellUnit * calcQty
  local feeTotal = math.floor(grossTotal * 0.05)
  local netTotal = grossTotal - feeTotal
  local netUnit = math.floor(netTotal / calcQty)

  local depSelected = H.CalcDepositSafe(itemID, dur, calcQty)
  local dep12 = H.CalcDepositSafe(itemID, 1, calcQty)
  local dep24 = H.CalcDepositSafe(itemID, 2, calcQty)
  local dep48 = H.CalcDepositSafe(itemID, 3, calcQty)

  local buyUnit, buySource = H.GetKnownBuyPrice(itemID)

  GameTooltip:AddLine(" ")
  if buyUnit then
    local buyTotal = buyUnit * calcQty
    GameTooltip:AddDoubleLine(
      "Купил ты за:",
      NS.FormatMoney(buyUnit) .. " /шт  (" .. NS.FormatMoneyPlain(buyTotal) .. ")",
      0.85, 0.85, 0.85, 1, 1, 1
    )
    GameTooltip:AddLine("  (" .. buySource .. ")", 0.55, 0.65, 0.75)
  else
    GameTooltip:AddDoubleLine("Купил ты за:", "|cff94a3b8нет данных (дроп / не записано)|r", 0.85, 0.85, 0.85, 1, 1, 1)
  end

  GameTooltip:AddDoubleLine(
    "Выставляешь по:",
    NS.FormatMoney(sellUnit) .. " /шт  (" .. NS.FormatMoneyPlain(grossTotal) .. ")",
    0.85, 0.85, 0.85, 1, 1, 1
  )
  GameTooltip:AddDoubleLine(
    "Комиссия аука (5%):",
    "|cffff9966-" .. NS.FormatMoneyPlain(feeTotal) .. "|r",
    0.85, 0.85, 0.85, 1, 1, 1
  )
  GameTooltip:AddDoubleLine(
    "На руки при продаже:",
    NS.FormatMoney(netUnit) .. " /шт  (" .. NS.FormatMoneyPlain(netTotal) .. ")",
    0.85, 0.85, 0.85, 1, 1, 1
  )

  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine(
    string.format("Депозит на %s:", durText),
    "|cffffb347-" .. NS.FormatMoneyPlain(depSelected) .. "|r",
    0.75, 0.88, 1.0, 1, 1, 1
  )
  GameTooltip:AddLine(
    string.format("  Сравнение: 2ч: %s  |  8ч: %s  |  24ч: %s",
      NS.FormatMoneyPlain(dep12), NS.FormatMoneyPlain(dep24), NS.FormatMoneyPlain(dep48)),
    0.62, 0.72, 0.82
  )

  GameTooltip:AddLine(" ")
  if buyUnit then
    local buyTotal = buyUnit * calcQty
    local profitIfSold = netTotal - buyTotal
    local profitPerUnit = math.floor(profitIfSold / calcQty)
    local profitMinusDep = profitIfSold - depSelected
    local profitMinusDepUnit = math.floor(profitMinusDep / calcQty)

    if profitIfSold >= 0 then
      GameTooltip:AddDoubleLine(
        "Если купят (залог вернётся):",
        string.format("|cff34d399+%s /шт  (+%s)|r", NS.FormatMoneyPlain(profitPerUnit), NS.FormatMoneyPlain(profitIfSold)),
        0.2, 0.95, 0.55, 1, 1, 1
      )
    else
      GameTooltip:AddDoubleLine(
        "Если купят (УБЫТОК):",
        string.format("|cffff5555-%s /шт  (-%s)|r", NS.FormatMoneyPlain(math.abs(profitPerUnit)), NS.FormatMoneyPlain(math.abs(profitIfSold))),
        1.0, 0.35, 0.35, 1, 1, 1
      )
    end

    if profitMinusDep >= 0 then
      GameTooltip:AddDoubleLine(
        string.format("Минус депозит (%s):", durText),
        string.format("|cff34d399+%s /шт  (+%s)|r", NS.FormatMoneyPlain(profitMinusDepUnit), NS.FormatMoneyPlain(profitMinusDep)),
        0.78, 0.92, 0.85, 1, 1, 1
      )
    else
      GameTooltip:AddDoubleLine(
        string.format("Минус депозит (%s):", durText),
        string.format("|cffff5555-%s /шт  (-%s)|r", NS.FormatMoneyPlain(math.abs(profitMinusDepUnit)), NS.FormatMoneyPlain(math.abs(profitMinusDep))),
        1.0, 0.45, 0.45, 1, 1, 1
      )
    end
  else
    local netAfterDep = netTotal - depSelected
    local netAfterDepUnit = math.floor(netAfterDep / calcQty)
    local clr = netAfterDep >= 0 and "|cff34d399" or "|cffff5555"
    GameTooltip:AddDoubleLine(
      string.format("Выручка минус залог (%s):", durText),
      string.format("%s%s /шт  (%s)|r", clr, NS.FormatMoneyPlain(netAfterDepUnit), NS.FormatMoneyPlain(netAfterDep)),
      0.78, 0.92, 0.85, 1, 1, 1
    )
  end

  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("При продаже депозит возвращается; при отмене/истечении — сгорает.", 0.55, 0.62, 0.70, true)
  GameTooltip:Show()
end

-- A5 (REVISED): мягкий структурный фильтр каталога (режет только безнадёжную мелочь: Шёлк/Лён, пропускает ящики/Чешую/задания)
function H.IsViableItem(item, minProfitCopper)
  if not item then return false end
  local ref = H.GetEffectiveRefPrice(item)
  if not ref or ref <= 0 then return true end
  local mp = minProfitCopper or 0
  if mp <= 0 then return true end
  local dep1 = H.IsFlatOneCopperItem(item.id) and 1 or H.CalcDepositSafe(item.id, 2, 1)
  return (0.40 * ref) >= (mp + dep1)
end

function H.GetCurrentConfig()
  local db = state.db
  local minProfit = math.max(0, math.floor((tonumber(db.minProfitSilver) or 2) * 100 + 0.5))
  local minPctRaw = (db.minProfitPct ~= nil) and tonumber(db.minProfitPct) or 10
  local minProfitPct = math.max(0, math.min(95, minPctRaw or 10))
  local maxBudget = math.max(0, math.floor((tonumber(db.maxBudgetGold) or 5) * 10000 + 0.5))
  local maxQty = math.max(0, math.floor(tonumber(db.maxBuyQty) or 25))
  return {
    minProfitCopper = minProfit,
    minProfitPct = minProfitPct,
    maxBudgetCopper = maxBudget,
    maxBuyQty = maxQty,
    autoLimit = (db.autoLimit ~= false),
    minWallQty = math.max(1, math.floor(tonumber(db.minWallQty) or 5)),
    minWallQtyRich = math.max(1, math.floor(tonumber(db.minWallQtyRich) or 3)),
  }
end

function H.GetRiskHost()
  H.EnsureCatalogMaps()
  return {
    isIgnoredBagItem = function(iid)
      local nm = idToNameCache and idToNameCache[iid]
      return H.IsVendorPurchasedItem(iid, nm)
    end,
    getOwnedLots = function()
      return state.ownedAuctions or {}
    end,
    getLiveMinPrice = function(iid)
      local sc = state.scannedData[iid] or state.bagScannedData[iid]
      if sc and sc.levels and sc.levels[1] and (sc.levels[1].price or 0) > 0 then
        return sc.levels[1].price
      end
      local mt = NS.MarketTrends and NS.MarketTrends.items and NS.MarketTrends.items[iid]
      if mt and (mt.lp or 0) > 0 then return mt.lp end
      return 0
    end,
    getRefPrice = function(iid)
      local it = idToItemCache and idToItemCache[iid]
      return it and H.GetEffectiveRefPrice(it) or 0
    end,
    getItemName = function(iid)
      return (idToNameCache and idToNameCache[iid]) or ("#" .. tostring(iid))
    end,
  }
end

-- Обновляет состояние дисциплины v0.4 (G3 Режим разгрузки, G4 Дневной стоп, G5 Стоп-лист, Блок 4 Карточки)
function H.RefreshDisciplineState()
  if not (NS.RiskGuard and state.db) then return nil, nil, nil end
  local host = H.GetRiskHost()
  local fs = NS.RiskGuard.ComputeFIFOState(state.db)
  local frozen = NS.RiskGuard.ComputeFrozenStock(state.db, host, fs)
  NS.RiskGuard.SyncStopList(state.db, fs, frozen)
  local dStop = NS.RiskGuard.CheckDailyStop(state.db, fs.daily)
  state.lastFifoState = fs
  state.lastFrozenInfo = frozen
  state.lastDailyStop = dStop

  -- Никаких блокирующих баннеров: кнопка «Сканировать» всегда активна!
  if refs.scanBtn then refs.scanBtn:Enable() end

  -- Три спокойные информационные карточки во вкладке «Итоги»
  if refs.digestCard1 and refs.digestCard2 and refs.digestCard3 then
    refs.digestCard1:SetBackdropBorderColor(0.18, 0.44, 0.56, 0.95)
    refs.digestCard1.hdr:SetText("|cff38bdf8В ТОВАРАХ СЕЙЧАС (СУМКА + АУК):|r")
    refs.digestCard1.val:SetText(string.format("|cffffd100%s|r", NS.FormatMoneyPlain(frozen.totalCopper)))

    refs.digestCard2:SetBackdropBorderColor(0.75, 0.48, 0.16, 0.9)
    refs.digestCard2.hdr:SetText("|cfffbbf24СОЖЖЕНО ДЕПОЗИТОВ СЕГОДНЯ (с 06:00):|r")
    refs.digestCard2.val:SetText(string.format(
      "|cffff8a65-%s|r  |cff94a3b8(%d отм./истеч.)|r",
      NS.FormatMoneyPlain(fs.daily.burnedDeposits or 0), fs.daily.burnedCount or 0
    ))

    local pnl = fs.daily.realPnl or 0
    local pnlClr = (pnl >= 0) and "|cff34d399" or "|cffff7849"
    refs.digestCard3:SetBackdropBorderColor(0.24, 0.52, 0.72, 0.95)
    refs.digestCard3.hdr:SetText(string.format("|cff38bdf8СДЕЛОК СЕГОДНЯ: %d|r", fs.daily.flipCount or 0))
    refs.digestCard3.val:SetText(string.format(
      "Итог дня: %s%s%s|r",
      pnlClr, (pnl >= 0 and "+" or "-"), NS.FormatMoneyPlain(math.abs(pnl))
    ))
  end

  return fs, frozen, dStop
end

function H.BuildItemAnalyzeConfig(item, baseCfg, forceNoAutoLimit)
  local base = baseCfg or H.GetCurrentConfig()
  local itemID = item and item.id or 0
  local dur = (state.db and state.db.sellDuration) or 2
  local inBag = (itemID > 0 and GetItemCountSafe and GetItemCountSafe(itemID, false)) or 0
  local ownStats = (itemID > 0 and NS.Stats and NS.Stats.OwnSaleStats and state.db and state.db.ledger)
    and NS.Stats.OwnSaleStats(state.db.ledger, itemID, 14)
    or nil
  return {
    minProfitCopper = base.minProfitCopper,
    minProfitPct = forceNoAutoLimit and 0 or (base.minProfitPct ~= nil and base.minProfitPct or 10),
    maxBudgetCopper = base.maxBudgetCopper,
    maxBuyQty = base.maxBuyQty,
    autoLimit = (not forceNoAutoLimit) and base.autoLimit or false,
    minWallQty = base.minWallQty,
    minWallQtyRich = base.minWallQtyRich,
    refPrice = H.GetEffectiveRefPrice(item),
    spd = (item and item.spd) or 0,
    rate = (item and item.rate) or 0,
    cat = (item and item.cat) or nil,
    inBag = inBag,
    ownSaleStats = ownStats,
    ignoreEntryAnchor = true,
    calcDepositFn = function(q) return H.CalcDepositSafe(itemID, dur, q) end,
  }
end

-- Привязываем фолбэк активных лотов для Analyzer.BuildLevelsFromAH (2.1 REVISED)
if NS.Analyzer then
  NS.Analyzer.GetOwnedLotsFn = function()
    return state.ownedLots
  end
end

-- Итог круга «Скальпинга»: число сделок, число отказов и ТОП-2 причины отказов
function H.FormatSniperLapSummary()
  local dealCnt = 0
  for _, v in pairs(state.sniperLapDeals or {}) do
    if v then dealCnt = dealCnt + 1 end
  end
  local rejCnt = 0
  local byReason = {}
  for _, shortTxt in pairs(state.sniperLapRejects or {}) do
    if shortTxt and shortTxt ~= "" then
      rejCnt = rejCnt + 1
      byReason[shortTxt] = (byReason[shortTxt] or 0) + 1
    end
  end
  local sorted = {}
  for k, cnt in pairs(byReason) do
    table.insert(sorted, { k = k, c = cnt })
  end
  table.sort(sorted, function(a, b)
    if a.c ~= b.c then return a.c > b.c end
    return a.k < b.k
  end)
  local topStr = ""
  if #sorted > 0 then
    local parts = {}
    for i = 1, math.min(2, #sorted) do
      table.insert(parts, string.format("%s %d", sorted[i].k, sorted[i].c))
    end
    topStr = " (топ: " .. table.concat(parts, ", ") .. ")"
  end
  return dealCnt, rejCnt, topStr
end

function H.SetStatus(text, r, g, b)
  if refs.statusText then
    refs.statusText:SetText(text or "")
    refs.statusText:SetTextColor(r or 0.78, g or 0.85, b or 0.92)
  end
end

function H.SetActionMsg(text, r, g, b)
  if refs.actionMsg then
    refs.actionMsg:SetText(text or "")
    refs.actionMsg:SetTextColor(r or 0.75, g or 0.85, b or 0.95)
  end
end

function H.UpdateMoneyDisplay()
  if refs.moneyText then
    refs.moneyText:SetText("В сумке: " .. NS.FormatMoney(GetMoney()))
  end
end

function H.ResumeIfAutoPaused()
  if state.autoPausedForBuy then
    state.autoPausedForBuy = false
    if NS.Scanner.IsRunning() and NS.Scanner.IsPaused() then
      NS.Scanner.Resume()
      local idx, tot = NS.Scanner.GetProgress()
      H.SetStatus(string.format("Продолжаю скан (%d / %d) • найдено дырок: %d", idx, tot, #state.deals), 0.3, 0.85, 1.0)
      if refs.pauseBtn then refs.pauseBtn:SetText("Пауза") end
    end
  end
end

-- ФИКС 1: Валидация ручного количества покупки по живым уровням стакана (защита от кейса Оленины!).
-- Кнопку покупки НЕ блокирует: если realMarginPct < 0.12 ИЛИ realAvg > firstPrice * 1.25,
-- показывает жёлтое предупреждение над полем «Кол-во» + кнопку «Вернуть безопасное кол-во».
function H.UpdateManualBuyQtyWarning()
  if not (refs.buyBox and refs.buyQtyInput and refs.buyWarnText and refs.buyRestoreSafeBtn and refs.buyQtyLbl) then
    return nil
  end
  local function HideWarn()
    refs.buyWarnText:Hide()
    refs.buyRestoreSafeBtn:Hide()
    refs.buyBox:SetHeight(60)
    refs.buyBox:SetBackdropBorderColor(0.15, 0.45, 0.35, 0.9)
    refs.buyQtyLbl:ClearAllPoints()
    refs.buyQtyLbl:SetPoint("TOPLEFT", refs.buyBox, "TOPLEFT", 8, -32)
  end

  local itemID = state.selectedItemID
  if (not itemID) or state.viewMode == "bag" or state.viewMode == "stats" or state.viewMode == "active" then
    HideWarn()
    return nil
  end
  local qty = math.floor(tonumber(refs.buyQtyInput:GetText()) or 0)
  local sc = state.scannedData[itemID] or state.bagScannedData[itemID]
  local lvls = sc and sc.levels
  if qty <= 0 or (not lvls) or #lvls == 0 then
    HideWarn()
    return nil
  end

  local firstPrice = lvls[1].price or 0
  if firstPrice <= 0 then
    HideWarn()
    return nil
  end

  local totalCost = 0
  local remQ = qty
  local levelsEaten = 0
  for idx, lv in ipairs(lvls) do
    if remQ <= 0 then break end
    local tk = math.min(remQ, lv.qty or 0)
    if tk > 0 then
      totalCost = totalCost + tk * (lv.price or 0)
      remQ = remQ - tk
      levelsEaten = idx
    end
  end
  if remQ > 0 and lvls[#lvls] then
    totalCost = totalCost + remQ * (lvls[#lvls].price or 0)
  end

  local realAvg = totalCost / qty
  local cfg = H.GetCurrentConfig()
  local deal = (sc and sc.item) and NS.Analyzer.AnalyzeOrderBook(lvls, H.BuildItemAnalyzeConfig(sc.item, cfg, false)) or nil
  local sellPrice = (deal and deal.sellPrice)
    or (lvls[levelsEaten + 1] and lvls[levelsEaten + 1].price)
    or (lvls[#lvls] and lvls[#lvls].price)
    or firstPrice
  local tailQty = (deal and deal.buyQty and deal.buyQty > 0) and deal.buyQty or math.max(1, lvls[1].qty or 1)

  local netSell = sellPrice * 0.95
  local realMarginPct = (netSell > 0) and ((netSell - realAvg) / netSell) or -1
  local cfgPctRaw = (cfg and cfg.minProfitPct ~= nil) and cfg.minProfitPct or 10
  local cfgPctFrac = (cfgPctRaw > 1) and (cfgPctRaw / 100.0) or cfgPctRaw
  local minPct = math.max(0.10, cfgPctFrac)
  local avgSpiked = (realAvg > firstPrice * 1.25)
  local lowMargin = (realMarginPct < minPct)

  if lowMargin or avgSpiked then
    local marginDisplay = math.floor(realMarginPct * 100 + 0.5)
    refs.buyWarnText:SetText(string.format(
      "|cffffd100Внимание: %d шт съедает %d ур., ср. %s вместо %s, маржа %d%%. Реком: %d шт|r",
      qty, levelsEaten, NS.FormatMoneyPlain(math.floor(realAvg + 0.5)), NS.FormatMoneyPlain(firstPrice), marginDisplay, tailQty
    ))
    refs.buyWarnText:Show()
    refs.buyRestoreSafeBtn._safeQty = tailQty
    refs.buyRestoreSafeBtn:SetText(string.format("Вернуть безопасное кол-во (%d)", tailQty))
    refs.buyRestoreSafeBtn:Show()
    refs.buyBox:SetHeight(104)
    refs.buyBox:SetBackdropBorderColor(1.0, 0.78, 0.20, 1.0)
    refs.buyQtyLbl:ClearAllPoints()
    refs.buyQtyLbl:SetPoint("TOPLEFT", refs.buyBox, "TOPLEFT", 8, -76)
    return { risky = true, levelsEaten = levelsEaten, realAvg = realAvg, realMarginPct = realMarginPct, tailQty = tailQty }
  else
    HideWarn()
    return { risky = false, levelsEaten = levelsEaten, realAvg = realAvg, realMarginPct = realMarginPct, tailQty = tailQty }
  end
end

function H.CancelPendingPurchase(silent)
  if state.pendingPurchase then
    state.pendingPurchase = nil
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  end
  if refs.confirmBuyBtn then refs.confirmBuyBtn:Hide() end
  if refs.cancelBuyBtn then refs.cancelBuyBtn:Hide() end
  if refs.startBuyBtn then refs.startBuyBtn:Show() end
  if not silent then
    H.SetActionMsg("Покупка отменена.", 0.8, 0.7, 0.4)
  end
  H.ResumeIfAutoPaused()
  if state.scalpPausedForBuy then
    state.scalpPausedForBuy = false
    if refs.startSniperFn and state.isAHOpen then
      refs.startSniperFn()
    end
  end
end

-- A9 (REVISED): Поиск первого НЕЗАЛОЧЕННОГО слота в сумках с нужным itemID (биржа Forever сама консолидирует все стеки в 1 PostCommodity!)
function H.IsBagSlotLockedSafe(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info and info.isLocked then return true end
    return false
  elseif GetContainerItemInfo then
    local _, _, locked = GetContainerItemInfo(bag, slot)
    return locked and true or false
  end
  return false
end

function H.FindBagItemLocation(itemID)
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    local slots = GetContainerNumSlotsSafe(bag) or 0
    for slot = 1, slots do
      local id = GetContainerItemIDSafe(bag, slot)
      if id == itemID and not H.IsBagSlotLockedSafe(bag, slot) then
        return ItemLocation:CreateFromBagAndSlot(bag, slot)
      end
    end
  end
  return nil
end

local STATS_HEADER_TITLES = {
  name   = "Товар",
  demand = "Время",
  qty    = "Шт",
  from   = "Купил",
  wall   = "Продал",
  cost   = "Выручка",
  profit = "+/- шт",
  total  = "Итог",
}

local DEMAND_HEADER_TITLES = {
  name   = "Товар",
  demand = "Спрос",
  qty    = "Выкуп",
  from   = "От",
  wall   = "Стена",
  cost   = "+Проф/шт",
  profit = "+Итого",
  total  = "Статус",
}

local SNIPER_HEADER_TITLES = {
  name   = "Товар",
  demand = "Спрос",
  qty    = "Шт",
  from   = "От",
  wall   = "Стена",
  cost   = "+Проф/шт",
  profit = "+Итого",
  total  = "Статус",
}

local ACTIVE_HEADER_TITLES = {
  name   = "Товар",
  demand = "Статус",
  qty    = "Шт",
  from   = "Моя цена",
  wall   = "Мин. аук",
  cost   = "Хвост",
  profit = "Возраст",
  total  = "Совет",
}

function H.GetLotAgeHours(lot)
  if not lot or lot.status ~= 0 then return 0 end
  if NS.RiskGuard and NS.RiskGuard.GetLotAgeHours then
    return NS.RiskGuard.GetLotAgeHours(lot, state.db)
  end
  local rem = tonumber(lot.timeLeftSeconds)
  if rem and rem > 0 then
    if rem <= 7200 then return math.max(0, (7200 - rem) / 3600.0) end
    if rem <= 28800 then return math.max(0, (28800 - rem) / 3600.0) end
    return math.max(0, (86400 - rem) / 3600.0)
  end
  return 0
end

function H.FormatLotAge(lot)
  if not lot or lot.status ~= 0 then return "|cff94a3b8—|r" end
  local h = H.GetLotAgeHours(lot)
  local txt
  if h < 0.08 then
    txt = "<5м"
  elseif h < 10 then
    txt = string.format("%.1fч", h)
  else
    txt = string.format("%dч", math.floor(h + 0.5))
  end
  if h >= 18 then
    return "|cffff8a65" .. txt .. "|r"
  elseif h >= 6 then
    return "|cfffbbf24" .. txt .. "|r"
  else
    return "|cffcbd5e1" .. txt .. "|r"
  end
end

function H.GetHeaderTitleForMode(key, baseTitle)
  if state.viewMode == "stats" and STATS_HEADER_TITLES[key] then
    return STATS_HEADER_TITLES[key]
  elseif state.viewMode == "demand" and DEMAND_HEADER_TITLES[key] then
    return DEMAND_HEADER_TITLES[key]
  elseif state.viewMode == "sniper" and SNIPER_HEADER_TITLES[key] then
    return SNIPER_HEADER_TITLES[key]
  elseif state.viewMode == "active" and ACTIVE_HEADER_TITLES[key] then
    return ACTIVE_HEADER_TITLES[key]
  end
  return baseTitle
end

function H.UpdateHeaderSortVisuals()
  local activeKey, activeDesc
  if state.viewMode == "stats" then
    activeKey = state.statsSortKey or "demand"
    activeDesc = state.statsSortDesc
  elseif state.viewMode == "active" then
    activeKey = state.activeSortKey or "demand"
    activeDesc = state.activeSortDesc
  else
    activeKey = state.sortKey
    activeDesc = state.sortDesc
  end
  for key, info in pairs(colHeaderBtns) do
    local title = H.GetHeaderTitleForMode(key, info.baseTitle)
    if activeKey == key then
      -- Используем ASCII (v)/(^), т.к. стандартный шрифт WoW не поддерживает Unicode-стрелки ▼/▲
      local arrow = activeDesc and " (v)" or " (^)"
      info.btn.label:SetText("|cff00e5ff" .. title .. arrow .. "|r")
    else
      info.btn.label:SetText("|cffffd100" .. title .. "|r")
    end
  end
end

local ACTIVE_CODE_RANK = { BUY_TAIL = 5, REPOST = 4, HOLD = 3, UNKNOWN = 2, FIRST = 1, SOLD = 0 }

function H.SortActiveRows(rows)
  local key = state.activeSortKey or "demand"
  local desc = state.activeSortDesc
  table.sort(rows, function(a, b)
    local va, vb
    if key == "name" then
      va = a.lot.name or ""
      vb = b.lot.name or ""
    elseif key == "demand" then
      va = (a.analysis and a.analysis.levelsAhead or -1) * 10 + (ACTIVE_CODE_RANK[a.analysis and a.analysis.code or "UNKNOWN"] or 0)
      vb = (b.analysis and b.analysis.levelsAhead or -1) * 10 + (ACTIVE_CODE_RANK[b.analysis and b.analysis.code or "UNKNOWN"] or 0)
    elseif key == "qty" then
      va = a.lot.qty or 0
      vb = b.lot.qty or 0
    elseif key == "from" then
      va = a.lot.price or 0
      vb = b.lot.price or 0
    elseif key == "wall" then
      va = (a.analysis and a.analysis.minPrice) or 0
      vb = (b.analysis and b.analysis.minPrice) or 0
    elseif key == "cost" then
      va = (a.lot.status == 1) and ((a.analysis and a.analysis.mailRemSec) or 0) or ((a.analysis and a.analysis.itemsAhead) or 0)
      vb = (b.lot.status == 1) and ((b.analysis and b.analysis.mailRemSec) or 0) or ((b.analysis and b.analysis.itemsAhead) or 0)
    elseif key == "profit" then
      va = (a.lot.status == 0) and H.GetLotAgeHours(a.lot) or -1
      vb = (b.lot.status == 0) and H.GetLotAgeHours(b.lot) or -1
    else -- "total" (совет / приоритет действия)
      va = ACTIVE_CODE_RANK[a.analysis and a.analysis.code or "UNKNOWN"] or 0
      vb = ACTIVE_CODE_RANK[b.analysis and b.analysis.code or "UNKNOWN"] or 0
    end
    if va ~= vb then
      if desc then return va > vb else return va < vb end
    end
    return (a.lot.price or 0) * (a.lot.qty or 1) > (b.lot.price or 0) * (b.lot.qty or 1)
  end)
end

-- Умная сортировка внутри списков «ФЛИПЫ» и «НАФАРМЛЕНО» по любой из 8 колонок (не ломая заголовки разделов!)
function H.SortStatRows(rows)
  local key = state.statsSortKey or "demand"
  local desc = state.statsSortDesc
  table.sort(rows, function(a, b)
    local va, vb
    if key == "name" then
      va = a.name or ""
      vb = b.name or ""
    elseif key == "demand" then
      va = a.ts or 0
      vb = b.ts or 0
    elseif key == "qty" then
      va = a.qty or 0
      vb = b.qty or 0
    elseif key == "from" then
      va = a.buyUnit or 0
      vb = b.buyUnit or 0
    elseif key == "wall" then
      va = a.sellUnit or 0
      vb = b.sellUnit or 0
    elseif key == "cost" then
      va = a.sellTotal or 0
      vb = b.sellTotal or 0
    elseif key == "profit" then
      va = a.isFlip and ((a.sellUnit or 0) - (a.buyUnit or 0)) or (a.sellUnit or 0)
      vb = b.isFlip and ((b.sellUnit or 0) - (b.buyUnit or 0)) or (b.sellUnit or 0)
    else -- "total"
      va = a.pnl or 0
      vb = b.pnl or 0
    end
    if va ~= vb then
      if desc then return va > vb else return va < vb end
    end
    return (a.ts or 0) > (b.ts or 0)
  end)
end

function H.SortDealsTable()
  local key = state.sortKey or "smart"
  local desc = state.sortDesc

  table.sort(state.deals, function(a, b)
    if key == "smart" then
      -- Ходовые товары со спросом на самый верх, внутри — по наибольшему профиту/шт!
      local ha = H.IsHotItem(a.item) and 1 or 0
      local hb = H.IsHotItem(b.item) and 1 or 0
      if ha ~= hb then return ha > hb end
      if a.profitPerUnit ~= b.profitPerUnit then return a.profitPerUnit > b.profitPerUnit end
      local sa = (a.item and a.item.spd) or 0
      local sb = (b.item and b.item.spd) or 0
      if sa ~= sb then return sa > sb end
      return a.item.id < b.item.id
    end

    local va, vb
    if key == "name" then
      va = (a.item and a.item.name) or ""
      vb = (b.item and b.item.name) or ""
    elseif key == "demand" then
      va = (a.item and a.item.spd) or (a.item and a.item.lots) or 0
      vb = (b.item and b.item.spd) or (b.item and b.item.lots) or 0
    elseif key == "qty" then
      va = a.buyQty or 0
      vb = b.buyQty or 0
    elseif key == "from" then
      va = a.firstPrice or 0
      vb = b.firstPrice or 0
    elseif key == "wall" then
      va = a.sellPrice or 0
      vb = b.sellPrice or 0
    elseif key == "cost" then
      va = a.totalCost or 0
      vb = b.totalCost or 0
    elseif key == "age" then
      va = a.stockAgeHours or 0
      vb = b.stockAgeHours or 0
    elseif key == "total" then
      va = a.totalProfit or 0
      vb = b.totalProfit or 0
    else -- "profit"
      va = a.profitPerUnit or 0
      vb = b.profitPerUnit or 0
    end

    if va ~= vb then
      if desc then return va > vb else return va < vb end
    end
    return (a.item and a.item.id or 0) < (b.item and b.item.id or 0)
  end)
end

-- Пересчёт и пересортировка таблицы сделок из уже просканированных данных (МГНОВЕННО)
-- Умный подбор цены продажи для [ФЛИП] в «Продаже»:
-- 1) Перешагивает мелкий перебивший хвост (остаток 1-10 шт), если за ним в стакане есть реальная стена >= безубытка!
-- 2) Если рынок чуть просел, пока забирал с почты (до -15%, или до -22% для 1c ящиков/заданий),
--    держит цену минимум в БЕЗУБЫТОК (0% чистыми после 5% комиссии — тег [В 0]), а не сливает в минус!
function H.PickSmartBagSellPrice(itemID, levels, buyUnit, deal)
  local minP = (levels and levels[1] and levels[1].price) or 0
  local baseP = (deal and deal.sellPrice) or minP
  if not buyUnit or buyUnit <= 0 then
    return baseP, nil
  end
  local breakEven = math.ceil(buyUnit / 0.95)
  -- Если уже в плюсе или в 0 по базовой стене — отлично!
  if baseP >= breakEven then
    return baseP, nil
  end
  -- Ищем в первых 10 уровнях живого стакана реальную стену (>= breakEven и не космос <= breakEven * 1.25)
  local maxReasonable = math.floor(breakEven * 1.25 + 0.5)
  local minWall = (state.db and tonumber(state.db.minWallQty)) or 5
  local wallCandidate = nil
  local firstAboveBE = nil
  local qtyBelow = 0
  for i = 1, math.min(#(levels or {}), 10) do
    local lv = levels[i]
    if lv and (lv.price or 0) > 0 then
      if lv.price < breakEven then
        if not lv.isOwner then
          qtyBelow = qtyBelow + (lv.qty or 0)
        end
      else
        if lv.price <= maxReasonable then
          if not firstAboveBE then firstAboveBE = lv.price end
          local reqW = (lv.price >= 10000) and 3 or minWall
          if (lv.qty or 0) >= reqW and not wallCandidate then
            wallCandidate = lv.price
            break
          end
        else
          break
        end
      end
    end
  end
  -- Если перед стеной лежит небольшой хвост (<= 15 шт) и в стакане есть стена >= безубытка — встаём по стене в плюс!
  if wallCandidate and qtyBelow <= 15 then
    return wallCandidate, "wall"
  end
  if firstAboveBE and qtyBelow <= 8 then
    return firstAboveBE, "wall"
  end
  -- Иначе проверяем, насколько рынок просел от безубытка: если просадка умеренная — держим ровно [В 0]!
  local isFlat = H.IsFlatOneCopperItem(itemID)
  local maxDipPct = isFlat and 0.22 or 0.15
  if minP > 0 and minP >= math.floor(breakEven * (1.0 - maxDipPct)) then
    return breakEven, "breakeven"
  end
  return baseP, nil
end

function H.RebuildDealsAndRefresh()
  local cfg = H.GetCurrentConfig()
  local onlyHot = state.db.onlyHot and true or false
  wipe(state.deals)

  if state.viewMode == "stats" then
    H.EnsureDB()
    local d = state.statsDays
    local customCut = nil
    if d == "today" then
      customCut = (NS.RiskGuard and NS.RiskGuard.GetTradingDayStart) and NS.RiskGuard.GetTradingDayStart() or nil
    elseif type(d) ~= "number" or d <= 0 then
      d = nil
    end
    local model = NS.Stats.Compute(state.db.ledger, d, H.GetKnownBuyPrice, customCut)
    H.SortStatRows(model.flips)
    H.SortStatRows(model.farmed)
    state.statsData = model
    local t = model.totals

    -- Раздел 1: ФЛИПЫ (разворачиваемый, с учётом сгоревших депозитов!)
    local flipPrefix = state.statsExpanded.flips and "[-] " or "[+] "
    local realNet = t.realFlipNetPnl or t.flipNetPnl
    local netClr = realNet >= 0 and "|cff34d399+" or "|cffff5555-"
    local depSuffix = (t.burnedDeposits and t.burnedDeposits > 0)
      and string.format("  |  Деп: |cffff8a65-%s|r", NS.FormatMoneyPlain(t.burnedDeposits))
      or ""
    table.insert(state.deals, {
      isSectionHeader = true,
      sectionKey = "flips",
      sectionTitle = string.format(
        "%sФЛИПЫ (%d)  •  Плюс: |cff34d399+%s|r  |  Зря: |cffff5555-%s|r%s  |  Итог: %s%s|r",
        flipPrefix,
        t.flipCount,
        NS.FormatMoneyPlain(t.flipEarned),
        NS.FormatMoneyPlain(t.flipWasted),
        depSuffix,
        netClr,
        NS.FormatMoneyPlain(math.abs(realNet))
      ),
    })
    if state.statsExpanded.flips then
      for _, r in ipairs(model.flips) do
        table.insert(state.deals, {
          isStatRow = true,
          stat = r,
          item = { id = r.id, name = r.name },
          buyQty = r.qty,
          firstPrice = r.buyUnit,
          sellPrice = r.sellUnit,
          totalCost = r.sellTotal,
          profitPerUnit = r.pnl,
        })
      end
    end

    -- Раздел 2: НАФАРМЛЕНО И ПРОДАНО (разворачиваемый)
    local farmPrefix = state.statsExpanded.farmed and "[-] " or "[+] "
    table.insert(state.deals, {
      isSectionHeader = true,
      sectionKey = "farmed",
      sectionTitle = string.format(
        "%sНАФАРМЛЕНО И ПРОДАНО (%d • %d шт)  •  Выручка: |cff38bdf8+%s|r",
        farmPrefix,
        t.farmCount,
        t.farmQty,
        NS.FormatMoneyPlain(t.farmSoldTotal)
      ),
    })
    if state.statsExpanded.farmed then
      for _, r in ipairs(model.farmed) do
        table.insert(state.deals, {
          isStatRow = true,
          stat = r,
          item = { id = r.id, name = r.name },
          buyQty = r.qty,
          firstPrice = 0,
          sellPrice = r.sellUnit,
          totalCost = r.sellTotal,
          profitPerUnit = r.sellTotal,
        })
      end
    end

    H.UpdateHeaderSortVisuals()
    if H.UpdateActiveBatchCancelButtons then H.UpdateActiveBatchCancelButtons() end
    UI.RefreshDealList()
    UI.RefreshRightPanel()
    return
  end

  if state.viewMode == "active" then
    local selling = {}
    local sold = {}
    local sellingGroups = {}
    local sellingList = {}
    local sellingSum = 0
    local sellingQtyTotal = 0
    local soldSum = 0
    local soldQtyTotal = 0
    local undercutCount = 0
    local dur = (state.db and state.db.sellDuration) or 2
    local soldByItem = {}
    local activeByItem = {}

    -- Сначала собираем сводку по товарам, чтобы у частично проданных лотов сразу видеть и остаток на ауке, и уже проданное!
    for _, lot in ipairs(state.ownedLots) do
      if lot.id then
        if lot.status == 1 then
          local sRec = soldByItem[lot.id]
          if not sRec then sRec = { qty = 0, net = 0 }; soldByItem[lot.id] = sRec end
          sRec.qty = sRec.qty + (lot.qty or 1)
          local g0 = lot.grossTotal or ((lot.price or 0) * (lot.qty or 1))
          sRec.net = sRec.net + (g0 - math.floor(g0 * 0.05))
        else
          local aRec = activeByItem[lot.id]
          if not aRec then aRec = { qty = 0, gross = 0 }; activeByItem[lot.id] = aRec end
          aRec.qty = aRec.qty + (lot.qty or 1)
          aRec.gross = aRec.gross + (lot.price or 0) * (lot.qty or 1)
        end
      end
    end

    -- Группируем активные лоты с одинаковым товаром и ОДИНАКОВОЙ ценой в одну строку (внутри храним все auctionID!)
    for _, lot in ipairs(state.ownedLots) do
      if lot.status == 1 then
        local scanned = state.scannedData[lot.id] or state.bagScannedData[lot.id]
        local levels = scanned and scanned.levels or nil
        local buyUnit = H.GetKnownBuyPrice(lot.id)
        local cDep = lot.dep or H.EstimateLostDeposit(lot.id, lot.qty)
        local rDep = H.CalcDepositSafe(lot.id, dur, lot.qty)
        local an = NS.ActiveDeals and NS.ActiveDeals.AnalyzeLot(lot, levels, buyUnit, cDep, rDep)
        lot.groupKey = "sold:" .. tostring(lot.auctionID or (tostring(lot.id) .. ":" .. tostring(lot.price)))
        local rowObj = {
          isOwnedRow = true,
          lot = lot,
          analysis = an,
          activeSummary = activeByItem[lot.id],
          soldSummary = soldByItem[lot.id],
          item = { id = lot.id, name = lot.name },
          buyQty = lot.qty,
          firstPrice = lot.price,
          sellPrice = (an and an.minPrice) or 0,
          totalCost = (lot.price or 0) * (lot.qty or 1),
          profitPerUnit = 0,
          totalProfit = 0,
          levels = levels or {},
        }
        table.insert(sold, rowObj)
        soldQtyTotal = soldQtyTotal + (lot.qty or 1)
        local g = lot.grossTotal or ((lot.price or 0) * (lot.qty or 1))
        soldSum = soldSum + (g - math.floor(g * 0.05))
      else
        local gk = "sell:" .. tostring(lot.id) .. ":" .. tostring(lot.price or 0)
        local grp = sellingGroups[gk]
        if not grp then
          grp = {
            auctionID = lot.auctionID,
            auctionIDs = { lot.auctionID },
            lotCount = 1,
            groupKey = gk,
            id = lot.id,
            name = lot.name,
            qty = lot.qty or 1,
            price = lot.price or 0,
            status = 0,
            dep = lot.dep or H.EstimateLostDeposit(lot.id, lot.qty),
            timeLeftSeconds = lot.timeLeftSeconds,
            timeLeft = lot.timeLeft,
            expiresAt = lot.expiresAt,
          }
          sellingGroups[gk] = grp
          table.insert(sellingList, grp)
        else
          grp.qty = grp.qty + (lot.qty or 1)
          grp.dep = (grp.dep or 0) + (lot.dep or H.EstimateLostDeposit(lot.id, lot.qty))
          grp.lotCount = grp.lotCount + 1
          table.insert(grp.auctionIDs, lot.auctionID)
          if lot.timeLeftSeconds and ((not grp.timeLeftSeconds) or lot.timeLeftSeconds < grp.timeLeftSeconds) then
            grp.timeLeftSeconds = lot.timeLeftSeconds
          end
          if lot.expiresAt and ((not grp.expiresAt) or lot.expiresAt < grp.expiresAt) then
            grp.expiresAt = lot.expiresAt
          end
        end
      end
    end

    local prevSelKey = state.selectedOwnedLot and state.selectedOwnedLot.groupKey or nil
    for _, grp in ipairs(sellingList) do
      local scanned = state.scannedData[grp.id] or state.bagScannedData[grp.id]
      local levels = scanned and scanned.levels or nil
      local buyUnit = H.GetKnownBuyPrice(grp.id)
      local cDep = grp.dep or H.EstimateLostDeposit(grp.id, grp.qty)
      local rDep = H.CalcDepositSafe(grp.id, dur, grp.qty)
      local b7, b7c = 0, 0
      if NS.Stats and NS.Stats.ItemBurnedDeposits and state.db and state.db.ledger then
        b7, b7c = NS.Stats.ItemBurnedDeposits(state.db.ledger, grp.id, 7)
      end
      local an = NS.ActiveDeals and NS.ActiveDeals.AnalyzeLot(grp, levels, buyUnit, cDep, rDep, b7, b7c)
      local rowObj = {
        isOwnedRow = true,
        lot = grp,
        analysis = an,
        activeSummary = activeByItem[grp.id],
        soldSummary = soldByItem[grp.id],
        item = { id = grp.id, name = grp.name },
        buyQty = grp.qty,
        firstPrice = grp.price,
        sellPrice = (an and an.minPrice) or 0,
        totalCost = (grp.price or 0) * (grp.qty or 1),
        profitPerUnit = 0,
        totalProfit = 0,
        levels = levels or {},
      }
      table.insert(selling, rowObj)
      sellingQtyTotal = sellingQtyTotal + (grp.qty or 1)
      sellingSum = sellingSum + (grp.price or 0) * (grp.qty or 1)
      if an and an.levelsAhead and an.levelsAhead > 0 then
        undercutCount = undercutCount + 1
      end
      if prevSelKey and grp.groupKey == prevSelKey then
        state.selectedOwnedLot = grp
      end
    end
    for _, sr in ipairs(sold) do
      if prevSelKey and sr.lot.groupKey == prevSelKey then
        state.selectedOwnedLot = sr.lot
      end
    end

    H.SortActiveRows(selling)
    H.SortActiveRows(sold)

    local sellingNetSum = sellingSum - math.floor(sellingSum * 0.05)
    local totalFrozenAndMail = sellingNetSum + soldSum
    if refs.activeSummaryBar then
      refs.activeSummaryBar:SetText(string.format(
        "Заморожено на ауке: |cffffd100%s|r (%d поз., %d шт)  •  Идёт на почту: |cff34d399+%s|r (%d шт)  •  Всего в обороте: |cff38bdf8%s|r",
        NS.FormatMoneyPlain(sellingSum), #selling, sellingQtyTotal, NS.FormatMoneyPlain(soldSum), soldQtyTotal, NS.FormatMoneyPlain(totalFrozenAndMail)
      ))
    end

    local sellPref = state.activeExpanded.selling and "[-] " or "[+] "
    table.insert(state.deals, {
      isSectionHeader = true,
      sectionKey = "selling",
      sectionTitle = string.format(
        "%sАКТИВНЫЕ ЛОТЫ НА ПРОДАЖЕ (%d поз. • %d шт)  •  Заморожено: |cffffd100%s|r (на руки: %s)  •  Перебито: |cffff8a65%d|r",
        sellPref, #selling, sellingQtyTotal, NS.FormatMoneyPlain(sellingSum), NS.FormatMoneyPlain(sellingNetSum), undercutCount
      ),
    })
    if state.activeExpanded.selling then
      for _, r in ipairs(selling) do
        table.insert(state.deals, r)
      end
    end

    local soldPref = state.activeExpanded.sold and "[-] " or "[+] "
    table.insert(state.deals, {
      isSectionHeader = true,
      sectionKey = "sold",
      sectionTitle = string.format(
        "%sПРОДАНО — ЖДЁТ ДОСТАВКУ НА ПОЧТУ (%d лот. • %d шт)  •  На руки (после 5%%): |cff34d399+%s|r",
        soldPref, #sold, soldQtyTotal, NS.FormatMoneyPlain(soldSum)
      ),
    })
    if state.activeExpanded.sold then
      for _, r in ipairs(sold) do
        table.insert(state.deals, r)
      end
    end

    H.UpdateHeaderSortVisuals()
    if H.UpdateActiveBatchCancelButtons then H.UpdateActiveBatchCancelButtons() end
    UI.RefreshDealList()
    UI.RefreshRightPanel()
    return
  end

  if state.viewMode == "sniper" then
    H.RefreshDisciplineState()
    -- Вкладка «Скальпинг»: узкий список «Проверенные» с быстрым поиском дырок!
    H.EnsureCatalogMaps()
    local ids = (NS.Sniper and NS.Sniper.GetOrderedIds) and NS.Sniper.GetOrderedIds(state.db) or {}
    local hitsCount = 0
    local isUnload = state.lastFrozenInfo and state.lastFrozenInfo.isUnloadMode
    state.rejectedGaps = state.rejectedGaps or {}
    for _, iid in ipairs(ids) do
      local rec = state.db.watchlist and state.db.watchlist[iid]
      local savedName = (type(rec) == "table" and rec.name and rec.name ~= "") and rec.name or nil
      local baseItem = (idToItemCache and idToItemCache[iid])
      local nm = (baseItem and baseItem.name) or savedName
        or ((C_Item and C_Item.GetItemNameByID) and select(2, pcall(C_Item.GetItemNameByID, iid)))
        or ("Предмет #" .. tostring(iid))
      local it = baseItem or { id = iid, name = nm, cat = "sniper", spd = 0, rate = 0, ref = 0 }
      local scanned = state.scannedData[iid] or state.bagScannedData[iid]
      local lvls = scanned and scanned.levels
      local minP = (lvls and lvls[1] and lvls[1].price) or H.GetEffectiveRefPrice(it) or 0
      local liveDeal, rej = nil, nil
      if lvls and #lvls >= 1 then
        liveDeal, rej = NS.Analyzer.AnalyzeOrderBook(lvls, H.BuildItemAnalyzeConfig(it, cfg, false))
      end
      if rej then
        state.rejectedGaps[iid] = rej
      else
        state.rejectedGaps[iid] = nil
      end
      if liveDeal then hitsCount = hitsCount + 1 end
      local sAvgBuy = (liveDeal and liveDeal.avgBuy) or (lvls and lvls[1] and lvls[1].price) or 0
      local sFair, sFairSrc, sOverPct, sIsHigh, sIsLow, sIsWarm = nil, nil, 0, false, false, false
      if sAvgBuy > 0 then
        sFair, sFairSrc, sOverPct, sIsHigh, sIsLow, sIsWarm = H.EvalHighsRisk(iid, it, sAvgBuy)
      end
      local buysCnt = (type(rec) == "table" and rec.buys) or 0
      table.insert(state.deals, {
        item = it,
        buyQty = (liveDeal and liveDeal.buyQty) or 0,
        firstPrice = (liveDeal and liveDeal.firstPrice) or minP,
        avgBuy = (liveDeal and liveDeal.avgBuy) or nil,
        sellPrice = (liveDeal and liveDeal.sellPrice) or 0,
        totalCost = (liveDeal and liveDeal.profitPerUnit) or 0, -- колонка «+Проф/шт»
        profitPerUnit = (liveDeal and liveDeal.totalProfit) or 0, -- колонка «+Итого»
        totalProfit = (liveDeal and liveDeal.totalProfit) or 0,
        liveDeal = liveDeal,
        fairPrice = sFair,
        fairSrc = sFairSrc,
        overPct = sOverPct,
        isHigh = sIsHigh,
        isLow = sIsLow,
        isWarm = sIsWarm,
        rejectReason = rej and rej.reason or nil,
        rejectShort = rej and rej.short or nil,
        rejectCode = rej and rej.code or nil,
        steps = liveDeal and liveDeal.steps or nil,
        hasLiveLevels = (lvls and #lvls > 0) and true or false,
        isSniperRow = true,
        buysCount = buysCnt,
        levels = lvls or {},
      })
    end
    table.sort(state.deals, function(a, b)
      local ha = a.liveDeal and 1 or 0
      local hb = b.liveDeal and 1 or 0
      if ha ~= hb then return ha > hb end
      if ha == 1 and a.totalCost ~= b.totalCost then return a.totalCost > b.totalCost end
      if (a.buysCount or 0) ~= (b.buysCount or 0) then return (a.buysCount or 0) > (b.buysCount or 0) end
      return (a.item.name or "") < (b.item.name or "")
    end)
    if refs.sniperHdrText then
      refs.sniperHdrText:SetText(string.format(
        "|cffffd100Скальпинг (%d)|r  |cff94a3b8— дырок сейчас: |cff34d399%d|r • ПКМ = убрать|r",
        #ids, hitsCount
      ))
    end
    H.UpdateHeaderSortVisuals()
    if H.UpdateActiveBatchCancelButtons then H.UpdateActiveBatchCancelButtons() end
    UI.RefreshDealList()
    UI.RefreshRightPanel()
    return
  end

  if state.viewMode == "demand" then
    -- Вкладка «Спрос»: рейтинг самых ходовых товаров + живой расчёт стены и профита (если просканирован!)
    local seen = {}
    for _, cat in ipairs(NS.Catalog.Categories) do
      if state.db.categories[cat.key] then
        for _, it in ipairs(cat.items) do
          if not seen[it.id] then
            seen[it.id] = true
            if (not onlyHot) or H.IsHotItem(it) then
              local viable = H.IsViableItem(it, cfg.minProfitCopper)
              local scanned = state.scannedData[it.id]
              local lvls = scanned and scanned.levels
              local minP = (lvls and lvls[1] and lvls[1].price) or H.GetEffectiveRefPrice(it) or 0
              local liveDeal = (viable and lvls and #lvls >= 2)
                and NS.Analyzer.AnalyzeOrderBook(lvls, H.BuildItemAnalyzeConfig(it, cfg, false))
                or nil
              table.insert(state.deals, {
                item = it,
                buyQty = it.rate or 0,
                firstPrice = (liveDeal and liveDeal.firstPrice) or minP,
                sellPrice = (liveDeal and liveDeal.sellPrice) or 0,
                totalCost = (liveDeal and liveDeal.profitPerUnit) or 0, -- колонка «+Проф/шт» в Спросе
                profitPerUnit = (liveDeal and liveDeal.totalProfit) or 0, -- колонка «+Итого» в Спросе
                totalProfit = (liveDeal and liveDeal.totalProfit) or 0,
                liveDeal = liveDeal,
                steps = liveDeal and liveDeal.steps or nil,
                hasLiveLevels = (lvls and #lvls > 0) and true or false,
                isDemandRow = true,
                isViable = viable,
                levels = lvls or {},
              })
            end
          end
        end
      end
    end
  elseif state.viewMode == "profs" or state.viewMode == "crates" or state.viewMode == "alchemy" or state.viewMode == "trends" then
    return
  elseif state.viewMode == "bag" then
    -- Вкладка «Продажа»: единый список рюкзака с понятными метками [ФЛИП] / [ФАРМ] (без вендорского мусора и костров!)
    local onlyFlips = state.db and state.db.bagOnlyFlips and true or false
    for itemID, entry in pairs(state.bagScannedData) do
      local inBag = (GetItemCountSafe and GetItemCountSafe(itemID, false)) or 0
      if inBag > 0 and not H.IsVendorPurchasedItem(itemID, entry.item and entry.item.name) then
        local lv1 = entry.levels and entry.levels[1]
        local minP = lv1 and lv1.price or 0
        local deal = NS.Analyzer.AnalyzeOrderBook(entry.levels, H.BuildItemAnalyzeConfig(entry.item, cfg, true))
        local buyUnit = H.GetKnownBuyPrice(itemID)
        local sellP, bagPriceMode = H.PickSmartBagSellPrice(itemID, entry.levels, buyUnit, deal)
        if (not onlyFlips) or (buyUnit ~= nil) then
          local estProfitUnit = 0
          local estTotalProfit = 0
          if buyUnit and sellP > 0 then
            local g = sellP * inBag
            local netTot = g - math.floor(g * 0.05)
            estTotalProfit = netTot - (buyUnit * inBag)
            estProfitUnit = math.floor(estTotalProfit / inBag)
          elseif sellP > 0 then
            -- A13: Для нафармленного чистая выручка на руки после 5% комиссии = твой реальный профит!
            local g = sellP * inBag
            estTotalProfit = g - math.floor(g * 0.05)
            estProfitUnit = math.floor(estTotalProfit / inBag)
          end
          local _, bestTail = H.BuildBagTailOptions(entry.levels, inBag, buyUnit, deal)
          local fIt = state.lastFrozenInfo and state.lastFrozenInfo.items and state.lastFrozenInfo.items[itemID]
          table.insert(state.deals, {
            item = entry.item,
            buyQty = inBag,
            firstPrice = buyUnit or 0,
            sellPrice = sellP,
            bagPriceMode = bagPriceMode,
            totalCost = (buyUnit or sellP) * inBag,
            profitPerUnit = estProfitUnit,
            totalProfit = estTotalProfit,
            isBagRow = true,
            hasBuyPrice = (buyUnit ~= nil),
            stockAgeHours = fIt and fIt.ageHours or 0,
            bagTailVerdict = bestTail and bestTail.verdict or nil,
            bagTailQty = bestTail and bestTail.qty or 0,
            bagTailCombined = bestTail and bestTail.combined or 0,
            levels = entry.levels or {},
          })
        end
      end
    end
  else
    local noHighs = (state.db.noHighs ~= false)
    local skippedHighs = 0
    state.rejectedGaps = state.rejectedGaps or {}
    wipe(state.rejectedGaps)
    local verifiedOnly = (state.gapsChipMode == "verified")
    for itemID, entry in pairs(state.scannedData) do
      local passCat = verifiedOnly
        and (state.db.watchlist and state.db.watchlist[itemID] and true or false)
        or (state.db.categories[entry.item.cat] and true or false)
      local stopped = (NS.RiskGuard and NS.RiskGuard.IsStopped) and NS.RiskGuard.IsStopped(state.db, itemID) or false
      if passCat and (not stopped) and ((not onlyHot) or H.IsHotItem(entry.item)) then
        local deal, rej = NS.Analyzer.AnalyzeOrderBook(entry.levels, H.BuildItemAnalyzeConfig(entry.item, cfg, false))
        if rej then
          state.rejectedGaps[itemID] = rej
        end
        if deal then
          local avgBuy = (deal.buyQty and deal.buyQty > 0) and math.floor((deal.totalCost or 0) / deal.buyQty + 0.5) or (deal.firstPrice or 0)
          local fair, fSrc, overPct, isHigh, isLow, isWarm, isRel = H.EvalHighsRisk(itemID, entry.item, avgBuy)
          deal.fairPrice = fair
          deal.fairSrc = fSrc
          deal.overPct = overPct
          deal.isHigh = isHigh
          deal.isLow = isLow
          deal.isWarm = isWarm
          deal.fairReliable = isRel
          if noHighs and isHigh then
            skippedHighs = skippedHighs + 1
          else
            deal.item = entry.item
            table.insert(state.deals, deal)
          end
        end
      end
    end
    state.lastSkippedHighs = skippedHighs
    if refs.noHighsLbl then
      if noHighs and skippedHighs > 0 then
        refs.noHighsLbl:SetText(string.format("|cff34d399Без хаёв|r |cff94a3b8(-%d)|r", skippedHighs))
      elseif noHighs then
        refs.noHighsLbl:SetText("|cff34d399Без хаёв|r")
      else
        refs.noHighsLbl:SetText("|cff94a3b8Без хаёв|r")
      end
    end
  end

  H.RefreshDisciplineState()
  if H.UpdateCalmCaption then H.UpdateCalmCaption() end
  H.SortDealsTable()
  H.UpdateHeaderSortVisuals()
  UI.RefreshDealList()
  UI.RefreshRightPanel()
  if refs.updatePostAllBtnFn then refs.updatePostAllBtnFn() end
end

-- Форматирование запаса по марже: >= 10% зелёным («запас 12%»), < 10% жёлтым («запас 6%»)
function H.FormatMarginText(marginPct)
  local pct = math.floor((tonumber(marginPct) or 0) * 100 + 0.5)
  local clr = (pct >= 10) and "|cff34d399" or "|cfffbbf24"
  return string.format("%sзапас %d%%|r", clr, pct), pct
end

function H.FormatMarginCompact(marginPct)
  local pct = math.floor((tonumber(marginPct) or 0) * 100 + 0.5)
  local clr = (pct >= 10) and "|cff34d399" or "|cfffbbf24"
  return string.format("%s(%d%%)|r", clr, pct), pct
end

-- Живая строка текущих настроек скана (справа под «Сканировать»)
function H.UpdateCalmCaption()
  if not (refs.calmCaption and state.db) then return end
  local db = state.db
  local pct = (db.minProfitPct ~= nil) and tonumber(db.minProfitPct) or 10
  local bud = tonumber(db.maxBudgetGold) or 5
  local qty = tonumber(db.maxBuyQty) or 25
  local isCalmCats = db.categories
    and db.categories.crates and db.categories.ore and db.categories.consumables
    and db.categories.herbs and db.categories.food_buffs
    and (not db.categories.enchant) and (not db.categories.cloth_leather) and (not db.categories.parts_other)
  local isCalmPreset = (tonumber(db.minProfitSilver) == 2) and (pct == 10) and (bud == 5) and (qty == 25)
    and (db.autoLimit ~= false) and (db.onlyHot and true or false) and (db.skipCheap and true or false)
    and (db.noHighs ~= false) and isCalmCats and (state.gapsChipMode ~= "verified")
  if isCalmPreset then
    refs.calmCaption:SetText("|cff34d399Широкий скан • запас 10% • бюджет 5g • до 25 шт|r")
  else
    local tag = (state.gapsChipMode == "verified") and "Проверенные" or "Текущий скан"
    local limNote = (db.autoLimit ~= false) and string.format("до %d шт (авто)", qty) or string.format("до %d шт", qty)
    local highNote = (db.noHighs ~= false) and "" or " • |cffff8a65Без хаёв ВЫКЛ|r"
    refs.calmCaption:SetText(string.format(
      "|cff38bdf8%s|r • запас %d%% • бюджет %sg • %s%s",
      tag, math.floor(pct + 0.5), tostring(bud), limNote, highNote
    ))
  end
end

-- Кнопка «Спокойный режим» (возврат к лучшему рабочему режиму 29.11 в один клик, без блокировок!)
function H.ApplyCalmMode()
  H.EnsureDB()
  local db = state.db
  db.minProfitSilver = 2
  db.minProfitPct = 10
  db.maxBudgetGold = 5
  db.maxBuyQty = 25
  db.autoLimit = true
  db.onlyHot = true
  db.skipCheap = true
  db.noHighs = true
  db.sellDurationAuto = true
  db.sellDuration = 2
  db.categories = db.categories or {}
  local calmCats = {
    crates = true,
    ore = true,
    consumables = true,
    herbs = true,
    food_buffs = true,
    enchant = false,
    cloth_leather = false,
    parts_other = false,
  }
  for k, v in pairs(calmCats) do
    db.categories[k] = v
    if catCheckboxes[k] then
      catCheckboxes[k]:SetChecked(v)
    end
  end
  state.gapsChipMode = "custom"
  state.userTouchedDuration = false

  if refs.minProfitInput then refs.minProfitInput:SetText("2") end
  if refs.minMarginPctInput then refs.minMarginPctInput:SetText("10") end
  if refs.maxBudgetInput then refs.maxBudgetInput:SetText("5") end
  if refs.maxQtyInput then refs.maxQtyInput:SetText("25") end
  if refs.autoLimitCb then refs.autoLimitCb:SetChecked(true) end
  if refs.hotCb then refs.hotCb:SetChecked(true) end
  if refs.skipCb then refs.skipCb:SetChecked(true) end
  if refs.noHighsCb then refs.noHighsCb:SetChecked(true) end
  if refs.noHighsLbl then refs.noHighsLbl:SetText("|cff34d399Без хаёв|r") end
  if refs.updateAllCatsBtnFn then refs.updateAllCatsBtnFn() end
  H.UpdatePresetButtonsVisual()
  H.UpdateDurationButtonsVisual()

  if state.viewMode ~= "gaps" and SwitchPage then
    SwitchPage("gaps")
  else
    H.RebuildDealsAndRefresh()
  end
  if H.UpdateCalmCaption then H.UpdateCalmCaption() end
  local qList = H.BuildSelectedItemList()
  H.SetStatus(string.format(
    "Спокойный режим: Широкий скан (%d товаров) • запас 10%% • бюджет 5g • до 25 шт — жми «Сканировать»!",
    #(qList or {})
  ), 0.25, 0.95, 0.55)
end

-- Авто-срок выставления (подсказка, НЕ запрет: 2ч/8ч/24ч всегда можно переключить вручную!)
-- vendor=0 (30 ящиков + запечатанные задания, депозит 1c) -> 24ч (dur=3); остальные -> 8ч (dur=2)
function H.RecommendDuration2or8(itemID, qty, expectedProfit, itemMeta)
  local q = (qty and qty > 0) and qty or 1
  if H.IsFlatOneCopperItem(itemID) then
    if state.db and state.db.sellDurationAuto ~= false then
      return 3, 1, "ящик/задание (1c -> 24ч)"
    end
    return 2, 1, "ящик/задание (1c)"
  end
  if state.db and state.db.sellDurationAuto ~= false then
    local dep8 = H.CalcDepositSafe(itemID, 2, q)
    return 2, dep8, "8ч (авто)"
  end

  local dep8 = H.CalcDepositSafe(itemID, 2, q)
  local dep2 = H.CalcDepositSafe(itemID, 1, q)

  local burnedCnt = 0
  if NS.Stats and NS.Stats.ItemBurnedDeposits and state.db and state.db.ledger then
    local _, c = NS.Stats.ItemBurnedDeposits(state.db.ledger, itemID, 7)
    burnedCnt = c or 0
  end

  local meta = itemMeta or (idToItemCache and idToItemCache[itemID])
  local spd = (meta and meta.spd) or 0
  local rate = (meta and meta.rate) or 0
  local isFastHit = (spd >= 1000 and rate >= 55)

  if expectedProfit and expectedProfit > 0 then
    local ok2 = (dep2 < expectedProfit) and (dep2 * 100 <= expectedProfit * 30)
    local ok8 = (dep8 < expectedProfit) and (dep8 * 100 <= expectedProfit * 10)
    if burnedCnt >= 1 then
      if ok2 then return 1, dep2, "частые перебития" end
      return nil, dep2, "dep_too_high"
    end
    if isFastHit then
      if ok2 then return 1, dep2, "быстрый товар" end
      return nil, dep2, "dep_too_high"
    end
    if ok8 then
      return 2, dep8, "лёгкий залог"
    end
    if ok2 then
      return 1, dep2, "экономия залога"
    end
    return nil, dep2, "dep_too_high"
  end

  -- Если прибыль не передана (ручной просмотр справа): выбираем между 2ч и 8ч
  if burnedCnt >= 1 then return 1, dep2, "частые перебития" end
  if isFastHit then return 1, dep2, "быстрый товар" end
  return 2, dep8, "спокойный"
end

-- Пакетная отмена лотов в «Моих лотах» (1 клик = 1 реально подтверждённая отмена, с уважением к троттлингу WoW!)
-- 4 раздельных очереди (зелёные «Жди продажу» FIRST НЕ трогает ни одна кнопка!):
--   "repost" -> ТОЛЬКО жёлтые «ПЕРЕСТАВИТЬ» (REPOST)
--   "tail"   -> ТОЛЬКО голубые «КУПИ ХВОСТ» (BUY_TAIL)
--   "hold"   -> ТОЛЬКО красные «ЖДИ (в минус)» (HOLD)
--   "all"    -> ВСЕ перебитые вместе (REPOST + BUY_TAIL + HOLD)
function H.BuildActiveCancelQueues()
  local queues = { repost = {}, tail = {}, hold = {}, all = {} }
  local nowT = time()
  state.confirmedCanceledIds = state.confirmedCanceledIds or {}
  for aid, ts in pairs(state.confirmedCanceledIds) do
    if (nowT - (ts or 0)) > 4 then
      state.confirmedCanceledIds[aid] = nil
    end
  end
  if state.viewMode ~= "active" then
    return queues
  end
  for _, row in ipairs(state.deals or {}) do
    if row and row.isOwnedRow and row.lot and row.lot.status == 0 and row.analysis then
      local an = row.analysis
      local bucket = nil
      if an.code == "REPOST" then
        bucket = "repost"
      elseif an.code == "BUY_TAIL" then
        bucket = "tail"
      elseif an.code == "HOLD" then
        bucket = "hold"
      end
      if bucket then
        local ids = row.lot.auctionIDs
        local listIds = (ids and #ids > 0) and ids or (row.lot.auctionID and { row.lot.auctionID } or {})
        for _, aid in ipairs(listIds) do
          if aid and not state.confirmedCanceledIds[aid] then
            local rec = { auctionID = aid, name = row.lot.name or "?", price = row.lot.price or 0, qty = row.lot.qty or 1 }
            table.insert(queues[bucket], rec)
            table.insert(queues.all, rec)
          end
        end
      end
    end
  end
  return queues
end

function H.UpdateActiveBatchCancelButtons()
  local queues = H.BuildActiveCancelQueues()
  local canAct = state.isAHOpen and true or false
  local busy = (state.pendingCancelAid ~= nil)

  local cfgBtns = {
    { btn = refs.cancelRepostBtn,   kind = "repost", lbl = "Переставить выгодные", r = 0.08, g = 0.46, b = 0.34 },
    { btn = refs.cancelTailBtn,     kind = "tail",   lbl = "Купи хвост",           r = 0.08, g = 0.34, b = 0.48 },
    { btn = refs.cancelHoldBtn,     kind = "hold",   lbl = "ЖДИ в минус",          r = 0.54, g = 0.14, b = 0.14 },
    { btn = refs.cancelUndercutBtn, kind = "all",    lbl = "Снять «Перебили»",     r = 0.44, g = 0.14, b = 0.30 },
  }
  for _, cb in ipairs(cfgBtns) do
    if cb.btn then
      local cnt = #(queues[cb.kind] or {})
      if busy and state.pendingCancelKind == cb.kind then
        cb.btn:SetText(string.format("Снимаю... (%d)", cnt))
        cb.btn:SetBackdropColor(0.50, 0.34, 0.08, 1.0)
        cb.btn:SetEnabled(false)
      else
        cb.btn:SetText(string.format("%s (%d)", cb.lbl, cnt))
        cb.btn:SetEnabled(canAct and (not busy) and cnt > 0)
        cb.btn:SetBackdropColor((cnt > 0) and cb.r or 0.16, (cnt > 0) and cb.g or 0.18, (cnt > 0) and cb.b or 0.22, 1.0)
      end
    end
  end
end

function H.CancelNextInActiveQueue(kind)
  if not state.isAHOpen then
    H.SetStatus("Открой аукцион у аукциониста!", 1.0, 0.45, 0.45)
    return
  end
  if state.pendingCancelAid then
    H.SetStatus("Жду подтверждения снятия от сервера (доля секунды)...", 1.0, 0.80, 0.30)
    return
  end
  if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
    local okR, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    if okR and ready == false then
      H.SetStatus("Аукцион переваривает прошлый запрос — нажми ещё раз через полсекунды!", 1.0, 0.80, 0.30)
      return
    end
  end
  local queues = H.BuildActiveCancelQueues()
  local q = queues[kind] or {}
  local tagMap = {
    repost = "«Переставить»",
    tail   = "«Купи хвост»",
    hold   = "«ЖДИ в минус»",
    all    = "«Перебили»",
  }
  local tag = tagMap[kind] or "«Перебили»"
  if #q == 0 then
    H.SetStatus("В группе " .. tag .. " лотов нет (сначала нажми «Проверить перебития»).", 0.9, 0.78, 0.35)
    H.UpdateActiveBatchCancelButtons()
    return
  end

  -- Ищем первый реально отменяемый auctionID (пропуская те, что уже зависли в этом сеансе)
  state.skipCancelAids = state.skipCancelAids or {}
  local chosen = nil
  for _, cand in ipairs(q) do
    if not state.skipCancelAids[cand.auctionID] then
      local canC = true
      if C_AuctionHouse and C_AuctionHouse.CanCancelAuction then
        local okC, resC = pcall(C_AuctionHouse.CanCancelAuction, cand.auctionID)
        if okC and resC == false then canC = false end
      end
      if canC then
        chosen = cand
        break
      end
    end
  end
  if not chosen and next(state.skipCancelAids) then
    wipe(state.skipCancelAids)
    for _, cand in ipairs(q) do
      chosen = cand
      break
    end
  end
  if not chosen then
    H.SetStatus("Сервер пока не разрешает отмену этих лотов — нажми «Обновить список»!", 1.0, 0.65, 0.30)
    H.SafeQueryOwnedAuctions(0)
    return
  end

  state.pendingCancelAid = chosen.auctionID
  state.pendingCancelName = chosen.name
  state.pendingCancelKind = kind
  state.repostFlowActive = (kind == "repost")
  state.pendingCancelSeq = (state.pendingCancelSeq or 0) + 1
  local mySeq = state.pendingCancelSeq
  H.UpdateActiveBatchCancelButtons()

  local ok, err = pcall(C_AuctionHouse.CancelAuction, chosen.auctionID)
  if ok then
    H.SetStatus(string.format("Снимаю (%s, осталось %d): %s — кликай ещё для следующего!", tag, #q, chosen.name), 1.0, 0.80, 0.30)
    if C_Timer and C_Timer.After then
      C_Timer.After(0.45, function()
        H.SafeQueryOwnedAuctions(0)
      end)
      -- Страховочный таймер на случай, если сервер не прислал AUCTION_CANCELED
      C_Timer.After(2.0, function()
        if state.pendingCancelSeq == mySeq and state.pendingCancelAid == chosen.auctionID then
          state.pendingCancelAid = nil
          state.pendingCancelKind = nil
          state.skipCancelAids[chosen.auctionID] = true
          H.SetStatus(string.format("Лот %s не ответил за 2с — пропускаю, жми кнопку ещё раз!", chosen.name), 1.0, 0.60, 0.30)
          H.SafeQueryOwnedAuctions(0)
          H.UpdateActiveBatchCancelButtons()
        end
      end)
    end
  else
    state.pendingCancelAid = nil
    state.pendingCancelKind = nil
    H.SetStatus("Не удалось снять лот: " .. tostring(err), 1.0, 0.4, 0.4)
    H.UpdateActiveBatchCancelButtons()
  end
end

-- Умный подбор лучшего срока выставления (строго 2ч / 8ч) под условия прибыльности и риска депозита.
-- Красные (убыточные) строки и лоты, где даже на 2ч депозит съедает >= 30% прибыли, НЕ допускаются!
function H.ChooseBestSellPlanForRow(deal)
  if not deal or not deal.isBagRow or not deal.item or not deal.item.id then
    return nil, "invalid"
  end
  local itemID = deal.item.id
  if state.postAllSkippedIds and state.postAllSkippedIds[itemID] then
    return nil, "server_err"
  end
  local qty = (GetItemCountSafe and GetItemCountSafe(itemID, false)) or 0
  if qty <= 0 then
    return nil, "empty"
  end
  local sellP = math.floor((tonumber(deal.sellPrice) or 0) + 0.5)
  if sellP <= 0 then
    return nil, "noprice"
  end
  local buyUnit = deal.hasBuyPrice and deal.firstPrice or nil
  local gross = sellP * qty
  local netTotal = gross - math.floor(gross * 0.05)
  local expectedProfit = buyUnit and (netTotal - buyUnit * qty) or netTotal
  local allowNearZero = state.db and state.db.bagAllowNearZero and true or false
  local isNearZeroUnfreeze = false
  if expectedProfit < 0 then
    if allowNearZero and buyUnit and buyUnit > 0 then
      local invested = buyUnit * qty
      local lossPct = (invested > 0) and ((-expectedProfit) / invested) or 1.0
      if lossPct <= 0.10 then
        isNearZeroUnfreeze = true
      else
        return nil, "loss"
      end
    else
      return nil, "loss"
    end
  end

  local chosenDur, chosenDep, durReason
  if isNearZeroUnfreeze then
    if H.IsFlatOneCopperItem(itemID) then
      chosenDur = 3 -- ящик/задание (деп 1c): 24ч!
      chosenDep = 1
      durReason = "ящик 1c -> 24ч"
    else
      chosenDur = 1 -- 2ч для разморозки: минимальный депозит!
      chosenDep = H.CalcDepositSafe(itemID, 1, qty)
      durReason = "разморозка до -10%"
      if chosenDep > math.floor(netTotal * 0.15) then
        return nil, "dep_too_high"
      end
    end
  else
    chosenDur, chosenDep, durReason = H.RecommendDuration2or8(itemID, qty, expectedProfit, deal.item)
    if not chosenDur then
      return nil, "dep_too_high"
    end
  end

  if GetMoney and GetMoney() < chosenDep then
    return nil, "no_money"
  end
  local loc = H.FindBagItemLocation(itemID)
  if not loc then
    return nil, "locked"
  end
  if C_AuctionHouse and C_AuctionHouse.IsSellItemValid then
    local okV, valid = pcall(C_AuctionHouse.IsSellItemValid, loc, false)
    if okV and valid == false then
      return nil, "not_sellable"
    end
  end

  return {
    itemID = itemID,
    name = deal.item.name or ("Предмет #" .. tostring(itemID)),
    qty = qty,
    unitCopper = sellP,
    duration = chosenDur,
    dep = chosenDep,
    durReason = durReason,
    expectedProfit = expectedProfit,
    isFlip = (buyUnit ~= nil),
  }, nil
end

-- Построить актуальную очередь выгодного выставления для вкладки «Продажа»
function H.BuildPostAllQueue()
  local queue = {}
  local skipped = { loss = 0, dep = 0, locked = 0, money = 0, names = {} }
  if state.viewMode ~= "bag" then
    return queue, skipped
  end
  for _, d in ipairs(state.deals) do
    if d and d.isBagRow then
      local plan, reason = H.ChooseBestSellPlanForRow(d)
      if plan then
        table.insert(queue, plan)
      elseif reason == "loss" then
        skipped.loss = skipped.loss + 1
        if #skipped.names < 5 then
          table.insert(skipped.names, (d.item and d.item.name or "?") .. " (минус)")
        end
      elseif reason == "dep_too_high" then
        skipped.dep = skipped.dep + 1
        if #skipped.names < 5 then
          table.insert(skipped.names, (d.item and d.item.name or "?") .. " (дорогой деп)")
        end
      elseif reason == "no_money" then
        skipped.money = skipped.money + 1
      elseif reason == "locked" then
        skipped.locked = skipped.locked + 1
      end
    end
  end
  return queue, skipped
end

-- Порядок 8 колонок таблицы и ограничения ширины (для Excel-ресайза и автоподстройки)
local COL_ORDER = { "name", "demand", "qty", "from", "wall", "cost", "profit", "total" }
local COL_MIN_W = {
  name = 100, demand = 36, qty = 24, from = 48, wall = 48, cost = 58, profit = 56, total = 58,
}
local COL_MAX_W = {
  name = 560, demand = 120, qty = 80, from = 140, wall = 140, cost = 160, profit = 160, total = 170,
}

-- Расчёт адаптивных или пользовательских ширин колонок под текущую ширину окна.
function H.ComputeColumnLayout(contentW)
  local cw = math.max(582, math.floor(contentW or 602))
  local padL = 26
  local padR = 4
  local gapCount = #COL_ORDER - 1 -- 7 зазоров между 8 колонками

  local widths = {}
  local gap = 6
  local saved = state.db and state.db.colWidths

  if type(saved) == "table" and saved.name and saved.total then
    -- Пользователь настроил ширины вручную (или автоподстройкой): сохраняем его пропорции и подгоняем в cw
    gap = 6
    local avail = cw - padL - padR - gap * gapCount
    local sumRight = 0
    for i = 2, #COL_ORDER do
      local k = COL_ORDER[i]
      local w = math.max(COL_MIN_W[k], math.min(COL_MAX_W[k], math.floor(tonumber(saved[k]) or COL_MIN_W[k])))
      widths[k] = w
      sumRight = sumRight + w
    end
    local maxRight = avail - COL_MIN_W.name
    if sumRight > maxRight and sumRight > 0 then
      -- Если окно сузили меньше настроенных колонок — мягко ужимаем правые, не ниже минимума
      local scale = maxRight / sumRight
      sumRight = 0
      for i = 2, #COL_ORDER do
        local k = COL_ORDER[i]
        widths[k] = math.max(COL_MIN_W[k], math.floor(widths[k] * scale))
        sumRight = sumRight + widths[k]
      end
    end
    widths.name = math.max(COL_MIN_W.name, avail - sumRight)
  else
    -- Автоматическая адаптивная раскладка (все 8 колонок + зазоры расширяются вместе с окном!)
    local extra = math.max(0, cw - 602)
    local addGap = math.min(9, math.floor(extra * 0.028))
    gap = 5 + addGap
    local rem = math.max(0, extra - addGap * gapCount)

    widths.demand = 44 + math.min(18, math.floor(rem * 0.05))
    widths.qty    = 28 + math.min(14, math.floor(rem * 0.04))
    widths.from   = 58 + math.min(24, math.floor(rem * 0.08))
    widths.wall   = 58 + math.min(24, math.floor(rem * 0.08))
    widths.cost   = 70 + math.min(28, math.floor(rem * 0.10))
    widths.profit = 70 + math.min(24, math.floor(rem * 0.09))
    widths.total  = 74 + math.min(28, math.floor(rem * 0.10))

    local rightTotal = widths.demand + widths.qty + widths.from + widths.wall
      + widths.cost + widths.profit + widths.total + gap * gapCount
    widths.name = math.max(110, cw - padL - padR - rightTotal)
  end

  local L = { cw = cw, gap = gap }
  local x = padL
  for _, k in ipairs(COL_ORDER) do
    L[k] = { x, widths[k] }
    x = x + widths[k] + gap
  end
  return L
end

function H.GetLeftContentWidth(explicitMainW)
  local mw = explicitMainW
  if not mw or mw <= 0 then
    mw = (mainFrame and mainFrame:GetWidth()) or tonumber(state.db and state.db.winWidth) or 1040
  end
  -- leftPanel занимает всю ширину mainFrame кроме 10(лево) + 8(зазор) + 342(правая панель) + 10(право) = 370px
  local lpW = math.floor(mw - 370)
  return math.max(582, lpW - 28)
end

function H.ApplyRowColumnLayout(row, layoutOrWidth)
  local L = (type(layoutOrWidth) == "table") and layoutOrWidth or H.ComputeColumnLayout(layoutOrWidth)

  row.nameText:ClearAllPoints()
  row.nameText:SetPoint("LEFT", row, "LEFT", L.name[1], 0)
  row.nameText:SetWidth(L.name[2])

  row.demandText:ClearAllPoints()
  row.demandText:SetPoint("LEFT", row, "LEFT", L.demand[1], 0)
  row.demandText:SetWidth(L.demand[2])

  row.qtyText:ClearAllPoints()
  row.qtyText:SetPoint("LEFT", row, "LEFT", L.qty[1], 0)
  row.qtyText:SetWidth(L.qty[2])

  row.fromText:ClearAllPoints()
  row.fromText:SetPoint("LEFT", row, "LEFT", L.from[1], 0)
  row.fromText:SetWidth(L.from[2])

  row.wallText:ClearAllPoints()
  row.wallText:SetPoint("LEFT", row, "LEFT", L.wall[1], 0)
  row.wallText:SetWidth(L.wall[2])

  row.costText:ClearAllPoints()
  row.costText:SetPoint("LEFT", row, "LEFT", L.cost[1], 0)
  row.costText:SetWidth(L.cost[2])

  row.profText:ClearAllPoints()
  row.profText:SetPoint("LEFT", row, "LEFT", L.profit[1], 0)
  row.profText:SetWidth(L.profit[2])

  if row.totalText then
    row.totalText:ClearAllPoints()
    row.totalText:SetPoint("LEFT", row, "LEFT", L.total[1], 0)
    row.totalText:SetWidth(L.total[2])
  end
end

function H.ApplyLeftTableLayout(explicitMainW)
  if not refs.leftPanel or not refs.scrollChild then return end
  local contentW = H.GetLeftContentWidth(explicitMainW)
  local L = H.ComputeColumnLayout(contentW)
  lastColLayout = L
  refs.scrollChild:SetWidth(L.cw)

  for key, info in pairs(colHeaderBtns) do
    local p = L[key]
    if p and info.btn then
      info.btn:ClearAllPoints()
      info.btn:SetPoint("LEFT", refs.colHdr, "LEFT", p[1], 0)
      info.btn:SetWidth(p[2])
    end
  end

  -- Позиционируем Excel-разделители строго посередине зазора между соседними колонками
  for i = 1, #COL_ORDER - 1 do
    local sp = colSplitters[i]
    local leftPos = L[COL_ORDER[i]]
    if sp and leftPos then
      local midX = leftPos[1] + leftPos[2] + math.floor((L.gap or 6) / 2)
      sp:ClearAllPoints()
      sp:SetPoint("CENTER", refs.colHdr, "LEFT", midX, 0)
    end
  end

  for _, row in ipairs(rowPool) do
    if row then
      H.ApplyRowColumnLayout(row, L)
    end
  end

  -- Равномерно растягиваем 3 карточки дайджеста в шапке «Итогов» на всю ширину окна
  if refs.digestCard1 and refs.digestCard2 and refs.digestCard3 and refs.statsTopBar then
    local mw = explicitMainW or (mainFrame and mainFrame:GetWidth()) or 1040
    local cardGap = 10
    local cardW = math.max(240, math.floor((mw - 24 - cardGap * 2) / 3))
    local cards = { refs.digestCard1, refs.digestCard2, refs.digestCard3 }
    for idx, c in ipairs(cards) do
      c:SetWidth(cardW)
      c:ClearAllPoints()
      c:SetPoint("TOPLEFT", refs.statsTopBar, "TOPLEFT", 12 + (idx - 1) * (cardW + cardGap), -30)
    end
  end
end

-- Автоподстройка ширины всех столбцов по содержимому (как двойной клик в Excel!)
function H.AutoFitColumns()
  if not refs.leftPanel or not state.db then return end
  local contentW = H.GetLeftContentWidth()
  local gap = 6
  local padL = 26
  local padR = 4
  local gapCount = #COL_ORDER - 1
  local avail = contentW - padL - padR - gap * gapCount

  local fieldMap = {
    name = "nameText", demand = "demandText", qty = "qtyText",
    from = "fromText", wall = "wallText", cost = "costText",
    profit = "profText", total = "totalText",
  }

  local measured = {}
  for _, k in ipairs(COL_ORDER) do
    local maxW = COL_MIN_W[k]
    local info = colHeaderBtns[k]
    if info and info.btn and info.btn.label and info.btn.label.GetStringWidth then
      local hw = math.ceil((info.btn.label:GetStringWidth() or 0) + 10)
      if hw > maxW then maxW = hw end
    end
    local fName = fieldMap[k]
    for _, row in ipairs(rowPool) do
      if row and row:IsShown() and row.deal and (not row.deal.isSectionHeader) then
        local fs = row[fName]
        if fs and fs.GetStringWidth then
          local sw = math.ceil((fs:GetStringWidth() or 0) + 12)
          if sw > maxW then maxW = sw end
        end
      end
    end
    measured[k] = math.max(COL_MIN_W[k], math.min(COL_MAX_W[k], maxW))
  end

  -- Если осталось свободное место в окне — мягко распределяем (60% в Товар, 40% равномерно в правые колонки)
  local sumRight = 0
  for i = 2, #COL_ORDER do
    sumRight = sumRight + measured[COL_ORDER[i]]
  end
  local freeSpace = avail - (measured.name + sumRight)
  if freeSpace > 0 then
    local addName = math.floor(freeSpace * 0.60)
    measured.name = math.min(COL_MAX_W.name, measured.name + addName)
    local remRight = freeSpace - addName
    local perRight = math.floor(remRight / (#COL_ORDER - 1))
    for i = 2, #COL_ORDER do
      local k = COL_ORDER[i]
      measured[k] = math.min(COL_MAX_W[k], measured[k] + perRight)
    end
  end

  state.db.colWidths = measured
  H.ApplyLeftTableLayout()
  H.SetStatus("Ширина столбцов автоматически подогнана по тексту (как в Excel). ПКМ по [=] — сброс.", 0.3, 0.9, 1.0)
end

function H.ResetColumnWidths()
  if not state.db then return end
  state.db.colWidths = nil
  H.ApplyLeftTableLayout()
  H.SetStatus("Ширина столбцов сброшена к стандартным пропорциям.", 0.7, 0.85, 1.0)
end

-- Отрисовка левой таблицы найденных дырок
function UI.RefreshDealList()
  if not refs.scrollChild then return end

  local numDeals = #state.deals
  local rowHeight = 26
  refs.scrollChild:SetHeight(math.max(1, numDeals * rowHeight))

  if numDeals == 0 then
    if state.viewMode == "active" then
      refs.emptyText:SetText("У тебя пока нет активных или проданных лотов на аукционе.\nНажми «Обновить список», если только что выставил товар.")
    elseif state.viewMode == "sniper" then
      refs.emptyText:SetText("Список «Снайпера» пока пуст.\nПокупай профитные товары (добавятся сами!), добавляй кнопками сверху или ПКМ по товару!")
    elseif state.viewMode == "stats" then
      refs.emptyText:SetText("За выбранный период пока нет записей о продажах.\nЗабирай золото с почты — аддон всё запишет сам!")
    elseif NS.Scanner.IsRunning() then
      refs.emptyText:SetText("Ищу дырки в живом стакане...")
    elseif next(state.scannedData) == nil then
      refs.emptyText:SetText("Выбери категории сверху и нажми «Сканировать».\nПокажу ТОЛЬКО товары с чистым профитом после 5% комиссии.")
    else
      refs.emptyText:SetText(string.format(
        "Под фильтр >= %ds (бюджет <= %dg) дырок сейчас нет.\nНажми [3s] / [5s] сверху или включи больше категорий.",
        state.db.minProfitSilver or 5,
        state.db.maxBudgetGold or 10
      ))
    end
    refs.emptyText:Show()
  else
    refs.emptyText:Hide()
  end

  for i = 1, math.max(numDeals, #rowPool) do
    local row = rowPool[i]
    local deal = state.deals[i]
    if deal then
      if not row then
        row = CreateFrame("Button", nil, refs.scrollChild, "BackdropTemplate")
        row:SetHeight(rowHeight - 1)
        row:SetBackdrop(BACKDROP_MAIN)

        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.icon:SetPoint("LEFT", 4, 0)

        row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.nameText:SetJustifyH("LEFT")
        row.nameText:SetWordWrap(false)
        if row.nameText.SetMaxLines then row.nameText:SetMaxLines(1) end

        row.demandText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.demandText:SetJustifyH("RIGHT")
        row.demandText:SetWordWrap(false)
        if row.demandText.SetMaxLines then row.demandText:SetMaxLines(1) end

        row.qtyText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.qtyText:SetJustifyH("RIGHT")
        row.qtyText:SetWordWrap(false)
        if row.qtyText.SetMaxLines then row.qtyText:SetMaxLines(1) end

        row.fromText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.fromText:SetJustifyH("RIGHT")
        row.fromText:SetWordWrap(false)
        if row.fromText.SetMaxLines then row.fromText:SetMaxLines(1) end

        row.wallText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.wallText:SetJustifyH("RIGHT")
        row.wallText:SetWordWrap(false)
        if row.wallText.SetMaxLines then row.wallText:SetMaxLines(1) end

        row.costText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.costText:SetJustifyH("RIGHT")
        row.costText:SetWordWrap(false)
        if row.costText.SetMaxLines then row.costText:SetMaxLines(1) end

        row.profText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.profText:SetJustifyH("RIGHT")
        row.profText:SetWordWrap(false)
        if row.profText.SetMaxLines then row.profText:SetMaxLines(1) end

        row.totalText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.totalText:SetJustifyH("RIGHT")
        row.totalText:SetWordWrap(false)
        if row.totalText.SetMaxLines then row.totalText:SetMaxLines(1) end

        row.sectionText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.sectionText:SetPoint("LEFT", 8, 0)
        row.sectionText:SetPoint("RIGHT", -8, 0)
        row.sectionText:SetJustifyH("LEFT")
        row.sectionText:Hide()

        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, btn)
          if not self.deal then return end
          -- B2: Правый клик по строке товара (в Продаже с Shift = навсегда скрыть хлам вроде костра/наживки!)
          if btn == "RightButton" then
            if self.deal.isBagRow and IsShiftKeyDown and IsShiftKeyDown() and self.deal.item and self.deal.item.id and self.deal.item.id > 0 then
              local hid = self.deal.item.id
              H.EnsureDB()
              state.db.vendorBought[hid] = true
              state.bagScannedData[hid] = nil
              H.SetStatus("Скрыто из «Продажи» навсегда: " .. (self.deal.item.name or ("#" .. hid)) .. " (сброс: /gap unignore)", 1.0, 0.78, 0.35)
              H.RebuildDealsAndRefresh()
              return
            end
            if not self.deal.isSectionHeader and not self.deal.isStatRow and not self.deal.isOwnedRow and self.deal.item and self.deal.item.id and self.deal.item.id > 0 then
              local wid = self.deal.item.id
              H.EnsureDB()
              if NS.Sniper and NS.Sniper.Has(state.db, wid) then
                NS.Sniper.Remove(state.db, wid)
                H.SetActionMsg("Убрано из списка «Снайпера».", 0.85, 0.85, 0.85)
              elseif NS.Sniper then
                NS.Sniper.Add(state.db, wid, self.deal.item.name, false)
                H.SetActionMsg("Добавлено в список «Снайпера» [*]!", 1.0, 0.85, 0.25)
              else
                state.db.watchlist[wid] = not state.db.watchlist[wid] and true or nil
              end
              if refs.updateSniperVisualFn then refs.updateSniperVisualFn() end
              if state.viewMode == "sniper" then
                H.RebuildDealsAndRefresh()
              else
                UI.RefreshDealList()
                UI.RefreshRightPanel()
              end
            end
            return
          end
          if self.deal.isSectionHeader then
            local sk = self.deal.sectionKey
            if sk == "selling" or sk == "sold" then
              state.activeExpanded[sk] = not state.activeExpanded[sk]
            else
              state.statsExpanded[sk] = not state.statsExpanded[sk]
            end
            H.RebuildDealsAndRefresh()
            return
          end
          if self.deal.isStatRow then
            state.selectedStatRow = self.deal.stat
            if self.deal.item and self.deal.item.id and self.deal.item.id > 0 then
              state.selectedItemID = self.deal.item.id
            end
            UI.RefreshDealList()
            UI.RefreshRightPanel()
            return
          end
          if self.deal.isOwnedRow then
            H.CancelPendingPurchase(true)
            state.selectedOwnedLot = self.deal.lot
            state.selectedItemID = self.deal.lot.id
            if not state.scannedData[self.deal.lot.id] then
              state.scannedData[self.deal.lot.id] = { item = self.deal.item, levels = {} }
            end
            UI.RefreshDealList()
            UI.RefreshRightPanel()
            -- Если лот активен и живой стакан ещё не загружен — сразу тихо подгружаем!
            if self.deal.lot.status == 0 and (#(state.scannedData[self.deal.lot.id].levels or {}) == 0) and state.isAHOpen then
              H.RefreshSelectedSingle()
            end
            return
          end
          H.CancelPendingPurchase(true)
          state.selectedItemID = self.deal.item.id
          -- Если кликнули по товару в «Топ спрос», которого ещё нет в scannedData — заводим карточку
          if not state.scannedData[self.deal.item.id] then
            state.scannedData[self.deal.item.id] = { item = self.deal.item, levels = {} }
          end
          UI.RefreshDealList()
          UI.RefreshRightPanel()
          -- В режимах «Спрос» и «Снайпер» при клике сразу тихо подгружаем живой стакан, если он ещё пустой
          if (self.deal.isDemandRow or self.deal.isSniperRow) and (#(state.scannedData[self.deal.item.id].levels or {}) == 0) and state.isAHOpen then
            H.RefreshSelectedSingle()
          end
        end)

        row:SetScript("OnEnter", function(self)
          if self.deal then
            self:SetBackdropBorderColor(0.0, 0.85, 1.0, 0.9)
            if not self.deal.isSectionHeader and self.deal.item and self.deal.item.id and self.deal.item.id > 0 then
              GameTooltip:SetOwner(self, "ANCHOR_LEFT")
              GameTooltip:SetItemByID(self.deal.item.id)
              -- Подробный умный разбор для вкладки «Мои лоты» (перебили ли, хвост vs отмена!)
              if self.deal.isOwnedRow and self.deal.analysis then
                local lot = self.deal.lot
                local an = self.deal.analysis
                GameTooltip:AddLine(" ")
                local timeStr = (lot.status == 0 and NS.ActiveDeals and NS.ActiveDeals.FormatActiveTimeLeft and select(1, NS.ActiveDeals.FormatActiveTimeLeft(lot)))
                  or (NS.ActiveDeals and NS.ActiveDeals.FormatTimeLeft(lot.timeLeftSeconds, lot.timeLeft))
                  or "—"
                GameTooltip:AddDoubleLine(
                  string.format("Твой лот: %d шт x %s (сумма %s)", lot.qty or 1, NS.FormatMoneyPlain(lot.price or 0), NS.FormatMoneyPlain((lot.price or 0) * (lot.qty or 1))),
                  lot.status == 1 and "КУПЛЕНО" or string.format("возраст: %s • ост: %s", H.FormatLotAge(lot), timeStr),
                  0.0, 0.9, 1.0,
                  lot.status == 1 and 0.2 or 0.85, lot.status == 1 and 0.95 or 0.85, lot.status == 1 and 0.55 or 0.85
                )
                for _, ln in ipairs(an.lines or {}) do
                  local r, g, b = 0.92, 0.94, 0.98
                  if ln:find("ВАРИАНТ 1", 1, true) then r, g, b = 0.2, 0.95, 0.65
                  elseif ln:find("СОВЕТ:", 1, true) then r, g, b = 1.0, 0.82, 0.30 end
                  GameTooltip:AddLine(ln, r, g, b, true)
                end
                if lot.status == 0 and self.deal.soldSummary and (self.deal.soldSummary.qty or 0) > 0 then
                  GameTooltip:AddLine(" ")
                  GameTooltip:AddDoubleLine(
                    "Уже продано (идёт на почту):",
                    string.format("%d шт (+%s)", self.deal.soldSummary.qty, NS.FormatMoneyPlain(self.deal.soldSummary.net)),
                    0.70, 0.85, 0.95, 0.2, 0.95, 0.55
                  )
                elseif lot.status == 1 and self.deal.activeSummary and (self.deal.activeSummary.qty or 0) > 0 then
                  GameTooltip:AddLine(" ")
                  GameTooltip:AddDoubleLine(
                    "Ещё осталось в продаже (заморожено):",
                    string.format("%d шт (%s)", self.deal.activeSummary.qty, NS.FormatMoneyPlain(self.deal.activeSummary.gross)),
                    0.70, 0.85, 0.95, 1.0, 0.85, 0.25
                  )
                elseif lot.status == 1 then
                  GameTooltip:AddLine(" ")
                  GameTooltip:AddLine("Весь объём этого товара на аукционе уже выкуплен!", 0.35, 0.95, 0.60)
                end
              -- Добавляем понятную раскладку по уровням выкупа и депозит на текущий срок!
              elseif self.deal.steps and #self.deal.steps > 0 and not self.deal.isStatRow then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Варианты выкупа до стены (после 5% комиссии):", 0.0, 0.9, 1.0)
                local maxShow = math.min(#self.deal.steps, 4)
                for idxStep = 1, maxShow do
                  local stp = self.deal.steps[idxStep]
                  local tag = (idxStep == #self.deal.steps) and " (реком.)" or ""
                  GameTooltip:AddDoubleLine(
                    string.format("  Выкупить %d шт%s (бюджет %s):", stp.qty, tag, NS.FormatMoneyPlain(stp.cost)),
                    "+" .. NS.FormatMoneyPlain(stp.profit),
                    0.85, 0.9, 0.95,
                    0.2, 0.95, 0.55
                  )
                end
                local dur = (state.db and state.db.sellDuration) or 2
                local depRisk = H.CalcDepositSafe(self.deal.item.id, dur, self.deal.buyQty or 1)
                GameTooltip:AddDoubleLine(
                  string.format("  Риск депозита при отмене/истеч. (%s):", DURATION_LABELS[dur] or "8ч"),
                  depRisk <= 10 and (NS.FormatMoneyPlain(depRisk) .. " (копейки)") or ("-" .. NS.FormatMoneyPlain(depRisk)),
                  0.75, 0.85, 0.95,
                  depRisk <= 10 and 0.2 or 1.0, depRisk <= 10 and 0.95 or 0.72, depRisk <= 10 and 0.55 or 0.28
                )
                local mVal = self.deal.marginPct
                if mVal == nil and self.deal.sellPrice and self.deal.sellPrice > 0 and self.deal.profitPerUnit then
                  mVal = self.deal.profitPerUnit / (self.deal.sellPrice * 0.95)
                end
                if mVal ~= nil then
                  local mTxt, mPctInt = H.FormatMarginText(mVal)
                  GameTooltip:AddDoubleLine(
                    "  Запас по марже:",
                    mTxt,
                    0.75, 0.85, 0.95,
                    mPctInt >= 10 and 0.2 or 1.0, mPctInt >= 10 and 0.95 or 0.82, mPctInt >= 10 and 0.55 or 0.25
                  )
                end
              end
              -- Предупреждение прямо при наведении: не задрана ли цена выше обычной рыночной!
              if (not self.deal.isOwnedRow) and (not self.deal.isStatRow) and (not self.deal.isBagRow) then
                local curBuyU = self.deal.avgBuy
                  or (self.deal.liveDeal and self.deal.liveDeal.avgBuy)
                  or ((not self.deal.isSniperRow and self.deal.buyQty and self.deal.buyQty > 0 and (self.deal.totalCost or 0) > 0) and math.floor(self.deal.totalCost / self.deal.buyQty + 0.5))
                  or self.deal.firstPrice
                  or 0
                if curBuyU > 0 then
                  local fairP, fairSrc, overPct, isHigh, isLow, isWarm = H.EvalHighsRisk(self.deal.item.id, self.deal.item, curBuyU)
                  if fairP and fairP > 0 then
                    local srcTag = fairSrc and (" • " .. fairSrc) or ""
                    GameTooltip:AddLine(" ")
                    if isHigh then
                      GameTooltip:AddLine(string.format(
                        "СОМНИТЕЛЬНО! Обычно стоит дешевле: ~%s (+%.0f%%%s)",
                        NS.FormatMoneyPlain(fairP), overPct, srcTag
                      ), 1.0, 0.35, 0.30, true)
                      GameTooltip:AddLine(string.format(
                        "  Сейчас %s — это пик, цену могут быстро уронить обратно!",
                        NS.FormatMoneyPlain(curBuyU)
                      ), 1.0, 0.72, 0.30, true)
                    elseif isWarm then
                      GameTooltip:AddLine(string.format(
                        "Осторожно: дороже обычного (+%.0f%% к ср. %s%s)",
                        overPct, NS.FormatMoneyPlain(fairP), srcTag
                      ), 1.0, 0.82, 0.25, true)
                    elseif isLow then
                      GameTooltip:AddLine(string.format(
                        "Выгодная цена: ниже обычной (%.0f%% к ср. %s%s)",
                        overPct, NS.FormatMoneyPlain(fairP), srcTag
                      ), 0.25, 0.95, 0.55, true)
                    else
                      GameTooltip:AddLine(string.format(
                        "Обычная цена рынка: ~%s (%s%.0f%%%s — норма)",
                        NS.FormatMoneyPlain(fairP), (overPct >= 0 and "+" or ""), overPct, srcTag
                      ), 0.70, 0.82, 0.92, true)
                    end
                  end
                end
              end
              -- Показываем причину отклонения дырки прямо в тултипе строки (и пометку медленного rate < 60 в «Скальпинге»)
              local rejReason = self.deal.rejectReason
              if not rejReason and state.rejectedGaps and self.deal.item and self.deal.item.id then
                local rg = state.rejectedGaps[self.deal.item.id]
                if rg and rg.reason then rejReason = rg.reason end
              end
              if rejReason and rejReason ~= "" then
                GameTooltip:AddLine(" ")
                if self.deal.isSniperRow then
                  GameTooltip:AddLine("Причина отказа: " .. tostring(rejReason), 1.0, 0.72, 0.25, true)
                else
                  GameTooltip:AddLine("Отклонено фильтром: " .. tostring(rejReason), 1.0, 0.72, 0.25, true)
                end
              end
              if self.deal.isSniperRow and self.deal.item then
                local rVal = tonumber(self.deal.item.rate) or 0
                if rVal > 0 and rVal < 60 then
                  GameTooltip:AddLine(string.format("rate %d%% — медленный (в очереди ниже быстрых)", rVal), 1.0, 0.82, 0.30)
                end
              end
              GameTooltip:Show()
            end
          end
        end)
        row:SetScript("OnLeave", function(self)
          GameTooltip:Hide()
          local d = self.deal
          local keepSel = false
          if d and not d.isSectionHeader then
            if d.isOwnedRow then
              keepSel = (state.selectedOwnedLot and d.lot and d.lot.groupKey == state.selectedOwnedLot.groupKey)
            elseif d.isStatRow then
              keepSel = (d.stat == state.selectedStatRow)
            elseif d.item then
              keepSel = (d.item.id == state.selectedItemID)
            end
          end
          if keepSel then
            self:SetBackdropBorderColor(0.0, 0.85, 1.0, 1.0)
          else
            self:SetBackdropBorderColor(0.14, 0.18, 0.24, 0.6)
          end
        end)

        rowPool[i] = row
        H.ApplyRowColumnLayout(row, lastColLayout or H.GetLeftContentWidth())
      end

      row.deal = deal
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", refs.scrollChild, "TOPLEFT", 0, -(i - 1) * rowHeight)
      row:SetPoint("TOPRIGHT", refs.scrollChild, "TOPRIGHT", -2, -(i - 1) * rowHeight)

      if deal.isSectionHeader then
        row.icon:Hide()
        row.nameText:Hide()
        row.demandText:Hide()
        row.qtyText:Hide()
        row.fromText:Hide()
        row.wallText:Hide()
        row.costText:Hide()
        row.profText:Hide()
        row.totalText:Hide()
        row.sectionText:SetText(deal.sectionTitle or "")
        row.sectionText:Show()
        if deal.sectionKey == "flips" or deal.sectionKey == "selling" then
          row:SetBackdropColor(0.08, 0.16, 0.22, 0.98)
          row:SetBackdropBorderColor(0.0, 0.65, 0.85, 0.9)
        else
          row:SetBackdropColor(0.07, 0.15, 0.13, 0.98)
          row:SetBackdropBorderColor(0.18, 0.55, 0.42, 0.9)
        end
        row:Show()
      else
        row.sectionText:Hide()
        row.icon:Show()
        row.nameText:Show()
        row.demandText:Show()
        row.qtyText:Show()
        row.fromText:Show()
        row.wallText:Show()
        row.costText:Show()
        row.profText:Show()
        row.totalText:Show()

        local isSel = (deal.isStatRow and (deal.stat == state.selectedStatRow))
          or (deal.isOwnedRow and state.selectedOwnedLot and deal.lot and (deal.lot.groupKey == state.selectedOwnedLot.groupKey))
          or ((not deal.isStatRow) and (not deal.isOwnedRow) and deal.item.id == state.selectedItemID)
        local isHot = (not deal.isStatRow) and (not deal.isOwnedRow) and H.IsHotItem(deal.item)
        if isSel then
          row:SetBackdropColor(0.06, 0.26, 0.34, 0.96)
          row:SetBackdropBorderColor(0.0, 0.85, 1.0, 1.0)
        elseif deal.isOwnedRow and deal.analysis and deal.analysis.code == "BUY_TAIL" then
          row:SetBackdropColor(0.06, 0.16, 0.22, 0.94)
          row:SetBackdropBorderColor(0.0, 0.65, 0.85, 0.8)
        elseif isHot and not deal.isDemandRow then
          row:SetBackdropColor(0.06, 0.15, 0.14, 0.94)
          row:SetBackdropBorderColor(0.14, 0.36, 0.30, 0.85)
        elseif i % 2 == 0 then
          row:SetBackdropColor(0.09, 0.11, 0.15, 0.92)
          row:SetBackdropBorderColor(0.14, 0.18, 0.24, 0.6)
        else
          row:SetBackdropColor(0.07, 0.09, 0.12, 0.92)
          row:SetBackdropBorderColor(0.14, 0.18, 0.24, 0.6)
        end

        local icon = (deal.item.id and deal.item.id > 0 and GetItemIconSafe and GetItemIconSafe(deal.item.id)) or 134400
        row.icon:SetTexture(icon)
        local isWatch = (not deal.isOwnedRow) and (not deal.isStatRow) and deal.item and deal.item.id
          and state.db and state.db.watchlist and state.db.watchlist[deal.item.id]
        if deal.isOwnedRow and deal.lot and deal.lot.status == 0 and NS.ActiveDeals and NS.ActiveDeals.FormatActiveTimeLeft then
          local tTxt, tClr = NS.ActiveDeals.FormatActiveTimeLeft(deal.lot)
          row.nameText:SetText(string.format("%s[%s]|r %s", tClr, tTxt, deal.item.name or ""))
        elseif deal.isBagRow then
          local tag
          if deal.hasBuyPrice then
            if deal.bagPriceMode == "breakeven" then
              tag = "|cfffbbf24[В 0]|r "
            else
              tag = ((deal.profitPerUnit or 0) >= 0) and "|cff34d399[ФЛИП]|r " or "|cffff6b6b[ФЛИП]|r "
            end
          else
            tag = "|cff38bdf8[ФАРМ]|r "
          end
          local tailTag = ""
          if deal.bagPriceMode == "wall" then
            tailTag = "|cff34d399[СТЕНА]|r "
          elseif deal.bagTailVerdict == "good" then
            tailTag = "|cff34d399[ХВОСТ+]|r "
          elseif deal.bagTailVerdict == "rescue" then
            tailTag = "|cffffd100[ХВОСТ~]|r "
          end
          row.nameText:SetText(tag .. tailTag .. (isWatch and "|cffffd100[*]|r " or "") .. (deal.item.name or ""))
        else
          local priceBadge = ""
          if deal.isLow then
            priceBadge = "|cff34d399[НИЗ]|r "
          elseif deal.isHigh then
            priceBadge = "|cffff7849[ПИК!]|r "
          elseif deal.isWarm then
            priceBadge = string.format("|cfffbbf24[+%.0f%%]|r ", deal.overPct or 0)
          end
          row.nameText:SetText(priceBadge .. (isWatch and "|cffffd100[*]|r " or "") .. (deal.item.name or ""))
        end

        if deal.isOwnedRow then
          local lot = deal.lot
          local an = deal.analysis
          row.demandText:SetText((an and an.statusText) or "—")
          row.qtyText:SetText(tostring(lot.qty or 1))
          row.fromText:SetText(lot.price and lot.price > 0 and NS.FormatMoney(lot.price) or "—")
          if lot.status == 1 then
            row.wallText:SetText("|cff94a3b8—|r")
            local clk = an and an.mailClock
            row.costText:SetText(clk and ("|cff94a3b8в " .. clk .. "|r") or "|cff94a3b8почта|r")
            local netVal = (an and an.netExpected) or ((lot.price or 0) * (lot.qty or 1))
            row.profText:SetText("|cff34d399+" .. NS.FormatMoneyPlain(netVal) .. "|r")
          else
            row.wallText:SetText((an and an.minPrice and an.minPrice > 0) and NS.FormatMoney(an.minPrice) or "|cff64748b…|r")
            if an and an.code == "UNKNOWN" then
              row.costText:SetText("|cff64748b—|r")
            elseif an and (an.itemsAhead or 0) > 0 then
              row.costText:SetText(string.format("|cffff8a65%d шт|r", an.itemsAhead))
            else
              row.costText:SetText("|cff34d3990|r")
            end
            row.profText:SetText(H.FormatLotAge(lot))
          end
          row.totalText:SetText((an and an.adviceShort) or "—")
        elseif deal.isStatRow then
          local st = deal.stat
          row.demandText:SetText("|cff94a3b8" .. date("%H:%M", st.ts or 0) .. "|r")
          row.qtyText:SetText(tostring(st.qty))
          row.fromText:SetText(st.isFlip and NS.FormatMoney(st.buyUnit) or "|cff94a3b8фарм|r")
          row.wallText:SetText(NS.FormatMoney(st.sellUnit))
          row.costText:SetText(NS.FormatMoney(st.sellTotal))
          if st.isFlip then
            local unitPnl = (st.sellUnit or 0) - (st.buyUnit or 0)
            if unitPnl >= 0 then
              row.profText:SetText("|cff34d399+" .. NS.FormatMoneyPlain(unitPnl) .. "|r")
            else
              row.profText:SetText("|cffff5555-" .. NS.FormatMoneyPlain(math.abs(unitPnl)) .. "|r")
            end
            if st.pnl >= 0 then
              row.totalText:SetText("|cff4ade80+" .. NS.FormatMoneyPlain(st.pnl) .. "|r")
            else
              row.totalText:SetText("|cffff5555-" .. NS.FormatMoneyPlain(math.abs(st.pnl)) .. "|r")
            end
          else
            row.profText:SetText("|cff94a3b8фарм|r")
            row.totalText:SetText("|cff38bdf8+" .. NS.FormatMoneyPlain(st.sellTotal) .. "|r")
          end
        else
          row.demandText:SetText(H.FormatDemandCell(deal.item))
          row.fromText:SetText(deal.firstPrice > 0 and NS.FormatMoney(deal.firstPrice) or "—")
          if deal.isSniperRow then
            if deal.liveDeal then
              row.qtyText:SetText(string.format("|cff34d399%d|r", deal.liveDeal.buyQty or 1))
              row.wallText:SetText(NS.FormatMoney(deal.liveDeal.sellPrice))
              local smTxt = H.FormatMarginCompact(deal.liveDeal.marginPct)
              row.costText:SetText(string.format("|cff34d399+%s|r %s", NS.FormatMoneyPlain(deal.liveDeal.profitPerUnit), smTxt))
              row.profText:SetText("|cff4ade80+" .. NS.FormatMoneyPlain(deal.liveDeal.totalProfit) .. "|r")
              row.totalText:SetText("|cff34d399ДЫРКА!|r")
            elseif deal.hasLiveLevels then
              row.qtyText:SetText("|cff94a3b8—|r")
              row.wallText:SetText("|cff94a3b8нет|r")
              row.costText:SetText("|cff94a3b8—|r")
              row.profText:SetText("|cff94a3b8—|r")
              local rShort = deal.rejectShort or (state.rejectedGaps and state.rejectedGaps[deal.item.id] and state.rejectedGaps[deal.item.id].short)
              local rCode = deal.rejectCode or (state.rejectedGaps and state.rejectedGaps[deal.item.id] and state.rejectedGaps[deal.item.id].code)
              if rShort and rShort ~= "" then
                local clr = "|cff94a3b8"
                if rCode == "OWNER_FIRST" or rCode == "OWNER_IN_BUY" then
                  clr = "|cff38bdf8"
                elseif rCode == "AUTOLIMIT" or rCode == "FIRST_TOO_BIG" or rCode == "QTY_LIMIT" then
                  clr = "|cfffbbf24"
                elseif rCode == "MARGIN" or rCode == "BUDGET" or rCode == "SAFE_PROFIT" then
                  clr = "|cffff8a65"
                end
                row.totalText:SetText(clr .. rShort .. "|r")
              else
                local bTag = (deal.buysCount and deal.buysCount > 0) and string.format("|cff94a3b8купл:%d|r", deal.buysCount) or "|cff94a3b8тихо|r"
                row.totalText:SetText(bTag)
              end
            else
              row.qtyText:SetText("|cff64748b—|r")
              row.wallText:SetText("|cff64748b…|r")
              row.costText:SetText("|cff64748b—|r")
              row.profText:SetText("|cff64748b—|r")
              local bTag = (deal.buysCount and deal.buysCount > 0) and string.format("|cfffbbf24купл:%d|r", deal.buysCount) or "|cff64748bне пров.|r"
              row.totalText:SetText(bTag)
            end
          elseif deal.isDemandRow then
            local r = deal.item.rate or 0
            local spdVal = deal.item.spd or 0
            if r >= 60 then
              row.qtyText:SetText(string.format("|cff34d399%d%%|r", r))
            elseif r >= 35 then
              row.qtyText:SetText(string.format("|cfffbbf24%d%%|r", r))
            else
              row.qtyText:SetText(string.format("|cffff7849%d%%|r", r))
            end
            if not deal.isViable then
              row.wallText:SetText("|cff64748b—|r")
              row.costText:SetText("|cff64748b—|r")
              row.profText:SetText("|cff64748b—|r")
              row.totalText:SetText("|cff64748bНЕЖИЗН.|r")
            else
              if deal.liveDeal then
                row.wallText:SetText(NS.FormatMoney(deal.liveDeal.sellPrice))
                row.costText:SetText("|cff34d399+" .. NS.FormatMoneyPlain(deal.liveDeal.profitPerUnit) .. "|r")
                row.profText:SetText("|cff4ade80+" .. NS.FormatMoneyPlain(deal.liveDeal.totalProfit) .. "|r")
              elseif deal.hasLiveLevels then
                row.wallText:SetText("|cff94a3b8нет|r")
                row.costText:SetText("|cff94a3b8—|r")
                row.profText:SetText("|cff94a3b8—|r")
              else
                row.wallText:SetText("|cff64748b…|r")
                row.costText:SetText("|cff64748b—|r")
                row.profText:SetText("|cff64748b—|r")
              end
              if spdVal >= 1000 and r >= 55 then
                row.totalText:SetText("|cff34d399ХИТ|r")
              elseif spdVal >= 250 and r >= 40 then
                row.totalText:SetText("|cff38bdf8НОРМ|r")
              elseif spdVal >= 80 and r >= 25 then
                row.totalText:SetText("|cfffbbf24СРЕД|r")
              else
                row.totalText:SetText("|cffff7849ТУХЛ|r")
              end
            end
          else
            row.qtyText:SetText(tostring(deal.buyQty))
            row.wallText:SetText(deal.sellPrice > 0 and NS.FormatMoney(deal.sellPrice) or "—")
            row.costText:SetText(deal.totalCost > 0 and NS.FormatMoney(deal.totalCost) or "—")
            if deal.isBagRow then
              if deal.hasBuyPrice then
                if deal.profitPerUnit >= 0 then
                  row.profText:SetText("|cff34d399+" .. NS.FormatMoneyPlain(deal.profitPerUnit) .. "|r")
                else
                  row.profText:SetText("|cffff5555-" .. NS.FormatMoneyPlain(math.abs(deal.profitPerUnit)) .. "|r")
                end
                local tp = deal.totalProfit or 0
                if tp >= 0 then
                  row.totalText:SetText("|cff4ade80+" .. NS.FormatMoneyPlain(tp) .. "|r")
                else
                  row.totalText:SetText("|cffff5555-" .. NS.FormatMoneyPlain(math.abs(tp)) .. "|r")
                end
              else
                row.fromText:SetText("|cff64748bфарм|r")
                if (deal.profitPerUnit or 0) > 0 then
                  row.profText:SetText("|cff38bdf8+" .. NS.FormatMoneyPlain(deal.profitPerUnit) .. "|r")
                  row.totalText:SetText("|cff38bdf8+" .. NS.FormatMoneyPlain(deal.totalProfit or 0) .. "|r")
                else
                  row.profText:SetText("|cff38bdf8фарм|r")
                  row.totalText:SetText("|cff94a3b8—|r")
                end
              end
            else
              local gmVal = deal.marginPct
              if gmVal == nil and deal.sellPrice and deal.sellPrice > 0 and deal.profitPerUnit then
                gmVal = deal.profitPerUnit / (deal.sellPrice * 0.95)
              end
              local gmTxt = (gmVal ~= nil) and (" " .. H.FormatMarginCompact(gmVal)) or ""
              row.profText:SetText("|cff34d399+" .. NS.FormatMoneyPlain(deal.profitPerUnit) .. "|r" .. gmTxt)
              row.totalText:SetText("|cff4ade80+" .. NS.FormatMoneyPlain(deal.totalProfit or 0) .. "|r")
            end
          end
        end
        row:Show()
      end
    elseif row then
      row.deal = nil
      row:Hide()
    end
  end
end

-- Видимая строка риска депозита при отмене/истечении (прямо в блоке продажи, без наведения!)
function H.UpdateSellDepositLine(explicitItemID, explicitQty, explicitTotalProfit)
  if not refs.sellDepositLine then return end
  local itemID = explicitItemID or state.selectedItemID
  if not itemID or itemID <= 0 then
    refs.sellDepositLine:SetText("")
    return
  end
  local dur = (state.db and state.db.sellDuration) or 2
  local durLbl = DURATION_LABELS[dur] or "8ч"
  local selQty, inBag = H.GetSelectedSellQty(itemID)
  local qty = explicitQty
  local totProf = explicitTotalProfit
  if (not qty or qty <= 0) then
    if selQty > 0 then
      qty = selQty
    elseif inBag > 0 then
      qty = inBag
    else
      local entry = state.scannedData[itemID]
      if entry and entry.levels then
        local d = NS.Analyzer.AnalyzeOrderBook(entry.levels, H.BuildItemAnalyzeConfig(entry.item, nil, false))
        if d then
          qty = d.buyQty
          totProf = totProf or d.totalProfit
        end
      end
      if not qty or qty <= 0 then qty = 1 end
    end
  end
  local dep = H.CalcDepositSafe(itemID, dur, qty)
  local qtyNote = string.format("%d шт", qty)
  if dep <= 10 then
    refs.sellDepositLine:SetText(string.format(
      "|cff34d399Деп (%s, %s): %s|r |cff94a3b8— почти бесплатно|r",
      durLbl, qtyNote, NS.FormatMoneyPlain(dep)
    ))
  else
    -- A4: красное предупреждение, если депозит >= 20% ожидаемого чистого профита
    if (not totProf) and itemID then
      local rawP = (refs.sellPriceInput and refs.sellPriceInput:GetText() or ""):gsub(",", "."):gsub("%s+", "")
      local sp = tonumber(rawP)
      if sp and sp > 0 then
        local g = math.floor(sp * 100 + 0.5) * qty
        local netP = g - math.floor(g * 0.05)
        local buyU = H.GetKnownBuyPrice(itemID)
        totProf = buyU and (netP - buyU * qty) or netP
      end
    end
    local isDanger = totProf and totProf > 0 and (dep >= totProf * 0.20)
    if isDanger then
      refs.sellDepositLine:SetText(string.format(
        "|cffff4d4d! Деп (%s, %s): -%s (>=20%% профита!)|r",
        durLbl, qtyNote, NS.FormatMoneyPlain(dep)
      ))
    else
      refs.sellDepositLine:SetText(string.format(
        "|cfffbbf24Деп (%s, %s): -%s|r |cff94a3b8(при продаже вернётся)|r",
        durLbl, qtyNote, NS.FormatMoneyPlain(dep)
      ))
    end
  end
end

function H.FormatShortMoney(copper)
  local v = math.floor(math.abs(copper or 0) + 0.5)
  if v >= 10000 then
    return string.format("%.1fg", v / 10000)
  elseif v >= 100 then
    return string.format("%ds", math.floor(v / 100 + 0.5))
  else
    return string.format("%dc", v)
  end
end

-- Анализ вариантов выкупа хвоста во вкладке «Продажа» (с учётом твоей пачки в сумке и цены закупа!)
function H.BuildBagTailOptions(levels, bagCount, myBuyUnit, deal)
  local opts = {}
  if not levels or #levels < 2 then return opts end
  if levels[1].isOwner then return opts end

  local minP = levels[1].price or 0
  if minP <= 0 then return opts end
  bagCount = math.max(0, tonumber(bagCount) or 0)
  myBuyUnit = tonumber(myBuyUnit) or 0
  local cash = GetMoney() or 0

  local function EvalUpToLevel(lastIdx, tagLabel, isRecommended)
    if not lastIdx or lastIdx < 1 or lastIdx >= #levels then return nil end
    local nextLv = levels[lastIdx + 1]
    if not nextLv or (nextLv.price or 0) <= minP then return nil end
    local qty, cost = 0, 0
    for i = 1, lastIdx do
      local lv = levels[i]
      if lv.isOwner then return nil end
      qty = qty + (lv.qty or 0)
      cost = cost + (lv.qty or 0) * (lv.price or 0)
    end
    if qty <= 0 or cost <= 0 then return nil end
    local sellP = nextLv.price
    local netUnit = sellP - math.floor(sellP * 0.05)
    local tailGross = sellP * qty
    local tailNet = (tailGross - math.floor(tailGross * 0.05)) - cost
    local bagGain = math.floor((sellP - minP) * 0.95) * bagCount
    local combined = tailNet + bagGain

    local afterPackPnl = nil
    if myBuyUnit > 0 and bagCount > 0 then
      local totalInvested = myBuyUnit * bagCount + cost
      local totalRevenue = netUnit * (bagCount + qty)
      afterPackPnl = totalRevenue - totalInvested
    end

    local canAfford = (cash >= cost)
    local verdict = "bad"
    local advice = ""
    if not canAfford then
      verdict = "bad"
      advice = string.format("Не хватает голды (нужно %s, есть %s).", NS.FormatMoneyPlain(cost), NS.FormatMoneyPlain(cash))
    elseif tailNet > 0 then
      verdict = "good"
      advice = string.format("ВЫГОДНО! Сам хвост даёт +%s, плюс поднимешь цену для своих %d шт!", NS.FormatMoneyPlain(tailNet), bagCount)
    elseif combined > 0 and qty <= 80 then
      verdict = "rescue"
      advice = string.format("Хвост сам по себе -%s, но спасает твои %d шт (+%s) -> общий плюс +%s!", NS.FormatMoneyPlain(math.abs(tailNet)), bagCount, NS.FormatMoneyPlain(bagGain), NS.FormatMoneyPlain(combined))
    elseif qty > 80 then
      verdict = "bad"
      advice = string.format("Слишком большой хвост (%d шт) — рискованно выкупать, лучше жди отскока.", qty)
    else
      verdict = "bad"
      advice = string.format("НЕ ВЫГОДНО! Выкуп загонит в минус (-%s) даже с учётом твоих %d шт.", NS.FormatMoneyPlain(math.abs(combined)), bagCount)
    end

    return {
      isTailOpt = true,
      tag = tagLabel,
      levelIdx = lastIdx,
      qty = qty,
      cost = cost,
      minPrice = minP,
      sellPrice = sellP,
      profit = tailNet,
      tailNet = tailNet,
      bagCount = bagCount,
      bagGain = bagGain,
      combined = combined,
      myBuyUnit = myBuyUnit,
      afterPackPnl = afterPackPnl,
      canAfford = canAfford,
      verdict = verdict,
      advice = advice,
      isRec = isRecommended and true or false,
    }
  end

  local seenQty = {}
  local function PushOpt(o)
    if not o or seenQty[o.qty] then return end
    seenQty[o.qty] = true
    table.insert(opts, o)
  end

  -- 1. Хвост до стены стакана (если Analyzer нашёл дырку)
  if deal and deal.targetIdx and deal.targetIdx > 1 then
    PushOpt(EvalUpToLevel(deal.targetIdx - 1, "Стена", true))
  end

  -- 2. Хвост до безубытка по цене закупа (для [ФЛИП], когда рынок просел ниже закупки)
  if myBuyUnit > 0 then
    local breakEven = math.ceil(myBuyUnit / 0.95)
    if minP < breakEven then
      local targetIdx = nil
      local accQty = 0
      for i = 1, #levels do
        local lv = levels[i]
        if (lv.price or 0) >= breakEven then
          targetIdx = i
          break
        end
        accQty = accQty + (lv.qty or 0)
        if accQty > 250 then break end
      end
      if targetIdx and targetIdx > 1 then
        PushOpt(EvalUpToLevel(targetIdx - 1, "До б/у", false))
      end
    end
  end

  -- 3. Быстрый выкуп только 1-го уровня стакана
  PushOpt(EvalUpToLevel(1, "Ур.1", false))

  -- 4. Если вариантов меньше 3 — проверяем 2-й и 3-й уровни (если хвост небольшой <= 120 шт)
  if #opts < 3 and #levels >= 3 then
    local o2 = EvalUpToLevel(2, "Ур.1-2", false)
    if o2 and o2.qty <= 120 then PushOpt(o2) end
  end
  if #opts < 3 and #levels >= 4 then
    local o3 = EvalUpToLevel(3, "Ур.1-3", false)
    if o3 and o3.qty <= 120 then PushOpt(o3) end
  end

  -- Оставляем максимум 3 лучших варианта, отсортированных по кол-ву
  while #opts > 3 do
    table.remove(opts)
  end
  table.sort(opts, function(a, b) return a.qty < b.qty end)

  -- Помечаем лучший (максимальный combined среди доступных по голде)
  local bestOpt = nil
  for _, o in ipairs(opts) do
    if o.canAfford and (not bestOpt or o.combined > bestOpt.combined) then
      bestOpt = o
    end
  end
  if not bestOpt then bestOpt = opts[1] end
  if bestOpt then bestOpt.isBest = true end

  return opts, bestOpt
end

-- Отрисовка кнопок хвоста во вкладке «Продажа» + обновление шапки и кнопки покупки
function H.ApplyBagTailUI(itemID, levels, bagCount, myBuyUnit, deal)
  local opts, bestOpt = H.BuildBagTailOptions(levels, bagCount, myBuyUnit, deal)
  state.bagTailOpts = opts
  state.bagSelectedTailOpt = bestOpt

  local n = #opts
  local boxW = 310
  local gap = 6
  local btnW = (n > 0) and math.floor((boxW - gap * (n - 1)) / n) or 96

  for i = 1, 3 do
    local vb = refs.buyVariantBtns and refs.buyVariantBtns[i]
    local vd = opts[i]
    if vb then
      if vd then
        vb.varData = vd
        vb.itemID = itemID
        vb.dealRef = deal
        vb:SetWidth(btnW)
        vb:ClearAllPoints()
        vb:SetPoint("TOPLEFT", refs.buyBox, "TOPLEFT", 8 + (i - 1) * (btnW + gap), -24)
        local sign = (vd.combined >= 0) and "+" or "-"
        local clr = (vd.verdict == "good") and "|cff34d399"
          or ((vd.verdict == "rescue") and "|cffffd100" or "|cffff7849")
        local star = (vd == bestOpt and vd.combined > 0) and "*" or ""
        vb:SetText(string.format("%s %d: %s%s%s%s|r", vd.tag, vd.qty, clr, sign, H.FormatShortMoney(math.abs(vd.combined)), star))
        vb:Show()
      else
        vb.varData = nil
        vb:Hide()
      end
    end
  end

  if bestOpt then
    H.ApplySelectedBagTailOpt(bestOpt)
  else
    if refs.buyHdr then
      refs.buyHdr:SetText("|cff94a3b8ВЫКУП ХВОСТА — перед твоей ценой хвоста нет|r")
    end
    if refs.buyBox then
      refs.buyBox:SetBackdropColor(0.05, 0.08, 0.11, 0.9)
      refs.buyBox:SetBackdropBorderColor(0.20, 0.28, 0.36, 0.9)
    end
    if not state.pendingPurchase then
      if refs.buyQtyInput then refs.buyQtyInput:SetText("0") end
      if refs.startBuyBtn then
        refs.startBuyBtn:SetText("Хвоста нет")
        refs.startBuyBtn:SetBackdropColor(0.14, 0.18, 0.22, 0.9)
        refs.startBuyBtn:Disable()
      end
    end
  end
  return bestOpt
end

function H.ApplySelectedBagTailOpt(vd)
  state.bagSelectedTailOpt = vd
  if not vd then return end
  H.HighlightSelectedBuyVariant(vd.qty)

  if refs.rightSummary and state.viewMode == "bag" then
    local cSign = (vd.combined >= 0) and "+" or "-"
    local cClr = (vd.verdict == "good") and "|cff4ade80"
      or ((vd.verdict == "rescue") and "|cffffd100" or "|cffff6b6b")
    local vWord = (vd.verdict == "good") and "ВЫГОДНО"
      or ((vd.verdict == "rescue") and "СПАСАЕТ ПАЧКУ" or "НЕВЫГОДНО")
    local buyInfo = (vd.myBuyUnit and vd.myBuyUnit > 0)
      and string.format("Твой закуп: %s/шт", NS.FormatMoneyPlain(vd.myBuyUnit))
      or "Фарм/дроп"
    local dTag = state.bagLastDemandTag or ""
    refs.rightSummary:SetText(string.format(
      "Спрос: %s | %s\nХвост: |cffffffff%d шт|r за %s -> новая цена %s\nИтог с твоими %d шт: %s%s%s (%s)|r",
      dTag,
      buyInfo,
      vd.qty,
      NS.FormatMoney(vd.cost),
      NS.FormatMoney(vd.sellPrice),
      vd.bagCount or 0,
      cClr, cSign, NS.FormatMoneyPlain(math.abs(vd.combined)), vWord
    ))
  end

  if refs.buyHdr then
    local sign = (vd.combined >= 0) and "+" or "-"
    local effStr = sign .. NS.FormatMoneyPlain(math.abs(vd.combined))
    if vd.verdict == "good" then
      refs.buyHdr:SetText(string.format("|cff34d399ВЫКУП ХВОСТА — ВЫГОДНО (%s)|r", effStr))
    elseif vd.verdict == "rescue" then
      refs.buyHdr:SetText(string.format("|cffffd100ХВОСТ СПАСАЕТ ПАЧКУ (%s)|r", effStr))
    else
      refs.buyHdr:SetText(string.format("|cffff7849ВЫКУП ХВОСТА — НЕВЫГОДНО (%s)|r", effStr))
    end
  end

  if refs.buyBox then
    if vd.verdict == "good" then
      refs.buyBox:SetBackdropColor(0.05, 0.14, 0.10, 0.92)
      refs.buyBox:SetBackdropBorderColor(0.16, 0.56, 0.38, 0.95)
    elseif vd.verdict == "rescue" then
      refs.buyBox:SetBackdropColor(0.14, 0.12, 0.05, 0.92)
      refs.buyBox:SetBackdropBorderColor(0.62, 0.48, 0.16, 0.95)
    else
      refs.buyBox:SetBackdropColor(0.14, 0.07, 0.07, 0.92)
      refs.buyBox:SetBackdropBorderColor(0.55, 0.22, 0.22, 0.95)
    end
  end

  if not state.pendingPurchase then
    if refs.buyQtyInput then refs.buyQtyInput:SetText(tostring(vd.qty)) end
    if refs.startBuyBtn then
      refs.startBuyBtn:SetText(string.format("Хвост %d шт (%s)", vd.qty, H.FormatShortMoney(vd.cost)))
      if vd.verdict == "good" then
        refs.startBuyBtn:SetBackdropColor(0.08, 0.48, 0.30, 1.0)
      elseif vd.verdict == "rescue" then
        refs.startBuyBtn:SetBackdropColor(0.48, 0.36, 0.08, 1.0)
      else
        refs.startBuyBtn:SetBackdropColor(0.42, 0.16, 0.16, 1.0)
      end
      local canClick = state.isAHOpen and vd.qty > 0 and (GetMoney() >= (vd.minPrice or 1))
      refs.startBuyBtn:SetEnabled(canClick)
    end
  end
end

-- Показ подробного тултипа-подсказки по выкупу хвоста
function H.ShowBagTailTooltip(owner, vd, itemID)
  if not vd then return end
  GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
  GameTooltip:ClearLines()

  local titleClrR, titleClrG, titleClrB = 0.2, 0.95, 0.55
  local vBadge = "[ВЫГОДНО]"
  if vd.verdict == "rescue" then
    titleClrR, titleClrG, titleClrB = 1.0, 0.82, 0.25
    vBadge = "[СПАСАЕТ ПАЧКУ]"
  elseif vd.verdict == "bad" then
    titleClrR, titleClrG, titleClrB = 1.0, 0.42, 0.42
    vBadge = "[НЕВЫГОДНО]"
  end

  GameTooltip:AddLine(string.format("Выкуп хвоста (%s • %d шт) %s", vd.tag or "Хвост", vd.qty, vBadge), titleClrR, titleClrG, titleClrB)
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine(
    string.format("Выкупить уровни 1–%d:", vd.levelIdx or 1),
    string.format("%d шт за %s", vd.qty, NS.FormatMoneyPlain(vd.cost)),
    0.85, 0.88, 0.92, 1.0, 0.85, 0.25
  )
  GameTooltip:AddDoubleLine(
    "Новая цена продажи:",
    string.format("%s (вместо %s)", NS.FormatMoneyPlain(vd.sellPrice), NS.FormatMoneyPlain(vd.minPrice)),
    0.85, 0.88, 0.92, 0.35, 0.88, 1.0
  )

  local tSign = (vd.tailNet >= 0) and "+" or "-"
  GameTooltip:AddDoubleLine(
    "Чистый профит самого хвоста (после 5%):",
    tSign .. NS.FormatMoneyPlain(math.abs(vd.tailNet)),
    0.85, 0.88, 0.92,
    vd.tailNet >= 0 and 0.25 or 1.0, vd.tailNet >= 0 and 0.95 or 0.45, vd.tailNet >= 0 and 0.55 or 0.45
  )
  if (vd.bagCount or 0) > 0 then
    GameTooltip:AddDoubleLine(
      string.format("Прибавка к твоим %d шт в сумке:", vd.bagCount),
      "+" .. NS.FormatMoneyPlain(vd.bagGain or 0),
      0.85, 0.88, 0.92, 0.35, 0.92, 0.72
    )
  end
  local cSign = (vd.combined >= 0) and "+" or "-"
  GameTooltip:AddDoubleLine(
    "ОБЩИЙ ЭФФЕКТ ВЫКУПА:",
    cSign .. NS.FormatMoneyPlain(math.abs(vd.combined)),
    1.0, 1.0, 1.0, titleClrR, titleClrG, titleClrB
  )

  if vd.afterPackPnl ~= nil and vd.myBuyUnit and vd.myBuyUnit > 0 then
    local pSign = (vd.afterPackPnl >= 0) and "+" or "-"
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(
      string.format("Итог всей пачки (%d шт) от закупа %s:", (vd.bagCount or 0) + vd.qty, NS.FormatMoneyPlain(vd.myBuyUnit)),
      pSign .. NS.FormatMoneyPlain(math.abs(vd.afterPackPnl)),
      0.75, 0.82, 0.90,
      vd.afterPackPnl >= 0 and 0.30 or 1.0, vd.afterPackPnl >= 0 and 0.95 or 0.45, vd.afterPackPnl >= 0 and 0.55 or 0.45
    )
  end

  if itemID then
    local dep2 = H.CalcDepositSafe(itemID, 1, (vd.bagCount or 0) + vd.qty)
    local dep8 = H.CalcDepositSafe(itemID, 2, (vd.bagCount or 0) + vd.qty)
    GameTooltip:AddDoubleLine(
      "Депозит на всю пачку (2ч / 8ч):",
      string.format("%s / %s", NS.FormatMoneyPlain(dep2), NS.FormatMoneyPlain(dep8)),
      0.70, 0.78, 0.86, 1.0, 0.82, 0.35
    )
  end

  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(vd.advice or "", titleClrR, titleClrG, titleClrB, true)
  GameTooltip:AddLine("После выкупа стакан обновится сам, и новая цена подставится в «Выставить из сумки»!", 0.60, 0.78, 0.90, true)
  GameTooltip:Show()
end

function H.HighlightSelectedBuyVariant(selectedQty)
  if not refs.buyVariantBtns then return end
  for _, vb in ipairs(refs.buyVariantBtns) do
    if vb:IsShown() and vb.varData then
      if vb.varData.qty == selectedQty then
        vb:SetBackdropColor(0.0, 0.42, 0.52, 1.0)
        vb:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
      else
        vb:SetBackdropColor(0.08, 0.14, 0.16, 1.0)
        vb:SetBackdropBorderColor(0.22, 0.34, 0.40, 1.0)
      end
    end
  end
end

function H.UpdateBuyVariantButtons(itemID, deal, defaultQty)
  if not refs.buyVariantBtns then return end
  local variants = {}
  if deal and deal.steps and #deal.steps > 0 then
    if #deal.steps >= 3 then
      table.insert(variants, deal.steps[1])
      table.insert(variants, deal.steps[2])
      table.insert(variants, deal.steps[#deal.steps])
    elseif #deal.steps == 2 then
      table.insert(variants, deal.steps[1])
      table.insert(variants, deal.steps[2])
    else
      local st = deal.steps[1]
      if deal.buyQty >= 4 then
        local halfQty = math.floor(deal.buyQty / 2)
        local halfCost = halfQty * deal.firstPrice
        local halfGross = deal.sellPrice * halfQty
        local halfProf = (halfGross - math.floor(halfGross * 0.05)) - halfCost
        table.insert(variants, {
          levelIdx = 1,
          qty = halfQty,
          cost = halfCost,
          profit = halfProf,
          nextSellPrice = deal.sellPrice,
          stopHereProfit = halfProf,
          isHalf = true,
        })
      end
      table.insert(variants, st)
    end
  end

  local n = #variants
  local boxW = 310
  local gap = 6
  local btnW = (n > 0) and math.floor((boxW - gap * (n - 1)) / n) or 96

  for i = 1, 3 do
    local vb = refs.buyVariantBtns[i]
    local vd = variants[i]
    if vb then
      if vd then
        vb.varData = vd
        vb.itemID = itemID
        vb.dealRef = deal
        vb:SetWidth(btnW)
        vb:ClearAllPoints()
        vb:SetPoint("TOPLEFT", refs.buyBox, "TOPLEFT", 8 + (i - 1) * (btnW + gap), -24)
        local isRec = (vd.qty == deal.buyQty)
        local lbl = string.format("%d шт: +%s%s", vd.qty, H.FormatShortMoney(vd.profit), isRec and "*" or "")
        vb:SetText(lbl)
        vb:Show()
      else
        vb.varData = nil
        vb:Hide()
      end
    end
  end
  H.HighlightSelectedBuyVariant(defaultQty)
end

-- Отрисовка правой панели (живой стакан + покупка + продажа; а в режиме «Итоги» — сводка прибыли!)
function UI.RefreshRightPanel()
  if not refs.rightTitle then return end
  H.UpdateMoneyDisplay()

  -- Переключаем видимость блоков правой панели в зависимости от активной вкладки
  local inStats = (state.viewMode == "stats")
  local inBag = (state.viewMode == "bag")
  local inActive = (state.viewMode == "active")
  if refs.statsPeriodBar then
    if inStats then refs.statsPeriodBar:Show() else refs.statsPeriodBar:Hide() end
  end
  if refs.statsChart then
    if inStats then refs.statsChart:Show() else refs.statsChart:Hide() end
  end
  if refs.activeCancelBox then
    if inActive then refs.activeCancelBox:Show() else refs.activeCancelBox:Hide() end
  end
  if refs.rightSummary and refs.rightPanel then
    refs.rightSummary:ClearAllPoints()
    local sumY = inStats and -398 or -186
    refs.rightSummary:SetPoint("TOPLEFT", refs.rightPanel, "TOPLEFT", 10, sumY)
    refs.rightSummary:SetPoint("TOPRIGHT", refs.rightPanel, "TOPRIGHT", -10, sumY)
  end
  if refs.buyBox then
    if inStats or inBag then refs.buyBox:Hide() else refs.buyBox:Show() end
    if not inBag then
      refs.buyBox:SetBackdropColor(0.05, 0.12, 0.10, 0.9)
      refs.buyBox:SetBackdropBorderColor(0.15, 0.45, 0.35, 0.9)
      if refs.buyHdr then
        refs.buyHdr:SetText("|cff34d399ПОКУПКА|r")
      end
      if refs.startBuyBtn and not state.pendingPurchase then
        refs.startBuyBtn:SetText("1. Купить")
        refs.startBuyBtn:SetBackdropColor(0.08, 0.45, 0.30, 1.0)
      end
    end
  end
  if refs.sellBox then
    if inStats or inActive then
      refs.sellBox:Hide()
    else
      refs.sellBox:ClearAllPoints()
      if inBag then
        refs.sellBox:SetPoint("TOPLEFT", refs.rightPanel, "TOPLEFT", 8, -252)
        refs.sellBox:SetPoint("TOPRIGHT", refs.rightPanel, "TOPRIGHT", -8, -252)
      else
        -- Привязываем строго к низу buyBox, чтобы sellBox НИКОГДА не наезжал на ПОКУПКУ!
        refs.sellBox:SetPoint("TOPLEFT", refs.buyBox, "BOTTOMLEFT", 0, -6)
        refs.sellBox:SetPoint("TOPRIGHT", refs.buyBox, "BOTTOMRIGHT", 0, -6)
      end
      refs.sellBox:Show()
    end
  end
  if refs.goToBuyBtn then
    if state.viewMode == "demand" and state.selectedItemID then
      refs.goToBuyBtn:Show()
    else
      refs.goToBuyBtn:Hide()
    end
  end
  if refs.watchToggleBtn and (inStats or inActive) then
    refs.watchToggleBtn:Hide()
  end
  if refs.actionMsg then
    if inStats then refs.actionMsg:Hide() else refs.actionMsg:Show() end
  end

  if inActive then
    if refs.bookHdr then refs.bookHdr:SetText("Живой стакан твоего лота:") end
    local lot = state.selectedOwnedLot
    if not lot then
      refs.rightIcon:SetTexture(133784)
      refs.rightTitle:SetText("Выбери свой лот слева")
      refs.rightSummary:SetText("Нажми «Проверить перебития», чтобы увидеть кто тебя перебил,\nвыгодно ли выкупить хвост перед собой или снять и переставить лот.")
      for i = 1, #levelLabels do levelLabels[i]:SetText("") end
      H.UpdateBuyVariantButtons(nil, nil, 0)
      if refs.buyQtyInput then refs.buyQtyInput:SetText("0") end
      if refs.startBuyBtn then refs.startBuyBtn:Disable() end
      if refs.activeLotInfo then refs.activeLotInfo:SetText("Лот не выбран") end
      if refs.cancelLotBtn then refs.cancelLotBtn:Disable() end
      if refs.fillTailBtn then refs.fillTailBtn:Disable() end
      refs.openWoWBtn:Disable()
      refs.refreshOneBtn:Disable()
      return
    end

    local icon = (lot.id and lot.id > 0 and GetItemIconSafe and GetItemIconSafe(lot.id)) or 134400
    refs.rightIcon:SetTexture(icon)
    refs.rightTitle:SetText(lot.name or ("Предмет #" .. tostring(lot.id)))
    refs.openWoWBtn:Enable()
    refs.refreshOneBtn:Enable()

    local scanned = state.scannedData[lot.id] or state.bagScannedData[lot.id]
    local levels = (scanned and scanned.levels) or {}
    local buyUnit = H.GetKnownBuyPrice(lot.id)
    local dur = (state.db and state.db.sellDuration) or 2
    local cDep = lot.dep or H.EstimateLostDeposit(lot.id, lot.qty)
    local rDep = H.CalcDepositSafe(lot.id, dur, lot.qty)
    local b7, b7c = 0, 0
    if NS.Stats and NS.Stats.ItemBurnedDeposits and state.db and state.db.ledger then
      b7, b7c = NS.Stats.ItemBurnedDeposits(state.db.ledger, lot.id, 7)
    end
    local an = NS.ActiveDeals and NS.ActiveDeals.AnalyzeLot(lot, levels, buyUnit, cDep, rDep, b7, b7c)

    for i = 1, #levelLabels do
      local lv = levels[i]
      if lv then
        local tag = ""
        local color = "|cffb0bac9"
        if lot.status == 0 and lv.price < (lot.price or 0) then
          color = "|cffff7849"
          tag = "  <- ПЕРЕБИЛ"
        elseif lv.isOwner or lv.price == (lot.price or 0) then
          color = "|cffffd100"
          tag = "  (ТВОЙ)"
        end
        levelLabels[i]:SetText(string.format("%s%d.  %3d шт  x  %s%s|r", color, i, lv.qty, NS.FormatMoneyPlain(lv.price), tag))
      else
        levelLabels[i]:SetText("")
      end
    end

    local sumLines = {}
    if an and an.lines then
      for idx = 1, math.min(3, #an.lines) do
        table.insert(sumLines, an.lines[idx])
      end
    end
    refs.rightSummary:SetText(table.concat(sumLines, "\n"))

    local timeStr = (lot.status == 0 and NS.ActiveDeals and NS.ActiveDeals.FormatActiveTimeLeft and select(1, NS.ActiveDeals.FormatActiveTimeLeft(lot)))
      or (NS.ActiveDeals and NS.ActiveDeals.FormatTimeLeft(lot.timeLeftSeconds, lot.timeLeft))
      or "—"
    if refs.activeLotInfo then
      if lot.status == 1 then
        local tStr = (an and an.mailTimerText) or "почта"
        local cStr = (an and an.mailClock) and (" (" .. (lot.mailEtaApprox and "~" or "") .. an.mailClock .. ")") or ""
        refs.activeLotInfo:SetText(string.format("|cff34d399КУПЛЕНО: %d шт x %s • Почта: %s%s|r", lot.qty or 1, NS.FormatMoneyPlain(lot.price or 0), tStr, cStr))
      else
        local multiTag = (lot.lotCount and lot.lotCount > 1) and string.format(" (%d лот.)", lot.lotCount) or ""
        refs.activeLotInfo:SetText(string.format("Лот: |cffffffff%d шт|r%s x %s (%s) • Деп: |cffff8a65-%s|r", lot.qty or 1, multiTag, NS.FormatMoneyPlain(lot.price or 0), timeStr, NS.FormatMoneyPlain(cDep)))
      end
    end
    if refs.cancelLotBtn then
      local remLots = (lot.auctionIDs and #lot.auctionIDs) or (lot.auctionID and 1 or 0)
      if lot.status == 0 and remLots > 1 then
        refs.cancelLotBtn:SetText(string.format("Снять лот (1 из %d)", remLots))
      else
        refs.cancelLotBtn:SetText("Снять лот (Отмена)")
      end
      -- Предупреждение о залоге (мягко, без блокировки — игрок всегда может снять свой лот!)
      local minP = (an and an.minPrice) or (levels[1] and levels[1].price) or 0
      local isOneCopper = H.IsFlatOneCopperItem(lot.id)
      local canCancel, cancelWhy = true, nil
      if isOneCopper then
        canCancel = true
        cancelWhy = "Залог всего 1 медь — можно снимать свободно."
      elseif lot.status == 0 and NS.RiskGuard and NS.RiskGuard.CanCancelLot then
        canCancel, cancelWhy = NS.RiskGuard.CanCancelLot(lot, minP, state.db)
      end
      refs.cancelLotBtn._cancelHint = cancelWhy
      local allowClick = (lot.status == 0 and remLots > 0 and state.isAHOpen)
      refs.cancelLotBtn:SetEnabled(allowClick)
      if not allowClick then
        refs.cancelLotBtn:SetBackdropColor(0.18, 0.20, 0.24, 0.9)
      elseif canCancel then
        refs.cancelLotBtn:SetBackdropColor(0.55, 0.16, 0.16, 1.0)
      else
        refs.cancelLotBtn:SetBackdropColor(0.48, 0.30, 0.10, 1.0)
      end
    end
    local tailQty = (an and an.itemsAhead) or 0
    if refs.fillTailBtn then
      if lot.status == 0 and tailQty > 0 then
        refs.fillTailBtn:SetText(string.format("Хвост: %d шт", tailQty))
        refs.fillTailBtn:Enable()
      else
        refs.fillTailBtn:SetText("Хвоста нет")
        refs.fillTailBtn:Disable()
      end
    end

    H.UpdateBuyVariantButtons(nil, nil, 0)
    if not state.pendingPurchase then
      if lot.status == 0 and tailQty > 0 then
        refs.buyQtyInput:SetText(tostring(tailQty))
        if refs.startBuyBtn then
          refs.startBuyBtn:SetText(string.format("Выкупить хвост (%d)", tailQty))
          refs.startBuyBtn:SetEnabled(state.isAHOpen and GetMoney() >= (an.minPrice or 1))
        end
      else
        refs.buyQtyInput:SetText("0")
        if refs.startBuyBtn then
          refs.startBuyBtn:SetText("Хвоста нет")
          refs.startBuyBtn:Disable()
        end
      end
    end
    return
  end

  if inStats then
    local model = state.statsData
    local t = model and model.totals or {
      boughtTotal = 0, flipSoldTotal = 0, flipCostTotal = 0,
      flipEarned = 0, flipWasted = 0, flipNetPnl = 0, flipCount = 0,
      farmSoldTotal = 0, farmQty = 0, farmCount = 0, postDeposits = 0,
      burnedDeposits = 0, burnedCount = 0, realFlipNetPnl = 0,
    }
    local dg = model and model.digest or {}
    local pLabel = (state.statsDays == "today" and "сегодня (с 06:00)")
      or (state.statsDays == 1 and "за 24 часа")
      or (state.statsDays == 7 and "за 7 дней")
      or "за всё время"
    refs.rightIcon:SetTexture(133784) -- иконка золотых монет
    refs.rightTitle:SetText("Итоги " .. pLabel)
    refs.openWoWBtn:Disable()
    refs.refreshOneBtn:Disable()
    if refs.bookHdr then refs.bookHdr:SetText("Сводка по журналу GapScanner:") end

    -- Блок 4: 3 карточки Панели дисциплины сверху («Заморожено», «Сожжено депов сегодня», «Сделок / PnL дня»)
    H.RefreshDisciplineState()
    if refs.digestCard1 and not NS.RiskGuard then
      refs.digestCard1.hdr:SetText("|cff34d399ЛУЧШИЙ ФЛИП (" .. pLabel .. "):|r")
      if dg.bestFlip then
        refs.digestCard1.val:SetText(string.format(
          "|cffffffff%s|r  |cff4ade80+%s|r",
          dg.bestFlip.name or "?", NS.FormatMoneyPlain(dg.bestFlip.pnl or 0)
        ))
      else
        refs.digestCard1.val:SetText("|cff94a3b8Пока нет плюсовых флипов|r")
      end
    end
    if refs.digestCard2 and not NS.RiskGuard then
      refs.digestCard2.hdr:SetText("|cff38bdf8ТОП-ТОВАР ПО ПРИБЫЛИ:|r")
      if dg.topItemName and (dg.topItemPnl or 0) > 0 then
        refs.digestCard2.val:SetText(string.format(
          "|cffffffff%s|r  |cff38bdf8+%s|r",
          dg.topItemName, NS.FormatMoneyPlain(dg.topItemPnl)
        ))
      else
        refs.digestCard2.val:SetText("|cff94a3b8Копим статистику сделок...|r")
      end
    end
    if refs.digestCard3 and not NS.RiskGuard then
      refs.digestCard3.hdr:SetText("|cffc084fcВИНРЕЙТ И ПОТЕРИ:|r")
      local wrTxt = string.format("|cffffffff%d%%|r (%d/%d в +)", dg.winRatePct or 0, dg.winCount or 0, dg.totalFlips or 0)
      local worstTxt = ""
      if dg.worstFlip then
        worstTxt = string.format(" • |cffff6b6b-%s|r", NS.FormatMoneyPlain(math.abs(dg.worstFlip.pnl or 0)))
      elseif (t.burnedDeposits or 0) > 0 then
        worstTxt = string.format(" • Деп: |cffff8a65-%s|r", NS.FormatMoneyPlain(t.burnedDeposits))
      end
      refs.digestCard3.val:SetText(wrTxt .. worstTxt)
    end

    -- Рендерим динамический столбчатый график
    if refs.statsChart and state.db and state.db.ledger then
      local cMode = refs.statsChart.chartMode or "hours"
      local buckets = NS.Stats.BuildChartBuckets(state.db.ledger, cMode, H.GetKnownBuyPrice)
      refs.statsChart:Render(buckets)
    end

    local realNet = t.realFlipNetPnl or t.flipNetPnl
    local netClr = realNet >= 0 and "|cff34d399+" or "|cffff5555-"
    local totalAll = realNet + t.farmSoldTotal
    local allClr = totalAll >= 0 and "|cff34d399+" or "|cffff5555-"

    local lines = {
      string.format("|cffffd100--- ФЛИПЫ (%d продаж) ---|r", t.flipCount),
      string.format("  Закуплено: %s  |  Плюс: |cff34d399+%s|r", NS.FormatMoneyPlain(t.boughtTotal), NS.FormatMoneyPlain(t.flipEarned)),
      string.format("  Потеряно зря (минус): |cffff5555-%s|r", NS.FormatMoneyPlain(t.flipWasted)),
      string.format("  Сгорело депозитов (%d): |cffff8a65-%s|r", t.burnedCount or 0, NS.FormatMoneyPlain(t.burnedDeposits or 0)),
      string.format("  РЕАЛЬНЫЙ итог флипов: %s%s|r", netClr, NS.FormatMoneyPlain(math.abs(realNet))),
      string.format("|cff38bdf8--- ФАРМ И ДРОП (%d продаж • %d шт) ---|r", t.farmCount, t.farmQty),
      string.format("  Продано с фарма: |cff38bdf8+%s|r", NS.FormatMoneyPlain(t.farmSoldTotal)),
      string.format("|cffffffffОБЩИЙ ПРИТОК: %s%s|r", allClr, NS.FormatMoneyPlain(math.abs(totalAll))),
    }
    for i = 1, #levelLabels do
      levelLabels[i]:SetText(lines[i] or "")
    end

    local sr = state.selectedStatRow
    if sr then
      local dt = date("%d.%m %H:%M", sr.ts or 0)
      if sr.isFlip then
        local pClr = sr.pnl >= 0 and "|cff34d399+" or "|cffff5555-"
        refs.rightSummary:SetText(string.format(
          "|cffffd100Выбранная сделка (%s):|r\n%s (%d шт)\nКупил: %s/шт -> Продал: %s/шт\nИтог: %s%s|r (выручка %s)",
          dt, sr.name, sr.qty,
          NS.FormatMoneyPlain(sr.buyUnit),
          NS.FormatMoneyPlain(sr.sellUnit),
          pClr, NS.FormatMoneyPlain(math.abs(sr.pnl)),
          NS.FormatMoneyPlain(sr.sellTotal)
        ))
      else
        refs.rightSummary:SetText(string.format(
          "|cff38bdf8Продажа с фарма (%s):|r\n%s (%d шт)\nЧистая цена: %s/шт\nЧистая выручка: |cff38bdf8+%s|r",
          dt, sr.name, sr.qty,
          NS.FormatMoneyPlain(sr.sellUnit),
          NS.FormatMoneyPlain(sr.sellTotal)
        ))
      end
    else
      refs.rightSummary:SetText("Кликни на заголовок [-]/[+] слева, чтобы свернуть или развернуть список.\nСгоревшие депозиты от отмен и истёкших лотов вычитаются автоматически!")
    end
    return
  end

  if refs.bookHdr then refs.bookHdr:SetText("Живой стакан (первые 8 уровней):") end

  local itemID = state.selectedItemID
  local entry = nil
  if itemID then
    if state.viewMode == "bag" then
      entry = state.bagScannedData[itemID] or state.scannedData[itemID]
    else
      entry = state.scannedData[itemID] or state.bagScannedData[itemID]
    end
  end
  if not entry then
    refs.rightIcon:SetTexture(134400)
    refs.rightTitle:SetText("Выбери строку слева")
    refs.rightSummary:SetText("Здесь появится живой стакан товара, расчёт прибыли и кнопки покупки / выставления.")
    for i = 1, #levelLabels do
      levelLabels[i]:SetText("")
    end
    H.UpdateBuyVariantButtons(nil, nil, 0)
    refs.buyQtyInput:SetText("0")
    refs.startBuyBtn:Disable()
    refs.sellBagText:SetText("В сумке: 0 шт")
    refs.sellPriceInput:SetText("")
    refs.sellPostBtn:Disable()
    if refs.sellDepositLine then refs.sellDepositLine:SetText("") end
    refs.openWoWBtn:Disable()
    refs.refreshOneBtn:Disable()
    if refs.watchToggleBtn then
      refs.watchToggleBtn:Hide()
      refs.watchToggleBtn:Disable()
    end
    return
  end

  local deal = NS.Analyzer.AnalyzeOrderBook(entry.levels, H.BuildItemAnalyzeConfig(entry.item, nil, inBag))
  local levels = entry.levels or {}

  local icon = GetItemIconSafe and GetItemIconSafe(itemID)
  refs.rightIcon:SetTexture(icon or 134400)
  refs.rightTitle:SetText(entry.item.name)
  refs.openWoWBtn:Enable()
  refs.refreshOneBtn:Enable()

  -- Отрисовка первых 8 уровней стакана
  for i = 1, #levelLabels do
    local lv = levels[i]
    if lv then
      local tag = ""
      local color = "|cffb0bac9"
      if lv.isOwner then
        color = "|cffffa500"
        tag = "  (ТВОЙ)"
      elseif deal and i < deal.targetIdx then
        color = "|cff34d399"
        tag = "  <- БРАТЬ"
      elseif deal and i == deal.targetIdx then
        color = "|cff38bdf8"
        tag = "  <- СТЕНА"
      end
      levelLabels[i]:SetText(string.format(
        "%s%d.  %3d шт  x  %s%s|r",
        color, i, lv.qty, NS.FormatMoneyPlain(lv.price), tag
      ))
    else
      levelLabels[i]:SetText("")
    end
  end

  -- Сводка и покупка (с реальным спросом Forever-EU: шт/день, % выкупа и понятная оценка скорости!)
  local spd = entry.item.spd or 0
  local rate = entry.item.rate or 0
  local lots = entry.item.lots or 0
  local demandTag
  if spd > 0 then
    local label, color
    if spd >= 1000 and rate >= 55 then
      label, color = "ХИТ", "|cff34d399"
    elseif spd >= 250 and rate >= 40 then
      label, color = "НОРМ", "|cff38bdf8"
    elseif spd >= 80 and rate >= 25 then
      label, color = "СРЕД", "|cfffbbf24"
    else
      label, color = "ТУХЛ", "|cffff7849"
    end
    demandTag = string.format("%s%s (%s шт/д • %d%%)|r", color, label, H.FormatCompactSpd(spd), rate)
  elseif entry.item.cat == "crates" or lots >= 80 then
    demandTag = "|cff34d399Высокий|r"
  elseif lots >= 30 then
    demandTag = "|cfffbbf24Средний|r"
  else
    demandTag = "|cffff7849Низкий (может висеть)|r"
  end

  local cash = GetMoney()
  local bagCount = (GetItemCountSafe and GetItemCountSafe(itemID, false)) or 0
  if inBag then
    state.bagLastDemandTag = demandTag
    local myBuyUnit = H.GetKnownBuyPrice(itemID) or 0
    local minP = levels[1] and levels[1].price or 0
    local buyLine = (myBuyUnit > 0)
      and string.format("\nТвоя закупка: |cffffd100%s|r  •  В плюс (+5%%): |cff34d399%s|r", NS.FormatMoneyPlain(myBuyUnit), NS.FormatMoneyPlain(math.ceil((myBuyUnit * 1.05) / 0.95)))
      or "\n|cff94a3b8Закупка не записана (фарм или старый лот).|r"
    refs.rightSummary:SetText(string.format(
      "Спрос: %s\nМин. цена на рынке сейчас: %s (уровней: %d)%s",
      demandTag, NS.FormatMoney(minP), #levels, buyLine
    ))
  elseif deal then
    local canAffordAll = (cash >= deal.totalCost)
    local cashNote = ""
    if not canAffordAll and deal.firstPrice > 0 then
      local affordable = math.floor(cash / deal.firstPrice)
      cashNote = string.format(" | |cffff6b6bхватит на %d шт|r", affordable)
    end
    local limitNote = ""
    if deal.autoLimited and deal.safeCap then
      limitNote = string.format(" |cff94a3b8(лимит %d, сумка %d)|r", deal.safeCap, bagCount)
    end
    local avgBuyU = (deal.buyQty and deal.buyQty > 0) and math.floor((deal.totalCost or 0) / deal.buyQty + 0.5) or (deal.firstPrice or 0)
    local fairP, fairSrc, overP, isHighP, isLowP, isWarmP = H.EvalHighsRisk(itemID, entry.item, avgBuyU)
    local fairNote = ""
    if fairP and fairP > 0 then
      local sgn = (overP >= 0) and "+" or ""
      local srcTag = fairSrc and (" • " .. fairSrc) or ""
      if isHighP then
        fairNote = string.format("\n|cffff7849ПИК (+%.0f%% к ср. %s%s)! Опасно — легко задавят вниз!|r", overP, NS.FormatMoneyPlain(fairP), srcTag)
      elseif isWarmP then
        fairNote = string.format("\n|cfffbbf24Выше средней (+%.0f%% к %s%s) — бери аккуратным объёмом|r", overP, NS.FormatMoneyPlain(fairP), srcTag)
      elseif isLowP then
        fairNote = string.format("\n|cff34d399ОТЛИЧНЫЙ ЗАХОД (%.0f%% к ср. %s%s) — ниже рынка!|r", overP, NS.FormatMoneyPlain(fairP), srcTag)
      else
        fairNote = string.format("\n|cff94a3b8Средняя рынка: %s (%s%.0f%% — норма%s)%s|r", NS.FormatMoneyPlain(fairP), sgn, overP, srcTag, limitNote)
      end
    elseif limitNote ~= "" then
      fairNote = "\n" .. limitNote
    end
    local marginTag = H.FormatMarginText(deal.marginPct or ((deal.sellPrice and deal.sellPrice > 0) and (deal.profitPerUnit / (deal.sellPrice * 0.95)) or 0))
    refs.rightSummary:SetText(string.format(
      "Спрос: %s%s\nВыкупить: |cffffffff%d шт|r на %s | Стена: %s\nЧистый плюс: |cff34d399+%s/шт|r • %s (Итого: |cff4ade80+%s|r)%s",
      demandTag,
      cashNote,
      deal.buyQty,
      NS.FormatMoney(deal.totalCost),
      NS.FormatMoney(deal.sellPrice),
      NS.FormatMoneyPlain(deal.profitPerUnit),
      marginTag,
      NS.FormatMoneyPlain(deal.totalProfit),
      fairNote
    ))
    local defaultQty = deal.buyQty
    if not canAffordAll and deal.firstPrice > 0 then
      defaultQty = math.max(1, math.min(deal.buyQty, math.floor(cash / deal.firstPrice)))
    end
    H.UpdateBuyVariantButtons(itemID, deal, defaultQty)
    if not state.pendingPurchase then
      refs.buyQtyInput:SetText(tostring(defaultQty))
      refs.startBuyBtn:SetEnabled(cash >= deal.firstPrice and defaultQty > 0)
      H.UpdateManualBuyQtyWarning()
    end
  else
    local minP = levels[1] and levels[1].price or 0
    local rej = state.rejectedGaps and state.rejectedGaps[itemID]
    local rejNote = (rej and rej.reason) and ("\n|cffff7849Отклонено: " .. rej.reason .. "|r") or ""
    refs.rightSummary:SetText(string.format(
      "|cffffb347По текущим фильтрам дырки уже нет.|r\nМин. цена сейчас: %s (уровней: %d)%s",
      NS.FormatMoney(minP), #levels, rejNote
    ))
    H.UpdateBuyVariantButtons(nil, nil, 0)
    if not state.pendingPurchase then
      refs.buyQtyInput:SetText(levels[1] and tostring(levels[1].qty) or "0")
      refs.startBuyBtn:SetEnabled(minP > 0 and cash >= minP and not (levels[1] and levels[1].isOwner))
      H.UpdateManualBuyQtyWarning()
    end
  end

  -- Блок продажи из сумки
  refs.sellBagText:SetText(string.format("В сумке сейчас: |cffffffff%d шт|r", bagCount))

  local suggestedSellCopper = (deal and deal.sellPrice) or (levels[1] and levels[1].price) or 0
  if inBag then
    local smartP = H.PickSmartBagSellPrice(itemID, levels, H.GetKnownBuyPrice(itemID), deal)
    if smartP and smartP > 0 then
      suggestedSellCopper = smartP
    end
  end

  -- Авто-срок выставления (подсказка, не запрет: 1c ящики/задания -> 24ч, остальные -> 8ч; при смене товара пересчитывается, ручные кнопки 2ч/8ч/24ч работают всегда!)
  if state.lastDurItemID ~= itemID then
    state.lastDurItemID = itemID
    state.userTouchedDuration = false
  end
  if not state.userTouchedDuration then
    local calcQ = (bagCount > 0 and bagCount) or (deal and deal.buyQty) or 1
    local buyU = H.GetKnownBuyPrice(itemID)
    local expProf = nil
    if suggestedSellCopper > 0 then
      local g = suggestedSellCopper * calcQ
      local net = g - math.floor(g * 0.05)
      expProf = buyU and (net - buyU * calcQ) or net
      if expProf <= 0 then expProf = nil end
    end
    local autoDur = H.RecommendDuration2or8(itemID, calcQ, expProf, entry.item) or 2
    if state.db.sellDuration ~= autoDur then
      state.db.sellDuration = autoDur
      H.UpdateDurationButtonsVisual()
    end
  end
  if refs.sellQtyInput then
    if bagCount <= 0 then
      refs.sellQtyInput:SetText("0")
      state.lastSellQtyItemID = itemID
    elseif state.lastSellQtyItemID ~= itemID then
      refs.sellQtyInput:SetText(tostring(bagCount))
      state.lastSellQtyItemID = itemID
    else
      local curQ = tonumber(refs.sellQtyInput:GetText())
      if not curQ or curQ <= 0 or curQ > bagCount then
        refs.sellQtyInput:SetText(tostring(bagCount))
      end
    end
  end
  local activePostQty = H.GetSelectedSellQty(itemID)
  if suggestedSellCopper > 0 then
    -- В поле цены показываем в серебре с сотыми (например 13.00 = 13s 00c)
    refs.sellPriceInput:SetText(string.format("%.2f", suggestedSellCopper / 100))
  else
    refs.sellPriceInput:SetText("")
  end
  refs.sellPostBtn:SetEnabled(bagCount > 0 and suggestedSellCopper > 0)
  if refs.sellProfitBtn then refs.sellProfitBtn:SetEnabled(bagCount > 0) end
  if refs.sellQty10Btn then refs.sellQty10Btn:SetEnabled(bagCount > 0) end
  if refs.sellQty20Btn then refs.sellQty20Btn:SetEnabled(bagCount > 0) end
  if refs.sellQtyAllBtn then refs.sellQtyAllBtn:SetEnabled(bagCount > 0) end
  if refs.watchToggleBtn then
    local isW = state.db and state.db.watchlist and state.db.watchlist[itemID]
    refs.watchToggleBtn:SetText(isW and "[*] Скальп" or "[ ] В Скальп")
    refs.watchToggleBtn:SetBackdropColor(isW and 0.36 or 0.12, isW and 0.28 or 0.16, isW and 0.08 or 0.22, 1.0)
    refs.watchToggleBtn:Show()
    refs.watchToggleBtn:Enable()
  end
  H.UpdateSellDepositLine(itemID, (activePostQty > 0 and activePostQty) or (deal and deal.buyQty) or 1, deal and deal.totalProfit or nil)
end

-- Построить список товаров из выбранных категорий (+ A5 мягкий фильтр жизнеспособности и приоритет ликвидных сверху!)
function H.BuildSelectedItemList()
  local cfg = H.GetCurrentConfig()
  local skipCheap = state.db.skipCheap and true or false
  local onlyHot = state.db.onlyHot and true or false

  local list = {}
  local skipped = 0
  local seen = {}
  local verifiedOnly = (state.gapsChipMode == "verified")
  for _, cat in ipairs(NS.Catalog.Categories) do
    if verifiedOnly or state.db.categories[cat.key] then
      for _, it in ipairs(cat.items) do
        if not seen[it.id] then
          seen[it.id] = true
          local inVerified = (not verifiedOnly) or (state.db.watchlist and state.db.watchlist[it.id] and true or false)
          local stopped = (NS.RiskGuard and NS.RiskGuard.IsStopped) and NS.RiskGuard.IsStopped(state.db, it.id) or false
          local notViable = not H.IsViableItem(it, cfg.minProfitCopper)
          local tooCheap = skipCheap and ((H.GetEffectiveRefPrice(it) or 0) > 0 and (H.GetEffectiveRefPrice(it) or 0) < 50)
          if (not inVerified) or stopped or ((not verifiedOnly) and ((onlyHot and not H.IsHotItem(it)) or notViable or tooCheap)) then
            skipped = skipped + 1
          else
            table.insert(list, it)
          end
        end
      end
    end
  end

  -- Сортируем очередь: сначала самые ходовые и дорогие товары (спрос * цена), чтобы топ-дырки находились за первые 15-20 сек!
  table.sort(list, function(a, b)
    local ha = H.IsHotItem(a) and 1 or 0
    local hb = H.IsHotItem(b) and 1 or 0
    if ha ~= hb then return ha > hb end
    local sa = ((a.spd or 0) > 0 and (a.spd * (a.rate or 50)) or ((a.lots or 10) * 100)) + (a.cat == "crates" and 500000 or 0)
    local sb = ((b.spd or 0) > 0 and (b.spd * (b.rate or 50)) or ((b.lots or 10) * 100)) + (b.cat == "crates" and 500000 or 0)
    if sa ~= sb then
      return sa > sb
    end
    return a.id < b.id
  end)

  return list, skipped
end

function H.UpdatePresetButtonsVisual()
  local cur = tonumber(state.db.minProfitSilver) or 5
  for silver, btn in pairs(profitPresetBtns) do
    if math.abs(cur - silver) < 0.01 then
      btn:SetBackdropColor(0.0, 0.45, 0.55, 1.0)
      btn:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    else
      btn:SetBackdropColor(0.12, 0.15, 0.20, 1.0)
      btn:SetBackdropBorderColor(0.25, 0.30, 0.38, 1.0)
    end
  end
end

function H.UpdateDurationButtonsVisual()
  local dur = state.db.sellDuration or 2
  local map = { [1] = refs.dur2hBtn, [2] = refs.dur8hBtn, [3] = refs.dur24hBtn }
  for d, btn in pairs(map) do
    if btn then
      if d == dur then
        btn:SetBackdropColor(0.0, 0.45, 0.55, 1.0)
        btn:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
      else
        btn:SetBackdropColor(0.12, 0.15, 0.20, 1.0)
        btn:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
      end
    end
  end
end

function H.StartFullScan()
  if not state.isAHOpen then
    H.SetStatus("Сначала подойди к аукционисту и открой аукцион!", 1.0, 0.4, 0.4)
    return
  end
  H.RefreshDisciplineState()

  state.viewMode = "gaps"
  state.sortKey = "smart"
  state.sortDesc = true
  state.autoPausedForBuy = false
  H.CancelPendingPurchase(true)
  local list, skipped = H.BuildSelectedItemList()
  if #list == 0 then
    H.SetStatus("Под выбранные категории и «Без мелочи» товаров нет (сними галочку «Без мелочи» или выбери категории).", 1.0, 0.7, 0.2)
    return
  end

  wipe(state.scannedData)
  wipe(state.deals)
  state.selectedItemID = nil
  UI.RefreshDealList()
  UI.RefreshRightPanel()

  refs.scanBtn:SetText("Стоп")
  refs.scanBtn:SetBackdropColor(0.65, 0.18, 0.18, 1.0)
  if refs.pauseBtn then
    refs.pauseBtn:SetText("Пауза")
    refs.pauseBtn:Show()
  end

  local totalCount = #list
  local skipNote = skipped > 0 and string.format(" (пропущено мелочи: %d)", skipped) or ""
  H.SetStatus(string.format("Сканирую 0 / %d%s...", totalCount, skipNote), 0.3, 0.85, 1.0)

  NS.Scanner.StartBatch(
    list,
    function(item, levels)
      state.scannedData[item.id] = { item = item, levels = levels }
      H.RecordPriceHistory(item.id, levels)
      H.RebuildDealsAndRefresh()
    end,
    function(idx, total, item)
      if not NS.Scanner.IsPaused() then
        H.SetStatus(string.format("Сканирую %d / %d: %s  (дырок: %d)%s", idx, total, item.name, #state.deals, skipNote), 0.3, 0.85, 1.0)
        if NS.Match3 and NS.Match3.SetScanStatus then
          NS.Match3.SetScanStatus(string.format("Скан: %d / %d  •  Дырок: %d", idx, total, #state.deals))
        end
      end
    end,
    function(stopped)
      state.autoPausedForBuy = false
      refs.scanBtn:SetText("Сканировать")
      refs.scanBtn:SetBackdropColor(0.0, 0.50, 0.62, 1.0)
      if refs.pauseBtn then refs.pauseBtn:Hide() end
      if stopped then
        H.SetStatus(string.format("Остановлено • Найдено дырок: %d", #state.deals), 1.0, 0.8, 0.3)
        if NS.Match3 and NS.Match3.SetScanStatus then
          NS.Match3.SetScanStatus(string.format("Скан остановлен • Дырок: %d", #state.deals))
        end
      else
        local addedNote = ""
        if state.db and state.db.autoFeedScalpFromScan ~= false and NS.Sniper and NS.Sniper.MergeFromScan and #state.deals > 0 then
          local wMax = (state.db and tonumber(state.db.watchlistMax)) or 25
          local addedCnt, totW = NS.Sniper.MergeFromScan(state.db, state.deals, wMax, 5)
          if refs.updateSniperVisualFn then refs.updateSniperVisualFn() end
          if addedCnt > 0 then
            addedNote = string.format(" • В «Скальпинг» +%d (всего %d)", addedCnt, totW)
          end
        end
        H.SetStatus(string.format("Готово! Проверено %d товаров%s • Найдено дырок: %d%s", totalCount, skipNote, #state.deals, addedNote), 0.2, 0.9, 0.55)
        if NS.Match3 and NS.Match3.SetScanStatus then
          NS.Match3.SetScanStatus(string.format("|cff34d399Скан готов! Найдено дырок: %d|r", #state.deals))
        end
      end
    end
  )
end

-- Сканирование товаров из твоей сумки (обычный клик = только купленное с аука; Shift+клик = всё биржевое, включая фарм)
function H.StartBagScan(includeAllFarm)
  if not state.isAHOpen then
    H.SetStatus("Сначала подойди к аукционисту и открой аукцион!", 1.0, 0.4, 0.4)
    return
  end

  H.CancelPendingPurchase(true)
  local list = {}
  local seen = {}
  local metaById = {}
  for _, cat in ipairs(NS.Catalog.Categories) do
    for _, it in ipairs(cat.items) do
      metaById[it.id] = it
    end
  end

  for bag = 0, (NUM_BAG_SLOTS or 4) do
    local slots = GetContainerNumSlotsSafe(bag) or 0
    for slot = 1, slots do
      local id = GetContainerItemIDSafe(bag, slot)
      if id and not seen[id] then
        local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
        local status = C_AuctionHouse.GetItemCommodityStatus and C_AuctionHouse.GetItemCommodityStatus(loc)
        local isSellValid = (not C_AuctionHouse.IsSellItemValid) or C_AuctionHouse.IsSellItemValid(loc, false)
        local _, _, _, _, _, classID = (GetItemInfoInstantSafe and GetItemInfoInstantSafe(id)) or nil
        local isQuestItem = (classID == (Enum and Enum.ItemClass and Enum.ItemClass.Questitem or 12))
        local buyPrice = H.GetKnownBuyPrice(id)
        local meta = metaById[id]
        local nm = (meta and meta.name) or ((C_Item and C_Item.GetItemNameByID) and C_Item.GetItemNameByID(id)) or (GetItemInfo and GetItemInfo(id)) or ("Предмет #" .. id)
        local isVendor = H.IsVendorPurchasedItem(id, nm)
        -- Показываем только продаваемое на ауке: купленное с аука (при Shift+клик — ещё и фарм, БЕЗ вендорного и квестового!)
        if isSellValid and status == Enum.ItemCommodityStatus.Commodity and (buyPrice or (includeAllFarm and not isVendor and not isQuestItem)) then
          seen[id] = true
          table.insert(list, {
            id = id,
            name = nm,
            cat = "bag",
            ref = (meta and meta.ref) or 0,
            lots = (meta and meta.lots) or 0,
            spd = (meta and meta.spd) or 0,
            rate = (meta and meta.rate) or 0,
          })
        end
      end
    end
  end

  if #list == 0 then
    if includeAllFarm then
      H.SetStatus("В рюкзаке нет биржевых товаров для выставления.", 1.0, 0.7, 0.2)
    else
      H.SetStatus("В рюкзаке нет купленных на аукционе товаров — нажми «Скан: Всё (+фарм)», чтобы продать добычу.", 1.0, 0.7, 0.2)
    end
    return
  end

  state.viewMode = "bag"
  state.sortKey = "profit"
  state.sortDesc = true
  wipe(state.bagScannedData)
  wipe(state.deals)
  wipe(state.postAllSkippedIds)
  state.pendingPostConfirm = nil
  state.selectedItemID = nil
  UI.RefreshDealList()
  UI.RefreshRightPanel()

  if refs.sellStopBtn then refs.sellStopBtn:Show() end
  if refs.updatePostAllBtnFn then refs.updatePostAllBtnFn() end
  H.SetStatus(string.format("Проверяю живые цены для %d товаров из рюкзака...", #list), 0.3, 0.85, 1.0)

  NS.Scanner.StartBatch(
    list,
    function(item, levels)
      state.bagScannedData[item.id] = { item = item, levels = levels }
      H.RecordPriceHistory(item.id, levels)
      H.RebuildDealsAndRefresh()
    end,
    function(idx, total, item)
      H.SetStatus(string.format("Рюкзак %d / %d: %s", idx, total, item.name), 0.3, 0.85, 1.0)
    end,
    function(stopped)
      if refs.sellStopBtn then refs.sellStopBtn:Hide() end
      if #state.deals > 0 and not state.selectedItemID then
        state.selectedItemID = state.deals[1].item.id
        UI.RefreshDealList()
        UI.RefreshRightPanel()
      end
      if refs.updatePostAllBtnFn then refs.updatePostAllBtnFn() end
      local q, sk = H.BuildPostAllQueue()
      local skipInfo = (sk.loss + sk.dep) > 0 and string.format(" (пропущено невыгодных: %d)", sk.loss + sk.dep) or ""
      H.SetStatus(string.format("Рюкзак готов! Выгодных к выставлению: %d%s. Жми «Выставить все» справа сверху!", #q, skipInfo), 0.2, 0.9, 0.55)
    end
  )
end

function H.RefreshSelectedSingle()
  local itemID = state.selectedItemID
  local entry = nil
  if itemID then
    if state.viewMode == "bag" then
      entry = state.bagScannedData[itemID] or state.scannedData[itemID]
    else
      entry = state.scannedData[itemID] or state.bagScannedData[itemID]
    end
  end
  local targetItem = entry and entry.item or nil
  if not targetItem and state.viewMode == "active" and state.selectedOwnedLot and state.selectedOwnedLot.id then
    local lot = state.selectedOwnedLot
    targetItem = { id = lot.id, name = lot.name or ("Предмет #" .. lot.id), cat = "active" }
  elseif not targetItem and itemID then
    H.EnsureCatalogMaps()
    targetItem = { id = itemID, name = (idToNameCache and idToNameCache[itemID]) or ("Предмет #" .. itemID), cat = state.viewMode or "gaps" }
  end
  if not targetItem then
    H.SetActionMsg("Сначала выбери товар слева.", 1.0, 0.7, 0.3)
    return
  end
  if not state.isAHOpen then
    H.SetActionMsg("Открой аукцион у аукциониста!", 1.0, 0.4, 0.4)
    return
  end

  H.CancelPendingPurchase(true)
  if refs.refreshOneBtn then
    refs.refreshOneBtn:SetText("...")
    refs.refreshOneBtn:Disable()
  end
  H.SetActionMsg("Обновляю живой стакан...", 0.3, 0.85, 1.0)
  NS.Scanner.ScanSingle(targetItem, function(item, levels)
    H.RecordPriceHistory(item.id, levels)
    if state.viewMode == "bag" or state.bagScannedData[item.id] then
      state.bagScannedData[item.id] = { item = item, levels = levels }
    end
    if state.viewMode ~= "bag" or state.scannedData[item.id] then
      state.scannedData[item.id] = { item = item, levels = levels }
    end
    if refs.refreshOneBtn then
      refs.refreshOneBtn:SetText("Обновить")
      refs.refreshOneBtn:Enable()
    end
    H.RebuildDealsAndRefresh()
    local minP = (levels and levels[1] and levels[1].price) or 0
    local ts = date("%H:%M:%S")
    local msg = string.format("Обновлено в %s • мин: %s (уровней: %d)", ts, NS.FormatMoneyPlain(minP), levels and #levels or 0)
    H.SetActionMsg(msg, 0.2, 0.95, 0.55)
    H.SetStatus(item.name .. " — " .. msg, 0.2, 0.95, 0.55)
  end)
end

-- Помощник для создания стилизованной кнопки
function H.CreateFlatButton(parent, width, height, text, bgR, bgG, bgB)
  local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
  btn:SetSize(width, height)
  btn:SetBackdrop(BACKDROP_MAIN)
  btn:SetBackdropColor(bgR or 0.14, bgG or 0.18, bgB or 0.24, 1.0)
  btn:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
  btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  btn.label:SetPoint("CENTER")
  btn.label:SetText(text or "")
  btn.SetText = function(self, t) self.label:SetText(t) end

  local origEnable = btn.Enable
  local origDisable = btn.Disable
  local origSetEnabled = btn.SetEnabled
  btn.Enable = function(self) origEnable(self); self:SetAlpha(1.0) end
  btn.Disable = function(self) origDisable(self); self:SetAlpha(0.42) end
  btn.SetEnabled = function(self, en)
    origSetEnabled(self, en)
    self:SetAlpha(en and 1.0 or 0.42)
  end

  btn:SetScript("OnEnter", function(self)
    if self:IsEnabled() then
      self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    end
  end)
  btn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
  end)
  return btn
end

function H.CreateInputBox(parent, width, height, initialText)
  local eb = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
  eb:SetSize(width, height)
  eb:SetAutoFocus(false)
  eb:SetFontObject(GameFontHighlightSmall)
  eb:SetJustifyH("CENTER")
  eb:SetBackdrop(BACKDROP_MAIN)
  eb:SetBackdropColor(0.04, 0.06, 0.09, 1.0)
  eb:SetBackdropBorderColor(0.25, 0.32, 0.42, 1.0)
  eb:SetText(initialText or "")
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  return eb
end

-- Подсветка закладки GapScanner внизу стандартного аукциона
function H.UpdateToggleTabVisual()
  if not toggleBtn then return end
  if mainFrame and mainFrame:IsShown() then
    toggleBtn:SetBackdropColor(0.06, 0.24, 0.34, 0.98)
    toggleBtn:SetBackdropBorderColor(0.0, 0.90, 1.0, 1.0)
    toggleBtn:SetText("|cff00e5ffGapScanner|r")
  else
    toggleBtn:SetBackdropColor(0.08, 0.11, 0.16, 0.96)
    toggleBtn:SetBackdropBorderColor(0.28, 0.42, 0.56, 0.95)
    toggleBtn:SetText("|cff94e2ffGapScanner|r")
  end
end

-- Скрываем стандартное окно аукциона визуально (НЕ через :Hide(), чтобы сервер не разорвал сессию AH!),
-- полностью замещая его окном GapScanner (как в TSM)
function H.HideBlizzardAH()
  if not (AuctionHouseFrame and state.isAHOpen) then return end
  if not state.ahHiddenByGS then
    state.ahSavedPoints = {}
    local okN, numPts = pcall(AuctionHouseFrame.GetNumPoints, AuctionHouseFrame)
    if okN and numPts and numPts > 0 then
      for i = 1, numPts do
        local okP, p, rel, rp, x, y = pcall(AuctionHouseFrame.GetPoint, AuctionHouseFrame, i)
        if okP and p then
          table.insert(state.ahSavedPoints, { p, rel, rp, x, y })
        end
      end
    end
    state.ahHiddenByGS = true
    pcall(AuctionHouseFrame.SetAlpha, AuctionHouseFrame, 0)
    pcall(AuctionHouseFrame.ClearAllPoints, AuctionHouseFrame)
    pcall(AuctionHouseFrame.SetPoint, AuctionHouseFrame, "TOPLEFT", UIParent, "BOTTOMRIGHT", 5000, -5000)
  end
end

-- Возвращаем стандартное окно аукциона на его законное место (откат по кнопке «WoW AH» или при закрытии)
function H.RestoreBlizzardAH()
  if not AuctionHouseFrame then
    state.ahHiddenByGS = false
    return
  end
  if state.ahHiddenByGS then
    state.ahHiddenByGS = false
    pcall(AuctionHouseFrame.SetAlpha, AuctionHouseFrame, 1)
    pcall(AuctionHouseFrame.ClearAllPoints, AuctionHouseFrame)
    if state.ahSavedPoints and #state.ahSavedPoints > 0 then
      for _, pt in ipairs(state.ahSavedPoints) do
        pcall(AuctionHouseFrame.SetPoint, AuctionHouseFrame, pt[1], pt[2], pt[3], pt[4], pt[5])
      end
    else
      pcall(AuctionHouseFrame.SetPoint, AuctionHouseFrame, "TOPLEFT", UIParent, "TOPLEFT", 16, -116)
    end
    if state.isAHOpen then
      H.AnchorToggleTabToAH()
      if C_Timer and C_Timer.After then
        C_Timer.After(0.10, H.AnchorToggleTabToAH)
      end
    end
  end
end

-- Прижимаем кнопку GapScanner к правому нижнему углу оригинального аукциона (чтобы не накладываться на вкладки слева)
function H.AnchorToggleTabToAH()
  if not toggleBtn then return end
  if state.ahHiddenByGS then return end
  if AuctionHouseFrame and AuctionHouseFrame:IsShown() then
    toggleBtn:SetParent(AuctionHouseFrame)
    toggleBtn:SetFrameStrata("HIGH")
    toggleBtn:SetFrameLevel((AuctionHouseFrame:GetFrameLevel() or 10) + 20)
    toggleBtn:ClearAllPoints()
    toggleBtn:SetPoint("TOPRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", -10, 2)
    toggleBtn:Show()
    H.UpdateToggleTabVisual()
  else
    toggleBtn:Hide()
  end
end

-- Быстрый живой просмотр любого предмета (из строки поиска или Shift+Click из сумки/чата)
function H.QuickInspectItem(itemID, itemName)
  if not itemID or itemID <= 0 then return end
  H.EnsureCatalogMaps()
  local catItem = (idToItemCache and idToItemCache[itemID])
  local nm = (catItem and catItem.name) or itemName
    or ((C_Item and C_Item.GetItemNameByID) and select(2, pcall(C_Item.GetItemNameByID, itemID)))
    or ("Предмет #" .. tostring(itemID))
  local targetItem = catItem or { id = itemID, name = nm, cat = "search", spd = 0, rate = 0, ref = 0 }

  -- Если открыта вкладка без правой товарной панели (Профессии/Ящики/Алхимия/Для лока/Тренды/Итоги/Мои лоты) — мягко переключаемся на Скупку
  if state.viewMode == "profs" or state.viewMode == "crates" or state.viewMode == "alchemy" or state.viewMode == "lockchem" or state.viewMode == "trends" or state.viewMode == "stats" or state.viewMode == "active" then
    if SwitchPage then SwitchPage("gaps") end
  end

  if refs.searchDropdown then refs.searchDropdown:Hide() end
  if refs.quickSearchInput then
    refs.quickSearchInput:SetText(nm)
    refs.quickSearchInput:ClearFocus()
  end

  state.selectedItemID = itemID
  if not state.scannedData[itemID] then
    state.scannedData[itemID] = { item = targetItem, levels = {} }
  end
  UI.RefreshDealList()
  UI.RefreshRightPanel()

  if not state.isAHOpen then
    H.SetStatus("Открой аукцион у аукциониста, чтобы загрузить живые цены для «" .. nm .. "»!", 1.0, 0.72, 0.30)
    return
  end

  H.SetStatus("Ищу живой стакан для «" .. nm .. "»...", 0.3, 0.85, 1.0)
  NS.Scanner.ScanSingle(targetItem, function(item, levels)
    state.scannedData[item.id] = { item = item, levels = levels }
    if state.viewMode == "bag" then
      state.bagScannedData[item.id] = { item = item, levels = levels }
    end
    H.RecordPriceHistory(item.id, levels)
    state.selectedItemID = item.id
    H.RebuildDealsAndRefresh()
    local minP = (levels and levels[1] and levels[1].price) or 0
    if #levels > 0 then
      H.SetStatus(string.format("Найдено: %s — мин. %s (уровней: %d). Справа можно купить или добавить в Снайпер!", item.name, NS.FormatMoneyPlain(minP), #levels), 0.2, 0.95, 0.55)
    else
      H.SetStatus(string.format("«%s» сейчас нет на аукционе (0 лотов).", item.name), 1.0, 0.75, 0.35)
    end
  end)
end

-- Быстрый полный скан ТОЛЬКО накопительного списка «Снайпера»
function H.StartSniperBatchScan()
  if not state.isAHOpen then
    H.SetStatus("Открой аукцион у аукциониста, чтобы просканировать список «Снайпера»!", 1.0, 0.45, 0.45)
    return
  end
  H.EnsureCatalogMaps()
  local ids = (NS.Sniper and NS.Sniper.GetOrderedIds) and NS.Sniper.GetOrderedIds(state.db) or {}
  if #ids == 0 then
    H.SetStatus("Список «Снайпера» пуст! Покупай профитные лоты или добавь кнопками сверху.", 1.0, 0.75, 0.30)
    return
  end
  local list = {}
  for _, iid in ipairs(ids) do
    local rec = state.db.watchlist and state.db.watchlist[iid]
    local savedNm = (type(rec) == "table" and rec.name and rec.name ~= "") and rec.name or nil
    local it = (idToItemCache and idToItemCache[iid]) or { id = iid, name = savedNm or ("Предмет #" .. tostring(iid)), cat = "sniper" }
    table.insert(list, it)
  end
  if refs.sniperScanAllBtn then
    refs.sniperScanAllBtn:SetText("Стоп")
    refs.sniperScanAllBtn:SetBackdropColor(0.65, 0.18, 0.18, 1.0)
  end
  H.SetStatus(string.format("Снайпер: быстро сканирую %d твоих товаров...", #list), 1.0, 0.85, 0.25)
  NS.Scanner.StartBatch(
    list,
    function(item, levels)
      state.scannedData[item.id] = { item = item, levels = levels }
      H.RecordPriceHistory(item.id, levels)
      if state.viewMode == "sniper" or state.viewMode == "gaps" then
        H.RebuildDealsAndRefresh()
      end
    end,
    function(idx, total, item)
      H.SetStatus(string.format("Снайпер-скан %d / %d: %s...", idx, total, item.name), 1.0, 0.85, 0.25)
    end,
    function()
      if refs.sniperScanAllBtn then
        refs.sniperScanAllBtn:SetText("Скан списка")
        refs.sniperScanAllBtn:SetBackdropColor(0.0, 0.48, 0.56, 1.0)
      end
      if state.viewMode == "sniper" then
        H.RebuildDealsAndRefresh()
      end
      H.SetStatus("Скан списка «Снайпера» завершён! Зелёные «ДЫРКА!» подняты на самый верх.", 0.2, 0.95, 0.55)
    end
  )
end

-- Безопасный перехват Shift+Click по предмету (из сумки, чата, банка) для поиска и добавления в Снайпер!
if hooksecurefunc and ChatEdit_InsertLink then
  hooksecurefunc("ChatEdit_InsertLink", function(link)
    if not (mainFrame and mainFrame:IsShown()) then return end
    if ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() then return end
    if not (NS.Sniper and NS.Sniper.ParseItemLink) then return end
    local iid, nm = NS.Sniper.ParseItemLink(link)
    if not iid then return end

    if refs.sniperAddInput and refs.sniperAddInput:HasFocus() then
      H.EnsureDB()
      NS.Sniper.Add(state.db, iid, nm, false)
      refs.sniperAddInput:SetText("")
      refs.sniperAddInput:ClearFocus()
      if refs.updateSniperVisualFn then refs.updateSniperVisualFn() end
      if state.viewMode == "sniper" then H.RebuildDealsAndRefresh() end
      H.QuickInspectItem(iid, nm)
      H.SetActionMsg("Добавлено в «Снайпер» [*] через Shift+клик!", 1.0, 0.85, 0.25)
    else
      H.QuickInspectItem(iid, nm)
    end
  end)
end

local function BuildMainUI()
  if mainFrame then return end

  -- Аккуратная закладка внизу оригинального окна аукциона (как у TSM / Auctionator — не захламляет экран!)
  toggleBtn = H.CreateFlatButton(AuctionHouseFrame or UIParent, 106, 26, "|cff00e5ffGapScanner|r", 0.08, 0.11, 0.16)
  toggleBtn:SetFrameStrata("HIGH")
  toggleBtn:SetScript("OnClick", function()
    if mainFrame:IsShown() then
      mainFrame:Hide()
      H.RestoreBlizzardAH()
    else
      H.HideBlizzardAH()
      mainFrame:Show()
      H.UpdateMoneyDisplay()
    end
    H.UpdateToggleTabVisual()
  end)
  toggleBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.95, 1.0, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("GapScanner v0.3", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("Нажми, чтобы открыть или свернуть окно GapScanner.", 0.9, 0.9, 0.9)
    GameTooltip:Show()
  end)
  toggleBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
    H.UpdateToggleTabVisual()
  end)
  toggleBtn:Hide()

  -- Главное окно (Strata HIGH, чтобы диалоги подтверждения Blizzard были ПОВЕРХ окна!)
  mainFrame = CreateFrame("Frame", "GapScannerMainFrame", UIParent, "BackdropTemplate")
  local initW = math.max(1000, math.min(1560, tonumber(state.db.winWidth) or 1040))
  local initH = math.max(640, math.min(960, tonumber(state.db.winHeight) or 666))
  mainFrame:SetSize(initW, initH)
  mainFrame:SetPoint("CENTER", 0, 10)
  mainFrame:SetFrameStrata("HIGH")
  mainFrame:SetBackdrop(BACKDROP_MAIN)
  mainFrame:SetBackdropColor(0.05, 0.07, 0.10, 0.96)
  mainFrame:SetBackdropBorderColor(0.0, 0.72, 0.88, 0.9)
  mainFrame:SetMovable(true)
  mainFrame:SetResizable(true)
  if mainFrame.SetResizeBounds then
    mainFrame:SetResizeBounds(1000, 640, 1560, 960)
  elseif mainFrame.SetMinResize then
    mainFrame:SetMinResize(1000, 640)
    mainFrame:SetMaxResize(1560, 960)
  end
  mainFrame:EnableMouse(true)
  mainFrame:RegisterForDrag("LeftButton")
  mainFrame:SetScript("OnDragStart", mainFrame.StartMoving)
  mainFrame:SetScript("OnDragStop", mainFrame.StopMovingOrSizing)
  mainFrame:SetScript("OnSizeChanged", function(_, w, h)
    state.db.winWidth = math.floor(w + 0.5)
    state.db.winHeight = math.floor(h + 0.5)
    H.ApplyLeftTableLayout(w)
  end)
  mainFrame:SetScript("OnHide", function()
    if refs.searchDropdown then refs.searchDropdown:Hide() end
    if NS.Calculator and NS.Calculator.Hide then
      NS.Calculator.Hide()
    end
    if NS.Match3 and NS.Match3.Hide then
      NS.Match3.Hide()
    end
    if NS.Professions and NS.Professions.HideModal then
      NS.Professions.HideModal()
    end
    if NS.Crates and NS.Crates.CancelPending then
      NS.Crates.CancelPending()
    end
    if NS.Alchemy and NS.Alchemy.CancelPending then
      NS.Alchemy.CancelPending()
    end
    if NS.Sniper and NS.Sniper.HideModals then
      NS.Sniper.HideModals()
    end
    if state.isAHOpen and state.ahHiddenByGS then
      H.RestoreBlizzardAH()
    end
    H.UpdateToggleTabVisual()
  end)
  mainFrame:SetScript("OnShow", function()
    if state.isAHOpen then
      H.HideBlizzardAH()
    end
    H.UpdateToggleTabVisual()
  end)
  mainFrame:SetClampedToScreen(true)
  mainFrame:Hide()

  -- Заголовок
  local headerBg = mainFrame:CreateTexture(nil, "BACKGROUND")
  headerBg:SetPoint("TOPLEFT", 1, -1)
  headerBg:SetPoint("TOPRIGHT", -1, -1)
  headerBg:SetHeight(34)
  headerBg:SetColorTexture(0.08, 0.12, 0.17, 1.0)

  local title = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  refs.titleText = title
  title:SetPoint("LEFT", headerBg, "LEFT", 12, 0)
  title:SetText("|cff00e5ffGapScanner|r  |cff94a3b8— Скупка|r")

  -- Обычный поиск предметов прямо в шапке (работает по названию и по Shift+Click из сумки или чата!)
  local quickSearchInput = H.CreateInputBox(mainFrame, 168, 22, "")
  refs.quickSearchInput = quickSearchInput
  quickSearchInput:SetPoint("LEFT", headerBg, "LEFT", 242, 0)
  quickSearchInput:SetJustifyH("LEFT")
  quickSearchInput:SetTextInsets(6, 6, 0, 0)

  local searchPh = quickSearchInput:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  searchPh:SetPoint("LEFT", 6, 0)
  searchPh:SetText("Поиск (Shift+клик)...")
  quickSearchInput:SetScript("OnTextChanged", function(self)
    local t = self:GetText() or ""
    if t == "" then searchPh:Show() else searchPh:Hide() end
  end)

  -- Выпадающий список совпадений под строкой поиска
  local searchDropdown = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.searchDropdown = searchDropdown
  searchDropdown:SetPoint("TOPLEFT", quickSearchInput, "BOTTOMLEFT", 0, -2)
  searchDropdown:SetWidth(270)
  searchDropdown:SetHeight(24)
  searchDropdown:SetFrameStrata("DIALOG")
  searchDropdown:SetBackdrop(BACKDROP_MAIN)
  searchDropdown:SetBackdropColor(0.05, 0.08, 0.12, 0.98)
  searchDropdown:SetBackdropBorderColor(0.0, 0.85, 1.0, 0.95)
  searchDropdown:Hide()
  local searchDropRows = {}

  local function RunHeaderSearch()
    local q = quickSearchInput:GetText() or ""
    if q == "" then
      searchDropdown:Hide()
      return
    end
    local hits = (NS.Sniper and NS.Sniper.SearchItems)
      and NS.Sniper.SearchItems(q, state.scannedData, state.bagScannedData, state.db)
      or {}
    if #hits == 0 then
      searchDropdown:Hide()
      H.SetStatus("Не найдено «" .. q .. "» — попробуй Shift+клик по предмету из сумки или чата!", 1.0, 0.72, 0.30)
      return
    end
    if #hits == 1 or hits[1].score == 100 then
      searchDropdown:Hide()
      H.QuickInspectItem(hits[1].id, hits[1].name)
      return
    end
    -- Показываем выпадающий список до 10 вариантов
    local maxN = math.min(10, #hits)
    local rH = 22
    searchDropdown:SetHeight(maxN * rH + 6)
    for i = 1, math.max(maxN, #searchDropRows) do
      local r = searchDropRows[i]
      local h = hits[i]
      if h and i <= maxN then
        if not r then
          r = CreateFrame("Button", nil, searchDropdown, "BackdropTemplate")
          r:SetHeight(rH - 1)
          r:SetBackdrop(BACKDROP_MAIN)
          r.icon = r:CreateTexture(nil, "ARTWORK")
          r.icon:SetSize(15, 15)
          r.icon:SetPoint("LEFT", 4, 0)
          r.txt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
          r.txt:SetPoint("LEFT", r.icon, "RIGHT", 5, 0)
          r.txt:SetPoint("RIGHT", -6, 0)
          r.txt:SetJustifyH("LEFT")
          r.txt:SetWordWrap(false)
          r:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0) end)
          r:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0.16, 0.22, 0.30, 0.6) end)
          r:SetScript("OnClick", function(self)
            searchDropdown:Hide()
            if self._hit then
              H.QuickInspectItem(self._hit.id, self._hit.name)
            end
          end)
          searchDropRows[i] = r
        end
        r._hit = h
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", searchDropdown, "TOPLEFT", 3, -3 - (i - 1) * rH)
        r:SetPoint("TOPRIGHT", searchDropdown, "TOPRIGHT", -3, -3 - (i - 1) * rH)
        r:SetBackdropColor(0.08, 0.12, 0.18, 0.95)
        r:SetBackdropBorderColor(0.16, 0.22, 0.30, 0.6)
        local ic = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(h.id)) or (GetItemIcon and GetItemIcon(h.id)) or 134400
        r.icon:SetTexture(ic)
        r.txt:SetText(h.name)
        r:Show()
      elseif r then
        r:Hide()
      end
    end
    searchDropdown:Show()
  end

  quickSearchInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    RunHeaderSearch()
  end)
  quickSearchInput:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
    searchDropdown:Hide()
  end)

  local searchGoBtn = H.CreateFlatButton(mainFrame, 44, 22, "Найти", 0.0, 0.44, 0.54)
  searchGoBtn:SetPoint("LEFT", quickSearchInput, "RIGHT", 3, 0)
  searchGoBtn:SetScript("OnClick", RunHeaderSearch)

  local searchClrBtn = H.CreateFlatButton(mainFrame, 20, 22, "x", 0.16, 0.18, 0.24)
  searchClrBtn:SetPoint("LEFT", searchGoBtn, "RIGHT", 2, 0)
  searchClrBtn:SetScript("OnClick", function()
    quickSearchInput:SetText("")
    quickSearchInput:ClearFocus()
    searchDropdown:Hide()
  end)

  local function ApplyScale(newScale)
    local clamped = math.max(0.80, math.min(1.50, math.floor(newScale * 20 + 0.5) / 20))
    state.db.uiScale = clamped
    mainFrame:SetScale(clamped)
    if refs.scaleText then
      refs.scaleText:SetText(string.format("%d%%", math.floor(clamped * 100 + 0.5)))
    end
  end

  local closeBtn = H.CreateFlatButton(mainFrame, 24, 24, "X", 0.35, 0.12, 0.12)
  closeBtn:SetPoint("RIGHT", headerBg, "RIGHT", -6, 0)
  closeBtn:SetScript("OnClick", function()
    if state.isAHOpen and C_AuctionHouse and C_AuctionHouse.CloseAuctionHouse then
      pcall(C_AuctionHouse.CloseAuctionHouse)
    elseif AuctionHouseFrame and AuctionHouseFrame:IsShown() and HideUIPanel then
      pcall(HideUIPanel, AuctionHouseFrame)
    else
      mainFrame:Hide()
    end
  end)

  local scalePlusBtn = H.CreateFlatButton(mainFrame, 22, 22, "+", 0.14, 0.20, 0.28)
  scalePlusBtn:SetPoint("RIGHT", closeBtn, "LEFT", -8, 0)
  scalePlusBtn:SetScript("OnClick", function() ApplyScale((state.db.uiScale or 1.15) + 0.05) end)

  refs.scaleText = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.scaleText:SetPoint("RIGHT", scalePlusBtn, "LEFT", -4, 0)
  refs.scaleText:SetWidth(36)
  refs.scaleText:SetJustifyH("CENTER")

  local scaleMinusBtn = H.CreateFlatButton(mainFrame, 22, 22, "-", 0.14, 0.20, 0.28)
  scaleMinusBtn:SetPoint("RIGHT", refs.scaleText, "LEFT", -4, 0)
  scaleMinusBtn:SetScript("OnClick", function() ApplyScale((state.db.uiScale or 1.15) - 0.05) end)

  refs.moneyText = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.moneyText:SetPoint("RIGHT", scaleMinusBtn, "LEFT", -14, 0)

  -- Кнопка быстрого отката на стандартный аукцион WoW (чистая шапка без «Лимитов» и лишних меню!)
  refs.wowUiBtn = H.CreateFlatButton(mainFrame, 66, 22, "WoW AH", 0.34, 0.24, 0.10)
  refs.wowUiBtn:SetPoint("RIGHT", refs.moneyText, "LEFT", -12, 0)
  refs.wowUiBtn:SetScript("OnClick", function()
    mainFrame:Hide()
    H.RestoreBlizzardAH()
  end)
  refs.wowUiBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(1.0, 0.82, 0.25, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Откатиться на стандартный аукцион WoW", 1.0, 0.85, 0.25)
    GameTooltip:AddLine("Скрывает GapScanner и возвращает родное окно аукциона.", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("Вернуться обратно — закладкой «GapScanner» внизу аука!", 0.65, 0.85, 1.0)
    GameTooltip:Show()
  end)
  refs.wowUiBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  -- Кнопка «Спокойный режим» в шапке (возврат к лучшему широкому скану в один клик!)
  refs.calmModeBtn = H.CreateFlatButton(mainFrame, 124, 22, "Спокойный режим", 0.08, 0.46, 0.34)
  refs.calmModeBtn:SetPoint("RIGHT", refs.wowUiBtn, "LEFT", -8, 0)
  refs.calmModeBtn:SetScript("OnClick", function()
    H.ApplyCalmMode()
  end)
  refs.calmModeBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.25, 0.95, 0.65, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Спокойный режим (лучший режим 29.11)", 0.25, 0.95, 0.65)
    GameTooltip:AddLine("Широкий скан • запас 10% • бюджет 5g • до 25 шт", 1.0, 0.92, 0.45)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Применяет разом и сохраняет:", 0.85, 0.9, 0.95)
    GameTooltip:AddLine("• Профит >= 2s и запас >= 10% от цены продажи", 0.85, 0.9, 0.95)
    GameTooltip:AddLine("• Бюджет <= 5g, до 25 шт, Авто-лимит, Ходовые, Без мелочи, Без хаёв", 0.85, 0.9, 0.95)
    GameTooltip:AddLine("• 5 категорий: Ящики, Руда, Химия, Травы, Еда/Баффы", 0.85, 0.9, 0.95)
    GameTooltip:AddLine("• Авто-срок: ящики/задания (1c) -> 24ч, остальные -> 8ч", 0.85, 0.9, 0.95)
    GameTooltip:AddLine("Никаких блокировок — все решения принимаешь ты!", 0.35, 0.95, 0.60)
    GameTooltip:Show()
  end)
  refs.calmModeBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  -- Уголок растягивания РАБОЧЕЙ ОБЛАСТИ окна в правом нижнем углу (масштаб не трогает!)
  local resizeGrip = CreateFrame("Button", nil, mainFrame)
  resizeGrip:SetSize(18, 18)
  resizeGrip:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -2, 2)
  resizeGrip:SetFrameLevel(mainFrame:GetFrameLevel() + 10)
  resizeGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  resizeGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  resizeGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  resizeGrip:SetScript("OnMouseDown", function()
    mainFrame:StartSizing("BOTTOMRIGHT")
  end)
  resizeGrip:SetScript("OnMouseUp", function()
    mainFrame:StopMovingOrSizing()
    H.ApplyLeftTableLayout()
  end)
  resizeGrip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Тяни мышкой, чтобы расширить/увеличить окно", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("(масштаб шрифтов меняется кнопками - / + вверху справа)", 0.8, 0.8, 0.8)
    GameTooltip:Show()
  end)
  resizeGrip:SetScript("OnLeave", function() GameTooltip:Hide() end)

  ApplyScale(state.db.uiScale or 1.15)

  -- === Верхняя панель 1: Категории (видна на «Скупке» и «Спросе») ===
  local catBar = CreateFrame("Frame", nil, mainFrame)
  refs.catBar = catBar
  catBar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, -36)
  catBar:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, -36)
  catBar:SetHeight(56)

  local function AreAllCatsChecked()
    for _, cat in ipairs(NS.Catalog.Categories) do
      if not state.db.categories[cat.key] then return false end
    end
    return true
  end

  local btnAllCats = H.CreateFlatButton(catBar, 78, 22, "Все", 0.14, 0.22, 0.30)
  refs.btnAllCats = btnAllCats
  local function UpdateAllCatsButtonLabel()
    if AreAllCatsChecked() then
      btnAllCats:SetText("Снять все")
      btnAllCats:SetBackdropColor(0.24, 0.18, 0.24, 1.0)
    else
      btnAllCats:SetText("Все")
      btnAllCats:SetBackdropColor(0.14, 0.22, 0.30, 1.0)
    end
  end
  refs.updateAllCatsBtnFn = UpdateAllCatsButtonLabel

  for idx, cat in ipairs(NS.Catalog.Categories) do
    local col = (idx - 1) % 4
    local rowIdx = math.floor((idx - 1) / 4)
    local cx = 12 + col * 164
    local cy = -4 - rowIdx * 24

    local cb = CreateFrame("CheckButton", nil, catBar, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", catBar, "TOPLEFT", cx, cy)
    cb:SetChecked(state.db.categories[cat.key] and true or false)
    local lbl = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    lbl:SetText(string.format("%s (%d)", cat.label, #cat.items))
    cb:SetScript("OnClick", function(self)
      state.db.categories[cat.key] = self:GetChecked() and true or false
      UpdateAllCatsButtonLabel()
      H.RebuildDealsAndRefresh()
    end)
    catCheckboxes[cat.key] = cb
  end

  -- Переключатель «Все / Снять все» + A5 кнопка «Безопасный набор» (Ящики + Распыл) + B2 «Снайпер»
  btnAllCats:SetPoint("TOPRIGHT", catBar, "TOPRIGHT", -14, -4)
  btnAllCats:SetScript("OnClick", function()
    state.gapsChipMode = "all"
    local target = not AreAllCatsChecked()
    for _, cat in ipairs(NS.Catalog.Categories) do
      state.db.categories[cat.key] = target
      if catCheckboxes[cat.key] then catCheckboxes[cat.key]:SetChecked(target) end
    end
    UpdateAllCatsButtonLabel()
    H.RebuildDealsAndRefresh()
  end)
  btnAllCats:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Переключатель категорий", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("1-й клик — выбрать все категории, повторный — снять все галочки.", 0.9, 0.9, 0.9)
    GameTooltip:Show()
  end)
  btnAllCats:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)
  UpdateAllCatsButtonLabel()

  -- S3: Чипы «Проверенные» | «Безопасный набор» | «Все» в «Скупке»
  local btnSafeCats = H.CreateFlatButton(catBar, 114, 22, "Безопасный набор", 0.08, 0.36, 0.28)
  btnSafeCats:SetPoint("RIGHT", btnAllCats, "LEFT", -5, 0)
  btnSafeCats:SetScript("OnClick", function()
    state.gapsChipMode = "safe"
    local safeSet = { crates = true, ore = true, consumables = true, herbs = true, food_buffs = true }
    for _, cat in ipairs(NS.Catalog.Categories) do
      local on = safeSet[cat.key] and true or false
      state.db.categories[cat.key] = on
      if catCheckboxes[cat.key] then catCheckboxes[cat.key]:SetChecked(on) end
    end
    UpdateAllCatsButtonLabel()
    H.RebuildDealsAndRefresh()
    H.SetStatus("5 категорий широкого скана: Ящики + Руда + Химия + Травы + Еда/Баффы!", 0.25, 0.95, 0.55)
  end)
  btnSafeCats:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Набор широкого скана (5 категорий)", 0.25, 0.95, 0.55)
    GameTooltip:AddLine("Включает 5 лучших категорий: Ящики, Руда/Камни, Химия, Травы, Еда/Баффы.", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("Полный круг скана — около 150–200 товаров (3–4 минуты)!", 0.75, 0.88, 1.0)
    GameTooltip:Show()
  end)
  btnSafeCats:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  local btnVerifiedChip = H.CreateFlatButton(catBar, 88, 22, "Проверенные", 0.46, 0.30, 0.06)
  btnVerifiedChip:SetPoint("RIGHT", btnSafeCats, "LEFT", -5, 0)
  btnVerifiedChip:SetScript("OnClick", function()
    state.gapsChipMode = "verified"
    H.RebuildDealsAndRefresh()
    H.SetStatus("Чип «Проверенные»: сканирую и показываю ТОЛЬКО твой список из «Скальпа»!", 1.0, 0.85, 0.25)
  end)
  btnVerifiedChip:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(1.0, 0.85, 0.25, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Чип «Проверенные» (вотчлист)", 1.0, 0.85, 0.25)
    GameTooltip:AddLine("Ограничивает скан в «Скупке» твоими проверенными кормильцами.", 0.9, 0.9, 0.9)
    GameTooltip:Show()
  end)
  btnVerifiedChip:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  -- B2: Режим «Снайпер» по избранному вотчлисту (звёздочки) с интервалом 5..60с, звуком и миганием кнопки
  local function CountWatchlist()
    local n = 0
    if state.db and state.db.watchlist then
      for _, v in pairs(state.db.watchlist) do
        if v then n = n + 1 end
      end
    end
    return n
  end

  local function FlashToggleButton()
    if not toggleBtn then return end
    if state.sniperFlashTicker then
      state.sniperFlashTicker:Cancel()
      state.sniperFlashTicker = nil
    end
    local flashes = 0
    if C_Timer and C_Timer.NewTicker then
      state.sniperFlashTicker = C_Timer.NewTicker(0.35, function(tk)
        flashes = flashes + 1
        if not toggleBtn or flashes > 8 then
          if toggleBtn then toggleBtn:SetBackdropBorderColor(0.0, 0.85, 1.0, 1.0) end
          tk:Cancel()
          state.sniperFlashTicker = nil
          return
        end
        if flashes % 2 == 1 then
          toggleBtn:SetBackdropBorderColor(1.0, 0.85, 0.15, 1.0)
        else
          toggleBtn:SetBackdropBorderColor(0.0, 0.95, 0.55, 1.0)
        end
      end)
    end
  end

  local function UpdateSniperBtnVisual()
    local cnt = CountWatchlist()
    if refs.sniperBtn then
      if state.sniperRunning then
        refs.sniperBtn:SetText(string.format("Стоп [%d]", cnt))
        refs.sniperBtn:SetBackdropColor(0.62, 0.18, 0.18, 1.0)
      else
        refs.sniperBtn:SetText(string.format("Снайпер (%d)", cnt))
        refs.sniperBtn:SetBackdropColor(0.38, 0.26, 0.08, 1.0)
      end
    end
    if refs.sniperAutoBtn then
      if state.sniperRunning then
        if state.sniperLastLapSec then
          refs.sniperAutoBtn:SetText(string.format("Стоп (круг %dс)", state.sniperLastLapSec))
        else
          refs.sniperAutoBtn:SetText("Стоп Авто")
        end
        refs.sniperAutoBtn:SetBackdropColor(0.65, 0.18, 0.18, 1.0)
      else
        if state.sniperLastLapSec then
          refs.sniperAutoBtn:SetText(string.format("Авто (круг %dс)", state.sniperLastLapSec))
        else
          refs.sniperAutoBtn:SetText("Авто")
        end
        refs.sniperAutoBtn:SetBackdropColor(0.46, 0.30, 0.06, 1.0)
      end
    end
    if sideTabBtns and sideTabBtns.sniper and sideTabBtns.sniper.label then
      local clr = (state.viewMode == "sniper") and "|cffffffff" or "|cffffd100"
      sideTabBtns.sniper.label:SetText(string.format("%sСкальп (%d)|r", clr, cnt))
    end
  end

  local function StopSniper(silent)
    state.sniperRunning = false
    state.sniperBusy = false
    if state.sniperTicker then
      state.sniperTicker:Cancel()
      state.sniperTicker = nil
    end
    UpdateSniperBtnVisual()
    if not silent then
      H.SetStatus("Режим «Скальпинг» остановлен.", 1.0, 0.82, 0.35)
    end
  end
  refs.stopSniperFn = StopSniper
  refs.updateSniperVisualFn = UpdateSniperBtnVisual

  local function SniperTick()
    if not state.sniperRunning or not state.isAHOpen then
      StopSniper(true)
      return
    end
    if state.pendingPurchase then return end
    local nowT = (GetTime and GetTime()) or time()
    -- Страховка от зависания коллбэка ScanSingle (> 3 сек)
    if state.sniperBusy and (nowT - (state.sniperBusySince or 0)) > 3 then
      state.sniperBusy = false
    end
    if state.sniperBusy then return end
    -- scalpIntervalSec = минимальная пауза между товарами (0..5с, дефолт 0)
    local minGap = math.max(0, math.min(5, tonumber(state.db.scalpIntervalSec) or 0))
    if (nowT - (state.sniperLastDone or 0)) < minGap then return end
    if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
      local okReady, isReady = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
      if okReady and isReady == false then
        return
      end
    end
    H.EnsureCatalogMaps()
    -- Очередь по реальным покупкам (NS.Sniper.GetOrderedIds), медленные (rate < 60) идут после быстрых (п.3)
    local ordered = (NS.Sniper and NS.Sniper.GetOrderedIds) and NS.Sniper.GetOrderedIds(state.db) or {}
    local fastIds, slowIds = {}, {}
    local function PushIdBySpeed(iid)
      local stopped = NS.RiskGuard and NS.RiskGuard.IsStopped and NS.RiskGuard.IsStopped(state.db, iid)
      if stopped then return end
      local meta = idToItemCache and idToItemCache[iid]
      local rVal = (meta and tonumber(meta.rate)) or 0
      if rVal > 0 and rVal < 60 then
        table.insert(slowIds, iid)
      else
        table.insert(fastIds, iid)
      end
    end
    for _, iid in ipairs(ordered) do
      PushIdBySpeed(iid)
    end
    if (#fastIds + #slowIds) == 0 then
      local fb = {}
      for iid, on in pairs(state.db.watchlist or {}) do
        if on and type(iid) == "number" and iid > 0 then
          table.insert(fb, iid)
        end
      end
      table.sort(fb)
      for _, iid in ipairs(fb) do
        PushIdBySpeed(iid)
      end
    end
    local ids = {}
    for _, iid in ipairs(fastIds) do table.insert(ids, iid) end
    for _, iid in ipairs(slowIds) do table.insert(ids, iid) end
    if #ids == 0 then
      StopSniper(true)
      H.SetStatus("Вотчлист пуст — добавь товары в «Скальпинг»!", 1.0, 0.78, 0.30)
      return
    end
    state.sniperIdx = (state.sniperIdx % #ids) + 1
    -- Замер фактического времени полного круга между проходами idx == 1
    if state.sniperIdx == 1 then
      if (state.sniperLapStart or 0) > 0 and (state.sniperLapTicks or 0) > 0 then
        state.sniperLastLapSec = math.max(1, math.floor((nowT - state.sniperLapStart) + 0.5))
        state.sniperLapStart = nowT
        wipe(state.sniperLapDeals)
        wipe(state.sniperLapRejects)
        UpdateSniperBtnVisual()
      else
        state.sniperLapStart = nowT
      end
    end
    state.sniperLapTicks = (state.sniperLapTicks or 0) + 1
    local curIdx = state.sniperIdx
    local curTotal = #ids
    local iid = ids[curIdx]
    local it = (idToItemCache and idToItemCache[iid]) or { id = iid, name = (idToNameCache and idToNameCache[iid]) or ("Предмет #" .. iid), cat = "crates" }
    state.sniperBusy = true
    state.sniperBusySince = nowT
    NS.Scanner.ScanSingle(it, function(item, levels)
      state.sniperBusy = false
      state.sniperLastDone = (GetTime and GetTime()) or time()
      if not state.sniperRunning then return end
      state.scannedData[item.id] = { item = item, levels = levels }
      H.RecordPriceHistory(item.id, levels)
      local cfg = H.GetCurrentConfig()
      local deal, rej = NS.Analyzer.AnalyzeOrderBook(levels, H.BuildItemAnalyzeConfig(item, cfg, false))
      if rej and rej.reason then
        state.rejectedGaps[item.id] = rej
      else
        state.rejectedGaps[item.id] = nil
      end
      local lapSec = state.sniperLastLapSec or math.max(1, math.floor((((GetTime and GetTime()) or time()) - (state.sniperLapStart or nowT)) + 0.5))
      if deal and deal.profitPerUnit >= cfg.minProfitCopper then
        state.sniperLapDeals[item.id] = true
        state.sniperLapRejects[item.id] = nil
        local dCnt, rCnt, topStr = H.FormatSniperLapSummary()
        if PlaySound then
          pcall(PlaySound, (SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN) or 5274, "Master")
        end
        FlashToggleButton()
        H.SetStatus(string.format(
          "СКАЛЬП ПОЙМАЛ: %s (+%s/шт, +%s) • круг %dс • %d/%d • сделок %d • отказов %d%s",
          item.name, NS.FormatMoneyPlain(deal.profitPerUnit), NS.FormatMoneyPlain(deal.totalProfit),
          lapSec, curIdx, curTotal, dCnt, rCnt, topStr
        ), 0.25, 1.0, 0.55)
        if state.viewMode == "gaps" or state.viewMode == "sniper" then
          H.RebuildDealsAndRefresh()
        end
      else
        state.sniperLapDeals[item.id] = nil
        state.sniperLapRejects[item.id] = (rej and rej.short) or "нет дырки"
        local dCnt, rCnt, topStr = H.FormatSniperLapSummary()
        if state.viewMode == "sniper" then
          H.RebuildDealsAndRefresh()
        end
        H.SetStatus(string.format(
          "круг %dс • %d/%d • сделок %d • отказов %d%s",
          lapSec, curIdx, curTotal, dCnt, rCnt, topStr
        ), 0.85, 0.78, 0.45)
      end
    end)
  end

  local function StartSniper()
    if not state.isAHOpen then
      H.SetStatus("Открой аукцион у аукциониста, чтобы запустить «Скальпинг»!", 1.0, 0.4, 0.4)
      return
    end
    if CountWatchlist() == 0 then
      H.SetStatus("Добавь товары в вотчлист (звёздочка или «Живой ТОП-25»), затем запускай!", 1.0, 0.78, 0.30)
      return
    end
    local sec = tonumber(state.db.scalpIntervalSec)
    if sec == nil then sec = 0 end
    sec = math.max(0, math.min(5, math.floor(sec)))
    state.db.scalpIntervalSec = sec
    state.db.sniperInterval = sec
    if refs.sniperSecInput then refs.sniperSecInput:SetText(tostring(sec)) end
    if refs.sniperSec2 then refs.sniperSec2:SetText(tostring(sec)) end

    StopSniper(true)
    state.sniperRunning = true
    state.sniperBusy = false
    state.sniperBusySince = 0
    state.sniperLastDone = 0
    state.sniperIdx = 0
    state.sniperLapStart = 0
    state.sniperLapTicks = 0
    wipe(state.sniperLapDeals)
    wipe(state.sniperLapRejects)
    UpdateSniperBtnVisual()
    H.SetStatus(string.format("Скальпинг запущен (%d товаров, мин. пауза %dс) — пауза при покупке с авторезюмом!", CountWatchlist(), sec), 1.0, 0.85, 0.25)
    SniperTick()
    if C_Timer and C_Timer.NewTicker then
      state.sniperTicker = C_Timer.NewTicker(0.25, SniperTick)
    end
  end

  -- Дублирующую кнопку «Снайпер» в «Скупке» скрываем (для этого есть отдельная вкладка «Скальп» справа!)
  refs.sniperSecInput = H.CreateInputBox(catBar, 28, 22, tostring(state.db.scalpIntervalSec or state.db.sniperInterval or 15))
  refs.sniperSecInput:SetPoint("RIGHT", btnVerifiedChip, "LEFT", -6, 0)
  refs.sniperSecInput:Hide()

  refs.sniperBtn = H.CreateFlatButton(catBar, 90, 22, "Снайпер (0)", 0.38, 0.26, 0.08)
  refs.sniperBtn:SetPoint("RIGHT", refs.sniperSecInput, "LEFT", -3, 0)
  refs.sniperBtn:Hide()
  refs.startSniperFn = StartSniper
  refs.sniperBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Режим «Снайпер» (вотчлист)", 1.0, 0.85, 0.25)
    GameTooltip:AddLine("По кругу проверяет избранные товары с интервалом 5–60 сек.", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("При появлении дырки подаёт звук и мигает кнопкой GapScanner!", 0.35, 0.95, 0.60)
    GameTooltip:AddLine("Добавить товар: выбери его и нажми «В Снайпер» справа.", 0.70, 0.82, 0.95)
    GameTooltip:Show()
  end)
  refs.sniperBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)
  UpdateSniperBtnVisual()

  -- Чекбоксы ускорения и спроса (правая часть 2-го ряда категорий)
  local skipCb = CreateFrame("CheckButton", nil, catBar, "UICheckButtonTemplate")
  refs.skipCb = skipCb
  skipCb:SetSize(22, 22)
  skipCb:SetPoint("TOPRIGHT", catBar, "TOPRIGHT", -196, -28)
  skipCb:SetChecked(state.db.skipCheap and true or false)
  local skipLbl = skipCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  skipLbl:SetPoint("LEFT", skipCb, "RIGHT", 2, 0)
  skipLbl:SetText("Без мелочи")
  skipCb:SetScript("OnClick", function(self)
    state.db.skipCheap = self:GetChecked() and true or false
    if H.UpdateCalmCaption then H.UpdateCalmCaption() end
  end)
  skipCb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Ускорение сканирования", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("Пропускает дешёвую мелочь, которая не даст выбранный профит.", 0.9, 0.9, 0.9)
    GameTooltip:Show()
  end)
  skipCb:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local hotCb = CreateFrame("CheckButton", nil, catBar, "UICheckButtonTemplate")
  refs.hotCb = hotCb
  hotCb:SetSize(22, 22)
  hotCb:SetPoint("TOPRIGHT", catBar, "TOPRIGHT", -92, -28)
  hotCb:SetChecked(state.db.onlyHot and true or false)
  local hotLbl = hotCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  hotLbl:SetPoint("LEFT", hotCb, "RIGHT", 2, 0)
  hotLbl:SetText("Ходовые")
  hotCb:SetScript("OnClick", function(self)
    state.db.onlyHot = self:GetChecked() and true or false
    H.RebuildDealsAndRefresh()
  end)
  hotCb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Фильтр «Только ходовые»", 0.2, 0.95, 0.55)
    GameTooltip:AddLine("Оставляет только товары с реальным спросом (>= 250 шт/д и выкуп >= 40%).", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("Ускоряет скан и защищает от покупки неликвида!", 0.7, 0.85, 1.0)
    GameTooltip:Show()
  end)
  hotCb:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- === Верхняя панель 2 (Скупка): Фильтры профита / бюджета / кнопка Сканировать ===
  local buyFilterBar = CreateFrame("Frame", nil, mainFrame)
  refs.buyFilterBar = buyFilterBar
  buyFilterBar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, -92)
  buyFilterBar:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, -92)
  buyFilterBar:SetHeight(32)

  local profLbl = buyFilterBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  profLbl:SetPoint("TOPLEFT", buyFilterBar, "TOPLEFT", 14, -9)
  profLbl:SetText("Профит/шт (>5%):")

  local px = 122
  local presets = {
    { silver = 1, label = "1s", w = 28 },
    { silver = 2, label = "2s", w = 28 },
    { silver = 3, label = "3s", w = 28 },
    { silver = 5, label = "5s", w = 28 },
    { silver = 10, label = "10s", w = 31 },
    { silver = 20, label = "20s", w = 31 },
    { silver = 50, label = "50s", w = 31 },
  }
  for _, pr in ipairs(presets) do
    local pbtn = H.CreateFlatButton(buyFilterBar, pr.w, 22, pr.label, 0.12, 0.15, 0.20)
    pbtn:SetPoint("TOPLEFT", buyFilterBar, "TOPLEFT", px, -4)
    pbtn:SetScript("OnClick", function()
      state.db.minProfitSilver = pr.silver
      refs.minProfitInput:SetText(tostring(pr.silver))
      H.UpdatePresetButtonsVisual()
    if H.UpdateCalmCaption then H.UpdateCalmCaption() end
      H.RebuildDealsAndRefresh()
    end)
    profitPresetBtns[pr.silver] = pbtn
    px = px + pr.w + 3
  end

  refs.minProfitInput = H.CreateInputBox(buyFilterBar, 34, 22, tostring(state.db.minProfitSilver or 5))
  refs.minProfitInput:SetPoint("TOPLEFT", buyFilterBar, "TOPLEFT", px + 2, -4)
  local function ApplyMinProfitInput(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 and state.db.minProfitSilver ~= v then
      state.db.minProfitSilver = v
      H.UpdatePresetButtonsVisual()
    if H.UpdateCalmCaption then H.UpdateCalmCaption() end
      H.RebuildDealsAndRefresh()
    end
  end
  refs.minProfitInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    ApplyMinProfitInput(self)
  end)
  refs.minProfitInput:SetScript("OnEditFocusLost", ApplyMinProfitInput)
  local sUnit = buyFilterBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sUnit:SetPoint("LEFT", refs.minProfitInput, "RIGHT", 2, 0)
  sUnit:SetText("s")

  -- Запас по марже % (фильтр отображения, НЕ блокирует кнопку «Купить», дефолт 10%)
  local pctLbl = buyFilterBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pctLbl:SetPoint("LEFT", sUnit, "RIGHT", 8, 0)
  pctLbl:SetText("Запас>=")

  refs.minMarginPctInput = H.CreateInputBox(buyFilterBar, 30, 22, tostring(state.db.minProfitPct ~= nil and state.db.minProfitPct or 10))
  refs.minMarginPctInput:SetPoint("LEFT", pctLbl, "RIGHT", 3, 0)
  local function ApplyMarginPctInput(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 then
      local cl = math.min(95, math.floor(v + 0.5))
      self:SetText(tostring(cl))
      if state.db.minProfitPct ~= cl then
        state.db.minProfitPct = cl
        H.RebuildDealsAndRefresh()
      end
    end
  end
  refs.minMarginPctInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    ApplyMarginPctInput(self)
  end)
  refs.minMarginPctInput:SetScript("OnEditFocusLost", ApplyMarginPctInput)
  refs.minMarginPctInput:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Минимальный запас по марже (дефолт: 10%)", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("На дешёвых товарах работает мин. серебро (2s), на дорогих — 10% от цены продажи:", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("отсекает тонкие дырки 1–3%, которые умирают пока идёшь до почты!", 1.0, 0.75, 0.35)
    GameTooltip:AddLine("Фильтр только скрывает слабые сделки из списка и НЕ блокирует покупку.", 0.35, 0.95, 0.60)
    GameTooltip:AddLine("0 = отключить проверку % (только серебро).", 0.7, 0.8, 0.9)
    GameTooltip:Show()
  end)
  refs.minMarginPctInput:SetScript("OnLeave", function() GameTooltip:Hide() end)
  local pctUnit = buyFilterBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pctUnit:SetPoint("LEFT", refs.minMarginPctInput, "RIGHT", 2, 0)
  pctUnit:SetText("%")

  local budLbl = buyFilterBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  budLbl:SetPoint("LEFT", pctUnit, "RIGHT", 10, 0)
  budLbl:SetText("Бюджет<=")

  refs.maxBudgetInput = H.CreateInputBox(buyFilterBar, 36, 22, tostring(state.db.maxBudgetGold or 10))
  refs.maxBudgetInput:SetPoint("LEFT", budLbl, "RIGHT", 3, 0)
  local function ApplyMaxBudgetInput(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 and state.db.maxBudgetGold ~= v then
      state.db.maxBudgetGold = v
      H.RebuildDealsAndRefresh()
    end
  end
  refs.maxBudgetInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    ApplyMaxBudgetInput(self)
  end)
  refs.maxBudgetInput:SetScript("OnEditFocusLost", ApplyMaxBudgetInput)
  local gUnit = buyFilterBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  gUnit:SetPoint("LEFT", refs.maxBudgetInput, "RIGHT", 2, 0)
  gUnit:SetText("g")

  local qtyLbl = buyFilterBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  qtyLbl:SetPoint("LEFT", gUnit, "RIGHT", 8, 0)
  qtyLbl:SetText("Макс:")

  refs.maxQtyInput = H.CreateInputBox(buyFilterBar, 34, 22, tostring(state.db.maxBuyQty or 40))
  refs.maxQtyInput:SetPoint("LEFT", qtyLbl, "RIGHT", 3, 0)
  local function ApplyMaxQtyInput(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 and state.db.maxBuyQty ~= v then
      state.db.maxBuyQty = v
      H.RebuildDealsAndRefresh()
    end
  end
  refs.maxQtyInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    ApplyMaxQtyInput(self)
  end)
  refs.maxQtyInput:SetScript("OnEditFocusLost", ApplyMaxQtyInput)

  local autoLimitCb = CreateFrame("CheckButton", nil, buyFilterBar, "UICheckButtonTemplate")
  refs.autoLimitCb = autoLimitCb
  autoLimitCb:SetSize(22, 22)
  autoLimitCb:SetPoint("LEFT", refs.maxQtyInput, "RIGHT", 10, 0)
  autoLimitCb:SetChecked(state.db.autoLimit ~= false)
  local autoLimitLbl = autoLimitCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  autoLimitLbl:SetPoint("LEFT", autoLimitCb, "RIGHT", 2, 0)
  autoLimitLbl:SetText("Авто-лимит")
  autoLimitCb:SetScript("OnClick", function(self)
    state.db.autoLimit = self:GetChecked() and true or false
    H.RebuildDealsAndRefresh()
  end)
  autoLimitCb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Сбалансированный авто-лимит (~11% от 8ч оборота)", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("Сам подбирает безопасный максимум штук для каждого товара:", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("• ХИТы (1000+ шт/д) -> до 25–40 шт", 0.3, 0.95, 0.6)
    GameTooltip:AddLine("• Обычные (500 шт/д) -> до ~10 шт", 0.3, 0.85, 1.0)
    GameTooltip:AddLine("• Медленные (<200 шт/д) -> 2–5 шт (не зависнешь!)", 1.0, 0.85, 0.35)
    GameTooltip:AddLine("• Вычитает уже лежащее в сумке и отсекает слабые хвосты.", 0.8, 0.85, 0.95)
    GameTooltip:Show()
  end)
  autoLimitCb:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- Защита «Без хаёв» (мягкий умный порог: не обрубает обычные дневные сделки, но блокирует реальные перегретые пики!)
  local noHighsCb = CreateFrame("CheckButton", nil, buyFilterBar, "UICheckButtonTemplate")
  refs.noHighsCb = noHighsCb
  noHighsCb:SetSize(22, 22)
  noHighsCb:SetPoint("LEFT", autoLimitLbl, "RIGHT", 10, 0)
  noHighsCb:SetChecked(state.db.noHighs ~= false)
  local noHighsLbl = noHighsCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.noHighsLbl = noHighsLbl
  noHighsLbl:SetPoint("LEFT", noHighsCb, "RIGHT", 2, 0)
  noHighsLbl:SetText(state.db.noHighs ~= false and "|cff34d399Без хаёв|r" or "|cff94a3b8Без хаёв|r")
  noHighsCb:SetScript("OnClick", function(self)
    state.db.noHighs = self:GetChecked() and true or false
    H.RebuildDealsAndRefresh()
    if state.db.noHighs and (state.lastSkippedHighs or 0) > 0 then
      H.SetStatus(string.format("Защита «Без хаёв» ВКЛ: скрыто %d явных пиков (остальные лоты оставлены в списке)!", state.lastSkippedHighs), 0.25, 0.95, 0.55)
    elseif state.db.noHighs then
      H.SetStatus("Защита «Без хаёв» ВКЛ: явных перегретых пиков среди найденных дырок нет.", 0.25, 0.95, 0.55)
    end
  end)
  noHighsCb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Умная защита «Без хаёв» (не покупать на пике!)", 0.2, 0.95, 0.55)
    GameTooltip:AddLine("Сравнивает цену закупки со средней ценой рынка (база 24/7 / TSM / история).", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("• По надёжной базе (3+ дней / TSM): скрывает пики > +30%, а +15%..+30% просто помечает жёлтым [+20%].", 1.0, 0.82, 0.35)
    GameTooltip:AddLine("• Если данных пока мало (1–2 ночных снимка): не режет дневные сделки — скрывает только аномалии > +65%.", 0.75, 0.85, 0.95)
    GameTooltip:AddLine("• Выгодные заходы ниже средней (<= -10%) помечаются зелёным [НИЗ]!", 0.3, 0.95, 0.65)
    if (state.lastSkippedHighs or 0) > 0 then
      GameTooltip:AddLine(string.format("Сейчас скрыто перегретых лотов: %d", state.lastSkippedHighs), 1.0, 0.72, 0.35)
    end
    GameTooltip:Show()
  end)
  noHighsCb:SetScript("OnLeave", function() GameTooltip:Hide() end)

  refs.scanBtn = H.CreateFlatButton(buyFilterBar, 114, 26, "Сканировать", 0.0, 0.50, 0.62)
  refs.scanBtn:SetPoint("TOPRIGHT", buyFilterBar, "TOPRIGHT", -10, -2)
  refs.scanBtn:SetScript("OnClick", function()
    -- Сначала применим введённые числа из полей, даже если игрок не нажал Enter
    local mp = tonumber(refs.minProfitInput:GetText())
    if mp and mp >= 0 then state.db.minProfitSilver = mp end
    if refs.minMarginPctInput then
      local mpct = tonumber(refs.minMarginPctInput:GetText())
      if mpct and mpct >= 0 then state.db.minProfitPct = math.min(95, math.floor(mpct + 0.5)) end
    end
    local mb = tonumber(refs.maxBudgetInput:GetText())
    if mb and mb >= 0 then state.db.maxBudgetGold = mb end
    local mq = tonumber(refs.maxQtyInput:GetText())
    if mq and mq >= 0 then state.db.maxBuyQty = mq end
    H.UpdatePresetButtonsVisual()
    if H.UpdateCalmCaption then H.UpdateCalmCaption() end

    if NS.Scanner.IsRunning() then
      NS.Scanner.Stop()
    else
      H.StartFullScan()
    end
  end)

  refs.pauseBtn = H.CreateFlatButton(buyFilterBar, 76, 26, "Пауза", 0.36, 0.28, 0.10)
  refs.pauseBtn:SetPoint("RIGHT", refs.scanBtn, "LEFT", -6, 0)
  refs.pauseBtn:Hide()
  refs.pauseBtn:SetScript("OnClick", function()
    if not NS.Scanner.IsRunning() then return end
    if NS.Scanner.IsPaused() then
      state.autoPausedForBuy = false
      NS.Scanner.Resume()
      refs.pauseBtn:SetText("Пауза")
      local idx, tot = NS.Scanner.GetProgress()
      H.SetStatus(string.format("Продолжаю скан (%d / %d) • дырок: %d", idx, tot, #state.deals), 0.3, 0.85, 1.0)
    else
      state.autoPausedForBuy = false
      NS.Scanner.Pause()
      refs.pauseBtn:SetText("Дальше")
      local idx, tot = NS.Scanner.GetProgress()
      H.SetStatus(string.format("Пауза (%d / %d) • дырок: %d — жми «Дальше» чтобы продолжить", idx, tot, #state.deals), 1.0, 0.85, 0.3)
    end
  end)

  -- === Верхняя панель вкладки «Продажа» (чисто рюкзак и выставление, отдельно от «Скупки»!) ===
  local sellTopBar = CreateFrame("Frame", nil, mainFrame)
  refs.sellTopBar = sellTopBar
  sellTopBar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, -36)
  sellTopBar:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, -36)
  sellTopBar:SetHeight(86)
  sellTopBar:Hide()

  local sellTopHdr = sellTopBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  sellTopHdr:SetPoint("TOPLEFT", sellTopBar, "TOPLEFT", 14, -10)
  sellTopHdr:SetText("|cff38bdf8Продажа из рюкзака|r  |cff94a3b8— сканируй вещи в сумках и выставляй по стене справа|r")

  local sellSub = sellTopBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sellSub:SetPoint("TOPLEFT", sellTopBar, "TOPLEFT", 14, -30)
  sellSub:SetText("|cff94a3b8Костры, ползуны/наживки, вендор и квесты фильтруются сами • |cffffd100Shift+ПКМ|r по строке = скрыть навсегда!|r")

  local btnScanBagAll = H.CreateFlatButton(sellTopBar, 196, 26, "Сканировать рюкзак", 0.08, 0.42, 0.56)
  btnScanBagAll:SetPoint("TOPLEFT", sellTopBar, "TOPLEFT", 14, -54)
  btnScanBagAll:SetScript("OnClick", function()
    H.StartBagScan(true)
  end)

  local bagOnlyFlipCb = CreateFrame("CheckButton", nil, sellTopBar, "UICheckButtonTemplate")
  refs.bagOnlyFlipCb = bagOnlyFlipCb
  bagOnlyFlipCb:SetSize(22, 22)
  bagOnlyFlipCb:SetPoint("LEFT", btnScanBagAll, "RIGHT", 12, 0)
  bagOnlyFlipCb:SetChecked(state.db.bagOnlyFlips and true or false)
  local bagOnlyFlipLbl = bagOnlyFlipCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bagOnlyFlipLbl:SetPoint("LEFT", bagOnlyFlipCb, "RIGHT", 2, 0)
  bagOnlyFlipLbl:SetText("Только [ФЛИП]")
  bagOnlyFlipCb:SetScript("OnClick", function(self)
    state.db.bagOnlyFlips = self:GetChecked() and true or false
    H.RebuildDealsAndRefresh()
  end)

  -- Галочка «Слить до -10%» (разморозка околонулевых флипов через «Выставить все» на 2ч)
  local bagNearZeroCb = CreateFrame("CheckButton", nil, sellTopBar, "UICheckButtonTemplate")
  refs.bagNearZeroCb = bagNearZeroCb
  bagNearZeroCb:SetSize(22, 22)
  bagNearZeroCb:SetPoint("LEFT", bagOnlyFlipLbl, "RIGHT", 12, 0)
  bagNearZeroCb:SetChecked(state.db.bagAllowNearZero and true or false)
  local bagNearZeroLbl = bagNearZeroCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bagNearZeroLbl:SetPoint("LEFT", bagNearZeroCb, "RIGHT", 2, 0)
  bagNearZeroLbl:SetText("|cffffd100Слить до -10%|r")
  bagNearZeroCb:SetScript("OnClick", function(self)
    state.db.bagAllowNearZero = self:GetChecked() and true or false
    H.RebuildDealsAndRefresh()
  end)
  bagNearZeroCb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Разморозка капитала (до -10%)", 1.0, 0.82, 0.25)
    GameTooltip:AddLine("Разрешает кнопке «Выставить все» выставлять зависшие [ФЛИП]-лоты,", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("если просадка не глубже -10% (выставляет на 2ч с мин. депозитом).", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("Сильно упавшие вещи (-20%..-80%) всё равно остаются защищены!", 0.35, 0.95, 0.65)
    GameTooltip:Show()
  end)
  bagNearZeroCb:SetScript("OnLeave", function() GameTooltip:Hide() end)

  refs.sellStopBtn = H.CreateFlatButton(sellTopBar, 78, 26, "Стоп", 0.65, 0.18, 0.18)
  refs.sellStopBtn:SetPoint("LEFT", bagNearZeroLbl, "RIGHT", 12, 0)
  refs.sellStopBtn:Hide()
  refs.sellStopBtn:SetScript("OnClick", function()
    if NS.Scanner.IsRunning() then NS.Scanner.Stop() end
    refs.sellStopBtn:Hide()
    if refs.updatePostAllBtnFn then refs.updatePostAllBtnFn() end
  end)

  -- Кнопка пакетного умного выставления («Выставить все»): только зелёные/синие прибыльные, с автовыбором лучшего срока (24ч/8ч/2ч),
  -- строго легально: 1 аппаратный клик = 1 следующий лот из очереди (защита WoW от multi-post).
  refs.postAllBtn = H.CreateFlatButton(sellTopBar, 246, 26, "Выставить все (0)", 0.14, 0.18, 0.22)
  refs.postAllBtn:SetPoint("TOPRIGHT", sellTopBar, "TOPRIGHT", -12, -54)
  refs.postAllBtn:Disable()

  local function UpdatePostAllButton()
    if not refs.postAllBtn then return end
    if NS.Scanner.IsRunning() then
      refs.postAllBtn:SetText("Идёт скан рюкзака...")
      refs.postAllBtn:SetBackdropColor(0.14, 0.18, 0.22, 1.0)
      refs.postAllBtn:Disable()
      return
    end
    if state.pendingPostConfirm then
      local pc = state.pendingPostConfirm
      local dLbl = DURATION_LABELS[pc.duration] or "8ч"
      refs.postAllBtn:SetText(string.format("ПОДТВЕРДИТЬ (%d шт • %s)", pc.qty or 1, dLbl))
      refs.postAllBtn:SetBackdropColor(0.62, 0.44, 0.06, 1.0)
      refs.postAllBtn:Enable()
      return
    end
    if state.pendingPost then
      refs.postAllBtn:SetText("Выставляю лот...")
      refs.postAllBtn:SetBackdropColor(0.38, 0.28, 0.08, 1.0)
      refs.postAllBtn:Disable()
      return
    end
    local q = H.BuildPostAllQueue()
    if #q > 0 then
      local nxt = q[1]
      local dLbl = DURATION_LABELS[nxt.duration] or "8ч"
      local nzTag = (state.db and state.db.bagAllowNearZero) and " • до -10%" or (" • след: " .. dLbl)
      refs.postAllBtn:SetText(string.format("Выставить все (%d)%s", #q, nzTag))
      if state.db and state.db.bagAllowNearZero then
        refs.postAllBtn:SetBackdropColor(0.38, 0.36, 0.08, 1.0)
      else
        refs.postAllBtn:SetBackdropColor(0.08, 0.46, 0.30, 1.0)
      end
      refs.postAllBtn:Enable()
    else
      refs.postAllBtn:SetText("Выставить все (0)")
      refs.postAllBtn:SetBackdropColor(0.14, 0.18, 0.22, 1.0)
      refs.postAllBtn:Disable()
    end
  end
  refs.updatePostAllBtnFn = UpdatePostAllButton

  refs.postAllBtn:SetScript("OnClick", function()
    if not state.isAHOpen then
      H.SetStatus("Открой аукцион у аукциониста!", 1.0, 0.45, 0.45)
      return
    end
    if NS.Scanner.IsRunning() then
      H.SetStatus("Дождись окончания скана рюкзака.", 1.0, 0.75, 0.3)
      return
    end
    if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady then
      local okR, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
      if okR and ready == false then
        H.SetStatus("Сервер аукциона ещё занят — кликни через полсекунды!", 1.0, 0.78, 0.30)
        return
      end
    end

    -- Шаг 2: Если прошлый PostCommodity вернул needsConfirmation == true -> подтверждаем этим кликом!
    if state.pendingPostConfirm then
      local pc = state.pendingPostConfirm
      state.pendingPostConfirm = nil
      local loc = H.FindBagItemLocation(pc.itemID)
      if not loc then
        H.SetStatus("Предмет уже выставлен или слот занят — жми дальше.", 1.0, 0.75, 0.3)
        UpdatePostAllButton()
        return
      end
      local postToken = (GetTime and GetTime() or time())
      state.pendingPost = true
      state.pendingPostToken = postToken
      state.pendingPostInfo = pc.info
      -- Вызываем защищённый API ПЕРВЫМ делом, ДО любого Disable() или перерисовки!
      local ok, res
      if C_AuctionHouse and C_AuctionHouse.ConfirmPostCommodity then
        ok, res = pcall(C_AuctionHouse.ConfirmPostCommodity, loc, pc.duration, pc.qty, pc.unitCopper)
      else
        ok, res = pcall(C_AuctionHouse.PostCommodity, loc, pc.duration, pc.qty, pc.unitCopper)
      end
      if ok then
        UpdatePostAllButton()
        H.SetStatus(string.format("Подтвердил выставление: %s (%d шт)...", pc.name, pc.qty), 0.25, 0.95, 0.60)
        if C_Timer and C_Timer.After then
          C_Timer.After(4.0, function()
            if state.pendingPost and state.pendingPostToken == postToken then
              state.pendingPost = false
              state.pendingPostInfo = nil
              UpdatePostAllButton()
              H.SetStatus("Нет ответа от аукциона за 4с — попробуй кликнуть ещё раз.", 1.0, 0.75, 0.30)
            end
          end)
        end
      else
        state.pendingPost = false
        state.pendingPostInfo = nil
        UpdatePostAllButton()
        H.SetStatus("Ошибка подтверждения: " .. tostring(res), 1.0, 0.4, 0.4)
        H.SetActionMsg("Ошибка подтверждения: " .. tostring(res), 1.0, 0.4, 0.4)
      end
      return
    end

    if state.pendingPost then return end

    local q, sk = H.BuildPostAllQueue()
    if #q == 0 then
      UpdatePostAllButton()
      local why = (sk.loss + sk.dep) > 0
        and string.format("Прибыльных товаров не осталось (пропущено: %d в минус, %d с дорогим депом).", sk.loss, sk.dep)
        or "Всё выгодное уже выставлено!"
      H.SetStatus(why, 0.85, 0.85, 0.55)
      return
    end

    local p = q[1]
    local loc = H.FindBagItemLocation(p.itemID)
    if not loc then
      H.SetStatus("Слот предмета временно занят — кликни ещё раз через секунду.", 1.0, 0.75, 0.3)
      UpdatePostAllButton()
      return
    end

    if refs.sellPriceInput then refs.sellPriceInput:ClearFocus() end

    local postToken = (GetTime and GetTime() or time())
    local postInfo = {
      itemID = p.itemID,
      qty = p.qty,
      unitCopper = p.unitCopper,
      dep = p.dep,
      duration = p.duration,
      name = p.name,
      fromPostAll = true,
    }
    state.pendingPost = true
    state.pendingPostToken = postToken
    state.pendingPostInfo = postInfo

    -- КРИТИЧНО: вызываем C_AuctionHouse.PostCommodity СРАЗУ в чистом hardware-event клике,
    -- ДО любого refs.postAllBtn:Disable() и перерисовки UI!
    local ok, res = pcall(C_AuctionHouse.PostCommodity, loc, p.duration, p.qty, p.unitCopper)

    -- Теперь безопасно обновляем подсветку и интерфейс
    state.selectedItemID = p.itemID
    state.db.sellDuration = p.duration
    H.UpdateDurationButtonsVisual()
    UI.RefreshDealList()
    UI.RefreshRightPanel()

    local dLbl = DURATION_LABELS[p.duration] or "8ч"
    if ok then
      if res == true then
        -- Сервер запросил подтверждение: переводим эту же кнопку в режим «ПОДТВЕРДИТЬ»!
        state.pendingPost = false
        state.pendingPostInfo = nil
        state.pendingPostConfirm = {
          itemID = p.itemID,
          name = p.name,
          qty = p.qty,
          unitCopper = p.unitCopper,
          duration = p.duration,
          info = postInfo,
        }
        if AuctionHouseFrame and AuctionHouseFrame.CommoditiesSellFrame and AuctionHouseFrame.CommoditiesSellFrame.CachePendingPost then
          pcall(AuctionHouseFrame.CommoditiesSellFrame.CachePendingPost, AuctionHouseFrame.CommoditiesSellFrame, loc, p.duration, p.qty, p.unitCopper)
        end
        UpdatePostAllButton()
        H.SetStatus(string.format("WoW просит подтвердить %s (%d шт x %s) — нажми жёлтую кнопку ещё раз!", p.name, p.qty, NS.FormatMoneyPlain(p.unitCopper)), 1.0, 0.85, 0.25)
        H.SetActionMsg("Нажми жёлтую кнопку «ПОДТВЕРДИТЬ» сверху (или окно WoW)!", 1.0, 0.85, 0.25)
      else
        UpdatePostAllButton()
        H.SetActionMsg(string.format("Выставляю %s (%d шт x %s, %s)...", p.name, p.qty, NS.FormatMoneyPlain(p.unitCopper), dLbl), 0.25, 0.90, 1.0)
        H.SetStatus(string.format("Выставляю [осталось %d]: %s (%d шт на %s • +%s)...", #q, p.name, p.qty, dLbl, NS.FormatMoneyPlain(p.expectedProfit)), 0.25, 0.95, 0.60)
        -- Страховка от тихого зависания ответа сервера (снимает блокировку кнопки через 4 сек)
        if C_Timer and C_Timer.After then
          C_Timer.After(4.0, function()
            if state.pendingPost and state.pendingPostToken == postToken then
              state.pendingPost = false
              state.pendingPostInfo = nil
              UpdatePostAllButton()
              H.SetStatus(string.format("Аукцион не ответил по «%s» — попробуй кликнуть ещё раз или проверь слот.", p.name), 1.0, 0.75, 0.30)
            end
          end)
        end
      end
    else
      state.pendingPost = false
      state.pendingPostInfo = nil
      UpdatePostAllButton()
      H.SetStatus("Ошибка выставления: " .. tostring(res), 1.0, 0.4, 0.4)
      H.SetActionMsg("Ошибка выставления: " .. tostring(res), 1.0, 0.4, 0.4)
    end
  end)

  refs.postAllBtn:SetScript("OnEnter", function(self)
    if self:IsEnabled() then
      self:SetBackdropBorderColor(0.0, 0.95, 1.0, 1.0)
    end
    local q, sk = H.BuildPostAllQueue()
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:ClearLines()
    GameTooltip:AddLine("Умное выставление всех выгодных лотов", 0.2, 0.95, 0.60)
    GameTooltip:AddLine("Берёт ТОЛЬКО зелёные (флип в +) и синие (фарм) строки.", 0.9, 0.92, 0.95)
    GameTooltip:AddLine("Красные (убыток) и лоты с огромным залогом пропускаются!", 1.0, 0.55, 0.45)
    GameTooltip:AddLine(" ")

    local cnt24, cnt8, cnt2, sumProf, sumDep = 0, 0, 0, 0, 0
    for _, p in ipairs(q) do
      if p.duration == 3 then cnt24 = cnt24 + 1
      elseif p.duration == 2 then cnt8 = cnt8 + 1
      else cnt2 = cnt2 + 1 end
      sumProf = sumProf + (p.expectedProfit or 0)
      sumDep = sumDep + (p.dep or 0)
    end

    GameTooltip:AddDoubleLine("К выставлению:", string.format("%d товаров (8ч: %d | 2ч: %d)", #q, cnt8, cnt2), 0.78, 0.85, 0.92, 1, 1, 1)
    if #q > 0 then
      GameTooltip:AddDoubleLine("Ожидаемый чистый плюс:", "+" .. NS.FormatMoneyPlain(sumProf), 0.78, 0.85, 0.92, 0.2, 0.95, 0.55)
      GameTooltip:AddDoubleLine("Суммарный депозит:", NS.FormatMoneyPlain(sumDep), 0.78, 0.85, 0.92, 1.0, 0.85, 0.35)
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("Ближайшие в очереди (авто 2ч / 8ч):", 0.0, 0.9, 1.0)
      for i = 1, math.min(6, #q) do
        local p = q[i]
        local dLbl = DURATION_LABELS[p.duration] or "8ч"
        local why = p.durReason and (" • " .. p.durReason) or ""
        GameTooltip:AddDoubleLine(
          string.format("  %d. %s (%d шт • %s%s)", i, p.name, p.qty, dLbl, why),
          "+" .. NS.FormatMoneyPlain(p.expectedProfit),
          0.9, 0.9, 0.9,
          p.isFlip and 0.25 or 0.35, p.isFlip and 0.95 or 0.82, p.isFlip and 0.55 or 1.0
        )
      end
      if #q > 6 then
        GameTooltip:AddLine(string.format("  ... и ещё %d товаров", #q - 6), 0.65, 0.72, 0.80)
      end
    end

    if (sk.loss + sk.dep) > 0 then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(string.format("Пропущено: %d (убыток: %d, дорогой деп: %d)", sk.loss + sk.dep, sk.loss, sk.dep), 1.0, 0.45, 0.45)
      for _, sn in ipairs(sk.names) do
        GameTooltip:AddLine("  - " .. sn, 0.85, 0.55, 0.55)
      end
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("1 клик = 1 следующий товар (правило Blizzard WoW).", 0.65, 0.82, 0.95)
    GameTooltip:AddLine("Просто кликай по этой кнопке подряд — быстро выставишь всё!", 0.45, 0.95, 0.70)
    GameTooltip:Show()
  end)
  refs.postAllBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  -- === Верхняя панель вкладки «Спрос» (под полосой категорий) ===
  local demandTopBar = CreateFrame("Frame", nil, mainFrame)
  refs.demandTopBar = demandTopBar
  demandTopBar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, -92)
  demandTopBar:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, -92)
  demandTopBar:SetHeight(32)
  demandTopBar:Hide()

  local demandLegend = demandTopBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  demandLegend:SetPoint("TOPLEFT", demandTopBar, "TOPLEFT", 14, -8)
  demandLegend:SetText("|cff34d399ХИТ|r (>=1k/д)  •  |cff38bdf8НОРМ|r (250+)  •  |cfffbbf24СРЕД|r (80+)  •  |cffff7849ТУХЛ|r (<80)")

  refs.demandSyncText = demandTopBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.demandSyncText:SetPoint("LEFT", demandLegend, "RIGHT", 16, 0)
  refs.demandSyncText:SetText("|cff94a3b8Автообновление при открытии аукциона|r")

  local btnRefreshDemand = H.CreateFlatButton(demandTopBar, 114, 24, "Обновить базу", 0.14, 0.22, 0.30)
  btnRefreshDemand:SetPoint("TOPRIGHT", demandTopBar, "TOPRIGHT", -10, -3)
  btnRefreshDemand:SetScript("OnClick", function()
    local cnt = H.RefreshLiveDemandData()
    H.RebuildDealsAndRefresh()
    if cnt > 0 then
      H.SetStatus(string.format("Спрос обновлён из живого TSM (%d товаров) в %s!", cnt, state.demandSyncTime or ""), 0.2, 0.95, 0.55)
    else
      H.SetStatus("Показана встроенная база Forever-EU (живые стаканы смотри кнопкой «Скан ТОП-40» или кликом по строке).", 0.85, 0.85, 0.55)
    end
  end)

  refs.demandScanBtn = H.CreateFlatButton(demandTopBar, 118, 24, "Скан ТОП-40", 0.0, 0.46, 0.54)
  refs.demandScanBtn:SetPoint("RIGHT", btnRefreshDemand, "LEFT", -6, 0)
  refs.demandScanBtn:SetScript("OnClick", function()
    if NS.Scanner.IsRunning() then
      NS.Scanner.Stop()
      refs.demandScanBtn:SetText("Скан ТОП-40")
      refs.demandScanBtn:SetBackdropColor(0.0, 0.46, 0.54, 1.0)
      return
    end
    if not state.isAHOpen then
      H.SetStatus("Открой аукцион у аукциониста, чтобы просканировать живые цены ТОП-40!", 1.0, 0.45, 0.45)
      return
    end
    -- Берём до 40 самых ходовых товаров из текущей отфильтрованной таблицы «Спрос»
    local topList = {}
    for i = 1, math.min(40, #state.deals) do
      local d = state.deals[i]
      if d and d.item and d.item.id then
        table.insert(topList, d.item)
      end
    end
    if #topList == 0 then
      H.SetStatus("В списке спроса нет товаров (включи категории сверху).", 1.0, 0.7, 0.2)
      return
    end
    refs.demandScanBtn:SetText("Стоп")
    refs.demandScanBtn:SetBackdropColor(0.65, 0.18, 0.18, 1.0)
    H.SetStatus(string.format("Сканирую живые стаканы для ТОП-%d товаров спроса...", #topList), 0.2, 0.95, 0.55)
    NS.Scanner.StartBatch(
      topList,
      function(item, levels)
        state.scannedData[item.id] = { item = item, levels = levels }
        H.RecordPriceHistory(item.id, levels)
        H.RebuildDealsAndRefresh()
      end,
      function(idx, total, item)
        H.SetStatus(string.format("Спрос %d / %d: %s — ищу живые профиты...", idx, total, item.name), 0.2, 0.95, 0.55)
      end,
      function()
        refs.demandScanBtn:SetText("Скан ТОП-40")
        refs.demandScanBtn:SetBackdropColor(0.0, 0.46, 0.54, 1.0)
        H.SetStatus("ТОП-40 просканированы! Кликни по колонке «+Итого» чтобы поднять самые жирные профиты наверх.", 0.2, 0.95, 0.55)
      end
    )
  end)

  -- === Верхняя панель вкладки «Итоги» (3 карточки дайджеста: лучший флип, кормилец, винрейт) ===
  local statsTopBar = CreateFrame("Frame", nil, mainFrame)
  refs.statsTopBar = statsTopBar
  statsTopBar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, -36)
  statsTopBar:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, -36)
  statsTopBar:SetHeight(86)
  statsTopBar:Hide()

  local statsTopHdr = statsTopBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  statsTopHdr:SetPoint("TOPLEFT", statsTopBar, "TOPLEFT", 14, -8)
  statsTopHdr:SetText("|cffc084fcИтоги и аналитика|r  |cff94a3b8— кликай по заголовкам колонок для сортировки внутри списков|r")

  -- B4: Кнопка «Экспорт CSV» во вкладке «Итоги» (модальное окно с EditBox + автовыделение + Ctrl+C)
  local csvModal = nil
  local function OpenCsvExportModal()
    local csvText = (NS.Stats and NS.Stats.ExportLedgerCSV and state.db and state.db.ledger)
      and NS.Stats.ExportLedgerCSV(state.db.ledger)
      or "ts,type,id,name,qty,price,total,fee,dep,reason"
    if not csvModal then
      local f = CreateFrame("Frame", "GapScannerCsvModal", UIParent, "BackdropTemplate")
      f:SetSize(560, 380)
      f:SetPoint("CENTER")
      f:SetFrameStrata("FULLSCREEN_DIALOG")
      f:SetMovable(true)
      f:EnableMouse(true)
      f:RegisterForDrag("LeftButton")
      f:SetScript("OnDragStart", function(self) self:StartMoving() end)
      f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
      f:SetBackdrop(BACKDROP_MAIN)
      f:SetBackdropColor(0.05, 0.08, 0.12, 0.98)
      f:SetBackdropBorderColor(0.0, 0.85, 1.0, 1.0)

      local hdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      hdr:SetPoint("TOPLEFT", 12, -10)
      hdr:SetText("|cff00e5ffЭкспорт журнала GapScanner (CSV)|r  |cff94a3b8— нажми Ctrl+C для копирования|r")

      local xBtn = H.CreateFlatButton(f, 22, 20, "X", 0.45, 0.12, 0.14)
      xBtn:SetPoint("TOPRIGHT", -8, -8)
      xBtn:SetScript("OnClick", function() f:Hide() end)

      local sc = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
      sc:SetPoint("TOPLEFT", 12, -36)
      sc:SetPoint("BOTTOMRIGHT", -32, 42)

      local scBg = CreateFrame("Frame", nil, f, "BackdropTemplate")
      scBg:SetPoint("TOPLEFT", sc, "TOPLEFT", -2, 2)
      scBg:SetPoint("BOTTOMRIGHT", sc, "BOTTOMRIGHT", 22, -2)
      scBg:SetFrameLevel(f:GetFrameLevel() + 1)
      sc:SetFrameLevel(scBg:GetFrameLevel() + 1)
      scBg:SetBackdrop(BACKDROP_MAIN)
      scBg:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
      scBg:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)

      local eb = CreateFrame("EditBox", nil, sc)
      eb:SetMultiLine(true)
      eb:SetWidth(506)
      eb:SetAutoFocus(false)
      eb:SetFontObject(GameFontHighlightSmall)
      eb:SetScript("OnEscapePressed", function() f:Hide() end)
      eb:SetScript("OnChar", function(self)
        if f._rawCsv then
          self:SetText(f._rawCsv)
          self:HighlightText()
        end
      end)
      sc:SetScrollChild(eb)
      f.editBox = eb

      local selBtn = H.CreateFlatButton(f, 146, 24, "Выделить всё (Ctrl+C)", 0.08, 0.44, 0.34)
      selBtn:SetPoint("BOTTOMLEFT", 12, 10)
      selBtn:SetScript("OnClick", function()
        eb:SetFocus()
        eb:HighlightText()
      end)

      local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
      hint:SetPoint("LEFT", selBtn, "RIGHT", 10, 0)
      hint:SetText("Вставь скопированный текст в Excel или Google Таблицы.")
      csvModal = f
    end
    csvModal._rawCsv = csvText
    csvModal.editBox:SetText(csvText)
    csvModal:Show()
    csvModal.editBox:SetFocus()
    csvModal.editBox:HighlightText()
  end

  local btnExportCsv = H.CreateFlatButton(statsTopBar, 108, 22, "Экспорт CSV", 0.24, 0.18, 0.42)
  btnExportCsv:SetPoint("TOPRIGHT", statsTopBar, "TOPRIGHT", -14, -4)
  btnExportCsv:SetScript("OnClick", OpenCsvExportModal)

  local function CreateDigestCard(parent, x, w, borderR, borderG, borderB)
    local c = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    c:SetSize(w, 50)
    c:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -30)
    c:SetBackdrop(BACKDROP_MAIN)
    c:SetBackdropColor(0.05, 0.08, 0.12, 0.96)
    c:SetBackdropBorderColor(borderR, borderG, borderB, 0.9)
    c.hdr = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.hdr:SetPoint("TOPLEFT", 8, -6)
    c.hdr:SetPoint("TOPRIGHT", -8, -6)
    c.hdr:SetJustifyH("LEFT")
    c.hdr:SetWordWrap(false)
    c.val = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.val:SetPoint("TOPLEFT", 8, -24)
    c.val:SetPoint("TOPRIGHT", -8, -24)
    c.val:SetJustifyH("LEFT")
    c.val:SetWordWrap(false)
    return c
  end

  refs.digestCard1 = CreateDigestCard(statsTopBar, 12, 314, 0.16, 0.55, 0.36)
  refs.digestCard2 = CreateDigestCard(statsTopBar, 336, 314, 0.14, 0.45, 0.62)
  refs.digestCard3 = CreateDigestCard(statsTopBar, 660, 314, 0.50, 0.30, 0.58)

  -- Статус-строка (слева) + подсказка «Спокойного режима» (справа на вкладке «Скупка»)
  refs.calmCaption = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.calmCaption:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -14, -126)
  refs.calmCaption:SetJustifyH("RIGHT")
  H.UpdateCalmCaption()

  refs.statusText = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.statusText:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 14, -126)
  refs.statusText:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -340, -126)
  refs.statusText:SetJustifyH("LEFT")
  H.SetStatus("Готов к широкому скану. Жми «Сканировать» или «Спокойный режим» в шапке!")

  -- === Правая панель (фиксированная ширина 342px справа, тянется по высоте вместе с окном) ===
  local rightPanel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.rightPanel = rightPanel
  rightPanel:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", -10, -146)
  rightPanel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -10, 10)
  rightPanel:SetWidth(342)
  rightPanel:SetBackdrop(BACKDROP_MAIN)
  rightPanel:SetBackdropColor(0.06, 0.08, 0.12, 0.96)
  rightPanel:SetBackdropBorderColor(0.18, 0.24, 0.32, 1.0)

  -- === Левая панель: Таблица дырок (автоматически расширяется по ширине И высоте при растягивании окна!) ===
  local leftPanel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.leftPanel = leftPanel
  leftPanel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -146)
  leftPanel:SetPoint("BOTTOMLEFT", mainFrame, "BOTTOMLEFT", 10, 10)
  leftPanel:SetPoint("TOPRIGHT", rightPanel, "TOPLEFT", -8, 0)
  leftPanel:SetPoint("BOTTOMRIGHT", rightPanel, "BOTTOMLEFT", -8, 0)
  leftPanel:SetBackdrop(BACKDROP_MAIN)
  leftPanel:SetBackdropColor(0.04, 0.05, 0.08, 0.95)
  leftPanel:SetBackdropBorderColor(0.18, 0.24, 0.32, 1.0)

  -- === Страница «Профессии» (калькулятор прокачки 1–300 + живые цены АН + импорт гайдов) ===
  local profsPanel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.profsPanel = profsPanel
  profsPanel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -44)
  profsPanel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -10, 10)
  profsPanel:SetBackdrop(BACKDROP_MAIN)
  profsPanel:SetBackdropColor(0.04, 0.06, 0.09, 0.96)
  profsPanel:SetBackdropBorderColor(0.32, 0.28, 0.16, 1.0)
  profsPanel:Hide()

  if NS.Professions and NS.Professions.Build then
    NS.Professions.Build(profsPanel, {
      isAHOpen = function() return state.isAHOpen end,
      getCachedLevels = function(iid)
        local e = state.scannedData[iid] or state.bagScannedData[iid]
        return e and e.levels or nil
      end,
    })
  end

  -- === Страница «Для лока» (химия Warlock_Hud: купить готовое или скрафтить) ===
  local lockchemPanel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.lockchemPanel = lockchemPanel
  lockchemPanel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -44)
  lockchemPanel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -10, 10)
  lockchemPanel:SetBackdrop(BACKDROP_MAIN)
  lockchemPanel:SetBackdropColor(0.04, 0.05, 0.09, 0.96)
  lockchemPanel:SetBackdropBorderColor(0.38, 0.18, 0.48, 1.0)
  lockchemPanel:Hide()

  if NS.WarlockChem and NS.WarlockChem.Build then
    NS.WarlockChem.Build(lockchemPanel, {
      isAHOpen = function() return state.isAHOpen end,
      saveScannedLevels = function(iid, name, levels)
        H.EnsureCatalogMaps()
        local catItem = (idToItemCache and idToItemCache[iid]) or { id = iid, name = name or ("Item #" .. tostring(iid)), cat = "consumables" }
        state.scannedData[iid] = { item = catItem, levels = levels }
        H.RecordPriceHistory(iid, levels)
      end,
    })
  end

  -- === Страница «Ящики» (справочник всех 30 Перехваченных ящиков + расчёт заполнения + 2-шаговая покупка) ===
  local cratesPanel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.cratesPanel = cratesPanel
  cratesPanel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -44)
  cratesPanel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -10, 10)
  cratesPanel:SetBackdrop(BACKDROP_MAIN)
  cratesPanel:SetBackdropColor(0.04, 0.06, 0.09, 0.96)
  cratesPanel:SetBackdropBorderColor(0.14, 0.36, 0.34, 1.0)
  cratesPanel:Hide()

  if NS.Crates and NS.Crates.Build then
    NS.Crates.Build(cratesPanel, {
      isAHOpen = function() return state.isAHOpen end,
      getCachedLevels = function(iid)
        local e = state.scannedData[iid] or state.bagScannedData[iid]
        return e and e.levels or nil
      end,
      saveScannedLevels = function(iid, name, levels)
        H.EnsureCatalogMaps()
        local catItem = (idToItemCache and idToItemCache[iid]) or { id = iid, name = name or ("Item #" .. tostring(iid)), cat = "crates" }
        state.scannedData[iid] = { item = catItem, levels = levels }
        H.RecordPriceHistory(iid, levels)
      end,
      getRefPrice = function(iid)
        H.EnsureCatalogMaps()
        local it = idToItemCache and idToItemCache[iid]
        return it and it.ref or nil
      end,
      openInBuyTab = function(iid)
        if SwitchPage then SwitchPage("gaps") end
        if iid then
          state.selectedItemID = iid
          UI.RefreshDealList()
          UI.RefreshRightPanel()
          if state.isAHOpen then H.RefreshSelectedSingle() end
        end
      end,
    })
  end

  -- === Страница «Алхимия» (профит крафта + выученные рецепты + раскрывающиеся реагенты + выкуп) ===
  local alchemyPanel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.alchemyPanel = alchemyPanel
  alchemyPanel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -44)
  alchemyPanel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -10, 10)
  alchemyPanel:SetBackdrop(BACKDROP_MAIN)
  alchemyPanel:SetBackdropColor(0.04, 0.06, 0.09, 0.96)
  alchemyPanel:SetBackdropBorderColor(0.12, 0.40, 0.28, 1.0)
  alchemyPanel:Hide()

  if NS.Alchemy and NS.Alchemy.Build then
    NS.Alchemy.Build(alchemyPanel, {
      isAHOpen = function() return state.isAHOpen end,
      getCachedLevels = function(iid)
        local e = state.scannedData[iid] or state.bagScannedData[iid]
        return e and e.levels or nil
      end,
      saveScannedLevels = function(iid, name, levels)
        H.EnsureCatalogMaps()
        local catItem = (idToItemCache and idToItemCache[iid]) or { id = iid, name = name or ("Item #" .. tostring(iid)), cat = "consumables" }
        state.scannedData[iid] = { item = catItem, levels = levels }
        H.RecordPriceHistory(iid, levels)
      end,
      getRefPrice = function(iid)
        H.EnsureCatalogMaps()
        local it = idToItemCache and idToItemCache[iid]
        return it and it.ref or nil
      end,
      getItemName = function(iid)
        H.EnsureCatalogMaps()
        return idToNameCache and idToNameCache[iid] or nil
      end,
      getCatalogItem = function(iid)
        H.EnsureCatalogMaps()
        return idToItemCache and idToItemCache[iid] or nil
      end,
      calcDeposit = function(iid, dur, qty)
        return H.CalcDepositSafe(iid, dur, qty)
      end,
      postCommodity = function(iid, qty, unitCopper, duration, name)
        if not state.isAHOpen then
          return false, "Сначала открой аукцион у аукциониста!"
        end
        local loc = H.FindBagItemLocation(iid)
        if not loc then
          return false, "Не найден предмет в сумках (возможно, слот заблокирован)."
        end
        local depEst = H.CalcDepositSafe(iid, duration, qty)
        state.pendingPost = true
        state.pendingPostInfo = {
          itemID = iid,
          qty = qty,
          unitCopper = unitCopper,
          dep = depEst,
          duration = duration,
          name = name or "",
          fromAlchemy = true,
        }
        local ok, res = pcall(C_AuctionHouse.PostCommodity, loc, duration, qty, unitCopper)
        if ok then
          if res == true then
            if AuctionHouseFrame and AuctionHouseFrame.CommoditiesSellFrame and AuctionHouseFrame.CommoditiesSellFrame.CachePendingPost then
              pcall(AuctionHouseFrame.CommoditiesSellFrame.CachePendingPost, AuctionHouseFrame.CommoditiesSellFrame, loc, duration, qty, unitCopper)
            end
            return true, "Подтверди выставление во всплывающем окне WoW!"
          end
          return true, string.format("Выставляю %s x%d по %s...", name or "Лот", qty, NS.FormatMoneyPlain(unitCopper))
        else
          state.pendingPost = false
          state.pendingPostInfo = nil
          return false, "Ошибка выставления: " .. tostring(res)
        end
      end,
      openInBuyTab = function(iid)
        if SwitchPage then SwitchPage("gaps") end
        if iid then
          state.selectedItemID = iid
          UI.RefreshDealList()
          UI.RefreshRightPanel()
          if state.isAHOpen then H.RefreshSelectedSingle() end
        end
      end,
    })
  end

  -- === Страница «Тренды» (рыночный календарь по часам, дням недели и 30 дням) ===
  local trendsPanel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.trendsPanel = trendsPanel
  trendsPanel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -44)
  trendsPanel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -10, 10)
  trendsPanel:SetBackdrop(BACKDROP_MAIN)
  trendsPanel:SetBackdropColor(0.04, 0.06, 0.09, 0.96)
  trendsPanel:SetBackdropBorderColor(0.10, 0.34, 0.46, 1.0)
  trendsPanel:Hide()

  if NS.Trends and NS.Trends.Build then
    NS.Trends.Build(trendsPanel, {
      isAHOpen = function() return state.isAHOpen end,
      openDemandTab = function()
        if SwitchPage then SwitchPage("demand") end
      end,
      saveScannedLevels = function(iid, name, levels)
        H.EnsureCatalogMaps()
        local catItem = (idToItemCache and idToItemCache[iid]) or { id = iid, name = name or ("Item #" .. tostring(iid)), cat = "trends" }
        state.scannedData[iid] = { item = catItem, levels = levels }
        H.RecordPriceHistory(iid, levels)
      end,
    })
  end

  -- === Страница «Распыл» (живой сканер зелёнки и синьки под распыл) ===
  local dePanel = CreateFrame("Frame", nil, mainFrame, "BackdropTemplate")
  refs.dePanel = dePanel
  dePanel:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 10, -44)
  dePanel:SetPoint("BOTTOMRIGHT", mainFrame, "BOTTOMRIGHT", -10, 10)
  dePanel:SetBackdrop(BACKDROP_MAIN)
  dePanel:SetBackdropColor(0.04, 0.06, 0.09, 0.96)
  dePanel:SetBackdropBorderColor(0.38, 0.16, 0.52, 1.0)
  dePanel:Hide()

  if NS.Disenchant and NS.Disenchant.Build then
    NS.Disenchant.Build(dePanel, {
      isAHOpen = function() return state.isAHOpen end,
      getScannedLevels = function(iid)
        local sc = state.scannedData[iid] or state.bagScannedData[iid]
        return sc and sc.levels or nil
      end,
      saveScannedLevels = function(iid, name, levels)
        H.EnsureCatalogMaps()
        local catItem = (idToItemCache and idToItemCache[iid]) or { id = iid, name = name or ("Item #" .. tostring(iid)), cat = "enchant" }
        state.scannedData[iid] = { item = catItem, levels = levels }
        H.RecordPriceHistory(iid, levels)
      end,
      hideMainFrame = function()
        if mainFrame and mainFrame:IsShown() then mainFrame:Hide() end
      end,
      restoreBlizzardAH = function()
        H.RestoreBlizzardAH()
      end,
      createFlatButton = H.CreateFlatButton,
      createInputBox = H.CreateInputBox,
    })
  end

  -- === Верхняя панель вкладки «Мои лоты» (текущие сделки: на продаже + куплено/ждёт почту) ===
  local activeTopBar = CreateFrame("Frame", nil, mainFrame)
  refs.activeTopBar = activeTopBar
  activeTopBar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, -36)
  activeTopBar:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, -36)
  activeTopBar:SetHeight(86)
  activeTopBar:Hide()

  local activeTopHdr = activeTopBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  activeTopHdr:SetPoint("TOPLEFT", activeTopBar, "TOPLEFT", 14, -10)
  activeTopHdr:SetText("|cffff8a65Мои лоты (текущие сделки)|r  |cff94a3b8— активные лоты на ауке и проданные (ждут доставку на почту)|r")

  refs.activeSummaryBar = activeTopBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.activeSummaryBar:SetPoint("TOPLEFT", activeTopBar, "TOPLEFT", 14, -30)
  refs.activeSummaryBar:SetText("|cff94a3b8Нажми «Обновить список», затем «Проверить перебития» — покажу хвосты и советы!|r")

  local btnQueryOwned = H.CreateFlatButton(activeTopBar, 92, 26, "Обновить", 0.14, 0.22, 0.30)
  btnQueryOwned:SetPoint("TOPLEFT", activeTopBar, "TOPLEFT", 14, -54)
  btnQueryOwned:SetScript("OnClick", function()
    if not state.isAHOpen then
      H.SetStatus("Открой аукцион у аукциониста, чтобы загрузить свои лоты!", 1.0, 0.45, 0.45)
      return
    end
    H.SafeQueryOwnedAuctions(0)
    H.SetStatus("Запрашиваю полный список твоих активных и проданных лотов у сервера...", 0.3, 0.85, 1.0)
  end)

  refs.checkUndercutBtn = H.CreateFlatButton(activeTopBar, 102, 26, "Проверить", 0.44, 0.24, 0.14)
  refs.checkUndercutBtn:SetPoint("LEFT", btnQueryOwned, "RIGHT", 6, 0)
  refs.checkUndercutBtn:SetScript("OnClick", function()
    if NS.Scanner.IsRunning() then
      NS.Scanner.Stop()
      refs.checkUndercutBtn:SetText("Проверить")
      refs.checkUndercutBtn:SetBackdropColor(0.44, 0.24, 0.14, 1.0)
      return
    end
    if not state.isAHOpen then
      H.SetStatus("Открой аукцион у аукциониста, чтобы проверить перебития!", 1.0, 0.45, 0.45)
      return
    end
    local uniq = {}
    local list = {}
    for _, lot in ipairs(state.ownedLots) do
      if lot.status == 0 and lot.id and lot.id > 0 and not uniq[lot.id] then
        uniq[lot.id] = true
        table.insert(list, { id = lot.id, name = lot.name or ("#" .. lot.id) })
      end
    end
    if #list == 0 then
      H.SetStatus("Активных лотов на продаже нет (или сначала нажми «Обновить список»).", 1.0, 0.75, 0.3)
      return
    end
    refs.checkUndercutBtn:SetText("Стоп")
    refs.checkUndercutBtn:SetBackdropColor(0.65, 0.18, 0.18, 1.0)
    H.SetStatus(string.format("Проверяю живые стаканы для %d твоих товаров...", #list), 1.0, 0.75, 0.35)
    NS.Scanner.StartBatch(
      list,
      function(item, levels)
        state.scannedData[item.id] = { item = item, levels = levels }
        H.RecordPriceHistory(item.id, levels)
        H.RebuildDealsAndRefresh()
      end,
      function(idx, total, item)
        H.SetStatus(string.format("Проверка перебитий %d / %d: %s", idx, total, item.name), 1.0, 0.75, 0.35)
      end,
      function()
        refs.checkUndercutBtn:SetText("Проверить")
        refs.checkUndercutBtn:SetBackdropColor(0.44, 0.24, 0.14, 1.0)
        H.SetStatus("Перебития проверены! Можно массово снимать кнопками справа или смотреть советы.", 0.2, 0.95, 0.55)
        if H.UpdateActiveBatchCancelButtons then H.UpdateActiveBatchCancelButtons() end
      end
    )
  end)

  local function MakeBatchCancelBtn(parent, anchor, w, label, kind, title, titleR, titleG, titleB, extraLine)
    local b = H.CreateFlatButton(parent, w, 26, label, 0.16, 0.18, 0.22)
    b:SetPoint("LEFT", anchor, "RIGHT", 6, 0)
    b:Disable()
    b:SetScript("OnClick", function()
      H.CancelNextInActiveQueue(kind)
    end)
    b:SetScript("OnEnter", function(self)
      if self:IsEnabled() then self:SetBackdropBorderColor(titleR, titleG, titleB, 1.0) end
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine(title .. " (1 клик = 1 лот)", titleR, titleG, titleB)
      if extraLine then
        GameTooltip:AddLine(extraLine, 0.35, 0.95, 0.65, true)
      end
      GameTooltip:AddLine("Зелёные «Жди продажу» (FIRST) и красные «ЖДИ» (HOLD) НЕ трогает!" , 0.35, 0.95, 0.55)
      local qs = H.BuildActiveCancelQueues()
      local q = qs[kind] or {}
      if #q == 0 then
        GameTooltip:AddLine("Лотов в этой группе нет (нажми «Проверить»).", 0.85, 0.85, 0.9)
      else
        GameTooltip:AddLine("В очереди на снятие:", 0.85, 0.9, 1.0)
        for i = 1, math.min(5, #q) do
          GameTooltip:AddLine(string.format("  %d. %s (%s)", i, q[i].name, NS.FormatMoneyPlain(q[i].price)), 0.92, 0.92, 0.92)
        end
        if #q > 5 then
          GameTooltip:AddLine(string.format("  ...и ещё %d шт.", #q - 5), 0.7, 0.78, 0.88)
        end
      end
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
      self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
      GameTooltip:Hide()
    end)
    return b
  end

  refs.cancelRepostBtn   = MakeBatchCancelBtn(activeTopBar, refs.checkUndercutBtn, 186, "Переставить выгодные (0)", "repost", "Переставить только выгодные (REPOST)",        0.25, 0.95, 0.65, "Снимает только лоты с советом ПЕРЕСТАВИТЬ. После последнего сам откроет «Продажу» и запустит «Скан: Купленное»!")
  refs.cancelTailBtn     = MakeBatchCancelBtn(activeTopBar, refs.cancelRepostBtn,  132, "Купи хвост (0)",           "tail",   "Снять только голубые «КУПИ ХВОСТ»",           0.0,  0.90, 1.0)
  refs.cancelHoldBtn     = MakeBatchCancelBtn(activeTopBar, refs.cancelTailBtn,    142, "ЖДИ в минус (0)",          "hold",   "Снять только красные «ЖДИ (в минус)»",        1.0,  0.45, 0.45)
  refs.cancelUndercutBtn = MakeBatchCancelBtn(activeTopBar, refs.cancelHoldBtn,    156, "Снять «Перебили» (0)",     "all",    "Снять ВСЕ перебитые (Переставить+Хвост+ЖДИ)", 0.95, 0.55, 0.90)

  -- === Верхняя панель вкладки «Снайпер» (накопительный список купленных и избранных лотов) ===
  local sniperTopBar = CreateFrame("Frame", nil, mainFrame)
  refs.sniperTopBar = sniperTopBar
  sniperTopBar:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 0, -36)
  sniperTopBar:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", 0, -36)
  sniperTopBar:SetHeight(86)
  sniperTopBar:Hide()

  refs.sniperHdrText = sniperTopBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  refs.sniperHdrText:SetPoint("TOPLEFT", sniperTopBar, "TOPLEFT", 14, -10)
  refs.sniperHdrText:SetText("|cffffd100Скальпинг (0)|r  |cff94a3b8— дырок сейчас: 0 • ПКМ = убрать|r")

  -- Правый ряд сверху: кнопки управления списком (ТОП-20 База / + Из скана / + Из сумки / Импорт / Очистить)
  local clearConfirmAt = 0
  local btnSniperClear = H.CreateFlatButton(sniperTopBar, 72, 22, "Очистить", 0.42, 0.14, 0.14)
  btnSniperClear:SetPoint("TOPRIGHT", sniperTopBar, "TOPRIGHT", -12, -8)
  btnSniperClear:SetScript("OnClick", function(self)
    local nowT = (GetTime and GetTime()) or time()
    if (nowT - clearConfirmAt) <= 4.0 then
      clearConfirmAt = 0
      self:SetText("Очистить")
      self:SetBackdropColor(0.42, 0.14, 0.14, 1.0)
      if NS.Sniper then NS.Sniper.Clear(state.db) end
      UpdateSniperBtnVisual()
      H.RebuildDealsAndRefresh()
      H.SetStatus("Список «Скальпинга» полностью очищен.", 1.0, 0.78, 0.35)
    else
      clearConfirmAt = nowT
      self:SetText("Точно?")
      self:SetBackdropColor(0.75, 0.16, 0.16, 1.0)
      H.SetStatus("Нажми «Точно?» ещё раз в течение 4 сек, чтобы очистить весь список Скальпинга.", 1.0, 0.55, 0.35)
      if C_Timer and C_Timer.After then
        C_Timer.After(4.1, function()
          if clearConfirmAt > 0 and (((GetTime and GetTime()) or time()) - clearConfirmAt) >= 4.0 then
            clearConfirmAt = 0
            self:SetText("Очистить")
            self:SetBackdropColor(0.42, 0.14, 0.14, 1.0)
          end
        end)
      end
    end
  end)

  local btnSniperIO = H.CreateFlatButton(sniperTopBar, 88, 22, "Импорт/Эксп", 0.24, 0.18, 0.42)
  btnSniperIO:SetPoint("RIGHT", btnSniperClear, "LEFT", -5, 0)
  btnSniperIO:SetScript("OnClick", function()
    if NS.Sniper and NS.Sniper.OpenImportExportModal then
      NS.Sniper.OpenImportExportModal(state.db, function()
        UpdateSniperBtnVisual()
        H.RebuildDealsAndRefresh()
      end)
    end
  end)

  local btnSniperBag = H.CreateFlatButton(sniperTopBar, 82, 22, "+ Из сумки", 0.08, 0.38, 0.48)
  btnSniperBag:SetPoint("RIGHT", btnSniperIO, "LEFT", -5, 0)
  btnSniperBag:SetScript("OnClick", function()
    if NS.Sniper and NS.Sniper.OpenBagPickerModal then
      NS.Sniper.OpenBagPickerModal(state.db, function()
        UpdateSniperBtnVisual()
        H.RebuildDealsAndRefresh()
      end)
    end
  end)

  local btnSniperFromScan = H.CreateFlatButton(sniperTopBar, 82, 22, "+ Из скана", 0.08, 0.44, 0.34)
  btnSniperFromScan:SetPoint("RIGHT", btnSniperBag, "LEFT", -5, 0)
  btnSniperFromScan:SetScript("OnClick", function()
    local scanDeals = {}
    local cfg = H.GetCurrentConfig()
    for iid, entry in pairs(state.scannedData or {}) do
      if entry and entry.item and entry.levels then
        local d = NS.Analyzer.AnalyzeOrderBook(entry.levels, H.BuildItemAnalyzeConfig(entry.item, cfg, false))
        if d then
          local avgBuy = (d.buyQty and d.buyQty > 0) and math.floor((d.totalCost or 0) / d.buyQty + 0.5) or (d.firstPrice or 0)
          local _, _, _, isHigh, isLow = H.EvalHighsRisk(iid, entry.item, avgBuy)
          d.item = entry.item
          d.isHigh = isHigh
          d.isLow = isLow
          table.insert(scanDeals, d)
        end
      end
    end
    if #scanDeals == 0 then
      H.SetStatus("Сначала сделай скан во вкладке «Скупка» — и я заберу лучшие безопасные лоты сюда!", 1.0, 0.78, 0.30)
      return
    end
    local wMax = (state.db and tonumber(state.db.watchlistMax)) or 25
    local added, tot = NS.Sniper.MergeFromScan(state.db, scanDeals, wMax, 5)
    UpdateSniperBtnVisual()
    H.RebuildDealsAndRefresh()
    H.SetStatus(string.format("Из последнего скана добавлено +%d лучших лотов из разных групп (всего в Скальпинге: %d)!", added, tot), 0.25, 0.95, 0.55)
  end)

  local btnGolden20 = H.CreateFlatButton(sniperTopBar, 102, 22, "Живой ТОП-25", 0.48, 0.32, 0.06)
  btnGolden20:SetPoint("RIGHT", btnSniperFromScan, "LEFT", -5, 0)
  btnGolden20:SetScript("OnClick", function()
    local targetN = (state.db and tonumber(state.db.watchlistMax)) or 25
    if NS.Sniper and NS.Sniper.BuildLiveTop25 then
      local cnt = NS.Sniper.BuildLiveTop25(state.db, state.scannedData, H.IsFlatOneCopperItem, targetN)
      UpdateSniperBtnVisual()
      H.RebuildDealsAndRefresh()
      H.SetStatus(string.format("Собран «Живой ТОП-%d» по твоим плюсам за 14д и свежему спросу сервера! Жми «Скан списка»!", cnt), 1.0, 0.85, 0.25)
    elseif NS.Sniper and NS.Sniper.ApplyGoldenPreset then
      local cnt = NS.Sniper.ApplyGoldenPreset(state.db)
      UpdateSniperBtnVisual()
      H.RebuildDealsAndRefresh()
      H.SetStatus(string.format("Собран список из %d товаров! Жми «Скан списка»!", cnt), 1.0, 0.85, 0.25)
    end
  end)
  btnGolden20:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(1.0, 0.85, 0.25, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Пересобрать «Живой ТОП-25» под текущий рынок", 1.0, 0.85, 0.25)
    GameTooltip:AddLine("Автоматически отбирает 25 лучших товаров прямо сейчас:", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("• Поднимает наверх твои реальные плюсы за последние 14 дней", 0.35, 0.95, 0.65)
    GameTooltip:AddLine("• Учитывает живой спрос сервера, лёгкий залог (1c) и свежие дырки", 0.4, 0.85, 1.0)
    GameTooltip:AddLine("• Автоматически отсекает минусовые, зависающие и дорогие медленные", 1.0, 0.65, 0.40)
    GameTooltip:Show()
  end)
  btnGolden20:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  -- Нижний ряд sniperTopBar: Скан списка | Авто (15с) | сек | Авто из скана | + Добавить по имени / Shift+клик
  refs.sniperScanAllBtn = H.CreateFlatButton(sniperTopBar, 112, 26, "Скан списка", 0.0, 0.48, 0.56)
  refs.sniperScanAllBtn:SetPoint("TOPLEFT", sniperTopBar, "TOPLEFT", 14, -50)
  refs.sniperScanAllBtn:SetScript("OnClick", function()
    if NS.Scanner.IsRunning() then
      NS.Scanner.Stop()
      refs.sniperScanAllBtn:SetText("Скан списка")
      refs.sniperScanAllBtn:SetBackdropColor(0.0, 0.48, 0.56, 1.0)
      return
    end
    H.StartSniperBatchScan()
  end)

  refs.sniperAutoBtn = H.CreateFlatButton(sniperTopBar, 118, 26, "Авто", 0.46, 0.30, 0.06)
  refs.sniperAutoBtn:SetPoint("LEFT", refs.sniperScanAllBtn, "RIGHT", 8, 0)
  refs.sniperAutoBtn:SetScript("OnClick", function()
    if state.sniperRunning then
      StopSniper(false)
    else
      StartSniper()
    end
  end)

  local sniperSec2 = H.CreateInputBox(sniperTopBar, 30, 24, tostring(state.db.scalpIntervalSec ~= nil and state.db.scalpIntervalSec or 0))
  refs.sniperSec2 = sniperSec2
  sniperSec2:SetPoint("LEFT", refs.sniperAutoBtn, "RIGHT", 4, 0)
  sniperSec2:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    local v = tonumber(self:GetText())
    if v then
      local cl = math.max(0, math.min(5, math.floor(v)))
      state.db.scalpIntervalSec = cl
      state.db.sniperInterval = cl
      self:SetText(tostring(cl))
      if refs.sniperSecInput then refs.sniperSecInput:SetText(tostring(cl)) end
      UpdateSniperBtnVisual()
    end
  end)
  sniperSec2:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Минимальная пауза между товарами (0–5с)", 1.0, 0.85, 0.25)
    GameTooltip:AddLine("0 = максимальная скорость (полный круг по 24 товарам за ~12–25с).", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("Троттлинг WoW соблюдается автоматически!", 0.35, 0.95, 0.60)
    GameTooltip:Show()
  end)
  sniperSec2:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local autoFeedCb = CreateFrame("CheckButton", nil, sniperTopBar, "UICheckButtonTemplate")
  refs.autoFeedScalpCb = autoFeedCb
  autoFeedCb:SetSize(22, 22)
  autoFeedCb:SetPoint("LEFT", sniperSec2, "RIGHT", 10, 0)
  autoFeedCb:SetChecked(state.db.autoFeedScalpFromScan ~= false)
  local autoFeedLbl = autoFeedCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  autoFeedLbl:SetPoint("LEFT", autoFeedCb, "RIGHT", 2, 0)
  autoFeedLbl:SetText("|cff34d399Авто из скана|r")
  autoFeedCb:SetScript("OnClick", function(self)
    state.db.autoFeedScalpFromScan = self:GetChecked() and true or false
    H.SetStatus(state.db.autoFeedScalpFromScan and "После полного скана в «Скупке» лучшие безопасные сделки сами попадут в «Скальпинг»!" or "Авто-пополнение из полного скана выключено.", 0.3, 0.85, 1.0)
  end)
  autoFeedCb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Авто-пополнение «Скальпинга» из полного скана", 0.25, 0.95, 0.55)
    GameTooltip:AddLine("После завершения скана в «Скупке» автоматически подбирает сюда", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("лучшие безопасные товары из разных групп (лимит 25 шт, не более 5 из 1 группы).", 0.8, 0.9, 1.0)
    GameTooltip:Show()
  end)
  autoFeedCb:SetScript("OnLeave", function() GameTooltip:Hide() end)

  local btnSniperAdd = H.CreateFlatButton(sniperTopBar, 76, 24, "+ Добавить", 0.08, 0.44, 0.30)
  btnSniperAdd:SetPoint("TOPRIGHT", sniperTopBar, "TOPRIGHT", -12, -51)

  refs.sniperAddInput = H.CreateInputBox(sniperTopBar, 194, 24, "")
  refs.sniperAddInput:SetPoint("RIGHT", btnSniperAdd, "LEFT", -4, 0)
  refs.sniperAddInput:SetJustifyH("LEFT")
  refs.sniperAddInput:SetTextInsets(6, 6, 0, 0)
  local saddPh = refs.sniperAddInput:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  saddPh:SetPoint("LEFT", 6, 0)
  saddPh:SetText("Имя или Shift+клик...")
  refs.sniperAddInput:SetScript("OnTextChanged", function(self)
    if (self:GetText() or "") == "" then saddPh:Show() else saddPh:Hide() end
  end)

  local function DoAddToSniperFromInput()
    local q = refs.sniperAddInput:GetText() or ""
    if q == "" then return end
    local hits = (NS.Sniper and NS.Sniper.SearchItems)
      and NS.Sniper.SearchItems(q, state.scannedData, state.bagScannedData, state.db)
      or {}
    if #hits == 0 then
      H.SetStatus("Не нашёл «" .. q .. "» — попробуй Shift+клик по предмету из сумки или чата!", 1.0, 0.72, 0.30)
      return
    end
    local h = hits[1]
    NS.Sniper.Add(state.db, h.id, h.name, false)
    refs.sniperAddInput:SetText("")
    refs.sniperAddInput:ClearFocus()
    UpdateSniperBtnVisual()
    H.RebuildDealsAndRefresh()
    H.SetStatus("Добавлено в «Снайпер»: " .. h.name .. "!", 0.25, 0.95, 0.55)
  end
  btnSniperAdd:SetScript("OnClick", DoAddToSniperFromInput)
  refs.sniperAddInput:SetScript("OnEnterPressed", DoAddToSniperFromInput)

  -- Чистый порядок боковых закладок справа: Скупка, Скальп, Продажа, Мои лоты, Итоги | Справочник: Тренды, Ящики, Профессии
  -- (Калькулятор, 3 в ряд, Распыл и Таблица спроса полностью убраны из интерфейса!)
  local tabDefs = {
    { key = "gaps",   label = "Скупка",    r = 0.00, g = 0.44, b = 0.54, subtitle = "Скупка",                   side = true },
    { key = "sniper", label = "Скальп",    r = 0.52, g = 0.34, b = 0.06, subtitle = "Скальпинг (Проверенные)",  side = true },
    { key = "bag",    label = "Продажа",   r = 0.08, g = 0.34, b = 0.56, subtitle = "Продажа",                  side = true },
    { key = "active", label = "Мои лоты",  r = 0.46, g = 0.24, b = 0.14, subtitle = "Мои лоты",                 side = true },
    { key = "stats",  label = "Итоги",     r = 0.36, g = 0.22, b = 0.50, subtitle = "Итоги",                    side = true },
    { key = "trends",  label = "Тренды",    r = 0.06, g = 0.34, b = 0.50, subtitle = "Тренды и лучшие часы",     side = true, refGroup = true },
    { key = "crates",  label = "Ящики",     r = 0.08, g = 0.42, b = 0.36, subtitle = "Справочник ящиков",        side = true, refGroup = true },
    { key = "alchemy", label = "Алхимия",   r = 0.08, g = 0.46, b = 0.28, subtitle = "Алхимия",                  side = true, refGroup = true },
    { key = "profs",    label = "Профессии", r = 0.46, g = 0.32, b = 0.10, subtitle = "Профессии (1–300)",        side = true, refGroup = true },
    { key = "lockchem", label = "Для лока",  r = 0.38, g = 0.16, b = 0.48, subtitle = "Химия для Чернокнижника",  side = true, refGroup = true },
  }

  local function UpdateSideTabsVisual()
    for _, td in ipairs(tabDefs) do
      local tb = sideTabBtns[td.key]
      if tb then
        local txt = td.label
        if td.key == "sniper" then
          txt = string.format("Скальп (%d)", CountWatchlist())
        end
        if state.viewMode == td.key then
          tb:SetWidth(96)
          tb:SetBackdropColor(td.r, td.g, td.b, 1.0)
          tb:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
          tb.label:SetText("|cffffffff" .. txt .. "|r")
        else
          tb:SetWidth(86)
          tb:SetBackdropColor(0.08, 0.11, 0.16, 0.96)
          tb:SetBackdropBorderColor(0.24, 0.32, 0.42, 1.0)
          tb.label:SetText((td.key == "sniper" and "|cffffd100" or "|cffcbd5e1") .. txt .. "|r")
        end
      end
    end
  end

  SwitchPage = function(mode, skipAutoBagScan)
    state.viewMode = mode
    if refs.searchDropdown then refs.searchDropdown:Hide() end
    local sub = "Скупка"
    for _, td in ipairs(tabDefs) do
      if td.key == mode then sub = td.subtitle break end
    end
    if refs.titleText then
      refs.titleText:SetText("|cff00e5ffGapScanner|r  |cff94a3b8— " .. sub .. "|r")
    end

    -- Показываем только релевантные верхние бары и панели
    if refs.catBar then
      if mode == "gaps" or mode == "demand" then refs.catBar:Show() else refs.catBar:Hide() end
    end
    if refs.skipCb then
      if mode == "gaps" then refs.skipCb:Show() else refs.skipCb:Hide() end
    end
    if refs.buyFilterBar then
      if mode == "gaps" then refs.buyFilterBar:Show() else refs.buyFilterBar:Hide() end
    end
    if refs.calmCaption then
      if mode == "gaps" then refs.calmCaption:Show() else refs.calmCaption:Hide() end
    end
    if refs.statusText then
      refs.statusText:ClearAllPoints()
      refs.statusText:SetPoint("TOPLEFT", mainFrame, "TOPLEFT", 14, -126)
      refs.statusText:SetPoint("TOPRIGHT", mainFrame, "TOPRIGHT", (mode == "gaps") and -340 or -14, -126)
    end
    if refs.sniperTopBar then
      if mode == "sniper" then refs.sniperTopBar:Show() else refs.sniperTopBar:Hide() end
    end
    if refs.sellTopBar then
      if mode == "bag" then refs.sellTopBar:Show() else refs.sellTopBar:Hide() end
    end
    if refs.activeTopBar then
      if mode == "active" then refs.activeTopBar:Show() else refs.activeTopBar:Hide() end
    end
    if refs.demandTopBar then
      if mode == "demand" then refs.demandTopBar:Show() else refs.demandTopBar:Hide() end
    end
    if refs.statsTopBar then
      if mode == "stats" then refs.statsTopBar:Show() else refs.statsTopBar:Hide() end
    end

    local isProfs = (mode == "profs")
    local isCrates = (mode == "crates")
    local isAlchemy = (mode == "alchemy")
    local isTrends = (mode == "trends")
    local isDE = (mode == "de")
    local isLockChem = (mode == "lockchem")
    local isFullPanel = (isProfs or isCrates or isAlchemy or isLockChem or isTrends or isDE)
    if refs.profsPanel then
      if isProfs then refs.profsPanel:Show() else refs.profsPanel:Hide() end
    end
    if refs.lockchemPanel then
      if isLockChem then refs.lockchemPanel:Show() else refs.lockchemPanel:Hide() end
    end
    if refs.cratesPanel then
      if isCrates then refs.cratesPanel:Show() else refs.cratesPanel:Hide() end
    end
    if refs.alchemyPanel then
      if isAlchemy then refs.alchemyPanel:Show() else refs.alchemyPanel:Hide() end
    end
    if refs.trendsPanel then
      if isTrends then refs.trendsPanel:Show() else refs.trendsPanel:Hide() end
    end
    if refs.dePanel then
      if isDE then refs.dePanel:Show() else refs.dePanel:Hide() end
    end
    if refs.leftPanel then
      if isFullPanel then refs.leftPanel:Hide() else refs.leftPanel:Show() end
    end
    if refs.rightPanel then
      if isFullPanel then refs.rightPanel:Hide() else refs.rightPanel:Show() end
    end
    if refs.statusText then
      if isFullPanel then refs.statusText:Hide() else refs.statusText:Show() end
    end
    -- Кнопка «Калькулятор» доступна в шапке, а «3 в ряд» — на странице «Скупка»
    if refs.calcBtn then
      refs.calcBtn:Show()
    end
    if refs.match3Btn then
      if mode == "gaps" then refs.match3Btn:Show() else refs.match3Btn:Hide() end
    end

    UpdateSideTabsVisual()

    if mode == "gaps" then
      state.sortKey = "smart"
      state.sortDesc = true
      H.SetStatus("Вкладка «Скупка» — основной широкий скан! Жми «Сканировать» (или «Спокойный режим» в шапке).", 0.3, 0.85, 1.0)
      H.RebuildDealsAndRefresh()
    elseif mode == "sniper" then
      H.SetStatus("Вкладка «Скальпинг»: жми «Скан списка» или «Авто» — быстрый круговой мониторинг (~12–25с на круг)!", 1.0, 0.85, 0.25)
      H.RebuildDealsAndRefresh()
    elseif mode == "bag" then
      state.sortKey = "profit"
      state.sortDesc = true
      if (not skipAutoBagScan) and next(state.bagScannedData) == nil and state.isAHOpen and not NS.Scanner.IsRunning() then
        H.StartBagScan(true)
      else
        H.SetStatus("Вкладка «Продажа»: жми «Сканировать рюкзак», затем «Выставить все» (лоты помечены [ФЛИП] / [ФАРМ]).", 0.3, 0.85, 1.0)
        H.RebuildDealsAndRefresh()
      end
    elseif mode == "active" then
      H.SafeQueryOwnedAuctions(0)
      H.RefreshOwnedAuctionsCache()
      H.SetStatus("Вкладка «Мои лоты»: жми «Проверить перебития» — покажу кто перебил и стоит ли выкупать хвост!", 1.0, 0.78, 0.38)
      H.RebuildDealsAndRefresh()
    elseif mode == "demand" then
      H.RefreshLiveDemandData()
      state.sortKey = "demand"
      state.sortDesc = true
      H.SetStatus(string.format("Вкладка «Спрос» (%s • %s). Жми «Скан ТОП-40» или кликни по строке!", state.demandSyncSource, state.demandSyncTime or ""), 0.2, 0.95, 0.55)
      H.RebuildDealsAndRefresh()
    elseif mode == "stats" then
      state.selectedStatRow = nil
      if state.isAHOpen and (#(state.ownedLots or {}) == 0) then
        H.SafeQueryOwnedAuctions(0)
      end
      H.SetStatus("Вкладка «Итоги»: флипы (заработано / потеряно) и проданный фарм отдельно.", 0.85, 0.72, 1.0)
      H.RebuildDealsAndRefresh()
    elseif mode == "profs" then
      if NS.Professions and NS.Professions.Refresh then
        NS.Professions.Refresh()
      end
    elseif mode == "lockchem" then
      if NS.WarlockChem and NS.WarlockChem.Refresh then
        NS.WarlockChem.Refresh()
      end
    elseif mode == "crates" then
      if NS.Crates and NS.Crates.Refresh then
        NS.Crates.Refresh()
      end
    elseif mode == "alchemy" then
      if NS.Alchemy and NS.Alchemy.Refresh then
        NS.Alchemy.Refresh()
      end
    elseif mode == "trends" then
      if NS.Trends and NS.Trends.Refresh then
        NS.Trends.Refresh()
      end
    elseif mode == "de" then
      if NS.Disenchant and NS.Disenchant.Refresh then
        NS.Disenchant.Refresh()
      end
    end
  end

  local sideY = -44
  local refDivAdded = false
  for _, td in ipairs(tabDefs) do
    if td.side then
      if td.refGroup and not refDivAdded then
        refDivAdded = true
        sideY = sideY - 8
        local divLbl = mainFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        divLbl:SetPoint("TOPLEFT", mainFrame, "TOPRIGHT", 6, sideY)
        divLbl:SetText("|cff64748bСправочник|r")
        sideY = sideY - 16
      end
      local tb = H.CreateFlatButton(mainFrame, 86, 34, td.label, 0.08, 0.11, 0.16)
      tb:SetPoint("TOPLEFT", mainFrame, "TOPRIGHT", -1, sideY)
      tb:SetFrameLevel(mainFrame:GetFrameLevel() + 3)
      tb:SetScript("OnClick", function()
        if refs.moreMenu then refs.moreMenu:Hide() end
        SwitchPage(td.key)
      end)
      tb:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
        if state.viewMode ~= td.key then
          self:SetBackdropColor(td.r * 0.65, td.g * 0.65, td.b * 0.65, 1.0)
        end
      end)
      tb:SetScript("OnLeave", function()
        UpdateSideTabsVisual()
      end)
      sideTabBtns[td.key] = tb
      sideY = sideY - 38
    end
  end
  UpdateSideTabsVisual()

  -- Кликабельные заголовки 8 колонок + Excel-разделители (тянуть мышкой, двойной клик — автоподстройка!)
  local colHdr = CreateFrame("Frame", nil, leftPanel)
  refs.colHdr = colHdr
  colHdr:SetPoint("TOPLEFT", 4, -2)
  colHdr:SetPoint("TOPRIGHT", -24, -2)
  colHdr:SetHeight(22)
  local headers = {
    { key = "name",   title = "Товар",    x = 26,  w = 130, align = "LEFT" },
    { key = "demand", title = "Спрос",    x = 161, w = 44,  align = "RIGHT" },
    { key = "qty",    title = "Шт",       x = 210, w = 28,  align = "RIGHT" },
    { key = "from",   title = "От",       x = 243, w = 58,  align = "RIGHT" },
    { key = "wall",   title = "Стена",    x = 306, w = 58,  align = "RIGHT" },
    { key = "cost",   title = "Бюджет",   x = 369, w = 70,  align = "RIGHT" },
    { key = "profit", title = "+Проф/шт", x = 444, w = 70,  align = "RIGHT" },
    { key = "total",  title = "+Итого",   x = 519, w = 74,  align = "RIGHT" },
  }
  for _, h in ipairs(headers) do
    local hbtn = CreateFrame("Button", nil, colHdr)
    hbtn:SetPoint("LEFT", colHdr, "LEFT", h.x, 0)
    hbtn:SetSize(h.w, 20)
    hbtn.label = hbtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hbtn.label:SetAllPoints(hbtn)
    hbtn.label:SetJustifyH(h.align)
    hbtn.label:SetWordWrap(false)
    if hbtn.label.SetMaxLines then hbtn.label:SetMaxLines(1) end
    hbtn.label:SetText(h.title)
    hbtn:SetScript("OnClick", function()
      if state.viewMode == "stats" then
        if state.statsSortKey == h.key then
          state.statsSortDesc = not state.statsSortDesc
        else
          state.statsSortKey = h.key
          state.statsSortDesc = (h.key ~= "name")
        end
        H.RebuildDealsAndRefresh()
        return
      elseif state.viewMode == "active" then
        if state.activeSortKey == h.key then
          state.activeSortDesc = not state.activeSortDesc
        else
          state.activeSortKey = h.key
          state.activeSortDesc = (h.key ~= "name")
        end
        H.RebuildDealsAndRefresh()
        return
      end
      if state.sortKey == h.key then
        state.sortDesc = not state.sortDesc
      else
        state.sortKey = h.key
        state.sortDesc = (h.key ~= "name") -- для чисел сначала от большего к меньшему (v), для имён А-Я
      end
      H.SortDealsTable()
      H.UpdateHeaderSortVisuals()
      UI.RefreshDealList()
    end)
    hbtn:SetScript("OnEnter", function()
      local curTitle = H.GetHeaderTitleForMode(h.key, h.title)
      local activeSort = (state.viewMode == "stats") and state.statsSortKey
        or (state.viewMode == "active") and state.activeSortKey
        or state.sortKey
      if activeSort ~= h.key then
        hbtn.label:SetText("|cffffffff" .. curTitle .. "|r")
      end
      if h.key == "demand" and state.viewMode ~= "stats" and state.viewMode ~= "active" then
        GameTooltip:SetOwner(hbtn, "ANCHOR_TOP")
        GameTooltip:AddLine("Спрос — сколько штук продаётся в день (Forever-EU)", 0.0, 0.9, 1.0)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff34d399Зелёный (ХИТ):|r >= 1000 шт/день и выкуп >= 55% — улетает быстро!", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("|cff38bdf8Голубой (НОРМ):|r 250–999 шт/день и выкуп >= 40% — хорошо берут.", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("|cfffbbf24Жёлтый (СРЕД):|r 80–249 шт/день — может повисеть несколько часов.", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("|cffff7849Оранжевый (ТУХЛ):|r < 80 шт/день или выкуп < 25% — риск зависнуть!", 0.9, 0.9, 0.9)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Клик по заголовку — сортировка от большего к меньшему.", 0.65, 0.75, 0.85)
        GameTooltip:Show()
      elseif h.key == "total" and state.viewMode == "active" then
        GameTooltip:SetOwner(hbtn, "ANCHOR_TOP")
        GameTooltip:AddLine("Совет по твоему лоту", 1.0, 0.82, 0.35)
        GameTooltip:AddLine("|cff34d399ВЫКУП ХВОСТА:|r перед тобой мало штук — выгоднее выкупить их, не теряя депозит!", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("|cfffbbf24ПЕРЕСТАВИТЬ:|r хвост большой, но цена позволяет снять и переставить в плюс.", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("|cff94a3b8ЖДАТЬ:|r переставлять невыгодно (съест депозит/маржу) — пусть висит.", 0.9, 0.9, 0.9)
        GameTooltip:Show()
      elseif h.key == "total" and state.viewMode ~= "stats" and state.viewMode ~= "demand" then
        GameTooltip:SetOwner(hbtn, "ANCHOR_TOP")
        GameTooltip:AddLine("+Итого — чистый профит за всю пачку (после 5% комиссии)", 0.2, 0.95, 0.55)
        GameTooltip:AddLine("Считается по реальным ценам КАЖДОГО уровня стакана до стены,", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("если выкупить всё количество, которое рекомендует аддон.", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("Наведи на любую строку, чтобы увидеть варианты по уровням!", 0.65, 0.85, 1.0)
        GameTooltip:Show()
      end
    end)
    hbtn:SetScript("OnLeave", function()
      H.UpdateHeaderSortVisuals()
      GameTooltip:Hide()
    end)
    colHeaderBtns[h.key] = { btn = hbtn, baseTitle = h.title }
  end

  -- 7 вертикальных разделителей между колонками (ручной ресайз как в Excel + двойной клик = автоподстройка!)
  local activeDrag = nil
  for i = 1, #COL_ORDER - 1 do
    local leftKey = COL_ORDER[i]
    local rightKey = COL_ORDER[i + 1]
    local sp = CreateFrame("Button", nil, colHdr)
    sp:SetSize(8, 20)
    sp:SetFrameLevel(colHdr:GetFrameLevel() + 5)
    sp.line = sp:CreateTexture(nil, "OVERLAY")
    sp.line:SetSize(1, 14)
    sp.line:SetPoint("CENTER", sp, "CENTER", 0, 0)
    sp.line:SetColorTexture(0.28, 0.38, 0.50, 0.55)
    sp.lastClickTime = 0

    sp:SetScript("OnEnter", function(self)
      self.line:SetSize(2, 18)
      self.line:SetColorTexture(0.0, 0.9, 1.0, 1.0)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:AddLine("Изменить ширину столбца (как в Excel)", 0.0, 0.9, 1.0)
      GameTooltip:AddLine("Зажми и тяни влево/вправо • Двойной клик — автоподстройка", 0.85, 0.85, 0.85)
      GameTooltip:Show()
    end)
    sp:SetScript("OnLeave", function(self)
      if not activeDrag or activeDrag.splitter ~= self then
        self.line:SetSize(1, 14)
        self.line:SetColorTexture(0.28, 0.38, 0.50, 0.55)
      end
      GameTooltip:Hide()
    end)
    sp:SetScript("OnMouseDown", function(self, btn)
      if btn ~= "LeftButton" then return end
      local now = GetTime and GetTime() or 0
      if (now - (self.lastClickTime or 0)) <= 0.35 then
        self.lastClickTime = 0
        H.AutoFitColumns()
        return
      end
      self.lastClickTime = now

      local L = lastColLayout or H.ComputeColumnLayout(H.GetLeftContentWidth())
      local startWidths = {}
      for _, k in ipairs(COL_ORDER) do
        startWidths[k] = L[k] and L[k][2] or COL_MIN_W[k]
      end
      local cx = GetCursorPosition()
      local effScale = (mainFrame and mainFrame:GetEffectiveScale()) or 1
      activeDrag = {
        splitter = self,
        leftKey = leftKey,
        rightKey = rightKey,
        startX = cx,
        scale = effScale,
        startWidths = startWidths,
      }
      colHdr:SetScript("OnUpdate", function()
        if not activeDrag then return end
        local curX = GetCursorPosition()
        local rawDx = math.floor((curX - activeDrag.startX) / activeDrag.scale + 0.5)
        local lk = activeDrag.leftKey
        local rk = activeDrag.rightKey
        local swL = activeDrag.startWidths[lk]
        local swR = activeDrag.startWidths[rk]

        local minDx = math.max(COL_MIN_W[lk] - swL, swR - COL_MAX_W[rk])
        local maxDx = math.min(COL_MAX_W[lk] - swL, swR - COL_MIN_W[rk])
        local dx = math.max(minDx, math.min(maxDx, rawDx))

        local nextW = {}
        for _, k in ipairs(COL_ORDER) do
          nextW[k] = activeDrag.startWidths[k]
        end
        nextW[lk] = swL + dx
        nextW[rk] = swR - dx
        state.db.colWidths = nextW
        H.ApplyLeftTableLayout()
      end)
    end)
    sp:SetScript("OnMouseUp", function(self)
      if activeDrag then
        colHdr:SetScript("OnUpdate", nil)
        activeDrag = nil
      end
      self.line:SetSize(1, 14)
      self.line:SetColorTexture(0.28, 0.38, 0.50, 0.55)
    end)
    colSplitters[i] = sp
  end

  -- Мини-кнопка автоподстройки [=] в правом верхнем углу таблицы (над скроллбаром)
  local autoFitBtn = H.CreateFlatButton(leftPanel, 20, 18, "=", 0.10, 0.22, 0.30)
  autoFitBtn:SetPoint("TOPRIGHT", leftPanel, "TOPRIGHT", -3, -4)
  autoFitBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  autoFitBtn:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" then
      H.ResetColumnWidths()
    else
      H.AutoFitColumns()
    end
  end)
  autoFitBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Автоподстройка ширины столбцов (как в Excel)", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("Левый клик: подогнать все колонки под текст", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("Правый клик: сбросить ширины по умолчанию", 0.75, 0.85, 0.95)
    GameTooltip:AddLine("Также можно тянуть границы между колонками мышкой!", 0.65, 0.95, 0.75)
    GameTooltip:Show()
  end)
  autoFitBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)
  H.UpdateHeaderSortVisuals()

  local scrollFrame = CreateFrame("ScrollFrame", "GapScannerScrollFrame", leftPanel, "UIPanelScrollFrameTemplate")
  scrollFrame:SetPoint("TOPLEFT", leftPanel, "TOPLEFT", 4, -26)
  scrollFrame:SetPoint("BOTTOMRIGHT", leftPanel, "BOTTOMRIGHT", -24, 4)

  refs.scrollChild = CreateFrame("Frame", nil, scrollFrame)
  refs.scrollChild:SetWidth(522)
  refs.scrollChild:SetHeight(1)
  scrollFrame:SetScrollChild(refs.scrollChild)

  refs.emptyText = leftPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  refs.emptyText:SetPoint("CENTER", leftPanel, "CENTER", -10, 0)
  refs.emptyText:SetWidth(460)
  refs.emptyText:SetJustifyH("CENTER")
  refs.emptyText:SetTextColor(0.65, 0.72, 0.80)

  H.ApplyLeftTableLayout()

  refs.rightIcon = rightPanel:CreateTexture(nil, "ARTWORK")
  refs.rightIcon:SetSize(28, 28)
  refs.rightIcon:SetPoint("TOPLEFT", 10, -10)

  refs.rightTitle = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  refs.rightTitle:SetPoint("LEFT", refs.rightIcon, "RIGHT", 8, 0)
  refs.rightTitle:SetPoint("RIGHT", rightPanel, "RIGHT", -84, 0)
  refs.rightTitle:SetJustifyH("LEFT")
  refs.rightTitle:SetWordWrap(false)

  refs.refreshOneBtn = H.CreateFlatButton(rightPanel, 74, 22, "Обновить", 0.14, 0.22, 0.30)
  refs.refreshOneBtn:SetPoint("TOPRIGHT", rightPanel, "TOPRIGHT", -8, -12)
  refs.refreshOneBtn:SetScript("OnClick", H.RefreshSelectedSingle)

  refs.bookHdr = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  refs.bookHdr:SetPoint("TOPLEFT", 10, -44)
  refs.bookHdr:SetText("Живой стакан (первые 8 уровней):")

  -- Панель выбора периода (видна только во вкладке «Итоги»)
  refs.statsPeriodBar = CreateFrame("Frame", nil, rightPanel)
  refs.statsPeriodBar:SetPoint("TOPLEFT", 8, -184)
  refs.statsPeriodBar:SetPoint("TOPRIGHT", -8, -184)
  refs.statsPeriodBar:SetHeight(28)
  refs.statsPeriodBar:Hide()

  local periodBtns = {}
  local function UpdatePeriodButtonsVisual()
    for d, b in pairs(periodBtns) do
      if state.statsDays == d then
        b:SetBackdropColor(0.34, 0.22, 0.52, 1.0)
        b:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
      else
        b:SetBackdropColor(0.12, 0.15, 0.20, 1.0)
        b:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
      end
    end
  end

  local pDefs = {
    { d = "today", text = "Сегодня", x = 2,   w = 78 },
    { d = 1,       text = "24 часа", x = 84,  w = 76 },
    { d = 7,       text = "7 дней",  x = 164, w = 74 },
    { d = 0,       text = "Всё",     x = 242, w = 80 },
  }
  for _, pd in ipairs(pDefs) do
    local pb = H.CreateFlatButton(refs.statsPeriodBar, pd.w, 22, pd.text, 0.12, 0.15, 0.20)
    pb:SetPoint("LEFT", refs.statsPeriodBar, "LEFT", pd.x, 0)
    pb:SetScript("OnClick", function()
      state.statsDays = pd.d
      state.selectedStatRow = nil
      UpdatePeriodButtonsVisual()
      H.RebuildDealsAndRefresh()
    end)
    periodBtns[pd.d] = pb
  end
  UpdatePeriodButtonsVisual()

  -- Динамический столбчатый график (Часы / Дни / Нед / Мес + Флип / Всё)
  if NS.Charts and NS.Charts.CreateBarChart then
    refs.statsChart = NS.Charts.CreateBarChart(rightPanel, 326, 176, function(cMode)
      if state.db and state.db.ledger and refs.statsChart then
        local buckets = NS.Stats.BuildChartBuckets(state.db.ledger, cMode, H.GetKnownBuyPrice)
        refs.statsChart:Render(buckets)
      end
    end)
    refs.statsChart:SetPoint("TOPLEFT", rightPanel, "TOPLEFT", 8, -216)
    refs.statsChart:SetPoint("TOPRIGHT", rightPanel, "TOPRIGHT", -8, -216)
    refs.statsChart:Hide()
  end

  for i = 1, 8 do
    local fs = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", 12, -60 - (i - 1) * 15)
    fs:SetPoint("TOPRIGHT", -10, -60 - (i - 1) * 15)
    fs:SetJustifyH("LEFT")
    levelLabels[i] = fs
  end

  refs.rightSummary = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.rightSummary:SetPoint("TOPLEFT", 10, -186)
  refs.rightSummary:SetPoint("TOPRIGHT", -10, -186)
  refs.rightSummary:SetJustifyH("LEFT")

  -- Простой и понятный блок ПОКУПКИ (1 поле Кол-во + 1 кнопка Купить, без лишних «этапных» кнопок!)
  local buyBox = CreateFrame("Frame", nil, rightPanel, "BackdropTemplate")
  refs.buyBox = buyBox
  buyBox:SetPoint("TOPLEFT", 8, -252)
  buyBox:SetPoint("TOPRIGHT", -8, -252)
  buyBox:SetHeight(60)
  buyBox:SetBackdrop(BACKDROP_MAIN)
  buyBox:SetBackdropColor(0.05, 0.12, 0.10, 0.9)
  buyBox:SetBackdropBorderColor(0.15, 0.45, 0.35, 0.9)

  local buyHdr = buyBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  buyHdr:SetPoint("TOPLEFT", 8, -6)
  buyHdr:SetText("|cff34d399ПОКУПКА|r")
  refs.buyHdr = buyHdr
  refs.buyVariantBtns = {}

  -- ФИКС 1: Предупреждение над полем «Кол-во» при съедании уровней / низкой марже + кнопка возврата
  refs.buyWarnText = buyBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.buyWarnText:SetPoint("TOPLEFT", buyBox, "TOPLEFT", 8, -20)
  refs.buyWarnText:SetPoint("TOPRIGHT", buyBox, "TOPRIGHT", -8, -20)
  refs.buyWarnText:SetJustifyH("LEFT")
  refs.buyWarnText:SetWordWrap(true)
  refs.buyWarnText:Hide()

  refs.buyRestoreSafeBtn = H.CreateFlatButton(buyBox, 214, 20, "Вернуть безопасное кол-во", 0.44, 0.30, 0.06)
  refs.buyRestoreSafeBtn:SetPoint("TOPLEFT", buyBox, "TOPLEFT", 8, -48)
  refs.buyRestoreSafeBtn:Hide()
  refs.buyRestoreSafeBtn:SetScript("OnClick", function(self)
    local sq = self._safeQty or 1
    if refs.buyQtyInput then
      refs.buyQtyInput:SetText(tostring(sq))
      refs.buyQtyInput:ClearFocus()
    end
    H.UpdateManualBuyQtyWarning()
    H.SetActionMsg(string.format("Возвращено безопасное количество: %d шт.", sq), 0.25, 0.95, 0.55)
  end)

  local bqLbl = buyBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.buyQtyLbl = bqLbl
  bqLbl:SetPoint("TOPLEFT", 8, -32)
  bqLbl:SetText("Кол-во:")

  refs.buyQtyInput = H.CreateInputBox(buyBox, 44, 24, "0")
  refs.buyQtyInput:SetPoint("LEFT", bqLbl, "RIGHT", 4, 0)
  refs.buyQtyInput:SetScript("OnTextChanged", function()
    H.UpdateManualBuyQtyWarning()
  end)

  refs.startBuyBtn = H.CreateFlatButton(buyBox, 168, 26, "1. Купить", 0.08, 0.45, 0.30)
  refs.startBuyBtn:SetPoint("LEFT", refs.buyQtyInput, "RIGHT", 8, 0)
  refs.startBuyBtn:SetScript("OnEnter", function(self)
    if self:IsEnabled() then
      self:SetBackdropBorderColor(0.0, 0.95, 1.0, 1.0)
    end
    if state.viewMode == "bag" and state.bagSelectedTailOpt then
      H.ShowBagTailTooltip(self, state.bagSelectedTailOpt, state.selectedItemID)
    end
  end)
  refs.startBuyBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.36, 0.46, 1.0)
    GameTooltip:Hide()
  end)
  refs.startBuyBtn:SetScript("OnClick", function()
    local itemID = state.selectedItemID
    if not itemID or not state.isAHOpen then return end
    local qty = math.floor(tonumber(refs.buyQtyInput:GetText()) or 0)
    if qty <= 0 then
      H.SetActionMsg("Введи количество больше 0!", 1.0, 0.4, 0.4)
      return
    end

    -- ФИКС 1: Проверяем реальную среднюю цену и маржу по живым уровням стакана перед StartCommoditiesPurchase
    -- (кнопку НЕ блокируем — только показываем жёлтое предупреждение и кнопку возврата, игрок решает сам!)
    H.UpdateManualBuyQtyWarning()

    -- Оценим стоимость сделки для проверок дисциплины G2/G3/G4/G5/G7
    H.EnsureCatalogMaps()
    local itemMeta = idToItemCache and idToItemCache[itemID]
    local sc = state.scannedData[itemID] or state.bagScannedData[itemID]
    local lvls = sc and sc.levels or {}
    local estCost = 0
    local remQ = qty
    for _, lv in ipairs(lvls) do
      if remQ <= 0 then break end
      local tk = math.min(remQ, lv.qty or 0)
      estCost = estCost + tk * (lv.price or 0)
      remQ = remQ - tk
    end
    if remQ > 0 and lvls[#lvls] then
      estCost = estCost + remQ * (lvls[#lvls].price or 0)
    end

    local function ExecutePurchaseStart()
      H.CancelPendingPurchase(true)
      -- S1: Паузим батч-скан или Скальпинг на время покупки (с авторезюмом после!)
      if state.sniperRunning and refs.stopSniperFn then
        state.scalpPausedForBuy = true
        refs.stopSniperFn(true)
      end
      if NS.Scanner.IsRunning() and not NS.Scanner.IsPaused() then
        state.autoPausedForBuy = true
        NS.Scanner.Pause()
        if refs.pauseBtn then refs.pauseBtn:SetText("Дальше") end
        local idx, tot = NS.Scanner.GetProgress()
        H.SetStatus(string.format("Пауза на время покупки (%d / %d) — продолжу сам после выкупа!", idx, tot), 1.0, 0.85, 0.3)
      end
      state.pendingPurchase = { itemID = itemID, qty = qty }
      H.SetActionMsg(string.format("Запрашиваю цену у сервера на %d шт...", qty), 0.3, 0.85, 1.0)
      local ok = pcall(C_AuctionHouse.StartCommoditiesPurchase, itemID, qty)
      if not ok then
        state.pendingPurchase = nil
        H.SetActionMsg("Не удалось начать покупку (аукцион занят).", 1.0, 0.4, 0.4)
        H.ResumeIfAutoPaused()
      end
    end

    -- Никаких блокировок и модалок: решения принимает игрок!
    ExecutePurchaseStart()
  end)

  refs.confirmBuyBtn = H.CreateFlatButton(buyBox, 152, 26, "КУПИТЬ", 0.10, 0.60, 0.25)
  refs.confirmBuyBtn:SetPoint("LEFT", refs.buyQtyInput, "RIGHT", 6, 0)
  refs.confirmBuyBtn:Hide()
  refs.confirmBuyBtn:SetScript("OnClick", function()
    local pp = state.pendingPurchase
    if not pp then return end
    H.SetActionMsg("Подтверждаю покупку...", 0.3, 0.85, 1.0)
    local ok = pcall(C_AuctionHouse.ConfirmCommoditiesPurchase, pp.itemID, pp.qty)
    if not ok then
      H.CancelPendingPurchase(true)
      H.SetActionMsg("Ошибка подтверждения покупки.", 1.0, 0.4, 0.4)
    end
  end)

  refs.cancelBuyBtn = H.CreateFlatButton(buyBox, 48, 26, "Отмена", 0.45, 0.16, 0.16)
  refs.cancelBuyBtn:SetPoint("LEFT", refs.confirmBuyBtn, "RIGHT", 4, 0)
  refs.cancelBuyBtn:Hide()
  refs.cancelBuyBtn:SetScript("OnClick", function() H.CancelPendingPurchase(false) end)

  -- Блок ПРОДАЖИ ИЗ СУМКИ (привязан к низу buyBox — никогда не перекрывается!)
  local sellBox = CreateFrame("Frame", nil, rightPanel, "BackdropTemplate")
  refs.sellBox = sellBox
  sellBox:SetPoint("TOPLEFT", buyBox, "BOTTOMLEFT", 0, -6)
  sellBox:SetPoint("TOPRIGHT", buyBox, "BOTTOMRIGHT", 0, -6)
  sellBox:SetHeight(106)
  sellBox:SetBackdrop(BACKDROP_MAIN)
  sellBox:SetBackdropColor(0.06, 0.10, 0.16, 0.9)
  sellBox:SetBackdropBorderColor(0.18, 0.38, 0.58, 0.9)

  refs.sellBagText = sellBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  refs.sellBagText:SetPoint("TOPLEFT", 8, -6)
  refs.sellBagText:SetText("В сумке сейчас: 0 шт")

  refs.dur2hBtn = H.CreateFlatButton(sellBox, 34, 18, "2ч", 0.12, 0.15, 0.20)
  refs.dur2hBtn:SetPoint("TOPRIGHT", sellBox, "TOPRIGHT", -82, -4)
  refs.dur2hBtn:SetScript("OnClick", function()
    state.userTouchedDuration = true
    state.db.sellDuration = 1
    H.UpdateDurationButtonsVisual()
    H.UpdateSellDepositLine()
    if GameTooltip:IsOwned(refs.dur2hBtn) then H.ShowSellProfitTooltip(refs.dur2hBtn, 1) end
  end)
  refs.dur2hBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    H.ShowSellProfitTooltip(self, 1)
  end)
  refs.dur2hBtn:SetScript("OnLeave", function(self)
    GameTooltip:Hide()
    H.UpdateDurationButtonsVisual()
  end)

  refs.dur8hBtn = H.CreateFlatButton(sellBox, 34, 18, "8ч", 0.12, 0.15, 0.20)
  refs.dur8hBtn:SetPoint("TOPRIGHT", sellBox, "TOPRIGHT", -44, -4)
  refs.dur8hBtn:SetScript("OnClick", function()
    state.userTouchedDuration = true
    state.db.sellDuration = 2
    H.UpdateDurationButtonsVisual()
    H.UpdateSellDepositLine()
    if GameTooltip:IsOwned(refs.dur8hBtn) then H.ShowSellProfitTooltip(refs.dur8hBtn, 2) end
  end)
  refs.dur8hBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    H.ShowSellProfitTooltip(self, 2)
  end)
  refs.dur8hBtn:SetScript("OnLeave", function(self)
    GameTooltip:Hide()
    H.UpdateDurationButtonsVisual()
  end)

  refs.dur24hBtn = H.CreateFlatButton(sellBox, 34, 18, "24ч", 0.0, 0.45, 0.55)
  refs.dur24hBtn:SetPoint("TOPRIGHT", sellBox, "TOPRIGHT", -6, -4)
  refs.dur24hBtn:SetScript("OnClick", function()
    state.userTouchedDuration = true
    state.db.sellDuration = 3
    H.UpdateDurationButtonsVisual()
    H.UpdateSellDepositLine()
    if GameTooltip:IsOwned(refs.dur24hBtn) then H.ShowSellProfitTooltip(refs.dur24hBtn, 3) end
  end)
  refs.dur24hBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    H.ShowSellProfitTooltip(self, 3)
  end)
  refs.dur24hBtn:SetScript("OnLeave", function(self)
    GameTooltip:Hide()
    H.UpdateDurationButtonsVisual()
  end)

  -- Ряд 2: выбор точного количества пачки (10 | 20 | Все или ручной ввод — чтобы удобно разгружать крупные пачки!)
  local sqLbl = sellBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sqLbl:SetPoint("TOPLEFT", 8, -31)
  sqLbl:SetText("Шт:")

  refs.sellQtyInput = H.CreateInputBox(sellBox, 46, 20, "0")
  refs.sellQtyInput:SetPoint("LEFT", sqLbl, "RIGHT", 4, 0)
  refs.sellQtyInput:SetScript("OnTextChanged", function()
    H.UpdateSellDepositLine()
  end)
  refs.sellQtyInput:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    local q = H.GetSelectedSellQty()
    if q > 0 then self:SetText(tostring(q)) end
    H.UpdateSellDepositLine()
  end)

  refs.sellQty10Btn = H.CreateFlatButton(sellBox, 36, 20, "10", 0.12, 0.22, 0.32)
  refs.sellQty10Btn:SetPoint("LEFT", refs.sellQtyInput, "RIGHT", 5, 0)
  refs.sellQty10Btn:SetScript("OnClick", function()
    local _, bagQ = H.GetSelectedSellQty()
    local q = math.max(1, math.min(bagQ, 10))
    refs.sellQtyInput:SetText(tostring(q))
    H.UpdateSellDepositLine()
  end)

  refs.sellQty20Btn = H.CreateFlatButton(sellBox, 36, 20, "20", 0.08, 0.34, 0.36)
  refs.sellQty20Btn:SetPoint("LEFT", refs.sellQty10Btn, "RIGHT", 4, 0)
  refs.sellQty20Btn:SetScript("OnClick", function()
    local _, bagQ = H.GetSelectedSellQty()
    local q = math.max(1, math.min(bagQ, 20))
    refs.sellQtyInput:SetText(tostring(q))
    H.UpdateSellDepositLine()
  end)

  refs.sellQtyAllBtn = H.CreateFlatButton(sellBox, 42, 20, "Все", 0.16, 0.20, 0.28)
  refs.sellQtyAllBtn:SetPoint("LEFT", refs.sellQty20Btn, "RIGHT", 4, 0)
  refs.sellQtyAllBtn:SetScript("OnClick", function()
    local _, bagQ = H.GetSelectedSellQty()
    refs.sellQtyInput:SetText(tostring(bagQ))
    H.UpdateSellDepositLine()
  end)

  -- Ряд 3: цена + кнопка "+5%" (в плюс) + кнопка выставления выбранного количества
  local spLbl = sellBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  spLbl:SetPoint("TOPLEFT", 8, -58)
  spLbl:SetText("Цена (s):")

  refs.sellPriceInput = H.CreateInputBox(sellBox, 60, 24, "")
  refs.sellPriceInput:SetPoint("LEFT", spLbl, "RIGHT", 5, 0)
  refs.sellPriceInput:SetScript("OnTextChanged", function(self)
    local raw = (self:GetText() or ""):gsub(",", "."):gsub("%s+", "")
    local val = tonumber(raw)
    local _, bagQ = H.GetSelectedSellQty()
    if refs.sellPostBtn then
      refs.sellPostBtn:SetEnabled((bagQ or 0) > 0 and val ~= nil and val > 0)
    end
    H.UpdateSellDepositLine()
  end)

  refs.sellProfitBtn = H.CreateFlatButton(sellBox, 42, 24, "+5%", 0.08, 0.44, 0.28)
  refs.sellProfitBtn:SetPoint("LEFT", refs.sellPriceInput, "RIGHT", 4, 0)
  refs.sellProfitBtn:SetScript("OnClick", function()
    local iid = state.selectedItemID
    if not iid then return end
    local buyU = H.GetKnownBuyPrice(iid)
    local targetCopper = 0
    if buyU and buyU > 0 then
      -- Цена, дающая +5% чистой прибыли ПОСЛЕ 5% комиссии аукциона
      targetCopper = math.ceil((buyU * 1.05) / 0.95)
    else
      local sc = state.bagScannedData[iid] or state.scannedData[iid]
      local minP = (sc and sc.levels and sc.levels[1] and sc.levels[1].price) or 0
      if minP > 0 then
        targetCopper = math.ceil(minP * 1.05)
      end
    end
    if targetCopper > 0 then
      refs.sellPriceInput:SetText(string.format("%.2f", targetCopper / 100))
      H.SetActionMsg("Цена в плюс (+5% после 5% комиссии): " .. NS.FormatMoneyPlain(targetCopper), 0.25, 0.95, 0.55)
      H.UpdateSellDepositLine()
    else
      H.SetActionMsg("Нет данных о закупе или рынке — введи цену вручную.", 1.0, 0.72, 0.30)
    end
  end)
  refs.sellProfitBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.25, 0.95, 0.55, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Поставить цену в плюс (+5%)", 0.25, 0.95, 0.55)
    GameTooltip:AddLine("Подставляет цену выше твоей закупки с учётом 5% комиссии аука.", 0.9, 0.9, 0.9)
    GameTooltip:Show()
  end)
  refs.sellProfitBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  refs.sellPostBtn = H.CreateFlatButton(sellBox, 118, 26, "Выставить", 0.08, 0.38, 0.60)
  refs.sellPostBtn:SetPoint("LEFT", refs.sellProfitBtn, "RIGHT", 5, 0)

  -- Всегда видимая строка риска депозита (без наведения мышкой, строго в 1 строку!)
  refs.sellDepositLine = sellBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.sellDepositLine:SetPoint("TOPLEFT", sellBox, "TOPLEFT", 8, -88)
  refs.sellDepositLine:SetPoint("TOPRIGHT", sellBox, "TOPRIGHT", -8, -88)
  refs.sellDepositLine:SetJustifyH("LEFT")
  refs.sellDepositLine:SetWordWrap(false)
  if refs.sellDepositLine.SetMaxLines then refs.sellDepositLine:SetMaxLines(1) end
  refs.sellDepositLine:SetText("")
  refs.sellPostBtn:SetScript("OnEnter", function(self)
    if self:IsEnabled() then
      self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    end
    H.ShowSellProfitTooltip(self, nil)
  end)
  refs.sellPostBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)
  refs.sellPostBtn:SetScript("OnClick", function()
    local itemID = state.selectedItemID
    if not itemID then
      H.SetActionMsg("Сначала выбери товар слева.", 1.0, 0.7, 0.3)
      return
    end
    if not state.isAHOpen then
      H.SetActionMsg("Открой аукцион у аукциониста!", 1.0, 0.4, 0.4)
      return
    end
    refs.sellPriceInput:ClearFocus()
    if refs.sellQtyInput then refs.sellQtyInput:ClearFocus() end
    local qty, bagTotal = H.GetSelectedSellQty(itemID)
    if bagTotal <= 0 or qty <= 0 then
      H.SetActionMsg("В сумках нет этого товара!", 1.0, 0.4, 0.4)
      return
    end
    -- ВАЖНО: gsub возвращает 2 значения; присваиваем в локальную переменную, чтобы не передать 2-м аргументом в tonumber!
    local rawPrice = (refs.sellPriceInput:GetText() or ""):gsub(",", "."):gsub("%s+", "")
    local silverVal = tonumber(rawPrice)
    if not silverVal or silverVal <= 0 then
      H.SetActionMsg("Введи цену в серебре (например 13.00 или 135.50)!", 1.0, 0.4, 0.4)
      return
    end
    local unitCopper = math.floor(silverVal * 100 + 0.5)
    local loc = H.FindBagItemLocation(itemID)
    if not loc then
      H.SetActionMsg("Не удалось найти слот предмета в сумке.", 1.0, 0.4, 0.4)
      return
    end
    if not state.userTouchedDuration then
      local autoDur = H.RecommendDuration2or8(itemID, qty, nil, idToItemCache and idToItemCache[itemID]) or 2
      if state.db.sellDuration ~= autoDur then
        state.db.sellDuration = autoDur
        H.UpdateDurationButtonsVisual()
      end
    end
    local duration = state.db.sellDuration or 2
    local depEst = H.CalcDepositSafe(itemID, duration, qty)
    H.EnsureCatalogMaps()
    local nm = (idToNameCache and idToNameCache[itemID]) or ""
    state.pendingPost = true
    state.pendingPostInfo = { itemID = itemID, qty = qty, unitCopper = unitCopper, dep = depEst, duration = duration, name = nm }
    H.SetActionMsg(string.format("Выставляю %d шт по %s...", qty, NS.FormatMoneyPlain(unitCopper)), 0.3, 0.85, 1.0)
    local ok, res = pcall(C_AuctionHouse.PostCommodity, loc, duration, qty, unitCopper)
    if ok then
      if res == true then
        if AuctionHouseFrame and AuctionHouseFrame.CommoditiesSellFrame and AuctionHouseFrame.CommoditiesSellFrame.CachePendingPost then
          pcall(AuctionHouseFrame.CommoditiesSellFrame.CachePendingPost, AuctionHouseFrame.CommoditiesSellFrame, loc, duration, qty, unitCopper)
        end
        H.SetActionMsg("Подтверди выставление во всплывающем окне WoW!", 1.0, 0.85, 0.25)
      end
    else
      state.pendingPost = false
      state.pendingPostInfo = nil
      H.SetActionMsg("Ошибка выставления: " .. tostring(res), 1.0, 0.4, 0.4)
    end
  end)

  -- Блок УПРАВЛЕНИЯ ВЫБРАННЫМ ЛОТОМ (только для вкладки «Мои лоты», привязан к низу buyBox)
  local activeCancelBox = CreateFrame("Frame", nil, rightPanel, "BackdropTemplate")
  refs.activeCancelBox = activeCancelBox
  activeCancelBox:SetPoint("TOPLEFT", buyBox, "BOTTOMLEFT", 0, -6)
  activeCancelBox:SetPoint("TOPRIGHT", buyBox, "BOTTOMRIGHT", 0, -6)
  activeCancelBox:SetHeight(84)
  activeCancelBox:SetBackdrop(BACKDROP_MAIN)
  activeCancelBox:SetBackdropColor(0.14, 0.10, 0.06, 0.92)
  activeCancelBox:SetBackdropBorderColor(0.58, 0.36, 0.14, 0.95)
  activeCancelBox:Hide()

  refs.activeLotInfo = activeCancelBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.activeLotInfo:SetPoint("TOPLEFT", 8, -7)
  refs.activeLotInfo:SetPoint("TOPRIGHT", -8, -7)
  refs.activeLotInfo:SetJustifyH("LEFT")
  refs.activeLotInfo:SetWordWrap(false)
  if refs.activeLotInfo.SetMaxLines then refs.activeLotInfo:SetMaxLines(1) end
  refs.activeLotInfo:SetText("Выбери свой лот слева")

  refs.cancelLotBtn = H.CreateFlatButton(activeCancelBox, 152, 26, "Снять лот (Отмена)", 0.55, 0.16, 0.16)
  refs.cancelLotBtn:SetPoint("TOPLEFT", 8, -28)
  refs.cancelLotBtn:SetMotionScriptsWhileDisabled(true)
  refs.cancelLotBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if self:IsEnabled() then
      GameTooltip:AddLine("Снять активный лот с аукциона", 1.0, 0.72, 0.35)
      if self._cancelHint then GameTooltip:AddLine(self._cancelHint, 0.85, 0.9, 0.95, true) end
    else
      GameTooltip:AddLine("Отмена сожжёт депозит — жди или выкупи хвост", 1.0, 0.42, 0.42)
      if self._cancelHint then GameTooltip:AddLine(self._cancelHint, 0.9, 0.9, 0.9, true) end
    end
    GameTooltip:Show()
  end)
  refs.cancelLotBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
  refs.cancelLotBtn:SetScript("OnClick", function()
    local lot = state.selectedOwnedLot
    local aid = lot and ((lot.auctionIDs and lot.auctionIDs[1]) or lot.auctionID)
    if not lot or lot.status ~= 0 or not aid then
      H.SetActionMsg("Этот лот уже продан или не выбран.", 1.0, 0.7, 0.3)
      return
    end
    if not state.isAHOpen then
      H.SetActionMsg("Открой аукцион у аукциониста!", 1.0, 0.4, 0.4)
      return
    end
    local ok, err = pcall(C_AuctionHouse.CancelAuction, aid)
    if ok then
      if lot.auctionIDs and #lot.auctionIDs > 1 then
        table.remove(lot.auctionIDs, 1)
        lot.auctionID = lot.auctionIDs[1]
        lot.lotCount = #lot.auctionIDs
        H.SetActionMsg(string.format("Снимаю пачку %s... Осталось лотов: %d (кликни ещё раз).", lot.name or "?", #lot.auctionIDs), 1.0, 0.80, 0.30)
        UI.RefreshRightPanel()
      else
        H.SetActionMsg(string.format("Отменяю лот: %s (%d шт)...", lot.name or "?", lot.qty or 1), 1.0, 0.75, 0.3)
        state.selectedOwnedLot = nil
      end
      C_Timer.After(0.35, function()
        H.SafeQueryOwnedAuctions(0)
      end)
    else
      H.SetActionMsg("Не удалось снять лот: " .. tostring(err), 1.0, 0.4, 0.4)
    end
  end)

  refs.fillTailBtn = H.CreateFlatButton(activeCancelBox, 126, 26, "Хвоста нет", 0.08, 0.44, 0.34)
  refs.fillTailBtn:SetPoint("LEFT", refs.cancelLotBtn, "RIGHT", 8, 0)
  refs.fillTailBtn:SetScript("OnClick", function()
    local lot = state.selectedOwnedLot
    if not lot or lot.status ~= 0 then return end
    local scanned = state.scannedData[lot.id] or state.bagScannedData[lot.id]
    local levels = (scanned and scanned.levels) or {}
    local buyUnit = H.GetKnownBuyPrice(lot.id)
    local dur = (state.db and state.db.sellDuration) or 2
    local cDep = lot.dep or H.EstimateLostDeposit(lot.id, lot.qty)
    local rDep = H.CalcDepositSafe(lot.id, dur, lot.qty)
    local b7, b7c = 0, 0
    if NS.Stats and NS.Stats.ItemBurnedDeposits and state.db and state.db.ledger then
      b7, b7c = NS.Stats.ItemBurnedDeposits(state.db.ledger, lot.id, 7)
    end
    local an = NS.ActiveDeals and NS.ActiveDeals.AnalyzeLot(lot, levels, buyUnit, cDep, rDep, b7, b7c)
    local tailQty = (an and an.itemsAhead) or 0
    if tailQty > 0 then
      refs.buyQtyInput:SetText(tostring(tailQty))
      refs.startBuyBtn:SetEnabled(state.isAHOpen and GetMoney() >= (an.minPrice or 1))
      H.SetActionMsg(string.format("Подставил хвост %d шт в ПОКУПКУ выше — жми «1. Купить»!", tailQty), 0.25, 0.95, 0.55)
    else
      H.SetActionMsg("Перед тобой никого нет — ты первый в очереди!", 0.3, 0.85, 1.0)
    end
  end)

  local activeCancelHint = activeCancelBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  activeCancelHint:SetPoint("TOPLEFT", 8, -62)
  activeCancelHint:SetPoint("TOPRIGHT", -8, -62)
  activeCancelHint:SetJustifyH("LEFT")
  activeCancelHint:SetWordWrap(false)
  if activeCancelHint.SetMaxLines then activeCancelHint:SetMaxLines(1) end
  activeCancelHint:SetText("Выкуп хвоста — в блоке ПОКУПКА выше (без потери депозита).")

  -- Сообщения действий + кнопки внизу правой панели (строго над нижним рядом кнопок, никогда не наезжают на текст выше!)
  refs.actionMsg = rightPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.actionMsg:SetPoint("BOTTOMLEFT", rightPanel, "BOTTOMLEFT", 10, 36)
  refs.actionMsg:SetPoint("BOTTOMRIGHT", rightPanel, "BOTTOMRIGHT", -10, 36)
  refs.actionMsg:SetJustifyH("LEFT")

  refs.openWoWBtn = H.CreateFlatButton(rightPanel, 98, 22, "Открыть AH", 0.14, 0.18, 0.24)
  refs.openWoWBtn:SetPoint("BOTTOMLEFT", rightPanel, "BOTTOMLEFT", 10, 8)
  refs.openWoWBtn:SetScript("OnClick", function()
    local itemID = state.selectedItemID
    if not itemID or not AuctionHouseFrame then return end
    local itemKey = C_AuctionHouse.MakeItemKey(itemID)
    if AuctionHouseFrame.SelectBrowseResult then
      if mainFrame and mainFrame:IsShown() then
        mainFrame:Hide()
      end
      H.RestoreBlizzardAH()
      pcall(AuctionHouseFrame.SelectBrowseResult, AuctionHouseFrame, { itemKey = itemKey })
    end
  end)

  refs.watchToggleBtn = H.CreateFlatButton(rightPanel, 104, 22, "[ ] Снайпер", 0.12, 0.16, 0.22)
  refs.watchToggleBtn:SetPoint("LEFT", refs.openWoWBtn, "RIGHT", 6, 0)
  refs.watchToggleBtn:Disable()
  refs.watchToggleBtn:SetScript("OnClick", function()
    local iid = state.selectedItemID
    if not iid or iid <= 0 then return end
    H.EnsureDB()
    local nm = (idToNameCache and idToNameCache[iid]) or (refs.rightTitle and refs.rightTitle:GetText()) or ""
    if NS.Sniper and NS.Sniper.Has(state.db, iid) then
      NS.Sniper.Remove(state.db, iid)
      H.SetActionMsg("Убрано из списка «Снайпера».", 0.85, 0.85, 0.85)
    elseif NS.Sniper then
      NS.Sniper.Add(state.db, iid, nm, false)
      H.SetActionMsg("Добавлено в список «Снайпера» [*]!", 1.0, 0.85, 0.25)
    else
      state.db.watchlist[iid] = not state.db.watchlist[iid] and true or nil
    end
    if refs.updateSniperVisualFn then refs.updateSniperVisualFn() end
    if state.viewMode == "sniper" then
      H.RebuildDealsAndRefresh()
    else
      UI.RefreshDealList()
      UI.RefreshRightPanel()
    end
  end)

  refs.goToBuyBtn = H.CreateFlatButton(rightPanel, 108, 22, "В Скупку ->", 0.0, 0.44, 0.54)
  refs.goToBuyBtn:SetPoint("BOTTOMRIGHT", rightPanel, "BOTTOMRIGHT", -10, 8)
  refs.goToBuyBtn:Hide()
  refs.goToBuyBtn:SetScript("OnClick", function()
    local iid = state.selectedItemID
    if SwitchPage then SwitchPage("gaps") end
    if iid then
      state.selectedItemID = iid
      UI.RefreshDealList()
      UI.RefreshRightPanel()
      if state.isAHOpen then
        H.RefreshSelectedSingle()
      end
    end
  end)

  H.UpdatePresetButtonsVisual()
  H.UpdateDurationButtonsVisual()
  if SwitchPage then
    SwitchPage("gaps")
  else
    UI.RefreshDealList()
    UI.RefreshRightPanel()
  end

  -- Живой 1-секундный тикер для обратного отсчёта активных лотов и доставки золота на почту в «Мои лоты» (без дёргания скролла!)
  if C_Timer and C_Timer.NewTicker then
    C_Timer.NewTicker(1, function()
      if not (mainFrame and mainFrame:IsShown() and state.viewMode == "active" and NS.ActiveDeals) then
        return
      end
      for _, row in ipairs(rowPool) do
        if row and row:IsShown() and row.deal and row.deal.isOwnedRow and row.deal.lot then
          local lot = row.deal.lot
          if lot.status == 1 and NS.ActiveDeals.FormatMailEta then
            local tStr, clk, rem = NS.ActiveDeals.FormatMailEta(lot)
            if rem <= 0 then
              row.totalText:SetText("|cff4ade80На почте!|r")
            else
              row.totalText:SetText("|cff34d399Почта " .. tStr .. "|r")
            end
            if clk then
              row.costText:SetText("|cff94a3b8в " .. clk .. "|r")
            end
            if row.deal.analysis then
              row.deal.analysis.mailTimerText = tStr
              row.deal.analysis.mailRemSec = rem
            end
          elseif lot.status == 0 and NS.ActiveDeals.FormatActiveTimeLeft then
            local tTxt, tClr = NS.ActiveDeals.FormatActiveTimeLeft(lot)
            row.nameText:SetText(string.format("%s[%s]|r %s", tClr, tTxt, (row.deal.item and row.deal.item.name) or ""))
          end
        end
      end
      local selLot = state.selectedOwnedLot
      if selLot and refs.activeLotInfo then
        if selLot.status == 1 and NS.ActiveDeals.FormatMailEta then
          local tStr, clk = NS.ActiveDeals.FormatMailEta(selLot)
          local cStr = clk and (" (" .. (selLot.mailEtaApprox and "~" or "") .. clk .. ")") or ""
          refs.activeLotInfo:SetText(string.format("|cff34d399КУПЛЕНО: %d шт x %s • Почта: %s%s|r", selLot.qty or 1, NS.FormatMoneyPlain(selLot.price or 0), tStr, cStr))
        elseif selLot.status == 0 and NS.ActiveDeals.FormatActiveTimeLeft then
          local tTxt = NS.ActiveDeals.FormatActiveTimeLeft(selLot)
          local multiTag = (selLot.lotCount and selLot.lotCount > 1) and string.format(" (%d лот.)", selLot.lotCount) or ""
          local cDep = selLot.dep or H.EstimateLostDeposit(selLot.id, selLot.qty)
          refs.activeLotInfo:SetText(string.format("Лот: |cffffffff%d шт|r%s x %s (%s) • Деп: |cffff8a65-%s|r", selLot.qty or 1, multiTag, NS.FormatMoneyPlain(selLot.price or 0), tTxt, NS.FormatMoneyPlain(cDep)))
        end
      end
    end)
  end
end

-- Обработчик системных событий аукциона и покупок
local evFrame = CreateFrame("Frame")
evFrame:RegisterEvent("ADDON_LOADED")
evFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
evFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
evFrame:RegisterEvent("COMMODITY_PRICE_UPDATED")
evFrame:RegisterEvent("COMMODITY_PRICE_UNAVAILABLE")
evFrame:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
evFrame:RegisterEvent("COMMODITY_PURCHASE_FAILED")
evFrame:RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED")
evFrame:RegisterEvent("AUCTION_CANCELED")
evFrame:RegisterEvent("OWNED_AUCTIONS_UPDATED")
evFrame:RegisterEvent("CHAT_MSG_SYSTEM")
evFrame:RegisterEvent("UI_ERROR_MESSAGE")
evFrame:RegisterEvent("PLAYER_MONEY")
evFrame:RegisterEvent("BAG_UPDATE_DELAYED")
evFrame:RegisterEvent("SKILL_LINES_CHANGED")

local lastSaleChatRefreshAt = 0

evFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
  if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
    H.EnsureDB()
    BuildMainUI()
    print("|cff00e5ff[GapScanner v0.3]|r загружен! Открой аукцион и нажми кнопку |cff00e5ffGapScanner|r сверху (или напиши |cffffff00/gap|r).")

  elseif event == "OWNED_AUCTIONS_UPDATED" then
    H.RefreshOwnedAuctionsCache()
    -- Если сервер отдал не все страницы лотов (например, много проданных) — догружаем остаток!
    if C_AuctionHouse and C_AuctionHouse.HasFullOwnedAuctionResults and C_AuctionHouse.RequestMoreOwnedAuctions then
      local okF, isFull = pcall(C_AuctionHouse.HasFullOwnedAuctionResults)
      if okF and isFull == false and ownedMoreRetries < 8 then
        ownedMoreRetries = ownedMoreRetries + 1
        if C_Timer and C_Timer.After then
          C_Timer.After(0.35, function()
            if state.isAHOpen and C_AuctionHouse and C_AuctionHouse.RequestMoreOwnedAuctions then
              pcall(C_AuctionHouse.RequestMoreOwnedAuctions)
            end
          end)
        end
      end
    end
    if state.viewMode == "active" then
      H.RebuildDealsAndRefresh()
    elseif state.viewMode == "stats" then
      H.RefreshDisciplineState()
    end

  elseif event == "CHAT_MSG_SYSTEM" then
    -- Когда в чате прилетает «На ваш товар ... нашелся покупатель» — автоматически обновляем «Мои лоты»!
    if state.isAHOpen and type(arg1) == "string" then
      local low = string.lower(arg1)
      if low:find("нашелся покупатель", 1, true) or low:find("нашёлся покупатель", 1, true) or low:find("buyer has been found", 1, true) or low:find("has sold", 1, true) then
        local nowT = (GetTime and GetTime()) or time()
        if (nowT - lastSaleChatRefreshAt) >= 0.8 then
          lastSaleChatRefreshAt = nowT
          if C_Timer and C_Timer.After then
            C_Timer.After(0.6, function()
              H.SafeQueryOwnedAuctions(0)
            end)
          else
            H.SafeQueryOwnedAuctions(0)
          end
        end
      end
    end

  elseif event == "AUCTION_CANCELED" then
    local cancelledAid = arg1 or state.pendingCancelAid
    local nm = state.pendingCancelName
    state.pendingCancelAid = nil
    state.pendingCancelName = nil
    state.pendingCancelKind = nil
    if cancelledAid then
      state.confirmedCanceledIds = state.confirmedCanceledIds or {}
      state.confirmedCanceledIds[cancelledAid] = time()
      for i = #state.ownedLots, 1, -1 do
        if state.ownedLots[i] and state.ownedLots[i].auctionID == cancelledAid then
          table.remove(state.ownedLots, i)
        end
      end
    end
    H.SetActionMsg("Лот снят! Вещи уже прилетели на почту.", 1.0, 0.82, 0.35)
    if nm then
      H.SetStatus("Снято: " .. tostring(nm) .. " — можно кликать следующий!", 0.25, 0.95, 0.55)
    end
    if state.viewMode == "active" then
      H.RebuildDealsAndRefresh()
    elseif H.UpdateActiveBatchCancelButtons then
      H.UpdateActiveBatchCancelButtons()
    end
    -- Если шло снятие «Переставить выгодные» и очередь REPOST опустела — автоматически открываем «Продажу» и запускаем «Скан: Купленное»!
    if state.repostFlowActive then
      local remRepost = #(H.BuildActiveCancelQueues().repost or {})
      if remRepost == 0 then
        state.repostFlowActive = false
        if SwitchPage then
          SwitchPage("bag", true)
        end
        if state.isAHOpen and H.StartBagScan then
          H.StartBagScan(false)
        end
        H.SetStatus("Все выгодные (REPOST) сняты! Открыл «Продажу» и запустил «Скан: Купленное» (забери снятые с почты).", 0.25, 0.95, 0.55)
      end
    end
    state.batchCancelRefreshSeq = (state.batchCancelRefreshSeq or 0) + 1
    local rSeq = state.batchCancelRefreshSeq
    C_Timer.After(0.75, function()
      if state.batchCancelRefreshSeq == rSeq and state.isAHOpen then
        H.SafeQueryOwnedAuctions(0)
      end
    end)

  elseif event == "AUCTION_HOUSE_SHOW" then
    state.isAHOpen = true
    state.userTouchedDuration = false
    NS.Scanner.SetAHOpen(true)
    H.EnsureDB()
    BuildMainUI()
    H.RefreshLiveDemandData()
    H.SafeQueryOwnedAuctions(0)
    H.RefreshOwnedAuctionsCache()
    H.AnchorToggleTabToAH()
    if state.db.autoOpen and mainFrame then
      H.HideBlizzardAH()
      mainFrame:Show()
    elseif C_Timer and C_Timer.After then
      C_Timer.After(0.15, H.AnchorToggleTabToAH)
      C_Timer.After(0.60, H.AnchorToggleTabToAH)
    end
    H.UpdateToggleTabVisual()
    H.UpdateMoneyDisplay()
    if state.viewMode == "demand" or state.viewMode == "active" then
      H.RebuildDealsAndRefresh()
    elseif state.viewMode == "crates" and NS.Crates and NS.Crates.Refresh then
      NS.Crates.Refresh()
    elseif state.viewMode == "alchemy" and NS.Alchemy and NS.Alchemy.Refresh then
      NS.Alchemy.Refresh()
    elseif state.viewMode == "profs" and NS.Professions and NS.Professions.Refresh then
      NS.Professions.Refresh()
    end

  elseif event == "AUCTION_HOUSE_CLOSED" then
    state.isAHOpen = false
    NS.Scanner.SetAHOpen(false)
    NS.Scanner.Stop()
    if refs.stopSniperFn then refs.stopSniperFn(true) end
    H.CancelPendingPurchase(true)
    if NS.Match3 and NS.Match3.Hide then NS.Match3.Hide() end
    if NS.Professions and NS.Professions.HideModal then NS.Professions.HideModal() end
    if NS.Crates and NS.Crates.CancelPending then NS.Crates.CancelPending() end
    if NS.Alchemy and NS.Alchemy.CancelPending then NS.Alchemy.CancelPending() end
    if NS.Disenchant and NS.Disenchant.OnAHClosed then NS.Disenchant.OnAHClosed() end
    if NS.RiskGuard and NS.RiskGuard.HideModals then NS.RiskGuard.HideModals() end
    if refs.moreMenu then refs.moreMenu:Hide() end
    state.scalpPausedForBuy = false
    if NS.Sniper and NS.Sniper.HideModals then NS.Sniper.HideModals() end
    if refs.searchDropdown then refs.searchDropdown:Hide() end
    state.pendingPost = false
    state.pendingPostConfirm = nil
    if refs.refreshOneBtn then refs.refreshOneBtn:SetText("Обновить") end
    H.RestoreBlizzardAH()
    if toggleBtn then toggleBtn:Hide() end
    if mainFrame then mainFrame:Hide() end

  elseif event == "COMMODITY_PRICE_UPDATED" then
    local newUnitPrice = arg1 or 0
    local newTotalPrice = arg2 or 0
    if NS.Professions and NS.Professions.IsBuyPending and NS.Professions.IsBuyPending() then
      NS.Professions.OnPriceUpdated(newUnitPrice, newTotalPrice)
      return
    end
    if NS.Crates and NS.Crates.IsBuyPending and NS.Crates.IsBuyPending() then
      NS.Crates.OnPriceUpdated(newUnitPrice, newTotalPrice)
      return
    end
    if NS.Alchemy and NS.Alchemy.IsBuyPending and NS.Alchemy.IsBuyPending() then
      NS.Alchemy.OnPriceUpdated(newUnitPrice, newTotalPrice)
      return
    end
    local pp = state.pendingPurchase
    if not pp then
      -- Покупка через стандартное окно WoW AH — запоминаем цену для журнала
      if externalBuy then
        externalBuy.confirmedUnit = newUnitPrice
        externalBuy.confirmedTotal = newTotalPrice
      end
      return
    end
    pp.confirmedUnit = newUnitPrice
    pp.confirmedTotal = newTotalPrice

    if refs.startBuyBtn then refs.startBuyBtn:Hide() end
    if refs.confirmBuyBtn then
      refs.confirmBuyBtn:SetText("КУПИТЬ (" .. NS.FormatMoneyPlain(newTotalPrice) .. ")")
      refs.confirmBuyBtn:Show()
    end
    if refs.cancelBuyBtn then refs.cancelBuyBtn:Show() end

    H.SetActionMsg(string.format(
      "Сервер подтвердил: %d шт по ~%s (всего %s). Жми ПОДТВЕРДИТЬ!",
      pp.qty, NS.FormatMoneyPlain(newUnitPrice), NS.FormatMoneyPlain(newTotalPrice)
    ), 0.2, 0.95, 0.55)

  elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
    if NS.Professions and NS.Professions.IsBuyPending and NS.Professions.IsBuyPending() then
      NS.Professions.OnPurchaseFailed("Лот уже выкупили! Попробуй ещё раз.")
      return
    end
    if NS.Crates and NS.Crates.IsBuyPending and NS.Crates.IsBuyPending() then
      NS.Crates.OnPurchaseFailed("Лот уже выкупили! Нажми «Обновить» и попробуй ещё раз.")
      return
    end
    if NS.Alchemy and NS.Alchemy.IsBuyPending and NS.Alchemy.IsBuyPending() then
      NS.Alchemy.OnPurchaseFailed("Лот уже выкупили! Нажми «Обновить» и попробуй ещё раз.")
      return
    end
    externalBuy = nil
    H.CancelPendingPurchase(true)
    H.SetActionMsg("Лот уже успели выкупить! Нажми «Обновить».", 1.0, 0.4, 0.4)

  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
    if NS.Professions and NS.Professions.IsBuyPending and NS.Professions.IsBuyPending() then
      NS.Professions.OnPurchaseSucceeded()
      H.UpdateMoneyDisplay()
      return
    end
    if NS.Crates and NS.Crates.IsBuyPending and NS.Crates.IsBuyPending() then
      NS.Crates.OnPurchaseSucceeded()
      H.UpdateMoneyDisplay()
      return
    end
    if NS.Alchemy and NS.Alchemy.IsBuyPending and NS.Alchemy.IsBuyPending() then
      NS.Alchemy.OnPurchaseSucceeded()
      H.UpdateMoneyDisplay()
      return
    end
    local pp = state.pendingPurchase
    if not pp then
      -- Записываем покупку, сделанную через стандартный аукцион WoW!
      if externalBuy and externalBuy.itemID and externalBuy.qty and externalBuy.confirmedTotal then
        H.RecordPurchase(externalBuy.itemID, externalBuy.qty, externalBuy.confirmedTotal)
        if state.db and state.db.autoAddBoughtToSniper ~= false and NS.Sniper then
          H.EnsureCatalogMaps()
          local nm = (idToNameCache and idToNameCache[externalBuy.itemID]) or nil
          NS.Sniper.Add(state.db, externalBuy.itemID, nm, true)
          if refs.updateSniperVisualFn then refs.updateSniperVisualFn() end
        end
      end
      externalBuy = nil
      return
    end
    externalBuy = nil
    local boughtQty = (pp and pp.qty) or 0
    local sniperNote = ""
    if pp and pp.itemID and pp.qty and pp.confirmedTotal then
      H.RecordPurchase(pp.itemID, pp.qty, pp.confirmedTotal)
      if pp.wasUnload and NS.RiskGuard and NS.RiskGuard.RecordUnloadBuy then
        NS.RiskGuard.RecordUnloadBuy(state.db, pp.confirmedTotal)
      end
      if state.db and state.db.autoAddBoughtToSniper == true and NS.Sniper then
        H.EnsureCatalogMaps()
        local nm = (idToNameCache and idToNameCache[pp.itemID]) or nil
        NS.Sniper.Add(state.db, pp.itemID, nm, true)
        if refs.updateSniperVisualFn then refs.updateSniperVisualFn() end
        sniperNote = string.format(" • Добавлено в «Скальп» (%d)!", NS.Sniper.Count(state.db))
      end
    end
    state.pendingPurchase = nil
    if refs.confirmBuyBtn then refs.confirmBuyBtn:Hide() end
    if refs.cancelBuyBtn then refs.cancelBuyBtn:Hide() end
    if refs.startBuyBtn then refs.startBuyBtn:Show() end
    H.SetActionMsg(string.format("Куплено %d шт!%s Забери с почты и выставляй по стене.", boughtQty, sniperNote), 0.2, 0.95, 0.55)
    H.UpdateMoneyDisplay()
    H.RefreshDisciplineState()
    -- Обновляем купленный товар вне очереди и АВТОМАТИЧЕСКИ продолжаем скан / Скальпинг (S1)!
    C_Timer.After(0.35, function()
      H.RefreshSelectedSingle()
      H.ResumeIfAutoPaused()
      if state.scalpPausedForBuy then
        state.scalpPausedForBuy = false
        if refs.startSniperFn and state.isAHOpen then refs.startSniperFn() end
      end
    end)

  elseif event == "COMMODITY_PURCHASE_FAILED" then
    if NS.Professions and NS.Professions.IsBuyPending and NS.Professions.IsBuyPending() then
      NS.Professions.OnPurchaseFailed("Покупка не прошла (цена изменилась или не хватило голды).")
      return
    end
    if NS.Crates and NS.Crates.IsBuyPending and NS.Crates.IsBuyPending() then
      NS.Crates.OnPurchaseFailed("Покупка не прошла (цена изменилась или не хватило голды).")
      return
    end
    if NS.Alchemy and NS.Alchemy.IsBuyPending and NS.Alchemy.IsBuyPending() then
      NS.Alchemy.OnPurchaseFailed("Покупка не прошла (цена изменилась или не хватило голды).")
      return
    end
    H.CancelPendingPurchase(true)
    H.SetActionMsg("Покупка не прошла (цена изменилась или не хватило голды).", 1.0, 0.4, 0.4)

  elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
    if type(arg1) == "number" and arg1 > 0 and state.db then
      state.db.lotPostTimes = state.db.lotPostTimes or {}
      state.db.lotPostTimes[arg1] = time()
    end
    if state.pendingPost or state.pendingPostConfirm then
      local pi = state.pendingPostInfo or (state.pendingPostConfirm and state.pendingPostConfirm.info)
      state.pendingPost = false
      state.pendingPostConfirm = nil
      local wasPostAll = false
      if pi then
        wasPostAll = pi.fromPostAll and true or false
        state.pendingPostInfo = nil
        H.AppendLedgerEntry({
          t = "post",
          id = pi.itemID,
          qty = pi.qty,
          price = pi.unitCopper,
          dep = pi.dep or 0,
          dur = pi.duration or 3,
          ts = time(),
          name = pi.name or "",
        })
      end
      H.SetActionMsg("Лот успешно выставлен на аукцион!", 0.2, 0.95, 0.55)
      if wasPostAll and pi then
        H.SetStatus(string.format("Выставлено: %s (%d шт)! Жми кнопку дальше.", pi.name or "?", pi.qty or 1), 0.2, 0.95, 0.55)
      end
      if pi and pi.fromAlchemy and NS.Alchemy and NS.Alchemy.OnPostSucceeded then
        NS.Alchemy.OnPostSucceeded(pi)
      end
      if refs.updatePostAllBtnFn then refs.updatePostAllBtnFn() end
      C_Timer.After(wasPostAll and 0.20 or 0.40, function()
        H.RefreshDisciplineState()
        if state.viewMode == "bag" then
          H.RebuildDealsAndRefresh()
        else
          UI.RefreshRightPanel()
        end
        H.SafeQueryOwnedAuctions(0)
      end)
    end

  elseif event == "UI_ERROR_MESSAGE" then
    if state.pendingPost and arg2 then
      local pi = state.pendingPostInfo
      state.pendingPost = false
      state.pendingPostInfo = nil
      state.pendingPostConfirm = nil
      if pi and pi.fromPostAll and pi.itemID then
        state.postAllSkippedIds[pi.itemID] = true
        H.SetStatus(string.format("Пропустил «%s»: %s (жми дальше!)", pi.name or "?", tostring(arg2)), 1.0, 0.50, 0.35)
      elseif pi and pi.fromAlchemy and NS.Alchemy and NS.Alchemy.OnPostFailed then
        NS.Alchemy.OnPostFailed(arg2)
      else
        H.SetStatus("Аукцион: " .. tostring(arg2), 1.0, 0.4, 0.4)
      end
      if refs.updatePostAllBtnFn then refs.updatePostAllBtnFn() end
      H.SetActionMsg("Аукцион: " .. tostring(arg2), 1.0, 0.4, 0.4)
    elseif state.pendingPurchase and arg2 then
      H.CancelPendingPurchase(true)
      H.SetActionMsg("Аукцион: " .. tostring(arg2), 1.0, 0.4, 0.4)
    elseif state.pendingCancelAid and arg2 then
      state.pendingCancelAid = nil
      state.pendingCancelName = nil
      state.pendingCancelKind = nil
      H.SetStatus("Аукцион: " .. tostring(arg2), 1.0, 0.45, 0.45)
      if H.UpdateActiveBatchCancelButtons then H.UpdateActiveBatchCancelButtons() end
    elseif NS.Professions and NS.Professions.IsBuyPending and NS.Professions.IsBuyPending() and arg2 then
      NS.Professions.OnPurchaseFailed("Аукцион: " .. tostring(arg2))
    elseif NS.Crates and NS.Crates.IsBuyPending and NS.Crates.IsBuyPending() and arg2 then
      NS.Crates.OnPurchaseFailed("Аукцион: " .. tostring(arg2))
    elseif NS.Alchemy and NS.Alchemy.IsBuyPending and NS.Alchemy.IsBuyPending() and arg2 then
      NS.Alchemy.OnPurchaseFailed("Аукцион: " .. tostring(arg2))
    end

  elseif event == "SKILL_LINES_CHANGED" then
    if mainFrame and mainFrame:IsShown() and state.viewMode == "profs" and NS.Professions and NS.Professions.Refresh then
      NS.Professions.Refresh()
    end

  elseif event == "PLAYER_MONEY" or event == "BAG_UPDATE_DELAYED" then
    if mainFrame and mainFrame:IsShown() then
      H.UpdateMoneyDisplay()
      if state.viewMode == "profs" and NS.Professions and NS.Professions.Refresh then
        NS.Professions.Refresh()
      elseif state.viewMode == "crates" and NS.Crates and NS.Crates.Refresh then
        NS.Crates.Refresh()
      elseif state.viewMode == "alchemy" and NS.Alchemy and NS.Alchemy.Refresh then
        NS.Alchemy.Refresh()
      elseif state.viewMode == "bag" and event == "BAG_UPDATE_DELAYED" then
        H.RebuildDealsAndRefresh()
      else
        UI.RefreshRightPanel()
        if refs.updatePostAllBtnFn then refs.updatePostAllBtnFn() end
      end
    end
  end
end)

-- Слэш-команда /gap (поддержка /gap owned для диагностики лотов сервера)
SLASH_GAPSCANNER1 = "/gap"
SLASH_GAPSCANNER2 = "/gapscanner"
SlashCmdList["GAPSCANNER"] = function(msg)
  local cmd = msg and string.lower((msg:gsub("^%s+", ""):gsub("%s+$", ""))) or ""
  if cmd == "unignore" then
    H.EnsureDB()
    state.db.vendorBought = {}
    print("|cff00e5ff[GapScanner]|r Список вручную скрытых предметов в «Продаже» очищен.")
    if state.viewMode == "bag" then H.RebuildDealsAndRefresh() end
    return
  end
  if cmd == "calm" then
    H.EnsureDB()
    state.db.minProfitSilver = 5
    state.db.maxBudgetGold = 3
    state.db.maxBuyQty = 15
    state.db.skipCheap = true
    state.db.onlyHot = true
    state.db.autoLimit = true
    for ck in pairs(DEFAULT_DB.categories) do
      state.db.categories[ck] = (ck == "crates" or ck == "enchant" or ck == "food_buffs")
    end
    if mainFrame then
      if refs.minProfitInput then refs.minProfitInput:SetText("5") end
      if refs.maxBudgetInput then refs.maxBudgetInput:SetText("3") end
      if refs.maxQtyInput then refs.maxQtyInput:SetText("15") end
      if refs.skipCb then refs.skipCb:SetChecked(true) end
      if refs.hotCb then refs.hotCb:SetChecked(true) end
      if refs.autoLimitCb then refs.autoLimitCb:SetChecked(true) end
      for ck, cb in pairs(catCheckboxes) do
        cb:SetChecked(state.db.categories[ck] and true or false)
      end
      H.UpdatePresetButtonsVisual()
    if H.UpdateCalmCaption then H.UpdateCalmCaption() end
      H.RebuildDealsAndRefresh()
    end
    print("|cff00e5ff[GapScanner]|r Включён спокойный режим: Ящики+Чары+Задания, профит >= 5s, бюджет <= 3g, макс. 15 шт, Ходовые + Авто-лимит!")
    return
  end
  if cmd == "owned" then
    H.RefreshOwnedAuctionsCache()
    local numRaw = (C_AuctionHouse and C_AuctionHouse.GetNumOwnedAuctions and select(2, pcall(C_AuctionHouse.GetNumOwnedAuctions))) or #state.ownedLots
    local isFull = (C_AuctionHouse and C_AuctionHouse.HasFullOwnedAuctionResults and select(2, pcall(C_AuctionHouse.HasFullOwnedAuctionResults)))
    local actCnt, actQty, soldCnt, soldQty = 0, 0, 0, 0
    for _, l in ipairs(state.ownedLots) do
      if l.status == 1 then
        soldCnt = soldCnt + 1; soldQty = soldQty + (l.qty or 1)
      else
        actCnt = actCnt + 1; actQty = actQty + (l.qty or 1)
      end
    end
    print(string.format("|cff00e5ff[GapScanner]|r Сервер отдал лотов: %s (full=%s) | Активных: %d (%d шт) | Продано: %d (%d шт)",
      tostring(numRaw), tostring(isFull), actCnt, actQty, soldCnt, soldQty))
    return
  end
  H.EnsureDB()
  BuildMainUI()
  if mainFrame:IsShown() then
    mainFrame:Hide()
  else
    mainFrame:Show()
    H.UpdateMoneyDisplay()
  end
end
