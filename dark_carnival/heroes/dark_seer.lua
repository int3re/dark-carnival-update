return function(scope)
local hb, origin, precious_ok, dist = scope.hb, scope.origin, scope.precious_ok, scope.dist
local fight, special, has, B_POINT = scope.fight, scope.special, scope.has, scope.B_POINT
local B_UNIT = scope.B_UNIT

-- Score only valid, reachable carriers. The actual buff supersedes a fixed timer.
local function carriers(hero,range,fn)
	local hx,hy=origin(hero)
	fn(hero,hx,hy)
	if fight.brawl then return end
	for _,a in ipairs(fight.heroes()) do
		if a~=hero and Entity.IsAlive(a) and not Entity.IsDormant(a) and Entity.IsSameTeam(hero,a)
			and not NPC.IsIllusion(a) and not NPC.HasState(a,Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then
			local x,y=origin(a)
			if dist(hx,hy,x,y)<=range then fn(a,x,y) end
		end
	end
end

local function buffed(a,name)
	return hb.has_mod(a,name) or hb.has_mod(a,name.."_dc")
end

local function cast_ally(ab,a,ctx,n)
	ctx.aim_log=string.format(" target=%s hp=%.0f%% nearby=%d",NPC.GetUnitName(a) or "?",
		100*Entity.GetHealth(a)/math.max(1,Entity.GetMaxHealth(a)),n)
	return hb.cast_tgt(ab,a,ctx)
end

local function surge_target(hero,ctx,ab)
	local belt=hb.has_mod(hero,"modifier_item_dark_carnival_relic_damathryx_belt")
	local best,rank,near,urgent
	carriers(hero,hb.ab_range(hero,ab,600),function(a,x,y)
		if buffed(a,"modifier_dark_seer_surge") or NPC.IsStunned(a)
			or NPC.HasState(a,Enum.ModifierState.MODIFIER_STATE_ROOTED) then return end
		local hp=Entity.GetHealth(a)/math.max(1,Entity.GetMaxHealth(a))
		local n=hb.future_hits(ctx.units,x,y,460,0.2)
		local running=NPC.IsRunning(a)
		local escape=a==hero and (ctx.kiting or ctx.trapped or ctx.dodge_only or ctx.exit_rush)
		local danger=n>0 or escape
		local rescue=hp<0.42 and (danger or running)
		if not rescue and not (danger and (hp<0.64 or (escape and (n>0 or running))))
			and not (belt and hp<0.88 and running) then return end
		local score=(rescue and 3 or 0)+1-hp+math.min(n,4)*0.07+(escape and 0.1 or 0)
		if not rank or score>rank then best,rank,near,urgent=a,score,n,rescue end
	end)
	return best,near,urgent
end

local function shell_target(hero,ctx,shell,precast)
	local radius=hb.radius(shell,275)
	local range=hb.ab_range(hero,shell,700)
	local delay=(Ability.GetCastPoint(shell,false) or 0)+0.15
	local best,rank,near
	carriers(hero,range,function(a,x,y)
		if buffed(a,"modifier_dark_seer_ion_shell") then return end
		local now_n=hb.future_hits(ctx.units,x,y,radius+24,0)
		local n,weight=hb.future_hits(ctx.units,x,y,radius+24,delay)
		if n==0 and now_n==0 then
			if not precast or a~=hero or hb.future_hits(ctx.units,x,y,radius+235,delay+0.35)==0 then return end
		end
		local score=n+0.45*now_n+0.2*weight+(NPC.IsRanged(a) and 0 or 0.2)
		if a==hero and (now_n>0 or n>0) then
			if ctx.hp<=0.6 and NPC.HasModifier(hero,"modifier_item_bloodstone_active") then score=score+4 end
			if ctx.kiting and math.max(now_n,n)>=2 then score=score+2 end
		elseif Entity.GetHealth(a)<0.20*Entity.GetMaxHealth(a) then
			-- A carrier about to die rarely keeps the shell in contact.
			score=score*0.4
		end
		if not rank or score>rank then best,rank,near=a,score,n end
	end)
	return best,near
end

-- Keep the start point in cast range. Rotate the vector through predicted enemy positions.
local function wall_at(hero,ctx,wall,x,y,combo)
	local hx,hy=origin(hero)
	local angle=math.atan(y-hy,x-hx)+math.pi*0.5
	local best,dir,hits=-1,angle,0
	local delay=Ability.GetCastPoint(wall,false) or 0.3
	local length=special(wall,{"wall_length","length"}) or 0
	local half=length>=500 and length/2 or 450
	for i=0,11 do
		local a=angle+i*math.pi/12
		local dx,dy=math.cos(a),math.sin(a)
		local score,n=0,0
		for _,u in ipairs(ctx.units) do
			if u.visible~=false and not u.decoy and not u.attack_only then
				local rx,ry=u.x+(u.vx or 0)*delay-x,u.y+(u.vy or 0)*delay-y
				local offset=math.abs(rx*dy-ry*dx)
				if math.abs(rx*dx+ry*dy)<=half and offset<=85+(u.hull or 0) then
					score,n=score+(u.weight or 1)+1-offset*0.003,n+1
				end
			end
		end
		if score>best then best,dir,hits=score,a,n end
	end
	if hits==0 or (not combo and hits<2 and best<3.5) then return false end
	ctx.aim_log=string.format(" wall=%d vacuum=%s at=%.0f,%.0f",hits,tostring(combo),x,y)
	local ok,cp,inst=hb.cast_vec(wall,x,y,x+math.cos(dir)*450,y+math.sin(dir)*450,ctx)
	if ok then hb.vac_x,hb.vac_y,hb.vac_t=nil,nil,-99 end
	return ok,cp,inst
end

function hb.dark_seer(hero, ctx, allow_fn)
	local hx,hy=origin(hero)
	local units,t=ctx.units,GameRules.GetGameTime()
	local mirror=hb.has_mod(hero,"modifier_item_dark_carnival_relic_pocket_mirror")
	local boots=hb.has_mod(hero,"modifier_item_dark_carnival_relic_proximity_mine")
	local spirits=hb.has_mod(hero,"modifier_item_dark_carnival_relic_wisp_spirits")
	local active=(mirror or boots or spirits) and not fight.brawl
	local near=active and hb.future_hits(units,hx,hy,850,0.2) or 0
	local press=near>0 and ctx.hp>=0.55 and (ctx.mana or 0)>=0.30 and not (ctx.dodge_pending or ctx.trapped or ctx.kiting)
	local surge=hb.find_ab(hero,{"dark_seer_surge_dc","dark_seer_surge"},allow_fn)
	local target,n,urgent
	if surge and hb.ready_ok(hero,surge,ctx) then
		target,n,urgent=surge_target(hero,ctx,surge)
		if target and (urgent or ctx.dodge_only or ctx.exit_rush) then return cast_ally(surge,target,ctx,n) end
	end
	if ctx.dodge_only or ctx.exit_rush then return false end
	local wall=hb.find_ab(hero,{"dark_seer_wall_of_replica_dc","dark_seer_wall_of_replica"},allow_fn)
	local wall_ready=wall and hb.ready_ok(hero,wall,ctx)
	local wr=wall and hb.ab_range(hero,wall,1000) or 0
	local wall_cd=wall and not wall_ready and (Ability.GetCooldown(wall) or 0) or 0
	local sync=wall_cd>0 and wall_cd<=4 and (not ctx.wave_left or ctx.wave_left>wall_cd+1) and Ability.GetLevel(wall)>0 and precious_ok(ctx)
		and ctx.hp>=0.68 and not (ctx.kiting or ctx.trapped or ctx.dodge_pending)
		and hb.future_hits(units,hx,hy,350,0.2)<3
	if wall_ready and hb.vac_x and t>=hb.vac_t and t-hb.vac_t<=1.2 and dist(hx,hy,hb.vac_x,hb.vac_y)<=wr then
		local pulled,score=hb.future_hits(units,hb.vac_x,hb.vac_y,330,0.15)
		if (pulled>=3 or score>=3.5) and precious_ok(ctx) then
			local ok,cp,inst=wall_at(hero,ctx,wall,hb.vac_x,hb.vac_y,true)
			if ok then return ok,cp,inst end
		end
	end
	local vac=hb.find_ab(hero,{"dark_seer_vacuum_dc","dark_seer_vacuum"},allow_fn)
	local important=false
	if active then
		for _,u in ipairs(units) do
			if fight.elite(u) and not (u.immune or u.attack_only) and dist(hx,hy,u.x,u.y)<=850 then important=true; break end
		end
	end
	local can_combo=wall_ready and (precious_ok(ctx) or (mirror and important))
	if vac and hb.ready_ok(hero,vac,ctx) then
		local rng=hb.ab_range(hero,vac,550)
		local rad=hb.radius(vac,450)
		local delay=(Ability.GetCastPoint(vac,false) or 0)+0.06
		local budget=NPC.GetMana(hero)-(Ability.GetManaCost(vac) or 0)
		local pair=can_combo and budget>=(Ability.GetManaCost(wall) or 0)
		local knuckles=fight.has_relic(hero,"quantum_knuckles") and not (important or press)
		local x,y,sc,hits=fight.best_circle(hx,hy,units,rad,pair and math.min(wr,rng) or rng,delay,not knuckles and ctx.focus or nil,true)
		if knuckles and x and hits<5 and hb.future_hits(units,x,y,rad,delay+0.45)>=hits+2 then x=nil end
		local hold=sync and x and hits<=3 and hb.future_hits(units,x,y,rad,math.min(1.2,wall_cd+delay))>=hits and dist(hx,hy,x,y)<=wr
			and budget>=(Ability.GetManaCost(wall) or 0)
		if x and not hold and (hits>=3 or (hits>=2 and sc>=2.8) or sc>=3.5
			or (press and (hits>=2 or (important and sc>=2.9))))
			and (not can_combo or pair or ctx.trapped or ctx.hp<0.4) then
			ctx.aim_log=string.format(" vacuum=%d at=%.0f,%.0f pair=%s",hits,x,y,tostring(pair))
			return hb.place("vac",vac,x,y,ctx)
		end
	end
	if can_combo then
		local x,y,sc,hits=fight.best_circle(hx,hy,units,320,wr,Ability.GetCastPoint(wall,false) or 0.3,ctx.focus)
		if x and (hits>=4 or sc>=3.5 or (mirror and important and sc>=2.85)) then
			local ok,cp,inst=wall_at(hero,ctx,wall,x,y,false)
			if ok then return ok,cp,inst end
		end
	end
	if target then return cast_ally(surge,target,ctx,n) end
	local shell=hb.find_ab(hero,{"dark_seer_ion_shell_dc","dark_seer_ion_shell"},allow_fn)
	local function chase()
		if not press or not surge or ctx.trapped or ctx.kiting or not hb.ready_ok(hero,surge,ctx)
			or buffed(hero,"modifier_dark_seer_surge") or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_ROOTED)
			or NPC.IsStunned(hero) then return false end
		local reserve=vac and (Ability.GetManaCost(vac) or 0) or 0
		if wall_ready or sync then reserve=reserve+(Ability.GetManaCost(wall) or 0) end
		if NPC.GetMana(hero)-(Ability.GetManaCost(surge) or 0)<reserve then return false end
		local close=hb.future_hits(units,hx,hy,245,0.15)
		if near>close or (mirror and (near>=2 or important)) then
			return cast_ally(surge,hero,ctx,near)
		end
		return false
	end
	if not shell or not hb.ready_ok(hero,shell,ctx) then return chase() end
	local beh=hb.ab_beh(shell)
	local ground=hb.has_mod(hero,"modifier_item_dark_carnival_relic_ishkafels_kaleidoscope")
	if has(beh,B_POINT) and (ground or not has(beh,B_UNIT)) then
		local x,y,sc,hits=fight.best_circle(hx,hy,units,hb.radius(shell,260),hb.ab_range(hero,shell,700),0.25,ctx.focus,true)
		if x and (hits>=2 or sc>=2.0) then
			ctx.aim_log=string.format(" ground=%d at=%.0f,%.0f",hits,x,y)
			return hb.cast_pos(shell,x,y,ctx)
		end
	end
	if has(beh,B_UNIT) then
		local a,hits=shell_target(hero,ctx,shell,press)
		if a then return cast_ally(shell,a,ctx,hits) end
	end
	return chase()
end

hb.DISPATCH.dark_seer = hb.dark_seer
end
