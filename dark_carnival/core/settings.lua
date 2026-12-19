return function()
-- Dark Carnival for Umbrella, modular release.
-- v3.5.0 source https://github.com/vovchikscripts/dark-carnival-update/commit/081f875b30ce0208d22ec4f3acd2188a9fd857a0
-- 3.6.0: event rewards, build planning and arena tactics informed by Wintreist/dark-carnaval @ 47f7f0f.
local function extension(api, name)
	if not api then return nil end
	local ok, value = pcall(function() return api[name] end)
	if ok then return value end
end

-- Optional integrations may be absent from an Umbrella build.
local integrations = {
	callbacks = function() return CallbacksManager end,
	animation = function() return ZHelpers end,
	sleeps = function() return DODGER_SLEEPS end,
	json = function() return JSON end,
}
local function integration(name)
	local ok, value = pcall(integrations[name])
	if ok then return value end
end

-- Some Umbrella builds expose these extra methods. Keep the documented fallbacks.
local optional = {
	modelName = extension(Entity, "GetModelName"),
	specialValue = extension(Ability, "GetSpecialValueFor") or Ability.GetLevelSpecialValueFor,
	isDouble = extension(NPC, "IsTempestDouble"),
	aoeRadius = extension(Ability, "GetAOERadius"),
	commandRestricted = extension(NPC, "IsCommandRestricted"),
}
function optional.panelEnabled(panel)
	local check = extension(panel, "IsEnabled")
	if type(check) == "function" then return check(panel) end
end

local function learned(hero, name)
	local ab = NPC.GetAbility(hero, name)
	return ab ~= nil and (Ability.GetLevel(ab) or 0) > 0
end

local settings = Menu.Create("Miscellaneous", "Other", "Dark Carnival", "Dark Carnival", "Version")
local preset_switch = settings:Find("Apply Umbrella preset") or settings:Switch("Apply Umbrella preset", false)
local DC_VERSION = "4.1.10"
local UPDATE_REPO = "int3re/dark-carnival-update"
local UPDATE_CONFIG = "dc_int3re"
local releases = settings:Find("Use int3re releases") or settings:Switch("Use int3re releases", true)

-- A downloaded bundle includes this same bootstrap. Only delegate to a strictly newer build.
local function vnum(version)
	if type(version) ~= "string" or #version > 11 then return 0 end
	local a, b, c = version:match("^(%d+)%.(%d+)%.(%d+)$")
	if not a or #a > 3 or #b > 3 or #c > 3 then return 0 end
	return tonumber(a) * 1000000 + tonumber(b) * 1000 + tonumber(c)
end
local function release_name(version)
	if vnum(version) <= vnum(DC_VERSION) then return nil end
	return "dc_int3re_" .. version:gsub("%.", "_")
end
local CYR_UP_TO_LO = {
	["А"]="а",["Б"]="б",["В"]="в",["Г"]="г",["Д"]="д",["Е"]="е",["Ё"]="ё",["Ж"]="ж",["З"]="з",["И"]="и",["Й"]="й",
	["К"]="к",["Л"]="л",["М"]="м",["Н"]="н",["О"]="о",["П"]="п",["Р"]="р",["С"]="с",["Т"]="т",["У"]="у",["Ф"]="ф",
	["Х"]="х",["Ц"]="ц",["Ч"]="ч",["Ш"]="ш",["Щ"]="щ",["Ъ"]="ъ",["Ы"]="ы",["Ь"]="ь",["Э"]="э",["Ю"]="ю",["Я"]="я",
}
local function utf8_lower(s)
	if type(s) ~= "string" or s == "" then return "" end
	-- A Windows LC_CTYPE can lowercase individual bytes inside a UTF-8 character.
	local out = s:gsub("[A-Z]", string.lower)
	out = out:gsub("[\xD0\xD1][\x80-\xBF]", function(ch) return CYR_UP_TO_LO[ch] or ch end)
	return out
end
local routines = {notices={}}
function routines.notice(key,ru,en)
	local list=routines.notices
	local now=os.clock()
	for i=#list,1,-1 do
		if list[i].key==key or now>=list[i].expires then table.remove(list,i) end
	end
	if #list>=6 then table.remove(list,1) end
	list[#list+1]={key=key,ru=ru,en=en,expires=now+9}
end
-- The threat and target scans often visit the very same NPCs. Share
-- successful liveness checks by handle only within one update. Orders
-- must still revalidate their target, and no handle survives dispatch.
local function live_index(npc)
	if not npc then return end
	local cache=routines.live_indices
	local idx=cache and cache[npc]
	if idx then return idx end
	if not Entity.IsEntity(npc) or not Entity.IsAlive(npc) or Entity.IsDormant(npc) then return end
	idx=Entity.GetIndex(npc)
	if cache then cache[npc]=idx end
	return idx
end
-- Within one synchronous update the enemy scans share only known empty
-- slots. Never keep an ability handle or cache failed API calls.
local function read_slot(npc,slot)
	local empty=routines.empty_slots
	if not empty or slot<0 or slot>31 then return pcall(NPC.GetAbilityByIndex,npc,slot) end
	local mask=empty[npc] or 0
	local bit=1 << slot
	if mask & bit ~= 0 then return true,nil end
	local ok,ab=pcall(NPC.GetAbilityByIndex,npc,slot)
	if ok and ab==nil then empty[npc]=mask | bit end
	return ok,ab
end
local function stats_enabled()
	return Engine.GetLevelNameShort() == "camp"
		and ((routines.play_switch and routines.play_switch:Get()) or (routines.build_switch and routines.build_switch:Get()))
end

-- Six-part menu paths point to top-level widgets. The extra two arguments are for gear entries.
local function find_widget(tab, section, category, page, group, name)
	local ok, widget = pcall(Menu.Find, tab, section, category, page, group, name)
	if ok then return widget end
end

return {
	extension = extension,
	integration = integration,
	optional = optional,
	learned = learned,
	settings = settings,
	preset_switch = preset_switch,
	DC_VERSION = DC_VERSION,
	-- Display x.y for a zero patch. The updater requires the exact x.y.z identifier.
	VERSION_LABEL = DC_VERSION:gsub("%.0$", ""),
	UPDATE_REPO = UPDATE_REPO,
	UPDATE_CONFIG = UPDATE_CONFIG,
	releases = releases,
	vnum = vnum,
	release_name = release_name,
	routines = routines,
	read_slot = read_slot,
	live_index = live_index,
	utf8_lower = utf8_lower,
	stats_enabled = stats_enabled,
	find_widget = find_widget,
}
end
