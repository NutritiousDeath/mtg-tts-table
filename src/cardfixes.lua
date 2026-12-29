--[[
  cardfixes.lua
  Card abilities the general reader can't work out, from bug reports in real games:
    The Ozolith, Yggdrasil, Buster Sword, Wyleth, Vraska the Silencer, Aphelia, "put a <keyword> counter on each
    creature you control" (Vraska Joins Up), Sosuke's Summons and other cards that return themselves from the
    graveyard, and "you control target player during that player's next turn" (Mindslaver, Emrakul: guard.lua).
  Effects.cardFx asks CardFixes.run first; CardFixes.takes says which ones pick their own targets as they resolve.
--]]

CardFixes = {}

local GOOD = { 0.55, 0.9, 0.6 }
local INFO = { 0.75, 0.8, 0.9 }
local ON = { battlefield = true, lands = true }
local NUM = { a = 1, an = 1, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7 }

local function say(it, msg, color)
  printToAll("MTG > " .. tostring(it.name) .. ": " .. msg, color or GOOD)
end

local function lower(obj)
  return tostring(CardData.get(obj).oracle or ""):lower()
end

local function sourceOf(it)
  local o = it.source and getObjectFromGUID(it.source)
  if o and not o.isDestroyed() then
    return o
  end
  return nil
end

local function settle(card, delay)
  Wait.time(function()
    if card and not card.isDestroyed() then
      Zones.refresh(card)
      Counters.setup(card)
    end
  end, delay or 0.8)
end

---------------------------------------------------------------------------
-- A card in some seat's graveyard / exile: loose, or inside the pile
---------------------------------------------------------------------------

-- Returns { obj = loose card } or { pile = deck, guid }, seat; nil when it isn't there.
function CardFixes.find(guid, zone)
  local o = getObjectFromGUID(guid)
  if o and not o.isDestroyed() and o.type == "Card" then
    local loc = Zones.regionAt(o.getPosition())
    if loc.region == zone then
      return { obj = o, guid = guid, name = o.getName(), notes = o.getGMNotes() }, loc.seat
    end
    return nil
  end
  for _, seat in ipairs(TableSetup.activeSeats()) do
    local pile = Library.pileIn(seat, zone)
    if pile and pile.type == "Deck" then
      for _, e in ipairs(pile.getObjects() or {}) do
        if e.guid == guid then
          return { pile = pile, guid = guid, name = e.name or e.nickname or "?", notes = e.gm_notes or "" }, seat
        end
      end
    end
  end
  return nil
end

-- Take it out to `pos` (face up for `seat`). Returns the card.
function CardFixes.take(e, seat, pos, tapped)
  local yaw = TableSetup.seat(seat).yaw
  local rot = { 0, tapped and (yaw + 90) % 360 or yaw, 0 }
  if e.obj then
    e.obj.setLock(false)
    e.obj.setRotation(rot)
    e.obj.setPosition(pos)
    return e.obj
  end
  return e.pile.takeObject({ guid = e.guid, position = pos, rotation = rot, smooth = false })
end

---------------------------------------------------------------------------
-- The Ozolith
---------------------------------------------------------------------------

local MOVABLE = { "plus", "minus", "pc", "tc", "loyalty", "other" }
local LABEL = { plus = "+1/+1", minus = "-1/-1", pc = "+1/+0", tc = "+0/+1", loyalty = "loyalty", other = "other" }

-- { plus = 2, named = { deathtouch = 1 } } as text. nil when there's nothing.
local function countersText(c)
  local bits = {}
  for _, k in ipairs(MOVABLE) do
    if (c[k] or 0) > 0 then
      table.insert(bits, c[k] .. " " .. LABEL[k])
    end
  end
  for n, v in pairs(c.named or {}) do
    table.insert(bits, v .. " " .. n)
  end
  return #bits > 0 and table.concat(bits, ", ") or nil
end

-- What's on a card now, with named counters apart from the "other" total they're also counted in.
local function countersOn(c, named)
  local out = { named = {} }
  for _, k in ipairs(MOVABLE) do
    out[k] = c[k] or 0
  end
  for n, v in pairs(named or {}) do
    out.named[n] = v
    out.other = math.max(0, out.other - v)
  end
  return out
end

