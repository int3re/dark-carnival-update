return function(scope)
local hb, dist, origin, fight = scope.hb, scope.dist, scope.origin, scope.fight

-- Unit handles are not carried across matches or kept for dead teammates.
function hb.observe_team(hero,t,key)
	local state=hb[key]
	if not state or state.owner~=hero or t<state.t then
		state={owner=hero,t=t,rows={}}
		hb[key]=state
	elseif t-state.t<0.09 then return state.rows end
	local rows=state.rows
	local team=Entity.GetTeamNum(hero)
	state.t=t
	local function observe(u)
		if not Entity.IsAlive(u) or Entity.IsDormant(u) or Entity.GetTeamNum(u)~=team or NPC.IsIllusion(u)
			or NPC.HasState(u,Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then return end
		local x,y=origin(u)
		local hp,maxhp=Entity.GetHealth(u),math.max(1,Entity.GetMaxHealth(u))
		local id=Entity.GetIndex(u)
		local a=rows[id]
		if not a or a.unit~=u or t-a.t>0.85 then
			a={unit=u,vx=0,vy=0,shield=a and a.unit==u and a.shield or nil}
			rows[id]=a
		elseif t>a.t then
			local dt=t-a.t
			local dx,dy=(x-a.x)/dt,(y-a.y)/dt
			if dx*dx+dy*dy>800^2 then dx,dy=0,0 end
			a.vx,a.vy=dx*0.68+a.vx*0.32,dy*0.68+a.vy*0.32
			local loss=a.hp/a.cap-hp/maxhp
			if loss>=0.008 and a.cap==maxhp then
				a.damage=math.min(0.65,loss+((a.hit and t-a.hit<0.50) and a.damage*0.75 or 0))
				a.hit=t
			end
		end
		a.x,a.y,a.t,a.hp,a.cap=x,y,t,hp,maxhp
	end
	observe(hero)
	if not scope.fight.brawl then
		for _,u in ipairs(scope.fight.heroes()) do if u~=hero then observe(u) end end
	end
	for id,a in pairs(rows) do if a.t~=t then rows[id]=nil end end
	return rows
end

function hb.support_rows(hero,ctx)
	if ctx.support_rows then return ctx.support_rows end
	local t=GameRules.GetGameTime()
	local hx,hy=origin(hero)
	local rows={}
	for _,a in pairs(hb.observe_team(hero,t,"support_samples")) do
		local u=a.unit
		if Entity.IsEntity(u) and Entity.IsAlive(u) and not Entity.IsDormant(u) and not NPC.IsIllusion(u) and not fight.is_double(u)
			and Entity.GetTeamNum(u)==Entity.GetTeamNum(hero)
			and not NPC.HasState(u,Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then
			local x,y=origin(u)
			local hp,cap=Entity.GetHealth(u),math.max(1,Entity.GetMaxHealth(u))
			local drop=a.hit and t-a.hit<=0.48 and cap==a.cap and a.damage or 0
			rows[#rows+1]={unit=u,x=x,y=y,d=dist(hx,hy,x,y),hp=hp/cap,missing=cap-hp,drop=drop,
				near=hb.enemies_in(ctx.units,x,y,480),id=Entity.GetIndex(u)}
		end
	end
	ctx.support_rows=rows
	return rows
end

function hb.promised(a)
	return hb.has_mod(a,"modifier_oracle_false_promise_timer_dc")
		or hb.has_mod(a,"modifier_oracle_false_promise_timer")
		or hb.has_mod(a,"modifier_oracle_false_promise_dc") or hb.has_mod(a,"modifier_oracle_false_promise")
end

function hb.graved(a)
	return hb.has_mod(a,"modifier_dazzle_shallow_grave") or hb.has_mod(a,"modifier_dazzle_shallow_grave_dc")
end

-- Prefer a target that still needs a heal when the spell lands.
-- A strong dispel is worth using at full health if the upgrade is actually learned.
function hb.aid_target(hero,ctx,range,limit,dispel)
	local hx,hy=origin(hero)
	local team=Entity.GetTeamNum(hero)
	local best,rank,best_hp,cleanse
	local function consider(unit)
		if not Entity.IsAlive(unit) or Entity.IsDormant(unit) or Entity.GetTeamNum(unit)~=team
			or NPC.IsIllusion(unit) or NPC.HasState(unit,Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then return end
		local x,y=origin(unit)
		if dist(hx,hy,x,y)>range then return end
		local hp=Entity.GetHealth(unit)/math.max(1,Entity.GetMaxHealth(unit))
		local m=Enum.ModifierState
		local cc=dispel and (NPC.IsStunned(unit) or NPC.HasState(unit,m.MODIFIER_STATE_HEXED)
			or (m.MODIFIER_STATE_ROOTED and NPC.HasState(unit,m.MODIFIER_STATE_ROOTED))
			or NPC.HasState(unit,m.MODIFIER_STATE_SILENCED))
		if hp>=limit and not cc then return end
		local pressure=hb.enemies_in(ctx.units,x,y,420)
		local score=(cc and 1 or 0)+(hp<0.25 and 1.5 or 0)+1-hp+math.min(pressure,3)*0.045
		if not rank or score>rank then best,rank,best_hp,cleanse=unit,score,hp,cc end
	end
	consider(hero)
	if not scope.fight.brawl then
		for _,ally in ipairs(scope.fight.heroes()) do if ally~=hero then consider(ally) end end
	end
	return best,best_hp,cleanse
end

-- Count predicted hits at the moment an effect starts. This also handles enemies
-- about to enter a field that takes time to form.
function hb.future_hits(units,x,y,radius,delay)
	local n,score=0,0
	for _,u in ipairs(units) do
		if u.visible~=false and not u.decoy and not u.attack_only and (u.hp or 1)>0 then
			local dx,dy=u.x-x+(u.vx or 0)*delay,u.y-y+(u.vy or 0)*delay
			if dx*dx+dy*dy<=radius*radius then
				n,score=n+1,score+(u.weight or 1)
			end
		end
	end
	return n,score
end

-- Hit time at constant velocity after a fixed wind-up. Solve
-- |relative_position_at_release + velocity*t| = projectile_speed*t.
-- The rationalized root also handles an approaching target as fast as the shot.
function hb.intercept(u,hx,hy,prep,speed,range)
	if speed<=0 or range<=0 then return end
	local vx,vy=u.vx or 0,u.vy or 0
	local dx,dy=u.x-hx+vx*prep,u.y-hy+vy*prep
	local r2=dx*dx+dy*dy
	local dot=dx*vx+dy*vy
	local disc=dot*dot+(speed*speed-vx*vx-vy*vy)*r2
	if disc<0 then return end
	local div=math.sqrt(disc)-dot
	if div<=0 then return end
	local flight=r2/div
	if flight*speed>range then return end
	return dx+vx*flight,dy+vy*flight,prep+flight
end

-- Read the live special after upgrades, with a fallback for hidden values.
function hb.magic_hit(hero,u,raw)
	local mr=NPC.GetMagicalArmorValue and NPC.GetMagicalArmorValue(u.npc)
	if type(mr)~="number" or mr>1 or mr< -1 then mr=0.25 end
	local amp=NPC.GetBaseSpellAmp and NPC.GetBaseSpellAmp(hero) or 0
	if math.abs(amp)>1 then amp=amp/100 end
	return math.floor(raw*math.max(0,1+amp)*(1-mr))
end

-- Use only damage exposed by the ability, never a guessed level table
-- for a manual finisher. Missing data should leave control with the player.
function hb.listed_damage(ab,keys)
	local damage=scope.special(ab,keys)
	if damage>0 then return damage end
	if not Ability.GetDamage then return 0 end
	local ok,n=pcall(Ability.GetDamage,ab)
	return ok and tonumber(n) or 0
end

function hb.barriers(unit,physical)
	if not NPC.GetBarriers then return 0 end
	local ok,b=pcall(NPC.GetBarriers,unit)
	if not ok then return math.huge end
	if type(b)~="table" then return 0 end
	return math.max(0,b.all and tonumber(b.all.current) or 0)
		+math.max(0,b.magic and tonumber(b.magic.current) or 0)
		+(physical and math.max(0,b.physical and tonumber(b.physical.current) or 0) or 0)
end

-- Solve for the time each moving blocker meets the projectile's plane.
-- Using the target's arrival time for every creep misses crossing packs.
function hb.in_front(ctx,target,dx,dy,width,prep,speed,filter)
	local hx,hy=origin(ctx.hero)
	local length=math.sqrt(dx*dx+dy*dy)
	if length<1 then return 0 end
	local ax,ay=dx/length,dy/length
	local count=0
	for _,u in ipairs(ctx.units) do
		if u.npc and u.npc~=target.npc and u.visible~=false and not (u.decoy or u.prio_destroy)
			and (u.hp or 1)>0 and (not filter or filter(u)) then
			local vx,vy=u.vx or 0,u.vy or 0
			local x,y=u.x-hx+vx*prep,u.y-hy+vy*prep
			local relative=speed-vx*ax-vy*ay
			local flight=relative>0 and (x*ax+y*ay)/relative
			if flight and flight>0 and flight*speed<length
				and math.abs((x+vx*flight)*ay-(y+vy*flight)*ax)<=width+(u.hull or 24) then
				count=count+1
			end
		end
	end
	return count
end

-- Do not credit another player's projected damage toward a guaranteed kill.
-- Use the health trend only to avoid targeting an already doomed enemy.
function hb.magic_finish(hero,u,raw,eta)
	local hp=Entity.GetHealth(u.npc)
	if not hp or hp<=0 or raw<=0 or scope.fight.expected_health(u,hp,GameRules.GetGameTime(),eta)<=0 then return false end
	local need=math.max(hp,u.hp or 0)+math.max(0,NPC.GetHealthRegen and NPC.GetHealthRegen(u.npc) or 0)*eta
	local dealt=hb.magic_hit(hero,u,raw)
	if need>dealt then return false end
	return need+hb.barriers(u.npc)<=dealt
end

-- Both arrows hit the first layer of creeps before the captain.
-- Sacred Arrow stops there unless upgraded. Powershot loses damage per hit.
function hb.captain_line(hero,ctx,ab,powershot)
	local raw=hb.listed_damage(ab,powershot and {"powershot_damage","damage"} or {"damage","AbilityDamage"})
	if raw<=0 then
		if ctx.captains_only or powershot then return end
		raw=60+100*math.min(3,Ability.GetLevel(ab)-1)
	end
	local speed=scope.special(ab,{"arrow_speed"})
	local range=scope.special(ab,{"arrow_range"})
	local width=scope.special(ab,{"arrow_width"})
	local bonus=scope.special(ab,{"arrow_bonus_damage"})
	if bonus<=0 and not ctx.captains_only then bonus=180 end
	local pierce=scope.special(ab,{"pierce_units"})>0
	local loss=scope.special(ab,{"damage_reduction"})
	if speed<=0 then speed=powershot and 3000 or 900 end
	if range<=0 then range=3000 end
	if width<=0 then width=powershot and 125 or 115 end
	if loss<=0 then loss=0.20 elseif loss>1 then loss=loss/100 end
	local prep=(Ability.GetCastPoint(ab,false) or 0.5)+(powershot and 1 or 0)
	local hx,hy=origin(hero)
	local best,x,y
	for _,u in ipairs(ctx.units) do
		if (ctx.captains_only and fight.captain_prey(u))
			or (not ctx.captains_only and fight.elite(u) and fight.volley_target(u)) then
			local dx,dy,eta=hb.intercept(u,hx,hy,prep,speed,range)
			if dx and (not best or eta<best) then
				local n=hb.in_front(ctx,u,dx,dy,width,prep,speed)
				local damage=raw
				if powershot then
					damage=raw*math.max(0,1-loss)^n
				elseif n>0 and not pierce then
					damage=0
				else
					damage=raw+math.max(0,bonus)*math.min(1,math.sqrt(dx*dx+dy*dy)/1500)
				end
				if damage>0 and hb.magic_finish(hero,u,damage,eta) then
					x,y,best=hx+dx,hy+dy,eta
				end
			end
		end
	end
	return x,y
end

-- Resolve the live replacement button before scanning the wave.
local finishers={
	sniper="sniper_assassinate",axe="axe_culling_blade",mirana="mirana_arrow",
	windrunner="windrunner_powershot",hoodwink="hoodwink_sharpshooter",
}
function fight.finish_captain(hero,key,tag)
	local id=finishers[key]
	if not id or fight.busy(hero) then return false end
	local ab=hb.find_ab(hero,{id.."_dc",id})
	if not ab then return false end
	local ctx=fight.context(hero,{},nil,tag,true)
	ctx.captains_only=true
	if not hb.ready_ok(hero,ab,ctx) then return false end
	local shared=scope.use("assets.dc_shared")
	ctx.danger_fn,ctx.landing_safe=shared.danger_at,shared.landing_safe
	local range=math.max(3000,hb.ab_range(hero,ab,0),scope.special(ab,{"arrow_range"}))
	local units=fight.enemies(hero,Entity.GetAbsOrigin(hero),range+150)
	if #units==0 then return false end
	ctx.units=units
	if key=="sniper" then return fight.sniper_autocast(hero,ctx) end
	if key=="axe" then return fight.finish_axe(hero,ctx,ab) end
	if key=="hoodwink" then return fight.finish_hoodwink(hero,ctx,ab) end
	local power=key=="windrunner"
	if power and (ctx.hp<0.48 or not hb.can_channel(ctx,320)) then return false end
	local x,y=hb.captain_line(hero,ctx,ab,power)
	if x then return hb.cast_pos(ab,x,y,ctx) end
	return false
end

-- Test the center and both angular edges. Between any two boundaries
-- the occupants of the cone are the same.
function hb.blast_cone(ctx,hx,hy,units,range,narrow,wide,speed,near,delay)
    local targets={}
    for _,u in ipairs(units) do
        if u.visible~=false and not (u.decoy or u.immune or u.attack_only or u.prio_destroy) and (u.hp or 1)>0 then
            local x,y=u.x-hx,u.y-hy
            local t=delay+math.sqrt(x*x+y*y)/speed
            x,y=x+(u.vx or 0)*t,y+(u.vy or 0)*t
            local d=math.sqrt(x*x+y*y)
            if d>0 and d<=range then
                local width=narrow+(wide-narrow)*d/range
                local elite=scope.fight.elite(u)
                local angle=math.atan(y,x)
                local half=math.atan(width/d)
                targets[#targets+1]={a=angle,half=half,elite=elite,
                    weight=1+(elite and 2 or 0)+(d<=near and 0.6 or 0)+(ctx.focus and u.npc==ctx.focus.npc and 0.2 or 0)}
            end
        end
    end
    local best,n,score=nil,0,0
    local function aim(a)
        local hits,total,priority=0,0,false
        for _,p in ipairs(targets) do
            local delta=math.abs((p.a-a+math.pi)%(2*math.pi)-math.pi)
            if delta<=p.half+1e-6 then
                hits,total=hits+1,total+p.weight-0.18*delta/p.half
                priority=priority or p.elite
            end
        end
        if (hits>=2 or priority) and (hits>n or (hits==n and total>score)) then
            best,n,score=a,hits,total
        end
    end
    for _,p in ipairs(targets) do
        aim(p.a)
        aim(p.a-p.half)
        aim(p.a+p.half)
    end
    if best then return hx+math.cos(best)*(range-1),hy+math.sin(best)*(range-1),n end
end

function hb.radius(ab,default)
	local r=scope.special(ab,{"radius","aoe_radius","damage_radius","leap_radius"})
	return r>=80 and r<=1600 and r or default
end

function hb.can_channel(ctx, clearance)
	if ctx.dodge_pending or ctx.dodge_only or ctx.kiting or ctx.trapped or ctx.spotlight or ctx.finale_volley then return false end
	if (ctx.tag=="dc_selfplay" or ctx.captains_only) and not scope.fight.brawl then
		local hazards,t=scope.use("assets.dc_hazard"),GameRules.GetGameTime()
		if scope.use("assets.dc_shared").dc_spotlight_active or hazards.finale_channel_unsafe(ctx.hero,t)
			or hazards.wheel_unresolved(ctx.hero,t) then return false end
	end
	local x,y = origin(ctx.hero)
	if ctx.danger_fn and (ctx.danger_fn(x,y) or 0)>0.25 then return false end
	for _,u in ipairs(ctx.units) do
		if dist(x,y,u.x,u.y)<clearance or dist(x,y,u.x+(u.vx or 0)*0.45,u.y+(u.vy or 0)*0.45)<clearance then
			return false
		end
	end
	return true
end

-- Only count enemies that will still be in reach after the wind-up.
function hb.contact(ctx,radius,delay)
	local x,y=origin(ctx.hero)
	local n,elite=0,false
	for _,u in ipairs(ctx.units) do
		if u.visible~=false and not u.decoy and not u.attack_only and (u.hp or 1)>0 then
			local r=radius+math.min(48,(u.hull or 0)*0.5)
			if dist(x,y,u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay)<=r then
				n=n+1
				if scope.fight.elite(u) then elite=true end
			end
		end
	end
	return n,elite
end

-- Keep recent placements per caster. A -> B -> A must not burn a third charge.
local function active_zones(key,hero,t)
	hb.zones=hb.zones or {}
	local list=hb.zones[key]
	if not list or list.owner~=hero then
		list={owner=hero}
		hb.zones[key]=list
	end
	for i=#list,1,-1 do
		if t<list[i].at or t>=list[i].expires then table.remove(list,i) end
	end
	return list
end

hb.active_zones=active_zones

function hb.new_zone(key,ctx,radius,range,delay,spacing,minimum,weight,most_hits)
	local hx,hy=origin(ctx.hero)
	local list=active_zones(key,ctx.hero,GameRules.GetGameTime())
	local function free(x,y)
		for _,p in ipairs(list) do
			if dist(x,y,p.x,p.y)<spacing then return false end
		end
		return true
	end
	local x,y,score,hits=scope.fight.best_circle(hx,hy,ctx.units,radius,range,delay,ctx.focus,most_hits)
	if not x or (hits<minimum and score<weight) then return end
	if free(x,y) then return x,y end
	-- Try a distinct pack instead of giving up on the whole room.
	local other={}
	for _,u in ipairs(ctx.units) do
		if free(u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay) then other[#other+1]=u end
	end
	if #other==0 then return end
	x,y,score,hits=scope.fight.best_circle(hx,hy,other,radius,range,delay,nil,most_hits)
	if x and free(x,y) and (hits>=minimum or score>=weight) then return x,y end
end

-- Cache a placement only after the engine accepts it. A blocked order must not
-- create a phantom mine, Shrapnel zone or a follow-up at an unused position.
function hb.place(key,ab,x,y,ctx,duration,radius)
	local ok,cp,inst = hb.cast_pos(ab,x,y,ctx)
	if ok then
		local t=GameRules.GetGameTime()
		hb[key.."_x"],hb[key.."_y"],hb[key.."_t"] = x,y,t
		if duration then
			local list=active_zones(key,ctx.hero,t)
			if #list>=8 then table.remove(list,1) end
			list[#list+1]={x=x,y=y,at=t,expires=t+duration,radius=radius}
		end
	end
	return ok,cp,inst
end

function hb.line_hits(ctx, x, y, width, delay, speed)
	local hx,hy = origin(ctx.hero)
	local length = dist(hx,hy,x,y)
	if length < 1 then return 0 end
	local nx,ny = (x-hx)/length,(y-hy)/length
	local count, first, closest = 0,nil,math.huge
	for _,u in ipairs(ctx.units) do
		local dx,dy = u.x-hx,u.y-hy
		local lead = math.min(1.5,delay+math.max(0,dx*nx+dy*ny)/speed)
		dx,dy = dx+(u.vx or 0)*lead,dy+(u.vy or 0)*lead
		local along = dx*nx+dy*ny
		local radius = width+(u.hull or 0)*0.5
		if along > 0 and along <= length+radius and math.abs(dx*ny-dy*nx)<=radius then
			count = count+1
			if along < closest then first,closest = u,along end
		end
	end
	return count,first
end
end
