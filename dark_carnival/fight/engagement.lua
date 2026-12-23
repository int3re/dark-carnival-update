return function(scope)
local fight, origin, dist = scope.fight, scope.origin, scope.dist

-- Distance at which a fight justifies local buffs. Long-range spells still see all targets.
fight.engage_radius = {
	axe=420, legion_commander=500, mars=550, dawnbreaker=500, spirit_breaker=800, kunkka=750,
	oracle=850, dazzle=800, keeper_of_the_light=1050, crystal_maiden=700, dark_seer=600,
	venomancer=850, gyrocopter=800, sniper=1100, lina=850, windrunner=850, mirana=1050,
	kez=450, marci=550, void_spirit=500, ursa=400, troll_warlord=450,
	shredder=520, muerta=900, hoodwink=900, snapfire=900, techies=600,
	arc_warden=850, invoker=1100, largo=800, bex=750,
}

fight.tactical_spells = {
	axe_culling_blade=true, troll_warlord_battle_trance=true, legion_commander_gladiators_unite=true,
	crystal_maiden_crystal_nova=true, crystal_maiden_freezing_field=true, crystal_maiden_brilliance_aura=true,
	venomancer_venomous_gale=true, venomancer_noxious_plague=true, venomancer_snakekiss=true
}

function fight.elite(u)
	if u.decoy or u.prio_destroy or u.visible == false then return false end
	return u.elite or u.hero or u.big or (u.name and u.name:find("captain", 1, true) ~= nil)
		or (u.npc and NPC.IsConsideredHero and NPC.IsConsideredHero(u.npc))
end

function fight.captain(u)
	if not u or not u.npc or u.hero or u.decoy or u.prio_destroy or u.visible==false
		or not Entity.IsEntity(u.npc) or NPC.IsHero(u.npc) or NPC.IsBoss(u.npc) then return false end
	local name=u.name or NPC.GetUnitName(u.npc) or ""
	if name:find("boss",1,true) or name:find("automaton",1,true) or name:find("roshan",1,true)
		or scope.is_dc_boss_name(name) then return false end
	return name:find("captain",1,true)~=nil or (not u.big and fight.elite(u))
end

-- Revalidate the snapshot before committing long windups or self-buffs.
-- Spell immunity and attack immunity differ. Flak needs a real attack.
function fight.volley_target(u,physical)
	if not (u and u.npc and u.visible~=false and (u.hp or 1)>0)
		or u.decoy or u.attack_only or u.prio_destroy or (not physical and u.immune)
		or not Entity.IsEntity(u.npc) or not Entity.IsAlive(u.npc) or Entity.IsDormant(u.npc)
		or (Entity.GetHealth(u.npc) or 0)<=0 or fight.transforming(u.npc,u.name) then return false end
	local st=Enum.ModifierState
	return not ((st.MODIFIER_STATE_INVULNERABLE and NPC.HasState(u.npc,st.MODIFIER_STATE_INVULNERABLE))
		or (st.MODIFIER_STATE_OUT_OF_GAME and NPC.HasState(u.npc,st.MODIFIER_STATE_OUT_OF_GAME))
		or (physical and st.MODIFIER_STATE_ATTACK_IMMUNE and NPC.HasState(u.npc,st.MODIFIER_STATE_ATTACK_IMMUNE)))
end

