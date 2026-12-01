-- Match3.lua: мини-игра «3 в ряд» (Самоцветы Аукциона) для ожидания во время сканирования
local _, NS = ...

local Match3 = {}
NS.Match3 = Match3

local GRID_SIZE = 7
local CELL_SIZE = 36
local CELL_GAP = 3

local GEMS = {
  { id = 1, icon = "Interface\\Icons\\INV_Misc_Gem_Ruby_01",     r = 0.95, g = 0.28, b = 0.38 },
  { id = 2, icon = "Interface\\Icons\\INV_Misc_Gem_Sapphire_01", r = 0.22, g = 0.68, b = 0.98 },
  { id = 3, icon = "Interface\\Icons\\INV_Misc_Gem_Emerald_01",  r = 0.20, g = 0.85, b = 0.52 },
  { id = 4, icon = "Interface\\Icons\\INV_Misc_Gem_Topaz_01",    r = 0.98, g = 0.78, b = 0.18 },
  { id = 5, icon = "Interface\\Icons\\INV_Misc_Gem_Amethyst_01", r = 0.75, g = 0.45, b = 0.98 },
  { id = 6, icon = "Interface\\Icons\\INV_Misc_Gem_Pearl_03",    r = 0.25, g = 0.92, b = 0.95 },
}

local BACKDROP_MAIN = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

local frame = nil
local board = {}
local cells = {}
local selected = nil
local hintPair = nil
local busy = false
local score = 0
local moves = 0
local bestScore = 0
local combo = 0

local refs = {}

local function SavePos()
  if not frame or not GapScannerDB then return end
  local p, _, rp, x, y = frame:GetPoint(1)
  if p then
    GapScannerDB.m3Pos = { p = p, rp = rp or p, x = math.floor((x or 0) + 0.5), y = math.floor((y or 0) + 0.5) }
  end
end

local function RestorePos()
  if not frame then return end
  frame:ClearAllPoints()
  local pos = GapScannerDB and GapScannerDB.m3Pos
  if pos and pos.p and pos.x and pos.y then
    frame:SetPoint(pos.p, UIParent, pos.rp or pos.p, pos.x, pos.y)
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 260, 40)
  end
end

local function LoadBest()
  if GapScannerDB and tonumber(GapScannerDB.m3Best) then
    bestScore = tonumber(GapScannerDB.m3Best)
  end
end

local function SaveBest()
  if score > bestScore then
    bestScore = score
    if GapScannerDB then
      GapScannerDB.m3Best = bestScore
    end
  end
end

local function FindMatches()
  local matched = {}
  local count = 0

  -- Горизонтальные линии
  for r = 1, GRID_SIZE do
    local c = 1
    while c <= GRID_SIZE do
      local g = board[r][c]
      local run = 1
      while c + run <= GRID_SIZE and board[r][c + run] == g and g ~= 0 do
        run = run + 1
      end
      if run >= 3 then
        for k = 0, run - 1 do
          local key = r * 10 + (c + k)
          if not matched[key] then
            matched[key] = { r = r, c = c + k }
            count = count + 1
          end
        end
      end
      c = c + run
    end
  end

  -- Вертикальные линии
  for c = 1, GRID_SIZE do
    local r = 1
    while r <= GRID_SIZE do
      local g = board[r][c]
      local run = 1
      while r + run <= GRID_SIZE and board[r + run][c] == g and g ~= 0 do
        run = run + 1
      end
      if run >= 3 then
        for k = 0, run - 1 do
          local key = (r + k) * 10 + c
          if not matched[key] then
            matched[key] = { r = r + k, c = c }
            count = count + 1
          end
        end
      end
      r = r + run
    end
  end

  return matched, count
end

local function FindAnyValidMove()
  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      -- Свап вправо
      if c < GRID_SIZE and board[r][c] ~= board[r][c + 1] then
        board[r][c], board[r][c + 1] = board[r][c + 1], board[r][c]
        local _, cnt = FindMatches()
        board[r][c], board[r][c + 1] = board[r][c + 1], board[r][c]
        if cnt > 0 then
          return { r1 = r, c1 = c, r2 = r, c2 = c + 1 }
        end
      end
      -- Свап вниз
      if r < GRID_SIZE and board[r][c] ~= board[r + 1][c] then
        board[r][c], board[r + 1][c] = board[r + 1][c], board[r][c]
        local _, cnt = FindMatches()
        board[r][c], board[r + 1][c] = board[r + 1][c], board[r][c]
        if cnt > 0 then
          return { r1 = r, c1 = c, r2 = r + 1, c2 = c }
        end
      end
    end
  end
  return nil
