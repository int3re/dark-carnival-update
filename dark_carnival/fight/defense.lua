return function(scope)
local use, fight, sent = scope.use, scope.fight, scope.sent
local item_is_active, item_charges, has, B_UNIT = scope.item_is_active, scope.item_charges, scope.has, scope.B_UNIT
local cast_route_ok, mark, B_NO_TARGET, B_POINT = scope.cast_route_ok, scope.mark, scope.B_NO_TARGET, scope.B_POINT
local ready, B_TOGGLE, log, HEXED = scope.ready, scope.B_TOGGLE, scope.log, scope.HEXED
local MUTED, dist, SILENCED, INVULNERABLE = scope.MUTED, scope.dist, scope.SILENCED, scope.INVULNERABLE
local OUT_OF_GAME, __hero_channel_like, MAGIC_IMMUNE, UNTARGETABLE = scope.OUT_OF_GAME, scope.__hero_channel_like, scope.MAGIC_IMMUNE, scope.UNTARGETABLE

--#region Reactive Defense
-- Frame-accurate (60 Hz) survival layer: runs BEFORE the 10 Hz think throttle and even while
-- the native dodger owns movement (issues zero move orders — instant defensive casts/toggles only).
local rd = {
	shared = use("assets.dc_shared"),
	ROOTED = Enum.ModifierState.MODIFIER_STATE_ROOTED,
	DISARMED = Enum.ModifierState.MODIFIER_STATE_DISARMED,
	STUNNED = Enum.ModifierState.MODIFIER_STATE_STUNNED,
	ATTACK_IMMUNE = Enum.ModifierState.MODIFIER_STATE_ATTACK_IMMUNE,
	WINDOW = 0.45,
	CAP = 32,
	MIN_DT = 0.032,
	last_t = -99,
	airlock_t = -99,
	armlet_toggle_t = -99,

	hist = {},
	spell_c = nil,
}

rd.DISPEL_SPELLS = {"press_the_attack", "aphotic_shield", "fortunes_end"}
rd.SELF_SAVE_SPELLS = {
	"shallow_grave", "false_promise", "time_lapse", "enrage",
	"shadow_dance", "fates_edict", "press_the_attack", "frost_shield",
	"shadow_wave", "snakekiss", "reactive_tazer", "windrun",
	"resonant_pulse", "blade_fury", "blur", "guardian_angel", "cold_embrace",
}
rd.TEAM_SAVE_SPELLS = {
	"shallow_grave", "false_promise", "fates_edict", "frost_shield",
	"press_the_attack", "shadow_wave", "snakekiss", "reactive_tazer",
	"battle_hunger", "cold_embrace", "guardian_angel", "bodyguard",
	"voodoo_restoration", "solar_guardian",
}

function rd.reset()
	rd.last_t = -99
	rd.armlet_toggle_t = -99
	rd.next_cycle,rd.rearm=0,nil
	rd.hist = {}
	rd.wind_owner,rd.wind_at,rd.wind_next=nil,nil,nil
	rd.shared.ally_cyclone_until=nil
	rd.spell_c = nil
end

-- Yield to observed external orders, including manual toggles, for a short
-- window. A loaded but idle helper does not own the item for the whole game.
function rd.ext_armlet_active(iname,t)
	local sh=rd.shared
	local last=sh and sh.ext_toggle_at and sh.ext_toggle_at[iname]
	return last~=nil and t>=last and t-last<1.5
end

function fight.ext_armlet_active(iname)
	return rd.ext_armlet_active(iname,GameRules.GetGameTime()) or rd.rearm~=nil
end

local function toggle(arm,t,push,tag)
	if Ability.Toggle(arm,false,push,true,tag)==false then return false end
	mark(arm)
	rd.armlet_toggle_t=t
	return true
end

-- Both items have a short switch cooldown. Wait for the off state before
-- attempting the second order. Never send another off order on a stale read.
function rd.restore(hero,t,push,tag)
	local p=rd.rearm
	if not p then return false end
	if p.hero~=hero or t<p.start or t-p.start>1 or rd.ext_armlet_active(p.name,t)
		or NPC.GetItem(hero,p.name,true)~=p.item then rd.rearm=nil return false end
	if t<p.due then return false end
	if Ability.GetToggleState(p.item) then
		if p.sent or t-p.start>0.22 then rd.rearm=nil end
		return false
	end
	if NPC.IsStunned(hero) or NPC.HasState(hero,MUTED) or NPC.HasState(hero,HEXED)
		or (Ability.GetCooldown(p.item) or 0)>0 then return false end
	if toggle(p.item,t,push,tag) then
		p.sent=true
		p.due=t+0.12
		return true
	end
	p.due=t+0.05
	return false
end

