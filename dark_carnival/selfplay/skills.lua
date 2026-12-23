return function(scope)
local now, fight, STATS, run = scope.now, scope.fight, scope.STATS, scope.run
local HERO_PLAN, order, ORDER = scope.HERO_PLAN, scope.order, scope.ORDER

--#region Leveling
local function hero_key(hero)
	return NPC.GetUnitName(hero):gsub("^npc_dota_hero_", "")
end

-- A souvenir opens one ability or a pair. Learn only the first rank of each
-- available part, then resume the existing statistics and fallback plans.
-- Keep hero-specific openers for heroes with their own stance/level rules.
local souvenir_skills={
	kunkka={
		{"captains_wheel","ghostship","torrent"},
		{"tiny_boat","torrent","ghostship"},
		{"sea_legs","torrent","x_marks_the_spot"},
		{"claddish_cutlass","tidebringer"},
	},
	legion_commander={
		{"commanders_warhorn","gladiators_unite"},
		{"pyrebrand","press_the_attack"},
		{"bronze_legion_emblem","overwhelming_odds"},
		{"stonehall_gauntlet","moment_of_courage"},
	},
	dark_seer={
		{"pocket_mirror","wall_of_replica","ion_shell"},
		{"damathryx_belt","surge","ion_shell"},
		{"quantum_knuckles","vacuum","ion_shell"},
		{"ishkafels_kaleidoscope","ion_shell"},
	},
	lina={
		{"splintered_bolt","laguna_blade"},
		{"dancing_dragon","dragon_slave","light_strike_array"},
		{"brightest_core","light_strike_array"},
		{"smoldering_soul","fiery_soul","dragon_slave"},
	},
	kez={
		{"kraws_old_faithful","grappling_claw","raptor_dance"},
		{"shadowhawks_charm","ravens_veil"},
		{"adepts_talon","shodo_sai"},
		{"resonant_uchigatana","echo_slash"},
	},
	shredder={
		{"warped_saw","chakram"},
		{"barbed_plate","reactive_armor","chakram"},
		{"lifeline_chain","timber_chain"},
		{"whirlwind_rig","timber_chain","whirling_death"},
	},
	muerta={
		{"veilwalkers_shroud","pierce_the_veil"},
		{"revenant_charm","the_calling"},
		{"deadeye_flintlocks","dead_shot","gunslinger"},
		{"restless_round","dead_shot","the_calling"},
	},
	techies={
		{"bombastic_ordnance","land_mines"},
		{"medic_spring","suicide"},
		{"spare_coil","reactive_tazer"},
		{"cluster_charge","sticky_bomb"},
	},
	sniper={
		{"training_scope","assassinate"},
		{"drum_magazine","take_aim"},
		{"sawed_off_barrel","headshot"},
		{"flak_bombs","shrapnel"},
	},
	snapfire={
		{"autocannon","mortimer_kisses","scatterblast"},
		{"dragon_shells","scatterblast","mortimer_kisses"},
		{"spread_shooter","lil_shredder"},
		{"sugarsnaps","firesnap_cookie"},
	},
	void_spirit={
		{"dimensional_blade","astral_step"},
		{"aether_echoes","astral_step","aether_remnant"},
		{"rift_aid_kit","dissimilate"},
		{"reverberating_gloves","resonant_pulse"},
	},
	mirana={
		{"sunburst_quiver","solar_flare","celestial_quiver"},
		{"starcallers_sight","starfall"},
		{"moonlit_fletching","arrow"},
		{"moonstrider_saddle","leap"},
	},
	troll_warlord={
		{"hypnotic_salts","battle_trance"},
		{"trick_hatchets","whirling_axes_ranged","whirling_axes_melee"},
		{"berserkers_kit","whirling_axes_ranged","berserkers_rage"},
		{"rage_band","fervor"},
	},
	axe={
		{"raging_rotor","counter_helix"},
		{"red_mist_war_drum","counter_helix","berserkers_call"},
		{"executioners_whetstone","culling_blade","counter_helix"},
		{"bloody_stew","battle_hunger"},
	},
	marci={
		{"springstep_boots","companion_run","unleash"},
		{"tempest_wraps","unleash"},
		{"porters_gauntlets","grapple"},
		{"royal_escort_sash","bodyguard"},
	},
	arc_warden={
		{"attunement_core","tempest_double"},
		{"flux_repulsor","flux"},
		{"double_bubble","magnetic_field"},
		{"blastfire_wraith","spark_wraith"},
	},
	dazzle={
		{"nothl_sigil","nothl_projection"},
		{"dezun_charm","shadow_wave"},
		{"gravediggers_cloak","shallow_grave"},
		{"hexbloom_orchid","poison_touch"},
	},
	ursa={
		{"rampage_paws","earthshock","enrage"},
		{"bear_scouts_sash","fury_swipes"},
		{"dirty_claws","earthshock","fury_swipes"},
		{"sharp_shredders","overpower"},
	},
	oracle={
		{"false_prophets_manuscripts","false_promise"},
		{"wheel_of_fortune","fortunes_end"},
		{"fatespinners_threads","fates_edict","purifying_flames"},
		{"pyromancers_flint","purifying_flames"},
	},
	keeper_of_the_light={
		{"wizards_staff","spirit_form"},
		{"celestial_saddle","illuminate"},
		{"sanctified_shroud","blinding_light"},
		{"prayer_beads","chakra_magic"},
	},
	windrunner={
		{"sunbreeze_twine","shackleshot"},
		{"behemoths_sinew","powershot"},
		{"bladed_fletchettes","windrun"},
		{"scattering_prism","focusfire"},
	},
	mars={
		{"boomstick","spear"},
		{"total_rebuke","gods_rebuke"},
		{"legion_standard","bulwark"},
		{"colosseum","arena_of_blood"},
	},
	dawnbreaker={
		{"gleaming_hammer","celestial_hammer","solar_guardian"},
		{"pulsar_explosion","solar_guardian"},
		{"sunward_armor","fire_wreath","luminosity"},
		{"solar_battery","luminosity"},
	},
	bex={
		{"engorgers_orb","howling_mass"},
		{"bloated_bilesac","cosmic_horrors"},
		{"fertile_wraps","eldritch_grasp","cosmic_horrors"},
		{"curse_whistle","shriek"},
	},
}

