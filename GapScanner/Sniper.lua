local ADDON_NAME, NS = ...

local Sniper = {}
NS.Sniper = Sniper

local GetItemCountSafe = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetItemIconSafe = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
local GetContainerNumSlotsSafe = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local GetContainerItemIDSafe = (C_Container and C_Container.GetContainerItemID) or function(bag, slot)
  local _, _, _, _, _, _, _, _, _, id = GetContainerItemInfo(bag, slot)
  return id
end

local BACKDROP_MODAL = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

local function NormText(s)
  if not s then return "" end
  local out = tostring(s):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
  out = out:gsub("Ё", "е"):gsub("ё", "е")
  return string.lower(out)
end

-- Нормализация записи вотчлиста (совместимо с v0.3 где лежало boolean true)
function Sniper.NormalizeEntry(raw, fallbackName)
  if not raw then return nil end
  if type(raw) == "table" then
    if (not raw.name or raw.name == "") and fallbackName and fallbackName ~= "" then
      raw.name = fallbackName
    end
    raw.buys = tonumber(raw.buys) or 0
    raw.addedAt = tonumber(raw.addedAt) or time()
    return raw
  end
  return {
    name = fallbackName or "",
    addedAt = time(),
    buys = 0,
  }
end

function Sniper.Has(db, itemID)
  if not db or not db.watchlist or not itemID or itemID <= 0 then return false end
  return db.watchlist[itemID] and true or false
end

function Sniper.Add(db, itemID, itemName, isPurchase)
  if not db or not itemID or itemID <= 0 then return false end
  db.watchlist = db.watchlist or {}
  local existing = db.watchlist[itemID]
  local wasNew = (existing == nil or existing == false)
  local rec = Sniper.NormalizeEntry(existing or {}, itemName)
  if itemName and itemName ~= "" then
    rec.name = itemName
  elseif (not rec.name or rec.name == "") and C_Item and C_Item.GetItemNameByID then
    local okN, nm = pcall(C_Item.GetItemNameByID, itemID)
    if okN and nm and nm ~= "" then rec.name = nm end
  end
  if isPurchase then
    rec.buys = (rec.buys or 0) + 1
    rec.lastBuyAt = time()
  end
  db.watchlist[itemID] = rec
  return wasNew
end

function Sniper.Remove(db, itemID)
  if not db or not db.watchlist or not itemID then return false end
  if db.watchlist[itemID] then
    db.watchlist[itemID] = nil
    return true
  end
  return false
end

function Sniper.Clear(db)
  if not db then return 0 end
  local cnt = Sniper.Count(db)
  db.watchlist = {}
  return cnt
end

function Sniper.Count(db)
  if not db or not db.watchlist then return 0 end
  local n = 0
  for k, v in pairs(db.watchlist) do
    if v and type(k) == "number" and k > 0 then
      n = n + 1
    end
  end
  return n
end

function Sniper.GetOrderedIds(db)
  local ids = {}
  if not db or not db.watchlist then return ids end
  for k, v in pairs(db.watchlist) do
    if v and type(k) == "number" and k > 0 then
      table.insert(ids, k)
    end
  end
  table.sort(ids, function(a, b)
    local ra = type(db.watchlist[a]) == "table" and db.watchlist[a] or nil
    local rb = type(db.watchlist[b]) == "table" and db.watchlist[b] or nil
    local ba = (ra and ra.buys) or 0
    local bb = (rb and rb.buys) or 0
    if ba ~= bb then return ba > bb end
    local ta = (ra and ra.addedAt) or 0
    local tb = (rb and rb.addedAt) or 0
    if ta ~= tb then return ta > tb end
    return a < b
  end)
  return ids
end

-- Кодирование вотчлиста для передачи другому игроку (сестре и т.д.)
-- Формат: GSW1:id1,id2,id3... (компактно, безопасно для чата/мессенджеров)
function Sniper.Encode(db)
  local ids = Sniper.GetOrderedIds(db)
  if #ids == 0 then return "GSW1:" end
  local parts = {}
  for _, iid in ipairs(ids) do
    table.insert(parts, tostring(iid))
  end
  return "GSW1:" .. table.concat(parts, ",")
end

