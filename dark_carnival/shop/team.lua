return function(scope)
local B, use, STATS, hero_key = scope.B, scope.use, scope.STATS, scope.hero_key
local affix_set, augment_worth, grid_open, buyer = scope.affix_set, scope.augment_worth, scope.grid_open, scope.buyer
local net, read_grid, hero_profile, inventory_state = scope.net, scope.read_grid, scope.hero_profile, scope.inventory_state

--#region Team Synergy & Socket Tools
-- Zero new top-level locals: all helpers & tables live on `B` to preserve Lua 5.4's 200-local headroom.
B.TEAM = use("assets.dc_team")

-- Non-stacking team auras / debuffs:
--   dup        = multiplier penalty when an ally already owns it
--   core_diff3 = high-impact team aura boosted on Diff 3+ for the designated role when missing from team
B.TEAM_AURAS = {
	item_pipe = {dup = 0.55, need_role = "SUPPORT_HEAL", also_role = "TANK_AURA", core_diff3 = true, non_attacker = true},
	item_crimson_guard = {dup = 0.55, need_role = "TANK_AURA", also_role = "SUPPORT_HEAL", core_diff3 = true, non_attacker = true},
	item_vladmir = {dup = 0.56, need_role = "SUPPORT_HEAL", also_role = "TANK_AURA", core_diff3 = true, non_attacker = true},
	item_guardian_greaves = {dup = 0.58, need_role = "SUPPORT_HEAL", core_diff3 = true, boots = true},
	item_assault = {dup = 0.62, need_role = "TANK_AURA", also_role = "CARRY_BOSS", core_diff3 = true, boss_debuff_rnd = 8},
	item_shivas_guard = {dup = 0.66, need_role = "TANK_AURA", also_role = "SUPPORT_HEAL", boss_debuff_rnd = 8},
	item_veil_of_discord = {dup = 0.60, part_exempt = "item_bloodstone"},
	item_desolator = {dup = 0.64, need_role = "CARRY_BOSS", also_role = "TANK_AURA", boss_debuff_rnd = 8, phys_only = true},
	item_bloodthorn = {dup = 0.72, need_role = "CARRY_BOSS", also_role = "CARRY_AOE", boss_debuff_rnd = 8},
	item_ristuls_devotion = {dup = 0.64},
	item_boots_of_bearing = {dup = 0.62, family = "bearing"},
	item_dc_boots_of_bearing = {dup = 0.62, family = "bearing"},
	item_wraith_pact = {dup = 0.56, need_role = "SUPPORT_HEAL"},
}

B.DIFF4_MOBILITY_ITEMS = {
	item_blink = "item_blink",
	item_arcane_blink = "item_arcane_blink",
	item_swift_blink = "item_swift_blink",
	item_overwhelming_blink = "item_overwhelming_blink",
	item_recipe_arcane_blink = "item_arcane_blink",
	item_recipe_swift_blink = "item_swift_blink",
	item_recipe_overwhelming_blink = "item_overwhelming_blink",
	item_wind_waker = "item_wind_waker",
	item_recipe_wind_waker = "item_wind_waker",
}

B.IMMOBILE_HEROES = {
	sniper = true, crystal_maiden = true, venomancer = true, dazzle = true,
	oracle = true, lina = true, muerta = true,
	keeper_of_the_light = true, gyrocopter = true, invoker = true, bex = true,
	axe = true, legion_commander = true, largo = true, dark_seer = true,
	kunkka = true, snapfire = true,
}

B.SYNERGY_ITEMS = {
	spell = {
		item_octarine_core = true, item_kaya_and_sange = true, item_yasha_and_kaya = true,
		item_dc_trident = true, item_bloodstone = true, item_shivas_guard = true,
		item_ethereal_blade = true, item_refresher = true, item_ultimate_scepter = true,
		item_crellas_crozier = true, item_parasma = true, item_dagon_5 = true,
		item_dagon_4 = true, item_dagon_3 = true, item_veil_of_discord = true,
	},
	phys = {
		item_greater_crit = true, item_satanic = true, item_butterfly = true,
		item_mjollnir = true, item_bloodthorn = true, item_monkey_king_bar = true,
		item_skadi = true, item_assault = true, item_desolator = true,
		item_nullifier = true, item_silver_edge = true, item_berserkers_sabatons = true,
		item_treads_of_ermacor = true, item_slippers_of_the_abyss = true, item_swift_blink = true,
	},
	tank = {
		item_heart = true, item_shivas_guard = true, item_crimson_guard = true,
		item_pipe = true, item_eternal_shroud = true, item_blade_mail = true,
		item_assault = true, item_satanic = true, item_bloodstone = true,
		item_dc_giants_ring = true, item_ristuls_devotion = true, item_black_king_bar = true,
	},
	summon = {
		item_vladmir = true, item_assault = true, item_boots_of_bearing = true,
		item_dc_boots_of_bearing = true, item_octarine_core = true, item_refresher = true,
		item_conjurers_catalyst = true, item_dc_conjurers_catalyst = true,
		item_necronomicon_4 = true, item_necronomicon_3 = true, item_dc_ofrenda = true,
	},
}

function B.match_difficulty()
	return tonumber(STATS and STATS.read_difficulty and STATS.read_difficulty()) or 1
end

