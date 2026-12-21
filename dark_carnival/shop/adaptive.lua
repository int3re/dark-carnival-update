return function(scope)
local B,items=scope.B,scope.ITEM_DATA
local clamp,abs= B.clamp,math.abs
local function words(s)
	local out={}
	for word in s:gmatch("%S+") do out["item_"..word]=true end
	return out
end

-- Effects are additive, with diminishing returns for overlapping sources.
local fits={
	hit=words("greater_crit hydras_breath desolator monkey_king_bar satanic lesser_crit"),
	speed=words("power_treads treads_of_ermacor mjollnir maelstrom butterfly assault moon_shard"),
	run=words("yasha hurricane_pike force_staff dragon_lance sange_and_yasha dc_force_boots mjollnir"),
	magic=words("kaya kaya_and_sange ethereal_blade shivas_guard dc_trident veil_of_discord bloodstone"),
	heal=words("holy_locket guardian_greaves dc_boots_of_bearing mekansm pipe octarine_core"),
	mana=words("arcane_boots bloodstone kaya soul_booster octarine_core kaya_and_sange"),
	tank=words("vanguard blade_mail shivas_guard crimson_guard heart eternal_shroud black_king_bar"),
	cooldown=words("octarine_core dc_spell_prism aether_lens refresher ultimate_scepter"),
	summon=words("vladmir assault guardian_greaves necronomicon_4 dc_boots_of_bearing octarine_core"),
}
local function axis(id)
	if id:find("attack_speed") or id:find("chance") then return "speed" end
	if id:find("attack") or id:find("crit") or id:find("agi") then return "hit" end
	if id:find("health") or id:find("armor") or id:find("resist") or id:find("strength") then return "tank" end
	if id:find("heal") or id:find("barrier") then return "heal" end
	if id:find("cooldown") or id:find("charge") or id:find("duration") then return "cooldown" end
	if id:find("mana") or id:find("intellect") then return "mana" end
	if id:find("move") or id:find("speed") then return "run" end
	if id:find("spell") or id:find("radius") or id:find("magic") then return "magic" end
end

local function add(t,key,w)
	if key then t[key]=(t[key] or 0)+w end
end

B.skill_axes={}
local extra={
	summon="arc_warden_summon gyrocopter_side hoodwink_decoy invoker_forge",
	tank="axe_one dark_seer_aggrandize dark_seer_normal invoker_quas kunkka_admirals mars_dauntless shredder_exposure",
	hit="kez_kazurai marci_special mirana_celestial muerta_spectral snapfire_boomstick sniper_keen ursa_maul void_spirit_intrinsic",
	speed="lina_fiery largo_double muerta_supernatural troll_warlord_switch legion_commander_outfight",
	magic="bex_madness bex_tendril hoodwink_hunters invoker_emp invoker_exort kunkka_tidal legion_commander_overwhelming lina_flame shredder_flamethrower shredder_twisted shredder_whirling snapfire_scatterblast techies_mutually venomancer_poison void_spirit_aether",
	run="gyrocopter_afterburner hoodwink_mistwoods invoker_ghost invoker_wex kez_grappling sniper_concussive spirit_breaker_bull windrunner_tailwind",
	heal="crystal_maiden_glacial dawnbreaker_break dazzle_innate largo_healing oracle_diviners oracle_rain",
	cooldown="hoodwink_bushwack hoodwink_bushwhack invoker_ice invoker_tornado keeper_of_the_light_bright keeper_of_the_light_will kez_falcon kez_talon largo_encore largo_fight",
}
for kind,list in pairs(extra) do
	for prefix in list:gmatch("%S+") do B.skill_axes[prefix]=kind end
end
for _,rule in pairs(B.relic_builds) do
	local prefix=rule[2]
	if prefix then
		local prior=B.skill_axes[prefix]
		B.skill_axes[prefix]=prior and prior~=rule[1] and "cooldown" or rule[1]
	end
