return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local dist, has, B_UNIT, B_POINT = scope.dist, scope.has, scope.B_UNIT, scope.B_POINT
local B_NO_TARGET, MUTED, ready, mark = scope.B_NO_TARGET, scope.MUTED, scope.ready, scope.mark
local cast_route_ok, special, is_dc_boss_name, MAGIC_IMMUNE = scope.cast_route_ok, scope.special, scope.is_dc_boss_name, scope.MAGIC_IMMUNE

local press_names={"legion_commander_press_the_attack_dc","legion_commander_press_the_attack"}
local odds_names={"legion_commander_overwhelming_odds_dc","legion_commander_overwhelming_odds"}
local arena_names={"legion_commander_gladiators_unite","legion_commander_gladiators_unite_dc"}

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
		local pta_m = hb.find_ab(hero, press_names, spell_enabled)
		local oo_m = hb.find_ab(hero, odds_names, spell_enabled)
		local ult_m = hb.find_ab(hero, arena_names, spell_enabled)
		local spells_ready = (pta_m and ready(hero, pta_m)) or (oo_m and ready(hero, oo_m))
			or (ult_m and ready(hero, ult_m) and precious_ok(ctx))
		if not spells_ready then
			fire_nt("item_mask_of_madness")
		end
	end
	return fired, first_nm
end

local function relic_stats(hero,key)
	local name="item_dark_carnival_relic_"..key
	local mod=NPC.GetModifier and NPC.GetModifier(hero,"modifier_"..name)
	local item=mod and mod~=true and Modifier.GetAbility and Modifier.GetAbility(mod) or NPC.GetItem(hero,name,true)
	return function(field,base)
		local v=hb.valid_ab(item) and special(item,{field})
		return v and v>0 and v or base
	end
end

local function eligible(u)
	return fight.volley_target(u,false) and not NPC.IsIllusion(u.npc)
end

-- A high weight, captain, ancient or lone hero does not make an encounter boss.
local function stage_boss(u)
	local name = u.name or NPC.GetUnitName(u.npc) or ""
	return NPC.IsBoss(u.npc) or scope.is_dc_boss_name(name)
		or name:find("dark_carnival_boss", 1, true) or name:find("puppet_king", 1, true)
end

-- In the event variant strong dispel is an upgrade. A second heal
-- is useful only when we can also clear a new disable.
local function control(unit, strong)
	local m = Enum.ModifierState
	local function state(flag) return flag and NPC.HasState(unit, flag) end
	if strong and (NPC.IsStunned(unit) or state(m.MODIFIER_STATE_HEXED)
		or state(m.MODIFIER_STATE_TAUNTED)) then return 4 end
	if state(m.MODIFIER_STATE_FEARED) then return 4 end
	if state(m.MODIFIER_STATE_SILENCED) or state(m.MODIFIER_STATE_ROOTED) then return 3 end
	if state(m.MODIFIER_STATE_DISARMED) then return 2 end
	return 0
end

function fight.press_target(pta,unit)
	local strong=Ability.GetName(pta)==press_names[2] or special(pta,{"strong_dispel"})>0
	local cc=control(unit,strong)
	if cc>0 then return cc end
	if hb.has_mod(unit,"modifier_legion_commander_press_the_attack")
		or hb.has_mod(unit,"modifier_legion_commander_press_the_attack_dc") then return nil end
	return 0
end

-- Compare recent damage and hit frequency, including ranged attacks.
function fight.press_hit(unit,t,amount)
	local recent=fight.press_hits or {}
	fight.press_hits=recent
	local id=Entity.GetIndex(unit)
	local p=recent[id]
	if not p or p.unit~=unit or t<p.at or t-p.at>1.25 or t-p.start>1.5 then
		p={unit=unit,start=t,n=0,damage=0}
		recent[id]=p
	end
	p.at,p.n,p.damage=t,p.n+1,p.damage+amount
end