-- Rhapsody replaces Largo's attacks. Filter the completed purchase, not
-- shared parts such as Blades of Attack in Vladmir's Offering.
local attack_crits = {
	item_lesser_crit=true, item_greater_crit=true, item_dc_imp_claw=true,
	item_imp_claw=true, item_dc_khanda=true, item_khanda=true,
}
function B.largo_crit(name)
	if type(name)~="string" then return false end
	if name:sub(1,12)=="item_recipe_" then name="item_"..name:sub(13) end
	if not attack_crits[name] then return false end
	local key=hero_key()
	return key=="largo" or key=="largo_dc"
end

-- Allow defensive Blink / Wind Waker on Diff 4-5 for immobile heroes ONLY when confirmed top-WR by dc-build-brain.
function B.is_banned_item(name, v)
	if not name then return true end
	if B.purchase_block(name) then return true end
	if not B.NEVER_BUY[name] then return false end
	local mob_target = B.DIFF4_MOBILITY_ITEMS[name]
	if not mob_target then return true end
	if B.match_difficulty() < 4 then return true end
	if not B.IMMOBILE_HEROES[hero_key()] then return true end
	v = v or B.stats_view()
	if not (v and v.data and (v.data.games or 0) >= 20) then return true end
	if v.path and B.path_step(v, mob_target) then return false end
	local ss = B.smart_step(v, mob_target)
	if ss and (ss.rank or 99) <= 8 and (ss.delta or 0) >= 0.02 then return false end
	local it = B.item_stat(v, mob_target)
	local bwr = v.data.wr or 0.5
	if it and (it.n or 0) >= 20 and (it.rate or 0) >= 0.12 and it.wr and it.wr >= bwr + 0.025 then
		return false
	end
	return true
end

-- Scan all teammates' inventories (0..8) for non-stacking team auras/debuffs (cached 0.5s).
-- Only shared auras belong here. The soft penalties for personal debuffs stay separate.
local aura_family={
	item_vladmir="vladmir",item_ristuls_devotion="vladmir",item_wraith_pact="vladmir",
	item_mekansm="greaves",item_guardian_greaves="greaves",
	item_ancient_janggo="bearing",item_boots_of_bearing="bearing",
	item_pipe="pipe",item_crimson_guard="crimson",item_assault="assault",item_shivas_guard="shiva",
}
local function family(name)
	if type(name)~="string" then return end
	if name:sub(1,8)=="item_dc_" then name="item_"..name:sub(9) end
	return aura_family[name] or aura_family[(name:gsub("_dc$",""))]
end

-- Only pursue the optional mask route after the normal build is established.
local function safe_slippers()
	if not scope.ACH.is_target_relic("item_slippers_of_the_abyss") then return false end
	if B.count_owned("item_phase_boots")==0 or B.count_owned("item_armlet")>0
		or B.count_owned("item_berserkers_sabatons")>0 or B.count_owned("item_slippers_of_the_abyss")>0 then return false end
	local hero=Heroes.GetLocal()
	if not hero then return false end
	local cores=0
	for slot=0,5 do
		local item=NPC.GetItemByIndex(hero,slot)
		local id=item and Ability.GetName(item)
		local data=id and scope.ITEM_DATA[id]
		if data and not data.boots and id~="item_mask_of_madness" and id~="item_dc_mask_of_madness"
			and B.is_cap_item(id,item) and not B.is_raw_component(id) and (data.c or 0)>=1500 then
			cores=cores+1
			if cores>=2 then return true end
		end
	end
	return false
end

-- Keep opportunistic aura purchases atomic. A pinned, planned aura can
-- progress in stages while no teammate owns the aura or its upgrades.
function B.allow_partial_aura(o,money,c)
	if not o or family(o.item)~="vladmir" then return true end
	local has,n=B.scan_ally_auras()
	if has.vladmir then return false end
	local total=math.max(o.parent_cost or o.cost or 0,o.parts_sum or 0)
	if n<2 or (total>0 and (money or 0)>=total) then return true end
	return o.pinned and c~=nil and B.meta_grade(c,o)>0 and not B.sustain_conflict(c,o)
		and not B.plan_covered(c,o) and B.partial_useful(c,o,money or 0,B.is_final_shop()) or false
end

-- RelicRestriction in npc_items_relics.txt, independent of RelicHero.
local restriction={side_gunner=true,admirals_cutlass=false,nishai_totem=false,dark_rift_scythe=false}
local conflicts={berserkers_blood="gorgons_gem",gorgons_gem="berserkers_blood"}
local disabled={unicycle=true,monkeys_paw=true,riftshadow_crystal=true}
local restricted,owner={},{}
local function restrict(name)
	restricted[name]=name
	restricted["item_dark_carnival_relic_"..name]=name
	restricted["item_dc_relic_"..name]=name
end
for _,list in ipairs({restriction,conflicts,disabled}) do for name in pairs(list) do restrict(name) end end
-- Use the lobby's existing collection index, not RelicHero. General drops
-- such as Side Gunner have a RelicHero too. Seed Repeater grants its own
-- attack proc and does not require the hero to know Acorn Shot.
for key,names in pairs(use("assets.dc_shared").collection_souvenirs or {}) do
	for _,name in ipairs(names) do
		if name~="seed_repeater" then restrict(name);owner[name]=key end
	end
