return function(scope)
local Config = scope.Config
local spot, use, run, now = scope.spot, scope.use, scope.run, scope.now
local optional, fight, HERO_PLAN, hero_key = scope.optional, scope.fight, scope.HERO_PLAN, scope.hero_key
local ui, wants, shared, plates = scope.ui, scope.wants, scope.shared, scope.plates
local exit_spot, log, TEAM, order = scope.exit_spot, scope.log, scope.TEAM, scope.order
local ORDER, clear_line, integration, hp_frac = scope.ORDER, scope.clear_line, scope.integration, scope.hp_frac
local set_task, TAG, move_to, learn_wall_cell = scope.set_task, scope.TAG, scope.move_to, scope.learn_wall_cell
local think_log, engage_limit, phase_left, learned = scope.think_log, scope.engage_limit, scope.phase_left, scope.learned
local walk_to, pick_skirt_detour, nearest_pickup, stalled = scope.walk_to, scope.pick_skirt_detour, scope.nearest_pickup, scope.stalled
local allowed_item, attack_once = scope.allowed_item, scope.attack_once

local fight_step, sustain
--#region Combat movement
-- One loop for every fight. Spells and items first, right-clicks on the hero's own attack clock,
-- and between shots a step to the best spot nearby. No separate retreat or kite mode; low health
-- only widens the berth (the mode has no fountain).

local RING = {cos = {}, sin = {}}
for i = 0, 11 do
	local a = math.rad(i * 30)
	RING[i + 1] = a
	RING.cos[i + 1] = math.cos(a)
	RING.sin[i + 1] = math.sin(a)
end

-- Mobs whose spell outreaches their attack and hits far harder: the reach to keep out of.
local CASTER_REACH = {
	npc_dota_dark_carnival_stun_frog = 650, -- Tendrils of the Deep: 600 line, 333% damage, root
}

-- casters with no attack of their own, counted as ranged so they get killed first
local SHOOTERS = {
	npc_dota_dark_carnival_bubble_frog = true,
}

-- «Гробы»/спавн-боксы: бить их вместо босса бесполезно (но НЕ enemy undying_clown_tombstone — он в prio_destroy!).
-- (user: "Предпочел гробы а не босса" — bot hammered npc_dota_cogliacci_summon_box for 20+ seconds.)
local DECOY_KEYS = {"coffin", "casket", "crypt", "summon_box", "summoning", "ringmaster_box"}

-- One-swing burst sources our logs lost us to: these OUT-DAMAGE what the raw swing implies,
-- so the allowance/evade math must count them as harder pressure than their flat swing says.
local DANGER_W = {
	frog_shaman = 1.8,      -- frog_shaman_swing hits 932..1448 on us
	giga_melee_frog = 2.0,  -- giga_frog_melee_smash lands ~2000 true in one go
	giga_frog = 1.8,
	bubble_frog = 1.6,      -- bubble_cannon sprays from range
	bubble_cannon = 1.6,
	cosmic_horror = 1.6,    -- packs spawn with him and burst 400+/swing
	side_gunner = 1.35,     -- npc_dota_side_gunner_dc
	stun_frog = 1.5,
	axe_automaton = 1.5,
	sven_automaton = 1.55,
	tidehunter_automaton = 1.45,
	life_stealer_automaton = 1.5,
	undead_ogre_seal = 1.9, -- 550..666/hit + 360u multi-hop stun flop
	undead_tusk = 1.7,      -- bone ball + walrus kick
}

-- Exact Valve KV boss ability PBAoE/cone danger specs (only abilities that genuinely punish standing close!).
-- Explicitly excludes global/linear/summon casts (Lich Chain Frost / Impending Gaze / Ice Spire, Pugna Wards / Nether Blast / Decrepify / Life Drain)
-- so the bot NEVER panic-runs away from magic bosses when it should be dealing DPS or killing Ice Spires / Nether Wards!
spot.BOSS_DANGER_CASTS = {
	dark_carnival_smashy_crush = {r = 700},
	dark_carnival_bashy_crush = {r = 265},
	dark_carnival_axe_automaton_berserkers_call = {r = 460},
	dark_carnival_tidehunter_automaton_anchor_smash = {r = 450, channel = true},
	dark_carnival_sven_automaton_cleaving_strike = {r = 510, cone = true},
	dark_carnival_life_stealer_automaton_swipe = {r = 500, cone = true},
	dark_carnival_primal_beast_pulverize = {r = 610, channel = true},
	dark_carnival_aghanim_summon_portals = {r = 430, channel = true},
	dark_carnival_gaoler_shock = {r = 470, channel = true},
	dark_carnival_gaoler_melee_smash = {r = 370},
	sandstinger_tail_slam = {r = 460},
	sandstinger_stinger = {r = 360},
	sandstinger_burrow = {r = 360},
	giga_clown_melee_smash = {r = 490},
	giga_clown_jump_smash = {r = 450},
	giga_frog_melee_smash = {r = 420},
	dark_carnival_undead_ogre_seal_flop = {r = 430},
	dark_carnival_undying_clown_zombie_bite = {r = 290},
	dark_carnival_morphling_automaton_str_adaptive_strike = {r = 460},
	dark_carnival_morphling_automaton_largo_bullbelly_blitz = {r = 610},
	dark_carnival_morphling_automaton_tidal_wave = {r = 610, channel = true},
	dark_carnival_morphling_automaton_kez_raptor_dance = {r = 760},
	dark_carnival_morphling_automaton_crystal_maiden_freezing_field = {r = 980, channel = true},
	dark_carnival_morphling_automaton_techies_suicide = {r = 490},
	dark_carnival_morphling_automaton_ursa_earthshock = {r = 460},
	dark_carnival_morphling_automaton_axe_culling_blade = {r = 420},
}

-- Complete Dark Carnival per-boss combat profiles (verified from game/dota_addons/dark_carnival/scripts/npc/*.txt):
--   style = "caster": NO melee auto-attack (Lich ms=0, Pugna ms=100, Morphling ms=150, Cogliacci, Aghanim) -> NEVER kite!
--                     Maintain full DPS uptime, destroy Ice Spires / Nether Wards / Homing Missiles / Tonic Vessel / Crystals first!
--   style = "hybrid": NO melee auto-attack, close-range telegraphed slams (Sandstinger, Gaoler) -> hold ranged_min, dodge slams.
--   style = "melee":  True melee bruisers -> orbit/kite outside aoe_r, flank frontal cones, respect enrages (God's Strength, Rage, Trample).
spot.BOSS_PROFILES = {
	{key = "lich_automaton",          style = "caster", pref_r = 540, frost_aura = 420, no_front_pen = true},
	{key = "pugna_automaton",         style = "caster", pref_r = 620, no_front_pen = true},
	{key = "morphling_automaton",     style = "caster", pref_r = 540, no_front_pen = true},
	{key = "boss_cogliacci",          style = "caster", pref_r = 520, no_front_pen = true},
	{key = "practice_cogliacci",      style = "caster", pref_r = 520, no_front_pen = true},
	{key = "boss_aghanim",            style = "caster", pref_r = 540, no_front_pen = true},
	{key = "sandstinger",             style = "hybrid", ranged_min = 475, aoe_r = 350},
	{key = "dark_carnival_gaoler",    style = "hybrid", ranged_min = 470, aoe_r = 350},
	{key = "axe_automaton",           style = "melee",  ranged_min = 445, aoe_r = 360, cull_hp = 0.32, cull_r = 450},
	{key = "sven_automaton",          style = "melee",  ranged_min = 490, aoe_r = 460, enrage_mod = "gods_strength", enrage_r = 670, flank_heavy = true},
	{key = "tidehunter_automaton",    style = "melee",  ranged_min = 475, aoe_r = 440},
	{key = "life_stealer_automaton",  style = "melee",  ranged_min = 475, aoe_r = 500, life_stealer = true, enrage_r = 650, flank_heavy = true},
	{key = "dark_carnival_smashy",    style = "melee",  ranged_min = 500, aoe_r = 450, enrage_mod = "enrag", enrage_r = 580},
	{key = "dark_carnival_bashy",     style = "melee",  ranged_min = 455, aoe_r = 280, enrage_mod = "enrag", enrage_r = 580},
	{key = "primal_beast",            style = "melee",  ranged_min = 465, aoe_r = 360, trample_mod = "trample", trample_r = 395},
	{key = "undying_clown",           style = "melee",  ranged_min = 430, aoe_r = 280},
	{key = "broodmother",             style = "melee",  ranged_min = 455, aoe_r = 280},
	{key = "giga_melee_clown",        style = "melee",  ranged_min = 475, aoe_r = 420},
	{key = "giga_melee_frog",         style = "melee",  ranged_min = 455, aoe_r = 390},
	{key = "undead_ogre_seal",        style = "melee",  ranged_min = 470, aoe_r = 360},
	{key = "faceless_void",           style = "melee",  ranged_min = 425, aoe_r = 240},
}

-- These enemies have NO_ATTACK. Their effective reach depends on where
-- they can place the impact center, not NPC.GetAttackRange (1 in the KV).
do
	local kv = use("assets.dc_hazard").KV_ABILITIES
	local smashes = {
		giga_melee_clown = "giga_clown_melee_smash",
		giga_melee_frog = "giga_frog_melee_smash",
		dark_carnival_gaoler = "dark_carnival_gaoler_melee_smash",
	}
	for _, profile in ipairs(spot.BOSS_PROFILES) do
		local name = smashes[profile.key]
		local spell = kv[name]
		if spell and spell.cast_range and spell.r then
			profile.smash_reach = spell.cast_range + spell.r
			spot.BOSS_DANGER_CASTS[name].r = profile.smash_reach
		end
	end
end

function spot.boss_profile(name)
	if not name or name == "" then return nil end
	local ln = name:lower()
	local profs = spot.BOSS_PROFILES
	for i = 1, #profs do
		if ln:find(profs[i].key, 1, true) then return profs[i] end
	end
	return nil
end

-- Live boss buffs + active dangerous PBAoE/channel casts (cached 0.10s per boss entity).
function spot.boss_live_state(npc, name, t_now)
	local cache = run._boss_st
	if not cache or cache._n > 80 then cache = {_n = 0}; run._boss_st = cache end
	local idx = Entity.GetIndex(npc)
	local c = cache[idx]
	local t = t_now or now()
	if c and c.npc == npc and t < c.until_t then return c.st end
	local prof = spot.boss_profile(name)
	local hazards = use("assets.dc_hazard")
	local st = {enraged = false, aura_r = 0, extra_r = 0, cast_r = 0, cast_cone = false, cast_name = nil}
	local ok_m, mods = pcall(NPC.GetModifiers, npc)
	if ok_m and mods then
		for i = 1, #mods do
			local ok_mn, mn = pcall(Modifier.GetName, mods[i])
			if ok_mn and mn and mn ~= "" then
				local lmn = mn:lower()
				if prof and prof.frost_aura and (lmn:find("frost_shield", 1, true) or lmn:find("frost_armor", 1, true)) then
					st.aura_r = math.max(st.aura_r, prof.frost_aura)
				end
				if prof and prof.trample_mod and lmn:find(prof.trample_mod, 1, true) then
					st.aura_r = math.max(st.aura_r, prof.trample_r or 395)
					st.enraged = true
				end
				if prof and ((prof.life_stealer and hazards.ls_rage(lmn,mods[i]))
					or (prof.enrage_mod and lmn:find(prof.enrage_mod, 1, true))) then
					st.enraged = true
					st.extra_r = math.max(st.extra_r, prof.enrage_r or 560)
				end
			end
		end
	end
	local dc = spot.BOSS_DANGER_CASTS
	for i = 0, hazards.EXTRA_SLOTS[name or NPC.GetUnitName(npc)] or 9 do
		local ok_a, ab = scope.read_slot(npc, i)
		if ok_a and ab and Entity.IsAbility(ab) and not Ability.IsPassive(ab) then
			local active = false
			local ok_p, ip = pcall(Ability.IsInAbilityPhase, ab)
			if ok_p and ip then active = true end
			local ok_ch, ich = pcall(Ability.IsChannelling, ab)
			if not active and ok_ch and ich then active = true end
			if active then
				local ok_nm, anm = pcall(Ability.GetName, ab)
				if ok_ch and ich and anm=="dark_carnival_pugna_automaton_life_drain" then st.life_drain=true end
				local spec = ok_nm and anm and dc[anm] or nil
				if spec and (not ich or spec.channel or ip) then
					if spec.r > st.cast_r then
						st.cast_r = spec.r
						st.cast_cone = spec.cone == true
						st.cast_name = anm
					end
				end
			end
		end
	end
	if not c then cache._n = cache._n + 1 end
	cache[idx] = {npc = npc, st = st, until_t = t + 0.10}
	return st
end

-- Biggest no-target AoE radius among a boss's active abilities (Anchor Smash, novas, slams...). Cached per entity.
local BOSS_AOE_KEYS = {"crush_radius", "splash_radius", "radius", "impact_radius", "aoe_radius", "damage_radius", "slam_radius", "area_of_effect", "explosion_radius"}
function spot.boss_aoe_radius(npc, name)
	local prof = spot.boss_profile(name)
	if prof then
		return prof.aoe_r or 0
	end
	local cache = run._boss_aoe
	if not cache or cache._n > 120 then cache = {_n = 0}; run._boss_aoe = cache end
	local idx = Entity.GetIndex(npc)
	local c = cache[idx]
	if c and c.npc == npc then return c.r end
	local best = 0
	for i = 0, 7 do
		local ok, ab = scope.read_slot(npc, i)
		if ok and ab and Entity.IsAbility(ab) and not Ability.IsPassive(ab) and not Ability.IsHidden(ab) then
			local okb, b = pcall(Ability.GetBehavior, ab)
			-- DOTA_ABILITY_BEHAVIOR_NO_TARGET = 4 (arithmetic check, no bit lib)
			if okb and type(b) == "number" and math.floor(b / 4) % 2 == 1 then
				for _, k in ipairs(BOSS_AOE_KEYS) do
					local okv, v = pcall(Ability.GetLevelSpecialValueFor, ab, k)
					if okv and type(v) == "number" and v > 60 and v < 900 then
						if v > best then best = v end
						break
					end
				end
				if best == 0 and optional.aoeRadius then
					local oka, ar = pcall(optional.aoeRadius, ab)
					if oka and type(ar) == "number" and ar > 60 and ar < 900 and ar > best then best = ar end
				end
			end
		end
	end
	if best == 0 and name then
		local ln = name:lower()
		if ln:find("centaur", 1, true) or ln:find("earthshaker", 1, true) then
			best = 375
		end
	end
	if not c then cache._n = cache._n + 1 end
	cache[idx] = {npc = npc, r = best}
	return best
end

-- Estimate time to free a teammate. Sample each box separately, including
-- when the team is attacking a different box than our current target.
function spot.rescue_time(hero,u,d,hit,t)
	local n=u.npc
	local hp=Entity.GetHealth(n)
	if not hp or hp<=0 then return end
	local cap=math.max(1,Entity.GetMaxHealth(n) or hp)
	local cache=run.rescue_samples
	if not cache or cache.room~=run.encounter or cache.owner~=hero or t<cache.t or t-cache.t>2 then
		cache={room=run.encounter,owner=hero}
		run.rescue_samples=cache
	end
	cache.t=t
	local id=Entity.GetIndex(n)
	local row=cache[id]
	if not row or row.npc~=n or row.cap~=cap or t-row.seen>1.2 or hp>row.last then
		row={npc=n,cap=cap,hp=hp,at=t,rate=0}
		cache[id]=row
	elseif t-row.at>=0.5 then
		row.rate=math.max(0,row.hp-hp)/(t-row.at)
		row.at,row.hp=t,hp
	end
	row.seen,row.last=t,hp
	local range=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
		+(NPC.GetHullRadius(hero) or 24)+(u.hull or 24)-8
	local walk=math.max(0,d-range)/math.max(100,NPC.GetMoveSpeed(hero) or 300)
	local spa=NPC.GetSecondsPerAttack(hero,false) or 0.65
	if spa<0.15 or spa>3 then spa=0.65 end
	-- Hit-counter boxes ignore raw damage. Observed damage can include us,
	-- so never add our own DPS to a sample taken while already in range.
	local damage=cap<=30 and 1 or hit*math.max(0.1,NPC.GetArmorDamageMultiplier(n) or 1)*0.85
	local rate=math.max(row.rate,damage/spa)
	if row.rate>0 and hp<=row.rate*walk then return end
	return walk+math.max(0,hp-row.rate*walk)/rate,walk
end

-- reach and threat per enemy; threat follows attack damage, ~30 damage is 1
-- Preserve the existing per-hit threat scale. Bound the speed adjustment
-- so a slow heavy swing still matters and haste alone never forces a retreat.
local function attack_pressure(npc)
	local lo=NPC.GetTrueDamage and NPC.GetTrueDamage(npc)
	if not lo or lo<=0 then lo=(NPC.GetMinDamage(npc) or 0)+(NPC.GetBonusDamage(npc) or 0) end
	local hi=NPC.GetTrueMaximumDamage and NPC.GetTrueMaximumDamage(npc)
	local damage=hi and hi>=lo and (lo+hi)*0.5 or lo
	local aps=NPC.GetAttacksPerSecond and NPC.GetAttacksPerSecond(npc)
	if aps and aps>0 then damage=damage*math.min(1.25,math.max(0.90,math.sqrt(aps))) end
	return damage
end

local function size_up(units, hero)
	local hmax = (hero and Entity.GetMaxHealth(hero)) or 700
	local hlvl = (hero and NPC.GetCurrentLevel(hero)) or 1
	-- Scale enemy damage relative to hero EHP (Lv1 600 HP -> 30, Lv10 1400 HP -> ~82, Lv25 3845 HP -> ~320)
	-- so normal late-game mobs no longer read as threat=12..37 against a 3.8k HP tanky hero.
	local dmg_div = math.max(30, (hmax / 24) * (1 + math.min(hlvl, 30) * 0.04))
	local hero_hit = 55
	local hfrac_big = 1
	if hero then
		hero_hit = math.max(45, ((NPC.GetMinDamage(hero) or 0) + (NPC.GetBonusDamage(hero) or 0)))
		hfrac_big = (Entity.GetHealth(hero) or hmax) / math.max(1, hmax)
	end
	local big_push_base = (hmax < 1500) and 1.8 or ((hfrac_big < 0.35) and 1.5 or 1.0)
	local dcfg = spot.diff_cfg()
	local danger_scale = fight.brawl and 1.0 or dcfg.danger
	local t_now = now()
	local hpos = hero and Entity.GetAbsOrigin(hero) or nil
	local hx_s, hy_s = hpos and hpos.x or 0, hpos and hpos.y or 0
	-- Collect alive allied heroes once per tick so we can tell which enemies are busy fighting a teammate vs chasing us!
	local allies = {}
	if hero and hpos then
		local team = Entity.GetTeamNum(hero)
		local raw_allies = Heroes.InRadius(hpos, 1850, team, Enum.TeamType.TEAM_FRIEND, true, true) or {}
		for ai = 1, #raw_allies do
			local ah = raw_allies[ai]
			if ah and ah ~= hero and Entity.IsAlive(ah) and not Entity.IsDormant(ah) and not NPC.IsIllusion(ah) then
				local ap = Entity.GetAbsOrigin(ah)
				if ap then allies[#allies + 1] = {npc=ah,x = ap.x, y = ap.y} end
			end
		end
	end
	local hurt_by = run.hurt_by
	local gt=GameRules.GetGameTime()
	if #allies>0 and not fight.brawl then shared.static_watch=gt+1 end
	if shared.static_hits and (not run.hit_cleanup or gt<run.hit_cleanup-1 or gt>=run.hit_cleanup) then
		run.hit_cleanup=gt+1
		for idx,hit in pairs(shared.static_hits) do
			if gt<hit.at or gt-hit.at>0.9 then shared.static_hits[idx]=nil end
		end
	end
	local sc = run._unit_stat_c
	if not sc or sc.n > 450 then sc = {n = 0}; run._unit_stat_c = sc end

	-- Only the actual Puppet King supplies the damage sample. An ancient
	-- clown or a high-health respawn box can be the first entry in units.
	local boss_u_s
	local final=spot.cog_room()
	for _,u in ipairs(units) do
		if spot.finale(u) and u.npc and u.visible~=false and not u.decoy and (u.hp or 0)>0
			and Entity.IsEntity(u.npc) and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc)
			and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
			and not fight.transforming(u.npc,u.name,u.hp) then
			boss_u_s,final=u,true
			break
		end
	end
	local alive_allies=0
	if final and hero then
		local team=Entity.GetTeamNum(hero)
		for _,ah in ipairs(fight.heroes()) do
			if ah~=hero and Entity.IsEntity(ah) and Entity.IsAlive(ah) and not Entity.IsDormant(ah)
				and Entity.GetTeamNum(ah)==team and not NPC.IsIllusion(ah) then
				local double=false
				if optional.isDouble then
					local ok,v=pcall(optional.isDouble,ah)
					double=ok and v
				end
				if not double then alive_allies=alive_allies+1 end
			end
		end
	end
	local is_solo = hero~=nil and alive_allies==0
	local boss_hp_frac,boss_ttk=1,math.huge
	if boss_u_s then
		local b_hp=boss_u_s.hp
		local b_max=math.max(1,Entity.GetMaxHealth(boss_u_s.npc) or b_hp)
		boss_hp_frac=b_hp/b_max
		local spa=(hero and NPC.GetSecondsPerAttack and NPC.GetSecondsPerAttack(hero,false)) or 0.65
		if spa<0.15 or spa>3 then spa=0.65 end
		local plan=hero and HERO_PLAN[hero_key(hero)]
		local self_dps=hero_hit/spa*((plan and plan.attacker) and 1.15 or 1.6)
		local bt=run.boss_dps_t
		if not bt or bt.npc~=boss_u_s.npc or bt.room~=run.encounter or t_now<bt.seen or t_now-bt.seen>3
			or b_max~=bt.cap or b_hp-bt.last_hp>b_max*0.25 then
			bt={npc=boss_u_s.npc,room=run.encounter,cap=b_max,last_hp=b_hp,last_t=t_now,
				dps=math.max(350,self_dps*(1+alive_allies*0.75))}
			run.boss_dps_t=bt
		else
			local dt=t_now-bt.last_t
			if dt>=1.2 then
				-- Include intervals without damage. A single burst must not
				-- justify ignoring boxes for the rest of the encounter.
				local net=math.max(0,bt.last_hp-b_hp)/dt
				local keep=0.55^(dt/1.2)
				bt.dps=bt.dps*keep+net*(1-keep)
				bt.last_hp,bt.last_t=b_hp,t_now
			end
			if is_solo and bt.dps>self_dps*2.2 then bt.dps=self_dps*1.4 end
		end
		bt.seen=t_now
		boss_ttk=b_hp/math.max(1,bt.dps)
	end
	local boss_race_ok=boss_u_s and ((boss_hp_frac<=0.14 and boss_ttk<=6.5)
		or (boss_u_s.hp<=12000 and boss_ttk<=5))
	local need_clear_coffins=final and not boss_race_ok and (is_solo
		or (alive_allies<=1 and boss_hp_frac>0.20 and boss_ttk>12)
		or (boss_hp_frac>0.30 and boss_ttk>24))
	local function is_coffin_name(lname)
		if lname:find("cogliacci_box", 1, true) and not lname:find("clown", 1, true) then return true end
		for _, k in ipairs(DECOY_KEYS) do
			if lname:find(k, 1, true) then return true end
		end
		return false
	end
	local use_sp_c = spot.active and spot.best and ui.spotlight and ui.spotlight:Get()
	local max_coffin_d = is_solo and 2100 or 1700
	-- Pre-scan coffins so we always focus ONE coffin at a time (lowest HP% -> closest) instead of splitting damage!
	local best_full_coffin, best_full_sc = nil, math.huge
	local rescue_target,rescue_score
	local rescue_on=final and hero and ui.save_coffins:Get() and not boss_race_ok
	if final then
		for i = 1, #units do
			local u = units[i]
			if u.visible ~= false and (u.hp or 1)>0 and (not u.prio_destroy or u.is_coffin) then
				local lname = (u.name or NPC.GetUnitName(u.npc) or ""):lower()
				if is_coffin_name(lname) and (not use_sp_c or spot.point_inside(u.x, u.y, 44)) then
					local cd = hero and fight.dist(hx_s, hy_s, u.x, u.y) or 0
					if lname=="npc_dota_cogliacci_summon_box" and u.npc and Entity.IsEntity(u.npc)
						and NPC.HasModifier(u.npc,"modifier_dark_carnival_cogliacci_respawn_box") then
						if rescue_on and cd<=1200 and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc)
							and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE) then
							local eta,walk=spot.rescue_time(hero,u,cd,hero_hit,t_now)
							-- Do not cross the arena for a long rescue. Keep a nearby
							-- teammate reachable when the boss is still out of range.
							local fallback=walk==0 and (not boss_u_s or (boss_ttk>12 and
								fight.dist(hx_s,hy_s,boss_u_s.x,boss_u_s.y)>(NPC.GetAttackRange(hero) or 150)
								+(NPC.GetAttackRangeBonus(hero) or 0)+120))
							if eta and ((eta<=8 and eta<boss_ttk) or fallback) then
								local score=eta-(run.focus==u.npc and 0.45 or 0)
								if not rescue_score or score<rescue_score then rescue_target,rescue_score=u,score end
							end
						end
					elseif need_clear_coffins and cd <= max_coffin_d then
						local chp = u.hp or Entity.GetHealth(u.npc) or 0
						local cmax = math.max(1, Entity.GetMaxHealth(u.npc) or chp)
						local cfr = chp / cmax
						local csc = cfr * 2200 + cd * 0.45
						if csc < best_full_sc then best_full_sc, best_full_coffin = csc, u end
					end
				end
			end
		end
	end

	for i = 1, #units do
		local u = units[i]
		local npc = u.npc
		local name = u.name or NPC.GetUnitName(npc)
		-- Stamp spawn boxes / revival coffins (never overwrite static prio_destroy wards like undying_clown_tombstone!).
		local lname = name and name:lower() or ""
		if u.is_coffin then
			u.prio_destroy,u.attack_only = nil,nil
			u.is_coffin = false
		end
		u.decoy = false
		if not u.prio_destroy then
			if is_coffin_name(lname) then
				u.is_coffin = true
				local chp = u.hp or Entity.GetHealth(npc) or 0
				local cmax = math.max(1, Entity.GetMaxHealth(npc) or chp)
				local cfr = chp / cmax
				local chtk = (cmax <= 30) and chp or (chp / math.max(45, hero_hit))
				local cd = hero and fight.dist(hx_s, hy_s, u.x, u.y) or 9999
				local in_sp_ok = u.visible~=false and chp>0 and ((not use_sp_c) or spot.point_inside(u.x, u.y, 44))
				local player_box=final and lname=="npc_dota_cogliacci_summon_box"
					and NPC.HasModifier(npc,"modifier_dark_carnival_cogliacci_respawn_box")
				local finish_low = in_sp_ok and cd <= max_coffin_d and (
					(not boss_race_ok and (cfr <= 0.38 or chtk <= 3.5 or (cfr <= 0.52 and cd <= 750)))
					or (boss_race_ok and boss_hp_frac > 0.05 and (cfr <= 0.22 or chtk <= 2.5) and cd <= 850)
				)
				if player_box then
					if u==rescue_target then
						u.prio_destroy=1490+math.floor((1-cfr)*80)
						u.attack_only=cmax<=30
					elseif run.focus==npc then run.focus=nil end
				elseif finish_low then
					-- Low/chipped coffin: ALL heroes immediately converge & finish it off before it hatches!
					u.decoy = false
					u.prio_destroy = 1340 + math.floor((1 - cfr) * 80)
					u.attack_only = (cmax <= 30)
				elseif need_clear_coffins and in_sp_ok and cd <= max_coffin_d then
					-- Solo or low-DPS squad: break coffins cleanly one-by-one (stronger priority when solo!)
					u.decoy = false
					u.attack_only = (cmax <= 30)
					if u == best_full_coffin then
						u.prio_destroy = (is_solo and 1365 or 1260) + math.floor((1 - cfr) * 60)
					elseif cfr < 0.90 then
						u.prio_destroy = (is_solo and 1310 or 1220) + math.floor((1 - cfr) * 50)
					end
				else
					u.decoy = true
				end
			end
		end
		-- Priority-destroy boss summons (Ice Spire, Nether Ward, Homing Missile, Tidehunter Anchor, Tonic Vessel, Tombstone, Eggs, active Coffins...):
		-- NEVER generate kite/repulsion pressure so the bot walks straight into attack range and shreds them!
		if u.is_coffin and not u.prio_destroy then
			-- A dormant box is not a melee attacker. The dodge layer handles
			-- the chase hit independently from combat target selection.
			u.decoy=true
			u.reach,u.aoe_r,u.threat,u.raw_threat,u.hits_to_kill=0,0,0,0,math.huge
			u.on_me,u.closing,u.ally_engaged,u.aggro_w,u.fdot_me=false,false,false,0,0
			u.ranged,u.caster,u.boss_prof,u.boss_state,u.boss_style,u.caster_boss=false,false,nil,nil,nil,false
		elseif u.prio_destroy then
			local uhp_p = u.hp or Entity.GetHealth(npc) or 100
			local umax_p = math.max(1, Entity.GetMaxHealth(npc) or uhp_p)
			u.hits_to_kill = (u.attack_only and umax_p <= 30) and uhp_p or (u.attack_only and 4 or math.max(1, uhp_p / hero_hit))
			u.reach, u.aoe_r, u.threat, u.raw_threat, u.ranged, u.caster = 0, 0, 0.25, 0.25, true, false
			u.on_me, u.closing, u.ally_engaged, u.aggro_w, u.fdot_me = false, false, false, 0, 0
			u.boss_prof, u.boss_state, u.boss_style, u.caster_boss = nil, nil, nil, false
		else
			local idx = Entity.GetIndex(npc)
			local st = sc[idx]
			local dmg, ranged, atk_rng
			if st and st.npc == npc and t_now>=st.until_t-0.75 and t_now < st.until_t then
				dmg, ranged, atk_rng = st.dmg, st.ranged, st.atk_rng
			else
				dmg = attack_pressure(npc)
				atk_rng = (NPC.GetAttackRange(npc) or 100)+(NPC.GetAttackRangeBonus(npc) or 0)
				-- Long-reach stationary/tentacle creeps (e.g. dark_carnival_tendril_of_beyond with ~700u melee reach)
				-- must count as ranged so melee heroes walk IN and kill them instead of ping-ponging at 790u!
				ranged = NPC.IsRanged(npc) or SHOOTERS[name] == true
					or ((not u.big) and (atk_rng >= 320 or (name and name:find("tendril", 1, true) ~= nil)))
				if not st then sc.n = sc.n + 1 end
				sc[idx] = {npc = npc, dmg = dmg, ranged = ranged, atk_rng = atk_rng, until_t = t_now + 0.75}
			end
			local base_w = u.hero and 4 or u.big and 2.8 or 1
			local big_push = u.big and big_push_base or 1.0
			local w = math.max(base_w, math.min(u.big and 9.0 or 5.5, dmg / dmg_div)) * big_push
			local uhp = u.hp or Entity.GetHealth(npc) or 0
			local htk = (uhp > 0) and (uhp / hero_hit) or 1
			u.hits_to_kill = htk
			if not u.hero and not u.big then
				if htk <= 1.6 then w = w * 0.38
				elseif htk <= 2.2 then w = w * 0.55
				elseif htk <= 4.2 then w = w * 0.76 end
			end
			if not u.hero and not u.big and htk >= 8 and dmg >= dmg_div * 1.1 then w = w * 1.6 end
			if ranged then w = w * 0.6 end
			local dw = 1
			for k, mult in pairs(DANGER_W) do
				if name and name:find(k, 1, true) then dw = mult break end
			end
			if dw ~= 1 then w = w * dw * danger_scale end
			w = math.min(w, u.big and 10.5 or 9.0)
			u.reach = atk_rng + (u.hull or 24) + (ranged and 0 or 60)
			local cast = CASTER_REACH[name]
			if cast then
				u.reach = math.max(u.reach, cast)
				w = math.max(w, 2.5 * danger_scale)
			end
			u.aoe_r, u.boss_prof, u.boss_state, u.boss_style, u.caster_boss = 0, nil, nil, nil, false
			if u.big and not u.hero then
				local bprof = spot.boss_profile(name)
				local bst = spot.boss_live_state(npc, name, t_now)
				u.boss_prof, u.boss_state = bprof, bst
				local hero_rng = hero and ((NPC.GetAttackRange(hero) or 150) + (NPC.GetAttackRangeBonus(hero) or 0) + (NPC.GetHullRadius(hero) or 24)) or 150
				local hero_ranged = hero and NPC.IsRanged(hero)
				if bprof and bprof.style == "caster" then
					-- Magic/NO_ATTACK bosses (Lich, Pugna, Morphling, Cogliacci, Aghanim): NEVER treat as melee kite threat!
					-- Only enforce aura_r when an active close aura is up (e.g. Lich Frost Shield 420u).
					u.boss_style = "caster"
					u.caster_boss = true
					ranged = true
					u.reach = bst.aura_r > 0 and bst.aura_r or 0
					u.aoe_r = math.max(bst.aura_r or 0, bst.cast_r or 0)
					w = bst.aura_r > 0 and 2.8 or 1.1
				elseif bprof and bprof.style == "hybrid" then
					-- NO_ATTACK telegraphed slam bosses (Sandstinger, Gaoler): ranged stays just outside slam reach, never panic-kites!
					u.boss_style = "hybrid"
					ranged = true
					u.aoe_r = math.max(bprof.aoe_r or 0, bst.cast_r or 0)
					u.reach = hero_ranged and math.min(bprof.ranged_min or 470, math.max(360, hero_rng - 20)) or (bst.cast_r or 0)
					w = math.min(w, 2.4)
				else
					-- Melee bruiser bosses (Axe, Sven, Tidehunter, Lifestealer, Bashy/Smashy, Primal Beast, Undying, Brood, Giga...)
					u.boss_style = (bprof and bprof.style) or (not ranged and "melee" or nil)
					local ar = math.max(spot.boss_aoe_radius(npc, name), bst.aura_r or 0, bst.cast_r or 0)
					u.aoe_r = ar
					if hero_ranged and not ranged then
						local min_r = (bprof and bprof.ranged_min) or 0
						if bst.enraged and (bst.extra_r or 0) > min_r then min_r = bst.extra_r end
						if ar > 0 then
							min_r = math.max(min_r, ar + (u.hull or 48) + 45)
						end
						if min_r > 0 then
							-- During Sven God's Strength / Lifestealer Rage, NEVER clamp safety distance inside his 510u Cleave/Swipe!
							local cap_r = bst.enraged and math.max(min_r, hero_rng) or math.max(hero_rng - 15, 380)
							u.reach = math.max(u.reach, math.min(min_r, cap_r))
						end
					elseif not hero_ranged and bst.enraged and bprof and bprof.flank_heavy then
						-- Melee heroes back off & spread during Sven/Lifestealer fast-cast Enrage form!
						u.reach = math.max(u.reach, 560)
					elseif not hero_ranged and bprof and bprof.cull_hp and hfrac_big < bprof.cull_hp then
						-- Axe Culling Blade execute guard when our HP is below execute zone
						u.reach = math.max(u.reach, bprof.cull_r or 450)
					elseif not hero_ranged and bst.aura_r > 0 then
						-- Primal Beast Trample active
						u.reach = math.max(u.reach, bst.aura_r)
					end
					if bst.enraged then w = math.min(10.5, w * 1.35) end
				end
			end
			-- Per-enemy aggro & intent classification: distinguish who is actually hitting/chasing US
			-- from mobs/bosses busy fighting a teammate (e.g. Tidehunter hitting Axe while Gyro pumps DPS!).
			u.chase_x,u.chase_y=nil,nil
			local on_me, is_closing, ally_engaged, aggro_w, fdot_me = true, false, false, 1.0, nil
			if hpos and not u.caster_boss then
				local dx_m, dy_m = hx_s - u.x, hy_s - u.y
				local d_m = math.sqrt(dx_m * dx_m + dy_m * dy_m)
				local vx_u, vy_u = u.vx or 0, u.vy or 0
				local spd2 = vx_u * vx_u + vy_u * vy_u
				local v_close = d_m > 1 and ((dx_m * vx_u + dy_m * vy_u) / d_m) or 0
				is_closing = (spd2 > 4900) and (v_close > 75) and ((v_close * v_close) > spd2 * 0.42)
				local moving_away = (spd2 > 4900) and (v_close < -55)
				local hurt_recent = hurt_by and hurt_by[idx] and t_now>=hurt_by[idx] and t_now-hurt_by[idx]<=1.8
				local hit=shared.static_hits and shared.static_hits[idx]
				if hit and (hit.source~=npc or hit.at>gt or gt-hit.at>0.65 or fight.brawl or u.big or u.hero) then hit=nil end
				local aiming_at_me=hit and hit.unit==hero
				local hitting_ally=false
				local fx_u, fy_u = nil, nil
				if d_m <= 980 or u.big then
					local ok_r, rot = pcall(Entity.GetRotation, npc)
					if ok_r and rot and rot.GetForward then
						local ok_f, fwd = pcall(rot.GetForward, rot)
						if ok_f and fwd then
							local fl = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
							if fl > 0.001 then
								fx_u, fy_u = fwd.x / fl, fwd.y / fl
								fdot_me = d_m > 1 and ((dx_m * fx_u + dy_m * fy_u) / d_m) or 1
							end
						end
					end
				end
				local contact_r = u.big and (atk_rng + (u.hull or 48) + 95) or (atk_rng + (u.hull or 24) + 55)
				local is_atk = nil
				if #allies > 0 and not is_closing and not aiming_at_me then
					for ai = 1, #allies do
						local al = allies[ai]
						if hit and hit.unit==al.npc and not hurt_recent then
							hitting_ally,ally_engaged=true,true
							break
						end
						local adx, ady = al.x - u.x, al.y - u.y
						local da = math.sqrt(adx * adx + ady * ady)
						if da < d_m - 35 then
							local v_al = da > 1 and ((adx * vx_u + ady * vy_u) / da) or 0
							local fdot_al = (fx_u and da > 1) and ((adx * fx_u + ady * fy_u) / da) or 0
							local near_al = da <= (u.big and 320 or 230) and d_m > contact_r
							local chasing_al = (spd2 > 4900) and v_al > 70 and v_al > v_close + 40
							local facing_al = fx_u and fdot_al > 0.62 and fdot_me < 0.55 and da <= (u.big and 420 or 320) and d_m > contact_r
							local swinging_al = false
							if not near_al and not chasing_al and not facing_al and da <= contact_r + 65 and d_m > contact_r then
								if is_atk == nil then
									local ok_a, av = pcall(NPC.IsAttacking, npc)
									is_atk = (ok_a and av == true)
								end
								swinging_al = is_atk
							end
							if not hit and (near_al or chasing_al or facing_al or swinging_al) then
								if chasing_al then u.chase_x,u.chase_y=al.x,al.y end
								ally_engaged = true
								break
							end
						end
					end
				end
				if aiming_at_me then
					on_me,aggro_w=true,1.20
				elseif hitting_ally then
					on_me,aggro_w=false,d_m<=contact_r and 0.55 or 0.25
				elseif hurt_recent then
					if ally_engaged and moving_away and d_m > contact_r then
						on_me, aggro_w = false, 0.45
					else
						on_me, aggro_w = true, 1.20
					end
				elseif is_closing then
					on_me, aggro_w = true, (d_m < 440) and 1.20 or 1.10
				elseif d_m <= contact_r then
					if (not fx_u) or fdot_me >= 0.30 then
						on_me, aggro_w = true, 1.05
					else
						on_me, aggro_w = false, 0.45
					end
				elseif ally_engaged then
					on_me, aggro_w = false, moving_away and 0.16 or 0.22
				elseif moving_away then
					on_me, aggro_w = false, 0.25
				elseif fx_u and fdot_me < 0.25 then
					on_me, aggro_w = false, 0.35
				else
					on_me = (not fx_u) or fdot_me >= 0.38 or d_m < 340
					aggro_w = on_me and 0.95 or 0.68
				end
				-- Melee boss NOT chasing/hitting us and NOT enraged/casting: keep reach compact so ranged heroes pump full DPS!
				if u.big and not u.hero and not ranged and not on_me and not is_closing then
					local bst_u = u.boss_state
					local boss_hot = bst_u and (bst_u.enraged or (bst_u.cast_r or 0) > 0 or (bst_u.aura_r or 0) > 0)
					if not boss_hot then
						u.reach = math.min(u.reach, atk_rng + (u.hull or 48) + 65)
					end
				end
			end
			u.raw_threat = w
			u.on_me, u.closing, u.ally_engaged, u.aggro_w, u.fdot_me = on_me, is_closing, ally_engaged, aggro_w, fdot_me
			u.threat, u.ranged, u.caster = w * aggro_w, ranged, cast ~= nil
		end
	end
end

function spot.reset()
	run.front_boss, run.front_until = nil, nil
	spot.boss, spot.boss_next, spot.radius = nil, 0, 230
	spot.lights, spot.tracks, spot.particles, spot.hooks = {}, {}, {}, {}
	spot.active, spot.aim, spot.best, spot.logged_far, spot.last_phase = false, nil, nil, 0, 0
	spot._any_boss = nil
	run.cog_chase,run.boss_dps_t,run.rescue_samples=nil,nil,nil
end

function spot.cog_room()
	return run.encounter=="combat_15_cogliacci" or run.encounter=="combat_16_cogliacci_transformed"
		or (run.encounter or ""):find("ringmaster",1,true)~=nil
end

local function room_boss(name)
	return fight.room_boss(name,run.encounter)
end

-- A reset is only useful if one of the current bosses can take the follow-up.
function spot.refresh_boss(ctx,ult)
	local hero=ctx.hero
	local here=Entity.GetAbsOrigin(hero)
	local range=Ability.GetCastRange(ult) or 0
	if range>0 then range=range+(NPC.GetCastRangeBonus(hero) or 0)
	else range=(NPC.GetAttackRange(hero) or 0)+(NPC.GetAttackRangeBonus(hero) or 0) end
	for _,u in ipairs(ctx.units) do
		if room_boss(u.name) and fight.stage_name(u.name) and not u.immune
			and fight.boss_available(u) and fight.live_target(hero,u.npc) then
			local p=Entity.GetAbsOrigin(u.npc)
			if p and here and (p.x-here.x)^2+(p.y-here.y)^2<=range^2 then return true end
		end
	end
	return false
end

function spot.is_boss_unit(name, npc)
	if name and name ~= "" then
		local ln = name:lower()
		if ln:find("dagger", 1, true) or ln:find("bounce_ball", 1, true) or ln:find("thinker", 1, true)
			or ln:find("crate", 1, true) or ln:find("vase", 1, true) or ln:find("chest", 1, true)
			or ln:find("crowd", 1, true) or ln:find("minion", 1, true) or ln:find("summon_box", 1, true)
			or ln:find("tonic_vessel", 1, true) or ln:find("howling_mass", 1, true)
			or ln:find("ice_spire", 1, true) or ln:find("nether_ward", 1, true) or ln:find("plague_ward", 1, true)
			or ln:find("homing_missile", 1, true) or ln:find("tombstone", 1, true) or ln:find("crystal", 1, true)
			or ln:find("spear", 1, true) or ln:find("egg", 1, true) or ln:find("shield", 1, true)
			or ln:find("anchor", 1, true) or ln:find("box_clown", 1, true) then
			return false
		end
		if ln == "npc_dota_boss_cogliacci" or ln == "npc_dota_practice_cogliacci"
			or ln:find("_automaton$")
			or ln:find("^npc_dota_boss_")
			or ln:find("dark_carnival_boss", 1, true)
			or ln:find("puppet_king", 1, true)
			or ln:find("showstopper", 1, true)
			or spot.boss_profile(ln) ~= nil then
			return true
		end
	end
	if npc and Entity.IsEntity(npc) and not NPC.IsHero(npc) then
		if NPC.IsBoss and NPC.IsBoss(npc) then return true end
	end
	return false
end

-- True only for actual DefeatBoss stage bosses (Automatons, Cogliacci, Aghanim, Puppet King),
-- NOT wave minibosses / elite creeps (gaoler, giga_melee_clown/frog, undying_clown, broodmother, primal_beast, sandstinger, smashy/bashy).
function spot.sniper_boss(npc,name)
	return spot.is_stage_boss(npc,name) and spot.is_boss_unit(name,npc)
end

function spot.is_stage_boss(npc, name)
	if (not name or name=="") and npc and Entity.IsEntity(npc) then name=NPC.GetUnitName(npc) end
	return fight.stage_name(name)
end

-- Map-wide boss finder (no small radius cap; also tracks temporarily invulnerable bosses on the same stage plane
-- so the bot never stands AFK in "reposition" when a boss jumps or spawns across a wide arena!)
function spot.find_any_boss(hero, pos)
	if not hero then return nil, nil, false end
	local t_now = now()
	local inv_s = Enum.ModifierState and Enum.ModifierState.MODIFIER_STATE_INVULNERABLE or 8
	local c = spot._any_boss
	if c and c.room==run.encounter and c.stage==run.stage_start_at and t_now>=c.at and t_now<c.next_scan then
		local cb = c.npc
		if cb and Entity.IsEntity(cb) and Entity.IsAlive(cb) and not Entity.IsDormant(cb)
			and not Entity.IsSameTeam(hero,cb) and room_boss(NPC.GetUnitName(cb)) then
			local o = Entity.GetAbsOrigin(cb)
			if o and math.abs((o.z or pos.z) - pos.z) <= 520 and (o - pos):Length2D() <= 16000 then
				local inv = NPC.HasState(cb, inv_s) or (NPC.IsVisible and not NPC.IsVisible(cb))
				run.last_boss_pos = Vector(o.x, o.y, o.z)
				run.last_boss_seen = t_now
				return cb, o, inv
			end
		elseif not cb and t_now < c.next_scan then
			return nil, nil, false
		end
	end
	local my_team = Entity.GetTeamNum(hero)
	local want_boss = wants("DefeatBoss") or run.had_boss_obj
	local best, best_pos, best_inv, best_d = nil, nil, false, math.huge
	for _, npc in ipairs(fight.world()) do
		if npc~=hero and scope.live_index(npc) and not NPC.IsHero(npc) and Entity.GetTeamNum(npc)~=my_team then
			local un=NPC.GetUnitName(npc) or ""
			local allowed=room_boss(un)
			local is_b=allowed and spot.is_boss_unit(un,npc)
			if allowed and not is_b and want_boss then
				local mh = Entity.GetMaxHealth(npc) or 0
				if mh >= 18000 and un ~= "npc_dota_thinker" and not un:find("rescue_prison", 1, true)
					and not un:find("cogliacci_",1,true) and not un:find("summon_box",1,true) then
					is_b = true
				end
			end
			if is_b then
				local o = Entity.GetAbsOrigin(npc)
				if o and math.abs((o.z or pos.z) - pos.z) <= 520 then
					local d = (o - pos):Length2D()
					if d <= 16000 and d < best_d then
						best, best_pos, best_d = npc, o, d
						best_inv = NPC.HasState(npc, inv_s) or (NPC.IsVisible and not NPC.IsVisible(npc))
					end
				end
			end
		end
	end
	spot._any_boss={npc=best,room=run.encounter,stage=run.stage_start_at,at=t_now,next_scan=t_now+(want_boss and 0.25 or 0.50)}
	if best_pos then
		run.last_boss_pos = Vector(best_pos.x, best_pos.y, best_pos.z)
		run.last_boss_seen = t_now
	end
	return best, best_pos, best_inv
end

function spot.on_particle_create(data)
	if not data or not data.fullName or data.index==nil then return end
	spot.hooks[data.index],spot.particles[data.index]=nil,nil
	local fn = data.fullName:lower()
	if fn:find("cogliacci_spotlight_hook", 1, true) then
		spot.particles[data.index] = {kind = "hook", created = now()}
	elseif fn:find("cogliacci_spotlight_lightshaft", 1, true)
		or (fn:find("cogliacci_spotlight", 1, true)
			and not fn:find("spotlight_arena", 1, true) -- CP0 is the middle of the stage
			and not fn:find("hook", 1, true) and not fn:find("damage", 1, true)
			and not fn:find("hit", 1, true) and not fn:find("burn", 1, true)
			and not fn:find("impact", 1, true) and not fn:find("death", 1, true)
			and not fn:find("spark", 1, true) and not fn:find("dust", 1, true)
			and not fn:find("debuff", 1, true) and not fn:find("chain", 1, true)) then
		spot.particles[data.index] = {kind = "light", created = now(), seen = now()}
	end
end

function spot.on_particle_update(data)
	local p = data and spot.particles[data.index]
	if not p or not data.position then return end
	local cp, pos = data.controlPoint, data.position
	if p.kind == "light" then
		if cp == 0 then
			p.pos = Vector(pos.x, pos.y, pos.z)
			p.seen = now()
		elseif cp == 1 and pos.x and pos.x >= 90 and pos.x <= 650 then
			p.radius = pos.x
		end
	elseif p.kind == "hook" then
		if cp == 0 then
			p.from = Vector(pos.x, pos.y, pos.z)
		elseif cp == 1 then
			p.aim = Vector(pos.x, pos.y, pos.z)
		elseif cp == 2 then
			p.speed, p.range, p.radius = pos.x, pos.y, pos.z
		end
		if not p.added and p.from and p.aim and p.speed and p.speed > 0 then
			local dx, dy = p.aim.x - p.from.x, p.aim.y - p.from.y
			local d = math.sqrt(dx * dx + dy * dy)
			local reach = math.min(d, (p.range and p.range > 0) and p.range or d)
			if d > 1 and reach > 1 then
				p.added = true
				local ux, uy = dx / d, dy / d
				local t0 = p.created or now()
				spot.hooks[data.index] = {
					fx = p.from.x, fy = p.from.y,
					ux = ux, uy = uy, reach = reach,
					half = math.max(90, p.radius or 145),
					speed = p.speed, t0 = t0,
					ends = t0 + reach / p.speed + 0.35,
				}
			end
		end
	end
end

function spot.on_particle_destroy(data)
	if not data or data.index == nil then return end
	spot.particles[data.index] = nil
	spot.hooks[data.index] = nil
end

function spot.is_spotlight_thinker(npc)
	if NPC.HasModifier(npc, "modifier_dark_carnival_cogliacci_spotlight_thinker") then return true end
	for _, m in ipairs(NPC.GetModifiers(npc) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if mn:find("spotlight_thinker", 1, true) or mn:find("safe_zone_thinker", 1, true) or mn:find("safe_circle_thinker", 1, true)
			or (mn:find("cogliacci", 1, true) and mn:find("spotlight", 1, true)
				and not mn:find("hook", 1, true) and not mn:find("damage", 1, true)
				and not mn:find("burn", 1, true) and not mn:find("debuff", 1, true)) then
			return true
		end
	end
	return false
end

function spot.hook_dist(h, x, y, t)
	local rx, ry = x - h.fx, y - h.fy
	local along = rx * h.ux + ry * h.uy
	local head = (t - h.t0) * h.speed
	if along < head - 180 or along > h.reach + 80 then return math.huge, 0 end
	local side = rx * -h.uy + ry * h.ux
	return math.abs(side), side
end

function spot.in_hook(pos, t, pad)
	local margin = pad or 32
	for _, h in pairs(spot.hooks) do
		if t <= h.ends then
			local ad, side = spot.hook_dist(h, pos.x, pos.y, t)
			if ad <= h.half + margin then return h, side end
		end
	end
	return nil, 0
end

function spot.update_track(key, pos, t)
	local tr = spot.tracks[key]
	if tr and t > tr.t and t - tr.t < 0.8 then
		local dt = t - tr.t
		local vx, vy = (pos.x - tr.x) / dt, (pos.y - tr.y) / dt
		local spd = math.sqrt(vx * vx + vy * vy)
		if spd <= 900 then
			tr.vx = tr.vx * 0.45 + vx * 0.55
			tr.vy = tr.vy * 0.45 + vy * 0.55
		else
			tr.vx, tr.vy = 0, 0
		end
		tr.x, tr.y, tr.z, tr.t = pos.x, pos.y, pos.z, t
	else
		tr = {x = pos.x, y = pos.y, z = pos.z, vx = 0, vy = 0, t = t}
		spot.tracks[key] = tr
	end
	return tr.vx, tr.vy
end

function spot.scan(hero, t)
	for k, h in pairs(spot.hooks) do
		if t<h.t0 or t>h.ends then spot.hooks[k]=nil end
	end
	for k, p in pairs(spot.particles) do
		if p.created and t<p.created then spot.particles[k]=nil
		elseif p.kind == "light" and t - (p.seen or p.created or t) > 6.0 then
			spot.particles[k] = nil
		elseif p.kind == "hook" and t - (p.created or t) > 4.0 then
			spot.particles[k] = nil
		end
	end

	-- Boss identification is needed by movement, protection and diagnostics
	-- even when the optional spotlight controller is turned off.
	local boss=spot.boss
	if boss and (not Entity.IsEntity(boss) or not Entity.IsAlive(boss) or Entity.IsDormant(boss)
		or Entity.IsSameTeam(hero,boss) or not room_boss(NPC.GetUnitName(boss))) then
		spot.boss,spot.boss_next=nil,0
	end
	if not spot.boss and (t>=spot.boss_next or t<spot.boss_next-0.8) then
		spot.boss_next=t+0.8
		for _,npc in ipairs(fight.world()) do
			if npc~=hero and scope.live_index(npc) and not Entity.IsSameTeam(hero,npc) then
				local name=NPC.GetUnitName(npc)
				if room_boss(name) and spot.is_boss_unit(name,npc) then
					spot.boss=npc
					local ab=NPC.GetAbility(npc,"dark_carnival_cogliacci_spotlight")
					local rv=ab and Ability.GetLevelSpecialValueFor(ab,"radius") or 0
					if rv and rv>=100 and rv<=700 then spot.radius=rv end
					break
				end
			end
		end
	end
	if not (ui.spotlight and ui.spotlight:Get()) then
		spot.lights,spot.active,spot.best,spot.aim={},false,nil,nil
		return
	end

	local lights, live_keys = {}, {}
	-- Preview observes the arena even when its movement controller is off.
	-- The arena CP0 stays at the stage centre; CP1..6 track the actual lights.
	local native = use("assets.dc_hazard").safe_zones()
	if native and #native>0 then
		for i,light in ipairs(native) do lights[i]=light end
	end
	local want_scan = spot.boss ~= nil or wants("DefeatBoss") or next(spot.particles) ~= nil or spot.active
	if #lights==0 and want_scan then
		local hpos_sp = Entity.GetAbsOrigin(hero)
		for _, npc in ipairs(fight.world()) do
			if not Entity.IsDormant(npc) and NPC.GetUnitName(npc) == "npc_dota_thinker" and spot.is_spotlight_thinker(npc) then
				local p = Entity.GetAbsOrigin(npc)
				if p and (p - hpos_sp):Length2D() < 4500 then
					local key = "e:" .. tostring(Entity.GetIndex(npc))
					local vx, vy = spot.update_track(key, p, t)
					live_keys[key] = true
					lights[#lights + 1] = {x = p.x, y = p.y, z = p.z, vx = vx, vy = vy, r = spot.radius}
				end
			end
		end
	end
	-- Particle fallback catches far spotlights even before/if the thinker is dormant across a huge arena
	if #lights == 0 then
		for idx, p in pairs(spot.particles) do
			if p.kind == "light" and p.pos then
				local key = "p:" .. tostring(idx)
				local vx, vy = spot.update_track(key, p.pos, t)
				live_keys[key] = true
				lights[#lights + 1] = {x = p.pos.x, y = p.pos.y, z = p.pos.z, vx = vx, vy = vy, r = p.radius or spot.radius}
			end
		end
	end
	for k in pairs(spot.tracks) do
		if not live_keys[k] then spot.tracks[k] = nil end
	end

	spot.lights = lights
	if #lights == 0 then
		spot.active, spot.best, spot.aim = false, nil, nil
		return
	end
	if not spot.active then spot.last_phase = t end
	spot.active = true

	local pos = Entity.GetAbsOrigin(hero)
	local best, best_score
	for _, l in ipairs(lights) do
		local d = fight.dist(pos.x, pos.y, l.x, l.y)
		local sc = d
		if not (native and #native>0) and spot.in_hook(l, t, 10) then sc = sc + 160 end
		if not best or sc < best_score then best, best_score = l, sc end
	end
	spot.best = best
end

function spot.safe_point_in(l, pref_x, pref_y, z, t)
	local max_r = math.max(25, l.r - 40)
	local dx, dy = pref_x - l.x, pref_y - l.y
	local dl = math.sqrt(dx * dx + dy * dy)
	if dl > max_r and dl > 1 then
		pref_x, pref_y = l.x + dx / dl * max_r, l.y + dy / dl * max_r
	end
	local cand = Vector(pref_x, pref_y, z)
	if GridNav.IsTraversable(cand) and not spot.in_hook(cand, t, 28) then return cand end
	-- Pick the best walkable point inside the circle clear of any active spotlight hook
	local best_p, best_s
	local rings = {0, max_r * 0.48, max_r * 0.85}
	for _, rr in ipairs(rings) do
		local cnt = rr == 0 and 1 or 8
		for i = 0, cnt - 1 do
			local a = i * (math.pi * 2 / cnt)
			local px, py = l.x + math.cos(a) * rr, l.y + math.sin(a) * rr
			local v = Vector(px, py, z)
			if GridNav.IsTraversable(v) then
				local h = spot.in_hook(v, t, 26)
				local sc = (h and 2000 or 0) + fight.dist(px, py, pref_x, pref_y)
				if not best_p or sc < best_s then best_p, best_s = v, sc end
			end
		end
	end
	return best_p or Vector(l.x, l.y, z)
end

function spot.outside_penalty(x, y)
	if not (spot.active and #spot.lights > 0) then return 0 end
	local best_over = math.huge
	for _, l in ipairs(spot.lights) do
		local safe_r = math.max(35, l.r - 42)
		local over = fight.dist(x, y, l.x, l.y) - safe_r
		if over <= 0 then return 0 end
		if over < best_over then best_over = over end
	end
	return 65 + best_over / 20
end

function spot.point_inside(x, y, pad)
	if not (spot.active and #spot.lights > 0) then return true end
	local p = pad or 42
	for _, l in ipairs(spot.lights) do
		if fight.dist(x, y, l.x, l.y) <= math.max(35, l.r - p) then return true end
	end
	return false
end

function spot.draw(hero)
	if not (spot.active and #spot.lights > 0 and hero and Entity.IsAlive(hero)) then return end
	local col = Color(90, 225, 255, 220)
	local steps = 36
	for _, l in ipairs(spot.lights) do
		local pts = {}
		local z = l.z or Entity.GetAbsOrigin(hero).z or 128
		for i = 0, steps do
			local a = i * (math.pi * 2 / steps)
			local s, vis = Render.WorldToScreen(Vector(l.x + math.cos(a) * l.r, l.y + math.sin(a) * l.r, z))
			if vis and s then
				pts[#pts + 1] = s
			elseif #pts > 1 then
				Render.PolyLine(pts, col, 2.5)
				pts = {}
			end
		end
		if #pts > 1 then Render.PolyLine(pts, col, 2.5) end
	end
	if spot.aim then
		local p = Entity.GetAbsOrigin(hero)
		if (spot.aim - p):Length2D() > 60 then
			local sa, va = Render.WorldToScreen(p)
			local sb, vb = Render.WorldToScreen(spot.aim)
			if va and vb and sa and sb then Render.Line(sa, sb, Color(90, 225, 255, 165), 2) end
		end
	end
end

function spot.is_bad_target(npc, t)
	local bt = run.bad_targets
	return bt ~= nil and bt[npc] ~= nil and t < bt[npc]
end

function spot.mark_bad_target(npc, t, dur)
	run.bad_targets = run.bad_targets or {}
	run.bad_targets[npc] = t + (dur or 8)
end

-- Rejects decorative / grandstand enemies behind arena fences (e.g. Puppet King crowd puppets).
-- Boss units (`u.big`) get wider Z and ring margins so raised-stage / edge-hugging bosses never freeze our AI.
spot._dir8, spot._dir12 = {}, {}
for k = 0, 7 do
	local a = k * (math.pi / 4)
	spot._dir8[k + 1] = {math.cos(a), math.sin(a)}
end
for k = 0, 11 do
	local a = k * (math.pi / 6)
	spot._dir12[k + 1] = {math.cos(a), math.sin(a)}
end

function spot.is_reachable(pos, u)
	local uz = u.z or pos.z
	local max_dz = u.big and 290 or 155
	if math.abs(uz - pos.z) > max_dz then return false end
	if plates.grid_ok(u.x, u.y, pos.z) then return true end
	local rr = u.big and math.min(420, (u.hull or 24) + 210) or math.min(220, (u.hull or 24) + 115)
	local dirs = u.big and spot._dir12 or spot._dir8
	for i = 1, #dirs do
		local d = dirs[i]
		if plates.grid_ok(u.x + d[1] * rr, u.y + d[2] * rr, pos.z) then
			return true
		end
	end
	if u.big and rr > 180 then
		local r2 = rr * 0.55
		local dirs8 = spot._dir8
		for i = 1, 8 do
			local d = dirs8[i]
			if plates.grid_ok(u.x + d[1] * r2, u.y + d[2] * r2, pos.z) then
				return true
			end
		end
	end
	return false
end

function spot.filter_reachable(pos, units, t)
	local good = {}
	for _, u in ipairs(units) do
		local is_real_boss = u.big and spot.is_boss_unit(u.name, u.npc)
		if not spot.is_bad_target(u.npc, t) and (is_real_boss or u.prio_destroy or spot.is_reachable(pos, u)) then
			good[#good + 1] = u
		end
	end
	if #good > 0 then return good, true end
	-- Second pass: ignore temporary bad_targets, still prefer navigable ground or real boss
	for _, u in ipairs(units) do
		local is_real_boss = u.big and spot.is_boss_unit(u.name, u.npc)
		if is_real_boss or u.prio_destroy or spot.is_reachable(pos, u) then good[#good + 1] = u end
	end
	return #good > 0 and good or units, #good > 0
end

-- Snap any target point to the nearest traversable tile within a short radial search
function spot.snap_walkable(pt, max_r)
	if not pt then return nil end
	if GridNav.IsTraversable(pt) then return pt end
	for r = 64, (max_r or 384), 64 do
		for k = 0, 11 do
			local a = k * (math.pi / 6)
			local c = Vector(pt.x + math.cos(a) * r, pt.y + math.sin(a) * r, pt.z)
			if GridNav.IsTraversable(c) then return c end
		end
	end
	return nil
end

-- Compute true interior center of a boss arena (used both right after entering a boss room to trigger
-- boss spawn early, AND during invulnerable jump/curtain phases). Never sticks AFK at the entrance door!
function spot.arena_center(hero, pos)
	local start_p = run.stage_start_pos
	-- 1) If we recently saw a live boss in this arena, prefer its arena location
	if run.last_boss_pos and (now() - (run.last_boss_seen or 0)) < 18
		and (run.last_boss_pos - pos):Length2D() < 5500 then
		local snapped = spot.snap_walkable(run.last_boss_pos, 320)
		if snapped then return snapped end
	end
	-- 2) If teammates already walked deep inside the arena (>320u from entrance), join their center
	local sx, sy, n = 0, 0, 0
	for _, u in ipairs(fight.world()) do
		if u ~= hero and Entity.IsAlive(u) and NPC.IsHero(u) and not NPC.IsIllusion(u) and Entity.IsSameTeam(hero, u) then
			local p = Entity.GetAbsOrigin(u)
			local deep = (not start_p) or (p - start_p):Length2D() > 320
			if deep and (p - pos):Length2D() < 4800 and GridNav.IsTraversable(p) then
				sx, sy, n = sx + p.x, sy + p.y, n + 1
			end
		end
	end
	if n > 0 then
		local v = spot.snap_walkable(Vector(sx / n, sy / n, pos.z), 256)
		if v then return v end
	end
	-- 3) Active server direction hint away from entrance
	if run.hints then
		for _, h in pairs(run.hints) do
			if h.pos and (math.abs(h.pos.x) > 1 or math.abs(h.pos.y) > 1) then
				local d_start = start_p and (h.pos - start_p):Length2D() or 999
				if d_start > 280 and (h.pos - pos):Length2D() < 5500 then
					local v = spot.snap_walkable(h.pos, 320)
					if v then return v end
				end
			end
		end
	end
	-- 4) Cached computed arena center for this room
	if run.boss_center_pt and (run.boss_center_pt - pos):Length2D() < 5000 then
		return run.boss_center_pt
	end
	-- 5) Midpoint between room entrance and room exit (in Dark Carnival boss rooms entrance & exit sit opposite!)
	local ex = exit_spot and exit_spot(hero) or nil
	if start_p and ex then
		local span = (ex - start_p):Length2D()
		if span >= 550 and span <= 6500 then
			local mid = Vector((start_p.x + ex.x) * 0.5, (start_p.y + ex.y) * 0.5, pos.z)
			local snapped = spot.snap_walkable(mid, 384)
			if snapped then
				run.boss_center_pt = snapped
				return snapped
			end
		end
	end
	-- 6) 16-ray open-interior projection away from previous backstage room to reach true arena center
	local origin_p = start_p or pos
	local prev_p = run.prev_room_pos
	local best_pt, best_sc = nil, 0
	for k = 0, 15 do
		local a = k * (math.pi / 8)
		local ux, uy = math.cos(a), math.sin(a)
		local clear_d = 0
		for dist_s = 120, 2200, 100 do
			local tp = Vector(origin_p.x + ux * dist_s, origin_p.y + uy * dist_s, pos.z)
			if GridNav.IsTraversable(tp) then
				clear_d = dist_s
			else
				break
			end
		end
		if clear_d >= 420 then
			local sc = clear_d
			if prev_p then
				local px, py = origin_p.x - prev_p.x, origin_p.y - prev_p.y
				local pl = math.sqrt(px * px + py * py)
				if pl > 50 then
					local dot = (ux * px + uy * py) / pl
					sc = sc + dot * 420
				end
			end
			if sc > best_sc then
				best_sc = sc
				local target_d = math.max(420, math.min(1050, clear_d * 0.55))
				best_pt = Vector(origin_p.x + ux * target_d, origin_p.y + uy * target_d, pos.z)
			end
		end
	end
	if best_pt then
		local snapped = spot.snap_walkable(best_pt, 256)
		if snapped then
			run.boss_center_pt = snapped
			return snapped
		end
	end
	if run.safe and (run.safe - pos):Length2D() < 3200 and GridNav.IsTraversable(run.safe) then
		return run.safe
	end
	-- 7) Nothing worked (fresh room, Nav not built yet, fog): step straight INTO the room along the
	--    entry direction (stage_start minus previous room). Being inside the arena is what triggers the
	--    boss spawn; standing at the door waiting for Nav to build is exactly the AFK we keep seeing.
	if start_p and prev_p then
		local ax, ay = start_p.x - prev_p.x, start_p.y - prev_p.y
		local al = math.sqrt(ax * ax + ay * ay)
		if al > 1 then
			return Vector(start_p.x + ax / al * 750, start_p.y + ay / al * 750, start_p.z)
		end
	end
	if start_p then
		return Vector(start_p.x, start_p.y, start_p.z)
	end
	log("arena_center: no reference point available (nav missing & no entry history)")
	return nil
end

-- Penalty for enemy linear projectiles whose ray will pass near (x, y) within the next ~1.15s.
function spot.proj_hazard_cost(x, y, t)
	local ph = shared.proj_hazards
	if not ph then return 0 end
	local cost = 0
	for k, p in pairs(ph) do
		if t >= p.until_t then
			ph[k] = nil
		else
			local elapsed = t - p.t
			if elapsed >= 0 then
				local px = p.x + p.vx * elapsed
				local py = p.y + p.vy * elapsed
				local rem = p.dist - p.speed * elapsed
				if rem > 0 then
					local dx, dy = x - px, y - py
					local s = dx * p.ux + dy * p.uy
					local horizon = math.min(rem, p.speed * 1.15)
					if s >= -40 and s <= horizon then
						local perp = math.abs(dx * (-p.uy) + dy * p.ux)
						local w = p.radius + 45
						if perp < w then
							local time_w = 1 - math.max(0, s) / (p.speed * 1.35 + 1)
							cost = cost + 5.5 * (1 - perp / w) * math.max(0.25, time_w)
						end
					end
				end
			end
		end
	end
	return cost
end

-- Cost of the live field and linear projectiles.
-- In Native v4 mode, keep a moderate weight (2.5x instead of 6x) so kiting avoids heavy AoEs
-- without overpowering melee-creep repulsion and walking straight into creep swarms!
function spot.point_hazard(x, y, t)
	t = t or now()
	local d_mul = (shared.dc_dodger_native_active == true) and 2.5 or 6
	return (shared.danger_at and shared.danger_at(x, y) * d_mul or 0)
		+ spot.proj_hazard_cost(x, y, t)
end

local function spot_cost(x, y, units, margin, focus, range, want, now_t)
	local t = now_t or now()
	-- Telegraphed spells, linear projectiles: never step back into them
	local c = spot.point_hazard(x, y, t) + spot.outside_penalty(x, y)
	local zone = run.guard_zone
	if zone then
		local outside = fight.dist(x, y, zone.center.x, zone.center.y) - zone.radius + 80
		if outside > 0 then c = c + math.min(10, outside / 55) end
	end
	local stand = run and run.standoff
	local m = margin or 0
	for i = 1, #units do
		local u = units[i]
		-- Destructible boss objects (Ice Spire, Nether Ward, Anchor, Tombstone...) NEVER repel the hero!
		if not u.prio_destroy then
			local dx, dy = x - u.x, y - u.y
			local d2 = dx * dx + dy * dy
			if u.caster_boss then
				-- Magic bosses (Lich, Pugna, Morphling, Cogliacci, Aghanim): only avoid pixel-overlap & active close auras (Frost Shield).
				local aura_r = u.reach or 0
				local pix_r = (u.hull or 48) + 95
				local lim_c = math.max(aura_r + 25, pix_r)
				if d2 < lim_c * lim_c then
					local d_now = math.sqrt(d2)
					if aura_r > 0 and d_now < aura_r + 25 then
						c = c + 2.8 * (aura_r + 25 - d_now) / 100
					end
					if d_now < pix_r then
						c = c + 5.5 * (1 - d_now / pix_r)
					end
				end
			else
				local rm = u.reach + m
				local rm2 = rm * rm
				local pen_now = 0
				local d_now = nil
				if d2 < 810000 or d2 < rm2 then
					d_now = math.sqrt(d2)
					local depth = rm - d_now
					if depth > 0 then pen_now = pen_now + u.threat * depth / 100 end
					if d_now < 900 then pen_now = pen_now + u.threat * 0.08 * (900 - d_now) / 900 end
					-- Keep enough room to sidestep near the boss.
					if u.big and (u.threat or 0) >= 2.0 then
						local pix_r = (u.hull or 48) + 120
						if d_now < pix_r then
							pen_now = pen_now + 6.5 * (1 - d_now / pix_r)
						end
					end
				end
				-- Predictive cost at u.pos + u.vel * 0.45s (clamped to 450u step so blinks/teleports don't distort)
				local vx, vy = u.vx or 0, u.vy or 0
				local pen_fut = 0
				local d_fut = nil
				if vx ~= 0 or vy ~= 0 then
					local sx, sy = vx * 0.45, vy * 0.45
					local sl2 = sx * sx + sy * sy
					if sl2 > 202500 then
						local sc = 450 / math.sqrt(sl2)
						sx, sy = sx * sc, sy * sc
					end
					local fdx, fdy = x - (u.x + sx), y - (u.y + sy)
					local fd2 = fdx * fdx + fdy * fdy
					if fd2 < 810000 or fd2 < rm2 then
						d_fut = math.sqrt(fd2)
						local depth_f = rm - d_fut
						if depth_f > 0 then pen_fut = pen_fut + u.threat * depth_f / 100 end
						if d_fut < 900 then pen_fut = pen_fut + u.threat * 0.08 * (900 - d_fut) / 900 end
					end
				end
				c = c + (pen_now >= pen_fut * 0.85 and pen_now or (pen_fut * 0.85))
				-- Ranged heroes: deep stand-off bonus vs melee while still able to hit from afar
				if stand and not u.ranged then
					local eff_d = d_now
					if not eff_d then
						local cap_d = rm + 812
						eff_d = (d2 >= cap_d * cap_d) and cap_d or math.sqrt(d2)
					end
					if d_fut and d_fut < eff_d then eff_d = d_fut end
					if eff_d > rm + 140 then
						local extra = (eff_d - rm - 140) / 420
						if extra > 1.6 then extra = 1.6 end
						c = c - u.threat * 0.05 * extra
					end
				end
			end
		end
	end
	if focus then
		local gap = fight.dist(x, y, focus.x, focus.y) - range
		if gap > 0 then c = c + want * gap / 150 end
	end
	local fctx = run and run._team_fctx
	if fctx then
		c = c + TEAM.formation_cost(fctx, x, y)
	end
	-- Arc Warden Magnetic Field anchor: ONLY gently prefer staying inside our bubble when truly safe (c < 0.35),
	-- NEVER strong enough to block kiting or yank the hero back into chasing melee packs!
	local awf = fight.aw_field
	if awf and t < awf.until_t and c < 0.35 then
		local fdx, fdy = x - awf.x, y - awf.y
		local fr = (awf.r or 325) - 10
		if fdx * fdx + fdy * fdy <= fr * fr then
			c = c - 0.55
		end
	end
	-- Only bias positions while a fight or intercept is possible inside.
	local lca = run.guard_zone
	if lca and t < (lca.until_t or 0) and c < 1.8 then
		local ldx, ldy = x - lca.x, y - lca.y
		local lr = math.max(120, (lca.r or 450) - 40)
		if ldx * ldx + ldy * ldy <= lr * lr then
			c = c - 0.75
		end
	end
	return c
end

-- Ground known to be open: every cell a mob or the hero has stood on. The nav grid doesn't see
-- arena walls, so ground nobody has walked yet may be one.
local mark_ground, blocked, closed_cost, walkable, best_spot, combat_step, dodge_cast
do
local CELL = 128
local function cell_key(x, y) return math.floor(x / CELL) * 65536 + math.floor(y / CELL) end
local function known_ground(x, y)
	local g = run.ground
	return g ~= nil and g[cell_key(x, y)] == true
end
function mark_ground(hero)
	local g = run.ground
	if not g then g = {} run.ground = g end
	local p = Entity.GetAbsOrigin(hero)
	g[cell_key(p.x, p.y)] = true
	for _, u in ipairs(fight.enemies(hero, p, 2000)) do g[cell_key(u.x, u.y)] = true end
end

-- Walls learned by walking into them (fences and props the nav grid doesn't have), within 70.
local function learned_wall(x, y, now_t)
	local walls = run.walls
	if not walls then return false end
	local t = now_t or now()
	for _, w in ipairs(walls) do
		local dx, dy = w.x - x, w.y - y
		if dx * dx + dy * dy < 4900 and t < w.until_t then return true end
	end
	return false
end

function blocked(x, y, z, now_t)
	return not plates.grid_ok(x, y, z) or learned_wall(x, y, now_t)
end

-- how bad it is to keep going one way: enemies further down that line and walls in it
local function lane_cost(hx, hy, z, angle, units, pushing, dx_in, dy_in, now_t)
	local dx = dx_in or math.cos(angle)
	local dy = dy_in or math.sin(angle)
	local c = 0
	-- first wall down the lane: close ahead is a dead end, far off only a bit worse
	for d = 64, 900, 64 do
		if blocked(hx + dx * d, hy + dy * d, z, now_t) then
			c = c + (d < 300 and 8 or d < 550 and 4 or 2)
			break
		end
	end
	if not known_ground(hx + dx * 250, hy + dy * 250) then
		c = c + (pushing and 0.25 or 2)
	end
	if not known_ground(hx + dx * 500, hy + dy * 500) then
		c = c + (pushing and 0.15 or 1)
	end
	local ax, ay = hx + dx * 500, hy + dy * 500
	local bx, by = hx + dx * 900, hy + dy * 900
	for i = 1, #units do
		local u = units[i]
		local adx, ady = ax - u.x, ay - u.y
		if adx * adx + ady * ady < 122500 then c = c + u.threat end
		local bdx, bdy = bx - u.x, by - u.y
		if bdx * bdx + bdy * bdy < 160000 then c = c + u.threat * 0.5 end
	end
	return c
end

-- how cornered a spot is: walls around it at two distances
local OPEN_DIRS = {}
for i = 0, 7 do OPEN_DIRS[#OPEN_DIRS + 1] = {math.cos(i * math.pi / 4), math.sin(i * math.pi / 4)} end
function closed_cost(x, y, z, pushing, now_t)
	local c = 0
	local u_near = pushing and 0.05 or 0.3
	local u_far = pushing and 0.02 or 0.1
	for _, d in ipairs(OPEN_DIRS) do
		local ax, ay, bx, by = x + d[1] * 350, y + d[2] * 350, x + d[1] * 700, y + d[2] * 700
		if blocked(ax, ay, z, now_t) then c = c + 0.6
		elseif not known_ground(ax, ay) then c = c + u_near
		elseif blocked(bx, by, z, now_t) then c = c + 0.25
		elseif not known_ground(bx, by) then c = c + u_far end
	end
	return c
end

-- spots a move ran into without getting anywhere: ledges and thin walls the grid check misses
local function near_wall(x, y, fx, fy, now_t)
	local walls = run.walls
	if not walls then return false end
	local t = now_t or now()
	local sx, sy = x - fx, y - fy
	local len2 = math.max(1, sx * sx + sy * sy)
	for _, w in ipairs(walls) do
		if t < w.until_t then
			-- distance from the wall point to the segment we'd walk (72u avoids sealing tight corridors)
			local k = math.max(0, math.min(1, ((w.x - fx) * sx + (w.y - fy) * sy) / len2))
			local ddx, ddy = (fx + sx * k) - w.x, (fy + sy * k) - w.y
			if ddx * ddx + ddy * ddy < 5184 then return true end
		end
	end
	return false
end

-- every 40 units along the way: a blocked strip can be a single 64 cell wide
function walkable(x, y, z, fx, fy, now_t)
	local ddx, ddy = x - fx, y - fy
	local d = math.sqrt(ddx * ddx + ddy * ddy)
	local steps = math.max(1, math.ceil(d / 40))
	local inv = 1 / steps
	for i = 1, steps do
		local k = i * inv
		local px, py = fx + ddx * k, fy + ddy * k
		if not plates.traversable_xyz(px, py, z, 62) then return false end
	end
	return not near_wall(x, y, fx, fy, now_t)
end

-- buffs that turn each attack into area damage / high-value bubble or arena brawler:
-- worth standing & swinging instead of running away with swings=0!
local AOE_ATTACK_BUFFS = {"flak", "magnetic_field", "overwhelming_odds", "gladiators_unite"}
local function snap_volley(hero,t)
	-- Короткое окно до появления модификатора после принятого каста.
	return (run.snap_shred_t and t>=run.snap_shred_t and t-run.snap_shred_t<1.20)
		or NPC.HasModifier(hero,"modifier_snapfire_lil_shredder_buff")
		or NPC.HasModifier(hero,"modifier_snapfire_lil_shredder_buff_dc")
		or NPC.HasModifier(hero,"modifier_snapfire_lil_shredder")
end

local function attack_buff_up(hero)
	local t = now()
	if run.buff_check and t < run.buff_check.until_t then return run.buff_check.up end
	local up = false
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local name = Modifier.GetName(m) or ""
		for _, part in ipairs(AOE_ATTACK_BUFFS) do
			if name:find(part, 1, true) then up = true break end
		end
		if up then break end
	end
	run.buff_check = {up = up, until_t = t + 0.25}
	return up
end

-- seconds between attacks and the wind-up before the hit leaves; the engine gives 0 for a
-- moment after respawn, hence the fallbacks
local function attack_interval(hero)
	local v = NPC.GetSecondsPerAttack(hero, false)
	if v > 0.2 then return v end
	local aps = NPC.GetAttacksPerSecond(hero, false)
	if aps > 0 then return 1 / aps end
	return 1.6
end

local function attack_point(hero)
	local v = NPC.GetAttackAnimPoint(hero)
	if v > 0 and v < 1.5 then return v end
	return 0.35
end

local function face_time(hero, target)
	local v = NPC.GetTimeToFace(hero, target)
	if v >= 0 and v < 2 then return v end
	return 0.15
end

-- Cache only a real attack. After a short allowance for turning and
-- latency, the animation or the engine must confirm that it started.
local function start_swing(hero,target,t,point,units,tide_only,basic_only)
	if fight.largo_active(hero) then return false end
	if fight.ship_pending(hero,TAG) then return false end
	local pending=shared.dc_dodger_pending
	if pending and (type(pending)~="table" or (pending.free_window or 0)<face_time(hero,target)+point+0.05) then return false end
	local sent,_,redirected,reason
	if not basic_only and run.cleave and not pending and t>=(shared.dodge_until or 0) then
		sent=fight.cast_tide(hero,target,units,TAG,scope.spell_user_enabled,point,tide_only)
	end
	if not sent then
		if tide_only then return false end
		sent,_,redirected,reason=order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET,target)
	end
	-- A high-priority target can need one unsafe step. Use a target we
	-- can hit in place while the lane is closed. Never cancel a redirect.
	if reason=="blocked" and units then
		local pos=Entity.GetAbsOrigin(hero)
		local reach=math.max(1,(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)-8)
		local alt
		for _,u in ipairs(units) do
			if u.npc and u.npc~=target and u.visible~=false and not u.decoy then
				local d=fight.dist(pos.x,pos.y,u.x,u.y)
				if d<=reach and clear_line(pos,Vector(u.x,u.y,pos.z)) then
					alt,reach=u.npc,d
				end
			end
		end
		if alt then
			target=alt
			sent,_,redirected,reason=order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET,target)
		end
	end
	-- The previous order is still active. Its original acknowledgement
	-- and release deadline must survive both direct and fallback attempts.
	if reason=="kept" then return true end
	if sent and not redirected then
		local protected=NPC.GetUnitName(target)=="npc_dota_lich_ice_spire" or NPC.IsBoss(target)
		local ack=t+face_time(hero,target)+(protected and math.min(0.34,point+0.07) or 0.18)
		run.swing={target=target,t=t,in_range=true,ack=ack,release=ack+point}
		run.last_shot,run.last_move=t,nil
		fight.spear_order(hero,target,t,attack_interval(hero))
		if run.snap_physical then run.snap_target=target end
	else
		run.swing=nil
	end
	return sent
end

local function attack_clock(hero,t,hx,hy,range,spa)
	local anim,swing=run.anim,run.swing
	local swinging=anim and t<anim.t+anim.point+0.03
	local ZHelpers = integration("animation")
	if not swinging and type(ZHelpers)=="table" and type(ZHelpers.get_attack_phase_left_time)=="function" then
		local ok,left=pcall(ZHelpers.get_attack_phase_left_time,hero)
		swinging=ok and type(left)=="number" and left>0 and left<1.5
	end
	if swing then
		local st=swing.target
		if (not anim or anim.t<swing.t) and t<swing.release
			and (t<swing.ack or NPC.IsAttacking(hero))
			and st and Entity.IsEntity(st) and Entity.IsAlive(st) and not Entity.IsDormant(st) then
			local p=Entity.GetAbsOrigin(st)
			if p and fight.dist(hx,hy,p.x,p.y)<=range+(NPC.GetHullRadius(st) or 24)+95 then
				return true,false
			end
		end
		run.swing=nil
	end
	return swinging,not anim or t>=anim.t+spa-0.05
end

-- what to shoot in reach: heroes (FFA), then ranged, then same-lane enemies that die soonest
function scope.aim_kisses(hero,t,leaving)
	if not run.kisses_at then return false end
	local age=t-run.kisses_at
	local active=NPC.HasModifier(hero,"modifier_snapfire_mortimer_kisses")
		or NPC.HasModifier(hero,"modifier_snapfire_mortimer_kisses_dc")
	if not active then
		if age>=0 and age<0.45 and not leaving then return true end
		run.kisses_at,run.kisses_aim,run.kisses_next=nil,nil,nil
		return false
	end
	local pos=Entity.GetAbsOrigin(hero)
	if leaving or shared.dc_dodger_pending or spot.active or shared.dc_spotlight_active
		or hp_frac(hero)<0.40 or spot.point_hazard(pos.x,pos.y,t)>=0.5 then
		return scope.stop_kisses(hero,t)
	end
	if t<(run.kisses_next or 0) then return true end
	run.kisses_next=t+0.14
	local ult=NPC.GetAbility(hero,"snapfire_mortimer_kisses") or NPC.GetAbility(hero,"snapfire_mortimer_kisses_dc")
	if not ult then return scope.stop_kisses(hero,t) end
	local units=fight.enemies(hero,pos,math.max(2400,Ability.GetCastRange(ult) or 0)+400)
	local x,y=fight.kisses_aim(hero,units,ult,true)
	if not x then return scope.stop_kisses(hero,t) end
	local aim=Vector(x,y,pos.z)
	if not run.kisses_aim or (run.kisses_aim-aim):Length2D()>95 then
		-- Only an active modifier turns a move into steering. Never move after it expires.
		if order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,aim,nil,true) then run.kisses_aim=aim end
	end
	return true
end

local function kisses_active(hero,t)
	return NPC.HasModifier(hero,"modifier_snapfire_mortimer_kisses")
		or NPC.HasModifier(hero,"modifier_snapfire_mortimer_kisses_dc")
		or (run.kisses_at and t>=run.kisses_at and t-run.kisses_at<6.0)
end

-- Во время Mortimer Kisses движение задаёт прицел. Сначала явный STOP.
function scope.stop_kisses(hero,t)
	if not kisses_active(hero,t) or t<(run.kisses_stop_until or 0) then return false end
	if not order(ORDER.DOTA_UNIT_ORDER_STOP) then return false end
	run.kisses_at,run.kisses_stop_until=nil,t+0.35
	run.swing,run.anim,run.last_move,run.mv=nil,nil,nil,nil
	run.next_order,run.next_think=t,t
	run.kisses_next,run.kisses_aim=nil,nil
	log("stop Mortimer Kisses")
	return true
end

-- Только фактически доступный удар. Проверяем край движущегося света на момент выстрела.
function scope.satanic_step(hero,pos,t,light,units)
	local hp=hp_frac(hero)
	local active=NPC.HasModifier(hero,"modifier_item_satanic_unholy")
		or NPC.HasModifier(hero,"modifier_item_satanic_active")
		or (run.satanic_t and t>=run.satanic_t and t-run.satanic_t<0.45)
	if not active and (hp>=0.62 or not ui.items:Get()) then return false end
	local item=not active and NPC.GetItem(hero,"item_satanic",false)
	local ms=Enum.ModifierState
	if not active and (not item or not Ability.IsCastable(item,NPC.GetMana(hero))
		or NPC.HasState(hero,ms.MODIFIER_STATE_MUTED) or fight.item_buff_active(hero,item)) then return false end
	if NPC.IsStunned(hero) or NPC.HasState(hero,ms.MODIFIER_STATE_DISARMED)
		or NPC.IsChannellingAbility(hero) or fight.largo_active(hero) or fight.ship_pending(hero,TAG)
		or shared.dc_dodger_pending or spot.point_hazard(pos.x,pos.y,t)>0.2
		or (run._is_snapfire and kisses_active(hero,t)) or (run.kisses_stop_until and t<run.kisses_stop_until) then return false end
	local range=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)-8
	local melee=not NPC.IsRanged(hero)
	if melee then range=range+(NPC.GetHullRadius(hero) or 24) end
	units=units or fight.enemies(hero,pos,range+90)
	local best,score
	for _,u in ipairs(units) do
		local d=fight.dist(pos.x,pos.y,u.x,u.y)
		if u.npc and u.visible~=false and not (u.decoy or u.attack_only or u.prio_destroy)
			and (u.hp or 0)>0 and d<=range+(melee and (u.hull or 24) or 0)
			and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc)
			and not NPC.HasState(u.npc,ms.MODIFIER_STATE_INVULNERABLE)
			and not (ms.MODIFIER_STATE_ATTACK_IMMUNE and NPC.HasState(u.npc,ms.MODIFIER_STATE_ATTACK_IMMUNE))
			and clear_line(pos,Vector(u.x,u.y,u.z or pos.z)) then
			local cost=d-(u.npc==run.focus and 160 or 0)-(u.big and 220 or 0)
			if not score or cost<score then score,best=cost,u end
		end
	end
	if not best then return false end
	local point=attack_point(hero)
	local swinging,ready=attack_clock(hero,t,pos.x,pos.y,range,attack_interval(hero))
	if light then
		local dt=face_time(hero,best.npc)+point+0.16
		local limit=math.max(0,(light.r or 305)-(NPC.GetHullRadius(hero) or 24)-55)
		local x,y=pos.x-light.x,pos.y-light.y
		if x*x+y*y>limit^2 or (x-(light.vx or 0)*dt)^2+(y-(light.vy or 0)*dt)^2>limit^2 then return false end
	end
	if swinging then return active or false end
	if not ready then return false end
	if not start_swing(hero,best.npc,t,point,nil,false,true) or not run.swing then return false end
	run.focus,run.spot,run.mv=best.npc,nil,nil
	set_task("fight","satanic")
	if item and Ability.CastNoTarget(item,false,false,true,TAG)~=false then
		run.satanic_t=t
		log("item item_satanic on attack",NPC.GetUnitName(best.npc),light and "spotlight" or "combat")
	end
	return true
end

local function bonus_chicken(u)
	return u.name=="npc_dota_creature_bonus_chicken" and ui.chicken:Get() and not u.decoy
end

-- Finish dangerous side-objective enemies before chasing a different
-- captain. Only interrupt target selection for a real, in-place hit.
function spot.elite_finish(hero,units,pos,range)
	local best,rank,dmg
	local state=Enum.ModifierState
	for _,u in ipairs(units) do
		local n=u.npc
		if u.prio_destroy and not u.decoy and u.visible~=false and (u.hp or 0)>0 then return end
		if n and u.elite~=false and u.visible~=false and not (u.decoy or u.attack_only)
			and (pos.x-u.x)^2+(pos.y-u.y)^2<=math.max(0,range+(u.hull or 24)-16)^2
			and Entity.IsEntity(n) and Entity.IsAlive(n) and not Entity.IsDormant(n)
			and (u.elite or NPC.HasModifier(n,"modifier_dark_carnival_elite")) then
			dmg=dmg or math.max(1,(NPC.GetMinDamage(hero) or 0)+(NPC.GetBonusDamage(hero) or 0))
			local hp=Entity.GetHealth(n)
			local frac=hp/math.max(1,u.max_hp or Entity.GetMaxHealth(n))
			local low=hp<=dmg*1.6 or (frac<=0.16 and hp<=dmg*4)
			if hp>0 and low and not NPC.HasState(n,state.MODIFIER_STATE_INVULNERABLE)
				and not (state.MODIFIER_STATE_ATTACK_IMMUNE and NPC.HasState(n,state.MODIFIER_STATE_ATTACK_IMMUNE))
				and not NPC.HasState(n,state.MODIFIER_STATE_OUT_OF_GAME)
				and clear_line(pos,Vector(u.x,u.y,u.z or pos.z)) then
				local cost=hp/dmg+frac+face_time(hero,n)
				if not rank or cost<rank then best,rank=u,cost end
			end
		end
	end
	return best
end

-- Score only targets already in range. This never changes the movement
-- destination or overrides the team's objective, boss, arena or dodge.
function scope.relic_attack(hero,units,hx,hy,range,damage)
	if #units<2 then return end
	local key=hero_key(hero):gsub("_dc$","")
	local acorn=key=="hoodwink" and fight.has_relic(hero,"seed_repeater")
	local fury=key=="ursa" and fight.has_relic(hero,"sharp_shredders")
		and (NPC.HasModifier(hero,"modifier_ursa_overpower") or NPC.HasModifier(hero,"modifier_ursa_overpower_dc"))
	local rage=key=="troll_warlord" and fight.has_relic(hero,"rage_band")
	local nova=key=="venomancer" and fight.has_relic(hero,"miasma_fang")
	if not (acorn or fury or rage or nova) then return end
	local best,score,checked=nil,0,0
	for _,u in ipairs(units) do
		local d2=(hx-u.x)^2+(hy-u.y)^2
		if d2<=(range+(u.hull or 24))^2 and not (u.big or u.hero or u.prio_destroy or u.attack_only)
			and fight.volley_target(u,true) and (acorn or (u.hp or math.huge)<=damage*1.25) then
			local value=0
			if acorn then
				local n=0
				for _,v in ipairs(units) do
					if v~=u and not (v.decoy or v.attack_only or v.immune) and v.visible~=false
						and (v.x-u.x)^2+(v.y-u.y)^2<=450^2 then
						n=n+1
						if n>=4 then break end
					end
				end
				value=n*0.52
			elseif fury or rage then
				value=1.6
			elseif nova and (NPC.HasModifier(u.npc,"modifier_venomancer_venomous_gale")
				or NPC.HasModifier(u.npc,"modifier_venomancer_venomous_gale_dc")) then
				for _,v in ipairs(units) do
					if v~=u and v.visible~=false and not (v.decoy or v.attack_only or v.immune)
						and (v.x-u.x)^2+(v.y-u.y)^2<=500^2 then value=2.3; break end
				end
			end
			value=value-math.min(1,(u.hp or damage)/damage)*0.1-d2/2000000
			if value>score then best,score=u,value end
			checked=checked+1
			if checked>=12 then break end
		end
	end
	return best,score
end

local function target_in_range(hero, units, hx, hy, range, z, team_prio, shot_time)
	local dmg = math.max(1, (NPC.GetMinDamage(hero) or 0) + (NPC.GetBonusDamage(hero) or 0))
	local ranged = NPC.IsRanged(hero)
	local origin = z and Vector(hx, hy, z) or nil
	local want_boss = wants("DefeatBoss")
	local focus_npc = run.focus
	local recent = run.snap_physical and run.last_shot and now()-run.last_shot
	local snap_lock = recent and recent>=0 and recent<0.85 and run.snap_target
	local spear_lock = fight.spear_focus(hero,now())
    local flak=run._is_sniper and not (fight.brawl or run.guard_zone or want_boss or run.minigame)
        and fight.sniper_flak_target(hero,units,hx,hy,range,attack_point(hero))
	if team_prio==nil and not fight.brawl then team_prio=TEAM.priority_target(units) end
	local prio_npc = team_prio and team_prio.npc or nil
	local cone=run.cleave and fight.tide_cone(hero,attack_point(hero))
	local proc,proc_score
	if not (team_prio or fight.brawl or run.guard_zone or want_boss or run.minigame or run.priority) then
		proc,proc_score=scope.relic_attack(hero,units,hx,hy,range,dmg)
	end
	local has_real = false
	for i = 1, #units do
		local u = units[i]
		if u.visible ~= false and not u.decoy then has_real = true break end
	end
	local best, best_score
	for i = 1, #units do
		local u = units[i]
		if u.visible ~= false and not (has_real and u.decoy) then
			local dx, dy = hx - u.x, hy - u.y
			local lim = range + (u.hull or 24)
			local d2 = dx * dx + dy * dy
			if d2 <= lim * lim then
				local d = math.sqrt(d2)
				-- Optimistic score (assuming clear LOS): skip expensive clear_line raycast if it can't beat best!
				local score = math.min(5, u.hp / dmg) + d / 300
				if shot_time and #units>1 and TEAM.covered(u,shot_time) and TEAM.target_score(u)<550 then
					score=score+2.5
				end
				if u.prio_destroy then
					-- Boss wards/summons (Ice Spire, Nether Ward, Homing Missile, Anchor, Tonic Vessel, Tombstone, Crystal, Eggs)
					-- ALWAYS outrank the boss so the hero deletes them immediately!
					score = score - 14.5 - math.max(0, (u.prio_destroy - 1100) * 0.01)
				else
					if u.ranged then score = score - 2 end
					if u.big and (want_boss or spot.is_boss_unit(u.name, u.npc)) then score = score - 9.5 end
					if u.hero then score = score - 8 end
					-- Unified 4-bot focus: all 4 bots converge onto the same priority threat
					if prio_npc and u.npc == prio_npc then
						score = score - 6.5
					elseif not fight.brawl then
						local ts = TEAM.target_score(u)
						if ts >= 650 then score = score - 4.5 end
					end
				if not u.prio_destroy then
					if run.frontline and run.priority == u then score = -12 + d / 2000
					elseif run.ranged_focus and not prio_npc and not want_boss and not u.big and not u.hero then
						score = d / 100
					end
					local zone = run.guard_zone
					if zone and fight.dist(zone.center.x, zone.center.y, u.x, u.y) > zone.radius + 60 then score = score + 16 end
				end
				end
				if cone and u.prio_destroy then
					score=score-1000
				elseif cone and not run.guard_zone and not (team_prio and team_prio.prio_destroy) then
					score=score-fight.cleave_score(cone,units,u,hx,hy)
				end
				if bonus_chicken(u) and not (fight.brawl or want_boss or run.guard_zone or run.minigame)
					and hp_frac(hero)>=0.55 and not (team_prio and team_prio.prio_destroy) then
					score=-13+d/2000
				end
				if spear_lock==u.npc and not u.decoy and not u.prio_destroy and not run.guard_zone
                and (not prio_npc or prio_npc==u.npc) and (u.hp>=dmg*2 or u.big or u.hero) then
                score=score-1.25
            end
            if flak==u and not (u.prio_destroy or bonus_chicken(u)) then score=score-7 end
				if u==proc then score=score-proc_score end
            if focus_npc == u.npc then score = score - 0.5 end
				if snap_lock and snap_lock == u.npc and not u.decoy then score = score - 1.6 end
				if not best or score < best_score then
					local los = (not origin) or d <= 185 or clear_line(origin, Vector(u.x, u.y, u.z or z))
					if ranged or los then
						if not los then score = score + 1.8 end
						if not best or score < best_score then best, best_score = u, score end
					end
				end
			end
		end
	end
	return best
end

-- directions a move just went nowhere in, avoided for two seconds
local function stuck_cost(hx, hy, x, y, now_t)
	local dirs = run.stuck_dirs
	if not dirs then return 0 end
	local a, t, c = math.atan(y - hy, x - hx), now_t or now(), 0
	for _, d in ipairs(dirs) do
		if t < d.until_t and math.abs(math.atan(math.sin(a - d.a), math.cos(a - d.a))) < math.rad(45) then c=c+(d.penalty or 4) end
	end
	return c
end

-- Don't reset a turn with repeated orders. Keep the failed direction
-- local and short-lived: a creep can move and a stun is not a wall.
function scope.recheck_escape(hero,pos,t)
	local mv=run.mv
	if not (mv and mv.escape and t>=mv.t+0.27 and t<mv.t+0.85)
		or NPC.IsStunned(hero) or fight.busy(hero) then return end
	local dx,dy=pos.x-mv.x,pos.y-mv.y
	if dx*dx+dy*dy>=23^2 then return end
	local dirs={}
	for _,d in ipairs(run.stuck_dirs or {}) do
		if t<d.until_t and #dirs<6 then dirs[#dirs+1]=d end
	end
	dirs[#dirs+1]={a=mv.a,until_t=t+1.05,penalty=18}
	run.stuck_dirs=dirs
	run.flee_lock,run.mv,run.last_move,run.spot=nil,nil,nil,nil
	return true
end

function scope.combat_move_active(hero,last,dest,t)
	if not (last and last.pos and last.attack==false and scope.same_walk(last) and t<(last.until_t or 0)
		and (last.pos-dest):Length2D()<60) then return false end
	return NPC.IsRunning(hero) or (last.sent_t and t>=last.sent_t and t-last.sent_t<0.24)
end

-- Best spot to step to, scored on enemy reach, open lanes and distance to `goal`. Also returns
-- the costs of staying and going.
function best_spot(hx, hy, z, units, margin, goal, pull)
	local t = now()
	local pushing = goal ~= nil and (pull or 0) >= 0.8
	local unknown_pen = pushing and 0.08 or 0.6
	local has_goal = goal ~= nil
	local gx, gy = has_goal and goal.x or 0, has_goal and goal.y or 0
	local gscale = has_goal and ((pull or 0) / 150) or 0
	-- Pre-filter to units within 1650u of hero once: units farther away cannot change spot_cost/lane_cost deltas
	local near_u = units
	if #units > 16 then
		near_u = {}
		local lim2 = 1650 * 1650
		for i = 1, #units do
			local u = units[i]
			local ux, uy = u.x - hx, u.y - hy
			if ux * ux + uy * uy <= lim2 then near_u[#near_u + 1] = u end
		end
	end
	local n_ring = #RING
	local rcos, rsin = RING.cos, RING.sin
	local lanes, lane_sum = {}, 0
	for i = 1, n_ring do
		lanes[i] = lane_cost(hx, hy, z, RING[i], near_u, pushing, rcos[i], rsin[i], t)
		lane_sum = lane_sum + lanes[i]
	end
	local LANE = 0.25
	local here_gc = has_goal and (gscale * fight.dist(hx, hy, gx, gy)) or 0
	local here = spot_cost(hx, hy, near_u, margin, nil, 0, 0, t) + LANE * lane_sum / n_ring + here_gc + closed_cost(hx, hy, z, pushing, t)
	local best_x, best_y, best_c = hx, hy, here
	-- best place to go even when staying looks as good: evading can't stand still
	-- Keep heading continuity on move_x/move_y so wall-sliding commits ONE way instead of bouncing 180 deg!
	local move_x, move_y, move_c
	local mv_prev = run.mv
	local mv_a = (mv_prev and (t - (mv_prev.t or 0)) < 1.6) and mv_prev.a or nil
	-- three rings along each ray: if the inner ring hits a wall/tree, skip the outer rings on the same ray!
	local radii = {170, 340, 520}
	for i = 1, n_ring do
		local ca, sa = rcos[i], rsin[i]
		local lcost = LANE * lanes[i]
		local ray_a = RING[i]
		local mom_pen = 0
		if mv_a then
			local da = math.abs(math.atan(math.sin(ray_a - mv_a), math.cos(ray_a - mv_a)))
			if da < 1.05 then mom_pen = -0.55 elseif da > 2.15 then mom_pen = 0.70 end
		end
		local px, py = hx, hy
		for ri = 1, 3 do
			local r = radii[ri]
			local x, y = hx + ca * r, hy + sa * r
			if not walkable(x, y, z, px, py, t) then break end
			px, py = x, y
			local gc = has_goal and (gscale * fight.dist(x, y, gx, gy)) or 0
			local dir_bias = (not pushing) and (mom_pen * 0.45) or 0
			local c = spot_cost(x, y, near_u, margin, nil, 0, 0, t) + r / 600 + lcost + gc + stuck_cost(hx, hy, x, y, t)
				+ closed_cost(x, y, z, pushing, t) + (known_ground(x, y) and 0 or unknown_pen) + dir_bias
			if c < best_c then best_x, best_y, best_c = x, y, c end
			local mc = c - dir_bias + mom_pen - (ri >= 2 and 0.22 or 0)
			if not move_c or mc < move_c then move_x, move_y, move_c = x, y, mc end
		end
	end
	-- the spot we're already heading to keeps a small edge, so the hero doesn't zigzag
	-- (skip hysteresis when strongly pushing a goal if the cached spot pulls backwards!)
	local spot = run.spot
	if spot and t < spot.until_t and fight.dist(hx, hy, spot.x, spot.y) > 60 and walkable(spot.x, spot.y, z, hx, hy, t) then
		local pulls_back = has_goal and (pull or 0) >= 2.2
			and fight.dist(spot.x, spot.y, gx, gy) > fight.dist(hx, hy, gx, gy) + 40
		if not pulls_back then
			local a = math.atan(spot.y - hy, spot.x - hx)
			local gc = has_goal and (gscale * fight.dist(spot.x, spot.y, gx, gy)) or 0
			local c = spot_cost(spot.x, spot.y, near_u, margin, nil, 0, 0, t) + LANE * lane_cost(hx, hy, z, a, near_u, pushing, nil, nil, t) + gc
				+ stuck_cost(hx, hy, spot.x, spot.y, t) + closed_cost(spot.x, spot.y, z, pushing, t)
			if c <= best_c + 0.25 then best_x, best_y, best_c = spot.x, spot.y, c end
		end
	end
	return best_x, best_y, here, best_c, move_x, move_y
end

-- Survey live combat targets first. A world scan could exhaust the
-- previous 70-entity budget on trees before reaching either boss.
local function boss_dump(hero,units)
	local t=now()
	local key=tostring(run.encounter or "boss")
	if run.bdump_enc==key and t<(run.bdump_next or 0) then return end
	run.bdump_enc,run.bdump_next=key,t+5
	local pos=Entity.GetAbsOrigin(hero)
	for _,u in ipairs(units) do
		if u.visible~=false and (u.big or u.prio_destroy or u.decoy) then
			local mods={}
			local ok,list=pcall(NPC.GetModifiers,u.npc)
			if ok and list then
				for _,m in ipairs(list) do
					local named,name=pcall(Modifier.GetName,m)
					if named and name and name~="" then
						local timed,duration=pcall(Modifier.GetDuration,m)
						mods[#mods+1]=name..(timed and type(duration)=="number" and string.format("(%.1f)",duration) or "")
					end
				end
			end
			local st=u.boss_state or {}
			Log.Write(string.format("[bdump] %s unit=%s idx=%s d=%.0f enrage=%s cast=%s mods=%s",
				key,tostring(u.name),tostring(Entity.GetIndex(u.npc)),fight.dist(pos.x,pos.y,u.x,u.y),
				tostring(st.enraged==true),tostring(st.cast_name or "-"),table.concat(mods,",")))
		end
	end
end

-- Cosine of angle between boss facing vector and vector from boss to (px, py) (>0.57 = frontal cone, <-0.34 = flank/back).
function spot.boss_front_dot(boss_npc, px, py)
	if not boss_npc or not Entity.IsEntity(boss_npc) then return 0 end
	local ok_r, rot = pcall(Entity.GetRotation, boss_npc)
	if not (ok_r and rot and rot.GetForward) then return 0 end
	local ok_f, fwd = pcall(rot.GetForward, rot)
	if not (ok_f and fwd) then return 0 end
	local fl = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
	if fl < 0.001 then return 0 end
	local bp = Entity.GetAbsOrigin(boss_npc)
	local vx, vy = px - bp.x, py - bp.y
	local vl = math.sqrt(vx * vx + vy * vy)
	if vl < 1 then return 0 end
	return (vx * fwd.x + vy * fwd.y) / (vl * fl)
end

-- Boss positioning & orbiting spot (archetype-aware across ALL Dark Carnival bosses):
--   * Caster bosses (Lich, Pugna, Morphling, Cogliacci, Aghanim): NO kiting! Hold clean DPS pocket (avoiding only Frost Shield / pixel-overlap / hazards).
--   * Hybrid bosses (Sandstinger, Gaoler): hold ranged_min outside close slams; melee stays on flank.
--   * Melee bruisers (Axe, Sven, Tidehunter, Lifestealer, Bashy/Smashy, Primal Beast, etc.): orbit/kite outside aoe_r & enrages, flank frontal cones.
function spot.boss_orbit_spot(hero, boss_u, hx, hy, z, units, margin, range, ranged, t)
	if not boss_u then return nil, nil end
	local bx, by = boss_u.x, boss_u.y
	local bprof = boss_u.boss_prof
	local bst = boss_u.boss_state
	local is_caster_boss = boss_u.caster_boss == true
	local is_hybrid_boss = boss_u.boss_style == "hybrid"
	local bvx, bvy = 0, 0
	if not is_caster_boss and fight.motion then
		local _, _, vx, vy = fight.motion(boss_u.npc, nil, t)
		bvx, bvy = vx or 0, vy or 0
	end
	-- Predict melee boss position 0.45s ahead so we never orbit straight into a charging Tidehunter/Sven/Lifestealer!
	local pbx, pby = bx + bvx * 0.45, by + bvy * 0.45
	local hull_h = NPC.GetHullRadius(hero) or 24
	local hp_h = hp_frac(hero)
	local aura_r = (bst and bst.aura_r) or 0
	local enraged = (bst and bst.enraged) == true
	local want_r
	if ranged and bprof and bprof.smash_reach then
		-- Stay outside a full-range smash when possible, but retain attack range.
		want_r = math.min(range - 20, bprof.smash_reach + hull_h + 30)
	elseif is_caster_boss then
		-- Magic/NO_ATTACK boss: stay comfortably IN range and pump maximum DPS (never kite out of range!).
		if ranged then
			local pref = (bprof and bprof.pref_r) or 500
			want_r = math.max(320, math.min(range - 25, pref))
			if aura_r > 0 then
				want_r = math.max(want_r, math.min(range - 10, aura_r + (boss_u.hull or 48) + 35))
			end
		else
			want_r = math.max((boss_u.hull or 48) + hull_h + 25, math.min(range + (boss_u.hull or 48) - 25, 160))
			if aura_r > 0 and hp_h < 0.42 then
				want_r = aura_r + (boss_u.hull or 48) + 45
			end
		end
	elseif is_hybrid_boss then
		if ranged then
			local hmin = (bprof and bprof.ranged_min) or 470
			want_r = math.max(380, math.min(range - 20, math.max(hmin, range * 0.86)))
		else
			want_r = math.max((boss_u.hull or 48) + hull_h + 28, math.min(range + (boss_u.hull or 48) - 20, 170))
		end
	elseif ranged then
		local boss_hot = enraged or boss_u.on_me or boss_u.closing or (bst and ((bst.cast_r or 0) > 0 or (bst.aura_r or 0) > 0))
		local base_r = math.max(330, math.min(range - 20, range * 0.90))
		if not boss_hot and hp_h >= 0.45 then
			-- Boss is focused on teammates (not chasing/hitting us): hold comfortably inside attack range!
			want_r = math.max(310, math.min(range - 25, range * 0.85))
		else
			local prof_min = (bprof and bprof.ranged_min) or 0
			if enraged and bst and (bst.extra_r or 0) > prof_min then
				prof_min = bst.extra_r
			end
			local aoe_safe = (not boss_u.ranged and (boss_u.aoe_r or 0) > 0)
				and ((boss_u.aoe_r or 0) + (boss_u.hull or 48) + 55) or 0
			if enraged and bprof and bprof.flank_heavy then
				-- Sven God's Strength / Lifestealer Rage: fast cast-speed form -> step back safely outside 510u Cleave/Swipe!
				want_r = math.max(base_r, prof_min, (bst and bst.extra_r) or 650)
			elseif hp_h < 0.45 or enraged then
				base_r = math.max(base_r, range + (enraged and 55 or 30))
				want_r = math.max(base_r, prof_min, math.min(aoe_safe, range + 80))
			else
				-- Healthy ranged hero: orb-walk at max attack range instead of drifting permanently out of range!
				want_r = math.min(range - 12, math.max(base_r, math.min(prof_min, range - 12), math.min(aoe_safe, range - 12)))
			end
		end
	else
		-- Melee hero vs melee boss: stay strictly inside attack range for continuous DPS unless in lethal danger or Enrage!
		want_r = math.max((boss_u.hull or 48) + hull_h + 28, math.min(range + (boss_u.hull or 48) - 20, 175))
		if bprof and bprof.cull_hp and hp_h < bprof.cull_hp then
			want_r = math.max(want_r, bprof.cull_r or 450)
		elseif aura_r > 0 and hp_h < 0.48 then
			want_r = math.max(want_r, aura_r + (boss_u.hull or 48) + 45)
		elseif enraged and bprof and bprof.flank_heavy then
			want_r = math.max(want_r, 560)
		end
	end
	local use_spot_ring = spot.active and spot.best and ui.spotlight and ui.spotlight:Get()
	local flank_heavy = (bprof and bprof.flank_heavy) == true
	local no_front = is_caster_boss or (bprof and bprof.no_front_pen) or (ranged and not flank_heavy and not boss_u.on_me)
	local front_mul = flank_heavy and (enraged and 2.1 or 1.45) or 1.0
	local m_eff = is_caster_boss and 0 or ((margin or 0) * 0.65)
	-- At a boss threshold prefer flanks leading into the arena.
	local start = run.stage_start_pos
	local gate = not use_spot_ring and start and fight.dist(hx, hy, start.x, start.y) < 1450
		and exit_spot(hero)
	local gate_d = gate and fight.dist(hx, hy, gate.x, gate.y) or 0
	local entering = gate_d > 2600 and hp_h >= 0.45 and not enraged
	local function eval(px, py)
		local sc = spot_cost(px, py, units, m_eff, nil, 0, 0, t)
		local dp_now = fight.dist(px, py, bx, by)
		local fd = 0
		if not no_front and (flank_heavy or not ranged or dp_now < 480) then
			fd = spot.boss_front_dot(boss_u.npc, px, py)
			if fd > 0.57 then
				sc = sc + (ranged and 1.8 or 3.4) * front_mul * ((fd - 0.57) / 0.43 + 0.35)
			elseif fd < -0.34 then
				sc = sc - (ranged and 0.45 or 0.95) * front_mul
			end
		end
		local dp_pred = fight.dist(px, py, pbx, pby)
		local dp = (ranged and not boss_u.ranged) and math.min(dp_now, dp_pred) or dp_now
		local dr = math.abs(dp - want_r)
		local pix_pen = dp < (want_r - 35) and ((is_caster_boss and 3.5 or 6.5) * (1 - dp / math.max(1, want_r - 35))) or 0
		return sc + dr / 240 + pix_pen, fd
	end
	local here_sc, here_fd = eval(hx, hy)
	local here_d = fight.dist(hx, hy, bx, by)
	local here_pred_d = fight.dist(hx, hy, pbx, pby)
	local closing = (ranged and not boss_u.ranged and here_d > 10)
		and (((hx - bx) * bvx + (hy - by) * bvy) / here_d > 75) or false
	local here_haz = (shared.dc_dodger_native_active == true) and 0 or spot.point_hazard(hx, hy, t)
	-- Hold position & pump maximum DPS on caster bosses, with Gatling Core, OR whenever a melee boss is busy
	-- fighting teammates (not targeting/closing on us, not enraged, not inside a flank_heavy cleave cone)!
	local has_gatling = NPC.HasModifier(hero, "modifier_item_dark_carnival_relic_gatling_core")
	local melee_busy_elsewhere = ranged and not is_caster_boss and not boss_u.on_me and not closing
		and not enraged and (not bst or ((bst.cast_r or 0) == 0 and (bst.aura_r or 0) == 0))
		and not (flank_heavy and here_fd > 0.57 and here_d < ((bprof.aoe_r or 460) + 90))
	local has_aw_mf = ranged and fight.aw_field and t < (fight.aw_field.until_t or 0)
		and fight.dist(hx, hy, fight.aw_field.x, fight.aw_field.y) <= math.max(95, (fight.aw_field.r or 325) - 10)
		and (no_front or here_fd <= 0.57) and hp_h >= 0.50
	if (is_caster_boss or melee_busy_elsewhere or ((has_gatling or has_aw_mf) and not enraged and not closing))
		and here_haz < 0.8
		and here_d >= (aura_r > 0 and (aura_r + 25) or (is_caster_boss and 150 or (melee_busy_elsewhere and 285 or math.max(300, want_r - 70))))
		and here_d <= range - 10 then
		return nil, nil
	end
	local cur_a = here_d > 10 and math.atan(hy - by, hx - bx) or ((run.orbit_dir or 1) * 1.57)
	local dir = run.orbit_dir or 1
	local offs = (closing or here_pred_d < want_r - 30)
		and {0, dir * 0.38, -dir * 0.38, dir * 0.72, -dir * 0.72, dir * 1.05, -dir * 1.05}
		or {dir * 0.55, dir * 0.95, -dir * 0.55, -dir * 0.95, dir * 0.30, -dir * 0.30, dir * 1.45, -dir * 1.45}
	local best_x, best_y, best_c, best_dir = nil, nil, math.huge, dir
	local step_cap = (closing or here_pred_d < want_r - 30) and 380 or 280
	local aim_r = (closing or here_pred_d < want_r - 30) and math.max(want_r + 80, here_d + 220) or want_r
	for i = 1, #offs do
		local off = offs[i]
		local a = cur_a + off
		local tx, ty = bx + math.cos(a) * aim_r, by + math.sin(a) * aim_r
		local dx, dy = tx - hx, ty - hy
		local step_d = math.sqrt(dx * dx + dy * dy)
		if step_d >= 70 then
			local cx, cy = tx, ty
			if step_d > step_cap then
				local k = step_cap / step_d
				cx, cy = hx + dx * k, hy + dy * k
			end
			if walkable(cx, cy, z, hx, hy, t) and (not use_spot_ring or spot.point_inside(cx, cy, 35)) then
				local sc = eval(cx, cy) + stuck_cost(hx, hy, cx, cy, t) + ((off * dir > 0) and -0.25 or 0.12)
				if gate and entering and here_haz < 0.8 and not closing and here_d >= want_r - 35 then
					local back = fight.dist(cx, cy, gate.x, gate.y) - gate_d
					sc = sc + math.max(-0.65, back / 160)
					if off * dir < 0 and t < (run.orbit_commit_until or 0) then sc = sc + 0.6 end
				end
				if sc < best_c then
					best_x, best_y, best_c = cx, cy, sc
					best_dir = off >= 0 and 1 or -1
				end
			end
		end
	end
	if best_x and (best_c < here_sc - 0.12 or (not no_front and here_fd > 0.57) or here_haz >= 0.8 or here_d < want_r - 35 or here_pred_d < want_r - 45) then
		if entering and (best_dir ~= dir or t >= (run.orbit_commit_until or 0)) then
			run.orbit_commit_until = t + 0.65
		end
		run.orbit_dir = best_dir
		return best_x, best_y
	end
	return nil, nil
end

-- Count blocked directions before casting. This coarse ring detects pressure,
-- not collisions. For each escape ray test the whole path with actual hulls.
local function pressure_ring(pos,units)
	local close,press={},0
	for _,u in ipairs(units) do
		local d2=(u.x-pos.x)^2+(u.y-pos.y)^2
		if d2<(350+(u.hull or 24))^2 and u.visible~=false and not u.decoy then
			close[#close+1]=u
			if not u.prio_destroy and not u.caster_boss and not (u.big and spot.is_stage_boss(u.npc,u.name))
				and d2<(185+(u.hull or 24))^2 and not (u.ally_engaged and not u.on_me and d2>130^2)
				and clear_line(pos,Vector(u.x,u.y,pos.z)) then
				press=press+1
			end
		end
	end
	return close,press
end

-- Terrain is irrelevant for the early breakout decision with fewer than
-- two blockers. Movement later in this tick still gets a complete scan.
local function ring_terrain(pos,close)
	local shut,walls=0,0
	for i=1,#RING do
		local x,y=pos.x+RING.cos[i]*150,pos.y+RING.sin[i]*150
		if not plates.grid_ok(x,y,pos.z) or plates.tree_blocked_pt(x,y,62) then
			walls,shut=walls+1,shut+1
		else
			for _,u in ipairs(close) do
				if (x-u.x)^2+(y-u.y)^2<(90+(u.hull or 24))^2 then shut=shut+1 break end
			end
		end
	end
	return shut,walls
end

local function breakout_lane(pos,dest,near,hull,can_phase)
	local dx,dy=dest.x-pos.x,dest.y-pos.y
	local len2=dx*dx+dy*dy
	if len2<36^2 then return end
	local nearest,needs_phase=360,false
	for _,u in ipairs(near) do
		local x,y=u.x-pos.x,u.y-pos.y
		local pad=hull+(u.hull or 24)+4
		local proj=(dx*x+dy*y)/len2
		local f=math.max(0,math.min(1,proj))
		-- Overlap at the start is allowed only while moving away.
		if proj>0 and (x-dx*f)^2+(y-dy*f)^2<pad*pad then
			if not can_phase then return end
			needs_phase=true
		end
		local gap=math.sqrt((x-dx)^2+(y-dy)^2)-pad
		if gap<10 then return end
		nearest=math.min(nearest,gap)
	end
	return nearest,needs_phase
end

local function breakout_safe(hero,pos,dest,hull,t)
	if not plates.clear_line_wide(pos,dest,math.max(12,hull-3))
		or not walkable(dest.x,dest.y,pos.z,pos.x,pos.y,t) then return false end
	if spot.active and spot.best and ui.spotlight and ui.spotlight:Get()
		and not spot.point_inside(dest.x,dest.y,42) then return false end
	if shared.dc_dodger_native_active and run._dodger then
		local dd=run._dodger
		if dd.breakout_clear then return dd.breakout_clear(hero,dest,run._dctx) end
	end
	return spot.point_hazard(dest.x,dest.y,t)<0.8
end

-- Avoid driving a whole train of enemies down a narrow lane. Compare
-- short forward arcs against the current waypoint, never the distant door.
function scope.exit_lane_step(hero,pos,units,goal,t,hp,slack)
	if not goal or #units<4 or hp>0.85 and #units<7 or slack<0.7
		or shared.dc_dodger_pending or spot.active or shared.dc_spotlight_active
		or t<(shared.dodge_until or 0) or scope.hero_restricted(hero) or NPC.IsStunned(hero)
		or NPC.IsChannellingAbility(hero) or fight.busy(hero) then return false end
	local dx,dy=goal.x-pos.x,goal.y-pos.y
	local d=math.sqrt(dx*dx+dy*dy)
	if d<225 then return false end
	local hull=NPC.GetHullRadius(hero) or 24
	local active=run.exit_side
	if active and active.room==run.encounter and t>=active.at and t-active.at<0.38
		and (active.dest-pos):Length2D()>75 and (t-active.at<0.18 or (active.pos-pos):Length2D()>=20)
		and (active.dest-goal):Length2D()<d+10 and breakout_safe(hero,pos,active.dest,hull,t) then return true end
	local near={}
	for _,u in ipairs(units) do
		if u.visible~=false and not (u.decoy or u.attack_only or u.prio_destroy)
			and (u.hp or 1)>0 and (pos.x-u.x)^2+(pos.y-u.y)^2<=550^2 then
			near[#near+1]=u
		end
	end
	if #near<4 then return false end
	local step=math.min(315,d)
	local dt=math.min(0.52,step/math.max(200,NPC.GetMoveSpeed(hero)))
	local function risk(dest)
		local score=0
		for _,u in ipairs(near) do
			local px=u.x+(u.vx or 0)*dt
			local py=u.y+(u.vy or 0)*dt
			local gap=math.min(fight.dist(px,py,dest.x,dest.y),fight.dist(u.x,u.y,dest.x,dest.y))
			if gap<270 then score=score+(270-gap)*(u.ranged and 0.28 or 1) end
			if gap<hull+(u.hull or 24)+15 then score=score+360 end
		end
		return score
	end
	local straight=Vector(pos.x+dx/d*step,pos.y+dy/d*step,pos.z)
	local risk0=risk(straight)
	local open=breakout_lane(pos,straight,near,hull,false)
	if risk0<190 and open and hp>=0.43 then return false end
	local sign=active and active.room==run.encounter and t>=active.at and t-active.at<0.7 and active.side or 1
	local best,side,score
	if hp<0.43 and open and risk0<260 and breakout_safe(hero,pos,straight,hull,t) then
		best,side,score=straight,sign,0
	end
	local heading=math.atan(dy,dx)
	local wide=slack>1.3 and 1.12 or 0.74
	for _,off in ipairs({0.36,0.70,wide}) do
		for _,dir in ipairs({sign,-sign}) do
			local a=heading+dir*off
			local dest=Vector(pos.x+step*math.cos(a),pos.y+step*math.sin(a),pos.z)
			local progress=d-(dest-goal):Length2D()
			if progress>=45 and breakout_lane(pos,dest,near,hull,false) then
				local better=risk0-risk(dest)-(step-progress)*0.45
				if better>100 and (not score or better>score) and breakout_safe(hero,pos,dest,hull,t) then
					best,side,score=dest,dir,better
				end
			end
		end
	end
	if not best then return false end
	local sent,actual,redirected=order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,best)
	if not sent then return false end
	run.exit_side=not redirected and {dest=actual or best,pos=pos,room=run.encounter,side=side,at=t} or nil
	run.last_move={pos=actual or best,attack=false,sent_t=t,until_t=t+0.38}
	run.swing,run.spot,run.mv,run.walk_direct,run.walk_detour=nil,nil,nil,nil,nil
	think_log("MOVE","exit_side",string.format("Обход толпы к выходу, рядом %d, запас %.1f с",#near,slack),0.7)
	return true
end

function scope.bex_exit_cover(hero,units,goal,t,slack,hp)
	if not run._is_bex or slack<0.88 or hp<0.33 or t<(run.next_order or 0)
		or shared.dc_dodger_pending or spot.active or shared.dc_spotlight_active or t<(shared.dodge_until or 0)
		or scope.hero_restricted(hero) or fight.busy(hero) or fight.bex_mass_active(hero)
		or (run.bex_cover_at and t>=run.bex_cover_at and t-run.bex_cover_at<0.92) then return false end
	local p=Entity.GetAbsOrigin(hero)
	if shared.danger_at and (shared.danger_at(p.x,p.y) or 0)>0.25 then return false end
	local ctx=fight.engagement(hero,units,nil,TAG)
	ctx.caster,ctx.no_dash,ctx.kiting,ctx.exit_rush=true,true,true,true
	ctx.max_cast_point,ctx.danger_fn=0.36,shared.danger_at
	local state,cp=fight.bex_cover(hero,ctx,goal)
	if state~="cast" then return false end
	run.bex_cover_at,run.next_order,run.last_move=t,t+(cp or 0.30)+0.085,nil
	scope.ext.pt_on_cast(hero,cp or 0)
	think_log("BRAIN","bex_cover","bex применил "..ctx.cast_name..(ctx.aim_log or ""),0.25)
	return true
end

function scope.breakout_step(hero,pos,near,t,goal,press)
	local ms=Enum.ModifierState
	local phased=(ms.MODIFIER_STATE_NO_UNIT_COLLISION and NPC.HasState(hero,ms.MODIFIER_STATE_NO_UNIT_COLLISION))
		or NPC.HasModifier(hero,"modifier_item_phase_boots_active") or NPC.HasModifier(hero,"modifier_item_spider_legs_active")
		or (fight.has_relic and fight.has_relic(hero,"spectral_prowlers"))
	local hull=NPC.GetHullRadius(hero) or 24
	-- Watch actual displacement across replans. A new heading is not progress.
	local jam=run.body_jam
	if jam and (jam.room~=run.encounter or t<jam.at or t>jam.expires or phased
		or (pos-jam.pos):Length2D()>=38 or (press and press<2)) then
		run.body_jam,jam=nil,nil
	end
	local pinned=jam and t-jam.at>=0.32 and t<jam.at+0.97
	if jam and t>=jam.at+0.97 then
		jam.avoid=jam.dir
		jam.at,jam.pos=t,pos
	end
	local old=run.breakout
	if old and (t>=old.until_t or (old.t and t<old.t) or old.room~=run.encounter) then
		run.breakout,old=nil,nil
	end
	-- A cluster expanding around the hero can switch modes every frame.
	-- Keep the existing escape if the way is still safe and we are moving.
	local peel=run.peel
	if not pinned and not old and peel and peel.room==run.encounter and t>=peel.at and t<peel.until_t
		and run.last_move and run.last_move.pos==peel.dest and (peel.dest-pos):Length2D()>78
		and (t-peel.at<0.24 or (NPC.IsRunning(hero) and (peel.pos-pos):Length2D()>24))
		and breakout_lane(pos,peel.dest,near,hull,phased) and breakout_safe(hero,pos,peel.dest,hull,t) then
		set_task("evade")
		shared.kiting_until=t+0.28
		return true
	end
	if old and old.wait and not phased and t<old.wait then return true end
	local function send(dest)
		set_task("breakout")
		local sent,actual=order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,dest)
		if not sent then return false end
		dest=actual or dest
		if not phased and press and press>=2 then
			jam=jam or {pos=pos,at=t,room=run.encounter}
			jam.dir,jam.expires=math.atan(dest.y-pos.y,dest.x-pos.x),t+1.25
			run.body_jam=jam
		end
		run.breakout={pos=pos,dest=dest,t=t,until_t=t+0.65,room=run.encounter}
		run.peel=nil
		run.flee_lock,run.mv,run.spot,run.swing=nil,nil,nil,nil
		if run.anim and t<run.anim.t+run.anim.point then run.anim,run.last_shot=nil,nil end
		run.last_move={pos=dest,attack=false,sent_t=t,until_t=t+0.65}
		shared.kiting_until=t+0.35
		return true
	end
	local avoid=(old and old.avoid) or (jam and jam.avoid)
	if old and old.dest then
		local stalled=t-old.t>0.26 and fight.dist(pos.x,pos.y,old.pos.x,old.pos.y)<26
		if not pinned and not stalled and breakout_lane(pos,old.dest,near,hull,phased)
			and breakout_safe(hero,pos,old.dest,hull,t) then
			set_task("breakout")
			if t-old.t<0.26 or NPC.IsRunning(hero) then return true end
			return send(old.dest)
		end
		if stalled then
			avoid=math.atan(old.dest.y-pos.y,old.dest.x-pos.x)
			old={avoid=avoid,until_t=t+0.40,room=run.encounter}
		end
	end
	run.breakout=avoid and old or nil
	local try_phase=not phased and ui.items:Get() and t>=(run.phase_retry_at or 0)
		and not (ms.MODIFIER_STATE_MUTED and NPC.HasState(hero,ms.MODIFIER_STATE_MUTED))
		and (NPC.GetItem(hero,"item_phase_boots",false) or NPC.GetItem(hero,"item_spider_legs",false))
	if pinned and not try_phase then return false,true end
	local candidates={}
	local goal_d=goal and (goal-pos):Length2D() or 0
	local heading=peel and peel.room==run.encounter and t>=peel.at and t<peel.until_t
		and math.atan(peel.dest.y-peel.pos.y,peel.dest.x-peel.pos.x)
	for j=0,23 do
		local a=j*math.pi/12
		local ux,uy=math.cos(a),math.sin(a)
		if not avoid or math.cos(a-avoid)<0.87 then
			for dist=275,155,-120 do
				local dest=Vector(pos.x+ux*dist,pos.y+uy*dist,pos.z)
				local gap,needs_phase=breakout_lane(pos,dest,near,hull,phased or try_phase)
				if gap and plates.grid_ok(dest.x,dest.y,pos.z) then
					local score=gap+dist*0.16
					if goal_d>160 then score=score+(goal_d-(goal-dest):Length2D())*0.68 end
					if heading then score=score+math.cos(a-heading)*86 end
					if not plates.grid_ok(dest.x+ux*100,dest.y+uy*100,pos.z) then score=score-100 end
					candidates[#candidates+1]={dest=dest,score=score,requires_item=needs_phase and not phased}
				end
			end
		end
	end
	table.sort(candidates,function(a,b) return a.score>b.score end)
	for _,c in ipairs(candidates) do
		if not pinned and not c.requires_item and breakout_safe(hero,pos,c.dest,hull,t) then return send(c.dest) end
	end
	-- Cast through the ability API. A submitted cast is not proof that
	-- unit collision is disabled. Observe the modifier on the next tick.
	if try_phase then
		for _,name in ipairs({"item_phase_boots","item_spider_legs"}) do
			local item=NPC.GetItem(hero,name,false)
			if item and Ability.IsCastable(item,NPC.GetMana(hero) or 0) and not fight.item_buff_active(hero,item) then
				local opens=false
				for _,c in ipairs(candidates) do
					if c.requires_item and breakout_safe(hero,pos,c.dest,hull,t) then opens=true break end
				end
				if not opens then return false,pinned end
				local ok,accepted=pcall(Ability.CastNoTarget,item,false,false,true,TAG)
				run.phase_retry_at=t+0.65
				if ok and accepted~=false then
					run.body_jam=nil
					run.breakout={wait=t+0.15,until_t=t+0.2,room=run.encounter}
					run.last_move,run.flee_lock=nil,nil
					set_task("breakout")
					return true
				end
			end
		end
	end
	return false,pinned
end

-- A short cast or a real swing during the gap between two escape attempts.
function scope.make_gap(hero,pos,near,t,range)
	if shared.dc_dodger_pending or t<(shared.dodge_until or 0) or NPC.IsStunned(hero)
		or fight.largo_active(hero) or spot.point_hazard(pos.x,pos.y,t)>=0.8
		or (shared.danger_at and shared.danger_at(pos.x,pos.y)>=0.8) then return false end
	if fight.busy(hero) then return true end
	local swinging,ready=attack_clock(hero,t,pos.x,pos.y,range,attack_interval(hero))
	if swinging then return true end
	local victim
	for _,u in ipairs(near) do
		if u.npc and u.visible~=false and not u.decoy and not u.prio_destroy and not u.attack_only
			and (u.hp or 0)>0 and Entity.IsAlive(u.npc) and (u.x-pos.x)^2+(u.y-pos.y)^2<=math.min(240,range-6)^2
			and clear_line(pos,Vector(u.x,u.y,pos.z)) and (not victim or u.hp<victim.hp) then victim=u end
	end
	if fight_step(hero,near,true,true,{trapped=true,no_dash=true,local_defense=true,max_cp=0.35}) then
		run.breakout=nil
		set_task("fight","breakout_cast")
		return true
	end
	if victim and ready and not NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_DISARMED)
		and start_swing(hero,victim.npc,t,attack_point(hero),near,false,true) then
		run.breakout=nil
		set_task("fight","breakout_hit")
		log("breakout hit",victim.name,"hp",victim.hp)
		return true
	end
	return false
end

-- Prefer a real attack over a preferred orbit radius. Only the combat loop
-- calls this after the native dodge pass. Keep hard threats and exits first.
-- Hold a short, actually passable escape lane through changes of focus. A
-- disappearing target or another HP loss should not reverse a successful run.
local function burst_pressure(t,hp)
	local p=run.pressure
	return hp<=0.82 and p and p.room==run.encounter and p.until_t and t>=p.start and t<p.until_t
end

-- A circle of ordinary melee attackers powers Counter Helix and Moment
-- of Courage. Do not equate that with permission to tank spells or bosses.
function spot.pack_contact(hero,units,pos,target,t,hp)
	if hp<0.44 or not target or target.prio_destroy then return false end
	local key=hero_key(hero):gsub("_dc$","")
	if (key~="axe" and key~="legion_commander") or not fight.can_strike(hero,target,0.12) then return false end
	if not clear_line(pos,Vector(target.x,target.y,pos.z)) then return false end
	local p=run.pressure
	if burst_pressure(t,hp) and (hp<0.58 or (p.hits or 0)<2 or scope.pressure_time(hero,p,t)<2.6) then return false end
	local hits=0
	for _,u in ipairs(units) do
		if u.prio_destroy or u.hero or u.caster_boss or (u.big and spot.is_stage_boss(u.npc,u.name)) then return false end
		if u.visible~=false and not u.decoy and (u.hp or 0)>0 and (u.x-pos.x)^2+(u.y-pos.y)^2<=360^2 then
			if fight.elite(u) or u.caster then return false end
			if not u.ranged then hits=hits+1 end
		end
	end
	if hits<1 then return false end
	local passive,protected
	if key=="axe" then
		passive=learned(hero,"axe_counter_helix_dc") or learned(hero,"axe_counter_helix")
		protected=NPC.HasModifier(hero,"modifier_axe_berserkers_call_armor")
			or NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_red_mist_war_drum_call")
			or NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_raging_rotor_frenzy")
			or NPC.HasModifier(hero,"modifier_axe_battle_hunger_dc")
	else
		passive=learned(hero,"legion_commander_moment_of_courage_dc") or learned(hero,"legion_commander_moment_of_courage")
		protected=NPC.HasModifier(hero,"modifier_legion_commander_press_the_attack")
			or NPC.HasModifier(hero,"modifier_legion_commander_press_the_attack_dc")
	end
	-- Limit commitment until there is sustain. Effects must be active,
	-- learning Press or Battle Hunger does not itself confer healing.
	if protected then return hits<=10 or (hits<=14 and hp>=0.70) end
	if passive then return hp>=0.54 and (hits<=6 or (hits<=9 and hp>=0.72)) end
	return hp>=0.72 and hits<=4
end

-- Dodge completion only reopens the order gate. The animation clock
-- still decides when the next hit can actually leave.
function spot.resume_window(hero,t)
	local at=shared.dodge_resume_at
	return at and t>=at and t-at<=2 and t-at<=attack_interval(hero)+0.20
		and (not shared.last_attack_t or shared.last_attack_t<at)
		and t>=(run.next_order or 0) and t>=(run.hazard_hold or 0) and t>=(shared.dodge_until or 0)
		and t>=(run.manual_until or 0) and t>=(run.external_until or 0)
		and not (shared.dc_dodger_pending or run.in_airlock or run.dialog or run.minigame
			or fight.lc_duel or spot.active or shared.dc_spotlight_active or fight.busy(hero))
		and run.on and ui.fight:Get()
end

-- Ordinary wave attacks share the same animation clock and order filter
-- as boss attacks. Resume only in place, never via an attack-move chase.
function spot.wave_recover(hero,units,pos,target,t,hp,range,press,standing)
	local resumed=shared.dodge_resume_at
	if not resumed then return false end
	if not standing and (hp<0.45 or burst_pressure(t,hp) or press>=3
		or (press>0 and (NPC.IsRanged(hero) or hp<0.58))) then return false end
	local swinging,ready=attack_clock(hero,t,pos.x,pos.y,range,attack_interval(hero))
	if swinging then return true end
	if not ready or fight.busy(hero) then return false end
	local hit
	for _,u in ipairs(units) do
		if u.prio_destroy or u.caster_boss or (u.big and spot.is_stage_boss(u.npc,u.name)) then return false end
		if (not hit or u==target) and fight.can_strike(hero,u,0.12)
			and clear_line(pos,Vector(u.x,u.y,pos.z)) then hit=u end
	end
	if not hit then return false end
	if start_swing(hero,hit.npc,t,attack_point(hero),nil,false,true) then
		if run.swing and run.swing.target==hit.npc then
			run.focus=hit.npc
			set_task("fight","resume")
			log("resume attack",hit.name,string.format("%.0fms",(t-resumed)*1000))
		end
		return true
	end
	return false
end

-- Test the route before the melee pack is already on top of us.
-- A fast-cut waypoint can be a few steps away from an entire next wave.
function scope.crowded_route(pos,units,goal,hp)
	if hp>0.42 or not goal then return false end
	local dx,dy=goal.x-pos.x,goal.y-pos.y
	local len=math.sqrt(dx*dx+dy*dy)
	if len<96 then return false end
	dx,dy=dx/len,dy/len
	local n=0
	for _,u in ipairs(units) do
		if u.visible~=false and not (u.decoy or u.prio_destroy or u.caster_boss) then
			local x=u.x-pos.x+(u.vx or 0)*0.32
			local y=u.y-pos.y+(u.vy or 0)*0.32
			local fwd=x*dx+y*dy
			if fwd>0 and fwd<math.min(660,len+165) and math.abs(x*dy-y*dx)<232 then
				n=n+(u.big and 2 or 1)
				if n>=(hp<0.24 and 2 or 3) then return true end
			end
		end
	end
	return false
end

-- Until the door opens, its waiting point may be occupied by a heavy
-- attacker. Keep a safe lateral move across the defend/return boundary.
function plates.evade_at_gate(hero,pos,units,hold,left,distance,speed,hp,t)
	if not hold or left<=0.40 or left>12 or distance>850 or hp>0.48 or #units==0
		or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_ROOTED)
		or (run.backstage_since and t>=run.backstage_since) then return false end
	local threats={}
	local hull=NPC.GetHullRadius(hero) or 24
	local dx,dy=hold.x-pos.x,hold.y-pos.y
	local len2=math.max(1,dx*dx+dy*dy)
	local pressing=false
	for _,u in ipairs(units) do
		if u.visible~=false and not (u.decoy or u.prio_destroy or u.attack_only or u.caster_boss)
			and (u.hp or 1)>0 and u.npc and Entity.IsAlive(u.npc) and not NPC.IsRanged(u.npc)
			and not NPC.IsStunned(u.npc) then
			local reach=math.min(480,math.max(145,NPC.GetAttackRange(u.npc) or 0)+hull+(u.hull or 24))
			local r=reach+(hp<0.24 and 145 or 97)
			local x,y=u.x-pos.x+(u.vx or 0)*0.38,u.y-pos.y+(u.vy or 0)*0.38
			local f=math.max(0,math.min(1,dx*x/len2+dy*y/len2,390/math.sqrt(len2)))
			if (x-dx*f)^2+(y-dy*f)^2<r*r or (u.x-pos.x)^2+(u.y-pos.y)^2<(reach+30)^2 then
				pressing=true
			end
			threats[u]=reach
		end
	end
	local prev=run.peel
	if not pressing and not (prev and prev.gate and prev.room==run.encounter and t>=prev.at and t<prev.until_t) then return false end
	return scope.peel(hero,pos,units,units,t,hp,hold,false,{threats=threats,left=left,speed=speed})
end

function scope.peel(hero,pos,units,near,t,hp,goal,retreat,gate,box_chaser)
	local old=run.peel
	if old and (t<old.at or t>old.until_t or old.room~=run.encounter or (old.box and not box_chaser)) then run.peel=nil;old=nil end
	local burst=burst_pressure(t,hp)
	if (hp>0.53 and not burst and not old and not box_chaser) or fight.brawl or run.minigame or run.guard_zone or spot.active or shared.dc_spotlight_active
		or shared.dc_dodger_pending or t<(shared.dodge_until or 0) or NPC.IsStunned(hero)
		or NPC.HasModifier(hero,"modifier_item_satanic_unholy") or NPC.HasModifier(hero,"modifier_item_satanic_active")
		or fight.busy(hero) then run.peel=nil;return false end
	local close,total,pursued=0,0,false
	local danger=run.heavy_melee
	if danger and not (danger.room==run.encounter and t>=danger.t and t-danger.t<2.9
		and NPC.IsRanged(hero) and Entity.GetHealth(hero)<=danger.amount*1.14) then danger=nil end
	local chaser=box_chaser
	if box_chaser then pursued=true end
	for _,u in ipairs(units) do
		if u.visible~=false and not (u.decoy or u.prio_destroy or u.caster_boss) then
			local d2=(pos.x-u.x)^2+(pos.y-u.y)^2
			if not box_chaser and danger and u.npc==danger.npc and d2<610^2 and not NPC.IsStunned(u.npc)
				and (u.hp or 0)>math.max(50,(NPC.GetMinDamage(hero) or 0)+(NPC.GetBonusDamage(hero) or 0)) then
				local reach=math.min(490,math.max(155,NPC.GetAttackRange(u.npc) or 0)+(u.hull or 24)+(NPC.GetHullRadius(hero) or 24)+218)
				if math.min(d2,(u.x-pos.x+(u.vx or 0)*0.46)^2+(u.y-pos.y+(u.vy or 0)*0.46)^2)<reach^2 then
					chaser,pursued=u,true
				end
			end
			if d2<490^2 then
				total=total+1
				if d2<290^2 then close=close+1 end
				if hp<=0.19 then
					local px,py=u.x-pos.x+(u.vx or 0)*0.46,u.y-pos.y+(u.vy or 0)*0.46
					if px*px+py*py<280^2 then pursued=true end
				end
			end
		end
	end
	local hurt=run.hit_at and t>=run.hit_at and t-run.hit_at<=1.35
	local crowd=scope.crowded_route(pos,units,goal,hp)
	-- A toggle can bounce the HP readout from 1 to 19% every tick with
	-- no new hurt event. Don't wait for the next hit to start moving.
	local critical=pursued or (hp<=0.22 and close>0 and (total>=2 or hp<=0.09))
	if not old and not (gate or critical or crowd or (burst and close>=3 and total>=5) or (hp<=0.22 and hurt and close>0 and (goal or total>=2))
		or (hp<=0.36 and close>=2 and total>=4) or (hp<=0.48 and hurt and total>=7 and close>=3)) then return false end
	local hull=NPC.GetHullRadius(hero) or 24
	local ms=Enum.ModifierState
	local phased=(ms.MODIFIER_STATE_NO_UNIT_COLLISION and NPC.HasState(hero,ms.MODIFIER_STATE_NO_UNIT_COLLISION))
		or NPC.HasModifier(hero,"modifier_item_phase_boots_active") or NPC.HasModifier(hero,"modifier_item_spider_legs_active")
		or (fight.has_relic and fight.has_relic(hero,"spectral_prowlers"))
	local function valid(p)
		return breakout_lane(pos,p,near,hull,phased) and breakout_safe(hero,pos,p,hull,t)
	end
	local stall=old and t-old.at>=0.26 and (pos-old.pos):Length2D()<24
	if old and not stall and (not gate or old.gate) and (old.dest-pos):Length2D()>78 and valid(old.dest)
		and (t-old.at<0.24 or NPC.IsRunning(hero)) then
		set_task("evade")
		shared.kiting_until=t+0.28
		return true
	end
	run.peel=nil
	if not (gate or crowd or pursued) and (close==0 or (hp>0.36 and total<5)) then return false end
	if run.peel_retry and t<run.peel_retry and t>=run.peel_retry-0.18 and not (critical and old) then return false end
	run.peel_retry=t+0.14
	local angle=goal and math.atan(goal.y-pos.y,goal.x-pos.x) or 0
	local gdist=goal and (goal-pos):Length2D() or 0
	local len=math.min(425,math.max(235,gdist>0 and gdist or 395))
	if gate then
		len=math.min(365,math.max(155,gate.speed*math.min(0.90,gate.left-0.18)))
	end
	local options={}
	local prev=old and math.atan(old.dest.y-old.pos.y,old.dest.x-old.pos.x)
	for j=0,15 do
		local a=angle+j*math.pi/8
		local dx,dy=math.cos(a)*len,math.sin(a)*len
		local p=Vector(pos.x+dx,pos.y+dy,pos.z)
		local gap=breakout_lane(pos,p,near,hull,phased)
		if gap then
			local progress=goal and gdist-(p-goal):Length2D() or 0
			local score=gap*0.68+progress*(gate and (gdist>450 and 1.25 or 0.40) or run.survive_boss and 1.85 or retreat and 1.38 or 0.62)
				-60*stuck_cost(pos.x,pos.y,p.x,p.y,t)
			if crowd then
				-- Aim along a flank. Do not select the same blocked path just
				-- because the next waypoint is closer to the exit.
				local forward=math.cos(a-angle)
				score=score-math.max(0,forward-0.64)*810-math.max(0,-forward)*380
			end
			if gate then
				local back=math.max(0,(p-goal):Length2D()-math.max(gdist,math.min(470,gate.speed*gate.left*0.7)))
				score=score-back*1.6
			end
			if prev then score=score+math.cos(a-prev)*(stall and -155 or gate and 168 or 95) end
			for _,u in ipairs(units) do
				if u.visible~=false and not u.decoy then
					local x=u.x+(u.vx or 0)*0.4-pos.x
					local y=u.y+(u.vy or 0)*0.4-pos.y
					local d2=(x-dx)^2+(y-dy)^2
					local radius=u==chaser and 590 or u.big and 540 or 365
					local reach=gate and gate.threats[u]
					if reach then
						local along=math.max(0,math.min(1,(x*dx+y*dy)/(len*len)))
						if along>0 and (x-dx*along)^2+(y-dy*along)^2<(reach+32)^2 then score=score-890 end
						if d2<(reach+107)^2 then score=score-760 end
					end
					if crowd then
						local along=math.max(0,math.min(1,(x*dx+y*dy)/(len*len)))
						if along>0 and (x-dx*along)^2+(y-dy*along)^2<145^2 then score=score-355 end
					end
					if d2<radius*radius then score=score-(1-d2/(radius*radius))*(u==chaser and 1060 or u.big and 510 or 165) end
				end
			end
			options[#options+1]={dest=p,score=score}
		end
	end
	table.sort(options,function(a,b) return a.score>b.score end)
	for i=1,math.min(#options,8) do
		local p=options[i].dest
		if breakout_safe(hero,pos,p,hull,t) then
			set_task("evade")
			local sent,actual,redirected=order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,p)
			if not sent then return false end
			local dest=actual or p
			if not redirected then run.peel={dest=dest,pos=pos,at=t,until_t=t+0.71,room=run.encounter,gate=gate~=nil,box=box_chaser~=nil} end
			run.flee_lock,run.mv,run.spot,run.swing=nil,nil,nil,nil
			run.last_move={pos=dest,attack=false,sent_t=t,until_t=t+0.67}
			shared.kiting_until=t+0.32
			think_log("MOVE","peel",string.format("Выход из толпы: hp=%d%% рядом=%d в радиусе 490=%d",math.floor(100*hp),close,total),1.2)
			return true
		end
	end
	return false
end

local function boss_attack_safe(hero,u,pos,hp,ranged)
	if not u or not u.big or u.visible==false or u.decoy or u.prio_destroy or fight.brawl
		or not spot.is_stage_boss(u.npc,u.name) or run.survive_boss then return false end
	local st,prof=u.boss_state or {},u.boss_prof or {}
	local d=fight.dist(pos.x,pos.y,u.x,u.y)
	local hull=NPC.GetHullRadius(hero) or 24
	if not ranged and not u.caster_boss and u.on_me and hp<0.55 then return false end
	if (st.enraged and not u.rage_flank) or hp<0.30 or (prof.cull_hp and hp<prof.cull_hp and d<(prof.cull_r or 450)) then return false end
	if (st.aura_r or 0)>0 and d<st.aura_r+hull+35 then return false end
	if (st.cast_r or 0)>0 and d<st.cast_r+hull+45
		and (not st.cast_cone or spot.boss_front_dot(u.npc,pos.x,pos.y)>0.30) then return false end
	if d<(u.hull or 48)+hull+18 then return false end
	if ranged and not u.caster_boss and not u.ranged then
		local reach=(NPC.GetAttackRange(u.npc) or 150)+(u.hull or 48)+hull
		if (u.on_me and d<reach+45) or (u.closing and d<reach+135) then return false end
	end
	return true
end

local function hold_in_range(hero,t,frontline)
	if frontline then set_task("fight","frontline") else set_task("boss") end
	run.spot,run.mv,run.flee_lock=nil,nil,nil
	-- A previous move order outlives the dodge. Stop it once on reaching
	-- firing distance. Do not stop a swing or restart the attack loop.
	if NPC.IsRunning(hero) and not NPC.IsAttacking(hero) and t>=(run.boss_stop_at or 0) then
		run.boss_stop_at=t+0.20
		order(ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)
		run.last_move=nil
	end
	return true
end

-- Direct Life Drain can be interrupted with 2000 damage. Only commit
-- when the team can count on an immediate hit, never chase the caster.
function spot.can_interrupt_drain(hero,src,t)
	local name=NPC.GetUnitName(src)
	if name~="npc_dota_pugna_automaton" and name~="npc_dota_dark_carnival_pugna_automaton" then return false end
	if not run.on or not ui.fight:Get() or run.in_airlock or run.survive_boss or run.minigame
		or not (wants("DefeatBoss") or run.encounter=="combat_4_pugna_automaton")
		or t<(run.manual_until or 0) or t<(run.external_until or 0) or hp_frac(hero)<0.55
		or NPC.IsStunned(hero) or fight.busy(hero) or Entity.IsSameTeam(hero,src)
		or Entity.IsDormant(src) or (NPC.IsVisible and not NPC.IsVisible(src))
		or not spot.boss_live_state(src,name,t).life_drain then return false end
	local p,q=Entity.GetAbsOrigin(hero),Entity.GetAbsOrigin(src)
	return p and q and fight.can_strike(hero,{npc=src,name=name,x=q.x,y=q.y},0)
		and clear_line(p,q)
end
use("assets.dc_hazard").can_interrupt_drain=spot.can_interrupt_drain

-- A short melee approach is often faster than breaking a 650-unit link.
-- Only this source is exempt from avoidance. Once backing out, finish the break.
function spot.counter_siphon(hero,h,t)
	local src=h.src_ent
	if not hero or not run.on or not ui.enable:Get() or not ui.fight:Get() or run.in_airlock
		or run.minigame or run.survive_boss or run.dialog or run.interaction or fight.brawl
		or spot.active or shared.dc_spotlight_active or scope.backstage_open() or run.task=="to_exit"
		or shared.player_driving(hero,t)
		or t<(run.manual_until or 0) or t<(run.external_until or 0) or h.breaking
		or NPC.IsRanged(hero) or not spot.frontline[hero_key(hero):gsub("_dc$","")]
		or not src or not Entity.IsEntity(src) or Entity.IsSameTeam(hero,src) then return false end
	local previous=run.siphon_lock
	if previous and previous~=h and previous.src_ent~=src and use("assets.dc_hazard").is_active(previous) then return false end
	local p,q=Entity.GetAbsOrigin(hero),Entity.GetAbsOrigin(src)
	local dist=(q-p):Length2D()
	local st=Enum.ModifierState.MODIFIER_STATE_DISARMED
	if hp_frac(hero)<(h.counter_at and 0.42 or 0.59) or dist>(h.counter_at and 510 or 450)
		or NPC.IsStunned(hero) or (st and NPC.HasState(hero,st))
		or (NPC.IsVisible and not NPC.IsVisible(src))
		or not fight.volley_target({npc=src,name=NPC.GetUnitName(src)},true) or not clear_line(p,q) then
		h.breaking=true
		return false
	end
	local reach=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
		+(NPC.GetHullRadius(hero) or 24)+(NPC.GetHullRadius(src) or 24)
	if dist<=reach or not h.closest or dist<h.closest-25 then
		h.closest,h.progress_at=dist,t
	elseif t-h.progress_at>0.65 then
		h.breaking=true
		return false
	end
	h.counter_at,run.siphon_lock=t,h
	return true
end
use("assets.dc_hazard").counter_siphon=spot.counter_siphon

function spot.drain_target(hero,units,t)
	for _,u in ipairs(units) do
		if u.boss_state and u.boss_state.life_drain and fight.can_strike(hero,u,0.12)
			and spot.can_interrupt_drain(hero,u.npc,t) then return u end
	end
end

-- Warcry shields take hits. Prefer contact, then a short intercept with
-- enough hysteresis to keep the same target as adjacent shields rotate.
-- Prefer a ward already in reach over chasing a different one. Preserve
-- the ordinary defensive rotation when an emergency needs a spell.
function spot.ward_in_reach(hero,units,pos,range,t)
	local best,score
	local prev=run.last_move
	for _,u in ipairs(units) do
		if u.name=="npc_dota_pugna_nether_ward" and u.attack_only and u.visible~=false
			and not (u.decoy or u.no_basic_attack) and (u.hp or 0)>0 and u.npc and Entity.IsEntity(u.npc)
			and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) and (Entity.GetHealth(u.npc) or 0)>0
			and not Entity.IsSameTeam(hero,u.npc) and (not NPC.IsVisible or NPC.IsVisible(u.npc))
			and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
			and not (Enum.ModifierState.MODIFIER_STATE_ATTACK_IMMUNE and NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_ATTACK_IMMUNE)) then
			local q=Entity.GetAbsOrigin(u.npc)
			local d=q and fight.dist(pos.x,pos.y,q.x,q.y) or math.huge
			if d<=math.min(fight.ward_radius(),range+(u.hull or 24)-8) and (d<=165 or clear_line(pos,q)) then
				local keep=prev and prev.issued_attack and prev.attack_target==u.npc and t<(prev.until_t or 0)
				local cost=d+55*math.min(8,u.hp)-(keep and 160 or 0)
				if not best or cost<score then best,score=u,cost end
			end
		end
	end
	return best
end

function spot.sven_shield(units,pos,range,t,rooted)
	local best,score,contact
	local lock=run.sven_lock
	for _,u in ipairs(units) do
		if u.attack_only and u.prio_destroy and u.visible~=false and not u.decoy
			and u.name and u.name:find("warcry_orbit_shield",1,true) and (u.hp or 0)>0
			and u.npc and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) then
			local d=fight.dist(pos.x,pos.y,u.x,u.y)
			local inside=d<=range+(u.hull or 24)-8
			if (inside or (not rooted and d<=2100 and not spot.is_bad_target(u.npc,t)))
				and (d<=165 or clear_line(pos,Vector(u.x,u.y,u.z or pos.z))) then
				local locked=lock and lock.npc==u.npc and t>=lock.at and t-lock.at<1.1
				local future=fight.dist(pos.x,pos.y,u.x+(u.vx or 0)*0.45,u.y+(u.vy or 0)*0.45)
				local cost=math.min(8,u.hp)*(inside and 45 or 24)
					+(inside and d*0.25 or 0.4*d+0.6*future)-(locked and (inside and 85 or 260) or 0)
				if not best or (inside and not contact) or (inside==contact and cost<score) then
					best,score,contact=u,cost,inside
				end
			end
		end
	end
	run.sven_lock=best and {npc=best.npc,at=t} or nil
	return best,contact
end

function spot.shield_step(hero,pos,u,range,t)
	local reach=range+(u.hull or 24)-32
	local speed=math.max(1,NPC.GetMoveSpeed(hero))
	local d=fight.dist(pos.x,pos.y,u.x,u.y)
	if d<=reach+95 then return end
	local dt=math.min(0.65,(d-reach)/speed)
	local dx,dy=(u.vx or 0)*dt,(u.vy or 0)*dt
	local scale=math.min(1,270/math.max(1,math.sqrt(dx*dx+dy*dy)))
	for _,lead in ipairs({scale,0}) do
		local x,y=u.x+dx*lead-pos.x,u.y+dy*lead-pos.y
		local len=math.max(1,math.sqrt(x*x+y*y))
		local step=math.min(320,math.max(0,len-reach))
		local p=Vector(pos.x+x*step/len,pos.y+y*step/len,pos.z)
		if step>30 and breakout_safe(hero,pos,p,NPC.GetHullRadius(hero) or 24,t) then return p end
	end
end

-- A buff or the boss facing its tank is not a cast. Keep a reachable melee
-- target through small distance changes in duo fights, but never walk past a
-- boss already in reach. Real casts and damaging auras retain normal avoidance.
function spot.frontline_boss(units, hx, hy, range, t)
	local best, score, in_range
	for _, u in ipairs(units) do
		if u.big and not u.decoy and not u.prio_destroy and spot.is_boss_unit(u.name, u.npc) then
			local d = fight.dist(hx, hy, u.x, u.y)
			local st = u.boss_state
			if st and ((st.cast_r or 0) > 0 or (st.aura_r or 0) > 0)
				and d <= math.max(950, st.cast_r or 0, st.aura_r or 0) + (u.hull or 48) then
				return nil
			end
			if u.visible ~= false and u.los_me and d <= 950 and not spot.is_bad_target(u.npc, t)
				and (u.boss_style == "melee" or u.boss_style == "hybrid") then
				local contact = d <= range + (u.hull or 24)
				local sticky = run.front_boss == u.npc and t < (run.front_until or 0)
				local cost = d - (sticky and 180 or 0)
				if not best or (contact and not in_range) or (contact == in_range and cost < score) then
					best, score, in_range = u, cost, contact
				end
			end
		end
	end
	return best, in_range
end

-- После открытия ворот разрешены только удары с места. При потере запаса
-- времени на выход маршрут больше не прерывается до следующего этапа.
function plates.exit_farm(hero,route,roshan,rpos,t,left)
	if route.farm_done or not (ui.exit_farm:Get() and ui.fight:Get() and roshan and rpos) or fight.brawl
		or route.phase=="inside" or route.depth>=-40 or run.in_vestibule or run.in_airlock
		or run.minigame or run.objectives.GetBackstage==true or run.objectives.StandOnPressurePlate==false
		or shared.dc_dodger_pending or shared.dc_spotlight_active or spot.active or t<(shared.dodge_until or 0)
		or NPC.IsStunned(hero) or NPC.IsChannellingAbility(hero) or fight.largo_active(hero)
		or fight.ship_pending(hero,TAG) or hp_frac(hero)<0.75
		or NPC.GetMana(hero)<0.35*NPC.GetMaxMana(hero) then return false end
	local pos,gate=Entity.GetAbsOrigin(hero),route.goal
	local distance=(gate-pos):Length2D()
	local gap=math.min((pos-rpos):Length2D(),(gate-rpos):Length2D())
	local speed=NPC.GetMoveSpeed(hero)
	if speed<=0 or distance>700 or gap<1900 or (route.farm_hp and hp_frac(hero)<route.farm_hp-0.09)
		or not clear_line(pos,gate) or spot.point_hazard(pos.x,pos.y,t)>=0.5
		or spot.point_hazard(gate.x,gate.y,t)>=0.5
		or spot.point_hazard((gate.x+pos.x)/2,(gate.y+pos.y)/2,t)>=0.5 then return false end

	local range=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
	local point=attack_point(hero)
	local nearby,close,best,score=0,0
	for _,u in ipairs(fight.enemies(hero,pos,math.max(800,range))) do
		local d=fight.dist(pos.x,pos.y,u.x,u.y)
		if u.npc~=roshan and (u.big or u.hero or u.prio_destroy or fight.elite(u)) then return false end
		if d<550 then nearby=nearby+1 end
		if d<260 then close=close+1 end
		if close>=3 or nearby>=6 then return false end
		if u.npc and u.npc~=roshan and u.visible~=false and not u.decoy and not u.attack_only
			and u.hp>0 and d<=range-8 and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) and clear_line(pos,Vector(u.x,u.y,u.z or pos.z)) then
			local cost=bonus_chicken(u) and -1 or u.hp+0.15*d
			if not score or cost<score then best,score=u.npc,cost end
		end
	end
	if not best then return false end
	-- Нулевой таймер завершённого раунда не является таймером следующей фазы.
	-- Budget the doorway crossing and one full attack. Account for accelerated Roshan.
	local approach=math.max(450,NPC.GetMoveSpeed(roshan) or 0)
	if route.gap_at and t>route.gap_at and t-route.gap_at<0.7 then
		approach=math.max(approach,(route.gap-gap)/(t-route.gap_at))
	end
	route.gap_at,route.gap=t,gap
	local need=(distance+260)/speed+point+face_time(hero,best)+0.85
	if (left and left>0 and left<=need+1) or gap<900+need*approach then return false end
	local swinging,ready=attack_clock(hero,t,pos.x,pos.y,range,attack_interval(hero))
	if not swinging and ready then
		if not start_swing(hero,best,t,point,nil,false,true) then return false end
		-- Доджер уже заменил атаку движением. Не перезаписываем его в этом тике.
		if not run.swing then route.farm_done=true; return true end
	elseif not swinging and NPC.IsRunning(hero) then
		return false
	end
	if not route.farm_at then
		route.farm_at,route.farm_hp=t,hp_frac(hero)
		log("exit farm",string.format("gate=%.0f roshan=%.0f need=%.1f",distance,gap,need))
	end
	route.progress=t
	run.exit_push,run.mv,run.spot,shared.goal=nil,nil,nil,nil
	set_task("fight","exit farm")
	return true
end

-- Intercept the front of the wave, not a distant team focus. Budget a hit
-- and a return to the waiting spot, including turns and a coarse HUD timer.
local function door_intercept(hero,pos,anchor,units,left,point,t)
	local speed=math.max(1,NPC.GetMoveSpeed(hero))
	local reach=NPC.GetAttackRange(hero)+(NPC.GetAttackRangeBonus(hero) or 0)
	local best,step,cost
	for _,u in ipairs(units) do
		local dx,dy=u.x-pos.x,u.y-pos.y
		local d=math.sqrt(dx*dx+dy*dy)
		local walk=d-math.max(60,reach+(u.hull or 24)-16)
		if walk>0 and walk<=300 and u.los_me and u.npc and u.visible~=false and not u.decoy
			and (u.hp or 0)>0 and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) then
			local p=Vector(pos.x+dx*walk/d,pos.y+dy*walk/d,pos.z)
			local back=(p-anchor):Length2D()
			local score=walk+0.25*back
			if back<=320 and (not cost or score<cost) and left>1.3+point+(walk+1.25*back)/speed
				and clear_line(p,anchor) and spot.point_hazard(p.x,p.y,t)<0.8
				and spot.point_hazard((pos.x+p.x)/2,(pos.y+p.y)/2,t)<0.8
				and breakout_safe(hero,pos,p,NPC.GetHullRadius(hero) or 24,t) then
				best,step,cost=u,p,score
			end
		end
	end
	return best,step
end

-- `goal`/`pull`: somewhere to work toward while fighting (next waypoint along a corridor or exit).
-- `anchor`: a softer pull (the exit during a survive stage) that keeps the hunt & kiting leaning toward the door.
-- `goal_final`: final destination used for A* `walk_to` fallback when local rings can't pass a tight turn.
-- `exit_rush`: true once backstage gate is OPEN — bias strongly toward entering instead of kiting away forever.
-- Rhapsody replaces attacks. Stay in song range and leave room for the
-- next dodge. Never wait for an attack animation that cannot start.
-- A box clown is a melee unit (150 reach, 800 base damage in the event
-- KV), not a revival coffin. Only those that can connect shortly count.
-- Rows away from the party carry no priority once the gap has opened.
function spot.box_chaser(hero,units,pos,range)
	local pick,score,count,urgent,boss=nil,nil,0,false,nil
	local hull=NPC.GetHullRadius(hero) or 24
	local reach=math.max(1,range-hull-8)
	for _,u in ipairs(units) do
		if u.prio_destroy and u.visible~=false and not u.decoy then return end
		if spot.finale(u) then boss=u end
		if u.name=="npc_dota_cogliacci_box_clown" and not u.ally_engaged and u.los_me~=false
			and u.npc and u.visible~=false and not u.decoy then
			local dx,dy=u.x-pos.x,u.y-pos.y
			local d2=dx*dx+dy*dy
			if d2<=math.min(520,reach)^2 and fight.volley_target(u,true) and not NPC.IsStunned(u.npc) then
				local r=math.max(150,NPC.GetAttackRange(u.npc) or 0)+hull+(u.hull or 24)
				local px,py=dx+(u.vx or 0)*0.46,dy+(u.vy or 0)*0.46
				local next_d2=px*px+py*py
				if next_d2<=(r+56)^2 and (u.on_me or u.closing or d2<=r*r or next_d2<d2*0.80)
					and (d2<=185^2 or clear_line(pos,Vector(u.x,u.y,pos.z))) then
					count=count+1
					local attack=NPC.IsAttacking(u.npc) and d2<=(r+36)^2
					local dmg=math.max(1,(NPC.GetMinDamage(u.npc) or 0)+(NPC.GetBonusDamage(u.npc) or 0))
					local armor=NPC.GetArmorDamageMultiplier and NPC.GetArmorDamageMultiplier(hero) or 1
					local danger=dmg*armor>=Entity.GetHealth(hero)*0.22
					if attack or danger then urgent=true end
					local rank=(attack and 4 or 0)+(danger and 2 or 0)-math.min(8,u.hits_to_kill or 8)*0.45
						-math.sqrt(next_d2)/420+(run.focus==u.npc and 0.6 or 0)
					if not score or rank>score then pick,score=u,rank end
				end
			end
		end
	end
	if not pick or (count<2 and not urgent) then return end
	-- Do not abandon a safe last shot for a surviving add.
	local hit=math.max(1,(NPC.GetMinDamage(hero) or 0)+(NPC.GetBonusDamage(hero) or 0))
	if boss and (boss.hp or 0)>1 and boss.hp<=hit
		and (boss.x-pos.x)^2+(boss.y-pos.y)^2<=reach^2 and fight.boss_available(boss)
		and fight.volley_target(boss,true) and clear_line(pos,Vector(boss.x,boss.y,pos.z)) then
		local armor=NPC.GetArmorDamageMultiplier and NPC.GetArmorDamageMultiplier(boss.npc) or 1
		if Entity.GetHealth(boss.npc)<=hit*math.min(1,armor)
			and Entity.GetHealth(hero)>Entity.GetMaxHealth(hero)*0.60 then return end
	end
	return pick
end

function spot.clown_overrun(units,x,y,hp)
	if hp>0.60 or #units<2 then return false end
	local count=0
	for _,u in ipairs(units) do
		if u.name=="npc_dota_cogliacci_box_clown" and u.visible~=false and not u.decoy
			and (u.hp or 1)>0 and fight.dist(x,y,u.x+(u.vx or 0)*0.18,u.y+(u.vy or 0)*0.18)<355 then
			count=count+1
			if count>=3 or (hp<=0.38 and count>=2) then return true end
		end
	end
	return false
end

-- Follow the pack while Scurry is active. Each tree checks a 500-unit
-- radius. Sample the whole path, including where the next tree should land.
function spot.caltrops_step(hero,units,pos,t)
	if not NPC.HasModifier(hero,"modifier_hoodwink_scurry_active") or not fight.hw_relic(hero,"conifer_caltrops")
		or NPC.HasModifier(hero,"modifier_item_satanic_unholy") or spot.point_hazard(pos.x,pos.y,t)>=0.5 then
		run.hw_arc=nil
		return
	end
	local prev=run.hw_arc
	if prev and (prev.hero~=hero or t<prev.last or t-prev.last>0.8) then prev=nil end
	local speed=math.max(200,NPC.GetMoveSpeed(hero) or 350)
	local travelled=prev and math.min(speed*(t-prev.last)+30,fight.dist(prev.x,prev.y,pos.x,pos.y)) or 0
	local path=(prev and prev.path or 0)+travelled
	local upcoming=400-path%400
	local pack,nearest,d={},nil,math.huge
	for _,u in ipairs(units) do
		if u.npc and u.visible~=false and not (u.decoy or u.immune or u.attack_only or u.prio_destroy)
			and Entity.IsAlive(u.npc) and (u.hp or 0)>0 then
			local gap=fight.dist(pos.x,pos.y,u.x,u.y)
			if gap<1100 then pack[#pack+1]=u end
			if gap<d then d,nearest=gap,u end
		end
	end
	if not nearest or d>820 then run.hw_arc=nil return end
	local function score(x,y)
		local dest=Vector(x,y,pos.z)
		if not clear_line(pos,dest) then return end
		local length=fight.dist(pos.x,pos.y,x,y)
		local total=0
		for i=1,4 do
			local f=i==4 and math.min(1,upcoming/length) or i/3
			local px,py=pos.x+(x-pos.x)*f,pos.y+(y-pos.y)*f
			if not walkable(px,py,pos.z,pos.x,pos.y,t) or spot.point_hazard(px,py,t)>=0.5
				or spot.outside_penalty(px,py)>0 then return end
			local near,count=math.huge,0
			local delay=math.min(0.65,length*f/speed)
			for _,u in ipairs(pack) do
				local gap=fight.dist(px,py,u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay)
				if gap<math.min(145,d*0.85) or (gap<850 and u.name and u.name:find("flamethrower",1,true)
					and spot.boss_front_dot(u.npc,px,py)>0.75) then return end
				if gap<=490 then count=count+1 end
				near=math.min(near,gap)
			end
			if i==3 and near>math.max(490,d-100) then return end
			total=total+(math.min(count,4)*0.45-math.abs(near-390)/100+(count>0 and 2 or 0))*(i==4 and 1.5 or 1)
		end
		return total,dest
	end
	local stuck=prev and t-prev.at>=0.26 and path-prev.base<32
	local dir=prev and prev.dir or 1
	local dest
	if prev and not stuck and t-prev.at<0.72 and fight.dist(pos.x,pos.y,prev.tx,prev.ty)>70 then
		local _,safe=score(prev.tx,prev.ty)
		if safe then dest=safe end
	end
	if not dest then
		local angle=math.atan(pos.y-nearest.y,pos.x-nearest.x)
		local best
		for _,turn in ipairs({dir,-dir,dir*0.55,-dir*0.55,dir*1.35,-dir*1.35}) do
			local a=angle+turn*(d>510 and 0.4 or 0.7)
			local x,y=nearest.x+410*math.cos(a),nearest.y+410*math.sin(a)
			local sc,p=score(x,y)
			if sc and (not stuck or fight.dist(x,y,prev.tx,prev.ty)>115) then
				sc=sc+(turn*dir>0 and 2 or 0)
				if not best or sc>best then best,dest=sc,p end
			end
		end
		if not dest then
			-- A crowded edge may block the ideal arc. Search short tangent
			-- steps before falling back to normal combat and escape logic.
			for i=0,9 do
				local a=angle+i*math.pi/5
				local x,y=pos.x+210*math.cos(a),pos.y+210*math.sin(a)
				local sc,p=score(x,y)
				if sc and (not stuck or fight.dist(x,y,prev.tx,prev.ty)>115) and (not best or sc>best) then best,dest=sc,p end
			end
		end
		if not dest then run.hw_arc=nil return end
		local cross=(pos.x-nearest.x)*(dest.y-nearest.y)-(pos.y-nearest.y)*(dest.x-nearest.x)
		prev={hero=hero,at=t,base=path,tx=dest.x,ty=dest.y,dir=cross>=0 and 1 or -1}
		run.hw_arc=prev
	end
	prev.x,prev.y,prev.last,prev.path=pos.x,pos.y,t,path
	return dest
end

function spot.seer_step(hero,units,pos,target,t,range,ready,spa)
	local boots=NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_proximity_mine")
	local light=NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_wisp_spirits")
	if not (boots or light) or (ready and target) or spot.point_hazard(pos.x,pos.y,t)>=0.6 then return end
	local function safe(x,y)
		return spot.point_hazard(x,y,t)<0.6 and walkable(x,y,pos.z,pos.x,pos.y,t)
	end
	local function step(x,y)
		local dest=Vector(x,y,pos.z)
		if clear_line(pos,dest) and safe(x,y) and safe((x+pos.x)/2,(y+pos.y)/2) then
			for _,u in ipairs(units) do
				if u.name and u.name:find("flamethrower",1,true) and fight.dist(x,y,u.x,u.y)<850
					and spot.boss_front_dot(u.npc,x,y)>0.75 then return end
			end
			return dest
		end
	end
	local function valid(u)
		return u.npc and u.visible~=false and not (u.decoy or u.attack_only or u.prio_destroy or u.immune)
			and Entity.IsAlive(u.npc) and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
	end
	if target then
		-- One short arc after the attack point, ending within melee reach.
		local anim=run.anim
		if not boots or not anim or t<anim.t+anim.point+0.03 or not valid(target) then return end
		local arc=run.seer_arc
		if arc and arc.t==anim.t and arc.hero==hero and arc.target==target.npc then
			if fight.dist(pos.x,pos.y,arc.x,arc.y)>35 and fight.dist(arc.x,arc.y,target.x,target.y)<range+(target.hull or 24)-8 then
				return step(arc.x,arc.y)
			end
			return
		end
		local budget=math.min(145,(anim.t+spa-t-0.18)*(NPC.GetMoveSpeed(hero) or 300))
		local d=fight.dist(pos.x,pos.y,target.x,target.y)
		if budget<60 or d<70 or d>range+(target.hull or 24)-8 then return end
		local r=math.min(d,range+(target.hull or 24)-22)
		local a=math.atan(pos.y-target.y,pos.x-target.x)
		local angle=math.min(1.05,budget/d)
		for side=1,-1,-2 do
			local p=step(target.x+r*math.cos(a+angle*side),target.y+r*math.sin(a+angle*side))
			if p then
				run.seer_arc={t=anim.t,hero=hero,target=target.npc,x=p.x,y=p.y}
				return p
			end
		end
		return
	end
	local best,rank
	for _,u in ipairs(units) do
		local d=fight.dist(pos.x,pos.y,u.x,u.y)
		if d<=680 and valid(u) then
			if d<=range+(u.hull or 24)-8 then return end
			local elite=light and fight.elite(u)
			local cost=d-(elite and 220 or 0)
			if (boots or elite) and (not rank or cost<rank) then best,rank=u,cost end
		end
	end
	if not best then return end
	local x,y=best.x+(best.vx or 0)*0.18,best.y+(best.vy or 0)*0.18
	local d=fight.dist(pos.x,pos.y,x,y)
	local len=math.min(225,d-range-(best.hull or 24)+36)
	if len>40 then return step(pos.x+(x-pos.x)*len/d,pos.y+(y-pos.y)*len/d) end
end

function spot.largo_position(hero,units,pos,goal,anchor,t,hp,defending)
	local hx,hy,z=pos.x,pos.y,pos.z
	local team=fight.largo_support(hero,t)
	local link=not (goal or defending) and team.link or nil
	local lead=fight.nearest(hx,hy,units) or link
	if not lead or (#units==0 and (not link or link.d<=525)) then return false end
	local watch=run.largo_walk
	if not watch or watch.defending~=defending or watch.hero~=hero or t<watch.last or t-watch.last>0.85 or watch.stage~=run.encounter then
		watch={hero=hero,last=t,stage=run.encounter,bad={},defending=defending}
		run.largo_walk=watch
	end
	watch.last=t
	local function safe(x,y)
		return (not spot.active or spot.point_inside(x,y,35)) and spot.point_hazard(x,y,t)<0.8
	end
	local danger=not safe(hx,hy)
	if not danger and t<(watch.retry or 0) then return not defending end
	local dest=watch.dest
	if dest then
		local left=fight.dist(hx,hy,dest.x,dest.y)
		if left<56 or not safe(dest.x,dest.y) or not run.last_move or run.last_move.sent_t~=watch.sent then
			watch.dest=nil
		elseif left<watch.left-30 then
			watch.left,watch.progress=left,t
		elseif t-watch.progress>=0.44 then
			-- A blocked path is not a request for the same order every frame.
			watch.bad[#watch.bad+1]={a=math.atan(dest.y-hy,dest.x-hx),stop=t+1.45}
			watch.dest,run.last_move=nil,nil
		end
	end
	if not danger and watch.dest and t-watch.sent<0.44 and not team.urgent then return true end
	for i=#watch.bad,1,-1 do if t>=watch.bad[i].stop then table.remove(watch.bad,i) end end
	local function score(x,y)
		local risk=spot.point_hazard(x,y,t)
		if risk>=0.8 then return math.huge end
		local cost=risk*1400
		local closest=1500
		for _,u in ipairs(units) do
			local d=fight.dist(x,y,u.x+(u.vx or 0)*0.22,u.y+(u.vy or 0)*0.22)
			closest=math.min(closest,d)
			local gap=(u.ranged and 235 or math.max(300,math.min(480,(u.reach or 150)+135)))+(hp<0.5 and 90 or 0)
			if u.name=="npc_dota_lich_automaton" then gap=hp<0.5 and 570 or 485 end
			cost=cost+math.max(0,gap-d)*1.6
		end
		if hp>=0.5 then cost=cost+math.max(0,closest-510)*0.75 end
		local cover=math.huge
		for _,a in ipairs(team.allies) do
			local critical=a.hp<0.65 or a.falling
			local d=fight.dist(x,y,a.x,a.y)
			if a.hp>=0.6 then cover=math.min(cover,d) end
			local weight=defending and 0.25 or (critical and 3.2 or (a.hp<0.76 and 1.65 or 0.24))
			cost=cost+math.max(0,d-team.radius+110)*weight
			if not defending and critical and a.inside and d>team.radius then cost=cost+600 end
		end
		if link then
			local gap=fight.dist(x,y,link.x,link.y)
			local weight=(hp<0.5 or team.urgent) and 0.45 or 1.35
			cost=cost+weight*(math.max(0,gap-475)+math.max(0,gap-600)*0.55+math.max(0,gap-940))
		end
		if cover<math.huge then cost=cost+math.max(0,cover-325)*(hp<0.6 and 0.65 or 0.28) end
		if goal then cost=cost+fight.dist(x,y,goal.x,goal.y)*(hp<0.5 and 0.35 or 1.55) end
		if anchor then cost=cost+math.max(0,fight.dist(x,y,anchor.x,anchor.y)-320)*1.4 end
		return cost
	end
	local here=score(hx,hy)
	local best,at=here-(team.urgent and 25 or 54),nil
	local step=hp<0.5 and 270 or 215
	local angle=math.atan(lead.y-hy,lead.x-hx)
	-- Prefer a safe open corridor over the far side of the nearest creep.
	for i=0,11 do
		local a=angle+i*math.pi/6
		local dx,dy=math.cos(a),math.sin(a)
		local blocked=false
		for _,b in ipairs(watch.bad) do if math.cos(a-b.a)>0.70 then blocked=true; break end end
		if not blocked then
			local x,y=hx+step*dx,hy+step*dy
			local cost=score(x,y)
			for _,u in ipairs(units) do
				local rx,ry=u.x-hx,u.y-hy
				local along=dx*rx+dy*ry
				if along>0 and along<step and math.abs(rx*dy-ry*dx)<(u.hull or 24)+30 then
					cost=cost+540
					break
				end
			end
			if cost<best and (not spot.active or spot.point_inside(x,y,35))
				and walkable(x,y,z,hx,hy,t) and clear_line(pos,Vector(x,y,z))
				and (danger or safe((hx+x)*0.5,(hy+y)*0.5)) then
				best,at=cost,Vector(x,y,z)
			end
		end
	end
	if watch.dest and not danger then
		local old=score(watch.dest.x,watch.dest.y)
		if old<=best+65 or (at and (watch.dest-at):Length2D()<100) then return true end
	end
	if at then
		set_task(goal and "to_exit" or "kite")
		move_to(at,false)
		local sent=run.last_move
		if sent and sent.pos and sent.sent_t and math.abs(sent.sent_t-t)<0.04 then
			watch.dest,watch.sent,watch.progress=sent.pos,sent.sent_t,t
			watch.left=(sent.pos-pos):Length2D()
		else
			watch.dest,watch.retry=nil,t+0.15
			if defending then return false end
		end
	elseif defending then return false
	else
		set_task("fight")
	end
	return true
end

-- Shodo Tanto triggers on a basic attack. Check the actual owner and
-- enemy debuff rather than guessing which creep had the most HP at spawn.
-- Spires die in four hero attacks regardless of spell damage. Finish a
-- damaged spire first and stay on it through ordinary boss target changes.
function spot.spire_shot(hero,pos,units,t,point)
	local best,score
	for _,u in ipairs(units) do
		if u.name=="npc_dota_lich_ice_spire" and u.visible~=false and u.npc and Entity.IsEntity(u.npc)
			and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) and NPC.IsVisible(u.npc)
			and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
			and fight.safe_spire(hero,u.npc,t,point+face_time(hero,u.npc)+0.13) then
			local p=Entity.GetAbsOrigin(u.npc)
			local hp=Entity.GetHealth(u.npc)
			if p and hp>0 and clear_line(pos,p) then
				local hits=math.ceil(4*hp/math.max(1,Entity.GetMaxHealth(u.npc)))
				local sc=hits*1000+(run.focus==u.npc and -500 or 0)+(p-pos):Length2D()*0.1
				if not best or sc<score then best,score=u,sc end
			end
		end
	end
	return best
end

function spot.shodo_target(hero,pos,units,range)
	local mark="modifier_item_dark_carnival_relic_mark"
	local best,cost
	for _,u in ipairs(units) do
		local n=u.npc
		if n and u.visible~=false and not (u.decoy or u.attack_only) and (u.hp or 0)>0
			and Entity.IsEntity(n) and Entity.IsAlive(n) and not Entity.IsDormant(n)
			and NPC.HasModifier(n,mark.."_debuff")
			and not NPC.HasState(n,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
			and not (Enum.ModifierState.MODIFIER_STATE_ATTACK_IMMUNE and NPC.HasState(n,Enum.ModifierState.MODIFIER_STATE_ATTACK_IMMUNE)) then
			local d=fight.dist(pos.x,pos.y,u.x,u.y)
			local gap=d-range-(u.hull or 24)
			local score=gap>0 and gap+1000 or d*0.1
			if gap<=240 and (not cost or score<cost) and clear_line(pos,Vector(u.x,u.y,pos.z)) then
				best,cost=u,score
			end
		end
	end
	return best,cost and cost<1000
end

function spot.hit_shodo(hero,pos,units,target,range,ready,point,t,can_step)
	if not NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_mark") or (target and target.prio_destroy) or fight.brawl or run.minigame or run.survive_boss or run.guard_zone
		or shared.dc_dodger_pending or shared.dc_spotlight_active or spot.active or t<(shared.dodge_until or 0)
		or fight.ship_pending(hero,TAG) or NPC.IsStunned(hero) or spot.point_hazard(pos.x,pos.y,t)>=0.5 then return false end
	for _,u in ipairs(units) do if u.prio_destroy then return false end end
	local u,contact=spot.shodo_target(hero,pos,units,range)
	if not u then return false end
	if contact then
		if not ready or not start_swing(hero,u.npc,t,point,nil,false,true) then return false end
		run.focus=u.npc
		set_task("fight","shodo")
		return true
	end
	if not can_step or not ready or hp_frac(hero)<0.65 or (run.snap_physical and snap_volley(hero,t)) then return false end
	local d=fight.dist(pos.x,pos.y,u.x,u.y)
	local f=(d-range+12)/d
	local p=Vector(pos.x+(u.x-pos.x)*f,pos.y+(u.y-pos.y)*f,pos.z)
	if not GridNav.IsTraversable(p) or spot.point_hazard(p.x,p.y,t)>=0.25
		or spot.point_hazard((pos.x+p.x)/2,(pos.y+p.y)/2,t)>=0.25 then return false end
	run.focus=u.npc
	set_task("approach","shodo")
	move_to(p,false)
	return true
end

-- Follow the moving boss even while its model is temporarily untargetable.
-- A summon_box with respawn_box belongs to a player, not to the moving boss.
function spot.follow_cog(hero,boss,inv,units,pos,t)
	if not boss or not Entity.IsEntity(boss) or not Entity.IsAlive(boss)
		or not spot.finale({name=NPC.GetUnitName(boss)})
		or Entity.IsDormant(boss) or Entity.GetHealth(boss)<=1 or run.in_airlock or run.minigame
		or run.backstage_open or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending
		or t<(shared.dodge_until or 0) or hp_frac(hero)<0.42 or run.guard_zone
		or NPC.HasModifier(boss,"modifier_dark_carnival_boss_intro")
		or NPC.HasModifier(boss,"modifier_dark_carnival_boss_cinematic_actor")
		or NPC.HasModifier(boss,"modifier_dark_carnival_cogliacci_borrowed_time_fx")
		or scope.hero_restricted(hero) or fight.busy(hero) or fight.ship_pending(hero,TAG)
		or fight.largo_active(hero) or spot.point_hazard(pos.x,pos.y,t)>0.25 then
		run.cog_chase=nil
		return
	end
	local p=Entity.GetAbsOrigin(boss)
	if not p then run.cog_chase=nil; return end
	local d=(p-pos):Length2D()
	local range=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
	local contact=range+(NPC.GetHullRadius(hero) or 24)+(NPC.GetHullRadius(boss) or 24)
	local riding=NPC.HasModifier(boss,"modifier_dark_carnival_cogliacci_unicycle_move")
	if d>3300 or d<=contact-10 or ((inv or riding) and d<math.max(440,range)) then
		run.cog_chase=nil
		return
	end
	if NPC.IsRanged(hero) and spot.box_chaser(hero,units,pos,range+(NPC.GetHullRadius(hero) or 24)) then
		run.cog_chase=nil
		return
	end
	local nearby=0
	for _,u in ipairs(units) do
		if u.npc~=boss and u.visible~=false and (u.hp or 0)>0 and not u.decoy then
			if u.prio_destroy or (ui.save_coffins:Get() and u.name=="npc_dota_cogliacci_summon_box" and u.npc and
				(u.x-pos.x)^2+(u.y-pos.y)^2<=1200^2 and
				NPC.HasModifier(u.npc,"modifier_dark_carnival_cogliacci_respawn_box")) then
				run.cog_chase=nil
				return
			end
			if (u.x-pos.x)^2+(u.y-pos.y)^2<345^2 then nearby=nearby+1 end
		end
	end
	if nearby>=2 or (nearby>0 and hp_frac(hero)<0.64) then return end
	if run.swing and attack_clock(hero,t,pos.x,pos.y,range,attack_interval(hero)) then return true end
	local w=run.cog_chase
	if not w or w.npc~=boss or w.room~=run.encounter or t<w.at or t-w.at>0.62 then
		w={npc=boss,room=run.encounter,at=t,sx=p.x,sy=p.y,vx=0,vy=0,here=pos,progress=t,side=1}
		run.cog_chase=w
	end
	if t-w.at>=0.075 then
		local dt=t-w.at
		local vx,vy=(p.x-w.sx)/dt,(p.y-w.sy)/dt
		if vx*vx+vy*vy>2000^2 then vx,vy=0,0 end
		w.at,w.sx,w.sy,w.vx,w.vy=t,p.x,p.y,vx,vy
	end
	if (pos-w.here):Length2D()>=52 then w.progress,w.here,w.detour=t,pos,nil end
	if t-w.progress>=0.55 then
		w.side,w.progress,w.here,w.detour=-w.side,t,pos,t+0.38
	end
	local ux,uy=(p.x-pos.x)/d,(p.y-pos.y)/d
	local side=w.detour and t<w.detour and 210*w.side or 0
	local stop=math.max((inv or riding) and 370 or 90,range-65)
	local lead=math.min(0.28,math.max(0,d-stop)/1350)
	local forward=math.max(65,d-stop+(ux*w.vx+uy*w.vy)*lead)
	if side~=0 then forward=math.min(forward,210) end
	local dest=Vector(pos.x+ux*forward-uy*side+(-uy)*(ux*w.vy-uy*w.vx)*lead,
		pos.y+uy*forward+ux*side+ux*(ux*w.vy-uy*w.vx)*lead,pos.z)
	-- Recheck before reusing a chase. A moving wheel can cross the
	-- first step while the old destination and midpoint are still clear.
	local hazards=use("assets.dc_hazard")
	local ms=math.max(1,NPC.GetMoveSpeed(hero) or 300)
	local dx,dy=dest.x-pos.x,dest.y-pos.y
	local len=math.max(1,math.sqrt(dx*dx+dy*dy))
	local reach=math.min(len,math.max(320,ms*1.15))
	if #hazards.active_list()>0 then
		local fraction=reach/len
		local path=hazards.eval_segment(pos.x,pos.y,pos.x+dx*fraction,pos.y+dy*fraction,t,ms,
			nil,0,{hull=NPC.GetHullRadius(hero) or 24,safe_only=true})
		if path.imminent_mid or path.outside_safe or path.end_danger>0 then
			run.cog_chase=nil
			return
		end
	end
	if shared.danger_at or shared.proj_hazards then
		local steps=math.min(24,math.ceil(reach/48))
		for i=1,steps do
			local f=reach*i/(steps*len)
			if spot.point_hazard(pos.x+dx*f,pos.y+dy*f,t)>0.25 then run.cog_chase=nil; return end
		end
		if reach<len and (spot.point_hazard(dest.x,dest.y,t)>0.25
			or spot.point_hazard(pos.x+dx*0.5,pos.y+dy*0.5,t)>0.25) then run.cog_chase=nil; return end
	end
	if w.last and w.order==run.last_move and t>=w.sent and t-w.sent<0.24 and (w.last-dest):Length2D()<125 then return true end
	local previous=run.last_move
	set_task("approach","cogliacci")
	if clear_line(pos,dest) and plates.clear_line_wide(pos,dest,20) then
		move_to(dest,false)
	else
		walk_to(dest,false)
	end
	if not run.last_move or run.last_move==previous then
		if scope.approaching(hero,dest,t) then return true end
		run.cog_chase=nil
		return
	end
	w.last,w.sent,w.order=dest,t,run.last_move
	return true
end

-- Eggs are stationary spawners. At critical HP the team focus must
-- not restart an attack on an egg on every step away from its guards.
-- Filter only this decision, preserving the shared enemy snapshot.
function scope.guard_eggs(units,pos,hp)
	if hp>=0.39 then return units end
	local egg,threat=false,false
	local function is_egg(u)
		return u.name and u.name:find("broodmother_egg",1,true)
	end
	for _,u in ipairs(units) do
		if is_egg(u) then egg=true
		elseif u.visible~=false and not (u.decoy or u.prio_destroy)
			and (u.x-pos.x)^2+(u.y-pos.y)^2<(u.big and 770 or 585)^2 then threat=true end
		if egg and threat then break end
	end
	if not (egg and threat) then return units end
	local out={}
	for _,u in ipairs(units) do
		if not is_egg(u) then out[#out+1]=u
		elseif run.focus==u.npc then run.focus=nil end
	end
	return out
end

-- At 1 HP the first form can be marked targetable for another tick.
-- Keep real adds available, including ones beside the inactive boss.
function scope.phase_targets(units,t)
	if run.encounter~="combat_15_cogliacci" then return units end
	local rest
	for i,u in ipairs(units) do
		if spot.finale(u) and not u.decoy and u.visible~=false
		and (u.hp==1 or (u.npc and Entity.GetHealth(u.npc)==1)) then
			if not rest then
				rest={}
				for j=1,i-1 do rest[j]=units[j] end
			end
			if not run.final_transition or run.final_transition.npc~=u.npc then
				run.final_transition={at=t,room=run.encounter,npc=u.npc,pos=Vector(u.x,u.y,u.z or 0)}
			end
			if run.focus==u.npc then run.focus=nil end
		else
			if spot.finale(u) and not u.decoy and u.visible~=false and (u.hp or 0)>1 then run.final_transition=nil end
			if rest then rest[#rest+1]=u end
		end
	end
	return rest or units
end

function scope.siphon_combat(hero,units,pos,t,range,rooted)
	local h=run.siphon_lock
	if not h or h.breaking or t<h.counter_at or t-h.counter_at>0.15 or t>h.t_exp
		or not use("assets.dc_hazard").is_active(h) then run.siphon_lock=nil; return false end
	if shared.dc_dodger_pending or t<(shared.dodge_until or 0) or spot.active or shared.dc_spotlight_active
		or spot.point_hazard(pos.x,pos.y,t)>=0.8 or (shared.danger_at and shared.danger_at(pos.x,pos.y)>=0.8)
		or not spot.counter_siphon(hero,h,t) then return false end
	local victim
	for _,u in ipairs(run.guard_zone and run.guard_zone.targets or units) do
		if u.npc==h.src_ent and not u.no_basic_attack then victim=u; break end
	end
	if not victim then h.breaking=true; return false end
	if run.guard_zone then run.priority=victim; return false end
	run.focus,run.breakout,run.peel,run.flee_lock,run.body_jam=victim.npc,nil,nil,nil,nil
	local swinging,ready=attack_clock(hero,t,pos.x,pos.y,range,attack_interval(hero))
	if swinging or fight.busy(hero) then return true end
	sustain(hero)
	local hit=fight.can_strike(hero,victim,0)
	set_task("fight","siphon")
	if hit and ready and start_swing(hero,victim.npc,t,attack_point(hero),nil,false,true) then return true end
	if fight_step(hero,units,false,true,{no_dash=true,trapped=rooted,kiting=false}) or hit or rooted then return true end
	local dest=Vector(victim.x,victim.y,pos.z)
	if spot.point_hazard(dest.x,dest.y,t)>=0.6 or (shared.danger_at and shared.danger_at(dest.x,dest.y)>=0.6) then
		h.breaking=true
		return false
	end
	if not scope.approaching(hero,dest,t) and not scope.combat_move_active(hero,run.last_move,dest,t) then
		move_to(dest,false)
	end
	return true
end

-- Keep hits and movement inside the useful area, including after a dodge.
function scope.arena_guard(hero,units,pos,t,hp,range,rooted)
	local ring=run.guard_zone
	if not ring or not run.priority or t>=ring.until_t
		or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending
		or t<(shared.dodge_until or 0) or run.survive_boss or hp<=0.3
		or (hp<0.49 and burst_pressure(t,hp)) or spot.point_hazard(pos.x,pos.y,t)>=0.8
		or (shared.danger_at and shared.danger_at(pos.x,pos.y)>=0.8) then return false end
	local victim=run.priority
	local label=ring.mars and "mars_arena" or "legion_arena"
	local inside=ring.targets or {victim}
	local distance=fight.dist(pos.x,pos.y,ring.x,ring.y)
	local in_zone=distance<ring.r-25
	local function hittable(u)
		return fight.can_strike(hero,u,0)
			and (not spot.is_stage_boss(u.npc,u.name) or boss_attack_safe(hero,u,pos,hp,NPC.IsRanged(hero)))
			and clear_line(pos,Vector(u.x,u.y,pos.z))
	end
	local can_hit=in_zone and not ring.wait_x and hittable(victim)
	if in_zone and not can_hit then
		for _,u in ipairs(inside) do
			if hittable(u) then victim,can_hit=u,true; break end
		end
	end
	run.focus,ring.victim=victim.npc,victim.npc
	run.breakout,run.peel,run.flee_lock,run.body_jam=nil,nil,nil,nil
	shared.goal={x=ring.x,y=ring.y,until_t=t+0.2}
	local swinging,ready=attack_clock(hero,t,pos.x,pos.y,range,attack_interval(hero))
	if swinging or NPC.IsStunned(hero) or fight.busy(hero) then return true end
	sustain(hero)
	local courage=not ring.mars and fight.has_relic(hero,"stonehall_gauntlet")
	if can_hit and ready and hp>=(courage and 0.46 or 0.55) and not burst_pressure(t,hp) and spot.resume_window(hero,t)
		and fight.can_strike(hero,victim,0.12) and spot.point_hazard(pos.x,pos.y,t)<0.25
		and (not shared.danger_at or shared.danger_at(pos.x,pos.y)<=0.25)
		and start_swing(hero,victim.npc,t,attack_point(hero),nil,false,true) then
		set_task("fight",label)
		return true
	end
	if in_zone and #inside>0 and fight_step(hero,inside,false,true,{no_dash=true,trapped=rooted,kiting=false}) then return true end
	if can_hit then
		set_task("fight",label)
		if ready then start_swing(hero,victim.npc,t,attack_point(hero),inside) end
		return true
	end
	if rooted then return true end
	if ring.wait_x and in_zone and fight.dist(pos.x,pos.y,ring.wait_x,ring.wait_y)<=math.max(100,range-15) then
		if NPC.IsRunning(hero) and t>=(run.ring_stop or 0) then
			order(ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)
			run.ring_stop=t+0.3
		end
		set_task("hold",label)
		return true
	end
	local dx,dy=(ring.wait_x or victim.x)-ring.x,(ring.wait_y or victim.y)-ring.y
	local f=math.min(1,(ring.r-92)/math.max(1,math.sqrt(dx*dx+dy*dy)))
	for i=0,2 do
		local scale=f*(1-i*0.5)
		local dest=Vector(ring.x+dx*scale,ring.y+dy*scale,pos.z)
		if (dest-pos):Length2D()>32 and spot.point_hazard(dest.x,dest.y,t)<0.6
			and (not shared.danger_at or shared.danger_at(dest.x,dest.y)<0.6)
			and clear_line(pos,dest) then
			set_task("approach",label)
			if not scope.approaching(hero,dest,t) and not scope.combat_move_active(hero,run.last_move,dest,t) then
				move_to(dest,false)
			end
			return true
		end
	end
	return false
end

-- A low-health melee hero may have left pursuit range but still be too
-- hurt to re-engage. Take a short safe step towards support, not a chase.
function scope.recover_wave(hero,units,pos,nearest,t,hp)
	if run.in_airlock or run.minigame or run.survive_boss or run.guard_zone or spot.active or fight.brawl
		or shared.dc_spotlight_active or shared.dc_dodger_pending or t<(shared.dodge_until or 0)
		or NPC.IsStunned(hero) or NPC.IsChannellingAbility(hero) or fight.busy(hero) then return end
	local peers,_,center=plates.ally_info(hero)
	local function towards(p,standoff)
		local dx,dy=p.x-pos.x,p.y-pos.y
		local d=math.sqrt(dx*dx+dy*dy)
		if d<=standoff+85 then return end
		local step=math.min(320,d-standoff)
		for _,turn in ipairs({0,0.65,-0.65,1.05,-1.05}) do
			local co,si=math.cos(turn)*step/d,math.sin(turn)*step/d
			local dest=Vector(pos.x+dx*co-dy*si,pos.y+dy*co+dx*si,pos.z)
			if walkable(dest.x,dest.y,pos.z,pos.x,pos.y) and clear_line(pos,dest) and plates.clear_line_wide(pos,dest,22)
				and spot.point_hazard(dest.x,dest.y,t)<0.25
				and not scope.crowded_route(pos,units,dest,hp)
				and plates.loot_route(hero,pos,dest,"regroup",t) then return dest end
		end
	end
	local dest=center and towards(center,280)
	if dest then return dest end
	local best
	for _,mate in ipairs(peers) do
		if not mate.old_start and not Entity.IsDormant(mate.unit) then
			local d=(mate.pos-pos):Length2D()
			if d<390 then return end
			if not best or d<best then
				local candidate=towards(mate.pos,280)
				if candidate then dest,best=candidate,d end
			end
		end
	end
	if dest then return dest end
	if nearest and nearest.visible~=false and hp>=0.25 then
		return towards(nearest,math.max(720,(nearest.reach or 0)+280))
	end
end

function combat_step(hero, units, goal, pull, anchor, goal_final, exit_rush, door_left, retreat_hint)
	local t = now()
	local pos = Entity.GetAbsOrigin(hero)
	local hx, hy = pos.x, pos.y
	-- King of Puppets safe circle: when native v4 Dodger is actively tracking the Spotlight, let it handle the light boundary!
	-- Keep legacy spot.best ONLY as a fallback if dc_hazard hasn't seen the spotlight yet (e.g. mid-phase hot-reload).
	if not exit_rush and not (shared.dc_dodger_native_active and shared.dc_spotlight_active)
		and spot.active and spot.best and ui.spotlight and ui.spotlight:Get()
		and not spot.point_inside(hx, hy, 40) then
		if run._is_snapfire and scope.stop_kisses(hero,t) then return true end
		local dest = spot.safe_point_in(spot.best, hx, hy, pos.z, t)
		if dest and (dest - pos):Length2D() > 55 then
			set_task("spotlight_in")
			run.swing = nil
			run.spot = nil
			local dv = Vector(dest.x, dest.y, pos.z)
			move_to(dv,false)
			return true
		end
	end
	if run.encounter=="combat_15_cogliacci" and #units>0 then
		units=scope.phase_targets(units,t)
		if #units==0 then
			set_task("hold","boss transition")
			return true
		end
	end
	local hp = fight.combat_health(hero,hp_frac(hero))
	local ranged = NPC.IsRanged(hero)
	if hp<0.39 and not fight.brawl then units=scope.guard_eggs(units,pos,hp) end
	run.standoff = ranged
	run.snap_physical = ranged and not fight.brawl and hero_key(hero):gsub("_dc$","")=="snapfire"
	local range = (NPC.GetAttackRange(hero) or 150) + (NPC.GetAttackRangeBonus(hero) or 0) + (NPC.GetHullRadius(hero) or 24)
	size_up(units, hero)
	if ui.debug and ui.debug:Get() and (wants("DefeatBoss") or spot.boss) then boss_dump(hero,units) end
	-- Avoid overwriting an active combat sub-task (boss/breakout/evade/kite/cornered) at 20Hz before we pick this tick's action!
	local cur_tk = run.task
	if exit_rush then
		set_task("backstage")
	elseif goal and goal_final and goal_final==run.team_goal then
        set_task("regroup")
    elseif goal then
		if cur_tk ~= "evade" and cur_tk ~= "breakout" and cur_tk ~= "kite" and cur_tk ~= "cornered" then
			set_task("to_exit")
		end
	elseif cur_tk ~= "boss" and cur_tk ~= "breakout" and cur_tk ~= "evade" and cur_tk ~= "kite" and cur_tk ~= "retreat" and cur_tk ~= "cornered" and cur_tk ~= "approach" and cur_tk ~= "hold" and cur_tk ~= "pickup" and cur_tk ~= "reposition" then
		set_task("fight")
	end
	-- the Dodger leans its escapes this way, so a hazard on the way doesn't send us back and forth
	local steer_goal = goal or (anchor and (pull or 0) >= 0.75 and anchor) or nil
	if steer_goal then shared.goal = {x = steer_goal.x, y = steer_goal.y, until_t = t + 2} end
	if not goal then run.goal_stuck = nil end

	-- Check leash/root state once (Tidehunter Dead in the Water anchor = 350u chain + 100 MS -> NEVER paint fake arena walls or try to evade instead of breaking Anchor!)
	local ms_st = Enum.ModifierState
	local is_tethered = (ms_st and ms_st.MODIFIER_STATE_TETHERED and NPC.HasState(hero, ms_st.MODIFIER_STATE_TETHERED))
		or NPC.HasModifier(hero, "modifier_tidehunter_dead_in_the_water")
		or false
	local is_rooted = (ms_st and ms_st.MODIFIER_STATE_ROOTED and NPC.HasState(hero, ms_st.MODIFIER_STATE_ROOTED)) or false

	-- a move that has had time to get somewhere and didn't: remember that way as temporarily shut
	-- (skip while yielding to dodger, tethered by anchor, or rooted so pauses NEVER paint fake walls!)
	if t < (shared.dodge_until or 0) + 0.8 or is_tethered or is_rooted then run.mv = nil end
	if run.mv and run.mv.escape then scope.recheck_escape(hero,pos,t) end
	local mv = run.mv
	if mv and t - mv.t > 0.50 then
		if fight.dist(hx, hy, mv.x, mv.y) < 42 and not NPC.IsStunned(hero) then
			local cx, cy = hx + math.cos(mv.a) * 90, hy + math.sin(mv.a) * 90
			local bodies = false
			for _, u in ipairs(units) do
				if fight.dist(cx, cy, u.x, u.y) < 160 then bodies = true break end
			end
			if bodies or (t - mv.t > 0.65) then
				local dirs = {}
				for _, d in ipairs(run.stuck_dirs or {}) do
					if t < d.until_t then dirs[#dirs + 1] = d end
				end
				dirs[#dirs + 1] = {a = mv.a, until_t = t + (bodies and 0.65 or 6)}
				run.stuck_dirs = dirs
				local walls = {}
				for _, w in ipairs(run.walls or {}) do
					if t < w.until_t and #walls < 80 then walls[#walls + 1] = w end
				end
				if not bodies then
					walls[#walls + 1] = {x = cx, y = cy, until_t = t + 45}
					-- mark a 3-cell arc across the building/wall face (35s TTL) so micro-steps don't walk right back into the same wall
					learn_wall_cell(cx, cy, 35)
					learn_wall_cell(hx + math.cos(mv.a + 0.52) * 85, hy + math.sin(mv.a + 0.52) * 85, 30)
					learn_wall_cell(hx + math.cos(mv.a - 0.52) * 85, hy + math.sin(mv.a - 0.52) * 85, 30)
				end
				if bodies then
					run.body_trapped_until = t + 2.0
					run.body_trapped_pos = {x = hx, y = hy}
				end
				run.walls = walls
				run.spot = nil
				log("stuck going", string.format("%.0f%s", math.deg(mv.a), bodies and " (bodies)" or " (wall)"))
				run.mv = nil
			end
		elseif t - mv.t > 0.65 then
			run.mv = nil
		end
	end

	local duel=fight.lc_duel
	if duel then
		if duel.owner~=hero or t<duel.at or t>=duel.until_t or not Entity.IsEntity(duel.npc)
			or not Entity.IsAlive(duel.npc) or (t>duel.at+0.65 and not NPC.HasModifier(hero,"modifier_legion_commander_duel")
			and not NPC.HasModifier(duel.npc,"modifier_legion_commander_duel")) then
			fight.lc_duel=nil
		elseif not (exit_rush or shared.dc_dodger_pending or spot.active or shared.dc_spotlight_active) then
			-- A true Duel already forces attacks. Moving or retargeting here can cancel the approach.
			run.focus=duel.npc
			set_task("fight","duel")
			return true
		end
	end
	spot.formation_focus(hero, units, pos, hp, t, exit_rush or (goal and (pull or 0) >= 1.4))
	if not (is_tethered or exit_rush or (door_left and door_left<3)) then
		if run.siphon_lock and scope.siphon_combat(hero,units,pos,t,range,is_rooted) then return true end
		if run.guard_zone and scope.arena_guard(hero,units,pos,t,hp,range,is_rooted) then return true end
	end
	-- An unsafe ring must not pull the regular pathfinder back into the danger.
	if run.guard_zone then run.guard_zone,run.priority=nil,nil end
	run.cleave = hero_key(hero):find("kunkka", 1, true) and not exit_rush and not fight.brawl
	local wave_ok=not (exit_rush or door_left or run.guard_zone or run.minigame or fight.brawl
		or wants("DefeatBoss") or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending)
	local wave=wave_ok and not (goal and (pull or 0)>=1.4)
	local drain=(wants("DefeatBoss") or run.encounter=="combat_4_pugna_automaton")
		and not (exit_rush or door_left or goal or run.guard_zone or fight.brawl or shared.dc_dodger_pending)
		and spot.drain_target(hero,units,t)
	local finish=drain or (wave and spot.elite_finish(hero,units,pos,range))
	local shot_time=wave and not (run.swing or run._is_bex or run.cleave or run.snap_physical or run._is_sniper
		or run.priority or run.survive_boss) and t or nil
	local team_focus=finish or (not fight.brawl and TEAM.priority_target(units,shot_time))
	local target=finish or target_in_range(hero,units,hx,hy,range,pos.z,team_focus or false,shot_time)
	if team_focus and team_focus.npc then
		local my_role = TEAM.roles(hero) or "?"
		local ok_fn, fnm = pcall(NPC.GetUnitName, team_focus.npc)
		think_log("TEAM", tostring(my_role) .. ":" .. tostring(Entity.GetIndex(team_focus.npc)),
			string.format("Роль=%s | Приоритетный фокус пати: %s (hp=%d, врагов=%d)",
				tostring(my_role), tostring((ok_fn and fnm and fnm:gsub("^npc_dota_", "")) or "?"),
				math.floor(team_focus.hp or 0), #units), 4.5)
	end
	local nearest = fight.nearest(hx, hy, units)
	-- A regroup order allows one hit on the way, but never a prolonged stand.
	local contact_ok=wave_ok and (not goal or (run.team_goal and goal_final==run.team_goal))
		and run.on and ui.fight:Get() and t>=(run.hazard_hold or 0)
		and not (is_rooted or is_tethered or retreat_hint or run.in_airlock or run.dialog or run.survive_boss
			or fight.lc_duel or (run.encounter or ""):find("^bonus_") or NPC.IsStunned(hero))
		and t>=(shared.dodge_until or 0) and t>=(run.manual_until or 0) and t>=(run.external_until or 0)
		and t-(run.revived or -99)>=3
	local resume_hit=spot.resume_window(hero,t)
	local resume=contact_ok and resume_hit
	local contact=contact_ok and not ranged and spot.pack_contact(hero,units,pos,target,t,hp)
	if (contact or resume) and (spot.point_hazard(hx,hy,t)>=0.25
		or (shared.danger_at and (shared.danger_at(hx,hy) or 0)>0.25)) then contact,resume=false,false end
	local standing=contact and not goal
	if not finish and not door_left and run.priority and not (target and (target.prio_destroy or bonus_chicken(target))) and not (team_focus and team_focus.prio_destroy) then
		team_focus = run.priority
		if target and not standing and not run.swing and not goal and not fight.elite(target)
			and not (run.snap_physical and not run.priority.prio_destroy and not fight.elite(run.priority))
			and not (run.cleave and fight.cleave_score(fight.tide_cone(hero,attack_point(hero)),units,target,hx,hy)>=8)
			and not (not ranged and spot.finale(run.priority))
			and not run.guard_zone then
			local p = Vector(run.priority.x, run.priority.y, pos.z)
			if clear_line(pos, p) and (not shared.danger_at or shared.danger_at(p.x, p.y) <= 0.25) then
				target, goal, pull = nil, p, 1.1
			end
		end
	end
	local box_chaser
	if ranged and spot.cog_room() and not (fight.brawl or run.minigame or run.guard_zone or goal or exit_rush
		or door_left or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending or run.survive_boss)
		and t>=(shared.dodge_until or 0) then
		box_chaser=spot.box_chaser(hero,units,pos,range)
		if box_chaser then target=box_chaser end
	end
	if run._is_troll and not (exit_rush or door_left or run.guard_zone or run.minigame or fight.brawl
		or box_chaser or finish or (run.priority and not spot.cog_room()) or (target and target.prio_destroy) or (team_focus and team_focus.prio_destroy)) then
		local sticky=fight.troll_focus(hero,units,run.focus,spot.cog_room())
		if sticky then
			team_focus=sticky
			if fight.can_strike(hero,sticky,0.10) and clear_line(pos,Vector(sticky.x,sticky.y,pos.z)) then
				target=sticky
			elseif spot.cog_room() then target=nil end
		end
	end
	local focus = target or team_focus or nearest
	run.focus = focus and focus.npc
	-- Team formation context (reused across all spot_cost evaluations this tick):
	-- keeps supports/ranged in the 350..850u aura band behind TANK_AURA, and lets TANK_AURA peel for hurt allies.
	run._team_fctx = (not fight.brawl and not exit_rush and not (spot.active and spot.best))
		and TEAM.formation(hero, units) or nil
	sustain(hero)
	-- Assess close pressure before casting so kiting casters fire quick spells on the run without stopping dead in melee.
	local close_melee = 0
	for _, u in ipairs(units) do
		local d=fight.dist(hx,hy,u.x,u.y)
		local st=u.boss_state
		u.rage_flank=ranged and u.boss_prof and u.boss_prof.life_stealer and st and st.enraged
			and (st.cast_r or 0)==0 and (st.aura_r or 0)==0 and range+(u.hull or 48)>=410
			and use("assets.dc_hazard").ls_flank(d,u.fdot_me,u.closing,hp)
		if not u.rage_flank and not u.ranged and not u.prio_destroy and not u.caster_boss and d < u.reach + 95 then
			close_melee = close_melee + u.threat
		end
	end
	if run.body_trapped_pos and fight.dist(hx, hy, run.body_trapped_pos.x, run.body_trapped_pos.y) > 80 then
		run.body_trapped_until = nil
		run.body_trapped_pos = nil
	end
	local stuck_bodies = (run.body_trapped_until ~= nil and t < run.body_trapped_until and close_melee >= 1.8)
	if finish and t>=(shared.dodge_until or 0) and not is_tethered and hp>=0.35
		and not NPC.IsStunned(hero) and not NPC.HasState(hero,ms_st.MODIFIER_STATE_DISARMED)
		and not fight.busy(hero) and not fight.largo_active(hero)
		and spot.point_hazard(hx,hy,t)<0.8 and (not shared.danger_at or shared.danger_at(hx,hy)<0.8) then
		local swinging,ready=attack_clock(hero,t,hx,hy,range,attack_interval(hero))
		if swinging then return true end
		if ready and start_swing(hero,finish.npc,t,attack_point(hero),units,false,true) then
			run.breakout=nil
			set_task("fight",drain and "interrupt_drain" or "finish_elite")
			log(drain and "interrupt drain" or "elite finish",finish.name,"hp",Entity.GetHealth(finish.npc),"d",math.floor(fight.dist(hx,hy,finish.x,finish.y)))
			return true
		end
	end
	local close_u,press=pressure_ring(pos,units)
	if resume and not box_chaser and spot.wave_recover(hero,units,pos,target,t,hp,range,press,contact) then return true end
	if standing then
		run.breakout,run.flee_lock,run.peel,run.body_jam=nil,nil,nil,nil
		shared.kiting_until=t
	end
	local blocked,walls
	if press>=2 or is_rooted then blocked,walls=ring_terrain(pos,close_u) end
	local largo=hero_key(hero):gsub("_dc$","")=="largo"
	local boxed=press>=2 and (stuck_bodies or (walls>=3 and blocked>=6)
		or (press>=3 and blocked>=8 and (ranged or hp<0.75 or press>=4)))
	local hold_field=hero_key(hero):gsub("_dc$","")=="arc_warden" and not (exit_rush or door_left
		or is_tethered or run.guard_zone or run.minigame or run.survive_boss or fight.brawl
		or (goal and (pull or 0)>=1.4) or shared.dc_dodger_pending or spot.active or shared.dc_spotlight_active
		or box_chaser or NPC.IsStunned(hero) or NPC.HasState(hero,ms_st.MODIFIER_STATE_DISARMED))
		and t>=(shared.dodge_until or 0) and spot.point_hazard(hx,hy,t)<0.25
		and (not shared.danger_at or (shared.danger_at(hx,hy) or 0)<=0.25)
		and fight.aw_hold(hero,units,t)
	if hold_field and not fight.aw_shot(hero,target,hx,hy) then
		-- A distant team focus can clear target. Prefer a shot from
		-- cover, except when an objective requires closing immediately.
		hold_field=not (finish or (team_focus and team_focus.prio_destroy) or (target and target.prio_destroy))
		if hold_field then
			local nearby=target_in_range(hero,units,hx,hy,range,pos.z,false,shot_time)
			if not fight.aw_shot(hero,nearby,hx,hy) then
				nearby=nil
				for _,u in ipairs(units) do
					if not u.decoy and fight.aw_shot(hero,u,hx,hy) and clear_line(pos,Vector(u.x,u.y,pos.z)) then
						nearby=u
						break
					end
				end
			end
			if nearby then target=nearby else hold_field=false end
		end
	end
	hold_field=hold_field and clear_line(pos,Vector(target.x,target.y,pos.z))
	-- Do not run the breakout planner between every swing while lifestealing.
	-- The 60 Hz dodge pass, objective movement and threat checks still own movement.
	if run._is_troll and target and not (exit_rush or door_left or (goal and (pull or 0)>=1.4) or retreat_hint or run.minigame or run.guard_zone or is_tethered
		or fight.brawl or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending or box_chaser
		or NPC.IsStunned(hero) or target.prio_destroy or fight.busy(hero) or run.survive_boss)
		and t>=(shared.dodge_until or 0) and spot.point_hazard(hx,hy,t)<0.25
		and (not shared.danger_at or (shared.danger_at(hx,hy) or 0)<=0.25)
		and fight.can_strike(hero,target,0.12) and clear_line(pos,Vector(target.x,target.y,pos.z)) then
		local active=fight.troll_trance(hero)
		local finale=spot.cog_room() and spot.finale(target) and fight.boss_available(target)
			and boss_attack_safe(hero,target,pos,active and 1 or hp,ranged)
		if (active or boxed or finale) and (not spot.cog_room() or finale) then
			local swing,ready=attack_clock(hero,t,hx,hy,range,attack_interval(hero))
			if swing then return true end
			if not active and run._ui_fight and t>=(run.next_order or 0) then
				local ctx=fight.engagement(hero,units,target.npc,TAG)
				ctx.focus,ctx.trapped,ctx.danger_fn=target,boxed,shared.danger_at
				spot.boss_context(ctx,false)
				local fired,cp=fight.troll_commit(hero,ctx,scope.spell_user_enabled)
				if fired then
					run.next_order=t+(cp or 0)+0.08
					run.last_move=nil
					log("Troll battle_trance",finale and "boss" or "pressure",target.name)
					return true
				end
			end
			if active or finale then
				run.focus,run.breakout,run.flee_lock,run.mv,run.spot=target.npc,nil,nil,nil,nil
				set_task(finale and "boss" or "fight","troll_contact")
				if t<(run.next_order or 0) then return true end
				if not ready then
					if not active and finale and run.anim then
						local left=math.max(0,run.anim.t+attack_interval(hero)-t)
						fight_step(hero,units,false,true,{boss_uptime=true,next_attack_in=left,
							no_dash=true,max_cp=math.max(0,left-0.15)})
					end
					return true
				end
				if start_swing(hero,target.npc,t,attack_point(hero),units) then return true end
			end
		end
	end
	if not (standing or hold_field or exit_rush or is_rooted or is_tethered or fight.brawl or NPC.IsStunned(hero))
		and (boxed or (run.breakout and run.breakout.dest and t<run.breakout.until_t and press>0)) then
		if boxed and spot.point_hazard(hx,hy,t)<0.5 and scope.arc_cover(hero,units,t,math.huge,hp,true) then return true end
		if boxed and hero_key(hero):gsub("_dc$","")=="gyrocopter" and not (shared.dc_dodger_pending
			or spot.active or shared.dc_spotlight_active or fight.busy(hero)) and t>=(shared.dodge_until or 0)
			and spot.point_hazard(hx,hy,t)<0.8 then
			local swinging,ready=attack_clock(hero,t,hx,hy,range,attack_interval(hero))
			if swinging then return true end
			local victim
			if ready and not NPC.HasState(hero,ms_st.MODIFIER_STATE_DISARMED) then
				for _,u in ipairs(close_u) do
					if not u.prio_destroy and not u.attack_only and u.npc and Entity.IsAlive(u.npc)
						and fight.dist(hx,hy,u.x,u.y)<=range-12 and clear_line(pos,Vector(u.x,u.y,pos.z))
						and (not victim or u.hp<victim.hp) then victim=u end
				end
			end
			local cast=fight.gyro_breakout(hero,close_u,TAG,scope.spell_user_enabled,victim~=nil)
			if cast then
				log("gyro breakout",cast,"near",press)
				run.next_order=t+0.05
				return true
			end
			if victim and (NPC.HasModifier(hero,"modifier_gyrocopter_flak_cannon") or blocked>=10
				or stuck_bodies or hp<0.44) and start_swing(hero,victim.npc,t,attack_point(hero),close_u) then
				run.breakout=nil
				set_task("fight")
				return true
			end
		end
		if boxed and run._is_cm and t>=(run.cm_unpin_after or 0) and t>=(shared.dodge_until or 0)
			and not (shared.dc_dodger_pending or spot.active or shared.dc_spotlight_active or fight.busy(hero))
			and spot.point_hazard(hx,hy,t)<0.8 and t>=(run.next_order or 0) then
			run.cm_unpin_after=t+0.18
			if fight_step(hero,close_u,true,true,{breakout=true,trapped=true,kiting=true,max_cp=0.36}) then
				run.cm_unpin_after=t+0.76
				run.breakout,run.body_jam=nil,nil
				return true
			end
		end
		if largo and boxed and not shared.dc_dodger_pending and not fight.busy(hero)
			and not fight.largo_active(hero) and spot.point_hazard(hx,hy,t)<0.8
			and fight_step(hero,units,true,true,{breakout=true,trapped=true,no_dash=true,max_cp=0.35}) then
			run.breakout,run.largo_walk=nil,nil
			return true
		end
		local moving,pinned=scope.breakout_step(hero,pos,close_u,t,retreat_hint or goal or anchor or goal_final,press)
		if moving then return true end
		if pinned and not largo and scope.make_gap(hero,pos,close_u,t,range) then return true end
	else
		run.breakout,run.body_jam=nil,nil
	end
	local trapped=is_rooted or (not standing and not hold_field and not exit_rush and not is_tethered and not fight.brawl and boxed)
	if largo and fight.largo_active(hero) then
		run.swing,run.anim,run.last_shot=nil,nil,nil
		if run.last_move and run.last_move.issued_attack then run.last_move=nil end
		if fight_step(hero,units,false,true,{kiting=exit_rush or close_melee>0,no_dash=true,exit_rush=exit_rush}) then return true end
		if is_rooted or is_tethered or NPC.IsStunned(hero) then return true end
		if exit_rush and goal then set_task("to_exit"); walk_to(goal); return true end
		return spot.largo_position(hero,units,pos,goal,anchor,t,hp)
	end
	local spa,point=attack_interval(hero),attack_point(hero)
	local swinging,ready=attack_clock(hero,t,hx,hy,range,spa)
	if swinging and hp>0.20 then return true end
	if ready and not (swinging or exit_rush or goal or door_left or trapped or is_tethered or run.guard_zone
		or fight.brawl or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending)
		and t>=(shared.dodge_until or 0) and hp>0.20
		and ((run.encounter or ""):find("lich_automaton",1,true) or (target and target.name=="npc_dota_lich_ice_spire")) then
		local spire=spot.spire_shot(hero,pos,units,t,point)
		if spire and (close_melee<2 or hp>=0.58) and not (NPC.IsStunned(hero) or fight.busy(hero))
			and spot.point_hazard(hx,hy,t)<0.8 and start_swing(hero,spire.npc,t,point,nil,false,true) then
			run.focus=spire.npc
			set_task("boss","ice_spire")
			return true
		end
	end
	local kiting_now = (not standing and not hold_field and not trapped) and (box_chaser~=nil or exit_rush or (hp < (run.frontline and 0.40 or 0.64) and close_melee > 0) or close_melee > engage_limit(hero, hp) * (run.frontline and 1.15 or 0.78) or t < (shared.kiting_until or 0))
	local cast_max_cp
	if not trapped then
		cast_max_cp = exit_rush and 0.22 or ((kiting_now and close_melee >= 2.5 and hp < 0.50) and 0.28 or nil)
	end
	if trapped then
		think_log("FIGHT", "trapped_allin",
			string.format("В окружении/руте (врагов=%d, shut=%d, root=%s) — отдаю все кнопки и бью на максимум DPS!",
				#units, blocked, tostring(is_rooted)), 2.5)
	end
	local solo_boss=not (exit_rush or is_tethered or trapped or spot.active) and #units==1
		and boss_attack_safe(hero,target,pos,hp,ranged) and spot.point_hazard(hx,hy,t)<0.8
	-- Resume on the first safe attack frame. A nearby add doesn't make an
	-- already reachable boss disappear, and a long attack cooldown can outlast 200 ms.
	if ready and resume_hit and not (exit_rush or goal or trapped or is_tethered
		or run.guard_zone or fight.brawl or door_left or box_chaser or retreat_hint or run.survive_boss)
		and hp>=0.40 and not (target and target.prio_destroy)
		and spot.point_hazard(hx,hy,t)<0.25 and (not shared.danger_at or (shared.danger_at(hx,hy) or 0)<=0.25) then
		-- An add must not distract us from an accessible stage boss. Keep
		-- priority objects, imminent melee pressure and cast zones above DPS.
		local hit
		for _,u in ipairs(units) do
			if u.prio_destroy then hit=nil; break end
			if u.big and (solo_boss or (not ranged and spot.finale(u)) or (not kiting_now and (ranged or hp>=0.55)))
				and (u.hp or 0)>1 and fight.boss_available(u) and boss_attack_safe(hero,u,pos,hp,ranged)
				and fight.can_strike(hero,u,0.12) and clear_line(pos,Vector(u.x,u.y,pos.z))
				and (not hit or u==target or spot.finale(u)) then hit=u end
		end
		if hit and start_swing(hero,hit.npc,t,point,nil,false,true) then
			set_task("boss")
			run.focus=hit.npc
			return true
		end
	end
	local shield, shield_in
	if not (drain or exit_rush or goal or fight.brawl or door_left or run.guard_zone or is_tethered or trapped
		or run.survive_boss or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending
		or (run.flee_lock and t<run.flee_lock.t) or (target and (target.prio_destroy or 0)>1380))
		and hp>=0.40 and t>=(shared.dodge_until or 0)
		and (wants("DefeatBoss") or run.encounter=="combat_4_pugna_automaton") then
		shield=spot.ward_in_reach(hero,units,pos,range,t)
		if shield and spot.point_hazard(hx,hy,t)<0.25 then
			shield_in,target,run.focus=true,shield,shield.npc
		else shield=nil end
	end
	if not shield and not exit_rush and not goal and not fight.brawl and hp >= 0.38 and not is_tethered
		and not run.survive_boss and not spot.active and not shared.dc_spotlight_active
		and not (run.flee_lock and t < run.flee_lock.t)
		and (not target or not target.prio_destroy or target.prio_destroy <= 1180)
		and (wants("DefeatBoss") or (run.encounter or ""):lower():find("sven_automaton", 1, true)) then
		shield, shield_in = spot.sven_shield(units, pos, range, t, is_rooted)
		if shield and not shield_in and (boxed or stuck_bodies) then shield = nil end
		if shield then target=shield_in and shield or nil; run.focus=shield.npc end
	end
	-- Damage spells cannot break a hit-count shield. Keep sustain and the
	-- native dodge path above this choice, including the normal wind-up guard.
	local tide=run.cleave and ready and target and not (kiting_now or goal or run.guard_zone or is_tethered
		or spot.active or run.survive_boss or shared.dc_spotlight_active or (run.flee_lock and t<run.flee_lock.t))
		and hp>=0.40 and spot.point_hazard(hx,hy,t)<0.8 and target.npc
	-- Между выстрелами оставляем время на разворот. В серии E сохраняем все выстрелы.
	if not (shield or exit_rush or door_left or run.guard_zone or run.survive_boss or fight.brawl or trapped
		or shared.dc_spotlight_active or spot.active or shared.dc_dodger_pending or run.minigame
		or (target and target.prio_destroy)) and t>=(shared.dodge_until or 0)
		and scope.satanic_step(hero,pos,t,nil,units) then return true end
	-- Do not let a normal swing, spell, rune or loot order stop a Caltrops run.
	if run._is_hoodwink and hp>=0.45 and not (exit_rush or door_left or goal or run.guard_zone or run.minigame
		or fight.brawl or trapped or is_tethered or is_rooted or shield or (target and target.prio_destroy)
		or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending or run.survive_boss)
		and t>=(shared.dodge_until or 0) and not NPC.IsStunned(hero) then
		local dest=spot.caltrops_step(hero,units,pos,t)
		if dest then
			run.swing=nil
			set_task("kite")
			local last=run.last_move
			if not (last and last.pos and last.attack==false and (last.pos-dest):Length2D()<55
				and t<(last.sent_t or 0)+0.16) then move_to(dest,false) end
			if not run.hw_log or t>=run.hw_log or t<run.hw_log-1 then
				run.hw_log=t+0.65
				log(string.format("HW Scurry path=%.0f near=%.0f",run.hw_arc.path,nearest and fight.dist(hx,hy,nearest.x,nearest.y) or -1))
			end
			return true
		end
	end
	local snap = run.snap_physical and target and hp>=0.58 and not (exit_rush or kiting_now or shield
		or shared.dc_dodger_pending or shared.dc_spotlight_active or spot.active or run.survive_boss)
		and t>=(shared.dodge_until or 0) and spot.point_hazard(hx,hy,t)<0.7
	if not (exit_rush or door_left or shield or kiting_now) and hp>=0.42
		and spot.hit_shodo(hero,pos,units,target,range,ready,point,t,not (goal or is_rooted or is_tethered or trapped) and close_melee==0) then return true end
	local volley = run.snap_physical and snap_volley(hero,t)
	-- Keep the attack order during reloads, even when formation suggests a sidestep.
	if volley and target and hp>=0.48 and not (exit_rush or shield or run.survive_boss or run.minigame
		or shared.dc_dodger_pending or shared.dc_spotlight_active or spot.active or NPC.IsStunned(hero))
		and (not door_left or door_left>1.5) and t>=(shared.dodge_until or 0)
		and spot.point_hazard(hx,hy,t)<0.5 and (not kiting_now or hp>=0.75)
		and (not goal or (pull or 0)<1.4) then
		run.mv,run.spot,run.flee_lock=nil,nil,nil
		set_task("fight")
		if ready then start_swing(hero,target.npc,t,point,nil,false,true) end
		return true
	end
	if snap and not ready and run.anim then
		cast_max_cp = math.min(cast_max_cp or 2,math.max(0,run.anim.t+spa-t-0.15))
	end
	if not shield and fight_step(hero, units, kiting_now, true, {
		snap_in_range=snap, snap_shot=snap and (ready or volley or (cast_max_cp or 2)<0.10),
		snap_volley=volley, tide=tide,exit_rush=exit_rush,kiting=kiting_now, max_cp=cast_max_cp, trapped=trapped, boss_uptime=solo_boss,
		next_attack_in=solo_boss and run.anim and math.max(0,run.anim.t+spa-t) or 0,
		no_dash=is_tethered or is_rooted or exit_rush, chain_escape=kiting_now and not spot.active}) then return true end
	-- Defensive spells and taunts have already had their turn. Stay within
	-- counterattack range instead of breaking out between ordinary swings.
	if standing and not shield and not fight.busy(hero) and not NPC.IsStunned(hero)
		and fight.can_strike(hero,target,0.10) then
		run.focus=target.npc
		if not ready then return hold_in_range(hero,t,true) end
		if start_swing(hero,target.npc,t,point,nil,false,true) then
			run.spot,run.mv=nil,nil
			set_task("fight","frontline")
			return true
		end
	end
	-- Do not interrupt a shot or leave overlapping fields for a rune.
	if fight.aw_drop and fight.aw_rune_spawn_t and t>=fight.aw_rune_spawn_t and t-fight.aw_rune_spawn_t<6
		and not (run.swing or shield or exit_rush or door_left or shared.dc_dodger_pending or spot.active
			or shared.dc_spotlight_active or trapped or run.guard_zone or run.survive_boss or run.minigame)
		and t>=(shared.dodge_until or 0) and spot.point_hazard(hx,hy,t)<0.25
		and plates.grab_nearby_rune(hero,(hold_field or kiting_now) and 98 or 240,
			{drop=fight.aw_drop,avoid_mobs=not hold_field and close_melee>0}) then return true end
	if hold_field and not shield and fight.volley_target(target,true) then
		run.mv,run.spot,run.flee_lock=nil,nil,nil
		set_task("fight","magnetic_field")
		fight.aw_trace(hero,t,"hold",think_log)
		if ready or NPC.IsRunning(hero) then
			if not start_swing(hero,target.npc,t,point,units,false,true) then return false end
		end
		return true
	end
	-- Step away between swings, keeping ready attacks in reach unless contact is lethal.
	if not (exit_rush or is_rooted or is_tethered or shield or (target and target.prio_destroy))
		and (burst_pressure(t,hp) or (not trapped and (hp<0.49 or run.peel or box_chaser)))
		and scope.peel(hero,pos,units,close_u,t,hp,goal or anchor or goal_final or retreat_hint,retreat_hint~=nil,nil,
			not trapped and box_chaser or nil) then return true end
	if largo and not (shield or exit_rush or door_left or trapped or is_tethered or run.guard_zone
		or fight.brawl or shared.dc_dodger_pending or NPC.IsStunned(hero) or (target and target.prio_destroy))
		and close_melee>0 and (hp<0.50 or (close_melee>=2.5 and hp<0.80) or (not ready and close_melee>=2))
		and (hp<0.50 or not ready or not target or fight.dist(hx,hy,target.x,target.y)>range+(target.hull or 24))
		and spot.largo_position(hero,units,pos,nil,anchor,t,hp,true) then return true end
	if is_rooted then
		if ready and target then start_swing(hero,target.npc,t,point,units) end
		return true
	end
	-- Mid-combat power rune pickup (especially Arc Warden's Summon Runes spawned right beside hero!)
	-- When actively kiting close mobs, only grab a rune we're practically stepping over (<=210u) and never walk back into mobs!
	if not (snap and (ready or volley)) and not door_left and not fight.ship_pending(hero,TAG) and not run.guard_zone and not shield and not trapped and not exit_rush and not run.swing and plates.grab_nearby_rune then
		local recent_aw_rune = fight.aw_rune_spawn_t and (t - fight.aw_rune_spawn_t) >= 0 and (t - fight.aw_rune_spawn_t) < 7.0
		local rune_r = kiting_now and (recent_aw_rune and 240 or 180) or (recent_aw_rune and 560 or 420)
		local in_sp_r = spot.active and spot.best and ui.spotlight and ui.spotlight:Get()
		if plates.grab_nearby_rune(hero, hp<=0.30 and 95 or rune_r, {regen=hp<=0.30, in_spot = in_sp_r, avoid_mobs = kiting_now or close_melee > 0}) then return true end
	end

	-- Gauge pack strength: weak 1-4 hit waves, early stages, and linear corridor rooms should be
	-- cleared boldly instead of panicking backwards with swings=0.
	local left = phase_left()
	local limit = engage_limit(hero, hp)
	local hlvl = NPC.GetCurrentLevel(hero) or 1
	local bold = 1.04 -- unified balanced combat tuning (survival-first)
	local has_sustain = (NPC.GetItem(hero, "item_bloodstone", true) ~= nil)
		or (NPC.GetItem(hero, "item_satanic", true) ~= nil)
		or (NPC.GetItem(hero, "item_voodoo_mask", true) ~= nil)
		or (NPC.GetItem(hero, "item_morbid_mask", true) ~= nil)
		or (NPC.GetItem(hero, "item_vladmir", true) ~= nil)
		or (NPC.GetItem(hero, "item_eternal_shroud", true) ~= nil)
		or (NPC.GetItem(hero, "item_crimson_guard", true) ~= nil)
		or (NPC.GetItem(hero, "item_dc_vermillion_robe", true) ~= nil)
		or (NPC.GetItem(hero, "item_ristuls_devotion", true) ~= nil)
		or (NPC.GetItem(hero, "item_berserkers_sabatons", true) ~= nil)
		or (not ranged and spot.is_melee_brawler(hero) and (
			learned(hero, "legion_commander_moment_of_courage_dc")
			or learned(hero, "legion_commander_moment_of_courage")
			or learned(hero, "dawnbreaker_luminosity_dc")
			or learned(hero, "axe_battle_hunger_dc")
		))
	-- Pick the closest / most urgent live boss (handles duo bosses like Bashy+Smashy & 2 Lifestealers cleanly),
	-- AND detect any live priority-destroy boss object (Ice Spire, Nether Ward, Homing Missile, Anchor, Tonic Vessel, Tombstone, Crystal, Egg).
	local boss_tgt, boss_tgt_sc = nil, math.huge
	local prio_obj, prio_obj_sc = nil, -1
	local use_sp_prio = spot.active and spot.best and ui.spotlight and ui.spotlight:Get()
	for _, u in ipairs(units) do
		if u.prio_destroy and u.visible ~= false then
			local pd = fight.dist(hx, hy, u.x, u.y)
			if pd <= 2100 and (not use_sp_prio or spot.point_inside(u.x, u.y, 44)) then
				local psc = u.prio_destroy - pd * 0.12
				if psc > prio_obj_sc then prio_obj, prio_obj_sc = u, psc end
			end
		elseif u.big and spot.is_boss_unit(u.name, u.npc) and (not run._is_troll or fight.boss_available(u)) then
			local bd = fight.dist(hx, hy, u.x, u.y)
			local enr_b = (u.boss_state and u.boss_state.enraged and not u.rage_flank and bd<=(u.boss_state.extra_r or 0)) and -240 or 0
			if bd + enr_b < boss_tgt_sc then boss_tgt, boss_tgt_sc = u, bd + enr_b end
		end
	end
	-- Any real stage boss in the pack == boss fight, no matter what the objective tracker says (Tide/Morph/finale).
	-- Wave minibosses (gaoler, giga_clown, primal_beast, etc.) during Survive waves keep normal wave kiting/exit pull!
	local is_survive_wave = wants("Survive") and not wants("DefeatBoss")
	local real_boss_live = (spot.boss ~= nil and spot.is_stage_boss(spot.boss))
		or (boss_tgt ~= nil and spot.is_stage_boss(boss_tgt.npc, boss_tgt.name))
	local boss_fight_mode = (wants("DefeatBoss") or (not is_survive_wave and real_boss_live)) and not run.survive_boss and not exit_rush
	local corridor_push = (not boss_fight_mode) and (left == nil) and (goal ~= nil) and hp >= 0.58
	-- Wall/building-aware LOS cache for close enemies: mobs behind a solid house/corridor wall cannot
	-- shoot or melee us through the wall (fixes kiting 20s backwards from ranged_clowns 900u behind houses!).
	for _, u in ipairs(units) do
		local ud = fight.dist(hx, hy, u.x, u.y)
		if ud <= 165 then
			u.los_me = true
		elseif ud <= 1150 then
			u.los_me = clear_line(pos, Vector(u.x, u.y, pos.z))
		else
			u.los_me = false
		end
	end
	local melee_near, htk_sum, htk_n, close_big, creep_n = 0, 0, 0, 0, 0
	for _, u in ipairs(units) do
		local ud = fight.dist(hx, hy, u.x, u.y)
		if ud < 720 then
			local wall_w = (u.los_me or ud <= 185) and 1.0 or 0.18
			if not u.ranged and ud < 640 then
				melee_near = melee_near + u.threat * (ud > 360 and 0.45 or 1.0) * wall_w
			end
			if (u.big or u.hero) and ud < 460 and (u.los_me or ud <= 220) then close_big = close_big + 1 end
			if not u.big and not u.hero then
				if ud < 560 and (u.los_me or ud <= 200) then creep_n = creep_n + 1 end
				if u.hits_to_kill then
					htk_sum = htk_sum + math.min(u.hits_to_kill, 20)
					htk_n = htk_n + 1
				end
			end
		end
	end
	local avg_htk = htk_n > 0 and (htk_sum / htk_n) or 9
	-- Creep pack analysis before we decide how bold to be: count bodies and compare their burst
	-- against our budget. A swarm of 1-hit mobs is just as dangerous as fewer beefy ones.
	local round_n = shared.round_num
	local early_stage = (round_n == nil) or (round_n <= 4)
	local pack_over = melee_near > limit * 2.05
		or (creep_n >= 9 and melee_near > limit * 1.35 and hp < 0.85)
	local easy_pack = (not boss_fight_mode) and close_big == 0 and hp >= 0.62 and not pack_over
		and (avg_htk <= 3.8 or (hlvl <= 10 and hp >= 0.62) or (corridor_push and hp >= 0.64 and avg_htk <= 6.5)
			-- first stages: walk through weak creep packs instead of orbiting them
			or (early_stage and avg_htk <= 6.0 and creep_n >= 2))

	-- who is about to hit us: melee in reach plus a berth that grows as health drops & scales by difficulty
	local dcfg = spot.diff_cfg()
	local buffer
	if ranged then
		if easy_pack then
			buffer = 22 + 95 * (1 - hp)
		elseif hp >= 0.72 then
			buffer = 38 + 160 * (1 - hp)
		else
			buffer = 60 + 220 * (1 - hp)
		end
	elseif hp < 0.3 then
		buffer = 140
	end
	if buffer then buffer = buffer + 35 end
	-- melee that can hit us this instant, whatever the buffer (strictly cap non-boss melee reach to <=320u so 700u tentacles never count as hugging!)
	local adjacent = 0
	for _, u in ipairs(units) do
		local adj_r = u.big and (u.reach + 30) or math.min(u.reach + 30, 320)
		-- An orbit preference isn't a melee hit. Keep real casts and auras.
		local st=u.boss_state
		if ranged and boss_fight_mode and st and (not st.enraged or u.rage_flank)
			and (st.cast_r or 0)==0 and (st.aura_r or 0)==0 and not u.ranged and u.boss_prof and u.boss_prof.style=="melee" then
			adj_r=math.min(adj_r,(NPC.GetAttackRange(u.npc) or 150)+(u.hull or 48)+(NPC.GetHullRadius(hero) or 24)+65)
		end
		if not u.ranged and fight.dist(hx, hy, u.x, u.y) < adj_r then adjacent = adjacent + u.threat end
	end
	-- True melee tanks only stand in packs once their real EHP (HP + armor) clears the level-scaled difficulty threshold
	local is_brawler = spot.is_melee_brawler(hero)
	local tank = spot.is_true_tank(hero, dcfg)
	local runs = not tank or hp < (dcfg.diff >= 4 and 0.42 or 0.34)
	-- a frail melee hero fights at the edge of a pack once genuinely hurt, not at 65% HP
	if not ranged and not tank and hp < (is_brawler and 0.36 or (dcfg.diff >= 3 and 0.44 or 0.36)) and not easy_pack and melee_near > limit * 2.6 * bold then
		buffer = math.max(buffer or 0, 55)
	end
	-- running is the last resort: never panic-EVADE at high HP (e.g. 82% HP Legion!) when nothing is killing us!
	-- On boss fights, a single boss standing 480u away is NOT "pack overwhelm" — let boss_orbit_spot kite & orb-walk it!
	local late_crowd = (not boss_fight_mode) and (not easy_pack) and left ~= nil and left < 16
		and hp < (ranged and 0.76 or (is_brawler and 0.44 or 0.54)) and melee_near > limit * (ranged and 2.1 or (is_brawler and 3.4 or 2.8)) * bold
	local overwhelm
	local evade_hp_r = (attack_buff_up(hero) and adjacent == 0) and 0.48 or 0.76
	if boss_fight_mode then
		overwhelm = melee_near > limit * 5.4 * bold
			and ((creep_n >= 4 and hp < (is_brawler and 0.52 or 0.65)) or hp < 0.34 or (adjacent >= limit * (is_brawler and 1.85 or 1.45) and hp < (is_brawler and 0.48 or 0.60)))
	else
		local melee_ov_mul = is_brawler and 5.4 or 4.6
		local melee_ov_hp = is_brawler and (has_sustain and 0.42 or 0.48) or 0.52
		local melee_adj_hp = is_brawler and (has_sustain and 0.54 or 0.62) or 0.72
		local melee_adj_mul = is_brawler and (has_sustain and 1.95 or 1.65) or 1.45
		overwhelm = melee_near > limit * (ranged and 3.8 or melee_ov_mul) * bold
			and (hp < (ranged and evade_hp_r or melee_ov_hp)
				or (adjacent >= limit * (ranged and 0.85 or melee_adj_mul) and (ranged or hp < melee_adj_hp)))
	end
	local evade = (runs and (overwhelm or late_crowd)) or run.survive_boss
		or (not (exit_rush or prio_obj or run.guard_zone or is_rooted or is_tethered or fight.brawl)
			and spot.clown_overrun(units,hx,hy,hp) and hero_key(hero):gsub("_dc$","")=="dark_seer")
	if evade then buffer = math.max(buffer or 0, (ranged and 180 or 120) + 150 * (1 - hp)) end
	-- Pinched: several bodies already on top of us at mid/low HP — widen the berth and commit to
	-- breaking out instead of continuing to stand in the pack getting trampled.
	-- Melee tanks/brawlers MUST stand beside creeps to proc lifesteal/cleave; only trigger pinched when truly surrounded & hurt!
	local pinched
	if ranged then
		pinched = (adjacent >= 1.4 and hp < 0.58) or (adjacent >= 2.1 and hp < 0.76) or (close_melee > limit * 1.05 and hp < 0.30)
	elseif is_brawler then
		pinched = (adjacent >= 4.2 and hp < 0.36) or (adjacent >= 6.0 and hp < 0.46) or (close_melee > limit * 1.65 and hp < 0.28)
	else
		pinched = (adjacent >= 3.2 and hp < 0.42) or (adjacent >= 4.6 and hp < 0.54) or (close_melee > limit * 1.35 and hp < 0.28)
	end
	if pinched then
		buffer = math.max(buffer or 0, (ranged and 235 or 130) + (ranged and 165 or 110) * (1 - hp))
		shared.kiting_until = t + 0.5
	end
	-- Scale kite berth by difficulty (1.0x / 1.25x / 1.45x / 1.60x) outside PvP brawl
	if buffer and not fight.brawl then
		local max_buf = (not ranged and not evade and hp >= 0.32) and 135 or 520
		buffer = math.min(max_buf, buffer * dcfg.buffer)
	end
	-- Once the exit gate is OPEN (exit_rush) or almost open, shrink kite buffer so we push through small crowds
	if exit_rush and buffer then
		-- Never shrink the berth at low HP to "push through" the crowd (that got the hero killed at open gates)
		if hp < 0.30 then
			buffer = buffer * 1.15
		else
			buffer = buffer * (hp > 0.45 and 0.48 or 0.68)
		end
	elseif boss_fight_mode and buffer then
		-- Stay glued to the boss while healthy, widen berth below 45% HP so we never trade into a one-shot
		buffer = buffer * ((hp < 0.45) and 0.88 or 0.76)
	elseif corridor_push and buffer and hp >= 0.58 then
		buffer = buffer * 0.65
	end
	local threatened, add_threat = 0, 0
	if buffer then
		for _, u in ipairs(units) do
			local d = fight.dist(hx, hy, u.x, u.y)
			if not u.ranged then
				-- If a melee boss is busy hitting a teammate (not aggroed/closing on us & not enraged),
				-- do NOT inflate its threat radius to ~950u with Diff 5 low-HP buffer: respect its real AoE + modest pad!
				local eff_lim
				if u.big and boss_fight_mode and not u.on_me and not u.closing and not (u.boss_state and u.boss_state.enraged) then
					eff_lim = math.max(u.aoe_r or 0, (u.hull or 48) + 220) + math.min(buffer, 140)
				else
					local big_pad = (u.big and (boss_fight_mode and hp >= 0.40 and 20 or 80) or 0)
					eff_lim = u.reach + buffer + big_pad
				end
				-- Diff 5 low-HP padding used to extend a 650 Rage standoff
				-- to nearly 1100, reversing the next approach every few ticks.
				local st=u.boss_state
				if ranged and boss_fight_mode and u.boss_prof and u.boss_prof.style=="melee"
					and st and (st.cast_r or 0)==0 and (st.aura_r or 0)==0 then
					if st.enraged and not u.rage_flank then
						if (st.extra_r or 0)>0 then eff_lim=math.min(eff_lim,st.extra_r) end
					elseif not u.closing and hp>=0.30 then
						eff_lim=math.min(eff_lim,range+(u.hull or 48)-15)
					end
				end
				if d < eff_lim then
					-- Melee enemy on the opposite side of a house/corridor wall cannot hit us through the building!
					local mw = (u.los_me or d <= 185) and 1.0 or 0.15
					threatened = threatened + u.threat * mw
					if not u.big then add_threat = add_threat + u.threat * mw end
				end
			elseif ranged and (u.caster or u.threat >= 2) and u.los_me and d < math.min(u.reach, 740) then
				-- Hard-hitting ranged/casters with real LOS (NEVER kite backwards from a ranged_clown 900u behind a house wall!)
				threatened = threatened + u.threat * 0.5
				if not u.big then add_threat = add_threat + u.threat * 0.5 end
			end
		end
	end
	local function move(x, y, label)
		if hero_key(hero):gsub("_dc$","")=="arc_warden" then
			fight.aw_trace(hero,t,label,think_log)
			-- A melee threat may trigger a step after fight_step already
			-- ran without kiting. Cover that first step as well.
			if (label=="kite" or label=="retreat" or label=="evade") and not (run.survive_boss
				or is_tethered or run.guard_zone or run.minigame or fight.brawl or shield or exit_rush or door_left)
				and spot.point_hazard(hx,hy,t)<0.25 and scope.arc_cover(hero,units,t,math.huge,hp,false,true) then return true end
		end
		set_task(label)
		run.swing = nil
		if NPC.IsStunned(hero) then return true end
		-- progress is measured per heading: a new direction starts a new check
		local a = math.atan(y - hy, x - hx)
		local mv = run.mv
		if not (mv and math.abs(math.atan(math.sin(a - mv.a), math.cos(a - mv.a))) < math.rad(40)) then
			run.mv = {x = hx, y = hy, t = t, a = a}
		end
		run.mv.escape=(label=="retreat" or label=="evade" or label=="breakout") and hp<=0.34 and (x-hx)^2+(y-hy)^2>95^2
		run.spot = {x = x, y = y, until_t = t + 0.6}
		local dest = Vector(x, y, pos.z)
		if label=="approach" and scope.approaching(hero,dest,t) then return true end
		local last = run.last_move
		if not scope.combat_move_active(hero,last,dest,t) then
			local sent,actual,redirected = order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, dest)
			run.last_move = sent and {pos = actual or dest, attack = false, approach=label=="approach" and not redirected, stamped=true,task=run.task,stage=run.stage_start_at,
				room=run.encounter,revive=run.revived,sent_t=t, until_t = t + 1, attack_target = focus and focus.npc} or nil
			if redirected then run.spot,run.mv=nil,nil end
		end
		return true
	end

	local here_haz = (shared.dc_dodger_native_active == true) and 0 or spot.point_hazard(hx, hy, t)
	-- A cleared hook releases control in this frame, even when the light
	-- stays active for several more seconds. Never queue a blind chase.
	if shared.dc_dodger_native_active and shared.dc_spotlight_active and run._dodger then
		local focus_sp = (not prio_obj and fight.volley_target(boss_tgt,true) and boss_tgt) or target or boss_tgt or nearest
		if focus_sp and focus_sp.visible ~= false and focus_sp.npc then
			local action, dest = run._dodger.spotlight_action(hero,focus_sp.x,focus_sp.y,focus_sp.npc)
			if action == "move" and not is_rooted and not is_tethered then
				return move(dest.x,dest.y,"approach")
			elseif action == "attack" then
				if ready then
					start_swing(hero,focus_sp.npc,t,point,units)
				end
				set_task("fight")
				return true
			end
		end
		-- Strike an accessible add while the boss is beyond the moving light.
		if ready then
			for _,u in ipairs(units) do
				if u~=focus_sp and fight.volley_target(u,true)
					and fight.dist(hx,hy,u.x,u.y)<=range+(u.hull or 24)-8
					and run._dodger.spotlight_action(hero,u.x,u.y,u.npc)=="attack"
					and start_swing(hero,u.npc,t,point,units) then return true end
			end
		end
		-- A wait is a decision: never fall through into the ordinary boss chase.
		if run._dodger.recentering then
			set_task("dc_dodge","spotlight_entry")
			return true
		end
		if not run._dodger.moving_light and NPC.IsRunning(hero) and t >= (run.light_stop_at or 0) then
			run.light_stop_at=t+0.20
			order(ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)
			run.last_move=nil
		end
		set_task("spotlight_in")
		return true
	end
	-- After a hook the previous target may be a distant add. Close the gap
	-- in short, filtered steps even while the next melee attack is on cooldown.
	if not (ranged or exit_rush or door_left or goal or run.guard_zone or run.minigame or fight.brawl
		or evade or pinched or kiting_now or trapped or is_tethered or is_rooted or shield or prio_obj
		or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending or boss_tgt or boss_fight_mode)
		and hp>=0.55 and hero_key(hero):gsub("_dc$","")=="dark_seer" then
		local dest=spot.seer_step(hero,units,pos,target,t,range,ready,spa)
		if dest then return move(dest.x,dest.y,"approach") end
	end
	-- The order filter uses attack range without either hull for ranged
	-- attacks. A target just beyond it needs a walk, not another HOLD.
	if ranged and not box_chaser and boss_fight_mode and boss_tgt and shared.dc_dodger_native_active
		and run._dodger and run._dodger.boss_approach and not spot.active and not shared.dc_spotlight_active
		and not (evade or pinched or trapped or is_tethered or is_rooted or shield or prio_obj
			or goal or door_left or run.guard_zone or run.minigame or fight.brawl or run.survive_boss
			or shared.dc_dodger_pending or (target and target~=boss_tgt and fight.elite(target)))
		and hp>=0.40 and add_threat<=limit*0.60 and t>=(shared.dodge_until or 0)
		and fight.volley_target(boss_tgt,true) and boss_attack_safe(hero,boss_tgt,pos,hp,true) then
		local reach=math.max(1,range-(NPC.GetHullRadius(hero) or 24)-8)
		local d=fight.dist(hx,hy,boss_tgt.x,boss_tgt.y)
		local bst=boss_tgt.boss_state or {}
		local prof=boss_tgt.boss_prof or {}
		local hazard=math.max(bst.aura_r or 0,bst.cast_r or 0)
		local avoid=not boss_tgt.ranged and not boss_tgt.caster_boss and (boss_tgt.on_me or boss_tgt.closing)
		local near=avoid and ((NPC.GetAttackRange(boss_tgt.npc) or 150)+(boss_tgt.hull or 48)+122) or 0
		if prof.life_stealer and spot.boss_front_dot(boss_tgt.npc,hx,hy)>0.62 then near=math.max(near,(prof.aoe_r or 460)+95) end
		if d>reach and reach-35>=near and (hazard<=0 or reach>hazard+110)
			and not (prof.cull_hp and hp<prof.cull_hp and reach-35<(prof.cull_r or 450)) then
			local dest,turn=run._dodger.boss_approach(hero,boss_tgt,reach,run.boss_path)
			if dest and clear_line(pos,dest) and walkable(dest.x,dest.y,pos.z,hx,hy,t)
				and spot.point_hazard(dest.x,dest.y,t)<0.8 then
				run.focus,run.boss_path=boss_tgt.npc,turn
				think_log("MOVE","boss_return",string.format("Сближение с боссом d=%.0f reach=%.0f шаг=%.0f",d,reach,(dest-pos):Length2D()),1.2)
				return move(dest.x,dest.y,"approach")
			end
		elseif d<=reach and d>=near and ready and clear_line(pos,Vector(boss_tgt.x,boss_tgt.y,pos.z))
			and start_swing(hero,boss_tgt.npc,t,point,units) then
			run.focus,run.boss_path=boss_tgt.npc,nil
			set_task("boss")
			return true
		end
	end
	if boss_fight_mode and boss_tgt and not ranged and not spot.active and not shared.dc_spotlight_active
		and (spot.finale(boss_tgt) or (resume_hit and hp>=0.55
			and (#units==1 or (not kiting_now and close_melee<=2.5 and (run.frontline or hero_key(hero):gsub("_dc$","")=="dark_seer")))
			and boss_tgt.name and boss_tgt.name:find("_automaton$")
			and (not boss_tgt.boss_state or (not boss_tgt.boss_state.enraged
				and (boss_tgt.boss_state.aura_r or 0)<=0 and (boss_tgt.boss_state.cast_r or 0)<=0))))
		and not NPC.HasState(boss_tgt.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
		and not (evade or pinched or is_tethered or is_rooted or prio_obj or trapped or goal or run.guard_zone)
		and hp>=0.35 and here_haz<0.8 and not shared.dc_dodger_pending
		and boss_attack_safe(hero,boss_tgt,pos,hp,false) then
		local dx,dy = boss_tgt.x-hx,boss_tgt.y-hy
		local d = math.sqrt(dx*dx+dy*dy)
		local reach = range+(boss_tgt.hull or 24)-8
		if d>reach then
			local dest
			if shared.dc_dodger_native_active and run._dodger and run._dodger.boss_approach then
				local turn
				dest,turn=run._dodger.boss_approach(hero,boss_tgt,reach,run.boss_path)
				if turn then run.boss_path=turn end
			else
				local step = math.min(280,d-reach+35)
				dest=Vector(hx+dx*step/d,hy+dy*step/d,pos.z)
			end
			if dest and clear_line(pos,dest) and walkable(dest.x,dest.y,pos.z,hx,hy,t) and spot.point_hazard(dest.x,dest.y,t)<0.8 then
				run.focus = boss_tgt.npc
				return move(dest.x,dest.y,"approach")
			end
			-- A blocked approach is a chance to hit a nearby add without chasing it.
			if ready and target and target~=boss_tgt and not target.decoy
				and fight.dist(hx,hy,target.x,target.y)<=range+(target.hull or 24)-8
				and start_swing(hero,target.npc,t,point,units) then return true end
		elseif clear_line(pos,Vector(boss_tgt.x,boss_tgt.y,pos.z)) then
			run.focus,run.boss_path=boss_tgt.npc,nil
			if not ready then return hold_in_range(hero,t) end
			if start_swing(hero,boss_tgt.npc,t,point,units) then
				set_task("boss")
				return true
			end
		end
	end
	if shield and not evade and not pinched and here_haz < 0.8 then
		set_task("boss")
		run.focus = shield.npc
		local last = run.last_move
		if shield_in then
			if ready then start_swing(hero,shield.npc,t,point) end
			return true
		end
		if not shared.dc_dodger_pending then
			local step=spot.shield_step(hero,pos,shield,range,t)
			if step then return move(step.x,step.y,"approach") end
		end
		if last and last.issued_attack and last.attack_target == shield.npc and t < (last.until_t or 0) then return true end
		local sent, _, redirected = order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, shield.npc)
		run.mv, run.spot, run.last_move, run.swing = nil, nil, nil, nil
		if sent and not redirected then
			run.last_move = {attack_target = shield.npc, issued_attack = true, sent_t = t, pos = Vector(shield.x, shield.y, pos.z), until_t = t + 0.30}
		end
		return true
	end
	-- Boss Pixel Anti-Overlap Strafe:
	-- Reserve clearance to sidestep a boss-centred attack.
	if boss_tgt and not exit_rush and not evade and hp >= 0.30 and not is_tethered
		and not (target and target.prio_destroy)
		and not (run.flee_lock and t < run.flee_lock.t)
		and not is_rooted and not shared.dc_spotlight_active
		and (spot.finale(boss_tgt) or (t - (run.last_orbit_t or 0)) >= 0.25) then
		local hull_h = NPC.GetHullRadius(hero) or 24
		local pixel_r
		if shared.dc_dodger_native_active == true then
			pixel_r = (boss_tgt.hull or 48) + hull_h + 18
		elseif boss_tgt.caster_boss then
			pixel_r = ranged
				and math.max(175, (boss_tgt.hull or 48) + hull_h + 95)
				or ((boss_tgt.hull or 48) + hull_h + 18)
		else
			pixel_r = ranged
				and math.max(245, (boss_tgt.hull or 48) + hull_h + 155)
				or ((boss_tgt.hull or 48) + hull_h + 22)
		end
		local d_boss = fight.dist(hx, hy, boss_tgt.x, boss_tgt.y)
		local finale=spot.finale(boss_tgt) and not spot.active and not shared.dc_dodger_pending
		local escape_radius
		if finale then
			local mass=fight.bex_mass_active(hero)
			if ranged or mass then
				-- The closest bounce lands within 300 of the boss. Keep some
				-- attack range in reserve and avoid restarting a swing mid-step.
				escape_radius=mass and 420 or math.min(420,math.max(130,range-50))
				local trigger=math.min(315,escape_radius-55)
				local gap=run.finale_gap
				if d_boss<trigger then
					run.finale_gap={at=t,npc=boss_tgt.npc}
				elseif gap and gap.npc==boss_tgt.npc and t>=gap.at and t-gap.at<1.10
					and d_boss<escape_radius-25 then
					trigger=escape_radius-25
				else
					run.finale_gap=nil
				end
				pixel_r=math.max(pixel_r,trigger)
			end
		end
		if d_boss < pixel_r then
			if escape_radius and t-(run.last_orbit_t or 0)<0.24 and run.last_move
				and run.last_move.attack==false and NPC.IsRunning(hero) then return true end
			local use_sp = spot.active and spot.best and ui.spotlight and ui.spotlight:Get()
			local base_a
			if d_boss >= 18 then
				base_a = math.atan(hy - boss_tgt.y, hx - boss_tgt.x)
			else
				-- Literally on top of boss center (0,0): pick perpendicular to boss facing
				local dir_s = run.orbit_dir or 1
				local ok_r, rot = pcall(Entity.GetRotation, boss_tgt.npc)
				local fwd = (ok_r and rot and rot.GetForward) and select(2, pcall(rot.GetForward, rot)) or nil
				if fwd and (fwd.x ~= 0 or fwd.y ~= 0) then
					base_a = math.atan(fwd.y, fwd.x) + dir_s * (math.pi * 0.5)
				else
					base_a = dir_s * (math.pi * 0.5)
				end
			end
			local dir_s = run.orbit_dir or 1
			local target_r = escape_radius or ranged and math.min(range * 0.80, pixel_r + 170) or math.max(pixel_r + 32, math.min(range + (boss_tgt.hull or 48) - 20, 165))
			local strafe_offs = {dir_s * 0.65, -dir_s * 0.65, dir_s * 1.15, -dir_s * 1.15, 0, dir_s * 1.65, -dir_s * 1.65, math.pi}
			local sx, sy, best_sc, best_d = nil, nil, math.huge, dir_s
			for _, off in ipairs(strafe_offs) do
				local a = base_a + off
				local cx = boss_tgt.x + math.cos(a) * target_r
				local cy = boss_tgt.y + math.sin(a) * target_r
				local step_d = fight.dist(hx, hy, cx, cy)
				if step_d > 290 then
					local k = 290 / step_d
					cx, cy = hx + (cx - hx) * k, hy + (cy - hy) * k
				end
				if fight.dist(cx, cy, boss_tgt.x, boss_tgt.y) > d_boss + 25
					and walkable(cx, cy, pos.z, hx, hy, t)
					and (not use_sp or spot.point_inside(cx, cy, 35)) then
					local sc = spot_cost(cx, cy, units, (buffer or 0) * 0.5, nil, 0, 0, t)
						+ stuck_cost(hx, hy, cx, cy, t)
						+ (escape_radius and (math.abs(off)*0.45) or ((off * dir_s > 0) and -0.25 or 0.10))
					if sc < best_sc then
						sx, sy, best_sc = cx, cy, sc
						best_d = off >= 0 and 1 or -1
					end
				end
			end
			if sx and sy then
				run.orbit_dir = best_d
				run.last_orbit_t = t
				think_log("MOVE", "boss_pixel_strafe",
					string.format("Дистанция до босса %.0f < %.0f, отхожу к (%.0f,%.0f)",
						d_boss, pixel_r, sx, sy), 1.5)
				return move(sx, sy, "boss")
			end
		end
	end

	-- Priority-Destroy Override (Ice Spire, Nether Ward, Homing Missile, Tidehunter Anchor, Tonic Vessel, Tombstone, Crystal, Egg):
	-- If one is ALREADY in attack range, immediately attack it before doing any boss orbiting —
	-- EXCEPT when surrounded by a lethal creep/zombie pack (`pinched` or low HP + high threat) where breaking out comes first!
	-- When tethered (Tidehunter Dead in the Water = 100 MS + 350u chain), ALWAYS break the 3-hit anchor even during evade/low HP!
	local prio_safe_now = (not evade) and (not pinched) and hp >= 0.28 and not (hp < 0.55 and threatened > limit * 1.4)
	if not exit_rush and target and target.prio_destroy and ready and here_haz < 1.1
		and (prio_safe_now or is_tethered) then
		set_task("boss")
		start_swing(hero,target.npc,t,point,units)
		run.spot, run.mv = nil, nil
		return true
	end
	-- If a critical boss summon/ward/coffin exists OUT OF RANGE (e.g. Lich Ice Spire or solo Cogliacci coffin),
	-- break out of boss-orbit and walk straight into attack range to destroy it NOW!
	local prio_hp_ok = hp >= ((prio_obj and prio_obj.is_coffin and boss_tgt and boss_tgt.caster_boss and threatened == 0) and 0.16 or 0.28)
	local need_chase_prio = prio_obj ~= nil and not (target and target.prio_destroy) and (is_tethered or (not evade and not pinched and prio_hp_ok))

	-- Frontline on all difficulties. Early Axe often has less than the D5
	-- pack EHP requirement. Let healthy melee tanks take normal boss aggro.
	local front, contact
	if boss_fight_mode and boss_tgt and not fight.brawl and not ranged and is_brawler
		and hp >= ((tank or TEAM.roles(hero) == "TANK_AURA" or hero_key(hero) == "axe") and 0.55 or 0.70)
		and not goal and not evade and not pinched and not is_tethered and not is_rooted
		and not need_chase_prio and not (target and target.prio_destroy)
		and not spot.active and not shared.dc_spotlight_active and here_haz < 0.8
		and not (run.flee_lock and t < run.flee_lock.t) and t - (run.revived or -99) >= 3 then
		front, contact = spot.frontline_boss(units, hx, hy, range, t)
		if front and (contact or not trapped) then
			run.front_boss, run.front_until, run.focus = front.npc, t + 0.85, front.npc
			if contact then
				set_task("boss")
				if not ready then return true end
				target = front
			end
		else
			front = nil
		end
	end

	-- Big Top Brawl FFA + Diff 1-2 boss arena: hold the pocket and pump damage while healthy
	local pump = (front and contact) or (fight.brawl and hp >= 0.55)
		or (not front and boss_fight_mode and dcfg.diff <= 2 and hp >= 0.55 and not need_chase_prio)
	local pump_target = target
	if pump_target and pump_target.decoy and boss_tgt then pump_target = boss_tgt end
	if boss_fight_mode and target and target==boss_tgt and not need_chase_prio and not is_tethered
		and not evade and not pinched and here_haz<0.8 and add_threat<=limit*0.75
		and boss_attack_safe(hero,target,pos,hp,ranged) then
		if ready then
			set_task("boss")
			run.spot,run.mv,run.flee_lock=nil,nil,nil
			start_swing(hero,target.npc,t,point,units)
			return true
		end
		return hold_in_range(hero,t)
	end
	if pump and pump_target and not evade and not pinched and here_haz < 1.0 then
		if not front and boss_fight_mode and boss_tgt and not boss_tgt.caster_boss
			and not pump_target.prio_destroy and not is_tethered then
			local d_boss_p = fight.dist(hx, hy, boss_tgt.x, boss_tgt.y)
			local bprof_p = boss_tgt.boss_prof
			local ranged_vs_melee = ranged and not boss_tgt.ranged
			local min_r_p = ranged_vs_melee
				and math.min((bprof_p and bprof_p.ranged_min) or 360, math.max(range - 35, 320))
				or 0
			local boss_in_face = ranged_vs_melee and d_boss_p < min_r_p - 35
			local want_orbit = boss_in_face
				or (not ready and (t - (run.last_orbit_t or 0)) >= 0.75
					and ((ranged_vs_melee and d_boss_p < min_r_p + 25) or (bprof_p and bprof_p.flank_heavy)))
			if want_orbit then
				local ox, oy = spot.boss_orbit_spot(hero, boss_tgt, hx, hy, pos.z, units, buffer, range, ranged, t)
				if ox and oy then
					run.last_orbit_t = t
					return move(ox, oy, "boss")
				end
			end
		end
		set_task(fight.brawl and "arena" or "boss")
		if ready then start_swing(hero,pump_target.npc,t,point,units) end
		run.spot, run.mv = nil, nil
		return true
	end
	run.dbg = string.format("d%d n %d tgt %s near %.0f threat %.1f %s pack %d htk %.1f %s", dcfg.diff, #units,
		target and NPC.GetUnitName(target.npc):gsub("^npc_dota_", "") or "-",
		nearest and fight.dist(hx, hy, nearest.x, nearest.y) or 0, threatened, ready and "R" or "-",
		creep_n, avg_htk, pack_over and "OVER" or (early_stage and "early" or "late"))

	-- how much in reach we put up with before stepping away
	local allow_mul = easy_pack and 1.32
		or (boss_fight_mode and 2.2)
		or (hp >= 0.80 and (goal and (pull or 0) >= 1.4 and 1.65 or 1.25))
		or (hp >= 0.45 and 0.96)
		or 0.82
	if has_sustain and hp >= 0.42 then allow_mul = allow_mul + (ranged and 0.22 or 0.45) end
	if not ranged and hp >= 0.40 then allow_mul = allow_mul + (is_brawler and 0.72 or 0.40) end
	local allowance = limit * allow_mul * bold
	-- just revived: the mode brings us back where we fell, in the same crowd, so get out first
	if t - (run.revived or -99) < 3 or evade then allowance = 0 end

	-- Diff 3+ Boss Combat Loop (archetype-aware):
	--   * Caster bosses (Lich, Pugna, Morphling, Cogliacci, Aghanim): stand & pump maximum DPS, never kite!
	--     Only step out for active close auras (Lich Frost Shield) or ground hazards (Dodger handles projectiles).
	--   * Melee / Hybrid bosses: orb-walk outside aoe_r & enrages, flank frontal cones, attack on every ready clock!
	if not front and boss_fight_mode and dcfg.diff >= 3 and boss_tgt
		and not need_chase_prio and not evade and not pinched
		and (hp >= 0.22 or (boss_tgt.caster_boss and add_threat == 0))
		and not (run.flee_lock and t < run.flee_lock.t)
		and add_threat <= allowance * 1.35 then
		local is_cb = boss_tgt.caster_boss == true
		local bprof = boss_tgt.boss_prof
		local bst = boss_tgt.boss_state
		local aura_r = (bst and bst.aura_r) or 0
		local enraged = (bst and bst.enraged) == true and not boss_tgt.rage_flank
		local d_boss_now = fight.dist(hx, hy, boss_tgt.x, boss_tgt.y)
		if is_cb then
			-- Magic/NO_ATTACK boss: ZERO passive kiting — keep attacking unless inside Frost Shield or hazard!
			local in_aura = ranged and aura_r > 0 and d_boss_now < aura_r + (boss_tgt.hull or 48) + 20
			if ready and pump_target and here_haz < 0.85 and not in_aura then
				set_task("boss")
				start_swing(hero,pump_target.npc,t,point,units)
				run.spot, run.mv = nil, nil
				return true
			end
			if in_aura or here_haz >= 0.8 then
				local ox, oy = spot.boss_orbit_spot(hero, boss_tgt, hx, hy, pos.z, units, buffer, range, ranged, t)
				if ox and oy then
					run.last_orbit_t = t
					return move(ox, oy, "boss")
				end
			end
		else
			local fdot = (bprof and bprof.no_front_pen) and 0 or spot.boss_front_dot(boss_tgt.npc, hx, hy)
			local flank_heavy = (bprof and bprof.flank_heavy) == true
			local d_boss_pred = d_boss_now
			local closing_b = boss_tgt.closing == true
			if ranged and not boss_tgt.ranged and fight.motion then
				local _, _, bvx, bvy = fight.motion(boss_tgt.npc, nil, t)
				d_boss_pred = fight.dist(hx, hy, boss_tgt.x + (bvx or 0) * 0.35, boss_tgt.y + (bvy or 0) * 0.35)
				if d_boss_now > 10 and (((hx - boss_tgt.x) * (bvx or 0) + (hy - boss_tgt.y) * (bvy or 0)) / d_boss_now > 75) then
					closing_b = true
				end
			end
			-- Aggro-aware boss pressure: only enforce full ranged_min/orbiting when the boss is actually
			-- aggroed/closing on US, enraged, or casting a PBAoE/smash — NEVER orbit Tidehunter at 600u while he hits Axe!
			local boss_aggro_me = (boss_tgt.on_me == true) or closing_b or enraged
				or (bst ~= nil and ((bst.cast_r or 0) > 0 or (bst.aura_r or 0) > 0))
			-- Only flank frontal cones for bosses that ACTUALLY have lethal frontal cones (Sven/Lifestealer) within cone range,
			-- or for melee heroes standing directly in front of a melee boss!
			local cone_lim = ((bprof and bprof.aoe_r) or 460) + 95
			local in_front = (not (bprof and bprof.no_front_pen)) and (
				(flank_heavy and fdot > 0.62 and d_boss_now < cone_lim)
				or (not ranged and fdot > 0.65 and d_boss_now < 320)
			)
			local min_shoot_r = 0
			if ranged and bprof and bprof.smash_reach then
				min_shoot_r = math.min(range - 45, bprof.smash_reach + 20)
			elseif ranged and not boss_tgt.ranged then
				if not boss_aggro_me then
					min_shoot_r = math.min(range - 45, (boss_tgt.hull or 48) + 215)
				else
					local pmin = (bprof and bprof.ranged_min) or 330
					if enraged and bst and (bst.extra_r or 0) > pmin then pmin = bst.extra_r end
					local aoe_m = (boss_tgt.aoe_r or 0) > 0 and ((boss_tgt.aoe_r or 0) + (boss_tgt.hull or 48) + 45) or 330
					if enraged and flank_heavy then
						-- Never clamp below enrage_r during Sven God's Strength / Lifestealer Rage!
						min_shoot_r = math.max(pmin, aoe_m, 640)
					else
						min_shoot_r = math.min(math.max(pmin, aoe_m), math.max(range - 20, 320))
					end
				end
			elseif ranged and boss_tgt.boss_style == "hybrid" then
				min_shoot_r = math.min((bprof and bprof.ranged_min) or 450, math.max(range - 25, 340))
			end
			local melee_danger = (not ranged) and (
				(bprof and bprof.cull_hp and hp < bprof.cull_hp and d_boss_now < (bprof.cull_r or 450))
				or (aura_r > 0 and hp < 0.48 and d_boss_now < aura_r + 30)
				or (enraged and flank_heavy and d_boss_now < 540)
			)
			-- Swipe lands in 0.36 s. Sidestep the approaching front before starting another ranged attack.
			local swipe_front = ranged and bprof and bprof.life_stealer and fdot > 0.62
				and math.min(d_boss_now,d_boss_pred) < cone_lim
			local too_close_ranged = swipe_front or ranged and (min_shoot_r > 0)
				and (d_boss_now < min_shoot_r or (closing_b and d_boss_pred < min_shoot_r - 25))
			if ready and pump_target and here_haz < 0.8 and (not too_close_ranged) and (not melee_danger) and (ranged or not in_front) then
				set_task("boss")
				start_swing(hero,pump_target.npc,t,point,units)
				run.spot, run.mv = nil, nil
				return true
			end
			local urgent_step = too_close_ranged or melee_danger or in_front or here_haz >= 0.8
			-- Melee heroes stay glued inside attack range; ranged heroes ONLY orbit between swings when boss is actually
			-- on us / closing / inside range — NEVER orbit sideways at d=680u when we need to step INTO attack range!
			local melee_stay_dps = (not ranged) and (not urgent_step) and (d_boss_now <= range + (boss_tgt.hull or 48) + 25)
			local ranged_hold_or_approach = ranged and (not urgent_step) and (
				(not boss_aggro_me)
				or (d_boss_now > range + 15)
			)
			if not melee_stay_dps and not ranged_hold_or_approach and (urgent_step or (not ready and (t - (run.last_orbit_t or 0)) >= 0.22)) then
				local ox, oy = spot.boss_orbit_spot(hero, boss_tgt, hx, hy, pos.z, units, buffer, range, ranged, t)
				if ox and oy then
					run.last_orbit_t = t
					think_log("MOVE", "orbit:" .. tostring(run.orbit_dir or 1),
						string.format("Орбита босса (Diff %d): d=%.0f/%.0f front=%.2f%s%s -> фланг (%.0f,%.0f)",
							dcfg.diff or 0, d_boss_now, min_shoot_r, fdot or 0,
							boss_aggro_me and " AGGRO" or "", enraged and " ENRAGE" or "", ox, oy), 2.5)
					return move(ox, oy, "boss")
				end
			end
		end
	end
	if not blocked then blocked,walls=ring_terrain(pos,close_u) end
	run.dbg = (run.dbg or "") .. string.format(" allow %.1f shut %d%s%s", allowance, blocked, evade and " EVADE" or "", trapped and " TRAPPED" or "")
	-- No safe lane and no usable phasing. Open a gap by killing a blocker.
	if trapped and not fight.brawl and not NPC.IsStunned(hero) and not (target and target.prio_destroy) then
		local blk,best
		local dmg=math.max(1,(NPC.GetMinDamage(hero) or 0)+(NPC.GetBonusDamage(hero) or 0))
		for _,u in ipairs(close_u) do
			local dist=fight.dist(hx,hy,u.x,u.y)
			if not u.big and dist<=math.min(185,range)+(u.hull or 24) and clear_line(pos,Vector(u.x,u.y,pos.z)) then
				local cost=math.ceil((u.hp or 1000)/dmg)*40+dist
				if not best or cost<best then blk,best=u,cost end
			end
		end
		if blk then
			set_task("cornered")
			run.spot,run.mv,run.flee_lock=nil,nil,nil
			if ready then start_swing(hero,blk.npc,t,point,units) end
			return true
		end
	end

	-- Emergency break-off: at low HP with bodies stacking on top of us, stop trading and leave the
	-- pack NOW — ONLY toward goal when the lane is actually wide-clear & not wall-pinned/mob-walled
	-- (otherwise let breakout / evade find the open gap around fences instead of slamming back into the fence!).
	if hp < 0.35 and goal and (not evade or exit_rush) and blocked < 8
		and (threatened > allowance * 0.62 or blocked >= 5 or adjacent >= 2.3) then
		local bd = fight.dist(hx, hy, goal.x, goal.y)
		if bd > 140 then
			local gvec = Vector(goal.x, goal.y, pos.z)
			local ga = math.atan(goal.y - hy, goal.x - hx)
			if plates.clear_line_wide(pos, gvec, 22) and lane_cost(hx, hy, pos.z, ga, units, exit_rush) < 3.5 then
				run.spot = nil
				set_task(exit_rush and "backstage" or "to_exit")
				move_to(gvec, false)
				shared.kiting_until = t + 0.6
				return true
			end
		end
	end

	local function shoot()
		if not target then return false end
		set_task(goal and "to_exit" or "fight")
		start_swing(hero,target.npc,t,point,units)
		run.spot = nil
		run.mv = nil
		return true
	end

	-- Take one safe ranged swing, then let the existing escape route resume.
	if ready and target and hp>=0.45 and here_haz<0.45 and adjacent<1 and (evade or kiting_now)
		and not (exit_rush or door_left or trapped or shield or shared.dc_dodger_pending or spot.active
			or shared.dc_spotlight_active or run.minigame or boss_tgt or fight.brawl)
		and t>=(shared.dodge_until or 0) and hero_key(hero):gsub("_dc$","")=="arc_warden"
		and not NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_DISARMED)
		and fight.dist(hx,hy,target.x,target.y)<=range-15 and fight.volley_target(target,true)
		and clear_line(pos,Vector(target.x,target.y,pos.z)) and point+face_time(hero,target.npc)<=0.50 then
		return shoot()
	end

	-- Anti-dithering: evade (best_spot, usually one way) and breakout (widest gap, usually the other) used to
	-- alternate every 0.3s and the hero just shuffled in place while the pack hit it. Once a flee direction is
	-- chosen, commit to it for ~0.9s — BUT ranged heroes still orb-walk shoot whenever attack is ready and safe,
	-- and if we get ROOTED or BOXED IN (shut >= 10 / body-blocked), drop flee_lock immediately and FIGHT!
	-- A movement order discards every Gatling stack. Hold between volleys
	-- only with a real follow-up shot and a clear, stable firing position.
	if target and ranged and hp>=0.48 and adjacent==0 and threatened<=allowance
		and not (goal or door_left or run.guard_zone or need_chase_prio or evade or pinched or trapped
			or is_tethered or run.minigame or run.flee_lock or boss_tgt or spot.active
			or shared.dc_dodger_pending or shared.dc_spotlight_active or target.closing)
		and (NPC.HasModifier(hero,"modifier_gyrocopter_flak_cannon")
			or NPC.HasModifier(hero,"modifier_gyrocopter_flak_cannon_dc")
			or fight.has_relic(hero,"gatling_core"))
		and not NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_DISARMED)
		and fight.dist(hx,hy,target.x+(target.vx or 0)*0.28,target.y+(target.vy or 0)*0.28)<=range+(target.hull or 0)
		and spot.point_hazard(hx,hy,t)<0.25 then
		if ready then return shoot() end
		if not NPC.IsRunning(hero) and run.last_shot and t>=run.last_shot and t-run.last_shot<=spa+0.18 then
			set_task("fight")
			run.mv,run.spot=nil,nil
			return true
		end
	end
	if snap and not (goal or door_left or run.guard_zone or need_chase_prio or evade or pinched
		or trapped or is_tethered or run.minigame) and adjacent==0 and threatened<=allowance and here_haz<0.7 then
		if ready then return shoot() end
		-- Не меняем позицию между безопасными выстрелами по одной цели.
		if run.snap_target==target.npc and not NPC.IsRunning(hero) and not run.flee_lock then
			set_task("fight")
			run.mv,run.spot=nil,nil
			return true
		end
	end
	if trapped then run.flee_lock = nil end
	local lk = run.flee_lock
	if lk then
		local lk_boss_safe = true
		if boss_tgt then
			local d_lk_b = fight.dist(lk.x, lk.y, boss_tgt.x, boss_tgt.y)
			if d_lk_b < 380 and d_lk_b < fight.dist(hx, hy, boss_tgt.x, boss_tgt.y) - 40 then
				lk_boss_safe = false
			end
		end
		if lk_boss_safe and t < lk.t and not exit_rush and hp > lk.hp - 0.08 and fight.dist(hx, hy, lk.x, lk.y) > (lk.stop_d or 140)
			and walkable(lk.x, lk.y, pos.z, hx, hy) then
			if ranged and ready and target and here_haz < 0.8 and (
				(adjacent == 0 and hp >= 0.36)
				or (hp >= 0.52 and (t - (run.last_shot or 0)) >= 0.55)
			) then
				return shoot()
			end
			shared.kiting_until = t + 0.4
			run.dbg = (run.dbg or "") .. " commit"
			return move(lk.x, lk.y, lk.tag)
		end
		run.flee_lock = nil
	end
	-- During the countdown, attack from the door or take one bounded melee step.
	if door_left and anchor and not (exit_rush or goal or run.guard_zone or run.survive_boss
		or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending or is_tethered
		or evade or pinched or NPC.IsStunned(hero)) and t>=(shared.dodge_until or 0)
		and hp>=0.40 and spot.point_hazard(hx,hy,t)<0.8 then
		if ready and target and door_left>point+face_time(hero,target.npc)+0.25 then return shoot() end
		if not target and not ranged and not trapped and hp>=0.48 and door_left>2
			and not fight.ship_pending(hero,TAG) and t>=(shared.kiting_until or 0) then
			local enemy,step=door_intercept(hero,pos,anchor,units,door_left,point,t)
			if step then
				run.focus=enemy.npc
				think_log("MOVE","door_intercept",string.format("Перехват у двери: шаг %.0f, до открытия %.1f с",(step-pos):Length2D(),door_left),0.8)
				return move(step.x,step.y,"approach")
			end
		end
	end

	-- Rooted: cannot walk at all — stand and pump auto-attacks immediately!
	if is_rooted and ready and target then
		return shoot()
	end
	-- a pack closing in around us: go through the widest gap while there still is one
	-- Skip mobs busy fighting an ally far outside contact so a tanked pack doesn't trigger false breakout!
	local angles, pack = {}, 0
	for _, u in ipairs(units) do
		local ud_p = fight.dist(hx, hy, u.x, u.y)
		if not u.ranged and ud_p < 650 and not (u.ally_engaged and not u.on_me and ud_p > 280) then
			angles[#angles + 1] = math.atan(u.y - hy, u.x - hx)
			pack = pack + u.threat
		end
	end
	if (not is_rooted) and (not (trapped and ready and target)) and runs and pack > math.max(4, allowance * 2) and #angles >= 3 then
		table.sort(angles)
		local gap, mid = 0, 0
		for i, a in ipairs(angles) do
			local g = (angles[i % #angles + 1] - a) % (2 * math.pi)
			if g > gap then gap, mid = g, a + g / 2 end
		end
		-- less than about 200 degrees free: they're wrapping around
		if gap < math.rad(200) then
			local steer = goal or (anchor and (pull or 0) >= 0.45 and anchor) or nil
			local want = steer and math.atan(steer.y - hy, steer.x - hx)
			local dest_ref = goal_final or goal or anchor
			local d_now = dest_ref and fight.dist(hx, hy, dest_ref.x, dest_ref.y) or 0
			if exit_rush and want and dest_ref then
				-- Gate is OPEN: never break out 180 deg backwards away from the door!
				-- Pick the cleanest forward/flanking angle that still gets us closer to the open exit.
				local best, best_c
				local offs = hp > 0.30 and {0, -0.26, 0.26, -0.54, 0.54, -0.84, 0.84}
					or {0, -0.28, 0.28, -0.58, 0.58, -0.90, 0.90, -1.18, 1.18}
				for _, off in ipairs(offs) do
					local a = want + off
					local x, y = hx + math.cos(a) * 420, hy + math.sin(a) * 420
					local d_new = fight.dist(x, y, dest_ref.x, dest_ref.y)
					if walkable(x, y, pos.z, hx, hy) and (d_new < d_now - 30 or (hp <= 0.30 and d_new <= d_now + 60)) then
						local c = lane_cost(hx, hy, pos.z, a, units, true) + math.abs(off) * 1.9
							+ stuck_cost(hx, hy, x, y) + closed_cost(x, y, pos.z, true)
						if not best_c or c < best_c then best, best_c = {x = x, y = y}, c end
					end
				end
				if best then
					shared.kiting_until = t + 0.35
					run.dbg = run.dbg .. " exit-break"
					return move(best.x, best.y, "backstage")
				end
			else
				local want_w = goal and 1.15 or math.min(2.0, (pull or 0.4) * 0.95)
				local pre_gate_hold = (left ~= nil and left <= 14 and anchor ~= nil and d_now <= 950)
				local best, best_c
				for _, off in ipairs({0, -0.25, 0.25, -0.5, 0.5}) do
					if math.abs(off) < gap / 2 - 0.15 or off == 0 then
						local a = mid + off
						local x, y = hx + math.cos(a) * 450, hy + math.sin(a) * 450
						if walkable(x, y, pos.z, hx, hy) then
							local c = lane_cost(hx, hy, pos.z, a, units) + math.abs(off) + stuck_cost(hx, hy, x, y) + closed_cost(x, y, pos.z)
							if want then c = c + want_w * math.abs(math.atan(math.sin(a - want), math.cos(a - want))) end
							-- Last 14s before gate opens: discourage fleeing far away from the door
							if pre_gate_hold then
								local d_new = fight.dist(x, y, dest_ref.x, dest_ref.y)
								if d_new > 820 then c = c + (d_new - 820) / 140 end
							end
							if not best_c or c < best_c then best, best_c = {x = x, y = y}, c end
						end
					end
				end
				if best then
					shared.kiting_until = t + 0.4
					run.dbg = run.dbg .. string.format(" gap %.0f", math.deg(gap))
					run.flee_lock = {x = best.x, y = best.y, tag = "breakout", t = t + 0.9, hp = hp}
					return move(best.x, best.y, "breakout")
				end
			end
		end
	end

	-- Keep advancing past incidental adds only after all breakout checks.
	if front and not trapped and blocked < 7 then target = nil end

	-- shoot every time the attack is up, kite between shots (orb-walk instead of fleeing with swings=0!)
	-- When TRAPPED (rooted or shut >= 10 / body-blocked), ALWAYS shoot on every ready clock instead of dying with swings=0!
	if not exit_rush then
		if trapped and ready and target then
			return shoot()
		end
		if here_haz < 1.2 then
			if evade then
				if ready and target and (
					(adjacent == 0 and (threatened <= math.max(1.5, limit * 0.25) or (ranged and hp >= 0.38 and here_haz < 0.7)))
					or (ranged and hp >= 0.52 and here_haz < 0.7 and (t - (run.last_shot or 0)) >= 0.55)
				) then return shoot() end
			elseif ready and target and blocked < 9 and (threatened <= allowance or adjacent <= 2.2
				or easy_pack
				or (not ranged and hp >= 0.36 and adjacent < limit * (is_brawler and 1.55 or 1.15))
				or (not ranged and is_brawler and has_sustain and hp >= 0.48 and adjacent < limit * 2.15)
				or (hp >= 0.56 and adjacent < limit * 0.65)
				or (hp > 0.35 and adjacent < limit * (is_brawler and 1.85 or 0.85) and attack_buff_up(hero))) then return shoot() end
		end
	end

	-- between shots, step away from more than we can take; boxed in, fight where we stand
	-- Ranged standoff: if a melee body stands closer than our attack range, step out to the berth
	-- instead of plinking at point-blank (unless standing safely inside Magnetic Field / Flak at high HP with nobody adjacent!).
	local hug = false
	if ranged and not (attack_buff_up(hero) and adjacent == 0 and hp >= 0.48) then
		local reach_cap = range - (NPC.GetHullRadius(hero) or 24) - 150
		for _, u in ipairs(units) do
			if not u.ranged then
				local ud_h = fight.dist(hx, hy, u.x, u.y)
				if ud_h < reach_cap and (u.on_me or ud_h < (u.reach or 150) + 45) then hug = true break end
			end
		end
	end
	if hug and buffer then buffer = buffer + 80 end
	-- A lone small mob at high HP should not ping-pong us out of the pack: widen the allowance 1.5x.
	if #units == 1 and not units[1].big and not units[1].hero then allowance = allowance * 1.5 end
	if threatened > allowance then
		-- the dodger lets small spray through while we back off from a pack
		shared.kiting_until = t + 0.4
	end
	local near_d_ret = nearest and fight.dist(hx, hy, nearest.x, nearest.y) or math.huge
	local safe_far_low = (not evade) and (not pinched) and (not exit_rush) and adjacent == 0 and here_haz < 0.8 and hp < 0.35 and near_d_ret > 520
	if not is_rooted and (not safe_far_low) and (threatened > allowance or (ranged and blocked >= 7 and threatened > 0) or (hug and threatened >= 1.2 and not exit_rush) or (not exit_rush and here_haz >= 0.8)) then
		-- Never pull toward `boss_anchor` while retreating at low HP (<35%): opposing spot_cost vs boss_anchor
		-- created a ±170u pendulum oscillation at ~750u from the boss next to arena trees/walls!
		local boss_anchor = (boss_fight_mode and boss_tgt and hp >= 0.35 and not goal and not anchor) and Vector(boss_tgt.x, boss_tgt.y, pos.z) or nil
		local eff_goal = goal or anchor or boss_anchor
		local eff_pull = goal and pull or (anchor and pull or (boss_anchor and (hp >= 0.45 and 0.65 or 0.30) or 0.04))
		local x, y, here_c, best_c, mx, my = best_spot(hx, hy, pos.z, units, buffer, eff_goal, eff_pull)
		local hug_need = (here_haz >= 0.8 and 0.20) or ((hug and not evade) and 0.18 or nil)
		local base_need = evade and 0.25 or (pinched and 0.24 or (easy_pack and 0.85 or ((hp < 0.35 and adjacent == 0) and 0.70 or 0.45)))
		if here_c - best_c > (hug_need or base_need) then
			-- Never let kite/evade walk backwards AWAY from the next A* waypoint around a house wall or open exit!
			-- Use `goal` (A* waypoint AROUND walls) FIRST rather than `goal_final` (Euclidean straight through houses!).
			local retreat_from_exit = false
			local dest = exit_rush and (goal_final or goal) or (goal or goal_final or anchor)
			local pinned_low = (not exit_rush) and (blocked >= 6 or hp < 0.32)
			local guard_exit = (not pinned_low) and dest ~= nil and (
				(goal ~= nil and (exit_rush or (left ~= nil and left <= 18 and hp >= 0.20) or (corridor_push and easy_pack and hp >= 0.62)))
				or (goal == nil and left ~= nil and left <= 12 and hp >= 0.30)
			)
			if guard_exit then
				local d_now = fight.dist(hx, hy, dest.x, dest.y)
				local d_new = fight.dist(x, y, dest.x, dest.y)
				-- Gate is open: ANY retreat step that does not strictly close on the door is rejected (was +40 tolerance)
				local pad_d = exit_rush and -25 or 65
				if d_new > d_now + pad_d and (hp > 0.08 or d_now < 2200) then
					retreat_from_exit = true
				end
			end
			-- During a boss fight, never kite/drift far away from the boss (> 860u or range+420u) unless critically low HP (<25%)
			if not retreat_from_exit and boss_anchor and hp >= 0.25 then
				local max_boss_r = math.max(range + 420, 860)
				local d_b_now = fight.dist(hx, hy, boss_anchor.x, boss_anchor.y)
				local d_b_new = fight.dist(x, y, boss_anchor.x, boss_anchor.y)
				if d_b_new > max_boss_r and d_b_new > d_b_now + 60 then
					retreat_from_exit = true
				end
			end
			-- Melee DPS leash: when healthy (>= 36% HP, not evading/pinched, no ground hazard), never kite far outside
			-- attack range and stop dealing damage! Also never kite backwards away from enemies when nothing is adjacent yet!
			if not retreat_from_exit and not ranged and not evade and not exit_rush and hp >= 0.36 and here_haz < 0.8 and (not pinched or adjacent == 0) then
				local ref_u = target or nearest
				if ref_u then
					local melee_leash = range + (ref_u.hull or 24) + 85
					local d_u_now = fight.dist(hx, hy, ref_u.x, ref_u.y)
					local d_u_new = fight.dist(x, y, ref_u.x, ref_u.y)
					if (d_u_new > melee_leash and d_u_new > d_u_now + 45) or (adjacent == 0 and d_u_new > d_u_now + 40) then
						retreat_from_exit = true
					end
				end
			end
			if not retreat_from_exit then
				if evade and not trapped then run.flee_lock = {x = x, y = y, tag = "evade", t = t + 0.9, hp = hp}
				elseif hp<=0.22 and not (trapped or exit_rush) then
					run.flee_lock={x=x,y=y,tag="retreat",t=t+0.44,hp=0,stop_d=105}
				end
				return move(x, y, evade and "evade" or hp < 0.4 and "retreat" or "kite")
			end
		end
		-- Anti-stall: never freeze in place when evade/kite rejected best_spot by a hair while mobs are closing in!
		if (not trapped or not ready or not target) and (evade or (ranged and threatened > allowance)) and mx and not exit_rush
			and (blocked >= 6 or hp < 0.36 or (ranged and not ready) or not (goal and left ~= nil and left <= 18 and hp >= 0.20)) then
			if evade and not trapped then run.flee_lock = {x = mx, y = my, tag = "evade", t = t + 0.55, hp = hp} end
			return move(mx, my, evade and "evade" or "kite")
		end
	end
	if not exit_rush and ready and target then return shoot() end

	-- Gate open — or we are standing by the barrier with the door inside arm's reach:
	-- walk INTO it. No dithering micro-moves at the threshold (user report: stood oscillating at the door).
	local dest_commit = goal_final or goal
	local d_commit = dest_commit and fight.dist(hx, hy, dest_commit.x, dest_commit.y) or math.huge
	if goal and hp >= 0.30 and not evade and (exit_rush or d_commit <= 950) then
		walk_to(goal_final or goal, false)
		return true
	end
	-- on the way out / pushing through a corridor with obstacles
	if goal then
		local dest_goal = goal_final or goal
		-- Finish any active wall/fence detour cleanly instead of letting best_spot pull us back into the wall!
		if not evade and run.walk_detour and t < run.walk_detour.until_t and (dest_goal - pos):Length2D() > 140 then
			set_task("to_exit")
			walk_to(dest_goal, false)
			return true
		end
		local gs = run.goal_stuck
		if not gs or fight.dist(hx, hy, gs.x, gs.y) > 85 or t < (shared.dodge_until or 0) + 0.5 then
			run.goal_stuck = {x = hx, y = hy, t = t, tries = 0}
			gs = run.goal_stuck
		elseif t - gs.t > 2.2 and not NPC.IsStunned(hero) and (dest_goal - pos):Length2D() > 260 then
			gs.x, gs.y, gs.t, gs.tries = hx, hy, t, (gs.tries or 0) + 1
			run.path, run.last_move, run.spot = nil, nil, nil
			-- body-blocked in a narrow lane: clear the closest visible enemy right in front of us
			local blocker, bd
			for _, u in ipairs(units) do
				local ud = fight.dist(hx, hy, u.x, u.y)
				if ud < 200 and u.visible ~= false and clear_line(pos, Vector(u.x, u.y, pos.z)) and (not bd or ud < bd) then
					blocker, bd = u, ud
				end
			end
			if blocker then
				set_task(blocked >= 9 and "cornered" or "to_exit")
				if ready then
					start_swing(hero,blocker.npc,t,point,units)
				end
				return true
			end
			if gs.tries >= 2 then
				local base_a = math.atan(goal.y - hy, goal.x - hx)
				local sign = (gs.tries % 2 == 0) and 1 or -1
				local detour_pt = nil
				for _, off in ipairs({sign * 1.2, -sign * 1.2, sign * 1.8}) do
					local sx, sy = hx + math.cos(base_a + off) * 260, hy + math.sin(base_a + off) * 260
					if walkable(sx, sy, pos.z, hx, hy) then
						detour_pt = plates.nudge_center(Vector(sx, sy, pos.z))
						break
					end
				end
				detour_pt = detour_pt or pick_skirt_detour(pos, dest_goal, sign)
				if detour_pt then
					detour_pt = plates.nudge_center(detour_pt)
					run.walk_detour = {goal = dest_goal, pt = detour_pt, side = sign, until_t = t + 1.9, chk_x = pos.x, chk_y = pos.y, chk_t = t}
					log("corridor unstuck sidestep", gs.tries)
					return move(detour_pt.x, detour_pt.y, "to_exit")
				end
			end
			set_task("to_exit")
			walk_to(dest_goal, true)
			return true
		end
		-- When not under real combat pressure, follow the smooth tree/house-aware A* route directly instead of
		-- letting best_spot yank the hero 340..520u sideways into house walls or dead ends every other tick.
		if not evade and threatened <= allowance * 0.90 and (hp > 0.25 or (pull or 0) >= 1.5) and (dest_goal - pos):Length2D() > 140 then
			set_task("to_exit")
			walk_to(dest_goal, target == nil and #units > 0 and (pull or 0) < 1.8)
			return true
		end
		local x, y, here_c, best_c, mx, my = best_spot(hx, hy, pos.z, units, buffer or 0, goal, pull)
		-- Follow A* waypoint `goal` around house walls (NOT straight Euclidean `goal_final` through buildings!)
		local dest_keep = goal or goal_final
		local d_keep_now = fight.dist(hx, hy, dest_keep.x, dest_keep.y)
		local d_keep_new = fight.dist(x, y, dest_keep.x, dest_keep.y)
		if here_c - best_c > 0.30 and d_keep_new <= d_keep_now + 65 then return move(x, y, evade and "evade" or "to_exit") end
		-- Never freeze in a tight corridor when local rings are hedged by walls/mobs: follow A* instead
		if not evade and (hp > 0.25 or (pull or 0) >= 1.5) and (dest_goal - pos):Length2D() > 140 then
			set_task("to_exit")
			walk_to(dest_goal, target == nil and #units > 0 and (pull or 0) < 1.8)
			return true
		end
		if evade and mx then return move(mx, my, "evade") end
		return true
	end

	-- close in to just inside range: skip unreachable grandstand/behind-fence units when arena targets exist,
	-- prefer enemies in our own lane (clear_line), prioritize the boss during DefeatBoss
	local is_boss_stage = wants("DefeatBoss") or (not is_survive_wave and real_boss_live)
	local chase_pool = spot.filter_reachable(pos, units, t)
	local best_u, best_score
	for _, u in ipairs(chase_pool) do
		local ud = fight.dist(hx, hy, u.x, u.y)
		local same_lane = u.los_me or ud <= 160 or clear_line(pos, Vector(u.x, u.y, pos.z))
		-- Strongly prefer enemies on our side of house/corridor walls (+1500 penalty to targets behind buildings!)
		local sc = ud + (same_lane and 0 or 1500)
		-- Teammate-revival coffin / spawn box: deprioritize hard.
		if u.decoy then sc = sc + 2600 end
		-- Critical destructible boss objects (Ice Spire, Nether Ward, Homing Missile, Anchor, Tonic Vessel, Tombstone, Crystal, Egg):
		-- ALWAYS walk straight into range and destroy them BEFORE resuming boss DPS!
		if u.prio_destroy and ud <= 2100 then
			sc = sc - 2800 - math.max(0, u.prio_destroy - 1100)
		elseif is_boss_stage and u.big and spot.is_boss_unit(u.name, u.npc) then
			sc = sc - (same_lane and 1600 or 900)
		elseif is_boss_stage and u.big and same_lane then
			sc = sc - 550
		end
		if u.ranged and not u.prio_destroy and ud < 1000 and same_lane then sc = sc - 250 end
		if anchor and not u.ranged then
			sc = sc + 0.8 * math.max(0, fight.dist(anchor.x, anchor.y, u.x, u.y) - 900)
		end
		if not best_u or sc < best_score then best_u, best_score = u, sc end
	end
	nearest = front or best_u or nearest
	-- Stay aggressive on bosses & priority-destroy summons (even at low HP when boss is busy on a tank & nothing hugs us!)
	local boss_free_poke = is_boss_stage and ranged and adjacent == 0 and boss_tgt ~= nil
		and (not boss_tgt.on_me) and (not boss_tgt.closing) and not (boss_tgt.boss_state and boss_tgt.boss_state.enraged)
	-- Stay aggressive on bosses & priority-destroy summons:
	--   * Caster bosses (Cogliacci, Lich, Pugna, Morphling, Aghanim) have NO melee attack: standing 600u away at 13% HP
	--     gives zero safety while causing a permanent AFK freeze with 0 DPS & 0 lifesteal! Always grab a nearby heal cube
	--     first if <28% HP, otherwise walk straight in and keep attacking!
	if not target and nearest and hp < 0.28 and threatened == 0 and not evade and is_boss_stage then
		local hdrop_b, hinfo_b = nearest_pickup(hero, 1800, {fast = true, safe_only = true, heal_priority = true, heal_only = true, hp_thresh = 0.62, include_physical = true})
		if hdrop_b and hinfo_b and ((not spot.active) or spot.point_inside(hinfo_b.pos.x, hinfo_b.pos.y, 44)) then
			if plates.approach_pickup(hero, hdrop_b, hinfo_b, 3.2) then
				return true
			end
		end
	end
	local safe_caster_boss = nearest ~= nil and nearest.caster_boss == true and threatened == 0 and here_haz < 0.8
	local min_chase_hp = safe_caster_boss and 0.0 or (boss_free_poke and 0.12)
		or ((threatened == 0 and (ranged or is_boss_stage)) and (ranged and 0.14 or (has_sustain and 0.14 or 0.20)))
		or (is_boss_stage and not run.survive_boss and 0.28 or 0.40)
	if (not target or need_chase_prio) and nearest and hp >= min_chase_hp and not evade and not exit_rush then
		-- No safe approach found above. Do not start a blind chase out of the light.
		if shared.dc_dodger_native_active and shared.dc_spotlight_active then
			set_task("spotlight_in")
			return true
		end
		-- Never walk outside an active Puppet King spotlight safe circle — instead hug the nearest safe edge toward the boss!
		if spot.active and not spot.point_inside(nearest.x, nearest.y, 44) then
			if spot.best then
				local edge = spot.safe_point_in(spot.best, nearest.x, nearest.y, pos.z, t)
				if edge and (edge - pos):Length2D() > 52 then
					return move(edge.x, edge.y, "spotlight_in")
				end
			end
			set_task("spotlight_in")
			return true
		end
		local d = fight.dist(hx, hy, nearest.x, nearest.y)
		local stop = math.max(0, range + (nearest.hull or 24) - (front and 45 or 85))
		if ranged and boss_fight_mode and nearest.boss_prof and nearest.boss_prof.style=="melee" then
			local st=nearest.boss_state
			stop=range+(nearest.hull or 48)-32
			if nearest.rage_flank then stop=math.max(stop,402) end
			if st and st.enraged and not nearest.rage_flank and (st.extra_r or 0)>stop then
				-- Do not walk back into a fast frontal Swipe between retreats.
				stop=st.extra_r+15
				if d<=stop+30 and d>=st.extra_r then return hold_in_range(hero,t) end
			end
		end
		local nvec = Vector(nearest.x, nearest.y, nearest.z or pos.z)
		if d > stop + 30 or (ranged and not target and d>stop and d>range+(nearest.hull or 24)) then
			local f = (d - stop) / d
			local tx, ty = hx + (nearest.x - hx) * f, hy + (nearest.y - hy) * f
			-- Never backtrack away from an exit staging anchor in the final seconds before the gate opens
			if anchor and (pull or 0) >= 0.9 then
				local cur_ad = fight.dist(hx, hy, anchor.x, anchor.y)
				local dst_ad = fight.dist(tx, ty, anchor.x, anchor.y)
				if door_left or (dst_ad > cur_ad + 45 and ((pull or 0) >= 1.15 or dst_ad > 420)) then
					if cur_ad > 220 then
						set_task("to_exit")
						walk_to(anchor, false)
					else
						set_task("hold")
					end
					return true
				end
			end
			local dest = Vector(tx, ty, nearest.z or pos.z)
			if spot.active and not spot.point_inside(tx, ty, 44) then
				if spot.best then
					local edge = spot.safe_point_in(spot.best, nearest.x, nearest.y, pos.z, t)
					if edge and (edge - pos):Length2D() > 52 then
						return move(edge.x, edge.y, "spotlight_in")
					end
				end
				set_task("spotlight_in")
				return true
			end
			if not target and not is_boss_stage and not need_chase_prio and not spot.active
				and not door_left and (pull or 0)<0.9 and d>range+100 then
				local lane=plates.approach_lane(hero,pos,nvec,anchor,t)
				if lane then
					set_task("approach","detour")
					move_to(lane,false)
					return true
				end
			else
				run.approach_watch=nil
			end
			if run.walk_detour and t < run.walk_detour.until_t then
				set_task("approach")
				walk_to(nvec, false)
				return true
			end
			local dir_blocked = false
			if run.stuck_dirs then
				local ga = math.atan(ty - hy, tx - hx)
				for _, sd in ipairs(run.stuck_dirs) do
					if t < sd.until_t and math.abs(math.atan(math.sin(ga - sd.a), math.cos(ga - sd.a))) < 0.72 then
						dir_blocked = true
						break
					end
				end
			end
			if stalled(pos, nvec, 3.0) then
				if #units > 1 then
					spot.mark_bad_target(nearest.npc, t, 8)
					return true
				end
				if dir_blocked then
					-- Blocked by a building/wall: skirt around it via walk_to instead of slamming straight through
					set_task("approach")
					walk_to(nvec, false)
					return true
				end
				-- Single enemy across a narrow slanted bridge: let engine pathfinder route directly
				run.walk_direct = {goal = nvec, until_t = t + 4.0}
				run.progress = nil
				set_task("approach")
				move_to(nvec, true)
				return true
			end
			if dir_blocked or not nearest.los_me or not plates.clear_line_wide(pos, dest, 22) then
				-- Enemy is behind a building / around a corner / across a bridge: ALWAYS route via A* instead of slamming into the wall!
				-- If on a Survive/corridor map with an exit anchor and the enemy is behind a wall FARTHER from the exit than us, advance along the corridor instead!
				if anchor and not is_boss_stage and not need_chase_prio and not nearest.los_me
					and fight.dist(nearest.x, nearest.y, anchor.x, anchor.y) > fight.dist(hx, hy, anchor.x, anchor.y) + 120 then
					set_task("to_exit")
					walk_to(anchor, false)
					return true
				end
				set_task("approach")
				walk_to(nvec, false)
				return true
			end
			return move(tx, ty, "approach")
		elseif d <= range + (nearest.hull or 24) + 55 and nearest.visible ~= false and ready then
			-- Close on a narrow bridge where strict clear_line missed: attack directly instead of freezing
			set_task("fight")
			start_swing(hero,nearest.npc,t,point,units)
			return true
		end
	elseif not target and nearest and (threatened == 0 or safe_far_low) and hp < min_chase_hp and not evade then
		-- Low-HP safety fallback (fixes 15s AFK freeze on Cogliacci at 3..14% HP when boss is ~2000u away!):
		-- 1) First rush any safe nearby healing cube / HP orb / bonus life (respecting active spotlight!)
		local hdrop, hinfo = nearest_pickup(hero, 2600, {fast = true, safe_only = true, heal_priority = true, heal_only = true, hp_thresh = 0.62, include_physical = true, safe_route = true})
		if hdrop and hinfo and ((not spot.active) or spot.point_inside(hinfo.pos.x, hinfo.pos.y, 44)) then
			if plates.approach_pickup(hero, hdrop, hinfo, 3.2) then
				return true
			end
		end
		-- 2) If boss/enemy is way out of reach (> range + 260), hover closer at safe spell-cast orbit distance
		--    so we keep casting wards/spells/lifesteal instead of idling near the arena wall.
		if not is_boss_stage and not exit_rush and not is_rooted and not is_tethered
			and not goal and wants("Survive") and not wants("DefeatBoss") then
			local dest=scope.recover_wave(hero,units,pos,nearest,t,hp)
			if dest then
				run.flee_lock=nil
				return move(dest.x,dest.y,"reposition")
			end
			set_task("hold","recover")
			return true
		end
		if is_boss_stage then
			if shared.dc_dodger_native_active and shared.dc_spotlight_active then
				set_task("spotlight_in")
				return true
			end
			local d = fight.dist(hx, hy, nearest.x, nearest.y)
			local orbit = ranged and math.min(920, range + 220) or 560
			if d > orbit + 140 then
				local f = (d - orbit) / d
				local tx, ty = hx + (nearest.x - hx) * f, hy + (nearest.y - hy) * f
				if spot.active and not spot.point_inside(tx, ty, 44) then
					if spot.best then
						local edge = spot.safe_point_in(spot.best, nearest.x, nearest.y, pos.z, t)
						if edge and (edge - pos):Length2D() > 52 then
							return move(edge.x, edge.y, "spotlight_in")
						end
					end
					set_task("spotlight_in")
					return true
				end
				if clear_line(pos, Vector(tx, ty, pos.z)) then
					return move(tx, ty, "reposition")
				end
				set_task("reposition")
				walk_to(Vector(tx, ty, nearest.z or pos.z), false)
				return true
			end
		end
	end
	return true
end
--#endregion

local IMMEDIATE, NO_TARGET = 2048, 4
local function has_flag(flags, bit) return math.floor(flags / bit) % 2 == 1 end

-- A spell switched off on the Combo page is off for autoplay as well (bug #8: Sniper's
-- Assassinate kept auto-firing with the combo toggle and kill-stealer turned off).
local function spell_user_enabled(ab)
	local name = Ability.GetName(ab)
	if not name then return true end
	local key,default=fight.spell_setting(name)
    local ok,v=pcall(Config.ReadInt,"dc_combo",key,default)
    if not ok or v==nil then return default==1 end
    return v~=0
end
scope.spell_user_enabled = spell_user_enabled

local function combat_spell_enabled(ab)
	local dd=run._dodger
	local name=Ability.GetName(ab) or ""
	if run._is_snapfire and (name:find("snapfire_mortimer_kisses",1,true)
		or name:find("snapfire_firesnap_cookie",1,true) or name:find("snapfire_scatterblast",1,true)) then
		local hero=Heroes.GetLocal()
		if hero and (NPC.HasModifier(hero,"modifier_item_satanic_unholy")
			or (run.satanic_t and now()-run.satanic_t<0.45)) then return false end
	end
	if (spot.active or shared.dc_spotlight_active or (dd and dd.light_until and now()<dd.light_until))
		and name:find("snapfire_mortimer_kisses",1,true) then return false end
	if dd and dd.running and dd.cookie_guard and now()<dd.cookie_guard
		and name:find("snapfire_firesnap_cookie",1,true) then return false end
	return spell_user_enabled(ab)
end

-- A second order in the same frame can cancel a summon before the server sees it.
-- Freezing Field can keep a native channel flag on Scepter. With Arctic
-- Coat MOVE controls the field and the regular attack mover cannot run.
-- Use only stationary, in-range actions. All emergencies go through D first.
function scope.cm_cycle_stop(hero,t)
	local cycle=run.cm_cycle
	if not cycle then return false end
	if not Entity.IsAlive(hero) then run.cm_cycle=nil; return false end
	if fight.cm_field_active(hero) and not run.in_airlock and not run.minigame and not run.backstage_since then return false end
	run.cm_cycle=nil
	-- Only dismount a ride initiated by this script.
	if cycle.auto and (cycle.seen or t-cycle.start<0.7) and fight.cm_riding(hero) and t-cycle.start<13 and not run.minigame and not shared.dc_dodger_pending then
		return order(ORDER.DOTA_UNIT_ORDER_STOP)~=false
	end
	return false
end

function scope.cm_cycle_step(hero,p,t)
	local riding=fight.cm_riding(hero)
	local state=run.cm_cycle
	if not riding and not state and (not ui.items:Get() or not fight.cm_cycle_ready(hero)) then return false end
	if not state or t<state.start or t-state.start>13 then
		state={start=t,auto=false}
		run.cm_cycle=state
	end
	if not riding and (state.auto or state.seen) then
		if state.seen or t-(state.mount or state.start)>0.7 then state.auto=false; state.seen=true end
		return false
	end
	if state.next and t<state.next then return false end
	state.next=t+0.16
	if riding then state.seen=true end
	if hp_frac(hero)<0.40 or run.backstage_since or run.in_airlock or run.minigame or scope.backstage_open()
		or shared.dc_dodger_pending or shared.dc_spotlight_active or t<(shared.dodge_until or 0) then return false end
	local units=fight.enemies(hero,p,1550)
	local function safe(x,y)
		local dest=Vector(x,y,p.z)
		if not GridNav.IsTraversable(dest) or not clear_line(p,dest) then return false end
		if shared.danger_at then
			for i=1,3 do
				if (shared.danger_at(p.x+(x-p.x)*i/3,p.y+(y-p.y)*i/3) or 0)>0 then return false end
			end
		end
		return true
	end
	local c=fight.cm_course(hero,p,units,t,state.last,safe)
	if not c then return false end
	if not riding then
		if not ui.items:Get() or not fight.cm_mount(hero,TAG) then return false end
		state.auto,state.next,state.mount=true,t+0.055,t
		think_log("ITEM","cm_cycle_start","Freezing Field + Unicycle",0.5)
		return true
	end
	if state.last and t-state.last.t<0.30 and state.last.ux*c.ux+state.last.uy*c.uy>0.95 then return false end
	local sent,actual,redirected=order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,Vector(c.x,c.y,p.z))
	if sent and not redirected then
		state.last=c
		fight.cm_driven(c)
		think_log("BRAIN","cm_cycle","Unicycle + Field hits="..c.hits,0.65)
	end
	return sent
end

function scope.cm_field_step(hero,t)
	if not ui.fight:Get() or run.in_airlock or run.dialog or run.interaction or run.minigame
		or run.backstage_since or shared.dc_spotlight_active or shared.dc_dodger_pending
		or not Entity.IsAlive(hero) or scope.ext.control_locked(hero)
		or not fight.cm_field_actions(hero,t) then return false end
	local fixed=fight.cm_field_steers(hero)
	local riding=fight.cm_riding(hero)
	if not fixed and not riding and not run.cm_cycle and not NPC.IsChannellingAbility(hero)
		and not (ui.items:Get() and fight.has_relic(hero,"unicycle")) then return false end
	if t<(run.next_order or 0) or (run.cm_action_at and t<run.cm_action_at and t>=run.cm_action_at-0.09) then return true end
	run.cm_action_at=t+0.055
	local p=Entity.GetAbsOrigin(hero)
	if shared.danger_at and (shared.danger_at(p.x,p.y) or 0)>0 then return false end
	local reach=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
	local swinging,ready=attack_clock(hero,t,p.x,p.y,reach,attack_interval(hero))
	if swinging then return true end
	if scope.cm_cycle_step(hero,p,t) then return true end
	if not fixed and not riding and not NPC.IsChannellingAbility(hero) then return false end
	local units=fight.enemies(hero,p,math.max(1300,reach+90))
	local ctx=fight.engagement(hero,units,run.focus,TAG)
	ctx.caster,ctx.no_dash,ctx.danger_fn=true,fixed or riding,shared.danger_at
	local fired,cp
	if not NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_SILENCED) then
		if #units>0 then fired,cp=fight.hero_brain_step(hero,ctx,combat_spell_enabled)
		else
			fired,cp=fight.cm_rescue(hero,ctx,combat_spell_enabled)
			if not fired then fired,cp=fight.cm_mana(hero,ctx,combat_spell_enabled) end
		end
	end
	if fired then
		run.last_move,run.next_order=nil,t+(cp or 0)+0.085
		fight.cm_hold_steer(run.next_order)
		scope.ext.pt_on_cast(hero,cp or 0)
		think_log("BRAIN","cm_field:"..(ctx.cast_name or ""), "Freezing Field + "..(ctx.cast_name or "spell")..(ctx.aim_log or ""),0.25)
		return true
	end
	if ready and not NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_DISARMED) then
		local target=spot.elite_finish(hero,units,p,reach) or target_in_range(hero,units,p.x,p.y,reach,p.z)
		if target and target.npc and Entity.IsAlive(target.npc) and (target.hp or 1)>0
			and fight.dist(p.x,p.y,target.x,target.y)<=reach+(target.hull or 0)
			and start_swing(hero,target.npc,t,attack_point(hero),units,false,true) then
			if run.swing then fight.cm_hold_steer(run.swing.release) end
			think_log("BRAIN","cm_field_shot","Freezing Field + attack "..(target.name or "?"),0.35)
			return true
		end
	end
	return fixed or riding
end

-- The exit route owns movement even when surrounded. Only use brief CC
-- from the current position, then carry on towards the same path bend.
function scope.sb_exit_cover(hero,pos,goal,t)
	if fight.spell_silenced(hero) then return false end
	if shared.dc_dodger_pending or shared.dc_spotlight_active or scope.hero_restricted(hero)
		or fight.busy(hero) or t<(run.next_order or 0) or (run.sb_check and t>=run.sb_check and t-run.sb_check<0.14)
		or (run.sb_exit_cast and t<run.sb_exit_cast and t>=run.sb_exit_cast-0.5) then return false end
	run.sb_check=t
	local units=fight.enemies(hero,pos,2380)
	local ctx=fight.engagement(hero,units,nil,TAG)
	ctx.danger_fn,ctx.exit_rush,ctx.kiting,ctx.max_cast_point=shared.danger_at,true,true,0.15
	local function route(x,y)
		local p=Vector(x,y,pos.z)
		return clear_line(pos,p) and plates.clear_line_wide(pos,p,20)
	end
	local cast,cp=fight.sb_exit(hero,ctx,goal,combat_spell_enabled,route)
	if not cast then return false end
	scope.ext.pt_on_cast(hero,cp or 0)
	run.sb_exit_cast=t+(cp or 0)+0.13
	run.next_order,run.last_move,run.path=run.sb_exit_cast,nil,nil
	think_log("BRAIN","sb_exit","Exit + "..(ctx.cast_name or "spell")..(ctx.aim_log or ""),0.1)
	return true
end

local function cm_exit_guard(hero,p,delay)
	local dd=run._dodger
	return not (shared.dc_dodger_native_active and dd) or dd.cm_exit_path(hero,p,nil,delay)
end

local function cm_exit_safe(hero,p,dest,delay)
	if not plates.clear_line_wide(p,dest,math.max(18,(NPC.GetHullRadius(hero) or 24)-2))
		or not GridNav.IsTraversable(dest) then return false end
	if World and World.GetGroundZ then
		local z=World.GetGroundZ(dest.x,dest.y)
		if z and math.abs(z-p.z)>64 then return false end
	end
	if shared.danger_at and (shared.danger_at(dest.x,dest.y) or 0)>0.05 then return false end
	local dd=run._dodger
	return not (shared.dc_dodger_native_active and dd) or dd.cm_exit_path(hero,p,dest,delay)
end

function scope.techies_depart(hero,goal,t,roshan)
	if not run._is_techies or not ui.fight:Get() or not goal or not Entity.IsAlive(hero)
		or run.in_airlock or run.minigame or run.guard_zone or run.dialog or run.interaction or fight.brawl
		or shared.dc_dodger_pending or shared.dc_spotlight_active or spot.active or t<(shared.dodge_until or 0)
		or t<(run.manual_until or 0) or t<(run.hazard_hold or 0) or t<(run.next_order or 0)
		or scope.hero_restricted(hero) or fight.spell_silenced(hero) or fight.busy(hero)
		or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_ROOTED)
		or (Enum.ModifierState.MODIFIER_STATE_TETHERED and NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_TETHERED)) then return false end
	local function safe(pos,dest,eta,prep)
		if roshan and ((pos-roshan):Length2D()<950 or (dest-roshan):Length2D()<900
			or ((pos+dest)*0.5-roshan):Length2D()<800) then return false end
		if shared.danger_at and (shared.danger_at(pos.x,pos.y) or 0)>0.05 then return false end
		return cm_exit_guard(hero,pos,prep) and cm_exit_safe(hero,pos,dest,eta)
			and spot.landing_safe(hero,dest.x,dest.y,eta,false)
	end
	local eta,gain,cp=fight.techies_depart(hero,goal,t,TAG,combat_spell_enabled,safe)
	if not eta then return false end
	run.next_order,run.last_move,run.swing=t+0.12,nil,nil
	run.walk_direct,run.walk_detour,run.path,run.nav_stick=nil,nil,nil,nil
	scope.ext.pt_on_cast(hero,cp)
	think_log("MOVE","techies_exit",string.format("Blast Off к выходу, полёт с подготовкой %.2f с, выигрыш %.2f с",eta,gain),0.2)
	return true
end

function scope.cm_depart(hero,goal,t,distance,slack,rush,cross,roshan,units,wait_gate)
	if not (run._is_cm and ui.fight:Get() and goal and Entity.IsAlive(hero)) or run.in_airlock
		or run.minigame or run.guard_zone or run.dialog or run.interaction or fight.brawl
		or shared.dc_dodger_pending or shared.dc_spotlight_active or spot.active or t<(shared.dodge_until or 0) then return false end
	local state=run.cm_depart
	if not state or state.room~=run.encounter or state.hero~=hero or t<state.last or t-state.last>3 then
		state={room=run.encounter,hero=hero}
		run.cm_depart=state
	end
	state.last=t
	if t<(state.hold or 0) then return true end
	if distance<85 or t<(run.next_order or 0) or t<(state.probe or 0)
		or scope.hero_restricted(hero) or fight.spell_silenced(hero) or fight.busy(hero)
		or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_ROOTED)
		or (Enum.ModifierState.MODIFIER_STATE_TETHERED and NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_TETHERED)) then return false end
	state.probe=t+0.12
	local cfg={state=state,tag=TAG,hp=hp_frac(hero),units=units,distance=distance,
		wait_gate=wait_gate,rush=rush,cross=cross,roshan=roshan,slack=slack,
		danger=shared.danger_at,guard=cm_exit_guard}
	local used,delay,why=fight.cm_exit_run(hero,goal,cfg,combat_spell_enabled,cm_exit_safe)
	if not used then return false end
	state.hold=t+delay+0.055
	run.next_order,run.next_think,run.last_move,run.swing=state.hold,state.hold,nil,nil
	run.walk_direct,run.walk_detour,run.path,run.spot=nil,nil,nil,nil
	scope.ext.pt_on_cast(hero,delay)
	think_log("BRAIN","cm_depart","CM exit "..why..string.format(" d=%.0f",distance),0.12)
	return true
end

function scope.axe_exit_cover(hero,goal,t,slack,hp,units)
	if not run._is_axe or not ui.fight:Get() or not goal or hp>=0.76 or fight.brawl
		or run.in_airlock or run.minigame or run.guard_zone or run.dialog or run.interaction or run.swing
		or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending
		or scope.hero_restricted(hero) or NPC.IsStunned(hero) or fight.spell_silenced(hero)
		or t<(shared.dodge_until or 0) then return false end
	if run.axe_exit_until and t<run.axe_exit_until and t>=run.axe_exit_until-0.8 then return true end
	if t<(run.next_order or 0) or fight.busy(hero) or NPC.IsChannellingAbility(hero) then return false end
	local pos=Entity.GetAbsOrigin(hero)
	if (goal-pos):Length2D()<245 then return false end
	units=units or fight.enemies(hero,pos,1100)
	local ctx=fight.engagement(hero,units,run.focus,TAG)
	ctx.exit_rush,ctx.kiting,ctx.max_cast_point,ctx.danger_fn=true,true,0.36,shared.danger_at
	local sent,cp=fight.axe_escape(hero,ctx,goal,slack,combat_spell_enabled)
	if not sent then return false end
	local delay=(cp or 0)+0.085
	if ctx.cast_name=="axe_culling_blade_dc" then delay=math.max(delay,0.33) end
	run.axe_exit_until,run.next_order,run.last_move=t+delay,t+delay,nil
	scope.ext.pt_on_cast(hero,cp or 0)
	think_log("BRAIN","axe_exit","Axe "..ctx.cast_name..(ctx.aim_log or ""),0.25)
	return true
end

function scope.arc_cover(hero,units,t,slack,hp,boxed,step)
	if hero_key(hero):gsub("_dc$","")~="arc_warden" or slack<1.25 or hp<0.24 or run.swing
		or t<(run.next_order or 0) or shared.dc_dodger_pending or spot.active or shared.dc_spotlight_active
		or t<(shared.dodge_until or 0) or scope.hero_restricted(hero) or fight.busy(hero)
		or NPC.IsStunned(hero) or NPC.IsChannellingAbility(hero) then return false end
	local ctx=fight.engagement(hero,units,nil,TAG)
	ctx.kiting,ctx.trapped,ctx.exit_rush=true,boxed,not (boxed or step)
	ctx.max_cast_point,ctx.danger_fn=0.36,shared.danger_at
	local cast,cp
	if boxed then cast,cp=fight.aw_overlap(hero,ctx,combat_spell_enabled) end
	if not cast then cast,cp=fight.aw_peel(hero,ctx,combat_spell_enabled) end
	if not cast then return false end
	scope.ext.pt_on_cast(hero,cp or 0)
	run.next_order,run.last_move=t+(cp or 0)+0.10,nil
	think_log("BRAIN","arc_cover",(ctx.cast_name or "Arc")..(ctx.aim_log or ""),0.25)
	return true
end

function scope.cm_exit_cover(hero,units,t,slack,hp)
	if fight.spell_silenced(hero) then return false end
	if shared.dc_dodger_pending or shared.dc_spotlight_active or scope.hero_restricted(hero) then return false end
	if run.cm_exit_cast and t<run.cm_exit_cast and t>=run.cm_exit_cast-0.7 then return true end
	if (slack<0.65 and hp>=0.40) or t<(run.next_order or 0) or fight.busy(hero)
		or (run.cm_exit_at and t>=run.cm_exit_at and t-run.cm_exit_at<0.82) then return false end
	local ctx=fight.engagement(hero,units,run.focus,TAG)
	ctx.caster,ctx.no_dash,ctx.kiting,ctx.exit_rush=true,true,true,true
	ctx.max_cast_point,ctx.danger_fn=0.36,shared.danger_at
	local fired,cp=fight.hero_brain_step(hero,ctx,combat_spell_enabled)
	if not fired then return false end
	run.cm_exit_at,run.cm_exit_cast=t,t+(cp or 0)+0.085
	run.next_order,run.last_move=run.cm_exit_cast,nil
	think_log("BRAIN","cm_exit","Exit + "..(ctx.cast_name or "spell")..(ctx.aim_log or ""),0.25)
	return true
end

function scope.ext.book_order(name)
	local hero=Heroes.GetLocal()
	local t=now()
	run.book_order={name=name,at=t}
	if hero and not run.book_watch then
		run.book_watch={before=fight.book_units(hero),at=t,name=name}
	end
end

function scope.ext.book_probe(hero,t)
	local watch=run.book_watch
	if not watch then return end
	local age=t-watch.at
	if age<0 or age>2 or not Entity.IsAlive(hero) then run.book_watch=nil return end
	if age<0.55 then return end
	local _,count=fight.book_units(hero,watch.before)
	if count==0 and age<1 then return end
	log("book units observed",watch.name,count)
	run.book_watch=nil
end

function scope.ext.book_pending(hero,t)
	local job=run.book_order
	if not job then return false end
	local age=t-job.at
	local item=NPC.GetItem(hero,job.name,false)
	if age<0 or not item then run.book_order=nil return false end
	if (Ability.GetCooldown(item) or 0)>0 then
		run.book_order=nil
		log("book cooldown confirmed",job.name)
		return false
	end
	if age>=0.45 then
		run.book_order=nil
		log("book cooldown not observed",job.name)
	end
	return age<0.16
end

function spot.log_attack_preferred(name,ceiling,lost,delay)
	think_log("FIGHT","basic:"..name,
		string.format("Автоатака вместо %s. Запас урона заклинания %.0f, потери с руки %.0f за %.2f с",name,ceiling,lost,delay),2)
end

-- A manual combo keeps its chosen target. Autoplay reserves only its
-- offensive cooldowns, leaving saves, control and summons available.
function spot.boss_context(ctx,uptime,remaining)
	ctx.landing_safe=spot.landing_safe
	if fight.brawl or run.minigame or run.in_airlock or run.survive_boss or wants("Survive")
		or run.backstage_event or ctx.exit_rush then return end
	local room=run.encounter
	if room=="" and (run.last_combat_room=="combat_15_cogliacci"
		or run.last_combat_room=="combat_16_cogliacci_transformed") then room=run.last_combat_room end
	fight.set_combo_boss(ctx,spot.boss,wants("DefeatBoss"),room)
	if not ctx.boss_fight then return end
	ctx.refresh_boss=spot.refresh_boss
	ctx.boss_uptime=uptime and not ctx.ward_response and ctx.boss_u~=nil
	if ctx.boss_uptime then
		ctx.next_attack_in=remaining or 0
		ctx.on_attack_preferred=spot.log_attack_preferred
	end
end

function fight_step(hero, units, on_the_move, no_attack, opts)
	local plan_entry = HERO_PLAN[hero_key(hero)]
	local is_caster = not (plan_entry and plan_entry.attacker)
	opts = opts or {}
	local intended = run.focus or (run.last_move and run.last_move.attack_target)
	local ctx = fight.engagement(hero, units, intended, TAG)
	local focus = ctx.focus
	for _, u in ipairs(units) do
		if u.visible ~= false and not u.decoy and (u.hp or 1) > 0 then
			if intended and u.npc == intended then focus = u; break end
			if not focus then focus = u end
		end
	end
	ctx.formation = ui.formation:Get() and not fight.brawl
	ctx.enabled,ctx.spotlight,ctx.exit_rush=spell_user_enabled,spot.active or shared.dc_spotlight_active,opts.exit_rush
	spot.boss_context(ctx,opts.boss_uptime,opts.next_attack_in)
	ctx.caster = is_caster
	ctx.kiting = opts.kiting == true or on_the_move == true
	ctx.trapped = opts.trapped == true
	ctx.skip_solar=opts.exit_rush or opts.breakout or opts.local_defense
	ctx.auto_cycle=run._is_cm and ui.items:Get() and not ctx.skip_solar and not run.minigame
	local gate=run._is_cm and run.cm_gate
	if gate and gate.room==run.encounter and now()>=gate.at and now()-gate.at<0.7 then
		ctx.cm_gate_left=gate.left
	end
	if run._is_cm and not run.minigame then
		local haz=use("assets.dc_hazard")
		ctx.finale_volley=haz.finale_channel_unsafe(hero,now())
		if not fight.has_scepter(hero) then ctx.hold_field=haz.lich_channel_unsafe(hero,now()) end
	end
	ctx.max_cast_point = opts.max_cp
	ctx.snap_in_range,ctx.snap_shot,ctx.snap_volley=opts.snap_in_range,opts.snap_shot,opts.snap_volley
	ctx.dodge_pending = shared.dc_dodger_pending and true or false
	ctx.no_dash = opts.no_dash
	if run._is_techies then
		ctx.exit_rush=opts.exit_rush or run.task=="to_exit" or run.task=="backstage"
		ctx.reserve_jump=wants("Survive") and (phase_left() or 90)<=7
	end
	if run._is_mirana then
		local t=now()
		ctx.mirana_threat=spot.cog_room() and use("assets.dc_hazard").finale_channel_unsafe(hero,t)
		ctx.leap_hold=opts.breakout or opts.local_defense or run.team_goal or run.task=="to_exit"
			or run.task=="backstage" or run.task=="evade" or run.task=="regroup"
			or t<(shared.dodge_until or 0)+0.4 or (shared.dodge_resume_at and t-shared.dodge_resume_at<0.65)
			or (wants("Survive") and (phase_left() or 90)<=7)
	end
	local dd=run._dodger
	if dd and dd.primal_close and dd.primal_close(hero,now()) then
		ctx.max_cast_point=math.min(ctx.max_cast_point or 0.12,0.12)
		ctx.no_dash,ctx.kiting=true,true
	end
	ctx.chain_escape = opts.chain_escape and not ctx.no_dash and not ctx.dodge_pending
	-- Lazy Dodge window: never start a long cast/channel that exceeds the remaining free window before stepping!
	local dpend = shared.dc_dodger_pending
	if dpend then
		ctx.free_window=type(dpend)=="table" and dpend.free_window or 0
		local lim_cp = math.max(0, ctx.free_window - 0.06)
		ctx.max_cast_point = ctx.max_cast_point and math.min(ctx.max_cast_point, lim_cp) or lim_cp
	end
	ctx.danger_fn = shared.danger_at
	local hkl = hero_key(hero):lower()
	if hkl:find("arc_warden",1,true) and wants("Survive") and not wants("DefeatBoss") then ctx.wave_left=phase_left() end
	-- Parallel summon/clone micro (Arc Warden Tempest Double + controllable clones/golems) — never blocks main hero!
	ctx.items_enabled=ui.items:Get() and not (run.minigame or run.in_airlock or run.in_vestibule)
	if not (opts.breakout or opts.local_defense) and fight.micro_summons then
		ctx.golem_run=run
        fight.micro_summons(hero,ctx)
	end
	-- Largo swaps to songs while the Rhapsody is up; basic skills hold their full cast point so movement never cancels them!
	local largo_state, largo_cp
	if hero_key(hero):lower():find("largo", 1, true) ~= nil and fight.largo_step and not fight.largo_between_rounds(run) then
		for _,u in ipairs(units) do
			if ((u.prio_destroy or u.attack_only) and (u.npc==intended or #ctx.units==0)) then ctx.physical_only=true; break end
		end
		ctx.exit_rush,ctx.breakout,ctx.enabled=opts.exit_rush,opts.breakout,spell_user_enabled
		local dd=run._dodger
		ctx.wheels=shared.dc_dodger_native_active and dd and dd.wheel_pressure and dd.wheel_pressure(Entity.GetAbsOrigin(hero),now())
		largo_state, largo_cp = fight.largo_step(hero, ctx)
		if largo_state == "basic" then
			run.next_order = now() + math.max(0.28, (largo_cp or 0.25) + 0.14)
			run.last_move = nil
			return true
		elseif largo_state == "song" then
			run.next_order = now() + 0.06
			return true
		end
	end
	if opts.breakout then
		if run._is_cm and not ctx.dodge_pending and fight.hero_brain_step then
			ctx.breakout=true
			local cast,cp=fight.hero_brain_step(hero,ctx,combat_spell_enabled)
			if cast then
				think_log("BRAIN","cm_unpin","Выход из окружения · "..(ctx.cast_name or "cm")..(ctx.aim_log or ""),0.5)
				scope.ext.pt_on_cast(hero,cp or 0)
				run.next_order=now()+math.max(0.06,(cp or 0)+0.05)
				run.last_move=nil
				return true
			end
		end
		return false
	end
	local largo_in_song = (largo_state == "songmode")
	if run._is_sb or hkl=="spirit_breaker" or hkl=="spirit_breaker_dc" then
		ctx.exit_rush=opts.exit_rush
		if wants("Survive") and not wants("DefeatBoss") then
			ctx.wave_left=phase_left()
			if ctx.wave_left and ctx.wave_left<=55 then ctx.exit_goal=scope.exit_spot(hero) end
		end
		if not ctx.exit_rush and not ctx.kiting and not ctx.no_dash and (not ctx.wave_left or ctx.wave_left>6) then
			ctx.landing_units=fight.enemies(hero,Entity.GetAbsOrigin(hero),2320)
		end
	end
	if hkl=="dark_seer" or hkl=="dark_seer_dc" or hkl=="hoodwink" or hkl=="hoodwink_dc" then ctx.exit_rush=opts.exit_rush end
	if hkl=="gyrocopter" or hkl=="gyrocopter_dc" or hkl=="sniper" or hkl=="sniper_dc" then
		ctx.stage_test=spot.sniper_boss
		ctx.exit_rush,ctx.spotlight=opts.exit_rush,spot.active or shared.dc_spotlight_active
		if ctx.spotlight and run._dodger and run._dodger.recentering then return false end
		if wants("Survive") and not wants("DefeatBoss") then ctx.wave_left=phase_left() end
	end
	if hkl=="venomancer" or hkl=="venomancer_dc" then
		ctx.exit_rush=opts.exit_rush
		local dd=run._dodger
		ctx.wheels=shared.dc_dodger_native_active and dd and dd.wheel_pressure and dd.wheel_pressure(Entity.GetAbsOrigin(hero),now())
	end
	if hkl=="kunkka" or hkl=="kunkka_dc" then
		ctx.exit_rush=opts.exit_rush
		if wants("Survive") and not wants("DefeatBoss") then ctx.wave_left=phase_left() end
	end
	local is_invoker = hkl:find("invoker", 1, true) ~= nil
	local is_bex = hkl:find("bex", 1, true) ~= nil
	local is_arc = hkl:find("arc_warden", 1, true) ~= nil
	local is_lc = hkl:find("legion_commander", 1, true) ~= nil
	if is_lc then
		ctx.wave_age=run.stage_start_at and math.max(0,now()-run.stage_start_at)
		if wants("Survive") and not wants("DefeatBoss") then ctx.survival_wave,ctx.wave_left=true,phase_left() end
	end
	-- Invoker: full 10-spell dynamic brain (casts ready D/F spells, minimal-orb burst invokes, auto-orbs)
	-- CRITICAL: orbs & Invoke are instant 0-cast-point actions — NEVER return true on "invoke",
	-- so selfplay keeps kiting, dodging, moving, using items, and attacking without freezing!
	if is_invoker and fight.invoker_step then
		local inv_state, inv_cp = fight.invoker_step(hero, ctx)
		if ctx.invoke_spell then think_log("BRAIN","invoker_recipe","Собираю "..ctx.invoke_spell,0.8) end
		if inv_state == "cast" then
			if ctx.aim_log then think_log("BRAIN","invoker_sun",ctx.aim_log,0.25) end
			run.next_order = now() + math.max(0.05, (inv_cp or 0.05) + 0.03)
			run.last_move = nil
			return true
		end
	end
	-- Arc Warden Max-DPS instant multi-item burst: fires up to 3 zero-cast-point items on the SAME tick
	-- WITHOUT returning true (zero 0.08s stalls before Tempest Double / Magnetic Field / auto-attacks!)
	-- and chains Bloodthorn/Orchid/Hex/Nullifier/Veil cleanly with Tempest Double.
	if is_arc and ui.items:Get() and fight.arc_warden_burst_items then
		ctx.exit_rush,ctx.spotlight=opts.exit_rush,spot.active or shared.dc_spotlight_active
		local aw_fired, aw_iname = fight.arc_warden_burst_items(hero, ctx, allowed_item)
		if aw_fired and aw_fired > 0 and aw_iname then
			log("item", aw_iname, ctx.static_target or "")
			think_log("ITEM", "aw:" .. tostring(aw_iname),
				string.format("Арк бурст x%d (%s, врагов=%d, hp=%d%%)",
					aw_fired, tostring(aw_iname):gsub("^item_", ""), #units, math.floor(ctx.hp * 100)), 1.5)
		end
	elseif is_lc and ui.items:Get() and fight.legion_burst_items then
		local lc_fired, lc_iname = fight.legion_burst_items(hero, ctx, allowed_item, spell_user_enabled)
		if lc_fired and lc_fired > 0 and lc_iname then
			log("item", lc_iname)
			think_log("ITEM", "lc:" .. tostring(lc_iname),
				string.format("Легион бурст x%d (%s, врагов=%d, hp=%d%%)",
					lc_fired, tostring(lc_iname):gsub("^item_", ""), #units, math.floor(ctx.hp * 100)), 1.5)
		end
	end
	if ui.items:Get() then
		for _, item in ipairs(fight.items_in_order(hero, allowed_item)) do
			local spec, iname = fight.item_spec(item)
			local role = spec and spec.role
			if spec and spec.meteor then
				local left=phase_left()
				ctx.meteor_block=on_the_move or run.in_airlock or run.minigame or shared.dc_spotlight_active
					or spot.active or run.guard_zone or opts.snap_volley or (left and left<=4)
					or run.backstage_since~=nil or now()<(shared.dodge_until or 0)
			end
			local early = spec and spec.meteor or is_arc and (role == "heal" or role == "blink")
				or (not is_arc and (role == "heal" or role == "blink" or role == "toggle" or role == "buff" or role == "self" or role == "disable"
					or iname == "item_veil_of_discord" or iname == "item_shivas_guard" or iname == "item_crellas_crozier"))
			-- On the move: allow all instant heals, defensive/speed buffs, self-casts, and zero-cast-point auras
			local move_ok = role == "heal" or role == "buff" or role == "self"
				or iname == "item_shivas_guard" or iname == "item_veil_of_discord" or iname == "item_crellas_crozier"
				or iname == "item_phase_boots" or iname == "item_blade_mail"
			local aw_skip = (is_arc and fight.aw_item_managed and fight.aw_item_managed(iname))
				or (is_lc and fight.lc_item_managed and fight.lc_item_managed(iname))
			if role and early and not aw_skip and (role=="heal" or not fight.ship_pending(hero,TAG)) and (not on_the_move or move_ok) and fight.use_item(item, ctx) then
				log("item", iname, (spec.when=="static_charge" and ctx.static_target) or "")
				think_log("ITEM", "e:" .. tostring(iname),
					string.format("Прожал ранний предмет %s (врагов=%d, hp=%d%%)", tostring(iname):gsub("^item_", ""), #units, math.floor(ctx.hp * 100)), 1.5)
				if spec.when=="necronomicon" then scope.ext.book_order(iname) return true end
				if spec.meteor then
					think_log("ITEM","meteor:"..iname,string.format("%s в (%.0f,%.0f), к падению целей %d, суммарно ~%.0f HP через %.2f с",iname,ctx.meteor_x,ctx.meteor_y,ctx.meteor_hits,ctx.meteor_hp,ctx.meteor_delay),0.50)
					run.next_order,run.swing,run.last_move=now()+0.22,nil,nil
					return true
				end
				if (on_the_move or shared.dc_dodger_native_active) and move_ok then
					-- Zero-cast-point item: keep attacking/moving without halting for 0.1s!
					break
				end
				run.next_order = now() + 0.08
				return true
			end
		end
	end
	-- Bex & Bogg: exact combo brain (Eldritch Grasp -> Tendril -> Cosmic Horrors -> Howling Mass -> Shriek -> Engorge)
	if is_bex and fight.bex_step then
		ctx.pressure=run.pressure and run.pressure.room==run.encounter and now()<(run.pressure.until_t or 0)
		ctx.exit_rush=opts.exit_rush or run.task=="backstage" or run.task=="to_exit"
		ctx.breakout=opts.breakout
		ctx.spotlight=spot.active or shared.dc_spotlight_active
		if ctx.spotlight and run._dodger and run._dodger.recentering then return false end
		local bex_state, bex_cp = fight.bex_step(hero, ctx)
		if bex_state == "cast" then
			scope.ext.pt_on_cast(hero,bex_cp or 0)
			log("brain","bex","units",#units,opts.kiting and "(kite)" or "")
			think_log("BRAIN","hb:bex:"..(ctx.cast_name or ""),string.format("bex применил %s (целей=%d, hp=%d%%)",ctx.cast_name or "комбо",#ctx.units,math.floor(ctx.hp*100))..(ctx.aim_log or ""),0.25)
			run.next_order = now() + math.max(0.10, (bex_cp or 0.2) + 0.08)
			run.last_move = nil
			return true
		end
	end
	if opts.tide and not fight.ship_pending(hero,TAG) and start_swing(hero,opts.tide,now(),attack_point(hero),units,true) then return true end
	if not largo_in_song and not is_invoker and not is_bex then
	if fight.hero_brain_step then
		local hb_fired, hb_cp, hb_inst = fight.hero_brain_step(hero, ctx, combat_spell_enabled)
			if not hb_fired and run._is_axe and ctx.axe_gather and not opts.kiting and not run.swing
				and not ctx.dodge_pending and not ctx.exit_rush and not ctx.spotlight and not shared.dc_dodger_pending then
				local p=Entity.GetAbsOrigin(hero)
				local goal=Vector(ctx.axe_gather.x,ctx.axe_gather.y,p.z)
				if clear_line(p,goal) and plates.clear_line_wide(p,goal,20) and move_to(goal,false)~=false then
					run.next_order=now()+0.12
					return true
				end
			end
			if hb_fired then
			if ctx.cast_name and ctx.cast_name:find("snapfire_mortimer_kisses",1,true) then run.kisses_at=now() end
			if ctx.cast_name and ctx.cast_name:find("snapfire_lil_shredder",1,true) then run.snap_shred_t=now() end
			scope.ext.pt_on_cast(hero, hb_cp or 0)
			log("brain", hkl, "units", #units, opts.kiting and "(kite)" or "")
			think_log("BRAIN", "hb:" .. hkl .. ":" .. (ctx.cast_name or ""),
				string.format("%s применил %s (целей=%d, рядом=%d, hp=%d%%, кайт=%s)",
					hkl, ctx.cast_name or "комбо", #ctx.units, ctx.near_count, math.floor(ctx.hp * 100), tostring(opts.kiting == true)) .. (ctx.aim_log or ""), (hkl=="venomancer" or hkl=="venomancer_dc" or (ctx.cast_name or ""):find("axe_counter_helix",1,true)) and 0.10 or 1.8)
			if hb_inst and (on_the_move or opts.kiting or opts.boss_uptime) then
				return false
			end
			local pad_t = is_arc and 0.03 or (on_the_move and 0.06 or 0.10)
			run.next_order = now() + math.max(0.04, hb_cp + pad_t)
			run.last_move = nil
			return true
		end
	end
	for _, ab in ipairs(fight.combo_order(hero)) do
		if ctx.snap_in_range then break end
		if is_arc then
			local anm = (Ability.GetName(ab) or ""):lower()
			if anm:find("arc_warden_", 1, true) then
				-- Arc Warden's own spells are fully orchestrated by hb.arc_warden (never let generic cast_spell
				-- override Magnetic Field stacking/placement, Tempest Double spawn safety, or Spark Wraith lead!)
				ab = nil
			end
		end
			if ab and ctx.formation and fight.tactical_spells[(Ability.GetName(ab) or ""):gsub("_dc$", "")] then ab = nil end
		if ab and combat_spell_enabled(ab) and fight.cast_spell(ab, ctx) then
			if (Ability.GetName(ab) or ""):find("snapfire_mortimer_kisses",1,true) then run.kisses_at=now() end
			local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
		scope.ext.pt_on_cast(hero, cp)
			local flags = Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab, true) or 0
			local instant_nt = cp <= 0.03 and has_flag(flags, NO_TARGET) and not has_flag(flags, 128)
			log("cast", Ability.GetName(ab), "units", #units, opts.kiting and "(kite)" or "")
			think_log("CAST", "sp:" .. tostring(Ability.GetName(ab)),
				string.format("Кастую %s (врагов=%d, hp=%d%%, кайт=%s)",
					tostring(Ability.GetName(ab)), #units, math.floor(ctx.hp * 100), tostring(opts.kiting == true)), 1.8)
			if instant_nt and (on_the_move or opts.kiting or opts.boss_uptime) then
				-- Instant no-target spell (Whirling Death, Phase/buffs, etc.): don't pause our kite movement!
				return false
			end
			run.next_order = now() + (on_the_move and math.max(0.05, cp + 0.06) or (cp + 0.12))
			run.last_move = nil
			return true
		end
	end
	end -- not largo_in_song

	if ui.items:Get() then
		for _, item in ipairs(fight.items_in_order(hero, allowed_item)) do
			local spec, iname = fight.item_spec(item)
			local role = spec and spec.role
			local is_instant_aoe = role == "heal" or role == "buff" or role == "self"
				or iname == "item_shivas_guard" or iname == "item_blade_mail" or iname == "item_guardian_greaves"
				or iname == "item_veil_of_discord" or iname == "item_crellas_crozier"
			local aw_skip = (is_arc and fight.aw_item_managed and fight.aw_item_managed(iname))
				or (is_lc and fight.lc_item_managed and fight.lc_item_managed(iname))
			if role and not spec.meteor and not aw_skip and (role=="heal" or not fight.ship_pending(hero,TAG)) and (not on_the_move or is_instant_aoe) and fight.use_item(item, ctx) then
				log("item", iname, (spec.when=="static_charge" and ctx.static_target) or "")
				if spec.when=="necronomicon" then scope.ext.book_order(iname) return true end
				if (on_the_move or shared.dc_dodger_native_active) and is_instant_aoe then break end
				run.next_order = now() + 0.08
				return true
			end
		end
	end
	if not largo_in_song and focus and not on_the_move and not no_attack then
		-- an attack order restarts the swing, so it only goes out for a new target or a hero gone idle
		return attack_once(hero,focus.npc)
	end
	return false
end

function dodge_cast(hero)
	if not Entity.IsAlive(hero) then return end
	-- KotL / Bex: cancel active Illuminate or Shriek channel early when in danger, low HP, or no targets remain!
	if NPC.IsChannellingAbility(hero) then
		local pos_c = Entity.GetAbsOrigin(hero)
		if fight.kotl_check_release and fight.kotl_check_release(hero, fight.enemies(hero, pos_c, 500), TAG, false, shared.danger_at) then
			return
		end
		if fight.bex_check_shriek_stop and fight.bex_check_shriek_stop(hero, fight.enemies(hero, pos_c, 1190+(NPC.GetCastRangeBonus(hero) or 0)), TAG, false, shared.danger_at) then
			return
		end
		if fight.check_channel_stop and fight.check_channel_stop(hero, TAG, false, shared.danger_at) then
			return
		end
	end
	if fight.busy(hero) then return end
	-- FINALE phase 3 (last seconds of the clock): no dodging orders, we go in
	if run.finale_commit_until and now() < run.finale_commit_until then return end
	-- Never stop to cast spells while R'shan is closing in! Pure movement toward the exit saves our life.
	local _, rpos_dc, rdist_dc = plates.find_roshan(hero)
	if rpos_dc and rdist_dc < 1200 then return end
	local pos = Entity.GetAbsOrigin(hero)
	local recalled, name, why = fight.recall_chakram(hero, TAG, false, true)
	if recalled then log("recall chakram", name, why, "while dodging"); return end
	local units = fight.enemies(hero, pos, 1200)
	if #units == 0 then return end
	local plan_entry = HERO_PLAN[hero_key(hero)]
	local is_caster = not (plan_entry and plan_entry.attacker)
	local ctx = fight.engagement(hero, units, nil, TAG)
	ctx.caster = is_caster
	ctx.kiting = true
	ctx.dodge_only = true
	spot.boss_context(ctx)
    if run._is_axe then
        ctx.max_cast_point=0.03
        if fight.axe_spin(hero,ctx,spell_user_enabled,true) then
            log("cast",ctx.cast_name,"while dodging",ctx.aim_log or "")
            return
        end
    end
	if hero_key(hero):gsub("_dc$","")=="dark_seer" then
		ctx.max_cast_point=0.03
		if fight.hero_brain_step(hero,ctx,spell_user_enabled) then
			log("cast",ctx.cast_name,"while dodging",ctx.aim_log or "")
			return
		end
	end

	-- Let Largo keep strumming instant Rhapsody songs (heal/speed/dmg) while dodging!
	if hero_key(hero):lower():find("largo", 1, true) ~= nil and fight.largo_step and not fight.largo_between_rounds(run) then
		ctx.enabled,ctx.max_cast_point=spell_user_enabled,0.03
		local ls = fight.largo_step(hero, ctx)
		if ls == "song" then return end
	end
	-- Invoker: panic Ghost Walk escape when critical HP & surrounded
	if hero_key(hero):lower():find("invoker", 1, true) ~= nil and fight.invoker_step then
		local inv_s = fight.invoker_step(hero, ctx)
		if inv_s then return end
	end

	-- 1) Always allow instant no-turn defensive, heal, buff, self, and AoE items while dodging
	if ui.items:Get() then
		for _, item in ipairs(fight.items_in_order(hero, allowed_item)) do
			local spec, iname = fight.item_spec(item)
			if spec and (spec.role=="heal" or spec.role=="buff") and fight.use_item(item, ctx) then
				log("item", iname, "while dodging")
				return
			end
		end
	end

	-- 2) Instant no-turn spells + saves / zero-delay self-buffs never break the dodge
	--    CRITICAL: NEVER fire a CHANNELLED spell (bit 128, e.g. Freezing Field / Black Hole / Death Ward) while dodging!
	for _, ab in ipairs(fight.hero_spells(hero)) do
		if not spell_user_enabled(ab) then goto continue end
		local flags = Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab, true) or 0
		if has_flag(flags, 128) then goto continue end
		local info = fight.spell_info(ab)
		local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
		local no_turn = has_flag(flags, NO_TARGET) and (has_flag(flags, IMMEDIATE) or cp <= 0.05)
		local self_quick = info and (info.kind == "save" or info.kind == "self") and cp <= 0.22
		if info and ((no_turn and (info.kind == "around" or info.kind == "buff" or info.kind == "toggle")) or self_quick) then
			if fight.cast_spell(ab, ctx) then
				log("cast", Ability.GetName(ab), "while dodging")
				return
			end
		end
		::continue::
	end

end

-- sustain between fights, so the next pack starts on full health
function sustain(hero)
	local hkl = hero_key(hero):lower()
	if hkl:find("largo", 1, true) ~= nil and fight.largo_idle then
		if not fight.largo_between_rounds(run) and not run.dialog and (not run.minigame or run.encounter=="bonus_player_battle")
			and ui.fight:Get() and fight.largo_idle(hero,TAG,false,true,spell_user_enabled) then
			run.next_order = now() + 0.08
			return true
		end
	elseif hkl:find("arc_warden",1,true) and ui.fight:Get() and not (run.dialog or run.in_airlock or run.minigame
		or shared.dc_dodger_pending or shared.dc_spotlight_active or spot.active) and now()>=(shared.dodge_until or 0)
		and not fight.busy(hero) and not scope.hero_restricted(hero) then
		local ctx=fight.context(hero,{},nil,TAG,false)
		ctx.danger_fn=shared.danger_at
		local ok,cp=fight.aw_heal(hero,ctx,combat_spell_enabled)
		if ok then run.next_order=now()+(cp or 0)+0.10;return true end
	elseif hkl:find("invoker", 1, true) ~= nil and fight.invoker_auto_orbs then
		fight.invoker_auto_orbs(hero, TAG, false)
	end
	if not ui.items:Get() then return false end
	local ctx = fight.context(hero, {}, nil, TAG, false)
	for _, item in ipairs(fight.items_in_order(hero, allowed_item)) do
		local spec, iname = fight.item_spec(item)
		if spec and spec.role == "heal" and fight.use_item(item, ctx) then
			log("sustain", iname)
			run.next_order = now() + 0.15
			return true
		end
	end
	return false
end
end
--#endregion

scope.combat_step = combat_step
scope.fight_step = fight_step
scope.sustain = sustain
scope.RING = RING
scope.closed_cost = closed_cost
scope.walkable = walkable
scope.dodge_cast = dodge_cast
scope.mark_ground = mark_ground
end
