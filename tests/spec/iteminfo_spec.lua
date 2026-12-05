local Wow = require("tests.wow")

local GUID = "Player-1234-0ABCDEF0"
local WHITE, GREEN, BLUE = { 1, 1, 1 }, { 0.118, 1, 0 }, { 0, 0.439, 0.867 }

-- A piece of Forever gear, as the client describes it once its data is loaded.
local function pauldrons(extra)
	local item = {
		name = "Sandfury Pauldrons",
		quality = 3,
		itemLevel = 44,
		minLevel = 39,
		equipLoc = "INVTYPE_SHOULDER",
		classID = 4,
		subclassID = 3,
		bindType = 1,
		sellPrice = 1532,
		stats = { ITEM_MOD_AGILITY_SHORT = 9, ITEM_MOD_STAMINA_SHORT = 8, RESISTANCE0_NAME = 220 },
		lines = {
			{ leftText = "Sandfury Pauldrons", leftColor = BLUE, type = 22 },
			{ leftText = "Binds when picked up", leftColor = WHITE, type = 20 },
			{ leftText = "Shoulder", leftColor = WHITE, rightText = "Mail", rightColor = WHITE, type = 21 },
			{ leftText = "220 Armor", leftColor = WHITE },
			{ leftText = "", type = 1 }, -- blank line
			{ leftText = "Requires Level 39" }, -- no colour: drawn in NORMAL_FONT_COLOR
			{ leftText = "Equip: Improves your chance to hit by 1%.", leftColor = GREEN, type = 45 },
			{ leftText = "", type = 11, price = 1532 }, -- the sell price, drawn as coins
		},
	}
	for k, v in pairs(extra or {}) do
		item[k] = v
	end
	return item
end

local EXPECTED_LINES = {
	{ left = "Sandfury Pauldrons", leftColor = "0070dd" },
	{ left = "Binds when picked up" },
	{ left = "Shoulder", right = "Mail" },
	{ left = "220 Armor" },
	{ left = "Requires Level 39", leftColor = "ffd100" },
	{ left = "Equip: Improves your chance to hit by 1%.", leftColor = "1eff00" },
}

local function bucketOf(itemID)
	return "itemInfo_" .. math.floor(itemID / 1000)
end

-- The section item `itemID` is kept in, for character `guid` (default GUID).
local function section(wow, itemID, guid)
	local char = wow.env.ScryDB.characters[guid or GUID]
	return char and char[bucketOf(itemID)]
end

local function entry(wow, itemID, guid)
	local s = section(wow, itemID, guid)
	return s and s.items[itemID]
end

-- Every item of a character, from all its buckets.
local function allItems(wow, guid)
	local out = {}
	local char = wow.env.ScryDB.characters[guid or GUID] or {}
	for key, s in pairs(char) do
		if key:match("^itemInfo_%d+$") then
			for id, e in pairs(s.items) do
				out[id] = e
			end
		end
	end
	return out
end

--- Answer every outstanding item request the way the server does.
local function serve(wow)
	local requests = wow.itemRequests
	wow.itemRequests = {}
	for _, itemID in ipairs(requests) do
		local item = wow.state.items[itemID]
		local ok = item ~= nil and not item.hidden
		if ok then
			item.cached = true
		end
		wow:fire("ITEM_DATA_LOAD_RESULT", itemID, ok)
		wow:fire("GET_ITEM_INFO_RECEIVED", itemID, ok)
	end
	return requests
end

local function count(t)
	local n = 0
	for _ in pairs(t or {}) do
		n = n + 1
	end
	return n
end

