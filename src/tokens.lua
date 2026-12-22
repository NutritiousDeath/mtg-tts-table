--[[
  tokens.lua
  Token search: the TOKENS tile on your side of the table (below UNTAP)
  opens a panel only you see. Tokens that were in your imported decklist
  are kept out of the library and listed here first (MY DECK button).
  Type a token ("treasure", "1/1 soldier", "zombie", "food"...) and SEARCH:
  the relay looks it up on Scryfall (GET /tokens?q=...) and shows up to 24
  matching tokens with their pictures. Click one to put it onto your
  battlefield; the - / + buttons set how many copies each click makes.
  Tokens are real cards (tagged "Token") so counters, tapping and the
  battlefield tracking all work on them.
--]]

Tokens = {}

local MAX_RESULTS = 24
local COLS = 8
local INFO = { 0.75, 0.8, 0.9 }
local WARN = { 1, 0.6, 0.2 }

local text = {}      -- [color] = what's typed in the search box
local results = {}   -- [color] = { { name, typeLine, image, tpl } }
local copies = {}    -- [color] = copies per click
local open = {}

function Tokens.xml()
  local parts = {}
  for _, c in ipairs(TableSetup.activeSeats()) do
    local slots = {}
    for i = 1, MAX_RESULTS do
      local id = c .. "_" .. i
      table.insert(slots, ([[
<Panel id="tokSlot_%s" active="false" color="#1B2333">
  <Text id="tokName_%s" fontSize="11" color="#E6F1FF">-</Text>
  <Image id="tokImg_%s" preserveAspect="true" raycastTarget="false" />
  <Button id="tokBtn_%s" onClick="ui_tokenPick(%s)" color="#00000000" />
</Panel>]]):format(id, id, id, id, id))
    end
    table.insert(parts, ([[
<Panel id="tokens_%s" visibility="%s" active="false" rectAlignment="UpperLeft" offsetXY="20 -220" width="1260" height="156"
       color="#0B0F17F2" outline="#5AF0FF" outlineSize="2 2" allowDragging="false" returnToOriginalPositionWhenReleased="false">
  <VerticalLayout padding="12 12 12 12" spacing="8" childForceExpandHeight="false">
    <HorizontalLayout preferredHeight="26" childForceExpandWidth="false">
      <Text fontSize="15" fontStyle="Bold" color="#5AF0FF" alignment="MiddleLeft" flexibleWidth="1">TOKENS</Text>
      <Button onClick="ui_tokensClose(%s)" preferredWidth="30" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold" tooltip="Close">X</Button>
    </HorizontalLayout>
    <HorizontalLayout spacing="8" preferredHeight="38" childForceExpandWidth="false">
      <InputField onValueChanged="ui_tokenText" onEndEdit="ui_tokenSubmit" fontSize="16" flexibleWidth="1"
                  placeholder="treasure, 1/1 soldier, zombie, food..." />
      <Button onClick="ui_tokenSearch" preferredWidth="110" color="#00B3A4" textColor="#06130B" fontStyle="Bold">SEARCH</Button>
      <Button onClick="ui_tokenDeck(%s)" preferredWidth="100" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold"
              tooltip="Tokens from your imported decklist">MY DECK</Button>
      <Button onClick="ui_tokenCopies(%s_minus)" preferredWidth="34" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold">-</Button>
      <Text id="tokCopies_%s" preferredWidth="70" fontSize="14" fontStyle="Bold" color="#E6F1FF">x1</Text>
      <Button onClick="ui_tokenCopies(%s_plus)" preferredWidth="34" color="#1B2333" textColor="#E6F1FF" fontStyle="Bold">+</Button>
    </HorizontalLayout>
    <Text id="tokStatus_%s" fontSize="12" color="#8B98A9" alignment="MiddleLeft" preferredHeight="18">Search for a token, then click it to put it onto your battlefield.</Text>
    <GridLayout id="tokGrid_%s" active="false" cellSize="146 204" spacing="8 8" constraint="FixedColumnCount" constraintCount="8"
                childAlignment="UpperLeft" preferredHeight="300">]] .. table.concat(slots) .. [[</GridLayout>
  </VerticalLayout>
</Panel>
]]):format(c, c, c, c, c, c, c, c, c))
  end
  return table.concat(parts)
end

local function status(color, msg)
  UI.setValue("tokStatus_" .. color, msg)
end

