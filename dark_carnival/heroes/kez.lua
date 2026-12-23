return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local dist, has, B_UNIT, attack_damage = scope.dist, scope.has, scope.B_UNIT, scope.attack_damage
local B_POINT, B_NO_TARGET = scope.B_POINT, scope.B_NO_TARGET

-- =============================================================================
-- KEZ: Dual-stance Katana + Sai brain!
--   Katana: Echo Slash (+ Resonant Uchigatana) -> Grappling Claw (+ Kraw's Old Faithful) ->
--           Kazurai Katana active burst -> Raptor Dance (debuff-immune AoE slash!)
--   Sai:    Raven's Veil (+ Shadowhawk's Charm team buff!) -> Falcon Rush -> Talon Toss (bouncing silence!)
--   Never spams Shodo Sai (which disarms Kez!). Smartly swaps stance when current skills are on CD!
-- =============================================================================
local function ult_contact(ctx,ab,x,y,radius,delay)
	if not ctx.boss_fight or ctx.hp<0.45 then return true end
	local b=ctx.boss_u
	if not fight.boss_available(b) then return false end
	local r=scope.special(ab,{"radius","aoe_radius","blind_radius"})
	if r<100 then r=radius end
	return dist(x,y,b.x+(b.vx or 0)*delay,b.y+(b.vy or 0)*delay)<=r
end

