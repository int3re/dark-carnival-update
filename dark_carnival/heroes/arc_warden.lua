return function(scope)
local hb, optional, fight, dist = scope.hb, scope.optional, scope.fight, scope.dist
local origin, mark, sent, MUTED = scope.origin, scope.mark, scope.sent, scope.MUTED
local HEXED, __hero_channel_like, SILENCED, ready = scope.HEXED, scope.__hero_channel_like, scope.SILENCED, scope.ready
local has, B_NO_TARGET, B_POINT, TEAM_FRIENDLY_BIT = scope.has, scope.B_NO_TARGET, scope.B_POINT, scope.TEAM_FRIENDLY_BIT
local lead, fighting_range = scope.lead, scope.fighting_range

--#region Hero: Arc Warden
-- Dedicated Arc Warden brain + continuous Tempest Double clone controller:
--   * Bulletproof clone detection: NPC.IsTempestDouble + dynamic modifier scan (*tempest_double* / *riftshadow*) + owner/controllability check.
--   * Runs continuously from fight.micro_summons_tick (even while main hero dodges, orb-walks, channels, or is DEAD!).
--   * Magnetic Field (arc_warden_magnetic_field_dc): ALWAYS placed UNDER main hero/allies/clone (never on enemies!),
--     stacking charges with Double Bubble souvenir (item_dark_carnival_relic_double_bubble).
--   * Summon Runes (arc_warden_summon_runes_dc): spawns power runes under the hero so plates.grab_nearby_rune
--     instantly picks them up via DOTA_UNIT_ORDER_PICKUP_RUNE; clone can also grab runes near itself if main hero is dead/far!
--   * Flux (arc_warden_flux_dc): heals & buffs critically hurt main hero/ally when needed, else nukes & knocks back around focus!
--   * Clone uses ALL active items (slots 0..5 + neutral slot 16), retargets prio_destroy/bosses immediately, closes range, and kites at low HP.
--   * Souvenirs: Double Bubble, Flux Repulsor, Blastfire Wraith (auto-skips passive Spark Wraith), Attunement Core.

function hb.aw_is_my_double(hero, npc)
	if not npc or npc == hero or not Entity.IsEntity(npc) or not Entity.IsAlive(npc) or Entity.IsDormant(npc) then return false end
	if Entity.GetTeamNum(npc) ~= Entity.GetTeamNum(hero) then return false end
	local un = (NPC.GetUnitName(npc) or ""):lower()
	if not un:find("arc_warden", 1, true) then return false end
	-- 1) Check ownership / player control FIRST so we never try to control a teammate's clone
	local lp=Players.GetLocal()
	local pid=lp and Player.GetPlayerID and Player.GetPlayerID(lp)
	if not hb.golem.owned(hero,npc,pid) then return false end
	-- 2) Check Tempest Double / Riftshadow / Illusion identity (handles both vanilla & _dc modifiers!)
	if optional.isDouble then
		local ok_td, is_td = pcall(optional.isDouble, npc)
		if ok_td and is_td then return true end
	end
	if NPC.HasModifier(npc, "modifier_arc_warden_tempest_double")
		or NPC.HasModifier(npc, "modifier_arc_warden_tempest_double_dc")
		or NPC.HasModifier(npc, "modifier_item_dark_carnival_relic_riftshadow_crystal") then
		return true
	end
	if NPC.GetModifiers and Modifier and Modifier.GetName then
		local ok_m, mods = pcall(NPC.GetModifiers, npc)
		if ok_m and type(mods) == "table" then
			for i = 1, #mods do
				local ok_n, mn = pcall(Modifier.GetName, mods[i])
				if ok_n and type(mn) == "string" then
					local ml = mn:lower()
					if ml:find("tempest_double", 1, true) or ml:find("riftshadow", 1, true) then
						return true
					end
				end
			end
		end
	end
	-- 3) Any owned/controllable Arc Warden clone that isn't a plain Manta illusion
	if not NPC.IsIllusion(npc) then
		return true
	end
	return false
end

-- Check if a point is walkable and free of active boss/AoE hazards
function hb.aw_safe_pt(x, y, z, danger_fn)
	if GridNav and GridNav.IsTraversable then
		local ok_g, trav = pcall(GridNav.IsTraversable, Vector(x, y, z or 0))
		if ok_g and trav == false then return false end
	end
	if danger_fn and (danger_fn(x, y) or 0) > 0.25 then return false end
	return true
end

-- Read Magnetic Field buff status and remaining duration on any unit (handles both vanilla and _dc modifier names)
function hb.aw_mf_info(unit, t)
	if not unit or not Entity.IsAlive(unit) then return false, 0, 0 end
	t = t or GameRules.GetGameTime()
	local best_rem, count, names = 0, 0, {}
	if NPC.GetModifiers and Modifier and Modifier.GetName then
		local ok_m, mods = pcall(NPC.GetModifiers, unit)
		if ok_m and type(mods) == "table" then
			for i = 1, #mods do
				local m = mods[i]
				local ok_n, mn = pcall(Modifier.GetName, m)
				if ok_n and type(mn) == "string" then
					local ml = mn:lower()
					if ml:find("magnetic_field", 1, true) and not ml:find("thinker", 1, true) then
						names[ml]=(names[ml] or 0)+1
						count=math.max(count,names[ml])
						local die = (Modifier.GetDieTime and Modifier.GetDieTime(m)) or 0
						local rem = die > 0 and math.max(0, die - t) or 1.5
						if rem > best_rem then best_rem = rem end
					end
				end
			end
		end
	end
	if count==0 and (NPC.HasModifier(unit,"modifier_arc_warden_magnetic_field_attack_speed")
		or NPC.HasModifier(unit,"modifier_arc_warden_magnetic_field_dc_attack_speed")) then
		return true, 2.0, 1
	end
	return count > 0, best_rem, count
end

function hb.aw_mf_radius(ab)
	if ab and optional.specialValue then
		for _, k in ipairs({"radius", "aoe_radius"}) do
			local ok_v, v = pcall(optional.specialValue, ab, k)
			if ok_v and type(v) == "number" and v >= 150 and v <= 900 then return v end
		end
	end
	return 300
end

function hb.aw_mf_duration(ab)
	if ab and optional.specialValue then
		for _, k in ipairs({"duration", "field_duration"}) do
			local ok_v, v = pcall(optional.specialValue, ab, k)
			if ok_v and type(v) == "number" and v >= 2.0 and v <= 20.0 then return v end
		end
	end
	return 3+math.max(1,math.min(4,ab and Ability.GetLevel(ab) or 1))
end

function hb.aw_has_double_bubble(hero, clone, mf_ab)
	if hero and Entity.IsAlive(hero) and fight.has_relic(hero,"double_bubble") then
		return true
	end
	if clone and Entity.IsAlive(clone) and fight.has_relic(clone,"double_bubble") then
		return true
	end
	if mf_ab and Ability.GetCurrentCharges then
		local ok_c, ch = pcall(Ability.GetCurrentCharges, mf_ab)
		if ok_c and type(ch) == "number" and ch >= 2 then return true end
	end
	return false
end

