return function(scope)
local hb,origin,fight,dist=scope.hb,scope.origin,scope.fight,scope.dist
local has,B_POINT,B_UNIT=scope.has,scope.B_POINT,scope.B_UNIT

local function shooting(hero)
	if hb.has_mod(hero,"modifier_sniper_take_aim_active") or hb.has_mod(hero,"modifier_sniper_take_aim_dc_active") then return true end
	-- A permanent passive range modifier is not an active Take Aim burst.
	for _,name in ipairs({"modifier_sniper_take_aim","modifier_sniper_take_aim_dc"}) do
		if hb.has_mod(hero,name) then
			local mod=NPC.GetModifier and NPC.GetModifier(hero,name)
			if not mod or (Modifier.GetDuration(mod) or -1)>0 then return true end
		end
	end
	return false
end

local function pressure(hero,ctx,hx,hy)
	local who,closest=nil,math.huge
	for _,u in ipairs(ctx.units) do
		if not u.caster_boss and not u.ranged and fight.volley_target(u) then
			local d=dist(hx,hy,u.x,u.y)
			local closing=dist(hx,hy,u.x+(u.vx or 0)*0.45,u.y+(u.vy or 0)*0.45)
			if d<closest and math.min(d,closing)<365 and d<500
				and (u.on_me or u.closing or closing<d-26 or ctx.trapped or ctx.kiting or d<240)
				and ((u.hp or 0)>scope.attack_damage(hero) or ctx.hp<0.44) then
				who,closest=u,d
			end
		end
	end
	return who,closest
end

local function grenade(hero,ctx,allow,hx,hy,near,d)
	if not near or ctx.no_dash or ctx.spotlight or d<1 then return false end
	local ab=hb.find_ab(hero,{"sniper_concussive_grenade","sniper_concussive_grenade_dc"},allow)
	if not ab or not hb.ready_ok(hero,ab,ctx) then return false end
	local push=scope.special(ab,{"knockback_distance"})
	if push<=0 then push=475 end
	local duration=scope.special(ab,{"knockback_duration"})
	local cp=Ability.GetCastPoint(ab,false) or 0.1
	local eta=cp+(duration>0 and duration or 0.4)
	local ux,uy=(near.x-hx)/d,(near.y-hy)/d
	local best,gain
	for _,a in ipairs({0,0.54,-0.54,0.98,-0.98}) do
		local dx,dy=ux*math.cos(a)-uy*math.sin(a),uy*math.cos(a)+ux*math.sin(a)
		local x,y=hx-push*dx,hy-push*dy
		local tx,ty=hx+dx*d*0.5,hy+dy*d*0.5
		if dist(tx,ty,near.x,near.y)<=hb.radius(ab,375)-12 and fight.safe_dash(ctx,x,y,true,eta)
			and not (GridNav and GridNav.IsTraversable and not GridNav.IsTraversable(Vector(x,y,Entity.GetAbsOrigin(hero).z))) then
			local n=hb.future_hits(ctx.units,x,y,310,eta)
			local score=hb.future_hits(ctx.units,tx,ty,360,cp)-n*4-math.abs(a)
			-- Among equally clear landings retain attack range on the boss.
			local b=ctx.final_boss and ctx.boss_u
			if b and fight.boss_available(b) then
				local reach=(NPC.GetAttackRange(hero) or 550)+(NPC.GetAttackRangeBonus(hero) or 0)-8
				local gap=dist(x,y,b.x+(b.vx or 0)*eta,b.y+(b.vy or 0)*eta)
				if gap>reach then score=score-math.min(1.7,(gap-reach)/200) end
			end
			if n==0 and (not gain or gain<score) then best,gain={tx,ty},score end
		end
	end
	if best then
		ctx.aim_log="escape clearance="..math.floor(push)
		return hb.cast_pos(ab,best[1],best[2],ctx)
	end
	return false
end

