-- Specs for the "trainers" module: what trainers teach, read from the trainer window.
local Wow = require("tests.wow")

local KEY = "Player-1234-0ABCDEF0"

local function char(wow)
	return wow.env.ScryDB.characters[KEY]
end

local function login(opts)
	local wow = Wow.new(opts):login()
	wow:assertNoErrors()
	return wow
end

local function open(wow)
	wow.state.trainer.open = true
	wow:fire("TRAINER_SHOW")
	wow:assertNoErrors()
end

local function close(wow)
	wow:fire("TRAINER_CLOSED")
	wow.state.trainer.open = false
end

describe("module: trainers", function()
	it("has no data until a trainer window was opened", function()
		local wow = login()
		wow:fire("TRAINER_UPDATE")
		wow:advance(1)
		assert.is_nil(char(wow).trainers)
	end)

	it("records every service, also those the window's filters hide, and restores the filters", function()
		local wow = login()
		open(wow)
		local s = char(wow).trainers
		assert.same({
			[1346] = { faction = "Alliance", map = 1453, type = "tradeskills", complete = true, seenAt = 1700000000 },
		}, s.npcs)
		assert.same({
			[3911] = { cost = 500, level = 10, skill = 50, npcs = { 1346 } }, -- a rank-up: not a recipe
			[2386] = { cost = 50, skill = 30, skillLine = 197, npcs = { 1346 } }, -- "used": hidden by the filter
			[3915] = { cost = 10, skill = 1, skillLine = 197, npcs = { 1346 } },
			[8776] = { cost = 270, skill = 75, skillLine = 197, npcs = { 1346 } },
		}, s.spells)
		assert.same({ available = true, unavailable = true, used = false }, wow.state.trainer.filters)
		local names = wow.env.ScryDB.names
		assert.equals("Georgio Bolero", names.npcs[1346])
		assert.equals("Linen Robe", names.spells[2386])
		assert.equals("Stormwind City", names.maps[1453])
	end)

	it("does not touch the filters when they already show everything", function()
		local wow = login()
		wow.state.trainer.filters.used = true
		open(wow)
		assert.is_nil(wow.trainerFilterChanges)
		assert.is_true(char(wow).trainers.npcs[1346].complete)
	end)

	it("marks the list incomplete when a filter will not turn on", function()
		local wow = login()
		wow.env.SetTrainerServiceTypeFilter = function() end
		open(wow)
		local s = char(wow).trainers
		assert.is_false(s.npcs[1346].complete)
		assert.is_nil(s.spells[2386])
		assert.is_table(s.spells[3915])
	end)

	it("restores the filters when reading fails", function()
		local wow = login()
		wow.env.GetTrainerServiceCost = function()
			error("boom")
		end
		wow.state.trainer.open = true
		wow:fire("TRAINER_SHOW")
		assert.is_true(#wow.errors > 0)
		assert.is_false(wow.state.trainer.filters.used)
	end)

	it("merges trainers and visits: highest cost, trainer list ascending", function()
		local wow = login()
		open(wow)
		close(wow)
		wow:advance(60)
		wow.state.trainer.npc = { guid = "Creature-0-1234-0-1-1103-00003C4D5E", name = "Eldrin", faction = nil }
		wow.state.player.zone = 1429
		wow.state.trainer.services = {
			{
				spellID = 3915,
				name = "Brown Linen Shirt",
				type = "available",
				skillName = "Tailoring",
				skill = 1,
				cost = 9,
			},
			{
				spellID = 8776,
				name = "Linen Belt",
				type = "available",
				skillName = "Tailoring",
				skill = 75,
				cost = 300,
			},
		}
		open(wow)
		local s = char(wow).trainers
		assert.same(
			{ faction = "Neutral", map = 1429, type = "tradeskills", complete = true, seenAt = 1700000060 },
			s.npcs[1103]
		)
		assert.same({ cost = 10, skill = 1, skillLine = 197, npcs = { 1103, 1346 } }, s.spells[3915])
		assert.same({ cost = 300, skill = 75, skillLine = 197, npcs = { 1103, 1346 } }, s.spells[8776])
		assert.same({ 1346 }, s.spells[2386].npcs)
	end)

	it("records training points at a pet trainer and class spells at a class trainer", function()
		local wow = login()
		wow.state.trainer.type = 3
		wow.state.trainer.services = { { spellID = 24440, name = "Bite", type = "available", level = 8, cost = 7 } }
		open(wow)
		close(wow)
		assert.same({ trainingPoints = 7, level = 8, npcs = { 1346 } }, char(wow).trainers.spells[24440])
		wow.state.trainer.type = 0
		wow.state.trainer.services = { { spellID = 143, name = "Fireball", type = "available", level = 6, cost = 100 } }
		open(wow)
		assert.equals("general", char(wow).trainers.npcs[1346].type)
		assert.same({ cost = 100, level = 6, npcs = { 1346 } }, char(wow).trainers.spells[143])
	end)

	it("skips services whose tooltip is not a spell's, and non-creature trainers", function()
		local wow = login()
		wow.state.trainer.services[1].spellID = nil
		open(wow)
		assert.is_nil(char(wow).trainers.spells[3911])
		assert.is_table(char(wow).trainers.spells[3915])
		close(wow)
		local other = login()
		other.state.trainer.npc = { guid = "Player-1234-0ABCDEF9", name = "Someone" }
		open(other)
		assert.is_nil(char(other).trainers)
	end)

	it("rescans when the list changes, only while the window is open", function()
		local wow = login()
		local services = wow.state.trainer.services
		wow.state.trainer.services = {}
		open(wow)
		assert.same({}, char(wow).trainers.spells)
		wow.state.trainer.services = services
		wow:fire("TRAINER_UPDATE")
		wow:advance(1)
		assert.is_table(char(wow).trainers.spells[3915])
		close(wow)
		wow.state.trainer.open = true -- an update after closing must not be read
		wow.state.trainer.services = { { spellID = 3914, name = "Brown Linen Pants", type = "available", cost = 50 } }
		wow:fire("TRAINER_UPDATE")
		wow:advance(1)
		assert.is_nil(char(wow).trainers.spells[3914])
	end)

	it("passes its selftests with a trainer window open and after closing it", function()
		local wow = login({ dev = true })
		open(wow)
		wow:slash("/scry selftest")
		wow:assertNoErrors()
		local st = wow.env.ScryDevDB.selftest
		assert.equals(0, st.failed, require("tests.util").dump(st.results))
		assert.is_false(wow.state.trainer.filters.used)
		close(wow)
		wow:slash("/scry selftest")
		assert.equals(0, wow.env.ScryDevDB.selftest.failed)
	end)
end)
