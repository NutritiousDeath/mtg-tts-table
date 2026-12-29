--[[
  libsearch.lua
  Search your library by name, type or rules text. Right-click your library
  > "Search library" (or type !search) opens a panel only you see:
    - type words and SEARCH: every word must appear in the card's name,
      type line or rules text ("forest" finds Breeding Pool, "scry" finds
      every card with scry, "creature elf" finds Elf creatures)
    - leave it empty and SEARCH to see the whole library
    - click a card: put it into your hand
    - the TO: button switches where a clicked card goes: hand or battlefield
  Closing the panel shuffles your library (searching always does).
--]]

LibSearch = {}

local MAX_SHOWN = 110   -- a whole Commander library fits; the grid scrolls
local VIEW_ROWS = 3        -- rows visible at once
local COLS = 8
local INFO = { 0.75, 0.8, 0.9 }
local WARN = { 1, 0.6, 0.2 }

local query = {}     -- [color] = typed text
local shown = {}     -- [color] = { guids in slot order }
local open = {}      -- [color] = true while open
local searched = {}  -- [color] = true once the panel has looked at the library
-- Where a picked card goes: "hand" or "battlefield" (the TO: button), and
-- whether it enters tapped. Buttons with a value attached can't tell left
-- from right click in TTS, so the destination is a toggle, not a click.
local dest = {}      -- [color] = { where = "hand"|"battlefield", tapped = bool }
local filters = {}   -- [color] = { typeOnly, mvMin, mvMax, zone } from an effect, or nil
local zoneOf = {}    -- [color] = "library" (default) or "graveyard" (Eternal Witness...)
local yardOf = {}    -- [color] = whose graveyard is searched (Reanimate: any); nil = their own
-- "Look at the top N cards": { left = cards still in that top group, picks =
-- how many may still be taken }. Not cleared by typing a new search.
local look = {}
-- Big picture of each shown card for the hover preview: big[color][slotKey] = url
local big = {}
-- "Up to N cards" (Collective Voyage): the panel closes by itself after N.
local limit = {}
-- Look-only panel (LibSearch.view: Gitaxian Probe shows the hand it looks at).
local viewOnly = {}   -- [color] = true while the panel only shows cards

-- The pile being searched: the library, or the graveyard.
local function pileFor(color)
  if zoneOf[color] == "graveyard" then
    return Library.pileIn(yardOf[color] or color, "graveyard")
  end
  return Library.find(color)
end

