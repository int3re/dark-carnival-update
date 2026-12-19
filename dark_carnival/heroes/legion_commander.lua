return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local dist, has, B_UNIT, B_POINT = scope.dist, scope.has, scope.B_UNIT, scope.B_POINT
local B_NO_TARGET, MUTED, ready, mark = scope.B_NO_TARGET, scope.MUTED, scope.ready, scope.mark
local cast_route_ok, special, is_dc_boss_name, MAGIC_IMMUNE = scope.cast_route_ok, scope.special, scope.is_dc_boss_name, scope.MAGIC_IMMUNE

function fight.lc_item_managed(iname)
	return iname == "item_berserkers_sabatons"
		or iname == "item_armlet"
		or iname == "item_phase_boots"
		or iname == "item_satanic"
		or iname == "item_blade_mail"
		or iname == "item_ristuls_devotion"
		or iname == "item_crimson_guard"
		or iname == "item_pipe"
		or iname == "item_black_king_bar"
		or iname == "item_shivas_guard"
		or iname == "item_watchers_gaze"
		or iname == "item_manta"
		or iname == "item_harpoon"
		or iname == "item_mask_of_madness"
end

function fight.legion_burst_items(hero, ctx, allow_fn, spell_enabled)
	if not hero or not ctx or not ctx.units or #ctx.units == 0 then return 0, nil end
	if ctx.items_enabled==false or ctx.dodge_only or NPC.IsStunned(hero) or NPC.HasState(hero, MUTED) then return 0, nil end
	local hx, hy = origin(hero)
	local units = ctx.units
	local focus = ctx.focus or fight.nearest(hx, hy, units)
	local d_foc = focus and dist(hx, hy, focus.x, focus.y) or 9999
	local n350 = hb.enemies_in(units, hx, hy, 350)
	local n600 = hb.enemies_in(units, hx, hy, 600)
	local n950 = hb.enemies_in(units, hx, hy, 950)
	if n950 == 0 and d_foc > 1150 then return 0, nil end

	local fired, first_nm = 0, nil
	local mana=fight.order_mana(hero,ctx)
	local function can_use(iname, panic)
		local it = NPC.GetItem(hero, iname, true)
		if not it then return nil end
		local spec = fight.item_spec(it)
		if allow_fn and spec and not allow_fn(iname, spec, panic) then return nil end
		if not ready(hero,it,ctx) or fight.item_buff_active(hero,it) or (Ability.IsPassive and Ability.IsPassive(it)) then return nil end
		return it
	end
	local function fire_nt(iname, panic)
		if fired >= 3 then return false end
		local it = can_use(iname, panic)
		if not it then return false end
		if Ability.CastNoTarget(it, false, ctx.push == true, true, ctx.tag)==false then return false end
		mark(it)
		mana=fight.burst_spent(hero,ctx,it,mana)
		fired = fired + 1
		if not first_nm then first_nm = iname end
		return true
	end
	local function fire_toggle_on(iname)
		if fired >= 3 then return false end
		if fight.ext_armlet_active and fight.ext_armlet_active(iname) then return false end
		local it = can_use(iname)
		if not it or (Ability.GetToggleState and Ability.GetToggleState(it)) then return false end
		if Ability.Toggle(it, false, ctx.push == true, true, ctx.tag)==false then return false end
		mark(it)
		mana=fight.burst_spent(hero,ctx,it,mana)
		fired = fired + 1
		if not first_nm then first_nm = iname end
		return true
	end

	-- Reserve the three instant orders for survival before boots and damage.
	-- Satanic: pop only when actually in melee range so Moment of Courage + right-clicks heal to 100%
	if (ctx.hp or 1) <= 0.58 and fight.can_drain(hero,units) then
		fire_nt("item_satanic")
	end
	-- BKB when trapped, low HP in heavy pack, or low HP on boss
	local immune = NPC.HasState(hero, MAGIC_IMMUNE)
	if not immune and (
		(ctx.trapped and (ctx.hp or 1) < 0.72)
		or ((ctx.hp or 1) < 0.44 and n600 >= 3)
		or (ctx.big and (ctx.hp or 1) < 0.55 and d_foc <= 600)
	) then
		immune = fire_nt("item_black_king_bar", true)
	end
	-- Manta Style: save the dispel when BKB has already covered the emergency
	local is_rooted = (Enum and Enum.ModifierState and Enum.ModifierState.MODIFIER_STATE_ROOTED
		and NPC.HasState(hero, Enum.ModifierState.MODIFIER_STATE_ROOTED)) == true
	if not immune and (is_rooted or (ctx.trapped and ctx.hp < 0.55)) then
		fire_nt("item_manta", true)
	end
	-- Berserker's Sabatons / Armlet toggle ON while fighting healthy
	if (ctx.hp or 1) >= 0.24 and (n600 >= 1 or d_foc <= 750) then
		fire_toggle_on("item_berserkers_sabatons")
		fire_toggle_on("item_armlet")
	end
	-- Phase Boots: pop for gap-close, body-phasing in packs, or armor while brawling
	if (d_foc >= 220 and d_foc <= 1150) or n350 >= 2 or ctx.kiting or (ctx.hp or 1) < 0.78 then
		fire_nt("item_phase_boots")
	end
	-- Blade Mail / Ristul's Devotion / Crimson Guard / Pipe / Shiva's Guard / Watcher's Gaze
	if n350 >= 2 or ctx.trapped or (n350 >= 1 and ((ctx.hp or 1) < 0.74 or ctx.big)) then
		fire_nt("item_blade_mail")
	end
	if n600 >= 2 or ctx.trapped or ctx.big or (n600 >= 1 and (ctx.hp or 1) < 0.78) then
		fire_nt("item_ristuls_devotion")
		fire_nt("item_crimson_guard")
		fire_nt("item_pipe")
	end
	if n600 >= 2 or (ctx.big and d_foc <= 650) or ctx.trapped then
		fire_nt("item_shivas_guard")
		fire_nt("item_watchers_gaze")
	end
	-- Harpoon: instant gap-close pull onto priority target/boss out of melee range
	if fired < 3 and not ctx.kiting and not ctx.dodge_pending and not ctx.exit_rush and not ctx.spotlight
		and (ctx.hp or 1) >= 0.40 and fight.volley_target(focus) and fight.safe_dash(ctx,focus.x,focus.y)
		and d_foc >= 270 and d_foc <= 720 then
		local harp = can_use("item_harpoon")
		if harp and d_foc<=hb.ab_range(hero,harp,720) and cast_route_ok(ctx.tag, harp, Entity.GetAbsOrigin(focus.npc))
			and fight.target_order(ctx,harp,focus.npc)~=false then
			mark(harp)
			mana=fight.burst_spent(hero,ctx,harp,mana)
			fired = fired + 1
			if not first_nm then first_nm = "item_harpoon" end
		end
	end
	-- Mask of Madness: ONLY when PTA, Overwhelming Odds & Gladiators Unite are all on CD/unavailable
	if fired < 3 and not ctx.dodge_pending and not ctx.exit_rush and not ctx.trapped and not ctx.spotlight
		and (n350 >= 1 or d_foc <= 320) and (ctx.hp or 1) >= 0.48 and not ctx.kiting
		and NPC.GetItem(hero, "item_mask_of_madness", true) then
		local pta_m = hb.find_ab(hero, {"legion_commander_press_the_attack"}, spell_enabled)
		local oo_m = hb.find_ab(hero, {"legion_commander_overwhelming_odds_dc", "legion_commander_overwhelming_odds"}, spell_enabled)
		local ult_m = hb.find_ab(hero, {"legion_commander_gladiators_unite"}, spell_enabled)
		local spells_ready = (pta_m and ready(hero, pta_m)) or (oo_m and ready(hero, oo_m))
			or (ult_m and ready(hero, ult_m) and precious_ok(ctx))
		if not spells_ready then
			fire_nt("item_mask_of_madness")
		end
	end
	return fired, first_nm