end
function B.skip_souvenir(name)
	local key=restricted[name]
	if not key then return false end
	if disabled[key] then return true end
	local hero=Heroes.GetLocal()
	if not hero then return false end
	if owner[key] then return hero_key():gsub("_dc$","")~=owner[key] end
	if conflicts[key] then return use("assets.dc_fight").has_relic(hero,conflicts[key]) end
	local ranged=NPC.IsRanged(hero)
	return ranged~=nil and ranged~=restriction[key]
end

function B.purchase_block(name,refresh)
	if B.largo_crit(name) then return "largo_crit" end
	if type(name)~="string" then return end
	if name:sub(1,12)=="item_recipe_" then name="item_"..name:sub(13) end
	if B.excluded and B.excluded(name) then return "user_ban" end
	if name=="item_cyclone" or name=="item_wind_waker" then
		-- Combat uses these for self-dodge. Early purchases require a matching
		-- build or a user preference. Never buy a second separate cyclone.
		if B.count_owned("item_wind_waker")>0 then return "covered" end
		local key=hero_key():gsub("_dc$","")
		local bias=B.loadout(key)
		if not B.wanted(name) and not (bias and bias.meta and
			(bias.meta_index[name] or bias.meta_index.item_wind_waker or
			(name=="item_cyclone" and (B.current_round()>=10 or (key=="ursa" and B.current_round()>=6))))) then
			return "branch"
		end
	end
	if B.kunkka_sabre() then
		if name=="item_harpoon" or name=="item_dragon_lance" then return "keep_sabre" end
		if name=="item_echo_sabre" and NPC.GetItem(Heroes.GetLocal(),"item_dragon_lance",true) then return "lance_owned" end
	end
	if B.skip_souvenir(name) then return "skip_souvenir" end
	if name=="item_mask_of_madness" or name=="item_dc_mask_of_madness"
		or name=="item_slippers_of_the_abyss" or name=="item_dc_slippers_of_the_abyss" then
		local key=hero_key()
		local reason=(key=="venomancer" or key=="venomancer_dc") and "veno_mom"
			or (key=="snapfire" or key=="snapfire_dc") and "snap_mom"
		if reason and not safe_slippers() then return reason end
	end
	local group=family(name)
	if group and B.scan_ally_auras(refresh)[group] then return "ally_aura" end
	if name:find("^item_dc_craft_%d+$") and B.scan_ally_auras(refresh).vladmir
		and (B.count_owned("item_lifesteal")>0 or B.count_owned("item_buckler")>0 or B.count_owned("item_vladmir")>0) then
		return "unverified_aura"
	end
end

function B.target_relic(name)
	return scope.ACH.is_target_relic(name) and not B.purchase_block(name)
end

function B.scan_ally_auras(refresh)
	local t = os.clock()
	local c = B._ally_aura_c
	local hero = Heroes.GetLocal()
	if not refresh and c and c.hero==hero and t < c.until_t then return c.has, c.team_size end
	local has_map, team_sz, owners = {}, 1, {}
	local fight=use("assets.dc_fight")
	if hero and Entity.IsEntity(hero) then
		local my_team = Entity.GetTeamNum(hero)
		local ok_h, all_h = pcall(Heroes.GetAll)
		if ok_h and type(all_h) == "table" then
			for _, h in ipairs(all_h) do
				if h and h ~= hero and Entity.IsEntity(h) and Entity.GetTeamNum(h) == my_team and not (NPC.IsIllusion and NPC.IsIllusion(h))
					and not (fight and fight.is_double and fight.is_double(h)) then
					team_sz = team_sz + 1
					for slot = 0, 14 do
						local it = NPC.GetItemByIndex(h, slot)
						if it then
							local ok_n, inm = pcall(Ability.GetName, it)
							if ok_n and type(inm) == "string" and inm ~= "" then
								has_map[inm] = (has_map[inm] or 0) + 1
								local group=family(inm)
								if group then
									has_map[group]=true
									owners[group]=(NPC.GetUnitName(h) or "?").."/"..inm
								end
							end
						end
					end
				end
			end
		end
	end
	-- A live aura is also evidence when the carrier is swapping slots.
	if hero and Entity.IsEntity(hero) and not has_map.vladmir then
		local upgraded=NPC.HasModifier(hero,"modifier_item_ristuls_devotion_aura")
		if (upgraded or NPC.HasModifier(hero,"modifier_item_vladmir_aura")) then
			local own=false
			for i=0,8 do
				local it=NPC.GetItemByIndex(hero,i)
				local id=it and Ability.GetName(it)
				if family(id)=="vladmir" and (not upgraded or id:find("ristuls",1,true)) then own=true;break end
			end
			if not own then has_map.vladmir=true;owners.vladmir=upgraded and "Ristul (aura)" or "Vladmir (aura)" end
		end
	end
	B._ally_aura_c = {hero=hero,until_t = t + 0.5, has = has_map, team_size = team_sz, owners=owners}
	return has_map, team_sz
end

