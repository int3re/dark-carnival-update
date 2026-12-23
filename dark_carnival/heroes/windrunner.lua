return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local dist, has, attack_damage, fighting_range = scope.dist, scope.has, scope.attack_damage, scope.fighting_range
local TEAM_FRIENDLY_BIT, special = scope.TEAM_FRIENDLY_BIT, scope.special

-- =============================================================================
-- WINDRANGER: Windrun (+ Bladed Fletchettes!) -> Shackleshot (+ Sunbreeze Twine!) ->
--             Gale Force (VECTOR peel!) -> Focus Fire (+ Scattering Prism Whirlwind!) -> Powershot
-- =============================================================================
-- Score the actual cone behind each possible anchor at projectile arrival.
local function shackle_target(hero,ab,ctx,hx,hy)
	local reach=hb.ab_range(hero,ab,800)
	local speed=scope.special(ab,{"arrow_speed"})
	local angle=scope.special(ab,{"shackle_angle"})
	local behind=scope.special(ab,{"shackle_distance"})
	local edge=math.cos(math.rad(angle>0 and angle or 23))
	if behind<=0 then behind=575 end
	local cp=Ability.GetCastPoint(ab,false) or 0
	local twine=fight.has_relic(hero,"sunbreeze_twine")
	local function value(u)
		local base=u.weight or 1
		if not twine then return base end
		-- 20% all damage for a bound captain or boss, 2% for a creep.
		return base+(fight.elite(u) and 4 or 0.4)
	end
	-- A tree can secure a full stun on a lone target. A second enemy is
	-- still better. Count a tree latch only once, even in dense woods.
	local trees
	local best,rank=nil,-math.huge
	for _,u in ipairs(ctx.units) do
		local d=dist(hx,hy,u.x,u.y)
		if not u.immune and u.visible~=false and not (u.attack_only or u.decoy) and (u.hp or 1)>0 and d<=reach then
			local t=math.min(1.2,cp+d/(speed>0 and speed or 1650))
			local x,y=u.x+u.vx*t,u.y+u.vy*t
			local dx,dy=x-hx,y-hy
			local len=math.max(1,dist(hx,hy,x,y))
			local score=value(u)+(ctx.focus==u and 0.3 or 0)
			local linked=false
			local function in_cone(vx,vy)
				local gap=vx*vx+vy*vy
				return gap>1 and gap<=behind*behind and dx*vx+dy*vy>=edge*len*math.sqrt(gap)
			end
			for _,v in ipairs(ctx.units) do
				if v~=u and not (v.immune or v.attack_only or v.decoy) and v.visible~=false and (v.hp or 1)>0 then
					local vx,vy=v.x+v.vx*t-x,v.y+v.vy*t-y
					if in_cone(vx,vy) then
						linked=true
						score=score+value(v)+0.5
					end
				end
			end
			if not linked and #ctx.units>1 and score+1>rank then
				trees=trees or scope.use("assets.dc_nav").nearby_trees(Entity.GetAbsOrigin(hero),reach+behind+400)
				for _,tree in ipairs(trees) do
					if in_cone(tree.pos.x-x,tree.pos.y-y) then score=score+1; break end
				end
			end
			if score>rank then best,rank=u,score end
		end
	end
	return best
end

