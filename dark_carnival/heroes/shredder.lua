return function(scope)
local hb, origin, fight, dist = scope.hb, scope.origin, scope.fight, scope.dist
local has, attack_damage, B_POINT, B_NO_TARGET = scope.has, scope.attack_damage, scope.B_POINT, scope.B_NO_TARGET
local mark, chakram_spot, special, CHAKRAMS = scope.mark, scope.chakram_spot, scope.special, scope.CHAKRAMS
local lead = scope.lead

local saw_names = {"shredder_chakram", "shredder_chakram_2", "shredder_twisted_chakram"}

local function nearby_trees(hero, hx, hy, rng)
	local trees = scope.use("assets.dc_nav").nearby_trees(Entity.GetAbsOrigin(hero), rng, true)
	for _, tree in ipairs(trees) do
		tree.dx, tree.dy = tree.pos.x-hx, tree.pos.y-hy
		tree.d = math.sqrt(tree.dx*tree.dx + tree.dy*tree.dy)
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

local function chain(hero, ctx, ab, escape)
	local hx, hy = origin(hero)
	local rng = hb.ab_range(hero, ab, 1050)
	local trees = nearby_trees(hero,hx,hy,rng)
	local hook = special(ab, {"chain_radius"})
	if hook <= 0 then hook = 90 end
	local radius = special(ab, {"radius"})
	if radius <= 0 then radius = 225 end
	local speed = special(ab, {"speed"})
	if speed <= 0 then speed = 2200 end
	local cp = Ability.GetCastPoint(ab, false) or 0
	local best, bx, by = -math.huge, nil, nil
	for _, tree in ipairs(trees) do
		local d = tree.d
		if d >= 280 then
			local nx, ny = tree.dx/d, tree.dy/d
			local x, y = hx + tree.dx, hy + tree.dy
			local land, hits, score, gap = 0, 0, 0, 1000
			for _, u in ipairs(ctx.units) do
				local dx, dy = u.x-hx, u.y-hy
				local lead = math.min(1, cp + (d + math.max(0, dx*nx+dy*ny))/speed)
				dx, dy = dx+(u.vx or 0)*lead, dy+(u.vy or 0)*lead
				local along = dx*nx + dy*ny
				local sep = dist(tree.dx,tree.dy,dx,dy)
				gap = math.min(gap,sep,dist(x,y,u.x,u.y))
				if sep < 260 then land = land+1 end
				if not u.immune and along >= 50 and along <= d and math.abs(dx*ny-dy*nx) <= radius then
					hits, score = hits+1, score+(u.weight or 1)
				end
			end
			local good = escape and gap >= 440 or not escape and land <= 2 and (hits >= 2 or score >= 2.8)
			local value = escape and (gap - d*0.12) or (score - land*0.65 - d*0.001)
			if good and value > best and clear_chain(trees,nx,ny,d,hook) and fight.safe_dash(ctx,x,y,escape) then
				bx, by, best = x, y, value
			end
		end
	end
	if bx then return hb.cast_pos(ab,bx,by,ctx) end
	if hb.has_mod(hero, "modifier_item_dark_carnival_relic_lifeline_chain") then
		local ally = hb.best_ally(hero, rng, escape and "hurt" or "frontline", ctx.units)
		if ally then
			local x, y = origin(ally)
			local d = dist(hx,hy,x,y)
			local hurt = Entity.GetHealth(ally) < 0.58*Entity.GetMaxHealth(ally)
			if d >= 250 and d <= rng and ((escape and hb.enemies_in(ctx.units,x,y,440)==0) or (not escape and hurt))
				and clear_chain(trees,(x-hx)/d,(y-hy)/d,d,hook) and fight.safe_dash(ctx,x,y,escape) then
				return hb.cast_pos(ab,x,y,ctx)
			end
		end
	end
	return false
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
	-- The ordinary kite cap (0.28 s) is shorter than Chain's 0.30 s cast.
	-- Only relax it for an escape with no pending dodge or forced movement.
	local can_chain = tc and not ctx.no_dash and hb.ready_ok(hero,tc,ctx)
	if not can_chain and danger and ctx.chain_escape and not ctx.no_dash and tc then
		can_chain = hb.ready_ok(hero,tc,{max_cast_point=0.32})
	end
	if danger and can_chain then
		local fired, cp, instant = chain(hero,ctx,tc,true)
		if fired then return true,cp,instant end
	end

	local ra = hb.find_ab(hero, {"shredder_reactive_armor_dc","shredder_reactive_armor"}, allow_fn)
	if ra and hb.ready_ok(hero,ra,ctx) and has(hb.ab_beh(ra),B_NO_TARGET)
		and (danger or near >= 3 or (near > 0 and (weight >= 2.8 or ctx.hp < 0.65))) then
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
	for _, name in ipairs(saw_names) do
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
	local rig = hb.has_mod(hero,"modifier_item_dark_carnival_relic_whirlwind_rig")
	if can_chain and ctx.hp >= (rig and 0.44 or 0.50) and not ctx.kiting and not ctx.trapped then
		return chain(hero,ctx,tc,false)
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
