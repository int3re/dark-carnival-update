return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local has, attack_damage, B_POINT, special = scope.has, scope.attack_damage, scope.B_POINT, scope.special

local function has_leap_buff(hero)
	return NPC.HasModifier(hero,"modifier_mirana_leap")
		or NPC.HasModifier(hero,"modifier_mirana_leap_buff")
		or NPC.HasModifier(hero,"modifier_mirana_leap_dc_buff")
end

-- Keep one charge for the dodger. For the directional button, only the
-- current facing can be used. Point variants may also sidestep the target.
local function combat_leap(hero,ctx,allow,hx,hy)
	if ctx.dodge_pending or ctx.no_dash or ctx.free_window or ctx.dodge_only or ctx.spotlight
		or ctx.exit_rush or ctx.kiting or ctx.trapped or ctx.leap_hold or ctx.hp<0.60
		or NPC.IsChannellingAbility(hero)
		or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_ROOTED) then return false end
	local leap=hb.find_ab(hero,{"mirana_leap_dc","mirana_leap"},allow)
	if not leap or not hb.ready_ok(hero,leap,ctx) then return false end
	local fx,fy=hb.hero_forward(hero)
	if not fx then return false end
	-- Only the dodger may spend a charge to escape. Do not start a
	-- second, independently aimed jump during retreat or recovery.
	if ctx.danger_fn and (ctx.danger_fn(hx,hy) or 0)>0 then return false end
	local n=Ability.GetCurrentCharges and Ability.GetCurrentCharges(leap)
	if (n or 0)<2 or has_leap_buff(hero) or NPC.GetMana(hero)<2*(Ability.GetManaCost(leap) or 0) then return false end
	local now=GameRules.GetGameTime()
	if hb.leap_owner==hero and now>=hb.leap_at and now-hb.leap_at<2.0 then return false end
	local len=special(leap,{"leap_distance","distance"})
	if len<=0 then len=650 end
	local speed=special(leap,{"leap_speed"})
	local eta=(Ability.GetCastPoint(leap,false) or 0)+len/(speed>0 and speed or 1300)
	local reach=(NPC.GetAttackRange(hero) or 0)+(NPC.GetAttackRangeBonus(hero) or 0)
	if reach<=0 then reach=600 end
	local saddle=fight.has_relic(hero,"moonstrider_saddle")
	local point=has(hb.ab_beh(leap),B_POINT)
	local best,x,y=0
	local function consider(dx,dy)
		local lx,ly=hx+dx*len,hy+dy*len
		local count,major,heavy=0,false,false
		local crowd,keeps=0,not ctx.boss_fight and not ctx.focus
		for _,u in ipairs(ctx.units) do
			if u.visible~=false and not (u.decoy or u.immune or u.attack_only) and (u.hp or 0)>0
				and u.npc and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) then
				local dist=(lx-u.x-(u.vx or 0)*eta)^2+(ly-u.y-(u.vy or 0)*eta)^2
				local elite=u.big or fight.elite(u)
				local now_dist=(lx-u.x)^2+(ly-u.y)^2
				local nearest=math.min(now_dist,dist)
				if nearest<(elite and 365 or 275)^2 then return end
				if nearest<425^2 then
					crowd=crowd+1
					if crowd>=3 then return end
				end
				if dist<=(reach-20)^2 then
					local focus=ctx.boss_fight and ctx.boss_u or ctx.focus
					if focus and u.npc==focus.npc then keeps=true end
					count=count+1
					major=major or elite
					heavy=heavy or u.hp>attack_damage(hero)*4
				end
			end
		end
		if not keeps then return end
		local score=(major and 4 or (count>=2 or heavy) and 2 or 0)
		if score==0 then return end
		if saddle then
			for _,ally in ipairs(Heroes.GetAll() or {}) do
				if ally~=hero and Entity.IsAlive(ally) and Entity.IsSameTeam(ally,hero) and not Entity.IsDormant(ally) then
					local ax,ay=origin(ally)
					if (ax-lx)^2+(ay-ly)^2<=300^2 then score=score+2 end
				end
			end
		end
		if score<=best then return end
		-- Saddle protects the flight. The landing and recovery still have to be safe.
		if saddle and ctx.landing_safe then
			if not ctx.landing_safe(hero,lx,ly,eta,false,true) then return end
			if ctx.danger_fn and (ctx.danger_fn(lx,ly) or 0)>0.25 then return end
		elseif not fight.safe_dash(ctx,lx,ly,false,eta) then return end
		if ctx.landing_safe and not ctx.landing_safe(hero,lx,ly,eta+0.38,false,true) then return end
		best,x,y=score,lx,ly
	end
	consider(fx,fy)
	if point then
		for _,angle in ipairs({0.82,-0.82,1.42,-1.42,3.14159}) do
			local c,s=math.cos(angle),math.sin(angle)
			consider(fx*c-fy*s,fy*c+fx*s)
		end
	end
	if not x then return false end
	local ok,cp
	if point then ok,cp=hb.cast_pos(leap,x,y,ctx) else ok,cp=hb.cast_nt(leap,ctx) end
	if ok then
		hb.leap_owner,hb.leap_at=hero,now
		return true,math.max(cp or 0,eta),false
	end
	return false
end

