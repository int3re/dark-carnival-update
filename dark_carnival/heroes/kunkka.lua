return function(scope)
local fight, special, hb, origin = scope.fight, scope.special, scope.hb, scope.origin
local precious_ok = scope.precious_ok

local function value(ab,key,fallback)
	local n=special(ab,{key})
	return n>0 and n or fallback
end

local function charges_of(ab)
	if not Ability.GetCurrentCharges then return 0 end
	local ok,n=pcall(Ability.GetCurrentCharges,ab)
	return ok and tonumber(n) or 0
end

function fight.tide_cone(hero,point)
	local ab=hb.find_ab(hero,{"kunkka_tidebringer","kunkka_tidebringer_dc"})
	if not ab then return end
	local n=charges_of(ab)
	if n>0 then hb.tide_charged=ab end
	if n<=0 and (hb.tide_charged==ab or (Ability.GetCooldown(ab) or 0)>0 or value(ab,"AbilityCharges",0)>0) then return end
	local l=math.min(4,Ability.GetLevel(ab))
	return {ab=ab,charges=n,cutlass=fight.has_relic(hero,"claddish_cutlass"),delay=math.min(0.65,math.max(0,point or 0.3)),range=value(ab,"cleave_distance",525+125*l),
		first=value(ab,"cleave_starting_width",150),last=value(ab,"cleave_ending_width",450+50*l)}
end

-- W is an attack order. Only spend it on the target selected for this swing.
function fight.cast_tide(hero,target,units,tag,allow,point,urgent)
	if not target or not units or fight.ship_pending(hero,tag)
		or NPC.IsStunned(hero) or NPC.IsChannellingAbility(hero) then return false end
	local m=Enum.ModifierState
	if NPC.HasState(hero,m.MODIFIER_STATE_SILENCED) or NPC.HasState(hero,m.MODIFIER_STATE_HEXED)
		or (m.MODIFIER_STATE_DISARMED and NPC.HasState(hero,m.MODIFIER_STATE_DISARMED)) then return false end
	local cone=fight.tide_cone(hero,point)
	if not cone or (allow and not allow(cone.ab)) or not Ability.IsCastable(cone.ab,NPC.GetMana(hero)) then return false end
	local t,last=GameRules.GetGameTime(),hb.tide_hit
	if last and last.ab==cone.ab and t>=last.t and t-last.t<0.38 and last.n==cone.charges then return false end
	local u
	for _,v in ipairs(units) do if v.npc==target then u=v break end end
	if not fight.volley_target(u,true) or Entity.IsDormant(target) or Entity.GetTeamNum(target)==Entity.GetTeamNum(hero) then return false end
	local x,y=origin(hero)
	local reach=NPC.GetAttackRange(hero)+(NPC.GetAttackRangeBonus(hero) or 0)+(u.hull or 24)
	if (u.x-x)^2+(u.y-y)^2>reach^2 then return false end
	if urgent and cone.charges<2 and not (u.big or u.hero or fight.elite(u))
		and fight.cleave_score(cone,units,u,x,y)<7 then return false end
	if not hb.cast_tgt(cone.ab,target,{hero=hero,tag=tag}) then return false end
	hb.tide_hit={ab=cone.ab,n=cone.charges,t=t}
	return true
end

-- Project both ends to the attack point. Cleave starts at the attacked unit.
function fight.cleave_score(cone,units,target,hx,hy)
	if not cone or target.attack_only or target.decoy or target.visible==false then return 0 end
	local t=cone.delay
	local x,y=target.x+(target.vx or 0)*t,target.y+(target.vy or 0)*t
	local dx,dy=x-hx,y-hy
	local len=math.sqrt(dx*dx+dy*dy)
	if len<1 then return 0 end
	dx,dy=dx/len,dy/len
	local count,major=0,0
	for _,u in ipairs(units) do
		if u~=target and u.visible~=false and not u.decoy and not u.attack_only and (u.hp or 1)>0 then
			local rx=u.x+(u.vx or 0)*t-x
			local ry=u.y+(u.vy or 0)*t-y
			local along=dx*rx+dy*ry
			if along>0 and along<=cone.range and math.abs(dx*ry-dy*rx)<=cone.first+(cone.last-cone.first)*along/cone.range then
				count=count+1
				if u.hero or u.big or fight.elite(u) then major=major+1 end
			end
		end
	end
	return count*(cone.cutlass and 10 or 7)+major*8
