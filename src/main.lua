--[[
  main.lua
  Global entry point: load/save the game state, build the UI, dev test commands.

  Global.-1.lua only needs one line:
    require("src/main")
  This file loads every other module, so adding a module never means
  editing Global.-1.lua.

  Chat commands (type in TTS chat):
    !state       print the current game state
    !testparse   run the deck parser on a built-in sample list
    !testimport  import the sample list to your seat (needs a seat color)
    !cardinfo    print the image links of the card under your mouse
    !view        point your camera at your seat
    !seats       print the script version and every seat's hand zone
    !moves       toggle printing every card move between areas
    !where       show which zones the card under your mouse is in
    !hover       show what is under your mouse (for alt-zoom problems)
    !zones       count the cards tracked in each of your areas
    !fire <color> [roar|woosh]  set the turn fires to a colour by hand (Purple, White, Red, Green, Blue)
    !firevolume off|low|medium|high  the fireplace crackle for the whole table (also in TURN OPTIONS)
    !concede     leave the game (asks first; your cards go into a bag at your seat)
    !errors         list the last script errors (copy them and send them over)
    !byhandclear    empty the "MTG By Hand" Notebook tab
    !unstick        clear stuck pop-ups / search panels / triggers (!unstick stack also empties the stack)
    !seat <Color>   take a free seat (after a disconnect); !resync refreshes your panels
    !stack on/off   token piles: identical plain tokens share one card (xN badge); !stack merge / !stack unstack
    !perf watch  counts what the script does for 15 seconds (send me the line if it lags)
    !perf        how heavy the table is right now (objects, buttons, how long the board scan takes)
    !zzz on/off  animate the summoning-sickness badge (off by default: it costs speed)
    !counters    show the counters stored on the card under your mouse
    !trackers    list the tracker tiles on the table and their buttons
    !next        next step (active player; same as the NEXT STEP button)
    !endturn     end your turn (active player)
    !layout 4    four players, one per side (White, Red, Green, Blue)
    !layout 3    three players on three sides (White, Red, Green; the east side stays open)
    !layout 2    two players facing each other (White, Green)
    !layout 2hg  Two-Headed Giant: White + Red vs Green + Blue, two seats per side, 60 shared life per team
    !search      search your library by name, type or rules text
    !triggers off / on   turn trigger detection off / on
    !order off / on      stop / start asking you to order simultaneous triggers
    !triggers flush      put any trigger that is stuck waiting onto the stack
    !auto off / on       turn auto-resolving of simple effects off / on
    !triggers card       show the triggers read on the card under your mouse
    !triggers audit      list trigger text on the battlefield the table can't watch for
    !triggers forge off / on   read triggers from rules text only / prefer Forge's card data
    !effects forge off / on    read effects from rules text only / use Forge's card data too
    !hand                hand protection: !hand allow <Color>, !hand lock, !hand off / on (host)
    !solo on / off       solo test mode: one person plays every seat
    !attraction  open an Attraction (top of your Attraction deck)
    !visit       roll to visit your Attractions now
    !import reset        clear a stuck "import already running" state
    !import fresh <link> import, downloading every card again (skips the deck cache)
    !relay               show the card relay and check it's answering
    !relay <host>        use another relay (e.g. mtg-relay.yourname.workers.dev); !relay default goes back
    !cache / !cache clear  list / empty the decks saved at this table for offline re-imports
    !credits             the fan-content notice and credits
    !counter <name> [n]  named counters (corruption, oil, shield...) on the card under your pointer; negative takes off
    !bug <what happened> send a bug report (with the logs) to the table's maker; BUG on the console opens the panel
    !import <link>       import an Archidekt / Moxfield link to your seat
    !import Red <link>   import an Archidekt / Moxfield link (or list) to a seat
    !flip / !unflip   flip the table (just for fun) / put it back
    !forcepass   stop waiting on a player who isn't answering
    !afk 45 / off   priority pop-ups pass by themselves after this many seconds (default 60)
    !walker      show the loyalty abilities read on the planeswalker under your mouse
    !log         snapshot every player and save the game log to the Notebook
    !logclear    start a fresh game log
    !rebuild     remove and respawn every table tile (if one looks wrong)
    !reset       wipe the game state back to a fresh Commander game
--]]

-- Load order matters: later modules use the earlier ones.
require("src/gamestate")
require("src/events")
require("src/table")
require("src/zones")
require("src/counters")
require("src/library")
require("src/trackers")
require("src/actions")
require("src/turns")
require("src/deckparser")
require("src/importer")
require("src/archidekt")
require("src/game")
require("src/dice")
require("src/mana")
require("src/libsearch")
require("src/gamelog")
require("src/stack")
require("src/forge_triggers_data")
require("src/forge_effects_data")
require("src/forge_statics_data")
require("src/triggers")
require("src/combat")
require("src/equip")
require("src/ring")
require("src/walkers")
require("src/effects")
require("src/attractions")
require("src/statics")
require("src/soulbond")
require("src/pile")
require("src/faces")
require("src/flip")
require("src/fires")
require("src/token_data")
require("src/tokens")
require("src/ui")
require("src/importcards")
require("src/music_tracks")
require("src/music")
require("src/planechase_data")
require("src/planechase")
require("src/planefx")
require("src/cardwatch")
require("src/saga")
require("src/leave")
require("src/rulebook")
require("src/bugreport")
require("src/guard")
require("src/cardfixes")
Pile.install()