local function putCounters(obj, c, seat)
  for _, k in ipairs(MOVABLE) do
    if (tonumber(c[k]) or 0) > 0 then
      Counters.place(obj, k, tonumber(c[k]), seat)
    end
  end
  for n, v in pairs(c.named or {}) do
    Counters.addNamed(obj, n, tonumber(v) or 0, seat)
  end
end

local OZOLITH = "if it had counters on it, put those counters on"

Events.on("cardMoved", function(d)
  if d.card == nil or d.from == nil or d.to == nil or not ON[d.from.region] or ON[d.to.region]
      or not (GameState.data and GameState.data.started) or not Triggers.isOn() then
    return
  end
  local g = d.card.getGUID()
  local last = Counters.lastKnown and Counters.lastKnown[g]
  if last == nil or not Effects.cardTypes(d.card).creature then
    return
  end
  local had = countersOn(last, Counters.lastNamed and Counters.lastNamed[g])
  local text = countersText(had)
  if text == nil then
    return
  end
  for _, o in ipairs(getObjectsWithTag("MTGCard")) do
    if o.type == "Card" and o ~= d.card and not o.isDestroyed() and Effects.fieldSeat(o) == d.from.seat
        and lower(o):find(OZOLITH, 1, true) then
      Stack.pushAbility(d.from.seat, o.getName(), "Whenever a creature you control leaves the battlefield, if it had counters on it, "
        .. "put those counters on " .. o.getName() .. ". (" .. tostring(d.name) .. ": " .. text .. ")", CardFixes.face(o),
        { trigger = true, source = o.getGUID(), cards = had })
    end
  end
end)

function CardFixes.face(o)
  local f = ""
  pcall(function() f = o.getCustomObject().face or "" end)
  return f
end

local FX = {}

FX.ozolithIn = function(it, low)
  if not low:find(OZOLITH, 1, true) then
    return false
  end
  local src = sourceOf(it)
  if src == nil or type(it.cards) ~= "table" then
    say(it, "it's gone, so the counters are too.", INFO)
    return true
  end
  putCounters(src, it.cards, it.controller)
  say(it, "gets " .. tostring(countersText(it.cards)) .. ".")
  return true
end

FX.ozolithOut = function(it, low)
  if not low:find("you may move all counters from", 1, true) or not low:find("onto target creature", 1, true) then
    return false
  end
  local src = sourceOf(it)
  local have = src and countersOn(Counters.get(src), Counters.named(src))
  local text = have and countersText(have)
  if text == nil then
    say(it, "it has no counters to move.", INFO)
    return true
  end
  Effects.askChoice(it.controller, it.name .. ": move the counters?", "Click MOVE HERE on the creature that gets " .. text .. ", or keep them.",
    { { label = "KEEP THEM", value = false } }, function(obj)
      if not obj or obj.isDestroyed() or src.isDestroyed() then
        return
      end
      Counters.clear(src)
      Counters.render(src)
      putCounters(obj, have, it.controller)
      say(it, text .. " moved onto " .. obj.getName() .. ".")
    end, { filter = function(o) return Effects.cardTypes(o).creature == true end, label = "MOVE HERE" })
  return true
end

---------------------------------------------------------------------------
-- Yggdrasil: "{T}: Exile the top three cards of your library." (remembered as exiled with it)
---------------------------------------------------------------------------

