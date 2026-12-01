-- Module "merchants": what merchants sell for copper, as seen by this character.
-- The merchant's list is only readable while its window is open, so the section
-- grows with every merchant visited: one entry per merchant (`npcs`) and one per
-- item (`items`), never a per-visit history.
--
-- Forever's merchant window is the Mainline one (Blizzard_UIPanels_Game's TOC
-- loads [Family]\MerchantFrame.lua for camelot), which reads the list with
-- C_MerchantFrame.GetItemInfo; this module does the same.
local _, ns = ...

ns:NewModule("merchants")

local isOpen = false

local function section()
	local s = ns.DB:Section("merchants")
	s.npcs = s.npcs or {}
	s.items = s.items or {}
	return s
end

--- NPC ID of a creature GUID ("Creature-0-<server>-<instance>-<zone>-<npcID>-<spawn>"),
--- nil for anything else (players, game objects, no unit).
local function npcIDOf(guid)
	if type(guid) ~= "string" then
		return nil
	end
	local unitType, _, _, _, _, npcID = strsplit("-", guid)
	if unitType ~= "Creature" and unitType ~= "Vehicle" then
		return nil
	end
	return tonumber(npcID)
end

local FACTIONS = { Alliance = true, Horde = true }

local function itemIDAt(index)
	local itemID = GetMerchantItemID(index)
	if itemID then
		return itemID
	end
	local link = GetMerchantItemLink(index)
	return link and tonumber(link:match("item:(%d+)"))
end

--- Whether the merchant entry at `index` is bought with copper alone. Second result:
--- its info table.
local function copperOnly(index)
	local info = C_MerchantFrame.GetItemInfo(index)
	if not info or info.hasExtendedCost or info.currencyID then
		return false, info
	end
	if type(info.price) ~= "number" or info.price <= 0 then
		return false, info
	end
	if (GetMerchantItemCostInfo(index) or 0) > 0 then
		return false, info
	end
	return true, info
end

local function addNpc(list, npcID)
	for _, id in ipairs(list) do
		if id == npcID then
			return
		end
	end
	list[#list + 1] = npcID
	table.sort(list)
end

local function scan()
	if not isOpen then
		return
	end
	local npcID = npcIDOf(UnitGUID("npc"))
	if not npcID then
		ns.Log:Debug("merchants: merchant is not a creature: " .. tostring(UnitGUID("npc")))
		return
	end
	local s = section()
	local now = GetServerTime()
	local faction = UnitFactionGroup("npc")
	local map = C_Map.GetBestMapForUnit("player") -- nil where the map is unknown
	s.npcs[npcID] = { faction = FACTIONS[faction] and faction or "Neutral", map = map, seenAt = now }
	ns.DB:Name("npcs", npcID, (UnitName("npc")))
	local mapInfo = map and C_Map.GetMapInfo(map)
	ns.DB:Name("maps", map, mapInfo and mapInfo.name)

	local numItems, recorded = GetMerchantNumItems() or 0, 0
	for index = 1, numItems do
		local ok, info = copperOnly(index)
		local itemID = ok and itemIDAt(index)
		if itemID then
			local stack = (type(info.stackCount) == "number" and info.stackCount > 0) and info.stackCount or 1
			local entry = s.items[itemID]
			if not entry then
				entry = { price = info.price, stack = stack, npcs = {} }
				s.items[itemID] = entry
			elseif info.price / stack > entry.price / entry.stack then
				-- Keep the highest unit price: a reputation discount lowers what one
				-- character sees, and the undiscounted price is the one that holds.
				entry.price, entry.stack = info.price, stack
			end
			if type(info.numAvailable) == "number" and info.numAvailable >= 0 then
				entry.limited = true
			end
			addNpc(entry.npcs, npcID)
			ns.Items:Name(itemID)
			recorded = recorded + 1
		end
	end
	ns.DB:Touch(s)
	ns.Log:Debug(("merchants: npc %d, %d of %d items bought with copper"):format(npcID, recorded, numItems))
end

ns:On("MERCHANT_SHOW", function()
	isOpen = true
	scan()
end)
ns:On("MERCHANT_UPDATE", function()
	if isOpen then
		ns:Debounce("merchants.scan", 0.5, scan)
	end
end)
ns:On("MERCHANT_CLOSED", function()
	isOpen = false
end)

ns.SelfTest:Register("merchants: recorded data is consistent (after a merchant visit)", function()
	local s = ns.DB:Peek("merchants")
	if not s then
		return -- no merchant visited yet with the addon
	end
	for itemID, entry in pairs(s.items) do
		assert(entry.price > 0 and entry.stack > 0, "item " .. itemID .. ": price/stack")
		assert(#entry.npcs > 0, "item " .. itemID .. " has no merchant")
		for _, npcID in ipairs(entry.npcs) do
			assert(s.npcs[npcID], ("item %d: merchant %d not in npcs"):format(itemID, npcID))
		end
	end
end)

-- The scan relies on the merchant being the "npc" unit with a creature GUID, on
-- C_MerchantFrame.GetItemInfo's shape, and on GetMerchantItemID agreeing with the
-- item link. Check them against the open merchant window.
ns.SelfTest:Register("merchants: the open merchant's list reads as expected (with a merchant window open)", function()
	if not isOpen then
		return
	end
	local guid = UnitGUID("npc")
	local npcID = npcIDOf(guid)
	assert(npcID, "merchant GUID has no NPC ID: " .. tostring(guid))
	local s = ns.DB:Peek("merchants")
	assert(s and s.npcs[npcID], "open merchant " .. npcID .. " was not recorded")
	local numItems = GetMerchantNumItems()
	assert(type(numItems) == "number", "GetMerchantNumItems: " .. tostring(numItems))
	for index = 1, numItems do
		local ok, info = copperOnly(index)
		assert(type(info) == "table", "C_MerchantFrame.GetItemInfo(" .. index .. "): " .. tostring(info))
		assert(type(info.price) == "number", ("item %d: price %s"):format(index, tostring(info.price)))
		assert(type(info.stackCount) == "number", ("item %d: stackCount %s"):format(index, tostring(info.stackCount)))
		assert(
			type(info.numAvailable) == "number",
			("item %d: numAvailable %s"):format(index, tostring(info.numAvailable))
		)
		local itemID = GetMerchantItemID(index)
		local link = GetMerchantItemLink(index)
		local linkID = link and tonumber(link:match("item:(%d+)"))
		if itemID and linkID then
			assert(itemID == linkID, ("item %d: GetMerchantItemID %d, link %d"):format(index, itemID, linkID))
		end
		local entry = ok and itemID and s.items[itemID]
		if ok and itemID then
			assert(entry, ("item %d (%d) not recorded"):format(index, itemID))
			assert(
				entry.price / entry.stack >= info.price / math.max(info.stackCount, 1),
				("item %d: recorded unit price below the shown one"):format(itemID)
			)
		end
	end
end)
