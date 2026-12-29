--[[
  actions.lua
  Action tiles in a strip beside each seat's library column, plus the private
  Scry / Surveil viewer.

    DRAW   click: draw 1 · right-click: draw 3
    SCRY   each click shows one more card from the top (2 clicks = scry 2),
           in a viewer only you can see. Per card:
             up arrow / down arrow = scry: keep on top / put on the bottom
             TOP / GRAVEYARD       = surveil: keep on top / to graveyard
           When every card has a choice they all resolve and the viewer
           closes. X cancels.
    MILL   click: mill 1 · right-click: mill 3 (top cards face up to graveyard)
    UNTAP  click: untap every tapped permanent on your battlefield and lands
    TOKENS click: open / close your token search panel (tokens.lua)
    NEXT STEP / END STEP / END TURN (beside the tracker): your turn only (turns.lua)

  Only the seat's own player can use its tiles. Every tile has a tooltip.
  Tile art: assets/mats/action_<name>_<Color>.png (tools/make_mat_art.py).
--]]

Actions = {}

local ART_BASE = "https://raw.githubusercontent.com/NutritiousDeath/mtg-tts-table/main/assets/"
local ART_VERSION = "?v=6"
local TILE_W = 3
-- The six tiles in the column beside the library (draw ... tokens) are a little narrower so they all fit.
local COLUMN = { draw = true, scry = true, mill = true, exile = true, untap = true, tokens = true }
local COLUMN_W = 2.6
local INFO = { 0.75, 0.8, 0.9 }
local WARN = { 1, 0.6, 0.2 }

local ACTIONS = {
  { name = "draw", label = "Draw", tip = "DRAW\nClick: draw 1 card\nRight-click: draw 3 cards" },
  { name = "scry", label = "Scry", tip = "SCRY / SURVEIL\nClick once per card to look at (2 clicks = scry 2).\nOnly you see them. Choose for each card to finish." },
  { name = "mill", label = "Mill", tip = "MILL\nClick: mill 1 card\nRight-click: mill 3 cards" },
  { name = "exile", label = "Exile", column = true,
    tip = "EXILE\nClick: exile the top card of your library face up\nRight-click: exile cards from the top until a nonland card" },
  { name = "untap", label = "Untap", tip = "UNTAP\nClick: untap all your tapped permanents" },
  { name = "tokens", label = "Tokens", tip = "TOKENS\nClick: open token search (only you see it).\nFind a token and click it to put it onto your battlefield." },
  { name = "next", label = "Next step", tip = "NEXT STEP\nYour turn: move to the next step of the turn" },
  { name = "endstep", label = "End step", tip = "END STEP\nYour turn: go to the end step and stop there\n(for end step triggers). NEXT STEP or END TURN then passes the turn." },
  { name = "endturn", label = "End turn", tip = "END TURN\nYour turn: skip to the end step\n(from the end step: pass the turn)" },
}

local function tiles()
  GameState.data.table = GameState.data.table or {}
  GameState.data.table.actionTiles = GameState.data.table.actionTiles or {}
  return GameState.data.table.actionTiles
end

local function log(msg, color)
  printToAll("MTG > " .. msg, color or INFO)
end

-- Only the seat's own player may use its tiles.
local function mine(color, playerColor)
  if playerColor ~= color and not GameState.solo() then
    broadcastToColor("Those are " .. color .. "'s tiles.", playerColor, WARN)
    return false
  end
  return true
end

---------------------------------------------------------------------------
-- The actions themselves
---------------------------------------------------------------------------

function Actions.draw(color, n, reason)
  Library.draw(color, n, function(drawn)
    if drawn > 0 then
      log(color .. " draws " .. drawn .. (reason and (" (" .. reason .. ")") or ""))
    end
  end)
end

function Actions.mill(color, n)
  Library.mill(color, n, 0, function(done)
    if done > 0 then
      log(color .. " mills " .. done)
    end
  end)
end

-- Untap every tapped card (turned sideways) on the seat's battlefield and lands.
-- "Doesn't untap during your untap step" (Mana Vault, Colossus of Sardia).
local function neverUntaps(obj)
  local text = ""
  pcall(function()
    local d = JSON.decode(obj.getGMNotes())
    text = type(d) == "table" and tostring(d.oracle or ""):lower() or ""
  end)
  return text:find("doesn't untap during your untap step", 1, true) ~= nil
end

