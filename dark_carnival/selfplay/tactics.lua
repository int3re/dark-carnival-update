return function(scope)
local fight, spot, STATS, hero_key = scope.fight, scope.spot, scope.STATS, scope.hero_key
local run, ui, backstage_open, phase_left = scope.run, scope.ui, scope.backstage_open, scope.phase_left
local HERO_PLAN = scope.HERO_PLAN

--#region Fight
local function allowed_item(name, spec, panic)
	spec = spec or fight.ITEMS[name]
	if not spec or spec.dodge or spec.guard or name=="item_satanic" then return false end
	if panic then return spec.panic_save == true end
	return not spec.dodge_only and not spec.panic_save
end

-- These instant team items have their own combat priority. A hostile
-- focus, attack windup or distant caster must not gate a friendly aura.
local NO_TARGET=4
local last_guard,guard_hero,guard_room,guard_at={},nil,nil,-99
local function value(item,key,default)
	local v=Ability.GetLevelSpecialValueFor(item,key,math.max(1,Ability.GetLevel(item)))
	return v and v>0 and v or default
end

local function covered(a,item,kind)
	if kind=="attack" then
		if NPC.HasModifier(a,"modifier_item_crimson_guard_extra")
			or NPC.HasModifier(a,"modifier_item_dc_vermillion_robe_active")
			or NPC.HasModifier(a,"modifier_item_dc_vermillion_robe_extra") then return true end
	elseif kind=="pure" then
		-- Consecrated comes from the same item but its passive, short
		-- all-damage barrier is not the active Mega Shield.
		return NPC.HasModifier(a,"modifier_item_dc_arcanists_armor_barrier")
	end
	return fight.item_buff_active(a,item)
end

local function charges(item)
	if Ability.GetCurrentCharges then
		local ok,n=pcall(Ability.GetCurrentCharges,item)
		if ok and type(n)=="number" and n>0 then return n end
	end
	local ok,n=pcall(Entity.GetField,item,"m_iCurrentCharges")
	return ok and tonumber(n) or 0
end

-- Extra charges are usable before the previous aura expires. Never
-- reserve the whole duration solely because an order was submitted.
local function reserved(kind,t)
	local prev=last_guard[kind]
	if not prev then return false end
	local dt=t-prev.at
	if dt<0 or dt>=prev.duration then last_guard[kind]=nil return false end
	if not prev.spent and Entity.IsEntity(prev.item) then
		prev.spent=(Ability.GetCooldown(prev.item) or 0)>prev.cd+0.05 or charges(prev.item)<prev.charges
	end
	return prev.spent or dt<0.7
end

local function guard_target(a,team)
	local ms=Enum.ModifierState
	return Entity.IsEntity(a) and Entity.IsAlive(a) and not Entity.IsDormant(a)
		and Entity.GetTeamNum(a)==team and not NPC.IsIllusion(a)
		and not NPC.HasState(a,ms.MODIFIER_STATE_INVULNERABLE)
		and not (ms.MODIFIER_STATE_OUT_OF_GAME and NPC.HasState(a,ms.MODIFIER_STATE_OUT_OF_GAME))
		and not NPC.HasModifier(a,"modifier_dark_carnival_mystery_box_in_box")
end

-- Whip markers and bounce balls are real but do not always have an
-- exact arrival time. They are excluded by the lethal-save predictor.
local function magic_area(h,eta)
	return h.dt=="magic" and not (h.precaution or h.predicted) and eta<=0.55
		and (h.whip or h.burn or h.bounce or h.ability_name=="dark_carnival_cogliacci_bounce_attack")
end

