local ADDON_NAME, NS = ...

NS.Scanner = {}
local Scanner = NS.Scanner

local EMPTY_SORTS = {}
local ITEM_TIMEOUT_SEC = 1.25
local KEY_CACHE_MAX_RETRIES = 6
local KEY_CACHE_RETRY_DELAY = 0.06
local PREWARM_PER_FRAME = 25

local eventFrame = CreateFrame("Frame")
local state = {
  isAHOpen = false,
  running = false,
  paused = false,
  queue = {},
  index = 0,
  total = 0,
  prewarmIndex = 1,
  currentItem = nil,
  waitingForResult = false,
  sentAt = 0,
  keyRetries = 0,
  nextAttemptAt = 0,
  onItemDone = nil,
  onComplete = nil,
  onProgress = nil,
  -- Приоритетный одиночный запрос (Обновить / после покупки), НЕ сбрасывающий текущий батч-скан!
  priorityItem = nil,
  priorityCallback = nil,
  priorityWaiting = false,
  prioritySentAt = 0,
  priorityRetries = 0,
  priorityNextAt = 0,
}

local function ResetBatchState()
  state.running = false
  state.paused = false
  state.queue = {}
  state.index = 0
  state.total = 0
  state.prewarmIndex = 1
  state.currentItem = nil
  state.waitingForResult = false
  state.sentAt = 0
  state.keyRetries = 0
  state.nextAttemptAt = 0
  state.onItemDone = nil
  state.onComplete = nil
  state.onProgress = nil
end

local function ResetPriorityState()
  state.priorityItem = nil
  state.priorityCallback = nil
  state.priorityWaiting = false
  state.prioritySentAt = 0
  state.priorityRetries = 0
  state.priorityNextAt = 0
end

local function UpdateOnUpdateScript()
  if state.running or state.priorityItem then
    eventFrame:SetScript("OnUpdate", Scanner._OnUpdate)
  else
    eventFrame:SetScript("OnUpdate", nil)
  end
end

function Scanner.SetAHOpen(isOpen)
  state.isAHOpen = isOpen and true or false
end

function Scanner.IsRunning()
  return state.running
end

function Scanner.IsPaused()
  return state.running and state.paused
end

function Scanner.GetProgress()
  return state.index, state.total
end

function Scanner.Pause()
  if not state.running then return end
  state.paused = true
end

function Scanner.Resume()
  if not state.running then return end
  state.paused = false
  UpdateOnUpdateScript()
  Scanner._TrySend()
end

function Scanner.Stop()
  local wasRunning = state.running
  local cb = state.onComplete
  ResetBatchState()
  ResetPriorityState()
  UpdateOnUpdateScript()
  if wasRunning and cb then
    cb(true) -- stopped = true
  end
end

local function AdvanceBatch()
  state.waitingForResult = false
  state.currentItem = nil
  state.keyRetries = 0
  state.index = state.index + 1

  if state.index > state.total then
    local cb = state.onComplete
    ResetBatchState()
    UpdateOnUpdateScript()
    if cb then
      cb(false) -- finished normally
    end
    return
  end

  state.currentItem = state.queue[state.index]
  state.nextAttemptAt = 0
  if state.onProgress then
    state.onProgress(state.index, state.total, state.currentItem)
  end
end

-- Пакетный предпрогрев кэша GetItemKeyInfo (локально, без расхода квоты SendSearchQuery)
local function PrewarmStep()
  if not state.running or state.prewarmIndex > state.total then return end
  local limit = math.min(state.total, state.prewarmIndex + PREWARM_PER_FRAME - 1)
  for i = state.prewarmIndex, limit do
    local it = state.queue[i]
    if it and it.id then
      local key = C_AuctionHouse.MakeItemKey(it.id)
      C_AuctionHouse.GetItemKeyInfo(key)
    end
  end
  state.prewarmIndex = limit + 1
end

