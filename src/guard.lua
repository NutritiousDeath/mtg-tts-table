--[[
  guard.lua
  Keeps one player's clicks off another player's cards, and keeps the table light on everyone's connection.

  1. HANDS ARE LOCKED. Only the owner can pick up, flip, copy, delete or otherwise touch a card in their hand.
     Exceptions: solo test mode, a player who is controlling you (Mindslaver, Emrakul: the table opens it for that
     turn by itself), someone you let in (!hand allow Red, until the turn ends), or the host turning the lock off.
       !hand               what's locked right now
       !hand allow <Color> let that player touch your hand until this turn ends;  !hand lock  takes it back
       !hand off / !hand on   (host) turn the whole lock off / on
  2. CLICKS DON'T GO THROUGH POP-UPS. Since TTS 2.0 a click on a pop-up can also grab the card behind it. While
     one of your own pop-ups is up you can't pick up other players' cards, and if a button click grabbed any card
     at the same moment, that card goes straight back where it was.
  3. LESS TRAFFIC. A screen element is only sent again when its value changed.
--]]

Guard = {}

local INFO = { 0.75, 0.8, 0.9 }
local WARN = { 1, 0.6, 0.2 }
local GOOD = { 0.55, 0.9, 0.6 }

local function now()
  return (Time and Time.time) or os.time()
end

---------------------------------------------------------------------------
-- Screen updates: skip the ones that change nothing
---------------------------------------------------------------------------

local RESEND = 20      -- the same value is sent again after this many seconds, in case someone missed it
local sent = {}        -- [id .. "\1" .. attribute] = { value, at }
local shownPopup = {}  -- [color] = { [panel id] = true }: that player's own pop-ups on screen now
-- Players change these themselves (typing, dragging), or they're re-sent on purpose for people who just joined.
local ALWAYS = { text = true, visibility = true, offsetXY = true, rotation = true, allowDragging = true, position = true }
-- One player's own questions ("respond_White"). Panels people leave open while they play (counters, tokens, dice, the
-- rules book) aren't here: for those, and the shared stack panel, a click that grabbed a card is undone (below).
local POPUPS = { respond = true, effAsk = true, libsearch = true, scry = true, discard = true, trigOrder = true, mull = true }

local function notePopup(id, key, value)
  if key ~= "active" then
    return
  end
  local base, color = tostring(id):match("^(%a+)_(%a+)$")
  if base and POPUPS[base] then
    shownPopup[color] = shownPopup[color] or {}
    shownPopup[color][id] = (tostring(value) == "true") or nil
  end
end

function Guard.popupOpen(color)
  local t = shownPopup[color]
  return t ~= nil and next(t) ~= nil
end

local function unchanged(id, key, value)
  if ALWAYS[key] then
    return false
  end
  local k = tostring(id) .. "\1" .. tostring(key)
  local v = tostring(value)
  local e = sent[k]
  if e and e[1] == v and now() - e[2] < RESEND then
    return true
  end
  sent[k] = { v, now() }
  return false
end

Guard.saved = 0   -- updates not sent (for !perf style checks)

local function installUi()
  local real = UI
  local out = {}
  out.setAttribute = function(id, key, value)
    notePopup(id, key, value)
    if key == "text" then
      sent[tostring(id) .. "\1=value"] = nil
    end
    if unchanged(id, key, value) then
      Guard.saved = Guard.saved + 1
      return true
    end
    return real.setAttribute(id, key, value)
  end
  out.setAttributes = function(id, list)
    local send, any = {}, false
    for k, v in pairs(list or {}) do
      notePopup(id, k, v)
      if not unchanged(id, k, v) then
        send[k] = v
        any = true
      end
    end
    if not any then
      Guard.saved = Guard.saved + 1
      return true
    end
    return real.setAttributes(id, send)
  end
  out.setValue = function(id, value)
    if unchanged(id, "=value", value) then
      Guard.saved = Guard.saved + 1
      return true
    end
    return real.setValue(id, value)
  end
  out.setXml = function(...)
    sent = {}
    shownPopup = {}
    return real.setXml(...)
  end
  UI = setmetatable(out, { __index = function(_, k) return real[k] end })
end

---------------------------------------------------------------------------
-- Who may touch whose hand
---------------------------------------------------------------------------

local function store()
  GameState.data.hands = GameState.data.hands or {}
  local h = GameState.data.hands
  h.allow = h.allow or {}       -- [owner] = { [color] = true }: let in until the turn ends
  h.control = h.control or {}   -- [owner] = { by, state = "next" / "now", taken, name, extra }
  return h
end

-- Is `by` controlling `owner` right now (Mindslaver)?
function Guard.controls(by, owner)
  local c = GameState.data and GameState.data.hands and GameState.data.hands.control and GameState.data.hands.control[owner]
  return c ~= nil and c.state == "now" and c.by == by