function hb.aw_record_field(x, y, r, dur, t, source)
	t = t or GameRules.GetGameTime()
	local until_t = t + math.max(2.5, dur or 5.5)
	hb.aw_fields = hb.aw_fields or {}
	local kept = {}
	for i = 1, #hb.aw_fields do
		local f = hb.aw_fields[i]
		if f and t < f.until_t then kept[#kept + 1] = f end
	end
	kept[#kept + 1] = {x = x, y = y, r = r or 325, until_t = until_t, created = t, source = source or "hero"}
	hb.aw_fields = kept
	hb.aw_mf_cast_t = t
	fight.aw_field = kept[#kept]
end

-- Count attack opportunities around the unit that will stand in the field.
-- Map-wide scan size and the clone's mere presence are not reasons to spend a charge.
function hb.aw_field_need(unit,units,t,dbl,ctx,partner)
	if ctx.dodge_pending or ctx.exit_rush or ctx.last_hit or (ctx.wave_left and ctx.wave_left<=2) then return false end
	local elapsed=t-(hb.aw_mf_cast_t or -99)
	if elapsed>=0 and elapsed<(dbl and 1.5 or 0.75) then return false end
	local x,y=origin(unit)
	local reach=(NPC.GetAttackRange(unit) or 600)+(NPC.GetAttackRangeBonus(unit) or 0)
	local damage=math.max(1,scope.attack_damage(unit))
	local n,sturdy,contact,elite,boss=0,0,0,false,false
	for _,u in ipairs(units) do
		local dx,dy=u.x-x,u.y-y
		local r=reach+math.min(65,u.hull or 24)
		local px,py=dx+(u.vx or 0)*0.35,dy+(u.vy or 0)*0.35
		if dx*dx+dy*dy<=r*r and px*px+py*py<=(r+50)^2 and fight.volley_target(u,true) then
			n=n+1
			local hits=math.min(u.hits_to_kill or math.huge,Entity.GetHealth(u.npc)/damage)
			if hits>1 then
				sturdy=sturdy+1
				if fight.elite(u) then elite=true end
				if (u.big or u.boss_prof) and hits>=5 then boss=true end
			end
			if u.on_me or dx*dx+dy*dy<=300*300 then contact=contact+1 end
		end
	end
	local hurt=Entity.GetHealth(unit)<0.45*math.max(1,Entity.GetMaxHealth(unit))
	if not (elite or (n>=4 and sturdy>=2) or (n>=6 and sturdy>=1) or (hurt and contact>=1)) then return false end
	-- Modifier replication lags, and one field can grant multiple modifiers.
	-- Also count our accepted casts by position, shared between both units.
	local _,rem,buffs=hb.aw_mf_info(unit,t)
	local active=0
	for _,f in ipairs(hb.aw_fields or {}) do
		if t>=f.created and f.until_t-t>(dbl and 0 or 0.65) and dist(x,y,f.x,f.y)<=f.r then active=active+1 end
	end
	if rem>0.65 then active=math.max(active,buffs) end
	if active==0 then return true,n,1 end
	if not dbl and partner and active==1 and not hb.aw_mf_info(partner,t) then
		local px,py=origin(partner)
		for _,f in ipairs(hb.aw_fields or {}) do
			if f.until_t-t>0.65 and dist(px,py,f.x,f.y)<=f.r then return false end
		end
		return true,n,1
	end
	if not dbl or active>=2 or ctx.breakout then return false end
	if (ctx.kiting or ctx.trapped) and not (contact>=3 and n>=7 and sturdy>=3 and not hurt) then return false end
	if boss or (n>=7 and sturdy>=3) then return true,n,2 end
	return false
end

-- Return freshest active Magnetic Field (preferring one nearest to (px, py) or covering it)
function hb.aw_active_field(px, py, t)
	t = t or GameRules.GetGameTime()
	local fields = hb.aw_fields
	if not fields or #fields == 0 then
		fight.aw_field = nil
		return nil
	end
	local best, best_sc = nil, -1e9
	local alive = {}
	for i = 1, #fields do
		local f = fields[i]
		if f and t < f.until_t then
			alive[#alive + 1] = f
			local d = (px and py) and dist(px, py, f.x, f.y) or 0
			local rem = f.until_t - t
			local sc = rem * 60 - d
			if sc > best_sc then best_sc, best = sc, f end
		end
	end
	hb.aw_fields = alive
	fight.aw_field = best
	return best
end

-- Find all currently alive owned Tempest Doubles for Arc Warden
function hb.aw_find_clones(hero)
	local all_h = fight.heroes()
	local clones, seen_c = {}, {}
	for i = 1, #all_h do
		local c = all_h[i]
		if hb.aw_is_my_double(hero, c) then
			local cid = Entity.GetIndex(c)
			if not seen_c[cid] then seen_c[cid] = true; clones[#clones + 1] = c end
		end
	end
	for _, npc in ipairs(fight.world()) do
		if hb.aw_is_my_double(hero, npc) then
			local cid = Entity.GetIndex(npc)
			if not seen_c[cid] then seen_c[cid] = true; clones[#clones + 1] = npc end
		end
	end
	return clones
end

-- Compute optimal Magnetic Field placement (Max-DPS overlap):
--   1) When both hero and clone are close enough (<= 2*r - 85), center between them so BOTH get full AS + 100% Evasion!
--   2) Slightly shift away from the nearest melee threat (keeping hero/clone inside!) so melee enemies stay OUTSIDE the bubble.
--   3) When kiting, bias ~0.30*r in the retreat direction so the hero stays inside while stepping back.
function hb.aw_best_field_pos(caster, hero, hero_alive, partner, units, rng, rad, kiting, danger_fn)
	local cpos = Entity.GetAbsOrigin(caster)
	local cx, cy, cz = cpos.x, cpos.y, cpos.z
	local ax, ay = cx, cy
	local use_hero = hero_alive and hero ~= nil
	if use_hero then
		ax, ay = origin(hero)
	end
	local bx, by = nil, nil
	if partner and Entity.IsAlive(partner) and partner ~= hero then
		bx, by = origin(partner)
	elseif not use_hero then
		bx, by = nil, nil
	end

	local tx, ty = ax, ay
	local safe_rad = math.max(120, (rad or 325) - 55)
	if bx and by then
		local dhc = dist(ax, ay, bx, by)
		if dhc <= safe_rad * 1.92 then
			-- Cover BOTH hero and clone (weighted 58% toward main hero so main hero has extra breathing room)
			tx = ax * 0.58 + bx * 0.42
			ty = ay * 0.58 + by * 0.42
		elseif caster ~= hero and dist(cx, cy, ax, ay) > rng then
			-- Clone out of range of main hero -> place under clone
			tx, ty = cx, cy
		end
	elseif caster ~= hero and (not use_hero or dist(cx, cy, ax, ay) > rng) then
		tx, ty = cx, cy
	end

	-- Edge-evasion / kite offset: shift slightly away from nearest melee enemy while guaranteeing anchor stays inside!
	local near = units and #units > 0 and fight.nearest(tx, ty, units) or nil
	if near then
		local nd = dist(tx, ty, near.x, near.y)
		if nd > 1 and nd < 560 and (kiting or not near.ranged) then
			local shift = kiting and math.min(115, safe_rad * 0.36) or math.min(75, safe_rad * 0.24)
			local sx, sy = (tx - near.x) / nd, (ty - near.y) / nd
			local cand_x, cand_y = tx + sx * shift, ty + sy * shift
			local anchor_ok = dist(ax, ay, cand_x, cand_y) <= safe_rad
			local partner_ok = (not bx) or (dist(ax, ay, bx, by) > safe_rad * 1.92) or (dist(bx, by, cand_x, cand_y) <= safe_rad + 15)
			if anchor_ok and partner_ok and hb.aw_safe_pt(cand_x, cand_y, cz, danger_fn) then
				tx, ty = cand_x, cand_y
			end
		end
	end

	-- Clamp within cast range of caster
	local dc = dist(cx, cy, tx, ty)
	if rng > 0 and dc > rng - 15 then
		local scale = (rng - 15) / math.max(1, dc)
		tx = cx + (tx - cx) * scale
		ty = cy + (ty - cy) * scale
	end
	return tx, ty, cz
end

-- Each field protects only against attackers outside its own boundary.
-- Project an approaching melee unit a little way through the next swing.
-- Match the normal attack selector, including collision radii, but
-- never walk out for a target already moving out of reach.
function fight.aw_shot(hero,u,x,y)
	if not (u and u.npc and fight.volley_target(u,true)) then return false end
	local r=NPC.GetAttackRange(hero)+NPC.GetAttackRangeBonus(hero)+(NPC.GetHullRadius(hero) or 24)+(u.hull or 24)
	local dx,dy=u.x-x,u.y-y
	return dx*dx+dy*dy<=r*r and (dx+0.12*(u.vx or 0))^2+(dy+0.12*(u.vy or 0))^2<=r*r
end

function fight.aw_trace(hero,t,action,report)
	if not hb.aw_fields or #hb.aw_fields==0 then return end
	local x,y=origin(hero)
	local last=hb.aw_trace_t
	if last and t>=last and t-last<0.24 and action==hb.aw_trace_action then return end
	hb.aw_trace_t,hb.aw_trace_action=t,action
	local n,centers=0,{}
	for _,f in ipairs(hb.aw_fields) do
		if t>=f.created and t<f.until_t then
			local margin=f.r-dist(x,y,f.x,f.y)
			if margin>=0 then n=n+1 end
			centers[#centers+1]=string.format("%s(%.0f,%.0f) r=%.0f край=%+.0f",f.source,f.x,f.y,f.r,margin)
		end
	end
	if #centers==0 then return end
	local buff=hb.aw_mf_info(hero,t)
	report("FIELD",action..n..tostring(buff),string.format("%s я=(%.0f,%.0f) внутри=%d баф=%s %s",
		action,x,y,n,tostring(buff),table.concat(centers," ")),1.0)
end

function fight.aw_hold(hero,units,t)
	if not hb.aw_fields or #hb.aw_fields==0 then return false end
	local x,y=origin(hero)
	local covered={}
	for _,f in ipairs(hb.aw_fields) do
		if t>=f.created and f.until_t-t>0.35 and dist(x,y,f.x,f.y)<=f.r-10 then
			covered[#covered+1]=f
		end
	end
	if #covered==0 or not hb.aw_mf_info(hero,t) then return false end
	local reach=NPC.GetAttackRange(hero)+NPC.GetAttackRangeBonus(hero)
	local in_range=false
	for _,u in ipairs(units) do
		local d=dist(x,y,u.x,u.y)
		if d<=math.max(900,reach+(NPC.GetHullRadius(hero) or 24)+(u.hull or 24)) and fight.volley_target(u,true) then
			if not in_range and fight.aw_shot(hero,u,x,y) then in_range=true end
			if d<=math.max(350,(u.reach or 0)+65) or u.on_me or u.ranged then
				local safe=false
				for _,f in ipairs(covered) do
					if dist(f.x,f.y,u.x,u.y)>f.r+10 and
						dist(f.x,f.y,u.x+(u.vx or 0)*0.20,u.y+(u.vy or 0)*0.20)>f.r+10 then
						safe=true
						break
					end
				end
				if not safe then return false end
			end
		end
	end
	return in_range
end

-- Aim the first edge at the nearest attacker. For the second, put the
-- anchor between the two centers. Recompute from the actual position.
local function edge_center(caster,anchor,units,r,rng,layer,t,ctx)
	local x,y=origin(anchor)
	local z=Entity.GetAbsOrigin(anchor).z
	local cx,cy=origin(caster)
	local dx,dy
	if layer==2 then
		for _,f in ipairs(hb.aw_fields or {}) do
			if f.until_t-t>0.65 and dist(x,y,f.x,f.y)<=f.r then
				dx,dy=x-f.x,y-f.y
				break
			end
		end
	end
	if not dx or dx*dx+dy*dy<1 then
		local best=math.huge
		for _,u in ipairs(units) do
			local d=(x-u.x)^2+(y-u.y)^2
			if d<best and d>1 and fight.volley_target(u,true) then
				dx,dy,best=x-u.x,y-u.y,d
			end
		end
	end
	if not dx or dx*dx+dy*dy<1 then return end
	local offset=r-(ctx.kiting and 85 or 26)
	local scale=offset/math.sqrt(dx*dx+dy*dy)
	dx,dy=dx*scale,dy*scale
	local px,py=x+dx,y+dy
	if dist(cx,cy,px,py)<=rng-15 then return px,py,z end
end

-- Choose the anchor before evaluating the cast. A remote double must
-- measure its own wave and place its shield on itself.
function hb.aw_field_point(caster,hero,clone,units,mf,ctx,t)
	local r=hb.aw_mf_radius(mf)
	local rng=hb.ab_range(caster,mf,900)
	local dbl=hb.aw_has_double_bubble(hero,clone,mf)
	local alive=hero and Entity.IsAlive(hero)
	local paired=alive and clone and Entity.IsAlive(clone)
	if paired then
		local hx,hy=origin(hero)
		paired=dist(hx,hy,origin(clone))<=math.min(500,(r-55)*1.92)
	end
	local anchor=paired and hero or caster
	local want,count,layer=hb.aw_field_need(anchor,units,t,dbl,ctx,paired and clone)
	if not want then return end
	local ax,ay=origin(anchor)
	if ctx.danger_fn and (ctx.danger_fn(ax,ay) or 0)>0.25 then return end
	local x,y,z
	if dbl then x,y,z=edge_center(caster,anchor,units,r,rng,layer,t,ctx) end
	if not x then
		x,y,z=hb.aw_best_field_pos(caster,anchor,true,paired and clone or nil,units,rng,r,ctx.kiting,ctx.danger_fn)
	end
	return x,y,z,r,count,layer
end

function hb.aw_main_field(hero,clone,units,mf,ctx,t)
	local x,y,_,r,n,layer=hb.aw_field_point(hero,hero,clone,units,mf,ctx,t)
	if not x then return false end
	local ok,cp,inst=hb.cast_pos(mf,x,y,ctx)
	if ok then
		hb.aw_record_field(x,y,r,hb.aw_mf_duration(mf),t)
		ctx.aim_log=string.format(" · поле %d, в радиусе атаки %d, центр=(%.0f,%.0f) r=%.0f",layer,n,x,y,r)
	end
	return ok,cp,inst
end

function hb.aw_clone_order(player, clone, ord, target, pos, ab, ctx)
	if ab and (Ability.GetName(ab) or ""):find("^arc_warden_") then
		if ctx.enabled and not ctx.enabled(ab) then return false end
		if fight.nether_ward(ctx.hero or Heroes.GetLocal(),clone,ab) then return false end
	end
	if ord==Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET and not fight.live_target(clone,target) then return false end
	local push = ctx.push == true
	local ok,accepted = pcall(Player.PrepareUnitOrders, player, ord, target, pos or Vector(0, 0, 0), ab,
		Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, clone, false, false, push, true, ctx.tag)
	ok=ok and accepted~=false
	if ok and ab then mark(ab) end
	return ok
end

hb.AW_CLONE_SELF_ITEMS = {
	"item_black_king_bar", "item_satanic", "item_crimson_guard", "item_pipe",
	"item_guardian_greaves", "item_mekansm", "item_manta", "item_shivas_guard",
	"item_blade_mail", "item_bloodstone", "item_phase_boots", "item_buckler",
	"item_boots_of_bearing", "item_dc_boots_of_bearing", "item_ancient_janggo",
	"item_dc_havoc_hammer", "item_havoc_hammer", "item_dc_ogre_seal_totem", "item_ogre_seal_totem",
	"item_dc_trickster_cloak", "item_dc_ofrenda", "item_caduceus", "item_bloodslinger",
	"item_dark_carnival_relic_shukuchi", "item_eternal_shroud",
	"item_silver_edge", "item_invis_sword",
}
hb.AW_CLONE_TOGGLE_ITEMS = {
	"item_armlet", "item_berserkers_sabatons", "item_revenants_brooch",
}
hb.AW_CLONE_TARGET_ITEMS = {
	"item_bloodthorn", "item_orchid", "item_sheepstick", "item_nullifier",
	"item_ethereal_blade", "item_dagon_5", "item_dagon_4", "item_dagon_3", "item_dagon_2", "item_dagon",
	"item_dc_devils_will", "item_rod_of_atos", "item_diffusal_blade", "item_disperser",
}
hb.AW_CLONE_POINT_ITEMS = {
	"item_gungir", "item_veil_of_discord", "item_crellas_crozier", "item_fallen_sky",
}
hb.AW_DEBUFF_MODS = {
	item_bloodthorn = {"modifier_bloodthorn_debuff", "modifier_orchid_malevolence_debuff"},
	item_orchid = {"modifier_orchid_malevolence_debuff", "modifier_bloodthorn_debuff"},
	item_sheepstick = {"modifier_sheepstick_debuff"},
	item_nullifier = {"modifier_item_nullifier_mute"},
	item_veil_of_discord = {"modifier_item_veil_of_discord_debuff"},
}
-- Items whose exact timing/chaining is exclusively orchestrated by fight.arc_warden_burst_items
-- (prevents generic fight.use_item from self-silencing with MoM before spells or double-stacking clone debuffs!)
hb.AW_MANAGED_ITEMS = {
	item_mjollnir = true, item_dc_mjollnir = true,
	item_mask_of_madness = true,
	item_refresher = true,
	item_bloodthorn = true,
	item_orchid = true,
	item_sheepstick = true,
	item_nullifier = true,
	item_veil_of_discord = true,
}

function fight.aw_item_managed(iname)
	return iname ~= nil and hb.AW_MANAGED_ITEMS[iname] == true
end

-- Item-safe readiness check (works for regular, neutral, and custom DC items even if Ability.GetLevel == 0)
function hb.aw_item_ready(unit, it, mana, t)
	if not (it and hb.valid_ab(it)) then return false end
	if not scope.item_is_active(it) then return false end
	if fight.item_buff_active(unit,it) then return false end
	local idx = Entity.GetIndex(it)
	local last = sent[idx]
	if last then
		local dt = (t or GameRules.GetGameTime()) - last
		if dt < 0 then
			sent[idx] = nil
		elseif dt < 0.42 then
			return false
		end
	end
	return Ability.IsCastable(it, mana)
end

-- Check remaining duration of a debuff modifier list on an enemy (for clean main+clone debuff chaining!)
function hb.aw_debuff_rem(npc, mods, t)
	if not (npc and mods) then return 0 end
	t = t or GameRules.GetGameTime()
	local best = 0
	for i = 1, #mods do
		local m = NPC.GetModifier and NPC.GetModifier(npc, mods[i]) or nil
		if m then
			local die = (Modifier.GetDieTime and Modifier.GetDieTime(m)) or 0
			local rem = die > 0 and math.max(0, die - t) or 1.5
			if rem > best then best = rem end
		elseif NPC.HasModifier(npc, mods[i]) then
			if 1.5 > best then best = 1.5 end
		end
	end
	return best
end

-- Pick best target for a debuff item (chains onto focus when rem <= 0.6s, else picks 2nd best un-debuffed enemy!)
-- Prevent a double cast while the server is still applying the first copy.
local pending_debuffs=setmetatable({},{__mode="k"})
function hb.aw_debuff_sent(name,npc,t)
	local mods=hb.AW_DEBUFF_MODS[name]
	if not mods then return end
	local row=pending_debuffs[npc] or {}
	pending_debuffs[npc]=row
	for _,mod in ipairs(mods) do row[mod]=t end
end

function hb.aw_pick_debuff_target(cx,cy,units,rng,focus,mods,t,caster,ctx,name)
	local function eligible(u)
		if not (u and u.npc and u.x and u.y and u.visible~=false and not u.decoy and not u.attack_only)
			or u.immune or u.prio_destroy or (u.hp or 1)<=0 or dist(cx,cy,u.x,u.y)>rng
			or not fight.live_target(caster,u.npc) then return false end
		if not mods then return true end
		local row=pending_debuffs[u.npc]
		if row then
			for _,mod in ipairs(mods) do
				local prev=row[mod]
				if prev and t>=prev and t-prev<0.6 then return false end
			end
		end
		return hb.aw_debuff_rem(u.npc,mods,t)<=0.60
	end
	if ctx and fight.boss_item(ctx,name) then
		local boss=ctx.boss_u
		if fight.boss_available(boss) and eligible(boss) then return boss end
		return nil
	end
	if eligible(focus) then return focus end
	local best,best_sc=nil,-1e9
	for _,u in ipairs(units) do
		if u~=focus and eligible(u) then
			local sc=(u.big and 500 or 0)+(u.hero and 400 or 0)+(u.weight or 1)*40
				+(u.hp or 0)*0.02-dist(cx,cy,u.x,u.y)*0.1
			if sc>best_sc then best_sc,best=sc,u end
		end
	end
	return best
end

function hb.aw_clone_use_items(player, clone, hero, hero_alive, units, focus, ctx, spells_ready_any)
	if ctx.items_enabled==false or NPC.HasState(clone, MUTED) then return 0 end
	local t = GameRules.GetGameTime()
	local cx, cy = origin(clone)
	local cz = Entity.GetAbsOrigin(clone).z
	local chp = Entity.GetHealth(clone) / math.max(1, Entity.GetMaxHealth(clone))
	local cmana = NPC.GetMana(clone) or 0
	local inv = {}
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(clone, slot)
		if it and hb.valid_ab(it) then
			local ok_n, nm = pcall(Ability.GetName, it)
			if ok_n and nm and nm ~= "" then inv[nm] = it end
		end
	end
	local neut = NPC.GetItemByIndex(clone, 16)
	if neut and hb.valid_ab(neut) then
		local ok_n, nm = pcall(Ability.GetName, neut)
		if ok_n and nm and nm ~= "" then inv[nm] = neut end
	end

	local fired = 0
	local max_fire = 3
	local function note(it)
		fired=fired+1
		cmana=math.max(0,cmana-math.max(0,Ability.GetManaCost(it) or 0))
	end

	-- Use the same target, charge and effect checks as the main hero.
	-- The order must go to the double even if the hero has died.
	local shield=inv.item_mjollnir or inv.item_dc_mjollnir
	local boots=inv.item_slippers_of_the_abyss or inv.item_dc_slippers_of_the_abyss
	if shield or boots then
		local item_ctx={hero=clone,units=units,tag=ctx.tag,push=ctx.push,
			double_order=function(it,tgt)
				local ord=tgt and Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET or Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_NO_TARGET
				return hb.aw_clone_order(player,clone,ord,tgt,nil,it,ctx)
			end}
		if shield and #units>0 and fight.use_item(shield,item_ctx) then note(shield) end
		if boots and Ability.IsCastable(boots,cmana) and fight.use_item(boots,item_ctx) then note(boots) end
	end
	if #units==0 then return fired,cmana end

	-- 0) Clone free DPS toggles (Armlet / Berserker's Sabatons / Revenant's Brooch)
	for i = 1, #hb.AW_CLONE_TOGGLE_ITEMS do
		if fired >= max_fire then break end
		local nm = hb.AW_CLONE_TOGGLE_ITEMS[i]
		local it = inv[nm]
		if it and hb.aw_item_ready(clone, it, cmana, t) and Ability.GetToggleState and not Ability.GetToggleState(it) then
			local ok_t = (nm ~= "item_revenants_brooch") or (cmana >= 120)
			if ok_t and hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TOGGLE, nil, nil, it, ctx) then
				note(it)
			end
		end
	end

	-- 1) Solar Crest / Lotus / Pavise / Glimmer / Disperser on main hero (if alive & close) or clone
	for _, sname in ipairs({"item_solar_crest", "item_lotus_orb", "item_pavise", "item_glimmer_cape", "item_disperser"}) do
		if fired >= max_fire then break end
		local it = inv[sname]
		if it and hb.aw_item_ready(clone, it, cmana, t) then
			local rng = hb.ab_range(clone, it, 800)
			local mod = (sname == "item_lotus_orb" and "modifier_item_lotus_orb_active")
				or (sname == "item_pavise" and "modifier_item_pavise_shield")
				or (sname == "item_glimmer_cape" and "modifier_item_glimmer_cape_fade")
				or (sname == "item_disperser" and "modifier_item_disperser_movespeed_buff")
				or "modifier_item_solar_crest_armor_addition"
			local main_hp_i = hero_alive and (Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))) or 1
			local need_save_only = (sname == "item_glimmer_cape")
			local tgt = nil
			if hero_alive and not NPC.HasModifier(hero, mod) and ((not need_save_only) or main_hp_i < 0.42) then
				local hx, hy = origin(hero)
				if dist(cx, cy, hx, hy) <= rng then tgt = hero end
			end
			if not tgt and not NPC.HasModifier(clone, mod) and ((not need_save_only) or chp < 0.42) then tgt = clone end
			if tgt and hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET, tgt, nil, it, ctx) then
				note(it)
			end
		end
	end

	-- 2) Instant self/team/AoE items
	for i = 1, #hb.AW_CLONE_SELF_ITEMS do
		if fired >= max_fire then break end
		local nm = hb.AW_CLONE_SELF_ITEMS[i]
		local it = inv[nm]
		if it and hb.aw_item_ready(clone, it, cmana, t) then
			local ok_use = true
			if nm == "item_bloodstone" then ok_use = fight.need_bloodstone(clone,units)
			elseif nm == "item_satanic" then ok_use = chp < 0.78 and fight.can_drain(clone,units)
			elseif nm == "item_black_king_bar" then ok_use = chp < 0.65 or ctx.big or hb.enemies_in(units, cx, cy, 520) >= 3
			elseif nm == "item_shivas_guard" then ok_use = hb.enemies_in(units, cx, cy, 850) >= 1 or ctx.big
			elseif nm == "item_blade_mail" or nm == "item_dc_havoc_hammer" or nm == "item_havoc_hammer" then
				ok_use = hb.enemies_in(units, cx, cy, 420) >= 1
			elseif nm == "item_dark_carnival_relic_shukuchi" then
				ok_use = chp < 0.65 or hb.enemies_in(units, cx, cy, 400) >= 2
			end
			if ok_use and hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_NO_TARGET, nil, nil, it, ctx) then
				note(it)
			end
		end
	end

	-- Mask of Madness: ONLY activate after clone's key spells are on CD so MoM self-silence never blocks bubble/runes/flux!
	if fired < max_fire and not spells_ready_any then
		local mom = inv["item_mask_of_madness"]
		if mom and hb.aw_item_ready(clone, mom, cmana, t) and #units >= 1 then
			if hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_NO_TARGET, nil, nil, mom, ctx) then
				note(mom)
			end
		end
	end

	-- 3) Hurricane Pike peel + instant 4-attack burst when melee dives onto clone
	if fired < max_fire then
		local pike = inv["item_hurricane_pike"]
		if pike and hb.aw_item_ready(clone, pike, cmana, t) then
			local near = fight.nearest(cx, cy, units)
			if near and not near.ranged and dist(cx, cy, near.x, near.y) <= 260 and (chp < 0.72 or near.big) then
				if hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET, near.npc, nil, pike, ctx) then
					note(pike)
				end
			end
		end
	end

	-- 4) Point AoE items (Gleipnir / Veil / Crella / Starforge) — chains Veil instead of overlapping!
	for i = 1, #hb.AW_CLONE_POINT_ITEMS do
		if fired >= max_fire then break end
		local nm = hb.AW_CLONE_POINT_ITEMS[i]
		local it = inv[nm]
		if it and hb.aw_item_ready(clone, it, cmana, t) then
			local rng = hb.ab_range(clone, it, 950)
			local skip_veil = (nm == "item_veil_of_discord" and focus and focus.npc
				and hb.aw_debuff_rem(focus.npc, hb.AW_DEBUFF_MODS.item_veil_of_discord, t) > 0.70 and #units <= 2)
			if not skip_veil then
				local x, y, sc, hits = fight.best_circle(cx, cy, units, 420, rng, 0.2, focus)
				if x and (hits >= 1 and (ctx.big or hits >= 2 or sc >= 1.8)) then
					if hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_POSITION, nil, Vector(x, y, cz), it, ctx) then
						note(it)
					end
				end
			end
		end
	end

	-- 5) Unit-target offensive items (Bloodthorn / Orchid / Hex / Nullifier / Dagon / Ethereal) with smart chaining!
	local target_ctx=ctx
	for i = 1, #hb.AW_CLONE_TARGET_ITEMS do
		if fired >= max_fire then break end
		local nm = hb.AW_CLONE_TARGET_ITEMS[i]
		local it = inv[nm]
		if it and hb.aw_item_ready(clone, it, cmana, t) then
			local rng = hb.ab_range(clone, it, 850)
			local dmods = hb.AW_DEBUFF_MODS[nm]
			-- A remote double sees a different list. Rebuild only the targeting
			-- context once, on demand, without replacing the owner's focus.
			if units~=ctx.units and target_ctx==ctx then
				target_ctx={units=units,focus=focus}
				fight.set_combo_boss(target_ctx,ctx.boss_u and ctx.boss_u.npc,ctx.boss_fight,ctx.boss_room)
			end
			local u = hb.aw_pick_debuff_target(cx, cy, units, rng, focus, dmods, t,clone,target_ctx,nm)
			if u and (u.big or u.hero or #units >= 2 or nm:find("dagon", 1, true) or nm == "item_ethereal_blade") then
				if hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET, u.npc, nil, it, ctx) then
					hb.aw_debuff_sent(nm,u.npc,t)
					note(it)
				end
			end
		end
	end

	-- 6) Hand of Midas on clone (always free gold/XP!)
	if fired < max_fire then
		local midas = inv["item_hand_of_midas"]
		if midas and hb.aw_item_ready(clone, midas, cmana, t) then
			local rng = hb.ab_range(clone, midas, 600)
			local best_m, best_hp = nil, -1
			for i = 1, #units do
				local u = units[i]
				if not u.big and not u.hero and fight.volley_target(u) and not fight.reflecting(clone,u.npc)
					and not Entity.IsDormant(u.npc) and dist(cx, cy, u.x, u.y) <= rng and (u.hp or 0) > best_hp then
					best_m, best_hp = u, (u.hp or 0)
				end
			end
			if best_m and hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET, best_m.npc, nil, midas, ctx) then
				note(midas)
			end
		end
	end
	return fired,cmana
