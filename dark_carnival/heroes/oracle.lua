return function(scope)
local hb, origin, fight, dist = scope.hb, scope.origin, scope.fight, scope.dist
local special = scope.special

local function edict_on(u)
	return hb.has_mod(u,"modifier_oracle_fates_edict_dc") or hb.has_mod(u,"modifier_oracle_fates_edict")
end

local function oracle_support(hero,ctx,allow_fn)
	local units=ctx.units
	local team=hb.support_rows(hero,ctx)
	local fp=hb.find_ab(hero,{"oracle_false_promise_dc","oracle_false_promise"},allow_fn)
	if fp and hb.ready_ok(hero,fp,ctx) then
		local target=hb.urgent_save(hero,ctx,hb.ab_range(hero,fp,800),false,fp)
		if target then return hb.cast_tgt(fp,target,ctx) end
		-- The reward from Manuscripts is delayed. Keep the rescue for real pressure.
		if fight.has_relic(hero,"false_prophets_manuscripts") and ctx.hp<0.49
			and ctx.big and not hb.graved(hero) and not hb.promised(hero) then
			for _,a in ipairs(team) do
				if a.unit==hero and a.near>=2 and a.drop>=0.06 then return hb.cast_tgt(fp,hero,ctx) end
			end
		end
	end

	local t=GameRules.GetGameTime()
	local pending=hb.oracle_edict
	if pending and (pending.owner~=hero or t<pending.t or t>pending.t+1.05) then
		hb.oracle_edict,pending=nil,nil
	end
	local pf=hb.find_ab(hero,{"oracle_purifying_flames_dc","oracle_purifying_flames"},allow_fn)
	local fe=hb.find_ab(hero,{"oracle_fates_edict_dc","oracle_fates_edict"},allow_fn)
	local heal=pf and hb.ready_ok(hero,pf,ctx)
	local protect=fe and hb.ready_ok(hero,fe,ctx)
	if not heal and not protect then return false end
	local er=heal and hb.ab_range(hero,pf,850) or 0
	local wr=protect and hb.ab_range(hero,fe,700) or 0
	local flint=fight.has_relic(hero,"pyromancers_flint")
	local reflect=protect and #units>0 and fight.has_relic(hero,"fatespinners_threads")
	local ally,best,shield,need
	for _,a in ipairs(team) do
		local u=a.unit
		local covered=edict_on(u)
		local promised=hb.promised(u)
		local score=1-a.hp+math.min(0.18,a.drop*0.65)+math.min(3,a.near)*0.035
		local recent=pending and pending.unit==u
		if heal and a.d<=er and (covered or promised) and fight.can_heal(u) and (a.hp<0.83 or promised or a.drop>0.04) then
			-- Flint already adds Flames to W. Save the direct cast if this is enough.
			if not (flint and recent and a.hp>0.54 and not promised and a.drop<0.04) then
				local sc=score+(promised and 0.8 or 0)+(a.hp<0.27 and 0.45 or 0)
				if not best or sc>best then ally,best=u,sc end
			end
		elseif protect and not covered and not recent and not promised and a.d<=wr then
			local n=reflect and hb.enemies_in(units,a.x,a.y,900) or 0
			local pressure=a.near>0 or a.drop>=0.02
			local pair=heal and a.d<=er and NPC.GetMana(hero)>=(Ability.GetManaCost(fe) or 0)+(Ability.GetManaCost(pf) or 0)
			local injured=a.hp<0.74 and (pressure or ((pair or flint) and fight.can_heal(u)))
			if injured or (reflect and pressure and (n>=3 or ctx.big)) then
				local sc=score+math.min(n,5)*0.042+(a.hp<0.38 and 0.7 or 0)
				if not need or sc>need then shield,need=u,sc end
			end
		end
	end
	if ally and (not shield or best>=need) then return hb.cast_tgt(pf,ally,ctx) end
	if shield then
		local sent,cp,inst=hb.cast_tgt(fe,shield,ctx)
		if sent then hb.oracle_edict={owner=hero,unit=shield,t=t} end
		return sent,cp,inst
	end
	return false
end