end

-- Match local spell handles and event time. One cast can deal many ticks.
-- Unknown orders (interrupted animation, end of match) stay out of the denominator.
local audit
local function record(hero,ab,key,lead,x,y,expected)
	local t=GameRules.GetGameTime()
	if not audit or audit.hero~=hero or t<audit.last then
		audit={hero=hero,Q={hit=0,done=0,unknown=0},R={hit=0,done=0,unknown=0},pending={}}
	end
	audit.last=t
	local p={ab=ab,key=key,start=t,impact=t+lead,expires=t+lead+(key=="Q" and 1.8 or 0.85),
		x=x,y=y,expected=expected,seen={},count=0,damage=0}
	audit.pending[#audit.pending+1]=p
	return p
end

function fight.kunkka_damage(data)
	if not audit or #audit.pending==0 or not data or not data.ability or not data.target
		or not data.source or (tonumber(data.damage) or 0)<=0 then return end
	local t=GameRules.GetGameTime()
	local best,dist
	for _,p in ipairs(audit.pending) do
		local d=math.abs(t-p.impact)
		if data.ability==p.ab and t>=p.impact-0.65 and t<=p.expires and (not dist or d<dist) then
			best,dist=p,d
		end
	end
	if not best or not Entity.IsEntity(data.target) or not Entity.IsNPC(data.target)
		or not Entity.IsEntity(audit.hero) or Entity.IsSameTeam(audit.hero,data.target) then return end
	if data.source~=audit.hero then
		if not Entity.IsEntity(data.source) then return end
		local ok,owner=pcall(Entity.GetOwner,data.source)
		if not ok or owner~=audit.hero then return end
	end
	if not best.seen[data.target] then
		best.seen[data.target]=true
		best.count=best.count+1
	end
	best.damage=best.damage+data.damage
end

function fight.kunkka_results(finish)
	if not audit or (not finish and #audit.pending==0) then return end
	local t=GameRules.GetGameTime()
	if not finish and t<audit.last then audit=nil return end
	for i=#audit.pending,1,-1 do
		local p=audit.pending[i]
		if not finish and not p.confirmed and t>=p.start+0.1 and t<p.impact then
			local ok,cd=pcall(Ability.GetCooldown,p.ab)
			p.confirmed=ok and (cd or 0)>0
		end
		if finish or t>=p.expires then
			local s=audit[p.key]
			local hit=p.count>0
			local known=hit or (p.confirmed and t>=p.expires)
			if known then s.done=s.done+1 else s.unknown=s.unknown+1 end
			if hit then s.hit=s.hit+1 end
			Log.Write(string.format("[DC-Kunkka] %s t=%.2f point=(%.0f,%.0f) expected=%d result=%s targets=%d damage=%.0f hit=%d/%d unknown=%d",
				p.key,p.start,p.x,p.y,p.expected,hit and "hit" or (known and "no_damage" or "unknown"),
				p.count,p.damage,s.hit,s.done,s.unknown))
			table.remove(audit.pending,i)
		end
	end
	if finish then audit=nil end
end

-- Don't knock targets out of an incoming Torrent or Ghostship.
function fight.kunkka_wave_blocked(hero)
	if not audit or audit.hero~=hero then return false end
	local t=GameRules.GetGameTime()
	for _,p in ipairs(audit.pending) do
		if t>=p.start and t<p.impact+0.1 and (p.confirmed or t<p.start+0.85) then return true end
	end
	return false
end

local function torrent_delay(q)
	return (Ability.GetCastPoint(q,false) or 0.4)+value(q,"delay",1.6)
end

-- Project to the lift and to the crash separately. A stopped or attacking
-- unit should not inherit the previous frame's smoothed running speed.
local function forecast(u,hx,hy,dt,gap,now)
	local n,s=u.npc,u.track
	local vx,vy=u.vx or 0,u.vy or 0
	if not n or not Entity.IsAlive(n) or Entity.IsDormant(n) then return end
	local root=Enum.ModifierState.MODIFIER_STATE_ROOTED
	if NPC.IsStunned(n) or (root and NPC.HasState(n,root)) or NPC.IsChannellingAbility(n)
		or (NPC.IsAttacking(n) and not NPC.IsRunning(n)) then
		vx,vy=0,0
	elseif s then
		if not s.steady then
			if NPC.IsRunning(n) then return end
			vx,vy=0,0
		elseif s.raw_x^2+s.raw_y^2<25^2 then
			vx,vy=0,0
		else
			-- Wait for fresh samples after a sharp turn, a blink or a knockback.
			if now-s.steady<0.14 or now-s.t>0.35 then return end
			vx,vy=s.raw_x*0.75+vx*0.25,s.raw_y*0.75+vy*0.25
		end
	end
	local speed=math.sqrt(vx*vx+vy*vy)
	if speed>math.max(550,(NPC.GetMoveSpeed(n) or 0)*1.25) then return end
	local travel=dt+gap
	if speed>25 and not u.caster_boss and (u.closing or u.chase_x or u.closing==nil) then
		local dx,dy=(u.chase_x or hx)-u.x,(u.chase_y or hy)-u.y
		local along=(dx*vx+dy*vy)/speed
		local side=(dx*vy-dy*vx)/speed
		local reach=(NPC.GetAttackRange(n) or 0)+(u.hull or 24)
		if along>0 and reach>50 and side^2<reach^2 then
			travel=math.min(travel,math.max(0,along-math.sqrt(reach^2-side^2))/speed)
		end
	end
	local lift=math.min(dt,travel)
	local crash=gap>0 and NPC.HasModifier(n,"modifier_absolute_no_cc") and travel or lift
	return u.x+vx*lift,u.y+vy*lift,u.x+vx*crash,u.y+vy*crash
end

local function targets(ctx,hx,hy,dt,gap,plan)
	local list={}
	local t=GameRules.GetGameTime()
	for _,u in ipairs(ctx.units) do
		if (gap<=0 or fight.boss_target(ctx,u)) and not u.immune and not u.attack_only and not u.decoy and u.visible~=false and (u.hp or 1)>0 then
			local x,y,ex,ey=forecast(u,hx,hy,dt,gap,t)
			if x and (not plan or (ex-plan.x)^2+(ey-plan.y)^2<=plan.r^2) then
				local weight=(u.weight or 1)+(fight.elite(u) and 2 or 0)
				if ctx.tag=="dc_combo" and ctx.focus==u then weight=weight+3 end
				if plan and plan.victims[u.npc] then weight=weight+2 end
				list[#list+1]={x=x,y=y,ex=ex,ey=ey,vx=0,vy=0,hull=0,weight=weight,unit=u}
			end
		end
	end
	return list
end

-- Prefer a centre with room for a course correction. Keep the chosen point
-- inside cast range and preserve every hit when shifting it towards the group.
local function center(hx,hy,list,radius,reach)
	local r=radius*0.9
	local x,y,_,hits=fight.best_circle(hx,hy,list,r,reach,0,nil,false)
	if not x then return end
	local sx,sy,total=0,0,0
	for _,v in ipairs(list) do
		if (v.x-x)^2+(v.y-y)^2<=r*r then
			sx,sy,total=sx+v.x*v.weight,sy+v.y*v.weight,total+v.weight
		end
	end
	if total>0 then
		local cx,cy=sx/total,sy/total
		if (cx-hx)^2+(cy-hy)^2<=reach^2 then
			for _,v in ipairs(list) do
				if (v.x-x)^2+(v.y-y)^2<=r*r and (v.x-cx)^2+(v.y-cy)^2>r*r then return x,y,hits end
			end
			x,y=cx,cy
		end
	end
	return x,y,hits
end

local function turn_time(hero,x,y)
	if NPC.GetTimeToFacePosition then
		local ok,sec=pcall(NPC.GetTimeToFacePosition,hero,Vector(x,y,Entity.GetAbsOrigin(hero).z))
		if ok and type(sec)=="number" and sec>0 then return math.min(0.45,sec) end
	end
	return 0
end

local function aim_torrent(hero,ctx,tor,hx,hy,plan)
	local lead=torrent_delay(tor)
	local base=lead
	local reach,r=hb.ab_range(hero,tor,1300),hb.radius(tor,250)
	local now=GameRules.GetGameTime()
	for pass=1,2 do
		if ctx.wave_left and ctx.wave_left<=lead+0.15 then return false end
		local gap=plan and plan.hit-now-lead or 0
		if plan and gap<0.08 then return false end
		local list=targets(ctx,hx,hy,lead,gap,plan)
		local x,y,hits=center(hx,hy,list,r,reach)
		if not x then return false end
		local turn=pass==1 and turn_time(hero,x,y) or 0
		if turn>0.04 then
			lead=lead+turn
		else
			local important=false
			for _,v in ipairs(list) do
				if (v.x-x)^2+(v.y-y)^2<=r*r and (fight.elite(v.unit) or (plan and plan.victims[v.unit.npc])) then
					important=true
					break
				end
			end
			if hits<2 and not important and (plan or ctx.mana<0.35) then
				-- The small ship damages units along the way to Torrent.
				if plan or not fight.has_relic(hero,"tiny_boat") then return false end
				local dx,dy=x-hx,y-hy
				local d2=math.max(1,dx*dx+dy*dy)
				local extra=false
				for _,v in ipairs(list) do
					local rx,ry=v.x-hx,v.y-hy
					local a=rx*dx+ry*dy
					if a>0 and a<d2 and (rx*dy-ry*dx)^2<=90^2*d2 and (v.x-x)^2+(v.y-y)^2>r*r then extra=true; break end
				end
				if not extra then return false end
			end
			local ok,cp,inst=hb.cast_pos(tor,x,y,ctx)
			if ok then
				record(hero,tor,"Q",lead,x,y,hits)
				ctx.aim_log=string.format(" | Q=(%.0f,%.0f) подъём=%.2f с целей=%d",x,y,lead,hits)
				cp=cp+(lead-base)
			end
			return ok,cp,inst
		end
	end
	return false
end

local function combo(hero,ctx,allow,hx,hy,tor)
	local now=GameRules.GetGameTime()
	local p=hb.ship
	if p and (p.hero~=hero or now<p.start or now>p.deadline or p.tor~=tor or p.tag~=ctx.tag) then
		hb.ship=nil
		p=nil
	end
	if p then
		-- An observed cooldown is still proof of launch after Refresher.
		-- A submitted command alone never confirms the ship.
		if not hb.valid_ab(p.ab) then hb.ship=nil return false end
		if (Ability.GetCooldown(p.ab) or 0)>0 then p.receipt.confirmed=true end
		if now<p.due then return false end
		if not p.receipt.confirmed then hb.ship=nil return false end
		if ctx.dodge_only or not hb.ready_ok(hero,tor,ctx) then return false end
		local ok,cp,inst=aim_torrent(hero,ctx,tor,hx,hy,p)
		if ok then hb.ship=nil end
		return ok,cp,inst
	end
	local ship=hb.find_ab(hero,{"kunkka_ghostship","kunkka_ghostship_dc"},allow)
	if not ship or not tor or ctx.kiting or ctx.exit_rush or ctx.dodge_only or ctx.dodge_pending
		or not hb.ready_ok(hero,ship,ctx) or not hb.ready_ok(hero,tor,ctx)
		or fight.order_mana(hero,ctx)<(Ability.GetManaCost(ship) or 0)+(Ability.GetManaCost(tor) or 0) then return end
	local launch=Ability.GetCastPoint(ship,false) or 0.3
	local impact=launch+value(ship,"ghostship_distance",2000)/value(ship,"ghostship_speed",650)
	local base=impact
	local stun=value(tor,"stun_duration",1.4)
	local lead=torrent_delay(tor)
	local wait=math.max(launch+0.12,impact-lead-math.min(0.80,stun*0.6))
	local gap=impact-wait-lead
	if gap<0.15 or gap>=stun then return end
	local qr,sr=hb.radius(tor,250),value(ship,"ghostship_width",450)
	local qreach,sreach=hb.ab_range(hero,tor,1300),hb.ab_range(hero,ship,1000)
	for pass=1,2 do
		if ctx.wave_left and ctx.wave_left<=impact+0.25 then return end
		local group=targets(ctx,hx,hy,wait+lead,gap)
		local qx,qy=center(hx,hy,group,qr,qreach)
		if not qx then return end
		local landing={}
		for _,v in ipairs(group) do
			if (v.x-qx)^2+(v.y-qy)^2<=qr^2 then
				v.x,v.y=v.ex,v.ey
				landing[#landing+1]=v
			end
		end
		local x,y=center(hx,hy,landing,sr,sreach)
		if not x then return end
		local turn=pass==1 and turn_time(hero,x,y) or 0
		if turn>0.04 then
			impact,wait=impact+turn,wait+turn
		else
			local good,important,victims=0,false,{}
			for _,v in ipairs(landing) do
				if (v.x-x)^2+(v.y-y)^2<=(sr*0.9)^2 then
					local u=v.unit
					victims[u.npc]=true
					good=good+1
					if fight.elite(u) then important=true end
				end
			end
			local wheel=good==2 and fight.has_relic(hero,"captains_wheel")
				and hb.future_hits(ctx.units,x,y,300,impact)>=2
			if not important and ((good<3 and not wheel) or not precious_ok(ctx)) then return end
			local ok,cp,inst=hb.cast_pos(ship,x,y,ctx)
			if ok then
				local receipt=record(hero,ship,"R",impact,x,y,good)
				ctx.aim_log=string.format(" | R=(%.0f,%.0f) удар=%.2f с Q через %.2f с целей=%d",x,y,impact,wait,good)
				cp=cp+(impact-base)
				hb.ship={hero=hero,tag=ctx.tag,receipt=receipt,ab=ship,tor=tor,start=now,due=now+wait,
					deadline=now+impact-lead-0.08,hit=now+impact,x=x,y=y,r=sr,victims=victims}
			end
			return ok,cp,inst
		end
	end
end

function fight.ship_pending(hero,tag,window)
	local p=hb.ship
	if not p or p.hero~=hero or p.tag~=tag then return false end
	local t=GameRules.GetGameTime()
	return t>=p.start and t<=p.deadline and (not window or t+window>=p.due)
end

function hb.kunkka(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units

	if ctx.dodge_only or ctx.exit_rush then return false end
	local tor=hb.find_ab(hero,{"kunkka_torrent","kunkka_torrent_dc"},allow_fn)
	local fired,cp,instant=combo(hero,ctx,allow_fn,hx,hy,tor)
	if fired~=nil then return fired,cp,instant end

	-- Torrent Storm (Scepter AoE on big pack/boss)
	-- X in this event forces a return. Never anchor a retreat, objective
	-- run, boss dodge or a position under pressure.
	if ctx.kiting and not (ctx.dodge_pending or ctx.breakout or ctx.trapped or ctx.spotlight or ctx.boss_fight or ctx.no_dash)
		and ctx.hp>=0.75 and ctx.mana>=0.45 and ctx.wave_left and ctx.wave_left>12
		and ctx.danger_fn and (ctx.danger_fn(hx,hy) or 0)<=0.1 and NPC.IsRunning(hero)
		and fight.has_relic(hero,"sea_legs") and not NPC.HasModifier(hero,"modifier_kunkka_x_marks_the_spot_dc")
		and hb.enemies_in(units,hx,hy,320)==0 and hb.enemies_in(units,hx,hy,800)>=3 then
		local mark=hb.find_ab(hero,{"kunkka_x_marks_the_spot_dc"},allow_fn)
		if mark and scope.has(hb.ab_beh(mark),scope.B_NO_TARGET) and hb.ready_ok(hero,mark,ctx) then
			return hb.cast_nt(mark,ctx)
		end
	end
	local ts = hb.find_ab(hero, {"kunkka_torrent_storm"}, allow_fn)
	if ts and not ctx.dodge_pending and (not ctx.wave_left or ctx.wave_left>2)
		and hb.ready_ok(hero,ts,ctx) and precious_ok(ctx) then
		local x, y, sc, hits = fight.best_circle(hx, hy, units, 750, 1100, 0.5, ctx.focus)
		if x and (hits >= 4 or sc >= 3.8) then
			return hb.cast_pos(ts, x, y, ctx)
		end
	end

	-- Torrent (with Tiny Boat souvenir automatically sends a mini-Ghostship too!)
	if tor and hb.ready_ok(hero, tor, ctx) then
		local ok,cast,inst=aim_torrent(hero,ctx,tor,hx,hy)
		if ok then return ok,cast,inst end
	end

	-- Tidal Wave (Shard knockback wave)
	local tw = hb.find_ab(hero, {"kunkka_tidal_wave"}, allow_fn)
	if tw and not fight.ship_pending(hero,ctx.tag) and not fight.kunkka_wave_blocked(hero) and hb.ready_ok(hero, tw, ctx) then
		local x, y, sc, hits = fight.best_line(hx, hy, units, 550, 1100, 700, 0.2, ctx.focus)
		if x and (hits >= 2 or sc >= 2.4) then
			return hb.cast_pos(tw, x, y, ctx)
		end
	end

	return false
end

hb.DISPATCH.kunkka = hb.kunkka
end
