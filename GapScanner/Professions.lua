-- Professions.lua: калькулятор прокачки профессий 1-300 + порядок по этапам + сравнение сырьё vs полуфабрикат + живые цены АН + импорт гайдов
local _, NS = ...

local Profs = {}
NS.Professions = Profs

local BACKDROP_MAIN = {
  bgFile = "Interface\\Buttons\\WHITE8X8",
  edgeFile = "Interface\\Buttons\\WHITE8X8",
  edgeSize = 1,
}

-- Безопасные обёртки API WoW Classic / Retail / Forever
local function GetItemCountSafe(id)
  if C_Item and C_Item.GetItemCount then
    return C_Item.GetItemCount(id, false) or 0
  end
  if GetItemCount then
    return GetItemCount(id, false) or 0
  end
  return 0
end

local function GetItemIconSafe(id)
  if C_Item and C_Item.GetItemIconByID then
    return C_Item.GetItemIconByID(id)
  end
  if GetItemIcon then
    return GetItemIcon(id)
  end
  return nil
end

-- Справочник базовых вендорских предметов (чтобы не переплачивать на аукционе!)
local VENDOR_ITEMS = {
  [3371]  = { name = "Пустая колба",          vendorPrice = 5 },
  [3372]  = { name = "Освинцованная колба",   vendorPrice = 40 },
  [8925]  = { name = "Хрустальная колба",     vendorPrice = 500 },
  [2320]  = { name = "Грубая нить",           vendorPrice = 10 },
  [2321]  = { name = "Тонкая нить",           vendorPrice = 100 },
  [4291]  = { name = "Шелковая нить",         vendorPrice = 500 },
  [8343]  = { name = "Толстая шелковая нить", vendorPrice = 2000 },
  [14341] = { name = "Руническая нить",       vendorPrice = 5000 },
  [2324]  = { name = "Отбеливатель",          vendorPrice = 25 },
  [2604]  = { name = "Красная краска",        vendorPrice = 50 },
  [6260]  = { name = "Синяя краска",          vendorPrice = 50 },
  [4342]  = { name = "Фиолетовая краска",     vendorPrice = 100 },
  [2325]  = { name = "Черная краска",         vendorPrice = 1000 },
  [2880]  = { name = "Слабый плавень",        vendorPrice = 100 },
  [3466]  = { name = "Сильный плавень",       vendorPrice = 2000 },
  [3857]  = { name = "Уголь",                 vendorPrice = 500 },
  [4289]  = { name = "Соль",                  vendorPrice = 50 },
  [2678]  = { name = "Пряные травы",          vendorPrice = 10 },
  [2692]  = { name = "Острые специи",         vendorPrice = 40 },
  [3713]  = { name = "Ароматные специи",      vendorPrice = 160 },
  [4399]  = { name = "Деревянное ложе",       vendorPrice = 200 },
  [4400]  = { name = "Тяжелое ложе",          vendorPrice = 2000 },
  [6217]  = { name = "Медный жезл",           vendorPrice = 124 },
}

-- Сравнение «Сырьё ↔ Готовый полуфабрикат» для Портняжки, Кожи, Кузнечки и Инженерки
-- key = itemID основного реагента в гайде; для одной профессии может быть свой вариант (по profKey)
-- ratio = сколько штук основного реагента идёт на 1 единицу альтернативы (если altIsRaw = true, то наоборот: сколько сырья на 1 шт основного!)
local ALT_COMPARISONS = {
  -- Портняжка: Ткань vs Готовый рулон
  tailoring = {
    [2589]  = { altId = 2996,  altName = "Рулон льняной ткани",    ratio = 2, skillTip = "На 1–45 рулоны дают навык; после 45 бери рулоны, если дешевле!" },
    [2592]  = { altId = 2997,  altName = "Рулон шерсти",           ratio = 3, skillTip = "На 75–105 рулоны дают навык; после 105 бери рулоны, если дешевле!" },
    [4306]  = { altId = 4305,  altName = "Рулон шелка",            ratio = 4, skillTip = "На 125–145 рулоны дают навык; после 145 выгодно брать готовые рулоны!" },
    [4338]  = { altId = 4339,  altName = "Рулон магической ткани", ratio = 5, skillTip = "На 175–185 рулоны дают навык; на 185–250 бери готовые, если дешевле!" },
    [14047] = { altId = 14048, altName = "Рулон рунной ткани",     ratio = 5, skillTip = "На 250–260 рулоны дают навык; на 260–300 бери готовые, если дешевле!" },
  },
  -- Кожевничество: Кожа высшего грейда vs перекрафт из младшей / Шкура vs Обработанная шкура
  leatherworking = {
    [2319] = { altId = 2318, altName = "Тонкая кожа (сшить 3->1)",  ratio = 3, altIsRaw = true, skillTip = "3x Тонкая кожа = 1x Жесткая кожа (крафтится кожевником с 100)" },
    [4234] = { altId = 2319, altName = "Жесткая кожа (сшить 5->1)", ratio = 5, altIsRaw = true, skillTip = "5x Жесткая кожа = 1x Толстая кожа (крафтится кожевником с 150)" },
    [4304] = { altId = 4234, altName = "Толстая кожа (сшить 6->1)", ratio = 6, altIsRaw = true, skillTip = "6x Толстая кожа = 1x Плотная кожа (крафтится кожевником с 200)" },
    [8170] = { altId = 4304, altName = "Плотная кожа (сшить 6->1)", ratio = 6, altIsRaw = true, skillTip = "6x Плотная кожа = 1x Грубая кожа (крафтится кожевником с 250)" },
    [4232] = { altId = 4233, altName = "Обработанная средняя шкура", ratio = 1, extraVendor = 50,  skillTip = "1x Средняя шкура + Соль (50c) vs готовая Обработанная шкура" },
    [4235] = { altId = 4236, altName = "Обработанная тяжелая шкура", ratio = 1, extraVendor = 150, skillTip = "1x Тяжелая шкура + 3x Соль (1s 50c) vs готовая Обработанная шкура" },
  },
  -- Кузнечное дело: Слиток vs Руда (если есть Горное) + Камень vs Готовый шлифовальный камень
  blacksmithing = {
    [2840]  = { altId = 2770,  altName = "Медная руда (выплавка)",     ratio = 1, altIsRaw = true, skillTip = "Если есть Горное дело: сравни слиток с 1x Медной рудой!" },
    [3575]  = { altId = 2772,  altName = "Железная руда (выплавка)",   ratio = 1, altIsRaw = true, skillTip = "Если есть Горное дело: сравни слиток с 1x Железной рудой!" },
    [3860]  = { altId = 3858,  altName = "Мифриловая руда (выплавка)", ratio = 1, altIsRaw = true, skillTip = "Если есть Горное дело: сравни слиток с 1x Мифриловой рудой!" },
    [12359] = { altId = 10620, altName = "Ториевая руда (выплавка)",   ratio = 1, altIsRaw = true, skillTip = "Если есть Горное дело: сравни слиток с 1x Ториевой рудой!" },
    [2838]  = { altId = 3486,  altName = "Тяжелый шлифовальный камень", ratio = 3, skillTip = "3x Тяжелый камень = 1x Шлиф. камень (на 125–150 даёт навык!)" },
    [7912]  = { altId = 7966,  altName = "Твердый шлифовальный камень", ratio = 4, skillTip = "4x Твердый камень = 1x Шлиф. камень (на 200–215 даёт навык!)" },
    [12365] = { altId = 12644, altName = "Массивный шлифовальный камень", ratio = 4, skillTip = "4x Массивный камень = 1x Шлиф. камень" },
  },
  -- Инженерное дело: Камень vs Готовый порох + Слитки vs Руда
  engineering = {
    [2835]  = { altId = 4357,  altName = "Грубый порох",            ratio = 1, skillTip = "1x Грубый камень = 1x Порох (на 1–40 даёт навык; позже бери готовый!)" },
    [2836]  = { altId = 4364,  altName = "Низкосортный порох",      ratio = 1, skillTip = "1x Необраб. камень = 1x Порох (на 75–95 даёт навык!)" },
    [2838]  = { altId = 4377,  altName = "Тяжелый порох",           ratio = 1, skillTip = "1x Тяжелый камень = 1x Порох (на 125–145 даёт навык!)" },
    [7912]  = { altId = 10505, altName = "Твердый порох",           ratio = 2, skillTip = "2x Твердый камень = 1x Твердый порох (на 175–195 даёт навык!)" },
    [12365] = { altId = 15992, altName = "Концентрированный порох", ratio = 2, skillTip = "2x Массивный камень = 1x Порох (на 250–260 даёт навык!)" },
    [2840]  = { altId = 2770,  altName = "Медная руда (выплавка)",  ratio = 1, altIsRaw = true, skillTip = "Сравнение слитка с 1x Медной рудой (если есть Горное дело)" },
    [3575]  = { altId = 2772,  altName = "Железная руда (выплавка)", ratio = 1, altIsRaw = true, skillTip = "Сравнение слитка с 1x Железной рудой (если есть Горное дело)" },
    [3860]  = { altId = 3858,  altName = "Мифриловая руда (выплавка)", ratio = 1, altIsRaw = true, skillTip = "Сравнение слитка с 1x Мифриловой рудой" },
    [12359] = { altId = 10620, altName = "Ториевая руда (выплавка)", ratio = 1, altIsRaw = true, skillTip = "Сравнение слитка с 1x Ториевой рудой" },
  },
}

local TIER_SHORT = {
  [1] = "1–75",
  [2] = "75–150",
  [3] = "150–225",
  [4] = "225–300",
}

