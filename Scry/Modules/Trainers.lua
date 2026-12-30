-- Module "trainers": what trainers teach (profession recipes and rank-ups, class
-- spells, pet skills), with its requirements and cost, as seen by this character.
-- The trainer's list is only readable while its window is open, so the section
-- grows with every trainer visited: one entry per trainer (`npcs`) and one per
-- spell taught (`spells`), never a per-visit history. Shaped like "merchants".
--
-- Forever's trainer window is the Mainline one (Blizzard_TrainerUI/Mainline, with
-- a small Blizzard_TrainerUI_Camelot.lua override for categories). It reads the
-- list with GetNumTrainerServices / GetTrainerServiceInfo / GetTrainerServiceCost /
-- GetTrainerServiceSkillReq, and the list holds only the services that pass the
-- window's Available / Unavailable / Used filters. This module turns all three on
-- for the read and puts the player's choice back straight after.
--
-- None of the trainer functions report a spell ID. The service tooltip
-- (C_TooltipInfo.GetTrainerService, what GameTooltip:SetTrainerService shows) is
-- assumed to be a Spell tooltip whose id is the spell taught: a selftest checks it.
local _, ns = ...

ns:NewModule("trainers")

local isOpen = false
local scanning = false -- our own filter changes fire TRAINER_UPDATE
local scansThisVisit = 0
local MAX_SCANS_PER_VISIT = 20 -- guards against a filter/update loop if the events turn out asynchronous

local FILTERS = { "available", "unavailable", "used" }
local FACTIONS = { Alliance = true, Horde = true }
local TRAINER_TYPES = {
	[Enum.TrainerType.General] = "general",
	[Enum.TrainerType.Tradeskills] = "tradeskills",
	[Enum.TrainerType.Pet] = "pet",
}

local function section()
	local s = ns.DB:Section("trainers")
	s.npcs = s.npcs or {}
	s.spells = s.spells or {}
	return s
end