-- Strong dispel takes priority over routine regeneration. Never chase an ally to cast.
function fight.legion_rescue(hero, ctx, allow_fn, frontline, barrier_cost)
	local pta = hb.find_ab(hero, press_names, allow_fn)
	if not hb.ready_ok(hero,pta,ctx,true) then return false end
	local hx, hy = origin(hero)
	local range = hb.ab_range(hero, pta, 700)
	local team = Entity.GetTeamNum(hero)
	local best, score, urgent, info
	local t=GameRules.GetGameTime()
	local pyre=fight.has_relic(hero,"pyrebrand") and not ctx.exit_rush and not ctx.dodge_pending
	local stats=pyre and relic_stats(hero,"pyrebrand")
	local radius=pyre and stats("burn_radius",600) or 600
	local regen=pyre and stats("max_health_regen_pct",1)*0.01 or 0
	local factor=pyre and stats("burn_regen_pct",100)*0.01 or 0
	local function consider(mate)
		if not Entity.IsAlive(mate) or Entity.IsDormant(mate) or Entity.GetTeamNum(mate) ~= team
			or (NPC.IsIllusion(mate) or fight.is_double(mate)) or NPC.HasState(mate, Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then return end
		local x, y = origin(mate)
		if dist(hx, hy, x, y) > range then return end
		local hp = Entity.GetHealth(mate) / math.max(1, Entity.GetMaxHealth(mate))
		local cc = fight.press_target(pta,mate)
		if not cc then return end
		local recent=fight.press_hits and fight.press_hits[Entity.GetIndex(mate)]
		if recent and (recent.unit~=mate or t<recent.at or t-recent.at>1.25) then recent=nil end
		local hits=recent and recent.n or 0
		local loss=recent and recent.damage/math.max(1,Entity.GetMaxHealth(mate)) or 0
		local contact,close,boss=0,0,false
		for _,u in ipairs(ctx.units or {}) do
			if u.visible~=false and not (u.decoy or u.prio_destroy) and (u.hp or 1)>0 then
				local d2=(x-u.x)^2+(y-u.y)^2
				if d2<=radius^2 then
					contact=contact+1
					if d2<=320^2 then close=close+1 end
					if u.big or (u.npc and stage_boss(u)) then boss=true end
				end
			end
		end
		local engaged=hits>0 or (contact>0 and NPC.IsAttacking(mate))
		local early=frontline and mate==hero and hp>0.65 and hp<=0.82
		local heal=hp<=0.65 or early or (hp<=0.86 and engaged)
		local burn=pyre and engaged and (boss or (contact>=3 and (close>=2 or hits>=2)))
		if cc==0 then
			if not fight.can_heal(mate) or not (heal or burn) then return end
			if hp>0.65 then
				if not heal and (ctx.mana or 1)<0.28 then return end
				if barrier_cost and fight.order_mana(hero,ctx)<barrier_cost+(Ability.GetManaCost(pta) or 0) then return end
			end
		end
		local pressure=math.min(4,hits)*0.12+math.min(0.5,loss)*1.6+math.min(4,close)*0.055
		local rank=cc*5+(hp<=0.25 and 4 or 0)+(1-hp)+pressure
		if cc==0 and not heal then rank=rank*0.25-1 end
		if burn then
			local per_sec=(NPC.GetHealthRegen and NPC.GetHealthRegen(mate) or 0)+Entity.GetMaxHealth(mate)*regen
			rank=rank+math.min(0.35,math.min(6,contact)*math.max(0,per_sec)*factor/800)
		end
		if not best or rank>score then
			best,score,urgent=mate,rank,cc>0 or hp<=0.25
			info={hp=hp,hits=hits,cc=cc,contact=contact,burn=burn}
		end
	end
	consider(hero)
	for _, mate in ipairs(fight.heroes()) do if mate ~= hero then consider(mate) end end
	if not best or (not urgent and ctx.max_cast_point and (Ability.GetCastPoint(pta, false) or 0) > ctx.max_cast_point) then return false end
	ctx.aim_log=string.format(" press=%s target_hp=%.0f%% hits=%d cc=%d near=%d pyre=%s",
		NPC.GetUnitName(best),info.hp*100,info.hits,info.cc,info.contact,tostring(info.burn))
	local beh = hb.ab_beh(pta)
	if has(beh, B_POINT) and not has(beh, B_UNIT) then
		local x, y = origin(best)
		return hb.cast_pos(pta, x, y, ctx)
	end
	return hb.cast_tgt(pta, best, ctx)
end

-- Count actual predicted centers, without the hull allowance used for damaging spells.
local function cluster(hero, units, radius, reach, delay)
	local t=GameRules.GetGameTime()
	local hx, hy = origin(hero)
	local group = {}
	for _, u in ipairs(units) do
		if eligible(u) and fight.expected_health(u,Entity.GetHealth(u.npc),t,delay)>0 then
			group[#group+1] = {x=u.x+(u.vx or 0)*delay, y=u.y+(u.vy or 0)*delay,
				vx=0, vy=0, hull=0,
				weight=(u.name or ""):find("captain",1,true) and 2 or 1}
		end
	end
	if #group == 0 then return end
	local x,y,_,hits = fight.best_circle(hx,hy,group,radius,reach,0,nil,true)
	if not x or hits == 0 then return end
	local sx, sy = 0, 0
	for _, p in ipairs(group) do
		if dist(x,y,p.x,p.y) <= radius then
			sx, sy = sx + p.x, sy + p.y
		end
	end
	-- Center the ring on the pack when that preserves every hit and our own margin.
	local mx, my = sx / hits, sy / hits
	local scale = math.min(1, reach / math.max(1, dist(hx,hy,mx,my)))
	mx, my = hx + (mx-hx)*scale, hy + (my-hy)*scale
	for _, p in ipairs(group) do
		if dist(x,y,p.x,p.y) <= radius and dist(mx,my,p.x,p.y) > radius then return x,y end
	end
	return mx,my
end

-- Count survivors at impact and two later snapshots at the same cast centre.
-- A moving pack is worth waiting for only if more enemies will still be alive.
local function contact(hero,units,t,radius,delay,ctx,x,y)
	if not x then x,y=origin(hero) end
	local count,near,melee,boss,soon,later,edge=0,0,false,false,0,0,0
	local rr=radius*radius
	for _,u in ipairs(units) do
		local vx,vy=u.vx or 0,u.vy or 0
		local dx,dy=u.x-x+vx*delay,u.y-y+vy*delay
		local d2=dx*dx+dy*dy
		if d2<=(radius+720)^2 and eligible(u) then
			local hp=Entity.GetHealth(u.npc)
			if d2<=rr and fight.expected_health(u,hp,t,delay)>0 then
				count=count+1
				if d2<=420*420 then near=near+1 end
				if d2<=220*220 then melee=true end
				local name=u.name or NPC.GetUnitName(u.npc) or ""
				if not ctx.survival_wave and not name:find("captain",1,true)
					and ((ctx.boss_fight and ctx.boss_u and ctx.boss_u.npc==u.npc)
					or name=="npc_dota_boss_cogliacci" or name=="npc_dota_practice_cogliacci") then boss=true end
			end
			if d2>rr and d2<=(radius+240)^2 and dx*vx+dy*vy<=0 and not u.ranged
				and fight.expected_health(u,hp,t,delay+0.55)>0 then edge=edge+1 end
			if (dx+vx*0.55)^2+(dy+vy*0.55)^2<=rr and fight.expected_health(u,hp,t,delay+0.55)>0 then soon=soon+1 end
			if (dx+vx*1.1)^2+(dy+vy*1.1)^2<=rr and fight.expected_health(u,hp,t,delay+1.1)>0 then later=later+1 end
		end
	end
	return count,melee and near>=3,boss,math.max(soon,later),edge,melee and near>=2
end

local function odds_worth(hero,ctx,n,boss,incoming,shield,edge)
	if n==0 or (n==1 and not boss) then return false end
	local urgent=shield and ctx.hp<=0.55 or ctx.exit_rush or (ctx.wave_left and ctx.wave_left<=1.5)
	local need=urgent and 2 or (fight.has_relic(hero,"bronze_legion_emblem") and 4 or 3)
	if not boss and n<need then return false end
	-- Do not sacrifice a dense pack or an urgent barrier for one more creep.
	local growing=incoming>n and (n<5 or incoming>=n+2)
	-- Fresh spawns can have zero velocity during the first observation.
	-- Bound the hold so a stuck or stationary group never starves Q.
	if not urgent and n<7 and (growing or (not boss and n<=4 and edge>=2)) then
		local t=GameRules.GetGameTime()
		local w=hb.odds_wait
		if not w or w.hero~=hero or t<w.last or t-w.last>1.3 then
			w={hero=hero,start=t}
			hb.odds_wait=w
		end
		w.last=t
		if t-w.start<(growing and 1.15 or 0.55) then return false end
	end
	hb.odds_wait=nil
	ctx.aim_log=" odds_targets="..n.." forecast="..incoming.." min="..need..(boss and " boss" or "")..(shield and " shield" or "")
	return true
end

local function arena_plan(hero,ctx,ult,t,delay)
	local r=special(ult,{"radius","arena_radius"})
	if r<280 or r>1400 then r=625 end
	local reach=math.max(0,math.min(hb.ab_range(hero,ult,500)-8,r-125))
	local horn=fight.has_relic(hero,"commanders_warhorn")
	local level=math.min(horn and 4 or 3,math.max(1,Ability.GetLevel(ult)))
	local cap=special(ult,{"permanent_bonus_damage_max"})
	local creep=special(ult,{"bonus_damage_per_unit"})
	local captain=special(ult,{"bonus_damage_per_captain"})
	if cap==0 then cap=3+3*level end
	if creep==0 then creep=1 end
	if captain==0 then captain=4*level end
	local duration=special(ult,{"duration"})
	if duration<3 or duration>30 then duration=12 end
	local opening=ctx.wave_age and ctx.wave_age<4
	local ending=not opening and ctx.wave_left and ctx.wave_left<=duration+3
	local hx,hy=origin(hero)
	local group,near={},0
	local allies={}
	if horn then
		for _,mate in ipairs(fight.heroes()) do
			if mate~=hero and Entity.GetTeamNum(mate)==Entity.GetTeamNum(hero) and Entity.IsAlive(mate)
				and not Entity.IsDormant(mate) and not NPC.IsIllusion(mate) and not fight.is_double(mate) then
				local ax,ay=origin(mate)
				allies[#allies+1]={x=ax,y=ay}
			end
		end
	end
	local inner=r-42
	local contact=math.min(500,inner)
	for _,u in ipairs(ctx.units) do
		local vx,vy=u.vx or 0,u.vy or 0
		local x,y=u.x+vx*delay,u.y+vy*delay
		local d2=(x-hx)^2+(y-hy)^2
		if d2<=(reach+inner)^2 and fight.volley_target(u,true) and not u.hero and not stage_boss(u) then
			local hp=Entity.GetHealth(u.npc)
			if fight.expected_health(u,hp,t,delay)>0 then
				local major=(u.name or NPC.GetUnitName(u.npc) or ""):find("captain",1,true)
				local close=d2<=contact^2 and (u.x-hx)^2+(u.y-hy)^2<=contact^2
				if close then near=near+1 end
				local reward=major and captain or creep
				group[#group+1]={x=x,y=y,vx=0,vy=0,hull=0,weight=reward+0.01,
					reward=reward,near=close,major=major,fx=x+vx*0.55,fy=y+vy*0.55,
					dying=fight.expected_health(u,hp,t,delay+0.55)<=0}
			end
		end
	end
	if #group<4 or near<3 then return end
	-- Use per-cast permanent damage as the normal goal. A large wave is
	-- valuable even after the cap, since excess damage lasts for this room.
	local picked
	local function worth_casting(x,y,hits)
		if hits<4 then return false end
		local n,close,gain,leaders=0,0,0,0
		for _,p in ipairs(group) do
			if (p.x-x)^2+(p.y-y)^2<=inner^2 and (p.dying or (p.fx-x)^2+(p.fy-y)^2<=r^2) then
				n,gain=n+1,gain+p.reward
				if p.near then close=close+1 end
				if p.major then leaders=leaders+1 end
			end
		end
		if n<4 or close<3 then return false end
		if opening and (n<8 or close<5) then return false end
		if not ending and (gain<cap or (leaders==0 and n<6)) then return false end
		-- With Warhorn evaluate all legal centres. Trooper kills reward
		-- allies inside this particular circle, even on equal-yield casts.
		local friends=0
		for _,a in ipairs(allies) do
			if (a.x-x)^2+(a.y-y)^2<=inner^2 then friends=friends+1 end
		end
		local score=gain+friends*0.15+math.min(n,30)*0.004-dist(hx,hy,x,y)*0.000005
		if not horn or not picked or score>picked.score then
			picked={x=x,y=y,r=r,duration=duration,count=n,close=close,gain=gain,cap=cap,score=score}
		end
		return not horn
	end
	fight.best_circle(hx,hy,group,inner,reach,0,nil,false,nil,worth_casting)
	return picked
end

function hb.legion(hero, ctx, allow_fn)
	local units = ctx.units
	if not units or #units==0 then return fight.legion_rescue(hero,ctx,allow_fn) end
	local t = GameRules.GetGameTime()
	local oo=hb.find_ab(hero,odds_names,allow_fn)
	local can_odds,delay=hb.ready_ok(hero,oo,ctx)
	local beh=can_odds and hb.ab_beh(oo) or 0
	local point=has(beh,B_POINT) and not has(beh,B_NO_TARGET)
	local radius=can_odds and hb.radius(oo,600) or 600
	local count,frontline,boss,incoming,edge,pressure=0,false,false,0,0,false
	if can_odds or (ctx.hp>0.65 and ctx.hp<=0.82 and #units>=3) then
		count,frontline,boss,incoming,edge,pressure=contact(hero,units,t,radius,delay or 0.2,ctx)
	end
	frontline=frontline and ctx.hp<=0.82 and not ctx.dodge_only and not ctx.dodge_pending
		and not ctx.exit_rush and not ctx.spotlight and (not ctx.wave_left or ctx.wave_left>1.5)
	local barrier_cost
	if (frontline or (pressure and ctx.hp<=0.55)) and can_odds and not point and ((NPC.HasShard and NPC.HasShard(hero))
		or NPC.HasModifier(hero,"modifier_item_aghanims_shard")
		or NPC.HasModifier(hero,"modifier_item_aghanims_shard_consumed")) then
		barrier_cost=Ability.GetManaCost(oo) or 0
	end
	local saved,cp,instant=fight.legion_rescue(hero,ctx,allow_fn,frontline,barrier_cost)
	if saved then return true,cp,instant end
	if ctx.dodge_only then return false end
	local active = fight.lc_arena and fight.lc_arena.owner==hero and t < fight.lc_arena.until_t
	local ult = hb.find_ab(hero, arena_names, allow_fn)
	-- Establish the arena before using AoE, so kills can earn permanent damage.
	if #units>=4 and ult and not active and not ctx.exit_rush and not ctx.dodge_pending
		and not ctx.kiting and not ctx.spotlight and (not ctx.wave_left or ctx.wave_left>2)
		and (not barrier_cost or fight.order_mana(hero,ctx)>=barrier_cost+(Ability.GetManaCost(ult) or 0)) then
		local ready_ult,cast_time=hb.ready_ok(hero,ult,ctx)
		local plan=ready_ult and arena_plan(hero,ctx,ult,t,cast_time)
		if plan then
			local ok,cast,inst=hb.cast_pos(ult,plan.x,plan.y,ctx)
			if ok then
				fight.lc_arena={owner=hero,x=plan.x,y=plan.y,r=plan.r,radius=plan.r,
					center=Vector(plan.x,plan.y,Entity.GetAbsOrigin(hero).z),until_t=t+cast_time+plan.duration,
					ability=ult,started=t,verify_at=t+cast_time+0.65}
				ctx.aim_log=string.format(" arena=%d close=%d potential=%g cap=%g age=%.1f left=%s",
					plan.count,plan.close,plan.gain,plan.cap,ctx.wave_age or -1,tostring(ctx.wave_left))
				return true,cast,inst
			end
		end
	end

	if can_odds then
		if point then
			local x,y=cluster(hero,units,radius,hb.ab_range(hero,oo,900),delay)
			if x then
				local n,_,leader,more,outer=contact(hero,units,t,radius,delay,ctx,x,y)
				if odds_worth(hero,ctx,n,leader,more,false,outer) then return hb.cast_pos(oo,x,y,ctx) end
			end
		elseif odds_worth(hero,ctx,count,boss,incoming,barrier_cost,edge) then
			return hb.cast_nt(oo,ctx)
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