-- A centre on the edge of cast range can still cover an ally. Keep
-- a small margin so a moving ally will not leave on the first tick.
local function healing_rain(hero,ctx,hx,hy,rng,radius)
	local rows=hb.support_rows(hero,ctx)
	local reach=math.max(0,radius-75)
	local best,x,y
	for _,a in ipairs(rows) do
		if a.hp<0.55 and a.d<=rng+reach and fight.can_heal(a.unit) then
			local f=math.min(1,rng/math.max(1,a.d))
			local px,py=hx+(a.x-hx)*f,hy+(a.y-hy)*f
			local score=1-a.hp
			for _,b in ipairs(rows) do
				if b.hp<0.88 and (b.x-px)^2+(b.y-py)^2<=reach^2 and fight.can_heal(b.unit) then
					score=score+1-b.hp+((b.drop or 0)>0 and 0.25 or 0)
				end
			end
			if not best or score>best then best,x,y=score,px,py end
		end
	end
	return x,y
end

function hb.oracle(hero,ctx,allow_fn)
	local sent,cp,instant=oracle_support(hero,ctx,allow_fn)
	if sent then return sent,cp,instant end
	if #ctx.units==0 then return false end
	local hx,hy=origin(hero)
	local units=ctx.units
	local rod=hb.find_ab(hero,{"oracle_rain_of_destiny_dc","oracle_rain_of_destiny"},allow_fn)
	-- Keep the heal available while the accepted Edict is still in flight.
	local pending=hb.oracle_edict
	local follow=pending and hb.find_ab(hero,{"oracle_purifying_flames_dc","oracle_purifying_flames"},allow_fn)
	if rod and hb.ready_ok(hero,rod,ctx) and not (follow and hb.ready_ok(hero,follow,ctx)
		and NPC.GetMana(hero)<(Ability.GetManaCost(rod) or 0)+(Ability.GetManaCost(follow) or 0)) then
		local rng=hb.ab_range(hero,rod,650)
		local radius=hb.radius(rod,650)
		local px,py=healing_rain(hero,ctx,hx,hy,rng,radius)
		if px then return hb.cast_pos(rod,px,py,ctx) end
		local x,y,sc,hits=fight.best_circle(hx,hy,units,radius,rng,0.2,ctx.focus)
		if x and (hits>=2 or sc>=2.2) then return hb.cast_pos(rod,x,y,ctx) end
	end
	local fend=hb.find_ab(hero,{"oracle_fortunes_end_dc","oracle_fortunes_end"},allow_fn)
	local wheel=fight.has_relic(hero,"wheel_of_fortune")
	if fend and hb.ready_ok(hero,fend,ctx) and not hb.oracle_edict and hb.can_channel(ctx,250) then
		local rng=hb.ab_range(hero,fend,850)
		local radius=hb.radius(fend,400)
		local u=fight.kite_unit(ctx,fend,hx,hy,units,rng,radius,ctx.focus,true)
		if fight.volley_target(u) then
			local n=hb.future_hits(units,u.x,u.y,radius,0.35)
			if n>=(wheel and 2 or 3) or fight.elite(u) then return hb.cast_tgt(fend,u.npc,ctx) end
		end
	end
	local pf=hb.find_ab(hero,{"oracle_purifying_flames_dc","oracle_purifying_flames"},allow_fn)
	if pf and not hb.oracle_edict and hb.ready_ok(hero,pf,ctx) then
		local rng=hb.ab_range(hero,pf,850)
		local damage=special(pf,{"damage"})
		-- A shielded or unkillable focus must not hide another possible finisher.
		local best,score
		local eta=Ability.GetCastPoint(pf,false) or 0.1
		for _,u in ipairs(units) do
			if u.hp and u.hp>0 and u.hp<=damage*0.65 and fight.volley_target(u) and not Entity.IsDormant(u.npc) then
				local d=dist(hx,hy,u.x,u.y)
				local rank=(u.weight or 1)+(u==ctx.focus and 0.6 or 0)-d*0.0002
				if d<=rng and (not best or rank>score) and hb.magic_finish(hero,u,damage,eta) then best,score=u,rank end
			end
		end
		if best then return hb.cast_tgt(pf,best.npc,ctx) end
	end
	return false
end

hb.SUPPORT.oracle=oracle_support
hb.DISPATCH.oracle = hb.oracle
end