-- Встроенные классические гайды прокачки 1-300 (реагенты внутри каждого тира идут строго в порядке использования!)
local BUILTIN_GUIDES = {
  {
    key = "alchemy",
    name = "Алхимия",
    short = "Алхимия",
    tiers = {
      [1] = {
        label = "1–75 (Ученик)",
        steps = {
          { range = "1–60",  craft = "Крохотное лечебное зелье (x60)", src = "Тренер" },
          { range = "60–75", craft = "Малое лечебное зелье (x20)",     src = "Тренер" },
        },
        mats = {
          { id = 2447, name = "Мироцвет",            qty = 60 },
          { id = 765,  name = "Сребролист",          qty = 60 },
          { id = 3371, name = "Пустая колба",        qty = 80, vendor = true },
          { id = 2450, name = "Остротерн",           qty = 20 },
        },
      },
      [2] = {
        label = "75–150 (Подмастерье)",
        steps = {
          { range = "75–110",  craft = "Малое лечебное зелье (x35)",    src = "Тренер" },
          { range = "110–140", craft = "Лечебное зелье (x35)",          src = "Тренер" },
          { range = "140–155", craft = "Малое зелье маны (x20)",        src = "Тренер" },
        },
        mats = {
          { id = 2450, name = "Остротерн",           qty = 70 },
          { id = 3371, name = "Пустая колба",        qty = 35, vendor = true },
          { id = 2453, name = "Синячник",            qty = 35 },
          { id = 3372, name = "Освинцованная колба", qty = 55, vendor = true },
          { id = 785,  name = "Магороза",            qty = 20 },
          { id = 3820, name = "Удавник",             qty = 20 },
        },
      },
      [3] = {
        label = "150–225 (Умелец)",
        steps = {
          { range = "150–185", craft = "Сильное лечебное зелье (x35)",  src = "Тренер" },
          { range = "185–215", craft = "Эликсир ловкости (x35)",        src = "Тренер" },
          { range = "215–225", craft = "Сильный эликсир защиты (x15)",  src = "Тренер" },
        },
        mats = {
          { id = 3357, name = "Жизнекорень",         qty = 35 },
          { id = 3356, name = "Королевская кровь",   qty = 35 },
          { id = 3372, name = "Освинцованная колба", qty = 85, vendor = true },
          { id = 3820, name = "Удавник",             qty = 35 },
          { id = 3821, name = "Златошип",            qty = 50 },
          { id = 3355, name = "Дикий сталецвет",     qty = 15 },
        },
      },
      [4] = {
        label = "225–300 (Искусник)",
        steps = {
          { range = "225–240", craft = "Сильный эликсир защиты (x15)",       src = "Тренер" },
          { range = "240–265", craft = "Превосходное лечебное зелье (x30)", src = "Тренер" },
          { range = "265–285", craft = "Сильный эликсир интеллекта (x25)",  src = "Тренер" },
          { range = "285–300", craft = "Сильнейшее лечебное зелье (x20)",   src = "Вендор рецепта (Зимние Ключи)" },
        },
        mats = {
          { id = 3355,  name = "Дикий сталецвет",          qty = 15 },
          { id = 3821,  name = "Златошип",                 qty = 15 },
          { id = 8838,  name = "Солнечник",                qty = 30 },
          { id = 3358,  name = "Кадгаров ус",              qty = 55 },
          { id = 8839,  name = "Пастушья сумка",           qty = 25 },
          { id = 13464, name = "Золотой сансам",           qty = 40 },
          { id = 13465, name = "Горный серебряный шалфей", qty = 20 },
          { id = 8925,  name = "Хрустальная колба",        qty = 90, vendor = true },
        },
      },
    },
  },
  {
    key = "tailoring",
    name = "Портняжное дело",
    short = "Портняжка",
    tiers = {
      [1] = {
        label = "1–75 (Ученик)",
        steps = {
          { range = "1–45",  craft = "Рулон льняной ткани (x80 = 160 льна)", src = "Тренер" },
          { range = "45–70", craft = "Льняной пояс (x30)",                   src = "Тренер" },
          { range = "70–75", craft = "Усиленная льняная накидка (x6)",       src = "Тренер" },
        },
        mats = {
          { id = 2589, name = "Льняной материал", qty = 160 },
          { id = 2320, name = "Грубая нить",      qty = 50, vendor = true },
        },
      },
      [2] = {
        label = "75–150 (Подмастерье)",
        steps = {
          { range = "75–105",  craft = "Рулон шерсти (x65 = 195 шерсти)", src = "Тренер" },
          { range = "105–110", craft = "Серая шерстяная рубашка (x5)",    src = "Тренер" },
          { range = "110–125", craft = "Шерстяные наплечники (x18)",      src = "Тренер" },
          { range = "125–145", craft = "Рулон шелка (x140 = 560 шелка)",  src = "Тренер" },
          { range = "145–150", craft = "Лазурный шелковый капюшон (x8)",  src = "Тренер" },
        },
        mats = {
          { id = 2592, name = "Шерсть",            qty = 200 },
          { id = 2321, name = "Тонкая нить",       qty = 45, vendor = true },
          { id = 4306, name = "Шелковый материал", qty = 560 },
          { id = 6260, name = "Синяя краска",      qty = 16, vendor = true },
        },
      },
      [3] = {
        label = "150–225 (Умелец)",
        steps = {
          { range = "150–160", craft = "Лазурный шелковый капюшон (x10)",    src = "Тренер" },
          { range = "160–170", craft = "Шелковая головная повязка (x12)",    src = "Тренер" },
          { range = "170–175", craft = "Строгая белая рубашка (x6)",         src = "Тренер" },
          { range = "175–185", craft = "Рулон маг. ткани (x110 = 550 ткани)", src = "Тренер" },
          { range = "185–205", craft = "Багровый шелковый жилет (x22)",      src = "Тренер" },
          { range = "205–215", craft = "Багровые шелковые бриджи (x12)",     src = "Тренер" },
          { range = "215–225", craft = "Черные штаны из маг. ткани (x12)",   src = "Тренер" },
        },
        mats = {
          { id = 4306, name = "Шелковый материал", qty = 220 },
          { id = 4291, name = "Шелковая нить",     qty = 75, vendor = true },
          { id = 2324, name = "Отбеливатель",      qty = 12, vendor = true },
          { id = 4338, name = "Магическая ткань",  qty = 550 },
          { id = 2604, name = "Красная краска",    qty = 68, vendor = true },
        },
      },
      [4] = {
        label = "225–300 (Искусник)",
        steps = {
          { range = "225–240", craft = "Перчатки из маг. ткани (x18)",             src = "Тренер" },
          { range = "240–250", craft = "Головная повязка из маг. ткани (x12)",     src = "Тренер" },
          { range = "250–260", craft = "Рулон рунной ткани (x180 = 900 ткани)",    src = "Тренер" },
          { range = "260–280", craft = "Пояс из рунной ткани (x24)",               src = "Тренер" },
          { range = "280–300", craft = "Перчатки / Повязка из рунной ткани (x25)", src = "Вендор рецепта (Куия, Зимние Ключи)" },
        },
        mats = {
          { id = 4338,  name = "Магическая ткань",      qty = 180 },
          { id = 8343,  name = "Толстая шелковая нить", qty = 60, vendor = true },
          { id = 14047, name = "Рунная ткань",          qty = 900 },
          { id = 14341, name = "Руническая нить",       qty = 45, vendor = true },
        },
      },
    },
  },
  {
    key = "blacksmithing",
    name = "Кузнечное дело",
    short = "Кузнечка",
    tiers = {
      [1] = {
        label = "1–75 (Ученик)",
        steps = {
          { range = "1–30",  craft = "Грубое точило (x35)",              src = "Тренер" },
          { range = "30–65", craft = "Грубый шлифовальный камень (x45)", src = "Тренер" },
          { range = "65–75", craft = "Необработанное точило (x15)",      src = "Тренер" },
        },
        mats = {
          { id = 2835, name = "Грубый камень",          qty = 125 },
          { id = 2840, name = "Медный слиток",          qty = 50 },
          { id = 2836, name = "Необработанный камень",  qty = 15 },
        },
      },
      [2] = {
        label = "75–150 (Подмастерье)",
        steps = {
          { range = "75–90",   craft = "Необработанный шлиф. камень (x25)", src = "Тренер" },
          { range = "90–105",  craft = "Рунические медные наручи (x18)",    src = "Тренер" },
          { range = "105–125", craft = "Грубые бронзовые поножи (x22)",     src = "Тренер" },
          { range = "125–150", craft = "Тяжелый шлифовальный камень (x35)", src = "Тренер" },
        },
        mats = {
          { id = 2836, name = "Необработанный камень", qty = 50 },
          { id = 2840, name = "Медный слиток",         qty = 140 },
          { id = 2841, name = "Бронзовый слиток",      qty = 135 },
          { id = 2838, name = "Тяжелый камень",        qty = 105 },
        },
      },
      [3] = {
        label = "150–225 (Умелец)",
        steps = {
          { range = "150–165", craft = "Золотая отмычка (x18)",              src = "Тренер" },
          { range = "165–190", craft = "Зеленые железные наручи (x28)",      src = "Тренер" },
          { range = "190–200", craft = "Золотые чешуйчатые наручи (x12)",    src = "Тренер" },
          { range = "200–215", craft = "Твердый шлифовальный камень (x25)",  src = "Тренер" },
          { range = "215–225", craft = "Тяжелые мифриловые рукавицы (x12)",  src = "Тренер" },
        },
        mats = {
          { id = 3577, name = "Золотой слиток",   qty = 20 },
          { id = 3575, name = "Железный слиток",  qty = 170 },
          { id = 6260, name = "Синяя краска",     qty = 28, vendor = true },
          { id = 3859, name = "Стальной слиток",  qty = 60 },
          { id = 7912, name = "Твердый камень",   qty = 100 },
          { id = 3860, name = "Мифриловый слиток", qty = 75 },
        },
      },
      [4] = {
        label = "225–300 (Искусник)",
        steps = {
          { range = "225–250", craft = "Мифриловые шпоры / Наручи (x30)",        src = "Тренер / Аукцион" },
          { range = "250–260", craft = "Массивное точило (x15)",                 src = "Тренер" },
          { range = "260–275", craft = "Ториевые наручи (x20)",                  src = "Аукцион / Дроп" },
          { range = "275–300", craft = "Императорские латные наручи/сапоги (x30)", src = "Квест (Танарис)" },
        },
        mats = {
          { id = 3860,  name = "Мифриловый слиток", qty = 240 },
          { id = 4338,  name = "Магическая ткань",  qty = 60 },
          { id = 12365, name = "Массивный камень",  qty = 30 },
          { id = 12359, name = "Ториевый слиток",   qty = 450 },
        },
      },
    },
  },
  {
    key = "engineering",
    name = "Инженерное дело",
    short = "Инженерка",
    tiers = {
      [1] = {
        label = "1–75 (Ученик)",
        steps = {
          { range = "1–40",  craft = "Грубый порох (x60)",          src = "Тренер" },
          { range = "40–50", craft = "Горсть медных винтов (x20)",  src = "Тренер" },
          { range = "50–75", craft = "Медная труба / Бомба (x30)",  src = "Тренер" },
        },
        mats = {
          { id = 2835, name = "Грубый камень",  qty = 60 },
          { id = 2840, name = "Медный слиток",  qty = 80 },
          { id = 2880, name = "Слабый плавень", qty = 25, vendor = true },
        },
      },
      [2] = {
        label = "75–150 (Подмастерье)",
        steps = {
          { range = "75–95",   craft = "Низкосортный порох (x40)",      src = "Тренер" },
          { range = "95–105",  craft = "Серебряный контакт (x15)",      src = "Тренер" },
          { range = "105–125", craft = "Бронзовая труба (x25)",         src = "Тренер" },
          { range = "125–150", craft = "Тяжелый порох + Бронз. механизм (x30)", src = "Тренер" },
        },
        mats = {
          { id = 2836, name = "Необработанный камень", qty = 60 },
          { id = 2842, name = "Серебряный слиток",     qty = 15 },
          { id = 2841, name = "Бронзовый слиток",      qty = 100 },
          { id = 2880, name = "Слабый плавень",        qty = 25, vendor = true },
          { id = 2838, name = "Тяжелый камень",        qty = 60 },
          { id = 2592, name = "Шерсть",                qty = 30 },
        },
      },
      [3] = {
        label = "150–225 (Умелец)",
        steps = {
          { range = "150–175", craft = "Синяя ракета / Железная стойка (x30)", src = "Тренер" },
          { range = "175–195", craft = "Твердый порох (x60)",                  src = "Тренер" },
          { range = "195–210", craft = "Мифриловая труба (x18)",               src = "Тренер" },
          { range = "210–225", craft = "Нестабильный пусковой механизм (x20)", src = "Тренер" },
        },
        mats = {
          { id = 3575, name = "Железный слиток",   qty = 40 },
          { id = 4306, name = "Шелковый материал", qty = 30 },
          { id = 7912, name = "Твердый камень",    qty = 120 },
          { id = 3860, name = "Мифриловый слиток", qty = 100 },
          { id = 4338, name = "Магическая ткань",  qty = 20 },
        },
      },
      [4] = {
        label = "225–300 (Искусник)",
        steps = {
          { range = "225–250", craft = "Мифриловая обшивка + Взрывная бомба (x30)", src = "Тренер" },
          { range = "250–260", craft = "Концентрированный порох (x20)",             src = "Тренер" },
          { range = "260–285", craft = "Ториевое устройство (x30)",                 src = "Вендор рецепта (Круговзор)" },
          { range = "285–300", craft = "Ториевая труба / Патроны (x20)",            src = "Вендор рецепта (Круговзор)" },
        },
        mats = {
          { id = 3860,  name = "Мифриловый слиток", qty = 110 },
          { id = 12365, name = "Массивный камень",  qty = 40 },
          { id = 12359, name = "Ториевый слиток",   qty = 210 },
          { id = 14047, name = "Рунная ткань",      qty = 35 },
        },
      },
    },
  },
  {
    key = "leatherworking",
    name = "Кожевничество",
    short = "Кожа",
    tiers = {
      [1] = {
        label = "1–75 (Ученик)",
        steps = {
          { range = "1–45",  craft = "Накладки из тонкой кожи (x50)",     src = "Тренер" },
          { range = "45–55", craft = "Сшитый вручную кожаный плащ (x12)", src = "Тренер" },
          { range = "55–75", craft = "Тисненые кожаные перчатки (x22)",   src = "Тренер" },
        },
        mats = {
          { id = 2318, name = "Тонкая кожа", qty = 150 },
          { id = 2320, name = "Грубая нить", qty = 80, vendor = true },
        },
      },
      [2] = {
        label = "75–150 (Подмастерье)",
        steps = {
          { range = "75–100",  craft = "Обработанная средняя шкура (x20)",  src = "Тренер" },
          { range = "100–125", craft = "Тонкий кожаный пояс (x28)",         src = "Тренер" },
          { range = "125–150", craft = "Темный кожаный пояс / Штаны (x28)", src = "Тренер" },
        },
        mats = {
          { id = 4232, name = "Средняя шкура", qty = 20 },
          { id = 4289, name = "Соль",          qty = 20, vendor = true },
          { id = 2318, name = "Тонкая кожа",   qty = 140 },
          { id = 2319, name = "Жесткая кожа",  qty = 180 },
          { id = 2321, name = "Тонкая нить",   qty = 65, vendor = true },
        },
      },
      [3] = {
        label = "150–225 (Умелец)",
        steps = {
          { range = "150–180", craft = "Накладки из толстой кожи / Поножи (x35)", src = "Тренер" },
          { range = "180–205", craft = "Варварские наплечники / Штаны (x28)",     src = "Тренер" },
          { range = "205–225", craft = "Накладки из плотной кожи (x25)",          src = "Тренер" },
        },
        mats = {
          { id = 4235, name = "Тяжелая шкура", qty = 20 },
          { id = 4234, name = "Толстая кожа",  qty = 260 },
          { id = 4291, name = "Шелковая нить", qty = 75, vendor = true },
          { id = 4304, name = "Плотная кожа",  qty = 150 },
        },
      },
      [4] = {
        label = "225–300 (Искусник)",
        steps = {
          { range = "225–250", craft = "Ночная повязка / Штаны (x30)",   src = "Тренер" },
          { range = "250–265", craft = "Накладки из грубой кожи (x20)",  src = "Тренер" },
          { range = "265–285", craft = "Гибельные наручи (x25)",         src = "Вендор рецепта (Фералас)" },
          { range = "285–300", craft = "Гибельная повязка (x20)",        src = "Вендор рецепта (Фералас)" },
        },
        mats = {
          { id = 4304,  name = "Плотная кожа",          qty = 210 },
          { id = 8343,  name = "Толстая шелковая нить", qty = 50, vendor = true },
          { id = 8170,  name = "Грубая кожа",           qty = 450 },
          { id = 14341, name = "Руническая нить",       qty = 45, vendor = true },
        },
      },
    },
  },
  {
    key = "enchanting",
    name = "Наложение чар",
    short = "Чары",
    tiers = {
      [1] = {
        label = "1–75 (Ученик)",
        steps = {
          { range = "1–2",   craft = "Рунный медный жезл (x1)",             src = "Тренер" },
          { range = "2–50",  craft = "Чары для наручей - здоровье I (x50)", src = "Тренер" },
          { range = "50–75", craft = "Чары для наручей - здоровье/отр. (x30)", src = "Тренер" },
        },
        mats = {
          { id = 6217,  name = "Медный жезл",                 qty = 1, vendor = true },
          { id = 10940, name = "Странная пыль",               qty = 95 },
          { id = 10938, name = "Малая магическая субстанция", qty = 15 },
        },
      },
      [2] = {
        label = "75–150 (Подмастерье)",
        steps = {
          { range = "75–100",  craft = "Чары для наручей - выносливость I (x30)",  src = "Тренер" },
          { range = "100–135", craft = "Рунный серебряный жезл + Вынос. (x40)",    src = "Тренер" },
          { range = "135–150", craft = "Чары для наручей - выносливость II (x20)", src = "Тренер" },
        },
        mats = {
          { id = 10940, name = "Странная пыль",                 qty = 110 },
          { id = 10939, name = "Большая магическая субстанция", qty = 15 },
          { id = 11083, name = "Пыль духа",                     qty = 45 },
          { id = 10998, name = "Малая астральная субстанция",   qty = 20 },
        },
      },
      [3] = {
        label = "150–225 (Умелец)",
        steps = {
          { range = "150–185", craft = "Рунный золотой жезл + Наручи дух (x40)", src = "Тренер" },
          { range = "185–220", craft = "Чары для наручей - сила III (x40)",      src = "Тренер" },
          { range = "220–225", craft = "Чары для плаща - защита IV (x8)",        src = "Тренер" },
        },
        mats = {
          { id = 11083, name = "Пыль духа",                     qty = 100 },
          { id = 11082, name = "Великая астральная субстанция", qty = 15 },
          { id = 11137, name = "Пыль провидения",               qty = 140 },
          { id = 11134, name = "Малая таинственная субстанция", qty = 20 },
        },
      },
      [4] = {
        label = "225–300 (Искусник)",
        steps = {
          { range = "225–250", craft = "Чары для сапог - ловкость III (x30)",    src = "Тренер" },
          { range = "250–265", craft = "Простое масло маны (x20)",               src = "Вендор рецепта" },
          { range = "265–290", craft = "Чары для щита - выносливость IV (x30)",  src = "Вендор рецепта (Дарнас/Подгород)" },
          { range = "290–300", craft = "Чары для плаща - превосх. защита (x15)", src = "Вендор рецепта (Лунная поляна)" },
        },
        mats = {
          { id = 11137, name = "Пыль провидения",           qty = 80 },
          { id = 11176, name = "Сонная пыль",               qty = 230 },
          { id = 16204, name = "Пыль иллюзий",              qty = 120 },
          { id = 16203, name = "Великая Вечная субстанция", qty = 15 },
        },
      },
    },
  },
  {
    key = "cooking",
    name = "Кулинария",
    short = "Кулинария",
    tiers = {
      [1] = {
        label = "1–75 (Ученик)",
        steps = {
          { range = "1–40",  craft = "Пряный хлеб (x45)",                src = "Тренер" },
          { range = "40–75", craft = "Копченая медвежатина / Паук (x40)", src = "Тренер / Вендор рецепта" },
        },
        mats = {
          { id = 2678, name = "Пряные травы",          qty = 45, vendor = true },
          { id = 1081, name = "Хрустящее паучье мясо", qty = 40 },
        },
      },
      [2] = {
        label = "75–150 (Подмастерье)",
        steps = {
          { range = "75–125",  craft = "Пирожок с мясом краба / Волк (x55)", src = "Вендор рецепта" },
          { range = "125–150", craft = "Нежная волчатина / Медведь (x35)",   src = "Вендор рецепта" },
        },
        mats = {
          { id = 3730, name = "Мясо большого медведя", qty = 45 },
          { id = 2251, name = "Липкая паучья лапка",   qty = 45 },
          { id = 2692, name = "Острые специи",         qty = 50, vendor = true },
        },
      },
      [3] = {
        label = "150–225 (Умелец)",
        steps = {
          { range = "150–175", craft = "Бифштекс из львятины (x30)",        src = "Вендор рецепта" },
          { range = "175–225", craft = "Жареный ящер / Черепаший суп (x55)", src = "Вендор рецепта" },
        },
        mats = {
          { id = 3731,  name = "Мясо льва",           qty = 35 },
          { id = 12203, name = "Красное волчье мясо", qty = 55 },
          { id = 3713,  name = "Ароматные специи",    qty = 60, vendor = true },
        },
      },
      [4] = {
        label = "225–300 (Искусник)",
        steps = {
          { range = "225–250", craft = "Омлет с монстром (x35)",         src = "Вендор рецепта (Танарис)" },
          { range = "250–285", craft = "Жареная желтохвостка (x45)",     src = "Вендор рецепта (Танарис)" },
          { range = "285–300", craft = "Копченые пустынные клецки (x20)", src = "Квест (Силитус)" },
        },
        mats = {
          { id = 12207, name = "Гигантское яйцо",            qty = 35 },
          { id = 4603,  name = "Сырой пятнистый желтохвост", qty = 45 },
          { id = 13760, name = "Сырой радужный лосось",      qty = 30 },
          { id = 3713,  name = "Ароматные специи",           qty = 50, vendor = true },
        },
      },
    },
  },
  {
    key = "firstaid",
    name = "Первая помощь",
    short = "Перв.пом.",
    tiers = {
      [1] = {
        label = "1–75 (Ученик)",
        steps = {
          { range = "1–40",  craft = "Льняные бинты (x50)",         src = "Тренер" },
          { range = "40–75", craft = "Плотные льняные бинты (x45)", src = "Тренер" },
        },
        mats = {
          { id = 2589, name = "Льняной материал", qty = 140 },
        },
      },
      [2] = {
        label = "75–150 (Подмастерье)",
        steps = {
          { range = "75–115",  craft = "Шерстяные бинты (x50)",         src = "Тренер" },
          { range = "115–150", craft = "Плотные шерстяные бинты (x45)", src = "Тренер" },
        },
        mats = {
          { id = 2592, name = "Шерсть", qty = 140 },
        },
      },
      [3] = {
        label = "150–225 (Умелец)",
        steps = {
          { range = "150–180", craft = "Шелковые бинты (x40)",         src = "Книга (Нагорье Арати / Пылевые топи)" },
          { range = "180–210", craft = "Плотные шелковые бинты (x40)", src = "Книга" },
          { range = "210–225", craft = "Бинты из маг. ткани (x25)",    src = "Книга" },
        },
        mats = {
          { id = 4306, name = "Шелковый материал", qty = 120 },
          { id = 4338, name = "Магическая ткань",  qty = 30 },
        },
      },
      [4] = {
        label = "225–300 (Искусник)",
        steps = {
          { range = "225–240", craft = "Бинты из маг. ткани (x20)",          src = "Квест (Пылевые топи / Арати)" },
          { range = "240–260", craft = "Плотные бинты из маг. ткани (x30)",  src = "Тренер искусника" },
          { range = "260–290", craft = "Бинты из рунной ткани (x40)",        src = "Тренер искусника" },
          { range = "290–300", craft = "Плотные бинты из рунной ткани (x20)", src = "Тренер искусника" },
        },
        mats = {
          { id = 4338,  name = "Магическая ткань", qty = 80 },
          { id = 14047, name = "Рунная ткань",     qty = 80 },
        },
      },
    },
  },
}