local function souvenir_open(hero,key,t)
	local plans=souvenir_skills[key]
	if not plans then return end
	for _,plan in ipairs(plans) do
		if fight.has_relic(hero,plan[1]) then
			for i=2,#plan do
				local name=key.."_"..plan[i]
				local ab=NPC.GetAbility(hero,name.."_dc") or NPC.GetAbility(hero,name)
				if ab and Ability.GetLevel(ab)==0 and not Ability.IsHidden(ab) and Ability.CanBeUpgraded(ab)
					and t>=(run.train_blocked[Entity.GetIndex(ab)] or 0) then
					return ab,plan[1]
				end
			end
		end
	end
end

-- Follows live dc-build-brain winning skill_order first; falls back to HERO_PLAN.abilities when offline or exhausted.
function scope.bex_control(hero,lvl,t)
	if lvl<3 then return end
	local function spell(name)
		return NPC.GetAbility(hero,name.."_dc") or NPC.GetAbility(hero,name)
	end
	local ult=spell("bex_howling_mass")
	if lvl>=6 and ult and not Ability.IsHidden(ult) and Ability.CanBeUpgraded(ult)
		and t>=(run.train_blocked[Entity.GetIndex(ult)] or 0) then return end
	local grip=spell("bex_eldritch_grasp")
	if not grip or Ability.GetLevel(grip)>0 or Ability.IsHidden(grip) or not Ability.CanBeUpgraded(grip)
		or t<(run.train_blocked[Entity.GetIndex(grip)] or 0) then return end
	local q,e=spell("bex_cosmic_horrors"),spell("bex_shriek")
	if not (q and e and Ability.GetLevel(q)>0 and Ability.GetLevel(e)>0) then return end
	if lvl>=4 or fight.has_relic(hero,"deploy_turrets") or fight.has_relic(hero,"supernova") then return grip end
end