end
-- Match the ability family first. A souvenir can change the effect
-- of a spell without changing every affix on that spell.
local default_axis={
	lina_fiery="speed",lina_light="magic",lina_slow="magic",legion_commander_overwhelming="magic",
	shredder_timber="tank",snapfire_mortimer="magic",void_spirit_astral="magic",
	dark_seer_vacuum="magic",invoker_alacrity="speed",dazzle_nothl="heal",
	venomancer_snakekiss="heal",bex_eldritch="magic",axe_counter="tank",
}
for id,kind in pairs(default_axis) do B.skill_axes[id]=kind end
local also={
	autocannon="snapfire_scatterblast",dragon_shells="snapfire_mortimer",
	whirlwind_rig="shredder_timber",smoldering_soul="lina_slow",
	kraws_old_faithful="kez_grappling",aether_echoes="void_spirit_dissimilate",
	dancing_dragon="lina_light",sunburst_quiver="mirana_celestial",
	warped_saw="shredder_twisted",pulsar_explosion="dawnbreaker_celestial",
	frosty_locket="crystal_maiden_glacial",aviators_radio="gyrocopter_call",
	conifer_caltrops="hoodwink_acorn",bandits_net="hoodwink_acorn",
}
local function family(hero,id)
	local token=id:match("^"..hero.."_(%w+)")
	return token and hero.."_"..token
end
local function link(out,prefix,kind)
	if not prefix then return end
	out.linked[prefix]=true
	out.effects[prefix]=out.effects[prefix] or {}
	out.effects[prefix][kind]=true
