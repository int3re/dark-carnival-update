return function(scope)
local hb, origin, fight = scope.hb, scope.origin, scope.fight

-- =============================================================================
-- VOID SPIRIT: Resonant Pulse (+ Reverberating Gloves!) -> Vector Aether Remnant ->
--              Dissimilate (dodge/nuke!) -> Safe Astral Step (+ Dimensional Blade / Aether Echoes)
-- =============================================================================
-- Keep the confirmed vector anchor only long enough for the next cast.
-- A moving pack must still intersect the pull and the center portal.
local function pulled(hero,ctx,t,phase,radius)
	local pull=hb.void_pull
	if not pull or pull.hero~=hero or t<pull.t or t-pull.t>0.70 or phase>1.2 then return false end
	local hx,hy=origin(hero)
	if (hx-pull.x)^2+(hy-pull.y)^2>(radius-30)^2 then return false end
	local count=0
	for _,u in ipairs(ctx.units) do
		if u.visible~=false and not u.decoy and not u.attack_only and not u.immune and (u.hp or 1)>0 then
			local dx=u.x+(u.vx or 0)*0.20-pull.x
			local dy=u.y+(u.vy or 0)*0.20-pull.y
			local along=dx*pull.nx+dy*pull.ny
			if along>=-40 and along<=450 and math.abs(dx*pull.ny-dy*pull.nx)<135 then
				count=count+1
				if count>=2 or fight.elite(u) then return true end
			end
		end
	end
	return false
end

local function retreat(hero,ctx,step,hx,hy)
	if not step or ctx.no_dash or ctx.exit_rush or ctx.spotlight or ctx.boss_fight or ctx.dodge_pending
		or not ctx.landing_safe or not hb.ready_ok(hero,step,ctx) then return end
	local cap=scope.special(step,{"max_travel_distance"})
	local d=math.min(580,hb.ab_range(hero,step,cap>0 and cap or 900)-35,cap>0 and cap-35 or 900)
	if d<300 then return end
	local best,bx,by
	for i=0,7 do
		local x,y=hx+d*math.cos(i*math.pi/4),hy+d*math.sin(i*math.pi/4)
		local clear=720
		for _,u in ipairs(ctx.units) do
			local dx,dy=u.x+(u.vx or 0)*0.35-x,u.y+(u.vy or 0)*0.35-y
			clear=math.min(clear,math.sqrt(dx*dx+dy*dy))
		end
		if clear>360 and (not best or clear>best) and fight.safe_dash(ctx,x,y,true,0.35) then
			best,bx,by=clear,x,y
		end
	end
	if bx then return hb.cast_pos(step,bx,by,ctx) end
end

