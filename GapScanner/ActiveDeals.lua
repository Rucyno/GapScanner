local ADDON_NAME, NS = ...

local ActiveDeals = {}
NS.ActiveDeals = ActiveDeals

-- Форматирование оставшегося времени лота
function ActiveDeals.FormatTimeLeft(sec, timeLeftBand)
  if sec and sec > 0 then
    if sec >= 3600 then
      return string.format("%dч %dм", math.floor(sec / 3600), math.floor((sec % 3600) / 60))
    else
      return string.format("%dм", math.max(1, math.floor(sec / 60)))
    end
  end
  -- Fallback на стандартный enum timeLeft (0=Short <30m, 1=Medium <2h, 2=Long <12h, 3=VeryLong)
  if timeLeftBand == 0 then return "<30м"
  elseif timeLeftBand == 1 then return "<2ч"
  elseif timeLeftBand == 2 then return "<8ч"
  elseif timeLeftBand == 3 then return "<24ч"
  end
  return "—"
end

-- Живой таймер остатка времени для активного лота на продаже (status == 0)
-- Возвращает: text, colorPrefix, remSec
function ActiveDeals.FormatActiveTimeLeft(lot)
  if not lot or lot.status == 1 then return "—", "|cff94a3b8", 0 end
  local rem = nil
  if lot.expiresAt and lot.expiresAt > 0 then
    rem = lot.expiresAt - time()
  elseif lot.timeLeftSeconds and lot.timeLeftSeconds > 0 then
    rem = lot.timeLeftSeconds
  end
  if rem ~= nil then
    if rem <= 0 then
      return "Истёк", "|cffff5555", 0
    elseif rem < 1800 then
      local m = math.floor(rem / 60)
      local s = math.floor(rem % 60)
      return string.format("%02d:%02d", m, s), "|cffff7849", rem
    elseif rem < 7200 then
      local h = math.floor(rem / 3600)
      local m = math.floor((rem % 3600) / 60)
      return string.format("%dч %02dм", h, m), "|cfffbbf24", rem
    else
      local h = math.floor(rem / 3600)
      local m = math.floor((rem % 3600) / 60)
      return string.format("%dч %02dм", h, m), "|cff7dd3fc", rem
    end
  end
  local bandTxt = ActiveDeals.FormatTimeLeft(nil, lot.timeLeft)
  local clr = (lot.timeLeft == 0 and "|cffff7849") or (lot.timeLeft == 1 and "|cfffbbf24") or "|cff7dd3fc"
  return bandTxt, clr, 0
end

-- Форматирование живого таймера доставки золота на почту для проданных лотов (status == 1)
function ActiveDeals.FormatMailEta(lot)
  if not lot or lot.status ~= 1 then return "—", nil, 0 end
  local now = time()
  local eta = lot.mailEtaAt
  if (not eta or eta <= 0) and lot.timeLeftSeconds and lot.timeLeftSeconds > 0 then
    eta = now + lot.timeLeftSeconds
  end
  if not eta or eta <= 0 then
    return "почта", nil, 3600
  end
  local rem = eta - now
  local clock = date("%H:%M", eta)
  local pref = lot.mailEtaApprox and "~" or ""
  if rem <= 0 then
    return "На почте!", clock, 0
  else
    local mins = math.floor(rem / 60)
    local secs = math.floor(rem % 60)
    return string.format("%s%02d:%02d", pref, mins, secs), clock, rem
  end
end

