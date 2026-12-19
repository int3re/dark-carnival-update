return function(scope)
local hb, origin, precious_ok, fight = scope.hb, scope.origin, scope.precious_ok, scope.fight
local dist, has, B_UNIT, B_POINT = scope.dist, scope.has, scope.B_UNIT, scope.B_POINT
local ready, mark = scope.ready, scope.mark

-- Spend Chakra on useful mana and basic cooldowns, including on allies between waves.
local function chakra(hero,ctx,allow_fn)
	local ch=hb.find_ab(hero,{"keeper_of_the_light_chakra_magic","keeper_of_the_light_chakra_magic_dc"},allow_fn)
	if not ch or not hb.ready_ok(hero,ch,ctx) or not has(hb.ab_beh(ch),B_UNIT) then return false end
	local range=hb.ab_range(hero,ch,900)
	local amount=scope.special(ch,{"mana_restore"})
	if amount<=0 then amount=125 end
	local reduction=scope.special(ch,{"cooldown_reduction"})
	if reduction<=0 then reduction=2.5 end
	local best,rank,targets=nil,nil,0
	local beads=fight.has_relic(hero,"prayer_beads")
	for _,a in ipairs(hb.support_rows(hero,ctx)) do
		local u=a.unit
		local mana,cap=NPC.GetMana(u) or 0,NPC.GetMaxMana(u) or 0
		if a.d<=range and cap>0 then
			local restored=math.max(0,math.min(1,(cap-mana)/amount))
			local missing=1-mana/cap
			local cdr=0
			if #ctx.units>0 then
				for slot=0,2 do
					local spell=NPC.GetAbilityByIndex(u,slot)
					if spell and spell~=ch and Ability.GetLevel(spell)>0 and not Ability.IsHidden(spell) then
						cdr=cdr+math.min(1,math.max(0,Ability.GetCooldown(spell) or 0)/reduction)
					end
				end
			end
			if restored>=0.35 or missing>0.60 or cdr>=1.5 then
				targets=targets+1
				local sc=restored*0.52+missing+math.min(2,cdr)*0.20+(mana/cap<=0.2 and 0.45 or 0)
				if not rank or sc>rank then best,rank=u,sc end
			end
		end
	end
	if best and rank>=((beads and targets>=2) and 0.25 or 0.53) then return hb.cast_tgt(ch,best,ctx) end
	return false
end

hb.SUPPORT.keeper_of_the_light=chakra

