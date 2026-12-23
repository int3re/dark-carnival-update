return function(scope)
local fight, ready, origin, dist = scope.fight, scope.ready, scope.origin, scope.dist
local mark, has, B_NO_TARGET, cast_route_ok = scope.mark, scope.has, scope.B_NO_TARGET, scope.cast_route_ok
local cast_point, cast_vector, SILENCED, B_AUTOCAST = scope.cast_point, scope.cast_vector, scope.SILENCED, scope.B_AUTOCAST
local MAGIC_IMMUNE, log, rd = scope.MAGIC_IMMUNE, scope.log, scope.rd

-- Ordinary heroes register their own handler. Largo, Invoker and Bex also run between casts.
local hb = {
	DISPATCH = {},
	vac_x = nil, vac_y = nil, vac_t = -99,
	ward_x = nil, ward_y = nil, ward_t = -99,
	shrap_x = nil, shrap_y = nil, shrap_t = -99,
	mine_x = nil, mine_y = nil, mine_t = -99,
	stance_t = -99,
	last_ac_t = -99,
	last_cane_t = -99,
	chan_stop_t = -99,
	clone_micro_t = -99,
	clone_atk_t = -99,
	clone_target = {},
	clone_busy_until = {},
	aw_rune_spawn_t = -99,
	aw_mf_cast_t = -99,
	aw_main_sw_t = -99,
	aw_fields = {},
	summon_micro_t = -99,
	summon_target = {},
	troll_hatchet_t = -99,
}

function hb.reset()
	hb.odds_wait=nil
	hb.support_samples,hb.oracle_edict=nil,nil
	hb.axe_drum,hb.axe_rotor,hb.marci_lift,hb.axe_gather=nil,nil,nil,nil
	hb.axe_last_call,hb.rotor_note=nil,nil
	hb.spear=nil
	hb.ship=nil
	hb.zones={}
	hb.tide_hit,hb.tide_charged=nil,nil
	hb.vac_x, hb.vac_y, hb.vac_t = nil, nil, -99
	hb.hw,hb.void_pull,fight.void_phase=nil,nil,nil
	hb.ward_x, hb.ward_y, hb.ward_t = nil, nil, -99
	hb.shrap_x, hb.shrap_y, hb.shrap_t = nil, nil, -99
	hb.sniper_aim,hb.sniper_retry=nil,nil
	hb.mine_x, hb.mine_y, hb.mine_t = nil, nil, -99
	hb.stance_t = -99
	hb.last_ac_t = -99
	hb.last_cane_t = -99
	hb.sb_ward_at,hb.sb_ward_check=nil,nil
	hb.chan_stop_t = -99
	hb.cm_field, hb.cm_clone, hb.cm_observe, hb.cm_team = nil, nil, nil, nil
	hb.clone_micro_t = -99
	hb.clone_atk_t = -99
	hb.clone_target = {}
	hb.clone_busy_until = {}
	hb.aw_rune_spawn_t = -99
	hb.aw_mf_cast_t, hb.aw_peel_t = -99, nil
	hb.aw_main_sw_t = -99
	hb.aw_fields = {}
	hb.aw_escape,hb.aw_flux_at,hb.aw_trace_t={},nil,nil
	fight.aw_rune_spawn_t,fight.aw_drop=nil,nil
	fight.aw_field = nil
	fight.lc_arena, fight.mars_arena, fight.press_hits = nil, nil, nil
	hb.summon_micro_t = -99
	hb.summon_target = {}
	hb.troll_hatchet_t = -99
	hb.medic_windup_t = -99
	hb.techies_tazer,hb.shell=nil,nil
	hb.techies_flight,hb.techies_mad=nil,nil
end

function hb.valid_ab(ab)
	if not ab then return false end
	if Entity.IsAbility then
		local ok, is_a = pcall(Entity.IsAbility, ab)
		if not (ok and is_a) then return false end
	end
	return true
end

