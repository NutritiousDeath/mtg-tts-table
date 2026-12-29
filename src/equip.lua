--[[
  equip.lua
  Equipment and Auras that sit on a creature.

  Drop an Equipment (or an Aura that says "enchanted creature") on top of a
  creature on the battlefield and the table attaches it: the creature gets
  its +N/+N and keywords (haste ends summoning sickness, protection and so
  on show on the creature), and its "whenever equipped creature attacks /
  deals combat damage to a player" triggers go on the stack when that
  creature does it. Dragging the creature carries the attachments along.
  Drag the equipment off (or right-click > Unattach) to detach it. When the
  creature or the equipment leaves the battlefield they separate.

  State: GameState.data.attached[equipment guid] = creature guid.
--]]

Equip = {}

local INFO = { 0.75, 0.8, 0.9 }
local GOOD = { 0.55, 0.9, 0.6 }
local ON_FIELD = { battlefield = true, lands = true }
local REACH = 2.3          -- drop within this distance of a creature's centre
local KEYWORDS = { "first strike", "double strike", "flying", "trample", "lifelink", "deathtouch", "vigilance",
  "haste", "indestructible", "hexproof", "shroud", "menace", "reach", "protection", "ward", "unblockable" }

local function attached()
  local d = GameState.data
  d.attached = d.attached or {}
  return d.attached
end

local function cardData(obj)
  return CardData.get(obj)
end

local function typeLine(obj)
  local d = cardData(obj)
  return tostring(d.typeLine or table.concat(d.types or {}, " "))
end

local function onField(obj)
  if obj == nil or obj.isDestroyed() then
    return false
  end
  local loc = Zones.regionAt(obj.getPosition())
  return ON_FIELD[loc.region] == true, loc.seat
end

local function isCreature(obj)
  return typeLine(obj):find("Creature", 1, true) ~= nil
end

-- Is this an Equipment, or an Aura that enchants a creature?
function Equip.isAttachment(obj)
  if obj == nil or obj.isDestroyed() or obj.type ~= "Card" then
    return false
  end
  local tl = typeLine(obj)
  if tl:find("Equipment", 1, true) then
    return true
  end
  if tl:find("Aura", 1, true) then
    local o = tostring(cardData(obj).oracle or ""):lower()
    return o:find("enchanted creature", 1, true) ~= nil or Equip.landAura(obj)
  end
  return false
end

-- An Aura that goes on a land: Wild Growth ("Enchant land"), Utopia Sprawl ("Enchant Forest"), Overgrowth...
-- Returns the land subtype it needs ("forest") or "land".
function Equip.landAura(obj)
  if obj == nil or obj.isDestroyed() or not typeLine(obj):find("Aura", 1, true) then
    return nil
  end
  local o = tostring(cardData(obj).oracle or ""):lower()
  local w = o:match("^enchant (%a+)") or o:match("\nenchant (%a+)")
  if w == "land" then
    return "land"
  end
  for _, sub in ipairs({ "forest", "plains", "island", "swamp", "mountain" }) do
    if w == sub then
      return sub
    end
  end
  return nil
end

local function isLand(obj)
  return typeLine(obj):find("Land", 1, true) ~= nil
end

-- Can this Aura / Equipment go on that permanent? (Land Auras on lands of the right type; the rest on creatures.)
local function fits(att, obj)
  local la = Equip.landAura(att)
  if la then
    if not isLand(obj) then
      return false
    end
    if la == "land" then
      return true
    end
    local tl = typeLine(obj):lower()
    if tl:find(la, 1, true) then
      return true
    end
    -- Leyline of the Guildpact: lands are every basic land type.
    local _, seat = onField(obj)
    return seat ~= nil and Statics and Statics.landsEveryType and Statics.landsEveryType(seat) or false
  end
  return isCreature(obj)
end
Equip.fits = fits

-- The creature an attachment sits on (nil when none or it left).
function Equip.hostOf(att)
  local guid = att and attached()[att.getGUID()]
  if guid == nil then
    return nil
  end
  local host = getObjectFromGUID(guid)
  if host == nil or host.isDestroyed() or not onField(host) then
    return nil
  end
  return host
end

-- Still attached and in play: on a battlefield, or close beside its creature (gear fanned out past the front
-- edge of the battlefield used to stop counting: no bonus, no triggers).
local BESIDE = 6
local function inPlay(att, host)
  if onField(att) then
    return true
  end
  local a, h = att.getPosition(), host.getPosition()
  return math.abs(a.x - h.x) + math.abs(a.z - h.z) < BESIDE
