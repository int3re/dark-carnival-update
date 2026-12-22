return function()
local E = {}
local TRAMPLE="dark_carnival_primal_beast_trample"

-- Some matches omit the client-side tether modifier. Refresh on each
-- confirmed damage tick (250 ms) but never turn one hit into a six-second zone.
function E.siphon(active,src,idx,p,t,hit)
	active["siphon_reach:"..idx]=nil
	local key="drain:"..idx
	local h=active[key]
	if not h or h.src_ent~=src or t<h.t0 or h.t_exp<t or not h.siphon then
		h={id=key,layer="cast",sh="zone",t=3,dt="magic",bkb=false,cc=false,dmax=1800,
			r=650,src_ent=src,source_idx=idx,break_tether=true,siphon=true,guarded=true,
			exact_tti=false,t0=t,t_hit=0,label="spirit_siphon",
			ability_name="dark_carnival_death_prophet_spirit_siphon"}
		active[key]=h
	end
	h.x,h.y,h.z=p.x,p.y,p.z or 0
	if hit then h.tick_until=t+0.42 end
	h.t_exp=math.max(h.tick_until or 0,t+0.12)
end

-- Keep ranged damage dealers just outside Siphon reach when the spell
-- is ready. This is positioning, not a confirmed projectile in coverage.
function E.siphon_reach(active,hero,npc,idx,p,hpos,t)
	local key="siphon_reach:"..idx
	local ab=NPC.GetAbility(npc,"dark_carnival_death_prophet_spirit_siphon")
	local healthy=Entity.GetHealth(hero)>0.58*Entity.GetMaxHealth(hero)
	local d2=(p.x-hpos.x)^2+(p.y-hpos.y)^2
	if d2>932^2 or active["drain:"..idx]
		or not (ab and Entity.IsAbility(ab)) or Ability.IsHidden(ab)
		or NPC.IsStunned(npc) or NPC.HasState(npc,Enum.ModifierState.MODIFIER_STATE_SILENCED)
		or NPC.HasState(npc,Enum.ModifierState.MODIFIER_STATE_HEXED)
		or (Ability.GetLevel(ab) or 0)<1 then
		active[key]=nil
		return
	end
	-- Cast range 500, wind-up 0.30s, tether breaks at 650. Once
	-- fighting at 188 units, a fixed 0.27s warning cannot avoid it.
	local cd=Ability.GetCooldown(ab) or 0
	local ranged=NPC.IsRanged(hero)
	local phase=Ability.IsInAbilityPhase(ab)
	local reach=ranged and (NPC.GetAttackRange(hero) or 0) or 0
	local ms=math.max(145,math.min(650,(NPC.GetMoveSpeed and NPC.GetMoveSpeed(hero)) or 330))
	local warn=math.max(0.27,math.min(1.70,0.18+(552-math.sqrt(d2))/ms))
	local prev=active[key]
	local retreat=prev and prev.src_ent==npc and t>=prev.t0 and t<=prev.t_exp and cd<=1.70 and d2<=567^2
	if not phase and ((cd>warn and not retreat) or (healthy and not ranged)
		or (healthy and reach<525 and d2>360^2 and not retreat)) then
		active[key]=nil
		return
	end
	local h=active[key]
	if not h or h.src_ent~=npc or t<h.t0 or t>h.t_exp then
		h={id=key,layer="guard",sh="zone",t=2,dt="magic",bkb=false,cc=false,dmax=0,
			r=healthy and 496 or 537,src_ent=npc,source_idx=idx,guarded=true,
			exact_tti=false,t_hit=0,precaution=true,siphon_reach=true,label="siphon_range"}
		active[key]=h
	end
	h.r=healthy and 496 or 537
	h.x,h.y,h.z,h.t0,h.t_exp=p.x,p.y,p.z or 0,t,t+0.18
end

function E.kidnap(active,hero,npc,idx,p,hpos,t,nearby)
	local key="kidnap:"..idx
	local h=active[key]
	local ab=NPC.GetAbility(npc,"dark_carnival_broodmother_kidnap")
	if (p.x-hpos.x)^2+(p.y-hpos.y)^2>710^2 or not (ab and Entity.IsAbility(ab))
		or NPC.IsStunned(npc) or NPC.HasState(npc,Enum.ModifierState.MODIFIER_STATE_SILENCED)
		or (Ability.GetLevel(ab) or 0)<1 or (Ability.GetCooldown(ab) or 0)>0.22 then
		active[key]=nil
		return
	end
	-- Melee can trade with an isolated mother, but not get dragged into
	-- a full wave. The 0.1s cast point leaves no time to walk out on cast.
	local melee=not NPC.IsRanged(hero) or NPC.GetAttackRange(hero)<350
	if melee and Entity.GetHealth(hero)>=Entity.GetMaxHealth(hero)*0.52 then
		local adds=0
		for i=1,nearby and #nearby or 0 do
			local u=nearby[i]
			if u~=npc and Entity.IsEntity(u) and Entity.IsAlive(u) and not Entity.IsDormant(u) then
				local q=Entity.GetAbsOrigin(u)
				local x,y=q.x-hpos.x,q.y-hpos.y
				if x*x+y*y<550^2 and not (NPC.GetUnitName(u) or ""):find("broodmother_egg",1,true) then
					adds=adds+1
					if adds>=3 then break end
				end
			end
		end
		if adds<3 then active[key]=nil;return end
	end
	if not h or h.src_ent~=npc or t<h.t0 or t>h.t_exp then
		h={id=key,layer="guard",sh="zone",t=2,dt="phys",bkb=true,cc=true,dmax=0,precaution=true,
			r=288,src_ent=npc,source_idx=idx,guarded=true,kidnap=true,
			exact_tti=false,t0=t,t_hit=0,label="kidnap_range"}
		active[key]=h
	end
	if not h.sample then h.vx,h.vy,h.sx,h.sy,h.sample=0,0,p.x,p.y,t
	else E.sample_motion(h,p,t) end
	h.sh,h.lead,h.t0="moving_unit",0.34,t
	h.r=melee and 348 or 288
	h.x,h.y,h.z,h.t_exp=p.x,p.y,p.z or 0,t+0.17
end