local function guard_score(hero,item,spec,t,units)
	local kind=spec.guard
	local attacks=kind=="attack"
	local r=value(item,attacks and "bonus_aoe_radius" or "barrier_radius",1200)
	local pos,team=Entity.GetAbsOrigin(hero),Entity.GetTeamNum(hero)
	local score,why=0,nil
	local function offer(points,reason)
		if points>score then score,why=points,reason end
	end
	local H=not attacks and scope.use("assets.dc_hazard")
	if H and #H.active_list()==0 and (kind~="magic" or #H.safe_zones()==0) then return 0 end
	if attacks and #units==0 then return 0 end
	local area=false
	if kind=="magic" then
		for _,h in ipairs(H.active_list()) do
			if magic_area(h,0) then area=true break end
		end
	end
	local function consider(a)
		if not guard_target(a,team) then return end
		local p=Entity.GetAbsOrigin(a)
		if not p or (p.x-pos.x)^2+(p.y-pos.y)^2>r*r or covered(a,item,kind) then return end
		local hp=Entity.GetHealth(a)/math.max(1,Entity.GetMaxHealth(a))
		local extra=(1-hp)*3
		if not attacks then
			if kind=="magic" and NPC.HasState(a,Enum.ModifierState.MODIFIER_STATE_MAGIC_IMMUNE) then return end
			local hull=NPC.GetHullRadius(a) or 24
			if #H.active_list()>0 then
				local hits=H.imminent_hits(a,p.x,p.y,t,hull)
				if hits then
					for _,hit in ipairs(hits) do
						local h=hit.h
						if h.dt==kind and ((hit.damage or 0)>=100 or h.hp_pct or hp<0.5 or h.cc) then
							offer(12+extra-hit.tti,kind..(a==hero and "_self" or "_ally"))
							break
						end
					end
				end
				if kind=="pure" and H.wheel_impact(p.x,p.y,t,hull,0,0,0.55) then
					offer(12+extra,"wheel")
				elseif area and H.query(p.x,p.y,t,magic_area,0,hull).count>0 then
					offer(11+extra,"magic_area")
				end
			end
			if kind=="magic" and #H.safe_zones()>0 then
				-- The navigation margin is not part of the damage radius.
				local outside=true
				for _,z in ipairs(H.safe_zones()) do
					if not z.x or not z.y or (p.x-z.x)^2+(p.y-z.y)^2<=(z.r or 305)^2 then outside=false break end
				end
				if outside then offer(11+extra,"spotlight") end
			end
			return
		end
		local swings,closing,big=0,0,false
		local hull=NPC.GetHullRadius(a) or 24
		for _,u in ipairs(units) do
			if u.visible~=false and not (u.attack_only or u.prio_destroy or u.decoy) then
				local e=u.npc
				local dx,dy=p.x-u.x,p.y-u.y
				local reach=math.min(1200,u.reach or NPC.GetAttackRange(e) or 0)+(u.hull or 24)+hull+36
				local d2=dx*dx+dy*dy
				if d2<=reach*reach and not NPC.IsStunned(e) and not NPC.HasState(e,Enum.ModifierState.MODIFIER_STATE_DISARMED) then
					local d=math.sqrt(d2)
					local hit=scope.shared.static_hits and scope.shared.static_hits[Entity.GetIndex(e)]
					if hit and hit.source==e and t>=hit.at and t-hit.at<0.65 then
						if hit.unit==a then
							swings=swings+1
							big=big or u.big or u.elite or (NPC.GetMinDamage(e) or 0)>=Entity.GetMaxHealth(a)*0.08
						end
					elseif NPC.IsAttacking(e) then
						local rot=Entity.GetRotation(e)
						local f=rot and rot:GetForward()
						if not f or d<5 or dx*f.x+dy*f.y>=0.76*d then
							swings=swings+1
							big=big or u.big or u.elite or (NPC.GetMinDamage(e) or 0)>=Entity.GetMaxHealth(a)*0.08
						end
					elseif (u.vx or 0)*dx+(u.vy or 0)*dy>65*d then closing=closing+1 end
				end
			end
		end
		if (swings>0 and (big or swings+closing>=2 or hp<0.75)) or closing>=3 then
			offer(7+extra+math.min(2,swings),a==hero and "attacks_self" or "attacks_ally")
		end
	end
	consider(hero)
	for _,a in ipairs(fight.heroes()) do if a~=hero then consider(a) end end
	-- True Flame also damages enemies throughout the ACTIVE radius, not
	-- just the shorter passive Burn radius. Use only a real damage window.
	if spec.flame and not covered(hero,item,kind) then
		local count=0
		for _,u in ipairs(units) do
			if u.visible~=false and not (u.attack_only or u.prio_destroy or u.decoy or u.immune)
				and (u.x-pos.x)^2+(u.y-pos.y)^2<=r*r and not fight.transforming(u.npc,u.name,u.hp) then
				count=count+1
				if u.big and fight.boss_available(u) then offer(5,"flame_boss") end
			end
		end
		if count>=3 then offer(4,"flame_pack") end
	end
	return score,why