-- Only a successful offensive Remnant follow-up can arm portal selection.
local function plan_exit(hero,ctx,dis,t,x,y,phase,radius)
	if ctx.tag~="dc_selfplay" or ctx.hp<0.72 or ctx.kiting or ctx.trapped or ctx.spotlight
		or ctx.boss_fight or ctx.exit_rush or ctx.dodge_only or fight.brawl or #ctx.units<3
		or phase<0.55 or phase>1.2 or not Entity.GetRotation then return end
	local rot=Entity.GetRotation(hero)
	local f=rot and rot.GetForward and rot:GetForward()
	if not f or f.x*f.x+f.y*f.y<0.5 then return end
	local ring=scope.special(dis,{"first_ring_distance_offset"})
	local count=scope.special(dis,{"portals_per_ring"})
	if ring<=0 then ring=520 end
	if count<=0 then count=6 end
	if ring>850 or count<3 or count>12 or count%1~=0 then return end
	local mobs={}
	for _,u in ipairs(ctx.units) do
		if u.npc and u.visible~=false and not (u.decoy or u.immune or u.attack_only)
			and (u.hp or 1)>0 and (x-u.x)^2+(y-u.y)^2<=(ring+radius+650)^2 then
			if #mobs>=24 then return end
			mobs[#mobs+1]={npc=u.npc}
		end
	end
	if #mobs>=3 then
		return {hero=hero,cast=t,x=x,y=y,z=Entity.GetAbsOrigin(hero).z,phase=phase,radius=radius,
			angle=math.atan(f.y,f.x),count=count,ring=ring,mobs=mobs}
	end
end

function fight.void_pick(p,t,safe)
	local left=p.start+p.phase-t
	if p.done or left<0.12 or left>0.45 or (p.sample and left>0.24) then return end
	local dt=p.sample and t-p.sample
	if dt and (dt<0.05 or dt>0.38) then return end
	for _,m in ipairs(p.mobs) do
		local u=m.npc
		if Entity.IsEntity(u) and Entity.IsAlive(u) and not Entity.IsDormant(u) then
			local x,y=origin(u)
			if dt and m.x then
				local dx,dy=x-m.x,y-m.y
				if dx*dx+dy*dy<(650*dt)^2 then x,y=x+dx*left/dt,y+dy*left/dt end
			end
			m.x,m.y=x,y
		else m.x=nil end
	end
	if not dt then p.sample=t;return end
	p.done=true
	local function hits(x,y,r)
		local n=0
		for _,m in ipairs(p.mobs) do
			if m.x and (m.x-x)^2+(m.y-y)^2<=r*r then n=n+1 end
		end
		return n
	end
	local best=math.max(2,hits(p.x,p.y,p.radius+15)+1)
	local bx,by
	for i=0,p.count-1 do
		local angle=p.angle+i*2*math.pi/p.count
		local x,y=p.x+math.cos(angle)*p.ring,p.y+math.sin(angle)*p.ring
		local n=hits(x,y,p.radius-35)
		if n>best and hits(x,y,140)<=2 and hits(x,y,350)<=4 and safe(x,y,p.z) then
			best,bx,by=n,x,y
		end
	end
	return bx,by
end

function hb.void_spirit(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units
	local now=GameRules.GetGameTime()
	local near=hb.enemies_in(units,hx,hy,330)
	local risk=near>0 and (ctx.hp<0.44 or (near>=3 and ctx.hp<0.60 and (ctx.trapped or ctx.kiting)))
	local dis=hb.find_ab(hero,{"void_spirit_dissimilate","void_spirit_dissimilate_dc"},allow_fn)
	local step=hb.find_ab(hero,{"void_spirit_astral_step","void_spirit_astral_step_dc"},allow_fn)
	local phase=dis and scope.special(dis,{"phase_duration"}) or 0
	if phase<=0 then phase=1.1 end
	if phase<=1.1 and fight.has_relic(hero,"rift_aid_kit") then phase=phase+1.5 end
	local radius=dis and scope.special(dis,{"damage_radius"}) or 0
	if radius<=0 then radius=275 end
	if risk and not ctx.dodge_pending then
		local ok,cp,inst=retreat(hero,ctx,step,hx,hy)
		if ok then return ok,cp,inst end
	end
	if dis and not ctx.dodge_pending and (risk or pulled(hero,ctx,now,phase,radius)) and hb.ready_ok(hero,dis,ctx) then
		hb.void_pull,fight.void_phase=nil,nil
		local sent,cp,inst=hb.cast_nt(dis,ctx)
		if sent and not risk then fight.void_phase=plan_exit(hero,ctx,dis,now,hx,hy,phase,radius) end
		return sent,cp,inst
	end

	-- 1) Resonant Pulse (physical shield + AoE nuke; Reverberating Gloves adds huge AS!)
	local rp = hb.find_ab(hero, {"void_spirit_resonant_pulse_dc", "void_spirit_resonant_pulse"}, allow_fn)
	local preserve=rp and not risk and ctx.hp>=0.60 and fight.has_relic(hero,"reverberating_gloves")
		and (hb.has_mod(hero,"modifier_void_spirit_resonant_pulse_physical_buff")
			or hb.has_mod(hero,"modifier_void_spirit_resonant_pulse_physical_buff_dc"))
	if preserve and near>0 and not ctx.kiting and not ctx.dodge_pending then return false end
	if rp and not preserve and hb.ready_ok(hero, rp, ctx) then
		if hb.future_hits(units,hx,hy,hb.radius(rp,500),Ability.GetCastPoint(rp,false) or 0)>=1 then
			return hb.cast_nt(rp, ctx)
		end
	end

	-- 2) Aether Remnant (VECTOR TARGETING: place at edge of cluster facing into pack!)
	local ar = hb.find_ab(hero, {"void_spirit_aether_remnant_dc", "void_spirit_aether_remnant"}, allow_fn)
	if ar and hb.ready_ok(hero, ar, ctx) then
		local rng = hb.ab_range(hero, ar, 850)
		local x, y, sc, hits = fight.best_circle(hx, hy, units, 260, rng, 0.25, ctx.focus)
		if x and (hits >= 2 or sc >= 2.2 or ctx.mana >= 0.30) then
			local dx, dy = x - hx, y - hy
			local dl=math.sqrt(dx*dx+dy*dy)
			if dl>=1 then
				local nx,ny=dx/dl,dy/dl
				local offset=dl>=450 and not ctx.boss_fight and 210 or 120
				if dis and dl<=490 and dl>=180 and phase<=1.2 and hb.ready_ok(hero,dis,ctx)
					and NPC.GetMana(hero)>=(Ability.GetManaCost(dis) or 0)+(Ability.GetManaCost(ar) or 0) then
					offset=dl-96
				end
				local px,py=x-nx*offset,y-ny*offset
				local ok,cp,inst=hb.cast_vec(ar,px,py,x+nx*350,y+ny*350,ctx)
				if ok then hb.void_pull={hero=hero,t=now,x=px,y=py,nx=nx,ny=ny} end
				return ok,cp,inst
			end
		end
	end

	-- 3) Dissimilate (phase invuln dodge at low HP OR AoE slam on >= 3 enemies!)
	if dis and not ctx.dodge_pending and hb.ready_ok(hero, dis, ctx) then
		local n_d = hb.enemies_in(units, hx, hy, 450)
		-- Damage is applied on exit. Use the center portal for offensive
		-- planning and keep the emergency escape independent of the forecast.
		local delay=(Ability.GetCastPoint(dis,false) or 0.3)+phase
		local count,elite=hb.contact(ctx,radius>0 and radius or 275,delay)
		if (ctx.hp < 0.48 and n_d >= 1) or count>=3 or elite then
			return hb.cast_nt(dis, ctx)
		end
	end

	-- 4) Astral Step (dash through enemy line when safe; Dimensional Blade grants 3 huge 700u cleave attacks,
	--    Aether Echoes spawns Remnants at start+end -> fire eagerly on bosses/packs!)
	local as = step
	if as and not ctx.kiting and not ctx.dodge_pending and hb.ready_ok(hero, as, ctx) and ctx.hp >= 0.44 then
		local cap=scope.special(as,{"max_travel_distance"})
		local rng=hb.ab_range(hero,as,cap>0 and cap or 900)
		if cap>0 then rng=math.min(rng,cap) end
		if ctx.hp<0.65 and Ability.GetCurrentCharges then
			local ok, charges = pcall(Ability.GetCurrentCharges, as)
			if ok and charges==1 then return false end
		end
		local eager_step = hb.has_mod(hero, "modifier_item_dark_carnival_relic_dimensional_blade")
			or hb.has_mod(hero, "modifier_item_dark_carnival_relic_aether_echoes")
		local x, y, sc, hits = fight.best_line(hx, hy, units, 200, rng, 0, 0.15, ctx.focus)
		if x and (hits >= 2 or sc >= 2.2 or (eager_step and (hits >= 1 and (ctx.big or sc >= 1.5)))) then
			local dx, dy = x - hx, y - hy
			local dl = math.max(1, math.sqrt(dx * dx + dy * dy))
			local step_d = math.min(rng - 40, math.max(300, dl + 140))
			local lx, ly = hx + dx / dl * step_d, hy + dy / dl * step_d
			if hb.enemies_in(units, lx, ly, 260) <= 3 and fight.safe_dash(ctx, lx, ly) then
				return hb.cast_pos(as, lx, ly, ctx)
			end
		end
	end
	return false
end

hb.DISPATCH.void_spirit = hb.void_spirit
end
