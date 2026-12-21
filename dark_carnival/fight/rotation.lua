return function(scope)
local origin, fight, dist, has = scope.origin, scope.fight, scope.dist, scope.has
local B_UNIT, attack_damage, B_POINT, B_NO_TARGET = scope.B_UNIT, scope.attack_damage, scope.B_POINT, scope.B_NO_TARGET
local fighting_range, MUTED, mark, cast_route_ok = scope.fighting_range, scope.MUTED, scope.mark, scope.cast_route_ok
local disabled, __hero_channel_like, sent, chakram_spot = scope.disabled, scope.__hero_channel_like, scope.sent, scope.chakram_spot
local inv_reset_mem, shell_mem, item_is_active, gate = scope.inv_reset_mem, scope.shell_mem, scope.item_is_active, scope.gate
local cast_friendly_item, cast_point, circle_score, worth = scope.cast_friendly_item, scope.cast_point, scope.circle_score, scope.worth
local special, ROLE_RANK, clone_spell, B_TOGGLE = scope.special, scope.ROLE_RANK, scope.clone_spell, scope.B_TOGGLE
local B_HIDDEN, motion = scope.B_HIDDEN, scope.motion

local receipts={}
fight.brain_resets[1] = function()
    receipts={}
    local shared=scope.use("assets.dc_shared")
    shared.static_watch,shared.static_hits=nil,nil
	fight.meteor,fight.meteor_watch=nil,nil
	for id in pairs(sent) do sent[id] = nil end
	for id in pairs(chakram_spot) do chakram_spot[id] = nil end
	inv_reset_mem(0)
	scope.reset_bex()
	shell_mem.self_at, shell_mem.ally, shell_mem.last_seen = -99, {}, 0
end

-- The normal item path and Arc Warden's instant burst share this check.
function fight.refresh_followup(ctx,ab)
	if ctx.enabled and not ctx.enabled(ab) then return false end
	if ctx.boss_fight and not fight.boss_available(ctx.boss_u) then return false end
	if not ctx.refresh_boss then return true end
	if ctx.free_window then return false end
	return not (ctx.kiting or ctx.exit_rush or ctx.spotlight or ctx.dodge_only or ctx.dodge_pending)
		and ctx.refresh_boss(ctx,ab)
end

local function refresh_worth(hero,item,ctx)
	local left=fight.order_mana(hero,ctx)-(Ability.GetManaCost(item) or 0)
	for i = 0, 5 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and scope.hb.valid_ab(ab) and Ability.IsUltimate(ab) and Ability.GetLevel(ab)>0
			and not Ability.IsHidden(ab) and (not Ability.IsActivated or Ability.IsActivated(ab)~=false)
			and Ability.GetCooldown(ab)>10 and left>=(Ability.GetManaCost(ab) or 0)
			and fight.refresh_followup(ctx,ab) then return true end
	end
	return false
end

-- Use one item from the shared table (or an auto-inferred active mode item). True when an order went out.
---@param item CAbility
---@param ctx CarnivalFightCtx
---@return boolean
-- Preserve the pending step. Unit/ground orders, even on self, can replace
-- movement. Panic saves and displacement are handled by the dodge solver.
local function safe_moving_item(item, name, spec, beh)
	if not has(beh, B_NO_TARGET) or has(beh,B_UNIT) or has(beh,B_POINT) or has(beh,128) then return false end
	if not has(beh,2048) and (Ability.GetCastPoint(item) or 0)>0 then return false end
	if spec.role=="heal" or spec.when=="sprint" then return true end
	if name=="item_mask_of_madness" or name=="item_dc_mask_of_madness"
		or name=="item_satanic" or name=="item_dc_satanic" or name=="item_mjollnir"
		or name=="item_flicker" or name=="item_dc_explosive_spring" then return false end
	if spec.role~="buff" then return false end
	return spec.when=="team_hurt" or spec.when=="hurt" or spec.when=="bloodstone"
		or spec.when=="chase" or spec.when=="danger" or spec.when=="close_danger"
end