end

-- Find a nearby safe ground rune for the clone to pick up (only if main hero is dead or far away so clone doesn't steal from main!)
function hb.aw_clone_nearby_rune(clone, hero, hero_alive, danger_fn)
	if not (Runes and Runes.GetAll) then return nil end
	local ok_r, rlist = pcall(Runes.GetAll)
	if not (ok_r and type(rlist) == "table") then return nil end
	local cx, cy = origin(clone)
	local hx, hy = nil, nil
	if hero_alive then hx, hy = origin(hero) end
	local best, best_d = nil, 420
	for _, r in pairs(rlist) do
		if r and Entity.IsEntity(r) and not Entity.IsDormant(r) then
			local ro = Entity.GetAbsOrigin(r)
			if ro then
				local dc = dist(cx, cy, ro.x, ro.y)
				if dc < best_d then
					local main_close = hero_alive and hx and dist(hx, hy, ro.x, ro.y) < 560
					local unsafe = danger_fn and (danger_fn(ro.x, ro.y) or 0) > 0.25
					if not main_close and not unsafe then
						best, best_d = r, dc
					end
				end
			end
		end
	end
	return best
end

-- Pick a safe walkable kite step for the clone (never runs blindly into a wall or boss AoE; prefers staying in Magnetic Field!)
function hb.aw_clone_safe_step(cx, cy, cz, away_x, away_y, active_f, c_focus, c_rng, danger_fn)
	local base_ang = math.atan(cy - away_y, cx - away_x)
	local best_x, best_y, best_sc = nil, nil, -1e9
	for _, step_d in ipairs({260, 190}) do
		for _, off in ipairs({0, 0.55, -0.55, 1.10, -1.10, 1.75, -1.75}) do
			local a = base_ang + off
			local px, py = cx + math.cos(a) * step_d, cy + math.sin(a) * step_d
			if hb.aw_safe_pt(px, py, cz, danger_fn) then
				local sc = -math.abs(off) * 40
				if active_f and dist(px, py, active_f.x, active_f.y) <= math.max(90, (active_f.r or 325) - 35) then
					sc = sc + 160
				end
				if c_focus and dist(px, py, c_focus.x, c_focus.y) <= c_rng + 40 then
					sc = sc + 90
				end
				if sc > best_sc then best_sc, best_x, best_y = sc, px, py end
			end
		end
		if best_x then break end
	end
	return best_x, best_y
end

-- Check if clone is currently mid-cast animation (CRITICAL: never send another spell/move/attack during a 0.30s cast point!)
function hb.aw_clone_in_cast_phase(clone, cid, t)
	hb.clone_busy_until = hb.clone_busy_until or {}
	local bu = hb.clone_busy_until[cid]
	if bu and t < bu then
		return true
	end
	if Ability.IsInAbilityPhase then
		for i = 0, 5 do
			local ab = NPC.GetAbilityByIndex(clone, i)
			if ab and hb.valid_ab(ab) then
				local ok_p, in_p = pcall(Ability.IsInAbilityPhase, ab)
				if ok_p and in_p then return true end
			end
		end
	end
	return false
end

function hb.aw_clone_mark_cast(cid, ab, t)
	hb.clone_busy_until = hb.clone_busy_until or {}
	local cp = (ab and (Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true))) or 0.25
	if cp < 0.05 then cp = 0.05 end
	hb.clone_busy_until[cid] = t + cp + 0.06
	-- Reset attack throttle so clone attacks IMMEDIATELY on the very next tick after the cast finishes!
	hb.clone_atk_t = -99
