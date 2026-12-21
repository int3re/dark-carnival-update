return function(scope)
local use = scope.use

-- Shared 64u GridNav + tree-chunk cache + learned-walls + A* navigation library.
-- Used by both `modules/selfplay` and `assets/dc_dodger` (single source of truth, zero duplicate caches).
local M = {}

local GRID = 64
local STEPS = {{1, 0, 1}, {-1, 0, 1}, {0, 1, 1}, {0, -1, 1}, {1, 1, 1.414}, {1, -1, 1.414}, {-1, 1, 1.414}, {-1, -1, 1.414}}

M.GRID = GRID
M.STEPS = STEPS

local run = {}
local shared = use("assets.dc_shared")
local plates_ref = nil
local now_fn = function() return GameRules and GameRules.GetGameTime and GameRules.GetGameTime() or os.clock() end
local log_fn = function(...) end

local function cell_of(v) return math.floor(v / GRID) end
local function grid_key(cx, cy) return (cx + 1024) * 4096 + (cy + 1024) end

local function wall_cell_blocked(cells, k, t)
	if not cells then return false end
	local exp = cells[k]
	return exp ~= nil and t < exp
end

M.cell_of = cell_of
M.grid_key = grid_key
M.wall_cell_blocked = wall_cell_blocked

-- Remember a wall point the nav grid doesn't have (with TTL so narrow corridors never stay sealed)
local function learn_wall_cell(x, y, ttl)
	run.wall_cells = run.wall_cells or {}
	local t = now_fn()
	local key = grid_key(cell_of(x), cell_of(y))
	local ttl_eff = ttl or 45
	if run.backstage_since or run.timed_stage then ttl_eff = math.min(ttl_eff, 8) end
	local until_t = t + ttl_eff
	local cur = run.wall_cells[key]
	if cur and cur > t then
		run.wall_cells[key] = math.max(cur, until_t)
		return
	end
	run.wall_cells[key] = until_t
	run.wall_version = (run.wall_version or 0) + 1
end

M.learn_wall_cell = learn_wall_cell

function M.wall_blocked_xy(x, y, t)
	return wall_cell_blocked(run.wall_cells, grid_key(cell_of(x), cell_of(y)), t or now_fn())
end

-- Cast targets need live handles, not the route cache's rounded coordinates.
-- A successful empty radius query must never trigger a full map scan.
function M.tree_active(tree)
	if not tree or not Entity.IsEntity(tree) then return false end
	if not (Tree and Tree.IsActive) then return true end
	local ok, active = pcall(Tree.IsActive, tree)
	return ok and active
end