end

local function UpdateStatsUI(msg, r, g, b)
  if refs.scoreText then
    refs.scoreText:SetText(string.format(
      "Очки: |cff34d399%d|r  •  Рекорд: |cffffd100%d|r  •  Ходов: |cffffffff%d|r",
      score, bestScore, moves
    ))
  end
  if msg and refs.msgText then
    refs.msgText:SetText(msg)
    refs.msgText:SetTextColor(r or 0.72, g or 0.84, b or 0.96)
  end
end

local function RenderBoard(flashMap)
  for r = 1, GRID_SIZE do
    for c = 1, GRID_SIZE do
      local cell = cells[r] and cells[r][c]
      if cell then
        local gId = board[r][c] or 1
        local gem = GEMS[gId] or GEMS[1]
        cell.icon:SetTexture(gem.icon)
        cell.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

        local key = r * 10 + c
        local isFlash = flashMap and flashMap[key]
        local isSel = selected and selected.r == r and selected.c == c
        local isHint = hintPair and ((hintPair.r1 == r and hintPair.c1 == c) or (hintPair.r2 == r and hintPair.c2 == c))

        if isFlash then
          cell:SetBackdropColor(1.0, 0.95, 0.45, 0.95)
          cell:SetBackdropBorderColor(1.0, 1.0, 1.0, 1.0)
          cell.icon:SetAlpha(0.35)
        elseif isSel then
          cell:SetBackdropColor(0.0, 0.45, 0.58, 0.95)
          cell:SetBackdropBorderColor(0.0, 1.0, 1.0, 1.0)
          cell.icon:SetAlpha(1.0)
        elseif isHint then
          cell:SetBackdropColor(0.38, 0.30, 0.06, 0.95)
          cell:SetBackdropBorderColor(1.0, 0.85, 0.15, 1.0)
          cell.icon:SetAlpha(1.0)
        else
          cell:SetBackdropColor(gem.r * 0.18, gem.g * 0.18, gem.b * 0.18, 0.92)
          cell:SetBackdropBorderColor(gem.r * 0.55, gem.g * 0.55, gem.b * 0.55, 0.85)
          cell.icon:SetAlpha(1.0)
        end
      end
    end
  end
end