--- Run `fn(complete)` with every service filter turned on, then restore the
--- player's filters (also when `fn` fails). `complete` is whether all filters
--- read back as on, i.e. whether the list holds every service.
local function withAllServices(fn)
	local turnedOn = {}
	scanning = true
	for _, filter in ipairs(FILTERS) do
		if not GetTrainerServiceTypeFilter(filter) then
			SetTrainerServiceTypeFilter(filter, true, false)
			turnedOn[#turnedOn + 1] = filter
		end
	end
	local complete = true
	for _, filter in ipairs(FILTERS) do
		if not GetTrainerServiceTypeFilter(filter) then
			complete = false
		end
	end
	local ok, err = pcall(fn, complete)
	for _, filter in ipairs(turnedOn) do
		SetTrainerServiceTypeFilter(filter, false, false)
	end
	scanning = false
	if not ok then
		error(err, 0)
	end
end

--- Spell ID taught by the service at `index`, from its tooltip data; nil when the
--- tooltip is not a spell's. TooltipData's annotations lack `id`, but Blizzard's
--- TooltipUtil.GetDisplayedSpell reads the spell ID from it.
local function spellIDAt(index)
	local data = C_TooltipInfo.GetTrainerService(index) --[[@as table?]]
	if type(data) == "table" and data.type == Enum.TooltipDataType.Spell and type(data.id) == "number" then
		return data.id
	end
	return nil
end

--- Profession (skill line) ID a recipe belongs to: the base profession, as the
--- "professions" section keys it. nil for anything that is not a recipe.
local function professionOf(spellID)
	local info = C_TradeSkillUI.GetProfessionInfoByRecipeID(spellID)
	local id = info and (info.parentProfessionID or info.professionID)
	return (type(id) == "number" and id > 0) and id or nil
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

--- Fold the service at `index` into `spells`. Returns true when it was recorded.
local function recordService(spells, index, npcID, isPet)
	local name, serviceType, _, reqLevel = GetTrainerServiceInfo(index)
	if not name or serviceType == "header" then
		return false
	end
	local spellID = spellIDAt(index)
	if not spellID then
		ns.Log:Debug(("trainers: service %d (%s) has no spell tooltip"):format(index, tostring(name)))
		return false
	end
	local entry = spells[spellID]
	if not entry then
		entry = { npcs = {} }
		spells[spellID] = entry
	end
	local cost = GetTrainerServiceCost(index)
	if type(cost) == "number" and cost >= 0 then
		if isPet then
			entry.trainingPoints = cost
		elseif not entry.cost or cost > entry.cost then
			-- Keep the highest cost: a reputation discount lowers what one character
			-- sees, and the undiscounted cost is the one that holds.
			entry.cost = cost
		end
	end
	entry.level = (type(reqLevel) == "number" and reqLevel > 1) and reqLevel or nil
	local _, rank = GetTrainerServiceSkillReq(index)
	entry.skill = (type(rank) == "number" and rank > 0) and rank or nil
	entry.skillLine = professionOf(spellID) or entry.skillLine
	addNpc(entry.npcs, npcID)
	ns.DB:Name("spells", spellID, name)
	local recipe = entry.skillLine and C_TradeSkillUI.GetRecipeInfo(spellID)
	if recipe then
		ns.DB:RecipeAbility(spellID, recipe.skillLineAbilityID)
	end
	return true
end

local function scan()
	if not isOpen then
		return
	end
	if scansThisVisit >= MAX_SCANS_PER_VISIT then
		ns.Log:Warn("trainers: too many rescans of one trainer window, stopped")
		return
	end
	scansThisVisit = scansThisVisit + 1
	local npcID = ns.NpcID(UnitGUID("npc"))
	if not npcID then
		ns.Log:Debug("trainers: trainer is not a creature: " .. tostring(UnitGUID("npc")))
		return
	end
	local trainerType = TRAINER_TYPES[C_Trainer.GetTrainerType()]
	withAllServices(function(complete)
		local s = section()
		local faction = UnitFactionGroup("npc")
		local map = C_Map.GetBestMapForUnit("player") -- nil where the map is unknown
		s.npcs[npcID] = {
			faction = FACTIONS[faction] and faction or "Neutral",
			map = map,
			type = trainerType,
			complete = complete,
			seenAt = GetServerTime(),
		}
		ns.DB:Name("npcs", npcID, (UnitName("npc")))
		local mapInfo = map and C_Map.GetMapInfo(map)
		ns.DB:Name("maps", map, mapInfo and mapInfo.name)

		local numServices, recorded = GetNumTrainerServices() or 0, 0
		for index = 1, numServices do
			if recordService(s.spells, index, npcID, trainerType == "pet") then
				recorded = recorded + 1
			end
		end
		ns.DB:Touch(s)
		ns.Log:Debug(
			("trainers: npc %d (%s), %d of %d services recorded, complete=%s"):format(
				npcID,
				tostring(trainerType),
				recorded,
				numServices,
				tostring(complete)
			)
		)
	end)
end

local function rescan()
	if isOpen and not scanning then
		ns:Debounce("trainers.scan", 0.5, scan)
	end
end

ns:On("TRAINER_SHOW", function()
	isOpen = true
	scansThisVisit = 0
	scan()
end)
ns:On("TRAINER_UPDATE", rescan)
ns:On("TRAINER_SERVICE_INFO_NAME_UPDATE", rescan)
ns:On("TRAINER_CLOSED", function()
	isOpen = false
end)

ns.SelfTest:Register("trainers: recorded data is consistent (after a trainer visit)", function()
	local s = ns.DB:Peek("trainers")
	if not s then
		return -- no trainer visited yet with the addon
	end
	for spellID, entry in pairs(s.spells) do
		assert(#entry.npcs > 0, "spell " .. spellID .. " has no trainer")
		for _, npcID in ipairs(entry.npcs) do
			assert(s.npcs[npcID], ("spell %d: trainer %d not in npcs"):format(spellID, npcID))
		end
	end
end)

-- The scan relies on: the trainer being the "npc" unit with a creature GUID; the
-- filters turning on and off at once (synchronously) and the list then holding
-- every service; every service's tooltip being a Spell tooltip with the spell ID;
-- and the cost / skill requirement functions returning numbers. Check them
-- against the open trainer window.
ns.SelfTest:Register("trainers: the open trainer's list reads as expected (with a trainer window open)", function()
	if not isOpen then
		return
	end
	local guid = UnitGUID("npc")
	local npcID = ns.NpcID(guid)
	assert(npcID, "trainer GUID has no NPC ID: " .. tostring(guid))
	local s = ns.DB:Peek("trainers")
	assert(s and s.npcs[npcID], "open trainer " .. npcID .. " was not recorded")
	assert(TRAINER_TYPES[C_Trainer.GetTrainerType()], "unknown trainer type " .. tostring(C_Trainer.GetTrainerType()))
	local before = {}
	for _, filter in ipairs(FILTERS) do
		before[filter] = GetTrainerServiceTypeFilter(filter) and true or false
	end
	local shown = GetNumTrainerServices()
	assert(type(shown) == "number", "GetNumTrainerServices: " .. tostring(shown))
	withAllServices(function(complete)
		assert(complete, "the service filters did not all turn on")
		local all = GetNumTrainerServices()
		assert(all >= shown, ("%d services with every filter on, %d with the player's"):format(all, shown))
		for index = 1, all do
			local name, serviceType = GetTrainerServiceInfo(index)
			if name and serviceType ~= "header" then
				local spellID = spellIDAt(index)
				assert(spellID, ("service %d (%s): no spell ID in its tooltip"):format(index, name))
				assert(s.spells[spellID], ("service %d (%s, %d) not recorded"):format(index, name, spellID))
				local cost = GetTrainerServiceCost(index)
				assert(type(cost) == "number", ("service %d: cost %s"):format(index, tostring(cost)))
				local skill, rank = GetTrainerServiceSkillReq(index)
				if skill then
					assert(type(rank) == "number", ("service %d: skill rank %s"):format(index, tostring(rank)))
				end
			end
		end
	end)
	for _, filter in ipairs(FILTERS) do
		local now = GetTrainerServiceTypeFilter(filter) and true or false
		assert(now == before[filter], "filter " .. filter .. " was not restored")
	end
end)