local SAMPLE_DECK = [[
Commander
1 Atraxa, Praetors' Voice *F*

Deck
1x Sol Ring
1 Arcane Signet
1 Swords to Plowshares [Removal]
1 Takenuma, Abandoned Mire (NEO)
1 Delver of Secrets // Insectile Aberration
30 Forest
1 Sol Ring

Sideboard
1 Lightning Bolt
]]

-- Bump this whenever the scripts change, so it's obvious which version TTS runs.
SCRIPT_VERSION = "3.04 (locked hands, RESOLVE ALL asks once, table flip comes back, less lag, deathtouch counters, 7 card fixes)"

function onLoad(saved)
  GameLog.setup()
  Guard.install()
  print("MTG > Scripts loaded: version " .. SCRIPT_VERSION)
  local restored = GameState.restore(saved)
  if restored then
    print("MTG > Game state restored.")
  else
    print("MTG > New Commander game state created.")
  end
  TableSetup.ensure()
  Trackers.ensureTableDisplay()
  Actions.ensure()
  Turns.ensureStrips()
  ImportCards.ensure()
  Planechase.ensure()
  ManaChips.ensure()
  Stack.ensure()
  TableSetup.applyBackground()
  for _, obj in ipairs(getObjects()) do
    LibSearch.addMenu(obj)
  end
  TableUI.build()
  Counters.registerHotkeys()
  Turns.registerHotkeys()
  Counters.setupAll()
  Counters.animate()
  -- Give the surface a moment to appear, then face everyone toward their seat.
  Wait.time(function()
    TableSetup.enforceAllSeats()
    TableSetup.lookAtAll(0.5)
    -- Players still loading the room miss the first one: again once everything has had time to arrive.
    TableSetup.lookAtAll(8)
    -- Where every card is (nothing is known after a load: landfall and "enters" would miss lands played from hand).
    pcall(Zones.seed)
    Wait.time(function() pcall(Zones.seed) end, 5)
    GameFlow.restore()
    Combat.restore()
    if Rulebook and Rulebook.CREDITS then
      printToAll(Rulebook.CREDITS, { 0.6, 0.6, 0.65 })
    end
  end, 1)
end

-- A card appeared (drawn, taken from a pile, spawned): give it its
-- counter menu (counters.lua). Wait a frame so its tags are in place.
function onObjectSpawn(obj)
  Wait.frames(function()
    if obj ~= nil and not obj.isDestroyed() and not (Faces and Faces.consumeSpawn(obj)) then
      Counters.setup(obj)
      LibSearch.addMenu(obj)
    end
  end, 1)
end

-- A card was flipped (face down / face up: faces.lua).
function onObjectRotate(obj, spin, flip, playerColor, oldSpin, oldFlip)
  if Faces then
    Faces.onRotate(obj, flip, oldFlip, playerColor)
  end
  if Pile then
    Pile.onRotate(obj, spin, oldSpin, playerColor)
  end
  if Actions and Actions.onRotate then
    Actions.onRotate(obj, spin, oldSpin, playerColor)
  end
end

-- A double-faced card changed face (faces.lua carries its data over).
function onObjectStateChange(obj, oldGuid)
  if Faces then
    Faces.onStateChange(obj, oldGuid)
  end
end

-- Someone joined the game: make sure they get their seat-only panels.
-- Who sat where (by Steam id), so someone who drops and comes back can be put back in their seat.
local function seatMemory()
  GameState.data.seatOf = GameState.data.seatOf or {}
  return GameState.data.seatOf
end

local function takenBy(color)
  local ok, p = pcall(function() return Player[color] end)
  return ok and p ~= nil and p.seated == true
end

-- Put `player` back in the seat they had, if it is free. Returns the color or nil.
local function restoreSeat(player)
  local want = seatMemory()[player.steam_id]
  if want == nil or player.color == want or not TableSetup.isActive(want) or takenBy(want) then
    return nil
  end
  local ok = pcall(function() player.changeColor(want) end)
  return ok and want or nil
end

function onPlayerConnect(player)
  Wait.time(function() TableUI.refreshVisibility() end, 1)
  -- Their camera starts where TTS puts it (inside the walls or under the floor of this table's room):
  -- point it at their seat once they've had time to load, and again a little later.
  for _, d in ipairs({ 5, 12 }) do
    Wait.time(function()
      local ok, color = pcall(function() return player.color end)
      if ok and color and TableSetup.isActive(color) then
        pcall(TableSetup.lookAtSeat, color)
      end
    end, d)
  end
  -- A fresh copy of the screen UI for everyone, so the newcomer's panels take clicks.
  TableUI.rebuildSoon(4)
  -- The stack mat put down again once they've loaded (it could float in a joining player's game).
  for _, d in ipairs({ 6, 15 }) do
    Wait.time(function() pcall(Stack.resettle) end, d)
  end
  -- A returning player lands as a spectator (Grey) and can't touch anything: sit them back down.
  Wait.time(function()
    local ok, color = pcall(function() return player.color end)
    if not ok then
      return
    end
    if color == "Grey" or color == "Black" or color == "" or color == nil then
      local back = restoreSeat(player)
      if back then
        Wait.time(function() TableSetup.lookAtSeat(back) end, 1)
        broadcastToAll("MTG > " .. tostring(player.steam_name) .. " is back: seated at " .. back
          .. " again. (Change color in the player list if you wanted a different seat.)", { 0.55, 0.9, 0.6 })
      else
        printToColor("MTG > You're a spectator. Pick a free color in the player list, or type !seat <Color> (e.g. !seat Red).",
          color or "Grey", { 1, 0.8, 0.3 })
      end
    end
    TableUI.refreshVisibility()
  end, 2.5)
