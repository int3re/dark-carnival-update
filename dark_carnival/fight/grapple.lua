return function(scope)
local G={}
local shared=scope.use("assets.dc_shared")
local H=scope.use("assets.dc_hazard")
local nav=scope.use("assets.dc_nav")
local state=Enum.ModifierState

local function value(a,k,fallback)
	local v=Ability.GetLevelSpecialValueFor(a,k)
	if v and v>0 then return v end
	return fallback
end

local function enabled(hero,a,claw)
	if not a or not Entity.IsAbility(a) or Ability.IsHidden(a) or not Ability.IsActivated(a)
		or (claw and Ability.GetLevel(a)<1) or not Ability.IsCastable(a,NPC.GetMana(hero))
		or Ability.IsInAbilityPhase(a) or Ability.GetCooldown(a)>0.01 then return false end
	return not NPC.HasState(hero,claw and state.MODIFIER_STATE_SILENCED or state.MODIFIER_STATE_MUTED)
end

local function ready(hero,t)
	return Entity.IsAlive(hero) and not NPC.IsStunned(hero) and not NPC.IsChannellingAbility(hero)
		and not NPC.HasState(hero,state.MODIFIER_STATE_ROOTED)
		and not (shared.player_driving and shared.player_driving(hero,t))
end

-- Some clients accept an order but the tree disappears before the cast.
-- Only wait for travel after cooldown, a charge spent, or the pull itself.
local pending
function G.cancel()
	pending=nil
end
function G.busy(hero,t)
	local p=pending
	if not p then return false end
	if p.hero~=hero or t<p.t or t>=p.finish or not Entity.IsAlive(hero)
		or (shared.player_driving and shared.player_driving(hero,t)) then
		pending=nil
		return false
	end
	if not p.confirmed then
		if (Entity.IsAbility(p.ab) and (Ability.GetCooldown(p.ab)>0 or
			(p.charges and (Ability.GetCurrentCharges(p.ab) or 0)<p.charges)))
			or NPC.HasModifier(hero,"modifier_item_harpoon_pull") then
			p.confirmed=true
		elseif t>=p.check then
			pending=nil
			if Log and Log.Write then Log.Write("[DC-Grapple] unconfirmed "..p.name) end
			return false
		end
	end
	return true
end

local function unit_live(hero,unit)
	local fight=scope.use("assets.dc_fight")
	return fight.live_target(hero,unit) and Entity.GetTeamNum(hero)~=Entity.GetTeamNum(unit)
		and not fight.reflecting(hero,unit) and not NPC.IsRunning(unit)
		and not NPC.HasState(unit,state.MODIFIER_STATE_MAGIC_IMMUNE)
		and not (NPC.GetUnitName(unit) or ""):find("roshan",1,true)
end

local function send(hero,t,b,tag)
	if not b or not ready(hero,t) or not enabled(hero,b.ab,b.claw) then return false end
	local charges=Ability.GetCurrentCharges and Ability.GetCurrentCharges(b.ab)
	local ok,sent
	if b.tree then
		if not nav.tree_active(b.target) then return false end
		local player=Players.GetLocal()
		if not player then return false end
		ok,sent=pcall(Player.PrepareUnitOrders,player,Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET_TREE or 7,
			b.target,b.point,b.ab,Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY,hero,false,false,false,true,tag)
	else
		if not unit_live(hero,b.target) then return false end
		ok,sent=pcall(Ability.CastTarget,b.ab,b.target,false,false,true,tag)
	end
	if not ok or sent==false then return false end
	local name=Ability.GetName(b.ab)
	pending={hero=hero,t=t,ab=b.ab,name=name,charges=charges,finish=t+b.eta+0.045,check=t+b.cast+0.14}
	if Log and Log.Write then
		Log.Write(string.format("[DC-Grapple] %s %s %s land=(%.0f,%.0f) eta=%.2f gain=%.2f",
			tag,name,b.tree and "tree" or "enemy",b.x,b.y,b.eta,b.gain))
	end
	return b
end

