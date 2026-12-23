return function(scope)
local hb, origin, fight, dist = scope.hb, scope.origin, scope.fight, scope.dist
local has, attack_damage, B_POINT, B_NO_TARGET = scope.has, scope.attack_damage, scope.B_POINT, scope.B_NO_TARGET
local mark, chakram_spot, special, CHAKRAMS = scope.mark, scope.chakram_spot, scope.special, scope.CHAKRAMS

local saw_names = {"shredder_chakram", "shredder_chakram_2", "shredder_twisted_chakram"}
local low_mana_saws = {saw_names[3],saw_names[1],saw_names[2]}

local function nearby_trees(hero, hx, hy, rng)
	local trees = scope.use("assets.dc_nav").nearby_trees(Entity.GetAbsOrigin(hero), rng, true)
	for _, tree in ipairs(trees) do
		tree.dx, tree.dy = tree.pos.x-hx, tree.pos.y-hy
	end
	return trees
end

local function clear_chain(trees, nx, ny, length, radius)
	for _, tree in ipairs(trees) do
		local along = tree.dx*nx + tree.dy*ny
		if along > 0 and along < length-1 and math.abs(tree.dx*ny-tree.dy*nx) <= radius then
			return false
		end
	end
	return true
end

local barrier_mod = "modifier_item_dark_carnival_relic_lifeline_chain_barrier"

local function recently_hit(unit)
	local hit = fight.press_hits and fight.press_hits[Entity.GetIndex(unit)]
	if not hit or hit.unit ~= unit then return false end
	local age = GameRules.GetGameTime()-hit.at
	return age >= 0 and age <= 1.25
end

-- The event button is POINT by default. Some builds add UNIT_TARGET at runtime.
-- For a point cast, aim where the ally will meet the outgoing hook.
local function ally_anchor(ally,hx,hy,cp,speed,rng)
	local x,y,vx,vy = scope.motion(ally)
	if dist(hx,hy,x,y)>rng then return end
	if not NPC.IsRunning(ally) then return x-hx,y-hy end
	local ms = NPC.GetMoveSpeed(ally) or 0
	if vx*vx+vy*vy < (ms*0.45)^2 or vx*vx+vy*vy > (ms*1.25)^2 then
		local fx,fy = hb.hero_forward(ally)
		if not fx then return end
		vx,vy = fx*ms,fy*ms
	end
	return hb.intercept({x=x,y=y,vx=vx,vy=vy},hx,hy,cp,speed,rng)
end