-- Berserk silences the owner and removes armor. Require a real attack window
-- before trading away escape spells, especially when an Armlet inflates HP.
local function can_berserk(hero,ctx)
	if ctx.kiting or ctx.trapped or ctx.exit_rush or ctx.skip_solar or ctx.dodge_pending or (ctx.wave_left and ctx.wave_left<=7)
		or ctx.dodge_only or ctx.last_hit or (ctx.hp or 0)<0.58 or NPC.IsStunned(hero)
		or NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_DISARMED)
		or NPC.HasModifier(hero,"modifier_item_mask_of_madness_berserk") then return false end
	local unit=NPC.GetUnitName(hero) or ""
	if unit:find("venomancer",1,true) or unit:find("snapfire",1,true) or unit:find("largo",1,true)
		or unit:find("crystal_maiden",1,true) then return false end
	local hx,hy=origin(hero)
	if ctx.danger_fn and (ctx.danger_fn(hx,hy) or 0)>0 then return false end
	local sb=unit:find("spirit_breaker",1,true)
	local range=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
	local pressure,viable,heavy=0,0,false
	for _,u in ipairs(ctx.units) do
		if u.visible~=false and not u.decoy and not u.attack_only and not u.prio_destroy and (u.hp or 0)>0 then
			local dx,dy=u.x-hx,u.y-hy
			local d2=dx*dx+dy*dy
			if d2<385*385 then
				pressure=pressure+1
				if pressure>=5 or (pressure>=3 and ctx.hp<0.76) then return false end
			end
			local reach=range+math.min(70,u.hull or 0)
			if d2<=reach*reach and (dx+0.32*(u.vx or 0))^2+(dy+0.32*(u.vy or 0))^2<=(reach+22)^2
				and u.npc and Entity.IsAlive(u.npc) then
				viable=viable+1
				if (u.hits_to_kill or (u.hp/math.max(1,attack_damage(hero))))>=3 then heavy=true end
			end
		end
	end
	if not heavy and viable<2 then return false end
	if sb then
		if NPC.HasModifier(hero,"modifier_spirit_breaker_charge_of_darkness")
			or NPC.HasModifier(hero,"modifier_spirit_breaker_charge_of_darkness_dc") then return false end
		for _,suffix in ipairs({"bulldoze","nether_strike"}) do
			local key="spirit_breaker_"..suffix
			local ab=NPC.GetAbility(hero,key.."_dc") or NPC.GetAbility(hero,key)
			if ab and Ability.GetLevel(ab)>0 and (Ability.GetCooldown(ab) or 0)<5.9
				and (NPC.GetMana(hero) or 0)>=(Ability.GetManaCost(ab) or 0) then return false end
		end
	end
	return true
end

-- Meteor Hammer and Starforge share the same channel and item cooldown.
-- Protect only a confirmed channel (or its short order acknowledgement).
function fight.meteor_wait(hero,t)
	local a=fight.meteor
	if not a or a.hero~=hero then return false end
	if t>=a.at and t<a.until_t and Entity.IsAlive(hero) then
		if NPC.IsChannellingAbility(hero) then a.active=true;return true end
		if not a.active and t-a.at<0.24 then return true end
	end
	fight.meteor=nil
	return false
end

-- Observe only the bot's own casts. This is a sample of the area before
-- impact, not a damage event. Never infer an empty hit from a late frame.
function fight.observe_meteor(hero,t,report)
	local a=fight.meteor_watch
	if not a then return end
	local age=t-a.at
	local function finish(msg)
		fight.meteor_watch=nil
		if report and msg then report("ITEM","meteor_result:"..a.name,a.name.." · "..msg,0) end
	end
	if a.hero~=hero or age<0 or age>a.channel+a.fall+1.5 then return finish() end
	local active=NPC.IsChannellingAbility(hero)
	if not a.start then
		if not active then
			if age>0.38 then return finish("подготовка не подтверждена") end
			return
		end
		if age>0.45 then return finish() end
		a.start=t
	end
	if not a.impact then
		if active and Entity.IsAlive(hero) then return end
		local elapsed=t-a.start
		if elapsed<a.channel-0.18 then
			return finish(string.format("подготовка прервана через %.2f с",elapsed))
		end
		a.impact=math.min(t,a.start+a.channel)+a.fall
	end
	local left=a.impact-t
	if left>0.12 then return end
	if left<=0 then return finish("нет кадра перед падением") end
	local n,hp=0,0
	for _,u in ipairs(fight.enemies(hero,a,a.radius)) do
		if u.visible~=false and not (u.decoy or u.attack_only or u.immune) and u.hp>0 then
			n,hp=n+1,hp+u.hp
		end
	end
	return finish(string.format("за %.0f мс до падения в круге %d живых, ~%.0f HP, прогноз %d",left*1000,n,hp,a.hits))
end