end

-- Attachments on a creature: list of card objects.
function Equip.attachments(creature)
  local out = {}
  if creature == nil or creature.isDestroyed() then
    return out
  end
  local me = creature.getGUID()
  for aGuid, hGuid in pairs(attached()) do
    if hGuid == me then
      local a = getObjectFromGUID(aGuid)
      if a ~= nil and not a.isDestroyed() and inPlay(a, creature) then
        table.insert(out, a)
      end
    end
  end
  table.sort(out, function(x, y) return x.getGUID() < y.getGUID() end)
  return out
end

local COLOR_KEY = { white = "W", blue = "U", black = "B", red = "R", green = "G" }
-- Is the creature `att` sits on white / legendary / a Human...?
function Equip.hostIs(att, what)
  local host = Equip.hostOf(att)
  if host == nil then
    return false
  end
  if COLOR_KEY[what] then
    return Statics ~= nil and Statics.colorsOf(host)[COLOR_KEY[what]] == true
  end
  return typeLine(host):lower():find(what:gsub("^an? ", ""), 1, true) ~= nil
end

-- What an attachment gives its creature: { dp, dt, kws = { haste = true }, text }.
-- Only its static lines ("Equipped creature gets +2/+2 and has ...").
local function modsOf(att)
  local d = cardData(att)
  local out = { dp = 0, dt = 0, kws = {}, list = {}, lines = {} }
  local oracle = tostring(d.oracle or "")
  for raw in (oracle .. "\n"):gmatch("([^\n]*)\n") do
    local line = raw:lower()
    local head = line:sub(1, 17)
    -- Quoted abilities it gives (Thornbite Staff: 'Equipped creature has "Whenever a creature dies,
    -- untap this creature."'): read as the creature's own abilities (statics.lua Statics.grants).
    if (head == "equipped creature" or head == "enchanted creatur") and (line:find(' has "', 1, true) or line:find(' have "', 1, true)) then
      for q in line:gmatch('"([^"]*)"') do
        local t = q:gsub("%s+$", "")
        if t:sub(-1) ~= "." then
          t = t .. "."
        end
        table.insert(out.lines, t)
      end
    end
    -- Precipitous Drop: "It gets an additional -5/-5 as long as you've completed a dungeon."
    do
      local ap, at = line:match("^it gets an additional ([%+%-]%d+)/([%+%-]%d+) as long as you've completed a dungeon")
      if ap and Effects and Effects.completedDungeons then
        local who = (Effects.ownerOf and Effects.ownerOf(att)) or nil
        if who and (Effects.completedDungeons(who)) > 0 then
          out.dp = out.dp + tonumber(ap)
          out.dt = out.dt + tonumber(at)
        end
      end
    end
    -- "As long as enchanted creature is white, it gets +1/+1 and has lifelink." (Steel of the Godhead and the other
    -- hybrid Auras; "is a Human", "is legendary" too).
    do
      local is, rest = line:match("^as long as %a+ creature is ([%a ]-), it (.+)$")
      if is and Equip.hostIs(att, is) then
        local p, q = rest:match("gets? ([%+%-]%d+)/([%+%-]%d+)")
        if p then
          out.dp, out.dt = out.dp + tonumber(p), out.dt + tonumber(q)
        end
        local at = rest:find("has ", 1, true)
        for _, kw in ipairs(at and KEYWORDS or {}) do
          if rest:find(kw, at, true) and not out.kws[kw] then
            out.kws[kw] = true
            table.insert(out.list, kw)
          end
        end
        if rest:find("can't be blocked", 1, true) and not rest:find("can't be blocked ", 1, true) and not out.kws.unblockable then
          out.kws.unblockable = true
          table.insert(out.list, "unblockable")
        end
      end
    end
    if head == "equipped creature" or line:sub(1, 17) == "enchanted creatur" then
      if line:find("can't be blocked.", 1, true) and not out.kws.unblockable then
        out.kws.unblockable = true
        table.insert(out.list, "unblockable")
      end
      if not line:find("whenever", 1, true) and not line:find("when ", 1, true) then
        local p, q = line:match("gets? ([%+%-]%d+)/([%+%-]%d+)")
        if p then
          out.dp = out.dp + tonumber(p)
          out.dt = out.dt + tonumber(q)
        end
        -- Keywords after "has" / "have" (never "can't be blocked by creatures with flying").
        local at = line:find(" has ", 1, true) or line:find(" have ", 1, true)
        if at and not line:find("can't", 1, true) then
          local words = line:sub(at)
          for _, kw in ipairs(KEYWORDS) do
            if words:find(kw, 1, true) then
              out.kws[kw] = true
              table.insert(out.list, kw)
            end
          end
          local prot = words:match("protection from ([^%.;]+)")
          if prot then
            out.protection = prot
          end
        end
      end
    end
  end
  return out
end
Equip.modsOf = modsOf

-- A base power and toughness an attachment sets (Aettir and Priwen: "Equipped creature has base power and
-- toughness X/X, where X is your life total"; "Equipped creature has base power and toughness 5/5").
-- Returns bp, bt or nil. The last attached one wins.
function Equip.baseOf(creature)
  local bp, bt
  for _, a in ipairs(Equip.attachments(creature)) do
    local oracle = tostring(cardData(a).oracle or ""):lower()
    if oracle:find("has base power and toughness x/x, where x is your life total", 1, true) then
      local seat = (Effects and Effects.fieldSeat and Effects.fieldSeat(a)) or nil
      local p = seat and GameState.player(seat)
      if p and tonumber(p.life) then
        bp, bt = math.max(0, tonumber(p.life)), math.max(0, tonumber(p.life))
      end
    else
      local np, nt = oracle:match("equipped creature has base power and toughness (%d+)/(%d+)")
      if not np then
        np, nt = oracle:match("enchanted creature has base power and toughness (%d+)/(%d+)")
      end
      if np then
        bp, bt = tonumber(np), tonumber(nt)
      end
    end
  end
  return bp, bt
end

-- Creatures whose base P/T follows their controller's life (re-shown when life changes).
function Equip.lifeHosts(seat)
  local out = {}
  for ag in pairs(attached()) do
    local o = getObjectFromGUID(ag)
    if o and o.type == "Card" and not o.isDestroyed() then
      local oracle = tostring(cardData(o).oracle or ""):lower()
      if oracle:find("where x is your life total", 1, true) then
        local host = Equip.hostOf(o)
        if host and (seat == nil or (Effects and Effects.fieldSeat and Effects.fieldSeat(o) == seat)) then
          table.insert(out, host)
        end
      end
    end
  end
  return out
end

-- Total +power / +toughness the attachments give this creature.
function Equip.bonus(creature)
  local dp, dt = 0, 0
  for _, a in ipairs(Equip.attachments(creature)) do
    local m = modsOf(a)
    dp, dt = dp + m.dp, dt + m.dt
  end
  if Soulbond and Soulbond.bonus then
    local sp, st = Soulbond.bonus(creature)
    dp, dt = dp + sp, dt + st
  end
  return dp, dt
end

function Equip.hasKeyword(creature, kw)
  kw = kw:lower()
  for _, a in ipairs(Equip.attachments(creature)) do
    if modsOf(a).kws[kw] then
      return true
    end
  end
  if Soulbond and Soulbond.hasKeyword and Soulbond.hasKeyword(creature, kw) then
    return true
  end
  return false
end

-- Keywords given by attachments, for the card's label.
function Equip.keywordList(creature)
  local seen, out = {}, {}
  for _, a in ipairs(Equip.attachments(creature)) do
    local m = modsOf(a)
    for _, kw in ipairs(m.list) do
      if not seen[kw] and kw ~= "protection" then   -- protection has its own PRO line
        seen[kw] = true
        table.insert(out, kw)
      end
    end
  end
  if Soulbond and Soulbond.keywords then
    for _, kw in ipairs(Soulbond.keywords(creature)) do
      if not seen[kw] then
        seen[kw] = true
        table.insert(out, kw)
      end
    end
  end
  -- Given by other permanents (Sliver lords...).
  if Statics and Statics.grants then
    local okg, g = pcall(Statics.grants, creature)
    if okg and g then
      for _, kw in ipairs(g.kws) do
        if not seen[kw] and kw ~= "exalted" then
          seen[kw] = true
          table.insert(out, kw)
        end
      end
    end
  end
  return out
end

local function refresh(obj)
  if obj ~= nil and not obj.isDestroyed() and Counters and Counters.render then
    Counters.render(obj)
  end
end

local TUCK_STEP = 0.6   -- how much of each tucked attachment peeks out past the creature's top edge

-- Where the creature's "top" points (toward the table centre for its seat; the card's own top
-- when the seat is unknown), as a flat unit vector.
local function topDir(host)
  local _, seat = onField(host)
  local s = seat and TableSetup.seat(seat)
  if s then
    return s.inward.x, s.inward.z, s.yaw
  end
  local ok, w = pcall(function() return host.positionToWorld({ 0, 0, -1 }) end)
  local p = host.getPosition()
  if ok and w then
    local dx, dz = w.x - p.x, w.z - p.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len > 0.001 then
      return dx / len, dz / len, host.getRotation().y
    end
  end
  return 0, 1, host.getRotation().y
end

-- Tuck a creature's Equipment / Auras UNDER it, fanned out past its top edge so only each one's
-- name bar shows: the creature stays on top and its labels stay readable. The first attachment is
-- nearest, each later one peeks out a little further (and sits lower).
function Equip.tuck(host)
  if host == nil or host.isDestroyed() then
    return
  end
  local list = Equip.attachments(host)
  if #list == 0 then
    return
  end
  local p = host.getPosition()
  local ix, iz, yaw = topDir(host)
  local n = #list
  -- Close to the front edge of the battlefield: the creature steps back so all of its gear stays on the mat
  -- (past the edge, the gear counted as off the battlefield).
  local _, seat = onField(host)
  local function fitsAt(back)
    local d = TUCK_STEP * n - back
    local g, h = Zones.regionAt({ x = p.x + ix * d, y = p.y, z = p.z + iz * d }), Zones.regionAt({ x = p.x - ix * back, y = p.y, z = p.z - iz * back })
    return ON_FIELD[g.region] and g.seat == seat and ON_FIELD[h.region] and h.seat == seat
  end
  local back = 0
  while seat and back < 5 and not fitsAt(back) do
    back = back + 0.2
  end
  if back > 0 and back < 5 then
    p = { x = p.x - ix * back, y = p.y, z = p.z - iz * back }
  end
  for i, a in ipairs(list) do
    if a.held_by_color == nil then
      a.setLock(false)
      a.setRotation({ 0, yaw, 0 })
      a.setPosition({ x = p.x + ix * TUCK_STEP * i, y = p.y + 0.03 * (n - i), z = p.z + iz * TUCK_STEP * i })
    end
  end
  -- The creature settles back down on top of its gear.
  host.setPosition({ x = p.x, y = p.y + 0.03 * n + 0.15, z = p.z })
end

function Equip.attach(att, host, byColor, quiet)
  if att == nil or host == nil or att == host then
    return
  end
  local old = attached()[att.getGUID()]
  if old == host.getGUID() then
    return
  end
  attached()[att.getGUID()] = host.getGUID()
  Equip.tuck(host)
  if not quiet then
    printToAll("MTG > " .. att.getName() .. " is attached to " .. host.getName() .. ".", GOOD)
  end
  if old then
    local oldHost = getObjectFromGUID(old)
    refresh(oldHost)
    if oldHost then Counters.checkDeath(oldHost) end
  end
  refresh(att)
  refresh(host)
  -- Skullclamp on a 1/1: it has 0 toughness now, so it dies.
  Counters.checkDeath(host)
  if Counters and Counters.refreshMenu then Counters.refreshMenu(att) end
  Events.emit("attached", { attachment = att, host = host })
end

function Equip.detach(att, why)
  local host = Equip.hostOf(att)
  local had = attached()[att.getGUID()] ~= nil
  attached()[att.getGUID()] = nil
  if had then
    if why ~= "silent" then
      printToAll("MTG > " .. att.getName() .. " is no longer attached" .. (host and (" to " .. host.getName()) or "")
        .. (why and (" (" .. why .. ")") or "") .. ".", INFO)
    end
    refresh(host)
    refresh(att)
    if host then Counters.checkDeath(host) end
    if Counters and Counters.refreshMenu then Counters.refreshMenu(att) end
  end
end

-- Nearest creature (or land, for a land Aura) within reach of a spot; not an attachment.
local function creatureAt(pos, except)
  local best, bestD = nil, REACH
  for _, obj in ipairs(getObjectsWithTag("MTGCard")) do
    if obj ~= except and obj.type == "Card" and not obj.isDestroyed() and obj.held_by_color == nil
        and onField(obj) and fits(except, obj) and not Equip.isAttachment(obj) and not Faces.unknown(obj) then
      local p = obj.getPosition()
      local dx, dz = p.x - pos.x, p.z - pos.z
      local d = math.sqrt(dx * dx + dz * dz)
      if d < bestD then
        best, bestD = obj, d
      end
    end
  end
  return best
end

-- A card was let go: an attachment dropped on a creature attaches; a
-- creature with attachments drags them along.
function Equip.onDrop(color, obj)
  if obj == nil or obj.isDestroyed() or obj.type ~= "Card" then
    return
  end
  Wait.time(function()
    if obj.isDestroyed() or not onField(obj) then
      return
    end
    if Equip.isAttachment(obj) then
      local host = creatureAt(obj.getPosition(), obj)
      local current = Equip.hostOf(obj)
      if host and host ~= current then
        Equip.attach(obj, host, color)
      elseif host == nil and current then
        Equip.detach(obj, "moved away")
      elseif current then
        -- Dropped back near its creature: tuck it back into place.
        Equip.tuck(current)
      end
    elseif isCreature(obj) or isLand(obj) then
      Equip.tuck(obj)
    end
  end, 0.9)
end


---------------------------------------------------------------------------
-- Protection
---------------------------------------------------------------------------

local COLOR_WORD = { W = "white", U = "blue", B = "black", R = "red", G = "green" }

-- "white and from blue" -> { "white", "blue" }
local function splitProtection(seg)
  local out = {}
  seg = seg:gsub("%..*$", ""):gsub(" from ", " "):gsub(" and ", ","):gsub(";.*$", "")
  for part in seg:gmatch("[^,]+") do
    local w = part:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^from ", ""):gsub("^and ", "")
    if w ~= "" then
      table.insert(out, w)
    end
  end
  return out
end

-- What this card is protected from: its own "Protection from ..." keyword
-- lines plus whatever its Equipment / Auras give it. List of words
-- ("white", "red", "multicolored", "creatures", "everything").
function Equip.protectionOf(card)
  local out, seen = {}, {}
  local function add(list)
    for _, w in ipairs(list) do
      if not seen[w] then
        seen[w] = true
        table.insert(out, w)
      end
    end
  end
  if card == nil or card.isDestroyed() then
    return out
  end
  for raw in (tostring(cardData(card).oracle or ""):lower() .. "\n"):gmatch("([^\n]*)\n") do
    local at = raw:find("protection from ", 1, true)
    -- Keyword lines only: not "{T}: target creature gains protection...".
    if at and not raw:find("[:{]") and not raw:find("gain", 1, true) and not raw:find("target", 1, true)
        and not raw:find("until", 1, true) and not raw:find("equipped", 1, true) and not raw:find("enchanted", 1, true)
        and not raw:find("creatures you control", 1, true) and not raw:find("creature you control", 1, true) then
      add(splitProtection(raw:sub(at + #"protection from ")))
    end
  end
  for _, a in ipairs(Equip.attachments(card)) do
    local m = modsOf(a)
    if m.protection then
      add(splitProtection(m.protection))
    end
  end
  return out
end

-- Is `card` protected from this source (a card guid)? Returns the quality
-- that matches ("black") or nil.
function Equip.protectedFrom(card, srcGuid)
  local list = Equip.protectionOf(card)
  if #list == 0 or srcGuid == nil then
    return nil
  end
  local src = getObjectFromGUID(srcGuid)
  if src == nil or src.isDestroyed() then
    return nil
  end
  local d = cardData(src)
  local colors = {}
  for _, c in ipairs(type(d.colors) == "table" and d.colors or {}) do
    if COLOR_WORD[c] then
      table.insert(colors, COLOR_WORD[c])
    end
  end
  local tl = typeLine(src):lower()
  for _, q in ipairs(list) do
    for _, c in ipairs(colors) do
      if q == c then
        return q
      end
    end
    if q == "everything" or q == "all" or q == "all colors" or q == "each color" then
      if #colors > 0 or q == "everything" then
        return q
      end
    elseif q == "multicolored" and #colors > 1 then
      return q
    elseif q == "monocolored" and #colors == 1 then
      return q
    elseif (q == "creatures" and tl:find("creature", 1, true)) or (q == "artifacts" and tl:find("artifact", 1, true))
        or (q == "enchantments" and tl:find("enchantment", 1, true)) or (q == "planeswalkers" and tl:find("planeswalker", 1, true)) then
      return q
    end
  end
  return nil
end

-- A creature may not be blocked by creatures of a colour it has protection from.
function Equip.blockedByProtection(attacker, blocker)
  return Equip.protectedFrom(attacker, blocker.getGUID())
end

---------------------------------------------------------------------------
-- Equip: right-click > Equip... lists the creatures it can go on
---------------------------------------------------------------------------

local function equipCost(obj)
  local o = tostring(cardData(obj).oracle or "")
  return o:match("[Ee]quip (%b{}[%b{}]*)") or o:match("[Ee]quip ([^\n%.]+)")
end

function Equip.startEquip(att, byColor)
  local _, seat = onField(att)
  seat = seat or byColor
  local names = {}
  local isAura = typeLine(att):find("Aura", 1, true) ~= nil
  local function eligible(obj, owner)
    if obj == att or not fits(att, obj) then
      return false
    end
    -- Equipment goes on a creature its controller controls; an Aura on any creature.
    if not isAura and owner ~= seat then
      return false
    end
    if Equip.protectedFrom(obj, att.getGUID()) then
      return false
    end
    return true
  end
  for _, obj in ipairs(getObjectsWithTag("MTGCard")) do
    if obj.type == "Card" and not obj.isDestroyed() and not Faces.unknown(obj) then
      local ok, owner = onField(obj)
      if ok and eligible(obj, owner) then
        table.insert(names, obj.getName())
      end
    end
  end
  if #names == 0 then
    broadcastToColor("There's nothing " .. att.getName() .. " can go on.", byColor or seat, INFO)
    return
  end
  local cost = equipCost(att)
  local text = (cost and ("Equip " .. cost .. ": pay it, then ") or "") .. "click TARGET on the " .. (Equip.landAura(att) and "land" or "creature") .. ".\nLegal: "
    .. table.concat(names, ", ")
  Effects.askChoice(seat, "Equip " .. att.getName(), text, { { label = "CANCEL", value = false } }, function(obj)
    if obj then
      Equip.attach(att, obj, seat)
    end
  end, { filter = eligible, label = "EQUIP", protect = false })
end

function Equip.addMenu(obj)
  if not Equip.isAttachment(obj) or not onField(obj) then
    return
  end
  local isAura = typeLine(obj):find("Aura", 1, true) ~= nil
  obj.addContextMenuItem(isAura and (Equip.landAura(obj) and "Attach to land..." or "Attach to creature...") or "Equip...", function(playerColor)
    Equip.startEquip(obj, playerColor)
  end)
  if Equip.hostOf(obj) then
    obj.addContextMenuItem("Unattach", function(playerColor)
      Equip.detach(obj)
    end)
  end
end

-- An Aura spell that resolves (stack -> battlefield) asks right away what it enchants (Freed from the Real,
-- Wild Growth...). Equipment just lands; it's equipped later.
Events.on("cardMoved", function(d)
  local card = d.card
  if card == nil or card.isDestroyed() or d.from == nil or d.to == nil then
    return
  end
  if d.from.region ~= "stack" or not ON_FIELD[d.to.region] then
    return
  end
  if not typeLine(card):find("Aura", 1, true) or not Equip.isAttachment(card) or attached()[card.getGUID()] then
    return
  end
  local seat = d.to.seat
  Wait.time(function()
    if not card.isDestroyed() and onField(card) and not attached()[card.getGUID()] then
      Equip.startEquip(card, seat)
    end
  end, 1.0)
end)

-- Things leaving the battlefield separate from what they were attached to.
Events.on("cardMoved", function(d)
  local card = d.card
  if card == nil or not d.from or not ON_FIELD[d.from.region] then
    return
  end
  if d.to and ON_FIELD[d.to.region] then
    return
  end
  local g = card.getGUID()
  local map = attached()
  if map[g] then
    map[g] = nil
  end
  for aGuid, hGuid in pairs(map) do
    if hGuid == g then
      map[aGuid] = nil
      local a = getObjectFromGUID(aGuid)
      if a and not a.isDestroyed() then
        printToAll("MTG > " .. a.getName() .. " falls off (" .. tostring(d.name or "its creature") .. " left the battlefield).", INFO)
        refresh(a)
      end
    end
  end
end)

-- The label line a card shows ("ON Goblin", "EQ Sword of...").
function Equip.badge(obj)
  local host = Equip.hostOf(obj)
  if host then
    return "ON " .. tostring(host.getName()):sub(1, 16)
  end
  local list = Equip.attachments(obj)
  if #list > 0 then
    local names = {}
    for _, a in ipairs(list) do
      table.insert(names, tostring(a.getName()):sub(1, 18))
    end
    return "EQ " .. table.concat(names, ", ")
  end
  return nil
end