local function chain_plan(hero,ctx,ab,units,escape,near)
	local hx,hy = origin(hero)
	local lvl = math.max(1,math.min(4,Ability.GetLevel(ab)))
	local rng = hb.ab_range(hero,ab,600+150*lvl)
	local hook = special(ab,{"chain_radius"})
	if hook<=0 then hook=90 end
	local radius = special(ab,{"radius"})
	if radius<=0 then radius=225 end
	local speed = special(ab,{"speed"})
	if speed<=0 then speed=2000+200*lvl end
	local cp = Ability.GetCastPoint(ab,false) or 0.3
	local flags = hb.ab_beh(ab)
	local lifeline = fight.has_relic(hero,"lifeline_chain")
	local rig = fight.has_relic(hero,"whirlwind_rig")
	local exposed = lifeline and not hb.has_mod(hero,barrier_mod)
		and (near>=2 or (near>0 and ctx.hp<0.82) or recently_hit(hero))
	local trees = nearby_trees(hero,hx,hy,rng)
	local best
	local function consider(dx,dy,ally)
		local d = math.sqrt(dx*dx+dy*dy)
		if d < (ally and 90 or 200) or d > rng then return end
		local nx,ny = dx/d,dy/d
		local x,y = hx+dx,hy+dy
		-- Aim at the trunk, but check the reachable side of its blocked grid cell.
		local edge = ally and 0 or math.min(hook,80)
		local lx,ly = x-nx*edge,y-ny*edge
		local eta = cp+(2*d-edge)/speed
		local hits,score,land,gap,at_end = 0,0,0,math.huge,0
		for _,u in ipairs(units) do
			local ux,uy = u.x-hx,u.y-hy
			local along = math.max(0,math.min(d,ux*nx+uy*ny))
			local dt = cp+(d+along)/speed
			local vx,vy = u.vx or 0,u.vy or 0
			local px,py = ux+vx*dt,uy+vy*dt
			local sep = dist(lx,ly,u.x+vx*eta,u.y+vy*eta)
			gap = math.min(gap,sep,dist(lx,ly,u.x,u.y))
			if sep < 260 then land=land+1 end
			if sep < 325 then at_end=at_end+1 end
			along = px*nx+py*ny
			if along>=0 and along<=d and math.abs(px*ny-py*nx)<=radius then
				hits,score = hits+1,score+(u.weight or 1)
			end
		end
		local save,aid = false,0
		if ally and not hb.has_mod(ally,barrier_mod) then
			local hp = Entity.GetHealth(ally)/math.max(1,Entity.GetMaxHealth(ally))
			local pressure = hb.enemies_in(units,x,y,440)
			local hurt = recently_hit(ally)
			if hurt or pressure>=2 or (pressure>0 and (hp<0.90 or NPC.IsStunned(ally))) then
				save = true
				aid = 3+(1-hp)*6+math.min(3,pressure)+(hurt and 2 or 0)
			end
		end
		local value,reason
		if escape then
			if gap < 440 then return end
			value,reason = math.min(1000,gap)*0.01-d*0.001+aid,"escape"
		else
			local retreat = ctx.kiting or ctx.trapped or ctx.hp<0.50
			local burst = rig and at_end>=2
			local damage = hits>=2 or score>=2.8 or burst
			if retreat and (gap<330 or d<250) then return end
			if land>2 and not (land<=4 and ctx.hp>=0.70 and (burst or save or exposed)) then return end
			if not (damage or save or exposed) then return end
			-- A shield alone should not drag us away from the fight.
			if not (save or damage or retreat) and (d>575 or gap>475) then return end
			if ctx.last_hit and not save and not recently_hit(hero) then return end
			if ctx.hp<0.44 and not (exposed or save or retreat and gap>=440) then return end
			value = score+aid-land*0.65-d*0.001+(rig and at_end*1.25 or 0)
			reason = save and "ally" or (exposed and "barrier" or (burst and "rig" or "damage"))
		end
		if best and value<=best.value then return end
		if not clear_chain(trees,nx,ny,d,hook) then return end
		if not ally and ctx.danger_fn and (ctx.danger_fn(x,y) or 0)>0.25 then return end
		if not fight.safe_dash(ctx,lx,ly,escape,eta) then return end
		best={value=value,x=x,y=y,ally=ally,hits=hits,reason=reason,
			target=ally and has(flags,scope.B_UNIT),priority=escape or save or exposed or hits>=3 or (rig and at_end>=2)}
	end
	if lifeline and not fight.brawl then
		local team = Entity.GetTeamNum(hero)
		for _,a in ipairs(fight.heroes()) do
			if a~=hero and fight.live_target(hero,a) and Entity.GetTeamNum(a)==team
				and not (NPC.IsIllusion(a) or fight.is_double(a) or NPC.HasState(a,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)) then
				local dx,dy = ally_anchor(a,hx,hy,cp,speed,rng)
				if dx then consider(dx,dy,a) end
			end
		end
	end
	if has(flags,B_POINT) then
		for _,tree in ipairs(trees) do consider(tree.dx,tree.dy) end
	end
	return best
end

local function fire_chain(ctx,ab,plan)
	ctx.aim_log = string.format(" chain=%s anchor=%s hits=%d aim=(%.0f,%.0f)",plan.reason,
		plan.ally and NPC.GetUnitName(plan.ally) or "tree",plan.hits,plan.x,plan.y)
	if plan.target then return hb.cast_tgt(ab,plan.ally,ctx) end
	return hb.cast_pos(ab,plan.x,plan.y,ctx)
end

local function saw_target(hero, ctx, ab, units, focus, damage)
	local hx, hy = origin(hero)
	local speed = special(ab, {"speed","projectile_speed"})
	if speed <= 0 then speed = 900 end
	local radius = special(ab, {"radius","damage_radius"})
	if radius < 100 or radius > 600 then radius = 240 end
	local range = math.min(1080, hb.ab_range(hero,ab,1200))
	local cp = Ability.GetCastPoint(ab,false) or 0
	local delay = cp + math.min(range,dist(hx,hy,focus.x,focus.y))/speed
	local x,y
	-- Re-evaluate the cluster at its own flight time if it differs from the initial focus.
	for _=1,2 do
		x,y = fight.best_circle(hx,hy,units,radius,range,delay,focus)
		if not x then return end
		local actual = cp + dist(hx,hy,x,y)/speed
		local delta = math.abs(actual-delay)
		delay = actual
		if delta < 0.08 then break end
	end
	local hp, hits, boss = 0, 0, false
	for _, u in ipairs(units) do
		local dx, dy = u.x+u.vx*delay-x, u.y+u.vy*delay-y
		if dx*dx+dy*dy <= (radius+(u.hull or 0)*0.5)^2 then
			hits, hp = hits+1, hp+(u.hp or 0)
			if u.big or u.hero then boss = true end
		end
	end
	if boss or (hits >= (ctx.kiting and 3 or 2) and hp > damage*1.8) then return x,y end