function M.nearby_trees(pos, radius, allow_full_scan)
	local result, seen = {}, {}
	local function collect(list)
		if type(list) ~= "table" then return end
		for _, tree in ipairs(list) do
			if not seen[tree] and M.tree_active(tree) then
				seen[tree] = true
				local p = Entity.GetAbsOrigin(tree)
				if p and (p.x-pos.x)^2 + (p.y-pos.y)^2 <= radius*radius then
					result[#result+1] = {unit=tree, pos=p}
				end
			end
		end
	end
	local ok, list
	if Trees and Trees.InRadius then ok, list = pcall(Trees.InRadius, pos, radius, true) end
	if not ok and allow_full_scan and Trees and Trees.GetAll then ok, list = pcall(Trees.GetAll) end
	if ok then collect(list) end
	if TempTrees and TempTrees.InRadius then
		ok, list = pcall(TempTrees.InRadius, pos, radius)
		if ok then collect(list) end
	end
	return result
end

-- Sample the dynamic tree list once per update. A new obstacle can
-- invalidate even a route with an unexpired TTL. Count alone misses a
-- simultaneous removal and replacement, so compare positions periodically.
function M.refresh_trees()
	local f=scope.routines.frame
	local s=run.temp_trees
	if s and f and s.frame==f then return s end
	local n=TempTrees and TempTrees.Count and TempTrees.Count()
	if not (TempTrees and TempTrees.GetAll) then n=0 end
	local t=now_fn()
	if s and s.n==n and t>=s.at and (n==0 or t<s.at+0.25) then
		s.frame=f
		return s
	end
	local coords={}
	if n~=0 then
		for _,tr in ipairs(TempTrees.GetAll() or {}) do
			local o=M.tree_active(tr) and Entity.GetAbsOrigin(tr)
			if o then coords[#coords+1],coords[#coords+2]=o.x,o.y end
		end
	end
	local changed=s and (#s.coords~=#coords or t<s.at)
	if s and not changed then
		for i=1,#coords do
			if s.coords[i]~=coords[i] then changed=true; break end
		end
	end
	if changed then
		run.path,run.path_estimate,run.path_ok_cache,run.nav_stick,run.walk_detour=nil,nil,nil,nil,nil
		run.nav_cache,run.nav_cache_n,run.gnav_fast,run.tree_cache=nil,0,nil,nil
		run.wall_version=(run.wall_version or 0)+1
	end
	s={n=n,at=t,coords=coords,frame=f}
	run.temp_trees=s
	return s
end

-- Cached spatial index of active map trees & temp trees (bucketed once per match into 2048u chunks).
function M.get_tree_cache()
	local f = scope.routines.frame
	local temp=M.refresh_trees().coords
	local tc = run.tree_cache
	if f and tc and tc.last_f == f then return tc end
	local t = now_fn()
	local hero = Heroes.GetLocal()
	local hpos = hero and Entity.GetAbsOrigin(hero) or nil
	if tc and t >= tc.until_t - 2.5 and t < tc.until_t then
		if not hpos or not tc.hx then tc.last_f = f; return tc end
		local dx, dy = hpos.x - tc.hx, hpos.y - tc.hy
		if dx * dx + dy * dy <= 750 * 750 then tc.last_f = f; return tc end
	end
	if not run._map_tree_chunks and Trees and Trees.GetAll then
		local chunks = {}
		for _, tr in ipairs(Trees.GetAll() or {}) do
			if tr and Entity.IsEntity(tr) then
				local o = Entity.GetAbsOrigin(tr)
				if o then
					local ck = grid_key(math.floor(o.x / 2048), math.floor(o.y / 2048))
					local list = chunks[ck]
					if not list then list = {}; chunks[ck] = list end
					list[#list + 1] = tr
					list[#list + 1] = o.x
					list[#list + 1] = o.y
				end
			end
		end
		if next(chunks) ~= nil then run._map_tree_chunks = chunks end
	end
	local cells, buckets = {}, {}
	local function stamp_xy(ox, oy)
		local bx, by = math.floor(ox / 256), math.floor(oy / 256)
		local bk = grid_key(bx, by)
		local list = buckets[bk]
		if not list then list = {}; buckets[bk] = list end
		list[#list + 1] = ox
		list[#list + 1] = oy
		local cx0, cy0 = cell_of(ox), cell_of(oy)
		for dx = -1, 1 do
			for dy = -1, 1 do
				local cx, cy = cx0 + dx, cy0 + dy
				local px, py = cx * GRID + 32, cy * GRID + 32
				local ddx, ddy = px - ox, py - oy
				if ddx * ddx + ddy * ddy <= 72 * 72 then
					cells[grid_key(cx, cy)] = true
				end
			end
		end
	end
	local chunks = run._map_tree_chunks
	if chunks and hpos then
		local hx, hy = hpos.x, hpos.y
		local check_act = Tree and Tree.IsActive or nil
		local r2 = 2600 * 2600
		for cx = math.floor((hx-2600)/2048), math.floor((hx+2600)/2048) do
			for cy = math.floor((hy-2600)/2048), math.floor((hy+2600)/2048) do
				local list = chunks[grid_key(cx,cy)]
				if list then
					for i = 1, #list, 3 do
						local ox, oy = list[i + 1], list[i + 2]
						local ddx, ddy = ox - hx, oy - hy
						if ddx * ddx + ddy * ddy <= r2 then
							local tr = list[i]
							if (not check_act) or (Entity.IsEntity(tr) and check_act(tr)) then
								stamp_xy(ox, oy)
							end
						end
					end
				end
			end
		end
	end
	for i=1,#temp,2 do
		local x,y=temp[i],temp[i+1]
		if not hpos or (x-hpos.x)^2+(y-hpos.y)^2<=2600*2600 then stamp_xy(x,y) end
	end
	tc = {
		cells = cells, buckets = buckets, empty = (next(buckets) == nil),
		hx = hpos and hpos.x or nil, hy = hpos and hpos.y or nil,
		last_f = f,
		until_t = t + 2.5,
	}
	run.tree_cache = tc
	return tc
end

function M.tree_blocked_pt(x, y, rad)
	local tc = M.get_tree_cache()
	if not tc or tc.empty then return false end
	local buckets = tc.buckets
	local r = rad or 68
	local r2 = r * r
	local bx, by = math.floor(x / 256), math.floor(y / 256)
	for dx = -1, 1 do
		for dy = -1, 1 do
			local list = buckets[grid_key(bx + dx, by + dy)]
			if list then
				for i = 1, #list, 2 do
					local ddx, ddy = list[i] - x, list[i + 1] - y
					if ddx * ddx + ddy * ddy < r2 then return true end
				end
			end
		end
	end
	return false
end

-- Short-TTL 64u-cell cache over GridNav.IsTraversable
function M.grid_ok(x, y, z)
	local gc = run.gnav_fast
	local f = scope.routines.frame
	if not gc or gc.n > 10000 then
		gc = {map = {}, n = 0, last_f = f, until_t = now_fn() + 3.0}
		run.gnav_fast = gc
	elseif not f or gc.last_f ~= f then
		local t = now_fn()
		if t >= gc.until_t or t < gc.until_t - 3.0 then
			gc = {map = {}, n = 0, last_f = f, until_t = t + 3.0}
			run.gnav_fast = gc
		else
			gc.last_f = f
		end
	end
	local cx, cy = cell_of(x), cell_of(y)
	local k = grid_key(cx, cy)
	local v = gc.map[k]
	if v == nil then
		v = GridNav.IsTraversable(Vector(cx * GRID + 32, cy * GRID + 32, z))
		gc.map[k] = v
		gc.n = gc.n + 1
	end
	return v
end

function M.traversable_xyz(x, y, z, tree_rad)
	if not M.grid_ok(x, y, z) then return false end
	return not M.tree_blocked_pt(x, y, tree_rad or 68)
end

function M.traversable(v, tree_rad)
	if not v then return false end
	return M.traversable_xyz(v.x, v.y, v.z, tree_rad)
end

-- Flat-array binary heap on f-cost (zero per-node table allocations)
local function heap_push(hn, hf, node, f)
	local n = #hn + 1
	hn[n], hf[n] = node, f
	while n > 1 do
		local up = n // 2
		if hf[up] <= f then break end
		hn[n], hf[n] = hn[up], hf[up]
		n = up
	end
	hn[n], hf[n] = node, f
end

local function heap_pop(hn, hf)
	local size = #hn
	if size == 0 then return nil end
	local top = hn[1]
	local ln, lf = hn[size], hf[size]
	hn[size], hf[size] = nil, nil
	size = size - 1
	if size > 0 then
		local n = 1
		while true do
			local l = n * 2
			if l > size then break end
			local r = l + 1
			local m = (r <= size and hf[r] < hf[l]) and r or l
			if lf <= hf[m] then break end
			hn[n], hf[n] = hn[m], hf[m]
			n = m
		end
		hn[n], hf[n] = ln, lf
	end
	return top
end

---@param cx integer
---@param cy integer
---@return integer, integer
local function snap_walkable(cx, cy, ref_x, ref_y, max_r, is_free)
	if is_free(cx, cy) then return cx, cy end
	local bx, by, best_sc = nil, nil, math.huge
	for r = 1, max_r do
		for dx = -r, r do
			for dy = -r, r do
				if math.abs(dx) == r or math.abs(dy) == r then
					local nx, ny = cx + dx, cy + dy
					if is_free(nx, ny) then
						local sc = (dx * dx + dy * dy) * 100 + math.abs(nx - ref_x) + math.abs(ny - ref_y)
						if sc < best_sc then bx, by, best_sc = nx, ny, sc end
					end
				end
			end
		end
		if bx and by then return bx, by end
	end
	return cx, cy
end

function M.find_path(from, goal, ignore_learned, loose_diag, max_budget, max_pad, max_sec)
	local z = from.z
	local t = now_fn()
	local sx, sy, gx, gy = cell_of(from.x), cell_of(from.y), cell_of(goal.x), cell_of(goal.y)
	local pad = max_pad or 38
	local minx, maxx = math.min(sx, gx) - pad, math.max(sx, gx) + pad
	local miny, maxy = math.min(sy, gy) - pad, math.max(sy, gy) + pad
	local walls = (not ignore_learned) and run.wall_cells or nil
	local tree_cells = M.get_tree_cache().cells
	local nav = run.nav_cache
	local nav_n = run.nav_cache_n or 0
	if not nav or nav_n > 14000 or not run.nav_built or t<run.nav_built or t>=run.nav_built+3 then
		run.nav_built=t
		nav, nav_n = {}, 0
		run.nav_cache = nav
	end
	local function raw_free(cx, cy)
		local k = grid_key(cx, cy)
		if tree_cells and tree_cells[k] then return false end
		local v = nav[k]
		if v == nil then
			v = GridNav.IsTraversable(Vector(cx * GRID + 32, cy * GRID + 32, z))
			nav[k] = v
			nav_n = nav_n + 1
		end
		return v
	end
	local function free(cx, cy)
		if cx < minx or cx > maxx or cy < miny or cy > maxy then return false end
		local k = grid_key(cx, cy)
		if walls and wall_cell_blocked(walls, k, t) then return false end
		return raw_free(cx, cy)
	end
	sx, sy = snap_walkable(sx, sy, gx, gy, 2, free)
	local ogx, ogy = gx, gy
	gx, gy = snap_walkable(gx, gy, sx, sy, 4, free)
	local snapped_goal = (gx ~= ogx or gy ~= ogy)
	local start, target = grid_key(sx, sy), grid_key(gx, gy)
	if start == target then
		run.nav_cache_n = nav_n
		return {snapped_goal and Vector(gx * GRID + 32, gy * GRID + 32, z) or goal}, (goal - from):Length2D(), false
	end
	local function wall_pen(cx, cy)
		local blk = 0
		if not raw_free(cx + 1, cy) then blk = blk + 1 end
		if not raw_free(cx - 1, cy) then blk = blk + 1 end
		if not raw_free(cx, cy + 1) then blk = blk + 1 end
		if not raw_free(cx, cy - 1) then blk = blk + 1 end
		if blk == 0 then return 0 end
		if blk == 1 then return 0.45 end
		return 0.95
	end
	local g, came, closed = {[start] = 0}, {}, {}
	local cx_of, cy_of = {[start] = sx}, {[start] = sy}
	local hn, hf = {}, {}
	heap_push(hn, hf, start, 0)
	local found, timed_out, budget = false, false, max_budget or 1600
	local deadline = os.clock() + (max_sec or 0.0045)
	while budget > 0 do
		if (budget % 64) == 0 and os.clock() >= deadline then
			timed_out = true
			break
		end
		local k = heap_pop(hn, hf)
		if not k then break end
		if k == target then found = true break end
		if not closed[k] then
			closed[k] = true
			budget = budget - 1
			local x, y = cx_of[k], cy_of[k]
			local gk = g[k]
			for i = 1, 8 do
				local s = STEPS[i]
				local nx, ny = x + s[1], y + s[2]
				local nk = grid_key(nx, ny)
				if not closed[nk] then
					local diag_ok = s[3] == 1
						or (loose_diag and (free(x + s[1], y) or free(x, y + s[2])))
						or (free(x + s[1], y) and free(x, y + s[2]))
					if diag_ok and (nk == target or free(nx, ny)) then
						local wpen = (nk == target) and 0 or wall_pen(nx, ny)
						local cost = gk + s[3] + wpen
						local prev = g[nk]
						if not prev or cost < prev then
							g[nk], came[nk], cx_of[nk], cy_of[nk] = cost, k, nx, ny
							local hx, hy = math.abs(nx - gx), math.abs(ny - gy)
							heap_push(hn, hf, nk, cost + math.max(hx, hy) + 0.414 * math.min(hx, hy))
						end
					end
				end
			end
		end
	end
	run.nav_cache_n = nav_n
	if not found then return nil, nil, (not timed_out) and (budget > 0) end
	local rev = {}
	local k = target
	while k do
		rev[#rev + 1] = k
		k = came[k]
	end
	local ncells = #rev
	local cells = {}
	for i = 1, ncells do cells[i] = rev[ncells - i + 1] end
	local points = {}
	for i = 2, ncells do
		local a, b, c = cells[i - 1], cells[i], cells[i + 1]
		local turn = not c or (cx_of[b] - cx_of[a] ~= cx_of[c] - cx_of[b]) or (cy_of[b] - cy_of[a] ~= cy_of[c] - cy_of[b])
		if turn then points[#points + 1] = Vector(cx_of[b] * GRID + 32, cy_of[b] * GRID + 32, z) end
	end
	local final_pt = (snapped_goal and not free(ogx, ogy)) and Vector(gx * GRID + 32, gy * GRID + 32, z) or goal
	if #points == 0 then return {final_pt}, (final_pt - from):Length2D(), false end
	points[#points] = final_pt
	return points, (g[target] or 0) * GRID, false
end

function M.clear_line(a, b)
	local dx, dy, dz = b.x - a.x, b.y - a.y, (b.z or a.z) - a.z
	local steps = math.max(1, math.ceil(math.sqrt(dx * dx + dy * dy) / 24))
	local cells = run.wall_cells
	local t = cells and now_fn() or 0
	for i = 1, steps do
		local k = i / steps
		local x, y, z = a.x + dx * k, a.y + dy * k, a.z + dz * k
		if not M.traversable_xyz(x, y, z, 64) then return false end
		if cells and wall_cell_blocked(cells, grid_key(cell_of(x), cell_of(y)), t) then return false end
	end
	return true
end

function M.clear_line_wide(a, b, half_w)
	local dx, dy, dz = b.x - a.x, b.y - a.y, (b.z or a.z) - a.z
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist < 1 then return true end
	local hw = half_w or 26
	local px, py = (-dy / dist) * hw, (dx / dist) * hw
	local steps = math.max(1, math.ceil(dist / 28))
	local cells = run.wall_cells
	local t = cells and now_fn() or 0
	for i = 1, steps do
		local k = i / steps
		local x, y, z = a.x + dx * k, a.y + dy * k, a.z + dz * k
		if not M.traversable_xyz(x, y, z, 66) then return false end
		if cells and wall_cell_blocked(cells, grid_key(cell_of(x), cell_of(y)), t) then return false end
		if i < steps then
			if cells and (M.wall_blocked_xy(x+px,y+py,t) or M.wall_blocked_xy(x-px,y-py,t)) then return false end
			if not M.traversable_xyz(x + px, y + py, z, 52) then return false end
			if not M.traversable_xyz(x - px, y - py, z, 52) then return false end
		end
	end
	return true
end

function M.nudge_center(pt)
	if not pt then return pt end
	local z = pt.z or 0
	local ox, oy, blocked = 0, 0, 0
	for _, d in ipairs({{42, 0}, {-42, 0}, {0, 42}, {0, -42}}) do
		if M.traversable_xyz(pt.x + d[1], pt.y + d[2], z, 66) and not M.wall_blocked_xy(pt.x+d[1],pt.y+d[2]) then
			ox, oy = ox + d[1], oy + d[2]
		else
			blocked = blocked + 1
		end
	end
	if blocked == 0 or (ox == 0 and oy == 0) then return pt end
	local len = math.sqrt(ox * ox + oy * oy)
	local nx, ny = pt.x + (ox / len) * 26, pt.y + (oy / len) * 26
	return M.traversable_xyz(nx, ny, z, 66) and not M.wall_blocked_xy(nx,ny) and Vector(nx, ny, z) or pt
end

function M.simplify_path(pos, raw_path)
	if not raw_path or #raw_path == 0 then return nil, 0 end
	local out = {}
	local prev = pos
	local total = 0
	local n = #raw_path
	for i = 1, n do
		local pt = raw_path[i]
		local d = (pt - prev):Length2D()
		local is_corner = false
		if i < n and d >= 55 then
			local nxt = raw_path[i + 1]
			local dx1, dy1 = pt.x - prev.x, pt.y - prev.y
			local dx2, dy2 = nxt.x - pt.x, nxt.y - pt.y
			local l1 = math.sqrt(dx1 * dx1 + dy1 * dy1)
			local l2 = math.sqrt(dx2 * dx2 + dy2 * dy2)
			if l1 > 1 and l2 > 1 and ((dx1 * dx2 + dy1 * dy2) / (l1 * l2)) < 0.92 then
				is_corner = true
			end
		end
		if i == n or d >= 110 or is_corner then
			local kept = (i == n) and pt or M.nudge_center(pt)
			out[#out + 1] = kept
			total = total + (kept - prev):Length2D()
			prev = kept
		end
	end
	if #out == 0 then return {raw_path[n]}, (raw_path[n] - pos):Length2D() end
	return out, total
end

-- BuildPath may contain only the destination. Check the first leg too,
-- including the sides of the hull. No probes when the map has no overlays.
function M.path_hits_walls(raw_path, t, from)
	if not raw_path then return false end
	local cells = run.wall_cells
	local walls = cells and next(cells)
	local trees = #M.refresh_trees().coords>0
	if not walls and not trees then return false end
	t = t or now_fn()
	for i=1,#raw_path do
		local pt=raw_path[i]
		if pt then
			local a=from or pt
			local dx,dy=pt.x-a.x,pt.y-a.y
			local length=math.sqrt(dx*dx+dy*dy)
			local n=math.max(1,math.ceil(length/24))
			local side=18/math.max(1,length)
			local sx,sy=-dy*side,dx*side
			for j=1,n do
				local x,y=a.x+dx*j/n,a.y+dy*j/n
				if walls and (M.wall_blocked_xy(x,y,t) or M.wall_blocked_xy(x+sx,y+sy,t)
					or M.wall_blocked_xy(x-sx,y-sy,t)) then return true end
				if trees and M.tree_blocked_pt(x,y,64) then return true end
			end
			from=pt
		end
	end
	return false
end

function M.snap_goal_traversable(pos, goal, max_r)
	if GridNav.IsTraversable(goal) then return goal end
	local dx, dy = pos.x - goal.x, pos.y - goal.y
	local dl = math.sqrt(dx * dx + dy * dy)
	local base_a = dl > 1 and math.atan(dy, dx) or 0
	local best, best_d = nil, math.huge
	for _, r in ipairs({80, 160, 250, 360, max_r or 480}) do
		for k = 0, 7 do
			local ang = base_a + (k == 0 and 0 or ((k % 2 == 1 and 1 or -1) * math.ceil(k / 2) * 0.78539816))
			local cand = Vector(goal.x + math.cos(ang) * r, goal.y + math.sin(ang) * r, goal.z or pos.z)
			if GridNav.IsTraversable(cand) then
				local dc = (cand - goal):Length2D()
				if dc < best_d then
					best, best_d = cand, dc
				end
			end
		end
		if best then return best end
	end
	return goal
end

function M.ensure_path(pos, goal, force, estimate)
	M.refresh_trees()
	local t = now_fn()
	local c = run.path
	if estimate then c=run.path_estimate end
	local d_goal = (goal - pos):Length2D()
	local goal_tol = math.min(180, math.max(55, d_goal * 0.14))
	if not force and c and t>=c.built_at and t<c.until_t and (c.goal-goal):Length2D() < (estimate and 40 or goal_tol)
		and c.walls==(run.wall_version or 0) and c.encounter==run.encounter
		and c.stage==run.stage_start_at and c.exit==run.backstage_since
		and (not estimate or (c.from-pos):Length2D()<180) then
		return c
	end
	local points, plen, exhausted = nil, nil, false
	local far_goal = d_goal > 1600 or run.backstage_since ~= nil
	local native_path = GridNav.BuildPath(pos, goal, false)
	local min_close = run.backstage_since and 720 or 520
	local prog_need = run.backstage_since and 90 or 180
	local step_need = run.backstage_since and 90 or 150
	if not (native_path and #native_path > 0 and ((native_path[#native_path] - goal):Length2D() < min_close or (native_path[#native_path] - goal):Length2D() < d_goal - prog_need)) then
		if run.backstage_since and run.last_exit_goal and (run.last_exit_goal - goal):Length2D() > 40 then
			local np_arch = GridNav.BuildPath(pos, run.last_exit_goal, false)
			if np_arch and #np_arch > 0 then native_path = np_arch end
		end
		if not (native_path and #native_path > 0 and ((native_path[#native_path] - goal):Length2D() < min_close or (native_path[#native_path] - goal):Length2D() < d_goal - prog_need)) then
			local snapped = M.snap_goal_traversable(pos, goal, run.backstage_since and 560 or 480)
			if snapped ~= goal then
				local np2 = GridNav.BuildPath(pos, snapped, false)
				if np2 and #np2 > 0 then native_path = np2 end
			end
		end
	end
	local native_last = native_path and #native_path > 0 and native_path[#native_path] or nil
	local native_progress = native_last and ((native_last - goal):Length2D() < d_goal - prog_need and (native_last - pos):Length2D() > step_need) or false
	local native_ok = native_last ~= nil and ((native_last - goal):Length2D() < (run.backstage_since and 740 or 540) or native_progress)
	local native_hits_wall = native_ok and M.path_hits_walls(native_path,t,pos) or false
	local used_native=false
	if native_ok then
		-- When our pathfinder already learned a dynamic wall/counter along the straight BuildPath line
		-- (`native_hits_wall`), let A* (`find_path`) route AROUND it instead of letting `native_progress`
		-- override the learned wall and walk straight into the same obstacle again!
		if not native_hits_wall then
			used_native=true
			points, plen = M.simplify_path(pos, native_path)
			if far_goal and now_fn() - (run.nav_far_log or 0) > 3 then
				log_fn("nav: engine route for far goal")
				run.nav_far_log = now_fn()
			end
		end
	end
	if not points then
		points, plen, exhausted = M.find_path(pos, goal, run.backstage_since ~= nil and not native_hits_wall, false, 1600, 36, 0.004)
	end
	if not points and (not native_ok or native_hits_wall) then
		points, plen = M.find_path(pos, goal, run.backstage_since ~= nil and not native_hits_wall, true, 1000, 30, 0.0025)
	end
	if not estimate and not points and not native_hits_wall and run.wall_cells and next(run.wall_cells) and t >= (run.wall_reset_at or 0) then
		local raw_pts, raw_len = M.find_path(pos, goal, true, true, 1000, 30, 0.0025)
		if raw_pts then
			run.wall_cells, run.walls = nil, nil
			run.wall_version = (run.wall_version or 0) + 1
			run.wall_reset_at = t + 6
			points, plen = raw_pts, raw_len
			log_fn("cleared learned walls that blocked the corridor")
		elseif exhausted then
			run.wall_reset_at = t + 4
		end
	end
	local ttl = points and 2.2 or 0.45
	c = {goal = goal, until_t = t + ttl, built_at = t, points = points, idx = 1, len = plen, walls = run.wall_version or 0, native = used_native, engine = used_native and native_path or nil}
	c.stage,c.encounter,c.exit=run.stage_start_at,run.encounter,run.backstage_since
	if estimate then
		c.from=pos
		run.path_estimate=c
	else
		run.path=c
	end
	return c
end

-- Follow the engine polyline in order. On switchbacks, distance to the
-- curtain can grow for several seconds while remaining path length shrinks.
function M.exit_bend(owner,pos,goal,t)
	if not owner or (goal-pos):Length2D()<420 then return end
	M.refresh_trees()
	local r=owner.bend
	if r and (t<r.seen or r.walls~=(run.wall_version or 0) or r.stage~=run.stage_start_at
		or r.encounter~=run.encounter or r.exit~=run.backstage_since or (r.goal-goal):Length2D()>64 or t-r.seen>0.75 or (pos-r.pos):Length2D()>480) then
		owner.bend,r=nil,nil
	end
	if not r then
		if owner.retry_bend and t<owner.retry_bend and t>=owner.retry_bend-1.4 then return end
		local c=M.ensure_path(pos,goal,false)
		local path=c and c.engine
		-- The static grid can be split at the rope bridges even though the
		-- game's movement order can cross them. Let that order finish a detour.
		if not path or #path<2 or (path[#path]-goal):Length2D()>240 then
			if run.encounter~="combat_1_bubble_frogs" then return end
			path={pos,goal}
		end
		local length=(goal-path[#path]):Length2D()
		for i=#path,2,-1 do length=length+(path[i]-path[i-1]):Length2D() end
		length=length+(pos-path[1]):Length2D()
		local direct=(goal-pos):Length2D()
		if length<direct+math.max(130,direct*0.08) then
			if run.encounter~="combat_1_bubble_frogs" or direct<=650 then return end
			r={goal=goal,native_order=true,mark=pos,last=t,seen=t,pos=pos}
		else
			r={goal=goal,path=path,index=1,last=t,seen=t,pos=pos}
		end
		r.walls,r.stage,r.encounter,r.exit=run.wall_version or 0,run.stage_start_at,run.encounter,run.backstage_since
		owner.bend=r
	end
	r.pos,r.seen=pos,t
	if r.native_order then
		local d=(goal-pos):Length2D()
		if d<=650 then owner.bend=nil; return end
		if (pos-r.mark):Length2D()>60 then r.last,r.mark=t,pos end
		if t-r.last>1.05 then
			owner.bend,run.path,run.last_move=nil,nil,nil
			owner.retry_bend=t+1.4
			return
		end
		return goal,d*1.65
	end
	while r.index<=#r.path and (pos-r.path[r.index]):Length2D()<=78 do
		r.index,r.best,r.last=r.index+1,nil,t
	end
	local p=r.path[r.index]
	if not p then owner.bend=nil; run.path=nil; return end
	local d=(p-pos):Length2D()
	if not r.best or d<r.best-22 then
		r.best,r.last=d,t
	elseif t-r.last>0.95 then
		owner.bend,run.path,run.last_move=nil,nil,nil
		owner.retry_bend=t+0.65
		return
	end
	local remain=d+(goal-r.path[#r.path]):Length2D()
	for i=r.index+1,#r.path do remain=remain+(r.path[i]-r.path[i-1]):Length2D() end
	return p,remain
end

function M.path_length(pos, goal)
	local c = M.ensure_path(pos, goal, false, true)
	local points = c and c.points
	if not points or #points == 0 then return (goal - pos):Length2D() end
	local idx = math.max(1, math.min(#points, c.idx or 1))
	local sum = (points[idx] - pos):Length2D()
	for i = idx + 1, #points do
		sum = sum + (points[i] - points[i - 1]):Length2D()
	end
	return math.max((goal-pos):Length2D(),sum+(goal-points[#points]):Length2D())
end

function M.bind(state_run, fn_now, fn_log, shared_tbl, plates_tbl)
	run = state_run or run
	now_fn = fn_now or now_fn
	log_fn = fn_log or log_fn
	shared = shared_tbl or shared
	plates_ref = plates_tbl or plates_ref
	shared.learn_wall = learn_wall_cell
	shared.blocked_at = M.wall_blocked_xy
	if plates_ref then
		plates_ref.get_tree_cache = M.get_tree_cache
		plates_ref.tree_blocked_pt = M.tree_blocked_pt
		plates_ref.grid_ok = M.grid_ok
		plates_ref.traversable_xyz = M.traversable_xyz
		plates_ref.traversable = M.traversable
		plates_ref.clear_line_wide = M.clear_line_wide
		plates_ref.nudge_center = M.nudge_center
		plates_ref.simplify_path = M.simplify_path
		plates_ref.path_hits_walls = M.path_hits_walls
	end
	run.snap_goal = M.snap_goal_traversable
	return M
end

return M
end