-- Only count guaranteed attack damage. A recent drop in HP can veto a shot
-- (the target will die in flight), never make a non-lethal shot look lethal.
local function safe_finish(hero,u,raw,eta)
    local npc=u.npc
    local hp=Entity.GetHealth(npc)
    if not hp or hp<=0 or raw<=0 or fight.expected_health(u,hp,GameRules.GetGameTime(),eta)<=0 then return end
    local armor=NPC.GetPhysicalArmorValue and NPC.GetPhysicalArmorValue(npc,false)
    local factor=type(armor)=="number" and 1-0.06*armor/(1+0.06*math.abs(armor))
        or (NPC.GetArmorDamageMultiplier and NPC.GetArmorDamageMultiplier(npc)) or 0
    local phys=math.floor(math.max(0,scope.attack_damage(hero))*math.max(0,factor))
    local magic=hb.magic_hit(hero,u,raw)
    local scale=1
    for _,m in ipairs(NPC.GetModifiers(npc) or {}) do
        local mod=Modifier.GetName(m) or ""
        if mod:find("bulwark",1,true) then scale=0.25 end
    end
    local guard=hb.barriers(npc,true)
    local regen=math.max(0,NPC.GetHealthRegen and NPC.GetHealthRegen(npc) or 0)
    local safe=math.floor((phys+magic)*scale*0.88-guard-regen*(eta+0.2))
    if math.max(hp,u.hp or 0)<=safe then return safe end
end

local function can_shoot(u)
    if not fight.volley_target(u) or Entity.IsDormant(u.npc) or (NPC.IsWaitingToSpawn and NPC.IsWaitingToSpawn(u.npc))
        or fight.spire_shield(u.npc) then return false end
    for _,m in ipairs(NPC.GetModifiers(u.npc) or {}) do
        local mod=Modifier.GetName(m) or ""
        if mod:find("counterspell",1,true) or mod:find("spell_reflect",1,true)
            or mod:find("spell_block",1,true) or mod=="modifier_item_sphere_target" then return false end
    end
    return true
end

function fight.captain_prey(u)
    if not fight.captain(u) or not can_shoot(u) then return false end
    for _,m in ipairs(NPC.GetModifiers(u.npc) or {}) do
        if (Modifier.GetName(m) or ""):find("bulwark",1,true) then return false end
    end
    return true
end

-- Keep ownership only for casts the script actually sent. A manual R, a
-- cast which has already released or a different player's hero is untouched.
local function current_aim(hero,t,tag)
    local cast=hb.sniper_aim
    if not cast then return end
    if cast.hero~=hero or t<cast.at or t>cast.end_at or not Entity.IsAlive(hero)
        or not Entity.IsAbility(cast.ability) then
        hb.sniper_aim=nil
        return
    end
    if cast.tag~=tag then return end
    if Ability.IsInAbilityPhase(cast.ability) then
        cast.started=true
        return cast
    end
    if cast.started or t>cast.at+0.32 then hb.sniper_aim=nil end
end

local function cancel_aim(hero,t,tag,why)
    local player=Players.GetLocal()
    if not player or NPC.IsStunned(hero) then return false end
    if Player.PrepareUnitOrders(player,Enum.UnitOrder.DOTA_UNIT_ORDER_STOP,nil,Vector(0,0,0),nil,
        Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY,hero,false,false,false,true,tag)==false then return false end
    hb.sniper_aim=nil
    hb.sniper_retry=t+0.65
    if Log and Log.Write then Log.Write(string.format("[DC-Dodger] sniper stop aim t=%.2f why=%s",t,why)) end
    return true
end

function fight.sniper_evade(hero,t,tag)
    if current_aim(hero,t,tag) then return cancel_aim(hero,t,tag,"escape") end
    return false
end

function fight.sniper_recheck(hero,t,tag)
    local cast=current_aim(hero,t,tag)
    if not cast or t<cast.check then return false end
    cast.check=t+0.08
    local u=cast.target
    if not fight.has_relic(hero,"training_scope") or not can_shoot(u)
        or NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_MAGIC_IMMUNE) then
        return cancel_aim(hero,t,tag,"target")
    end
    if not cast.boss then
        local a,b=Entity.GetAbsOrigin(hero),Entity.GetAbsOrigin(u.npc)
        local eta=math.max(0,cast.release-t)+(b-a):Length2D()/cast.speed
        if not safe_finish(hero,u,cast.raw,eta) then return cancel_aim(hero,t,tag,"nonlethal") end
    end
    return false