end

function scope.guard_step(hero,t)
	if guard_hero~=hero or guard_room~=run.encounter or t<guard_at then
		guard_hero,guard_room,guard_at,last_guard=hero,run.encounter,-99,{}
	end
	if t-guard_at<0.065 then return false end
	guard_at=t
	if not run.on or not ui.enable:Get() or not ui.fight:Get() or not ui.items:Get()
		or run.in_airlock or run.in_vestibule or run.minigame or run.dialog or run.interaction or fight.brawl
		or run.backstage_since or run.final_transition or (scope.shared.combo_held and scope.shared.combo_held())
		or t<(scope.shared.cyclone_until or 0) or t<(scope.shared.ally_cyclone_until or 0)
		or t<(run.manual_until or 0) or t<(run.external_until or 0) or backstage_open()
		or not Entity.IsAlive(hero) or Entity.IsDormant(hero) then return false end
	local best,score,reason,chosen,name,units=nil,0
	for slot=0,5 do
		local item=NPC.GetItemByIndex(hero,slot)
		local id=item and Ability.GetName(item)
		local spec=id and fight.ITEMS[id]
		if spec and spec.guard and not reserved(spec.guard,t) and not Ability.IsHidden(item)
			and not (Ability.IsActivated and Ability.IsActivated(item)==false)
			and (Ability.GetBehavior(item,true) or 0)%(NO_TARGET*2)>=NO_TARGET
			and Ability.IsCastable(item,NPC.GetMana(hero)) then
			local ms=Enum.ModifierState
			if NPC.HasState(hero,ms.MODIFIER_STATE_MUTED) or NPC.HasState(hero,ms.MODIFIER_STATE_HEXED)
				or scope.ext.control_locked(hero) or not guard_target(hero,Entity.GetTeamNum(hero))
				or NPC.IsChannellingAbility(hero) or fight.ship_pending(hero,scope.TAG) then return false end
			if spec.guard=="attack" and not units then
				scope.shared.static_watch=t+2
				for key,hit in pairs(scope.shared.static_hits or {}) do
					if hit.at>t or t-hit.at>0.9 then scope.shared.static_hits[key]=nil end
				end
				units=fight.enemies(hero,Entity.GetAbsOrigin(hero),2600)
			end
			local points,why=guard_score(hero,item,spec,t,units)
			if points>score or (points==score and points>0 and spec.flame) then
				best,score,reason,chosen,name=item,points,why,spec,id
			end
		end
	end
	if not best or fight.busy(hero) then return false end
	local attack=chosen.guard=="attack"
	local row={item=best,at=t,charges=charges(best),cd=Ability.GetCooldown(best) or 0,
		duration=value(best,attack and "duration" or "barrier_duration",attack and 7 or 8)}
	if Ability.CastNoTarget(best,false,false,true,scope.TAG)==false then return false end
	last_guard[chosen.guard]=row
	scope.log("item",name,reason)
	return true
end