end

function onPlayerDisconnect(player)
  local color = player.color
  if color and color ~= "Grey" and color ~= "Black" and color ~= "" and TableSetup.isActive(color) then
    seatMemory()[player.steam_id] = color
    broadcastToAll("MTG > " .. tostring(player.steam_name) .. " (" .. color .. ") disconnected. Their seat is kept: when they rejoin they're put back at "
      .. color .. " (or they can type !seat " .. color .. ").", { 1, 0.8, 0.3 })
  end
end

-- Someone rolled a die: the planar die is handled by planechase.lua.
function onObjectRandomize(obj, color)
  if Planechase and obj and obj.hasTag and obj.hasTag("PlanarDie") then
    Planechase.onRolled(obj, color)
  end
end

-- Card movement tracking (zones.lua).
function onObjectPickUp(color, obj)
  if Guard.onPickUp(color, obj) then
    return   -- out of someone else's hand: it goes back when let go (guard.lua)
  end
  Stack.onPickUp(color, obj)
  Zones.onPickUp(color, obj)
  if Pile then Pile.onPickUp(color, obj) end
end

function onObjectDrop(color, obj)
  if Guard.onDrop(color, obj) then
    return
  end
  Stack.onDrop(color, obj)
  Zones.onDrop(color, obj)
  Equip.onDrop(color, obj)
  ManaChips.onDrop(obj)
  if Planechase and Planechase.onDrop then
    Planechase.onDrop(color, obj)
  end
end

function onObjectEnterZone(zone, obj)
  Zones.onEnterZone(zone, obj)
end

function onObjectLeaveContainer(container, obj)
  Zones.onLeaveContainer(container, obj)
end

-- A player finished searching a library (right-click > Search): shuffle it,
-- as searching a library always ends with a shuffle.
function onObjectSearchEnd(obj, playerColor)
  -- Guarded: a deck that just changed size (a card was taken out) can throw
  -- "index out of range" from the engine; that must never block anything.
  pcall(function()
    if obj == nil or obj.isDestroyed() or obj.type ~= "Deck" then
      return
    end
    local loc = Zones.regionAt(obj.getPosition())
    if loc.region == "library" then
      obj.shuffle()
      broadcastToAll((loc.seat or "A") .. "'s library was shuffled after " .. tostring(playerColor) .. " searched it.",
        { 0.75, 0.8, 0.9 })
    end
  end)
end

-- A token never joins a library, graveyard or exile pile: when it would (dropped on the graveyard, or
-- dying in combat), it stays a loose card for a moment so "dies" triggers see it, then it's removed
-- (combat.lua Combat.tokenGone), as tokens cease to exist outside the battlefield.
function tryObjectEnterContainer(container, obj)
  local ok, res = pcall(function()
    -- Table flip in progress: nothing merges into anything (it all goes back where it was).
    if Flip and Flip.chaosOn then
      return false
    end
    if obj == nil or obj.type ~= "Card" or container == nil then
      return true
    end
    local r = Zones.regionAt(container.getPosition()).region
    -- Permanents never merge into a deck on the battlefield (Equipment dropped on a creature,
    -- an Aura, two creatures bumped together): they stay separate cards.
    if (r == "battlefield" or r == "lands") and obj.hasTag("MTGCard") then
      return false
    end
    if not obj.hasTag("Token") then
      return true
    end
    if r == "graveyard" or r == "exile" or r == "library" then
      return false
    end
    return true
  end)
  if not ok then
    return true
  end
  return res
end

function onObjectEnterContainer(container, obj)
  Zones.onEnterContainer(container, obj)
end

-- Someone sat down or switched seats: only the layout's seats are allowed;
-- otherwise face their camera toward their seat.
function onPlayerChangeColor(color)
  if color and color ~= "Grey" and color ~= "Black" and TableSetup.isActive(color) then
    local ok, p = pcall(function() return Player[color] end)
    if ok and p and p.steam_id then
      seatMemory()[p.steam_id] = color
    end
  end
  -- Seat-only panels (import etc.) for someone who just sat down, then a fresh copy of the screen UI.
  Wait.time(function() TableUI.refreshVisibility() end, 0.5)
  if color ~= "Grey" and color ~= "Black" then
    TableUI.rebuildSoon(2)
  else
    -- A spectator: point their camera at the table from above (not under the floor or outside the room).
    Wait.time(function()
      for _, p in ipairs(Player.getPlayers()) do
        if p.color == color then
          pcall(function()
            p.lookAt({ position = { x = 0, y = TableSetup.SURFACE_TOP, z = 0 }, pitch = 65, yaw = 0, distance = 70 })
          end)
        end
      end
    end, 1)
  end
  -- 2HG: whoever sits down joins their seat's team (teammates see each other's hands).
  Wait.time(function() pcall(TableSetup.applyTeams) end, 0.6)
  if color == "Grey" or color == "Black" then
    return
  end
  if TableSetup.enforceSeat(color) then
    return
  end
  Wait.time(function() TableSetup.lookAtSeat(color) end, 0.5)
end

function onSave()
  return GameState.encode()
end

