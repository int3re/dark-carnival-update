return function(scope)
local hb, origin, fight, has = scope.hb, scope.origin, scope.fight, scope.has
local B_NO_TARGET, B_PASSIVE = scope.B_NO_TARGET, scope.B_PASSIVE

local function shock(hero,ctx,es,x,y)
	if ctx.no_dash or ctx.exit_rush or ctx.kiting or ctx.dodge_pending or ctx.dodge_only then return false end
	local fx,fy=hb.hero_forward(hero)
	if not fx then return false end
	local radius=scope.special(es,{"shock_radius","radius"})
	local hop=scope.special(es,{"hop_distance"})
	local delay=scope.special(es,{"hop_duration"})
	if radius<100 then radius=385 end
	if hop<=0 then hop=250 end
	if delay<=0 then delay=0.25 end
	local px,py=x+fx*hop,y+fy*hop
	if not fight.safe_dash(ctx,px,py,false,delay) or (GridNav and GridNav.IsTraversable
		and not GridNav.IsTraversable(Vector(px,py,Entity.GetAbsOrigin(hero).z))) then return false end
	local n,major,prime=0,false,false
	local dirty=fight.has_relic(hero,"dirty_claws")
	for _,u in ipairs(ctx.units) do
		if fight.volley_target(u) and scope.dist(px,py,u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay)<=radius-16 then
			n=n+1
			if fight.elite(u) then major=true end
			if dirty and (NPC.HasModifier(u.npc,"modifier_ursa_fury_swipes_damage_increase_dc")
				or NPC.HasModifier(u.npc,"modifier_ursa_fury_swipes_damage_increase")) then prime=true end
		end
	end
	if major or n>=2 or (prime and ctx.mana>=0.48) then
		ctx.aim_log=" hop="..math.floor(hop).." targets="..n
		return hb.cast_nt(es,ctx)
	end
	return false
end

function hb.ursa(hero,ctx,allow_fn)
	local hx,hy=origin(hero)
	local count,elite=hb.contact(ctx,390,0.28)
	local enr=hb.find_ab(hero,{"ursa_enrage_dc","ursa_enrage"},allow_fn)
	if enr and not hb.has_mod(hero,"modifier_ursa_enrage") and not hb.has_mod(hero,"modifier_ursa_enrage_dc") and hb.ready_ok(hero,enr,ctx) then
		local paws=fight.has_relic(hero,"rampage_paws")
		local pressured=ctx.hp<=0.72 and count>0 and hb.contact(ctx,520,0.22)>=3
			and not (ctx.exit_rush or ctx.dodge_only or ctx.dodge_pending)
		if pressured or (ctx.hp<0.54 and hb.enemies_in(ctx.units,hx,hy,450)>=1)
			or (not ctx.kiting and not ctx.dodge_pending and ((paws and (count>=3 or elite)) or (ctx.big and count>=2))) then
			return hb.cast_nt(enr,ctx)
		end
	end
	if ctx.kiting or ctx.dodge_only or ctx.dodge_pending or ctx.exit_rush then return false end
	local fs=hb.find_ab(hero,{"ursa_fury_swipes_dc","ursa_fury_swipes"},allow_fn)
	if fs and fight.has_relic(hero,"bear_scouts_sash") and hb.ready_ok(hero,fs,ctx)
		and has(hb.ab_beh(fs),B_NO_TARGET) and not has(hb.ab_beh(fs),B_PASSIVE) and NPC.GetMana(hero)>=50 then
		local n,big=hb.contact(ctx,820,0.42)
		if n>=2 or big then return hb.cast_nt(fs,ctx) end
	end
	local es=hb.find_ab(hero,{"ursa_earthshock"},allow_fn)
	local able=es and hb.ready_ok(hero,es,ctx)
	if able and (count==0 or fight.has_relic(hero,"dirty_claws")) then
		local sent,cp,inst=shock(hero,ctx,es,hx,hy)
		if sent then return sent,cp,inst end
	end
	local op=hb.find_ab(hero,{"ursa_overpower"},allow_fn)
	if op and hb.ready_ok(hero,op,ctx) and not hb.has_mod(hero,"modifier_ursa_overpower")
		and not hb.has_mod(hero,"modifier_ursa_overpower_dc") then
		-- Wind up on approach. Do not spend the buff on a retreating pack.
		local close=hb.contact(ctx,420,0.35)>0
		if not close and hb.contact(ctx,900,0)>0 then
			for _,u in ipairs(ctx.units) do
				if fight.can_strike(hero,u,0) then close=true;break end
				if fight.volley_target(u,true) then
					local d=scope.dist(hx,hy,u.x,u.y)
					local soon=scope.dist(hx,hy,u.x+(u.vx or 0)*0.8,u.y+(u.vy or 0)*0.8)
					if d<=900 and soon<d-80 and soon<=570 then close=true;break end
				end
			end
		end
		if close then return hb.cast_nt(op,ctx) end
	end
	if able and count>0 and not fight.has_relic(hero,"dirty_claws") then return shock(hero,ctx,es,hx,hy) end
	return false
end

hb.DISPATCH.ursa = hb.ursa
end