end

local function eligible(u)
	return u.visible ~= false and not u.decoy and not u.attack_only and not u.prio_destroy
		and u.npc and Entity.IsAlive(u.npc) and (u.hp or 1) > 0
end

-- A high weight, captain, ancient or lone hero does not make an encounter boss.
local function stage_boss(u)
	local name = u.name or NPC.GetUnitName(u.npc) or ""
	return NPC.IsBoss(u.npc) or scope.is_dc_boss_name(name)
		or name:find("dark_carnival_boss", 1, true) or name:find("puppet_king", 1, true)
end

local function control(unit)
	local m = Enum.ModifierState
	local function state(flag) return flag and NPC.HasState(unit, flag) end
	if NPC.IsStunned(unit) or state(m.MODIFIER_STATE_HEXED) or state(m.MODIFIER_STATE_FEARED)
		or state(m.MODIFIER_STATE_TAUNTED) then return 4 end
	if state(m.MODIFIER_STATE_SILENCED) or state(m.MODIFIER_STATE_ROOTED) then return 3 end
	if state(m.MODIFIER_STATE_DISARMED) then return 2 end
	return 0
end

-- Strong dispel takes priority over routine regeneration. Never chase an ally to cast.
function fight.legion_rescue(hero, ctx, allow_fn)
	local pta = hb.find_ab(hero, {"legion_commander_press_the_attack"}, allow_fn)
	if not pta or not ready(hero, pta) then return false end
	local hx, hy = origin(hero)
	local range = hb.ab_range(hero, pta, 700)
	local team = Entity.GetTeamNum(hero)
	local best, score, urgent
	local pyre=fight.has_relic(hero,"pyrebrand") and not ctx.exit_rush and not ctx.dodge_pending
	local function consider(mate)
		if not Entity.IsAlive(mate) or Entity.IsDormant(mate) or Entity.GetTeamNum(mate) ~= team
			or (NPC.IsIllusion(mate) or fight.is_double(mate)) or NPC.HasState(mate, Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then return end
		local x, y = origin(mate)
		if dist(hx, hy, x, y) > range then return end
		local hp = Entity.GetHealth(mate) / math.max(1, Entity.GetMaxHealth(mate))
		local cc = control(mate)
		if cc==0 and hb.has_mod(mate,"modifier_legion_commander_press_the_attack") then return end
		local pressure = ctx.units and hb.enemies_in(ctx.units,x,y,420) or 0
		local burn=0
		if pyre and ctx.units then
			local contact=hb.enemies_in(ctx.units,x,y,600)
			if contact>=2 or (contact==1 and ctx.focus and (ctx.focus.big or stage_boss(ctx.focus))
				and dist(x,y,ctx.focus.x,ctx.focus.y)<=600) then
				local regen=math.max(0,NPC.GetHealthRegen and NPC.GetHealthRegen(mate) or 0)
				burn=(regen+0.01*Entity.GetMaxHealth(mate))*math.min(6,contact)
			end
		end
		if cc==0 and hp>0.65 and (burn==0 or (ctx.mana or 1)<0.28) then return end
		local rank = cc * 2 + (hp <= 0.25 and 3 or 0) + 1 - hp + math.min(pressure,3)*0.04
		if hp>0.65 and cc==0 then rank=0.28*burn/(burn+80) end
		if not best or rank > score then best, score, urgent = mate, rank, cc > 0 or hp <= 0.25 end
	end
	consider(hero)
	for _, mate in ipairs(fight.heroes()) do if mate ~= hero then consider(mate) end end
	if not best or (not urgent and ctx.max_cast_point and (Ability.GetCastPoint(pta, false) or 0) > ctx.max_cast_point) then return false end
	local beh = hb.ab_beh(pta)
	if has(beh, B_POINT) and not has(beh, B_UNIT) then
		local x, y = origin(best)
		return hb.cast_pos(pta, x, y, ctx)
	end
	return hb.cast_tgt(pta, best, ctx)
end

-- Count actual predicted centers, without the hull allowance used for damaging spells.
local function cluster(hero, units, radius, reach, delay)
	local hx, hy = origin(hero)
	local group = {}
	for _, u in ipairs(units) do
		if eligible(u) then
			group[#group+1] = {x=u.x+(u.vx or 0)*delay, y=u.y+(u.vy or 0)*delay,
				vx=0, vy=0, hull=0, source=u,
				weight=(u.name or ""):find("captain",1,true) and 2 or 1}
		end
	end
	if #group == 0 then return end
	local x,y,_,hits = fight.best_circle(hx,hy,group,radius,reach,0,nil,true)
	if not x or hits == 0 then return end
	local sx, sy, boss = 0, 0, false
	for _, p in ipairs(group) do
		if dist(x,y,p.x,p.y) <= radius then
			sx, sy = sx + p.x, sy + p.y
			if hits == 1 then boss = stage_boss(p.source) end
		end
	end
	-- Center the ring on the pack when that preserves every hit and our own margin.
	local mx, my = sx / hits, sy / hits
	local scale = math.min(1, reach / math.max(1, dist(hx,hy,mx,my)))
	mx, my = hx + (mx-hx)*scale, hy + (my-hy)*scale
	for _, p in ipairs(group) do
		if dist(x,y,p.x,p.y) <= radius and dist(mx,my,p.x,p.y) > radius then return x,y,hits,boss end
	end
	return mx,my,hits,boss
end

function hb.legion(hero, ctx, allow_fn)
	local units = ctx.units
	local saved, cp, instant = fight.legion_rescue(hero, ctx, allow_fn)
	if saved then return true, cp, instant end
	if not units or #units == 0 then return false end
	local t = GameRules.GetGameTime()
	local active = fight.lc_arena and fight.lc_arena.owner==hero and t < fight.lc_arena.until_t
	local ult = hb.find_ab(hero, {"legion_commander_gladiators_unite","legion_commander_gladiators_unite_dc"}, allow_fn)
	-- Establish the arena before using AoE, so kills can earn permanent damage.
	if #units>=4 and ult and not active and not ctx.exit_rush and not ctx.dodge_pending
		and not ctx.kiting and (not ctx.wave_left or ctx.wave_left>1.5) and ready(hero,ult) then
		local delay = Ability.GetCastPoint(ult, false) or 0.3
		if not ctx.max_cast_point or delay <= ctx.max_cast_point then
			local r = special(ult, {"radius", "arena_radius"})
			if r < 280 or r > 900 then r = 625 end
			local reach = math.max(0, math.min(hb.ab_range(hero, ult, 500) - 8, r - 125))
			local x,y,count = cluster(hero, units, r - 42, reach, delay)
			if x and count>=4 and hb.future_hits(units,x,y,r,delay+0.45)>=3 then
				local duration = special(ult, {"duration"})
				if duration < 3 or duration > 25 then duration = 12 end
				local ok, cast, inst = hb.cast_pos(ult, x, y, ctx)
				if ok then
					fight.lc_arena = {owner=hero, x=x, y=y, r=r, radius=r,
						center=Vector(x,y,Entity.GetAbsOrigin(hero).z), until_t=t+delay+duration,
						ability=ult, started=t, verify_at=t+delay+0.65}
					return true, cast, inst
				end
			end
		end
	end

	local oo = hb.find_ab(hero, {"legion_commander_overwhelming_odds_dc", "legion_commander_overwhelming_odds"}, allow_fn)
	if oo and ready(hero, oo) then
		local delay = Ability.GetCastPoint(oo, false) or 0
		if not ctx.max_cast_point or delay <= ctx.max_cast_point then
			local beh = hb.ab_beh(oo)
			local point = has(beh, B_POINT) and not has(beh, B_NO_TARGET)
			local rad = special(oo, {"radius", "aoe_radius"})
			if rad < 280 or rad > 1000 then rad = 550 end
			local x,y,count,boss = cluster(hero, units, rad, point and hb.ab_range(hero,oo,900) or 0, delay)
			if x and (count >= 2 or boss) then
				if point then return hb.cast_pos(oo, x, y, ctx) end
				return hb.cast_nt(oo, ctx)
			end
		end
	end

	local hx, hy = origin(hero)
	-- 4) Duel fallback (if ever present): cast on boss/hero/captain when healthy & brawling
	local duel = hb.find_ab(hero, {"legion_commander_duel"}, allow_fn)
	if duel and hb.ready_ok(hero, duel, ctx) and not ctx.kiting and ctx.hp >= 0.45 and precious_ok(ctx) then
		local rng_d = hb.ab_range(hero, duel, 200) + 120
		local tgt = ctx.focus
		if not (tgt and dist(hx, hy, tgt.x, tgt.y) <= rng_d and (tgt.big or tgt.hero or (tgt.weight or 1) >= 2)) then
			tgt = nil
			for i = 1, #units do
				local u = units[i]
				if (u.big or u.hero) and dist(hx, hy, u.x, u.y) <= rng_d then tgt = u break end
			end
		end
		if tgt then
			local ok,cast,inst=hb.cast_tgt(duel,tgt.npc,ctx)
			if ok then
				local duration=special(duel,{"duration"})
				fight.lc_duel={owner=hero,npc=tgt.npc,at=t,until_t=t+(duration>0 and math.min(duration,10) or 5.5)}
			end
			return ok,cast,inst
		end
	end

	return false
end

hb.DISPATCH.legion_commander = hb.legion
end
