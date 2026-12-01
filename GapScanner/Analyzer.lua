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
-- levels[i] = { price = unitPrice, qty = totalQtyAtPrice, isOwner = bool }
function NS.Analyzer.BuildLevelsFromAH(itemID)
  local num = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
  if num == 0 then
    return {}
  end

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

      if lastLevel and lastLevel.price == info.unitPrice then
        lastLevel.qty = lastLevel.qty + info.quantity
        if isOwner then
          lastLevel.isOwner = true
        end
      else
        lastLevel = {
          price = info.unitPrice,
          qty = info.quantity,
          isOwner = isOwner,
        }
        table.insert(levels, lastLevel)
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
-- Возвращает таблицу deal или nil, если выгодной дырки под фильтры нет.
function NS.Analyzer.AnalyzeOrderBook(levels, cfg)
  if not levels or #levels < 2 then
    return nil
  end

  -- Если наш лот уже самый дешёвый, покупать самого себя нельзя
  if levels[1].isOwner then
    return nil
  end

  local minProfitCopper = (cfg and cfg.minProfitCopper) or 500      -- по умолчанию 5s
  local maxBudgetCopper = (cfg and cfg.maxBudgetCopper) or 100000   -- по умолчанию 10g (0 = без лимита)
  local maxBuyQty       = (cfg and cfg.maxBuyQty) or 40             -- по умолчанию до 40 шт за раз
  local refPrice        = (cfg and cfg.refPrice) or 0               -- ориентировочная рыночная цена товара
  local autoLimit       = (cfg and cfg.autoLimit) and true or false -- сбалансированный авто-лимит под спрос
  local itemSpd         = (cfg and cfg.spd) or 0
  local itemRate        = (cfg and cfg.rate) or 0
  local itemInBag       = (cfg and cfg.inBag) or 0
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

  -- G1: ЯКОРЬ ВХОДА — отклоняем сделку, если firstPrice > anchor * 1.35
  -- anchor = min(refPrice, ownSaleStats.p50 за 14д при >= 8 шт)
  local entryAnchor = (refPrice and refPrice > 0) and refPrice or nil
  if ownSaleStats and (ownSaleStats.units or 0) >= 8 and (ownSaleStats.p50 or 0) > 0 then
    if (not entryAnchor) or ownSaleStats.p50 < entryAnchor then
      entryAnchor = ownSaleStats.p50
    end
  end
  if cfg and cfg.entryAnchor and cfg.entryAnchor > 0 then
    if (not entryAnchor) or cfg.entryAnchor < entryAnchor then
      entryAnchor = cfg.entryAnchor
    end
  end
  if (not (cfg and cfg.ignoreEntryAnchor)) and entryAnchor and entryAnchor > 0 then
    local maxEntry = math.floor(entryAnchor * 1.35 + 0.5)
    if firstPrice > maxEntry then
      local overPct = math.floor(((firstPrice - entryAnchor) / entryAnchor) * 100 + 0.5)
      return nil, {
        code = "ANCHOR",
        firstPrice = firstPrice,
        anchor = entryAnchor,
        maxEntry = maxEntry,
        overPct = overPct,
        reason = string.format(
          "Якорь входа: %s > +35%% к якорю %s (+%d%% — риск хая!)",
          NS.FormatMoneyPlain(firstPrice),
          NS.FormatMoneyPlain(entryAnchor),
          overPct
        ),
      }
    end
  end

  local safeCap, effectiveMaxQty = maxBuyQty, maxBuyQty
  if autoLimit then
    safeCap, effectiveMaxQty = NS.Analyzer.ComputeSafeQty(itemSpd, itemRate, maxBuyQty, itemInBag)
    if effectiveMaxQty <= 0 then
      -- Уже полный безопасный запас этого товара в сумке — не перезакупаем!
      return nil, { code = "AUTOLIMIT", reason = "Авто-лимит: запас этого товара в сумке уже заполнен." }
    end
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

  local best = nil
  -- Минимальная маржа отдельного уровня при autoLimit (отсекает слабые хвосты с копеечным плюсом)
  local minStepProfit = autoLimit and math.floor(minProfitCopper * 0.5) or 1

  for targetIdx = 2, maxLevelsScan do
    local targetLevel = levels[targetIdx]
    local sellPrice = targetLevel.price
    local netSellPerUnit = math.floor(sellPrice * 0.95)

    -- 0. Анти-тролль защита + потолок по СВОЕЙ истории продаж (B1 сильнее эвристики 3x/2.5x!)
    local isOwnPhantom = (ownCapPrice ~= nil) and (sellPrice > ownCapPrice)
    if sellPrice <= maxSaneSell and not isOwnPhantom then
      -- 1. Проверяем, что это настоящая стена (двухуровневый конфиг: >= minWallRich для >=1g, >= minWallBase для обычных)
      local minWallQty = (sellPrice >= 10000) and minWallRich or minWallBase
      local wallQty = 0
      local wallCapPrice = math.floor(sellPrice * 1.08)
      for w = targetIdx, #levels do
        if levels[w].price <= wallCapPrice then
          wallQty = wallQty + levels[w].qty
        else
          break
        end
      end

      if wallQty >= minWallQty then
        -- 2. Суммируем уровни 1 .. targetIdx - 1, которые придётся выкупить
        local buyQty = 0
        local totalCost = 0
        local hasOwnerInBuy = false
        local allLevelsProfitable = true
        local steps = {}

        for j = 1, targetIdx - 1 do
          local lv = levels[j]
          if lv.isOwner then
            hasOwnerInBuy = true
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
          -- Также считаем реальный профит, если остановиться именно на этом уровне и продать по цене СЛЕДУЮЩЕГО уровня!
          local nextLvPrice = (levels[j + 1] and levels[j + 1].price) or sellPrice
          local nextGross = nextLvPrice * buyQty
          local nextNet = nextGross - math.floor(nextGross * 0.05)
          table.insert(steps, {
            levelIdx = j,
            qty = buyQty,
            cost = totalCost,
            profit = stepNet - totalCost,             -- профит по стене (если доберёшь до стены)
            nextSellPrice = nextLvPrice,              -- цена продажи, если остановишься прямо здесь
            stopHereProfit = nextNet - totalCost,     -- честный профит, если НЕ трогать более высокие уровни!
            price = lv.price,
          })
        end

        if not hasOwnerInBuy and allLevelsProfitable and buyQty > 0 then
          local budgetOk = (maxBudgetCopper <= 0) or (totalCost <= maxBudgetCopper)
          local qtyLimit = autoLimit and effectiveMaxQty or maxBuyQty
          local qtyOk = (qtyLimit <= 0) or (buyQty <= qtyLimit)

          if budgetOk and qtyOk then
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

            if totalProfit > 0 and profitPerUnit >= minProfitCopper and (not autoLimit or safeProfit > 0) then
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
                safeProfit = safeProfit,
                depRisk = depRisk,
                safeCap = safeCap,
                effectiveMaxQty = effectiveMaxQty,
                autoLimited = autoLimit,
                roiPct = roiPct,
                buyLevelsCount = targetIdx - 1,
                targetIdx = targetIdx,
                steps = steps,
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

  return best
end