end

function Guard.mayTouch(color, owner)
  if owner == nil or color == owner or GameState.data == nil or GameState.solo() then
    return true
  end
  local h = store()
  return h.off == true or Guard.controls(color, owner) or (h.allow[owner] ~= nil and h.allow[owner][color] == true)
end

local toldAt = {}
local function tell(color, msg)
  if toldAt[color] and now() - toldAt[color] < 3 then
    return
  end
  toldAt[color] = now()
  broadcastToColor(msg, color, WARN)
end

-- For menus and hotkeys: true (and a message) when obj sits in a hand this player may not touch.
function Guard.blocks(obj, color)
  if obj == nil or color == nil then
    return false
  end
  local ok, owner = pcall(Zones.handOwner, obj)
  if ok and owner and not Guard.mayTouch(color, owner) then
    tell(color, "That card is in " .. owner .. "'s hand: only " .. owner .. " can touch it. (" .. owner
      .. " can type !hand allow " .. color .. ".)")
    return true
  end
  return false
end

-- `by` controls `owner` during that player's next turn (cardfixes.lua finds the cards that say so).
function Guard.takeControl(owner, by, name, extraTurn)
  store().control[owner] = { by = by, state = "next", name = name, extra = extraTurn or nil }
  broadcastToAll(tostring(name) .. ": " .. by .. " controls " .. owner .. " during " .. owner .. "'s next turn. "
    .. owner .. "'s hand opens to " .. by .. " for that turn.", { 1, 0.85, 0.3 })
end

Events.on("stepStarted", function(d)
  if d == nil or d.step ~= "untap" or GameState.data == nil then
    return
  end
  local h = store()
  h.allow = {}
  local taken = (GameState.data.turn or {}).taken or 0
  for owner, c in pairs(h.control) do
    if c.state == "now" and c.taken ~= taken then
      h.control[owner] = nil
      printToAll("MTG > " .. tostring(c.by) .. " no longer controls " .. owner .. " (" .. tostring(c.name) .. ").", INFO)
    elseif c.state == "next" and d.seat == owner then
      c.state, c.taken = "now", taken
      broadcastToAll(tostring(c.name) .. ": " .. c.by .. " controls " .. owner .. " this turn and can play from their hand.", { 1, 0.85, 0.3 })
      if c.extra then
        pcall(Turns.addExtraTurn, owner)
      end
    end
  end
end)

---------------------------------------------------------------------------
-- What a player tries to do with the mouse or keyboard (TTS asks before it happens)
---------------------------------------------------------------------------

local function seatOf(obj)
  local ok, loc = pcall(function() return Zones.regionAt(obj.getPosition()) end)
  return ok and loc and loc.seat or nil
end

function onPlayerAction(player, action, targets)
  local ok, allow = pcall(function()
    if GameState.data == nil or player == nil or action == Player.Action.Select or action == Player.Action.Paste then
      return true
    end
    local color = player.color
    for _, obj in ipairs(targets or {}) do
      if obj ~= nil and not obj.isDestroyed() and (obj.type == "Card" or obj.type == "Deck") then
        if Guard.blocks(obj, color) then
          return false
        end
        if action == Player.Action.PickUp and not GameState.solo() and Guard.popupOpen(color) then
          local seat = seatOf(obj)
          if seat and seat ~= color and not Guard.controls(color, seat) then
            tell(color, "Answer or close your pop-up first: that click would have picked up " .. seat .. "'s card.")
            return false
          end
        end
      end
    end
    return true
  end)
  if ok and allow == false then
    return false
  end
  return true
end

---------------------------------------------------------------------------
-- A click on a pop-up that also grabbed a card: the card goes back
---------------------------------------------------------------------------

local CLICK = 0.6        -- picked up this recently before the button's click = the same click
local lastPick = {}      -- [color] = { obj, pos, rot, at, owner }
local undone = {}        -- [guid] = time it was put back

local function putBack(p)
  local g = p.obj.getGUID()
  undone[g] = now()
  local function back()
    if not p.obj.isDestroyed() then
      p.obj.setVelocity({ 0, 0, 0 })
      p.obj.setPosition(p.pos)
      p.obj.setRotation(p.rot)
    end
  end
  back()
  -- Still on the cursor for a moment: once more after the button is let go.
  Wait.time(function()
    if not p.obj.isDestroyed() and p.obj.held_by_color == nil and undone[g] then
      back()
    end
  end, 0.15)
end