function hb.windrunner(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units

	-- 1) Windrun (100% physical evasion + MS; Bladed Fletchettes turns it into a global team aura!)
	local wr = hb.find_ab(hero, {"windrunner_windrun_dc", "windrunner_windrun"}, allow_fn)
	if wr and hb.ready_ok(hero, wr, ctx) then
		local global_a = fight.has_relic(hero,"bladed_fletchettes")
		if ctx.hp < 0.72 or ctx.kiting or hb.enemies_in(units, hx, hy, 400) >= 1 or (global_a and #units >= 2) then
			return hb.cast_nt(wr, ctx)
		end
	end

	-- 2) Gale Force (Shard VECTOR TARGETING: push swarming enemies AWAY from hero/allies!)
	local gf = hb.find_ab(hero, {"windrunner_gale_force_dc", "windrunner_gale_force"}, allow_fn)
	if gf and hb.ready_ok(hero, gf, ctx) then
		local rng = hb.ab_range(hero, gf, 1200)
		local x, y, sc, hits = fight.best_circle(hx, hy, units, 450, rng, 0.2, ctx.focus)
		if x and (hits >= 3 or (hb.enemies_in(units, hx, hy, 420) >= 2)) then
			local dx, dy = x - hx, y - hy
			local dl = math.max(1, math.sqrt(dx * dx + dy * dy))
			return hb.cast_vec(gf, x, y, x + (dx / dl) * 500, y + (dy / dl) * 500, ctx)
		end
	end

	-- 3) Shackleshot (Dark Carnival hits all enemies behind target! Sunbreeze Twine grants dmg amp per hit!)
	local sh = hb.find_ab(hero, {"windrunner_shackleshot_dc", "windrunner_shackleshot"}, allow_fn)
	if sh and hb.ready_ok(hero, sh, ctx) then
		local u = shackle_target(hero,sh,ctx,hx,hy)
		if u then return hb.cast_tgt(sh, u.npc, ctx) end
	end

	-- 4) Focus Fire (+ Scattering Prism souvenir: SELF-CAST Whirlwind AoE; cancel if 0 enemies left in range!)
	local ff_cancel = hb.find_ab(hero, {"windrunner_focusfire_cancel_dc", "windrunner_focusfire_cancel"}, allow_fn)
	if ff_cancel and hb.ready_ok(hero, ff_cancel, ctx) and not Ability.IsHidden(ff_cancel) then
		if hb.enemies_in(units, hx, hy, fighting_range(ctx) + 250) == 0 then
			return hb.cast_nt(ff_cancel, ctx)
		end
	end
	local ff = hb.find_ab(hero, {"windrunner_focusfire_dc", "windrunner_focusfire"}, allow_fn)
	if ff and not ctx.kiting and not ctx.dodge_pending and hb.ready_ok(hero, ff, ctx)
		and not hb.has_mod(hero,"modifier_windrunner_focusfire") and precious_ok(ctx) then
		local tteam = Ability.GetTargetTeam(ff) or 0
		local can_whirl = has(tteam, TEAM_FRIENDLY_BIT) or fight.has_relic(hero,"scattering_prism")
		if can_whirl and not ctx.boss_fight and #units >= 3 and not (ctx.focus and ctx.focus.big and not ctx.focus.immune) then
			if hb.enemies_in(units, hx, hy, fighting_range(ctx) + 150) >= 2 then
				return hb.cast_tgt(ff, hero, ctx)
			end
		end
		local rng = hb.ab_range(hero, ff, 600)
		local u
		if ctx.boss_fight then
			if fight.boss_available(ctx.boss_u) and dist(hx,hy,ctx.boss_u.x,ctx.boss_u.y)<=rng then u=ctx.boss_u end
		else
			u=fight.kite_unit(ctx,ff,hx,hy,units,rng,0,ctx.focus,false)
		end
		if fight.volley_target(u,true) and (u.big or u.hero or (u.hp or 0) >= attack_damage(hero) * 3.0) then
			return hb.cast_tgt(ff, u.npc, ctx)
		end
	end

	-- 5) Powershot (channeled line; Behemoth's Sinew permanently adds +8 dmg when killing Elite/Captain/Boss within 3s!)
	local ps = hb.find_ab(hero, {"windrunner_powershot_dc", "windrunner_powershot"}, allow_fn)
	if ps and hb.ready_ok(hero, ps, ctx) and ctx.hp >= 0.48 and hb.can_channel(ctx,320) then
		local sinew = fight.has_relic(hero,"behemoths_sinew")
		if sinew then
			local x,y=hb.captain_line(hero,ctx,ps,true)
			if x then return hb.cast_pos(ps,x,y,ctx) end
		end
		local speed=special(ps,{"arrow_speed"})
		if speed<=0 then speed=3000 end
		local range=special(ps,{"arrow_range"})
		if range<=0 then range=3000 end
		local radius=special(ps,{"arrow_width"})
		if radius<=0 then radius=125 end
		-- Powershot DC has a one-second channel in the mode KV.
		local prep=(Ability.GetCastPoint(ps,false) or 0)+1.0
		local targets,preferred={},nil
		local best_hp=math.huge
		for _,u in ipairs(units) do
			if fight.volley_target(u) then
				local dx,dy,eta=hb.intercept(u,hx,hy,prep,speed,range)
				if dx and fight.expected_health(u,Entity.GetHealth(u.npc),GameRules.GetGameTime(),eta)>0 then
					local p={x=hx+dx,y=hy+dy,npc=u.npc,vx=0,vy=0,hull=u.hull or 24,weight=u.weight or 1}
					targets[#targets+1]=p
					if sinew and fight.elite(u) and u.hp and u.hp<best_hp
						and u.hp<=math.max(1,Entity.GetMaxHealth(u.npc))*0.55 then
						preferred,best_hp=p,u.hp
					end
				end
			end
		end
		if preferred then return hb.cast_pos(ps,preferred.x,preferred.y,ctx) end
		local x,y,sc,hits=fight.best_line(hx,hy,targets,radius*2,range,0,0,ctx.focus)
		if x and (hits >= 2 or sc >= 2.2 or (sinew and sc >= 1.5)) then
			return hb.cast_pos(ps, x, y, ctx)
		end
	end
	return false
end

hb.DISPATCH.windrunner = hb.windrunner
end
