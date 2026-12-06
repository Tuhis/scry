-- The data contract, as a golden file: tests/golden/Scry.lua is the exact
-- SavedVariables file produced by the canonical scenario below. `./dev check`
-- additionally validates it against schema/ScryDB.schema.json.
--
-- When a change intentionally alters what the addon writes:
--   1. extend the scenario so every kind of data the addon can write shows up,
--   2. update schema/ScryDB.schema.json and docs/DATA_CONTRACT.md,
--   3. run `./dev golden` and review the diff of tests/golden/Scry.lua.
local Wow = require("tests.wow")
local serialize = require("tests.wow.serialize")
local util = require("tests.util")

local GOLDEN = "tests/golden/Scry.lua"

local function scenario()
	-- First character: everything the addon can record, including the data that
	-- needs a window (bank, profession) or a player action (/played).
	local wow = Wow.new({
		addonVersion = "0.1.0", -- pinned: the TOC's version changes with every release
		player = { guild = { name = "Scryers", rankName = "Officer", rankIndex = 1 } },
		spellbook = { pet = { { spellID = 17253, name = "Bite", subName = "Rank 3" } } },
		-- Forever's own items: equipped gear the client has loaded, and an item it
		-- knows of but has to ask the server about (found by the background lookup).
		items = {
			[274638] = {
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
					{ leftText = "Sandfury Pauldrons", leftColor = { 0, 0.439, 0.867 }, type = 22 },
					{ leftText = "Binds when picked up", leftColor = { 1, 1, 1 }, type = 20 },
					{ leftText = "Shoulder", leftColor = { 1, 1, 1 }, rightText = "Mail", rightColor = { 1, 1, 1 } },
					{ leftText = "220 Armor", leftColor = { 1, 1, 1 } },
					{ leftText = "+9 Agility", leftColor = { 1, 1, 1 } },
					{ leftText = "+8 Stamina", leftColor = { 1, 1, 1 } },
					{ leftText = "Requires Level 39" },
					{ leftText = "Equip: Improves your chance to hit by 1%.", leftColor = { 0.118, 1, 0 } },
					{ leftText = "", type = 11, price = 1532 },
				},
			},
			[273883] = { name = "Ca'zass's Head", classID = 12, bindType = 1, cached = false },
			-- The WoW Token has no item class: -1 (seen in game 2026-12-05).
			[122284] = { name = "WoW Token", quality = 8, classID = -1, subclassID = -1, bindType = 1 },
		},
		equipment = {
			[3] = { id = 274638, link = "|cff0070dd|Hitem:274638::::::::80:::::|h[Sandfury Pauldrons]|h|r" },
		},
	}):login()
	wow:advance(120)
	for _, itemID in ipairs(wow.itemRequests) do
		wow.state.items[itemID].cached = true
		wow:fire("ITEM_DATA_LOAD_RESULT", itemID, true)
	end
	wow:advance(5)
	wow:fire("PLAYER_LEVEL_UP", 81)
	wow:fire("BANKFRAME_OPENED")
	wow:fire("BANKFRAME_CLOSED")
	wow.state.tradeskill.ready = true
	wow:fire("TRADE_SKILL_LIST_UPDATE")
	wow:fire("TIME_PLAYED_MSG", 360000, 1200)
	-- Two merchants: an Alliance one, then a neutral one elsewhere that shows a
	-- discounted price (the higher one is kept) and sells a stack.
	wow.state.merchant.open = true
	wow:fire("MERCHANT_SHOW")
	wow:fire("MERCHANT_CLOSED")
	wow:advance(5)
	wow.state.player.zone = 1429
	wow.state.mapNames[1429] = "Elwynn Forest"
	wow.state.merchant.npc = { guid = "Creature-0-1234-0-1-3002-00004D5E6F", name = "Kiknikle" }
	wow.state.merchant.items = {
		{ id = 2320, price = 9, stack = 1, numAvailable = -1 },
		{ id = 2678, price = 50, stack = 5, numAvailable = -1 },
	}
	wow:fire("MERCHANT_SHOW")
	wow:fire("MERCHANT_CLOSED")
	wow.state.merchant.open = false
	wow.state.player.zone = 1453
	-- A Tailoring trainer whose window hides "used" services: all four are read.
	wow.state.trainer.open = true
	wow:fire("TRAINER_SHOW")
	wow:fire("TRAINER_CLOSED")
	wow.state.trainer.open = false
	wow:advance(10)
	local saved = wow:logout()

	local alt = Wow.new({
		addonVersion = "0.1.0",
		saved = saved,
		time = 1700003600,
		player = {
			name = "Thrall",
			guid = "Player-1234-0ABCDEF1",
			level = 70,
			faction = "Horde",
			class = { name = "Shaman", token = "SHAMAN", id = 7 },
			race = { name = "Orc", token = "Orc", id = 2 },
		},
		-- Second character: one without talents, gear or bags beyond the backpack.
		bags = { [0] = { slots = { [2] = false, [5] = false } }, [1] = { size = 0, slots = { [1] = false } } },
		traits = { activeClassConfig = false, trees = { [1187] = { [5001] = 0 }, [1188] = { [5101] = 0 } } },
		spec = { index = 0 },
		equipment = { [1] = false, [3] = false, [16] = false },
	}):login()
	alt:logout()
	-- Only ScryDB is the contract; ScryDevDB is a debugging aid.
	local text = serialize.file(alt.env, { "ScryDB" })
	wow:assertNoErrors()
	alt:assertNoErrors()
	return text
end

describe("data contract", function()
	it("matches the golden SavedVariables file", function()
		local text = scenario()
		if os.getenv("SCRY_UPDATE_GOLDEN") then
			util.write_file(GOLDEN, text)
		end
		local golden = util.read_file(GOLDEN)
		assert.is_truthy(golden, GOLDEN .. " is missing: run ./dev golden")
		assert.equals(golden, text, "SavedVariables output changed. If intended, see the header of this file.")
	end)
end)
