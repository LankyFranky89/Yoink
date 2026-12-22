-- Yoink: looted items pop out, arc into your bag, and the bag reacts.
local PATH = "Interface\\AddOns\\Yoink\\"
local PREFIX = "|cffb48cffYoink:|r "

local DEFAULTS = {
  enabled = true, coins = true, quests = true, trail = true, bigShow = true, sound = true,
  bounce = true, wiggle = true, glow = true, sparkle = true, hideBlizz = true,
  size = 1, speed = 1,
}
local db

local floor, min, max, random, sin, cos, pi = math.floor, math.min, math.max, math.random, math.sin, math.cos, math.pi
local MAX_ITEMS, MAX_BITS = 40, 260
local COIN = { gold = "Interface\\MoneyFrame\\UI-GoldIcon", silver = "Interface\\MoneyFrame\\UI-SilverIcon", copper = "Interface\\MoneyFrame\\UI-CopperIcon" }
local COIN_COLOR = { gold = { 1, .82, .2 }, silver = { .8, .85, .95 }, copper = { .9, .5, .25 } }

local function Secret(v) return issecretvalue and issecretvalue(v) or false end

local function QualityColor(q)
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
  if c then return c.r, c.g, c.b end
  return 1, 1, 1
end

---------------------------------------------------------------------------
-- Overlay: everything is drawn here, and it only runs while something moves
---------------------------------------------------------------------------
local overlay = CreateFrame("Frame", nil, UIParent)
overlay:SetAllPoints(UIParent)
overlay:SetFrameStrata("FULLSCREEN_DIALOG")
overlay:Hide()

-- Centre of any frame, in overlay units (nil if it has none or it is hidden from addons)
local function CenterOf(f)
  if not f then return end
  local ok, x, y, s = pcall(function()
    local a, b = f:GetCenter()
    return a, b, f:GetEffectiveScale()
  end)
  if not ok or Secret(x) or Secret(y) or Secret(s) or not (x and y and s) then return end
  local k = s / overlay:GetEffectiveScale()
  return x * k, y * k
end

local function CursorPos()
  local x, y = GetCursorPosition()
  local s = overlay:GetEffectiveScale()
  return x / s, y / s
end

---------------------------------------------------------------------------
-- The bag: Blizzard's backpack button, or a stand-in if that one is hidden
---------------------------------------------------------------------------
local ghost = CreateFrame("Frame", nil, overlay)
ghost:SetSize(44, 44)
ghost:Hide()
do
  local t = ghost:CreateTexture(nil, "ARTWORK")
  t:SetAllPoints()
  t:SetTexture("Interface\\Icons\\INV_Misc_Bag_08")
end
local ghostLeft = 0

local function RealBagVisible()
  local b = MainMenuBarBackpackButton
  if not b then return false end
  local ok, vis = pcall(function() return b:IsVisible() and b:GetEffectiveAlpha() > 0.3 end)
  return ok and vis
end

local function BagPos()
  local x, y = CenterOf(MainMenuBarBackpackButton)
  if not x then x, y = overlay:GetWidth() - 50, 50 end
  return x, y
end

-- Built with animation groups, which only change how the button is drawn.
-- Its real size and position stay as you (or Action Bars Reborn) set them.
local STEP_X = { 3, -6, 6, -6, 4, -1 }
local STEP_Y = { 8, -8, 3, -3, 1, -1 }
local animators = {}
local function BagAnimator(frame)
  local a = animators[frame]
  if a then return a end
  a = { move = frame:CreateAnimationGroup(), squash = frame:CreateAnimationGroup(), steps = {} }
  for i = 1, #STEP_X do
    local t = a.move:CreateAnimation("Translation")
    t:SetOrder(i); t:SetDuration(0.055)
    a.steps[i] = t
  end
  a.scale = a.squash:CreateAnimation("Scale")
  a.scale:SetOrigin("BOTTOM", 0, 0)
  a.scale:SetDuration(0.28)
  a.scale:SetSmoothing("OUT")
  animators[frame] = a
  return a
end