function rd.armlet(hero,arm,t,hp,near,melee,burst,invulnerable,channeling,push,tag)
	local name=Ability.GetName(arm)
	if rd.rearm or rd.ext_armlet_active(name,t) or channeling or invulnerable
		or t-rd.armlet_toggle_t<0.6 or (Ability.GetCooldown(arm) or 0)>0 then return false end
	local on=Ability.GetToggleState(arm)
	if not on then
		if near>0 and (hp<0.30 or melee>0 or name=="item_berserkers_sabatons") and
			Ability.IsCastable(arm,NPC.GetMana(hero)) then return toggle(arm,t,push,tag) end
		return false
	end
	local sh=rd.shared
	local pos=Entity.GetAbsOrigin(hero)
	local unsafe=sh and (sh.dc_dodger_pending or (sh.dodge_until or 0)>t
		or (sh.danger_at and sh.danger_at(pos.x,pos.y)>0))
	local drain=scope.special(arm,{"unholy_health_drain_per_second"})
	if unsafe or burst*Entity.GetMaxHealth(hero)>math.max(45,drain)*rd.WINDOW+3 or melee>1 then return false end
	if near==0 then
		if hp<0.92 then return toggle(arm,t,push,tag) end
		return false
	end
	local str=scope.special(arm,{"unholy_bonus_strength"})
	if str<=0 then str=name=="item_armlet" and 25 or 30 end
	local health=Entity.GetHealth(hero)
	if hp>0.32 or health>str*22*0.88 or t<(rd.next_cycle or 0) then return false end
	local cd=scope.special(arm,{"toggle_cooldown"})
	if cd>0.12 then return false end
	if toggle(arm,t,push,tag) then
		rd.rearm={hero=hero,item=arm,name=name,start=t,due=t+math.max(cd,0.04)}
		rd.next_cycle=t+1.4
		return true
	end
	return false
end

function rd.sample(idx, t, hp_frac, ignore_burst)
	local b = rd.hist[idx]
	if not b then
		b = {t = {}, hp = {}, head = 0, count = 0}
		rd.hist[idx] = b
	end
	local head = (b.head % rd.CAP) + 1
	b.head = head
	b.t[head] = t
	b.hp[head] = hp_frac
	if b.count < rd.CAP then b.count = b.count + 1 end
	if ignore_burst then return 0, 99.0 end

	local peak_hp, peak_t = hp_frac, t
	local n = b.count
	for i = 1, n do
		local st = b.t[i]
		local dt = t - st
		if dt >= 0.005 and dt <= rd.WINDOW then
			local shp = b.hp[i]
			if shp > peak_hp + 0.0001 or (shp >= peak_hp - 0.0001 and st < peak_t) then
				peak_hp, peak_t = shp, st
			end
		end
	end
	local burst = peak_hp - hp_frac
	if burst <= 0.001 then return 0, 99.0 end
	local dt_drop = math.max(0.05, t - peak_t)
	local dps = burst / dt_drop
	local ttk = (dps > 0.02) and (hp_frac / dps) or 99.0
	return burst, ttk
end

function rd.scan_inv(hero)
	local inv = {}
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(hero, slot)
		if it then
			local ok_n, name = pcall(Ability.GetName, it)
			if ok_n and type(name) == "string" and name ~= "" and not inv[name] then
				inv[name] = it
			end
		end
	end
	local neut = NPC.GetItemByIndex(hero, 16)
	if neut then
		local ok_n, name = pcall(Ability.GetName, neut)
		if ok_n and type(name) == "string" and name ~= "" and not inv[name] then
			inv[name] = neut
		end
	end
	return inv
end

