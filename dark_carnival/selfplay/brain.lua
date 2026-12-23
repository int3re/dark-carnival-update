return function(scope)
local Config = scope.Config
local phase_left, run, now, log = scope.phase_left, scope.run, scope.now, scope.log
local fight, plates, ui, set_task = scope.fight, scope.plates, scope.ui, scope.set_task
local order, ORDER, walk_to, TAG = scope.order, scope.ORDER, scope.walk_to, scope.TAG
local wants, nearest_pickup, talk_to = scope.wants, scope.nearest_pickup, scope.talk_to
local SHOPKEEPER, NPC_PREFIX, stand_on_plate, spot = scope.SHOPKEEPER, scope.NPC_PREFIX, scope.stand_on_plate, scope.spot
local __hero_channel_like, backstage_open, hp_frac, boss_out_of_reach = scope.__hero_channel_like, scope.backstage_open, scope.hp_frac, scope.boss_out_of_reach
local side, sideshow_step, PLATE, sready = scope.side, scope.sideshow_step, scope.PLATE, scope.sready
local hint_spot, exit_spot, carrying_crystal, optional_safe = scope.hint_spot, scope.exit_spot, scope.carrying_crystal, scope.optional_safe
local optional_step, shared, think_log, nearest_npc = scope.optional_step, scope.shared, scope.think_log, scope.nearest_npc
local path_length, NAV, move_to, waypoint = scope.path_length, scope.NAV, scope.move_to, scope.waypoint
local stalled, sustain, fight_step, clear_line = scope.stalled, scope.sustain, scope.fight_step, scope.clear_line
local combat_step, hold_spot, engage_limit = scope.combat_step, scope.hold_spot, scope.engage_limit
local attack_once, RING, closed_cost, ext = scope.attack_once, scope.RING, scope.closed_cost, scope.ext
local level_up, handle_dialog, ROPE_WALKING, ROPE_READY = scope.level_up, scope.handle_dialog, scope.ROPE_WALKING, scope.ROPE_READY
local hero_key, selfplay, hero_restricted, walkable = scope.hero_key, scope.selfplay, scope.hero_restricted, scope.walkable
local in_mode, read_hud, use, dodge_cast = scope.in_mode, scope.read_hud, scope.use, scope.dodge_cast
local survey_optional, crowd_weight, mark_ground = scope.survey_optional, scope.crowd_weight, scope.mark_ground
local __reset_pchan, TEAM = scope.__reset_pchan, scope.TEAM

--#region Brain
function ext.loot_unsafe(hero,near)
	if #near==0 then return false end
	local hp=hp_frac(hero)
	if hp>0.40 and crowd_weight(hero,near,650)<engage_limit(hero,hp) then return false end
	if run.task=="pickup" or run.task=="chest" or run.pickup_watch or run.chest_watch then
		run.pickup_watch,run.chest_watch,run.chest_stick,run.chest_loot_until=nil,nil,nil,nil
		run.path,run.last_move=nil,nil
	end
	return true
end

function ext.shop_action(hero, left)
	if next(run.shop_finishes or {}) then return end
	local o = run.objectives
	local retry = run.in_airlock and run.shop_premature == 1
	if retry and (o.StandOnPressurePlate == true or NPC.HasModifier(hero, PLATE) or (left and left <= 15)) then
		run.shop_premature = 0
		return
	end
	if retry or wants("GoShopping") then
		if now() - (run.shop_closed or -99) > 4 then return "visit" end
		if retry then return "wait" end
	end
end

