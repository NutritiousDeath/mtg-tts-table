--[[
  ui.lua
  On-screen controls. Builds the Global XML UI from code so the layout
  lives in the repo with everything else.

  Current controls:
    "Import Deck" button (top left) opens that player's own import panel
    (one panel per seat, each visible only to its seat, so nobody else sees
    it pop up). "Import" takes an Archidekt link (fetched via Archidekt) or a
    pasted list (plain text, Moxfield MTGA/MTGO export, Archidekt export) and
    hands it to Importer.importDeck for that player.
    The Deck Importer cards on the table (importcards.lua) open the same
    panel for whoever clicked.
    "Start Game" and the mulligan panels come from game.lua; "Turn Options"
    from turns.lua; the Scry / discard panels from actions.lua; "Roll Dice"
    from dice.lua; the token search panel from tokens.lua (opened by the
    TOKENS tile on the table).
--]]

TableUI = {}

-- Text each player has typed into their paste box, by seat color.
local pastedText = {}

local HEADER = [[
<Defaults>
  <Button fontSize="16" textColor="#E6F1FF" color="#1B2333" />
  <Text color="#E6F1FF" />
</Defaults>

<Button id="importToggle"
        onClick="ui_toggleImport"
        rectAlignment="UpperLeft"
        offsetXY="20 -20"
        width="150" height="40"
        fontStyle="Bold"
        color="#00B3A4">Import Deck</Button>
]]

-- ONE import panel for everyone (no per-seat visibility: players who join
-- after the table was built often never received their seat-only panel, so
-- they couldn't import). Whoever clicks Import imports to their own seat.
local function importPanel()
  return [[
<Panel id="importPanel"
       active="false"
       width="560" height="520"
       color="#0D1117F2"
       outline="#00B3A4" outlineSize="2 2"
       allowDragging="false" returnToOriginalPositionWhenReleased="false">
  <VerticalLayout padding="16 16 16 16" spacing="10" childForceExpandHeight="false">
    <Text id="importTitle" fontSize="22" fontStyle="Bold" alignment="MiddleLeft" preferredHeight="32">Import Commander Deck</Text>
    <Text fontSize="13" alignment="MiddleLeft" preferredHeight="36" color="#8B98A9">Paste an Archidekt or Moxfield deck link, or a decklist. Import puts it at YOUR seat. (Or type in chat: !import followed by your deck link.)</Text>
    <InputField id="deckPaste"
                onValueChanged="ui_deckText"
                onEndEdit="ui_deckText"
                lineType="MultiLineNewline"
                characterLimit="30000"
                fontSize="14"
                preferredHeight="340"
                placeholder="Commander&#10;1 Atraxa, Praetors' Voice&#10;&#10;Deck&#10;1 Sol Ring&#10;..." />
    <HorizontalLayout spacing="10" preferredHeight="44">
      <Button onClick="ui_importDeck" color="#00B3A4" fontStyle="Bold">Import</Button>
      <Button onClick="ui_toggleImport">Close</Button>
    </HorizontalLayout>
  </VerticalLayout>
</Panel>
]]
end

-- Build the on-screen UI. (Life tracking is on the table: trackers.lua.)
function TableUI.build()
  local panels = { importPanel() }
  local xml = HEADER .. table.concat(panels) .. GameFlow.xml() .. Turns.xml() .. Actions.xml() .. Flip.xml()
    .. Dice.xml() .. Tokens.xml() .. LibSearch.xml() .. Stack.xml() .. Combat.xml() .. Triggers.orderXml() .. Effects.xml() .. Counters.xml() .. (Rulebook and Rulebook.xml() or "") .. (BugReport and BugReport.xml() or "")
  -- The top-left screen buttons (Import / Start / Turn Options / Dice) are on the table's console strips now;
  -- hidden unless "!screenbuttons" turned them back on.
  do
    local on = (GameState.data and GameState.data.screenButtons) and "true" or "false"
    for _, id in ipairs({ "importToggle", "startToggle", "turnOptsToggle", "diceToggle" }) do
      xml = xml:gsub('<Button id="' .. id .. '"', '<Button id="' .. id .. '" active="' .. on .. '"', 1)
    end
  end
  -- A MOVE tab on top of each panel that has a text box. Those panels don't drag (since TTS 2.0 typing or
  -- pasting in the box dragged the whole panel): MOVE lets it drag until DONE.
  xml = xml:gsub('(<Panel id="([^"]+)"[^>]*>)', function(tag, id)
    if id == "importPanel" or id:match("^effAsk_") or id:match("^libsearch_") or id:match("^rulebook_") or id:match("^tokens_") then
      return tag .. ('\n  <Button id="%s_mv" onClick="ui_panelMove(%s)" rectAlignment="UpperCenter" offsetXY="0 24" width="110" height="22"'
        .. ' fontSize="12" fontStyle="Bold" color="#1B2333" textColor="#5AF0FF" tooltip="Click, drag the panel, then click DONE">MOVE</Button>'):format(id, id)
    end
    return tag
  end)
  -- Remember every element that's shown to one seat only (see
  -- TableUI.refreshVisibility).
  TableUI.privateIds = {}
  for tag in xml:gmatch("<%a+[^>]*>") do
    local id = tag:match('%sid="([^"]+)"')
    local vis = tag:match('%svisibility="([^"]+)"')
    if id and vis then
      table.insert(TableUI.privateIds, { id, vis })
    end
  end
  UI.setXml(xml)
  -- The new XML takes a moment to load before it can be changed.
  Wait.time(function()
    GameFlow.refreshUI()
    Turns.render()
    Stack.render()
  end, 1)