-- A field out of the card data JSON in GM Notes, by plain search.
local function gmField(notes, key)
  local a = tostring(notes or ""):find('"' .. key .. '":', 1, true)
  if not a then
    return nil
  end
  local rest = notes:sub(a + #key + 3, a + #key + 160)
  if rest:sub(1, 1) == '"' then
    local b = rest:find('"', 2, true)
    return b and rest:sub(2, b - 1) or nil
  end
  return rest:match("^(%-?[%d%.]+)")
end

function LibSearch.xml()
  local parts = {}
  for _, c in ipairs(TableSetup.activeSeats()) do
    local slots = {}
    for i = 1, MAX_SHOWN do
      local id = c .. "_" .. i
      table.insert(slots, ('<Panel id="lsSlot_%s" active="false"><Image id="lsImg_%s" preserveAspect="true" raycastTarget="false" /><Button id="lsBtn_%s" onClick="ui_libPick(%s)" onMouseEnter="ui_libHover(%s)" onMouseExit="ui_libUnhover(%s)" color="#00000000" /></Panel>')
        :format(id, id, id, id, id, id))
    end
    table.insert(parts, ([[
<Panel id="libsearch_%s" visibility="%s" active="false" rectAlignment="UpperCenter" offsetXY="0 -60" width="1260" height="160"
       color="#0B0F17F5" outline="#5AF0FF" outlineSize="2 2" allowDragging="false" returnToOriginalPositionWhenReleased="false">
  <VerticalLayout padding="12 12 12 12" spacing="8" childForceExpandHeight="false">
    <HorizontalLayout preferredHeight="26" childForceExpandWidth="false">
      <Text id="lsTitle_%s" fontSize="15" fontStyle="Bold" color="#5AF0FF" alignment="MiddleLeft" flexibleWidth="1">SEARCH LIBRARY</Text>
      <Button onClick="ui_libClose(%s)" preferredWidth="160" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold"
              tooltip="Close and shuffle your library">CLOSE + SHUFFLE</Button>
    </HorizontalLayout>
    <HorizontalLayout spacing="8" preferredHeight="38" childForceExpandWidth="false">
      <InputField id="lsInput_%s" onValueChanged="ui_libText" onEndEdit="ui_libSubmit" fontSize="16" flexibleWidth="1"
                  placeholder="name, type or text: forest, creature elf, scry... mana value: mv3, mv&lt;=2, mv&gt;=4 (empty = whole library)" />
      <Button onClick="ui_libSearch(%s)" preferredWidth="110" color="#00B3A4" textColor="#06130B" fontStyle="Bold">SEARCH</Button>
      <Panel preferredWidth="210">
        <Button id="lsDestBtn_%s" onClick="ui_libDest(%s)" color="#2A3346" tooltip="Where a clicked card goes: click to switch" />
        <Text id="lsDest_%s" raycastTarget="false" fontSize="15" fontStyle="Bold" color="#E6F1FF">TO: HAND</Text>
      </Panel>
    </HorizontalLayout>
    <Text id="lsStatus_%s" fontSize="12" color="#8B98A9" alignment="MiddleLeft" preferredHeight="18">Click a card to take it (the TO: button picks hand or battlefield).</Text>
    <VerticalScrollView id="lsScroll_%s" active="false" preferredHeight="204" scrollSensitivity="30" color="#00000000"
                        scrollbarColors="#5AF0FF|#8FF7FF|#5AF0FF|#00000000" scrollbarBackgroundColor="#141B26">
      <GridLayout id="lsGrid_%s" cellSize="144 204" spacing="8 8" constraint="FixedColumnCount" constraintCount="]] .. COLS .. [["
                  childAlignment="UpperLeft" preferredHeight="204" height="204">]] .. table.concat(slots) .. [[</GridLayout>
    </VerticalScrollView>
  </VerticalLayout>
</Panel>
<Panel id="lsPrevL_%s" visibility="%s" active="false" rectAlignment="MiddleLeft" offsetXY="8 -40" width="350" height="490"
       color="#0B0F17F0" outline="#5AF0FF" outlineSize="2 2" raycastTarget="false">
  <Image id="lsPrevImgL_%s" preserveAspect="true" raycastTarget="false" />
</Panel>
<Panel id="lsPrevR_%s" visibility="%s" active="false" rectAlignment="MiddleRight" offsetXY="-8 -40" width="350" height="490"
       color="#0B0F17F0" outline="#5AF0FF" outlineSize="2 2" raycastTarget="false">
  <Image id="lsPrevImgR_%s" preserveAspect="true" raycastTarget="false" />
</Panel>
]]):format(c, c, c, c, c, c, c, c, c, c, c, c, c, c, c, c, c, c))
  end
  return table.concat(parts)
end

local function status(color, msg)
  UI.setValue("lsStatus_" .. color, msg)
end

-- Words to match: lowercase, split on spaces.
local function words(text)
  local list = {}
  for w in tostring(text or ""):lower():gmatch("%S+") do
    table.insert(list, w)
  end
  return list
end

-- The card's searchable text: name, description (type line + rules text)
-- and the type line / rules text stored in GM Notes.
local function haystack(entry)
  return (tostring(entry.name or "") .. " " .. tostring(entry.description or "") .. " "
    .. tostring(entry.gm_notes or "")):lower()
end

local function render(color, guids, faces, total, matched)
  local rows = math.max(1, math.ceil(#guids / COLS))
  local view = math.min(rows, VIEW_ROWS)
  UI.setAttribute("lsPrevL_" .. color, "active", "false")
  UI.setAttribute("lsPrevR_" .. color, "active", "false")
  UI.setAttribute("lsScroll_" .. color, "active", #guids > 0 and "true" or "false")
  UI.setAttribute("lsScroll_" .. color, "preferredHeight", view * 212)
  UI.setAttribute("lsGrid_" .. color, "preferredHeight", rows * 212)
  -- The scroll view's content is sized by "height" (preferredHeight only counts
  -- inside a layout group); without it the grid never outgrows the view and
  -- the extra rows can't be scrolled to.
  UI.setAttribute("lsGrid_" .. color, "height", rows * 212)
  UI.setAttribute("libsearch_" .. color, "height", 160 + (#guids > 0 and view * 212 or 0))
  for i = 1, MAX_SHOWN do
    local id = color .. "_" .. i
    local g = guids[i]
    if g then
      UI.setAttribute("lsSlot_" .. id, "active", "true")
      UI.setAttribute("lsImg_" .. id, "image", faces[g] or "")
      UI.setAttribute("lsBtn_" .. id, "tooltip", (faces[g .. "|name"] or "Card") .. "\nClick to take it")
    else
      UI.setAttribute("lsSlot_" .. id, "active", "false")
    end
  end
  if look[color] then
    status(color, matched .. " of the top " .. look[color].left .. " cards match. Click one to take it, or CLOSE: the rest go on the bottom.")
  elseif matched == 0 then
    status(color, "Nothing in your library matches. (" .. total .. " cards in your library.)")
  elseif matched > #guids then
    status(color, "Showing " .. #guids .. " of " .. matched .. " matches. Add words to narrow it down.")
  else
    status(color, matched .. " match" .. (matched == 1 and "" or "es") .. " in " .. total
      .. " cards. Click a card to take it.")
  end
end

function LibSearch.run(color)
  if viewOnly[color] then
    return
  end
  local lib = pileFor(color)
  if lib == nil then
    status(color, "Your library is empty.")
    render(color, {}, {}, 0, 0)
    return
  end
  searched[color] = true
  local entries = lib.type == "Deck" and lib.getObjects() or {
    { guid = lib.getGUID(), name = lib.getName(), description = lib.getDescription(), gm_notes = lib.getGMNotes() } }
  local want = {}
  -- Mana value words: mv3, mv=3, mv:3, mv<=2, mv>=4, mv<5, cmc>2 ("mv 3" works too).
  local qmin, qmax
  do
    local all = words(query[color])
    local i = 1
    while i <= #all do
      local w = all[i]
      local key, op, num = w:match("^(%a+)([<>=:]*)(%d*)$")
      if (key == "mv" or key == "cmc") and (op ~= "" or num ~= "") then
        if num == "" and all[i + 1] and all[i + 1]:match("^%d+$") then
          num = all[i + 1]
          i = i + 1
        end
        local n = tonumber(num)
        if n then
          if op == "<=" or op == "=<" then qmax = math.min(qmax or n, n)
          elseif op == ">=" or op == "=>" then qmin = math.max(qmin or n, n)
          elseif op == "<" then qmax = math.min(qmax or n - 1, n - 1)
          elseif op == ">" then qmin = math.max(qmin or n + 1, n + 1)
          else qmin = math.max(qmin or n, n); qmax = math.min(qmax or n, n) end
        end
      elseif (w == "mv" or w == "cmc") and all[i + 1] and all[i + 1]:match("^%d+$") then
        local n = tonumber(all[i + 1])
        qmin = math.max(qmin or n, n); qmax = math.min(qmax or n, n)
        i = i + 1
      else
        table.insert(want, w)
      end
      i = i + 1
    end
  end
  -- getObjects() can leave the type line / rules text out of its entries, so the card data
  -- inside the deck (getData, matched by POSITION) is read as well.
  local dataAll = lib.getData()
  local inside = lib.type == "Deck" and (dataAll.ContainedObjects or {}) or { dataAll }
  local matches = {}
  local f = filters[color]
  local lk = look[color]
  for n, e in ipairs(entries) do
    e.index = e.index or (n - 1)
    local cd = inside[n]
    if cd then
      if (e.description or "") == "" then
        e.description = cd.Description
      end
      if (e.gm_notes or "") == "" then
        e.gm_notes = cd.GMNotes
      end
      if (e.name or "") == "" then
        e.name = cd.Nickname
      end
    end
    local hay = haystack(e)
    if f and f.typeOnly then
      hay = tostring(gmField(e.gm_notes, "typeLine") or e.description or ""):lower()
    end
    if lk and e.index >= lk.left then
      hay = nil
    end
    local ok = hay ~= nil
    if ok and f and f.anyOf then
      -- "an instant or sorcery card": any one of the types will do.
      ok = false
      for _, ty in ipairs(f.anyOf) do
        if hay:find(ty, 1, true) then
          ok = true
        end
      end
      want = {}
    end
    for _, w in ipairs(ok and want or {}) do
      if not hay:find(w, 1, true) then
        ok = false
        break
      end
    end
    local lo = math.max((f and f.mvMin) or -1, qmin or -1)
    local hi = math.min((f and f.mvMax) or 999, qmax or 999)
    -- Beamtown Bullies: "nonlegendary creature card".
    if ok and f and f.nonLegendary and tostring(gmField(e.gm_notes, "typeLine") or ""):lower():find("legendary", 1, true) then
      ok = false
    end
    -- "a noncreature artifact card" (Arcum Dagsson): a type it must NOT have.
    if ok and f and f.notType and tostring(gmField(e.gm_notes, "typeLine") or ""):lower():find(f.notType, 1, true) then
      ok = false
    end
    -- Jared Carthalion: "multicolored card" (two or more colors in its data).
    if ok and f and f.minColors then
      local notes = tostring(e.gm_notes or "")
      local a = notes:find('"colors":[', 1, true)
      local list = a and notes:match('^%b[]', a + 9) or ""
      local cnt = 0
      for _ in list:gmatch('"%a"') do
        cnt = cnt + 1
      end
      if cnt < f.minColors and not notes:lower():find("is all colors", 1, true) then
        ok = false
      end
    end
    if ok and (lo >= 0 or hi < 999) then
      local mv = tonumber(gmField(e.gm_notes, "cmc") or "") or 0
      if mv < lo or mv > hi then
        ok = false
      end
    end
    if ok then
      table.insert(matches, e)
    end
  end
  -- Picture for each shown card (small size: matches the slot, stays sharp).
  -- Cards are matched to their pictures by POSITION in the deck: cards
  -- inside a deck can share a GUID, so a GUID lookup showed one card's
  -- picture for every match (and could take the wrong card).
  local faces, guids, bigs = {}, {}, {}
  local contained = inside
  for i = 1, math.min(MAX_SHOWN, #matches) do
    local e = matches[i]
    local pos = (e.index or 0) + 1        -- getObjects() index is 0-based
    local key = tostring(pos)
    table.insert(guids, key)
    local cd = contained[pos]
    local face
    for _, d in pairs(cd and cd.CustomDeck or {}) do
      face = d.FaceURL
      break
    end
    faces[key] = face and face:gsub("/large/", "/small/", 1) or ""
    faces[key .. "|name"] = e.name
    -- The hover preview looks this up by SLOT number (1st shown card, 2nd...), not deck position.
    bigs[tostring(i)] = face or ""
  end
  big[color] = bigs
  shown[color] = guids
  render(color, guids, faces, #entries, #matches)
  if #matches == 0 and #want > 0 then
    -- Help work out why: how many cards had a readable type line?
    local readable = 0
    for _, e in ipairs(entries) do
      if gmField(e.gm_notes, "typeLine") or (e.description or "") ~= "" then
        readable = readable + 1
      end
    end
    status(color, "Nothing matches \"" .. table.concat(want, " ") .. "\". (" .. readable .. " of " .. #entries
      .. " cards had readable type/rules text.)")
  end
end

local held = {}   -- [color] = card taken to go on top of the library after the shuffle
local heldHidden = {}   -- [color] = true: that card isn't revealed (Vampiric Tutor, Imperial Seal)

local function renderDest(color)
  local d = dest[color] or { where = "hand" }
  local label = d.where == "top" and "TO: TOP OF LIBRARY"
    or (d.where == "graveyard" and "TO: GRAVEYARD")
    or (d.where == "battlefield" and ("TO: " .. (d.toSeat and d.toSeat ~= color and (string.upper(d.toSeat) .. "'S ") or "")
      .. "BATTLEFIELD" .. (d.tapped and " (T)" or "")) or "TO: HAND")
  UI.setValue("lsDest_" .. color, label)
  UI.setAttribute("lsDestBtn_" .. color, "color", d.where == "battlefield" and "#1B5A3A" or "#2A3346")
end

function ui_libDest(player, c)
  if c ~= player.color and not GameState.solo() then
    return
  end
  if viewOnly[c] then
    return
  end
  local d = dest[c] or { where = "hand" }
  if d.where == "top" or d.fixed then
    return   -- fixed by the card ("put that card on top", Entomb, Beamtown Bullies)
  end
  -- Dina's Guidance: "into your hand or graveyard".
  if d.handOrYard then
    d.where = d.where == "hand" and "graveyard" or "hand"
    dest[c] = d
    renderDest(c)
    return
  end
  d.where = d.where == "hand" and "battlefield" or "hand"
  if d.where == "hand" then
    d.tapped = false
  end
  dest[c] = d
  renderDest(c)
end

-- preset: search words to start with (effects.lua fills in "basic land"
-- etc.); note: a line telling the player what to do; where / tapped: where
-- picked cards go ("hand" or "battlefield").
function LibSearch.open(color, preset, note, where, tapped, opts)
  if not TableSetup.isActive(color) then
    return
  end
  -- A graveyard card targeted as the spell or ability was cast: say which one to take.
  local r = Effects and Effects.replay
  if r and r.seat == color and opts and opts.zone == "graveyard" then
    for _, e in ipairs(r.entries or {}) do
      if e.kind == "gycard" and not e.used then
        e.used = true
        note = tostring(note or "") .. "\nIts target (chosen as it was cast): " .. tostring(e.name) .. "."
        break
      end
    end
  end
  open[color] = true
  searched[color] = false
  dest[color] = { where = where or "hand", tapped = tapped and true or false,
    -- "hand or graveyard" (the button switches), a fixed destination, another seat's battlefield.
    handOrYard = opts and opts.handOrYard or nil, fixed = opts and opts.fixedDest or (where == "graveyard") or nil,
    toSeat = opts and opts.toSeat or nil }
  -- An effect's search ("a basic land card") matches the TYPE LINE only,
  -- not rules text, plus any mana value limit; typing a new search clears it.
  filters[color] = opts
  LibSearch.onCloseCb = LibSearch.onCloseCb or {}
  LibSearch.onCloseCb[color] = opts and opts.onClose or nil
  zoneOf[color] = opts and opts.zone or "library"
  yardOf[color] = opts and opts.yardOf or nil
  LibSearch.onTakeCb = LibSearch.onTakeCb or {}
  LibSearch.onTakeCb[color] = opts and opts.onTake or nil
  look[color] = (opts and opts.topN) and { left = opts.topN, picks = opts.picks or 1, restToYard = opts.restToYard } or nil
  limit[color] = (opts and opts.limit) and { left = opts.limit } or nil
  UI.setValue("lsTitle_" .. color, look[color] and ("TOP " .. opts.topN .. " CARDS")
    or (zoneOf[color] == "graveyard" and "SEARCH GRAVEYARD" or "SEARCH LIBRARY"))
  renderDest(color)
  query[color] = preset or query[color]
  if preset then
    UI.setAttribute("lsInput_" .. color, "text", preset)
  end
  UI.setAttribute("libsearch_" .. color, "active", "true")
  printToAll("MTG > " .. color .. " is searching their " .. (zoneOf[color] or "library") .. ".", INFO)
  LibSearch.run(color)
  if note then
    status(color, note)
    broadcastToColor(note, color, { 0.35, 0.95, 1 })
  end
end

-- Look-only: show some cards' pictures in this panel (Gitaxian Probe: the target's hand). Clicking takes
-- nothing, typing searches nothing, CLOSE shuffles nothing. cards = list of card objects.
function LibSearch.view(color, title, cards, note)
  if not TableSetup.isActive(color) then
    return
  end
  if open[color] then
    pcall(LibSearch.close, color, true)
  end
  open[color] = true
  searched[color] = false
  viewOnly[color] = true
  look[color], limit[color], filters[color] = nil, nil, nil
  LibSearch.onCloseCb = LibSearch.onCloseCb or {}
  LibSearch.onCloseCb[color] = nil
  local faces, keys, bigs = {}, {}, {}
  for i, o in ipairs(cards) do
    if i > MAX_SHOWN then
      break
    end
    local face = ""
    pcall(function()
      for _, d in pairs(o.getData().CustomDeck or {}) do
        face = d.FaceURL or ""
        break
      end
      if face == "" then
        local co = o.getCustomObject() or {}
        face = co.face or ""
      end
    end)
    local key = tostring(i)
    table.insert(keys, key)
    faces[key] = face:gsub("/large/", "/small/", 1)
    faces[key .. "|name"] = o.getName()
    bigs[key] = face
  end
  big[color] = bigs
  shown[color] = keys
  UI.setValue("lsTitle_" .. color, title)
  UI.setValue("lsDest_" .. color, "LOOK ONLY")
  UI.setAttribute("libsearch_" .. color, "active", "true")
  render(color, keys, faces, #keys, #keys)
  status(color, note or "Look only: hover a card to see it big. CLOSE when you're done.")
end

-- !unstick: close every open search panel (no shuffle message, errors ignored).
function LibSearch.unstick()
  local n = 0
  for _, c in ipairs(TableSetup.activeSeats()) do
    if open[c] then
      n = n + 1
      pcall(LibSearch.close, c, true)
    end
    open[c] = false
    UI.setAttribute("libsearch_" .. c, "active", "false")
    UI.setAttribute("lsPrevL_" .. c, "active", "false")
    UI.setAttribute("lsPrevR_" .. c, "active", "false")
  end
  return n
end

function LibSearch.isOpen(color)
  return open[color] == true
end

function LibSearch.close(color, quiet)
  if not open[color] then
    return
  end
  open[color] = false
  shown[color] = nil
  big[color] = nil
  if viewOnly[color] then
    viewOnly[color] = nil
    UI.setAttribute("libsearch_" .. color, "active", "false")
    UI.setAttribute("lsPrevL_" .. color, "active", "false")
    UI.setAttribute("lsPrevR_" .. color, "active", "false")
    return
  end
  UI.setAttribute("libsearch_" .. color, "active", "false")
  UI.setAttribute("lsPrevL_" .. color, "active", "false")
  UI.setAttribute("lsPrevR_" .. color, "active", "false")
  local lk = look[color]
  look[color] = nil
  limit[color] = nil
  if lk then
    -- Looked at the top cards: the rest go on the bottom, no shuffle (Malevolent Rumble: into the graveyard).
    if lk.restToYard then
      if lk.left > 0 then
        local okm, errm = pcall(Library.mill, color, lk.left)
        if not okm then
          print("LibSearch: could not put the rest into the graveyard: " .. tostring(errm))
        end
      end
      if not quiet then
        printToAll("MTG > " .. color .. " put the rest (" .. lk.left .. ") into their graveyard.", INFO)
      end
    else
    if lk.left > 0 then
      local okb, errb = pcall(Library.topToBottom, color, lk.left)
      if not okb then
        print("LibSearch: could not move the rest to the bottom: " .. tostring(errb))
      end
    end
    if not quiet then
      printToAll("MTG > " .. color .. " put the rest (" .. lk.left .. ") on the bottom of their library.", INFO)
    end
    end
  elseif searched[color] and zoneOf[color] ~= "graveyard" then
    local okl, lib = pcall(Library.find, color)
    if okl and lib and not lib.isDestroyed() and lib.type == "Deck" then
      local oks = pcall(function() lib.shuffle() end)
      if not oks then
        print("LibSearch: the library changed while closing, shuffle skipped.")
      end
    end
    if not quiet then
      printToAll("MTG > " .. color .. " finished searching and shuffled their library.", INFO)
    end
  end
  -- "...then shuffle and put that card on top": the card stays revealed beside
  -- the library until its owner puts it on top (or draws).
  local h = held[color]
  held[color] = nil
  local hidden = heldHidden[color]
  heldHidden[color] = nil
  if h and not h.isDestroyed() and hidden then
    -- Not revealed: straight onto the top, face down.
    Wait.time(function()
      local okp, errp = pcall(Library.putAt, color, h, 0)
      if not okp then
        print("LibSearch: could not put the card on top: " .. tostring(errp))
      end
    end, 0.8)
  elseif h and not h.isDestroyed() then
    local okh, errh = pcall(Library.holdRevealed, color, h)
    if not okh then
      print("LibSearch: could not hold the revealed card: " .. tostring(errh))
    end
  end
  local cb = LibSearch.onCloseCb and LibSearch.onCloseCb[color]
  if cb then
    LibSearch.onCloseCb[color] = nil
    local okc, errc = pcall(cb)
    if not okc then
      print("LibSearch: close step failed: " .. tostring(errc))
    end
  end
end

-- Take a shown card: to the hand, or onto the battlefield (face up).
local function take(color, slot, toBattlefield, tapped, toTop, toYard)
  local key = shown[color] and shown[color][slot]
  local lib = pileFor(color)
  local fromWhere = zoneOf[color] == "graveyard" and "graveyard" or "library"
  if key == nil or lib == nil then
    return
  end
  local index = tonumber(key) - 1         -- takeObject wants the 0-based index
  local s = TableSetup.seat(color)
  local name = "a card"
  if toTop then
    -- "Search ... reveal it, then shuffle and put the card on top" (Enlightened Tutor) shows it; without
    -- "reveal" (Vampiric Tutor, Imperial Seal) it stays face down and only its owner knows it.
    local hide = not (filters[color] and filters[color].reveal)
    if lib.type == "Deck" then
      local card = lib.takeObject({ index = index, position = Library.revealSpot(color),
        rotation = { 0, s.yaw, hide and 180 or 0 }, smooth = true })
      if card then
        held[color] = card
        heldHidden[color] = hide or nil
        name = card.getName()
      end
    else
      name = lib.getName()   -- the only card: it is already on top
    end
    if hide then
      printToAll("MTG > " .. color .. " sets a card aside face down: it goes on top of their library after the shuffle.", INFO)
      broadcastToColor("You chose " .. name .. ": it goes on top of your library, face down.", color, INFO)
    else
      printToAll("MTG > " .. color .. " reveals " .. name .. " and will put it on top of their library after the shuffle.", INFO)
    end
  elseif toYard then
    -- Entomb, Buried Alive: into the graveyard (merged into the pile).
    local gpos = TableSetup.slot(color, "graveyard", TableSetup.SURFACE_TOP + 2)
    local card = lib
    if lib.type == "Deck" then
      card = lib.takeObject({ index = index, position = gpos, rotation = { 0, s.yaw, 0 }, smooth = false })
    else
      lib.setPosition(gpos)
    end
    name = card and card.getName() or name
    if card then
      Wait.time(function()
        if not card.isDestroyed() then
          Zones.refresh(card)
          Library.toGraveyard(color, card, function() end)
        end
      end, 0.3)
    end
    printToAll("MTG > " .. color .. " put " .. name .. " into their graveyard from their " .. fromWhere .. ".", INFO)
  elseif toBattlefield then
    -- Beamtown Bullies: onto ANOTHER player's battlefield, under their control.
    local d0 = dest[color] or {}
    local bseat = d0.toSeat or color
    local bs = TableSetup.seat(bseat) or s
    local pos = TableSetup.slot(bseat, "battlefield", 2)
    s = bs
    if lib.type == "Deck" then
      local yaw = tapped and (s.yaw + 90) % 360 or s.yaw
      local card = lib.takeObject({ index = index, position = pos, rotation = { 0, yaw, 0 }, smooth = true })
      name = card and card.getName() or name
      local onTake = LibSearch.onTakeCb and LibSearch.onTakeCb[color]
      if card and onTake then
        pcall(onTake, card)
      end
      -- It entered the battlefield: let triggers see it (landfall, Amulet...).
      if card then
        Wait.time(function()
          if not card.isDestroyed() then
            Zones.refresh(card)
          end
        end, 1.2)
      end
    else
      lib.setPositionSmooth(pos)
      lib.setRotationSmooth({ 0, s.yaw, 0 })
      name = lib.getName()
      local onTake = LibSearch.onTakeCb and LibSearch.onTakeCb[color]
      if onTake then
        pcall(onTake, lib)
      end
    end
    printToAll("MTG > " .. color .. " put " .. name .. " onto " .. (bseat ~= color and (bseat .. "'s battlefield (under " .. bseat .. "'s control)") or "the battlefield")
      .. (tapped and " tapped" or "")
      .. " from their " .. fromWhere .. ".", INFO)
  else
    local hand = Player[color].getHandTransform()
    local card = nil
    if lib.type == "Deck" then
      card = lib.takeObject({ index = index, position = hand.position, rotation = { 0, s.yaw, 0 }, smooth = true })
      name = card and card.getName() or name
      local onTakeH = LibSearch.onTakeCb and LibSearch.onTakeCb[color]
      if card and onTakeH then
        pcall(onTakeH, card)
      end
      -- Fetching a card is not drawing it (Sheoldred, Notion Thief...).
      if card and fromWhere == "library" then
        GameState.data.searched = GameState.data.searched or {}
        GameState.data.searched[card.getGUID()] = true
      end
      if card and fromWhere == "graveyard" then
        Wait.time(function()
          if not card.isDestroyed() then
            Zones.refresh(card)
          end
        end, 1.2)
      end
    else
      if fromWhere == "library" then
        GameState.data.searched = GameState.data.searched or {}
        GameState.data.searched[lib.getGUID()] = true
      end
      lib.setPositionSmooth(hand.position)
      name = lib.getName()
      local onTakeH = LibSearch.onTakeCb and LibSearch.onTakeCb[color]
      if onTakeH then
        pcall(onTakeH, lib)
      end
    end
    -- Did it really land in the hand? If it stopped short (bumped, caught on the way), put it there.
    local moved = card or lib
    for _, t in ipairs({ 1.6, 3 }) do
      Wait.time(function()
        if moved.isDestroyed() or moved.held_by_color ~= nil or (Stack and Stack.has(moved.getGUID())) then
          return
        end
        local loc = Zones.locationOf(moved)
        if Zones.handOwner(moved) == nil and not (loc and loc.region == "hand") then
          moved.setPosition(hand.position)
        end
      end, t)
    end
    if fromWhere == "graveyard" then
      printToAll("MTG > " .. color .. " returned " .. name .. " from their graveyard to their hand.", INFO)
    elseif filters[color] and filters[color].reveal then
      broadcastToAll(color .. " reveals " .. name .. " and puts it into their hand.", { 1, 0.85, 0.3 })
    else
      printToAll("MTG > " .. color .. " put a card from their library into their hand.", INFO)
    end
  end
  -- Top N: one fewer card in the group; done once the picks are used.
  local lk = look[color]
  if lk then
    lk.left = math.max(0, lk.left - 1)
    lk.picks = lk.picks - 1
    if lk.picks <= 0 then
      Wait.frames(function()
        LibSearch.close(color)
      end, 5)
      return
    end
  end
  local lim = limit[color]
  if lim then
    lim.left = lim.left - 1
    if lim.left <= 0 then
      Wait.frames(function()
        LibSearch.close(color)
      end, 5)
      return
    end
  end
  -- Refresh the results (the library changed).
  Wait.frames(function()
    if open[color] then
      LibSearch.run(color)
    end
  end, 5)
end

---------------------------------------------------------------------------
-- XML handlers
---------------------------------------------------------------------------

function ui_libText(player, value)
  query[player.color] = value
  filters[player.color] = nil
end

function ui_libSubmit(player, value)
  query[player.color] = value
  filters[player.color] = nil
  LibSearch.run(player.color)
end

function ui_libSearch(player, c)
  if c ~= player.color then
    return
  end
  LibSearch.run(c)
end

-- Hover preview: a big, readable copy of the card under the mouse. Cards in the
-- left half show it on the right of the screen and the other way round.
local function hidePreview(c)
  UI.setAttribute("lsPrevL_" .. c, "active", "false")
  UI.setAttribute("lsPrevR_" .. c, "active", "false")
end

function ui_libHover(player, arg)
  local c, i = tostring(arg):match("^(%a+)_(%d+)$")
  if c == nil or (c ~= player.color and not GameState.solo()) then
    return
  end
  local url = big[c] and big[c][i]
  if url == nil or url == "" then
    return
  end
  local col = ((tonumber(i) - 1) % COLS) + 1
  local side = col <= COLS / 2 and "R" or "L"
  local other = side == "R" and "L" or "R"
  UI.setAttribute("lsPrevImg" .. side .. "_" .. c, "image", url)
  UI.setAttribute("lsPrev" .. side .. "_" .. c, "active", "true")
  UI.setAttribute("lsPrev" .. other .. "_" .. c, "active", "false")
end

function ui_libUnhover(player, arg)
  local c = tostring(arg):match("^(%a+)_")
  if c then
    hidePreview(c)
  end
end

function ui_libClose(player, c)
  if c ~= player.color then
    return
  end
  LibSearch.close(c)
end

function ui_libPick(player, arg)
  local c, i = tostring(arg):match("^(%a+)_(%d+)$")
  if c ~= player.color and not GameState.solo() then
    return
  end
  if viewOnly[c] then
    return   -- looking only (Gitaxian Probe)
  end
  local d = dest[c] or { where = "hand" }
  take(c, tonumber(i), d.where == "battlefield", d.tapped, d.where == "top", d.where == "graveyard")
end

-- Right-click menu on the library deck.
function LibSearch.addMenu(obj)
  if obj == nil or obj.isDestroyed() or obj.type ~= "Deck" then
    return
  end
  obj.addContextMenuItem("Search library", function(playerColor)
    LibSearch.open(playerColor)
  end)
end