-- True when THIS hero is the designated carrier for a missing team aura (Diff 3+) OR boss-debuff (Round 8+!).
function B.team_aura_wanted(name, prof, counts)
	local spec = B.TEAM_AURAS[name]
	if not spec then return false end
	local diff = B.match_difficulty()
	local rnd = B.current_round and B.current_round() or 0
	local want_core = spec.core_diff3 and diff >= 3
	local want_debuff = spec.boss_debuff_rnd and rnd >= spec.boss_debuff_rnd
	if not want_core and not want_debuff then return false end
	if spec.phys_only and prof and not prof.attacker then return false end
	local hero = Heroes.GetLocal()
	if not hero then return false end
	local ally_has, team_sz = B.scan_ally_auras()
	if team_sz < 2 or ally_has[name] or ally_has[family(name)] or B.same_count(counts, name) > 0 then return false end
	if spec.boots then
		-- Don't force Greaves onto an attacker or onto someone who already committed to T2/T3 non-arcane boots
		if prof and prof.attacker then return false end
		local branch = B.owned_boot_branch(counts)
		if branch and branch ~= "arcane" then return false end
		if use("assets.dc_fight").has_relic(hero,"berserkers_blood") then return false end
	end
	if spec.non_attacker then
		-- Never force Pipe / Crimson Guard / Vladmir onto attacker tanks (LC / Mars / Sven / Kunkka / Dawnbreaker):
		-- they carry Assault / Satanic / Crit, not passive support auras; also wait until round 3+ so boots + first core come first.
		if prof and prof.attacker then return false end
		local rnd = B.current_round and B.current_round() or 0
		if rnd > 0 and rnd < 3 then return false end
	end
	if name == "item_assault" and prof and not prof.attacker and NPC.IsRanged(hero) then return false end
	local my_role, _, by_role = B.TEAM.roles(hero)
	if my_role == spec.need_role then return true end
	if spec.also_role and my_role == spec.also_role and (not by_role or not by_role[spec.need_role]) then return true end
	return false
end

-- Apply team aura deduplication (0.55..0.66x on ally dupes) and Diff 3+ missing aura boost (+0.40).
function B.team_aura_adjust(name, mult, tag, is_core, parent, prof, counts)
	local spec = B.TEAM_AURAS[name]
	if not spec then return mult, tag, is_core, false end
	local ally_has, team_sz = B.scan_ally_auras()
	if team_sz < 2 then return mult, tag, is_core, false end
	if ally_has[family(name)] then return 0,"ally_aura",false,false end
	if ally_has[name] then
		-- Still allow buying Veil strictly as a direct component for Bloodstone
		if spec.part_exempt and parent == spec.part_exempt then
			return mult, tag, is_core, false
		end
		return mult * spec.dup, tag .. "+ally_dup", false, false
	end
	if B.team_aura_wanted(name, prof, counts) then
		local boosted = math.min(1.75, math.max(mult, 1.04) + 0.40)
		return boosted, tag .. "+team_aura", true, true
	end
	return mult, tag, is_core, false
end

local relic_role={
	side_gunner="phys",admirals_cutlass="phys",dark_rift_scythe="phys",berserkers_blood="phys",
	gorgons_gem="spell",aviators_radio="spell",wingmans_badge="spell",nishai_totem="spell",
	supernova="tank",veil_of_avernus="tank",holy_persuasion="summon",death_ward="summon",
	chaotic_sacrifice="summon",juxtapose="summon",deploy_turrets="summon",
	moon_glaive="phys",blade_dance="phys",tag_team="phys",healing_hammer="phys",
	napalm_array="phys",gatling_core="phys",lightning_hands="phys",seed_repeater="phys",
	kazurai_katana="phys",tailwind="phys",mark="phys",
	chilling_cane="spell",rocket_rig="spell",arctic_coat="spell",arcane_bolt="spell",flak_bombs="spell",
	aether_echoes="spell",autocannon="spell",wheel_of_fortune="spell",ishkafels_kaleidoscope="spell",
	aggrons_lucky_tibia="spell",frostbite_skull="spell",sun_beam="spell",caustic_finale="spell",
	barbed_plate="tank",counter_helix="tank",kraken_shell="tank",bristleback="tank",
	strygwyrs_tooth="tank",jaw_of_the_vile="tank",wild_raptors="summon",froglings="summon",bone_guard="summon",
}

-- A zero fit is a real exclusion. Soft penalties stay separate from the
-- achievement bonus and from the player's own controls.
function B.souvenir_fit(key,prof)
	if B.skip_souvenir(key) then return 0 end
	local hero=Heroes.GetLocal()
	if hero and use("assets.dc_fight").has_relic(hero,key) then return 0 end
	if key=="kraken_shell" and B.kunkka_sabre() then return 1.45 end
	if not prof then return 1 end
	local role=(B.pve_profiles[prof.hero or hero_key()] or {})[1]
	if key=="berserkers_blood" then
		if prof.pressure or not prof.attacker then return 0 end
		return (prof.primary=="str" and prof.surv) and 0.97 or 0.58
	elseif key=="gorgons_gem" then
		if prof.primary=="str" then return 0 end
		if prof.dry or prof.pressure then return 0.48 end
		return prof.attacker and 0.65 or 1.12
	elseif key=="veil_of_avernus" and prof.pressure then return 0.80
	elseif key=="old_pebble" then
		if prof.attacker and prof.primary~="str" then return B.current_round()<8 and 0.58 or 0.86 end
		return role=="frontline" and 1.08 or 0.90
	elseif prof.dry and (key=="chilling_cane" or key=="frenzied_whistle") then return 0.54 end
	local group=relic_role[key]
	if not group then return 1 end
	local fit=1
	if group=="phys" then fit=prof.attacker and 1.16 or 0.76
	elseif group=="spell" then fit=prof.attacker and 0.83 or 1.12
	elseif group=="tank" then fit=(role=="frontline" or prof.surv or prof.pressure) and 1.18 or 0.94
	elseif group=="summon" and role=="summon" then fit=1.18 end
	return fit+math.min(0.15,(B.run_vector()[group] or 0)*0.05)
