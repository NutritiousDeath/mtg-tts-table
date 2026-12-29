--[[
  trackers.lua
  Life, poison and commander damage for every seat, plus loss checks, shown
  on a clickable tracker tile in front of each player's playmat.

  The tile (facing its player, readable by everyone around the table):
                                          (crown)   <- opponent 1
      (drop)  [-]   ( heart: 40 )   [+]   (crown)   <- opponent 2
                                          (crown)   <- opponent 3
      Crown order per seat (CROWN_ORDER): Blue: White, Red, Green;
      White: Blue, Green, Red; Red: Blue, Green, White; Green: Blue, White, Red.
      (a partner commander adds a second crown on its opponent's row)
      - Life number: click +1, right-click -1. -/+: click 1, right-click 5.
      - Green drop: poison, click +1, right-click -1.
      - Crowns: commander damage from each opposing commander, tinted in that
        seat's color, count on the crown: click +1, right-click -1.
      The tile is one image per seat (tools/make_tracker_art.py), numbers are
      outlined invisible buttons over it.
  When a loss is flagged the tile shows Confirm / Dismiss; when a player is
  out it shows an Undo button.

  Data (GameState players):
    life, poison
    commanderDamage["<seat>|<slot>"] = damage taken from that seat's commander
      (slot 1 = their commander, 2 = a partner)
    commanderNames = names of the seat's own commander(s), set on import
    eliminated, lossFlag (reason waiting to be confirmed),
    lossDismissed (reason the players dismissed, so it isn't re-flagged)

  Rules applied:
    - Commander damage also reduces life (it's combat damage).
    - Loss checks: 0 or less life, 10+ poison, or 21+ damage from a single
      commander. The table flags it; players confirm or dismiss. It never
      eliminates anyone on its own.
  Every change is logged to chat with who made it.
--]]

Trackers = {}

local POISON_LETHAL = 10
local COMMANDER_LETHAL = 21   -- Commander; Pauper Commander uses 16 (GameState.format())
local function cmdLethal()
  local f = GameState.format and GameState.format()
  return (f and f.commanderDamageLethal) or COMMANDER_LETHAL
end
-- Two-Headed Giant (CR 810): a team shares one life total and one poison count; 15 poison kills the team.
-- Commander version used here: 60 team life, 15 team poison, 21 damage from one commander to one player.
local POISON_LETHAL_2HG = 15
Trackers.TEAM_LIFE_2HG = 60

local function poisonLethal()
  return (TableSetup.isTeamGame and TableSetup.isTeamGame()) and POISON_LETHAL_2HG or POISON_LETHAL
end

-- The seats that share this seat's life / poison (its team in 2HG, else just itself).
local function sharing(color)
  if TableSetup.teamSeats then
    return TableSetup.teamSeats(color)
  end
  return { color }
end

local function teamLabel(color)
  local seats = sharing(color)
  if #seats > 1 then
    return "team " .. table.concat(seats, " + ")
  end
  return color
end

-- Button tints per seat (also used for commander damage counters).
local SEAT_TINT = {
  White = { 0.78, 0.80, 0.86 },
  Red = { 0.86, 0.33, 0.33 },
  Green = { 0.32, 0.76, 0.42 },
  Blue = { 0.32, 0.58, 0.95 },
}
local PANEL = { 0.09, 0.11, 0.15 }
local INK = { 0.92, 0.95, 1 }
local WARN = { 1, 0.42, 0.42 }

---------------------------------------------------------------------------
-- Data helpers
---------------------------------------------------------------------------

local function player(color)
  local p = GameState.player(color)
  if p then
    p.commanderDamage = p.commanderDamage or {}
    p.commanderNames = p.commanderNames or {}
  end
  return p
end

-- Top-to-bottom order of the commander damage crowns on each seat's tracker
-- (each crown is the color of the opponent whose commander it tracks).
local CROWN_ORDER = {
  Blue = { "White", "Red", "Green" },
  White = { "Blue", "Green", "Red" },
  Red = { "Blue", "Green", "White" },
  Green = { "Blue", "White", "Red" },
}
-- Two-Headed Giant: only the other team's commanders (tools/make_tracker_art.py CROWN_ORDER_2HG).
local CROWN_ORDER_2HG = {
  White = { "Green", "Blue" },
  Red = { "Green", "Blue" },
  Green = { "White", "Red" },
  Blue = { "White", "Red" },
}

-- Opponents of a seat in crown order (seats not in the layout are skipped; in 2HG, teammates too).
local function opponentsInOrder(color)
  local list = {}
  local order = (TableSetup.layout() == "twohg") and CROWN_ORDER_2HG or CROWN_ORDER
  for _, other in ipairs(order[color] or TableSetup.activeSeats()) do
    if other ~= color and TableSetup.isActive(other) then
      table.insert(list, other)
    end
  end
  return list
end

-- Commander damage is keyed by the opponent's seat and commander slot:
-- "<seat>|1" for their commander, "<seat>|2" for a partner. That way every
-- opponent always has a crown, even before they've imported a deck.

-- Display name for a damage key: the commander's name once known.
local function commanderLabel(key)
  local seat, slot = key:match("^(%a+)|(%d+)$")
  if seat == nil then
    return key
  end
  local op = player(seat)
  -- Secret until the game starts (commanders are chosen face down).
  if not (GameState.data and GameState.data.started) then
    return seat .. "'s commander"
  end
  local name = op and op.commanderNames[tonumber(slot)]
  return name or (seat .. "'s commander")
end

-- Every opposing commander a seat can take damage from, in crown order:
-- list of { key, seat, name }. One per opponent, two if they have partners.
local function opposingCommanders(color)
  local list = {}
  for _, other in ipairs(opponentsInOrder(color)) do
    local op = player(other)
    local count = math.max(1, #(op and op.commanderNames or {}))
    for slot = 1, count do
      local key = other .. "|" .. slot
      table.insert(list, { key = key, seat = other, name = commanderLabel(key) })
    end
  end
  return list
end

---------------------------------------------------------------------------
-- Loss checks
---------------------------------------------------------------------------

local function lossReason(p)
  if p.life <= 0 then
    return "0 life"
  end
  if p.poison >= poisonLethal() then
    return poisonLethal() .. " poison"
  end
  for key, dmg in pairs(p.commanderDamage) do
    if dmg >= cmdLethal() then
      return cmdLethal() .. " commander damage from " .. commanderLabel(key)
    end
  end
  return nil
end

local function checkLoss(color)
  local p = player(color)
  if p == nil or p.eliminated then
    return
  end
  local reason = lossReason(p) or p.lossForced
  if reason == nil then
    p.lossFlag, p.lossDismissed = nil, nil
  elseif reason ~= p.lossFlag and reason ~= p.lossDismissed then
    p.lossFlag = reason
    broadcastToAll(color .. " has " .. reason .. "! Confirm or dismiss on their tracker.", WARN)
  end
end

---------------------------------------------------------------------------
-- Changing values (every change goes through here)
---------------------------------------------------------------------------

local function log(byColor, msg)
  printToAll("MTG > " .. msg .. (byColor and (" (by " .. byColor .. ")") or ""), { 0.75, 0.8, 0.9 })
end

-- Life gained / lost this turn per seat ("if you gained 5 or more life this turn").
function Trackers.lifeThisTurn(color)
  local gd = GameState.data
  local turnNo = gd.turn and gd.turn.taken
  local ll = gd.lifeLog
  if ll == nil or ll.turn ~= turnNo then
    ll = { turn = turnNo, by = {} }
    gd.lifeLog = ll
  end
  local rec = ll.by[color]
  if rec == nil then
    rec = { gained = 0, lost = 0 }
    ll.by[color] = rec
  end
  return rec
end

function Trackers.changeLife(color, delta, byColor)
  local p = player(color)
  if p == nil or delta == 0 then
    return
  end
  -- "Players can't gain life" (Forge static): an effect's life gain doesn't happen. A player's own
  -- +life click still goes through (they may be fixing a mistake), with a reminder.
  if delta > 0 and Statics and Statics.cantGainLife then
    local okL, src = pcall(Statics.cantGainLife, color)
    if okL and src then
      local manual = byColor ~= nil and TableSetup and TableSetup.seat and TableSetup.seat(byColor) ~= nil
      if not manual then
        printToAll("MTG > " .. color .. " can't gain life (" .. src .. "): no life gained" .. (byColor and (" from " .. tostring(byColor)) or "") .. ".",
          { 1, 0.55, 0.3 })
        return
      end
      broadcastToColor("Note: " .. color .. " can't gain life right now (" .. src .. ").", byColor, { 1, 0.6, 0.2 })
    end
  end
  local before = p.life
  -- 2HG: the team's shared life (kept the same on both teammates).
  for _, c in ipairs(sharing(color)) do
    local q = player(c)
    if q then
      q.life = before + delta
    end
  end
  do
    local rec = Trackers.lifeThisTurn(color)
    if delta > 0 then
      rec.gained = rec.gained + delta
    else
      rec.lost = rec.lost - delta
    end
  end
  log(byColor, teamLabel(color) .. " life " .. before .. " -> " .. p.life .. (#sharing(color) > 1 and (" (" .. color .. ")") or ""))
  for _, c in ipairs(sharing(color)) do
    checkLoss(c)
    Trackers.render(c)
  end
  if Triggers and Triggers.onLife then
    Triggers.onLife(color, delta)
  end
  -- Aettir and Priwen: the equipped creature's base P/T is its controller's life total.
  if Equip and Equip.lifeHosts then
    pcall(function()
      for _, host in ipairs(Equip.lifeHosts(color)) do
        Counters.render(host)
      end
    end)
  end
end

function Trackers.changePoison(color, delta, byColor)
  local p = player(color)
  if p == nil then
    return
  end
  local before = p.poison
  local after = math.max(0, p.poison + delta)
  if after == before then
    return
  end
  for _, c in ipairs(sharing(color)) do
    local q = player(c)
    if q then
      q.poison = after
    end
  end
  log(byColor, teamLabel(color) .. " poison " .. before .. " -> " .. after)
  for _, c in ipairs(sharing(color)) do
    checkLoss(c)
    Trackers.render(c)
  end
end

-- Commander damage also reduces (or, when undone, restores) life.
function Trackers.changeCommanderDamage(color, key, delta, byColor)
  local p = player(color)
  if p == nil then
    return
  end
  local before = p.commanderDamage[key] or 0
  local after = math.max(0, before + delta)
  local applied = after - before
  if applied == 0 then
    return
  end
  p.commanderDamage[key] = after
  local lifeBefore = p.life
  for _, c in ipairs(sharing(color)) do
    local q = player(c)
    if q then
      q.life = lifeBefore - applied
    end
  end
  log(byColor, color .. " commander damage from " .. commanderLabel(key) .. " "
    .. before .. " -> " .. after .. ", " .. teamLabel(color) .. " life " .. lifeBefore .. " -> " .. p.life)
  for _, c in ipairs(sharing(color)) do
    checkLoss(c)
    Trackers.render(c)
  end
end

-- A card says this player loses the game ("each player with exactly 13
-- life"): flagged for the players to confirm or dismiss on the tracker.
function Trackers.flagLoss(color, reason)
  local p = player(color)
  if p == nil or p.eliminated then
    return
  end
  p.lossForced = reason
  p.lossFlag = reason
  p.lossDismissed = nil
  broadcastToAll(color .. " has " .. reason .. "! Confirm or dismiss on their tracker.", WARN)
  Trackers.render(color)
end

-- The Golden Throne ("Arcane Life-support — If you would lose the game, instead exile The Golden Throne and
-- your life total becomes 1."): this seat's Throne on the battlefield, if any.
local function lifeSupport(color)
  for _, o in ipairs(getObjectsWithTag("MTGCard")) do
    if o.type == "Card" and not o.isDestroyed() then
      local okl, loc = pcall(function() return Zones.regionAt(o.getPosition()) end)
      if okl and loc and loc.seat == color and (loc.region == "battlefield" or loc.region == "lands") then
        local d = CardData.get(o)
        if tostring(d and d.oracle or ""):lower():find("if you would lose the game, instead exile", 1, true) then
          return o
        end
      end
    end
  end
  return nil
end

function Trackers.confirmLoss(color, byColor)
  local p = player(color)
  if p == nil or p.lossFlag == nil then
    return
  end
  -- Conceding can't be stopped (CR 104.3a), not even by The Golden Throne.
  local throne = not p.conceded and lifeSupport(color) or nil
  if throne then
    local nm = throne.getName()
    if Combat and Combat.removeCard then
      Combat.removeCard(throne, "exile")
    end
    p.life = 1
    p.lossFlag, p.lossForced, p.lossDismissed = nil, nil, nil
    broadcastToAll(color .. " would lose the game (" .. tostring(byColor and "confirmed by " .. byColor or "loss") .. "), but "
      .. nm .. " is exiled instead and their life total becomes 1!", { 1, 0.85, 0.3 })
    Trackers.render(color)
    return
  end
  p.eliminated = true
  broadcastToAll(color .. " is out of the game (" .. p.lossFlag .. ").", WARN)
  -- 2HG: a team loses together (CR 810.8a).
  for _, c in ipairs(sharing(color)) do
    local q = player(c)
    if c ~= color and q and not q.eliminated then
      q.eliminated = true
      q.lossFlag, q.lossForced = nil, nil
      broadcastToAll(c .. " is out too: their team lost.", WARN)
      Trackers.render(c)
    end
  end
  if p.contract then
    broadcastToAll(color .. " had a contract counter: " .. tostring(p.contract) .. " creates a token that's a copy of each artifact and creature " .. color .. " controlled (by hand).", { 1, 0.75, 0.3 })
  end
  p.lossFlag = nil
  p.lossForced = nil
  Trackers.render(color)
  -- They leave the game (CR 800.4a): their cards go, their seat goes dark (leave.lua).
  if Leave and Leave.run then
    local okl, errl = pcall(Leave.run, color)
    if not okl then
      Events.noteError("taking " .. color .. " out of the game", errl)
    end
    for _, c in ipairs(sharing(color)) do
      if c ~= color then
        pcall(Leave.run, c)
      end
    end
  end
  -- Last player standing: the game is over; save the log.
  local left = {}
  for _, c in ipairs(TableSetup.activeSeats()) do
    local q = player(c)
    if q and not q.eliminated then
      table.insert(left, c)
    end
  end
  if #left <= 1 and not GameState.data.gameOverFired then
    GameState.data.gameOverFired = true
    Events.emit("gameOver", { winner = left[1] })
  end
  if #left <= 1 and GameLog then
    GameLog.add("GAME", "========== GAME OVER ========== winner: " .. tostring(left[1]))
    GameLog.snapshot("game over")
    GameLog.write()
  end
end

function Trackers.dismissLoss(color, byColor)
  local p = player(color)
  if p == nil or p.lossFlag == nil then
    return
  end
  log(byColor, color .. "'s loss check dismissed (" .. p.lossFlag .. ")")
  p.lossDismissed = p.lossFlag
  p.lossFlag = nil
  p.lossForced = nil
  Trackers.render(color)
end

-- Bring an eliminated player back (misclick safety).
function Trackers.revive(color, byColor)
  local p = player(color)
  if p == nil or not p.eliminated then
    return
  end
  p.eliminated = false
  p.conceded = nil
  log(byColor, color .. " is back in the game")
  broadcastToAll(color .. " is back in the game. Their cards are in the bag at their seat: lay them out again.", { 0.55, 0.9, 0.6 })
  Trackers.render(color)
  for _, c in ipairs(sharing(color)) do
    local q = player(c)
    if c ~= color and q and q.eliminated then
      q.eliminated = false
      log(byColor, c .. " (teammate) is back in the game")
      Trackers.render(c)
    end
  end
end

---------------------------------------------------------------------------
-- Tracker tiles
-- Each seat's tile is a custom token whose image is the whole tracker (plate,
-- heart, poison drop, -/+ rings and that seat's crowns, in its crown order),
-- built by tools/make_tracker_art.py. Numbers are invisible buttons on top,
-- outlined by drawing the number 8 times in black, nudged in each direction,
-- under the white one. (Drawing the icons as decals instead hid button text.)
---------------------------------------------------------------------------

local ICON_BASE = "https://raw.githubusercontent.com/NutritiousDeath/mtg-tts-table/main/assets/icons/"
-- Bump when the tracker images change, so TTS downloads them again instead
-- of showing its cached copy.
local ICON_VERSION = "?v=4"

-- Tile size on the table (same as the "tracker" playmat area) and the image
-- layout, in table units: x to the player's right, z toward the player.
-- Must match tools/make_tracker_art.py.
local TILE_W = 14
local HEART = { x = 0, z = 0 }
local POISON_NUMBER_DZ = 0.18     -- the drop's dark center sits a little below its middle
local POISON_SLOT = { x = -5.0, z = 0 }
local PLUS_MINUS_X = 3.1
local CROWN_X = { 4.7, 6.15 }     -- column 2 = a partner commander (no art; drawn as a chip)
local CROWN_ROWS = { [1] = { 0 }, [2] = { -0.75, 0.75 }, [3] = { -1.45, 0, 1.45 } }

local BUTTON_Y = 0.12             -- just above the token's surface (local units)
local OUTLINE_PER_FONT = 0.00008  -- outline offset (table units) per point of font size
local BLACK = { 0, 0, 0 }
local HOVER = { 1, 1, 1, 0.06 }
local INVISIBLE = { 0, 0, 0, 0 }
local SOLID_TEXT_ALPHA = 100

local function tiles()
  GameState.data.table = GameState.data.table or {}
  GameState.data.table.trackerTiles = GameState.data.table.trackerTiles or {}
  return GameState.data.table.trackerTiles
end

local function tileFor(color)
  local guid = tiles()[color]
  return guid and getObjectFromGUID(guid) or nil
end

local function imageFor(color)
  return ICON_BASE .. "tracker_bg_" .. TableSetup.layout() .. "_" .. color .. ".png" .. ICON_VERSION
end

-- An image tile has loaded: size it to its area (width w), lay it on the
-- table there, then draw its buttons.
local function tileReady(obj, color, regionName, width, draw)
  local b = obj.getBoundsNormalized()
  local w = b and b.size and b.size.x or 0
  if w < 0.05 then
    -- Image not measured yet; try again shortly.
    Wait.time(function() if not obj.isDestroyed() then tileReady(obj, color, regionName, width, draw) end end, 0.5)
    return
  end
  local k = width / (w / obj.getScale().x)
  obj.setScale({ k, 1, k })
  local r = TableSetup.region(color, regionName)
  local thick = obj.getBoundsNormalized().size.y
  obj.setPosition({ r.center.x, TableSetup.SURFACE_TOP + thick / 2 + 0.01, r.center.z })
  -- Facing its seat: a tile kept from another layout (!layout) was turned for its old seat.
  local s = TableSetup.seat(color)
  if s then
    obj.setRotation({ 0, s.yaw, 0 })
  end
  obj.setLock(true)
  draw()
  -- Draw again once the tile has settled, in case the first pass came too early.
  Wait.time(draw, 1)
end

-- Spawn an image tile (custom token) for a seat's area.
local function spawnTile(color, regionName, name, url, width, register, draw, tag)
  local r = TableSetup.region(color, regionName)
  local s = TableSetup.seat(color)
  local obj = spawnObject({
    type = "Custom_Token",
    position = { r.center.x, TableSetup.SURFACE_TOP + 0.5, r.center.z },
    -- Same facing as cards at this seat: upright for its player.
    rotation = { 0, s.yaw, 0 },
    scale = { 1, 1, 1 },
    sound = false,
    callback_function = function(o)
      o.setName(name)
      o.addTag(tag or "Tracker")
      o.setLock(true)
      o.interactable = true
      register(o.getGUID())
      Wait.condition(function() tileReady(o, color, regionName, width, draw) end,
        function() return o.isDestroyed() or not o.loading_custom end, 10,
        function() tileReady(o, color, regionName, width, draw) end)
    end,
  })
  obj.setCustomObject({ image = url, thickness = 0.1, merge_distance = 5, stackable = false })
end

-- Commander tax tiles: one above each command zone ("<Color>|1", "<Color>|2").
local TAX_W = 4.2
local TAX_NUMBER_DZ = 0.25   -- the number window sits a little below the title

local function taxTiles()
  GameState.data.table = GameState.data.table or {}
  GameState.data.table.taxTiles = GameState.data.table.taxTiles or {}
  return GameState.data.table.taxTiles
end

-- Make the table's image tiles match what's wanted, keeping tiles that are
-- already there. Spawning a custom token makes TTS rebuild it from its image,
-- which was most of the load time when every tile was respawned on every
-- load; a tile that still exists with the same image is just put back in
-- place and redrawn. A changed image (art version bump) or a seat that's no
-- longer playing (!layout) still gets its tile replaced / removed.
--   tag    the tag these tiles carry (strays with it are removed)
--   groups list of { registry = { key = guid }, wanted = { list of
--          { key, color, region, name, url, width, draw } } }; a group with
--          wanted = nil is left as is (its tiles are only protected from the
--          stray sweep)
function Trackers.syncTiles(tag, groups)
  local keep = {}
  for _, g in ipairs(groups) do
    local want = {}
    for _, w in ipairs(g.wanted or {}) do
      want[w.key] = w
    end
    for key, guid in pairs(g.registry) do
      local obj = guid ~= "spawning" and getObjectFromGUID(guid) or nil
      local co = obj and obj.getCustomObject()
      local w = want[key]
      if obj and (g.wanted == nil or (w and co and co.image == w.url)) then
        keep[guid] = true
      else
        if obj then
          obj.destruct()
        end
        g.registry[key] = nil
      end
    end
  end
  for _, obj in ipairs(getObjectsWithTag(tag)) do
    if not keep[obj.getGUID()] then
      obj.destruct()
    end
  end
  for _, g in ipairs(groups) do
    for _, w in ipairs(g.wanted or {}) do
      local guid = g.registry[w.key]
      local obj = guid and getObjectFromGUID(guid)
      if obj then
        tileReady(obj, w.color, w.region, w.width, w.draw)
      else
        local registry = g.registry
        spawnTile(w.color, w.region, w.name, w.url, w.width,
          function(newGuid) registry[w.key] = newGuid end, w.draw, tag)
      end
    end
  end
end

-- Every active seat's tracker tile and two commander tax tiles.
function Trackers.ensureTableDisplay()
  local t = GameState.data.table or {}
  for _, guid in pairs(t.lifeLabels or {}) do
    local old = getObjectFromGUID(guid)
    if old then
      old.destruct()
    end
  end
  t.lifeLabels = nil

  -- Partner chips stay, except ones for a seat that's no longer playing.
  local chipReg = GameState.data.table.partnerChips or {}
  GameState.data.table.partnerChips = chipReg
  for id, guid in pairs(chipReg) do
    local owner, opp = tostring(id):match("^(%a+)|(%a+)|")
    if not (owner and opp and TableSetup.isActive(owner) and TableSetup.isActive(opp)) then
      local obj = guid ~= "spawning" and getObjectFromGUID(guid) or nil
      if obj then
        obj.destruct()
      end
      chipReg[id] = nil
    end
  end
  local trackers, taxes = {}, {}
  for _, color in ipairs(TableSetup.activeSeats()) do
    table.insert(trackers, { key = color, color = color, region = "tracker", name = color .. " tracker",
      url = imageFor(color), width = TILE_W, draw = function() Trackers.render(color) end })
    for slot = 1, 2 do
      table.insert(taxes, { key = color .. "|" .. slot, color = color, region = "tax" .. slot,
        name = color .. " commander tax " .. slot, url = ICON_BASE .. "tax_" .. color .. ".png" .. ICON_VERSION,
        width = TAX_W, draw = function() Trackers.renderTax(color, slot) end })
    end
  end
  Trackers.syncTiles("Tracker", {
    { registry = tiles(), wanted = trackers },
    { registry = taxTiles(), wanted = taxes },
    -- Partner chips are kept; Trackers.render adds / removes them as needed.
    { registry = GameState.data.table.partnerChips },
  })
end

-- Register a click handler under a global name (buttons call functions by name).
local function handler(name, fn)
  _G[name] = function(obj, playerColor, altClick)
    fn(playerColor, altClick)
  end
  return name
end
function trk_noop() end

-- Drawing a tile. Taking every button off and putting them all back (a life total is over 40 buttons, a turn strip
-- about 20, four of each) went to every player each time anything changed, which is what made big games lag.
-- Now the buttons are only collected; a frame later just the ones that changed are sent.
local drawing = {}    -- [guid] = { tile, specs } waiting to be sent
local drawn = {}      -- [guid] = { signature per button }
local function specSig(b)
  local function v(t)
    if type(t) ~= "table" then
      return tostring(t)
    end
    return tostring(t[1] or t.x or t.r) .. "," .. tostring(t[2] or t.y or t.g) .. "," .. tostring(t[3] or t.z or t.b) .. "," .. tostring(t[4] or t.a)
  end
  return table.concat({ tostring(b.click_function), tostring(b.label), tostring(b.tooltip), v(b.position), v(b.scale), tostring(b.width),
    tostring(b.height), tostring(b.font_size), v(b.font_color), v(b.color), v(b.hover_color), v(b.press_color) }, "|")
end

local function sendTile(guid)
  local d = drawing[guid]
  drawing[guid] = nil
  if d == nil or d.tile.isDestroyed() then
    return
  end
  local sigs = {}
  for i, b in ipairs(d.specs) do
    sigs[i] = specSig(b)
  end
  local have = d.tile.getButtons()
  local old = drawn[guid]
  if old and #old == #sigs and have and #have == #sigs then
    for i, b in ipairs(d.specs) do
      if old[i] ~= sigs[i] then
        b.index = i - 1
        d.tile.editButton(b)
      end
    end
  else
    d.tile.clearButtons()
    for _, b in ipairs(d.specs) do
      d.tile.createButton(b)
    end
  end
  drawn[guid] = sigs
end

function Trackers.canvas(tile)
  local guid = tile.getGUID()
  local waiting = drawing[guid] ~= nil
  local specs = {}
  drawing[guid] = { tile = tile, specs = specs }
  if not waiting then
    Wait.frames(function()
      local ok, err = pcall(sendTile, guid)
      if not ok then
        drawn[guid] = nil
        Events.noteError("drawing a tile", err)
      end
    end, 1)
  end
  return setmetatable({ createButton = function(b) table.insert(specs, b) return true end },
    { __index = function(_, k) return tile[k] end })
end

-- A button at a spot in table units on the tile (x right, z toward player).
-- Positions and sizes are corrected for the tile's scale, so sizes mean the
-- same as on an unscaled object.
local function button(tile, params, x, z)
  local k = tile.getScale().x
  params.function_owner = Global
  params.position = { x / k, BUTTON_Y + (params._lift or 0), z / k }
  params._lift = nil
  params.rotation = { 0, 0, 0 }
  params.scale = { 1 / k, 1, 1 / k }
  params.font_color = params.font_color or INK
  params.color = params.color or PANEL
  -- TTS fades a button's text along with a fully see-through background.
  -- A text alpha far above 1 keeps the text solid (found by testing; the
  -- other scripted MTG table uses the same trick).
  if (params.color[4] or 1) == 0 then
    local f = params.font_color
    params.font_color = { f[1], f[2], f[3], SOLID_TEXT_ALPHA }
  end
  tile.createButton(params)
end

-- A number with a black outline: 8 black copies around it, then the real
-- (clickable) button on top. Only the top one has a click area.
local function outlined(tile, label, x, z, fontSize, fontColor, click, tip, w, h)
  local d = fontSize * OUTLINE_PER_FONT
  for _, o in ipairs({ { -1, -1 }, { 0, -1 }, { 1, -1 }, { -1, 0 }, { 1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 } }) do
    button(tile, { label = label, click_function = "trk_noop", width = 0, height = 0,
      font_size = fontSize, font_color = BLACK, color = INVISIBLE }, x + o[1] * d, z + o[2] * d)
  end
  -- The real number sits a little above its outline copies. Since TTS 2.0 buttons at the same height don't
  -- always draw in the order they were made, and the black copies could cover it (life showed black).
  button(tile, { label = label, click_function = click, tooltip = tip, width = w, height = h,
    font_size = fontSize, font_color = fontColor, color = INVISIBLE, hover_color = HOVER, _lift = 0.03 }, x, z)
end

-- Redraw one seat's tile from its current values.
function Trackers.render(color)
  local tile = tileFor(color)
  local p = player(color)
  if tile == nil or p == nil then
    return
  end
  tile = Trackers.canvas(tile)
  local tint = SEAT_TINT[color] or INK
  local key = "trk_" .. color .. "_"

  if p.eliminated then
    outlined(tile, "OUT", HEART.x, HEART.z, 650, WARN, "trk_noop", "Out of the game", 0, 0)
    button(tile, { label = "Undo: back in game", tooltip = "Misclicked? Bring this player back.",
      click_function = handler(key .. "revive", function(pc) Trackers.revive(color, pc) end),
      width = 1600, height = 300, font_size = 180 }, 0, 1.9)
    return
  end

  -- Life in the heart, with -/+ in the rings beside it.
  outlined(tile, tostring(p.life), HEART.x, HEART.z, 650, p.lossFlag and WARN or INK,
    handler(key .. "life", function(pc, alt) Trackers.changeLife(color, alt and -1 or 1, pc) end),
    "Life: click +1, right-click -1", 1400, 1000)
  outlined(tile, "-", -PLUS_MINUS_X, 0, 420, tint,
    handler(key .. "minus", function(pc, alt) Trackers.changeLife(color, alt and -5 or -1, pc) end),
    "Life -1 (right-click: -5)", 440, 440)
  outlined(tile, "+", PLUS_MINUS_X, 0, 420, tint,
    handler(key .. "plus", function(pc, alt) Trackers.changeLife(color, alt and 5 or 1, pc) end),
    "Life +1 (right-click: +5)", 440, 440)

  if p.lossFlag then
    -- Loss waiting for a decision: Confirm / Dismiss along the bottom edge.
    button(tile, { label = "Confirm loss", tooltip = p.lossFlag,
      click_function = handler(key .. "confirm", function(pc) Trackers.confirmLoss(color, pc) end),
      width = 1100, height = 280, font_size = 170, font_color = WARN }, -4.2, 1.9)
    button(tile, { label = "Dismiss", tooltip = "Not a loss (e.g. a replacement effect applies)",
      click_function = handler(key .. "dismiss", function(pc) Trackers.dismissLoss(color, pc) end),
      width = 900, height = 280, font_size = 170 }, 4.2, 1.9)
    return
  end

  -- The monarch / the initiative (effects.lua), along the bottom edge.
  if GameState.data.monarch == color then
    button(tile, { label = "MONARCH", click_function = "trk_noop", tooltip = "The monarch: draws a card at the beginning of their end step."
      .. " Combat damage to them makes the attacker's controller the monarch.", width = 0, height = 0, font_size = 170,
      font_color = { 1, 0.82, 0.3 }, color = { 0, 0, 0, 0 } }, -2.6, 1.95)
  end
  if GameState.data.initiative == color then
    button(tile, { label = "INITIATIVE", click_function = "trk_noop", tooltip = "The initiative: ventures into Undercity at the beginning of their upkeep."
      .. " Combat damage to them passes it on.", width = 0, height = 0, font_size = 170,
      font_color = { 0.4, 0.9, 1 }, color = { 0, 0, 0, 0 } }, 2.6, 1.95)
  end

  -- Dungeons (effects.lua): where they are, and how many they've completed, between the two badges.
  if Effects and Effects.dungeonOf then
    local dn, room = Effects.dungeonOf(color)
    local done = (Effects.completedDungeons(color))
    if dn or done > 0 then
      local short = dn and ((Effects.DUNGEONS and Effects.DUNGEONS[dn] and Effects.DUNGEONS[dn].short) or dn) or nil
      local label = (short and (string.upper(short) .. ": " .. string.upper(room)) or "") .. (done > 0 and ((short and "  " or "") .. "DONE " .. done) or "")
      button(tile, { label = label, click_function = "trk_noop", tooltip = (dn and ("In " .. dn .. ", room: " .. room .. ". ") or "")
        .. "Dungeons completed: " .. done .. ".", width = 0, height = 0, font_size = 120,
        font_color = { 0.75, 0.6, 1 }, color = { 0, 0, 0, 0 } }, 0, 1.95)
    end
  end

  -- Poison on the drop.
  outlined(tile, tostring(p.poison), POISON_SLOT.x, POISON_SLOT.z + POISON_NUMBER_DZ, 300,
    p.poison >= poisonLethal() - 3 and WARN or INK,
    handler(key .. "poison", function(pc, alt) Trackers.changePoison(color, alt and -1 or 1, pc) end),
    "Poison: click +1, right-click -1", 700, 700)

  -- Commander damage: one crown per opponent (row), in this seat's crown
  -- order; a partner commander gets a chip in the second column.
  local list = opposingCommanders(color)
  local rowOf, colInRow, seats = {}, {}, 0
  for _, c in ipairs(list) do
    if rowOf[c.seat] == nil then
      seats = seats + 1
      rowOf[c.seat] = seats
    end
  end
  local rowsZ = CROWN_ROWS[seats] or CROWN_ROWS[3]
  local usedChips = {}
  for i, c in ipairs(list) do
    colInRow[c.seat] = (colInRow[c.seat] or 0) + 1
    local col, z = colInRow[c.seat], rowsZ[rowOf[c.seat]]
    if z and CROWN_X[col] then
      local dmg = p.commanderDamage[c.key] or 0
      local tip = "Commander damage from " .. c.name .. " (" .. c.seat .. "): click +1, right-click -1"
      local click = handler(key .. "cmd" .. i,
        function(pc, alt) Trackers.changeCommanderDamage(color, c.key, alt and -1 or 1, pc) end)
      local fontColor = dmg >= cmdLethal() - 5 and WARN or INK
      if col == 1 then
        outlined(tile, tostring(dmg), CROWN_X[1], z, 280, fontColor, click, tip, 640, 560)
      else
        -- Partner / background: its own small crown tile beside the first.
        usedChips[color .. "|" .. c.key] = true
        Trackers.partnerChip(color, c.key, c.seat, CROWN_X[2], z, function(chip)
          outlined(chip, tostring(dmg), 0, 0, 240, fontColor, click, tip, 600, 600)
        end)
      end
    end
  end
  Trackers.dropUnusedChips(color, usedChips)
end

---------------------------------------------------------------------------
-- Partner crown chips: a small crown tile on a tracker for an opponent's
-- second commander (partner or background), with its own damage number.
---------------------------------------------------------------------------

local CHIP_W = 1.3

local function chips()
  GameState.data.table = GameState.data.table or {}
  GameState.data.table.partnerChips = GameState.data.table.partnerChips or {}
  return GameState.data.table.partnerChips
end

function Trackers.partnerChip(color, key, oppSeat, x, z, draw)
  local id = color .. "|" .. key
  local guid = chips()[id]
  if guid == "spawning" then
    return
  end
  local chip = guid and getObjectFromGUID(guid)
  if chip and not chip.loading_custom then
    chip.clearButtons()
    draw(chip)
    return
  end
  if chip then
    return   -- still loading; it draws itself when ready
  end
  local r = TableSetup.region(color, "tracker")
  local s = TableSetup.seat(color)
  -- Tile coordinates: x to the player's right, z toward the player.
  local px = r.center.x + s.right.x * x - s.inward.x * z
  local pz = r.center.z + s.right.z * x - s.inward.z * z
  chips()[id] = "spawning"
  local obj = spawnObject({
    type = "Custom_Token",
    position = { px, TableSetup.SURFACE_TOP + 0.6, pz },
    rotation = { 0, s.yaw, 0 },
    sound = false,
    callback_function = function(o)
      o.setName(oppSeat .. " partner commander damage")
      o.addTag("Tracker")
      o.setLock(true)
      chips()[id] = o.getGUID()
      Wait.condition(function()
        local b = o.getBoundsNormalized()
        local k = CHIP_W / math.max(0.05, b.size.x / o.getScale().x)
        o.setScale({ k, 1, k })
        o.setPosition({ px, TableSetup.SURFACE_TOP + 0.2 + o.getBoundsNormalized().size.y / 2, pz })
        Trackers.render(color)
      end, function() return o.isDestroyed() or not o.loading_custom end, 10)
    end,
  })
  obj.setCustomObject({ image = ICON_BASE .. "tracker_crownchip_" .. oppSeat .. ".png" .. ICON_VERSION,
    thickness = 0.1, merge_distance = 5, stackable = false })
end

function Trackers.dropUnusedChips(color, used)
  for id, guid in pairs(chips()) do
    if id:sub(1, #color + 1) == color .. "|" and not used[id] then
      local obj = getObjectFromGUID(guid)
      if obj then
        obj.destruct()
      end
      chips()[id] = nil
    end
  end
end

---------------------------------------------------------------------------
-- Commander tax
-- Each command zone has its own tax (commander tax is per commander):
-- +2 every time that commander is cast from the command zone. The table adds
-- it automatically when the commander goes from its command zone onto the
-- battlefield; click the tile for +2 / right-click for -2 to correct it.
---------------------------------------------------------------------------

local function taxOf(p)
  p.commanderTax = p.commanderTax or { 0, 0 }
  p.commanderTax[1] = p.commanderTax[1] or 0
  p.commanderTax[2] = p.commanderTax[2] or 0
  return p.commanderTax
end

function Trackers.renderTax(color, slot)
  local guid = taxTiles()[color .. "|" .. slot]
  local tile = guid and getObjectFromGUID(guid)
  local p = player(color)
  if tile == nil or p == nil then
    return
  end
  tile = Trackers.canvas(tile)
  local tax = taxOf(p)[slot]
  local role = (p.commanderRoles and p.commanderRoles[slot]) or (slot == 1 and "COMMANDER" or "PARTNER")
  local name = p.commanderNames[slot] or (slot == 1 and "your commander" or "your partner / background")
  -- Which commander this tax belongs to (shown once a deck is imported).
  if p.commanderNames[slot] then
    outlined(tile, role, 0, -0.1, 110, { 0.35, 0.94, 1 }, "trk_noop", name, 0, 0)
  end
  outlined(tile, tostring(tax), 0, TAX_NUMBER_DZ + 0.12, 360, INK,
    handler("trk_" .. color .. "_tax" .. slot,
      function(pc, alt) Trackers.changeTax(color, slot, alt and -2 or 2, pc) end),
    "Commander tax for " .. name .. " (" .. role:lower() .. "): click +2, right-click -2", 900, 520)
end

function Trackers.changeTax(color, slot, delta, byColor, reason)
  local p = player(color)
  if p == nil then
    return
  end
  local tax = taxOf(p)
  local before = tax[slot]
  tax[slot] = math.max(0, before + delta)
  if tax[slot] == before then
    return
  end
  local name = p.commanderNames[slot] or (color .. "'s " .. (slot == 1 and "commander" or "partner"))
  log(byColor, name .. " commander tax " .. before .. " -> " .. tax[slot] .. (reason and (" (" .. reason .. ")") or ""))
  Trackers.renderTax(color, slot)
end

-- A commander went from its command zone onto the battlefield: it was cast
-- (as far as the table can tell), so its tax goes up by 2.
Events.on("cardMoved", function(d)
  if d.card == nil or d.from == nil or d.to == nil then
    return
  end
  if d.from.region ~= "command" or (d.to.region ~= "battlefield" and d.to.region ~= "lands") then
    return
  end
  local guid = d.card.getGUID()
  for _, color in ipairs(TableSetup.activeSeats()) do
    local p = player(color)
    for slot, g in pairs(p and p.commanders or {}) do
      if g == guid then
        Trackers.changeTax(color, math.min(slot, 2), 2, nil, "cast from the command zone; right-click the tax to undo")
        return
      end
    end
  end
end)

-- Shared with other modules (actions.lua) that put image tiles on the table.
Trackers.spawnTile = spawnTile
Trackers.tileButton = button

-- Debug (!trackers): every tracker tile on the table.
function Trackers.report()
  local registered = {}
  for color, guid in pairs(tiles()) do
    registered[guid] = color
  end
  local found = getObjectsWithTag("Tracker")
  print("MTG > Tracker tiles on the table: " .. #found)
  for _, obj in ipairs(found) do
    local p = obj.getPosition()
    local buttons = obj.getButtons() or {}
    local labels = {}
    for i, b in ipairs(buttons) do
      if i <= 12 and b.width and b.width > 0 then table.insert(labels, "'" .. tostring(b.label) .. "'") end
    end
    local sc = obj.getScale()
    local b = obj.getBoundsNormalized()
    print(string.format("   %s [%s] %s type %s at (%.1f, %.2f, %.1f) scale %.2f thick %.2f loading %s, %d buttons: %s",
      obj.getName(), obj.getGUID(), registered[obj.getGUID()] and "registered" or "NOT registered",
      tostring(obj.type), p.x, p.y, p.z, sc.x, b and b.size.y or -1, tostring(obj.loading_custom),
      #buttons, table.concat(labels, " ")))
  end
end

function Trackers.renderAll()
  for _, color in ipairs(TableSetup.activeSeats()) do
    Trackers.render(color)
    Trackers.renderTax(color, 1)
    Trackers.renderTax(color, 2)
  end
end