-- Декодирование строки импорта: понимает GSW1:1,2,3, i:12345, WoW itemLink, просто числа через запятую/пробел/строки
function Sniper.Decode(text)
  local out = {}
  local seen = {}
  if not text or type(text) ~= "string" then return out end

  -- 1. Сначала вытаскиваем ссылки WoW |Hitem:ID:...
  for idStr in text:gmatch("item:(%d+)") do
    local iid = tonumber(idStr)
    if iid and iid > 0 and iid < 10000000 and not seen[iid] then
      seen[iid] = true
      table.insert(out, iid)
    end
  end
  if #out > 0 then return out end

  -- 2. Снимаем префикс GSW1: если есть
  local body = text:gsub("^%s*GSW%d+:%s*", "")
  for idStr in body:gmatch("(%d+)") do
    local iid = tonumber(idStr)
    if iid and iid > 0 and iid < 10000000 and not seen[iid] then
      seen[iid] = true
      table.insert(out, iid)
    end
  end
  return out
end

-- Извлечение itemID и имени из WoW itemLink (при Shift+Click из сумки или чата)
function Sniper.ParseItemLink(link)
  if not link or type(link) ~= "string" then return nil, nil end
  local idStr = link:match("item:(%d+)")
  local iid = idStr and tonumber(idStr) or nil
  if not iid or iid <= 0 then return nil, nil end
  local name = link:match("%[(.-)%]")
  if (not name or name == "") and C_Item and C_Item.GetItemNameByID then
    local okN, nm = pcall(C_Item.GetItemNameByID, iid)
    if okN and nm then name = nm end
  end
  if (not name or name == "") and GetItemInfo then
    local okI, nm = pcall(GetItemInfo, iid)
    if okI and nm then name = nm end
  end
  return iid, name or ("Предмет #" .. tostring(iid))
end

-- Сбор торгуемых предметов из сумок игрока (исключая персональные/квестовые, если удаётся проверить)
function Sniper.GetBagItems()
  local map = {}
  local list = {}
  for bag = 0, (NUM_BAG_SLOTS or 4) do
    local slots = GetContainerNumSlotsSafe(bag) or 0
    for slot = 1, slots do
      local iid = GetContainerItemIDSafe(bag, slot)
      if iid and iid > 0 and not map[iid] then
        local skip = false
        if C_Container and C_Container.GetContainerItemInfo then
          local okI, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
          if okI and info and info.isBound then
            skip = true
          end
        end
        if not skip then
          local qty = (GetItemCountSafe and GetItemCountSafe(iid, false)) or 1
          local nm = nil
          if C_Item and C_Item.GetItemNameByID then
            local okN, n = pcall(C_Item.GetItemNameByID, iid)
            if okN and n and n ~= "" then nm = n end
          end
          if (not nm or nm == "") and GetItemInfo then
            local okG, n = pcall(GetItemInfo, iid)
            if okG and n and n ~= "" then nm = n end
          end
          map[iid] = true
          table.insert(list, {
            id = iid,
            name = nm or ("Предмет #" .. tostring(iid)),
            qty = qty,
          })
        end
      end
    end
  end
  table.sort(list, function(a, b) return (a.name or "") < (b.name or "") end)
  return list
end

