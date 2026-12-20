return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local special = scope.special

local dist=scope.dist

-- Shadow Wave always heals Dazzle. Prefer another hero in need to start the chain.
local function dazzle_aid(hero,ctx,allow_fn)
	local sg=hb.find_ab(hero,{"dazzle_shallow_grave","dazzle_shallow_grave_dc"},allow_fn)
	if sg and hb.ready_ok(hero,sg,ctx) then
		local target=hb.urgent_save(hero,ctx,hb.ab_range(hero,sg,900),fight.has_relic(hero,"gravediggers_cloak"),sg)
		if target then return hb.cast_tgt(sg,target,ctx) end
	end
	local sw=hb.find_ab(hero,{"dazzle_shadow_wave_dc","dazzle_shadow_wave"},allow_fn)
	if not sw or not hb.ready_ok(hero,sw,ctx) then return false end
	local units=ctx.units
	local rng=hb.ab_range(hero,sw,800)
	local radius=special(sw,{"damage_radius"})
	if radius<=0 then radius=185 end
	local bounce=special(sw,{"bounce_radius"})
	if bounce<=0 then bounce=475 end
	local amount=special(sw,{"damage"})
	if amount<=0 then amount=100 end
	local charm=fight.has_relic(hero,"dezun_charm")
	local team=hb.support_rows(hero,ctx)
	local target,rank
	for _,a in ipairs(team) do
		if a.d<=rng then
			local urgent=a.hp<0.49 or hb.graved(a.unit) or hb.promised(a.unit) or (a.hp<0.70 and a.drop>0.075)
			local hurt=a.missing>=amount*0.78 and a.hp<0.87
			local shield=charm and a.near>0 and (a.drop>0 or a.near>=2)
			if shield or ((urgent or hurt) and fight.can_heal(a.unit)) then
				local sc=1-a.hp+math.min(0.20,a.drop)+(urgent and 2 or 0)+(shield and 0.25 or 0)
					+math.min(3,a.near)*0.03+(a.unit~=hero and 0.15 or 0)
				for _,b in ipairs(team) do
					if a~=b and b.missing>=amount*0.6 and dist(a.x,a.y,b.x,b.y)<=bounce and fight.can_heal(b.unit) then sc=sc+0.12 end
				end
				if not rank or sc>rank then target,rank=a,sc end
			end
		end
	end
	if target and (rank>=2 or #units==0) then return hb.cast_tgt(sw,target.unit,ctx) end
	return false,nil,nil,sw,target,rng,radius,bounce,team
end

function hb.dazzle(hero,ctx,allow_fn)
	local sent,cp,inst,sw,target,rng,radius,bounce,team=dazzle_aid(hero,ctx,allow_fn)
	if sent then return sent,cp,inst end
	local units=ctx.units
	if #units==0 then return false end
	local hx,hy=origin(hero)
	local orchid=fight.has_relic(hero,"hexbloom_orchid")
	local pt=hb.find_ab(hero,{"dazzle_poison_touch","dazzle_poison_touch_dc"},allow_fn)
	if pt and hb.ready_ok(hero,pt,ctx) and not (target and target.hp<0.65) then
		local u=fight.kite_unit(ctx,pt,hx,hy,units,hb.ab_range(hero,pt,700),orchid and 400 or 280,ctx.focus,true)
		if fight.volley_target(u) then return hb.cast_tgt(pt,u.npc,ctx) end
	end

	if sw then
		local first,rank
		if fight.has_scepter(hero) then
			-- Enemy bounces perform an attack and heal allies in the smaller damage radius.
			for _,u in ipairs(units) do
				if dist(hx,hy,u.x,u.y)<=rng and fight.volley_target(u,true)
					and (not target or target.unit==hero or dist(target.x,target.y,u.x,u.y)<=radius-20) then
					local n=hb.future_hits(units,u.x,u.y,bounce,0.3)
					local poison=orchid and (hb.has_mod(u.npc,"modifier_dazzle_poison_touch")
						or hb.has_mod(u.npc,"modifier_dazzle_poison_touch_debuff"))
					local sc=math.min(n,6)+(fight.elite(u) and 3 or 0)+(poison and 2 or 0)
					if (sc>=2 or target) and (not rank or sc>rank) then first,rank=u.npc,sc end
				end
			end
		end
		if first or target then return hb.cast_tgt(sw,first or target.unit,ctx) end
		for _,a in ipairs(team) do
			if a.d<=rng then
				local n,sc=hb.future_hits(units,a.x,a.y,radius,0.3)
				if (n>=2 or sc>=2.2) and (not rank or sc>rank) then first,rank=a.unit,sc end
			end
		end
		if first then return hb.cast_tgt(sw,first,ctx) end
	end
	local np=hb.find_ab(hero,{"dazzle_nothl_projection_dc"},allow_fn)
	local sigil=fight.has_relic(hero,"nothl_sigil")
	if np and hb.ready_ok(hero,np,ctx) and not ctx.exit_rush and hb.can_channel(ctx,260)
		and (precious_ok(ctx) or (sigil and (#units>=2 or ctx.big))) then
		local u=fight.best_unit(hx,hy,units,1050,320,ctx.focus,true)
		if fight.volley_target(u) then
			local d=math.max(1,dist(hx,hy,u.x,u.y))
			local r=math.min(hb.ab_range(hero,np,450)-15,math.max(90,d-340))/d
			return hb.cast_pos(np,hx+(u.x-hx)*r,hy+(u.y-hy)*r,ctx)
		end
	end
	return false
end

hb.SUPPORT.dazzle=dazzle_aid
hb.DISPATCH.dazzle = hb.dazzle
end