function hb.find_ab(hero, names, allow_fn)
	for i = 1, #names do
		local ab = NPC.GetAbility(hero, names[i])
		-- The base button and the event replacement may coexist in the same slot.
		-- A user veto on the first live button must not fall through to its alias.
		if hb.valid_ab(ab) and (Ability.GetLevel(ab) or 0)>0 and not Ability.IsHidden(ab)
			and (not Ability.IsActivated or Ability.IsActivated(ab)~=false) then
			if allow_fn and allow_fn(ab) == false then return nil end
			return ab
		end
	end
	return nil
end

function hb.ready_ok(hero, ab, ctx, ignore_cast_limit)
	if not ab or not ready(hero, ab, ctx) or fight.hold_damage(ab,ctx) then return false end
	local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
	if not ignore_cast_limit and ctx and ctx.max_cast_point and cp > ctx.max_cast_point then return false end
	if ctx and ctx.free_window and not fight.fits_before_dodge(hero,ab,ctx.free_window) then return false end
	if ctx and ctx.boss_fight and not fight.boss_spell_ok(ctx,ab,cp) then return false end
	return true, cp
end

function hb.ab_beh(ab)
	return Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab) or 0
end

function hb.ab_range(hero, ab, fallback)
	local base = Ability.GetCastRange(ab) or 0
	if base <= 0 then base = fallback or 0 end
	return base > 0 and (base + (NPC.GetCastRangeBonus(hero) or 0)) or 0
end

function hb.has_mod(hero, mod_name)
	return NPC.HasModifier(hero, mod_name)
end

function hb.enemies_in(units, px, py, r)
	local n, score = 0, 0
	local r2 = r * r
	for i = 1, #units do
		local u = units[i]
		local dx, dy = u.x - px, u.y - py
		if dx * dx + dy * dy <= r2 then
			n = n + 1
			score = score + (u.weight or 1)
		end
	end
	return n, score
end

-- A blocked heal must not suppress a protective spell or an offensive cast.
function fight.can_heal(unit)
	local prop=Enum.ModifierFunction and Enum.ModifierFunction.MODIFIER_PROPERTY_DISABLE_HEALING
	if prop and NPC.GetModifierProperty then
		local ok,value=pcall(NPC.GetModifierProperty,unit,prop)
		if ok and type(value)=="number" and value>0 then return false end
	end
	return true
end