-- Быстрый поиск предметов по строке (itemLink, числовой ID, каталог 445 товаров, сумки, кэш/вотчлист)
function Sniper.SearchItems(query, scannedData, bagScannedData, db)
  local results = {}
  if not query or query == "" then return results end

  -- 1. Проверка WoW itemLink
  local linkId, linkName = Sniper.ParseItemLink(query)
  if linkId then
    table.insert(results, { id = linkId, name = linkName, score = 100 })
    return results
  end

  -- 2. Проверка прямого числового itemID
  local clean = query:gsub("^%s+", ""):gsub("%s+$", "")
  local numId = tonumber(clean)
  if numId and numId > 0 and math.floor(numId) == numId then
    local nm = nil
    if C_Item and C_Item.GetItemNameByID then
      local okN, n = pcall(C_Item.GetItemNameByID, numId)
      if okN and n and n ~= "" then nm = n end
    end
    table.insert(results, { id = numId, name = nm or ("Предмет #" .. tostring(numId)), score = 100 })
    return results
  end

  local qNorm = NormText(clean)
  if #qNorm < 2 then return results end

  local seen = {}
  local function Consider(iid, name, itemRef)
    if not iid or iid <= 0 or seen[iid] or not name or name == "" then return end
    local nNorm = NormText(name)
    local pos = nNorm:find(qNorm, 1, true)
    if pos then
      seen[iid] = true
      local score = (nNorm == qNorm and 100) or (pos == 1 and 80) or 50
      table.insert(results, { id = iid, name = name, item = itemRef, score = score })
    end
  end

  -- 3. Каталог 445 товаров
  if NS.Catalog and NS.Catalog.Categories then
    for _, cat in ipairs(NS.Catalog.Categories) do
      for _, it in ipairs(cat.items or {}) do
        Consider(it.id, it.name, it)
      end
    end
  end

  -- 4. Сумки игрока (найдёт даже предметы вне каталога!)
  for _, bi in ipairs(Sniper.GetBagItems()) do
    Consider(bi.id, bi.name, nil)
  end

  -- 5. Кэш сканов и вотчлист
  for iid, entry in pairs(scannedData or {}) do
    if entry and entry.item then Consider(iid, entry.item.name, entry.item) end
  end
  for iid, entry in pairs(bagScannedData or {}) do
    if entry and entry.item then Consider(iid, entry.item.name, entry.item) end
  end
  if db and db.watchlist then
    for iid, rec in pairs(db.watchlist) do
      if type(rec) == "table" and rec.name then
        Consider(iid, rec.name, nil)
      end
    end
  end

  -- 6. Fallback на локальный кэш WoW по точному названию
  if #results == 0 and GetItemInfo then
    local okG, nm, link = pcall(GetItemInfo, clean)
    if okG and link then
      local gid, gname = Sniper.ParseItemLink(link)
      if gid then
        table.insert(results, { id = gid, name = gname or nm or clean, score = 90 })
      end
    end
  end

  table.sort(results, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    if #a.name ~= #b.name then return #a.name < #b.name end
    return a.id < b.id
  end)

  if #results > 14 then
    local trimmed = {}
    for i = 1, 14 do trimmed[i] = results[i] end
    return trimmed
  end
  return results
end

-- === Модальное окно Импорта / Экспорта вотчлиста (для обмена с сестрой и бэкапа) ===
local ioModal = nil

local function MakeModalBtn(parent, w, h, text, r, g, b)
  local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
  btn:SetSize(w, h)
  btn:SetBackdrop(BACKDROP_MODAL)
  btn:SetBackdropColor(r or 0.14, g or 0.18, b or 0.24, 1.0)
  btn:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
  btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  btn.label:SetPoint("CENTER")
  btn.label:SetText(text or "")
  btn:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0) end)
  btn:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0) end)
  return btn
end