function rd.get_spells(hero)
	local idx = Entity.GetIndex(hero)
	local tc = os.clock()
	local sc = rd.spell_c
	if sc and sc.idx == idx and tc < sc.until_t then return sc.list end
	local list = {}
	for i = 0, 15 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and (not Entity.IsAbility or (pcall(Entity.IsAbility, ab) and Entity.IsAbility(ab))) then
			local ok_n, name = pcall(Ability.GetName, ab)
			if ok_n and type(name) == "string" and name ~= "" and not name:find("^special_bonus") then
				list[#list + 1] = {ab = ab, name = name:lower()}
			end
		end
	end
	rd.spell_c = {idx = idx, until_t = tc + 0.45, list = list}
	return list
end

function rd.find_spell(spells, kw)
	for i = 1, #spells do
		local e = spells[i]
		if e.name:find(kw, 1, true) then
			local ab = e.ab
			if not Entity.IsAbility or (pcall(Entity.IsAbility, ab) and Entity.IsAbility(ab)) then
				return ab, e.name
			end
		end
	end
	return nil, nil
end

function rd.item_ready(hero, it, t, mana, min_charges)
	if not it then return false end
	local ok_e = not Entity.IsAbility or (pcall(Entity.IsAbility, it) and Entity.IsAbility(it))
	if not ok_e then return false end
	local idx = Entity.GetIndex(it)
	local last = sent[idx]
	if last then
		local dt = t - last
		if dt < 0 then sent[idx] = nil elseif dt < 0.35 then return false end
	end
	local active, beh = item_is_active(it)
	if not active then return false end
	if not Ability.IsCastable(it, mana) then return false end
	if min_charges and item_charges(it) < min_charges then return false end
	return true, beh
end

function rd.cast_item(hero, it, beh, target, tag, push)
	if fight.item_buff_active(target or hero,it) then return false end
	if target and target ~= hero then
		if has(beh, B_UNIT) then
			if not cast_route_ok(tag, it, Entity.GetAbsOrigin(target)) then return false end
			if Ability.CastTarget(it, target, false, push, true, tag)==false then return false end
			mark(it)
			return true
		end
		return false
	end
	if has(beh, B_NO_TARGET) then
		if Ability.CastNoTarget(it, false, push, true, tag)==false then return false end
		mark(it)
		return true
	elseif has(beh, B_UNIT) then
		if Ability.CastTarget(it, hero, false, push, true, tag)==false then return false end
		mark(it)
		return true
	elseif has(beh, B_POINT) then
		if Ability.CastPosition(it, Entity.GetAbsOrigin(hero), false, push, true, tag)==false then return false end
		mark(it)
		return true
	end
	return false
end

function rd.cast_spell_on(hero, ab, target, max_dist, cur_dist, tag, push, dispel)
	if not ready(hero, ab) or (rd.spell_enabled and not rd.spell_enabled(ab))
		or (fight.nether_ward and fight.nether_ward(hero,nil,ab)) then return false end
	local name=Ability.GetName(ab)
	-- The reactive loop can run before the normal hero rotation.
	if target and (name:find("shallow_grave",1,true) or name:find("false_promise",1,true))
		and (scope.hb.promised(target) or scope.hb.graved(target)) then return false end
	if (name=="ursa_enrage" or name=="ursa_enrage_dc")
		and (NPC.HasModifier(hero,"modifier_ursa_enrage") or NPC.HasModifier(hero,"modifier_ursa_enrage_dc")) then return false end
	if name=="legion_commander_press_the_attack_dc" or name=="legion_commander_press_the_attack" then
		local cc=fight.press_target(ab,target)
		if not cc or (dispel and cc==0) or (target~=hero and fight.is_double(target)) then return false end
		-- Routine heals and Pyrebrand need the full team's pressure comparison.
		if cc==0 and target~=hero and Entity.GetHealth(target)>0.25*Entity.GetMaxHealth(target) then return false end
	end
	local beh = Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab) or 0
	if has(beh, B_TOGGLE) then return false end
	if has(beh, B_NO_TARGET) and not has(beh, B_UNIT) then
		if max_dist and cur_dist and cur_dist > max_dist then return false end
		if Ability.CastNoTarget(ab, false, push, true, tag)==false then return false end
		mark(ab)
		return true
	elseif has(beh, B_UNIT) then
		local base_rng = Ability.GetCastRange(ab) or 0
		local rng = base_rng > 0 and (base_rng + (NPC.GetCastRangeBonus(hero) or 0)) or 0
		if target ~= hero and rng > 0 and cur_dist and cur_dist > rng then return false end
		if not cast_route_ok(tag, ab, Entity.GetAbsOrigin(target)) then return false end
		if Ability.CastTarget(ab, target, false, push, true, tag)==false then return false end
		mark(ab)
		return true
	elseif has(beh, B_POINT) then
		local base_rng = Ability.GetCastRange(ab) or 0
		local rng = base_rng > 0 and (base_rng + (NPC.GetCastRangeBonus(hero) or 0)) or 0
		if target ~= hero and rng > 0 and cur_dist and cur_dist > rng then return false end
		if not cast_route_ok(tag, ab, Entity.GetAbsOrigin(target)) then return false end
		if Ability.CastPosition(ab, Entity.GetAbsOrigin(target), false, push, true, tag)==false then return false end
		mark(ab)
		return true
	end
	return false
end

function rd.try_item_self(hero, inv, name, t, mana, tag, push, reason, min_charges)
	local it = inv[name]
	if not it then return false end
	local ok, beh = rd.item_ready(hero, it, t, mana, min_charges)
	if not ok then return false end
	if rd.cast_item(hero, it, beh, hero, tag, push) then
		log("reactive", reason, name)
		if rd.shared and rd.shared.think_log then
			rd.shared.think_log("SAVE", "self:" .. name, string.format("60Hz Сейв %s | %s", name:gsub("^item_", ""), tostring(reason)), 1.0)
		end
		return true
	end
	return false
end

function rd.try_item_ally(hero, inv, name, ally, t, mana, tag, push, reason)
	local it = inv[name]
	if not it then return false end
	local ok, beh = rd.item_ready(hero, it, t, mana)
	if not ok or not has(beh, B_UNIT) then return false end
	local base_rng = Ability.GetCastRange(it) or 0
	local rng = base_rng > 0 and (base_rng + (NPC.GetCastRangeBonus(hero) or 0)) or 0
	if rng > 0 and ally.d > rng then return false end
	if rd.cast_item(hero, it, beh, ally.npc, tag, push) then
		log("reactive", reason, name, string.format("ally_hp=%.2f", ally.hp))
		if rd.shared and rd.shared.think_log then
			rd.shared.think_log("SAVE", "ally:" .. name, string.format("60Hz Сейв союзника (hp=%d%%) -> %s", math.floor(ally.hp * 100), name:gsub("^item_", "")), 1.0)
		end
		return true
	end
	return false
end

-- Reserve the ally cast for an impending capture or an unavoidable wheel.
-- The two item names have different target rules even at higher item levels.
local function unavailable(unit)
	return NPC.HasState(unit,INVULNERABLE) or NPC.HasState(unit,OUT_OF_GAME)
		or (UNTARGETABLE and NPC.HasState(unit,UNTARGETABLE))
		or NPC.HasModifier(unit,"modifier_eul_cyclone") or NPC.HasModifier(unit,"modifier_wind_waker_cyclone")
		or NPC.HasModifier(unit,"modifier_dark_carnival_mystery_box_in_box")