-- Индекс для быстрого поиска ItemID по имени
local nameToItem = nil
local idToMeta = nil

local function NormalizeName(s)
  if not s then return "" end
  local out = s:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
  out = out:gsub("ё", "е"):gsub("Ё", "Е")
  return string.lower(out)
end

local function EnsureItemIndex()
  if nameToItem then return end
  nameToItem = {}
  idToMeta = {}

  if NS.Catalog and NS.Catalog.Categories then
    for _, cat in ipairs(NS.Catalog.Categories) do
      for _, it in ipairs(cat.items) do
        idToMeta[it.id] = { id = it.id, name = it.name, ref = it.ref or 0 }
        nameToItem[NormalizeName(it.name)] = idToMeta[it.id]
      end
    end
  end

  for id, v in pairs(VENDOR_ITEMS) do
    local meta = idToMeta[id] or { id = id, name = v.name, ref = v.vendorPrice }
    meta.vendor = true
    meta.vendorPrice = v.vendorPrice
    idToMeta[id] = meta
    nameToItem[NormalizeName(v.name)] = meta
  end

  for _, g in ipairs(BUILTIN_GUIDES) do
    for _, t in pairs(g.tiers) do
      for _, m in ipairs(t.mats) do
        local meta = idToMeta[m.id] or { id = m.id, name = m.name, ref = 0 }
        if m.vendor then
          meta.vendor = true
          meta.vendorPrice = (VENDOR_ITEMS[m.id] and VENDOR_ITEMS[m.id].vendorPrice) or meta.vendorPrice or 50
        end
        idToMeta[m.id] = meta
        nameToItem[NormalizeName(m.name)] = meta
      end
    end
  end

  for _, pairsMap in pairs(ALT_COMPARISONS) do
    for _, ap in pairs(pairsMap) do
      if ap.altId and not idToMeta[ap.altId] then
        idToMeta[ap.altId] = { id = ap.altId, name = ap.altName, ref = 0 }
        nameToItem[NormalizeName(ap.altName)] = idToMeta[ap.altId]
      end
    end
  end
end