local function printDeck(deck)
  print("MTG > Commanders:")
  for _, e in ipairs(deck.commanders) do
    print("   " .. DeckParser.describe(e))
  end

  print("MTG > Main deck: " .. #deck.main .. " unique cards, " .. deck.total .. " total including commanders")
  for _, e in ipairs(deck.main) do
    print("   " .. DeckParser.describe(e))
  end

  for _, msg in ipairs(deck.warnings) do
    print("WARNING > " .. msg)
  end
  for _, msg in ipairs(deck.errors) do
    print("ERROR > " .. msg)
  end
end

function onChat(message, sender)
  if Music and Music.chat(message) then
    return false
  end
  if Planechase and Planechase.chat(message, sender and sender.color) then
    return false
  end
  if Guard.chat(message, sender) then
    return false
  end

  if message == "!state" then
    print(GameState.summary())
    return false
  end

  if message == "!testparse" then
    local deck = DeckParser.parse(SAMPLE_DECK)
    DeckParser.validateCommander(deck)
    printDeck(deck)
    return false
  end

  if message == "!testimport" then
    if sender.color == "Grey" or sender.color == "Black" then
      print("MTG > Take a seat (pick a color) first.")
    else
      Importer.importDeck(sender.color, SAMPLE_DECK)
    end
    return false
  end

  if message == "!cardinfo" then
    local obj = Player[sender.color] and Player[sender.color].getHoverObject()
    if obj == nil then
      print("MTG > Hover your mouse over a card, then type !cardinfo.")
    else
      print("MTG > " .. obj.type .. ": " .. obj.getName())
      local custom = obj.getCustomObject()
      if custom then
        print("   face: " .. tostring(custom.face))
        print("   back: " .. tostring(custom.back))
      else
        print("   (no custom image data)")
      end
    end
    return false
  end

  if message:lower() == "!screenbuttons" then
    Actions.setScreenButtons(not GameState.data.screenButtons)
    broadcastToAll("Screen buttons (Import / Start / Turn Options / Dice, top left) " .. (GameState.data.screenButtons and "SHOWN" or "HIDDEN")
      .. ". They're also on the table edge in front of each seat.", { 0.75, 0.8, 0.9 })
    return false
  end
  if message == "!seats" then
    print("MTG > Version " .. SCRIPT_VERSION .. ", you are " .. tostring(sender.color))
    TableSetup.report()
    return false
  end

  if message == "!counters" then
    local obj = Player[sender.color] and Player[sender.color].getHoverObject()
    print("MTG > " .. Counters.describe(obj))
    return false
  end

  if message == "!next" then
    Turns.next(sender.color)
    return false
  end

  if message == "!endturn" then
    Turns.endTurn(sender.color)
    return false
  end

  if message == "!trackers" then
    Trackers.report()
    return false
  end

  if message == "!zones" then
    Zones.report(sender.color)
    return false
  end

  if message == "!where" then
    local obj = Player[sender.color] and Player[sender.color].getHoverObject()
    print("MTG > " .. Zones.describeObject(obj))
    local surface = GameState.data.table and getObjectFromGUID(GameState.data.table.surface or "")
    if surface then
      local b = surface.getBounds()
      print(string.format("MTG > Table surface top is at height %.2f", b.center.y + b.size.y / 2))
    end
    return false
  end

  -- What is under the mouse (for alt-zoom problems): its name, kind, tags,
  -- whether players can interact with it, and every object stacked there.
  if message == "!hover" then
    local p = Player[sender.color]
    local obj = p and p.getHoverObject()
    if obj == nil then
      print("MTG > Nothing under the mouse (the zoom has nothing to show).")
      return false
    end
    local function line(o)
      local tags = ""
      pcall(function() tags = table.concat(o.getTags(), ",") end)
      local locked, inter = "?", "?"
      pcall(function() locked = tostring(o.getLock()) end)
      pcall(function() inter = tostring(o.interactable) end)
      return string.format("%s [%s] tags=%s locked=%s interactable=%s", tostring(o.getName()), tostring(o.type), tags,
        locked, inter)
    end
    print("MTG > Under the mouse: " .. line(obj))
    pcall(function()
      local pos = p.getPointerPosition()
      if pos then
        local hits = Physics.cast({ origin = { pos.x, pos.y + 10, pos.z }, direction = { 0, -1, 0 }, max_distance = 30,
          type = 1 })
        for i, h in ipairs(hits or {}) do
          if h.hit_object then
            print("MTG >   " .. i .. ". " .. line(h.hit_object) .. string.format(" y=%.2f", h.point and h.point.y or 0))
          end
        end
      end
    end)
    return false
  end

  if message == "!zzz on" or message == "!zzz off" then
    local on = Counters.setZzzAnimation(message == "!zzz on")
    broadcastToAll("MTG > Animated Zzz badge " .. (on and "ON" or "OFF (static badge, faster)"), { 0.75, 0.8, 0.9 })
    return false
  end

  if message == "!resync" then
    TableUI.refreshVisibility()
    TableUI.rebuildSoon(0.5)
    Counters.refreshMenus()
    local msg = "MTG > Resync (script version " .. tostring(SCRIPT_VERSION):match("^[%d%.]+") .. "): refreshed your panels. You are "
      .. tostring(sender.color) .. (TableSetup.isActive(sender.color)
      and ", a seat in this game." or ", NOT a seat: pick a free color or type !seat <Color>.")
    printToColor(msg, sender.color, { 0.75, 0.8, 0.9 })
    broadcastToColor(msg, sender.color, { 0.75, 0.8, 0.9 })
    return false
  end

  if message == "!errorsclear" then
    if GameLog and GameLog.clearErrors then
      GameLog.clearErrors()
    end
    broadcastToColor("The \"MTG Errors\" Notebook tab is empty again.", sender.color, { 0.7, 0.85, 1 })
    return false
  end

  if message == "!byhandclear" then
    if GameLog and GameLog.clearByHand then
      GameLog.clearByHand()
    end
    broadcastToColor("The \"MTG By Hand\" Notebook tab is empty again.", sender.color, { 0.7, 0.85, 1 })
    return false
  end

  if message == "!errors" then
    local list = Events.errors or {}
    if #list == 0 then
      printToColor("MTG > No script errors recorded this session.", sender.color, { 0.55, 0.9, 0.6 })
    else
      for i, line in ipairs(list) do
        printToColor("MTG > [" .. i .. "] " .. line:sub(1, 400), sender.color, { 1, 0.45, 0.35 })
      end
    end
    return false
  end

  if message == "!unstick" or message == "!unstick stack" then
    -- Clears whatever can leave the table waiting on a question nobody can answer.
    local bits = {}
    local function step(label, f)
      local ok, n = pcall(f)
      if ok and type(n) == "number" and n > 0 then
        table.insert(bits, n .. " " .. label)
      elseif not ok then
        print("!unstick " .. label .. ": " .. tostring(n))
      end
    end
    step("trigger(s) put on the stack", function() return Triggers.unstick() end)
    step("pop-up question(s) dropped", function() return Effects.unstick() end)
    step("search panel(s) closed", function() return LibSearch.unstick() end)
    step("import reset", function() return Importer.reset() and 1 or 0 end)
    if GameState.data.turn and GameState.data.turn.pending then
      pcall(Turns.forcePass, sender.color)
      table.insert(bits, "turn response skipped")
    end
    if message == "!unstick stack" then
      local gone = 0
      pcall(function()
        while Stack.size() > 0 and gone < 60 do
          gone = gone + 1
          Stack.removeRow(1, sender.color)
        end
      end)
      if gone > 0 then
        table.insert(bits, gone .. " stack item(s) removed")
      end
    end
    pcall(TableUI.refreshVisibility)
    pcall(Counters.refreshMenus)
    pcall(Stack.render)
    broadcastToAll("MTG > " .. sender.color .. " ran !unstick: " .. (#bits > 0 and table.concat(bits, ", ") or "nothing was stuck")
      .. ". Panels refreshed." .. (message == "!unstick" and "" or ""), { 1, 0.8, 0.3 })
    return false
  end

  local seatWant = message:match("^!seat (%a+)$")
  if seatWant then
    local want = seatWant:sub(1, 1):upper() .. seatWant:sub(2):lower()
    if not TableSetup.isActive(want) then
      printToColor("MTG > " .. want .. " isn't a seat here: " .. table.concat(TableSetup.activeSeats(), ", "), sender.color, { 1, 0.6, 0.2 })
    elseif takenBy(want) and sender.color ~= want then
      printToColor("MTG > " .. want .. " is taken by someone else right now.", sender.color, { 1, 0.6, 0.2 })
    else
      sender.changeColor(want)
      printToColor("MTG > Moved you to " .. want .. ".", want, { 0.55, 0.9, 0.6 })
    end
    return false
  end

  if message == "!stack on" or message == "!stack off" or message == "!stack merge" or message == "!stack unstack" then
    if message == "!stack on" then
      GameState.data.pileOn = true
      local gone = Pile.mergeAll()
      broadcastToAll("MTG > Token piles ON (by " .. sender.color .. "): identical plain tokens share one card with an xN badge. Touch one (pick it up, tap, right-click, target, attack) and it comes off the pile on its own."
        .. (gone > 0 and (" Merged " .. gone .. " existing card(s).") or ""), { 0.55, 0.9, 0.6 })
    elseif message == "!stack off" then
      local n = Pile.unstackEverything()
      GameState.data.pileOn = false
      broadcastToAll("MTG > Token piles OFF: every token is its own card again" .. (n > 0 and (" (" .. n .. " tokens unstacked).") or "."), { 0.75, 0.8, 0.9 })
    elseif message == "!stack merge" then
      local gone = Pile.mergeAll()
      broadcastToAll("MTG > Token piles: merged " .. gone .. " card(s)" .. (Pile.enabled() and "." or " (piles are off: !stack on)."), { 0.75, 0.8, 0.9 })
    else
      local n = Pile.unstackEverything()
      broadcastToAll("MTG > Token piles: unstacked " .. n .. " token(s).", { 0.75, 0.8, 0.9 })
    end
    return false
  end

  if message == "!perf watch" then
    -- Count what the script does for 15 seconds: which calls it makes, so the lag can be pinned down.
    local counts = {}
    local originals = {}
    local function wrap(tbl, name, label)
      local orig = tbl[name]
      if type(orig) ~= "function" then
        return
      end
      originals[label] = { tbl = tbl, name = name, fn = orig }
      counts[label] = 0
      tbl[name] = function(...)
        counts[label] = counts[label] + 1
        return orig(...)
      end
    end
    wrap(_G, "getObjectsWithTag", "getObjectsWithTag")
    wrap(UI, "setValue", "UI.setValue")
    wrap(UI, "setAttribute", "UI.setAttribute")
    wrap(UI, "setAttributes", "UI.setAttributes")
    wrap(UI, "setXml", "UI.setXml")
    wrap(Wait, "time", "Wait.time")
    wrap(Wait, "frames", "Wait.frames")
    wrap(Counters, "render", "Counters.render")
    wrap(Counters, "setup", "Counters.setup")
    wrap(Statics, "compute", "Statics.compute")
    wrap(Zones, "refresh", "Zones.refresh")
    broadcastToAll("MTG > Perf watch started: leave the table as it is for 15 seconds (play normally).", { 0.75, 0.8, 0.9 })
    Wait.time(function()
      local names = {}
      for label in pairs(counts) do
        table.insert(names, label)
      end
      table.sort(names, function(x, y) return counts[x] > counts[y] end)
      local parts = {}
      for _, label in ipairs(names) do
        table.insert(parts, label .. "=" .. counts[label])
        local o = originals[label]
        o.tbl[o.name] = o.fn
      end
      print("MTG > Perf watch (15s): " .. table.concat(parts, ", "))
    end, 15)
    return false
  end

  -- !perf deep: how long each part of the script takes on this board (milliseconds), to find the lag.
  if message == "!perf deep" then
    local function timeIt(n, fn)
      local t0 = os.clock()
      for _ = 1, n do
        pcall(fn)
      end
      return (os.clock() - t0) / n * 1000
    end
    local cards = {}
    for _, o in ipairs(getObjectsWithTag("MTGCard")) do
      if o.type == "Card" and not o.isDestroyed() then
        table.insert(cards, o)
      end
    end
    local onField = {}
    for _, o in ipairs(cards) do
      local loc = Zones.regionAt(o.getPosition())
      if loc.region == "battlefield" or loc.region == "lands" then
        table.insert(onField, o)
      end
    end
    local r = {}
    local function add(label, ms)
      table.insert(r, string.format("%s %.1f", label, ms))
    end
    add("findCards", timeIt(5, function() getObjectsWithTag("MTGCard") end))
    add("readEachCard", timeIt(3, function()
      for _, o in ipairs(cards) do
        o.getPosition()
        o.getGUID()
        o.getName()
      end
    end))
    add("notesEachCard", timeIt(3, function()
      for _, o in ipairs(cards) do
        o.getGMNotes()
      end
    end))
    add("cardData", timeIt(3, function()
      for _, o in ipairs(cards) do
        CardData.get(o)
      end
    end))
    add("areas", timeIt(3, function()
      for _, o in ipairs(cards) do
        Zones.regionAt(o.getPosition())
      end
    end))
    add("grants", timeIt(3, function()
      for _, o in ipairs(onField) do
        Statics.grants(o)
      end
    end))
    add("abilities", timeIt(3, function()
      for _, o in ipairs(onField) do
        Triggers.abilitiesOf(o)
      end
    end))
    add("statics", timeIt(3, function() Statics.compute() end))
    add("grantLabels", timeIt(3, function() Statics.refreshGrantLabels() end))
    add("redrawAll", timeIt(1, function()
      for _, o in ipairs(onField) do
        Counters.render(o)
      end
    end))
    print("MTG > Perf deep (" .. #cards .. " cards, " .. #onField .. " on battlefields; ms): " .. table.concat(r, " | "))
    return false
  end

  -- !fires off / !fires on: remove every fire, torch and the stained glass (their lights), to see if
  -- the lag is the lighting. On puts them back.
  if message == "!fires off" or message == "!fires on" then
    if message == "!fires off" then
      for _, tag in ipairs({ "HearthFire", "FireCrackle", "TableTorch", "TableGlass" }) do
        for _, o in ipairs(getObjectsWithTag(tag)) do
          o.destruct()
        end
      end
      broadcastToAll("MTG > Fires, braziers and stained glass removed (testing lag). !fires on puts them back.", { 0.75, 0.8, 0.9 })
    else
      pcall(TableSetup.ensureTorches)
      pcall(TableSetup.ensureGlass)
      if Fires then
        pcall(Fires.ensure)
      end
      broadcastToAll("MTG > Fires, braziers and stained glass are back.", { 0.75, 0.8, 0.9 })
    end
    return false
  end

  if message == "!perf" then
    local cards, buttons, tokens = 0, 0, 0
    for _, o in ipairs(getObjectsWithTag("MTGCard")) do
      if o.type == "Card" and not o.isDestroyed() then
        cards = cards + 1
        if o.hasTag("Token") then
          tokens = tokens + 1
        end
        local ok, b = pcall(function() return o.getButtons() end)
        if ok and b then
          for _ in pairs(b) do
            buttons = buttons + 1
          end
        end
      end
    end
    local t0 = os.clock()
    for _ = 1, 20 do
      Statics.compute()
    end
    local ms = (os.clock() - t0) / 20 * 1000
    print(string.format("MTG > Table load: %d loose cards (%d tokens), %d buttons on them. Board scan: %.1f ms. Tips: fewer sick tokens/animations, lower TTS graphics quality, close other apps.",
      cards, tokens, buttons, ms))
    return false
  end

  if message == "!moves" then
    print("MTG > Card move log " .. (Zones.toggleMoveLog() and "ON" or "OFF"))
    return false
  end

  if message == "!view" then
    if TableSetup.isActive(sender.color) then
      TableSetup.lookAtSeat(sender.color)
    else
      print("MTG > Take a seat in the current layout first: " .. table.concat(TableSetup.activeSeats(), ", "))
    end
    return false
  end

  -- "!format pdh" / "!format commander": Pauper Commander or Commander (also in the START GAME panel).
  do
    local fm = message:lower():match("^%s*!format%s*(%a*)%s*$")
    if fm then
      local key = (fm == "pdh" or fm == "pauper") and "pdh" or (fm == "commander" or fm == "edh") and "commander" or nil
      if key == nil then
        broadcastToColor("Formats: !format commander (40 life, 21 commander damage), !format pdh (Pauper Commander: 30 life, 16).",
          sender.color, { 1, 0.6, 0.2 })
      else
        GameFlow.setFormat(sender.color, key)
      end
      return false
    end
  end

  -- Any case and spacing: "!layout 2HG", "!Layout 2hg ", "!layout 4".
  local lay = message:lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
  if lay:sub(1, 7) == "!layout" then
    local arg = lay:sub(9)
    local layout = (arg == "4" and "four") or (arg == "3" and "three") or (arg == "2" and "two") or ((arg == "2hg" or arg == "twohg") and "twohg") or nil
    if layout == nil then
      broadcastToColor("Layouts: !layout 4 (four players), !layout 3 (three players), !layout 2 (two players), !layout 2hg (Two-Headed Giant).",
        sender.color, { 1, 0.6, 0.2 })
      return false
    end
    GameFlow.switchLayout(sender.color, layout)
    return false
  end

  if message == "!log" then
    GameLog.snapshot("requested by " .. tostring(sender.color))
    if GameLog.write() then
      broadcastToColor("Game log saved to the Notebook tab \"MTG Game Log\".", sender.color, { 0.7, 0.85, 1 })
    end
    return false
  end

  if message == "!logclear" then
    GameLog.clear()
    broadcastToColor("Game log cleared.", sender.color, { 0.7, 0.85, 1 })
    return false
  end

  if message == "!order off" or message == "!order on" then
    GameState.data.autoOrder = (message == "!order off")
    broadcastToAll("MTG > Trigger ordering: " .. (GameState.data.autoOrder and "OFF (found order, no panel)" or "ON (you pick the order)"), { 0.75, 0.8, 0.9 })
    return false
  end

  if message == "!triggers flush" then
    Triggers.flush()
    return false
  end

  if message == "!triggers forge off" or message == "!triggers forge on" then
    Triggers.setForge(message == "!triggers forge on")
    broadcastToAll("Forge trigger data " .. (message == "!triggers forge on" and "ON" or "OFF (rules text only)")
      .. " (by " .. sender.color .. ").", { 0.7, 0.85, 1 })
    return false
  end

  if message == "!effects forge off" or message == "!effects forge on" then
    GameState.data.forgeFxOff = message == "!effects forge off" or nil
    broadcastToAll("Forge effect data " .. (message == "!effects forge on" and "ON" or "OFF (rules text only)")
      .. " (by " .. sender.color .. ").", { 0.7, 0.85, 1 })
    return false
  end

  if message == "!triggers off" or message == "!triggers on" then
    Triggers.setEnabled(message == "!triggers on")
    broadcastToAll("Trigger detection " .. (message == "!triggers on" and "ON" or "OFF") .. " (by " .. sender.color .. ").",
      { 0.7, 0.85, 1 })
    return false
  end

  if message == "!auto off" or message == "!auto on" then
    Effects.setEnabled(message == "!auto on")
    broadcastToAll("Auto-resolve " .. (message == "!auto on" and "ON" or "OFF") .. " (by " .. sender.color .. ").",
      { 0.7, 0.85, 1 })
    return false
  end

  if message == "!ring" then
    if TableSetup.isActive(sender.color) then
      Ring.tempt(sender.color)
    end
    return false
  end

  if message == "!triggers audit" then
    Triggers.audit(sender.color)
    return false
  end

  if message == "!triggers card" then
    local obj = sender.getHoverObject and sender.getHoverObject() or nil
    printToColor(Triggers.describe(obj), sender.color, { 0.7, 0.85, 1 })
    return false
  end

  if message == "!solo on" or message == "!solo off" then
    GameState.data.solo = message == "!solo on"
    broadcastToAll(GameState.data.solo
      and ("Solo test mode ON (by " .. sender.color .. "): you can act for every seat. Turn buttons, combat and planeswalkers work for anyone, no response pop-ups, empty seats keep their hands. Start Game includes every seat.")
      or "Solo test mode OFF.", { 0.7, 0.85, 1 })
    return false
  end

  -- "!counter corruption" / "!counter oil 2" / "!counter shield -1": named counters on the card under your pointer.
  do
    local cname, camt = message:match("^!counter%s+([%a%-]+)%s*(%-?%d*)%s*$")
    if cname then
      local obj = nil
      pcall(function() obj = sender.getHoverObject() end)
      if obj == nil or obj.type ~= "Card" then
        broadcastToColor("Point at a card on the table, then type !counter <name> [amount] (e.g. !counter corruption, !counter oil -1).",
          sender.color, { 1, 0.6, 0.2 })
      else
        local n = tonumber(camt) or 1
        Counters.addNamed(obj, cname, n, sender.color)
        local have = Counters.named(obj)[cname:lower()] or 0
        printToAll("MTG > " .. sender.color .. ": " .. (n > 0 and ("+" .. n) or tostring(n)) .. " " .. cname:lower() .. " counter on "
          .. obj.getName() .. " (now " .. have .. ").", { 0.7, 0.85, 1 })
      end
      return false
    end
  end

  local freshLink = message:match("^!import fresh (%S+)$")
  if freshLink then
    if not TableSetup.isActive(sender.color) then
      printToColor("MTG > Take a seat first, then !import your deck link.", sender.color, { 1, 0.6, 0.2 })
    else
      TableUI.importFor(sender.color, "fresh " .. freshLink, sender.color)
    end
    return false
  end

  if message == "!relay" or message:sub(1, 7) == "!relay " then
    local arg = message:sub(8):gsub("^%s+", ""):gsub("%s+$", "")
    if arg ~= "" then
      local h = Importer.setRelay(arg)
      broadcastToAll("MTG > " .. sender.color .. " set the card relay to " .. h
        .. (h == Importer.defaultRelay() and " (the default)." or ". !relay default goes back.") .. " Checking it...", { 0.7, 0.85, 1 })
    end
    local h = Importer.relayHost()
    Importer.pingRelay(function(ok, why)
      if ok then
        broadcastToColor("MTG > Card relay " .. h .. " is answering.", sender.color, { 0.55, 0.9, 0.6 })
      else
        broadcastToColor("MTG > Card relay " .. h .. " is NOT answering (" .. tostring(why) .. "). Imports will go straight to"
          .. " Scryfall (slower), decks imported here before come from the deck cache, and token search won't work until it's back.",
          sender.color, { 1, 0.6, 0.2 })
      end
    end)
    return false
  end

  if message == "!cache" then
    local list = Importer.cacheInfo()
    if #list == 0 then
      broadcastToColor("MTG > No decks saved at this table yet (every import keeps one; up to 8).", sender.color, { 0.7, 0.85, 1 })
    else
      broadcastToColor("MTG > Decks saved at this table (newest first): " .. table.concat(list, "; ")
        .. ". Importing one of these again needs no download.", sender.color, { 0.7, 0.85, 1 })
    end
    return false
  end

  if message == "!cache clear" then
    local n = Importer.cacheClear()
    broadcastToAll("MTG > " .. sender.color .. " emptied the deck cache (" .. n .. " deck" .. (n == 1 and "" or "s") .. ").", { 0.7, 0.85, 1 })
    return false
  end

  local bugText = message:match("^!bug%s+(.+)$")
  if bugText or message == "!bug" then
    if bugText and BugReport then
      BugReport.send(sender, bugText, { logs = true, steam = false })
    else
      ui_bugOpen(sender)
    end
    return false
  end

  if message == "!credits" then
    broadcastToColor(Rulebook and Rulebook.CREDITS or "", sender.color, { 0.8, 0.8, 0.85 })
    return false
  end

  if message == "!import reset" then
    local was = Importer.reset()
    broadcastToAll("MTG > Importer reset" .. (was and " (a stuck import was cleared)." or " (nothing was running)."), { 0.7, 0.85, 1 })
    return false
  end

  local importSeat, importText = message:match("^!import (%a+) (.+)$")
  if importSeat and not TableSetup.isActive(importSeat) then
    -- "!import <link>": your own seat.
    importSeat, importText = nil, nil
  end
  local ownLink = message:match("^!import (%S+)$")
  if importSeat == nil and ownLink then
    if not TableSetup.isActive(sender.color) then
      printToColor("MTG > Take a seat first, then !import your deck link.", sender.color, { 1, 0.6, 0.2 })
    else
      TableUI.importFor(sender.color, ownLink, sender.color)
    end
    return false
  end
  if importSeat then
    if not TableSetup.isActive(importSeat) then
      printToColor("MTG > No such seat in this layout: " .. importSeat .. " (" .. table.concat(TableSetup.activeSeats(), ", ") .. ")",
        sender.color, { 1, 0.6, 0.2 })
    else
      TableUI.importFor(importSeat, importText, sender.color)
    end
    return false
  end

  local afkArg = message:match("^!afk%s*(.*)$")
  if afkArg then
    Turns.setAfk(sender.color, afkArg)
    return false
  end

  if message == "!concede" then
    if Leave and Leave.concede then
      Leave.concede(sender.color)
    end
    return false
  end
  if Fires and Fires.chat(message, sender.color) then
    return false
  end
  if Flip and Flip.chat(message, sender.color) then
    return false
  end

  if Attractions and Attractions.chat(message, sender.color) then
    return false
  end

  if message == "!passturn" then
    Turns.forcePassTurn(sender.color)
    return false
  end

  if message == "!forcepass" then
    Turns.forcePass(sender.color)
    return false
  end

  if message == "!walker" then
    local obj = sender.getHoverObject and sender.getHoverObject() or nil
    printToColor(Walkers.describe(obj), sender.color, { 0.7, 0.85, 1 })
    return false
  end

  if message == "!search" then
    LibSearch.open(sender.color)
    return false
  end

  if message == "!rebuild" then
    -- Tiles are kept between loads (faster); this forces a fresh set.
    for _, tag in ipairs({ "Tracker", "ActionTile", "TurnStrip", "DeckImporter", "ManaTile", "CastZone" }) do
      for _, obj in ipairs(getObjectsWithTag(tag)) do
        obj.destruct()
      end
    end
    local t = GameState.data.table
    t.trackerTiles, t.taxTiles, t.partnerChips, t.actionTiles, t.turnStrips, t.manaTiles = {}, {}, {}, {}, {}, {}
    if GameState.data.stack then
      GameState.data.stack.castTiles = {}
    end
    Wait.frames(function()
      Trackers.ensureTableDisplay()
      Actions.ensure()
      Turns.ensureStrips()
      ImportCards.ensure()
      Planechase.ensure()
      ManaChips.ensure()
      Stack.ensure()
      broadcastToAll("Table tiles rebuilt.", { 0.7, 0.85, 1 })
    end, 3)
    return false
  end

  if message == "!reset" then
    -- Keep the table (surface, layout); only the game itself resets.
    local tableState = GameState.data and GameState.data.table
    GameState.new("commander")
    GameState.data.table = tableState
    TableSetup.enforceAllSeats()
    TableSetup.lookAtAll(0.5)
    print("MTG > Game state reset.")
    return false
  end
end
