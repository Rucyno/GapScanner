local ADDON_NAME, NS = ...

GapScanner = GapScanner or {}
NS.Analyzer = {}

-- Форматирование меди в читаемый вид: 1g 25s 50c
function NS.FormatMoney(copper)
  if not copper then return "0c" end
  local neg = copper < 0
  local v = math.floor(math.abs(copper) + 0.5)
  local g = math.floor(v / 10000)
  local s = math.floor((v % 10000) / 100)
  local c = v % 100
  local sign = neg and "-" or ""
  if g > 0 then
    return string.format("%s|cffffd700%dg|r |cffc7c7cf%02ds|r |cffeda55f%02dc|r", sign, g, s, c)
  elseif s > 0 then
    return string.format("%s|cffc7c7cf%ds|r |cffeda55f%02dc|r", sign, s, c)
  else
    return string.format("%s|cffeda55f%dc|r", sign, c)
  end
end

function NS.FormatMoneyPlain(copper)
  if not copper then return "0c" end
  local neg = copper < 0
  local v = math.floor(math.abs(copper) + 0.5)
  local g = math.floor(v / 10000)
  local s = math.floor((v % 10000) / 100)
  local c = v % 100
  local sign = neg and "-" or ""
  if g > 0 then
    return string.format("%s%dg %02ds %02dc", sign, g, s, c)
  elseif s > 0 then
    return string.format("%s%ds %02dc", sign, s, c)
  else
    return string.format("%s%dc", sign, c)
  end
end

-- Склеивает сырые результаты C_AuctionHouse.GetCommoditySearchResultInfo в уровни стакана
-- levels[i] = { price = unitPrice, qty = totalQtyAtPrice, isOwner = bool, ownerQty = int }
function NS.Analyzer.BuildLevelsFromAH(itemID, ownedLots)
  local num = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
  if num == 0 then
    return {}
  end

  local lotsList = ownedLots or (NS.Analyzer.GetOwnedLotsFn and NS.Analyzer.GetOwnedLotsFn()) or nil

  local levels = {}
  local lastLevel = nil
  for i = 1, num do
    local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if info and info.unitPrice and info.unitPrice > 0 and info.quantity and info.quantity > 0 then
      local isOwner = info.containsOwnerItem and true or false
      if not isOwner and info.owners then
        for _, o in ipairs(info.owners) do
          if o == "player" then
            isOwner = true
            break
          end
        end
      end
      local rawOwnQty = tonumber(info.numOwnerItems) or 0
      if rawOwnQty > 0 then
        isOwner = true
      end

      if lastLevel and lastLevel.price == info.unitPrice then
        lastLevel.qty = lastLevel.qty + info.quantity
        lastLevel.ownerQty = (lastLevel.ownerQty or 0) + rawOwnQty
        if isOwner then
          lastLevel.isOwner = true
        end
      else
        lastLevel = {
          price = info.unitPrice,
          qty = info.quantity,
          isOwner = isOwner,
          ownerQty = rawOwnQty,
        }
        table.insert(levels, lastLevel)
      end
    end
  end

  -- 2.1 (REVISED): фолбэк ownerQty — сумма qty из state.ownedLots (status == 0, price == level.price)
  if lotsList and #lotsList > 0 then
    for _, lv in ipairs(levels) do
      if (lv.ownerQty or 0) <= 0 then
        local ownSum = 0
        for _, lot in ipairs(lotsList) do
          if lot and lot.status == 0 and lot.id == itemID and lot.price == lv.price then
            ownSum = ownSum + (tonumber(lot.qty) or 0)
          end
        end
        if ownSum > 0 then
          lv.ownerQty = ownSum
          lv.isOwner = true
        end
      end
    end
  end

  return levels
end