end

function fight.sniper_autocast(hero,ctx,allow)
    if (hb.sniper_retry and GameRules.GetGameTime()<hb.sniper_retry) or ctx.exit_rush or ctx.spotlight or ctx.dodge_only or ctx.dodge_pending
        or not fight.has_relic(hero,"training_scope") then return false end
    local ab=hb.find_ab(hero,{"sniper_assassinate_dc","sniper_assassinate"},allow)
    if not ab or not hb.ready_ok(hero,ab,ctx) then return false end
    local cp=Ability.GetCastPoint(ab,false) or 2
    if fight.has_scepter(hero) then
        local fast=scope.special(ab,{"scepter_cast_point"})
        cp=math.min(cp,fast>0 and fast or 0.5)
    end
    if not hb.can_channel(ctx,cp>0.72 and 430 or 335) then return false end
    local hx,hy=origin(hero)
    local max_d=hb.ab_range(hero,ab,3000)
    local raw=hb.listed_damage(ab,{"damage"})
    if raw<=0 then
        if ctx.captains_only then return false end
        raw=200+100*math.min(3,Ability.GetLevel(ab))
    end
    local speed=scope.special(ab,{"projectile_speed"})
    if speed<=0 then speed=2500 end
    local pick,best,limit,is_boss
    for _,u in ipairs(ctx.units) do
        local d=dist(hx,hy,u.x,u.y)
        if d<=max_d and (not ctx.wave_left or ctx.wave_left>cp+d/speed+0.35) and can_shoot(u) then
            local name=u.name or ""
            local boss=not ctx.captains_only and ctx.stage_test and ctx.stage_test(u.npc,name)
            local captain=fight.captain(u) and (not ctx.captains_only or fight.captain_prey(u))
            if boss or captain or (not ctx.captains_only and fight.elite(u)) then
                local safe=not boss and safe_finish(hero,u,raw,cp+d/speed)
                if boss or safe then
                    local score=(boss and 10 or captain and 5 or 1)-d/math.max(1,max_d)
                    if not best or score>best then pick,best,limit,is_boss=u,score,safe,boss end
                end
            end
        end
    end
    if not pick or not can_shoot(pick) then return false end
    local hp=Entity.GetHealth(pick.npc)
    if not hp or hp<=0 or (not is_boss and hp>limit) then return false end
    ctx.aim_log=string.format("assassinate hp=%.0f safe=%.0f boss=%d cp=%.2f",hp,limit or 0,is_boss and 1 or 0,cp)
    local ok,delay,instant=hb.cast_tgt(ab,pick.npc,ctx)
    if ok and cp>0.03 and (ctx.tag=="dc_selfplay" or ctx.tag=="dc_sniper") then
        local t=GameRules.GetGameTime()
        hb.sniper_aim={hero=hero,tag=ctx.tag,ability=ab,target=pick,boss=is_boss,raw=raw,speed=speed,
            at=t,release=t+cp,end_at=t+cp+0.38,check=t+0.07}
    end
    return ok,delay,instant
end