-- Mini-dodger for Puppet King (Cogliacci) moving safe circle (spotlight) + spotlight hooks,
-- plus difficulty scaling, real EHP tank checks, hazard fields & enemy reachability filtering.
for key, value in pairs({
	boss = nil, boss_next = 0, radius = 230,
	lights = {}, tracks = {}, particles = {}, hooks = {},
	active = false, aim = nil, best = nil, logged_far = 0, last_phase = 0,
	DIFF_TABLE = {
		[1] = {diff = 1, engage = 1.00, buffer = 1.00, danger = 1.00, tank_ehp = 1800},
		[2] = {diff = 2, engage = 1.00, buffer = 1.00, danger = 1.00, tank_ehp = 1800},
		[3] = {diff = 3, engage = 0.78, buffer = 1.25, danger = 1.35, tank_ehp = 2800},
		[4] = {diff = 4, engage = 0.62, buffer = 1.45, danger = 1.65, tank_ehp = 4200},
		[5] = {diff = 5, engage = 0.52, buffer = 1.60, danger = 1.90, tank_ehp = 6200},
	},
	TRUE_TANKS = {
		axe = true, shredder = true, largo = true, mars = true,
		legion_commander = true, dawnbreaker = true,
		kunkka = true, spirit_breaker = true, dark_seer = true,
	},
}) do spot[key] = value end

function spot.diff_cfg()
	local d = tonumber(STATS and STATS.read_difficulty and STATS.read_difficulty()) or 1
	if d < 1 then d = 1 elseif d > 5 then d = 5 end
	return spot.DIFF_TABLE[d] or spot.DIFF_TABLE[1]
end

function spot.hero_ehp(hero)
	local max_hp = Entity.GetMaxHealth(hero) or 0
	local armor = (NPC.GetPhysicalArmorValue and NPC.GetPhysicalArmorValue(hero, false)) or 0
	local mult = armor >= 0 and (1 + 0.06 * armor) or (1 / (1 - 0.06 * armor))
	return max_hp * mult
end

function spot.is_melee_brawler(hero)
	if not hero or NPC.IsRanged(hero) then return false end
	local hk = hero_key(hero):lower()
	for k in pairs(spot.TRUE_TANKS) do
		if hk == k or hk:find(k, 1, true) then return true end
	end
	return false
end

function spot.is_true_tank(hero, dcfg)
	if not spot.is_melee_brawler(hero) then return false end
	dcfg = dcfg or spot.diff_cfg()
	local lvl = (NPC.GetCurrentLevel and NPC.GetCurrentLevel(hero)) or 1
	-- Scale EHP threshold smoothly with level so melee tanks can actually frontline in Act 1 on D4-D5
	local lvl_scale = math.min(1.0, 0.24 + lvl * 0.045)
	return spot.hero_ehp(hero) >= dcfg.tank_ehp * lvl_scale
end

-- How much the hero can stand in at once (in enemy weight: creep 1, boss 3, hero 4). Grows with
-- level, shrinks as health drops and scales dynamically with current Dark Carnival difficulty.
-- Team movement is separate from the per-hero spell registry (hb.DISPATCH).
spot.frontline = {axe=true, legion_commander=true, mars=true, shredder=true}
local legion_buff="modifier_legion_commander_gladiators_unite"
local mars_buff="modifier_mars_arena_of_blood_buff_dc"
local function arena_buff(unit,mars)
	if mars then return NPC.HasModifier(unit,mars_buff) end
	return NPC.HasModifier(unit,legion_buff) or NPC.HasModifier(unit,"modifier_dark_carnival_gladiators_unite")
end

