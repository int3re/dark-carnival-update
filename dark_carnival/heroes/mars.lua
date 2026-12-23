return function(scope)
local hb, origin, ready, has = scope.hb, scope.origin, scope.ready, scope.has
local B_TOGGLE, B_POINT, mark, fight = scope.B_TOGGLE, scope.B_POINT, scope.mark, scope.fight
local precious_ok, dist = scope.precious_ok, scope.dist

function hb.mars(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units

	-- 0) Bulwark (mars_bulwark_dc can be B_POINT facing-toggle OR B_TOGGLE!):
	--    * With Legion Standard souvenir: 4 invulnerable soldiers march in formation & attack every enemy in front!
	--      Keep Bulwark ON aimed straight at focus/cluster while fighting, and toggle OFF when kiting/retreating!
	--    * Without Legion Standard: keep Bulwark OFF so Mars auto-attacks freely!
	local bul = hb.find_ab(hero, {"mars_bulwark_dc", "mars_bulwark"}, allow_fn)
	if bul and (Ability.GetLevel(bul) or 0) > 0 and not Ability.IsHidden(bul) then
		local bbeh = hb.ab_beh(bul)
		local is_on = (Ability.GetToggleState and Ability.GetToggleState(bul))
			or hb.has_mod(hero, "modifier_mars_bulwark_active")
			or hb.has_mod(hero, "modifier_mars_bulwark_active_dc")
		local has_std = hb.has_mod(hero, "modifier_item_dark_carnival_relic_legion_standard")
		local near_n = hb.enemies_in(units, hx, hy, 640)
		local want_on = has_std and (not ctx.kiting) and ctx.hp >= 0.36 and near_n >= 1
		if want_on and not is_on and ready(hero, bul) then
			if has(bbeh, B_TOGGLE) and not has(bbeh, B_POINT) then
				if Ability.Toggle(bul, false, ctx.push == true, true, ctx.tag)==false then return false end
				mark(bul)
				return true, 0, true
			elseif has(bbeh, B_POINT) then
				local tgt = ctx.focus or fight.nearest(hx, hy, units)
				if tgt then
					return hb.cast_pos(bul, tgt.x, tgt.y, ctx)
				end
			else
				return hb.cast_nt(bul, ctx)
			end
		elseif (not want_on) and is_on and ready(hero, bul) then
			if has(bbeh, B_TOGGLE) and not has(bbeh, B_POINT) then
				if Ability.Toggle(bul, false, ctx.push == true, true, ctx.tag)==false then return false end
				mark(bul)
				return true, 0, true
			elseif has(bbeh, B_POINT) then
				return hb.cast_pos(bul, hx, hy, ctx)
			else
				return hb.cast_nt(bul, ctx)
			end
		end
	end

	-- 1) Arena of Blood (dense pack or boss; Colosseum creates concentric rings!)
	local arena = hb.find_ab(hero, {"mars_arena_of_blood_dc", "mars_arena_of_blood"}, allow_fn)
	if arena and not ctx.dodge_pending and not ctx.kiting and hb.ready_ok(hero,arena,ctx) and precious_ok(ctx) then
		local rng = hb.ab_range(hero, arena, 450)
		local radius=hb.radius(arena,550)
		local x,y,sc,hits=fight.best_circle(hx,hy,units,radius,rng,0.35,ctx.focus,true)
		if x and fight.has_relic(hero,"colosseum") and (x-hx)^2+(y-hy)^2>(radius*0.4)^2
			and hb.future_hits(units,hx,hy,radius-25,0.35)>=hits
			and (not ctx.focus or dist(hx,hy,ctx.focus.x,ctx.focus.y)<radius-25) then
			x,y=hx,hy
		end
		if x and (hits>=4 or sc>=3.8) and hb.future_hits(units,x,y,radius,0.65)>=math.min(3,hits) then
			local ok,cast,inst=hb.cast_pos(arena,x,y,ctx)
			if ok then
				local t=GameRules.GetGameTime()
				local duration=scope.special(arena,{"duration"})
				local formation=scope.special(arena,{"formation_time"})
				local start=t+(cast or 0)+(formation>0 and formation or 0.1)
				fight.mars_arena={owner=hero,mars=true,x=x,y=y,r=radius,radius=radius,
					center=Vector(x,y,Entity.GetAbsOrigin(hero).z),started=t,ability=arena,
					verify_at=start+0.65,until_t=start+(duration>0 and duration or 5.5)}
				return true,cast,inst
			end
		end
	end

	-- 2) Spear of Mars (Dark Carnival skewers multiple captains; Boomstick explodes at max travel!)
	local spear = hb.find_ab(hero, {"mars_spear_dc", "mars_spear"}, allow_fn)
	if spear and hb.ready_ok(hero, spear, ctx) then
		local rng = hb.ab_range(hero, spear, 1100)
		local x, y, sc, hits = fight.best_line(hx, hy, units, 180, rng, 1400, 0.25, ctx.focus)
		local burst=false
		if x and hits<2 and fight.has_relic(hero,"boomstick") then
			local length=math.max(1,dist(hx,hy,x,y))
			local ex,ey=hx+(x-hx)*rng/length,hy+(y-hy)*rng/length
			burst=hb.future_hits(units,ex,ey,600,0.25+rng/1400)>=3
		end
		if x and (hits >= 2 or sc >= 2.2 or ctx.big or burst) then
			return hb.cast_pos(spear, x, y, ctx)
		end
	end

	-- 3) God's Rebuke (cone crit + knockback; Total Rebuke blinks to target point -> guard HP!)
	local reb = hb.find_ab(hero, {"mars_gods_rebuke_dc", "mars_gods_rebuke"}, allow_fn)
	if reb and hb.ready_ok(hero, reb, ctx) then
		local total_r = hb.has_mod(hero, "modifier_item_dark_carnival_relic_total_rebuke")
		if not total_r or ctx.hp >= 0.42 then
			local count, _, nearby = fight.contact_targets(reb, units, hx, hy, 500)
			if count > 0 then
				local aim, best, hits
				local angle=scope.special(reb,{"angle"})
				local edge=math.cos(math.rad((angle>0 and angle<=360 and angle or 140)*0.5))
				for _, u in ipairs(nearby) do
					local dx, dy = u.x - hx, u.y - hy
					local d = math.max(1, dist(hx, hy, u.x, u.y))
					local sc, n = 0, 0
					for _, v in ipairs(nearby) do
						local dot = dx * (v.x - hx) + dy * (v.y - hy)
						if v == u or dot >= edge * d * dist(hx, hy, v.x, v.y) then
							sc, n = sc + (v.weight or 1), n + 1
						end
					end
					if (not best or sc > best) and (not total_r or fight.safe_dash(ctx,u.x,u.y)) then
						best, hits, aim = sc, n, u
					end
				end
				if aim and (hits >= 2 or best >= 2.0 or ctx.mana >= 0.25) then
					return hb.cast_pos(reb, aim.x, aim.y, ctx)
				end
			end
		end
	end
	return false
end

hb.DISPATCH.mars = hb.mars
end
