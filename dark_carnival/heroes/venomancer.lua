return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local dist, attack_damage, special = scope.dist, scope.attack_damage, scope.special

-- Score physical output only if the ally can actually attack a nearby target.
local function striker(hero,ctx,rng,locket)
	local hx,hy=origin(hero)
	local best,rank,dps
	local m=Enum.ModifierState
	local function consider(a)
		if not Entity.IsAlive(a) or Entity.IsDormant(a) or not Entity.IsSameTeam(hero,a)
			or NPC.IsIllusion(a) or NPC.IsStunned(a) or NPC.HasState(a,m.MODIFIER_STATE_OUT_OF_GAME)
			or NPC.HasState(a,m.MODIFIER_STATE_HEXED) or (m.MODIFIER_STATE_DISARMED and NPC.HasState(a,m.MODIFIER_STATE_DISARMED))
			or NPC.HasModifier(a,"modifier_venomancer_snakekiss") or NPC.HasModifier(a,"modifier_venomancer_snakekiss_buff") then return end
		local x,y=origin(a)
		if dist(hx,hy,x,y)>rng then return end
		local reach=(NPC.GetAttackRange(a) or 150)+(NPC.GetAttackRangeBonus(a) or 0)
		local attacking=NPC.IsAttacking(a)
		local value=0
		for _,u in ipairs(ctx.units) do
			local r=reach+(u.hull or 24)+35
			if not u.decoy and not u.attack_only and (u.hp or 1)>0 and u.visible~=false and dist(x,y,u.x,u.y)<=r then
				local stays=dist(x,y,u.x+(u.vx or 0)*0.45,u.y+(u.vy or 0)*0.45)<=r
				if attacking or stays then
					local quality=(u.big or u.hero) and 1.35 or 1
				if not stays then quality=quality*0.55 end
				if (u.hits_to_kill or 2)<=1 then quality=quality*0.45 end
				value=math.max(value,quality)
				end
			end
		end
		if value==0 or (not attacking and not locket and not ctx.big and #ctx.units<2) then return end
		local aps=NPC.GetAttacksPerSecond(a,false) or 0
		local output=scope.attack_damage(a)*aps
		if output<=0 then return end
		local score=output*value*(attacking and 1.35 or 1)*(a==hero and 0.72 or 1)
		if not rank or score>rank then best,rank,dps=a,score,output end
	end
	if not fight.brawl then
		for _,a in ipairs(fight.heroes()) do if a~=hero then consider(a) end end
	end
	if not best and (ctx.big or locket) then consider(hero) end
	return best,dps
end

local function ward_position(hero,ctx,ward,rng,t)
	local hx,hy=origin(hero)
	local z=Entity.GetAbsOrigin(hero).z
	local radius=scope.special(ward,{"ward_attack_range","attack_range"})
	if radius<200 or radius>1600 then radius=650 end
	local range=math.max(0,rng-32)
	local urn=hb.has_mod(hero,"modifier_item_dark_carnival_relic_nesting_urn")
	local best,bx,by,hits,stack
	local function test(x,y,nest)
		local dx,dy=x-hx,y-hy
		local d=math.sqrt(dx*dx+dy*dy)
		if d>range then
			if nest then return end
			x,y=hx+dx*range/d,hy+dy*range/d
		end
		local score,n=0,0
		for _,u in ipairs(ctx.units) do
			local near=dist(x,y,u.x+(u.vx or 0)*0.35,u.y+(u.vy or 0)*0.35)
			local later=dist(x,y,u.x+(u.vx or 0)*1.0,u.y+(u.vy or 0)*1.0)
			if near<=radius-15 then
				n=n+1
				local weight=(u.big and 6 or u.hero and 3 or 1)+(u==ctx.focus and 0.5 or 0)
				score=score+weight*(later<=radius-25 and 1.5 or 0.65)
					-math.max(0,200-near)*0.004
			end
		end
		if n==0 then return end
		if nest then score=score*1.6
		elseif hb.ward_x and t>=hb.ward_t and t-hb.ward_t<14 then
			score=score-math.max(0,260-dist(x,y,hb.ward_x,hb.ward_y))*0.006
		end
		if best and score<=best then return end
		if GridNav and GridNav.IsTraversable and not GridNav.IsTraversable(Vector(x,y,z)) then return end
		best,bx,by,hits,stack=score,x,y,n,nest==true
	end
	-- A previous order may have been cancelled. Only stack on a live owned ward.
	if urn then
		local checked=0
		for _,npc in ipairs(fight.world()) do
			if Entity.IsAlive(npc) and not Entity.IsDormant(npc) and Entity.GetOwner(npc)==hero
				and (NPC.GetUnitName(npc) or ""):find("plague_ward",1,true) then
				local x,y=origin(npc)
				test(x,y,true)
				checked=checked+1
				if checked>=8 then break end
			end
		end
	end
	local u=ctx.focus or fight.nearest(hx,hy,ctx.units)
	if not u then return end
	local x,y=u.x+(u.vx or 0)*0.6,u.y+(u.vy or 0)*0.6
	local d=math.max(1,dist(hx,hy,x,y))
	local nx,ny=(x-hx)/d,(y-hy)/d
	local gap=math.min(350,radius*0.55)
	test(x-nx*gap,y-ny*gap)
	test(x-ny*gap,y+nx*gap)
	test(x+ny*gap,y-nx*gap)
	test(x+nx*gap,y+ny*gap)
	local ax,ay,n=0,0,0
	for _,v in ipairs(ctx.units) do
		if dist(hx,hy,v.x,v.y)<=range+radius then
			ax,ay,n=ax+v.x+(v.vx or 0)*0.55,ay+v.y+(v.vy or 0)*0.55,n+1
		end
	end
	if n>1 then
		ax,ay=ax/n,ay/n
		test(ax,ay)
		test(ax-ny*200,ay+nx*200)
		test(ax+ny*200,ay-nx*200)
	end
	test(hx,hy)
	return bx,by,hits,stack
end

local function plague_target(hero,ctx,ult,units)
	local hx,hy=origin(hero)
	local rng=hb.ab_range(hero,ult,850)
	local radius=scope.special(ult,{"spread_radius","contagion_radius"})
	if radius<150 or radius>1200 then radius=450 end
	local best,score,hits
	local passive=fight.has_relic(hero,"spiteblood_gland")
	for _,u in ipairs(units) do
		local boss=ctx.boss_fight or u.big or u.hero
		local elite=boss or fight.elite(u)
		if (elite or not ctx.formation) and fight.boss_target(ctx,u) and dist(hx,hy,u.x,u.y)<=rng
			and not NPC.HasModifier(u.npc,"modifier_venomancer_noxious_plague_primary")
			and not (passive and (NPC.HasModifier(u.npc,"modifier_venomancer_noxious_plague_primary_dc")
				or NPC.HasModifier(u.npc,"modifier_venomancer_noxious_plague"))) then
			local n=hb.future_hits(units,u.x+(u.vx or 0)*0.45,u.y+(u.vy or 0)*0.45,radius,0.45)
			if boss or (elite and n>=3) or (not ctx.formation and n>=4) then
				local s=(boss and 40 or elite and 8 or 0)+math.min(n,20)+(u==ctx.focus and 1 or 0)
				if not score or s>score then best,score,hits=u,s,n end
			end
		end
	end
	return best,hits
end

function hb.venomancer(hero, ctx, allow_fn)
	local hx,hy=origin(hero)
	local t=GameRules.GetGameTime()
	if ctx.wheels then return false end
	local rush=ctx.exit_rush or ctx.dodge_only or ctx.dodge_pending
	local function skill(name)
		return hb.find_ab(hero,{name,name.."_dc"},allow_fn)
	end
	local kiss=skill("venomancer_snakekiss")
	if kiss and hb.ready_ok(hero,kiss,ctx) then
		local rng=hb.ab_range(hero,kiss,600)
		local dispel=scope.special(kiss,{"strong_dispel"})>0
		local target,hp,cleanse=hb.aid_target(hero,ctx,rng,0.80,dispel)
		local why=cleanse and "dispel" or "heal"
		local dps
		if not cleanse and (not hp or hp>=0.60) then
			if rush then return false end
			local ally,output=striker(hero,ctx,rng,hb.has_mod(hero,"modifier_item_dark_carnival_relic_serpent_locket"))
			if ally then target,why,dps=ally,"attack",output end
		end
		if target then
			ctx.aim_log=string.format(" target=%s reason=%s hp_target=%.0f%% phys_dps=%.0f",NPC.GetUnitName(target),why,
				100*Entity.GetHealth(target)/math.max(1,Entity.GetMaxHealth(target)),dps or 0)
			return hb.cast_tgt(kiss,target,ctx)
		end
	end
	if rush or ctx.last_hit then return false end
	local units={}
	for _,u in ipairs(ctx.units) do
		if not u.immune and not u.decoy and u.visible~=false and not u.attack_only and not u.prio_destroy then
			units[#units+1]=u
		end
	end
	local ult=skill("venomancer_noxious_plague")
	if ult and hb.ready_ok(hero,ult,ctx) and precious_ok(ctx) then
		local u,n=plague_target(hero,ctx,ult,units)
		if u then
			ctx.aim_log=string.format(" target=%s predicted=%d",NPC.GetUnitName(u.npc),n)
			return hb.cast_tgt(ult,u.npc,ctx)
		end
	end
	local gale=skill("venomancer_venomous_gale")
	if gale and hb.ready_ok(hero,gale,ctx) then
		local rng=hb.ab_range(hero,gale,850)
		local speed=scope.special(gale,{"projectile_speed","speed"})
		local radius=scope.special(gale,{"strike_radius","projectile_radius"})
		local cp=Ability.GetCastPoint(gale,false) or 0.1
		local x,y,_,hits=fight.best_line(hx,hy,units,radius>0 and 2*radius or 250,rng,speed>0 and speed or 1200,cp,ctx.focus)
		local elite=ctx.focus and not ctx.focus.immune and fight.elite(ctx.focus) and dist(hx,hy,ctx.focus.x,ctx.focus.y)<=rng
		if x and (hits>=2 or (hits==1 and (elite or ctx.trapped))) then
			ctx.aim_log=string.format(" aim=(%.0f,%.0f) predicted=%d",x,y,hits)
			return hb.cast_pos(gale,x,y,ctx)
		end
	end
	local ward=skill("venomancer_plague_ward")
	if ward and hb.ready_ok(hero,ward,ctx) and ctx.mana>=0.15 then
		local x,y,n,nest=ward_position(hero,ctx,ward,hb.ab_range(hero,ward,850),t)
		if x then
			ctx.aim_log=string.format(" ward=(%.0f,%.0f) predicted=%d nest=%s",x,y,n,tostring(nest))
			return hb.place("ward",ward,x,y,ctx)
		end
	end
	return false
end

hb.DISPATCH.venomancer = hb.venomancer
end
