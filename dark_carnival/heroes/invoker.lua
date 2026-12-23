return function(scope)
local Config = scope.Config
local fight, cast_route_ok, log, has = scope.fight, scope.cast_route_ok, scope.log, scope.has
local B_UNIT, origin, dist, mark = scope.B_UNIT, scope.origin, scope.dist, scope.mark
local disabled, use, attack_damage, __hero_channel_like = scope.disabled, scope.use, scope.attack_damage, scope.__hero_channel_like
local SILENCED, HEXED, ready = scope.SILENCED, scope.HEXED, scope.ready

--#region Invoker (Ultra-Imba 10-spell dynamic brain + minimal-orb burst invoke + auto-orbs)
-- Handles both vanilla and Dark Carnival `_dc` ability names (`invoker_sun_strike_dc`,
-- `invoker_tornado_dc`, `invoker_emp_dc`, `invoker_cold_snap_dc`). Works from level 1
-- (checks only the orbs needed by each spell's recipe), reuses matching suffix orbs on the
-- bar via compute_minimal_orbs, cycles ALL 10 spells on cooldown with Meteor->Blast and
-- Tornado->EMP->Meteor->SunStrike/Cataclysm synergies, aligns Ice Wall (plus Quas Scepter
-- vector targeting), micros Forged Spirits, panic Ghost Walks, and switches Auto-Orbs (E/Q/W).
local invoker_mem = {
	hero = 0, want = nil, presses = nil, idx = 1, next_at = 0, invoked_at = nil,
	orbs_done_at = nil, retries = 0, pending_since = 0, last_seen = 0,
	meteor_at = -99, tornado_at = -99, last_invoke_ok = -99, last_orb_at = -99,
	wex_burst_until = 0, wall_turn_until = 0, dumped = false,
	scepter_next_t = 0, scepter_tries = 0, scepter_done = false,
	shard_next_t = 0, shard_tries = 0, shard_done = false,
	cast_at = {}, cd_until = {}, fail_until = {}, cast_broken = {}, ab_cache = nil, ab_cache_t = 0, ab_cache_h = 0,
}

local INVOKER_DEFAULT_CD = {
	invoker_chaos_meteor    = 45,
	invoker_deafening_blast = 36,
	invoker_tornado         = 27,
	invoker_emp             = 27,
	invoker_sun_strike      = 24,
	invoker_ice_wall        = 23,
	invoker_cold_snap       = 18,
	invoker_alacrity        = 15,
	invoker_forge_spirit    = 27,
	invoker_ghost_walk      = 32,
}

local INVOKER_ORBS = { Q = "invoker_quas", W = "invoker_wex", E = "invoker_exort" }
local INVOKER_ORB_MODS = {
	Q = "modifier_invoker_quas_instance",
	W = "modifier_invoker_wex_instance",
	E = "modifier_invoker_exort_instance",
}
local INVOKER_SPELLS = {
	invoker_chaos_meteor    = { "E", "E", "W" },
	invoker_deafening_blast = { "Q", "W", "E" },
	invoker_tornado         = { "W", "W", "Q" },
	invoker_emp             = { "W", "W", "W" },
	invoker_sun_strike      = { "E", "E", "E" },
	invoker_ice_wall        = { "Q", "Q", "E" },
	invoker_cold_snap       = { "Q", "Q", "Q" },
	invoker_alacrity        = { "W", "W", "E" },
	invoker_forge_spirit    = { "E", "E", "Q" },
	invoker_ghost_walk      = { "Q", "Q", "W" },
}
fight.INVOKER_ALL_SPELLS = {
	"invoker_chaos_meteor", "invoker_deafening_blast", "invoker_tornado", "invoker_emp",
	"invoker_sun_strike", "invoker_ice_wall", "invoker_cold_snap", "invoker_alacrity",
	"invoker_forge_spirit", "invoker_ghost_walk",
}

local escape_plan={"invoker_ghost_walk"}
local pack_plan={"invoker_ghost_walk","invoker_tornado","invoker_chaos_meteor","invoker_emp",
	"invoker_deafening_blast","invoker_ice_wall","invoker_alacrity","invoker_forge_spirit",
	"invoker_cold_snap","invoker_sun_strike"}
local small_plan={"invoker_ghost_walk","invoker_alacrity","invoker_forge_spirit","invoker_cold_snap","invoker_sun_strike"}

function fight.invoker_plan(ctx)
	if ctx.dodge_only or ctx.free_window then return escape_plan end
	if ctx.boss_fight and not fight.boss_available(ctx.boss_u) then return escape_plan end
	if ctx.boss_fight or fight.brawl or ctx.kiting or ctx.trapped or (ctx.hp or 1)<0.55 then
		return fight.INVOKER_ALL_SPELLS
	end
	local n,major=0,false
	for _,u in ipairs(ctx.units or {}) do
		if u.visible~=false and not u.decoy and not u.attack_only and not u.prio_destroy and (u.hp or 1)>0 then
			n=n+1
			if n>=3 then return pack_plan end
			if fight.elite(u) then major=true end
		end
	end
	if major then return fight.INVOKER_ALL_SPELLS end
	return small_plan
end

local function inv_reset_mem(hidx)
	invoker_mem.hero = hidx or 0
	invoker_mem.want, invoker_mem.presses, invoker_mem.idx = nil, nil, 1
	invoker_mem.next_at, invoker_mem.invoked_at, invoker_mem.orbs_done_at = 0, nil, nil
	invoker_mem.retries, invoker_mem.pending_since = 0, 0
	invoker_mem.meteor_at, invoker_mem.tornado_at = -99, -99
	invoker_mem.last_invoke_ok, invoker_mem.last_orb_at = -99, -99
	invoker_mem.wex_burst_until, invoker_mem.wall_turn_until = 0, 0
	invoker_mem.cast_at = {}
	invoker_mem.cd_until = {}
	invoker_mem.fail_until = {}
	invoker_mem.cast_broken = {}
	invoker_mem.dumped = false
	invoker_mem.scepter_next_t, invoker_mem.scepter_tries, invoker_mem.scepter_done = 0, 0, false
	invoker_mem.shard_next_t, invoker_mem.shard_tries, invoker_mem.shard_done = 0, 0, false
	invoker_mem.shard_item, invoker_mem.shard_casts, invoker_mem.shard_retry = nil, 0, 0
	invoker_mem.ab_cache, invoker_mem.ab_cache_t, invoker_mem.ab_cache_h = nil, 0, 0
end

-- Safe name reader that works even if Entity.IsAbility(ab) is false (e.g. Dark Carnival _dc Lua abilities)
local function inv_ab_name(ab)
	if not ab then return nil end
	local ok, nm = pcall(Ability.GetName, ab)
	if ok and type(nm) == "string" and nm ~= "" then return nm end
	if Entity.GetUnitName then
		local ok2, nm2 = pcall(Entity.GetUnitName, ab)
		if ok2 and type(nm2) == "string" and nm2 ~= "" then return nm2 end
	end
	if Entity.GetClassName then
		local ok3, nm3 = pcall(Entity.GetClassName, ab)
		if ok3 and type(nm3) == "string" and nm3 ~= "" then return nm3 end
	end
	return nil
end

-- Safe cast wrapper: tries Ability.Cast* first, falls back to Player.PrepareUnitOrders if _dc handle fails C++ Ability check
local function inv_fallback(hero,order,ab,target,pos,push,tag)
	local player=Players.GetLocal()
	if not player then return false end
	local ok,accepted=pcall(Player.PrepareUnitOrders,player,order,target,pos,ab,
		Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY,hero,false,false,push,true,tag)
	return ok and accepted~=false
end

local function inv_safe_cast_pos(hero,ab,pos,push,tag)
	if not cast_route_ok(tag,ab,pos) then return false end
	local ok,accepted=pcall(Ability.CastPosition,ab,pos,false,push,true,tag)
	if ok then return accepted~=false end
	return inv_fallback(hero,Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_POSITION,ab,nil,pos,push,tag)
end

local function inv_safe_cast_target(hero,ab,target,push,ctx)
	if not fight.target_ready(ctx,ab,target) then return false end
	local tag=ctx.tag
	if not cast_route_ok(tag,ab,Entity.GetAbsOrigin(target)) then return false end
	local ok,accepted=pcall(Ability.CastTarget,ab,target,false,push,true,tag)
	if ok then return accepted~=false end
	return inv_fallback(hero,Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET,ab,target,Vector(0,0,0),push,tag)
end

local function inv_dump_slots_once(hero)
	if invoker_mem.dumped then return end
	invoker_mem.dumped = true
	local parts = {}
	for i = 0, 23 do
		local a = NPC.GetAbilityByIndex(hero, i)
		if a then
			local nm = inv_ab_name(a) or "?"
			local ok_is, is_a = pcall(Entity.IsAbility, a)
			local ok_h, hid = pcall(Ability.IsHidden, a)
			if i <= 6 or (ok_h and not hid) or nm:find("invoker", 1, true) then
				parts[#parts + 1] = string.format("%d:%s(ab=%s,h=%s)", i, nm, tostring(ok_is and is_a), tostring(ok_h and hid))
			end
		end
	end
	log("inv_dump:", table.concat(parts, " | "))
end

-- Critical UC Zone v2.0 guard: NPC.GetAbility on uninvoked Invoker spells (or stale cache)
-- can return a handle that fails C++ Entity.IsAbility check and throws in Ability.GetCooldown!
local function inv_valid_ab(ab)
	if not ab then return false end
	if Entity.IsAbility then
		local ok, res = pcall(Entity.IsAbility, ab)
		if not (ok and res) then return false end
	end
	local ok_c = pcall(Ability.GetCooldown, ab)
	return ok_c
end

local function inv_record_cast(canon, ab, t)
	invoker_mem.cast_at[canon] = t
	local cd_len = INVOKER_DEFAULT_CD[canon] or 20
	if inv_valid_ab(ab) then
		local ok, v = pcall(Ability.GetCooldownLength, ab)
		if ok and type(v) == "number" and v > 0 then cd_len = v end
	end
	-- Keep slight margin (0.80x) for Octarine / Spell Prism / Chakra CDR
	invoker_mem.cd_until[canon] = t + math.max(1.5, cd_len * 0.72)
end

local function inv_get_invoke(hero)
	local ab=scope.hb.find_ab(hero,{"invoker_invoke","invoker_invoke_dc"})
	if inv_valid_ab(ab) then return ab end
	ab = NPC.GetAbilityByIndex(hero, 5)
	if ab and inv_valid_ab(ab) then
		local nm = (Ability.GetName(ab) or ""):lower()
		if (nm=="invoker_invoke" or nm=="invoker_invoke_dc") and not Ability.IsHidden(ab)
			and (not Ability.IsActivated or Ability.IsActivated(ab)~=false) then return ab end
	end
	return nil
end

local function inv_canon(name)
	if not name or name == "" then return nil end
	return name:lower():gsub("_dc$", "")
end

local function inv_latency()
	if NetChannel and NetChannel.GetAvgLatency then
		local ok, v = pcall(NetChannel.GetAvgLatency)
		if ok and type(v) == "number" and v >= 0 and v < 0.6 then return v end
	end
	return 0.045
end

local function invoker_bar(hero)
	local mods = NPC.GetModifiers(hero) or {}
	local entries = {}
	for i = 1, #mods do
		local m = mods[i]
		local mn = (Modifier.GetName(m) or ""):lower():gsub("_dc_instance$","_instance"):gsub("_instance_dc$","_instance")
		local letter
		if mn == INVOKER_ORB_MODS.Q then letter = "Q"
		elseif mn == INVOKER_ORB_MODS.W then letter = "W"
		elseif mn == INVOKER_ORB_MODS.E then letter = "E" end
		if letter then
			local ok_ct, ct = pcall(Modifier.GetCreationTime, m)
			entries[#entries + 1] = { l = letter, ct = (ok_ct and type(ct) == "number") and ct or i, idx = i }
		end
	end
	if #entries > 1 then
		table.sort(entries, function(a, b)
			if a.ct ~= b.ct then return a.ct < b.ct end
			return a.idx < b.idx
		end)
	end
	local list = {}
	local start_i = math.max(1, #entries - 2)
	for i = start_i, #entries do
		list[#list + 1] = entries[i].l
	end
	return list
end

local function invoker_bar_matches(bar, recipe)
	if not bar or #bar < 3 or not recipe then return false end
	local c = { Q = 0, W = 0, E = 0 }
	for i = #bar - 2, #bar do
		local o = bar[i]
		if o and c[o] ~= nil then c[o] = c[o] + 1 end
	end
	local r = { Q = 0, W = 0, E = 0 }
	for i = 1, 3 do r[recipe[i]] = r[recipe[i]] + 1 end
	return c.Q == r.Q and c.W == r.W and c.E == r.E
end

-- Alternate duplicate orbs when pressing all 3 so back-to-back identical orb orders are never coalesced
local function invoker_presses_full(recipe)
	local a, b, c = recipe[1], recipe[2], recipe[3]
	if a == b and b ~= c then return { a, c, b } end
	if b == c and a ~= b then return { b, a, c } end
	return { a, b, c }
end

-- Reuse matching suffix orbs already on Invoker's bar (0..3 presses instead of always 3)
local function invoker_minimal_orbs(cur, recipe)
	local need = { Q = 0, W = 0, E = 0 }
	for i = 1, 3 do need[recipe[i]] = need[recipe[i]] + 1 end
	local match_tail = 0
	for k = 3, 1, -1 do
		if k <= #cur then
			local tc = { Q = 0, W = 0, E = 0 }
			local ok = true
			for i = #cur - k + 1, #cur do
				local o = cur[i]
				if not o or not tc[o] then ok = false; break end
				tc[o] = tc[o] + 1
				if tc[o] > need[o] then ok = false; break end
			end
			if ok then match_tail = k; break end
		end
	end
	if match_tail == 0 then return invoker_presses_full(recipe) end
	local rem = { Q = need.Q, W = need.W, E = need.E }
	for i = #cur - match_tail + 1, #cur do
		local o = cur[i]
		rem[o] = rem[o] - 1
	end
	local presses = {}
	for i = 1, 3 do
		local o = recipe[i]
		if rem[o] > 0 then
			presses[#presses + 1] = o
			rem[o] = rem[o] - 1
		end
	end
	return presses
end

local function inv_orb_info(hero)
	local orbs, lv = {}, { Q = 0, W = 0, E = 0 }
	for letter, aname in pairs(INVOKER_ORBS) do
		local ab = NPC.GetAbility(hero, aname) or NPC.GetAbility(hero, aname .. "_dc")
		if ab and inv_valid_ab(ab) then
			orbs[letter] = ab
			lv[letter] = Ability.GetLevel(ab) or 0
		end
	end
	return orbs, lv
end

local function inv_recipe_learned(recipe, lv)
	for i = 1, 3 do
		if (lv[recipe[i]] or 0) <= 0 then return false end
	end
	return true
end

local function inv_slot(ab)
	if not ab then return end
	local ok,hidden=pcall(Ability.IsHidden,ab)
	if ok and hidden then return end
	return inv_canon(inv_ab_name(ab))
end

local function inv_slots(hero)
	local d_ab, f_ab = NPC.GetAbilityByIndex(hero, 3), NPC.GetAbilityByIndex(hero, 4)
	local d_c = inv_slot(d_ab)
	local f_c = inv_slot(f_ab)
	-- Fallback: if Dark Carnival places invoked spells outside indices 3/4, scan 0..23 for non-hidden invoked spells
	if not (d_c and INVOKER_SPELLS[d_c]) or not (f_c and INVOKER_SPELLS[f_c]) then
		for i = 0, 23 do
			if i ~= 3 and i ~= 4 then
				local a = NPC.GetAbilityByIndex(hero, i)
				if a then
					local ok_h, hid = pcall(Ability.IsHidden, a)
					if not (ok_h and hid) then
						local c = inv_canon(inv_ab_name(a))
						if c and INVOKER_SPELLS[c] and c ~= d_c and c ~= f_c then
							if not (d_c and INVOKER_SPELLS[d_c]) then
								d_c, d_ab = c, a
							elseif not (f_c and INVOKER_SPELLS[f_c]) then
								f_c, f_ab = c, a
							end
						end
					end
				end
			end
		end
	end
	return d_c, f_c, d_ab, f_ab
end

-- D/F is immutable during a scoring pass. Do the fallback slot scan just
-- once per pass and refresh on the next tick, including after Invoke.
local function inv_find_ability(hero, canon, d_c, f_c, d_ab, f_ab)
	if d_c == canon and d_ab then return d_ab, true, 3 end
	if f_c == canon and f_ab then return f_ab, true, 4 end
	local ab = NPC.GetAbility(hero, canon) or NPC.GetAbility(hero, canon .. "_dc")
	if inv_valid_ab(ab) then return ab, false, nil end
	local hidx = Entity.GetIndex(hero)
	local tc = os.clock()
	if invoker_mem.ab_cache_h ~= hidx or tc >= invoker_mem.ab_cache_t then
		local map = {}
		for i = 0, 23 do
			local a = NPC.GetAbilityByIndex(hero, i)
			if a and inv_valid_ab(a) then
				local c = inv_canon(Ability.GetName(a))
				if c and INVOKER_SPELLS[c] then map[c] = a end
			end
		end
		-- Also scan Abilities.GetAll() owned by hero in case Dark Carnival _dc spells live outside NPC.GetAbilityByIndex(0..23)
		if Abilities and Abilities.GetAll then
			local ok_all, all_abs = pcall(Abilities.GetAll)
			if ok_all and type(all_abs) == "table" then
				for i = 1, #all_abs do
					local a = all_abs[i]
					if a and Entity.GetOwner(a) == hero and inv_valid_ab(a) then
						local c = inv_canon(inv_ab_name(a))
						if c and INVOKER_SPELLS[c] and not map[c] then
							map[c] = a
						end
					end
				end
			end
		end
		invoker_mem.ab_cache, invoker_mem.ab_cache_t, invoker_mem.ab_cache_h = map, tc + 1.5, hidx
	end
	local cached = invoker_mem.ab_cache and invoker_mem.ab_cache[canon] or nil
	if inv_valid_ab(cached) then return cached, false, nil end
	return nil, false, nil
end

-- Miracle-style live cooldown memory: reads engine CD when valid and syncs local cd_until tracker
local function inv_spell_cd(canon, ab, t)
	if ab and inv_valid_ab(ab) then
		local ok, cd = pcall(Ability.GetCooldown, ab)
		if ok and type(cd) == "number" then
			if cd > 0.15 then
				invoker_mem.cd_until[canon] = t + cd
			elseif cd <= 0.05 and t - (invoker_mem.cast_at[canon] or -99) > 1.0 then
				invoker_mem.cd_until[canon] = 0
			end
			return cd
		end
	end
	return math.max(0, (invoker_mem.cd_until[canon] or 0) - t)
end

local function inv_spell_allowed(canon, allow_fn)
	if allow_fn then
		if allow_fn(canon) == false then return false end
		return true
	end
	local ok1, v1 = pcall(Config.ReadInt, "dc_combo", "spell:" .. canon, 1)
	if ok1 and v1 == 0 then return false end
	local ok2, v2 = pcall(Config.ReadInt, "dc_combo", "spell:" .. canon .. "_dc", 1)
	if ok2 and v2 == 0 then return false end
	return true
end

local function inv_is_invis(hero)
	return NPC.HasModifier(hero, "modifier_invoker_ghost_walk_self")
		or NPC.HasState(hero, Enum.ModifierState.MODIFIER_STATE_INVISIBLE)
end

local function inv_has_quas_scepter(hero, iw_ab)
	if not hero or not NPC.HasScepter(hero) then return false end
	if iw_ab then
		local vcr = Ability.GetLevelSpecialValueFor(iw_ab, "vector_cast_range", 1) or 0
		if vcr > 0 then return true end
		local ok_b, beh = pcall(Ability.GetBehavior, iw_ab, false)
		local vb = Enum and Enum.AbilityBehavior and Enum.AbilityBehavior.DOTA_ABILITY_BEHAVIOR_VECTOR_TARGETING
		if ok_b and type(beh) == "number" and type(vb) == "number" and vb > 0 and has(beh, vb) then
			return true
		end
	end
	return false
end

local function inv_has_cataclysm(hero, ss_ab)
	if not hero or not NPC.HasScepter(hero) or not ss_ab then return false end
	if (Ability.GetLevelSpecialValueFor(ss_ab, "cataclysm_count", 1) or 0) > 0 then return true end
	local beh = Ability.GetBehavior(ss_ab, false) or Ability.GetBehavior(ss_ab) or 0
	return has(beh, B_UNIT)
end

local function inv_hero_forward(hero)
	local ok, rot = pcall(Entity.GetRotation, hero)
	if ok and rot and rot.GetForward then
		local ok_f, fwd = pcall(rot.GetForward, rot)
		if ok_f and fwd then
			local len = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
			if len > 0.001 then return fwd.x / len, fwd.y / len end
		end
	end
	return nil, nil
end

local function inv_clamp_pos(hx, hy, tx, ty, max_r, z)
	local dx, dy = tx - hx, ty - hy
	local d = math.sqrt(dx * dx + dy * dy)
	if max_r > 0 and d > max_r and d > 1 then
		return Vector(hx + dx / d * max_r, hy + dy / d * max_r, z)
	end
	return Vector(tx, ty, z)
end

-- The shared summons controller owns all attack orders, including its UI veto.
local function inv_forged_count(hero,cap)
	local player=Players.GetLocal()
	local pid=player and Player.GetPlayerID and Player.GetPlayerID(player)
	local n=0
	for _,npc in ipairs(fight.world()) do
		if (NPC.GetUnitName(npc) or ""):find("forged_spirit",1,true)
			and scope.hb.is_my_summon(hero,npc,pid) then
			n=n+1
			if n>=cap then return n end
		end
	end
	return n
end

-- Use only confirmed lifts. Never infer a lift from a Tornado order
-- (it can miss, expire early, or pass through an immune boss).
local function inv_lifted(u,t,impact)
	if not (u and u.npc and NPC.GetModifier and Modifier.GetDieTime) then return false end
	local m=NPC.GetModifier(u.npc,"modifier_invoker_tornado_dc") or NPC.GetModifier(u.npc,"modifier_invoker_tornado")
	if not m then return false end
	local expires=Modifier.GetDieTime(m)
	return type(expires)=="number" and expires>t+impact-0.04 and expires>t and expires<t+8
end

local function inv_grounded(units,hx,hy,t,delay,blast)
	local keep
	for i,u in ipairs(units) do
		local impact=delay
		if blast then impact=impact+math.max(0,dist(hx,hy,u.x,u.y)-225-(u.hull or 24))/1100 end
		if inv_lifted(u,t,impact) then
			if not keep then
				keep={}
				for j=1,i-1 do keep[j]=units[j] end
			end
		elseif keep then keep[#keep+1]=u end
	end
	return keep or units
end

-- Prefer an ally who can already land attacks on the focus. Self wins ties.
local function inv_alacrity(hero,focus,hx,hy,range)
	local best,score=nil,-1
	local ms=Enum.ModifierState
	local function consider(a)
		if not a or not Entity.IsEntity(a) or not Entity.IsAlive(a) or Entity.IsDormant(a)
			or not Entity.IsSameTeam(hero,a) or NPC.IsIllusion(a) or NPC.IsStunned(a)
			or NPC.HasState(a,ms.MODIFIER_STATE_DISARMED) or NPC.HasState(a,ms.MODIFIER_STATE_INVULNERABLE)
			or NPC.HasState(a,ms.MODIFIER_STATE_UNTARGETABLE) or NPC.HasState(a,ms.MODIFIER_STATE_OUT_OF_GAME)
			or NPC.HasModifier(a,"modifier_invoker_alacrity") or NPC.HasModifier(a,"modifier_invoker_alacrity_dc") then return end
		local x,y=origin(a)
		if a~=hero and dist(hx,hy,x,y)>range-8 then return end
		local value=math.max(1,attack_damage(a))*math.max(0.1,NPC.GetAttacksPerSecond(a,false) or 1)
		local reach=(NPC.GetAttackRange(a) or 150)+(NPC.GetAttackRangeBonus(a) or 0)+90
		if dist(x,y,focus.x,focus.y)>reach then value=value*0.35 end
		if value>score then best,score=a,value end
	end
	consider(hero)
	if not fight.brawl then
		for _,a in ipairs(fight.heroes()) do if a~=hero then consider(a) end end
	end
	return best
end

-- Check whether a canonical Invoker spell has a valid, high-value cast right now, and optionally execute it.
local function inv_eval_cast(hero, canon, ab, ctx, do_cast)
	local t = GameRules.GetGameTime()
	local hx, hy = origin(hero)
	local hz = Entity.GetAbsOrigin(hero).z
	local units = ctx.units or {}
	local bonus = NPC.GetCastRangeBonus(hero) or 0
	local push = ctx.push == true

	if canon == "invoker_ghost_walk" then
		if inv_is_invis(hero) then return false, 0 end
		local near = fight.nearest(hx, hy, units)
		if (ctx.hp or 1) > 0.30 or not near or dist(hx, hy, near.x, near.y) > 580 then return false, 0 end
		if do_cast and ab then
			if Ability.CastNoTarget(ab, false, push, true, ctx.tag)==false then return false,0 end
			mark(ab)
			inv_record_cast(canon, ab, t)
			invoker_mem.wex_burst_until = t + 0.95
			return true, 0.05
		end
		return true, 1000
	end

	if #units == 0 then return false, 0 end
	local near = fight.nearest(hx, hy, units)
	local near_d = near and dist(hx, hy, near.x, near.y) or 9999

	if canon == "invoker_forge_spirit" then
		if near_d > 1600 then return false, 0 end
		local _, lv = inv_orb_info(hero)
		local cap = (lv.Q >= 4 and lv.E >= 4) and 2 or 1
		local count=inv_forged_count(hero,cap)
		if count>=cap then return false, 0 end
		if do_cast and ab then
			if Ability.CastNoTarget(ab, false, push, true, ctx.tag)==false then return false,0 end
			mark(ab)
			inv_record_cast(canon, ab, t)
			return true, 0.05
		end
		return true, (count == 0 and 92 or 66)
	elseif canon == "invoker_alacrity" then
		if near_d > 1600 then return false, 0 end
		local r=ab and Ability.GetCastRange(ab) or 0
		local tgt=inv_alacrity(hero,ctx.boss_u or ctx.focus or near,hx,hy,(r>0 and r or 650)+bonus)
		if not tgt then return false, 0 end
		if do_cast and ab then
			if not cast_route_ok(ctx.tag, ab, Entity.GetAbsOrigin(tgt)) then return false, 0 end
			if fight.reflecting(hero,tgt) or Ability.CastTarget(ab, tgt, false, push, true, ctx.tag)==false then return false,0 end
			mark(ab)
			inv_record_cast(canon, ab, t)
			return true, 0.05
		end
		return true, fight.has_relic(hero,"emberfall_gauntlets") and #units>=3 and 109 or 94
	elseif canon == "invoker_chaos_meteor" then
		local range = math.max(ab and Ability.GetCastRange(ab) or 700, 700) + bonus
		local land=inv_valid_ab(ab) and scope.special(ab,{"land_time"}) or 0
		if land<=0 then land=1.30 end
		local dt=land+inv_latency()+(ab and Ability.GetCastPoint(ab,false) or 0.05)
		units=inv_grounded(units,hx,hy,t,dt,false)
		local focus=#units==#ctx.units and ctx.focus or nil
		local x, y, score, hits = fight.best_line(hx, hy, units, 275, math.min(range + 500, 1250), 300, 1.15, focus)
		if not x or hits <= 0 then
			x, y, score, hits = fight.best_circle(hx, hy, units, 275, range, 1.15, focus)
		end
		if not x or hits <= 0 then return false, 0 end
		if hits < 2 and score < 2.0 and not ctx.big and (ctx.mana or 1) < 0.25 then return false, 0 end
		if do_cast and ab then
			-- Start the roll just before a stationary single target,
			-- inside the impact radius. Preserve line aim for packs.
			if #units==1 and not units[1].attack_only and not units[1].decoy then
				local u=units[1]
				local vx,vy=u.vx or 0,u.vy or 0
				local d=dist(hx,hy,u.x,u.y)
				if vx*vx+vy*vy<80^2 and d>90 and d<=range+100 then
					local radius=scope.special(ab,{"area_of_effect","radius"})
					local offset=math.min(d-65,(radius>0 and radius or 275)*0.6)
					x,y=u.x+vx*dt-(u.x-hx)*offset/d,u.y+vy*dt-(u.y-hy)*offset/d
				end
			end
			local cp = inv_clamp_pos(hx, hy, x, y, math.max(300, range - 25), hz)
			if not inv_safe_cast_pos(hero,ab,cp,push,ctx.tag) then return false,0 end
			mark(ab)
			inv_record_cast(canon, ab, t)
			invoker_mem.meteor_at = t
			return true, 0.05
		end
		local side=fight.has_relic(hero,"meteoric_lodestone") and scope.hb.future_hits(units,x,y,525,dt) or 0
		local prio = 88 + math.min(18,math.max(0,side-hits)*5) + math.min(18, hits * 3) + ((t - (invoker_mem.tornado_at or -99) <= 2.3) and 14 or 0)
		return true, prio
	elseif canon == "invoker_deafening_blast" then
		local range = math.max(ab and Ability.GetCastRange(ab) or 1000, 950) + bonus
		local dt=inv_latency()+(ab and Ability.GetCastPoint(ab,false) or 0.05)
		units=inv_grounded(units,hx,hy,t,dt,true)
		local x, y, score, hits = fight.best_line(hx, hy, units, 250, math.min(range, 1100), 1100, 0.15, #units==#ctx.units and ctx.focus or nil)
		if not x or hits <= 0 then return false, 0 end
		local radial=fight.has_relic(hero,"resounding_gong")
		if radial then hits=math.max(hits,(scope.hb.future_hits(units,hx,hy,math.min(range,950),0.35))) end
		local post_meteor = (t - (invoker_mem.meteor_at or -99)) <= 2.4
		local close_n = 0
		for i = 1, #units do
			if dist(hx, hy, units[i].x, units[i].y) <= 460 then close_n = close_n + 1 end
		end
		local peel = close_n >= 2 or ((ctx.hp or 1) < 0.55 and close_n >= 1)
		if not post_meteor and not peel and hits < 2 and score < 2.0 and not ctx.big and (ctx.mana or 1) < 0.25 then return false, 0 end
		if do_cast and ab then
			local cp = inv_clamp_pos(hx, hy, x, y, math.max(300, range - 25), hz)
			if not inv_safe_cast_pos(hero,ab,cp,push,ctx.tag) then return false,0 end
			mark(ab)
			inv_record_cast(canon, ab, t)
			return true, 0.05
		end
		local prio = radial and hits>=4 and 116 or post_meteor and 112 or (peel and 85 or (70 + math.min(14, hits * 2)))
		return true, prio
	elseif canon == "invoker_emp" then
		local ok_r, cr = false, 0
		if ab then ok_r, cr = pcall(Ability.GetCastRange, ab) end
		local range = math.max((ok_r and cr) or 950, 950) + bonus
		local radius=ab and scope.special(ab,{"area_of_effect"}) or 0
		if radius<=0 then radius=675 end
		-- EMP damages manaless waves too. Compare actual coverage against the
		-- focus-biased circle before giving up a multi-target opportunity.
		local targets,focus={},nil
		for _,u in ipairs(units) do
			if u.visible~=false and not (u.immune or u.decoy or u.attack_only or u.prio_destroy) and (u.hp or 1)>0 then
				targets[#targets+1]=u
				if u==ctx.focus then focus=u end
			end
		end
		local x,y,score,hits=fight.best_circle(hx,hy,targets,radius,range-20,1.2,focus)
		if hits>0 and hits<#targets and #targets>=3 then
			local ax,ay,sc,n=fight.best_circle(hx,hy,targets,radius,range-20,1.2,focus,true)
			if n>hits then x,y,score,hits=ax,ay,sc,n end
		end
		if not x or hits <= 0 then return false, 0 end
		local post_torn = invoker_mem.tornado_at and t>=invoker_mem.tornado_at and t-invoker_mem.tornado_at<=2.2
		if not post_torn and hits<2 and score<2.2 and not ctx.big then
			-- Single-target EMP is a mana recovery option only against a mana carrier.
			if (ctx.mana or 1)>0.72 then return false,0 end
			local drain=false
			for _,u in ipairs(targets) do
				if u.npc and dist(x,y,u.x+(u.vx or 0)*1.2,u.y+(u.vy or 0)*1.2)<=radius
					and (NPC.GetMana(u.npc) or 0)>0 then drain=true; break end
			end
			if not drain then return false,0 end
		end
		if do_cast and ab then
			local cp = inv_clamp_pos(hx, hy, x, y, math.max(400, range - 20), hz)
			if inv_safe_cast_pos(hero, ab, cp, push, ctx.tag) then
				pcall(mark, ab)
				inv_record_cast(canon, ab, t)
				return true, 0.05
			end
			invoker_mem.fail_until[canon] = t+0.15
			return false, 0
		end
		local prio = post_torn and 98 or (74 + math.min(16, hits * 2) + ((ctx.mana or 1) < 0.55 and 12 or 0))
		return true, prio
	elseif canon == "invoker_tornado" then
		-- Smart Tornado Gate: don't lift enemies off our active rolling Meteor unless emergency peel!
		local meteor_hot = (t - (invoker_mem.meteor_at or -99)) < 2.2
		if meteor_hot and (ctx.hp or 1) > 0.38 then return false, 0 end
		local ok_r, cr = false, 0
		if ab then ok_r, cr = pcall(Ability.GetCastRange, ab) end
		local range = math.max((ok_r and cr) or 1400, 1200) + bonus
		local eff_len = math.min(2000, range)
		local x, y, score, hits = fight.best_line(hx, hy, units, 200, eff_len, 1000, 0.15, ctx.focus)
		if not x or (hits < 2 and score < 2.2 and not ctx.big and (ctx.hp or 1) > 0.45) then return false, 0 end
		if do_cast and ab then
			local cp = inv_clamp_pos(hx, hy, x, y, math.max(400, eff_len - 80), hz)
			if inv_safe_cast_pos(hero, ab, cp, push, ctx.tag) then
				pcall(mark, ab)
				inv_record_cast(canon, ab, t)
				invoker_mem.tornado_at = t
				return true, 0.05
			end
			invoker_mem.fail_until[canon] = t+0.15
			return false, 0
		end
		local prio = ((ctx.hp or 1) < 0.45 and near_d < 420) and 92 or (72 + math.min(14, hits * 2))
		return true, prio
	elseif canon == "invoker_sun_strike" then
		local is_cata = ab and inv_has_cataclysm(hero, ab) and ((ctx.heroes or 0) >= 1 or ctx.big)
		if is_cata then
			if do_cast and ab then
				if Ability.CastTarget(ab, hero, false, push, true, ctx.tag)==false then return false,0 end
				mark(ab)
				inv_record_cast(canon, ab, t)
				return true, 0.05
			end
			return true, 96
		end
		-- Ground Sun Strike: read dynamic radius/delay (supports Solar Mirror souvenir charges + bigger AoE + faster land)
		local ss_rad = 175
		local ss_delay = 1.7
		local has_mirror=fight.has_relic(hero,"solar_mirror")
		if has_mirror and (ctx.skip_solar or ctx.exit_rush or ctx.spotlight or ctx.trapped or ctx.kiting or (ctx.hp or 1)<0.55) then
			return false,0
		end
		if ab and inv_valid_ab(ab) then
			local ok_a, aoe = pcall(Ability.GetLevelSpecialValueFor, ab, "area_of_effect", 1)
			if ok_a and type(aoe) == "number" and aoe > 100 then ss_rad = aoe end
			local ok_d, dl = pcall(Ability.GetLevelSpecialValueFor, ab, "delay", 1)
			if ok_d and type(dl) == "number" and dl > 0.2 and dl < 2.5 then ss_delay = dl end
		end
		if has_mirror then
			local mirror=NPC.GetItem(hero,"item_dark_carnival_relic_solar_mirror",true)
			local extra=mirror and scope.special(mirror,{"sun_strike_bonus_radius"}) or 0
			local delay=mirror and scope.special(mirror,{"sun_strike_delay"}) or 0
			ss_rad=math.max(ss_rad,175+(extra>0 and extra or 200))
			ss_delay=delay>0 and delay or 0.5
		end
		-- Aim at impact, including cast time and latency. A melee chaser stops
		-- at contact instead of continuing through the hero for another second.
		local dt=ss_delay+inv_latency()+(ab and Ability.GetCastPoint(ab,false) or 0.05)
		local projected={}
		for _,u in ipairs(units) do
			if fight.volley_target(u) and not inv_lifted(u,t,dt) and fight.expected_health(u,u.hp or Entity.GetHealth(u.npc),t,dt)>0 then
				local vx,vy=u.vx or 0,u.vy or 0
				local lead=dt
				local controlled=disabled(u.npc) or NPC.HasModifier(u.npc,"modifier_invoker_tornado")
					or NPC.HasModifier(u.npc,"modifier_invoker_tornado_dc")
				local slowed=NPC.HasModifier(u.npc,"modifier_invoker_ice_wall_slow_debuff")
					or NPC.HasModifier(u.npc,"modifier_invoker_ice_wall_slow_debuff_dc")
				if controlled then
					lead=0
				elseif u.on_me and not u.ranged then
					local dx,dy=hx-u.x,hy-u.y
					local speed=math.sqrt(vx*vx+vy*vy)
					local distance=math.sqrt(dx*dx+dy*dy)
					if speed>10 and dx*vx+dy*vy>0.90*distance*speed then
						lead=math.min(dt,math.max(0,distance-100)/speed)
					end
				end
				-- Measured velocity already includes Ice Wall. Prefer stable
				-- targets only as a tie-breaker, without losing a larger pack.
				local precision=controlled and 0.06 or slowed and 0.04 or 0
				projected[#projected+1]={x=u.x+vx*lead,y=u.y+vy*lead,vx=0,vy=0,hull=0,
					weight=precision+(ctx.big and ((u.weight or 1)+(u.big and 3 or 0)) or (1+math.min(0.05,(u.weight or 1)*0.01)))}
			end
		end
		local x,y,score,hits=fight.best_circle(hx,hy,projected,ss_rad,2000,0,nil,false)
		if not x or hits<=0 then return false,0 end
		-- Sol Apex Mirror exchanges units between beams. Avoid unsafe destinations.
		if has_mirror and ctx.danger_fn and (ctx.danger_fn(x,y) or 0)>0.25 then return false,0 end
		if not has_mirror and not ctx.big and hits<2 and score<1.8 and (ctx.mana or 1)<0.45 then return false,0 end
		if do_cast and ab then
			if inv_safe_cast_pos(hero, ab, Vector(x, y, hz), push, ctx.tag) then
				pcall(mark, ab)
				inv_record_cast(canon, ab, t)
				ctx.aim_log=string.format("Sun Strike (%.0f,%.0f), целей %d, прогноз %.2f с",x,y,hits,dt)
				return true, 0.05
			end
			invoker_mem.fail_until[canon] = t+0.15
			return false, 0
		end
		local post_torn = (t - (invoker_mem.tornado_at or -99)) <= 2.3
		if hits>=2 and not ctx.boss_fight and (NPC.GetCurrentLevel(hero) or 1)<=4 then return true,138 end
		return true, (post_torn and 88 or ((has_mirror and 86 or 68) + (ctx.big and 10 or 0)))
	elseif canon == "invoker_ice_wall" then
		if ab and inv_has_quas_scepter(hero, ab) then
			local vcr = math.max(Ability.GetLevelSpecialValueFor(ab, "vector_cast_range", 1) or 900, 700) + bonus
			local x, y, score, hits = fight.best_circle(hx, hy, units, 260, vcr, 0.25, ctx.focus)
			if not x or (hits < 2 and score < 2.5 and not ctx.big) then return false, 0 end
			if do_cast then
				local player = ctx.player or Players.GetLocal()
				if not player then return false, 0 end
				local sp = inv_clamp_pos(hx, hy, x, y, vcr - 30, hz)
				local dx, dy = sp.x - hx, sp.y - hy
				local dl = math.sqrt(dx * dx + dy * dy)
				if dl < 1 then dx, dy, dl = 1, 0, 1 end
				if not scope.cast_vector(ab,sp.x,sp.y,sp.x+dx/dl*550,sp.y+dy/dl*550,ctx) then return false,0 end
				inv_record_cast(canon, ab, t)
				return true, 0.05
			end
			return true, 76
		end
		-- Classic NO_TARGET Ice Wall (spawns ~200u in front of Invoker, perpendicular to facing)
		local close_n, cx, cy, tw = 0, 0, 0, 0
		for i = 1, #units do
			local u = units[i]
			local d = dist(hx, hy, u.x, u.y)
			if d <= 520 then
				close_n = close_n + 1
				cx, cy = cx + u.x * u.weight, cy + u.y * u.weight
				tw = tw + u.weight
			end
		end
		if close_n == 0 then return false, 0 end
		cx, cy = cx / math.max(0.01, tw), cy / math.max(0.01, tw)
		if not do_cast then
			return true, (84 + math.min(18, close_n * 3))
		end
		if not ab then return false, 0 end
		local fx, fy = inv_hero_forward(hero)
		local dx, dy = cx - hx, cy - hy
		local dl = math.sqrt(dx * dx + dy * dy)
		local facing_ok = true
		if fx and dl > 10 then
			facing_ok = (fx * (dx / dl) + fy * (dy / dl)) >= 0.45
		end
		if not facing_ok and not ctx.kiting and t >= (invoker_mem.wall_turn_until or 0) then
			-- Micro-step 55u toward cluster to face it before slamming Ice Wall on the next tick
			local player = ctx.player or Players.GetLocal()
			if player then
				local step_p = Vector(hx + dx / dl * 55, hy + dy / dl * 55, hz)
				if ctx.tag == "dc_selfplay" and use("assets.dc_dodger").filter_order(hero,
					Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,step_p,ctx.diff,ctx) ~= "allow" then return false, 0 end
				if Player.PrepareUnitOrders(player, Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, step_p, nil,
					Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, hero, false, false, push, true, ctx.tag)==false then return false,0 end
				invoker_mem.wall_turn_until = t + 0.16
				return true, 0.09
			end
		end
		if Ability.CastNoTarget(ab, false, push, true, ctx.tag)==false then return false,0 end
		mark(ab)
		inv_record_cast(canon, ab, t)
		return true, 0.05
	elseif canon == "invoker_cold_snap" then
		local ok_r, cr = false, 0
		if ab then ok_r, cr = pcall(Ability.GetCastRange, ab) end
		local range = math.max((ok_r and cr) or 1000, 950) + bonus
		local u = fight.kite_unit(ctx,ab,hx, hy, units, range, 0, ctx.focus, true)
		local bounce=false
		if not (ctx.boss_fight or ctx.kiting or (u and fight.elite(u))) and fight.has_relic(hero,"frostbound_compass") then
			local best=attack_damage(hero)*2.5
			for _,v in ipairs(units) do
				if (v.hp or math.huge)<best and fight.volley_target(v,true) and not v.immune and dist(hx,hy,v.x,v.y)<=range
					and not NPC.HasModifier(v.npc,"modifier_invoker_cold_snap")
					and not NPC.HasModifier(v.npc,"modifier_invoker_cold_snap_dc")
					and fight.expected_health(v,v.hp,t,0.25)>0 and scope.hb.future_hits(units,v.x,v.y,625,0.25)>=2 then
					u,best,bounce=v,v.hp,true
				end
			end
		end
		if not u or u.immune or NPC.HasModifier(u.npc, "modifier_invoker_cold_snap")
			or NPC.HasModifier(u.npc, "modifier_invoker_cold_snap_dc") or (not bounce and not u.big and not u.hero and u.hp < attack_damage(hero) * 1.2) then return false, 0 end
		if do_cast and ab then
			if inv_safe_cast_target(hero, ab, u.npc, push, ctx) then
				pcall(mark, ab)
				inv_record_cast(canon, ab, t)
				return true, 0.05
			end
			invoker_mem.fail_until[canon] = t+0.15
			return false, 0
		end
		return true, bounce and 103 or ((u.big or u.hero) and 90 or 76)
	end
	return false, 0
end

-- Auto-Orbs: triple Exort on attack, triple Quas on low HP, triple Wex when running or after Ghost Walk
-- The event spell may not have an engine handle until the first Invoke.
-- Only prepare EEE in that case. Issuing the strike still requires a live slot.
local function can_prepare(invoke,spell,mana,canon)
	local ok1,a=pcall(Ability.GetManaCost,invoke)
	if not spell then return canon=="invoker_sun_strike" and ok1 and type(a)=="number" and mana>=a+100 end
	local ok2,b=pcall(Ability.GetManaCost,spell)
	return ok1 and ok2 and type(a)=="number" and type(b)=="number" and mana>=a+b
end

function fight.invoker_auto_orbs(hero, tag, push, allow_fn, plan)
	if not hero or not Entity.IsAlive(hero) then return false end
	local hname = (NPC.GetUnitName(hero) or ""):lower()
	if not hname:find("invoker", 1, true) then return false end
	local hidx=Entity.GetIndex(hero)
	if invoker_mem.hero~=hidx or invoker_mem.last_seen>GameRules.GetGameTime()+30 then inv_reset_mem(hidx) end
	if invoker_mem.want or __hero_channel_like(hero) or NPC.HasState(hero, SILENCED) then return false end
	local t = GameRules.GetGameTime()
	if t - (invoker_mem.last_invoke_ok or -99) < 0.45 then return false end
	local orbs, lv = inv_orb_info(hero)
	-- Miracle-style pre-invoke: whenever D or F is empty OR on cooldown (>2s), load the best ready spell!
	local d_c, f_c, d_ab, f_ab = inv_slots(hero)
	local d_need = (not d_c) or d_c:find("empty", 1, true) ~= nil or (d_ab and inv_spell_cd(d_c, d_ab, t) > 2.0)
	local f_need = (not f_c) or f_c:find("empty", 1, true) ~= nil or (f_ab and inv_spell_cd(f_c, f_ab, t) > 2.0)
	if (d_need or f_need) and not inv_is_invis(hero) then
		local invoke_ab = inv_get_invoke(hero)
		if invoke_ab then
			local ok_cd, icd = pcall(Ability.GetCooldown, invoke_ab)
			local ok_ca, ica = pcall(Ability.IsCastable, invoke_ab, NPC.GetMana(hero) or 0)
			if ok_cd and (icd or 0) <= 0.05 and ok_ca and ica and not Ability.IsHidden(invoke_ab) then
				local PRE_ORDER = plan or { "invoker_chaos_meteor", "invoker_deafening_blast", "invoker_alacrity", "invoker_forge_spirit", "invoker_ice_wall", "invoker_cold_snap", "invoker_tornado", "invoker_emp", "invoker_sun_strike" }
				for i = 1, #PRE_ORDER do
					local cand = PRE_ORDER[i]
					local cand_ab = inv_find_ability(hero,cand,d_c,f_c,d_ab,f_ab)
					if cand~="invoker_ghost_walk" and cand ~= d_c and cand ~= f_c and (cand_ab or cand=="invoker_sun_strike") and not invoker_mem.cast_broken[cand]
						and (not allow_fn or allow_fn(cand_ab and Ability.GetName(cand_ab) or cand.."_dc")~=false)
						and can_prepare(invoke_ab,cand_ab,NPC.GetMana(hero) or 0,cand)
						and inv_spell_cd(cand, cand_ab, t) <= 0.15
						and t >= (invoker_mem.fail_until[cand] or 0)
						and inv_recipe_learned(INVOKER_SPELLS[cand], lv) and inv_spell_allowed(cand, allow_fn) then
						local cur = invoker_bar(hero)
						invoker_mem.want = cand
						invoker_mem.presses = invoker_minimal_orbs(cur, INVOKER_SPELLS[cand])
						invoker_mem.idx = 1
						invoker_mem.invoked_at = nil
						invoker_mem.orbs_done_at = nil
						invoker_mem.retries = 0
						invoker_mem.pending_since = t
						invoker_mem.next_at = t
						fight.invoker_fast_tick(hero, tag, false)
						return true
					end
				end
			end
		end
	end
	if t - (invoker_mem.last_orb_at or -99) < 0.07 then return false end
	local desired
	local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
	if t < (invoker_mem.wex_burst_until or 0) and lv.W > 0 then
		desired = "W"
	elseif inv_is_invis(hero) then
		if lv.W > 0 then desired = "W" end
	elseif NPC.IsAttacking(hero) and lv.E > 0 then
		desired = "E"
	elseif hp < 0.65 and lv.Q > 0 then
		desired = "Q"
	elseif NPC.IsRunning(hero) and lv.W > 0 then
		desired = "W"
	elseif lv.E > 0 then
		desired = "E"
	elseif lv.W > 0 then
		desired = "W"
	elseif lv.Q > 0 then
		desired = "Q"
	end
	if not desired or not orbs[desired] then return false end
	local cur = invoker_bar(hero)
	local same = 0
	for i = 1, #cur do if cur[i] == desired then same = same + 1 end end
	if same >= 3 then return false end
	if Ability.IsCastable(orbs[desired], NPC.GetMana(hero)) then
		if Ability.CastNoTarget(orbs[desired], false, false, true, tag or "dc_inv_orb")==false then return false end
		invoker_mem.last_orb_at = t
		return true
	end
	return false
end

-- High-frequency tick (called before 0.1s think throttle in selfplay & every tick in combo)
-- so minimal-orb bursts + Invoke finish in ~100-160ms instead of 1.5s!
function fight.invoker_fast_tick(hero, tag, push)
	if not hero or not Entity.IsAlive(hero) then return false end
	local hname = (NPC.GetUnitName(hero) or ""):lower()
	if not hname:find("invoker", 1, true) then return false end
	local t = GameRules.GetGameTime()
	local hidx = Entity.GetIndex(hero)
	if invoker_mem.last_seen > t + 30 or invoker_mem.hero ~= hidx then
		inv_reset_mem(hidx)
	end
	invoker_mem.last_seen = t
	inv_dump_slots_once(hero)
	local want = invoker_mem.want
	if not want then return false end
	local function fail_want(reason)
		local d_c, f_c = inv_slots(hero)
		local iab = inv_get_invoke(hero)
		local inm = iab and Ability.GetName(iab) or "nil"
		local ok_cd, icd = false, -1
		local ok_ca, ica = false, false
		if iab then
			ok_cd, icd = pcall(Ability.GetCooldown, iab)
			ok_ca, ica = pcall(Ability.IsCastable, iab, NPC.GetMana(hero) or 0)
		end
		local bar_s = table.concat(invoker_bar(hero), "")
		log("invoker invoke FAIL:", want:gsub("^invoker_", ""), "why=" .. tostring(reason),
			"d=" .. tostring(d_c), "f=" .. tostring(f_c), "inv=" .. tostring(inm),
			"cd=" .. string.format("%.1f", ok_cd and (icd or 0) or -1), "cast=" .. tostring(ok_ca and ica), "bar=" .. bar_s)
		-- If Invoke went on CD (>0.5s) yet slot D is nil, Umbrella's C++ hides this custom _dc ability -> skip it for the match
		if want~="invoker_sun_strike" and reason == "slot_timeout" and ok_cd and (icd or 0) > 0.5 and d_c == nil then
			invoker_mem.cast_broken[want] = true
		end
		invoker_mem.fail_until[want] = t + 6.0
		invoker_mem.want, invoker_mem.presses, invoker_mem.idx, invoker_mem.invoked_at, invoker_mem.orbs_done_at = nil, nil, 1, nil, nil
		invoker_mem.retries = 0
		return false
	end
	if NPC.HasState(hero, SILENCED) or NPC.IsStunned(hero) or NPC.HasState(hero, HEXED) then
		invoker_mem.want = nil
		return false
	end
	local d_c, f_c = inv_slots(hero)
	if d_c == want or f_c == want then
		invoker_mem.want, invoker_mem.presses, invoker_mem.idx, invoker_mem.invoked_at, invoker_mem.orbs_done_at = nil, nil, 1, nil, nil
		invoker_mem.retries = 0
		invoker_mem.fail_until[want] = nil
		invoker_mem.last_invoke_ok = t
		return false
	end
	if t - (invoker_mem.pending_since or 0) > 1.45 then
		return fail_want("deadline")
	end
	if t < (invoker_mem.next_at or 0) then return true end
	local orbs, lv = inv_orb_info(hero)
	local recipe = INVOKER_SPELLS[want]
	if not recipe or not inv_recipe_learned(recipe, lv) then
		invoker_mem.want = nil
		return false
	end
	local lat = inv_latency()
	if not invoker_mem.invoked_at then
		if invoker_mem.presses and invoker_mem.idx <= #invoker_mem.presses then
			local letter = invoker_mem.presses[invoker_mem.idx]
			local orb = orbs[letter]
			if orb and Ability.IsCastable(orb, NPC.GetMana(hero)) then
				-- Orbs ALWAYS use push=false (like invoker_pro.txt) so Dodger / built-in scripts never block them
				if Ability.CastNoTarget(orb,false,false,true,tag or "dc_inv_orb")==false then
					invoker_mem.next_at=t+0.04
					return true
				end
				invoker_mem.last_orb_at = t
				local is_last = (invoker_mem.idx == #invoker_mem.presses)
				local same_next = (not is_last) and (invoker_mem.presses[invoker_mem.idx + 1] == letter)
				invoker_mem.idx = invoker_mem.idx + 1
				invoker_mem.next_at = t + (is_last and 0.025 or (same_next and 0.036 or 0.018))
			else
				invoker_mem.next_at = t + 0.04
			end
			return true
		end
		if not invoker_bar_matches(invoker_bar(hero), recipe) then
			if not invoker_mem.orbs_done_at then
				invoker_mem.orbs_done_at = t
			end
			if t < invoker_mem.orbs_done_at + math.max(0.085, lat + 0.055) then
				return true
			end
			if (invoker_mem.retries or 0) < 2 then
				invoker_mem.retries = (invoker_mem.retries or 0) + 1
				invoker_mem.presses = invoker_presses_full(recipe)
				invoker_mem.idx = 1
				invoker_mem.orbs_done_at = nil
				invoker_mem.next_at = t
				return true
			end
			return fail_want("bar_mismatch")
		end
		local invoke_ab = inv_get_invoke(hero)
		local ok_cd, icd = false, 99
		local ok_ca, ica = false, false
		if invoke_ab then
			ok_cd, icd = pcall(Ability.GetCooldown, invoke_ab)
			ok_ca, ica = pcall(Ability.IsCastable, invoke_ab, NPC.GetMana(hero) or 0)
		end
		if not invoke_ab or not ok_cd or (icd or 0) > 0.05 or not (ok_ca and ica) then
			return fail_want("inv_uncastable")
		end
		-- Invoke ALWAYS uses push=false (like invoker_pro.txt) so Dodger / built-in scripts never block it
		if Ability.CastNoTarget(invoke_ab,false,false,true,tag or "dc_inv")==false then
			invoker_mem.next_at=t+0.04
			return true
		end
		mark(invoke_ab)
		invoker_mem.invoked_at = t
		invoker_mem.next_at = t + math.max(0.08, lat + 0.05)
		return true
	end
	if t >= invoker_mem.invoked_at + math.max(0.32, lat * 2.5 + 0.18) then
		return fail_want("slot_timeout")
	end
	return true
end

-- Main Invoker combat decision brain. Returns:
--   "cast", cast_point   -> directly cast a spell this tick
--   "invoke", 0.03       -> orb/invoke sequence active in flight
--   false                -> nothing to invoke/cast (caller can attack / use items)
function fight.invoker_step(hero, ctx, allow_fn)
	local hname = (NPC.GetUnitName(hero) or ""):lower()
	if not hname:find("invoker", 1, true) then return false end
	if NPC.HasState(hero, SILENCED) or NPC.IsStunned(hero) or NPC.HasState(hero, HEXED) then return false end
	local t = GameRules.GetGameTime()
	local hidx = Entity.GetIndex(hero)
	if invoker_mem.last_seen > t + 30 or invoker_mem.hero ~= hidx then
		inv_reset_mem(hidx)
	end
	invoker_mem.last_seen = t
	inv_dump_slots_once(hero)

	-- Do not finish a previous wave's recipe after the target, safety
	-- window or user selection changes. Preserve the state of other spells.
	local candidates=fight.invoker_plan(ctx)
	local quick=candidates==pack_plan and #ctx.units<6
	local want=invoker_mem.want
	if want then
		local keep=false
		for _,canon in ipairs(candidates) do
			if canon==want and inv_spell_allowed(canon,allow_fn) then
				local ab=inv_find_ability(hero,canon,inv_slots(hero))
				keep=(ab or canon=="invoker_sun_strike") and (not allow_fn or allow_fn(ab and Ability.GetName(ab) or canon.."_dc")~=false)
				break
			end
		end
		if not keep then
			invoker_mem.want,invoker_mem.presses,invoker_mem.idx=nil,nil,1
			invoker_mem.invoked_at,invoker_mem.orbs_done_at=nil,nil
		end
	end
	-- Advance any in-flight invoke first
	if invoker_mem.want then
		if fight.invoker_fast_tick(hero, ctx.tag, ctx.push) then
			return "invoke", 0.03
		end
	end

	local _, lv = inv_orb_info(hero)
	local invoke_ab = inv_get_invoke(hero)
	local mana = NPC.GetMana(hero) or 0
	local inv_ready = false
	if invoke_ab then
		local ok_cd, icd = pcall(Ability.GetCooldown, invoke_ab)
		local ok_ca, ica = pcall(Ability.IsCastable, invoke_ab, mana)
		inv_ready = ok_cd and (icd or 0) <= 0.05 and ok_ca and ica and not Ability.IsHidden(invoke_ab)
	end

	local d_c,f_c,d_ab,f_ab=inv_slots(hero)
	local eval_ctx=ctx
	if ctx.boss_fight and candidates~=escape_plan then
		eval_ctx=setmetatable({units={ctx.boss_u},focus=ctx.boss_u},{__index=ctx})
	end
	local best_canon, best_ab, best_in_slot, best_score = nil, nil, false, -1

	for i = 1, #candidates do
		local canon = candidates[i]
		local recipe = INVOKER_SPELLS[canon]
		if recipe and not invoker_mem.cast_broken[canon] and inv_recipe_learned(recipe, lv) and inv_spell_allowed(canon, allow_fn) then
			if t >= (invoker_mem.fail_until[canon] or 0) and t - (invoker_mem.cast_at[canon] or -99) >= 0.45 then
				local ab, in_slot = inv_find_ability(hero,canon,d_c,f_c,d_ab,f_ab)
				local can_use = false
				if in_slot and ab then
					local ok_r, rdy = pcall(ready, hero, ab)
					if ok_r then
						can_use = rdy == true
					else
						can_use = t >= (invoker_mem.cd_until[canon] or 0) and mana >= 100
					end
				elseif inv_ready then
					can_use = inv_spell_cd(canon,ab,t)<=0.15 and can_prepare(invoke_ab,ab,mana,canon)
				end
				if can_use and (not allow_fn or allow_fn(ab and Ability.GetName(ab) or canon.."_dc")~=false)
					and (not ab or fight.cast_window(ab, ctx)) then
					local ok_eval, sc = inv_eval_cast(hero, canon, ab, canon=="invoker_ghost_walk" and ctx or eval_ctx, false)
					if ok_eval and sc > 0 then
						-- Strongly prefer firing a ready spell already in D/F before invoking a new one!
						local total = sc + (in_slot and 38 or 0)
						if quick and canon=="invoker_deafening_blast" then total=total+22 end
						if total > best_score then
							best_canon, best_ab, best_in_slot, best_score = canon, ab, in_slot, total
						end
					end
				end
			end
		end
	end

	if not best_canon then
		if candidates~=escape_plan then
			fight.invoker_auto_orbs(hero, ctx.tag, ctx.push, allow_fn,candidates)
		end
		return false
	end

	if best_in_slot and best_ab then
		local fired, cp = inv_eval_cast(hero, best_canon, best_ab, best_canon=="invoker_ghost_walk" and ctx or eval_ctx, true)
		if fired then
			if invoker_mem.cast_at[best_canon]==t then
				cp=math.max(cp or 0.05,Ability.GetCastPoint(best_ab,false) or Ability.GetCastPoint(best_ab,true) or 0)
			end
			log("invoker cast:", best_canon:gsub("^invoker_", ""))
			return "cast", cp or 0.05
		end
		return false
	end

	-- Not currently in D/F -> queue minimal-orb burst invoke and fire first orb immediately!
	local recipe = INVOKER_SPELLS[best_canon]
	local cur = invoker_bar(hero)
	local presses = invoker_minimal_orbs(cur, recipe)
	ctx.invoke_spell=best_canon
	invoker_mem.want = best_canon
	invoker_mem.presses = presses
	invoker_mem.idx = 1
	invoker_mem.invoked_at = nil
	invoker_mem.orbs_done_at = nil
	invoker_mem.retries = 0
	invoker_mem.pending_since = t
	invoker_mem.next_at = t
	log("invoker invoke:", best_canon:gsub("^invoker_", ""), "orbs=" .. tostring(#presses))
	fight.invoker_fast_tick(hero, ctx.tag, ctx.push)
	return "invoke", 0.03
end

-- A held shard can precede HasShard. Only active slots can issue a use order.
-- A passive shard can open the upgrade picker without a separate item cast.
local function inv_shard(hero, t, tag, send_choice)
	local m = invoker_mem
	if m.shard_done or t < m.shard_next_t then return false end
	m.shard_next_t = t + 0.35
	local shard, slot
	for i = 0, 5 do
		local item = NPC.GetItemByIndex(hero, i)
		local name = item and Ability.GetName(item)
		if name == "item_aghanims_shard" or name == "item_aghanims_shard_roshan" then
			shard, slot = item, i
			break
		end
	end
	local consumed = NPC.HasModifier(hero, "modifier_item_aghanims_shard_consumed")
	if not shard and not consumed and not (NPC.HasShard and NPC.HasShard(hero))
		and not NPC.HasModifier(hero, "modifier_item_aghanims_shard") then return false end

	local ok, uid = pcall(Entity.GetField, hero, "m_nShardUpgradeID")
	local known = ok and type(uid) == "number"
	if known and uid > 0 then
		m.shard_done = true
		if m.shard_tries > 0 or m.shard_casts > 0 then log("invoker: shard confirmed", uid) end
		return false
	end
	if shard and not consumed then
		local idx = Entity.GetIndex(shard)
		if m.shard_item ~= idx then
			m.shard_item, m.shard_casts, m.shard_retry, m.shard_tries = idx, 0, 0, 0
		end
		local kind = fight.self_cast_kind(shard)
		if kind and not Ability.IsPassive(shard) and t >= m.shard_retry then
			if Ability.IsHidden(shard) or not Ability.IsActivated(shard) or Ability.IsInAbilityPhase(shard)
				or not Ability.IsCastable(shard, NPC.GetMana(hero)) then return false end
			local delay = math.max(0.12, (Ability.GetCastPoint(shard) or 0) + 0.08)
			local sent, result
			if kind == "unit" then
				sent, result = pcall(Ability.CastTarget, shard, hero, false, false, true, tag)
			else
				sent, result = pcall(Ability.CastNoTarget, shard, false, false, true, tag)
			end
			m.shard_casts = m.shard_casts + 1
			m.shard_retry = t + (m.shard_casts < 3 and 2.5 or 12)
			local accepted = sent and result ~= false
			log("invoker: shard", "slot=" .. slot, kind, accepted and "requested" or "rejected")
			if accepted then
				m.shard_next_t = t + math.max(0.6, delay)
				return true, delay
			end
			m.shard_next_t = m.shard_retry
			return false
		end
	end
	-- An item click may only open the picker. Confirm through the upgrade ID,
	-- never by treating an accepted order as a successful upgrade.
	if not known and m.shard_tries >= 6 then return false end
	m.shard_tries = m.shard_tries + 1
	m.shard_next_t = t + (m.shard_tries <= 6 and 1.1 or 8)
	return send_choice(false, 2, m.shard_tries) -- EMP Pull
end

-- Auto-select Invoker's Aghanim's Scepter (and Shard) upgrade ability once purchased (Dota 7.40+/7.41+):
-- reads C_DOTA_BaseNPC::m_nScepterUpgradeID / m_nShardUpgradeID and sends CDOTAClientMsg_ChooseAghanimUpgrade
-- with async Panorama DOTAAghanimUpgradePicker fallback ($.Schedule open -> select option -> ConfirmButton).
-- IMPORTANT: NEVER check static Ability.GetLevelSpecialValueFor("cataclysm_count"/"twister_distance_interval") as
-- "already picked" — KV special values are ALWAYS > 0 even when m_nScepterUpgradeID == 0 (unpicked)!
function fight.invoker_pick_aghanim(hero, tag)
	if not hero or not Entity.IsAlive(hero) then return false end
	local hname = (NPC.GetUnitName(hero) or ""):lower()
	if not hname:find("invoker", 1, true) then return false end
	local t = GameRules.GetGameTime()
	local hidx = Entity.GetIndex(hero)
	if invoker_mem.hero ~= hidx or invoker_mem.last_seen > t + 30 then
		inv_reset_mem(hidx)
	end
	invoker_mem.last_seen = t

	local function send_choice(is_scepter, want_id, attempt)
		local s_bool = is_scepter and "true" or "false"
		local slot_mode = attempt % 3
		if slot_mode == 1 and NetChannel and NetChannel.SendNetMessage then
			local payload = string.format('{"aghanim_id":%d,"scepter":%s,"target_entindex":%d}', want_id, s_bool, hidx)
			local ok, sent = pcall(NetChannel.SendNetMessage, "CDOTAClientMsg_ChooseAghanimUpgrade", payload)
			if ok and sent ~= false then
				log("invoker: sent ChooseAghanimUpgrade", is_scepter and "scepter" or "shard", "id=" .. tostring(want_id), "ent=" .. tostring(hidx))
				return true
			end
		elseif slot_mode == 0 and NetChannel and NetChannel.SendNetMessage then
			local payload = string.format('{"aghanim_id":%d,"scepter":%s}', want_id, s_bool)
			local ok, sent = pcall(NetChannel.SendNetMessage, "CDOTAClientMsg_ChooseAghanimUpgrade", payload)
			if ok and sent ~= false then
				log("invoker: sent ChooseAghanimUpgrade (default ent)", is_scepter and "scepter" or "shard", "id=" .. tostring(want_id))
				return true
			end
		end
		if Panorama and Panorama.GetPanelByName and Engine and Engine.RunScript then
			local ok_h, hud = pcall(Panorama.GetPanelByName, "DotaHud", false)
			if ok_h and hud then
				local js = string.format([[
(function(){
	var hud = $.GetContextPanel();
	while (hud && hud.GetParent && hud.GetParent()) hud = hud.GetParent();
	if (!hud) return;
	function findByType(p, t) {
		if (!p) return null;
		if (p.paneltype === t) return p;
		var n = p.GetChildCount ? p.GetChildCount() : 0;
		for (var i = 0; i < n; i++) {
			var r = findByType(p.GetChild(i), t);
			if (r) return r;
		}
		return null;
	}
	function findClickable(p, d) {
		if (!p || d > 4) return null;
		if (p.paneltype === "Button" || p.paneltype === "RadioButton") return p;
		var n = p.GetChildCount ? p.GetChildCount() : 0;
		for (var i = 0; i < n; i++) {
			var r = findClickable(p.GetChild(i), d + 1);
			if (r) return r;
		}
		return null;
	}
	var picker = findByType(hud, "DOTAAghanimUpgradePicker");
	if (!picker) return;
	function selectAndConfirm() {
		if (!picker || !picker.IsValid || !picker.IsValid()) return;
		var list = picker.FindChildTraverse("UpgradeList");
		if (list && list.GetChildCount() > 0) {
			var idx = %d;
			if (idx < 0 || idx >= list.GetChildCount()) idx = 0;
			var opt = list.GetChild(idx);
			if (opt) {
				$.DispatchEvent("Activated", opt, "mouse");
				var inner = findClickable(opt, 0);
				if (inner && inner !== opt) $.DispatchEvent("Activated", inner, "mouse");
			}
		}
		$.Schedule(0.12, function(){
			if (!picker || !picker.IsValid || !picker.IsValid()) return;
			var confirm = picker.FindChildTraverse("ConfirmButton");
			if (confirm && confirm.enabled !== false) {
				$.DispatchEvent("Activated", confirm, "mouse");
			}
			$.DispatchEvent("DOTAAghanimConfirmUpgrade", picker);
		});
	}
	if (!picker.BHasClass("ShowPicker")) {
		var aghs = findByType(hud, "DOTAAghsStatusDisplay");
		var btn = aghs && (aghs.FindChildTraverse("%s") || aghs.FindChildTraverse("%s"));
		if (btn) $.DispatchEvent("Activated", btn, "mouse");
		else $.DispatchEvent("DOTAAghanimShowUpgradePicker", picker, %d);
		$.Schedule(0.16, selectAndConfirm);
	} else {
		selectAndConfirm();
	}
})();]],
					want_id - 1,
					is_scepter and "AghsStatusScepterContainer" or "AghsStatusShardContainer",
					is_scepter and "ScepterContainer" or "ShardContainer",
					is_scepter and 1 or 0
				)
				local ok_js = pcall(Engine.RunScript, js, hud)
				if ok_js then
					log("invoker: triggered DOTAAghanimUpgradePicker UI", is_scepter and "scepter" or "shard", "id=" .. tostring(want_id))
					return true
				end
			end
		end
		return false
	end

	if invoker_mem.want or NPC.HasState(hero, HEXED) or NPC.HasState(hero, scope.MUTED) then return false end
	local requested, delay = inv_shard(hero, t, tag, send_choice)
	if requested then return true, delay end

	-- Aghanim's Scepter (ID 2 = Tornado Twisters: highest AoE DPS in Dark Carnival PvE;
	--    if Solar Mirror relic is owned, ID 3 = Cataclysm synergizes directly with Sun Strike!)
	if not invoker_mem.scepter_done then
		local has_scepter = fight.has_scepter(hero)
			or NPC.GetItem(hero, "item_ultimate_scepter", true) ~= nil
			or NPC.GetItem(hero, "item_ultimate_scepter_2", true) ~= nil
			or NPC.HasModifier(hero, "modifier_item_ultimate_scepter_roshan")
		if has_scepter then
			local ok_f, uid = pcall(Entity.GetField, hero, "m_nScepterUpgradeID")
			local has_field = ok_f and type(uid) == "number"
			local already = has_field and uid > 0
			if already then
				invoker_mem.scepter_done = true
				if (invoker_mem.scepter_tries or 0) > 0 then
					log("invoker: scepter upgrade confirmed (id=" .. tostring(uid) .. ")")
				end
			elseif (not has_field) and (invoker_mem.scepter_tries or 0) >= 6 then
				invoker_mem.scepter_done = true
			elseif t >= (invoker_mem.scepter_next_t or 0) then
				invoker_mem.scepter_tries = (invoker_mem.scepter_tries or 0) + 1
				invoker_mem.scepter_next_t = t + (invoker_mem.scepter_tries <= 6 and 1.1 or 8.0)
				local want_scep = NPC.HasModifier(hero, "modifier_item_dark_carnival_relic_solar_mirror") and 3 or 2
				send_choice(true, want_scep, invoker_mem.scepter_tries)
				return true
			end
		end
	end

	return false
end

scope.inv_reset_mem = inv_reset_mem
end