function fight.engagement(hero, units, intended, tag)
	local key = (NPC.GetUnitName(hero) or ""):lower():gsub("^npc_dota_hero_", ""):gsub("_dc$", "")
	local reach = fight.engage_radius[key] or 700
	local hx, hy = origin(hero)
	local valid, near, major = {}, 0, false
	local focus, best = nil, -math.huge
	local wards,closest=0,math.huge
	for _, u in ipairs(units) do
		-- The ward is an attack-only target and will be filtered from the
		-- spell list. Price its response before filtering the list.
		if tag=="dc_selfplay" and u.name=="npc_dota_pugna_nether_ward" and u.visible~=false
			and not u.decoy and (u.hp or 1)>0 and u.npc and Entity.IsAlive(u.npc) then
			local d=dist(hx,hy,u.x,u.y)
			if d<=fight.ward_radius() then wards,closest=wards+1,math.min(closest,d) end
		end
		if u.visible ~= false and not u.decoy and not u.attack_only and (u.hp or 1) > 0 then
			valid[#valid+1] = u
			local dx, dy = u.x-hx, u.y-hy
			local d = math.sqrt(dx*dx+dy*dy)
			local px, py = dx+(u.vx or 0)*0.25, dy+(u.vy or 0)*0.25
			local close = d <= reach and px*px + py*py <= (reach+60)^2
			if close then
				near = near + 1
				if u.big or u.hero then major = true end
			end
			-- Stick to the attack order on ties. A distant boss cannot steal a melee cast.
			local score = (u.weight or 1) + (u.hero and 2 or 0) + (close and 3 or 0)
				+ (intended and u.npc == intended and 0.65 or 0) - d / reach
			if score > best then best, focus = score, u end
		end
	end
	local ctx = fight.context(hero, valid, focus, tag, false)
	ctx.attack_units = units
	if wards>0 then
		local mr=NPC.GetMagicalArmorValue and NPC.GetMagicalArmorValue(hero)
		if type(mr)~="number" or mr>1 or mr< -1 then mr=0.25 end
		local attack_range=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
		local state=Enum.ModifierState.MODIFIER_STATE_DISARMED
		ctx.ward_response=math.min(wards,2)*(1-mr)
		ctx.ward_in_range=closest<=attack_range+20 and not (state and NPC.HasState(hero,state))
		ctx.ward_hp,ctx.ward_max=Entity.GetHealth(hero),Entity.GetMaxHealth(hero)
	end
	ctx.big = major or near >= 4
	ctx.near_count = near
	-- Hold expendable damage when an ordinary enemy is already in reach of
	-- a conservative last hit. Never suppress a rescue, a chase or an escape.
	if #valid==1 and focus and ctx.hp>=0.55 and not focus.prio_destroy and not fight.elite(focus)
		and (focus.hp or math.huge)<=scope.attack_damage(hero)*0.65 then
		local reach_now=NPC.GetAttackRange(hero)+(NPC.GetAttackRangeBonus(hero) or 0)
		local state=Enum.ModifierState.MODIFIER_STATE_DISARMED
		ctx.last_hit=not (state and NPC.HasState(hero,state)) and dist(hx,hy,focus.x,focus.y)<=reach_now
			and dist(hx,hy,focus.x+(focus.vx or 0)*0.3,focus.y+(focus.vy or 0)*0.3)<=reach_now
	end
	return ctx
end

-- Check the landing and the route. An escape may leave a danger zone it starts inside.
function fight.safe_dash(ctx, x, y, escape, eta)
	if ctx.no_dash then return false end
	if ctx.landing_safe and not ctx.landing_safe(ctx.hero,x,y,eta or 0.35,escape) then return false end
	local danger = ctx.danger_fn
	if not danger then return true end
	if (danger(x,y) or 0) > 0.25 then return false end
	local hx, hy = origin(ctx.hero)
	local steps = math.ceil(dist(hx,hy,x,y)/100)
	local leaving = escape and (danger(hx,hy) or 0) > 0.25
	for i=1,steps-1 do
		local f = i/steps
		local unsafe = (danger(hx+(x-hx)*f, hy+(y-hy)*f) or 0) > 0.25
		if unsafe and not leaving then return false end
		if not unsafe then leaving = false end
	end
	return true
end

local hold_damage = {
	lina_dragon_slave=true, lina_light_strike_array=true, kunkka_torrent=true, kez_echo_slash=true,
	ursa_earthshock=true, void_spirit_resonant_pulse=true, troll_warlord_whirling_axes_melee=true,
	troll_warlord_whirling_axes_ranged=true, gyrocopter_homing_missile=true, gyrocopter_rocket_barrage=true, mirana_starfall=true,
	snapfire_scatterblast=true, hoodwink_acorn_shot=true, techies_sticky_bomb=true,
	sniper_headshot=true, arc_warden_spark_wraith=true, windrunner_shackleshot=true,
}
-- The boss ward zaps for 88..123 plus the mana cost per cast.
-- Save a margin for incoming physical damage and keep free spells,
-- transitions and dedicated defensive actions available.
local function ward_hold(ab,ctx)
	if not ctx or not ctx.ward_response or ctx.ward_response<=0 or ctx.dodge_only or not ab then return false end
	local cost=Ability.GetManaCost(ab) or 0
	if cost<=0 then return false end
	local name=Ability.GetName(ab) or ""
	if name:find("^item_") or name:find("_release$") or name:find("_stop$") then return false end
	local after=ctx.ward_hp-(123+cost)*ctx.ward_response
	if after<=0 then return true end
	local basic=name:gsub("_dc$","")
	if basic=="crystal_maiden_brilliance_aura" or basic=="crystal_maiden_crystal_clone"
		or basic=="snapfire_firesnap_cookie" or basic=="dazzle_shallow_grave" or basic=="oracle_false_promise"
		or basic=="legion_commander_press_the_attack" or basic=="dark_seer_surge"
		or basic=="dawnbreaker_solar_guardian" or basic=="troll_warlord_battle_trance" then return false end
	if after<ctx.ward_max*(ctx.trapped and 0.17 or 0.40) then return true end
	if not ctx.ward_in_range or ctx.trapped then return false end
	return (ctx.near_count or 0)<3 or after<ctx.ward_max*0.58
end

function fight.hold_damage(ab,ctx)
	if ward_hold(ab,ctx) then return true end
	if not (ctx and ctx.last_hit) or ctx.kiting or ctx.trapped or ctx.dodge_only then return false end
	return hold_damage[(Ability.GetName(ab) or ""):gsub("_dc$","")] == true
end

-- Keep generic casts from bypassing a hero-specific safety check.
local managed = {
	ursa_earthshock=true, ursa_fury_swipes=true,
	oracle_fates_edict=true, oracle_rain_of_destiny=true, dazzle_shadow_wave=true,
	keeper_of_the_light_chakra_magic=true, keeper_of_the_light_spirit_form_illuminate=true,
	keeper_of_the_light_blinding_light=true,
	-- A declined hero combo must not be re-issued by the generic autocaster.
	lina_light_strike_array=true, lina_dragon_slave=true, gyrocopter_call_down=true,
	mars_arena_of_blood=true, legion_commander_gladiators_unite=true, legion_commander_overwhelming_odds=true,
	kunkka_torrent_storm=true, kunkka_tidal_wave=true, snapfire_scatterblast=true,
	arc_warden_magnetic_field=true, arc_warden_summon_runes=true, arc_warden_flux=true, arc_warden_spark_wraith=true,
	arc_warden_tempest_double=true, muerta_the_calling=true, muerta_dead_shot=true, muerta_spectral_blast=true, dazzle_nothl_projection=true,
	oracle_false_promise=true, dazzle_shallow_grave=true, void_spirit_dissimilate=true,
	kez_switch_weapons=true, hoodwink_acorn_shot=true,
	largo_frogstomp=true, largo_croak_of_genius=true, largo_dc_catchy_lick=true, largo_catchy_lick=true,
	kunkka_x_marks_the_spot=true, kunkka_return=true,
	kunkka_ghostship=true, kunkka_torrent=true, kunkka_tidebringer=true,
	kez_falcon_rush=true, mirana_starfall=true, hoodwink_bushwhack=true,
	oracle_purifying_flames=true, oracle_fortunes_end=true, crystal_maiden_frostbite=true,
	crystal_maiden_crystal_nova=true, crystal_maiden_crystal_clone=true,
	venomancer_snakekiss=true, venomancer_venomous_gale=true, venomancer_plague_ward=true,
	gyrocopter_rocket_barrage=true, gyrocopter_homing_missile=true, spirit_breaker_nether_strike=true,
	void_spirit_resonant_pulse=true, windrunner_shackleshot=true,
	lina_laguna_blade=true, mirana_arrow=true, windrunner_powershot=true, keeper_of_the_light_illuminate=true,
	bex_eldritch_grasp=true, bex_cosmic_horrors=true, bex_tendril=true,
	bex_shriek=true, bex_shriek_stop=true, bex_howling_mass=true, bex_engorge=true,
	techies_land_mines=true, techies_sticky_bomb=true, techies_reactive_tazer=true,
	techies_reactive_tazer_stop=true, techies_focused_detonate=true, techies_mutually_assured_destruction=true, techies_minefield_sign=true, techies_suicide_launch=true,
	dark_seer_wall_of_replica=true, snapfire_lil_shredder=true,
	dark_seer_vacuum=true, dark_seer_ion_shell=true, dark_seer_surge=true,
	sniper_shrapnel=true, sniper_headshot=true, sniper_assassinate=true, sniper_concussive_grenade=true,
	snapfire_firesnap_cookie=true,
	axe_counter_helix=true, axe_battle_hunger=true,
	marci_grapple=true, marci_grapple_throw=true, marci_bodyguard=true, marci_special_delivery=true,
	marci_companion_run=true, axe_culling_blade=true, axe_berserkers_call=true, kez_grappling_claw=true,
	ursa_enrage=true, ursa_overpower=true, troll_warlord_battle_trance=true,
	sniper_take_aim=true, gyrocopter_flak_cannon=true, windrunner_focusfire=true,
	venomancer_noxious_plague=true, dawnbreaker_solar_guardian=true,
	dawnbreaker_celestial_hammer=true, dawnbreaker_fire_wreath=true, dawnbreaker_luminosity=true,
	shredder_timber_chain=true, shredder_reactive_armor=true, shredder_flamethrower=true,
	void_spirit_astral_step=true, spirit_breaker_charge_of_darkness=true,
	mirana_leap=true, mirana_starfall=true, mirana_arrow=true, mirana_solar_flare=true,
	troll_warlord_whirling_axes_melee=true, troll_warlord_whirling_axes_ranged=true, techies_suicide=true,
	marci_unleash=true, kez_raptor_dance=true, snapfire_mortimer_kisses=true,
	hoodwink_sharpshooter=true, hoodwink_scurry=true, hoodwink_hunters_boomerang=true, hoodwink_decoy=true, muerta_pierce_the_veil=true,
}

function fight.cast_window(ab, ctx)
	if ward_hold(ab,ctx) or (ctx.free_window and not fight.fits_before_dodge(ctx.hero,ab,ctx.free_window)) then return false end
	if not ctx.max_cast_point and not ctx.boss_fight then return true end
	local cp=Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
	if ctx.max_cast_point and cp>ctx.max_cast_point then return false end
	return not ctx.boss_fight or fight.boss_spell_ok(ctx,ab,cp)
end

-- Filtering the ability alone is insufficient if an add wins the target score.
function fight.boss_target(ctx,u)
	return not ctx.boss_fight or (u and ctx.boss_u and u.npc==ctx.boss_u.npc and fight.boss_available(ctx.boss_u))
end

-- Reach is a centre-to-centre distance. Check both the current position
-- and the first swing so a retreating target cannot spend a short buff.
function fight.can_strike(hero,u,delay)
	if not u or u.los_me==false or u.no_basic_attack then return false end
	local st=Enum.ModifierState.MODIFIER_STATE_DISARMED
	local reach=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
	if (u.no_melee and reach<=325) or (st and NPC.HasState(hero,st)) then return false end
	reach=reach+(NPC.GetHullRadius(hero) or 24)+(u.hull or 24)
	local x,y=origin(hero)
	local dx,dy=u.x-x,u.y-y
	local dt=delay or 0
	return dx*dx+dy*dy<=reach^2 and (dx+dt*(u.vx or 0))^2+(dy+dt*(u.vy or 0))^2<=reach^2
		and fight.volley_target(u,true)
end

function fight.can_drain(hero,units)
	for _,u in ipairs(units) do
		if fight.can_strike(hero,u,0.15) then return true end
	end
	return false
end

function fight.boss_item(ctx,name)
	return ctx.boss_fight and type(name)=="string" and (name=="item_bloodthorn" or name=="item_dagon" or name:match("^item_dagon_%d+$")~=nil)
end

function fight.managed_spell(name)
	return managed[(name:gsub("_dc$", ""))] == true
end
end