-- Give the player time to move away from the caster before multiple
-- wheels or balls reach the same spot. Real projectile checks remain active.
-- Estimate the landing from successive boss positions only while Bounce Attack is active.
-- The ball's fixed horizontal speed is not an estimate of the boss's speed.
local function boss_drop(active,h,p,t)
    local key="cog_drop:"..h.source_idx
    local prev=h.drop_sample
    if not h.bounce_until or t>h.bounce_until or not p.z then
        active[key],h.drop_sample=nil,nil
        return
    end
    local dt=prev and t-prev.t or 0
    if prev and dt>=0 and dt<0.035 then return end
    local sample={x=p.x,y=p.y,z=p.z,t=t}
    h.drop_sample=sample
    if not prev or dt<=0 or dt>0.25 then active[key]=nil;return end
    local floor=h.floor
    local height=p.z-floor
    if height<32 or height>2800 then active[key]=nil;return end
    sample.vz,sample.dt=(p.z-prev.z)/dt,dt
    local vx,vy=(p.x-prev.x)/dt,(p.y-prev.y)/dt
    if not prev.vz or vx*vx+vy*vy>1800^2 then active[key]=nil;return end
    local g=2*(prev.vz-sample.vz)/(dt+prev.dt)
    if g<500 or g>9000 then return end
    local vz=sample.vz-g*dt*0.5
    local left=(vz+math.sqrt(vz*vz+2*g*height))/g
    if left<=0 or left>1.45 then return end
    active[key]={id=key,label="cog_bounce_landing",layer="unit",sh="circle",r=232,
        x=p.x+vx*left,y=p.y+vy*left,z=floor,t0=t,t_hit=t+left,eta=t+left,t_exp=t+math.min(0.23,left+0.1),
        src_ent=h.src_ent,source_idx=h.source_idx,bounce=true,landing="marker",guarded=true,
        t=3,dt="magic",dmax=2500,cc=true,ability_name="dark_carnival_cogliacci_bounce_attack"}
end

function E.finale(active,hero,npc,idx,p,t,spell,hit)
	local wheel="dark_carnival_cogliacci_wheel_of_wonder"
	local ball="dark_carnival_cogliacci_bounce_attack"
	local key="cog_center:"..idx
	local h=active[key]
	if h and (h.src_ent~=npc or t<h.t0) then active[key],h=nil,nil end
	local volley=spell==wheel or spell==ball
	if not volley then
		for _,w in pairs(active) do
			if (w.wheel or w.wheel_warning or w.bounce) and w.x and w.y and (not w.t_exp or t<w.t_exp) then
				local elapsed=math.max(0,t-(w.t0 or t))
				local dx=w.x+(w.vx or 0)*elapsed-p.x
				local dy=w.y+(w.vy or 0)*elapsed-p.y
				local spent=w.wheel and w.sh=="capsule" and w.spd and w.dist and elapsed*w.spd>w.dist
				if not spent and dx*dx+dy*dy<=820^2 then
					volley=true
					break
				end
			end
		end
	end
	if not volley and (not h or t>=h.t_exp) then active[key]=nil;return end
	if not h then
		h={id=key,layer="guard",sh="zone",t=2,dt="pure",bkb=true,dmax=0,precaution=true,
			src_ent=npc,source_idx=idx,guarded=true,finale_center=true,
			exact_tti=false,t0=t,t_hit=0,label="cog_clearance"}
		active[key]=h
	end
	-- Bounce has six half-second waves. A hero hit by the first ball
	-- can spend a full second stunned before a walk order takes effect.
	if volley then
		local tail=hit and (spell==ball and 3.2 or 1.15) or 0.26
		h.t_exp=math.max(h.t_exp or 0,t+tail)
	end
	h.r=NPC.IsRanged(hero) and math.min(390,math.max(235,(NPC.GetAttackRange(hero) or 400)-125)) or 196
    -- Give the first bounce room before the ball or its landing decal is visible.
    if spell==ball and not hit then
        if not h.bounce_until or t>=h.bounce_until then
            h.floor=p.z or 0
            if World and World.GetGroundZ then
                local ok,z=pcall(World.GetGroundZ,p.x,p.y)
                if ok and type(z)=="number" then h.floor=z end
            end
        end
        h.bounce_until=t+0.9
    end
    boss_drop(active,h,p,t)
    if t<(h.bounce_until or 0) then
        h.r=math.max(h.r,410)
        h.t_exp=math.max(h.t_exp,h.bounce_until)
    end
	h.x,h.y,h.z=p.x,p.y,p.z or 0
end

-- Clearance from each finite branch of a frog's 17-degree fan.
-- A landing ahead of a slow shot can look safe while the shot is still in flight.
function E.fan_gap(h,x,y,t,hull)
	local age=math.max(0,t-(h.t0 or t))*(h.spd or 400)
	if age>(h.dist or 600) then return end
	local dx,dy=x-h.x,y-h.y
	local projection=dx*h.ux+dy*h.uy
	if projection<age-12 and age>0 then return end
	local reach=math.min(h.dist or 600,math.max(age,projection))
	return math.sqrt((dx-reach*h.ux)^2+(dy-reach*h.uy)^2)-(h.w or 110)-(hull or 24)-18
end

function E.urgent(h)
	return h and (h.smash_ready or h.ice_aim or h.frog_fan or h.landing=="frog" or h.frost_aura or h.finale_center or h.siphon_reach or h.siphon or h.kidnap or h.swipe_reach or h.trample or h.pulverize or h.kick or h.flop_ready or h.flop or h.volley or h.burn or h.bounce or h.hammer or h.lob or h.acid or h.gaoler or h.flame or h.time_field)
end

-- Time Zone has a 375 radius and 45 degree yaw. Use its four faces as
-- conservative exits. A circle alone declares the corners safe too early.
local diagonal=math.sqrt(0.5)
function E.time_gap(h,x,y,hull)
	return (math.abs(x-h.x)+math.abs(y-h.y))*diagonal-h.r-hull
end

function E.time_edges(h,x,y,hull,add)
	local radius=h.r+hull+68
	for i=-1,1,2 do
		for j=-1,1,2 do
			local nx,ny=i*diagonal,j*diagonal
			local travel=radius-((x-h.x)*nx+(y-h.y)*ny)
			if travel>0 then
				local tx,ty=x+nx*travel,y+ny*travel
				add(tx,ty,880)
				if travel>80 then
					add(tx-ny*118,ty+nx*118,650)
					add(tx+ny*118,ty-nx*118,650)
				end
			end
		end
	end
