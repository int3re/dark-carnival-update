return function(scope)
local hb, origin, fight, dist = scope.hb, scope.origin, scope.fight, scope.dist
local function value(ab,key,default)
	local n=scope.special(ab,{key})
	return n>0 and n or default
end

fight.hw_relic = fight.has_relic

local function skill(hero,name,allow)
	local id="hoodwink_"..name
	return hb.find_ab(hero,{id,id.."_dc"},allow)
end
local function impact(ab,d,speed)
	return (Ability.GetCastPoint(ab,false) or 0.2)+d/speed
end
local function live(u)
	return u.npc and u.visible~=false and not (u.decoy or u.immune or u.attack_only or u.prio_destroy)
		and (u.hp or 1)>0 and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc)
		and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
end
local function projected(u,delay)
	return u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay
end
local function tree(x,y,z,r)
	return #scope.use("assets.dc_nav").nearby_trees(Vector(x,y,z),r)>0
end

-- Keep only this cast's intended casualties. Re-evaluate misses, new arrivals and
-- unexpected healing instead of muting Acorn for the duration of a whole wave.
local function doomed(s,u,t)
	local w=s.net
	if not w or t>w.finish or not w.kills[u.npc] then return false end
	if t>w.at+0.28 then
		if not NPC.HasModifier(u.npc,"modifier_hoodwink_bushwhack_trap")
			and not NPC.HasModifier(u.npc,"modifier_hoodwink_bushwhack") then return false end
		-- A heal can leave more HP than the remaining damage ticks.
		local left=math.min(1,(w.finish-t+0.25)/(w.finish-w.at-0.12))
		if (u.hp or Entity.GetHealth(u.npc))>w.kills[u.npc]*left then return false end
	end
	local x,y=projected(u,math.max(0,w.at-t))
	return dist(w.x,w.y,x,y)<=w.r+30 and (u.hp or Entity.GetHealth(u.npc))<=w.kills[u.npc]
end

local function trap(hero,ctx,s,w,x,y,r,speed,t,planted)
	local hx,hy=origin(hero)
	local delay=impact(w,dist(hx,hy,x,y),speed)
	local duration=value(w,"debuff_duration",1.2+0.2*math.min(4,Ability.GetLevel(w)))
	local damage=value(w,"total_damage",90*math.min(4,Ability.GetLevel(w)))
	local kills,hits,lethal,important={},0,0,false
	for _,u in ipairs(ctx.units) do
		if live(u) and not doomed(s,u,t) then
			local px,py=projected(u,delay)
			if dist(px,py,x,y)<=r then
				hits=hits+1
				important=important or fight.elite(u)
				local dealt=hb.magic_hit(hero,u,damage)
				local regen=NPC.GetHealthRegen and NPC.GetHealthRegen(u.npc) or 0
				local threshold=dealt-math.ceil(math.max(0,regen)*(delay+duration))
				if (u.hp or Entity.GetHealth(u.npc))<=threshold then
					kills[u.npc],lethal=dealt,lethal+1
				end
			end
		end
	end
	if hits==0 or (hits==1 and not (important or planted or ctx.kiting)) then return false end
	local ok,cp,inst=hb.cast_pos(w,x,y,ctx)
	if ok then
		s.tree=nil
		s.net={x=x,y=y,r=r,at=t+delay,finish=t+delay+duration+0.12,kills=kills}
		ctx.aim_log=string.format(" W hits=%d lethal=%d dmg=%d eta=%.2f",hits,lethal,damage,delay)
	end
	return ok,cp,inst
end