end
-- Match the public route to the current run. The first entry is the site's
-- default. A single generic drop should not overwhelm a signature souvenir.
-- Catalog prefixes are stable. Some event items use a different
-- spelling, a song's display name, or a shared Kez stance upgrade.
local route_aliases={
	hoodwink_bushwhack={"hoodwink_bushwack"},
	largo_healing_song={"largo_island_elixir","largo_song_3","largo_song_island_elixir"},
	largo_fight_song={"largo_bullbelly_blitz","largo_song_1","largo_song_bullbelly_blitz"},
	kez_falcon_rush={"kez_echo_slash_falcon_rush"},
	kez_talon_toss={"kez_grappling_claw_talon_toss"},
}
local function starts(id,prefix)
	return id==prefix or id:sub(1,#prefix+1)==prefix.."_"
end
local function matches(id,prefix)
	if starts(id,prefix) then return true end
	local aliases=route_aliases[prefix]
	if aliases then
		for _,alias in ipairs(aliases) do if starts(id,alias) then return true end end
	end
	return false
end
function B.pick_meta(hero,vector,previous)
	local routes=B.meta_routes[hero]
	if not routes or not scope.ui.meta:Get() or not scope.ui.adaptive:Get() then return end
	local best,score
	for i,r in ipairs(routes) do
		if hero=="kunkka" and B.kunkka_sabre() and r.prefix=="kunkka_tidebringer" then return r end
		local prior=(i==1 and 1.25 or 0)+clamp(r.delta or 0,-5,5)*0.12*r.n/(r.n+400)
		local votes=0
		for j,id in ipairs(r.relics) do
			if vector.held and vector.held[id] then votes=votes+(j==1 and 3.5 or 0.9/j) end
		end
		local aff=0
		for _,id in ipairs(vector.affixes or {}) do
			local key=id:lower():gsub("^item_dark_carnival_affix_","")
			-- Each Largo song has a single dedicated affix without a stat suffix.
			if matches(key,r.prefix) then
				local song=key=="largo_healing_song" or key=="largo_fight_song"
				aff=aff+(song and 1.5 or 1)
			end
		end
		for _,ab in ipairs(vector.learned or {}) do
			if matches(ab.name,r.prefix) then votes=votes+math.min(ab.level or 0,4)*0.07 end
		end
		-- When several paths start with the same souvenir (e.g. Kunkka),
		-- let two matching affixes outweigh a narrow first-place lead.
		local value=prior+votes+math.min(aff,4)*1.15
		local last=previous and previous.route
		if last and last.prefix==r.prefix and last.skill==r.skill and previous.invested>0 then
			-- A weak new signal should not strand a partly completed build.
			value=value+math.min(1.05,previous.invested/5000)
		end
		if not score or value>score then score,best=value,r end
	end
	return best
end

function B.meta_rank(prof,key)
	local route=prof and prof.bias and prof.bias.meta
	if route then
		for i,id in ipairs(route.relics) do if id==key then return i end end
	end
end

function B.build_bias(hero,vector,previous)
	local out={weights={},linked={},effects={},ties={},sources={},hero=hero,held=vector.held or {},affixes=vector.affixes or {}}
	out.meta=B.pick_meta(hero,vector,previous)
	if out.meta then
		out.meta_index={}
		for i,id in ipairs(out.meta.items) do out.meta_index[id]=i end
		out.confidence=out.meta.delta and 0.65+0.35*out.meta.n/(out.meta.n+500) or 0.55
	end
	local lean=0
	local function signal(kind,w,personal)
		if not kind or kind=="neutral" then return end
		add(out.weights,kind,w)
		local amt=personal and w or w*0.25
		if kind=="hit" or kind=="speed" then lean=lean+amt
		elseif kind=="magic" or kind=="mana" or kind=="heal" or kind=="cooldown" or kind=="summon" then lean=lean-amt end
	end
	for key,owned in pairs(out.held) do
		local rule=B.relic_builds[key]
		if rule and owned then out.sources[#out.sources+1]=key end
	end
	table.sort(out.sources)
	for _,key in ipairs(out.sources) do
		local r=B.relic_builds[key]
		signal(r[1],1,r[2])
		link(out,r[2],r[1])
		link(out,also[key],r[1])
		for i=3,#r do add(out.ties,r[i],1) end
	end
	for _,raw in ipairs(out.affixes) do
		local id=raw:lower():gsub("^item_dark_carnival_affix_","")
		local linked=B.augment_relic(id)
		if linked then
			local r=B.relic_builds[linked]
			if r and out.held[linked] then signal(r[1],0.65,r[2]) end
		else
			local prefix=family(hero,id)
			local effect=prefix and out.effects[prefix]
			if hero=="hoodwink" and prefix and prefix:find("^hoodwink_bush") then effect=out.effects.hoodwink_bush end
			if effect then
				local n=0
				for _ in pairs(effect) do n=n+1 end
				for kind in pairs(effect) do signal(kind,0.55/n,true) end
			elseif prefix then
				signal(B.skill_axes[prefix] or axis(id),0.32,true)
			elseif id=="support_ability_hoodwink_acorn_shot" and hero=="hoodwink" then
				signal("hit",0.32,true)
			elseif id:find("^event_npc_tonko_") or id=="event_npc_zappy_spell_amp" then
				signal(id:find("cooldown") and "cooldown" or "magic",0.32,false)
			end
			if id:find("^mirana_leap_") then signal("speed",0.45,true) end
		end
	end
	-- Learned levels add a small, bounded vote. An unlearned ultimate
	-- and hidden replacement buttons cannot redirect the opening purchase.
	for _,spell in ipairs(vector.learned or {}) do
		local prefix=family(hero,spell.name)
		local kind=B.skill_axes[prefix]
		if kind then
			signal(kind,0.055*math.min(4,spell.level),true)
		end
	end
	out.conifer=out.held.conifer_caltrops
	if out.conifer then signal("hit",1.3,true) end
	local rule=B.hero_routes[hero]
	if rule then
		local base=rule.weight
		local hybrid=(base>=0.40 and base<=0.75) or out.held.quantum_knuckles
			or out.held.emberfall_gauntlets or out.held.hexbloom_orchid or out.held.nothl_sigil
		local low=base>=0.76 and 0.66 or hybrid and 0.22 or 0.08
		local high=hybrid and 0.88 or base>=0.76 and 0.92 or 0.39
		local weight=base
		if hybrid and base<0.40 then weight=0.44 end
		out.attack=clamp(weight+clamp(lean,-2,2)*0.18,low,high)
		out.caster=base<0.30 and not hybrid
		out.focus=out.attack>=0.54 and "attack" or "spell"
	end
	return out
end

-- Cache the analysis on the inventory snapshot. The socket reader replaces
-- this snapshot on loadout changes, including changes within the same visit.
function B.loadout(hero)
	if not B.hero_routes[hero] or not scope.ui.adaptive:Get() then return end
	local vec=B.run_vector()
	local cache=B.loadout_cache
	if not cache or cache.vec~=vec or cache.bias.hero~=hero then
		local previous=B.branch
		if previous and (previous.hero~=Heroes.GetLocal() or B.current_round()<previous.round) then previous=nil end
		cache={vec=vec,bias=B.build_bias(hero,vec,previous)}
		B.loadout_cache=cache
	end
	return cache.bias
end

-- Avoid off-role standalone components, including automatic pairs.
-- A full Trident card is scored separately from a speculative partial buy.
local attack_only=words("yasha sange_and_yasha yasha_and_kaya maelstrom mjollnir lesser_crit greater_crit desolator monkey_king_bar butterfly echo_sabre harpoon basher bfury hydras_breath dc_ballista satanic armlet mask_of_madness dc_mask_of_madness")
local spells_only=words("kaya kaya_and_sange yasha_and_kaya soul_booster tiara_of_selemene bloodstone octarine_core ethereal_blade veil_of_discord")
local ranged_only=words("hydras_breath dc_ballista")
local melee_only=words("echo_sabre bfury")
local melee={axe=true,dark_seer=true,dawnbreaker=true,kez=true,kunkka=true,largo=true,
	legion_commander=true,marci=true,mars=true,shredder=true,spirit_breaker=true,ursa=true,void_spirit=true}
function B.route_reject(id,bias)
	if not bias or not id or not B.hero_routes[bias.hero] then return false end
	local h=bias.hero
	if h~="troll_warlord" and ((melee[h] and ranged_only[id]) or (not melee[h] and melee_only[id])) then return true end
	-- A role is a fallback. An explicit Battlepass target can be hybrid.
	if bias.meta and (bias.meta.boot==id or (bias.meta_index and bias.meta_index[id])) then
		local mode=B.build_mode()
		if mode=="adaptive" or mode=="strict" then return false end
	end
	if bias.caster and attack_only[id] then return true end
	if h=="axe" and (id=="item_greater_crit" or id=="item_lesser_crit" or id=="item_maelstrom" or id=="item_mjollnir") then return true end
	if B.hero_routes[h].weight>=0.76 and spells_only[id] then return true end
	return false
end

function B.route_skip(o,partial)
	local id=o.item
	local bias=B.loadout(scope.hero_key())
	if not bias or not id then return false end
	local avoid=B.route_reject(id,bias) or B.route_reject(o.part_item,bias)
		or (partial and bias.caster and (id=="item_dc_trident" or id=="item_trident"))
	if not avoid or o.is_ach_relic or o.is_ach_relic_part or B.keep_pin(o)
		or B.wanted(id) or B.wanted(o.part_item) or B.target_relic(id) then return false end
	return true
end

function B.affix_fit(id,prof,v,host)
	local bias=prof and prof.bias
	if not bias or not id then return 1 end
	local key=id:lower():gsub("^item_dark_carnival_affix_","")
	local kind=B.skill_axes[family(bias.hero,key)]
	local gain=0
	if kind then
		local attack=kind=="hit" or kind=="speed"
		if (attack and bias.focus=="attack") or (not attack and bias.focus=="spell") then gain=0.08 end
	end
	for prefix in pairs(bias.linked) do
		if key:sub(1,#prefix)==prefix then gain=0.28;break end
	end
	if bias.hero=="mirana" then
		if key:find("^mirana_leap_") then gain=gain+0.12 end
		if key:find("^mirana_celestial_") and bias.held and bias.held.sunburst_quiver then gain=0.28 end
	end
	local rel=B.augment_relic(key)
	if rel and bias.held and bias.held[rel] then gain=0.33 end
	if bias.meta and matches(key,bias.meta.prefix) then gain=math.max(gain,0.22*bias.confidence)+0.06*bias.confidence end
	local row=v and v.augments and (v.augments[id] or v.augments[key])
	if row and (row.n or 0)>=35 and host then
		for i,preferred in ipairs(row.hosts or {}) do
			if preferred==host then gain=gain+0.12/i;break end
		end
	end
	return 1+gain
end

-- The offline snapshot and live paths are preferences. Keep permanent
-- recipe definitions and the original ability order independent.
function B.sync_core(prof,v)
	local h=prof.hero or ""
	if not B.offline_core[h] then h=h:gsub("_dc$","") end
	local bias={}
	for k,value in pairs(prof.bias or B.build_bias(h,B.run_vector())) do bias[k]=value end
	prof.bias=bias
	local ranked={}
	if v and v.data and (v.data.games or 0)>=12 then
		for _,row in ipairs(v.data.build_path or {}) do
			if items[row.item] and (row.share or 0)>=0.30 then ranked[#ranked+1]=row.item end
		end
	end
	bias.live=#ranked>0
	if not bias.live then ranked=B.offline_core[h] or {} end
	bias.core=ranked

end

-- Keep damage types and observation time separate. A room with no
-- recorded hits is unknown, not proof the player's spells deal no damage.
local function special(ab,key)
	if not Ability.GetLevelSpecialValueFor then return 0 end
	local ok,n=pcall(Ability.GetLevelSpecialValueFor,ab,key,math.max(0,(Ability.GetLevel(ab) or 1)-1))
	return ok and tonumber(n) or 0
end
local function spell_model(h,c)
	local route=c.prof.bias.meta
	if not route or not Ability.GetCooldownLength then return end
	local model={spells={}}
	for i=0,11 do
		local ab=NPC.GetAbilityByIndex(h,i)
		if ab and (Ability.GetLevel(ab) or 0)>0 and not Ability.IsHidden(ab) then
			local name=(Ability.GetName(ab) or ""):gsub("_dc$","")
			local cd=Ability.GetCooldownLength(ab) or 0
			if cd>=0.5 and cd<=300 and (not Ability.IsPassive or not Ability.IsPassive(ab)) then
				local row={name=name,cd=cd}
				if name=="ursa_enrage" then row.duration=special(ab,"duration")
				elseif name=="oracle_purifying_flames" then
					row.heal=special(ab,"total_heal_tooltip")
					if row.heal<=0 then row.heal=special(ab,"heal_per_second")*special(ab,"duration") end
				elseif name=="hoodwink_acorn_shot" then
					row.bounces=clamp(special(ab,"bounce_count"),0,12)
					row.scale=clamp(special(ab,"acorn_shot_damage_pct")/100,0,2)
				end
				model.spells[name]=row
				if matches(name,route.prefix) then model.main=name end
			end
		end
	end
	return model
end
local function metrics(h,c)
	local r=B.room
	if r and r.hero~=h then r=nil end
	local hp=math.max(1,Entity.GetMaxHealth(h) or 1)
	local armor=NPC.GetPhysicalArmorValue and NPC.GetPhysicalArmorValue(h,false) or 0
	local resist=NPC.GetMagicalArmorValue and NPC.GetMagicalArmorValue(h) or 0
	if resist>1 then resist=resist/100 end
	local seconds=math.max(1,r and r.seconds or 0)
	local pack=r and (r.foes or 0)/math.max(1,r.n) or 0
	return {kit=spell_model(h,c),reach=r and r.reach,samples=r and r.n or 0,group=pack>=15 and "wave20" or pack>=8 and "wave10" or "wave5",hp=hp,armor=armor,resist=clamp(resist,-0.5,0.9),atk=c.dmg or 0,aps=c.aps or 0,
		magic=(r and r.cast_dmg or 0)/seconds,incoming=(r and r.incoming or 0)/seconds,
		regen=NPC.GetHealthRegen and NPC.GetHealthRegen(h) or 0,cycle=r and r.mana_cycle or 0,
		mana=NPC.GetMaxMana(h) or 0}
end

local function stats(id)
	return items[id] and items[id].s or {}
end
local function mitigation(a) return 1-0.06*a/(1+0.06*abs(a)) end
-- Fallback expected hit multipliers for unseen cards. Use the actual
-- specials for equipped crits. Two different crits never multiply together.
local crits={item_greater_crit=1.375,item_lesser_crit=1.18}
local function output(m,c,s,proc,crit)
	local agi=(s.agi or 0)+(s.all or 0)
	local str=(s.str or 0)+(s.all or 0)
	local main=c.prof.primary
	local damage=m.atk+(s.damage or 0)+(main and ((s[main] or 0)+(s.all or 0)) or (str+agi+(s.int or 0)+(s.all or 0))*0.45)
	local aps=math.max(0,m.aps+((s.attack_speed or 0)+agi)/170)
	local casts=1/(1-clamp((s.cdr or 0)/100,-0.55,0.55))
	local phys=damage*aps*crit
	local spell=m.magic*(1+(s.spell_amp or 0)/100)*casts
	local seconds=0
	if m.reach and m.samples>=8 and s.attack_range then
		local bins=math.floor(s.attack_range/10)
		for bin,n in pairs(m.reach) do
			if bin>0 and bin<=bins then seconds=seconds+n
			elseif bin<=0 and bin>bins then seconds=seconds-n end
		end
		seconds=seconds*10/m.samples
	end
	local kit=m.kit and m.kit.spells
	local main=kit and kit[m.kit.main]
	local enrage=kit and kit.ursa_enrage
	local heal_spell=kit and kit.oracle_purifying_flames
	local nut=kit and kit.hoodwink_acorn_shot
	local shock=kit and kit.ursa_earthshock
	local acorn=nut and nut.scale>0 and (damage*nut.scale*crit+proc)*(1+(c.packs and nut.bounces or 0)) or nil
	local a=m.armor+(s.armor or 0)+agi/6
	local hp=math.max(1,m.hp+str*22+(s.hp or 0))
	local mix=c.spells and 0.7 or 0.35
	local reduction=mix*(1-m.resist)*(1-math.min(0.8,(s.magic_res or 0)/100))
		+(1-mix)*mitigation(a)*(1-math.min(0.7,(s.evasion or 0)/100))
	local ehp=hp/math.max(0.05,reduction)
	local heal=m.regen+(s.hp_regen or 0)+phys*(s.lifesteal or 0)/100+spell*(s.spell_lifesteal or 0)/100
	local base=mix*(1-m.resist)+(1-mix)*mitigation(m.armor)
	local loss=m.incoming*reduction/math.max(0.05,base)-heal
	local ttd=loss>0 and hp/loss or nil
	local function target(n)
		return phys+spell+proc*aps*math.min(8,n)
	end
	return {phys=phys,spell=spell,ehp=ehp,heal=heal,ttd=ttd,boss=target(1),
		reach_seconds=seconds,skill=main and main.name,casts=main and 60*casts/main.cd,
		enrage=enrage and enrage.duration>0 and math.min(60,60*casts*enrage.duration/enrage.cd) or nil,
		shock=shock and 60*casts/shock.cd,
		healing=heal_spell and heal_spell.heal>0 and heal_spell.heal*60*casts/heal_spell.cd or nil,
		acorn=acorn,
		wave5=target(5),wave10=target(10),wave20=target(20),
		mana=m.mana+(s.mana or 0)+12*((s.int or 0)+(s.all or 0))-m.cycle}
end

local function proc(id)
	-- Conservative expected proc damage, capped at eight targets.
	return id=="item_mjollnir" and 45 or id=="item_maelstrom" and 25 or 0
end

function B.estimate(c,id,removed)
	local delta={}
	for k,v in pairs(stats(id)) do delta[k]=v end
	local chain=(c.metrics.chain or 0)+proc(id)
	local crit=crits[id] or 1
	local lost={}
	for _,old in ipairs(removed or {}) do
		for k,v in pairs(stats(old)) do delta[k]=(delta[k] or 0)-v end
		chain=chain-proc(old)
		lost[old]=true
	end
	for key,k in pairs(c.metrics.crits or {}) do
		if not lost[key] then crit=math.max(crit,k) end
	end
	return output(c.metrics,c,delta,math.max(0,chain),crit)
end

local bosses={
	life_stealer=words("hurricane_pike force_staff skadi butterfly halberd"),
	tidehunter=words("black_king_bar satanic heart sange_and_yasha"),
	pugna=words("pipe glimmer_cape black_king_bar eternal_shroud"),
	sven=words("shivas_guard assault ghost hurricane_pike butterfly"),
	morphling=words("black_king_bar sphere hurricane_pike force_staff"),
	lich=words("pipe glimmer_cape black_king_bar eternal_shroud"),
	cogliacci=words("force_staff hurricane_pike cyclone wind_waker dc_force_boots satanic"),
	aghanim=words("black_king_bar pipe hurricane_pike force_staff"),
}
B.boss_profiles=bosses
local boots={item_power_treads="treads",item_phase_boots="phase",item_arcane_boots="arcane",
	item_dc_tranquil_boots="tranquil",item_tranquil_boots="tranquil",item_dc_force_boots="force",
	item_dc_boots_of_bearing="tranquil",item_boots_of_bearing="tranquil",
	item_guardian_greaves="arcane",item_treads_of_ermacor="treads",item_berserkers_sabatons="phase"}
function B.conflicting_boot(id,counts)
	local d=items[id]
	if not d or not d.boots then return false end
	local branch=B.owned_boot_branch(counts)
	if not branch then return false end
	return branch=="t3_done" or (boots[id] and boots[id]~=branch) or B.is_wrong_boot_sibling(id,branch,counts)
end
function B.adapt_route(c,st,boss)
	local h=Heroes.GetLocal()
	if not h or not c.prof.bias then return end
	local a=c.prof.bias
	c.metrics=metrics(h,c)
	c.metrics.crits={}
	for slot=0,5 do
		local it=NPC.GetItemByIndex(h,slot)
		local id=it and Ability.GetName(it)
		if crits[id] then
			local chance,scale=special(it,"crit_chance"),special(it,"crit_multiplier")
			c.metrics.crits[id]=chance>0 and scale>=100 and 1+chance/100*(scale/100-1) or crits[id]
		end
	end
	for _,e in ipairs(st.equipped or {}) do
		c.metrics.chain=math.max(c.metrics.chain or 0,proc(e.name))
	end
	c.baseline=B.estimate(c,nil)
	c.boss_key=boss
	c.edges={}
	local function boost(id,value)
		if items[id] then add(c.edges,id,value) end
	end
	local rule=B.hero_routes[a.hero]
	if rule then
		-- Use observed attack damage only with reliable combat samples.
		-- It cannot unlock an unrelated route on a specialist.
		local attack=a.attack
		if c.share and not a.caster then attack=attack+clamp((c.share-attack)*0.28,-0.09,0.09) end
		if a.meta and a.hero=="kunkka" then
			if a.meta.prefix=="kunkka_tidebringer" then attack=math.max(attack,0.60)
			elseif attack<=0.65 then attack=math.min(attack,0.48) end
		end
		c.focus=attack>=0.54 and "attack" or "spell"
		c.targets={}
		local function prefer(id,weight)
			if not items[id] or B.purchase_block(id) or B.route_reject(id,a) then return end
			if B.conflicting_boot(id,st.counts) then return end
			c.targets[id]=true
			boost(id,weight)
		end
		if a.meta then
			local strength=a.confidence*(c.spike and 0.42 or c.hurt and 0.7 or 1)
			-- Late alternatives are useful when offered. They must not force a
			-- wave-clear build against a lone boss or occupy two slots for one upgrade.
			for i,id in ipairs(a.meta.items) do
				if i>3 and id=="item_bfury" and not c.packs and (st.counts.item_pers or 0)==0 then
					boost(id,0.10*strength)
				else
					prefer(id,(i<=3 and (0.79-i*0.07) or (0.53-i*0.045))*strength)
				end
			end
			if a.meta_index.item_dc_spell_prism then prefer("item_dc_quickening_charm",0.30*strength) end
			if c.round>=10 and (st.counts.item_wind_waker or 0)==0 then prefer("item_cyclone",0.28) end
			prefer(a.meta.boot,0.30*strength)
			if c.round<=3 then
				for _,id in ipairs(a.meta.opening) do
					if not B.purchase_block(id) and not B.conflicting_boot(id,st.counts) then
						c.preferred[id]=true
						boost(id,0.12*strength)
					end
				end
			end
		end
		for i,id in ipairs(rule.core) do
			if not (attack<0.5 and attack_only[id] and rule.weight>=0.40) then prefer(id,0.24-0.03*i) end
		end
		for i,id in ipairs(rule[c.focus]) do prefer(id,0.25-0.04*i) end
		if c.hurt or c.spike then prefer(rule.defense,0.32) end
		if (c.dry or c.baseline.mana<0) and attack<0.60 then prefer("item_octarine_core",0.26) end
		if a.caster and (a.weights.heal or 0)>0 then prefer("item_guardian_greaves",0.18) end
		if (a.weights.summon or 0)>0 and (c.role=="summon" or a.hero=="bex") then prefer("item_ristuls_devotion",0.19) end
		if a.held.frogling_flippers or a.held.pyrebrand then prefer("item_heart",0.24) end
		if a.held.raging_rotor then prefer("item_octarine_core",0.23) end
		if a.held.frosty_locket then prefer("item_dc_spell_prism",0.20) end
		if a.held.frenzied_whistle or a.held.imperators_regalia then prefer("item_berserkers_sabatons",0.23) end
		if a.conifer then prefer("item_treads_of_ermacor",0.20) end
		if a.held.flak_bombs and c.packs then prefer("item_mjollnir",0.22) end
		if a.held.moonstrider_saddle then prefer("item_mjollnir",0.18) end
	end
	for kind,n in pairs(a.weights) do
		for id in pairs(fits[kind] or {}) do boost(id,0.11*math.min(2,n)) end
	end
	for id,n in pairs(a.ties) do boost(id,0.055*math.min(2,n)) end
	for i,id in ipairs(a.core or {}) do
		local stage=B.path_step(c.view,id)
		local typical=type(stage)=="table" and tonumber(stage.round)
		local near=not typical or typical<=c.round+2
		boost(id,(near and 0.085 or 0.025)/math.sqrt(i))
	end
	for id in pairs(bosses[boss] or {}) do boost(id,0.16) end
	if c.boss and not boss then
		for id in pairs(words("black_king_bar force_staff hurricane_pike satanic")) do boost(id,0.07) end
	end
	for id,v in pairs(c.edges) do
		if B.route_reject(id,a) or B.purchase_block(id) or B.conflicting_boot(id,st.counts) then
			c.edges[id],c.preferred[id]=nil,nil
		elseif v>=0.15 then c.preferred[id]=true end
	end
end

-- Tie-break already eligible offers. Never grant a new purchase permission
-- or count a consumed component as a lost utility item after an upgrade.
local utility={
	item_pipe="magic",item_crimson_guard="physical",
	item_mekansm="heal",item_guardian_greaves="heal",
	item_cyclone="escape",item_wind_waker="escape",item_force_staff="escape",item_hurricane_pike="escape",
	item_meteor_hammer="area",item_starforge="area",item_shivas_guard="area",item_maelstrom="area",item_mjollnir="area"
}
function B.coverage_gain(o,st,c,removed)
	if o.is_curse or o.aug_fit=="curse" or o.unknown_craft or o.is_ach_relic_part then return 0 end
	local bonus=0
	local held=c.prof and c.prof.bias and c.prof.bias.held
	local function linked(a)
		if not held or not a or a.fit=="bad" or (a.rarity or 0)<0 then return false end
		local key=B.augment_relic(a.ability or a.name)
		return key and held[key]
	end
	if linked(o.aug) then bonus=0.06
	else
		for _,a in ipairs(o.augments or {}) do if linked(a) then bonus=0.06;break end end
	end
	local role=utility[o.item]
	if not role and #removed==0 then return bonus end
	local count={}
	for _,e in ipairs(st.equipped or {}) do
		local kind=utility[e.name]
		if kind then count[kind]=(count[kind] or 0)+1 end
	end
	local support=c.role=="support" or c.role=="shield"
	local function needed(kind)
		if kind=="magic" then return support and c.spells end
		if kind=="physical" then return support and c.packs and not c.spells end
		if kind=="heal" then return support end
		if kind=="escape" then return c.boss or c.hurt end
		if kind=="area" then return c.packs and not c.boss end
	end
	if role and not count[role] and needed(role) then bonus=bonus+0.05 end
	for _,id in ipairs(removed) do
		local kind=utility[id]
		if kind and kind~=role and count[kind] then
			count[kind]=count[kind]-1
			if count[kind]==0 and needed(kind) then bonus=bonus-0.08 end
		end
	end
	return clamp(bonus,-0.10,0.10)
end

function B.adaptive_gain(o,value,rep,st,c)
	local id=o.item
	if not c or not c.metrics or not id or not items[id] or value<=0 or o.defer
		or (o.kind and o.kind~="offer" and o.kind~="craft") or o.is_ach_relic then return value end
	local removed,used={},{}
	if o.consumed_equipped then
		for i in pairs(o.consumed_equipped) do
			local old=st.equipped and st.equipped[i]
			if old then add(used,old.name,1);removed[#removed+1]=old.name end
		end
	else
		for _,part in ipairs(items[id].parts or {}) do
			if ((st.counts or {})[part] or 0)>(used[part] or 0) then
				add(used,part,1)
				removed[#removed+1]=part
			end
		end
	end
	if type(rep)=="table" and rep.name and not used[rep.name] then removed[#removed+1]=rep.name end
	local before,after=c.baseline,B.estimate(c,id,removed)
	local group=c.packs and not c.boss and (c.metrics.group or "wave5") or "boss"
	local dps=(after[group]-before[group])/math.max(50,before[group])
	local ehp=(after.ehp-before.ehp)/math.max(500,before.ehp)
	local bonus=clamp(dps*0.17+ehp*(c.hurt and 0.33 or 0.14)+(after.heal-before.heal)/900,-0.09,0.14)
	bonus=bonus+B.coverage_gain(o,st,c,removed)
	if c.dry and after.mana>before.mana then bonus=bonus+0.04 end
	bonus=bonus+clamp((after.reach_seconds or 0)*0.024,-0.09,0.12)
	if after.enrage then bonus=bonus+clamp((after.enrage-before.enrage)/40,-0.08,0.10) end
	if after.shock then bonus=bonus+clamp((after.shock-before.shock)*0.025,-0.06,0.08) end
	if after.healing then bonus=bonus+clamp((after.healing-before.healing)/math.max(100,before.healing)*0.35,-0.09,0.12) end
	if after.acorn then bonus=bonus+clamp((after.acorn-before.acorn)/math.max(50,before.acorn)*0.25,-0.09,0.12) end
	local edge=c.edges[id] or 0
	if c.targets and not c.targets[id] and not o.is_upgrade and not o.pinned and not B.wanted(id)
		and (c.focus=="spell" and attack_only[id] or c.focus=="attack" and spells_only[id]) then
		edge=math.min(0,edge)-0.09
	end
	local row,total=c.history and c.history[id],c.history and c.history.total
	if row and total and row[1]>=8 and total[1]>=16 then
		local prior=total[2]/total[1]
		edge=edge+clamp((row[2]-prior*row[1])/(row[1]+24),-0.06,0.06)
	end
	if c.hurt and ehp<=0 then edge=edge*0.55 end

	if not o.order then
		o.projection=after
		o.per1000=(after[group]-before[group])*1000/math.max(1,o.cost or 0)
	end
	return value*(1+clamp(edge+bonus,-0.09,0.55))
end
end