end

local function clip_axis(a,d,r,lo,hi)
	if math.abs(d)<0.00001 then
		if math.abs(a)>r then return end
		return lo,hi
	end
	local x,y=(-r-a)/d,(r-a)/d
	if x>y then x,y=y,x end
	lo,hi=math.max(lo,x),math.min(hi,y)
	if hi>=lo then return lo,hi end
end

function E.time_path(h,x,y,dx,dy,t,turn,walk,hull,lag)
	local life=h.t_exp-t
	if life<=0 then return end
	local a,b=x-h.x,y-h.y
	local r=h.r+hull
	local lo,hi=clip_axis((a+b)*diagonal,(dx+dy)*diagonal,r,0,1)
	if not lo then return end
	lo,hi=clip_axis((a-b)*diagonal,(dx-dy)*diagonal,r,lo,hi)
	if not lo then return end
	local delay=turn+lag
	local gap=E.time_gap(h,x+dx,y+dy,hull)
	if lo<=0 then
		local exposed=math.min(life,delay+walk*hi)
		if hi>=1 and life>delay+walk then return 0,true,exposed,gap end
		return nil,false,exposed,(life>delay+walk and gap or nil)
	end
	local hit=delay+walk*lo
	if hit<life then return hit,hi>=1 and life>delay+walk,nil,(life>delay+walk and gap or nil) end
end

-- The jelly dies well before its burst particle exists. A confirmed pool
-- replaces only a nearby prediction. Overlapping pools keep separate timers.
-- Leave stationary samples where a Burning elite actually walked. Never
-- connect a teleport, a period in fog, or a reused entity index with fire.
function E.burning(active,tracks,npc,idx,p,t)
    local s=tracks[idx]
    if not s or s.npc~=npc or t<s.last or t-s.last>0.38 then
        s={npc=npc,last=t}
        tracks[idx]=s
    end
    s.last=t
    local prev=s.id and active[s.id]
    local d=prev and math.sqrt((p.x-prev.x)^2+(p.y-prev.y)^2)
    if d and d<76 then
        prev.t_exp=t+3.5
        return
    end
    local pieces=d and d<385 and math.ceil(d/104) or 1
    for i=1,pieces do
        local x,y=p.x,p.y
        if prev and i<pieces then
            x,y=prev.x+(x-prev.x)*i/pieces,prev.y+(y-prev.y)*i/pieces
        end
        local id="burning:"..idx..":"..math.floor(x/60)..":"..math.floor(y/60)
        active[id]={id=id,layer="ground",sh="zone",t=2,dt="magic",burn=true,guarded=true,
            source_idx=idx,label="elite_burning",ability_name="dark_carnival_elite_burning",
            r=120,x=x,y=y,z=p.z or 0,t0=t,t_hit=t,t_exp=t+3.5,trail=true}
        s.id=id
    end
end

function E.jelly(active,idx,p,t,radius,delay)
	local key="jelly:"..idx
	local old=active[key]
	if old and t>=old.t0 and t-old.t0<0.7 then return end
	-- Earliest possible detonation, never the midpoint of the random range.
	-- Keep the existing 15-unit buffer in addition to the hero hull.
	radius=type(radius)=="number" and radius>=330 and radius<=3000 and radius or 330
	delay=type(delay)=="number" and delay>0 and math.min(1.25,delay) or 1.25
	active[key]={id=key,layer="death",sh="circle",t=2,dt="magic",dmax=740,jelly=true,
		r=radius+15,x=p.x,y=p.y,z=p.z or 0,t0=t,t_hit=t+delay,t_exp=t+2.18,
		exact_tti=false,guarded=true,acid=true,source_idx=idx,label="jelly_burst",
		ability_name="dark_carnival_cosmic_jelly_acid_burst"}
end

function E.pool(active,h)
	if h.matched or not h.x or not h.y then return end
	local key,dist=nil,82^2
	for id,v in pairs(active) do
		if v.acid and v.layer=="death" and h.t0>=v.t0+0.9 then
			local d=(v.x-h.x)^2+(v.y-h.y)^2
			if d<dist then key,dist=id,d end
		end
	end
	if key then active[key]=nil; h.matched=true end
end

-- Pulverize has no cast point. During the short cooldown, an ordinary
-- approach is valid. Near readiness keep a buffer, then cover the slam area
-- while the beast channels. This is separate for every beast on the map.
function E.pulverize(active,npc,idx,p,t,channel)
	local key="grab:"..idx
	local name="dark_carnival_primal_beast_pulverize"
	local ab=NPC.GetAbility(npc,name)
	if not channel then
		if not ab or Ability.GetLevel(ab)<=0 or Ability.IsHidden(ab)
			or NPC.IsStunned(npc) or NPC.HasState(npc,Enum.ModifierState.MODIFIER_STATE_SILENCED)
			or NPC.HasState(npc,Enum.ModifierState.MODIFIER_STATE_HEXED)
			or (Ability.GetCooldown(ab) or 0)>0.42 or active["onslaught:"..idx]
			or NPC.IsChannellingAbility(npc) then
			active[key]=nil
			return false
		end
	end
	local h=active[key]
	if not h or h.src_ent~=npc or h.t_exp<t or t<h.t0 then
		h={id=key,layer="cast",sh="zone",guarded=true,pulverize=true,dt="magic",bkb=true,
			src_ent=npc,source_idx=idx,ability_name=name,t_hit=0,exact_tti=false}
		active[key]=h
	end
	h.x,h.y,h.z,h.t0,h.t_exp=p.x,p.y,p.z or 0,t,t+0.21
	h.precaution=not channel
	h.t,h.cc,h.dmax=channel and 3 or 2,channel,channel and 1200 or 0
	h.label=channel and "pulverize" or "pulverize_reach"
	if channel then
		-- The slam is a fixed 600-unit threat, even after a sprint.
		h.sh,h.r,h.vx,h.vy,h.lead,h.sample="zone",600,0,0,0,nil
	else
		local range=Ability.GetCastRange(ab) or 0
		h.r=(range>=300 and range<=500 and range or 400)+55
		local aura=active["aura:"..idx]
		h.sh,h.lead="moving_unit",0.48
		if aura and aura.trample and aura.src_ent==npc and t<aura.t_exp then
			h.vx,h.vy,h.lead=aura.vx,aura.vy,aura.lead
			h.sx,h.sy,h.sample=aura.sx,aura.sy,aura.sample
		elseif h.sample then
			E.sample_motion(h,p,t)
		else
			h.vx,h.vy,h.sx,h.sy,h.sample=0,0,p.x,p.y,t
		end
	end
	return true