-- Count neighbours at the first two impacts, not enemies on the entire screen.
-- A pair needs an actual edge, even if both fit inside one large targeting circle.
local function acorn(hero,ctx,s,q,w,wr,r,t,net)
	local hx,hy=origin(hero)
	local range=hb.ab_range(hero,q,750)
	local bounce=value(q,"bounce_range",525)
	local speed=value(q,"projectile_speed",2200)
	local interval=value(q,"bounce_delay",0.1)
	local limit=value(q,"bounce_count",4+Ability.GetLevel(q))
	local combo=w and NPC.GetMana(hero)>=(Ability.GetManaCost(q) or 0)+(Ability.GetManaCost(w) or 0)
	local pick,best,ox,oy,pairs_count
	-- Filter handles once. Pair evaluation below is pure arithmetic.
	local candidates={}
	for _,u in ipairs(ctx.units) do
		if dist(hx,hy,u.x,u.y)<=range+bounce+100 and live(u) and not doomed(s,u,t) then
			candidates[#candidates+1]=u
		end
	end
	for _,u in ipairs(candidates) do
		local d=dist(hx,hy,u.x,u.y)
		if d<=range then
			local delay=impact(q,d,speed)
			local x,y=projected(u,delay)
			local count,weight,sx,sy,group=0,0,x,y,1
			for _,v in ipairs(candidates) do
				if v.npc~=u.npc then
					local px,py=projected(v,delay+interval+dist(x,y,v.x,v.y)/speed)
					local gap=dist(x,y,px,py)
					if gap<=bounce then
						count=count+1
						weight=weight+math.min(4,v.weight or 1)+1-gap/bounce
						if gap<=r*1.6 then sx,sy,group=sx+px,sy+py,group+1 end
					end
				end
			end
			if count>=1 then
				local score=math.min(count,limit)*20+weight+math.min(4,u.weight or 1)-d/1000
				if not best or score>best then
					best,pick,pairs_count=score,u,count
					ox,oy=sx/group,sy/group
				end
			end
		end
	end
	if not pick then return false end
	local point=(net or combo) and dist(hx,hy,ox,oy)<=range and (not combo or dist(hx,hy,ox,oy)<=wr)
	local ok,cp,inst
	if point or not scope.has(hb.ab_beh(q),scope.B_UNIT) then
		if not point then ox,oy=pick.x,pick.y end
		ok,cp,inst=hb.cast_pos(q,ox,oy,ctx)
		if ok and combo then
			local at=t+impact(q,dist(hx,hy,ox,oy),speed)
			s.tree={x=ox,y=oy,at=at,expires=at+1.25}
		end
	else
		ok,cp,inst=hb.cast_tgt(q,pick.npc,ctx)
	end
	if ok then ctx.aim_log=string.format(" Q neighbours=%d tree=%s",pairs_count,tostring(point)) end
	return ok,cp,inst
end

local function scope_kill(hero,ctx,ss,u,range,speed,damage)
	if not fight.captain_prey(u) then return false end
	local hx,hy=origin(hero)
	local prep=(Ability.GetCastPoint(ss,false) or 0.2)+value(ss,"max_charge_time",3)
	local dx,dy,eta=hb.intercept(u,hx,hy,prep,speed,range)
	if not dx then return false end
	local before=hb.in_front(ctx,u,dx,dy,value(ss,"arrow_width",125),prep,speed,fight.elite)
	local mult=math.max(0,1-value(ss,"pierce_hero_damage_reduction_pct",15)/100)
	return hb.magic_finish(hero,u,damage*mult^before,eta)
end

local function shoot(hero,ctx,s,ss,t,lens)
	if not hb.can_channel(ctx,440) or ctx.hp<0.48 then return false end
	local hx,hy=origin(hero)
	local range=value(ss,"arrow_range",3000)
	local damage=value(ss,"max_damage",550+325*math.max(0,Ability.GetLevel(ss)-1))
	local speed=value(ss,"arrow_speed",2200)
	if ctx.captains_only then
		damage=hb.listed_damage(ss,{"max_damage"})
		if damage<=0 then return false end
	end
	local best,pick
	for _,u in ipairs(ctx.units) do
		if live(u) and not doomed(s,u,t) and dist(hx,hy,u.x,u.y)<=range then
			local execute=lens and scope_kill(hero,ctx,ss,u,range,speed,damage)
			if execute or (not ctx.captains_only and (u.big or u.hero) and scope.precious_ok(ctx)) then
				local score=(execute and 100 or 0)+(u.weight or 1)-dist(hx,hy,u.x,u.y)/range
				if not best or score>best then best,pick=score,u end
			end
		end
	end
	local x,y
	if pick then
		x,y=projected(pick,math.min(1,0.35+dist(hx,hy,pick.x,pick.y)/speed))
	elseif not lens and #ctx.units>=4 and scope.precious_ok(ctx) then
		local survivors={}
		for _,u in ipairs(ctx.units) do
			if live(u) and not doomed(s,u,t) then survivors[#survivors+1]=u end
		end
		local ax,ay,_,hits=fight.best_line(hx,hy,survivors,value(ss,"arrow_width",125)*1.8,range,speed,0.9,ctx.focus)
		if hits>=4 then x,y=ax,ay end
	end
	if not x then return false end
	local ok,cp,inst=hb.cast_pos(ss,x,y,ctx)
	if ok then
		local d=math.max(1,dist(hx,hy,x,y))
		local charge=value(ss,"max_charge_time",3)
		local start=t+(cp or 0)
		s.released=nil
		s.shot={at=t,tag=ctx.tag,captains_only=ctx.captains_only,pack=not pick,target=pick and pick.npc,expires=start+value(ss,"misfire_time",5)+0.4,
			start=start,charge=charge,full=start+charge,speed=speed,range=range,width=value(ss,"arrow_width",125),
			damage=damage,base=value(ss,"base_power",0.2),pierce=1-value(ss,"pierce_hero_damage_reduction_pct",15)/100,
			dx=(x-hx)/d,dy=(y-hy)/d,turns=0,push=ctx.push==true}
	end
	return ok,cp,inst
end

function fight.finish_hoodwink(hero,ctx,ss)
	local t=GameRules.GetGameTime()
	if not hb.hw or hb.hw.hero~=hero or hb.hw.t>t then hb.hw={hero=hero} end
	hb.hw.t=t
	return shoot(hero,ctx,hb.hw,ss,t,true)
end

function fight.release_manual_aim(tag)
	local s=hb.hw
	if s and s.shot and s.shot.tag==tag then s.shot=nil end
	if hb.sniper_aim and hb.sniper_aim.tag==tag then hb.sniper_aim=nil end
end

function hb.hoodwink(hero,ctx,allow)
	local t=GameRules.GetGameTime()
	local s=hb.hw
	if not s or s.hero~=hero or s.t>t then s={hero=hero} hb.hw=s end
	s.t=t
	local hx,hy=origin(hero)
	local units=ctx.units
	local calt=fight.hw_relic(hero,"conifer_caltrops")
	local scurry=skill(hero,"scurry",allow)
	local running=NPC.HasModifier(hero,"modifier_hoodwink_scurry_active")
	local can_run=scurry and not running and not ctx.charging and hb.ready_ok(hero,scurry,ctx)
		and not ctx.no_dash and not ctx.exit_rush and not NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_ROOTED)
	if can_run and (ctx.kiting or ctx.trapped or ctx.hp<0.55) and hb.enemies_in(units,hx,hy,650)>0 then
		return hb.cast_nt(scurry,ctx)
	end
	if ctx.dodge_only or ctx.dodge_pending then return false end

	local net=fight.hw_relic(hero,"bandits_net")
	local w=skill(hero,"bushwhack",allow)
	local q=skill(hero,"acorn_shot",allow)
	local w_ready=w and hb.ready_ok(hero,w,ctx)
	local wr=w_ready and hb.ab_range(hero,w,1000)
	local radius=w_ready and value(w,"trap_radius",275) or 275
	local speed=w_ready and value(w,"projectile_speed",1200)
	local a=s.tree
	if a and t>a.expires then s.tree=nil a=nil end
	if w_ready then
		local z=Entity.GetAbsOrigin(hero).z
		if a and t>=a.at and dist(hx,hy,a.x,a.y)<=wr
			and (net or tree(a.x,a.y,z,radius) or (not (TempTrees and TempTrees.InRadius) and t>=a.at+0.08)) then
			local ok,cp,inst=trap(hero,ctx,s,w,a.x,a.y,radius,speed,t,true)
			if ok then return ok,cp,inst end
		end
		if not a or t>a.at+0.2 then
			local delay=impact(w,math.min(wr,550),speed)
			local x,y,_,n=fight.best_circle(hx,hy,units,radius,wr,delay,ctx.focus,true)
			if x and n>=1 then
				-- Shift the aim towards an off-centre tree only when the group
				-- still fits in the net. Keep tree queries bounded on large waves.
				local anchor=net or tree(x,y,z,radius)
				if not anchor and n>=2 then
					for i=1,math.min(6,#units) do
						local px,py=projected(units[i],delay)
						local gap=dist(x,y,px,py)
						if gap>30 and gap<=radius and dist(hx,hy,px,py)<=wr
							and hb.future_hits(units,px,py,radius,delay)>=n and tree(px,py,z,radius) then
							x,y,anchor=px,py,true
							break
						end
					end
				end
				if anchor then
					local ok,cp,inst=trap(hero,ctx,s,w,x,y,radius,speed,t,false)
					if ok then return ok,cp,inst end
				end
			end
		end
	end
	if s.net and t>s.net.finish then s.net=nil end
	local targets,near=0,0
	for _,u in ipairs(units) do
		if live(u) and not doomed(s,u,t) then
			targets=targets+1
			if dist(hx,hy,u.x,u.y)<=500 then near=near+1 end
		end
	end
	if targets==0 then return false end
	if can_run and calt and near>0 and q and Ability.GetLevel(q)>0 and not a then
		return hb.cast_nt(scurry,ctx)
	end
	if a and w_ready and t<=a.at+0.2 then return false end
	local ss=not ctx.charging and skill(hero,"sharpshooter",allow)
	local lens=ss and fight.hw_relic(hero,"squirrel_scope")
	local can_shoot=ss and hb.ready_ok(hero,ss,ctx) and not ctx.exit_rush and not (running and calt)
	if can_shoot and lens then
		local ok,cp,inst=shoot(hero,ctx,s,ss,t,true)
		if ok then return ok,cp,inst end
	end
	local boom=skill(hero,"hunters_boomerang",allow)
	if boom and hb.ready_ok(hero,boom,ctx) and not (calt and running) then
		local rng=hb.ab_range(hero,boom,1100)
		local x,y,sc,hits=fight.best_line(hx,hy,units,value(boom,"radius",150),rng,value(boom,"speed",900),0.2,ctx.focus)
		if x and (hits>=2 or sc>=2.2 or ctx.big) then return hb.cast_pos(boom,x,y,ctx) end
	end
	if targets>=2 and q and hb.ready_ok(hero,q,ctx) and not (a and w_ready) then
		local ok,cp,inst=acorn(hero,ctx,s,q,w_ready and w,wr,radius,t,net)
		if ok then return ok,cp,inst end
	end
	if ctx.charging then return false end
	if can_run and not calt and hb.enemies_in(units,hx,hy,350)>0 then return hb.cast_nt(scurry,ctx) end
	local dec=skill(hero,"decoy",allow)
	if dec and hb.ready_ok(hero,dec,ctx) and (ctx.kiting or near>=2) then return hb.cast_nt(dec,ctx) end
	if can_shoot and not lens then return shoot(hero,ctx,s,ss,t,false) end
	return false
end

-- Recompute the intercept from the actual position every few frames. Only
-- steer the shot we started, while the release button is visible.
local function aim(hero,pos,shot,units,t)
	local best,pick,x,y
	local remaining=math.min(0.55,math.max(0,shot.full-t))
	for _,u in ipairs(units) do
		if live(u) and not doomed(hb.hw,u,t) and (not shot.captains_only or (u.npc==shot.target and fight.captain_prey(u))) then
			local px,py=u.x,u.y
			for i=1,2 do
				px,py=projected(u,remaining+dist(pos.x,pos.y,px,py)/shot.speed)
			end
			local d=dist(pos.x,pos.y,px,py)
			if d>10 and d<=shot.range then
				local dx,dy=(px-pos.x)/d,(py-pos.y)/d
				local dot=dx*shot.dx+dy*shot.dy
				local score=(u.npc==shot.target and 10 or 0)+(fight.elite(u) and 5 or 0)+dot*3-d/shot.range
				if not best or score>best then
					best,pick,x,y=score,u,px,py
				end
			end
		end
	end
	-- Keep the original line through the pack instead of following a
	-- single creep peeling off it. Limit the second pass to this cone.
	if shot.pack and pick then
		local candidates={}
		for _,u in ipairs(units) do
			if live(u) and not doomed(hb.hw,u,t) then
				local ax,ay=u.x-pos.x,u.y-pos.y
				if ax*shot.dx+ay*shot.dy>0 and math.abs(ax*shot.dy-ay*shot.dx)<shot.width*3 then
					candidates[#candidates+1]=u
				end
			end
		end
		if #candidates>=2 then
			local ax,ay,_,count=fight.best_line(pos.x,pos.y,candidates,shot.width*1.8,shot.range,shot.speed,remaining)
			if ax and count>=2 then
				x,y=ax,ay
				local nearest=math.huge
				for _,u in ipairs(candidates) do
					local px,py=projected(u,math.min(1.2,remaining+dist(pos.x,pos.y,u.x,u.y)/shot.speed))
					local gap=dist(x,y,px,py)
					if gap<nearest then pick,nearest=u,gap end
				end
			end
		end
	end
	if not pick then return end
	local d=dist(pos.x,pos.y,x,y)
	local dx,dy=(x-pos.x)/d,(y-pos.y)/d
	local changed=shot.target~=pick.npc
	shot.target=pick.npc
	local cross=math.abs(shot.dx*dy-shot.dy*dx)
	if not changed and shot.dx*dx+shot.dy*dy>0 and cross*d<math.min(30,shot.width*0.18)
		and not shot.restore then return end
	local player=Players.GetLocal()
	if player and Player.PrepareUnitOrders(player,Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,
		Vector(x,y,pos.z),nil,Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY,hero,
		false,false,shot.push,true,shot.tag)~=false then
		shot.dx,shot.dy,shot.restore=dx,dy,nil
		shot.turns=shot.turns+1
	end
end

-- Check the actual firing axis, not the last move order: turning takes time.
-- Creeps take half damage. Each earlier captain reduces the next hit.
local function enough(hero,pos,shot,units,t)
	if not shot.target or t-shot.start<0.10 then return false end
	local rot=Entity.GetRotation(hero)
	local f=rot and rot:GetForward()
	if not f then return false end
	local len=math.sqrt(f.x*f.x+f.y*f.y)
	if len<0.01 then return false end
	local dx,dy=f.x/len,f.y/len
	local hits={}
	for _,u in ipairs(units) do
		if live(u) and not doomed(hb.hw,u,t) then
			local px,py=u.x-pos.x,u.y-pos.y
			local along=px*dx+py*dy
			local flight=math.max(0,along)/shot.speed+0.05
			px,py=px+(u.vx or 0)*flight,py+(u.vy or 0)*flight
			along=px*dx+py*dy
			if along>0 and along<=shot.range and math.abs(px*dy-py*dx)<=shot.width-10 then
				hits[#hits+1]={u=u,d=along,flight=flight}
			end
		end
	end
	table.sort(hits,function(a,b) return a.d<b.d end)
	local power=math.max(shot.base,math.min(1,(t-shot.start)/shot.charge))
	local raw=shot.damage*power
	local found,all,important=false,true,false
	for _,hit in ipairs(hits) do
		local u=hit.u
		local cap=fight.captain(u)
		local major=cap or u.hero or u.big
		local regen=NPC.GetHealthRegen and NPC.GetHealthRegen(u.npc) or 0
		local hp=math.max(u.hp or 0,Entity.GetHealth(u.npc))+math.max(0,regen)*hit.flight
		local lethal=hb.magic_hit(hero,u,raw*(major and 1 or 0.5))>=math.ceil(hp+hb.barriers(u.npc))
		if u.npc==shot.target then
			found=lethal
			important=major
		end
		all=all and lethal
		if cap then raw=raw*shot.pierce end
	end
	return found and (important or all)
end

function hb.hoodwink_release(hero,pos,t,tag,push,in_hazard,hp,reason)
	local rel=skill(hero,"sharpshooter_release")
	if not hb.valid_ab(rel) or Ability.IsHidden(rel) or not scope.ready(hero,rel) then return false end
	if not reason and not in_hazard and hp>=0.34 and #fight.enemies(hero,pos,340)==0 then return false end
	if Ability.CastNoTarget(rel,false,push==true,true,tag or "dc_chan")==false then return false end
	scope.mark(rel)
	hb.chan_stop_t=t
	local s=hb.hw
	local shot=s and s.hero==hero and s.shot
	if shot then
		s.shot=nil
		s.released={tag=shot.tag,t=t}
		scope.log(string.format("HW release=%s elapsed=%.2f max=%.2f turns=%d",
			reason or "danger",t-shot.start,shot.charge,shot.turns))
	end
	return true
end

-- A move order steers the crossbow until the release is acknowledged.
-- If the release button is not available, stop the cast instead.
function fight.hw_evade(hero,t,tag)
	local s=hb.hw
	if not s or s.hero~=hero then return false end
	local shot,release=s.shot,s.released
	local active=shot and shot.tag==tag and t>=shot.at and t<=shot.expires
	local pending=release and release.tag==tag and t>=release.t and t-release.t<0.6
	if not active and not pending then return false end
	local winding=NPC.HasModifier(hero,"modifier_hoodwink_sharpshooter_windup")
	local rel=skill(hero,"sharpshooter_release")
	local visible=hb.valid_ab(rel) and not Ability.IsHidden(rel)
	if pending and not active then
		if not winding and not visible then s.released=nil return false end
		if t-release.t<0.11 then return true end
	end
	if active and hb.hoodwink_release(hero,Entity.GetAbsOrigin(hero),t,tag,false,true,0,"dodge") then return true end
	if not (winding or visible or (active and t<shot.start+0.12)) then s.shot=nil return false end
	local player=Players.GetLocal()
	if player and Player.PrepareUnitOrders(player,Enum.UnitOrder.DOTA_UNIT_ORDER_STOP,nil,Vector(0,0,0),nil,
		Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY,hero,false,false,false,true,tag)~=false then
		s.shot,s.released=nil,nil
		scope.log("HW stop for dodge")
		return true
	end
	return false
end

function fight.hw_charge(hero,t,tag,allow,danger)
	local s=hb.hw
	local shot=s and s.shot
	if not shot or s.hero~=hero or shot.tag~=tag then return false end
	if t<shot.at or t>shot.expires or not Entity.IsAlive(hero) then s.shot=nil return false end
	local rel=skill(hero,"sharpshooter_release")
	if not hb.valid_ab(rel) or Ability.IsHidden(rel) then
		if shot.seen or t>shot.at+0.65 then s.shot=nil return false end
		return true
	end
	if not shot.seen then
		shot.seen=true
		local m=NPC.GetModifier(hero,"modifier_hoodwink_sharpshooter_windup")
		local born=m and Modifier.GetCreationTime(m)
		if born and born>=shot.at-0.05 and born<=t then
			shot.start,shot.full=born,born+shot.charge
		end
	end
	-- Full charge bypasses aim throttling and the secondary spell lock.
	local pos=Entity.GetAbsOrigin(hero)
	if t>=shot.full then
		hb.hoodwink_release(hero,pos,t,tag,shot.push,false,1,"full")
		return true
	end
	if t<(shot.poll or 0) then return true end
	shot.poll=t+0.075
	local hp=Entity.GetHealth(hero)/math.max(1,Entity.GetMaxHealth(hero))
	local unsafe=danger and (danger(pos.x,pos.y) or 0)>0
	if hb.hoodwink_release(hero,pos,t,tag,shot.push,unsafe,hp) then return true end
	if unsafe or hp<0.34 or t<(shot.next_cast or 0) or NPC.IsStunned(hero)
		or NPC.HasState(hero,scope.SILENCED) then return true end
	local units=fight.enemies(hero,pos,shot.range+100)
	aim(hero,pos,shot,units,t)
	if enough(hero,pos,shot,units,t) then
		hb.hoodwink_release(hero,pos,t,tag,shot.push,false,1,"lethal")
		return true
	end
	if shot.captains_only or shot.full-t<0.45 then return true end
	local close={}
	for _,u in ipairs(units) do
		if dist(pos.x,pos.y,u.x,u.y)<=1350 then close[#close+1]=u end
	end
	if #close>0 then
		local ctx=fight.engagement(hero,close,shot.target,tag)
		ctx.charging,ctx.push,ctx.max_cast_point=true,shot.push,shot.full-t-0.2
		local ok,cp=hb.hoodwink(hero,ctx,allow)
		if ok then
			shot.next_cast=t+(cp or 0.2)+0.08
			shot.restore=true
			scope.log("HW during R",ctx.cast_name,ctx.aim_log or "")
		end
	end
	return true
end

hb.DISPATCH.hoodwink = hb.hoodwink
end
