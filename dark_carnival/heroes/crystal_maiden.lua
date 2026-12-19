return function(scope)
local hb, origin, has, B_UNIT = scope.hb, scope.origin, scope.has, scope.B_UNIT
local fight, precious_ok, MAGIC_IMMUNE, B_POINT = scope.fight, scope.precious_ok, scope.MAGIC_IMMUNE, scope.B_POINT
local dist = scope.dist

local function value(ab, keys, fallback)
	local n = scope.special(ab, keys)
	return n > 0 and n or fallback
end

-- Compare self and teammates together. Prefer an ally who cannot afford a
-- learned spell, then compare relative and absolute missing mana.
function fight.cm_mana(hero, ctx, allow_fn)
	local aura = hb.find_ab(hero, {"crystal_maiden_brilliance_aura_dc"}, allow_fn)
	if not aura or not hb.ready_ok(hero, aura, ctx) or not has(hb.ab_beh(aura), B_UNIT) then return false end
	local amount = value(aura, {"mana_amount"}, 150)
	local range = hb.ab_range(hero, aura, 800)
	local hx, hy = origin(hero)
	local team, best, score = Entity.GetTeamNum(hero), nil, -1
	local function consider(u)
		if not Entity.IsAlive(u) or Entity.IsDormant(u) or Entity.GetTeamNum(u) ~= team or (NPC.IsIllusion(u) or fight.is_double(u))
			or NPC.HasState(u, Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then return end
		local x,y = origin(u)
		if dist(hx,hy,x,y) > range then return end
		local cap, mana = NPC.GetMaxMana(u) or 0, NPC.GetMana(u) or 0
		if cap <= 0 or mana >= cap or hb.has_mod(u,"modifier_crystal_maiden_brilliance_aura_dc_active")
			or hb.has_mod(u,"modifier_crystal_maiden_brilliance_aura_active") then return end
		local deficit = (cap - mana) / cap
		local rank = deficit * 100 + 20*math.min(1,(cap-mana)/amount)
		for slot = 0, 5 do
			local ab = NPC.GetAbilityByIndex(u, slot)
			if ab and Ability.GetLevel(ab) > 0 and not Ability.IsHidden(ab)
				and (Ability.GetCooldown(ab) or 0)<=1 and (Ability.GetManaCost(ab) or 0)>mana
				and (Ability.GetManaCost(ab) or 0)<=math.min(cap,mana+amount) then
				rank = rank + 32
				break
			end
		end
		if u ~= hero then rank = rank + 4 end
		if rank > score then score, best = rank, u end
	end
	consider(hero)
	if not fight.brawl then
		for _,u in ipairs(fight.heroes()) do if u ~= hero then consider(u) end end
	end
	if best then
		local mp=(NPC.GetMaxMana(best) or 0)-(NPC.GetMana(best) or 0)
		ctx.aim_log=string.format(" mana=%s missing=%d gain<=%d",(NPC.GetUnitName(best) or "?"):gsub("^npc_dota_hero_",""),
			math.floor(mp),math.floor(math.min(mp,amount)))
		return hb.cast_tgt(aura,best,ctx)
	end
	return false
end

-- Frostbite travels to a unit. Project each intervening creep to the time
-- the shard reaches it. Prefer fresh freezes, then the longest useful line.
local function frost_line(hero, ctx, ab)
	local hx,hy = origin(hero)
	local range = hb.ab_range(hero, ab, 600)
	local width = value(ab, {"projectile_width","projectile_radius","shard_width","width"}, 130)
	local speed = value(ab, {"projectile_speed","shard_speed","speed"}, 1700)
	local delay = Ability.GetCastPoint(ab, false) or 0
	local point = has(hb.ab_beh(ab), B_POINT) and not has(hb.ab_beh(ab), B_UNIT)
	local targets = {}
	for _,u in ipairs(ctx.units) do
		if u.visible ~= false and not u.decoy and not u.attack_only and u.npc and Entity.IsAlive(u.npc)
			and not NPC.HasState(u.npc, MAGIC_IMMUNE) then
			local d = dist(hx,hy,u.x,u.y)
			if d <= range + width then
				local lead = delay + d/speed
				local frozen = hb.has_mod(u.npc,"modifier_crystal_maiden_frostbite")
					or hb.has_mod(u.npc,"modifier_crystal_maiden_frostbite_dc")
				targets[#targets+1] = {u=u,d=d,x=u.x-hx+(u.vx or 0)*lead,y=u.y-hy+(u.vy or 0)*lead,
					width=width+(u.hull or 0)*0.5,fresh=not frozen}
			end
		end
	end
	local best, best_score
	for _,a in ipairs(targets) do
		local len = math.sqrt(a.x*a.x + a.y*a.y)
		if len > 0 and (point or a.d <= range) then
			local dx,dy = a.x/len,a.y/len
			local reach = point and range or len
			local hits,important = 0,0
			for _,b in ipairs(targets) do
				local along = b.x*dx + b.y*dy
				if b.fresh and along >= 0 and along <= reach + b.width*0.5
					and math.abs(b.x*dy - b.y*dx) <= b.width then
					hits = hits+1
					if b.u.big or b.u.hero then important = important+1 end
				end
			end
			local score = hits*100 + math.min(2,important)*25 + math.min(a.d/range,1)*18
			if hits > 0 and (not best_score or score > best_score) then
				best_score, best = score, {target=a.u.npc,x=hx+dx*reach,y=hy+dy*reach,hits=hits,important=important}
			end
		end
	end
	return best,point
end

local function field_plan(hero, ctx, ff,cycle)
	local hx,hy = origin(hero)
	local arctic = has(hb.ab_beh(ff),B_POINT) or fight.has_relic(hero,"arctic_coat")
	local protected = NPC.HasState(hero,MAGIC_IMMUNE) or hb.has_mod(hero,"modifier_item_glimmer_cape_fade")
		or hb.has_mod(hero,"modifier_item_crimson_guard_extra")
	if ctx.dodge_pending or ctx.dodge_only or ctx.exit_rush or (ctx.kiting and not protected and not cycle and (arctic or not fight.has_scepter(hero)))
		or (not protected and ctx.hp < (arctic and 0.42 or 0.50))
		or (ctx.danger_fn and (ctx.danger_fn(hx,hy) or 0) > 0) then return end
	local radius = value(ff,{"field_radius","radius","freezing_field_radius"},810)
	local range = arctic and hb.ab_range(hero,ff,800) or 0
	local boss
	for _,u in ipairs(ctx.units) do
		if (u.big or u.hero) and not u.attack_only and not u.decoy and u.visible ~= false
			and dist(hx,hy,u.x,u.y) < range+radius-60 and (not boss or (u.weight or 1) > (boss.weight or 1)) then boss=u end
	end
	local delay = (Ability.GetCastPoint(ff,false) or 0)+0.25
	local x,y,_,hits = fight.best_circle(hx,hy,ctx.units,radius-45,range,delay,boss,true)
	if not x then return end
	if boss then
		local bx,by = boss.x+(boss.vx or 0)*delay,boss.y+(boss.vy or 0)*delay
		if dist(x,y,bx,by)>radius-45 then
			local scale = math.min(1,range/math.max(1,dist(hx,hy,bx,by)))
			x,y = hx+(bx-hx)*scale,hy+(by-hy)*scale
			if dist(x,y,bx,by)>radius-45 then return end
		end
	elseif hits < (cycle and 3 or (ctx.formation and 6 or 4)) then return end
	return {x=x,y=y,radius=radius,hits=hits,arctic=arctic,speed=value(ff,{"center_move_speed","field_move_speed","move_speed","movement_speed"},400)}
end

function fight.cm_clone_pending(t)
	if hb.cm_clone and (t>hb.cm_clone.expires or t<hb.cm_clone.at-1) then hb.cm_clone=nil end
	return hb.cm_clone~=nil
end

function fight.cm_field_pending(t)
	local f=hb.cm_field
	return f and not f.confirmed and not f.stopping and t>=f.started and t<(f.await or 0)
end

function fight.cm_clear_field(t,interrupted)
	local f=hb.cm_field
	if not f then return end
	if t<f.started or interrupted or (not fight.cm_field_pending(t) and t>f.next_scan+0.25) then hb.cm_field=nil end
end

function fight.cm_field_active(hero)
	return NPC.HasModifier(hero,"modifier_crystal_maiden_freezing_field")
		or NPC.HasModifier(hero,"modifier_crystal_maiden_freezing_field_dc")
		or (NPC.IsChannellingAbility(hero) and hb.cm_field ~= nil
			and GameRules.GetGameTime()-hb.cm_field.started < 11)
end

-- When Arctic Coat redirects MOVE into steering, even Scepter cannot move the
-- caster. Keep movement locks separate from permission to fire/cast.
function fight.cm_field_steers(hero)
	return (hb.cm_field and hb.cm_field.arctic==true) or fight.has_relic(hero,"arctic_coat")
end

function fight.cm_field_locks(hero)
	return fight.cm_field_active(hero) and (not fight.has_scepter(hero) or fight.cm_field_steers(hero))
end

function fight.cm_field_mode(hero)
	if not fight.cm_field_active(hero) then return false,false end
	return fight.has_scepter(hero),fight.cm_field_steers(hero)
end

function fight.cm_field_actions(hero,t)
	local f=hb.cm_field
	return fight.has_scepter(hero) and fight.cm_field_active(hero)
		and not (f and (f.stopping or (f.steered_at and t-f.steered_at<0.042)))
end

function fight.cm_cancel(hero,tag,push)
	if not fight.cm_field_locks(hero) then return false end
	local t = GameRules.GetGameTime()
	if t >= hb.chan_stop_t and t-hb.chan_stop_t < 0.12 then return true end
	local stop = NPC.GetAbility(hero,"crystal_maiden_freezing_field_stop_dc")
		or NPC.GetAbility(hero,"crystal_maiden_freezing_field_stop")
	local sent = false
	if hb.valid_ab(stop) and scope.ready(hero,stop) then
		sent = Ability.CastNoTarget(stop,false,push==true,true,tag or "dc_chan") ~= false
		if sent then scope.mark(stop) end
	end
	if not sent then
		local player = Players.GetLocal()
		if not player then return false end
		sent = Player.PrepareUnitOrders(player,Enum.UnitOrder.DOTA_UNIT_ORDER_STOP,nil,Vector(0,0,0),nil,
			Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY,hero,false,false,push==true,true,tag or "dc_chan") ~= false
	end
	if sent then
		hb.chan_stop_t = t
		if hb.cm_field then hb.cm_field.stopping=true end
	end
	return sent
end

-- MOVE commands steer Arctic Coat instead of moving CM. Track the last
-- commanded segment at the souvenir speed, with a small lead for latency.
function hb.cm_channel(hero,pos,t,tag,push,danger,low)
	if not fight.cm_field_active(hero) then return false end
	local f = hb.cm_field
	if f then f.confirmed=true end
	-- A mobile caster can cast, attack, push or hop to safety. Let the
	-- dodger decide when all safe alternatives have actually been exhausted.
	if (f and f.stopping) or ((danger or low) and not fight.has_scepter(hero)) then return fight.cm_cancel(hero,tag,push) end
	if not f then return false end
	if t < f.started or t-f.started > 12 then hb.cm_field=nil return false end
	if t < f.next_scan then return false end
	f.next_scan=t+0.12
	local units = fight.enemies(hero,pos,f.arctic and 2400 or f.radius+120)
	if #units==0 then
		f.empty=f.empty or t
		if t-f.empty>0.55 and not fight.has_scepter(hero) then return fight.cm_cancel(hero,tag,push) end
		return false
	end
	f.empty=nil
	if not f.arctic or (f.hold and t<f.hold) then return false end
	if f.driven_at and t-f.driven_at<0.42 and fight.cm_riding(hero) then return false end
	local dt=math.max(0,t-f.updated)
	f.updated=t
	if f.tx then
		local fraction=math.min(1,dt*f.speed/math.max(1,dist(f.x,f.y,f.tx,f.ty)))
		f.x,f.y=f.x+(f.tx-f.x)*fraction,f.y+(f.ty-f.y)*fraction
	end
	local x,y,_,hits=fight.best_circle(f.x,f.y,units,f.radius-55,math.min(1200,f.speed*2.5),0.38, nil,true)
	if not x then return false end
	local boss
	for _,u in ipairs(units) do
		if (u.big or u.hero) and not u.decoy and not u.attack_only and u.visible~=false
			and (not boss or (u.weight or 1)>(boss.weight or 1)) then boss=u end
	end
	if boss then
		local lead=math.min(0.9,0.18+dist(f.x,f.y,boss.x,boss.y)/f.speed)
		local bx,by=boss.x+(boss.vx or 0)*lead,boss.y+(boss.vy or 0)*lead
		if dist(x,y,bx,by)>f.radius*0.68 then x,y=bx,by end
	elseif hb.future_hits(units,f.x,f.y,f.radius-75,0.38)>=hits then
		return false
	end
	local d=dist(f.x,f.y,x,y)
	if d<65 then return false end
	local scale=math.min(1,f.speed*0.30/d)
	local tx,ty=f.x+(x-f.x)*scale,f.y+(y-f.y)*scale
	if f.tx and dist(tx,ty,f.tx,f.ty)<30 then return false end
	local player=Players.GetLocal()
	if player and Player.PrepareUnitOrders(player,Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,
		Vector(tx,ty,pos.z),nil,Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY,hero,
		false,false,push==true,true,tag or "dc_chan")~=false then
		f.tx,f.ty,f.steered_at=tx,ty,t
	end
	return false
end

-- Crystal Clone lands in the chosen direction. Reserve Nova's mana and
-- remember where the statue was left, not where the hero finishes the hop.
-- A successful API call is not proof of movement. Observe the first frame after landing.
local function watch_clone(hero,ab,p,dest,delay,defensive)
	hb.cm_observe={owner=Entity.GetIndex(hero),name=Ability.GetName(ab),x=p.x,y=p.y,tx=dest.x,ty=dest.y,
		at=GameRules.GetGameTime()+delay,defensive=defensive}
end

-- Frosty Locket is global. Observe allies even between local engagements.
local function watch_team(hero,t)
	return hb.observe_team(hero,t,"cm_team")
end

function fight.cm_rescue(hero,ctx,allow_fn)
	if ctx.exit_rush or ctx.dodge_only or ctx.dodge_pending or hb.cm_clone or not fight.has_relic(hero,"frosty_locket") then return false end
	local nova=hb.find_ab(hero,{"crystal_maiden_crystal_nova_dc","crystal_maiden_crystal_nova"},allow_fn)
	if not nova or not hb.ready_ok(hero,nova,ctx) then return false end
	local t=GameRules.GetGameTime()
	local rows=watch_team(hero,t)
	local radius=value(nova,{"nova_radius","radius","aoe"},425)
	local lead=math.min(0.65,(Ability.GetCastPoint(nova,false) or 0.3)+0.05)
	local allies,threats,seen={},{},{}
	local function threat(u)
		if u.npc and u.visible~=false and not (u.attack_only or u.decoy or seen[u.npc]) and (u.hp or 1)>0
			and Entity.IsAlive(u.npc) and #threats<48 then
			seen[u.npc]=true
			threats[#threats+1]={x=u.x+(u.vx or 0)*lead,y=u.y+(u.vy or 0)*lead}
		end
	end
	local hx,hy=origin(hero)
	for _,a in pairs(rows) do
		local hp=a.hp/a.cap
		local damage=(a.hit and t-a.hit<=0.72) and a.damage or 0
		if (hp<0.68 or (hp<0.89 and damage>=0.075)) and (not a.shield or t-a.shield>2.25)
			and Entity.IsAlive(a.unit) and not Entity.IsDormant(a.unit)
			and not hb.has_mod(a.unit,"modifier_crystal_maiden_glacial_guard")
			and not hb.has_mod(a.unit,"modifier_crystal_maiden_glacial_guard_barrier")
			and not hb.has_mod(a.unit,"modifier_crystal_maiden_glacial_guard_dc_barrier") then
			local x,y=a.x+a.vx*lead,a.y+a.vy*lead
			local urgent=hp<0.30 or (damage>0 and hp-damage*1.35<0.45) or damage>=0.16
			allies[#allies+1]={x=x,y=y,obs=a,hp=hp,damage=damage,urgent=urgent}
		end
	end
	if #allies==0 then return false end
	for _,u in ipairs(ctx.units or {}) do threat(u) end
	for _,a in ipairs(allies) do
		if #threats==0 or dist(hx,hy,a.x,a.y)>750 then
			for _,u in ipairs(fight.enemies(hero,Vector(a.x,a.y,0),radius*2.15)) do threat(u) end
		end
	end
	local best
	local function test(x,y)
		local urgent,score,n,hits=false,0,0,0
		for _,a in ipairs(allies) do
			local d2=(x-a.x)^2+(y-a.y)^2
			if d2<=(radius-25)^2 then
				n=n+1
				urgent=urgent or a.urgent
				score=score+2.6*(1-a.hp)+a.damage*8+(a.urgent and 8 or 0)-0.25*d2/radius^2
			end
		end
		if n==0 then return end
		for _,u in ipairs(threats) do
			if (x-u.x)^2+(y-u.y)^2<=radius^2 then hits=hits+1 end
		end
		if not urgent and hits==0 then return end
		if not urgent and hits<2 and n<2 and #(ctx.units or {})>=3 then return end
		score=score+math.min(hits,6)*0.82
		if not best or score>best.score then best={x=x,y=y,score=score,n=n,hits=hits,urgent=urgent} end
	end
	for i,a in ipairs(allies) do
		test(a.x,a.y)
		for j=i+1,#allies do local b=allies[j]; test((a.x+b.x)/2,(a.y+b.y)/2) end
		for _,u in ipairs(threats) do
			if (a.x-u.x)^2+(a.y-u.y)^2<(2*radius-55)^2 then
				test((a.x+u.x)/2,(a.y+u.y)/2)
			end
		end
	end
	if not best then return false end
	ctx.aim_log=string.format(" locket=%d enemies=%d urgent=%d",best.n,best.hits,best.urgent and 1 or 0)
	local ok,cp,inst=hb.cast_pos(nova,best.x,best.y,ctx)
	if ok then
		for _,a in ipairs(allies) do
			if (a.x-best.x)^2+(a.y-best.y)^2<=(radius-25)^2 then a.obs.shield=t end
		end
	end
	return ok,cp,inst
end

function fight.cm_observe(hero,t)
	if fight.has_relic(hero,"frosty_locket") then watch_team(hero,t) else hb.cm_team=nil end
	local job=hb.cm_observe
	if not job then return end
	if t<job.at-1 or t>job.at+1 or job.owner~=Entity.GetIndex(hero) or not Entity.IsAlive(hero) then
		hb.cm_observe,hb.cm_clone=nil,nil
		return
	end
	if t<job.at then return end
	local ab=NPC.GetAbility(hero,job.name)
	local cd=ab and (Ability.GetCooldown(ab) or 0)>0
	local x,y=origin(hero)
	local moved=dist(x,y,job.x,job.y)
	local err=dist(x,y,job.tx,job.ty)
	if not cd and moved<125 and t-job.at<0.16 then return end
	hb.cm_observe=nil
	if not cd and moved<125 then hb.cm_clone=nil end
	if Log and Log.Write then
		Log.Write(string.format("[DC-CM] Clone %s t=%.2f cooldown=%d moved=%.0f offset=%.0f",
			job.exit and "exit" or job.defensive and "dodge" or "combo",t,cd and 1 or 0,moved,err))
	end
end

-- Keep the shard for the exit if another offensive combo would spend
-- its cooldown. Saves and the separate dodger path can still use it.
function fight.cm_reserve_shard(ctx,shard)
	if not ctx.cm_gate_left or ctx.trapped or ctx.breakout or ctx.exit_rush or ctx.hp<0.68 then return false end
	local cd=Ability.GetCooldownLength and Ability.GetCooldownLength(shard) or 0
	if not cd or cd<=0 then cd=12 end
	return ctx.cm_gate_left<=cd+0.20
end

local function clone_start(hero,ctx,allow_fn)
	if ctx.no_dash or ctx.dodge_only or ctx.dodge_pending or hb.cm_clone then return false end
	local shard=hb.find_ab(hero,{"crystal_maiden_crystal_clone","crystal_maiden_crystal_clone_dc"},allow_fn)
	if not shard or not hb.ready_ok(hero,shard,ctx) or fight.cm_reserve_shard(ctx,shard) then return false end
	local q=hb.find_ab(hero,{"crystal_maiden_crystal_nova_dc","crystal_maiden_crystal_nova"},allow_fn)
	if not q or not hb.ready_ok(hero,q,ctx) or NPC.GetMana(hero)<(Ability.GetManaCost(q) or 0)+(Ability.GetManaCost(shard) or 0) then return false end
	local p=Entity.GetAbsOrigin(hero)
	local hop=value(shard,{"hop_distance"},275)
	local flight=value(shard,{"hop_duration"},0.3)
	local radius=value(shard,{"frostbite_radius"},425)
	local delay=flight+(Ability.GetCastPoint(q,false) or 0.3)
	local n=hb.future_hits(ctx.units,p.x,p.y,radius-20,delay)
	if n<2 and not (n==1 and (ctx.trapped or ctx.hp<0.42)) then return false end
	local best,rank
	for i=0,15 do
		local angle=i*math.pi/8
		local x,y=p.x+hop*math.cos(angle),p.y+hop*math.sin(angle)
		local dest=Vector(x,y,p.z)
		if GridNav.IsTraversable(dest) and (not ctx.danger_fn or (ctx.danger_fn(x,y) or 0)<=0) then
			local near,pressure=900,0
			for _,u in ipairs(ctx.units) do
				if u.visible~=false and not u.decoy and not u.attack_only then
					local d=dist(x,y,u.x+(u.vx or 0)*flight,u.y+(u.vy or 0)*flight)
					near=math.min(near,d)
					pressure=pressure+math.max(0,320-d)
				end
			end
			local sc=near-pressure
			if near>=120 and (not rank or sc>rank) then best,rank=dest,sc end
		end
	end
	if not best then return false end
	local fired,cp,inst=hb.cast_pos(shard,best.x,best.y,ctx)
	if fired then
		local t=GameRules.GetGameTime()
		watch_clone(hero,shard,p,best,flight,false)
		hb.cm_clone={x=p.x,y=p.y,at=t+flight,expires=t+math.min(1.6,value(shard,{"clone_duration"},5)),radius=radius}
	end
	return fired,cp,inst
end

-- A defensive hop never requires Nova. Use the statue opportunistically
-- only if Nova is available and the dodge has already finished.
-- Aim along the next path segment. The shard moves a fixed distance,
-- so a short waypoint can put the landing on the wrong side of a bend.
local function exit_clone(hero,ctx,goal,cfg,ab,safe)
	local p=Entity.GetAbsOrigin(hero)
	local hop=value(ab,{"hop_distance"},275)
	local flight=value(ab,{"hop_duration"},0.30)
	local delay=math.max(0,Ability.GetCastPoint(ab,false) or 0)+flight
	local speed=math.max(100,NPC.GetMoveSpeed(hero))
	local dx,dy=goal.x-p.x,goal.y-p.y
	local d=math.sqrt(dx*dx+dy*dy)
	if d<hop-15 or speed*(delay+0.04)>=hop-28 then return end
	local a=math.atan(dy,dx)
	local best,score
	local hull=NPC.GetHullRadius(hero) or 24
	local r=cfg.roshan
	local old=r and dist(p.x,p.y,r.x,r.y)
	for _,off in ipairs({0,0.27,-0.27,0.50,-0.50}) do
		if cfg.cross and off~=0 then break end
		local x,y=p.x+hop*math.cos(a+off),p.y+hop*math.sin(a+off)
		local gain=d-dist(x,y,goal.x,goal.y)
		local valid=gain>math.max(speed*delay+16,hop*0.68)
		if r and dist(x,y,r.x,r.y)<math.min(680,old+24) then valid=false end
		local weight=0
		if valid then
			for _,u in ipairs(ctx.units) do
				if u.visible~=false and not u.decoy and (u.hp or 1)>0 then
					local gap=math.min(dist(x,y,u.x,u.y),dist(x,y,u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay))
					if gap<hull+(u.hull or 24)+36 then valid=false; break end
					if not u.ranged then weight=weight+math.max(0,235-gap) end
				end
			end
		end
		local rank=gain-weight*0.65
		if valid and rank>80 and (not best or rank>score) then
			local dest=Vector(x,y,p.z)
			if safe(hero,p,dest,delay) then best,score=dest,rank end
		end
	end
	if not best then return end
	local fired=hb.cast_pos(ab,best.x,best.y,ctx)
	if not fired then return end
	watch_clone(hero,ab,p,best,delay,false)
	hb.cm_observe.exit=true
	local t=GameRules.GetGameTime()
	cfg.state.clone={x=p.x,y=p.y,at=t+delay,expires=t+delay+1.25,ab=ab,
		radius=value(ab,{"frostbite_radius"},425),length=hop}
	return true,delay,string.format("Clone (%.0f,%.0f) -> (%.0f,%.0f)",p.x,p.y,best.x,best.y)
end

local function exit_nova(hero,ctx,goal,cfg,q)
	local t=GameRules.GetGameTime()
	local p=Entity.GetAbsOrigin(hero)
	local d=dist(goal.x,goal.y,p.x,p.y)
	local cp=math.max(0,Ability.GetCastPoint(q,false) or 0.3)
	local delay=cp+0.17
	if d<90 or cfg.slack<delay+0.76 or ctx.hp<0.52 or cfg.cross or cfg.rush then return end
	local range=hb.ab_range(hero,q,700)
	if fight.has_relic(hero,"frosty_locket") then range=math.max(range,1050) end
	local radius=value(q,{"nova_radius","radius","aoe"},425)
	local raw=value(q,{"nova_damage","damage"},60+50*math.min(4,Ability.GetLevel(q) or 1))
	local dx,dy=(goal.x-p.x)/d,(goal.y-p.y)/d
	local pack={}
	for _,u in ipairs(ctx.units) do
		if u.npc and u.visible~=false and not (u.decoy or u.immune or u.attack_only or u.prio_destroy)
			and (u.hp or 0)>0 and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc)
			and not NPC.HasState(u.npc,MAGIC_IMMUNE) then
			local x,y=u.x-p.x,u.y-p.y
			if x*x+y*y<=(range+radius-25)^2 and x*dx+y*dy<=40 then
				pack[#pack+1]=u
			end
		end
	end
	if #pack==0 then return end
	local clone=cfg.state.clone
	if clone and t<clone.at then return end
	if clone and (t>clone.expires or dist(p.x,p.y,clone.x,clone.y)<clone.length*0.46
		or not Entity.IsAbility(clone.ab) or (Ability.GetCooldown(clone.ab) or 0)<=0) then
		cfg.state.clone=nil;clone=nil
	end
	local x,y=fight.best_circle(p.x,p.y,pack,radius-18,range-12,delay,nil,true)
	local best,score
	local function consider(cx,cy)
		if not cx or dist(cx,cy,p.x,p.y)>range-6 or (cx-p.x)*dx+(cy-p.y)*dy>32 then return end
		local pop=clone and dist(cx,cy,clone.x,clone.y)<=radius-32
		local hits,kills,roots=0,0,0
		for _,u in ipairs(pack) do
			local fx,fy=u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay
			if dist(cx,cy,fx,fy)<=radius-12 then
				hits=hits+1
				if u.hp<=hb.magic_hit(hero,u,raw) then kills=kills+1 end
			end
			if pop and dist(fx,fy,clone.x,clone.y)<=clone.radius-24 then roots=roots+1 end
		end
		if hits==0 or (hits<2 and kills==0 and roots<2) then return end
		local rank=hits*3+kills*5+roots*2
		if not score or score<rank then
			score,best=rank,{x=cx,y=cy,hits=hits,kills=kills,roots=roots}
		end
	end
	consider(x,y)
	if clone then consider(clone.x,clone.y) end
	if not best then return end
	if not hb.cast_pos(q,best.x,best.y,ctx) then return end
	cfg.state.clone=nil
	return true,delay,string.format("Nova back hits=%d lethal=%d clone=%d",best.hits,best.kills,best.roots)
end

function fight.cm_exit_run(hero,goal,cfg,allow_fn,safe)
	local t=GameRules.GetGameTime()
	if fight.cm_field_locks(hero) or fight.cm_field_pending(t)
		or fight.cm_clone_pending(t) or fight.cm_riding(hero) then return false end
	local shard=hb.find_ab(hero,{"crystal_maiden_crystal_clone","crystal_maiden_crystal_clone_dc"},allow_fn)
	local q=not cfg.cross and not cfg.rush and hb.find_ab(hero,{"crystal_maiden_crystal_nova_dc","crystal_maiden_crystal_nova"},allow_fn)
	local p=Entity.GetAbsOrigin(hero)
	local state=cfg.state
	local jump=shard and scope.ready(hero,shard) and t>=(state.hop_after or 0)
		and (not cfg.wait_gate or cfg.distance>820 or cfg.hp<0.44)
	local farm=q and scope.ready(hero,q) and t>=(state.farm_after or 0) and cfg.hp>=0.52
		and cfg.slack>=1.15 and cfg.distance>400
	if not (jump or farm) then return false end
	local pack=cfg.units or fight.enemies(hero,p,1100)
	local ctx=fight.context(hero,pack,nil,cfg.tag,false)
	ctx.kiting,ctx.exit_rush=true,true
	if jump and hb.ready_ok(hero,shard,ctx) then
		local fired,delay,why=exit_clone(hero,ctx,goal,cfg,shard,safe)
		if fired then
			state.hop_after=t+1.15
			return true,delay,why
		end
	end
	if farm and #pack>0 and hb.ready_ok(hero,q,ctx) then
		-- Never pause under a melee pack to squeeze in one more cast.
		local melee=0
		for _,u in ipairs(pack) do
			if u.visible~=false and not (u.ranged or u.decoy) and (u.hp or 0)>0
				and dist(p.x,p.y,u.x,u.y)<220 then melee=melee+1 end
		end
		if melee>=3 or (melee>0 and cfg.hp<0.69) then return false end
		if cfg.danger and (cfg.danger(p.x,p.y) or 0)>0.05 then return false end
		if cfg.guard and not cfg.guard(hero,p,0.64) then return false end
		local fired,delay,why=exit_nova(hero,ctx,goal,cfg,q)
		if fired then
			state.farm_after=t+2.6
			return true,delay,why
		end
	end
	return false
end

function fight.cm_escape(hero,ab,pt,tag,hold,allow_fn)
	if not scope.ready(hero,ab) or (fight.cm_field_active(hero) and not fight.has_scepter(hero)) then return false end
	local p=Entity.GetAbsOrigin(hero)
	local ok,sent=pcall(Ability.CastPosition,ab,pt,false,false,true,tag)
	if not ok or sent==false then return false end
	scope.mark(ab)
	watch_clone(hero,ab,p,pt,hold,true)
	hb.cm_clone=nil
	local nova=hb.find_ab(hero,{"crystal_maiden_crystal_nova_dc","crystal_maiden_crystal_nova"},allow_fn)
	if nova and scope.ready(hero,nova) and NPC.GetMana(hero)>=(Ability.GetManaCost(ab) or 0)+(Ability.GetManaCost(nova) or 0) then
		local t=GameRules.GetGameTime()
		hb.cm_clone={x=p.x,y=p.y,at=t+hold,expires=t+hold+0.65,radius=value(ab,{"frostbite_radius"},425),defensive=true}
	end
	return true
end

function fight.cm_follow(hero,ctx,allow_fn)
	local t=GameRules.GetGameTime()
	fight.cm_observe(hero,t)
	local c=hb.cm_clone
	if not c or hb.cm_observe then return false end
	if t>c.expires or t<c.at-1 or not Entity.IsAlive(hero) then hb.cm_clone=nil return false end
	if t<c.at or ctx.dodge_only or ctx.dodge_pending then return false end
	local q=hb.find_ab(hero,{"crystal_maiden_crystal_nova_dc","crystal_maiden_crystal_nova"},allow_fn)
	if not q or not hb.ready_ok(hero,q,ctx) then
		if c.defensive then hb.cm_clone=nil end
		return false
	end
	local hx,hy=origin(hero)
	if dist(hx,hy,c.x,c.y)>hb.ab_range(hero,q,700) then hb.cm_clone=nil return false end
	local delay=Ability.GetCastPoint(q,false) or 0.3
	if hb.future_hits(ctx.units,c.x,c.y,c.radius,delay)==0 then hb.cm_clone=nil return false end
	local radius=value(q,{"radius","nova_radius"},425)
	local x,y,_,hits=fight.best_circle(hx,hy,ctx.units,radius,hb.ab_range(hero,q,700),delay,ctx.focus,true)
	if not x or dist(x,y,c.x,c.y)>radius-45 or hits<hb.future_hits(ctx.units,c.x,c.y,radius,delay) then x,y=c.x,c.y end
	local sent,cp,inst=hb.cast_pos(q,x,y,ctx)
	if sent then
		hb.cm_clone=nil
		if Log and Log.Write then Log.Write("[DC-CM] Nova order after "..(c.defensive and "defensive" or "offensive").." Clone") end
	end
	return sent,cp,inst
end

-- Protect a windup or cast point from the next steering command.
function fight.cm_hold_steer(until_t)
	if hb.cm_field then hb.cm_field.hold=until_t end
end

function fight.cm_riding(hero)
	return NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_unicycle_ride")
end

function fight.cm_cycle_ready(hero)
	if fight.cm_riding(hero) or not fight.has_relic(hero,"unicycle") or
		(Enum.ModifierState.MODIFIER_STATE_MUTED and NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_MUTED)) then return end
	local name="item_dark_carnival_souvenir_activator"
	local it=NPC.GetItemByIndex(hero,16)
	if not it or Ability.GetName(it)~=name then it=NPC.GetItem(hero,name,false) end
	if not (it and Ability.GetName(it)==name and scope.ready(hero,it)) then return end
	local mod=NPC.GetModifier and NPC.GetModifier(hero,"modifier_item_dark_carnival_relic_unicycle")
	local relic=mod and Modifier.GetAbility and Modifier.GetAbility(mod)
	if relic and Entity.IsAbility(relic) and (Ability.GetCooldown(relic) or 0)>0 then return end
	return it
end

function fight.cm_mount(hero,tag)
	local it=fight.cm_cycle_ready(hero)
	if not it or Ability.CastNoTarget(it,false,false,true,tag)==false then return false end
	scope.mark(it)
	return true
end

-- A single MOVE can steer both the neutral mount and the field. Rank
-- directions by coverage at two speeds and by new 100-radius drive-bys.
-- Never issue a second, conflicting steering order on the same frame.
function fight.cm_course(hero,p,units,t,last,safe)
	local f=hb.cm_field
	local fixed=f and f.arctic
	local field_x,field_y=fixed and f.x or p.x,fixed and f.y or p.y
	local radius=(f and f.radius or 810)-65
	local rate=fixed and f.speed or 750
	local candidates={}
	local bodies={}
	local best_angle,nearest
	for _,u in ipairs(units) do
		if u.npc and u.visible~=false and not (u.attack_only or u.decoy)
			and Entity.IsAlive(u.npc) and (u.hp or 1)>0 then
			local dx=u.x-p.x+(u.vx or 0)*0.32
			local dy=u.y-p.y+(u.vy or 0)*0.32
			local d2=dx*dx+dy*dy
			if d2<1550^2 then
				local priority=(u.big or u.hero) and 4 or (u.elite and 2.2 or 1)
				bodies[#bodies+1]={dx=dx,dy=dy,weight=priority}
				if not nearest or d2/priority<nearest then
					nearest,best_angle=d2/priority,math.atan(dy,dx)
				end
				if #bodies>=36 then break end
			end
		end
	end
	if not best_angle then return end
	local len=410
	local hp=Entity.GetHealth(hero)/math.max(1,Entity.GetMaxHealth(hero))
	for i=0,15 do
		local a=best_angle+math.pi*i/8
		local ux,uy=math.cos(a),math.sin(a)
		local x,y=p.x+ux*len,p.y+uy*len
		local vx,vy=x-field_x,y-field_y
		local frac=math.min(1,rate*0.52/math.max(1,math.sqrt(vx*vx+vy*vy)))
		local nx,ny=field_x-p.x+vx*frac,field_y-p.y+vy*frac
		local score,hits,body=0,0,0
		for _,b in ipairs(bodies) do
			local d2=(b.dx-nx)^2+(b.dy-ny)^2
			if d2<radius^2 then
				hits=hits+1
				score=score+b.weight*(1.15-math.abs(d2-425^2)/(radius*radius)*0.36)
			end
			local along=b.dx*ux+b.dy*uy
			if along>=70 and along<=len+85 and math.abs(b.dx*uy-b.dy*ux)<100 and b.weight<3 then
				score=score+(hp>=0.65 and 1.24 or -0.75)
			end
			if (b.dx-ux*len)^2+(b.dy-uy*len)^2<175^2 then body=body+b.weight end
		end
		if hits>0 then
			score=score-body*(hp>=0.65 and 0.30 or 1.05)
			if last and last.ux and t-last.t<0.7 then score=score+0.78*(last.ux*ux+last.uy*uy) end
			candidates[#candidates+1]={x=x,y=y,ux=ux,uy=uy,score=score,hits=hits,t=t}
		end
	end
	table.sort(candidates,function(a,b) return a.score>b.score end)
	for _,c in ipairs(candidates) do
		if safe(c.x,c.y) then return c end
	end
end

function fight.cm_driven(c)
	local f=hb.cm_field
	if not f then return end
	if f.arctic and f.tx then
		local step=math.max(0,c.t-f.updated)*f.speed
		local k=math.min(1,step/math.max(1,dist(f.x,f.y,f.tx,f.ty)))
		f.x,f.y=f.x+(f.tx-f.x)*k,f.y+(f.ty-f.y)*k
	end
	f.updated,f.driven_at,f.tx,f.ty=c.t,c.t,c.x,c.y
end

local function open_field(hero,ctx,allow_fn,t,cycle)
	if ctx.finale_volley or (ctx.hold_field and not fight.has_scepter(hero)) then return false end
	local ff=hb.find_ab(hero,{"crystal_maiden_freezing_field_dc","crystal_maiden_freezing_field"},allow_fn)
	if ff and hb.ready_ok(hero,ff,ctx) and (precious_ok(ctx) or cycle) then
		local plan=field_plan(hero,ctx,ff,cycle)
		if plan then
			local sent,cp,inst
			if plan.arctic then sent,cp,inst=hb.cast_pos(ff,plan.x,plan.y,ctx)
			else sent,cp,inst=hb.cast_nt(ff,ctx) end
			if sent then
				inst=false
				plan.cycle=cycle
				plan.started,plan.updated,plan.next_scan=t,t,t+(cp or 0)
				plan.await=plan.next_scan+0.38
				ctx.aim_log=string.format(" field=%d center=%.0f,%.0f coat=%d agh=%d",plan.hits,
					plan.x,plan.y,plan.arctic and 1 or 0,fight.has_scepter(hero) and 1 or 0)
				hb.cm_field=plan
			end
			return sent,cp,inst
		end
	end
	return false
end

function hb.cm(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units
	local t = GameRules.GetGameTime()

	-- 1) Chilling Cane souvenir toggle (+spell dmg, +mana cost)
	local active=fight.cm_field_active(hero)
	if (active and not fight.has_scepter(hero)) or (not active and fight.cm_field_pending(t)) then return false end
	if active and fight.cm_field_steers(hero) then ctx.no_dash=true end
	local cane = hb.find_ab(hero, {"dark_carnival_chilling_cane"}, allow_fn)
	if cane and (Ability.GetLevel(cane) or 0) > 0 and not Ability.IsHidden(cane) and (t - hb.last_cane_t) >= 0.8 then
		local is_on = Ability.GetToggleState(cane)
		if ((not is_on and ctx.mana >= 0.30) or (is_on and ctx.mana < 0.14))
			and Ability.Toggle(cane, false, ctx.push == true, true, ctx.tag)~=false then
			hb.last_cane_t = t
		end
	end

	local follow,delay,done=fight.cm_follow(hero,ctx,allow_fn)
	if follow then return true,delay,done end
	if hb.cm_clone then return false end
	local shield,shield_cp,shield_inst=fight.cm_rescue(hero,ctx,allow_fn)
	if shield then return true,shield_cp,shield_inst end

	-- Already on the wheel, or ready to mount immediately after R.
	-- Don't spend that window blinking away or topping off a little mana.
	local riding=fight.cm_riding(hero)
	local cycle=not active and not ctx.exit_rush and not ctx.breakout and not ctx.dodge_pending and not ctx.dodge_only
		and (riding or (ctx.auto_cycle and fight.has_scepter(hero) and fight.cm_cycle_ready(hero)~=nil))
	if cycle then
		local fired,cp,inst=open_field(hero,ctx,allow_fn,t,true)
		if fired then return true,cp,inst end
	end
	if riding then ctx.no_dash=true end
	local jumped,jump_cp,jump_inst=clone_start(hero,ctx,allow_fn)
	if jumped then return true,jump_cp,jump_inst end


	local fb = hb.find_ab(hero, {"crystal_maiden_frostbite_dc","crystal_maiden_frostbite"}, allow_fn)
	local line,point,save
	if fb and hb.ready_ok(hero,fb,ctx) then
		if fight.has_relic(hero,"miniature_igloo") and has(hb.ab_beh(fb),B_UNIT) then
			save=hb.aid_target(hero,ctx,hb.ab_range(hero,fb,600),0.58,false)
			if save then
				ctx.aim_log=" igloo="..(NPC.GetUnitName(save) or "?"):gsub("^npc_dota_hero_","")
				return hb.cast_tgt(fb,save,ctx)
			end
		end
		line,point=frost_line(hero,ctx,fb)
	end

	local nova=hb.find_ab(hero,{"crystal_maiden_crystal_nova_dc","crystal_maiden_crystal_nova"},allow_fn)
	local nx,ny,hits
	if nova and hb.ready_ok(hero,nova,ctx) then
		local locket=fight.has_relic(hero,"frosty_locket")
		local rng=locket and 40000 or hb.ab_range(hero,nova,700)
		local radius=value(nova,{"nova_radius","radius","aoe"},425)
		local lead=Ability.GetCastPoint(nova,false) or 0.3
		local score
		nx,ny,score,hits=fight.best_circle(hx,hy,units,radius,rng,lead,ctx.focus,true)
		if nx and hits<2 then
			local important=false
			for _,u in ipairs(units) do
				if u.visible~=false and not u.attack_only and not u.decoy and (u.big or u.hero or fight.elite(u))
					and dist(nx,ny,u.x+(u.vx or 0)*lead,u.y+(u.vy or 0)*lead)<=radius then important=true break end
			end
			if not important then nx=nil end
		end
	end

	local function freeze()
		ctx.aim_log=" line="..line.hits
		if point then return hb.cast_pos(fb,line.x,line.y,ctx) end
		return hb.cast_tgt(fb,line.target,ctx)
	end
	-- A low-health caster cannot afford an extra stationary mana top-up
	-- when the next melee attack is already coming.
	local pressure=ctx.exit_rush or ctx.trapped or ctx.kiting or ctx.hp<0.55
	if line and pressure and line.hits>0 and (ctx.hp<0.65 or line.hits>=2 or ctx.exit_rush) then return freeze() end
	if nx then ctx.aim_log=" nova="..hits end
	if pressure and nx and hits>=2 then return hb.cast_pos(nova,nx,ny,ctx) end
	if ctx.breakout then return false end
	if not ctx.exit_rush then
		local restored,cp,instant = fight.cm_mana(hero,ctx,allow_fn)
		if restored then return true,cp,instant end
	end
	if line and line.hits>=2 and (ctx.kiting or line.hits>=(hits or 0)) then return freeze() end
	if nx and hits>=2 then return hb.cast_pos(nova,nx,ny,ctx) end
	if line and (line.important>0 or line.hits>=2 or ctx.kiting) then return freeze() end
	if nx then return hb.cast_pos(nova,nx,ny,ctx) end

	if not active and not cycle then
		local fired,cp,inst=open_field(hero,ctx,allow_fn,t,false)
		if fired then return true,cp,inst end
	end
	if line and ctx.mana>=0.25 then return freeze() end
	return false
end

hb.DISPATCH.crystal_maiden = hb.cm
end