end

-- Clearance for a cast or attack wind-up just after leaving Trample. The
-- damage area remains unchanged. This only postpones actions that lock feet.
function E.primal_close(list,x,y,t)
	for _,h in ipairs(list) do
		if (h.trample or h.pulverize) and t<h.t_exp then
			local dx,dy=h.x-x,h.y-y
			local vx,vy=h.vx or 0,h.vy or 0
			local dt=math.min(0.85,math.max(0,-(vx*dx+vy*dy)/math.max(1,vx*vx+vy*vy)))
			if (dx+vx*dt)^2+(dy+vy*dt)^2<(h.r+155)^2 then return true end
		end
	end
	return false
end

-- Keep one velocity sample per beast across the cast and the moving modifier.
function E.sample_motion(h,p,t)
	local dt=t-h.sample
	-- Duplicate origins in the same server update should not erase a rush.
	if (h.trample or h.pulverize or h.kidnap) and dt<0.105 and p.x==h.sx and p.y==h.sy then return end
	if dt>=0.033 then
		local vx,vy=(p.x-h.sx)/dt,(p.y-h.sy)/dt
		local speed2=vx*vx+vy*vy
		if dt>0.22 or speed2>850^2 or speed2<45^2 then
			vx,vy=0,0
		elseif h.vx*vx+h.vy*vy>0 then
			vx,vy=0.75*vx+0.25*h.vx,0.75*vy+0.25*h.vy
		end
		h.vx,h.vy,h.sx,h.sy,h.sample=vx,vy,p.x,p.y,t
	end
end

function E.trample(active,npc,idx,p,t,windup)
	local key="aura:"..idx
	local h=active[key]
	local live=NPC.HasModifier(npc,"modifier_primal_beast_trample")
		or NPC.HasModifier(npc,"modifier_dark_carnival_primal_beast_trample")
	if not live and not windup and not (h and h.starting and t<=h.starting) then
		active[key]=nil
		return
	end
	if not h or h.src_ent~=npc or t>h.t_exp or t<h.t0 then
		h={id=key,layer="cast",sh="moving_unit",trample=true,guarded=true,
			t=2,dt="magic",bkb=false,cc=false,dmax=510,r=330,lead=0.70,
			source_idx=idx,src_ent=npc,label="primal_trample",ability_name=TRAMPLE,
			vx=0,vy=0,sx=p.x,sy=p.y,sample=t,t_hit=0,exact_tti=false}
		active[key]=h
	end
	if live then h.starting=nil
	elseif windup then h.starting=h.starting or t+0.33 end
	E.sample_motion(h,p,t)
	h.x,h.y,h.z,h.t0,h.t_exp=p.x,p.y,p.z or 0,t,h.starting or t+0.22
	return true
end

-- Exact relative-motion test. Split at first movement, arrival and the
-- prediction horizon. A clean exit counts only the initial time spent
-- inside. Crossing back into the aura (even after stopping) is a hit.
function E.sweep(h,x,y,dx,dy,t,turn,walk,hull,lag)
	local age=math.max(0,math.min(h.lead,t-h.t0))
	local lead,start=h.lead-age,turn+lag
	local arrival=start+walk
	local finish=arrival+0.25
	local rx,ry=x-h.x-h.vx*age,y-h.y-h.vy*age
	local r=h.r+hull
	local initial=rx*rx+ry*ry<r*r
	local hit,exposure,clock=nil,0,0
	while clock<finish do
		local next_t=finish
		if start>clock then next_t=math.min(next_t,start) end
		if arrival>clock then next_t=math.min(next_t,arrival) end
		if lead>clock then next_t=math.min(next_t,lead) end
		local dt=next_t-clock
		local moving=clock>=start and clock<arrival and walk>0
		local vx=(moving and dx/walk or 0)-(clock<lead and h.vx or 0)
		local vy=(moving and dy/walk or 0)-(clock<lead and h.vy or 0)
		local a,b,c=vx*vx+vy*vy,rx*vx+ry*vy,rx*rx+ry*ry-r*r
		local enter,leave=0,0
		if a<0.0001 then
			if c<0 then leave=dt end
		elseif b*b>a*c then
			local root=math.sqrt(b*b-a*c)
			enter,leave=math.max(0,(-b-root)/a),math.min(dt,(-b+root)/a)
		end
		if enter<leave then
			if initial and clock+enter<=exposure+0.0001 then exposure=clock+leave
			else hit=hit or clock+enter end
		end
		rx,ry,clock=rx+vx*dt,ry+vy*dt,next_t
	end
	local gap=math.sqrt(rx*rx+ry*ry)-r
	if gap<0 or (hit and hit>=arrival) then return hit or 0,true,nil,gap end
	return hit,false,initial and exposure or nil,gap
end

