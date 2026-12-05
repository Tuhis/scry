-- Module "itemInfo": what WoW: Forever's own items are and do (stats and tooltip
-- lines), as the game client knows them. Game data rather than character state,
-- kept per character like "merchants" so that every sender's section can be merged.
--
-- Only item IDs from FIRST_ID on are recorded: Classic's items (below 25000) are
-- covered by Battle.net's game data API, Forever's are not (docs/DATA_CONTRACT.md,
-- "Item info"). Items reach the section two ways:
--   * seen: equipment, bags, bank, merchants, loot windows, loot rolls, every item
--     tooltip shown, item links in chat, and any item data the client receives;
--   * looked up: a walk over FIRST_ID..LAST_ID with C_Item.GetItemInfoInstant
--     (client-local, no server traffic) finds the items the client knows of, and
--     the ones not cached yet are requested from the server, one per second,
--     never in combat (setting itemInfoLookup). An item the server has no data
--     for is not asked for again for a week (ScryCache.itemInfoUnavailable).
-- An item is written only once the client has its data; an incomplete read is
-- retried, never written.
--
-- The items are split across the account's characters: an item goes into the
-- logged-in character's section only when no character on the account has the same
-- data for it already (in the same language). Without that every character would
-- carry its own copy of every item. Readers merge all sections, newest seenAt wins.
--
-- A character's items are kept in buckets of BUCKET_SIZE IDs, each a section of its
-- own: itemInfo_274 holds items 274000-274999. Readers get a section whole whenever
-- its updatedAt changes, and the Mumisija bot gets it at a few KB a second, so a
-- new item must not make the whole table new: only its bucket changes.
local _, ns = ...

local ItemInfo = ns:NewModule("itemInfo")
ns.ItemInfo = ItemInfo

local FIRST_ID = 25000 -- Classic's items end below this (highest in game data: 24xxx)
local LAST_ID = 400000 -- end of the walk; the highest Forever item known is 287068
ItemInfo.FIRST_ID, ItemInfo.LAST_ID = FIRST_ID, LAST_ID

local BUCKET_SIZE = 1000 -- item IDs per section
local PREFIX = "itemInfo_"

local WALK_DELAY = 15 -- seconds after login before the walk starts
local WALK_STEP = 2500 -- IDs per walk tick
local WALK_INTERVAL = 0.1
local PUMP_INTERVAL = 0.5
local READS_PER_PUMP = 10 -- tooltips built per pump tick (client-local)
local REQUEST_INTERVAL = 1 -- seconds between server requests: at most 1 per second
local RETRY_UNAVAILABLE = 7 * 86400 -- seconds before asking again about an item the server had no data for
local MAX_IN_FLIGHT = 4 -- server requests awaiting an answer
local REQUEST_TIMEOUT = 30 -- seconds; an unanswered request counts as failed
local SETTLE = 1 -- seconds between the item data arriving and reading the tooltip

-- Session state (not saved). status[itemID]: "walk" (queued by the walk), "queued"
-- (seen by the character), "requested", "done", "failed".
local status = {}
local seenQueue, walkQueue = {}, {} -- FIFO lists of item IDs; seen items go first
local inFlight, inFlightCount = {}, 0 -- itemID -> GetTime() of the request
local pumping = false
local lastRequestAt = nil -- GetTime() of the last server request
---@class ScryItemWalk
---@field next number next item ID to look at
---@field found number items the client knows of
---@field lowest number?
---@field highest number?
---@field byBand table<number, number> items per 10000 IDs
---@field done boolean?
---@field paused boolean?
---@type ScryItemWalk?
local walk = nil
local stats = { recorded = 0, unchanged = 0, failed = 0, requested = 0 }
ItemInfo.stats = stats

-- itemID -> GetServerTime() when the server last had no data for it. Kept in the
-- ScryCache SavedVariable (account-wide, not part of the data contract) so the walk
-- does not ask about the same hidden items every session.
local function unavailable()
	if type(ScryCache) ~= "table" then
		ScryCache = {}
	end
	if type(ScryCache.itemInfoUnavailable) ~= "table" then
		ScryCache.itemInfoUnavailable = {}
	end
	return ScryCache.itemInfoUnavailable