function hb.kotl(hero, ctx, allow_fn)
	local hx, hy = origin(hero)
	local units = ctx.units

	-- 1) Spirit Form FIRST (makes Illuminate instant/unchanneled; Wizard's Staff deals AoE aura damage!)
	local sf = hb.find_ab(hero, {"keeper_of_the_light_spirit_form"}, allow_fn)
	local wstaff = fight.has_relic(hero,"wizards_staff")
	if sf and not hb.has_mod(hero,"modifier_keeper_of_the_light_spirit_form") and hb.ready_ok(hero, sf, ctx) and (precious_ok(ctx) or #units >= (wstaff and 2 or 3)) then
		return hb.cast_nt(sf, ctx)
	end

	local sent,cp,inst=chakra(hero,ctx,allow_fn)
	if sent then return sent,cp,inst end

	-- 3) Radiant Bind (Dark Carnival: POINT | AOE magic-resistance reduction debuff FIRST!)
	local rb = hb.find_ab(hero, {"keeper_of_the_light_radiant_bind_dc", "keeper_of_the_light_radiant_bind"}, allow_fn)
	if rb and hb.ready_ok(hero, rb, ctx) then
		local rng = hb.ab_range(hero, rb, 750)
		local beh = hb.ab_beh(rb)
		if has(beh, B_POINT) then
			local x, y, sc, hits = fight.best_circle(hx, hy, units, hb.radius(rb,300), rng, 0.2, ctx.focus)
			if x and (hits >= 2 or sc >= 2.2) then
				return hb.cast_pos(rb, x, y, ctx)
			end
		elseif has(beh, B_UNIT) then
			local u = fight.kite_unit(ctx,rb,hx, hy, units, rng, 0, ctx.focus, true)
			if u then return hb.cast_tgt(rb, u.npc, ctx) end
		end
	end

	-- 4) Will-o-Wisp (Scepter AoE sleep/control on dense pack or boss)
	local wisp = hb.find_ab(hero, {"keeper_of_the_light_will_o_wisp"}, allow_fn)
	if wisp and hb.ready_ok(hero, wisp, ctx) and precious_ok(ctx) then
		local rng = hb.ab_range(hero, wisp, 900)
		local x, y, sc, hits = fight.best_circle(hx, hy, units, 650, rng, 0.4, ctx.focus)
		if x and (hits >= 4 or sc >= 3.5) then
			return hb.cast_pos(wisp, x, y, ctx)
		end
	end

	-- 5) Blinding Light (knockback + miss; Sanctified Shroud grants allies inside a damage barrier!)
	local bl = hb.find_ab(hero, {"keeper_of_the_light_blinding_light"}, allow_fn)
	if bl and hb.ready_ok(hero, bl, ctx) then
		local rng = hb.ab_range(hero, bl, 600)
		local shroud = fight.has_relic(hero,"sanctified_shroud")
		if shroud then
			local ally = hb.aid_target(hero,ctx,rng,0.65,false)
			if ally then
				local ax, ay = origin(ally)
				if hb.future_hits(units, ax, ay, hb.radius(bl,550), 0.2) >= 1 then
					return hb.cast_pos(bl, ax, ay, ctx)
				end
			end
		end
		local x, y, sc, hits = fight.best_circle(hx, hy, units, hb.radius(bl,550), rng, 0.2, ctx.focus)
		if x and (hits >= 2 or sc >= 2.2 or hb.enemies_in(units, hx, hy, 350) >= 1) then
			return hb.cast_pos(bl, x, y, ctx)
		end
	end

	-- 6) Illuminate (prefer Spirit Form instant Illuminate; regular Illuminate only when safe!)
	local ill_sf = hb.find_ab(hero, {"keeper_of_the_light_spirit_form_illuminate"}, allow_fn)
	local ill = (ill_sf and not Ability.IsHidden(ill_sf) and ill_sf) or hb.find_ab(hero, {"keeper_of_the_light_illuminate"}, allow_fn)
	if ill and hb.ready_ok(hero, ill, ctx) then
		local is_sf = (ill == ill_sf) or hb.has_mod(hero, "modifier_keeper_of_the_light_spirit_form")
		if is_sf or (ctx.hp >= 0.48 and hb.can_channel(ctx,320)) then
			local saddle=fight.has_relic(hero,"celestial_saddle")
			local width=hb.radius(ill,400)
			local x,y,sc,hits=fight.best_line(hx,hy,units,width,1550,900,0.65,ctx.focus)
			if x and (hits>=2 or sc>=2.0 or (saddle and is_sf and ctx.focus and fight.elite(ctx.focus))) then
				return hb.cast_pos(ill, x, y, ctx)
			end
		end
	end
	return false
end

-- KotL safety helper: if channeling regular Illuminate while swarmed at low HP or standing in danger,
-- release Illuminate early so it blasts the wave AND lets KotL dodge instead of dying mid-channel!
function fight.kotl_check_release(hero, units, tag, push, danger_fn)
	if not hero or not Entity.IsAlive(hero) then return false end
	local hname = (NPC.GetUnitName(hero) or ""):lower()
	if not hname:find("keeper_of_the_light", 1, true) then return false end
	if not NPC.IsChannellingAbility(hero) then return false end
	local rel = NPC.GetAbility(hero, "keeper_of_the_light_illuminate_end")
	if not rel or Ability.IsHidden(rel) then
		rel=NPC.GetAbility(hero,"keeper_of_the_light_spirit_form_illuminate_end")
	end
	if not rel or Ability.IsHidden(rel) or not ready(hero, rel) then return false end
	local hx, hy = origin(hero)
	local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
	local in_hazard = danger_fn and (danger_fn(hx, hy) or 0) > 0
	local swarmed = false
	if hp < 0.58 and units then
		for i = 1, #units do
			if dist(hx, hy, units[i].x, units[i].y) <= 270 then swarmed = true; break end
		end
	end
	if in_hazard or swarmed then
		if Ability.CastNoTarget(rel, false, push == true, true, tag or "dc_kotl")==false then return false end
		mark(rel)
		return true
	end
	return false
end

hb.DISPATCH.keeper_of_the_light = hb.kotl
end