local function GenerateCleanBoard()
  for attempt = 1, 20 do
    for r = 1, GRID_SIZE do
      board[r] = board[r] or {}
      for c = 1, GRID_SIZE do
        local tries = 0
        local gId = math.random(1, #GEMS)
        while tries < 15 do
          local badH = (c >= 3 and board[r][c - 1] == gId and board[r][c - 2] == gId)
          local badV = (r >= 3 and board[r - 1][c] == gId and board[r - 2][c] == gId)
          if not badH and not badV then break end
          gId = (gId % #GEMS) + 1
          tries = tries + 1
        end
        board[r][c] = gId
      end
    end
    if FindAnyValidMove() then
      return
    end
  end
end

local function ShuffleIfStuck()
  if FindAnyValidMove() then return end
  GenerateCleanBoard()
  RenderBoard(nil)
  UpdateStatsUI("Ходов не осталось — перетасовал камни!", 1.0, 0.82, 0.30)
end

local function ApplyGravityAndFill()
  for c = 1, GRID_SIZE do
    local writeR = GRID_SIZE
    for r = GRID_SIZE, 1, -1 do
      if board[r][c] and board[r][c] > 0 then
        if writeR ~= r then
          board[writeR][c] = board[r][c]
          board[r][c] = 0
        end
        writeR = writeR - 1
      end
    end
    for r = writeR, 1, -1 do
      board[r][c] = math.random(1, #GEMS)
    end
  end
end

local ResolveBoard
ResolveBoard = function()
  local matched, cnt = FindMatches()
  if cnt == 0 then
    busy = false
    combo = 0
    ShuffleIfStuck()
    return
  end

  combo = combo + 1
  local basePts = (cnt == 3 and 30) or (cnt == 4 and 60) or (cnt * 20)
  local gained = basePts * combo
  score = score + gained
  SaveBest()

  RenderBoard(matched)
  if combo >= 2 then
    UpdateStatsUI(string.format("КОМБО x%d!  +%d очков (%d камней)!", combo, gained, cnt), 1.0, 0.85, 0.25)
  else
    UpdateStatsUI(string.format("+%d очков (%d камней)", gained, cnt), 0.25, 0.95, 0.58)
  end

  C_Timer.After(0.18, function()
    if not frame then return end
    for _, pos in pairs(matched) do
      board[pos.r][pos.c] = 0
    end
    ApplyGravityAndFill()
    RenderBoard(nil)
    C_Timer.After(0.14, ResolveBoard)
  end)
end

local function OnCellClick(r, c)
  if busy then return end
  hintPair = nil

  if not selected then
    selected = { r = r, c = c }
    RenderBoard(nil)
    return
  end

  if selected.r == r and selected.c == c then
    selected = nil
    RenderBoard(nil)
    return
  end

  local dist = math.abs(selected.r - r) + math.abs(selected.c - c)
  if dist ~= 1 then
    selected = { r = r, c = c }
    RenderBoard(nil)
    return
  end

  local r1, c1 = selected.r, selected.c
  selected = nil

  -- Пробуем поменять местами
  board[r1][c1], board[r][c] = board[r][c], board[r1][c1]
  local _, cnt = FindMatches()
  if cnt == 0 then
    -- Откат
    board[r1][c1], board[r][c] = board[r][c], board[r1][c1]
    RenderBoard(nil)
    UpdateStatsUI("Нет линии из 3 одинаковых камней.", 1.0, 0.55, 0.45)
    return
  end

  moves = moves + 1
  busy = true
  combo = 0
  RenderBoard(nil)
  ResolveBoard()
end

local function ResetGame()
  busy = false
  selected = nil
  hintPair = nil
  score = 0
  moves = 0
  combo = 0
  LoadBest()
  GenerateCleanBoard()
  RenderBoard(nil)
  UpdateStatsUI("Меняй соседние самоцветы (3+ в ряд), пока аук сканируется!", 0.65, 0.82, 0.96)
end

local function CreateBtn(parent, w, h, text, bgR, bgG, bgB)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, h)
  b:SetBackdrop(BACKDROP_MAIN)
  b:SetBackdropColor(bgR, bgG, bgB, 1.0)
  b:SetBackdropBorderColor(0.28, 0.38, 0.50, 1.0)
  b.lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.lbl:SetPoint("CENTER")
  b.lbl:SetText(text)
  b:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0) end)
  b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(0.28, 0.38, 0.50, 1.0) end)
  return b
end