end

function hb.timber(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units, focus = {}, nil
	for _, u in ipairs(ctx.units) do
		if u.visible ~= false and not u.decoy and not u.attack_only and not u.immune then
			units[#units+1] = u
			if u == ctx.focus then focus = u end
		end
	end
	local near, weight = hb.enemies_in(ctx.units,hx,hy,420)
	local danger = ctx.hp < 0.42 and (near >= 2 or weight >= 2.8 or (near > 0 and ctx.hp < 0.25))
	local tc = hb.find_ab(hero, {"shredder_timber_chain_dc","shredder_timber_chain"}, allow_fn)
	local root = Enum.ModifierState.MODIFIER_STATE_ROOTED
	local can_move = tc and #units>0 and not (ctx.no_dash or ctx.exit_rush or ctx.dodge_pending
		or ctx.dodge_only or (root and NPC.HasState(hero,root)))
	local plan
	if can_move then
		-- Only relax the normal 0.28 s kite limit for an emergency escape.
		local relax = danger and ctx.chain_escape and ctx.max_cast_point==0.28
			and (Ability.GetCastPoint(tc,false) or 0)<=0.32
		if hb.ready_ok(hero,tc,ctx,relax) then
			plan = chain_plan(hero,ctx,tc,units,danger,near)
			if plan and plan.priority then return fire_chain(ctx,tc,plan) end
			if not plan then ctx.aim_log=" chain=no_safe_anchor" end
		end
	end

	local ra = hb.find_ab(hero, {"shredder_reactive_armor_dc","shredder_reactive_armor"}, allow_fn)
	if ra and hb.ready_ok(hero,ra,ctx) and has(hb.ab_beh(ra),B_NO_TARGET)
		and (danger or near >= 3 or (near > 0 and (weight >= 2.8 or ctx.hp < 0.65))
			or (near>=2 and fight.has_relic(hero,"barbed_plate") and hb.enemies_in(units,hx,hy,285)>=2)) then
		return hb.cast_nt(ra,ctx)
	end
	if #units == 0 then return false end
	local mana = NPC.GetMana(hero)
	local reserve = tc and Ability.GetLevel(tc) > 0 and (Ability.GetManaCost(tc) or 0) or 0
	local damage = attack_damage(hero)
	local wd = hb.find_ab(hero, {"shredder_whirling_death_dc","shredder_whirling_death"}, allow_fn)
	if wd and hb.ready_ok(hero,wd,ctx) then
		local count, score, targets = fight.contact_targets(wd,units,hx,hy,325)
		if count > 0 and (danger or mana >= reserve+(Ability.GetManaCost(wd) or 0))
			and (count >= 2 or score >= 2.8 or (ctx.mana >= 0.55 and (targets[1].hp or 0) > 2*damage)) then
			return hb.cast_nt(wd,ctx)
		end
	end

	if plan then return fire_chain(ctx,tc,plan) end
	if ctx.kiting and ctx.hp < 0.25 then return false end
	local flame = hb.find_ab(hero, {"shredder_flamethrower","shredder_flamethrower_dc"}, allow_fn)
	if flame and hb.ready_ok(hero,flame,ctx) and mana >= reserve+(Ability.GetManaCost(flame) or 0) then
		local length = special(flame, {"length","range"})
		if length <= 0 then length = 600 end
		local width = special(flame, {"width"})
		if width <= 0 then width = 300 end
		if has(hb.ab_beh(flame),B_POINT) then
			local x,y,sc,n = fight.best_line(hx,hy,units,width,length,0,0.2,focus)
			if x and (n >= 2 or sc >= 2.6) then return hb.cast_pos(flame,x,y,ctx) end
		elseif has(hb.ab_beh(flame),B_NO_TARGET) then
			local nx,ny = hb.hero_forward(hero)
			if nx then
				local n,sc = 0,0
				for _,u in ipairs(units) do
					local dx,dy = u.x-hx+u.vx*0.2, u.y-hy+u.vy*0.2
					local along = dx*nx+dy*ny
					if along >= 0 and along <= length and math.abs(dx*ny-dy*nx) <= width*0.5 then
						n,sc = n+1,sc+(u.weight or 1)
					end
				end
				if n >= 2 or sc >= 2.8 then return hb.cast_nt(flame,ctx) end
			end
		end
	end

	focus = focus or fight.nearest(hx,hy,units)
	-- Twisted returns by itself. Use it first if sustaining a normal saw
	-- would consume the mana reserved for Timber Chain.
	local cheap=mana-reserve<NPC.GetMaxMana(hero)*0.35 and fight.has_relic(hero,"warped_saw")
	for _,name in ipairs(cheap and low_mana_saws or saw_names) do
		local ch = hb.find_ab(hero,{name},allow_fn)
		if ch and hb.ready_ok(hero,ch,ctx) then
			local drain = name ~= "shredder_twisted_chakram"
			local floor_mana = drain and math.max(reserve, NPC.GetMaxMana(hero)*0.15) or reserve
			local left = mana - (Ability.GetManaCost(ch) or 0)
			if left >= floor_mana and (not drain or left > floor_mana) then
				local x,y = saw_target(hero,ctx,ch,units,focus,damage)
				if x then return hb.cast_pos(ch,x,y,ctx) end
			end
		end
	end
	return false
end

-- Only track our own launches. A subsequent manual launch takes ownership.
function fight.manual_chakram(ability)
	if next(chakram_spot) and ability then
		local ok, name = pcall(Ability.GetName, ability)
		if ok and name then chakram_spot[name] = nil end
	end
end

local function recall_reason(hero, saw, t)
	local chain = NPC.GetAbility(hero, "shredder_timber_chain_dc") or NPC.GetAbility(hero, "shredder_timber_chain")
	local reserve = chain and Ability.GetLevel(chain) > 0 and (Ability.GetManaCost(chain) or 0) or 0
	if NPC.GetMana(hero) <= math.max(NPC.GetMaxMana(hero)*0.15, reserve) then return "mana" end
	local hx, hy = origin(hero)
	local pos = saw.pos
	if dist(hx, hy, pos.x, pos.y) > 1100 then return "range" end
	if t < saw.land then return end
	local useful = false
	for _, u in ipairs(fight.enemies(hero, pos, saw.radius + 165)) do
		if u.visible ~= false and not u.decoy and not u.attack_only and not u.immune
			and (dist(pos.x,pos.y,u.x,u.y)<=saw.radius+math.min(64,(u.hull or 24)*0.5)
				or (t-saw.land<6 and dist(pos.x,pos.y,u.x+(u.vx or 0)*0.32,u.y+(u.vy or 0)*0.32)<=saw.radius)) then
			if u.big or u.hero then return end
			useful = true
		end
	end
	if not useful then return "empty" end
	if t - saw.land >= 6 then return "reposition" end
end

function fight.recall_chakram(hero, tag, push, moving)
	if not next(chakram_spot) then return false end
	local t = GameRules.GetGameTime()
	for _, pair in ipairs(CHAKRAMS) do
		local saw = chakram_spot[pair[1]]
		if saw and (saw.owner ~= hero or t < saw.at) then
			chakram_spot[pair[1]] = nil
		elseif saw then
			local back = NPC.GetAbility(hero, pair[2])
			if not back or Ability.IsHidden(back) then
				-- The return button can appear late. After a launch, wait for the swap.
				if (back and saw.visible) or t > saw.land + 3 then chakram_spot[pair[1]] = nil end
			else
				saw.visible = true
				-- Return is a sub-ability. Its displayed level need not match the ultimate.
				if t >= saw.retry and (not moving or (Ability.GetCastPoint(back, false) or 0) <= 0.03)
					and (not Ability.IsActivated or Ability.IsActivated(back))
					and Ability.IsCastable(back, NPC.GetMana(hero)) then
					local reason = recall_reason(hero, saw, t)
					if reason then
						-- An order can be cancelled by the next step. Keep tracking until the button hides.
						saw.retry = t + 0.45
						if Ability.CastNoTarget(back, false, push == true, true, tag) ~= false then
							mark(back)
							return true, pair[1], reason
						end
					end
				end
			end
		end
	end
	return false
end

hb.DISPATCH.shredder = hb.timber
end
