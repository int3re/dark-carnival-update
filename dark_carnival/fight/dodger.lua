return function(scope)
local use, __hero_channel_like, find_widget = scope.use, scope.__hero_channel_like, scope.find_widget

--#region EHP Damage-Trade, Immunity Filter & Hard Context Gates
local D = {}
local shared = use("assets.dc_shared")
local HAZ = use("assets.dc_hazard")
local NAV = use("assets.dc_nav")

local TIER_CHIP, TIER_HEAVY, TIER_LETHAL = HAZ.TIER_CHIP, HAZ.TIER_HEAVY, HAZ.TIER_LETHAL

local cfg = {
	show_preview = true,
}
D.cfg = cfg

-- Live state published for selfplay & overlay
D.state = "idle"          -- "idle" | "clear" | "lazy" | "step" | "escape" | "tank"
D.active = false          -- true ONLY when v4 actually owns movement this frame
D.pending = nil           -- {tti, free_window, pt, label} during Lazy Dodge window
D.last_reason = ""
D.last_preview = nil      -- {hx, hy, hz, gx, gy, gz, tag, t}
D.commit = nil            -- {x, y, z, set_t, remaining, stall_t}

local def_cache = {f = -1, hero = nil, d = nil}

local function mod_rem(hero, names, gt)
	local best = 0
	for i = 1, #names do
		if NPC.HasModifier(hero, names[i]) then
			-- Locate exact modifier via GetModifiers only when present
			local ok_ms, mods = pcall(NPC.GetModifiers, hero)
			if ok_ms and mods then
				for j = 1, #mods do
					local ok_n, mn = pcall(Modifier.GetName, mods[j])
					if ok_n and mn == names[i] then
						local ok_dt, dt = pcall(Modifier.GetDieTime, mods[j])
						if ok_dt and type(dt) == "number" then
							local rem = dt - gt
							if rem > best then best = rem end
						end
					end
				end
			end
		end
	end
	return best
end

local BKB_MODS = {
	"modifier_black_king_bar_immune", "modifier_magic_immune",
	"modifier_life_stealer_rage", "modifier_juggernaut_blade_fury",
	"modifier_omniknight_martyr", "modifier_dawnbreaker_fire_wreath_magic_immunity_tooltip",
}
local ETHEREAL_MODS = {
	"modifier_ghost_state", "modifier_item_ethereal_blade_ethereal",
	"modifier_muerta_pierce_the_veil_buff", "modifier_muerta_pierce_the_veil",
}
local UNKILLABLE_MODS = {
	"modifier_dazzle_shallow_grave", "modifier_dazzle_shallow_grave_dc", "modifier_troll_warlord_battle_trance",
}
local SUSTAIN_MODS = {
	"modifier_item_satanic_unholy", "modifier_item_bloodstone_active",
	"modifier_item_crimson_guard_extra", "modifier_item_pipe_barrier",
}

local function gt_now()
	if GameRules and GameRules.GetGameTime then
		local ok, t = pcall(GameRules.GetGameTime)
		if ok and type(t) == "number" and t > 0 then return t end
	end
	return os.clock()
end

-- Cache ownership separately from the one-second movement samples. A
-- charge, stun, doorway transition or a lost souvenir must not set the pace.
function D.motion(hero,t,actual)
	local m=D.motion_sample
	if not m or hero~=m.hero or t<m.t or t-m.t>2.2 then
		m={hero=hero,t=t,check=t}
		D.motion_sample=m
	end
	if t>=m.check then
		local fight=use("assets.dc_fight")
		m.phased=fight and fight.has_relic and fight.has_relic(hero,"spectral_prowlers")
		m.oyo=fight and fight.has_relic and fight.has_relic(hero,"oyo_malt_draught")
		m.check=t+0.58
	end
	local prev,age=m.last,t-m.t
	m.t=t
	if not m.oyo or actual<170 or actual>690 or age>1.3 then
		m.last,m.changed,m.alt=nil,nil,nil
		return actual,m.phased
	end
	m.last=actual
	if prev and prev~=actual then
		local ratio=math.max(prev,actual)/math.min(prev,actual)
		if ratio>=1.23 and ratio<=1.49 and (not m.changed or t-m.changed>=0.76) then
			m.changed,m.alt=t,prev
		elseif ratio>1.09 then
			m.changed,m.alt=nil,nil
		end
	end
	if not m.changed or t-m.changed>1.15 then return actual,m.phased end
	-- Plan for a slower second leg; also check wheel crossings at the
	-- observed speed. Never assume that haste will rescue a short dodge.
	local fraction=math.min(1,math.max(0,t-m.changed+0.10))
	local ms=actual+(math.min(actual,m.alt)-actual)*fraction
	return ms,m.phased,actual==ms and m.alt or actual
end

-- Per-frame cached physical/magical/immunity snapshot of local hero
---@return table
-- Howling Mass absorbs earlier hits but expires mid-windup on Tide.
-- A barrier snapshot alone does not promise absorption at impact.
function D.mass_time(hero,t)
	local key=NPC.GetUnitName(hero)
	if key~="npc_dota_hero_bex" and key~="npc_dota_hero_bex_dc" then return end
	local p=D.mass_clock
	if p and p.hero==hero and t>=p.at and t-p.at<0.15 then
		if p.ends then return math.max(0,p.ends-t) end
		return
	end
	p={hero=hero,at=t}
	D.mass_clock=p
	for _,m in ipairs(NPC.GetModifiers(hero) or {}) do
		local ok,name=pcall(Modifier.GetName,m)
		if ok and name and name:find("bex_howling_mass",1,true) then
			local valid,finish=pcall(Modifier.GetDieTime,m)
			if valid and type(finish)=="number" and finish>0 and finish<=t+40 then
				p.ends=math.max(p.ends or 0,finish)
			end
		end
	end
	if p.ends then return math.max(0,p.ends-t) end
end

function D.impact_shield(def,tti)
	if def.mass_time and def.mass_time<=math.max(0,tti)+0.24 then return 0 end
	return def.bar_all or 0
end

local function collision_hull(hero)
	local hull = 24
	if NPC.GetProjectileCollisionSize then
		local ok_h, hv = pcall(NPC.GetProjectileCollisionSize, hero)
		if ok_h and type(hv) == "number" and hv > 8 and hv <= 64 then hull = hv end
	end
	if hull == 24 and NPC.GetHullRadius then
		local ok_h, hv = pcall(NPC.GetHullRadius, hero)
		if ok_h and type(hv) == "number" and hv > 8 then hull = hv end
	end
	return hull
end

local function hero_defenses(hero,forecast,known_hull)
	-- FrameCount may be missing, zero, or frozen after reconnect. Only
	-- dispatch owns a reusable snapshot. Other callbacks sample afresh.
	local f = scope.routines.frame
	local gt = gt_now()
	if f and f~=0 and def_cache.f==f and def_cache.hero==hero and def_cache.d and def_cache.d.gt==gt then
		return def_cache.d
	end
	local cur_hp = math.max(1, Entity.GetHealth(hero) or 1)
	local max_hp = math.max(1, Entity.GetMaxHealth(hero) or 1)
	local mr = 0.25
	if NPC.GetMagicalArmorValue then
		local ok_mr, v_mr = pcall(NPC.GetMagicalArmorValue, hero)
		if ok_mr and type(v_mr) == "number" and v_mr >= 0 and v_mr < 0.99 then mr = v_mr end
	end
	local armor = 0
	if NPC.GetPhysicalArmorValue then
		local ok_ar, v_ar = pcall(NPC.GetPhysicalArmorValue, hero, false)
		if ok_ar and type(v_ar) == "number" then armor = v_ar end
	end
	local phys_red = (0.06 * armor) / (1 + 0.06 * math.abs(armor))
	local bkb_rem = mod_rem(hero, BKB_MODS, gt)
	local eth_rem = mod_rem(hero, ETHEREAL_MODS, gt)
	local grave_rem = mod_rem(hero, UNKILLABLE_MODS, gt)
	local sustain_up = false
	for i = 1, #SUSTAIN_MODS do
		if NPC.HasModifier(hero, SUSTAIN_MODS[i]) then sustain_up = true; break end
	end
	local ms,phased,other_ms
	if not forecast then
		ms,phased,other_ms=D.motion(hero,gt,math.max(1,(NPC.GetMoveSpeed and NPC.GetMoveSpeed(hero)) or 350))
	end
	local hull=known_hull or collision_hull(hero)
	local bar_phys, bar_magic, bar_all = 0, 0, 0
	if NPC.GetBarriers then
		local ok_b, bar = pcall(NPC.GetBarriers, hero)
		if ok_b and type(bar) == "table" then
			bar_phys  = (bar.physical and tonumber(bar.physical.current)) or 0
			bar_magic = (bar.magic and tonumber(bar.magic.current)) or 0
			bar_all   = (bar.all and tonumber(bar.all.current)) or 0
		end
	end
	local ms_e = Enum.ModifierState
	local tethered = (ms_e and ms_e.MODIFIER_STATE_TETHERED and NPC.HasState(hero, ms_e.MODIFIER_STATE_TETHERED))
		or NPC.HasModifier(hero, "modifier_tidehunter_dead_in_the_water")
		or false
	local d = {
		gt = gt, hero=hero,
		cur_hp = cur_hp, max_hp = max_hp, hp_frac = cur_hp / max_hp,
		magic_res = mr, phys_red = phys_red,
		bkb_rem = bkb_rem, eth_rem = eth_rem,
		grave_rem = grave_rem, sustain_up = sustain_up,
		bar_phys = bar_phys, bar_magic = bar_magic, bar_all = bar_all,
		mass_time = bar_all>0 and D.mass_time(hero,gt) or nil,
		ms = ms, hull = hull, tethered = tethered, phased=phased, other_ms=other_ms,
	}
	if not forecast then def_cache.f, def_cache.hero, def_cache.d = f, hero, d end
	return d
end

-- Evaluate threats at the recipient, without changing the local movement
-- sample. A projectile and its wind-up are not two independent hits.
function D.lethal_impact(unit,diff)
	if #HAZ.active_list()==0 or shared.in_airlock or not unit or not Entity.IsEntity(unit)
		or not Entity.IsAlive(unit) or Entity.IsDormant(unit) then return end
	local p=Entity.GetAbsOrigin(unit)
	if not p then return end
	local hull=collision_hull(unit)
	local hits=HAZ.imminent_hits(unit,p.x,p.y,gt_now(),hull)
	if not hits then return end
	local def=hero_defenses(unit,true,hull)
	local scale=0.55+0.10*math.max(1,math.min(5,tonumber(diff) or D.difficulty or 3))
	local magic,phys,all,hp=def.bar_magic,def.bar_phys,def.bar_all,def.cur_hp
	local sources
	for _,event in ipairs(hits) do
		local h,dt=event.h,event.tti
		if def.grave_rem<=dt and not ((h.dt=="magic" or h.blocked_by_immunity) and not h.bkb and def.bkb_rem>dt)
			and not (h.dt=="phys" and def.eth_rem>dt) then
			local raw=h.hp_pct and def.max_hp*h.hp_pct/100 or event.damage*scale
			local kind=h.dt
			local post=raw*(kind=="magic" and (1-def.magic_res) or kind=="phys" and (1-def.phys_red) or 1)
			local single=kind=="magic" and def.bar_magic or kind=="phys" and def.bar_phys or 0
			local threshold=def.cur_hp+D.impact_shield(def,dt)
			if post>=threshold+single then return dt end
			-- Sum only launched shots from different known casters. Spend
			-- each damage-type barrier and the universal pool once.
			local shot=h.layer=="lin" or (h.layer=="trk" and h.target_ent==unit)
			if shot and h.source_idx and not (sources and sources[h.source_idx]) then
				sources=sources or {}
				sources[h.source_idx]=true
				-- A barrier expiring between impacts loses its unused part.
				-- Previously absorbed damage never reaches HP retroactively.
				if kind=="magic" then
					local used=math.min(magic,post)
					magic,post=magic-used,post-used
				elseif kind=="phys" then
					local used=math.min(phys,post)
					phys,post=phys-used,post-used
				end
				all=math.min(all,D.impact_shield(def,dt))
				local used=math.min(all,post)
				all,hp=all-used,hp-(post-used)
				if hp<=0 then return dt end
			end
		end
	end
end

-- Hard Context Gates: returns can_run (bool), can_walk (bool), reason (string)
-- Ensures native v4 NEVER interferes with airlock, shop, dialogs, or Umbrella Minigames Helpers!
local MINIGAME_KEYS = {"cannon", "unicycle", "globe", "tight_rope", "rope", "mystery", "chicken"}

local function check_context(hero, ctx)
	if not (hero and Entity.IsEntity(hero) and Entity.IsAlive(hero)) then
		return false, false, "dead"
	end
	if shared.in_airlock or (ctx and (ctx.in_airlock or ctx.in_vestibule or ctx.finale_commit or ctx.dialog)) then
		return false, false, (ctx and (ctx.in_vestibule or ctx.finale_commit)) and "door_commit" or "airlock"
	end
	local enc = tostring((ctx and ctx.encounter) or shared.run_stage or ""):lower()
	if enc ~= "" then
		if enc:find("^bonus_") and enc ~= "bonus_player_battle" then
			return false, false, "minigame"
		end
		for i = 1, #MINIGAME_KEYS do
			if enc:find(MINIGAME_KEYS[i], 1, true) then
				return false, false, "minigame"
			end
		end
	end
	if NPC.HasModifier(hero, "modifier_dark_carnival_mystery_box_in_box")
		or NPC.HasModifier(hero, "modifier_dark_carnival_tight_rope_walking")
		or NPC.HasModifier(hero, "modifier_dark_carnival_tight_rope_ready") then
		return false, false, "minigame_mod"
	end
	local ms_e = Enum.ModifierState
	if ms_e then
		if (ms_e.MODIFIER_STATE_INVULNERABLE and NPC.HasState(hero, ms_e.MODIFIER_STATE_INVULNERABLE))
			or (ms_e.MODIFIER_STATE_OUT_OF_GAME and NPC.HasState(hero, ms_e.MODIFIER_STATE_OUT_OF_GAME)) then
			return false, false, "invuln"
		end
		if NPC.IsStunned(hero)
			or (ms_e.MODIFIER_STATE_HEXED and NPC.HasState(hero, ms_e.MODIFIER_STATE_HEXED))
			or (ms_e.MODIFIER_STATE_FEARED and NPC.HasState(hero, ms_e.MODIFIER_STATE_FEARED))
			or (ms_e.MODIFIER_STATE_TAUNTED and NPC.HasState(hero, ms_e.MODIFIER_STATE_TAUNTED))
			or (ms_e.MODIFIER_STATE_COMMAND_RESTRICTED and NPC.HasState(hero, ms_e.MODIFIER_STATE_COMMAND_RESTRICTED)) then
			return false, false, "disabled"
		end
		if ms_e.MODIFIER_STATE_ROOTED and NPC.HasState(hero, ms_e.MODIFIER_STATE_ROOTED) then
			return true, false, "rooted"
		end
	end
	if __hero_channel_like and __hero_channel_like(hero) and not NPC.IsChannellingAbility(hero) then
		-- Pseudo-channel (outpost / chest interact): still allow dodging lethal threats
		return true, true, "pchan"
	end
	return true, true, "ok"
end

-- Chip-damage face-tank threshold (% of current HP) by difficulty
local CHIP_THRESH = { [1] = 0.18, [2] = 0.18, [3] = 0.14, [4] = 0.10, [5] = 0.07 }

-- Physics-Based EHP Damage-Trade & Immunity Filter.
-- Returns: want_dodge (bool), tag (string: "bkb"|"ethereal"|"barrier"|"grave"|"tank_chip"|"rush_door"|"lethal"|"cc"|"dmg"|"spotlight")
local function should_dodge(hz, tti, def, diff, rush_door, barrage_mult, ctx)
	if not hz then return false, "none" end
	-- A ready grab is not a cast. Do not retreat back into the room
	-- while running for the gate. Active slams, charges, Trample and
	-- the Roshan wavefront still go through their normal hit tests.
	-- A soft drain does less damage than reversing into a packed wave at the door.
	if ctx and ctx.exit_lane then
		if hz.siphon_reach then return false,"exit_siphon_range" end
		if hz.siphon and ctx.exit_swarm then return false,"exit_swarm" end
	end
	if ctx and ctx.exit_run then
		if hz.precaution and (hz.pulverize or hz.swipe_reach or hz.flop_ready or hz.jump_ready or hz.smash_ready) then return false,"exit_reach" end
		if ctx.exit_roshan and hz.roshan_body then return false,"exit_steer" end
	end
	if hz.finale_center and #HAZ.safe_zones()>0 then return false,"keep_spotlight" end
	if hz.infest then return true,"infest" end
	if hz.sh == "safe_zone" then return true, "spotlight" end
	local t_in = tonumber(tti) or 0
	if hz.landing and hz.eta then t_in = math.max(t_in, hz.eta - def.gt) end

	-- 1) Active BKB completely negates non-piercing magical threats (Cogliacci Whip/Impalement/Bounce, Lich Icicles, Pugna Blast!)
	if (hz.dt == "magic" or hz.blocked_by_immunity) and not hz.bkb and def.bkb_rem > t_in + 0.14 then
		return false, "bkb"
	end
	-- 2) Ethereal / Ghost negates non-CC physical threats
	if hz.dt == "phys" and not hz.cc and def.eth_rem > t_in + 0.14 then
		return false, "ethereal"
	end
	-- Compute real post-mitigation damage vs current HP early (used by barrier, rush_door, and chip trade!)
	-- A shield sufficient for one tick does not cover a full Trample or a burning patch.
	if hz.jump_ready then return true,"jump_ready" end
	if hz.gush then return true,"gush" end
	if HAZ.escape.urgent(hz) then return true,"escape" end
	local d_idx = math.max(1, math.min(5, tonumber(diff) or 3))
	local mult = (hz.barrage and barrage_mult and barrage_mult > 1) and barrage_mult or 1
	-- The spell KV contains projectile geometry only. On high difficulty the
	-- late waves hit for 630+ per shot, often three on the same line.
    -- A late clown deals far more than the static 275 in the ability table.
    -- The HUD badge can still be loading when the first shot arrives.
    local avoid_clown=false
    if hz.ranged_shot then
        if def.clown_guard==nil then
            local name=def.hero and NPC.GetUnitName(def.hero)
            local stage=tonumber(tostring((ctx and ctx.encounter) or shared.run_stage or ""):match("combat_(%d+)")) or 0
            def.clown_guard=stage>=10 or name=="npc_dota_hero_sniper" or name=="npc_dota_hero_sniper_dc"
        end
        avoid_clown=d_idx>=4 or def.clown_guard
    end
    local scaled=hz.ranged_shot and d_idx>=4
	local raw = math.max(tonumber(hz.dmax) or 650,scaled and 630 or 0) * (0.55 + d_idx * 0.10) * mult
	if hz.ranged_shot then
        -- A ranged clown has 250–275 physical damage even on the first tier.
        -- Do not discount the base attack again, or spend a shield twice.
        if def.clown_pair==nil and def.hero then
            local p=Entity.GetAbsOrigin(def.hero)
            def.clown_pair=p and HAZ.clown_volley(p.x,p.y,def.gt,def.hull) or false
        end
        avoid_clown=avoid_clown or def.clown_pair
        raw=math.max(raw,avoid_clown and 630 or 275)*(def.clown_pair and 2 or 1)
    end
    if hz.hp_pct then raw = math.ceil(def.max_hp * hz.hp_pct / 100) end
	local post = raw
	local shield = D.impact_shield(def,t_in)
	if hz.dt == "magic" then
		post = raw * (1 - def.magic_res)
		shield = shield + (def.bar_magic or 0)
	elseif hz.dt == "phys" then
		post = raw * (1 - def.phys_red)
		shield = shield + (def.bar_phys or 0)
	end
	-- 2b) Active barrier (Pipe / Crimson / Solar / augment shields) absorbs non-CC, non-lethal damage -> keep 100% DPS!
	if not hz.cc and not hz.pie_size and hz.t < TIER_LETHAL and shield > 0 then
		if shield >= post + 35 then
			return false, "barrier"
		end
		post = math.max(0, post - shield)
	end
	local pct = post / def.cur_hp

	-- 3) On the doorstep of an OPEN backstage exit (rush_door): only dodge genuine lethal / fatal bursts!
	-- Never let a non-lethal puddle, slow, or chip projectile bounce the hero away from the open door.
	-- A smash stuns through immunity and can stop the exit itself.
	if rush_door and hz.landing ~= "smash" then
		if hz.t < TIER_LETHAL and pct < 0.45 and not (hz.cc and def.hp_frac < 0.35) then
			return false, "rush_door"
		end
	end
	-- Pie slow matters even at full HP. A generic landing marker does not
	-- carry reliable damage data and may be the only event for that shot.
	if avoid_clown and def.grave_rem<=t_in+0.30 then return true, "clown_volley" end
	if hz.whoopie then return true, "whoopie" end
	if hz.pie_size then
		return true, "landing"
	end
	-- Only trade a timed hit while death prevention covers the impact.
	if def.grave_rem > t_in + 0.30 and not hz.cc and hz.sh ~= "zone" then
		return false, "grave"
	end
	-- 4) Lethal or hard CC -> ALWAYS dodge
	if hz.cc then return true, "cc" end
	if hz.t == TIER_LETHAL then return true, "lethal" end

	-- 5) Estimate real post-mitigation damage vs current HP
	if pct >= 0.42 then return true, "heavy_dmg" end

	local thresh = CHIP_THRESH[d_idx] or 0.12
	if def.sustain_up and def.hp_frac >= 0.50 then
		thresh = thresh * 1.50
	end
	if pct < thresh and def.hp_frac >= 0.52 then
		return false, "tank_chip"
	end
	-- Tiny non-CC chip projectiles (e.g. 70-dmg Bubble Cannon): don't break kiting/DPS unless actually low HP!
	if hz.t <= TIER_CHIP and pct < thresh * 0.70 and def.hp_frac >= 0.32 then
		return false, "tank_chip"
	end
	return true, "dmg"
end

-- Channel preservation: never cancel Freezing Field / Shriek / Illuminate / Mortimer Kisses for chip damage!
local function should_break_channel(q, def)
	if q.outside_safe or q.has_cc or q.max_tier >= TIER_LETHAL then return true end
	if q.max_tier >= TIER_HEAVY and def.hp_frac < 0.55 then return true end
	return false
end
--#endregion
--#region 60Hz Bullet-Hell Solver (Instant Frame-0 Reaction, Exit Hysteresis, Predictive Intercept, Order Gate)

local WHEEL_DELAY = 0.09 -- base reaction delay; auto-scaled upward with live NetChannel latency!
local WHEEL_ORDER = {lag=WHEEL_DELAY,forecast_hold=0.55}
local lat_cache = {t = -1, v = 0.05}
local function auto_latency()
	local now_c = os.clock()
	if now_c >= lat_cache.t and now_c - lat_cache.t < 0.50 then return lat_cache.v end
	lat_cache.t = now_c
	local lat = 0.05
	if NetChannel and NetChannel.GetAvgLatency then
		local ok_in, v_in = pcall(NetChannel.GetAvgLatency, 0)
		local ok_out, v_out = pcall(NetChannel.GetAvgLatency, 1)
		local tot = ((ok_in and type(v_in) == "number") and v_in or 0) + ((ok_out and type(v_out) == "number") and v_out or 0)
		if tot > 0.005 and tot < 0.50 then lat = tot end
	end
	lat_cache.v = lat
	return lat
end
local RAY_N = 24
local RAY_COS, RAY_SIN = {}, {}
for i = 1, RAY_N do
	local a = ((i - 1) / RAY_N) * math.pi * 2
	RAY_COS[i] = math.cos(a)
	RAY_SIN[i] = math.sin(a)
end

local ORDER_MOVE = Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION
local ORDER_AMOVE = Enum.UnitOrder.DOTA_UNIT_ORDER_ATTACK_MOVE
local ORDER_ATK = Enum.UnitOrder.DOTA_UNIT_ORDER_ATTACK_TARGET
local ISSUER = Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY
local DODGER_TAG = "dc_dodger"

local detour_side, detour_until = 0, 0
local last_hold = false
local last_move_t = 0
local last_move_x, last_move_y = nil, nil
local last_move_log_t = 0
local last_move_defer_t = 0
local last_escape_t = 0
local escape_sent = {}
local velocity_sweep=0
local enemy_vel = {}       -- [entIdx] = {x, y, vx, vy, t} for 0.45s enemy motion prediction
local stall_dirs = {}      -- up to 4 {ux, uy, until_t}: blacklists multiple blocked directions so L<->R ping-pong NEVER happens!
local stall_streak = {n = 0, x = 0, y = 0, last_t = 0, yield_until = 0}

local font = Render and Render.LoadFont and Render.LoadFont("Inter", Enum.FontCreate.FONTFLAG_ANTIALIAS, 600) or nil
local COL_PREVIEW = Color(85, 245, 145, 235)
local COL_LAZY    = Color(120, 210, 255, 235)
local COL_TANK    = Color(255, 215, 90, 235)
local COL_ESC     = Color(255, 95, 220, 245)

-- Bulletproof walkability check:
--   1) Skips hero's own starting 48u for trees so standing near a tree NEVER locks all 24 directions!
--   2) Rejects cliff/ledge elevation jumps (|gz - z| > 64) so hero NEVER tries to step off a cliff!
--   3) Uses realistic Dota 2 tree clearance (66u dest / 64u path, matching ~48u trunk + 24u hero hull) and returns (dest_ok, line_clear).
local function check_walkable(hx, hy, cx, cy, z)
	if World and World.GetGroundZ then
		local ok_z, gz = pcall(World.GetGroundZ, cx, cy)
		if ok_z and type(gz) == "number" and math.abs(gz - z) > 64 then
			return false, false
		end
	end
	if NAV and NAV.grid_ok then
		if not NAV.grid_ok(cx, cy, z) then return false, false end
		if NAV.wall_blocked_xy and NAV.wall_blocked_xy(cx, cy) then return false, false end
		if NAV.tree_blocked_pt and NAV.tree_blocked_pt(cx, cy, 66) then return false, false end
		local dx, dy = cx - hx, cy - hy
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist < 1 then return true, true end
		local nx, ny = -dy/dist * 16, dx/dist * 16
		local steps = math.max(1, math.ceil(dist / 26))
		local clear = true
		for i = 1, steps do
			local d_now = dist * (i / steps)
			if d_now >= 18 then
				local px, py = hx + dx * (i / steps), hy + dy * (i / steps)
				-- Sample the shoulders too. A centre line alone admits corners
				-- where the hero hull hits a tree lane or the edge of a wall.
				if d_now >= 48 and (not NAV.grid_ok(px+nx,py+ny,z) or not NAV.grid_ok(px-nx,py-ny,z)
					or (NAV.wall_blocked_xy and (NAV.wall_blocked_xy(px+nx,py+ny) or NAV.wall_blocked_xy(px-nx,py-ny)))) then
					return true, false
				end
				if not NAV.grid_ok(px, py, z) or (NAV.wall_blocked_xy and NAV.wall_blocked_xy(px, py))
					or (d_now >= 48 and NAV.tree_blocked_pt and NAV.tree_blocked_pt(px, py, 64)) then
					clear = false
					break
				end
			end
		end
		return true, clear
	end
	local ok = (not GridNav or not GridNav.IsTraversable) or GridNav.IsTraversable(Vector(cx, cy, z))
	return ok, ok
end

local function hero_forward(hero)
	local ok_r, rot = pcall(Entity.GetRotation, hero)
	if ok_r and rot and rot.GetForward then
		local ok_f, fwd = pcall(rot.GetForward, rot)
		if ok_f and fwd then
			local l = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
			if l > 0.001 then return fwd.x / l, fwd.y / l end
		end
	end
	return nil, nil
end

local function face_time(hero, x, y, z)
	if NPC.GetTimeToFacePosition then
		local ok, ft = pcall(NPC.GetTimeToFacePosition, hero, Vector(x, y, z))
		if ok and type(ft) == "number" and ft >= 0 then
			return math.min(0.36, ft)
		end
	elseif NPC.GetTimeToFace then
		local ok, ft = pcall(NPC.GetTimeToFace, hero, Vector(x, y, z))
		if ok and type(ft) == "number" and ft >= 0 then
			return math.min(0.36, ft)
		end
	end
	return 0.12
end

local function dead_end_penalty(x, y, z)
	if not (NAV and NAV.grid_ok) then return 0 end
	local open = 0
	if NAV.grid_ok(x + 110, y, z) then open = open + 1 end
	if NAV.grid_ok(x - 110, y, z) then open = open + 1 end
	if NAV.grid_ok(x, y + 110, z) then open = open + 1 end
	if NAV.grid_ok(x, y - 110, z) then open = open + 1 end
	if open <= 1 then return -480 end
	if open == 2 then return -150 end
	return 0
end

