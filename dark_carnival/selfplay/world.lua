return function(scope)
local fight, plates, run, backstage_open = scope.fight, scope.plates, scope.run, scope.backstage_open
local now, PLATE, optional, log = scope.now, scope.PLATE, scope.optional, scope.log
local NPC_PREFIX, SHOPKEEPER, ui, TEAM = scope.NPC_PREFIX, scope.SHOPKEEPER, scope.ui, scope.TEAM
local think_log, shared, set_task, ORDER = scope.think_log, scope.shared, scope.set_task, scope.ORDER
local order, move_to, spot = scope.order, scope.move_to, scope.spot

--#region World
local function nearest_npc(hero, match, radius)
	local pos = Entity.GetAbsOrigin(hero)
	local best, pick = radius or math.huge, nil
	for _, npc in ipairs(fight.world()) do
		if Entity.IsAlive(npc) and not Entity.IsDormant(npc) then
			local name = NPC.GetUnitName(npc)
			if name and match(name, npc) then
				local d = (Entity.GetAbsOrigin(npc) - pos):Length2D()
				if d < best then best, pick = d, npc end
			end
		end
	end
	return pick, best
end

-- The airlock whose plates open the way on. The nearest one on arrival can be the previous
-- room's, so it's found by the event NPC beside it (shopkeeper, Crumpy, the door prize).
-- Only a pick made inside the room is kept.
-- Shared helpers for airlock / bonus / start pressure-plate buttons (2x2 squares or 4-pad arcs).
-- Prevents getting stuck near the old entrance airlock while teammates stand on the real buttons.
-- (plates table is declared above read_hud so enter/leave hooks can call plates.retire_airlock)

function plates.clear_nav_cache()
	run.path_estimate,run.temp_trees,run.roshan_steer=nil,nil,nil
	run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.tree_cache, run.gnav_fast = nil, 0, nil, nil, nil
	run.path, run.nav_stick, run.walk_detour, run.walk_direct = nil, nil, nil, nil
	run.wall_cells, run.wall_version = nil, (run.wall_version or 0) + 1
	run.ent_cache = nil
	if plates.get_scene_lists then plates.get_scene_lists(true) end
end

-- True when stage_start_pos sits at the PREVIOUS backstage airlock (walk-through transition).
-- False when the hero teleported fresh into a minigame lobby whose start buttons may sit 150..500u from spawn!
function plates.start_is_old()
	if not run.stage_start_pos then return false end
	if plates.is_old_point and plates.is_old_point(run.stage_start_pos, 650) then return true end
	return not run.stage_teleported
end