end

local function recentlyUnavailable(itemID)
	local at = unavailable()[itemID]
	return type(at) == "number" and GetServerTime() - at < RETRY_UNAVAILABLE
end

local function lookupEnabled()
	return ns.Config:Get("itemInfoLookup")
end

local function secret(value)
	return issecretvalue(value)
end

--- The section item `itemID` is kept in, e.g. "itemInfo_274" for 274638.
local function bucketName(itemID)
	return PREFIX .. math.floor(itemID / BUCKET_SIZE)
end
ItemInfo.BucketName = bucketName

local function isBucket(key)
	return type(key) == "string" and key:match("^itemInfo_%d+$") ~= nil
end
ItemInfo.IsBucket = isBucket

local function section(itemID)
	local s = ns.DB:Section(bucketName(itemID))
	local locale = GetLocale()
	if s.locale ~= locale or type(s.items) ~= "table" then
		-- Names and lines are in the client's language: start over when it changes.
		s.locale = locale
		s.items = {}
		ns.DB:Touch(s)
	end
	return s
end

-- itemID -> the newest entry any character on the account has, in this language.
local latestByID = nil

local function latest(itemID)
	if not latestByID then
		latestByID = {}
		local locale = GetLocale()
		for _, char in pairs(ns.DB.db.characters) do
			if type(char) == "table" then
				for key, s in pairs(char) do
					if isBucket(key) and type(s) == "table" and s.locale == locale and type(s.items) == "table" then
						for id, entry in pairs(s.items) do
							local known = latestByID[id]
							if type(entry) == "table" and (not known or (entry.seenAt or 0) > (known.seenAt or 0)) then
								latestByID[id] = entry
							end
						end
					end
				end
			end
		end
	end
	return latestByID[itemID]
end

--- Whether `itemID` is one of Forever's own items (by ID).
function ItemInfo:InRange(itemID)
	return type(itemID) == "number" and not secret(itemID) and itemID >= FIRST_ID and itemID <= LAST_ID
end

-- Reading ----------------------------------------------------------------------

--- A line colour as rrggbb. A line without one is drawn in NORMAL_FONT_COLOR
--- (TooltipDataHandlerMixin:AddLineDataText), so that is what it is recorded as.
local function hexColor(color)
	if type(color) ~= "table" then
		color = NORMAL_FONT_COLOR
	end
	local r, g, b = color.r, color.g, color.b
	if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
		return "ffd100" -- NORMAL_FONT_COLOR's value, should the client not have it
	end
	local function byte(v)
		return math.floor(math.max(0, math.min(1, v)) * 255 + 0.5)
	end
	return ("%02x%02x%02x"):format(byte(r), byte(g), byte(b))
end

local function text(value)
	if type(value) == "string" and not secret(value) and value ~= "" then
		return value
	end
	return nil
end

