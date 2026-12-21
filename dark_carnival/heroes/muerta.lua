return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local dist, has, B_UNIT, B_POINT = scope.dist, scope.has, scope.B_UNIT, scope.B_POINT
local B_VECTOR, fighting_range = scope.B_VECTOR, scope.fighting_range

local function captain(u)
	return fight.elite(u)==true
end

local function attackable(u)
	return u.visible~=false and not (u.decoy or u.attack_only or u.immune)
		and (u.hp or 1)>0 and u.npc and Entity.IsAlive(u.npc)
end

-- Aim the second leg from the predicted impact, not from Muerta.
-- Keep priority units even in crowded waves. Bound the number of rays.
local function ricochet(hero,ds,ctx,hx,hy,rng,spirits)
	local speed=scope.special(ds,{"speed"})
	if speed<100 then speed=2000 end
	local width=scope.special(ds,{"ricochet_radius_start"})
	if width<20 then width=115 end
	local mul=scope.special(ds,{"ricochet_distance_multiplier"})
	local reach=rng*(mul>0 and mul or 1.5)
	local cast=Ability.GetCastPoint(ds,false) or 0.15
	local pool={}
	for pass=1,2 do
		for _,u in ipairs(ctx.units) do
			if (captain(u) or u==ctx.focus)==(pass==1) and attackable(u)
				and (u.x-hx)^2+(u.y-hy)^2<=(rng+reach)^2 then
				pool[#pool+1]=u
				if #pool==14 then break end
			end
		end
		if #pool==14 then break end
	end
	local best,bx,by,hits,top=nil,nil,nil,0,-math.huge
	for _,a in ipairs(pool) do
		local d=dist(hx,hy,a.x,a.y)
		if d<=rng then
			local first=cast+d/speed
			local ax,ay=a.x+(a.vx or 0)*first,a.y+(a.vy or 0)*first
			local base=(captain(a) and 1.45 or 0.65)+(ctx.focus==a and 0.42 or 0)-d/4500
			if base>top then
				best,bx,by,top,hits=a,a.x+(a.x-hx),a.y+(a.y-hy),base,0
			end
			for _,b in ipairs(pool) do
				if b~=a then
					local lead=math.min(1.25,first+dist(ax,ay,b.x,b.y)/speed)
					local dx,dy=b.x+(b.vx or 0)*lead-ax,b.y+(b.vy or 0)*lead-ay
					local len=math.sqrt(dx*dx+dy*dy)
					if len>8 and len<=reach then
						dx,dy=dx/len,dy/len
						local score,n=base,0
						for _,v in ipairs(pool) do
							if v~=a then
								local tx,ty=v.x-ax,v.y-ay
								local dt=math.min(1.25,first+math.max(0,tx*dx+ty*dy)/speed)
								tx,ty=tx+(v.vx or 0)*dt,ty+(v.vy or 0)*dt
								local along=tx*dx+ty*dy
								if along>0 and along<=reach and math.abs(tx*dy-ty*dx)<=width then
									n=n+1
									score=score+(captain(v) and (spirits and 4.5 or 2.6) or 1.0)
										+(v==ctx.focus and 0.45 or 0)-along/(reach*6)
								end
							end
						end
						if score>top then best,bx,by,hits,top=a,a.x+dx*reach,a.y+dy*reach,n,score end
					end
				end
			end
		end
	end
	return best,bx,by,hits
end

local function fire_shot(ds,u,bx,by,n,spirits,ctx)
	local beh=hb.ab_beh(ds)
	if has(beh,B_VECTOR) then
		if dist(u.x,u.y,bx,by)<2 then bx=u.x+200 end
		ctx.aim_log=" ricochet="..n..(spirits and " restless" or "")
		if has(beh,B_UNIT) then return hb.cast_vec_tgt(ds,u.npc,bx,by,ctx) end
		return hb.cast_vec(ds,u.x,u.y,bx,by,ctx)
	elseif has(beh,B_POINT) then
		return hb.cast_pos(ds,u.x,u.y,ctx)
	elseif has(beh,B_UNIT) then
		return hb.cast_tgt(ds,u.npc,ctx)
	end
	return false
end

function hb.muerta(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units

	-- Keep the emergency veil available. Spend Q first only on a safe solo finish.
	local one=#units==1 and units[1]
	if one and not (ctx.peel or ctx.dodge_only or ctx.kiting or ctx.boss_fight or ctx.dodge_pending)
		and ctx.hp>=0.60 and attackable(one) and not one.on_me and (one.hits_to_kill or 3)>1.05 then
		local ds=hb.find_ab(hero,{"muerta_dead_shot","muerta_dead_shot_dc"},allow_fn)
		local d=dist(hx,hy,one.x,one.y)
		if ds and d<=hb.ab_range(hero,ds,1000) and hb.ready_ok(hero,ds,ctx) then
			local speed=scope.special(ds,{"speed"})
			local eta=(Ability.GetCastPoint(ds,false) or 0.15)+d/(speed>100 and speed or 2000)
			if hb.magic_finish(hero,one,scope.special(ds,{"damage"})*0.95,eta) then
				return fire_shot(ds,one,2*one.x-hx,2*one.y-hy,0,false,ctx)
			end
		end
	end

	-- 1) Pierce the Veil (physical immunity + massive magic attacks!)
	local ult = hb.find_ab(hero, {"muerta_pierce_the_veil_dc","muerta_pierce_the_veil"}, allow_fn)
	if ult and not ctx.dodge_only and hb.ready_ok(hero,ult,ctx)
		and not hb.has_mod(hero,"modifier_muerta_pierce_the_veil_buff") and not hb.has_mod(hero,"modifier_muerta_pierce_the_veil") then
		local flight=fight.has_relic(hero,"veilwalkers_shroud")
		local alive,heavy,finish,pressure,incoming=0,0,false,false,false
		for _,u in ipairs(units) do
			if attackable(u) then
				local d=dist(hx,hy,u.x,u.y)
				if d<360 or (u.on_me and d<=fighting_range(ctx)-130) then pressure=true end
				if u.on_me and not u.ally_engaged and not u.caster and NPC.IsAttacking(u.npc)
					and d<=(NPC.GetAttackRange(u.npc) or 0)+(NPC.GetAttackRangeBonus(u.npc) or 0)+(u.hull or 24)
					and fight.volley_target(u,true) then incoming=true end
				if fight.boss_target(ctx,u) and fight.can_strike(hero,u,0.15) then
					alive=alive+1
					if captain(u) or (u.hits_to_kill or 3)>2 then heavy=heavy+1 end
					if captain(u) and (u.hits_to_kill or 99)<=5 then finish=true end
				end
			end
		end
		local save=incoming or pressure and (ctx.hp<0.42 or (flight and ctx.kiting and ctx.hp<0.55))
		local sweep=flight and ((finish and alive>=2) or (alive>=4 and heavy>=1))
		if save or (not ctx.kiting and ((ctx.boss_fight and alive>0) or sweep or (heavy>0 and precious_ok(ctx)
			and (heavy>=2 or ctx.big or alive>=3)))) then return hb.cast_nt(ult,ctx) end
	end

	-- 2) The Calling (silence + slow AoE!)
	local call = hb.find_ab(hero, {"muerta_the_calling"}, allow_fn)
	if call and hb.ready_ok(hero, call, ctx) then
		local rng = hb.ab_range(hero, call, 700)
		local hunt=fight.has_relic(hero,"revenant_charm")
		local x,y,sc,hits=fight.best_circle(hx,hy,units,hunt and 345 or 450,rng,0.35,ctx.focus)
		if x and (hits>=2 or sc>=2.2) and (hunt or hb.future_hits(units,x,y,450,0.75)>=math.min(2,hits)) then
			return hb.cast_pos(call,x,y,ctx)
		end
		if hunt then
			local u=fight.best_unit(hx,hy,units,rng+240,0,ctx.focus,true)
			if u and captain(u) and attackable(u) and (u.hits_to_kill or 6)>2 then
				local dx,dy=u.x+(u.vx or 0)*0.45-hx,u.y+(u.vy or 0)*0.45-hy
				local k=math.min(1,rng/math.max(1,math.sqrt(dx*dx+dy*dy)))
				return hb.cast_pos(call,hx+dx*k,hy+dy*k,ctx)
			end
		end
	end

	-- 3) Spectral Blast (Dark Carnival custom POINT cone: knockback + ethereal peel!)
	local sb = hb.find_ab(hero, {"muerta_spectral_blast"}, allow_fn)
	if sb and hb.ready_ok(hero, sb, ctx) then
		local rng = hb.ab_range(hero, sb, 650)
		local x, y, sc, hits = fight.best_line(hx, hy, units, 300, rng, 1200, 0.15, ctx.focus)
		if x and (hits >= 2 or sc >= 2.5 or hb.enemies_in(units, hx, hy, 360) >= 1) then
			return hb.cast_pos(sb, x, y, ctx)
		end
	end

	-- 4) Dead Shot (handles vector ricochet, point, or unit)
	local ds = hb.find_ab(hero, {"muerta_dead_shot","muerta_dead_shot_dc"}, allow_fn)
	if ds and hb.ready_ok(hero, ds, ctx) then
		local rng = hb.ab_range(hero, ds, 1000)
		local spirits=fight.has_relic(hero,"restless_round") and call and (Ability.GetLevel(call) or 0)>0
		local u,bx,by,n=ricochet(hero,ds,ctx,hx,hy,rng,spirits)
		if u then
			local deadeye=fight.has_relic(hero,"deadeye_flintlocks")
			if not captain(u) and (u.hits_to_kill or 3)<=1.05 and n==0 then return false end
			if deadeye and not spirits and not ctx.big and not ctx.kiting and n<2 and not captain(u)
				and (u.hits_to_kill or 3)<=2 and dist(hx,hy,u.x,u.y)<=fighting_range(ctx)-250 then return false end
			return fire_shot(ds,u,bx,by,n,spirits,ctx)
		end
	end
	return false
end

hb.DISPATCH.muerta = hb.muerta
end