function Sniper.OpenImportExportModal(db, onChanged)
  if not ioModal then
    local f = CreateFrame("Frame", "GapScannerSniperIOModal", UIParent, "BackdropTemplate")
    f:SetSize(520, 310)
    f:SetPoint("CENTER")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetBackdrop(BACKDROP_MODAL)
    f:SetBackdropColor(0.05, 0.08, 0.12, 0.98)
    f:SetBackdropBorderColor(0.95, 0.72, 0.15, 1.0)

    local hdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    hdr:SetPoint("TOPLEFT", 12, -10)
    hdr:SetText("|cffffd100Снайпер: Импорт / Экспорт списка|r  |cff94a3b8(скинь строку сестре!)|r")

    local xBtn = MakeModalBtn(f, 22, 20, "X", 0.45, 0.12, 0.14)
    xBtn:SetPoint("TOPRIGHT", -8, -8)
    xBtn:SetScript("OnClick", function() f:Hide() end)

    local info = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    info:SetPoint("TOPLEFT", 12, -32)
    info:SetPoint("TOPRIGHT", -12, -32)
    info:SetJustifyH("LEFT")
    info:SetText("|cff94a3b8Чтобы поделиться — нажми Ctrl+C. Чтобы загрузить чужой — вставь строку (Ctrl+V) и жми «Импорт».|r")

    local sc = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    sc:SetPoint("TOPLEFT", 12, -56)
    sc:SetPoint("BOTTOMRIGHT", -32, 74)

    local scBg = CreateFrame("Frame", nil, f, "BackdropTemplate")
    scBg:SetPoint("TOPLEFT", sc, "TOPLEFT", -2, 2)
    scBg:SetPoint("BOTTOMRIGHT", sc, "BOTTOMRIGHT", 22, -2)
    scBg:SetFrameLevel(f:GetFrameLevel() + 1)
    sc:SetFrameLevel(scBg:GetFrameLevel() + 1)
    scBg:SetBackdrop(BACKDROP_MODAL)
    scBg:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
    scBg:SetBackdropBorderColor(0.26, 0.34, 0.44, 1.0)

    local eb = CreateFrame("EditBox", nil, sc)
    eb:SetMultiLine(true)
    eb:SetWidth(468)
    eb:SetAutoFocus(false)
    eb:SetFontObject(GameFontHighlightSmall)
    eb:SetScript("OnEscapePressed", function() f:Hide() end)
    sc:SetScrollChild(eb)
    f.editBox = eb

    f.msgText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.msgText:SetPoint("BOTTOMLEFT", 12, 46)
    f.msgText:SetPoint("BOTTOMRIGHT", -12, 46)
    f.msgText:SetJustifyH("LEFT")

    local copyBtn = MakeModalBtn(f, 146, 26, "Выделить всё (Ctrl+C)", 0.14, 0.24, 0.34)
    copyBtn:SetPoint("BOTTOMLEFT", 12, 12)
    copyBtn:SetScript("OnClick", function()
      eb:SetFocus()
      eb:HighlightText()
      f.msgText:SetText("|cff38bdf8Строка выделена — нажми Ctrl+C и отправь в чат или мессенджер!|r")
    end)

    local addBtn = MakeModalBtn(f, 146, 26, "Импорт (добавить)", 0.08, 0.46, 0.30)
    addBtn:SetPoint("LEFT", copyBtn, "RIGHT", 8, 0)
    addBtn:SetScript("OnClick", function()
      local ids = Sniper.Decode(eb:GetText() or "")
      if #ids == 0 then
        f.msgText:SetText("|cffff6b6bНе найдено ни одного ID предмета в тексте!|r")
        return
      end
      local added = 0
      for _, iid in ipairs(ids) do
        if Sniper.Add(f._db, iid, nil, false) then
          added = added + 1
        end
      end
      f.msgText:SetText(string.format("|cff34d399Добавлено новых: %d (всего распознано: %d, в Снайпере: %d)!|r", added, #ids, Sniper.Count(f._db)))
      if f._onChanged then f._onChanged() end
    end)

    local repBtn = MakeModalBtn(f, 152, 26, "Импорт (заменить)", 0.50, 0.26, 0.10)
    repBtn:SetPoint("LEFT", addBtn, "RIGHT", 8, 0)
    repBtn:SetScript("OnClick", function()
      local ids = Sniper.Decode(eb:GetText() or "")
      if #ids == 0 then
        f.msgText:SetText("|cffff6b6bНе найдено ни одного ID предмета в тексте!|r")
        return
      end
      Sniper.Clear(f._db)
      for _, iid in ipairs(ids) do
        Sniper.Add(f._db, iid, nil, false)
      end
      f.msgText:SetText(string.format("|cff34d399Список заменён! Загружено товаров: %d.|r", #ids))
      if f._onChanged then f._onChanged() end
    end)

    ioModal = f
  end

  ioModal._db = db
  ioModal._onChanged = onChanged
  local code = Sniper.Encode(db)
  ioModal.editBox:SetText(code)
  ioModal.msgText:SetText(string.format("|cff94a3b8Сейчас в твоём Снайпере: %d товаров. Строка готова к Ctrl+C.|r", Sniper.Count(db)))
  ioModal:Show()
  ioModal.editBox:SetFocus()
  ioModal.editBox:HighlightText()
end

-- === Модальное окно «+ Из сумки» (клик по предмету добавляет/убирает из Снайпера) ===
local bagModal = nil
local bagModalRows = {}

function Sniper.OpenBagPickerModal(db, onChanged)
  if not bagModal then
    local f = CreateFrame("Frame", "GapScannerSniperBagModal", UIParent, "BackdropTemplate")
    f:SetSize(380, 400)
    f:SetPoint("CENTER")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetBackdrop(BACKDROP_MODAL)
    f:SetBackdropColor(0.05, 0.08, 0.12, 0.98)
    f:SetBackdropBorderColor(0.0, 0.85, 1.0, 1.0)

    local hdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    hdr:SetPoint("TOPLEFT", 12, -10)
    hdr:SetText("|cff00e5ffДобавить в Снайпер из сумки|r")

    local xBtn = MakeModalBtn(f, 22, 20, "X", 0.45, 0.12, 0.14)
    xBtn:SetPoint("TOPRIGHT", -8, -8)
    xBtn:SetScript("OnClick", function() f:Hide() end)

    local sc = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    sc:SetPoint("TOPLEFT", 10, -36)
    sc:SetPoint("BOTTOMRIGHT", -30, 44)
    f.scrollChild = CreateFrame("Frame", nil, sc)
    f.scrollChild:SetWidth(336)
    f.scrollChild:SetHeight(1)
    sc:SetScrollChild(f.scrollChild)

    local addAllBtn = MakeModalBtn(f, 180, 24, "Добавить всё из сумки", 0.08, 0.44, 0.30)
    addAllBtn:SetPoint("BOTTOMLEFT", 10, 10)
    addAllBtn:SetScript("OnClick", function()
      local items = Sniper.GetBagItems()
      for _, it in ipairs(items) do
        Sniper.Add(f._db, it.id, it.name, false)
      end
      if f._onChanged then f._onChanged() end
      Sniper.OpenBagPickerModal(f._db, f._onChanged)
    end)

    local closeBtn = MakeModalBtn(f, 90, 24, "Готово", 0.14, 0.20, 0.28)
    closeBtn:SetPoint("BOTTOMRIGHT", -10, 10)
    closeBtn:SetScript("OnClick", function() f:Hide() end)

    bagModal = f
  end

  bagModal._db = db
  bagModal._onChanged = onChanged
  local items = Sniper.GetBagItems()
  local rowH = 24
  bagModal.scrollChild:SetHeight(math.max(1, #items * rowH))

  for i = 1, math.max(#items, #bagModalRows) do
    local row = bagModalRows[i]
    local it = items[i]
    if it then
      if not row then
        row = CreateFrame("Button", nil, bagModal.scrollChild, "BackdropTemplate")
        row:SetHeight(rowH - 2)
        row:SetBackdrop(BACKDROP_MODAL)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(16, 16)
        row.icon:SetPoint("LEFT", 4, 0)
        row.txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.txt:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.txt:SetPoint("RIGHT", -74, 0)
        row.txt:SetJustifyH("LEFT")
        row.txt:SetWordWrap(false)
        row.tag = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.tag:SetPoint("RIGHT", -6, 0)
        row:SetScript("OnClick", function(self)
          if not self._item then return end
          if Sniper.Has(bagModal._db, self._item.id) then
            Sniper.Remove(bagModal._db, self._item.id)
          else
            Sniper.Add(bagModal._db, self._item.id, self._item.name, false)
          end
          if bagModal._onChanged then bagModal._onChanged() end
          Sniper.OpenBagPickerModal(bagModal._db, bagModal._onChanged)
        end)
        bagModalRows[i] = row
      end
      row._item = it
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", bagModal.scrollChild, "TOPLEFT", 0, -(i - 1) * rowH)
      row:SetPoint("TOPRIGHT", bagModal.scrollChild, "TOPRIGHT", -2, -(i - 1) * rowH)
      local icon = (GetItemIconSafe and GetItemIconSafe(it.id)) or 134400
      row.icon:SetTexture(icon)
      row.txt:SetText(string.format("%s (x%d)", it.name, it.qty or 1))
      if Sniper.Has(db, it.id) then
        row:SetBackdropColor(0.24, 0.20, 0.06, 0.95)
        row:SetBackdropBorderColor(0.95, 0.72, 0.15, 0.9)
        row.tag:SetText("|cffffd100[*] В списке|r")
      else
        row:SetBackdropColor(0.08, 0.11, 0.16, 0.92)
        row:SetBackdropBorderColor(0.18, 0.24, 0.32, 0.7)
        row.tag:SetText("|cff34d399+ Добавить|r")
      end
      row:Show()
    elseif row then
      row:Hide()
    end
  end

  bagModal:Show()
end

-- Проверенный список «Проверенные» (20 кормильцев v0.4 из статистики Forever-EU!)
Sniper.GOLDEN_ITEMS = {
  { id = 248682, name = "Перехваченный ящик: травы ученика",        cat = "crates" },
  { id = 7909,   name = "Аквамарин",                                cat = "ore" },
  { id = 248708, name = "Перехваченный ящик: ткани умельца",        cat = "crates" },
  { id = 8836,   name = "Слезы Артаса",                             cat = "herbs" },
  { id = 255645, name = "Набухшая ядовитая железа",                 cat = "parts_other" },
  { id = 248707, name = "Перехваченный ящик: детали подмастерья",   cat = "crates" },
  { id = 262889, name = "Запечатанное задание умельца",             cat = "food_buffs" },
  { id = 13443,  name = "Высшее зелье маны",                        cat = "consumables" },
  { id = 262888, name = "Запечатанное задание подмастерья",         cat = "food_buffs" },
  { id = 248702, name = "Перехваченный ящик: ткани ученика",        cat = "crates" },
  { id = 248711, name = "Перехваченный ящик: ткани искусника",      cat = "crates" },
  { id = 249426, name = "Уранинит",                                 cat = "ore" },
  { id = 248710, name = "Перехваченный ящик: детали умельца",       cat = "crates" },
  { id = 12820,  name = "Огненная вода Зимней Спячки",              cat = "consumables" },
  { id = 11078,  name = "Ключ от древнего сундука",                 cat = "parts_other" },
  { id = 248705, name = "Перехваченный ящик: ткани подмастерья",    cat = "crates" },
  { id = 248688, name = "Перехваченный ящик: текстиль подмастерья", cat = "crates" },
  { id = 248703, name = "Перехваченный ящик: слитки ученика",       cat = "crates" },
  { id = 248686, name = "Перехваченный ящик: травы подмастерья",    cat = "crates" },
  { id = 12803,  name = "Субстанция Жизни",                         cat = "enchant" },
}

-- Живой динамический ТОП-25: сам собирает 25 лучших товаров под ТЕКУЩИЙ рынок!
-- Учитывает: (1) твои реальные плюсовые сделки за 14д (минусовые и стоп-лист отсекает!),
-- (2) живой спрос сервера (spd, rate), (3) лёгкий залог 1c, (4) свежие дырки из скана,
-- (5) диверсификацию (не больше 10 ящиков и не больше 5 из другой категории).
function Sniper.BuildLiveTop25(db, scannedData, isFlatOneCopperFn, targetCount)
  if not db then return 0, {} end
  local cap = math.max(10, math.min(40, tonumber(targetCount) or tonumber(db.watchlistMax) or 25))
  local nowT = time()
  local since14d = nowT - 14 * 86400

  -- 1. Личная статистика по ledger за последние 14 дней (что кормит, а что минусит)
  local buyQ, buyTot, sellQ, sellNet, sellCnt, depLoss = {}, {}, {}, {}, {}, {}
  for _, e in ipairs(db.ledger or {}) do
    if type(e) == "table" and (tonumber(e.ts) or 0) >= since14d and e.id and e.id > 0 then
      local id = e.id
      local q = math.max(1, tonumber(e.qty) or 1)
      if e.t == "buy" then
        buyQ[id] = (buyQ[id] or 0) + q
        buyTot[id] = (buyTot[id] or 0) + (tonumber(e.total) or ((tonumber(e.price) or 0) * q))
      elseif e.t == "sell" or e.t == "sale" then
        sellQ[id] = (sellQ[id] or 0) + q
        sellNet[id] = (sellNet[id] or 0) + (tonumber(e.net) or tonumber(e.total) or ((tonumber(e.price) or 0) * q))
        sellCnt[id] = (sellCnt[id] or 0) + 1
      elseif e.t == "dep_loss" then
        depLoss[id] = (depLoss[id] or 0) + (tonumber(e.dep) or 0)
      end
    end
  end

  local myPnl = {}
  for id, sq in pairs(sellQ) do
    local bq = buyQ[id] or 0
    if bq > 0 and sq > 0 then
      local matched = math.min(bq, sq)
      local avgB = (buyTot[id] or 0) / bq
      local avgS = (sellNet[id] or 0) / sq
      myPnl[id] = math.floor((avgS - avgB) * matched - (depLoss[id] or 0) + 0.5)
    end
  end

  -- 2. Оцениваем все товары каталога
  local cands = {}
  local seen = {}
  if NS.Catalog and NS.Catalog.Categories then
    for _, cat in ipairs(NS.Catalog.Categories) do
      for _, it in ipairs(cat.items or {}) do
        if it and it.id and it.id > 0 and not seen[it.id] then
          seen[it.id] = true
          local iid = it.id
          local stopped = (NS.RiskGuard and NS.RiskGuard.IsStopped) and NS.RiskGuard.IsStopped(db, iid) or false
          local pnl = myPnl[iid]
          local ref = tonumber(it.ref) or 0
          local spd = tonumber(it.spd) or 0
          local rate = tonumber(it.rate) or 0
          local isFlat = (isFlatOneCopperFn and isFlatOneCopperFn(iid)) or (cat.key == "crates")

          -- Отсекаем стоп-лист, минусовые за 14д, копеечный мусор (<2.5s), дорогие медленные (>1g при rate<55) и тухлые
          local badLoss = (pnl ~= nil and pnl < -1500)
          local tooCheap = (ref > 0 and ref < 250)
          local riskyExpensive = (ref > 10000 and rate < 55 and not isFlat)
          local tooSlow = (not isFlat) and (rate > 0 and rate < 40 and spd < 120) and (not pnl or pnl <= 0)

          if (not stopped) and (not badLoss) and (not tooCheap) and (not riskyExpensive) and (not tooSlow) then
            local score = (rate * 2.5) + math.min(spd, 2000) * 0.08
            if isFlat then
              score = score + 95
            end
            if cat.key == "ore" or cat.key == "herbs" or cat.key == "consumables" or cat.key == "crates" then
              score = score + 35
            end
            -- Бонус за личный профит за 14 дней
            if pnl and pnl > 0 then
              score = score + 110 + math.min(350, pnl / 150)
              score = score + math.min(60, (sellCnt[iid] or 0) * 12)
            end
            -- Бонус, если прямо сейчас в последнем скане есть свежая дырка
            if scannedData and scannedData[iid] and scannedData[iid].levels and #(scannedData[iid].levels) >= 2 then
              local lv1 = scannedData[iid].levels[1]
              local lv2 = scannedData[iid].levels[2]
              if lv1 and lv2 and lv1.price > 0 and lv2.price > lv1.price then
                local netStep = math.floor(lv2.price * 0.95) - lv1.price
                if netStep >= 300 then
                  score = score + 120 + math.min(120, netStep / 50)
                end
              end
            end
            table.insert(cands, {
              id = iid,
              name = it.name or ("Предмет #" .. tostring(iid)),
              cat = cat.key or "other",
              score = score,
              pnl = pnl or 0,
            })
          end
        end
      end
    end
  end

  table.sort(cands, function(a, b) return a.score > b.score end)

  -- 3. Отбираем ровно cap (25) с диверсификацией по категориям
  db.watchlist = {}
  local catCounts = {}
  local picked = {}
  for _, c in ipairs(cands) do
    if #picked >= cap then break end
    local catMax = (c.cat == "crates") and 10 or 5
    local cc = catCounts[c.cat] or 0
    if cc < catMax then
      catCounts[c.cat] = cc + 1
      db.watchlist[c.id] = {
        name = c.name,
        cat = c.cat,
        addedAt = nowT,
        buys = 0,
        source = "live_top",
      }
      table.insert(picked, c)
    end
  end
  -- Если из-за лимитов категорий недобрали до cap — добираем следующими лучшими
  if #picked < cap then
    for _, c in ipairs(cands) do
      if #picked >= cap then break end
      if not db.watchlist[c.id] then
        db.watchlist[c.id] = {
          name = c.name,
          cat = c.cat,
          addedAt = nowT,
          buys = 0,
          source = "live_top",
        }
        table.insert(picked, c)
      end
    end
  end
  -- Резерв на случай пустого каталога
  if #picked == 0 then
    return Sniper.ApplyGoldenPreset(db), {}
  end
  return #picked, picked
end

-- Сбрасывает список «Скальпинга» в чистый список «Проверенные» (20)
function Sniper.ApplyGoldenPreset(db)
  if not db then return 0 end
  db.watchlist = {}
  local nowT = time()
  for _, it in ipairs(Sniper.GOLDEN_ITEMS) do
    db.watchlist[it.id] = {
      name = it.name,
      cat = it.cat,
      addedAt = nowT,
      buys = 0,
      source = "golden",
    }
  end
  return #Sniper.GOLDEN_ITEMS
end

-- S2: Авто-добавление после полного скана: топ 3–5 за день при условиях:
-- дырка найдена, rate >= 60, категория из safeCategories, оборот <= 8ч, не в стоп-листе, потолок db.watchlistMax (25..40)
function Sniper.MergeFromScan(db, deals, maxTotal, maxPerCat, isManualClick)
  if not db or type(deals) ~= "table" or #deals == 0 then return 0, Sniper.Count(db) end
  db.watchlist = db.watchlist or {}
  local capTotal = maxTotal or (tonumber(db.watchlistMax) or 25)
  local capCat = maxPerCat or 6
  local safeSet = db.safeCategories or { crates = true, ore = true, consumables = true, herbs = true }

  -- Дневной лимит авто-добавлений (до 5 в торговые сутки с 04:00)
  local dayKey = (NS.RiskGuard and NS.RiskGuard.GetTradingDayKey) and NS.RiskGuard.GetTradingDayKey() or date("%Y-%m-%d")
  if db.scalpAutoAddDay ~= dayKey then
    db.scalpAutoAddDay = dayKey
    db.scalpAutoAddCount = 0
  end
  local dayRemain = isManualClick and 5 or math.max(0, 5 - (tonumber(db.scalpAutoAddCount) or 0))
  if dayRemain <= 0 then
    return 0, Sniper.Count(db)
  end

  local cands = {}
  for _, d in ipairs(deals) do
    if d and d.item and d.item.id and d.item.id > 0 and (not d.isHigh) and (d.profitPerUnit or 0) >= 300 then
      local iid = d.item.id
      local c = d.item.cat or "other"
      local spd = tonumber(d.item.spd) or 0
      local rate = tonumber(d.item.rate) or 0
      local stopped = (NS.RiskGuard and NS.RiskGuard.IsStopped) and NS.RiskGuard.IsStopped(db, iid) or false
      local inSafe = safeSet[c] and true or false
      local fast8h = (spd <= 0) or ((d.buyQty or 1) <= math.max(1, math.floor(spd / 3.0)))
      if (not stopped) and inSafe and rate >= 60 and fast8h then
        local score = (d.profitPerUnit or 0) * (1 + math.min(5, spd / 1000)) * (rate / 50)
        if d.isLow then score = score * 1.25 end
        if c == "crates" then score = score * 1.15 end
        table.insert(cands, { deal = d, score = score })
      end
    end
  end
  if #cands == 0 then return 0, Sniper.Count(db) end
  table.sort(cands, function(a, b) return a.score > b.score end)

  local catCount = {}
  for iid, raw in pairs(db.watchlist) do
    if raw and type(iid) == "number" and iid > 0 then
      local c = (type(raw) == "table" and raw.cat) or "other"
      catCount[c] = (catCount[c] or 0) + 1
    end
  end

  local added = 0
  local nowT = time()
  for _, row in ipairs(cands) do
    if added >= dayRemain then break end
    local d = row.deal
    local iid = d.item.id
    local c = d.item.cat or "other"
    if not db.watchlist[iid] then
      if (catCount[c] or 0) < capCat then
        if Sniper.Count(db) >= capTotal then
          local oldestId, oldestTs = nil, nil
          for wid, wrec in pairs(db.watchlist) do
            if type(wrec) == "table" and wrec.source == "scan" then
              local ts = tonumber(wrec.addedAt) or 0
              if (not oldestTs) or ts < oldestTs then
                oldestId, oldestTs = wid, ts
              end
            end
          end
          if oldestId then
            local oldCat = (type(db.watchlist[oldestId]) == "table" and db.watchlist[oldestId].cat) or "other"
            db.watchlist[oldestId] = nil
            catCount[oldCat] = math.max(0, (catCount[oldCat] or 1) - 1)
          else
            break
          end
        end

        db.watchlist[iid] = {
          name = d.item.name or ("#" .. tostring(iid)),
          cat = c,
          addedAt = nowT,
          buys = 0,
          source = "scan",
        }
        catCount[c] = (catCount[c] or 0) + 1
        added = added + 1
        if not isManualClick then
          db.scalpAutoAddCount = (tonumber(db.scalpAutoAddCount) or 0) + 1
        end
      end
    end
  end

  return added, Sniper.Count(db)
end

function Sniper.HideModals()
  if ioModal then ioModal:Hide() end
  if bagModal then bagModal:Hide() end
end