-- Rank both the caster and allies. Do not spend two emergency saves on the same unit.
function hb.urgent_save(hero,ctx,rng,cloak,spell)
	local pick,best
	local dodge=spell and not scope.fight.brawl and scope.use("assets.dc_dodger")
	local deadline
	local function can_land(tti)
		if not deadline then
			local lag=0.045
			if NetChannel and NetChannel.GetAvgLatency then
				local ok,value=pcall(NetChannel.GetAvgLatency,0)
				if ok and type(value)=="number" and value>=0 then lag=value end
			end
			deadline=(Ability.GetCastPoint(spell,false) or 0.30)+lag
		end
		return tti>=deadline
	end
	for _,a in ipairs(hb.support_rows(hero,ctx)) do
		if a.d<=rng and not hb.graved(a.unit) and not hb.promised(a.unit) then
			-- Escalate only a forecast we can beat. With no usable forecast,
			-- retain the health / recent damage policy, including emergencies.
			local tti=dodge and dodge.lethal_impact and dodge.lethal_impact(a.unit,ctx.diff)
			if tti and can_land(tti) then
				local sc=4-tti
				if not best or sc>best then pick,best=a.unit,sc end
			end
			local stunned=NPC.IsStunned(a.unit)
			local danger=a.near>0 or a.drop>=0.02 or (#ctx.units>0 and stunned)
			local risk=a.hp-math.min(0.19,a.drop*0.70)
			-- A low but stable ally between waves needs healing, not a long cooldown.
			if (danger or (a.hp<0.20 and #ctx.units>0)) and (a.hp<0.34 or risk<0.27 or (cloak and a.near>=3 and a.hp<0.39)) then
				local sc=1-risk+math.min(3,a.near)*0.04+(stunned and 0.1 or 0)
				if not best or sc>best then pick,best=a.unit,sc end
			end
		end
	end
	return pick
end

function hb.best_ally(hero, rng, mode, units)
	local hx, hy = origin(hero)
	local team = Entity.GetTeamNum(hero)
	local all_h = fight.heroes()
	local best, best_v = nil, -99999
	for i = 1, #all_h do
		local a = all_h[i]
		if a ~= hero and Entity.IsAlive(a) and not Entity.IsDormant(a) and not (NPC.IsIllusion(a) or fight.is_double(a))
			and Entity.GetTeamNum(a) == team and not NPC.HasState(a, Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then
			local ax, ay = origin(a)
			local d = dist(hx, hy, ax, ay)
			if rng <= 0 or d <= rng then
				local ahp = Entity.GetHealth(a) / math.max(1, Entity.GetMaxHealth(a))
				if mode == "hurt" then
					local pressure = units and hb.enemies_in(units, ax, ay, 420) or 0
					local sc = (1.0 - ahp)*100 - d*0.003 + math.min(pressure,3)*2
					if ahp <= 0.30 then sc = sc+15 end
					if sc > best_v then best_v, best = sc, a end
				elseif mode == "mana" then
					local mxm = NPC.GetMaxMana(a) or 0
					if mxm > 0 then
						local amp = (NPC.GetMana(a) or 0) / mxm
						local sc = (1.0 - amp) * 100 - d * 0.01
						if sc > best_v then best_v, best = sc, a end
					end
				elseif mode == "frontline" then
					local near_n = units and hb.enemies_in(units, ax, ay, 420) or 0
					local sc = near_n * 10 + (1.0 - ahp) * 5 - d * 0.005
					if sc > best_v then best_v, best = sc, a end
				end
			end
		end
	end
	return best
end

function hb.hero_forward(hero)
	local ok_r, rot = pcall(Entity.GetRotation, hero)
	if not (ok_r and rot and rot.GetForward) then return nil, nil end
	local ok_f, fwd = pcall(rot.GetForward, rot)
	if not (ok_f and fwd) then return nil, nil end
	local fl = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
	if fl < 0.001 then return nil, nil end
	return fwd.x / fl, fwd.y / fl
end

-- Keep rejected actions local to this decision. Never consume a cooldown
-- or run the same rejected order through the generic fallback.
local function rejected(ab,ctx)
	ctx.rejected=ctx.rejected or {}
	ctx.rejected[ab]=true
	return false
end

function hb.cast_nt(ab, ctx)
	if ctx.free_window and not fight.fits_before_dodge(ctx.hero,ab,ctx.free_window) then return rejected(ab,ctx) end
	local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
	local flags = hb.ab_beh(ab)
	if Ability.CastNoTarget(ab, false, ctx.push == true, true, ctx.tag) == false then return rejected(ab,ctx) end
	mark(ab)
	ctx.cast_name = Ability.GetName(ab)
	return true, cp, (cp <= 0.03 and has(flags, B_NO_TARGET) and not has(flags, 128))
end

function hb.cast_tgt(ab, tgt, ctx)
	local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
	if not fight.target_ready(ctx,ab,tgt) or not cast_route_ok(ctx.tag, ab, Entity.GetAbsOrigin(tgt)) then return rejected(ab,ctx) end
	if Ability.CastTarget(ab, tgt, false, ctx.push == true, true, ctx.tag) == false then return rejected(ab,ctx) end
	mark(ab)
	ctx.cast_name = Ability.GetName(ab)
	return true, cp, false
end

function hb.cast_pos(ab, x, y, ctx)
	local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
	if not cast_point(ab, x, y, ctx) then return rejected(ab,ctx) end
	ctx.cast_name = Ability.GetName(ab)
	return true, cp, false
end

function hb.cast_vec(ab, sx, sy, ex, ey, ctx)
	local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
	if cast_vector(ab, sx, sy, ex, ey, ctx) then
		ctx.cast_name = Ability.GetName(ab)
		return true, cp, false
	end
	return rejected(ab,ctx)
end

-- Vector-targeted UNIT spell (e.g. Marci Rebound / marci_companion_run):
-- sends VECTOR_TARGET_POSITION to landing point (ex, ey), then CAST_TARGET on anchor unit `tgt`.
function hb.cast_vec_tgt(ab, tgt, ex, ey, ctx)
	local player = ctx.player or Players.GetLocal()
	if not player or not fight.live_target(ctx.hero,tgt) or not cast_route_ok(ctx.tag, ab, Entity.GetAbsOrigin(tgt)) then return rejected(ab,ctx) end
	local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
	local hz = Entity.GetAbsOrigin(ctx.hero).z
	local ep = Vector(ex, ey, hz)
	local push = ctx.push == true
	local v_ord = (Enum and Enum.UnitOrder and Enum.UnitOrder.DOTA_UNIT_ORDER_VECTOR_TARGET_POSITION) or 30
	if Player.PrepareUnitOrders(player, v_ord, nil, ep, ab,
		Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, ctx.hero, false, false, push, true, ctx.tag)==false then return rejected(ab,ctx) end
	if Player.PrepareUnitOrders(player, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET, tgt, Vector(0, 0, 0), ab,
		Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, ctx.hero, false, false, push, true, ctx.tag)==false then return rejected(ab,ctx) end
	mark(ab)
	ctx.cast_name = Ability.GetName(ab)
	return true, cp, false
end

-- Generic AutoCast enforcer for attack-modifier heroes (Mirana Celestial Quiver, Slark Saltwater Shiv, Kunkka Tidebringer, etc.)
-- Skips alt-cast mobility/point spells (e.g. Lina Dragon Wings alt-cast dive, Hoodwink Acorn, Snapfire Cookie)!
hb.SKIP_AUTOCAST = {
	"kunkka_x_marks_the_spot", "kunkka_return",
	"dragon_slave", "acorn_shot", "firesnap_cookie", "culling_blade", "grapple", "spear",
	"timber_chain", "celestial_hammer", "rebound", "companion_run", "blast_off", "suicide",
}

function fight.ensure_autocasts(hero, ctx, allow_fn)
	if ctx and (ctx.dodge_only or ctx.dodge_pending) then return false end
	if not hero or not Entity.IsAlive(hero) or NPC.HasState(hero, SILENCED) then return false end
	local t = GameRules.GetGameTime()
	if t < hb.last_ac_t then hb.last_ac_t = -99 end
	if t - hb.last_ac_t < 1.0 then return false end
	if (ctx and ctx.mana or 1) < 0.12 then return false end
	hb.last_ac_t = t
	if not Ability.GetAutoCastState or not Ability.ToggleMod then return false end
	for i = 0, 9 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and hb.valid_ab(ab) and (Ability.GetLevel(ab) or 0) > 0 and not Ability.IsHidden(ab) then
			local beh = hb.ab_beh(ab)
			if type(B_AUTOCAST) == "number" and B_AUTOCAST > 0 and has(beh, B_AUTOCAST)
				and (not Ability.IsActivated or Ability.IsActivated(ab)~=false)
				and (not allow_fn or allow_fn(ab)~=false) then
				local ok_n, an = pcall(Ability.GetName, ab)
				local anl = (ok_n and type(an) == "string") and an:lower() or ""
				local skip_ac = false
				for si = 1, #hb.SKIP_AUTOCAST do
					if anl:find(hb.SKIP_AUTOCAST[si], 1, true) then skip_ac = true; break end
				end
				if skip_ac then
					-- Ensure dangerous dive alt-cast (e.g. Lina Dragon Wings) stays OFF!
					local ok_s, st = pcall(Ability.GetAutoCastState, ab)
					if ok_s and st and anl:find("dragon_slave", 1, true) then
						local ok,result=pcall(Ability.ToggleMod, ab, false, ctx and ctx.push == true or false, true, (ctx and ctx.tag) or "dc_ac")
						return ok and result~=false
					end
				else
					local ok_s, st = pcall(Ability.GetAutoCastState, ab)
					if ok_s and not st then
						local ok,result=pcall(Ability.ToggleMod, ab, false, ctx and ctx.push == true or false, true, (ctx and ctx.tag) or "dc_ac")
						return ok and result~=false
					end
				end
			end
		end
	end
	return false
end

-- 60 Hz safety cancel / early release / steering for channeled spells (CM + Arctic Coat, Hoodwink, Snapfire, Mirana, Windranger, Oracle)
function fight.check_channel_stop(hero, tag, push, danger_fn)
	if not hero or not Entity.IsAlive(hero) then return false end
	local hname = (NPC.GetUnitName(hero) or ""):lower()
	local is_cm_ff = hname:find("crystal_maiden", 1, true) and (NPC.HasModifier(hero, "modifier_crystal_maiden_freezing_field")
		or NPC.HasModifier(hero, "modifier_crystal_maiden_freezing_field_dc"))
	if not NPC.IsChannellingAbility(hero) and not is_cm_ff then return false end
	local t = GameRules.GetGameTime()
	if t < hb.chan_stop_t then hb.chan_stop_t = -99 end

	if t - hb.chan_stop_t < 0.12 then return false end

	local pos = Entity.GetAbsOrigin(hero)
	local hx, hy = pos.x, pos.y
	local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
	local in_hazard = danger_fn and (danger_fn(hx, hy) or 0) > 0
	local magic_imm = NPC.HasState(hero, MAGIC_IMMUNE)

	if hname:find("crystal_maiden", 1, true) then
		return hb.cm_channel(hero,pos,t,tag,push,in_hazard,hp < 0.30 and not magic_imm)
	end

	if hname:find("hoodwink",1,true) then
		return hb.hoodwink_release(hero,pos,t,tag,push,in_hazard,hp)
	end

	-- 3) Snapfire / Mirana (Starcaller's Sight) / Windranger (Powershot) / Oracle (Fortune's End):
	--    stop channel on lethal ground hazard or melee swarm at low HP!
	if hname:find("snapfire", 1, true) or hname:find("mirana", 1, true)
		or hname:find("windrunner", 1, true) or hname:find("oracle", 1, true) then
		local units = fight.enemies(hero, pos, 290)
		if in_hazard or (hp < 0.30 and not magic_imm) or (#units > 0 and hp < 0.50) then
			local player = Players.GetLocal()
			if player then
				if Player.PrepareUnitOrders(player, Enum.UnitOrder.DOTA_UNIT_ORDER_STOP, nil, Vector(0, 0, 0), nil,
					Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, hero, false, false, push == true, true, tag or "dc_chan")==false then return false end
				hb.chan_stop_t = t
				log("chan_stop:", hname)
				if rd and rd.shared and rd.shared.think_log then
					rd.shared.think_log("CHAN", "stop:" .. hname, "60Hz Отменил ченнел (" .. hname:gsub("^npc_dota_hero_", "") .. ") из-за угрозы/лоу-HP", 1.0)
				end
				return true
			end
		end
	end
	return false
end

--- Main dedicated hero combat brain entry point.
--- Returns: fired (boolean), cast_point (number), instant_nt (boolean)
-- Only support spells may claim idle frames. Combat still owns all offensive actions.
hb.SUPPORT={}
function fight.support_idle(hero,key,ctx,allow_fn)
	local fn=hb.SUPPORT[key]
	if not fn or #ctx.units>0 or ctx.dodge_pending or ctx.dodge_only or ctx.exit_rush
		or fight.brawl or not Entity.IsAlive(hero) or NPC.HasState(hero,SILENCED) then return false end
	ctx.idle_support=true
	return fn(hero,ctx,allow_fn)
end

function fight.hero_brain_step(hero, ctx, allow_fn)
	if not hero or not Entity.IsAlive(hero) or NPC.HasState(hero, SILENCED) or #ctx.units == 0 then
		return false, 0, false
	end
	ctx.rejected,ctx.cast_name,ctx.aim_log=nil,nil,nil
	fight.ensure_autocasts(hero, ctx, allow_fn)
	local hname = (NPC.GetUnitName(hero) or ""):lower()
	local key = hname:gsub("^npc_dota_hero_", ""):gsub("_dc$", "")
	local fn = hb.DISPATCH[key]
	if not fn then return false, 0, false end
	local fired, cp, inst = fn(hero, ctx, allow_fn)
	if fired then
		return true, cp or 0.15, inst == true
	end
	return false, 0, false
end

fight.brain_resets[3] = hb.reset



scope.hb = hb
end