-- Was this card just put back by the guard? (stack.lua: then dropping it doesn't cast it.)
function Guard.wasUndone(obj)
  local ok, g = pcall(function() return obj.getGUID() end)
  local at = ok and undone[g]
  return at ~= nil and now() - at < 1.5
end

-- main.lua onObjectPickUp / onObjectDrop. onPickUp returns true when the pick-up isn't allowed.
function Guard.onPickUp(color, obj)
  if obj == nil or obj.type ~= "Card" or GameState.data == nil then
    return false
  end
  local okh, owner = pcall(Zones.handOwner, obj)
  owner = okh and owner or nil
  if owner == nil then
    -- TTS can take it out of the hand list before this runs: the last place it was tracked.
    local loc = Zones.locationOf(obj)
    owner = loc and loc.region == "hand" and loc.seat or nil
  end
  lastPick[color] = { obj = obj, pos = obj.getPosition(), rot = obj.getRotation(), at = now(), owner = owner }
  undone[obj.getGUID()] = nil
  if owner and not Guard.mayTouch(color, owner) then
    lastPick[color].stolen = true
    tell(color, "That card is in " .. owner .. "'s hand: it goes back.")
    return true
  end
  return false
end

function Guard.onDrop(color, obj)
  local p = lastPick[color]
  if p == nil or p.obj ~= obj then
    return false
  end
  p.droppedAt = now()
  if p.stolen then
    -- Back into its owner's hand.
    lastPick[color] = nil
    undone[obj.getGUID()] = now()
    pcall(function()
      obj.setPosition(Player[p.owner].getHandTransform().position)
      obj.setRotation(p.rot)
    end)
    return true
  end
  return Guard.wasUndone(obj)
end

-- A player clicked one of our buttons.
local function clicked(player)
  local ok, color = pcall(function() return player.color end)
  local p = ok and lastPick[color]
  if not p or p.obj.isDestroyed() or now() - p.at > CLICK then
    return
  end
  if p.obj.held_by_color ~= color and now() - (p.droppedAt or 0) > 0.2 then
    return
  end
  lastPick[color] = nil
  putBack(p)
end

-- Typing and hovering aren't clicks.
local function isClickHandler(name)
  local low = name:lower()
  return name:sub(1, 3) == "ui_" and not low:find("hover", 1, true) and not low:find("text", 1, true)
    and not low:find("submit", 1, true) and not low:find("query", 1, true)
end

---------------------------------------------------------------------------
-- Start-up and chat
---------------------------------------------------------------------------

function Guard.install()
  if Guard.installed then
    return
  end
  Guard.installed = true
  local ok, err = pcall(installUi)
  if not ok then
    print("MTG > guard: screen updates aren't being trimmed (" .. tostring(err) .. ")")
  end
  local names = {}
  for name, f in pairs(_G) do
    if type(name) == "string" and type(f) == "function" and isClickHandler(name) then
      table.insert(names, name)
    end
  end
  for _, name in ipairs(names) do
    local f = _G[name]
    _G[name] = function(player, ...)
      pcall(clicked, player)
      return f(player, ...)
    end
  end
  -- Menu items and hotkeys that act on a card: (card, player color).
  for _, e in ipairs({ { Counters, "deleteCard" }, { Counters, "cloneObject" }, { Counters, "openPanel" }, { Stack, "castAlt" },
      { Stack, "castOverload" }, { Stack, "cycle" } }) do
    local mod, fn = e[1], e[2]
    local f = mod and mod[fn]
    if f then
      mod[fn] = function(obj, color, ...)
        if Guard.blocks(obj, color) then
          return
        end
        return f(obj, color, ...)
      end
    end
  end
end

function Guard.chat(message, sender)
  local low = tostring(message):lower():gsub("%s+$", "")
  if low ~= "!hand" and low:sub(1, 6) ~= "!hand " then
    return false
  end
  local h = store()
  local me = sender.color
  local what, who = low:match("^!hand%s+(%a+)%s*(%a*)")
  if what == "on" or what == "off" then
    if not sender.host then
      broadcastToColor("Only the host can turn hand protection " .. what .. ".", me, WARN)
      return true
    end
    h.off = what == "off" or nil
    broadcastToAll("Hand protection is " .. (h.off and "OFF: anyone can touch any hand." or "ON: only you can touch your hand."), INFO)
  elseif what == "allow" then
    local c = who:sub(1, 1):upper() .. who:sub(2)
    if not TableSetup.isActive(me) or not TableSetup.isActive(c) or c == me then
      broadcastToColor("Type !hand allow and the other player's color, e.g. !hand allow Red.", me, WARN)
      return true
    end
    h.allow[me] = h.allow[me] or {}
    h.allow[me][c] = true
    broadcastToAll(me .. " lets " .. c .. " touch their hand until this turn ends.", GOOD)
  elseif what == "lock" then
    h.allow[me] = nil
    broadcastToAll(me .. "'s hand is locked again.", INFO)
  else
    broadcastToColor("Hand protection is " .. (h.off and "OFF" or "ON") .. ". !hand allow <Color> lets someone touch yours until the turn"
      .. " ends, !hand lock takes it back, !hand off / on is the host's switch.", me, INFO)
  end
  return true
end
