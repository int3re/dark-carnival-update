return function(scope)
local use, run, now, log = scope.use, scope.run, scope.now, scope.log
local shared, plates, hero_restricted, phase_left = scope.shared, scope.plates, scope.hero_restricted, scope.phase_left
local wants, fight, SHOPKEEPER, NPC_PREFIX = scope.wants, scope.fight, scope.SHOPKEEPER, scope.NPC_PREFIX
local nearest_npc, set_task, order, ORDER = scope.nearest_npc, scope.set_task, scope.order, scope.ORDER
local stalled, move_to, hp_frac, find_airlock = scope.stalled, scope.move_to, scope.hp_frac, scope.find_airlock
local PLATE, ui, TAG, think_log = scope.PLATE, scope.ui, scope.TAG, scope.think_log
local backstage_open = scope.backstage_open

local walk_to, path_length
--#region Pathing
-- Shared 64u GridNav + tree-chunk cache + learned-walls + A* pathfinder lives in `assets.dc_nav`
-- (freed from selfplay's 200-local Lua 5.4 budget and shared directly with `assets.dc_dodger`).
local NAV = use("assets.dc_nav").bind(run, now, log, shared, plates)
local learn_wall_cell = NAV.learn_wall_cell
local clear_line = NAV.clear_line
path_length = NAV.path_length
--#endregion
-- Cached reachability check on raw GridNav (3rd return = true if start component exhausted).
function plates.path_ok(from, to)
	if not from or not to then return false, math.huge, false end
	local d = (to - from):Length2D()
	if d <= 180 then return true, d, false end
	local t = now()
	NAV.refresh_trees()
	local cache = run.path_ok_cache
	if not cache or (cache._n or 0) > 220 or cache.stage~=run.stage_start_at
		or cache.encounter~=run.encounter or cache.exit~=run.backstage_since then
		cache = {_n = 0, entries = {}, stage=run.stage_start_at, encounter=run.encounter, exit=run.backstage_since}
		run.path_ok_cache = cache
	end
	local key = string.format("%d:%d:%d:%d",
		math.floor(from.x / 128), math.floor(from.y / 128),
		math.floor(to.x / 128), math.floor(to.y / 128))
	local hit = cache.entries[key]
	if hit and t>=hit.at and t < hit.until_t then
		return hit.ok, math.max(d,hit.len), hit.ex
	end
	-- Try native C++ GridNav.BuildPath FIRST (0.1-0.3ms instead of 15-25ms Lua A*!).
	local ok, len, ex = false, math.huge, false
	local bp = GridNav.BuildPath(from, to, false)
	if bp and #bp > 0 and (bp[#bp] - to):Length2D() <= 220 then
		local sum, prev = 0, from
		for i = 1, #bp do
			sum = sum + (bp[i] - prev):Length2D()
			prev = bp[i]
		end
		ok, len, ex = true, sum+(prev-to):Length2D(), false
	else
		local pts, plen, ex2 = NAV.find_path(from, to, true, true, 650, 18, 0.0025)
		ok = pts ~= nil
		len = ok and math.max(d,plen or d) or math.huge
		ex = ex2 == true
	end
	cache.entries[key] = {at=t, ok = ok, len = len, ex = ex, until_t = t + (ok and 3.5 or 2.8)}
	cache._n = (cache._n or 0) + 1
	return ok, len, ex
end

-- Same as path_ok, checking a small ring around `to` only when needed; aborts immediately
-- when `from`'s connected component was already exhausted (fixes massive backstage FPS drops!).
function plates.near_path_ok(from, to, rad)
	local ok, plen, ex = plates.path_ok(from, to)
	if ok or ex then return ok, plen end
	local r = rad or 150
	for k = 0, 3 do
		local ang = k * 1.5707963
		local cand = Vector(to.x + math.cos(ang) * r, to.y + math.sin(ang) * r, to.z or 0)
		if GridNav.IsTraversable(cand) then
			local ok2, plen2, ex2 = plates.path_ok(from, cand)
			if ok2 then return true, plen2 end
			if ex2 then return false, math.huge end
		end
	end
	return false, math.huge
end

-- Fast stall-ban while walking to any backstage target (NPC, shopkeeper, elite chest, door prize).
-- Dynamic closed fences between adjacent backstages are NOT always in static GridNav, so if we fail
-- to close >= 80u over 3.2s while still > 210u away, seal a learned wall toward the fence and ban that target.
function plates.watch_approach(hero, npc, label)
	if not hero or not npc then return false end
	local t = now()
	local idx = Entity.GetIndex(npc)
	local hpos = Entity.GetAbsOrigin(hero)
	local npos = Entity.GetAbsOrigin(npc)
	local d = (npos - hpos):Length2D()
	local aw = run.approach_watch
	if not aw or aw.idx ~= idx then
		run.approach_watch = {idx = idx, best_d = d, best_t = t, started = t}
		return true
	end
	if d < aw.best_d - 75 or d <= 215 then
		aw.best_d = math.min(aw.best_d, d)
		aw.best_t = t
		return true
	end
	if hero_restricted(hero) or run.dialog ~= nil then
		aw.best_t = t
		return true
	end
	-- While teammates are still entering the airlock (180s countdown hasn't started yet -> phase_left() == nil),
	-- the blue vestibule barrier blocks the corridor to the shopkeeper/NPCs; never stamp fake wall cells or ban
	-- the room's shopkeeper while waiting for the barrier to open!
	if run.in_airlock and phase_left() == nil and (label == "shopkeeper" or wants("GoShopping")) and (t - (aw.started or t)) < 55 then
		aw.best_t = t
		return true
	end
	if run.in_airlock and d > 215 and t - aw.best_t >= 3.2 then
		local vis_close = d <= 900 and plates.point_visible(npos) ~= false
		-- Only stamp a fence wall when far (>420u): close stalls are ally bodyblock/props, not an adjacent-room fence!
		if d > 420 then
			local ux, uy = (npos.x - hpos.x) / math.max(d, 1), (npos.y - hpos.y) / math.max(d, 1)
			local px, py = -uy, ux
			for _, sd in ipairs({85, 145}) do
				learn_wall_cell(hpos.x + ux * sd, hpos.y + uy * sd, 40)
				learn_wall_cell(hpos.x + ux * sd + px * 58, hpos.y + uy * sd + py * 58, 35)
				learn_wall_cell(hpos.x + ux * sd - px * 58, hpos.y + uy * sd - py * 58, 35)
			end
		end
		local ban_dur = vis_close and 8 or 45
		plates.ban_npc(npc, ban_dur, string.format("fence_stall(%s d=%.0f)", tostring(label or "npc"), d))
		run.approach_watch = nil
		run.talk_watch = nil
		run.talk_direct_until = nil
		run.path, run.progress, run.last_move = nil, nil, nil
		return false
	end
	return true
end

-- Local GridNav BFS inside a freshly entered backstage when no reachable NPC/plates are visible yet
-- (replaces the old decorative-shrine fallback and keeps moving forward down curved corridors).
-- Find the walkable point right up against the closed blue backstage barrier (image-1 vestibule)
-- so while waiting for teammates to enter, the bot stages at the barrier facing the shop/next room
-- instead of standing AFK back near the entry arch / shrine.
function plates.barrier_wait_spot(hero, entry_ref)
	if not hero then return nil end
	local t = now()
	local pos = Entity.GetAbsOrigin(hero)
	local cache = run.barrier_cache
	if cache and t < cache.until_t and cache.pos and (cache.from - pos):Length2D() < 260 then
		return cache.pos
	end
	local z = pos.z
	local entry = entry_ref or run.airlock_entry or run.safe
	-- 1) Look for the forward room target behind the barrier (shopkeeper, event NPC, chest, door prize, or next airlock)
	local fwd_tgt, fwd_d = nil, math.huge
	for _, n in ipairs(fight.world()) do
		if n ~= hero and Entity.IsAlive(n) and not Entity.IsDormant(n) and not plates.is_old_npc(n) and not plates.is_bad_npc(n) then
			local nm = NPC.GetUnitName(n) or ""
			local idx = Entity.GetIndex(n)
			local is_shop = (nm == SHOPKEEPER)
				and not ((run.objectives and run.objectives.GoShopping == true) or run.talked[idx] or (run.visits and (run.visits[idx] or 0) > 0) or (run.shop_finishes and (run.shop_finishes[idx] or 0) > 0))
			local is_ev = (nm:find(NPC_PREFIX, 1, true) == 1)
				and not (run.talked[idx] or (run.visits and (run.visits[idx] or 0) > 0))
			local is_chest = (nm == "npc_dota_dark_carnival_elite_chest")
				and not ((run.objectives and run.objectives.OpenEliteChest == true) or (run.opened_chests and run.opened_chests[idx]))
			local is_fwd = is_shop or is_ev or is_chest
				or (nm:find("door_prize", 1, true) ~= nil)
				or (nm:find("airlock", 1, true) ~= nil and not plates.is_old_point(Entity.GetAbsOrigin(n), 360) and not plates.is_entry_airlock(n, Entity.GetAbsOrigin(n)))
			if is_fwd then
				local o = Entity.GetAbsOrigin(n)
				if math.abs(o.z - z) <= 260 then
					local d = (o - pos):Length2D()
					if d > 180 and d <= 4800 and d < fwd_d then
						if not entry or (o - entry):Length2D() > (pos - entry):Length2D() - 80 then
							fwd_tgt, fwd_d = o, d
						end
					end
				end
			end
		end
	end
	-- Fallback forward hint: any active server direction hint away from entry
	if not fwd_tgt and run.hints then
		for _, h in pairs(run.hints) do
			local ho = h.pos
			if ho and (math.abs(ho.x) > 1 or math.abs(ho.y) > 1) and math.abs((ho.z or z) - z) <= 260 then
				local d = (ho - pos):Length2D()
				if d > 220 and d <= 4800 and d < fwd_d then
					if not entry or (ho - entry):Length2D() > (pos - entry):Length2D() then
						fwd_tgt, fwd_d = ho, d
					end
				end
			end
		end
	end

	-- 2) Compact BFS over currently walkable GridNav cells inside the closed vestibule (<= 16 cells ~ 1024u)
	local sx, sy = NAV.cell_of(pos.x), NAV.cell_of(pos.y)
	local q = {{sx, sy, 0}}
	local vis_map = {[NAV.grid_key(sx, sy)] = true}
	local cells = run.wall_cells
	local head = 1
	local dirs = {{1,0},{-1,0},{0,1},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1}}
	local best_pt, best_sc = nil, -math.huge
	-- Helper: slight preference for staying centered off side fences (count traversable cardinal neighbors)
	local function open_neighbors(cx, cy)
		local cnt = 0
		for ni = 1, 4 do
			local nv = Vector((cx + dirs[ni][1] + 0.5) * NAV.GRID, (cy + dirs[ni][2] + 0.5) * NAV.GRID, z)
			if GridNav.IsTraversable(nv) then cnt = cnt + 1 end
		end
		return cnt
	end
	local shrine_pos = nil
	local sn = nearest_npc(hero, function(nm) return nm == "npc_dota_dark_carnival_shrine" end, 1100)
	if sn then shrine_pos = Entity.GetAbsOrigin(sn) end

	while head <= #q and head <= 320 do
		local cur = q[head]
		head = head + 1
		local cx, cy, dist = cur[1], cur[2], cur[3]
		if dist >= 1 and dist <= 22 then
			local wx, wy = (cx + 0.5) * NAV.GRID, (cy + 0.5) * NAV.GRID
			local wv = Vector(wx, wy, z)
			local is_back_arena = run.safe and entry and (wv - run.safe):Length2D() + 60 < (entry - run.safe):Length2D()
			if not is_back_arena and not plates.is_old_point(wv, 220) then
				local nbrs = open_neighbors(cx, cy)
				-- Only pick a spot with >= 2 open neighbors (or right at the corridor barrier head) so hero doesn't wedge in a fence corner
				local sc
				if fwd_tgt then
					local df = (wv - fwd_tgt):Length2D()
					sc = -df + nbrs * 14
					-- Prefer being deeper inside than the shrine/entry arch
					if entry then sc = sc + math.min(260, (wv - entry):Length2D() * 0.25) end
				else
					-- No target NPC behind barrier yet: hero-independent scoring (never reward `dist` from hero's
					-- moving position, which caused left<->right ping-pong along horizontal corridors!) + deterministic tie-break.
					local de = entry and (wv - entry):Length2D() or 0
					sc = de * 1.15 + nbrs * 18 + wx * 0.0001 + wy * 0.00001
					if shrine_pos then sc = sc + math.min(320, (wv - shrine_pos):Length2D() * 0.42) end
					if nbrs == 3 then sc = sc + 55 end
				end
				if sc > best_sc then
					best_sc, best_pt = sc, wv
				end
			end
		end
		if dist < 22 then
			for _, dv in ipairs(dirs) do
				local nx, ny = cx + dv[1], cy + dv[2]
				local nk = NAV.grid_key(nx, ny)
				if not vis_map[nk] and not NAV.wall_cell_blocked(cells, nk, t) then
					local nv = Vector((nx + 0.5) * NAV.GRID, (ny + 0.5) * NAV.GRID, z)
					if GridNav.IsTraversable(nv) and (fwd_tgt or plates.point_visible(nv) ~= false or dist <= 7) then
						vis_map[nk] = true
						q[#q + 1] = {nx, ny, dist + 1}
					end
				end
			end
		end
	end
	if best_pt and (not entry or (best_pt - entry):Length2D() >= 110) then
		run.barrier_cache = {pos = best_pt, from = pos, until_t = t + 0.30}
		return best_pt
	end
	run.barrier_cache = {pos = nil, from = pos, until_t = t + 0.30}
	return nil
end

-- Advance up to the closed blue backstage barrier and hold calmly once there,
-- while reacting within ~0.3s the instant the barrier drops / room opens!
-- Fast cached tracker for R'shan (npc_dota_cosmic_roshan), who is invulnerable (invisible to fight.enemies)
-- and insta-kills any hero within 400u! Returns (npc, pos, dist) or (nil, nil, math.huge).
function plates.find_roshan(hero)
	if not hero then return nil, nil, math.huge end
	local t = now()
	local pos = Entity.GetAbsOrigin(hero)
	local rc = run.roshan_cache
	if rc and t < rc.until_t then
		local rn = rc.npc
		if rn and Entities.Contains(rn) and Entity.IsAlive(rn) and not Entity.IsDormant(rn) then
			local rp = Entity.GetAbsOrigin(rn)
			if rp then return rn, rp, (rp - pos):Length2D() end
		end
		return nil, nil, math.huge
	end
	local found = nil
	for _, n in ipairs(fight.world()) do
		if n ~= hero and Entity.IsAlive(n) and not Entity.IsDormant(n) and not NPC.IsHero(n) then
			local nm = (NPC.GetUnitName(n) or ""):lower()
			if nm == "npc_dota_cosmic_roshan" or (nm:find("roshan", 1, true) and not Entity.IsSameTeam(hero, n)) then
				found = n
				break
			end
		end
	end
	run.roshan_cache = {npc = found, until_t = t + 0.25}
	if found then
		local rp = Entity.GetAbsOrigin(found)
		if rp then return found, rp, (rp - pos):Length2D() end
	end
	return nil, nil, math.huge
end

-- Compute a safe sprint point that curves around R'shan's 400u insta-kill grab ring (560u buffer)
-- while keeping progress toward `goal` (the backstage exit). Returns nil if direct path to `goal` is already clear.
local function roshan_open(x,y,z,t)
	return GridNav.IsTraversable(Vector(x,y,z)) and not NAV.wall_blocked_xy(x,y,t)
		and not NAV.tree_blocked_pt(x,y,64)
end

function plates.roshan_escape_pt(pos, goal, rpos)
	if not (pos and rpos) then
		run.roshan_steer = nil
		return nil
	end
	local rdist = (rpos - pos):Length2D()
	if rdist >= (goal and 920 or 760) then
		run.roshan_steer = nil
		return nil
	end
	local z = pos.z
	local t=now()
	local ux, uy, glen = 0, 0, 0
	if goal then
		local gdx, gdy = goal.x - pos.x, goal.y - pos.y
		glen = math.sqrt(gdx * gdx + gdy * gdy)
		if glen > 1 then ux, uy = gdx / glen, gdy / glen end
	end
	-- If R'shan is BEHIND our course toward `goal` and the path ahead is open, sprint straight to the exit!
	if goal and glen > 1 and rdist > 1 then
		local frx, fry = (pos.x - rpos.x) / rdist, (pos.y - rpos.y) / rdist
		if (ux * frx + uy * fry) > 0.35 then
			local open_ahead = true
			local max_chk = math.min(320, glen)
			for i=1,math.ceil(max_chk/48) do
				local d_chk=math.min(i*48,max_chk)
				if not roshan_open(pos.x+ux*d_chk,pos.y+uy*d_chk,z,t) then
					open_ahead = false
					break
				end
			end
			if open_ahead then
				run.roshan_steer = nil
				return nil
			end
		end
	end
	-- Check whether moving straight toward `goal` enters R'shan's 490u danger disk
	local need_steer = rdist < 560
	if not need_steer and goal and glen > 1 then
		local rx, ry = rpos.x - pos.x, rpos.y - pos.y
		local proj = rx * ux + ry * uy
		if proj > 0 and proj < math.min(glen, 780) then
			local perp = math.abs(rx * (-uy) + ry * ux)
			if perp < 490 then need_steer = true end
		end
	end
	if not need_steer then
		run.roshan_steer = nil
		return nil
	end
	-- Heading hysteresis: keep the committed evasion vector for 0.55s while it stays clear and safe (min_r >= 430)
	local st = run.roshan_steer
	if st and (st.stage~=run.stage_start_at or st.encounter~=run.encounter or t<(st.last_t or 0)) then st=nil end
	if st and st.pt and t < st.until_t then
		local sdx, sdy = st.pt.x - pos.x, st.pt.y - pos.y
		local sdist = math.sqrt(sdx * sdx + sdy * sdy)
		if sdist > 120 then
			local sux, suy = sdx / sdist, sdy / sdist
			local ok_st, min_r_st = true, math.huge
			for i=1,math.ceil(sdist/48) do
				local dist_r=math.min(sdist,i*48)
				local tx, ty = pos.x + sux * dist_r, pos.y + suy * dist_r
				if not roshan_open(tx,ty,z,t) then
					ok_st = false
					break
				end
				local rd = math.sqrt((tx - rpos.x) ^ 2 + (ty - rpos.y) ^ 2)
				if rd < min_r_st then min_r_st = rd end
			end
			if ok_st and min_r_st >= 460 and (not goal or (st.pt-goal):Length2D()<glen+70) then
				return st.pt
			end
		end
	end
	local prev_dx, prev_dy = nil, nil
	if st and st.dx and (t - (st.last_t or 0)) < 1.6 then
		prev_dx, prev_dy = st.dx, st.dy
	end
	local base_a = goal and math.atan(goal.y - pos.y, goal.x - pos.x) or math.atan(pos.y - rpos.y, pos.x - rpos.x)
	local best_pt, best_sc, best_ca, best_sa = nil, -math.huge, nil, nil
	for k = 0, 15 do
		local a = base_a + k * (math.pi / 8)
		local ca, sa = math.cos(a), math.sin(a)
		local reach = 0
		local min_r = math.huge
		for dist_r = 48, 480, 48 do
			local tx, ty = pos.x + ca * dist_r, pos.y + sa * dist_r
			if not roshan_open(tx,ty,z,t) then break end
			local rd = math.sqrt((tx - rpos.x) ^ 2 + (ty - rpos.y) ^ 2)
			if rd < min_r then min_r = rd end
			reach = dist_r
		end
		if reach >= 160 then
			local fx, fy = pos.x + ca * reach, pos.y + sa * reach
			local end_r = math.sqrt((fx - rpos.x) ^ 2 + (fy - rpos.y) ^ 2)
			local g_gain = goal and ((goal - pos):Length2D() - math.sqrt((goal.x - fx) ^ 2 + (goal.y - fy) ^ 2)) or 0
			-- Strongly prioritize staying outside R'shan's 480u lethal grab zone, smooth heading continuity, and exit progress!
			-- Grab range is 400. Prefer the shortest tangent with clearance
			-- over an attractive retreat that runs away from the waypoint.
			local sc = math.min(end_r, 850) * 2.4 + math.min(min_r, 620) * 1.6 + g_gain * 1.85 + reach * 0.35
			if goal and glen>1 then
				sc=math.min(end_r,640)*1.5+math.min(min_r,540)*1.8+g_gain*3.1+reach*0.25
				if g_gain< -70 then sc=sc-480 end
			end
			if min_r < 460 then sc = sc - 1800 - (460-min_r)*6 end
			if prev_dx then
				local dot_p = ca * prev_dx + sa * prev_dy
				if dot_p >= 0 then
					sc = sc + dot_p * 420
				else
					sc = sc - 850 + dot_p * 250
				end
			end
			if sc > best_sc then
				best_sc = sc
				best_pt = Vector(fx, fy, z)
				best_ca, best_sa = ca, sa
			end
		end
	end
	if not best_pt then
		run.roshan_steer = nil
		return nil
	end
	local final_pt = plates.nudge_center(best_pt) or best_pt
	if (final_pt-rpos):Length2D()<460 or (final_pt-best_pt):Length2D()>75 then final_pt=best_pt end
	run.roshan_steer = {stage=run.stage_start_at, encounter=run.encounter, pt = final_pt, dx = best_ca, dy = best_sa, until_t = t + 0.55, last_t = t}
	return final_pt
end

-- True once backstage interior interaction (shop/event NPC/chest) is already completed in this airlock,
-- meaning the blue entrance barrier is definitely open and any remaining walk is toward the exit plates.
function plates.backstage_interior_done()
	if not run.in_airlock then return false end
	if run.shop_closed and run.airlock_at and run.shop_closed >= run.airlock_at - 1 then
		return true
	end
	if run.shop_finishes and next(run.shop_finishes) ~= nil then
		return true
	end
	if run.talked and next(run.talked) ~= nil then
		return true
	end
	local obj = run.objectives
	if obj and run.airlock_at and (now() - run.airlock_at) > 1.5
		and (obj.GoShopping == true or obj.TalkToEventNPC == true or obj.OpenEliteChest == true) then
		return true
	end
	return false
end

function plates.step_to_barrier(hero, entry_ref)
	if not hero then return false end
	local t = now()
	local pos = Entity.GetAbsOrigin(hero)
	-- A plate/button walk is in progress: never yank the hero back to the barrier line mid-walk —
	-- this was the plate_go <-> barrier ping-pong (hero sprinting 900u apart targets every ~1s).
	-- The plate objective or the walk itself ends first; the barrier resumes afterwards.
	if run.task == "plate" or run.task == "plate_go" then return false end
	-- Once interior backstage tasks (shop/NPC/chest) are already done, the blue entry barrier is open:
	-- never lock in task "barrier" — let explore_corridor advance toward the exit pressure plates!
	if plates.backstage_interior_done() then
		run.barrier_locked, run.barrier_tgt, run.barrier_walk_since = nil, nil, nil
		return false
	end
	-- Fast wake-up: if any visible teammate already pushed clearly further past us away from entry, barrier is OPEN!
	local peers = plates.ally_info(hero)
	local my_de = entry_ref and (pos - entry_ref):Length2D() or 0
	for _, pe in ipairs(peers) do
		if pe.pos and entry_ref and (pe.pos - entry_ref):Length2D() > my_de + 220 and (pe.pos - pos):Length2D() > 180 then
			run.barrier_locked, run.barrier_cache, run.barrier_walk_since, run.wall_cells = nil, nil, nil, nil
			return false
		end
	end
	local bspot = plates.barrier_wait_spot(hero, entry_ref)
	if not bspot then
		run.barrier_locked, run.barrier_walk_since = nil, nil
		return false
	end
	local bl = run.barrier_locked
	-- Unlock ONLY when the barrier frontier actually advanced FURTHER away from entry_ref by >160u
	-- (ignores 1-cell diagonal BFS jitter like -8864,-12640 <-> -8992,-12768 that caused back-and-forth pacing!)
	if bl and bl.spot then
		local new_de = entry_ref and (bspot - entry_ref):Length2D() or (bspot - pos):Length2D()
		local old_de = entry_ref and (bl.spot - entry_ref):Length2D() or 0
		if (entry_ref and new_de > old_de + 160) or ((not entry_ref) and (bspot - bl.spot):Length2D() > 210) then
			run.barrier_locked, run.barrier_walk_since, run.progress, run.wall_cells = nil, nil, nil, nil
			bl = nil
		end
	end
	if bl and t >= bl.until_t then
		-- Lock timer expired: clear stale stall progress so hero genuinely retries walking before locking again!
		run.barrier_locked, run.barrier_walk_since, run.progress = nil, nil, nil
		bl = nil
	end
	if bl and t < bl.until_t and (bl.pos - pos):Length2D() < 130 then
		set_task("barrier")
		return true
	end
	local bd = (bspot - pos):Length2D()
	if bd <= 112 then
		run.explore_pt = nil
		run.barrier_locked = {pos = Vector(pos.x, pos.y, pos.z), spot = bspot, until_t = t + 2.0}
		run.barrier_walk_since, run.progress = nil, nil
		if NPC.IsRunning(hero) and t >= (run.curtain_hold_t or 0) then
			run.curtain_hold_t = t + 0.60
			run.last_move, run.path = nil, nil
			order(ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)
		end
		set_task("barrier")
		return true
	end
	-- Keep current barrier target unless the frontier genuinely advanced much deeper (>220u further from entry)
	-- (prevents left<->right oscillation between symmetric ends of a closed vestibule hallway).
	if run.barrier_tgt and entry_ref and GridNav.IsTraversable(run.barrier_tgt)
		and (run.barrier_tgt - pos):Length2D() <= 1250 then
		local td = (run.barrier_tgt - entry_ref):Length2D()
		local nd = (bspot - entry_ref):Length2D()
		if nd <= td + 220 then
			bspot = run.barrier_tgt
			bd = (bspot - pos):Length2D()
		end
	end
	run.barrier_tgt = bspot
	if bd <= 1250 then
		if run.task ~= "barrier" or not run.barrier_walk_since then
			run.barrier_walk_since = t
			run.progress = nil
		end
		local moved_from_entry = (not entry_ref) or (my_de >= 140)
		if t - run.barrier_walk_since >= 1.5 and stalled(pos, bspot, 1.5) then
			if moved_from_entry then
				-- Hero physically hit the blue energy barrier: hold cleanly instead of pacing!
				run.barrier_locked = {pos = Vector(pos.x, pos.y, pos.z), spot = bspot, until_t = t + 2.0}
				run.barrier_walk_since, run.progress = nil, nil
				run.explore_pt = nil
				if NPC.IsRunning(hero) and t >= (run.curtain_hold_t or 0) then
					run.curtain_hold_t = t + 0.60
					run.last_move, run.path = nil, nil
					order(ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)
				end
				set_task("barrier")
				return true
			end
			return false
		end
		if not bspot then return false end
		set_task("barrier")
		if bd <= 165 then move_to(bspot, false) else walk_to(bspot, false) end
		return true
	end
	return false
end

function plates.explore_corridor(hero)
	-- Also usable from the EXIT arch (in_vestibule) so we never AFK-idle at the open doorway
	if not hero or (not run.in_airlock and not run.in_vestibule) then return false end
	local t = now()
	local pos = Entity.GetAbsOrigin(hero)
	-- Stand STILL once on/settled at a ready plate or airlock is active; otherwise stage right up at the blue barrier!
	local peers, ready = plates.ally_info(hero)
	-- Idle-on-plate only inside an AIRLOCK (ready/plate logic); at an EXIT arch we march in instead
	if run.in_airlock and (ready[1] or run.plate_settled or (run.airlock and Entities.Contains(run.airlock))) then
		run.explore_pt = nil
		set_task("wait", "backstage")
		return true
	end
	-- While waiting behind the closed blue backstage barrier for teammates, walk right up to the barrier line
	if plates.step_to_barrier(hero, run.airlock_entry) then return true end
	local post_shop = plates.backstage_interior_done()
	local max_steps = (post_shop or wants("StandOnPressurePlate")) and 6 or 2
	if (run.explore_steps or 0) >= max_steps then
		local any_near_ally = false
		for _, pe in ipairs(peers) do
			if (pe.pos - pos):Length2D() <= 1600 then any_near_ally = true break end
		end
		if any_near_ally or (run.airlock_at and t - run.airlock_at >= 14) then
			run.explore_pt = nil
			set_task("wait", "backstage")
			return true
		end
	end
	local entry = run.airlock_entry
	local ep = run.explore_pt
	if ep and (ep.pos - pos):Length2D() <= 140 then
		-- Reached explore waypoint smoothly: chain next deeper hop without stalling for 3s!
		run.explore_pt = nil
		if run.explore_next and run.explore_next > t + 0.35 then
			run.explore_next = t + 0.35
		end
		ep = nil
	end
	if ep and t < ep.until_t and (ep.pos - pos):Length2D() > 140 then
		if ep.last_d and (ep.pos - pos):Length2D() > ep.last_d - 40 and t - ep.last_t > 2.4 then
			-- Stuck walking toward exploration point: stamp wall and pick a fresh direction
			local dd = (ep.pos - pos):Length2D()
			local ux, uy = (ep.pos.x - pos.x) / math.max(dd, 1), (ep.pos.y - pos.y) / math.max(dd, 1)
			learn_wall_cell(pos.x + ux * 85, pos.y + uy * 85, 35)
			run.explore_pt = nil
		else
			local cur_d = (ep.pos - pos):Length2D()
			if not ep.last_d or cur_d < ep.last_d - 40 then ep.last_d, ep.last_t = cur_d, t end
			set_task("explore")
			walk_to(ep.pos, false)
			return true
		end
	end
	-- Only explore when we still haven't walked far from entrance OR haven't explored recently
	if run.explore_next and t < run.explore_next then
		set_task("wait", "backstage")
		return true
	end
	run.explore_next = t + 4.0
	run.explore_steps = (run.explore_steps or 0) + 1
	local sx, sy = NAV.cell_of(pos.x), NAV.cell_of(pos.y)
	local q = {{sx, sy, 0}}
	local vis_map = {[NAV.grid_key(sx, sy)] = true}
	local best_pt, best_sc = nil, -math.huge
	local cells = run.wall_cells
	local z = pos.z
	local head = 1
	local dirs = {{1,0},{-1,0},{0,1},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1}}
	while head <= #q and head <= 220 do
		local cur = q[head]
		head = head + 1
		local cx, cy, dist = cur[1], cur[2], cur[3]
		if dist >= 5 and dist <= 18 then
			local wx, wy = (cx + 0.5) * NAV.GRID, (cy + 0.5) * NAV.GRID
			local wv = Vector(wx, wy, z)
			local skip = plates.is_old_point(wv, 320)
				or (run.explore_prev and (wv - run.explore_prev):Length2D() < 340)
			if not skip and run.bad_airlock_npcs then
				for _, r in pairs(run.bad_airlock_npcs) do
					if t < r.until_t and r.pos and (wx - r.pos.x) ^ 2 + (wy - r.pos.y) ^ 2 < 420 * 420 then
						skip = true; break
					end
				end
			end
				if not skip then
				local sc = dist * 42
				if entry then sc = sc + (wv - entry):Length2D() * 0.9 end
				-- Prefer the room INTERIOR over backtracking into the arena we just left
				if run.safe then sc = sc + math.min(420, (wv - run.safe):Length2D() * 0.10) end
				local pv = plates.point_visible(wv)
				if pv == true then sc = sc + 350 elseif pv == false then sc = sc - 180 end
				if sc > best_sc then best_sc, best_pt = sc, wv end
			end
		end
		if dist < 18 then
			for _, dv in ipairs(dirs) do
				local nx, ny = cx + dv[1], cy + dv[2]
				local nk = NAV.grid_key(nx, ny)
				if not vis_map[nk] and not NAV.wall_cell_blocked(cells, nk, t) then
					local nv = Vector((nx + 0.5) * NAV.GRID, (ny + 0.5) * NAV.GRID, z)
					if GridNav.IsTraversable(nv) then
						vis_map[nk] = true
						q[#q + 1] = {nx, ny, dist + 1}
					end
				end
			end
		end
	end
	if best_pt and (best_pt - pos):Length2D() > 260 then
		-- Stop oscillating back and forth once we're already far inside and everything is visited
		local need_exit_plates = post_shop and wants("StandOnPressurePlate")
		local min_gain = need_exit_plates and -120 or 140
		if entry and (best_pt - entry):Length2D() < (pos - entry):Length2D() + min_gain and (pos - entry):Length2D() > 850 then
			return false
		end
		run.explore_prev = Vector(pos.x, pos.y, pos.z)
		run.explore_pt = {pos = best_pt, until_t = t + 5.5, last_d = (best_pt - pos):Length2D(), last_t = t}
		set_task("explore")
		walk_to(best_pt, false)
		log("airlock: exploring open corridor", string.format("%.0f,%.0f", best_pt.x, best_pt.y))
		return true
	end
	return false
end

-- The next corner on the walking path to `goal`. Tracks sequential index `c.idx` and checks
-- `clear_line` so winding corridors never jump across a thin partition to another lane.
---@param pos Vector
---@param goal Vector
---@return Vector
-- No route at all (closed backstage barrier/curtain, a void gap): never order the raw goal straight
-- through it. Creep along the line as far as the ground allows and hold there — like a player walking
-- up to a shut door — instead of charging into the gap and dying in the hazard/edge damage.
-- Returns pos itself when already at the blockage, i.e. "hold, don't move".
local function creep_toward(pos, goal, max_dist)
	local dx, dy = goal.x - pos.x, goal.y - pos.y
	local len = math.max(1, math.sqrt(dx * dx + dy * dy))
	local ux, uy = dx / len, dy / len
	local walls = run.wall_cells
	local t = now()
	local best = nil
	local limit = math.min(len, max_dist or 1500)
	for d = 0, limit, 30 do
		local cx, cy = pos.x + ux * d, pos.y + uy * d
		if not plates.traversable_xyz(cx, cy, pos.z, 64) then break end
		if walls and not run.backstage_since and NAV.wall_cell_blocked(walls, NAV.grid_key(NAV.cell_of(cx), NAV.cell_of(cy)), t) then break end
		best = Vector(cx, cy, pos.z)
	end
	return best
end

local function keep_waypoint(goal,pos,t,native)
	run.nav_stick={goal=goal,pos=pos,until_t=t+1.8,native=native,walls=run.wall_version or 0,
		stage=run.stage_start_at,encounter=run.encounter,exit=run.backstage_since}
end

local pick_skirt_detour

local function waypoint(pos, goal)
	NAV.refresh_trees()
	local t = now()
	local wd_act = run.walk_detour
	if wd_act and t < wd_act.until_t and (wd_act.goal - goal):Length2D() < 340
		and (wd_act.pt - pos):Length2D() > 85 and plates.clear_line_wide(pos, wd_act.pt, 22) then
		return wd_act.pt
	end
	-- Sticky waypoint: keep committing to the previously chosen intermediate point instead of
	-- re-picking every frame (route flip-flops made the hero spin around gates / alternate orders).
	-- Accept clear_line (not only wide) so narrow island bridges never discard a valid sticky waypoint!
	local stick = run.nav_stick
	if stick and (stick.walls~=(run.wall_version or 0) or stick.stage~=run.stage_start_at
		or stick.encounter~=run.encounter or stick.exit~=run.backstage_since) then
		stick,run.nav_stick=nil,nil
	end
	if stick and t < stick.until_t and (stick.goal - goal):Length2D() < 120
		and (stick.pos - pos):Length2D() > 60
		and (plates.clear_line_wide(pos, stick.pos, 20) or clear_line(pos, stick.pos) or stick.native) then
		return stick.pos
	end
	if stick and not (stick.native or clear_line(pos, stick.pos)) then run.nav_stick = nil end
	-- Final hop straight at the goal when it's both close and wide-clear (open exit arch / door):
	-- uses hull-width clearance so we never cut straight into a wooden fence corner!
	if (pos-goal):Length2D()<=900 and plates.clear_line_wide(pos,goal,26) then
		-- The exit planner already supplied the destination beyond the arch.
		return goal
	end
	local c = NAV.ensure_path(pos, goal, false)
	local points = c.points
	if not points or #points == 0 then
		-- Open-gate rush across dynamic curtains/ramps (e.g. bonus_tight_rope exit):
		-- if static GridNav is split, hand straight off to Dota's native engine pathfinder instead of
		-- alternating creep_toward <-> backward pick_skirt_detour in a circle!
		if run.backstage_since then
			local snapped = NAV.snap_goal_traversable(pos, goal, 480)
			keep_waypoint(goal,snapped,t,true)
			return snapped
		end
		local creep = creep_toward(pos, goal, 1500)
		local creep_d = creep and (creep - pos):Length2D() or 0
		if (not run.in_airlock) and (goal - pos):Length2D() > 320
			and ((not creep) or ((creep - goal):Length2D() > 320 and creep_d < 280)) then
			local sk = pick_skirt_detour(pos, goal, run.detour_side or 1)
			if sk and (sk - pos):Length2D() > 70 then
				sk = plates.nudge_center(sk)
				keep_waypoint(goal,sk,t,false)
				return sk
			end
		end
		if creep and creep_d > 70 then return plates.nudge_center(creep) end
		return pos
	end
	local idx = math.max(1, math.min(#points, c.idx or 1))
	while idx < #points do
		local dp = (points[idx] - pos):Length2D()
		if dp < 55 or (dp < 115 and plates.clear_line_wide(pos, points[idx + 1], 24)) then
			idx = idx + 1
		else
			break
		end
	end
	-- Advance sequentially only to corners we can walk to with full hero hull clearance
	local look_end = math.min(#points, idx + 8)
	local pick_idx = nil
	for i = idx, look_end do
		if plates.clear_line_wide(pos, points[i], 26) then
			pick_idx = i
		elseif pick_idx then
			break
		end
	end
	if not pick_idx then
		for i = idx, look_end do
			if clear_line(pos, points[i]) then
				pick_idx = i
			elseif pick_idx then
				break
			end
		end
	end
	-- Off the cached lane (knockback / sidestep around a corner): rebuild, but never hammer A*
	-- when the previous lookup already failed (`points` empty).
	if not pick_idx and t - (c.built_at or 0) >= 0.45 then
		c = NAV.ensure_path(pos, goal, true)
		points = c.points
		if not points or #points == 0 then
			if run.backstage_since then
				local snapped = NAV.snap_goal_traversable(pos, goal, 480)
				keep_waypoint(goal,snapped,t,true)
				return snapped
			end
			local creep = creep_toward(pos, goal, 1500)
			local creep_d = creep and (creep - pos):Length2D() or 0
			if (not run.in_airlock) and (goal - pos):Length2D() > 320
				and ((not creep) or ((creep - goal):Length2D() > 320 and creep_d < 280)) then
				local sk = pick_skirt_detour(pos, goal, run.detour_side or 1)
				if sk and (sk - pos):Length2D() > 70 then
					sk = plates.nudge_center(sk)
					keep_waypoint(goal,sk,t,false)
					return sk
				end
			end
			if creep and creep_d > 70 then return plates.nudge_center(creep) end
			return pos
		end
		idx = 1
		while idx < #points do
			local dp = (points[idx] - pos):Length2D()
			if dp < 55 or (dp < 115 and plates.clear_line_wide(pos, points[idx + 1], 24)) then
				idx = idx + 1
			else
				break
			end
		end
		for i = idx, math.min(#points, idx + 6) do
			if plates.clear_line_wide(pos, points[i], 24) then pick_idx = i elseif pick_idx then break end
		end
		if not pick_idx then
			for i = idx, math.min(#points, idx + 6) do
				if clear_line(pos, points[i]) then pick_idx = i elseif pick_idx then break end
			end
		end
	end
	local use_idx = pick_idx or idx
	-- On native multi-island paths where clear_line fails across a curved bridge/ramp, pick a point ~420-680u ahead
	-- along the native polyline so Dota's engine walks smoothly across the bridge instead of jittering!
	if c.native and not pick_idx then
		for i = idx, math.min(#points, idx + 8) do
			local dp = (points[i] - pos):Length2D()
			if dp >= 320 and dp <= 760 then
				use_idx = i
				break
			end
		end
	end
	c.idx = use_idx
	local chosen = (use_idx == #points) and points[use_idx] or plates.nudge_center(points[use_idx])
	if (chosen - pos):Length2D() < 48 and use_idx < #points then
		use_idx = use_idx + 1
		c.idx = use_idx
		chosen = (use_idx == #points) and points[use_idx] or plates.nudge_center(points[use_idx])
	end
	keep_waypoint(goal,chosen,t,c.native==true)
	return chosen
end

-- Pick the cleanest open lateral detour point when direct/A* movement stalls at a cliff, chasm, tree, or fence
-- (scores rays at ±35°..±145° by clear walkable reach, open floor area at tip, and progress toward goal).
pick_skirt_detour = function(pos, goal, prefer_side)
	local base_a = math.atan(goal.y - pos.y, goal.x - pos.x)
	local side = prefer_side or 1
	local offsets = {0.65, 1.05, 1.48, 1.92, 2.35}
	local best_pt, best_sc = nil, -math.huge
	local z = pos.z
	local cells = run.wall_cells
	local t = now()
	for _, sgn in ipairs({side, -side}) do
		for _, off in ipairs(offsets) do
			local a = base_a + sgn * off
			local ca, sa = math.cos(a), math.sin(a)
			local reach = 0
			for dist_r = 64, 480, 48 do
				local tx, ty = pos.x + ca * dist_r, pos.y + sa * dist_r
				if not plates.traversable(Vector(tx, ty, z), 66)
					or (cells and NAV.wall_cell_blocked(cells, NAV.grid_key(NAV.cell_of(tx), NAV.cell_of(ty)), t)) then
					break
				end
				reach = dist_r
			end
			if reach >= 160 then
				local fx, fy = pos.x + ca * reach, pos.y + sa * reach
				-- Measure open floor around the ray tip (favors wide lanes around statues/trees over cliff ledges)
				local open_tip = 0
				for k = 0, 7 do
					local ka = k * 0.78539816
					if plates.traversable(Vector(fx + math.cos(ka) * 112, fy + math.sin(ka) * 112, z), 66) then
						open_tip = open_tip + 1
					end
				end
				-- Bonus if from the tip we can advance toward goal (turning the corner past the chasm/statue/tree!)
				local fwd = 0
				local gdx, gdy = goal.x - fx, goal.y - fy
				local gd = math.max(1, math.sqrt(gdx * gdx + gdy * gdy))
				local gcx, gcy = gdx / gd, gdy / gd
				for fd = 64, 320, 64 do
					if plates.traversable(Vector(fx + gcx * fd, fy + gcy * fd, z), 66) then
						fwd = fd
					else
						break
					end
				end
				local d_now_sk = (goal - pos):Length2D()
				local d_tip_sk = math.sqrt((goal.x - fx) ^ 2 + (goal.y - fy) ^ 2)
				local gain_sk = d_now_sk - d_tip_sk
				local back_pen = off > 1.55 and -280 or 0
				local sc = reach * 1.15 + open_tip * 68 + fwd * 1.35 + gain_sk * 1.60 + back_pen + (sgn == side and 45 or 0) - off * 55
				if sc > best_sc then
					best_sc = sc
					best_pt = Vector(fx, fy, z)
				end
			end
		end
	end
	return best_pt
end

-- Waves can alternate between two enemies on opposite sides of the
-- same fence. The target-specific movement timer then never expires.
-- Sample real displacement only while the normal attack approach owns
-- movement. Use one visible point on the map route before reselecting.
function plates.approach_lane(hero,pos,goal,anchor,t)
	if not goal or (goal-pos):Length2D()<420 or run.backstage_since or run.in_airlock
		or shared.dc_dodger_pending or shared.dc_spotlight_active or t<(shared.dodge_until or 0)+0.25
		or NPC.IsStunned(hero) or NPC.IsChannellingAbility(hero) then
		run.approach_watch=nil
		return
	end
	local a=run.approach_watch
	if not a or a.enc~=run.encounter or a.hero~=hero or t<a.last or t-a.last>0.62 then
		run.approach_watch={enc=run.encounter,hero=hero,from=pos,since=t,last=t,goal=goal}
		return
	end
	a.last=t
	if a.pt then
		local left=(pos-a.pt):Length2D()
		if left>75 and t<a.expires and ((goal-a.goal):Length2D()<990 or (a.pt-goal):Length2D()<(pos-goal):Length2D())
			and plates.clear_line_wide(pos,a.pt,20)
			and (not shared.danger_at or (shared.danger_at(a.pt.x,a.pt.y) or 0)<=0) then
			return a.pt
		end
		a.pt,a.from,a.since=nil,pos,t
		return
	end
	local moved=(pos-a.from):Length2D()
	if moved>370 or ((a.from-goal):Length2D()-(pos-goal):Length2D()>250 and moved>250) then
		a.from,a.since,a.goal=pos,t,goal
		return
	end
	if t-a.since<1.55 then return end
	local function usable(p)
		if not p then return end
		local d=(p-pos):Length2D()
		if d<195 or d>640 or (a.rejected and (p-a.rejected):Length2D()<105)
			or not plates.clear_line_wide(pos,p,20) then return end
		if shared.danger_at and (shared.danger_at(p.x,p.y) or 0)>0 then return end
		return p
	end
	local function on_route(dest)
		if not dest or (dest-pos):Length2D()<360 then return end
		local pts=GridNav.BuildPath(pos,dest,false)
		local best
		for _,p in ipairs(pts or {}) do
			local d=(p-pos):Length2D()
			if d>640 then
				local s=math.min(1,420/d)
				if not best then best=usable(Vector(pos.x+(p.x-pos.x)*s,pos.y+(p.y-pos.y)*s,pos.z)) end
				break
			end
			if usable(p) then best=p end
		end
		return best
	end
	a.from,a.since,a.goal=pos,t,goal
	local route=anchor or run.exit_last
	local pt=on_route(goal) or on_route(route)
	if not pt then
		a.side=-(a.side or 1)
		pt=usable(pick_skirt_detour(pos,goal,a.side))
	end
	if not pt then return end
	run.walk_direct,run.walk_detour,run.nav_stick,run.walk_osc,run.path=nil,nil,nil,nil,nil
	a.pt,a.rejected=pt,pt
	a.expires=t+math.max(0.9,math.min(1.95,(pt-pos):Length2D()/math.max(160,NPC.GetMoveSpeed(hero) or 300)+0.30))
	log("approach detour",string.format("%.0f,%.0f via %.0f,%.0f",pos.x,pos.y,pt.x,pt.y))
	return pt
end

-- Follows the path; on stall without mobs/dodge, stamps a 3-cell wall arc and re-routes via A*,
-- GridNav.BuildPath, or a tangential skirt around chasms/cliffs/props (instead of blindly clicking into the cliff!).
walk_to = function(goal, attack_move)
	local hero = Heroes.GetLocal()
	if not hero or not goal then return end
	local pos = Entity.GetAbsOrigin(hero)
	local t = now()

	-- Active tangential detour around a cliff/chasm/statue: abort early if reached or stalled
	local dt = run.walk_detour
	if dt then
		if t >= dt.until_t or (dt.goal - goal):Length2D() > 340 or (dt.pt - pos):Length2D() < 115 then
			run.walk_detour = nil
			run.path = nil
		else
			if t - dt.chk_t > 1.25 then
				local dm = math.sqrt((pos.x - dt.chk_x) ^ 2 + (pos.y - dt.chk_y) ^ 2)
				if dm < 38 and not NPC.IsStunned(hero) then
					run.walk_detour = nil
					run.detour_side = -(dt.side or 1)
					run.path = nil
				else
					dt.chk_x, dt.chk_y, dt.chk_t = pos.x, pos.y, t
				end
			end
			if run.walk_detour then
				move_to(dt.pt, attack_move)
				return
			end
		end
	end

	-- Active native-engine direct walk (narrow bridges / complex multi-corner arenas):
	-- keep extending while the hero is actively moving, so we NEVER abort a working native route after 2.5s!
	local wd = run.walk_direct
	if wd and t < wd.until_t and (wd.goal - goal):Length2D() < 280 then
		local cur_d = (goal - pos):Length2D()
		if not wd.best_d or cur_d < wd.best_d - 55 then
			wd.best_d = cur_d
			wd.prog_t = t
		end
		local target_pt = wd.pt or goal
		if wd.pt and (wd.pt - pos):Length2D() < 240 then
			-- Reached intermediate bridge checkpoint: advance smoothly straight toward the real goal
			wd.pt = NAV.snap_goal_traversable(pos, goal, 480)
			target_pt = wd.pt
			wd.until_t = t + 3.0
		end
		if t - (wd.chk_t or t) > 1.35 then
			local dm = math.sqrt((pos.x - (wd.chk_x or pos.x)) ^ 2 + (pos.y - (wd.chk_y or pos.y)) ^ 2)
			local drifting_away = cur_d > (wd.best_d or cur_d) + 95 or (t - (wd.prog_t or t)) > 2.6
			if (dm < 38 or drifting_away) and not NPC.IsStunned(hero) then
				run.walk_direct = nil
				local dside = -(run.detour_side or 1)
				run.detour_side = dside
				local sk = pick_skirt_detour(pos, goal, dside)
				if sk then
					run.walk_detour = {goal = goal, pt = sk, side = dside, until_t = t + 3.2, chk_x = pos.x, chk_y = pos.y, chk_t = t}
					move_to(sk, attack_move)
					return
				end
			else
				wd.chk_x, wd.chk_y, wd.chk_t = pos.x, pos.y, t
				-- Progressing cleanly: extend native route TTL only while actually closing toward goal!
				if cur_d > 260 and cur_d <= (wd.best_d or cur_d) + 45 and (t - (wd.prog_t or t)) <= 2.4 then
					wd.until_t = t + 2.8
				end
			end
		end
		if run.walk_direct then
			move_to(target_pt, attack_move)
			return
		end
	else
		run.walk_direct = nil
	end

	-- Anti-oscillation (island ping-pong) watchdog: if hero bounces inside a 540u area for 2.2s without
	-- closing toward a distant goal (>450u), clear learned walls/detours and hand off to Dota's native engine
	-- pathfinder (auto-extending while moving) so we smoothly cross narrow island bridges & multi-corner arenas.
	local d_goal_now = (goal - pos):Length2D()
	if d_goal_now > 450 and not NPC.IsStunned(hero) and t >= (shared.dodge_until or 0) + 0.6 then
		local osc = run.walk_osc
		if not osc or (osc.goal - goal):Length2D() > 260 or d_goal_now < (osc.best_d - 220) then
			run.walk_osc = {goal = goal, x = pos.x, y = pos.y, best_d = d_goal_now, t = t}
		elseif t - osc.t >= 2.2 and not (run.walk and (run.walk.stalls or 0)>0 and t-run.walk.t<1.6) and math.sqrt((pos.x - osc.x) ^ 2 + (pos.y - osc.y) ^ 2) < 540 then
			run.walk_osc = {goal = goal, x = pos.x, y = pos.y, best_d = d_goal_now, t = t + 1.0}
			run.wall_cells, run.nav_stick, run.walk_detour, run.path = nil, nil, nil, nil
			run.wall_version = (run.wall_version or 0) + 1
			local snapped_g = NAV.snap_goal_traversable(pos, goal, 480)
			local engine_pt = snapped_g
			local bp = GridNav.BuildPath(pos, snapped_g, false)
			if bp and #bp >= 2 and d_goal_now <= 1200 then
				for _, bpt in ipairs(bp) do
					local bd = (bpt - pos):Length2D()
					if bd >= 480 and bd <= 950 then engine_pt = bpt break end
				end
			end
			run.walk_direct = {goal = goal, pt = engine_pt, until_t = t + 4.0, chk_x = pos.x, chk_y = pos.y, chk_t = t}
			log("walk: anti-oscillation -> native bridge route", string.format("%.0f,%.0f", engine_pt.x, engine_pt.y))
			move_to(engine_pt, attack_move)
			return
		end
	else
		run.walk_osc = nil
	end

	local w = run.walk
	if not w or (w.goal - goal):Length2D() > 160 or t - w.t > 3.2 then
		w = {goal = goal, x = pos.x, y = pos.y, t = t, stalls = 0}
		run.walk = w
	elseif t - w.t > 1.05 then
		local moved = math.sqrt((pos.x - w.x) ^ 2 + (pos.y - w.y) ^ 2)
		local holding = t < (run.hazard_hold or 0) + 1 or t < (shared.dodge_until or 0) + 1
		-- A diagonal click against a closed fence slides along it. Distance
		-- travelled may exceed 26 while the actual waypoint hardly gets closer.
		-- Compare with the commanded waypoint, not the exit beyond a bridge bend.
		local slide=false
		if run.task=="to_exit" and not run.backstage_since and w.next and moved>=26 and moved<165 then
			local previous=math.sqrt((w.next.x-w.x)^2+(w.next.y-w.y)^2)
			local remaining=(w.next-pos):Length2D()
			slide=remaining>180 and previous-remaining<math.min(40,moved*0.35)
		end
		if (moved < 26 or slide) and not holding and not NPC.IsStunned(hero) and (goal - pos):Length2D() > 140 then
			w.stalls = (w.stalls or 0) + 1
			run.nav_stick = nil
			local ahead = w.next or goal
			local dx, dy = ahead.x - pos.x, ahead.y - pos.y
			local len = math.max(1, math.sqrt(dx * dx + dy * dy))
			local ux, uy = dx / len, dy / len
			local x, y = pos.x + ux * 78, pos.y + uy * 78
			local mobs_ahead = #fight.enemies(hero, Vector(x, y, pos.z), 230)
			local open_n = 0
			for _, s in ipairs(NAV.STEPS) do
				if GridNav.IsTraversable(Vector(pos.x + s[1] * NAV.GRID, pos.y + s[2] * NAV.GRID, pos.z)) then
					open_n = open_n + 1
				end
			end
			local ally_near = false
			local team = Entity.GetTeamNum(hero)
			for _, u in ipairs(fight.world()) do
				if u ~= hero and Entity.IsAlive(u) and Entity.GetTeamNum(u) == team and NPC.IsHero(u)
					and (Entity.GetAbsOrigin(u) - Vector(x, y, pos.z)):Length2D() < 135 then
					ally_near = true
					break
				end
			end
			if mobs_ahead > 0 then
				-- narrow bridge/corridor blocked by mobs: clear the way instead of nudging into them
				attack_move = true
			elseif run.backstage_since or run.task == "sideshow" then
				-- Open-exit rush or minigame entry: only click raw goal directly when ALREADY close to the arch (<= 460u).
				-- Farther away (> 460u), route via a nudged BuildPath bend or tangential skirt so we NEVER slam into walls!
				local dist_g = (goal - pos):Length2D()
				if dist_g <= 460 and (not run.backstage_since or (t >= (run.exit_push_ban or 0) and clear_line(pos,goal))) then
					local ok_g = goal
					run.walk_direct = {goal = ok_g, until_t = t + 2.2, chk_x = pos.x, chk_y = pos.y, chk_t = t}
					run.path = nil
					log(run.backstage_since and "exit rush: direct engine route through the arch" or "sideshow: direct engine route")
					w.x, w.y, w.t = pos.x, pos.y, t
					move_to(ok_g, attack_move)
					return
				end
				-- Anti-flap: keep the skirt side while it gains ground; flip it only when its 3.5s window expires
				local dside
				local sk = run.skirt
				local dist_now = (goal - pos):Length2D()
				if sk and dist_now < (sk.best or dist_now) - 40 then
					sk.best, sk.until_t = dist_now, t + 3.5
				elseif not sk or t >= sk.until_t then
					local side = -((sk and sk.side) or run.detour_side or 1)
					sk = {side = side, until_t = t + 3.5, best = dist_now}
					run.skirt = sk
				end
				dside = sk.side
				run.detour_side = dside
				local detour_pt = nil
				local bp = GridNav.BuildPath(pos, goal, false)
				if bp and #bp >= 2 then
					for _, bpt in ipairs(bp) do
						local bd = (bpt - pos):Length2D()
						if bd >= 180 and bd <= 620 and clear_line(pos, bpt) then
							detour_pt = plates.nudge_center(bpt)
							break
						end
					end
					if not detour_pt then
						for _, bpt in ipairs(bp) do
							local bd = (bpt - pos):Length2D()
							if bd >= 180 and bd <= 620 then
								detour_pt = plates.nudge_center(bpt)
								break
							end
						end
					end
				end
				if not detour_pt or (detour_pt - pos):Length2D() < 120 then
					detour_pt = pick_skirt_detour(pos, goal, dside)
					if detour_pt then detour_pt = plates.nudge_center(detour_pt) end
				end
				run.path = nil
				w.x, w.y, w.t = pos.x, pos.y, t
				if detour_pt then
					run.walk_detour = {goal = goal, pt = detour_pt, side = dside, until_t = t + 2.4, chk_x = pos.x, chk_y = pos.y, chk_t = t}
					log("exit rush: wall skirt ->", string.format("%.0f,%.0f", detour_pt.x, detour_pt.y))
					move_to(detour_pt, attack_move)
					return
				end
				run.walk_direct = {goal = goal, until_t = t + 1.6, chk_x = pos.x, chk_y = pos.y, chk_t = t}
				move_to(goal, attack_move)
				return
			elseif open_n <= 2 or ally_near then
				-- truly narrow 1-tile bridge or ally bodyblock: brief engine route with stall watch
				run.walk_direct = {goal = goal, until_t = t + 2.4, chk_x = pos.x, chk_y = pos.y, chk_t = t}
				run.path = nil
				log("walk: narrow bridge, brief engine route")
				w.x, w.y, w.t = pos.x, pos.y, t
				move_to(goal, attack_move)
				return
			elseif w.stalls == 1 and open_n >= 4 then
				-- Stamp a small arc across the blocked tree/fence/cliff edge (short 8s TTL on timed stages)
				local ba = math.atan(uy, ux)
				local wttl = run.timed_stage and 8 or 40
				learn_wall_cell(pos.x + ux * 68, pos.y + uy * 68, wttl)
				learn_wall_cell(pos.x + ux * 108, pos.y + uy * 108, wttl)
				learn_wall_cell(pos.x + math.cos(ba + 0.65) * 76, pos.y + math.sin(ba + 0.65) * 76, math.min(wttl, 32))
				learn_wall_cell(pos.x + math.cos(ba - 0.65) * 76, pos.y + math.sin(ba - 0.65) * 76, math.min(wttl, 32))
				run.path = nil
				log("walk blocked at", string.format("%.0f,%.0f", x, y), "- marking arc & rerouting")
			else
				-- Open-gate rush: stop side-stepping, order the doorway itself (watchdog inside walk_direct aborts us back to skirts)
				if run.backstage_since and w.stalls >= 2 then
					local dist_g2 = (goal - pos):Length2D()
					local hp_now = hp_frac(hero)
					if dist_g2 <= 2600 and hp_now > 0.30 and not NPC.IsStunned(hero) and t >= (run.exit_push_ban or 0) and clear_line(pos,goal) then
						run.walk_direct = {goal = goal, until_t = t + 2.1, chk_x = pos.x, chk_y = pos.y, chk_t = t}
						run.path = nil
						log("exit: pushing through the open gate directly", string.format("dist=%.0f", dist_g2))
						w.x, w.y, w.t = pos.x, pos.y, t
						move_to(goal, attack_move)
						return
					end
				end
				-- Repeated stall (e.g. fence/chasm/statue, including Survive stages): try native BuildPath bend, else skirt laterally!
				learn_wall_cell(x, y, run.timed_stage and 8 or 40)
				run.path = nil
				-- Anti-flap: keep the skirt side while it gains ground; flip it only when its 3.5s window expires
				local dside
				local sk = run.skirt
				local dist_now = (goal - pos):Length2D()
				if sk and dist_now < (sk.best or dist_now) - 40 then
					sk.best, sk.until_t = dist_now, t + 3.5
				elseif not sk or t >= sk.until_t then
					local side = -((sk and sk.side) or run.detour_side or 1)
					sk = {side = side, until_t = t + 3.5, best = dist_now}
					run.skirt = sk
				end
				dside = sk.side
				run.detour_side = dside
				local detour_pt = nil
				local bp = GridNav.BuildPath(pos, goal, false)
				if bp and #bp >= 2 then
					local ga = math.atan(goal.y - pos.y, goal.x - pos.x)
					for _, bpt in ipairs(bp) do
						local bd = (bpt - pos):Length2D()
						if bd >= 160 and bd <= 560 then
							local da = math.abs(math.atan(math.sin(math.atan(bpt.y - pos.y, bpt.x - pos.x) - ga),
								math.cos(math.atan(bpt.y - pos.y, bpt.x - pos.x) - ga)))
							if da > 0.42 then detour_pt = plates.nudge_center(bpt) break end
						end
					end
				end
				detour_pt = detour_pt or pick_skirt_detour(pos, goal, dside)
				if detour_pt then
					detour_pt = plates.nudge_center(detour_pt)
					run.walk_detour = {goal = goal, pt = detour_pt, side = dside, until_t = t + 3.0, chk_x = pos.x, chk_y = pos.y, chk_t = t}
					log("walk: cliff/wall skirt ->", string.format("%.0f,%.0f", detour_pt.x, detour_pt.y))
					w.x, w.y, w.t = pos.x, pos.y, t
					move_to(detour_pt, attack_move)
					return
				end
				run.walk_direct = {goal = goal, until_t = t + 2.0, chk_x = pos.x, chk_y = pos.y, chk_t = t}
				w.x, w.y, w.t = pos.x, pos.y, t
				move_to(goal, attack_move)
				return
			end
		elseif moved >= 70 then
			w.stalls = 0
		end
		w.x, w.y, w.t = pos.x, pos.y, t
	end
	local step = waypoint(pos, goal)
	if (step - pos):Length2D() < 25 and (goal - pos):Length2D() > 140 then
		if run.backstage_since or run.task == "sideshow" then
			-- Custom A* returned our own feet (e.g. dynamic curtain just opened or narrow corridor bend):
			-- pick a nudged intermediate BuildPath point or tangential skirt; only click raw goal when near the arch (<= 520u)!
			local bp = GridNav.BuildPath(pos, goal, false)
			local pick_bp = nil
			if bp and #bp >= 2 then
				for _, bpt in ipairs(bp) do
					local bd = (bpt - pos):Length2D()
					if bd >= 140 and bd <= 620 then pick_bp = plates.nudge_center(bpt) break end
				end
				if not pick_bp then
					for _, bpt in ipairs(bp) do
						if (bpt - pos):Length2D() >= 110 then pick_bp = plates.nudge_center(bpt) break end
					end
				end
			end
			if not pick_bp then
				local sk = pick_skirt_detour(pos, goal, run.detour_side or 1)
				if sk then pick_bp = plates.nudge_center(sk) end
			end
			step = pick_bp or (((goal - pos):Length2D() <= 520) and goal or step)
		elseif not run.in_airlock then
			-- Learned wall / building blocked direct A*: skirt laterally around it instead of freezing in place!
			local dside = run.detour_side or 1
			local sk = pick_skirt_detour(pos, goal, dside)
			if sk then
				sk = plates.nudge_center(sk)
				run.walk_detour = {goal = goal, pt = sk, side = dside, until_t = t + 2.6, chk_x = pos.x, chk_y = pos.y, chk_t = t}
				step = sk
			end
		end
	end
	w.next = step
	move_to(step, attack_move)
end

-- The way out of the stage: the arrow once it shows, then the exit marker that isn't the door we came
-- in through, and when `allow_fallback` is true (gate already open, e.g. boss killed!), also checks
-- ready teammates, direction hints, and Logic_Airlock arches so we never miss a boss stage exit!
local function exit_spot(hero, allow_fallback)
	if run.arrow then return run.arrow end
	-- the marker doesn't move; look it up again every few seconds at most
	local cached = run.exit_cache
	local spot = nil
	if cached and now() < cached.until_t and (cached.pos ~= nil or not allow_fallback) then
		spot = cached.pos
	else
		local safe = run.safe
		local pick = nearest_npc(hero, function(name, npc)
			if name ~= "npc_dota_building_airlock_indicator" or plates.is_old_npc(npc) then return false end
			local p = Entity.GetAbsOrigin(npc)
			return not plates.is_old_point(p,420) and (not safe or (p-safe):Length2D()>1500)
		end)
		if not pick and safe then
			local farthest, far_d = nil, 450
			for _, npc in ipairs(fight.world()) do
				if Entity.IsAlive(npc) and NPC.GetUnitName(npc) == "npc_dota_building_airlock_indicator" and not plates.is_old_npc(npc) then
					local no = Entity.GetAbsOrigin(npc)
					if not plates.is_old_point(no, 420) then
						local d = (no - safe):Length2D()
						if d > far_d then farthest, far_d = npc, d end
					end
				end
			end
			pick = farthest
		end
		spot = pick and Entity.GetAbsOrigin(pick)
		-- the marker drops out of sight at times (dark stages, fog): keep the last sighting
		if spot then run.exit_last = spot else spot = run.exit_last end
		run.exit_cache = {pos = spot, until_t = now() + 2.5}
	end
	if spot or not allow_fallback then return spot end
	-- Gate is open (e.g. boss killed or minigame finished) and indicator NPC is absent/fogged:
	-- 1) Ready ally on exit plate, 2) reachable Logic_Airlock, 3) next backstage NPC behind open curtain, 4) allies heading out!
	local hpos = Entity.GetAbsOrigin(hero)
	local peers, rpeers, team_c = plates.ally_info(hero)
	for _, rp in ipairs(rpeers) do
		if rp.pos and not plates.is_old_point(rp.pos, 420) then return rp.pos end
	end
	local al = find_airlock(hero)
	if al and Entities.Contains(al) then
		local ao = Entity.GetAbsOrigin(al)
		if ao and not plates.is_old_point(ao, 420)
			and (not run.safe or (ao - run.safe):Length2D() > 500)
			and (not plates.near_path_ok or plates.near_path_ok(hpos, ao, 160)) then
			return ao
		end
	end
	local next_npc = nearest_npc(hero, function(name, n)
		if plates.is_old_npc(n) or plates.is_bad_npc(n) then return false end
		local is_room = (name == SHOPKEEPER) or (name:find(NPC_PREFIX, 1, true) == 1)
			or (name == "npc_dota_dark_carnival_elite_chest") or (name:find("door_prize", 1, true) ~= nil)
		if not is_room then return false end
		local no = Entity.GetAbsOrigin(n)
		if plates.is_old_point(no, 420) then return false end
		return (not plates.near_path_ok) or plates.near_path_ok(hpos, no, 160)
	end, 4800)
	if next_npc then
		return Entity.GetAbsOrigin(next_npc)
	end
	if team_c and (team_c - hpos):Length2D() > 300 and not plates.is_old_point(team_c, 420)
		and ((not run.safe) or (team_c - run.safe):Length2D() > (hpos - run.safe):Length2D() + 140)
		and ((not plates.near_path_ok) or plates.near_path_ok(hpos, team_c, 160)) then
		return team_c
	end
	local lead_p, lead_d = nil, (run.safe and (hpos - run.safe):Length2D() + 180 or 320)
	for _, pe in ipairs(peers) do
		if pe.pos and not plates.is_old_point(pe.pos, 420) and (pe.pos - hpos):Length2D() > 300 then
			local pd = run.safe and (pe.pos - run.safe):Length2D() or (pe.pos - hpos):Length2D()
			if pd > lead_d and ((not plates.near_path_ok) or plates.near_path_ok(hpos, pe.pos, 160)) then
				lead_p, lead_d = pe.pos, pd
			end
		end
	end
	if lead_p then return lead_p end
	return nil
end

-- Lock a stable approach axis even when the hero passes the marker.
-- Only a newly observed arrow or a real change of destination replaces it.
-- Shared by the order filter and the main dodge tick. Only hand off
-- Roshan's moving body to navigation while a real exit route owns it.
function plates.exit_approach(t)
	local lane=run.gate_lane
	if lane and lane.room==run.encounter and t>=lane.t and t<=(lane.until_t or lane.t+1.5) then return lane end
end

-- Read the corridor path without advancing the engine's navigation state
-- or rebuilding it on every dodge frame. Skip a bend already reached.
local function next_exit_turn(b,p,t)
	if not (b and b.path and b.index and b.seen and t>=b.seen and t-b.seen<=4) then return end
	local i=b.index
	while i<=#b.path and (b.path[i]-p):Length2D()<=78 do i=i+1 end
	if i>#b.path then return end
	local step=b.path[i]
	if i==b.index and b.pos and (p-b.pos):Length2D()>110 then
		local dx,dy=step.x-b.pos.x,step.y-b.pos.y
		if dx*(p.x-step.x)+dy*(p.y-step.y)>0 and b.path[i+1] then step=b.path[i+1] end
	end
	return step
end

function plates.exit_dodge_ctx(ctx,hero,door,route,t)
	ctx.rush_door,ctx.exit_x,ctx.exit_y,ctx.exit_run,ctx.exit_roshan=false,nil,nil,false,false
	ctx.exit_lane,ctx.exit_swarm,ctx.exit_flow,ctx.exit_stalled=false,false,false,false
	if not door or (route and (route.phase=="inside" or route.wait_inside
		or (route.farm_at and not route.farm_done))) then return end
	local p=Entity.GetAbsOrigin(hero)
	if not p then return end
	local dist=(door-p):Length2D()
	local approach=plates.exit_approach(t)
	if approach and (approach.door-door):Length2D()>=180 then approach=nil end
	local recent_lane=approach and approach.final~=false and t-approach.t<=1.5
	local on_route=run.backstage_since~=nil and route and route.goal and (door-route.goal):Length2D()<180
	local bend=on_route and route.phase=="approach" and route.bend or (not run.backstage_since and approach and approach.path)
	local target=next_exit_turn(bend,p,t) or (approach and not run.backstage_since and not bend and approach.via) or door
	ctx.exit_x,ctx.exit_y=target.x,target.y
	-- Directional preference only. The gate's special threat filters
	-- remain short-lived and limited to the actual door approach.
	ctx.exit_flow=dist>110 and (on_route or approach~=nil) and true or false
	ctx.exit_lane=dist<=2300 and (run.backstage_since~=nil or recent_lane==true)
	ctx.exit_swarm=ctx.exit_lane and ((recent_lane and approach.swarm==true) or (run.backstage_since~=nil and hp_frac(hero)<0.54))
	ctx.rush_door=run.backstage_since~=nil and dist<=540 and hp_frac(hero)>0.25
	if not (run.backstage_since and route and route.goal and (door-route.goal):Length2D()<180) then return end
	-- The dodger can own several consecutive frames. Measure progress here,
    -- even if the regular path planner never got a turn during a barrage.
    local trail=route.dodge_progress
    local left=(target-p):Length2D()
    if not trail or t<trail.start or t-trail.last>0.85 or trail.phase~=route.phase
        or (target.x-trail.x)^2+(target.y-trail.y)^2>180^2 or left<trail.left-76 then
        route.dodge_progress={start=t,last=t,phase=route.phase,x=target.x,y=target.y,left=left}
    else
        trail.last=t
        ctx.exit_stalled=ctx.exit_flow and ctx.exit_lane and left>190 and t-trail.start>=0.42
    end
    local recent=route.roshan_at and t>=route.roshan_at and t-route.roshan_at<=0.32
	ctx.exit_roshan=recent and true or false
	ctx.exit_run=recent or dist<=540 or (dist<=2300 and hp_frac(hero)>0.38)
end

function plates.exit_plan(hero,goal,t)
	local pos=Entity.GetAbsOrigin(hero)
	local r=run.exit_route
	if not r or (goal-r.goal):Length2D()>180 or (run.arrow and not r.arrow) then
		local origin=run.stage_start_pos or run.safe or pos
		if (origin-goal):Length2D()<260 then origin=pos end
		local dx,dy=goal.x-origin.x,goal.y-origin.y
		local len=math.sqrt(dx*dx+dy*dy)
		if len<1 then dx,dy,len=1,0,1 end
		r={goal=goal,ux=dx/len,uy=dy/len,arrow=run.arrow~=nil,step=0,progress=t,phase="approach"}
		run.exit_route=r
		run.path,run.nav_stick,run.walk_detour,run.walk_direct,run.progress=nil,nil,nil,nil,nil
		run.last_move,run.exit_push,run.exit_push_ban,run.in_vestibule=nil,nil,nil,nil
	end
	local x,y=pos.x-r.goal.x,pos.y-r.goal.y
	local dist=math.sqrt(x*x+y*y)
	local depth=x*r.ux+y*r.uy
	local lateral=math.abs(x*r.uy-y*r.ux)
	-- A shared HUD checkmark can arrive while this hero is still outside.
	-- Latch the far side only after a local crossing, release on knockback.
	-- A shared checkmark at the threshold is not enough. When the local
	-- objective is still pending, continue through the arch toward the lobby.
	local entered = depth>=95 and lateral<180 and dist<600
	local pending = run.objectives.GetBackstage==false
	local confirmed = (run.objectives.GetBackstage==true or NPC.HasModifier(hero,PLATE))
	local inside = (entered and confirmed)
		or (r.phase=="inside" and depth>=32 and dist<1250 and (not pending or confirmed))
		or (entered and depth>=260 and not pending)
	local crossing = dist<=(r.phase=="cross" and 450 or 330) or (depth>0 and lateral<240 and dist<650)
	local phase=inside and "inside" or (crossing and "cross" or "approach")
	-- A late room event can leave us at the far end of the doorway.
	-- Do not keep changing lanes while the barrier is still closed.
	r.wait_inside=phase=="cross" and pending and depth>=(r.wait_inside and 400 or 465)
		and lateral<200 and not run.arrow
	local score=phase=="cross" and (-depth+0.35*lateral) or dist
	if r.wait_inside or phase~=r.phase or not r.best or score<r.best-24 or NPC.IsStunned(hero) then
		r.progress,r.best=t,score
	elseif phase~="inside" and t-r.progress>(phase=="cross" and 0.60 or 1.25) then
		r.step=(r.step+1)%4
		r.nudge=nil
		r.progress,r.best=t,score
		run.path,run.nav_stick,run.walk_detour,run.walk_direct,run.last_move=nil,nil,nil,nil,nil
		run.walk_osc,run.exit_push=nil,nil
		if phase=="approach" then run.exit_push_ban=t+1.0 end
	end
	if phase~=r.phase then
		-- An approach detour is invalid once we have reached the arch.
		r.nudge,r.step,r.progress,r.best=nil,0,t,score
		run.last_move,run.path,run.nav_stick,run.walk_direct,run.walk_detour=nil,nil,nil,nil,nil
	end
	r.phase,r.depth,r.pending=phase,depth,pending
	run.in_vestibule=inside
	return r
end

-- Keep the same lateral goal until the next progress check. Recomputing
-- it relative to the moving hero would cause endless left/right orders.
function plates.door_side_step(route,pos)
	if not route.nudge then
		local sign=route.step==2 and -1 or 1
		for _,side in ipairs({sign,-sign}) do
			local p=Vector(pos.x-route.uy*side*118,pos.y+route.ux*side*118,pos.z)
			local offset=math.abs((p.x-route.goal.x)*route.uy-(p.y-route.goal.y)*route.ux)
			if offset<195 and GridNav.IsTraversable(p) and NAV.clear_line_wide(pos,p,22) then
				route.nudge=p
				break
			end
		end
	end
	if route.nudge and (route.nudge-pos):Length2D()>35 and NAV.clear_line_wide(pos,route.nudge,22) then return route.nudge end
end

function plates.door_through_pt(hero, exit_goal, sweep_step)
	if not (hero and exit_goal) then return exit_goal end
	local hpos=Entity.GetAbsOrigin(hero)
	local route=run.exit_route or plates.exit_plan(hero,exit_goal,now())
	local ix,iy=route.ux,route.uy
	local px,py=-iy,ix
	-- Deterministic small lane spread (-50, 0, +50) so 4 bots enter side-by-side instead of bodyblocking
	local lane = ((Entity.GetIndex(hero) % 3) - 1) * 50
	local step=sweep_step or 0
	local side=lane<0 and -1 or 1
	local lat=({lane,0,78*side,-78*side})[step+1] or 0
	if step==1 and lane==0 then lat=-52 end
	local depth=route.depth or 0
	local first=step==0 and 195 or 285
	local fallback
	for _,off in ipairs({lat,0,-lat}) do
		for _,f in ipairs({first,145,85}) do
			local fd=math.max(f,math.min(560,depth+145))
			local cand=Vector(exit_goal.x+ix*fd+px*off,exit_goal.y+iy*fd+py*off,exit_goal.z)
			if not GridNav.IsTraversable or GridNav.IsTraversable(cand) then
				fallback=fallback or cand
				if route.phase~="cross" or NAV.clear_line_wide(hpos,cand,22) then return cand end
			end
		end
	end
	return fallback or exit_goal
end

-- Uses speed/phase/mobility items & instant buffs to break through crowds and enter an open door fast!
local function imminent(h,tti)
	return h.sh~="tracking" and tti<=0.60
end

-- Check the landing and recovery at their actual times. A blink has no
-- intermediate body position. An escape may cross the zone it starts in.
function scope.spot.landing_safe(hero,x,y,eta,escape,blink)
	local t,pos=now(),Entity.GetAbsOrigin(hero)
	if not pos or not x or not y or not plates.grid_ok(x,y,pos.z) or
		(shared.blocked_at and shared.blocked_at(x,y,t)) then return false end
	if not escape and (shared.dc_dodger_pending or shared.dc_spotlight_active
		or t<(shared.dodge_until or 0) or t<(run.hazard_hold or 0)
		or (run.flee_lock and t<run.flee_lock.t)) then return false end
	if scope.spot.active and not scope.spot.point_inside(x,y,65) then return false end
	local haz=use("assets.dc_hazard")
	eta=math.max(0,eta or 0.30)
	if not haz.landing_in_light(x,y,eta) then return false end
	if #haz.active_list()==0 then return not shared.danger_at or (shared.danger_at(x,y) or 0)<=0.25 end
	local function safe(px,py,dt)
		local q=haz.query(px,py,t+dt,imminent,36)
		return not q.outside_safe and q.danger<=0
	end
	if not (blink or escape) and not safe((x+pos.x)/2,(y+pos.y)/2,eta*0.5) then return false end
	return safe(x,y,eta) and safe(x,y,eta+math.max(0.10,eta*0.4))
end
shared.landing_safe=scope.spot.landing_safe

function plates.grapple_exit(hero,pos,goal,t,rosh)
	if not goal or run.in_airlock or run.minigame or run.dialog or run.interaction or scope.spot.active
		or shared.dc_dodger_pending or shared.dc_spotlight_active or t<(shared.dodge_until or 0)
		or t<(run.hazard_hold or 0) or (run.grapple_next and t<run.grapple_next and t>run.grapple_next-1.6)
		or (goal-pos):Length2D()<300 or hero_restricted(hero) then return false end
	local harp=ui.items:Get() and NPC.GetItem(hero,"item_harpoon",false)
	local claw
	if ui.fight:Get() and (NPC.GetUnitName(hero) or ""):find("hero_kez",1,true) then
		claw=NPC.GetAbility(hero,"kez_grappling_claw") or NPC.GetAbility(hero,"kez_grappling_claw_dc")
		if claw and not scope.spell_user_enabled(claw) then claw=nil end
	end
	if not (harp or claw) then return false end
	run.grapple_next=t+0.23
	local b=use("assets.dc_dodger").grapple_exit(hero,pos,goal,t,rosh,harp,claw,TAG)
	if not b then return false end
	run.grapple_next=t+math.max(1.05,b.eta+0.32)
	run.path,run.nav_stick,run.last_move,run.walk_direct,run.exit_push=nil,nil,nil,nil,nil
	run.next_order=t
	think_log("MOVE","grapple_exit",string.format("%s к дереву, выигрыш %.2f с",Ability.GetName(b.ab),b.gain),0.4)
	return true
end

function plates.use_door_mobility(hero, pos, through_pt, dist_exit, is_stalled)
	if not (hero and Entity.IsAlive(hero) and not NPC.IsStunned(hero)) or shared.dc_dodger_pending
		or shared.dc_spotlight_active or now()<(shared.dodge_until or 0) then return false end
	local mana_now = NPC.GetMana(hero) or 0
	local cb = false
	if ui.items:Get() and not NPC.HasState(hero, Enum.ModifierState.MODIFIER_STATE_MUTED) then
		-- 1) Blink straight into the open doorway when 320..1150u away!
		if dist_exit >= 320 and through_pt and (through_pt-pos):Length2D() <= 1150 then
			for _, bnm in ipairs({"item_blink", "item_overwhelming_blink", "item_swift_blink", "item_arcane_blink"}) do
				local bl = NPC.GetItem(hero, bnm, true)
				if bl and Ability.IsCastable(bl, mana_now) and (Ability.GetCooldown(bl) or 0) <= 0.05
					and scope.spot.landing_safe(hero,through_pt.x,through_pt.y,0.12,false,true)
					and Ability.CastPosition(bl, through_pt, false, cb, true, TAG)~=false then
					shared.note_blink(hero,through_pt)
					think_log("MOVE", "door_blink", string.format("Блинк в открытую дверь (%.0f,%.0f) d=%.0f!", through_pt.x, through_pt.y, dist_exit), 2.0)
					return true
				end
			end
		end
		-- 2) Phase / speed boots / drums / Shukuchi souvenir
		if dist_exit > 120 or is_stalled then
			-- Force Boots when facing toward the open door and slowed/bodyblocked
			if dist_exit >= 280 and (is_stalled or dist_exit >= 500) then
				local fb = NPC.GetItem(hero, "item_dc_force_boots", true) or NPC.GetItem(hero, "item_force_boots", true)
				if fb and Ability.IsCastable(fb, mana_now) then
					local ok_r, rot = pcall(Entity.GetRotation, hero)
					local fwd = ok_r and rot and rot.GetForward and rot:GetForward() or nil
					if fwd and through_pt then
						local dx, dy = through_pt.x - pos.x, through_pt.y - pos.y
						local dl = math.max(1, math.sqrt(dx * dx + dy * dy))
						local fl = math.max(0.001, math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y))
						local len=fight.special(fb,{"push_length","push_distance"})
						local duration=fight.special(fb,{"push_duration"})
						local dc=Ability.GetName(fb)=="item_dc_force_boots"
						if len<=0 then len=dc and 750 or 600 end
						if duration<=0 then duration=dc and 0.50 or 0.40 end
						if (dx * fwd.x + dy * fwd.y) / (dl * fl) >= 0.82
							and scope.spot.landing_safe(hero,pos.x+fwd.x*len/fl,pos.y+fwd.y*len/fl,duration) then
							local behavior=fight.self_cast_kind(fb)
							if behavior=="unit" then
								if Ability.CastTarget(fb,hero,false,cb,true,TAG)~=false then return true end
							elseif behavior=="none" then
								if Ability.CastNoTarget(fb,false,cb,true,TAG)~=false then return true end
							end
						end
					end
				end
			end
			-- Speed buffs let the caller continue walking in this tick.
			for _, spd_name in ipairs({"item_phase_boots", "item_dc_boots_of_bearing", "item_boots_of_bearing", "item_ancient_janggo", "item_dc_mistwoods_striders", "item_spider_legs"}) do
				local sb = NPC.GetItem(hero, spd_name, true)
				if sb and not (Ability.IsPassive and Ability.IsPassive(sb)) and Ability.IsCastable(sb, mana_now) and not fight.item_buff_active(hero,sb) then
					if Ability.CastNoTarget(sb, false, cb, true, TAG)~=false then return false end
				end
			end
			if fight.shukuchi(hero,TAG,cb) then return false end
		end
	end
	-- 3) Instant self speed/phase spells when rushing or stalled at the doorway
	if ui.fight:Get() and not NPC.HasState(hero, Enum.ModifierState.MODIFIER_STATE_SILENCED) and (dist_exit > 200 or is_stalled) then
		for _, sp_nm in ipairs({"windrunner_windrun_dc", "windrunner_windrun", "hoodwink_scurry", "spirit_breaker_bulldoze", "dark_seer_surge_dc", "dark_seer_surge"}) do
			local ab = NPC.GetAbility(hero, sp_nm)
			if sp_nm=="hoodwink_scurry" and NPC.HasModifier(hero,"modifier_hoodwink_scurry_active") then ab=nil end
			if ab and (not Entity.IsAbility or Entity.IsAbility(ab)) and scope.spell_user_enabled(ab)
				and (Ability.GetLevel(ab) or 0) > 0 and not Ability.IsHidden(ab) and Ability.IsCastable(ab, mana_now)
				and not fight.nether_ward(hero,hero,ab) then
				if sp_nm:find("surge", 1, true) then
					Ability.CastTarget(ab, hero, false, cb, true, TAG)
				else
					Ability.CastNoTarget(ab, false, cb, true, TAG)
				end
				break
			end
		end
	end
	return false
end

-- Active server direction hint (used on gauntlet / corridor / objective stages when arrow isn't up).
local function hint_spot(hero)
	if not run.hints then return nil end
	local pos = Entity.GetAbsOrigin(hero)
	local best, best_d
	for _, h in pairs(run.hints) do
		local p = h.pos
		if h.entindex and h.entindex > 0 then
			local e = Entity.Get(h.entindex)
			if e and Entity.IsEntity(e) and Entity.IsAlive(e) then p = Entity.GetAbsOrigin(e) end
		end
		if p and (math.abs(p.x) + math.abs(p.y)) > 64 then
			local d = (p - pos):Length2D()
			if d > 180 and (not best_d or d < best_d) then best, best_d = p, d end
		end
	end
	return best
end

-- Where to wait for the exit to open: a reachable walkable staging point on our side of the closed door
-- (handles multi-island rooms where straight-line offsets toward run.safe may fall into water/chasms).
---@param exit Vector
---@return Vector
local function hold_spot(exit, hero_pos)
	local over = run.hold_override
	if over and now() < over.until_t then return over.pos end
	local cached = run.hold
	if cached and (cached.exit - exit):Length2D() < 50 then return cached.pos end
	local from = hero_pos or run.safe or exit
	local dx, dy = from.x - exit.x, from.y - exit.y
	local len = math.sqrt(dx * dx + dy * dy)
	local base_a = len > 1 and math.atan(dy, dx) or 0
	local spot = nil
	-- First try direct straight-line offsets toward our side
	if len > 1 then
		for _, d in ipairs({420, 280, 160, 540}) do
			local p = Vector(exit.x + dx / len * d, exit.y + dy / len * d, exit.z)
			if GridNav.IsTraversable(p) and clear_line(exit, p) and (not hero_pos or plates.path_ok(hero_pos, p)) then
				spot = p
				break
			end
		end
	end
	-- Fallback radial search (for island bridges / angled entrances where straight line hits water)
	if not spot then
		local best_p, best_sc = nil, math.huge
		for _, d in ipairs({300, 460, 620}) do
			for k = 0, 7 do
				local ang = base_a + (k == 0 and 0 or ((k % 2 == 1 and 1 or -1) * math.ceil(k / 2) * 0.78539816))
				local p = Vector(exit.x + math.cos(ang) * d, exit.y + math.sin(ang) * d, exit.z)
				if GridNav.IsTraversable(p) then
					local ok_p = (not hero_pos) or plates.path_ok(hero_pos, p)
					if ok_p then
						local sc = d + math.abs(math.atan(math.sin(ang - base_a), math.cos(ang - base_a))) * 140
						if sc < best_sc then best_p, best_sc = p, sc end
					end
				end
			end
			if best_p then break end
		end
		spot = best_p or NAV.snap_goal_traversable(from, exit, 480)
	end
	run.hold = {exit = exit, pos = spot}
	return spot
end

-- The plates: four buttons in an arc 150-450 from the airlock, on the room side of it (props
-- behind it are the door). Plain props, so they're told apart by where they sit. The room side
-- is the way to the room's NPC, snapped to the map axis.
local function plate_spots(hero, airlock)
	local _, ready, team_c = plates.ally_info(hero)
	local c = airlock and Entity.GetAbsOrigin(airlock) or nil
	local avoid_p = run.in_airlock and run.airlock_entry or ((not backstage_open() and plates.start_is_old()) and run.stage_start_pos or nil)
	local avoid_r = run.in_airlock and 560 or 680
	-- If an ally is already standing on a plate far from this airlock, locate their real button cluster
	if ready[1] and (not c or (ready[1].pos - c):Length2D() > 550) then
		local cl = plates.find_cluster(hero, ready[1].pos, 4200, avoid_p, avoid_r)
		if #cl >= 2 then return cl end
	end
	if not c then
		return plates.find_cluster(hero, run.arrow or team_c, 4800, avoid_p, avoid_r)
	end
	local anchor = (ready[1] and ready[1].pos) or team_c or Entity.GetAbsOrigin(hero)
	local npc = nearest_npc(hero, function(name, n)
		return (name:find(NPC_PREFIX, 1, true) == 1 or name == SHOPKEEPER) and not plates.is_old_npc(n)
	end, 4200)
	if npc and not ready[1] and run.in_airlock then anchor = Entity.GetAbsOrigin(npc) end
	local rx, ry = anchor.x - c.x, anchor.y - c.y
	if math.abs(rx) >= math.abs(ry) then rx, ry = rx > 0 and 1 or -1, 0 else rx, ry = 0, ry > 0 and 1 or -1 end
	local front, both, btns_front, btns_both = {}, {}, {}, {}
	local entry = run.in_airlock and run.airlock_entry or nil
	local all_props = plates.get_scene_lists()
	for _, e in ipairs(all_props) do
		if Entities.Contains(e) then
			local o = Entity.GetAbsOrigin(e)
			local d_entry = entry and (o - entry):Length2D() or 9999
			if d_entry >= 260 then
				local dx, dy = o.x - c.x, o.y - c.y
				local d = math.sqrt(dx * dx + dy * dy)
				local is_btn = plates.is_button_model(plates.prop_model(e))
				if d_entry >= 320 and d > 95 and d < 580 and dx * rx + dy * ry > 5 and GridNav.IsTraversable(o) then
					front[#front + 1] = o
					if is_btn then btns_front[#btns_front + 1] = o end
				end
				if d > 85 and d < 760 and GridNav.IsTraversable(o) then
					both[#both + 1] = o
					if is_btn then btns_both[#btns_both + 1] = o end
				end
			end
		end
	end
	if #btns_front >= 2 then return btns_front end
	if #btns_both >= 2 then return btns_both end
	if #front >= 2 then return front end
	-- Hero may be behind the arch (e.g. inside old corridor): keep paired/clustered props on either side
	local paired = {}
	for i, a in ipairs(both) do
		for j, b in ipairs(both) do
			if i ~= j and math.abs(a.z - b.z) < 40 then
				local pd = (a - b):Length2D()
				if pd >= 85 and pd <= 340 then paired[#paired + 1] = a break end
			end
		end
	end
	if #paired >= 2 then return paired end
	if #front > 0 then return front end
	-- Last resort: free-standing 2x2 / 4-pad cluster near allies or arrow (away from entrance arch / stage start)
	local cl = plates.find_cluster(hero, run.arrow or team_c or c, 4800, avoid_p, avoid_r)
	if #cl >= 2 then return cl end
	return both
end

-- Reserve each free point once. Every client sees the same entity IDs and
-- coordinates regardless of the order in which the game enumerates players.
function plates.assign_spot(hero, peers, points, claimed)
	if #points <= 1 then return points[1] end
	local options, assigned, used = {}, {}, {}
	local function add(u, origin)
		local id = Entity.GetIndex(u)
		for _, pt in ipairs(points) do
			local d = (pt - origin):Length2D()
			if u == hero or (d <= 1150 and math.abs(pt.z - origin.z) <= 90) then
				options[#options + 1] = {id = id, pt = pt, distance = math.floor(d / 24)}
			end
		end
	end
	add(hero, Entity.GetAbsOrigin(hero))
	for _, peer in ipairs(peers) do
		if not peer.ready and not peer.mounted and not peer.old_start and not claimed[peer.unit] then
			add(peer.unit, peer.pos)
		end
	end
	table.sort(options, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		if a.id ~= b.id then return a.id < b.id end
		if a.pt.x ~= b.pt.x then return a.pt.x < b.pt.x end
		return a.pt.y < b.pt.y
	end)
	local me, closest = Entity.GetIndex(hero), nil
	for _, pick in ipairs(options) do
		if pick.id == me and not closest then closest = pick.pt end
		if not assigned[pick.id] and not used[pick.pt] then
			if pick.id == me then return pick.pt end
			assigned[pick.id], used[pick.pt] = true, true
		end
	end
	return closest
end
-- A guessed point between ready players can be regenerated on every scan.
-- Watch actual displacement independently of plate_spot and its arrival timer.
local function recover_plate(hero, pos, peers, ready, buttons, t, valid)
	if not run.in_airlock or not wants("StandOnPressurePlate") or NPC.HasModifier(hero,PLATE) then
		run.plate_watch=nil
		return false
	end
	local w=run.plate_watch
	if not w or t<w.since or t-w.tick>0.6 or (pos-w.pos):Length2D()>45 then
		w={pos=pos,since=t}
		run.plate_watch=w
	end
	w.tick=t
	if t-w.since<0.7 or (#ready==0 and #buttons==0) then return false end
	local best,score
	local function consider(pt,penalty)
		local d=(pt-pos):Length2D()
		if d<90 or d>790 or not valid(pt) or math.abs(pt.z-pos.z)>100 or not GridNav.IsTraversable(pt)
			or plates.is_old_point(pt,220) or (run.airlock_entry and (pt-run.airlock_entry):Length2D()<260) then return end
		for _,a in ipairs(peers) do
			if (a.pos-pt):Length2D()<115 then return end
		end
		local cost=d+penalty
		if (not score or cost<score) and plates.near_path_ok(pos,pt,80) then best,score=pt,cost end
	end
	for _,pt in ipairs(buttons) do consider(pt,0) end
	if not best and #ready==3 then
		-- The two inner buttons are aligned. Reflect the outer one across
		-- their perpendicular bisector when the mesh is missing.
		for i=1,3 do
			local a,b,c=ready[i].pos,ready[i%3+1].pos,ready[(i+1)%3+1].pos
			local dx,dy=b.x-a.x,b.y-a.y
			local len=math.sqrt(dx*dx+dy*dy)
			if len>100 and len<300 then
				local offset=((c.x-a.x)*dx+(c.y-a.y)*dy)/len
				local side=math.abs((c.x-a.x)*dy-(c.y-a.y)*dx)/len
				if (offset<-70 or offset>len+70) and side<205 then
					local k=1-2*offset/len
					consider(Vector(c.x+k*dx,c.y+k*dy,c.z),side*0.25)
				end
			end
		end
	end
	if not best then return false end
	local dest=best
	local delta=best-pos
	local d=delta:Length2D()
	for _,a in ipairs(peers) do
		local diff=a.pos-pos
		local along=(diff.x*delta.x+diff.y*delta.y)/d
		if along>0 and along<d and math.abs(diff.x*delta.y-diff.y*delta.x)<82*d then
			for _,off in ipairs({125,-125,175,-175}) do
				local p=Vector(pos.x-delta.y*off/d,pos.y+delta.x*off/d,pos.z)
				local free=GridNav.IsTraversable(p) and plates.clear_line_wide(pos,p,18)
				for _,other in ipairs(peers) do if (p-other.pos):Length2D()<90 then free=false end end
				if free and plates.clear_line_wide(p,best,18) then dest=p break end
			end
			break
		end
	end
	run.path,run.nav_stick,run.last_move,run.progress=nil,nil,nil,nil
	run.plate_spot,run.plate_arrived,run.plate_spot_advance=best,nil,nil
	run.plate_lock_until,run.plate_since=t+1.5,t
	run.plate_avoid=run.plate_avoid or {}
	run.plate_avoid[#run.plate_avoid+1]={pos=pos,until_t=t+4}
	run.plate_bypass=dest~=best and {pt=dest,until_t=t+0.4} or nil
	w.since=t
	set_task("plate_go","retry")
	log("plate: unconfirmed, retry",string.format("%.0f,%.0f -> %.0f,%.0f",pos.x,pos.y,best.x,best.y))
	move_to(dest,false)
	return true
end

-- The trigger often lies across a route to an offset search point. Merely
-- returning from stand_on_plate leaves that previous move running.
local function hold_button(hero,pos,pad,t)
    if run.in_airlock then
        local c=run.plate_contact
        if not c or c.hero~=hero or c.stage~=run.encounter or c.room~=run.airlock_at
            or t<c.at or t-c.at>0.48 or (pos-c.pos):Length2D()>105 then
            c={hero=hero,stage=run.encounter,room=run.airlock_at,pos=Vector(pos.x,pos.y,pos.z)}
            run.plate_contact=c
        end
        c.at=t
        if pad and (pos-pad):Length2D()<=98 then c.pad=pad end
        run.plate_spot,run.plate_spot_advance=c.pad or c.pos,nil
        run.plate_arrived,run.plate_lock_until=t,t+0.38
        run.plate_settled,run.plate_recheck,run.plate_watch=nil,nil,nil
        if NPC.IsRunning(hero) and t>=(c.retry or 0) and t>=(run.manual_until or 0) and not fight.busy(hero) then
            local stopped=order(ORDER.DOTA_UNIT_ORDER_STOP)
            c.retry=t+(stopped and 0.21 or 0.065)
            if stopped then
                run.path,run.progress,run.last_move,run.redirect_move=nil,nil,nil,nil
                if not c.reported then log("plate: stopped on local trigger"); c.reported=true end
            end
        end
    end
    run.plate_since,run.plate_direct_until=t,nil
    set_task("plate")
    return true
end

local function stand_on_plate(hero, max_anchor, max_radius)
	local t = now()
	local pos = Entity.GetAbsOrigin(hero)
	local peers, ready, team_c = plates.ally_info(hero)
	local entry = run.in_airlock and run.airlock_entry or nil
	local my_idx = Entity.GetIndex(hero)
	local function in_bounds(pt)
		if not pt then return false end
		if max_anchor and max_radius then
			return (pt - max_anchor):Length2D() <= max_radius
		end
		return true
	end
	-- Reset calm backstage wait if a teammate steps onto a pressure plate
	if #ready ~= (run.plate_ready_cnt or 0) then
		run.plate_ready_cnt = #ready
		if #ready > 0 then
			run.plate_settled = nil
			run.plate_recheck = nil
		end
	end
	-- Discard cached plate_spot if it falls outside caller's max_radius (prevents exit <-> distant plate oscillation!)
	if run.plate_spot and not in_bounds(run.plate_spot) then
		run.plate_spot, run.plate_arrived = nil, nil
	end

	-- Prune expired temporary avoid list (plates we intentionally stepped off because a teammate shares them)
	if run.plate_avoid then
		local kept = {}
		for _, av in ipairs(run.plate_avoid) do
			if t < av.until_t then kept[#kept + 1] = av end
		end
		run.plate_avoid = kept
	end
	local function is_avoided(pt)
		for _, av in ipairs(run.plate_avoid or {}) do
			if (av.pos - pt):Length2D() < 86 then return true end
		end
		return false
	end
	-- Collect nearby real button props once so shared-plate detection & occupation match exact pads
	-- (two heroes on opposite edges of the SAME 130u pad can be 80-115u apart while still sharing one button!).
	local near_btns = {}
	for _, e in ipairs(plates.get_scene_lists() or {}) do
		if Entities.Contains(e) and plates.is_button_model(plates.prop_model(e)) then
			local bo = Entity.GetAbsOrigin(e)
			if bo and (bo - pos):Length2D() <= 900 and math.abs((bo.z or pos.z) - pos.z) <= 90 then
				near_btns[#near_btns + 1] = bo
			end
		end
	end
	if run.plate_bypass then
		local step=run.plate_bypass
		if run.in_airlock and wants("StandOnPressurePlate") and t<step.until_t and t>=step.until_t-0.4
			and (pos-step.pt):Length2D()>36 and not NPC.HasModifier(hero,PLATE) then return true end
		run.plate_bypass=nil
	end
	if recover_plate(hero,pos,peers,ready,near_btns,t,in_bounds) then return true end
	local function nearest_btn(pt, max_r)
		local best_b, best_d = nil, max_r or 120
		for _, bo in ipairs(near_btns) do
			local d = (bo - pt):Length2D()
			if d < best_d then best_b, best_d = bo, d end
		end
		return best_b
	end
	-- Pressure pads sit ~110-256u apart, each pad hitbox radius is ~60-70u.
	-- Treat a pad as occupied if an ally stands within `rad` OR is a PLATE-ready ally whose nearest button is this exact pad.
	local function plate_occupied(pt, rad)
		local r = rad or 86
		local pt_btn = nearest_btn(pt, 60)
		for _, pe in ipairs(peers) do
			if math.abs(pe.pos.z - pt.z) <= 65 then
				local pd = (pe.pos - pt):Length2D()
				local mine = (pos - pt):Length2D()
				if pd < r and (NPC.HasModifier(pe.unit, PLATE) or mine >= r or pd + 12 < mine
					or (math.abs(pd - mine) <= 12 and Entity.GetIndex(pe.unit) < my_idx)) then
					return true, pe
				end
				if pt_btn and NPC.HasModifier(pe.unit, PLATE) then
					local pe_btn = nearest_btn(pe.pos, 118)
					if pe_btn and (pe_btn - pt_btn):Length2D() < 28 then
						return true, pe
					end
				end
			end
		end
		return false, nil
	end
	local function ally_heading_to(pt)
		local my_d = (pt - pos):Length2D()
		for _, pe in ipairs(peers) do
			if NPC.IsRunning(pe.unit) then
				local pd = (pt - pe.pos):Length2D()
				local ahead = pd + 45 < my_d or (math.abs(pd - my_d) <= 45 and Entity.GetIndex(pe.unit) < my_idx)
				if ahead and pd < 320 and math.abs(pe.pos.z - pt.z) <= 65 then
					local fwd = Entity.GetRotation(pe.unit):GetForward()
					local dx, dy = (pt.x - pe.pos.x) / math.max(pd, 1), (pt.y - pe.pos.y) / math.max(pd, 1)
					if dx * fwd.x + dy * fwd.y > 0.86 then return true end
				end
			end
		end
		return false
	end

	-- If already standing on a plate: FIRST verify it is NOT a stale plate from the PREVIOUS backstage room
	-- (e.g. Round 3-3 opens while we still stand physically on the old airlock button -> PLATE stays on,
	--  yet HUD shows StandOnPressurePlate == false and teammates ran ahead to the new 2x2 plates!).
	local has_plate_mod = NPC.HasModifier(hero, PLATE)
	if has_plate_mod and wants("StandOnPressurePlate") then
		run.plate_unmet_since = run.plate_unmet_since or t
		local unmet_s = t - run.plate_unmet_since
		local far_ready_ally, far_allies = false, 0
		for _, pe in ipairs(peers) do
			local pd = (pe.pos - pos):Length2D()
			if pd > 420 and NPC.HasModifier(pe.unit, PLATE) then far_ready_ally = true end
			if pd > 500 then far_allies = far_allies + 1 end
		end
		local on_old_spot = plates.is_old_point(pos, (not run.in_airlock and not backstage_open()) and 520 or 320)
			or ((not run.in_airlock and not backstage_open() and plates.start_is_old()) and run.stage_start_pos ~= nil and (pos - run.stage_start_pos):Length2D() < 560)
			or (run.in_airlock and entry ~= nil and (pos - entry):Length2D() < 260)
		local stale_plate = false
		if not run.in_airlock then
			if on_old_spot or far_ready_ally or far_allies >= 2 then
				stale_plate = true
			end
		else
			if unmet_s >= 2.2 and (far_ready_ally or on_old_spot) then
				stale_plate = true
			end
		end
		if stale_plate then
			run.plate_avoid = run.plate_avoid or {}
			if not is_avoided(pos) then
				run.plate_avoid[#run.plate_avoid + 1] = {pos = Vector(pos.x, pos.y, pos.z), until_t = t + 14.0}
			end
			run.plate_spot, run.plate_arrived, run.plate_overlap_since, run.plate_entered_at = nil, nil, nil, nil
			run.plate_settled, run.plate_recheck, run.plate_unmet_since = nil, nil, nil
			run.plate_direct_until = nil
			if not run.stale_plate_log_at or t - run.stale_plate_log_at > 2.5 then
				run.stale_plate_log_at = t
				log("plate: ignoring stale PLATE (objective still incomplete)", string.format("old=%s far_r=%s far=%d", tostring(on_old_spot), tostring(far_ready_ally), far_allies))
			end
			has_plate_mod = false
		end
	else
		run.plate_unmet_since = nil
	end

	-- Verify NO other ready hero is sharing THIS EXACT SAME plate!
	-- Match by exact nearest button prop when visible (catches 80-115u opposite-edge overlaps & jittering human allies
	-- without false-triggering on neighboring pads!), falling back to 105u radius if button props aren't streamed.
	if has_plate_mod then
		run.plate_entered_at = run.plate_entered_at or t
		local my_pad = nearest_btn(pos, 120)
		local sharer, sharer_d = nil, 108
		for _, pe in ipairs(peers) do
			if NPC.HasModifier(pe.unit, PLATE) and math.abs(pe.pos.z - pos.z) <= 65 then
				local pd = (pe.pos - pos):Length2D()
				local same_pad = false
				if my_pad then
					local pe_pad = nearest_btn(pe.pos, 120)
					if pe_pad then
						same_pad = (pe_pad - my_pad):Length2D() < 28
					else
						same_pad = (pd < 105) and (not NPC.IsRunning(pe.unit) or pd < 88)
					end
				else
					same_pad = (pd < 105) and (not NPC.IsRunning(pe.unit) or pd < 88)
				end
				if same_pad and pd < 108 and (not sharer or Entity.GetIndex(pe.unit) < Entity.GetIndex(sharer.unit)) then
					sharer, sharer_d = pe, pd
				end
			end
		end
		if sharer then
			run.plate_overlap_since = run.plate_overlap_since or t
			local overlap_age = t - run.plate_overlap_since
			local sid = Entity.GetIndex(sharer.unit)
			-- Both clients must agree who stays, even after a long overlap.
			local should_yield = my_idx > sid and overlap_age >= 0.35
			if should_yield then
				run.plate_contact=nil
				run.plate_avoid = run.plate_avoid or {}
				run.plate_avoid[#run.plate_avoid + 1] = {pos = Vector(pos.x, pos.y, pos.z), until_t = t + 10.0}
				if my_pad then
					run.plate_avoid[#run.plate_avoid + 1] = {pos = Vector(my_pad.x, my_pad.y, my_pad.z), until_t = t + 10.0}
				end
				run.plate_spot, run.plate_arrived, run.plate_overlap_since, run.plate_entered_at = nil, nil, nil, nil
				run.plate_direct_until = t + 3.5
				log("plate: yielding shared button to ally", string.format("d=%.0f overlap=%.1fs", sharer_d, overlap_age))
			else
				if my_idx<sid then return hold_button(hero,pos,my_pad,t) end
				run.plate_contact=nil
				run.plate_since = t
				set_task("plate")
				return true
			end
		else
			run.plate_overlap_since = nil
			return hold_button(hero,pos,my_pad,t)
		end
	else
		run.plate_entered_at = nil
		run.plate_overlap_since = nil
        local c=run.plate_contact
        run.plate_contact=nil
        -- A single delayed objective packet is not a new order. Never extend
        -- this grace without a fresh local modifier or when a teammate owns it.
        if run.in_airlock and c and c.hero==hero and c.stage==run.encounter and c.room==run.airlock_at
            and t>=c.at and t-c.at<=0.38 and (c.pos-pos):Length2D()<86
            and in_bounds(c.pad or c.pos) and not is_avoided(c.pos)
            and not plate_occupied(c.pad or c.pos,94) then
            run.plate_contact=c
            set_task("plate_go","checking")
            return true
        end
	end

	-- Reconsider a locked target when another hero arrives first, including during
	-- the short interval before the server applies the standing modifier.
	if run.plate_spot and not run.plate_spot_advance then
		local pt = run.plate_spot
		local occ = plate_occupied(pt, 86)
		if occ or ally_heading_to(pt) or (is_avoided(pt) and t >= (run.plate_lock_until or 0)) then
			run.plate_spot, run.plate_arrived, run.plate_lock_until = nil, nil, nil
			run.path, run.last_move = nil, nil
		end
	end
	-- Immediately retarget if a teammate already activated a plate far from our current target spot
	if run.plate_spot and ready[1] and (ready[1].pos - run.plate_spot):Length2D() > 580 then
		-- Make sure at least no ready ally is near our current spot (wide 4-corner buttons can be >580u apart)
		local any_near = false
		for _, rp in ipairs(ready) do
			if (rp.pos - run.plate_spot):Length2D() <= 950 then any_near = true break end
		end
		if not any_near then
			run.airlock, run.plate_spot, run.plate_arrived, run.plate_try = nil, nil, nil, 0
		end
	end
	-- Also drop stale entrance-side spot if >= 2 grouped allies are far away deeper in the room
	if run.plate_spot and team_c and (team_c - run.plate_spot):Length2D() > 750
		and ((not run.in_airlock and (run.plate_try or 0) >= 2)
			or (entry and (team_c - entry):Length2D() > (run.plate_spot - entry):Length2D() + 400)) then
		run.airlock, run.plate_spot, run.plate_arrived, run.plate_try = nil, nil, nil, 0
	end
	-- Inside backstage, never stay glued to a spot right beside the closed entrance curtain
	if entry and run.plate_spot and (run.plate_spot - entry):Length2D() < 460
		and not (ready[1] and (ready[1].pos - entry):Length2D() < 560) then
		if run.airlock and Entities.Contains(run.airlock) and plates.is_entry_airlock(run.airlock) then
			run.bad_airlocks = run.bad_airlocks or {}
			run.bad_airlocks[Entity.GetIndex(run.airlock)] = true
		end
		run.airlock, run.plate_spot, run.plate_arrived, run.path = nil, nil, nil, nil
		run.nav_stick = nil
	end
	local airlock = find_airlock(hero)
	if airlock and not in_bounds(Entity.GetAbsOrigin(airlock)) then airlock = nil end
	-- Outside backstage before the exit opens (e.g. penultimate wave 4-button start):
	-- NEVER pick the entrance airlock behind us near run.stage_start_pos!
	if airlock and not run.in_airlock and not backstage_open() and plates.start_is_old() and run.stage_start_pos then
		if (Entity.GetAbsOrigin(airlock) - run.stage_start_pos):Length2D() < 1100 then
			airlock = nil
		end
	end
	-- Calm idle while waiting in backstage after checking candidate plates (wake up immediately if any ally gets ready!)
	if run.plate_settled and run.in_airlock and not max_anchor then
		if wants("StandOnPressurePlate") or #ready > 0 or t >= (run.plate_recheck or 0) then
			run.plate_settled, run.plate_recheck = nil, nil
		else
			set_task("wait", "backstage")
			return true
		end
	end
	-- Only count as "arrived" when standing right ON the pad center (< 48u), so we never stop outside
	-- the ~55u button hitbox and falsely blacklist a real button!
	if run.plate_spot and (run.plate_spot - pos):Length2D() < 48 then
		run.plate_arrived = run.plate_arrived or t
	end
	local confirm_limit = wants("StandOnPressurePlate") and 0.55 or 1.75
	local done_here = run.plate_arrived and t - run.plate_arrived > confirm_limit
	if not run.plate_spot or done_here or t - run.plate_since > 11.5 then
		if done_here and run.plate_spot then
			run.plate_avoid = run.plate_avoid or {}
			run.plate_avoid[#run.plate_avoid + 1] = {pos = Vector(run.plate_spot.x, run.plate_spot.y, run.plate_spot.z), until_t = t + 11.0}
		end
		run.plate_arrived = nil
		run.plate_spot = nil
		run.plate_spot_advance = nil
		run.plate_lock_until = nil
		local spots = {}
		-- After 3+ failed attempts around this airlock, retire it and search deeper ahead (respecting max_radius!)
		if (run.plate_try or 0) >= 3 and not max_anchor then
			local avoid = entry or (airlock and Entity.GetAbsOrigin(airlock)) or pos
			if airlock and Entities.Contains(airlock) and entry
				and (Entity.GetAbsOrigin(airlock) - entry):Length2D() < 700 then
				run.bad_airlocks = run.bad_airlocks or {}
				run.bad_airlocks[Entity.GetIndex(airlock)] = true
			end
			run.airlock = nil
			spots = plates.find_cluster(hero, (ready[1] and ready[1].pos) or team_c or run.arrow, 4800, avoid, 620)
			if #spots == 0 then
				spots = plates.find_cluster(hero, (ready[1] and ready[1].pos) or team_c or run.arrow, 4800)
			end
		end
		if #spots == 0 then
			spots = plate_spots(hero, airlock)
		end
		-- Enforce max_anchor/max_radius, same Z-plane, skip retired previous-room pads behind fences, and verify walkable path
		local bounded, fallback_bounded = {}, {}
		-- A partial front row can omit the last free outer button at the entrance.
		if run.in_airlock and wants("StandOnPressurePlate") and #near_btns >= 2 then
			local anchor = (ready[1] and ready[1].pos) or spots[1] or pos
			local buttons = {}
			for _, pt in ipairs(near_btns) do
				if (pt - anchor):Length2D() <= 760 and (not entry or (pt - entry):Length2D() >= 260)
					and GridNav.IsTraversable(pt) and plates.point_visible(pt) ~= false then
					local duplicate = false
					for _, b in ipairs(buttons) do
						if (b - pt):Length2D() < 60 then duplicate = true break end
					end
					if not duplicate then buttons[#buttons + 1] = pt end
				end
			end
			if #buttons >= 2 then spots = buttons end
		end
		local skip_entry_r = (not run.in_airlock and not backstage_open()) and 560 or 220
		local plate_max_dz = (not run.in_airlock and wants("StandOnPressurePlate")) and 520 or 180
		for _, sp in ipairs(spots) do
			local near_start = (not run.in_airlock and not backstage_open() and plates.start_is_old() and run.stage_start_pos ~= nil)
				and (sp - run.stage_start_pos):Length2D() < 560
			if in_bounds(sp) and math.abs((sp.z or pos.z) - pos.z) <= plate_max_dz
				and not plates.is_old_point(sp, skip_entry_r) and not near_start then
				local sd = (sp - pos):Length2D()
				local max_out = (wants("StandOnPressurePlate") or #fight.enemies(hero, pos, 2000) == 0) and 3800 or 1600
				local far_outside = (not run.in_airlock) and (not ready[1]) and sd > max_out
				if not far_outside then
					local pok, plen = true, sd
					if sd > 140 then
						pok, plen = plates.near_path_ok(pos, sp, 95)
					end
					if pok and plen <= sd * 2.8 + 750 then
						bounded[#bounded + 1] = sp
					elseif pok then
						fallback_bounded[#fallback_bounded + 1] = sp
					end
				end
			end
		end
		spots = #bounded > 0 and bounded or fallback_bounded
		-- After scanning every local plate (>= max(6, #spots + 2) tries) with no ready ally, take a brief 4.5s breather instead of spinning!
		if not wants('StandOnPressurePlate') and run.in_airlock and not max_anchor and #ready == 0 and #spots > 0 and (run.plate_try or 0) >= math.max(6, #spots + 2) then
			run.plate_settled = true
			run.plate_recheck = t + 4.5
			run.plate_try = 0
			run.plate_spot = nil
			set_task("wait", "backstage")
			return true
		end
		-- Filter out plates actually occupied by a teammate (tight 82u radius so adjacent pads stay selectable!)
		local free_spots, backup_free, claimed = {}, {}, {}
		for _, sp in ipairs(spots) do
			local occupied, owner = plate_occupied(sp, 82)
			if occupied then
				claimed[owner.unit] = true
			else
				if not is_avoided(sp) and not ally_heading_to(sp) then
					free_spots[#free_spots + 1] = sp
				elseif not is_avoided(sp) then
					backup_free[#backup_free + 1] = sp
				end
			end
		end
		if #free_spots == 0 then free_spots = backup_free end
		-- If every known spot was temporarily avoided/occupied, retry any physically unoccupied spot
		-- (skip the dead spot we JUST stood on with zero PLATE so we never idle 5+ seconds on a non-button!)
		if #free_spots == 0 then
			for _, sp in ipairs(spots) do
				if not plate_occupied(sp, 78) and (not done_here or (sp - pos):Length2D() > 80) then
					free_spots[#free_spots + 1] = sp
				end
			end
		end
		-- Also append 4th-corner rectangle extrapolation if 3 allies are already ready on 3 corners!
		if #free_spots == 0 and #ready >= 3 then
			for i = 1, #ready do
				for j = i + 1, #ready do
					for k = j + 1, #ready do
						local pts = {ready[i].pos, ready[j].pos, ready[k].pos}
						for ci = 1, 3 do
							local c = pts[ci]
							local a = pts[ci % 3 + 1]
							local b = pts[(ci + 1) % 3 + 1]
							local ax, ay = a.x - c.x, a.y - c.y
							local bx, by = b.x - c.x, b.y - c.y
							local la, lb = math.sqrt(ax * ax + ay * ay), math.sqrt(bx * bx + by * by)
							if la >= 90 and la <= 1900 and lb >= 90 and lb <= 1900 then
								if math.abs((ax * bx + ay * by) / (la * lb)) <= 0.30 then
									local f = Vector(a.x + b.x - c.x, a.y + b.y - c.y, (a.z + b.z + c.z) / 3)
									if in_bounds(f) and not is_avoided(f) and not plate_occupied(f, 80) and GridNav.IsTraversable(f) then
										free_spots[#free_spots + 1] = f
									end
								end
							end
						end
					end
				end
			end
		end
		-- Row extrapolation when 2+ allies sit in a line of buttons
		if #free_spots == 0 and #ready >= 2 then
			for i = 1, #ready do
				for j = i + 1, #ready do
					local dx, dy = ready[j].pos.x - ready[i].pos.x, ready[j].pos.y - ready[i].pos.y
					local sd = math.sqrt(dx * dx + dy * dy)
					if sd >= 95 and sd <= 520 then
						for _, cand in ipairs({
							Vector(ready[i].pos.x - dx, ready[i].pos.y - dy, ready[i].pos.z),
							Vector(ready[j].pos.x + dx, ready[j].pos.y + dy, ready[j].pos.z),
							Vector((ready[i].pos.x + ready[j].pos.x) * 0.5, (ready[i].pos.y + ready[j].pos.y) * 0.5, ready[i].pos.z),
						}) do
							if in_bounds(cand) and not is_avoided(cand) and not plate_occupied(cand, 80) and GridNav.IsTraversable(cand) then
								free_spots[#free_spots + 1] = cand
							end
						end
					end
				end
			end
		end

		if #free_spots > 0 then
			run.plate_spot = plates.assign_spot(hero, peers, free_spots, claimed)
			run.plate_lock_until = t + 2.2
		elseif ready[1] and in_bounds(ready[1].pos)
			and not plates.is_old_point(ready[1].pos, skip_entry_r)
			and not ((not run.in_airlock and not backstage_open() and plates.start_is_old() and run.stage_start_pos ~= nil) and (ready[1].pos - run.stage_start_pos):Length2D() < 560) then
			-- Ring search around ready ally, strictly skipping any angle occupied by an ally
			local rp = ready[1].pos
			local chosen
			for step_r = 1, 2 do
				local rad = step_r == 1 and 185 or 270
				for k = 0, 7 do
					local ang = math.rad(45 * ((run.plate_try + k) % 8))
					local cand = Vector(rp.x + math.cos(ang) * rad, rp.y + math.sin(ang) * rad, rp.z)
					if in_bounds(cand) and not plate_occupied(cand, 80) and not is_avoided(cand) and GridNav.IsTraversable(cand) then
						chosen = cand
						break
					end
				end
				if chosen then break end
			end
			if chosen then run.plate_spot = chosen end
		elseif team_c and in_bounds(team_c) and (team_c - pos):Length2D() > 300
			and not plates.is_old_point(team_c, skip_entry_r)
			and not ((not run.in_airlock and not backstage_open() and plates.start_is_old() and run.stage_start_pos ~= nil) and (team_c - run.stage_start_pos):Length2D() < 560)
			and (not entry or (team_c - entry):Length2D() > (pos - entry):Length2D() + 120) then
			run.plate_spot = team_c
			run.plate_spot_advance = (#ready == 0) or nil
		elseif airlock and (run.plate_try or 0) < 4 then
			local c = Entity.GetAbsOrigin(airlock)
			for k = 0, 7 do
				local angle = math.rad(45 * ((run.plate_try + k) % 8) + 22.5 * math.floor(run.plate_try / 8))
				local cand = Vector(c.x + math.cos(angle) * 195, c.y + math.sin(angle) * 195, c.z)
				if in_bounds(cand) and not plate_occupied(cand, 118) and not is_avoided(cand) and GridNav.IsTraversable(cand) then
					run.plate_spot = cand
					break
				end
			end
		elseif airlock and run.in_airlock and not max_anchor then
			-- Already checked 4 angles around airlock without PLATE triggering: brief calm wait before rechecking
			run.plate_settled = true
			run.plate_recheck = t + 4.5
			run.plate_try = 0
			set_task("wait", "backstage")
			return true
		elseif run.in_airlock and not max_anchor then
			-- Exit airlock/plates haven't streamed in yet (e.g. long Z/U corridor):
			-- follow a deeper reachable ally or advance toward a reachable UNVISITED deeper room NPC (never backtrack to a finished shopkeeper!).
			local dest = nil
			local my_de = entry and (pos - entry):Length2D() or 0
			if entry then
				local best_pd = math.max(460, my_de + 180)
				for _, pe in ipairs(peers) do
					local pd = (pe.pos - entry):Length2D()
					if pd > best_pd and not plates.is_old_point(pe.pos, 260) and plates.path_ok(pos, pe.pos) then
						dest, best_pd = pe.pos, pd
					end
				end
			end
			if not dest then
				local npc = nearest_npc(hero, function(name, n)
					if plates.is_old_npc(n) or plates.is_bad_npc(n) then return false end
					local idx = Entity.GetIndex(n)
					local is_shop = (name == SHOPKEEPER)
					local is_chest = (name == "npc_dota_dark_carnival_elite_chest")
					local is_ev = (name:find(NPC_PREFIX, 1, true) == 1)
					local is_prize = (name:find("door_prize", 1, true) ~= nil)
					if not (is_shop or is_chest or is_ev or is_prize) then return false end
					if is_shop and ((run.objectives and run.objectives.GoShopping == true) or run.talked[idx] or (run.visits and (run.visits[idx] or 0) > 0) or (run.shop_finishes and (run.shop_finishes[idx] or 0) > 0)) then
						return false
					end
					if is_chest and ((run.objectives and run.objectives.OpenEliteChest == true) or (run.opened_chests and run.opened_chests[idx])) then
						return false
					end
					if is_ev and (run.talked[idx] or (run.visits and (run.visits[idx] or 0) > 0)) then
						return false
					end
					local no = Entity.GetAbsOrigin(n)
					if entry and (no - entry):Length2D() <= math.max(380, my_de + 180) then return false end
					if plates.point_visible(no) == false then return false end
					return plates.path_ok(pos, no)
				end, 4800)
				if npc and (Entity.GetAbsOrigin(npc) - pos):Length2D() > 260 then
					dest = Entity.GetAbsOrigin(npc)
				end
			end
			if dest then
				run.plate_spot = dest
				run.plate_spot_advance = true
				log("plate: advancing into backstage", string.format("%.0f,%.0f", dest.x, dest.y))
			else
				return false
			end
		else
			return false
		end
		if not run.plate_spot then return false end
		run.plate_try = run.plate_try + 1
		run.plate_since = t
	end
	if not run.plate_spot then return false end
	local pd_spot = (run.plate_spot - pos):Length2D()
	if run.plate_spot_advance and pd_spot <= 130 then
		-- Reached advance waypoint (ally/room interior), NOT a pressure plate: hand off immediately to corridor exploration!
		run.plate_spot, run.plate_arrived, run.plate_spot_advance = nil, nil, nil
		return false
	end
	if pd_spot <= 26 then
		-- The target coordinate can be off the trigger. Only PLATE confirms arrival.
		set_task("plate_go", "checking")
		return true
	end
	set_task("plate_go")
	-- Straight onto the button with the engine route (ПКМ): the server walks around stones/allies
	-- onto the pad. A* bails out when the cell in front is blocked (user: stood beside the button for 15s).
	if pd_spot <= 420 then
		move_to(run.plate_spot, false)
		return true
	end
	-- Fence-ban ONLY for far unreachable backstage plate targets (>320u, stalled >=4.8s after >=5.8s)
	-- so normal navigation around allies/corners near real buttons never false-triggers.
	if run.in_airlock and pd_spot > 320 and t - (run.plate_since or t) > 5.8 and stalled(pos, run.plate_spot, 4.8) then
		local ux, uy = (run.plate_spot.x - pos.x) / math.max(pd_spot, 1), (run.plate_spot.y - pos.y) / math.max(pd_spot, 1)
		learn_wall_cell(pos.x + ux * 85, pos.y + uy * 85, 35)
		learn_wall_cell(pos.x + ux * 145, pos.y + uy * 145, 35)
		run.plate_avoid = run.plate_avoid or {}
		run.plate_avoid[#run.plate_avoid + 1] = {pos = Vector(run.plate_spot.x, run.plate_spot.y, run.plate_spot.z), until_t = t + 16}
		if run.airlock and Entities.Contains(run.airlock) and (Entity.GetAbsOrigin(run.airlock) - run.plate_spot):Length2D() < 550 then
			run.bad_airlocks = run.bad_airlocks or {}
			run.bad_airlocks[Entity.GetIndex(run.airlock)] = true
			run.airlock = nil
		end
		log("plate: banned unreachable plate behind fence", string.format("d=%.0f", pd_spot))
		run.plate_spot, run.plate_arrived, run.plate_spot_advance, run.plate_direct_until, run.path, run.progress = nil, nil, nil, nil, nil, nil
		return false
	end
	-- If custom grid path stalls against an arch/rock/tree, hand off to engine pathing for 6 s
	if t < (run.plate_direct_until or 0) then
		move_to(run.plate_spot, false)
	elseif stalled(pos, run.plate_spot, 2.0) then
		run.plate_direct_until = t + 6
		run.progress = nil
		log("plate: own path stalled, letting engine walk around obstacle")
		move_to(run.plate_spot, false)
	else
		walk_to(run.plate_spot)
	end
	return true
end
--#endregion

scope.exit_spot = exit_spot
scope.clear_line = clear_line
scope.learn_wall_cell = learn_wall_cell
scope.walk_to = walk_to
scope.pick_skirt_detour = pick_skirt_detour
scope.waypoint = waypoint
scope.hint_spot = hint_spot
scope.stand_on_plate = stand_on_plate
scope.NAV = NAV
scope.path_length = path_length
scope.hold_spot = hold_spot
end