FX.exileTop = function(it, low)
  local w = low:match("^%s*exile the top (%a+) cards? of your library%.?%s*$")
  local n = w == "card" and 1 or NUM[w or ""]
  if low:match("^%s*exile the top card of your library%.?%s*$") then
    n = 1
  end
  if n == nil then
    return false
  end
  local seat, names = it.controller, {}
  local yaw = TableSetup.seat(seat).yaw
  local ex = GameState.data.exiledWith or {}
  GameState.data.exiledWith = ex
  local function one(k)
    local lib = k <= n and Library.find(seat) or nil
    if lib == nil then
      say(it, seat .. " exiles " .. (#names > 0 and table.concat(names, ", ") or "nothing (empty library)") .. ".")
      return
    end
    local pos = TableSetup.slot(seat, "exile", TableSetup.SURFACE_TOP + 1.5 + k * 0.3)
    local card = lib
    if lib.type == "Deck" then
      card = lib.takeObject({ index = 0, position = pos, rotation = { 0, yaw, 0 }, smooth = false })
    else
      lib.setRotation({ 0, yaw, 0 })
      lib.setPosition(pos)
    end
    if card == nil then
      return
    end
    table.insert(names, card.getName())
    if it.source then
      ex[it.source] = ex[it.source] or {}
      table.insert(ex[it.source], card.getGUID())
    end
    -- Counted as moved before it can slide into the exile pile.
    Wait.time(function() if not card.isDestroyed() then pcall(Zones.refresh, card) end end, 0.2)
    Wait.time(function() one(k + 1) end, 0.4)
  end
  one(1)
  return true
end

---------------------------------------------------------------------------
-- Buster Sword, Wyleth, Aphelia
---------------------------------------------------------------------------

FX.drawThenFree = function(it, low)
  if not low:find("draw a card, then you may cast a spell from your hand with mana value less than or equal to that damage without paying its mana cost", 1, true) then
    return false
  end
  local seat, max = it.controller, tonumber(it.amount) or 0
  Actions.draw(seat, 1, it.name)
  -- The new card counts too: ask once it's in the hand.
  Wait.time(function()
    Effects.pickFromHand(seat, it.name .. ": cast a spell free?", "Mana value " .. max .. " or less, without paying its mana cost.",
      function(o, d)
        return not tostring(d.typeLine or ""):find("Land", 1, true) and (tonumber(d.cmc) or 0) <= max
      end, function(card, none)
        if card == nil then
          say(it, none and (seat .. " has no spell with mana value " .. max .. " or less.") or (seat .. " casts nothing."), INFO)
          return
        end
        GameState.data.freeCast = GameState.data.freeCast or {}
        GameState.data.freeCast[card.getGUID()] = true
        card.setLock(false)
        say(it, seat .. " casts " .. card.getName() .. " without paying its mana cost.")
        Stack.pushCard(card, seat, { seat = seat, region = "hand" })
      end)
  end, 1.4)
  return true
end

FX.drawPerGear = function(it, low)
  local what = low:match("draw a card for each ([%a ]-) attached to")
  if what == nil then
    return false
  end
  local src = sourceOf(it)
  local n = 0
  for _, a in ipairs(src and Equip.attachments(src) or {}) do
    local tl = tostring(CardData.get(a).typeLine or ""):lower()
    if (what:find("aura", 1, true) and tl:find("aura", 1, true)) or (what:find("equipment", 1, true) and tl:find("equipment", 1, true)) then
      n = n + 1
    end
  end
  if n == 0 then
    say(it, "nothing is attached to it, so no cards.", INFO)
  else
    Actions.draw(it.controller, n, it.name)
    say(it, it.controller .. " draws " .. n .. ".")
  end
  return true
end

-- Aphelia: "Until end of turn, whenever one or more Gorgons and/or Snakes you control deal combat damage to a
-- player, that player loses half their life, rounded up."
FX.halfLife = function(it, low)
  local kinds = low:match("until end of turn, whenever one or more ([%a/ ]-) you control deal combat damage to a player, that player loses half their life, rounded up")
  if kinds == nil then
    return false
  end
  local words = {}
  for w in kinds:gmatch("%a+") do
    if w ~= "and" and w ~= "or" then
      table.insert(words, (w:gsub("s$", "")))
    end
  end
  GameState.data.halfLife = GameState.data.halfLife or {}
  table.insert(GameState.data.halfLife, { seat = it.controller, words = words, name = it.name, taken = (GameState.data.turn or {}).taken })
  say(it, "until end of turn, a player dealt combat damage by " .. it.controller .. "'s " .. kinds .. " loses half their life.")
  return true
end

local HALF = "That player loses half their life, rounded up."
FX.halfLifeHit = function(it, low)
  if low ~= HALF:lower() or it.that == nil then
    return false
  end
  local p = GameState.player(it.that)
  local n = p and math.ceil(math.max(0, tonumber(p.life) or 0) / 2) or 0
  if n > 0 then
    Trackers.changeLife(it.that, -n, it.name)
  end
  say(it, it.that .. " loses half their life (" .. n .. ").")
  return true
end

-- Combat damage to players (triggers.lua): list of { obj, controller, seat, amount }.
function CardFixes.combatDamage(list)
  local taken = (GameState.data.turn or {}).taken
  local keep = {}
  for _, h in ipairs(GameState.data.halfLife or {}) do
    if h.taken == taken then
      table.insert(keep, h)
      local hit = {}
      for _, e in ipairs(list) do
        if e.controller == h.seat and e.seat and not hit[e.seat] and not e.obj.isDestroyed() then
          for _, w in ipairs(h.words) do
            if not hit[e.seat] and Triggers.hasCreatureType(e.obj, w) then
              hit[e.seat] = true
              Stack.pushAbility(h.seat, h.name, HALF, "", { trigger = true, that = e.seat })
            end
          end
        end
      end
    end
  end
  GameState.data.halfLife = keep
end

---------------------------------------------------------------------------
-- Vraska, the Silencer: the dead creature comes back as a Treasure under your control
---------------------------------------------------------------------------

local TREASURE = "{T}, Sacrifice this artifact: Add one mana of any color."

FX.treasured = function(it, low)
  local cost = low:match("you may pay (%b{})%. if you do, return that card to the battlefield tapped under your control")
  if cost == nil or not low:find("treasure artifact", 1, true) then
    return false
  end
  local seat = it.controller
  local e = it.thatCard and CardFixes.find(it.thatCard, "graveyard")
  if e == nil then
    say(it, "that card isn't in a graveyard any more, so nothing comes back.", INFO)
    return true
  end
  Effects.askChoice(seat, it.name .. ": pay " .. cost:upper() .. "?", "Return " .. e.name .. " to the battlefield tapped under your control, as a Treasure.",
    { { label = "PAY " .. cost:upper(), value = true }, { label = "NO", value = false } }, function(yes)
      if not yes then
        say(it, seat .. " doesn't pay.", INFO)
        return
      end
      local now = CardFixes.find(it.thatCard, "graveyard")
      if now == nil then
        say(it, "that card isn't in a graveyard any more, so nothing comes back.", INFO)
        return
      end
      if ManaChips.pay(seat, cost:upper(), it.name) == nil then
        broadcastToColor("Pay " .. cost:upper() .. " for " .. it.name .. " yourself: your mana pool is empty.", seat, INFO)
      end
      local owner
      local _, from = CardFixes.find(it.thatCard, "graveyard")
      owner = from
      local card = CardFixes.take(now, seat, TableSetup.slot(seat, "battlefield", TableSetup.SURFACE_TOP + 2), true)
      if card == nil then
        return
      end
      if owner and owner ~= seat and Effects.setOwner then
        Effects.setOwner(card, owner)
      end
      local old = card.getGMNotes()
      local ok, d = pcall(JSON.decode, old)
      if ok and type(d) == "table" then
        d.typeLine = "Artifact — Treasure"
        d.types = { "Artifact" }
        d.power, d.toughness, d.loyalty = nil, nil, nil
        d.oracle = tostring(d.oracle or "") .. "\n" .. TREASURE
        GameState.data.treasured = GameState.data.treasured or {}
        GameState.data.treasured[card.getGUID()] = old
        card.setGMNotes(JSON.encode(d))
      end
      settle(card)
      say(it, card.getName() .. " comes back tapped under " .. seat .. "'s control, as a Treasure.")
    end)
  return true
end

-- It's its old self again anywhere else.
Events.onFirst("cardMoved", function(d)
  local t = GameState.data and GameState.data.treasured
  if t == nil or d.card == nil or d.from == nil or not ON[d.from.region] or (d.to and ON[d.to.region]) then
    return
  end
  local g = d.card.getGUID()
  if t[g] then
    d.card.setGMNotes(t[g])
    t[g] = nil
  end
end)

---------------------------------------------------------------------------
-- "Put a deathtouch counter on each creature you control"
---------------------------------------------------------------------------

FX.namedOnEach = function(it, low)
  local kind, whose = low:match("put an? ([%a ]-) counter on each (%a*) ?creatures? you control")
  if kind == nil or kind == "" or (whose ~= "" and whose ~= "other") then
    return false
  end
  local n = 0
  for _, o in ipairs(getObjectsWithTag("MTGCard")) do
    if o.type == "Card" and not o.isDestroyed() and not Faces.unknown(o) and Effects.fieldSeat(o) == it.controller
        and Effects.cardTypes(o).creature and not (whose == "other" and o.getGUID() == it.source) then
      Counters.addNamed(o, kind, 1, it.controller)
      n = n + 1
    end
  end
  say(it, "a " .. kind .. " counter on " .. n .. " creature" .. (n == 1 and "" or "s") .. ".")
  return true
end

---------------------------------------------------------------------------
-- Cards that return themselves from the graveyard when a creature enters (Sosuke's Summons)
---------------------------------------------------------------------------

Events.on("cardMoved", function(d)
  if d.card == nil or d.from == nil or d.to == nil or not ON[d.to.region] or ON[d.from.region] or d.to.seat == nil
      or not (GameState.data and GameState.data.started) or not Triggers.isOn() or d.card.isDestroyed()
      or Faces.unknown(d.card) or not Effects.cardTypes(d.card).creature then
    return
  end
  for _, e in ipairs(Triggers.yardCards(d.to.seat)) do
    for line in (tostring(e.oracle) .. "\n"):gmatch("([^\n]*)\n") do
      local low = line:lower()
      local what = low:match("^whenever an? ([%a ]-) you control enters, you may return [^%.]- from your graveyard to your hand")
      if what then
        local nontoken = what:find("nontoken ", 1, true) ~= nil
        local kind = what:gsub("nontoken ", ""):gsub(" creature$", "")
        if not (nontoken and d.card.hasTag("Token")) and (kind == "creature" or Triggers.hasCreatureType(d.card, kind)) then
          Stack.pushAbility(d.to.seat, e.name, line, "", { trigger = true, source = e.guid, thatCard = d.card.getGUID() })
        end
      end
    end
  end
end)

FX.selfToHand = function(it, low)
  if not low:find("^whenever an? [%a ]- you control enters, you may return [^%.]- from your graveyard to your hand") then
    return false
  end
  local seat = it.controller
  if it.source == nil or CardFixes.find(it.source, "graveyard") == nil then
    say(it, "it isn't in the graveyard any more.", INFO)
    return true
  end
  Effects.askChoice(seat, it.name .. ": return it?", "Return " .. it.name .. " from your graveyard to your hand?",
    { { label = "YES", value = true }, { label = "NO", value = false } }, function(yes)
      local e = yes and CardFixes.find(it.source, "graveyard")
      if not e then
        say(it, yes and "it isn't in the graveyard any more." or (seat .. " leaves it in the graveyard."), INFO)
        return
      end
      local card = CardFixes.take(e, seat, Player[seat].getHandTransform().position)
      settle(card, 1)
      say(it, seat .. " returns it from their graveyard to their hand.")
    end)
  return true
end

---------------------------------------------------------------------------
-- "You control target player during that player's next turn" (Mindslaver, Emrakul, Worst Fears)
---------------------------------------------------------------------------

FX.mindControl = function(it, low)
  if not low:find("during that player's next turn", 1, true)
      or not (low:find("you control target ", 1, true) or low:find("you gain control of target opponent", 1, true)
        or low:find("you gain control of target player", 1, true)) then
    return false
  end
  local seat = it.controller
  local extra = low:find("after that turn, that player takes an extra turn", 1, true) ~= nil
  for _, e in ipairs(it.preTargets or {}) do
    if e.kind == "player" and e.seat and e.seat ~= seat then
      Guard.takeControl(e.seat, seat, it.name, extra)
      return true
    end
  end
  local ch = {}
  for _, c in ipairs(TableSetup.activeSeats()) do
    local p = GameState.player(c)
    if c ~= seat and p and not p.eliminated then
      table.insert(ch, { label = c:upper(), value = c })
    end
  end
  Effects.askChoice(seat, it.name .. ": control whom?", "You control that player during their next turn.", ch, function(c)
    if c then
      Guard.takeControl(c, seat, it.name, extra)
    end
  end)
  return true
end

---------------------------------------------------------------------------

local ORDER = { "ozolithIn", "ozolithOut", "exileTop", "drawThenFree", "drawPerGear", "halfLife", "halfLifeHit", "treasured",
  "namedOnEach", "selfToHand", "mindControl" }

function CardFixes.run(it, low)
  for _, k in ipairs(ORDER) do
    local ok, did = pcall(FX[k], it, low)
    if not ok then
      Events.noteError(tostring(it.name) .. " (" .. k .. ")", did)
      return true
    end
    if did then
      return true
    end
  end
  return false
end

function CardFixes.takes(low)
  return low:find("you may move all counters from", 1, true) ~= nil or low:find("during that player's next turn", 1, true) ~= nil
end

-- Lines triggers.lua shouldn't warn about: they're watched here.
function CardFixes.handles(low)
  return low:find(OZOLITH, 1, true) ~= nil or low:find("from your graveyard to your hand", 1, true) ~= nil and low:find("^whenever an? [%a ]- you control enters") ~= nil
end