end

-- Full Turbo Tempest Double parallel controller (runs at ~16Hz via fight.micro_summons_tick & fight.micro_summons)
local flux_mods={"modifier_arc_warden_flux_dc","modifier_arc_warden_flux"}
local function needs_flux(unit,t)
	local pending=hb.aw_flux_at
	if pending and pending.unit==unit and t>=pending.t and t-pending.t<0.85 then return false end
	return hb.aw_debuff_rem(unit,flux_mods,t)<=0.6 and fight.can_heal(unit)
end

local function friendly_flux(ab)
	local team=Ability.GetTargetTeam and Ability.GetTargetTeam(ab) or 0
	return has(team,TEAM_FRIENDLY_BIT) or (team==0 and Ability.GetName(ab)=="arc_warden_flux_dc")
end

function fight.aw_heal(hero,ctx,allow)
	if ctx.dodge_pending or ctx.spotlight or ctx.last_hit or ctx.exit_rush then return false end
	local t=GameRules.GetGameTime()
	local hp=Entity.GetHealth(hero)/math.max(1,Entity.GetMaxHealth(hero))
	if hp>(ctx.kiting and 0.80 or 0.72) or not needs_flux(hero,t) then return false end
	local x,y=origin(hero)
	if ctx.danger_fn and (ctx.danger_fn(x,y) or 0)>0.25 then return false end
	local q=hb.find_ab(hero,{"arc_warden_flux_dc","arc_warden_flux"},allow)
	if not q or not friendly_flux(q) or not hb.ready_ok(hero,q,ctx) then return false end
	local ok,cp,inst=hb.cast_tgt(q,hero,ctx)
	if ok then
		hb.aw_flux_at={unit=hero,t=t}
		ctx.aim_log=" · Flux на себя"
	end
	return ok,cp,inst