-- Untap-step limits on the table (Winter Orb: "As long as this artifact is untapped, players can't untap more than
-- one land during their untap steps"; Static Orb: two permanents; Rising Waters, Hokori...). For `color`'s
-- untap step: { [kind] = { n, src } }, kind = "land" / "permanent" / "artifact" / "creature".
local NUMW = { one = 1, two = 2, three = 3, four = 4, five = 5 }
function Actions.untapLimits(color)
  local out = {}
  for _, obj in ipairs(getObjectsWithTag("MTGCard")) do
    if obj.type == "Card" and not obj.isDestroyed() and not obj.is_face_down then
      local loc = Zones.regionAt(obj.getPosition())
      if loc.seat and (loc.region == "battlefield" or loc.region == "lands") then
        local low = tostring(CardData.get(obj).oracle or ""):lower()
        local w, kind, whose = low:match("can't untap more than (%a+) (%a+) during (%a+) untap steps?")
        if w == nil then
          w, kind, whose = low:match("can't untap more than (%a+) (%a+) during (%a+) untap step")
        end
        if w and NUMW[w] then
          kind = kind:gsub("s$", "")
          local applies = whose == "their" or (whose == "your" and loc.seat == color)
            or (whose == "each" and true)
          -- "As long as this artifact is untapped": a tapped Orb doesn't stop anything.
          if applies and low:find("as long as [%a ~]- is untapped") then
            local st = TableSetup.seat(loc.seat)
            local r = obj.getRotation()
            if math.abs(((r.y - st.yaw + 540) % 360) - 180) > 30 then
              applies = false
            end
          end
          if applies and (out[kind] == nil or NUMW[w] < out[kind].n) then
            out[kind] = { n = NUMW[w], src = obj.getName() }
          end
        end
      end
    end
  end
  return out
end

function Actions.untapAll(color, quiet)
  local s = TableSetup.seat(color)
  local count = 0
  local skip = GameState.data.skipUntap or {}
  local held = {}
  local untappedNow = {}
  local limits = {}
  pcall(function() limits = Actions.untapLimits(color) end)
  local usedKind = {}
  local function kindsOf(obj)
    local tl = tostring(CardData.get(obj).typeLine or ""):lower()
    local k = { permanent = true }
    for _, w in ipairs({ "land", "artifact", "creature", "enchantment" }) do
      if tl:find(w, 1, true) then
        k[w] = true
      end
    end
    if Statics and Statics.allArtifacts then
      local okA, all = pcall(Statics.allArtifacts)
      if okA and all then
        k.artifact = true
      end
    end
    return k
  end
  local function limitedBy(obj)
    local k = kindsOf(obj)
    for kind, lim in pairs(limits) do
      if k[kind] and (usedKind[kind] or 0) >= lim.n then
        return lim.src
      end
    end
    return nil
  end
  -- Only table cards (not every object on the table: that was slow with big boards).
  for _, obj in ipairs(getObjectsWithTag("MTGCard")) do
    if obj.type == "Card" and obj.held_by_color == nil then
      local loc = Zones.regionAt(obj.getPosition())
      if loc.seat == color and (loc.region == "battlefield" or loc.region == "lands") then
        local r = obj.getRotation()
        local diff = ((r.y - s.yaw + 540) % 360) - 180
        if math.abs(diff) > 30 then
          local guid = obj.getGUID()
          if skip[guid] then
            -- Vorinclex and the like: skips this one untap step.
            skip[guid] = nil
            table.insert(held, obj.getName() .. " (" .. tostring(skip[guid .. "|why"] or "skips this untap") .. ")")
            skip[guid .. "|why"] = nil
            Counters.render(obj)
          elseif neverUntaps(obj) then
            table.insert(held, obj.getName() .. " (doesn't untap)")
          elseif limitedBy(obj) then
            table.insert(held, obj.getName() .. " (" .. limitedBy(obj) .. ")")
          else
            obj.setRotationSmooth({ r.x, s.yaw, r.z }, false, true)
            count = count + 1
            table.insert(untappedNow, obj)
            for kind in pairs(kindsOf(obj)) do
              if limits[kind] then
                usedKind[kind] = (usedKind[kind] or 0) + 1
              end
            end
          end
        end
      end
    end
  end
  if #held > 0 then
    log(color .. ": stays tapped: " .. table.concat(held, ", "))
  end
  if next(limits) ~= nil and count > 0 then
    local lim = limits.land or limits.permanent or limits.artifact or limits.creature
    log(color .. ": " .. lim.src .. " lets only " .. lim.n .. " untap; the rest stay tapped.")
  end
  -- "Whenever ~ becomes untapped" (Key to the City).
  if Triggers and Triggers.onUntapped then
    for _, obj in ipairs(untappedNow) do
      pcall(Triggers.onUntapped, obj, color)
    end
  end
  if not quiet or count > 0 then
    log(color .. " untaps " .. count .. " permanent" .. (count == 1 and "" or "s"))
  end
  return count
end

-- Murkfiend Liege ("Untap all green and/or blue creatures you control during each other player's untap
-- step"), Seedborn Muse ("Untap all permanents you control during ..."): the other seats untap too.
function Actions.othersUntap(active)
  for _, c in ipairs(TableSetup.activeSeats()) do
    if c ~= active then
      local what
      for _, obj in ipairs(getObjectsWithTag("MTGCard")) do
        if obj.type == "Card" and not obj.isDestroyed() then
          local loc = Zones.regionAt(obj.getPosition())
          if loc.seat == c and (loc.region == "battlefield" or loc.region == "lands") then
            local ol = tostring(CardData.get(obj).oracle or ""):lower()
            local w = ol:match("untap all ([%a%s/]-) you control during each other player's untap step")
            if w then
              what = what or {}
              table.insert(what, { words = w, src = obj.getName() })
            end
          end
        end
      end
      if what then
        local s = TableSetup.seat(c)
        local n = 0
        for _, obj in ipairs(getObjectsWithTag("MTGCard")) do
          if obj.type == "Card" and not obj.isDestroyed() and obj.held_by_color == nil then
            local loc = Zones.regionAt(obj.getPosition())
            if loc.seat == c and (loc.region == "battlefield" or loc.region == "lands") then
              local r = obj.getRotation()
              if math.abs(((r.y - s.yaw + 540) % 360) - 180) > 30 and not neverUntaps(obj) then
                local tl = tostring(CardData.get(obj).typeLine or ""):lower()
                local ok = false
                for _, wd in ipairs(what) do
                  local words = wd.words
                  if words == "permanents" then
                    ok = true
                  elseif words == "artifacts" and Statics and Statics.allArtifacts and Statics.allArtifacts() then
                    ok = true   -- Mycosynth Lattice: every permanent is an artifact too.
                  elseif (words == "artifacts" or words == "lands" or words == "enchantments")
                      and tl:find(words:sub(1, -2), 1, true) then
                    ok = true   -- Unwinding Clock: "Untap all artifacts you control during each other player's untap step."
                  elseif words:find("creatures", 1, true) and tl:find("creature", 1, true) then
                    local cols = (Statics and Statics.colorsOf) and Statics.colorsOf(obj, c) or {}
                    local any = false
                    local named = false
                    for word, key in pairs({ white = "W", blue = "U", black = "B", red = "R", green = "G" }) do
                      if words:find(word, 1, true) then
                        named = true
                        if cols[key] then
                          any = true
                        end
                      end
                    end
                    ok = ok or any or not named
                  end
                end
                if ok then
                  obj.setRotationSmooth({ r.x, s.yaw, r.z }, false, true)
                  n = n + 1
                end
              end
            end
          end
        end
        if n > 0 then
          log(c .. " untaps " .. n .. " during " .. active .. "'s untap step (" .. what[1].src .. ")")
        end
      end
    end
  end
end

-- Land drops: each land played from the hand counts. Allowed: 1, plus "you may play an additional land on
-- each of your turns" (Exploration, Azusa: "two additional lands"), plus this turn's bonuses (Explore).
function Actions.landsAllowed(seat)
  local n = 1
  for _, o in ipairs(getObjectsWithTag("MTGCard")) do
    if o.type == "Card" and not o.isDestroyed() then
      local loc = Zones.regionAt(o.getPosition())
      if loc.seat == seat and (loc.region == "battlefield" or loc.region == "lands") then
        local ol = tostring(CardData.get(o).oracle or "")
        -- A Class's level-2 "play an additional land" only counts once it has reached that level.
        if Effects and Effects.unlockedText then
          ol = Effects.unlockedText(o, ol)
        end
        ol = ol:lower()
        local w = ol:match("you may play (%w+) additional lands? on each of your turns")
        if w then
          n = n + (({ an = 1, one = 1, two = 2, three = 3 })[w] or 1)
        end
        if ol:find("you may play any number of lands", 1, true) then
          n = n + 99
        end
      end
    end
  end
  -- Two Streams Facility: green anchor's additional land.
  if PlaneFx and PlaneFx.extraLands then
    n = n + (PlaneFx.extraLands(seat) or 0)
  end
  -- Naya: "You may play any number of lands on each of your turns" (the planar controller: the active player).
  if Statics and Statics.planeSays and Statics.planeSays("you may play any number of lands on each of your turns")
      and Turns and Turns.isActiveSeat and Turns.isActiveSeat(seat) then
    n = n + 99
  end
  local t = GameState.data.turn or {}
  local b = GameState.data.landBonus and GameState.data.landBonus[seat]
  if b and b.turn == t.taken then
    n = n + (b.n or 0)
  end
  return n
end

function Actions.landsPlayed(seat)
  local t = GameState.data.turn or {}
  local lp = GameState.data.landsPlayed
  if lp == nil or lp.turn ~= t.taken then
    return 0
  end
  return lp.n[seat] or 0
end

Events.on("cardMoved", function(d)
  if not GameState.data.started or d.card == nil or d.from == nil or d.to == nil or d.from.region ~= "hand" then
    return
  end
  if d.to.region ~= "battlefield" and d.to.region ~= "lands" then
    return
  end
  local tl = tostring(CardData.get(d.card).typeLine or "")
  if not tl:find("Land", 1, true) then
    return
  end
  local seat = d.to.seat
  local t = GameState.data.turn or {}
  local lp = GameState.data.landsPlayed
  if lp == nil or lp.turn ~= t.taken then
    lp = { turn = t.taken, n = {} }
    GameState.data.landsPlayed = lp
  end
  lp.n[seat] = (lp.n[seat] or 0) + 1
  local played, allowed = lp.n[seat], Actions.landsAllowed(seat)
  if t.activeSeat and not Turns.isActiveSeat(seat) then
    broadcastToAll(seat .. " played a land (" .. d.card.getName() .. ") on " .. t.activeSeat .. "'s turn: only with an effect that allows it.", WARN)
  elseif played > allowed then
    broadcastToAll(seat .. " played land " .. played .. " this turn but may only play " .. allowed .. ". Check it.", WARN)
  else
    printToAll("MTG > " .. seat .. ": land " .. played .. " of " .. (allowed >= 99 and "any" or allowed) .. " this turn.", INFO)
  end
end)

-- Mark / unmark a permanent to stay tapped in its controller's next untap step.
function Actions.setSkipUntap(obj, on, why)
  GameState.data.skipUntap = GameState.data.skipUntap or {}
  local t = GameState.data.skipUntap
  local guid = obj.getGUID()
  t[guid] = on and true or nil
  t[guid .. "|why"] = on and why or nil
  Counters.render(obj)
end

function Actions.skipsUntap(obj)
  local t = GameState.data and GameState.data.skipUntap
  return t ~= nil and t[obj.getGUID()] == true
end

-- A card was turned (main.lua: onObjectRotate). A land an opponent of
-- Vorinclex, Voice of Hunger taps for mana stays tapped next untap step.
function Actions.onRotate(obj, spin, oldSpin, color)
  -- Only a player turning it (not the table tapping a land that enters tapped).
  if obj == nil or obj.isDestroyed() or obj.type ~= "Card" or not GameState.data.started or spin == oldSpin
      or color == nil or color == "" then
    return
  end
  local loc = Zones.regionAt(obj.getPosition())
  if loc.seat == nil or not (loc.region == "battlefield" or loc.region == "lands") then
    return
  end
  local s = TableSetup.seat(loc.seat)
  local function tapped(y)
    return math.abs((((y or 0) - s.yaw + 540) % 360) - 180) > 30
  end
  -- A player turned it: "whenever ~ becomes tapped / untapped".
  if Triggers then
    if tapped(spin) and not tapped(oldSpin) and Triggers.onTapped then
      pcall(Triggers.onTapped, obj, loc.seat)
    elseif tapped(oldSpin) and not tapped(spin) and Triggers.onUntapped then
      pcall(Triggers.onUntapped, obj, loc.seat)
    end
  end
  if not tapped(spin) or tapped(oldSpin) then
    return
  end
  local isLand = false
  pcall(function()
    local d = JSON.decode(obj.getGMNotes())
    for _, t in ipairs(type(d) == "table" and d.types or {}) do
      if tostring(t):lower() == "land" then
        isLand = true
      end
    end
  end)
  -- Lands (and Talismans) that hurt their controller when tapped for mana.
  do
    local text, nm = "", obj.getName():lower()
    local isArtifact, isCreature = false, false
    pcall(function()
      local d = JSON.decode(obj.getGMNotes())
      text = type(d) == "table" and tostring(d.oracle or ""):lower() or ""
      for _, t in ipairs(type(d) == "table" and d.types or {}) do
        if tostring(t):lower() == "artifact" then isArtifact = true end
        if tostring(t):lower() == "creature" then isCreature = true end
      end
    end)
    if not isLand and (not isArtifact or isCreature) then
      -- A mana creature (Llanowar Elves...): its mana goes into the pool.
      if ManaChips and ManaChips.onTap then
        ManaChips.onTap(obj, loc.seat)
      end
      -- Elves of Deep Shadow: "{T}: Add {B}. This creature deals 1 damage to you." (not when it attacks)
      local t2 = text:gsub(nm:gsub("([%%%-%.%+%*%?%[%]%^%$%(%)])", "%%%1"), "~"):gsub("this creature", "~")
      local pain = tonumber(t2:match("{t}: add {%a}%. ~ deals (%d+) damage to you") or "")
      if pain and not (Combat and Combat.inCombat and Combat.inCombat(obj)) and Trackers and Trackers.changeLife then
        Trackers.changeLife(loc.seat, -pain, obj.getName())
        printToAll("MTG > " .. obj.getName() .. ": " .. loc.seat .. " loses " .. pain .. " life (tapped for mana).", { 0.75, 0.8, 0.9 })
      end
      return
    end
    local painAsked = false
    -- Current Oracle wording says "This land deals 2 damage to you" (Ancient Tomb, the pain lands) instead
    -- of the card's name: both read as "~".
    text = text:gsub(nm:gsub("([%%%-%.%+%*%?%[%]%^%$%(%)])", "%%%1"), "~"):gsub("this land", "~"):gsub("this artifact", "~")
    local function hurt(n)
      if n and n > 0 and Trackers and Trackers.changeLife then
        Trackers.changeLife(loc.seat, -n, obj.getName())
        printToAll("MTG > " .. obj.getName() .. ": " .. loc.seat .. " loses " .. n .. " life (tapped for mana).", { 0.75, 0.8, 0.9 })
      end
    end
    -- Always hurts: City of Brass, Mana Confluence, Ancient Tomb.
    local always = tonumber(text:match("becomes tapped, it deals (%d+) damage to you") or "")
      or tonumber(text:match("{t}, pay (%d+) life: add") or "")
      or ((text:find("add {c}{c}. ~ deals", 1, true)) and tonumber(text:match("~ deals (%d+) damage to you") or ""))
    if always then
      hurt(always)
    else
      -- Painlands and Talismans: the colorless mana is free, the colored mana costs life.
      local dmg = tonumber(text:match("~ deals (%d+) damage to you") or "")
      if dmg and text:find("{t}: add {c}", 1, true) and text:find("{t}: add {", 1, true) then
        painAsked = true
        Effects.askChoice(loc.seat, obj.getName() .. ": which mana?", "Colorless mana is free. Colored mana: " .. obj.getName() .. " deals " .. dmg .. " damage to you.",
          { { label = "COLORLESS", value = false }, { label = "COLORED (" .. dmg .. " dmg)", value = true } }, function(colored)
            if colored then
              hurt(dmg)
              if ManaChips and ManaChips.offer then
                ManaChips.offer(loc.seat, obj.getName(), ManaChips.coloredOptions(obj))
              end
            elseif ManaChips and ManaChips.add then
              ManaChips.add(loc.seat, "C", 1)
            end
          end)
      end
    end
    -- Everything else that makes mana: into the pool.
    if not painAsked and ManaChips and ManaChips.onTap then
      ManaChips.onTap(obj, loc.seat)
    end
  end
  if not isLand then
    return
  end
  -- "Whenever a player taps a [nonbasic] land for mana" (Burning Earth, Manabarbs, Mana Flare-style watchers).
  if Triggers and Triggers.onLandManaTap then
    pcall(Triggers.onLandManaTap, obj, loc.seat)
  end
  for _, other in ipairs(getObjectsWithTag("MTGCard")) do
    if other.type == "Card" and not other.is_face_down and other ~= obj then
      local ol = Zones.regionAt(other.getPosition())
      if ol.seat and ol.seat ~= loc.seat and (ol.region == "battlefield" or ol.region == "lands") then
        local text = ""
        pcall(function()
          local d = JSON.decode(other.getGMNotes())
          text = type(d) == "table" and tostring(d.oracle or ""):lower() or ""
        end)
        if text:find("whenever an opponent taps a land for mana, that land doesn't untap", 1, true) then
          Actions.setSkipUntap(obj, true, other.getName())
          broadcastToAll(obj.getName() .. " won't untap in " .. loc.seat .. "'s next untap step (" .. other.getName()
            .. "). Right-click > Skip next untap / untap normally, if it wasn't tapped for mana.", INFO)
          return
        end
      end
    end
  end
end

---------------------------------------------------------------------------
-- Scry / Surveil viewer (a screen panel only that player can see)
-- Each click on the SCRY tile adds the next card from the top (click twice =
-- scry 2). Each card gets its own choice; when every shown card has one,
-- they all resolve at once and the viewer closes. X cancels.
-- The viewer shows 6 cards at a time; with more, < > pages through them
-- (6 slots per seat keeps the screen UI small, which keeps loading fast).
---------------------------------------------------------------------------

local MAX_SCRY = 24          -- cards the viewer can hold
local SCRY_COLS = 6          -- cards shown at once; more are on further pages (< >)
local SCRY_CELL_H = 404
local scry = {}   -- [color] = { choices = { [i] = "top"|"bottom"|"grave" }, count = n, page = p }

local CHOICE_TEXT = { top = "KEEP ON TOP", bottom = "TO THE BOTTOM", grave = "TO GRAVEYARD" }

function Actions.xml()
  local parts = {}
  for _, c in ipairs(TableSetup.activeSeats()) do
    local slots = {}
    for i = 1, SCRY_COLS do
      local id = c .. "_" .. i
      local function icon(img, choice, tip)
        return ([[
          <Panel preferredWidth="52" preferredHeight="52">
            <Image image="%s" preserveAspect="true" raycastTarget="false" />
            <Button onClick="ui_scry(%s_%s)" color="#00000000" tooltip="%s" tooltipPosition="Above" />
          </Panel>]]):format(ART_BASE .. img .. ART_VERSION, id, choice, tip)
      end
      table.insert(slots, ([[
      <VerticalLayout id="scrySlot_%s" active="false" preferredWidth="210" spacing="6" childForceExpandHeight="false" childAlignment="UpperCenter">
        <HorizontalLayout spacing="40" preferredHeight="52" childForceExpandWidth="false" childAlignment="MiddleCenter">]]
        .. icon("ui/arrow_up.png", "top", "Scry: keep on top")
        .. icon("ui/arrow_down.png", "bottom", "Scry: put on the bottom")
        .. [[
        </HorizontalLayout>
        <Panel preferredHeight="280" preferredWidth="200">
          <Text id="scryName_%s" fontSize="13" color="#E6F1FF">-</Text>
          <Image id="scryImg_%s" preserveAspect="true" raycastTarget="false" />
        </Panel>
        <Text id="scryChoice_%s" fontSize="13" fontStyle="Bold" color="#5AF0FF" preferredHeight="18">CHOOSE</Text>
        <HorizontalLayout spacing="6" preferredHeight="34">
          <Button onClick="ui_scry(%s_top)" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold" fontSize="13" tooltip="Surveil: keep on top">TOP</Button>
          <Button onClick="ui_scry(%s_grave)" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold" fontSize="13" tooltip="Surveil: put into your graveyard">GRAVEYARD</Button>
        </HorizontalLayout>
      </VerticalLayout>]]):format(id, id, id, id, id, id))
    end
    table.insert(parts, ([[
<Panel id="scry_%s" visibility="%s" active="false"
       rectAlignment="MiddleCenter" offsetXY="0 40" width="250" height="500"
       color="#0B0F17F5" outline="#5AF0FF" outlineSize="2 2"
       allowDragging="true" returnToOriginalPositionWhenReleased="false">
  <VerticalLayout padding="14 14 10 12" spacing="8" childForceExpandHeight="false">
    <HorizontalLayout preferredHeight="26" childForceExpandWidth="false">
      <Text id="scryTitle_%s" fontSize="17" fontStyle="Bold" color="#5AF0FF" alignment="MiddleLeft" flexibleWidth="1">SCRY / SURVEIL 1</Text>
      <Button onClick="ui_scry(%s_0_cancel)" preferredWidth="30" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold"
              tooltip="Cancel: leave the cards where they are">X</Button>
    </HorizontalLayout>
    <HorizontalLayout preferredHeight="22" spacing="8" childForceExpandWidth="false">
      <Text fontSize="12" color="#8B98A9" alignment="MiddleLeft" flexibleWidth="1">Click SCRY again to look at one more card</Text>
      <Button id="scryPrev_%s" onClick="ui_scry(%s_0_prev)" preferredWidth="34" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold" tooltip="Previous cards">&lt;</Button>
      <Text id="scryPage_%s" preferredWidth="96" fontSize="12" fontStyle="Bold" color="#E6F1FF">1-6 OF 6</Text>
      <Button id="scryNext_%s" onClick="ui_scry(%s_0_next)" preferredWidth="34" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold" tooltip="More cards">&gt;</Button>
    </HorizontalLayout>
    <GridLayout id="scryGrid_%s" cellSize="210 ]] .. SCRY_CELL_H .. [[" spacing="12 10" constraint="FixedColumnCount"
                constraintCount="]] .. SCRY_COLS .. [[" childAlignment="UpperLeft" preferredHeight="]] .. SCRY_CELL_H .. [[">]]
      .. table.concat(slots) .. [[
    </GridLayout>
  </VerticalLayout>
</Panel>
]]):format(c, c, c, c, c, c, c, c, c, c))
    table.insert(parts, Actions.discardXml(c))
  end
  return table.concat(parts)
end

---------------------------------------------------------------------------
-- Discard to 7 (cleanup step): a private panel showing the hand; pick the
-- extra cards, then Confirm. "No maximum hand size" skips it.
---------------------------------------------------------------------------

local MAX_HAND = 7
local MAX_DISCARD_SLOTS = 16
local discard = {}   -- [color] = { need, order = { {guid,name,face} }, picks = { [guid]=true }, onDone }

function Actions.discardXml(c)
  local slots = {}
  for i = 1, MAX_DISCARD_SLOTS do
    local id = c .. "_" .. i
    table.insert(slots, ([[
<Panel id="dSlot_%s" active="false" color="#1B2333">
  <Text id="dName_%s" fontSize="11" color="#E6F1FF">-</Text>
  <Image id="dImg_%s" preserveAspect="true" raycastTarget="false" />
  <Panel id="dMark_%s" active="false" color="#DB545440" outline="#DB5454" outlineSize="4 4" raycastTarget="false">
    <Panel height="24" rectAlignment="LowerCenter" color="#DB5454" raycastTarget="false">
      <Text id="dMarkT_%s" fontSize="12" fontStyle="Bold" color="#1A0606">DISCARD</Text>
    </Panel>
  </Panel>
  <Button onClick="ui_discardPick(%s)" color="#00000000" />
</Panel>]]):format(id, id, id, id, id, id))
  end
  return ([[
<Panel id="discard_%s" visibility="%s" active="false" rectAlignment="LowerCenter" offsetXY="0 230" width="800" height="330"
       color="#0B0F17F5" outline="#DB5454" outlineSize="2 2" allowDragging="true" returnToOriginalPositionWhenReleased="false">
  <VerticalLayout padding="16 16 12 12" spacing="8" childForceExpandHeight="false">
    <Text id="dTitle_%s" fontSize="18" fontStyle="Bold" color="#DB5454" alignment="MiddleLeft" preferredHeight="24">CLEANUP · DISCARD TO 7</Text>
    <Text id="dText_%s" fontSize="14" color="#E6F1FF" alignment="MiddleLeft" preferredHeight="20">Pick cards to discard.</Text>
    <GridLayout cellSize="92 128" spacing="6 6" constraint="FixedColumnCount" constraintCount="8" childAlignment="UpperCenter" preferredHeight="262">]]
    .. table.concat(slots) .. [[</GridLayout>
    <HorizontalLayout spacing="10" preferredHeight="40">
      <Button id="dConfirm_%s" onClick="ui_discardConfirm(%s)" color="#DB5454" textColor="#1A0606" fontStyle="Bold">DISCARD</Button>
      <Button id="dSkip_%s" onClick="ui_discardSkip(%s)" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold"
              tooltip="You have no maximum hand size (Reliquary Tower, Thought Vessel...)">NO MAXIMUM HAND SIZE</Button>
    </HorizontalLayout>
  </VerticalLayout>
</Panel>
]]):format(c, c, c, c, c, c, c, c)
end

local function handCards(color)
  local out = {}
  for _, obj in ipairs(Player[color].getHandObjects() or {}) do
    if obj.type == "Card" then
      table.insert(out, obj)
    end
  end
  return out
end

-- Discard the whole hand (Miss Highwater): every card to the graveyard.
function Actions.discardHand(color, reason)
  local hand = handCards(color)
  local s = TableSetup.seat(color)
  local names = {}
  for i, card in ipairs(hand) do
    table.insert(names, card.getName())
    card.setPosition(TableSetup.slot(color, "graveyard", 2 + i * 0.3))
    card.setRotation({ 0, s.yaw, 0 })
    Library.toGraveyard(color, card)
  end
  log(color .. " discards their hand (" .. #hand .. " card" .. (#hand == 1 and "" or "s") .. (reason and (", " .. reason) or "") .. ")")
  return #hand
end

-- Discard cards at random from a hand (Gamble).
function Actions.discardRandom(color, n, reason)
  local hand = handCards(color)
  local s = TableSetup.seat(color)
  local names = {}
  for i = 1, n do
    if #hand == 0 then
      break
    end
    local card = table.remove(hand, math.random(#hand))
    table.insert(names, card.getName())
    card.setPosition(TableSetup.slot(color, "graveyard", 2 + i * 0.3))
    card.setRotation({ 0, s.yaw, 0 })
    Library.toGraveyard(color, card)
  end
  if #names == 0 then
    log(color .. " has no card to discard at random" .. (reason and (" (" .. reason .. ")") or "") .. ".")
  else
    log(color .. " discards " .. table.concat(names, ", ") .. " at random" .. (reason and (" (" .. reason .. ")") or "") .. ".")
  end
  return #names
end

local function renderDiscard(color)
  local st = discard[color]
  if st == nil then
    UI.setAttribute("discard_" .. color, "active", "false")
    return
  end
  local picked = 0
  for _ in pairs(st.picks) do picked = picked + 1 end
  UI.setAttribute("discard_" .. color, "active", "true")
  local rows = math.ceil(math.min(#st.order, MAX_DISCARD_SLOTS) / 8)
  UI.setAttribute("discard_" .. color, "height", 140 + rows * 134)
  -- Title and buttons say what this panel is for: cleanup discard, an effect's discard, or Sylvan Library.
  local forced, top = st.forced, st.dest == "top"
  if st.owner then
    -- Thoughtseize and friends: you look at someone else's hand and choose the card they discard.
    UI.setValue("dTitle_" .. color, string.upper(tostring(st.reason or "EFFECT")) .. " · " .. string.upper(st.owner) .. "'S HAND")
    UI.setValue("dConfirm_" .. color, "THEY DISCARD IT")
    UI.setAttribute("dSkip_" .. color, "active", "false")
    UI.setValue("dText_" .. color, "You see " .. st.owner .. "'s hand. Choose " .. (st.hint or "a card") .. ", then confirm.   "
      .. picked .. " / " .. st.need)
  else
  UI.setValue("dTitle_" .. color, top and (string.upper(tostring(st.reason or "EFFECT")) .. " · PUT ON TOP OF YOUR LIBRARY")
    or (forced and (string.upper(tostring(st.reason or "EFFECT")) .. " · DISCARD") or "CLEANUP · DISCARD TO 7"))
  UI.setValue("dConfirm_" .. color, top and "PUT ON TOP" or "DISCARD")
  UI.setAttribute("dSkip_" .. color, "active", forced and "false" or "true")
  UI.setValue("dText_" .. color, "You have " .. #st.order .. " cards: pick " .. st.need .. (st.dest == "top" and " to put on top of your library.   " or " to discard.   ")
    .. picked .. " / " .. st.need)
  end
  for i = 1, MAX_DISCARD_SLOTS do
    local id = color .. "_" .. i
    local e = st.order[i]
    if e then
      UI.setAttribute("dSlot_" .. id, "active", "true")
      UI.setValue("dName_" .. id, e.name)
      UI.setAttribute("dImg_" .. id, "image", e.face or "")
      UI.setAttribute("dMark_" .. id, "active", st.picks[e.guid] and "true" or "false")
      UI.setValue("dMarkT_" .. id, top and "ON TOP" or "DISCARD")
    else
      UI.setAttribute("dSlot_" .. id, "active", "false")
    end
  end
end

-- Called by the turn engine in cleanup. onDone runs when the hand is legal.
-- Is seat c still choosing cards to discard down to 7?
function Actions.discardPending(c)
  return discard[c] ~= nil
end

function Actions.cleanupDiscard(color, onDone)
  local hand = handCards(color)
  local need = #hand - MAX_HAND
  if need <= 0 or (GameState.solo() and not Player[color].seated) then
    onDone()
    return
  end
  -- Planes: Stairs to Infinity, The Lux Foundation Library ("Players have no maximum hand size").
  local noMax = Statics and Statics.planeSays and Statics.planeSays("players have no maximum hand size")
  if not noMax and PlaneFx and PlaneFx.noMaxHand and PlaneFx.noMaxHand(color) then
    noMax = "Undercity Reaches"
  end
  if noMax then
    log(color .. " keeps " .. #hand .. " cards (" .. noMax .. ": no maximum hand size)")
    onDone()
    return
  end
  local order = {}
  for _, card in ipairs(hand) do
    local custom = card.getCustomObject()
    table.insert(order, { guid = card.getGUID(), name = card.getName(), face = custom and custom.face or nil })
  end
  discard[color] = { need = need, order = order, picks = {}, onDone = onDone }
  broadcastToAll(color .. " has " .. #hand .. " cards and must discard " .. need .. ".", WARN)
  renderDiscard(color)
end

-- Forced discard from an effect ("that player discards a card"): the player
-- picks which cards in a panel only they see. A hand no bigger than the
-- number goes entirely.
-- Hand cards to the top of the library, one after another (each is a rebuild).
local function cardsToTop(color, cards, onDone)
  local i = 0
  local function nxt()
    i = i + 1
    local c = cards[i]
    if c == nil then
      if onDone then onDone() end
      return
    end
    Library.putAt(color, c, 0, function() nxt() end)
  end
  nxt()
end

function Actions.forceDiscard(color, n, reason, onDone, dest)
  local hand = handCards(color)
  local need = math.min(n, #hand)
  if need <= 0 then
    log(color .. " has no cards to discard" .. (reason and (" (" .. reason .. ")") or ""))
    if onDone then onDone() end
    return
  end
  local solo = GameState.solo() and not Player[color].seated
  if dest == "top" and (need == #hand) then
    local cs = {}
    for i = 1, need do cs[i] = hand[i] end
    log(color .. " puts " .. need .. " card" .. (need == 1 and "" or "s") .. " from their hand on top of their library" .. (reason and (" (" .. reason .. ")") or ""))
    cardsToTop(color, cs, onDone)
    return
  end
  if need == #hand or solo then
    local s = TableSetup.seat(color)
    local names = {}
    for i = 1, need do
      local card = hand[i]
      table.insert(names, card.getName())
      card.setPosition(TableSetup.slot(color, "graveyard", 2 + i * 0.3))
      card.setRotation({ 0, s.yaw, 0 })
      Library.toGraveyard(color, card)
    end
    log(color .. " discards " .. table.concat(names, ", ") .. (reason and (" (" .. reason .. ")") or ""))
    if onDone then onDone() end
    return
  end
  local order = {}
  for _, card in ipairs(hand) do
    local custom = card.getCustomObject()
    table.insert(order, { guid = card.getGUID(), name = card.getName(), face = custom and custom.face or nil })
  end
  discard[color] = { need = need, order = order, picks = {}, onDone = onDone, forced = true, reason = reason, dest = dest }
  broadcastToAll(color .. (dest == "top" and " must put " or " must discard ") .. need .. " card" .. (need == 1 and "" or "s") .. (dest == "top" and " on top of their library" or "")
    .. (reason and (" (" .. reason .. ")") or "") .. ".", WARN)
  renderDiscard(color)
end

-- Thoughtseize, Inquisition of Kozilek, Duress...: `chooser` looks at `owner`'s hand and picks the card
-- that is discarded. pred(data) says which cards are legal (data = the card's rules data). The panel
-- shows the whole hand; only legal cards can be picked.
function Actions.chooseFromHand(chooser, owner, reason, pred, hint, onDone)
  local hand = handCards(owner)
  if #hand == 0 then
    printToAll("MTG > " .. owner .. " has no cards in hand (" .. tostring(reason) .. ").", { 0.8, 0.8, 0.8 })
    if onDone then onDone() end
    return
  end
  local order, legal, first = {}, {}, nil
  for _, card in ipairs(hand) do
    local d = {}
    pcall(function() d = JSON.decode(card.getGMNotes()) or {} end)
    local custom = card.getCustomObject()
    table.insert(order, { guid = card.getGUID(), name = card.getName(), face = custom and custom.face or nil })
    if pred(d) then
      legal[card.getGUID()] = true
      first = first or card
    end
  end
  if first == nil then
    printToAll("MTG > " .. chooser .. " looks at " .. owner .. "'s hand (" .. table.concat((function()
      local n = {}
      for _, e in ipairs(order) do table.insert(n, e.name) end
      return n
    end)(), ", ") .. "): nothing to take (" .. tostring(reason) .. ").", { 0.35, 0.95, 1 })
    if onDone then onDone() end
    return
  end
  local function discardOne(card)
    local s = TableSetup.seat(owner)
    card.setPosition(TableSetup.slot(owner, "graveyard", 2.3))
    card.setRotation({ 0, s.yaw, 0 })
    Library.toGraveyard(owner, card)
    log(chooser .. " makes " .. owner .. " discard " .. card.getName() .. " (" .. tostring(reason) .. ")")
  end
  if GameState.solo() and not Player[chooser].seated then
    discardOne(first)
    if onDone then onDone() end
    return
  end
  discard[chooser] = { need = 1, order = order, picks = {}, onDone = onDone, forced = true, reason = reason,
    owner = owner, legal = legal, hint = hint, discardOne = discardOne }
  broadcastToAll(chooser .. " looks at " .. owner .. "'s hand (" .. tostring(reason) .. ").", { 0.35, 0.95, 1 })
  renderDiscard(chooser)
end

local function finishDiscard(color)
  local st = discard[color]
  discard[color] = nil
  renderDiscard(color)
  for _, e in ipairs(st.order) do
    local card = getObjectFromGUID(e.guid)
    if card then card.highlightOff() end
  end
  if st.onDone then st.onDone() end
end

function ui_discardPick(player, arg)
  local color, i = tostring(arg):match("^(%a+)_(%d+)$")
  local st = color and discard[color]
  if st == nil or player.color ~= color then
    return
  end
  local e = st.order[tonumber(i)]
  if e == nil then
    return
  end
  if st.legal and not st.legal[e.guid] then
    broadcastToColor(e.name .. " isn't a legal choice: choose " .. tostring(st.hint or "another card") .. ".", color, WARN)
    return
  end
  local picked = 0
  for _ in pairs(st.picks) do picked = picked + 1 end
  local card = getObjectFromGUID(e.guid)
  if st.picks[e.guid] then
    st.picks[e.guid] = nil
    if card then card.highlightOff() end
  elseif picked < st.need then
    st.picks[e.guid] = true
    if card then card.highlightOn({ 0.86, 0.33, 0.33 }) end
  else
    broadcastToColor("You've picked " .. picked .. ". Click a picked card to un-pick it.", color, WARN)
    return
  end
  renderDiscard(color)
end

function ui_discardConfirm(player, color)
  local st = discard[color]
  if st == nil or player.color ~= color then
    return
  end
  local chosen = {}
  for _, e in ipairs(st.order) do
    if st.picks[e.guid] then
      table.insert(chosen, getObjectFromGUID(e.guid))
    end
  end
  if #chosen ~= st.need then
    broadcastToColor("Pick exactly " .. st.need .. " card" .. (st.need == 1 and "" or "s") .. " first.", color, WARN)
    return
  end
  if st.owner then
    for _, card in ipairs(chosen) do
      card.highlightOff()
      st.discardOne(card)
    end
    finishDiscard(color)
    return
  end
  local s = TableSetup.seat(color)
  if st.dest == "top" then
    for _, card in ipairs(chosen) do card.highlightOff() end
    log(color .. " puts " .. #chosen .. " card" .. (#chosen == 1 and "" or "s") .. " from their hand on top of their library (" .. tostring(st.reason) .. ")")
    local cb = st.onDone
    discard[color] = nil
    renderDiscard(color)
    cardsToTop(color, chosen, cb)
    return
  end
  local names = {}
  for i, card in ipairs(chosen) do
    table.insert(names, card.getName())
    card.highlightOff()
    card.setPosition(TableSetup.slot(color, "graveyard", 2 + i * 0.3))
    card.setRotation({ 0, s.yaw, 0 })
    Library.toGraveyard(color, card)
  end
  log(color .. " discards " .. table.concat(names, ", ") .. " (" .. tostring(st.reason or "cleanup") .. ")")
  finishDiscard(color)
end

function ui_discardSkip(player, color)
  if discard[color] == nil or player.color ~= color then
    return
  end
  if discard[color].forced then
    broadcastToColor("You have to discard: pick the card(s), then confirm.", color, WARN)
    return
  end
  log(color .. " keeps " .. #discard[color].order .. " cards (no maximum hand size)")
  finishDiscard(color)
end

-- Something waiting for this player's scry to finish (Preordain's draw). Runs once the cards are
-- arranged, or when the viewer is cancelled; right away if no scry is open.
local scryThen = {}
function Actions.afterScry(color, fn)
  scryThen[color] = scryThen[color] or {}
  table.insert(scryThen[color], fn)
  -- The scry viewer may still be opening (it joins the library first): check a moment later.
  Wait.time(function()
    if scry[color] == nil and scryThen[color] and #scryThen[color] > 0 then
      local list = scryThen[color]
      scryThen[color] = nil
      for _, f in ipairs(list) do
        pcall(f)
      end
    end
  end, 2)
end
local function runAfterScry(color)
  local list = scryThen[color]
  scryThen[color] = nil
  for _, f in ipairs(list or {}) do
    pcall(f)
  end
end

local function closeScry(color)
  scry[color] = nil
  UI.setAttribute("scry_" .. color, "active", "false")
end

local function pages(st)
  return math.max(1, math.ceil(st.count / SCRY_COLS))
end

local function renderScry(color)
  local st = scry[color]
  if st == nil then
    return
  end
  st.page = math.max(1, math.min(st.page or 1, pages(st)))
  local first = (st.page - 1) * SCRY_COLS          -- cards before this page
  local shown = math.min(SCRY_COLS, st.count - first)
  local cols = math.min(st.count, SCRY_COLS)
  UI.setAttribute("scry_" .. color, "active", "true")
  UI.setAttribute("scry_" .. color, "width", math.max(470, 30 + cols * 222))
  UI.setAttribute("scry_" .. color, "height", 104 + SCRY_CELL_H)
  UI.setValue("scryTitle_" .. color, "SCRY / SURVEIL " .. st.count)
  local paged = st.count > SCRY_COLS
  for _, part in ipairs({ "scryPrev_", "scryPage_", "scryNext_" }) do
    UI.setAttribute(part .. color, "active", paged and "true" or "false")
  end
  UI.setValue("scryPage_" .. color, (first + 1) .. "-" .. (first + shown) .. " OF " .. st.count)
  for s = 1, SCRY_COLS do
    local id = color .. "_" .. s
    local i = first + s
    if i <= st.count then
      local card = Library.peek(color, i - 1)
      UI.setAttribute("scrySlot_" .. id, "active", "true")
      UI.setValue("scryName_" .. id, card and card.name or "-")
      UI.setAttribute("scryImg_" .. id, "image", card and card.face or "")
      local ch = st.choices[i]
      UI.setValue("scryChoice_" .. id, (i .. ". ") .. (ch and CHOICE_TEXT[ch] or "CHOOSE"))
      UI.setAttribute("scryChoice_" .. id, "color", ch and "#2FBF71" or "#5AF0FF")
    else
      UI.setAttribute("scrySlot_" .. id, "active", "false")
    end
  end
end

-- SCRY tile clicked: open with the top card, or add the next card.
function Actions.openScry(color)
  if scry[color] == nil and Library.find(color) and Library.count(color) > 0 then
    -- Join any card left on top of the library into it first, so the viewer
    -- shows the real top card.
    local ready = false
    Library.consolidate(color, function() ready = true end)
    if not ready then
      Wait.condition(function() Actions.openScry(color) end, function() return ready end, 5)
      return
    end
  end
  local total = Library.count(color)
  local st = scry[color]
  if st == nil then
    if total == 0 then
      broadcastToColor("Your library is empty.", color, WARN)
      return
    end
    scry[color] = { choices = {}, count = 1, page = 1 }
  elseif st.count >= math.min(MAX_SCRY, total) then
    broadcastToColor(st.count >= total and "That's every card in your library."
      or ("The viewer holds up to " .. MAX_SCRY .. " cards at once: choose for these, then scry again."), color, WARN)
    return
  else
    st.count = st.count + 1
    st.page = pages(st)   -- show the page with the new card
  end
  renderScry(color)
end

local function resolveScry(color)
  local st = scry[color]
  local counts = { top = 0, bottom = 0, grave = 0 }
  for i = 1, st.count do
    counts[st.choices[i]] = counts[st.choices[i]] + 1
  end
  local choices = {}
  for i = 1, st.count do
    choices[i] = st.choices[i]
  end
  closeScry(color)
  Library.arrangeTop(color, choices, function()
    local bits = {}
    if counts.top > 0 then table.insert(bits, counts.top .. " on top") end
    if counts.bottom > 0 then table.insert(bits, counts.bottom .. " on the bottom") end
    if counts.grave > 0 then table.insert(bits, counts.grave .. " into the graveyard") end
    log(color .. " looked at " .. #choices .. " card" .. (#choices == 1 and "" or "s") .. ": " .. table.concat(bits, ", "))
    Wait.time(function() runAfterScry(color) end, 0.8)
  end)
end

-- Viewer buttons: "<Color>_<slot>_<choice>".
function ui_scry(player, arg)
  local color, slot, choice = tostring(arg):match("^(%a+)_(%d+)_(%a+)$")
  if color == nil or player.color ~= color or scry[color] == nil then
    return
  end
  if choice == "cancel" then
    closeScry(color)
    runAfterScry(color)
    return
  end
  local st = scry[color]
  if choice == "prev" or choice == "next" then
    st.page = (st.page or 1) + (choice == "next" and 1 or -1)
    renderScry(color)
    return
  end
  -- Buttons are per slot on the page; turn that into the card's position.
  local i = ((st.page or 1) - 1) * SCRY_COLS + tonumber(slot)
  if i < 1 or i > st.count then
    return
  end
  st.choices[i] = choice
  -- Every card on this page chosen: go to the first page that still needs one.
  local pageDone = true
  local first = ((st.page or 1) - 1) * SCRY_COLS
  for k = first + 1, math.min(first + SCRY_COLS, st.count) do
    if st.choices[k] == nil then
      pageDone = false
    end
  end
  for k = 1, st.count do
    if st.choices[k] == nil then
      if pageDone then
        st.page = math.ceil(k / SCRY_COLS)
      end
      renderScry(color)
      return
    end
  end
  resolveScry(color)
end

---------------------------------------------------------------------------
-- Tiles
---------------------------------------------------------------------------

local function renderTile(color, a)
  local guid = tiles()[color .. "|" .. a.name]
  local tile = guid and getObjectFromGUID(guid)
  if tile == nil then
    return
  end
  tile = Trackers.canvas(tile)
  local fn = "act_" .. color .. "_" .. a.name
  _G[fn] = function(obj, playerColor, alt)
    if not mine(color, playerColor) then
      return
    end
    if a.name == "draw" then
      Actions.draw(color, alt and 3 or 1)
    elseif a.name == "mill" then
      Actions.mill(color, alt and 3 or 1)
    elseif a.name == "exile" then
      -- "Exile the top card", "exile cards until you exile a nonland card" (cascade-like effects, Light Up the Stage...).
      Library.exileUntilNonland(color, not alt, function(found, exiled)
        local names = {}
        for _, c in ipairs(exiled or {}) do
          table.insert(names, c.getName())
        end
        if #names == 0 then
          log(color .. "'s library is empty: nothing to exile.")
        else
          log(color .. " exiles " .. table.concat(names, ", ") .. " from the top of their library"
            .. ((alt and found) and (" (first nonland: " .. found.getName() .. ")") or "") .. ".")
        end
      end)
    elseif a.name == "scry" then
      Actions.openScry(color)
    elseif a.name == "untap" then
      Actions.untapAll(color)
    elseif a.name == "tokens" then
      Tokens.toggle(color)
    elseif a.name == "next" then
      Turns.next(color)
    elseif a.name == "endturn" then
      Turns.endTurn(color)
    elseif a.name == "endstep" then
      Turns.toEndStep(color)
    end
  end
  -- One invisible button over the whole tile: the click area + tooltip.
  Trackers.tileButton(tile, { label = "", click_function = fn, tooltip = a.tip,
    width = 1460, height = 2060, color = { 0, 0, 0, 0 }, hover_color = { 1, 1, 1, 0.08 },
    press_color = { 1, 1, 1, 0.18 } }, 0, 0)
end

-- The console strip on the table edge (replaces the screen buttons at the top left; decks are imported
-- with the importer spots on the table).
local CONSOLE = {
  { key = "start", label = "START GAME", tip = "START GAME\nOpen the start / new game panel", fn = "ui_toggleStart" },
  { key = "turnopts", label = "TURN OPTIONS", tip = "TURN OPTIONS\nExtra turn, extra combat, skip a step, flip the table...", fn = "ui_turnOpts" },
  { key = "dice", label = "ROLL DICE", tip = "ROLL DICE\nOpen the dice roller (only you see it)", fn = "ui_diceToggle" },
  { key = "rules", label = "RULES", tip = "RULES\nThe Commander rules book (only you see it)", fn = "ui_rulesOpen" },
  { key = "bug", label = "BUG", tip = "BUG\nReport a bug to the table's maker (with the game's logs)", fn = "ui_bugOpen" },
}
local CONSOLE_RGB = { White = { 0.85, 0.88, 0.95 }, Red = { 1, 0.45, 0.5 }, Green = { 0.45, 1, 0.6 }, Blue = { 0.5, 0.75, 1 } }

local function consoleTiles()
  GameState.data.table = GameState.data.table or {}
  GameState.data.table.consoleTiles = GameState.data.table.consoleTiles or {}
  return GameState.data.table.consoleTiles
end

local function renderConsole(color)
  local guid = consoleTiles()[color]
  local tile = guid and getObjectFromGUID(guid)
  if tile == nil then
    return
  end
  tile = Trackers.canvas(tile)
  for i, c in ipairs(CONSOLE) do
    local fn = "console_" .. c.key
    _G[fn] = function(obj, playerColor)
      local f = _G[c.fn]
      local p = Player[playerColor]
      if f and p then
        f(p)
      end
    end
    -- Left to right as the seat's player sees it (negative x is their left).
    -- One cell each, left to right (tools/make_console_art.py draws the same number of cells).
    local n = #CONSOLE
    Trackers.tileButton(tile, { label = c.label, click_function = fn, tooltip = c.tip,
      width = math.floor(11 / n * 470), height = 820, font_size = n > 4 and 160 or (n > 3 and 185 or 230), font_color = CONSOLE_RGB[color] or { 1, 1, 1 },
      color = { 0, 0, 0, 0 }, hover_color = { 1, 1, 1, 0.1 }, press_color = { 1, 1, 1, 0.2 } }, (i - (n + 1) / 2) * 11 / n, 0)
  end
end

function Actions.ensureConsole()
  local wanted = {}
  for _, color in ipairs(TableSetup.activeSeats()) do
    table.insert(wanted, { key = color, color = color, region = "console", name = "Console (" .. color .. ")",
      url = ART_BASE .. "ui/console_" .. color .. ".png?v=4", width = 11,
      draw = function() renderConsole(color) end })
  end
  Trackers.syncTiles("ConsoleTile", { { registry = consoleTiles(), wanted = wanted } })
end

-- The old screen buttons (top left): hidden while the console strips are on the table. "!screenbuttons"
-- shows / hides them again.
function Actions.setScreenButtons(on)
  GameState.data.screenButtons = on and true or false
  for _, id in ipairs({ "importToggle", "startToggle", "turnOptsToggle", "diceToggle" }) do
    pcall(function() UI.setAttribute(id, "active", on and "true" or "false") end)
  end
end

function Actions.ensure()
  local wanted = {}
  for _, color in ipairs(TableSetup.activeSeats()) do
    for _, a in ipairs(ACTIONS) do
      table.insert(wanted, { key = color .. "|" .. a.name, color = color, region = "act_" .. a.name,
        name = a.label .. " (" .. color .. ")",
        url = ART_BASE .. "mats/action_" .. a.name .. "_" .. color .. ".png" .. ART_VERSION,
        width = COLUMN[a.name] and COLUMN_W or TILE_W,
        draw = function() renderTile(color, a) end })
    end
  end
  Trackers.syncTiles("ActionTile", { { registry = tiles(), wanted = wanted } })
  pcall(Actions.ensureConsole)
  Wait.time(function() Actions.setScreenButtons(GameState.data.screenButtons == true) end, 1.5)
end

-- Hover text on the tile object itself too (shown by TTS when hovering).
Actions.TIPS = ACTIONS