local function BagReact(power)
  local a = BagAnimator(RealBagVisible() and MainMenuBarBackpackButton or ghost)
  if db.bounce or db.wiggle then
    a.move:Stop()
    for i, t in ipairs(a.steps) do
      t:SetOffset(db.wiggle and STEP_X[i] * power or 0, db.bounce and STEP_Y[i] * power or 0)
    end
    a.move:Play()
  end
  if db.bounce then
    a.squash:Stop()
    local s = 0.28 * power
    a.scale:SetScaleFrom(1 + s, 1 - s * 0.8)
    a.scale:SetScaleTo(1, 1)
    a.squash:Play()
  end
end

---------------------------------------------------------------------------
-- Little bits: trail puffs, sparkles, rings, glows
---------------------------------------------------------------------------
local bits, freeBits, bitCount = {}, {}, 0
local function Bit(tex, x, y, size, life, r, g, b, vx, vy, grow, alpha)
  local t = table.remove(freeBits)
  if not t then
    if bitCount >= MAX_BITS then return end
    bitCount = bitCount + 1
    t = { tex = overlay:CreateTexture(nil, "ARTWORK") }
    t.tex:SetBlendMode("ADD")
  end
  t.x, t.y, t.size, t.life, t.age = x, y, size, life, 0
  t.vx, t.vy, t.grow, t.alpha = vx or 0, vy or 0, grow or 0, alpha or 1
  t.tex:SetTexture(PATH .. tex)
  t.tex:SetVertexColor(r, g, b)
  t.tex:SetAlpha(0)
  t.tex:Show()
  bits[#bits + 1] = t
end

local function UpdateBits(dt)
  for i = #bits, 1, -1 do
    local t = bits[i]
    t.age = t.age + dt
    local p = t.age / t.life
    if p >= 1 then
      t.tex:Hide()
      table.remove(bits, i)
      freeBits[#freeBits + 1] = t
    else
      t.vy = t.vy - (t.vy ~= 0 and 260 * dt or 0)
      t.x, t.y = t.x + t.vx * dt, t.y + t.vy * dt
      local s = max(1, t.size * (1 + t.grow * p))
      t.tex:SetSize(s, s)
      t.tex:SetPoint("CENTER", overlay, "BOTTOMLEFT", t.x, t.y)
      t.tex:SetAlpha(t.alpha * (1 - p))
    end
  end
end

local function Burst(x, y, n, speed, size, r, g, b)
  for i = 1, n do
    local a = (i + random()) / n * 2 * pi
    local v = speed * (0.6 + random() * 0.6)
    Bit("Star", x, y, size * (0.7 + random() * 0.6), 0.4 + random() * 0.25, r, g, b, cos(a) * v, sin(a) * v + 40, -0.6)
  end
end

---------------------------------------------------------------------------
-- Sounds
---------------------------------------------------------------------------
local combo, lastPop = 0, 0
local function Sound(it)
  if not db.sound then return end
  local now = GetTime()
  local file
  if it.big then
    file = "Rare"
  elseif now - lastPop < 0.05 then
    return
  elseif it.coin then
    file = "Coin"
  else
    combo = (now - lastPop < 0.7) and min(combo + 1, 5) or 1   -- each pop in a row is a bit higher
    file = "Pop" .. combo
  end
  lastPop = now
  PlaySoundFile(PATH .. file .. ".ogg", "SFX")
end

---------------------------------------------------------------------------
-- Flying items
---------------------------------------------------------------------------
local flying, freeItems, itemCount = {}, {}, 0

local function NewItem()
  local f = CreateFrame("Frame", nil, overlay)
  f:SetSize(36, 36)
  f.rays = f:CreateTexture(nil, "BACKGROUND", nil, 0)
  f.rays:SetTexture(PATH .. "Rays"); f.rays:SetBlendMode("ADD")
  f.rays:SetPoint("CENTER"); f.rays:SetSize(130, 130)
  f.halo = f:CreateTexture(nil, "BACKGROUND", nil, 1)
  f.halo:SetTexture(PATH .. "Glow"); f.halo:SetBlendMode("ADD")
  f.halo:SetPoint("CENTER"); f.halo:SetSize(84, 84)
  f.edge = f:CreateTexture(nil, "BORDER")
  f.edge:SetPoint("TOPLEFT", -2, 2); f.edge:SetPoint("BOTTOMRIGHT", 2, -2)
  f.icon = f:CreateTexture(nil, "ARTWORK")
  f.icon:SetAllPoints()
  f.count = f:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
  f.count:SetPoint("BOTTOMRIGHT", -1, 2)
  return { f = f }
end

local lastLaunch = 0
-- o: icon, quality, count, coin ("gold"/"silver"/"copper"), x, y
local function Launch(o)
  local it = table.remove(freeItems)
  if not it then
    if itemCount >= MAX_ITEMS then return end
    itemCount = itemCount + 1
    it = NewItem()
  end
  local q = o.quality or 1
  local f = it.f
  it.coin = o.coin
  it.big = db.bigShow and not o.coin and q >= 3
  it.epic = it.big and q >= 4
  if o.coin then
    it.r, it.g, it.b = unpack(COIN_COLOR[o.coin])
    f.icon:SetTexture(COIN[o.coin]); f.icon:SetTexCoord(0, 1, 0, 1)
  else
    it.r, it.g, it.b = QualityColor(q)
    f.icon:SetTexture(o.icon or 134400); f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  end
  f.edge:SetShown(not o.coin)
  f.edge:SetColorTexture(it.r, it.g, it.b, 1)
  f.halo:SetVertexColor(it.r, it.g, it.b)
  f.halo:SetAlpha((it.big and 0.9) or (q >= 2 and 0.6) or 0.3)
  f.rays:SetVertexColor(it.r, it.g, it.b)
  f.rays:SetShown(it.big)
  f.count:SetText((o.count or 1) > 1 and o.count or "")

  -- Several items at once leave one after another
  local now = GetTime()
  local start = max(now, lastLaunch + 0.08)
  if start - now > 1.5 then start = now + 1.5 end
  lastLaunch = start
  it.t = now - start

  it.scale = db.size * (o.coin and 0.55 or it.epic and 1.7 or it.big and 1.4 or 1)
  it.popT = 0.28 / db.speed
  it.hangT = (it.epic and 0.85 or it.big and 0.55 or 0.12 + random() * 0.1) / db.speed
  it.flyT = (0.5 + random() * 0.1) / db.speed
  it.x0, it.y0 = o.x, o.y
  local w, h = overlay:GetWidth(), overlay:GetHeight()
  it.x1 = min(max(o.x + random(-85, 85), 50), w - 50)
  it.y1 = min(max(o.y + random(55, 120), 50), h - 50)
  it.side = random(-70, 70)
  it.lift = 90 + random() * 90
  it.trailT, it.popped = 0, false
  f:SetAlpha(0)
  f:Show()
  flying[#flying + 1] = it
  overlay:Show()
end

local function Land(it, x, y)
  local power = it.epic and 1.7 or it.big and 1.35 or it.coin and 0.6 or 1
  BagReact(power)
  if db.glow then
    Bit("Glow", x, y, 110 * power, 0.45, it.r, it.g, it.b, 0, 0, 0.3)
    if it.big then Bit("Ring", x, y, 50, 0.5, it.r, it.g, it.b, 0, 0, 3) end
  end
  if db.sparkle then
    Burst(x, y, it.epic and 26 or it.big and 16 or it.coin and 3 or 7, it.big and 190 or 110, it.big and 26 or 18, it.r, it.g, it.b)
  end
  Sound(it)
end

local function Place(it, x, y, scale, alpha)
  local f = it.f
  f:SetScale(scale)
  f:ClearAllPoints()
  f:SetPoint("CENTER", overlay, "BOTTOMLEFT", x / scale, y / scale)
  f:SetAlpha(alpha)
end

local function UpdateItem(it, dt, bx, by)
  it.t = it.t + dt
  local t = it.t
  if t < 0 then return end
  if it.big then it.f.rays:SetRotation(t * 1.4) end

  if t < it.popT then                      -- pop out, slightly overshooting
    local p = t / it.popT
    local u = p - 1
    local e = 1 + 2.7 * u * u * u + 1.7 * u * u
    Place(it, it.x0 + (it.x1 - it.x0) * e, it.y0 + (it.y1 - it.y0) * e, max(0.05, it.scale * (0.2 + 0.8 * e)), min(1, p * 4))
    return
  end
  if not it.popped then
    it.popped = true
    if it.big then
      Burst(it.x1, it.y1, it.epic and 18 or 10, 150, 22, it.r, it.g, it.b)
      Bit("Ring", it.x1, it.y1, 60, 0.5, it.r, it.g, it.b, 0, 0, 2)
    end
  end

  t = t - it.popT
  if t < it.hangT then                     -- hang
    local pulse = it.big and 1 + 0.06 * sin(t * 14) or 1
    Place(it, it.x1, it.y1 + 4 * sin(t / it.hangT * pi), it.scale * pulse, 1)
    return
  end

  local p = (t - it.hangT) / it.flyT       -- swoop into the bag
  if p >= 1 then return true end
  local e = p ^ 1.9
  local cx, cy = (it.x1 + bx) / 2 + it.side, max(it.y1, by) + it.lift
  local a, b, c = (1 - e) * (1 - e), 2 * (1 - e) * e, e * e
  local x, y = a * it.x1 + b * cx + c * bx, a * it.y1 + b * cy + c * by
  Place(it, x, y, it.scale * (1 - 0.55 * e), 1)
  if db.trail then
    it.trailT = it.trailT + dt
    if it.trailT > 0.014 then
      it.trailT = 0
      local s = (it.coin and 16 or 34) * it.scale * (1 - 0.4 * e)
      Bit("Glow", x, y, s, 0.32, it.r, it.g, it.b, 0, 0, -0.7, 0.75)
      if it.big and random() < 0.5 then
        Bit("Star", x + random(-8, 8), y + random(-8, 8), 18, 0.45, it.r, it.g, it.b, 0, -20, -0.5)
      end
    end
  end
end

overlay:SetScript("OnUpdate", function(self, dt)
  dt = min(dt, 0.1)
  local bx, by = BagPos()

  if #flying > 0 then
    if not RealBagVisible() then ghostLeft = 0.8 end
    for i = #flying, 1, -1 do
      local it = flying[i]
      if UpdateItem(it, dt, bx, by) then
        it.f:Hide()
        table.remove(flying, i)
        freeItems[#freeItems + 1] = it
        Land(it, bx, by)
      end
    end
  end

  if ghostLeft > 0 then
    ghostLeft = ghostLeft - dt
    ghost:ClearAllPoints()
    ghost:SetPoint("CENTER", self, "BOTTOMLEFT", bx, by)
    ghost:SetAlpha(min(1, max(0, ghostLeft / 0.4)))
    ghost:SetShown(ghostLeft > 0)
  end

  UpdateBits(dt)
  if #flying == 0 and #bits == 0 and ghostLeft <= 0 then self:Hide() end
end)

---------------------------------------------------------------------------
-- Where was it in the loot window?
---------------------------------------------------------------------------
local slots, moneySlot, slotsAt = {}, nil, 0

local function EachSlotFrame(fn)
  if LootFrame and LootFrame.ScrollBox and LootFrame.ScrollBox.ForEachFrame then
    pcall(LootFrame.ScrollBox.ForEachFrame, LootFrame.ScrollBox, function(f)
      local i = f.GetSlotIndex and f:GetSlotIndex()
      if i then fn(i, f.Item or f) end
    end)
  end
  for n = 1, 4 do
    local b = _G["LootButton" .. n]
    if b and b:IsVisible() and b.slot then fn(b.slot, b) end
  end
end

local function SavePositions()
  if not (LootFrame and LootFrame:IsVisible()) then return end
  EachSlotFrame(function(i, f)
    local x, y = CenterOf(f)
    if not x then return end
    for _, s in ipairs(slots) do if s.slot == i then s.x, s.y = x, y end end
    if moneySlot and moneySlot.slot == i then moneySlot.x, moneySlot.y = x, y end
  end)
end

local function ReadLoot()
  -- The game can announce the same loot twice, or a new corpse before the last
  -- messages arrive, so anything read within the last second is kept.
  local old, oldMoney = slots, moneySlot
  if GetTime() - slotsAt > 1 then old, oldMoney = {}, nil end
  slots, moneySlot = {}, oldMoney
  slotsAt = GetTime()
  for i = 1, GetNumLootItems() do
    local link = GetLootSlotLink(i)
    local icon, _, _, _, quality = GetLootSlotInfo(i)
    local id = link and tonumber(link:match("|Hitem:(%d+)"))
    if id then
      slots[#slots + 1] = { slot = i, id = id, icon = icon, quality = quality }
    elseif GetLootSlotType and GetLootSlotType(i) == 2 then
      if not (moneySlot and moneySlot.slot == i) then moneySlot = { slot = i } end
    end
  end
  for _, o in ipairs(old) do
    local same
    for _, s in ipairs(slots) do
      if s.slot == o.slot and s.id == o.id then s.x, s.y = o.x, o.y; same = true end
    end
    if not same then slots[#slots + 1] = o; o.slot = -1 end
  end
end

local function StartPos(s)
  if s and s.x and GetTime() - slotsAt < 60 then return s.x, s.y end
  return CursorPos()
end

---------------------------------------------------------------------------
-- Loot messages say what really reached you, so full bags or other
-- people's loot never set anything flying
---------------------------------------------------------------------------
local function Prefixes(...)
  local list = {}
  for _, g in ipairs({ ... }) do
    local p = type(_G[g]) == "string" and _G[g]:match("^(.-)%%s")
    if p and p ~= "" then list[#list + 1] = p end
  end
  return list
end
local PREFIXES = Prefixes("LOOT_ITEM_SELF", "LOOT_ITEM_SELF_MULTIPLE")
local PUSHED = Prefixes("LOOT_ITEM_PUSHED_SELF", "LOOT_ITEM_PUSHED_SELF_MULTIPLE")

local function StartsWith(msg, list)
  for _, p in ipairs(list) do if msg:sub(1, #p) == p then return true end end
end

---------------------------------------------------------------------------
-- Quest rewards. "You receive item" is also used for vendors and mail, so
-- it only counts just after a quest is handed in.
---------------------------------------------------------------------------
local questAt, questX, questY, questSpots = -100, nil, nil, {}

-- Runs as you press Complete, while the reward buttons are still on screen
local function QuestComplete()
  questAt = GetTime()
  questSpots = {}
  questX, questY = nil, nil
  if QuestFrame and QuestFrame:IsVisible() then questX, questY = CenterOf(QuestFrame) end
  for i = 1, 20 do
    local b = _G["QuestInfoRewardsFrameQuestInfoItem" .. i]
    if b and b:IsVisible() and b.type then
      local ok, link = pcall(GetQuestItemLink, b.type, b:GetID())
      local id = ok and type(link) == "string" and not Secret(link) and tonumber(link:match("|Hitem:(%d+)"))
      local x, y = CenterOf(b.Icon or b)
      if id and x then questSpots[id] = { x, y } end
    end
  end
end

local function QuestSpot(id)
  local s = id and questSpots[id]
  if s then return s[1], s[2] end
  if questX then return questX, questY end
  return CursorPos()
end

local function OnLoot(msg)
  if Secret(msg) or type(msg) ~= "string" then return end
  local fromQuest = db.quests and GetTime() - questAt < 3
  if not StartsWith(msg, PREFIXES) and not (fromQuest and StartsWith(msg, PUSHED)) then return end
  local id = tonumber(msg:match("|Hitem:(%d+)"))
  if not id then return end
  local slot
  for i, s in ipairs(slots) do
    if s.id == id then slot = table.remove(slots, i); break end
  end
  local quality = slot and slot.quality
  if not quality and C_Item.GetItemQualityByID then quality = C_Item.GetItemQualityByID(id) end
  local x, y
  if not slot and fromQuest then x, y = QuestSpot(id) else x, y = StartPos(slot) end
  Launch({
    icon = (C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or (slot and slot.icon),
    quality = quality or 1,
    count = tonumber(msg:match("|h|r%s*x(%d+)")) or 1,
    x = x, y = y,
  })
end

local COINS = {}
for _, c in ipairs({ { "gold", "GOLD_AMOUNT", 3 }, { "silver", "SILVER_AMOUNT", 3 }, { "copper", "COPPER_AMOUNT", 2 } }) do
  local word = type(_G[c[2]]) == "string" and _G[c[2]]:gsub("%%d", ""):gsub("|4.*", ""):match("^%s*(.-)%s*$")
  if word and word ~= "" then COINS[#COINS + 1] = { kind = c[1], word = word, most = c[3] } end
end

local function LaunchCoins(msg, x, y)
  local any
  for _, c in ipairs(COINS) do
    local at = msg:find(c.word, 1, true)
    local n = at and tonumber(msg:sub(1, at - 1):match("(%d+)%D*$"))
    if n and n > 0 then
      for _ = 1, min(n, c.most) do Launch({ coin = c.kind, x = x, y = y }) end
      any = true
    end
  end
  if not any then for _ = 1, 3 do Launch({ coin = "copper", x = x, y = y }) end end
end

local function OnMoney(msg)
  if not db.coins or Secret(msg) or type(msg) ~= "string" then return end
  local x, y = StartPos(moneySlot)
  moneySlot = nil
  LaunchCoins(msg, x, y)
end

local function OnQuestTurnedIn(money)
  if not db.quests then return end
  -- Quests handed in without the normal window never call QuestComplete
  if GetTime() - questAt > 3 then questSpots, questX, questY = {}, nil, nil end
  questAt = GetTime()
  if db.coins and not Secret(money) and type(money) == "number" and money > 0 then
    local x, y = QuestSpot()
    for _, c in ipairs({ { "gold", floor(money / 10000), 3 }, { "silver", floor(money / 100) % 100, 3 }, { "copper", money % 100, 2 } }) do
      for _ = 1, min(c[2], c[3]) do Launch({ coin = c[1], x = x, y = y }) end
    end
  end
end

---------------------------------------------------------------------------
-- Blizzard has its own small "item drops on the bag" effect; hide it so
-- you don't get two
---------------------------------------------------------------------------
local pushButtons
local function ApplyBlizz()
  if not pushButtons then
    pushButtons = {}
    for _, n in ipairs({ "MainMenuBarBackpackButton", "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot", "CharacterBag3Slot", "CharacterReagentBag0Slot" }) do
      local b = _G[n]
      if b and b:IsEventRegistered("ITEM_PUSH") then pushButtons[#pushButtons + 1] = b end
    end
  end
  for _, b in ipairs(pushButtons) do
    if db.enabled and db.hideBlizz then b:UnregisterEvent("ITEM_PUSH") else b:RegisterEvent("ITEM_PUSH") end
  end
end

---------------------------------------------------------------------------
-- Test
---------------------------------------------------------------------------
local function Test()
  local x, y = CursorPos()
  for _, d in ipairs({ { 132794, 0, 1 }, { 132889, 1, 5 }, { 134059, 1, 2 }, { 135274, 2, 1 }, { 133345, 3, 1 }, { 135349, 4, 1 } }) do
    Launch({ icon = d[1], quality = d[2], count = d[3], x = x, y = y })
  end
  if db.coins then
    for _, k in ipairs({ "gold", "gold", "silver", "silver", "copper" }) do Launch({ coin = k, x = x, y = y }) end
  end
end

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
local category
local function BuildOptions()
  local p = CreateFrame("Frame")
  p:Hide()
  local title = p:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16); title:SetText("Yoink")
  local sub = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
  sub:SetText("Loot pops out and flies into your bag.")

  local function Tip(frame, head, body)
    frame:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(head, 1, 0.82, 0)
      GameTooltip:AddLine(body, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  local function Section(text, x, y)
    local h = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", x, y); h:SetText(text)
    local line = p:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 0.82, 0, 0.25); line:SetHeight(1)
    line:SetPoint("TOPLEFT", h, "BOTTOMLEFT", 0, -4); line:SetWidth(260)
  end
  local function Check(key, label, tip, x, y)
    local c = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
    c:SetPoint("TOPLEFT", x, y); c:SetSize(26, 26)
    local t = c.Text or c:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    t:SetFontObject("GameFontHighlight"); t:ClearAllPoints()
    t:SetPoint("LEFT", c, "RIGHT", 2, 1); t:SetText(label)
    c:SetHitRectInsets(0, -(t:GetStringWidth() + 4), 0, 0)
    c:SetScript("OnShow", function(self) self:SetChecked(db[key]) end)
    c:SetScript("OnClick", function(self)
      db[key] = self:GetChecked() and true or false
      PlaySound(db[key] and 856 or 857)
      ApplyBlizz()
    end)
    Tip(c, label, tip)
  end
  local function Slider(key, label, tip, x, y)
    local l = p:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    l:SetPoint("TOPLEFT", x, y); l:SetText(label)
    local s = CreateFrame("Slider", nil, p)
    s:SetOrientation("HORIZONTAL"); s:SetSize(200, 17); s:SetPoint("TOPLEFT", x + 2, y - 20)
    s:SetHitRectInsets(0, 0, -6, -6)
    local bg = s:CreateTexture(nil, "BACKGROUND")
    bg:SetColorTexture(0, 0, 0, 0.6); bg:SetPoint("LEFT"); bg:SetPoint("RIGHT"); bg:SetHeight(6)
    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    s:SetMinMaxValues(0.5, 2); s:SetValueStep(0.1); s:SetObeyStepOnDrag(true)
    local val = s:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    val:SetPoint("LEFT", s, "RIGHT", 10, 0)
    s:SetScript("OnShow", function(self) self:SetValue(db[key]); val:SetText(string.format("%d%%", db[key] * 100 + 0.5)) end)
    s:SetScript("OnValueChanged", function(_, v)
      db[key] = floor(v * 10 + 0.5) / 10
      val:SetText(string.format("%d%%", db[key] * 100 + 0.5))
    end)
    Tip(s, label, tip)
  end

  local L, R = 20, 320
  Section("Flying Loot", L, -64)
  Check("enabled", "Enable Yoink", "Items you loot fly into your bag.", L, -84)
  Check("coins", "Coins", "Coins fly out when you loot money.", L, -110)
  Check("trail", "Trail", "A glowing trail in the item's quality color.", L, -136)
  Check("bigShow", "Bigger show for rare and epic", "Rare and better items are larger, spin light rays and land harder.", L, -162)
  Check("quests", "Quest rewards", "Items and coins from quests fly into your bag too.", L, -214)
  Check("sound", "Sounds", "A soft pop when items land, a clink for coins and a chime for rare items.", L, -188)

  Section("Bag", R, -64)
  Check("bounce", "Bounce", "The bag squashes and hops when something lands.", R, -84)
  Check("wiggle", "Wiggle", "The bag shakes from side to side.", R, -110)
  Check("glow", "Glow", "The bag flashes in the item's quality color.", R, -136)
  Check("sparkle", "Sparkles", "Little stars burst out of the bag.", R, -162)
  Check("hideBlizz", "Hide Blizzard's bag effect", "Turns off the game's own small item-drop effect on the bag buttons, so you don't see two.", R, -188)

  Slider("size", "Item Size", "How big the flying items are.", L, -262)
  Slider("speed", "Speed", "How fast the items fly.", R, -262)

  local b = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  b:SetSize(140, 24); b:SetPoint("TOPLEFT", L, -326); b:SetText("Test")
  b:SetScript("OnClick", Test)
  Tip(b, "Test", "Throws some pretend loot at your bag. You can also type /yoink test.")

  category = Settings.RegisterCanvasLayoutCategory(p, "Yoink")
  Settings.RegisterAddOnCategory(category)
end

SLASH_YOINK1 = "/yoink"
SlashCmdList.YOINK = function(msg)
  msg = (msg or ""):lower():match("^%s*(.-)%s*$")
  if not db then return end
  if msg == "test" then
    Test()
  elseif msg == "on" or msg == "off" then
    db.enabled = msg == "on"
    ApplyBlizz()
    print(PREFIX .. msg)
  elseif category then
    Settings.OpenToCategory(category:GetID())
  end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self, e, msg, _, money)
  if e == "PLAYER_LOGIN" then
    YoinkDB = YoinkDB or {}
    db = YoinkDB
    for k, v in pairs(DEFAULTS) do if db[k] == nil then db[k] = v end end
    BuildOptions()
    ApplyBlizz()
    if GetQuestReward then hooksecurefunc("GetQuestReward", function() pcall(QuestComplete) end) end
    for _, n in ipairs({ "LOOT_READY", "LOOT_OPENED", "CHAT_MSG_LOOT", "CHAT_MSG_MONEY", "QUEST_TURNED_IN" }) do self:RegisterEvent(n) end
  elseif not db.enabled then
    return
  elseif e == "LOOT_READY" then
    ReadLoot()
  elseif e == "LOOT_OPENED" then
    if #slots == 0 and not moneySlot then ReadLoot() end
    SavePositions()
    C_Timer.After(0, SavePositions)     -- once more after the window has settled
  elseif e == "CHAT_MSG_LOOT" then
    OnLoot(msg)
  elseif e == "CHAT_MSG_MONEY" then
    OnMoney(msg)
  elseif e == "QUEST_TURNED_IN" then
    OnQuestTurnedIn(money)
  end
end)