end

---------------------------------------------------------------------------
-- XML event handlers (must be global; XML calls them by name)
---------------------------------------------------------------------------

-- A player who joins (or changes seat) after the UI was built doesn't always
-- get the seat-only panels (import, dice, tokens, scry...) until their
-- visibility is set again, so the import panel never showed for them.
-- Re-apply it for every seat-only element.
-- Rebuild the whole screen UI (the same as Save & Play does for it): players who joined or changed
-- seat after it was built sometimes see panels they can't click. Waits until nobody is in the middle of a
-- question (rebuilding closes open pop-ups), for up to a minute.
local rebuildToken = 0
function TableUI.rebuildSoon(delay)
  rebuildToken = rebuildToken + 1
  local tok = rebuildToken
  local tries = 0
  local function busy()
    if Effects and Effects.busy and Effects.busy() then
      return true
    end
    if Triggers and Triggers.isOrdering and Triggers.isOrdering() then
      return true
    end
    if Turns and Turns.isWaiting and Turns.isWaiting() then
      return true
    end
    if LibSearch and LibSearch.isOpen then
      for _, c in ipairs(TableSetup.activeSeats()) do
        if LibSearch.isOpen(c) then
          return true
        end
      end
    end
    return false
  end
  local function go()
    if tok ~= rebuildToken then
      return
    end
    tries = tries + 1
    if busy() and tries < 30 then
      Wait.time(go, 2)
      return
    end
    local ok, err = pcall(TableUI.build)
    if not ok then
      print("MTG > rebuilding the screen UI: " .. tostring(err))
      return
    end
    Wait.time(function()
      pcall(TableUI.refreshVisibility)
      if GameFlow and GameFlow.refreshUI then pcall(GameFlow.refreshUI) end
      if Stack and Stack.render then pcall(Stack.render) end
      if Turns and Turns.render then pcall(Turns.render) end
    end, 1)
  end
  Wait.time(go, delay or 3)
end

function TableUI.refreshVisibility()
  for _, pair in ipairs(TableUI.privateIds or {}) do
    UI.setAttribute(pair[1], "visibility", pair[2])
  end
end

local importOpen = {}   -- [color] = true while that player's panel is open

local function seated(color)
  if color == nil or color == "Grey" or color == "Black" or not TableSetup.isActive(color) then
    broadcastToColor("Take a seat first, then import.", color or "Grey", { 1, 0.6, 0.2 })
    return false
  end
  return true
end

-- Show the (single) import panel only to the players who have it open.
local function syncImportPanel()
  local who = {}
  for color in pairs(importOpen) do
    table.insert(who, color)
  end
  table.sort(who)
  if #who == 0 then
    UI.setAttribute("importPanel", "active", "false")
    return
  end
  UI.setAttribute("importPanel", "visibility", table.concat(who, "|"))
  UI.setAttribute("importPanel", "active", "true")
end

-- Open the import panel for one player only (the table's Deck Importer cards
-- and the screen button both use this).
function TableUI.openImport(color)
  if not seated(color) then
    return
  end
  UI.setValue("importTitle", "Import Commander Deck (to your seat)")
  importOpen[color] = true
  syncImportPanel()
end

local function closeImport(color)
  importOpen[color] = nil
  -- Shared panel: hide it for this player, and for all once nobody has it open.
  syncImportPanel()
end

function ui_toggleImport(player)
  if importOpen[player.color] then
    closeImport(player.color)
  else
    TableUI.openImport(player.color)
  end
end

