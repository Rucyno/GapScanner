local ADDON_NAME, NS = ...

local Charts = {}
NS.Charts = Charts

local BACKDROP_CHART = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

local function FormatAxisMoney(copper)
  if not copper or math.abs(copper) < 1 then return "0" end
  local sign = copper < 0 and "-" or "+"
  local v = math.abs(copper)
  if v >= 10000 then
    return string.format("%s%.1fg", sign, v / 10000)
  elseif v >= 100 then
    return string.format("%s%ds", sign, math.floor(v / 100 + 0.5))
  else
    return string.format("%s%dc", sign, math.floor(v + 0.5))
  end
end

local function CreateMiniBtn(parent, w, h, label, onClick)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, h)
  b:SetBackdrop(BACKDROP_CHART)
  b:SetBackdropColor(0.10, 0.14, 0.20, 1.0)
  b:SetBackdropBorderColor(0.24, 0.32, 0.42, 1.0)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.label:SetPoint("CENTER", 0, 0)
  b.label:SetText(label)
  b:SetScript("OnClick", onClick)
  return b
end

function Charts.CreateBarChart(parent, width, height, onChangeFn)
  local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  f:SetSize(width, height)
  f:SetBackdrop(BACKDROP_CHART)
  f:SetBackdropColor(0.03, 0.05, 0.08, 0.96)
  f:SetBackdropBorderColor(0.18, 0.26, 0.36, 1.0)

  f.chartMode = "hours" -- "hours" | "days" | "weeks" | "months"
  f.seriesMode = "flip" -- "flip" | "all"
  f.modeBtns = {}
  f.seriesBtns = {}
  f.barPool = {}

  local function UpdateBtnVisuals()
    for m, btn in pairs(f.modeBtns) do
      if f.chartMode == m then
        btn:SetBackdropColor(0.32, 0.20, 0.48, 1.0)
        btn:SetBackdropBorderColor(0.0, 0.90, 1.0, 1.0)
      else
        btn:SetBackdropColor(0.10, 0.13, 0.18, 1.0)
        btn:SetBackdropBorderColor(0.22, 0.30, 0.40, 1.0)
      end
    end
    for s, btn in pairs(f.seriesBtns) do
      if f.seriesMode == s then
        btn:SetBackdropColor(0.0, 0.40, 0.50, 1.0)
        btn:SetBackdropBorderColor(0.0, 0.90, 1.0, 1.0)
      else
        btn:SetBackdropColor(0.10, 0.13, 0.18, 1.0)
        btn:SetBackdropBorderColor(0.22, 0.30, 0.40, 1.0)
      end
    end
  end

  local modeDefs = {
    { key = "hours",  lbl = "Часы", w = 42 },
    { key = "days",   lbl = "Дни",  w = 36 },
    { key = "weeks",  lbl = "Нед",  w = 36 },
    { key = "months", lbl = "Мес",  w = 36 },
  }
  local mx = 6
  for _, md in ipairs(modeDefs) do
    local mb = CreateMiniBtn(f, md.w, 18, md.lbl, function()
      f.chartMode = md.key
      UpdateBtnVisuals()
      if onChangeFn then onChangeFn(f.chartMode, f.seriesMode) end
    end)
    mb:SetPoint("TOPLEFT", f, "TOPLEFT", mx, -5)
    f.modeBtns[md.key] = mb
    mx = mx + md.w + 3
  end

  local bAll = CreateMiniBtn(f, 36, 18, "Всё", function()
    f.seriesMode = "all"
    UpdateBtnVisuals()
    if onChangeFn then onChangeFn(f.chartMode, f.seriesMode) end
  end)
  bAll:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -5)
  f.seriesBtns["all"] = bAll

  local bFlip = CreateMiniBtn(f, 44, 18, "Флип", function()
    f.seriesMode = "flip"
    UpdateBtnVisuals()
    if onChangeFn then onChangeFn(f.chartMode, f.seriesMode) end
  end)
  bFlip:SetPoint("RIGHT", bAll, "LEFT", -3, 0)
  f.seriesBtns["flip"] = bFlip

  UpdateBtnVisuals()

  -- Область самого графика
  local plot = CreateFrame("Frame", nil, f)
  plot:SetPoint("TOPLEFT", f, "TOPLEFT", 40, -28)
  plot:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 18)
  f.plot = plot

  -- Горизонтальная нулевая ось и подписи шкалы
  f.zeroLine = plot:CreateTexture(nil, "ARTWORK")
  f.zeroLine:SetHeight(1)
  f.zeroLine:SetColorTexture(0.35, 0.45, 0.58, 0.8)

  f.maxLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.maxLbl:SetPoint("TOPRIGHT", plot, "TOPLEFT", -4, 2)
  f.maxLbl:SetTextColor(0.35, 0.85, 0.60)
  f.maxLbl:SetText("")

  f.minLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.minLbl:SetPoint("BOTTOMRIGHT", plot, "BOTTOMLEFT", -4, -2)
  f.minLbl:SetTextColor(0.95, 0.45, 0.45)
  f.minLbl:SetText("")

  f.emptyLbl = plot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  f.emptyLbl:SetPoint("CENTER", plot, "CENTER", 0, 0)
  f.emptyLbl:SetTextColor(0.55, 0.65, 0.75)
  f.emptyLbl:SetText("Пока нет сделок за этот период")
  f.emptyLbl:Hide()

  function f:Render(buckets)
    buckets = buckets or {}
    local n = #buckets
    local plotW = math.max(120, math.floor(plot:GetWidth() or (width - 48)))
    local plotH = math.max(60, math.floor(plot:GetHeight() or (height - 46)))

    -- Находим диапазон значений (макс плюс и макс минус)
    local maxPos = 0
    local maxNeg = 0
    local anyData = false
    for i = 1, n do
      local b = buckets[i]
      local val = (self.seriesMode == "all") and ((b.flipNet or 0) + (b.farmTotal or 0)) or (b.flipNet or 0)
      if val > maxPos then maxPos = val end
      if val < maxNeg then maxNeg = val end
      if val ~= 0 or (b.dealsCount or 0) > 0 then anyData = true end
    end

    if not anyData or (maxPos == 0 and maxNeg == 0) then
      self.emptyLbl:Show()
      self.maxLbl:SetText("")
      self.minLbl:SetText("")
      self.zeroLine:ClearAllPoints()
      self.zeroLine:SetPoint("LEFT", plot, "LEFT", 0, 0)
      self.zeroLine:SetPoint("RIGHT", plot, "RIGHT", 0, 0)
      for _, bar in ipairs(self.barPool) do
        bar:Hide()
      end
      return
    end
    self.emptyLbl:Hide()

    local spanPos = math.max(100, maxPos)
    local spanNeg = math.abs(maxNeg)
    -- Если минусов нет, опускаем нулевую ось в самый низ, чтобы плюсовые столбики были выше и нагляднее!
    local zeroFromBottom
    if spanNeg <= 0 then
      zeroFromBottom = 2
      self.maxLbl:SetText(FormatAxisMoney(maxPos))
      self.minLbl:SetText("0")
    else
      local totalSpan = spanPos + spanNeg
      zeroFromBottom = math.max(14, math.min(plotH - 14, math.floor(plotH * (spanNeg / totalSpan))))
      self.maxLbl:SetText(FormatAxisMoney(maxPos))
      self.minLbl:SetText(FormatAxisMoney(maxNeg))
    end

    self.zeroLine:ClearAllPoints()
    self.zeroLine:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 0, zeroFromBottom)
    self.zeroLine:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", 0, zeroFromBottom)

    local slotW = plotW / math.max(1, n)
    local barW = math.max(6, math.min(26, math.floor(slotW - 4)))
    local posSpace = math.max(8, plotH - zeroFromBottom - 4)
    local negSpace = math.max(8, zeroFromBottom - 4)

    for i = 1, math.max(n, #self.barPool) do
      local col = self.barPool[i]
      local b = buckets[i]
      if b then
        if not col then
          col = CreateFrame("Button", nil, plot)
          col.hoverBg = col:CreateTexture(nil, "BACKGROUND")
          col.hoverBg:SetAllPoints()
          col.hoverBg:SetColorTexture(1, 1, 1, 0.0)

          col.bar = col:CreateTexture(nil, "ARTWORK")
          col.lbl = col:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
          col.lbl:SetPoint("TOP", col, "BOTTOM", 0, -2)
          col.lbl:SetTextColor(0.62, 0.72, 0.82)

          col:SetScript("OnEnter", function(self)
            self.hoverBg:SetColorTexture(0.0, 0.85, 1.0, 0.14)
            local bd = self.bucket
            if not bd then return end
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(bd.title or bd.label or "", 0.0, 0.9, 1.0)
            GameTooltip:AddDoubleLine("Сделок:", tostring(bd.dealsCount or 0), 0.85, 0.85, 0.85, 1, 1, 1)
            local fn = bd.flipNet or 0
            GameTooltip:AddDoubleLine(
              "Флипы (чистыми):",
              (fn >= 0 and "+" or "-") .. NS.FormatMoneyPlain(math.abs(fn)),
              0.85, 0.85, 0.85,
              fn >= 0 and 0.2 or 1.0, fn >= 0 and 0.95 or 0.4, fn >= 0 and 0.55 or 0.4
            )
            if (bd.farmTotal or 0) > 0 then
              GameTooltip:AddDoubleLine("Фарм и дроп:", "+" .. NS.FormatMoneyPlain(bd.farmTotal), 0.85, 0.85, 0.85, 0.22, 0.75, 0.98)
            end
            if (bd.burnedDep or 0) > 0 then
              GameTooltip:AddDoubleLine("Сгорело депозитов:", "-" .. NS.FormatMoneyPlain(bd.burnedDep), 0.85, 0.85, 0.85, 1.0, 0.55, 0.35)
            end
            local tot = fn + (bd.farmTotal or 0)
            GameTooltip:AddDoubleLine(
              "Общий итог:",
              (tot >= 0 and "+" or "-") .. NS.FormatMoneyPlain(math.abs(tot)),
              1, 1, 1,
              tot >= 0 and 0.3 or 1.0, tot >= 0 and 0.95 or 0.4, tot >= 0 and 0.6 or 0.4
            )
            GameTooltip:Show()
          end)
          col:SetScript("OnLeave", function(self)
            self.hoverBg:SetColorTexture(1, 1, 1, 0.0)
            GameTooltip:Hide()
          end)
          self.barPool[i] = col
        end

        col.bucket = b
        local cx = math.floor((i - 0.5) * slotW)
        col:ClearAllPoints()
        col:SetPoint("BOTTOM", plot, "BOTTOMLEFT", cx, 0)
        col:SetSize(math.max(barW + 2, math.floor(slotW)), plotH)

        -- Показываем каждую подпись если <= 9 бакетов, или через одну при 12–14, чтобы подписи не слипались!
        if n <= 9 or (i % 2 == 1) or (i == n) then
          col.lbl:SetText(b.label or "")
        else
          col.lbl:SetText("")
        end

        local val = (self.seriesMode == "all") and ((b.flipNet or 0) + (b.farmTotal or 0)) or (b.flipNet or 0)
        col.bar:ClearAllPoints()
        if val > 0 then
          local h = math.max(3, math.floor((val / spanPos) * posSpace))
          col.bar:SetSize(barW, h)
          col.bar:SetPoint("BOTTOM", col, "BOTTOM", 0, zeroFromBottom + 1)
          if self.seriesMode == "all" and (b.farmTotal or 0) > (b.flipNet or 0) then
            col.bar:SetColorTexture(0.22, 0.74, 0.96, 0.92) -- голубой (преобладает фарм)
          else
            col.bar:SetColorTexture(0.20, 0.84, 0.54, 0.92) -- сочный зелёный (плюс!)
          end
          col.bar:Show()
        elseif val < 0 then
          local h = math.max(3, math.floor((math.abs(val) / math.max(1, spanNeg)) * negSpace))
          col.bar:SetSize(barW, h)
          col.bar:SetPoint("TOP", col, "BOTTOM", 0, zeroFromBottom)
          col.bar:SetColorTexture(0.92, 0.32, 0.34, 0.92) -- красный (минус!)
          col.bar:Show()
        else
          col.bar:SetSize(barW, 1)
          col.bar:SetPoint("BOTTOM", col, "BOTTOM", 0, zeroFromBottom + 1)
          col.bar:SetColorTexture(0.25, 0.32, 0.42, 0.45)
          col.bar:Show()
        end
        col:Show()
      elseif col then
        col:Hide()
      end
    end
  end

  return f
end
