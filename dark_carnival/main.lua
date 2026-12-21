return function(import)
	local function initialize()
		local catalog = import("core/catalog")
		local settings = import("core/settings")()
		settings.Config, settings.persistent = import("core/config")()
		local modules = {}
		local function start(profile, name)
			local group = catalog.groups[name]
			if not group then return import(name)(profile) end
			local session = setmetatable({}, {__index = profile})
			local result
			for _, path in ipairs(group) do
				result = import(path)(session)
			end
			return result
		end

		local profile = setmetatable({
			modules = modules, cache = {}, import = import, DC_DEV_BUILD = false,
		}, {__index = settings})
		function profile.use(id)
			if profile.cache[id] ~= nil then return profile.cache[id] end
			local path = catalog.services[id]
			if not path then return require(id) end
			local service = start(profile, path)
			profile.cache[id] = service
			return service
		end

		local function add(profile, id, path)
			local controller = start(profile, path)
			modules[#modules + 1] = {id, controller}
			return controller
		end

		local installed = start(profile, "core/version")
		if installed then return installed end
		profile.use("assets.dc_menu").prepare()
		start(profile, "shop/locks")
		start(profile, "modern/channel")
		add(profile, "hazard_field", "fight/preview")
		add(profile, "selfplay", "selfplay")
		add(profile, "history", "selfplay/history")
		add(profile, "autoplay", "lobby")
		add(profile, "build", "shop")
		add(profile, "stats", "modern/stats_overlay")
		add(profile, "updater", "modern/update_menu")
		add(profile, "achievements", "achievements/dashboard")
		add(profile, "tg_party", "party")
		add(profile, "first_run", "modern/preset")
		add(profile, "combo", "shared/combo")
		add(profile, "sniper", "shared/sniper")
		add(profile, "helper", "shared/helpers")
		add(profile, "quick_start", "modern/quickstart")
		local suite = start(profile, "core/dispatch")
		Log.Write("[DarkCarnival] " .. settings.DC_VERSION .. " loaded")
		return suite
	end

	-- 3.7.0 already generated the versioned entry on disk. It calls this
	-- factory directly, without the 3.7.1 top-level launcher's path guard.
	local previous
	pcall(function()
		local path = package.path
		local clean = path:gsub("^;+", ""):gsub(";+$", ""):gsub(";;+", ";")
		if clean ~= path and clean ~= "" then
			package.path = clean
			previous = path
		end
	end)
	if not previous then return initialize() end
	local ok, suite = pcall(initialize)
	package.path = previous
	if not ok then error(suite, 0) end
	return suite
end