function fight.meteor_cast(item,ctx,range)
	local hero=ctx.hero
	local t=GameRules.GetGameTime()
	if ctx.dodge_only or ctx.dodge_pending or ctx.trapped or ctx.kiting or ctx.exit_rush or ctx.skip_solar
		or ctx.meteor_block or (ctx.hp or 1)<0.43 or fight.meteor_wait(hero,t) or fight.busy(hero)
		or (fight.cm_field_active and fight.cm_field_active(hero)) or fight.largo_active(hero) then return false end
	local channel=special(item,{"max_duration"})
	if channel<=0 or channel>4 then channel=2 end
	if ctx.max_cast_point and ctx.max_cast_point<channel then return false end
	local land=special(item,{"land_time"})
	local delay=channel+(land>0 and land or 0.5)
	local radius=special(item,{"impact_radius","area_of_effect"})
	if radius<=0 then radius=400 end
	local hx,hy=origin(hero)
	if ctx.danger_fn and (ctx.danger_fn(hx,hy) or 0)>0.05 then return false end
	local reach=math.max(0,range-14)
	if reach<100 then return false end
	local pool={}
	local attack=attack_damage(hero)
	for _,u in ipairs(ctx.units) do
		if u.visible~=false and not (u.decoy or u.attack_only) and (u.hp or 1)>0 and u.npc and Entity.IsEntity(u.npc)
			and Entity.IsAlive(u.npc) and not Entity.IsDormant(u.npc) and NPC.IsVisible(u.npc) then
			local p=Entity.GetAbsOrigin(u.npc)
			local rooted=disabled(u.npc) or NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_ROOTED)
			local vx,vy=rooted and 0 or u.vx or 0,rooted and 0 or u.vy or 0
			local dx,dy=p.x-hx,p.y-hy
			local speed2=vx*vx+vy*vy
			local near=math.max(0,math.min(channel,-(dx*vx+dy*vy)/math.max(1,speed2)))
			local contact=u.ranged and 175 or math.max(225,math.min(340,(u.reach or 150)+78))
			if not rooted and (dx+near*vx)^2+(dy+near*vy)^2<contact^2 then return false end
			local hp=Entity.GetHealth(u.npc)
			local after=fight.expected_health(u,hp,t,delay)
			local heavy=u.big or u.hero or u.elite
			-- A first sighting has no velocity or damage history yet. Do not
			-- commit the whole channel to an apparently stationary wave.
			local track=u.track
			local observed=not track or not track.hp_observed or
				(track.npc==u.npc and t-track.hp_observed>=0.18 and t-track.hp_t<=0.38)
			local turning=not rooted and track and track.raw_x and track.raw_y and
				((track.raw_x-vx)^2+(track.raw_y-vy)^2)*delay^2>(radius*0.6)^2
			local enough=observed and not turning and after>math.max(120,attack*(heavy and 1.3 or 1.65))
				and (heavy or after>Entity.GetMaxHealth(u.npc)*0.20)
			if enough and not u.immune and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
				and speed2<=(radius*0.68)^2 and (dx+vx*delay)^2+(dy+vy*delay)^2<=(reach+radius-25)^2 then
				pool[#pool+1]={npc=u.npc,x=p.x,y=p.y,vx=vx,vy=vy,hull=u.hull or 24,weight=heavy and 4 or 1,
					strong=heavy,after=after}
			end
		end
	end
	if #pool==0 then return false end
	local x,y=fight.best_circle(hx,hy,pool,math.max(80,radius-45),reach,delay,nil,false,delay)
	if not x or dist(hx,hy,x,y)>reach+1 then return false end
	local hits,heavy,total=0,false,0
	for _,u in ipairs(pool) do
		if dist(x,y,u.x+u.vx*delay,u.y+u.vy*delay)<=radius-20 then
			hits,heavy,total=hits+1,heavy or u.strong,total+u.after
		end
	end
	if not heavy and hits<3 then return false end
	if ctx.tag=="dc_selfplay" then
		local haz=scope.use("assets.dc_hazard")
		local q=haz.query(hx,hy,t)
		if q.outside_safe or (q.danger>0 and q.min_tti<=channel+0.25) or haz.finale_channel_unsafe(hero,t)
			or haz.wheel_unresolved(hero,t) then return false end
	end
	if not cast_point(item,x,y,ctx) then return false end
	fight.meteor={hero=hero,at=t,until_t=t+channel+0.55}
	if ctx.tag=="dc_selfplay" then
		local _,name=fight.item_spec(item)
		fight.meteor_watch={hero=hero,name=name,at=t,channel=channel,fall=delay-channel,
			x=x,y=y,radius=radius,hits=hits}
	end
	ctx.meteor_hits,ctx.meteor_delay,ctx.meteor_hp,ctx.meteor_x,ctx.meteor_y=hits,delay,total,x,y
	return true
end

-- Keep a short receipt for active items with extra charges. A failed
-- order must never lock an item for its full buff duration.
local function receipt_id(it,target)
    -- Both copies of Mjollnir share the same buff on a recipient. Reserve
    -- that unit across casters while waiting for the server to apply it.
    local name=Ability.GetName(it)
    if name=="item_mjollnir" or name=="item_dc_mjollnir" then return -1-Entity.GetIndex(target) end
    return Entity.GetIndex(it)*65536+Entity.GetIndex(target)