local function avoid(h) return h.sh~="tracking" end
local function safe(hero,pos,t,b,opts)
	local x,y=b.x,b.y
	local def={manual_roshan=opts.rosh,ms=opts.ms,hull=opts.hull}
	if not opts.driver.roshan_path(def,pos.x,pos.y,x,y) then return false end
	if not nav.traversable_xyz(x,y,pos.z,52) or nav.wall_blocked_xy(x,y,t)
		or not H.landing_in_light(x,y,b.eta) then return false end
	if opts.goal then
		-- The trunk itself can be impassable. Check the near edge and the way out.
		local dx,dy=opts.goal.x-x,opts.goal.y-y
		local len=math.max(1,math.sqrt(dx*dx+dy*dy))
		if len>100 and not (nav.traversable_xyz(x+dx*96/len,y+dy*96/len,pos.z,52)
			or nav.traversable_xyz(x+(dx-dy)*90/len,y+(dy+dx)*90/len,pos.z,52)
			or nav.traversable_xyz(x+(dx+dy)*90/len,y+(dy-dx)*90/len,pos.z,52)) then return false end
	end
	for _,e in ipairs(opts.enemies or {}) do
		if e.npc~=b.target and (e.x+(e.vx or 0)*b.eta-x)^2+(e.y+(e.vy or 0)*b.eta-y)^2
			<(e.heavy and 260 or 110)^2 then return false end
	end
	local function clear(px,py,dt)
		local q=H.query(px,py,t+dt,avoid,24)
		return q.danger<=0 and not q.outside_safe
	end
	if not clear(x,y,b.eta) or not clear(x,y,b.eta+0.24) then return false end
	local seg=H.eval_segment(pos.x,pos.y,x,y,t,b.length/b.travel,avoid,b.start)
	if seg.imminent_mid or seg.end_danger>0 or seg.outside_safe or seg.meteor_late or seg.wheel_hits then return false end
	if b.tree then
		-- Harpoon can reach the trunk, Kez stops just short. Cover both endpoints.
		local p=b.point
		if not clear(p.x,p.y,b.eta) or not clear(p.x,p.y,b.eta+0.24)
			or not opts.driver.roshan_path(def,pos.x,pos.y,p.x,p.y) then return false end
	end
	if opts.impact then
		local f=math.min(1,(opts.impact-b.start-0.045)/b.travel)
		if f<=0 or not clear(pos.x+(x-pos.x)*f,pos.y+(y-pos.y)*f,opts.impact) then return false end
	elseif shared.danger_at and (shared.danger_at(x,y) or 0)>0.25 then return false end
	return true
end

local function plan(hero,pos,t,a,claw,opts,best)
	if not enabled(hero,a,claw) then return best end
	local range=(Ability.GetCastRange(a) or 0)+(NPC.GetCastRangeBonus and NPC.GetCastRangeBonus(hero) or 0)-12
	if range<160 then return best end
	local speed=value(a,"projectile_speed",claw and 3000 or 2000)
	local cp=math.max(0,Ability.GetCastPoint(a,false) or 0)
	local duration=not claw and value(a,"pull_duration",0.30)
	local goal=opts.goal
	local function consider(target,p,tree)
		if not p or math.abs((p.z or pos.z)-pos.z)>130 then return end
		local dx,dy=p.x-pos.x,p.y-pos.y
		local dist=math.sqrt(dx*dx+dy*dy)
		if dist<160 or dist>range then return end
		local length
		if tree then
			length=dist-(claw and value(a,"land_distance",75) or 72)
		elseif NPC.IsRanged(hero) then
			length=dist*math.min(0.5,value(a,"pull_distance_pct",35)/100)
		else
			length=(dist-value(a,"min_distance",100))*0.5
		end
		if length<100 then return end
		local x,y=pos.x+dx*length/dist,pos.y+dy*length/dist
		local cast=opts.lat+cp+opts.face(hero,p.x,p.y,pos.z)
		local start=cast+dist/speed
		local travel=duration or length/value(a,"grapple_speed",1800)
		local eta=start+travel
		local gain=length/opts.ms-eta
		local score=gain+(tree and 0.45 or 0)
		if goal then
			local left=math.sqrt((goal.x-x)^2+(goal.y-y)^2)
			gain=(opts.distance-left)/opts.ms-eta
			if gain<0.16 or dist>opts.distance+50 or left>opts.distance-155 then return end
			score=gain
		elseif opts.impact and opts.impact<=start+0.045 then return end
		if best and best.score>=score then return end
		local b={target=target,point=p,tree=tree,x=x,y=y,length=length,ab=a,claw=claw,
			cast=cast,start=start,travel=travel,eta=eta,gain=gain,score=score}
		if safe(hero,pos,t,b,opts) then best=b end
	end
	local mask=Ability.GetTargetType and Ability.GetTargetType(a)
	if not mask or mask==0 or (mask & 64)~=0 then
		for _,tree in ipairs(nav.nearby_trees(pos,range)) do
			consider(tree.unit,tree.pos,true)
		end
	end
	if not goal and not claw then
		for _,e in ipairs(opts.enemies or {}) do
			if e.npc and not (e.is_anchor or e.heavy or e.channeling) and unit_live(hero,e.npc) then
				consider(e.npc,Entity.GetAbsOrigin(e.npc),false)
			end
		end
	end
	return best
end

function G.try(hero,pos,t,opts)
	if G.busy(hero,t) or not ready(hero,t) then return false end
	local best
	if opts.claw then best=plan(hero,pos,t,opts.claw,true,opts) end
	if opts.harpoon then best=plan(hero,pos,t,opts.harpoon,false,opts,best) end
	return send(hero,t,best,opts.tag)
end
return G
end