function plates.ally_info(hero)
	local team = Entity.GetTeamNum(hero)
	local peers, ready = {}, {}
	local skip_entry = (not run.in_airlock) and (not backstage_open())
	local start_old = skip_entry and plates.start_is_old()
	local tp_fresh = skip_entry and run.stage_teleported and (now() - (run.stage_start_at or 0)) < 2.5
	local function at_old_start(p)
		if not skip_entry or not p then return false end
		if plates.is_old_point and plates.is_old_point(p, 520) then return true end
		if start_old and run.stage_start_pos and (p - run.stage_start_pos):Length2D() < 560 then return true end
		if tp_fresh and run.stage_start_pos and (p - run.stage_start_pos):Length2D() < 260 then return true end
		return false
	end
	for _, u in ipairs(fight.heroes()) do
		if u ~= hero and Entity.IsAlive(u) and Entity.GetTeamNum(u) == team and NPC.IsHero(u) and not NPC.IsIllusion(u) then
			local p = Entity.GetAbsOrigin(u)
			local is_rope_r = NPC.HasModifier(u, "modifier_dark_carnival_tight_rope_ready")
			local is_r = is_rope_r or (NPC.HasModifier(u, PLATE) and not at_old_start(p))
			local e = {unit = u, pos = p, ready = is_r, old_start = at_old_start(p)}
			peers[#peers + 1] = e
			if is_r then ready[#ready + 1] = e end
		end
	end
	-- Tightest cluster of >= 2 allies (within 780u of each other); outside backstage prefer allies who moved off the old entrance
	local cluster_center, cluster_n = nil, 0
	for pass = 1, 2 do
		for i = 1, #peers do
			if pass == 2 or not peers[i].old_start then
				local sx, sy, sz, cnt = peers[i].pos.x, peers[i].pos.y, peers[i].pos.z, 1
				for j = 1, #peers do
					if j ~= i and (pass == 2 or not peers[j].old_start) and (peers[j].pos - peers[i].pos):Length2D() <= 780 then
						sx, sy, sz, cnt = sx + peers[j].pos.x, sy + peers[j].pos.y, sz + peers[j].pos.z, cnt + 1
					end
				end
				if cnt >= 2 and cnt > cluster_n then
					cluster_n = cnt
					cluster_center = Vector(sx / cnt, sy / cnt, sz / cnt)
				end
			end
		end
		if cluster_center then break end
	end
	return peers, ready, cluster_center, cluster_n
end

-- Cached single-pass scan of static-ish scene entities (C_DynamicProp & Logic_Airlock) so repeated
plates._model_fields = {
	"CBodyComponent.m_modelState.m_ModelName",
	"m_CBodyComponent.m_modelState.m_ModelName",
	"m_CBodyComponent.m_skeletonInstance.m_modelState.m_ModelName",
	"m_skeletonInstance.m_modelState.m_ModelName",
	"m_ModelName",
}
plates._generic_prop_names = {
	prop_dynamic = true,
	prop_dynamic_override = true,
	prop_physics = true,
	info_target = true,
	dota_item_drop = true,
	trigger_dota = true,
	env_deferred_light = true,
}

function plates.prop_model(e)
	if not e then return nil end
	local ec = run.ent_cache
	local idx = Entity.GetIndex and Entity.GetIndex(e) or nil
	if ec and idx then
		ec.models = ec.models or {}
		local cached = ec.models[idx]
		if cached ~= nil then return cached or nil end
	end
	local res = nil
	if optional.modelName then
		local ok, m = pcall(optional.modelName, e)
		if ok and type(m) == "string" and m ~= "" then res = m:lower() end
	end
	if not res and Entity.GetField then
		if plates._model_field then
			local ok, m = pcall(Entity.GetField, e, plates._model_field, false)
			if ok and type(m) == "string" and m ~= "" then res = m:lower() end
		end
		if not res then
			for _, fld in ipairs(plates._model_fields) do
				if fld ~= plates._model_field then
					local ok, m = pcall(Entity.GetField, e, fld, false)
					if ok and type(m) == "string" and m ~= "" then
						plates._model_field = fld
						res = m:lower()
						break
					end
				end
			end
		end
	end
	if not res and Entity.GetUnitName then
		local ok, un = pcall(Entity.GetUnitName, e)
		if ok and type(un) == "string" and un ~= "" then
			local lun = un:lower()
			if not plates._generic_prop_names[lun] then res = lun end
		end
	end
	if not res and Entity.GetUnitDesignerName then
		local ok, dn = pcall(Entity.GetUnitDesignerName, e)
		if ok and type(dn) == "string" and dn ~= "" then
			local ldn = dn:lower()
			if not plates._generic_prop_names[ldn] then res = ldn end
		end
	end
	if ec and idx then
		ec.models = ec.models or {}
		ec.models[idx] = res or false
	end
	return res
end

function plates.entity_tag(e)
	if not e then return "" end
	local parts = {}
	if Entity.GetUnitName then
		local ok, un = pcall(Entity.GetUnitName, e)
		if ok and type(un) == "string" and un ~= "" then parts[#parts + 1] = un:lower() end
	elseif Entity.IsNPC and Entity.IsNPC(e) then
		local ok, un = pcall(NPC.GetUnitName, e)
		if ok and type(un) == "string" and un ~= "" then parts[#parts + 1] = un:lower() end
	end
	if Entity.GetUnitDesignerName then
		local ok, dn = pcall(Entity.GetUnitDesignerName, e)
		if ok and type(dn) == "string" and dn ~= "" then
			local ldn = dn:lower()
			if parts[1] ~= ldn then parts[#parts + 1] = ldn end
		end
	end
	local mdl = plates.prop_model(e)
	if mdl and mdl ~= "" and parts[1] ~= mdl and parts[2] ~= mdl then
		parts[#parts + 1] = mdl
	end
	return table.concat(parts, " ")
end

function plates.is_button_model(m)
	if not m then return false end
	return m:find("pressure_trigger", 1, true) ~= nil
		or m:find("ancient_trigger", 1, true) ~= nil
		or m:find("button", 1, true) ~= nil
		or m:find("pressure_plate", 1, true) ~= nil
		or m:find("floor_plate", 1, true) ~= nil
		or m:find("ready_pad", 1, true) ~= nil
		or m:find("start_pad", 1, true) ~= nil
		or m:find("star_pad", 1, true) ~= nil
end

-- queries inside the same 0.7s window don't hammer Entities.GetAll() and spike frame time.
function plates.get_scene_lists(force)
	local t = now()
	local ec = run.ent_cache
	if not force and ec and t < ec.until_t then
		return ec.props, ec.airlocks
	end
	local props, airlocks, globe_balls, cannons, holdout_logic = {}, {}, {}, {}, nil
	for _, e in ipairs(fight.entities()) do
		local cls = Entity.GetClassName(e)
		if cls == "C_DynamicProp" then
			props[#props + 1] = e
		elseif cls == "CDOTA_DarkCarnival_Logic_Airlock" then
			airlocks[#airlocks + 1] = e
		elseif cls == "CDOTA_DarkCarnival_RollingGlobeBall" then
			globe_balls[#globe_balls + 1] = e
		elseif cls == "CDOTA_DarkCarnival_HeroCannonballCannon" then
			cannons[#cannons + 1] = e
		elseif cls and cls:lower():find("holdout", 1, true) then
			holdout_logic = e
		end
	end
	run.ent_cache = {props = props, airlocks = airlocks, globe_balls = globe_balls, cannons = cannons, holdout_logic = holdout_logic, until_t = t + 1.5}
	return props, airlocks
end

function plates.get_globe_balls(force)
	plates.get_scene_lists(force)
	return (run.ent_cache and run.ent_cache.globe_balls) or {}
end

function plates.get_cannons(force)
	plates.get_scene_lists(force)
	return (run.ent_cache and run.ent_cache.cannons) or {}
end

-- Locate a tight 3..6 cluster of C_DynamicProp pads (like the 2x2 red star plates) on flat traversable ground.
function plates.find_cluster(hero, prefer_pos, max_dist, avoid_pos, avoid_r)
	local hpos = Entity.GetAbsOrigin(hero)
	local peers, ready, team_c = plates.ally_info(hero)
	local ref = (ready[1] and ready[1].pos) or prefer_pos or team_c or hpos
	local rad = max_dist or 3800
	local all_props = plates.get_scene_lists()
	local btn_props, any_props = {}, {}
	for _, e in ipairs(all_props) do
		if Entities.Contains(e) then
			local o = Entity.GetAbsOrigin(e)
			if (o - hpos):Length2D() <= rad or (o - ref):Length2D() <= 1400 then
				if GridNav.IsTraversable(o) then
					local m = plates.prop_model(e)
					if plates.is_button_model(m) then
						btn_props[#btn_props + 1] = o
					end
					any_props[#any_props + 1] = o
				end
			end
		end
	end
	local props = (#btn_props >= 3) and btn_props or any_props
	local n = #props
	if n < 3 then return {} end
	-- Connected components where edges are 85..340u on same elevation (|dz| < 40)
	local visited = {}
	local best_pts, best_score = nil, math.huge
	for i = 1, n do
		if not visited[i] then
			local comp = {i}
			visited[i] = true
			local head = 1
			while head <= #comp do
				local ci = comp[head]
				head = head + 1
				local cp = props[ci]
				for j = 1, n do
					if not visited[j] then
						local jp = props[j]
						if math.abs(jp.z - cp.z) < 40 then
							local d = (jp - cp):Length2D()
							if d >= 85 and d <= 340 then
								visited[j] = true
								comp[#comp + 1] = j
							end
						end
					end
				end
			end
			if #comp >= 3 and #comp <= 6 then
				local pts = {}
				local cx, cy, cz = 0, 0, 0
				for _, idx in ipairs(comp) do
					local p = props[idx]
					pts[#pts + 1] = p
					cx, cy, cz = cx + p.x, cy + p.y, cz + p.z
				end
				cx, cy, cz = cx / #pts, cy / #pts, cz / #pts
				local cvec = Vector(cx, cy, cz)
				-- Reject sprawled fence lines (max distance from centroid > 460u)
				local spread = 0
				for _, p in ipairs(pts) do
					local sd = (p - cvec):Length2D()
					if sd > spread then spread = sd end
				end
				if spread <= 460 then
					local skip = avoid_pos and avoid_r and (cvec - avoid_pos):Length2D() < avoid_r
					local has_ready = false
					for _, rp in ipairs(ready) do
						if (rp.pos - cvec):Length2D() <= 550 then has_ready = true break end
					end
					-- Reject plate clusters belonging to a retired/previous backstage behind a closed fence.
					-- Check reachability on the ACTUAL plate pads `pts` (never only on centroid `cvec`, which
					-- can sit on an impassable post/pillar), and use a heavy score penalty instead of hard-dropping
					-- when it might be the only visible cluster in the room.
					local any_path = true
					if not skip and not has_ready then
						local old_r = run.in_airlock and 290 or ((not backstage_open()) and 520 or 0)
						if old_r > 0 and plates.is_old_point and plates.is_old_point(cvec, old_r) then skip = true end
						if not skip and run.in_airlock and plates.path_ok then
							any_path = false
							for _, pt in ipairs(pts) do
								if plates.path_ok(hpos, pt) then any_path = true break end
							end
						end
					end
					if not skip then
						local sc = (cvec - ref):Length2D()
						if #pts == 4 then sc = sc - 950 end
						if has_ready then sc = sc - 4200 end
						if not any_path then sc = sc + 3800 end
						if run.in_airlock and not has_ready and plates.point_visible then
							local vis = plates.point_visible(cvec)
							if vis == false then sc = sc + 2600 end
						end
						if team_c and (team_c - cvec):Length2D() <= 680 then sc = sc - 1400 end
						if not run.in_airlock and run.safe and (cvec - run.safe):Length2D() < 700 then sc = sc + 1600 end
						if sc < best_score then best_score, best_pts = sc, pts end
					end
				end
			end
		end
	end
	if not best_pts then return {} end
	table.sort(best_pts, function(a, b)
		local oa, ob = false, false
		for _, pe in ipairs(peers) do
			if (pe.pos - a):Length2D() < 88 then oa = true end
			if (pe.pos - b):Length2D() < 88 then ob = true end
		end
		if oa ~= ob then return not oa end
		return (a - hpos):Length2D() < (b - hpos):Length2D()
	end)
	return best_pts
end

-- Record the entrance Logic_Airlock right when stepping into backstage so we never lock onto it as the exit.
-- Geometry-agnostic (works in straight, L-, U-, and Z-shaped backstage rooms without invalid half-plane cuts).
function plates.mark_entry_airlock(entry_pos)
	run.entry_airlocks = run.entry_airlocks or {}
	if not entry_pos then return end
	for _, e in ipairs(fight.entities()) do
		if Entity.GetClassName(e) == "CDOTA_DarkCarnival_Logic_Airlock" then
			local o = Entity.GetAbsOrigin(e)
			if o and (o - entry_pos):Length2D() < 560 then
				run.entry_airlocks[Entity.GetIndex(e)] = o
			end
		end
	end
end

function plates.is_entry_airlock(e, o)
	if not run.in_airlock or not e then return false end
	o = o or Entity.GetAbsOrigin(e)
	if not o then return false end
	if run.entry_airlocks then
		local prev = run.entry_airlocks[Entity.GetIndex(e)]
		if prev and (o - prev):Length2D() < 280 then return true end
	end
	return run.airlock_entry ~= nil and (o - run.airlock_entry):Length2D() < 560
end

-- Optional Fog-of-War check (returns true/false when Umbrella exposes FogOfWar, nil otherwise).
-- NOTE: Do NOT index _G here — Umbrella's Lua sandbox leaves _G as nil!
function plates.point_visible(o)
	if not o then return nil end
	local fow = FogOfWar
	if fow and fow.IsPointVisible then
		local ok, res = pcall(fow.IsPointVisible, o)
		if ok and type(res) == "boolean" then return res end
	end
	return nil
end

-- Helper: append coordinate to a deduplicated list (entindex-independent previous-room memory).
local function push_old_pt(list, o, min_sep)
	if not o then return end
	local sep = min_sep or 110
	for _, p in ipairs(list) do
		if (o.x - p.x) ^ 2 + (o.y - p.y) ^ 2 < sep * sep and math.abs((o.z or 0) - (p.z or 0)) < 120 then
			return
		end
	end
	list[#list + 1] = {x = o.x, y = o.y, z = o.z or 0}
end

function plates.is_old_point(o, rad)
	if not o then return false end
	local r2 = (rad or 210) ^ 2
	if run.old_npc_pts then
		for _, p in ipairs(run.old_npc_pts) do
			local dx, dy = o.x - p.x, o.y - p.y
			if dx * dx + dy * dy <= r2 and math.abs((o.z or 0) - p.z) < 160 then
				return true
			end
		end
	end
	if run.old_plate_pts then
		-- Exact positions of retired backstage airlock pressure plates: tight 110u match so they are
		-- 100% rejected from any direction without expanding a wide ban circle into a close new room.
		for _, p in ipairs(run.old_plate_pts) do
			local dx, dy = o.x - p.x, o.y - p.y
			if dx * dx + dy * dy <= 110 * 110 and math.abs((o.z or 0) - p.z) < 160 then
				return true
			end
		end
	end
	if run.old_al_pts then
		-- CDOTA_DarkCarnival_Logic_Airlock sits ~640u above floor height (z=768 vs floor z=128),
		-- so match retired airlocks with a wide Z tolerance (< 820u).
		for _, p in ipairs(run.old_al_pts) do
			local dx, dy = o.x - p.x, o.y - p.y
			if dx * dx + dy * dy <= r2 and math.abs((o.z or 0) - p.z) < 820 then
				return true
			end
		end
	end
	return false
end

-- Unit-safe previous-airlock check (handles entindex reuse AND respawned NPCs/chests on old rugs).
function plates.is_old_npc(npc)
	if not npc then return false end
	local o = Entity.GetAbsOrigin(npc)
	if not o then return false end
	if run.old_npcs then
		local old = run.old_npcs[Entity.GetIndex(npc)]
		if old and (o - old):Length2D() < 280 then return true end
	end
	if run.old_npc_pts then
		for _, p in ipairs(run.old_npc_pts) do
			local dx, dy = o.x - p.x, o.y - p.y
			if dx * dx + dy * dy <= 210 * 210 and math.abs((o.z or 0) - p.z) < 160 then
				return true
			end
		end
	end
	return false
end

function plates.is_bad_npc(npc)
	if not npc or not run.bad_airlock_npcs then return false end
	local t = now()
	local idx = Entity.GetIndex(npc)
	local rec = run.bad_airlock_npcs[idx]
	if rec and t < rec.until_t then return true end
	local o = Entity.GetAbsOrigin(npc)
	if o then
		for _, r in pairs(run.bad_airlock_npcs) do
			if t < r.until_t and r.pos then
				local dx, dy = o.x - r.pos.x, o.y - r.pos.y
				if dx * dx + dy * dy <= 165 * 165 then return true end
			end
		end
	end
	return false
end

function plates.ban_npc(npc, dur, reason)
	if not npc then return end
	run.bad_airlock_npcs = run.bad_airlock_npcs or {}
	local idx = Entity.GetIndex(npc)
	local o = Entity.GetAbsOrigin(npc)
	run.bad_airlock_npcs[idx] = {until_t = now() + (dur or 45), pos = o and {x = o.x, y = o.y, z = o.z or 0} or nil}
	log("airlock: banned unreachable target", NPC.GetUnitName(npc) or "?", idx, reason or "wall")
end

-- Continuously record visible non-dormant objects we actually saw in the current backstage
-- so even huge winding backstages are completely retired when we leave.
function plates.track_airlock_entities(hero)
	if not run.in_airlock or not hero then return end
	local t = now()
	if t < (run.next_al_track or 0) then return end
	run.next_al_track = t + 0.8
	if type(run.cur_airlock_seen) ~= "table" or type(run.cur_airlock_seen.npcs) ~= "table" or type(run.cur_airlock_seen.als) ~= "table" then
		run.cur_airlock_seen = {npcs = {}, als = {}}
	end
	local seen_n = run.cur_airlock_seen.npcs
	local seen_a = run.cur_airlock_seen.als
	local hpos = Entity.GetAbsOrigin(hero)
	for _, n in ipairs(fight.world()) do
		if Entity.IsAlive(n) and not Entity.IsDormant(n) then
			local nm = NPC.GetUnitName(n) or ""
			if nm:find(NPC_PREFIX, 1, true) == 1 or nm == SHOPKEEPER or nm == "npc_dota_dark_carnival_shrine"
				or nm == "npc_dota_dark_carnival_elite_chest" or nm:find("door_prize", 1, true)
				or nm == "npc_dota_building_airlock_indicator" then
				local o = Entity.GetAbsOrigin(n)
				if o and (o - hpos):Length2D() < 1600 and plates.point_visible(o) ~= false then
					seen_n[Entity.GetIndex(n)] = o
				end
			end
		end
	end
	local _, airlocks = plates.get_scene_lists()
	for _, e in ipairs(airlocks) do
		if Entities.Contains(e) and not Entity.IsDormant(e) then
			local o = Entity.GetAbsOrigin(e)
			if o and (o - hpos):Length2D() < 1600 and plates.point_visible(o) ~= false then
				seen_a[Entity.GetIndex(e)] = o
			end
		end
	end
end

function plates.retire_airlock(origin_override)
	run.old_npcs = run.old_npcs or {}
	run.old_airlocks = run.old_airlocks or {}
	run.old_npc_pts = run.old_npc_pts or {}
	run.old_al_pts = run.old_al_pts or {}
	run.old_plate_pts = run.old_plate_pts or {}
	if run.cur_airlock_seen then
		for idx, o in pairs(run.cur_airlock_seen.npcs or {}) do
			run.old_npcs[idx] = o
			push_old_pt(run.old_npc_pts, o, 110)
		end
		for idx, o in pairs(run.cur_airlock_seen.als or {}) do
			run.old_airlocks[idx] = o
			push_old_pt(run.old_al_pts, o, 140)
		end
	end
	if run.airlock and Entities.Contains(run.airlock) then
		local o = Entity.GetAbsOrigin(run.airlock)
		run.old_airlocks[Entity.GetIndex(run.airlock)] = o
		push_old_pt(run.old_al_pts, o, 140)
	end
	for idx, o in pairs(run.entry_airlocks or {}) do
		run.old_airlocks[idx] = o
		push_old_pt(run.old_al_pts, o, 140)
	end
	local hero = Heroes.GetLocal()
	local hpos = origin_override or (hero and Entity.GetAbsOrigin(hero)) or nil
	local ref = origin_override or run.airlock_entry or hpos
	local function near_room(o, r)
		if not o then return false end
		if ref and (o - ref):Length2D() < r then return true end
		if not origin_override and hpos and (o - hpos):Length2D() < r then return true end
		return false
	end
	if ref or hpos then
		local anchor_p = ref or hpos
		local retired_als = {}
		local all_ents = fight.entities()
		for _, e in ipairs(all_ents) do
			if Entity.GetClassName(e) == "CDOTA_DarkCarnival_Logic_Airlock" then
				local o = Entity.GetAbsOrigin(e)
				if near_room(o, 1100) then
					run.old_airlocks[Entity.GetIndex(e)] = o
					push_old_pt(run.old_al_pts, o, 140)
					retired_als[#retired_als + 1] = o
				end
			end
		end
		if #retired_als > 0 then
			for _, e in ipairs(all_ents) do
				if Entity.GetClassName(e) == "C_DynamicProp" then
					local o = Entity.GetAbsOrigin(e)
					if o and plates.is_button_model(plates.prop_model(e)) then
						for _, ao in ipairs(retired_als) do
							if (o - ao):Length2D() <= 460 then
								push_old_pt(run.old_plate_pts, o, 75)
								break
							end
						end
					end
				end
			end
		end
		for _, n in ipairs(fight.world()) do
			if Entity.IsAlive(n) then
				local nm = NPC.GetUnitName(n) or ""
				if nm:find(NPC_PREFIX, 1, true) == 1 or nm == SHOPKEEPER or nm == "npc_dota_dark_carnival_shrine"
					or nm == "npc_dota_dark_carnival_elite_chest" or nm:find("door_prize", 1, true)
					or nm == "npc_dota_building_airlock_indicator" then
					local o = Entity.GetAbsOrigin(n)
					-- Retire entities that belong to the room we just left (visible/close & path-connected),
					-- without retiring entities sitting inside an UNVISITED adjacent backstage across a wall/arena!
					local vis = plates.point_visible(o)
					local is_lit = not Entity.IsDormant(n) and vis ~= false
					local in_cur = (is_lit and near_room(o, 2600) and (not plates.near_path_ok or plates.near_path_ok(anchor_p, o, 220)))
						or near_room(o, 650)
					if in_cur then
						run.old_npcs[Entity.GetIndex(n)] = o
						push_old_pt(run.old_npc_pts, o, 110)
					end
				end
			end
		end
	end
end

local function find_airlock(hero)
	local peers, ready, team_c = plates.ally_info(hero)
	local hpos = Entity.GetAbsOrigin(hero)
	local bad_map = run.bad_airlocks or {}
	local old_map = run.old_airlocks or {}
	local function is_old_al(e, o)
		local prev = old_map[Entity.GetIndex(e)]
		if prev ~= nil and (o - prev):Length2D() < 280 then return true end
		if run.old_al_pts then
			for _, p in ipairs(run.old_al_pts) do
				local dx, dy = o.x - p.x, o.y - p.y
				if dx * dx + dy * dy <= 310 * 310 and math.abs((o.z or 0) - p.z) < 160 then
					return true
				end
			end
		end
		return false
	end
	local function ready_near(o)
		for _, rp in ipairs(ready) do
			if (rp.pos - o):Length2D() <= 680 then return true end
		end
		return false
	end
	if run.in_airlock and run.airlock and Entities.Contains(run.airlock) then
		local cidx = Entity.GetIndex(run.airlock)
		local cached_o = Entity.GetAbsOrigin(run.airlock)
		local bad = bad_map[cidx] == true or is_old_al(run.airlock, cached_o)
			or (plates.is_entry_airlock(run.airlock, cached_o) and not ready_near(cached_o))
		for _, rp in ipairs(ready) do
			if (rp.pos - cached_o):Length2D() > 700 then bad = true break end
		end
		if not bad and not ready[1] and team_c and run.airlock_entry then
			local td = (team_c - run.airlock_entry):Length2D()
			local cd = (cached_o - run.airlock_entry):Length2D()
			if td > cd + 700 and (team_c - cached_o):Length2D() > 800 then bad = true end
		end
		if not bad then return run.airlock end
		run.airlock = nil
	end
	local anchor = Entity.GetAbsOrigin(hero)
	if ready[1] then
		anchor = ready[1].pos
	elseif run.in_airlock then
		local entry = run.airlock_entry
		-- Prefer the room's event NPC / shopkeeper (the exit plates always sit beside them), then grouped allies
		local npc = nearest_npc(hero, function(name, n)
			if not (name:find(NPC_PREFIX, 1, true) == 1 or name == SHOPKEEPER) then return false end
			if plates.is_old_npc(n) or plates.is_bad_npc(n) then return false end
			local no = Entity.GetAbsOrigin(n)
			if plates.point_visible(no) == false then return false end
			if plates.near_path_ok and not plates.near_path_ok(hpos, no, 150) then return false end
			return not entry or (no - entry):Length2D() > 380
		end, 4600) or nearest_npc(hero, function(name, n)
			if not (name:find(NPC_PREFIX, 1, true) == 1 or name == SHOPKEEPER) then return false end
			if plates.is_old_npc(n) or plates.is_bad_npc(n) then return false end
			local no = Entity.GetAbsOrigin(n)
			if plates.near_path_ok and not plates.near_path_ok(hpos, no, 150) then return false end
			return true
		end, 4600)
		if team_c and entry and (team_c - entry):Length2D() > 500 then
			anchor = team_c
		elseif npc then
			anchor = Entity.GetAbsOrigin(npc)
		elseif team_c then
			anchor = team_c
		elseif entry then
			local best_p, best_pd = nil, 450
			for _, pe in ipairs(peers) do
				local pd = (pe.pos - entry):Length2D()
				if pd > best_pd then best_p, best_pd = pe.pos, pd end
			end
			if best_p then anchor = best_p end
		end
	elseif run.arrow then
		anchor = run.arrow
	elseif team_c then
		anchor = team_c
	end
	local cands = {}
	local _, airlocks = plates.get_scene_lists()
	for _, e in ipairs(airlocks) do
		if Entities.Contains(e) then
			local o = Entity.GetAbsOrigin(e)
			local d = (o - anchor):Length2D()
			if d < 5800 then
				cands[#cands + 1] = {
					e = e, o = o, d = d,
					bad = bad_map[Entity.GetIndex(e)] == true,
					old = is_old_al(e, o),
					entry = plates.is_entry_airlock(e, o),
				}
			end
		end
	end
	local has_non_spawn = false
	if not run.in_airlock and run.safe and not ready[1] then
		for _, c in ipairs(cands) do
			if (c.o - run.safe):Length2D() > 850 and not c.old then has_non_spawn = true break end
		end
	end
	local best, pick = math.huge, nil
	for _, c in ipairs(cands) do
		local skip = false
		local sc = c.d
		if run.in_airlock then
			-- Inside backstage, NEVER return the closed entrance arch or a retired/banned arch
			-- unless an ally is already standing ready on it.
			-- NOTE: Logic_Airlock itself often sits INSIDE an unwalkable archway wall, so check a ring
			-- around it and only penalize (never hard-skip the room's only exit arch!).
			if (c.entry or c.old or c.bad) and not ready_near(c.o) then skip = true end
			if not skip and not ready_near(c.o) and plates.near_path_ok and not plates.near_path_ok(hpos, c.o, 220) then
				sc = sc + 3400
			end
		elseif not ready[1] then
			if c.old or c.bad then skip = true end
			if has_non_spawn and (c.o - run.safe):Length2D() < 750 then skip = true end
		end
		if run.in_airlock and not ready_near(c.o) and plates.point_visible(c.o) == false then
			sc = sc + 2600
		end
		if not skip and sc < best then
			best, pick = sc, c.e
		end
	end
	if run.in_airlock then run.airlock = pick end
	return pick
end

-- Drops from crates and kills; walking over one takes it. The entity list is scanned once a second.
-- Classify a ground pickup (`CDOTA_DarkCarnival_Pickup` or `CDOTA_Item_Physical`) so we can:
--  1) skip HP/mana orbs/potions when hero already has full HP/mana (>= 88%)
--  2) always prioritize bonus lives, boss coins, tomes, and own affixes
--  3) reject teammate-owned affixes/drops immediately when ownership fields exist
function plates.pickup_desc(e)
	local parts = {}
	local cn = Entity.GetClassName(e)
	if cn and cn ~= "" then parts[#parts + 1] = cn:lower() end
	local un = Entity.GetUnitName and Entity.GetUnitName(e)
	if type(un) == "string" and un ~= "" then parts[#parts + 1] = un:lower() end
	if PhysicalItem and PhysicalItem.GetItem then
		local ok_pi, it = pcall(PhysicalItem.GetItem, e)
		if ok_pi and it then
			local ok_nm, nm = pcall(Ability.GetName, it)
			if ok_nm and type(nm) == "string" and nm ~= "" then parts[#parts + 1] = nm:lower() end
		end
	end
	if optional.modelName then
		local ok_m, m = pcall(optional.modelName, e)
		if ok_m and type(m) == "string" and m ~= "" then parts[#parts + 1] = m:lower() end
	end
	if Entity.GetField then
		for _, fld in ipairs({"m_szPickupName", "m_strPickupName", "m_iszPickupName", "m_szItemName", "m_hItem"}) do
			local ok_f, fv = pcall(Entity.GetField, e, fld, false)
			if ok_f and fv then
				if type(fv) == "string" and fv ~= "" then
					parts[#parts + 1] = fv:lower()
				elseif type(fv) == "userdata" and Entity.IsEntity and Entity.IsEntity(fv) then
					local ok_an, an = pcall(Ability.GetName, fv)
					if ok_an and type(an) == "string" and an ~= "" then parts[#parts + 1] = an:lower() end
				end
			end
		end
	end
	return table.concat(parts, " ")
end

function plates.classify_pickup(e)
	local s = plates.pickup_desc(e)
	-- Power / Bounty / Arc Warden Summoned Runes FIRST so they are always picked up via PICKUP_RUNE!
	if s:find("item_rune", 1, true) or s:find("dota_item_rune", 1, true) then
		return "rune", s
	end
	-- Check bonus lives & revives FIRST so "heart_container"/"life" is never mistaken for an HP orb
	if s:find("extra_life", 1, true) or s:find("bonus_life", 1, true) or s:find("life_pickup", 1, true)
		or s:find("item_dark_carnival_life", 1, true) or s:find("revive", 1, true) or s:find("aegis", 1, true)
		or s:find("1up", 1, true) or s:find("heart001.vmdl",1,true) or s:find("heart_container", 1, true) or s:find("phoenix_ash", 1, true) then
		return "life", s
	end
	-- Affixes / scrolls / socket tools / souvenirs / relics
	if s:find("affix", 1, true) or s:find("scroll", 1, true) or s:find("augment", 1, true)
		or s:find("socket_tool", 1, true) or s:find("relic_", 1, true) or s:find("souvenir", 1, true) then
		return "affix", s
	end
	-- Coins / gold bags / tickets / cogs / treasure / tokens
	if s:find("coin", 1, true) or s:find("gold", 1, true) or s:find("bag_of_gold", 1, true)
		or s:find("goblins_greed", 1, true) or s:find("treasure", 1, true) or s:find("jackpot", 1, true)
		or s:find("ticket", 1, true) or s:find("cog", 1, true) or s:find("gem", 1, true)
		or s:find("bounty", 1, true) or s:find("dollar", 1, true) or s:find("money", 1, true)
		or s:find("token", 1, true) or s:find("medal", 1, true) or s:find("currency", 1, true)
		or s:find("candy_corn", 1, true) or s:find("pouch", 1, true) or s:find("sack", 1, true)
		or s:find("stash", 1, true) or s:find("crown", 1, true) then
		return "coin", s
	end
	-- Tomes / XP / shards / stat books
	if s:find("tome", 1, true) or s:find("aghanim", 1, true) or s:find("shard", 1, true)
		or s:find("xp_pickup", 1, true) or s:find("wisdom", 1, true) or s:find("book", 1, true)
		or s:find("attribute", 1, true) or s:find("star", 1, true) or s:find("cheese", 1, true) then
		return "tome", s
	end
	-- Pure mana pickups (clarities, mangoes, mana potions, blue orbs)
	if s:find("mana", 1, true) or s:find("mp_orb", 1, true) or s:find("mp_pot", 1, true)
		or s:find("clarity", 1, true) or s:find("mango", 1, true) or s:find("famango", 1, true)
		or s:find("blue_potion", 1, true) or s:find("potion_blue", 1, true) or s:find("orb_blue", 1, true)
		or s:find("bottle_mp", 1, true) or s:find("arcane_orb", 1, true) or s:find("soda", 1, true) then
		return "mana", s
	end
	-- Pure HP healing pickups (salves, flasks, tangos, meat/food, health potions, red/green heal orbs)
	if s:find("health", 1, true) or s:find("heal", 1, true) or s:find("hp_orb", 1, true) or s:find("hp_pot", 1, true)
		or s:find("salve", 1, true) or s:find("flask", 1, true) or s:find("tango", 1, true)
		or s:find("faerie", 1, true) or s:find("meat", 1, true) or s:find("drumstick", 1, true)
		or s:find("turkey", 1, true) or s:find("chicken", 1, true) or s:find("ham", 1, true)
		or s:find("apple", 1, true) or s:find("cake", 1, true) or s:find("food", 1, true)
		or s:find("candy_heal", 1, true) or s:find("lollipop", 1, true) or s:find("popcorn", 1, true)
		or s:find("hotdog", 1, true) or s:find("pretzel", 1, true) or s:find("red_potion", 1, true)
		or s:find("potion_red", 1, true) or s:find("potion_green", 1, true) or s:find("green_potion", 1, true)
		or s:find("orb_red", 1, true) or s:find("orb_green", 1, true) or s:find("cube_green", 1, true)
		or s:find("green_cube", 1, true) or s:find("heal_box", 1, true) or s:find("hp_box", 1, true)
		or s:find("medkit", 1, true) or s:find("candy", 1, true) or s:find("berry", 1, true)
		or s:find("lotus", 1, true) or s:find("cookie", 1, true) or s:find("donut", 1, true)
		or s:find("elixir", 1, true) or s:find("present", 1, true) or s:find("gift", 1, true)
		or s:find("regen", 1, true) or s:find("heart_small", 1, true) or s:find("bottle_hp", 1, true) then
		return "hp", s
	end
	-- Hazards on ground (never pick up!)
	if s:find("banana", 1, true) or s:find("peel", 1, true) or s:find("bomb", 1, true)
		or s:find("mine", 1, true) or s:find("trap", 1, true) or s:find("hazard", 1, true) then
		return "hazard", s
	end
	-- Generic "life" after healing checks
	if s:find("life", 1, true) then return "life", s end
	return "other", s
end

function plates.is_other_owner(hero, e)
	if not (Entity.GetField and hero and e) then return false end
	local my_pid = nil
	if Hero and Hero.GetPlayerID then
		local ok_p, pid = pcall(Hero.GetPlayerID, hero)
		if ok_p and type(pid) == "number" and pid >= 0 then my_pid = pid end
	end
	if not my_pid then
		local ok_p, pid = pcall(Entity.GetField, hero, "m_iPlayerID", false)
		if ok_p and type(pid) == "number" and pid >= 0 then my_pid = pid end
	end
	if my_pid then
		for _, fld in ipairs({"m_iOwnerPlayerID", "m_nPlayerOwnerID", "m_nTargetPlayerID", "m_iPlayerOwnerID", "m_iPlayerID"}) do
			local ok_f, ov = pcall(Entity.GetField, e, fld, false)
			if ok_f and type(ov) == "number" and ov >= 0 and ov ~= my_pid then
				return true
			end
		end
	end
	return false
end

function plates.mana_frac(hero)
	local mm = NPC.GetMaxMana and NPC.GetMaxMana(hero) or 0
	if not mm or mm <= 1 then return 1.0 end
	local m = NPC.GetMana and NPC.GetMana(hero) or 0
	return m / mm
end

-- Compare the detour to the remaining wave budget. A low mana bar
-- doesn't justify turning around when the party is already at the gate.
function plates.exit_drop(pos,pt,kind,hp,exit,left,speed)
	if not exit or not left or left>14 then return true end
	local direct=(exit-pos):Length2D()
	local d=(pt-pos):Length2D()
	local remaining=(pt-exit):Length2D()
	local need=kind=="hp" and hp<0.44 or kind=="life"
	if d<=105 then return true end
	if remaining>direct+(need and 95 or 32) then return false end
	local extra=d+remaining-direct
	local room=math.max(0,(left-2.1)*math.max(160,speed or 300)-1.22*direct)
	return extra<=math.min(need and 270 or 135,room+28)
end

-- Entity indices are reused. Only the exact pickup can be skipped or throttled.
local function rune_entity(e)
	if not (e and Entities.Contains(e) and Entity.IsEntity(e) and not Entity.IsDormant(e)) then return false end
	local cn=Entity.GetClassName(e)
	return cn=="CDOTA_Item_Rune" or cn=="C_DOTA_Item_Rune"
end

local function regen_rune(e)
	if not (Rune and Rune.GetRuneType) then return nil end
	local ok,k=pcall(Rune.GetRuneType,e)
	if ok and type(k)=="number" and k>=0 then
		return k==(Enum.RuneType and Enum.RuneType.DOTA_RUNE_REGENERATION or 4)
	end
end

local function can_collect(e,idx,t)
	if run.pickup_skip[idx]==e then return false end
	local pause=run.pickup_skip_temp[idx]
	if pause and pause.e==e and t<pause.until_t then return false end
	local a=run.rune_attempts and run.rune_attempts[idx]
	return not (a and a.e==e and t<a.retry)
end

-- Share the budget between the combat shortcut and regular looting. Alternating
-- two unresponsive runes must not reset either budget or block a new drop.
local function rune_order(e,idx,t)
	if shared.dc_dodger_pending or t<(shared.dodge_until or 0) or t<(run.rune_click_next or 0) then return false end
	run.rune_click_next=t+0.22
	if not order(ORDER.DOTA_UNIT_ORDER_PICKUP_RUNE or ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET,e) then return false end
	run.rune_attempts=run.rune_attempts or {}
	local a=run.rune_attempts[idx]
	if not a or a.e~=e or t-a.retry>4 then
		a={e=e,clicks=0}
		run.rune_attempts[idx]=a
	end
	a.clicks=a.clicks+1
	a.retry=t+0.65
	if a.clicks>=6 then run.pickup_skip[idx]=e
	elseif a.clicks==3 then a.retry=t+3 end
	run.last_move,run.mv=nil,nil
	return true
end

function plates.reset_drops()
	run.rune_attempts,run.rune_click_next,run.aw_scan_at,run.aw_runes=nil,nil,nil,nil
	run.pickup_watch,run.pickup_skip_temp,run.pickup_skip,run.pickup_meta=nil,{},{},nil
	run.pickups,run.next_pickup_scan=nil,0
end

local function nearest_pickup(hero, radius, opts)
	local t = now()
	local scan_interval = (opts and opts.fast) and 0.35 or 0.75
	if t >= (run.next_pickup_scan or 0) then
		run.next_pickup_scan = t + scan_interval
		local list, seen = {}, {}
		local all_e = fight.entities()
		if type(all_e) == "table" then
			for _, e in pairs(all_e) do
				if e and Entity.IsEntity(e) then
					local cn = Entity.GetClassName(e) or ""
					local is_phys = (cn == "CDOTA_Item_Physical" or cn == "C_DOTA_Item_Physical")
					local is_rune = (cn == "CDOTA_Item_Rune" or cn == "C_DOTA_Item_Rune")
					if cn == "CDOTA_DarkCarnival_Pickup" or cn == "C_DOTA_DarkCarnival_Pickup" or is_phys or is_rune then
						local idx = Entity.GetIndex(e)
						if not seen[idx] then
							seen[idx] = true
							list[#list + 1] = {e = e, idx = idx, phys = is_phys, rune = is_rune}
						end
					end
				end
			end
		end
		if Runes and Runes.GetAll then
			local ok_r, rlist = pcall(Runes.GetAll)
			if ok_r and type(rlist) == "table" then
				for _, r in pairs(rlist) do
					if rune_entity(r) then
						local idx = Entity.GetIndex(r)
						if not seen[idx] then
							seen[idx] = true
							list[#list + 1] = {e = r, idx = idx, phys = false, rune = true}
						end
					end
				end
			end
		end
		local plist = fight.physical_items()
		if type(plist) == "table" then
			for _, pi in pairs(plist) do
				if pi and Entity.IsEntity(pi) then
					local idx = Entity.GetIndex(pi)
					if not seen[idx] then
						seen[idx] = true
						list[#list + 1] = {e = pi, idx = idx, phys = true}
					end
				end
			end
		end
		run.pickups = list
	end
	run.pickup_skip = run.pickup_skip or {}
	run.pickup_skip_temp = run.pickup_skip_temp or {}
	run.pickup_meta = run.pickup_meta or {}
	local pos = Entity.GetAbsOrigin(hero)
	local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
	local mp = plates.mana_frac(hero)
	local include_phys = opts == nil or opts.include_physical ~= false
	local coins_only = opts and opts.coins_only == true
	local boss_sweep = opts and opts.boss_sweep == true
	local heal_priority = opts and opts.heal_priority == true
	local heal_only = opts and opts.heal_only == true
	local check_path = opts and opts.check_path == true
	local safe_only = opts and opts.safe_only == true
	local allow_hp_t = (opts and opts.hp_thresh) or 0.86
	local allow_mp_t = (opts and opts.mp_thresh) or 0.86
	local best_sc, pick, pick_info = math.huge, nil, nil
	for _, rec in ipairs(run.pickups or {}) do
		local e, idx = rec.e, rec.idx
		if (include_phys or not rec.phys)
			and Entities.Contains(e) and not Entity.IsDormant(e)
			and (not rec.rune or rune_entity(e)) and can_collect(e,idx,t) then
			local o = Entity.GetAbsOrigin(e)
			if o and math.abs((o.z or pos.z) - pos.z) <= 280 then
				local d = (o - pos):Length2D()
				if d <= radius then
					local meta = run.pickup_meta[idx]
					if not meta or meta.e ~= e or (meta.refresh and t>=meta.refresh) then
						local other_own = (not rec.rune) and plates.is_other_owner(hero, e) or false
						local k_p, d_p = nil, nil
						if rec.rune then
							k_p, d_p = "rune", "cdota_item_rune"
						elseif not other_own then
							k_p, d_p = plates.classify_pickup(e)
						end
						meta = {e = e, other = other_own, kind = k_p, desc = d_p}
						if k_p=="other" and run.in_airlock then meta.refresh=t+0.35 end
						run.pickup_meta[idx] = meta
					end
					if meta.other then
						run.pickup_skip[idx] = e
					elseif plates.is_old_point(o, 220) then
						run.pickup_skip[idx] = e
					else
						local kind, desc = meta.kind, meta.desc
						-- One-time debug inspect of unknown pickup models so we can expand classify_pickup if needed
						if desc and kind == "other" and ui.debug and ui.debug:Get() then
							run.pickup_seen_dbg = run.pickup_seen_dbg or {}
							if not run.pickup_seen_dbg[desc] then
								run.pickup_seen_dbg[desc] = true
								log("pickup dbg", desc:sub(1, 90))
							end
						end
						local hp_yield = (kind == "hp") and (hp < allow_hp_t) and TEAM.should_yield_hp_orb(hero, o)
						if hp_yield then
							think_log("TEAM", "yield_hp", string.format("Уступаю HP-орб более просевшему союзнику (мой HP=%d%%)", math.floor(hp * 100)), 4.0)
						end
						-- Some CDOTA_DarkCarnival_Pickup entities expose neither an item
						-- nor a model on spawn. Only inspect those right by a fresh chest.
						local site=run.chest_site
						local fresh_drop=kind=="other" and run.in_airlock and site and t>=site.at and t-site.at<=22
							and t<(run.chest_loot_until or 0) and (o-site.p):Length2D()<=440
						local regen=rec.rune and regen_rune(e)
						local skip_kind = (kind == "hazard")
							or (rec.rune and heal_only and regen==false)
							or (opts and opts.chest_only and kind~="life" and not fresh_drop)
							or (kind == "hp" and (hp >= allow_hp_t or hp_yield))
							or (kind == "mana" and mp >= allow_mp_t)
							or ((not boss_sweep) and not fresh_drop and kind == "other" and not rec.phys and hp >= 0.84 and mp >= 0.78 and d > 180)
							or (heal_only and kind ~= "hp" and kind ~= "life" and kind ~= "rune" and not (kind == "other" and hp < 0.45 and not rec.phys))
							or (coins_only and kind ~= "coin" and kind ~= "life" and kind ~= "tome" and kind ~= "affix" and kind ~= "rune" and (kind ~= "other" or (not rec.phys and not boss_sweep)))
							or (coins_only and not boss_sweep and kind == "other" and hp >= 0.90 and mp >= 0.85 and not rec.phys and d > 220)
						-- Never detour backwards away from the exit for heal/mana/unknown orbs when healthy
						if not skip_kind and opts and opts.exit_left and not plates.exit_drop(pos,o,kind,hp,opts.exit_pos,opts.exit_left,opts.speed) then skip_kind=true end
						if not skip_kind and opts and opts.exit_pos and (kind == "hp" or kind == "mana" or kind == "other") and hp >= 0.72 then
							local d_me_ex = (pos - opts.exit_pos):Length2D()
							local d_it_ex = (o - opts.exit_pos):Length2D()
							if d_it_ex > d_me_ex + 200 and d > 180 then
								skip_kind = true
							end
						end
						-- Don't waste backpack/pickup attempts on teammate/unpickable physical items if inventory is totally 9/9 full (unless coin/life/tome)
						if not skip_kind and rec.phys and kind == "affix" then
							local has_free = false
							for sl = 0, 8 do
								if not NPC.GetItemByIndex(hero, sl) then has_free = true; break end
							end
							if not has_free then skip_kind = true end
						end
						if not skip_kind and safe_only then
							if shared.danger_at and shared.danger_at(o.x, o.y) > 0.25 then
								skip_kind = true
							end
						end
						if not skip_kind and check_path then
							if not plates.near_path_ok(pos, o, 110) then
								skip_kind = true
							end
						end
						if not skip_kind then
							-- Priority bias: when low HP with heal_priority, rush healing cubes/orbs first!
							local bonus
							if heal_priority and hp < 0.58 then
								bonus = (kind == "hp" and -1400)
									or (kind == "life" and -900)
									or (kind == "rune" and -850)
									or (kind == "other" and -480)
									or (kind == "coin" and -160)
									or 0
							else
								bonus = (kind == "rune" and -850)
									or (kind == "life" and -420)
									or (kind == "coin" and -90)
									or (kind == "affix" and -220)
									or (kind == "tome" and -200)
									or (kind == "hp" and hp < 0.48 and -520)
									or 0
							end
							if regen and hp<0.85 and d<=185 then bonus=bonus-350 end
							local sc = d + bonus - ((run.in_airlock and kind=="life") and 3000 or 0)
							if sc < best_sc and (not (opts and opts.safe_route)
								or plates.loot_route(hero,pos,o,regen and d<=185 and "hp" or kind,t,rec.rune)) then
								best_sc, pick, pick_info = sc, e, {idx = idx, phys = rec.phys, rune = rec.rune or (kind == "rune"), kind = kind, pos = o, d = d}
							end
						end
					end
				end
			end
		end
	end
	return pick, pick_info
end

-- Walk to or interact with a ground pickup with strict timeout protection against teammate-owned affixes
-- and full-HP/MP orbs that cannot be consumed. Returns true if an action was taken.
function plates.chest_drop(hero,left)
	if not run.in_airlock or run.al_suspect or run.al_wave or run.minigame
		or (left and left<=15) or NPC.HasModifier(hero,PLATE)
		or (run.objectives and run.objectives.StandOnPressurePlate==true) then return end
	local t=now()
	if t-(run.airlock_at or t)>70 and t>=(run.chest_loot_until or 0) then return end
	return nearest_pickup(hero,2400,{fast=t<(run.chest_loot_until or 0),
		chest_only=true,check_path=true,safe_only=true,include_physical=true})
end

-- Both the room planner and the combat fallback can pick up an orb.
-- Check the actual route here so a fallback cannot walk back into a wave.
function plates.loot_route(hero,pos,o,kind,t,rune)
	if run.in_airlock or run.minigame then return true end
	local hp=Entity.GetHealth(hero)/math.max(1,Entity.GetMaxHealth(hero))
	local dx,dy=o.x-pos.x,o.y-pos.y
	local len2=dx*dx+dy*dy
	local d=math.sqrt(len2)
	local heal=kind=="hp"
	local recent=run.hit_at and t>=run.hit_at and t-run.hit_at<2.6
	if hp<0.40 and recent and not heal and d>65 then return false end
	if d<=48 then return true end
	local danger=shared.danger_at
	if danger then
		local steps=math.min(22,math.ceil(d/(rune and 80 or 110)))
		for i=1,steps do
			if (danger(pos.x+dx*i/steps,pos.y+dy*i/steps) or 0)>0.25 then return false end
		end
	end
	if hp>0.46 then return true end
	local enemies=fight.enemies(hero,pos,d+1100)
	local speed=math.max(220,NPC.GetMoveSpeed(hero) or 300)
	local lead=math.min(0.7,d/speed)
	local nearby=0
	for _,u in ipairs(enemies) do
		if not (u.decoy or u.attack_only or u.visible==false) then
			local ux,uy=u.x-pos.x,u.y-pos.y
			local dist2=ux*ux+uy*uy
			if dist2<650^2 then nearby=nearby+1 end
			local tx,ty=ux+(u.vx or 0)*lead,uy+(u.vy or 0)*lead
			local approaching=tx*dx+ty*dy
			local f=math.min(1,math.max(0,approaching/len2))
			local r=math.max(hp<0.22 and 560 or 375,(u.reach or 0)+120)
			if u.big or u.elite or (u.name and u.name:find("giga_",1,true)) then r=math.max(r,690) end
			if (approaching>0 and (tx-dx*f)^2+(ty-dy*f)^2<r*r)
				or (ux*dx+uy*dy>0 and (ux-dx)^2+(uy-dy)^2<r*r) then return false end
		end
	end
	if nearby>0 and not heal then return false end
	return nearby<4 or (heal and d<=185)
end

function plates.approach_pickup(hero, e, info, max_walk_s)
	if not (e and Entities.Contains(e) and not Entity.IsDormant(e)) then
		run.pickup_watch = nil
		return false
	end
	local t = now()
	local idx = (info and info.idx) or Entity.GetIndex(e)
	local o = (info and info.pos) or Entity.GetAbsOrigin(e)
	local is_phys = info and info.phys == true
	local is_rune = (info and info.rune == true) or ((info and info.kind) == "rune")
	local kind = (info and info.kind) or "other"
	local pos = Entity.GetAbsOrigin(hero)
	local d = (o - pos):Length2D()
	run.pickup_skip = run.pickup_skip or {}
	run.pickup_skip_temp = run.pickup_skip_temp or {}

	if not can_collect(e,idx,t) or (is_rune and not rune_entity(e)) then return false end
	local route_kind=is_rune and d<=185 and regen_rune(e) and "hp" or kind
	if not plates.loot_route(hero,pos,o,route_kind,t,is_rune) then
		run.pickup_skip_temp[idx]={e=e,until_t=t+0.85}
		if run.pickup_watch and run.pickup_watch.idx==idx then
			run.pickup_watch,run.last_move,run.path=nil,nil,nil
		end
		return false
	end
	local pw = run.pickup_watch
	if not pw or pw.idx ~= idx or pw.e ~= e then
		if not run.in_airlock and Entity.GetHealth(hero)<Entity.GetMaxHealth(hero)*0.46 then
			think_log("MOVE","loot_low",string.format("Подбор при низком HP: %s d=%d",kind,math.floor(d)),0.9)
		end
		if run.in_airlock and (kind=="life" or t<(run.chest_loot_until or 0)) then
			log("chest drop",kind,idx,"d",math.floor(d),is_phys and "physical" or "touch")
		end
		pw = {idx = idx, e=e, started = t, arrived = nil, clicked = 0, last_pos = pos, move_t = t}
		run.pickup_watch = pw
	end
	if (pos - pw.last_pos):Length2D() > 38 then
		pw.last_pos, pw.move_t = pos, t
	end
	local arrive_r = (is_phys or is_rune) and 175 or 72
	if d <= arrive_r then
		pw.arrived = pw.arrived or t
		local hold_s = t - pw.arrived
		local max_hold = (is_phys or is_rune) and 1.15 or 0.90
		if kind=="life" then max_hold=1.6 end
		if not is_rune and hold_s >= max_hold then
			-- Still on the ground after standing right on it / clicking PICKUP_ITEM/PICKUP_RUNE:
			-- if unknown pickup while hero is near-full HP/MP, assume full heal/mana orb (temp skip 10s);
			-- otherwise permanently skip (teammate's affix or already-claimed drop)!
			local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
			local mp = plates.mana_frac(hero)
			if not is_phys and kind == "other" and (hp >= 0.94 or mp >= 0.94) then
				run.pickup_skip_temp[idx] = {e=e,until_t=t+10.0}
				log("pickup: temp skip full-resource orb", idx)
			else
				run.pickup_skip[idx] = e
				log("pickup: skipping unpickable/ally drop", kind, idx)
			end
			run.pickup_watch = nil
			return false
		end
	elseif (t - pw.started > (max_walk_s or 4.0)) or (t - pw.move_t > 2.0 and not NPC.IsStunned(hero)) then
		run.pickup_skip[idx] = e
		run.pickup_watch = nil
		log("pickup: skipping unreachable drop", kind, idx)
		return false
	end

	set_task("pickup")
	if is_rune and d <= 650 then
		return rune_order(e,idx,t)
	elseif is_phys and d <= 260 then
		if t >= (pw.clicked or 0) then
			pw.clicked = t + 0.45
			if ORDER.DOTA_UNIT_ORDER_PICKUP_ITEM then
				order(ORDER.DOTA_UNIT_ORDER_PICKUP_ITEM, e)
			else
				order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET, e)
			end
		end
	elseif d <= 130 then
		-- A touch pickup has a small trigger. Do not stop a body width short.
		if kind=="life" and d>22 and t>=(pw.clicked or 0) then
			pw.clicked=t+0.27
			move_to(o,true)
		else move_to(o,false) end
	else
		scope.walk_to(o, false)
	end
	return true
end

-- Fast mid-combat power-rune grabber (critical for Arc Warden's Summon Runes + any arena power runes!):
-- immediately clicks DOTA_UNIT_ORDER_PICKUP_RUNE on any safe rune within max_r without waiting for slow pickup scans.
function plates.grab_nearby_rune(hero, max_r, opts)
	if not (hero and Entity.IsAlive(hero) and ORDER.DOTA_UNIT_ORDER_PICKUP_RUNE) then return false end
	local t = now()
	if t < (run.rune_click_next or 0) then return false end
	local pos = Entity.GetAbsOrigin(hero)
	if not pos then return false end
	if shared.dc_dodger_pending or t<(shared.dodge_until or 0) then return false end
	local best,best_d,best_idx,best_score=nil,nil,nil,math.huge
	local injured=Entity.GetHealth(hero)<0.85*Entity.GetMaxHealth(hero)
	run.pickup_skip = run.pickup_skip or {}
	run.pickup_skip_temp = run.pickup_skip_temp or {}
	local function consider(r)
		if not rune_entity(r) then return end
		local idx = Entity.GetIndex(r)
		if not can_collect(r,idx,t) then return end
		local o = Entity.GetAbsOrigin(r)
		if not o or math.abs((o.z or pos.z) - pos.z) > 260 then return end
		local d = (o - pos):Length2D()
		if d > (max_r or 440) or (shared.dc_spotlight_active and d>100) then return end
		local regen=(injured or (opts and opts.regen)) and regen_rune(r)
		if opts and opts.regen and not regen then return end
		local score=d-((injured and regen and d<=185) and 200 or 0)
		if score>=best_score then return end
		if opts and opts.drop and fight.dist(o.x,o.y,opts.drop.x,opts.drop.y)>260 then return end
		if shared.danger_at and (shared.danger_at(o.x,o.y) or 0)>0.25 then return end
		if not plates.loot_route(hero,pos,o,regen and d<=185 and "hp" or "rune",t,true) then return end
		if opts and opts.avoid_mobs then
			local mobs_on = fight.enemies(hero, o, 280)
			if #mobs_on >= 2 then return end
			if #mobs_on == 1 and d > 150 then return end
		end
		if opts and opts.in_spot and spot.active and spot.best then
			local sd = fight.dist(o.x, o.y, spot.best.x, spot.best.y)
			if sd > (spot.best.r or 300) - 20 then return end
		end
		best,best_d,best_idx,best_score=r,d,idx,score
	end
	if Runes and Runes.GetAll then
		local ok_r, rlist = pcall(Runes.GetAll)
		if ok_r and type(rlist) == "table" then
			for _, r in pairs(rlist) do consider(r) end
		end
	end
	for _, rec in ipairs(run.pickups or {}) do
		if rec.rune then consider(rec.e) end
	end
	if not best and fight.aw_rune_spawn_t and t>=fight.aw_rune_spawn_t and t-fight.aw_rune_spawn_t<7 then
		if t>=(run.aw_scan_at or 0) then
			run.aw_scan_at,run.aw_runes=t+0.30,{}
			for _,r in pairs(fight.entities() or {}) do
				if rune_entity(r) then run.aw_runes[#run.aw_runes+1]=r end
			end
		end
		for _,r in ipairs(run.aw_runes or {}) do consider(r) end
	end
	if not best then return false end
	local sent=rune_order(best,best_idx,t)
	if sent then
		if opts and opts.drop then
			run.next_order=math.max(run.next_order or 0,t+math.min(0.35,0.12+best_d/600))
			think_log("RUNE",tostring(best_idx),string.format("Подбор Runic Infusion #%s d=%.0f",best_idx,best_d),0.50)
		end
	end
	return sent
end

-- Seconds left on the stage clock, from the mode's own entity (nil until it turns up).
local function phase_left()
	local gm = run.gamemode
	if not (gm and Entities.Contains(gm)) then
		gm = nil
		if now() >= (run.next_gm_scan or 0) then
			run.next_gm_scan = now() + 5
			for _, e in ipairs(fight.entities()) do
				if Entity.GetClassName(e) == "CDOTA_DarkCarnival_GameMode" then gm = e break end
			end
		end
		run.gamemode = gm
	end
	if gm then
		local rn = Entity.GetField(gm, "m_nCurrentRoundNumber")
		if type(rn) == "number" and rn > 0 then shared.round_num = rn end
	end
	local left = gm and Entity.GetField(gm, "m_nPhaseTimeLeft")
	-- -1 between stages
	if type(left) == "number" and left >= 0 then return left end
	-- fallback: the "ten seconds left" notice
	if run.ten_left then return math.max(0, 10 - (now() - run.ten_left)) end
	return nil
end

-- Stage 1 and 2 finale bosses leave when the 120 s clock runs out; only Cogliacci (rounds 14-15)
-- has to die. If the boss won't go down in time, just stay alive until the clock frees the way.
-- Use both a sustained damage rate and a shorter window so a fresh
-- burst of damage can immediately return the party to a winnable fight.
function scope.boss_clock(samples,hp,maxhp,t,left,hero_hp,allies,leaving)
	if left>32 or hp<=math.max(350,maxhp*0.075) then return false,0 end
	local first=samples[1]
	if not first or t<first.t then return false,0 end
	local age=t-first.t
	local critical=hero_hp<0.39
	local deadline=critical and 28 or hero_hp<0.62 and 21 or 15
	if leaving then deadline=math.max(deadline,25) end
	if left>deadline or age<math.min(critical and 6 or 10,math.max(2.5,left*0.65)) then return false,0 end
	local recent=first
	for i=#samples,1,-1 do
		if t-samples[i].t>=5 then recent=samples[i];break end
	end
	local rate=math.max(0,(first.hp-hp)/age,(recent.hp-hp)/math.max(1,t-recent.t))
	local margin=(allies>=2 and 1.75 or 1.45)*(leaving and 0.85 or 1)
	local potential=rate*math.max(1,left)*margin
	-- A close kill is worth staying for even across a brief invulnerability.
	if hp<=math.max(potential,maxhp*0.13) then return false,rate end
	return true,rate
end

local function boss_out_of_reach(hero)
	local round = run.gamemode and Entity.GetField(run.gamemode,"m_nCurrentRoundNumber")
	local left = phase_left()
	local room=run.encounter or ""
	-- Only timed early bosses can be left alive. The final show is mandatory.
	if type(round)~="number" or round>=12 or room:find("cogliacci",1,true)
		or not left or left>52 or left<0 then
		run.boss_watch,run.boss_hopeless=nil,false
		return false
	end
	local t=now()
	local w=run.boss_watch
	if not w or w.room~=room or w.round~=round or t<w.at or left>(w.left or left)+3 then
		w={room=room,round=round,at=t,left=left,series={}}
		run.boss_watch,run.boss_hopeless=w,false
	elseif t-w.at<0.38 then return run.boss_hopeless==true end
	w.at,w.left=t,left
	local pos=Entity.GetAbsOrigin(hero)
	local ratio=Entity.GetHealth(hero)/math.max(1,Entity.GetMaxHealth(hero))
	local found,hopeless=false,true
	local remain,damage=0,0
	local seen={}
	for _,u in ipairs(fight.enemies(hero,pos,14000)) do
		local un=u.name or NPC.GetUnitName(u.npc) or ""
		if not (u.decoy or u.prio_destroy) and (un:find("_automaton$") or NPC.IsBoss(u.npc) or un:find("_boss_",1,true)) then
			local id=Entity.GetIndex(u.npc)
			local maxhp=math.max(1,Entity.GetMaxHealth(u.npc))
			local data=w.series[id]
			if not data or data.npc~=u.npc or data.maxhp~=maxhp then
				data={npc=u.npc,maxhp=maxhp,samples={}}
				w.series[id]=data
			end
			local samples=data.samples
			if #samples==0 or t-samples[#samples].t>=0.95 then samples[#samples+1]={t=t,hp=u.hp} end
			while #samples>1 and t-samples[1].t>22 do table.remove(samples,1) end
			seen[id],found=true,true
			local allies=0
			if left<=32 then
				for _,ally in ipairs(Heroes.InRadius(Vector(u.x,u.y,u.z or 0),1800,Entity.GetTeamNum(hero),Enum.TeamType.TEAM_FRIEND,true,true) or {}) do
					if ally~=hero and Entity.IsAlive(ally) and not NPC.IsIllusion(ally) then allies=allies+1 end
				end
			end
			local skip,rate=scope.boss_clock(samples,u.hp,maxhp,t,left,ratio,allies,run.boss_hopeless)
			remain,damage=remain+u.hp,damage+rate
			if not skip then hopeless=false end
		end
	end
	for id,data in pairs(w.series) do
		if not seen[id] and t-data.samples[#data.samples].t>2 then w.series[id]=nil end
	end
	hopeless=found and hopeless
	if hopeless~=run.boss_hopeless then
		log("boss",hopeless and "out of reach, surviving the clock" or "within reach",
			string.format("hp %.0f, %.0f/s, %.0fs left",remain,damage,left))
	end
	run.boss_hopeless=hopeless
	return hopeless
end

scope.phase_left = phase_left
scope.nearest_npc = nearest_npc
scope.find_airlock = find_airlock
scope.nearest_pickup = nearest_pickup
scope.boss_out_of_reach = boss_out_of_reach
end