local function take_aim(hero,ctx,allow,hx,hy,range)
	if NPC.IsRunning(hero) or ctx.dodge_pending or ctx.dodge_only or ctx.breakout or ctx.exit_rush
        or (ctx.wave_left and ctx.wave_left<=5) or (ctx.hp and ctx.hp<0.7) then return false end
    local ab=hb.find_ab(hero,{"sniper_take_aim_dc","sniper_take_aim"},allow)
	if not ab or not hb.ready_ok(hero,ab,ctx) or ctx.kiting or ctx.trapped
		or ctx.spotlight or (ctx.danger_fn and (ctx.danger_fn(hx,hy) or 0)>0.25) then return false end
	local st=Enum.ModifierState.MODIFIER_STATE_DISARMED
	if st and NPC.HasState(hero,st) then return false end
	local extra=scope.special(ab,{"active_attack_range_bonus"})
	local reach=math.max(1,range+extra-8)
	local drum=fight.has_relic(hero,"drum_magazine")
	local low=drum and 310 or 390
	local n,sustain=0,false
	for _,u in ipairs(ctx.units) do
		if fight.volley_target(u,true) then
			local d=dist(hx,hy,u.x,u.y)
			local future=dist(hx,hy,u.x+(u.vx or 0)*0.78,u.y+(u.vy or 0)*0.78)
			if not u.ranged and not u.caster_boss and math.min(d,future)<low then return false end
			if d<=reach and future<=reach and d>=low then
				n=n+1
				sustain=sustain or fight.elite(u) or (u.hp or 0)>=scope.attack_damage(hero)*2
			end
		end
	end
	if n>=2 or sustain then
		ctx.aim_log=string.format("aim targets=%d reach=%.0f drum=%d",n,reach,drum and 1 or 0)
		return hb.cast_nt(ab,ctx)
	end
	return false
end

-- Only count enemies likely to survive until the first damage tick. Keep
-- covered enemies out of the cluster search, including during the delay.
-- Flak Bombs only triggers when the victim dies under Shrapnel. A weak
-- creep is useful if it lives until impact and can stun its neighbours.
local function blast_radius(hero)
    local relic=NPC.GetItem(hero,"item_dark_carnival_relic_flak_bombs",true)
    local r=relic and scope.special(relic,{"radius"}) or 0
    return r>0 and r or 325
end

local function physical_hit(u,base)
    local armor=NPC.GetPhysicalArmorValue and NPC.GetPhysicalArmorValue(u.npc,false)
    if type(armor)~="number" then return base end
    return base*(1-0.06*armor/(1+0.06*math.abs(armor)))
end

local function splash(points,p,radius,dt)
    local n=0
    local x,y=p.x+p.vx*dt,p.y+p.vy*dt
    for _,v in ipairs(points) do
        if p~=v and v.left>v.loss*dt and
            (x-v.x-v.vx*dt)^2+(y-v.y-v.vy*dt)^2<=radius^2 then
            n=n+1
        end
    end
    return n
end

local function explosion_plan(points,hero,hx,hy)
    local radius=blast_radius(hero)
    local reach=(NPC.GetAttackRange(hero) or 550)+(NPC.GetAttackRangeBonus(hero) or 0)
    local result={}
    for _,p in ipairs(points) do
        local u=p.unit
        local follow=(p.x-hx)^2+(p.y-hy)^2<=(reach+(u.hull or 0))^2
        -- Price the first three damage ticks only. The hero can finish a
        -- target already in range, but avoid assuming a chase or a crit.
        local need=p.left-(follow and p.hit or 0)
        local ticks=1
        while ticks<3 and need>ticks*p.tick+(ticks-1)*p.loss do ticks=ticks+1 end
        local n=0
        if need<=ticks*p.tick+(ticks-1)*p.loss then
            n=splash(points,p,radius,(ticks-1)*0.82)
        end
        if p.durable or n>=2 then
            -- Each death stuns neighbours for one second and returns 50%
            -- of the Shrapnel damage received. Cap the bonus in dense waves.
            local blast=0.5*math.min(p.left,ticks*p.tick)
            local bonus=math.min(n,5)*(0.88+math.min(0.65,blast/math.max(1,p.hit)))/(1+(ticks-1)*0.26)
            result[#result+1]={npc=u.npc,x=u.x,y=u.y,vx=p.vx,vy=p.vy,hull=u.hull or 24,
                weight=(p.durable and math.min(2,u.weight or 1) or 0.6)+bonus,collateral=n}
        end
    end
    return result,radius
end

