return function(scope)
local modules, tick = scope.modules, scope.routines

-- One handler per callback name, calling each module's in turn.
-- The answer goes back to Umbrella as the modules gave it: `false` from any module wins (it cancels the
-- order / mutes the message), otherwise `true` if a module said so (OnPrepareUnitOrders and OnGCMessage
-- are documented to return a boolean), otherwise nothing.
local suite = {}
local __names = {}
for _, m in ipairs(modules) do
	for key, value in pairs(m[2]) do
		if type(value) == "function" and key:sub(1, 2) == "On" then __names[key] = true end
	end
end
-- Cache lifetime is the actual update, even if a host has no frame counter,
-- repeats a frame after pausing, or starts a new match at the same tick.
local generation = 0
local function new_snapshot()
	generation = generation + 1
	tick.frame,tick.empty_slots,tick.side_check,tick.live_indices = generation,{},nil,{}
end
-- Do not dereference cached Panorama panels in the frame that tears down
-- DotaHud. Keep lifecycle, orders, GC and reload callbacks available.
local function dashboard_ready()
	local p=Panorama.GetPanelByName("DotaDashboard",false)
	return p and p:IsValid() and p:IsVisible()
end
function tick.wait_for_dashboard(t)
	local start=tick.leaving_at
	if not start then return false end
	local age=t-start
	if age>=0 and age<2.5 then
		if age<0.35 or t<(tick.exit_poll_at or 0) then return true end
		tick.exit_poll_at=t+0.12
		local ok,playing=pcall(Engine.IsInGame)
		if not ok then return true end
		if playing then
			local got,state=pcall(GameRules.GetGameState)
			local gs=Enum.GameState
			if not got or not (state==gs.DOTA_GAMERULES_STATE_HERO_SELECTION or state==gs.DOTA_GAMERULES_STATE_GAME_IN_PROGRESS) then return true end
		else
			local read,ready=pcall(dashboard_ready)
			if not read or not ready then tick.dash_since=nil;return true end
			tick.dash_since=tick.dash_since or t
			if t-tick.dash_since<0.25 then return true end
		end
	end
	tick.leaving_at,tick.exit_poll_at,tick.dash_since=nil,nil,nil
	return false
end

-- Time per handler: one call over 50 ms is written to the log (once in 5 s each), and so is a handler that
-- took more than a tenth of the time over 5 s in all (many cheap calls). Which module slows the game had
-- to be guessed until the eighteenth test (the shop at 1 FPS).
local __perf = {slow_at = {}, busy = {}, calls = {}, from = os.clock()}
for name in pairs(__names) do
	local handlers, count = {}, 0
	for _, m in ipairs(modules) do
		if type(m[2][name]) == "function" then
			count = count + 1
			handlers[count] = {m[1] .. "." .. name, m[2][name]}
		end
	end
	local ui_tick=name=="OnUpdate" or name=="OnUpdateEx" or name=="OnFrame" or name=="OnDraw"
	suite[name] = function(...)
		if ui_tick and tick.leaving_at and tick.wait_for_dashboard(os.clock()) then return end
		local result
		local nested = name == "OnUpdate" and tick.frame ~= nil
		if name == "OnUpdate" then
			new_snapshot()
		elseif name == "OnEntityCreate" or name == "OnEntityDestroy" or name == "OnNpcDying"
			or name == "OnGameEnd" then
			-- Entity handles and indices can be recycled inside an order callback.
			if tick.frame then new_snapshot() else tick.empty_slots,tick.side_check=nil,nil end
		end
		for i = 1, count do
			if ui_tick and tick.leaving_at then break end
			local pair = handlers[i]
			local t0 = os.clock()
			local ok, r = pcall(pair[2], ...)
			local key, dt = pair[1], os.clock() - t0
			__perf.busy[key] = (__perf.busy[key] or 0) + dt
			__perf.calls[key] = (__perf.calls[key] or 0) + 1
			if dt > 0.05 and t0 >= (__perf.slow_at[key] or 0) then
				__perf.slow_at[key] = t0 + 5
				Log.Write(string.format("[DarkCarnival] slow: %s took %.0f ms", key, dt * 1000))
			end
			if t0 - __perf.from >= 5 then
				local span = t0 - __perf.from
				local shop_gap=tick.slow_shop_frame
				local elapsed,slowest,peak=0,"-",0
				for k, total in pairs(__perf.busy) do
					if shop_gap then
						elapsed=elapsed+total
						if total>peak then peak,slowest=total,k end
					end
					if total > span * 0.1 then
						Log.Write(string.format("[DarkCarnival] busy: %s %.0f ms over %.0f s (%d calls)", k, total * 1000, span,
							__perf.calls[k] or 0))
					end
				end
				if shop_gap then
					Log.Write(string.format("[Build Helper Perf] max gap %.0f ms, handlers %.0f ms / %.1f s, top %s %.0f ms, build updates %d, draws %d",
						shop_gap*1000,elapsed*1000,span,slowest,peak*1000,__perf.calls["build.OnUpdate"] or 0,__perf.calls["build.OnDraw"] or 0))
					tick.slow_shop_frame=nil
				end
				__perf.busy, __perf.calls, __perf.from = {}, {}, t0
			end
			if not ok then
				-- One signature per handler. Rate-limit changing messages during a failure.
				local message = tostring(r)
				if message ~= pair.failure and t0 >= (pair.retry_log or 0) then
					pair.failure, pair.retry_log = message, t0 + 5
					Log.Write("[DarkCarnival] Error in " .. key .. " [int3re " .. tostring(scope.DC_VERSION) .. "] " .. message)
				end
			else
				if pair.failure then pair.failure, pair.retry_log = nil, nil end
				if r == false then result = false
				elseif r == true and result == nil then result = true end
			end
		end
		if name == "OnUpdate" then
			if nested then new_snapshot()
			else tick.frame, tick.empty_slots, tick.side_check, tick.live_indices = nil, nil, nil, nil end
		end
		return result
	end
end

return suite
end