function Scanner._TrySend()
  if not state.isAHOpen then
    if state.running then Scanner.Stop() else ResetPriorityState(); UpdateOnUpdateScript() end
    return
  end

  -- Если ждём ответ от сервера по приоритетному или батч-запросу — не спамим
  if state.priorityWaiting or state.waitingForResult then
    return
  end

  if not C_AuctionHouse.IsThrottledMessageSystemReady() then
    return
  end

  local now = GetTime()

  -- 1. Приоритетный одиночный запрос (например, Обновить или после покупки) работает даже на паузе батча!
  if state.priorityItem then
    if now < state.priorityNextAt then return end
    local itemID = state.priorityItem.id
    local itemKey = C_AuctionHouse.MakeItemKey(itemID)
    local keyInfo = C_AuctionHouse.GetItemKeyInfo(itemKey)
    if not keyInfo then
      state.priorityRetries = state.priorityRetries + 1
      if state.priorityRetries >= KEY_CACHE_MAX_RETRIES then
        local it = state.priorityItem
        local cb = state.priorityCallback
        ResetPriorityState()
        UpdateOnUpdateScript()
        if cb then cb(it, {}) end
        return
      end
      state.priorityNextAt = now + KEY_CACHE_RETRY_DELAY
      return
    end

    state.priorityWaiting = true
    state.prioritySentAt = now
    local ok = pcall(C_AuctionHouse.SendSearchQuery, itemKey, EMPTY_SORTS, true)
    if not ok then
      local it = state.priorityItem
      local cb = state.priorityCallback
      ResetPriorityState()
      UpdateOnUpdateScript()
      if cb then cb(it, {}) end
    end
    return
  end

  -- 2. Основной батч-скан (если не на паузе)
  if not state.running or state.paused or not state.currentItem then
    return
  end

  if now < state.nextAttemptAt then
    return
  end

  local itemID = state.currentItem.id
  local itemKey = C_AuctionHouse.MakeItemKey(itemID)
  local keyInfo = C_AuctionHouse.GetItemKeyInfo(itemKey)
  if not keyInfo then
    state.keyRetries = state.keyRetries + 1
    if state.keyRetries >= KEY_CACHE_MAX_RETRIES then
      local item = state.currentItem
      local doneCb = state.onItemDone
      AdvanceBatch()
      if doneCb then doneCb(item, {}) end
      return
    end
    state.nextAttemptAt = now + KEY_CACHE_RETRY_DELAY
    return
  end

  state.waitingForResult = true
  state.sentAt = now
  local ok = pcall(C_AuctionHouse.SendSearchQuery, itemKey, EMPTY_SORTS, true)
  if not ok then
    state.waitingForResult = false
    AdvanceBatch()
  end
end

function Scanner._OnUpdate()
  PrewarmStep()

  local now = GetTime()

  if state.priorityWaiting and state.priorityItem then
    if (now - state.prioritySentAt) >= ITEM_TIMEOUT_SEC then
      local it = state.priorityItem
      local cb = state.priorityCallback
      local levels = NS.Analyzer.BuildLevelsFromAH(it.id)
      ResetPriorityState()
      UpdateOnUpdateScript()
      if cb then cb(it, levels) end
      Scanner._TrySend()
    end
    return
  end

  if state.waitingForResult and state.currentItem then
    if (now - state.sentAt) >= ITEM_TIMEOUT_SEC then
      local item = state.currentItem
      local levels = NS.Analyzer.BuildLevelsFromAH(item.id)
      local doneCb = state.onItemDone
      AdvanceBatch()
      if doneCb then doneCb(item, levels) end
      Scanner._TrySend()
    end
    return
  end

  Scanner._TrySend()
end

eventFrame:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
eventFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
eventFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
eventFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")

eventFrame:SetScript("OnEvent", function(_, event, arg1)
  if event == "AUCTION_HOUSE_SHOW" then
    state.isAHOpen = true
    return
  elseif event == "AUCTION_HOUSE_CLOSED" then
    state.isAHOpen = false
    Scanner.Stop()
    return
  end

  if not state.running and not state.priorityItem then return end

  if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
    if state.priorityWaiting and state.priorityItem and arg1 == state.priorityItem.id then
      local it = state.priorityItem
      local cb = state.priorityCallback
      local levels = NS.Analyzer.BuildLevelsFromAH(it.id)
      ResetPriorityState()
      UpdateOnUpdateScript()
      if cb then cb(it, levels) end
      Scanner._TrySend()
    elseif state.waitingForResult and state.currentItem and arg1 == state.currentItem.id then
      local item = state.currentItem
      local levels = NS.Analyzer.BuildLevelsFromAH(item.id)
      local doneCb = state.onItemDone
      AdvanceBatch()
      if doneCb then doneCb(item, levels) end
      Scanner._TrySend()
    end
  elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
    Scanner._TrySend()
  elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
    if state.priorityWaiting then
      state.priorityWaiting = false
      state.priorityNextAt = GetTime() + 0.30
    elseif state.waitingForResult then
      state.waitingForResult = false
      state.nextAttemptAt = GetTime() + 0.30
    end
  end
end)

function Scanner.StartBatch(itemList, onItemDone, onProgress, onComplete)
  Scanner.Stop()
  if not itemList or #itemList == 0 then
    if onComplete then onComplete(false) end
    return
  end

  state.isAHOpen = true
  state.running = true
  state.paused = false
  state.queue = itemList
  state.index = 0
  state.total = #itemList
  state.prewarmIndex = 1
  state.onItemDone = onItemDone
  state.onProgress = onProgress
  state.onComplete = onComplete

  UpdateOnUpdateScript()
  AdvanceBatch()
  PrewarmStep()
  Scanner._TrySend()
end

-- Одиночное обновление товара БЕЗ сброса текущего батч-скана!
function Scanner.ScanSingle(itemObj, onDone)
  if not itemObj or not itemObj.id then return end
  state.isAHOpen = true
  state.priorityItem = itemObj
  state.priorityCallback = onDone
  state.priorityWaiting = false
  state.prioritySentAt = 0
  state.priorityRetries = 0
  state.priorityNextAt = 0
  UpdateOnUpdateScript()
  Scanner._TrySend()
end