end

local function dodge_double(player,clone,cid,hero,alive,ctx,t)
	hb.aw_escape=hb.aw_escape or {}
	local last=hb.aw_escape[cid]
	if last and t>=last.t and t-last.t<0.14 then return true end
	local p=Entity.GetAbsOrigin(clone)
	local dest,eta=hb.golem.double_escape(clone,p,alive and Entity.GetAbsOrigin(hero) or p,t)
	if dest then
		-- Interrupt only a cast that cannot finish before the incoming hit.
		local left=(hb.clone_busy_until[cid] or 0)-t
		if left>0 and eta and eta>left+dist(p.x,p.y,dest.x,dest.y)/math.max(100,NPC.GetMoveSpeed(clone) or 340)+0.10 then return true end
		if last and t>=last.t and t-last.t<0.24 and dist(dest.x,dest.y,last.x,last.y)<65 then return true end
		if hb.aw_clone_order(player,clone,Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,dest,nil,ctx) then
			hb.aw_escape[cid]={x=dest.x,y=dest.y,t=t}
			hb.clone_busy_until[cid],hb.clone_target[cid]=nil,nil
			if ctx.golem_run and ctx.golem_run._ui_debug then
				Log.Write(string.format("[SelfPlay] %.1f Arc double dodge #%d (%.0f,%.0f) -> (%.0f,%.0f)",t,cid,p.x,p.y,dest.x,dest.y))
			end
		end
		return true
	end
	return last and t>=last.t and t-last.t<0.28
end

-- Don't park the double on its owner or send it through a dangerous lane.
function hb.aw_rejoin_point(cx,cy,hx,hy,z,danger)
	local span=dist(cx,cy,hx,hy)
	if span<=200 then return end
	local dx,dy=(cx-hx)/span,(cy-hy)/span
	for _,side in ipairs({0,185,-185}) do
		local x,y=hx+dx*145-dy*side,hy+dy*145+dx*side
		if hb.aw_safe_pt(x,y,z,danger) then
			local clear=true
			if danger then
				local n=math.min(24,math.ceil(dist(cx,cy,x,y)/100))
				for i=1,n-1 do
					if (danger(cx+(x-cx)*i/n,cy+(y-cy)*i/n) or 0)>0.25 then clear=false;break end
				end
			end
			if clear then return Vector(x,y,z) end
		end
	end
end