local function render(color)
  local list = results[color] or {}
  local rows = math.ceil(#list / COLS)
  UI.setAttribute("tokGrid_" .. color, "active", #list > 0 and "true" or "false")
  UI.setAttribute("tokGrid_" .. color, "preferredHeight", rows * 212)
  UI.setAttribute("tokens_" .. color, "height", 156 + rows * 212)
  UI.setValue("tokCopies_" .. color, "x" .. (copies[color] or 1))
  for i = 1, MAX_RESULTS do
    local id = color .. "_" .. i
    local r = list[i]
    if r then
      UI.setAttribute("tokSlot_" .. id, "active", "true")
      UI.setValue("tokName_" .. id, r.name)
      -- The preview uses Scryfall's "small" size (146 x 204), about the same
      -- size as the box, so TTS doesn't have to shrink it (shrinking big
      -- images is what made them fuzzy). The token itself still spawns with
      -- the large image.
      UI.setAttribute("tokImg_" .. id, "image", (r.image:gsub("/large/", "/small/", 1)))
      UI.setAttribute("tokBtn_" .. id, "tooltip", r.name .. "\n" .. r.typeLine .. "\nClick: put onto your battlefield")
    else
      UI.setAttribute("tokSlot_" .. id, "active", "false")
    end
  end
end

local function urlEncode(s)
  return (tostring(s):gsub("[^%w%-_%.~ ]", function(ch)
    return string.format("%%%02X", string.byte(ch))
  end):gsub(" ", "%%20"))
end

---------------------------------------------------------------------------
-- The built-in token list (token_data.lua, made by tools/make_token_data.py):
-- found without asking the relay; the relay is only the fallback.
---------------------------------------------------------------------------

local CARD_BACK = "https://steamusercontent-a.akamaihd.net/ugc/1647720103762682461/35EF6E87970E2A5D6581E7D96A99F8A575B7A15F/"

local COLOR_LETTERS = { "W", "U", "B", "R", "G" }

-- A token record from the list as the panel and spawner use it. The TTS card
-- (tpl) is only built when the token is actually made.
local function fromData(e)
  local set = {}
  for ch in tostring(e.c or ""):gmatch("%a") do
    set[ch] = true
  end
  return { name = e.n, typeLine = e.t, entry = e, colorsSet = set, pt = (e.p and e.u) and (e.p .. "/" .. e.u) or nil }
end

-- Tokens Scryfall doesn't have, with the table's own picture (tools/make_banana_token.py).
local ASSET_BASE = "https://raw.githubusercontent.com/NutritiousDeath/mtg-tts-table/main/assets/tokens/"
local EXTRA_TOKENS = {
  { n = "Banana", t = "Token Artifact", c = "", o = "{T}, Sacrifice this artifact: Add {R} or {G}. You gain 2 life.",
    i = "banana", img = ASSET_BASE .. "banana.png?v=1" },
}

local function buildTpl(r)
  local e = r.entry
  local id = tostring(e.i)
  local host = Importer.relayHost()
  local face = e.img or ("https://" .. host .. "/large/front/" .. id:sub(1, 1) .. "/" .. id:sub(2, 2) .. "/" .. id .. ".jpg")
  local types = {}
  local main = tostring(e.t)
  local dash = main:find(" — ", 1, true)
  if dash then
    main = main:sub(1, dash - 1)
  end
  for w in main:gmatch("%S+") do
    table.insert(types, w)
  end
  local colors = {}
  for ch in tostring(e.c or ""):gmatch("%a") do
    table.insert(colors, ch)
  end
  -- Keywords from its rules text ("Flying", "Trample", "Haste, vigilance"): combat reads these.
  local kws = {}
  local KW = { flying = "Flying", trample = "Trample", haste = "Haste", vigilance = "Vigilance", lifelink = "Lifelink",
    deathtouch = "Deathtouch", menace = "Menace", reach = "Reach", defender = "Defender", indestructible = "Indestructible",
    hexproof = "Hexproof", ["first strike"] = "First strike", ["double strike"] = "Double strike", infect = "Infect",
    wither = "Wither", shroud = "Shroud", prowess = "Prowess", flash = "Flash" }
  for line in (tostring(e.o or "") .. "\n"):gmatch("([^\n]*)\n") do
    local all = true
    local found = {}
    for part in line:lower():gsub("%b()", ""):gmatch("[^,]+") do
      local w = part:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%.$", "")
      if KW[w] then
        table.insert(found, KW[w])
      elseif w ~= "" then
        all = false
      end
    end
    if all then
      for _, k in ipairs(found) do
        table.insert(kws, k)
      end
    end
  end
  local data = { v = 1, name = e.n, scryfallId = (not e.img) and e.i or nil, manaCost = "", cmc = 0, typeLine = e.t, types = types,
    oracle = e.o or "", keywords = kws, colors = colors, colorIdentity = colors, isCommander = false }
  local desc = { e.t }
  if e.o and e.o ~= "" then
    table.insert(desc, e.o)
  end
  if e.p and e.u then
    data.power, data.toughness = e.p, e.u
    table.insert(desc, e.p .. "/" .. e.u)
  end
  local entry = { FaceURL = face, BackURL = CARD_BACK, NumWidth = 1, NumHeight = 1, BackIsHidden = true, UniqueBack = false, Type = 0 }
  local card = {
    Name = "Card",
    Transform = { posX = 0, posY = 0, posZ = 0, rotX = 0, rotY = 180, rotZ = 180, scaleX = 1, scaleY = 1, scaleZ = 1 },
    Nickname = e.n,
    Description = table.concat(desc, "\n"),
    GMNotes = JSON.encode(data),
    CardID = "@@CID1@@",
    CustomDeck = { ["@@ID1@@"] = entry },
    Tags = { "MTGCard" },
  }
  r.image = face
  return JSON.encode(card)
end

local dataList
local function allData()
  if dataList == nil then
    dataList = {}
    for _, e in ipairs(TOKEN_DATA or {}) do
      table.insert(dataList, fromData(e))
    end
    for _, e in ipairs(EXTRA_TOKENS) do
      table.insert(dataList, fromData(e))
    end
  end
  return dataList
end

-- Words of a search ("1/1 soldier", "treasure") against the list.
local function searchData(query)
  local words = {}
  for w in tostring(query):lower():gmatch("%S+") do
    table.insert(words, w)
  end
  local out = {}
  for _, r in ipairs(allData()) do
    local hay = (tostring(r.name) .. " " .. tostring(r.typeLine)):lower()
    local ok = #words > 0
    for _, w in ipairs(words) do
      if w:match("^[%d%*]+/[%d%*]+$") then
        ok = ok and r.pt == w
      else
        ok = ok and hay:find(w, 1, true) ~= nil
      end
    end
    if ok then
      table.insert(out, r)
      if #out >= MAX_RESULTS then
        break
      end
    end
  end
  return out
end

function Tokens.search(color, query)
  query = tostring(query or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if query == "" then
    status(color, "Type a token name first.")
    return
  end
  local mine = searchData(query)
  if #mine > 0 then
    for _, r in ipairs(mine) do
      if r.tpl == nil then
        r.tpl = buildTpl(r)
      end
    end
    results[color] = mine
    status(color, #mine .. " found. Click one to put it onto your battlefield.")
    render(color)
    return
  end
  status(color, "Searching for \"" .. query .. "\"...")
  WebRequest.get("https://" .. Importer.relayHost() .. "/tokens?q=" .. urlEncode(query), function(req)
    if req.is_error or (req.response_code and req.response_code >= 400) then
      status(color, "Search failed. Has the relay been updated with token search?")
      return
    end
    local body = req.text or ""
    local list = {}
    if body ~= "NONE" then
      for _, line in ipairs(Importer.splitPlain(body, "\n")) do
        local f = Importer.splitPlain(line, "\t")
        if f[1] == "TOKEN" and f[6] then
          table.insert(list, { name = f[3], typeLine = f[4], image = f[5], tpl = f[6] })
        end
      end
    end
    results[color] = list
    if #list == 0 then
      status(color, "No tokens found for \"" .. query .. "\". Try a simpler word, like \"zombie\".")
    else
      status(color, #list .. " found. Click one to put it onto your battlefield.")
    end
    render(color)
  end)
end

-- Put n copies of a token onto the seat's battlefield, face up, in a row.
-- Where a new token goes: the first open spot on the seat's battlefield, from the middle outward. Spots
-- handed out in the last few seconds count as taken (a token is still loading there). Two token batches made
-- at once (Squirrel Girl's Squirrel plus Chatterfang's) used to spawn on the same spot, inside each other and
-- inside the earlier tokens, and the physics kept shoving them apart.
local reserved = {}   -- [seat] = { { side, depth, at } }
local SPOT_W, SPOT_D = 2.7, 3.8
function Tokens.freeSpot(color)
  local s = TableSetup.seat(color)
  local r = TableSetup.region(color, "battlefield")
  if s == nil or r == nil then
    return nil
  end
  local now = os.clock()
  local res = {}
  for _, e in ipairs(reserved[color] or {}) do
    if now - e.at < 4 then
      table.insert(res, e)
    end
  end
  reserved[color] = res
  -- Cards already on this battlefield, in the area's own side/depth measure.
  local taken = {}
  for _, obj in ipairs(getObjects()) do
    if (obj.type == "Card" or obj.type == "Deck") and not obj.isDestroyed() and obj.held_by_color == nil then
      local p = obj.getPosition()
      local dx, dz = p.x - r.center.x, p.z - r.center.z
      local side = dx * s.right.x + dz * s.right.z
      local depth = dx * s.inward.x + dz * s.inward.z
      if math.abs(side) <= r.w / 2 + 1.5 and math.abs(depth) <= r.d / 2 + 2 then
        table.insert(taken, { side = side, depth = depth })
      end
    end
  end
  for _, e in ipairs(res) do
    table.insert(taken, e)
  end
  local maxS = math.floor((r.w / 2 - SPOT_W / 2) / SPOT_W)
  local rows = { 0, -SPOT_D, SPOT_D }
  local function open(side, depth)
    for _, t in ipairs(taken) do
      if math.abs(t.side - side) < SPOT_W * 0.8 and math.abs(t.depth - depth) < SPOT_D * 0.8 then
        return false
      end
    end
    return true
  end
  local pick
  for _, depth in ipairs(rows) do
    for k = 0, maxS do
      for _, side in ipairs(k == 0 and { 0 } or { k * SPOT_W, -k * SPOT_W }) do
        if pick == nil and open(side, depth) then
          pick = { side = side, depth = depth }
        end
      end
    end
  end
  -- A full battlefield: stagger on top of the middle rather than exactly inside another card.
  if pick == nil then
    local k = #res
    pick = { side = ((k % 7) - 3) * 0.6, depth = 0 }
  end
  table.insert(reserved[color], { side = pick.side, depth = pick.depth, at = now })
  return {
    x = r.center.x + s.right.x * pick.side + s.inward.x * pick.depth,
    y = TableSetup.SURFACE_TOP + 1.5,
    z = r.center.z + s.right.z * pick.side + s.inward.z * pick.depth,
  }
end

function Tokens.spawn(color, r, n, opts)
  if r.tpl == nil and r.entry then
    r.tpl = buildTpl(r)
  end
  -- Anointed Procession / Doubling Season: twice as many.
  if not (opts and opts.noMods) and Statics and Statics.tokenMultiplier then
    local m = Statics.tokenMultiplier(color)
    if m > 1 then
      printToAll("MTG > " .. color .. "'s token doubler: " .. n .. " " .. tostring(r.name) .. " becomes " .. (n * m) .. ".", { 0.55, 0.9, 0.6 })
      n = n * m
    end
  end
  local s = TableSetup.seat(color)
  local base = TableSetup.slot(color, "battlefield", 2)
  -- Token piles (pile.lua): one card standing for all n plain tokens.
  local piled = Pile ~= nil and Pile.wantsPile(r, n, opts)
  local made = piled and 1 or n
  local pileOff = piled and Pile.spawnOffset(color) or 0
  for k = 1, made do
    local id1, id2 = Importer.nextDeckId(), Importer.nextDeckId()
    local json = Importer.fillTemplate(r.tpl, id1, id2)
    json = Importer.replacePlain(json, '"Tags":["MTGCard"]', '"Tags":["MTGCard","Token"]')
    -- Each token on its own open spot (piles keep their own spread).
    local pos
    if not piled then
      local okf, spot = pcall(Tokens.freeSpot, color)
      pos = okf and spot or nil
    end
    if pos == nil then
      local off = piled and pileOff or (k - (n + 1) / 2) * 2.6
      pos = { x = base.x + s.right.x * off, y = base.y + 0.5, z = base.z + s.right.z * off }
    end
    spawnObjectJSON({
      json = json,
      position = pos,
      rotation = { 0, opts and opts.tapped and (s.yaw + 90) % 360 or s.yaw, 0 },
      callback_function = function(obj)
        obj.setName(r.name)
        if piled then
          Pile.set(obj, n)
        end
        Zones.presetFrom(obj, color)
        Zones.refresh(obj)
        -- Living weapon: attach the Equipment to the new Germ (only the first one, if a doubler made more).
        if opts and opts.onSpawn then
          Wait.time(function()
            if not obj.isDestroyed() then
              pcall(opts.onSpawn, obj)
            end
          end, 0.6)
        end
        if piled then
          Pile.announceExtra(obj, color, n)
          Pile.mergeSoon(2.0)
        end
        -- "create a 1/1 Goblin token with haste": no summoning sickness this turn.
        if opts and opts.haste and Counters and Counters.addTempKeyword then
          Wait.time(function()
            if not obj.isDestroyed() then
              Counters.addTempKeyword(obj, "haste")
            end
          end, 0.8)
        end
        -- Tapped and attacking: joins the attack (no attack triggers).
        if opts and opts.attacking and Combat and Combat.enterAttacking then
          Wait.time(function()
            if not obj.isDestroyed() then
              Combat.enterAttacking(obj, color, opts.from)
            end
          end, 0.6)
        end
      end,
    })
  end
  printToAll("MTG > " .. color .. " creates " .. n .. " " .. r.name .. " token" .. (n == 1 and "" or "s"), INFO)
end

---------------------------------------------------------------------------
-- Creating a token from rules text (effects.lua): "create a 2/2 black Zombie
-- creature token". spec = { pt = "2/2" or nil, words = { "zombie" },
-- colors = { B = true } }. The seat's decklist tokens are tried first, then
-- a relay search; the best match (power/toughness, type words, colors) is
-- spawned n times.
---------------------------------------------------------------------------

-- Colors in a token template's card data ("colors":["B","G"], escaped).
local function tplColors(tpl)
  local set = {}
  local a = tostring(tpl):find('colors\\":[', 1, true)
  if a then
    local b = tpl:find("]", a, true) or (a + 40)
    local seg = tpl:sub(a, b)
    for _, c in ipairs({ "W", "U", "B", "R", "G" }) do
      if seg:find('\\"' .. c .. '\\"', 1, true) then
        set[c] = true
      end
    end
  end
  return set
end

-- How well a token fits the spec (higher is better; nil = wrong token).
local function score(r, spec)
  local hay = (tostring(r.name) .. " " .. tostring(r.typeLine)):lower()
  for _, w in ipairs(spec.words) do
    if not hay:find(w, 1, true) then
      return nil
    end
  end
  local s = 0
  if spec.pt then
    if (r.pt and r.pt == spec.pt) or (r.pt == nil and r.tpl and tostring(r.tpl):find(spec.pt, 1, true)) then
      s = s + 2
    else
      return nil
    end
  end
  local have = r.colorsSet or tplColors(r.tpl)
  local same = true
  for _, c in ipairs({ "W", "U", "B", "R", "G" }) do
    if (have[c] or false) ~= (spec.colors[c] or false) then
      same = false
    end
  end
  if same then
    s = s + 3
  end
  -- The plain token over look-alikes: "Treasure" must not come out as "Sculpture Treasure" (a 1/1
  -- artifact creature). An exact name wins; extra name words and an unasked-for creature type lose.
  local want = table.concat(spec.words, " ")
  local nm = tostring(r.name):lower()
  if nm == want then
    s = s + 5
  end
  local extra = 0
  for _ in nm:gmatch("%S+") do
    extra = extra + 1
  end
  s = s - math.max(0, extra - #spec.words)
  if not spec.pt and not want:find("creature", 1, true) and tostring(r.typeLine):lower():find("creature", 1, true) then
    s = s - 4
  end
  return s
end

local function best(list, spec)
  local top, topScore
  for _, r in ipairs(list) do
    local sc = score(r, spec)
    if sc and (topScore == nil or sc > topScore) then
      top, topScore = r, sc
    end
  end
  return top
end

function Tokens.create(color, spec, n, sourceName, opts)
  -- Academy Manufactor: a Clue, Food or Treasure becomes one of each.
  if not (opts and opts.manufactor) and Statics and Statics.hasManufactor and Statics.hasManufactor(color) then
    local w = table.concat(spec.words or {}, " ")
    if w == "treasure" or w == "clue" or w == "food" then
      printToAll("MTG > Academy Manufactor: " .. n .. " " .. w .. " becomes " .. n .. " Clue, " .. n .. " Food and " .. n .. " Treasure.", { 0.55, 0.9, 0.6 })
      for _, word in ipairs({ "clue", "food", "treasure" }) do
        local o2 = {}
        for k, v in pairs(opts or {}) do
          o2[k] = v
        end
        o2.manufactor = true
        Tokens.create(color, { words = { word }, colors = {}, pt = spec.pt }, n, sourceName, o2)
      end
      return
    end
  end
  -- Chatterfang: as many 1/1 green Squirrels again (the doubler, if any, applies to those too).
  if not (opts and opts.noChatter) and Statics and Statics.chatterfang and Statics.chatterfang(color) then
    printToAll("MTG > Chatterfang: " .. n .. " more Squirrel token(s) with " .. tostring(table.concat(spec.words or {}, " ")) .. ".", { 0.55, 0.9, 0.6 })
    local o2 = {}
    for kk, vv in pairs(opts or {}) do
      o2[kk] = vv
    end
    o2.noChatter = true
    o2.tapped, o2.attacking, o2.haste = nil, nil, nil
    Tokens.create(color, { pt = "1/1", words = { "squirrel" }, colors = { G = true } }, n, "Chatterfang", o2)
  end
  local p = GameState.player(color)
  local fromDeck = best(p and p.deckTokens or {}, spec)
  if fromDeck then
    Tokens.spawn(color, fromDeck, n, opts)
    return
  end
  local builtIn = best(allData(), spec)
  if builtIn then
    Tokens.spawn(color, builtIn, n, opts)
    return
  end
  local query = ((spec.pt or "") .. " " .. table.concat(spec.words, " ")):gsub("^%s+", "")
  WebRequest.get("https://" .. Importer.relayHost() .. "/tokens?q=" .. urlEncode(query), function(req)
    local list = {}
    if not req.is_error and (req.response_code or 200) < 400 and req.text ~= "NONE" then
      for _, line in ipairs(Importer.splitPlain(req.text or "", "\n")) do
        local f = Importer.splitPlain(line, "\t")
        if f[1] == "TOKEN" and f[6] then
          table.insert(list, { name = f[3], typeLine = f[4], image = f[5], tpl = f[6] })
        end
      end
    end
    local r = best(list, spec)
    if r == nil then
      broadcastToColor(tostring(sourceName) .. ": couldn't find a \"" .. query
        .. "\" token. Make it with your TOKENS tile.", color, { 1, 0.6, 0.2 })
      return
    end
    Tokens.spawn(color, r, n, opts)
  end)
end

---------------------------------------------------------------------------
-- XML handlers
---------------------------------------------------------------------------

-- Show the tokens from this seat's imported decklist.
function Tokens.showDeck(c)
  local p = GameState.player(c)
  -- One entry per token (the same token listed twice shows once).
  local list, seen = {}, {}
  for _, tk in ipairs(p and p.deckTokens or {}) do
    local key = tostring(tk.image) .. "|" .. tostring(tk.name)
    if not seen[key] and #list < MAX_RESULTS then
      seen[key] = true
      table.insert(list, tk)
    end
  end
  results[c] = list
  if #list == 0 then
    status(c, "No tokens were in your imported decklist. Search for one above.")
  else
    status(c, "From your decklist: click one to put it onto your battlefield.")
  end
  render(c)
end

-- Open / close a seat's token panel (the TOKENS tile calls this). The first
-- time, it opens on the decklist's tokens if there are any.
function Tokens.toggle(c)
  open[c] = not open[c]
  UI.setAttribute("tokens_" .. c, "active", open[c] and "true" or "false")
  if open[c] then
    local p = GameState.player(c)
    if results[c] == nil and p and p.deckTokens and #p.deckTokens > 0 then
      Tokens.showDeck(c)
    else
      render(c)
    end
  end
end

function ui_tokenDeck(player, c)
  if c ~= player.color then
    return
  end
  Tokens.showDeck(c)
end

function ui_tokensClose(player, c)
  if c ~= player.color then
    return
  end
  open[c] = false
  UI.setAttribute("tokens_" .. c, "active", "false")
end

function ui_tokenText(player, value)
  text[player.color] = value
end

function ui_tokenSubmit(player, value)
  text[player.color] = value
  Tokens.search(player.color, value)
end

function ui_tokenSearch(player)
  Tokens.search(player.color, text[player.color])
end

function ui_tokenCopies(player, arg)
  local c, how = tostring(arg):match("^(%a+)_(%a+)$")
  if c ~= player.color then
    return
  end
  copies[c] = math.max(1, math.min(20, (copies[c] or 1) + (how == "plus" and 1 or -1)))
  UI.setValue("tokCopies_" .. c, "x" .. copies[c])
end

function ui_tokenPick(player, arg)
  local c, i = tostring(arg):match("^(%a+)_(%d+)$")
  if c ~= player.color then
    return
  end
  local r = results[c] and results[c][tonumber(i)]
  if r then
    Tokens.spawn(c, r, copies[c] or 1)
  end
end