local function next_skill(hero)
	local t = now()
	local h_lvl = NPC.GetCurrentLevel(hero)
	local npc_name = NPC.GetUnitName(hero)
	local hkey = hero_key(hero)
	if (hkey=="marci" or hkey=="marci_dc") and h_lvl>=2 then
		local jump
		for i=0,5 do
			local ab=NPC.GetAbilityByIndex(hero,i)
			if ab and not Ability.IsHidden(ab) and Ability.CanBeUpgraded(ab) and t>=(run.train_blocked[Entity.GetIndex(ab)] or 0) then
				local n=(Ability.GetName(ab) or ""):gsub("_dc$","")
				if n=="marci_unleash" then return ab,"marci" end
				if n=="marci_companion_run" and Ability.GetLevel(ab)==0 then jump=ab end
			end
		end
		if jump then return jump,"marci" end
	end
	local skill,relic=souvenir_open(hero,hkey:gsub("_dc$",""),t)
	if skill then return skill,"souvenir "..relic end
	if hkey=="bex" or hkey=="bex_dc" then
		local grip=scope.bex_control(hero,h_lvl,t)
		if grip then return grip,"early grasp" end
	end
	if (hkey=="techies" or hkey=="techies_dc") and h_lvl>=4 then
		-- Unlock a defensive cast before the first automaton. Keep the
		-- ultimate at levels 6/12/18 if a level-up was missed earlier.
		local mines=NPC.GetAbility(hero,"techies_land_mines")
		local w=NPC.GetAbility(hero,"techies_reactive_tazer_dc") or NPC.GetAbility(hero,"techies_reactive_tazer")
		local can_mine=mines and not Ability.IsHidden(mines) and Ability.CanBeUpgraded(mines)
			and h_lvl>=6 and t>=(run.train_blocked[Entity.GetIndex(mines)] or 0)
		if not can_mine and w and Ability.GetLevel(w)==0 and not Ability.IsHidden(w)
			and Ability.CanBeUpgraded(w) and t>=(run.train_blocked[Entity.GetIndex(w)] or 0) then
			return w,"early disarm"
		end
	end
	if hkey=="spirit_breaker" or hkey=="spirit_breaker_dc" then
		local function first(id)
			local nm="spirit_breaker_"..id
			local ab=NPC.GetAbility(hero,nm.."_dc") or NPC.GetAbility(hero,nm)
			if ab and Ability.GetLevel(ab)==0 and not Ability.IsHidden(ab) and Ability.CanBeUpgraded(ab)
				and t>=(run.train_blocked[Entity.GetIndex(ab)] or 0) then return ab end
		end
		-- Regalia needs both Bash and Bulldoze. Don't leave W at zero until level ten.
		local ab=(fight.has_relic(hero,"planeshifting_gauntlets") and first("nether_strike"))
			or first("greater_bash") or (fight.has_relic(hero,"imperators_regalia") and first("bulldoze"))
			or first("charge_of_darkness") or first("bulldoze")
		if ab then return ab,"sb_open" end
	end
	if hkey=="crystal_maiden" or hkey=="crystal_maiden_dc" then
		local function first(id)
			local nm="crystal_maiden_"..id
			local ab=NPC.GetAbility(hero,nm.."_dc") or NPC.GetAbility(hero,nm)
			if ab and Ability.GetLevel(ab)==0 and not Ability.IsHidden(ab)
				and Ability.CanBeUpgraded(ab) and t>=(run.train_blocked[Entity.GetIndex(ab)] or 0) then return ab end
		end
		local ab=(fight.has_relic(hero,"arctic_coat") and first("freezing_field"))
			or (fight.has_relic(hero,"miniature_igloo") and first("frostbite"))
			or first("crystal_nova") or first("frostbite") or first("brilliance_aura")
		if ab then return ab,"cm_open" end
	end
	if hkey=="gyrocopter" or hkey=="gyrocopter_dc" then
		local function first(id)
			local nm="gyrocopter_"..id
			local ab=NPC.GetAbility(hero,nm.."_dc") or NPC.GetAbility(hero,nm)
			if ab and Ability.GetLevel(ab)==0 and not Ability.IsHidden(ab)
				and Ability.CanBeUpgraded(ab) and t>=(run.train_blocked[Entity.GetIndex(ab)] or 0) then return ab end
		end
		local radio=fight.has_relic(hero,"aviators_radio")
		local early_r=radio or fight.has_relic(hero,"wingmans_badge")
		local ab=(early_r and first("call_down")) or (radio and first("homing_missile"))
			or (fight.has_relic(hero,"rocket_rig") and first("rocket_barrage"))
			or first("flak_cannon") or first("rocket_barrage") or first("homing_missile")
		if ab then return ab,"gyro_open" end
	end
	if hkey=="hoodwink" or hkey=="hoodwink_dc" then
		local function learn(id,first)
			local nm="hoodwink_"..id
			local ab=NPC.GetAbility(hero,nm) or NPC.GetAbility(hero,nm.."_dc")
			if ab and (not first or Ability.GetLevel(ab)==0) and not Ability.IsHidden(ab)
				and Ability.CanBeUpgraded(ab) and t>=(run.train_blocked[Entity.GetIndex(ab)] or 0) then return ab end
		end
		local has=fight.hw_relic
		local calt=has(hero,"conifer_caltrops")
		local net=has(hero,"bandits_net")
		local lens=has(hero,"squirrel_scope")
		local seed=has(hero,"seed_repeater")
		if calt or net or lens or seed then
			local ab=(lens and learn("sharpshooter",true)) or (net and learn("bushwhack",true))
				or learn("acorn_shot",true) or (calt and learn("scurry",true)) or learn("bushwhack",true)
				or learn("scurry",true) or learn("sharpshooter") or (net and not calt and learn("bushwhack"))
				or learn("acorn_shot") or (calt and learn("scurry"))
			if ab then return ab,"hw_relic" end
		end
	end
	if hkey=="venomancer" or hkey=="venomancer_dc" then
		-- Unlock the whole kit before repeating E/W from the statistics build.
		for _,name in ipairs({"venomancer_noxious_plague","venomancer_plague_ward","venomancer_snakekiss","venomancer_venomous_gale"}) do
			local ab=NPC.GetAbility(hero,name) or NPC.GetAbility(hero,name.."_dc")
			if ab and Ability.GetLevel(ab)==0 and not Ability.IsHidden(ab) and Ability.CanBeUpgraded(ab)
				and t>=(run.train_blocked[Entity.GetIndex(ab)] or 0) then return ab,"veno_open" end
		end
	end
	if hkey=="largo" or hkey=="largo_dc" then
		local ult=NPC.GetAbility(hero,"largo_amphibian_rhapsody") or NPC.GetAbility(hero,"largo_amphibian_rhapsody_dc")
		if ult and Ability.GetLevel(ult)==0 and not Ability.IsHidden(ult) and Ability.CanBeUpgraded(ult)
			and t>=(run.train_blocked[Entity.GetIndex(ult)] or 0) then return ult,"largo_rescue" end
	end
	-- Largo's trainable skills are cast by fight.largo_step (only skipped by the generic caster),
	-- so NEVER block leveling Frogstomp / Croak of Genius / Catchy Lick / Amphibian Rhapsody!
	local is_invoker = hkey == "invoker"
	-- Invoker's orbs and Invoke are OUR play tools: they must be leveled even though the
	-- generic caster never presses them (they are in SKIP for cast purposes only).
	-- Invoked spells are NOT trainable by hand at all: never spend a point on them.
	local INVOKED_SPELLS = {
		invoker_sun_strike = true, invoker_cataclysm = true, invoker_chaos_meteor = true,
		invoker_emp = true, invoker_tornado = true, invoker_deafening_blast = true,
		invoker_cold_snap = true, invoker_forge_spirit = true, invoker_alacrity = true,
		invoker_ghost_walk = true, invoker_ice_wall = true,
	}
	local function invoke_locked(nm)
		if not is_invoker or not nm then return false end
		local ln = nm:lower()
		if ln:find("_dc$") then ln = ln:gsub("_dc$", "") end
		if INVOKED_SPELLS[ln] then return true end
		return false
	end
	local function train_skipped(nm)
		if not nm or nm == "" then return false end
		local ln = nm:lower()
		if ln:gsub("_dc$","")=="marci_companion_run" then return false end
		if ln:find("largo", 1, true) and (ln:find("frogstomp", 1, true) or ln:find("croak", 1, true)
			or ln:find("lick", 1, true) or ln:find("amphibian", 1, true) or ln:find("rhapsody", 1, true)) then
			return false
		end
		if is_invoker and (ln:find("^invoker_quas") or ln:find("^invoker_wex")
			or ln:find("^invoker_exort") or ln:find("^invoker_invoke")) then
			return false -- orbs are levelable play tools; invoke must be trained, never skipped
		end
		return fight.skipped(nm)
	end

	-- 1) Live dc-build-brain skill_order (exact order used by winners at this difficulty)
	local view = STATS and STATS.view and STATS.view(npc_name) or nil
	local sorder = view and view.data and view.data.skill_order
	if type(sorder) == "table" and #sorder > 0 then
		local by_name = {}
		local spent = 0
		local counted = {}
		for i = 0, 23 do
			local ab = NPC.GetAbilityByIndex(hero, i)
			if ab and not Ability.IsHidden(ab) then
				local nm = Ability.GetName(ab)
				if nm and nm ~= "" and not nm:find("^seasonal_") then
					by_name[nm] = ab
					local base = nm:gsub("_dc$", "")
					if not by_name[base] then by_name[base] = ab end
				end
			end
		end
		local function resolve_ab(raw)
			if type(raw) ~= "string" then return nil end
			return by_name[raw] or by_name[raw:gsub("_dc$", "")] or by_name[raw .. "_dc"]
		end
		for _, raw in ipairs(sorder) do
			local ab = resolve_ab(raw)
			if ab and not counted[ab] then
				counted[ab] = true
				spent = spent + Ability.GetLevel(ab)
			end
		end
		local free = math.max(1, Hero.GetAbilityPoints(hero) or 1)
		local win_end = math.min(#sorder, spent + free)
		local function pick_from_range(limit)
			local want, chosen, chosen_ult = {}, nil, false
			for i = 1, limit do
				local ab = resolve_ab(sorder[i])
				if ab then
					want[ab] = (want[ab] or 0) + 1
					local cur_lvl = Ability.GetLevel(ab)
					if want[ab] > cur_lvl then
						local idx = Entity.GetIndex(ab)
						local blocked = run.train_blocked[idx]
						local nm = Ability.GetName(ab) or ""
						local is_dead_talent = nm:find("^special_bonus") ~= nil and nm:find("^special_bonus_attributes") == nil
						local skip_early = train_skipped(nm) and h_lvl < 12
						if (not is_dead_talent) and Ability.CanBeUpgraded(ab) and not (blocked and t < blocked) and not skip_early and not invoke_locked(nm) then
							local is_ult = Ability.IsUltimate(ab)
							if not chosen or (is_ult and not chosen_ult) then
								chosen, chosen_ult = ab, is_ult
							end
						end
					end
				end
			end
			return chosen
		end
		local brain_pick = pick_from_range(win_end) or (win_end < #sorder and pick_from_range(#sorder) or nil)
		if brain_pick then
			return brain_pick, "brain"
		end
	end

	-- 2) Fallback: ultimate first, then HERO_PLAN spells in order, then damaging spells, talents last.
	local plan = HERO_PLAN[hkey]
	local order_of = {}
	if plan then
		for i, name in ipairs(plan.abilities) do order_of[name] = i end
	end
	local best, best_rank
	for i = 0, 23 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		local blocked = ab and run.train_blocked[Entity.GetIndex(ab)]
		if ab and Ability.CanBeUpgraded(ab) and not Ability.IsHidden(ab) and not (blocked and t < blocked) and not invoke_locked(Ability.GetName(ab)) then
			local name = Ability.GetName(ab)
			local short = name:gsub("^dc_", ""):gsub("^" .. hkey .. "_", ""):gsub("_dc$", "")
			local rank
			if name:find("^special_bonus_attributes") then
				rank = 700
			elseif name:find("^special_bonus") then
				-- Regular Dota hero talents are disabled server-side in Dark Carnival Act 2 (prevents lvl 24+ order 11 spam)
				rank = nil
			elseif name:find("^seasonal_") then
				rank = nil
			elseif train_skipped(name) then
				-- Reserve early ranks for skills the hero can use directly.
				rank = h_lvl >= 12 and 950 or nil
			elseif Ability.IsUltimate(ab) then
				rank = 0
			elseif order_of[short] then
				-- a point in every planned spell before maxing any: hordes need the AoE early
				local level = Ability.GetLevel(ab)
				rank = level == 0 and (10 + order_of[short]) or (20 + order_of[short] * 10 + level)
			else
				local info = fight.spell_info(ab)
				local damaging = info and (info.kind == "around" or info.kind == "ground" or info.kind == "line" or info.kind == "unit")
				-- one point everywhere first, then the damage spells
				rank = (Ability.GetLevel(ab) == 0 and 50 or 100) + (damaging and 0 or 50) + Ability.GetLevel(ab) * 5 + i
			end
			if rank and (not best_rank or rank < best_rank) then best, best_rank = ab, rank end
		end
	end
	return best, "plan"
end

-- The server can turn a point down (hero level gates, between stages); when the points don't
-- move, that spell waits 10 s and the next one gets a turn.
-- At the entrance the shop/award UI can reject every training order until
-- the prize response arrives. Do not mark the preferred spell as failed just
-- before the souvenir appears. Keep a timeout for incomplete HUD snapshots.
local function waiting_for_prize(hero,t)
	if NPC.GetCurrentLevel(hero)~=1 then return false end
	local obj=run.objectives or {}
	if obj.Survive==false or obj.DefeatBoss==false or (run.encounter or ""):find("^combat_") then return false end
	local wait=run.skill_prize
	if not wait or wait.hero~=hero or t<wait.start then
		wait={hero=hero,start=t}
		run.skill_prize=wait
	end
	if wait.done or t-wait.start>=14 then return false end
	if obj.ClaimDoorPrize==false then
		wait.last=t
		return true
	end
	if not wait.last and not run.in_airlock and obj.ClaimDoorPrize==nil and (run.encounter or "")~="" then return false end
	if t-(wait.last or wait.start)<1.12 then
		if not wait.poll or t>=wait.poll then
			wait.poll=t+0.12
			for _,mod in ipairs(NPC.GetModifiers(hero) or {}) do
				local name=Modifier.GetName(mod) or ""
				if name:find("^modifier_item_dark_carnival_relic_") or name:find("^modifier_dark_carnival_relic_") then
					wait.done=true
					return false
				end
			end
		end
		return true
	end
	wait.done=true
	return false
end

local function level_up(hero)
	local points = Hero.GetAbilityPoints(hero)
	local last = run.last_train
	local t=now()
	if last and t>=last.t and t-last.t<0.6 then return false end
	if last and t>=last.t then
		-- Earning another skill point while a train order is in flight is
		-- normal. Check the ability itself, not just the unspent point count.
		local live=last.name and NPC.GetAbility(hero,last.name)
		local same=live and Entity.GetIndex(live)==last.index
		local lvl=same and Ability.GetLevel(live)
		local confirmed=(lvl and last.level and lvl>last.level) or (not same and points<last.points)
		if confirmed then
			if run.train_fails then run.train_fails[last.index]=nil end
			run.train_blocked[last.index]=nil
			if Log and Log.Write and same then
				Log.Write(string.format("[SelfPlay] Изучено %s ур.%d",last.name,lvl))
			end
		elseif points>0 then
			run.train_fails=run.train_fails or {}
			local fc=(run.train_fails[last.index] or 0)+1
			run.train_fails[last.index]=fc
			run.train_blocked[last.index]=t+(fc==1 and 1.2 or fc==2 and 5 or fc==3 and 15 or 60)
		end
	end
	run.last_train = nil
	if points <= 0 or waiting_for_prize(hero,t) then return false end
	local ab, src_tag = next_skill(hero)
	if not ab then return false end
	local name,level=Ability.GetName(ab),Ability.GetLevel(ab)
	if order(ORDER.DOTA_UNIT_ORDER_TRAIN_ABILITY, nil, nil, ab)==false then return false end
	run.last_train={index=Entity.GetIndex(ab),points=points,t=t,name=name,level=level}
	if Log and Log.Write then
		Log.Write(string.format("[SelfPlay] Прокачка: %s -> ур.%d (%s)",
			tostring(name or "?"), math.floor((level or 0) + 1),
			src_tag=="marci" and "Marci" or src_tag=="sb_open" and "Spirit Breaker" or src_tag=="gyro_open" and "Gyrocopter" or src_tag == "hw_relic" and "Hoodwink souvenir" or src_tag == "veno_open" and "Venomancer" or (src_tag and src_tag:find("^souvenir ")) and src_tag or (src_tag == "brain" and "dc-build-brain" or "HERO_PLAN")))
	end
	return true
end
--#endregion

scope.hero_key = hero_key
scope.level_up = level_up
end