function hb.arc_warden_micro_clone(hero, ctx)
	local t = GameRules.GetGameTime()
	if t < hb.clone_micro_t then hb.clone_micro_t, hb.clone_atk_t, hb.clone_busy_until = -99, -99, {} end
	if t - hb.clone_micro_t < 0.06 then return false end
	hb.clone_micro_t = t

	local player = ctx.player or Players.GetLocal()
	if not player then return false end
	local hero_alive = Entity.IsAlive(hero)
	local hx, hy, hz = 0, 0, 0
	if hero_alive then
		local hpv = Entity.GetAbsOrigin(hero)
		hx, hy, hz = hpv.x, hpv.y, hpv.z
	end

	local clones = hb.aw_find_clones(hero)
	if #clones == 0 then return false end

	for ci = 1, #clones do
		local clone = clones[ci]
		local cid = Entity.GetIndex(clone)
		if not NPC.IsStunned(clone) and not NPC.HasState(clone, HEXED) and not __hero_channel_like(clone)
			and not dodge_double(player,clone,cid,hero,hero_alive,ctx,t)
			and not hb.aw_clone_in_cast_phase(clone, cid, t) then
			local cpos = Entity.GetAbsOrigin(clone)
			local cx, cy, cz = cpos.x, cpos.y, cpos.z
			local cmana = NPC.GetMana(clone) or 0
			-- A distant double can fight a different wave. Use its own position
			-- and reuse the owner's world scan when both share one team.
			local remote=not hero_alive or (hx-cx)^2+(hy-cy)^2>500^2
			local c_units=ctx.units
			if remote or not c_units or #c_units==0 then
				c_units=fight.enemies(fight.brawl and clone or hero,cpos,2200)
			end
			local targets=not remote and ctx.attack_units and #ctx.attack_units>0 and ctx.attack_units or c_units
			local c_focus = hb.pick_summon_focus(cx, cy, targets, ctx.focus)
			local active_f = hb.aw_active_field(cx, cy, t)
			local cast_acted = false
			local threatened=hero_alive and (ctx.kiting or ctx.trapped or ctx.exit_rush or ctx.breakout
				or Entity.GetHealth(hero)<=0.78*Entity.GetMaxHealth(hero))
			local cover=threatened and hb.find_ab(clone,{"arc_warden_flux_dc","arc_warden_flux"})
			if cover and not NPC.HasState(clone,SILENCED) and ready(clone,cover) and Ability.IsCastable(cover,cmana)
				and friendly_flux(cover)
				and dist(cx,cy,hx,hy)<=hb.ab_range(clone,cover,700) and needs_flux(hero,t) then
				cast_acted=hb.aw_clone_order(player,clone,Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET,hero,nil,cover,ctx)
				if cast_acted then hb.aw_clone_mark_cast(cid,cover,t);hb.aw_flux_at={unit=hero,t=t} end
			end
			if not cast_acted and threatened and remote and (ctx.exit_rush or ctx.breakout or dist(cx,cy,hx,hy)>950)
				and not ctx.spotlight and not ctx.boss_fight and (not ctx.danger_fn or (ctx.danger_fn(cx,cy) or 0)<=0.25) then
				local dest=hb.aw_rejoin_point(cx,cy,hx,hy,hz,ctx.danger_fn)
				if dest and hb.aw_clone_order(player,clone,Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,dest,nil,ctx) then
					cast_acted=true
					hb.clone_busy_until[cid],hb.clone_target[cid]=t+0.22,nil
				end
			end

			-- 0) If clone is right next to a rune that main hero isn't grabbing, pick it up!
			local near_rune = not cast_acted and not threatened and hb.aw_clone_nearby_rune(clone, hero, hero_alive, ctx.danger_fn)
			if near_rune and Enum.UnitOrder and Enum.UnitOrder.DOTA_UNIT_ORDER_PICKUP_RUNE then
				cast_acted = hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_PICKUP_RUNE, near_rune, nil, nil, ctx)
				if cast_acted then hb.clone_busy_until[cid]=t+0.26 end
			end

			-- Check whether clone has any key non-passive spells ready before firing Mask of Madness
			local mf = hb.find_ab(clone, {"arc_warden_magnetic_field_dc", "arc_warden_magnetic_field"})
			local sr = hb.find_ab(clone, {"arc_warden_summon_runes_dc"})
			local flx = hb.find_ab(clone, {"arc_warden_flux_dc", "arc_warden_flux"})
			local sw = hb.find_ab(clone, {"arc_warden_spark_wraith_dc", "arc_warden_spark_wraith"})
			local silenced = NPC.HasState(clone, SILENCED)
			local spells_ready_any = (not silenced) and (
				(mf and ready(clone, mf) and Ability.IsCastable(mf, cmana))
				or (sr and ready(clone, sr) and Ability.IsCastable(sr, cmana))
				or (flx and ready(clone, flx) and Ability.IsCastable(flx, cmana))
			)

			-- 1) Clone instant items (fires up to 3 instant buffs/shields/debuffs WITHOUT blocking spell cast on the same tick!)
			if not cast_acted and ctx.items_enabled~=false and (#c_units>0 or NPC.IsRunning(clone)) then
				local _,left=hb.aw_clone_use_items(player, clone, hero, hero_alive, c_units, c_focus, ctx, spells_ready_any)
				cmana=left or cmana
			end

			-- 2) Clone spells (Max-DPS priority: Magnetic Field overlap/stack -> Summon Runes -> Flux -> Spark Wraith)
			--    CRITICAL: Every spell locks hb.clone_busy_until[cid] for its exact cast point + 0.06s so the next tick
			--    NEVER cancels Magnetic Field / Runes / Flux mid-animation!
			if not cast_acted and #c_units > 0 and not silenced then
				-- 2a) Magnetic Field: overlap/stack under BOTH hero + clone (or under clone if main hero is dead/far!)
				if mf and ready(clone, mf) and Ability.IsCastable(mf, cmana) then
					local mx,my,mz,mf_r=hb.aw_field_point(clone,hero,clone,c_units,mf,ctx,t)
					if mx then
						cast_acted = hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_POSITION, nil, Vector(mx, my, mz), mf, ctx)
						if cast_acted then
							hb.aw_clone_mark_cast(cid, mf, t)
							hb.aw_record_field(mx, my, mf_r, hb.aw_mf_duration(mf), t, "clone")
							active_f = hb.aw_active_field(cx, cy, t)
						end
					end
				end

				-- 2b) Summon Runes under the main hero (safe position so main hero immediately picks up both power runes!)
				if not cast_acted and sr and not ctx.exit_rush and ready(clone, sr) and Ability.IsCastable(sr, cmana) then
					local drop={x=cx,y=cy}
					if has(hb.ab_beh(sr), B_NO_TARGET) and not has(hb.ab_beh(sr), B_POINT) then
						cast_acted = hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_NO_TARGET, nil, nil, sr, ctx)
					else
						local rng = hb.ab_range(clone, sr, 1000)
						local rx, ry, rz = cx, cy, cz
						if hero_alive and dist(cx, cy, hx, hy) <= rng - 45 then
							if hb.aw_safe_pt(hx,hy,hz,ctx.danger_fn) then rx,ry,rz=hx,hy,hz end
						else
							local fx, fy = hb.hero_forward(clone)
							local tx, ty = cx + (fx or 0) * 40, cy + (fy or 0) * 40
							if hb.aw_safe_pt(tx, ty, cz, ctx.danger_fn) then rx, ry = tx, ty end
						end
						drop.x,drop.y=rx,ry
						cast_acted = hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_POSITION, nil, Vector(rx, ry, rz), sr, ctx)
					end
					if cast_acted then
						hb.aw_clone_mark_cast(cid, sr, t)
						if hero_alive and dist(hx,hy,drop.x,drop.y)<=560 then
							hb.aw_rune_spawn_t,fight.aw_rune_spawn_t,fight.aw_drop=t,t,drop
						end
					end
				end

				-- 2c) Flux: Max-DPS nuke/slow/knockback on boss/focus; prioritize healing the main hero
				if not cast_acted and flx and ready(clone, flx) and Ability.IsCastable(flx, cmana) then
					local rng = hb.ab_range(clone, flx, 700)
					local tteam = Ability.GetTargetTeam and (Ability.GetTargetTeam(flx) or 0) or 0
					local can_ally = has(tteam, TEAM_FRIENDLY_BIT)
					local main_hp = hero_alive and (Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))) or 1
					local heal_tgt = nil
					if can_ally and hero_alive and main_hp < 0.72 and needs_flux(hero,t) and dist(cx, cy, hx, hy) <= rng then
						heal_tgt = hero
					elseif can_ally then
						local ally = hb.best_ally(clone, rng, "hurt", c_units)
						if ally and ally~=hero and needs_flux(ally,t) and (Entity.GetHealth(ally) / math.max(1, Entity.GetMaxHealth(ally))) < 0.28 then
							heal_tgt = ally
						end
					end
					if heal_tgt then
						cast_acted = hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET, heal_tgt, nil, flx, ctx)
					else
						local u = (c_focus and c_focus.npc and not c_focus.attack_only and not c_focus.immune and dist(cx, cy, c_focus.x, c_focus.y) <= rng + 20) and c_focus
							or fight.best_unit(cx, cy, c_units, rng, 0, c_focus, true)
						if u and (u.big or u.hero or not hb.has_mod(u.npc,"modifier_arc_warden_flux")) then
							cast_acted = hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_TARGET, u.npc, nil, flx, ctx)
						end
					end
					if cast_acted then
						if heal_tgt then hb.aw_flux_at={unit=heal_tgt,t=t} end
						hb.aw_clone_mark_cast(cid, flx, t)
					end
				end

				-- 2d) Spark Wraith with velocity lead (auto-skipped if Blastfire Wraith makes it passive)
				if not cast_acted and sw and not fight.has_relic(hero,"blastfire_wraith") and ready(clone, sw) and Ability.IsCastable(sw, cmana) and has(hb.ab_beh(sw), B_POINT) then
					local rng = hb.ab_range(clone, sw, 1800)
					local sx, sy = hb.aw_best_spark_pos(cx, cy, c_units, rng, c_focus, 1.0, true)
					if sx then
						cast_acted = hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_POSITION, nil, Vector(sx, sy, cz), sw, ctx)
						if cast_acted then
							hb.aw_clone_mark_cast(cid, sw, t)
						end
					end
				end
			end

			-- 3) Clone positioning & continuous high-tempo target-switching:
			--    a) Safe fan kite out of boss AoE or melee pile (orb-step back from diving melee bosses too!)
			--    b) Step cleanly INTO a nearby safe Magnetic Field if standing just outside without the buff!
			--    c) Immediately attack & retarget prio_destroy/boss/focus with zero dead delay after spells!
			if not cast_acted and (t - (hb.clone_atk_t or -99)) >= 0.14 then
				hb.clone_atk_t = t
				local chp = Entity.GetHealth(clone) / math.max(1, Entity.GetMaxHealth(clone))
				local near = #c_units > 0 and fight.nearest(cx, cy, c_units) or nil
				local c_haz = ctx.danger_fn and (ctx.danger_fn(cx, cy) or 0) > 0.30
				local c_rng = (NPC.GetAttackRange(clone) or 625) + (NPC.GetAttackRangeBonus and NPC.GetAttackRangeBonus(clone) or 0)
				local clone_in_mf = hb.aw_mf_info(clone, t)
				local melee_on_clone = near and (not near.ranged) and dist(cx, cy, near.x, near.y) < 250
				local want_kite = c_haz
					or (melee_on_clone and chp < 0.42)
					or (melee_on_clone and near and near.big and (not clone_in_mf or chp < 0.58) and not NPC.IsAttacking(clone))
				if want_kite then
					local ax_k = near and near.x or (hero_alive and hx or (cx + 1))
					local ay_k = near and near.y or (hero_alive and hy or cy)
					local kx, ky = hb.aw_clone_safe_step(cx, cy, cz, ax_k, ay_k, active_f, c_focus, c_rng, ctx.danger_fn)
					if kx then
						hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, Vector(kx, ky, cz), nil, ctx)
					end
				else
					-- Check if clone is just outside a live safe Magnetic Field (and doesn't already have the buff!)
					-- Never cancel an active swing or loop-move when clone already has Magnetic Field!
					local stepped_in = false
					if active_f and not c_haz and not NPC.IsAttacking(clone) and not clone_in_mf then
						local fr = math.max(95, (active_f.r or 325) - 40)
						local df = dist(cx, cy, active_f.x, active_f.y)
						if df > fr and df <= fr + 220 then
							local ratio = math.max(0, (df - fr + 45) / math.max(1, df))
							local ix = cx + (active_f.x - cx) * ratio
							local iy = cy + (active_f.y - cy) * ratio
							local in_rng_ok = (not c_focus) or (dist(ix, iy, c_focus.x, c_focus.y) <= c_rng + 40)
							if in_rng_ok and hb.aw_safe_pt(ix, iy, cz, ctx.danger_fn) then
								hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, Vector(ix, iy, cz), nil, ctx)
								stepped_in = true
							end
						end
					end
					if not stepped_in and c_focus and c_focus.npc then
						local tid = Entity.GetIndex(c_focus.npc)
						local prev = hb.clone_target[cid]
						local attacking = NPC.IsAttacking(clone)
						local must_retarget = (prev ~= tid) and (c_focus.prio_destroy or c_focus.big or not attacking)
						local d_foc = dist(cx, cy, c_focus.x, c_focus.y)
						if must_retarget or (not attacking) or d_foc > c_rng + 65 then
							hb.clone_target[cid] = tid
							hb.aw_clone_order(player, clone, Enum.UnitOrder.DOTA_UNIT_ORDER_ATTACK_TARGET, c_focus.npc, nil, nil, ctx)
						end
					elseif not stepped_in and hero_alive and dist(cx, cy, hx, hy) > 520 then
						-- No enemies near clone yet: follow main hero into the next pack!
						local dest=hb.aw_rejoin_point(cx,cy,hx,hy,hz,ctx.danger_fn)
						if dest then hb.aw_clone_order(player,clone,Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,dest,nil,ctx) end
					end
				end
			end
		end
	end
	return true