end

local function charges(it)
    if Ability.GetCurrentCharges then
        local ok,n=pcall(Ability.GetCurrentCharges,it)
        if ok and type(n)=="number" and n>0 then return n end
    end
    return scope.item_charges(it)
end

local function receipt(item,target,duration)
    return {item=item,unit=target,at=GameRules.GetGameTime(),duration=duration,
        count=charges(item),cooldown=Ability.GetCooldown(item) or 0}
end

local function reserved(item,target)
    local idx=receipt_id(item,target)
    local row=receipts[idx]
    if not row or row.unit~=target or (idx>=0 and row.item~=item) then return false end
    local dt=GameRules.GetGameTime()-row.at
    if dt<0 or dt>=row.duration then receipts[idx]=nil return false end
    if row.spent then return true end
    if not Entity.IsEntity(row.item) then
        if dt<0.7 then return true end
        receipts[idx]=nil
        return false
    end
    if (Ability.GetCooldown(row.item) or 0)>row.cooldown+0.05 or charges(row.item)<row.count then
        row.spent=true
        return true
    end
    if dt<0.7 then return true end
    receipts[idx]=nil
    return false
end

local function active_on(unit,item)
    if fight.item_buff_active(unit,item) then
        -- A confirmed modifier is authoritative, including early dispels.
        local row=receipts[receipt_id(item,unit)]
        if row and row.unit==unit then receipts[receipt_id(item,unit)]=nil end
        return true
    end
    return reserved(item,unit)
end