function hb.kez(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units
	local t = GameRules.GetGameTime()

	-- Katana stance abilities (visible when holding Katana)
	local rdance = hb.find_ab(hero, {"kez_raptor_dance_dc","kez_raptor_dance"}, allow_fn)
	if rdance and hb.ready_ok(hero, rdance, ctx) and precious_ok(ctx) then
		local count,elite=hb.contact(ctx,hb.radius(rdance,425),Ability.GetCastPoint(rdance,false) or 1)
		if not ctx.dodge_pending and (count>=3 or elite or (count>=1 and ctx.hp<0.38))
			and ult_contact(ctx,rdance,hx,hy,425,Ability.GetCastPoint(rdance,false) or 1) then
			return hb.cast_nt(rdance, ctx)
		end
	end

	local eslash = hb.find_ab(hero, {"kez_echo_slash"}, allow_fn)
	if eslash and hb.ready_ok(hero, eslash, ctx) then
		local echo=fight.has_relic(hero,"resonant_uchigatana")
		local x, y, sc, hits = fight.best_line(hx, hy, units, echo and 260 or 240, 620, 0, 0.25, ctx.focus)
		if echo and x then
			local d=math.max(1,dist(hx,hy,x,y))
			local nx,ny=(x-hx)/d,(y-hy)/d
			for _,u in ipairs(units) do
				local dx,dy=u.x-hx+(u.vx or 0)*0.5,u.y-hy+(u.vy or 0)*0.5
				local back=-(dx*nx+dy*ny)
				if back>0 and back<=620 and math.abs(dx*ny-dy*nx)<=130 and fight.volley_target(u,true) then
					hits=hits+1
				end
			end
		end
		if x and (hits >= 2 or sc >= 2.0 or ctx.mana >= 0.25) then
			return hb.cast_pos(eslash, x, y, ctx)
		end
	end

	local gclaw = hb.find_ab(hero, {"kez_grappling_claw"}, allow_fn)
	if gclaw and hb.ready_ok(hero, gclaw, ctx) and ctx.hp >= 0.40 and not ctx.kiting and not ctx.trapped and not ctx.dodge_pending and not ctx.exit_rush then
		local rng = hb.ab_range(hero, gclaw, 800)
		local kraw = hb.has_mod(hero, "modifier_item_dark_carnival_relic_kraws_old_faithful")
		local speed=scope.special(gclaw,{"grapple_speed"})
		local cp=Ability.GetCastPoint(gclaw,false) or 0
		local best,top
		for _,u in ipairs(units) do
			local d=dist(hx,hy,u.x,u.y)
			local score=(u.weight or 1)+(u==ctx.focus and 1 or 0)-d*0.0002
			if d>=(kraw and 155 or 220) and d<=rng and (not top or score>top)
				and fight.volley_target(u) and fight.live_target(hero,u.npc)
				and fight.safe_dash(ctx,u.x,u.y,false,cp+d/(speed>0 and speed or 1800)) then
				best,top=u,score
			end
		end
		if best then return hb.cast_tgt(gclaw,best.npc,ctx) end
	end

	local kkat = hb.find_ab(hero, {"kez_kazurai_katana"}, allow_fn)
	if kkat and hb.ready_ok(hero, kkat, ctx) and has(hb.ab_beh(kkat), B_UNIT) then
		local u = fight.best_unit(hx, hy, units, hb.ab_range(hero,kkat,200), 0, ctx.focus, false)
		if u and (u.big or u.hero or (u.hp or 0) > attack_damage(hero) * 2.0) then
			return hb.cast_tgt(kkat, u.npc, ctx)
		end
	end

	-- Sai stance abilities (visible when holding Sai)
	-- Adept's Talon souvenir: Shodo Sai parries ANY damage type + applies 50% lifesteal mark -> defensive parry!
	if hb.has_mod(hero, "modifier_item_dark_carnival_relic_adepts_talon") then
		local shodo = hb.find_ab(hero, {"kez_shodo_sai"}, allow_fn)
		if shodo and hb.ready_ok(hero, shodo, ctx) then
			local n_close = hb.enemies_in(units, hx, hy, 420)
			if (ctx.hp < 0.56 and n_close >= 1) or n_close >= 3 then
				local near = fight.nearest(hx, hy, units)
				if near and has(hb.ab_beh(shodo), B_POINT) then
					return hb.cast_pos(shodo, near.x, near.y, ctx)
				elseif has(hb.ab_beh(shodo), B_NO_TARGET) then
					return hb.cast_nt(shodo, ctx)
				end
			end
		end
	end

	local rveil = hb.find_ab(hero, {"kez_ravens_veil_dc","kez_ravens_veil"}, allow_fn)
	local shawk = hb.has_mod(hero, "modifier_item_dark_carnival_relic_shadowhawks_charm")
	if rveil and hb.ready_ok(hero, rveil, ctx) and (precious_ok(ctx) or ctx.hp < 0.45 or shawk) then
		if ctx.hp<0.45 or (ult_contact(ctx,rveil,hx,hy,650,Ability.GetCastPoint(rveil,false) or 0)
			and (ctx.boss_fight or hb.enemies_in(units,hx,hy,650)>=(shawk and 1 or 2))) then
			return hb.cast_nt(rveil, ctx)
		end
	end

	local frush = hb.find_ab(hero, {"kez_falcon_rush"}, allow_fn)
	if frush and hb.ready_ok(hero, frush, ctx) then
		if not ctx.kiting and hb.future_hits(units,hx,hy,600,0.3)>=1 then
			return hb.cast_nt(frush, ctx)
		end
	end

	local ttoss = hb.find_ab(hero, {"kez_talon_toss"}, allow_fn)
	if ttoss and hb.ready_ok(hero, ttoss, ctx) then
		local rng = hb.ab_range(hero, ttoss, 1100)
		local u = fight.best_unit(hx, hy, units, rng, 350, ctx.focus, true)
		if u then return hb.cast_tgt(ttoss, u.npc, ctx) end
	end

	-- Smart weapon swap: if current stance spells are all on CD and >= 2.2s since last swap, flip to the other stance!
	local sw = hb.find_ab(hero, {"kez_switch_weapons"}, allow_fn)
	if sw and not ctx.dodge_pending and not hb.has_mod(hero,"modifier_kez_falcon_rush_buff") and hb.ready_ok(hero, sw, ctx) and (t - (hb.stance_t or -99)) >= 2.2 and hb.enemies_in(units, hx, hy, 750) >= 1 then
		local ok,cp,instant=hb.cast_nt(sw,ctx)
		if ok then hb.stance_t=t end
		return ok,cp,instant
	end
	return false
end

hb.DISPATCH.kez = hb.kez
end