local function BuildUI()
  if frame then return end
  LoadBest()

  local boardPx = GRID_SIZE * CELL_SIZE + (GRID_SIZE - 1) * CELL_GAP
  local winW = boardPx + 24
  local winH = boardPx + 122

  frame = CreateFrame("Frame", "GapScannerMatch3Frame", UIParent, "BackdropTemplate")
  frame:SetSize(winW, winH)
  frame:SetFrameStrata("DIALOG")
  frame:SetFrameLevel(125)
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SavePos()
  end)
  frame:SetBackdrop(BACKDROP_MAIN)
  frame:SetBackdropColor(0.05, 0.08, 0.12, 0.97)
  frame:SetBackdropBorderColor(0.0, 0.78, 0.92, 1.0)
  RestorePos()

  -- Шапка
  local hdr = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  hdr:SetPoint("TOPLEFT", 1, -1)
  hdr:SetPoint("TOPRIGHT", -1, -1)
  hdr:SetHeight(26)
  hdr:SetBackdrop(BACKDROP_MAIN)
  hdr:SetBackdropColor(0.07, 0.12, 0.19, 1.0)
  hdr:SetBackdropBorderColor(0.14, 0.24, 0.36, 1.0)
  hdr:EnableMouse(true)
  hdr:RegisterForDrag("LeftButton")
  hdr:SetScript("OnDragStart", function() frame:StartMoving() end)
  hdr:SetScript("OnDragStop", function()
    frame:StopMovingOrSizing()
    SavePos()
  end)

  local title = hdr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  title:SetPoint("LEFT", 8, 0)
  title:SetText("|cff00e5ff3 в ряд|r  |cff94a3b8— Самоцветы АН|r")

  local closeBtn = CreateBtn(hdr, 22, 18, "X", 0.45, 0.12, 0.14)
  closeBtn:SetPoint("RIGHT", -4, 0)
  closeBtn:SetScript("OnClick", function() frame:Hide() end)

  -- Счёт и кнопки
  refs.scoreText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.scoreText:SetPoint("TOPLEFT", 10, -32)
  refs.scoreText:SetPoint("TOPRIGHT", -10, -32)
  refs.scoreText:SetJustifyH("CENTER")

  local hintBtn = CreateBtn(frame, 88, 20, "Подсказка", 0.36, 0.28, 0.08)
  hintBtn:SetPoint("TOPLEFT", 12, -50)
  hintBtn:SetScript("OnClick", function()
    if busy then return end
    local mv = FindAnyValidMove()
    if mv then
      hintPair = mv
      selected = nil
      RenderBoard(nil)
      UpdateStatsUI("Подсветил жёлтым камни, которые можно поменять!", 1.0, 0.85, 0.25)
    else
      ShuffleIfStuck()
    end
  end)

  local newBtn = CreateBtn(frame, 82, 20, "Заново", 0.12, 0.24, 0.36)
  newBtn:SetPoint("TOPRIGHT", -12, -50)
  newBtn:SetScript("OnClick", ResetGame)

  -- Игровое поле
  local boardBg = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  boardBg:SetPoint("TOPLEFT", 12, -76)
  boardBg:SetSize(boardPx + 4, boardPx + 4)
  boardBg:SetBackdrop(BACKDROP_MAIN)
  boardBg:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  boardBg:SetBackdropBorderColor(0.18, 0.28, 0.40, 1.0)

  for r = 1, GRID_SIZE do
    cells[r] = {}
    for c = 1, GRID_SIZE do
      local cell = CreateFrame("Button", nil, boardBg, "BackdropTemplate")
      cell:SetSize(CELL_SIZE, CELL_SIZE)
      local x = 2 + (c - 1) * (CELL_SIZE + CELL_GAP)
      local y = -2 - (r - 1) * (CELL_SIZE + CELL_GAP)
      cell:SetPoint("TOPLEFT", boardBg, "TOPLEFT", x, y)
      cell:SetBackdrop(BACKDROP_MAIN)
      cell.icon = cell:CreateTexture(nil, "ARTWORK")
      cell.icon:SetPoint("TOPLEFT", 4, -4)
      cell.icon:SetPoint("BOTTOMRIGHT", -4, 4)
      local rr, cc = r, c
      cell:SetScript("OnClick", function() OnCellClick(rr, cc) end)
      cells[r][c] = cell
    end
  end

  -- Сообщение + живой статус сканера
  refs.msgText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  refs.msgText:SetPoint("TOPLEFT", boardBg, "BOTTOMLEFT", 0, -6)
  refs.msgText:SetPoint("TOPRIGHT", boardBg, "BOTTOMRIGHT", 0, -6)
  refs.msgText:SetJustifyH("CENTER")
  refs.msgText:SetWordWrap(false)
  if refs.msgText.SetMaxLines then refs.msgText:SetMaxLines(1) end

  refs.scanLine = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  refs.scanLine:SetPoint("TOPLEFT", refs.msgText, "BOTTOMLEFT", 0, -4)
  refs.scanLine:SetPoint("TOPRIGHT", refs.msgText, "BOTTOMRIGHT", 0, -4)
  refs.scanLine:SetJustifyH("CENTER")
  refs.scanLine:SetWordWrap(false)
  if refs.scanLine.SetMaxLines then refs.scanLine:SetMaxLines(1) end
  refs.scanLine:SetText("Статус скана: ожидание")

  ResetGame()
  frame:Hide()
end

function Match3.Toggle()
  BuildUI()
  if frame:IsShown() then
    frame:Hide()
  else
    RestorePos()
    LoadBest()
    UpdateStatsUI()
    frame:Show()
  end
end

function Match3.Hide()
  if frame and frame:IsShown() then
    frame:Hide()
  end
end

function Match3.SetScanStatus(text)
  if refs.scanLine and text then
    refs.scanLine:SetText(text)
  end
end