-- Keep the actual point target when the client reports an allied or manual cast.
-- A queued/cancelled order alone does not confirm that an arena exists.
function spot.observe_arena(unit,ab,pos,t)
	if not Entity.IsAbility(ab) or not Entity.IsEntity(unit) then return end
	local name=Ability.GetName(ab)
	local mars=name=="mars_arena_of_blood_dc"
	if not mars and name~="legion_commander_gladiators_unite" and name~="legion_commander_gladiators_unite_dc" then return end
	local hero=Heroes.GetLocal()
	if not hero or not Entity.IsSameTeam(hero,unit) or NPC.IsIllusion(unit) then return end
	local r=value(ab,"radius",mars and 550 or 625)
	local start=t+(Ability.GetCastPoint(ab) or 0)+(mars and value(ab,"formation_time",0.1) or 0)
	run.arena_cast={owner=unit,mars=mars,x=pos.x,y=pos.y,center=Vector(pos.x,pos.y,pos.z or 0),
		r=r,radius=r,started=t,ability=ab,verify_at=start+0.65,until_t=start+value(ab,"duration",mars and 5.5 or 12)}
	run.arena_check=nil
end

local function live_ring(a,t)
	return a and t<a.until_t and (not a.started or t>=a.started)
		and (not a.verify_at or t<a.verify_at or (a.ability and Entity.IsAbility(a.ability)
			and (Ability.GetCooldown(a.ability) or 0)>0) or arena_buff(a.owner,a.mars))
end

function spot.arena(hero,t)
	local cast=run.arena_cast
	if cast then
		if not Entity.IsEntity(cast.owner) or not live_ring(cast,t) then run.arena_cast=nil
		elseif arena_buff(hero,cast.mars) or arena_buff(cast.owner,cast.mars)
			or (Entity.IsAbility(cast.ability) and (Ability.GetCooldown(cast.ability) or 0)>0) then return cast end
	end
	if run.arena_check and t<run.arena_check and t>=run.arena_check-0.12 then
		if run.arena and t<run.arena.until_t then return run.arena end
		return nil
	end
	run.arena_check=t+0.12
	-- Without a reported cast, anchor on the first confirmed buff, never
	-- move the estimated center with its owner or extend the timer each frame.
	local function observe(mate,mars)
		local on_hero=arena_buff(hero,mars)
		if not (on_hero or arena_buff(mate,mars)) then return end
		local prior=run.arena
		if prior and prior.owner==mate and prior.mars==mars and t>=prior.started then
			if t<prior.until_t then return prior end
			return
		end
		local ab=NPC.GetAbility(mate,mars and "mars_arena_of_blood_dc" or "legion_commander_gladiators_unite")
		local r=ab and value(ab,"radius",mars and 550 or 625) or (mars and 550 or 625)
		local duration=ab and value(ab,"duration",mars and 5.5 or 12) or (mars and 5.5 or 12)
		local anchor=on_hero and hero or mate
		local p=Entity.GetAbsOrigin(anchor)
		local expiry=t+duration
		local mod=NPC.GetModifier(anchor,mars and mars_buff or legion_buff)
		if not mars and not mod then mod=NPC.GetModifier(anchor,"modifier_dark_carnival_gladiators_unite") end
		if mod and Modifier.GetDieTime then
			local ok,die=pcall(Modifier.GetDieTime,mod)
			-- Aura modifiers can last just a fraction of a second and refresh.
			if ok and die and die>t+0.6 then expiry=math.min(expiry,die) end
		end
		return {owner=mate,mars=mars,center=Vector(p.x,p.y,p.z),x=p.x,y=p.y,r=r,
			radius=r,started=t,until_t=expiry,estimated=true}
	end
	local found
	for _,mate in ipairs(fight.heroes()) do
		if Entity.IsAlive(mate) and Entity.IsSameTeam(hero,mate) and not NPC.IsIllusion(mate) then
			local key=hero_key(mate):gsub("_dc$","")
			if key=="mars" or key=="legion_commander" then
				found=observe(mate,key=="mars")
				if found then break end
			end
		end
	end
	run.arena=found
	return found
end