-- Расчёт реальной стоимости покупки needQty штук по живому стакану (учитывает уровни!)
local function ComputeBookBuyCost(levels, needQty)
  if not levels or #levels == 0 or needQty <= 0 then
    return nil, nil, false
  end
  local rem = needQty
  local total = 0
  for _, lv in ipairs(levels) do
    local take = math.min(rem, lv.qty or 0)
    if take > 0 then
      total = total + take * (lv.price or 0)
      rem = rem - take
      if rem <= 0 then break end
    end
  end
  local enough = (rem <= 0)
  local firstPrice = levels[1].price or 0
  if rem > 0 then
    local lastP = levels[#levels].price or firstPrice
    total = total + rem * lastP
  end
  return total, firstPrice, enough
end

-- Парсер импортируемого текстового гайда
function Profs.ParseImportedGuide(title, rawText)
  EnsureItemIndex()
  local matsByKey = {}
  local matList = {}
  local steps = {}
  local unmatched = {}

  for rawLine in (rawText or ""):gmatch("[^\r\n]+") do
    local line = rawLine:gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" and not line:match("^#") and not line:match("^//") then
      local rng, rest = line:match("^(%d+%s*[%-–]%s*%d+)%s*[:%)%s]+(.+)$")
      if rng and rest then
        table.insert(steps, { range = rng:gsub("%s+", ""), craft = rest, src = "Импорт" })
      else
        local qty, ident
        local idA, qA = line:match("^(%d+)%s*[:xXхХ×]%s*(%d+)$")
        if idA and qA then
          ident = tonumber(idA)
          qty = tonumber(qA)
        end
        if not qty then
          local qB, nB = line:match("^(%d+)%s*[xXхХ×]?%s+(.+)$")
          if qB and nB then
            qty = tonumber(qB)
            ident = nB
          else
            local qB2, nB2 = line:match("^(%d+)[xXхХ×](.+)$")
            if qB2 and nB2 then
              qty = tonumber(qB2)
              ident = nB2
            end
          end
        end
        if not qty then
          local nC, qC = line:match("^(.+)%s*[xXхХ×%-%–:]%s*(%d+)%s*[шШ]?[тТ]?%.?$")
          if nC and qC then
            ident = nC
            qty = tonumber(qC)
          end
        end

        if qty and qty > 0 and ident then
          local resolved = nil
          if type(ident) == "number" then
            resolved = idToMeta[ident]
            if not resolved then
              local nm = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(ident))
                or (GetItemInfo and GetItemInfo(ident))
                or ("Предмет #" .. ident)
              resolved = { id = ident, name = nm, ref = 0 }
            end
          else
            local clean = ident:gsub("^%[%s*", ""):gsub("%s*%]$", ""):gsub("^%-+%s*", ""):gsub("%s+$", "")
            local norm = NormalizeName(clean)
            resolved = nameToItem[norm]
            if not resolved then
              for kNorm, meta in pairs(nameToItem) do
                if norm == kNorm or (string.len(kNorm) >= 5 and norm:find(kNorm, 1, true)) then
                  resolved = meta
                  break
                end
              end
            end
            if not resolved then
              table.insert(unmatched, clean)
            end
          end

          if resolved then
            local k = resolved.id
            if not matsByKey[k] then
              local entry = {
                id = resolved.id,
                name = resolved.name,
                qty = 0,
                vendor = resolved.vendor and true or false,
              }
              matsByKey[k] = entry
              table.insert(matList, entry)
            end
            matsByKey[k].qty = matsByKey[k].qty + qty
          end
        end
      end
    end
  end

  if #steps == 0 then
    table.insert(steps, { range = "План", craft = "Импортированный список реагентов (" .. #matList .. " поз.)", src = "Свой гайд" })
  end

  local guide = {
    key = "custom_" .. tostring(time()) .. "_" .. tostring(math.random(100, 999)),
    name = (title and title ~= "" and title) or ("Свой гайд " .. date("%d.%m %H:%M")),
    short = (title and title ~= "" and title:sub(1, 14)) or "Свой гайд",
    isCustom = true,
    tiers = {
      [1] = {
        label = "Импортированный гайд",
        steps = steps,
        mats = matList,
      },
    },
  }
  return guide, unmatched
end

-- Состояние UI вкладки «Профессии»
local PROF_SKILL_LINES = {
  alchemy        = { id = 171, ru = "алхимия",          en = "alchemy" },
  tailoring      = { id = 197, ru = "портняжное дело",  en = "tailoring" },
  blacksmithing  = { id = 164, ru = "кузнечное дело",   en = "blacksmithing" },
  engineering    = { id = 202, ru = "инженерное дело",  en = "engineering" },
  leatherworking = { id = 165, ru = "кожевничество",    en = "leatherworking" },
  enchanting     = { id = 333, ru = "наложение чар",    en = "enchanting" },
  cooking        = { id = 185, ru = "кулинария",        en = "cooking" },
  firstaid       = { id = 129, ru = "первая помощь",    en = "first aid" },
}

local TIER_BOUNDS = {
  [1] = { 1, 75 },
  [2] = { 75, 150 },
  [3] = { 150, 225 },
  [4] = { 225, 300 },
}

-- Определяет реальный уровень профессии у текущего персонажа WoW (работает в Retail/Modern/Forever и Classic)
local function GetPlayerProfSkill(profKey)
  local meta = PROF_SKILL_LINES[profKey]
  if not meta then return 1, 300, false end

  if GetProfessions and GetProfessionInfo then
    local ok, p1, p2, arch, fish, cook, firstAid = pcall(GetProfessions)
    if ok then
      local idxs = { p1, p2, arch, fish, cook, firstAid }
      for _, idx in ipairs(idxs) do
        if idx then
          local ok2, nm, _, rank, maxRank, _, _, skillLine = pcall(GetProfessionInfo, idx)
          if ok2 and rank then
            local nmLow = nm and string.lower(nm) or ""
            if skillLine == meta.id or nmLow == meta.ru or nmLow == meta.en then
              return math.max(1, tonumber(rank) or 1), tonumber(maxRank) or 300, true
            end
          end
        end
      end
    end
  end

  if GetNumSkillLines and GetSkillLineInfo then
    local n = GetNumSkillLines() or 0
    for i = 1, n do
      local nm, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
      if not isHeader and nm then
        local nmLow = string.lower(nm)
        if nmLow == meta.ru or nmLow == meta.en then
          return math.max(1, tonumber(rank) or 1), tonumber(maxRank) or 300, true
        end
      end
    end
  end

  return 1, 300, false
end

local pState = {
  guideKey = "tailoring",
  tierMode = 0,        -- 0 = Всё 1-300, 1..4 = конкретный тир
  sortMode = "order",  -- "order" (по очереди прокачки!) | "cost" (по цене)
  buyAltMode = false,  -- если true — в блоке покупки подставлена альтернатива (рулон/порох/руда)
  manualSkill = nil,   -- если nil — берётся реальный уровень персонажа автоматически!
  activeSkill = 1,
  isSkillAuto = true,
  isProfKnown = false,
  selectedMat = nil,
  rows = {},
  livePrices = {},
  pendingBuy = nil,
  host = nil,
}

local pRefs = {}
local matRowPool = {}
local stepRowPool = {}
local profTabBtns = {}
local tierBtns = {}
local importModal = nil

local function GetAllGuides()
  local list = {}
  for _, g in ipairs(BUILTIN_GUIDES) do
    table.insert(list, g)
  end
  if GapScannerDB and GapScannerDB.customGuides then
    for _, cg in ipairs(GapScannerDB.customGuides) do
      table.insert(list, cg)
    end
  end
  return list
end

local function FindGuideByKey(k)
  for _, g in ipairs(GetAllGuides()) do
    if g.key == k then return g end
  end
  return BUILTIN_GUIDES[1]
end

local function GetLiveLevels(itemID)
  local lv = pState.livePrices[itemID]
  if (not lv) and pState.host and pState.host.getCachedLevels then
    lv = pState.host.getCachedLevels(itemID)
  end
  return lv
end

-- Расчёт сравнения «Сырьё vs Альтернатива (рулон / порох / слиток / кожа)»
local function EvaluateAlternative(guideKey, row)
  local profAlts = ALT_COMPARISONS[guideKey]
  if not profAlts then return nil end
  local ap = profAlts[row.id]
  if not ap then return nil end

  local altLevels = GetLiveLevels(ap.altId)
  local altMeta = idToMeta[ap.altId]
  local altUnit = (altLevels and altLevels[1] and altLevels[1].price) or (altMeta and altMeta.ref) or 0
  local altIsLive = (altLevels and #altLevels > 0) and true or false
  local mainUnit = row.unitPrice or 0

  if mainUnit <= 0 or altUnit <= 0 then
    return {
      altId = ap.altId,
      altName = ap.altName,
      ratio = ap.ratio,
      altIsRaw = ap.altIsRaw,
      skillTip = ap.skillTip,
      hasPrices = false,
      altUnit = altUnit,
      altIsLive = altIsLive,
    }
  end

  local ratio = ap.ratio or 1
  local extraV = ap.extraVendor or 0
  local mainEquiv, altEquiv, altBuyQty, altTotalCost

  if ap.altIsRaw then
    -- Например: 1x Жесткая кожа (main) vs 3x Тонкая кожа (alt) или 1x Медный слиток vs 1x Медная руда
    mainEquiv = mainUnit
    altEquiv = altUnit * ratio + extraV
    altBuyQty = row.toBuy * ratio
    if altLevels and #altLevels > 0 and altBuyQty > 0 then
      local c = ComputeBookBuyCost(altLevels, altBuyQty)
      altTotalCost = (c or (altBuyQty * altUnit)) + row.toBuy * extraV
    else
      altTotalCost = altBuyQty * altUnit + row.toBuy * extraV
    end
  else
    -- Например: 5x Магическая ткань (main) vs 1x Рулон магической ткани (alt)
    mainEquiv = mainUnit * ratio + extraV
    altEquiv = altUnit
    altBuyQty = math.ceil(row.toBuy / ratio)
    if altLevels and #altLevels > 0 and altBuyQty > 0 then
      local c = ComputeBookBuyCost(altLevels, altBuyQty)
      altTotalCost = c or (altBuyQty * altUnit)
    else
      altTotalCost = altBuyQty * altUnit
    end
  end

  local diffPct = 0
  if mainEquiv > 0 then
    diffPct = math.floor(((mainEquiv - altEquiv) / mainEquiv) * 100 + 0.5)
  end
  local altCheaper = (altEquiv < mainEquiv)
  local saveTotal = math.max(0, (row.buyCost or 0) - (altTotalCost or 0))

  return {
    altId = ap.altId,
    altName = ap.altName,
    ratio = ratio,
    altIsRaw = ap.altIsRaw,
    extraVendor = extraV,
    skillTip = ap.skillTip,
    hasPrices = true,
    altUnit = altUnit,
    altIsLive = altIsLive,
    mainEquiv = mainEquiv,
    altEquiv = altEquiv,
    altBuyQty = altBuyQty,
    altTotalCost = altTotalCost,
    diffPct = diffPct, -- >0 значит альтернатива ДЕШЕВЛЕ основного на diffPct%
    altCheaper = altCheaper,
    saveTotal = saveTotal,
  }
end

local function CollectGuideData(guide, tierMode, curSkill)
  EnsureItemIndex()
  local aggMap = {}
  local aggList = {}
  local allSteps = {}
  local skill = math.max(1, math.min(300, tonumber(curSkill) or 1))

  local tierOrder = {}
  if guide.isCustom then
    tierOrder = { 1 }
  elseif tierMode == 0 then
    tierOrder = { 1, 2, 3, 4 }
  else
    tierOrder = { tierMode }
  end

  local seq = 0
  for _, tIdx in ipairs(tierOrder) do
    local t = guide.tiers[tIdx]
    if t then
      local bounds = TIER_BOUNDS[tIdx] or { 1, 300 }
      local tMin, tMax = bounds[1], bounds[2]
      local tierDone = (not guide.isCustom) and (skill >= tMax)

      local hdrText = "=== " .. (t.label or "") .. (tierDone and " [ПРОЙДЕНО]" or "") .. " ==="
      table.insert(allSteps, { isHeader = true, text = hdrText, done = tierDone })
      for _, st in ipairs(t.steps or {}) do
        local s1, s2 = (st.range or ""):match("^(%d+)%D+(%d+)")
        local sn1, sn2 = tonumber(s1), tonumber(s2)
        local stState = "future"
        if (not guide.isCustom) and sn1 and sn2 then
          if skill >= sn2 then
            stState = "done"
          elseif skill >= sn1 and skill < sn2 then
            stState = "current"
          end
        end
        table.insert(allSteps, {
          range = st.range,
          craft = st.craft,
          src = st.src,
          state = stState,
        })
      end

      -- Считаем долю оставшейся прокачки в этом тире с учётом текущего уровня профессии!
      local tierScale = 1.0
      if not guide.isCustom then
        if skill >= tMax then
          tierScale = 0.0
        elseif skill > tMin then
          tierScale = (tMax - skill) / math.max(1, (tMax - tMin))
        end
      end

      if tierScale > 0 then
        for _, m in ipairs(t.mats or {}) do
          seq = seq + 1
          local mScale = tierScale
          if (not guide.isCustom) and m.sMin and m.sMax then
            if skill >= m.sMax then
              mScale = 0.0
            elseif skill > m.sMin then
              mScale = (m.sMax - skill) / math.max(1, (m.sMax - m.sMin))
            else
              mScale = 1.0
            end
          end
          local scaledQty = (mScale >= 0.999) and (m.qty or 0) or math.ceil((m.qty or 0) * mScale)
          if scaledQty > 0 then
            local isV = m.vendor or (VENDOR_ITEMS[m.id] ~= nil)
            if not aggMap[m.id] then
              local meta = idToMeta[m.id]
              local row = {
                id = m.id,
                name = (meta and meta.name) or m.name or ("Предмет #" .. m.id),
                need = 0,
                vendor = isV,
                vendorPrice = (VENDOR_ITEMS[m.id] and VENDOR_ITEMS[m.id].vendorPrice) or (meta and meta.vendorPrice) or 0,
                ref = (meta and meta.ref) or 0,
                firstTier = tIdx,
                lastTier = tIdx,
                orderIdx = seq,
              }
              aggMap[m.id] = row
              table.insert(aggList, row)
            else
              aggMap[m.id].lastTier = tIdx
            end
            aggMap[m.id].need = aggMap[m.id].need + scaledQty
          end
        end
      end
    end
  end

  local totalAH = 0
  local totalVendor = 0
  local totalAltSave = 0
  local liveCount = 0
  local ahItemsCount = 0

  for _, r in ipairs(aggList) do
    r.inBag = GetItemCountSafe(r.id)
    r.toBuy = math.max(0, r.need - r.inBag)
    if guide.isCustom then
      r.tierTag = "Гайд"
    elseif r.firstTier == r.lastTier then
      r.tierTag = TIER_SHORT[r.firstTier] or ""
    else
      local s1 = (TIER_SHORT[r.firstTier] or "1"):match("^(%d+)") or "1"
      local s2 = (TIER_SHORT[r.lastTier] or "300"):match("(%d+)$") or "300"
      r.tierTag = s1 .. "–" .. s2
    end

    if r.vendor then
      r.unitPrice = r.vendorPrice
      r.buyCost = r.toBuy * r.vendorPrice
      r.isLive = true
      r.enoughOnAH = true
      totalVendor = totalVendor + r.buyCost
    else
      ahItemsCount = ahItemsCount + 1
      local levels = GetLiveLevels(r.id)
      if levels and #levels > 0 then
        local cost, firstP, enough = ComputeBookBuyCost(levels, r.toBuy)
        r.unitPrice = firstP or r.ref
        r.buyCost = cost or 0
        r.isLive = true
        r.enoughOnAH = enough
        r.levels = levels
        liveCount = liveCount + 1
      else
        r.unitPrice = r.ref or 0
        r.buyCost = r.toBuy * r.unitPrice
        r.isLive = false
        r.enoughOnAH = true
        r.levels = nil
      end
      totalAH = totalAH + r.buyCost
      r.alt = EvaluateAlternative(guide.key, r)
      if r.alt and r.alt.hasPrices and r.alt.altCheaper and r.toBuy > 0 then
        totalAltSave = totalAltSave + (r.alt.saveTotal or 0)
      end
    end
  end

  if pState.sortMode == "cost" then
    table.sort(aggList, function(a, b)
      local ga = a.vendor and 2 or (a.toBuy > 0 and 0 or 1)
      local gb = b.vendor and 2 or (b.toBuy > 0 and 0 or 1)
      if ga ~= gb then return ga < gb end
      if a.buyCost ~= b.buyCost then return a.buyCost > b.buyCost end
      return a.orderIdx < b.orderIdx
    end)
  else
    -- Строго по очереди прокачки (1-75 -> 75-150 -> 150-225 -> 225-300)!
    table.sort(aggList, function(a, b)
      if a.firstTier ~= b.firstTier then return a.firstTier < b.firstTier end
      return a.orderIdx < b.orderIdx
    end)
  end

  return aggList, allSteps, {
    totalAH = totalAH,
    totalVendor = totalVendor,
    totalAll = totalAH + totalVendor,
    totalAltSave = totalAltSave,
    liveCount = liveCount,
    ahItemsCount = ahItemsCount,
  }
end

local function CreateBtn(parent, w, h, text, bgR, bgG, bgB)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w, h)
  b:SetBackdrop(BACKDROP_MAIN)
  b:SetBackdropColor(bgR or 0.14, bgG or 0.18, bgB or 0.24, 1.0)
  b:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
  b.lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.lbl:SetPoint("CENTER")
  b.lbl:SetText(text or "")
  b.SetText = function(self, t) self.lbl:SetText(t) end
  local origEn, origDis, origSetEn = b.Enable, b.Disable, b.SetEnabled
  b.Enable = function(self) origEn(self); self:SetAlpha(1.0) end
  b.Disable = function(self) origDis(self); self:SetAlpha(0.42) end
  b.SetEnabled = function(self, en) origSetEn(self, en); self:SetAlpha(en and 1.0 or 0.42) end
  b:SetScript("OnEnter", function(self)
    if self:IsEnabled() then self:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0) end
  end)
  b:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
  end)
  return b