function fight.sniper_flak_target(hero,units,hx,hy,range,point)
    if #units<2 or not fight.has_relic(hero,"flak_bombs") then return end
    local t=GameRules.GetGameTime()
    local zones=hb.active_zones("shrap",hero,t)
    local speed=NPC.GetAttackProjectileSpeed and NPC.GetAttackProjectileSpeed(hero) or 0
    if speed<=0 then speed=3000 end
    local dmg=math.max(1,scope.attack_damage(hero))
    local radius=blast_radius(hero)
    local best,value
    for _,u in ipairs(units) do
        local d=dist(u.x,u.y,hx,hy)
        if d<=range+(u.hull or 24) and u.hp and u.hp>0 and fight.volley_target(u,true)
            and not u.immune and not Entity.IsDormant(u.npc) and not fight.spire_shield(u.npc) then
            local dt=math.max(0,point or 0.25)+d/speed
            local x,y=u.x+(u.vx or 0)*dt,u.y+(u.vy or 0)*dt
            local inside=false
            for _,zone in ipairs(zones) do
                if zone.lands and t>=zone.lands and t+dt<zone.expires and
                    (x-zone.x)^2+(y-zone.y)^2<=zone.radius^2 then inside=true;break end
            end
            if inside or (#zones==0 and NPC.HasModifier(u.npc,"modifier_sniper_shrapnel_slow")) then
                local left=fight.expected_health(u,math.min(Entity.GetHealth(u.npc),u.hp),t,dt)
                local hit=physical_hit(u,dmg)
                if left>0 and left<=hit then
                    local count=0
                    for _,v in ipairs(units) do
                        if u.npc~=v.npc and fight.volley_target(v) and not Entity.IsDormant(v.npc)
                            and (x-v.x-(v.vx or 0)*dt)^2+(y-v.y-(v.vy or 0)*dt)^2<=radius^2
                            and fight.expected_health(v,v.hp or Entity.GetHealth(v.npc),t,dt)>0 then count=count+1 end
                    end
                    local score=count-dt*0.2
                    if count>0 and (not value or score>value) then best,value=u,score end
                end
            end
        end
    end
    return best
end

local function shrapnel(hero,ctx,ab,hx,hy)
    local t=GameRules.GetGameTime()
    local radius=hb.radius(ab,400)
    local range=hb.ab_range(hero,ab,1800)
    local delay=scope.special(ab,{"damage_delay"})
    delay=(delay>0 and delay or 1.2)+(Ability.GetCastPoint(ab,false) or 0)
    local duration=scope.special(ab,{"duration"})
    duration=duration>0 and duration or 10
    local landing=t+delay
    if ctx.wave_left and ctx.wave_left<=delay+0.65 then return false end
    local zones=hb.active_zones("shrap",hero,t)
    local function clear(x,y,pad)
        for _,z in ipairs(zones) do
            if z.expires>landing and (x-z.x)^2+(y-z.y)^2<((z.radius or radius)+pad)^2 then return false end
        end
        return true
    end
    local flak=fight.has_relic(hero,"flak_bombs")
    local charges=Ability.GetCurrentCharges and Ability.GetCurrentCharges(ab)
    local last=charges==1
    local raw=scope.special(ab,{"shrapnel_damage"})
    if raw<=0 then raw=15+15*Ability.GetLevel(ab) end
    local healthy,major,focus={},{}
    local points,blast=flak and {} or nil,nil
    local fragile,covered=0,0
    local dmg=math.max(1,scope.attack_damage(hero))
    for _,u in ipairs(ctx.units) do
        if fight.volley_target(u) and not Entity.IsDormant(u.npc) then
            local x,y=u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay
            if not clear(x,y,0) or (#zones==0 and NPC.HasModifier(u.npc,"modifier_sniper_shrapnel_slow")) then
                covered=covered+1
            elseif (x-hx)^2+(y-hy)^2<=(range+radius)^2 then
                local hp=math.min(Entity.GetHealth(u.npc),u.hp or math.huge)
                local left=fight.expected_health(u,hp,t,delay+0.2)
                local hit=physical_hit(u,dmg)
                local tick=hb.magic_hit(hero,u,raw)
                local durable=left>math.max(hit,tick)
                if points and left>0 and tick>0 then
                    points[#points+1]={unit=u,x=x,y=y,vx=u.vx or 0,vy=u.vy or 0,hit=hit,tick=tick,
                        durable=durable,left=left,loss=math.max(0,hp-left)/(delay+0.2)}
                end
                if durable then
                    healthy[#healthy+1]=u
                    if fight.elite(u) and left>=math.max(hit*2.5,tick*3) then major[#major+1]=u end
                    if ctx.focus==u then focus=u end
                else
                    fragile=fragile+1
                end
            end
        end
    end
    if points then healthy,blast=explosion_plan(points,hero,hx,hy) end
    local need=last and not ctx.trapped and 3 or 2
    if #healthy<need and #major==0 then return false end
    local function accept(x,y,hits)
        if not clear(x,y,radius) then return false end
        if hits>=need then return true end
        for _,u in ipairs(major) do
            if (u.x+(u.vx or 0)*delay-x)^2+(u.y+(u.vy or 0)*delay-y)^2<=radius^2 then return true end
        end
        return false
    end
    local x,y,_,hits=fight.best_circle(hx,hy,healthy,radius,range,delay,not flak and focus or nil,false,delay,accept)
    if not x then return false end
    ctx.aim_log=string.format(" shrapnel=(%.0f,%.0f) r=%.0f eta=%.2f live=%d weak=%d covered=%d charges=%s%s",
        x,y,radius,delay,hits,fragile,covered,tostring(charges or "?"),flak and " flak" or "")
    local ok,cp,inst=hb.place("shrap",ab,x,y,ctx,delay+duration,radius)
    if ok and flak then
        local list=hb.active_zones("shrap",hero,t)
        if list[#list] then list[#list].lands=landing end
        local best=0
        for _,u in ipairs(healthy) do
            if (u.x+u.vx*delay-x)^2+(u.y+u.vy*delay-y)^2<=radius^2 then
                best=math.max(best,u.collateral)
            end
        end
        ctx.aim_log=ctx.aim_log..string.format(" splash=%d r=%.0f",best,blast)
    end
    return ok,cp,inst
end

function hb.sniper(hero,ctx,allow)
	if ctx.dodge_pending or ctx.dodge_only or #ctx.units==0 then return false end
	local hx,hy=origin(hero)
	local range=(NPC.GetAttackRange(hero) or 550)+(NPC.GetAttackRangeBonus(hero) or 0)
	local near,d=pressure(hero,ctx,hx,hy)
	local ok,cp,inst=grenade(hero,ctx,allow,hx,hy,near,d)
	if ok then return ok,cp,inst end
	local burst=shooting(hero) and hb.future_hits(ctx.units,hx,hy,range,0.2)>0
	ok,cp,inst=fight.sniper_autocast(hero,ctx,allow)
	if ok then return ok,cp,inst end
	local hs=hb.find_ab(hero,{"sniper_headshot_dc","sniper_headshot"},allow)
	if (near or not burst) and hs and hb.ready_ok(hero,hs,ctx) and (has(hb.ab_beh(hs),B_POINT) or fight.has_relic(hero,"sawed_off_barrel")) then
		local rng=math.min(hb.ab_range(hero,hs,600),600)
		local x,y,hits=hb.blast_cone(ctx,hx,hy,ctx.units,rng,225,450,3000,225,Ability.GetCastPoint(hs,false) or 0.30)
		if x then
			ctx.aim_log="cone hits="..hits
			return hb.cast_pos(hs,x,y,ctx)
		end
	end
	local sh=hb.find_ab(hero,{"sniper_shrapnel","sniper_shrapnel_dc"},allow)
    if sh and hb.ready_ok(hero,sh,ctx) and not ctx.exit_rush and not burst then
        ok,cp,inst=shrapnel(hero,ctx,sh,hx,hy)
        if ok then return ok,cp,inst end
    end
    if not near and not burst then
		ok,cp,inst=take_aim(hero,ctx,allow,hx,hy,range)
		if ok then return ok,cp,inst end
	end
	return false
end

hb.DISPATCH.sniper=hb.sniper
end
