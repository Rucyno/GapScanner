-- Alchemy.lua: вкладка «Алхимия» для GapScanner (WoW Forever)
-- Автоматически считывает выученные рецепты Алхимии персонажа из C_TradeSkillUI (включая кастомные Forever),
-- считает профит и спрос крафта и реагентов по живому стакану АН (с учётом 5% комиссии),
-- даёт адаптивную широкую таблицу с раскрытием реагентов, выкупом прямо из строки,
-- запуском крафта и выставлением готового крафта на аукцион с параметрами (цена / кол-во / срок).

local _, NS = ...

local Alchemy = {}
NS.Alchemy = Alchemy

local BACKDROP_MAIN = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

-- Вендорские колбы и базовые расходники (не сканируем на АН и не переплачиваем!)
local VENDOR_ITEMS = {
  [3371]  = { name = "Пустая колба",        price = 5 },
  [3372]  = { name = "Освинцованная колба", price = 40 },
  [8925]  = { name = "Хрустальная колба",   price = 500 },
  [18256] = { name = "Зачарованная колба",  price = 5000 },
}

-- Базовый стартовый справочник (показывается, пока персонаж ещё ни разу не нажал «Считать рецепты» / не открыл Алхимию)
local FALLBACK_RECIPES = {
  {
    recipeID = 17187,
    name = "Трансмутация арканита",
    cat = "transmute",
    outId = 12360,
    outName = "Арканитовый слиток",
    outQty = 1,
    hasCD = true,
    reagents = {
      { id = 12359, name = "Ториевый слиток",      qty = 1 },
      { id = 12363, name = "Чародейский кристалл", qty = 1 },
    },
  },
  {
    recipeID = 11480,
    name = "Трансмутация мифрила в истинное серебро",
    cat = "transmute",
    outId = 6037,
    outName = "Слиток истинного серебра",
    outQty = 1,
    hasCD = true,
    reagents = {
      { id = 3860, name = "Мифриловый слиток", qty = 1 },
    },
  },
  {
    recipeID = 11479,
    name = "Трансмутация железа в золото",
    cat = "transmute",
    outId = 3577,
    outName = "Золотой слиток",
    outQty = 1,
    hasCD = true,
    reagents = {
      { id = 3575, name = "Железный слиток", qty = 1 },
    },
  },
  {
    recipeID = 17556,
    name = "Сильнейшее зелье маны",
    cat = "potion",
    outId = 13444,
    outName = "Сильнейшее зелье маны",
    outQty = 1,
    reagents = {
      { id = 13463, name = "Снолист",           qty = 3 },
      { id = 13467, name = "Ледяной зев",       qty = 2 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 17553,
    name = "Сильнейшее лечебное зелье",
    cat = "potion",
    outId = 13446,
    outName = "Сильнейшее лечебное зелье",
    outQty = 1,
    reagents = {
      { id = 13464, name = "Золотой сансам",           qty = 2 },
      { id = 13465, name = "Горный серебряный шалфей", qty = 1 },
      { id = 8925,  name = "Хрустальная колба",        qty = 1 },
    },
  },
  {
    recipeID = 17571,
    name = "Эликсир мангуста",
    cat = "elixir",
    outId = 13452,
    outName = "Эликсир мангуста",
    outQty = 1,
    reagents = {
      { id = 13465, name = "Горный серебряный шалфей", qty = 2 },
      { id = 13466, name = "Чумоцвет",                 qty = 2 },
      { id = 8925,  name = "Хрустальная колба",        qty = 1 },
    },
  },
  {
    recipeID = 17573,
    name = "Сильный чародейский эликсир",
    cat = "elixir",
    outId = 13454,
    outName = "Сильный чародейский эликсир",
    outQty = 1,
    reagents = {
      { id = 13463, name = "Снолист",                  qty = 3 },
      { id = 13465, name = "Горный серебряный шалфей", qty = 1 },
      { id = 8925,  name = "Хрустальная колба",        qty = 1 },
    },
  },
  {
    recipeID = 17574,
    name = "Сильное зелье защиты от огня",
    cat = "potion",
    outId = 13457,
    outName = "Сильное зелье защиты от огня",
    outQty = 1,
    reagents = {
      { id = 7068,  name = "Первородный огонь", qty = 1 },
      { id = 13463, name = "Снолист",           qty = 1 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 17575,
    name = "Сильное зелье защиты от темной магии",
    cat = "potion",
    outId = 13459,
    outName = "Сильное зелье защиты от темной магии",
    outQty = 1,
    reagents = {
      { id = 3824,  name = "Масло теней",       qty = 1 },
      { id = 13463, name = "Снолист",           qty = 1 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 17576,
    name = "Сильное зелье защиты от сил природы",
    cat = "potion",
    outId = 13458,
    outName = "Сильное зелье защиты от сил природы",
    outQty = 1,
    reagents = {
      { id = 7067,  name = "Первородная земля", qty = 1 },
      { id = 13463, name = "Снолист",           qty = 1 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 17570,
    name = "Сильное зелье каменного щита",
    cat = "potion",
    outId = 13455,
    outName = "Сильное зелье каменного щита",
    outQty = 1,
    reagents = {
      { id = 13423, name = "Масло каменного угря", qty = 3 },
      { id = 10620, name = "Ториевая руда",        qty = 1 },
      { id = 8925,  name = "Хрустальная колба",    qty = 1 },
    },
  },
  {
    recipeID = 17554,
    name = "Сильный эликсир защиты",
    cat = "elixir",
    outId = 13445,
    outName = "Сильный эликсир защиты",
    outQty = 1,
    reagents = {
      { id = 3821,  name = "Златошип",          qty = 1 },
      { id = 8838,  name = "Солнечник",         qty = 1 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 11467,
    name = "Сильный эликсир ловкости",
    cat = "elixir",
    outId = 9187,
    outName = "Сильный эликсир ловкости",
    outQty = 1,
    reagents = {
      { id = 8838,  name = "Солнечник",         qty = 1 },
      { id = 3821,  name = "Златошип",          qty = 1 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 11465,
    name = "Сильный эликсир интеллекта",
    cat = "elixir",
    outId = 9179,
    outName = "Сильный эликсир интеллекта",
    outQty = 1,
    reagents = {
      { id = 8839,  name = "Пастушья сумка",    qty = 1 },
      { id = 3358,  name = "Кадгаров ус",       qty = 1 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 11478,
    name = "Эликсир силы тьмы",
    cat = "elixir",
    outId = 9264,
    outName = "Эликсир силы тьмы",
    outQty = 1,
    reagents = {
      { id = 8845,  name = "Призрачная поганка", qty = 3 },
      { id = 8925,  name = "Хрустальная колба",  qty = 1 },
    },
  },
  {
    recipeID = 11460,
    name = "Чародейский эликсир",
    cat = "elixir",
    outId = 9155,
    outName = "Чародейский эликсир",
    outQty = 1,
    reagents = {
      { id = 8839,  name = "Пастушья сумка",    qty = 1 },
      { id = 3821,  name = "Златошип",          qty = 1 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 11468,
    name = "Действенный эликсир силы",
    cat = "elixir",
    outId = 9206,
    outName = "Действенный эликсир силы",
    outQty = 1,
    reagents = {
      { id = 8838,  name = "Солнечник",         qty = 1 },
      { id = 8846,  name = "Кровь Грома",       qty = 1 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
  {
    recipeID = 6624,
    name = "Зелье свободы действий",
    cat = "potion",
    outId = 5634,
    outName = "Зелье свободы действий",
    outQty = 1,
    reagents = {
      { id = 6370,  name = "Масло черноротика",   qty = 2 },
      { id = 3820,  name = "Удавник",             qty = 1 },
      { id = 3372,  name = "Освинцованная колба", qty = 1 },
    },
  },
  {
    recipeID = 2337,
    name = "Зелье скорости",
    cat = "potion",
    outId = 2459,
    outName = "Зелье скорости",
    outQty = 1,
    reagents = {
      { id = 2452,  name = "Скороцвет",    qty = 1 },
      { id = 2450,  name = "Остротерн",    qty = 1 },
      { id = 3371,  name = "Пустая колба", qty = 1 },
    },
  },
  {
    recipeID = 17555,
    name = "Высшее зелье маны",
    cat = "potion",
    outId = 13443,
    outName = "Высшее зелье маны",
    outQty = 1,
    reagents = {
      { id = 8838,  name = "Солнечник",         qty = 2 },
      { id = 8839,  name = "Пастушья сумка",    qty = 2 },
      { id = 8925,  name = "Хрустальная колба", qty = 1 },
    },
  },
}

-- Внутреннее состояние модуля (всё в таблицах -> ноль проблем с лимитом 60 upvalues в Lua 5.1)
local aState = {
  host = nil,
  catFilter = "all",     -- "all" | "transmute" | "potion" | "elixir" | "flask" | "other"
  qty = 20,              -- целевое кол-во крафтов (в ручном режиме)
  autoQty = true,        -- умный подбор целого стака (20/40/60) по спросу и стакану
  minRoi20 = true,       -- фильтр чистой маржи >= 20%
  minProfit3g = true,    -- фильтр итогового профита >= 3g за партию
  deductBags = false,    -- вычитать собранные ресурсы из сумок при подсчёте затрат
  onlyProfit = false,    -- показывать только прибыльные рецепты (профит > 0)
  onlyWithBags = false,  -- показывать только рецепты, где в сумках уже есть хоть какие-то реагенты
  top10Only = false,     -- режим ★ Топ-10: показывать и сканировать только 10 самых прибыльных
  sortMode = "profit",   -- "profit" | "roi" | "demand" | "cost" | "sell" | "bags" | "name"
  sortDesc = true,
  expanded = {},         -- [recipeID] = true/false
  livePrices = {},       -- [itemID] = levels
  selectedRecipeId = nil,
  selectedReagentId = nil,
  sellDuration = 2,      -- 1 = 2ч, 2 = 8ч, 3 = 24ч
  sellPriceRecipeId = nil, -- для какого рецепта последний раз автоподставляли цену продажи
  sellPriceUserEdited = false,
  sellQtyUserEdited = false,
  craftQtyRecipeId = nil,
  craftQtyUserEdited = false,
  lastAutoSyncAt = 0,
  pendingBuy = nil,      -- { itemID, qty, name, recipeID, unit, total }
  sessionBought = {},    -- [itemID] = { qty = N, baseBags = M } (куплено в этом сеансе, ещё летит на почту)
  visibleRecipes = {},   -- текущий отфильтрованный список ev (используется для быстрого скана Топ-10)
  flatRows = {},
  evalByRecipe = {},
  catBtns = {},
  qtyBtns = {},
  durBtns = {},
  hdrBtns = {},
  rowPool = {},
  syncTimerPending = false,
  lastSyncCount = 0,
  rowWidth = 600,
}

local aRefs = {}
local H = {}

-- Ширины правых колонок таблицы (справа налево, никогда не налезают друг на друга!)
local COL_W_ACT  = 74  -- % / кнопка «Выкуп»
local COL_W_SPD  = 80  -- Спрос (4.3k/д 47%)
local COL_W_PROF = 90  -- Профит / На АН
local COL_W_SELL = 84  -- Продажа / Сумма рега
local COL_W_COST = 84  -- Реагенты / Цена 1 шт
local COL_W_BAGS = 46  -- Сумка (10 или 20/20)
local COL_GAP    = 4

-- ==================== БЕЗОПАСНЫЕ ОБЁРТКИ WOW API ====================

function H.GetItemCountSafe(id)
  if not id or id <= 0 then return 0 end
  if C_Item and C_Item.GetItemCount then
    return C_Item.GetItemCount(id, false) or 0
  end
  if GetItemCount then
    return GetItemCount(id, false) or 0
  end
  return 0
end

function H.GetItemIconSafe(id)
  if not id or id <= 0 then return 134400 end
  if C_Item and C_Item.GetItemIconByID then
    local ic = C_Item.GetItemIconByID(id)
    if ic then return ic end
  end
  if GetItemIcon then
    local ic = GetItemIcon(id)
    if ic then return ic end
  end
  return 134400
end

function H.GetItemNameSafe(id, fallback)
  if not id or id <= 0 then return fallback or "Предмет" end
  local v = VENDOR_ITEMS[id]
  if v and v.name then return v.name end
  if aState.host and aState.host.getItemName then
    local cn = aState.host.getItemName(id)
    if cn and cn ~= "" then return cn end
  end
  if C_Item and C_Item.GetItemNameByID then
    local ok, nm = pcall(C_Item.GetItemNameByID, id)
    if ok and nm and nm ~= "" then return nm end
  end
  if GetItemInfo then
    local nm = GetItemInfo(id)
    if nm and nm ~= "" then return nm end
  end
  if fallback and fallback ~= "" then return fallback end
  return "Предмет #" .. tostring(id)
end

function H.GetCatalogInfo(id)
  if aState.host and aState.host.getCatalogItem then
    return aState.host.getCatalogItem(id)
  end
  return nil
end

function H.GetCharKey()
  local nm = UnitName and UnitName("player") or "Player"
  local rlm = GetRealmName and GetRealmName() or "Forever"
  return nm .. "-" .. rlm
end

function H.FormatDemandShort(spd, rate)
  spd = spd or 0
  rate = rate or 0
  if spd <= 0 then return "|cff64748b--|r" end
  local sTxt
  if spd >= 10000 then
    sTxt = string.format("%.0fk", spd / 1000)
  elseif spd >= 1000 then
    sTxt = string.format("%.1fk", spd / 1000)
  else
    sTxt = tostring(spd)
  end
  local clr = (spd >= 1000 and rate >= 45) and "|cff34d399"
    or ((spd >= 200 and rate >= 25) and "|cff38bdf8"
    or ((spd >= 50) and "|cffffd100" or "|cff94a3b8"))
  return string.format("%s%s|r |cff94a3b8%d%%|r", clr, sTxt, rate)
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
  if aRefs.buyMsg then
    aRefs.buyMsg:SetText(text or "")
    aRefs.buyMsg:SetTextColor(r or 0.72, g or 0.80, b or 0.90)
  end
end

function H.FormatCooldownShort(sec)
  if not sec or sec <= 0 then return nil end
  sec = math.floor(sec)
  if sec >= 3600 then
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    return string.format("%dч %dм", h, m)
  elseif sec >= 60 then
    return string.format("%dм", math.ceil(sec / 60))
  else
    return string.format("%dс", sec)
  end
end

-- ==================== НАСТРОЙКИ И ХРАНЕНИЕ РЕЦЕПТОВ ====================

function H.LoadSettings()
  if not GapScannerDB then return end
  if type(GapScannerDB.alchemyQty) == "number" and GapScannerDB.alchemyQty >= 1 then
    aState.qty = math.min(200, math.floor(GapScannerDB.alchemyQty))
  end
  if GapScannerDB.alchemyAutoQty ~= nil then
    aState.autoQty = GapScannerDB.alchemyAutoQty and true or false
  end
  if GapScannerDB.alchemyMinRoi20 ~= nil then
    aState.minRoi20 = GapScannerDB.alchemyMinRoi20 and true or false
  end
  if GapScannerDB.alchemyMinProfit3g ~= nil then
    aState.minProfit3g = GapScannerDB.alchemyMinProfit3g and true or false
  end
  if GapScannerDB.alchemyDeductBags ~= nil then
    aState.deductBags = GapScannerDB.alchemyDeductBags and true or false
  end
  if GapScannerDB.alchemyOnlyProfit ~= nil then
    aState.onlyProfit = GapScannerDB.alchemyOnlyProfit and true or false
  end
  if GapScannerDB.alchemyOnlyWithBags ~= nil then
    aState.onlyWithBags = GapScannerDB.alchemyOnlyWithBags and true or false
  end
  if GapScannerDB.alchemyTop10Only ~= nil then
    aState.top10Only = GapScannerDB.alchemyTop10Only and true or false
  end
  if type(GapScannerDB.alchemyCatFilter) == "string" then
    aState.catFilter = GapScannerDB.alchemyCatFilter
  end
  if type(GapScannerDB.alchemySortMode) == "string" then
    aState.sortMode = GapScannerDB.alchemySortMode
  end
  if GapScannerDB.alchemySortDesc ~= nil then
    aState.sortDesc = GapScannerDB.alchemySortDesc and true or false
  end
  if type(GapScannerDB.alchemySellDuration) == "number" and GapScannerDB.alchemySellDuration >= 1 and GapScannerDB.alchemySellDuration <= 3 then
    aState.sellDuration = math.floor(GapScannerDB.alchemySellDuration)
  end
end

function H.SaveSettings()
  if not GapScannerDB then return end
  GapScannerDB.alchemyQty = aState.qty
  GapScannerDB.alchemyAutoQty = aState.autoQty
  GapScannerDB.alchemyMinRoi20 = aState.minRoi20
  GapScannerDB.alchemyMinProfit3g = aState.minProfit3g
  GapScannerDB.alchemyDeductBags = aState.deductBags
  GapScannerDB.alchemyOnlyProfit = aState.onlyProfit
  GapScannerDB.alchemyOnlyWithBags = aState.onlyWithBags
  GapScannerDB.alchemyTop10Only = aState.top10Only
  GapScannerDB.alchemyCatFilter = aState.catFilter
  GapScannerDB.alchemySortMode = aState.sortMode
  GapScannerDB.alchemySortDesc = aState.sortDesc
  GapScannerDB.alchemySellDuration = aState.sellDuration
end

function H.DetectCategory(name, catName)
  local s = string.lower((name or "") .. " " .. (catName or ""))
  if s:find("трансмут") or s:find("transmut") then return "transmute" end
  if s:find("настой") or s:find("flask") then return "flask" end
  if s:find("эликсир") or s:find("elixir") then return "elixir" end
  if s:find("зелье") or s:find("potion") then return "potion" end
  return "other"
end

function H.IsAlchemyOpen()
  if not C_TradeSkillUI then return false end
  if C_TradeSkillUI.IsTradeSkillReady and not C_TradeSkillUI.IsTradeSkillReady() then
    return false
  end
  if C_TradeSkillUI.GetBaseProfessionInfo then
    local ok, info = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
    if ok and info then
      if info.professionID == 171 then return true end
      local pn = string.lower(info.professionName or "")
      if pn:find("алхим") or pn:find("alchem") then return true end
    end
  end
  if C_TradeSkillUI.GetChildProfessionInfo then
    local ok, info = pcall(C_TradeSkillUI.GetChildProfessionInfo)
    if ok and info then
      if info.professionID == 171 or info.parentProfessionID == 171 then return true end
      local pn = string.lower(info.professionName or "")
      if pn:find("алхим") or pn:find("alchem") then return true end
    end
  end
  return false
end

-- Считывает ВСЕ выученные рецепты Алхимии прямо из книги персонажа (включая кастомные WoW Forever!)
function H.SyncFromTradeSkill(silent)
  if not C_TradeSkillUI or not C_TradeSkillUI.GetAllRecipeIDs then
    if not silent then
      H.SetMsg("API профессий недоступен в этом клиенте.", 1.0, 0.45, 0.45)
    end
    return 0
  end
  if not H.IsAlchemyOpen() then
    return 0
  end

  local okIds, allIds = pcall(C_TradeSkillUI.GetAllRecipeIDs)
  if not okIds or type(allIds) ~= "table" or #allIds == 0 then
    return 0
  end

  local collected = {}
  local nowTs = time()
  for _, rid in ipairs(allIds) do
    local okInfo, info = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
    if okInfo and info and info.learned then
      local okSch, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, rid, false)
      local outId = (okSch and sch and sch.outputItemID) or nil
      if outId and outId > 0 then
        local reagents = {}
        local slots = (sch and sch.reagentSlotSchematics) or {}
        for _, slot in ipairs(slots) do
          local isReq = (slot.required ~= false)
          local rType = slot.reagentType
          if isReq and (rType == nil or rType == 1) and slot.reagents and slot.reagents[1] then
            local rItemId = slot.reagents[1].itemID
            local rQty = math.max(1, math.floor(slot.quantityRequired or 1))
            if rItemId and rItemId > 0 then
              table.insert(reagents, {
                id = rItemId,
                name = H.GetItemNameSafe(rItemId, nil),
                qty = rQty,
              })
            end
          end
        end

        if #reagents > 0 then
          local catName = ""
          if info.categoryID and C_TradeSkillUI.GetCategoryInfo then
            local okCat, cInfo = pcall(C_TradeSkillUI.GetCategoryInfo, info.categoryID)
            if okCat and cInfo and cInfo.name then
              catName = cInfo.name
            end
          end
          local rName = info.name or H.GetItemNameSafe(outId, "Рецепт #" .. tostring(rid))
          local cat = H.DetectCategory(rName, catName)
          local qMin = math.max(1, (sch and sch.quantityMin) or 1)
          local qMax = math.max(qMin, (sch and sch.quantityMax) or qMin)
          local outQty = (qMin + qMax) / 2

          local cdSec = 0
          if C_TradeSkillUI.GetRecipeCooldown then
            local okCd, cd = pcall(C_TradeSkillUI.GetRecipeCooldown, rid)
            if okCd and type(cd) == "number" and cd > 0 then
              cdSec = math.floor(cd)
            end
          end

          table.insert(collected, {
            recipeID = rid,
            name = rName,
            cat = cat,
            outId = outId,
            outName = H.GetItemNameSafe(outId, rName),
            outQty = outQty,
            hasCD = (cat == "transmute") or (cdSec > 0),
            cdEnd = (cdSec > 0) and (nowTs + cdSec) or 0,
            reagents = reagents,
          })
        end
      end
    end
  end

  if #collected > 0 and GapScannerDB then
    GapScannerDB.alchemyRecipesByChar = GapScannerDB.alchemyRecipesByChar or {}
    local ck = H.GetCharKey()
    GapScannerDB.alchemyRecipesByChar[ck] = {
      updatedAt = nowTs,
      charName = ck,
      recipes = collected,
    }
    GapScannerDB.alchemyLastChar = ck
    aState.lastSyncCount = #collected
    if not silent then
      H.SetMsg(string.format("Считано %d выученных рецептов Алхимии! Жми «Скан цен АН».", #collected), 0.25, 0.95, 0.55)
    end
    if aRefs.root and aRefs.root:IsShown() then
      Alchemy.Refresh()
    end
  end
  return #collected
end

function H.GetActiveRecipes()
  if GapScannerDB and type(GapScannerDB.alchemyRecipesByChar) == "table" then
    local ck = H.GetCharKey()
    local own = GapScannerDB.alchemyRecipesByChar[ck]
    if own and type(own.recipes) == "table" and #own.recipes > 0 then
      return own.recipes, true, own.charName or ck, own.updatedAt
    end
    local lastCk = GapScannerDB.alchemyLastChar
    if lastCk and GapScannerDB.alchemyRecipesByChar[lastCk] then
      local other = GapScannerDB.alchemyRecipesByChar[lastCk]
      if other and type(other.recipes) == "table" and #other.recipes > 0 then
        return other.recipes, true, other.charName or lastCk, other.updatedAt
      end
    end
  end
  return FALLBACK_RECIPES, false, nil, nil
end

function H.GetRecipeCooldownRemaining(rec)
  if H.IsAlchemyOpen() and C_TradeSkillUI and C_TradeSkillUI.GetRecipeCooldown and rec.recipeID then
    local ok, cd = pcall(C_TradeSkillUI.GetRecipeCooldown, rec.recipeID)
    if ok and type(cd) == "number" and cd > 0 then
      rec.cdEnd = time() + math.floor(cd)
      return math.floor(cd)
    elseif ok then
      rec.cdEnd = 0
      return 0
    end
  end
  if rec.cdEnd and rec.cdEnd > time() then
    return rec.cdEnd - time()
  end
  return 0
end

-- ==================== РАСЧЁТ ЦЕНЫ ПО РЕАЛЬНОМУ СТАКАНУ ====================

function H.GetLevels(itemID)
  local lv = aState.livePrices[itemID]
  if lv and #lv > 0 then return lv, true end
  if aState.host and aState.host.getCachedLevels then
    local cached = aState.host.getCachedLevels(itemID)
    if cached and #cached > 0 then return cached, true end
  end
  return nil, false
end

function H.GetRefPrice(itemID)
  if aState.host and aState.host.getRefPrice then
    local rp = aState.host.getRefPrice(itemID)
    if rp and rp > 0 then return rp end
  end
  return nil
end

function H.CalcBookCost(itemID, needQty)
  needQty = math.max(0, math.floor(needQty or 0))
  local v = VENDOR_ITEMS[itemID]
  if v then
    return v.price * needQty, v.price, 9999, true, 0, 0, true
  end

  local levels = H.GetLevels(itemID)
  if levels and #levels > 0 then
    local avail = 0
    for _, lv in ipairs(levels) do
      avail = avail + (lv.qty or 0)
    end
    local minP = levels[1] and levels[1].price or 0
    if needQty == 0 then
      return 0, minP, avail, true, 0, 0, false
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
      local bought = needQty - rem
      local avg = (bought > 0) and math.floor(cost / bought + 0.5) or minP
      return nil, avg, avail, true, rem, usedLevels, false
    end
    local avg = math.floor(cost / needQty + 0.5)
    return cost, avg, avail, true, 0, usedLevels, false
  end

  local ref = H.GetRefPrice(itemID)
  if ref and ref > 0 then
    if needQty == 0 then
      return 0, ref, nil, false, 0, 0, false
    end
    return ref * needQty, ref, nil, false, 0, 0, false
  end
  return nil, nil, nil, false, needQty, 0, false
end

-- Оценивает один рецепт и КАЖДЫЙ его реагент (включая спрос spd/rate реагентов!)
function H.PickAutoQty(rec)
  if rec.hasCD or rec.cat == "transmute" then return 1 end
  local outCat = H.GetCatalogInfo(rec.outId)
  local spd = (outCat and outCat.spd) or 0
  local outQty = math.max(1, math.floor(rec.outQty or 1))
  local wantUnits = (spd >= 2500) and 60 or ((spd >= 1000) and 40 or 20)
  return math.max(1, math.ceil(wantUnits / outQty))
end

function H.EvaluateRecipe(rec)
  local targetQty = aState.autoQty and H.PickAutoQty(rec) or math.max(1, aState.qty or 1)
  local deduct = aState.deductBags and true or false

  local evalReags = {}
  local marketCost = 0
  local marketMissing = false
  local buyCost = 0
  local buyMissing = false
  local allReagsLive = true
  local canCraftFromBags = 999999
  local hasAnyNonVendorInBag = false
  local hasShortage = false

  for _, rg in ipairs(rec.reagents or {}) do
    local perCraft = math.max(1, math.floor(rg.qty or 1))
    local needQty = perCraft * targetQty
    local haveQty = H.GetItemCountSafe(rg.id)
    local buyQty = math.max(0, needQty - haveQty)
    local isVendor = (VENDOR_ITEMS[rg.id] ~= nil)

    if not isVendor and haveQty > 0 then
      hasAnyNonVendorInBag = true
    end
    local craftableThis = math.floor(haveQty / perCraft)
    if craftableThis < canCraftFromBags then
      canCraftFromBags = craftableThis
    end

    local mCost, mAvg, rAvail, rLive, mShort, mLevels = H.CalcBookCost(rg.id, needQty)
    if mCost ~= nil then
      marketCost = marketCost + mCost
    else
      marketMissing = true
    end
    if not rLive then allReagsLive = false end

    local bCost, bAvg, _, _, bShort, bLevels = H.CalcBookCost(rg.id, buyQty)
    if bCost ~= nil then
      buyCost = buyCost + bCost
    else
      buyMissing = true
    end
    if (deduct and bShort > 0) or ((not deduct) and mShort > 0) then
      hasShortage = true
    end

    local activeQty = deduct and buyQty or needQty
    local activeCost = deduct and bCost or mCost
    local activeShort = deduct and bShort or mShort
    local activeLevels = deduct and bLevels or mLevels

    local rgCat = H.GetCatalogInfo(rg.id)
    local rgSpd = rgCat and rgCat.spd or 0
    local rgRate = rgCat and rgCat.rate or 0

    local flipDeal = nil
    if (not isVendor) and rLive and aState.livePrices[rg.id] and NS.Analyzer and NS.Analyzer.AnalyzeOrderBook then
      local fakeItem = { id = rg.id, name = rg.name, cat = "herbs", spd = rgSpd, rate = rgRate }
      local okF, deal = pcall(NS.Analyzer.AnalyzeOrderBook, fakeItem, aState.livePrices[rg.id], {
        minProfitCopper = 100,
        minProfitPct = 10,
        maxBudgetCopper = 1000000,
        maxBuyQty = 60,
      })
      if okF and deal and deal.totalProfit and deal.totalProfit > 0 then
        flipDeal = deal
      end
    end

    table.insert(evalReags, {
      id = rg.id,
      name = H.GetItemNameSafe(rg.id, rg.name),
      perCraft = perCraft,
      needQty = needQty,
      haveQty = haveQty,
      buyQty = buyQty,
      activeQty = activeQty,
      isVendor = isVendor,
      marketCost = mCost,
      buyCost = bCost,
      activeCost = activeCost,
      unitPrice = mAvg or bAvg,
      avail = rAvail,
      isLive = rLive,
      shortQty = activeShort,
      usedLevels = activeLevels,
      spd = rgSpd,
      rate = rgRate,
      flipDeal = flipDeal,
    })
  end

  if canCraftFromBags == 999999 then canCraftFromBags = 0 end
  if marketMissing then marketCost = nil end
  if buyMissing then buyCost = nil end

  local displayCost = deduct and buyCost or marketCost

  -- Цена продажи готового товара + поиск стены (2-го/крупного уровня стакана)
  local outLevels, outLive = H.GetLevels(rec.outId)
  local sellUnit = nil
  local wallUnit = nil
  local outAvail = nil
  if outLevels and #outLevels > 0 then
    sellUnit = outLevels[1].price
    wallUnit = outLevels[1].price
    outAvail = 0
    for i, lv in ipairs(outLevels) do
      outAvail = outAvail + (lv.qty or 0)
      if i >= 2 and (lv.qty or 0) >= 10 and wallUnit == outLevels[1].price then
        wallUnit = lv.price
      end
    end
    if wallUnit == outLevels[1].price and outLevels[2] then
      wallUnit = outLevels[2].price
    end
  else
    sellUnit = H.GetRefPrice(rec.outId)
    wallUnit = sellUnit
    outLive = false
  end

  local outQtyTotal = (rec.outQty or 1) * targetQty
  local grossSell = sellUnit and math.floor(sellUnit * outQtyTotal + 0.5) or nil
  local netSell = grossSell and math.floor(grossSell * 0.95) or nil

  local marketProfit = (netSell ~= nil and marketCost ~= nil) and (netSell - marketCost) or nil
  local buyProfit = (netSell ~= nil and buyCost ~= nil) and (netSell - buyCost) or nil
  local displayProfit = deduct and buyProfit or marketProfit

  local roiPct = nil
  if displayProfit ~= nil then
    if displayCost and displayCost > 0 then
      roiPct = math.floor((displayProfit / displayCost) * 100 + 0.5)
    elseif marketCost and marketCost > 0 and marketProfit ~= nil then
      roiPct = math.floor((marketProfit / marketCost) * 100 + 0.5)
    end
  end

  local catItem = H.GetCatalogInfo(rec.outId)
  local spd = catItem and catItem.spd or 0
  local rate = catItem and catItem.rate or 0

  local cdRem = H.GetRecipeCooldownRemaining(rec)

  return {
    recipe = rec,
    outName = H.GetItemNameSafe(rec.outId, rec.outName or rec.name),
    targetQty = targetQty,
    outQtyTotal = outQtyTotal,
    reagents = evalReags,
    marketCost = marketCost,
    buyCost = buyCost,
    displayCost = displayCost,
    sellUnit = sellUnit,
    wallUnit = wallUnit,
    grossSell = grossSell,
    netSell = netSell,
    outAvail = outAvail,
    outLive = outLive,
    allLive = outLive and allReagsLive,
    marketProfit = marketProfit,
    buyProfit = buyProfit,
    displayProfit = displayProfit,
    roiPct = roiPct,
    canCraftFromBags = canCraftFromBags,
    hasAnyNonVendorInBag = hasAnyNonVendorInBag,
    hasShortage = hasShortage,
    inBagOutput = H.GetItemCountSafe(rec.outId),
    spd = spd,
    rate = rate,
    cdRem = cdRem,
  }
end

-- ==================== 2-ШАГОВАЯ ПОКУПКА РЕАГЕНТОВ ====================

function H.CancelBuy(silent)
  local wasPending = (aState.pendingBuy ~= nil)
  aState.pendingBuy = nil
  if wasPending and C_AuctionHouse and C_AuctionHouse.CancelCommoditiesPurchase then
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  end
  if aRefs.reagConfirmBtn then aRefs.reagConfirmBtn:Hide() end
  if aRefs.reagCancelBtn then aRefs.reagCancelBtn:Hide() end
  if aRefs.reagBuyBtn then aRefs.reagBuyBtn:Show() end
  if not silent and wasPending then
    H.SetMsg("Покупка отменена.", 1.0, 0.78, 0.35)
    Alchemy.Refresh()
  end
end

function H.StartBuyReagent(itemID, qty, name, recipeID)
  local isOpen = aState.host and aState.host.isAHOpen and aState.host.isAHOpen()
  if not isOpen then
    H.SetMsg("Сначала подойди к аукционисту и открой аукцион!", 1.0, 0.42, 0.42)
    return
  end
  if VENDOR_ITEMS[itemID] then
    H.SetMsg("Это колба у вендора (дешевле купить у торговца алхимией)!", 1.0, 0.78, 0.35)
    return
  end
  qty = math.floor(tonumber(qty) or 0)
  if qty <= 0 then
    H.SetMsg("Количество для покупки должно быть больше 0!", 1.0, 0.42, 0.42)
    return
  end
  H.CancelBuy(true)
  aState.selectedRecipeId = recipeID or aState.selectedRecipeId
  aState.selectedReagentId = itemID
  aState.pendingBuy = {
    itemID = itemID,
    qty = qty,
    name = name or H.GetItemNameSafe(itemID),
    recipeID = recipeID,
  }
  H.SetMsg(string.format("Запрашиваю цену АН: %d шт (%s)...", qty, aState.pendingBuy.name), 0.3, 0.85, 1.0)
  local ok = pcall(C_AuctionHouse.StartCommoditiesPurchase, itemID, qty)
  if not ok then
    aState.pendingBuy = nil
    H.SetMsg("Не удалось начать покупку (аукцион занят или нет лотов).", 1.0, 0.42, 0.42)
  end
  Alchemy.Refresh()
end

function H.ConfirmBuyReagent()
  local pb = aState.pendingBuy
  if not pb then return end
  H.SetMsg("Подтверждаю выкуп...", 0.3, 0.85, 1.0)
  local ok = pcall(C_AuctionHouse.ConfirmCommoditiesPurchase, pb.itemID, pb.qty)
  if not ok then
    H.CancelBuy(true)
    H.SetMsg("Ошибка подтверждения покупки.", 1.0, 0.42, 0.42)
    Alchemy.Refresh()
  end
end

-- ==================== ВЫСТАВЛЕНИЕ ГОТОВОГО КРАФТА НА АУКЦИОН ====================

function H.ParseSellSilverCopper()
  if not aRefs.sellPriceInput then return nil end
  local raw = (aRefs.sellPriceInput:GetText() or ""):gsub(",", "."):gsub("%s+", "")
  local sv = tonumber(raw)
  if not sv or sv <= 0 then return nil end
  return math.floor(sv * 100 + 0.5)
end

function H.SetSellPriceCopper(copper)
  if not aRefs.sellPriceInput or not copper or copper <= 0 then return end
  aRefs.sellPriceInput:SetText(string.format("%.2f", copper / 100))
end

function H.UpdateSellSummary()
  local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
  if not ev or not aRefs.sellInfoLine then return end

  local ahOpen = aState.host and aState.host.isAHOpen and aState.host.isAHOpen()
  local inBag = ev.inBagOutput or 0
  local qty = math.floor(tonumber(aRefs.sellQtyInput and aRefs.sellQtyInput:GetText() or "0") or 0)
  if qty <= 0 then qty = inBag end
  if inBag > 0 and qty > inBag then qty = inBag end

  local unitCopper = H.ParseSellSilverCopper()
  if unitCopper and unitCopper > 0 and qty > 0 then
    local gross = unitCopper * qty
    local net = math.floor(gross * 0.95)
    local dep = (aState.host and aState.host.calcDeposit) and (aState.host.calcDeposit(ev.recipe.outId, aState.sellDuration, qty) or 0) or 0
    aRefs.sellInfoLine:SetText(string.format(
      "Чистыми (-5%%): |cffffd100%s|r  •  Деп: |cff94a3b8%s|r",
      NS.FormatMoneyPlain(net), NS.FormatMoneyPlain(dep)
    ))
  elseif inBag == 0 then
    aRefs.sellInfoLine:SetText("|cff94a3b8В сумке пока 0 шт — скрафти сверху и сразу выставляй!|r")
  else
    aRefs.sellInfoLine:SetText("|cff94a3b8Введи цену в серебре (напр. 25.55) или жми «Мин» / «+5%».|r")
  end

  if aRefs.sellPostBtn then
    aRefs.sellPostBtn:SetText(inBag > 0 and string.format("Выставить (%d)", math.max(1, qty)) or "Нет в сумке")
    aRefs.sellPostBtn:SetEnabledVisual(ahOpen and inBag > 0 and unitCopper ~= nil and unitCopper > 0)
  end

  for dVal, db in pairs(aState.durBtns) do
    if aState.sellDuration == dVal then
      db:SetBaseColor(0.08, 0.38, 0.56)
    else
      db:SetBaseColor(0.10, 0.14, 0.20)
    end
  end
end

function H.DoPostCrafted()
  local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
  if not ev then return end
  local isOpen = aState.host and aState.host.isAHOpen and aState.host.isAHOpen()
  if not isOpen then
    H.SetMsg("Сначала открой аукцион у аукциониста!", 1.0, 0.42, 0.42)
    return
  end
  if aRefs.sellPriceInput then aRefs.sellPriceInput:ClearFocus() end
  if aRefs.sellQtyInput then aRefs.sellQtyInput:ClearFocus() end

  local inBag = H.GetItemCountSafe(ev.recipe.outId)
  if inBag <= 0 then
    H.SetMsg("В сумках нет «" .. ev.outName .. "»! Сначала скрафти.", 1.0, 0.45, 0.45)
    return
  end
  local qty = math.floor(tonumber(aRefs.sellQtyInput and aRefs.sellQtyInput:GetText() or "") or inBag)
  if qty <= 0 or qty > inBag then qty = inBag end

  local unitCopper = H.ParseSellSilverCopper()
  if not unitCopper or unitCopper <= 0 then
    H.SetMsg("Введи цену в серебре (например 25.55)!", 1.0, 0.45, 0.45)
    return
  end

  if not aState.host or not aState.host.postCommodity then
    H.SetMsg("Функция выставления не подключена.", 1.0, 0.45, 0.45)
    return
  end

  local ok, msg = aState.host.postCommodity(ev.recipe.outId, qty, unitCopper, aState.sellDuration or 2, ev.outName)
  if ok then
    H.SetMsg(msg or string.format("Выставляю %s x%d по %s...", ev.outName, qty, NS.FormatMoneyPlain(unitCopper)), 0.3, 0.85, 1.0)
  else
    H.SetMsg(msg or "Не удалось выставить лот.", 1.0, 0.45, 0.45)
  end
end

-- ==================== СКАНИРОВАНИЕ ЦЕН АУКЦИОНА ====================

function H.GetScanBtnLabel()
  if aState.top10Only then
    return "Скан Топ-10"
  end
  return "Скан цен АН"
end

function H.StartScanItems(itemsList, labelDone)
  local isOpen = aState.host and aState.host.isAHOpen and aState.host.isAHOpen()
  if not isOpen then
    H.SetMsg("Сначала подойди к аукционисту и открой аукцион!", 1.0, 0.42, 0.42)
    return
  end
  if NS.Scanner.IsRunning() then
    NS.Scanner.Stop()
    if aRefs.scanBtn then aRefs.scanBtn:SetText(H.GetScanBtnLabel()) end
    H.SetMsg("Сканирование остановлено.", 1.0, 0.78, 0.35)
    return
  end
  if #itemsList == 0 then
    H.SetMsg("Нет предметов для сканирования по текущему фильтру.", 1.0, 0.78, 0.35)
    return
  end
  if aRefs.scanBtn then aRefs.scanBtn:SetText("Стоп (" .. #itemsList .. ")") end
  H.SetMsg(string.format("Сканирую %d позиций алхимии и реагентов...", #itemsList), 0.3, 0.85, 1.0)

  NS.Scanner.StartBatch(
    itemsList,
    function(item, levels)
      aState.livePrices[item.id] = levels
      if aState.host and aState.host.saveScannedLevels then
        aState.host.saveScannedLevels(item.id, item.name, levels)
      end
      Alchemy.Refresh()
    end,
    function(idx, total, item)
      if aRefs.scanBtn then aRefs.scanBtn:SetText(string.format("Стоп (%d/%d)", idx, total)) end
      H.SetMsg(string.format("Скан %d / %d: %s", idx, total, item.name or ""), 0.3, 0.85, 1.0)
    end,
    function(stopped)
      if aRefs.scanBtn then aRefs.scanBtn:SetText(H.GetScanBtnLabel()) end
      Alchemy.Refresh()
      if stopped then
        H.SetMsg("Скан остановлен.", 1.0, 0.78, 0.35)
      else
        H.SetMsg(labelDone or "Готово! Все цены алхимии и реагентов обновлены!", 0.25, 0.95, 0.55)
      end
    end
  )
end

function H.ScanCurrentView()
  local targetRecipes = {}
  if aState.top10Only and aState.visibleRecipes and #aState.visibleRecipes > 0 then
    for _, ev in ipairs(aState.visibleRecipes) do
      if ev and ev.recipe then
        table.insert(targetRecipes, ev.recipe)
      end
    end
  else
    local recipes = H.GetActiveRecipes()
    for _, rec in ipairs(recipes) do
      local passCat = (aState.catFilter == "all" or rec.cat == aState.catFilter)
      if passCat then
        table.insert(targetRecipes, rec)
      end
    end
  end

  local list = {}
  local seen = {}
  for _, rec in ipairs(targetRecipes) do
    if rec.outId and rec.outId > 0 and not seen[rec.outId] and not VENDOR_ITEMS[rec.outId] then
      seen[rec.outId] = true
      table.insert(list, { id = rec.outId, name = H.GetItemNameSafe(rec.outId, rec.outName or rec.name), cat = "consumables" })
    end
    for _, rg in ipairs(rec.reagents or {}) do
      if rg.id and rg.id > 0 and not seen[rg.id] and not VENDOR_ITEMS[rg.id] then
        seen[rg.id] = true
        table.insert(list, { id = rg.id, name = H.GetItemNameSafe(rg.id, rg.name), cat = "herbs" })
      end
    end
  end
  local doneMsg = aState.top10Only
    and string.format("Готово! Быстро обновлены цены Топ-%d рецептов (%d поз.)!", #targetRecipes, #list)
    or "Готово! Все цены крафтов Алхимии и реагентов обновлены!"
  H.StartScanItems(list, doneMsg)
end

function H.ScanSingleRecipe(recipeID)
  local ev = recipeID and aState.evalByRecipe[recipeID]
  if not ev then return end
  local rec = ev.recipe
  local list = {}
  local seen = {}
  if rec.outId and rec.outId > 0 and not VENDOR_ITEMS[rec.outId] then
    seen[rec.outId] = true
    table.insert(list, { id = rec.outId, name = ev.outName, cat = "consumables" })
  end
  for _, rg in ipairs(ev.reagents) do
    if not rg.isVendor and not seen[rg.id] then
      seen[rg.id] = true
      table.insert(list, { id = rg.id, name = rg.name, cat = "herbs" })
    end
  end
  H.StartScanItems(list, "Обновил цены: " .. ev.outName .. "!")
end

-- ==================== ФОРМАТИРОВАНИЕ И ПРАВАЯ ПАНЕЛЬ ====================

function H.FormatMoneyCell(copper, isLive)
  if copper == nil then return "|cff64748b--|r" end
  if copper == 0 then return "|cff34d3990c|r" end
  local sign = (copper < 0) and "-" or ""
  local txt = sign .. NS.FormatMoneyPlain(math.abs(copper))
  if not isLive then
    return "|cff94a3b8~" .. txt .. "|r"
  end
  return txt
end

function H.FormatProfitCell(profit, isLive)
  if profit == nil then return "|cff64748b--|r" end
  local tilde = isLive and "" or "~"
  if profit > 0 then
    return "|cff34d399+" .. tilde .. NS.FormatMoneyPlain(profit) .. "|r"
  elseif profit < 0 then
    return "|cffff6b6b-" .. tilde .. NS.FormatMoneyPlain(math.abs(profit)) .. "|r"
  end
  return "|cffcbd5e10c|r"
end

function H.BuildBookPreviewText(itemID, takeQty, maxLines)
  if VENDOR_ITEMS[itemID] then
    return string.format("  |cff34d399У торговца алхимией по %s/шт|r", NS.FormatMoneyPlain(VENDOR_ITEMS[itemID].price))
  end
  local levels = H.GetLevels(itemID)
  if not levels or #levels == 0 then
    local rp = H.GetRefPrice(itemID)
    if rp then
      return string.format("  |cff94a3b8Нет живого скана (каталог ~%s/шт). Жми «Обн.»!|r", NS.FormatMoneyPlain(rp))
    end
    return "  |cff94a3b8Нет данных стакана - нажми «Скан цен АН».|r"
  end
  local lines = {}
  local rem = math.max(0, takeQty or 0)
  local maxShow = math.min(maxLines or 3, #levels)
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

function H.GetSessionPendingQty(itemID)
  local rec = aState.sessionBought and aState.sessionBought[itemID]
  if not rec or (rec.qty or 0) <= 0 then return 0 end
  local curBags = H.GetItemCountSafe(itemID)
  if curBags > (rec.baseBags or 0) then
    local arrived = curBags - (rec.baseBags or 0)
    rec.qty = math.max(0, (rec.qty or 0) - arrived)
    rec.baseBags = curBags
    if rec.qty <= 0 then
      aState.sessionBought[itemID] = nil
      return 0
    end
  end
  return rec.qty or 0
end

function H.GetReagentRemainingNeed(rg)
  if not rg or rg.isVendor then return 0, 0 end
  local pendingMail = H.GetSessionPendingQty(rg.id)
  local rem = math.max(0, (rg.needQty or 0) - (rg.haveQty or 0) - pendingMail)
  return rem, pendingMail
end

function H.GetRemainingReagentsInfo(ev)
  local remList = {}
  local totalNonVendor = 0
  local totalCost = 0
  local hasAllCost = true
  local missingVendor = nil
  if ev and ev.reagents then
    for _, rg in ipairs(ev.reagents) do
      if rg.isVendor then
        local vMiss = math.max(0, (rg.needQty or 0) - (rg.haveQty or 0))
        if vMiss > 0 and not missingVendor then
          missingVendor = { rg = rg, qty = vMiss }
        end
      else
        totalNonVendor = totalNonVendor + 1
        local rem, pendingMail = H.GetReagentRemainingNeed(rg)
        if rem > 0 then
          local c = H.CalcBookCost(rg.id, rem)
          if c then
            totalCost = totalCost + c
          else
            hasAllCost = false
          end
          table.insert(remList, { rg = rg, rem = rem, pendingMail = pendingMail, cost = c })
        end
      end
    end
  end
  return remList, totalNonVendor, (hasAllCost and totalCost or nil), missingVendor
end

function H.PickBestReagentForRecipe(ev)
  if not ev or not ev.reagents then return nil end
  if aState.selectedReagentId then
    for _, rg in ipairs(ev.reagents) do
      if rg.id == aState.selectedReagentId then return rg end
    end
  end
  for _, rg in ipairs(ev.reagents) do
    if (not rg.isVendor) and H.GetReagentRemainingNeed(rg) > 0 then return rg end
  end
  for _, rg in ipairs(ev.reagents) do
    if (not rg.isVendor) and rg.buyQty > 0 then return rg end
  end
  for _, rg in ipairs(ev.reagents) do
    if not rg.isVendor then return rg end
  end
  return ev.reagents[1]
end

function H.RefreshRightPanel()
  if not aRefs.rightPane then return end
  local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
  if not ev then
    aRefs.selIcon:SetTexture(134400)
    aRefs.selTitle:SetText("|cff94a3b8Выбери рецепт слева|r")
    aRefs.selSub:SetText("Кликни по рецепту слева: раскроются реги, крафт и продажа.")
    aRefs.econText:SetText("")
    aRefs.outBookText:SetText("")
    aRefs.selReagTitle:SetText("|cff94a3b8Реагент не выбран|r")
    aRefs.reagInfoText:SetText("")
    aRefs.reagBookText:SetText("")
    aRefs.reagBuyBtn:SetEnabledVisual(false)
    aRefs.scanOneBtn:SetEnabledVisual(false)
    aRefs.goToBuyBtn:SetEnabledVisual(false)
    aRefs.craftBtn:SetEnabledVisual(false)
    if aRefs.sellPostBtn then aRefs.sellPostBtn:SetEnabledVisual(false) end
    if aRefs.goToReagBtn then aRefs.goToReagBtn:SetEnabledVisual(false) end
    return
  end

  local rec = ev.recipe
  aRefs.scanOneBtn:SetEnabledVisual(true)
  aRefs.goToBuyBtn:SetEnabledVisual(true)

  aRefs.selIcon:SetTexture(H.GetItemIconSafe(rec.outId))
  aRefs.selTitle:SetText("|cffffd100" .. ev.outName .. "|r")

  local subParts = {}
  if ev.spd > 0 then
    table.insert(subParts, string.format("|cff38bdf8%d/д (%d%%)|r", ev.spd, ev.rate))
  end
  table.insert(subParts, "В сумке: |cffffffff" .. tostring(ev.inBagOutput) .. "|r")
  if ev.cdRem > 0 then
    table.insert(subParts, "|cffff6b6bКД " .. (H.FormatCooldownShort(ev.cdRem) or "") .. "|r")
  elseif rec.hasCD then
    table.insert(subParts, "|cff34d399КД ок|r")
  end
  aRefs.selSub:SetText(table.concat(subParts, " • "))

  -- Блок 1: Экономика и крафт
  local mCostStr = H.FormatMoneyCell(ev.marketCost, ev.allLive)
  local bCostStr = H.FormatMoneyCell(ev.buyCost, ev.allLive)
  local netStr = H.FormatMoneyCell(ev.netSell, ev.outLive)
  local profStr = H.FormatProfitCell(ev.marketProfit, ev.allLive)
  local roiStr = ev.roiPct and string.format(" (%s%d%%|r)", ev.roiPct >= 0 and "|cff34d399+" or "|cffff6b6b", ev.roiPct) or ""

  local econLines = {
    string.format("x%d (из сумок: |cff38bdf8%d|r) • Реги: %s", ev.targetQty, ev.canCraftFromBags, mCostStr),
    string.format("Продажа (-5%%): |cffffd100%s|r • Профит: %s%s", netStr, profStr, roiStr),
  }
  if aState.deductBags and ev.buyCost ~= nil and ev.marketCost ~= nil and ev.buyCost ~= ev.marketCost then
    table.insert(econLines, string.format(
      "|cff38bdf8Докупка:|r %s  ->  выручка - докупка: %s",
      bCostStr, H.FormatProfitCell(ev.buyProfit, ev.allLive)
    ))
  end
  aRefs.econText:SetText(table.concat(econLines, "\n"))
  aRefs.outBookText:SetText("|cff94a3b8Стакан продажи:|r\n" .. H.BuildBookPreviewText(rec.outId, 0, 3))

  -- Кнопка и поле крафта (сохраняем ручной ввод пользователя, не сбрасывая его при обновлении!)
  local defaultCraft = rec.hasCD and 1 or math.max(1, math.min(ev.targetQty, ev.canCraftFromBags))
  if aState.craftQtyRecipeId ~= rec.recipeID then
    aState.craftQtyRecipeId = rec.recipeID
    aState.craftQtyUserEdited = false
    if aRefs.craftQtyInput then
      aRefs.craftQtyInput:SetText(tostring(ev.canCraftFromBags > 0 and defaultCraft or 1))
    end
  elseif aRefs.craftQtyInput and not aRefs.craftQtyInput:HasFocus() then
    if not aState.craftQtyUserEdited then
      aRefs.craftQtyInput:SetText(tostring(ev.canCraftFromBags > 0 and defaultCraft or 1))
    else
      local curC = tonumber(aRefs.craftQtyInput:GetText()) or 1
      if ev.canCraftFromBags > 0 and curC > ev.canCraftFromBags then
        aRefs.craftQtyInput:SetText(tostring(ev.canCraftFromBags))
      end
    end
  end
  local shownCraft = defaultCraft
  if aRefs.craftQtyInput then
    local v = math.floor(tonumber(aRefs.craftQtyInput:GetText()) or defaultCraft)
    if v >= 1 then
      shownCraft = rec.hasCD and 1 or math.min(v, math.max(1, ev.canCraftFromBags))
    end
  end
  if ev.canCraftFromBags > 0 and ev.cdRem == 0 and rec.recipeID then
    aRefs.craftBtn:SetText(string.format("Скрафтить (%d)", shownCraft))
    aRefs.craftBtn:SetEnabledVisual(true)
  elseif ev.cdRem > 0 then
    aRefs.craftBtn:SetText("КД: " .. (H.FormatCooldownShort(ev.cdRem) or ""))
    aRefs.craftBtn:SetEnabledVisual(false)
  else
    aRefs.craftBtn:SetText("Нет реагентов")
    aRefs.craftBtn:SetEnabledVisual(false)
  end

  -- Блок 2: Выставление на аукцион (автоподстановка цены и кол-ва, вкл. свежескрафченное!)
  if aRefs.sellHdr then
    local bagClr = (ev.inBagOutput > 0) and "|cff34d399" or "|cff94a3b8"
    aRefs.sellHdr:SetText(string.format("|cff38bdf8ВЫСТАВИТЬ:|r %sв сумке %d шт|r", bagClr, ev.inBagOutput))
  end
  if aState.sellPriceRecipeId ~= rec.recipeID then
    aState.sellPriceRecipeId = rec.recipeID
    aState.sellPriceUserEdited = false
    aState.sellQtyUserEdited = false
    if ev.sellUnit and ev.sellUnit > 0 then
      H.SetSellPriceCopper(ev.sellUnit)
    elseif aRefs.sellPriceInput then
      aRefs.sellPriceInput:SetText("")
    end
    if aRefs.sellQtyInput then
      aRefs.sellQtyInput:SetText(tostring(ev.inBagOutput > 0 and ev.inBagOutput or 1))
    end
  else
    if (not aState.sellPriceUserEdited) and ev.sellUnit and ev.sellUnit > 0 and aRefs.sellPriceInput and not aRefs.sellPriceInput:HasFocus() then
      H.SetSellPriceCopper(ev.sellUnit)
    end
    if aRefs.sellQtyInput and not aRefs.sellQtyInput:HasFocus() then
      local curQ = tonumber(aRefs.sellQtyInput:GetText()) or 0
      if (not aState.sellQtyUserEdited) and ev.inBagOutput > 0 then
        aRefs.sellQtyInput:SetText(tostring(ev.inBagOutput))
      elseif ev.inBagOutput > 0 and (curQ <= 0 or curQ > ev.inBagOutput) then
        aRefs.sellQtyInput:SetText(tostring(ev.inBagOutput))
      end
    end
  end
  H.UpdateSellSummary()

  -- Блок 3: Умный конвейер выкупа реагентов на всю партию
  local remList, totalNonVendor, remTotalCost, missingVendor = H.GetRemainingReagentsInfo(ev)
  local nextRem = remList[1]
  if aRefs.rHdr then
    if #remList > 0 then
      local sumStr = remTotalCost and (" (~" .. NS.FormatMoneyPlain(remTotalCost) .. ")") or ""
      aRefs.rHdr:SetText(string.format("|cff34d399ПАРТИЯ x%d:|r |cffffd100ост. %d/%d рег.%s|r", ev.targetQty, #remList, totalNonVendor, sumStr))
    else
      aRefs.rHdr:SetText(string.format("|cff34d399ПАРТИЯ x%d: ВСЕ РЕГИ КУПЛЕНЫ!|r", ev.targetQty))
    end
  end

  local selRg = H.PickBestReagentForRecipe(ev)
  if selRg then
    aState.selectedReagentId = selRg.id
    aRefs.selReagIcon:SetTexture(H.GetItemIconSafe(selRg.id))
    local vTag = selRg.isVendor and " |cff34d399[Венд]|r" or ""
    aRefs.selReagTitle:SetText("|cff38bdf8" .. selRg.name .. "|r" .. vTag)
    if aRefs.goToReagBtn then
      aRefs.goToReagBtn:SetEnabledVisual(not selRg.isVendor)
    end

    local selRem, selPendingMail = H.GetReagentRemainingNeed(selRg)
    local isThisPending = aState.pendingBuy and aState.pendingBuy.itemID == selRg.id
    if not isThisPending then
      local defaultQty = (selRem > 0) and selRem or ((selRg.buyQty > 0) and selRg.buyQty or selRg.needQty)
      aRefs.reagQtyInput:SetText(tostring(defaultQty))
    end

    local ahOpen = aState.host and aState.host.isAHOpen and aState.host.isAHOpen()
    local availTxt = selRg.avail and (tostring(selRg.avail) .. " шт") or "?"
    local spdTxt = (selRg.spd > 0) and string.format("Спрос: %s", H.FormatDemandShort(selRg.spd, selRg.rate)) or "Спрос: --"

    if selRg.isVendor then
      aRefs.reagInfoText:SetText(string.format(
        "Надо: |cffffffff%d|r • В сумке: |cff34d399%d|r • У вендора: %s/шт",
        selRg.needQty, selRg.haveQty, NS.FormatMoneyPlain(VENDOR_ITEMS[selRg.id].price)
      ))
      if nextRem then
        aRefs.reagBuyBtn:SetText(string.format("Купить след. (%d)", nextRem.rem))
        aRefs.reagBuyBtn:SetEnabledVisual(ahOpen and true or false)
      else
        aRefs.reagBuyBtn:SetText("Купить у вендора")
        aRefs.reagBuyBtn:SetEnabledVisual(false)
      end
    elseif selRem == 0 then
      local mailNote = (selPendingMail > 0) and string.format(" (+%d на почте)", selPendingMail) or ""
      aRefs.reagInfoText:SetText(string.format(
        "|cff34d399Хватает (%d/%d%s)!|r • АН: %s • %s",
        selRg.haveQty, selRg.needQty, mailNote, availTxt, spdTxt
      ))
      if nextRem then
        aRefs.reagBuyBtn:SetText(string.format("Купить след. (%d)", nextRem.rem))
        aRefs.reagBuyBtn:SetEnabledVisual(ahOpen and true or false)
      elseif missingVendor then
        aRefs.reagBuyBtn:SetText(string.format("Колбы (%d) венд.", missingVendor.qty))
        aRefs.reagBuyBtn:SetEnabledVisual(false)
      else
        aRefs.reagBuyBtn:SetText("Всё куплено (OK)")
        aRefs.reagBuyBtn:SetEnabledVisual(false)
      end
    else
      local remCost = H.CalcBookCost(selRg.id, selRem)
      local costTxt = remCost and NS.FormatMoneyPlain(remCost) or "|cffff6b6bмало/нет цены|r"
      local mailNote = (selPendingMail > 0) and string.format("+%d почта", selPendingMail) or ""
      aRefs.reagInfoText:SetText(string.format(
        "Сумка %d%s/%d • Купить |cffffffff%d|r за %s\nАН: %s • %s",
        selRg.haveQty, mailNote, selRg.needQty, selRem, costTxt, availTxt, spdTxt
      ))
      local btnLbl = (#remList > 1)
        and string.format("Купить след. (%d)", selRem)
        or string.format("Выкупить (%d)", selRem)
      aRefs.reagBuyBtn:SetText(btnLbl)
      aRefs.reagBuyBtn:SetEnabledVisual(ahOpen and true or false)
    end
    aRefs.reagBookText:SetText(H.BuildBookPreviewText(selRg.id, (selRem > 0) and selRem or selRg.needQty, 3))
  end
end

-- ==================== АДАПТИВНАЯ ТАБЛИЦА (АККОРДЕОН) ====================

function H.LayoutHeaderColumns()
  if not aRefs.hdrBar then return end
  local w = aRefs.hdrBar:GetWidth() or 600
  if w < 450 then w = 450 end

  local rightX = 0
  local orderRight = {
    { k = "roi",    w = COL_W_ACT },
    { k = "demand", w = COL_W_SPD },
    { k = "profit", w = COL_W_PROF },
    { k = "sell",   w = COL_W_SELL },
    { k = "cost",   w = COL_W_COST },
    { k = "bags",   w = COL_W_BAGS },
  }
  for _, c in ipairs(orderRight) do
    local hb = aState.hdrBtns[c.k]
    if hb then
      hb:ClearAllPoints()
      hb:SetSize(c.w, 20)
      hb:SetPoint("RIGHT", aRefs.hdrBar, "RIGHT", -rightX, 0)
    end
    rightX = rightX + c.w + COL_GAP
  end
  local nameHb = aState.hdrBtns["name"]
  if nameHb then
    nameHb:ClearAllPoints()
    nameHb:SetPoint("LEFT", aRefs.hdrBar, "LEFT", 26, 0)
    nameHb:SetPoint("RIGHT", aRefs.hdrBar, "RIGHT", -(rightX + 4), 0)
    nameHb:SetHeight(20)
  end
end

function H.LayoutRowColumns(row, rowW)
  row:SetWidth(rowW)
  local rightX = 4

  -- Колонка 6 (крайняя правая): % / кнопка «Выкуп»
  row.col5:ClearAllPoints()
  row.col5:SetWidth(COL_W_ACT)
  row.col5:SetPoint("RIGHT", row, "RIGHT", -rightX, 0)

  row.buyBtn:ClearAllPoints()
  row.buyBtn:SetSize(COL_W_ACT - 2, 20)
  row.buyBtn:SetPoint("RIGHT", row, "RIGHT", -rightX, 0)
  rightX = rightX + COL_W_ACT + COL_GAP

  -- Колонка 5: Спрос (для рецепта И для реагента!)
  row.colSpd:ClearAllPoints()
  row.colSpd:SetWidth(COL_W_SPD)
  row.colSpd:SetPoint("RIGHT", row, "RIGHT", -rightX, 0)
  rightX = rightX + COL_W_SPD + COL_GAP

  -- Колонка 4: Профит (для рецепта) / На АН (для реагента)
  row.col4:ClearAllPoints()
  row.col4:SetWidth(COL_W_PROF)
  row.col4:SetPoint("RIGHT", row, "RIGHT", -rightX, 0)
  rightX = rightX + COL_W_PROF + COL_GAP

  -- Колонка 3: Продажа (для рецепта) / Сумма рега (для реагента)
  row.col3:ClearAllPoints()
  row.col3:SetWidth(COL_W_SELL)
  row.col3:SetPoint("RIGHT", row, "RIGHT", -rightX, 0)
  rightX = rightX + COL_W_SELL + COL_GAP

  -- Колонка 2: Реагенты (для рецепта) / Цена 1 шт (для реагента)
  row.col2:ClearAllPoints()
  row.col2:SetWidth(COL_W_COST)
  row.col2:SetPoint("RIGHT", row, "RIGHT", -rightX, 0)
  rightX = rightX + COL_W_COST + COL_GAP

  -- Колонка 1: Сумка
  row.col1:ClearAllPoints()
  row.col1:SetWidth(COL_W_BAGS)
  row.col1:SetPoint("RIGHT", row, "RIGHT", -rightX, 0)
  rightX = rightX + COL_W_BAGS + COL_GAP + 4

  -- Название автоматически занимает ВСЮ оставшуюся ширину слева!
  row._nameRightPad = rightX
end

function H.AcquireRow(idx)
  local row = aState.rowPool[idx]
  if row then return row end

  row = CreateFrame("Button", nil, aRefs.listChild, "BackdropTemplate")
  row:SetSize(aState.rowWidth or 600, 26)
  row:SetBackdrop(BACKDROP_MAIN)

  row.accent = row:CreateTexture(nil, "ARTWORK")
  row.accent:SetWidth(3)
  row.accent:SetPoint("TOPLEFT", 0, 0)
  row.accent:SetPoint("BOTTOMLEFT", 0, 0)

  row.toggleFs = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.toggleFs:SetPoint("LEFT", 5, 0)
  row.toggleFs:SetWidth(20)
  row.toggleFs:SetJustifyH("CENTER")

  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(18, 18)
  row.icon:SetPoint("LEFT", 26, 0)

  row.nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.nameFs:SetJustifyH("LEFT")
  row.nameFs:SetWordWrap(false)
  if row.nameFs.SetMaxLines then row.nameFs:SetMaxLines(1) end

  local function MakeCol()
    local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetJustifyH("RIGHT")
    fs:SetWordWrap(false)
    if fs.SetMaxLines then fs:SetMaxLines(1) end
    return fs
  end
  row.col1   = MakeCol()
  row.col2   = MakeCol()
  row.col3   = MakeCol()
  row.col4   = MakeCol()
  row.colSpd = MakeCol()
  row.col5   = MakeCol()

  local buyBtn = H.CreateBtn(row, COL_W_ACT - 2, 20, "Выкуп", 0.08, 0.46, 0.34)
  buyBtn:Hide()
  buyBtn:SetScript("OnClick", function(self)
    local d = self:GetParent()._data
    if not d or d.kind ~= "reagent" then return end
    local rg = d.rg
    local ev = d.ev
    if rg.isVendor then return end
    local pb = aState.pendingBuy
    if pb and pb.itemID == rg.id and pb.unit ~= nil then
      H.ConfirmBuyReagent()
      return
    end
    local q = (rg.buyQty > 0) and rg.buyQty or rg.needQty
    H.StartBuyReagent(rg.id, q, rg.name, ev.recipe.recipeID)
  end)
  row.buyBtn = buyBtn

  H.LayoutRowColumns(row, aState.rowWidth or 600)

  row:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.85, 1.0, 0.9)
    local d = self._data
    if not d then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if d.kind == "recipe" then
      local ev = d.ev
      GameTooltip:AddLine(ev.outName, 1.0, 0.85, 0.2)
      GameTooltip:AddLine(string.format("Партия: x%d (выход: %.0f шт) • Готово из сумок: %d", ev.targetQty, ev.outQtyTotal, ev.canCraftFromBags), 0.75, 0.85, 0.95)
      if ev.spd > 0 then
        GameTooltip:AddLine(string.format("Спрос крафта (Forever-EU): %d шт/день (выкуп %d%%)", ev.spd, ev.rate), 0.35, 0.88, 1.0)
      end
      if ev.cdRem > 0 then
        GameTooltip:AddLine("Кулдаун: осталось " .. (H.FormatCooldownShort(ev.cdRem) or ""), 1.0, 0.45, 0.45)
      end
      GameTooltip:AddLine(" ")
      GameTooltip:AddDoubleLine("Реагенты (рынок):", H.FormatMoneyCell(ev.marketCost, ev.allLive), 0.85, 0.88, 0.92, 1, 1, 1)
      if ev.buyCost ~= nil and ev.marketCost ~= nil and ev.buyCost ~= ev.marketCost then
        GameTooltip:AddDoubleLine("Докупка (минус сумки):", H.FormatMoneyCell(ev.buyCost, ev.allLive), 0.35, 0.88, 1.0, 1, 1, 1)
      end
      GameTooltip:AddDoubleLine("Продажа АН (чистыми -5%):", H.FormatMoneyCell(ev.netSell, ev.outLive), 0.85, 0.88, 0.92, 1.0, 0.88, 0.35)
      GameTooltip:AddDoubleLine("Честный профит:", H.FormatProfitCell(ev.marketProfit, ev.allLive), 0.85, 0.88, 0.92, 1, 1, 1)
      local reagFlipSum = 0
      for _, rg in ipairs(ev.reagents) do
        if rg.flipDeal and rg.flipDeal.totalProfit then
          reagFlipSum = reagFlipSum + rg.flipDeal.totalProfit
        end
      end
      if reagFlipSum > 0 then
        if (not ev.displayProfit) or reagFlipSum > ev.displayProfit then
          GameTooltip:AddLine(
            string.format("СОВЕТ: ФЛИП РЕГОВ выгоднее крафта (+%s vs %s)!", NS.FormatMoneyPlain(reagFlipSum), NS.FormatMoneyPlain(ev.displayProfit or 0)),
            1.0, 0.78, 0.20, true
          )
        else
          GameTooltip:AddLine(
            string.format("Крафт выгоднее флипа регов (+%s vs +%s) - крафтим!", NS.FormatMoneyPlain(ev.displayProfit or 0), NS.FormatMoneyPlain(reagFlipSum)),
            0.30, 0.95, 0.65, true
          )
        end
      end
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("Состав на партию (и спрос реагентов):", 0.3, 0.95, 0.7)
      for _, rg in ipairs(ev.reagents) do
        local bagTag = (rg.haveQty >= rg.needQty) and "|cff34d399[ЕСТЬ]|r" or string.format("|cff38bdf8(%d/%d)|r", rg.haveQty, rg.needQty)
        local cTxt = rg.isVendor and (NS.FormatMoneyPlain(rg.marketCost or 0) .. " венд.") or H.FormatMoneyCell(rg.marketCost, rg.isLive)
        local sTag = (not rg.isVendor and rg.spd > 0) and string.format(" [%d/д]", rg.spd) or ""
        GameTooltip:AddDoubleLine(
          string.format("  %dx %s %s", rg.needQty, rg.name, bagTag),
          cTxt .. sTag, 0.9, 0.9, 0.9, 1.0, 0.88, 0.4
        )
        if rg.flipDeal then
          GameTooltip:AddLine(
            string.format("     -> Флип: купить %d шт, продать по %s (+%s)", rg.flipDeal.buyQty or 0, NS.FormatMoneyPlain(rg.flipDeal.sellPrice or 0), NS.FormatMoneyPlain(rg.flipDeal.totalProfit or 0)),
            0.35, 0.88, 1.0
          )
        end
      end
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("ЛКМ - развернуть реагенты, скрафтить и выставить справа.", 0.6, 0.75, 0.85)
    elseif d.kind == "reagent" then
      local rg = d.rg
      local ev = d.ev
      GameTooltip:AddLine(rg.name, 0.25, 0.85, 1.0)
      GameTooltip:AddLine("Реагент для: " .. ev.outName, 0.85, 0.85, 0.85)
      GameTooltip:AddLine(string.format("На 1 крафт: %d шт | На x%d: %d шт", rg.perCraft, ev.targetQty, rg.needQty), 0.9, 0.9, 0.9)
      GameTooltip:AddLine(string.format("В сумке: %d шт | Докупить: %d шт", rg.haveQty, rg.buyQty), 0.35, 0.95, 0.65)
      if rg.isVendor then
        GameTooltip:AddLine("Продаётся у торговца алхимией - не покупай на АН!", 0.25, 0.95, 0.55)
      elseif rg.flipDeal then
        GameTooltip:AddLine(
          string.format("Флип травы: купить %d шт -> продать по %s (+%s)", rg.flipDeal.buyQty or 0, NS.FormatMoneyPlain(rg.flipDeal.sellPrice or 0), NS.FormatMoneyPlain(rg.flipDeal.totalProfit or 0)),
          1.0, 0.82, 0.25, true
        )
      else
        if rg.spd > 0 then
          GameTooltip:AddLine(string.format("Спрос реагента (Forever-EU): %d шт/день (выкуп %d%%)", rg.spd, rg.rate), 0.35, 0.92, 1.0)
        end
        if rg.avail then
          GameTooltip:AddLine(string.format("На аукционе сейчас: %d шт", rg.avail), 0.6, 0.85, 1.0)
        end
        if rg.unitPrice then
          GameTooltip:AddDoubleLine("Цена 1 шт на АН:", NS.FormatMoneyPlain(rg.unitPrice), 0.85, 0.88, 0.92, 1.0, 0.88, 0.35)
          GameTooltip:AddDoubleLine("Если продать 1 шт (-5%):", NS.FormatMoneyPlain(math.floor(rg.unitPrice * 0.95)), 0.75, 0.82, 0.90, 0.35, 0.95, 0.65)
        end
        if rg.buyCost then
          GameTooltip:AddDoubleLine("Сумма докупки:", NS.FormatMoneyPlain(rg.buyCost), 0.85, 0.88, 0.92, 1.0, 0.85, 0.2)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Клик по «Выкуп» справа - купить недостающее (2 клика).", 0.3, 0.95, 0.7)
      end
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
    if d.kind == "recipe" then
      local rid = d.ev.recipe.recipeID
      aState.expanded[rid] = not aState.expanded[rid]
      aState.selectedRecipeId = rid
      aState.selectedReagentId = nil
      Alchemy.Refresh()
    elseif d.kind == "reagent" then
      aState.selectedRecipeId = d.ev.recipe.recipeID
      aState.selectedReagentId = d.rg.id
      Alchemy.Refresh()
    end
  end)

  aState.rowPool[idx] = row
  return row
end

function H.UpdateTopControlsVisual()
  for k, cb in pairs(aState.catBtns) do
    if aState.catFilter == k then
      cb:SetBaseColor(0.08, 0.44, 0.32)
    else
      cb:SetBaseColor(0.10, 0.14, 0.20)
    end
  end
  if aRefs.autoQtyBtn then
    if aState.autoQty then
      aRefs.autoQtyBtn:SetBaseColor(0.08, 0.48, 0.36)
    else
      aRefs.autoQtyBtn:SetBaseColor(0.10, 0.14, 0.20)
    end
  end
  for qv, qb in pairs(aState.qtyBtns) do
    if (not aState.autoQty) and aState.qty == qv then
      qb:SetBaseColor(0.08, 0.42, 0.36)
    else
      qb:SetBaseColor(0.10, 0.14, 0.20)
    end
  end
  if aRefs.qtyInput and not aRefs.qtyInput:HasFocus() then
    aRefs.qtyInput:SetText(aState.autoQty and "Авто" or tostring(aState.qty))
  end
  if aRefs.deductCb then aRefs.deductCb:SetChecked(aState.deductBags) end
  if aRefs.profitCb then aRefs.profitCb:SetChecked(aState.onlyProfit) end
  if aRefs.roi20Cb then aRefs.roi20Cb:SetChecked(aState.minRoi20) end
  if aRefs.min3gCb then aRefs.min3gCb:SetChecked(aState.minProfit3g) end
  if aRefs.bagsCb then aRefs.bagsCb:SetChecked(aState.onlyWithBags) end
  if Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
  if aRefs.top10Btn then
    if aState.top10Only then
      aRefs.top10Btn:SetBaseColor(0.56, 0.38, 0.06)
    else
      aRefs.top10Btn:SetBaseColor(0.14, 0.16, 0.22)
    end
  end
  if aRefs.scanBtn and not NS.Scanner.IsRunning() then
    aRefs.scanBtn:SetText(H.GetScanBtnLabel())
  end

  for k, hb in pairs(aState.hdrBtns) do
    if hb and hb.fs then
      if aState.sortMode == k then
        local dirMark = aState.sortDesc and " (-)" or " (+)"
        hb.fs:SetText("|cff00e5ff" .. hb._baseTitle .. dirMark .. "|r")
      else
        hb.fs:SetText("|cffffd100" .. hb._baseTitle .. "|r")
      end
    end
  end
end

function Alchemy.Refresh()
  if not aRefs.root then return end
  H.UpdateTopControlsVisual()
  H.LayoutHeaderColumns()

  if aRefs.listPanel then
    local pw = math.max(540, math.floor((aRefs.listPanel:GetWidth() or 640) - 28))
    aState.rowWidth = pw
    if aRefs.listChild then aRefs.listChild:SetWidth(pw) end
  end

  local recipes, isSynced, syncChar = H.GetActiveRecipes()
  local evaluated = {}
  aState.evalByRecipe = {}
  local profitableCount = 0
  local liveCount = 0
  local topProfit = nil

  for _, rec in ipairs(recipes) do
    local ev = H.EvaluateRecipe(rec)
    aState.evalByRecipe[rec.recipeID] = ev

    local passCat = (aState.catFilter == "all" or rec.cat == aState.catFilter)
    local passProfit = (not aState.onlyProfit) or (ev.displayProfit ~= nil and ev.displayProfit > 0)
    local passRoi = (not aState.minRoi20) or (ev.roiPct ~= nil and ev.roiPct >= 20)
    local passMin3g = (not aState.minProfit3g) or (ev.displayProfit ~= nil and ev.displayProfit >= 30000)
    local passCd = (aState.catFilter == "transmute") or not ((rec.cat == "transmute" or rec.hasCD) and ev.cdRem and ev.cdRem > 0)
    local passBags = (not aState.onlyWithBags) or ev.hasAnyNonVendorInBag

    if passCat and passProfit and passRoi and passMin3g and passCd and passBags then
      table.insert(evaluated, ev)
      if ev.allLive then liveCount = liveCount + 1 end
      if ev.displayProfit ~= nil and ev.displayProfit > 0 then
        profitableCount = profitableCount + 1
        if (not topProfit) or ev.displayProfit > topProfit.displayProfit then
          topProfit = ev
        end
      end
    end
  end

  local totalFiltered = #evaluated
  if aState.top10Only and #evaluated > 10 then
    -- В режиме «★ Топ-10» всегда оставляем 10 самых прибыльных рецептов, остальные сворачиваем
    table.sort(evaluated, function(a, b)
      local pa, pb = a.displayProfit, b.displayProfit
      if pa == nil and pb == nil then return (a.outName or "") < (b.outName or "") end
      if pa == nil then return false end
      if pb == nil then return true end
      if pa ~= pb then return pa > pb end
      return (a.spd or 0) > (b.spd or 0)
    end)
    local trimmed = {}
    for idx = 1, 10 do
      trimmed[idx] = evaluated[idx]
    end
    evaluated = trimmed
  end

  local sm = aState.sortMode or "profit"
  local desc = aState.sortDesc and true or false
  local function GetMetric(ev)
    if sm == "profit" then return ev.displayProfit
    elseif sm == "roi" then return ev.roiPct
    elseif sm == "demand" then return ev.spd
    elseif sm == "cost" then return ev.displayCost
    elseif sm == "sell" then return ev.netSell
    elseif sm == "bags" then return ev.canCraftFromBags
    else return nil
    end
  end

  table.sort(evaluated, function(a, b)
    if sm == "name" then
      if desc then return (a.outName or "") > (b.outName or "") end
      return (a.outName or "") < (b.outName or "")
    end
    local va, vb = GetMetric(a), GetMetric(b)
    if va == nil and vb == nil then return (a.outName or "") < (b.outName or "") end
    if va == nil then return false end
    if vb == nil then return true end
    if va ~= vb then
      if desc then return va > vb else return va < vb end
    end
    return (a.outName or "") < (b.outName or "")
  end)

  aState.visibleRecipes = evaluated

  local selVisible = false
  if aState.selectedRecipeId then
    for _, ev in ipairs(evaluated) do
      if ev.recipe.recipeID == aState.selectedRecipeId then
        selVisible = true
        break
      end
    end
  end
  if (not selVisible) and #evaluated > 0 then
    aState.selectedRecipeId = evaluated[1].recipe.recipeID
    aState.selectedReagentId = nil
  end

  local srcTag = isSynced
    and string.format("|cff34d399твоя книга (%s)|r", syncChar or "Алхимия")
    or "|cffffd100базовый список - жми «Считать рецепты»!|r"
  local bestTxt = "|cff94a3b8Жми «Скан цен АН» для живого профита|r"
  if topProfit then
    local roiT = topProfit.roiPct and string.format(" (+%d%%)", topProfit.roiPct) or ""
    bestTxt = string.format(
      "|cff34d399ТОП:|r |cffffd100%s|r (%s%s)",
      topProfit.outName, H.FormatProfitCell(topProfit.displayProfit, topProfit.allLive), roiT
    )
  end
  local cntTag = aState.top10Only
    and string.format("|cffffd100Топ-%d|r из %d", #evaluated, totalFiltered)
    or tostring(#evaluated)
  aRefs.summaryText:SetText(string.format(
    "Рецептов: %s (%s)  •  В плюсе: |cff34d399%d|r (живых: %d)  •  %s",
    cntTag, srcTag, profitableCount, liveCount, bestTxt
  ))

  local flat = {}
  for _, ev in ipairs(evaluated) do
    table.insert(flat, { kind = "recipe", ev = ev })
    if aState.expanded[ev.recipe.recipeID] then
      for _, rg in ipairs(ev.reagents) do
        table.insert(flat, { kind = "reagent", ev = ev, rg = rg })
      end
    end
  end
  aState.flatRows = flat

  if #flat == 0 then
    aRefs.emptyBanner:SetText(
      "По текущим фильтрам рецептов не найдено.\n\nСними галочку «Только в плюс» / «Есть ресурсы в сумках» или нажми «Считать рецепты» и «Скан цен АН»."
    )
    aRefs.emptyBanner:Show()
  else
    aRefs.emptyBanner:Hide()
  end

  local ahOpen = aState.host and aState.host.isAHOpen and aState.host.isAHOpen()
  local rowW = aState.rowWidth or 600
  local y = 0
  for i, item in ipairs(flat) do
    local row = H.AcquireRow(i)
    row._data = item
    H.LayoutRowColumns(row, rowW)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", aRefs.listChild, "TOPLEFT", 0, -y)

    if item.kind == "recipe" then
      local ev = item.ev
      local rec = ev.recipe
      local isExp = aState.expanded[rec.recipeID] and true or false
      local isSel = (aState.selectedRecipeId == rec.recipeID)

      row:SetHeight(26)
      y = y + 28

      if isSel then
        row:SetBackdropColor(0.08, 0.22, 0.24, 0.96)
        row._brdrR, row._brdrG, row._brdrB = 0.0, 0.76, 0.72
      else
        row:SetBackdropColor(0.07, 0.10, 0.15, 0.95)
        row._brdrR, row._brdrG, row._brdrB = 0.16, 0.23, 0.32
      end
      row:SetBackdropBorderColor(row._brdrR, row._brdrG, row._brdrB, 0.85)

      if ev.displayProfit and ev.displayProfit > 0 then
        row.accent:SetColorTexture(0.20, 0.86, 0.52, 0.95)
      elseif ev.displayProfit and ev.displayProfit < 0 then
        row.accent:SetColorTexture(0.90, 0.32, 0.32, 0.85)
      else
        row.accent:SetColorTexture(0.35, 0.45, 0.58, 0.7)
      end

      row.toggleFs:ClearAllPoints()
      row.toggleFs:SetPoint("LEFT", 5, 0)
      row.toggleFs:SetText(isExp and "|cff00e5ff[-]|r" or "|cff94a3b8[+]|r")
      row.toggleFs:Show()

      row.icon:ClearAllPoints()
      row.icon:SetPoint("LEFT", 26, 0)
      row.icon:SetSize(18, 18)
      row.icon:SetTexture(H.GetItemIconSafe(rec.outId))

      row.nameFs:ClearAllPoints()
      row.nameFs:SetPoint("LEFT", row, "LEFT", 48, 0)
      row.nameFs:SetPoint("RIGHT", row, "RIGHT", -(row._nameRightPad or 490), 0)
      local cdTag = ""
      if ev.cdRem > 0 then
        cdTag = " |cffff6b6b[" .. (H.FormatCooldownShort(ev.cdRem) or "КД") .. "]|r"
      elseif rec.hasCD then
        cdTag = " |cff34d399[КД ок]|r"
      end
      local bagOutTag = (ev.inBagOutput > 0) and string.format(" |cff38bdf8(есть %d)|r", ev.inBagOutput) or ""
      row.nameFs:SetText("|cffffffff" .. ev.outName .. "|r" .. bagOutTag .. cdTag)

      row.col1:SetText(ev.canCraftFromBags > 0 and ("|cff34d399" .. ev.canCraftFromBags .. "|r") or "|cff64748b0|r")
      row.col2:SetText(H.FormatMoneyCell(ev.displayCost, ev.allLive))
      row.col3:SetText(H.FormatMoneyCell(ev.netSell, ev.outLive))
      row.col4:SetText(H.FormatProfitCell(ev.displayProfit, ev.allLive))
      row.colSpd:SetText(H.FormatDemandShort(ev.spd, ev.rate))

      if ev.roiPct ~= nil then
        local rClr = (ev.roiPct >= 15) and "|cff34d399" or ((ev.roiPct > 0) and "|cffffd100" or "|cffff6b6b")
        row.col5:SetText(string.format("%s%s%d%%|r", rClr, ev.roiPct >= 0 and "+" or "", ev.roiPct))
      else
        row.col5:SetText("|cff64748b--|r")
      end
      row.col5:Show()
      row.buyBtn:Hide()
    else
      -- Раскрытая строка реагента: цена 1 шт, сумма, кол-во на АН, СПРОС РЕАГЕНТА и кнопка «Выкуп» справа!
      local ev = item.ev
      local rg = item.rg
      local isSelReag = (aState.selectedRecipeId == ev.recipe.recipeID and aState.selectedReagentId == rg.id)

      row:SetHeight(24)
      y = y + 25

      if isSelReag then
        row:SetBackdropColor(0.08, 0.19, 0.24, 0.96)
        row._brdrR, row._brdrG, row._brdrB = 0.22, 0.72, 0.92
      else
        row:SetBackdropColor(0.04, 0.07, 0.11, 0.94)
        row._brdrR, row._brdrG, row._brdrB = 0.12, 0.18, 0.26
      end
      row:SetBackdropBorderColor(row._brdrR, row._brdrG, row._brdrB, 0.80)

      if rg.haveQty >= rg.needQty then
        row.accent:SetColorTexture(0.20, 0.82, 0.48, 0.85)
      elseif rg.isVendor then
        row.accent:SetColorTexture(0.65, 0.55, 0.25, 0.85)
      else
        row.accent:SetColorTexture(0.22, 0.68, 0.95, 0.85)
      end

      row.toggleFs:ClearAllPoints()
      row.toggleFs:SetPoint("LEFT", 14, 0)
      row.toggleFs:SetText("|cff475569>|r")
      row.toggleFs:Show()

      row.icon:ClearAllPoints()
      row.icon:SetPoint("LEFT", 34, 0)
      row.icon:SetSize(16, 16)
      row.icon:SetTexture(H.GetItemIconSafe(rg.id))

      row.nameFs:ClearAllPoints()
      row.nameFs:SetPoint("LEFT", row, "LEFT", 54, 0)
      row.nameFs:SetPoint("RIGHT", row, "RIGHT", -(row._nameRightPad or 490), 0)
      local vNote = rg.isVendor and " |cff94a3b8[Венд]|r" or ""
      row.nameFs:SetText(string.format("|cff38bdf8%dx|r %s%s", rg.needQty, rg.name, vNote))

      local bagClr = (rg.haveQty >= rg.needQty) and "|cff34d399" or ((rg.haveQty > 0) and "|cffffd100" or "|cff94a3b8")
      row.col1:SetText(string.format("%s%d/%d|r", bagClr, rg.haveQty, rg.needQty))
      row.col2:SetText(H.FormatMoneyCell(rg.unitPrice, rg.isLive))
      row.col3:SetText(H.FormatMoneyCell(rg.activeCost, rg.isLive))
      if rg.isVendor then
        row.col4:SetText("|cff94a3b8Торговец|r")
        row.colSpd:SetText("|cff64748bвендор|r")
      else
        row.col4:SetText(rg.avail and ("|cff94a3b8АН: " .. rg.avail .. "|r") or "|cff64748b--|r")
        row.colSpd:SetText(H.FormatDemandShort(rg.spd, rg.rate))
      end

      row.col5:Hide()
      row.buyBtn:Show()

      local pb = aState.pendingBuy
      local isPendingConfirm = pb and pb.itemID == rg.id and pb.unit ~= nil
      if rg.isVendor then
        row.buyBtn:SetText("Вендор")
        row.buyBtn:SetBaseColor(0.24, 0.24, 0.28)
        row.buyBtn:SetEnabledVisual(false)
      elseif isPendingConfirm then
        row.buyBtn:SetText("КУПИТЬ!")
        row.buyBtn:SetBaseColor(0.10, 0.64, 0.26)
        row.buyBtn:SetEnabledVisual(true)
      elseif rg.buyQty <= 0 then
        row.buyBtn:SetText("Есть!")
        row.buyBtn:SetBaseColor(0.12, 0.34, 0.22)
        row.buyBtn:SetEnabledVisual(false)
      else
        row.buyBtn:SetText(string.format("Выкуп %d", rg.buyQty))
        row.buyBtn:SetBaseColor(0.08, 0.46, 0.36)
        row.buyBtn:SetEnabledVisual(ahOpen and true or false)
      end
    end

    row:Show()
  end

  for j = #flat + 1, #aState.rowPool do
    aState.rowPool[j]:Hide()
  end
  aRefs.listChild:SetHeight(math.max(1, y + 6))

  H.RefreshRightPanel()
end

-- ==================== ПОСТРОЕНИЕ ИНТЕРФЕЙСА ВКЛАДКИ ====================

function Alchemy.Build(parent, hostCallbacks)
  aRefs.root = parent
  aState.host = hostCallbacks or {}
  H.LoadSettings()

  local evFrame = CreateFrame("Frame")
  evFrame:RegisterEvent("TRADE_SKILL_SHOW")
  evFrame:RegisterEvent("TRADE_SKILL_DATA_SOURCE_CHANGED")
  evFrame:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
  evFrame:SetScript("OnEvent", function(_, evName)
    -- Не дёргаем тяжёлый перескан во время активного каста крафта!
    if evName == "TRADE_SKILL_LIST_UPDATE" then
      if UnitCastingInfo and UnitCastingInfo("player") then return end
      if (time() - (aState.lastAutoSyncAt or 0)) < 15 then return end
    end
    if aState.syncTimerPending then return end
    aState.syncTimerPending = true
    C_Timer.After(0.35, function()
      aState.syncTimerPending = false
      if UnitCastingInfo and UnitCastingInfo("player") then return end
      local n = H.SyncFromTradeSkill(true)
      if n and n > 0 then
        aState.lastAutoSyncAt = time()
      end
    end)
  end)

  -- ===== ВЕРХНЯЯ ПАНЕЛЬ 1: КАТЕГОРИИ + СИНХРОНИЗАЦИЯ + СКАН ЦЕН =====
  local topBar1 = CreateFrame("Frame", nil, parent)
  topBar1:SetPoint("TOPLEFT", 8, -8)
  topBar1:SetPoint("TOPRIGHT", -8, -8)
  topBar1:SetHeight(24)

  local catDefs = {
    { k = "all",       t = "Все",       w = 48 },
    { k = "transmute", t = "Трансмут",  w = 78 },
    { k = "potion",    t = "Зелья",     w = 60 },
    { k = "elixir",    t = "Эликсиры",  w = 76 },
    { k = "flask",     t = "Настои",    w = 64 },
    { k = "other",     t = "Прочее",    w = 64 },
  }
  local cx = 0
  for _, cd in ipairs(catDefs) do
    local cb = H.CreateBtn(topBar1, cd.w, 22, cd.t, 0.10, 0.14, 0.20)
    cb:SetPoint("LEFT", topBar1, "LEFT", cx, 0)
    cx = cx + cd.w + 4
    local ck = cd.k
    cb:SetScript("OnClick", function()
      H.CancelBuy(true)
      aState.catFilter = ck
      H.SaveSettings()
      Alchemy.Refresh()
    end)
    aState.catBtns[ck] = cb
  end

  local top10Btn = H.CreateBtn(topBar1, 86, 22, "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12:12:0:0|t Топ-10", 0.14, 0.16, 0.22)
  top10Btn:SetPoint("LEFT", topBar1, "LEFT", cx + 4, 0)
  aRefs.top10Btn = top10Btn
  top10Btn:SetScript("OnClick", function()
    H.CancelBuy(true)
    aState.top10Only = not aState.top10Only
    H.SaveSettings()
    Alchemy.Refresh()
    if aState.top10Only then
      H.SetMsg("Режим Топ-10: показаны 10 самых прибыльных! «Скан Топ-10» обновит только их.", 1.0, 0.86, 0.28)
    else
      H.SetMsg("Показаны все рецепты! «Скан цен АН» обновит весь список.", 0.3, 0.85, 1.0)
    end
  end)
  top10Btn:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Режим Топ-10 самых прибыльных", 1.0, 0.85, 0.2)
    GameTooltip:AddLine("1-й клик: оставить только 10 самых прибыльных рецептов", 0.85, 0.90, 0.95, true)
    GameTooltip:AddLine("и быстро сканировать только их кнопкой «Скан Топ-10».", 0.35, 0.95, 0.65, true)
    GameTooltip:AddLine("2-й клик: развернуть все рецепты и сканировать всё.", 0.75, 0.82, 0.90, true)
    GameTooltip:Show()
  end)
  top10Btn:HookScript("OnLeave", function() GameTooltip:Hide() end)

  local scanBtn = H.CreateBtn(topBar1, 126, 22, H.GetScanBtnLabel(), 0.06, 0.48, 0.56)
  scanBtn:SetPoint("RIGHT", topBar1, "RIGHT", 0, 0)
  aRefs.scanBtn = scanBtn
  scanBtn:SetScript("OnClick", function()
    H.ScanCurrentView()
  end)

  local syncBtn = H.CreateBtn(topBar1, 142, 22, "Считать рецепты", 0.14, 0.36, 0.24)
  syncBtn:SetPoint("RIGHT", scanBtn, "LEFT", -6, 0)
  aRefs.syncBtn = syncBtn
  syncBtn:SetScript("OnClick", function()
    if H.IsAlchemyOpen() then
      local n = H.SyncFromTradeSkill(false)
      if n == 0 then
        H.SetMsg("Не удалось прочитать рецепты - убедись, что открыта Алхимия!", 1.0, 0.65, 0.35)
      end
    elseif C_TradeSkillUI and C_TradeSkillUI.OpenTradeSkill then
      pcall(C_TradeSkillUI.OpenTradeSkill, 171)
      H.SetMsg("Открываю книгу Алхимии и считываю твои рецепты...", 0.3, 0.85, 1.0)
      C_Timer.After(0.55, function()
        local n = H.SyncFromTradeSkill(false)
        if n == 0 then
          H.SetMsg("Открой окно Алхимии вручную (K -> Алхимия) - рецепты считаются сами!", 1.0, 0.78, 0.35)
        end
      end)
    else
      H.SetMsg("Открой окно Алхимии (K -> Алхимия) - рецепты подтянутся автоматически!", 1.0, 0.78, 0.35)
    end
  end)

  -- ===== ВЕРХНЯЯ ПАНЕЛЬ 2: ПАРТИЯ + ФИЛЬТРЫ =====
  local topBar2 = CreateFrame("Frame", nil, parent)
  topBar2:SetPoint("TOPLEFT", 8, -36)
  topBar2:SetPoint("TOPRIGHT", -8, -36)
  topBar2:SetHeight(24)

  local qLbl = topBar2:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  qLbl:SetPoint("LEFT", 0, 0)
  qLbl:SetText("Партия:")

  local qx = 48
  local autoBtn = H.CreateBtn(topBar2, 42, 20, "Авто", 0.08, 0.48, 0.36)
  autoBtn:SetPoint("LEFT", topBar2, "LEFT", qx, 0)
  qx = qx + 45
  autoBtn:SetScript("OnClick", function()
    H.CancelBuy(true)
    aState.autoQty = true
    H.SaveSettings()
    Alchemy.Refresh()
    H.SetMsg("Режим Авто: сам ставит 60/40/20 шт по дневному спросу (1 шт для КД).", 0.35, 0.95, 0.70)
  end)
  aRefs.autoQtyBtn = autoBtn

  for _, qv in ipairs({ 1, 20, 40, 60 }) do
    local qb = H.CreateBtn(topBar2, 32, 20, "x" .. qv, 0.10, 0.14, 0.20)
    qb:SetPoint("LEFT", topBar2, "LEFT", qx, 0)
    qx = qx + 35
    local qVal = qv
    qb:SetScript("OnClick", function()
      H.CancelBuy(true)
      aState.autoQty = false
      aState.qty = qVal
      H.SaveSettings()
      Alchemy.Refresh()
    end)
    aState.qtyBtns[qVal] = qb
  end

  local qtyInp = CreateFrame("EditBox", nil, topBar2, "BackdropTemplate")
  qtyInp:SetPoint("LEFT", topBar2, "LEFT", qx + 2, 0)
  qtyInp:SetSize(38, 20)
  qtyInp:SetAutoFocus(false)
  qtyInp:SetFontObject(GameFontHighlightSmall)
  qtyInp:SetJustifyH("CENTER")
  qtyInp:SetNumeric(true)
  qtyInp:SetBackdrop(BACKDROP_MAIN)
  qtyInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  qtyInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  qtyInp:SetText(aState.autoQty and "Авто" or tostring(aState.qty))
  local function ApplyQtyInput(self)
    local v = tonumber(self:GetText())
    if v and v >= 1 then
      H.CancelBuy(true)
      aState.autoQty = false
      aState.qty = math.min(200, math.floor(v))
      H.SaveSettings()
      Alchemy.Refresh()
    else
      self:SetText(aState.autoQty and "Авто" or tostring(aState.qty))
    end
  end
  qtyInp:SetScript("OnEnterPressed", function(self) self:ClearFocus() ApplyQtyInput(self) end)
  qtyInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() self:SetText(aState.autoQty and "Авто" or tostring(aState.qty)) end)
  qtyInp:SetScript("OnEditFocusLost", ApplyQtyInput)
  aRefs.qtyInput = qtyInp

  local deductCb = CreateFrame("CheckButton", nil, topBar2, "UICheckButtonTemplate")
  deductCb:SetSize(20, 20)
  deductCb:SetPoint("LEFT", qtyInp, "RIGHT", 8, 0)
  deductCb:SetChecked(aState.deductBags)
  deductCb:SetScript("OnClick", function(self)
    aState.deductBags = self:GetChecked() and true or false
    H.SaveSettings()
    Alchemy.Refresh()
  end)
  aRefs.deductCb = deductCb
  local deductLbl = topBar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  deductLbl:SetPoint("LEFT", deductCb, "RIGHT", 1, 0)
  deductLbl:SetText("Из сумок")

  local roi20Cb = CreateFrame("CheckButton", nil, topBar2, "UICheckButtonTemplate")
  roi20Cb:SetSize(20, 20)
  roi20Cb:SetPoint("LEFT", deductLbl, "RIGHT", 6, 0)
  roi20Cb:SetChecked(aState.minRoi20)
  roi20Cb:SetScript("OnClick", function(self)
    aState.minRoi20 = self:GetChecked() and true or false
    H.SaveSettings()
    Alchemy.Refresh()
  end)
  aRefs.roi20Cb = roi20Cb
  local roi20Lbl = topBar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  roi20Lbl:SetPoint("LEFT", roi20Cb, "RIGHT", 1, 0)
  roi20Lbl:SetText("ROI>=20%")

  local min3gCb = CreateFrame("CheckButton", nil, topBar2, "UICheckButtonTemplate")
  min3gCb:SetSize(20, 20)
  min3gCb:SetPoint("LEFT", roi20Lbl, "RIGHT", 6, 0)
  min3gCb:SetChecked(aState.minProfit3g)
  min3gCb:SetScript("OnClick", function(self)
    aState.minProfit3g = self:GetChecked() and true or false
    H.SaveSettings()
    Alchemy.Refresh()
  end)
  aRefs.min3gCb = min3gCb
  local min3gLbl = topBar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  min3gLbl:SetPoint("LEFT", min3gCb, "RIGHT", 1, 0)
  min3gLbl:SetText(">=3g")

  local profitCb = CreateFrame("CheckButton", nil, topBar2, "UICheckButtonTemplate")
  profitCb:SetSize(20, 20)
  profitCb:SetPoint("LEFT", min3gLbl, "RIGHT", 6, 0)
  profitCb:SetChecked(aState.onlyProfit)
  profitCb:SetScript("OnClick", function(self)
    aState.onlyProfit = self:GetChecked() and true or false
    H.SaveSettings()
    Alchemy.Refresh()
  end)
  aRefs.profitCb = profitCb
  local profitLbl = topBar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  profitLbl:SetPoint("LEFT", profitCb, "RIGHT", 1, 0)
  profitLbl:SetText("Плюс")

  local bagsCb = CreateFrame("CheckButton", nil, topBar2, "UICheckButtonTemplate")
  bagsCb:SetSize(20, 20)
  bagsCb:SetPoint("LEFT", profitLbl, "RIGHT", 6, 0)
  bagsCb:SetChecked(aState.onlyWithBags)
  bagsCb:SetScript("OnClick", function(self)
    aState.onlyWithBags = self:GetChecked() and true or false
    H.SaveSettings()
    Alchemy.Refresh()
  end)
  aRefs.bagsCb = bagsCb
  local bagsLbl = topBar2:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bagsLbl:SetPoint("LEFT", bagsCb, "RIGHT", 1, 0)
  bagsLbl:SetText("В сумках")

  -- Кнопки плавающего Чек-листа крафта (справа в topBar2)
  local clBtn = H.CreateBtn(topBar2, 92, 20, "Чек-лист (0)", 0.12, 0.28, 0.42)
  clBtn:SetPoint("RIGHT", topBar2, "RIGHT", 0, 0)
  aRefs.checklistBtn = clBtn
  clBtn:SetScript("OnClick", function()
    if NS.CraftChecklist then NS.CraftChecklist.Toggle() end
  end)

  function Alchemy.UpdateChecklistBtn()
    if aRefs.checklistBtn and NS.CraftChecklist then
      local n = NS.CraftChecklist.GetPendingCount()
      aRefs.checklistBtn:SetText(string.format("Чек-лист (%d)", n))
      if n > 0 then
        aRefs.checklistBtn:SetBaseColor(0.08, 0.42, 0.52)
      else
        aRefs.checklistBtn:SetBaseColor(0.12, 0.22, 0.34)
      end
    end
  end

  local addPlanBtn = H.CreateBtn(topBar2, 82, 20, "+ В план", 0.10, 0.40, 0.24)
  addPlanBtn:SetPoint("RIGHT", clBtn, "LEFT", -4, 0)
  addPlanBtn:SetScript("OnClick", function()
    if not NS.CraftChecklist then return end
    local function PushEval(ev)
      if not ev or not ev.recipe then return end
      local vials = {}
      local herbs = {}
      for _, rg in ipairs(ev.reagents or {}) do
        if rg.isVendor and (rg.needQty or 0) > 0 then
          vials[rg.id] = (vials[rg.id] or 0) + rg.needQty
        elseif (not rg.isVendor) and (rg.buyQty or rg.needQty or 0) > 0 then
          local qBuy = aState.deductBags and (rg.buyQty or 0) or (rg.needQty or 0)
          if qBuy > 0 then
            herbs[rg.id] = {
              qty = qBuy,
              name = rg.name or ("#" .. tostring(rg.id)),
            }
          end
        end
      end
      local outTotal = (ev.targetQty or 1) * math.max(1, ev.recipe.outQty or 1)
      NS.CraftChecklist.AddRecipe(ev.recipe.recipeID, ev.outName or ev.recipe.name, outTotal, vials, herbs)
    end
    if aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId] then
      PushEval(aState.evalByRecipe[aState.selectedRecipeId])
      H.SetMsg("Добавлено в плавающий чек-лист крафта!", 0.35, 0.95, 0.65)
    else
      local added = 0
      for _, ev in ipairs(aState.visibleRecipes or {}) do
        if ev.displayProfit and ev.displayProfit > 0 and not (ev.cdRem and ev.cdRem > 0) then
          PushEval(ev)
          added = added + 1
        end
      end
      if added > 0 then
        H.SetMsg(string.format("Добавлено в чек-лист: %d рецептов!", added), 0.35, 0.95, 0.65)
      else
        NS.CraftChecklist.Show()
        H.SetMsg("Сначала нажми «Скан цен АН» или выбери рецепт в таблице.", 1.0, 0.78, 0.35)
      end
    end
  end)

  -- ===== СВОДНАЯ ПЛАШКА =====
  local sumBg = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  sumBg:SetPoint("TOPLEFT", 8, -66)
  sumBg:SetPoint("TOPRIGHT", -8, -66)
  sumBg:SetHeight(24)
  sumBg:SetBackdrop(BACKDROP_MAIN)
  sumBg:SetBackdropColor(0.06, 0.10, 0.13, 0.95)
  sumBg:SetBackdropBorderColor(0.14, 0.36, 0.30, 1.0)

  aRefs.summaryText = sumBg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  aRefs.summaryText:SetPoint("LEFT", 10, 0)
  aRefs.summaryText:SetPoint("RIGHT", -10, 0)
  aRefs.summaryText:SetJustifyH("LEFT")
  aRefs.summaryText:SetWordWrap(false)
  if aRefs.summaryText.SetMaxLines then aRefs.summaryText:SetMaxLines(1) end

  -- ===== ПРАВАЯ ПАНЕЛЬ (КОМПАКТНАЯ 356px!): КРАФТ + ВЫСТАВЛЕНИЕ + ВЫКУП =====
  local rightPane = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  rightPane:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -8, -96)
  rightPane:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -8, 8)
  rightPane:SetWidth(356)
  rightPane:SetBackdrop(BACKDROP_MAIN)
  rightPane:SetBackdropColor(0.05, 0.07, 0.11, 0.96)
  rightPane:SetBackdropBorderColor(0.14, 0.34, 0.28, 1.0)
  aRefs.rightPane = rightPane

  -- ===== ЛЕВАЯ ПАНЕЛЬ (АДАПТИВНО ТЯНЕТСЯ НА ВСЮ ОСТАВШУЮСЯ ШИРИНУ!) =====
  local listPanel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  listPanel:SetPoint("TOPLEFT", parent, "TOPLEFT", 8, -96)
  listPanel:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 8, 8)
  listPanel:SetPoint("RIGHT", rightPane, "LEFT", -8, 0)
  listPanel:SetBackdrop(BACKDROP_MAIN)
  listPanel:SetBackdropColor(0.04, 0.06, 0.09, 0.95)
  listPanel:SetBackdropBorderColor(0.16, 0.26, 0.30, 1.0)
  aRefs.listPanel = listPanel

  local hdrBar = CreateFrame("Frame", nil, listPanel)
  hdrBar:SetPoint("TOPLEFT", 4, -2)
  hdrBar:SetPoint("TOPRIGHT", -24, -2)
  hdrBar:SetHeight(20)
  aRefs.hdrBar = hdrBar

  local colDefs = {
    { k = "name",   t = "Рецепт / Реагент", a = "LEFT",  defDesc = false },
    { k = "bags",   t = "Сумка",            a = "RIGHT", defDesc = true },
    { k = "cost",   t = "Реги / Шт",        a = "RIGHT", defDesc = false },
    { k = "sell",   t = "Продажа",          a = "RIGHT", defDesc = true },
    { k = "profit", t = "Профит / АН",      a = "RIGHT", defDesc = true },
    { k = "demand", t = "Спрос",            a = "RIGHT", defDesc = true },
    { k = "roi",    t = "% / Выкуп",        a = "RIGHT", defDesc = true },
  }
  for _, cd in ipairs(colDefs) do
    local hb = CreateFrame("Button", nil, hdrBar)
    hb:SetHeight(20)
    local fs = hb:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetAllPoints()
    fs:SetJustifyH(cd.a)
    fs:SetText(cd.t)
    hb.fs = fs
    hb._baseTitle = cd.t
    local ck, defD = cd.k, cd.defDesc
    hb:SetScript("OnClick", function()
      if aState.sortMode == ck then
        aState.sortDesc = not aState.sortDesc
      else
        aState.sortMode = ck
        aState.sortDesc = defD
      end
      H.SaveSettings()
      Alchemy.Refresh()
    end)
    hb:SetScript("OnEnter", function(self) self.fs:SetTextColor(0.2, 0.95, 1.0) end)
    hb:SetScript("OnLeave", function() H.UpdateTopControlsVisual() end)
    aState.hdrBtns[ck] = hb
  end

  local listScroll = CreateFrame("ScrollFrame", nil, listPanel, "UIPanelScrollFrameTemplate")
  listScroll:SetPoint("TOPLEFT", 4, -24)
  listScroll:SetPoint("BOTTOMRIGHT", -24, 4)
  local listChild = CreateFrame("Frame", nil, listScroll)
  listChild:SetWidth(600)
  listChild:SetHeight(1)
  listScroll:SetScrollChild(listChild)
  aRefs.listChild = listChild

  listPanel:SetScript("OnSizeChanged", function()
    if aRefs.root and aRefs.root:IsShown() then
      Alchemy.Refresh()
    end
  end)

  local emptyBanner = listPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  emptyBanner:SetPoint("CENTER", listPanel, "CENTER", -8, 0)
  emptyBanner:SetWidth(420)
  emptyBanner:SetJustifyH("CENTER")
  emptyBanner:SetTextColor(0.55, 0.78, 0.92)
  emptyBanner:Hide()
  aRefs.emptyBanner = emptyBanner

  -- ===== ШАПКА ПРАВОЙ ПАНЕЛИ =====
  aRefs.selIcon = rightPane:CreateTexture(nil, "ARTWORK")
  aRefs.selIcon:SetSize(24, 24)
  aRefs.selIcon:SetPoint("TOPLEFT", 8, -8)
  aRefs.selIcon:SetTexture(134400)

  local scanOneBtn = H.CreateBtn(rightPane, 48, 20, "Обн.", 0.12, 0.28, 0.38)
  scanOneBtn:SetPoint("TOPRIGHT", -8, -8)
  aRefs.scanOneBtn = scanOneBtn
  scanOneBtn:SetScript("OnClick", function()
    if aState.selectedRecipeId then
      H.ScanSingleRecipe(aState.selectedRecipeId)
    end
  end)

  local goToBuyBtn = H.CreateBtn(rightPane, 50, 20, "АН ->", 0.06, 0.44, 0.48)
  goToBuyBtn:SetPoint("RIGHT", scanOneBtn, "LEFT", -4, 0)
  aRefs.goToBuyBtn = goToBuyBtn
  goToBuyBtn:SetScript("OnClick", function()
    local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
    if ev and aState.host and aState.host.openInBuyTab then
      aState.host.openInBuyTab(ev.recipe.outId)
    end
  end)

  aRefs.selTitle = rightPane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  aRefs.selTitle:SetPoint("TOPLEFT", aRefs.selIcon, "TOPRIGHT", 6, 2)
  aRefs.selTitle:SetPoint("RIGHT", goToBuyBtn, "LEFT", -4, 0)
  aRefs.selTitle:SetJustifyH("LEFT")
  aRefs.selTitle:SetWordWrap(false)
  if aRefs.selTitle.SetMaxLines then aRefs.selTitle:SetMaxLines(1) end

  aRefs.selSub = rightPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  aRefs.selSub:SetPoint("TOPLEFT", aRefs.selIcon, "TOPRIGHT", 6, -13)
  aRefs.selSub:SetPoint("RIGHT", rightPane, "RIGHT", -8, 0)
  aRefs.selSub:SetJustifyH("LEFT")
  aRefs.selSub:SetWordWrap(false)

  -- ----- БЛОК 1: ЭКОНОМИКА И КРАФТ -----
  local econBox = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  econBox:SetPoint("TOPLEFT", 8, -38)
  econBox:SetPoint("TOPRIGHT", -8, -38)
  econBox:SetHeight(140)
  econBox:SetBackdrop(BACKDROP_MAIN)
  econBox:SetBackdropColor(0.06, 0.09, 0.14, 0.94)
  econBox:SetBackdropBorderColor(0.20, 0.36, 0.42, 0.95)

  local eHdr = econBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  eHdr:SetPoint("TOPLEFT", 8, -5)
  eHdr:SetText("|cff00e5ffПРОФИТ И КРАФТ (-5% АН):|r")

  aRefs.econText = econBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  aRefs.econText:SetPoint("TOPLEFT", 8, -21)
  aRefs.econText:SetPoint("TOPRIGHT", -8, -21)
  aRefs.econText:SetJustifyH("LEFT")
  aRefs.econText:SetJustifyV("TOP")

  aRefs.outBookText = econBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  aRefs.outBookText:SetPoint("TOPLEFT", 8, -60)
  aRefs.outBookText:SetPoint("TOPRIGHT", -8, -60)
  aRefs.outBookText:SetJustifyH("LEFT")
  aRefs.outBookText:SetJustifyV("TOP")

  local crLbl = econBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  crLbl:SetPoint("BOTTOMLEFT", 8, 9)
  crLbl:SetText("Крафт:")

  local crInp = CreateFrame("EditBox", nil, econBox, "BackdropTemplate")
  crInp:SetPoint("LEFT", crLbl, "RIGHT", 4, 0)
  crInp:SetSize(40, 22)
  crInp:SetAutoFocus(false)
  crInp:SetFontObject(GameFontHighlightSmall)
  crInp:SetJustifyH("CENTER")
  crInp:SetNumeric(true)
  crInp:SetBackdrop(BACKDROP_MAIN)
  crInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  crInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  crInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  crInp:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  crInp:SetScript("OnEditFocusGained", function()
    -- Тихо прогреваем Алхимию заранее, пока пользователь вводит число крафтов!
    if not (InCombatLockdown and InCombatLockdown()) and not H.IsAlchemyOpen() and C_TradeSkillUI and C_TradeSkillUI.OpenTradeSkill then
      pcall(C_TradeSkillUI.OpenTradeSkill, 171)
    end
  end)
  crInp:SetScript("OnTextChanged", function(self, userInput)
    if userInput then aState.craftQtyUserEdited = true end
    local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
    if ev and ev.canCraftFromBags > 0 and ev.cdRem == 0 and aRefs.craftBtn then
      local v = math.floor(tonumber(self:GetText()) or 1)
      local cnt = ev.recipe.hasCD and 1 or math.max(1, math.min(v, ev.canCraftFromBags))
      aRefs.craftBtn:SetText(string.format("Скрафтить (%d)", cnt))
    end
  end)
  aRefs.craftQtyInput = crInp

  local craftBtn = H.CreateBtn(econBox, 148, 22, "Скрафтить (1)", 0.12, 0.46, 0.28)
  craftBtn:SetPoint("LEFT", crInp, "RIGHT", 6, 0)
  aRefs.craftBtn = craftBtn
  -- КЛЮЧЕВОЙ ФИКС: прогреваем окно Алхимии при наведении курсора (за ~0.2-0.4с ДО клика),
  -- чтобы к моменту нажатия C_TradeSkillUI уже был полностью готов и с 1-го клика крафтил ВСЮ пачку, а не 1 шт!
  craftBtn:HookScript("OnEnter", function(self)
    if self:IsEnabled() and not (InCombatLockdown and InCombatLockdown()) then
      if not H.IsAlchemyOpen() and C_TradeSkillUI and C_TradeSkillUI.OpenTradeSkill then
        pcall(C_TradeSkillUI.OpenTradeSkill, 171)
      end
    end
  end)
  craftBtn:SetScript("OnClick", function()
    local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
    if not ev or not ev.recipe.recipeID then return end
    if not C_TradeSkillUI or not C_TradeSkillUI.CraftRecipe then
      H.SetMsg("Крафт недоступен в этом клиенте.", 1.0, 0.45, 0.45)
      return
    end
    crInp:ClearFocus()
    local maxAvail = math.max(1, ev.canCraftFromBags or 1)
    local reqCnt = math.floor(tonumber(crInp:GetText()) or maxAvail)
    local cnt = ev.recipe.hasCD and 1 or math.max(1, math.min(reqCnt, maxAvail))

    -- Если Алхимия ещё не успела прогрузиться (молниеносный клик) -> открываем её, чтобы НЕ сбрасывать очередь на 1 шт!
    if not H.IsAlchemyOpen() then
      if C_TradeSkillUI.OpenTradeSkill then
        pcall(C_TradeSkillUI.OpenTradeSkill, 171)
      end
      if cnt > 1 then
        H.SetMsg(string.format("Подгрузил Алхимию - кликни ещё раз, скрафчу все %d шт подряд!", cnt), 1.0, 0.85, 0.25)
        return
      end
    end

    local ok = pcall(C_TradeSkillUI.CraftRecipe, ev.recipe.recipeID, cnt)
    if ok then
      H.SetMsg(string.format("Крафчу: %s x%d!", ev.outName, cnt), 0.25, 0.95, 0.55)
    else
      H.SetMsg("Не удалось запустить крафт (проверь сумки/КД).", 1.0, 0.45, 0.45)
    end
  end)

  -- ----- БЛОК 2: ВЫСТАВИТЬ ГОТОВЫЙ КРАФТ НА АУКЦИОН (С ПАРАМЕТРАМИ!) -----
  local sellBox = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  sellBox:SetPoint("TOPLEFT", econBox, "BOTTOMLEFT", 0, -6)
  sellBox:SetPoint("TOPRIGHT", econBox, "BOTTOMRIGHT", 0, -6)
  sellBox:SetHeight(114)
  sellBox:SetBackdrop(BACKDROP_MAIN)
  sellBox:SetBackdropColor(0.05, 0.08, 0.14, 0.95)
  sellBox:SetBackdropBorderColor(0.16, 0.36, 0.56, 0.95)

  local sellHdr = sellBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  sellHdr:SetPoint("TOPLEFT", 8, -6)
  sellHdr:SetText("|cff38bdf8ВЫСТАВИТЬ НА АН:|r")
  aRefs.sellHdr = sellHdr

  -- Пресеты цены: Мин / +5% / Стена
  local wallPBtn = H.CreateBtn(sellBox, 46, 18, "Стена", 0.12, 0.26, 0.40)
  wallPBtn:SetPoint("TOPRIGHT", -6, -4)
  wallPBtn:SetScript("OnClick", function()
    local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
    if ev and ev.wallUnit and ev.wallUnit > 0 then
      aState.sellPriceUserEdited = true
      H.SetSellPriceCopper(ev.wallUnit)
      H.UpdateSellSummary()
    end
  end)

  local plus5Btn = H.CreateBtn(sellBox, 38, 18, "+5%", 0.12, 0.30, 0.34)
  plus5Btn:SetPoint("RIGHT", wallPBtn, "LEFT", -3, 0)
  plus5Btn:SetScript("OnClick", function()
    local cur = H.ParseSellSilverCopper()
    if not cur then
      local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
      cur = ev and ev.sellUnit
    end
    if cur and cur > 0 then
      aState.sellPriceUserEdited = true
      H.SetSellPriceCopper(math.floor(cur * 1.05 + 0.5))
      H.UpdateSellSummary()
    end
  end)

  local minPBtn = H.CreateBtn(sellBox, 38, 18, "Мин", 0.12, 0.26, 0.40)
  minPBtn:SetPoint("RIGHT", plus5Btn, "LEFT", -3, 0)
  minPBtn:SetScript("OnClick", function()
    local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
    if ev and ev.sellUnit and ev.sellUnit > 0 then
      aState.sellPriceUserEdited = false
      H.SetSellPriceCopper(ev.sellUnit)
      H.UpdateSellSummary()
    end
  end)

  -- Строка параметров: Цена (сер.) + Шт
  local spLbl = sellBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  spLbl:SetPoint("TOPLEFT", 8, -30)
  spLbl:SetText("Цена (с.):")

  local spInp = CreateFrame("EditBox", nil, sellBox, "BackdropTemplate")
  spInp:SetPoint("LEFT", spLbl, "RIGHT", 4, 0)
  spInp:SetSize(78, 22)
  spInp:SetAutoFocus(false)
  spInp:SetFontObject(GameFontHighlightSmall)
  spInp:SetJustifyH("CENTER")
  spInp:SetBackdrop(BACKDROP_MAIN)
  spInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  spInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  spInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  spInp:SetScript("OnEnterPressed", function(self) self:ClearFocus() H.UpdateSellSummary() end)
  spInp:SetScript("OnTextChanged", function(_, userInput)
    if userInput then aState.sellPriceUserEdited = true end
    H.UpdateSellSummary()
  end)
  aRefs.sellPriceInput = spInp

  local sqLbl = sellBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sqLbl:SetPoint("LEFT", spInp, "RIGHT", 10, 0)
  sqLbl:SetText("Шт:")

  local sqInp = CreateFrame("EditBox", nil, sellBox, "BackdropTemplate")
  sqInp:SetPoint("LEFT", sqLbl, "RIGHT", 4, 0)
  sqInp:SetSize(44, 22)
  sqInp:SetAutoFocus(false)
  sqInp:SetFontObject(GameFontHighlightSmall)
  sqInp:SetJustifyH("CENTER")
  sqInp:SetNumeric(true)
  sqInp:SetBackdrop(BACKDROP_MAIN)
  sqInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  sqInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  sqInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  sqInp:SetScript("OnEnterPressed", function(self) self:ClearFocus() H.UpdateSellSummary() end)
  sqInp:SetScript("OnTextChanged", function(_, userInput)
    if userInput then aState.sellQtyUserEdited = true end
    H.UpdateSellSummary()
  end)
  aRefs.sellQtyInput = sqInp

  local allQBtn = H.CreateBtn(sellBox, 38, 22, "Все", 0.14, 0.22, 0.32)
  allQBtn:SetPoint("LEFT", sqInp, "RIGHT", 4, 0)
  allQBtn:SetScript("OnClick", function()
    local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
    if ev and ev.inBagOutput > 0 then
      aState.sellQtyUserEdited = false
      sqInp:SetText(tostring(ev.inBagOutput))
      H.UpdateSellSummary()
    end
  end)

  -- Строка срока (2ч / 8ч / 24ч) + кнопка «Выставить»
  local dx = 8
  for _, dd in ipairs({ { v = 1, t = "2ч" }, { v = 2, t = "8ч" }, { v = 3, t = "24ч" } }) do
    local db = H.CreateBtn(sellBox, 34, 22, dd.t, 0.10, 0.14, 0.20)
    db:SetPoint("TOPLEFT", sellBox, "TOPLEFT", dx, -58)
    dx = dx + 37
    local dVal = dd.v
    db:SetScript("OnClick", function()
      aState.sellDuration = dVal
      H.SaveSettings()
      H.UpdateSellSummary()
    end)
    aState.durBtns[dVal] = db
  end

  local sellPostBtn = H.CreateBtn(sellBox, 160, 22, "Выставить", 0.08, 0.40, 0.64)
  sellPostBtn:SetPoint("TOPRIGHT", sellBox, "TOPRIGHT", -8, -58)
  aRefs.sellPostBtn = sellPostBtn
  sellPostBtn:SetScript("OnClick", function() H.DoPostCrafted() end)

  aRefs.sellInfoLine = sellBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  aRefs.sellInfoLine:SetPoint("BOTTOMLEFT", 8, 7)
  aRefs.sellInfoLine:SetPoint("BOTTOMRIGHT", -8, 7)
  aRefs.sellInfoLine:SetJustifyH("LEFT")
  aRefs.sellInfoLine:SetWordWrap(false)
  if aRefs.sellInfoLine.SetMaxLines then aRefs.sellInfoLine:SetMaxLines(1) end

  -- ----- БЛОК 3: ВЫКУП ВЫБРАННОГО РЕАГЕНТА -----
  local reagBox = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  reagBox:SetPoint("TOPLEFT", sellBox, "BOTTOMLEFT", 0, -6)
  reagBox:SetPoint("TOPRIGHT", sellBox, "BOTTOMRIGHT", 0, -6)
  reagBox:SetHeight(148)
  reagBox:SetBackdrop(BACKDROP_MAIN)
  reagBox:SetBackdropColor(0.05, 0.11, 0.10, 0.94)
  reagBox:SetBackdropBorderColor(0.16, 0.44, 0.34, 0.95)

  local rHdr = reagBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  rHdr:SetPoint("TOPLEFT", 8, -5)
  rHdr:SetPoint("RIGHT", reagBox, "RIGHT", -58, 0)
  rHdr:SetJustifyH("LEFT")
  rHdr:SetWordWrap(false)
  rHdr:SetText("|cff34d399ВЫКУП РЕАГЕНТА:|r")
  aRefs.rHdr = rHdr

  local goToReagBtn = H.CreateBtn(reagBox, 48, 18, "АН ->", 0.06, 0.36, 0.38)
  goToReagBtn:SetPoint("TOPRIGHT", -6, -4)
  aRefs.goToReagBtn = goToReagBtn
  goToReagBtn:SetScript("OnClick", function()
    if aState.selectedReagentId and not VENDOR_ITEMS[aState.selectedReagentId] and aState.host and aState.host.openInBuyTab then
      aState.host.openInBuyTab(aState.selectedReagentId)
    end
  end)

  aRefs.selReagIcon = reagBox:CreateTexture(nil, "ARTWORK")
  aRefs.selReagIcon:SetSize(18, 18)
  aRefs.selReagIcon:SetPoint("TOPLEFT", 8, -22)
  aRefs.selReagIcon:SetTexture(134400)

  aRefs.selReagTitle = reagBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  aRefs.selReagTitle:SetPoint("LEFT", aRefs.selReagIcon, "RIGHT", 5, 0)
  aRefs.selReagTitle:SetPoint("RIGHT", reagBox, "RIGHT", -8, 0)
  aRefs.selReagTitle:SetJustifyH("LEFT")
  aRefs.selReagTitle:SetWordWrap(false)
  if aRefs.selReagTitle.SetMaxLines then aRefs.selReagTitle:SetMaxLines(1) end

  aRefs.reagInfoText = reagBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  aRefs.reagInfoText:SetPoint("TOPLEFT", 8, -42)
  aRefs.reagInfoText:SetPoint("TOPRIGHT", -8, -42)
  aRefs.reagInfoText:SetJustifyH("LEFT")

  aRefs.reagBookText = reagBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  aRefs.reagBookText:SetPoint("TOPLEFT", 8, -70)
  aRefs.reagBookText:SetPoint("TOPRIGHT", -8, -70)
  aRefs.reagBookText:SetJustifyH("LEFT")
  aRefs.reagBookText:SetJustifyV("TOP")

  local rQLbl = reagBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  rQLbl:SetPoint("BOTTOMLEFT", 8, 9)
  rQLbl:SetText("Шт:")

  local rQInp = CreateFrame("EditBox", nil, reagBox, "BackdropTemplate")
  rQInp:SetPoint("LEFT", rQLbl, "RIGHT", 4, 0)
  rQInp:SetSize(44, 22)
  rQInp:SetAutoFocus(false)
  rQInp:SetFontObject(GameFontHighlightSmall)
  rQInp:SetJustifyH("CENTER")
  rQInp:SetNumeric(true)
  rQInp:SetBackdrop(BACKDROP_MAIN)
  rQInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  rQInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  rQInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  aRefs.reagQtyInput = rQInp

  local reagBuyBtn = H.CreateBtn(reagBox, 152, 22, "Выкупить реагент", 0.08, 0.48, 0.32)
  reagBuyBtn:SetPoint("LEFT", rQInp, "RIGHT", 6, 0)
  aRefs.reagBuyBtn = reagBuyBtn
  reagBuyBtn:SetScript("OnClick", function()
    local ev = aState.selectedRecipeId and aState.evalByRecipe[aState.selectedRecipeId]
    if not ev then return end
    local selRg = H.PickBestReagentForRecipe(ev)
    local selRem = selRg and H.GetReagentRemainingNeed(selRg) or 0
    if (not selRg) or selRg.isVendor or selRem <= 0 then
      local remList = H.GetRemainingReagentsInfo(ev)
      if remList[1] then
        selRg = remList[1].rg
        aState.selectedReagentId = selRg.id
        rQInp:SetText(tostring(remList[1].rem))
        H.StartBuyReagent(selRg.id, remList[1].rem, selRg.name, ev.recipe.recipeID)
        return
      end
      H.SetMsg("Все реагенты с АН для этой партии уже куплены!", 0.25, 0.95, 0.55)
      return
    end
    local rName = H.GetItemNameSafe(selRg.id, selRg.name)
    H.StartBuyReagent(selRg.id, rQInp:GetText(), rName, ev.recipe.recipeID)
  end)

  local reagConfirmBtn = H.CreateBtn(reagBox, 134, 22, "ПОДТВЕРДИТЬ", 0.10, 0.62, 0.26)
  reagConfirmBtn:SetPoint("LEFT", rQInp, "RIGHT", 6, 0)
  reagConfirmBtn:Hide()
  aRefs.reagConfirmBtn = reagConfirmBtn
  reagConfirmBtn:SetScript("OnClick", function() H.ConfirmBuyReagent() end)

  local reagCancelBtn = H.CreateBtn(reagBox, 48, 22, "Отмена", 0.48, 0.16, 0.16)
  reagCancelBtn:SetPoint("LEFT", reagConfirmBtn, "RIGHT", 4, 0)
  reagCancelBtn:Hide()
  aRefs.reagCancelBtn = reagCancelBtn
  reagCancelBtn:SetScript("OnClick", function() H.CancelBuy(false) end)

  -- Нижний статус
  aRefs.buyMsg = rightPane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  aRefs.buyMsg:SetPoint("BOTTOMLEFT", 8, 6)
  aRefs.buyMsg:SetPoint("BOTTOMRIGHT", -8, 6)
  aRefs.buyMsg:SetJustifyH("LEFT")
  aRefs.buyMsg:SetWordWrap(true)
  aRefs.buyMsg:SetText("Выбери рецепт слева -> выкупай реги -> крафти -> выставляй!")

  Alchemy.Refresh()
end

-- ==================== СОБЫТИЯ ПОКУПКИ И ВЫСТАВЛЕНИЯ (ИЗ UI.lua) ====================

function Alchemy.IsBuyPending()
  return aState.pendingBuy ~= nil
end

function Alchemy.OnPriceUpdated(unitPrice, totalPrice)
  local pb = aState.pendingBuy
  if not pb then return false end
  pb.unit = unitPrice
  pb.total = totalPrice
  local lbl = "КУПИТЬ (" .. NS.FormatMoneyPlain(totalPrice or 0) .. ")"
  if aRefs.reagBuyBtn then aRefs.reagBuyBtn:Hide() end
  if aRefs.reagConfirmBtn then
    aRefs.reagConfirmBtn:SetText(lbl)
    aRefs.reagConfirmBtn:Show()
  end
  if aRefs.reagCancelBtn then aRefs.reagCancelBtn:Show() end
  H.SetMsg(string.format("Подтверждено: %d шт (%s) за %s - жми КУПИТЬ!", pb.qty, pb.name or "", NS.FormatMoneyPlain(totalPrice or 0)), 0.25, 0.95, 0.55)
  Alchemy.Refresh()
  return true
end

function Alchemy.OnPurchaseSucceeded()
  local pb = aState.pendingBuy
  if not pb then return false end
  local q, nm, rid, iid = pb.qty or 0, pb.name or "", pb.recipeID, pb.itemID
  if iid and q > 0 then
    local prev = aState.sessionBought[iid]
    local curBags = H.GetItemCountSafe(iid)
    if prev then
      H.GetSessionPendingQty(iid)
      prev = aState.sessionBought[iid]
    end
    if prev then
      prev.qty = (prev.qty or 0) + q
    else
      aState.sessionBought[iid] = { qty = q, baseBags = curBags }
    end
  end
  aState.pendingBuy = nil
  H.CancelBuy(true)
  local nextMsg = string.format("Куплено %d шт (%s)! Забери с почты и крафти!", q, nm)
  if rid and aState.evalByRecipe[rid] then
    aState.selectedReagentId = nil
    local remList, _, _, missingVendor = H.GetRemainingReagentsInfo(aState.evalByRecipe[rid])
    if remList[1] then
      nextMsg = string.format("Куплено %d (%s)! След.: %s x%d -> жми «Купить след.»!", q, nm, remList[1].rg.name, remList[1].rem)
    elseif missingVendor then
      nextMsg = string.format("Куплено %d (%s)! Все травы готовы — докупи %dx %s у вендора и крафти!", q, nm, missingVendor.qty, missingVendor.rg.name)
    else
      nextMsg = string.format("Куплено %d (%s)! ВСЕ реагенты на партию x%d куплены — забери почту и крафти!", q, nm, aState.qty or 1)
    end
  end
  H.SetMsg(nextMsg, 0.25, 0.95, 0.55)
  C_Timer.After(0.35, Alchemy.Refresh)
  return true
end

function Alchemy.OnPurchaseFailed(msg)
  if not aState.pendingBuy then return false end
  H.CancelBuy(true)
  H.SetMsg(msg or "Покупка не прошла.", 1.0, 0.42, 0.42)
  Alchemy.Refresh()
  return true
end

function Alchemy.OnPostSucceeded(pi)
  if pi then
    H.SetMsg(string.format("Выставлено: %s x%d по %s!", pi.name or "Лот", pi.qty or 1, NS.FormatMoneyPlain(pi.unitCopper or 0)), 0.25, 0.95, 0.55)
  else
    H.SetMsg("Лот успешно выставлен на аукцион!", 0.25, 0.95, 0.55)
  end
  C_Timer.After(0.35, Alchemy.Refresh)
end

function Alchemy.OnPostFailed(msg)
  H.SetMsg("Ошибка выставления: " .. tostring(msg or ""), 1.0, 0.42, 0.42)
end

function Alchemy.CancelPending()
  H.CancelBuy(true)
end


-- ==================== ПЛАВАЮЩИЙ ЧЕК-ЛИСТ КРАФТА (работает сразу после /reload!) ====================
do
  local CL = {}
  NS.CraftChecklist = CL

  local VENDOR_ORDER = { 3371, 3372, 8925, 18256 }
  local VENDOR_META = {
    [3371]  = { name = "Пустая колба",        priceText = "4c" },
    [3372]  = { name = "Освинцованная колба", priceText = "36c" },
    [8925]  = { name = "Хрустальная колба",   priceText = "4s 50c" },
    [18256] = { name = "Зачарованная колба",  priceText = "50s" },
  }

  local clFrame = nil
  local contentFrame = nil
  local scrollFrame = nil
  local scrollChild = nil
  local collapseBtn = nil
  local titleText = nil
  local footerFrame = nil
  local rowPool = {}
  local activeRows = {}
  local isCollapsed = false

  local function EnsureDB()
    GapScannerDB = GapScannerDB or {}
    GapScannerDB.craftChecklist = GapScannerDB.craftChecklist or {
      items = {},
      vialsDone = {},
      herbsDone = {},
      collapsed = false,
    }
    local d = GapScannerDB.craftChecklist
    d.items = d.items or {}
    d.vialsDone = d.vialsDone or {}
    d.herbsDone = d.herbsDone or {}
    -- Одноразовая предзагрузка сегодняшнего списка крафта (28.12), если список пуст
    if (not d.seededMorning28) and #d.items == 0 then
      d.seededMorning28 = true
      d.items = {
        { recipeID = 11472, name = "Сильный эликсир стойкости", qty = 60, done = false, vials = { [8925] = 60 }, herbs = { [8838] = { name = "Солнечник", qty = 180 } } },
        { recipeID = 249274, name = "Изумрудная краска", qty = 60, done = false, vials = { [8925] = 60 }, herbs = { [249274] = { name = "Змеелоза", qty = 120 } } },
        { recipeID = 250376, name = "Малый эликсир крови волшебника", qty = 60, done = false, vials = { [3371] = 60 }, herbs = { [3356] = { name = "Королевская кровь", qty = 180 } } },
        { recipeID = 3450, name = "Малый эликсир стойкости", qty = 60, done = false, vials = { [3372] = 60 }, herbs = { [3355] = { name = "Дикий сталецвет", qty = 60 }, [3821] = { name = "Златошип", qty = 60 } } },
        { recipeID = 7836, name = "Масло черноротика", qty = 60, done = false, vials = { [3371] = 60 }, herbs = { [6358] = { name = "Масляный черноротик", qty = 120 } } },
        { recipeID = 7257, name = "Зелье защиты от темной магии", qty = 20, done = false, vials = { [3372] = 20 }, herbs = { [3369] = { name = "Могильный мох", qty = 20 }, [3356] = { name = "Королевская кровь", qty = 20 } } },
        { recipeID = 1263005, name = "Бродильный аппарат", qty = 20, done = false, vials = { [3372] = 20 }, herbs = { [3356] = { name = "Королевская кровь", qty = 20 }, [2452] = { name = "Скорополох", qty = 20 } } },
      }
    end
    return d
  end

  local function CreateMiniBtn(parent, w, h, text, r, g, b)
    local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
    btn:SetSize(w, h)
    btn:SetBackdrop(BACKDROP_MAIN)
    btn:SetBackdropColor(r, g, b, 0.95)
    btn:SetBackdropBorderColor(0.28, 0.40, 0.54, 1.0)
    local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("CENTER", 0, 0)
    fs:SetText(text)
    btn.label = fs
    btn:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(0.0, 0.85, 1.0, 1.0) end)
    btn:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0.28, 0.40, 0.54, 1.0) end)
    return btn
  end

  local function AcquireRow()
    local r = table.remove(rowPool)
    if not r then
      r = CreateFrame("Frame", nil, scrollChild)
      r:SetHeight(22)
      r.cb = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
      r.cb:SetSize(20, 20)
      r.cb:SetPoint("LEFT", 0, 0)

      r.delBtn = CreateFrame("Button", nil, r)
      r.delBtn:SetSize(16, 16)
      r.delBtn:SetPoint("RIGHT", -2, 0)
      r.delBtn.fs = r.delBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      r.delBtn.fs:SetPoint("CENTER", 0, 0)
      r.delBtn.fs:SetText("|cffff6666x|r")

      r.craftBtn = CreateMiniBtn(r, 52, 18, "Варить", 0.08, 0.42, 0.24)
      r.craftBtn:SetPoint("RIGHT", r.delBtn, "LEFT", -3, 0)
      r.craftBtn:Hide()

      r.txt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      r.txt:SetPoint("LEFT", r.cb, "RIGHT", 2, 0)
      r.txt:SetPoint("RIGHT", r.delBtn, "LEFT", -4, 0)
      r.txt:SetJustifyH("LEFT")
      r.txt:SetWordWrap(false)

      r.hdr = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      r.hdr:SetPoint("LEFT", 4, 0)
      r.hdr:SetPoint("RIGHT", -4, 0)
      r.hdr:SetJustifyH("LEFT")
    end
    r:SetParent(scrollChild)
    r:Show()
    table.insert(activeRows, r)
    return r
  end

  local function ReleaseAllRows()
    for _, r in ipairs(activeRows) do
      r:Hide()
      r.cb:SetScript("OnClick", nil)
      r.delBtn:SetScript("OnClick", nil)
      if r.craftBtn then
        r.craftBtn:Hide()
        r.craftBtn:SetScript("OnClick", nil)
      end
      r.txt:ClearAllPoints()
      r.txt:SetPoint("LEFT", r.cb, "RIGHT", 2, 0)
      r.txt:SetPoint("RIGHT", r.delBtn, "LEFT", -4, 0)
      table.insert(rowPool, r)
    end
    wipe(activeRows)
  end

  local function EnsureFrame()
    if clFrame then return clFrame end
    local db = EnsureDB()
    isCollapsed = db.collapsed and true or false

    clFrame = CreateFrame("Frame", "GapScannerCraftChecklistFrame", UIParent, "BackdropTemplate")
    local initW = (db.size and db.size.w) or 320
    local initH = (db.size and db.size.h) or 380
    clFrame:SetSize(initW, initH)
    clFrame:SetFrameStrata("DIALOG")
    clFrame:SetFrameLevel(40)
    clFrame:SetMovable(true)
    clFrame:SetResizable(true)
    if clFrame.SetResizeBounds then
      clFrame:SetResizeBounds(240, 140, 560, 720)
    elseif clFrame.SetMinResize then
      clFrame:SetMinResize(240, 140)
      clFrame:SetMaxResize(560, 720)
    end
    clFrame:EnableMouse(true)
    clFrame:SetClampedToScreen(true)
    clFrame:SetBackdrop(BACKDROP_MAIN)
    clFrame:SetBackdropColor(0.04, 0.06, 0.10, 0.96)
    clFrame:SetBackdropBorderColor(0.18, 0.56, 0.72, 1.0)

    if db.pos and db.pos.p then
      clFrame:SetPoint(db.pos.p, UIParent, db.pos.rp or db.pos.p, db.pos.x or 0, db.pos.y or 0)
    else
      clFrame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -24, -140)
    end

    local header = CreateFrame("Frame", nil, clFrame, "BackdropTemplate")
    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(26)
    header:SetBackdrop(BACKDROP_MAIN)
    header:SetBackdropColor(0.07, 0.12, 0.19, 1.0)
    header:SetBackdropBorderColor(0.15, 0.30, 0.44, 1.0)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function() clFrame:StartMoving() end)
    header:SetScript("OnDragStop", function()
      clFrame:StopMovingOrSizing()
      local p, _, rp, x, y = clFrame:GetPoint()
      EnsureDB().pos = { p = p, rp = rp, x = math.floor((x or 0) + 0.5), y = math.floor((y or 0) + 0.5) }
    end)

    titleText = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    titleText:SetPoint("LEFT", 8, 0)
    titleText:SetText("|cff00e5ffЧек-лист крафта|r")

    local closeBtn = CreateMiniBtn(header, 20, 18, "X", 0.42, 0.12, 0.14)
    closeBtn:SetPoint("RIGHT", -4, 0)
    closeBtn:SetScript("OnClick", function() clFrame:Hide() end)

    collapseBtn = CreateMiniBtn(header, 20, 18, isCollapsed and "+" or "-", 0.12, 0.22, 0.34)
    collapseBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
    collapseBtn:SetScript("OnClick", function()
      isCollapsed = not isCollapsed
      EnsureDB().collapsed = isCollapsed
      CL.Refresh()
    end)

    contentFrame = CreateFrame("Frame", nil, clFrame)
    contentFrame:SetPoint("TOPLEFT", 6, -30)
    contentFrame:SetPoint("BOTTOMRIGHT", -6, 30)

    scrollFrame = CreateFrame("ScrollFrame", nil, contentFrame, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 0, 0)
    scrollFrame:SetPoint("BOTTOMRIGHT", -22, 0)

    scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(278, 100)
    scrollFrame:SetScrollChild(scrollChild)

    footerFrame = CreateFrame("Frame", nil, clFrame)
    footerFrame:SetPoint("BOTTOMLEFT", 6, 4)
    footerFrame:SetPoint("BOTTOMRIGHT", -6, 4)
    footerFrame:SetHeight(22)

    local clearDoneBtn = CreateMiniBtn(footerFrame, 96, 20, "По рюкзаку", 0.08, 0.42, 0.30)
    clearDoneBtn:SetPoint("LEFT", 0, 0)
    clearDoneBtn:SetScript("OnClick", function()
      CL.RebuildFromBags()
    end)

    local clearAllBtn = CreateMiniBtn(footerFrame, 92, 20, "Очистить всё", 0.32, 0.14, 0.16)
    clearAllBtn:SetPoint("RIGHT", -16, 0)
    clearAllBtn:SetScript("OnClick", function()
      local d = EnsureDB()
      wipe(d.items)
      wipe(d.vialsDone)
      wipe(d.herbsDone)
      CL.Refresh()
      if Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
    end)

    -- Уголок для растягивания/сжатия окна мышкой
    local resizeGrip = CreateFrame("Button", nil, clFrame)
    resizeGrip:SetSize(16, 16)
    resizeGrip:SetPoint("BOTTOMRIGHT", -2, 2)
    resizeGrip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeGrip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeGrip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeGrip:SetScript("OnMouseDown", function(_, btn)
      if btn == "LeftButton" and not isCollapsed then
        clFrame:StartSizing("BOTTOMRIGHT")
      end
    end)
    resizeGrip:SetScript("OnMouseUp", function()
      clFrame:StopMovingOrSizing()
      local w, h = math.floor((clFrame:GetWidth() or 320) + 0.5), math.floor((clFrame:GetHeight() or 380) + 0.5)
      EnsureDB().size = { w = w, h = h }
      if scrollChild then scrollChild:SetWidth(math.max(180, w - 38)) end
    end)
    clFrame:SetScript("OnSizeChanged", function(_, w)
      if scrollChild and w then
        scrollChild:SetWidth(math.max(180, math.floor(w - 38)))
      end
    end)

    clFrame:Hide()
    return clFrame
  end

  function CL.GetPendingCount()
    local d = EnsureDB()
    local n = 0
    for _, it in ipairs(d.items) do
      if not it.done then n = n + 1 end
    end
    return n
  end

  function CL.AddRecipe(recipeID, name, qty, vialsMap, herbsMap)
    local d = EnsureDB()
    qty = math.max(1, math.floor(tonumber(qty) or 1))
    for _, it in ipairs(d.items) do
      if it.recipeID == recipeID then
        it.name = name or it.name
        it.qty = qty
        it.done = false
        it.vials = vialsMap or it.vials or {}
        it.herbs = herbsMap or it.herbs or {}
        CL.Show()
        CL.Refresh()
        if Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
        return
      end
    end
    table.insert(d.items, {
      recipeID = recipeID,
      name = name or ("Рецепт #" .. tostring(recipeID)),
      qty = qty,
      done = false,
      vials = vialsMap or {},
      herbs = herbsMap or {},
    })
    CL.Show()
    CL.Refresh()
    if Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
  end

  function CL.Refresh()
    local f = EnsureFrame()
    local d = EnsureDB()

    local pending = CL.GetPendingCount()
    local total = #d.items
    titleText:SetText(string.format("|cff00e5ffЧек-лист крафта|r |cff9ab0c8(%d/%d)|r", total - pending, total))
    collapseBtn.label:SetText(isCollapsed and "+" or "-")

    if isCollapsed then
      contentFrame:Hide()
      footerFrame:Hide()
      f:SetHeight(28)
      return
    end

    contentFrame:Show()
    footerFrame:Show()
    ReleaseAllRows()

    local y = -2
    local function AddHeader(text)
      local r = AcquireRow()
      r:SetPoint("TOPLEFT", 0, y)
      r:SetPoint("RIGHT", scrollChild, "RIGHT", 0, 0)
      r:SetHeight(18)
      r.cb:Hide()
      r.delBtn:Hide()
      r.txt:Hide()
      r.hdr:Show()
      r.hdr:SetText(text)
      y = y - 20
    end

    if total == 0 then
      AddHeader("|cff8899aaСписок пуст.|r")
      AddHeader("|cff7088a0Нажми «+ В план» во вкладке Алхимия.|r")
      scrollChild:SetHeight(60)
      f:SetHeight(130)
      return
    end

    -- 1. Травы/реагенты на АХ (сразу вычитаем то, что уже лежит в рюкзаке!)
    local herbTotals = {}
    local herbList = {}
    for _, it in ipairs(d.items) do
      if not it.done and type(it.herbs) == "table" then
        for hid, hinfo in pairs(it.herbs) do
          local hq = (type(hinfo) == "table" and tonumber(hinfo.qty)) or tonumber(hinfo) or 0
          local hnm = (type(hinfo) == "table" and hinfo.name) or ("#" .. tostring(hid))
          if hq > 0 then
            if not herbTotals[hid] then
              herbTotals[hid] = { id = hid, name = hnm, qty = 0 }
              table.insert(herbList, herbTotals[hid])
            end
            herbTotals[hid].qty = herbTotals[hid].qty + hq
          end
        end
      end
    end
    local needHerbs = {}
    for _, h in ipairs(herbList) do
      local have = H.GetItemCountSafe(h.id)
      local rem = math.max(0, h.qty - have)
      if rem > 0 then
        h.rem = rem
        h.have = have
        table.insert(needHerbs, h)
      end
    end
    table.sort(needHerbs, function(a, b) return a.rem > b.rem end)

    if #needHerbs > 0 then
      AddHeader("|cff66d9ffДокупить на АХ (минус рюкзак):|r")
      for _, h in ipairs(needHerbs) do
        local r = AcquireRow()
        r:SetPoint("TOPLEFT", 0, y)
        r:SetPoint("RIGHT", scrollChild, "RIGHT", 0, 0)
        r:SetHeight(22)
        r.hdr:Hide()
        r.delBtn:Hide()
        r.cb:Show()
        r.txt:Show()
        local isDone = d.herbsDone[h.id] and true or false
        r.cb:SetChecked(isDone)
        local bagTag = (h.have > 0) and string.format(" |cff8aa0b8(есть %d)|r", h.have) or ""
        if isDone then
          r.txt:SetText(string.format("|cff627a68%s x%d|r", h.name, h.rem))
        else
          r.txt:SetText(string.format("|cffe8f2ff%s|r |cff66d9ffx%d|r%s", h.name, h.rem, bagTag))
        end
        local capId = h.id
        r.cb:SetScript("OnClick", function(self)
          EnsureDB().herbsDone[capId] = self:GetChecked() and true or false
          CL.Refresh()
        end)
        y = y - 22
      end
      y = y - 6
    end

    -- 2. Колбы у NPC
    local vialTotals = {}
    local hasVials = false
    for _, it in ipairs(d.items) do
      if not it.done and type(it.vials) == "table" then
        for vid, vq in pairs(it.vials) do
          local nq = tonumber(vq) or 0
          if nq > 0 then
            vialTotals[vid] = (vialTotals[vid] or 0) + nq
            hasVials = true
          end
        end
      end
    end

    if hasVials then
      AddHeader("|cffffd166Колбы у NPC:|r")
      for _, vid in ipairs(VENDOR_ORDER) do
        local vq = vialTotals[vid]
        if vq and vq > 0 then
          local meta = VENDOR_META[vid]
          local r = AcquireRow()
          r:SetPoint("TOPLEFT", 0, y)
          r:SetPoint("RIGHT", scrollChild, "RIGHT", 0, 0)
          r:SetHeight(22)
          r.hdr:Hide()
          r.delBtn:Hide()
          r.cb:Show()
          r.txt:Show()
          local isDone = d.vialsDone[vid] and true or false
          r.cb:SetChecked(isDone)
          local nm = meta and meta.name or ("Колба #" .. tostring(vid))
          local pr = meta and meta.priceText or ""
          if isDone then
            r.txt:SetText(string.format("|cff627a68%s x%d (%s)|r", nm, vq, pr))
            r.craftBtn:Hide()
          else
            r.txt:SetText(string.format("|cffe8f2ff%s|r |cff38e59bx%d|r |cff8aa0b8(%s)|r", nm, vq, pr))
            r.txt:ClearAllPoints()
            r.txt:SetPoint("LEFT", r.cb, "RIGHT", 2, 0)
            r.txt:SetPoint("RIGHT", r.craftBtn, "LEFT", -4, 0)
            r.craftBtn.label:SetText("Купить")
            r.craftBtn:SetBackdropColor(0.10, 0.34, 0.48, 0.95)
            r.craftBtn:Show()
            local capVid, capQty, capNm = vid, vq, nm
            r.craftBtn:SetScript("OnClick", function()
              if not (MerchantFrame and MerchantFrame:IsShown()) then
                print("|cffffd166[GapScanner]|r Открой окно торговца алхимией (NPC) и нажми «Купить»!")
                return
              end
              local num = GetMerchantNumItems and GetMerchantNumItems() or 0
              local foundIdx = nil
              for i = 1, num do
                local mid = GetMerchantItemID and GetMerchantItemID(i)
                if not mid and GetMerchantItemLink then
                  local lnk = GetMerchantItemLink(i)
                  if lnk then mid = tonumber(lnk:match("item:(%d+)")) end
                end
                if mid == capVid then
                  foundIdx = i
                  break
                end
              end
              if not foundIdx then
                print("|cffff6666[GapScanner]|r У этого торговца нет: " .. capNm)
                return
              end
              local have = H.GetItemCountSafe(capVid)
              local need = math.max(0, capQty - have)
              if need <= 0 then
                EnsureDB().vialsDone[capVid] = true
                CL.Refresh()
                print("|cff38e59b[GapScanner]|r " .. capNm .. " уже есть в сумках (" .. tostring(have) .. " шт) — отмечено!")
                return
              end
              local maxStack = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(foundIdx)) or 20
              if maxStack < 1 then maxStack = 20 end
              local rem = need
              while rem > 0 do
                local chunk = math.min(rem, maxStack)
                BuyMerchantItem(foundIdx, chunk)
                rem = rem - chunk
              end
              EnsureDB().vialsDone[capVid] = true
              CL.Refresh()
              print(string.format("|cff38e59b[GapScanner]|r Куплено у NPC: %s x%d!", capNm, need))
            end)
          end
          local capVid = vid
          r.cb:SetScript("OnClick", function(self)
            EnsureDB().vialsDone[capVid] = self:GetChecked() and true or false
            CL.Refresh()
          end)
          y = y - 22
        end
      end
      y = y - 6
    end

    -- 3. Что скрафтить
    AddHeader("|cff38e59bСкрафтить (отмечай готовое):|r")
    for idx, it in ipairs(d.items) do
      local r = AcquireRow()
      r:SetPoint("TOPLEFT", 0, y)
      r:SetPoint("RIGHT", scrollChild, "RIGHT", 0, 0)
      r:SetHeight(22)
      r.hdr:Hide()
      r.cb:Show()
      r.delBtn:Show()
      r.txt:Show()
      r.cb:SetChecked(it.done and true or false)
      if it.done then
        r.txt:SetText(string.format("|cff627a68%s x%d  [готово]|r", it.name, it.qty))
        r.craftBtn:Hide()
      else
        local donePart = (it.crafted and it.crafted > 0) and string.format(" |cff38e59b(%d/%d)|r", it.crafted, it.qty) or string.format(" |cffffd166x%d|r", it.qty)
        r.txt:SetText(string.format("|cffffffff%s|r%s", it.name, donePart))
        r.txt:ClearAllPoints()
        r.txt:SetPoint("LEFT", r.cb, "RIGHT", 2, 0)
        r.txt:SetPoint("RIGHT", r.craftBtn, "LEFT", -4, 0)
        r.craftBtn.label:SetText("Варить")
        r.craftBtn:SetBackdropColor(0.08, 0.42, 0.24, 0.95)
        r.craftBtn:Show()
        local capItem = it
        r.craftBtn:SetScript("OnClick", function()
          if not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) then return end
          local function ResolveAndCraft()
            local rid = capItem.recipeID
            local valid = false
            if rid and C_TradeSkillUI.GetRecipeInfo then
              local okI, info = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
              if okI and info and info.learned then
                valid = true
              end
            end
            if (not valid) and C_TradeSkillUI.GetAllRecipeIDs and C_TradeSkillUI.GetRecipeInfo then
              local okA, allIds = pcall(C_TradeSkillUI.GetAllRecipeIDs)
              if okA and type(allIds) == "table" then
                local want = string.lower(capItem.name or ""):gsub("^рецепт:%s*", "")
                for _, id in ipairs(allIds) do
                  local okI, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
                  if okI and info and info.learned and info.name and string.lower(info.name):gsub("^рецепт:%s*", "") == want then
                    rid = id
                    capItem.recipeID = id
                    valid = true
                    break
                  end
                end
              end
            end
            if not valid then
              print("|cffff6666[GapScanner]|r Не найден выученный рецепт: " .. tostring(capItem.name) .. " (открой окно Алхимии).")
              return
            end
            local maxAvail = capItem.qty or 1
            if C_TradeSkillUI.GetRecipeInfo then
              local okI, info = pcall(C_TradeSkillUI.GetRecipeInfo, rid)
              if okI and info and type(info.numAvailable) == "number" then
                maxAvail = info.numAvailable
              end
            end
            if maxAvail <= 0 then
              print("|cffff6666[GapScanner]|r Не хватает травы или колб в сумках для: " .. tostring(capItem.name) .. "!")
              return
            end
            local cnt = math.max(1, math.min(capItem.qty or 1, maxAvail))
            local ok, err = pcall(C_TradeSkillUI.CraftRecipe, rid, cnt)
            if ok then
              print("|cff38e59b[GapScanner]|r Варю: " .. tostring(capItem.name) .. " x" .. tostring(cnt) .. "!")
            else
              print("|cffff6666[GapScanner]|r Ошибка крафта: " .. tostring(err))
            end
          end
          if not H.IsAlchemyOpen() and C_TradeSkillUI.OpenTradeSkill then
            pcall(C_TradeSkillUI.OpenTradeSkill, 171)
            print("|cff00e5ff[GapScanner]|r Открываю Алхимию — нажми «Варить» ещё раз!")
          else
            ResolveAndCraft()
          end
        end)
      end
      local capIdx = idx
      r.cb:SetScript("OnClick", function(self)
        local item = EnsureDB().items[capIdx]
        if item then item.done = self:GetChecked() and true or false end
        CL.Refresh()
        if Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
      end)
      r.delBtn:SetScript("OnClick", function()
        table.remove(EnsureDB().items, capIdx)
        CL.Refresh()
        if Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
      end)
      y = y - 22
    end

    local contentH = math.max(60, -y + 6)
    scrollChild:SetHeight(contentH)
    if not (d.size and d.size.h) then
      local winH = math.min(460, math.max(160, contentH + 68))
      f:SetHeight(winH)
    else
      f:SetHeight(d.size.h)
    end
  end

  function CL.Show()
    local f = EnsureFrame()
    CL.Refresh()
    f:Show()
  end

  function CL.Toggle()
    local f = EnsureFrame()
    if f:IsShown() then
      f:Hide()
    else
      CL.Refresh()
      f:Show()
    end
  end

  -- Пересобирает чек-лист СТРОГО по тем рецептам, на которые у игрока уже лежат травы в рюкзаке!
  function CL.RebuildFromBags()
    local d = EnsureDB()
    local recipes = H.GetActiveRecipes()
    local found = {}
    for _, rec in ipairs(recipes) do
      if (not rec.hasCD) and rec.cat ~= "transmute" and rec.reagents and #rec.reagents > 0 then
        local maxByHerbs = 999999
        local hasNonVendor = false
        for _, rg in ipairs(rec.reagents) do
          local per = math.max(1, math.floor(rg.qty or 1))
          if VENDOR_ITEMS[rg.id] == nil then
            hasNonVendor = true
            local have = H.GetItemCountSafe(rg.id)
            local canMake = math.floor(have / per)
            if canMake < maxByHerbs then maxByHerbs = canMake end
          end
        end
        if hasNonVendor and maxByHerbs >= 5 and maxByHerbs < 999999 then
          local vials = {}
          for _, rg in ipairs(rec.reagents) do
            if VENDOR_ITEMS[rg.id] ~= nil then
              local per = math.max(1, math.floor(rg.qty or 1))
              vials[rg.id] = (vials[rg.id] or 0) + (per * maxByHerbs)
            end
          end
          table.insert(found, {
            recipeID = rec.recipeID,
            name = rec.outName or rec.name,
            qty = maxByHerbs,
            done = false,
            vials = vials,
            herbs = {},
          })
        end
      end
    end
    table.sort(found, function(a, b) return a.qty > b.qty end)
    d.items = found
    wipe(d.vialsDone)
    wipe(d.herbsDone)
    CL.Show()
    CL.Refresh()
    if Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
    print(string.format("|cff38e59b[GapScanner]|r Чек-лист пересобран по рюкзаку: найдено %d рецептов — просто жми «Варить»!", #found))
  end

  -- Авто-открытие чек-листа после /reload, автообновление рюкзака и авто-зачёт каждого скрафченного зелья!
  local bootF = CreateFrame("Frame")
  bootF:RegisterEvent("PLAYER_ENTERING_WORLD")
  bootF:RegisterEvent("BAG_UPDATE_DELAYED")
  bootF:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
  bootF:SetScript("OnEvent", function(_, ev, _, _, spellID)
    if ev == "PLAYER_ENTERING_WORLD" then
      C_Timer.After(1.5, function()
        local d = EnsureDB()
        if not d.autoBagSync28 then
          d.autoBagSync28 = true
          CL.RebuildFromBags()
        elseif CL.GetPendingCount() > 0 then
          CL.Show()
        end
      end)
    elseif ev == "UNIT_SPELLCAST_SUCCEEDED" and spellID then
      local d = EnsureDB()
      local changed = false
      for i = #d.items, 1, -1 do
        local it = d.items[i]
        if (not it.done) and it.recipeID == spellID then
          it.crafted = (it.crafted or 0) + 1
          if it.crafted >= (it.qty or 1) then
            table.remove(d.items, i)
          end
          changed = true
        end
      end
      if changed then
        if #d.items == 0 then
          wipe(d.vialsDone)
          wipe(d.herbsDone)
        end
        if clFrame and clFrame:IsShown() then CL.Refresh() end
        if Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
      end
    elseif ev == "BAG_UPDATE_DELAYED" then
      -- Авто-очистка: если травы в рюкзаке на рецепт закончились (0 можно сварить) и он был из рюкзака — убираем его сам!
      local d = EnsureDB()
      if #d.items > 0 then
        local recs = H.GetActiveRecipes()
        local byId = {}
        for _, r in ipairs(recs) do byId[r.recipeID] = r end
        local removed = false
        for i = #d.items, 1, -1 do
          local it = d.items[i]
          local rec = byId[it.recipeID]
          local hasHerbsToBuy = (type(it.herbs) == "table" and next(it.herbs) ~= nil)
          if it.done then
            table.remove(d.items, i)
            removed = true
          elseif (not hasHerbsToBuy) and rec and rec.reagents then
            local canMake = 999999
            local hasNonVendor = false
            for _, rg in ipairs(rec.reagents) do
              if VENDOR_ITEMS[rg.id] == nil then
                hasNonVendor = true
                local per = math.max(1, math.floor(rg.qty or 1))
                local c = math.floor(H.GetItemCountSafe(rg.id) / per)
                if c < canMake then canMake = c end
              end
            end
            if hasNonVendor and canMake <= 0 then
              table.remove(d.items, i)
              removed = true
            end
          end
        end
        if removed and #d.items == 0 then
          wipe(d.vialsDone)
          wipe(d.herbsDone)
        end
        if removed and Alchemy.UpdateChecklistBtn then Alchemy.UpdateChecklistBtn() end
      end
      if clFrame and clFrame:IsShown() then
        CL.Refresh()
      end
    end
  end)

  SLASH_GSCRAFTLIST1 = "/gslist"
  SlashCmdList["GSCRAFTLIST"] = function()
    CL.Toggle()
  end
end


-- ==================== ОТДЕЛЬНАЯ ВКЛАДКА «ДЛЯ ЛОКА» (химия Warlock_Hud: купить готовое или скрафтить) ====================
do
  local WC = {}
  NS.WarlockChem = WC

  local SLOTS = {
    { outId = 18254,  name = "Рунный клубень-сюрприз",        slot = "Еда (+10 Инт)",  source = "Кулинария / АХ (покупать готовое)" },
    { outId = 13931,  name = "Рыбный суп Ночницы",            slot = "Еда (+8 MP5)",   source = "Кулинария / АХ (покупать готовое)" },
    { outId = 20749,  name = "Блестящее масло волшебника",    slot = "Масло (+36 СПД)",source = "Наложение чар / АХ (5 зарядов)", isFlask = true },
    { outId = 9264,   name = "Эликсир силы тьмы",             slot = "Урон Тьмой",     source = "АХ / торговцы" },
    { outId = 13454,  name = "Сильный чародейский эликсир",   slot = "Урон магией",    source = "АХ (рецепт #13493)" },
    { outId = 9155,   name = "Чародейский эликсир",           slot = "Урон магией",    source = "Учитель алхимии" },
    { outId = 6373,   name = "Эликсир силы огня",             slot = "Урон огнём",     source = "Учитель алхимии" },
    { outId = 250335, name = "Сильный эликсир стойкости",     slot = "ХП / Стойкость", source = "Нина Стопро (Красногорье, 120 бил.)" },
    { outId = 250329, name = "Эликсир фаланги",               slot = "Броня",          source = "Нина Стопро (Красногорье, 180 бил.)" },
    { outId = 250337, name = "Эликсир совы",                  slot = "Инт + Дух",      source = "Нина Стопро (Красногорье, 180 бил.)" },
    { outId = 250336, name = "Эликсир зловещей регенерации",  slot = "Реген маны/ХП",  source = "Нина Стопро (Красногорье, 180 бил.)" },
    { outId = 20007,  name = "Эликсир крови волшебника",      slot = "Реген MP5",      source = "Племя Зандалар (Уважение)" },
    { outId = 250348, name = "Эликсир кита",                  slot = "Вын + Дух",      source = "Нина Стопро (Красногорье, 180 бил.)" },
    { outId = 13512,  name = "Склянка Великой силы",          slot = "Фласка +150 СПД",source = "АХ / Некроситет (рецепт #13521)", isFlask = true },
  }

  local wRoot = nil
  local wHost = nil
  local wQty = 10
  local wQtyBtns = {}
  local wMsg = nil
  local wRows = {}
  local wScanBtn = nil
  local wPending = nil -- { itemID, qty, name, ready, total }

  local function SetWMsg(txt, r, g, b)
    if wMsg then
      wMsg:SetText(txt or "")
      wMsg:SetTextColor(r or 0.75, g or 0.85, b or 0.95)
    end
  end

  local wEvFrame = CreateFrame("Frame")
  wEvFrame:RegisterEvent("COMMODITY_PRICE_UPDATED")
  wEvFrame:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
  wEvFrame:RegisterEvent("COMMODITY_PURCHASE_FAILED")
  wEvFrame:RegisterEvent("COMMODITY_PRICE_UNAVAILABLE")
  wEvFrame:SetScript("OnEvent", function(_, ev, arg1, arg2)
    if not wPending then return end
    if ev == "COMMODITY_PRICE_UPDATED" then
      wPending.ready = true
      wPending.total = arg2 or arg1 or 0
      SetWMsg(string.format("Цена получена: %s x%d за %s — нажми зелёную «Подтв.!» для покупки!", wPending.name, wPending.qty, NS.FormatMoneyPlain(wPending.total)), 0.25, 1.0, 0.55)
      WC.Refresh()
    elseif ev == "COMMODITY_PURCHASE_SUCCEEDED" then
      local nm, q = wPending.name, wPending.qty
      wPending = nil
      SetWMsg(string.format("Куплено: %s x%d! Забери на почте.", nm, q), 0.30, 0.95, 0.60)
      WC.Refresh()
    elseif ev == "COMMODITY_PURCHASE_FAILED" or ev == "COMMODITY_PRICE_UNAVAILABLE" then
      local nm = wPending.name
      wPending = nil
      SetWMsg("Не удалось купить " .. tostring(nm) .. " (лот забрали или не хватает на АХ — попробуй ещё раз).", 1.0, 0.45, 0.45)
      WC.Refresh()
    end
  end)

  local function FindLearnedByOut()
    local byOut = {}
    for _, r in ipairs(H.GetActiveRecipes()) do
      if r.outId then byOut[r.outId] = r end
    end
    return byOut
  end

  local function BuyReadyItem(itemID, qty, name)
    if not (wHost and wHost.isAHOpen and wHost.isAHOpen()) then
      SetWMsg("Открой аукцион у аукциониста, чтобы купить!", 1.0, 0.45, 0.45)
      return
    end
    if not (C_AuctionHouse and C_AuctionHouse.StartCommoditiesPurchase) then
      SetWMsg("Покупка недоступна в этом клиенте.", 1.0, 0.45, 0.45)
      return
    end
    -- Шаг 2: подтверждение уже запрошенной покупки
    if wPending and wPending.itemID == itemID and wPending.ready then
      local okC, errC = pcall(C_AuctionHouse.ConfirmCommoditiesPurchase, wPending.itemID, wPending.qty)
      if okC then
        SetWMsg(string.format("Подтверждаю покупку: %s x%d...", wPending.name, wPending.qty), 1.0, 0.85, 0.30)
      else
        wPending = nil
        SetWMsg("Ошибка подтверждения: " .. tostring(errC), 1.0, 0.45, 0.45)
        WC.Refresh()
      end
      return
    end
    -- Шаг 1: запрос цены у сервера
    if wPending and C_AuctionHouse.CancelCommoditiesPurchase then
      pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    end
    wPending = { itemID = itemID, qty = qty, name = name, ready = false, total = 0 }
    local ok, err = pcall(C_AuctionHouse.StartCommoditiesPurchase, itemID, qty)
    if ok then
      SetWMsg(string.format("Запрашиваю цену: %s x%d...", name, qty), 0.35, 0.88, 1.0)
      WC.Refresh()
    else
      wPending = nil
      SetWMsg("Не удалось начать покупку: " .. tostring(err), 1.0, 0.45, 0.45)
      WC.Refresh()
    end
  end

  function WC.Refresh()
    if not wRoot then return end
    for qv, b in pairs(wQtyBtns) do
      if wQty == qv then b:SetBaseColor(0.36, 0.16, 0.46) else b:SetBaseColor(0.10, 0.14, 0.20) end
    end
    local byOut = FindLearnedByOut()
    for idx, sl in ipairs(SLOTS) do
      local row = wRows[idx]
      if row then
        local targetQty = sl.isFlask and math.min(wQty, 2) or wQty
        local have = H.GetItemCountSafe(sl.outId)
        local buyNeed = math.max(0, targetQty - have)
        local rec = byOut[sl.outId]

        -- Цена готового на АХ
        local readyCost, readyAvg, _, readyLive = H.CalcBookCost(sl.outId, math.max(1, buyNeed > 0 and buyNeed or targetQty))
        -- Цена крафта (если рецепт изучен)
        local craftCost = nil
        if rec then
          local cSum = 0
          local okC = true
          for _, rg in ipairs(rec.reagents or {}) do
            local mc = H.CalcBookCost(rg.id, math.max(1, math.floor(rg.qty or 1)) * targetQty)
            if mc == nil then okC = false break end
            cSum = cSum + mc
          end
          if okC then craftCost = cSum end
        end

        row.nameFs:SetText(string.format("|cffffffff%s|r |cff8aa0b8(%s)|r", sl.name, sl.slot))
        row.bagFs:SetText(have >= targetQty and ("|cff38e59b" .. have .. "/" .. targetQty .. "|r") or ("|cffffd166" .. have .. "/" .. targetQty .. "|r"))

        local readyTxt = readyCost and H.FormatMoneyCell(readyCost, readyLive) or "|cff667788нет скана|r"
        if readyCost and craftCost and readyCost <= craftCost then
          readyTxt = "|cff38e59b" .. NS.FormatMoneyPlain(readyCost) .. "|r"
        end
        row.readyFs:SetText(readyTxt)

        if rec then
          local cTxt = craftCost and H.FormatMoneyCell(craftCost, true) or "|cff8aa0b8скан?|r"
          if readyCost and craftCost and craftCost < readyCost then
            cTxt = "|cff38e59b" .. NS.FormatMoneyPlain(craftCost) .. "|r"
          end
          row.craftFs:SetText(cTxt)
          row.planBtn:Show()
          row.noRecFs:Hide()

          -- Ищем следующий недостающий не-вендорский реагент для покупки с АХ
          local nextRg = nil
          local missingCnt = 0
          for _, rg in ipairs(rec.reagents or {}) do
            if VENDOR_ITEMS[rg.id] == nil then
              local needTotal = math.max(1, math.floor(rg.qty or 1)) * targetQty
              local haveRg = H.GetItemCountSafe(rg.id)
              local needBuy = math.max(0, needTotal - haveRg)
              if needBuy > 0 then
                missingCnt = missingCnt + 1
                if not nextRg then
                  nextRg = { id = rg.id, qty = needBuy, name = H.GetItemNameSafe(rg.id, rg.name) }
                end
              end
            end
          end

          if nextRg then
            if wPending and wPending.itemID == nextRg.id and wPending.ready then
              row.planBtn:SetText("Подтв.!")
              row.planBtn:SetBaseColor(0.08, 0.56, 0.24)
            elseif wPending and wPending.itemID == nextRg.id then
              row.planBtn:SetText("Жду...")
              row.planBtn:SetBaseColor(0.45, 0.32, 0.08)
            else
              row.planBtn:SetText("Реги (" .. nextRg.qty .. ")")
              row.planBtn:SetBaseColor(0.14, 0.38, 0.22)
            end
          else
            row.planBtn:SetText("В план ✓")
            row.planBtn:SetBaseColor(0.10, 0.44, 0.30)
          end

          row.planBtn:SetScript("OnClick", function()
            if NS.CraftChecklist then
              local vials, herbs = {}, {}
              for _, rg in ipairs(rec.reagents or {}) do
                local need = math.max(1, math.floor(rg.qty or 1)) * targetQty
                if VENDOR_ITEMS[rg.id] ~= nil then
                  vials[rg.id] = (vials[rg.id] or 0) + need
                else
                  herbs[rg.id] = { qty = need, name = H.GetItemNameSafe(rg.id, rg.name) }
                end
              end
              NS.CraftChecklist.AddRecipe(rec.recipeID, sl.name, targetQty, vials, herbs)
            end
            if nextRg then
              BuyReadyItem(nextRg.id, nextRg.qty, nextRg.name)
            else
              SetWMsg("Все реги уже есть! Добавлено в чек-лист: " .. sl.name .. " x" .. tostring(targetQty), 0.35, 0.95, 0.65)
            end
          end)
        else
          row.craftFs:SetText("|cff667788—|r")
          row.planBtn:Hide()
          row.noRecFs:Show()
        end

        if wPending and wPending.itemID == sl.outId and wPending.ready then
          row.buyBtn:SetText("Подтв.!")
          row.buyBtn:SetBaseColor(0.08, 0.56, 0.24)
        elseif wPending and wPending.itemID == sl.outId then
          row.buyBtn:SetText("Жду...")
          row.buyBtn:SetBaseColor(0.45, 0.32, 0.08)
        else
          row.buyBtn:SetText(buyNeed > 0 and ("Купить " .. buyNeed) or ("Купить " .. targetQty))
          row.buyBtn:SetBaseColor(0.10, 0.34, 0.48)
        end
        row.buyBtn:SetScript("OnClick", function()
          BuyReadyItem(sl.outId, buyNeed > 0 and buyNeed or targetQty, sl.name)
        end)
        row._slot = sl
        row._rec = rec
      end
    end
  end

  function WC.Build(parent, hostCallbacks)
    wRoot = parent
    wHost = hostCallbacks or {}

    local topBar = CreateFrame("Frame", nil, parent)
    topBar:SetPoint("TOPLEFT", 10, -8)
    topBar:SetPoint("TOPRIGHT", -10, -8)
    topBar:SetHeight(24)

    local lbl = topBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lbl:SetPoint("LEFT", 0, 0)
    lbl:SetText("|cffc084fcХимия для Чернокнижника (Warlock_Hud)|r   Партия:")

    local qx = 278
    for _, qv in ipairs({ 5, 10, 20 }) do
      local qb = H.CreateBtn(topBar, 36, 20, "x" .. qv, 0.10, 0.14, 0.20)
      qb:SetPoint("LEFT", topBar, "LEFT", qx, 0)
      qx = qx + 40
      local capQ = qv
      qb:SetScript("OnClick", function()
        wQty = capQ
        WC.Refresh()
      end)
      wQtyBtns[capQ] = qb
    end

    local scanBtn = H.CreateBtn(topBar, 110, 22, "Скан цен АХ", 0.06, 0.48, 0.56)
    scanBtn:SetPoint("RIGHT", topBar, "RIGHT", 0, 0)
    wScanBtn = scanBtn
    scanBtn:SetScript("OnClick", function()
      if not (wHost and wHost.isAHOpen and wHost.isAHOpen()) then
        SetWMsg("Открой аукцион у аукциониста для скана цен!", 1.0, 0.45, 0.45)
        return
      end
      local byOut = FindLearnedByOut()
      local seen, queue = {}, {}
      local function AddQ(iid, nm)
        if iid and not VENDOR_ITEMS[iid] and not seen[iid] then
          seen[iid] = true
          table.insert(queue, { id = iid, name = nm or ("#" .. tostring(iid)) })
        end
      end
      for _, sl in ipairs(SLOTS) do
        AddQ(sl.outId, sl.name)
        local rec = byOut[sl.outId]
        if rec then
          for _, rg in ipairs(rec.reagents or {}) do AddQ(rg.id, rg.name) end
        end
      end
      SetWMsg(string.format("Сканирую %d позиций (еда, масло, химия + травы)...", #queue), 0.35, 0.88, 1.0)
      NS.Scanner.StartBatch(queue,
        function(item, levels)
          aState.livePrices[item.id] = levels
          if wHost.saveScannedLevels then wHost.saveScannedLevels(item.id, item.name, levels) end
          WC.Refresh()
        end,
        function(done, total)
          SetWMsg(string.format("Скан химии лока: %d / %d...", done, total), 0.35, 0.88, 1.0)
        end,
        function()
          SetWMsg("Готово! Зелёным подсвечено, что выгоднее: купить готовое или скрафтить.", 0.35, 0.95, 0.65)
          WC.Refresh()
        end
      )
    end)

    local allPlanBtn = H.CreateBtn(topBar, 134, 22, "+ Все свои в план", 0.10, 0.40, 0.24)
    allPlanBtn:SetPoint("RIGHT", scanBtn, "LEFT", -6, 0)
    allPlanBtn:SetScript("OnClick", function()
      if not NS.CraftChecklist then return end
      local byOut = FindLearnedByOut()
      local added = 0
      for _, sl in ipairs(SLOTS) do
        local rec = byOut[sl.outId]
        if rec then
          local tq = sl.isFlask and math.min(wQty, 2) or wQty
          local vials, herbs = {}, {}
          for _, rg in ipairs(rec.reagents or {}) do
            local need = math.max(1, math.floor(rg.qty or 1)) * tq
            if VENDOR_ITEMS[rg.id] ~= nil then
              vials[rg.id] = (vials[rg.id] or 0) + need
            else
              herbs[rg.id] = { qty = need, name = H.GetItemNameSafe(rg.id, rg.name) }
            end
          end
          NS.CraftChecklist.AddRecipe(rec.recipeID, sl.name, tq, vials, herbs)
          added = added + 1
        end
      end
      if added > 0 then
        SetWMsg(string.format("Добавлено %d изученных рецептов лока в плавающий чек-лист!", added), 0.35, 0.95, 0.65)
      else
        SetWMsg("Сначала нажми «Считать рецепты» во вкладке Алхимия!", 1.0, 0.75, 0.30)
      end
    end)

    wMsg = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    wMsg:SetPoint("TOPLEFT", 12, -38)
    wMsg:SetPoint("TOPRIGHT", -12, -38)
    wMsg:SetJustifyH("LEFT")
    wMsg:SetText("Нажми «Скан цен АХ», чтобы сравнить покупку готовых банок и крафт. Наведи на строку — увидишь где взять рецепт.")

    -- Заголовок таблицы
    local hdr = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    hdr:SetPoint("TOPLEFT", 10, -56)
    hdr:SetPoint("TOPRIGHT", -10, -56)
    hdr:SetHeight(20)
    hdr:SetBackdrop(BACKDROP_MAIN)
    hdr:SetBackdropColor(0.08, 0.12, 0.18, 1.0)
    hdr:SetBackdropBorderColor(0.22, 0.30, 0.40, 1.0)

    local function MakeHdr(txt, x, w, align)
      local fs = hdr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      fs:SetPoint("LEFT", hdr, "LEFT", x, 0)
      fs:SetWidth(w)
      fs:SetJustifyH(align or "LEFT")
      fs:SetText("|cffffd100" .. txt .. "|r")
    end
    MakeHdr("Химия (слот Warlock_Hud)", 8, 320, "LEFT")
    MakeHdr("Сумка", 332, 62, "CENTER")
    MakeHdr("Готовое (АХ)", 400, 108, "RIGHT")
    MakeHdr("Крафт (реги)", 514, 108, "RIGHT")
    MakeHdr("Действия", 630, 190, "CENTER")

    -- Строки
    local y = -78
    for idx, sl in ipairs(SLOTS) do
      local row = CreateFrame("Frame", nil, parent, "BackdropTemplate")
      row:SetPoint("TOPLEFT", 10, y)
      row:SetPoint("TOPRIGHT", -10, y)
      row:SetHeight(23)
      row:SetBackdrop(BACKDROP_MAIN)
      row:SetBackdropColor(idx % 2 == 0 and 0.06 or 0.04, idx % 2 == 0 and 0.09 or 0.07, idx % 2 == 0 and 0.14 or 0.11, 0.95)
      row:SetBackdropBorderColor(0.14, 0.20, 0.28, 0.8)

      row.nameFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.nameFs:SetPoint("LEFT", 8, 0)
      row.nameFs:SetWidth(320)
      row.nameFs:SetJustifyH("LEFT")

      row.bagFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.bagFs:SetPoint("LEFT", 332, 0)
      row.bagFs:SetWidth(62)
      row.bagFs:SetJustifyH("CENTER")

      row.readyFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.readyFs:SetPoint("LEFT", 400, 0)
      row.readyFs:SetWidth(108)
      row.readyFs:SetJustifyH("RIGHT")

      row.craftFs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.craftFs:SetPoint("LEFT", 514, 0)
      row.craftFs:SetWidth(108)
      row.craftFs:SetJustifyH("RIGHT")

      row.buyBtn = H.CreateBtn(row, 84, 20, "Купить 10", 0.10, 0.34, 0.48)
      row.buyBtn:SetPoint("LEFT", 632, 0)

      row.planBtn = H.CreateBtn(row, 84, 20, "Реги", 0.14, 0.38, 0.22)
      row.planBtn:SetPoint("LEFT", row.buyBtn, "RIGHT", 6, 0)

      row.noRecFs = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      row.noRecFs:SetPoint("LEFT", row.buyBtn, "RIGHT", 8, 0)
      row.noRecFs:SetText("|cff778899Нет рец.|r")
      row.noRecFs:Hide()

      row:EnableMouse(true)
      row:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(0.75, 0.45, 1.0, 1.0)
        if self._slot then
          GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
          GameTooltip:SetText(self._slot.name, 0.80, 0.55, 1.0)
          GameTooltip:AddLine("Слот: " .. self._slot.slot, 0.85, 0.90, 0.95)
          if self._rec then
            GameTooltip:AddLine("Рецепт: ИЗУЧЕН (можно скрафтить сам!)", 0.30, 0.95, 0.60)
          else
            GameTooltip:AddLine("Рецепт НЕ изучен.", 1.0, 0.45, 0.45)
            GameTooltip:AddLine("Где взять: " .. self._slot.source, 1.0, 0.82, 0.30, true)
          end
          GameTooltip:Show()
        end
      end)
      row:SetScript("OnLeave", function(self)
        self:SetBackdropBorderColor(0.14, 0.20, 0.28, 0.8)
        GameTooltip:Hide()
      end)

      wRows[idx] = row
      y = y - 24
    end
  end
end