-- Snapshot allies once per decision, never scan the roster for every candidate.
local function ally_positions(hero)
	local out = {}
	local ok, list = pcall(Heroes.GetAll)
	if not ok or not list then return out end
	local team = Entity.GetTeamNum(hero)
	for i=1,#list do
		local h = list[i]
		if h and h ~= hero and Entity.IsEntity(h) and Entity.IsAlive(h)
			and Entity.GetTeamNum(h) == team and not NPC.IsIllusion(h) then
			local ok_p, p = pcall(Entity.GetAbsOrigin,h)
			if ok_p and p then out[#out+1] = p end
		end
	end
	return out
end

local function nearest_ally_dist(allies,x,y)
	local d2 = math.huge
	for i=1,#allies do
		local p = allies[i]
		d2 = math.min(d2,(p.x-x)^2+(p.y-y)^2)
	end
	return math.sqrt(d2)
end

-- Predictive boss/miniboss fast cone & enrage signatures (checked via live Ability.GetCooldown + modifiers!)
local PREDICT_CONES = {
	dark_carnival_sven_automaton_cleaving_strike = 540,
	dark_carnival_sven_automaton_cleave_wave     = 640,
	dark_carnival_life_stealer_automaton_swipe   = 530,
	dark_carnival_cogliacci_whip                 = 520,
	giga_clown_melee_smash                       = 440,
	giga_frog_melee_smash                        = 430,
	dark_carnival_gaoler_melee_smash             = 460,
}
local ENRAGE_MODS = {
	"modifier_sven_gods_strength",
	"modifier_dark_carnival_sven_automaton_gods_strength",
}

local function ent_facing(e)
	if not (e and Entity.GetRotation) then return nil, nil end
	local ok_r, rot = pcall(Entity.GetRotation, e)
	if ok_r and rot and rot.GetForward then
		local ok_f, fwd = pcall(rot.GetForward, rot)
		if ok_f and fwd then
			local fl = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
			if fl > 0.001 then return fwd.x / fl, fwd.y / fl end
		end
	end
	return nil, nil
end

-- Snapshot nearby enemy NPCs ONCE per decision for bodyblock detection, creep-crowd avoidance,
-- 0.45s enemy motion prediction, ready-skill cone prediction, and Sven/Lifestealer Enrage detection!
-- Returns: enemies, blockers (nil if phased), close_melee_count, tether_anchor, pack_info, enraged_boss
local enemy_snapshot
local function collect_enemies(hero, hpos, want_anchor, gt, reuse)
	local t_now=gt or gt_now()
	local prev=reuse and enemy_snapshot
	local want=want_anchor==true
	if prev and prev.t==t_now and prev.hero==hero and prev.want==want and prev.x==hpos.x and prev.y==hpos.y then
		return prev.units,prev.blockers,prev.close,prev.anchor,prev.pack,prev.boss
	end
	local my_team = Entity.GetTeamNum(hero)
	local ok_n, npcs = pcall(NPCs.InRadius, hpos, 920, my_team or 2, Enum.TeamType.TEAM_ENEMY)
	if not (ok_n and type(npcs) == "table" and #npcs > 0) then return nil, nil, 0, nil, nil, nil end
	local hx, hy = hpos.x, hpos.y
	if t_now>=velocity_sweep or t_now<velocity_sweep-2 then
		velocity_sweep=t_now+2
		for idx,e in pairs(enemy_vel) do
			if t_now<e.t or t_now-e.t>0.70 then enemy_vel[idx]=nil end
		end
	end
	local ms_e = Enum.ModifierState
	local phased = (ms_e and ms_e.MODIFIER_STATE_NO_UNIT_COLLISION and NPC.HasState(hero, ms_e.MODIFIER_STATE_NO_UNIT_COLLISION))
		or (D.motion_sample and D.motion_sample.hero==hero and D.motion_sample.phased)
	local out, blk = {}, nil
	if not phased then blk = {} end
	local n, bn, close_m = 0, 0, 0
	local anchor, anchor_d2 = nil, 460 * 460
	local px_sum, py_sum, pw_sum, has_heavy = 0, 0, 0, false
	local enraged_boss, enraged_d2 = nil, math.huge
	for i = 1, #npcs do
		local e = npcs[i]
		local eidx=scope.live_index(e)
		if eidx then
			local ok_p, p = pcall(Entity.GetAbsOrigin, e)
			if ok_p and p then
				local hu = (NPC.GetHullRadius and NPC.GetHullRadius(e)) or 24
				local ar = (NPC.GetAttackRange and NPC.GetAttackRange(e)) or 150
				local is_r
				if NPC.IsRanged then
					is_r = (NPC.IsRanged(e) == true)
				else
					is_r = (ar > 260)
				end
				local mhp = (Entity.GetMaxHealth and Entity.GetMaxHealth(e)) or 0
				local is_boss_e = (NPC.IsBoss and NPC.IsBoss(e) == true) or false
				local is_heavy = (mhp >= 5000) or is_boss_e
				local is_ch = (NPC.IsChannellingAbility and NPC.IsChannellingAbility(e) == true) or false
				local is_enr,ls_rage = false,false
				if is_heavy and NPC.HasModifier then
					for mi = 1, #ENRAGE_MODS do
						if NPC.HasModifier(e, ENRAGE_MODS[mi]) then is_enr = true; break end
					end
					if not is_enr then
						for _,id in ipairs(HAZ.LS_RAGE_MODS) do
							if NPC.HasModifier(e,id) and HAZ.ls_rage(id,NPC.GetModifier and NPC.GetModifier(e,id)) then
								is_enr,ls_rage=true,true
								break
							end
						end
					end
				end
				-- Smooth velocity tracker for 0.45s motion prediction
				local vx, vy = 0, 0
				if eidx then
					local ev = enemy_vel[eidx]
					if ev and t_now >= ev.t and (t_now - ev.t) < 0.70 then
						local dt = t_now - ev.t
						if dt >= 0.04 then
							local nvx, nvy = (p.x - ev.x) / dt, (p.y - ev.y) / dt
							if nvx * nvx + nvy * nvy <= 1200 * 1200 then
								ev.vx = ev.vx * 0.40 + nvx * 0.60
								ev.vy = ev.vy * 0.40 + nvy * 0.60
							else
								ev.vx, ev.vy = 0, 0
							end
							ev.x, ev.y, ev.t = p.x, p.y, t_now
						end
						vx, vy = ev.vx, ev.vy
					else
						enemy_vel[eidx] = {x = p.x, y = p.y, vx = 0, vy = 0, t = t_now}
					end
				end
				local pred_x = p.x + math.max(-340, math.min(340, vx * 0.45))
				local pred_y = p.y + math.max(-340, math.min(340, vy * 0.45))
				local efx, efy = nil, nil
				local ready_cone_r = 0
				if is_ch or is_heavy or is_enr then
					efx, efy = ent_facing(e)
				end
				-- Predictive skill readiness: detect bosses/elites whose fast lethal cone/smash has CD <= 0.65s!
				if is_heavy and NPC.GetAbilityByIndex and Ability and Ability.GetCooldown then
					for slot = 0, 5 do
						local ok_a, ab = scope.read_slot(e, slot)
						if ok_a and ab and Entity.IsAbility(ab) and not (Ability.IsPassive and Ability.IsPassive(ab)) then
							local ok_an, anm = pcall(Ability.GetName, ab)
							local cr = ok_an and anm and PREDICT_CONES[anm] or nil
							if cr then
								local ok_cd, cd = pcall(Ability.GetCooldown, ab)
								if ok_cd and type(cd) == "number" and cd <= 0.65 then
									local eff_r = is_enr and (cr + 95) or cr
									if eff_r > ready_cone_r then ready_cone_r = eff_r end
								end
							end
						end
					end
				end
				if is_enr and ready_cone_r < 580 then ready_cone_r = 580 end
				local reach = ar + hu + (is_r and 0 or 55)
				local dx, dy = p.x - hx, p.y - hy
				local d2 = dx * dx + dy * dy
				local is_anchor = false
				if want_anchor and d2 <= anchor_d2 and NPC.GetUnitName then
					local ok_u, un = pcall(NPC.GetUnitName, e)
					if ok_u and type(un) == "string" and un:lower():find("tidehunter_anchor", 1, true) then
						is_anchor = true
						anchor_d2 = d2
						anchor = {x = p.x, y = p.y, r = 325}
					end
				end
				if not is_anchor then
					if not is_r and d2 <= 380 * 380 then close_m = close_m + 1 end
					if is_heavy and d2 <= 780 * 780 then has_heavy = true end
					if d2 <= 820 * 820 then
						local wt = (is_heavy and 3.0 or 1.0) * (is_r and 0.7 or 1.4) * (is_ch and 1.6 or 1.0) * (is_enr and 1.8 or 1.0)
						px_sum = px_sum + pred_x * wt
						py_sum = py_sum + pred_y * wt
						pw_sum = pw_sum + wt
					end
				end
				n = n + 1
				out[n] = {
					npc = e, x = p.x, y = p.y, px = pred_x, py = pred_y, vx = vx, vy = vy,
					r = hu, ranged = is_r, reach = reach, is_anchor = is_anchor,
					heavy = is_heavy, channeling = is_ch, enraged = is_enr, ls_rage=ls_rage,
					fx = efx, fy = efy, ready_cone_r = ready_cone_r,
				}
				if is_enr and not is_anchor and d2 < enraged_d2 then
					enraged_d2 = d2
					enraged_boss = out[n]
				end
				if blk and not is_anchor and hu >= 16 and d2 <= 620 * 620 then
					bn = bn + 1
					blk[bn] = out[n]
				end
			end
		end
	end
	local pack = (pw_sum > 0) and {x = px_sum / pw_sum, y = py_sum / pw_sum, w = pw_sum, has_heavy = has_heavy, close_m = close_m} or nil
	enemy_snapshot={hero=hero,t=t_now,want=want,x=hx,y=hy,units=n>0 and out or nil,blockers=bn>0 and blk or nil,
		close=close_m,anchor=anchor,pack=pack,boss=enraged_boss}
	return enemy_snapshot.units,enemy_snapshot.blockers,close_m,anchor,pack,enraged_boss
end

-- Score penalty for landing inside / advancing into enemy creep packs, predicted enemy paths,
-- channeling streams, ready boss firing cones, or enraged Sven/Lifestealer!
local function creep_crowd_penalty(cx, cy, hx, hy, enemies, is_ranged, hp_frac, pack, kiting, is_boss)
	if not enemies then return 0 end
	local pen = 0
	local near_m = 0
	local low_mul = (hp_frac and hp_frac < 0.55) and 1.45 or 1.0
	for i = 1, #enemies do
		local e = enemies[i]
		if not e.is_anchor then
			local dx, dy = cx - e.x, cy - e.y
			local d2 = dx * dx + dy * dy
			-- Predictive 0.45s position check: don't step into where a chasing creep/boss is running TO!
			local pdx, pdy = cx - (e.px or e.x), cy - (e.py or e.y)
			local pd2 = pdx * pdx + pdy * pdy
			local min_d2 = math.min(d2, pd2)
			if not e.ranged then
				local safe_r
				if e.enraged then
					safe_r = is_ranged and 640 or 540
				elseif is_ranged then
					safe_r = math.max(e.heavy and 440 or 350, (e.reach or 175) + (e.heavy and 210 or 155))
				else
					safe_r = math.max(185, (e.reach or 165) + 45)
				end
				if min_d2 < safe_r * safe_r then
					near_m = near_m + 1
					local d = math.sqrt(min_d2)
					local dep = (safe_r - d) / safe_r
					local hmul = e.enraged and 2.1 or (e.heavy and 1.55 or 1.0)
					if is_ranged or e.enraged then
						pen = pen - (540 * dep + (d < (e.enraged and 380 or 220) and 480 or 0)) * low_mul * hmul
					else
						if near_m >= 3 or (hp_frac and hp_frac < 0.45) then
							pen = pen - (340 * dep + (d < 130 and 220 or 0)) * low_mul * hmul
						else
							pen = pen - 85 * dep
						end
					end
				end
			elseif is_ranged then
				-- Don't dodge face-first onto ranged enemies (e.g. Bubble Frog / Flamethrower / Jester)
				if min_d2 < 310 * 310 then
					pen = pen - 380 * (1 - math.sqrt(min_d2) / 310) * low_mul
				end
			end
			-- NEVER step directly into the firing cone of a channeling enemy (Bubble Cannon / Flamethrower stream)!
			if e.channeling and e.fx and d2 > 16 and d2 < 740 * 740 then
				local d = math.sqrt(d2)
				local dot = (dx * e.fx + dy * e.fy) / d
				if dot > 0.70 then
					pen = pen - 950 * (dot - 0.65) / 0.35
				end
			end
			-- Predictive ready-cone avoidance (Sven Cleaving Strike / Lifestealer Swipe / Giga Smash off cooldown!):
			-- penalize standing in front of his facing direction, reward flanking to his side/back BEFORE cast starts!
			if (e.ready_cone_r or 0) > 0 and e.fx and d2 > 16 and d2 < (e.ready_cone_r * e.ready_cone_r) then
				local d = math.sqrt(d2)
				local dot = (dx * e.fx + dy * e.fy) / d
				if dot > 0.52 then
					local enr_w = e.enraged and 1150 or 680
					pen = pen - enr_w * ((dot - 0.50) / 0.50) * (1 - 0.35 * d / e.ready_cone_r)
				elseif dot < 0.15 and not e.enraged then
					pen = pen + 190
				end
			end
		end
	end
	-- Exponential swarm penalty when 3+ melee creeps surround candidate point
	if near_m >= 3 then
		pen = pen - (near_m - 2) * (is_ranged and 400 or 260) * low_mul
	end
	-- On non-boss waves (or while actively kiting), never dodge FORWARD into the enemy pack centroid!
	if is_ranged and not is_boss and pack and hx and hy and (kiting or pack.w >= 2.2 or pack.has_heavy) then
		local d0 = math.sqrt((hx - pack.x)^2 + (hy - pack.y)^2)
		local d1 = math.sqrt((cx - pack.x)^2 + (cy - pack.y)^2)
		local delta = d1 - d0 -- positive = away from swarm, negative = deeper INTO swarm!
		if delta < -25 then
			pen = pen + math.max(-900, delta * (kiting and 3.6 or 2.6)) * low_mul
		elseif delta > 25 then
			pen = pen + math.min(340, delta * (kiting and 1.35 or 0.75))
		end
	end
	return pen
end

local function segment_bodyblocked(hx, hy, cx, cy, hero_hull, blockers)
	if not blockers then return false end
	local sx, sy = cx - hx, cy - hy
	local sl2 = sx * sx + sy * sy
	if sl2 < 100 then return false end
	for i = 1, #blockers do
		local b = blockers[i]
		local frac = ((b.x - hx) * sx + (b.y - hy) * sy) / sl2
		if frac > 0 then
			frac = math.min(1, frac)
			local px, py = hx + sx * frac, hy + sy * frac
			local dx, dy = b.x - px, b.y - py
			local rad = hero_hull + b.r + 12
			if dx * dx + dy * dy < rad * rad then
				return true
			end
		end
	end
	return false
end

local function nearest_spotlight(hx, hy)
	local szs = HAZ.safe_zones and HAZ.safe_zones() or nil
	if not (szs and #szs > 0) then return nil, 99999 end
	local best, best_d = nil, 99999
	for i = 1, #szs do
		local sz = szs[i]
		if sz.x and sz.y then
			local dx, dy = hx - sz.x, hy - sz.y
			local d = math.sqrt(dx * dx + dy * dy)
			if d < best_d then best_d = d; best = sz end
		end
	end
	return best, best_d
end

-- Keep the same margin in the planner, order filter and recentering test.
local function light_core(sz,hero)
	local hp=hero_defenses(hero).hp_frac
	if hp<0.42 then return math.max(45,math.min(65,(sz.r or 305)*0.27)) end
	if not NPC.IsRanged(hero) then
		if (sz.vx or 0)^2+(sz.vy or 0)^2>45^2 then
			return math.max(45,math.min(128,(sz.r or 305)*0.43))
		end
		return math.max(45,(sz.r or 305)-math.max(64,(NPC.GetHullRadius(hero) or 24)+42))
	end
	if hp>=0.58 and (sz.vx or 0)^2+(sz.vy or 0)^2<=45^2 then
		return math.max(45,(sz.r or 305)-math.max(92,(NPC.GetHullRadius(hero) or 24)+68))
	end
	return math.max(45,math.min(100,(sz.r or 305)*0.32))
end

function D.light_attack_ok(hero,sz,hx,hy)
	if not sz then return true end
	local dx,dy=hx-sz.x,hy-sz.y
	local vx,vy=sz.vx or 0,sz.vy or 0
	local r=math.max(45,(sz.r or 305)-math.max(60,(NPC.GetHullRadius(hero) or 24)+36))
	if dx*dx+dy*dy>r*r then return false end
	if vx*vx+vy*vy<=45^2 then return true end
	local limit=math.min(r,light_core(sz,hero)+48)
	return (dx-vx*0.36)^2+(dy-vy*0.36)^2<=limit*limit
end

local function melee_hulls(hero,target)
	if not target or NPC.IsRanged(hero) or not Entity.IsNPC(target) then return 0 end
	return (NPC.GetHullRadius(hero) or 24) + (NPC.GetHullRadius(target) or 24)
end

local function spotlight_lead(sz)
	local sr = math.max(65, (sz.r or 305) - 54)
	local ox, oy = (sz.vx or 0) * 0.28, (sz.vy or 0) * 0.28
	local ol = math.sqrt(ox * ox + oy * oy)
	local cap = sr * 0.42
	if ol > cap and ol > 0.001 then
		ox, oy = ox * (cap / ol), oy * (cap / ol)
	end
	return sz.x + ox, sz.y + oy, sr
end

-- Seven of ten spokes fire per wave. Group actual bearings by launch,
-- then test each wave and the gaps shared with the next one.
local function radial_gaps(add,hx,hy,hull,t,pri)
	local waves = {}
	for _,h in ipairs(HAZ.active_list()) do
		if h.radial_ray then
			local wave
			for _,g in ipairs(waves) do
				if math.abs(g.t-h.launch)<0.20 and (g.x-h.ox)^2+(g.y-h.oy)^2<100^2 then wave=g; break end
			end
			if not wave then
				wave={x=h.ox,y=h.oy,t=h.launch,w=h.w,speed=h.spd}
				waves[#waves+1]=wave
			end
			wave[#wave+1]=math.atan(h.uy,h.ux)
		end
	end
	-- A rotated volley can leave a narrower common gap between two waves.
	local count=#waves
	local sampled_x,sampled_y
	for i=1,count do
		local a=waves[i]
		for k=i+1,count do
			local b=waves[k]
			if (a.x-b.x)^2+(a.y-b.y)^2<48^2 and math.abs(a.t-b.t)<1.9 then
				local pair={x=a.x,y=a.y,t=math.min(a.t,b.t),w=math.max(a.w,b.w),speed=a.speed,pair=true}
				for _,angle in ipairs(a) do pair[#pair+1]=angle end
				for _,angle in ipairs(b) do pair[#pair+1]=angle end
				waves[#waves+1]=pair
			end
		end
	end
	for _,g in ipairs(waves) do
		local dx,dy=hx-g.x,hy-g.y
		local d=math.sqrt(dx*dx+dy*dy)
		if #g>=2 and (t-g.t)*g.speed<d+g.w+hull+90 then
			table.sort(g)
			if d>1 and not g.pair and (g.x~=sampled_x or g.y~=sampled_y) then
				sampled_x,sampled_y=g.x,g.y
				for _,side in ipairs({-1,1}) do
					for _,step in ipairs({90,165,255}) do
						add(hx-side*step*dy/d,hy+side*step*dx/d,260)
					end
				end
				for _,dr in ipairs({-240,-110,120,320}) do
					add(hx+dr*dx/d,hy+dr*dy/d,100)
				end
			end
			for i,a in ipairs(g) do
				local b=g[i+1] or g[1]+2*math.pi
				local half=math.min(math.pi/2,(b-a)/2)
				if g.pair and half>0.15 then
					local mid=(a+b)/2
					local r=math.max(d,(g.w+hull+31)/math.sin(half))
					local x,y=g.x+r*math.cos(mid),g.y+r*math.sin(mid)
					if (x-hx)^2+(y-hy)^2<=650^2 then add(x,y,940) end
				elseif not g.pair and half>0.08 then
					local clear=g.w+hull+18
					local r=math.max(d,(clear+36)/math.sin(half))
					if pri.pugna_warning or pri.icicle_warning then r=math.max(r,pri.r+hull+54) end
					local mid=(a+b)/2
					local bearing=math.atan(dy,dx)
					local delta=math.atan(math.sin(bearing-mid),math.cos(bearing-mid))
					local slack=math.max(0,(b-a)/2-math.asin((clear+34)/r))
					local near=mid+math.max(-slack,math.min(slack,delta))
					for _,angle in ipairs({mid,near}) do
						local x,y=g.x+r*math.cos(angle),g.y+r*math.sin(angle)
						if (x-hx)^2+(y-hy)^2<=700^2 then
							add(x,y,880)
							add(x+240*math.cos(angle),y+240*math.sin(angle),320)
						end
					end
				end
			end
		end
	end
end

local function radial_margin(x,y,t,hull)
	local gap=45
	for _,h in ipairs(HAZ.active_list()) do
		if h.radial_ray then
			local dx,dy=x-h.x,y-h.y
			local front=math.max(0,t-h.t0-0.16)*h.spd
			local along=dx*h.ux+dy*h.uy
			if along>=front-310 and along<=h.dist+310 then
				local back=math.max(0,front-along)
				local side=dx*h.uy-dy*h.ux
				gap=math.min(gap,math.sqrt(side*side+back*back)-h.w-hull-18)
			end
		end
	end
	return gap
end

local WHEEL_HORIZON = 3.30
local meteor=HAZ.is_meteor

-- Leave a projectile lane on a diagonal leading to the open door.
-- The normal planner still rejects walls, bodies and other incoming hits.
-- The warning and the spawned projectile can replace one another during the same sidestep.
function D.lane_volley(h)
	return h and ((h.chain_frost and h.sh=="capsule") or h.bubble_lane or h.ranged_shot or h.volley or h.ability_name=="jester_arrow_barrage"
        or h.label=="clinkz_searing_arrow_l" or h.ability_name=="ranged_clown_attack"
		or h.ability_name=="dark_carnival_bubble_cannon" or h.label=="bubble_cannon"
		or h.label=="ranged_tower_good_linear")
end

function D.volley_edges(add,x,y,hull,h,ctx)
	if not (h and h.bubble_lane and h.fx and h.fy and h.x and h.y) then return end
	local dx,dy=x-h.x,y-h.y
	local c,s=math.cos(h.ang or 0.262),math.sin(h.ang or 0.262)
	local margin=(h.sweep_pad or 110)+hull+32
	-- Project onto the real borders of the fan. A radial offset measured
	-- from the hero can fall back inside the stream at short range.
	for _,side in ipairs({1,-1}) do
		local fx,fy=h.fx*c-h.fy*s*side,h.fy*c+h.fx*s*side
		local d=math.max(0,math.min(h.r or 700,dx*fx+dy*fy))
		local bx,by=h.x+fx*d-fy*margin*side,h.y+fy*d+fx*margin*side
		add(bx,by,390)
		for _,k in ipairs({-118,128}) do
			local px,py=bx+fx*k,by+fy*k
			local toward=ctx and ctx.exit_x and ctx.exit_y and (px-x)*(ctx.exit_x-x)+(py-y)*(ctx.exit_y-y)>0
			if (px-x)^2+(py-y)^2<535^2 then add(px,py,toward and 400 or 260) end
		end
	end
end

function D.watch_volley(h,gt,x,y,tx,ty,turn,lag)
	local dx,dy=tx-x,ty-y
	local d=math.sqrt(dx*dx+dy*dy)
	if not D.lane_volley(h) or d<48 then D.volley_path=nil; return end
	local a=D.volley_path
	if a and gt>=a.at and gt-a.at<0.7 and (a.x-x)^2+(a.y-y)^2<34^2
		and dx*a.ux+dy*a.uy>d*0.68 then return end
	local wait=math.min(0.42,turn+0.125+math.min(lag,0.12))
    if h.ranged_shot then wait=math.max(0.15,math.min(0.28,turn+math.min(lag,0.09)+0.075)) end
    D.volley_path={x=x,y=y,ux=dx/d,uy=dy/d,at=gt,wait=wait}
end

function D.volley_blocked(h,def,x,y,commit)
	local a=D.volley_path
	if not a or not D.lane_volley(h) or def.tethered or def.ms<175 or not commit then return false end
	local age=def.gt-a.at
	local dx,dy=commit.x-x,commit.y-y
	local d=math.sqrt(dx*dx+dy*dy)
	if age<a.wait or age>0.7 or d<44 or dx*a.ux+dy*a.uy<d*0.68 then return false end
	-- Some collisions move the hero slightly sideways and keep IsRunning true.
	return (x-a.x)*a.ux+(y-a.y)*a.uy<math.min(24,def.ms*0.06) and (x-a.x)^2+(y-a.y)^2<=72^2
end

function D.exit_angles(add,hx,hy,hull,p,ctx)
	if not (p and ctx and (ctx.exit_lane or ctx.exit_flow) and ctx.exit_x and ctx.exit_y) then return end
	local beam=(p.whoopie or D.lane_volley(p) or p.flame) and p.ux and p.uy and p.x and p.y
	local disk=ctx.exit_flow and (p.pie_size or p.landing=="pie" or p.label=="calldown_marker"
        or p.roshan_body or ctx.exit_stalled or D.lane_volley(p))
	if not (beam or disk) then return end
	local ex,ey=ctx.exit_x-hx,ctx.exit_y-hy
	local dist=math.sqrt(ex*ex+ey*ey)
	if dist<110 then return end
	if beam then
		local nx,ny=-p.uy,p.ux
		local off=(hx-p.x)*nx+(hy-p.y)*ny
		local along=(hx-p.x)*p.ux+(hy-p.y)*p.uy
		local sign=ex*p.ux+ey*p.uy>=0 and 1 or -1
		for _,side in ipairs({1,-1}) do
			for _,advance in ipairs({85,171,275}) do
				local f=math.min(dist,advance)*sign
				local half=p.flame and HAZ.fire_width(p,along+f) or p.w or p.r or 140
				local cut=(half+hull+48)*side-off
				local dx,dy=nx*cut+p.ux*f,ny*cut+p.uy*f
				if dx*dx+dy*dy<(p.flame and 580^2 or 465^2) and (ex-dx)^2+(ey-dy)^2<dist*dist then
					add(hx+dx,hy+dy,370)
				end
			end
		end
	elseif disk then
		local step=math.min(dist*0.68,math.max(190,math.min(425,(p.r or 215)+hull+44)))
		for _,side in ipairs({-1,1}) do
			add(hx+(0.8*ex-0.6*ey*side)*step/dist,hy+(0.8*ey+0.6*ex*side)*step/dist,270)
		end
	end
	for _,d in ipairs({130,240,345}) do
		if d<=dist then add(hx+ex*d/dist,hy+ey*d/dist,200) end
	end
end

-- A rolling ball can steer. Step across its track and open distance from
-- the moving centre instead of running parallel or reversing after a tick.
function D.ball_angles(add,hx,hy,hull,h)
	if not (h and h.rolling and h.x and h.y) then return end
	local vx,vy=h.vx or 0,h.vy or 0
	local speed=math.sqrt(vx*vx+vy*vy)
	if speed<50 then return end
	local nx,ny=-vy/speed,vx/speed
	local offset=(hx-h.x)*nx+(hy-h.y)*ny
	local pad=math.min(320,(h.r or 220)+25*math.min(1.25,h.lead or 1.25))+hull+56
	for _,side in ipairs({1,-1}) do
		local cut=side*pad-offset
		if math.abs(cut)<495 then
			for _,drift in ipairs({0,0.44,0.82}) do
				local step=math.abs(cut)*drift
				add(hx+nx*cut+ny*step,hy+ny*cut-nx*step,520)
			end
		end
	end
end

-- A second row of saws may cross the centre of an otherwise safe gap.
-- Intersect its finite tracks with the first gap, accounting for angle and
-- individual radii. These are candidates only: normal walk/arrival checks apply.
function D.crossing_gaps(add,lanes,hx,hy,t,ux,uy,mid,hull)
	if #lanes<4 or math.abs(mid)>480 then return end
	local x,y=hx-uy*mid,hy+ux*mid
	local cuts={}
	for _,h in ipairs(lanes) do
		local den=ux*h.uy-uy*h.ux
		if math.abs(den)>0.42 and h.spd>0 and not h.predicted then
			local dx,dy=h.x-x,h.y-y
			local step=(dx*h.uy-dy*h.ux)/den
			local along=(dx*uy-dy*ux)/den
			local eta=h.t0-t+along/h.spd
			if math.abs(step)<960 and along>=0 and along<=(h.dist or 0) and eta>=-0.1 and eta<WHEEL_HORIZON then
				local extent=((h.w or h.r or 70)+hull)/math.abs(den)
				cuts[#cuts+1]={lo=step-extent,hi=step+extent,h=h}
			end
		end
	end
	if #cuts<2 then return end
	table.sort(cuts,function(a,b) return a.lo<b.lo end)
	local prev=cuts[1]
	for i=2,#cuts do
		local c=cuts[i]
		if c.lo-prev.hi>=8 and math.abs(prev.h.ux*c.h.ux+prev.h.uy*c.h.uy)>0.995 then
			local step=(prev.hi+c.lo)*0.5
			if step*step+mid*mid<=480*480 then add(x+step*ux,y+step*uy,650) end
		end
		if c.hi>prev.hi then prev=c end
	end
end

local function build_candidates(hx, hy, hull, q, ctx, spot_sz, t, tether_anchor, lanes, ms)
	local cands = {}
	local n = 0
	local function add(x, y, tag_bonus, is_commit)
		n = n + 1
		cands[n] = {x = x, y = y, bonus = tag_bonus or 0, is_commit = is_commit == true}
	end

	if D.commit then
		local cdx, cdy = D.commit.x - hx, D.commit.y - hy
		if cdx * cdx + cdy * cdy >= 14 * 14 then
			add(D.commit.x, D.commit.y, 460, true)
		end
	end
	-- When tethered to Tidehunter's Anchor (chain_length=350), include inner-chain candidates so hero sidesteps INSIDE the leash!
	if tether_anchor then
		add(tether_anchor.x, tether_anchor.y, 180)
		for i = 1, 8 do
			local k = (i - 1) * 3 + 1
			add(tether_anchor.x + RAY_COS[k] * 135, tether_anchor.y + RAY_SIN[k] * 135, 160)
			add(tether_anchor.x + RAY_COS[k] * 260, tether_anchor.y + RAY_SIN[k] * 260, 120)
		end
	end

	local pri = q.primary
	if not (spot_sz or tether_anchor) then
		D.exit_angles(add,hx,hy,hull,pri,ctx)
		D.volley_edges(add,hx,hy,hull,pri,ctx)
	end
	D.ball_angles(add,hx,hy,hull,pri)
	if pri and (pri.bounce or pri.burn) then
		HAZ.escape.fire_tangents(HAZ.active_list(),hx,hy,hull,t,add)
	end
	if pri and pri.time_field then HAZ.escape.time_edges(pri,hx,hy,hull,add) end
	if pri and (pri.swipe_reach or pri.trample or (pri.pulverize and pri.precaution) or ((pri.spire or pri.frost_aura) and pri.vx and pri.vy)) then HAZ.escape.candidates(pri,hx,hy,hull,add) end
	if pri and (pri.burn or pri.whip or pri.gaoler or (q.escape and q.escape.gaoler) or (pri.bounce and pri.landing)) then
		HAZ.escape.field_edges(HAZ.active_list(),hx,hy,hull,t,RAY_COS,RAY_SIN,add,ms)
	end
	if pri and (pri.acid or pri.burn or pri.gaoler or (pri.bounce and pri.landing)) then
		local edge=pri.r+hull+(pri.gaoler and 115 or 68)
		local bearing=math.atan(hy-pri.y,hx-pri.x)
		for i=-2,2 do
			local a=bearing+i*math.pi/6
			add(pri.x+edge*math.cos(a),pri.y+edge*math.sin(a),570-65*math.abs(i))
		end
	end
	if pri and pri.flop then
		local track=pri.track
		local ux,uy=pri.ux or (track and track.ux),pri.uy or (track and track.uy)
		if ux and uy then
			local side=(hy-pri.y)*ux-(hx-pri.x)*uy
			for _,sign in ipairs({1,-1}) do
				local delta=sign*(360+hull+60)-side
				add(hx-uy*delta,hy+ux*delta,950)
			end
		end
	end
	if meteor(pri) then
		-- Evaluate full exits, including the near edge for an off-centre hero.
		local edge=(pri.r or 275)+hull+HAZ.METEOR_PAD+36
		for i=1,RAY_N do
			add(pri.x+RAY_COS[i]*edge,pri.y+RAY_SIN[i]*edge,540)
		end
	end
	if pri and pri.infest then HAZ.infest.exits(add,hx,hy,hull,RAY_COS,RAY_SIN) end
	if pri and (pri.radial_ray or pri.pugna_warning or pri.icicle_warning) then radial_gaps(add,hx,hy,hull,t,pri) end
	local d_out = math.max(64, (q.max_dout or 120) + 40)
	-- Short exits also fit between the edge of a blast and a nearby wall.
	if q.spread then
		local r = math.max(70,q.spread + 24)
		for i=1,RAY_N do add(hx+RAY_COS[i]*r,hy+RAY_SIN[i]*r,100) end
	end
	local sz = q.safe_zone or spot_sz

	-- 1) Spotlight active (either outside OR dodging a hook/whip INSIDE the moving spotlight!)
	-- Hug the DEAD CENTER (with clamped velocity lead) so the hero never drifts to the rim or lags behind sharp turns!
	if sz and sz.x and sz.y then
		local lx, ly, sr = spotlight_lead(sz)
		add(lx, ly, 960)
		add(sz.x, sz.y, 820)
		for i = 1, 8 do
			local k = (i - 1) * 3 + 1
			add(lx + RAY_COS[k] * sr * 0.28, ly + RAY_SIN[k] * sr * 0.28, 420)
			add(lx + RAY_COS[k] * sr * 0.62, ly + RAY_SIN[k] * sr * 0.62, 140)
		end
		-- An obstacle can hide every point in the light. Short steps toward
		-- either side still pass through the usual terrain and hazard checks.
		if q.outside_safe then
			local angle=math.atan(ly-hy,lx-hx)
			for _,turn in ipairs({0.65,-0.65,1.10,-1.10,1.48,-1.48}) do
				for _,step in ipairs({115,210}) do
					add(hx+step*math.cos(angle+turn),hy+step*math.sin(angle+turn),-250)
				end
			end
		end
		if pri and pri.sh == "capsule" and pri.ux then
			local px, py = -pri.uy, pri.ux
			if pri.hook then
				-- Intersect the two edges of the danger strip with the moving light.
				-- Radially clamping a sidestep can push it back onto the hook.
				local middle=(lx-pri.x)*px+(ly-pri.y)*py
				local along=(hx-lx)*pri.ux+(hy-ly)*pri.uy
				for _,side in ipairs({1,-1}) do
					for _,pad in ipairs({28,48}) do
						local offset=side*((pri.w or 175)+hull+pad)-middle
						if math.abs(offset)<=sr then
							local span=math.sqrt(sr*sr-offset*offset)
							local step=math.max(-span,math.min(span,along))
							add(lx+offset*px+step*pri.ux,ly+offset*py+step*pri.uy,1350)
						end
					end
				end
			end
			for _, r in ipairs({d_out, d_out + 85}) do
				for _, s in ipairs({1, -1}) do
					local cx, cy = hx + px * r * s, hy + py * r * s
					local sdx, sdy = cx - lx, cy - ly
					local sd = math.sqrt(sdx * sdx + sdy * sdy)
					if sd > sr then
						cx = lx + (sdx / sd) * sr
						cy = ly + (sdy / sd) * sr
					end
					add(cx, cy, 420)
				end
			end
		end
		return cands
	end

	-- 2) Linear projectile / beam (capsule): compute SIGNED perpendicular offset so near-side & far-side BOTH clear fully!
	if pri and pri.sh == "capsule" and pri.ux and pri.x then
		local ux, uy = pri.ux, pri.uy
		local px, py = -uy, ux
		local along = (hx-pri.x)*ux+(hy-pri.y)*uy
		local half_w = (pri.flame and HAZ.fire_width(pri,along) or HAZ.line_radius(pri,along))
			+ hull + (pri.wheel and HAZ.WHEEL_PAD or 20)
		local perp_s = (hx - pri.x) * px + (hy - pri.y) * py
		local near_s = (perp_s >= 0) and 1 or -1
		local abs_p = math.abs(perp_s)
		local d_near = math.max(56, (half_w - abs_p) + 38)
		local d_far  = math.max(64, (half_w + abs_p) + 38)
		if pri.flame or pri.charge or pri.hook or pri.ice_aim then
			-- Cross the near edge before trying to run along a moving stream.
			if pri.flame then
				-- At the far end, going past the edge can be quicker than crossing the fan.
				-- Move normal to the slanted edge or radially out of the round tip.
				-- The nearer exit can be much shorter than a perpendicular step.
				local cut=math.min(math.max(0,along),(d_near+40)*0.35355)
				local side_gap=math.max(65,HAZ.fire_width(pri,along-cut)+hull+94-abs_p)
				add(hx+px*near_s*side_gap-ux*cut,hy+py*near_s*side_gap-uy*cut,880)
				local r=math.sqrt(along*along+perp_s*perp_s)
				local tip=pri.dist+pri.w+hull+88
				if r>80 and tip>r and tip-r<d_near+175 then
					add(pri.x+(hx-pri.x)*tip/r,pri.y+(hy-pri.y)*tip/r,885)
				end
				local end_gap=pri.dist+pri.w+hull+64-along
				if end_gap>0 and end_gap<d_near+140 then
					add(hx+ux*end_gap,hy+uy*end_gap,815)
				end
				local back=math.min(math.max(0,along)+65,245)
				local side=math.max(72,HAZ.fire_width(pri,along-back)+hull+78-abs_p)
				add(hx+px*near_s*side-ux*back,hy+py*near_s*side-uy*back,790)
				add(hx-px*near_s*(side+2*abs_p)-ux*back,hy-py*near_s*(side+2*abs_p)-uy*back,630)
			end
			local side=d_near+45
			add(hx+px*near_s*side,hy+py*near_s*side,780)
			add(hx-px*near_s*(d_far+45),hy-py*near_s*(d_far+45),590)
		end

		-- Near-side perpendicular & diagonals (fastest escape!)
		for _, extra in ipairs({0, 95, 195}) do
			local rn = d_near + extra
			add(hx + px * near_s * rn, hy + py * near_s * rn, 320 - extra * 0.4)
			add(hx + (px * near_s * 0.92 + ux * 0.38) * rn, hy + (py * near_s * 0.92 + uy * 0.38) * rn, 200 - extra * 0.3)
			add(hx + (px * near_s * 0.92 - ux * 0.38) * rn, hy + (py * near_s * 0.92 - uy * 0.38) * rn, 200 - extra * 0.3)
		end
		-- Far-side full clearance (in case near side is a wall or another projectile!)
		for _, extra in ipairs({0, 100}) do
			local rf = d_far + extra
			add(hx - px * near_s * rf, hy - py * near_s * rf, 180)
			add(hx + (-px * near_s * 0.92 - ux * 0.38) * rf, hy + (-py * near_s * 0.92 - uy * 0.38) * rf, 110)
		end
		if pri.wheel then
			-- A narrow gap can fall between every fixed ray. Intersect the other
			-- lanes with the primary normal and try the center of each free gap.
			local left,right = -math.huge,math.huge
			for _,h in ipairs(HAZ.active_list()) do
				if h ~= pri and h.wheel and h.sh == "capsule" and h.x then
					local dot = ux*h.ux+uy*h.uy
					if math.abs(dot) > 0.45 then
						local offset = ((h.y-hy)*h.ux-(h.x-hx)*h.uy)/dot
						local along = (hx+px*offset-h.x)*h.ux+(hy+py*offset-h.y)*h.uy
						local eta = along/h.spd-(t-h.t0)
						if eta >= 0 and eta <= 1.6 then
							local span = (h.w+hull+HAZ.WHEEL_PAD)/math.abs(dot)
							if offset < -perp_s then left = math.max(left,offset+span)
							else right = math.min(right,offset-span) end
						end
					end
				end
			end
			for _,mid in ipairs({(left-perp_s-half_w)/2,(right-perp_s+half_w)/2}) do
				if math.abs(mid) <= 400 and math.abs(mid+perp_s) > half_w-HAZ.WHEEL_PAD then
					add(hx+px*mid,hy+py*mid,360)
				end
			end
			-- A second gap can remain open after the nearest one closes.
			local offsets = {}
			for _,h in ipairs(lanes) do
				local dot = ux*h.ux+uy*h.uy
				if math.abs(dot)>0.99 then
					local off = ((h.y-hy)*h.ux-(h.x-hx)*h.uy)/dot
					local eta = ((hx-h.x)*h.ux+(hy-h.y)*h.uy)/h.spd+h.t0-t
					if eta > -0.10 and eta < WHEEL_HORIZON then offsets[#offsets+1] = off end
				end
			end
			table.sort(offsets)
			for i=2,#offsets do
				local mid = (offsets[i]+offsets[i-1])/2
				if math.abs(mid)<=540 and offsets[i]-offsets[i-1]>=2*(half_w-HAZ.WHEEL_PAD) then
					add(hx+px*mid,hy+py*mid,480)
					D.crossing_gaps(add,lanes,hx,hy,t,ux,uy,mid,hull)
				end
			end
			-- When many lanes converge directly on the hero, keep the exact
			-- exits above AND sample both tight pockets (155u) and wide arena-pocket escapes (315..430u).
			local dense = (q.wheel_count or 0) >= 16
			for i=1,RAY_N do
				local x,y = RAY_COS[i],RAY_SIN[i]
				if dense then
					if i%2 == 1 then add(hx+x*165,hy+y*165,55) end
					add(hx+x*315,hy+y*315,35)
					if i%2 == 0 then add(hx+x*425,hy+y*425,15) end
				else
					add(hx+x*86,hy+y*86,55)
					add(hx+x*178,hy+y*178,85)
					if i%2 == 0 then add(hx+x*265,hy+y*265,70) end
					if i%2 == 1 then add(hx+x*355,hy+y*355,45) end
					if i%3 == 0 then add(hx+x*440,hy+y*440,20) end
				end
			end
			-- Also add direct steps toward the Wheel arena center (ax, ay) to pull away from random rim spawns!
			if pri.ax and pri.ay then
				local adx, ady = pri.ax - hx, pri.ay - hy
				local al = math.sqrt(adx * adx + ady * ady)
				if al > 160 then
					local aux, auy = adx / al, ady / al
					add(hx + aux * math.min(al, 220), hy + auy * math.min(al, 220), 95)
					add(hx + aux * math.min(al, 360), hy + auy * math.min(al, 360), 80)
					add(hx + aux * math.min(al, 480), hy + auy * math.min(al, 480), 55)
				end
			end
			return cands
		end
		-- Multi-projectile overlap ring (Jester Arrow Barrage)
		local r_ov = math.min(460, d_near + 120)
		for i = 1, 12 do
			local k = i * 2 - 1
			add(hx + RAY_COS[k] * r_ov, hy + RAY_SIN[k] * r_ov, 40)
		end
		return cands
	end

	-- 3) Circle / Zone / Wheel: ALWAYS sample the exact circle perimeter at R_exit = r + hull + 38 (at least +48u past hero so we NEVER emit d=1..5 rim micro-steps!)
	-- A rolling ball continues past the hero. Cut across the lane, not along it.
	if pri and (pri.spire or pri.frost_aura) then
		-- Aim beyond the moving pulse, including an escape when almost on top of a spire.
		local dx,dy=hx-pri.x,hy-pri.y
		local d=math.sqrt(dx*dx+dy*dy)
		local bearing=math.atan(dy,dx)
		local lead=math.min(pri.lead,math.max(0.12,(pri.r+hull+56-d)/math.max(100,ms)))
		for i=-3,3 do
			local a=bearing+i*math.pi/6
			local r=pri.r+hull+56
			add(pri.x+pri.vx*lead+r*math.cos(a),pri.y+pri.vy*lead+r*math.sin(a),420-45*math.abs(i))
		end
	end
	if pri and (pri.bounce or pri.spire or pri.frost_aura) and pri.sh == "moving_unit" then
		local speed = math.sqrt(pri.vx^2+pri.vy^2)
		if speed > 50 then
			local nx,ny = -pri.vy/speed,pri.vx/speed
			local offset = (hx-pri.x)*nx+(hy-pri.y)*ny
			for _,side in ipairs({1,-1}) do
				local travel = side*(pri.r+hull+42)-offset
				add(hx+nx*travel,hy+ny*travel,430)
			end
		end
	end
	local overlap_circles = 0
	if pri and (pri.sh == "circle" or pri.sh == "zone" or pri.sh == "wheel_proj") and pri.x and pri.y then
		local r_exit = (pri.sh == "wheel_proj") and 250 or ((pri.r or 240) + hull + 38)
		local dx, dy = hx - pri.x, hy - pri.y
		local dl = math.sqrt(dx * dx + dy * dy)
		if pri.icicle_warning and dl>8 then
			local a=math.atan(dy,dx)
			for i=-2,2 do
				local off=i*math.pi/8
				add(pri.x+(r_exit+60)*math.cos(a+off),pri.y+(r_exit+60)*math.sin(a+off),620-95*math.abs(i))
			end
		end
		if pri.pugna_warning and dl>8 then
			-- At 36 degrees the padded disks overlap at the warning edge.
			local rr=math.max(r_exit,(205+hull+18+36)/math.sin(math.pi/10))
			for _,off in ipairs({0,0.28,-0.28,0.55,-0.55}) do
				local a=math.atan(dy,dx)+off
				add(pri.x+rr*math.cos(a),pri.y+rr*math.sin(a),980-math.abs(off)*320)
			end
		end
		if pri.break_tether then
			-- Giant tether-break zone (e.g. Pugna Life Drain 1460u): fan outward away from the drain caster
			-- across multiple angles/distances so hero smoothly routes around orbs/creeps to snap the beam!
			local base_a = (dl > 8) and math.atan(dy, dx) or 0
			for _, ang_off in ipairs({0, 0.42, -0.42, 0.85, -0.85, 1.30, -1.30}) do
				local a = base_a + ang_off
				local ca, sa = math.cos(a), math.sin(a)
				local pen = math.abs(ang_off) * 140
				add(hx + ca * 240, hy + sa * 240, 260 - pen)
				add(hx + ca * 400, hy + sa * 400, 360 - pen)
				add(hx + ca * 560, hy + sa * 560, 420 - pen)
			end
		end
		if pri.ravage and pri.sh=="circle" then
			-- Leave room for one sidestep when the actual spokes become visible.
			r_exit=math.max(r_exit,pri.r+hull+140)
		end
		if pri.sh ~= "wheel_proj" and dl > r_exit - 48 then
			r_exit = dl + 48
		end
		if dl > 8 then
			local ux, uy = dx / dl, dy / dl
			-- Direct shortest radial exit straight away from circle center!
			add(pri.x + ux * r_exit, pri.y + uy * r_exit, 380)
			add(pri.x + ux * (r_exit + 95), pri.y + uy * (r_exit + 95), 260)
		end
		-- 16 points evenly spaced on the exact safe outer perimeter of the circle
		for i = 1, 16 do
			local a = ((i - 1) / 16) * math.pi * 2
			add(pri.x + math.cos(a) * r_exit, pri.y + math.sin(a) * r_exit, 140)
		end
		-- Proactive Wheel pocket repositioning: sample wide rings around hero + arena-center pulls
		if pri.sh == "wheel_proj" then
			for i = 1, RAY_N do
				local rx, ry = RAY_COS[i], RAY_SIN[i]
				add(hx + rx * 175, hy + ry * 175, 70)
				if (i % 2) == 0 then add(hx + rx * 285, hy + ry * 285, 65) end
				if (i % 2) == 1 then add(hx + rx * 395, hy + ry * 395, 45) end
			end
			if pri.ax and pri.ay then
				local adx, ady = pri.ax - hx, pri.ay - hy
				local al = math.sqrt(adx * adx + ady * ady)
				if al > 140 then
					local aux, auy = adx / al, ady / al
					add(hx + aux * math.min(al, 240), hy + auy * math.min(al, 240), 110)
					add(hx + aux * math.min(al, 390), hy + auy * math.min(al, 390), 90)
				end
			end
		end
		-- Overlapping multi-circle saddle exits (e.g. 2+ Cogliacci Whips or Bounce landings side-by-side!):
		-- compute the exact perpendicular "figure-8 waist" escapes AND combined anti-centroid push!
		if pri.sh == "circle" then
			local rep_x, rep_y = (dl > 1 and dx / dl or 0), (dl > 1 and dy / dl or 0)
			local hlist = HAZ.active_list()
			for i = 1, #hlist do
				local h2 = hlist[i]
				if h2 ~= pri and h2.sh == "circle" and h2.x and h2.y and h2.t >= TIER_HEAVY then
					local cdx, cdy = h2.x - pri.x, h2.y - pri.y
					local cd = math.sqrt(cdx * cdx + cdy * cdy)
					local r2_exit = (h2.r or 240) + hull + 44
					if cd > 20 and cd < (r_exit + r2_exit + 180) then
						overlap_circles = overlap_circles + 1
						local nx, ny = -cdy / cd, cdx / cd
						local mx, my = (pri.x + h2.x) * 0.5, (pri.y + h2.y) * 0.5
						if pri.nether_pre and h2.nether_pre then
							-- Tangent exits on both sides of the actual intersection.
							-- The generic midpoint offset overshoots narrow gaps.
							for _,pad in ipairs({6,32}) do
								local r1,r2=pri.r+hull+pad,h2.r+hull+pad
								local along=(r1*r1-r2*r2+cd*cd)/(2*cd)
								local height=math.sqrt(math.max(0,r1*r1-along*along))
								local x,y=pri.x+cdx*along/cd,pri.y+cdy*along/cd
								if height>0 then
									add(x+nx*height,y+ny*height,180+pad*6)
									add(x-nx*height,y-ny*height,180+pad*6)
								end
							end
						end
						local h_off = math.max(r_exit, r2_exit) + 32
						add(mx + nx * h_off, my + ny * h_off, 340)
						add(mx - nx * h_off, my - ny * h_off, 340)
						add(mx + nx * (h_off + 115), my + ny * (h_off + 115), 240)
						add(mx - nx * (h_off + 115), my - ny * (h_off + 115), 240)
						-- Also push directly away from h2 if hero is near h2
						local hdx, hdy = hx - h2.x, hy - h2.y
						local hd = math.sqrt(hdx * hdx + hdy * hdy)
						if hd > 1 and hd < r2_exit + 160 then
							rep_x = rep_x + hdx / hd
							rep_y = rep_y + hdy / hd
						end
					end
				end
			end
			if overlap_circles > 0 then
				local rl = math.sqrt(rep_x * rep_x + rep_y * rep_y)
				if rl > 0.15 then
					local rux, ruy = rep_x / rl, rep_y / rl
					add(hx + rux * 260, hy + ruy * 260, 290)
					add(hx + rux * 410, hy + ruy * 410, 250)
					add(hx + rux * 540, hy + ruy * 540, 190)
				end
			end
		end
	end

	-- 4) Frontal cone: angular sidestep left/right around the boss (flanking behind!)
	if pri and pri.sh == "cone" and pri.x then
		local dx, dy = hx - pri.x, hy - pri.y
		local dl = math.max(120, math.sqrt(dx * dx + dy * dy))
		local base_a = math.atan(dy, dx)
		local ha = (pri.ang or 0.65) + 0.36
		if HAZ.escape.cleave(pri) then
			-- A 140-degree cleave is often faster to leave through the arc.
			local facing=math.atan(pri.fy or 0,pri.fx or 1)
			local radius=(pri.r or 500)+hull+32
			add(pri.x+radius*math.cos(base_a),pri.y+radius*math.sin(base_a),450)
			for _,side in ipairs({-1,1}) do
				local a=facing+side*(pri.ang or 1.22)
				local x,y=math.cos(a),math.sin(a)
				local proj=math.max(0,dx*x+dy*y)
				add(pri.x+x*proj-side*y*(hull+38),pri.y+y*proj+side*x*(hull+38),420)
			end
		end
		for _, side in ipairs({1, -1}) do
			for _, mult in ipairs({1.0, 1.35}) do
				local a = base_a + side * ha * mult
				add(pri.x + math.cos(a) * dl, pri.y + math.sin(a) * dl, 280)
				add(pri.x + math.cos(a) * math.max(160, dl - 70), pri.y + math.sin(a) * math.max(160, dl - 70), 220)
			end
		end
	end

	-- 5) Expanding donut (Ravage / Gaoler Shock / Roshan wave / Pugna Decrepify): step inward behind wave vs outward!
	if pri and pri.sh == "donut" and pri.x then
		local dx, dy = hx - pri.x, hy - pri.y
		local dl = math.max(1, math.sqrt(dx * dx + dy * dy))
		local ux, uy = dx / dl, dy / dl
		add(hx - ux * (d_out + 75), hy - uy * (d_out + 75), 260)
		add(hx + ux * (d_out + 95), hy + uy * (d_out + 95), 140)
	end

	-- 6) General un-clamped multi-ring 24-ray scan (moving units, multi-circle overlaps)
	local r1 = math.max(64, math.min(540, d_out))
	local r2 = math.min(680, r1 + 130)
	local r3 = overlap_circles > 0 and math.min(720, math.max(r2 + 160, 440)) or nil
	for i = 1, RAY_N do
		local cx, sy = RAY_COS[i], RAY_SIN[i]
		add(hx + cx * r1, hy + sy * r1, 60)
		if (i % 2) == 1 then
			add(hx + cx * r2, hy + sy * r2, 0)
		end
		if r3 and (i % 2) == 0 then
			add(hx + cx * r3, hy + sy * r3, -10)
		end
	end
	return cands
end

-- Plan through the current volley. Keep at least 1.10s hard lookahead so
-- an urgent first saw never blinds us to a crossing follow-up wave, while
-- Confirmed collisions use a short reaction window. Longer forecasts
-- influence route preference without declaring the entire arena blocked.
local function volley_window(q)
	if q.primary and q.primary.wheel then
        -- A distant volley can arrive after the ordinary query horizon.
        -- Cover the extra flight even if the hero runs down the lane.
        return math.min(WHEEL_HORIZON,math.max(HAZ.WHEEL_LOOK,(q.min_tti or 0)+0.96))
    end
end

-- Scan all active flying & spawning Wheel of Wonder saws once per solve.
-- Among equally safe wheel routes, avoid ending up in melee range of several adds.
function D.melee_pressure(x,y,enemies,hp)
	local cost=0
	for _,e in ipairs(enemies or {}) do
		if not e.is_anchor and not e.ranged then
			local r=math.min(375,(e.reach or 175)+80)
			local d2=math.min((x-e.x)^2+(y-e.y)^2,(x-(e.px or e.x))^2+(y-(e.py or e.y))^2)
			if d2<r*r then cost=cost+80+200*(1-d2/(r*r)) end
		end
	end
	return -math.min(950,cost*((hp or 1)<0.6 and 1.5 or 1))
end

local function collect_wheels(t,landing)
	local flying, spawning, ax, ay = {}, {}, nil, nil
	local list = HAZ.active_list()
	for i = 1, #list do
		local h = list[i]
		if h.wheel and h.x and h.y and (not h.t_exp or t<h.t_exp) then
			if not ax and h.ax and h.ay then ax, ay = h.ax, h.ay end
			if h.sh == "capsule" and h.vx and h.vy and (h.spd or 0) > 100 then
				flying[#flying + 1] = h
			-- A ringmaster_wheel_aoe is a ground warning. Its actual radius
			-- is evaluated by HAZ. It is not a new wheel waiting on the rim.
			elseif h.sh == "wheel_proj" or (landing and h.sh=="circle") then
				spawning[#spawning + 1] = h
				local guess = HAZ.wheel_forecast(h,t)
				if guess then flying[#flying+1] = guess end
			end
		end
	end
	return flying, spawning, ax, ay
end

-- Score the full walk for pending releases and the stop for all lanes.
local function wheel_future_risk(cx,cy,t_arrive,t_now,hull,flying,spawning,ax,ay,hx,hy,turn,lag)
	local risk,primary,peak = 0,nil,0
	for i = 1, #flying do
		local w = flying[i]
		local begin = math.max(t_arrive,w.t0)
		local dt0 = begin-w.t0
		local spd = w.spd
		local rem = math.min(WHEEL_HORIZON-(begin-t_now),w.dist/spd-dt0)
		if hx and w.predicted and HAZ.forecast_crossing(w,hx,hy,cx-hx,cy-hy,t_now,turn,t_arrive-t_now-turn,hull,lag) then
			risk = risk+3200
		end
		if rem > 0 then
			local wx = w.x + w.vx * dt0
			local wy = w.y + w.vy * dt0
			local rx, ry = cx - wx, cy - wy
			local u = (rx * w.vx + ry * w.vy) / (spd * spd)
			if u < 0 then u = 0 elseif u > rem then u = rem end
			local dx, dy = rx - w.vx * u, ry - w.vy * u
			local d2 = dx * dx + dy * dy
			local r_safe = (w.w or 70) + hull + HAZ.WHEEL_PAD + 64
			if d2 < r_safe * r_safe then
				local eta = begin-t_arrive+u
				local pen = (1-math.sqrt(d2)/r_safe)*(1150/math.max(0.28,eta))
				if w.predicted then pen = pen*0.85 end
				if pen > peak then primary,peak = w,pen end
				risk = risk+pen
			end
		end
	end
	for i = 1, #spawning do
		local sw = spawning[i]
		local dx, dy = cx - sw.x, cy - sw.y
		local d2 = dx * dx + dy * dy
		if d2 < 340 * 340 then
			risk = risk + (340 - math.sqrt(d2)) * 9.5
		end
	end
	if (#spawning > 0 or #flying > 0) and ax and ay then
		local dc = math.sqrt((cx - ax) ^ 2 + (cy - ay) ^ 2)
		if dc > 540 then
			risk = risk + (dc - 540) * 1.15
		end
	end
	return risk,primary
end

-- A later row can hit every permanent stopping point. Search a short
-- transit leg and a second verified turn, then revalidate on fresh data.
-- Keep at most four first legs, and only search when straight exits fail.
function D.wheel_turn(hero,p,def,filter,lanes,spawns,blocks,lag,ux,uy)
	local ms,t,hull=def.ms,def.gt,def.hull
	local one={lag=lag,other_ms=def.other_ms,transit=true}
	local two={lag=lag,other_ms=def.other_ms}
	local function clear(x,y,X,Y)
		local ok,line=check_walkable(x,y,X,Y,p.z)
		return ok and line and not segment_bodyblocked(x,y,X,Y,hull,blocks)
	end
	local function open(s)
		return not (s.outside_safe or s.imminent_mid or s.wheel_hits or s.other_hit or s.guarded)
			and s.end_danger==0 and s.exposure==0 and (s.wheel_gap or 40)>=5
	end
	local options={}
	local len=math.max(76,math.min(183,ms*0.36))
	for i=1,RAY_N,2 do
		local dx,dy=RAY_COS[i],RAY_SIN[i]
		local x,y=p.x+dx*len,p.y+dy*len
		local facing=ux and ux*dx+uy*dy or 0
		if clear(p.x,p.y,x,y) then
			local ft=face_time(hero,x,y,p.z)
			local s=HAZ.eval_segment(p.x,p.y,x,y,t,ms,filter,ft,one)
			if open(s) then
				local safe=true
				for _,w in ipairs(lanes) do
					if w.predicted and HAZ.forecast_crossing(w,p.x,p.y,x-p.x,y-p.y,t,ft,len/ms,hull,lag) then safe=false;break end
				end
				if safe then
					options[#options+1]={i=i,x=x,y=y,dt=ft+len/ms,score=(s.wheel_gap or 40)*4+facing*82-ft*215}
				end
			end
		end
	end
	table.sort(options,function(a,b) if a.score==b.score then return a.i<b.i end return a.score>b.score end)
	local best,score
	local len2=math.max(110,math.min(ms*0.56,290))
	for i=1,math.min(4,#options) do
		local o=options[i]
		for _,k in ipairs({0,3,-3,6,-6,9,-9}) do
			local j=(o.i+k-1)%RAY_N+1
			local x,y=o.x+RAY_COS[j]*len2,o.y+RAY_SIN[j]*len2
			if clear(o.x,o.y,x,y) then
				local ft=0.04+math.abs(k)*0.016
				local at=t+o.dt
				local s=HAZ.eval_segment(o.x,o.y,x,y,at,ms,filter,ft,two)
				if open(s) then
					local late=HAZ.eval_segment(o.x,o.y,x,y,at+lag,ms,filter,ft,two)
					if open(late) then
						local future=wheel_future_risk(x,y,at+ft+len2/ms,at,hull,lanes,spawns,nil,nil,o.x,o.y,ft,lag)
						local sc=o.score+math.min(s.wheel_gap or 40,late.wheel_gap or 40)*4-math.abs(k)*6-future*0.21
						if future<1800 and (not best or sc>score) then
							score=sc
							best={x=o.x,y=o.y,z=p.z,safe=true,t_reach=o.dt,waypoint=true,
								continuation={x=x,y=y,z=p.z,ft=ft,expires=at+lag+0.23}}
						end
					end
				end
			end
		end
	end
	return best
end

function D.follow_wheel(hero,p,def,filter,c)
	local t,hull,ms=def.gt,def.hull,def.ms
	local goal=c and c.continuation
	if not goal or t>goal.expires or not c.sent then return end
	local left=math.sqrt((p.x-c.x)^2+(p.y-c.y)^2)
	if left>c.remaining+18 or left>45 and t-c.started>0.26 and left>c.initial_dist-16 then return end
	local lanes,spawns=collect_wheels(t)
	if #lanes==0 then return end
	local _,blocks=collect_enemies(hero,p,false,t,true)
	local lag=WHEEL_ORDER.lag
	local function leg(x,y,x1,y1,start,ft,transit)
		local ok,line=check_walkable(x,y,x1,y1,p.z)
		if not ok or not line or segment_bodyblocked(x,y,x1,y1,hull,blocks) then return end
		local seg=HAZ.eval_segment(x,y,x1,y1,start,ms,filter,ft,{lag=lag,other_ms=def.other_ms,transit=transit})
		if seg.wheel_hits or seg.imminent_mid or seg.end_danger>0 or seg.exposure>0
			or seg.outside_safe or seg.other_hit or seg.guarded or (seg.wheel_gap or 40)<4 then return end
		local walk=math.sqrt((x1-x)^2+(y1-y)^2)/ms
		if transit then
			for _,w in ipairs(lanes) do
				if w.predicted and HAZ.forecast_crossing(w,x,y,x1-x,y1-y,start,ft,walk,hull,lag) then return end
			end
		elseif wheel_future_risk(x1,y1,start+ft+walk,start,hull,lanes,spawns,nil,nil,x,y,ft,lag)>=1800 then return end
		return walk+ft
	end
	if left<=math.max(30,ms*0.075) then
		local dt=leg(p.x,p.y,goal.x,goal.y,t,face_time(hero,goal.x,goal.y,p.z))
		if dt then return {x=goal.x,y=goal.y,z=p.z,t_reach=dt,safe=true,second=true} end
	else
		local dt=leg(p.x,p.y,c.x,c.y,t,face_time(hero,c.x,c.y,p.z),true)
		if dt and leg(c.x,c.y,goal.x,goal.y,t+dt,goal.ft)
			and leg(c.x,c.y,goal.x,goal.y,t+dt+lag,goal.ft) then
			return {x=c.x,y=c.y,z=p.z,t_reach=dt,safe=true,continuation=goal,waypoint=true}
		end
	end
end

-- Don't give a shallow near miss an artificial 550 ms deadline. Padded
-- sides still count, but an empty safe lane is worth holding.
function D.wheel_arrival(w,x,y,t,hull)
	if not (w and w.ux and w.uy and w.spd and w.spd>0) then return end
	local rx,ry=x-w.x,y-w.y
	local side=rx*w.uy-ry*w.ux
	local r=(w.w or 70)+hull+HAZ.WHEEL_PAD+15
	if side*side>r*r then return end
	local along=rx*w.ux+ry*w.uy
	local chord=math.sqrt(r*r-side*side)
	local tail=w.t0-t+(along+chord)/w.spd
	if tail<0 or along-chord>w.dist or (t-w.t0)*w.spd>w.dist then return end
	return math.max(0,w.t0-t+(along-chord)/w.spd)
end

-- Evaluate all candidates with TTI-prioritized bullet-hell spacetime safety, tree detour fallback, bodyblock & DPS preservation
-- When no full exit fits through a pack, take a short opening and
-- check again next tick. Never cross another attack to gain distance.
function D.primal_gap(hero,p,def,h,filter,blocks,ux,uy)
	local best,score
	local start=math.sqrt((p.x-h.x)^2+(p.y-h.y)^2)
	local function others(a,dt)
		if a==h or (a.src_ent and a.src_ent==h.src_ent and a.pulverize and a.precaution) then return false end
		return not filter or filter(a,dt)
	end
	for i=1,RAY_N do
		local dx,dy=RAY_COS[i],RAY_SIN[i]
		for _,stride in ipairs({148,84}) do
			local x,y=p.x+dx*stride,p.y+dy*stride
			local d=math.sqrt((x-h.x)^2+(y-h.y)^2)
			if d>start+12 and not segment_bodyblocked(p.x,p.y,x,y,math.max(1,def.hull-9),blocks) then
				local ok,line=check_walkable(p.x,p.y,x,y,p.z)
				if ok and line then
					local turn=face_time(hero,x,y,p.z)
					local travel=turn+stride/def.ms
					local lead=math.min(travel+WHEEL_ORDER.lag,h.lead or 0)
					local fx,fy=h.x+(h.vx or 0)*lead,h.y+(h.vy or 0)*lead
					local extra=math.sqrt((x-fx)^2+(y-fy)^2)-math.sqrt((p.x-fx)^2+(p.y-fy)^2)
					local val=math.min(d-start,extra)+extra*0.50-turn*240
						+(ux and 28*(dx*ux+dy*uy) or 0)+dead_end_penalty(x,y,p.z)*0.20
					if extra>8 and (not best or val>score) then
						local seg=HAZ.eval_segment(p.x,p.y,x,y,def.gt,def.ms,others,turn,WHEEL_ORDER)
						if seg.end_danger==0 and not (seg.outside_safe or seg.imminent_mid or seg.guarded or seg.other_hit) then
							local extent=math.min(d,math.sqrt((x-fx)^2+(y-fy)^2))
							score,best=val,{x=x,y=y,z=p.z,t_reach=travel,safe=extent>h.r+def.hull+32,primal_step=true}
							break
						end
					end
				end
			end
		end
	end
	return best
end

-- Two parallel wheels can leave a real opening narrower than our two
-- precautionary margins. Hold its centre instead of continually jumping
-- to the next opening. Check the walk and the rest of the wave as well.
function D.wheel_gap(hero,p,def,filter,lanes,blocks,lag,pri)
    if not (pri and pri.wheel and pri.ux and pri.uy) or #lanes<2 then return end
    local nx,ny=-pri.uy,pri.ux
    local t,ms,hull=def.gt,def.ms,def.hull
    local row={}
    for _,h in ipairs(lanes) do
        local dot=h.ux*pri.ux+h.uy*pri.uy
        if dot>0.999 and not h.predicted then
            local dx,dy=h.x-p.x,h.y-p.y
            local off=(dy*h.ux-dx*h.uy)/dot
            local along=(nx*off-dx)*h.ux+(ny*off-dy)*h.uy
            local eta=h.t0-t+along/h.spd
            if eta>=-0.18 and eta<=3.55 and along<=h.dist and math.abs(off)<1450 then
                row[#row+1]={off=off,eta=eta,r=((h.w or 70)+hull)/dot}
            end
        end
    end
    if #row<2 then return end
    table.sort(row,function(a,b) return a.off<b.off end)
    local opts={}
    for i=2,#row do
        local a,b=row[i-1],row[i]
        local lo,hi=a.off+a.r,b.off-b.r
        local margin=(hi-lo)*0.5
        local mid=(lo+hi)*0.5
        if margin>=4 and margin<=HAZ.WHEEL_PAD+24 and math.abs(a.eta-b.eta)<0.56
            and math.abs(mid)<=math.min(415,ms*1.35) and math.max(a.eta,b.eta)>-0.12 then
            opts[#opts+1]={off=mid,slack=margin,score=math.abs(mid)-math.min(30,margin)*1.6}
        end
    end
    table.sort(opts,function(a,b) return a.score<b.score end)
    local opt={lag=lag,other_ms=def.other_ms,look=WHEEL_HORIZON}
    local function clear(x,y,ft,walk)
        local s=HAZ.eval_segment(p.x,p.y,x,y,t,ms,filter,ft,opt)
        local safe=not (s.outside_safe or s.other_hit or s.guarded or s.wheel_now or s.wheel_direct)
            and (s.wheel_gap or 0)>=4-HAZ.WHEEL_PAD
        if safe then
            for _,w in ipairs(lanes) do
                if w.predicted and (HAZ.forecast_crossing(w,p.x,p.y,x-p.x,y-p.y,t,ft,walk,hull,lag)
                    or D.wheel_arrival(w,x,y,t,hull)) then safe=false;break end
            end
        end
        return safe
    end
    for i=1,math.min(4,#opts) do
        local choice=opts[i]
        local hold=math.abs(choice.off)<=math.min(16,choice.slack-4)
        local d=hold and 0 or choice.off
        local x,y=p.x+nx*d,p.y+ny*d
        local ok,line=check_walkable(p.x,p.y,x,y,p.z)
        if hold or (ok and line and not segment_bodyblocked(p.x,p.y,x,y,hull,blocks)) then
            local ft=hold and 0 or face_time(hero,x,y,p.z)
            local safe=clear(x,y,ft,math.abs(d)/ms)
            if safe then return {x=x,y=y,z=p.z,safe=true,wheel_gap=true,hold=hold,t_reach=ft+math.abs(d)/ms} end
        end
    end
    -- If the whole row overlaps, use a reachable end. Moving slightly
    -- downstream can buy the time to round the last moving wheel.
    local anchor
    for i,w in ipairs(row) do
        if w.eta>0 and math.abs(w.off)<w.r+HAZ.WHEEL_PAD
            and (not anchor or math.abs(w.off)<math.abs(row[anchor].off)) then anchor=i end
    end
    if not anchor then return end
    local function packed(a,b)
        return b.off-a.off<a.r+b.r+8 and math.abs(a.eta-b.eta)<0.38
    end
    local left,right=anchor,anchor
    while left>1 and packed(row[left-1],row[left]) do left=left-1 end
    while right<#row and packed(row[right],row[right+1]) do right=right+1 end
    if right-left<2 then return end
    local a,b=row[left],row[right]
    local extra=HAZ.WHEEL_PAD+20
    local lo,hi=a.off-a.r-extra,b.off+b.r+extra
    if -lo>hi then lo,hi=hi,lo end
    local ratio=math.min(0.6,ms/pri.spd)
    for _,d in ipairs({lo,hi}) do
        if math.abs(d)<=math.min(1150,ms*3.1) then
            for _,f in ipairs({0,ratio,ratio*0.55}) do
                local push=math.abs(d)*f/math.sqrt(1-f*f)
                local x,y=p.x+nx*d+pri.ux*push,p.y+ny*d+pri.uy*push
                local ok,line=check_walkable(p.x,p.y,x,y,p.z)
                if ok and line and not segment_bodyblocked(p.x,p.y,x,y,hull,blocks) then
                    local ft=face_time(hero,x,y,p.z)
                    local walk=math.sqrt(d*d+push*push)/ms
                    if clear(x,y,ft,walk) then
                        return {x=x,y=y,z=p.z,safe=true,hold=math.abs(d)<12,t_reach=ft+walk}
                    end
                end
            end
        end
    end
end

-- Only when no direct stop survives overlapping Decrepify waves at
-- a wall. The search uses observed rays instead of assuming ten shots.
-- Check an arc of at most nine positions over eight time intervals,
-- then commit only its first leg. Other attacks force the general solver.
function D.pugna_path(hero,p,def,pri,blocks,lag)
	if not pri.ox or not pri.oy or not pri.launch or def.ms<120 then return end
	local dx,dy=p.x-pri.ox,p.y-pri.oy
	local radius=math.sqrt(dx*dx+dy*dy)
	if radius<3*(pri.w+def.hull) then return end
	local z=p.z or 0
	local ok,line=check_walkable(p.x,p.y,p.x+80*dx/radius,p.y+80*dy/radius,z)
	if ok and line then return end
	local nearby=false
	for _,h in ipairs(HAZ.active_list()) do
		if h.radial_ray and h.ability_name==pri.ability_name and h.launch and h.ox and h.oy then
			if (h.ox-pri.ox)^2+(h.oy-pri.oy)^2>48^2 then return end
			local dt=math.abs(pri.launch-h.launch)
			if dt>0.20 and dt<1.90 then nearby=true end
		elseif h.sh~="tracking" and not (h.pugna_warning and h.x and h.y
			and (h.x-pri.ox)^2+(h.y-pri.oy)^2<24^2 and radius>(h.r or 680)+def.hull+64) then return end
	end
	if not nearby then return end
	local angle=math.atan(dy,dx)
	local step=math.min(76,def.ms*0.205)
	local points={[0]=p}
	for _,dir in ipairs({-1,1}) do
		for i=1,4 do
			local a=angle+i*dir*step/radius
			local from=points[(i-1)*dir]
			local x,y=pri.ox+radius*math.cos(a),pri.oy+radius*math.sin(a)
			local valid,clear=check_walkable(from.x,from.y,x,y,z)
			if not valid or not clear or segment_bodyblocked(from.x,from.y,x,y,def.hull,blocks) then break end
			points[i*dir]={x=x,y=y}
		end
	end
	if not (points[1] or points[-1]) then return end
	local prev={[0]={gap=1000,cost=0,dir=0}}
	local best
	local at=def.gt
	for i=1,8 do
		local slots={}
		local duration=i==1 and 0.42 or 0.30
		best=nil
		for from=-4,4 do
			local last=prev[from]
			if last then
				local a=points[from]
				for dir=-1,1 do
					local dest=from+dir
					local b=points[dest]
					-- No instantaneous 180-degree reversal between samples.
					if b and dir*last.dir>=0 then
						local ft=dir==0 and 0 or i==1 and face_time(hero,b.x,b.y,z) or last.dir==0 and 0.09 or 0
						local walk=dir==0 and 0 or step/def.ms
						if ft+walk<=duration then
							local g=HAZ.radial_step_gap(a.x,a.y,b.x-a.x,b.y-a.y,at,ft,walk,def.hull,lag,duration)
							local gap=math.min(g,last.gap)
							local cost=last.cost+(dir==0 and 0 or 0.5)+(last.dir~=dir and 0.4 or 0)
							local score=math.min(35,gap)-cost
							if gap>=0 and (not slots[dest] or score>slots[dest].score) then
								local path={gap=gap,cost=cost,score=score,dir=dir,first=last.first or dir,
									travel=last.travel or ft+walk}
								slots[dest]=path
								if not best or score>best.score then best=path end
							end
						end
					end
				end
			end
		end
		if not best then return end
		prev,at=slots,at+duration
	end
	local first=points[best.first]
	-- A temporary waypoint must never authorize a long channel.
	return {x=first.x,y=first.y,z=z,hold=best.first==0,safe=false,pugna_path=true,t_reach=best.travel}
end

-- Manual play has no exit navigator. Treat the grab as a constraint on
-- every route, even while the primary threat is a pie or bubble.
function D.manual_roshan(ctx,hx,hy,t)
	if not (ctx and ctx.manual_play) then return end
	local nearest,limit=nil,1250^2
	for _,h in ipairs(HAZ.active_list()) do
		if h.roshan_body and h.x and h.y and (not h.t_exp or t<h.t_exp) then
			local d=(hx-h.x)^2+(hy-h.y)^2
			if d<limit then nearest,limit=h,d end
		end
	end
	return nearest
end

function D.roshan_path(def,hx,hy,x,y)
	local h=def and def.manual_roshan
	if not h then return true,0 end
	local dx,dy=x-hx,y-hy
	local len=math.sqrt(dx*dx+dy*dy)
	if len<1 then return false,0 end
	local rx,ry=hx-h.x,hy-h.y
	local gap=math.sqrt(rx*rx+ry*ry)
	local radius=(h.r or 540)+(def.hull or 24)+36
	-- Check the whole segment against both the current body and the
	-- moving grab zone. A distant endpoint can be on the opposite side.
	local function closest(ux,uy)
		local f=math.max(0,math.min(1,-(rx*ux+ry*uy)/math.max(1,ux*ux+uy*uy)))
		return math.sqrt((rx+ux*f)^2+(ry+uy*f)^2)
	end
	local floor=math.min(radius,gap)
	if closest(dx,dy)+0.01<floor then return false,0 end
	local dt=math.min(h.lead or 0.45,len/math.max(1,def.ms))
	local walked=math.min(len,dt*def.ms)/len
	local vx,vy=(h.vx or 0)*dt,(h.vy or 0)*dt
	local mx,my=dx*walked-vx,dy*walked-vy
	-- If Roshan is already overtaking the player, allow an outward
	-- step that improves on standing still.
	if closest(mx,my)+0.01<math.min(floor,closest(-vx,-vy)) then return false,0 end
	local gain=math.sqrt((rx+dx)^2+(ry+dy)^2)-gap
	if gap<=radius and gain<math.min(16,len*0.25) then return false,0 end
	return true,math.min(350,gain)*2
end

function D.yield_manual(hero,ctx,def)
	if not (ctx and ctx.manual_play) then return false end
	local held=Input and Input.IsKeyDown and Enum.ButtonCode and Enum.ButtonCode.KEY_MOUSE2
		and Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE2)
	if not held and not (shared.player_driving and shared.player_driving(hero,def.gt)) then
		if ctx.input_hero~=hero or not ctx.input_at then return false end
		local age=def.gt-ctx.input_at
		if age<0 or age>2.5 then ctx.input_at,ctx.input_hero=nil,nil;return false end
		if age>0.55 and not (ctx.input_move and NPC.IsRunning(hero)) then return false end
	end
	local reason=def.manual_roshan and "manual_roshan" or "manual_input"
	if Log and Log.Write and (not ctx.last_yield or def.gt-ctx.last_yield>=1 or def.gt<ctx.last_yield) then
		ctx.last_yield=def.gt
		Log.Write(string.format("[DC-Dodger] %s t=%.2f control=%s",reason,def.gt,
			held and "held" or ctx.input_move and "move" or "stop"))
	end
	D.commit,D.volley_path,D.last_escape_step,D.last_preview=nil,nil,nil,nil
	last_move_x,last_move_y,last_move_defer_t=nil,nil,0
	stall_streak.n,stall_streak.yield_until,stall_streak.yield_hazard=0,0,nil
	stall_dirs,detour_side,detour_until={},0,0
	D.state,D.last_reason="idle",reason
	return true
end

-- Near a recent stall, keep the heading blacklist. From farther away,
-- break ties against a route which returns through the same bottleneck.
function D.stall_lane(stalls,hx,hy,dx,dy,dist,t)
	local dot,back=0,false
	if dist<=20 then return dot,back end
	for i=1,#stalls do
		local s=stalls[i]
		if t<s.until_t then
			local ax,ay=s.x-hx,s.y-hy
			if ax*ax+ay*ay<=115^2 then
				dot=math.max(dot,(dx*s.ux+dy*s.uy)/dist)
			else
				local along=ax*dx+ay*dy
				if along>0 then
					local f=math.min(1,along/(dist*dist))
					if (ax-f*dx)^2+(ay-f*dy)^2<=115^2 then back=true end
				end
			end
		end
	end
	return dot,back
end

-- A confirmed movement towards the same gap has already paid some of
-- the turn and command delay. Never discount a stalled or replaced order.
function D.wheel_delay(c,hero,t,turn,lag)
	if not c or not c.sent or not c.wheel_sent or not c.progress or c.hero~=hero
		or t<c.wheel_sent or t-c.wheel_sent>0.75 or not NPC.IsRunning(hero) then return turn,lag end
	local p=Entity.GetAbsOrigin(hero)
	local dx,dy=c.x-p.x,c.y-p.y
	local fx,fy=hero_forward(hero)
	if not fx or dx*fx+dy*fy<0.92*math.sqrt(dx*dx+dy*dy) then return turn,lag end
	local elapsed=t-c.wheel_sent
	return math.max(0,turn-elapsed),math.min(lag,math.max(0.06,turn+lag-elapsed))
end

local function find_best_escape(hero, hpos, def, q, filter_fn, ctx, spot_sz)
	local hx, hy, hz_z = hpos.x, hpos.y, hpos.z or 0
	local t = def.gt
	local ms = def.ms
	local pull,pull_in=HAZ.lich_pull(t)
	if ctx and (ctx.manual_play or ctx.exit_run or ctx.rush_door) then pull=nil end
	local w_lag = math.max(WHEEL_DELAY, math.min(0.18, auto_latency() + 0.05))
	local wheels = {lag=w_lag,look=volley_window(q),other_ms=def.other_ms}
	local flying_w, spawn_w, w_ax, w_ay = collect_wheels(t)
	local has_wheels = (#flying_w > 0) or (#spawn_w > 0)
	local enemies, blockers, close_m, tether_anchor, pack_info, enraged_boss = collect_enemies(hero, hpos, def.tethered, t,true)
	if has_wheels and not (def.manual_roshan or spot_sz or q.outside_safe or def.tethered or tether_anchor or q.spread) then
        local slot=D.wheel_gap(hero,hpos,def,filter_fn,flying_w,blockers,w_lag,q.primary)
        if slot then return slot,slot.t_reach end
    end
    local cands = build_candidates(hx, hy, def.hull, q, ctx, spot_sz, t, tether_anchor, flying_w, ms)
	local tx, ty = ctx and ctx.target_x, ctx and ctx.target_y
	local is_boss = (ctx and ctx.is_boss) == true
	local kiting = (ctx and ctx.kiting) == true
	local kx, ky = ctx and ctx.kite_x, ctx and ctx.kite_y
	local atk_r = (ctx and ctx.attack_range) or (NPC.GetAttackRange and NPC.GetAttackRange(hero)) or 180
	local is_ranged = (NPC.IsRanged and NPC.IsRanged(hero)) == true or atk_r >= 320
	local is_wheel = (q.primary and q.primary.wheel) == true
    local crossing=is_wheel and #flying_w>1 and not (spot_sz or def.tethered or tether_anchor or q.outside_safe)
    if crossing and q.min_tti<=0.24 then
        wheels.look=math.max(HAZ.WHEEL_LOOK,math.min(2.65,1.25+260/ms))
    end
	local radial = q.primary and (q.primary.radial_ray or q.primary.pugna_warning or q.primary.icicle_warning)
	local is_tether_break = (q.primary and q.primary.break_tether) == true
	local tb_x, tb_y, tb_d0 = nil, nil, 0
	if is_tether_break and q.primary.x and q.primary.y then
		tb_x, tb_y = q.primary.x, q.primary.y
		tb_d0 = math.sqrt((hx - tb_x)^2 + (hy - tb_y)^2)
	end
	local multi_whip = false
	if q.primary and q.primary.label and q.primary.label:find("whip_aoe", 1, true) then
		local wc = 0
		local hlist = HAZ.active_list()
		for i = 1, #hlist do
			local h = hlist[i]
			if h.label and h.label:find("whip_aoe", 1, true) then wc = wc + 1 end
		end
		multi_whip = (wc >= 2)
	end
	local anti_clump = q.anti_clump or 0
	local enr_allies = nil
	if enraged_boss and anti_clump == 0 then
		enr_allies = ally_positions(hero)
	end
	local best_rank = -1
	local clock_now = os.clock()
	-- Heading continuity vector: prefer smooth course adjustments over sudden 180-deg trajectory snaps!
	local cur_ux, cur_uy = nil, nil
	if D.commit then
		local hdx, hdy = D.commit.x - hx, D.commit.y - hy
		local hl = math.sqrt(hdx * hdx + hdy * hdy)
		if hl > 16 then cur_ux, cur_uy = hdx / hl, hdy / hl end
	elseif NPC.IsRunning and NPC.IsRunning(hero) then
		cur_ux, cur_uy = hero_forward(hero)
	end

	local spray=D.lane_volley(q.primary) and not (spot_sz or is_wheel or has_wheels or q.outside_safe or def.tethered or tether_anchor)
	local lane_shot=ctx and ctx.exit_lane and q.primary and (q.primary.whoopie or D.lane_volley(q.primary))
		and not (spot_sz or is_wheel or has_wheels or q.outside_safe or def.tethered or tether_anchor)
	local rolling=q.primary and q.primary.rolling and not (spot_sz or has_wheels or def.tethered)
	local swinging=HAZ.escape.cleave(q.primary)
	local moving=NPC.IsRunning and NPC.IsRunning(hero)
	if moving and (q.escape or is_wheel or (q.primary and q.primary.landing=="smash")) then
		local fx,fy=hero_forward(hero)
		if fx and fy then cur_ux,cur_uy=fx,fy end
		if cur_ux then
			for i=1,2 do
				local len=math.max(150,math.min(580,ms*(i==1 and 0.56 or 0.95)))
				cands[#cands+1]={x=hx+cur_ux*len,y=hy+cur_uy*len,bonus=265}
			end
		end
	end
	if swinging and cur_ux and NPC.IsRunning and NPC.IsRunning(hero) then
		local len=math.max(135,math.min(430,ms*(q.min_tti or 0)+65))
		cands[#cands+1]={x=hx+cur_ux*len,y=hy+cur_uy*len,bonus=380}
	end
	-- If a route was blocked, test both sides of the actual obstruction.
	-- The normal geometry, collision and exposure checks still apply.
	local stuck=stall_dirs[#stall_dirs]
	if stuck and stuck.until_t>clock_now and (hx-stuck.x)^2+(hy-stuck.y)^2<=115^2
		and not (spot_sz or is_wheel or q.outside_safe or def.tethered) then
		local step=math.max(76,math.min(128,ms*0.28))
		for _,side in ipairs({1,-1}) do
			for i=1,2 do
				local turn=i==1 and 0.6 or 0
				local x=stuck.ux*turn-side*stuck.uy
				local y=stuck.uy*turn+side*stuck.ux
				cands[#cands+1]={x=hx+x*step,y=hy+y*step,bonus=250}
			end
		end
	end
	if def.manual_roshan then
		local r=def.manual_roshan
		local dx,dy=hx-r.x,hy-r.y
		local len=math.max(1,math.sqrt(dx*dx+dy*dy))
		local stride=math.max(190,math.min(460,(r.r or 540)+def.hull+75-len))
		for _,turn in ipairs({0,-0.83,0.83,-1.35,1.35}) do
			local c,s=math.cos(turn)*stride/len,math.sin(turn)*stride/len
			cands[#cands+1]={x=hx+c*dx-s*dy,y=hy+s*dx+c*dy,bonus=250}
		end
	end
	local best, best_sc, best_t_reach = nil, -math.huge, 99
	for i = 1, #cands do
		local c = cands[i]
		local cx, cy = c.x, c.y
		local in_leash,roshan_bonus = D.roshan_path(def,hx,hy,cx,cy)
		if tether_anchor then
			local adx, ady = cx - tether_anchor.x, cy - tether_anchor.y
			if adx * adx + ady * ady > tether_anchor.r * tether_anchor.r then
				in_leash = false
			end
		end
		local dest_ok, line_clear = false, false
		if in_leash then
			dest_ok, line_clear = check_walkable(hx, hy, cx, cy, hz_z)
		end
		local hull=lane_shot and math.max(1,def.hull-8) or def.hull
		if dest_ok and line_clear and not segment_bodyblocked(hx,hy,cx,cy,hull,blockers) then
			local dx, dy = cx - hx, cy - hy
			local dist = math.sqrt(dx * dx + dy * dy)
			-- Skip useless <10u micro-steps when actively escaping non-wheel danger (eliminates STEP d=1..5 rim jitter!)
			if not ((q.danger > 0 or q.outside_safe) and not is_wheel and not spot_sz and dist < 10) then
			local ft = face_time(hero, cx, cy, hz_z)
			wheels.lag=w_lag
			if c.is_commit and is_wheel then ft,wheels.lag=D.wheel_delay(D.commit,hero,t,ft,w_lag) end
			local t_reach = dist / ms + ft
			wheels.safe_only = best_rank == 3
				wheels.dot=moving and cur_ux and dist>10 and (dx*cur_ux+dy*cur_uy)/dist or nil
				wheels.straight=swinging and wheels.dot and wheels.dot>0.98 and ft<0.05
			local seg = HAZ.eval_segment(hx,hy,cx,cy,t,ms,filter_fn,ft,wheels)

			local bonus = c.bonus
			if (q.danger > 0 or q.outside_safe) and not is_wheel and not spot_sz and not c.is_commit and dist < 32 then
				bonus = bonus - 550
			end
			if c.is_commit and (seg.outside_safe or (seg.end_danger > 0 and (seg.end_tti or 0) <= 0.45)) then
				bonus = 0
			end

			-- A reachable clear route always outranks damage uptime or a previous commitment.
			local strictly_safe = seg.end_danger == 0 and not seg.outside_safe and not seg.imminent_mid
			local rank = strictly_safe and 3 or (seg.outside_safe and 0 or (seg.end_danger > 0 and 1 or 2))
			local reach_w = radial and 750 or (spot_sz and q.danger <= 0) and 150 or (is_tether_break and 320 or ((is_wheel or has_wheels) and 520 or (multi_whip and 950 or 1850)))
			local sc = bonus + roshan_bonus - t_reach*reach_w - seg.exposure*2000
			-- During the initial windup favour a sidestep around Lich.
			-- Once a ball exists its actual travel and bounces take over.
			if strictly_safe and not pull and dist>10 and q.primary and q.primary.chain_frost
				and q.primary.layer=="cast" and not (ctx and (ctx.manual_play or ctx.exit_run or ctx.rush_door)) then
				local rx,ry=hx-q.primary.x,hy-q.primary.y
				local radius=math.sqrt(rx*rx+ry*ry)
				if radius>150 then sc=sc-180*math.abs(rx*dx+ry*dy)/(radius*dist) end
			end
			if strictly_safe and pull and dist>10 and def.bkb_rem<pull_in+0.14 then
				-- Compare only the progress actually possible before control.
				local f=math.min(1,math.max(0,pull_in-ft-w_lag)*ms/dist)
				local ox,oy=hx-pull.x,hy-pull.y
				local gain=math.sqrt((ox+dx*f)^2+(oy+dy*f)^2)-math.sqrt(ox^2+oy^2)
				sc=sc+math.min(180,gain)*5
			end
			if strictly_safe and q.primary and q.primary.cog_speed then
				sc=sc-HAZ.escape.scuttle_risk(q.primary,hx,hy,dx,dy,t,ft+w_lag,dist/ms,def.hull)
			end
			if spray and not seg.cleave_gap and not seg.bounce_gap and q.primary.bubble_lane then
				local gap=HAZ.escape.cleave_gap(q.primary,cx,cy,def.hull)
				if gap<0 then rank=math.min(rank,1.94) end
				sc=sc+math.min(48,math.max(-85,gap))*12-ft*580
			end
			if rolling and dist>10 then
				local h=q.primary
				local dt=math.min(t_reach+w_lag,h.lead or 1.25)
				local bx,by=h.x+(h.vx or 0)*dt,h.y+(h.vy or 0)*dt
				local gap=math.sqrt((cx-bx)^2+(cy-by)^2)-(h.r or 220)-def.hull-25*dt
				sc=sc+math.min(100,gap)*9-ft*1300
				if cur_ux then sc=sc+920*(cur_ux*dx+cur_uy*dy)/dist end
			end
			if seg.cleave_gap then
					-- Prefer a real margin at impact. When boxed in, maximize
					-- progress across the edge instead of reversing for a shorter point.
					sc=sc+math.min(60,seg.cleave_gap)*27-ft*1350
					if seg.cleave_gap<0 then rank=math.min(rank,1.92) end
					if cur_ux and dist>10 then sc=sc+680*(dx*cur_ux+dy*cur_uy)/dist end
				end
				if seg.fan_gap and q.primary and q.primary.frog_fan then
					sc=sc+math.min(65,seg.fan_gap)*11-ft*1200
					if seg.fan_gap<22 then rank=math.min(rank,2.88) end
					if wheels.dot then sc=sc+470*wheels.dot end
				end
				local urgent=q.escape or HAZ.escape.urgent(q.primary) or swinging
			if urgent then
				sc=sc-seg.exposure*2600-ft*1350
				if seg.escape_gap then
					sc=sc+math.min(74,seg.escape_gap)*7
					-- An exit with no safety margin is a fallback if no wider
					-- corridor exists. Account for the next order and server tick.
					if strictly_safe and seg.escape_gap<math.min(52,ms*0.10)
						and not seg.outside_safe and not spot_sz then rank=2.92 end
				end
				if cur_ux and dist>10 then
					local dot=(cur_ux*dx+cur_uy*dy)/dist
					if dot<0 then sc=sc+dot*960 end
				end
			end
			if seg.bounce_gap then
					sc=sc+math.min(58,seg.bounce_gap)*28
					if wheels.dot and wheels.dot<0 and seg.bounce_gap<42 then sc=sc+wheels.dot*1800 end
				end
				if seg.bounce_slack then
				sc=sc+math.min(0.20,seg.bounce_slack)*2900
				if strictly_safe and seg.bounce_slack<0 then rank,strictly_safe=2.8,false end
			end
			if seg.blast_slack then
				-- Prefer room for steering errors over staying in attack range.
				sc=sc+math.min(0.28,seg.blast_slack)*3600
			end
			if seg.blast_hit and not seg.outside_safe and seg.first_hit and seg.first_hit.nether_pre then
				-- No clear route: keep time to replan for the later wave instead
				-- of taking the first blast on the way to a clear endpoint.
				rank=2
				sc=sc+math.min(1.6,seg.min_tti)*6500
			end
			if q.primary and q.primary.open_wounds then
				-- Leave before the leap. Don't reverse for a slightly better
				-- attack position when the current heading is already clear.
				sc=sc-ft*3800-seg.exposure*2400
			end
			if seg.pie_slack then
				sc=sc+math.min(0.35,seg.pie_slack)*2600
				if seg.pie_slack<0 then sc=sc-6500 end
			end
			if radial then
				sc = sc + 32*radial_margin(cx,cy,t+t_reach,def.hull)
				if not strictly_safe and not seg.outside_safe and seg.first_hit and seg.first_hit.radial_ray then
					-- The next spoke may arrive after we can turn again.
					-- Never trade an immediate crossing for a later safe endpoint.
					rank = 2
					local gap=HAZ.radial_step_gap(hx,hy,dx,dy,t,ft,dist/ms,def.hull,w_lag)
					sc = sc + math.min(1.6,seg.min_tti)*8000 + math.min(35,gap)*260
					if cur_ux and dist>10 then sc=sc+1800*(dx*cur_ux+dy*cur_uy)/dist end
					if seg.min_tti < t_reach then sc = sc-3200 end
				end
			end
			if is_tether_break and tb_x then
				-- Strongly reward running AWAY from Pugna Life Drain caster until the 1460u beam snaps!
				local d_tb = math.sqrt((cx - tb_x)^2 + (cy - tb_y)^2)
				sc = sc + (d_tb - tb_d0) * 8.5
				-- Do not zigzag between opposite exits as the caster moves.
				-- Keep a clear outward route; other imminent hazards still take precedence.
				if q.primary and q.primary.siphon and cur_ux and cur_uy and dist>32 and q.count==1
					and d_tb>tb_d0 and not seg.outside_safe and (seg.end_danger or 0)<=0 then
					local alignment=(dx*cur_ux+dy*cur_uy)/dist
					sc=sc+alignment*950
				end
			end
			if cur_ux and cur_uy and dist > 24 and not spot_sz and not c.is_commit then
				local dot_h = (dx * cur_ux + dy * cur_uy) / dist
				sc = sc + dot_h * 220
			end
			-- Strong dead-center gravity inside Spotlight so the hero NEVER camps the risky rim!
			if spot_sz and spot_sz.x and spot_sz.y then
				local slx, sly = spotlight_lead(spot_sz)
				local dc = math.sqrt((cx - slx)^2 + (cy - sly)^2)
				sc = sc - dc * ((q.primary and q.primary.hook) and 0.9 or 4.5)
			end
			if seg.wheel_hits then
				-- When boxed in, prefer entering only the extra buffer to a
				-- physical hit. Keep the route unsafe for defensive abilities.
				if not seg.outside_safe and not seg.other_hit and seg.wheel_gap and seg.wheel_gap > -HAZ.WHEEL_PAD then
					rank = 2.5
				else
					if not seg.other_hit and not seg.outside_safe then
						-- If every stop gets hit, buy time for the next turn.
						rank = 2
						sc = sc + math.min(1.6,seg.min_tti)*18000
					end
					sc = sc - seg.wheel_hits*1600
				end
			end
			-- A glancing route should lose to open space even if it preserves DPS.
			-- When boxed in (rank == 2.5), centering the narrow gap dominates future risk along the lane!
			local overlap=crossing and seg.wheel_now and not (seg.outside_safe or seg.other_hit or seg.guarded)
            if overlap then
                local hits=seg.wheel_direct or 0
                -- The first contact is unavoidable on this frame. Minimize
                -- real follow-up collisions before considering the safety pad.
                rank=hits==0 and 2.46 or 2-math.min(6,hits)*0.10
                local margin=seg.wheel_next_gap or HAZ.WHEEL_GAP
                sc=sc+margin*125+math.min(2.5,seg.wheel_next_tti or 2.5)*1300-ft*1400
                if margin>=0 then sc=sc+1450 end
            elseif seg.wheel_gap then
                sc=sc-(HAZ.WHEEL_GAP-seg.wheel_gap)*(rank==2.5 and 240 or 65)
            end
			if is_wheel and not spot_sz and wheels.dot and dist>10 then
					if dist<94 then sc=sc-(94-dist)*14 end
					if wheels.dot<0 then sc=sc+wheels.dot*(q.min_tti<0.7 and 2150 or 1000) end
				end
				if is_wheel and dist<48 and not spot_sz then
					-- An 8-unit correction near the rim wastes the next order.
					sc=sc-1300*(1-dist/48)
				end
				if is_wheel and q.primary.sh=="wheel_proj" and not spot_sz and #spawn_w>0 then
				local dist0=math.sqrt((hx-q.primary.x)^2+(hy-q.primary.y)^2)
				local dist1=math.sqrt((cx-q.primary.x)^2+(cy-q.primary.y)^2)
				sc=sc+math.min(125,dist1-dist0)*14
				-- Without a confirmed trajectory, a diagonal step creates
				-- distance and side clearance. Do not outrun a wheel in line.
				if #spawn_w==1 and dist0>1 then
					local lateral=math.abs(dx*(hy-q.primary.y)-dy*(hx-q.primary.x))/dist0
					sc=sc+math.min(150,lateral)*36
				end
			end
			if has_wheels and (rank == 3 or (overlap and not seg.wheel_direct)) then
				sc = sc - wheel_future_risk(cx,cy,t+t_reach,t,def.hull,flying_w,spawn_w,w_ax,w_ay,hx,hy,ft,wheels.lag)
			end
			if is_wheel and rank>=2.5 and dist>10 and cur_ux then
					local dot=(dx*cur_ux+dy*cur_uy)/dist
					sc=sc+dot*410-ft*600
					if dot<0 then sc=sc+dot*520 end
				end
				if seg.wheel_hits and not overlap and not seg.other_hit and not seg.outside_safe and best_rank < 3 then
				-- In a dense volley there may be no safe stationary endpoint.
				-- Protect the next step before optimizing a later direction change.
				local f = math.min(1,0.40/math.max(0.01,t_reach))
				local step = HAZ.eval_segment(hx,hy,hx+dx*f,hy+dy*f,t,ms,filter_fn,ft,{lag=w_lag,transit=true,other_ms=def.other_ms})
				if step.wheel_gap then
					sc = sc - math.max(0,12-step.wheel_gap)*320
					if step.wheel_gap < -12 then rank = math.min(rank,1.9) end
				end
				if cur_ux and dist > 24 then
					sc = sc + (dx*cur_ux+dy*cur_uy)/dist*1800
				end
			end
			if rank < 2.5 then
				sc = sc - seg.max_danger*1200 - seg.end_danger*1500 + math.min(1,seg.min_tti)*650
			end

			-- Creep-crowd & predictive cone/motion safety: never dodge into a swarm, predicted enemy path, or channeling stream!
			local crowd_pen = is_wheel and (rank==3 and D.melee_pressure(cx,cy,enemies,def.hp_frac) or 0)
				or creep_crowd_penalty(cx, cy, hx, hy, enemies, is_ranged, def.hp_frac, pack_info, kiting, is_boss)
			sc = sc + crowd_pen
			if strictly_safe and not is_wheel and not spot_sz and not seg.cleave_gap and not seg.bounce_gap
				and (spray or (ctx and ctx.exit_swarm)) then
				local risk=D.melee_pressure(cx,cy,enemies,def.hp_frac)
				if risk< -320 then
					sc=sc+2*risk
					rank=math.min(rank,2.86)
				end
			end

			-- Spread out from teammates while Sven/Lifestealer is Enraged so 1 fast Cleave/Swipe never wipes the stack!
			if enr_allies and #enr_allies > 0 and not spot_sz then
				local ad_e = nearest_ally_dist(enr_allies, cx, cy)
				if ad_e < 360 then sc = sc - (360 - ad_e) * 2.2 end
			end

			-- Backstage rush bias: when the exit gate is open, strongly prefer stepping TOWARD the open door!
			if ctx and ctx.exit_x and ctx.exit_y and not is_wheel then
				local d_ex0 = math.sqrt((hx - ctx.exit_x)^2 + (hy - ctx.exit_y)^2)
				local d_ex1 = math.sqrt((cx - ctx.exit_x)^2 + (cy - ctx.exit_y)^2)
				local gain=d_ex0-d_ex1
				if (ctx.exit_lane or ctx.exit_flow) and not spot_sz then
					sc=sc+math.max(-1800,math.min(1200,gain*4.8))
                    -- A short move to the edge of a shot can be cheaper but never
                    -- reaches the door when the next archer is already aiming.
                    if (lane_shot or ctx.exit_stalled) and strictly_safe and not (seg.cleave_gap or seg.bounce_gap)
                        and not (q.outside_safe or def.tethered or has_wheels) and d_ex0>190 then
                        sc=sc+math.max(-900,math.min(1550,gain*(ctx.exit_stalled and 8 or 4)))
                        if ctx.exit_stalled and gain<48 and dist<125 then
                            sc=sc-1200
                            rank=math.min(rank,2.78)
                        end
                    end
					if (lane_shot or ctx.exit_flow) and strictly_safe and gain< -40 and not seg.cleave_gap and not seg.bounce_gap then
						rank=math.min(rank,2.83)
					elseif gain< -95 and strictly_safe and not seg.cleave_gap and not seg.bounce_gap then
						rank=math.min(rank,2.88)
					end
				else
					sc = sc + math.max(-600, math.min(600, gain * 2.2))
				end
			end

			-- Kite-direction harmony: when selfplay is kiting away from a wave, bias dodges ALONG the kite path!
			if kiting and kx and ky and not is_wheel and not spot_sz then
				local dk0 = math.sqrt((hx - kx)^2 + (hy - ky)^2)
				local dk1 = math.sqrt((cx - kx)^2 + (cy - ky)^2)
				sc = sc + math.max(-420, math.min(420, (dk0 - dk1) * 1.9))
			end

			if tx and ty and not spot_sz then
				local dtx, dty = cx - tx, cy - ty
				local dt = math.sqrt(dtx * dtx + dty * dty)
				-- Never pull forward toward an Enraged Sven/Lifestealer, while snapping Pugna Life Drain, during Wheel of Wonder, OR toward wave enemies while kiting/surrounded!
				local suppress_pull = urgent or radial or (q.primary and (q.primary.nether_pre or q.primary.open_wounds)) or kiting or (enraged_boss ~= nil) or is_wheel or has_wheels or is_tether_break
					or (not is_boss and is_ranged and ((close_m or 0) >= 1 or (pack_info and pack_info.has_heavy)))
				if not suppress_pull then
					local uptime = dt <= atk_r-20 and 700 or -math.min(700,(dt-atk_r)*1.3)
					local up_scale = is_boss and (multi_whip and 0.25 or 1.0) or 0.35
					-- Never reward DPS-uptime for jumping into a creep pack or hanging on the rim of a moving Spotlight!
					if crowd_pen < -180 and uptime > 0 then uptime = 0 end
					sc = sc + uptime * up_scale * (spot_sz and 0.20 or 1)
				end
				-- Ranged hero: never step face-first into melee range (< 300-320u) when dodging!
				-- Дальнобойный герой может доставать до Кольяччи с самого края арены.
				-- Из равно безопасных шагов под кнутом выбираем тот, после которого ближе к боссу и следующему прожектору.
				if is_boss and is_ranged and q.primary and q.primary.whip and type(ctx.encounter)=="string"
					and ctx.encounter:find("cogliacci",1,true) and not (suppress_pull or q.spread or ctx.exit_x or tether_anchor)
					and strictly_safe and rank==3 and seg.exposure==0 and crowd_pen>=-180 and dt>=465
					and (q.min_tti or 0)>t_reach+w_lag+0.07 then
					local old=math.sqrt((hx-tx)^2+(hy-ty)^2)
					local goal=math.min(800,math.max(540,atk_r-70))
					local gain=math.max(0,old-goal)-math.max(0,dt-goal)
					sc=sc+math.min(830,math.max(0,gain)*2.5)
				end
				local min_r_stand = enraged_boss and 580 or (is_boss and 300 or 320)
				if is_ranged and dt < min_r_stand then
					sc = sc - (min_r_stand - dt) * 4.8
				end
			end

			if #stall_dirs>0 and dist>20 then
				local dot,back=D.stall_lane(stall_dirs,hx,hy,dx,dy,dist,clock_now)
				if dot>0.55 then
					sc=sc-4200
					if dot>0.92 and not spot_sz and not q.outside_safe and not is_wheel then
						local blocked=spray and (stall_streak.n>=2 or q.primary.ranged_shot)
						rank=math.min(rank,blocked and 1.45 or 2.67)
						strictly_safe=false
					elseif rank>1.5 and not (urgent and rank>=2.8) then rank=1.5 end
				elseif back and not urgent and not spot_sz and not q.outside_safe and not is_wheel then
					sc=sc-650
				end
			end
			-- Tethered without visible anchor entity (e.g. Slark/Puck leash or slow=100): penalize unreachable far points
			if def.tethered and not tether_anchor and dist > math.max(150, ms * 1.25) then
				sc = sc - (dist - math.max(150, ms * 1.25)) * 12
			end
			sc = sc + dead_end_penalty(cx, cy, hz_z)

			if anti_clump > 0 then
				local f = math.max(0,math.min(1,(q.track_tti-ft)/math.max(0.001,dist/ms)))
				local ad = nearest_ally_dist(q.allies, hx+dx*f, hy+dy*f)
				if ad < anti_clump then sc = sc - (anti_clump - ad) * 14 end
			end

			if q.primary and q.primary.ravage and q.primary.sh=="circle" then
				local pri=q.primary
				local clearance=math.sqrt((cx-pri.x)^2+(cy-pri.y)^2)-pri.r-def.hull
				sc=sc+math.min(140,clearance)*17
			end
			if meteor(q.primary) then
				local h=q.primary
				local margin=math.sqrt((cx-h.x)^2+(cy-h.y)^2)-(h.r or 275)-def.hull
				if margin<HAZ.METEOR_PAD then
					rank,strictly_safe=math.min(rank,1),false
					sc=sc-5000+margin*15
				elseif seg.meteor_late then
					rank,strictly_safe=math.min(rank,2),false
					sc=sc-t_reach*1800
				end
			end
			if seg.bounce_gap and seg.bounce_gap<0 then
					-- An imminent impact is worse than a short crossing through a burn.
					rank,strictly_safe=math.min(rank,0.92),false
				end
				if rank > best_rank or (rank == best_rank and sc > best_sc) then
				best_rank, best_sc = rank, sc
				best_t_reach = t_reach
				best = {
					x = cx, y = cy, z = hz_z,
					safe = strictly_safe and (not seg.pie_slack or seg.pie_slack>=0),
                    overlap=overlap, direct=seg.wheel_direct, impact=seg.min_tti,

					t_reach = t_reach, sc = sc,
				}
			end
			end
		end
	end
	-- No straight exit from a circular telegraph. Search a short first leg
	-- around a corner, then verify the entire second leg. Never give the
	-- engine a distant destination through an obstacle.
	local pri = q.primary
	if best_rank<3 and pri and pri.radial_ray and pri.ability_name=="dark_carnival_pugna_automaton_decrepify"
		and not (spot_sz or has_wheels or q.outside_safe or q.spread or def.tethered or tether_anchor or def.other_ms)
		and #stall_dirs==0 then
		local arc=D.pugna_path(hero,hpos,def,pri,blockers,w_lag)
		if arc then return arc,arc.t_reach end
	end
	if pri and pri.trample and best_rank<1.6 and not (spot_sz or has_wheels or q.spread or def.tethered or tether_anchor) then
		local gap=D.primal_gap(hero,hpos,def,pri,filter_fn,blockers,cur_ux,cur_uy)
		if gap then return gap,gap.t_reach end
	end
	if is_wheel and best_rank<2.8 and #flying_w>1 and not (spot_sz or tether_anchor or q.spread or (best and best.overlap))
		and (not D.turn_checked or t<D.turn_checked or t-D.turn_checked>=0.105) then
		D.turn_checked=t
		local turn=D.wheel_turn(hero,hpos,def,filter_fn,flying_w,spawn_w,blockers,w_lag,cur_ux,cur_uy)
		if turn then return turn,turn.t_reach end
	end
	-- If even the best route clips the row, don't reverse just to delay
    -- the same hit. A newly opened gap or another threat always wins.
    if is_wheel and best and best.direct and best.direct>0 and #flying_w>=3 and D.commit
        and not (spot_sz or q.outside_safe or def.tethered or tether_anchor or q.spread or best.overlap) then
        local x,y=D.commit.x,D.commit.y
        local dist=math.sqrt((x-hx)^2+(y-hy)^2)
        if dist>56 and dist<950 and D.commit.wheel_row and not D.commit.retried then
            local ft=face_time(hero,x,y,hz_z)
            local opt={lag=w_lag,other_ms=def.other_ms,look=WHEEL_HORIZON}
            local seg=HAZ.eval_segment(hx,hy,x,y,t,ms,filter_fn,ft,opt)
            if not (seg.other_hit or seg.outside_safe or seg.guarded or seg.wheel_now)
                and (seg.wheel_direct or 0)<=1 and seg.min_tti>=math.min(0.52,best.impact or 0)
                and not segment_bodyblocked(hx,hy,x,y,def.hull,blockers) then
                local ok,line=check_walkable(hx,hy,x,y,hz_z)
                if ok and line then return {x=x,y=y,z=hz_z,safe=false,t_reach=ft+dist/ms},ft+dist/ms end
            end
        end
    end
    if best_rank < 3 and pri and (pri.sh == "circle" or pri.sh == "zone")
		and not (best and (pri.bounce or pri.burn or pri.whip or pri.gaoler or pri.time_field) and best_rank>=2.8)
		and (not meteor(pri) or not best or (best.x-pri.x)^2+(best.y-pri.y)^2 < ((pri.r or 275)+def.hull+HAZ.METEOR_PAD)^2)
		and not has_wheels and not spot_sz and not def.tethered and not q.spread
		and pri.x and pri.y and q.count == 1 and (hx-pri.x)^2+(hy-pri.y)^2 < ((pri.r or 200)+def.hull)^2 then
		local shortest = math.huge
		local radius = ((pri.r or 200) + def.hull + 38)*(pri.time_field and 1.414214 or 1)
		for i=1,RAY_N,2 do
			local ax,ay = hx+RAY_COS[i]*96, hy+RAY_SIN[i]*96
			local ok, clear = check_walkable(hx,hy,ax,ay,hz_z)
			if #stall_dirs>0 and D.stall_lane(stall_dirs,hx,hy,ax-hx,ay-hy,96,clock_now)>0.55 then clear=false end
			if ok and clear and not segment_bodyblocked(hx,hy,ax,ay,def.hull,blockers) then
				local first = 96/ms + face_time(hero,ax,ay,hz_z)
				for j=1,RAY_N,2 do
					local ux,uy = RAY_COS[j],RAY_SIN[j]
					local rx,ry = ax-pri.x,ay-pri.y
					local proj = rx*ux+ry*uy
					local length = math.sqrt(math.max(0,proj*proj+radius*radius-rx*rx-ry*ry))-proj
					local bx,by = ax+ux*length,ay+uy*length
					local dx,dy = bx-ax,by-ay
					local travel = first + 0.12 + math.sqrt(dx*dx+dy*dy)/ms
					local deadline=pri.bounce and pri.eta and pri.eta-t or q.min_tti
					local timed=pri.nether_pre or meteor(pri) or pri.bounce or pri.landing=="smash" or pri.landing=="frog" or (pri.whip and deadline>0)
					local early=travel+w_lag+((meteor(pri) or pri.bounce) and 0.09 or 0.03)<deadline
					local detour_ok=not (pri.burn or pri.gaoler or pri.time_field) or not best or travel<best_t_reach-0.09
					if (not timed or early) and detour_ok and length > 0 and travel < shortest and dx*RAY_COS[i]+dy*RAY_SIN[i] > -12 then
						local dst,line = check_walkable(ax,ay,bx,by,hz_z)
						if dst and line and not segment_bodyblocked(ax,ay,bx,by,def.hull,blockers) then
							local function other(h,tti) return h ~= pri and filter_fn(h,tti) end
							local a = HAZ.eval_segment(hx,hy,ax,ay,t,ms,other,first-96/ms)
							local b = HAZ.eval_segment(ax,ay,bx,by,t+first,ms,other,0.12)
							if a.max_danger == 0 and b.max_danger == 0 and not a.outside_safe and not b.outside_safe then
								shortest = travel
								-- A waypoint is never a safe place to stop or wait for a cast.
								best, best_t_reach = {x=ax,y=ay,z=hz_z,safe=false,t_reach=travel,corner=true}, travel
							end
						end
					end
				end
			end
		end
	end
	return best, best_t_reach
end

local function can_cast_ab(ab, mana, t)
	if not (ab and Entity.IsAbility(ab)) then return false end
	local idx = Entity.GetIndex(ab)
	if escape_sent[idx] and t < escape_sent[idx] then return false end
	local ok_c, can = pcall(Ability.IsCastable, ab, mana)
	return ok_c and can == true
end

local function mark_sent(ab, t)
	local idx = Entity.GetIndex(ab)
	escape_sent[idx] = t + 0.45
	last_escape_t = t
end

-- Cookie летит к союзнику, а при применении на себя действует с отдельной задержкой.
local function cookie_value(ab,key,fallback)
	local ok,v=pcall(Ability.GetLevelSpecialValueFor,ab,key)
	if ok and type(v)=="number" and v>0 then return v end
	return fallback
end

local function cookie_candidate(hero,origin,ab,target,p,def,q,lat)
	if q.precaution_only then return end
	local h=q.primary
	if not h or q.outside_safe or q.tracking_soon or h.sh=="tracking" or h.self_host or h.break_tether
		or h.infest or def.tethered or (h.t<TIER_HEAVY and not h.cc) then return end
	local tti=q.min_tti
	if h.landing and h.eta then tti=math.max(tti,h.eta-def.gt) end
	if tti<=lat or tti>2.1 then return end
	local own=target==hero
	local fx,fy=hero_forward(target)
	if not fx then return end
	local distance=(p-origin):Length2D()
	local turn=own and 0 or face_time(hero,p.x,p.y,origin.z)
	local cast=turn+math.max(0,Ability.GetCastPoint(ab,false) or 0.2)+lat
	local speed=cookie_value(ab,"projectile_speed",1200)
	local running=not own and NPC.IsRunning(target)
	local vx,vy=running and fx*def.ms or 0,running and fy*def.ms or 0
	if not own and math.sqrt((p.x+vx*cast-origin.x)^2+(p.y+vy*cast-origin.y)^2)>(Ability.GetCastRange(ab) or 650) then return end
	local flight=own and cookie_value(ab,"self_cast_delay",0.30) or distance/speed
	if running then
		for i=1,2 do
			local dt=cast+flight
			flight=math.sqrt((p.x+vx*dt-origin.x)^2+(p.y+vy*dt-origin.y)^2)/speed
		end
	end
	local start=cast+flight+cookie_value(ab,"pre_hop_duration",0)
	if start+0.06>=tti then return end
	-- Для пересекающихся зон сравниваем пеший выход именно с ближайшим ударом.
	local out=q.max_dout
	if q.count>1 then
		out=HAZ.query(p.x,p.y,def.gt,function(other) return other==h end,nil,def.hull).max_dout
	end
	if out<=0 or (out+10)/def.ms+(running and 0 or lat)<tti then return end
	local x,y=p.x+vx*start,p.y+vy*start
	local jump=cookie_value(ab,"jump_horizontal_distance",425)
	local duration=cookie_value(ab,"jump_duration",0.484)
	local lx,ly=x+fx*jump,y+fy*jump
	local walkable,clear=check_walkable(x,y,lx,ly,p.z)
	if not walkable or not clear then return end
	local function avoid(hz) return hz.sh~="tracking" end
	local pad=math.max(12,def.hull-12)
	local body={hull=def.hull}
	if running then
		local before=HAZ.eval_segment(p.x,p.y,x,y,def.gt,def.ms,avoid,0,body)
		if before.imminent_mid or before.outside_safe then return end
	end
	local path=HAZ.eval_segment(x,y,lx,ly,def.gt+start,jump/duration,avoid,0,body)
	if path.imminent_mid or path.end_danger>0 or path.outside_safe or path.exposure>0 then return end
	-- Проверяем, что к моменту попадания цель уже успеет покинуть зону, даже в середине прыжка.
	local part=math.min(1,(tti-start-0.06)/duration)
	local hit=HAZ.query(x+fx*jump*part,y+fy*jump*part,def.gt+tti,avoid,pad,def.hull)
	local land=HAZ.query(lx,ly,def.gt+start+duration,avoid,pad,def.hull)
	if hit.danger>0 or land.danger>0 then return end
	return {target=target,x=lx,y=ly,hold=own and start or cast,score=h.t*4+(h.cc and 2 or 0)-def.hp_frac-tti}
end

-- Let the shared ward check price the actual spell. Inventory escapes
-- remain usable and a refused spell must not consume this dodge tick.
function D.ward_fatal(hero,ab)
	if (Ability.GetName(ab) or ""):find("^item_") then return false end
	local fight=use("assets.dc_fight")
	return fight and fight.nether_ward and fight.nether_ward(hero,nil,ab)
end

local function cookie_save(hero,pos,def,q,ctx,lat)
	local t=os.clock()
	if last_escape_t>0 and t-last_escape_t<0.20 then return false end
	if NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_SILENCED)
		or NPC.HasModifier(hero,"modifier_snapfire_mortimer_kisses")
		or NPC.HasModifier(hero,"modifier_snapfire_mortimer_kisses_dc") then return false end
	local ab=NPC.GetAbility(hero,"snapfire_firesnap_cookie_dc") or NPC.GetAbility(hero,"snapfire_firesnap_cookie")
	if not can_cast_ab(ab,NPC.GetMana(hero),t) or Ability.GetLevel(ab)<1 or D.ward_fatal(hero,ab) then return false end
	local best
	if q.danger>0 then
		D.cookie_guard=def.gt+0.12
		best=cookie_candidate(hero,pos,ab,hero,pos,def,q,lat)
	elseif not D.commit and def.gt>=(D.cookie_poll or 0) then
		D.cookie_poll=def.gt+0.055
		local range=Ability.GetCastRange(ab) or 650
		for _,ally in ipairs(Heroes.GetAll() or {}) do
			if ally~=hero and Entity.IsEntity(ally) and Entity.IsAlive(ally) and not Entity.IsDormant(ally)
				and Entity.IsSameTeam(hero,ally) and not NPC.IsIllusion(ally) and not NPC.IsChannellingAbility(ally) then
				local p=Entity.GetAbsOrigin(ally)
				if p and (p-pos):Length2D()<=range and check_context(ally,ctx) then
					local function threat(h) return h.sh~="tracking" and (h.t>=TIER_HEAVY or h.cc) end
					local hull=collision_hull(ally)
					local aq=HAZ.query(p.x,p.y,def.gt,threat,nil,hull)
					if aq.primary and not aq.outside_safe then
						D.cookie_guard=def.gt+0.12
						-- An ally forecast must not replace Snapfire's speed sample.
						local ad=hero_defenses(ally,true,hull)
						ad.ms=math.max(1,(NPC.GetMoveSpeed and NPC.GetMoveSpeed(ally)) or 350)
						if should_dodge(aq.primary,aq.min_tti,ad,ctx.diff,false,1) then
							local c=cookie_candidate(hero,pos,ab,ally,p,ad,aq,lat)
							if c and (not best or c.score>best.score) then best=c end
						end
					end
				end
			end
		end
	end
	if not best or not ctx.cookie_enabled(ab) then return false end
	local ok,sent=pcall(Ability.CastTarget,ab,best.target,false,false,true,DODGER_TAG)
	if not ok or sent==false then escape_sent[Entity.GetIndex(ab)]=t+0.12; return false end
	mark_sent(ab,t)
	D.cookie_until=def.gt+best.hold+0.04
	D.commit,D.active,D.issued_step,D.state=nil,true,true,"escape"
	D.last_reason=best.target==hero and "cookie_self" or "cookie_ally"
	D.last_preview={hx=pos.x,hy=pos.y,hz=pos.z,gx=best.x,gy=best.y,gz=pos.z,
		tag=D.last_reason,col=COL_ESC,t=t}
	return true
end

-- Crystal Clone is a fixed-distance hop. A walk destination can be safe
-- while the actual landing point past it is inside a different hazard.
-- Force Staff pushes along the CURRENT facing direction. A MOVE used to
-- turn first can instead steer an Arctic Coat field. Only spend a charge
-- if the whole projected push clears the threat and ends on safe ground.
function D.grapple_exit(hero,pos,goal,t,rosh,harpoon,claw,tag)
	local ms=math.max(1,NPC.GetMoveSpeed(hero))
	local distance=(goal-pos):Length2D()
	if distance<300 or ms<100 then return false end
	local enemies=collect_enemies(hero,pos,false,t,true)
	return use("assets.dc_grapple").try(hero,pos,t,{
		driver=D,tag=tag,ms=ms,hull=NPC.GetHullRadius(hero) or 24,lat=auto_latency(),face=face_time,
		goal=goal,distance=distance,harpoon=harpoon,claw=claw,enemies=enemies,
		rosh=D.manual_roshan({manual_play=true},pos.x,pos.y,t) or (rosh and {x=rosh.x,y=rosh.y,r=540})
	})
end

function D.harpoon_escape(hero,pos,def,q,lat,walk,walk_time)
	local h=q.primary
	if not h or q.precaution_only or h.sh=="tracking" or h.self_host or h.infest or h.break_tether
		or q.tracking_soon or def.tethered or (h.t<TIER_HEAVY and not h.cc)
		or NPC.IsChannellingAbility(hero) then return false end
	local t,clock=def.gt,os.clock()
	if (D.harp_at and t>=D.harp_at and t-D.harp_at<0.12) or (last_escape_t>0 and clock-last_escape_t<0.20) then return false end
	local ab=NPC.GetItem(hero,"item_harpoon",false)
	if not ab or not can_cast_ab(ab,NPC.GetMana(hero),clock) then return false end
	local eta=q.min_tti or 0
	if h.landing and h.eta and q.count==1 then eta=math.max(eta,h.eta-t) end
	local field=h.sh=="zone" or h.trample or h.burn or h.flame or h.acid
	if not field and (eta<lat+0.12 or eta>1.8) then return false end
	local stuck=stall_streak.n>0 and clock-stall_streak.last_t<0.45
	if not stuck and walk and walk.safe and (walk_time or 99)+lat+0.08<=(eta>0 and eta or 0.62) then return false end
	D.harp_at=t
	local enemies=collect_enemies(hero,pos,false,t,true)
	local b=use("assets.dc_grapple").try(hero,pos,t,{
		driver=D,tag=DODGER_TAG,ms=def.ms,hull=def.hull,lat=lat,face=face_time,
		harpoon=ab,impact=eta>0 and eta or nil,enemies=enemies,
		rosh=def.manual_roshan or D.manual_roshan({manual_play=true},pos.x,pos.y,t)
	})
	if not b then return false end
	mark_sent(ab,clock)
	D.commit,D.pending,D.active,D.issued_step,D.state=nil,nil,true,true,"escape"
	D.last_reason="harpoon"
	D.last_preview={hx=pos.x,hy=pos.y,hz=pos.z,gx=b.x,gy=b.y,gz=pos.z,tag=D.last_reason,col=COL_ESC,t=clock}
	last_move_x,last_move_y=nil,nil
	return true
end

function D.force_escape(hero,pos,def,q,lat,walk,walk_time,field)
	local h=q.primary
	if not h or h.sh=="tracking" or h.self_host or h.infest or def.tethered
		or (h.t<TIER_HEAVY and not h.cc) or q.tracking_soon
		or (NPC.IsChannellingAbility(hero) and not field)
		or (Enum.ModifierState.MODIFIER_STATE_MUTED and NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_MUTED))
		or NPC.HasModifier(hero,"modifier_item_forcestaff_active")
		or NPC.HasModifier(hero,"modifier_item_force_staff_active") then return false end
	local t=os.clock()
	local staff=NPC.GetItem(hero,"item_force_staff",false)
	if not staff or (D.force_next and def.gt<D.force_next and def.gt>D.force_next-1.6)
		or (last_escape_t>0 and t-last_escape_t<0.20) or not can_cast_ab(staff,NPC.GetMana(hero),t)
		or (shared.item_buff_active and shared.item_buff_active(hero,staff)) then return false end
	local fx,fy=hero_forward(hero)
	if not fx then return false end
	local length=cookie_value(staff,"push_length",600)
	local flight=cookie_value(staff,"push_time",0.5)
	if length<100 or length>1800 or flight<0.05 or flight>1.5 then return false end
	local start=lat+math.max(0,Ability.GetCastPoint(staff,false) or 0)
	local eta=q.min_tti or 0
	if h.landing and h.eta and q.count==1 then eta=math.max(eta,h.eta-def.gt) end
	local dot=h.sh=="zone" or h.trample or h.burn or h.flame or h.acid
	if not dot and (eta<=start+0.035 or eta>1.35) then return false end
	local stuck=stall_streak.n>0 and t-stall_streak.last_t<0.45
	if not stuck and walk and walk.safe and (walk_time or 99)+lat+0.08<=(eta>0 and eta or flight) then return false end
	local x,y=pos.x+fx*length,pos.y+fy*length
	if not D.roshan_path(def,pos.x,pos.y,x,y) then return false end
	local traversable,clear=check_walkable(pos.x,pos.y,x,y,pos.z)
	if not traversable or not clear then return false end
	local function avoid(hz) return hz.sh~="tracking" end
	local arrival=def.gt+start+flight
	if not HAZ.landing_in_light(x,y,start+flight) then return false end
	local land=HAZ.query(x,y,arrival,avoid,24)
	if land.danger>0 or land.outside_safe then return false end
	local later=HAZ.query(x,y,arrival+0.24,avoid,24)
	if later.danger>0 or later.outside_safe then return false end
	local seg=HAZ.eval_segment(pos.x,pos.y,x,y,def.gt,length/flight,avoid,start)
	if seg.imminent_mid or seg.end_danger>0 or seg.outside_safe or seg.meteor_late or seg.wheel_hits then return false end
	if eta>0 and eta<2 then
		local fraction=math.min(1,(eta-start-0.035)/flight)
		if fraction<=0 then return false end
		local at=HAZ.query(pos.x+fx*length*fraction,pos.y+fy*length*fraction,def.gt+eta,avoid,15)
		if at.danger>0 or at.outside_safe then return false end
	end
	local enemies,blockers=collect_enemies(hero,pos,false,def.gt,true)
	if segment_bodyblocked(x-fx*22,y-fy*22,x,y,def.hull,blockers) then return false end
	local near=0
	for _,u in ipairs(enemies or {}) do
		if (x-u.x)^2+(y-u.y)^2<190^2 then near=near+1 end
	end
	if near>=3 then return false end
	local ok,sent=pcall(Ability.CastTarget,staff,hero,false,false,true,DODGER_TAG)
	if not ok or sent==false then return false end
	mark_sent(staff,t)
	D.force_next,D.cm_until=def.gt+math.max(0.9,start+flight+0.3),arrival+0.04
	D.commit,D.pending,D.active,D.issued_step,D.state=nil,nil,true,true,"escape"
	D.last_reason="force_staff"
	D.last_preview={hx=pos.x,hy=pos.y,hz=pos.z,gx=x,gy=y,gz=pos.z,tag=D.last_reason,col=COL_ESC,t=t}
	last_move_x,last_move_y=nil,nil
	if Log and Log.Write then Log.Write(string.format("[DC-Dodger] force_staff (%d,%d) -> (%.0f,%.0f) why=%s eta=%.0fms field=%s",
		math.floor(pos.x),math.floor(pos.y),x,y,tostring(h.label or h.sh),eta*1000,tostring(field==true))) end
	return true
end

function D.end_field(hero,ctx,q)
	if ctx and ctx.stop_field and ctx.stop_field(hero,"dc_selfplay",false) then
		local reported=D.last_reason=="stop_freezing_field"
		D.commit,D.pending,last_move_x,last_move_y=nil,nil,nil,nil
		D.state,D.last_reason,D.active="escape","stop_freezing_field",true
		if not reported and Log and Log.Write then Log.Write(string.format("[DC-Dodger] stop_freezing_field why=%s eta=%.0fms",
			tostring(q.primary and q.primary.label or (q.outside_safe and "spotlight" or "unknown")),(q.min_tti or 0)*1000)) end
		return true
	end
	return false
end

local function cm_evade(hero,pos,def,q,ctx,lat,walk,walk_time)
	local h=q.primary
	if not h or q.outside_safe or def.tethered or h.infest or h.self_host or h.break_tether
		or (h.t<TIER_HEAVY and not h.cc) or (NPC.IsChannellingAbility(hero) and not (ctx.cm_mode and ctx.cm_mode(hero)))
		or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_SILENCED) then return false end
	local tracking=h.sh=="tracking"
	local tti=q.min_tti
	if tracking then
		if h.dodgeable~=true or h.target_ent~=hero or tti>lat+0.20 then return false end
	else
		if h.landing and h.eta and q.count==1 then tti=math.max(tti,h.eta-def.gt) end
		local stuck=stall_streak.n>0 and os.clock()-stall_streak.last_t<0.45
			and (pos.x-stall_streak.x)^2+(pos.y-stall_streak.y)^2<55^2
		if tti<=0 and (h.sh=="zone" or h.trample or h.flame or h.burn) then tti=lat+0.39 end
		if tti>1.25 or (not stuck and walk and walk.safe and walk_time+lat+0.05<=tti) then return false end
	end
	local t=os.clock()
	if tti<=lat+0.025 or (last_escape_t>0 and t-last_escape_t<0.20) then return false end
	local ab=NPC.GetAbility(hero,"crystal_maiden_crystal_clone") or NPC.GetAbility(hero,"crystal_maiden_crystal_clone_dc")
	if not can_cast_ab(ab,NPC.GetMana(hero),t) or Ability.GetLevel(ab)<1 or Ability.IsHidden(ab)
		or not ctx.cm_enabled(ab) or D.ward_fatal(hero,ab) then return false end
	local length=cookie_value(ab,"hop_distance",275)
	local flight=cookie_value(ab,"hop_duration",0.30)
	local start=lat+math.max(0,Ability.GetCastPoint(ab,false) or 0)
	if start+0.025>=tti then return false end
	local function avoid(hz) return hz.sh~="tracking" end
	local best,rank
	local enemies,blockers=collect_enemies(hero,pos,false,def.gt,true)
	enemies=enemies or {}
	local flying,spawns,ax,ay=collect_wheels(def.gt,true)
	local pad=meteor(h) and 28 or 14
	local function check(ux,uy)
		local x,y=pos.x+ux*length,pos.y+uy*length
		local ok,clear=check_walkable(pos.x,pos.y,x,y,pos.z)
		if not ok or not clear or segment_bodyblocked(x-ux*24,y-uy*24,x,y,def.hull,blockers) then return end
		local arrival=def.gt+start+flight
		local land=HAZ.query(x,y,arrival,avoid,pad)
		if land.danger>0 or land.outside_safe then return end
		local path=HAZ.eval_segment(pos.x,pos.y,x,y,def.gt,length/flight,avoid,start)
		if path.imminent_mid or path.end_danger>0 or path.outside_safe or path.meteor_late then return end
		if not tracking then
			local f=math.min(1,(tti-start-0.035)/flight)
			if f<=0 then return end
			local hit=HAZ.query(pos.x+ux*length*f,pos.y+uy*length*f,def.gt+tti,avoid,pad)
			if hit.danger>0 or hit.outside_safe then return end
		end
		if not HAZ.landing_in_light(x,y,start+flight) then return end
		local after=HAZ.query(x,y,arrival+0.20,avoid,pad)
		if after.danger>0 or after.outside_safe then return end
		local score=dead_end_penalty(x,y,pos.z)
		if #flying>0 or #spawns>0 then
			if path.wheel_hits or (path.wheel_gap and path.wheel_gap<12) then return end
			local risk=wheel_future_risk(x,y,arrival,def.gt,def.hull,flying,spawns,ax,ay,pos.x,pos.y,start,0)
			if risk>=1800 then return end
			score=score-risk
		end
		if walk then score=score-math.sqrt((x-walk.x)^2+(y-walk.y)^2) end
		if h.x and h.y then score=score+math.min(850,math.sqrt((x-h.x)^2+(y-h.y)^2))*0.25 end
		for _,u in ipairs(enemies) do
			local d2=(x-u.x)^2+(y-u.y)^2
			if d2<320^2 then score=score-(320-math.sqrt(d2))*1.6 end
		end
		if not rank or score>rank then best,rank=Vector(x,y,pos.z),score end
	end
	for i=1,RAY_N do check(RAY_COS[i],RAY_SIN[i]) end
	if not best then return false end
	local hold=start+flight+0.03
	if not ctx.cm_escape(hero,ab,best,DODGER_TAG,hold,ctx.cm_enabled) then
		escape_sent[Entity.GetIndex(ab)]=t+0.12
		return false
	end
	mark_sent(ab,t)
	D.cm_until=def.gt+hold
	D.cm_probe={ab=ab,x=pos.x,y=pos.y,check=def.gt+start+0.12}
	D.commit,D.active,D.issued_step,D.state=nil,true,true,"escape"
	D.last_reason=tracking and "cm_clone_disjoint" or "cm_clone_dodge"
	if Log and Log.Write then Log.Write(string.format("[DC-Dodger] %s why=%s eta=%.0fms",D.last_reason,tostring(h.label or h.sh),tti*1000)) end
	last_move_x,last_move_y=nil,nil
	D.last_preview={hx=pos.x,hy=pos.y,hz=pos.z,gx=best.x,gy=best.y,gz=best.z,tag=D.last_reason,col=COL_ESC,t=t}
	return true
end

-- Leap is directional. Evaluate the actual forward landing independently
-- of the walking destination. A rejected order must leave walking available.
-- Interrupt a real cast only when a danger is about to connect. A stop
-- is followed by a fresh hazard query on the next frame, never a queued Leap.
function D.mirana_stop(hero,q,def)
	local h=q.primary
	local urgent=q.outside_safe or (h and not q.precaution_only and (q.danger or 0)>0
		and (q.min_tti or 99)<=0.95 and (q.has_cc or (q.max_tier or h.t or 0)>=TIER_HEAVY
			or h.bounce or h.wheel or h.hook or h.finale_center or h.whip
			or (h.dmax or 0)>=(Entity.GetHealth(hero) or 1)*0.25))
	if not urgent and NPC.IsChannellingAbility(hero) then urgent=HAZ.finale_channel_unsafe(hero,def.gt) end
	if not urgent or (D.mirana_stopped and def.gt>=D.mirana_stopped and def.gt-D.mirana_stopped<0.22) then return false end
	local cast=false
	for _,key in ipairs({"mirana_starfall_dc","mirana_starfall","mirana_arrow","mirana_arrow_dc","mirana_solar_flare","mirana_solar_flare_dc"}) do
		local a=NPC.GetAbility(hero,key)
		if a and Entity.IsAbility(a) and not Ability.IsHidden(a)
			and (Ability.IsInAbilityPhase(a) or (key:find("starfall",1,true) and NPC.IsChannellingAbility(hero)
				and (not Ability.IsChannelling or Ability.IsChannelling(a)))) then cast=true;break end
	end
	if not cast then return false end
	local player=Players.GetLocal()
	if not player or Player.PrepareUnitOrders(player,Enum.UnitOrder.DOTA_UNIT_ORDER_STOP,nil,Vector(0,0,0),nil,
		Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY,hero,false,false,false,true,DODGER_TAG)==false then return false end
	D.mirana_stopped,D.commit,D.pending,last_move_x,last_move_y=def.gt,nil,nil,nil,nil
	D.state,D.last_reason,D.active,D.issued_step="escape","stop_mirana",true,true
	return true
end

function D.mirana_escape(hero,pos,def,q,lat,walk,walk_time,allow)
	local h=q.primary
	if not allow or not h or q.precaution_only or h.sh=="tracking" or h.self_host or h.infest or def.tethered
		or q.tracking_soon or NPC.IsChannellingAbility(hero)
		or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_SILENCED)
		or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_ROOTED) then return false end
	local fx,fy=hero_forward(hero)
	if not fx then return false end
	local t=os.clock()
	if last_escape_t>0 and t-last_escape_t<0.20 then return false end
	local ab
	for _,key in ipairs({"mirana_leap_dc","mirana_leap"}) do
		local a=NPC.GetAbility(hero,key)
		if a and Entity.IsAbility(a) and not Ability.IsHidden(a) and Ability.GetLevel(a)>0
			and (not Ability.IsActivated or Ability.IsActivated(a)~=false) then ab=a;break end
	end
	if not ab or not allow(ab) or not can_cast_ab(ab,NPC.GetMana(hero),t) or D.ward_fatal(hero,ab) then return false end
	local start=lat+math.max(0,Ability.GetCastPoint(ab,false) or 0)
	local len=cookie_value(ab,"leap_distance",650)
	local speed=cookie_value(ab,"leap_speed",1300)
	local flight=len/speed
	if len<100 or len>1800 or flight<0.05 or flight>1.3 then return false end
	local eta=q.min_tti or 0
	if h.landing and h.eta and q.count==1 then eta=math.max(eta,h.eta-def.gt) end
	local dot=h.sh=="zone" or h.trample or h.burn or h.flame or h.acid
	if not dot and (eta<=start or eta>1.35) then return false end
	local stalled=stall_streak.n>0 and t-stall_streak.last_t<0.45
	if walk and walk.safe and not stalled and (walk_time or 99)+lat+0.10<(eta>0 and eta or flight) then return false end
	if D.last_mirana and def.gt>=D.last_mirana and def.gt-D.last_mirana<1.35
		and not (q.has_cc or (q.max_tier or 0)>=TIER_LETHAL) then return false end
	local x,y=pos.x+fx*len,pos.y+fy*len
	local arrival=def.gt+start+flight
	local function avoid(hz) return hz.sh~="tracking" end
	if not check_walkable(pos.x,pos.y,x,y,pos.z) or not HAZ.landing_in_light(x,y,start+flight)
		or (shared.blocked_at and shared.blocked_at(x,y,def.gt)) then return false end
	for _,dt in ipairs({0,0.24,0.45,math.max(0,eta-start-flight)}) do
		local land=HAZ.query(x,y,arrival+dt,avoid,24)
		if land.danger>0 or land.outside_safe then return false end
	end
	local saddle=NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_moonstrider_saddle")
		or NPC.HasModifier(hero,"modifier_dark_carnival_relic_moonstrider_saddle")
		or NPC.GetItem(hero,"item_dark_carnival_relic_moonstrider_saddle",true)
	if not saddle then
		local seg=HAZ.eval_segment(pos.x,pos.y,x,y,def.gt,speed,avoid,start)
		if seg.imminent_mid or seg.end_danger>0 or seg.outside_safe or seg.meteor_late or seg.wheel_hits then return false end
		if eta>0 and eta<start+flight then
			local f=math.max(0,(eta-start-0.035)/flight)
			local at=HAZ.query(pos.x+fx*len*f,pos.y+fy*len*f,def.gt+eta,avoid,15)
			if at.danger>0 or at.outside_safe then return false end
		end
	end
	local enemies,blocks=collect_enemies(hero,pos,false,def.gt,true)
	if segment_bodyblocked(x-fx*22,y-fy*22,x,y,def.hull,blocks) then return false end
	local near=0
	for _,u in ipairs(enemies or {}) do
		local d2=(x-u.x)^2+(y-u.y)^2
		if d2<155^2 or (u.big and d2<315^2) then return false end
		if d2<340^2 then near=near+1 end
	end
	if near>=3 then return false end
	local sent
	if (Ability.GetBehavior(ab,false) or 0) & 16 ~=0 then
		sent=Ability.CastPosition(ab,Vector(x,y,pos.z),false,false,true,DODGER_TAG)
	else sent=Ability.CastNoTarget(ab,false,false,true,DODGER_TAG) end
	if sent==false then return false end
	mark_sent(ab,t)
	D.cm_until,D.cm_probe=arrival+0.035,nil
	D.commit,D.pending,D.active,D.issued_step,D.state=nil,nil,true,true,"escape"
	D.last_reason,D.last_mirana="mirana_leap",def.gt
	D.last_preview={hx=pos.x,hy=pos.y,hz=pos.z,gx=x,gy=y,gz=pos.z,tag=D.last_reason,col=COL_ESC,t=t}
	last_move_x,last_move_y=nil,nil
	if Log and Log.Write then Log.Write(string.format("[DC-Dodger] mirana_leap why=%s eta=%.0fms saddle=%s",h.label or h.sh,eta*1000,tostring(not not saddle))) end
	return true
end

local forward_escapes = {
	{"item_dc_force_boots","push_length"}, {"item_force_boots","push_length"},
}

-- An arriving command needs a network round trip, cast point, a render
-- sample and a small server/input allowance. Keep the deadline bounded
-- even when a paused frame or an invalid latency sample is reported.
function D.cyclone_window(ab,ally)
	local frame=1/30
	if GlobalVars and GlobalVars.GetAbsFrameTime then
		local ok,dt=pcall(GlobalVars.GetAbsFrameTime)
		if ok and type(dt)=="number" and dt>0 then frame=math.min(0.10,dt) end
	end
	local cp=ab and Ability.GetCastPoint(ab,false) or 0
	if ally then return math.max(0.12,math.min(0.35,auto_latency()+math.max(0,cp)+frame+0.055)) end
	return math.max(0.235,math.min(0.35,auto_latency()+math.max(0,cp)+2*frame+0.135))
end

local function cyclone_self(hero,def,ab,eta)
	local gt,t=def.gt,os.clock()
	if not ab or (last_escape_t>0 and t-last_escape_t<0.20)
		or (shared.ally_cyclone_until and gt<shared.ally_cyclone_until)
		or (shared.cyclone_until and gt<shared.cyclone_until)
		or not can_cast_ab(ab,NPC.GetMana(hero) or 0,t)
		or (Ability.IsHidden and Ability.IsHidden(ab))
		or (Ability.IsActivated and not Ability.IsActivated(ab))
		or (Enum.ModifierState.MODIFIER_STATE_MUTED and NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_MUTED))
		or (shared.item_buff_active and shared.item_buff_active(hero,ab))
		or (eta and eta>D.cyclone_window(ab))
		or NPC.HasModifier(hero,"modifier_eul_cyclone")
		or NPC.HasModifier(hero,"modifier_wind_waker_cyclone") then return false end
	-- A swap may leave a named item in the backpack between updates.
	local active=false
	for i=0,5 do if NPC.GetItemByIndex(hero,i)==ab then active=true;break end end
	if not active then return false end
	D.cyclone_attempted=true
	local ok,accepted=pcall(Ability.CastTarget,ab,hero,false,false,true,DODGER_TAG)
	if not ok or accepted==false then return false end
	mark_sent(ab,t)
	D.cyclone_until,shared.cyclone_until=gt+0.15,gt+0.15
	D.lift={at=gt,hero=hero,item=ab}
	D.commit,D.last_escape_step,D.volley_path=nil,nil,nil
	last_move_x,last_move_y=nil,nil
	D.issued_step=true
	return true
end

function D.wheel_lift(hero,p,def,q,walk)
	if not q.wheel_count or q.wheel_count<1 then return false end
	local gt,hull=def.gt,def.hull
	local eta=HAZ.wheel_impact(p.x,p.y,gt,hull,0,0,0.35)
	if not eta then return false end
	if walk and not walk.hold then
		-- An unsafe route may merely graze the buffer or intersect a later
		-- row. Re-evaluate the actual first contact along the chosen step.
		local dx,dy=walk.x-p.x,walk.y-p.y
		local len=math.sqrt(dx*dx+dy*dy)
		if len>1 then
			local ux,uy=dx/len,dy/len
			local delay=face_time(hero,walk.x,walk.y,p.z or 0)+WHEEL_ORDER.lag
			if NPC.IsRunning(hero) then
				local fx,fy=hero_forward(hero)
				if fx and fx*ux+fy*uy>0.98 then delay=0 end
			end
			local ms=math.max(1,def.ms)
			eta=HAZ.wheel_impact(p.x,p.y,gt,hull,ux*ms,uy*ms,0.35,delay,len/ms)
			if not eta then return false end
		end
	end
	-- Preserve Wind Waker for an ally when the cheaper item can save us.
	local name
	if cyclone_self(hero,def,NPC.GetItem(hero,"item_cyclone",false),eta) then name="Eul"
	elseif cyclone_self(hero,def,NPC.GetItem(hero,"item_wind_waker",false),eta) then name="WindWaker"
	else return false end
	D.state,D.last_reason,D.active="escape",name,true
	D.last_preview={hx=p.x,hy=p.y,hz=p.z,tag="ESCAPE: "..name,col=COL_ESC,t=os.clock()}
	if Log and Log.Write then
		Log.Write(string.format("[DC-Dodger] %s self wheel t=%.2f contact=%.0fms",name,gt,eta*1000))
	end
	return true
end

-- Last-Millisecond Defensive Escape (when walking out is impossible or hero is rooted/boxed in)
-- Astral Step travels at least the minimum even if the click was closer.
-- Test the actual endpoint at cast time, including the turn and network delay.
function D.astral_landing(hero,ab,from,to,def,tti)
	local st=Enum.ModifierState
	if def.tethered or (st.MODIFIER_STATE_ROOTED and NPC.HasState(hero,st.MODIFIER_STATE_ROOTED))
		or (st.MODIFIER_STATE_SILENCED and NPC.HasState(hero,st.MODIFIER_STATE_SILENCED))
		or (Ability.IsActivated and not Ability.IsActivated(ab)) or Ability.IsHidden(ab) then return end
	if Ability.GetCurrentCharges then
		local ok,n=pcall(Ability.GetCurrentCharges,ab)
		if ok and n==0 then return end
	end
	local dx,dy=to.x-from.x,to.y-from.y
	local len=math.sqrt(dx*dx+dy*dy)
	local lo=cookie_value(ab,"min_travel_distance",200)
	local range=Ability.GetCastRange(ab) or 0
	local hi=cookie_value(ab,"max_travel_distance",range>0 and range or 800)
	if range>0 then hi=math.min(hi,range+(NPC.GetCastRangeBonus(hero) or 0)) end
	if len<1 or math.max(lo,len)>hi then return end
	local scale=math.max(lo,len)/len
	local x,y,z=from.x+dx*scale,from.y+dy*scale,from.z or 0
	local delay=(Ability.GetCastPoint(ab,false) or 0.2)+face_time(hero,x,y,z)+auto_latency()
	if tti>0 and delay>=tti then return end
	if not D.roshan_path(def,from.x,from.y,x,y) or not check_walkable(from.x,from.y,x,y,z) then return end
	local land=HAZ.eval_segment(x,y,x,y,def.gt+delay,def.ms,nil,0,{hull=def.hull,forecast_hold=0.55})
	if land.end_danger==0 and not (land.outside_safe or land.imminent_mid or land.guarded or land.other_hit or land.wheel_hits) then
		return Vector(x,y,z)
	end
end

local function try_defensive_escape(hero, hpos, def, q, best_pt, items_allowed)
	if q.precaution_only and not q.outside_safe then return false end
	local t = os.clock()
	if last_escape_t > 0 and t - last_escape_t < 0.20 then return false, nil end
	local mana = NPC.GetMana(hero) or 0
	local pri = q.primary
	local tti = q.min_tti or 0
	if pri and pri.landing and pri.eta then tti = math.max(tti, pri.eta - def.gt) end

	-- Only count accepted orders. A rejected ability must not swallow a dodge tick.
	local function cast(ab, fn, target)
		if not can_cast_ab(ab,mana,t) or D.ward_fatal(hero,ab) then return false end
		if shared.item_buff_active and shared.item_buff_active(hero,ab) then return false end
		local ok, result
		if target then
			ok, result = pcall(fn,ab,target,false,false,true,DODGER_TAG)
		else
			ok, result = pcall(fn,ab,false,false,true,DODGER_TAG)
		end
		if not ok or result == false then return false end
		mark_sent(ab,t)
		return true
	end

	-- Never fire a forward-only jump based on a point behind the hero.
    -- With no walkable gap, cross the incoming row in a single blink.
    -- Validate the landing against the other wheels and spotlight too.
    if items_allowed and not (def.tethered or q.outside_safe or q.tracking_soon)
        and pri and pri.wheel and pri.ux and pri.uy and not pri.predicted
        and not (best_pt and best_pt.safe) and tti<=0.35 then
        for _,name in ipairs({"item_blink","item_arcane_blink","item_swift_blink","item_overwhelming_blink"}) do
            local ab=NPC.GetItem(hero,name,false)
            if can_cast_ab(ab,mana,t) then
                local limit=(Ability.GetCastRange(ab) or 0)-20
                local lanes,spawns=collect_wheels(def.gt,true)
                local first=math.max(420,tti*(pri.spd or 865)+def.hull+(pri.w or 70)+175)
                for _,d in ipairs({first,first+260,first+500}) do
                    if d>limit then break end
                    local x,y=hpos.x-pri.ux*d,hpos.y-pri.uy*d
                    if D.roshan_path(def,hpos.x,hpos.y,x,y) and check_walkable(hpos.x,hpos.y,x,y,hpos.z) then
                        local s=HAZ.eval_segment(x,y,x,y,def.gt,def.ms,nil,0,{look=WHEEL_HORIZON})
                        if s.end_danger==0 and not (s.outside_safe or s.imminent_mid or s.other_hit or s.guarded or s.wheel_now or s.wheel_direct)
                            and wheel_future_risk(x,y,def.gt,def.gt,def.hull,lanes,spawns)<100
                            and cast(ab,Ability.CastPosition,Vector(x,y,hpos.z)) then
                            if shared.note_blink then shared.note_blink(hero,{x=x,y=y}) end
                            return true,"Blink"
                        end
                    end
                end
            end
        end
    end
	if best_pt and not q.tracking_soon and tti <= 0.38 then
		local x,y = best_pt.x,best_pt.y
		local dist = math.sqrt((x-hpos.x)^2+(y-hpos.y)^2)
		local landing = HAZ.eval_segment(x,y,x,y,def.gt,def.ms)
		if dist >= 100 and not landing.outside_safe and landing.end_danger == 0 and not landing.imminent_mid then
			local pos = Vector(x,y,best_pt.z)
			for _,nm in ipairs({"item_blink","item_arcane_blink","item_swift_blink","item_overwhelming_blink",
				"void_spirit_astral_step","void_spirit_astral_step_dc","morphling_waveform","morphling_waveform_dc",
				"faceless_void_time_walk","faceless_void_time_walk_dc"}) do
				local item = nm:sub(1,5) == "item_"
				local ab
				if item then if items_allowed then ab = NPC.GetItem(hero,nm,false) end else ab = NPC.GetAbility(hero,nm) end
				if ab and Entity.IsAbility(ab) then
					local dest
					if nm=="void_spirit_astral_step" or nm=="void_spirit_astral_step_dc" then
						dest=D.astral_landing(hero,ab,hpos,pos,def,tti)
					elseif (Ability.GetCastRange(ab) or 0)>=dist then
						dest=pos
					end
					if dest and cast(ab,Ability.CastPosition,dest) then
						if item and shared.note_blink then shared.note_blink(hero,dest) end
						return true,item and "Blink" or nm
					end
				end
			end
		end
		local fx,fy = hero_forward(hero)
		if fx and dist > 0 and (fx*(x-hpos.x)+fy*(y-hpos.y)) > 0.90*dist then
			for i=1,#forward_escapes do
				local name,key = table.unpack(forward_escapes[i])
				local ab
				if items_allowed then ab = NPC.GetItem(hero,name,false) end
				if can_cast_ab(ab,mana,t) then
					local ok,d = pcall(Ability.GetLevelSpecialValueFor,ab,key)
					if ok and type(d) == "number" and d > 0 then
						local lx,ly = hpos.x+fx*d,hpos.y+fy*d
						local clear = check_walkable(hpos.x,hpos.y,lx,ly,hpos.z or 0)
						local land = HAZ.eval_segment(lx,ly,lx,ly,def.gt,def.ms)
						if clear and D.roshan_path(def,hpos.x,hpos.y,lx,ly) and land.end_danger == 0 and not land.outside_safe and not land.imminent_mid
							and cast(ab,Ability.CastNoTarget) then return true,name end
					end
				end
			end
		end
	end
	if tti <= 0.11 and items_allowed and cast(NPC.GetItem(hero,"item_manta",false),Ability.CastNoTarget) then
		return true,"Manta"
	end
	if tti <= 0.18 then
		for _,name in ipairs({"void_spirit_dissimilate","void_spirit_dissimilate_dc"}) do
			if cast(NPC.GetAbility(hero,name),Ability.CastNoTarget) then return true,name end
		end
		if items_allowed and cast(NPC.GetItem(hero,"item_book_of_shadows",false),Ability.CastTarget,hero) then return true,"BookShadows" end
		-- Wheel forecasts and ground effects have their own physical deadline.
		if items_allowed and not (pri and (pri.wheel or pri.wheel_warning))
			and cyclone_self(hero,def,NPC.GetItem(hero,"item_wind_waker",false)) then return true,"WindWaker" end
		if pri and pri.dt == "magic" and not pri.bkb and (q.max_tier >= TIER_LETHAL or q.has_cc or def.hp_frac < 0.55)
			and items_allowed and cast(NPC.GetItem(hero,"item_black_king_bar",false),Ability.CastNoTarget) then return true,"BKB" end
		if pri and pri.dt == "phys" and not pri.cc and (q.max_tier >= TIER_LETHAL or def.hp_frac < 0.50)
			and items_allowed and cast(NPC.GetItem(hero,"item_ghost",false),Ability.CastNoTarget) then return true,"Ghost" end
	end
	return false, nil
end

local function humanizer_ready(t)
	if not Humanizer then return true end
	-- Never deadlock if Humanizer reports 0 persistently: cap defer at 0.12s
	if last_move_defer_t > 0 and (t - last_move_defer_t) >= 0.12 then
		return true
	end
	if Humanizer.OrdersCanBeCastedThisTick then
		local ok, n = pcall(Humanizer.OrdersCanBeCastedThisTick)
		if ok and type(n) == "number" and n <= 0 then return false end
	end
	if Humanizer.IsSafeToCastOrder then
		local ok, safe = pcall(Humanizer.IsSafeToCastOrder)
		if ok and safe == false then return false end
	end
	return true
end

-- Rate-limited dodge move order (NEVER spam at 60-144Hz when stationary -> avoids Umbrella Humanizer spam-filter drops!)
-- An accepted order can get lost between two heavy hits. A real hop
-- either starts its cooldown, enters cast phase or displaces the hero.
function D.clone_failed(t,x,y)
	local p=D.cm_probe
	if not p or t<p.check or (x-p.x)^2+(y-p.y)^2>24^2 then return false end
	if not Entity.IsAbility(p.ab) then return true end
	return (Ability.GetCooldown(p.ab) or 0)<=0 and not Ability.IsInAbilityPhase(p.ab)
end

-- Don't let a combat order step back through the edge just crossed.
-- This guard never takes precedence over a fresh danger or a safe zone.
function D.edge_window(p,t)
	local e=D.edge
	if not e then return false end
	if t<e.at or t>=e.until_t then D.edge=nil;return false end
	if e.wheel then return D.wheel_pressure(p,t) end
	if e.chain then
		local h=e.chain
		if math.abs((p.x-h.x)*h.uy-(p.y-h.y)*h.ux)>=e.pad or (p.x-e.tx)^2+(p.y-e.ty)^2<=28^2 then
			D.edge=nil
			return false
		end
		return true
	end
	if e.ravage then
		-- The cast object is refreshed each scan. Key the handoff on the cast,
		-- and release it immediately if interrupted or replaced by live arms.
		for _,h in ipairs(HAZ.active_list()) do
			if h.ravage and h.sh=="circle" and h.id==e.ravage and h.cast_start==e.cast then
				return (p.x-h.x)^2+(p.y-h.y)^2<=e.pad^2
			end
		end
		D.edge=nil
		return false
	end
	if e.sx and (p.x-e.sx)^2+(p.y-e.sy)^2>=e.step^2 then
		D.edge=nil
		return false
	end
	return (p.x-e.x)^2+(p.y-e.y)^2<=e.pad^2
end

function D.note_escape(h,def,hx,hy)
	if not h then return end
	local t=def.gt
	if h.ravage and h.sh=="circle" and h.t0 and h.t0>t then
		D.edge={at=t,until_t=h.t0,ravage=h.id,cast=h.cast_start,pad=h.r+(def.hull or 24)+245}
	elseif meteor(h) and h.r and h.t_hit and h.t_hit>t then
		-- Keep only a return-path guard after the marker vanishes. Ranged
		-- attacks from safe ground need not wait for the landing animation.
		D.meteor_exit={h=h,at=t,hero=def.hero}
	elseif h.wheel then
		D.edge={at=t,until_t=t+0.40,wheel=true}
	elseif (h.trample or (h.pulverize and not h.precaution)) and h.x and h.y and hx and hy then
		-- A channel can disappear one frame before the moving aura appears.
		-- Let the accepted escape order start moving before another windup.
		local pad=math.min(395,(h.r or 330)+(def.hull or 24)+36)
		if (hx-h.x)^2+(hy-h.y)^2<=pad^2 then
			D.edge={at=t,until_t=t+0.32,x=h.x,y=h.y,pad=pad,sx=hx,sy=hy,step=94}
		end
	elseif h.landing and h.x and h.y and h.r and (h.cc or (h.t or 0)>=TIER_HEAVY) then
		local impact=h.eta or h.t_hit
		if impact and impact>t-0.05 then
			D.edge={at=t,until_t=math.min(t+0.61,impact+0.09),x=h.x,y=h.y,pad=h.r+(def.hull or 24)+110}
		end
	end
end

-- Compare the current offset to the moving ring at the end of the next
-- turn. A recenter has no projectile ETA, even while darkness is dealing damage.
function D.light_lag(sz,x,y,speed,outside)
	if not (sz and sz.x and sz.y) then return false end
	local dx,dy=sz.x-x,sz.y-y
	local d=math.sqrt(dx*dx+dy*dy)
	local margin=math.max(80,(sz.r or 305)-65)
	if d<40 then return false end
	local away=(dx*(sz.vx or 0)+dy*(sz.vy or 0))/d
	local excess=d-margin
	if outside then return excess>math.max(90,0.42*(speed-away)) end
	return away>0 and speed-away<65 and excess+0.38*away>0
end

function D.try_shukuchi(hero,pt,hx,hy,def,q,ctx)
	if not (ctx and ctx.items and ctx.shukuchi and pt and def and q and hx and hy)
		or q.precaution_only or def.tethered or (def.ms or 550)>=530 or NPC.IsStunned(hero) then return false end
	local light=D.light_lag(q.safe_zone,hx,hy,def.ms,q.outside_safe)
	if not light and (not q.primary or (q.danger or 0)<=0 or (q.max_tier<TIER_HEAVY and not q.has_cc)) then return false end
	local state=Enum.ModifierState
	if state.MODIFIER_STATE_ROOTED and NPC.HasState(hero,state.MODIFIER_STATE_ROOTED) then return false end
	if NPC.IsChannellingAbility(hero) and not (ctx.cm_mode and ctx.cm_mode(hero)) then return false end
	local distance=math.sqrt((pt.x-hx)^2+(pt.y-hy)^2)
	local left=light and 0.28 or q.min_tti or 0
	local blocked=light or (q.primary and q.primary.wheel and (pt.safe==false or (def.ms<=310 and distance>140))) or stall_streak.n>0 and os.clock()-stall_streak.last_t<0.44
	if not blocked and q.primary.landing=="frog" and distance>=120 and left<=1.8 then
		local _,_,close=collect_enemies(hero,Entity.GetAbsOrigin(hero),false,def.gt,true)
		blocked=(close or 0)>=2
	end
	if distance<85 or left>(blocked and 1.8 or 1.10) or (left<=0 and distance<160) then return false end
	if not blocked and left>0 and distance/math.max(1,def.ms)+face_time(hero,pt.x,pt.y,pt.z or 0)+WHEEL_ORDER.lag+0.12<left then return false end
	if not ctx.shukuchi(hero,DODGER_TAG,false) then return false end
	if Log and Log.Write then
		Log.Write(string.format("[DC-Dodger] SHUKUCHI t=%.2f d=%.0f v=%.0f why=%s",def.gt,distance,def.ms,light and "spotlight" or q.primary.label or "?"))
	end
	return true
end

local function issue_dodge_move(hero, pt, hx, hy, why, hold, def, filter_fn, forecast, ctx)
	if def and def.manual_roshan and (hold or not D.roshan_path(def,hx,hy,pt.x,pt.y)) then
		D.commit,D.last_preview=nil,nil
		return false
	end
	if not hold and forecast and def and forecast.primary and not (forecast.primary.pulverize or forecast.primary.trample) then D.note_escape(forecast.primary,def) end
	if forecast and forecast.primary and forecast.primary.chain_frost then HAZ.chain_hold=def.gt end
	if ctx and ctx.exit_shot and ctx.exit_shot(hero,def.gt,"dc_selfplay") then
		last_move_x,last_move_y=nil,nil
		return true
	end
	local player = Players and Players.GetLocal and Players.GetLocal() or nil
	if not player then return false end
	if not hold and D.try_shukuchi(hero,pt,hx,hy,def,forecast,ctx) then
		last_move_x,last_move_y=nil,nil
	end
	local t = os.clock()
	local dt = t - last_move_t
	-- A stop must interrupt an old chase, and a new escape must interrupt a stop.
	local same_kind = last_hold == (hold == true)
	local running = NPC.IsRunning and NPC.IsRunning(hero) == true
	if last_move_x and same_kind then
		local dx, dy = pt.x - last_move_x, pt.y - last_move_y
		if dx * dx + dy * dy < 18 * 18 then
			-- Give one lost move a retry before the 220 ms stall pivot. A hero
			-- already at the destination or still turning needs no new order.
			local retry=not running and not hold and D.commit and D.commit.sent
				and not D.commit.retried and t>=D.commit.stall_t+0.14
				and (pt.x-hx)^2+(pt.y-hy)^2>32^2
			if dt < (running and 0.75 or 0.30) and not retry then return true end
		elseif dt < 0.095 then
			-- A fresh safe solution may supersede a now-dangerous order, even during
			-- the short dedup window. Recheck the last SENT route, not the new plan.
			if hold or not pt.safe then return true end
			local turn = face_time(hero, last_move_x, last_move_y, pt.z or 0)
			local old = HAZ.eval_segment(hx,hy,last_move_x,last_move_y,def.gt,def.ms,filter_fn,turn,WHEEL_ORDER)
			if not old.outside_safe and not old.imminent_mid and old.end_danger == 0 then return true end
		end
	end
	-- 3) Respect Humanizer per-tick order budget so our dodge order is NEVER dropped by spam filter
	if not humanizer_ready(t) then
		if last_move_defer_t == 0 then last_move_defer_t = t end
		return true
	end
	last_move_defer_t = 0
	local kind = hold and Enum.UnitOrder.DOTA_UNIT_ORDER_HOLD_POSITION or ORDER_MOVE
	local dest = hold and Vector(0,0,0) or Vector(pt.x, pt.y, pt.z or 0)
	local ok, err = pcall(Player.PrepareUnitOrders, player, kind, nil, dest, nil, ISSUER, hero, false, false, false, true, DODGER_TAG)
	if not ok or err == false then
		if Log and Log.Write then Log.Write("[DC-Dodger] PrepareUnitOrders ERR: " .. tostring(err)) end
		return false
	end
	local hz=forecast and forecast.primary
	if D.edge and D.edge.chain then D.edge=nil end
	if not hold and def and hz and hz.chain_frost and hz.sh=="capsule" and hz.ux and hz.uy then
		local pad=(hz.w or 75)+def.hull+48
		D.edge={at=def.gt,until_t=def.gt+0.32,chain=hz,pad=pad,tx=pt.x,ty=pt.y}
		if hz.layer=="cast" then
			D.chain_exit={at=def.gt,until_t=def.gt+0.68,h=hz,hero=hero,pad=pad}
		end
	end
	if not hold and def and hz and (hz.pulverize or hz.trample) then
		D.note_escape(hz,def,hx,hy)
	end
	if not hold and def and D.lane_volley(hz) then
		D.watch_volley(hz,def.gt,hx,hy,pt.x,pt.y,face_time(hero,pt.x,pt.y,pt.z or 0),WHEEL_ORDER.lag or 0.08)
	else D.volley_path=nil end
	if not hold and D.commit then
		if D.commit.sent then D.commit.retried=true end
		D.commit.sent=true
		D.commit.wheel_sent=def and hz and hz.wheel and def.gt or nil
	elseif hold and D.commit then
		D.commit.wheel_sent=nil
	end
	-- Only an accepted move can own the next few frames. A hold, another
	-- threat, a suppressed retry or a rejected order cannot renew this.
	if not hold and def and hz and (hz.cog_speed or hz.unicycle) then
		D.last_escape_step={hero=hero,at=def.gt,label="cog_unicycle",x=pt.x,y=pt.y}
	else D.last_escape_step=nil end
	D.issued_step = true
	last_hold = hold == true
	last_move_t = t
	last_move_x, last_move_y = pt.x, pt.y
	if Log and Log.Write and (t - last_move_log_t >= 0.30) then
		last_move_log_t = t
		local d = (hx and hy) and math.sqrt((pt.x - hx) ^ 2 + (pt.y - hy) ^ 2) or 0
		local extra=""
		local h=forecast and forecast.primary
		if def and def.manual_roshan then
			local r=def.manual_roshan
			extra=string.format(" manual=1 roshan=(%.0f,%.0f) gap=%.0f->%.0f",r.x,r.y,
				math.sqrt((hx-r.x)^2+(hy-r.y)^2),math.sqrt((pt.x-r.x)^2+(pt.y-r.y)^2))
		elseif h and (h.cog_speed or h.unicycle) then
			extra=string.format(" source=%s origin=(%.0f,%.0f) v=(%.0f,%.0f) width=%.0f path=%s",
				h.unicycle and "rider" or h.static_beam and "guide" or "released",h.x,h.y,
				h.vx or h.ux*h.cog_speed,h.vy or h.uy*h.cog_speed,h.w or h.r or 225,pt.safe and "clear" or "partial")
		elseif h and (h.trample or h.pulverize or h.kick) and def and hx and hy then
			extra=string.format(" src=(%.0f,%.0f) v=(%.0f,%.0f) r=%.0f path=%s",
				h.x,h.y,h.vx or 0,h.vy or 0,h.r or 0,pt.primal_step and "gap" or (pt.safe and "clear" or "partial"))
		elseif h and (h.landing=="smash" or h.landing=="frog") and def and hx and hy then
			local turn=face_time(hero,pt.x,pt.y,pt.z or 0)
			local fx,fy=hero_forward(hero)
			local dot=running and fx and fy and d>0 and (fx*(pt.x-hx)+fy*(pt.y-hy))/d or nil
			local gap=HAZ.escape.impact_gap(h,hx,hy,pt.x-hx,pt.y-hy,def.gt,turn,d/math.max(1,def.ms),def.hull,WHEEL_ORDER.lag,dot)
			extra=string.format(" center=(%.0f,%.0f) r=%.0f gap=%s turn=%.0fms v=%.0f",
				h.x,h.y,h.r or 0,gap and string.format("%.0f",gap) or "?",turn*1000,def.ms)
		elseif D.lane_volley(h) and def and hx and hy then
			extra=string.format(" src=(%.0f,%.0f) dir=(%.2f,%.2f) safe=%d v=%.0f",
				h.x or 0,h.y or 0,h.fx or h.ux or 0,h.fy or h.uy or 0,pt.safe and 1 or 0,def.ms)
		elseif h and h.wheel and def and hx and hy then
			local a=face_time(hero,pt.x,pt.y,pt.z or 0)
			local segment=HAZ.eval_segment(hx,hy,pt.x,pt.y,def.gt,def.ms,filter_fn,a,
				{transit=pt.waypoint,lag=WHEEL_ORDER.lag,other_ms=def.other_ms})
			local elapsed=h.vx and math.max(0,def.gt-h.t0) or 0
			extra=string.format(" path=%s%s gap=%s hits=%d v=%.0f turn=%.0fms src=(%.0f,%.0f) vel=(%.0f,%.0f)",
				pt.waypoint and "turn" or pt.second and "next" or "direct",pt.safe and "" or "?",
				segment.wheel_gap and string.format("%.0f",segment.wheel_gap) or "clear",
				segment.wheel_hits or 0,def.ms,a*1000,(h.x or 0)+(h.vx or 0)*elapsed,
				(h.y or 0)+(h.vy or 0)*elapsed,h.vx or 0,h.vy or 0)
		end
		Log.Write(string.format("[DC-Dodger] STEP (%.0f,%.0f)->(%.0f,%.0f) d=%.0f run=%s why=%s t=%.2f eta=%.0fms%s",
			hx or 0, hy or 0, pt.x, pt.y, d, running and "1" or "0", tostring(why or ""), gt_now(), forecast and forecast.min_tti and forecast.min_tti<99 and forecast.min_tti*1000 or -1,extra))
	end
	return true
end

-- Count active barrage projectiles near hero (e.g. Bubble Cannon / Flamethrower streams) so 2+ overlapping shots escalate!
local function count_nearby_barrage(hx, hy)
	local n = 0
	local list = HAZ.active_list()
	for i = 1, #list do
		local h = list[i]
		if h.barrage and h.x and h.y then
			local dx, dy = h.x - hx, h.y - hy
			if dx * dx + dy * dy <= 850 * 850 then
				n = n + 1
				if n >= 4 then return 4 end
			end
		end
	end
	return n
end

function D.wheel_pressure(pos,t)
	for _,h in ipairs(HAZ.active_list()) do
		if h.wheel and h.x and h.y and (not h.t_exp or t<h.t_exp) then
			local dt=math.max(0,t-(h.t0 or t))
			local dx,dy=h.x+(h.vx or 0)*dt-pos.x,h.y+(h.vy or 0)*dt-pos.y
			local vx,vy=h.vx or 0,h.vy or 0
			local speed2=vx*vx+vy*vy
			if speed2>0 then
				local left=h.dist and h.dist/(h.spd or math.sqrt(speed2))-dt or 1.25
				if left>=0 then
					local lead=math.min(1.25,left,math.max(0,-(dx*vx+dy*vy)/speed2))
					dx,dy=dx+vx*lead,dy+vy*lead
					if dx*dx+dy*dy<=440^2 then return true end
				end
			elseif dx*dx+dy*dy<=880^2 then return true end
		end
	end
	return false
end

-- A breakout must be safe over the entire segment, even when starting
-- in a warning. A redirected endpoint may be behind another creep.
function D.cm_exit_path(hero,p,land,delay)
	if D.active or D.pending or #HAZ.safe_zones()>0 then return false end
	local t=gt_now()
	if not land then
		local here=HAZ.query(p.x,p.y,t,nil,30)
		return here.danger<=0 and not here.outside_safe and HAZ.query(p.x,p.y,t+delay,nil,30).danger<=0
	end
	local ok,line=check_walkable(p.x,p.y,land.x,land.y,p.z)
	if not (ok and line) then return false end
	local length=math.sqrt((p.x-land.x)^2+(p.y-land.y)^2)
	local turn=face_time(hero,land.x,land.y,p.z)+WHEEL_ORDER.lag
	local function avoid(hz) return hz.sh~="tracking" end
	local seg=HAZ.eval_segment(p.x,p.y,land.x,land.y,t,length/math.max(0.06,delay),avoid,turn)
	if seg.imminent_mid or seg.end_danger>0 or seg.guarded or seg.outside_safe or seg.other_hit then return false end
	local arrival=t+delay+turn
	for _,at in ipairs({arrival,arrival+0.22}) do
		local c=HAZ.query(land.x,land.y,at,avoid,24)
		if c.danger>0 or c.outside_safe then return false end
	end
	return true
end

function D.breakout_clear(hero,dest,ctx)
	local enabled,mobile=check_context(hero,ctx)
	if not enabled or not mobile then return false end
	local p,def=Entity.GetAbsOrigin(hero),hero_defenses(hero)
	local barrage=count_nearby_barrage(p.x,p.y)
	local function filter(h,tti)
		return h.sh~="tracking" and should_dodge(h,tti,def,ctx and ctx.diff or 3,false,barrage)
	end
	local seg=HAZ.eval_segment(p.x,p.y,dest.x,dest.y,def.gt,def.ms,filter,
		face_time(hero,dest.x,dest.y,p.z),WHEEL_ORDER)
	return seg.end_danger==0 and not (seg.imminent_mid or seg.wheel_hits or seg.bounce
		or seg.guarded or seg.outside_safe or seg.other_hit)
end

-- Destination Safety Gate called by `selfplay/05_orders.lua` when native v4 is active!
-- Prevents SelfPlay from walking straight back into an active hazard/projectile right after a dodge,
-- Veto sealed paths through pending landings or moving wheels while already safe.
-- Returns: action ("allow" | "redirect" | "block"), new_pos (Vector?)
-- Hold an already issued short sidestep only while the original request is
-- still compatible and the remaining segment is clear on this tick.
function D.keep_sidestep(prev,hero,p,dest_x,dest_y,def,blockers,filter)
	if not (prev and prev.pos and prev.start) then return false end
	local age=def.gt-prev.at
	if age<0 or age>=0.33 or (age>=0.15 and not NPC.IsRunning(hero)) then return false end
	local a,b=prev.pos,prev.start
	local dx,dy=a.x-p.x,a.y-p.y
	local len2=dx*dx+dy*dy
	if len2<68^2 or len2>390^2 or dx*(a.x-b.x)+dy*(a.y-b.y)<=0 then return false end
	if age>=0.23 and (b.x-p.x)^2+(b.y-p.y)^2<23^2 then return false end
	if not prev.target and prev.requested then
		local x,y=prev.requested.x-p.x,prev.requested.y-p.y
		local nx,ny=dest_x-p.x,dest_y-p.y
		if x*nx+y*ny<0.82*math.sqrt((x*x+y*y)*(nx*nx+ny*ny)) then return false end
	end
	local ok,clear=check_walkable(p.x,p.y,a.x,a.y,p.z)
	if not ok or not clear or segment_bodyblocked(p.x,p.y,a.x,a.y,def.hull,blockers) then return false end
	local s=HAZ.eval_segment(p.x,p.y,a.x,a.y,def.gt,def.ms,filter,face_time(hero,a.x,a.y,p.z),WHEEL_ORDER)
	return s.end_danger==0 and not (s.imminent_mid or s.outside_safe or s.other_hit or s.guarded
		or s.wheel_hits or s.bounce or s.blast_hit or s.landing)
end

-- Check the whole chord, not the short preview point inside it. Only a
-- movement order can guarantee passage to the far edge. Attack-move can stop.
function D.jelly_path(hero,p,x,y,def,filter_fn)
	local dx,dy=x-p.x,y-p.y
	local len=math.sqrt(dx*dx+dy*dy)
	if len<1 or def.ms<=0 then return false end
	local look=math.min(len,def.ms*1.25+32)
	local a,b=p.x+dx*look/len,p.y+dy*look/len
	local seg=HAZ.eval_segment(p.x,p.y,a,b,def.gt,def.ms,filter_fn,face_time(hero,a,b,p.z),
		{lag=math.max(WHEEL_DELAY,auto_latency()+0.05),hull=def.hull,other_ms=def.other_ms})
	if not seg.jelly_slack or seg.other_hit or seg.imminent_mid or seg.guarded or seg.wheel_hits
		or seg.end_danger>0 or seg.outside_safe or seg.exposure>0 then return false end
	local ok,direct=check_walkable(p.x,p.y,a,b,p.z)
	return ok and direct
end

-- Applied only to autoplay orders. Check the path up to impact, including
-- chases that start from outside the area while the boss is still casting.
-- The facing warning can vanish a scan before the first projectile.
-- Keep only a short return-path guard. The live ball then owns the path.
function D.chain_return(hero,p,x,y,def,filter)
	local e=D.chain_exit
	if not e then return false end
	local h=e.h
	if def.gt<e.at or def.gt>=e.until_t or hero~=e.hero or shared.in_airlock
		or (h.src_ent and (not Entity.IsEntity(h.src_ent) or not Entity.IsAlive(h.src_ent))) then
		D.chain_exit=nil
		return false
	end
	for _,shot in ipairs(HAZ.active_list()) do
		if shot.chain_frost and shot.layer=="lin" and shot.source_idx==h.source_idx and (shot.launch or shot.t0)>=e.at-0.09 then
			D.chain_exit=nil
			return false
		end
	end
	local dx,dy=x-p.x,y-p.y
	local len=math.sqrt(dx*dx+dy*dy)
	if len<1 then return false end
	local rx,ry=p.x-h.x,p.y-h.y
	local side=rx*h.uy-ry*h.ux
	local drift=dx*h.uy-dy*h.ux
	if side*drift>=0 then return false end
	local f=math.min(1,def.ms*(e.until_t-def.gt)/len,math.abs(side/drift))
	local ahead=(rx+dx*f)*h.ux+(ry+dy*f)*h.uy
	return ahead>=-def.hull and ahead<=h.dist+def.hull and math.abs(side+drift*f)<e.pad
		and filter(h,math.max(0,h.t_hit-def.gt))
end

function D.returns_to_hazard(hero,p,x,y,def,filter)
	if D.chain_exit and D.chain_return(hero,p,x,y,def,filter) then return true end
	local dx,dy=x-p.x,y-p.y
	local len2=dx*dx+dy*dy
	if len2<1 then return false end
	local function crosses(h,until_t)
		local left=until_t-def.gt
		if left<=0 then return false end
		local rx,ry=p.x-h.x,p.y-h.y
		local toward=-(rx*dx+ry*dy)
		if toward<=0 then return false end
		local f=math.min(1,toward/len2,def.ms*left/math.sqrt(len2))
		local radius=h.r+def.hull+(h.ravage and 48 or HAZ.METEOR_PAD)
		return (rx+dx*f)^2+(ry+dy*f)^2<radius^2 and filter(h,math.max(0,h.t_hit-def.gt))
	end
	local prev=D.meteor_exit
	if prev then
		local h=prev.h
		local deadline=h.meteor_timer and h.meteor_timer+0.25 or h.t_hit+0.95
		if def.gt<prev.at or def.gt>=deadline or (prev.hero and hero~=prev.hero) then D.meteor_exit=nil
		elseif crosses(h,deadline) then return true end
	end
	for _,h in ipairs(HAZ.active_list()) do
		if h.sh=="circle" and (h.ravage or meteor(h)) and h.x and h.y and h.r and h.t_hit
			and crosses(h,h.ravage and h.t_hit or (h.t_exp or h.t_hit)) then return true end
	end
	return false
end

function D.filter_order(hero, kind, target, pos, diff, context, active)
	if shared.auto_dodge_v4 and not shared.auto_dodge_v4:Get() then return 'allow',pos end
	if not check_context(hero, context) then return "allow", pos end
	if kind ~= ORDER_MOVE and kind ~= ORDER_AMOVE and kind ~= ORDER_ATK then return "allow", pos end
	local ok_hp, hpos = pcall(Entity.GetAbsOrigin, hero)
	if not (ok_hp and hpos) then return "allow", pos end
	local hx, hy, hz_z = hpos.x, hpos.y, hpos.z or 0

	local def = hero_defenses(hero)
	local rush_door = context and context.rush_door == true
	local b_mult = count_nearby_barrage(hx, hy)
	local function filter_fn(hz, tti)
		if hz.sh == "tracking" then return false end
		local want = should_dodge(hz, tti, def, diff or 3, rush_door, b_mult, context)
		return want
	end

	-- If already inside a hazard, let D.tick() handle escape
	local inside = HAZ.query(hx, hy, def.gt, filter_fn)
	if not rush_door and kind~=ORDER_MOVE and HAZ.light_handoff(def.gt) then return "block",nil end

	local dest_x, dest_y, dest_z = nil, nil, hz_z
	if kind == ORDER_ATK and target and Entity.IsEntity(target) then
		local ok_tp, tp = pcall(Entity.GetAbsOrigin, target)
		if not (ok_tp and tp) then return "allow", pos end
		local atk_r = ((NPC.GetAttackRange and NPC.GetAttackRange(hero)) or 180)
			+ (NPC.GetAttackRangeBonus and NPC.GetAttackRangeBonus(hero) or 0)
		-- Range padding can make the engine walk forward on a right-click.
		local dx, dy = tp.x - hx, tp.y - hy
		-- Already in attack range (zero movement needed) -> ALLOW 100% DPS!
		if dx * dx + dy * dy <= math.max(1, atk_r + melee_hulls(hero,target) - 8) ^ 2 then
			if not D.light_attack_ok(hero,nearest_spotlight(hx,hy),hx,hy) then return "block",nil end
			if inside.primary and (inside.primary.ravage or meteor(inside.primary) or inside.primary.ice_aim or inside.primary.spire or inside.primary.frost_aura or inside.primary.wheel
				or (inside.primary.guarded and inside.primary.sh=="capsule")) then return "block",nil end
			return "allow", pos
		end
		local dl = math.sqrt(dx * dx + dy * dy)
		local step_d = math.min(dl, math.max(32, dl - atk_r + 25))
		dest_x = hx + (dx / dl) * step_d
		dest_y = hy + (dy / dl) * step_d
		dest_z = tp.z or hz_z
	elseif pos then
		dest_x, dest_y, dest_z = pos.x, pos.y, pos.z or hz_z
	else
		return "allow", pos
	end

	if not rush_door and D.returns_to_hazard(hero,hpos,dest_x,dest_y,def,filter_fn) then return "block",nil end
	if (kind==ORDER_ATK or kind==ORDER_AMOVE) and HAZ.ball_ahead(hx,hy,dest_x,dest_y,def.gt,def.ms,
		def.hull,face_time(hero,dest_x,dest_y,hz_z),WHEEL_ORDER.lag) then return "block",nil end
	local light = nearest_spotlight(hx,hy)
	if light then
		-- An attack order will keep chasing a moving target indefinitely.
		-- Only spotlight_action may request a bounded approach step.
		if kind==ORDER_ATK or kind==ORDER_AMOVE then return "block",nil end
		local radius = light_core(light,hero)
		local dt = math.min(0.55,math.sqrt((dest_x-hx)^2+(dest_y-hy)^2)/def.ms+0.12)
		local rx,ry = dest_x-light.x,dest_y-light.y
		if rx*rx+ry*ry>radius^2 or (rx-(light.vx or 0)*dt)^2+(ry-(light.vy or 0)*dt)^2>radius^2 then
			return "block",nil
		end
	end
	if inside.danger > 0 then
		-- Never replace a pending escape with a chase. Stationary attacks
		-- already returned above. Movement out of the zone remains possible.
		if kind == ORDER_ATK then return "block", nil end
		if not (inside.primary and (inside.primary.wheel or inside.primary.nether_pre or inside.primary.guarded or inside.primary.pie_size or inside.primary.whoopie or inside.primary.ranged_shot)) then return "allow", pos end
	end
	local dx, dy = dest_x - hx, dest_y - hy
	local dl = math.sqrt(dx * dx + dy * dy)
	if dl < 1 then return "allow", pos end
	-- Cover at least a turn and one reaction window, including fast heroes.
	local check_d = math.min(dl, kind == ORDER_ATK and 1200 or math.max(200, math.min(480, def.ms*0.75)))
	-- A long return order can otherwise pass the short movement check
	-- and pull an isolated host back into the group.
	if next(HAZ.infest.zones) then check_d=math.min(dl,1200) end
	if inside.primary and (inside.primary.nether_pre or inside.primary.landing == "smash" or inside.primary.pie_size) then
		-- A slowed hero may need more than the standard lookahead to exit.
		check_d = math.min(dl,math.max(check_d,2*(inside.primary.r+def.hull)+1))
	end
	local cx, cy = hx + (dx / dl) * check_d, hy + (dy / dl) * check_d
	local seg = HAZ.eval_segment(hx, hy, cx, cy, def.gt, def.ms, filter_fn, face_time(hero,cx,cy,hz_z), WHEEL_ORDER)
	local imminent = seg.blast_hit or (kind == ORDER_ATK and seg.other_hit) or seg.bounce or seg.guarded or seg.wheel_hits or seg.outside_safe or seg.imminent_mid or (seg.end_danger > 0 and (seg.end_tti or 0) <= 0.55)
	if seg.jelly_slack then
		-- An attack-move can stop before it reaches the opposite edge.
		if kind~=ORDER_MOVE then return "block",nil end
		if not imminent and not D.jelly_path(hero,hpos,dest_x,dest_y,def,filter_fn) then return "block",nil end
	end
	if not imminent or (kind ~= ORDER_ATK and dl < 30 and not seg.blast_hit and not seg.bounce and not seg.guarded and not seg.landing and not seg.wheel_hits) then
		return "allow", pos
	end

	if kind==ORDER_MOVE and seg.first_hit and seg.first_hit.jelly and not light and
		D.jelly_path(hero,hpos,dest_x,dest_y,def,filter_fn) then return "allow",pos end

	-- Order would walk straight into an imminent hazard! Slide laterally around it if a clear, crowd-safe detour exists.
	local ux, uy = dx / dl, dy / dl
	local best_sx, best_sy, best_side
	local best_sc = -math.huge
	local enemies, blockers, close_melee, _, pack_info = collect_enemies(hero, hpos, false, def.gt)
	if active and not light and inside.danger==0 and not (rush_door or seg.wheel_hits or seg.bounce or seg.blast_hit)
		and D.keep_sidestep(active,hero,hpos,dest_x,dest_y,def,blockers,filter_fn) then
		return "reuse",active.pos
	end
	local is_boss_f = (context and context.is_boss) == true
	local kiting_f = (context and context.kiting) == true
	local atk_r_h = (context and context.attack_range) or (NPC.GetAttackRange and NPC.GetAttackRange(hero)) or 180
	local is_ranged_h = (NPC.IsRanged and NPC.IsRanged(hero)) == true or atk_r_h >= 320
	local angles = (seg.blast_hit or seg.landing) and {0.55,-0.55,0.95,-0.95,1.30,-1.30,1.57,-1.57,1.92,-1.92}
		or (seg.guarded or seg.wheel_hits) and {0.55,-0.55,0.95,-0.95,1.30,-1.30,1.57,-1.57}
		or (seg.imminent_mid and {0.70,-0.70,1.15,-1.15,1.55,-1.55} or {0.90,-0.90,1.50,-1.50})
	for _, ang in ipairs(angles) do
		local ca, sa = math.cos(ang), math.sin(ang)
		local rx, ry = ux * ca - uy * sa, ux * sa + uy * ca
		local step = (seg.blast_hit or seg.landing) and math.min(380,math.max(185,check_d)) or 185
		local sx, sy = hx + rx * step, hy + ry * step
		local ok_d, ok_l = check_walkable(hx, hy, sx, sy, hz_z)
		if ok_d and ok_l and not segment_bodyblocked(hx,hy,sx,sy,def.hull,blockers) then
			local sseg = HAZ.eval_segment(hx, hy, sx, sy, def.gt, def.ms, filter_fn, face_time(hero,sx,sy,hz_z), WHEEL_ORDER)
			if not (sseg.guarded or sseg.wheel_hits or sseg.blast_hit or sseg.bounce or sseg.imminent_mid or sseg.outside_safe) and sseg.end_danger==0
				and not (D.chain_exit and not rush_door and D.chain_return(hero,hpos,sx,sy,def,filter_fn)) then
				local cpen = seg.wheel_hits and D.melee_pressure(sx,sy,enemies,def.hp_frac)
					or creep_crowd_penalty(sx, sy, hx, hy, enemies, is_ranged_h, def.hp_frac, pack_info, kiting_f, is_boss_f)
				local sc = 200 - math.abs(ang) * 100 + cpen * 0.45
				if sseg.wheel_gap then sc = sc - (HAZ.WHEEL_GAP-sseg.wheel_gap)*5 end
				if def.gt < detour_until and ang*detour_side > 0 then sc = sc + 85 end
				if seg.guarded or seg.landing or seg.blast_hit then
					-- Prefer a turn that also opens the next leg around a salvo.
					local nx,ny = dest_x-sx,dest_y-sy
					local frac = math.min(1,step/math.max(1,math.sqrt(nx*nx+ny*ny)))
					local arrive=def.gt+face_time(hero,sx,sy,hz_z)+step/def.ms
					local next_leg = HAZ.eval_segment(sx,sy,sx+nx*frac,sy+ny*frac,arrive,def.ms,filter_fn,0.10,WHEEL_ORDER)
					if next_leg.guarded or next_leg.landing or next_leg.blast_hit then sc = sc - 180 end
				end
				if sc > best_sc then best_sc = sc; best_sx, best_sy = sx, sy; best_side = ang end
			end
		end
	end
	if best_sx then
		-- Never redirect a kiting hero straight into a dense melee swarm just to dodge a non-lethal zone!
		if best_sc < -420 and kind ~= ORDER_ATK and not seg.blast_hit and not seg.guarded and seg.max_tier < TIER_LETHAL and not seg.wheel_hits and not seg.landing then
			return "allow", pos
		end
		detour_side, detour_until = best_side, def.gt + 0.38
		return "redirect", Vector(best_sx, best_sy, dest_z)
	end
	-- Already safe and every forward route crosses a pending impact or heavy incoming projectile (e.g. Pugna Decrepify orbs).
	-- NEVER send HOLD_POSITION while rushing an open backstage door OR surrounded by melee creeps (freezes hero to death!).
	if seg.blast_hit or seg.bounce or seg.guarded or seg.outside_safe or (kind == ORDER_ATK and seg.other_hit) then return "block", nil end
	if (seg.landing or seg.wheel_hits or (seg.imminent_mid and seg.max_tier >= TIER_HEAVY))
		and not rush_door and (seg.wheel_hits or (close_melee or 0) < 2) then
		return "block", nil
	end
	return "allow", pos
end

-- Outpost capture owns the order stream. Let dangerous casts reach the
-- normal movement solver without spending an order or breaking harmless channels.
function D.objective_danger(hero, diff)
	if not shared.dc_dodger_native_active or (#HAZ.active_list()==0 and #HAZ.safe_zones()==0) then return nil end
	local p,def=Entity.GetAbsOrigin(hero),hero_defenses(hero)
	local mult=count_nearby_barrage(p.x,p.y)
	local q=HAZ.query(p.x,p.y,def.gt,function(hz,tti)
		return should_dodge(hz,tti,def,diff or 3,false,mult)
	end,0)
	if should_break_channel(q,def) then
		return (q.primary and q.primary.label) or "unsafe"
	end
end

-- Main 60 Hz solver entry point!
-- Returns: took_control (bool) — true ONLY when v4 actively moved/escaped in combat.
-- If navigation rejects every straight ray into the circle, use one short
-- verified approach or let the engine route around a blocked start tile.
-- Outside the light, a partial step may be useful even before it enters it.
function D.light_entry(hero,p,sz,def,filter_fn)
	if not sz or def.tethered then return end
	local lx,ly=spotlight_lead(sz)
	local a=math.atan(ly-p.y,lx-p.x)
	local d=math.sqrt((lx-p.x)^2+(ly-p.y)^2)
	local gap=math.sqrt((sz.x-p.x)^2+(sz.y-p.y)^2)
	local best,score,reason
	local function test(x,y,route)
		local left=math.sqrt((sz.x-x)^2+(sz.y-y)^2)
		if left>=gap-18 then return end
		if not route then
			local ok,line=check_walkable(p.x,p.y,x,y,p.z)
			if not ok or not line then reason="lane";return end
		else
			local dest=Vector(x,y,p.z)
			if GridNav and GridNav.IsTraversable and not GridNav.IsTraversable(dest) then reason="grid";return end
			if World and World.GetGroundZ then
				local z=World.GetGroundZ(x,y)
				if z and math.abs(z-p.z)>64 then reason="height";return end
			end
		end
		local turn=face_time(hero,x,y,p.z)
		local seg=HAZ.eval_segment(p.x,p.y,x,y,def.gt,def.ms,filter_fn,turn,WHEEL_ORDER)
		-- An existing overlap ends as we leave. Disqualify a fresh impact,
		-- not the time already needed to get out of the first hazard.
		if seg.end_danger>0 or seg.imminent_mid or seg.guarded or seg.wheel_hits or seg.blast_hit
			or seg.bounce or seg.other_hit or seg.landing or (seg.bounce_slack and seg.bounce_slack<0)
			or (seg.pie_slack and seg.pie_slack<0) or (seg.wheel_gap and seg.wheel_gap<0) then
			reason=seg.first_hit and seg.first_hit.label or "impact"
			return
		end
		local value=gap-left+((not seg.outside_safe) and 500 or 0)-(seg.exposure or 0)*370-turn*90
		if not best or value>score then
			best={x=x,y=y,z=p.z,safe=not seg.outside_safe,light_route=true,
				approach=route and "engine" or "step",t_reach=turn+math.sqrt((x-p.x)^2+(y-p.y)^2)/math.max(1,def.ms)}
			score=value
		end
	end
	for _,off in ipairs({0,0.44,-0.44,0.91,-0.91,1.22,-1.22}) do
		local length=math.min(d,math.max(116,def.ms*0.52))
		test(p.x+length*math.cos(a+off),p.y+length*math.sin(a+off),false)
	end
	if not best then
		test(lx,ly,true)
		if not best and (lx~=sz.x or ly~=sz.y) then test(sz.x,sz.y,true) end
		if not best then
			-- A blocked centre does not imply a blocked circle. Land inside
			-- with enough room left for hull size and the next movement tick.
			local r=math.max(32,(sz.r or 305)-math.max(98,(def.hull or 24)+74))
			local dir=math.atan(p.y-sz.y,p.x-sz.x)
			for i=0,7 do
				local angle=dir+i*math.pi/4
				test(sz.x+r*math.cos(angle),sz.y+r*math.sin(angle),true)
			end
		end
	end
	return best,reason
end

-- A fast hero can pass a short destination between two samples.
-- Retire only a sent step, never a parallel pass outside the hero hull.
function D.step_finished(c,x,y,hero,t,hull,stage)
	if not c.obs_t then return false end
	if t<c.obs_t or t-c.obs_t>0.60 or hero~=c.hero or stage~=c.stage then return true end
	local dx,dy=x-c.obs_x,y-c.obs_y
	local ax,ay=c.x-c.obs_x,c.y-c.obs_y
	local length=dx*dx+dy*dy
	local along=ax*dx+ay*dy
	c.obs_x,c.obs_y,c.obs_t=x,y,t
	return c.sent and not c.continuation and length>1 and along>0 and along<=length
		and (ax*dy-ay*dx)^2<=length*math.min(24,hull)^2
end

-- Only a confirmed self Wind Waker can steer. A regular cyclone just suspends combat.
function D.air_tick(hero,t)
	local wind=NPC.HasModifier(hero,"modifier_wind_waker_cyclone")
	local eul=NPC.HasModifier(hero,"modifier_eul_cyclone")
	local cast=D.lift
	if cast and (hero~=cast.hero or t<cast.at or t-cast.at>3.1) then cast,D.lift=nil,nil end
	local mod
	if wind or eul then
		mod=NPC.GetModifier and NPC.GetModifier(hero,wind and "modifier_wind_waker_cyclone" or "modifier_eul_cyclone")
	elseif cast and (cast.wrapped or t-cast.at<0.65) then
		-- Some event effects wrap the cyclone. Accept the wrapper only
		-- when it belongs to the exact item that issued the self cast.
		for _,candidate in ipairs(NPC.GetModifiers(hero) or {}) do
			if (Modifier.GetName(candidate) or ""):find("cyclone",1,true) then
				local ok,source=pcall(Modifier.GetAbility,candidate)
				if ok and source==cast.item then mod,cast.wrapped=candidate,true;break end
			end
		end
	end
	if not wind and not eul and not mod then
		D.air=nil
		return false
	end
	if not wind then
		local ok,source=pcall(Modifier.GetAbility,mod)
		wind=ok and source and source==NPC.GetItem(hero,"item_wind_waker",false)
		if (not ok or not source) and cast and NPC.GetItem(hero,"item_wind_waker",false)==cast.item and (Ability.GetCooldown(cast.item) or 0)>0 then wind=true end
	end
	D.commit,D.volley_path,D.last_escape_step=nil,nil,nil
	last_move_x,last_move_y=nil,nil
	if not wind then D.air=nil; return true,"Eul" end
	local a=D.air
	if not a or a.hero~=hero or t<a.at or t-a.at>3.2 or t-(a.last or t)>0.42 then
		a={at=t,hero=hero}
		D.air=a
	end
	a.last=t
	if t<(a.next or 0) then return true,"WindWaker" end
	a.next=t+0.085
	local ok,die=pcall(Modifier.GetDieTime,mod)
	local land=ok and type(die)=="number" and die>=t and die<=t+3 and die or a.at+2.5
	local p=Entity.GetAbsOrigin(hero)
	local z=p.z or 0
	if World and World.GetGroundZ then
		local valid,floor=pcall(World.GetGroundZ,p.x,p.y)
		if valid and type(floor)=="number" then z=floor end
	end
	local hull=NPC.GetHullRadius(hero) or 24
	local reach=math.min(570,math.max(0,land-t-auto_latency()-0.05)*math.min(300,NPC.GetMoveSpeed(hero) or 300))
	local function other(h,tti)
		if h.landing and h.eta and h.eta<land-0.18 then return false end
		if h.t_exp and h.t_exp<land-0.14 and not h.landing then return false end
		return not (h.wheel and h.sh=="capsule") and tti<=0.48
	end
	local function risk(x,y)
		local at=math.max(t,land-0.14)
		local q=HAZ.query(x,y,at,other,18,hull)
		local score=q.danger*90
		if HAZ.wheel_impact(x,y,at,hull+28,0,0,0.68,nil,nil,true) then score=score+1500 end
		-- Ball predictions refresh every scan, so their short cache TTL is not the impact time.
		for _,h in ipairs(HAZ.active_list()) do
			if h.bounce and h.eta and h.eta>=at and h.eta<=land+0.5
				and (x-h.x)^2+(y-h.y)^2<((h.r or 232)+hull+32)^2 then score=score+900 end
		end
		return score
	end
	local here=risk(p.x,p.y)
	local x,y,score=p.x,p.y,here
	if a.x and (a.x-p.x)^2+(a.y-p.y)^2<=(reach+24)^2 and risk(a.x,a.y)==0 then
		if (a.x-p.x)^2+(a.y-p.y)^2<24^2 and here==0 then
			if not NPC.IsRunning(hero) then return true,"WindWaker" end
		elseif NPC.IsRunning(hero) then return true,"WindWaker"
		else x,y,score=a.x,a.y,0 end
	elseif here>0 then
		for k=1,3 do
			local r=math.min(reach,k*185)
			if r<32 then break end
			for i=0,15 do
				local theta=i*math.pi/8
				local cx,cy=p.x+r*math.cos(theta),p.y+r*math.sin(theta)
				local cost=risk(cx,cy)
				if cost<score then
					local valid,clear=check_walkable(p.x,p.y,cx,cy,z)
					if valid and clear then x,y,score=cx,cy,cost end
				end
			end
			if score==0 or r==reach then break end
		end
	end
	-- Cancel an inherited chase even if the current position is already clear.
	local hold=x==p.x and y==p.y
	if hold and not a.x and not NPC.IsRunning(hero) then return true,"WindWaker" end
	local player=Players.GetLocal()
	if player and t>=(a.sent or 0) and humanizer_ready(os.clock()) then
		local accepted,result=pcall(Player.PrepareUnitOrders,player,hold and Enum.UnitOrder.DOTA_UNIT_ORDER_HOLD_POSITION or ORDER_MOVE,
			nil,Vector(x,y,z),nil,ISSUER,hero,false,false,false,true,DODGER_TAG)
		if accepted and result~=false then
			a.sent=t+0.145
			if hold then a.x,a.y=nil,nil else a.x,a.y=x,y end
			if Log and Log.Write then Log.Write(string.format("[DC-Dodger] WindWaker landing %.2f (%.0f,%.0f) risk %.0f -> %.0f",land,x,y,here,score)) end
		end
	end
	return true,"WindWaker"
end

-- Open distance just before the forced pull. A live shot or landing
-- always has priority over this preparatory step.
function D.lich_step(hero,p,def,ctx,filter)
	local src,left=HAZ.lich_pull(def.gt)
	if not src or def.tethered or def.bkb_rem>left+0.14 or (ctx and (ctx.manual_play or ctx.exit_run or ctx.exit_lane)) then return false end
	local dx,dy=p.x-src.x,p.y-src.y
	local dist=math.sqrt(dx*dx+dy*dy)
	if dist<1 or dist>1700 then return false end
	local _,blockers=collect_enemies(hero,p,false,def.gt)
	local step=math.min(355,math.max(110,def.ms*(left+0.12)))
	local ux,uy=dx/dist,dy/dist
	for _,a in ipairs({0,0.64,-0.64,1.14,-1.14}) do
		local c,s=math.cos(a),math.sin(a)
		local x,y=p.x+step*(ux*c-uy*s),p.y+step*(uy*c+ux*s)
		local ok,clear=check_walkable(p.x,p.y,x,y,p.z)
		if ok and clear and not segment_bodyblocked(p.x,p.y,x,y,def.hull,blockers)
			and not D.returns_to_hazard(hero,p,x,y,def,filter) then
			local seg=HAZ.eval_segment(p.x,p.y,x,y,def.gt,def.ms,filter,face_time(hero,x,y,p.z),WHEEL_ORDER)
			if seg.end_danger==0 and not (seg.guarded or seg.imminent_mid or seg.other_hit or seg.wheel_hits
				or seg.bounce or seg.blast_hit or seg.landing or seg.outside_safe) then
				D.commit,D.state,D.last_reason=nil,"step","lich_impending_gaze"
				D.active=issue_dodge_move(hero,{x=x,y=y,z=p.z,safe=true},p.x,p.y,D.last_reason,false,def,filter,{min_tti=left})
				return D.active
			end
		end
	end
	return false
end

function D.tick(hero, ctx)
	D.cyclone_attempted=nil
	enemy_snapshot=nil
	D.issued_step = false
	shared.dc_dodger_native_active = D.sync_umbrella(true)
	D.running = true -- includes waiting for the platform switch to turn off
	D.active = false
	D.pending = nil
	shared.dc_dodger_pending = nil

	if GameRules and GameRules.IsPaused and GameRules.IsPaused() then
		D.state = "idle"
		return false
	end

	local items_allowed = not ctx or ctx.items ~= false

	shared.dc_spotlight_active = false
	local can_run, can_walk, ctx_reason = check_context(hero, ctx)
	if not shared.dc_dodger_native_active then can_run, ctx_reason = false, "umbrella" end
	if not can_run then
		D.state = "idle"
		D.commit = nil
		D.last_preview = nil
		D.last_reason = ctx_reason
		if ctx_reason=="disabled" then
			local t=GameRules.GetGameTime()
			if (not D.after_control or t>D.after_control) and Log and Log.Write
				and tostring((ctx and ctx.encounter) or shared.run_stage):find("lich_automaton",1,true) then
				local mods={}
				local read,list=pcall(NPC.GetModifiers,hero)
				for _,m in ipairs(read and list or {}) do
					local ok,name=pcall(Modifier.GetName,m)
					if ok and type(name)=="string" and (name:find("lich",1,true) or name:find("gaze",1,true)
						or name:find("stun",1,true) or name:find("fear",1,true) or name:find("taunt",1,true)) then
						mods[#mods+1]=name
					end
				end
				Log.Write(string.format("[DC-Dodger] Lich control t=%.2f gaze=%s mods=%s",t,tostring(HAZ.gaze_at or "-"),table.concat(mods,",")))
			end
			D.after_control=t+0.38
			D.edge,D.chain_exit=nil,nil
		end
		last_move_x, last_move_y = nil, nil
		return false
	end

	local ok_p, hpos = pcall(Entity.GetAbsOrigin, hero)
	if not (ok_p and hpos) then return false end
	local hx, hy, hz_z = hpos.x, hpos.y, hpos.z or 0
	local def = hero_defenses(hero)
	if D.commit and D.step_finished(D.commit,hx,hy,hero,def.gt,def.hull,ctx and ctx.encounter or shared.run_stage) then
		D.commit,last_move_x,last_move_y=nil,nil,nil
	end
	def.manual_roshan=D.manual_roshan(ctx,hx,hy,def.gt)
	if D.yield_manual(hero,ctx,def) then use("assets.dc_grapple").cancel();return false end
	if use("assets.dc_grapple").busy(hero,def.gt) then
		D.active,D.state=true,"escape"
		return true
	end
	if def.manual_roshan and D.commit and not D.roshan_path(def,hx,hy,D.commit.x,D.commit.y) then
		D.commit,last_move_x,last_move_y=nil,nil,nil
	end
	local diff = (ctx and ctx.diff) or 3
	D.difficulty=tonumber(diff)
	local rush_door = ctx and ctx.rush_door == true
	-- A continuation is local to the current objective. A newly opened
	-- exit must not execute a second combat step in the opposite direction.
	local light=#HAZ.safe_zones()>0 or (not rush_door and HAZ.light_handoff(def.gt))
	local intent=light and "light" or (ctx and ctx.exit_x and "exit" or "fight")
	if D.intent and D.intent~=intent then
		D.commit,D.volley_path,D.last_escape_step=nil,nil,nil
		D.chain_exit,D.edge=nil,nil
		last_move_x,last_move_y,last_move_defer_t=nil,nil,0
		stall_streak.n,stall_streak.yield_until,stall_streak.yield_hazard=0,0,nil
		stall_dirs,detour_side,detour_until={},0,0
	end
	D.intent=intent
	if D.cyclone_until then
		if def.gt<D.cyclone_until and def.gt>=D.cyclone_until-0.151 then
			D.state,D.active="escape",true
			return true
		end
		if shared.cyclone_until==D.cyclone_until then shared.cyclone_until=nil end
		D.cyclone_until=nil
	end
	local live_lat = auto_latency()
	local margin_s = math.max(0.13, math.min(0.26, live_lat + 0.08))
	WHEEL_ORDER.lag = math.max(WHEEL_DELAY, math.min(0.18, live_lat + 0.05))
	WHEEL_ORDER.other_ms=def.other_ms

	local tank_reason = nil
	local b_mult = count_nearby_barrage(hx, hy)
	local function filter_fn(hz, tti)
		local want, why = should_dodge(hz, tti, def, diff, rush_door, b_mult, ctx)
		if not want and not tank_reason then tank_reason = why end
		return want
	end

	-- 1) Primary threat query at hero's current position
	if D.cm_until then
		if def.gt<D.cm_until and def.gt>D.cm_until-1 and not D.clone_failed(def.gt,hx,hy) then
			D.active,D.state=true,"escape"
			return true
		end
		D.cm_until,D.cm_probe=nil,nil
	end
	local cm=ctx and ctx.cm_enabled and ctx.cm_escape and can_walk and ctx_reason=="ok" and not rush_door
	local q = HAZ.query(hx, hy, def.gt, filter_fn, 0)
	-- Reserve walking clearance without invalidating a short emergency hop
	-- which already clears the actual blast and its own landing margin.
	if q.danger<=0 and not q.outside_safe and can_walk and not rush_door then
		for _,h in ipairs(HAZ.active_list()) do
			if meteor(h) and h.r and (h.x-hx)^2+(h.y-hy)^2<(h.r+def.hull+HAZ.METEOR_PAD)^2 then
				local padded=HAZ.query(hx,hy,def.gt,filter_fn,HAZ.METEOR_PAD)
				if meteor(padded.primary) then q=padded end
				break
			end
		end
	end
	if ctx and ctx.mirana_enabled and can_walk and D.mirana_stop(hero,q,def) then return true end
	if ctx and ctx.exit_shot and (q.outside_safe or q.spread or q.danger>0)
		and ctx.exit_shot(hero,def.gt,"dc_selfplay") then
		D.commit,D.pending,last_move_x,last_move_y=nil,nil,nil,nil
		D.state,D.last_reason,D.active="escape",ctx.exit_reason or "release_sharpshooter",true
		return true
	end
	-- Homing spells cannot be sidestepped. Keep their defensive deadline
	-- separate from spatial danger, even during another dodge.
	local track = q.tracking_soon
	if track then
		local original = filter_fn
		filter_fn = function(hz,tti) return hz.sh ~= "tracking" and original(hz,tti) end
		q = HAZ.query(hx,hy,def.gt,filter_fn)
		local h = track.hz
		if cm and track.tti<=q.min_tti and cm_evade(hero,hpos,def,{primary=h,min_tti=track.tti,
			outside_safe=q.outside_safe},ctx,live_lat) then return true end
		if track.tti <= 0.11 and (h.cc or h.t >= TIER_HEAVY)
			and (track.tti <= q.min_tti or (h.cc and not q.has_cc)) then
			local threat = {primary=h,min_tti=track.tti,tracking_soon=track,max_tier=h.t,has_cc=h.cc}
			if not (ctx_reason == "pchan" or NPC.IsChannellingAbility(hero)) or should_break_channel(threat,def) then
				local used, name = try_defensive_escape(hero,hpos,def,threat,nil,items_allowed)
				if used then
					D.state, D.last_reason, D.active = "escape", name, true
					D.last_preview = {hx=hx,hy=hy,hz=hz_z,tag="ESCAPE: "..name,col=COL_ESC,t=os.clock()}
					return true
				end
			end
		end
	end
	local spot_sz, spot_d = nearest_spotlight(hx, hy)

	if ctx and ctx.cookie_enabled and not rush_door then
		if D.cookie_until and def.gt<D.cookie_until then
			D.active,D.state=true,"escape"
			return true
		end
		if not (track or spot_sz or q.outside_safe or ctx_reason=="pchan" or NPC.IsChannellingAbility(hero))
			and #HAZ.active_list()>0 and cookie_save(hero,hpos,def,q,ctx,live_lat) then return true end
	end
	-- 2) Exit Hysteresis: brief +18u clearance cushion only on HEAVY/LETHAL/CC so hero releases & resumes attacking fast!
	local finishing_commit = false
	-- Real Trample and Swipe samples can change direction between ticks. Once clear,
	-- allow one running step of separation before giving back the attack order.
	if q.primary and (q.primary.trample or q.primary.swipe_reach or (q.primary.pulverize and q.primary.precaution)) then
		D.trample_clear=def.gt+0.48
	elseif q.danger<=0 and not q.outside_safe and D.trample_clear
		and def.gt<D.trample_clear and def.gt>=D.trample_clear-0.48 then
		local padded=HAZ.query(hx,hy,def.gt,filter_fn,86)
		if padded.primary and (padded.primary.trample or padded.primary.swipe_reach or (padded.primary.pulverize and padded.primary.precaution)) then q,finishing_commit=padded,true end
	end
	if q.danger<=0 and not q.outside_safe and D.after_control and def.gt<=D.after_control then
		local padded=HAZ.query(hx,hy,def.gt,filter_fn,62)
		if padded.escape or (padded.primary and (padded.primary.charge or padded.primary.ranged_shot or padded.primary.flame or padded.primary.chain_frost or padded.primary.ice_shot)) then
				q,finishing_commit=padded,true
			end
	end
	if D.commit and q.danger <= 0 and not q.outside_safe then
		local cdx, cdy = D.commit.x - hx, D.commit.y - hy
		local cd = math.sqrt(cdx * cdx + cdy * cdy)
		if D.commit.escape and cd>16 and def.gt<D.commit.finish_by then
			-- Do not hand movement back to the attack order on the very edge.
			-- Re-query live hazards in case the marker expired or the boss turned.
			local padded=HAZ.query(hx,hy,def.gt,filter_fn,48)
			if padded.escape or (padded.primary and (padded.primary.charge or padded.primary.ranged_shot or padded.primary.flame or padded.primary.chain_frost or padded.primary.ice_shot)) then
				q,finishing_commit=padded,true
			end
		elseif HAZ.is_active(D.commit.radial) and D.commit.radial.t_exp and cd>16 and cd<350 and D.commit.radial.t_exp>def.gt
			and def.gt<D.commit.finish_by and filter_fn(D.commit.radial,0) then
			local endseg=HAZ.eval_segment(hx,hy,D.commit.x,D.commit.y,def.gt,def.ms,filter_fn,
				face_time(hero,D.commit.x,D.commit.y,hz_z),WHEEL_ORDER)
			if not endseg.imminent_mid and endseg.end_danger==0 and not endseg.outside_safe then
				q.primary,q.danger,q.max_tier,q.min_tti,q.all_exact_tti=D.commit.radial,1,TIER_HEAVY,0,false
				finishing_commit=true
			end
		elseif cd > 40 and cd < 140 then
			local q_pad = HAZ.query(hx, hy, def.gt, filter_fn, 18)
			if q_pad.danger > 0 and (q_pad.max_tier >= TIER_HEAVY or q_pad.has_cc) then
				q = q_pad
				finishing_commit = true
			end
		end
	end

	-- 3) Predictive "Running Into Hazard" Intercept: intercept IMMINENT HEAVY/LETHAL/CC/landing (<=0.45s) and fast Wheels (<=0.80s) ahead!
	--    Never bounce back from non-lethal static ground puddles (`sh == "zone"`): D.filter_order steers around them smoothly!
	local predictive_intercept = false
	-- Crossing the edge of a lane clears the point query before the step is complete.
	-- Keep a short safe run, or replan if the next wheel now cuts across it.
	local c=D.commit
	local resume
	if c and c.continuation and can_walk and not (rush_door or track or spot_sz or q.outside_safe or q.spread)
		and (q.danger<=0 or (q.primary and q.primary.wheel)) then
		resume=D.follow_wheel(hero,hpos,def,filter_fn,c)
		if not resume then c.continuation=nil
		elseif q.danger<=0 then
			-- The first piece may already have cleared the initial row.
			-- Only finish if the next one is still present.
			if not q.primary then
				local lanes=collect_wheels(def.gt)
				q.primary=lanes[1]
			end
			q.min_tti,q.danger,q.max_tier,q.all_exact_tti=resume.t_reach,3,TIER_LETHAL,false
			finishing_commit=true
		end
	end
	if not resume and c and c.wheel_until and c.sent and def.gt<c.wheel_until and can_walk and not rush_door
		and not spot_sz and not track and q.danger<=0 and not q.outside_safe and NPC.IsRunning(hero) then
		local left=(c.x-hx)^2+(c.y-hy)^2
		if left>38^2 and left<(c.remaining+20)^2 then
			local ft,lag=D.wheel_delay(c,hero,def.gt,face_time(hero,c.x,c.y,hz_z),WHEEL_ORDER.lag)
			local path=HAZ.eval_segment(hx,hy,c.x,c.y,def.gt,def.ms,filter_fn,ft,
				{lag=lag,other_ms=def.other_ms,forecast_hold=0.55})
			if path.wheel_hits and path.first_hit and path.first_hit.wheel then
				q.primary,q.min_tti,q.danger=path.first_hit,path.min_tti,path.max_danger
				q.max_tier,q.all_exact_tti,predictive_intercept=path.max_tier,false,true
			elseif not path.outside_safe and not path.imminent_mid and path.end_danger==0
				and not path.other_hit and not path.wheel_hits and (not path.wheel_gap or path.wheel_gap>=12) then
				local lanes,spawns=collect_wheels(def.gt)
				local score=wheel_future_risk(c.x,c.y,def.gt+ft+math.sqrt(left)/def.ms,def.gt,
					def.hull,lanes,spawns,nil,nil,hx,hy,ft,lag)
				if score<1800 then
					D.active,D.state,D.last_reason=true,"step","wheel_finish"
					return true
				end
				c.wheel_until=nil
			end
		end
	end
	if q.danger <= 0 and not q.outside_safe and can_walk and NPC.IsRunning(hero) then
		local fx, fy = hero_forward(hero)
		if fx and fy then
			local look_d = math.min(130, def.ms * 0.24)
			local route = HAZ.eval_segment(hx,hy,hx+fx*look_d,hy+fy*look_d,def.gt,def.ms,filter_fn,0,WHEEL_ORDER)
			local hit = route.first_hit
			local is_soft_zone = hit and hit.sh == "zone" and hit.t < TIER_LETHAL and not hit.cc and not hit.burn
			local tti_lim = (hit and (hit.nether_pre or hit.wheel or HAZ.escape.urgent(hit) or hit.pie_size or hit.whoopie or hit.ranged_shot)) and 0.85 or ((hit and hit.layer == "lin" and hit.t >= TIER_LETHAL) and 0.75 or 0.45)
			-- `hit` ALREADY passed `filter_fn` (`should_dodge == true`): intercept any dodged linear projectile (incl. Diff 5 / barrage Bubble Cannon!)
			if hit and not is_soft_zone and route.min_tti <= tti_lim
				and (hit.t >= TIER_HEAVY or hit.cc or hit.wheel or hit.landing or hit.ranged_shot or hit.layer == "lin")
				and not (rush_door and hit.t < TIER_LETHAL and hit.landing ~= "smash" and not HAZ.escape.urgent(hit)) then
				q.primary, q.min_tti, q.danger = hit, route.min_tti, route.max_danger
				q.max_tier, q.has_cc, q.all_exact_tti = route.max_tier, hit.cc, false
				predictive_intercept = true
			end
		end
	end

	-- While already running a verified crossing, let the accepted move finish.
	-- Re-evaluate every tick so slows, new pools and intersecting shots win.
	if can_walk and not (track or spot_sz or q.outside_safe or q.spread) and q.primary and q.primary.jelly
		and shared.goal and shared.goal.until_t and shared.goal.until_t>=def.gt and NPC.IsRunning(hero) then
		local goal=shared.goal
		local dx,dy=goal.x-hx,goal.y-hy
		local fx,fy=hero_forward(hero)
		if fx and dx*fx+dy*fy>0.94*math.sqrt(dx*dx+dy*dy)
			and D.jelly_path(hero,hpos,goal.x,goal.y,def,filter_fn) then
			D.commit,D.active,D.state,D.last_reason=nil,true,"step","jelly_cross"
			return true
		end
	end

	-- Follow a moving center before it reaches the rim. Use a smaller
	-- release threshold so combat cannot cancel the last part of a step.
	local spotlight_drift = false
	shared.dc_spotlight_active = spot_sz~=nil or (not rush_door and HAZ.light_handoff(def.gt))
	if spot_sz then
		local lx,ly = spotlight_lead(spot_sz)
		local core = light_core(spot_sz,hero)
		local moving = (spot_sz.vx or 0)^2+(spot_sz.vy or 0)^2 > 45^2
		local threshold = D.recentering and 32 or (moving and math.min(60,core) or core)
		if not moving then threshold = core - (D.recentering and 14 or 0) end
		local lead_d = math.sqrt((hx-lx)^2+(hy-ly)^2)
		if q.outside_safe or lead_d > threshold or (spot_d > core and lead_d > 25) then
			spotlight_drift = not q.outside_safe
			if D.commit and ((D.commit.x - lx)^2 + (D.commit.y - ly)^2 > 45 * 45) then
				D.commit = nil
			end
		end
	end
	D.recentering = spotlight_drift or q.outside_safe
	D.moving_light = spot_sz and ((spot_sz.vx or 0)^2+(spot_sz.vy or 0)^2>45^2) or false
	if spot_sz and D.recentering and ctx and ctx.exit_shot and ctx.exit_shot(hero,def.gt,"dc_selfplay") then
		D.commit,D.state,D.last_reason,D.active=nil,"escape",ctx.exit_reason or "release_sharpshooter",true
		return true
	end
	if spot_sz and ctx then
		D.light_until=def.gt+0.40
		if D.recentering and ctx.stop_kisses and ctx.stop_kisses(hero,def.gt) then
			D.commit,last_move_x,last_move_y=nil,nil,nil
			D.state,D.last_reason,D.active,D.issued_step="escape","spotlight_stop_kisses",true,true
			return true
		end
	end

	-- 4b) Proactive Wheel of Wonder Survival & Pocket Positioning:
	-- During Cogliacci's Wheel phase, trade a bit of DPS for proactive movement into spacious open pockets!
	-- Evacuate nearby spawns and anticipate likely crossings without forcing a turn just for being off-center.
	if q.danger <= 0 and not q.outside_safe and can_walk then
		local flying_w, spawn_w, w_ax, w_ay = collect_wheels(def.gt)
		if #flying_w > 0 or #spawn_w > 0 then
			-- A slowed hero needs more room before the first velocity sample.
			-- At 153 speed, 0.22 seconds after release is too little even
			-- for a 60-unit sidestep. Start walking while the wheel spawns.
			local clearance=330+math.max(0,math.min(125,(370-def.ms)*0.62))
			local near_sw, near_d2 = nil, clearance^2
			for i = 1, #spawn_w do
				local h = spawn_w[i]
				local sdx, sdy = hx - h.x, hy - h.y
				local d2 = sdx * sdx + sdy * sdy
				if d2 < near_d2 then near_sw, near_d2 = h, d2 end
			end
			if near_sw then
				q.primary, q.danger, q.max_tier, q.min_tti, q.all_exact_tti = near_sw, 3.0, TIER_LETHAL, 0.25, false
				if near_d2>=310^2 and #flying_w==0 then q.precaution_only=true end
			else
				local cur_wrisk, incoming = wheel_future_risk(hx, hy, def.gt, def.gt, def.hull, flying_w, spawn_w, w_ax, w_ay)
				local arrival=D.wheel_arrival(incoming,hx,hy,def.gt,def.hull)
			if arrival and ((arrival<2.25 and (cur_wrisk>=460 or (not incoming.predicted and cur_wrisk>=275)))
                    or (arrival<3.10 and #flying_w>=3 and not incoming.predicted and cur_wrisk>=225)) then
					local ref_w = flying_w[1] or spawn_w[1]
					q.primary = incoming or {
						sh = "wheel_proj", wheel = true,
						x = ref_w.x, y = ref_w.y, ax = w_ax, ay = w_ay,
						t = TIER_LETHAL, dt = "pure", bkb = true, dmax = 2000,
						label = "wheel_pocket",
					}
					q.danger, q.max_tier, q.min_tti, q.all_exact_tti = 2.5, TIER_LETHAL, arrival or 0.55, false
					q.wheel_count = #flying_w
				end
			end
		end
	end

	-- 4c) Proactive Enraged Sven/Lifestealer Retreat & Pre-Flank:
	-- When Sven (God's Strength) or Lifestealer (Rage) casts faster, step out of his 580u front/close halo BEFORE the fast cone clips us!
	if q.danger <= 0 and not q.outside_safe and can_walk and not rush_door then
		-- Either twin may be threatening even if the nearer one is facing away.
		local enemies=collect_enemies(hero,hpos,false,def.gt) or {}
		local closest=math.huge
		for i=1,enemies and #enemies or 0 do
			local e=enemies[i]
			if e.enraged and not e.is_anchor then
				local dx,dy=hx-e.x,hy-e.y
				local d=math.sqrt(dx*dx+dy*dy)
				local dot=e.fx and d>1 and (dx*e.fx+dy*e.fy)/d or nil
				local front=dot and dot>0.45
				local closing=d>1 and (dx*e.vx+dy*e.vy)/d>75
				local flank=e.ls_rage and NPC.IsRanged and NPC.IsRanged(hero)
					and HAZ.ls_flank(d,dot,closing,def.hp_frac)
				if d<closest and (d<460 or (d<580 and front)) and not flank then
					closest=d
					q.primary = {
						sh = front and "cone" or "circle",
						x = e.x, y = e.y, r = 610, ang = 0.72,
						fx = e.fx or 1, fy = e.fy or 0,
						t = TIER_HEAVY, dt = "phys", bkb = true, cc = false, dmax = 1200,
						label = "enraged_boss",
					}
					q.danger, q.max_tier, q.min_tti, q.all_exact_tti = 2.0, TIER_HEAVY, 0.22, false
					q.max_dout = math.max(120,610-d)
				end
			end
		end
	end

	-- Zero active threats after EHP/BKB filter & comfortably clear -> 0 ms tail! Resume attacking immediately!
	if can_walk and track and (track.hz.anti_clump or 0) > 0 then
		local allies = ally_positions(hero)
		local gap = track.hz.anti_clump - nearest_ally_dist(allies,hx,hy)
		if gap > 0 and track.tti > 0.06 then
			q.spread = math.min(gap,def.ms*track.tti)
			q.anti_clump, q.track_tti, q.allies = track.hz.anti_clump, track.tti, allies
		end
	end
	-- A moving light needs continuous steering. Don't turn a short pause
	-- at its centre into HOLD + a spell while it keeps travelling.
	if spot_sz and (D.moving_light or q.outside_safe) and D.recentering and can_walk and not (track or q.spread)
		and (q.danger<=0 or q.primary==spot_sz) then
		local x,y=spotlight_lead(spot_sz)
		local ok,straight=check_walkable(hx,hy,x,y,hz_z)
		if ok and straight and (x-hx)^2+(y-hy)^2>24^2 then
			local seg=HAZ.eval_segment(hx,hy,x,y,def.gt,def.ms,filter_fn,face_time(hero,x,y,hz_z),WHEEL_ORDER)
			if not seg.outside_safe and not seg.imminent_mid and not seg.guarded and not seg.wheel_hits
				and not seg.blast_hit and seg.end_danger==0 and seg.exposure==0 then
				D.commit,D.state,D.last_reason=nil,"step","spotlight_track"
				D.active=issue_dodge_move(hero,{x=x,y=y,z=hz_z,safe=true},hx,hy,D.last_reason,false,def,filter_fn,q,ctx)
				return D.active
			end
		end
	end
	if spot_sz and ctx and ctx.lifesteal and not (track or q.outside_safe or q.spread or (D.moving_light and D.recentering))
		and D.light_attack_ok(hero,spot_sz,hx,hy)
		and q.danger<=0 and not (ctx_reason=="pchan" or NPC.IsChannellingAbility(hero))
		and ctx.lifesteal(hero,hpos,def.gt,spot_sz) then
		D.commit,last_move_x,last_move_y=nil,nil,nil
		D.state,D.last_reason,D.active="lifesteal","spotlight_satanic",true
		return true
	end
	if q.danger <= 0 and not q.outside_safe and not q.spread and not spotlight_drift then
		if not rush_door and can_walk and not spot_sz and D.edge_window(hpos,def.gt) then
			D.active,D.state,D.last_reason=true,"step","edge_clear"
			return true
		end
		if HAZ.gaze_at and not rush_door and not light and can_walk and ctx_reason=="ok"
			and D.lich_step(hero,hpos,def,ctx,filter_fn) then return true end
		D.commit = nil
		last_move_x, last_move_y, last_move_defer_t = nil, nil, 0
		stall_streak.yield_until, stall_streak.yield_hazard = 0, nil
		if tank_reason then
			D.state = "tank"
			D.last_reason = tank_reason
			D.last_preview = {hx = hx, hy = hy, hz = hz_z, tag = "TANK(" .. tank_reason .. ")", col = COL_TANK, t = os.clock()}
		else
			D.state = "clear"
			D.last_reason = ""
			D.last_preview = nil
		end
		return false
	end

	-- With Arctic Coat a MOVE would only steer the storm. Release CM first.
	local mobile_field,steering=false,false
	if ctx and ctx.cm_mode then mobile_field,steering=ctx.cm_mode(hero) end
	if not mobile_field then
		D.field_walk=nil
		if should_break_channel(q,def) and D.end_field(hero,ctx,q) then return true end
	end

	-- Channel preservation: don't break hero's Freezing Field / Shriek / Illuminate for non-lethal chip!
	if not mobile_field and (NPC.IsChannellingAbility(hero) or ctx_reason == "pchan") and not should_break_channel(q, def) then
		D.state = "tank"
		D.last_reason = "keep_channel"
		D.last_preview = {hx = hx, hy = hy, hz = hz_z, tag = "KEEP CHANNEL", col = COL_TANK, t = os.clock()}
		last_move_x, last_move_y = nil, nil
		return false
	end

	-- Reset stall streak once hero actually breaks free (>115u away, so zombie/creep crowd shoves don't reset it!) or 1.6s passes cleanly
	local clock_tick = os.clock()
	-- A prior bodyblock must not suppress a new urgent escape.
	local urgent_step = can_walk and (q.outside_safe or (q.danger > 0
		and (q.has_cc or q.max_tier >= TIER_HEAVY) and q.min_tti <= 0.60))
	-- A wait to attack a body blocker belongs only to the hazard that caused it.
	if urgent_step or stall_streak.yield_hazard ~= q.primary or clock_tick >= stall_streak.yield_until then
		stall_streak.yield_until, stall_streak.yield_hazard = 0, nil
	end
	if stall_streak.n > 0 then
		local sdx, sdy = hx - stall_streak.x, hy - stall_streak.y
		if (sdx * sdx + sdy * sdy) > 115 * 115 or (clock_tick - stall_streak.last_t) > 1.6 then
			stall_streak.n, stall_streak.yield_until, stall_streak.yield_hazard = 0, 0, nil
		end
	end

	-- Anti-stall & Fast-Path Commit Lock (straight-line sidestep with ZERO zigzag jitter!)
	local fast_commit = nil
	-- A completed step is not a stall. Replan for the next projectile
	-- without marking the last successful direction as blocked.
	if D.commit and ((D.commit.x-hx)^2+(D.commit.y-hy)^2<=22^2 or (D.commit.finish_by and def.gt>D.commit.finish_by)) then
		D.commit=nil
		last_move_x,last_move_y=nil,nil
	end
	if D.commit then
		local t_now = clock_tick
		local remaining = math.sqrt((D.commit.x-hx)^2+(D.commit.y-hy)^2)
		local stall_wait = (def.tethered or def.ms <= 220) and 0.30 or 0.22
		if D.commit.escape and def.ms>220 and not def.tethered then
			stall_wait=math.max(0.16,math.min(0.25,live_lat+0.07))
		end
		local smash=q.primary and (q.primary.landing=="smash" or q.primary.landing=="frog")
		if smash and not def.tethered then
			-- Allow turn + transit on the first sample. Once walking, a shove or
			-- a blocked route costs almost half the windup at the old 360 ms wait.
			local left=q.min_tti-remaining/math.max(1,def.ms)-live_lat
			stall_wait=math.max(0.13,math.min(stall_wait,left+0.07))
		end
		local backwards=(D.commit.progress or smash or D.commit.escape)
			and remaining>(D.commit.remaining or remaining)+28
			and (smash or D.commit.escape or q.has_cc) and not def.tethered
		local blocked_volley=can_walk and not spot_sz and D.volley_blocked(q.primary,def,hx,hy,D.commit)
		if not blocked_volley and remaining < (D.commit.remaining or math.huge) - math.min(16,def.ms*0.08) then
			D.commit.remaining, D.commit.stall_t, D.commit.progress = remaining, t_now, true
		elseif blocked_volley or (can_walk and D.commit.sent and t_now-D.commit.stall_t>(backwards and 0.075 or stall_wait)) then
			D.volley_path=nil
			-- Instant bodyblock breaker: pop Phase Boots / Spider Legs when stalled inside a creep/zombie pack!
			if items_allowed and not def.tethered and NPC.GetItem then
				local mana_p = NPC.GetMana(hero) or 0
				for _, pnm in ipairs({"item_phase_boots", "item_spider_legs"}) do
					local pab = NPC.GetItem(hero, pnm, false)
					if can_cast_ab(pab, mana_p, t_now) and not (shared.item_buff_active and shared.item_buff_active(hero,pab)) then
						local ok_ph,accepted = pcall(Ability.CastNoTarget, pab, false, false, true, DODGER_TAG)
						if ok_ph and accepted~=false then mark_sent(pab, t_now); break end
					end
				end
			end
			-- Append stalled direction (keep last 4 active entries) so L<->R ping-pong NEVER happens!
			local fdx, fdy = D.commit.x - hx, D.commit.y - hy
			local fl = math.sqrt(fdx * fdx + fdy * fdy)
			if fl > 20 then
				local alive = {}
				for si = 1, #stall_dirs do
					if t_now < stall_dirs[si].until_t then alive[#alive + 1] = stall_dirs[si] end
				end
				while #alive >= 4 do table.remove(alive, 1) end
				alive[#alive + 1] = {ux = fdx / fl, uy = fdy / fl, x=hx, y=hy, until_t = t_now + 1.4}
				stall_dirs = alive
			end
			local sdx, sdy = hx - stall_streak.x, hy - stall_streak.y
			if stall_streak.n > 0 and (sdx * sdx + sdy * sdy) <= 115 * 115 and (t_now - stall_streak.last_t) <= 1.5 then
				stall_streak.n = stall_streak.n + 1
			else
				stall_streak.n, stall_streak.x, stall_streak.y = 1, hx, hy
			end
			stall_streak.last_t = t_now
			local heavy_or_cc = (q.max_tier >= TIER_HEAVY or q.has_cc)
			local _, s_blockers = collect_enemies(hero, hpos,false,def.gt,true)
			local close_m = 0
			if s_blockers then
				for bi = 1, #s_blockers do
					local b = s_blockers[bi]
					local bdx, bdy = b.x - hx, b.y - hy
					if bdx * bdx + bdy * bdy <= 155 * 155 then close_m = close_m + 1 end
				end
			end
			-- ONLY allow stall_yield when actually tethered (Tide Anchor) or bodyblocked by >= 2 melee creeps!
			-- On open boss arenas (e.g. Cogliacci tree/edge snag with 0 creeps), yielding disables the dodger into lethal AoEs!
			local can_yield = def.tethered or close_m >= 2
			local yield_lim = def.tethered and 2 or ((q.max_tier >= TIER_LETHAL and q.min_tti <= 0.60) and 3 or 2)
			local shot=D.lane_volley(q.primary) and q.min_tti<=0.65 and not def.tethered
				local will_yield = not urgent_step and not shot and not spot_sz and can_yield and (stall_streak.n >= yield_lim)
			if Log and Log.Write then
				Log.Write(string.format("[DC-Dodger] STALL #%d at (%.0f,%.0f) toward (%.0f,%.0f) -> %s",
					stall_streak.n, hx, hy, D.commit.x, D.commit.y,
					will_yield and "yielding!" or (can_yield and "pivoting!" or "pivoting! (free)")))
			end
			D.commit = nil
			last_move_x, last_move_y = nil, nil
			if will_yield then
				if q.danger > 0 and (heavy_or_cc or q.outside_safe) then
					local used, esc_name = try_defensive_escape(hero, hpos, def, q, nil, items_allowed)
					if used then
						D.state, D.last_reason = "escape", esc_name or "escape"
						D.last_preview = {hx = hx, hy = hy, hz = hz_z, tag = "ESCAPE: " .. tostring(esc_name), col = COL_ESC, t = t_now}
						D.active = true; return true
					end
				end
				stall_streak.yield_hazard = q.primary
				stall_streak.yield_until = t_now + (def.tethered and 0.70 or (heavy_or_cc and 0.25 or 0.45))
				D.state, D.last_reason = "tank", "stall_yield"
				D.last_preview = {hx = hx, hy = hy, hz = hz_z, tag = "STALL YIELD", col = COL_TANK, t = t_now}
				return false
			elseif stall_streak.n >= 2 and q.danger > 0 and q.min_tti <= 0.35 and (heavy_or_cc or q.outside_safe) then
				local used, esc_name = try_defensive_escape(hero, hpos, def, q, nil, items_allowed)
				if used then
					D.state, D.last_reason = "escape", esc_name or "escape"
					D.last_preview = {hx = hx, hy = hy, hz = hz_z, tag = "ESCAPE: " .. tostring(esc_name), col = COL_ESC, t = t_now}
					D.active = true; return true
				end
			end
		end
		if D.commit and can_walk then
			local cdx, cdy = D.commit.x - hx, D.commit.y - hy
			local cd = math.sqrt(cdx * cdx + cdy * cdy)
			if cd >= 12 and cd <= ((q.escape and q.escape.gaoler) and 1240 or 720) and not q.spread then
				local ok_d, clear = check_walkable(hx, hy, D.commit.x, D.commit.y, hz_z)
				local _, c_blockers = collect_enemies(hero, hpos,false,def.gt,true)
				if ok_d and clear and not segment_bodyblocked(hx,hy,D.commit.x,D.commit.y,def.hull,c_blockers) then
					local ft = face_time(hero,D.commit.x,D.commit.y,hz_z)
					local lag=WHEEL_ORDER.lag
					if q.primary and q.primary.wheel then ft,lag=D.wheel_delay(D.commit,hero,def.gt,ft,lag) end
					local cseg = HAZ.eval_segment(hx, hy, D.commit.x, D.commit.y, def.gt, def.ms, filter_fn,ft,
						{lag=lag,look=volley_window(q),other_ms=def.other_ms,forecast_hold=0.55})
					local replan = cseg.forecast_hit
					if q.primary and q.primary.wheel then
						local lanes,spawns = collect_wheels(def.gt)
						local score = wheel_future_risk(D.commit.x,D.commit.y,def.gt+ft+cd/def.ms,def.gt,
							def.hull,lanes,spawns,nil,nil,hx,hy,ft,lag)
						replan = replan or score >= 1800
					end
					if (q.primary and q.primary.frog_fan and cseg.fan_gap and cseg.fan_gap<22)
					or (cseg.bounce_gap and cseg.bounce_gap<0) or (cseg.bounce_slack and cseg.bounce_slack<0)
						or ((q.escape or D.commit.escape) and cseg.escape_gap and cseg.escape_gap<math.min(52,def.ms*0.10)) then replan=true end
					if (cseg.pie_slack and cseg.pie_slack<0) or (cseg.blast_hit and not D.commit.corner) then replan=true end
					if meteor(q.primary) and (cseg.meteor_late or (not D.commit.corner and
					(D.commit.x-q.primary.x)^2+(D.commit.y-q.primary.y)^2 < ((q.primary.r or 275)+def.hull+HAZ.METEOR_PAD)^2)) then replan=true end
				if not replan and D.commit.corner and q.count == 1 and q.primary == D.commit.hazard and cd > 22 then
						fast_commit = {x=D.commit.x,y=D.commit.y,z=hz_z,corner=true,safe=false,t_reach=cd/def.ms+ft}
					elseif not replan and cseg.end_danger == 0 and not cseg.outside_safe and not cseg.imminent_mid
						and (not cseg.wheel_gap or cseg.wheel_gap >= 12) then
						fast_commit = {
							x = D.commit.x, y = D.commit.y, z = D.commit.z or hz_z,
							safe = true, t_reach = cd / def.ms + ft,
						}
					end
				end
			end
		end
	end

	-- During post-stall yield window: keep defensive escapes active for imminent threats, otherwise let selfplay attack/break Anchor!
	if clock_tick < stall_streak.yield_until and not spot_sz and not q.outside_safe then
		if q.danger > 0 and q.min_tti > 0 and q.min_tti <= 0.42 and (q.max_tier >= TIER_HEAVY or q.has_cc) then
			local used, esc_name = try_defensive_escape(hero, hpos, def, q, nil, items_allowed)
			if used then
				D.state, D.last_reason = "escape", esc_name or "escape"
				D.last_preview = {hx = hx, hy = hy, hz = hz_z, tag = "ESCAPE: " .. tostring(esc_name), col = COL_ESC, t = clock_tick}
				D.active = true; return true
			end
		end
		D.state, D.last_reason = "tank", "stall_yield"
		return false
	end

	local best_pt, t_reach = nil, 99
	if resume and (D.commit==c or resume.second) and q.primary and q.primary.wheel then
		best_pt,t_reach=resume,resume.t_reach
	elseif fast_commit then
		best_pt, t_reach = fast_commit, fast_commit.t_reach
	elseif can_walk then
		best_pt, t_reach = find_best_escape(hero, hpos, def, q, filter_fn, ctx, spot_sz)
		if q.outside_safe and spot_sz and not q.spread and (not best_pt or (not best_pt.safe
			and (best_pt.x-spot_sz.x)^2+(best_pt.y-spot_sz.y)^2>(spot_d-18)^2)) then
			local route,why=D.light_entry(hero,hpos,spot_sz,def,filter_fn)
			if route then best_pt,t_reach=route,route.t_reach end
			if not D.light_log or def.gt-D.light_log>0.6 or def.gt<D.light_log then
				D.light_log=def.gt
				if Log and Log.Write then
					Log.Write(string.format("[DC-SpotRoute] %.2f gap=%.0f r=%.0f fallback=%s primary=%s tether=%s",
						def.gt,spot_d,spot_sz.r or 305,route and route.approach or ("blocked."..(why or "none")),
						tostring(q.primary and q.primary.label),tostring(def.tethered)))
				end
			end
		end
	end
	-- The old chase order can still be active when the salvo first appears.
	-- Stop it only if standing here is safe and every reachable step is worse.
	if not def.manual_roshan and predictive_intercept and q.primary and (q.primary.nether_pre or q.primary.guarded or q.primary.bounce or q.primary.landing or q.primary.wheel or (q.primary.sh == "capsule" and q.primary.t >= TIER_HEAVY))
		and not spotlight_drift and (not best_pt or not best_pt.safe) then
		local stay = HAZ.eval_segment(hx,hy,hx,hy,def.gt,def.ms,filter_fn)
		if not stay.outside_safe and not stay.imminent_mid and stay.end_danger == 0 then
			D.commit, D.last_reason = nil, q.primary.wheel and "wheel_wait" or (q.primary.landing and "landing_wait" or "proj_wait")
			D.state = "step"
			D.last_preview = {hx=hx,hy=hy,hz=hz_z,tag=q.primary.wheel and "WAIT: wheel" or (q.primary.landing and "WAIT: landing" or "WAIT: proj"),col=COL_LAZY,t=os.clock()}
			D.active = issue_dodge_move(hero,hpos,hx,hy,D.last_reason,true)
			return D.active
		end
	end
	if q.spread and q.danger == 0 and not spotlight_drift and (not best_pt or not best_pt.safe
		or nearest_ally_dist(q.allies,best_pt.x,best_pt.y) <= nearest_ally_dist(q.allies,hx,hy)) then
		D.state, D.commit, D.last_preview = "clear", nil, nil
		return false
	end
	if best_pt and def.manual_roshan and (best_pt.hold or not D.roshan_path(def,hx,hy,best_pt.x,best_pt.y)) then
		best_pt,t_reach,D.commit=nil,99,nil
	end
	if q.danger>0 and not finishing_commit and not predictive_intercept then
		local walk=best_pt
		local blocked=false
		if mobile_field and steering and should_break_channel(q,def) then
			-- Aghanim + Arctic Coat: try a slow step only with time to verify
			-- the caster actually moved. Otherwise use a displacement spell.
			local last=D.field_walk
			local key=q.primary and (q.primary.id or q.primary.label or q.primary.sh)
			if not last or def.gt<last.t or def.gt-last.t>0.46 or last.h~=key then
				last={x=hx,y=hy,t=def.gt,h=key}
				D.field_walk=last
			end
			local moved=(hx-last.x)^2+(hy-last.y)^2
			blocked=(def.gt-last.t>0.16 and moved<10^2)
			if blocked or q.min_tti<t_reach+live_lat+0.26 then walk=nil end
		end
		local walk_only=q.precaution_only and not q.outside_safe
		if not walk_only and ctx and ctx.mirana_enabled and can_walk and not rush_door and ctx_reason=="ok"
			and D.mirana_escape(hero,hpos,def,q,live_lat,walk,t_reach,ctx.mirana_enabled) then return true end
		if not walk_only and cm and cm_evade(hero,hpos,def,q,ctx,live_lat,walk,t_reach) then return true end
		if not walk_only and items_allowed and can_walk and not rush_door and ctx_reason=="ok"
			and D.force_escape(hero,hpos,def,q,live_lat,walk,t_reach,mobile_field) then return true end
		if not walk_only and items_allowed and can_walk and not rush_door and ctx_reason=="ok"
			and D.harpoon_escape(hero,hpos,def,q,live_lat,walk,t_reach) then return true end
		if not walk_only and items_allowed and not D.cyclone_attempted and D.wheel_lift(hero,hpos,def,q,walk) then return true end
		if mobile_field and steering and should_break_channel(q,def) and (blocked or not walk or not walk.safe)
			and D.end_field(hero,ctx,q) then return true end
	elseif mobile_field and steering and q.outside_safe and D.end_field(hero,ctx,q) then
		return true
	end
	local t_escape = t_reach + margin_s

	-- 5) LAZY DODGE & ATTACK-SWING PRESERVATION:
	--    Whenever ALL threats have 100%-authoritative physics/server timers (`all_exact_tti == true`):
	--    keep attacking & casting until the last safe frame (`t_escape + 0.14s`) — on BOTH bosses AND waves!
	--    Also never cancel the final <= 0.18s of an active attack swing if there is enough TTI left to finish the hit & still escape!
	local incoming_ray = q.primary and q.primary.radial_ray and q.min_tti<3.3
	local urgent_shot = q.escape or HAZ.escape.urgent(q.primary) or q.primary and (q.primary.hook or q.primary.bone_windup or q.primary.rolling or q.primary.slide or q.primary.gush or q.primary.flame or q.primary.charge
		or (q.primary.ranged_shot and q.min_tti <= 0.85))
	local allow_lazy = not meteor(q.primary) and q.all_exact_tti and not incoming_ray and not urgent_shot and not (q.primary and q.primary.wheel)
	local swing_rem = (ctx and tonumber(ctx.swing_rem)) or 0
	local finish_swing = not meteor(q.primary) and not urgent_shot and not incoming_ray and (swing_rem > 0 and swing_rem <= 0.18) and not (q.primary and q.primary.wheel)
		and q.min_tti > 0 and q.min_tti > t_escape + swing_rem + 0.04
	if (allow_lazy or finish_swing) and not D.commit and not q.spread and can_walk and best_pt and best_pt.safe
		and not q.outside_safe and not spotlight_drift and not finishing_commit and not predictive_intercept
		and q.min_tti > 0 and q.min_tti < 10 and (finish_swing or q.min_tti > t_escape + 0.14) then
		local fw = math.max(0.02, q.min_tti - t_escape)
		D.state = "lazy"
		D.pending = {tti = q.min_tti, free_window = fw, pt = best_pt, label = q.primary and q.primary.label or "?"}
		shared.dc_dodger_pending = D.pending
		D.last_reason = finish_swing and "swing" or "lazy"
		last_move_x, last_move_y = nil, nil
		D.last_preview = {
			hx = hx, hy = hy, hz = hz_z, gx = best_pt.x, gy = best_pt.y, gz = best_pt.z,
			tag = string.format("LAZY %dms (DPS!)", math.floor(fw * 1000)),
			col = COL_LAZY, t = os.clock(),
		}
		return false
	end

	-- 6) LAST-MILLISECOND DEFENSIVE ESCAPE: cannot walk out in time OR rooted OR tethered/slowed beyond walk range!
	local has_walk_out = best_pt and best_pt.safe
	local is_tether_break = (q.primary and q.primary.break_tether) == true
	local walk_too_late = (not can_walk)
		or (not has_walk_out and ((is_tether_break and def.hp_frac < 0.55) or (not is_tether_break and (q.min_tti <= 0.35 or q.outside_safe))))
		or (def.tethered and q.min_tti > 0 and q.min_tti <= 0.45 and t_escape > q.min_tti + 0.02)
		or (q.all_exact_tti and not (has_walk_out and q.primary and q.primary.wheel) and q.min_tti > 0 and q.min_tti <= 0.38 and t_escape > q.min_tti + 0.02)

	-- Recentring alone has zero danger. A simultaneous lethal hit still needs a defence.
	if walk_too_late and q.danger > 0 and not finishing_commit and not predictive_intercept
		and not (q.primary and q.primary.self_host)
		and (q.max_tier >= TIER_HEAVY or q.has_cc or q.outside_safe or not can_walk) then
		local used, esc_name = try_defensive_escape(hero, hpos, def, q, best_pt, items_allowed)
		if used then
			D.state = "escape"
			D.last_reason = esc_name or "escape"
			D.last_preview = {
				hx = hx, hy = hy, hz = hz_z,
				gx = best_pt and best_pt.x or nil, gy = best_pt and best_pt.y or nil, gz = best_pt and best_pt.z or nil,
				tag = "ESCAPE: " .. tostring(esc_name), col = COL_ESC, t = os.clock(),
			}
			do
				D.active = true
				return true
			end
		end
	end

	-- Tethered/anchored (MS=100) and physically cannot walk out of a non-lethal spell before impact:
	-- yield control so selfplay breaks the 3-hit Tidehunter Anchor instead of shuffling uselessly!
	if def.tethered and not q.outside_safe and q.max_tier < TIER_LETHAL
		and (not has_walk_out or (q.min_tti > 0 and t_reach > q.min_tti + 0.14)) then
		D.state, D.last_reason, D.commit = "tank", "tether_dps", nil
		D.last_preview = {hx = hx, hy = hy, hz = hz_z, tag = "BREAK ANCHOR", col = COL_TANK, t = os.clock()}
		return false
	end

	-- 7) MINIMUM DPS-PRESERVING SIDESTEP (Frame-0 instant step!)
	if can_walk and best_pt then
		-- Never spam tiny <28u micro-steps when already safely inside Spotlight center!
		if spotlight_drift and q.danger <= 0 and not q.outside_safe then
			local bdx, bdy = best_pt.x - hx, best_pt.y - hy
			if bdx * bdx + bdy * bdy < 28 * 28 then
				D.state, D.commit, D.last_preview = "clear", nil, nil
				return false
			end
		end
		-- Keep the progress timer while following the same destination.
		local same_commit = false
		if D.commit then
			local cdx, cdy = best_pt.x - D.commit.x, best_pt.y - D.commit.y
			same_commit = (cdx * cdx + cdy * cdy <= 16 * 16)
		end
		if same_commit then
			D.commit.continuation=best_pt.continuation
		else
			local t_now = os.clock()
			-- A changing destination isn't progress. Preserve the original turn allowance
			-- across replans until the hero actually moves.
			local prev = D.commit
			local stationary = prev and prev.sent and prev.start_x and (hx-prev.start_x)^2 + (hy-prev.start_y)^2 < 4^2
			D.commit = {
				obs_x=hx,obs_y=hy,obs_t=def.gt,hero=hero,stage=ctx and ctx.encounter or shared.run_stage,
				sent = stationary and prev.sent, retried = stationary and prev.retried,
				start_x = stationary and prev.start_x or hx, start_y = stationary and prev.start_y or hy,
				x = best_pt.x, y = best_pt.y, z = best_pt.z,
				corner = best_pt.corner, hazard = best_pt.corner and q.primary or nil,
				continuation=best_pt.continuation,started=def.gt,initial_dist=math.sqrt((best_pt.x-hx)^2+(best_pt.y-hy)^2),
				escape = (q.escape or HAZ.escape.urgent(q.primary) or (q.primary and (q.primary.charge or q.primary.ranged_shot or q.primary.flame or q.primary.chain_frost or q.primary.ice_shot))) and true or nil,
				radial = q.primary and (q.primary.radial_ray or q.primary.pugna_warning or q.primary.icicle_warning) and q.primary or nil,
				wheel_row = q.primary and q.primary.wheel and not best_pt.safe,
            wheel_until = q.primary and q.primary.wheel and best_pt.safe and def.gt+math.min(1.05,t_reach+0.12) or nil,
				finish_by = def.gt + t_reach + 0.30,
				set_t = t_now, stall_t = stationary and prev.stall_t or t_now + face_time(hero,best_pt.x,best_pt.y,hz_z) + math.min(0.10, math.max(0, live_lat - 0.06)),
				remaining = math.sqrt((best_pt.x-hx)^2+(best_pt.y-hy)^2),
			}
		end
		local tag_txt = spotlight_drift and "SPOTLIGHT"
			or (predictive_intercept and "AVOID" or "DODGE")
		D.last_preview = {
			hx = hx, hy = hy, hz = hz_z, gx = best_pt.x, gy = best_pt.y, gz = best_pt.z,
			tag = tag_txt, col = COL_PREVIEW, t = os.clock(),
		}
		do
			D.state = "step"
			D.active = true
			D.last_reason = best_pt.pugna_path and "pugna_arc" or best_pt.light_route and "spotlight_entry" or spotlight_drift and "spotlight_track" or (q.primary and q.primary.label or "dodge")
			if best_pt.hold then
                D.last_reason=best_pt.pugna_path and "pugna_gap" or "wheel_gap"
                if not NPC.IsRunning(hero) then return true end
            end
            D.active = issue_dodge_move(hero, best_pt, hx, hy, D.last_reason, best_pt.hold, def, filter_fn, q, ctx)
			-- A physically clear path only helps if the movement order was
			-- accepted. Do not retry a denied item here or interrupt a runner.
			if not D.active and items_allowed and not D.cyclone_attempted and not NPC.IsRunning(hero)
				and D.wheel_lift(hero,hpos,def,q,nil) then return true end
			return D.active
		end
	end

	return false
end

-- Draw green preview arrow / state badge in OnDraw (zero entity scans)
function D.draw_preview()
	if not cfg.show_preview then return end
	local pv = D.last_preview
	if not pv or (os.clock() - (pv.t or 0)) > 0.25 then return end
	local p0, v0 = Render.WorldToScreen(Vector(pv.hx, pv.hy, (pv.hz or 0) + 25))
	if pv.gx and pv.gy then
		local p1, v1 = Render.WorldToScreen(Vector(pv.gx, pv.gy, (pv.gz or pv.hz or 0) + 25))
		if (v0 or v1) and p0 and p1 then
			Render.Line(p0, p1, pv.col or COL_PREVIEW, 3.0)
			Render.FilledCircle(p1, 5.5, pv.col or COL_PREVIEW)
			if font and pv.tag then
				Render.Text(font, 12, pv.tag, Vec2(p1.x + 8, p1.y - 8), pv.col or COL_PREVIEW)
			end
		end
	elseif v0 and p0 and font and pv.tag then
		Render.Text(font, 12, pv.tag, Vec2(p0.x - 36, p0.y - 34), pv.col or COL_TANK)
	end
end

function D.reset()
	D.air,D.lift=nil,nil
	D.harp_at=nil
	D.mirana_stopped,D.last_mirana=nil,nil
	D.cyclone_attempted=nil
	if shared.cyclone_until==D.cyclone_until then shared.cyclone_until=nil end
	D.cyclone_until=nil
	D.last_escape_step=nil
	D.intent=nil
	D.difficulty,WHEEL_ORDER.lag,lat_cache.t=nil,WHEEL_DELAY,-1
	D.motion_sample,WHEEL_ORDER.other_ms,D.turn_checked=nil,nil,nil
	D.trample_clear,D.volley_path=nil,nil
	D.force_next,D.field_walk=nil,nil
	D.after_control,D.chain_exit=nil,nil
	D.cm_until,D.cm_probe,D.edge,D.mass_clock,D.meteor_exit=nil,nil,nil,nil,nil
	D.cookie_guard,D.cookie_until,D.cookie_poll,D.light_until=nil,nil,nil,nil
	D.issued_step = false
	D.running = false
	shared.dc_dodger_native_active = false
	D.sync_umbrella(false)
	detour_side, detour_until = 0, 0
	D.state = "idle"
	D.active = false
	D.pending = nil
	D.last_reason = ""
	D.last_preview = nil
	D.commit = nil
	shared.dc_dodger_pending = nil
	D.recentering,D.moving_light,D.light_log = false,false,nil
	shared.dc_spotlight_active = false
	last_hold = false
	last_move_t, last_move_x, last_move_y = 0, nil, nil
	last_move_log_t, last_move_defer_t = 0, 0
	last_escape_t = 0
	escape_sent = {}
	enemy_vel,enemy_snapshot,velocity_sweep={},nil,0
	stall_dirs = {}
	stall_streak = {n = 0, x = 0, y = 0, last_t = 0, yield_until = 0}
	def_cache.f, def_cache.hero, def_cache.d = -1, nil, nil
end
--#endregion
--#region Native control
-- Only one dodger should issue movement orders. Menu widgets can be rebuilt
-- after a config reload, so reacquire by ID without searching every frame.
do
	local controls={
		{path={"General","Main","Dodger","Main","General","Enable"}},
		{path={"Miscellaneous","Other","Dark Carnival","Main","Dodger","Enable Dodger"}},
	}
	local next_check,blocked,retry_until=0,false,0
    local setup_active,verified=false,0
    -- Only switches actually found ON and confirmed OFF belong to this session.
    -- Keep that small receipt across a reload while the native menu is rebuilding.
    local pref=scope.Config
    local saved=0
    if pref and pref.ReadInt then
        local ok,value=pcall(pref.ReadInt,"dc_dodger","restore_mask",0)
        if ok and (value==1 or value==2 or value==3) then
            saved=value
            for i,c in ipairs(controls) do
                if saved==3 or saved==i then c.changed,c.held=true,true end
            end
            retry_until=os.clock()+5
        end
    end
    local function publish(active,ok,replaced)
        local mask=(controls[1].held and 1 or 0)+(controls[2].held and 2 or 0)
        if mask~=saved and pref and pref.WriteInt then
            local wrote,accepted=pcall(pref.WriteInt,"dc_dodger","restore_mask",mask)
            if wrote and accepted~=false then saved=mask end
        end
        local prev=D.umbrella_notice
        if not prev and mask==0 then return end
        local phase=mask==0 and "restored" or not active and "restoring" or ok and "held" or "waiting"
        -- Reopening a native switch is a real change too. Remind the player
        -- if the previous notice has already expired, never once per poll.
        if prev and prev.mask==mask and prev.phase==phase and (not replaced or os.clock()-prev.at<10) then return end
        local ev={mask=mask,phase=phase,at=os.clock()}
        D.umbrella_notice=ev
        if D.on_umbrella_notice then pcall(D.on_umbrella_notice,ev) end
        if Log and Log.Write then
            Log.Write("[DC-Dodger] Umbrella "..phase.." ("..({[0]="released","global","carnival","both"})[mask]..")")
        end
    end
    if saved>0 then publish(false,false) end
    local function apply(control,active)
        if not active and not control.changed then return true end
        local path=control.path
        local w=find_widget(table.unpack(path))
        -- Like the native minigame helpers, some builds omit the Main page.
        -- Keep the exact group and switch names, especially "Enable Dodger".
        if not w then w=find_widget(path[1],path[2],path[3],"",path[5],path[6]) end
        if not w then
            control.state="missing"
            return active or not control.changed
        end
        local enabled=w:Get()
        if type(enabled)~="boolean" then return false end
        if active then
            if enabled then
                -- If Set or the readback throws, retain the duty to restore.
                control.changed=true
                w:Set(false)
                local after=w:Get()
                if after==true then control.changed,control.held=nil,nil end
                if after~=false then return false end
                control.held=true
                return true,true
            end
            if control.changed then control.held=true end
        else
            if not enabled then w:Set(true) end
            if w:Get()~=true then return false end
            control.held,control.changed=nil,nil
        end
        return true
    end
	local function sync(active)
        verified=0
        local ok,replaced=true,false
		for _,c in ipairs(controls) do
            c.state=nil
            local called,matched,toggled=pcall(apply,c,active)
            if toggled then replaced=true end
            if not called or not matched then
                ok=false
                c.state="conflict"
            elseif active and not c.state then
                -- Only a boolean OFF readback counts as a verified switch.
                c.state="off"
                verified=verified+1
            end
		end
        publish(active,ok,replaced)
		return ok
	end
	function D.sync_umbrella(active)
		local t=os.clock()
		if active or setup_active then
            if (D.running or setup_active) and t<next_check then return not blocked end
			next_check=t+0.25
			local was=blocked
			blocked=not sync(true)
			if blocked and not was then Log.Write("[DC-Dodger] Waiting for exclusive control of movement.") end
			return not blocked
		end
		blocked,next_check=false,0
		retry_until=sync(false) and 0 or t+5
	end
	-- The preset and the movement controller share one record of what was
    -- actually changed. A combat reset must not re-enable a second dodger.
    function D.setup_umbrella(active,force)
        if active~=setup_active or force then next_check=0 end
        if active then
            setup_active=true
            local ok=D.sync_umbrella(true)
            return ok,verified,controls[1].state,controls[2].state
        end
        if setup_active then
            setup_active=false
            if not D.running then D.sync_umbrella(false) end
        end
        return true,0
    end
    function D.retry_umbrella_restore()
		if D.running or setup_active or retry_until==0 then return end
		local t=os.clock()
		if t<next_check then return end
        next_check=t+(t>retry_until and 2 or 0.25)
        if sync(false) then retry_until=0 end
    end
    function D.release()
        setup_active=false
        D.reset()
    end
end

function D.set_preview(on)
	cfg.show_preview = on == true
end

-- A cast outside effective range silently creates an engine move order.
-- Reject that cast before charging its cooldown/animation budget in dc_fight.
function D.primal_close(hero,t)
	if not shared.dc_dodger_native_active then return false end
	local p=Entity.GetAbsOrigin(hero)
	return HAZ.escape.primal_close(HAZ.active_list(),p.x,p.y,t)
end

function D.can_cast_at(hero, ab, pt)
	if not shared.dc_dodger_native_active or not pt then return true end
	local p = Entity.GetAbsOrigin(hero)
	local dx, dy = pt.x-p.x, pt.y-p.y
	local dist = math.sqrt(dx*dx+dy*dy)
	if dist < 1 then return true end
	local range = Ability.GetCastRange and Ability.GetCastRange(ab) or 0
	if range > 0 then range = range + (NPC.GetCastRangeBonus and NPC.GetCastRangeBonus(hero) or 0) end
	if dist <= range - 8 then return true end
	if D.active or D.pending or #HAZ.safe_zones()>0 then return false end
	if #HAZ.active_list() == 0 and #HAZ.safe_zones() == 0 then return true end
	local fraction = math.min(1, math.max(32, dist-range+24)/dist)
	local x,y = p.x+dx*fraction,p.y+dy*fraction
	local def = hero_defenses(hero)
	local seg = HAZ.eval_segment(p.x,p.y,x,y,def.gt,def.ms,nil,face_time(hero,x,y,p.z),WHEEL_ORDER)
	if seg.max_danger > 0 or seg.imminent_mid or seg.outside_safe or seg.exposure > 0 then return false end
	local ok, clear = check_walkable(p.x,p.y,x,y,p.z)
	return ok and clear
end

-- Pick a short approach that makes progress even when the direct path crosses
-- a marker. Retain the successful side briefly, but test it against every new hit.
function D.boss_approach(hero,u,reach,previous)
	local p=Entity.GetAbsOrigin(hero)
	local dx,dy=u.x-p.x,u.y-p.y
	local d=math.sqrt(dx*dx+dy*dy)
	if d<=reach or D.active or D.pending or nearest_spotlight(p.x,p.y) then return end
	local def=hero_defenses(hero)
	local _,blocks=collect_enemies(hero,p,false,def.gt)
	local angle=math.atan(dy,dx)
	local length=math.min(280,d-reach+35)
	local sign=previous and previous.npc==u.npc and previous.until_t>def.gt and previous.side or 1
	local function route(a,step,sideways)
		local x,y=p.x+math.cos(a)*step,p.y+math.sin(a)*step
		if not sideways and (x-u.x)^2+(y-u.y)^2>=(d-6)^2 then return end
		local ok,clear=check_walkable(p.x,p.y,x,y,p.z)
		if not ok or not clear or segment_bodyblocked(p.x,p.y,x,y,def.hull,blocks) then return end
		local seg=HAZ.eval_segment(p.x,p.y,x,y,def.gt,def.ms,nil,face_time(hero,x,y,p.z),WHEEL_ORDER)
		if seg.imminent_mid or seg.outside_safe or seg.guarded or seg.wheel_hits or seg.blast_hit
			or seg.bounce or seg.end_danger>0 or seg.exposure>0 then return end
		return Vector(x,y,p.z)
	end
	local direct=route(angle,length)
	if direct then return direct end
	for _,offset in ipairs({0.52,0.95,1.25}) do
		for _,side in ipairs({sign,-sign}) do
			local step=math.min(length,185,d*math.cos(offset))
			local dest=route(angle+offset*side,step)
			if dest then return dest,{npc=u.npc,side=side,until_t=def.gt+0.45} end
		end
	end
	-- A touching blocker can cover the entire forward arc. Allow one
	-- perpendicular step, then require forward progress again.
	if not (previous and previous.npc==u.npc and previous.until_t>def.gt and previous.sideways) then
		for _,side in ipairs({sign,-sign}) do
			local dest=route(angle+side*math.pi/2,112,true)
			if dest then return dest,{npc=u.npc,side=side,until_t=def.gt+0.45,sideways=true} end
		end
	end
end

-- Choose a firing position without chasing beyond the light.
function D.spotlight_action(hero, tx, ty, target)
	local p = Entity.GetAbsOrigin(hero)
	local sz = nearest_spotlight(p.x,p.y)
	if not sz or not tx or not ty then return "wait" end
	local def = hero_defenses(hero)
	local dx,dy = tx-p.x,ty-p.y
	local dist = math.sqrt(dx*dx+dy*dy)
	local range = (NPC.GetAttackRange(hero) or 150) + (NPC.GetAttackRangeBonus and NPC.GetAttackRangeBonus(hero) or 0)
	range = range + melee_hulls(hero,target)
	if not D.light_attack_ok(hero,sz,p.x,p.y) then return "wait" end
	if dist <= range-8 then return "attack" end
	-- At critical health, wait for the nearest target to enter attack range.
	-- Chasing one more hit must never overwrite a tracking step.
	if def.hp_frac<0.42 or D.recentering and (sz.vx or 0)^2+(sz.vy or 0)^2>45^2 then return "wait" end
	local melee = not NPC.IsRanged(hero)
	local radius = math.max(24,light_core(sz,hero)-20)
	if not melee and math.sqrt((tx-sz.x)^2+(ty-sz.y)^2)>radius+range-8 then return "wait" end
	local step = math.min(dist,math.max(28,dist-range+24),def.ms*0.52)
	local best, gain = nil, 12
	local enemies,blockers = collect_enemies(hero,p,false,def.gt)
	local bearing = math.atan(dy,dx)
	for _,angle in ipairs({0,0.42,-0.42,0.85,-0.85,1.25,-1.25}) do
		local x,y = p.x+step*math.cos(bearing+angle),p.y+step*math.sin(bearing+angle)
		local rx,ry = x-sz.x,y-sz.y
		local r = math.sqrt(rx*rx+ry*ry)
		if r > radius then x,y = sz.x+radius*rx/r,sz.y+radius*ry/r end
		local progress = dist-math.sqrt((tx-x)^2+(ty-y)^2)
		local score=progress
		if enemies and #enemies>=3 then score=score+D.melee_pressure(x,y,enemies,def.hp_frac)*0.16 end
		if score > gain and (melee or dist-progress<=range-8 or (not D.moving_light and progress>24)) then
			local ok,clear = check_walkable(p.x,p.y,x,y,p.z)
			if ok and clear and not segment_bodyblocked(p.x,p.y,x,y,def.hull,blockers) then
				local turn = face_time(hero,x,y,p.z)
				local dt = math.min(0.65,turn+math.sqrt((x-p.x)^2+(y-p.y)^2)/def.ms+0.12)
				local fx,fy = x-sz.x-(sz.vx or 0)*dt,y-sz.y-(sz.vy or 0)*dt
				local seg = HAZ.eval_segment(p.x,p.y,x,y,def.gt,def.ms,nil,turn,WHEEL_ORDER)
				if fx*fx+fy*fy <= radius*radius and not seg.outside_safe and not seg.imminent_mid
					and seg.max_danger == 0 and seg.exposure == 0 then
					best,gain = Vector(x,y,p.z),score
				end
			end
		end
	end
	if best then return "move",best end
	return "wait"
end

return D
end