-- MOVE / DONE on a text-box panel: dragging on only while moving it.
local moving = {}
function ui_panelMove(player, id)
  if type(id) ~= "string" or id == "" then
    return
  end
  moving[id] = not moving[id]
  local on = moving[id]
  pcall(function()
    UI.setAttribute(id, "allowDragging", on and "true" or "false")
    UI.setValue(id .. "_mv", on and "DONE" or "MOVE")
    UI.setAttribute(id .. "_mv", "textColor", on and "#FFB347" or "#5AF0FF")
  end)
  if on then
    broadcastToColor("Drag the panel by its edge or background, then click DONE.", player.color, { 0.55, 0.9, 1 })
  end
end

function ui_deckText(player, value)
  if type(value) == "string" then
    pastedText[player.color] = value
  end
end

function ui_importDeck(player)
  local color = player.color
  if not seated(color) then
    return
  end
  -- TTS 2.0: a paste doesn't always report the text as it changes. Clicking Import ends the edit, which
  -- reports it (onEndEdit), possibly just after this click: wait a moment, then also read the box itself.
  Wait.time(function()
    local text = pastedText[color]
    if text == nil or text:match("^%s*$") then
      for _, read in ipairs({
        function() return UI.getAttribute("deckPaste", "text") end,
        function() return UI.getValue("deckPaste") end,
      }) do
        local ok, v = pcall(read)
        if ok and type(v) == "string" and not v:match("^%s*$") then
          text = v
          break
        end
      end
    end
    if text == nil or text:match("^%s*$") then
      broadcastToColor("The import box came through empty. Click in the box after pasting (or press Enter) and"
        .. " click Import again, or type in chat: !import followed by your deck link.", color, { 1, 0.6, 0.2 })
      return
    end
    closeImport(color)
    pastedText[color] = nil
    pcall(function() UI.setAttribute("deckPaste", "text", "") end)
    TableUI.importFor(color, text, color)
  end, 0.3)
end

-- Import a deck list or an Archidekt / Moxfield link to a seat; messages go
-- to `notify` (the player who asked). Used by the import panel and by
-- "!import <Color> <link or list>" (solo testing).
-- The last list each deck link gave (saved with the table): if Archidekt / Moxfield / the relay can't be
-- reached, the link still imports from it (the deck cache in importer.lua then builds the cards).
local LINK_KEEP = 12
local function linkStore()
  GameState.data.table = GameState.data.table or {}
  GameState.data.table.linkLists = GameState.data.table.linkLists or {}
  return GameState.data.table.linkLists
end
local function rememberLink(key, list)
  local store = linkStore()
  for i = #store, 1, -1 do
    if store[i].k == key then
      table.remove(store, i)
    end
  end
  table.insert(store, 1, { k = key, l = list })
  while #store > LINK_KEEP do
    table.remove(store)
  end
end
local function savedLink(key)
  for _, e in ipairs(linkStore()) do
    if e.k == key then
      return e.l
    end
  end
  return nil
end

function TableUI.importFor(color, text, notify)
  notify = notify or color
  -- "fresh <link>": download everything again (skip the deck cache once).
  local fresh = tostring(text or ""):match("^%s*fresh%s+(.+)$")
  if fresh then
    text = fresh
    Importer.skipCacheOnce(color)
  end
  local function fallback(key, why)
    local list = savedLink(key)
    if list then
      broadcastToColor(why .. " Using the list saved the last time this link was imported here.", notify, { 1, 0.8, 0.3 })
      Importer.importDeck(color, list)
      return true
    end
    return false
  end
  local moxId = Archidekt.moxfieldId(text)
  if moxId then
    broadcastToColor("Fetching Moxfield deck " .. moxId .. "...", notify, { 0.7, 0.85, 1 })
    Archidekt.fetchMoxfield(moxId, function(list, nameOrError)
      if list == nil then
        if fallback("mox:" .. moxId, tostring(nameOrError)) then
          return
        end
        broadcastToColor(nameOrError, notify, { 1, 0.3, 0.3 })
        return
      end
      rememberLink("mox:" .. moxId, list)
      if nameOrError then
        broadcastToColor("Moxfield: " .. nameOrError, notify, { 0.7, 0.85, 1 })
      end
      Importer.importDeck(color, list)
    end)
    return
  end
  local deckId = Archidekt.deckId(text)
  if deckId then
    broadcastToColor("Fetching Archidekt deck " .. deckId .. "...", notify, { 0.7, 0.85, 1 })
    Archidekt.fetch(deckId, function(list, nameOrError)
      if list == nil then
        if fallback("arch:" .. deckId, tostring(nameOrError)) then
          return
        end
        broadcastToColor(nameOrError, notify, { 1, 0.3, 0.3 })
        return
      end
      rememberLink("arch:" .. deckId, list)
      if nameOrError then
        broadcastToColor("Archidekt: " .. nameOrError, notify, { 0.7, 0.85, 1 })
      end
      Importer.importDeck(color, list)
    end)
    return
  end
  Importer.importDeck(color, text)
end