-- Умный анализ активного лота игрока по живому стакану:
-- Определяет: перебит ли лот, на сколько ценовых позиций и штук,
-- выгодно ли ВЫКУПИТЬ ХВОСТ перед собой, СНЯТЬ И ПЕРЕСТАВИТЬ или ЛУЧШЕ ЖДАТЬ.
function ActiveDeals.AnalyzeLot(lot, levels, buyUnit, cancelDep, repostDep, burned7dCopper, burned7dCount)
  if not lot then return nil end

  if lot.status == 1 then
    local gross = lot.grossTotal or ((lot.price or 0) * (lot.qty or 1))
    local net = gross - math.floor(gross * 0.05)
    local timerStr, clockStr, remSec = ActiveDeals.FormatMailEta(lot)
    local advice
    local line1
    if remSec <= 0 then
      advice = "|cff4ade80На почте!|r"
      line1 = "Золото уже должно лежать в почтовом ящике!"
    elseif clockStr then
      local pref = lot.mailEtaApprox and "~" or ""
      advice = string.format("|cff34d399Почта %s|r", timerStr)
      line1 = string.format("Лот КУПЛЕН! Золото прилетит через %s (в %s%s).", timerStr, pref, clockStr)
    else
      advice = "|cff34d399Летит на почту|r"
      line1 = "Лот уже КУПЛЕН! Золото придет на почту в течение 1 часа."
    end
    return {
      code = "SOLD",
      statusText = "|cff34d399КУПЛЕНО|r",
      adviceShort = advice,
      mailTimerText = timerStr,
      mailClock = clockStr,
      mailRemSec = remSec,
      levelsAhead = 0,
      itemsAhead = 0,
      aheadCost = 0,
      minPrice = lot.price or 0,
      netExpected = net,
      lines = {
        line1,
        string.format("Чистая выручка на руки (после 5%%): +%s", NS.FormatMoneyPlain(net)),
      },
    }
  end

  if not levels or #levels == 0 then
    return {
      code = "UNKNOWN",
      statusText = "|cff94a3b8Не проверен|r",
      adviceShort = "|cff94a3b8Нажми «Проверить»|r",
      levelsAhead = 0,
      itemsAhead = 0,
      aheadCost = 0,
      minPrice = 0,
      lines = {
        "Живой стакан ещё не загружен.",
        "Нажми «Проверить перебития» сверху или кликни по строке.",
      },
    }
  end

  local myPrice = lot.price or 0
  local myQty = lot.qty or 1
  local minPrice = levels[1].price or 0
  local levelsAhead = 0
  local itemsAhead = 0
  local aheadCost = 0
  local samePriceOtherQty = 0

  for _, lv in ipairs(levels) do
    if lv.price < myPrice then
      levelsAhead = levelsAhead + 1
      itemsAhead = itemsAhead + (lv.qty or 0)
      aheadCost = aheadCost + (lv.qty or 0) * (lv.price or 0)
    elseif lv.price == myPrice then
      if (lv.qty or 0) > myQty then
        samePriceOtherQty = (lv.qty or 0) - myQty
      end
      break
    else
      break
    end
  end

  local cDep = cancelDep or 0
  local rDep = repostDep or cDep

  -- Случай 1: наш лот по самой низкой цене (не перебит!)
  if levelsAhead == 0 then
    local lines = {
      "Твой лот стоит по МИНИМАЛЬНОЙ цене — тебя никто не перебил!",
    }
    if samePriceOtherQty > 0 then
      table.insert(lines, string.format("По той же цене есть ещё %d шт чужих (LIFO — кто позже выставил, тот первый).", samePriceOtherQty))
    end
    table.insert(lines, string.format("Если отменить сейчас — зря сгорит депозит: -%s.", NS.FormatMoneyPlain(cDep)))
    if burned7dCopper and burned7dCopper > 0 then
      table.insert(lines, string.format("Сожжено депозитов на этом товаре за 7д: -%s (%d отм./истеч.).", NS.FormatMoneyPlain(burned7dCopper), burned7dCount or 1))
    end
    return {
      code = "FIRST",
      statusText = "|cff34d399ПЕРВЫЙ|r",
      adviceShort = "|cff34d399Жди продажу|r",
      levelsAhead = 0,
      itemsAhead = 0,
      aheadCost = 0,
      minPrice = minPrice,
      burned7d = burned7dCopper or 0,
      burned7dCount = burned7dCount or 0,
      lines = lines,
    }
  end

  -- Лот перебит! Считаем оба варианта: (А) Выкупить хвост vs (Б) Снять и переставить по minPrice
  -- Вариант А: выкупаем чужие itemsAhead за aheadCost и выставляем их по нашей myPrice!
  local tailGross = myPrice * itemsAhead
  local tailNet = tailGross - math.floor(tailGross * 0.05)
  local tailProfit = tailNet - aheadCost
  -- Сколько цены мы СПАСАЕМ на своих собственных myQty штуках, не опуская их до minPrice
  local savedOnOwn = math.floor((myPrice - minPrice) * 0.95 * myQty) + cDep
  local tailTotalBenefit = tailProfit + savedOnOwn

  -- Вариант Б: снять свой лот (сгорает cDep) и переставить по minPrice (после 5% комиссии)
  local repostGross = minPrice * myQty
  local repostNet = repostGross - math.floor(repostGross * 0.05)
  local repostPnl = nil
  if buyUnit and buyUnit > 0 then
    repostPnl = repostNet - (buyUnit * myQty) - cDep
  end

  local lines = {
    string.format("Перебит на %d поз. (%d шт перед тобой, мин. цена: %s).", levelsAhead, itemsAhead, NS.FormatMoneyPlain(minPrice)),
  }

  -- Проверяем, выгодно ли выкупить хвост:
  -- 1) хвост небольшой (<= 20 шт и бюджет <= 10g),
  -- 2) сам хвост не в глубоком минусе (или его прибыль + спасённая маржа на своих > 0, и сам хвост в плюсе или близок к 0)
  local canBuyTail = (itemsAhead > 0 and itemsAhead <= 20 and aheadCost <= 100000)
    and (tailProfit >= 0 or (itemsAhead <= 5 and tailTotalBenefit > 200))

  if canBuyTail then
    if tailProfit >= 0 then
      table.insert(lines, string.format(
        "ВАРИАНТ 1 (ВЫГОДНО): Выкупить хвост %d шт на %s -> плюс с хвоста +%s + сохранишь %s на своих %d шт!",
        itemsAhead,
        NS.FormatMoneyPlain(aheadCost),
        NS.FormatMoneyPlain(tailProfit),
        NS.FormatMoneyPlain(savedOnOwn),
        myQty
      ))
    else
      table.insert(lines, string.format(
        "ВАРИАНТ 1 (ВЫГОДНО СУММАРНО: хвост в минус, спасает маржу своих штук): Выкупить %d шт на %s -> хвост -%s, но сохранишь +%s на своих %d шт (итого +%s)!",
        itemsAhead,
        NS.FormatMoneyPlain(aheadCost),
        NS.FormatMoneyPlain(math.abs(tailProfit)),
        NS.FormatMoneyPlain(savedOnOwn),
        myQty,
        NS.FormatMoneyPlain(tailTotalBenefit)
      ))
    end
  else
    table.insert(lines, string.format(
      "Выкуп хвоста: %d шт стоят %s (слишком много/дорого, проще переставить или ждать).",
      itemsAhead, NS.FormatMoneyPlain(aheadCost)
    ))
  end

  if burned7dCopper and burned7dCopper > 0 then
    table.insert(lines, string.format(
      "Сожжено депозитов на этом товаре за 7д: -%s (%d отм./истеч.).",
      NS.FormatMoneyPlain(burned7dCopper),
      burned7dCount or 1
    ))
  end

  if repostPnl ~= nil then
    table.insert(lines, string.format(
      "ВАРИАНТ 2 (Снять и переставить по %s): сгорит деп -%s, итог от закупки: %s%s.",
      NS.FormatMoneyPlain(minPrice),
      NS.FormatMoneyPlain(cDep),
      repostPnl >= 0 and "+" or "-",
      NS.FormatMoneyPlain(math.abs(repostPnl))
    ))
  else
    table.insert(lines, string.format(
      "ВАРИАНТ 2 (Снять и переставить по %s): сгорит деп -%s, выручка на руки: %s.",
      NS.FormatMoneyPlain(minPrice),
      NS.FormatMoneyPlain(cDep),
      NS.FormatMoneyPlain(repostNet)
    ))
  end

  local statusStr = string.format("|cffff8a65-%d поз.|r", levelsAhead)

  if canBuyTail then
    return {
      code = "BUY_TAIL",
      statusText = statusStr,
      adviceShort = string.format("|cff00e5ffКУПИ ХВОСТ (%d)|r", itemsAhead),
      levelsAhead = levelsAhead,
      itemsAhead = itemsAhead,
      aheadCost = aheadCost,
      tailProfit = tailProfit,
      repostPnl = repostPnl,
      minPrice = minPrice,
      cancelDep = cDep,
      burned7d = burned7dCopper or 0,
      burned7dCount = burned7dCount or 0,
      lines = lines,
    }
  end

  -- Если перестановка даёт минус или сжигаемый депозит > 25% от выручки — советуем НЕ снимать, а ждать!
  local badRepost = (repostPnl ~= nil and repostPnl < 0) or (cDep > 100 and cDep >= repostNet * 0.20)
  if badRepost then
    table.insert(lines, "СОВЕТ: Лучше НЕ снимать — отмена сожжёт депозит или уйдёшь в минус. Жди выкупа/отскока!")
    return {
      code = "HOLD",
      statusText = statusStr,
      adviceShort = "|cffff6b6bЖДИ (в минус)|r",
      levelsAhead = levelsAhead,
      itemsAhead = itemsAhead,
      aheadCost = aheadCost,
      tailProfit = tailProfit,
      repostPnl = repostPnl,
      minPrice = minPrice,
      cancelDep = cDep,
      burned7d = burned7dCopper or 0,
      burned7dCount = burned7dCount or 0,
      lines = lines,
    }
  end

  table.insert(lines, "СОВЕТ: Выгодно снять и переставить по новой минимальной цене (депозит копеечный, сделка в плюсе!).")
  return {
    code = "REPOST",
    statusText = statusStr,
    adviceShort = "|cfffbbf24ПЕРЕСТАВИТЬ|r",
    levelsAhead = levelsAhead,
    itemsAhead = itemsAhead,
    aheadCost = aheadCost,
    tailProfit = tailProfit,
    repostPnl = repostPnl,
    minPrice = minPrice,
    cancelDep = cDep,
    burned7d = burned7dCopper or 0,
    burned7dCount = burned7dCount or 0,
    lines = lines,
  }
end
