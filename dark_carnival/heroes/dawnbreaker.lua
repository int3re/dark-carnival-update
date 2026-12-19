return function(scope)
local hb, origin, fight, dist = scope.hb, scope.origin, scope.fight, scope.dist
local has, B_NO_TARGET, sent, special = scope.has, scope.B_NO_TARGET, scope.sent, scope.special

-- Solar Guardian is anchored to a friendly hero. Score the actual area, not the
-- size of the wave elsewhere in the room. The first pulses precede the landing.
function fight.solar_guardian(hero,ab,ctx,rescue)
	if not ab or (ctx.hp or 1)<=0.35 or ctx.dodge_only or ctx.dodge_pending or ctx.skip_solar or ctx.breakout or ctx.exit_rush
		or NPC.IsChannellingAbility(hero) or not hb.ready_ok(hero,ab,ctx) then return false end
	local hx,hy=origin(hero)
	local radius=scope.special(ab,{"radius"})
	if radius<=0 then radius=500 end
	local offset=scope.special(ab,{"max_offset_distance"})
	offset=math.min(offset>0 and offset or 350,radius*0.65)
	local best,rank
	local pulsar=fight.has_relic(hero,"pulsar_explosion")
	local function consider(ally)
		if not ally or ally==hero or not Entity.IsAlive(ally) or Entity.IsDormant(ally) or (NPC.IsIllusion(ally) or fight.is_double(ally))
			or Entity.GetTeamNum(ally)~=Entity.GetTeamNum(hero)
			or NPC.HasState(ally,Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then return end
		local ax,ay=origin(ally)
		local hp=Entity.GetHealth(ally)/math.max(1,Entity.GetMaxHealth(ally))
		local d=dist(hx,hy,ax,ay)
		local burst=rescue and rescue.burst or 0
		local urgent=hp<=0.40 or (hp<=0.60 and burst>=0.22)
		if d>3200 or (not urgent and (rescue or ctx.kiting or (ctx.hp or 1)<0.48)) then return end
		local units=ctx.units or {}
		if d>800 and urgent then units=fight.enemies(hero,Entity.GetAbsOrigin(ally),radius+300) end
		local pressure,n,sx,sy,fx,fy=0,0,0,0,0,0
		for _,u in ipairs(units) do
			if u.visible~=false and not u.decoy and not u.prio_destroy and not u.attack_only and (u.hp or 1)>0 then
				local range=dist(ax,ay,u.x,u.y)
				if range<=radius+150 then pressure=pressure+1 end
				if range<=radius+offset and (u.hits_to_kill or 2)>1 then
					n,sx,sy=n+1,sx+u.x,sy+u.y
					fx,fy=fx+u.x+(u.vx or 0)*0.85,fy+u.y+(u.vy or 0)*0.85
				end
			end
		end
		local save=urgent and (pressure>0 or burst>=0.22)
		if not save and (rescue or ctx.kiting or n<6 or (ctx.hp or 1)<0.48) then return end
		local function score(x,y)
			if ctx.danger_fn and (ctx.danger_fn(x,y) or 0)>0.25 then return end
			local hits,lasting=0,0
			for _,u in ipairs(units) do
				if u.visible~=false and not u.decoy and not u.prio_destroy and not u.attack_only and (u.hp or 1)>0
					and (u.hits_to_kill or 2)>1 and dist(x,y,u.x,u.y)<=radius then
					hits=hits+1
					if dist(x,y,u.x+(u.vx or 0)*0.85,u.y+(u.vy or 0)*0.85)<=radius then lasting=lasting+1 end
				end
			end
			if not save and (hits<6 or lasting<5 or (ctx.wave_left and ctx.wave_left<=2)) then return end
			local value=(save and 1000+(1-hp+burst)*150 or 0)+lasting*3+hits-dist(ax,ay,x,y)/100
			if pulsar and not save then
				-- The extra hammers radiate from the impact, so keep the landing
				-- close to the pack without relaxing the six-enemy requirement.
				value=value+hb.future_hits(units,x,y,radius*0.57,0.85)*1.6
			end
			if not rank or value>rank then
				rank,best=value,{x=x,y=y,hits=hits,stay=lasting,hp=hp,save=save}
			end
		end
		score(ax,ay)
		if n>=6 and not save then
			local dx,dy=sx/n-ax,sy/n-ay
			local k=math.min(1,offset/math.max(1,math.sqrt(dx*dx+dy*dy)))
			score(ax+dx*k,ay+dy*k)
			-- Try halfway to the projected centre to cover both pulses and landing.
			dx,dy=(sx+fx)/(2*n)-ax,(sy+fy)/(2*n)-ay
			k=math.min(1,offset/math.max(1,math.sqrt(dx*dx+dy*dy)))
			score(ax+dx*k,ay+dy*k)
		end
	end
	if rescue then consider(rescue.npc) else
		for _,ally in ipairs(fight.heroes()) do consider(ally) end
	end
	if not best then return false end
	local sent,cp,inst=hb.cast_pos(ab,best.x,best.y,ctx)
	if sent and Log and Log.Write then
		Log.Write(string.format("[DC-DB] Solar Guardian %s hp=%.0f%% targets=%d forecast=%d",
			best.save and "save" or "wave",best.hp*100,best.hits,best.stay))
	end
	return sent,cp,inst
end

-- With Gleaming Hammer the endpoint matters for the full ten-second
-- ground effect. Score teammates and enemies at arrival, not a ray to max range.
local function pulse_zone(hero,ctx,ch,sg)
	if not sg or (Ability.GetLevel(sg) or 0)<=0 then return end
	local hx,hy=origin(hero)
	local range=hb.ab_range(hero,ch,1100)
	local radius=special(sg,{"radius"})
	radius=(radius>0 and radius or 500)*0.5
	local speed=special(ch,{"projectile_speed"})
	local cp=Ability.GetCastPoint(ch,false) or 0.25
	local group={}
	for _,u in ipairs(ctx.units) do
		if not (u.decoy or u.attack_only or u.prio_destroy or u.immune) and u.visible~=false and (u.hp or 0)>0 then
			local eta=math.min(1.1,cp+dist(hx,hy,u.x,u.y)/(speed>0 and speed or 1600)+0.24)
			group[#group+1]={x=u.x+(u.vx or 0)*eta,y=u.y+(u.vy or 0)*eta,vx=0,vy=0,hull=0,
				weight=fight.elite(u) and 3.5 or (u.hits_to_kill or 2)>1 and 1 or 0.35}
		end
	end
	local function heal(a)
		if not Entity.IsAlive(a) or Entity.IsDormant(a) or not Entity.IsSameTeam(hero,a) or (NPC.IsIllusion(a) or fight.is_double(a))
			or NPC.HasState(a,Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then return end
		local hp=Entity.GetHealth(a)/math.max(1,Entity.GetMaxHealth(a))
		if hp>0.76 then return end
		local x,y=origin(a)
		if hp>0.48 and hb.enemies_in(ctx.units,x,y,460)==0 then return end
		group[#group+1]={x=x,y=y,vx=0,vy=0,hull=0,weight=hp<=0.4 and 8 or 2.4}
	end
	heal(hero)
	if not fight.brawl then
		for _,a in ipairs(fight.heroes()) do if a~=hero then heal(a) end end
	end
	local x,y,score,hits=fight.best_circle(hx,hy,group,radius,range,0)
	if x and (score>=3 or (hits>=2 and score>=1.8)) then return x,y end
end

function hb.dawnbreaker(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units
	local sg=hb.find_ab(hero,{"dawnbreaker_solar_guardian","dawnbreaker_solar_guardian_dc"},allow_fn)
	if sg then
		local sent,cp,inst=fight.solar_guardian(hero,sg,ctx)
		if sent then return true,cp,inst end
	end
	if ctx.dodge_pending or ctx.dodge_only or ctx.exit_rush then return false end

	local ch=hb.find_ab(hero,{"dawnbreaker_celestial_hammer"},allow_fn)
	local learned=sg or NPC.GetAbility(hero,"dawnbreaker_solar_guardian") or NPC.GetAbility(hero,"dawnbreaker_solar_guardian_dc")
	local gleam=ch and learned and (Ability.GetLevel(learned) or 0)>0 and hb.ready_ok(hero,ch,ctx) and fight.has_relic(hero,"gleaming_hammer")
	local chx,chy
	if gleam then
		chx,chy=pulse_zone(hero,ctx,ch,learned)
		if chx and (ctx.hp<=0.48 or hb.aid_target(hero,ctx,hb.ab_range(hero,ch,1100),0.42,false)) then
			return hb.cast_pos(ch,chx,chy,ctx)
		end
	end
	local lum=hb.find_ab(hero,{"dawnbreaker_luminosity_dc","dawnbreaker_luminosity"},allow_fn)
	if lum and hb.ready_ok(hero,lum,ctx) and has(hb.ab_beh(lum),B_NO_TARGET) and not ctx.kiting then
		local battery=fight.has_relic(hero,"solar_battery")
		local armor=fight.has_relic(hero,"sunward_armor")
		local reach=math.max(170,(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0))+42
		local n,elite=hb.contact(ctx,reach,0.22)
		if n>0 and (not battery or n>=2 or elite or ctx.hp<0.7
			or (armor and hb.future_hits(units,hx,hy,315,0.26)>=2)) then
			return hb.cast_nt(lum,ctx)
		end
	end
	if chx then return hb.cast_pos(ch,chx,chy,ctx) end

	local sb=hb.find_ab(hero,{"dawnbreaker_fire_wreath"},allow_fn)
	if sb and hb.ready_ok(hero,sb,ctx) and ctx.hp>=0.35 and not ctx.kiting and not ctx.no_dash then
		local x,y,sc,hits=fight.best_line(hx,hy,units,300,380,0,0.24,ctx.focus)
		if x and (hits>=2 or sc>=2.0) then
			local scale=math.min(1,240/math.max(1,dist(hx,hy,x,y)))
			if fight.safe_dash(ctx,hx+(x-hx)*scale,hy+(y-hy)*scale) then return hb.cast_pos(sb,x,y,ctx) end
		end
	end
	if ch and not gleam and hb.ready_ok(hero,ch,ctx) then
		local x,y,sc,hits=fight.best_line(hx,hy,units,200,hb.ab_range(hero,ch,1100),1600,0.25,ctx.focus)
		if x and (hits>=2 or sc>=2.2) then return hb.cast_pos(ch,x,y,ctx) end
	end
	return false
end

hb.DISPATCH.dawnbreaker = hb.dawnbreaker
end
