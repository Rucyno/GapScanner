local ADDON_NAME, NS = ...

local Calc = {}
NS.Calculator = Calc

local BACKDROP_CALC = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 },
}

local calcFrame = nil
local exprText = nil
local displayText = nil
local dbRef = nil

local state = {
  current = "0",
  stored = nil,
  op = nil,
  resetNext = false,
  errorState = false,
}

local function FormatNum(n)
  if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
    return "Ошибка"
  end
  if math.abs(n) < 1e-10 then
    return "0"
  end
  -- Убираем лишние нули после запятой, до 4 знаков после точки
  local s = string.format("%.4f", n)
  s = s:gsub("(%..-)0+$", "%1"):gsub("%.$", "")
  if s == "-0" then s = "0" end
  return s
end

local function OpSymbol(op)
  if op == "*" then return "×" end
  if op == "/" then return "÷" end
  if op == "-" then return "−" end
  return op or ""
end

local function UpdateDisplay()
  if not displayText then return end
  displayText:SetText(state.current)
  if state.stored ~= nil and state.op then
    exprText:SetText(string.format("%s %s", FormatNum(state.stored), OpSymbol(state.op)))
  else
    exprText:SetText("")
  end
end

local function ClearAll()
  state.current = "0"
  state.stored = nil
  state.op = nil
  state.resetNext = false
  state.errorState = false
  UpdateDisplay()
end

local function ApplyOperation(a, b, op)
  if op == "+" then return a + b end
  if op == "-" then return a - b end
  if op == "*" then return a * b end
  if op == "/" then
    if b == 0 then return nil end
    return a / b
  end
  return b
end

local function PressDigit(d)
  if state.errorState then
    ClearAll()
  end
  if state.resetNext then
    state.current = (d == ".") and "0." or d
    state.resetNext = false
  else
    if d == "." then
      if not state.current:find(".", 1, true) then
        state.current = state.current .. "."
      end
    else
      if state.current == "0" then
        state.current = d
      elseif #state.current < 14 then
        state.current = state.current .. d
      end
    end
  end
  UpdateDisplay()
end

local function PressBackspace()
  if state.errorState or state.resetNext then
    ClearAll()
    return
  end
  if #state.current <= 1 or (#state.current == 2 and state.current:sub(1, 1) == "-") then
    state.current = "0"
  else
    state.current = state.current:sub(1, -2)
  end
  UpdateDisplay()
end

local function PressPercent()
  if state.errorState then return end
  local cur = tonumber(state.current) or 0
  local val
  if state.stored ~= nil and (state.op == "+" or state.op == "-") then
    -- Например: 100 - 5 % -> 5 (а потом "=" даст 95!)
    val = state.stored * (cur / 100)
  else
    -- Например: 200 * 5 % -> 0.05 (а "=" даст 10), либо просто 50 % -> 0.5
    val = cur / 100
  end
  state.current = FormatNum(val)
  state.resetNext = true
  UpdateDisplay()
end

local function PressOperator(nextOp)
  if state.errorState then
    ClearAll()
    return
  end
  local cur = tonumber(state.current) or 0
  if state.stored ~= nil and state.op and not state.resetNext then
    local res = ApplyOperation(state.stored, cur, state.op)
    if res == nil then
      state.current = "На 0 нельзя"
      state.stored = nil
      state.op = nil
      state.errorState = true
      UpdateDisplay()
      return
    end
    state.stored = res
    state.current = FormatNum(res)
  else
    state.stored = cur
  end
  state.op = nextOp
  state.resetNext = true
  UpdateDisplay()
end

local function PressEquals()
  if state.errorState then
    ClearAll()
    return
  end
  if state.stored == nil or not state.op then
    UpdateDisplay()
    return
  end
  local cur = tonumber(state.current) or 0
  local a = state.stored
  local op = state.op
  local res = ApplyOperation(a, cur, op)
  if res == nil then
    state.current = "На 0 нельзя"
    state.stored = nil
    state.op = nil
    state.errorState = true
    UpdateDisplay()
    return
  end
  local exprStr = string.format("%s %s %s =", FormatNum(a), OpSymbol(op), FormatNum(cur))
  state.current = FormatNum(res)
  state.stored = nil
  state.op = nil
  state.resetNext = true
  if displayText then displayText:SetText(state.current) end
  if exprText then exprText:SetText(exprStr) end