-- Recheck the position at the actual impact. A straight walk may already
-- be underway, but reversing needs a fresh order and a full turn.
-- Flight between impacts. Use measured horizontal speed and compensate
-- for gravity over the sampling interval before solving z(t)=floor.
-- Use a short window of real samples. Do not mix the downward velocity
-- from the previous bounce, or an airborne heading, into the next roll.
function E.ball_landing(m,p,base,t,dt,vx,vy)
    local z,prev,old=p.z or 0,m.ball_z,m.airborne
    m.ball_z=z
    local floor=z-base
    local raw2=vx*vx+vy*vy
    local near=old and t>=old.t0 and t<old.t_exp and math.abs(t-old.eta)<=0.13
        and floor<=24 and (old.x-p.x)^2+(old.y-p.y)^2<=135^2
    if not prev or dt<0.035 or dt>0.22 or floor< -70 or floor>2900 then
        m.ball_history,m.ground_since,m.still=nil,nil,nil
        m.vx,m.vy=0,0
        return near and old or nil
    end
    local dz=z-prev
    if raw2<12^2 and math.abs(dz)<0.6 then
        m.still=(m.still or 0)+dt
        if m.still<0.105 then
            if old and t<old.t_exp then return old end
        else
            m.ball_history,m.ground_since=nil,nil
            m.vx,m.vy=0,0
        end
        return
    end
    dt=dt+(m.still or 0)
    if m.still then
        local scale=(dt-m.still)/dt
        vx,vy=vx*scale,vy*scale
        raw2=vx*vx+vy*vy
        m.still=nil
    end
    local ground=math.abs(floor)<=32 and math.abs(dz)<=12 and math.abs(prev-base)<=38
    local hist=m.ball_history
    if dt>0.24 or raw2>1050^2 or math.abs(dz)>5000*dt then
        m.ball_history,m.ground_since=nil,nil
        m.vx,m.vy=0,0
        return near and old or nil
    end
    local x0,y0=p.x-vx*dt,p.y-vy*dt
    -- Map positions arrive on server ticks. For lateral bounces the game
    -- advances 583 units/s, so travelled distance is a better clock than
    -- render time. A vertical drop uses its own gravity and measured time.
    local lateral=not ground and raw2>=270^2 and floor<=485
    local g=lateral and 2572 or 3000
    local phase=lateral and math.sqrt(raw2)*dt/583 or dt
    local vz=dz/phase-g*phase*0.5
    local turn=hist and hist.vx*vx+hist.vy*vy<0.86*math.sqrt(hist.speed2*raw2)
    if not hist or ground~=hist.ground or lateral~=hist.lateral or turn or t<=hist.t or t-hist.t>0.24
        or (not ground and math.abs(vz-hist.vz+g*phase)>440) then
        hist={ground=ground,lateral=lateral}
        m.ball_history=hist
        m.ground_since=nil
        if turn then old=nil end
    end
    local anchor=hist.anchor
    if not anchor or t-anchor.t>0.22 then
        anchor=hist.prev or {x=x0,y=y0,z=prev,t=t-dt}
        hist.anchor=anchor
    end
    hist.prev={x=x0,y=y0,z=prev,t=t-dt}
    hist.vx,hist.vy,hist.speed2,hist.t,hist.vz=vx,vy,raw2,t,vz
    local span=t-anchor.t
    if span>dt+0.001 then
        vx,vy=(p.x-anchor.x)/span,(p.y-anchor.y)/span
        local elapsed=lateral and math.sqrt(vx*vx+vy*vy)*span/583 or span
        if elapsed>0.01 then vz=(z-anchor.z)/elapsed-g*elapsed*0.5 end
    end
    local speed=math.sqrt(vx*vx+vy*vy)
    m.vx,m.vy=0,0
    if ground then
        if speed>=100 and (speed<=880 or span>=0.105) then
            local factor=speed>=260 and 500/speed or 1
            m.vx,m.vy=vx*factor,vy*factor
            m.ground_since=m.ground_since or t-dt
        else
            m.ground_since=nil
        end
        return near and old or nil
    end
    m.ground_since=nil
    if near then return old end
    if floor<22 or vz>1660 or vz< -4900 then return end
    if speed<80 then
        if dz>=0 then return end
        vx,vy=0,0
    else
        if turn or not lateral or speed<260 or floor+vz*vz/(2*g)>510 then return end
        if math.abs(dz)<0.8 then
            hist.flat=(hist.flat or 0)+dt
            if hist.flat>0.11 then return end
        else hist.flat=nil end
        local factor=583/speed
        vx,vy=vx*factor,vy*factor
    end
    local time=(vz+math.sqrt(vz*vz+2*g*floor))/g
    if time<=0 or time>1.48 then return end
    local eta=t+time
    local x,y=p.x+vx*time,p.y+vy*time
    if old and math.abs(old.eta-eta)<0.12 and (old.x-x)^2+(old.y-y)^2<96^2 then
        x,y=x*0.6+old.x*0.4,y*0.6+old.y*0.4
        eta=eta*0.6+old.eta*0.4
    end
    return {layer="unit",sh="circle",label="ball_landing",x=x,y=y,z=base,r=232,
		t=3,dt="magic",dmax=2500,cc=true,bounce=true,landing="marker",guarded=true,
		src_ent=m.ent,ability_name=m.spec.ability,exact_tti=false,t0=t,t_hit=eta,eta=eta,
		t_exp=math.min(t+0.21,eta+0.09)}
end

-- Only compact the frame snapshot. The particle and linear handle have
-- independent lifetimes. If one disappears, the other still supplies a lane.
local function compact(list,n,skip)
    local count=0
    for i=1,n do
        if not skip[i] then count=count+1;list[count]=list[i] end
    end
    return count
end

-- Each CP and projectile pair is stable across most updates. Reuse its
-- association only while both observations still agree in world space.
local function wheel_separation(a,b,x,y,t)
    if math.abs(a.spd-b.spd)>a.spd*0.02 or a.ux*b.ux+a.uy*b.uy<=0.9998 then return end
    local age=math.max(0,t-b.t0)
    local d2=(x-b.x-b.vx*age)^2+(y-b.y-b.vy*age)^2
    if d2<=28^2 then return d2 end
end

function E.merge_wheels(list,n,t)
    local skip={}
    local last
    for i=1,n do
        local b=list[i]
        if b.wheel and b.layer=="pt" and b.sh=="capsule" and b.x then
            b.fx_slot,b.fx_next=i,last
            last=i
        end
    end
    for i=1,n do
        local a=list[i]
        if a.wheel and a.layer=="lin" and a.x and a.vx then
            local dt=math.max(0,t-a.t0)
            local x,y=a.x+a.vx*dt,a.y+a.vy*dt
            local best=a.wheel_fx
            if not (best and best.fx_slot and best.fx_slot<=n and list[best.fx_slot]==best
                and wheel_separation(a,best,x,y,t)) then
                best=nil
                local j,cost=last,nil
                while j do
                    local b=list[j]
                    if b.fx_slot then
                        local d2=wheel_separation(a,b,x,y,t)
                        if d2 and (not cost or d2<cost) then best,cost=b,d2 end
                    end
                    j=b.fx_next
                end
                a.wheel_fx=best
            end
            if best then
                if a.unknown_range then
                    -- The generic projectile fallback ends after 1400u.
                    skip[i]=true
                else
                    a.ax,a.ay=best.ax,best.ay
                    skip[best.fx_slot]=true
                end
                best.fx_slot=nil
            end
        end
    end
    return compact(list,n,skip)