end

local function SetProfMsg(txt, r, g, b)
  if pRefs.buyMsg then
    pRefs.buyMsg:SetText(txt or "")
    pRefs.buyMsg:SetTextColor(r or 0.72, g or 0.85, b or 0.96)
  end
end

local function CancelProfBuy(silent)
  if pState.pendingBuy then
    pState.pendingBuy = nil
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
  end
  if pRefs.confirmBtn then pRefs.confirmBtn:Hide() end
  if pRefs.cancelBtn then pRefs.cancelBtn:Hide() end
  if pRefs.buyBtn then pRefs.buyBtn:Show() end
  if not silent then SetProfMsg("Покупка отменена.", 0.8, 0.8, 0.8) end
end

local function RefreshSelectedPanel()
  local mat = pState.selectedMat
  if not pRefs.buyBox then return end
  if not mat then
    pRefs.selIcon:SetTexture(134400)
    pRefs.selTitle:SetText("Выбери реагент слева")
    pRefs.selSub:SetText("Кликни по любому реагенту, чтобы сравнить цены и докупить с АН.")
    if pRefs.altLine then pRefs.altLine:SetText("") end
    if pRefs.altSwitchBtn then pRefs.altSwitchBtn:Hide() end
    pRefs.qtyInput:SetText("0")
    pRefs.buyBtn:Disable()
    return
  end

  local alt = mat.alt
  if not (alt and alt.altId) then
    pState.buyAltMode = false
  end

  local targetId = (pState.buyAltMode and alt) and alt.altId or mat.id
  local targetName = (pState.buyAltMode and alt) and alt.altName or mat.name
  local targetQty = (pState.buyAltMode and alt) and (alt.altBuyQty or 0) or mat.toBuy

  pRefs.selIcon:SetTexture(GetItemIconSafe(targetId) or 134400)
  pRefs.selTitle:SetText(targetName)

  -- Строка сравнения сырьё <-> полуфабрикат
  if pRefs.altLine then
    if alt and alt.hasPrices then
      if alt.altCheaper then
        pRefs.altLine:SetText(string.format(
          "|cff34d399ВЫГОДНЕЕ: %s (-%d%%, экономия %s)|r",
          alt.altName, alt.diffPct, NS.FormatMoneyPlain(alt.saveTotal)
        ))
      else
        pRefs.altLine:SetText(string.format(
          "|cff94a3b8Сравнение: %s дороже на +%d%% — бери сырьё!|r",
          alt.altName, math.abs(alt.diffPct)
        ))
      end
    elseif alt then
      pRefs.altLine:SetText("|cff94a3b8Сравнение с «" .. alt.altName .. "» — жми «Сканировать цены АН»|r")
    else
      pRefs.altLine:SetText("")
    end
  end

  if pRefs.altSwitchBtn then
    if alt and alt.altId and (not mat.vendor) and mat.toBuy > 0 then
      if pState.buyAltMode then
        pRefs.altSwitchBtn:SetText("<- Сырьё")
        pRefs.altSwitchBtn:SetBackdropColor(0.24, 0.22, 0.36, 1.0)
      else
        pRefs.altSwitchBtn:SetText(alt.altCheaper and ("Альт (-" .. alt.diffPct .. "%)") or "Купить альт.")
        pRefs.altSwitchBtn:SetBackdropColor(alt.altCheaper and 0.08 or 0.14, alt.altCheaper and 0.42 or 0.20, alt.altCheaper and 0.32 or 0.30, 1.0)
      end
      pRefs.altSwitchBtn:Show()
    else
      pRefs.altSwitchBtn:Hide()
    end
  end

  if mat.vendor then
    pRefs.selSub:SetText(string.format(
      "|cff38bdf8Продаётся у вендора!|r Надо: %d • В сумке: %d • Купить: %d (~%s)",
      mat.need, mat.inBag, mat.toBuy, NS.FormatMoneyPlain(mat.buyCost)
    ))
    pRefs.qtyInput:SetText("0")
    pRefs.buyBtn:Disable()
  elseif mat.toBuy <= 0 then
    pRefs.selSub:SetText(string.format(
      "|cff34d399В сумке уже достаточно!|r Есть %d из %d шт.",
      mat.inBag, mat.need
    ))
    pRefs.qtyInput:SetText("0")
    pRefs.buyBtn:Disable()
  else
    if pState.buyAltMode and alt then
      pRefs.selSub:SetText(string.format(
        "|cff00e5ffРежим альтернативы:|r купить |cffffd100%d шт|r (~%s)",
        targetQty, NS.FormatMoneyPlain(alt.altTotalCost or 0)
      ))
    else
      local srcTag = mat.isLive and "|cff34d399живая цена|r" or "|cff94a3b8ориентир|r"
      pRefs.selSub:SetText(string.format(
        "Надо: %d • Сумка: %d • Докупить: |cffffd100%d шт|r (~%s, %s)",
        mat.need, mat.inBag, mat.toBuy, NS.FormatMoneyPlain(mat.buyCost), srcTag
      ))
    end
    if not pState.pendingBuy then
      pRefs.qtyInput:SetText(tostring(targetQty))
      local isOpen = pState.host and pState.host.isAHOpen and pState.host.isAHOpen()
      pRefs.buyBtn:SetEnabled(isOpen and targetQty > 0)
    end
  end
end

local function RebuildProfTabs()
  if not pRefs.profBtnBar then return end
  for _, b in ipairs(profTabBtns) do b:Hide() end
  wipe(profTabBtns)

  local guides = GetAllGuides()
  local x = 0
  for _, g in ipairs(guides) do
    local w = g.isCustom and 94 or 86
    local b = CreateBtn(pRefs.profBtnBar, w, 22, g.short or g.name, 0.12, 0.16, 0.22)
    b:SetPoint("LEFT", pRefs.profBtnBar, "LEFT", x, 0)
    x = x + w + 4
    local gk = g.key
    b:SetScript("OnClick", function()
      CancelProfBuy(true)
      pState.guideKey = gk
      pState.manualSkill = nil -- автоподхват реального навыка персонажа для новой профессии!
      pState.selectedMat = nil
      pState.buyAltMode = false
      Profs.Refresh()
    end)
    b.guideKey = gk
    b.baseShort = g.short or g.name
    b.isCustom = g.isCustom
    table.insert(profTabBtns, b)
  end
end