end

local function SaveCalcPosition()
  if not calcFrame then return end
  local db = dbRef or GapScannerDB
  if type(db) ~= "table" then return end
  local point, _, relPoint, x, y = calcFrame:GetPoint(1)
  if point and x and y then
    db.calcPos = {
      point = point,
      relPoint = relPoint or point,
      x = math.floor(x + 0.5),
      y = math.floor(y + 0.5),
    }
  end
end

local function RestoreCalcPosition(anchorFrame)
  if not calcFrame then return end
  calcFrame:ClearAllPoints()
  local db = dbRef or GapScannerDB
  local pos = (type(db) == "table") and db.calcPos or nil
  if type(pos) == "table" and pos.point and pos.x and pos.y then
    calcFrame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x, pos.y)
  elseif anchorFrame then
    calcFrame:SetPoint("TOPRIGHT", anchorFrame, "TOPLEFT", -10, 0)
  else
    calcFrame:SetPoint("CENTER", 0, 0)
  end
end

local function CreateCalcButton(parent, w, h, label, r, g, b, onClick)
  local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
  btn:SetSize(w, h)
  btn:SetBackdrop(BACKDROP_CALC)
  btn:SetBackdropColor(r, g, b, 1.0)
  btn:SetBackdropBorderColor(0.24, 0.32, 0.42, 1.0)

  local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetPoint("CENTER", 0, 0)
  fs:SetText(label)
  btn.label = fs

  btn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
    self:SetBackdropColor(math.min(1, r + 0.08), math.min(1, g + 0.08), math.min(1, b + 0.08), 1.0)
  end)
  btn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.24, 0.32, 0.42, 1.0)
    self:SetBackdropColor(r, g, b, 1.0)
  end)
  btn:SetScript("OnClick", onClick)
  return btn
end

-- Ввод с клавиатуры (обычные цифры + NumPad + знаки + Enter + Backspace + Delete + Esc)
-- Не мешает чату и полям ввода цены/кол-ва (если фокус в EditBox — сразу пропускает клавиши туда!)
local KEY_TO_DIGIT = {
  ["0"] = "0", ["1"] = "1", ["2"] = "2", ["3"] = "3", ["4"] = "4",
  ["5"] = "5", ["6"] = "6", ["7"] = "7", ["8"] = "8", ["9"] = "9",
  ["NUMPAD0"] = "0", ["NUMPAD1"] = "1", ["NUMPAD2"] = "2", ["NUMPAD3"] = "3", ["NUMPAD4"] = "4",
  ["NUMPAD5"] = "5", ["NUMPAD6"] = "6", ["NUMPAD7"] = "7", ["NUMPAD8"] = "8", ["NUMPAD9"] = "9",
  ["."] = ".", [","] = ".", ["NUMPADDECIMAL"] = ".",
}

local function OnCalcKeyDown(self, key)
  if GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus() then
    if self.SetPropagateKeyboardInput then self:SetPropagateKeyboardInput(true) end
    return
  end

  local handled = true
  local shift = IsShiftKeyDown and IsShiftKeyDown() or false

  if key == "5" and shift then
    PressPercent()
  elseif key == "8" and shift then
    PressOperator("*")
  elseif key == "=" and shift then
    PressOperator("+")
  elseif KEY_TO_DIGIT[key] then
    PressDigit(KEY_TO_DIGIT[key])
  elseif key == "NUMPADPLUS" or key == "+" then
    PressOperator("+")
  elseif key == "NUMPADMINUS" or key == "-" then
    PressOperator("-")
  elseif key == "NUMPADMULTIPLY" or key == "*" then
    PressOperator("*")
  elseif key == "NUMPADDIVIDE" or key == "/" then
    PressOperator("/")
  elseif key == "ENTER" or key == "NUMPADENTER" or key == "=" then
    PressEquals()
  elseif key == "BACKSPACE" then
    PressBackspace()
  elseif key == "DELETE" or key == "C" then
    ClearAll()
  elseif key == "ESCAPE" then
    self:Hide()
  else
    handled = false
  end

  if self.SetPropagateKeyboardInput then
    self:SetPropagateKeyboardInput(not handled)
  end