end

-- Pick a safe, walkable spawn point for Tempest Double (inside active Magnetic Field if available, else safe flank)
function hb.aw_safe_spawn_pos(hx, hy, hz, near, active_f, rng, danger_fn)
	local base_ang = 0
	if near then
		base_ang = math.atan(hy - near.y, hx - near.x)
	end
	-- 1) If an active Magnetic Field already covers/hugs us, spawn Tempest Double INSIDE it!
	if active_f then
		local df = dist(hx, hy, active_f.x, active_f.y)
		local fr = math.max(100, (active_f.r or 325) - 55)
		if df <= fr + 140 then
			for _, ang_off in ipairs({0, 0.75, -0.75, 1.5, -1.5}) do
				local a = base_ang + ang_off
				local px = active_f.x + math.cos(a) * math.min(95, fr * 0.45)
				local py = active_f.y + math.sin(a) * math.min(95, fr * 0.45)
				if (rng <= 0 or dist(hx, hy, px, py) <= rng - 15) and hb.aw_safe_pt(px, py, hz, danger_fn) then
					return px, py
				end
			end
		end
	end
	-- 2) Otherwise test safe fan behind/beside hero (away from nearest enemy)
	local step = math.min(155, math.max(90, (rng > 0 and rng - 25 or 155)))
	for _, ang_off in ipairs({0, 0.70, -0.70, 1.35, -1.35, 2.0, -2.0}) do
		local a = base_ang + ang_off
		local px, py = hx + math.cos(a) * step, hy + math.sin(a) * step
		if hb.aw_safe_pt(px, py, hz, danger_fn) then
			return px, py
		end
	end
	return hx, hy
end

-- Helper: cast Spark Wraith with velocity lead on boss/focus or dense cluster (auto-skips passive Blastfire Wraith)
-- Returns x, y, hits
function hb.aw_best_spark_pos(cx, cy, units, rng, focus, mana_frac, is_clone)
	-- Check moving boss / high-priority focus first for tight velocity-predicted burst
	if focus and (focus.big or focus.hero or focus.prio_destroy) then
		local fx, fy = lead(focus, cx, cy, 0.85, 0)
		if dist(cx, cy, fx, fy) <= rng then
			local near_hits = hb.enemies_in(units, fx, fy, 350)
			return fx, fy, math.max(1, near_hits)
		end
	end
	local x, y, sc, hits = fight.best_circle(cx, cy, units, 350, rng, 0.85, focus)
	if not x or hits <= 0 then return nil, nil, 0 end
	-- Skip wasting Spark Wraith on a single weak creep about to die in 1 auto-attack
	if hits == 1 and sc < 1.3 then
		local single = fight.nearest(x, y, units)
		if single and not single.big and not single.hero and not single.prio_destroy and (single.hits_to_kill or 9) <= 1.2 then
			return nil, nil, 0
		end
	end
	if is_clone or hits >= 2 or sc >= 1.5 or (mana_frac or 1) >= 0.22 then
		return x, y, hits
	end
	return nil, nil, 0
end