end

-- Reserve identified balls before assigning anonymous markers. An old
-- entity index by itself cannot associate impacts at opposite ends of
-- the arena. Allow 320ms at the observed 583u/s plus sampling error.
function E.merge_landings(list,n)
    local skip={}
    for pass=1,2 do
        for i=1,n do
            local a=list[i]
            if a.bounce and a.landing=="marker" and a.layer~="unit" and a.x and a.y and a.eta
                and ((pass==1)==(a.ball_index~=nil)) then
                local best,cost
                for j=1,n do
                    local b=list[j]
                    if b.label=="ball_landing" and b.eta and not skip[j] then
                        local same=a.ball_index and a.ball_index==b.source_idx
                        local dt=math.abs(a.eta-b.eta)
                        local d2=(a.x-b.x)^2+(a.y-b.y)^2
                        if (same and dt<=0.32 and d2<=220^2) or (not a.ball_index and dt<=0.16 and d2<=115^2) then
                            local score=d2+(dt*550)^2
                            if not cost or score<cost then best,cost=j,score end
                        end
                    end
                end
                if best then skip[best]=true end
            end
        end
    end
    return compact(list,n,skip)
end

-- Limit drawing to the part of the arena the hero can reach. Navigation
-- still gets all distinct live hazards, including ones behind the hero.
function E.show_ball(h,x,y,t,ms)
    local dx,dy=h.x-x,h.y-y
    local ahead=math.min(1.5,math.max(0,(h.eta or t)-t))
    if h.sh=="moving_unit" then
        local vx,vy=h.vx or 0,h.vy or 0
        local elapsed=math.max(0,t-(h.t0 or t))
        local limit=h.lead or 0.85
        if elapsed>limit or (h.t_exp and t>=h.t_exp) then return false end
        local at=math.max(elapsed,math.min(limit,-(vx*dx+vy*dy)/math.max(1,vx*vx+vy*vy)))
        dx,dy=dx+vx*at,dy+vy*at
        ahead=at-elapsed
    end
    return dx*dx+dy*dy<=((h.r or 210)+210+math.max(330,ms or 0)*ahead)^2
end

function E.impact_gap(h,x,y,dx,dy,t,turn,walk,hull,lag,dot)
	if not ((h.bounce or h.flop or h.lob or h.hammer or h.landing=="smash" or h.landing=="frog") and h.landing and h.eta and h.eta>=t) then return end
	local rx,ry=x-h.x,y-h.y
	local edge=(h.r or 225)+hull
	local eta=h.eta-t
	if rx*rx+ry*ry>(edge+math.sqrt(dx*dx+dy*dy)+120)^2 then return end
	if dot and dot>0.97 and turn<0.05 then lag=math.min(0.03,lag) end
	if dot and dot<0 then turn=math.max(turn,-dot*0.19) end
	local f=math.max(0,math.min(1,(eta-turn-lag-0.045)/math.max(0.001,walk)))
	-- The latest possible start is conservative only when leaving the
	-- impact. On approach the faster walk can be the dangerous one.
	if h.bounce and walk>0 and dx*dx+dy*dy>0 then
		local first=math.min(1,(eta-turn)/walk)
		local closest=-(rx*dx+ry*dy)/(dx*dx+dy*dy)
		f=math.max(f,math.min(first,closest))
	end
	local px,py=rx+dx*f,ry+dy*f
	return math.sqrt(px*px+py*py)-edge
end

-- Signed clearance in game units. A positive value means the whole hull
-- has crossed either a side or the outer arc of the one-shot swing.
function E.cleave_gap(h,px,py,hull)
	local x,y=px-h.x,py-h.y
	local fx,fy=h.fx or 1,h.fy or 0
	local a=h.ang or 1.22
	local forward,side=x*fx+y*fy,math.abs(x*fy-y*fx)
	local c,s=math.cos(a),math.sin(a)
	local r=math.sqrt(x*x+y*y)
	local edge=forward*c+side*s<=0 and r or side*c-forward*s
	-- The frog's hammer sweeps a disk around the end of the swing.
	-- Distance to a sector corner is radial outside the end of a side.
	if h.sweep_pad and edge>0 and forward*c+side*s>(h.r or 500) then
		local beyond=forward*c+side*s-h.r
		edge=math.sqrt(edge*edge+beyond*beyond)
	end
	return math.max(r-(h.r or 500),edge)-hull-(h.sweep_pad or 0)
end

function E.cleave(h)
	return h and h.sh=="cone" and (h.label=="cleave_warning" or h.cleave_ready
		or h.ability_name=="dark_carnival_sven_automaton_cleaving_strike"
		or h.ability_name=="dark_carnival_life_stealer_automaton_swipe"
		or h.ability_name=="dark_carnival_frog_shaman_swing")
end

-- Pulses continue after the first 0.7 seconds. A route that only clears
-- the current ring can still end inside the next pulse.
function E.shock_contact(h,x,y,dx,dy,t,turn,walk,hull,lag)
	local starts=h.started or h.t_hit
	if t>=h.ends then return end
	local arrival=turn+lag+walk
	local first=math.max(0,starts-t)
	local last=math.min(h.ends-t,math.max(first,arrival+0.22))
	local function gap(dt)
		local f=math.max(0,math.min(1,(dt-turn-lag)/math.max(0.001,walk)))
		local rx,ry=x+dx*f-h.x,y+dy*f-h.y
		return math.sqrt(rx*rx+ry*ry)-E.shock_radius(h,t+dt)-hull
	end
	local inside=gap(first)<0
	local exposure,contact
	if inside and first>0 then contact=first end
	local steps=math.max(1,math.min(32,math.ceil((last-first)/0.07)))
	for i=1,steps do
		local dt=first+(last-first)*i/steps
		local hit=gap(dt)<0
		if hit then
			if not inside and not contact then contact=dt end
			if inside and first==0 then exposure=dt end
		else
			inside=false
		end
	end
	local at_end=h.ends-t>arrival and gap(last)<0
	return contact or (at_end and math.max(first,arrival) or nil),at_end,exposure
end