function Profs.Refresh()
  if not pRefs.root then return end
  local guide = FindGuideByKey(pState.guideKey)
  pState.guideKey = guide.key

  -- Автоматически подтягиваем реальный уровень выбранной профессии у персонажа
  local autoRank, _, isKnown = GetPlayerProfSkill(guide.key)
  pState.isProfKnown = isKnown
  if pState.manualSkill ~= nil then
    pState.activeSkill = math.max(1, math.min(300, pState.manualSkill))
    pState.isSkillAuto = false
  else
    pState.activeSkill = autoRank
    pState.isSkillAuto = true
  end
  if pRefs.skillInput and not pRefs.skillInput:HasFocus() then
    pRefs.skillInput:SetText(tostring(pState.activeSkill))
  end

  for _, b in ipairs(profTabBtns) do
    local rk, _, kn = GetPlayerProfSkill(b.guideKey)
    local baseShort = b.baseShort or ""
    if (not b.isCustom) and kn and rk > 0 then
      b:SetText(string.format("%s |cff34d399%d|r", baseShort, rk))
    else
      b:SetText(baseShort)
    end
    if b.guideKey == guide.key then
      b:SetBackdropColor(0.46, 0.30, 0.08, 1.0)
      b:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
    else
      b:SetBackdropColor(b.isCustom and 0.18 or 0.11, b.isCustom and 0.14 or 0.15, b.isCustom and 0.26 or 0.21, 1.0)
      b:SetBackdropBorderColor(0.24, 0.32, 0.42, 1.0)
    end
  end

  if pRefs.delGuideBtn then
    if guide.isCustom then pRefs.delGuideBtn:Show() else pRefs.delGuideBtn:Hide() end
  end

  if pRefs.sortToggleBtn then
    if pState.sortMode == "order" then
      pRefs.sortToggleBtn:SetText("По очереди")
      pRefs.sortToggleBtn:SetBackdropColor(0.08, 0.34, 0.42, 1.0)
    else
      pRefs.sortToggleBtn:SetText("По цене")
      pRefs.sortToggleBtn:SetBackdropColor(0.24, 0.20, 0.38, 1.0)
    end
  end

  for modeVal, tb in pairs(tierBtns) do
    if guide.isCustom then
      tb:SetEnabled(modeVal == 0)
    else
      tb:Enable()
    end
    local active = (guide.isCustom and modeVal == 0) or ((not guide.isCustom) and pState.tierMode == modeVal)
    if active then
      tb:SetBackdropColor(0.0, 0.44, 0.54, 1.0)
      tb:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
    else
      tb:SetBackdropColor(0.11, 0.15, 0.21, 1.0)
      tb:SetBackdropBorderColor(0.24, 0.32, 0.42, 1.0)
    end
  end

  local mats, steps, totals = CollectGuideData(guide, pState.tierMode, pState.activeSkill)
  pState.rows = mats

  if pState.selectedMat then
    local found = nil
    for _, m in ipairs(mats) do
      if m.id == pState.selectedMat.id then found = m break end
    end
    pState.selectedMat = found
  end
  if (not pState.selectedMat) and #mats > 0 then
    pState.selectedMat = mats[1]
  end

  if pRefs.summaryText then
    local liveNote = (totals.ahItemsCount > 0)
      and string.format(" (АН: %d/%d)", totals.liveCount, totals.ahItemsCount)
      or ""
    local altNote = (totals.totalAltSave and totals.totalAltSave > 0)
      and string.format("  •  |cff34d399Альт: -%s|r", NS.FormatMoneyPlain(totals.totalAltSave))
      or ""
    local skillTag = ""
    if not guide.isCustom then
      local targetMin = (pState.tierMode == 0 and 1) or (TIER_BOUNDS[pState.tierMode] and TIER_BOUNDS[pState.tierMode][1]) or 1
      local targetMax = (pState.tierMode == 0 and 300) or (TIER_BOUNDS[pState.tierMode] and TIER_BOUNDS[pState.tierMode][2]) or 300
      if pState.activeSkill >= targetMax then
        skillTag = string.format(" |cff34d399(пройден: %d–%d)|r", targetMin, targetMax)
      else
        skillTag = string.format(" |cff38bdf8(%d->%d)|r", pState.activeSkill, targetMax)
      end
    end
    pRefs.summaryText:SetText(string.format(
      "|cffffd100%s|r%s  •  С АН: |cff34d399%s|r  •  Вендор: |cff38bdf8%s|r  •  ИТОГО: |cffffffff%s|r%s%s",
      guide.name,
      skillTag,
      NS.FormatMoneyPlain(totals.totalAH),
      NS.FormatMoneyPlain(totals.totalVendor),
      NS.FormatMoneyPlain(totals.totalAll),
      liveNote,
      altNote
    ))
  end

  -- Отрисовка таблицы реагентов слева
  if pRefs.emptyBanner then
    if #mats == 0 and (not guide.isCustom) then
      pRefs.emptyBanner:SetText("Этап пройден этим персонажем — реагенты не нужны.\nНажми «С нуля» или введи навык меньше, чтобы прикинуть расчёт.")
      pRefs.emptyBanner:Show()
    else
      pRefs.emptyBanner:Hide()
    end
  end
  local rowH = 24
  pRefs.matChild:SetHeight(math.max(1, #mats * rowH))
  for i = 1, math.max(#mats, #matRowPool) do
    local row = matRowPool[i]
    local m = mats[i]
    if m then
      if not row then
        row = CreateFrame("Button", nil, pRefs.matChild, "BackdropTemplate")
        row:SetHeight(rowH - 1)
        row:SetBackdrop(BACKDROP_MAIN)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(16, 16)
        row.icon:SetPoint("LEFT", 4, 0)

        local function MkFS(x, w, align)
          local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
          fs:SetPoint("LEFT", row, "LEFT", x, 0)
          fs:SetWidth(w)
          fs:SetJustifyH(align)
          fs:SetWordWrap(false)
          if fs.SetMaxLines then fs:SetMaxLines(1) end
          return fs
        end
        row.tierFS  = MkFS(22, 46, "LEFT")
        row.nameFS  = MkFS(70, 142, "LEFT")
        row.needFS  = MkFS(214, 38, "RIGHT")
        row.bagFS   = MkFS(254, 36, "RIGHT")
        row.buyFS   = MkFS(292, 42, "RIGHT")
        row.unitFS  = MkFS(336, 66, "RIGHT")
        row.sumFS   = MkFS(404, 74, "RIGHT")
        row.srcFS   = MkFS(480, 86, "RIGHT")

        row:SetScript("OnClick", function(self)
          if not self.mat then return end
          CancelProfBuy(true)
          pState.selectedMat = self.mat
          pState.buyAltMode = false
          Profs.Refresh()
        end)
        row:SetScript("OnEnter", function(self)
          self:SetBackdropBorderColor(0.0, 0.9, 1.0, 1.0)
          local mm = self.mat
          if not mm then return end
          GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
          GameTooltip:AddLine(mm.name .. "  [" .. (mm.tierTag or "") .. "]", 1.0, 0.85, 0.25)
          GameTooltip:AddDoubleLine("Нужно всего:", tostring(mm.need) .. " шт", 0.8, 0.85, 0.9, 1, 1, 1)
          GameTooltip:AddDoubleLine("В сумке:", tostring(mm.inBag) .. " шт", 0.8, 0.85, 0.9, 0.35, 0.9, 0.6)
          GameTooltip:AddDoubleLine("Докупить:", tostring(mm.toBuy) .. " шт", 0.8, 0.85, 0.9, 1.0, 0.82, 0.25)

          if mm.vendor then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Продаётся у НПС-торговца ремесленными товарами!", 0.25, 0.85, 1.0)
            GameTooltip:AddLine("Не переплачивай на аукционе — бери у вендора.", 0.75, 0.85, 0.95)
          else
            if mm.alt then
              GameTooltip:AddLine(" ")
              GameTooltip:AddLine("Сравнение: Сырьё vs Полуфабрикат", 0.0, 0.92, 1.0)
              if mm.alt.hasPrices then
                if mm.alt.altIsRaw then
                  GameTooltip:AddDoubleLine(
                    "  1x " .. mm.name .. ":",
                    NS.FormatMoneyPlain(mm.alt.mainEquiv),
                    0.85, 0.88, 0.92, 1, 1, 1
                  )
                  GameTooltip:AddDoubleLine(
                    string.format("  %dx %s:", mm.alt.ratio, mm.alt.altName),
                    NS.FormatMoneyPlain(mm.alt.altEquiv),
                    0.85, 0.88, 0.92,
                    mm.alt.altCheaper and 0.25 or 1.0, mm.alt.altCheaper and 0.95 or 0.55, mm.alt.altCheaper and 0.55 or 0.45
                  )
                else
                  GameTooltip:AddDoubleLine(
                    string.format("  %dx %s (сырьё):", mm.alt.ratio, mm.name),
                    NS.FormatMoneyPlain(mm.alt.mainEquiv),
                    0.85, 0.88, 0.92, 1, 1, 1
                  )
                  GameTooltip:AddDoubleLine(
                    "  1x " .. mm.alt.altName .. " (готовый):",
                    NS.FormatMoneyPlain(mm.alt.altEquiv),
                    0.85, 0.88, 0.92,
                    mm.alt.altCheaper and 0.25 or 1.0, mm.alt.altCheaper and 0.95 or 0.55, mm.alt.altCheaper and 0.55 or 0.45
                  )
                end
                if mm.alt.altCheaper then
                  GameTooltip:AddDoubleLine(
                    "  ВЫГОДА альтернативы:",
                    string.format("-%d%% (экономия %s)", mm.alt.diffPct, NS.FormatMoneyPlain(mm.alt.saveTotal)),
                    0.25, 0.95, 0.55, 0.25, 0.95, 0.55
                  )
                else
                  GameTooltip:AddDoubleLine(
                    "  Итог:",
                    string.format("Сырьё дешевле на +%d%% — крафти сам!", math.abs(mm.alt.diffPct)),
                    0.75, 0.85, 0.95, 0.35, 0.9, 1.0
                  )
                end
              else
                GameTooltip:AddLine("  Нажми «Сканировать цены АН», чтобы сравнить с «" .. mm.alt.altName .. "»!", 0.75, 0.82, 0.90)
              end
              if mm.alt.skillTip then
                GameTooltip:AddLine("  " .. mm.alt.skillTip, 1.0, 0.85, 0.45, true)
              end
            end

            if mm.levels and #mm.levels > 0 then
              GameTooltip:AddLine(" ")
              GameTooltip:AddLine("Живой стакан АН (первые уровни):", 0.0, 0.9, 1.0)
              for k = 1, math.min(5, #mm.levels) do
                local lv = mm.levels[k]
                GameTooltip:AddDoubleLine(
                  string.format("  %d. %d шт", k, lv.qty),
                  NS.FormatMoneyPlain(lv.price),
                  0.85, 0.88, 0.92, 1, 1, 1
                )
              end
              if not mm.enoughOnAH then
                GameTooltip:AddLine("Внимание: на аукционе сейчас меньше штук, чем нужно!", 1.0, 0.45, 0.35)
              end
            end
          end
          GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function(self)
          GameTooltip:Hide()
          if pState.selectedMat and self.mat and pState.selectedMat.id == self.mat.id then
            self:SetBackdropBorderColor(0.0, 0.88, 1.0, 1.0)
          else
            self:SetBackdropBorderColor(0.14, 0.19, 0.26, 0.85)
          end
        end)
        matRowPool[i] = row
      end

      row.mat = m
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", pRefs.matChild, "TOPLEFT", 0, -(i - 1) * rowH)
      row:SetPoint("TOPRIGHT", pRefs.matChild, "TOPRIGHT", 0, -(i - 1) * rowH)

      local isSel = pState.selectedMat and pState.selectedMat.id == m.id
      if isSel then
        row:SetBackdropColor(0.06, 0.24, 0.34, 0.95)
        row:SetBackdropBorderColor(0.0, 0.88, 1.0, 1.0)
      elseif m.toBuy <= 0 then
        row:SetBackdropColor(0.05, 0.14, 0.10, 0.85)
        row:SetBackdropBorderColor(0.14, 0.32, 0.22, 0.85)
      elseif m.alt and m.alt.hasPrices and m.alt.altCheaper then
        row:SetBackdropColor(0.06, 0.15, 0.14, 0.92)
        row:SetBackdropBorderColor(0.14, 0.44, 0.36, 0.9)
      elseif i % 2 == 0 then
        row:SetBackdropColor(0.07, 0.10, 0.15, 0.9)
        row:SetBackdropBorderColor(0.14, 0.19, 0.26, 0.85)
      else
        row:SetBackdropColor(0.05, 0.08, 0.12, 0.9)
        row:SetBackdropBorderColor(0.14, 0.19, 0.26, 0.85)
      end

      row.icon:SetTexture(GetItemIconSafe(m.id) or 134400)
      row.tierFS:SetText("|cff64748b" .. (m.tierTag or "") .. "|r")
      row.nameFS:SetText(m.name)
      row.needFS:SetText(tostring(m.need))
      row.bagFS:SetText(m.inBag > 0 and ("|cff34d399" .. m.inBag .. "|r") or "|cff64748b0|r")
      row.buyFS:SetText(m.toBuy > 0 and ("|cffffd100" .. m.toBuy .. "|r") or "|cff34d399OK|r")
      row.unitFS:SetText(m.unitPrice > 0 and NS.FormatMoneyPlain(m.unitPrice) or "|cff64748b—|r")
      row.sumFS:SetText(m.toBuy > 0 and NS.FormatMoneyPlain(m.buyCost) or "|cff34d3990c|r")

      if m.vendor then
        row.srcFS:SetText("|cff38bdf8Вендор|r")
      elseif m.toBuy <= 0 then
        row.srcFS:SetText("|cff34d399В сумке|r")
      elseif m.alt and m.alt.hasPrices and m.alt.altCheaper then
        row.srcFS:SetText(string.format("|cff34d399Альт -%d%%!|r", m.alt.diffPct))
      elseif m.alt and m.alt.hasPrices then
        row.srcFS:SetText("|cff38bdf8Сырьё OK|r")
      elseif m.isLive then
        row.srcFS:SetText(m.enoughOnAH and "|cff34d399АН живой|r" or "|cffff7849Мало АН|r")
      else
        row.srcFS:SetText("|cff94a3b8Ориентир|r")
      end
      row:Show()
    elseif row then
      row:Hide()
    end
  end

  -- Отрисовка шагов прокачки справа
  local stepH = 20
  pRefs.stepChild:SetHeight(math.max(1, #steps * stepH))
  for i = 1, math.max(#steps, #stepRowPool) do
    local fs = stepRowPool[i]
    local st = steps[i]
    if st then
      if not fs then
        fs = pRefs.stepChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        if fs.SetMaxLines then fs:SetMaxLines(1) end
        stepRowPool[i] = fs
      end
      fs:ClearAllPoints()
      fs:SetPoint("TOPLEFT", pRefs.stepChild, "TOPLEFT", 4, -(i - 1) * stepH)
      fs:SetPoint("TOPRIGHT", pRefs.stepChild, "TOPRIGHT", -4, -(i - 1) * stepH)
      if st.isHeader then
        if st.done then
          fs:SetText("|cff64748b" .. st.text .. "|r")
        else
          fs:SetText("|cffffd100" .. st.text .. "|r")
        end
      else
        if st.state == "done" then
          fs:SetText(string.format("|cff526072[OK] %s: %s|r", st.range or "", st.craft or ""))
        elseif st.state == "current" then
          local srcClr = (st.src == "Тренер") and "|cff94a3b8" or "|cff38bdf8"
          fs:SetText(string.format("|cff34d399>> %s:|r |cffffffff%s|r %s[%s]|r", st.range or "", st.craft or "", srcClr, st.src or ""))
        else
          local srcClr = (st.src == "Тренер") and "|cff64748b" or "|cff38bdf8"
          fs:SetText(string.format("|cff00e5ff%s:|r %s  %s[%s]|r", st.range or "", st.craft or "", srcClr, st.src or ""))
        end
      end
      fs:Show()
    elseif fs then
      fs:Hide()
    end
  end

  RefreshSelectedPanel()
end

local function OpenImportModal()
  if importModal then
    importModal.titleInput:SetText("")
    importModal.bodyInput:SetText("")
    importModal.infoText:SetText("Вставь список реагентов (60x Медный слиток / Медный слиток - 60 / 2840:60) и шаги (1-60: ...).")
    importModal:Show()
    importModal.titleInput:SetFocus()
    return
  end

  local f = CreateFrame("Frame", "GapScannerProfImportModal", UIParent, "BackdropTemplate")
  f:SetSize(480, 390)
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
  hdr:SetText("|cff00e5ffИмпорт гайда прокачки|r")

  local xBtn = CreateBtn(f, 22, 20, "X", 0.45, 0.12, 0.14)
  xBtn:SetPoint("TOPRIGHT", -8, -8)
  xBtn:SetScript("OnClick", function() f:Hide() end)

  local tLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  tLbl:SetPoint("TOPLEFT", 12, -38)
  tLbl:SetText("Название гайда:")

  local tInp = CreateFrame("EditBox", nil, f, "BackdropTemplate")
  tInp:SetPoint("LEFT", tLbl, "RIGHT", 8, 0)
  tInp:SetSize(330, 22)
  tInp:SetAutoFocus(false)
  tInp:SetFontObject(GameFontHighlightSmall)
  tInp:SetTextInsets(6, 6, 0, 0)
  tInp:SetBackdrop(BACKDROP_MAIN)
  tInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  tInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  tInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  f.titleInput = tInp

  local bLbl = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bLbl:SetPoint("TOPLEFT", 12, -66)
  bLbl:SetText("Вставь список реагентов / шагов (Ctrl+V):")

  local sc = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
  sc:SetPoint("TOPLEFT", 12, -84)
  sc:SetPoint("BOTTOMRIGHT", -32, 74)

  local scBg = CreateFrame("Frame", nil, f, "BackdropTemplate")
  scBg:SetPoint("TOPLEFT", sc, "TOPLEFT", -2, 2)
  scBg:SetPoint("BOTTOMRIGHT", sc, "BOTTOMRIGHT", 22, -2)
  scBg:SetFrameLevel(f:GetFrameLevel() + 1)
  sc:SetFrameLevel(scBg:GetFrameLevel() + 1)
  scBg:SetBackdrop(BACKDROP_MAIN)
  scBg:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  scBg:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)

  local body = CreateFrame("EditBox", nil, sc)
  body:SetMultiLine(true)
  body:SetWidth(426)
  body:SetAutoFocus(false)
  body:SetFontObject(GameFontHighlightSmall)
  body:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  sc:SetScrollChild(body)
  f.bodyInput = body

  local info = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  info:SetPoint("BOTTOMLEFT", 12, 44)
  info:SetPoint("BOTTOMRIGHT", -12, 44)
  info:SetJustifyH("LEFT")
  info:SetText("Форматы: «60x Медный слиток», «Медный слиток - 60», «2840:60», «1-40: Грубое точило».")
  f.infoText = info

  local sampleBtn = CreateBtn(f, 118, 26, "Вставить пример", 0.14, 0.22, 0.34)
  sampleBtn:SetPoint("BOTTOMLEFT", 12, 10)
  sampleBtn:SetScript("OnClick", function()
    tInp:SetText("Мой мини-билд")
    body:SetText("1-40: Грубый порох (60 шт)\n40-75: Медные детали\n60x Грубый камень\n80x Медный слиток\n25x Слабый плавень\n2589:100")
  end)

  local okBtn = CreateBtn(f, 150, 26, "Импортировать", 0.08, 0.48, 0.32)
  okBtn:SetPoint("BOTTOMRIGHT", -12, 10)
  okBtn:SetScript("OnClick", function()
    local guide, unmatched = Profs.ParseImportedGuide(tInp:GetText(), body:GetText())
    local count = #(guide.tiers[1].mats or {})
    if count == 0 then
      info:SetText("|cffff6b6bНе удалось распознать ни одного предмета! Проверь формат строк.|r")
      return
    end
    if GapScannerDB then
      GapScannerDB.customGuides = GapScannerDB.customGuides or {}
      table.insert(GapScannerDB.customGuides, guide)
    end
    pState.guideKey = guide.key
    pState.tierMode = 0
    pState.selectedMat = nil
    pState.buyAltMode = false
    RebuildProfTabs()
    Profs.Refresh()
    f:Hide()
    local uTxt = (#unmatched > 0) and string.format(" (не распознано: %d)", #unmatched) or ""
    SetProfMsg(string.format("Гайд «%s» добавлен: %d реагентов%s!", guide.name, count, uTxt), 0.25, 0.95, 0.55)
  end)

  importModal = f
  f:Show()
end

-- Построение полного UI внутри refs.profsPanel
function Profs.Build(parent, hostCallbacks)
  if pRefs.root then return end
  pState.host = hostCallbacks or {}
  pRefs.root = parent

  local profBtnBar = CreateFrame("Frame", nil, parent)
  profBtnBar:SetPoint("TOPLEFT", 8, -8)
  profBtnBar:SetPoint("TOPRIGHT", -8, -8)
  profBtnBar:SetHeight(24)
  pRefs.profBtnBar = profBtnBar

  local ctrlBar = CreateFrame("Frame", nil, parent)
  ctrlBar:SetPoint("TOPLEFT", 8, -36)
  ctrlBar:SetPoint("TOPRIGHT", -8, -36)
  ctrlBar:SetHeight(26)

  local tierDefs = {
    { mode = 0, label = "Всё 1–300", w = 74 },
    { mode = 1, label = "1–75",      w = 46 },
    { mode = 2, label = "75–150",    w = 54 },
    { mode = 3, label = "150–225",   w = 58 },
    { mode = 4, label = "225–300",   w = 58 },
  }
  local tx = 0
  for _, td in ipairs(tierDefs) do
    local tb = CreateBtn(ctrlBar, td.w, 22, td.label, 0.11, 0.15, 0.21)
    tb:SetPoint("LEFT", ctrlBar, "LEFT", tx, 0)
    tx = tx + td.w + 4
    local mv = td.mode
    tb:SetScript("OnClick", function()
      CancelProfBuy(true)
      pState.tierMode = mv
      pState.buyAltMode = false
      -- Если кликнули конкретный этап (напр. 1-75), а у мейна навык уже выше (>= 75) —
      -- автоматически показываем этап с его начала (удобно считать на твинка!)
      if mv > 0 and TIER_BOUNDS[mv] and (pState.activeSkill or 1) >= TIER_BOUNDS[mv][2] then
        pState.manualSkill = TIER_BOUNDS[mv][1]
        SetProfMsg(string.format("Этап %s уже пройден этим персонажем — показываю полный расчёт с %d!", TIER_SHORT[mv] or "", TIER_BOUNDS[mv][1]), 0.35, 0.90, 1.0)
      end
      Profs.Refresh()
    end)
    tierBtns[mv] = tb
  end

  -- Блок текущего уровня профессии (автоподхват с персонажа + можно ввести вручную!)
  local skLbl = ctrlBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  skLbl:SetPoint("LEFT", ctrlBar, "LEFT", tx + 6, 0)
  skLbl:SetText("Навык:")

  local skInp = CreateFrame("EditBox", nil, ctrlBar, "BackdropTemplate")
  skInp:SetPoint("LEFT", skLbl, "RIGHT", 4, 0)
  skInp:SetSize(36, 22)
  skInp:SetAutoFocus(false)
  skInp:SetFontObject(GameFontHighlightSmall)
  skInp:SetJustifyH("CENTER")
  skInp:SetNumeric(true)
  skInp:SetMaxLetters(3)
  skInp:SetBackdrop(BACKDROP_MAIN)
  skInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  skInp:SetBackdropBorderColor(0.24, 0.38, 0.52, 1.0)
  skInp:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    local v = tonumber(self:GetText())
    if v then
      pState.manualSkill = math.max(1, math.min(300, math.floor(v)))
      Profs.Refresh()
    end
  end)
  skInp:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
    self:SetText(tostring(pState.activeSkill or 1))
  end)
  skInp:SetScript("OnEditFocusLost", function(self)
    local v = tonumber(self:GetText())
    if v and v ~= pState.activeSkill then
      pState.manualSkill = math.max(1, math.min(300, math.floor(v)))
      Profs.Refresh()
    end
  end)
  pRefs.skillInput = skInp

  local autoSkBtn = CreateBtn(ctrlBar, 40, 22, "Авто", 0.12, 0.22, 0.30)
  autoSkBtn:SetPoint("LEFT", skInp, "RIGHT", 3, 0)
  autoSkBtn:SetScript("OnClick", function()
    pState.manualSkill = nil
    Profs.Refresh()
    if pState.isProfKnown then
      SetProfMsg(string.format("Подхватил твой уровень профессии: %d!", pState.activeSkill), 0.25, 0.95, 0.55)
    else
      SetProfMsg("Эта профессия не выучена у персонажа — поставил 1 (можешь ввести свой навык вручную).", 0.85, 0.85, 0.55)
    end
  end)
  autoSkBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Автоопределение уровня профессии", 0.0, 0.9, 1.0)
    GameTooltip:AddLine("Считывает твой текущий навык прямо с персонажа и пересчитывает", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("только ОСТАВШИЕСЯ реагенты (пройденные этапы убирает!).", 0.9, 0.9, 0.9)
    GameTooltip:Show()
  end)
  autoSkBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  local resetZeroBtn = CreateBtn(ctrlBar, 50, 22, "С нуля", 0.24, 0.18, 0.38)
  resetZeroBtn:SetPoint("LEFT", autoSkBtn, "RIGHT", 3, 0)
  resetZeroBtn:SetScript("OnClick", function()
    pState.manualSkill = 1
    Profs.Refresh()
    SetProfMsg("Навык сброшен на 1 — показываю полный расчёт прокачки с нуля!", 0.78, 0.62, 1.0)
  end)
  resetZeroBtn:SetScript("OnEnter", function(self)
    self:SetBackdropBorderColor(0.0, 0.92, 1.0, 1.0)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Расчёт с нуля (навык 1)", 0.78, 0.62, 1.0)
    GameTooltip:AddLine("Ставит навык 1, чтобы посмотреть полную смету и реагенты", 0.9, 0.9, 0.9)
    GameTooltip:AddLine("с самого начала (удобно для альтов или советов по гильдии).", 0.9, 0.9, 0.9)
    GameTooltip:Show()
  end)
  resetZeroBtn:SetScript("OnLeave", function(self)
    self:SetBackdropBorderColor(0.28, 0.35, 0.44, 1.0)
    GameTooltip:Hide()
  end)

  -- Переключатель порядка: По очереди прокачки vs По цене
  local sortBtn = CreateBtn(ctrlBar, 84, 22, "По очереди", 0.08, 0.34, 0.42)
  sortBtn:SetPoint("LEFT", resetZeroBtn, "RIGHT", 6, 0)
  pRefs.sortToggleBtn = sortBtn
  sortBtn:SetScript("OnClick", function()
    pState.sortMode = (pState.sortMode == "order") and "cost" or "order"
    Profs.Refresh()
  end)

  local scanBtn = CreateBtn(ctrlBar, 134, 22, "Сканировать цены АН", 0.0, 0.48, 0.58)
  scanBtn:SetPoint("LEFT", sortBtn, "RIGHT", 6, 0)
  pRefs.scanBtn = scanBtn
  scanBtn:SetScript("OnClick", function()
    local isOpen = pState.host and pState.host.isAHOpen and pState.host.isAHOpen()
    if not isOpen then
      SetProfMsg("Сначала подойди к аукционисту и открой аукцион!", 1.0, 0.4, 0.4)
      return
    end
    if NS.Scanner.IsRunning() then
      NS.Scanner.Stop()
      scanBtn:SetText("Сканировать цены АН")
      SetProfMsg("Сканирование остановлено.", 1.0, 0.8, 0.3)
      return
    end
    local toScan = {}
    local seen = {}
    local profAlts = ALT_COMPARISONS[pState.guideKey]
    for _, m in ipairs(pState.rows) do
      if (not m.vendor) and (not seen[m.id]) then
        seen[m.id] = true
        table.insert(toScan, { id = m.id, name = m.name, cat = "profs" })
        -- Автоматически добавляем альтернативу (рулон / порох / шлиф. камень / руду / кожу) для сравнения!
        local ap = profAlts and profAlts[m.id]
        if ap and ap.altId and (not seen[ap.altId]) then
          seen[ap.altId] = true
          table.insert(toScan, { id = ap.altId, name = ap.altName, cat = "profs_alt" })
        end
      end
    end
    if #toScan == 0 then
      if #pState.rows == 0 then
        SetProfMsg("Этот этап уже пройден! Нажми «С нуля» или введи навык меньше.", 1.0, 0.78, 0.35)
      else
        SetProfMsg("Все предметы в этом списке — вендорские!", 0.35, 0.88, 1.0)
      end
      return
    end
    scanBtn:SetText("Стоп (" .. #toScan .. ")")
    SetProfMsg(string.format("Сканирую %d позиций (сырьё + полуфабрикаты)...", #toScan), 0.3, 0.85, 1.0)
    NS.Scanner.StartBatch(
      toScan,
      function(item, levels)
        pState.livePrices[item.id] = levels
        Profs.Refresh()
      end,
      function(idx, total, item)
        SetProfMsg(string.format("Скан %d / %d: %s", idx, total, item.name), 0.3, 0.85, 1.0)
      end,
      function(stopped)
        scanBtn:SetText("Сканировать цены АН")
        Profs.Refresh()
        if stopped then
          SetProfMsg("Скан остановлен.", 1.0, 0.8, 0.3)
        else
          SetProfMsg("Готово! Цены и сравнение «сырьё vs полуфабрикат» обновлены!", 0.25, 0.95, 0.55)
        end
      end
    )
  end)

  local impBtn = CreateBtn(ctrlBar, 108, 22, "+ Импорт гайда", 0.28, 0.20, 0.46)
  impBtn:SetPoint("RIGHT", ctrlBar, "RIGHT", 0, 0)
  impBtn:SetScript("OnClick", OpenImportModal)

  local delBtn = CreateBtn(ctrlBar, 66, 22, "Удалить", 0.48, 0.14, 0.16)
  delBtn:SetPoint("RIGHT", impBtn, "LEFT", -6, 0)
  delBtn:Hide()
  pRefs.delGuideBtn = delBtn
  delBtn:SetScript("OnClick", function()
    if GapScannerDB and GapScannerDB.customGuides then
      for idx, cg in ipairs(GapScannerDB.customGuides) do
        if cg.key == pState.guideKey then
          table.remove(GapScannerDB.customGuides, idx)
          break
        end
      end
    end
    pState.guideKey = "tailoring"
    pState.selectedMat = nil
    pState.buyAltMode = false
    RebuildProfTabs()
    Profs.Refresh()
    SetProfMsg("Импортированный гайд удалён.", 1.0, 0.78, 0.35)
  end)

  local sumBg = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  sumBg:SetPoint("TOPLEFT", 8, -66)
  sumBg:SetPoint("TOPRIGHT", -8, -66)
  sumBg:SetHeight(24)
  sumBg:SetBackdrop(BACKDROP_MAIN)
  sumBg:SetBackdropColor(0.06, 0.10, 0.15, 0.95)
  sumBg:SetBackdropBorderColor(0.18, 0.30, 0.44, 1.0)

  pRefs.summaryText = sumBg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pRefs.summaryText:SetPoint("LEFT", 10, 0)
  pRefs.summaryText:SetPoint("RIGHT", -10, 0)
  pRefs.summaryText:SetJustifyH("LEFT")
  pRefs.summaryText:SetWordWrap(false)
  if pRefs.summaryText.SetMaxLines then pRefs.summaryText:SetMaxLines(1) end

  local matPanel = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  matPanel:SetPoint("TOPLEFT", 8, -96)
  matPanel:SetPoint("BOTTOMLEFT", 8, 8)
  matPanel:SetWidth(596)
  matPanel:SetBackdrop(BACKDROP_MAIN)
  matPanel:SetBackdropColor(0.04, 0.06, 0.09, 0.95)
  matPanel:SetBackdropBorderColor(0.16, 0.24, 0.34, 1.0)

  local hdrBar = CreateFrame("Frame", nil, matPanel)
  hdrBar:SetPoint("TOPLEFT", 4, -2)
  hdrBar:SetPoint("TOPRIGHT", -24, -2)
  hdrBar:SetHeight(20)
  local colDefs = {
    { t = "Этап",      x = 22,  w = 46,  a = "LEFT" },
    { t = "Реагент",   x = 70,  w = 142, a = "LEFT" },
    { t = "Надо",      x = 214, w = 38,  a = "RIGHT" },
    { t = "Сумка",     x = 254, w = 36,  a = "RIGHT" },
    { t = "Купить",    x = 292, w = 42,  a = "RIGHT" },
    { t = "Цена/шт",   x = 336, w = 66,  a = "RIGHT" },
    { t = "Сумма",     x = 404, w = 74,  a = "RIGHT" },
    { t = "Сравнение", x = 480, w = 86,  a = "RIGHT" },
  }
  for _, cd in ipairs(colDefs) do
    local fs = hdrBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("LEFT", hdrBar, "LEFT", cd.x, 0)
    fs:SetWidth(cd.w)
    fs:SetJustifyH(cd.a)
    fs:SetText(cd.t)
  end

  local matScroll = CreateFrame("ScrollFrame", nil, matPanel, "UIPanelScrollFrameTemplate")
  matScroll:SetPoint("TOPLEFT", 4, -24)
  matScroll:SetPoint("BOTTOMRIGHT", -24, 4)
  local matChild = CreateFrame("Frame", nil, matScroll)
  matChild:SetWidth(568)
  matChild:SetHeight(1)
  matScroll:SetScrollChild(matChild)
  pRefs.matChild = matChild

  local emptyBanner = matPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  emptyBanner:SetPoint("CENTER", matPanel, "CENTER", -8, 0)
  emptyBanner:SetWidth(460)
  emptyBanner:SetJustifyH("CENTER")
  emptyBanner:SetTextColor(0.35, 0.90, 0.65)
  emptyBanner:Hide()
  pRefs.emptyBanner = emptyBanner

  local rightPane = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  rightPane:SetPoint("TOPLEFT", matPanel, "TOPRIGHT", 8, 0)
  rightPane:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -8, 8)
  rightPane:SetBackdrop(BACKDROP_MAIN)
  rightPane:SetBackdropColor(0.05, 0.07, 0.11, 0.95)
  rightPane:SetBackdropBorderColor(0.16, 0.24, 0.34, 1.0)

  local stepHdr = rightPane:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  stepHdr:SetPoint("TOPLEFT", 10, -8)
  stepHdr:SetText("|cff00e5ffПлан прокачки (по этапам, где брать рецепт):|r")

  local stepScroll = CreateFrame("ScrollFrame", nil, rightPane, "UIPanelScrollFrameTemplate")
  stepScroll:SetPoint("TOPLEFT", 6, -26)
  stepScroll:SetPoint("BOTTOMRIGHT", -24, 152)
  local stepChild = CreateFrame("Frame", nil, stepScroll)
  stepChild:SetWidth(310)
  stepChild:SetHeight(1)
  stepScroll:SetScrollChild(stepChild)
  pRefs.stepChild = stepChild
  stepScroll:SetScript("OnSizeChanged", function(self, w)
    if w and w > 40 then stepChild:SetWidth(w) end
  end)

  -- Нижний блок быстрой докупки + сравнения альтернативы
  local buyBox = CreateFrame("Frame", nil, rightPane, "BackdropTemplate")
  buyBox:SetPoint("BOTTOMLEFT", 8, 8)
  buyBox:SetPoint("BOTTOMRIGHT", -8, 8)
  buyBox:SetHeight(138)
  buyBox:SetBackdrop(BACKDROP_MAIN)
  buyBox:SetBackdropColor(0.06, 0.12, 0.10, 0.92)
  buyBox:SetBackdropBorderColor(0.16, 0.44, 0.34, 0.95)
  pRefs.buyBox = buyBox

  pRefs.selIcon = buyBox:CreateTexture(nil, "ARTWORK")
  pRefs.selIcon:SetSize(22, 22)
  pRefs.selIcon:SetPoint("TOPLEFT", 8, -8)
  pRefs.selIcon:SetTexture(134400)

  pRefs.selTitle = buyBox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  pRefs.selTitle:SetPoint("LEFT", pRefs.selIcon, "RIGHT", 8, 0)
  pRefs.selTitle:SetPoint("RIGHT", buyBox, "RIGHT", -96, 0)
  pRefs.selTitle:SetJustifyH("LEFT")
  pRefs.selTitle:SetWordWrap(false)
  if pRefs.selTitle.SetMaxLines then pRefs.selTitle:SetMaxLines(1) end

  pRefs.altSwitchBtn = CreateBtn(buyBox, 88, 20, "Купить альт.", 0.14, 0.24, 0.34)
  pRefs.altSwitchBtn:SetPoint("TOPRIGHT", -6, -8)
  pRefs.altSwitchBtn:Hide()
  pRefs.altSwitchBtn:SetScript("OnClick", function()
    CancelProfBuy(true)
    pState.buyAltMode = not pState.buyAltMode
    RefreshSelectedPanel()
  end)

  pRefs.selSub = buyBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pRefs.selSub:SetPoint("TOPLEFT", 8, -34)
  pRefs.selSub:SetPoint("TOPRIGHT", -8, -34)
  pRefs.selSub:SetJustifyH("LEFT")
  pRefs.selSub:SetWordWrap(false)
  if pRefs.selSub.SetMaxLines then pRefs.selSub:SetMaxLines(1) end

  pRefs.altLine = buyBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pRefs.altLine:SetPoint("TOPLEFT", 8, -52)
  pRefs.altLine:SetPoint("TOPRIGHT", -8, -52)
  pRefs.altLine:SetJustifyH("LEFT")
  pRefs.altLine:SetWordWrap(false)
  if pRefs.altLine.SetMaxLines then pRefs.altLine:SetMaxLines(1) end

  local qLbl = buyBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  qLbl:SetPoint("TOPLEFT", 8, -78)
  qLbl:SetText("Кол-во:")

  local qInp = CreateFrame("EditBox", nil, buyBox, "BackdropTemplate")
  qInp:SetPoint("LEFT", qLbl, "RIGHT", 6, 0)
  qInp:SetSize(48, 24)
  qInp:SetAutoFocus(false)
  qInp:SetFontObject(GameFontHighlightSmall)
  qInp:SetJustifyH("CENTER")
  qInp:SetBackdrop(BACKDROP_MAIN)
  qInp:SetBackdropColor(0.03, 0.05, 0.08, 1.0)
  qInp:SetBackdropBorderColor(0.24, 0.34, 0.46, 1.0)
  qInp:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  pRefs.qtyInput = qInp

  local buyBtn = CreateBtn(buyBox, 146, 26, "1. Купить с АН", 0.08, 0.48, 0.32)
  buyBtn:SetPoint("LEFT", qInp, "RIGHT", 8, 0)
  pRefs.buyBtn = buyBtn
  buyBtn:SetScript("OnClick", function()
    local mat = pState.selectedMat
    local isOpen = pState.host and pState.host.isAHOpen and pState.host.isAHOpen()
    if not mat or mat.vendor or not isOpen then return end
    -- G4: Дневной стоп-лосс (-3g) блокирует покупки во всех вкладках
    if NS.RiskGuard and NS.RiskGuard.CheckDailyStop then
      local ds = NS.RiskGuard.CheckDailyStop(GapScannerDB)
      if ds and ds.blocked then
        SetProfMsg("ДНЕВНОЙ СТОП-ЛОСС: покупки заблокированы до 04:00!", 1.0, 0.30, 0.30)
        return
      end
    end
    local qty = math.floor(tonumber(qInp:GetText()) or 0)
    if qty <= 0 then
      SetProfMsg("Введи количество больше 0!", 1.0, 0.4, 0.4)
      return
    end
    local alt = mat.alt
    local buyId = (pState.buyAltMode and alt) and alt.altId or mat.id
    local buyName = (pState.buyAltMode and alt) and alt.altName or mat.name
    CancelProfBuy(true)
    pState.pendingBuy = { itemID = buyId, qty = qty, name = buyName }
    SetProfMsg(string.format("Запрашиваю цену АН на %d шт (%s)...", qty, buyName), 0.3, 0.85, 1.0)
    local ok = pcall(C_AuctionHouse.StartCommoditiesPurchase, buyId, qty)
    if not ok then
      pState.pendingBuy = nil
      SetProfMsg("Не удалось начать покупку (аукцион занят).", 1.0, 0.4, 0.4)
    end
  end)

  local confirmBtn = CreateBtn(buyBox, 128, 26, "КУПИТЬ", 0.10, 0.62, 0.26)
  confirmBtn:SetPoint("LEFT", qInp, "RIGHT", 6, 0)
  confirmBtn:Hide()
  pRefs.confirmBtn = confirmBtn
  confirmBtn:SetScript("OnClick", function()
    local pb = pState.pendingBuy
    if not pb then return end
    SetProfMsg("Подтверждаю покупку...", 0.3, 0.85, 1.0)
    local ok = pcall(C_AuctionHouse.ConfirmCommoditiesPurchase, pb.itemID, pb.qty)
    if not ok then
      CancelProfBuy(true)
      SetProfMsg("Ошибка подтверждения покупки.", 1.0, 0.4, 0.4)
    end
  end)

  local cancelBtn = CreateBtn(buyBox, 48, 26, "Отмена", 0.48, 0.16, 0.16)
  cancelBtn:SetPoint("LEFT", confirmBtn, "RIGHT", 4, 0)
  cancelBtn:Hide()
  pRefs.cancelBtn = cancelBtn
  cancelBtn:SetScript("OnClick", function() CancelProfBuy(false) end)

  pRefs.buyMsg = buyBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pRefs.buyMsg:SetPoint("BOTTOMLEFT", 8, 8)
  pRefs.buyMsg:SetPoint("BOTTOMRIGHT", -8, 8)
  pRefs.buyMsg:SetJustifyH("LEFT")
  pRefs.buyMsg:SetWordWrap(false)
  if pRefs.buyMsg.SetMaxLines then pRefs.buyMsg:SetMaxLines(1) end
  pRefs.buyMsg:SetText("Выбери профессию и жми «Сканировать цены АН» — сравню сырьё и полуфабрикаты!")

  RebuildProfTabs()
  -- Если у персонажа выучена одна из встроенных профессий — сразу открываем её!
  for _, g in ipairs(BUILTIN_GUIDES) do
    local _, _, known = GetPlayerProfSkill(g.key)
    if known then
      pState.guideKey = g.key
      break
    end
  end
  Profs.Refresh()
end

function Profs.IsBuyPending()
  return pState.pendingBuy ~= nil
end

function Profs.OnPriceUpdated(unitPrice, totalPrice)
  local pb = pState.pendingBuy
  if not pb then return false end
  pb.unit = unitPrice
  pb.total = totalPrice
  if pRefs.buyBtn then pRefs.buyBtn:Hide() end
  if pRefs.confirmBtn then
    pRefs.confirmBtn:SetText("КУПИТЬ (" .. NS.FormatMoneyPlain(totalPrice or 0) .. ")")
    pRefs.confirmBtn:Show()
  end
  if pRefs.cancelBtn then pRefs.cancelBtn:Show() end
  SetProfMsg(string.format("Сервер подтвердил %d шт за %s — жми КУПИТЬ!", pb.qty, NS.FormatMoneyPlain(totalPrice or 0)), 0.25, 0.95, 0.55)
  return true
end

function Profs.OnPurchaseSucceeded()
  local pb = pState.pendingBuy
  if not pb then return false end
  local q, nm = pb.qty, pb.name
  pState.pendingBuy = nil
  if pRefs.confirmBtn then pRefs.confirmBtn:Hide() end
  if pRefs.cancelBtn then pRefs.cancelBtn:Hide() end
  if pRefs.buyBtn then pRefs.buyBtn:Show() end
  SetProfMsg(string.format("Куплено %d шт (%s)! Забери с почты.", q or 0, nm or ""), 0.25, 0.95, 0.55)
  C_Timer.After(0.3, Profs.Refresh)
  return true
end

function Profs.OnPurchaseFailed(msg)
  if not pState.pendingBuy then return false end
  CancelProfBuy(true)
  SetProfMsg(msg or "Покупка не прошла.", 1.0, 0.4, 0.4)
  return true
end

function Profs.HideModal()
  CancelProfBuy(true)
  if importModal and importModal:IsShown() then
    importModal:Hide()
  end
end