end

function B.souvenir_conflict(key,selected)
	return selected and (selected[key] or selected[conflicts[key]])
end

-- A freshly read socket snapshot supersedes the timed cache. Never infer
-- ownership from Abilities.GetAll(), which also lists loose and ally affixes.
function B.run_vector(by_item)
	local t = os.clock()
	local c = B._run_vec_c
	local hero = Heroes.GetLocal()
	if not by_item and c and c.hero==hero and c.changed==B.socket_changed_at and t < c.until_t then return c.vec end
	local vec = {spell = 0, phys = 0, tank = 0, summon = 0,held={},affixes={}}
	if hero and Entity.IsEntity(hero) then
		local held=vec.held
		local function classify_text(s)
			if not s or s == "" then return end
			local ls = s:lower():gsub("^item_dark_carnival_affix_","")
			if ls:match("^eldritch_") or ls:match("^event_npc_") then return end
			local linked=B.augment_relic(ls)
			if linked then
				local role=relic_role[linked]
				if role and held[linked] then vec[role]=vec[role]+1 end
				return
			end
			local key=ls:match("^modifier_item_dark_carnival_relic_(.+)$") or ls:match("^modifier_dark_carnival_relic_(.+)$")
				or ls:match("^modifier_item_dark_carnival_souvenir_(.+)$")
			if key then
				if not scope.ITEM_IDS["item_dark_carnival_relic_"..key] or held[key] then return end
				if B.skip_souvenir(key) then held[key]=true;return end
				held[key]=true
				if relic_role[key] then
					local role=relic_role[key]
					vec[role]=vec[role]+1
					return
				end
			end
			local spell_life=ls:find("spell_lifesteal",1,true)
			if ls:find("spell", 1, true) or ls:find("magic", 1, true) or ls:find("cooldown", 1, true)
				or ls:find("cdr", 1, true) or ls:find("cast_range", 1, true) or ls:find("aoe", 1, true)
				or ls:find("mana", 1, true) or ls:find("arcane", 1, true) or ls:find("octarine", 1, true)
				or ls:find("kaya", 1, true) or ls:find("%f[%a]int%f[%A]") or ls:find("intellect",1,true)
				or ls:find("bex_eldritch_grasp",1,true) or ls:find("rocket_barrage",1,true) or ls:find("homing_missile",1,true) then
				vec.spell = vec.spell + 1
			end
			if ls:find("attack", 1, true) or ls:find("crit", 1, true) or ls:find("cleave", 1, true)
				or (ls:find("lifesteal",1,true) and not spell_life) or ls:find("%f[%a]agi%f[%A]") or ls:find("agility",1,true)
				or ls:find("physical", 1, true) or ls:find("flak", 1, true) or ls:find("marksman", 1, true) then
				vec.phys = vec.phys + 1
			end
			if ls:find("armor", 1, true) or ls:find("health", 1, true) or ls:find("hp_", 1, true)
				or ls:find("reflect", 1, true) or ls:find("shield", 1, true) or ls:find("resist", 1, true)
				or ls:find("regen", 1, true) or ls:find("tank", 1, true) or ls:find("block", 1, true)
				or ls:find("counter_helix", 1, true) or ls:find("berserkers_call", 1, true) then
				vec.tank = vec.tank + 1
			end
			if ls:find("%f[%a]ward%f[%A]") or ls:find("summon", 1, true) or ls:find("totem", 1, true)
				or ls:find("illusion", 1, true) or ls:find("clone", 1, true) or ls:find("golem", 1, true)
				or ls:find("forge_spirit", 1, true) or ls:find("plague_ward", 1, true) or ls:find("eidolon", 1, true) then
				vec.summon = vec.summon + 1
			end
		end
		-- 1) Active souvenir / relic modifiers on hero
		for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
			local mn = (Modifier.GetName(m) or ""):lower()
			if mn:find("relic", 1, true) or mn:find("souvenir", 1, true) or mn:find("dark_carnival_buff", 1, true) then
				classify_text(mn)
			end
		end
		vec.learned={}
		for i=0,11 do
			local ab=NPC.GetAbilityByIndex(hero,i)
			if ab and not Ability.IsHidden(ab) then
				local level=Ability.GetLevel(ab) or 0
				if level>0 then vec.learned[#vec.learned+1]={name=Ability.GetName(ab) or "",level=level} end
			end
		end
		-- An equipped souvenir can appear before its modifier.
		for i=0,6 do
			local it=NPC.GetItemByIndex(hero,i==6 and 16 or i)
			local nm=it and Ability.GetName(it)
			if nm and nm:find("^item_dark_carnival_relic_") then classify_text("modifier_"..nm) end
		end
		if not by_item then
			local gm=B.game_mode()
			if gm then by_item=(B.AUG or use("assets.dc_augments")).read_affix_manager(gm) end
		end
		if by_item and next(by_item) then
			for slot=0,5 do
				local item=NPC.GetItemByIndex(hero,slot)
				local row=item and by_item[Entity.GetIndex(item)]
				if row then
					for _,nm in pairs(row) do
						if type(nm)=="string" then
							classify_text(nm)
							vec.affixes[#vec.affixes+1]=nm:lower():gsub("^item_dark_carnival_affix_","")
						end
					end
				end
			end
		end
	end
	B._run_vec_c = {until_t = t + 1.5, vec = vec,hero=hero,changed=B.socket_changed_at}
	return vec
end

-- Gentle run-synergy multiplier (1.00..1.14x) reinforcing dc-build-brain items that match this run's souvenirs & augments.
function B.run_synergy_mult(name, mult)
	if not name or mult < 0.90 then return mult end
	local vec = B.run_vector()
	local best_v = 1
	for k, v in pairs(vec) do
		if type(v)=="number" and v>best_v and B.SYNERGY_ITEMS[k] and B.SYNERGY_ITEMS[k][name] then best_v=v end
	end
	if best_v>=2 then
		local bonus = math.min(0.14, 0.04 + (best_v - 2) * 0.025)
		return mult * (1 + bonus)
	end
	return mult
end

-- EHP survival checkpoint:
--   * Diff 3+, round >= 4 with 0 survival slots -> strong +0.30 boost to SURVIVAL items
--   * Diff 1-2, round >= 5 (pre-Cogliacci / late game) with 0 survival slots -> gentle +0.18 boost
function B.ehp_survival_boost(name, mult, tag, surv_owned)
	if not name or not B.SURVIVAL[name] or mult < 0.85 then return mult, tag end
	if (surv_owned or 0) > 0 then return mult, tag end
	local diff = B.match_difficulty()
	local rnd = B.current_round and B.current_round() or 0
	if diff >= 3 and rnd >= 4 then
		return mult + 0.30, tag .. "+ehp_chk"
	elseif rnd >= 5 then
		return mult + 0.18, tag .. "+ehp_chk"
	end
	return mult, tag
end

-- Scan equipped sockets (0..5) via read_grid(true) + m_hAffixManager to pick the best augment target for Upgrade / Duplicate / Extract.
function B.best_tool_target(tool_name, prof, v, state, extract_slot)
	local hero = Heroes.GetLocal()
	if not hero then return nil, 0 end
	local is_dup = (tool_name == "item_dark_carnival_socket_tool_duplicate")
	local is_upg = (tool_name == "item_dark_carnival_socket_tool_upgrade")
	local is_ext = (tool_name == "item_dark_carnival_socket_tool_extract")
	if not is_dup and not is_upg and not is_ext then return nil, 0 end

	local view = B.read_grid and B.read_grid(true) or nil
	if view and view.cells then
		B._last_grid_snap = view
	elseif not is_ext then
		view = B._last_grid_snap
	end
	if not (view and view.cells) then return nil, 0 end

	local aug_lib = B.AUG or use("assets.dc_augments")
	B.AUG = aug_lib
	local by_item = aug_lib.read_affix_manager(B.game_mode())

	local empty_eq = 0
	local best, best_sc = nil, -1
	for _, cell in ipairs(view.cells) do
		local slot_ok = (is_ext and (extract_slot == nil or cell.slot == extract_slot)) or (not is_ext and cell.slot <= 5)
		if slot_ok then
			local item = NPC.GetItemByIndex(hero, cell.slot)
			local iname = item and Ability.GetName(item) or nil
			local iidx = item and Entity.GetIndex(item) or nil
			local cell_affs = iidx and by_item[iidx] or nil
			if iname then
				local keep = B.keep_score(iname, prof, v, nil)
				for _, sock in ipairs(cell.sockets or {}) do
					if sock.empty then
						if cell.slot <= 5 then empty_eq = empty_eq + 1 end
					else
						local rar = sock.rarity or 1
						local raw_a = cell_affs and cell_affs[sock.index] or nil
						local ab = (sock.ability and sock.ability ~= "") and sock.ability or (raw_a or "")
						local kind = aug_lib.classify({rarity = rar, ability = ab}, raw_a)
						local is_special_s = (kind == "extra_charge" or kind == "support_all" or kind == "support_adjacent" or kind == "active_bonus" or kind == "stat_bonus")
						local valid = rar > 0 and kind ~= "curse" and not B.block_auto_affix(raw_a) and not B.block_auto_affix(ab) and (not is_upg or rar < 8) and not B.is_other_hero_ability(ab)
						if valid then
							local fake_aug = {ability = ab, rarity = rar, lines = {}}
							local aw, is_main, is_top = augment_worth(fake_aug, iname, prof, v, state)
							aw = aw or 0
							if is_special_s then aw = math.max(aw, 1300 + rar * 240) end
							local great = is_ext or is_top or is_special_s or fake_aug.fit == "great" or is_main or (rar >= 4 and aw >= 900)
							if great and aw > 0 then
								local s_tier = (rar >= 5) or is_top or kind == "extra_charge" or kind == "support_all"
								local sc = aw * (is_top and 1.38 or (s_tier and 1.35 or (is_main and 1.20 or 1.0))) + keep * 0.08
								if is_dup then sc = sc * (1 + math.min(rar, 6) * 0.07) end
								if sc > best_sc then
									best_sc = sc
									best = {
										cell = cell, sock = sock, item = item, iname = iname,
										ability = ab, rarity = rar, worth = aw, score = sc,
										is_top = is_top, is_main = is_main, is_s_tier = s_tier,
									}
								end
							end
						end
					end
				end
			end
		end
	end
	if is_dup and empty_eq < 1 then return nil, empty_eq end
	return best, empty_eq
end

-- Gold value of a Socket Tool (Upgrade / Duplicate) in LTO for bot & overlay alike.
B.CLEANSER="item_dark_carnival_socket_tool_cleanse"

-- Never spend gold based on the previous grid snapshot. The manager identifies
-- a particular curse, even if a different item moves into its slot later.
function B.cleanse_target()
	local hero=Heroes.GetLocal()
	if not hero or not scope.ui.cleanse:Get() then return end
	local lib=B.AUG or use("assets.dc_augments")
	local aff,_,counts,ids=lib.read_affix_manager(B.game_mode())
	local best
	for slot=0,5 do
		local item=NPC.GetItemByIndex(hero,slot)
		local idx=item and Entity.GetIndex(item)
		for socket=0,(counts[idx] or 0)-1 do
			local raw=aff[idx] and aff[idx][socket]
			local id=ids[idx] and ids[idx][socket]
			if id and lib.curse_id(raw) and not (buyer.cleanse_paid and buyer.cleanse_paid[id]) then
				local priority=raw:find("item_gold_cost",1,true) and 5 or raw:find("move_speed",1,true) and 4
					or raw:find("max_health",1,true) and 3 or raw:find("all_stats",1,true) and 2 or 1
				if not best or priority>best.priority then
					best={idx=idx,slot=slot,socket=socket,raw=raw,id=id,priority=priority}
				end
			end
		end
	end
	return best
end

function B.cleanse_step(job,t)
	local p=job.cleanse
	local hero=Heroes.GetLocal()
	local item=hero and NPC.GetItemByIndex(hero,p.slot)
	local function finish(reason)
		if grid_open() then B.schedule_close_grid(t,0.10) end
		buyer.tool_job=nil
		Log.Write(string.format("[Build] Очиститель #%s · слот %d, гнездо %d · %s",p.id,p.slot+1,p.socket+1,reason))
	end
	if not item or Entity.GetIndex(item)~=p.idx or not scope.ui.cleanse:Get() then return finish("предмет или настройка изменились") end
	local lib=B.AUG or use("assets.dc_augments")
	local aff,slotted,counts,ids=lib.read_affix_manager(B.game_mode())
	if not counts[p.idx] or p.socket>=counts[p.idx] then return end
	local raw=aff[p.idx] and aff[p.idx][p.socket]
	local id=ids[p.idx] and ids[p.idx][p.socket]
	if job.clicked and not id and not slotted[p.id] then
		B.socket_changed_at,B.sockets_full_sig=t,nil
		return finish("проклятие снято")
	end
	if id~=p.id or (raw and raw~="" and raw~=p.raw) then return finish("гнездо изменилось") end
	if job.clicked or raw~=p.raw or not lib.curse_id(raw) or not grid_open() or t-job.started<0.35 then return end
	local view=B.read_grid(true)
	for _,cell in ipairs(view and view.cells or {}) do
		if cell.slot==p.slot then
			for _,sock in ipairs(cell.sockets or {}) do
				if sock.index==p.socket and not sock.empty and (not sock.rarity or sock.rarity<0)
					and sock.panel and sock.panel:IsValid() then
					local ok,result=pcall(Engine.RunScript,B.CLICK_TOOL_JS,sock.panel)
					if ok and result~=false then job.clicked,job.clicked_at=true,t end
					return
				end
			end
		end
	end
end

function B.eval_socket_tool(tool_name, price, prof, v, state)
	if tool_name==B.CLEANSER then
		local p=B.cleanse_target()
		if not p or not price or price<=0 then return 0 end
		return (B.is_final_shop() and price+1350 or 1050)+p.priority*100
	end
	if tool_name ~= "item_dark_carnival_socket_tool_upgrade"
		and tool_name ~= "item_dark_carnival_socket_tool_duplicate" then
		return 0
	end
	local best, empty_eq = B.best_tool_target(tool_name, prof, v, state)
	if not best then return 0 end
	local cap_n = B.owned_cap_count(state)
	-- Early game (<3 items): fill real item slots before investing in tools
	local early_scale = cap_n < 3 and 0.50 or (cap_n < 5 and 0.85 or 1.15)
	-- Phase 5: +35% priority boost when stacking S-tier / rarity >= 5 / top_scroll / Extra Charge / Universal Amp!
	local s_boost = best.is_s_tier and 1.35 or 1.0
	local val
	if tool_name == "item_dark_carnival_socket_tool_duplicate" then
		if empty_eq < 1 then return 0 end
		val = math.max(1500, (best.worth or 1000) * 1.25) * early_scale * s_boost
	else
		val = math.max(1150, (best.worth or 900) * 0.90 + 380) * early_scale * s_boost
	end
	return val
end

-- Require both the live socket manager and a matching visible empty socket.
-- Never put the extracted affix straight back on the item being replaced.
function B.extract_destination(hero,source,view,counts,ids)
	for _,cell in ipairs(view and view.cells or {}) do
		local item=cell.slot<=5 and NPC.GetItemByIndex(hero,cell.slot)
		local idx=item and Entity.GetIndex(item)
		if idx and idx~=source and counts[idx] and not (B.extract_locks and B.extract_locks[idx]) then
			for _,sock in ipairs(cell.sockets or {}) do
				if sock.empty and sock.index<counts[idx] and not (ids[idx] and ids[idx][sock.index]) then
					return idx,sock.index
				end
			end
		end
	end
end

function B.extract_step(job,t)
	local hero=Heroes.GetLocal()
	local item=hero and NPC.GetItemByIndex(hero,job.extract_slot)
	if not item or Entity.GetIndex(item)~=job.item_idx then return false end
	local lib=B.AUG or use("assets.dc_augments")
	local _,slotted,counts,ids=lib.read_affix_manager(B.game_mode())
	local src=ids[job.item_idx] or {}
	if not job.clicked then return src[job.socket_idx]==job.aff_idx end
	if not counts[job.item_idx] or src[job.socket_idx] then return true end
	if slotted[job.aff_idx] then
		-- The seller checks the destination again before unlocking this item.
		if grid_open() then B.schedule_close_grid(t,0.10) end
		buyer.tool_job=nil
	elseif not job.sent then
		local name=affix_set()[job.aff_idx]
		if not name then return true end
		if B.block_auto_affix(name) then buyer.tool_job=nil return false end
		local dest,slot=B.extract_destination(hero,job.item_idx,B.read_grid(true),counts,ids)
		if dest then
			net.send("dark_carnival_move_affix",{{"affix",job.aff_idx},{"dest_item",dest},{"dest_slot",-1},{"dest_socket",slot}})
			job.sent=true
		end
	end
	return true
end

-- Auto-apply a just-purchased Socket Tool (Upgrade or Duplicate) onto the best inserted augment in InventoryAugmentGrid.
function B.tool_step()
	local job = buyer.tool_job
	if not job then return end
	local t = os.clock()
	if t > job.until_t then
		Log.Write("[Build] Таймаут применения инструмента " .. tostring(job.tool or "?") .. " — закрываем сетку")
		if grid_open() then B.schedule_close_grid(t, 0.10) end
		buyer.tool_job = nil
		return
	end
	if t < (job.next or 0) then return end
	job.next = t + 0.25
	if job.cleanse then return B.cleanse_step(job,t) end

	if job.extract_slot~=nil then
		if not B.extract_step(job,t) then
			if grid_open() then B.schedule_close_grid(t,0.10) end
			buyer.tool_job=nil
			return
		end
		if job.clicked then return end
	end

	-- Phase 2 of Duplicate: if a duplicate augment just spawned or grid now shows placing, hand off to socket_step!
	if job.clicked then
		if job.tool == "item_dark_carnival_socket_tool_duplicate" then
			local cur_aff = affix_set()
			local spawned = false
			for idx in pairs(cur_aff) do
				if not job.before_aff[idx] then spawned = true; break end
			end
			local view2 = grid_open() and read_grid(true) or nil
			if spawned or (view2 and view2.placing) then
				buyer.socket = {
					before = job.before_aff,
					started = t,
					until_t = t + 3.0,
					aug = (view2 and view2.placing) or {ability = job.target_ab or "", rarity = job.target_rar or 3, lines = {}},
				}
				buyer.tool_job = nil
				return
			end
			if not grid_open() and (t - (job.clicked_at or t)) >= 0.70 then
				buyer.tool_job = nil
				return
			end
		else
			if not grid_open() or (t - (job.clicked_at or t)) >= 0.65 then
				if grid_open() then B.schedule_close_grid(t, 0.15) end
				buyer.tool_job = nil
			end
		end
		return
	end

	-- Wait for InventoryAugmentGrid to open after purchasing the Socket Tool
	if not grid_open() then return end
	if (t - job.started) < 0.35 then return end
	local v = B.stats_view()
	local prof = hero_profile(v)
	local state = inventory_state(prof, v)
	local target = B.best_tool_target(job.tool, prof, v, state, job.extract_slot)
	if job.extract_slot~=nil and target and (not target.item or Entity.GetIndex(target.item)~=job.item_idx
		or target.sock.index~=job.socket_idx or target.rarity~=job.expected_rarity) then target=nil end
	if not (target and target.sock and target.sock.panel) then
		Log.Write("[Build] Не найден подходящий слот для " .. tostring(job.tool or "?") .. " — закрываем сетку")
		B.schedule_close_grid(t, 0.10)
		buyer.tool_job = nil
		return
	end
	local ok_v, val = pcall(target.sock.panel.IsValid, target.sock.panel)
	if ok_v and val then
		local ok,result=pcall(Engine.RunScript,B.CLICK_TOOL_JS,target.sock.panel)
		if not ok or result==false then return end
		job.clicked = true
		job.clicked_at = t
		job.target_ab = target.ability
		job.target_rar = target.rarity
		B.socket_changed_at = t
		B.sockets_full_sig = nil
		Log.Write(string.format("[Build] Выбрал %s для %s (слот %d, сокет %d, %s, r=%d)",
			tostring(job.tool):gsub("^item_dark_carnival_socket_tool_", ""),
			tostring(target.iname or "?"):gsub("^item_", ""),
			math.floor(target.cell.slot or 0), math.floor(target.sock.index or 0),
			tostring(target.ability or "?"), math.floor(target.rarity or 1)))
	end
end
--#endregion
end