end

local function BuildCalculatorUI(anchorFrame)
  if calcFrame then return end

  calcFrame = CreateFrame("Frame", "GapScannerCalculatorFrame", UIParent, "BackdropTemplate")
  calcFrame:SetSize(230, 294)
  RestoreCalcPosition(anchorFrame)
  calcFrame:SetFrameStrata("DIALOG")
  calcFrame:SetBackdrop(BACKDROP_CALC)
  calcFrame:SetBackdropColor(0.05, 0.07, 0.11, 0.98)
  calcFrame:SetBackdropBorderColor(0.0, 0.78, 0.92, 1.0)
  calcFrame:SetMovable(true)
  calcFrame:SetUserPlaced(true)
  calcFrame:EnableMouse(true)
  calcFrame:EnableKeyboard(true)
  calcFrame:RegisterForDrag("LeftButton")
  calcFrame:SetScript("OnDragStart", function(self) self:StartMoving() end)
  calcFrame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SaveCalcPosition()
  end)
  calcFrame:SetScript("OnKeyDown", OnCalcKeyDown)
  calcFrame:SetClampedToScreen(true)

  -- Явная перетаскиваемая шапка (можно тянуть за всю верхнюю полоску!)
  local dragBar = CreateFrame("Frame", nil, calcFrame)
  dragBar:SetPoint("TOPLEFT", 1, -1)
  dragBar:SetPoint("TOPRIGHT", -26, -1)
  dragBar:SetHeight(26)
  dragBar:EnableMouse(true)
  dragBar:RegisterForDrag("LeftButton")
  dragBar:SetScript("OnDragStart", function() calcFrame:StartMoving() end)
  dragBar:SetScript("OnDragStop", function()
    calcFrame:StopMovingOrSizing()
    SaveCalcPosition()
  end)

  local hdr = calcFrame:CreateTexture(nil, "BACKGROUND")
  hdr:SetPoint("TOPLEFT", 1, -1)
  hdr:SetPoint("TOPRIGHT", -1, -1)
  hdr:SetHeight(26)
  hdr:SetColorTexture(0.08, 0.12, 0.18, 1.0)

  local title = dragBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  title:SetPoint("LEFT", dragBar, "LEFT", 10, 0)
  title:SetText("|cff00e5ffКалькулятор|r |cff64748b(тяни / NumPad)|r")

  local closeBtn = CreateCalcButton(calcFrame, 20, 20, "X", 0.35, 0.12, 0.12, function()
    calcFrame:Hide()
  end)
  closeBtn:SetPoint("RIGHT", hdr, "RIGHT", -4, 0)

  -- Экран вывода (тоже можно перетаскивать за экран!)
  local screen = CreateFrame("Frame", nil, calcFrame, "BackdropTemplate")
  screen:SetPoint("TOPLEFT", 10, -34)
  screen:SetPoint("TOPRIGHT", -10, -34)
  screen:SetHeight(52)
  screen:SetBackdrop(BACKDROP_CALC)
  screen:SetBackdropColor(0.03, 0.04, 0.07, 1.0)
  screen:SetBackdropBorderColor(0.18, 0.26, 0.36, 1.0)
  screen:EnableMouse(true)
  screen:RegisterForDrag("LeftButton")
  screen:SetScript("OnDragStart", function() calcFrame:StartMoving() end)
  screen:SetScript("OnDragStop", function()
    calcFrame:StopMovingOrSizing()
    SaveCalcPosition()
  end)

  exprText = screen:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  exprText:SetPoint("TOPRIGHT", -8, -5)
  exprText:SetPoint("TOPLEFT", 8, -5)
  exprText:SetJustifyH("RIGHT")
  exprText:SetTextColor(0.58, 0.68, 0.78)
  exprText:SetWordWrap(false)

  displayText = screen:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  displayText:SetPoint("BOTTOMRIGHT", -8, 6)
  displayText:SetPoint("BOTTOMLEFT", 8, 6)
  displayText:SetJustifyH("RIGHT")
  displayText:SetWordWrap(false)

  -- Сетка кнопок 4x5 (обыкновенный удобный калькулятор)
  local startX = 10
  local startY = -94
  local bw = 48
  local bh = 34
  local gap = 6

  local rows = {
    {
      { lbl = "C",  r = 0.34, g = 0.15, b = 0.16, fn = ClearAll },
      { lbl = "<-", r = 0.16, g = 0.20, b = 0.28, fn = PressBackspace },
      { lbl = "%",  r = 0.14, g = 0.24, b = 0.34, fn = PressPercent },
      { lbl = "/",  r = 0.12, g = 0.28, b = 0.40, fn = function() PressOperator("/") end },
    },
    {
      { lbl = "7",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("7") end },
      { lbl = "8",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("8") end },
      { lbl = "9",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("9") end },
      { lbl = "*",  r = 0.12, g = 0.28, b = 0.40, fn = function() PressOperator("*") end },
    },
    {
      { lbl = "4",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("4") end },
      { lbl = "5",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("5") end },
      { lbl = "6",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("6") end },
      { lbl = "-",  r = 0.12, g = 0.28, b = 0.40, fn = function() PressOperator("-") end },
    },
    {
      { lbl = "1",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("1") end },
      { lbl = "2",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("2") end },
      { lbl = "3",  r = 0.10, g = 0.13, b = 0.18, fn = function() PressDigit("3") end },
      { lbl = "+",  r = 0.12, g = 0.28, b = 0.40, fn = function() PressOperator("+") end },
    },
  }

  for rIdx, row in ipairs(rows) do
    local y = startY - (rIdx - 1) * (bh + gap)
    for cIdx, def in ipairs(row) do
      local x = startX + (cIdx - 1) * (bw + gap)
      local b = CreateCalcButton(calcFrame, bw, bh, def.lbl, def.r, def.g, def.b, def.fn)
      b:SetPoint("TOPLEFT", calcFrame, "TOPLEFT", x, y)
    end
  end

  -- 5-й ряд: широкая "0", ".", "="
  local y5 = startY - 4 * (bh + gap)
  local b0 = CreateCalcButton(calcFrame, bw * 2 + gap, bh, "0", 0.10, 0.13, 0.18, function() PressDigit("0") end)
  b0:SetPoint("TOPLEFT", calcFrame, "TOPLEFT", startX, y5)

  local bDot = CreateCalcButton(calcFrame, bw, bh, ".", 0.10, 0.13, 0.18, function() PressDigit(".") end)
  bDot:SetPoint("TOPLEFT", calcFrame, "TOPLEFT", startX + 2 * (bw + gap), y5)

  local bEq = CreateCalcButton(calcFrame, bw, bh, "=", 0.0, 0.48, 0.58, PressEquals)
  bEq:SetPoint("TOPLEFT", calcFrame, "TOPLEFT", startX + 3 * (bw + gap), y5)

  UpdateDisplay()
  calcFrame:Hide()
end

function Calc.SetDB(db)
  dbRef = db
end

function Calc.Toggle(anchorFrame, db)
  if db then dbRef = db end
  BuildCalculatorUI(anchorFrame)
  if calcFrame:IsShown() then
    calcFrame:Hide()
  else
    RestoreCalcPosition(anchorFrame)
    calcFrame:Show()
  end
end

function Calc.Hide()
  if calcFrame then
    calcFrame:Hide()
  end
end