local function airlock_step(hero)
	-- Blue backstage barrier open detection: while teammates are still entering the vestibule,
	-- `phase_left()` is nil and the dynamic blue energy barrier blocks access to the shopkeeper/NPCs/plates.
	-- The moment the 180s backstage timer starts (`phase_left() ~= nil`), the barrier opens:
	-- purge any barrier-induced stalls/timeouts/bans/wall cells so we immediately walk cleanly to the shop!
	local al_left = phase_left()
	if run.in_airlock and (not al_left or al_left>8) and ext.shop_working() then
		set_task("shop","pending")
		return true
	end
	local waiting_barrier = false
	if run.in_airlock then
		if run.airlock_clock_seen == nil then
			run.airlock_clock_seen = (al_left ~= nil)
		elseif not run.airlock_clock_seen and al_left ~= nil then
			run.airlock_clock_seen = true
			run.airlock_open_at = now()
			run.talk_watch, run.approach_watch, run.talk_direct_until = nil, nil, nil
			run.progress, run.walk_direct, run.walk_detour, run.walk_osc = nil, nil, nil, nil
			run.path, run.last_move, run.nav_stick = nil, nil, nil
			run.barrier_locked, run.barrier_cache, run.barrier_tgt = nil, nil, nil
			run.wall_cells, run.wall_version = nil, (run.wall_version or 0) + 1
			run.plate_spot, run.plate_arrived, run.plate_settled, run.plate_recheck, run.plate_direct_until = nil, nil, nil, nil, nil
			run.bad_airlock_npcs = {}
			run.talk_retries = {}
			run.shop_timeout_at = {}
			if run.talked then
				for k, v in pairs(run.talked) do
					if v == "timeout" then run.talked[k] = nil end
				end
			end
			log("airlock: barrier opened (clock started) - resetting shop/nav state")
		end
		if al_left == nil then
			local team = Entity.GetTeamNum(hero)
			for _, u in ipairs(fight.heroes()) do
				if u ~= hero and Entity.GetTeamNum(u) == team and NPC.IsHero(u) and not NPC.IsIllusion(u) then
					waiting_barrier = true
					break
				end
			end
		end
	end
	local function in_this_room(n)
		return n ~= nil and not Entity.IsDormant(n) and not plates.is_old_npc(n) and not plates.is_bad_npc(n)
	end
	local hpos_room = Entity.GetAbsOrigin(hero)
	-- Pick the best REACHABLE matching NPC inside this backstage room.
	-- Always runs wall-aware GridNav pathing (even for a single candidate) and penalizes fogged / heavily detoured
	-- targets so we never walk straight into a fence toward an adjacent or previous backstage.
	local function pick_room_npc(pred, max_r)
		local list = {}
		for _, n in ipairs(fight.world()) do
			if n ~= hero and Entity.IsAlive(n) and in_this_room(n) then
				local nm = NPC.GetUnitName(n) or ""
				if pred(nm, n) then
					local o = Entity.GetAbsOrigin(n)
					local d = (o - hpos_room):Length2D()
					if d <= (max_r or 4600) then
						local vis = plates.point_visible(o)
						list[#list + 1] = {n = n, o = o, d = d, vis = vis}
					end
				end
			end
		end
		if #list == 0 then return nil, math.huge end
		local best_it, best_sc = nil, math.huge
		for _, it in ipairs(list) do
			-- Use near_path_ok (checks 220u walkable ring) so shopkeepers behind counters / NPCs on unwalkable rugs always match!
			local ok, plen = plates.near_path_ok(hpos_room, it.o, 220)
			if ok then
				local sc = plen
				-- Adjacent/previous backstage behind a closed fence sits in fog of war: strongly prefer lit targets
				if it.vis == false then sc = sc + 2800 end
				-- Huge detour ratio usually means looping through another sector/wall gap
				if it.d > 260 and plen > it.d * 2.8 + 750 then sc = sc + 2200 end
				if sc < best_sc then best_sc, best_it = sc, it end
			end
		end
		if best_it then return best_it.n, best_it.d end
		return nil, math.huge
	end
	-- Note: post-round heal is granted automatically as a buff; the backstage shrine is decorative only.
	if not ui.objectives:Get() then return false end

	-- Backstage chests FIRST (right upon entering backstage / on the way to the shop!):
	-- open BOTH required elite chests AND proactive bonus/treasure/wooden chests + crates/vases,
	-- then immediately scoop up their dropped gold/loot BEFORE visiting the shopkeeper!
	local function is_backstage_chest(name, n, for_quest)
		if for_quest and name ~= "npc_dota_dark_carnival_elite_chest" then return false end
		return scope.interact.chest_available(n, name,hero)
	end
	local function open_chest_npc(chest)
		return scope.interact.chest(hero, chest)
	end

	-- 1) Open required elite chests AND proactive backstage chests IMMEDIATELY upon entering backstage (before shopping!)
	local required = wants("OpenEliteChest")
	local skip_loot = run.al_suspect or NPC.HasModifier(hero,PLATE) or (al_left and al_left<=15)
		or ext.loot_unsafe(hero,fight.enemies(hero,Entity.GetAbsOrigin(hero),650))
	if not skip_loot then
		local item,info=plates.chest_drop(hero,al_left)
		if item and plates.approach_pickup(hero,item,info,math.max(4.2,info.d/math.max(200,NPC.GetMoveSpeed(hero) or 300)+1.4)) then
			return true
		end
	end
	if (required and not run.al_suspect) or (not skip_loot and run.in_airlock and run.objectives.OpenEliteChest == nil and now() - (run.airlock_at or now()) < 70) then
		local chest = pick_room_npc(function(name, n)
			return is_backstage_chest(name, n, true)
		end, required and 4200 or 3200)
		if chest and open_chest_npc(chest) then return true end
	end
	if not skip_loot and run.in_airlock and (now() - (run.airlock_at or now())) < 70 then
		local _, r_al = plates.ally_info(hero)
		local bc_range = (#r_al >= 2) and 1400 or 2600
		local t_bc = now()
		local bonus_chest = nil
		local stick_c = run.chest_stick
		if stick_c and t_bc < stick_c.until_t then
			local ok_e, e2 = pcall(Entity.Get, stick_c.idx)
			if ok_e and e2 and Entities.Contains(e2) and Entity.IsNPC(e2) and Entity.IsAlive(e2)
				and not (run.opened_chests and run.opened_chests[stick_c.idx])
				and is_backstage_chest(NPC.GetUnitName(e2 --[[@as CNPC]]), e2, false) then
				bonus_chest = e2
			else
				run.chest_stick = nil
			end
		end
		if not bonus_chest then
			bonus_chest = pick_room_npc(function(name, n)
				return is_backstage_chest(name, n, false)
			end, bc_range)
			if bonus_chest then run.chest_stick = {idx = Entity.GetIndex(bonus_chest), until_t = t_bc + 2.0} end
		end
		if bonus_chest and open_chest_npc(bonus_chest) then return true end
		-- Immediately grab loot dropped by the chest (or coins/lives right along our path) BEFORE shopping!
		local loot_r = (t_bc < (run.chest_loot_until or 0)) and 1600 or 750
		local early_drop, early_info = nearest_pickup(hero, loot_r, {fast = t_bc < (run.chest_loot_until or 0), check_path = true, include_physical = true})
		if early_drop and early_info and plates.approach_pickup(hero, early_drop, early_info, 3.6) then
			return true
		end
	end

	if wants("ClaimDoorPrize") then
		local npc = pick_room_npc(function(name)
			return name:find("door_prize", 1, true) ~= nil
		end, 4600)
		if npc and plates.watch_approach(hero, npc, "door_prize") then
			set_task("talk", "door prize"); talk_to(npc); return true
		end
	end
	local function is_event_npc(name)
		if not name or name == "" or name == SHOPKEEPER or name:find("door_prize", 1, true) then return false end
		if name:find(NPC_PREFIX, 1, true) == 1 then return true end
		if name:find("^npc_dota_dark_carnival_") then
			if name:find("shrine", 1, true) or name:find("chest", 1, true) or name:find("crate", 1, true)
				or name:find("vase", 1, true) or name:find("thinker", 1, true) or name:find("airlock", 1, true)
				or name:find("button", 1, true) or name:find("frog", 1, true) or name:find("broodmother", 1, true)
				or name:find("vip", 1, true) or name:find("prison", 1, true) or name:find("outpost", 1, true)
				or name:find("ringmaster_box", 1, true) or name:find("lamp", 1, true) or name:find("rope", 1, true)
				or name:find("tombstone", 1, true) then
				return false
			end
			for _, kw in ipairs({"event_npc", "scrappy", "crumpy", "souvenir", "scroll_dealer", "life_broker",
				"augment_smith", "augment_tuner", "egg_keeper", "egg", "ditto", "doozy", "tubby", "tonko",
				"zappy", "bashy", "splashy", "rubick", "ogre_magi"}) do
				if name:find(kw, 1, true) then return true end
			end
		end
		return false
	end
	local function approach_event_npc(npc)
		if not plates.watch_approach(hero, npc, NPC.GetUnitName(npc)) then return false end
		local idx = Entity.GetIndex(npc)
		local t = now()
		local w = run.talk_watch
		if not w or w.idx ~= idx then
			run.talk_watch = {idx = idx, since = t}
		elseif t - w.since > 11 then
			log("talk timeout", NPC.GetUnitName(npc), idx)
			run.talked[idx] = "timeout"
			run.talk_watch = nil
			return false
		end
		set_task("talk", NPC.GetUnitName(npc):gsub("^" .. NPC_PREFIX, ""):gsub("^npc_dota_dark_carnival_", ""))
		talk_to(npc)
		return true
	end
	if wants("TalkToEventNPC") then
		local npc = pick_room_npc(function(name, n)
			return is_event_npc(name) and not run.talked[Entity.GetIndex(n)]
		end, 4800)
		if not npc and now() - (run.last_dialog_end or -99) > 3.2 then
			-- Objective still incomplete after visiting all known NPCs: retry dismissed/walked/timed-out ones (up to 3x)
			run.talk_retries = run.talk_retries or {}
			local best, best_pri, best_d
			local hpos = Entity.GetAbsOrigin(hero)
			for _, n in ipairs(fight.world()) do
				if n ~= hero and Entity.IsAlive(n) and not Entity.IsDormant(n) and not plates.is_old_npc(n) then
					local name = NPC.GetUnitName(n)
					local idx = Entity.GetIndex(n)
					local tries = run.talk_retries[idx] or 0
					if is_event_npc(name) and tries < 3 then
						local o = Entity.GetAbsOrigin(n)
						local d = (o - hpos):Length2D()
						local banned = plates.is_bad_npc(n)
						local can_unban = banned and d <= 1400 and plates.point_visible(o) ~= false
						if (not banned or can_unban) and d <= 4400 and plates.near_path_ok(hpos, o, 220) then
							local st = run.talked[idx]
							local pri = (st == "walked" and 1) or (st == "dismiss" and 2) or (st == "timeout" and 3) or (banned and 5 or 4)
							if not best or pri < best_pri or (pri == best_pri and d < best_d) then
								best, best_pri, best_d = n, pri, d
							end
						end
					end
				end
			end
			if best then
				local bidx = Entity.GetIndex(best)
				run.talk_retries[bidx] = (run.talk_retries[bidx] or 0) + 1
				run.talked[bidx] = nil
				if run.bad_airlock_npcs then run.bad_airlock_npcs[bidx] = nil end
				log("talk retry", NPC.GetUnitName(best), run.talk_retries[bidx])
				npc = best
			end
		end
		if npc and approach_event_npc(npc) then return true end
	end
	local action = ext.shop_action(hero, al_left)
	if action == "wait" then set_task("shop"); return true end
	if action == "visit" then
		run.shop_finishes = run.shop_finishes or {}
		run.shop_timeout_at = run.shop_timeout_at or {}
		run.talk_retries = run.talk_retries or {}
		local npc = pick_room_npc(function(name, n)
			local idx = Entity.GetIndex(n)
			return name == SHOPKEEPER and (run.shop_finishes[idx] or 0) == 0 and run.talked[idx] ~= "timeout"
		end, 4800)
		local has_timed_out_shop = false
		if not npc and run.in_airlock then
			-- Recovery if the current room's shopkeeper was falsely retired (e.g. visible across a minigame fence)
			-- or sits behind a wide counter (>220u ring): accept a lit, close, reachable shopkeeper in this backstage.
			-- Also allow cooldown-gated retry (up to 3x) if a real shopkeeper timed out while barrier was opening!
			local t_now_s = now()
			local best_s, best_sd = nil, math.huge
			local retry_s, retry_sd = nil, math.huge
			for _, n in ipairs(fight.world()) do
				if n ~= hero and Entity.IsAlive(n) and not Entity.IsDormant(n) then
					local nm = NPC.GetUnitName(n) or ""
					local idx = Entity.GetIndex(n)
					if nm == SHOPKEEPER and (run.shop_finishes[idx] or 0) == 0 then
						local o = Entity.GetAbsOrigin(n)
						local d = (o - hpos_room):Length2D()
						local banned = plates.is_bad_npc(n)
						local vis_ok = plates.point_visible(o) ~= false
						if run.talked[idx] ~= "timeout" then
							if d <= 3600 and vis_ok and (not banned or d <= 1400)
								and plates.near_path_ok(hpos_room, o, 340) then
								if d < best_sd then best_s, best_sd = n, d end
							end
						else
							has_timed_out_shop = true
							local tries = run.talk_retries[idx] or 0
							local since_to = t_now_s - (run.shop_timeout_at[idx] or 0)
							if tries < 3 and since_to >= 6.0 and d <= 3600 and vis_ok
								and plates.near_path_ok(hpos_room, o, 340) then
								if d < retry_sd then retry_s, retry_sd = n, d end
							end
						end
					end
				end
			end
			if best_s then
				local sidx = Entity.GetIndex(best_s)
				if run.old_npcs then run.old_npcs[sidx] = nil end
				if run.old_npc_pts then
					local so = Entity.GetAbsOrigin(best_s)
					for pi = #run.old_npc_pts, 1, -1 do
						local p = run.old_npc_pts[pi]
						if (so.x - p.x) ^ 2 + (so.y - p.y) ^ 2 <= 240 * 240 then
							table.remove(run.old_npc_pts, pi)
						end
					end
				end
				if run.bad_airlock_npcs then run.bad_airlock_npcs[sidx] = nil end
				log("shop: recovered active backstage shopkeeper", sidx, string.format("d=%.0f", best_sd))
				npc = best_s
			elseif retry_s then
				local ridx = Entity.GetIndex(retry_s)
				run.talk_retries[ridx] = (run.talk_retries[ridx] or 0) + 1
				run.talked[ridx] = nil
				if run.bad_airlock_npcs then run.bad_airlock_npcs[ridx] = nil end
				run.talk_watch, run.approach_watch, run.talk_direct_until = nil, nil, nil
				run.path, run.progress, run.walk_direct, run.walk_detour, run.last_move = nil, nil, nil, nil, nil
				run.plate_spot, run.plate_settled, run.plate_recheck = nil, nil, nil
				log("shop: retry shopkeeper", ridx, "try", run.talk_retries[ridx], string.format("d=%.0f", retry_sd))
				npc = retry_s
			end
		end
		if npc and plates.watch_approach(hero, npc, "shopkeeper") then
			local idx = Entity.GetIndex(npc)
			local t = now()
			local d_shop = (Entity.GetAbsOrigin(npc) - hpos_room):Length2D()
			local w = run.talk_watch
			if not w or w.idx ~= idx then
				run.talk_watch = {idx = idx, since = t, best_d = d_shop, best_t = t}
			else
				if d_shop < (w.best_d or d_shop) - 80 then
					w.best_d, w.best_t = d_shop, t
				end
				-- While waiting behind the closed blue barrier for teammates (phase_left == nil),
				-- do NOT prematurely time out on a short 14s clock (allow up to 55s until barrier opens).
				local max_total = waiting_barrier and 55 or 18
				local max_stall = waiting_barrier and 50 or 10
				if (t - w.since > max_total) and (t - (w.best_t or w.since) > max_stall) then
					log("shop talk timeout", idx)
					run.talked[idx] = "timeout"
					run.shop_timeout_at[idx] = t
					run.talk_watch = nil
					npc = nil
				end
			end
			if npc then run.shop_click_at = now(); set_task("shop"); talk_to(npc); return true end
		elseif run.in_airlock and not has_timed_out_shop and (now() - (run.airlock_at or now())) < 18 then
			-- Shopkeeper is still dormant (>2400u down the backstage corridor right after entering the arch):
			-- explore deeper into the backstage first instead of prematurely locking onto StandOnPressurePlate!
			if plates.explore_corridor(hero) then return true end
		end
	end
	-- Multi-NPC / silent-HUD airlocks: visit any unvisited event NPC, shopkeeper,
	-- and sweep any remaining dropped coins / bonus lives / own affixes before parking on the pressure plate!
	if not skip_loot and run.in_airlock and (now() - (run.airlock_at or now())) < 70 then
		local extra = pick_room_npc(function(name, n)
			local idx = Entity.GetIndex(n)
			return is_event_npc(name) and not run.talked[idx] and (run.visits[idx] or 0) == 0
		end, 4200)
		if extra and approach_event_npc(extra) then return true end
		if not next(run.shop_finishes or {}) and run.objectives.GoShopping == nil and now() - (run.shop_closed or -99) > 4 then
			run.shop_finishes = run.shop_finishes or {}
			local shop_npc = pick_room_npc(function(name, n)
				local idx = Entity.GetIndex(n)
				return name == SHOPKEEPER and not run.talked[idx] and (run.visits[idx] or 0) == 0 and (run.shop_finishes[idx] or 0) == 0
			end, 4200)
			if shop_npc and approach_event_npc(shop_npc) then
				run.shop_click_at = now()
				set_task("shop")
				return true
			end
		end
		-- Sweep any remaining coins, bonus lives, tomes, and own affixes dropped in backstage
		local bdrop, binfo = nearest_pickup(hero, 2400, {fast = now() < (run.chest_loot_until or 0), check_path = true, include_physical = true})
		if bdrop and binfo and plates.approach_pickup(hero, bdrop, binfo, 4.2) then
			return true
		end
	end
	run.chest_watch = nil
	run.talk_watch = nil
	run.approach_watch = nil
	if wants("StandOnPressurePlate") or run.in_airlock then
		if stand_on_plate(hero) then return true end
	end
	if run.in_airlock and plates.explore_corridor(hero) then return true end
	return false
end

-- A closed Survive gate is a deadline, not a waypoint for empty waves.
-- Reserve a little extra time for a detour without pinning the hero to
-- the gate on a stale or unusually long cached path.
function plates.exit_window(left,travel,buf)
	if not left then return false end
	local hold=run.hold
	local window=math.min(35,math.max(12,travel+buf+4))
	-- Closing the distance reduces travel faster than the clock ticks.
	-- Latch this threshold for this gate so a short approach cannot send
	-- the hero back to mid-room again while the clock counts down.
	if hold then
		if hold.prepare_at and left<=hold.prepare_at then return true end
		hold.prepare_at=left<=window and left or nil
	end
	return left<=window
end

-- Keep a short intercept alive across the usual 170-unit return threshold.
-- Release control to the normal return route as soon as the time budget runs out.
-- A distant group just outside the old 650-unit crowd metric can cross
-- the road before the next cast finishes. Finish the approach, then defend.
function plates.exit_pressure(pos,units,distance,left,travel)
	if distance<=490 or left>math.min(14,math.max(10,travel+4)) or #units<4 then return false end
	local n,weight=0,0
	for _,u in ipairs(units) do
		if u.visible~=false and not (u.decoy or u.attack_only or u.prio_destroy)
		and (u.hp or 1)>0 and (u.x-pos.x)^2+(u.y-pos.y)^2<=1050^2 then
			n=n+1
			weight=weight+math.max(1,u.weight or 1)
			if n>=8 or (n>=4 and weight>=9) then return true end
		end
	end
	return false
end

-- At distance the last seconds belong to travelling. An easy attack is
-- only free once the hero has reached the entrance. The estimate already
-- includes the longer of the direct and navigable routes.
function plates.exit_deadline(left,travel,distance,hp,weight)
	if distance<=490 or not left or left>22 then return false end
	local reserve=hp<0.44 and 4 or weight>=6 and 2.8 or 1.25
	return left<=travel+reserve
end

-- Don't release the route back to farming just because a unit blocks
-- the path. Try a short, checked lane (or phase) before another order.
function plates.exit_unjam(hero,pos,units,goal,t)
	local watch=run.exit_jam
	if not watch or watch.room~=run.encounter or t<watch.last or t-watch.last>0.65
		or (watch.pos-pos):Length2D()>62 then
		run.exit_jam={room=run.encounter,since=t,last=t,pos=pos}
		return false
	end
	watch.last=t
	if t-watch.since<0.40 or t<(watch.next_try or 0) or NPC.IsStunned(hero)
		or NPC.IsChannellingAbility(hero) or shared.dc_spotlight_active or shared.dc_dodger_pending then return false end
	local close={}
	for _,u in ipairs(units) do
		if u.visible~=false and not (u.decoy or u.attack_only) and (u.hp or 1)>0
			and (pos.x-u.x)^2+(pos.y-u.y)^2<=290^2 then close[#close+1]=u end
	end
	if #close<2 then return false end
	watch.next_try=t+0.38
	local moved=scope.breakout_step(hero,pos,close,t,goal,#close)
	if moved then
		run.last_move,run.walk_direct,run.walk_detour,run.path=nil,nil,nil,nil
		watch.since=t
		return true
	end
	return false
end

function plates.defend_exit(hero,units,hold,left,distance,speed,pull,open)
	if open or #units==0 or distance>360 or pull<1.15 then return false end
	if distance>170 and left<=1.3+1.25*distance/speed then return false end
	return combat_step(hero,units,nil,pull,hold,nil,false,left)
end

function plates.wave_search(hero,pos,exit)
	local start=run.stage_start_pos or run.safe
	local dest
	if start and exit and (exit-start):Length2D()>900 then
		local mid=Vector((start.x+exit.x)*0.5,(start.y+exit.y)*0.5,pos.z)
		dest=spot.snap_walkable(mid,360)
	end
	if not dest then dest=spot.arena_center(hero,pos) end
	if dest and (not exit or (dest-exit):Length2D()>450) and (dest-pos):Length2D()>220 then
		set_task("hunt")
		walk_to(dest,false)
	else
		-- No enemy, drop or objective is visible. Stay in the wave's
		-- spawn area instead of issuing a spurious move to the door.
		set_task("hunt","wave")
	end
	return true
end

-- Wave boxes are a short-lived positioning hint only. CP0 is the ground
-- anchor of summoning_box_target, CP1 is the rope above it. Never add a
-- particle to fight.enemies or the spell/taunt counts.
function ext.wave_box(hero,pos,units,t)
	local boxes=run.wave_boxes
	if not boxes then return false end
	-- Sample current form and bonuses (including Troll's stance) only while a marker exists.
	local ranged=NPC.IsRanged(hero)
	local range=(NPC.GetAttackRange(hero) or 150)+(NPC.GetAttackRangeBonus(hero) or 0)
	local stand=ranged and math.max(150,math.min(850,range-65))
		or (run._is_axe and 205 or math.max(110,math.min(205,range-20)))
	local contact=math.max(440,range+65)
	local space=ranged and math.min(320,stand*0.70) or 0
	local best,d
	for index,b in pairs(boxes) do
		-- The first marker can arrive before stage_step initializes the clock.
		b.stage=b.stage or run.stage_start_at
		if b.room~=run.encounter or b.stage~=run.stage_start_at or t<b.at or t>=b.expires then
			boxes[index]=nil
		elseif b.x then
			local gap=fight.dist(pos.x,pos.y,b.x,b.y)
			if gap<=math.max(560,stand+355) and (not best or gap<d) then best,d=b,gap end
		end
	end
	if not next(boxes) then run.wave_boxes=nil end
	if not best or not run.on or not ui.fight:Get() or not wants("Survive")
		or (run.anim and t<run.anim.t+run.anim.point)
		or fight.lc_duel or wants("DefeatBoss") or run.in_airlock or run.minigame or run.dialog or run.team_goal
		or run.guard_zone or run.survive_boss or run.interaction or fight.brawl or spot.active
		or (run.swing and t<(run.swing.release or 0)) or t<(shared.kiting_until or 0)
		or shared.dc_spotlight_active or shared.dc_dodger_pending or t<(shared.dodge_until or 0)
		or t<(run.manual_until or 0) or t<(run.external_until or 0) or t<(run.hazard_hold or 0)
		or t<(run.next_order or 0) or fight.busy(hero) or NPC.IsStunned(hero)
		or hp_frac(hero)<0.65 or (run.pressure and t<(run.pressure.until_t or 0))
		or spot.point_hazard(pos.x,pos.y,t)>=0.25 then return false end
	-- Release immediately to regular combat on actual contact. Don't
	-- abandon a captain, an objective or an approaching attacker.
	for _,u in ipairs(units) do
		if u.prio_destroy or u.big or u.elite or u.hero or u.caster_boss
			or fight.dist(pos.x,pos.y,u.x,u.y)<=math.max(contact,(u.reach or 0)+120)
			or fight.dist(best.x,best.y,u.x,u.y)<=300 then return false end
	end
	if spot.point_hazard(best.x,best.y,t)>=0.25 then return false end
	-- A ranged hero already in firing position stays there. If the box is
	-- landing on top of us, make a short step back, never across the spawn.
	if d>stand+40 or d<space then
		local field=fight.aw_field
		if field and t<field.until_t and fight.dist(pos.x,pos.y,field.x,field.y)<=field.r
			and hero_key(hero):gsub("_dc$","")=="arc_warden" then return false end
		local dx,dy=pos.x-best.x,pos.y-best.y
		if d>0 then dx,dy=dx/d,dy/d else dx,dy=1,0 end
		local offset=d<space and math.min(stand,d+330) or stand
		local x,y=best.x+dx*offset,best.y+dy*offset
		if not walkable(x,y,pos.z,pos.x,pos.y,t) then return false end
		for i=1,4 do
			local px,py=pos.x+(x-pos.x)*i/4,pos.y+(y-pos.y)*i/4
			if spot.point_hazard(px,py,t)>=0.25 then return false end
			if ranged then
				for _,other in pairs(boxes) do
					if other~=best and other.x and fight.dist(px,py,other.x,other.y)<space then return false end
				end
			end
		end
		set_task("approach","wave box")
		best.stopped=nil
		move_to(Vector(x,y,pos.z),false)
	else
		set_task("hold","wave box")
		if NPC.IsRunning(hero) and not best.stopped then
			best.stopped=order(ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)~=false
			if best.stopped then run.last_move=nil end
		end
	end
	if not best.logged then
		best.logged=true
		log("wave box",math.floor(best.x),math.floor(best.y),"gap",math.floor(d),"range",range,"stand",math.floor(stand))
	end
	return true
end

local function stage_step(hero)
	local pos = Entity.GetAbsOrigin(hero)
	if not run.safe then run.safe = pos end
	-- Never interrupt an active outpost/objective channel (unless spotlight forces moving, the door is open,
	-- a washout crowd is closing in, or we're critically hurt — then the channel is over, run!)
	local unsafe_loot = ext.loot_unsafe(hero,fight.enemies(hero,pos,650))
	if __hero_channel_like(hero)
		and not spot.active and not backstage_open() and hp_frac(hero) >= 0.24
		and (not ui.fight:Get() or #fight.enemies(hero,pos,520)<6) then
		set_task("optional", "channel")
		return true
	end
	run.survive_boss = ui.fight:Get() and wants("DefeatBoss") and boss_out_of_reach(hero)
	if ui.sideshows:Get() then
		local skind = side.detect_kind(hero)
		if skind then
			local ok_ss, res_ss = pcall(sideshow_step, hero, skind)
			if not ok_ss then
				log("sideshow error", skind, tostring(res_ss))
			elseif res_ss then
				return true
			end
		end
	end
	-- Explicit pressure-plate objective outside airlock (e.g. stage 3-3 / penultimate holdout 4-button start):
	-- Hold the button ONLY while StandOnPressurePlate is still incomplete (false) OR before the holdout wave
	-- actually begins (modifier_dark_carnival_holdout_waiting / no Survive clock ticking & no arena enemies).
	-- Once StandOnPressurePlate turns complete (+) AND the Survive wave/timer is running (or enemies spawn in arena),
	-- NEVER walk back to sit AFK on the empty start button!
	local bonus_done_early = run.brawl_done or side.brawl_done or side.mbox_done or side.cannon_done or side.globe_done or side.uni_done or side.rope_done
	local holdout_wait = NPC.HasModifier(hero, "modifier_dark_carnival_holdout_waiting")
	local holdout_wave_live = (run.objectives.StandOnPressurePlate == true)
		and (wants("Survive") or (phase_left() ~= nil) or (#fight.enemies(hero, pos, 2800) > 0))
	local on_stage_plate = (not holdout_wave_live)
		and (wants("StandOnPressurePlate") or (holdout_wait and NPC.HasModifier(hero, PLATE))
			or (run.objectives.StandOnPressurePlate == true and NPC.HasModifier(hero, PLATE) and not wants("Survive") and phase_left() == nil))
	if ui.objectives:Get() and on_stage_plate and not backstage_open() and not bonus_done_early then
		local near_e = ui.fight:Get() and fight.enemies(hero, pos, 600) or {}
		if #near_e == 0 then
			if sready.holdout_plate_step(hero) then return true end
			if wants("StandOnPressurePlate") then
				if stand_on_plate(hero) then return true end
				local _, rp_st, tc_st = plates.ally_info(hero)
				local anc_st = (rp_st[1] and rp_st[1].pos) or tc_st
				if sready.step(hero, "plate", anc_st, {rect_ok = true, quad_ok = true}) then return true end
				-- Buttons still deeper ahead in fog: walk out into the room so they enter vision and lock on!
				local fwd = hint_spot(hero) or run.arrow or exit_spot(hero, true) or spot.arena_center(hero, pos)
				if fwd and (fwd - pos):Length2D() > 260 then
					set_task("plate_go")
					walk_to(fwd, false)
					return true
				end
			elseif NPC.HasModifier(hero, PLATE) then
				if NPC.IsRunning(hero) then order(ORDER.DOTA_UNIT_ORDER_STOP) end
				set_task("plate", "holdout")
				return true
			end
		end
	end
	-- R'shan is coming / gate is ACTUALLY open (or boss is dead!): prioritize entering the exit immediately.
	-- Never fake `open = true` while a timed Survive/DefeatBoss clock is still running (GetBackstage can sit false early!).
	if wants("DefeatBoss") and not run.backstage_event and not run.arrow and (run.backstage_open or run.boss_killed) then
		run.backstage_open, run.boss_killed, run.backstage_since = false, false, nil
	end
	local open = backstage_open()
	-- Extra boss-stage safeguard: ONLY after DefeatBoss is no longer pending (DefeatBoss ~= false),
	-- at least 15s into the stage, with no live boss nearby, AND an ally on a ready plate >1200u away
	-- from the starting airlock (so lingering ready-plate modifiers right at stage transition NEVER false-trigger!).
	run.stage_start_at = run.stage_start_at or now()
	if not open and run.had_boss_obj and run.objectives.DefeatBoss ~= false
		and (now() - run.stage_start_at) >= 15 then
		local _, rpeers = plates.ally_info(hero)
		local far_ready = false
		for _, rp in ipairs(rpeers) do
			if not run.stage_start_pos or (rp.pos - run.stage_start_pos):Length2D() > 1200 then
				far_ready = true
				break
			end
		end
		if far_ready then
			local boss_alive = false
			for _, u in ipairs(fight.enemies(hero, pos, 4500)) do
				local un = NPC.GetUnitName(u.npc) or ""
				if un:find("_automaton$") or (spot.is_boss_unit and spot.is_boss_unit(un)) then
					boss_alive = true
					break
				end
			end
			if not boss_alive then
				if not run.boss_killed then run.boss_killed_at = now() end
				run.boss_killed = true
				run.backstage_open = true
				open = true
				log("gate OPEN (ally on ready plate after boss)")
			end
		end
	end
	local roshan, roshan_pos, roshan_dist = plates.find_roshan(hero)
	local roshan_live = roshan_pos ~= nil
	-- Keep retrieval ahead of regroup/normal combat, including the
	-- last few steps before the carrier modifier arrives.
	if not (open or roshan_live or run.in_airlock or run.minigame or run.survive_boss or run.guard_zone
		or fight.brawl or fight.lc_duel or spot.active or shared.dc_spotlight_active)
		and ui.optional:Get() and wants("Survive")
		and (not run.flee_lock or now()>=run.flee_lock.t) and scope.crystal_step(hero) then
		run.team_goal=nil
		return true
	end
	if not open then run.opt_open_since = nil end
	-- If the backstage gate JUST opened while we're inches from finishing a crystal delivery or VIP crystal mine
	-- (and R'shan isn't out), finish the last 2-6s of the objective instead of dragging the VIP off the crystal!
	if open and not roshan_live and not run.in_vestibule and not run.backstage_since
		and (not run.opt_open_since or now()-run.opt_open_since<6)
		and (not phase_left() or phase_left()<=0 or phase_left()>8) and ui.optional:Get()
		and (carrying_crystal(hero) or (spot.escort_active and spot.escort_active(hero) ~= nil))
		and optional_safe(hero) and optional_step(hero) then
		if not run.opt_open_since then run.opt_open_since = now() end
		return true
	end
	local want_exit = ui.objectives:Get() and (open or roshan_live)
		and (roshan_live or run.objectives.GetBackstage~=nil or run.backstage_open or run.boss_killed
			or run.objectives.Survive == true or run.objectives.DefeatBoss == true or run.arrow ~= nil)
	local locked=run.exit_route
	local exit_goal=want_exit and (run.arrow or (locked and locked.arrow and locked.goal)
		or exit_spot(hero,true) or hint_spot(hero) or run.last_exit_goal) or nil
	if want_exit and exit_goal then
		local t_now = now()
		-- FINALE urgency phases for the OPEN door (Survive curtain), by seconds left on the clock:
		-- 1 = clock is generous: calm approach; backing off a camped doorway is allowed.
		-- 2 = clock running out: push hard, the door matters more than another soaked pack.
		-- 3 = last seconds: commit at the doorway — the dodger does not get a say, we go IN.
		local fleft = phase_left()
		-- Note: on Survive stages, `fleft == 0` means the Survive timer finished and the gate just opened —
		-- NOT "0 seconds left until death"! Only an actively ticking `0 < fleft <= 8` countdown is phase 3,
		-- and suppressing Dodger (`finale_commit_until`) only applies near the doorway (<= 360u).
		local finale_phase = (fleft and fleft > 0) and (fleft > 20 and 1 or (fleft > 8 and 2 or 3)) or (roshan_live and 2 or 1)
		-- Post-kill boss coin sweep (controlled by UI toggle "Loot Boss Coins"):
		-- grab dropped boss coins / bonus lives / affixes within 3000u right after boss death (up to 10s cap)
		-- before rushing into the backstage exit! NEVER stop for coins if R'shan is alive!
		local enc_c = (run.encounter or ""):lower()
		local is_boss_room_now = run.boss_killed or run.objectives.DefeatBoss == true or run.had_boss_obj
			or enc_c:find("automaton", 1, true) ~= nil or enc_c:find("boss", 1, true) ~= nil
			or enc_c:find("cogliacci", 1, true) ~= nil or enc_c:find("ringmaster", 1, true) ~= nil
			or enc_c:find("puppet", 1, true) ~= nil
		local boss_just_died = (not roshan_live) and is_boss_room_now
			and (ui.boss_coins and ui.boss_coins:Get())
		if boss_just_died and not run.boss_killed_at then run.boss_killed_at = t_now end
		if boss_just_died and not run.backstage_since and run.objectives.GetBackstage~=true
			and (exit_goal-pos):Length2D()>420 and finale_phase~=3 and (t_now-(run.boss_killed_at or t_now))<10 and hp_frac(hero)>0.25 then
			local sweep_r = (fleft == nil or fleft > 14) and 3000 or 1400
			local b_coin, b_info = nearest_pickup(hero, sweep_r, {fast = true, coins_only = true, boss_sweep = true, check_path = true, safe_only = true, include_physical = true})
			-- A coin sitting safely inside the Puppet King's ring is fair game; nothing else is worth it while spotlighting
			local in_spot_ok = (not spot.active) or (b_info and spot.point_inside(b_info.pos.x, b_info.pos.y, 44))
			if b_coin and b_info and in_spot_ok then
				local near_threat = fight.enemies(hero, pos, 420)
				if #near_threat == 0 or hp_frac(hero) > 0.50 then
					if plates.approach_pickup(hero, b_coin, b_info, 3.6) then
						return true
					end
				end
			elseif (t_now - (run.boss_killed_at or t_now)) < 1.35 and run.last_boss_pos
				and (run.last_boss_pos - pos):Length2D() < 1400 and #fight.enemies(hero, pos, 500) == 0 then
				-- Short moment for boss death coin fountain to finish landing
				run.next_pickup_scan = 0
				set_task("pickup")
				return true
			end
		end
		if not run.backstage_since then
			-- Gate JUST opened: purge stale closed-curtain nav cache & drop any old kite heading immediately!
			run.backstage_since = t_now
			run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule, run.wall_cells, run.channel_wait, run.curtain_hold_t = nil, nil, nil, nil, nil, nil, nil
			run.exit_route,run.nav_stick,run.progress,run.door_side_t=nil,nil,nil,nil
			run.spot, run.path, run.mv, run.last_move, run.stuck_dirs = nil, nil, nil, nil, nil
			run.walk_detour, run.walk_direct = nil, nil
			run.exit_push, run.exit_push_ban, run.skirt, run.roshan_steer = nil, nil, nil, nil
			run.rush_commit_until, run.rush_blk_at = nil, nil
			run.redirect_move=nil
			run.opt_open_since, run.finale_commit_until = nil, nil
			if plates.clear_nav_cache then plates.clear_nav_cache() end
			shared.kiting_until = 0
			log("gate OPEN -> rushing exit", string.format("%.0f,%.0f (d=%.0f)", exit_goal.x, exit_goal.y, (exit_goal - pos):Length2D()))
			think_log("MOVE", "gate_open", string.format("Ворота открылись! Бегу насквозь через дверь (%.0f,%.0f) d=%.0f", exit_goal.x, exit_goal.y, (exit_goal - pos):Length2D()), 2.0)
		end
		local route=plates.exit_plan(hero,exit_goal,t_now)
		exit_goal=route.goal
		run.last_exit_goal=exit_goal
		local rush_s=t_now-run.backstage_since
		local dist_exit=(exit_goal-pos):Length2D()
		route.roshan_at=roshan_live and t_now or nil
		if not route.farm_done and (route.farm_at or (dist_exit<=700 and roshan_live)) then
			if open and not is_boss_room_now and not enc_c:find("^bonus_") and not enc_c:find("^sideshow_") and not enc_c:find("^minigame_")
				and plates.exit_farm(hero,route,roshan,roshan_pos,t_now,fleft) then return true end
			route.farm_done=true
			if route.farm_at then
				log("exit farm ended",string.format("%.1fs",t_now-route.farm_at))
				run.swing,run.last_move=nil,nil
			end
		end
		if run._dctx then plates.exit_dodge_ctx(run._dctx,hero,exit_goal,route,t_now) end
		local past_threshold=route.phase=="cross" and route.pending and route.depth>=260
		if route.phase=="inside" or past_threshold then
			shared.goal=nil
			run.finale_commit_until=route.phase=="inside" and t_now+0.25 or nil
			-- Only the confirmed interior can wait or interact with the next room.
			if run.objectives.StandOnPressurePlate==false and stand_on_plate(hero,exit_goal,550) then return true end
			if not route.wait_inside and run.objectives.GetBackstage~=true and run.objectives.StandOnPressurePlate~=true
				and #fight.enemies(hero, pos, 360)==0 then
				local _, rpeers, team_c = plates.ally_info(hero)
				local inner_tgt=nil
				for _,peer in ipairs(rpeers) do
					if peer.pos and not plates.is_old_point(peer.pos,160)
						and (peer.pos.x-exit_goal.x)*route.ux+(peer.pos.y-exit_goal.y)*route.uy>0
						and (peer.pos-pos):Length2D()>140 and plates.path_ok(pos,peer.pos) then inner_tgt=peer.pos; break end
				end
				if not inner_tgt and team_c and (team_c - pos):Length2D() > 360
					and (team_c.x-exit_goal.x)*route.ux+(team_c.y-exit_goal.y)*route.uy>0
					and (not run.safe or (team_c - run.safe):Length2D() > (exit_goal - run.safe):Length2D() + 100)
					and plates.path_ok(pos, team_c) then
					inner_tgt = team_c
				end
				if not inner_tgt then
					local rn = nearest_npc(hero, function(name, n)
						if plates.is_old_npc(n) or plates.is_bad_npc(n) then return false end
						local np=Entity.GetAbsOrigin(n)
						if (np.x-exit_goal.x)*route.ux+(np.y-exit_goal.y)*route.uy<0 then return false end
						return name:find(NPC_PREFIX, 1, true) == 1 or name == SHOPKEEPER
							or name == "npc_dota_dark_carnival_elite_chest" or name:find("door_prize", 1, true) ~= nil
					end, 1600)
					if rn then
						local ro = Entity.GetAbsOrigin(rn)
						if (ro - pos):Length2D() > 180 and plates.point_visible(ro) ~= false and plates.path_ok(pos, ro) then
							inner_tgt = ro
						end
					end
				end
				if inner_tgt then
					set_task("backstage")
					walk_to(inner_tgt, false)
					return true
				end
			end
			if route.phase=="inside" or route.wait_inside then
				run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.explore_pt = nil, nil, nil, nil
				if NPC.IsRunning(hero) and t_now >= (run.curtain_hold_t or 0) then
					run.curtain_hold_t = t_now + 0.60
					run.last_move, run.path = nil, nil
					order(ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)
				end
				set_task("backstage", "wait")
				return true
			end
		end
		if route.phase=="approach" and not (roshan_live and roshan_dist<900) then
			local bend,remaining=NAV.exit_bend(route,pos,exit_goal,t_now)
			if bend then
				route.progress=t_now
				run.walk_direct,run.walk_detour,run.exit_push,run.walk_osc=nil,nil,nil,nil
				set_task("backstage")
				shared.goal={x=bend.x,y=bend.y,until_t=t_now+0.6}
				if not carrying_crystal(hero) and (scope.techies_depart(hero,bend,t_now,roshan_pos) or plates.grapple_exit(hero,pos,bend,t_now,roshan_pos)) then return true end
				if run._is_cm and not carrying_crystal(hero) then
					local travel=math.max(dist_exit,remaining or 0)/math.max(200,NPC.GetMoveSpeed(hero))
					local slack=(fleft and fleft>0 and fleft or 18)-travel
					local rush=finale_phase==3 or (roshan_live and roshan_dist<1550) or rush_s>5.5 or is_boss_room_now
					if scope.cm_depart(hero,bend,t_now,dist_exit,slack,rush,false,roshan_pos) then return true end
				elseif run._is_axe and not carrying_crystal(hero) and dist_exit>480
					and scope.axe_exit_cover(hero,bend,t_now,0,hp_frac(hero)) then return true
				end
				move_to(bend,false)
				return true
			end
		end
		local eff_exit=path_length(pos,exit_goal)
		local through_pt=plates.door_through_pt(hero,exit_goal,route.step)
		local skip_door_clip=finale_phase==3 and dist_exit<=360
		run.finale_commit_until=skip_door_clip and (t_now+0.25) or nil
		if route.phase=="cross" then
			set_task("backstage","cross")
			shared.goal={x=through_pt.x,y=through_pt.y,until_t=t_now+0.5}
			local direct=NAV.clear_line_wide(pos,through_pt,22)
			if route.step~=0 and (not direct or route.step==1 or route.step==2) then
				local nudge=plates.door_side_step(route,pos)
				if nudge then move_to(nudge,false); return true end
			end
			if direct then
				if run._is_cm and (route.depth or 0)<0 and not carrying_crystal(hero)
					and scope.cm_depart(hero,through_pt,t_now,dist_exit,0,true,true,roshan_pos) then return true end
				move_to(through_pt,false,skip_door_clip)
			else
				walk_to(through_pt,false)
			end
			return true
		end
		local hp = hp_frac(hero)
		local exit_wp = waypoint(pos, through_pt)
		shared.goal = {x = exit_wp.x, y = exit_wp.y, until_t = t_now + 2.5}
		if not carrying_crystal(hero) and (scope.techies_depart(hero,exit_wp,t_now,roshan_pos) or plates.grapple_exit(hero,pos,exit_wp,t_now,roshan_pos)) then
			set_task("backstage")
			return true
		end
		-- Use Blink / Phase Boots / Bearings / Drums / Force Boots / Shukuchi / instant speed buffs to storm the open door!
		if run._is_cm and not carrying_crystal(hero) then
			local slack=(fleft and fleft>0 and fleft or 18)-math.max(dist_exit,eff_exit)/math.max(200,NPC.GetMoveSpeed(hero))
			local rush=finale_phase==3 or (roshan_live and roshan_dist<1550) or rush_s>5.5 or is_boss_room_now
			if scope.cm_depart(hero,exit_wp,t_now,dist_exit,slack,rush,false,roshan_pos) then
				set_task("backstage")
				return true
			end
		end
		if run._is_axe and dist_exit>480 and not carrying_crystal(hero)
			and scope.axe_exit_cover(hero,exit_wp,t_now,0,hp) then set_task("backstage"); return true end
		if t_now>=(route.mobility_at or 0) and plates.use_door_mobility(hero,pos,through_pt,dist_exit,stalled(pos,exit_goal,1.2)) then
			-- A rejected blink must not consume every tick at a closed corner.
			route.mobility_at=t_now+0.5
			set_task("backstage")
			return true
		end
		local roshan_close = roshan_live and roshan_dist < 900
		if roshan_live and roshan_dist < 920 then
			-- Active R'shan evasion: curve around R'shan's 400u insta-kill grab zone while sprinting toward the exit!
			local esc_pt = plates.roshan_escape_pt(pos, exit_wp, roshan_pos)
			if esc_pt then
				sustain(hero)
				set_task("backstage")
				move_to(esc_pt, false)
				return true
			end
		end
		-- Direct movement requires a clear corridor even near the door.
		local ep = run.exit_push
		if ep and (t_now >= ep.until_t or (ep.goal - exit_goal):Length2D() > 200) then
			run.exit_push, ep = nil, nil
		end
		local los_door=dist_exit<=1100 and NAV.clear_line_wide(pos,through_pt,22)
		local direct_safe=los_door and t_now>=(run.exit_push_ban or 0)
		local wp_off = false
		if not ep and direct_safe and dist_exit <= 900 and dist_exit > 1 and t_now >= (run.exit_push_ban or 0) then
			local wdx, wdy = exit_wp.x - pos.x, exit_wp.y - pos.y
			local wl = math.sqrt(wdx * wdx + wdy * wdy)
			local cos_w = wl > 25 and ((wdx * (exit_goal.x - pos.x) + wdy * (exit_goal.y - pos.y)) / (wl * dist_exit)) or 1
			wp_off = cos_w < 0.5 or eff_exit > dist_exit * 1.6 + 120
		end
		if direct_safe and not NPC.IsStunned(hero) and not (roshan_live and roshan_dist < 760)
			and (ep or wp_off or dist_exit <= 520
				or (stalled(pos, exit_goal, 1.1) and (dist_exit <= 680 or hp > 0.34))) then
			if not ep then
				ep = {goal = exit_goal, until_t = t_now + 3.0, best = dist_exit, chk_t = t_now}
				run.exit_push = ep
				log("exit: pushing through open gate directly", string.format("dist=%.0f", dist_exit))
			end
			if dist_exit < ep.best - 28 then
				ep.best, ep.chk_t = dist_exit, t_now
				ep.until_t = math.max(ep.until_t, t_now + 1.5)
			end
			if t_now - ep.chk_t <= 1.2 then
				set_task("backstage")
				move_to(through_pt, false, skip_door_clip)
				return true
			end
			-- Direct push stalled (pillar corner or ally/creep bodyblock): try a perpendicular 140u slide first!
			if t_now >= (run.door_side_t or 0) then
				run.door_side_t = t_now + 1.8
				local ddx, ddy = through_pt.x - pos.x, through_pt.y - pos.y
				local dl = math.max(1, math.sqrt(ddx * ddx + ddy * ddy))
				local side_s = ((math.floor(t_now) % 2 == 0) and 1 or -1)
				local sp = Vector(pos.x - (ddy / dl) * 140 * side_s + (ddx / dl) * 80, pos.y + (ddx / dl) * 140 * side_s + (ddy / dl) * 80, pos.z)
				if NAV.clear_line_wide(pos,sp,22) then
					ep.chk_t = t_now
					think_log("MOVE", "door_slide", string.format("Упёрся у двери — обхожу сбоку в (%.0f,%.0f)", sp.x, sp.y), 1.5)
					set_task("backstage")
					run.exit_push,run.exit_push_ban=nil,t_now+1.5
					run.path,run.nav_stick,run.walk_direct=nil,nil,nil
					move_to(sp,false)
					return true
				end
			end
			run.exit_push, run.exit_push_ban = nil, t_now + 2.2
			log("exit: direct push stalled, back to A*", string.format("dist=%.0f", dist_exit))
		end
		local units = ui.fight:Get() and fight.enemies(hero, pos, 950) or {}
		-- Check lane threat along the actual A* waypoint direction (NOT straight across a chasm!)
		local lane_threat = 0
		local wp_dist = (exit_wp - pos):Length2D()
		if wp_dist > 1 and #units > 0 then
			local dx, dy = (exit_wp.x - pos.x) / wp_dist, (exit_wp.y - pos.y) / wp_dist
			local check_len = math.min(wp_dist, 720)
			for _, u in ipairs(units) do
				local ux, uy = u.x - pos.x, u.y - pos.y
				local proj = ux * dx + uy * dy
				if proj > -40 and proj < check_len then
					local perp = math.abs(ux * (-dy) + uy * dx)
					if perp < 195 + (u.hull or 24) then
						lane_threat = lane_threat + (u.threat or u.weight or 1)
					end
				end
			end
		end
		local lane_clear = lane_threat <= 3.5
		-- Survival-first through an OPEN gate (user report: 30+ clowns zerged the bot at the crossing, hp 100->16%).
		-- Don't walk/burn straight into a clump camping the lane at low HP: kite toward the exit instead,
		-- the gate does NOT close on us. Only commit when the lane or HP actually allows it.
		local clump_threat = 0
		for _, u in ipairs(units) do
			if fight.dist(pos.x, pos.y, u.x, u.y) < 330 then
				clump_threat = clump_threat + (u.threat or u.weight or 1)
			end
		end
		local door_camped = clump_threat >= 5.0 and hp < 0.55
		-- Wide boss arenas can be 2500-4000u across: commit to the open exit when boss is dead or lane is clear,
		-- but never into a camped doorway with hp already falling.
		local boss_done = run.boss_killed or run.objectives.DefeatBoss == true
		local direct_commit = roshan_live or (not door_camped and (
			(boss_done and hp > 0.34 and (#units == 0 or lane_clear or rush_s > 2.5))
			or (lane_clear and eff_exit <= 4200 and hp > 0.32)
			or (eff_exit <= 860 and hp > 0.28)
			or (eff_exit <= 2200 and hp > 0.36)
			or (rush_s > 2.5 and eff_exit <= 4200 and hp > 0.32)))
		-- FINALE phases: 3 always commits at the door; 2 commits from close range regardless of a camp
		if finale_phase == 3 or (finale_phase == 2 and eff_exit <= 1600 and hp > 0.20) then direct_commit = true end
		-- Hysteresis: once committed (or mid-wall-detour), don't flap back to combat_step every 0.3s
		if direct_commit then
			run.rush_commit_until = t_now + 1.4
		elseif not door_camped and hp > 0.32 and (t_now < (run.rush_commit_until or 0) or (run.walk_detour and t_now < run.walk_detour.until_t)) then
			direct_commit = true
		end
		if direct_commit then
			sustain(hero)
			local sprint_only = finale_phase >= 3
			-- When R'shan is closing in (< 1400u), NEVER stop to cast spells or swing at creeps: pure sprint to backstage!
			if ui.fight:Get() and #units > 0 and not (roshan_live and roshan_dist < 1400) and not sprint_only then
				-- Instant/fast spells, shields (Crimson/Pipe), heals on the move
				if fight_step(hero, units, true, true, {kiting = true, exit_rush = true, max_cp = eff_exit > 480 and 0.22 or 0.05}) then
					set_task("backstage")
					return true
				end
				-- Only take a single anti-bodyblock swing if a mob is ACTUALLY in front of our movement vector
				-- (never stop for 3.5s attacking side/rear mobs when we're actually routing around a wall!)
				if finale_phase<3 and ui.fight:Get() and #units>=2 and not (roshan_live and roshan_dist<1200)
					and plates.exit_unjam(hero,pos,units,exit_wp,t_now) then return true end
				if finale_phase < 3 and stalled(pos, exit_goal, 1.8) and t_now >= (run.rush_blk_at or 0) and not NPC.IsStunned(hero) then
					local fdx, fdy = exit_wp.x - pos.x, exit_wp.y - pos.y
					local flen = math.sqrt(fdx * fdx + fdy * fdy)
					if flen > 1 then fdx, fdy = fdx / flen, fdy / flen end
					local blk, bd
					for _, u in ipairs(units) do
						local ux, uy = u.x - pos.x, u.y - pos.y
						local ud = math.sqrt(ux * ux + uy * uy)
						if ud < 155 and ud > 1 and (flen <= 1 or (ux * fdx + uy * fdy) / ud > 0.35)
							and clear_line(pos, Vector(u.x, u.y, pos.z)) and (not bd or ud < bd) then
							blk, bd = u, ud
						end
					end
					if blk then
						run.rush_blk_at = t_now + 1.4
						set_task("backstage")
						order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, blk.npc)
						return true
					end
				end
			end
			set_task("backstage")
			if finale_phase>=2 and direct_safe then
				move_to(through_pt,false,skip_door_clip)
			else
				walk_to(through_pt, false)
			end
			return true
		end
		if ui.fight:Get() and #units > 0 then
			local rush_pull = math.min(10.0, 5.2 + (eff_exit < 1400 and 2.2 or 0) + math.min(2.6, rush_s * 0.30))
			combat_step(hero, units, exit_wp, rush_pull, nil, through_pt, true)
			set_task("backstage")
			return true
		end
		set_task("backstage")
		walk_to(through_pt, false)
		return true
	elseif roshan_live and roshan_dist < 760 then
		local esc_pt = plates.roshan_escape_pt(pos, nil, roshan_pos)
		if esc_pt then
			sustain(hero)
			set_task("backstage")
			move_to(esc_pt, false)
			return true
		end
	else
		run.backstage_since = nil
		run.rush_commit_until, run.rush_blk_at = nil, nil
		run.in_vestibule,run.barrier_locked,run.exit_route,run.finale_commit_until=nil,nil,nil,nil
		run.exit_push, run.exit_push_ban, run.roshan_steer = nil, nil, nil
	end
	-- Survive stages: allow explicit exit timing without changing combat or navigation.
	-- On easy/safe rooms (healthy HP, manageable crowd), fight actively across the ENTIRE arena for 3★ Cogs & gold
	-- instead of camping AFK next to a closed door 35s early! Pull back early only when low HP, overwhelmed,
	-- or near the end of the clock.
	local is_bonus_closed = (not open) and (run.encounter or ""):lower():find("^bonus_") ~= nil
	local hold, hold_exit, hold_left, hunt_reach, corridor_goal, anchor_pull
	local free_wave, wave_exit, retreat_hint
	if ui.objectives:Get() and wants("Survive") and not wants("DefeatBoss") and not is_bonus_closed then
		local left = phase_left()
		local exit = exit_spot(hero)
		wave_exit=exit
		free_wave=not left or not exit
		exit=left and exit
		if exit then
			hold_exit, hold_left = exit, left
			hold = hold_spot(exit, pos)
			if run.hold_override and now() >= run.hold_override.until_t then run.hold_override = nil end
			local d = (hold - pos):Length2D()
			local bend,remaining
			if left<=35 then bend,remaining=NAV.exit_bend(run.hold,pos,hold,now()) end
			local plen = remaining or path_length(pos, hold)
			-- Detect corridor/maze ("кишка") stages both by detour ratio (plen > d * 1.22 around houses/walls)
			-- AND by long lane distance (>2600u with <45s left) or teammates already pushed far ahead toward the exit!
			local allies_ahead = 0
			for _, ah in ipairs(Heroes.InRadius(hold, 2400, Entity.GetTeamNum(hero), Enum.TeamType.TEAM_FRIEND, true, true) or {}) do
				if ah ~= hero and Entity.IsAlive(ah) and not NPC.IsIllusion(ah) then
					local ad = (Entity.GetAbsOrigin(ah) - hold):Length2D()
					if ad + 850 < d then allies_ahead = allies_ahead + 1 end
				end
			end
			local corridor = (plen > d * 1.22 and plen > 1100) or (d > 2600 and left < 45) or (allies_ahead >= 2 and d > 1500)
			local eff_d = math.max(d, plen)
			local speed = math.max(200, NPC.GetMoveSpeed(hero))
			local travel = math.max(1.22 * plen, 1.45 * d) / speed
			local hp_now = fight.combat_health(hero,hp_frac(hero))
			local units = ui.fight:Get() and fight.enemies(hero, pos, 1050) or {}
			local cw = 0
			for _, u in ipairs(units) do
				if fight.dist(pos.x, pos.y, u.x, u.y) <= 650 then
					cw = cw + (u.weight or 1)
				end
			end
			local lim_s = engage_limit(hero, hp_now)
			local overwhelmed = (hp_now < 0.72 and cw > lim_s * 1.45) or (cw > lim_s * 2.25)
			local in_danger = hp_now < 0.44 or overwhelmed
			-- Buffer before gate opens: tight when healthy & close (5s open / 8s corridor / 10s hurt)
			-- so the hero fights actively instead of camping AFK at an empty closed gate with 15s left!
			local buf = in_danger and 10 or (corridor and 8 or 5)
			-- Strong Schmitt-trigger hysteresis stops optional/capture <-> pull ping-pong,
			-- while releasing immediately once we're already close to the gate with plenty of clock left.
			free_wave=not plates.exit_window(left,travel,buf)
			-- A bad wave can force a retreat long before the usual exit window.
			-- Only inform the escape planner; do not order a healthy hero to wait.
			if free_wave and hp_now<0.49 and overwhelmed and left<=42 and eff_d>460 then
				retreat_hint=bend or (corridor and waypoint(pos,hold)) or hold
			end
			if free_wave then
				run.exit_commit_until,run.to_exit_lock,run.hold_override,run.gate_lane=nil,nil,nil,nil
			end
			local flood_raw = not free_wave and left < travel + buf
			local t_fl = now()
			if run._is_cm then
				run.cm_gate=left<=14 and d<=2300 and {at=t_fl,room=run.encounter,left=left} or nil
			end
			if flood_raw then
				-- Remember the route for the full retreat commitment. A long
				-- chain of dodges can postpone the next objective update.
				if not (run.guard_zone or run.minigame or run.dialog or run.interaction or run.in_airlock
					or fight.brawl or run.survive_boss or carrying_crystal(hero)) then
					run.gate_lane={room=run.encounter,t=t_fl,door=exit,via=bend or exit,
						path=bend and run.hold and run.hold.bend or nil,until_t=t_fl+math.min(4,math.max(1.5,left+0.6)),
						final=left<=7,swarm=overwhelmed or cw>=lim_s*1.6}
				else run.gate_lane=nil end
				run.exit_commit_until = t_fl + 4.0
			elseif run.exit_commit_until and (
				(t_fl >= run.exit_commit_until and left > travel + buf + 5.0)
				or (eff_d <= 600 and left > (in_danger and 9 or 6))
			) then
				run.exit_commit_until = nil
			end
			local flood = flood_raw or (run.exit_commit_until ~= nil)
			if flood and not free_wave and run.gate_lane and run.gate_lane.t==t_fl and eff_d>400 then
				local via=bend or waypoint(pos,hold) or hold
				if (scope.techies_depart(hero,via,t_fl,roshan_pos) or plates.grapple_exit(hero,pos,via,t_fl,roshan_pos)) then
					shared.goal={x=via.x,y=via.y,until_t=t_fl+0.65}
					set_task("to_exit")
					return true
				end
			end
			if run._is_cm and not free_wave and eff_d>460 and not run.survive_boss and not carrying_crystal(hero)
				and (flood or left<=travel+buf+1) and not run.swing then
				local via=bend or waypoint(pos,hold) or hold
				if scope.cm_depart(hero,via,t_fl,eff_d,left-travel,left<=travel+1.35,false,nil,units,true) then
					shared.goal={x=via.x,y=via.y,until_t=t_fl+0.65}
					set_task("to_exit")
					return true
				end
			end
			if run._is_axe and eff_d>410 and not run.survive_boss and not carrying_crystal(hero)
				and ((not free_wave and (flood or left<=travel+buf+4)) or retreat_hint or (hp_now<0.44 and cw>=2)) then
				local via=bend or waypoint(pos,hold) or hold
				if scope.axe_exit_cover(hero,via,t_fl,left-travel,hp_now,units) then
					shared.goal={x=via.x,y=via.y,until_t=t_fl+0.65}
					set_task("to_exit","axe")
					return true
				end
			end
			if run._is_sb and ui.fight:Get() and eff_d>600 and not carrying_crystal(hero)
				and ((not free_wave and (flood or left<=travel+buf+4)) or (in_danger and (hp_now<0.38 or overwhelmed)))
				and (cw>=3 or (cw>0 and hp_now<0.48))
				and scope.sb_exit_cover(hero,pos,bend or hold,t_fl) then
				set_task("to_exit")
				return true
			end
			-- Keep the next turn on the map. A desperate retreat may start
			-- before the normal travel window, but only through a clear lane.
			if ui.fight:Get() and cw>=4 and eff_d>600 and
				((not free_wave and (flood or left<=travel+buf+4)) or (retreat_hint and hp_now<0.43))
				and not (run.guard_zone or run.minigame or run.dialog or run.interaction or run.in_airlock
					or fight.brawl or run.survive_boss or carrying_crystal(hero) or run.swing)
				and t_fl>=(run.next_order or 0) then
				local via=bend or waypoint(pos,hold) or hold
				local slack=left-travel
				if scope.arc_cover(hero,units,t_fl,slack,hp_now,false)
					or (run._is_bex and scope.bex_exit_cover(hero,units,via,t_fl,slack,hp_now))
					or scope.exit_lane_step(hero,pos,units,via,t_fl,hp_now,slack) then
					shared.goal={x=via.x,y=via.y,until_t=t_fl+0.65}
					set_task("to_exit","pack")
					return true
				end
			end
			if not free_wave and not bend and run.hold and not carrying_crystal(hero) then
				local approach=run.hold.crowd_approach
				if approach and (t_fl<approach or t_fl-approach>1.3 or left>14 or eff_d<=490) then
					run.hold.crowd_approach=nil
				end
				if plates.exit_pressure(pos,units,eff_d,left,travel) then run.hold.crowd_approach=t_fl end
				local late=plates.exit_deadline(left,travel,eff_d,hp_now,cw)
				if late or (run.hold.crowd_approach and not stalled(pos,hold,1.1)) then
					set_task("to_exit",late and "deadline" or "pack")
					local via=waypoint(pos,hold) or hold
					shared.goal={x=via.x,y=via.y,until_t=t_fl+0.65}
					if late and ui.fight:Get() and cw>=2 and plates.exit_unjam(hero,pos,units,via,t_fl) then return true end
					if not late and ui.fight:Get() and cw>=2 and scope.arc_cover(hero,units,t_fl,left-travel,hp_now,false) then return true end
					if run._is_cm and ui.fight:Get() and cw>=3
					and scope.cm_exit_cover(hero,units,t_fl,left-travel,hp_now) then return true end
					walk_to(hold,false)
					return true
				end
			end
			if bend and not free_wave and eff_d>600 and left<=travel+buf+4 then
				run.progress,run.walk_detour,run.walk_direct,run.walk_osc=nil,nil,nil,nil
				set_task("to_exit")
				shared.goal={x=bend.x,y=bend.y,until_t=t_fl+0.6}
				if run._is_cm and ui.fight:Get() and cw>0 and (overwhelmed or hp_now<0.7 or cw>=3)
					and scope.cm_exit_cover(hero,units,t_fl,left-travel,hp_now) then return true end
				move_to(bend,false)
				return true
			end
			local escort_live = spot.escort_active and (spot.escort_active(hero) ~= nil) or false
			if ui.optional:Get() and (carrying_crystal(hero) or escort_live) and optional_safe(hero) and optional_step(hero) then return true end
			-- Never start walking 2000u away to an optional capture point when within 8s of the exit-flood window!
			local opt_time_ok = (not flood) and (left > travel + buf + 8.0)
			if not unsafe_loot and opt_time_ok and ui.optional:Get() and optional_safe(hero) and optional_step(hero) then return true end
			-- Smooth time-scaled roam radius around the gate: when already close with 10-15s left, stay free
			-- to fight packs within ~1200-2300u instead of idling at an empty closed door!
			local safe_roam = math.max(240, (left - (in_danger and 8 or 5)) * speed * 0.65)
			local leash = left <= 4.5 and 220 or (flood and math.max(in_danger and 360 or 520, math.min(1400, safe_roam)) or 2600)

			-- Smooth Rolling Advance: starting at left <= 24s, gently lean fights toward the gate
			local pull_win = in_danger and 28 or 22

			if left <= math.max(7, buf + 2) then
				anchor_pull = 1.25 + (1 - left / math.max(7, buf + 2)) * 1.15
			elseif left <= pull_win then
				anchor_pull = 0.28 + (pull_win - left) / math.max(8, pull_win) * 0.72
			else
				anchor_pull = (in_danger and 0.22) or 0.08
			end
			local hurt = not flood and hp_now < 0.42
			local shrink_t = in_danger and 12 or 6

			local reach = math.max(leash, (left - shrink_t) * speed * 0.72)
			-- Leash hysteresis: once moving to_exit (eff_d > eff_lim), keep closing until <= eff_lim - 220u
			-- so we never bounce 519u <-> 521u between fight/approach and to_exit!
			local eff_lim = flood and leash or reach
			if free_wave then
				run.to_exit_lock=nil
			elseif eff_d > eff_lim then
				run.to_exit_lock = true
			elseif eff_d <= math.max(200, eff_lim - 220) then
				run.to_exit_lock = nil
			end
			local far = not free_wave and ((eff_d > eff_lim) or (run.to_exit_lock == true and flood))
			local fighting = (not flood or (left > 5.5 and eff_d <= eff_lim and not in_danger and not run.to_exit_lock)) and #units > 0 and eff_d <= reach
			-- CRITICAL anti-jerk invariant: when left <= 20s, hunt_reach NEVER exceeds (eff_lim - 120)
			-- so the hero never walks out toward a mob only to get immediately yanked back by `far`!
			local raw_hunt = (left > 20 and not in_danger) and 5800
				or (left > 10 and math.max(1400, safe_roam) or (left > 5.5 and math.max(600, safe_roam) or 280))

			hunt_reach = (left <= 20) and math.min(raw_hunt, math.max(260, eff_lim - 120)) or raw_hunt
			if fighting then run.progress = nil end
			if not free_wave and (corridor or left <= 24) and fighting and eff_d > math.min(leash, corridor and 1100 or leash) then corridor_goal = hold end
			local stuck, closest, slow = false, nil, 0
			if far and not hurt and not fighting then stuck, closest, slow = stalled(pos, hold, 10) end
			if stuck and closest and #units == 0 and not run.hold_override then
				run.hold_override = {pos = closest, until_t = now() + 12}
				run.progress = nil
				log("exit hold out of reach, waiting at", string.format("%.0f,%.0f", closest.x, closest.y))
				hold, d, eff_d = closest, (closest - pos):Length2D(), (closest - pos):Length2D()
				far = eff_d > (flood and leash or reach)
			end
			if not free_wave and not open and not bend and plates.evade_at_gate(hero,pos,units,hold,left,eff_d,speed,hp_now,t_fl) then return true end
			if not free_wave and plates.defend_exit(hero,units,hold,left,eff_d,speed,anchor_pull,open) then return true end
			if far and not hurt and not fighting then
				local urgency = flood and math.min(3.5, math.max(1.5, (travel + buf - left) / 4.2)) or (corridor and 1.35 or 1.15)
				if flood then urgency = math.min(4.0, urgency + math.min(1.6, slow / 5.5)) end
				-- Final doorway commit: only in the last 5s (8s if hurt/overwhelmed), walk straight into the arch
				local final_door_t = in_danger and 8 or 5
				if left <= final_door_t and eff_d <= 600 then
					set_task("to_exit")
					if ui.fight:Get() and #units > 0 then
						fight_step(hero, units, true, true, {kiting = true, max_cp = 0.12})
					end
					walk_to(hold,false)
					return true
				end
				local close_for_exit = false
				if ui.fight:Get() and #units > 0 then
					for _, u in ipairs(units) do
						if fight.dist(pos.x, pos.y, u.x, u.y) <= 520 then close_for_exit = true break end
					end
				end
				if ui.fight:Get() and #units > 0 and close_for_exit then
					-- Let combat_step own task cleanly (prevents to_exit <-> kite flip-flop log spam!)
					combat_step(hero, units, waypoint(pos, hold), urgency, hold, hold, false)
					return true
				end
				set_task("to_exit")
				if ui.fight:Get() then
					local poke = #units > 0 and units or fight.enemies(hero, pos, 1300)
					if #poke > 0 then
						local poke_cp = (left > 5 and hp_now > 0.35) and 0.32 or 0.18
						fight_step(hero, poke, true, true, {kiting = true, max_cp = poke_cp})
					end
				end
				walk_to(hold,false)
				return true
			end
			-- Final-seconds door hold: once within the last 5s (8s if hurt/overwhelmed), NEVER fall through
			-- to the 1400u general combat block and chase stragglers backward away from the exit!
			if not hurt and left <= (in_danger and 8 or 5) then
				if eff_d > 170 then
					local close_for_exit = false
					if ui.fight:Get() and #units > 0 then
						for _, u in ipairs(units) do
							if fight.dist(pos.x, pos.y, u.x, u.y) <= 460 then close_for_exit = true; break end
						end
					end
					if ui.fight:Get() and #units > 0 and close_for_exit then
						combat_step(hero, units, waypoint(pos, hold), math.max(anchor_pull or 2.0, 2.2), hold, hold, false)
						return true
					end
					set_task("to_exit")
					if ui.fight:Get() and #units > 0 then
						fight_step(hero, units, true, true, {kiting = true, max_cp = 0.12})
					end
					walk_to(hold,false)
					return true
				elseif ui.fight:Get() and #units > 0 then
					combat_step(hero, units, nil, math.max(anchor_pull or 2.0, 2.2), hold)
					return true
				else
					set_task("hold")
					return true
				end
			end
		end
	elseif run.survive_boss then
		-- When surviving a truly unkillable Act 1/2 boss clock, only lean toward the exit in the final 14s
		local left = phase_left()
		local exit = left and left <= 28 and exit_spot(hero)
		if exit then
			hold, hold_exit, hold_left = hold_spot(exit,pos), exit, left
			anchor_pull = left<=9 and 3.0 or 1.9
		end
	end
	-- optional objective first, unless something is already on top of us
	if not unsafe_loot and not hold and ui.optional:Get() and wants("Survive") and optional_safe(hero) and optional_step(hero) then return true end
	-- On non-timed gauntlet/corridor stages (no Survive / DefeatBoss), keep advancing toward exit/hint while fighting
	-- NEVER pull toward the closed exit during Big Top Brawl or ANY bonus_* minigame before backstage_open()!
	local is_brawl = (run.encounter == "bonus_player_battle") and not open
		and not run.brawl_done and not side.brawl_done
		and (run.brawl_state ~= nil and run.brawl_state.started == true and not run.brawl_state.done)
	local push_goal = corridor_goal
	if not is_brawl and not is_bonus_closed and not push_goal and ui.objectives:Get() and not wants("Survive") and not wants("DefeatBoss") then
		push_goal = (open and run.arrow) or hint_spot(hero) or (not run.timed_stage and exit_spot(hero)) or nil
	end
	local enc_l = (run.encounter or ""):lower()
	-- ringmaster = King of Puppets room; "king" catches combat_king-style slugs for the same boss;
	-- round >= 14 or combat_14/15/16 is ALWAYS the final Cogliacci arena even before HUD populates DefeatBoss!
	local is_boss_enc = enc_l:find("boss", 1, true) ~= nil or enc_l:find("cogliacci", 1, true) ~= nil
		or enc_l:find("automaton", 1, true) ~= nil or enc_l:find("puppet", 1, true) ~= nil
		or enc_l:find("finale", 1, true) ~= nil or enc_l:find("ringmaster", 1, true) ~= nil
		or enc_l:find("king", 1, true) ~= nil
		or enc_l:find("combat_14", 1, true) ~= nil or enc_l:find("combat_15", 1, true) ~= nil or enc_l:find("combat_16", 1, true) ~= nil
		or ((shared.round_num or 0) >= 14)
	local live_boss, live_boss_pos, live_boss_inv = nil, nil, false
	if not open and not run.boss_killed then
		live_boss, live_boss_pos, live_boss_inv = spot.find_any_boss(hero, pos)
	end
	local is_survive_wave = wants("Survive") and not wants("DefeatBoss")
	local is_boss_stage = (not open and not run.boss_killed and not is_survive_wave)
		and (wants("DefeatBoss") or run.had_boss_obj
			or (spot.boss ~= nil and spot.is_stage_boss(spot.boss))
			or (live_boss ~= nil and spot.is_stage_boss(live_boss))
			or is_boss_enc)
	-- Urgent low-HP healing cube / orb grab on boss stages (even when Loot Boss Coins is off!)
	-- Guarded against boss proximity + path-through-boss + cooldown hysteresis so pickup NEVER ping-pongs with evade!
	if is_boss_stage then
		local t_bp = now()
		local hp_low = hp_frac(hero)
		if hp_low < 0.46 and t_bp >= (run.boss_pickup_cd or 0) then
			local near_foes = fight.enemies(hero, pos, 580)
			local close_danger = false
			local already_orb = run.pickup_watch ~= nil and hp_low < 0.30
			local mob_cut = already_orb and 205 or 340
			local boss_cut = already_orb and 440 or 560
			for _, u in ipairs(near_foes) do
				local ud = fight.dist(pos.x, pos.y, u.x, u.y)
				if (u.big and ud < boss_cut) or ud < mob_cut then
					close_danger = true
					break
				end
			end
			if close_danger then
				-- Hold off retrying mid-fight orb sprint for 2.2s so we don't oscillate every 0.2s at the 560u edge
				run.boss_pickup_cd = t_bp + 2.2
			else
				local pick_r = (hp_low < 0.30 and #near_foes == 0) and 1700 or 1250
				local hdrop, hinfo = nearest_pickup(hero, pick_r, {fast = true, safe_only = true, heal_priority = true, heal_only = true, hp_thresh = 0.62, include_physical = true})
				if hdrop and hinfo then
					local in_spot_ok = (not spot.active) or spot.point_inside(hinfo.pos.x, hinfo.pos.y, 44)
					-- Reject any orb whose straight path walks straight through a boss/heavy enemy!
					local path_clear = true
					local sx, sy = hinfo.pos.x - pos.x, hinfo.pos.y - pos.y
					local slen2 = sx * sx + sy * sy
					if slen2 > 100 then
						for _, u in ipairs(fight.enemies(hero, pos, pick_r + 300)) do
							if u.big then
								local proj = ((u.x - pos.x) * sx + (u.y - pos.y) * sy) / slen2
								if proj > 0.05 and proj < 0.95 then
									local cx, cy = pos.x + sx * proj, pos.y + sy * proj
									if fight.dist(u.x, u.y, cx, cy) < 460 then
										path_clear = false
										break
									end
								end
							end
						end
					end
					if in_spot_ok and path_clear then
						if ui.fight:Get() then
							local poke_h = fight.enemies(hero, pos, 1100)
							if #poke_h > 0 then fight_step(hero, poke_h, true, true, {kiting = true, max_cp = 0.16}) end
						end
						if plates.approach_pickup(hero, hdrop, hinfo, 3.2) then return true end
					end
				end
			end
		end
	end
	-- Mid-fight boss coin pickup DISABLED (bug: robbed boss DPS, got the hero killed).
	-- Coins don't despawn — the post-kill sweep above collects them.
	if ui.fight:Get() then
		-- Boss & Brawl arenas are wide spaces: engage up to 3400u directly before dropping to map-wide hunt!
		-- On boss stages, only apply the extended 3400u radius to bosses (keep normal creeps <= 1400u),
		-- and during the first 12s after stage start drop non-boss stragglers lingering behind in the previous room.
		local raw_units = fight.enemies(hero, pos, (is_boss_stage or is_brawl) and 3400 or 1400)
		if is_boss_stage and not is_brawl and #raw_units > 0 then
			local fresh_bs = (now() - (run.stage_start_at or 0)) < 12.0
			local prev_bs = fresh_bs and run.prev_room_pos or nil
			local exit_bs = fresh_bs and exit_spot(hero) or nil
			local team_bs = nil
			if fresh_bs then
				local _, _, tc_bs = plates.ally_info(hero)
				team_bs = tc_bs
			end
			local my_ex_d = exit_bs and fight.dist(pos.x, pos.y, exit_bs.x, exit_bs.y) or nil
			local my_pr_d = prev_bs and fight.dist(pos.x, pos.y, prev_bs.x, prev_bs.y) or nil
			local my_tm_d = team_bs and fight.dist(pos.x, pos.y, team_bs.x, team_bs.y) or nil
			local filtered = {}
			for _, u in ipairs(raw_units) do
				local is_b = u.big or (u.prio_destroy ~= nil) or spot.is_boss_unit(u.name, u.npc)
				local du = fight.dist(pos.x, pos.y, u.x, u.y)
				local keep = is_b or (du <= 1400)
				if keep and not is_b and fresh_bs and du > 550 then
					if prev_bs and my_pr_d and fight.dist(u.x, u.y, prev_bs.x, prev_bs.y) + 450 < my_pr_d then
						keep = false
					elseif exit_bs and my_ex_d and fight.dist(u.x, u.y, exit_bs.x, exit_bs.y) > my_ex_d + 650 then
						keep = false
					elseif team_bs and my_tm_d and my_tm_d > 750 and fight.dist(u.x, u.y, team_bs.x, team_bs.y) > my_tm_d + 650 then
						keep = false
					end
				end
				if keep then filtered[#filtered + 1] = u end
			end
			raw_units = filtered
		end
		if is_boss_stage and live_boss and not is_brawl and not run.survive_boss and
			spot.follow_cog(hero,live_boss,live_boss_inv,raw_units,pos,now()) then return true end
		local units, has_reach = spot.filter_reachable(pos, raw_units, now())
        run.team_goal=nil
        if free_wave and not (push_goal or is_boss_stage or is_brawl or open or run.minigame
            or run.in_airlock or run.guard_zone or run.survive_boss or fight.lc_duel or carrying_crystal(hero))
            and wave_exit and wants("Survive") and TEAM.regroup then
            run.team_goal=TEAM.regroup(hero,pos,wave_exit,hold_left,run.encounter,now())
            if run.team_goal then
                set_task("regroup")
                if #units==0 then
                    walk_to(run.team_goal,false)
                    return true
                end
                -- Combat can still fire, cast and sidestep on the way.
                if combat_step(hero,units,waypoint(pos,run.team_goal),2.15,nil,run.team_goal) then return true end
            end
        end
		if run.wave_boxes and free_wave and not (push_goal or retreat_hint or is_boss_stage or open
			or is_brawl or carrying_crystal(hero)) then
			local left=hold_left or phase_left()
			-- The first spawn can precede the round timer.
			if ((left and left>8) or (not left and run.stage_start_at and now()-run.stage_start_at<4))
				and ext.wave_box(hero,pos,raw_units,now()) then return true end
		end
		if #units > 0 and (has_reach or not is_boss_stage) then
			run.combat_since = run.combat_since or now()
			-- A stale arrow or a late objective update must not pull the tank
			-- toward the closed exit when a stage boss is already in combat.
			local fighting_boss = is_boss_stage and not run.survive_boss and not is_brawl
				and (wants("DefeatBoss") or (live_boss and spot.is_stage_boss(live_boss)))
			if fighting_boss then
				if combat_step(hero, units) then return true end
			elseif push_goal and (push_goal - pos):Length2D() > 280 then
				local p_pull = corridor_goal and 1.15 or 1.45
				if combat_step(hero, units, waypoint(pos, push_goal), p_pull, nil, push_goal) then return true end
			else
				-- On killable boss stages, NEVER drift toward the exit — keep full aggression on the boss!
				local anchor_ok=not free_wave and (not is_boss_stage or run.survive_boss)
				local eff_hold=anchor_ok and hold or nil
				local eff_pull=anchor_ok and anchor_pull or nil
				if run.survive_boss and eff_hold and (eff_hold-pos):Length2D()>515 then
					if combat_step(hero,units,waypoint(pos,eff_hold),eff_pull,eff_hold,eff_hold) then return true end
				elseif combat_step(hero,units,nil,eff_pull,eff_hold,nil,false,nil,retreat_hint) then return true end
			end
		else
			run.combat_since = nil
		end
	end
	-- Quiet room button/plate pickup: includes penultimate / pre-boss 4-button rooms when no enemies have spawned yet!
	-- NEVER run pre-round start-button fallback after any minigame has already finished or while Big Top Brawl is active!
	-- Boss stages (Cogliacci, Automatons, Ringmaster, combat_14/15/16) have NO start pressure plates: even before HUD
	-- populates DefeatBoss (empty objectives right as the curtain opens), NEVER step onto stale backstage pads!
	if run.survive_boss and hold and not open then
		local aim=hold_left<=6 and hold_exit or hold
		set_task("to_exit")
		if (aim-pos):Length2D()>145 then walk_to(aim,false) end
		return true
	end
	local quiet_no_enemies = #fight.enemies(hero, pos, 3200) == 0
	local enc_low = (run.encounter or ""):lower()
	local bonus_done = run.brawl_done or side.brawl_done or side.mbox_done or side.cannon_done or side.globe_done or side.uni_done or side.rope_done
	local pads_allowed = open or wants("StandOnPressurePlate") or (not wants("DefeatBoss") and not is_boss_stage and not is_boss_enc)
	local may_have_start_pads = pads_allowed and (not open) and (not bonus_done) and (not is_brawl) and (wants("StandOnPressurePlate")
		or enc_low:find("^bonus_") ~= nil
		or enc_low:find("stage_3", 1, true) ~= nil or enc_low:find("act2_3", 1, true) ~= nil
		or enc_low:find("holdout", 1, true) ~= nil)
	if pads_allowed and ui.objectives:Get() and (not wants("Survive") or (hold_left and hold_left <= 4)) then
		local _, rpeers, team_c = plates.ally_info(hero)
		-- Filter out lingering PLATE modifiers right at the previous backstage exit during the first 8s of a new stage
		local valid_rpeers = rpeers
		if not open and not wants("StandOnPressurePlate") and #rpeers > 0 then
			local stage_age = now() - (run.stage_start_at or 0)
			if stage_age < 8.0 and run.stage_start_pos then
				valid_rpeers = {}
				for _, rp in ipairs(rpeers) do
					if (rp.pos - run.stage_start_pos):Length2D() > 850 then
						valid_rpeers[#valid_rpeers + 1] = rp
					end
				end
			end
		end
		if #valid_rpeers > 0 and (open or (not bonus_done and not is_brawl)) then
			if open then
				local rp_d = (valid_rpeers[1].pos - pos):Length2D()
				if rp_d > 520 then
					set_task("backstage")
					walk_to(valid_rpeers[1].pos, false)
					return true
				end
				if stand_on_plate(hero, valid_rpeers[1].pos, 520) then return true end
			else
				if stand_on_plate(hero) then return true end
				if sready.step(hero, "plate", valid_rpeers[1].pos, {rect_ok = true, quad_ok = true}) then return true end
			end
		elseif quiet_no_enemies and not open and not bonus_done and not is_brawl then
			-- Search for a fresh 2x2 / 4-button cluster ahead (even when all 4 bots are still grouped at the entrance!)
			local team_ahead = team_c and (team_c - pos):Length2D() > 500
			if may_have_start_pads or team_ahead then
				local cl_anchor = team_ahead and team_c or (hint_spot(hero) or run.arrow or pos)
				local cl = plates.find_cluster(hero, cl_anchor, 4200, run.stage_start_pos, 680)
				if #cl >= 3 and (may_have_start_pads or (team_c and (cl[1] - team_c):Length2D() <= 750)) then
					if stand_on_plate(hero) then return true end
					if sready.step(hero, "plate", cl[1], {rect_ok = true, quad_ok = true}) then return true end
				end
			end
			-- Wide 4-corner or 2x2 start button room without ready modifiers yet (e.g. penultimate fight / Brawl)
			if sready.step(hero, "plate", team_c, {strict = true, rect_ok = true, quad_ok = may_have_start_pads}) then return true end
		end
	end
	if ui.objectives:Get() and wants("OpenEliteChest") then
		local chest = nearest_npc(hero, function(name, n)
			return name == "npc_dota_dark_carnival_elite_chest" and scope.interact.chest_available(n, name)
		end)
		if chest and scope.interact.chest(hero, chest) then return true end
	end
	if ui.objectives:Get() and open and (wants("GetBackstage") or (run.arrow and not wants("Survive") and not wants("DefeatBoss"))) then
		if run.arrow then
			if (run.arrow - pos):Length2D() > 250 then
				set_task("backstage")
				walk_to(run.arrow)
				return true
			end
			return stand_on_plate(hero)
		end
	end
	if quiet_no_enemies and run._is_bex and ui.fight:Get() and not open and not hold and not unsafe_loot
		and not run.minigame and not run.in_airlock and not spot.active and not roshan_live and wants("Survive")
		and now()>=(run.bex_check_at or 0) and (phase_left() or 0)>12 and fight.has_relic(hero,"curse_whistle") then
		run.bex_check_at=now()+0.20
		if not fight.busy(hero) then
			local ctx={hero=hero,tag=TAG,hp=hp_frac(hero),units={}}
			local status,delay=fight.bex_step(hero,ctx)
			if status=="cast" then
				log("bex",ctx.cast_name,ctx.aim_log or "")
				run.next_order=now()+(delay or 0.3)+0.08
				run.last_move=nil
				return true
			end
		end
	end
	if not unsafe_loot and not hold and ui.optional:Get() and wants("Survive") and optional_step(hero) then return true end
	if sustain(hero) then return true end
	if ui.fight:Get() then
		local hp_l = hp_frac(hero)
		local mp_l = plates.mana_frac(hero)
		local need_res = hp_l < 0.72 or mp_l < 0.50
		-- When healthy (full HP/MP), ONLY grab high-value drops (life/affix/tome/coin) right along our path
		-- BEFORE hunting the next creep pack — never wander backwards for heal orbs or distant crates!
		if not spot.active and not unsafe_loot then
			local p_opts = {
				safe_only = true,
				include_physical = true,
				coins_only = not need_res,
				exit_pos = not free_wave and (hold or hold_exit) or nil, exit_left=hold_left, speed=NPC.GetMoveSpeed(hero),
			}
			local drop, dinfo = nearest_pickup(hero, need_res and 850 or 460, p_opts)
			if drop and plates.approach_pickup(hero, drop, dinfo, 3.0) then
				return true
			end
			if need_res and ext.can_break_crate(hero,is_boss_stage,hold_left) then
				local crate = nearest_npc(hero, function(name,n) return scope.interact.resource_crate(hero,n,name) end, 620)
				if crate then
					set_task("pickup")
					if attack_once(hero,crate) then return true end
				end
			end
		end
		-- nothing close: go after the enemy cheapest to reach and fight (map-wide 16000u on boss stages so
		-- distant bosses are ALWAYS detected instead of dropping into AFK "reposition"!).
		local t_now = now()
		local fresh_stage = (t_now - (run.stage_start_at or 0)) < (is_boss_stage and 12.0 or 7.0)
		local hunt_r = is_boss_stage and 16000 or (fresh_stage and 2400 or 9000)
		local raw_far = fight.enemies(hero, pos, hunt_r)
		local far, far_reach = spot.filter_reachable(pos, raw_far, t_now)
		local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
		local prev_rm = fresh_stage and run.prev_room_pos or nil
		local cur_exit = fresh_stage and exit_spot(hero) or nil
		local team_hm = nil
		if fresh_stage and is_boss_stage then
			local _, _, tc_hm = plates.ally_info(hero)
			team_hm = tc_hm
		end
		local my_exit_d = cur_exit and fight.dist(pos.x, pos.y, cur_exit.x, cur_exit.y) or nil
		local my_prev_d = prev_rm and fight.dist(pos.x, pos.y, prev_rm.x, prev_rm.y) or nil
		local my_team_d = team_hm and fight.dist(pos.x, pos.y, team_hm.x, team_hm.y) or nil
		local target, target_pack, best = nil, 0, math.huge
		if not spot.active and (far_reach or not is_boss_stage) then
			local pack_buckets
			if not is_boss_stage and #far > 16 then
				pack_buckets = {}
				for i = 1, #far do
					local o = far[i]
					local bk = math.floor(o.x / 700) * 65536 + math.floor(o.y / 700)
					local bl = pack_buckets[bk]
					if not bl then bl = {}; pack_buckets[bk] = bl end
					bl[#bl + 1] = o
				end
			end
			for _, u in ipairs(far) do
				-- On the first 7s (12s on boss stages) after stage start, ignore straggler enemies lingering in the previous room behind us
				local du = fight.dist(pos.x, pos.y, u.x, u.y)
				local is_b_far = u.big or spot.is_boss_unit(u.name, u.npc)
				local behind_prev = false
				if is_boss_stage and not is_b_far and du > 1400 and (fresh_stage or not live_boss) then
					behind_prev = true
				elseif fresh_stage and not is_b_far and du > (is_boss_stage and 550 or 1050) then
					if cur_exit and my_exit_d and fight.dist(u.x, u.y, cur_exit.x, cur_exit.y) > my_exit_d + (is_boss_stage and 650 or 950) then
						behind_prev = true
					elseif prev_rm and my_prev_d and fight.dist(u.x, u.y, prev_rm.x, prev_rm.y) + (is_boss_stage and 450 or 600) < my_prev_d then
						behind_prev = true
					elseif is_boss_stage and team_hm and my_team_d and my_team_d > 750 and fight.dist(u.x, u.y, team_hm.x, team_hm.y) > my_team_d + 650 then
						behind_prev = true
					end
				end
				-- holding the exit: keep hunting widely early; tighten smoothly as the door is about to open
				if not behind_prev and (free_wave or not hold or fight.dist(hold.x, hold.y, u.x, u.y) <= (hunt_reach or 1800)) then
					local pack = 0
					if not is_boss_stage then
						local ux, uy = u.x, u.y
						if pack_buckets then
							local bx0, by0 = math.floor(ux / 700), math.floor(uy / 700)
							for bdx = -1, 1 do
								for bdy = -1, 1 do
									local bl = pack_buckets[(bx0 + bdx) * 65536 + (by0 + bdy)]
									if bl then
										for bi = 1, #bl do
											local o = bl[bi]
											local odx, ody = ux - o.x, uy - o.y
											if odx * odx + ody * ody < 490000 then pack = pack + o.weight end
										end
									end
								end
							end
						else
							for _, o in ipairs(far) do
								local odx, ody = ux - o.x, uy - o.y
								if odx * odx + ody * ody < 490000 then pack = pack + o.weight end
							end
						end
					end
					local score = du + 500 * pack - ((is_boss_stage and u.big) and 550 or 0)
					if score < best then target, target_pack, best = u, pack, score end
				end
			end
		end
		if target then
			local tvec = Vector(target.x, target.y, pos.z)
			if stalled(pos, tvec, 2.8) then
				spot.mark_bad_target(target.npc, t_now, 9)
				log("unreachable hunt target skipped", target.name or "?")
			else
				-- a plain walk: the fight loop picks the target and the spacing once they're in sight
				local label = (is_boss_stage and target.big) and "approach" or (target_pack > engage_limit(hero, hp) and "pull" or "hunt")
				set_task(label)
				walk_to(tvec)
				return true
			end
		end
		-- Boss arena with no immediately targetable enemy:
		--  1) If a live boss exists anywhere on the map (even far away or temporarily invulnerable),
		--     advance smoothly toward it so we engage the instant it is in range/vulnerable!
		--  2) If the boss hasn't spawned yet after entering the room, walk straight to the TRUE arena center
		--     (`spot.arena_center`) to trigger boss spawn immediately instead of standing AFK at the door!
		if is_boss_stage and not spot.active then
			if spot.transition_wait(hero,t_now,live_boss) and not (live_boss and not live_boss_inv and Entity.GetHealth(live_boss)>1) then
				if run._is_largo and not shared.dc_dodger_pending and not (Enum.ModifierState.MODIFIER_STATE_ROOTED and NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_ROOTED))
				and not NPC.IsStunned(hero) and not fight.largo_hold(hero,t_now)
				and spot.largo_position(hero,{},pos,nil,nil,t_now,hp) then return true end
			set_task("hold","boss transition")
				return true
			end
			if live_boss_pos then
				local db = (live_boss_pos - pos):Length2D()
				local stand_off = live_boss_inv and 420 or math.max(180, (NPC.GetAttackRange(hero) or 150) - 40)
				if db > stand_off + 70 then
					-- Boss still alive & far: advance to the arena CENTER (roughly), not straight at a
					-- boss that might sit behind walls/chasm/fog — entering the room is what triggers the fight.
					local dest_b = nil
					if db > 1400 then
						local mid_b = spot.arena_center(hero, pos)
						if mid_b then dest_b = spot.snap_walkable(mid_b, 320) or mid_b end
					end
					dest_b = dest_b or spot.snap_walkable(live_boss_pos, 320) or live_boss_pos
					set_task("approach")
					walk_to(dest_b)
					return true
				end
			end
			local mid = spot.arena_center(hero, pos)
			if mid and (mid - pos):Length2D() > 240 then
				set_task("approach")
				-- re-issue at most every 1.3s: NPC.IsRunning flickers and other systems overwrite last_move,
				-- which used to leave the hero silently standing at the door. (user report: AFK at boss entrance)
				if (now() or 0) >= (run.boss_walk_next or 0) then
					run.boss_walk_next = now() + 1.3
					walk_to(mid)
				end
				return true
			end
			-- Boss door is open but nothing targetable yet and arena_center found nothing:
			-- DO NOT stand AFK at the entrance — push INTO the room along the most open direction
			-- away from where we came from. Entering the arena is what actually triggers the spawn.
			local base_p = run.airlock_entry or run.prev_room_pos or run.stage_start_pos
			local base_a = nil
			if base_p then
				local ax, ay = pos.x - base_p.x, pos.y - base_p.y
				local al = math.sqrt(ax * ax + ay * ay)
				if al > 1 then base_a = math.atan(ay / al, ax / al) end
			end
			local angles = base_a
				and {base_a, base_a + 0.55, base_a - 0.55, base_a + 1.1, base_a - 1.1, base_a + 1.65, base_a - 1.65, base_a + 2.2, base_a - 2.2}
				or {0, 0.7, -0.7, 1.4, -1.4, 2.1, -2.1, 3.0, -3.0}
			for _, a in ipairs(angles) do
				local step_pt = Vector(pos.x + math.cos(a) * 750, pos.y + math.sin(a) * 750, pos.z)
				if (not GridNav.IsTraversable) or GridNav.IsTraversable(step_pt) then
					set_task("approach")
					walk_to(step_pt)
					return true
				end
			end
			log("boss: no walkable entry direction found — pushing straight in")
			local fwd = base_a and Vector(pos.x + math.cos(base_a) * 650, pos.y + math.sin(base_a) * 650, pos.z) or nil
			if fwd then
				set_task("approach")
				walk_to(fwd)
				return true
			end
			set_task("reposition")
			return true
		end
		if spot.active then
			-- The safe circle is out there: order the walk INTO it, never just flip the task and stand.
			-- (user report: stood AFK while the circle was on the ground)
			if spot.best and not spot.point_inside(pos.x, pos.y, 40) then
				local dest = spot.safe_point_in(spot.best, spot.best.x, spot.best.y, pos.z, now())
				if dest and (dest - pos):Length2D() > 60 then
					set_task("spotlight_in")
					walk_to(dest)
					return true
				end
			end
			set_task("spotlight_in")
			return true
		end
		if hold then
			local min_roam_t = 10
			-- Boss stages keep the door shut until the boss spawns; walking to the room center
			-- accelerates the spawn (user report) — never stand AFK at the gate on a boss stage.
			if (is_boss_enc or wants("DefeatBoss")) and #fight.enemies(hero, pos, 3400) == 0 then
				local bmid2 = spot.arena_center(hero, pos)
				if bmid2 and (bmid2 - pos):Length2D() > 300 then
					set_task("approach")
					walk_to(bmid2)
					return true
				end
			end
			-- Don't stand AFK at the closed door when healthy and plenty of time remains:
			-- do optional objectives, grab pickups/crates, or go help teammates fighting in the arena!
			if ui.optional:Get() and (carrying_crystal(hero) or (spot.escort_active and spot.escort_active(hero) ~= nil)) and optional_safe(hero) and optional_step(hero) then
				return true
			end
			if hp >= 0.48 and hold_left and hold_left > min_roam_t then
				if not unsafe_loot and hold_left > min_roam_t + 3 and ui.optional:Get() and optional_safe(hero) and optional_step(hero) then
					return true
				end
				if not spot.active and not unsafe_loot then
					local need_r2 = hp < 0.72 or plates.mana_frac(hero) < 0.50
					local far_drop, fdinfo = nearest_pickup(hero, need_r2 and 1200 or 720, {
						safe_only = true,
						include_physical = true,
						coins_only = not need_r2,
						exit_pos = not free_wave and hold or nil, exit_left=hold_left, speed=NPC.GetMoveSpeed(hero),
					})
					if far_drop and fdinfo and (fdinfo.pos - hold):Length2D() <= (hunt_reach or 2200) then
						if plates.approach_pickup(hero, far_drop, fdinfo, 3.2) then return true end
					end
					-- Prioritize roaming toward active fighting teammates (where waves spawn) BEFORE breaking crates!
					if hold_left > min_roam_t + 3 then
						local peers, _, team_c = plates.ally_info(hero)
						local roam = team_c or (peers[1] and peers[1].pos)
						local mspd = math.max(220, NPC.GetMoveSpeed(hero) or 320)
						local max_back = (hold_left - 9) * mspd * 0.62
						if roam and (roam - pos):Length2D() > 520 and (roam - hold):Length2D() <= max_back then
							set_task("hunt")
							walk_to(roam)
							return true
						end
					end
					local crate_r = need_r2 and 900 or 360
					local far_crate = nearest_npc(hero, function(name,n) return scope.interact.resource_crate(hero,n,name) end, crate_r)
					if far_crate and ext.can_break_crate(hero,is_boss_stage) and (Entity.GetAbsOrigin(far_crate) - hold):Length2D() <= (hunt_reach or 2200) then
						set_task("pickup")
						if attack_once(hero,far_crate) then return true end
					end
				end
			end
			if free_wave then return plates.wave_search(hero,pos,wave_exit) end
			local wait_pt = (hold_left and hold_left <= 6 and hold_exit) and hold_exit or hold
			local tol = (hold_left and hold_left <= 8) and 130 or 200
			set_task("hold")
			if (hp >= 0.45 or (hold_left and hold_left <= 12)) and (wait_pt - pos):Length2D() > tol then
				walk_to(wait_pt)
			end
			return true
		end
		if free_wave then return plates.wave_search(hero,pos,wave_exit) end
		-- Corridor / gauntlet / post-boss fallback: when no visible mobs remain, walk ahead to exit / spawn next wave
		-- (NEVER walk to the closed exit during active Big Top Brawl PvP!)
		-- If the gate is open but the exit indicator is fogged/missing, follow ready allies (they walk it).
		local ally_lead = nil
		if open then
			local _, rpeers_g = plates.ally_info(hero)
			ally_lead = rpeers_g and rpeers_g[1] and rpeers_g[1].pos or nil
		end
		local nav_goal = (open and (run.arrow or exit_spot(hero, true) or ally_lead))
			or ((not is_brawl) and (not is_bonus_closed) and ui.objectives:Get() and (open or not wants("DefeatBoss")) and (exit_spot(hero, true) or hint_spot(hero)))
			or (open and ally_lead)
			or ((not is_brawl) and (not is_bonus_closed) and hint_spot(hero))
			or nil
		if is_brawl and not nav_goal then
			local bmid = sready.find_room_origin(hero, "brawl") or spot.arena_center(hero, pos)
			if bmid and (bmid - pos):Length2D() > 260 then
				set_task("sideshow", "brawl roam")
				walk_to(bmid)
				return true
			end
		end
		if nav_goal and (nav_goal - pos):Length2D() > 260 then
			set_task("to_exit")
			walk_to(nav_goal, true)
			return true
		end
		-- Pre-round start button / plate fallback when room is quiet, exit is STILL closed, and a button/quad/ready peer is visible
		-- NEVER hunt start buttons on boss stages (combat_15_cogliacci etc.) — walk straight into the arena instead!
		if ui.sideshows:Get() and not open and not is_brawl and not bonus_done and not is_boss_stage and not is_boss_enc
			and sready.step(hero, "start", nil, {strict = true, rect_ok = true, quad_ok = true}) then
			return true
		end
		-- If a boss/penultimate room hasn't started yet (0 enemies, gate closed) and buttons are still ahead in fog,
		-- step forward toward the arena center / hint instead of idling at the entrance!
		if not open and not is_brawl and quiet_no_enemies and (wants("DefeatBoss") or wants("StandOnPressurePlate") or is_boss_enc) then
			local amid = hint_spot(hero) or spot.arena_center(hero, pos)
			if amid and (amid - pos):Length2D() > 280 then
				set_task(wants("StandOnPressurePlate") and "plate_go" or "approach")
				walk_to(amid, false)
				log("boss: anti-afk -> stepping into the room", string.format("%.0f,%.0f", amid.x, amid.y))
				return true
			end
		end
	end
	-- Curtain-opened / quiet final-boss failsafe:
	-- When the final curtain opens (`ui_notification 0`), HUD objectives often go completely empty
	-- (`next(run.objectives) == nil`) and `left == nil`, `exit == nil` until heroes step onto the stage!
	-- NEVER stand idle behind an open curtain: follow forward allies, enter arena center, or push along
	-- the longest open GridNav ray into the boss room immediately!
	local curtain_quiet = (not open) and (not is_brawl) and quiet_no_enemies
		and (wants("DefeatBoss") or is_boss_stage or (next(run.objectives or {}) == nil)
			or ((shared.round_num or 0) >= 13)
			or (run.curtain_opened_at ~= nil and (now() - run.curtain_opened_at) <= 30.0))
	if curtain_quiet then
		-- 1) Follow any living teammate who already stepped deeper into the opened arena
		local peers_c, _, team_c2 = plates.ally_info(hero)
		local best_ally_pt, best_ally_d = nil, 0
		for _, pr in ipairs(peers_c or {}) do
			local dp = (pr.pos - pos):Length2D()
			local ds = run.stage_start_pos and (pr.pos - run.stage_start_pos):Length2D() or dp
			if dp > 240 and dp < 4800 and ds > 200 and ds > best_ally_d then
				best_ally_pt, best_ally_d = pr.pos, ds
			end
		end
		if best_ally_pt then
			set_task("approach")
			think_log("MOVE", "curtain_ally", string.format("Ширма открылась — бегу за союзником на арену (%.0f,%.0f) d=%.0f", best_ally_pt.x, best_ally_pt.y, (best_ally_pt - pos):Length2D()), 2.0)
			walk_to(best_ally_pt, false)
			return true
		end
		-- 2) Arena center / server hint
		local push = hint_spot(hero) or spot.arena_center(hero, pos)
		if push and (push - pos):Length2D() > 120 then
			set_task("approach")
			think_log("MOVE", "curtain_arena", string.format("Ширма открылась — выхожу в центр арены босса (%.0f,%.0f) d=%.0f", push.x, push.y, (push - pos):Length2D()), 2.0)
			walk_to(push, false)
			return true
		end
		-- 3) 16-ray open-corridor probe: push into the deepest traversable direction past the curtain!
		local best_ray_pt, best_ray_d = nil, 0
		for k = 0, 15 do
			local a = k * (math.pi / 8)
			local ux, uy = math.cos(a), math.sin(a)
			local clear_d = 0
			for dd = 120, 1800, 100 do
				local tp = Vector(pos.x + ux * dd, pos.y + uy * dd, pos.z)
				if (not GridNav.IsTraversable) or GridNav.IsTraversable(tp) then
					clear_d = dd
				else
					break
				end
			end
			if clear_d > best_ray_d then
				best_ray_d = clear_d
				local step_len = math.max(380, math.min(920, clear_d * 0.65))
				best_ray_pt = Vector(pos.x + ux * step_len, pos.y + uy * step_len, pos.z)
			end
		end
		if best_ray_pt and best_ray_d >= 360 then
			set_task("approach")
			think_log("MOVE", "curtain_ray", string.format("Ширма открылась — выбегаю на сцену по открытому лучу (%.0f,%.0f) clear=%.0f", best_ray_pt.x, best_ray_pt.y, best_ray_d), 2.0)
			walk_to(best_ray_pt, false)
			return true
		end
	end
	set_task("idle")
	return false
end

-- Dead with a life left, the mode lets us pick where to come back (dark_carnival_respawn).
-- Always prefers teleporting close to the stage EXIT (open door, exit hold, direction hint, or the
-- forward-most living ally), stepping back progressively if the server rejects a spot near a closed gate.
local REVIVE_RINGS = {0, 260, 560, 950, 1450, 2100, 2900, 3600}
local function revive_goal(hero)
	if run.arrow then return run.arrow, true end
	local exit = exit_spot(hero)
	if exit then
		if backstage_open() then return exit, true end
		return (run.hold and run.hold.pos) or hold_spot(exit) or exit, false
	end
	if run.hold and run.hold.pos then return run.hold.pos, false end
	local hint = hint_spot(hero)
	if hint then return hint, false end
	if spot.active and spot.best then return spot.best, false end
	return nil, false
end

---@param rings number[]
local function revive_spot(hero, center, rings, goal, goal_w, units)
	units = units or fight.enemies(hero, center, 4500)
	local best, best_c
	local z = center.z or Entity.GetAbsOrigin(hero).z
	for _, r in ipairs(rings) do
		for i = 1, (r == 0 and 1 or #RING) do
			local a = (i - 1) * math.pi / 6
			local x, y = center.x + math.cos(a) * r, center.y + math.sin(a) * r
			if GridNav.IsTraversable(Vector(x, y, z)) and not shared.blocked_at(x, y) then
				local c = closed_cost(x, y, z)
				if shared.danger_at then c = c + (shared.danger_at(x, y) or 0) * 5 end
				for _, u in ipairs(units) do
					local d = fight.dist(x, y, u.x, u.y)
					if d < 950 then c = c + (u.weight or 1) * (950 - d) / 340 end
				end
				if goal then c = c + fight.dist(x, y, goal.x, goal.y) / (goal_w or 120) end
				if not best_c or c < best_c then best, best_c = Vector(x, y, z), c end
			end
		end
	end
	return best, best_c
end

function ext.revive_pending(t,fell)
	if not run.revive_cast then return false end
	local age=t-(run.revive_at or t)
	if age<0 then return false end
	local v=run.revive_target
	if v and fell and (fell-v.from):Length2D()>85 and (fell-v.to):Length2D()<135 then v.moved=true end
	-- Position changes before IsAlive. Wait for the full respawn animation
	-- after acknowledgement but retry quickly if no confirmation arrived.
	if run.revive_cast=="done" or (v and v.moved) then
		local since=run.revive_done_at or run.revive_at or t
		return age<7.5 and t-since<6.2
	end
	return age<1.75
end

local function pick_revive(hero)
	local ab = NPC.GetAbility(hero, "dark_carnival_respawn")
	if not ab or Ability.IsHidden(ab) or Ability.GetCooldown(ab) > 0 then return end
	local t = now()
	local fell=Entity.GetAbsOrigin(hero)
	if ext.revive_pending(t,fell) then return end
	local goal, gate_open = revive_goal(hero)
	-- Boss stages: the fight happens at the ARENA CENTER — revive roughly in the middle.
	-- Survive waves (even with wave minibosses like gaoler/giga_clown/primal_beast) & open gates ALWAYS revive at the EXIT!
	local is_survive_wave = wants("Survive") and not wants("DefeatBoss")
	local boss_mode = (not gate_open) and (not is_survive_wave)
		and (wants("DefeatBoss") or run.had_boss_obj or (spot.boss ~= nil and spot.is_stage_boss(spot.boss)))
	local boss_mid = boss_mode and spot.arena_center(hero, fell) or nil
	if boss_mid then
		goal = boss_mid
		log("revive: boss stage -> anchoring to arena center", string.format("%.0f,%.0f", boss_mid.x, boss_mid.y))
	end
	local step = (run.revive_step or 0) + 1
	if step > 6 then step = 1 end
	run.revive_step = step

	-- Build ordered cascade anchored as close to the EXIT (waves) or ARENA CENTER (bosses) as the server accepts
	local team = Entity.GetTeamNum(hero)
	local fwd_ally, fwd_score = nil, math.huge
	for _, u in ipairs(fight.heroes()) do
		if u ~= hero and Entity.IsAlive(u) and Entity.GetTeamNum(u) == team and NPC.IsHero(u) and not NPC.IsIllusion(u) then
			local up = Entity.GetAbsOrigin(u)
			local sc = goal and (up - goal):Length2D() or -(up - fell):Length2D()
			if sc < fwd_score then fwd_ally, fwd_score = up, sc end
		end
	end

	local best, best_c, tag_name
	local function try_step(s)
		if s == 1 and goal then
			if boss_mid then
				-- Boss stage Tier 1: revive roughly in the center of the arena
				local b, bc = revive_spot(hero, goal, {0, 220, 440, 680, 950}, goal, 85)
				return b, bc, "arena"
			end
			-- Wave / open gate Tier 1: right in front of the exit gate (slightly inset toward hero if gate is still closed)
			local anchor = goal
			if not gate_open and (goal - fell):Length2D() > 350 then
				local d = (fell - goal):Length2D()
				anchor = Vector(goal.x + (fell.x - goal.x) / d * 240, goal.y + (fell.y - goal.y) / d * 240, goal.z)
			end
			local rings = gate_open and {0, 140, 280, 460, 680, 950} or {160, 340, 560, 820, 1150}
			local b, bc = revive_spot(hero, anchor, rings, goal, gate_open and 65 or 95)
			return b, bc, "exit"
		elseif s == 2 and goal and (goal - fell):Length2D() > 900 then
			-- Tier 2: inset 1100u ahead of the exit toward us (safe if exit arch itself is restricted)
			local d = (fell - goal):Length2D()
			local inset = math.min(1150, d * 0.35)
			local mid = Vector(goal.x + (fell.x - goal.x) / d * inset, goal.y + (fell.y - goal.y) / d * inset, goal.z)
			local b, bc = revive_spot(hero, mid, {0, 240, 520, 850, 1250}, goal, 95)
			return b, bc, "exit_near"
		elseif s == 3 and fwd_ally then
			-- Tier 3: beside the living teammate closest to the exit
			local b, bc = revive_spot(hero, fwd_ally, {180, 380, 650, 980}, goal or fwd_ally, 110)
			return b, bc, "ally_fwd"
		elseif s == 4 and goal and (goal - fell):Length2D() > 1200 then
			-- Tier 4: halfway from death spot to exit
			local half = Vector((fell.x + goal.x) * 0.5, (fell.y + goal.y) * 0.5, fell.z)
			local b, bc = revive_spot(hero, half, {0, 280, 600, 1000, 1450}, goal, 105)
			return b, bc, "half_exit"
		elseif s == 5 then
			-- Tier 5: wide rings from where we fell, heavily pulled toward the exit
			local b, bc = revive_spot(hero, fell, REVIVE_RINGS, goal, 100)
			return b, bc, "far_to_exit"
		else
			-- Tier 6: close fallback near body (always accepted when map forbids far revive)
			local b, bc = revive_spot(hero, fell, {0, 220, 460, 760}, goal, 140)
			return b, bc, "near"
		end
	end

	for off = 0, 5 do
		local s = ((step - 1 + off) % 6) + 1
		best, best_c, tag_name = try_step(s)
		if best then
			run.revive_step = s
			break
		end
	end
	if not best then return end
	if order(ORDER.DOTA_UNIT_ORDER_CAST_POSITION,nil,best,ab)==false then return end
	run.revive_cast,run.revive_at,run.revive_done_at=tag_name,t,nil
	run.revive_target={from=fell,to=best}
	local goal_lbl = boss_mid and "arena" or "exit"
	local dex = goal and string.format(", %.0f from %s", (best - goal):Length2D(), goal_lbl) or ""
	log("revive spot", string.format("[%s] %.0f,%.0f (%.0f from body%s, cost %.1f)",
		tag_name, best.x, best.y, (best - fell):Length2D(), dex, best_c))
end

-- Hopeless-solo surrender: last one alive (allies dead 20s+ = out of lives) + boss too tanky for our DPS -> leave.
local HOPE = {samples = {}, alone_since = nil, bad_since = nil, next = 0}
local function hope_clear()
	HOPE.samples, HOPE.alone_since, HOPE.bad_since = {}, nil, nil
	if ext.hopeless_at then
		ext.hopeless_at = nil
		if ext.leave_reason=="solo" then ext.leave_countdown_at = nil end
		Log.Write("[SelfPlay] Слив отменён: ситуация изменилась.")
	end
end
function ext.check_hopeless_solo(hero, t)
	if not (ui.surrender and ui.surrender:Get()) then
		if HOPE.alone_since or ext.hopeless_at then hope_clear() end
		return
	end
	if t < HOPE.next then return end
	HOPE.next = t + 1.0
	local boss = spot.boss
	if run.in_airlock or not Entity.IsAlive(hero)
		or not (boss and Entity.IsEntity(boss) and Entity.IsAlive(boss)) then
		hope_clear()
		return
	end
	local my_team = Entity.GetTeamNum(hero)
	local allies, alive = 0, 0
	for _, h in ipairs(Heroes.GetAll() or {}) do
		if h and h ~= hero and Entity.IsEntity(h) and Entity.GetTeamNum(h) == my_team
			and not NPC.IsIllusion(h) and not Entity.IsDormant(h) then
			allies = allies + 1
			if Entity.IsAlive(h) then alive = alive + 1 end
		end
	end
	if allies == 0 or alive > 0 then hope_clear() return end
	HOPE.alone_since = HOPE.alone_since or t
	if t - HOPE.alone_since < 20 then return end
	local hp, mx = Entity.GetHealth(boss) or 0, Entity.GetMaxHealth(boss) or 1
	local s = HOPE.samples
	s[#s + 1] = {t = t, hp = hp}
	while #s > 0 and t - s[1].t > 40 do table.remove(s, 1) end
	if #s < 2 or t - s[1].t < 15 then return end
	local dmg = s[1].hp - hp
	local dt = t - s[1].t
	local dps = dmg / dt
	local limit = (ui.surrender_time and ui.surrender_time:Get()) or 300
	local proj = dps > 1 and (hp / dps) or 1e9
	local bad = proj > limit and (hp / math.max(1, mx)) > 0.15
	if not bad then
		HOPE.bad_since = nil
		if ext.hopeless_at then hope_clear() end
		return
	end
	HOPE.bad_since = HOPE.bad_since or t
	if t - HOPE.bad_since >= 10 and not ext.hopeless_at then
		ext.hopeless_at = t + 6
		if not ext.sess_safe then ext.leave_countdown_at = ext.hopeless_at end
		Log.Write(string.format("[SelfPlay] Слив: один в живых, босс %d/%d HP, ДПС %.0f, нужно ~%s с (лимит %d). Выход через 6с (пауза = отмена).",
			math.floor(hp), math.floor(mx), dps, proj > 1e8 and "inf" or tostring(math.floor(proj)), limit))
	end
end

-- Only current activity is evidence of progress. The debug swing counter
-- can remain positive for the rest of the run when debug output is off.
function ext.busy_at_rest(hero,t)
	if run.task=="sideshow" then
		if run.detail=="cannonball" and side.cannon_mounted then return true end
		if run.detail=="globe" then
			if NPC.HasModifier(hero,"modifier_dark_carnival_rolling_globe_on_ball") then return true end
			local dash=NPC.GetAbility(hero,"dark_carnival_rolling_globe_mad_dash")
			return dash and not Ability.IsHidden(dash) and Ability.IsActivated(dash)
		end
	end
	if run.task~="fight" and run.task~="boss" and run.task~="optional" then return false end
	local a = shared.last_attack_t
	return NPC.IsAttacking(hero) or (a and t>=a and t-a<0.7)
		or (run.swing and run.swing.t and run.swing.release and t<=run.swing.release and t>=run.swing.t)
end

-- Dodge and manual input already run before think. Don't let path checks,
-- crates or a rune take the short window between launching R and casting Q.
function ext.marci_follow(hero,t)
	-- All captured units can vanish from the target list until Throw.
	-- Continue an accepted Dispose even when combat has no visible unit.
	if fight.marci_pending(hero,t) and ui.fight:Get() and not run.in_airlock and not run.minigame
		and not run.dialog and not run.interaction and not spot.active and not shared.dc_spotlight_active
		and not run.backstage_since and not backstage_open() and not shared.dc_dodger_pending
		and Entity.IsAlive(hero) and not hero_restricted(hero) and not fight.busy(hero) then
		local units=fight.enemies(hero,Entity.GetAbsOrigin(hero),1350)
		local ctx=fight.context(hero,units,nil,TAG,false)
		local sent,cp=fight.marci_throw(hero,ctx,scope.spell_user_enabled)
		if sent then
			ext.pt_on_cast(hero,cp or 0)
			run.next_order,run.last_move=t+(cp or 0)+0.1,nil
			think_log("BRAIN","hb:marci:throw","marci_grapple_throw_dc"..(ctx.aim_log or ""),0.25)
			return true
		end
	end
	return false
end

function ext.ship_followup(hero)
	if not fight.ship_pending(hero,TAG) or not ui.fight:Get() or run.in_airlock or run.minigame
		or run.dialog or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending
		or run.backstage_open or run.boss_killed or backstage_open() or hero_restricted(hero)
		or __hero_channel_like(hero) then return false end
	local units=fight.enemies(hero,Entity.GetAbsOrigin(hero),3400)
	if #units==0 then return false end
	if not fight_step(hero,units,false,true,{no_dash=true}) then return false end
	set_task("fight")
	return true
end

function ext.can_break_crate(hero,boss_stage,left)
	return not boss_stage and (not left or left>12) and not fight.ship_pending(hero,TAG)
end

function ext.control_locked(hero)
	local ms=Enum.ModifierState
	return NPC.IsStunned(hero) or (ms.MODIFIER_STATE_COMMAND_RESTRICTED and NPC.HasState(hero,ms.MODIFIER_STATE_COMMAND_RESTRICTED))
		or (ms.MODIFIER_STATE_FEARED and NPC.HasState(hero,ms.MODIFIER_STATE_FEARED))
		or (ms.MODIFIER_STATE_TAUNTED and NPC.HasState(hero,ms.MODIFIER_STATE_TAUNTED))
end

-- The transformed boss can leave the map several seconds before POST_GAME.
-- A quiet arena is not a new entrance in this brief gap. Never declare a
-- kill here, and release the hold immediately if a target becomes available.
function spot.final_quiet(hero,t)
	local id=run.cog_identity
	if not id or not id.low or id.room~="combat_16_cogliacci_transformed" or id.room~=run.encounter
		or t<id.at or t-id.at>9 or run.in_airlock or run.backstage_open or run.in_vestibule
		or run.boss_killed or run.minigame or run.dialog or spot.active or shared.dc_spotlight_active
		or shared.dc_dodger_pending or not ui.fight:Get() or backstage_open() then return false end
	if id.npc and Entity.IsEntity(id.npc) and Entity.IsAlive(id.npc) and not Entity.IsDormant(id.npc) then return false end
	local p=Entity.GetAbsOrigin(hero)
	if not p or #fight.enemies(hero,p,3400)>0 or spot.find_any_boss(hero,p) then return false end
	return true
end

-- Checked after manual input, dodge and the casting guard. Only an actual
-- item use needs the order window. A picker request leaves combat running.
function ext.invoker_upgrade(hero, t)
	if not ui.fight:Get() or not ui.items:Get() or run.dialog or run.interaction or run.minigame
		or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending
		or (run.swing and t < (run.swing.release or 0)) or ext.control_locked(hero) then return false end
	local _, delay = fight.invoker_pick_aghanim(hero, TAG)
	if not delay then return false end
	run.next_order, run.last_move = t + delay, nil
	return true
end

local function think(hero)
	if not Entity.IsAlive(hero) then
		set_task("dead")
		run.was_dead = true
		if ui.fight:Get() or ui.objectives:Get() then pick_revive(hero) end
		return
	end
	if run.was_dead then
		run.was_dead,run.revived,run.revive_cast,run.revive_step,run.revive_done_at,run.revive_target=false,now(),nil,0,nil,nil
	end
	if fight.ship_pending(hero,TAG) and (fight.busy(hero) or ext.ship_followup(hero)) then return end
	if ui.level:Get() and level_up(hero) then return end
	if fight.busy(hero) then return end
	if run._is_invoker and ext.invoker_upgrade(hero, now()) then return end
	if run._is_sb and run.sb_exit_cast and now()<run.sb_exit_cast and now()>=run.sb_exit_cast-0.5 then return end
	if ui.fight:Get() then
		local recalled, name, reason = fight.recall_chakram(hero, TAG, false)
		if recalled then log("recall chakram", name, reason); return end
	end
	if handle_dialog(hero) then return end
	if spot.final_quiet(hero,now()) then
		run.cog_chase,run.boss_path=nil,nil
		set_task("hold","final result")
		return
	end
	-- Quiet boss/curtain room watchdog: curtain already open, boss hasn't spawned (or HUD objectives went empty),
	-- yet NOTHING got ordered for 2s. Force an immediate entry step into the arena!
	-- NEVER fire once the exit gate is open, boss is dead, hero is waiting in backstage vestibule,
	-- or during ANY bonus/sideshow (tightrope, unicycle, cannonball, globe, mystery box, brawl)!
	local enc_wd = (run.encounter or ""):lower()
	local in_sideshow_wd = (run.task == "sideshow")
		or (side and side.detect_kind and side.detect_kind(hero) ~= nil)
		or (enc_wd:find("^bonus_") ~= nil)
		or (enc_wd:find("tight_rope", 1, true) ~= nil) or (enc_wd:find("rope", 1, true) ~= nil)
		or NPC.HasModifier(hero, ROPE_WALKING) or NPC.HasModifier(hero, ROPE_READY)
		or (sready and sready.has_ready_mod and sready.has_ready_mod(hero))
		or NPC.HasModifier(hero, "modifier_dark_carnival_mystery_box_in_box")
	if Entity.IsAlive(hero) and not run.in_airlock and ui.fight:Get()
		and not in_sideshow_wd
		and not run.in_vestibule and not run.backstage_since and not run.backstage_open
		and not run.boss_killed and not backstage_open()
		and (wants("DefeatBoss") or next(run.objectives or {}) == nil or (shared.round_num or 0) >= 13)
		and not spot.transition_wait(hero,now()) and not spot.active and not shared.dc_spotlight_active
		and (now() - (run.last_order_t or 0)) > 2.0 and #fight.enemies(hero, Entity.GetAbsOrigin(hero), 3400) == 0 then
		local pos_w = Entity.GetAbsOrigin(hero)
		local step_w = spot.arena_center(hero, pos_w) or hint_spot(hero)
		if step_w and (step_w - pos_w):Length2D() > 120 then
			log("anti-afk watchdog: 2s without orders on a quiet boss/curtain room, stepping in")
			set_task("approach")
			walk_to(step_w, false)
			return
		end
	end
	if run.in_airlock then
		run.safe, run.hold = nil, nil
		if run._is_largo and ui.fight:Get() then
			fight.largo_rest(hero,TAG)
		end
		if not airlock_step(hero) then set_task("idle") end
	else
		stage_step(hero)
	end
end

local function combo_held()
	return shared.combo_held and shared.combo_held() or false
end

-- Called both in-game AND on the main menu (unlike OnUpdate which only runs inside a match!)
function shared.box_items_allowed(t)
	return (run.encounter=="combat_15_cogliacci" or run.encounter=="combat_16_cogliacci_transformed")
		and run.encounter==shared.run_stage and run.on and ui.enable:Get() and ui.fight:Get() and ui.items:Get()
		and not (run.in_airlock or run.in_vestibule or run.dialog or run.interaction or run.minigame
			or run.backstage_since or run.backstage_open or run.boss_killed or run.final_transition)
		and t>=(run.manual_until or 0) and t>=(run.external_until or 0)
		and not combo_held() and not backstage_open()
end

function ext.cyclone_order(t,reason)
	run.anim,run.swing,run.last_move,run.cog_chase=nil,nil,nil,nil
	run.next_think,run.next_order=t,t
	set_task("dc_dodge",reason)
end

function ext.reactive_tick(hero)
	if not run._ui_fight or not fight.reactive_defense_tick then return false end
	local ro=run._rd_opts
	if not ro then ro={};run._rd_opts=ro end
	ro.items=run._ui_items and not run.minigame
	ro.in_airlock=run.in_airlock
	ro.enabled,ro.minigame=scope.spell_user_enabled,run.minigame
	return fight.reactive_defense_tick(hero,TAG,false,ro)
end

function selfplay.OnUpdateEx()
	ext.tick_session()
end

-- Unicycle helper can keep refreshing dodge_until while oscillating
-- across a wall. Observe net displacement before the generic yield.
function side.uni_unstick(hero, t)
	if ui.native_games:Get() then side.uni_watch=nil; return false end
	local w = side.uni_watch
	if not w then return false end
	if t < w.last or t - w.last > 1.4 or run.in_airlock or side.uni_done
		or not ui.sideshows:Get() or not Entity.IsAlive(hero) or hero_restricted(hero)
		or Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE1) or Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE2) then
		side.uni_watch = nil
		return false
	end
	local pos = Entity.GetAbsOrigin(hero)
	if w.goal and t < w.until_t then
		if (pos - w.goal):Length2D() > 65 and t >= w.next then
			w.next = t + 0.18
			run.last_move = nil
			move_to(w.goal, false)
		end
		return true
	end
	if w.goal or not w.base or (pos - w.base):Length2D() > 155 then
		w.base, w.since, w.goal, w.orders = pos, t, nil, 0
		return false
	end
	if t - w.since < 3.2 or w.orders < 6 then return false end
	w.since, w.orders = t, 0
	local dest = w.target
	if not dest or (dest - pos):Length2D() < 60 then dest = exit_spot(hero) end
	if not dest then return false end
	local a = math.atan(dest.y - pos.y, dest.x - pos.x)
	w.sign = -(w.sign or -1)
	for _, angle in ipairs({1.35, -1.35, 1.95, -1.95, 2.6, -2.6}) do
		local dir = a + angle * w.sign
		local x, y = pos.x + 320 * math.cos(dir), pos.y + 320 * math.sin(dir)
		if walkable(x, y, pos.z, pos.x, pos.y, t)
			and (not shared.danger_at or (shared.danger_at(x, y) or 0) <= 0) then
			w.goal, w.until_t, w.next = Vector(x, y, pos.z), t + 0.9, t + 0.18
			run.last_move = nil
			log("unicycle: wall detour", math.floor(x), math.floor(y))
			move_to(w.goal, false)
			return true
		end
	end
	return false
end

-- A step before the attack point cancels the windup. A shot already
-- released still has its normal cooldown. A deferred order cancels neither.
function ext.dodge_step(t,issued)
	run.recent_dispatch=nil
	run.redirect_move=nil
	run.largo_walk=nil
	run.breakout=nil
	shared.dodge_resume_at=nil
	if issued and run.anim and t<run.anim.t+run.anim.point then
		run.anim,run.last_shot=nil,nil
	end
	run.last_move,run.swing=nil,nil
	run.next_order=t+0.06
	shared.dodge_until=t+0.06
end

function ext.resume_after_dodge(t)
	shared.dodge_resume_at=not run.in_airlock and t or nil
	run._was_dc_dodge=false
	run.next_order,run.next_think=0,0
	run.spot,run.mv,run.flee_lock,run.goal_stuck,run.wd=nil,nil,nil,nil,nil
	run.walk_detour,run.walk_direct,run.nav_stick,run.path=nil,nil,nil,nil
	shared.goal,shared.dodge_until=nil,t
end

function ext.void_phase_tick(hero,t)
	local p=fight.void_phase
	if not p then return end
	if hero~=p.hero or t<p.cast or t>p.cast+p.phase+0.55 or not run.on or not ui.fight:Get()
		or not Entity.IsAlive(hero) or run.in_airlock or run.minigame or run.survive_boss
		or shared.dc_dodger_pending or spot.active or shared.dc_spotlight_active or run.backstage_since
		or wants("DefeatBoss") or (spot.boss and Entity.IsEntity(spot.boss) and Entity.IsAlive(spot.boss))
		or combo_held() or t<(run.manual_until or 0) or shared.player_driving(hero,t)
		or t<(run.external_until or 0) then fight.void_phase=nil;return end
	if not (NPC.HasModifier(hero,"modifier_void_spirit_dissimilate_phase")
		or NPC.HasModifier(hero,"modifier_void_spirit_dissimilate_phase_dc")) then
		if p.start or t-p.cast>0.55 then fight.void_phase=nil end
		return
	end
	p.start=p.start or t
	local x,y=fight.void_pick(p,t,function(x,y,z)
		return plates.grid_ok(x,y,z) and not plates.tree_blocked_pt(x,y,60)
			and spot.point_hazard(x,y,t)<0.25 and (not shared.danger_at or (shared.danger_at(x,y) or 0)<=0)
			and clear_line(Vector(p.x,p.y,z),Vector(x,y,z))
	end)
	if x and hp_frac(hero)>=0.72 then
		order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION,nil,Vector(x,y,p.z))
	end
	return true
end

-- Only the active egg disables movement. Possessing the passive or
-- breaking the egg early must not impose a six-second timer on the hero.
function ext.supernova_wait(hero,t)
	local ms=Enum.ModifierState
	local egg=NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_supernova_egg")
	-- The egg modifier can be attached to a separate unit. Only suspend
	-- orders to a hero that the game itself has taken out of play.
	local removed=not egg and ms and ((ms.MODIFIER_STATE_OUT_OF_GAME and NPC.HasState(hero,ms.MODIFIER_STATE_OUT_OF_GAME))
		or (ms.MODIFIER_STATE_INVULNERABLE and NPC.HasState(hero,ms.MODIFIER_STATE_INVULNERABLE)
			and ms.MODIFIER_STATE_COMMAND_RESTRICTED and NPC.HasState(hero,ms.MODIFIER_STATE_COMMAND_RESTRICTED)))
    -- The backstage transition can impose the same restrictions as the
    -- resurrection. Only trust the fallback during the fight. The item
    -- lasts six seconds, so stale state bits must never suspend the AI.
    local expected=not (run.in_airlock or run.in_vestibule or run.minigame
        or (run.dialog and run.dialog.npc==SHOPKEEPER))
        and (egg or (removed and fight.has_relic(hero,"supernova"))) and Entity.IsAlive(hero)
    local gate=run.supernova_gate
    if not expected then
        run.supernova_gate=nil
    elseif not gate or gate.hero~=hero or t<gate.at or (egg and not gate.confirmed) then
        gate={hero=hero,at=t,confirmed=egg}
        run.supernova_gate=gate
    end
    if expected and t-gate.at<=6.5 then
		if run.supernova~=hero then
			if run._dodger and run._dodger.running then run._dodger.reset() end
			run.supernova,run.swing,run.last_move,run.progress,run.exit_jam=hero,nil,nil,nil,nil
			ext.resume_after_dodge(t)
			set_task("hold",egg and "Supernova egg" or "Supernova state")
		end
		return true
	end
	if run.supernova then
		run.supernova,run.next_think,run.next_order=nil,0,0
		run.mv,run.wd,run.last_move,run.progress=nil,nil,nil,nil
	end
	return false
end

local function release_manual()
	if not run._manual_dctx then return end
	if run._dodger and run._dodger.running then run._dodger.reset() end
	run._manual_dctx,run._obj_hud_next=nil,nil
	shared.in_airlock,shared.run_stage=false,nil
end

-- Instant Slippers can run alongside movement, even while the dodger
-- owns the frame. Never steal the turn from a dodge or interrupt a spell.
function ext.abyss_step(hero,t,moving)
    if run.in_airlock or run.in_vestibule or run.minigame or run.dialog or run.interaction
        or not run._ui_fight or not run._ui_items or not Entity.IsAlive(hero) then return end
    local prev=run.abyss_probe
    if prev and t>=prev and t-prev<0.09 then return end
    run.abyss_probe=t
    if fight.abyss_tick(hero,TAG,moving) then
        log("item","item_slippers_of_the_abyss",moving and "dodge" or NPC.IsRunning(hero) and "travel" or "attack")
    end
end

local function manual_dodge()
	if not run._manual_dctx and run._dodger and run._dodger.running then
		run._dodger.reset()
		run._was_dc_dodge=false
	end
	if not in_mode() or combo_held() then release_manual(); return end
	local hero=Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then release_manual(); return end
	local t=os.clock()
	local ctx=run._manual_dctx
	if not ctx then ctx={}; run._manual_dctx=ctx end
	if t>=(ctx.poll or 0) then
		ctx.poll=t+0.25
		local ok,state=pcall(GameRules.GetGameState)
		local active=Enum.GameState and Enum.GameState.DOTA_GAMERULES_STATE_GAME_IN_PROGRESS or 5
		local hud=ok and state==active and scope.hud_panel("DarkCarnivalGameHUD")
		ctx.encounter=""
		ctx.in_airlock=not hud or hud:HasClass("Airlock")
		for _,name in ipairs(hud and hud:GetClassList() or {}) do
			if name:find("^combat_") or name:find("^bonus_") or name:find("^minigame_") or name:find("^sideshow_") then
				ctx.encounter=name
				break
			end
		end
		shared.in_airlock,shared.run_stage=ctx.in_airlock,ctx.encounter
		ctx.diff=(spot.diff_cfg and spot.diff_cfg().diff) or 3
	end
	if ctx.in_airlock or (not ctx.encounter:find("^combat_") and ctx.encounter~="bonus_player_battle") then
		if run._dodger and run._dodger.running then run._dodger.reset() end
		return
	end
	ctx.manual_play=true
	ctx.items=ui.manual_saves:Get()
	ctx.attack_range=(NPC.GetAttackRange(hero) or 180)+(NPC.GetAttackRangeBonus(hero) or 0)
	run._dodger=run._dodger or use("assets.dc_dodger")
	run._dodger.tick(hero,ctx)
end

function shared.native_minigame()
	return run.on and run.minigame and run.native_kind and ui.enable:Get()
		and ui.sideshows:Get() and ui.native_games:Get()
end

function scope.routines.autoplay_state()
    return ui.enable:Get() and (not run.armed or run.on),ui.fight:Get(),ui.native_dodge
end

-- Keep the phase identity during a short spotlight visibility gap. The
-- old handle must never be published as a combat target while hidden.
function spot.publish_boss(t)
	local boss=spot.boss
	if not (run.in_airlock or run.boss_killed or run.backstage_open) and boss
		and Entity.IsEntity(boss) and Entity.IsAlive(boss) and not Entity.IsDormant(boss)
		and spot.is_stage_boss(boss) then
		local ok,name=pcall(NPC.GetUnitName,boss)
		if ok and type(name)=="string" and name~="" then
			shared.stage_boss,shared.is_stage_boss,shared.boss_active_name=boss,spot.is_stage_boss,name
			if spot.cog_room() and (name=="npc_dota_boss_cogliacci" or name=="npc_dota_practice_cogliacci") then
				local id=run.cog_identity or {}
				if id.room~=run.encounter or id.npc~=boss or t<id.at then id.light=nil end
				id.room,id.name,id.at,id.npc=run.encounter,name,t,boss
				local hp,cap=Entity.GetHealth(boss),Entity.GetMaxHealth(boss)
				id.low=hp and cap and cap>0 and hp>0 and hp<=cap*0.05
				run.cog_identity=id
			else run.cog_identity=nil end
			return
		end
	end
	shared.stage_boss=nil
	local id=run.cog_identity
	if id and id.room==run.encounter and t>=id.at and t-id.at<=9
		and not (run.in_airlock or run.boss_killed or run.backstage_open or run.final_transition) then
		if spot.active or shared.dc_spotlight_active then
			id.light=t
			shared.boss_active_name=id.name
			return
		end
		-- Let the next scheduled boss scan run after the lights go out.
		if id.light and t>=id.light and t-id.light<=0.85 then
			shared.boss_active_name=id.name
			return
		end
	else run.cog_identity=nil end
	shared.boss_active_name=nil
end

-- Keep emergency pause available, but never resume from a key typed in a UI.
local function pause_allowed()
	return run.on or not shared.input_captured()
end

-- Capture short presses even on frames without a bot update.
function selfplay.OnFrame()
	if ui.enable:Get() and in_mode() and ui.key:IsPressed() and pause_allowed() then run.pause_pressed=true end
end

function ext.pause_toggle(t)
	local pressed=ui.key:IsPressed() or run.pause_pressed
	run.pause_pressed=nil
	if not pressed or not pause_allowed() or (run.pause_at and t>=run.pause_at and t-run.pause_at<0.18) then return false end
	run.pause_at=t
	run.path,run.last_move,run.swing,run.breakout,run.walk_direct,run.recent_dispatch=nil,nil,nil,nil,nil,nil
	use("assets.dc_grapple").cancel()
	return true
end

local function selfplay_on_update_body()
	fight.kunkka_results(false)
	fight.largo_results(false)
	local manual=not ui.enable:Get() and ui.native_dodge:Get() and ui.manual_dodge:Get()
	if not manual then release_manual() end
	if not manual and run._dodger and run._dodger.running and (not ui.enable:Get() or not run.on or not ui.native_dodge:Get() or combo_held()
		or run.in_airlock or (run.manual_until and now() < run.manual_until)) then
		run._dodger.reset()
		run._was_dc_dodge = false
	end
	if not ui.enable:Get() then
		fight.void_phase=nil
		scope.interact.cancel()
		run._ui_en = false
		run.on, run.armed = false, false
		run.pause_pressed,run.pause_at=nil,nil
		if ext.sess_safe or ext.sess_want_leave or ext.leave_countdown_at then ext.cancel_leave() end
		if HOPE.alone_since or ext.hopeless_at then hope_clear() end
		set_task("off","menu")
		if manual then manual_dodge() end
		return
	end
	run._ui_en = true
	-- switching it on starts it; the key pauses and resumes
	if not run.armed then run.on, run.armed = true, true end
	if ext.pause_toggle(os.clock()) then
		run.on = not run.on
		if not run.on and (ext.leave_countdown_at or ext.sess_safe or HOPE.alone_since or ext.sess_want_leave) then
			ext.cancel_leave()
			hope_clear()
			Log.Write("[SelfPlay] Авто-выход отменён пользователем (пауза).")
		end
	end
	if not run.on or not in_mode() then
		fight.void_phase=nil
		scope.interact.cancel()
		if run._dodger and run._dodger.running then run._dodger.reset() end
		set_task("off",not run.on and "pause_key" or "outside_camp")
		return
	end
	local hero = Heroes.GetLocal()
	if run._dodger and run._dodger.running and (not hero or not Entity.IsAlive(hero)) then run._dodger.reset() end
	if not hero then return end
	local t = now()
	if run.guard_zone and (t>=run.guard_zone.until_t or run.in_airlock or not Entity.IsAlive(hero)) then
		run.guard_zone,run.priority=nil,nil
	end
	if fight.meteor_watch then fight.observe_meteor(hero,t,think_log) end
	if (run.manual_until and t<run.manual_until) or shared.player_driving(hero,t) then
		fight.void_phase=nil
		if run._dodger and run._dodger.running then run._dodger.reset();run._was_dc_dodge=false end
		scope.interact.cancel()
		use("assets.dc_grapple").cancel()
		set_task("dodge_manual")
		return
	end
	if use("assets.dc_grapple").busy(hero,t) then return end
	-- Skip ALL heavy 30-60Hz combat/scanning during mode loading, hero pick, strategy, or victory/post-game screen!
	local rt_gs = os.clock()
	if rt_gs >= (run._gs_next or 0) then
		run._gs_next = rt_gs + 0.25
		local ok_gs, gs_v = pcall(GameRules.GetGameState)
		run._gs_val = ok_gs and gs_v or nil
	end
	local gs_in_prog = (Enum.GameState and Enum.GameState.DOTA_GAMERULES_STATE_GAME_IN_PROGRESS) or 5
	if run._gs_val ~= nil and run._gs_val ~= gs_in_prog then
		if run._dodger and run._dodger.running then run._dodger.reset() end
		set_task("idle")
		return
	end
	-- Frame-accurate rhythm beat strummer for Largo (runs before 0.1s think throttle so beats hit within ±16ms!)
	local hidx = Entity.GetIndex(hero)
	run._hero_idx = hidx
	if run._is_largo_idx ~= hidx then
		run._is_largo_idx = hidx
		local hkl = hero_key(hero):lower()
		run._is_hoodwink = hkl:gsub("_dc$","")=="hoodwink"
		run._is_sniper = hkl:gsub("_dc$","")=="sniper"
		run._is_cm = hkl:gsub("_dc$","")=="crystal_maiden"
		local support=hkl:gsub("_dc$","")
		run._support_key=(support=="oracle" or support=="dazzle" or support=="keeper_of_the_light") and support or nil
		run.support_next=nil
		run._is_sb = hkl:gsub("_dc$","")=="spirit_breaker"
		run._is_techies = support=="techies"
		run._is_axe = hkl:gsub("_dc$","")=="axe"
		run.axe_exit_until=nil
		run._is_mirana = support=="mirana"
		run._is_timber = support=="shredder"
		run._is_troll = support=="troll_warlord"
		run._is_snapfire = hkl:gsub("_dc$","")=="snapfire"
		run._is_legion = hkl:find("legion_commander", 1, true) ~= nil
		run._is_largo = hkl:find("largo", 1, true) ~= nil
		run._is_invoker = hkl:find("invoker", 1, true) ~= nil
		run._is_bex = hkl:find("bex", 1, true) ~= nil
	end
	-- Repeated dodge steps return before think(). Keep the gate and room
	-- state fresh even during a continuous barrage.
	if run._ui_debug and (not run.gear_at or t>=run.gear_at or t<run.gear_at-1.1) then
		run.gear_at=t+1
		local gear=fight.loadout(hero)
		if run.gear_last~=gear then
			run.gear_last=gear
			log("loadout",gear)
		end
	end
	if run._is_cm then fight.cm_observe(hero,t) end
	if run._is_axe then fight.axe_observe(hero,t) end
	-- Sample during dodges too. The brief lock only affects ordinary follow-up orders.
	local book_lock=ext.book_pending(hero,t)
	ext.book_probe(hero,t)
	local polled=false
	if run._was_dc_dodge and os.clock()>=(run._obj_hud_next or 0) then
		read_hud()
		polled=true
		if run.in_airlock and run._dodger then
			run._dodger.reset()
			ext.resume_after_dodge(t)
		end
	end
	if not run._was_dc_dodge and t >= run.next_think and not polled then
		read_hud()
		polled = true
	end
	if polled then
		local enabled=not run.in_airlock and ui.sideshows:Get()
		local kind=enabled and side.detect_kind(hero)
		run.minigame=enabled and (kind~=nil or (run.encounter or ""):find("^bonus_")~=nil)
		run.native_kind=kind and kind~="brawl" and kind~="other" and kind or nil
	end
	if (fight.void_phase and ext.void_phase_tick(hero,t)) or ext.supernova_wait(hero,t) then
        if polled then run.next_think=t+0.15 end
        return
    end
	if not ui.native_games:Get() then side.sample_drift(hero, t) end
	if run.interaction then
		if combo_held() then scope.interact.cancel()
		elseif scope.interact.wait(hero, t) then return end
	end
	if (not ui.native_dodge:Get() or run.minigame) and run._dodger and run._dodger.running then
		run._dodger.reset()
		ext.resume_after_dodge(t)
	end
	-- Let the stage handler mount/exit as usual. While Umbrella is driving,
	-- bypass combat, tread switching, summons and the idle movement watchdog.
	if shared.native_minigame() and Entity.IsAlive(hero) and not run.dialog then
		run.wd,side.uni_watch=nil,nil
		if t<run.next_think then return end
		if sideshow_step(hero,run.native_kind) then
			run.next_think=t+0.10
			return
		end
	end
	-- Do not overwrite an accepted targeted cast while the server is processing it.
	if shared.cyclone_until and shared.cyclone_until-t>0.16 then shared.cyclone_until=nil end
	if shared.ally_cyclone_until and shared.ally_cyclone_until-t>0.72 then shared.ally_cyclone_until=nil end
	if t<(shared.cyclone_until or 0) or t<(shared.ally_cyclone_until or 0) then return end
	if Entity.IsAlive(hero) and ui.native_dodge:Get() and not run.in_airlock and not run.minigame
		and not combo_held() and t>=(run.external_until or 0) and not GameRules.IsPaused()
		and ((run._dodger and (run._dodger.lift or run._dodger.air)) or NPC.HasModifier(hero,"modifier_eul_cyclone")
			or NPC.HasModifier(hero,"modifier_wind_waker_cyclone")) then
		local dd=run._dodger or use("assets.dc_dodger")
		run._dodger=dd
		local lifted,why=dd.air_tick(hero,t)
		if lifted then ext.cyclone_order(t,why); return end
	end
	if Entity.IsAlive(hero) and shared.box_self_save and shared.box_self_save(hero,t) then
		ext.cyclone_order(t,"box_cyclone")
		return
	end
	ext.pt_tick(hero)
	if not run.in_airlock and t < (run.external_until or 0) then set_task("dodge_ext"); return end
	if not combo_held() then
		if run._ui_fight == nil then run._ui_fight = ui.fight:Get() end
		if run._ui_items == nil then run._ui_items = ui.items:Get() end
		-- Continuous parallel summon & clone controller (Arc Warden Tempest Double, Dark Seer illusions, Golems):
		-- runs BEFORE 0.1s think throttle, even while main hero dodges, orb-walks, channels, or is DEAD!
		if run._ui_fight and not run.in_airlock and fight.micro_summons_tick then
			fight.micro_summons_tick(hero, TAG, false, shared.danger_at, run._ui_items and not run.minigame and not run.in_vestibule, run)
		end
	end
	local largo_paused=run._is_largo and fight.largo_between_rounds(run)
	if Entity.IsAlive(hero) and not combo_held() then
		-- On the final boss a last-frame self-lift has priority over ordinary saves.
		local dodge=ui.native_dodge:Get() and not run.minigame and not run.in_airlock
		local after_dodge=dodge and spot.cog_room()
		local defended=not after_dodge and ext.reactive_tick(hero)
		if dodge then
			local dd = run._dodger
			if not dd then dd = use("assets.dc_dodger"); run._dodger = dd end
			local dctx = run._dctx
			if not dctx then dctx = {}; run._dctx = dctx end
			-- Only stage bosses use the boss scoring profile.
			dctx.is_boss = (spot.boss ~= nil and Entity.IsEntity(spot.boss) and Entity.IsAlive(spot.boss) and spot.is_stage_boss(spot.boss))
			dctx.items = ui.items:Get()
			dctx.exit_shot = run._is_sniper and fight.sniper_evade or run._is_hoodwink and fight.hw_evade or run._is_bex and fight.bex_evade or nil
			dctx.exit_reason = run._is_sniper and "stop_assassinate" or run._is_bex and "stop_shriek" or nil
			dctx.stop_field = run._is_cm and fight.cm_cancel or nil
		dctx.cm_mode = run._is_cm and fight.cm_field_mode or nil
			dctx.stop_kisses = run._is_snapfire and scope.stop_kisses or nil
			local combat_saves=run._ui_fight and not backstage_open()
			dctx.lifesteal = combat_saves and scope.satanic_step or nil
			dctx.shukuchi = combat_saves and dctx.items and fight.shukuchi or nil
			dctx.cm_enabled = run._is_cm and combat_saves and scope.spell_user_enabled or nil
			dctx.cm_escape = dctx.cm_enabled and fight.cm_escape or nil
			dctx.mirana_enabled = run._is_mirana and combat_saves and scope.spell_user_enabled or nil
			dctx.cookie_enabled = run._is_snapfire and combat_saves and scope.spell_user_enabled or nil
			dctx.encounter = run.encounter
			dctx.in_airlock = run.in_airlock
			dctx.in_vestibule = (run.in_vestibule == true)
			dctx.finale_commit = (run.finale_commit_until ~= nil and t < run.finale_commit_until)
			dctx.dialog = run.dialog
			dctx.diff = (spot.diff_cfg and spot.diff_cfg().diff) or 3
			dctx.attack_range = (NPC.GetAttackRange(hero) or 180) + (NPC.GetAttackRangeBonus(hero) or 0)
			local door
			if (run.backstage_since or run.backstage_event) and backstage_open() and ui.objectives:Get() then
				door=run.arrow or run.last_exit_goal or run.exit_last
			elseif run.gate_lane and ui.objectives:Get() and wants("Survive") and not (run.guard_zone or run.minigame
				or run.dialog or run.interaction or run.in_airlock or run.survive_boss or carrying_crystal(hero)) then
				local approach=plates.exit_approach(t)
				if approach then door=approach.door end
			end
			plates.exit_dodge_ctx(dctx,hero,door,run.exit_route,t)
			-- Attack-swing preservation: report remaining windup time so v4 finishes releasing an almost-done shot!
			local s_rem = 0
			if run.anim and t < (run.anim.t + run.anim.point) then
				s_rem = (run.anim.t + run.anim.point) - t
			elseif run.swing and run.swing.in_range and t < (run.swing.release or 0) then
				s_rem = run.swing.release - t
			end
			dctx.swing_rem = s_rem
			-- Sync active kiting intent & vector so dc_dodger steps ALONG our kite route instead of back into mobs!
			local is_kiting_d = (run.task == "kite") or (shared.kiting_until ~= nil and t < shared.kiting_until)
			dctx.kiting = is_kiting_d
			dctx.kite_x, dctx.kite_y = nil, nil
			if is_kiting_d then
				local kp = (run.last_move and run.last_move.pos) or run.spot
				if kp and kp.x and kp.y then dctx.kite_x, dctx.kite_y = kp.x, kp.y end
			end
			local tgt_ent = (spot.boss and Entity.IsEntity(spot.boss) and Entity.IsAlive(spot.boss)) and spot.boss
				or ((not is_kiting_d) and run.swing and run.swing.target and Entity.IsEntity(run.swing.target) and Entity.IsAlive(run.swing.target) and run.swing.target)
				or nil
			if tgt_ent then
				local ok_bp, bp = pcall(Entity.GetAbsOrigin, tgt_ent)
				if ok_bp and bp then dctx.target_x, dctx.target_y = bp.x, bp.y else dctx.target_x, dctx.target_y = nil, nil end
			else
				dctx.target_x, dctx.target_y = nil, nil
			end
			local took = dd.tick(hero, dctx)
			if took and dd.cyclone_until and t<dd.cyclone_until then
				ext.cyclone_order(t,dd.last_reason)
				run._was_dc_dodge=true
				return
			end
			if after_dodge then
				if not took and ui.ally_wind:Get() and shared.box_items_allowed(t) and not spot.active
					and fight.wind_ally(hero,t,TAG) then
					ext.cyclone_order(t,"wind_ally")
					return
				end
				defended=ext.reactive_tick(hero)
			end
			if not took and dd.last_reason=="disabled" and ext.control_locked(hero) and Entity.IsAlive(hero) then
				run.swing,run.last_move,run.cog_chase=nil,nil,nil
				run.next_think=t
				set_task("dc_dodge","control")
				return
			end
			if took and dd.state=="lifesteal" then return end
			if took and dd.last_reason=="stop_mirana" then
				run.next_order,run.next_think,run.swing,run.last_move=t,t,nil,nil
				run.next_dodge_cast=t+0.25
			end
			if took then
				if run._is_snapfire and run.kisses_at and dd.issued_step then scope.stop_kisses(hero,t) end
				if run._is_cm and dd.issued_step and not fight.cm_field_active(hero) then fight.cm_clear_field(t,true) end
			ext.dodge_step(t,dd.issued_step)
				if dd.issued_step or NPC.IsRunning(hero) then ext.abyss_step(hero,t,dd.issued_step) end
				if not run._was_dc_dodge then
					-- Give our Frame-0 dodge move exclusive Humanizer priority for the first 0.12s!
					run.next_dodge_cast = math.max(run.next_dodge_cast or 0, t + 0.12)
				end
				run._was_dc_dodge = true
				set_task("dc_dodge", dd.last_reason)
				if not defended and not dd.issued_step and t>=(run.next_dodge_cast or 0)
					and NPC.IsRunning(hero) and run._ui_fight and run._ui_items and scope.guard_step(hero,t) then
					run.next_dodge_cast=t+0.16
					return
				end
				if run._is_largo and ui.fight:Get() and not largo_paused and not dd.issued_step and not fight.busy(hero)
					and fight.largo_beat_tick(hero,TAG,false,true,run.task=="backstage",scope.spell_user_enabled) then return end
				-- Cast-While-Stepping: fire instant no-turn items/spells only once moving (never race frame-0 move!)
				if dd.last_reason=="stop_mirana" or dd.last_reason=="edge_clear" or shared.dc_spotlight_active or dd.last_reason=="stop_assassinate" or dd.last_reason=="release_sharpshooter" or dd.last_reason=="stop_shriek" or (dd.cm_until and t<dd.cm_until) or dd.last_reason=="stop_freezing_field" or dd.last_reason=="spotlight_stop_kisses" or (dd.cookie_until and t<dd.cookie_until) then return end
				if ui.fight:Get() and t >= (run.next_dodge_cast or 0) and NPC.IsRunning(hero) then
					run.next_dodge_cast = t + 0.16
					dodge_cast(hero)
				end
				return
			elseif run._was_dc_dodge then
				-- Zero-Latency Attack Resume: the exact frame we exit the hitbox, drop order cooldown & attack immediately!
				ext.resume_after_dodge(t)
			end
		end
		if run._is_techies and run._ui_fight and not run.in_airlock and not run.minigame and not shared.dc_dodger_pending
			and fight.techies_traveling(hero,t,TAG,scope.spell_user_enabled) then return end
		if not defended and run._ui_fight and run._ui_items and scope.guard_step(hero,t) then return end
		if fight.meteor_wait(hero,t) and not (run.in_airlock or run.minigame or backstage_open()) then return end
		if run._is_sniper and fight.sniper_recheck(hero,t,TAG) then
			run.next_order,run.next_think,run.swing=t,t,nil
			return
		end
		if run._is_cm and run.cm_cycle and scope.cm_cycle_stop(hero,t) then return end
		ext.abyss_step(hero,t,false)
		if run._is_hoodwink and ui.fight:Get() and not (run.in_airlock or run.minigame or run.dialog)
			and fight.hw_charge(hero,t,TAG,scope.spell_user_enabled,shared.danger_at) then return end
		if run._is_snapfire and run.kisses_at and scope.aim_kisses(hero,t,run.in_airlock or backstage_open() or not ui.fight:Get()) then return end
		if run._is_largo and ui.fight:Get() and not largo_paused and not run.dialog
			and (not run.minigame or run.encounter=="bonus_player_battle") then
			if not fight.busy(hero) then fight.largo_beat_tick(hero,TAG,false,false,run.task=="backstage",scope.spell_user_enabled) end
			if fight.largo_hold(hero,t) then return end
		elseif run._is_invoker and fight.invoker_fast_tick then
			fight.invoker_fast_tick(hero, TAG, false)
		elseif run._is_bex and fight.bex_shrieking(hero,shared.dc_spotlight_active or spot.active) then
			local pos_b = Entity.GetAbsOrigin(hero)
			if run.in_airlock or run.minigame or backstage_open() or run.task=="to_exit" or run.task=="backstage"
				or shared.dc_spotlight_active or spot.active or (wants("Survive") and (phase_left() or 90)<=5) then
				fight.bex_evade(hero,t,TAG,shared.dc_spotlight_active or spot.active)
			else
				fight.bex_check_shriek_stop(hero, fight.enemies(hero, pos_b, 1190+(NPC.GetCastRangeBonus(hero) or 0)), TAG, false, shared.danger_at)
			end
			return
		elseif fight.check_channel_stop and (NPC.IsChannellingAbility(hero)
			or NPC.HasModifier(hero, "modifier_crystal_maiden_freezing_field")
			or NPC.HasModifier(hero, "modifier_crystal_maiden_freezing_field_dc")) then
			local stopped=fight.check_channel_stop(hero,TAG,false,shared.danger_at)
			if run._is_cm and (stopped or scope.cm_field_step(hero,t) or fight.cm_field_locks(hero)) then return end
		elseif run._is_cm and fight.cm_clear_field then
			if fight.cm_field_pending(t) then return end
			fight.cm_clear_field(t)
		end
	end
	if t < run.next_think then return end
	-- Adaptive combat tick: 20 Hz (0.05s) when enemies are within 1200u or on a boss, 10 Hz (0.10s) out of combat
	local in_combat_tick = false
	if not run.in_airlock and Entity.IsAlive(hero) then
		if spot.boss ~= nil or wants("DefeatBoss")
			or #fight.enemies(hero, Entity.GetAbsOrigin(hero), 1200) > 0 then
			in_combat_tick = true
		end
	end
	run.next_think = t + (in_combat_tick and 0.05 or 0.10)
	run._ui_fight = ui.fight:Get()
	run._ui_items = ui.items:Get()
	run._ui_debug = ui.debug:Get()
	run._ui_side_or_obj = ui.sideshows:Get() or ui.objectives:Get()
	run._ui_spot = (ui.spotlight and ui.spotlight:Get()) == true
	if combo_held() then
		set_task("paused")
		return
	end
	ext.check_hopeless_solo(hero, t)
	if ext.check_auto_leave(hero, t) then return end
	if not polled then read_hud() end
	survey_optional(hero)
	if Entity.IsAlive(hero) then spot.scan(hero, t) else spot.active, spot.aim, spot.best = false, nil, nil end
	spot.publish_boss(t)
	if side.uni_unstick(hero, t) then return end
	if t >= (run.next_beat or 0) and Entity.IsAlive(hero) then
		run.next_beat = t + 1
		local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
		local near = fight.enemies(hero, Entity.GetAbsOrigin(hero), 650)
		local exit = exit_spot(hero)
		local risk,mana,cap=fight.combat_health(hero,hp)
		local shield=mana and string.format(" mana %.0f/%.0f effective %.0f%%",mana,cap,risk*100) or ""
		log("beat", string.format("hp %.0f%% (%d) crowd %.1f limit %.1f lvl %d left %s exit %s", hp * 100, math.floor(Entity.GetHealth(hero) or 0),
			crowd_weight(hero, near, 650), engage_limit(hero, risk), math.floor(NPC.GetCurrentLevel(hero) or 0), tostring(phase_left()),
			exit and string.format("%.0f at %.0f,%.0f me %.0f,%.0f", (exit - Entity.GetAbsOrigin(hero)):Length2D(), exit.x, exit.y,
				Entity.GetAbsOrigin(hero).x, Entity.GetAbsOrigin(hero).y) or "-")..shield)
		log("combat", string.format("think %.1fms swings %d xp %.0f ", run.think_ms or 0, run.attacks or 0, Hero.GetCurrentXP(hero)) .. (run.dbg or ""))
		run.think_ms, run.dbg, run.attacks = 0, nil, 0
		scope.flush_hurt()
	end
	if t >= (run._obj_log_next or 0) then
		run._obj_log_next = t + 0.25
		local seen = {}
		for kind, done in pairs(run.objectives) do seen[#seen + 1] = kind .. (done and "+" or "-") end
		table.sort(seen)
		local key = table.concat(seen, " ") .. (run.in_airlock and " [airlock]" or "")
		if key ~= run.last_objectives then
			run.last_objectives = key
			log("objectives", key)
		end
	end
	if book_lock or t < run.next_order then return end
	-- Movement tasks can bypass combat_step for the entire duration of Howling Mass.
	-- Spend a single short cast, then yield to the same route. Evade/manual always run first.
	if run._is_bex and ui.fight:Get() and t>=(run.bex_mobile_next or 0)
		and not (run.in_airlock or run.minigame or run.dialog or run.interaction or run.swing
			or spot.active or shared.dc_spotlight_active or shared.dc_dodger_pending)
		and Entity.IsAlive(hero) and not hero_restricted(hero) then
		run.bex_mobile_next=t+0.09
		local rush=run.task=="to_exit" or run.task=="backstage" or backstage_open()
		local left=rush and phase_left()
		if (not left or left>1.3) and fight.bex_mass_active(hero) and not fight.busy(hero) then
			local units=fight.enemies(hero,Entity.GetAbsOrigin(hero),1180+(NPC.GetCastRangeBonus(hero) or 0))
			local ctx=fight.context(hero,units,units[1],TAG,false)
			ctx.exit_rush,ctx.breakout,ctx.kiting=rush,run.task=="breakout",run.task=="kite"
			ctx.pressure=run.pressure and run.pressure.room==run.encounter and t<(run.pressure.until_t or 0)
			ctx.danger_fn=shared.danger_at
			if rush or ctx.breakout then ctx.max_cast_point=0.36 end
			local sent,cp=fight.bex_step(hero,ctx)
			if sent=="cast" then
				ext.pt_on_cast(hero,cp or 0)
				run.next_order,run.last_move=t+math.max(0.10,(cp or 0.2)+0.08),nil
				think_log("BRAIN","hb:bex:"..ctx.cast_name,"bex применил "..ctx.cast_name.." в форме ("..tostring(run.task)..")"..(ctx.aim_log or ""),0.25)
				return
			end
		end
	end
	-- An ally can need a dispel even with no enemy in Legion's attack radius.
	if run._is_largo and not in_combat_tick and ui.fight:Get() and not fight.largo_between_rounds(run)
		and not run.minigame and not run.dialog and not run.interaction and not run.swing
		and Entity.IsAlive(hero) and not hero_restricted(hero) and not fight.busy(hero)
		and not __hero_channel_like(hero) and not NPC.IsStunned(hero) and not sready.has_ready_mod(hero)
		and not fight.largo_active(hero) and fight.largo_idle(hero,TAG,false,true,scope.spell_user_enabled) then
		run.next_order=t+0.08
		return
	end
	if ext.marci_follow(hero,t) then return end
	if run._support_key and not in_combat_tick and run._ui_fight and t>=(run.support_next or 0)
		and not (run.in_airlock or run.minigame or run.dialog or run.interaction or run.swing or spot.active
			or shared.dc_dodger_pending or shared.dc_spotlight_active or run.backstage_since)
		and run.task~="to_exit" and run.task~="backstage" and not backstage_open() and not sready.has_ready_mod(hero)
		and Entity.IsAlive(hero) and not hero_restricted(hero) and not fight.busy(hero)
		and not __hero_channel_like(hero) and not NPC.IsStunned(hero) then
		run.support_next=t+0.22
		local ctx=fight.context(hero,{},nil,TAG,false)
		local fired,cp=fight.support_idle(hero,run._support_key,ctx,scope.spell_user_enabled)
		if fired then
			think_log("BRAIN","support:"..ctx.cast_name,"Помощь между волнами · "..ctx.cast_name,0.3)
			ext.pt_on_cast(hero,cp or 0)
			run.next_order,run.last_move=t+(cp or 0)+0.1,nil
			return
		end
	end
	if run._is_cm and fight.cm_clone_pending(t) and ui.fight:Get() and not run.in_airlock and not run.minigame
		and not run.dialog and not run.interaction and not spot.active and not backstage_open() and not shared.dc_dodger_pending
		and Entity.IsAlive(hero) and not hero_restricted(hero) and not fight.busy(hero)
		and not NPC.HasState(hero, Enum.ModifierState.MODIFIER_STATE_SILENCED) and not NPC.IsStunned(hero) then
		local units=fight.enemies(hero,Entity.GetAbsOrigin(hero),1300)
		local sent,cp=fight.cm_follow(hero,fight.context(hero,units,nil,TAG,false),scope.spell_user_enabled)
		if sent then
			ext.pt_on_cast(hero,cp or 0)
			run.next_order,run.last_move=t+(cp or 0)+0.1,nil
			return
		end
		if fight.cm_clone_pending(t) then return end
	end
	if run._is_cm and not in_combat_tick and ui.fight:Get() and not run.in_airlock and not run.minigame
		and not run.dialog and not run.interaction and not run.swing and not spot.active and not backstage_open()
		and not shared.dc_dodger_pending and not run.backstage_since and not sready.has_ready_mod(hero)
		and Entity.IsAlive(hero) and not hero_restricted(hero) and not fight.busy(hero)
		and not NPC.HasState(hero, Enum.ModifierState.MODIFIER_STATE_SILENCED) and not NPC.IsStunned(hero) then
		local mana_ctx=fight.context(hero,{},nil,TAG,false)
		local fired,cp=fight.cm_rescue(hero,mana_ctx,scope.spell_user_enabled)
			if not fired then fired,cp=fight.cm_mana(hero,mana_ctx,scope.spell_user_enabled) end
		if fired then
			think_log("BRAIN","cm_ooc",(mana_ctx.cast_name or "CM")..(mana_ctx.aim_log or ""),0.4)
			ext.pt_on_cast(hero, cp or 0)
			run.next_order, run.last_move = t + (cp or 0) + 0.10, nil
			return
		end
	end
	if run._is_legion and ui.fight:Get() and not run.in_airlock and not run.minigame and not run.dialog
		and Entity.IsAlive(hero) and not fight.busy(hero) and not __hero_channel_like(hero)
		and not NPC.HasState(hero, Enum.ModifierState.MODIFIER_STATE_SILENCED) and not NPC.IsStunned(hero)
		and not run.swing and not spot.active and not backstage_open() then
		local saved, cp = fight.legion_rescue(hero, fight.context(hero, {}, nil, TAG, false), scope.spell_user_enabled)
		if saved then
			ext.pt_on_cast(hero, cp or 0)
			run.next_order, run.last_move = t + (cp or 0) + 0.1, nil
			return
		end
	end
	local c0 = os.clock()
	if t >= (run.next_ground or 0) then
		run.next_ground = t + 0.3
		mark_ground(hero)
	end
	think(hero)
	-- Keep auto-leave countdown visible in the status bar while still ticking safely
	if ext.leave_countdown_at then
		set_task("leaving", math.max(1, math.ceil(ext.leave_countdown_at - t)))
	end
	-- Anti-freeze watchdog: if alive and unexpectedly idle/stationary for >6.5s outside valid waits
	-- (standing ready on a plate, shopping, mystery box, stunned, spotlight safe zone, holding exit),
	-- flush stuck caches and nudge toward the active room/teammate so Self-Play never silently stalls.
	local enc_now = (run.encounter or ""):lower()
	if Entity.IsAlive(hero) and not hero_restricted(hero) and not run.dialog
		and not sready.has_ready_mod(hero) and not ext.busy_at_rest(hero,t)
		and not NPC.HasModifier(hero, "modifier_dark_carnival_mystery_box_in_box")
		and not __hero_channel_like(hero)
		and not (run.task == "sideshow" and (run.detail == "mystery shuffle" or run.detail == "mystery opening" or run.detail == "mystery done"))
		and not enc_now:find("tight_rope", 1, true) and not enc_now:find("rope", 1, true)
		and not NPC.HasModifier(hero, ROPE_WALKING) and not NPC.HasModifier(hero, ROPE_READY)
		and run.task ~= "hold" and run.task ~= "spotlight_in" and run.task ~= "dodge_manual" then
		local hpos = Entity.GetAbsOrigin(hero)
		-- Running into a wall is not progress. A real swing, cast or a
		-- displacement beyond the radius below resets the watchdog.
		local moving = NPC.IsAttacking(hero) or fight.busy(hero)
		local wd = run.wd
		if moving or not wd or t<wd.since or wd.stage~=run.stage_start_at or (hpos - wd.pos):Length2D() > 55 then
			run.wd = {pos = hpos, since = t, nudged = 0, stage=run.stage_start_at}
		elseif t - wd.since > 6.5 and t - (wd.last_reset or 0) > 6.0 then
			wd.last_reset = t
			run.nav_stick,run.path_estimate,run.walk_detour=nil,nil,nil
			wd.nudged = (wd.nudged or 0) + 1
			run.last_move, run.path, run.mv, run.progress = nil, nil, nil, nil
			run.plate_spot, run.plate_arrived = nil, nil
			run.plate_direct_until = t + 4.5
			run.walk_direct = nil
			run.explore_pt, run.explore_next, run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = nil, nil, 0, nil, nil, 0
			sready.cur, sready.arrived = nil, nil
			if side.globe then
				side.globe.tgt, side.globe.explore_pt, side.globe.mount_id, side.globe.mount_since = nil, nil, nil, nil
			end
			run.next_order = 0
			if ui.debug:Get() or wd.nudged == 1 then
				Log.Write(string.format("[SelfPlay] Watchdog: сброс застревания (task=%s, airlock=%s, enc=%s)",
					tostring(run.task), tostring(run.in_airlock), tostring(run.encounter)))
			end
			-- If truly idle with no action taken, walk toward the nearest living teammate (>320u away)
			if run.task == "idle" or ((run.task == "plate" or run.task == "plate_go") and wd.nudged >= 2) then
				local _, rpeers, team_c = plates.ally_info(hero)
				local dest = (rpeers[1] and rpeers[1].pos) or team_c or run.arrow
				if dest and (dest - hpos):Length2D() > 260 then
					move_to(dest, false)
				end
			end
		end
	else
		run.wd = nil
	end
	local spent = (os.clock() - c0) * 1000
	if spent > (run.think_ms or 0) then run.think_ms = spent end
end

function selfplay.OnUpdate()
	side.retry_globe()
	local ok, err = pcall(selfplay_on_update_body)
	if side.globe.pilot then
		local hero=Heroes.GetLocal()
		if not ok or not run.on or not run.minigame or not ui.sideshows:Get() or ui.native_games:Get() or run.in_airlock
			or not hero or not Entity.IsAlive(hero) or now()-side.globe.pilot.t>0.65 then
			side.release_globe()
		end
	end
	-- Globe controls must be released before the dispatcher handles a failure.
	if not ok then error(err, 0) end
end

function ext.external_order(data)
	if not data or not run.on or not in_mode() then return end
	local id = data.identifier
	if type(id) ~= "string" or id == "dc_dodger" or not id:lower():find("dodger", 1, true) then return end
	if data.npc and data.npc ~= Heroes.GetLocal() then return end
	if data.player and data.player ~= Players.GetLocal() then return end
	if run.in_airlock or run.dialog then return end
	run.external_until = now() + math.max(200, math.min(1500, ui.dodge_yield:Get())) / 1000
	shared.dodge_until = math.max(shared.dodge_until or 0, run.external_until)
end

-- An untagged navigation order from the local hero takes precedence
-- even when the mouse was released before the order callback.
function ext.manual_navigation(data,added)
	if not data or not data.order or data.queue==true then return end
	local kind=data.order
	local move=kind==ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION or kind==ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET
		or kind==ORDER.DOTA_UNIT_ORDER_ATTACK_MOVE
	local attack=kind==ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET
	if not move and not attack and kind~=ORDER.DOTA_UNIT_ORDER_STOP and kind~=ORDER.DOTA_UNIT_ORDER_HOLD_POSITION then return end
	if not in_mode() then return end
	local hero=Heroes.GetLocal()
	if not hero or (data.npc and data.npc~=hero) or (data.player and data.player~=Players.GetLocal()) then return end
	local id=data.identifier or ""
	local t=now()
	if added and ui.debug:Get() then
		local last=run.control_trace
		if not last or t<last.t or t-last.t>=0.65 or (last.id~=id and t-last.t>=0.08) then
			run.control_trace={t=t,id=id}
			local pos=data.position
			local dest=move and pos and pos.x and pos.y and string.format(" dest=(%.0f,%.0f)",pos.x,pos.y) or ""
			Log.Write(string.format("[DC-Control] t=%.2f source=%s order=%s auto=%s dodge=%s%s",t,
				id=="" and "untagged" or tostring(id):sub(1,48):gsub("[^%w_.-]","_"),tostring(kind),
				tostring(ui.enable:Get() and run.on),tostring(ui.native_dodge:Get() and ui.manual_dodge:Get()),dest))
		end
	end
	if id~="" or (added and not Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE2)) then return end
	if attack and not ui.yield_manual:Get() then return end
	local extended=ui.yield_manual:Get()
	local duration=attack and 0.55 or (move and 0.55 or 1.0)
	local backstage=run.in_airlock or (run.dialog and run.dialog.npc==SHOPKEEPER)
		or run.task=="plate_go" or run.task=="plate"
	if backstage and extended then duration=2.6 end
	local hand={hero=hero,at=t,move=move,until_t=t+duration}
	run.hand=hand
	if not ui.enable:Get() and ui.native_dodge:Get() and ui.manual_dodge:Get() then
		local ctx=run._manual_dctx or {}
		run._manual_dctx=ctx
		ctx.input_at,ctx.input_move,ctx.input_hero=t,move,hero
	end
	if run.on then
		run.manual_until=hand.until_t
		run.path,run.last_move,run.walk_direct,run.plate_arrive=nil,nil,nil,nil
		run.recent_dispatch,run.swing,run.mv,run.spot,run.breakout=nil,nil,nil,nil,nil
	end
end

function selfplay.OnPrepareUnitOrders(data)
	if in_mode() and side.block_dash(data) then return false end
	ext.manual_navigation(data)
	ext.external_order(data)
	local w = side.uni_watch
	if w and w.goal and run.on and ui.enable:Get() and ui.sideshows:Get() and not ui.native_games:Get()
		and data and data.identifier == "dark_carnival_unicycle"
		and data.order == ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION and now() < w.until_t
		and not combo_held() and not Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE1)
		and not Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE2) then return false end
	if not data or not run.on or not in_mode() then return true end
	local id = data.identifier or ""
	if data.order==ORDER.DOTA_UNIT_ORDER_CAST_POSITION and data.ability and data.position
		and data.npc and data.npc==Heroes.GetLocal() and not data.queue then
		local ok,name=pcall(Ability.GetName,data.ability)
		local spec=ok and fight.ITEMS[name]
		if spec and spec.role=="blink" then shared.note_blink(data.npc,data.position) end
	end
	if id == TAG then return true end
	if data.npc and data.npc ~= Heroes.GetLocal() then return true end
	if data.player and data.player ~= Players.GetLocal() then return true end
	run.recent_dispatch=nil
	if id == "dc_dodger" or id == "dc_combo" then return true end
	if data.ability and fight.manual_chakram then fight.manual_chakram(data.ability) end
	if data.order == ORDER.DOTA_UNIT_ORDER_CAST_TOGGLE and data.ability then
		local ok, name = pcall(Ability.GetName, data.ability)
		if ok and (name == "item_armlet" or name == "item_berserkers_sabatons") then
			shared.ext_toggle_at = shared.ext_toggle_at or {}
			shared.ext_toggle_at[name], shared.ext_armlet_t = now(), now()
		end
	elseif id == "" and ui.yield_manual:Get() and not data.queue and data.order and data.order~=ORDER.DOTA_UNIT_ORDER_TRAIN_ABILITY
        and data.order~=ORDER.DOTA_UNIT_ORDER_MOVE_ITEM and data.order~=ORDER.DOTA_UNIT_ORDER_PURCHASE_ITEM
        and data.order~=ORDER.DOTA_UNIT_ORDER_SELL_ITEM and (Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE1)
		or Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE2)) then
		local t = now()
		if run.in_airlock or (run.dialog and run.dialog.npc==SHOPKEEPER)
			or run.task=="plate_go" or run.task=="plate" then
			-- A second manual move renews control, even inside the first grace period.
			run.manual_until=t+2.6
			run.path,run.last_move,run.walk_direct,run.plate_arrive=nil,nil,nil,nil
		else run.manual_until=math.max(run.manual_until or 0,t+0.55) end
	end
	return true
end

function selfplay.OnUnitOrderAdded(data)
	if data and data.order==ORDER.DOTA_UNIT_ORDER_CAST_POSITION and data.ability and data.npc
		and data.position and not data.queue and run.on and in_mode() then
		spot.observe_arena(data.npc,data.ability,data.position,now())
	end
	ext.manual_navigation(data,true)
	ext.external_order(data)
	if data and data.identifier == "dark_carnival_unicycle" and run.on and run._ui_en and not ui.native_games:Get()
		and data.order == ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION and ui.sideshows:Get()
		and (not data.npc or data.npc == Heroes.GetLocal()) then
		local t = now()
		local w = side.uni_watch
		if not w or t < w.last or t - w.last > 1.4 then
			w = {orders = 0}
			side.uni_watch = w
		end
		w.last, w.orders = t, w.orders + 1
		local p = data.position
		if p and (p.x ~= 0 or p.y ~= 0) then w.target = Vector(p.x, p.y, p.z or 0) end
	end
end

local function release_wave_box(data)
	if not data or not run.wave_boxes[data.index] then return end
	run.wave_boxes[data.index]=nil
	if not next(run.wave_boxes) then run.wave_boxes=nil end
end

function selfplay.OnParticleCreate(data)
	if not run._ui_en or not run._in_mode_v then return end
	if run.wave_boxes then release_wave_box(data) end
	if run._is_largo and fight.largo_on_particle then fight.largo_on_particle(data) end
	local raw_nm = data and (data.fullName or data.name)
	if not raw_nm or raw_nm == "" then return end
	if run.on and data.index and (raw_nm=="particles/gameplay/summoning_box_target.vpcf"
		or raw_nm=="summoning_box_target" or raw_nm=="summoning_box_target.vpcf")
		and not (run.in_airlock or run.minigame or run.survive_boss or fight.brawl)
		and (run.encounter or ""):find("^combat_") and not run.encounter:find("cogliacci",1,true) then
		local t=now()
		run.wave_boxes=run.wave_boxes or {}
		run.wave_boxes[data.index]={room=run.encounter,stage=run.stage_start_at,at=t,expires=t+2}
	end
	if run._ui_side_or_obj then
		local enc = run.encounter or ""
		if run.in_airlock or enc:find("^bonus_") or raw_nm:find("globe", 1, true) or raw_nm:find("Globe", 1, true) then
			side.on_particle_create(data)
		end
	end
	if data.index and spot.particles[data.index] then spot.on_particle_destroy(data) end
	if run.on and run._ui_spot and data.index and raw_nm:lower():find("cogliacci_spotlight",1,true) then
		spot.on_particle_create({index=data.index,fullName=raw_nm})
	end
end

local function update_wave_box(data)
	local b=data and run.wave_boxes[data.index]
	local p=data and data.position
	if b and data.controlPoint==0 and p and (p.x~=0 or p.y~=0) then b.x,b.y=p.x,p.y end
end

function selfplay.OnParticleUpdate(data)
	if not run._ui_en or not run._in_mode_v then return end
	if run.wave_boxes then update_wave_box(data) end
	if next(side.hazards) or next(side.rewards) or next(side.pads)
		or (side.globe and side.globe.fx_spots and next(side.globe.fx_spots)) then
		side.on_particle_update(data)
	end
	if run._ui_spot and next(spot.particles) then
		spot.on_particle_update(data)
	end
end

selfplay.OnParticleUpdateFallback = selfplay.OnParticleUpdate

function selfplay.OnParticleUpdateEntity(data)
	if not run._ui_en or not run._in_mode_v then return end
	if run.wave_boxes then update_wave_box(data) end
	if next(side.rewards) or next(side.hazards)
		or (side.globe and side.globe.fx_spots and next(side.globe.fx_spots)) then
		side.on_particle_update_ent(data)
	end
end

function selfplay.OnProjectile(data)
	if data and data.isAttack and run.on and run._ui_en and run._in_mode_v
		and not (run.in_airlock or run.minigame or fight.brawl) then
		TEAM.ally_shot(Heroes.GetLocal(),data,now())
	end
end

function selfplay.OnEntityCreate(entity)
	if fight.invalidate_world then fight.invalidate_world(entity) end
end

function selfplay.OnEntityDestroy(entity)
	if fight.invalidate_world then fight.invalidate_world(entity) end
	if next(side.rewards) or next(side.hazards)
		or (side.globe and side.globe.fx_spots and next(side.globe.fx_spots)) then
		side.on_entity_destroy(entity)
	end
end

function selfplay.OnParticleDestroy(data)
	if not run._ui_en or not run._in_mode_v then return end
	if run.wave_boxes then release_wave_box(data) end
	if next(side.hazards) or next(side.rewards) or next(side.pads)
		or (side.globe and side.globe.fx_spots and next(side.globe.fx_spots)) then
		side.on_particle_destroy(data)
	end
	if next(spot.particles) then
		spot.on_particle_destroy(data)
	end
end

function selfplay.OnDraw()
	local in_m = in_mode()
	local tc = os.clock()
	if tc >= (ext._cam_next or 0) then
		ext._cam_next = tc + 0.10
		ext.update_camera(in_m and Heroes.GetLocal() or nil)
	end
	if not in_m or not ui.enable:Get() or not ui.status:Get() then return end
	scope.draw_status(tc)
end

function selfplay.OnGameEnd()
	plates.reset_drops()
	run.hurt_by,run._unit_stat_c,run.hit_cleanup=nil,nil,nil
	run.blink,run.last_hero_pos=nil,nil
	use("assets.dc_grapple").cancel()
	run.grapple_next,run.pause_pressed,run.pause_at=nil,nil,nil
	run.hand,run.control_trace,run.manual_until=nil,nil,nil
	shared.cyclone_until,shared.ally_cyclone_until=nil,nil
	release_manual()
	fight.kunkka_results(true)
	fight.largo_results(true)
	run.largo_walk=nil
	side.release_globe()
	scope.routines.summonFocus = nil
	run.interaction, run.interact_retry = nil, nil
	run.outposts_cleared,run.outpost_room,run.obj_done=nil,nil,nil
	run.sb_exit_cast,run.sb_check,run.hit_at,run.peel,run.peel_retry=nil,nil,nil,nil,nil
	run.final_transition,run.boss_path,run.recent_dispatch,run.cog_identity,run.hurt=nil,nil,nil,nil,nil
	run.last_combat_room,run.cog_wait_objective,run.boss_dps_t=nil,nil,nil
	run.wave_boxes=nil
	run.native_kind=nil
	run.minigame, run.external_until, run.pt_cycle, run.pt_next = false, nil, nil, 0
    run.pt_press,run.pt_scan=nil,nil
	run.breakout,run.phase_retry_at,run.boss_stop_at,run.body_trapped_until,run.body_trapped_pos=nil,nil,nil,nil,nil
	shared.stage_boss, shared.is_stage_boss, shared.dodge_resume_at, shared.boss_active_name = nil,nil,nil,nil
	run._dctx, run._dodger, run.exit_route, run.light_stop_at = nil, nil, nil, nil
	run.kisses_at,run.kisses_stop_until,run.satanic_t,run._is_snapfire=nil,nil,nil,nil
	run.kisses_next,run.kisses_aim=nil,nil
	side.uni_watch = nil
	run._in_mode_t, run._is_largo_idx, run._is_largo, run._is_invoker, run._is_bex, run._draw_c = nil, nil, nil, nil, nil, nil
	run._hero_idx, run._ui_en, run._ui_fight, run._ui_items, run._rd_opts, run._ui_debug, run._ui_side_or_obj, run._ui_spot = nil, nil, nil, nil, nil, nil, nil, nil
	run.path_estimate,run.temp_trees=nil,nil
	run._map_tree_chunks, run.tree_cache, run.gnav_fast, run.pickup_meta = nil, nil, nil, nil
	run._unit_stat_c, run._obj_hud_next, run._obj_log_next, run._tlog, run._was_dc_dodge = nil, nil, nil, nil, nil
	run.arena_check, run.guard_zone, run.arena, run.frontline, run.priority, run.ranged_focus = nil,nil,nil,nil,nil,nil
	run.siphon_lock,run.arena_cast=nil,nil
	if run.clear_hud_cache then run.clear_hud_cache() end
	__reset_pchan()
	run.on, run.armed = false, false
	run.arrow, run.hints, run.dialog, run.talked, run.visits, run.talk_retries, run.talk_watch, run.airlock = nil, {}, nil, {}, {}, {}, nil, nil
	run.shop_finishes, run.shop_closed, run.talk_direct_until, run.walk_direct, run.shop_premature = {}, nil, nil, nil, 0
	run.airlock_at, run.last_dialog_end, run.backstage_since, run.plate_direct_until = nil, nil, nil, nil
	run.backstage_open, run.timed_stage, run.ten_left, run.stage_start_at, run.stage_start_pos = false, nil, nil, nil, nil
	run.airlock_entry, run.entry_airlocks, run.old_npcs, run.old_airlocks, run.bad_airlocks = nil, {}, {}, {}, {}
	run.old_npc_pts, run.old_al_pts, run.old_plate_pts, run.bad_airlock_npcs, run.cur_airlock_seen = {}, {}, {}, {}, {npcs = {}, als = {}}
	run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache, run.walk_detour, run.walk_osc = nil, 0, nil, nil, nil, nil
	run.had_boss_obj, run.had_survive_obj, run.boss_killed, run.backstage_event = false, false, false, false
	run.escort_vip, run.escort_since, run.escort_rocks, run.escort_watch, run.escort_roam = nil, nil, nil, nil, nil
	run.approach_watch, run.explore_pt, run.explore_next, run.last_al_pos, run.next_al_track = nil, nil, nil, nil, nil
	run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule, run.exit_commit_until, run.cap_peel_until = nil, nil, nil, nil, nil, nil
	run.plate_unmet_since, run.shop_click_at = nil, nil
	run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = 0, nil, nil, 0
	run.revive_cast,run.revive_step,run.revive_at,run.revive_done_at,run.revive_target=nil,0,nil,nil,nil
	run.gear_at,run.gear_last,run.cm_action_at,run.cm_exit_at,run.cm_exit_cast,run.cm_cycle=nil,nil,nil,nil,nil,nil
	run.book_order,run.book_watch=nil,nil
	run.next_order, run.next_pickup_scan, run.hazard_hold = 0, 0, nil
	run.next_think, run.next_ground, run.focus, run.last_shot = 0, 0, nil, nil
	run.box_anchor, run.body_trapped_until, run.body_trapped_pos = nil, nil, nil
	run._gs_val, run._gs_next = nil, nil
	run.crystal_pick, run.crystal_yield_until, run.had_crystal_at, run.crystal_wait = nil, nil, nil, nil
	run.crystal_lane, run.crystal_cast, run.crystal_budget = nil, nil, nil
	run.boss_watch,run.boss_hopeless=nil,false
	run.channel_wait, run.nav_stick, run.nav_far_log, run.skirt, run.door_hyst = nil, nil, nil, nil, nil
	run.rush_commit_until, run.rush_blk_at, run.finale_commit_until = nil, nil, nil
	run.last_exit_goal, run.to_exit_lock, run.opt_open_since, run.boss_killed_at, run.door_side_t = nil, nil, nil, nil, nil
	ext.freeze_gt, ext.freeze_gt_t, ext.freeze_pos, ext.freeze_pos_t, ext.freeze_banner_t = nil, nil, nil, nil, nil
	run.exit_push, run.exit_push_ban, run.boss_walk_next, run.combat_since, run.revived, run.roshan_steer = nil, nil, nil, nil, nil, nil
	run.mv, run.stuck_dirs, run.last_move, run.swing, run.anim, run.spot, run.orbit_dir, run.last_orbit_t, run._team_fctx = nil, nil, nil, nil, nil, nil, nil, nil, nil
	run.flee_lock, run._boss_aoe, run._boss_st, run.boss_pickup_cd, run.next_dodge_cast = nil, nil, nil, nil, nil
	shared.dodge_until, shared.kiting_until, shared.goal, shared.ext_armlet_t, shared.ext_toggle_at = 0, 0, nil, nil, nil
	shared.proj_hazards = nil
	HOPE.samples, HOPE.alone_since, HOPE.bad_since, ext.hopeless_at, HOPE.next = {}, nil, nil, nil, 0
	Config.WriteString("dc_shared", "shop_done", "")
	run.wall_cells, run.walls, run.path, run.progress, run.hold_override, run.goal_stuck, run.safe, run.hold = nil, nil, nil, nil, nil, nil, nil, nil
	run.exit_cache, run.exit_last, run.wall_reset_at, run.bad_targets, run.wd = nil, nil, nil, nil, nil
	run.plate_avoid, run.plate_entered_at, run.plate_overlap_since, run.plate_peer_t = nil, nil, nil, nil
	ext.sess_reconn_tries, ext._cam_next = 0, nil
	shared.in_airlock, shared.run_stage, shared.round_num = nil, nil, nil
	shared.encounter = nil

	shared.shop_entindex = nil
	side.reset_fx()
	spot.reset()
	sready.reset("")
	ext.reset()
	ext.release_camera()
	TEAM.reset()
	fight.forget()
end

function selfplay.OnPreReload()
	release_manual()
	side.release_globe()
	run.breakout,run.phase_retry_at,run.boss_stop_at,run.body_trapped_until,run.body_trapped_pos=nil,nil,nil,nil,nil
	shared.stage_boss, shared.is_stage_boss, shared.dodge_resume_at, shared.boss_active_name = nil,nil,nil,nil
	ext.release_camera()
end
--#endregion

return selfplay
end