-- Only items with Arc-specific timing are handled here. Normal buffs and
-- consumables stay in the shared item rotation with their regular guards.
function fight.arc_warden_burst_items(hero,ctx,allowed_item)
	if not (hero and Entity.IsAlive(hero) and ctx and ctx.units and #ctx.units>0)
		or ctx.items_enabled==false or ctx.dodge_pending or ctx.dodge_only or ctx.exit_rush
		or ctx.spotlight or ctx.breakout or NPC.HasState(hero,MUTED) or NPC.IsStunned(hero)
		or fight.busy(hero) then return 0 end
	local inv={}
	local function add(it)
		if not (it and hb.valid_ab(it)) then return end
		local name=Ability.GetName(it)
		local spec=fight.ITEMS[name]
		if spec and fight.aw_item_managed(name) and (not allowed_item or allowed_item(name,spec)) then
			inv[name]=it
		end
	end
	for slot=0,5 do add(NPC.GetItemByIndex(hero,slot)) end
	add(NPC.GetItemByIndex(hero,16))
	if not next(inv) then return 0 end
	local units,t,mana=ctx.units,GameRules.GetGameTime(),fight.order_mana(hero,ctx)
	local hp=ctx.hp or (Entity.GetHealth(hero)/math.max(1,Entity.GetMaxHealth(hero)))
	local pos=Entity.GetAbsOrigin(hero)
	local hx,hy=pos.x,pos.y
	local near=fight.nearest(hx,hy,units)
	if not near then return 0 end
	local d=dist(hx,hy,near.x,near.y)
	local fired,first=0
	local function note(it)
		mana=fight.burst_spent(hero,ctx,it,mana)
		fired=fired+1
		first=first or Ability.GetName(it)
		mark(it)
	end
	local function available(it)
		return it and fired<3 and hb.aw_item_ready(hero,it,mana,t)
	end
	-- An existing shield on Arc does not prevent him protecting someone else.
	local shield=inv.item_mjollnir or inv.item_dc_mjollnir
	if shield and fight.use_item(shield,ctx) then note(shield) end
	if ctx.kiting and d<350 and hp<0.55 then return fired,first end

	local focus=ctx.focus
	local veil=inv.item_veil_of_discord
	if available(veil) and not (focus and focus.npc and #units<=2
		and hb.aw_debuff_rem(focus.npc,hb.AW_DEBUFF_MODS.item_veil_of_discord,t)>0.70) then
		local rng=hb.ab_range(hero,veil,950)
		local x,y,sc,hits=fight.best_circle(hx,hy,units,420,rng,0.2,focus)
		if x and hits>=1 and (ctx.big or hits>=2 or sc>=1.8) and dist(hx,hy,x,y)<=rng
			and Ability.CastPosition(veil,Vector(x,y,pos.z),false,ctx.push==true,true,ctx.tag)~=false then
			note(veil)
		end
	end
	for _,name in ipairs(hb.AW_CLONE_TARGET_ITEMS) do
		local it=inv[name]
		if available(it) then
			local rng=hb.ab_range(hero,it,850)
			local u=hb.aw_pick_debuff_target(hx,hy,units,rng,focus,hb.AW_DEBUFF_MODS[name],t,hero,ctx,name)
			if u and (u.big or u.hero or #units>=2)
				and fight.target_order(ctx,it,u.npc)~=false then
				note(it)
				hb.aw_debuff_sent(name,u.npc,t)
			end
		end
	end
	local mom,ref=inv.item_mask_of_madness,inv.item_refresher
	if fired<3 and (mom or ref) then
		local function find(key)
			return hb.find_ab(hero,{"arc_warden_"..key.."_dc","arc_warden_"..key})
		end
		local td,mf=find("tempest_double"),find("magnetic_field")
		local function primed(ab) return ab and ready(hero,ab) end
		if ctx.big and hp>=0.30 and available(ref) and td and (Ability.GetCooldown(td) or 0)>10
			and mana>=(Ability.GetManaCost(ref) or 0)+(Ability.GetManaCost(td) or 0)
			and Ability.GetLevel(td)>0 and not Ability.IsHidden(td) and (not Ability.IsActivated or Ability.IsActivated(td)~=false)
			and not primed(mf) and fight.refresh_followup(ctx,td)
			and Ability.CastNoTarget(ref,false,ctx.push==true,true,ctx.tag)~=false then
			note(ref)
		elseif mom and d<=fighting_range(ctx)+140 and not (primed(td) or primed(mf)
			or primed(find("summon_runes")) or primed(find("flux")) or primed(find("spark_wraith")))
			and fight.use_item(mom,ctx) then note(mom) end
	end
	return fired,first
end

-- Only bridge the existing field while surrounded. A first cast on
-- an empty exit route must never delay the movement order.
function fight.aw_overlap(hero,ctx,allow_fn)
	if not hb.aw_mf_info(hero) or not fight.has_relic(hero,"double_bubble") then return false end
	local mf=hb.find_ab(hero,{"arc_warden_magnetic_field_dc","arc_warden_magnetic_field"},allow_fn)
	if not mf or not hb.ready_ok(hero,mf,ctx) then return false end
	local t=GameRules.GetGameTime()
	local _,_,layer=hb.aw_field_need(hero,ctx.units,t,true,ctx)
	if layer~=2 then return false end
	return hb.aw_main_field(hero,nil,ctx.units,mf,ctx,t)
end

-- A retreat cast must land on the pursuit line without sending the hero
-- back towards a distant focus. Leave time to move between casts.
function fight.aw_peel(hero,ctx,allow_fn)
	if ctx.dodge_pending or ctx.last_hit or ctx.spotlight or ctx.boss_fight or ctx.hp<0.24 then return false end
	local t=GameRules.GetGameTime()
	local since=t-(hb.aw_peel_t or -99)
	if since>=0 and since<1.10 then return false end
	local x,y=origin(hero)
	if ctx.danger_fn and (ctx.danger_fn(x,y) or 0)>0.25 then return false end
	local q=hb.find_ab(hero,{"arc_warden_flux_dc","arc_warden_flux"},allow_fn)
	local e=hb.find_ab(hero,{"arc_warden_spark_wraith_dc","arc_warden_spark_wraith"},allow_fn)
	local qr=q and hb.ready_ok(hero,q,ctx) and hb.ab_range(hero,q,700)
	local er=e and not fight.has_relic(hero,"blastfire_wraith") and has(hb.ab_beh(e),B_POINT) and hb.ready_ok(hero,e,ctx) and hb.ab_range(hero,e,1800)
	if not (qr or er) then return false end
	local runner,score,flux,fs,n=nil,-1e9,nil,-1e9,0
	local dmg=math.max(1,scope.attack_damage(hero))
	for _,u in ipairs(ctx.units) do
		local dx,dy=u.x-x,u.y-y
		local d=math.sqrt(dx*dx+dy*dy)
		local closing=dx*(u.vx or 0)+dy*(u.vy or 0)<-d*40
		if d<=600 and (u.on_me or closing or (not u.ranged and d<=430)) and fight.volley_target(u,false) then
			n=n+1
			local strong=Entity.GetHealth(u.npc)>dmg
			local s=(u.on_me and 220 or 0)+(closing and 130 or 0)+(strong and 250 or 0)-d
			if s>score then runner,score=u,s end
			if qr and d<=qr-16 and strong and s>fs and not hb.has_mod(u.npc,"modifier_arc_warden_flux")
				and not hb.has_mod(u.npc,"modifier_arc_warden_flux_dc") then flux,fs=u,s end
		end
	end
	if not runner then return false end
	local ok,cp,inst
	if qr and ctx.hp<=0.40 and Ability.GetTargetTeam and has(Ability.GetTargetTeam(q) or 0,TEAM_FRIENDLY_BIT)
		and needs_flux(hero,t) then
		ok,cp,inst=hb.cast_tgt(q,hero,ctx)
		if ok then hb.aw_flux_at={unit=hero,t=t} end
	elseif flux and (not er or n<3 or fight.has_relic(hero,"flux_repulsor")) then
		ok,cp,inst=hb.cast_tgt(q,flux.npc,ctx)
	elseif er and (n>=2 or Entity.GetHealth(runner.npc)>dmg) then
		-- Put the trap between us and the chaser, inside its trigger radius.
		local dx,dy=runner.x-x,runner.y-y
		local d=math.sqrt(dx*dx+dy*dy)
		local scale=math.min(0.65,math.max(0,er-20)/math.max(1,d))
		ok,cp,inst=hb.cast_pos(e,x+dx*scale,y+dy*scale,ctx)
		if ok then hb.aw_main_sw_t=t end
	end
	if ok then
		hb.aw_peel_t=t
		ctx.aim_log=" · отход, преследуют "..n
		return ok,cp,inst
	end
	return false
end

-- Main Arc Warden Max-DPS combat brain (fully owns all Arc Warden spells)
function hb.arc_warden(hero, ctx, allow_fn)
	local hpos = Entity.GetAbsOrigin(hero)
	local hx, hy, hz = hpos.x, hpos.y, hpos.z
	local units = ctx.units
	local near = fight.nearest(hx, hy, units)
	if not near then return false end
	local near_d = dist(hx, hy, near.x, near.y)
	local t = GameRules.GetGameTime()
	local active_f = hb.aw_active_field(hx, hy, t)
	local clones = hb.aw_find_clones(hero)
	local clone1 = clones[1]
	-- Magnetic Field (100% evasion!) and Tempest Double should NEVER be blocked by mild kiting max_cp (0.22..0.28);
	-- only respect extreme panic sprint caps (<= 0.12s, e.g. last-second exit rush)!
	local mild_limit = not ctx.dodge_pending and ctx.max_cast_point and ctx.max_cast_point>0.12

	local healed,heal_cp= fight.aw_heal(hero,ctx,allow_fn)
	if healed then return true,heal_cp,false end
	if (ctx.kiting or ctx.trapped) and not fight.aw_hold(hero,units,t) then
		local ok,cp,inst=fight.aw_peel(hero,ctx,allow_fn)
		if ok then return ok,cp,inst end
	end

	-- 1) Tempest Double FIRST: summon immediately into active Magnetic Field or safe walkable flank!
	local td = hb.find_ab(hero, {"arc_warden_tempest_double_dc", "arc_warden_tempest_double"}, allow_fn)
	if td and not ctx.last_hit and not ctx.exit_rush and not ctx.dodge_pending
		and (not ctx.wave_left or ctx.wave_left>2) and hb.ready_ok(hero,td,ctx,mild_limit)
		and (near_d<=1550 or (near_d<=1800 and not clone1 and #units>=3
			and fight.has_relic(hero,"attunement_core") and not ctx.kiting)) then
		if has(hb.ab_beh(td), B_NO_TARGET) and not has(hb.ab_beh(td), B_POINT) then
			return hb.cast_nt(td, ctx)
		end
		local td_rng = hb.ab_range(hero, td, 700)
		local sx, sy = hb.aw_safe_spawn_pos(hx, hy, hz, near, active_f, td_rng, ctx.danger_fn)
		return hb.cast_pos(td, sx, sy, ctx)
	end

	-- 2) Spend a field only on a sustained fight within attack range.
	local mf = hb.find_ab(hero, {"arc_warden_magnetic_field_dc", "arc_warden_magnetic_field"}, allow_fn)
	if mf and hb.ready_ok(hero,mf,ctx,mild_limit) then
		local ok,cp,inst=hb.aw_main_field(hero,clone1,units,mf,ctx,t)
		if ok then return ok,cp,inst end
	end

	local tight_kite = (ctx.kiting or ctx.trapped) and (near_d < 380)
	if (ctx.kiting or ctx.trapped) and hb.aw_peel_t and t>=hb.aw_peel_t and t-hb.aw_peel_t<1.10 then return false end

	-- 3) Summon Runes: spawn at the hero’s current safe position so plates.grab_nearby_rune instantly grabs both runes!
	--    Skip while tightly chased in melee so we never drop runes inside the mob pack and stutter trying to loot them!
	local sr = hb.find_ab(hero, {"arc_warden_summon_runes_dc"}, allow_fn)
	if sr and not (tight_kite or ctx.exit_rush or ctx.last_hit or ctx.dodge_pending) and ctx.hp >= 0.42 and hb.ready_ok(hero, sr, ctx) and near_d <= fighting_range(ctx) then
		if has(hb.ab_beh(sr), B_NO_TARGET) and not has(hb.ab_beh(sr), B_POINT) then
			local ok, cp, inst = hb.cast_nt(sr, ctx)
			if ok then hb.aw_rune_spawn_t = t; fight.aw_rune_spawn_t = t; fight.aw_drop={x=hx,y=hy} end
			return ok, cp, inst
		end
		local rx,ry=hx,hy
		if not hb.aw_safe_pt(rx,ry,hz,ctx.danger_fn) then return false end
		local ok, cp, inst = hb.cast_pos(sr, rx, ry, ctx)
		if ok then
			hb.aw_rune_spawn_t = t
			fight.aw_rune_spawn_t = t
			fight.aw_drop={x=rx,y=ry}
		end
		return ok, cp, inst
	end

	-- 4) Flux: Max-DPS nuke/slow/knockback on boss/focus/rushing melee; emergency ally save after the earlier self-heal check
	local flx = hb.find_ab(hero, {"arc_warden_flux_dc", "arc_warden_flux"}, allow_fn)
	if flx and hb.ready_ok(hero, flx, ctx) then
		local rng = hb.ab_range(hero, flx, 700)
		local tteam = Ability.GetTargetTeam and (Ability.GetTargetTeam(flx) or 0) or 0
		local can_ally = has(tteam, TEAM_FRIENDLY_BIT)
		if can_ally then
			local save=hb.aid_target(hero,ctx,rng,0.30,false)
			if save and needs_flux(save,t) then return hb.cast_tgt(flx,save,ctx) end
		end
		-- Prioritize close rushing melee while kiting (slow + Flux Repulsor peel!), else focus/boss!
		local u = nil
		if tight_kite and near and near.npc and not near.immune and near_d <= rng then
			u = near
		elseif ctx.focus and ctx.focus.npc and not ctx.focus.immune and dist(hx, hy, ctx.focus.x, ctx.focus.y) <= rng + (ctx.kiting and 0 or 20) then
			u = ctx.focus
		end
		if not u then
			u = fight.kite_unit(ctx,flx,hx, hy, units, rng, 0, ctx.focus, true)
		end
		if u and (u.big or u.hero or not hb.has_mod(u.npc,"modifier_arc_warden_flux")) then
			return hb.cast_tgt(flx, u.npc, ctx)
		end
	end

	-- 5) Spark Wraith: aggressive boss/cluster spam with velocity lead (auto-skipped if Blastfire Wraith makes it passive).
	--    Close pursuit is handled above, independently of the offensive cluster search.
	--    When machine-gunning inside Magnetic Field at ultra-high Attack Speed (spa < 0.32s) on <3 targets already in attack range,
	--    weave gently (~1.35s cadence) so we don't interrupt 2+ rapid crits/procs per cast (clone still spams Spark Wraith freely!).
	local sw = hb.find_ab(hero, {"arc_warden_spark_wraith_dc", "arc_warden_spark_wraith"}, allow_fn)
	if sw and not fight.has_relic(hero,"blastfire_wraith") and (not tight_kite) and hb.ready_ok(hero, sw, ctx) and has(hb.ab_beh(sw), B_POINT) then
		local rng = hb.ab_range(hero, sw, 1800)
		local sx, sy, hits = hb.aw_best_spark_pos(hx, hy, units, rng, ctx.focus, ctx.mana, false)
		if sx then
			local spa = NPC.GetSecondsPerAttack and NPC.GetSecondsPerAttack(hero, false) or 0.6
			local rapid_gun = hb.aw_mf_info(hero,t) and spa > 0 and spa < 0.32 and near_d <= fighting_range(ctx) + 30 and (hits or 1) < 3
			if (not rapid_gun) or (t - (hb.aw_main_sw_t or -99) >= 1.35) then
				local ok, cp, inst = hb.cast_pos(sw, sx, sy, ctx)
				if ok then hb.aw_main_sw_t = t end
				return ok, cp, inst
			end
		end
	end
	return false
end

hb.DISPATCH.arc_warden = hb.arc_warden
--#endregion
end