function hb.mirana(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units={}
	for _,u in ipairs(ctx.units) do
		if u.npc and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) and u.visible~=false
			and not (u.decoy or u.immune or u.attack_only or u.prio_destroy) and (u.hp or 0)>0 then
			units[#units+1]=u
		end
	end
	if #units==0 or ctx.dodge_only or ctx.dodge_pending then return false end
	if ctx.mirana_threat then return false end

	-- 1) Solar Flare (Dark Carnival team AS + dmg ultimate; Sunburst Quiver amps heavily!)
	local flare = hb.find_ab(hero, {"mirana_solar_flare_dc","mirana_solar_flare"}, allow_fn)
	if flare and not NPC.HasModifier(hero,"modifier_mirana_solar_flare") and not NPC.HasModifier(hero,"modifier_mirana_solar_flare_buff") and hb.ready_ok(hero, flare, ctx) and (precious_ok(ctx) or fight.has_relic(hero,"sunburst_quiver")) then
		local sunb = fight.has_relic(hero,"sunburst_quiver")
		local n=hb.future_hits(units,hx,hy,1050,0.5)
		local sustained=false
		for _,u in ipairs(units) do
			if (u.x-hx)^2+(u.y-hy)^2<=1050^2 and u.hp>attack_damage(hero)*2 then sustained=true;break end
		end
		local support=false
		if sunb and n>0 and sustained then
			for _,ally in ipairs(fight.heroes() or {}) do
				if ally~=hero and Entity.IsAlive(ally) and Entity.IsSameTeam(ally,hero)
					and not Entity.IsDormant(ally) and NPC.IsAttacking(ally) then
					local ax,ay=origin(ally)
					if (ax-hx)^2+(ay-hy)^2<=1000^2 then support=true;break end
				end
			end
		end
		if sustained and (n >= (sunb and 2 or 3) or (n>0 and ctx.big) or support) then
			return hb.cast_nt(flare, ctx)
		end
	end

	local leap,cp,chain=combat_leap(hero,ctx,allow_fn,hx,hy)
	if leap then return leap,cp,chain end

	-- 2) Sacred Arrow
	local arr = hb.find_ab(hero, {"mirana_arrow_dc","mirana_arrow"}, allow_fn)
	if arr and hb.ready_ok(hero, arr, ctx) and not ctx.dodge_pending then
		if fight.has_relic(hero,"moonlit_fletching") then
			local x,y=hb.captain_line(hero,ctx,arr,false)
			if x then return hb.cast_pos(arr,x,y,ctx) end
		end
		local speed=special(arr,{"arrow_speed"})
		if speed<=0 then speed=900 end
		local length=special(arr,{"arrow_range"})
		if length<=0 then length=3000 end
		local radius=special(arr,{"arrow_width"})
		if radius<=0 then radius=115 end
		local prep=Ability.GetCastPoint(arr,false) or 0.50
		local candidates={}
		for _,u in ipairs(units) do
			if u.visible~=false and not (u.decoy or u.immune or u.attack_only or u.prio_destroy)
				and (u.hp or 0)>0 and u.npc and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) then
				local px,py,t=hb.intercept(u,hx,hy,prep,speed,length)
				local d=px and math.sqrt(px*px+py*py)
				if d and d>=1 then
					local major=fight.elite(u)
					local c={npc=u.npc,x=hx+px,y=hy+py,vx=0,vy=0,hull=u.hull or 24,weight=(u.weight or 1)+(major and 2 or 0),
						major=major,hp=u.hp}
					candidates[#candidates+1]=c
				end
			end
		end
		local pierce=special(arr,{"pierce_units"})>0
		local x,y=fight.best_line(hx,hy,candidates,radius*2,length,0,0,nil)
		if x then
			local dx,dy=x-hx,y-hy
			local d=math.max(1,math.sqrt(dx*dx+dy*dy))
			local worth,hits,first,close=false,0,nil,math.huge
			for _,u in ipairs(candidates) do
				local rx,ry=u.x-hx,u.y-hy
				if dx*rx+dy*ry>0 and math.abs(dx*ry-dy*rx)<=(radius+u.hull*0.5)*d then
					hits=hits+1
					local along=dx*rx+dy*ry
					if along<close then first,close=u,along end
					if u.major or (ctx.mana>=0.35 and u.hp>attack_damage(hero)) then worth=true end
				end
			end
			if (pierce and (hits>=2 or worth)) or (not pierce and first and
				(first.major or (hits==1 and not ctx.big and worth))) then return hb.cast_pos(arr,x,y,ctx) end
		end
	end

	-- 3) Starstorm: handles BOTH standard NO_TARGET and Starcaller's Sight (POINT channeled)!
	local star = hb.find_ab(hero, {"mirana_starfall_dc", "mirana_starfall"}, allow_fn)
	if star and hb.ready_ok(hero, star, ctx) then
		local beh = hb.ab_beh(star)
		if has(beh, B_POINT) or fight.has_relic(hero,"starcallers_sight") then
			if ctx.hp>=0.48 and hb.can_channel(ctx,300) then
				local rng = math.max(800,hb.ab_range(hero, star, 800))
				local radius=special(star,{"aoe_radius","radius","starfall_radius"})
				if radius<=0 then radius=450 end
				local x,y,sc,hits=fight.best_circle(hx,hy,units,radius,rng,0.82,ctx.focus,true)
				if x and (hits>=2 or sc>=2.4) and hb.future_hits(units,x,y,radius,0.25)>0
					and hb.future_hits(units,x,y,radius,1.30)>0 then
					return hb.cast_pos(star, x, y, ctx)
				end
			end
		else
			local n_s, sc_s = hb.future_hits(units,hx,hy,math.max(hb.radius(star,620),special(star,{"starfall_radius"})),Ability.GetCastPoint(star,false) or 0)
			if n_s >= 2 or sc_s >= 2.4 or (n_s >= 1 and ctx.mana >= 0.35 and units[1].hp>attack_damage(hero)) then
				return hb.cast_nt(star, ctx)
			end
		end
	end

	return false
end

hb.DISPATCH.mirana = hb.mirana
end