local function sprint(item,beh,ctx)
    local hero=ctx.hero
    if not has(beh,B_NO_TARGET) or has(beh,B_UNIT) or has(beh,B_POINT) or has(beh,B_TOGGLE)
        or (not has(beh,2048) and (Ability.GetCastPoint(item) or 0)>0)
        or ctx.in_airlock or ctx.minigame or NPC.IsStunned(hero)
        or (not ctx.sprint_move and #ctx.units==0 and not NPC.IsRunning(hero) and not NPC.IsAttacking(hero))
        or active_on(hero,item) or fight.busy(hero) then return false end
    local duration=special(item,{"sprint_duration","duration","active_duration"})
    local row=receipt(item,hero,duration>0 and duration or 4)
    if ctx.double_order then
        if not ctx.double_order(item) then return false end
    elseif Ability.CastNoTarget(item,false,ctx.push==true,true,ctx.tag)==false then return false end
    receipts[receipt_id(item,hero)]=row
    mark(item)
    return true
end

-- Travel, attacks and dodges may bypass the ordinary combat rotation.
function fight.abyss_tick(hero,tag,moving)
    if not (moving or NPC.IsRunning(hero) or NPC.IsAttacking(hero)) then return false end
    local it=NPC.GetItem(hero,"item_slippers_of_the_abyss",false) or NPC.GetItem(hero,"item_dc_slippers_of_the_abyss",false)
    if not it or not Entity.IsEntity(it) then return false end
    for slot=0,5 do
        if NPC.GetItemByIndex(hero,slot)==it then
            return fight.use_item(it,{hero=hero,units={},tag=tag,sprint_move=moving,travel=true})
        end
    end
    return false
end

-- Value Static Charge by who can actually trigger it. A full-health front
-- liner with attackers is usually better than a wounded hero behind them.
local function static_charge(item,beh,ctx)
    if not has(beh,B_UNIT) or ctx.dodge_only or ctx.dodge_pending or ctx.exit_rush or ctx.spotlight then return false end
    local hero,t=ctx.hero,GameRules.GetGameTime()
    local hx,hy=origin(hero)
    local range=Ability.GetCastRange(item) or 0
    range=(range>0 and range or 800)+(NPC.GetCastRangeBonus(hero) or 0)
    local team=Entity.GetTeamNum(hero)
    local candidates,recipients={},{}
    local flags=Enum.ModifierState
    local shared=scope.use("assets.dc_shared")
    local function consider(a)
        if not (a and Entity.IsEntity(a) and Entity.IsAlive(a)) or Entity.IsDormant(a)
            or Entity.GetTeamNum(a)~=team or (NPC.IsIllusion and NPC.IsIllusion(a))
            or (flags.MODIFIER_STATE_INVULNERABLE and NPC.HasState(a,flags.MODIFIER_STATE_INVULNERABLE))
            or (flags.MODIFIER_STATE_OUT_OF_GAME and NPC.HasState(a,flags.MODIFIER_STATE_OUT_OF_GAME)) then return end
        local id=Entity.GetIndex(a)
        if recipients[id] then return end
        local x,y=origin(a)
        local blocked=dist(hx,hy,x,y)>range or active_on(a,item)
        local target={npc=a,x=x,y=y,blocked=blocked,score=0}
        candidates[#candidates+1]=target
        recipients[id]=target
    end
    consider(hero)
    for _,a in ipairs(fight.heroes()) do if a~=hero then consider(a) end end
    if #candidates==0 then return false end
    local confirmed=shared.static_hits
    if confirmed then
        for id,hit in pairs(confirmed) do
            if t<hit.at or t-hit.at>0.9 then confirmed[id]=nil
            else
                local a=recipients[hit.target_id]
                if a and a.npc==hit.unit then a.score=a.score+13 end
            end
        end
    end
    for _,u in ipairs(ctx.units) do
        local e=u.npc
        local valid=e and Entity.IsEntity(e)
        local hit=valid and confirmed and confirmed[Entity.GetIndex(e)]
        if valid and not (hit and hit.source==e) and Entity.IsAlive(e) and not Entity.IsDormant(e)
            and Entity.GetTeamNum(e)~=team and u.x and u.y then
            local attacking=NPC.IsAttacking(e)
            local reach=math.min(1200,math.max(145,u.reach or NPC.GetAttackRange(e) or 0))+72
            local fwd
            if attacking then
                local rot=Entity.GetRotation(e)
                if rot and rot.GetForward then fwd=rot:GetForward() end
            end
            -- One swing has one recipient. Include shielded and distant allies in
            -- this estimate so the same swing cannot spend a second charge.
            local victim,confidence,value
            for _,a in ipairs(candidates) do
                local dx,dy=a.x-u.x,a.y-u.y
                local d=math.sqrt(dx*dx+dy*dy)
                if d<=reach+80 then
                    local dot=(not fwd or d<5) and 1 or (dx*fwd.x+dy*fwd.y)/d
                    local closing=(u.vx or 0)*dx+(u.vy or 0)*dy>65*d
                    local strength
                    if attacking and d<=reach and dot>=0.76 then strength=10
                    elseif not attacking and (d<=math.min(335,reach) or closing) then strength=2.8 end
                    if strength then
                        local weight=strength+dot*3-d/reach+(closing and 0.3 or 0)
                        if not confidence or weight>confidence then
                            victim,confidence,value=a,weight,strength
                        end
                    end
                end
            end
            if victim then
                local scale=(u.big or u.caster_boss or u.hero) and 1.65 or 1
                victim.score=victim.score+value*scale
            end
        end
    end
    local pick,high
    for _,a in ipairs(candidates) do
        local frac=Entity.GetHealth(a.npc)/math.max(1,Entity.GetMaxHealth(a.npc))
        local score=a.score+math.max(0,1-frac)*1.5
        if not a.blocked and a.score>=2.5 and (not high or score>high)
            and cast_route_ok(ctx.tag,item,Entity.GetAbsOrigin(a.npc),hero) then pick,high=a.npc,score end
    end
    if not pick then return false end
    local duration=special(item,{"static_duration","static_charge_duration","duration"})
    local row=receipt(item,pick,duration>0 and duration or 12)
    if ctx.double_order then
        if not ctx.double_order(item,pick) then return false end
    elseif fight.target_order(ctx,item,pick)==false then return false end
    receipts[receipt_id(item,pick)]=row
    ctx.static_target=NPC.GetUnitName(pick)
    mark(item)
    return true
end

function fight.use_item(item, ctx)
	local hero = ctx.hero
	if ctx.free_window and not fight.fits_before_dodge(hero,item,ctx.free_window) then return false end
	local spec, name = fight.item_spec(item)
	if spec and spec.when=="static_charge" then scope.use("assets.dc_shared").static_watch=GameRules.GetGameTime()+2 end
	if not spec or NPC.HasState(hero, MUTED) or not Ability.IsCastable(item, fight.order_mana(hero,ctx)) then return false end
	local active, beh = item_is_active(item)
	if not active or (ctx.dodge_only and not safe_moving_item(item,name,spec,beh)) then return false end
	if name=="item_blade_mail" and fight.save_axe_call(hero,item,ctx) then return false end
	if name=="item_satanic" and not fight.can_drain(hero,ctx.units) then return false end
	if (name=="item_mask_of_madness" or name=="item_dc_mask_of_madness") and not can_berserk(hero,ctx) then return false end
	local idx = Entity.GetIndex(item)
	local last = sent[idx]
	if last then
		local dt = GameRules.GetGameTime() - last
		if dt < 0 then sent[idx] = nil elseif dt < 0.5 then return false end
	end
	if spec.when=="sprint" then return sprint(item,beh,ctx) end
	if spec.when=="static_charge" then return static_charge(item,beh,ctx) end
	if spec.role == "heal" then
		if not gate(spec, ctx, nil, item) then return false end
		return cast_friendly_item(item, beh, ctx, spec.when == "sustain_hp" or spec.when == "team_hurt")
	end
	if #ctx.units == 0 then return false end
	local hx, hy = origin(hero)
	local target = ctx.focus or fight.best_unit(hx, hy, ctx.units, 99999, 0, nil, false)
	local reserved=fight.boss_item(ctx,name)
	if reserved then
		target=ctx.boss_u
		if not fight.boss_available(target) then return false end
	end
	if not gate(spec, ctx, target, item) then return false end
	local role = spec.role
	local range = (Ability.GetCastRange(item) or 0) + (NPC.GetCastRangeBonus(hero) or 0)

	if role == "blink" then
		-- ESCAPE-ONLY (user: blinking face-first into the pack got the hero killed).
		-- Only while fleeing/kiting or on the brink of death; land on the far side of the enemy crowd,
		-- never toward it, and never on a contested landing zone. No forward-aggressive blinks, ever.
		local escape_mode = (ctx.kiting == true) or (ctx.trapped == true) or (ctx.hp or 1) <= 0.30
		if not escape_mode then return false end
		local sx, sy, sc = 0, 0, 0
		for _, u in ipairs(ctx.units) do
			local d2 = dist(hx, hy, u.x, u.y)
			if d2 < 950 then sx, sy, sc = sx + u.x, sy + u.y, sc + 1 end
		end
		if sc == 0 then return false end
		local cx, cy = sx / sc, sy / sc
		local away = math.atan(hy - cy, hx - cx)
		local blink_range = math.max(Ability.GetLevelSpecialValueFor(item, "blink_range", 1), 1200)
		local hop = math.min(blink_range, 1150)
		local x, y = hx + math.cos(away) * hop, hy + math.sin(away) * hop
		local contested = 0
		for _, u in ipairs(ctx.units) do
			if dist(x, y, u.x, u.y) < 550 then contested = contested + 1 end
		end
		if contested >= 2 then return false end
		return cast_point(item, x, y, ctx)
	elseif role == "toggle" then
		if Ability.GetToggleState(item) then return false end
		local iname = Ability.GetName(item) or ""
		if iname == "item_armlet" or iname == "item_berserkers_sabatons" then
			-- Yield toggling to any active external Armlet Abuse script
			if fight.ext_armlet_active and fight.ext_armlet_active(iname) then return false end
			if (ctx.hp or 1) < 0.22 then return false end
			if not target or dist(hx, hy, target.x, target.y) > math.max(fighting_range(ctx), 750) then return false end
		elseif iname == "item_revenants_brooch" then
			if (ctx.mana or 1) < 0.22 then return false end
		end
		if Ability.Toggle(item, false, ctx.push == true, true, ctx.tag)==false then return false end
		mark(item)
		return true
	elseif spec.when == "necronomicon" then
		-- The gate already checked nearby targets. A distant focus must not veto a local wave.
		return cast_friendly_item(item, beh, ctx, false)
	elseif role == "buff" or role == "self" then
		local max_d = (spec.when == "hurt" or ctx.hp < 0.65) and 1200 or math.max(fighting_range(ctx), 950)
		if not target or dist(hx, hy, target.x, target.y) > max_d then return false end
		return cast_friendly_item(item, beh, ctx, role == "self" and (spec.when == "hurt" or spec.when == "danger"))
	elseif role == "aoe" then
		local radius = spec.key and Ability.GetLevelSpecialValueFor(item, spec.key, 1) or 0
		if radius <= 0 then radius = 500 end
		local score, hits = circle_score(ctx.units, hx, hy, radius, 0)
		if not worth(score, hits, ctx) then return false end
		if has(beh, B_POINT) and not has(beh, B_NO_TARGET) then
			local x, y = fight.best_circle(hx, hy, ctx.units, math.max(radius, 180), math.max(range, 250), 0, ctx.focus)
			return x ~= nil and cast_point(item, x, y, ctx)
		end
		if Ability.CastNoTarget(item, false, ctx.push == true, true, ctx.tag)==false then return false end
		mark(item)
		return true
	elseif role == "ground" then
		if spec.meteor then return fight.meteor_cast(item,ctx,range) end
		local radius = math.max((spec.key and Ability.GetLevelSpecialValueFor(item, spec.key, 1)) or special(item, {"radius", "area_of_effect", "impact_radius"}), 180)
		local x, y, score, hits = fight.best_circle(hx, hy, ctx.units, radius, math.max(range, 250), 0, ctx.focus)
		if not x or not worth(score, hits, ctx) then return false end
		return cast_point(item, x, y, ctx)
	elseif role == "midas" then
		local best_u, best_hp = nil, -1
		local lim = range>0 and range or 550
		for _, c in ipairs(ctx.units) do
			if not c.big and not c.hero and fight.volley_target(c) and not fight.reflecting(hero,c.npc)
				and dist(hx, hy, c.x, c.y) <= lim and (c.hp or 0) > best_hp then
				best_u, best_hp = c, c.hp or 0
			end
		end
		if not best_u then return false end
		if not cast_route_ok(ctx.tag, item, Entity.GetAbsOrigin(best_u.npc)) then return false end
		if fight.target_order(ctx,item,best_u.npc)==false then return false end
		mark(item)
		return true
	elseif role == "disable" or role == "nuke" or role == "pull" then
		-- Mode-reworked items like item_dc_minotaur_horn may be NO_TARGET self-buffs instead of unit disables
		if has(beh, B_NO_TARGET) and not has(beh, B_UNIT) then
			if not target or dist(hx, hy, target.x, target.y) > math.max(fighting_range(ctx), 950) then return false end
			if Ability.CastNoTarget(item, false, ctx.push == true, true, ctx.tag)==false then return false end
			mark(item)
			return true
		end
		-- An unreachable or reflecting focus must not hide a second legal target.
		-- A positive distance allowance here can make the hero walk into a hazard.
		if role=="pull" and (ctx.dodge_pending or ctx.no_dash or ctx.exit_rush or ctx.kiting or ctx.spotlight) then return false end
		local function eligible(u)
			if not u or u.visible==false or u.decoy or u.immune or u.attack_only or u.prio_destroy
				or (u.hp or 0)<=0 or (role~="nuke" and not (u.big or u.hero or u.elite))
				or (spec.when=="hero" and not u.hero) or not fight.live_target(hero,u.npc) then return false end
			local x,y=origin(u.npc)
			local d=dist(hx,hy,x,y)
			if d>range then return false end
			if role=="disable" then return not disabled(u.npc) and not (u.hero and fight.bex_is_mad(u.npc)) end
			if role=="pull" then return d>fighting_range(ctx) and fight.safe_dash(ctx,x,y) end
			return u.big or u.hp>attack_damage(hero)*1.2
		end
		local u=target
		if not eligible(u) then
			if reserved then return false end
			u=nil
			for _,v in ipairs(ctx.units) do
				if v~=target and (not u or (v.weight or 1)>(u.weight or 1)) and eligible(v) then u=v end
			end
		end
		if not u then return false end
		if not cast_route_ok(ctx.tag, item, Entity.GetAbsOrigin(u.npc)) then return false end
		if fight.target_order(ctx,item,u.npc)==false then return false end
		mark(item)
		return true
	elseif role == "refresh" then
		if not ctx.big or not refresh_worth(hero,item,ctx) then return false end
		if Ability.CastNoTarget(item, false, ctx.push == true, true, ctx.tag)==false then return false end
		mark(item)
		return true
	end
	return false
end

-- The equipped items the caller allows, in the order a fight should use them.
---@param hero CHero
---@param allowed fun(name: string, spec?: table): boolean
---@return CAbility[]
function fight.items_in_order(hero, allowed)
	local list = {}
	for slot = 0, 5 do
		local item = NPC.GetItemByIndex(hero, slot)
		if item then
			local spec, name = fight.item_spec(item)
			if spec and name and allowed(name, spec) then
				list[#list + 1] = {item = item, rank = ROLE_RANK[spec.role] or 5, slot = slot}
			end
		end
	end
	-- Also check neutral item slot (16) for activatable neutral relics/items (e.g. Loomkeeper's Chausses / Shukuchi)
	local neutral = NPC.GetItemByIndex(hero, 16)
	if neutral then
		local spec, name = fight.item_spec(neutral)
		if spec and name and allowed(name, spec) then
			list[#list + 1] = {item = neutral, rank = ROLE_RANK[spec.role] or 5, slot = 16}
		end
	end
	table.sort(list, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.slot < b.slot
	end)
	local out = {}
	for i, e in ipairs(list) do out[i] = e.item end
	return out
end

-- Spells the hero can actually press, in slot order (talents, stat bonus and the event toys are skipped).
---@param hero CHero
---@return CAbility[]
-- Universal combo press order for EVERY hero:
--   2 = summons/clones, 3 = defensive buffs/saves/shells, 4 = debuffs & setups (Vacuum/Maledict/Ancient Seal/Boomerang/Gale/Plague/Call),
--   5 = single-target nukes/lockdowns, 6 = AoE/ground bursts, 7-8 = heavy ultimates.
function fight.combo_order(hero)
	local tc = GameRules.GetGameTime()
	local c = fight._combo_order
	if c and c.hero==hero and tc>=c.at and tc<c.until_t then return c.out end
	local raw = fight.hero_spells(hero)
	local scored = {}
	for i, ab in ipairs(raw) do
		local summon = clone_spell(ab)
		local info = fight.spell_info(ab)
		local kind = info and info.kind or nil
		local ab_nm = (Ability.GetName(ab) or ""):lower()
		local is_debuff = ab_nm:find("maledict", 1, true)
			or ab_nm:find("ancient_seal", 1, true)
			or ab_nm:find("vacuum", 1, true)
			or ab_nm:find("hunters_boomerang", 1, true)
			or ab_nm:find("venomous_gale", 1, true)
			or ab_nm:find("noxious_plague", 1, true)
			or ab_nm:find("gladiators_unite", 1, true)
			or ab_nm:find("berserkers_call", 1, true)
			or ab_nm:find("lil_shredder", 1, true)
			or ab_nm:find("solar_flare", 1, true)
			or ab_nm:find("the_calling", 1, true)
			or ab_nm:find("spectral_blast", 1, true)
			or ab_nm:find("amplify_damage", 1, true)
			or ab_nm:find("decrepify", 1, true)
			or ab_nm:find("radiant_bind", 1, true)
			or ab_nm:find("cosmic_horrors", 1, true)
		local phase
		if summon then
			phase = 2 -- clones fight on their own from the first second; cast them first, even the R-slot one
		elseif kind == "save" or kind == "self" or kind == "buff" or kind == "shell" or kind == "toggle" or kind == "chakra" then
			phase = 3
		elseif is_debuff then
			phase = 4 -- debuffs & setups strictly BEFORE nukes and damage ultimates
		elseif kind == "unit" or kind == "edict" or kind == "flames" then
			phase = 5
		elseif kind == "around" or kind == "ground" or kind == "line" then
			phase = 6
		else
			phase = 5
		end
		-- Transformation/buff/setup ults stay early; pure damage ults fire after debuffs
		if Ability.IsUltimate(ab) and not summon and kind ~= "buff" and not is_debuff then phase = phase + 2 end
		scored[#scored + 1] = {ab = ab, phase = phase, i = i}
	end
	table.sort(scored, function(a, b)
		if a.phase ~= b.phase then return a.phase < b.phase end
		return a.i < b.i
	end)
	local flat = {}
	for _, e in ipairs(scored) do flat[#flat + 1] = e.ab end
	fight._combo_order = {hero=hero, at=tc, until_t = tc + 0.5, out = flat}
	return flat
end

function fight.hero_spells(hero)
	local tc = GameRules.GetGameTime()
	local c = fight._hspells
	if c and c.hero==hero and tc>=c.at and tc<c.until_t then return c.out end
	local out = {}
	for i = 0, 23 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and scope.hb.valid_ab(ab) then
			local ok_n, name = pcall(Ability.GetName, ab)
			if ok_n and type(name) == "string" and not name:find("^special_bonus") and not name:find("^seasonal_") and not Ability.IsAttributes(ab) and not fight.skipped(name)
				and not (Ability.IsInnate(ab) and Ability.IsHidden(ab)) then
				-- Use dynamic runtime behavior (`from_static_data = false`) so souvenirs/affixes that turn a static
				-- passive (e.g. Axe's Counter Helix 3rd skill!) into an active pressable spell are detected & cast!
				local dflags = Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab) or 0
				local has_active = has(dflags, B_NO_TARGET) or has(dflags, B_POINT) or has(dflags, B_UNIT) or has(dflags, B_TOGGLE)
				local is_pass = Ability.IsPassive(ab, false) and not has_active
				if not is_pass and (not has(dflags, B_HIDDEN) or not Ability.IsHidden(ab)) then
					out[#out + 1] = ab
				end
			end
		end
	end
	fight._hspells = {hero=hero, at=tc, until_t = tc + 0.2, out = out}
	return out
end

---@param hero CHero
---@return boolean
function fight.busy(hero)
	if __hero_channel_like(hero) then return true end
	if NPC.HasModifier(hero, "modifier_spirit_breaker_charge_of_darkness")
		or NPC.HasModifier(hero,"modifier_spirit_breaker_charge_of_darkness_dc") then return true end
	for i = 0, 15 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and scope.hb.valid_ab(ab) and Ability.IsInAbilityPhase(ab) then return true end
	end
	return false
end

fight.dist = dist
fight.origin = origin
fight.motion = motion
return fight
end
