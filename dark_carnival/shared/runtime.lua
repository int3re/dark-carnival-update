return function()
-- runtime blackboard shared between self-play and helper modules
local shared = {}

-- Keyboard focus belongs to chat, console, shop or a modal dialog.
function shared.input_captured()
	return Input and ((Input.IsInputCaptured and Input.IsInputCaptured())
		or (Input.IsPopupOpen and Input.IsPopupOpen())) or false
end

function shared.souvenir_npc(name)
    return type(name)=="string" and (name:find("door_prize",1,true)
        or name:find("crumpy",1,true) or name:find("souvenir_dealer",1,true))~=nil
end

-- The clock every module keeps its deadlines on (next think, "dodging until", cooldown marks).
-- GameRules.GetGameTime() starts over with each match while the scripts and their deadlines live on:
-- on the raw clock a deadline from a 30-minute match kept the next match frozen until minute 30.
-- This one only runs forward: when the game clock jumps back, it carries on from where it was.
local clock_last, clock_shift = 0, 0
---@return number
function shared.now()
	local t = (GameRules.GetGameTime() or 0) + clock_shift
	if t < clock_last - 0.5 then
		clock_shift = clock_shift + (clock_last - t)
		t = clock_last
	end
	clock_last = t
	return t
end

-- The map's short name, which every module asks for on every callback ("is this the Dark Carnival?"):
-- a string from the engine each time, some sixteen times a frame. It only changes with a map load, so
-- one answer serves a quarter of a second.
local level_name, level_until = "", 0
---@return string
function shared.level()
	local t = os.clock()
	if t >= level_until or t < level_until - 0.25 then
		level_name = Engine.GetLevelNameShort() or ""
		level_until = t + 0.25
	end
	return level_name
end

-- The mode's hidden spells on the hero (an outpost's capture, the Mystery Box's open, a cannon's shot...),
-- which the mode adds to the hero's own list as it goes. NPC.GetAbility by name found no capture spell on a
-- Largo (twenty-ninth test, 2026-12-09: "spell none" at both outposts, ten clicks and nothing taken; he has 22
-- slots of his own before the mode's), so the slots are read one by one too, and with `deep` the cheat's list
-- of all abilities (owned by the hero). Why the lookup by name missed it is [unclear]. A miss is asked
-- again after 2 s; a find is kept while it still reads as that spell.
local spell_memo = {}
---@param hero CHero
---@param name string
---@param deep boolean|nil also the cheat's list of all abilities
---@return CAbility|nil
function shared.hero_spell(hero, name, deep)
	local ab = NPC.GetAbility(hero, name)
	if ab then return ab end
	local t = shared.now()
	local memo = spell_memo[name]
	if memo and memo.hero == hero then
		if memo.ab then
			local ok, nm = pcall(Ability.GetName, memo.ab)
			if ok and nm == name then return memo.ab end
		elseif t < memo.until_t then
			return nil
		end
	end
	local found
	for i = 0, 47 do
		local ok, a = pcall(NPC.GetAbilityByIndex, hero, i)
		if ok and a and Ability.GetName(a) == name then
			found = a
			break
		end
	end
	if not found and deep then
		for _, a in ipairs(Abilities.GetAll() or {}) do
			if Ability.GetName(a) == name and Ability.GetOwner(a) == hero then
				found = a
				break
			end
		end
	end
	spell_memo[name] = {hero = hero, ab = found, until_t = t + 2}
	return found
end

-- For the log when a hidden spell isn't found: the hero's slots and how many abilities of that name the
-- cheat's list has (and how many of them are the hero's)
---@param hero CHero
---@param name string
---@return string
function shared.hero_spell_dump(hero, name)
	local parts = {}
	for i = 0, 47 do
		local ok, a = pcall(NPC.GetAbilityByIndex, hero, i)
		if ok and a then parts[#parts + 1] = i .. " " .. tostring(Ability.GetName(a)) end
	end
	local named, ours = 0, 0
	for _, a in ipairs(Abilities.GetAll() or {}) do
		if Ability.GetName(a) == name then
			named = named + 1
			if Ability.GetOwner(a) == hero then ours = ours + 1 end
		end
	end
	return string.format("slots: %s; %d named %s in the cheat's list, %d of them the hero's",
		table.concat(parts, ", "), named, name, ours)
end

function shared.dodging()
	return GameRules.GetGameTime() < (shared.dodge_until or 0)
end

return shared
end