-- Расчёт персонального безопасного потолка штук под скорость продаж конкретного товара (сбалансированный ~11% от 8ч оборота)
function NS.Analyzer.ComputeSafeQty(spd, rate, maxBuyQty, inBag)
  local hardMax = (maxBuyQty and maxBuyQty > 0) and maxBuyQty or 40
  local safeCap
  if spd and spd > 0 then
    local effRate = (rate and rate > 0) and math.max(0.25, math.min(1.0, rate / 100)) or 0.50
    -- Оборот за 8 часов (spd / 3) * 11% реалистичной доли с учётом LIFO-конкурентов * % выкупа
    safeCap = math.floor((spd / 3.0) * 0.11 * effRate + 0.5)
    safeCap = math.max(2, math.min(hardMax, safeCap))
  else
    -- Если нет статистики спроса — консервативный лимит до 12 шт
    safeCap = math.min(hardMax, 12)
  end
  local bagCount = (inBag and inBag > 0) and inBag or 0
  local remain = math.max(0, safeCap - bagCount)
  return safeCap, remain
end

-- Ищет самую выгодную дырку в живом стакане.
-- Считает ЧИСТЫЙ профит уже ПОСЛЕ 5% комиссии аукциона (и поправку на риск депозита при autoLimit).
-- Возвращает (deal, nil) или (nil, rej) с конкретной причиной отказа rej = { code, short, reason }.
function NS.Analyzer.AnalyzeOrderBook(levels, cfg)
  if not levels or #levels < 2 then
    return nil, {
      code = "THIN_BOOK",
      short = "мало уровней",
      reason = string.format("в стакане только %d ур. (нужно >= 2)", levels and #levels or 0),
    }
  end

  -- 2.1 (REVISED): если твой лот на минимуме — не предлагаем скупку, направляем в «Мои лоты»
  local firstOwnQty = tonumber(levels[1].ownerQty) or 0
  if firstOwnQty > 0 or levels[1].isOwner then
    local shownOwn = (firstOwnQty > 0) and firstOwnQty or (levels[1].qty or 1)
    return nil, {
      code = "OWNER_FIRST",
      short = "ты первый",
      reason = string.format("твой лот на минимуме (%d шт) — расчистка хвоста во вкладке «Мои лоты»", shownOwn),
    }
  end

  local minProfitCopper = (cfg and cfg.minProfitCopper) or 500      -- по умолчанию 5s
  local minProfitPctRaw = (cfg and cfg.minProfitPct ~= nil) and cfg.minProfitPct or 10 -- запас по марже % (дефолт 10%)
  local minProfitPctNum = (minProfitPctRaw > 1) and minProfitPctRaw or (minProfitPctRaw * 100)
  if minProfitPctNum < 0 then minProfitPctNum = 0 end
  local maxBudgetCopper = (cfg and cfg.maxBudgetCopper) or 100000   -- по умолчанию 10g (0 = без лимита)
  local maxBuyQty       = (cfg and cfg.maxBuyQty) or 40             -- по умолчанию до 40 шт за раз
  local refPrice        = (cfg and cfg.refPrice) or 0               -- ориентировочная рыночная цена товара
  local autoLimit       = (cfg and cfg.autoLimit) and true or false -- сбалансированный авто-лимит под спрос
  local itemSpd         = (cfg and cfg.spd) or 0
  local itemRate        = (cfg and cfg.rate) or 0
  local itemInBag       = (cfg and cfg.inBag) or 0
  local itemCat         = (cfg and cfg.cat) or nil
  local isCrate         = (itemCat == "crates")
  local calcDepositFn   = cfg and cfg.calcDepositFn                 -- function(qty) -> copper
  local minWallBase     = (cfg and cfg.minWallQty and cfg.minWallQty > 0) and cfg.minWallQty or 5
  local minWallRich     = (cfg and cfg.minWallQtyRich and cfg.minWallQtyRich > 0) and cfg.minWallQtyRich or 3
  local ownSaleStats    = cfg and cfg.ownSaleStats                  -- { p50, p80, units } из Stats.OwnSaleStats
  local ownCapPrice     = nil
  if ownSaleStats and (ownSaleStats.units or 0) >= 8 and (ownSaleStats.p50 or 0) > 0 then
    ownCapPrice = math.floor(ownSaleStats.p50 * 1.15)
  end
  local maxLevelsScan   = math.min(#levels, 10)
  local firstPrice      = levels[1].price

  local safeCap, effectiveMaxQty = maxBuyQty, maxBuyQty
  if autoLimit then
    safeCap, effectiveMaxQty = NS.Analyzer.ComputeSafeQty(itemSpd, itemRate, maxBuyQty, itemInBag)
    -- 2.2 (REVISED): защиту от перезакупа не ослабляем — возвращаем явную причину отказа!
    if effectiveMaxQty <= 0 then
      return nil, {
        code = "AUTOLIMIT",
        short = "запас в сумке",
        reason = string.format("запас в сумке %d >= лимита %d", itemInBag, safeCap),
      }
    end
  end

  local qtyLimit = autoLimit and effectiveMaxQty or maxBuyQty
  -- 2.3а (REVISED): явный запрет резки первого уровня (остаток уровня станет минимумом!)
  if qtyLimit > 0 and (levels[1].qty or 0) > qtyLimit then
    return nil, {
      code = "FIRST_TOO_BIG",
      short = "1-й > лимита",
      reason = string.format(
        "первый уровень %d шт > лимита %d, резать нельзя (остаток станет минимумом)",
        levels[1].qty or 0, qtyLimit
      ),
    }
  end

  -- Оценка вероятности перевыставления (для поправки на риск депозита)
  local baseFailProb = 0.35
  if itemRate and itemRate > 0 then
    baseFailProb = math.max(0.15, math.min(0.95, 1.0 - (itemRate / 100) * 0.85))
  end

  -- Анти-тролль потолок: стена не может быть дороже x3 от 1-го лота и x2.5 от обычной рыночной цены
  local maxSaneSell = math.floor(firstPrice * 3.0)
  if refPrice and refPrice > 0 then
    local refCap = math.floor(refPrice * 2.5)
    if refCap > firstPrice and refCap < maxSaneSell then
      maxSaneSell = refCap
    end
  end

  -- Вспомогательный расчёт стены в +8% от заданного индекса (п.4: crates и цена >= 1g -> 3 шт, остальные -> 5 шт)
  local function MeasureWall(startIdx)
    local p = levels[startIdx] and levels[startIdx].price or 0
    local reqW = (p >= 10000 or isCrate) and minWallRich or minWallBase
    local wq = 0
    local capP = math.floor(p * 1.08)
    for w = startIdx, #levels do
      if levels[w].price <= capP then
        wq = wq + levels[w].qty
      else
        break
      end
    end
    return wq, reqW
  end

  -- Отслеживание наиболее информативной причины отказа, если сделок не найдётся
  local bestFail = nil
  local bestFailPrio = 0
  local function NoteFail(prio, code, short, reason)
    if prio > bestFailPrio then
      bestFailPrio = prio
      bestFail = { code = code, short = short, reason = reason }
    end
  end

  local best = nil
  -- Минимальная маржа отдельного уровня при autoLimit (отсекает слабые хвосты с копеечным плюсом)
  local minStepProfit = autoLimit and math.floor(minProfitCopper * 0.5) or 1

  for targetIdx = 2, maxLevelsScan do
    local targetLevel = levels[targetIdx]
    local sellPrice = targetLevel.price
    local netSellPerUnit = math.floor(sellPrice * 0.95)

    -- 0. Анти-тролль защита + потолок по СВОЕЙ истории продаж (B1 сильнее эвристики 3x/2.5x!)
    local isOwnPhantom = (ownCapPrice ~= nil) and (sellPrice > ownCapPrice)
    if sellPrice > maxSaneSell or isOwnPhantom then
      local capUsed = isOwnPhantom and ownCapPrice or maxSaneSell
      NoteFail(10, "TROLL_CAP", "потолок цены", string.format(
        "стена %s > потолка %s", NS.FormatMoneyPlain(sellPrice), NS.FormatMoneyPlain(capUsed)
      ))
    else
      -- 1. Проверяем, что это настоящая стена (п.4: 3 шт для crates и >= 1g, 5 шт для остальных)
      local wallQty, minWallQty = MeasureWall(targetIdx)

      if wallQty < minWallQty then
        NoteFail(20, "NO_WALL", "нет стены", string.format(
          "нет стены: только %d шт в +8%% (нужно %d)", wallQty, minWallQty
        ))
      else
        -- 2. Суммируем уровни 1 .. targetIdx - 1, которые придётся выкупить
        local buyQty = 0
        local totalCost = 0
        local hasOwnerInBuy = false
        local ownerInBuyQty = 0
        local allLevelsProfitable = true
        local rawSteps = {}

        for j = 1, targetIdx - 1 do
          local lv = levels[j]
          if (tonumber(lv.ownerQty) or 0) > 0 or lv.isOwner then
            hasOwnerInBuy = true
            ownerInBuyQty = (tonumber(lv.ownerQty) or 0) > 0 and lv.ownerQty or (lv.qty or 1)
            break
          end
          -- Защита от выкупа дорогих хвостов/шпилек в убыток: каждый уровень даёт честный плюс и <= firstPrice * 2.5
          local lvUnitMargin = netSellPerUnit - lv.price
          if lvUnitMargin < minStepProfit or lv.price > math.floor(firstPrice * 2.5) then
            allLevelsProfitable = false
            break
          end
          buyQty = buyQty + lv.qty
          totalCost = totalCost + (lv.qty * lv.price)
          local stepGross = sellPrice * buyQty
          local stepNet = stepGross - math.floor(stepGross * 0.05)

          -- 2.3б (REVISED): валидируем промежуточный шаг steps[j] по тем же правилам (стена, потолок, маржа, safeProfit)
          local nextIdx = j + 1
          local nextLvPrice = (levels[nextIdx] and levels[nextIdx].price) or sellPrice
          local nextGross = nextLvPrice * buyQty
          local nextNet = nextGross - math.floor(nextGross * 0.05)
          local stopHereProfit = nextNet - totalCost
          local stopValid = false
          if nextIdx == targetIdx then
            -- Финальный шаг до самой стены targetIdx: пройдёт основную проверку ниже
            stopValid = true
          elseif levels[nextIdx] and nextLvPrice <= maxSaneSell and not (ownCapPrice ~= nil and nextLvPrice > ownCapPrice) then
            local nwQty, nwMin = MeasureWall(nextIdx)
            if nwQty >= nwMin and stopHereProfit > 0 then
              local stopPpu = math.floor(stopHereProfit / buyQty)
              local stopNetSell = nextLvPrice * 0.95
              local stopReq = math.max(minProfitCopper, math.floor(stopNetSell * minProfitPctNum / 100))
              local stopDep = (calcDepositFn and calcDepositFn(buyQty)) or 0
              local stopSafe = stopHereProfit - math.floor(baseFailProb * stopDep)
              if stopPpu >= stopReq and (not autoLimit or stopSafe > 0) then
                stopValid = true
              end
            end
          end

          if stopValid then
            table.insert(rawSteps, {
              levelIdx = j,
              qty = buyQty,
              cost = totalCost,
              profit = stepNet - totalCost,             -- профит по стене (если доберёшь до стены)
              nextSellPrice = nextLvPrice,              -- цена продажи, если остановишься прямо здесь
              stopHereProfit = stopHereProfit,          -- честный профит, если остановиться здесь (валидирован!)
              price = lv.price,
            })
          end
        end

        if hasOwnerInBuy then
          NoteFail(30, "OWNER_IN_BUY", "твой лот в хвосте", string.format(
            "твой лот среди первых уровней (%d шт)", ownerInBuyQty
          ))
        elseif not allLevelsProfitable then
          NoteFail(25, "STEP_PROFIT", "слабый хвост", "в хвосте есть невыгодный уровень (съедает маржу)")
        elseif buyQty > 0 then
          local budgetOk = (maxBudgetCopper <= 0) or (totalCost <= maxBudgetCopper)
          local qtyOk = (qtyLimit <= 0) or (buyQty <= qtyLimit)

          if not qtyOk then
            NoteFail(40, "QTY_LIMIT", "хвост > лимита", string.format(
              "хвост %d шт > лимита %d шт", buyQty, qtyLimit
            ))
          elseif not budgetOk then
            NoteFail(45, "BUDGET", "дорогой хвост", string.format(
              "хвост стоит %s > бюджета %s", NS.FormatMoneyPlain(totalCost), NS.FormatMoneyPlain(maxBudgetCopper)
            ))
          else
            -- Точный расчёт Blizzard: комиссия 5% берётся от всей суммы продажи с округлением вниз
            local grossRevenue = sellPrice * buyQty
            local ahFee = math.floor(grossRevenue * 0.05)
            local totalNetRevenue = grossRevenue - ahFee
            local totalProfit = totalNetRevenue - totalCost
            local profitPerUnit = math.floor(totalProfit / buyQty)
            local avgBuy = math.ceil(totalCost / buyQty)

            -- Поправка на риск сгоревшего депозита (если передана функция расчёта депозита)
            local depRisk = (calcDepositFn and calcDepositFn(buyQty)) or 0
            local safeProfit = totalProfit - math.floor(baseFailProb * depRisk)
            -- Запас по марже: на дешёвых работает minProfitCopper (2s), на дорогих — minProfitPct% от цены продажи после 5% комиссии
            local netSell = sellPrice * 0.95
            local required = math.max(minProfitCopper, math.floor(netSell * minProfitPctNum / 100))
            local marginPct = (netSell > 0) and (profitPerUnit / netSell) or 0
            local marginPctInt = math.floor(marginPct * 100 + 0.5)

            if totalProfit <= 0 or profitPerUnit < required then
              NoteFail(55, "MARGIN", "мало маржи", string.format(
                "маржа %d%% (+%s/шт) < порога %d%% / %s",
                marginPctInt,
                profitPerUnit >= 0 and NS.FormatMoneyPlain(profitPerUnit) or ("-" .. NS.FormatMoneyPlain(math.abs(profitPerUnit))),
                math.floor(minProfitPctNum + 0.5),
                NS.FormatMoneyPlain(required)
              ))
            elseif autoLimit and safeProfit <= 0 then
              NoteFail(50, "SAFE_PROFIT", "риск депозита", string.format(
                "депозит съедает маржу (плюс +%s <= риска депа %s)",
                NS.FormatMoneyPlain(totalProfit), NS.FormatMoneyPlain(math.floor(baseFailProb * depRisk))
              ))
            else
              local roiPct = totalCost > 0 and math.floor((totalProfit / totalCost) * 100 + 0.5) or 0
              local candidate = {
                buyQty = buyQty,
                totalCost = totalCost,
                avgBuy = avgBuy,
                firstPrice = firstPrice,
                sellPrice = sellPrice,
                netSellPerUnit = netSellPerUnit,
                ahFee = ahFee,
                wallQty = wallQty,
                profitPerUnit = profitPerUnit,
                totalProfit = totalProfit,
                marginPct = marginPct,
                marginPctInt = marginPctInt,
                requiredProfitPerUnit = required,
                safeProfit = safeProfit,
                depRisk = depRisk,
                safeCap = safeCap,
                effectiveMaxQty = effectiveMaxQty,
                autoLimited = autoLimit,
                roiPct = roiPct,
                buyLevelsCount = targetIdx - 1,
                targetIdx = targetIdx,
                steps = rawSteps,
                levels = levels,
              }

              local candScore = autoLimit and candidate.safeProfit or candidate.totalProfit
              local bestScore = best and (autoLimit and best.safeProfit or best.totalProfit) or -1
              if (not best)
                or (candScore > bestScore)
                or (candScore == bestScore and candidate.profitPerUnit > best.profitPerUnit)
              then
                best = candidate
              end
            end
          end
        end
      end
    end
  end

  if best then
    return best, nil
  end
  return nil, bestFail or { code = "NO_DEAL", short = "нет дырки", reason = "выгодной дырки по текущим фильтрам нет" }
end