function E.shock(active,npc,idx,p,t,channel)
	local id="cast:"..idx
	local h=active[id]
	if not h or not h.gaoler or h.src_ent~=npc or h.t0>t or t>=h.t_exp or (not channel and h.started) then
		h={id=id,layer="cast",gaoler=true,guarded=true,ability_name="dark_carnival_gaoler_shock",
			label="gaoler_shock",src_ent=npc,source_idx=idx,t0=t,t=3,dt="magic",dmax=1274,cc=false,bkb=false}
		active[id]=h
	end
	h.x,h.y,h.z=p.x,p.y,p.z or 0
	h.t_exp=t+(channel and 1.65 or 0.65)
	if channel then
		h.started=h.started or t
		h.sh,h.t_hit,h.exact_tti="zone",0,false
		h.ends=h.started+5.0
		-- While observations arrive, stay one pulse ahead of the current edge.
		local age=math.max(0,t-h.started)
		h.pulse=math.min(8,1+math.floor(age/0.70))
		h.r=345+80*math.min(8,h.pulse+1)
	else
		h.sh,h.t_hit,h.exact_tti="circle",h.t0+1.5,true
		h.ends,h.r=h.t_hit+5.0,425
	end
	return true
end

function E.shock_radius(h,t)
	local age=t-(h.started or h.t_hit)
	if age<0 then return h.r end
	return math.max(h.r,345+80*math.min(8,1+math.floor((age+0.12)/0.70)))
end

-- Find the edge of overlapping landings and burns in one step. A small
-- gap at the edge of a single marker can be inside the next marker.
-- The expanding rings also arrive as short-lived Plasma Field particles.
-- Fold a matching ring into its caster, but keep independent fields and
-- other wardens. The cast owns the time model even after a particle fades.
function E.shock_ring(active,ring,t)
	if not (ring.x and ring.y) then return false end
	local closest,dist=nil,96*96
	for _,h in pairs(active) do
		if h.gaoler and h.started and t<h.t_exp and t<h.ends and h.x then
			local d=(h.x-ring.x)^2+(h.y-ring.y)^2
			if d<dist and t>=h.started-0.1 and ring.t0>=h.t0-0.2
				and (not ring.src_ent or ring.src_ent==h.src_ent or d<=32*32) then
				closest,dist=h,d
			end
		end
	end
	if not closest then return false end
	if ring.r and ring.r>=280 and ring.r<=950 then
		closest.r=math.max(closest.r,ring.r+math.sqrt(dist)+18)
	end
	closest.ring_t=t
	return true
end

-- When a ball cuts across a burning trail, test both tangents to the
-- nearest patch. These are candidates only, still subject to full path checks.
function E.fire_tangents(list,hx,hy,hull,t,add)
	local x,y,r,d2
	for _,h in ipairs(list) do
		if h.burn and h.sh=="zone" and h.r and h.x and h.y and (not h.t_exp or t<h.t_exp) then
			local dx,dy=h.x-hx,h.y-hy
			local d=dx*dx+dy*dy
			local pad=h.r+hull+16
			if d>pad*pad and d<pad*pad+560*560 and (not d2 or d<d2) then
				x,y,r,d2=dx,dy,pad,d
			end
		end
	end
	if not d2 then return end
	local a=math.sqrt(d2-r*r)
	local reach=math.min(590,math.max(310,a+85))
	for side=-1,1,2 do
		local ux,uy=(x*a-y*r*side)/d2,(y*a+x*r*side)/d2
		add(hx+reach*ux,hy+reach*uy,430)
	end
end