end

local function wheel_risk(field,unit,pos,t,horizon,own)
	local hull=NPC.GetHullRadius(unit) or 24
	local stuck=NPC.IsStunned(unit) or NPC.HasState(unit,rd.ROOTED)
	local speed=not stuck and NPC.GetMoveSpeed(unit) or 0
	local vx,vy=0,0
	if speed>0 and NPC.IsRunning(unit) then
		local rotation=Entity.GetRotation(unit)
		local f=rotation and rotation:GetForward()
		if f then vx,vy=f.x*speed,f.y*speed end
	end
	local eta,blade=field.wheel_impact(pos.x,pos.y,t,hull,vx,vy,horizon)
	if own then
		-- Turning to cast also stops our current movement.
		return eta or ((vx~=0 or vy~=0) and field.wheel_impact(pos.x,pos.y,t,hull,0,0,horizon))
	end
	if not eta then return end
	-- Even a perfectly timed sidestep could cover speed * eta.
	-- Avoid lifting teammates who can still walk clear of the lane.
	local lateral=math.abs((pos.x-blade.x)*blade.vy-(pos.y-blade.y)*blade.vx)/blade.spd
	if stuck or lateral+speed*eta<(blade.w or 70)+hull then return eta end
end

function fight.wind_ally(hero,t,tag)
	local sh=rd.shared
	if sh.dc_dodger_pending or sh.dc_spotlight_active or t<(sh.cyclone_until or 0)
		or t<(sh.ally_cyclone_until or 0) or not Entity.IsAlive(hero) then return false end
	if rd.wind_owner==hero and t>=(rd.wind_at or 0) and t<(rd.wind_next or 0) then return false end
	rd.wind_owner,rd.wind_at,rd.wind_next=hero,t,t+0.12
	local item=NPC.GetItem(hero,"item_wind_waker",false)
	if not item then return false end
	local active=false
	for i=0,5 do if NPC.GetItemByIndex(hero,i)==item then active=true;break end end
	if not active then return false end
	rd.wind_next=t+0.03
	local ok,beh=rd.item_ready(hero,item,t,NPC.GetMana(hero))
	if not ok or not has(beh,B_UNIT) or NPC.HasState(hero,MUTED) or NPC.HasState(hero,HEXED)
		or NPC.IsStunned(hero) or unavailable(hero) or Entity.GetHealth(hero)<0.35*Entity.GetMaxHealth(hero) then return false end
	local targets=Ability.GetTargetTeam(item)
	if targets and targets~=0 and not has(targets,scope.TEAM_FRIENDLY_BIT) then return false end
	local range=Ability.GetCastRange(item) or 0
	if range<=0 then return false end
	range=range+(NPC.GetCastRangeBonus(hero) or 0)-12
	local field=use("assets.dc_hazard")
	local p,team=Entity.GetAbsOrigin(hero),Entity.GetTeamNum(hero)
	if sh.box_eta then
		local box,_,_,watch=sh.box_eta(hero,t)
		if (box and box<=1.1) or (not box and watch) then return false end
	end
	if wheel_risk(field,hero,p,t,0.85,true) then return false end
	local lead=use("assets.dc_dodger").cyclone_window(item,true)
	local best,score,reason,hit,turn
	for _,a in ipairs(fight.heroes()) do
		if a~=hero and Entity.IsAlive(a) and not Entity.IsDormant(a) and Entity.GetTeamNum(a)==team
			and not NPC.IsIllusion(a) and not unavailable(a) and not NPC.IsChannellingAbility(a) then
			local ap=Entity.GetAbsOrigin(a)
			local d=dist(p.x,p.y,ap.x,ap.y)
			if d<=range then
				local face=NPC.GetTimeToFacePosition and NPC.GetTimeToFacePosition(hero,ap)
					or (NPC.GetTimeToFace and NPC.GetTimeToFace(hero,a)) or 0
				face=math.max(0,math.min(0.36,face))
				local eta=wheel_risk(field,a,ap,t,lead+face,false)
				local grab=sh.box_eta and sh.box_eta(a,t)
				-- Require measured approach. An unidentified prop in first sight has ETA zero.
				if not grab or grab<=0 or grab>lead+face+0.15 then grab=nil end
				local hp=Entity.GetHealth(a)/math.max(1,Entity.GetMaxHealth(a))
				local when=eta or grab
				if when and when>face+(Ability.GetCastPoint(item,false) or 0)
					and d+face*(NPC.IsRunning(a) and NPC.GetMoveSpeed(a) or 0)<=range then
					local value=(eta and 2 or 1)+(1-hp)-when
					if not score or value>score then
						best,score,reason,hit,turn=a,value,eta and "wheel" or "box",when,face
					end
				end
			end
		end
	end
	if not best or fight.busy(hero) then return false end
	local success,accepted=pcall(rd.cast_item,hero,item,beh,best,tag,false)
	if not success or not accepted then rd.wind_next=t+0.09;return false end
	sh.ally_cyclone_until=t+turn+math.max(0.15,lead)
	log("reactive","wind_ally",reason,string.format("target=%d eta=%.3f",Entity.GetIndex(best),hit))
	return true
end