describe("module: itemInfo", function()
	it("records nothing for Classic's items", function()
		local wow = Wow.new():login()
		wow:advance(120)
		wow:hoverItem(2589)
		wow:advance(5)
		wow:assertNoErrors()
		assert.same({}, allItems(wow))
		assert.same({}, wow.itemRequests)
	end)

	it("records an equipped Forever item with its stats and tooltip lines", function()
		local wow = Wow.new({
			locale = "enGB",
			items = { [274638] = pauldrons() },
			equipment = {
				[3] = { id = 274638, link = "|cff0070dd|Hitem:274638::::::::40:::::|h[Sandfury Pauldrons]|h|r" },
			},
		}):login()
		wow:advance(1)
		wow:assertNoErrors()
		local s = section(wow, 274638)
		assert.equals("enGB", s.locale)
		assert.same({
			name = "Sandfury Pauldrons",
			quality = 3,
			itemLevel = 44,
			requiredLevel = 39,
			classID = 4,
			subclassID = 3,
			equipLoc = "INVTYPE_SHOULDER",
			bindType = 1,
			sellPrice = 1532,
			stats = { ITEM_MOD_AGILITY_SHORT = 9, ITEM_MOD_STAMINA_SHORT = 8, RESISTANCE0_NAME = 220 },
			lines = EXPECTED_LINES,
			seenAt = 1700000000,
		}, s.items[274638])
		assert.equals(1700000000, s.updatedAt)
		assert.equals("Sandfury Pauldrons", wow.env.ScryDB.names.items[274638])
	end)

	it("leaves out what an item does not have", function()
		local wow = Wow.new({ items = { [263992] = { name = "Overseer's Keyring", classID = 12, bindType = 4 } } })
			:login()
		wow:hoverItem(263992)
		wow:advance(1)
		assert.same({
			name = "Overseer's Keyring",
			quality = 1,
			itemLevel = 1,
			classID = 12,
			subclassID = 0,
			bindType = 4,
			stats = {},
			lines = { { left = "Overseer's Keyring" } },
			seenAt = 1700000000,
		}, entry(wow, 263992))
	end)

	it("records the WoW Token, which has no item class (-1)", function()
		local wow = Wow.new({
			items = { [122284] = { name = "WoW Token", quality = 8, classID = -1, subclassID = -1, bindType = 1 } },
		}):login()
		wow:hoverItem(122284)
		wow:advance(1)
		wow:assertNoErrors()
		assert.equals(-1, entry(wow, 122284).classID)
		assert.equals(-1, entry(wow, 122284).subclassID)
		assert.is_nil(entry(wow, 122284).equipLoc)
	end)

	it("records items seen in tooltips, chat links, loot windows and loot rolls", function()
		local wow = Wow.new({
			items = {
				[276737] = { name = "Cloak of the Tidemistress" },
				[276736] = { name = "Seascale Bracers" },
				[276735] = { name = "Tidesong Wand" },
				[276734] = { name = "Wrex's Pinky Ring" },
				[276733] = { name = "Grips of Control" },
			},
			loot = { false, "|cff1eff00|Hitem:276736::::::::40:::::|h[Seascale Bracers]|h|r" },
			lootRolls = { [7] = "|cff0070dd|Hitem:276735::::::::40:::::|h[Tidesong Wand]|h|r" },
		}):login()
		wow:hoverItem(276737)
		wow:fire("LOOT_READY", false)
		wow:fire("START_LOOT_ROLL", 7, 60000, nil)
		wow:fire(
			"CHAT_MSG_GUILD",
			"anyone need |cff0070dd|Hitem:276734::::::::40:::::|h[Wrex's Pinky Ring]|h|r?",
			"Thrall"
		)
		-- Chat text is secret in chat lockdown: it must be left alone.
		local secretMessage = "|cff0070dd|Hitem:276733::::::::40:::::|h[Grips of Control]|h|r"
		wow.state.secretValues[secretMessage] = true
		wow:fire("CHAT_MSG_PARTY", secretMessage, "Jaina")
		wow:advance(2)
		wow:assertNoErrors()
		for _, itemID in ipairs({ 276737, 276736, 276735, 276734 }) do
			assert.is_table(entry(wow, itemID), "item " .. itemID)
		end
		assert.is_nil(entry(wow, 276733))
	end)

	it("looks up items nobody has seen, throttled, and writes them only once loaded", function()
		local items = {}
		for i = 1, 10 do
			items[270000 + i] = { name = "Forever Item " .. i, cached = false }
		end
		local wow = Wow.new({ items = items }):login()
		wow:advance(14)
		assert.same({}, wow.itemRequests) -- the walk waits after login
		wow:advance(30) -- the walk has passed 270010
		local requested = #wow.itemRequests
		assert.is_true(requested >= 1 and requested <= 4, "requests in flight: " .. requested)
		assert.same({}, allItems(wow)) -- nothing written before the data arrives
		serve(wow)
		wow:advance(1) -- the tooltip is read a moment after the data arrives
		assert.equals(requested, count(allItems(wow)))
		-- At most one request per second.
		for _ = 1, 12 do
			local before = #wow.itemRequests
			wow:advance(1)
			local made = #wow.itemRequests - before
			assert.is_true(made <= 1, "requests in one second: " .. made)
			serve(wow)
		end
		wow:advance(2)
		wow:assertNoErrors()
		assert.equals(10, count(allItems(wow)))
		assert.same({ left = "Forever Item 3" }, entry(wow, 270003).lines[1])
	end)

	it("pauses the lookup in combat", function()
		local wow = Wow.new({ items = { [270001] = { name = "A", cached = false } } }):login()
		wow.state.inCombat = true
		wow:advance(120)
		assert.same({}, wow.itemRequests)
		wow.state.inCombat = false
		wow:advance(15) -- the walk takes about 10 seconds to reach 270000
		assert.same({ 270001 }, wow.itemRequests)
	end)

	it("leaves out items the server has no data for, and asks again only after a week", function()
		local wow = Wow.new({
			items = {
				[287005] = { name = "Sword of Dismemberment", hidden = true },
				[287006] = { name = "B", cached = false },
			},
		}):login()
		wow:advance(30)
		serve(wow)
		wow:advance(30)
		serve(wow)
		wow:advance(5)
		wow:assertNoErrors()
		assert.is_nil(entry(wow, 287005))
		assert.is_table(entry(wow, 287006))
		local progress = wow.ns.ItemInfo:Progress()
		assert.equals(1, progress.failed)
		assert.equals("done", progress.walked)

		wow.itemRequests = {}
		wow:reload()
		wow:advance(30)
		assert.same({}, wow.itemRequests) -- 287006 is recorded, 287005 was asked for today
		-- Coming across it still records it, should the server have revealed it.
		wow.state.items[287005].hidden = false
		wow:hoverItem(287005)
		wow:advance(2)
		serve(wow)
		wow:advance(2)
		assert.is_table(entry(wow, 287005))
		assert.is_nil(wow.env.ScryCache.itemInfoUnavailable[287005]) -- forgotten once recorded
		wow:assertNoErrors()
	end)

	it("asks again for an item the server had no data for once a week has passed", function()
		local items = { [287005] = { name = "Sword of Dismemberment", hidden = true } }
		local wow = Wow.new({ items = items }):login()
		wow:advance(30)
		serve(wow)
		wow:advance(5)
		local saved = wow:logout()
		wow = Wow.new({ saved = saved, time = 1700000000 + 6 * 86400, items = items }):login()
		wow:advance(30)
		assert.same({}, wow.itemRequests)
		saved = wow:logout()
		wow = Wow.new({ saved = saved, time = 1700000000 + 7 * 86400 + 60, items = items }):login()
		wow:advance(30)
		assert.same({ 287005 }, wow.itemRequests)
		wow:assertNoErrors()
	end)

	it("gives up on a request the server never answers", function()
		local items = {}
		for i = 1, 5 do
			items[270000 + i] = { name = "I" .. i, cached = false }
		end
		local wow = Wow.new({ items = items }):login()
		wow:advance(30)
		assert.equals(4, #wow.itemRequests) -- never more than four unanswered
		wow:advance(10)
		assert.equals(4, #wow.itemRequests)
		wow:advance(30) -- timed out: the fifth one gets its turn
		assert.equals(5, #wow.itemRequests)
		assert.equals(4, wow.ns.ItemInfo:Progress().failed)
		wow:assertNoErrors()
	end)

	it("with the lookup turned off, records only what the character sees", function()
		local wow = Wow.new({
			saved = "ScrySettings = { itemInfoLookup = false }",
			items = { [270001] = { name = "A", cached = false }, [270002] = { name = "B" } },
		}):login()
		wow:advance(120)
		assert.same({}, wow.itemRequests)
		assert.same({}, allItems(wow))
		wow:hoverItem(270002)
		wow:advance(1)
		assert.is_table(entry(wow, 270002))
		-- Turning it on starts the walk.
		wow.ns.Config:Set("itemInfoLookup", true)
		wow:advance(60)
		assert.same({ 270001 }, wow.itemRequests)
		wow:assertNoErrors()
	end)

	it("records an item the walk queued as soon as the character comes across it", function()
		local items = {}
		for i = 1, 10 do
			items[270000 + i] = { name = "Forever Item " .. i, cached = false }
		end
		items[270020] = { name = "Tidesong Wand", cached = false }
		local wow = Wow.new({ items = items }):login()
		wow:advance(30) -- the walk has queued everything; 4 requests are unanswered
		assert.is_nil(entry(wow, 270020))
		-- The lookup is turned off, then the character comes across the last walk item.
		wow.ns.Config:Set("itemInfoLookup", false)
		wow.state.items[270020].cached = true
		wow:hoverItem(270020)
		wow:advance(2)
		wow:assertNoErrors()
		assert.is_table(entry(wow, 270020))
	end)

	it("drops another language's items at login, even when it writes nothing", function()
		-- Two characters with English items.
		local wow = Wow.new({ items = { [270001] = { name = "A" } } }):login()
		wow:advance(30)
		local saved = wow:logout()
		local altGUID = "Player-1234-0ABCDEF1"
		local alt = Wow.new({ saved = saved, player = { name = "Alt", guid = altGUID } })
		alt.state.items[270001] = { name = "A" }
		alt.state.items[270002] = { name = "B" }
		alt:login()
		alt:advance(30)
		assert.is_table(entry(alt, 270002, altGUID))
		saved = alt:logout()
		-- The client switches to German; the first character records everything again.
		wow = Wow.new({ saved = saved, items = { [270001] = { name = "A" }, [270002] = { name = "B" } } })
		wow.state.locale = "deDE"
		wow:login()
		wow:advance(30)
		saved = wow:logout()
		-- The alt reads only items the first character already has in German.
		alt = Wow.new({ saved = saved, player = { name = "Alt", guid = altGUID } })
		alt.state.locale = "deDE"
		alt.state.items[270001] = { name = "A" }
		alt.state.items[270002] = { name = "B" }
		alt:login()
		alt:advance(30)
		alt:assertNoErrors()
		local mine = section(alt, 270002, altGUID)
		assert.equals("deDE", mine.locale)
		assert.same({}, mine.items)
	end)

	it("rewrites an entry only when the item changed", function()
		local wow = Wow.new({ items = { [274638] = pauldrons() } }):login()
		wow:hoverItem(274638)
		wow:advance(1)
		assert.equals(1700000000, entry(wow, 274638).seenAt)
		wow:advance(100)
		wow:reload()
		wow:hoverItem(274638)
		wow:advance(1)
		assert.equals(1700000000, entry(wow, 274638).seenAt) -- same data: untouched
		-- A hotfix changes the item.
		wow.state.items[274638].stats.ITEM_MOD_AGILITY_SHORT = 10
		wow:reload()
		wow:hoverItem(274638)
		wow:advance(1)
		assert.equals(10, entry(wow, 274638).stats.ITEM_MOD_AGILITY_SHORT)
		assert.equals(1700000102, entry(wow, 274638).seenAt)
		wow:assertNoErrors()
	end)

	it("does not copy items another character on the account has, unless they changed", function()
		local wow = Wow.new({ items = { [274638] = pauldrons(), [270001] = { name = "A" } } }):login()
		wow:advance(60)
		assert.is_table(entry(wow, 274638))
		assert.is_table(entry(wow, 270001))
		local saved = wow:logout()

		local altGUID = "Player-1234-0ABCDEF1"
		local alt = Wow.new({
			saved = saved,
			time = 1700001000,
			player = { name = "Alt", guid = altGUID },
			items = { [274638] = pauldrons(), [270001] = { name = "A" }, [270002] = { name = "B" } },
		})
		alt.state.items[274638].stats.ITEM_MOD_AGILITY_SHORT = 10 -- hotfixed since
		alt:login()
		alt:advance(60)
		alt:assertNoErrors()
		local mine = allItems(alt, altGUID)
		assert.is_nil(mine[270001]) -- the other character has it, unchanged
		assert.is_table(mine[270002])
		assert.equals(10, mine[274638].stats.ITEM_MOD_AGILITY_SHORT)
		assert.equals(1700001025, mine[274638].seenAt) -- found by the walk; newer than the other character's
		-- The other character's entries are left as they were.
		local other = allItems(alt, GUID)
		assert.equals(9, other[274638].stats.ITEM_MOD_AGILITY_SHORT)
		assert.is_table(other[270001])
	end)

	it("shares items across characters that draw the tooltip differently, without rewriting them", function()
		local RED = { 1, 0.125, 0.125 }
		local altGUID = "Player-1234-0ABCDEF1"
		local function alt(saved, time)
			local w = Wow.new({ saved = saved, time = time, player = { name = "Alt", guid = altGUID } })
			-- A level 20 alt: the level requirement is red. A recipe it already knows.
			local p = pauldrons()
			p.lines[6] = { leftText = "Requires Level 39", leftColor = RED }
			w.state.items[274638] = p
			w.state.items[270001] = {
				name = "Pattern: A",
				lines = { { leftText = "Pattern: A" }, { leftText = "Already known", leftColor = RED } },
			}
			return w:login()
		end
		local function main(saved, time)
			return Wow.new({
				saved = saved,
				time = time,
				items = { [274638] = pauldrons(), [270001] = { name = "Pattern: A" } },
			}):login()
		end
		local w = main(nil, 1700000000)
		w:advance(60)
		local saved = w:logout()
		-- Only the colour differs: the alt does not copy the pauldrons. The recipe
		-- has an extra line for the alt, so the alt keeps its own entry for it.
		w = alt(saved, 1700001000)
		w:advance(60)
		assert.is_nil(allItems(w, altGUID)[274638])
		assert.equals(1700001025, allItems(w, altGUID)[270001].seenAt)
		saved = w:logout()
		-- Later sessions of either character rewrite nothing.
		w = main(saved, 1700002000)
		w:advance(60)
		assert.equals(1700000025, allItems(w, GUID)[270001].seenAt)
		saved = w:logout()
		w = alt(saved, 1700003000)
		w:advance(60)
		w:assertNoErrors()
		assert.equals(1700001025, allItems(w, altGUID)[270001].seenAt)
		assert.is_nil(allItems(w, altGUID)[274638])
	end)

	it("keeps items in sections of 1000 IDs, and a write touches only its own", function()
		local wow = Wow.new({ items = { [274638] = pauldrons(), [270001] = { name = "A" } } }):login()
		wow:hoverItem(274638)
		wow:hoverItem(270001)
		wow:advance(1)
		local char = wow.env.ScryDB.characters[GUID]
		assert.is_nil(char.itemInfo)
		assert.same(
			{ 274638 },
			(function()
				local ids = {}
				for id in pairs(char.itemInfo_274.items) do
					ids[#ids + 1] = id
				end
				return ids
			end)()
		)
		assert.is_table(char.itemInfo_270.items[270001])
		local before270 = char.itemInfo_270.updatedAt
		wow:advance(100)
		wow.state.items[274999] = { name = "Z" }
		wow:hoverItem(274999)
		wow:advance(1)
		assert.is_table(char.itemInfo_274.items[274999])
		assert.equals(1700000101, char.itemInfo_274.updatedAt)
		assert.equals(before270, char.itemInfo_270.updatedAt) -- untouched
		wow:assertNoErrors()
	end)

	it("splits every character's 0.5.0 itemInfo section into buckets (schemaVersion 2 -> 3)", function()
		local p = "{ name = %q, itemLevel = 1, classID = 12, subclassID = 0, bindType = 1, stats = {},"
			.. " lines = { { left = %q } }, seenAt = %d }"
		local altGUID = "Player-1234-0ABCDEF1"
		local saved = ([[ScryDB = { schemaVersion = 2, meta = {}, characters = { ["%s"] = {
			itemInfo = { locale = "enUS", updatedAt = 1600000000, items = {
				[270001] = %s, [274638] = %s, [274700] = %s } } },
			["%s"] = { itemInfo = { locale = "enUS", updatedAt = 1600000000, items = { [281234] = %s } } } } }]]):format(
			GUID,
			p:format("A", "A", 1600000001),
			p:format("P", "P", 1600000002),
			p:format("Q", "Q", 1600000003),
			altGUID,
			p:format("R", "R", 1600000004)
		)
		local wow = Wow.new({ saved = saved, time = 1700000000 }):login()
		wow:advance(1)
		wow:assertNoErrors()
		assert.equals(3, wow.env.ScryDB.schemaVersion)
		-- The alt, who is not logged in, is split too.
		local alt = wow.env.ScryDB.characters[altGUID]
		assert.is_nil(alt.itemInfo)
		assert.equals(1600000004, alt.itemInfo_281.items[281234].seenAt)
		local char = wow.env.ScryDB.characters[GUID]
		assert.is_nil(char.itemInfo)
		assert.equals("enUS", char.itemInfo_270.locale)
		assert.equals(1600000001, char.itemInfo_270.items[270001].seenAt)
		assert.equals(1600000002, char.itemInfo_274.items[274638].seenAt)
		assert.equals(1600000003, char.itemInfo_274.items[274700].seenAt)
		assert.equals(1700000000, char.itemInfo_274.updatedAt)
	end)

	it("rebuilds a broken or other-language bucket already there when splitting", function()
		local p = "{ name = %q, itemLevel = 1, classID = 12, subclassID = 0, bindType = 1, stats = {},"
			.. " lines = { { left = %q } }, seenAt = %d }"
		local saved = ([[ScryDB = { schemaVersion = 2, meta = {}, characters = { ["%s"] = {
			itemInfo_270 = { locale = "deDE", items = { [270002] = %s }, updatedAt = 1 },
			itemInfo_274 = { locale = "enUS", items = "x", updatedAt = 1 },
			itemInfo = { locale = "enUS", updatedAt = 1600000000, items = { [270001] = %s, [274638] = %s } } } } }]]):format(
			GUID,
			p:format("B", "B", 1600000009),
			p:format("A", "A", 1600000001),
			p:format("P", "P", 1600000002)
		)
		local wow = Wow.new({ saved = saved, time = 1700000000 }):login()
		wow:advance(1)
		wow:assertNoErrors()
		local char = wow.env.ScryDB.characters[GUID]
		assert.equals("enUS", char.itemInfo_270.locale)
		assert.is_table(char.itemInfo_270.items[270001])
		assert.is_nil(char.itemInfo_270.items[270002])
		assert.equals(1600000002, char.itemInfo_274.items[274638].seenAt)
	end)

	it("splits a 0.5.0 section in another language, then starts its buckets over at login", function()
		local saved = ([[ScryDB = { schemaVersion = 2, meta = {}, characters = { ["%s"] = {
			itemInfo = { locale = "deDE", updatedAt = 1600000000, items = {
				[270001] = { name = "A", itemLevel = 1, classID = 12, subclassID = 0, bindType = 1, stats = {},
					lines = { { left = "A" } }, seenAt = 1600000001 } } } } } }]]):format(GUID)
		local wow = Wow.new({ saved = saved }):login()
		wow:advance(1)
		local char = wow.env.ScryDB.characters[GUID]
		assert.is_nil(char.itemInfo)
		assert.equals("enUS", char.itemInfo_270.locale)
		assert.same({}, char.itemInfo_270.items)
	end)

	it("re-reads recorded items found by the walk only when they are cached", function()
		local wow = Wow.new({ items = { [270001] = { name = "A" } } }):login()
		wow:advance(30)
		assert.is_table(entry(wow, 270001))
		wow.state.items[270001].cached = false -- not in the client's cache next session
		wow:reload()
		wow:advance(60)
		assert.same({}, wow.itemRequests)
	end)

	it("starts over when the client's language changes", function()
		local wow = Wow.new({ items = { [270001] = { name = "A" } } }):login()
		wow:hoverItem(270001)
		wow:advance(1)
		wow.state.locale = "deDE"
		wow.state.items[270002] = { name = "B" }
		wow:reload()
		wow:hoverItem(270002)
		wow:advance(1)
		assert.equals("deDE", section(wow, 270002).locale)
		assert.is_nil(entry(wow, 270001))
		assert.is_table(entry(wow, 270002))
	end)

	it("passes its selftests after the walk", function()
		local wow = Wow.new({
			dev = true,
			items = { [274638] = pauldrons(), [270001] = { name = "A", cached = false } },
			equipment = {
				[3] = { id = 274638, link = "|cff0070dd|Hitem:274638::::::::40:::::|h[Sandfury Pauldrons]|h|r" },
			},
		}):login()
		wow:advance(60)
		serve(wow)
		wow:advance(5)
		wow:slash("/scry selftest")
		wow:assertNoErrors()
		local st = wow.env.ScryDevDB.selftest
		assert.equals(0, st.failed, require("tests.util").dump(st.results))
		local summary
		for _, line in ipairs(wow.env.ScryDevDB.log) do
			if line.msg:find("itemInfo: walk", 1, true) then
				summary = line.msg
			end
		end
		assert.equals(
			"itemInfo: walk 25000-400000 found 2 items (lowest 270001, highest 274638); by ID band: 270000-279999: 2",
			summary
		)
	end)
end)
