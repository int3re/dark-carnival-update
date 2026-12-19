return function(scope)
local find_widget = scope.find_widget

-- shared Act 2 fight logic: who to hit, where to aim, which item to press
local fight = {}

-- Old all-on profiles stored "1" for every spell, including Take Aim.
-- A separate opt-in survives changes of the base/DC spell name.
function fight.spell_setting(name)
    if name=="sniper_take_aim_dc" or name=="sniper_take_aim" then return "opt_in:sniper_take_aim",0 end
    return "spell:"..name,1
end

-- Tempest Double is a hero to the engine even on clients where it is
-- not tagged as an illusion. Do not spend saves or count team gear on it.
function fight.is_double(unit)
	local fn=scope.optional and scope.optional.isDouble
	if fn then
		local ok,yes=pcall(fn,unit)
		if ok and yes then return true end
	end
	return NPC.HasModifier(unit,"modifier_arc_warden_tempest_double")
		or NPC.HasModifier(unit,"modifier_arc_warden_tempest_double_dc")
end

function fight.has_relic(hero,key)
	local stem="dark_carnival_relic_"..key
	return NPC.HasModifier(hero,"modifier_item_"..stem) or NPC.HasModifier(hero,"modifier_"..stem)
		or NPC.GetItem(hero,"item_"..stem,true)~=nil
end

-- Gorgon's Gem makes mana a damage barrier. Use this estimate only for
-- positioning and risk. Actual healing decisions still use the health bar.
function fight.combat_health(hero,hp)
	if not fight.has_relic(hero,"gorgons_gem") then return hp end
	local cap=NPC.GetMaxMana(hero) or 0
	if cap<=0 then return hp end
	local maxhp=math.max(1,Entity.GetMaxHealth(hero) or 1)
	local mana=math.max(0,NPC.GetMana(hero) or 0)
	return math.min(hp,(maxhp*hp+mana)/(maxhp+cap)),mana,cap
end

-- Read equipped upgrades at decision time. A Scepter parked in the
-- backpack must not silently unlock abilities. Also accept absorbed ones.
function fight.has_scepter(hero)
	return (NPC.HasScepter and NPC.HasScepter(hero)) or NPC.HasModifier(hero,"modifier_item_ultimate_scepter_consumed")
		or NPC.HasModifier(hero,"modifier_item_ultimate_scepter")
end

