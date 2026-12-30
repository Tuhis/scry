local _, ns = ...

local commands = {}

commands.selftest = function()
	ns.SelfTest:Run(false)
end

commands.status = function()
	print(
		("Scry %s (build %s, dev %s), %d error(s) this session"):format(
			ns.version,
			ns.build.id,
			ns.Log:IsDev() and "on" or "off",
			ns.Log:ErrorCount()
		)
	)
	local p = ns.ItemInfo:Progress()
	print(
		("Scry item info: walk %s, %d found, %d recorded, %d unchanged, %d pending, %d requested, %d failed"):format(
			p.walked,
			p.found,
			p.recorded,
			p.unchanged,
			p.pending,
			p.requested,
			p.failed
		)
	)
end

commands.dev = function(arg)
	if arg == "on" or arg == "off" then
		ns.Log:SetDev(arg == "on")
	end
	print("Scry dev mode: " .. (ns.Log:IsDev() and "on" or "off"))
end

-- Reloading writes SavedVariables to disk, which is what hands data to external
-- apps and to the dev tooling.
commands.rl = function()
	ReloadUI()
end

commands.shot = function()
	Screenshot()
end

commands.settings = function()
	ns.Config:Open()
end
commands.options, commands.config = commands.settings, commands.settings

local function help()
	print("Scry: /scry opens the settings. Other commands: /scry status | selftest | dev on|off | rl | shot | help")
end

SLASH_SCRY1 = "/scry"
SlashCmdList.SCRY = function(input)
	local name, arg = strtrim(input or ""):match("^(%S*)%s*(.-)$")
	if name == "" then
		name = "settings"
	end
	local command = commands[name:lower()]
	if command then
		ns.safecall(command, arg)
	else
		help()
	end
end