--- The tooltip as the game draws it: lines with text, in order, colours as rrggbb
--- (absent for white). Nil when the client has no tooltip data for the item.
local function readLines(itemID)
	local data = C_TooltipInfo.GetItemByID(itemID)
	if type(data) ~= "table" or type(data.lines) ~= "table" or not data.lines[1] then
		return nil
	end
	local lines = {}
	for _, line in ipairs(data.lines) do
		-- The sell price line is drawn as coins, not text: sellPrice has it.
		if line.type ~= Enum.TooltipDataLineType.SellPrice then
			local left, right = text(line.leftText), text(line.rightText)
			if left or right then
				local out = { left = left or "" }
				local leftColor = hexColor(line.leftColor)
				if leftColor ~= "ffffff" then
					out.leftColor = leftColor
				end
				if right then
					out.right = right
					local rightColor = hexColor(line.rightColor)
					if rightColor ~= "ffffff" then
						out.rightColor = rightColor
					end
				end
				lines[#lines + 1] = out
			end
		end
	end
	return lines
end

local function readStats(link)
	local out = {}
	local raw = C_Item.GetItemStats(link)
	if type(raw) == "table" then
		for key, value in pairs(raw) do
			if type(key) == "string" and type(value) == "number" and value == value then
				out[key] = value
			end
		end
	end
	return out
end

--- Everything the section stores about an item, or nil when the client does not
--- have its data (yet).
local function read(itemID)
	if not C_Item.IsItemDataCachedByID(itemID) then
		return nil
	end
	local name, link, quality, itemLevel, minLevel, _, _, _, equipLoc, _, sellPrice, classID, subclassID, bindType =
		C_Item.GetItemInfo(itemID)
	if not text(name) or not text(link) or type(classID) ~= "number" or type(subclassID) ~= "number" then
		return nil
	end
	local lines = readLines(itemID)
	if not lines or not lines[1] then
		return nil
	end
	if lines[1].left ~= name then
		ns.Log:Debug(("itemInfo: %d: first tooltip line %q is not the name %q"):format(itemID, lines[1].left, name))
	end
	---@type number?
	local q = quality -- GetItemInfo's; GetItemQualityByID can be nil even for cached items
	if type(q) ~= "number" then
		q = C_Item.GetItemQualityByID(itemID)
	end
	local entry = {
		name = name,
		quality = type(q) == "number" and q or nil,
		itemLevel = type(itemLevel) == "number" and itemLevel or 0,
		requiredLevel = (type(minLevel) == "number" and minLevel > 0) and minLevel or nil,
		classID = classID,
		subclassID = subclassID,
		-- Forever reports INVTYPE_NON_EQUIP_IGNORE for every item that is not worn.
		equipLoc = equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE" and text(equipLoc) or nil,
		bindType = type(bindType) == "number" and bindType or 0,
		sellPrice = (type(sellPrice) == "number" and sellPrice > 0) and sellPrice or nil,
		stats = readStats(link),
		lines = lines,
	}
	return entry
end

-- Keys left out of a comparison: when the entry was written, and the line colours,
-- which depend on the character (an unmet requirement is red).
local SKIP_ALWAYS = { seenAt = true }
local SKIP_COLOURS = { seenAt = true, leftColor = true, rightColor = true }

local function same(a, b, skip)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	skip = skip or SKIP_ALWAYS
	for k, v in pairs(a) do
		if not skip[k] and not same(v, b[k], skip) then
			return false
		end
	end
	for k in pairs(b) do
		if not skip[k] and a[k] == nil then
			return false
		end
	end
	return true
end

--- Read the item and write it when it is new or changed. Returns false when the
--- client does not have the item's data.
local function record(itemID)
	local entry = read(itemID)
	if not entry then
		return false
	end
	status[itemID] = "done"
	unavailable()[itemID] = nil
	-- Unchanged when it matches the newest entry on the account apart from colours,
	-- or exactly matches this character's own entry. Without the second test, two
	-- characters whose tooltips differ (an "Already known" line) would rewrite
	-- their entries every session, each newer than the other's.
	local own = ns.DB:Peek(bucketName(itemID))
	own = own and own.locale == GetLocale() and type(own.items) == "table" and own.items[itemID]
	if same(entry, latest(itemID), SKIP_COLOURS) or same(entry, own) then
		stats.unchanged = stats.unchanged + 1
		return true
	end
	local s = section(itemID)
	entry.seenAt = GetServerTime()
	s.items[itemID] = entry
	latestByID[itemID] = entry
	ns.DB:Name("items", itemID, entry.name)
	ns.DB:Touch(s)
	stats.recorded = stats.recorded + 1
	return true
end

-- Queue and server requests -------------------------------------------------------

local pump

local function ensurePump()
	if not pumping then
		pumping = true
		ns:After(PUMP_INTERVAL, pump)
	end
end

local function fail(itemID)
	status[itemID] = "failed"
	stats.failed = stats.failed + 1
end

local function finishRequest(itemID)
	if inFlight[itemID] then
		inFlight[itemID] = nil
		inFlightCount = inFlightCount - 1
	end
end

--- Handle one queued item. Returns "read", "requested", "skipped" or "blocked"
--- (no request budget left: the item stays queued).
local function process(itemID, canRequest)
	local st = status[itemID]
	if st ~= "queued" and st ~= "walk" then
		return "skipped"
	end
	if C_Item.IsItemDataCachedByID(itemID) then
		if not record(itemID) then
			fail(itemID)
		end
		return "read"
	end
	if not canRequest then
		return "blocked"
	end
	status[itemID] = "requested"
	lastRequestAt = GetTime()
	inFlight[itemID] = GetTime()
	inFlightCount = inFlightCount + 1
	stats.requested = stats.requested + 1
	C_Item.RequestLoadItemDataByID(itemID)
	return "requested"
end

pump = function()
	pumping = false
	if not InCombatLockdown() then
		local now = GetTime()
		for itemID, at in pairs(inFlight) do
			if now - at > REQUEST_TIMEOUT then
				finishRequest(itemID)
				fail(itemID)
			end
		end
		local reads = 0
		for _, queue in ipairs({ seenQueue, walkQueue }) do
			local allowRequests = queue == seenQueue or lookupEnabled()
			while queue[1] and reads < READS_PER_PUMP do
				local canRequest = allowRequests
					and inFlightCount < MAX_IN_FLIGHT
					and (not lastRequestAt or GetTime() - lastRequestAt >= REQUEST_INTERVAL)
				local result = process(queue[1], canRequest)
				if result == "blocked" then
					break
				end
				table.remove(queue, 1)
				if result == "read" then
					reads = reads + 1
				end
			end
		end
	end
	if seenQueue[1] or (walkQueue[1] and lookupEnabled()) or inFlightCount > 0 then
		ensurePump()
	end
end

local function enqueue(queue, itemID)
	status[itemID] = queue == walkQueue and "walk" or "queued"
	queue[#queue + 1] = itemID
	ensurePump()
end

--- An item the character came across. Recorded once per session (re-read on the
--- first sighting each session, which catches hotfixed items).
function ItemInfo:See(itemID)
	if not self:InRange(itemID) then
		return
	end
	local st = status[itemID]
	-- An item the walk queued moves ahead; its copy in walkQueue is then skipped.
	if st == nil or st == "failed" or st == "walk" then
		enqueue(seenQueue, itemID)
	end
end

local function itemIDOfLink(link)
	if type(link) ~= "string" or secret(link) then
		return nil
	end
	return tonumber(link:match("|Hitem:(%d+)"))
end

--- Every item linked in `text` (chat messages, loot messages).
function ItemInfo:SeeLinks(message)
	if type(message) ~= "string" or secret(message) then
		return
	end
	for id in message:gmatch("|Hitem:(%d+)") do
		self:See(tonumber(id))
	end
end

local function onItemData(itemID, success)
	if type(itemID) ~= "number" or secret(itemID) then
		return
	end
	if inFlight[itemID] then
		finishRequest(itemID)
		if success then
			ns:After(SETTLE, function()
				if status[itemID] == "requested" and not record(itemID) then
					fail(itemID)
				end
			end)
		else
			-- No data for the client: hidden until revealed, or no such item. The
			-- walk asks again after RETRY_UNAVAILABLE; a sighting still reads it.
			unavailable()[itemID] = GetServerTime()
			fail(itemID)
		end
		ensurePump()
	elseif success then
		-- Item data the client loaded for something else (the UI, another addon).
		ItemInfo:See(itemID)
	end
end

-- The walk -----------------------------------------------------------------------

---@param w ScryItemWalk
local function walkSummary(w)
	local bands = {}
	for band in pairs(w.byBand) do
		bands[#bands + 1] = band
	end
	table.sort(bands)
	for i, band in ipairs(bands) do
		bands[i] = ("%d-%d: %d"):format(band, band + 9999, w.byBand[band])
	end
	ns.Log:Info(
		("itemInfo: walk %d-%d found %d items (lowest %s, highest %s); by ID band: %s"):format(
			FIRST_ID,
			LAST_ID,
			w.found,
			tostring(w.lowest),
			tostring(w.highest),
			table.concat(bands, ", ")
		)
	)
end

local function walkStep()
	if not walk or walk.done then
		return
	end
	if not lookupEnabled() then
		walk.paused = true
		return
	end
	if InCombatLockdown() then
		ns:After(1, walkStep)
		return
	end
	local last = math.min(walk.next + WALK_STEP - 1, LAST_ID)
	for itemID = walk.next, last do
		if C_Item.GetItemInfoInstant(itemID) then
			walk.found = walk.found + 1
			walk.lowest = walk.lowest or itemID
			walk.highest = itemID
			local band = math.floor(itemID / 10000) * 10000
			walk.byBand[band] = (walk.byBand[band] or 0) + 1
			-- Recorded items are only re-read when that is free (cached); the rest
			-- is requested. Seen items are already handled.
			local cached = C_Item.IsItemDataCachedByID(itemID)
			if status[itemID] == nil and (cached or (not latest(itemID) and not recentlyUnavailable(itemID))) then
				enqueue(walkQueue, itemID)
			end
		end
	end
	walk.next = last + 1
	if walk.next > LAST_ID then
		walk.done = true
		walkSummary(walk)
		return
	end
	ns:After(WALK_INTERVAL, walkStep)
end

local function startWalk()
	if walk then
		if walk.paused and not walk.done then
			walk.paused = false
			walkStep()
		end
		return
	end
	walk = { next = FIRST_ID, found = 0, byBand = {} }
	walkStep()
end

--- Scry 0.5.0 kept a character's items in one section, "itemInfo": split it into
--- buckets. Entries keep their seenAt; each bucket is new as of the move.
local function migrate(char)
	local old = char.itemInfo
	if old == nil then
		return
	end
	char.itemInfo = nil
	latestByID = nil
	if type(old) ~= "table" or type(old.items) ~= "table" or type(old.locale) ~= "string" then
		return
	end
	for itemID, entry in pairs(old.items) do
		if type(itemID) == "number" and type(entry) == "table" then
			local key = bucketName(itemID)
			local s = char[key]
			if type(s) ~= "table" then
				s = { locale = old.locale, items = {} }
				char[key] = s
			end
			if s.locale == old.locale and type(s.items) == "table" then
				s.items[itemID] = entry
				ns.DB:Touch(s)
			end
		end
	end
end

function ItemInfo:OnLogin()
	local char = ns.DB.db.characters[ns.DB:CharKey()]
	if type(char) == "table" then
		migrate(char)
		-- A character whose client language changed drops its items now, not at its
		-- next write: it may never write when other characters already have everything.
		local locale = GetLocale()
		for key, s in pairs(char) do
			if isBucket(key) and type(s) == "table" and (s.locale ~= locale or type(s.items) ~= "table") then
				s.locale = locale
				s.items = {}
				ns.DB:Touch(s)
				latestByID = nil
			end
		end
	end
	ns:After(WALK_DELAY, function()
		if lookupEnabled() then
			startWalk()
		end
	end)
	ns.Config:OnChange("itemInfoLookup", function(on)
		if on then
			startWalk()
			ensurePump()
		end
	end)
end

--- Progress of this session, for /scry status and the selftests.
function ItemInfo:Progress()
	local pending = #seenQueue + #walkQueue
	return {
		walked = walk and (walk.done and "done" or (walk.next - FIRST_ID) .. "/" .. (LAST_ID - FIRST_ID + 1))
			or "not started",
		found = walk and walk.found or 0,
		pending = pending,
		inFlight = inFlightCount,
		recorded = stats.recorded,
		unchanged = stats.unchanged,
		failed = stats.failed,
		requested = stats.requested,
	}
end

-- Sightings ------------------------------------------------------------------------

ns:On("GET_ITEM_INFO_RECEIVED", onItemData)
ns:On("ITEM_DATA_LOAD_RESULT", onItemData)

ns:On("LOOT_READY", function()
	for slot = 1, GetNumLootItems() or 0 do
		ItemInfo:See(itemIDOfLink(GetLootSlotLink(slot)))
	end
end)

ns:On("START_LOOT_ROLL", function(rollID)
	ItemInfo:See(itemIDOfLink(GetLootRollItemLink(rollID)))
end)

-- Chat text is a secret value during chat lockdown (SecretInChatMessagingLockdown);
-- SeeLinks skips it then.
for _, event in ipairs({
	"CHAT_MSG_SAY",
	"CHAT_MSG_YELL",
	"CHAT_MSG_WHISPER",
	"CHAT_MSG_WHISPER_INFORM",
	"CHAT_MSG_BN_WHISPER",
	"CHAT_MSG_GUILD",
	"CHAT_MSG_OFFICER",
	"CHAT_MSG_PARTY",
	"CHAT_MSG_PARTY_LEADER",
	"CHAT_MSG_RAID",
	"CHAT_MSG_RAID_LEADER",
	"CHAT_MSG_RAID_WARNING",
	"CHAT_MSG_INSTANCE_CHAT",
	"CHAT_MSG_INSTANCE_CHAT_LEADER",
	"CHAT_MSG_CHANNEL",
	"CHAT_MSG_LOOT",
	"CHAT_MSG_TRADESKILLS",
}) do
	ns:On(event, function(message)
		ItemInfo:SeeLinks(message)
	end)
end

-- Every item tooltip the game shows (hovered items, links clicked in chat, ...) goes
-- through Blizzard's tooltip data processor; tooltipData.id is the item ID.
TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(_, tooltipData)
	ns.safecall(function()
		if type(tooltipData) == "table" then
			ItemInfo:See(tooltipData.id)
		end
	end)
end)

-- Selftests -------------------------------------------------------------------------

ns.SelfTest:Register("itemInfo: the client APIs it reads exist", function()
	assert(type(C_TooltipInfo.GetItemByID) == "function", "C_TooltipInfo.GetItemByID is missing")
	assert(type(C_Item.GetItemInfoInstant) == "function", "C_Item.GetItemInfoInstant is missing")
	assert(type(C_Item.GetItemStats) == "function", "C_Item.GetItemStats is missing")
	assert(type(TooltipDataProcessor) == "table", "TooltipDataProcessor is missing")
end)

-- An equipped item is cached at login: its tooltip must read as the game draws it.
ns.SelfTest:Register("itemInfo: an equipped item's tooltip reads (any item ID)", function()
	for slot = 1, 19 do
		local itemID = GetInventoryItemID("player", slot)
		if itemID and C_Item.IsItemDataCachedByID(itemID) then
			local entry = read(itemID)
			assert(entry, "item " .. itemID .. " is cached but did not read")
			assert(entry.lines[1].left == entry.name, ("item %d: first line %q"):format(itemID, entry.lines[1].left))
			return
		end
	end
	error("no cached equipped item to read")
end)

ns.SelfTest:Register("itemInfo: recorded entries are complete", function()
	local char = ns.DB.db.characters[ns.DB:CharKey()]
	if not char then
		return -- nothing recorded yet
	end
	assert(char.itemInfo == nil, "the single itemInfo section of 0.5.0 is still there")
	for key, s in pairs(char) do
		if isBucket(key) then
			assert(s.locale == GetLocale(), key .. ": locale " .. tostring(s.locale))
			for itemID, entry in pairs(s.items) do
				assert(itemID >= FIRST_ID, "item " .. itemID .. " is below FIRST_ID")
				assert(bucketName(itemID) == key, "item " .. itemID .. " is in " .. key)
				assert(type(entry.name) == "string" and entry.name ~= "", "item " .. itemID .. ": name")
				assert(#entry.lines > 0, "item " .. itemID .. ": no lines")
				for i, line in ipairs(entry.lines) do
					assert(line.left ~= "" or line.right, ("item %d line %d is empty"):format(itemID, i))
				end
			end
		end
	end
end)

-- The walk's upper end must stay well above the highest item the client knows.
ns.SelfTest:Register("itemInfo: the walk ends well above the highest item (after the walk)", function()
	if not (walk and walk.done) then
		return
	end
	assert(walk.found > 0, "the walk found no items from " .. FIRST_ID)
	assert(walk.highest < LAST_ID - 50000, "highest item " .. walk.highest .. " is close to LAST_ID " .. LAST_ID)
end)