-- Debug-only snapshot. Keep the two inventories separate from souvenirs:
-- moving an item during the theft phase can temporarily disable a combo.
function fight.loadout(hero)
	local main,pack,relics,seen={},{},{},{}
	local ids=scope.use("assets.dc_item_ids")
	local function remember(key)
		if key and not seen[key] then seen[key]=true; relics[#relics+1]=key end
	end
	for slot=0,16 do
		if slot<9 or slot==16 then
			local it=NPC.GetItemByIndex(hero,slot)
			if it then
				local name=(Ability.GetName(it) or ""):gsub("^item_","")
				local list=(slot<6 or slot==16) and main or pack
				list[#list+1]=slot.."="..name
				remember(name:match("^dark_carnival_relic_(.+)$"))
			end
		end
	end
	for _,m in ipairs(NPC.GetModifiers(hero) or {}) do
		local name=Modifier.GetName(m) or ""
		-- Ally aura effects such as healing_ward_heal are not our own relics.
		local key=name:match("^modifier_item_dark_carnival_relic_(.+)$") or name:match("^modifier_dark_carnival_relic_(.+)$")
		if key and ids["item_dark_carnival_relic_"..key] then remember(key) end
	end
	table.sort(relics)
	local shard=(NPC.HasShard and NPC.HasShard(hero)) or NPC.HasModifier(hero,"modifier_item_aghanims_shard")
		or NPC.HasModifier(hero,"modifier_item_aghanims_shard_consumed")
	return string.format("%s agh=%d shard=%d gear=[%s] pack=[%s] relics=[%s]",
		(NPC.GetUnitName(hero) or ""):gsub("^npc_dota_hero_",""),fight.has_scepter(hero) and 1 or 0,shard and 1 or 0,
		table.concat(main,","),table.concat(pack,","),table.concat(relics,","))
end

local _dbg_w
local function log(...)
	if not (Log and Log.Write) then return end
	if _dbg_w == nil and Menu and Menu.Find then
		_dbg_w = find_widget("Miscellaneous", "Other", "Dark Carnival", "Autoplay", "Compatibility", "Debug Log")
			or find_widget("Miscellaneous", "Other", "Dark Carnival", "Бот", "Compatibility", "Debug Log")
			or false
	end
	if not _dbg_w or not _dbg_w:Get() then return end
	local parts = {"[DC-Fight]"}
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
	Log.Write(table.concat(parts, " "))
end

--#region Items
-- usable items and what each is for; anything missing is passive, a stat switch or a dodger escape
--   role: blink    jump into the fight
--         buff     no-target self buff
--         self     cast on ourselves
--         toggle   switch on while fighting
--         aoe      no-target blast around us (radius from `key`)
--         ground   point AoE (radius from `key`)
--         disable  single-target lockdown
--         nuke     single-target damage
--         pull     drag a target that is out of reach
--         refresh  Refresher, once the big cooldowns are spent
--         heal     sustain between and during fights (self-play only)
--   when: big    only with a hero, boss or 4+ creeps around
--         hurt   only under 55% health
--         mana   only under 45% mana
--         chase  only while the target is out of attack range
--         hero   only on heroes
--   panic_save: reserved for the 60 Hz reactive defense layer (not spent casually in regular combos)
--   dodge_only: offensive enemy cast reserved for the dodger / manual play
---@type table<string, {role: string, when?: string, key?: string, dodge?: boolean, panic_save?: boolean, dodge_only?: boolean, guard?: string, flame?: boolean}>
fight.ITEMS = {
	item_blink = {role = "blink"},
	item_arcane_blink = {role = "blink"},
	item_swift_blink = {role = "blink"},
	item_overwhelming_blink = {role = "blink", key = "radius"},

	item_black_king_bar = {role = "buff", when = "big", panic_save = true},
	item_manta = {role = "buff", when = "big", panic_save = true},
	item_ghost = {role = "buff", when = "hurt", panic_save = true},
	item_book_of_shadows = {role = "self", when = "hurt", panic_save = true},
	item_dc_force_boots = {role = "buff", when = "chase", panic_save = true},
	item_force_boots = {role = "buff", when = "chase", panic_save = true},

	item_crimson_guard = {role = "buff", when = "danger", guard = "attack"},
	item_dc_vermillion_robe = {role = "buff", when = "danger", guard = "attack", flame = true},
	item_pipe = {role = "buff", when = "danger", guard = "magic"},
	item_dc_arcanists_armor = {role = "buff", when = "danger", guard = "pure"},
	item_blade_mail = {role = "buff", when = "close_danger"},
	item_glimmerdark_shield = {role = "buff", when = "danger"},
	item_eternal_shroud = {role = "buff", when = "danger"},
	item_oblivions_locket = {role = "buff", when = "hurt"},
	item_disperser = {role = "self", when = "danger"},
	item_lotus_orb = {role = "self", when = "danger"},
	item_pavise = {role = "self", when = "danger"},
	item_medallion_of_courage = {role = "self", when = "danger"},
	item_glimmer_cape = {role = "self", when = "hurt"},
	item_dc_trickster_cloak = {role = "buff", when = "hurt"},
	item_trickster_cloak = {role = "buff", when = "hurt"},
	item_flicker = {role = "buff", when = "hurt"},
	item_mask_of_madness = {role = "buff"},
	item_satanic = {role = "buff", when = "hurt"},
	item_necronomicon = {role = "buff", when = "necronomicon"},
	item_necronomicon_2 = {role = "buff", when = "necronomicon"},
	item_necronomicon_3 = {role = "buff", when = "necronomicon"},
	item_necronomicon_4 = {role = "buff", when = "necronomicon"},
	item_pocket_roshan = {role = "buff", when = "big"},
	item_ancient_janggo = {role = "buff", when = "danger"},
	item_boots_of_bearing = {role = "buff", when = "danger"},
	item_dc_boots_of_bearing = {role = "buff", when = "danger"},
	item_phase_boots = {role = "buff", when = "chase"},
	item_spider_legs = {role = "buff", when = "chase"},
	item_dc_mistwoods_striders = {role = "buff", when = "chase"},
	item_slippers_of_the_abyss = {role = "buff", when = "sprint"},
	item_dc_slippers_of_the_abyss = {role = "buff", when = "sprint"},
	item_silver_edge = {role = "buff", when = "big"},
	item_invis_sword = {role = "buff", when = "big"},
	item_bloodstone = {role = "buff", when = "bloodstone"},
	item_minotaur_horn = {role = "buff", when = "danger"},
	item_conjurers_catalyst = {role = "buff", when = "big"},
	item_dc_conjurers_catalyst = {role = "buff", when = "big"},
	item_dc_bronze_legion_gauntlets = {role = "buff", when = "danger"},
	item_dc_crusaders_sabatons = {role = "buff", when = "danger"},
	item_dc_demolitionists_boots = {role = "buff", when = "danger"},
	item_dc_tesla_coil = {role = "buff", when = "danger"},
	item_dc_explosive_spring = {role = "buff", when = "danger"},
	item_dc_ofrenda = {role = "buff", when = "big"},
	item_dark_carnival_relic_shukuchi = {role = "buff", when = "danger"},
	item_caduceus = {role = "buff", when = "team_hurt"},
	item_bloodslinger = {role = "buff", when = "danger"},
	item_treads_of_ermacor = {role = "buff", when = "danger", min_cd = 3},
	item_wraith_pact = {role = "self", when = "danger"},
	item_mjollnir = {role = "self", when = "static_charge"},
	item_dc_mjollnir = {role = "self", when = "static_charge"},
	item_solar_crest = {role = "self", when = "danger"},

	item_armlet = {role = "toggle"},
	item_berserkers_sabatons = {role = "toggle"},
	item_revenants_brooch = {role = "toggle"},

	item_shivas_guard = {role = "aoe", key = "blast_radius"},
	item_crellas_crozier = {role = "aoe", key = "active_radius"},
	item_veil_of_discord = {role = "aoe", key = "debuff_radius"},
	item_dc_havoc_hammer = {role = "aoe", key = "range"},
	item_havoc_hammer = {role = "aoe", key = "range"},
	item_dc_ogre_seal_totem = {role = "aoe", key = "radius"},
	item_ogre_seal_totem = {role = "aoe", key = "radius"},
	item_dc_pyrebrand = {role = "aoe", key = "radius"},
	item_watchers_gaze = {role = "aoe", key = "radius"},
	item_gungir = {role = "ground", key = "radius"},
	item_dc_cluster_bomb = {role = "ground", key = "radius"},
	item_blood_grenade = {role = "ground", key = "radius"},
	item_fallen_sky = {role = "ground", key = "impact_radius"},
	item_meteor_hammer = {role = "ground", key = "impact_radius", meteor = true},
	item_starforge = {role = "ground", key = "impact_radius", meteor = true},

	item_rod_of_atos = {role = "disable", when = "big"},
	item_orchid = {role = "disable", when = "big"},
	item_bloodthorn = {role = "disable", when = "big"},
	item_sheepstick = {role = "disable", when = "big"},
	item_abyssal_blade = {role = "disable", when = "big"},
	item_heavens_halberd = {role = "disable", when = "big"},
	item_skypiercer = {role = "disable", when = "big"},
	item_nullifier = {role = "disable", when = "big"},
	item_diffusal_blade = {role = "disable", when = "big"},
	item_dc_minotaur_horn = {role = "disable", when = "danger"},
	item_cyclone = {role = "disable", when = "hero", dodge_only = true},
	item_wind_waker = {role = "disable", when = "hero", panic_save = true, dodge_only = true},
	item_harpoon = {role = "pull", when = "big"},

	item_dagon = {role = "nuke"},
	item_dagon_2 = {role = "nuke"},
	item_dagon_3 = {role = "nuke"},
	item_dagon_4 = {role = "nuke"},
	item_dagon_5 = {role = "nuke"},
	item_dc_devils_will = {role = "nuke"},
	item_dc_bandits_arbalest = {role = "nuke"},
	item_ethereal_blade = {role = "nuke", when = "big"},
	item_hand_of_midas = {role = "midas"},

	item_refresher = {role = "refresh"},
	item_refresher_shard = {role = "refresh"},
	item_ex_machina = {role = "refresh"},

	-- sustain: self-play only, the combo leaves these to the player
	item_mekansm = {role = "heal", when = "team_hurt"},
	item_guardian_greaves = {role = "heal", when = "team_hurt"},
	item_dc_tranquil_boots = {role = "heal", when = "sustain_hp"},
	item_tranquil_boots = {role = "heal", when = "sustain_hp"},
	item_dark_carnival_health_potion = {role = "heal", when = "hurt"},
	item_magic_wand = {role = "heal", when = "wand", charges = 6},
	item_magic_stick = {role = "heal", when = "wand", charges = 4},
	item_holy_locket = {role = "heal", when = "wand", charges = 5},
	item_faerie_fire = {role = "heal", when = "low_hp"},
	item_greater_faerie_fire = {role = "heal", when = "low_hp"},
	item_cheese = {role = "heal", when = "low_hp"},
	item_royale_with_cheese = {role = "heal", when = "low_hp"},
	item_bottle = {role = "heal", when = "hurt", charges = 1, skip_mod = "modifier_bottle_regeneration"},
	item_flask = {role = "heal", when = "ooc_hurt", skip_mod = "modifier_flask_healing"},
	item_clarity = {role = "heal", when = "ooc_mana", skip_mod = "modifier_clarity_potion"},
	item_enchanted_mango = {role = "heal", when = "mana"},
	item_dark_carnival_goblins_greed_bag_of_gold = {role = "heal", when = "always"},
	item_wand_of_the_brine = {role = "self", when = "hurt"},
	item_urn_of_shadows = {role = "heal", when = "hurt", charges = 1, skip_mod = "modifier_item_urn_heal"},
	item_spirit_vessel = {role = "heal", when = "hurt", charges = 1, skip_mod = "modifier_item_spirit_vessel_heal"},
	item_essence_distiller = {role = "heal", when = "hurt", charges = 1},
	item_soul_ring = {role = "heal", when = "soul_mana"},
	item_arcane_boots = {role = "heal", when = "team_mana"},
	item_dark_carnival_mana_potion = {role = "heal", when = "mana"},
}

-- The combo's item list, in menu order: openers, lockdown, damage, then buffs. Off by default:
-- what the dodger keeps for dodging.
fight.COMBO_ITEMS = {
	"item_sheepstick", "item_abyssal_blade", "item_rod_of_atos", "item_orchid", "item_bloodthorn",
	"item_heavens_halberd", "item_skypiercer", "item_nullifier", "item_diffusal_blade", "item_dc_minotaur_horn", "item_harpoon",
	"item_dagon_5", "item_dagon_4", "item_dagon_3", "item_dagon_2", "item_dagon",
	"item_dc_devils_will", "item_ethereal_blade", "item_gungir", "item_meteor_hammer", "item_starforge", "item_shivas_guard",
	"item_crellas_crozier", "item_veil_of_discord", "item_dc_havoc_hammer", "item_dc_ogre_seal_totem", "item_watchers_gaze",
	"item_refresher", "item_refresher_shard", "item_hand_of_midas",
	"item_crimson_guard", "item_pipe", "item_blade_mail", "item_lotus_orb", "item_pavise", "item_glimmer_cape",
	"item_dc_trickster_cloak", "item_disperser", "item_wraith_pact", "item_caduceus", "item_bloodslinger", "item_dc_ofrenda",
	"item_mask_of_madness", "item_armlet", "item_berserkers_sabatons", "item_revenants_brooch", "item_satanic", "item_mjollnir", "item_solar_crest",
	"item_bloodstone", "item_silver_edge", "item_invis_sword", "item_necronomicon", "item_necronomicon_2", "item_necronomicon_3", "item_necronomicon_4",
	"item_ancient_janggo", "item_boots_of_bearing", "item_dc_boots_of_bearing", "item_phase_boots", "item_slippers_of_the_abyss",
	"item_black_king_bar", "item_manta", "item_ghost", "item_dc_force_boots", "item_cyclone", "item_wind_waker",
}

-- the order items are tried in during a fight: get there, lock them down, then everything else
local ROLE_RANK = {heal = 0, blink = 1, toggle = 2, buff = 3, self = 3, disable = 4, pull = 4, ground = 5, aoe = 5, nuke = 6, midas = 7, refresh = 9}

-- items whose picture isn't named after the item
local ITEM_TEXTURE = {
	item_dc_boots_of_bearing = "boots_of_bearing", item_dc_tranquil_boots = "tranquil_boots", item_dc_force_boots = "force_boots",
	item_dc_minotaur_horn = "minotaur_horn", item_dc_havoc_hammer = "havoc_hammer", item_necronomicon_4 = "demonicon",
	item_dc_trickster_cloak = "trickster_cloak", item_dc_ogre_seal_totem = "ogre_seal_totem", item_dc_ofrenda = "ofrenda",
	item_dc_devils_will = "dark_carnival_game_mode/devils_will",
	item_dark_carnival_health_potion = "dark_carnival_game_mode/dark_carnival_health_potion",
	item_dark_carnival_mana_potion = "dark_carnival_game_mode/dark_carnival_mana_potion",
}

---@param name string
---@return string
function fight.item_icon_path(name)
	return "panorama/images/items/" .. (ITEM_TEXTURE[name] or name:sub(6)) .. "_png.vtex_c"
end

---@param name string
---@return string
function fight.spell_icon_path(name)
	return "panorama/images/spellicons/" .. name:gsub("_dc$", "") .. "_png.vtex_c"
end
--#endregion

--#region Units
local INVULNERABLE = Enum.ModifierState.MODIFIER_STATE_INVULNERABLE
local UNTARGETABLE = Enum.ModifierState.MODIFIER_STATE_UNTARGETABLE
local OUT_OF_GAME = Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME
local MAGIC_IMMUNE = Enum.ModifierState.MODIFIER_STATE_MAGIC_IMMUNE
local SILENCED = Enum.ModifierState.MODIFIER_STATE_SILENCED
local MUTED = Enum.ModifierState.MODIFIER_STATE_MUTED
local HEXED = Enum.ModifierState.MODIFIER_STATE_HEXED

local function disabled(npc)
	return NPC.IsStunned(npc) or NPC.HasState(npc, HEXED)
end

-- last two sightings of each unit, to lead moving targets
local seen = {}
local seen_n = 0
local _wc = {}

local function cur_frame()
	return scope.routines.frame
end

function fight.invalidate_world(entity)
	-- Physical drops need invalidation as well. A destroyed entity may
	-- already be invalid, so do not query its type here.
	_wc = {}
end

function fight.world()
	local f = cur_frame()
	if not f or _wc.wf ~= f or not _wc.w then
		_wc.wf = f
		_wc.w = NPCs.GetAll() or {}
	end
	return _wc.w
end

function fight.entities()
	local f = cur_frame()
	if not f or _wc.ef ~= f or not _wc.e then
		_wc.ef = f
		_wc.e = Entities.GetAll() or {}
	end
	return _wc.e
end

function fight.heroes()
	local f = cur_frame()
	if not f or _wc.hf ~= f or not _wc.h then
		_wc.hf = f
		_wc.h = Heroes.GetAll() or {}
	end
	return _wc.h
end

function fight.physical_items()
	local f = cur_frame()
	if not f or _wc.pf ~= f or not _wc.p then
		_wc.pf = f
		_wc.p = (PhysicalItems and PhysicalItems.GetAll and PhysicalItems.GetAll()) or {}
	end
	return _wc.p
end

---@param npc CNPC
---@param pos Vector?
---@param now_t number?
---@return number x, number y, number vx, number vy, number z, table track
local function motion(npc, pos, now_t, known_index, known_name)
	pos = pos or Entity.GetAbsOrigin(npc)
	local now = now_t or GameRules.GetGameTime()
	local key = known_index or Entity.GetIndex(npc)
	local s = seen[key]
	if not s or s.npc~=npc or now<s.t then
		if seen_n > 320 then
			local kept = 0
			for k, v in pairs(seen) do
				if now - v.t > 8.0 then
					seen[k] = nil
				else
					kept = kept + 1
				end
			end
			seen_n = kept
		end
		seen[key] = {npc=npc, x = pos.x, y = pos.y, t = now, vx = 0, vy = 0}
		seen_n = seen_n + 1
		return pos.x, pos.y, 0, 0, pos.z, seen[key]
	end
	local dt = now - s.t
	-- A boss can jump between two animation callbacks in the same frame.
	-- Clear only the movement estimate. Health samples remain independent.
	local jump=dt<0.6 and (pos.x-s.x)^2+(pos.y-s.y)^2>math.max(480,dt*1600)^2
		and fight.stage_name and fight.stage_name(known_name or NPC.GetUnitName(npc))
	if jump or dt > 0.05 then
		if jump then
			s.vx,s.vy,s.raw_x,s.raw_y,s.steady,s.settle_until=0,0,nil,nil,nil,now+0.18
		elseif dt < 0.6 then
			-- smoothed, so one stutter step doesn't throw the aim
			local vx,vy=(pos.x-s.x)/dt,(pos.y-s.y)/dt
			local ax,ay=s.raw_x or 0,s.raw_y or 0
			if not s.steady or (vx-ax)^2+(vy-ay)^2>math.max(65^2,0.20*(vx*vx+vy*vy)) then
				s.steady=now
			end
			s.raw_x,s.raw_y=vx,vy
			s.vx,s.vy=s.vx*0.4+vx*0.6,s.vy*0.4+vy*0.6
		else
			s.vx, s.vy = 0, 0
			s.raw_x,s.raw_y,s.steady=nil,nil,nil
		end
		s.x, s.y, s.t = pos.x, pos.y, now
	end
	return pos.x, pos.y, s.vx, s.vy, pos.z, s
end

fight.brain_resets = {}
function fight.forget()
	seen, seen_n = {}, 0
	fight.invalidate_world()
	fight._ecache = nil
	fight._sinfo = nil
	fight._ispec = nil
	fight._skip_cache = nil
	fight._hspells = nil
	fight._combo_order = nil
	for _, reset in ipairs(fight.brain_resets) do reset() end
end

---@param npc CNPC
---@return boolean
local function hittable(npc)
	return not NPC.IsWaitingToSpawn(npc)
		and not NPC.HasState(npc, INVULNERABLE) and not NPC.HasState(npc, UNTARGETABLE) and not NPC.HasState(npc, OUT_OF_GAME)
end

-- Every enemy worth hitting near `center`, with how much each one matters. Heroes count most so
-- that in the FFA arena a hero standing in a creep pack still decides the aim.


-- Big Top Brawl: the other players stay on our team but are the ones to fight
fight.brawl = false

-- Non-targetable decorative/hazard movers that should never enter fight.enemies
local IGNORE_UNITS = {
	npc_dota_thinker = true,
	npc_dota_crate = true,
	npc_dota_vase = true,
	npc_dota_cogliacci_impalement_dagger = true,
	npc_dota_cogliacci_bounce_ball = true,
	npc_dota_cogliacci_howling_mass = true,
	npc_dota_dark_carnival_morphling_mars_soldier = true,
	npc_dota_dark_carnival_gaoler_lamp = true,
	npc_dota_boss_aghanim_spear = true,
}

-- Destructible boss summons/wards/objects that MUST be destroyed before resuming boss DPS.
-- {pattern, priority_score (above boss=1000), attack_only (hit-count ward immune to spells)}
local PRIO_DESTROY_SPECS = {
	{"ice_spire",               1400, true},  -- Lich: 4 hero attacks, bounces 1550dmg Chain Frost in 800u!
	{"homing_missile",          1390, true},  -- Morphling: 6 hits, explodes for 1800..2520 magic dmg!
	{"nether_ward",             1380, true},  -- Pugna: 4 attacks, zaps spells in 1400u & AoE Life Drain!
	{"tidehunter_anchor",       1370, true},  -- Tidehunter Dead in the Water: 3 attacks, chains hero 30s at 100 MS!
	{"weak_man_tonic_vessel",   1360, false}, -- Cogliacci: cuts hero HP & dmg by 30..55% until destroyed!
	{"boss_aghanim_crystal",    1350, true},  -- Aghanim Spell Swap: steals hero spell until broken!
	{"undying_clown_tombstone", 1340, true},  -- Undying Clown: 12 hits, spawns 3 zombies/hero every 4s!
	{"broodmother_egg",         1280, false}, -- Broodmother: 1200 HP, hatches spiderlings in 6s!
	{"plague_ward",             1260, false}, -- Morphling: 1000 HP, spams 800u Venomous Gale!
	{"jester_jack_in_the_box",  1220, false}, -- Jester Archer: 950 HP ranged turret!
	{"warcry_orbit_shield",     1180, true},  -- Sven: 8 hits orbiting shields!
	{"zealot_mound",            1150, false}, -- Nyx: spawns zealot scarabs!
}

local function match_prio_destroy(lname)
	for i = 1, #PRIO_DESTROY_SPECS do
		local sp = PRIO_DESTROY_SPECS[i]
		if lname:find(sp[1], 1, true) then return sp[2], sp[3] end
	end
	return nil, false
end

local function is_dc_boss_name(lname)
	if lname:find("_automaton$") or lname:find("^npc_dota_boss_") then return true end
	if lname == "npc_dota_boss_cogliacci" or lname == "npc_dota_practice_cogliacci"
		or lname == "npc_dota_creature_primal_beast" or lname == "npc_dota_sandstinger"
		or lname == "npc_dota_dark_carnival_bashy" or lname == "npc_dota_dark_carnival_smashy"
		or lname == "npc_dota_dark_carnival_gaoler" or lname == "npc_dota_dark_carnival_undying_clown"
		or lname == "npc_dota_dark_carnival_broodmother" or lname == "npc_dota_dark_carnival_faceless_void"
		or lname == "npc_dota_giga_melee_clown" or lname == "npc_dota_giga_melee_frog" then
		return true
	end
	return false
end

---@param hero CHero
---@param center Vector
---@param radius number
---@return table[]
-- Frost Shield pulses while the spire moves. A ranged attack is useful only
-- from a firing position already outside the present and predicted pulse.
-- Reuse the bounded movement record. Capture damage from the whole party,
-- and forget it quickly after a reset, heal or loss of vision.
function fight.sample_health(track,hp,cap,t)
	local prev=track.hp_t
	if not prev or t<prev or t-prev>1.25 or track.hp_cap~=cap then
		track.hp_observed=t
		track.hp_rate,track.hp_start=0,t
	elseif hp-track.hp_seen>=math.max(60,cap*0.08) then
		track.hp_rate,track.hp_start=0,t
	elseif t>prev or hp<track.hp_seen then
		local dt=t-prev
		-- Small regeneration ticks must not hide a preceding burst.
		track.hp_rate=math.max(0,(track.hp_rate or 0)/(1+dt/0.8)+(track.hp_seen-hp)/0.8)
	end
	track.hp_seen,track.hp_t,track.hp_cap=hp,t,cap
end

function fight.expected_health(u,hp,t,delay)
	local track=u.track
	if not track or not track.hp_t or track.npc~=u.npc or t<track.hp_t or t-track.hp_t>1.25 then return hp end
	local recent=(track.hp_rate or 0)/(1+(t-track.hp_t)/0.8)
	local fresh=math.max(0,track.hp_seen-hp)
	return math.max(0,hp-delay*(recent+fresh/0.8))
end

function fight.spire_shield(npc)
	return NPC.HasModifier(npc,"modifier_lich_frost_shield")
		or NPC.HasModifier(npc,"modifier_dark_carnival_lich_automaton_lich_frost_shield")
end

-- Frost Shield pulses at 400. Allow a shot from the outer edge only if
-- the spire will stay outside the pulse until the projectile leaves.
function fight.safe_spire(hero,spire,now_t,hold)
	local hull=NPC.GetHullRadius(hero) or 24
	local reach=(NPC.GetAttackRange(hero) or 0)+(NPC.GetAttackRangeBonus(hero) or 0)
		+hull+math.min(32,NPC.GetHullRadius(spire) or 24)-9
	local p=Entity.GetAbsOrigin(hero)
	local x,y,vx,vy=motion(spire,nil,now_t)
	local dx,dy=x-p.x,y-p.y
	local dist=math.sqrt(dx*dx+dy*dy)
	if dist>reach then return false end
	if not fight.spire_shield(spire) then return true end
	if not NPC.IsRanged(hero) then return false end
	local lock=math.max(0.35,hold or 0.46)
	local t=math.max(0,math.min(lock,-(dx*vx+dy*vy)/math.max(1,vx*vx+vy*vy)))
	local pad=400+hull+26
	return dist>=pad+75*lock and (dx+vx*t)^2+(dy+vy*t)^2>=pad^2
end

-- Apply this before the shared list reaches spells and the parallel
-- summon tick. At 1 HP the second form is still a valid attack target.
function fight.transforming(npc,name,hp)
	local session=scope.routines.session
	if not session or (session.encounter~="combat_15_cogliacci"
		and not (session.encounter=="" and session.last_combat_room=="combat_15_cogliacci")) then return false end
	if not name and not Entity.IsNPC(npc) then return false end
	name=name or NPC.GetUnitName(npc)
	if name~="npc_dota_boss_cogliacci" and name~="npc_dota_practice_cogliacci" then return false end
	return hp==1 or Entity.GetHealth(npc)==1 or NPC.HasModifier(npc,"modifier_dark_carnival_cogliacci_borrowed_time_fx")
end

function fight.enemies(hero, center, radius)
	local f = cur_frame()
	local cx, cy = center.x, center.y
	local all = _wc.enemy_all
	if not f or _wc.enemy_f ~= f or _wc.enemy_hero ~= hero or _wc.enemy_brawl ~= fight.brawl or not all then
		all = {}
		local wards
		local team = Entity.GetTeamNum(hero)
		local brawl = fight.brawl
		local now_t = GameRules.GetGameTime()
		local world = fight.world()
		for i = 1, #world do
			local npc = world[i]
			local idx=npc~=hero and scope.live_index(npc)
			if idx then
				local nteam = Entity.GetTeamNum(npc)
				local is_foe = nteam ~= team
				local is_hero = false
				if not is_foe and brawl then
					is_hero = NPC.IsHero(npc)
					if is_hero and not NPC.IsIllusion(npc) then is_foe = true end
				end
				local name=is_foe and NPC.GetUnitName(npc)
				if nteam~=team and name=="npc_dota_pugna_nether_ward" then
					wards=wards or {}
					wards[#wards+1]=npc
				end
				if is_foe and hittable(npc) then
					if name and not IGNORE_UNITS[name]
						and not (name=="npc_dota_lich_ice_spire" and fight.spire_shield(npc)
							and not fight.safe_spire(hero,npc,now_t)) then
						local lname = name:lower()
						local x, y, vx, vy, oz, track = motion(npc, nil, now_t, idx, lname)
						if not is_hero then is_hero = NPC.IsHero(npc) end
						local prio_d, atk_only = match_prio_destroy(lname)
						-- finale & mid-stage bosses by name too, in case engine flags don't say so (never tag boss summons as boss!)
						local big = (not prio_d) and (is_hero or NPC.IsBoss(npc) or NPC.IsAncient(npc) or is_dc_boss_name(lname))
						local hp, max = Entity.GetHealth(npc), math.max(1, Entity.GetMaxHealth(npc))
						fight.sample_health(track,hp,max,now_t)
						local weight = is_hero and 4 or big and 3 or (prio_d and not atk_only and 2.6 or 1)
						-- finish off what is already low
						weight = weight + (1 - hp / max) * 0.5
						-- a local server shows units in the dark too, but only visible ones can be targeted
						all[#all + 1] = {npc = npc, name = name, x = x, y = y, z = oz, vx = vx, vy = vy, track = track, hero = is_hero, big = big, hp = hp,
							weight = weight, hull = NPC.GetHullRadius(npc) or 24, max_hp=max,
							settle_until=track.settle_until, elite = NPC.HasModifier(npc,"modifier_dark_carnival_elite"),
							immune = NPC.HasState(npc, MAGIC_IMMUNE) or atk_only,
							visible = NPC.IsVisible(npc),
							prio_destroy = prio_d, attack_only = atk_only}
					end
				end
			end
		end
		_wc.wards,_wc.ward_f,_wc.ward_hero=wards,f,hero
		_wc.enemy_f, _wc.enemy_hero, _wc.enemy_brawl, _wc.enemy_all = f, hero, brawl, all
	end
	local out = {}
	local r2 = radius * radius
	for i = 1, #all do
		local u = all[i]
		local ux, uy = u.x - cx, u.y - cy
		if ux*ux+uy*uy<=r2 and not (u.big and fight.transforming(u.npc,u.name,u.hp)) then
			out[#out + 1] = u
		end
	end
	return out
end

-- A double may be standing on the other side of a ward's radius. Use
-- the caster position and the actual ward entities, even if a different
-- filtered list was passed to the hero rotation.
function fight.ward_radius()
	local h=scope.use("assets.dc_hazard")
	local kv=h.KV_ABILITIES.dark_carnival_pugna_automaton_summon_wards
	return kv and kv.r or 1400
end

function fight.nether_ward(hero,caster,ab)
	caster=caster or hero
	if not caster or not Entity.IsEntity(caster) or not Entity.IsAlive(caster) then return false end
	local cost
	if ab then
		cost=Ability.GetManaCost(ab) or 0
		if cost<=0 or (Ability.GetName(ab) or ""):find("^item_") then return false end
	end
	local f=cur_frame()
	local wards=_wc.wards
	if not f or _wc.ward_f~=f or _wc.ward_hero~=hero then
		-- An emergency can occur before the enemy snapshot is populated.
		wards=nil
		local team=Entity.GetTeamNum(hero)
		for _,n in ipairs(fight.world()) do
			if n~=hero and scope.live_index(n) and NPC.GetUnitName(n)=="npc_dota_pugna_nether_ward"
				and Entity.GetTeamNum(n)~=team then
				wards=wards or {}
				wards[#wards+1]=n
			end
		end
		_wc.wards,_wc.ward_f,_wc.ward_hero=wards,f,hero
	end
	if not wards then return false end
	local p=Entity.GetAbsOrigin(caster)
	if not p then return false end
	local r=fight.ward_radius()
	local count,near,dist=0,nil,math.huge
	for _,n in ipairs(wards) do
		if Entity.IsEntity(n) and Entity.IsAlive(n) and not Entity.IsDormant(n) and (Entity.GetHealth(n) or 0)>0
			and not NPC.IsWaitingToSpawn(n) and not (OUT_OF_GAME and NPC.HasState(n,OUT_OF_GAME)) then
			local q=Entity.GetAbsOrigin(n)
			if q then
				local ds=(p.x-q.x)^2+(p.y-q.y)^2
				if ds<=r*r then
					count=count+1
					if ds<dist then near,dist=n,ds end
				end
			end
		end
	end
	if not near then return false end
	if not ab then return true,near,count end
	local mr=NPC.GetMagicalArmorValue and NPC.GetMagicalArmorValue(caster)
	if type(mr)~="number" or mr>1 or mr< -1 then mr=0.25 end
	-- The highest ascension has 123 base damage and a 1:1 mana factor.
	local response=math.min(2,count)*(123+cost)*(1-mr)
	return response>=(Entity.GetHealth(caster) or 0),near,count
end

---@param hero CEntity
---@return number, number
local function origin(hero)
	local p = Entity.GetAbsOrigin(hero)
	return p.x, p.y
end

local function dist(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end
--#endregion

--#region Aiming
local RADIUS_KEYS = {"radius", "aoe_radius", "area_of_effect", "impact_radius", "blast_radius", "explosion_radius",
	"damage_radius", "active_radius", "debuff_radius", "light_strike_array_aoe", "hit_radius", "trap_radius",
	"whirling_radius", "starfall_radius", "shock_radius", "torrent_radius", "slow_radius", "burn_radius", "aoe", "radius_tooltip",
	"leap_radius", "freezing_field_radius", "freezing_field_aoe", "freezing_field_damage_radius", "freezing_field_radius_slows"}
local WIDTH_KEYS = {"width", "end_radius", "collision_radius", "start_radius", "arrow_width", "wave_width", "dragon_slave_width_end",
	"spear_width", "blast_width_end", "ghostship_width", "radius_end", "width_end", "hook_width"}
local LENGTH_KEYS = {"distance", "length", "range", "dash_range", "arrow_range", "dragon_slave_distance", "spear_range",
	"travel_distance", "ghostship_distance", "blast_range", "max_distance"}
local SPEED_KEYS = {"speed", "projectile_speed", "arrow_speed", "wave_speed", "dragon_slave_speed", "spear_speed", "travel_speed"}

-- never pressed on their own: second halves of two-part spells, Invoker orbs, invis, swaps,
-- tree and clone spells, the revive-spot picker. Largo abilities: the Rhapsody/ult + song
-- inputs are Rhapsody inputs; his Frogstomp/Lick/Croak go through largo_step's util block
local SKIP = {"_stop$", "_release$", "_end$", "_cancel$", "^kunkka_return", "^kunkka_x_marks_the_spot", "return_chakram", "return_twisted_chakram", "^invoker_quas", "^invoker_wex",
	"^invoker_exort", "^invoker_invoke", "ghost_walk", "^mirana_invis", "switch_weapons", "timber_chain", "minefield_sign",
	"companion_run", "crystal_clone", "^hoodwink_sharpshooter", "switch_stance", "^mirana_leap", "^dark_carnival_respawn$",
	"keeper_of_the_light_recall", "largo_song", "amphibian_rhapsody", "bullbelly", "hotfeet", "island_elixir", "good_vibrations",
	"mars_bulwark", "suicide_launch", "kez_shodo_sai", "nothl_projection_end", "tree_dance", "primal_spring",
	"dawnbreaker_converge"}
-- spells that save a life or provide high-impact defensive mitigation/dispel/sustain
local SAVES = {
	shallow_grave = true, false_promise = true,
	frost_shield = true, press_the_attack = true, surge = true, bodyguard = true,
	shadow_wave = true, cold_embrace = true, solar_guardian = true,
	time_lapse = true, enrage = true, blur = true, blade_fury = true,
	voodoo_restoration = true, shadow_dance = true, windrun = true,
	resonant_pulse = true, reactive_tazer = true, snakekiss = true,
}

---@param name string
---@return boolean
function fight.skipped(name)
	local cache = fight._skip_cache
	if not cache then cache = {}; fight._skip_cache = cache end
	local hit = cache[name]
	if hit ~= nil then return hit end
	local base = name:gsub("_dc$", "")
	for _, pattern in ipairs(SKIP) do
		if base:find(pattern) then
			cache[name] = true
			return true
		end
	end
	cache[name] = false
	return false
end

local function is_save(name)
	local base = name:gsub("_dc$", "")
	for key in pairs(SAVES) do
		if base:find(key, 1, true) then return true end
	end
	return false
end

local B_HIDDEN, B_PASSIVE, B_NO_TARGET, B_UNIT, B_POINT, B_AOE = 1, 2, 4, 8, 16, 32
-- only the low bits; the high ones moved between patches and don't match the docs
local B_TOGGLE, B_DIRECTIONAL, B_ATTACK = 512, 1024, 131072
local B_VECTOR = (Enum and Enum.AbilityBehavior and Enum.AbilityBehavior.DOTA_ABILITY_BEHAVIOR_VECTOR_TARGETING) or 1073741824
local B_AUTOCAST = (Enum and Enum.AbilityBehavior and Enum.AbilityBehavior.DOTA_ABILITY_BEHAVIOR_AUTOCAST) or 4096
local TEAM_FRIENDLY_BIT, TEAM_ENEMY_BIT = 1, 2

local function has(flags, bit)
	return flags % (bit * 2) >= bit
end

---@param ability CAbility
---@param keys string[]
---@return number
local function special(ability, keys)
	local level = math.max(1, Ability.GetLevel(ability))
	for _, key in ipairs(keys) do
		local v = Ability.GetLevelSpecialValueFor(ability, key, level)
		if v and v > 0 then return v end
	end
	return 0
end

-- How to aim a spell, read from its own flags and values so any hero works.
-- Cached 0.45s per (ability index, level, flags) to avoid ~50 GetLevelSpecialValueFor calls per spell per tick.
---@param ability CAbility
---@return {kind: string, radius: number, width: number, length: number, speed: number, delay: number, range: number, self_offset?: number, shell_cd?: number}|nil
function fight.spell_info(ability)
	local flags = Ability.GetBehavior(ability, false) or Ability.GetBehavior(ability) or 0
	local idx = Entity.GetIndex(ability)
	local lvl = Ability.GetLevel(ability) or 0
	local now_c = os.clock()
	local sc = fight._sinfo
	if sc then
		local hit = sc[idx]
		if hit and hit.lvl == lvl and hit.flags == flags and now_c < hit.until_t then
			return hit.info or nil
		end
	else
		sc = {}
		fight._sinfo = sc
	end
	local ability_name = (Ability.GetName(ability) or ""):lower()
	local has_active = has(flags, B_NO_TARGET) or has(flags, B_POINT) or has(flags, B_UNIT) or has(flags, B_TOGGLE)
	if (has(flags, B_PASSIVE) or has(flags, B_ATTACK)) and not has_active then
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = false}
		return nil
	end
	local info = {
		radius = special(ability, RADIUS_KEYS),
		width = 0, length = 0,
		speed = special(ability, SPEED_KEYS),
		delay = Ability.GetCastPoint(ability, false) or Ability.GetCastPoint(ability, true) or 0,
		range = Ability.GetCastRange(ability) or 0,
	}
	if ability_name:find("counter_helix", 1, true) and info.radius <= 0 then
		info.radius = 275
	end
	-- Self-transformation / self-buff ultimates have radius == 0 by design: never treat them as melee AoEs
	local is_self_transform_ult = ability_name:find("spirit_form", 1, true)
		or ability_name:find("ursa_enrage", 1, true)
		or ability_name:find("gods_strength", 1, true)
		or ability_name:find("chemical_rage", 1, true)
		or ability_name:find("howling_mass", 1, true)
		or ability_name:find("battle_trance", 1, true)
		or ability_name:find("stone_gaze", 1, true)
		or ability_name:find("flak_cannon", 1, true)
	if is_self_transform_ult and has(flags, B_NO_TARGET) then
		info.kind = "buff"
		info.range = ability_name:find("spirit_form", 1, true) and 1150 or 750
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	end
	-- Wave 2 & custom hero overrides (KotL, Bex & Bogg, Oracle)
	if ability_name:find("chakra_magic", 1, true) then
		info.kind = "chakra"
		if info.range <= 0 then info.range = 900 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("illuminate", 1, true) and not ability_name:find("_end$", 1) then
		info.kind = "line"
		info.width = math.max(info.width, 375)
		info.length = math.max(info.length, info.range, 1550)
		info.speed = math.max(info.speed, 900)
		info.delay = math.max(info.delay, 0.75)
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("blinding_light", 1, true) then
		info.kind = "ground"
		info.radius = math.max(info.radius, 600)
		if info.range <= 0 then info.range = 600 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("will_o_wisp", 1, true) then
		info.kind = "ground"
		info.radius = math.max(info.radius, 650)
		if info.range <= 0 then info.range = 900 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name == "bex_shriek" or ability_name == "bex_shriek_dc" then
		if has(flags, B_NO_TARGET) and not has(flags, B_POINT) then
			info.kind = "around"
			info.radius = math.max(info.radius, 550)
		else
			info.kind = "line"
			info.width = math.max(info.width, 280)
			info.length = math.max(info.length, info.range, 800)
		end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("fates_edict", 1, true) then
		info.kind = "edict"
		if info.range <= 0 then info.range = 850 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("purifying_flames", 1, true) then
		info.kind = "flames"
		if info.range <= 0 then info.range = 850 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("brilliance_aura", 1, true) and has(flags, B_UNIT) then
		-- Dark Carnival CM Brilliance Aura: active mana restore on self or low-mana ally
		info.kind = "chakra"
		if info.range <= 0 then info.range = 800 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("magnetic_field", 1, true)
		or ability_name:find("summon_runes", 1, true)
		or ability_name:find("tempest_double", 1, true)
		or ability_name:find("nothl_projection", 1, true) then
		-- Friendly / self-centered POINT spells: NEVER cast on top of enemies!
		info.kind = "self_point"
		info.self_offset = ability_name:find("magnetic_field", 1, true) and 0
			or (ability_name:find("summon_runes", 1, true) and 110 or 160)
		if info.range <= 0 then info.range = 700 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("marci_grapple", 1, true) and not ability_name:find("throw", 1, true) then
		-- Dark Carnival Marci Dispose targets TEAM_BOTH: strictly cast on ENEMIES only!
		info.kind = "unit"
		if info.range <= 0 then info.range = 175 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("sniper_headshot", 1, true) and has(flags, B_POINT) then
		-- Sawed-Off Barrel souvenir makes Headshot an active cone shot!
		info.kind = "line"
		info.width = math.max(info.width, 300)
		info.length = math.max(info.length, info.range, 600)
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("sniper_take_aim", 1, true) then
		info.kind = "take_aim"
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("focusfire", 1, true) and not ability_name:find("cancel", 1, true) then
		info.kind = "focusfire"
		if info.range <= 0 then info.range = 600 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("freezing_field", 1, true) and has(flags, B_POINT) then
		-- Arctic Coat souvenir converts Freezing Field into a point-targeted AoE!
		info.kind = "ground"
		info.radius = math.max(info.radius, 650)
		if info.range <= 0 then info.range = 900 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("starfall", 1, true) and has(flags, B_POINT) then
		-- Starcaller's Sight souvenir converts Starstorm into a point-targeted channeled AoE!
		info.kind = "ground"
		info.radius = math.max(info.radius, 450)
		if info.range <= 0 then info.range = 900 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name:find("dawnbreaker_luminosity", 1, true) and has(flags, B_NO_TARGET) then
		-- Solar Battery souvenir makes Luminosity an active attack-speed/crit buff!
		info.kind = "buff"
		info.range = 650
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	elseif ability_name == "shredder_chakram" or ability_name == "shredder_chakram_2"
		or ability_name == "shredder_twisted_chakram" then
		-- Chakram is a stationary ground AoE saw, NOT a 1200u skillshot line!
		info.kind = "ground"
		info.radius = math.max(info.radius, 200)
		if info.range <= 0 then info.range = 1200 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	end
	if type(B_VECTOR) == "number" and B_VECTOR > 0 and has(flags, B_VECTOR) then
		info.kind = "vector"
		if info.range <= 0 then info.range = 900 end
		if info.radius <= 0 then info.radius = 280 end
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	end
	if info.radius <= 0 and Ability.IsUltimate(ability) then
		-- An unreadable ultimate radius (Dark Carnival ability specials drift from vanilla) must NOT
		-- silently degrade into a "buff" that fires into empty air: assume the standard ~750u ult disc
		-- so the cast is hit-checked like any other AoE (user report: ult fired with no creeps around).
		info.radius = 750
		log("ult radius fallback:", ability_name, "=> 750")
	end
	local enemy_unit = has(flags, B_UNIT) and has(Ability.GetTargetTeam(ability) or 0, TEAM_ENEMY_BIT)
	if ability_name:find("ion_shell", 1, true) or ability_name:find("bristling_shield", 1, true)
		or ability_name:find("eldritch_grasp", 1, true) then
		-- Dark Seer's Ion Shell & Bex's Eldritch Grasp: carrier buffs that want the friendly hero
		-- currently surrounded by the most enemies (never creeps).
		info.kind = "shell"
		info.shell_cd = ability_name:find("eldritch_grasp", 1, true) and 9 or 18
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
		return info
	end
	if is_save(ability_name) then
		info.kind = "save"
	elseif has(flags, B_TOGGLE) then
		info.kind = "toggle"
	elseif enemy_unit and has(flags, B_POINT) then
		-- unit-or-point spells (Dragon Slave, Venomous Gale...) hit more when aimed at the ground
		info.width = special(ability, WIDTH_KEYS)
		if info.width > 0 or (info.speed > 0 and info.radius > 0 and info.radius <= 200) then
			info.kind = "line"
			info.width = math.max(info.width, info.radius * 2)
			info.length = math.max(special(ability, LENGTH_KEYS), info.range)
		elseif info.radius > 0 then
			info.kind = "ground"
		else
			info.kind = "unit"
		end
	elseif enemy_unit then
		info.kind = "unit"
	elseif has(flags, B_UNIT) and not has(flags, B_POINT) then
		info.kind = "self"
	elseif has(flags, B_POINT) then
		info.width = special(ability, WIDTH_KEYS)
		-- a projectile with a small radius is a skillshot line, not a circle on the ground
		local projectile = info.speed > 0 and info.radius > 0 and info.radius <= 200
		if projectile then info.width = math.max(info.width, info.radius * 2) end
		if has(flags, B_DIRECTIONAL) or projectile or (info.width > 0 and not has(flags, B_AOE)) then
			info.kind = "line"
			info.length = math.max(special(ability, LENGTH_KEYS), info.range)
			if info.width <= 0 then info.width = 150 end
		else
			info.kind = "ground"
		end
	elseif has(flags, B_NO_TARGET) then
		info.kind = info.radius > 0 and "around" or "buff"
	else
		sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = false}
		return nil
	end
	sc[idx] = {lvl = lvl, flags = flags, until_t = now_c + 0.45, info = info}
	return info
end

-- where a unit will be after `delay` seconds plus the flight time from (fx, fy)
local function lead(u, fx, fy, delay, speed)
	local t = delay
	if speed and speed > 0 then t = t + dist(fx, fy, u.x, u.y) / speed end
	t = math.min(t, 1.2)
	return u.x + u.vx * t, u.y + u.vy * t
end

local function circle_score(units, cx, cy, radius, delay, magic)
	local score, hits = 0, 0
	local t_lead = delay and (delay > 1.2 and 1.2 or delay) or 0
	for i = 1, #units do
		local u = units[i]
		if u.visible ~= false and not u.decoy and not u.attack_only and not (magic and u.immune) then
			local px = u.x + u.vx * t_lead
			local py = u.y + u.vy * t_lead
			local dx, dy = px - cx, py - cy
			local lim = radius + u.hull * 0.5
			if dx * dx + dy * dy <= lim * lim then
				score, hits = score + u.weight, hits + 1
			end
		end
	end
	return score, hits
end

-- Best centre for a circle: precompute predicted positions once, filter to reachable targets,
-- cluster-dedupe candidates on huge waves (avoiding O(N^3) blowup with 50-100+ creeps), and score
-- with squared distances.
---@return number|nil x, number|nil y, number score, number hits
function fight.best_circle(hx, hy, units, radius, range, delay, focus, most_hits, lead_cap, allowed)
	local n_all = #units
	if n_all == 0 then return nil, nil, -1, 0 end
	local t_lead = math.min(delay or 0, lead_cap or 1.2)
	local reach_lim = range + radius + 64
	local reach_lim2 = reach_lim * reach_lim
	local pxs, pys, ws, lim2s = {}, {}, {}, {}
	local m = 0
	for i = 1, n_all do
		local u = units[i]
		if u.visible ~= false and not u.decoy and not u.attack_only then
			local px = u.x + u.vx * t_lead
			local py = u.y + u.vy * t_lead
			local dx, dy = px - hx, py - hy
			if dx * dx + dy * dy <= reach_lim2 then
				m = m + 1
				pxs[m], pys[m], ws[m] = px, py, u.weight
				local lim = radius + u.hull * 0.5
				lim2s[m] = lim * lim
			end
		end
	end
	if m == 0 then return nil, nil, -1, 0 end
	local eff_focus = (focus and focus.visible ~= false and not focus.decoy and not focus.attack_only) and focus or nil

	local cxs, cys = {}, {}
	local nc = 0
	local step = math.max(36, math.floor(radius * 0.22))
	local seen_c = {}
	local function add_cand(x, y)
		local k = math.floor(x / step) * 65536 + math.floor(y / step)
		if seen_c[k] then return end
		seen_c[k] = true
		nc = nc + 1
		cxs[nc], cys[nc] = x, y
	end

	if most_hits then add_cand(hx, hy) end
	local r2_pair = (radius * 2) * (radius * 2)
	if m <= 18 then
		for i = 1, m do
			local ax, ay = pxs[i], pys[i]
			add_cand(ax, ay)
			local sx, sy, cnt = 0, 0, 0
			for j = 1, m do
				local bx, by = pxs[j], pys[j]
				local dx, dy = ax - bx, ay - by
				if dx * dx + dy * dy <= r2_pair then
					sx, sy, cnt = sx + bx, sy + by, cnt + 1
					if j > i then add_cand((ax + bx) * 0.5, (ay + by) * 0.5) end
				end
			end
			if cnt > 1 then add_cand(sx / cnt, sy / cnt) end
		end
	else
		-- Large wave: bucket units into spatial cells to build representative cluster centers + pairs
		local cell = math.max(96, math.floor(radius * 0.55))
		local bmap = {}
		local bxs, bys, bws = {}, {}, {}
		local nb = 0
		for i = 1, m do
			local ax, ay, aw = pxs[i], pys[i], ws[i]
			local bk = math.floor(ax / cell) * 65536 + math.floor(ay / cell)
			local bi = bmap[bk]
			if not bi then
				nb = nb + 1
				bmap[bk] = nb
				bxs[nb], bys[nb], bws[nb] = ax * aw, ay * aw, aw
			else
				bxs[bi], bys[bi], bws[bi] = bxs[bi] + ax * aw, bys[bi] + ay * aw, bws[bi] + aw
			end
			if aw >= 2.5 then add_cand(ax, ay) end
		end
		for i = 1, nb do
			local inv = 1 / bws[i]
			bxs[i], bys[i] = bxs[i] * inv, bys[i] * inv
		end
		for i = 1, nb do
			local ax, ay = bxs[i], bys[i]
			add_cand(ax, ay)
			local sx, sy, sw = 0, 0, 0
			for j = 1, nb do
				local bx, by = bxs[j], bys[j]
				local dx, dy = ax - bx, ay - by
				if dx * dx + dy * dy <= r2_pair then
					local bw = bws[j]
					sx, sy, sw = sx + bx * bw, sy + by * bw, sw + bw
					if j > i then add_cand((ax + bx) * 0.5, (ay + by) * 0.5) end
				end
			end
			if sw > bws[i] then add_cand(sx / sw, sy / sw) end
		end
		if eff_focus then add_cand(eff_focus.x + eff_focus.vx * t_lead, eff_focus.y + eff_focus.vy * t_lead) end
	end

	local best, bx, by, bhits = -1, nil, nil, 0
	local range2 = range * range
	local fr2 = radius * radius
	local fmul = eff_focus and (eff_focus.hero and 0.55 or (eff_focus.big and 0.78 or 0.94)) or 1
	local fx = eff_focus and eff_focus.x + (eff_focus.vx or 0) * t_lead or 0
	local fy = eff_focus and eff_focus.y + (eff_focus.vy or 0) * t_lead or 0
	for k = 1, nc do
		local cx, cy = cxs[k], cys[k]
		local hdx, hdy = cx - hx, cy - hy
		local d2 = hdx * hdx + hdy * hdy
		local d = math.sqrt(d2)
		if d2 > range2 and d > 0 then
			-- pull it back into range along the same line; the far edge still reaches
			local inv = range / d
			cx, cy = hx + hdx * inv, hy + hdy * inv
		end
		local score, hits = 0, 0
		for i = 1, m do
			local dx, dy = pxs[i] - cx, pys[i] - cy
			if dx * dx + dy * dy <= lim2s[i] then
				score, hits = score + ws[i], hits + 1
			end
		end
		if eff_focus then
			local fdx, fdy = fx - cx, fy - cy
			if fdx * fdx + fdy * fdy > fr2 then
				score = score * fmul
			end
		end
		-- a tie goes to the closer spot
		score = score - d * 0.0001
		if ((most_hits and hits > bhits) or ((not most_hits or hits == bhits) and score > best))
            and (not allowed or allowed(cx,cy,hits)) then
			best, bx, by, bhits = score, cx, cy, hits
		end
	end
	if bhits == 0 then return nil, nil, -1, 0 end
	return bx, by, best, bhits
end

-- Best direction for a line from the hero: precompute lead positions once and deduplicate
-- near-identical aim angles (~3.6 deg bins) so dense packs don't run redundant O(N^2) scans.
function fight.best_line(hx, hy, units, width, length, speed, delay, focus)
	local n_all = #units
	if n_all == 0 then return nil, nil, -1, 0 end
	local eff_focus = (focus and focus.visible ~= false and not focus.decoy and not focus.attack_only) and focus or nil
	local half_w = width * 0.5
	local max_u_r = length + half_w + 120
	local max_u_r2 = max_u_r * max_u_r
	local has_spd = speed and speed > 0
	local base_d = delay or 0
	local pxs, pys, ws, hws, is_f = {}, {}, {}, {}, {}
	local m = 0
	for i = 1, n_all do
		local u = units[i]
		if u.visible ~= false and not u.decoy and not u.attack_only then
			local ux, uy = u.x - hx, u.y - hy
			local d2 = ux * ux + uy * uy
			if d2 <= max_u_r2 then
				local t = base_d
				if has_spd then
					-- Refine the time of flight once for advancing or retreating targets.
					local t0 = math.min(1.2, base_d + math.sqrt(d2)/speed)
					local px, py = ux+u.vx*t0, uy+u.vy*t0
					t = base_d + math.sqrt(px*px+py*py)/speed
				end
				if t > 1.2 then t = 1.2 end
				m = m + 1
				pxs[m] = u.x + u.vx * t
				pys[m] = u.y + u.vy * t
				ws[m] = u.weight
				hws[m] = half_w + u.hull * 0.5
				is_f[m] = (eff_focus ~= nil and u.npc == eff_focus.npc)
			end
		end
	end
	if m == 0 then return nil, nil, -1, 0 end

	local best, tx, ty, bhits = -1, nil, nil, 0
	local aim_max = length + 100
	local fmul = eff_focus and (eff_focus.hero and 0.78 or (eff_focus.big and 0.88 or 0.95)) or 1
	local seen_bin = {}
	for i = 1, m do
		local ax, ay = pxs[i], pys[i]
		local rdx, rdy = ax - hx, ay - hy
		local d = math.sqrt(rdx * rdx + rdy * rdy)
		if d > 1 and d <= aim_max then
			local bin = math.floor(math.atan(rdy, rdx) * 16)
			if is_f[i] or not seen_bin[bin] then
				seen_bin[bin] = true
				local dx, dy = rdx / d, rdy / d
				local score, hits, hit_focus = 0, 0, false
				for j = 1, m do
					local rx, ry = pxs[j] - hx, pys[j] - hy
					local along = rx * dx + ry * dy
					if along >= 0 and along <= length then
						local side = rx * dy - ry * dx
						if side < 0 then side = -side end
						if side <= hws[j] then
							score, hits = score + ws[j], hits + 1
							if is_f[j] then hit_focus = true end
						end
					end
				end
				if eff_focus and not hit_focus then
					score = score * fmul
				end
				if hits>0 and score>best then
					local reach = math.min(d,length)
					best,tx,ty,bhits = score,hx+dx*reach,hy+dy*reach,hits
				end
			end
		end
	end
	return tx, ty, best, bhits
end

---@return table|nil
function fight.nearest(x, y, units)
	local best2, pick = math.huge, nil
	for i = 1, #units do
		local u = units[i]
		local dx, dy = x - u.x, y - u.y
		local d2 = dx * dx + dy * dy
		if d2 < best2 then best2, pick = d2, u end
	end
	return pick
end

-- Only rank reachable targets. A bounce can gain more from a cluster than from
-- the current target. Keep a preference for a focused boss on close scores.
function fight.best_unit(hx, hy, units, range, radius, focus, magic, strict)
	local best, pick = -math.huge, nil
	local splash = radius and radius > 0
	for _, u in ipairs(units) do
		if u.visible ~= false and not u.decoy and not u.attack_only and (u.hp or 1) > 0 and not (magic and u.immune) then
			local d = dist(hx,hy,u.x,u.y)
			if d <= range + (strict and 0 or math.min(40, u.hull or 0)) then
				local preferred = u == focus or (focus and focus.npc and u.npc == focus.npc)
				local score = (u.weight or 1) + (preferred and 0.6 or 0) - d*0.0002
				if splash then
					local group = circle_score(units, u.x, u.y, radius, 0, magic)
					score = score + math.max(0, group - (u.weight or 1))*0.85
				end
				if score > best then best, pick = score, u end
			end
		end
	end
	return pick
end
--#endregion

scope.fight = fight
scope.origin = origin
scope.special = special
fight.special = special
function fight.self_cast_kind(ability)
	local flags=Ability.GetBehavior(ability,false) or 0
	if has(flags,B_UNIT) then return "unit" end
	if has(flags,B_NO_TARGET) then return "none" end
end
scope.dist = dist
scope.SILENCED = SILENCED
scope.has = has
scope.B_UNIT = B_UNIT
scope.TEAM_ENEMY_BIT = TEAM_ENEMY_BIT
scope.B_NO_TARGET = B_NO_TARGET
scope.B_POINT = B_POINT
scope.log = log
scope.B_TOGGLE = B_TOGGLE
scope.MAGIC_IMMUNE = MAGIC_IMMUNE
scope.TEAM_FRIENDLY_BIT = TEAM_FRIENDLY_BIT
scope.circle_score = circle_score
scope.B_PASSIVE = B_PASSIVE
scope.B_HIDDEN = B_HIDDEN
scope.B_AOE = B_AOE
scope.HEXED = HEXED
scope.RADIUS_KEYS = RADIUS_KEYS
scope.disabled = disabled
scope.MUTED = MUTED
scope.ROLE_RANK = ROLE_RANK
scope.motion = motion
scope.INVULNERABLE = INVULNERABLE
scope.OUT_OF_GAME = OUT_OF_GAME
scope.UNTARGETABLE = UNTARGETABLE
scope.B_AUTOCAST = B_AUTOCAST
scope.lead = lead
scope.is_dc_boss_name = is_dc_boss_name
scope.B_VECTOR = B_VECTOR
end