function E.field_edges(list,hx,hy,hull,t,cosines,sines,add,ms)
	local nearby,shock={},false
	for i=1,#list do
		local h=list[i]
		if (h.burn or h.whip or h.gaoler or (h.bounce and h.landing)) and h.r and h.x and h.y
			and (not h.t_exp or t<h.t_exp) then
			local x,y,r=h.x-hx,h.y-hy,h.r+hull+62
			if x*x+y*y<(r+630)^2 then
				nearby[#nearby+1]={x=x,y=y,c=x*x+y*y-r*r,shock=h.gaoler and h}
				shock=shock or h.gaoler
			end
		end
	end
	if #nearby<2 and not shock then return end
	local limit=shock and 1240 or 680
	for i=1,#cosines,2 do
		local ux,uy=cosines[i],sines[i]
		local edge=0
		for pass=1,(shock and 6 or 3) do
			local old=edge
			for j=1,#nearby do
				local n=nearby[j]
				local along=n.x*ux+n.y*uy
				local c=n.c
				if n.shock then
					-- Include growth before we get there and a short margin to turn.
					local when=t+0.38+edge/math.max(100,ms or 325)
					local r=E.shock_radius(n.shock,when)+hull+78
					c=n.x*n.x+n.y*n.y-r*r
				end
				if edge*edge-2*edge*along+c<=1 then
					edge=math.max(edge,along+math.sqrt(math.max(0,along*along-c)))
				end
			end
			if edge==old or edge>limit then break end
		end
		if edge>0 and edge<=limit then
			edge=math.max(86,edge+4)
			add(hx+edge*ux,hy+edge*uy,shock and 880 or 750)
		end
	end
end

function E.candidates(h,hx,hy,hull,add)
	local ux,uy=h.vx,h.vy
	local speed=math.sqrt(ux*ux+uy*uy)
	local r=h.r+hull+((h.trample or h.swipe_reach or h.pulverize) and 132 or 74)
	if speed>45 then
		ux,uy=ux/speed,uy/speed
		local offset=(hy-h.y)*ux-(hx-h.x)*uy
		for s=-1,1,2 do
			local side=s*r-offset
			add(hx-uy*side,hy+ux*side,740)
			add(hx-uy*side-ux*120,hy+ux*side-uy*120,560)
		end
	end
	local x,y=h.x+h.vx*h.lead,h.y+h.vy*h.lead
	local dist=math.sqrt((hx-x)^2+(hy-y)^2)
	if dist>1 then add(x+(hx-x)*r/dist,y+(hy-y)*r/dist,620) end
end
-- Open Wounds is a half-second leap. The game specifies impact radius
-- and slow duration but no trail lifetime. Only avoid observed segments
-- briefly and never use this estimate to infer incoming damage.
function E.leap(H,active,npc,idx,p,t,casting)
	local s=H.leaps[idx]
	local z=p.z or 0
	if not s or s.unit~=npc or t<s.t or t-s.t>0.30 then
		s={unit=npc,x=p.x,y=p.y,z=z,t=t,seq=0}
		H.leaps[idx]=s
	end
	if casting then s.cast=t end
	local dt=t-s.t
	if dt<=0 then return end
	local dx,dy=p.x-s.x,p.y-s.y
	local len=math.sqrt(dx*dx+dy*dy)
	local up=z>s.z+22
	if s.stop and (t>s.stop or len>550 or (not up and len<dt*450)) then
		s.stop,s.cast=nil,nil
	end
	if not s.stop and len>12 and len<=550 and (up or len>780*dt) then
		local aim=up and s.cast and t-s.cast<0.24
		if not aim then
			for _,h in pairs(active) do
				if h.open_wounds and h.landing=="marker" and h.x and t<h.t_exp then
					local ax,ay=h.x-s.x,h.y-s.y
					local d=math.sqrt(ax*ax+ay*ay)
					if d<1150 and ax*dx+ay*dy>0.89*d*len then aim=true; break end
				end
			end
		end
		if aim then s.stop,s.px,s.py=t+0.52,s.x,s.y end
	end
	if s.stop then
		local a,b=p.x-s.px,p.y-s.py
		local d=math.sqrt(a*a+b*b)
		if d>=78 and d<=550 then
			local steps=math.ceil(d/110)
			for i=1,steps do
				local f=(i-0.5)/steps
				local x,y=s.px+a*f,s.py+b*f
				local covered=false
				for _,h in pairs(active) do
					if h.label=="wounds_ground" and (x-h.x)^2+(y-h.y)^2<=h.r^2 then covered=true; break end
				end
				if not covered then
					s.seq=s.seq+1
					local key="wounds:"..idx..":"..s.seq
					active[key]={id=key,layer="guard",sh="zone",open_wounds=true,wound_trace=true,
						guarded=true,precaution=true,t=2,dt="magic",cc=true,x=x,y=y,z=s.z,r=125,
						t0=t,t_hit=0,t_exp=t+0.90,label="wounds_trail",ability_name=H.wounds,source_idx=idx}
				end
			end
			s.px,s.py=p.x,p.y
		end
	else
		s.z=z
	end
	s.t,s.x,s.y=t,p.x,p.y
end

-- No carryover from ordinary movement or the relocation into/out of a
-- box. A valid range finder supplies the first heading. Later positions
-- are authoritative even when the guide was never delivered.
function E.ride_speed(npc)
	local base=1800
	if not npc or not Entity.IsEntity(npc) then return base end
	local ok,ab=pcall(NPC.GetAbility,npc,"dark_carnival_cogliacci_unicycle_move")
	if ok and ab then
		local read,s=pcall(Ability.GetLevelSpecialValueFor,ab,"speed")
		if read and type(s)=="number" and s>=1000 and s<=3000 then base=s
		else
			local got,lv=pcall(Ability.GetLevel,ab)
			if got and type(lv)=="number" and lv>=1 and lv<=6 then base=1200+100*lv end
		end
	end
	return base
end

function E.ride(active,m,p,t,fx,fy,known)
	local s=m.ride
	if not s or t<s.at or t-s.at>0.22 then
		local speed=E.ride_speed(m.ent)
		local axis,latest
		for k,h in pairs(active) do
			if h.cog_speed and (not h.src_ent or h.src_ent==m.ent or h.src_is_thinker) and h.beam_ready
				and t<h.t_exp and t>=(h.static_beam and h.t_hit-0.30 or h.t0) then
				local dx,dy=p.x-h.x,p.y-h.y
				local a=dx*h.ux+dy*h.uy
				if a>=-225 and a<=h.dist+225 and math.abs(dy*h.ux-dx*h.uy)<=225
					and (not latest or h.t0>latest) then axis,latest=h,h.t0 end
				-- The live modifier replaces its own old particle even if
				-- emergence was on a different line than the old marker.
				active[k]=nil
			end
		end
		if axis then fx,fy,known=axis.ux,axis.uy,true end
		s={x=p.x,y=p.y,at=t,base=speed}
		m.ride=s
		m.vx,m.vy=known and fx*speed or 0,known and fy*speed or 0
		return
	end
	local dt=t-s.at
	if dt<0.015 then return end
	local dx,dy=p.x-s.x,p.y-s.y
	local len=math.sqrt(dx*dx+dy*dy)
	if len<4 and dt<0.105 then return end
	if len>=4 and len<=dt*3850 then
		-- Once a real displacement exists, never blend it with an old
		-- heading. A repeated origin is a server sample, not a brake.
		local speed=math.max(s.base,math.min(3350,len/dt))
		if s.speed and dx*m.vx+dy*m.vy>0 then speed=math.max(s.base,0.65*speed+0.35*s.speed) end
		s.speed=speed
		m.vx,m.vy=dx*speed/len,dy*speed/len
	elseif len<4 then
		m.vx,m.vy=0,0
	else
		m.vx,m.vy=known and fx*s.base or 0,known and fy*s.base or 0
	end
	s.at,s.x,s.y=t,p.x,p.y
end

-- Only rank otherwise clear steps. The side daggers themselves are
-- registered separately as soon as actual projectiles become visible.
function E.scuttle_risk(h,x,y,dx,dy,t,turn,walk,hull)
	if not h.cog_speed or not h.beam_ready or walk<=0 then return 0 end
	local u,v=h.ux,h.uy
	local a,b=x-h.x,y-h.y
	local start,side=a*u+b*v,b*u-a*v
	local advance,slide=dx*u+dy*v,dy*u-dx*v
	local spacing=0.15*h.cog_speed
	local r=90+hull+16
	local lo=math.ceil(math.max(0,start+math.min(0,advance)-r)/spacing)
	local hi=math.floor(math.min(4500,h.dist,start+math.max(0,advance)+r)/spacing)
	local firing=(h.static_beam and h.t_hit or h.t0)-t
	local risk=0
	for k=lo,hi do
		local shot=firing+0.15*k
		local contact=shot
		for _=1,2 do
			local f=math.max(0,math.min(1,(contact-turn)/walk))
			contact=shot+math.abs(side+slide*f)/1100
		end
		if contact>=0 and (contact-shot)*1100<=1200+hull then
			local f=math.max(0,math.min(1,(contact-turn)/walk))
			risk=math.max(risk,r-math.abs(start+advance*f-spacing*k))
		end
	end
	return risk*24
end

return E
end