--- Frame-accurate 60 Hz reactive defense tick (dispels, anti-oneshot, team anti-wipe, smart toggle-off).
---@param hero CHero
---@param tag string
---@param push boolean|nil
---@param opts table|nil  {items?: boolean, in_airlock?: boolean}
---@return boolean
function fight.reactive_defense_tick(hero, tag, push, opts)
	if not hero or not Entity.IsAlive(hero) or Entity.IsDormant(hero) then return false end
	local t = GameRules.GetGameTime()
	if t < rd.last_t then rd.reset() end
	if t - rd.last_t < rd.MIN_DT then return false end
	rd.last_t = t
	rd.spell_enabled=opts and opts.enabled

	if NPC.HasModifier(hero, "modifier_dark_carnival_mystery_box_in_box") then return false end
	push = push == true
	local allow_items = (opts == nil or opts.items ~= false)
	local in_airlock = (opts ~= nil and opts.in_airlock == true)
	-- Inside airlock (between waves): zero enemies exist — skip full Heroes/NPCs.GetAll() scan!
	-- Only run lightweight Armlet/Sabatons drain toggle-off at 2 Hz.
	if not allow_items or in_airlock then rd.rearm=nil
	elseif rd.restore(hero,t,push,tag) then return true end
	if in_airlock then
		if t - (rd.airlock_t or -99) < 0.45 then return false end
		rd.airlock_t = t
		if allow_items and not NPC.IsStunned(hero) and not NPC.HasState(hero, HEXED) and not NPC.HasState(hero, MUTED) then
			local inv_al = rd.scan_inv(hero)
			local arm_al = inv_al.item_armlet or inv_al.item_berserkers_sabatons
			if arm_al and Ability.GetToggleState(arm_al) and not rd.ext_armlet_active(Ability.GetName(arm_al),t) then
				local hp_al = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
				if hp_al < 0.90 then
					return toggle(arm_al,t,push,tag)
				end
			end
		end
		return false
	end

	local hidx = Entity.GetIndex(hero)
	local self_hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
	local mana = NPC.GetMana(hero) or 0
	local mana_frac = mana / math.max(1, NPC.GetMaxMana(hero) or 1)
	local ext_arm_t = (rd.shared and rd.shared.ext_armlet_t) or -99
	local self_burst, self_ttk = rd.sample(hidx, t, self_hp,
		(t - rd.armlet_toggle_t) < 0.18 or (t - ext_arm_t) < 0.25)

	local pos = Entity.GetAbsOrigin(hero)
	local hx, hy = pos.x, pos.y
	local team = Entity.GetTeamNum(hero)

	-- Sample living allies within 1150u using the per-frame cached hero list (4 heroes = O(1))
	local allies = {}
	local min_ally_hp = 1.0
	local any_ally_panic, any_ally_cc = false, false
	local all_heroes = fight.heroes()
	for i = 1, #all_heroes do
		local a = all_heroes[i]
		if a ~= hero and Entity.IsAlive(a) and not Entity.IsDormant(a) and not NPC.IsIllusion(a)
			and Entity.GetTeamNum(a) == team then
			local ap = Entity.GetAbsOrigin(a)
			local d = dist(hx, hy, ap.x, ap.y)
			if d <= 1150 then
				local aidx = Entity.GetIndex(a)
				local ahp = Entity.GetHealth(a) / math.max(1, Entity.GetMaxHealth(a))
				local aburst, attk = rd.sample(aidx, t, ahp, false)
				if ahp < min_ally_hp then min_ally_hp = ahp end
				local astun = NPC.IsStunned(a)
				local ahex = NPC.HasState(a, HEXED)
				local aroot = NPC.HasState(a, rd.ROOTED)
				local asil = NPC.HasState(a, SILENCED)
				local apanic = (ahp < 0.34 or aburst >= 0.22)
				local acc = (d <= 950) and (astun or ahex or aroot or asil)
				if apanic then any_ally_panic = true end
				if acc then any_ally_cc = true end
				allies[#allies + 1] = {
					npc = a, idx = aidx, d = d, hp = ahp, burst = aburst, ttk = attk,
					stunned = astun, hexed = ahex, rooted = aroot, silenced = asil,
					panic = apanic, cc = acc,
				}
			end
		end
	end

	-- Nearby enemies (per-frame cached inside fight.enemies)
	local units = fight.enemies(hero, pos, 1150)
	local enemies_950, adj_threat, melee_hitting = 0, 0, 0
	for i = 1, #units do
		local u = units[i]
		local d = dist(hx, hy, u.x, u.y)
		if d <= 950 then
			enemies_950 = enemies_950 + 1
			if d <= 320 then melee_hitting = melee_hitting + 1 end
			if d <= 420 or (u.big and d <= 650) then
				adj_threat = adj_threat + (u.big and 2 or 1)
			end
		end
	end

	local self_stun = NPC.IsStunned(hero)
	local self_hex = NPC.HasState(hero, HEXED)
	local self_sil = NPC.HasState(hero, SILENCED)
	local self_muted = NPC.HasState(hero, MUTED)
	local channeling=__hero_channel_like(hero)
	local self_invuln = NPC.HasState(hero, INVULNERABLE) or NPC.HasState(hero, OUT_OF_GAME)

	-- 0) Smart Toggle Off (Armlet / Berserker's Sabatons / Revenant's Brooch / Voodoo Restoration)
	-- Yields combat Armlet control to any active external Armlet Abuse script; only cleans up out-of-combat drain.
	local inv = nil
	if allow_items and not self_muted and not self_stun and not self_hex then
		inv = rd.scan_inv(hero)
		local arm=inv.item_berserkers_sabatons or inv.item_armlet
		if arm and rd.armlet(hero,arm,t,self_hp,enemies_950,melee_hitting,self_burst,self_invuln,channeling,push,tag) then
			return true
		end
		local brooch = inv["item_revenants_brooch"]
		if brooch and Ability.GetToggleState(brooch) and (#units == 0 or mana_frac < 0.12) then
			local last_b = sent[Entity.GetIndex(brooch)]
			if not last_b or t - last_b >= 0.5 then
				Ability.Toggle(brooch, false, push, true, tag)
				mark(brooch)
				return true
			end
		end
	end
	if not self_stun and not self_hex and not self_sil and ((#units == 0 and self_hp > 0.92 and min_ally_hp > 0.90) or mana_frac < 0.08) then
		local spells_v = rd.get_spells(hero)
		local voodoo = rd.find_spell(spells_v, "voodoo_restoration")
		if voodoo and Ability.GetLevel(voodoo) > 0 and Ability.GetToggleState(voodoo) then
			local last_v = sent[Entity.GetIndex(voodoo)]
			if not last_v or t - last_v >= 0.5 then
				Ability.Toggle(voodoo, false, push, true, tag)
				mark(voodoo)
				return true
			end
		end
	end

	if in_airlock then return false end

	local self_root = NPC.HasState(hero, rd.ROOTED)
	local self_disarm = NPC.HasState(hero, rd.DISARMED)
	local self_cc = (enemies_950 >= 1) and (self_root or self_sil or (self_disarm and (self_hp < 0.72 or adj_threat >= 2)))
	local in_fight = (enemies_950 > 0) or (self_burst >= 0.14)
	local self_panic = in_fight and not self_invuln and (
		(self_hp < 0.42 and (self_burst >= 0.18 or self_ttk < 1.8 or adj_threat >= 2))
		or self_hp < 0.28
		or (self_hp < 0.55 and (self_burst >= 0.30 or self_ttk < 0.9))
	)
	local ally_need_save = any_ally_panic and (enemies_950 > 0 or true)
	local ally_need_cc = any_ally_cc and (enemies_950 >= 1)

	-- Fast exit on quiet frames: zero spell/item scanning!
	if not self_cc and not self_panic and not ally_need_save and not ally_need_cc then
		return false
	end

	local spells = rd.get_spells(hero)
	if allow_items and not inv and not self_muted then inv = rd.scan_inv(hero) end

	-- Stunned/Hexed special case: Ursa Enrage with Aghanim's Scepter can be cast while disabled
	if self_stun or self_hex then
		if self_panic and not self_sil and NPC.HasScepter(hero) then
			local enr = rd.find_spell(spells, "enrage")
			if enr and rd.cast_spell_on(hero, enr, hero, nil, 0, tag, push) then
				log("reactive", "stun_enrage", string.format("hp=%.2f burst=%.2f", self_hp, self_burst))
				return true
			end
		end
		return false
	end

	local magic_imm = NPC.HasState(hero, MAGIC_IMMUNE)
	local atk_imm = NPC.HasState(hero, rd.ATTACK_IMMUNE)
	local untarget = NPC.HasState(hero, UNTARGETABLE)

	-- 1) HARD DISPEL (Self first, then allies in 950u)
	if self_cc then
		if not self_sil and not channeling then
			for i = 1, #rd.DISPEL_SPELLS do
				local ab = rd.find_spell(spells, rd.DISPEL_SPELLS[i])
				if ab and rd.cast_spell_on(hero, ab, hero, nil, 0, tag, push) then
					log("reactive", "self_dispel_spell", Ability.GetName(ab))
					return true
				end
			end
		end
		if allow_items and inv and not self_muted then
			if rd.try_item_self(hero, inv, "item_lotus_orb", t, mana, tag, push, "self_dispel") then return true end
			if rd.try_item_self(hero, inv, "item_disperser", t, mana, tag, push, "self_dispel") then return true end
			if rd.try_item_self(hero, inv, "item_guardian_greaves", t, mana, tag, push, "self_dispel") then return true end
			if rd.try_item_self(hero, inv, "item_manta", t, mana, tag, push, "self_dispel") then return true end
			if rd.try_item_self(hero, inv, "item_dc_force_boots", t, mana, tag, push, "self_dispel") then return true end
			if rd.try_item_self(hero, inv, "item_force_boots", t, mana, tag, push, "self_dispel") then return true end
			if not magic_imm and (self_hp < 0.58 or adj_threat >= 2 or self_burst >= 0.15) then
				if rd.try_item_self(hero, inv, "item_black_king_bar", t, mana, tag, push, "self_dispel_bkb") then return true end
			end
		end
	end

	if ally_need_cc then
		table.sort(allies, function(a, b) return a.hp < b.hp end)
		for _, a in ipairs(allies) do
			if a.cc then
				if not self_sil and not channeling then
					for i = 1, #rd.DISPEL_SPELLS do
						local ab = rd.find_spell(spells, rd.DISPEL_SPELLS[i])
						if ab and rd.cast_spell_on(hero, ab, a.npc, nil, a.d, tag, push, true) then
							log("reactive", "ally_dispel_spell", Ability.GetName(ab), string.format("d=%.0f", a.d))
							return true
						end
					end
				end
				if allow_items and inv and not self_muted then
					if rd.try_item_ally(hero, inv, "item_lotus_orb", a, t, mana, tag, push, "ally_dispel") then return true end
					if rd.try_item_ally(hero, inv, "item_disperser", a, t, mana, tag, push, "ally_dispel") then return true end
				end
			end
		end
	end

	-- 2) SELF ANTI-ONESHOT
	if self_panic then
		local reason = string.format("self_panic hp=%.2f b=%.2f ttk=%.1f adj=%d", self_hp, self_burst, self_ttk, adj_threat)
		if allow_items and inv and not self_muted then
			-- 2a) Instant free/charge heals first
			if rd.try_item_self(hero, inv, "item_faerie_fire", t, mana, tag, push, reason) then return true end
			if rd.try_item_self(hero, inv, "item_greater_faerie_fire", t, mana, tag, push, reason) then return true end
			local wand_min = (self_hp < 0.22) and 3 or 5
			if rd.try_item_self(hero, inv, "item_magic_wand", t, mana, tag, push, reason, wand_min) then return true end
			if rd.try_item_self(hero, inv, "item_holy_locket", t, mana, tag, push, reason, wand_min) then return true end
			if rd.try_item_self(hero, inv, "item_magic_stick", t, mana, tag, push, reason, wand_min) then return true end
			if rd.try_item_self(hero, inv, "item_dark_carnival_health_potion", t, mana, tag, push, reason) then return true end
			if self_hp < 0.32 or self_ttk < 1.2 then
				if rd.try_item_self(hero, inv, "item_cheese", t, mana, tag, push, reason) then return true end
				if rd.try_item_self(hero, inv, "item_royale_with_cheese", t, mana, tag, push, reason) then return true end
			end
			-- 2b) Combat-continuing lifesteal / spell-lifesteal / BKB
			if tag~="dc_selfplay" and inv.item_satanic and enemies_950 > 0 and not self_disarm
				and not NPC.HasModifier(hero,"modifier_item_satanic_unholy")
				and fight.can_heal(hero) and fight.can_drain(hero,units) then
				if rd.try_item_self(hero, inv, "item_satanic", t, mana, tag, push, reason) then return true end
			end
			if inv.item_bloodstone and fight.need_bloodstone(hero,units) then
				if rd.try_item_self(hero, inv, "item_bloodstone", t, mana, tag, push, reason) then return true end
			end
			if not magic_imm and (self_hp < 0.40 or self_burst >= 0.20 or self_ttk < 1.5) then
				if rd.try_item_self(hero, inv, "item_black_king_bar", t, mana, tag, push, reason) then return true end
			end
		end
		-- 2c) Hero self-save spells
		if not self_sil then
			for i = 1, #rd.SELF_SAVE_SPELLS do
				local kw = rd.SELF_SAVE_SPELLS[i]
				local ok_kw = true
				if kw == "blade_fury" and magic_imm then ok_kw = false
				elseif kw == "cold_embrace" and not (self_hp < 0.28 or self_ttk < 0.9) then ok_kw = false end
				if ok_kw then
					local ab = rd.find_spell(spells, kw)
					if ab and rd.cast_spell_on(hero, ab, hero, nil, 0, tag, push) then
						local anm = Ability.GetName(ab)
						log("reactive", reason, anm)
						if rd.shared and rd.shared.think_log then
							rd.shared.think_log("SAVE", "sp:" .. anm, string.format("60Hz Сейв-скилл %s | %s", anm, tostring(reason)), 1.0)
						end
						return true
					end
				end
			end
			if mana_frac >= 0.12 then
				local voodoo = rd.find_spell(spells, "voodoo_restoration")
				if voodoo and Ability.GetLevel(voodoo) > 0 and not Ability.GetToggleState(voodoo) then
					local last_v = sent[Entity.GetIndex(voodoo)]
					if not last_v or t - last_v >= 0.5 then
						Ability.Toggle(voodoo, false, push, true, tag)
						mark(voodoo)
						log("reactive", reason, Ability.GetName(voodoo))
						return true
					end
				end
			end
		end
		-- 2d) Team-radius defensive items that also protect us immediately
		if allow_items and inv and not self_muted then
			if tag~="dc_selfplay" and rd.try_item_self(hero, inv, "item_crimson_guard", t, mana, tag, push, reason) then return true end
			if tag~="dc_selfplay" and rd.try_item_self(hero, inv, "item_pipe", t, mana, tag, push, reason) then return true end
			if rd.try_item_self(hero, inv, "item_guardian_greaves", t, mana, tag, push, reason) then return true end
			if rd.try_item_self(hero, inv, "item_mekansm", t, mana, tag, push, reason) then return true end
			if rd.try_item_self(hero, inv, "item_caduceus", t, mana, tag, push, reason) then return true end
			-- 2e) Emergency disengage / Shukuchi souvenir / ethereal / untargetable / self-Wind Waker
			if self_hp < 0.34 or self_ttk < 1.2 or self_burst >= 0.22 then
				if fight.shukuchi(hero,tag,push) then return true end
				if rd.try_item_self(hero, inv, "item_dc_force_boots", t, mana, tag, push, reason) then return true end
				if rd.try_item_self(hero, inv, "item_force_boots", t, mana, tag, push, reason) then return true end
				if not magic_imm and not atk_imm then
					if rd.try_item_self(hero, inv, "item_ghost", t, mana, tag, push, reason) then return true end
				end
				if not untarget then
					if rd.try_item_self(hero, inv, "item_book_of_shadows", t, mana, tag, push, reason) then return true end
				end
				if self_hp < 0.30 or self_ttk < 1.0 then
					if rd.try_item_self(hero, inv, "item_wind_waker", t, mana, tag, push, reason) then return true end
				end
			end
		end
	end

	-- 3) TEAM ANTI-WIPE (allies in 1150u with hp < 0.34 or burst_pct >= 0.22)
	if ally_need_save then
		table.sort(allies, function(a, b) return (a.hp - a.burst * 0.5) < (b.hp - b.burst * 0.5) end)
		local top_a = nil
		for i = 1, #allies do
			if allies[i].panic and (enemies_950 > 0 or allies[i].burst >= 0.22) then
				top_a = allies[i]
				break
			end
		end
		if top_a then
			local treason = string.format("team_save ally_hp=%.2f b=%.2f d=%.0f", top_a.hp, top_a.burst, top_a.d)
			-- 3a) Team AoE defense / heal items
			if allow_items and inv and not self_muted then
				if tag~="dc_selfplay" and rd.try_item_self(hero, inv, "item_crimson_guard", t, mana, tag, push, treason) then return true end
				if tag~="dc_selfplay" and rd.try_item_self(hero, inv, "item_pipe", t, mana, tag, push, treason) then return true end
				if rd.try_item_self(hero, inv, "item_guardian_greaves", t, mana, tag, push, treason) then return true end
				if rd.try_item_self(hero, inv, "item_mekansm", t, mana, tag, push, treason) then return true end
				if top_a.d <= 1000 and rd.try_item_self(hero, inv, "item_caduceus", t, mana, tag, push, treason) then return true end
			end
			-- 3b) Ally save spells (strictly within cast range so we never walk backward mid-dodge)
			if not self_sil then
				for _, a in ipairs(allies) do
					if a.panic and (enemies_950 > 0 or a.burst >= 0.22) then
						for i = 1, #rd.TEAM_SAVE_SPELLS do
							local kw = rd.TEAM_SAVE_SPELLS[i]
							local ab = rd.find_spell(spells, kw)
							if ab then
								if kw == "voodoo_restoration" then
									if a.d <= 650 and mana_frac >= 0.12 and Ability.GetLevel(ab) > 0 and not Ability.GetToggleState(ab) then
										local last_v = sent[Entity.GetIndex(ab)]
										if not last_v or t - last_v >= 0.5 then
											Ability.Toggle(ab, false, push, true, tag)
											mark(ab)
											log("reactive", treason, Ability.GetName(ab))
											return true
										end
									end
								elseif kw == "solar_guardian" then
									if not channeling and self_hp>0.35 and not rd.shared.dc_dodger_pending
										and not rd.shared.in_airlock and not (opts and opts.minigame)
										and (not opts or not opts.enabled or opts.enabled(ab))
										and fight.solar_guardian(hero,ab,{hero=hero,tag=tag,push=push,units=units,hp=self_hp,
											danger_fn=rd.shared.danger_at},a) then
										log("reactive", treason, Ability.GetName(ab))
										return true
									end
								elseif kw == "cold_embrace" then
									if (a.hp < 0.32 or a.burst >= 0.26) and rd.cast_spell_on(hero, ab, a.npc, nil, a.d, tag, push) then
										log("reactive", treason, Ability.GetName(ab))
										return true
									end
								elseif kw == "guardian_angel" then
									if rd.cast_spell_on(hero, ab, a.npc, 1150, a.d, tag, push) then
										log("reactive", treason, Ability.GetName(ab))
										return true
									end
								else
									if rd.cast_spell_on(hero, ab, a.npc, nil, a.d, tag, push) then
										log("reactive", treason, Ability.GetName(ab))
										return true
									end
								end
							end
						end
					end
				end
			end
			-- 3c) Targeted ally save items (strictly in cast range)
			if allow_items and inv and not self_muted then
				for _, a in ipairs(allies) do
					if a.panic and (enemies_950 > 0 or a.burst >= 0.22) then
						if a.hp < 0.26 and not NPC.HasState(a.npc, UNTARGETABLE) then
							if rd.try_item_ally(hero, inv, "item_book_of_shadows", a, t, mana, tag, push, treason) then return true end
						end
						if rd.try_item_ally(hero, inv, "item_glimmer_cape", a, t, mana, tag, push, treason) then return true end
						if rd.try_item_ally(hero, inv, "item_pavise", a, t, mana, tag, push, treason) then return true end
						if rd.try_item_ally(hero, inv, "item_solar_crest", a, t, mana, tag, push, treason) then return true end
					end
				end
			end
		end
	end

	return false
end

fight.brain_resets[2] = rd.reset


--#endregion

scope.rd = rd
end