-- First intersection with the playable disk, using measured velocity.
-- A stationary ranged enemy outside the wall is not an incoming wave.
local function incoming(a,u,dx,dy,left)
	local vx,vy=u.vx or 0,u.vy or 0
	local speed2=vx*vx+vy*vy
	local toward=-(dx*vx+dy*vy)
	if speed2<40^2 or toward<=0 then return end
	local disc=toward^2-speed2*(dx*dx+dy*dy-(a.r-12)^2)
	if disc<0 then return end
	local eta=(toward-math.sqrt(disc))/speed2
	if eta>=0 and eta+0.23<left then return eta,u.x+vx*eta,u.y+vy*eta end
end

function spot.arena_focus(arena,units,pos,range,t,hero)
	local best,cost,arrival,wait,x,y
	local inside={}
	local left=arena.until_t-t
	local speed=math.max(100,NPC.GetMoveSpeed(hero) or 300)
	arena.wait_x,arena.wait_y=nil,nil
	for _,u in ipairs(units) do
		if not u.no_basic_attack and fight.volley_target(u,true) then
			local dx,dy=u.x-arena.x,u.y-arena.y
			local distance=fight.dist(pos.x,pos.y,u.x,u.y)
			local reach=range+(u.hull or 24)
			local walk=math.max(0,distance-reach)
			if dx*dx+dy*dy<=(arena.r-8)^2 and (walk==0 or walk/speed+0.20<left) then
				inside[#inside+1]=u
				local hits=math.min(10,u.hits_to_kill or math.max(1,(u.hp or 1)/160))
				local score=walk*1.35+distance*0.18+hits*68
				if walk<1 then score=score-260 end
				if arena.victim==u.npc then score=score-132 end
				if hits<=1.15 then score=score-178 end
				if not best or score<cost then best,cost=u,score end
			elseif not best then
				local eta,ix,iy=incoming(arena,u,dx,dy,left)
				-- Mars can attack across the edge without walking out for a chase.
				if arena.mars and walk/speed+0.20<left then
					local radial=math.sqrt(dx*dx+dy*dy)
					local edge=arena.r-92
					local drift=math.max(0,dx*(u.vx or 0)+dy*(u.vy or 0))/math.max(1,radial)
					if (walk==0 and fight.dist(pos.x,pos.y,arena.x,arena.y)<arena.r-25)
						or radial+drift*(walk/speed+0.20)<=edge+reach-10 then
						eta,ix,iy=0,u.x,u.y
					end
				end
				if eta and (not wait or eta<wait) and fight.dist(pos.x,pos.y,ix,iy)<=reach+speed*(left-0.20) then
					arrival,wait,x,y=u,eta,ix,iy
				end
			end
		end
	end
	if not best and arrival then
		best=arrival
		if wait>0 then arena.wait_x,arena.wait_y=x,y else inside[1]=best end
	end
	arena.victim,arena.targets=best and best.npc,inside
	return best
end

function spot.finale(u)
	return u and (u.name=="npc_dota_boss_cogliacci" or u.name=="npc_dota_practice_cogliacci")
end

-- The first form stops taking damage at 1 HP. While it transforms its
-- last position is not a navigation target. Live enemies still take priority.
function spot.transition_wait(hero,t,boss)
	local w=run.final_transition
	if not w and boss and Entity.IsEntity(boss) and run.encounter=="combat_15_cogliacci"
		and spot.finale({name=NPC.GetUnitName(boss)})
		and (Entity.GetHealth(boss)==1 or (NPC.HasState(boss,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
			and NPC.HasModifier(boss,"modifier_dark_carnival_cogliacci_borrowed_time_fx"))) then
		w={room=run.encounter,at=t,npc=boss,pos=Entity.GetAbsOrigin(boss)}
		run.final_transition=w
	end
	if not w then return false end
	if w.room~=run.encounter or t<w.at or t-w.at>36 or run.in_airlock or run.backstage_open then
		run.final_transition=nil
		return false
	end
	if Entity.IsEntity(w.npc) and Entity.IsAlive(w.npc) and not Entity.IsDormant(w.npc)
		and Entity.GetHealth(w.npc)>1 and not NPC.HasState(w.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE) then
		run.final_transition=nil
		return false
	end
	return w.pos~=nil and (Entity.GetAbsOrigin(hero)-w.pos):Length2D()<1400
end

function spot.formation_focus(hero, units, pos, hp, t, rush)
	run.guard_zone, run.frontline, run.priority, run.ranged_focus = nil, false, nil, nil
	if fight.lc_arena and (fight.lc_arena.owner~=hero or not live_ring(fight.lc_arena,t)) then fight.lc_arena=nil end
	if fight.mars_arena and (fight.mars_arena.owner~=hero or not live_ring(fight.mars_arena,t)) then fight.mars_arena=nil end
	if rush or hp<=0.30 or fight.brawl or spot.active or run.in_airlock or backstage_open()
		or (run.encounter or ""):find("^bonus_") then return end
	local left=phase_left()
	if left and left>0 and left<3 then return end
	local own=fight.lc_arena or fight.mars_arena
	local formation=ui.formation:Get()
	local arena=own or ((formation or (run.arena_cast and run.arena_cast.owner==hero)) and spot.arena(hero,t))
	local key=hero_key(hero):gsub("_dc$","")
	local front=spot.frontline[key]==true
	if arena and (pos-arena.center):Length2D()<=arena.radius+(own and 620 or 320) then
		local range=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)+(NPC.GetHullRadius(hero) or 24)
		local victim=spot.arena_focus(arena,units,pos,range,t,hero)
		if victim then
			run.priority,run.guard_zone,run.frontline=victim,arena,front
			run.ranged_focus=not front and NPC.IsRanged(hero)
			return
		end
		-- An empty ring with no timely intercept must not block a chase or exit.
		for _,u in ipairs(units) do
			if spot.finale(u) and (u.hp or 0)>1 and fight.volley_target(u,true) then
				run.priority,run.frontline=u,front
				return
			end
		end
	end
	if not formation or hp<0.40 or (left and left>0 and left<8) then return end
	run.frontline=front
	run.ranged_focus=not front and NPC.IsRanged(hero)
	if not front then return end
	local best,distance
	for _,u in ipairs(units) do
		local d=fight.dist(pos.x,pos.y,u.x,u.y)
		if d<1450 and fight.elite(u) and (not distance or d<distance) then best,distance=u,d end
	end
	run.priority=best
end

local function engage_limit(hero, hp)
	local level = NPC.GetCurrentLevel(hero)
	local limit = 2.5 + level * 0.5 + Entity.GetMaxHealth(hero) / 800
	if fight.brawl then
		limit = limit * 1.95
	else
		limit = limit * spot.diff_cfg().engage
	end
	-- Ranged heroes (especially squishy casters) must kite earlier instead of face-tanking melee packs!
	-- Melee tanks/brawlers get a higher frontline budget so they tank & cleave instead of running at 80% HP.
	if NPC.IsRanged(hero) then
		local pe = HERO_PLAN[hero_key(hero)]
		local is_caster = not (pe and pe.attacker)
		limit = limit * (is_caster and 0.64 or 0.76)
	elseif spot.is_melee_brawler(hero) then
		limit = limit * (run.frontline and 1.65 or 1.25)
	end
	limit = limit * 0.84
	return limit * (0.4 + 0.6 * hp)
end

local function crowd_weight(hero, units, radius)
	local pos = Entity.GetAbsOrigin(hero)
	local total = 0
	for _, u in ipairs(units) do
		if fight.dist(pos.x, pos.y, u.x, u.y) < radius then total = total + u.weight end
	end
	return total
end

scope.engage_limit = engage_limit
scope.allowed_item = allowed_item
scope.crowd_weight = crowd_weight
end
