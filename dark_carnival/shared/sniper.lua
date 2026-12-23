return function(scope)
local pages=scope.use("assets.dc_menu")
local shared=scope.use("assets.dc_shared")
local fight=scope.use("assets.dc_fight")
local ru=pages.language=="ru"
-- Keep the existing group and Sniper switch IDs for saved configurations.
local menu=pages.group(pages.fight,"Sniper")
menu:ForceLocalization(ru and "Ручная игра · добивание капитанов" or "Manual play · finish captains")
local options={}
local function add(key,label,id,relic,skill)
	local option=menu:Find(id) or menu:Switch(id,key=="sniper","\u{f05b}")
	option:ForceLocalization(label.." · "..skill)
	local condition
	if relic then
		local item=relic:gsub("_"," "):gsub("(%a)([%w]*)",function(c,tail) return c:upper()..tail end)
		if key=="windrunner" then item="Behemoth’s Sinew" end
		condition=(ru and "Нужен сувенир " or "Requires ")..item.."."
	else
		condition=ru and "Axe прыгнет к капитану. Бот проверит траекторию и место приземления."
			or "Axe will leap to the captain after checking the route and landing."
	end
	option:ToolTip((ru and "Только при выключенной автоигре и достаточном расчётном уроне. "
		or "Only with autoplay off and enough predicted damage. ")..condition)
	options[key]={toggle=option,relic=relic}
end
add("sniper","Sniper","Assassinate Captains","training_scope","Assassinate")
add("axe","Axe","Cull Captains",nil,"Culling Blade")
add("mirana","Mirana","Arrow Captains","moonlit_fletching","Sacred Arrow")
add("windrunner","Windranger","Powershot Captains","behemoths_sinew","Powershot")
add("hoodwink","Hoodwink","Sharpshoot Captains","squirrel_scope","Sharpshooter")

local manual={}
local TAG="dc_sniper"
local next_check,next_cast,owner=0,0,nil
local function reset()
	if owner then fight.release_manual_aim(TAG) end
	next_check,next_cast,owner=0,0,nil
end
manual.OnGameEnd=reset
manual.OnPreReload=reset
function manual.OnUpdate()
	local play=scope.routines.play_switch
	local state=scope.routines.session
	if (play and play:Get()) or shared.level()~="camp" or shared.in_airlock or fight.brawl
		or (state and (state.minigame or state.in_airlock or state.dialog)) then reset() return end
	local t=shared.now()
	if t<next_check then return end
	next_check=t+0.1
	local hero=Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then reset() return end
	if owner and owner~=hero then reset() end
	local key=(NPC.GetUnitName(hero) or ""):gsub("^npc_dota_hero_",""):gsub("_dc$","")
	local cfg=options[key]
	if not cfg or not cfg.toggle:Get() then
		if owner then reset() end
		return
	end
	local now=GameRules.GetGameTime()
	if shared.input_captured() or (shared.player_driving and shared.player_driving(hero))
		or (shared.combo_held and shared.combo_held()) or (shared.native_minigame and shared.native_minigame()) then
		if owner then fight.release_manual_aim(TAG) end
		return
	end
	if shared.dodging() or shared.dc_spotlight_active or shared.dc_dodger_pending then
		if key=="sniper" then fight.sniper_evade(hero,now,TAG)
		elseif key=="hoodwink" then fight.hw_evade(hero,now,TAG) end
		return
	end
	if key=="hoodwink" and fight.hw_charge(hero,now,TAG,nil,shared.danger_at) then return end
	if key=="sniper" and fight.sniper_recheck(hero,now,TAG) then return end
	if t<next_cast or NPC.IsStunned(hero) or NPC.IsSilenced(hero) or NPC.IsChannellingAbility(hero)
		or (cfg.relic and not fight.has_relic(hero,cfg.relic)) then return end
	if fight.finish_captain(hero,key,TAG) then owner,next_cast=hero,t+1 end
end
return manual
end
