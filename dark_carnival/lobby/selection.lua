return function(scope)
local HEROES, gc, ui, ORDER = scope.HEROES, scope.gc, scope.ui, scope.ORDER
local ACH, LEVEL_BASE, LEVEL_STEP, LEVEL_MAX = scope.ACH, scope.LEVEL_BASE, scope.LEVEL_STEP, scope.LEVEL_MAX
local pick, event, STATS, PLANS = scope.pick, scope.event, scope.STATS, scope.PLANS
local BLESSING_ROWS, BLESSINGS, protobuf, account_id = scope.BLESSING_ROWS, scope.BLESSINGS, scope.protobuf, scope.account_id
local now, ask_event_points, UNLOCK_COST, send_gc = scope.now, scope.ask_event_points, scope.UNLOCK_COST, scope.send_gc
local MSG, EVENT_ID, ACTION_LEVEL, ACTION_COGS_IN = scope.MSG, scope.EVENT_ID, scope.ACTION_LEVEL, scope.ACTION_COGS_IN
local ACTION_COGS_OUT, S, json_decode, autoplay = scope.ACTION_COGS_OUT, scope.S, scope.json_decode, scope.autoplay
local TEAM, sync_diff5_from_mode, post, stats_enabled = scope.TEAM, scope.sync_diff5_from_mode, scope.post, scope.stats_enabled
local STATE_GAME_IN_PROGRESS, PAGES, routines, STATE_POST_GAME = scope.STATE_GAME_IN_PROGRESS, scope.PAGES, scope.routines, scope.STATE_POST_GAME
local STATE_HERO_SELECTION, STATE_STRATEGY, shared = scope.STATE_HERO_SELECTION, scope.STATE_STRATEGY, scope.shared

local function is_unlocked(name)
	local hero = HEROES[name]
	if not hero then return false end
	if not hero.unlock then return true end
	if not gc.known then return true end -- if GC hasn't replied yet, allow try_pick fallback
	return gc.unlocked[hero.unlock] == true
end

local hero_plans=scope.use("assets.dc_hero_plan")
local items=scope.use("assets.dc_build_data").ITEM_DATA

-- Recipes without a unique hero requirement. Prefer the actual build,
-- then its components and compatible heroes for less common relics.
local fits={
	item_dc_apex={axe=true,legion_commander=true,gyrocopter=true,ursa=true,invoker=true},
	item_dc_arcanists_armor={largo=true,oracle=true,dazzle=true,dark_seer=true,keeper_of_the_light=true},
	item_dc_vermillion_robe={axe=true,shredder=true,dark_seer=true,mars=true,bex=true},
	item_dc_vindicators_axe={troll_warlord=true,ursa=true,legion_commander=true,marci=true},
	item_dc_trickster_cloak={oracle=true,dazzle=true,largo=true,keeper_of_the_light=true},
	item_dc_vambrace={axe=true,mars=true,dawnbreaker=true,spirit_breaker=true},
	item_dc_force_boots={crystal_maiden=true,oracle=true,dazzle=true,techies=true,sniper=true},
	item_dc_minotaur_horn={axe=true,mars=true,shredder=true,spirit_breaker=true},
	item_dc_penta_edged_sword={kunkka=true,legion_commander=true,dawnbreaker=true,kez=true,ursa=true},
	item_dc_princes_knife={hoodwink=true,windrunner=true,sniper=true,gyrocopter=true},
	item_dc_elven_tunic={muerta=true,windrunner=true,gyrocopter=true,mirana=true,troll_warlord=true},
	item_dc_khanda={lina=true,sniper=true,mirana=true,arc_warden=true},
	item_necronomicon_4={largo=true,venomancer=true,invoker=true,oracle=true,dark_seer=true},
	item_dc_devils_will={techies=true,void_spirit=true,lina=true,oracle=true,invoker=true},
}
local relic_fit={}
local function fit_for(hero)
	if relic_fit[hero] then return relic_fit[hero] end
	local paths,parts={},{}
	local function visit(n,depth)
		if depth>2 or not n or n:find("^item_recipe_") or parts[n] then return end
		parts[n]=true
		for _,p in ipairs(items[n] and items[n].parts or {}) do visit(p,depth+1) end
	end
	for _,name in ipairs((hero_plans[hero] or {}).items or {}) do
		visit(name,0)
		if ACH.is_relic(name) then paths[name]=12 end
	end
	for name in pairs(ACH.RELIC_ITEMS) do
		if not paths[name] then
			local score=fits[name] and fits[name][hero] and 4 or 0
			for _,p in ipairs(items[name] and items[name].parts or {}) do
				if parts[p] and items[p] and (items[p].c or 0)>=900 then score=score+1 end
			end
			if score>0 then paths[name]=math.min(7,score) end
		end
	end
	-- These branches require an attack build and are excluded by the shop.
	if hero=="largo" or hero=="venomancer" or hero=="snapfire" then
		paths.item_slippers_of_the_abyss,paths.item_dc_vindicators_axe=nil,nil
	end
	relic_fit[hero]=paths
	return paths
end

-- Collection picks never use the permissive retry for an unknown unlock.
-- A delayed event reply can still use unlocks saved for this account.
local function souvenir_unlocked(name)
	local hero=HEROES[name]
	if not hero then return false end
	if not hero.unlock or gc.known then return is_unlocked(name) end
	return gc.account and ACH.account_id==gc.account
		and (not gc.season or not ACH.gc_season or gc.season==ACH.gc_season)
		and (tonumber(ACH.gc_actions[tostring(hero.unlock)]) or 0)>0
end

local function collection_order(names,mode)
	if mode<4 or mode>6 then return names end
	local ages,rank,locked={},{},0
	for i,n in ipairs(ACH.collection_recent) do ages[n]=i end
	for i,hero in ipairs(names) do
		local unique,rel,score=0,0,0
		if mode~=5 then
			for _,key in ipairs(scope.collection_souvenirs[hero] or {}) do
				if not ACH.has_souvenir(key) then unique=unique+1 end
			end
		end
		if mode~=4 then
			for name,w in pairs(fit_for(hero)) do
				if not ACH.has_relic(name) then rel=rel+1;score=score+w end
			end
		end
		if mode~=4 or (unique>0 and souvenir_unlocked(hero)) then
			rank[#rank+1]={hero=hero,index=i,age=ages[hero] or 32,unique=unique,relics=rel,
				score=unique*8+score,goals=(unique>0 and 1 or 0)+(rel>0 and 1 or 0)}
		elseif unique>0 then
			locked=locked+1
		end
	end
	table.sort(rank,function(a,b)
		if (a.goals>0)~=(b.goals>0) then return a.goals>0 end
		if a.age~=b.age then return a.age>b.age end
		if a.goals~=b.goals then return a.goals>b.goals end
		if a.score~=b.score then return a.score>b.score end
		return a.index<b.index
	end)
	local out={}
	for i,r in ipairs(rank) do out[i]=r.hero end
	return out,rank,locked
end

local function diff5_active()
	local mode=ui.pick_mode:Get()
	return mode==3 or mode==7 or (mode<3 and ACH.diff5_mode())
end

local function ranked(order)
	local names=event.rank(order,diff5_active())
	return collection_order(names,ui.pick_mode:Get())
end

local function remember_selection(hero)
	if not hero or not HEROES[hero] then return end
	pick.last_picked=hero
	if ui.pick_mode:Get()<4 or ui.pick_mode:Get()>6 or ACH.collection_recent[1]==hero then return end
	local recent={hero}
	for _,h in ipairs(ACH.collection_recent) do
		if h~=hero and HEROES[h] then recent[#recent+1]=h end
	end
	ACH.collection_recent=recent
	ACH.save()
end

local function pool_status(text)
	if pick.pool_status==text then return end
	pick.pool_status=text
	if text then
		ui.pool_status:ForceLocalization(text)
		Log.Write("[DCAutoplay] "..text)
	end
	ui.pool_status:Visible(text~=nil)
end

local function hero_order()
	-- collection_order builds its own list, preserving ORDER and the saved checkboxes.
	if ui.pick_mode:Get()==4 then return ORDER end
	-- Respect exact order of enabled heroes in the MultiSelect widget (incl. drag-reordering if supported)
	local out = {}
	if ui.heroes and ui.heroes.ListEnabled then
		local ok, enabled = pcall(ui.heroes.ListEnabled, ui.heroes)
		if ok and type(enabled) == "table" and #enabled > 0 then
			for _, name in ipairs(enabled) do
				if HEROES[name] then out[#out + 1] = name end
			end
		end
	end
	if #out == 0 then
		for _, name in ipairs(ORDER) do
			if ui.heroes:Get(name) then
				out[#out + 1] = name
			end
		end
	end
	if not diff5_active() then return out end
	-- Both 5+ modes exclude every completed hero, including the last
	-- checked hero. Keep the original count for the empty-pool message.
	local need = {}
	for _,name in ipairs(out) do
		if not ACH.has_diff5(name) then need[#need+1]=name end
	end
	return need,#out
end

local function level_cost(level)
	return LEVEL_BASE + LEVEL_STEP * level
end

local function affordable_levels(level, cogs)
	local n, spent = 0, 0
	while level + n < LEVEL_MAX and spent + level_cost(level + n) <= cogs do
		spent = spent + level_cost(level + n)
		n = n + 1
	end
	return n
end

-- Event points (unlocks) and player stats (souvenirs) arrive separately.
-- Wait for both before committing a hero or a hero-specific upgrade plan.
local function souvenir_wait()
	if ui.pick_mode:Get()~=4 or ACH.gc_ready.stats then return end
	if now()-pick.select_started<4 then
		return PAGES.is_ru and "Сувениры · обновляю коллекцию" or "Souvenirs · syncing collection"
	end
	if not gc.account or ACH.account_id~=gc.account or not next(ACH.souvenirs) then
		return PAGES.is_ru and "Нет прогресса · обновите или выберите вручную" or "No collection data · refresh or pick manually"
	end
end

local function chosen_hero()
	if pick.done and pick.last_picked then return pick.last_picked end
	if pick.current then return pick.current end
	if souvenir_wait() then return nil end
	local o = ranked(hero_order())
	for _, name in ipairs(o) do
		if is_unlocked(name) then return name end
	end
	-- GC data may be stale or partial; the user's ticked list wins over our reconstruction
	if diff5_active() or ui.pick_mode:Get()>=4 then return nil end
	if o[1] then return o[1] end
	return "gyrocopter"
end

local function brain_upgrade_stats(hero_name)
	if not (STATS and STATS.view and hero_name) then return nil, nil end
	local npc = "npc_dota_hero_" .. hero_name
	local view = STATS.view(npc)
	local up = view and view.data and view.data.upgrades
	local base = view and view.data and view.data.wr
	if type(up) ~= "table" or (up.players or 0) < 20 then
		local h = STATS.heroes and STATS.heroes[npc]
		local all = type(h) == "table" and h.by_difficulty and h.by_difficulty.all
		if all and type(all.upgrades) == "table" and (all.upgrades.players or 0) > (type(up) == "table" and up.players or 0) then
			up, base = all.upgrades, all.wr
		end
	end
	if type(up) ~= "table" or type(up.rows) ~= "table" or (up.players or 0) < 20 then return nil, nil end
	return up.rows, base or 0.5
end

local function plan_for(hero_name, points)
	local mode = ui.build:Get()
	local attacker = mode == 2 or (mode == 0 and HEROES[hero_name] and HEROES[hero_name].attacker)
	local fallback = PLANS[attacker and "attacker" or "caster"]

	-- In Auto mode (mode == 0), build the tree directly from live dc-build-brain winning upgrade stats
	-- across the 6 verified prerequisite chains (strictly left-to-right per row so GC always accepts it).
	if mode == 0 and points > 0 then
		local rows_data, base_wr = brain_upgrade_stats(hero_name)
		if rows_data then
			local row_names = {"power", "resources", "attack", "spells", "survival", "shop"}
			local node_score = {}
			for _, rname in ipairs(row_names) do
				local rlist = BLESSING_ROWS[rname]
				local cells = type(rows_data[rname]) == "table" and rows_data[rname] or {}
				-- A dump cell that zero players bought used to HARD-BLOCK the rest of the row, which made
				-- the imbalanced 4- (3 cost) and 8-position (6 cost) capstones — the exact picks the author
				-- demands on every line, "8 не качает вообще" — unreachable. Rows stay traversable now:
				-- nodes with dump data dominate normally; data-dead nodes carry a modest default score,
				-- so the chain keeps advancing toward the end-cap nodes the author wants.
				for idx = 1, #rlist do
					local c = cells[idx]
					local rate = nil
					local wr = base_wr
					if type(c) == "table" and type(c.rate) == "number" then
						rate = c.rate
						wr = (type(c.n) == "number" and c.n >= 10 and type(c.wr) == "number") and c.wr or base_wr
					end
					local off_role = (attacker and rname == "spells") or ((not attacker) and rname == "attack")
					local role_mult = (off_role and (rate or 0) < 0.35) and 0.32 or 1.0
					local delta = wr - base_wr
					if delta < -0.14 then delta = -0.14 elseif delta > 0.25 then delta = 0.25 end
					local nkey = rlist[idx]
					local cid = BLESSINGS[nkey] and BLESSINGS[nkey].cost or 1
					-- Imbalance picks the author insists are mandatory: the 3-cost (position 4) and
					-- 6-cost (position 8) end nodes of every chain. Reward them on top of raw data.
					local imbalance = (cid >= 6 and 1.6) or (cid >= 3 and 1.3) or 1.0
					if rate then
						node_score[nkey] = math.max(0.001, math.sqrt(rate) * (1.0 + delta * 2.0) * role_mult * imbalance)
					else
						-- data-dead cell (nobody bought it / dump hole): still purchasable, modest score
						node_score[nkey] = math.max(0.001, 0.38 * role_mult * imbalance)
					end
				end
			end

			local depth = {power = 0, resources = 0, attack = 0, spells = 0, survival = 0, shop = 0}
			local taken_id, ids, used = {}, {}, 0
			-- Greedy lookahead over prefix bundles of 1..4 nodes per row; value = branch data only (rate x winrate delta), no cost boosts
			while used < points do
				local rem = points - used
				local best_row, best_len, best_val, best_cost = nil, 0, 0, 0
				for _, rname in ipairs(row_names) do
					local rlist = BLESSING_ROWS[rname]
					local d0 = depth[rname]
					local row_end = #rlist
					local b_cost, b_sum = 0, 0
					for step = 1, math.min(4, row_end - d0) do
						local nkey = rlist[d0 + step]
						local row = BLESSINGS[nkey]
						if not row then break end
						b_cost = b_cost + row.cost
						if b_cost > rem then break end
						b_sum = b_sum + (node_score[nkey] or 0)
						-- Tiny cost damping (0.12, was 0.35) so 3- and 6-cost imbalance nodes are no longer
						-- priced out of the value-per-point race. Winrate-first value, sqrt popularity.
						local vpp = b_sum / (b_cost ^ 0.12)
						if vpp > best_val then
							best_row, best_len, best_val, best_cost = rname, step, vpp, b_cost
						end
					end
				end
				if not best_row or best_val <= 0.001 then break end
				local rlist = BLESSING_ROWS[best_row]
				for step = 1, best_len do
					local nkey = rlist[depth[best_row] + step]
					local row = BLESSINGS[nkey]
					ids[#ids + 1] = row.id
					taken_id[row.id] = true
				end
				depth[best_row] = depth[best_row] + best_len
				used = used + best_cost
			end
			-- Spend any leftover points via fallback plan while preserving strict left-to-right row order
			if used < points then
				local node_pos = {}
				for _, rname in ipairs(row_names) do
					for idx, nkey in ipairs(BLESSING_ROWS[rname]) do
						node_pos[nkey] = {r = rname, i = idx}
					end
				end
				for _, nkey in ipairs(fallback) do
					local row = BLESSINGS[nkey]
					local np = node_pos[nkey]
					if row and np and not taken_id[row.id] and depth[np.r] == np.i - 1 and used + row.cost <= points then
						ids[#ids + 1] = row.id
						taken_id[row.id] = true
						depth[np.r] = np.i
						used = used + row.cost
					end
				end
			end
			if #ids > 0 then
				return ids, used
			end
		end
	end

	local ids, used = {}, 0
	for _, node in ipairs(fallback) do
		local row = BLESSINGS[node]
		if used + row.cost > points then break end
		used = used + row.cost
		ids[#ids + 1] = row.id
	end
	return ids, used
end

local function selected_hero_id()
	local player = Players.GetLocal()
	if not player then return 0 end
	local ok, td = pcall(Player.GetTeamData, player)
	return tonumber(ok and td and td.selected_hero_id) or 0
end

local HERO_BY_ID = {}
for hname, hinfo in pairs(HEROES) do
	if hinfo.id and hinfo.id > 0 then HERO_BY_ID[hinfo.id] = hname end
end

local function teammate_picked_info()
	local taken, names = {}, {}
	local lp = Players and Players.GetLocal and Players.GetLocal() or nil
	local ok_all, plist = pcall(Players.GetAll)
	if ok_all and type(plist) == "table" then
		for _, p in ipairs(plist) do
			if p ~= lp then
				local ok_td, td = pcall(Player.GetTeamData, p)
				local hid = ok_td and td and tonumber(td.selected_hero_id) or 0
				if hid and hid > 0 then
					taken[hid] = true
					local nm = HERO_BY_ID[hid]
					if nm then names[#names + 1] = nm end
				end
			end
		end
	end
	return taken, names
end

local function diff5_fallback()
	return ui.pick_mode:Get()==7 or not ui.diff5_only:Get()
end

local function next_unlock(taken)
	if ui.pick_mode:Get()==4 then return end
	local d5=diff5_active()
	local function permitted(name)
		local h=HEROES[name]
		return h and h.unlock and not gc.unlocked[h.unlock] and (not d5 or
			(not ACH.has_diff5(name) and not (taken and taken[h.id]) and not pick.tried[name]))
	end
	for _,name in ipairs(ranked(hero_order())) do
		if permitted(name) then return name end
	end
	-- List + Auto extends the free pick pool only. It never authorizes
	-- spending cogs on unchecked heroes.
	if d5 and not ui.diff5_only:Get() and ui.pick_mode:Get()~=7 then
		for _,name in ipairs(ORDER) do
			if permitted(name) then return name end
		end
	end
end

local function diff5_purchase()
	if not (gc.known and diff5_active() and (ui.unlock:Get() or ACH.mode_diff5_autobuy))
		or pick.unlock_sent or pick.done or pick.current or selected_hero_id()>0 then return end
	local taken=teammate_picked_info()
	if not ui.unlock:Get() then
		local names=diff5_fallback() and ORDER or hero_order()
		for _,name in ipairs(names) do
			if not ACH.has_diff5(name) and not pick.tried[name] and not taken[HEROES[name].id]
				and is_unlocked(name) then return end
		end
	end
	return next_unlock(taken)
end

-- Spending permission and pick availability are different. A teammate can
-- temporarily occupy a hero, and a manual selection can end this draft.
-- Neither completes a missing Difficulty 5 victory.
local function saving_for_diff5()
	if not (diff5_active() and (ui.unlock:Get() or ACH.mode_diff5_autobuy)) then return false end
	if not gc.known then return true end
	local names=diff5_fallback() and ORDER or hero_order()
	for _,n in ipairs(names) do
		if HEROES[n] and not ACH.has_diff5(n) and (ui.pick_mode:Get()~=7 or ui.heroes:Get(n) or is_unlocked(n)) then
			return true
		end
	end
	return false
end

local function unlock_status(taken)
	if pick.unlock_sent then
		return (PAGES.is_ru and "5+ · жду подтверждения открытия " or "5+ · awaiting unlock confirmation for ")..pick.unlock_sent
	end
	local name=next_unlock(taken)
	if not name then return end
	if not (ui.unlock:Get() or ACH.mode_diff5_autobuy) then
		return (PAGES.is_ru and "5+ · автооткрытие выключено · " or "5+ · auto-unlock disabled · ")..name
	end
	local balance=math.floor(tonumber(gc.cogs) or 0)
	if balance<UNLOCK_COST then
		return string.format(PAGES.is_ru and "5+ · %s · шестерёнки %d/%d · не хватает %d · выберите героя вручную"
			or "5+ · %s · cogs %d/%d · need %d more · pick manually",name,balance,UNLOCK_COST,UNLOCK_COST-balance)
	end
	return (PAGES.is_ru and "5+ · открытие доступно · " or "5+ · unlock available · ")..name
end

local function upgrade_step()
	if not protobuf then return end
	if not account_id() then return end
	if gc.pending then
		if now() - gc.pending_since > 6 then gc.pending = nil end
		return
	end
	if not gc.known then
		if not gc.points then ask_event_points() end
		return
	end
	if event.waiting() then return end
	local d5=diff5_active()
	local name
	if d5 then name=diff5_purchase()
	elseif ui.unlock:Get() then name=next_unlock() end
	if name and gc.cogs >= UNLOCK_COST and now()>=(pick.unlock_retry or 0) then
		local sent=send_gc("CMsgClientToGCDarkCarnivalPurchaseHeroUnlock", {hero_id = HEROES[name].id}, MSG.unlock, MSG.unlock_reply)
		if sent then
			if d5 then pick.unlock_sent=name end
			Log.Write(string.format("[DCAutoplay] Запрошено открытие %s за %d шестерёнок",name,UNLOCK_COST))
		else
			pick.unlock_retry=now()+2
		end
		return
	end
	if ui.buy_points:Get() and gc.level<LEVEL_MAX and gc.cogs>=level_cost(gc.level) and not saving_for_diff5() then
		local n = affordable_levels(gc.level, gc.cogs)
		if n > 0 then
			send_gc("CMsgClientToGCDarkCarnivalPurchaseBlessingLevel", {current_level = gc.level, num_levels = n},
				MSG.buy_level, MSG.buy_level_reply)
			return
		end
	end
	if ui.apply:Get() and not gc.saved and gc.level > 0 then
		local selected=chosen_hero()
		if not selected then return end
		local ids = plan_for(selected, gc.level)
		if #ids > 0 then
			send_gc("CMsgClientToGCDarkCarnivalSaveActivatedBlessings", {blessings = {blessing_ids = ids}}, MSG.save, MSG.save_reply)
		else
			gc.saved = true
		end
	end
end

local function read_points(response)
	if not event.belongs(response) or tonumber(response.event_id) ~= EVENT_ID then return end
	if type(response.completed_actions) ~= "table" then return end
	local season = tonumber(response.active_season_id)
	if season and season<=0 then season=nil end
	local cached=ACH.account_id and ACH.account_id==gc.account and next(ACH.gc_actions)~=nil
	local prior=gc.season or (cached and ACH.gc_season)
	if #response.completed_actions==0 and (gc.known or cached) and not (season and prior and season~=prior) then return end
	if season and season ~= gc.season then gc.season, gc.tokens, gc.inventory = season, nil, nil end
	if gc.points then gc.points.done = true end
	local granted, spent = 0, 0
	gc.level, gc.unlocked = 0, {}
	for _, action in ipairs(response.completed_actions or {}) do
		local id, times = tonumber(action.action_id), tonumber(action.times_completed) or 1
		if id == ACTION_LEVEL then gc.level = times
		elseif id == ACTION_COGS_IN then granted = times
		elseif id == ACTION_COGS_OUT then spent = times
		elseif id and id > ACTION_LEVEL and id < ACTION_LEVEL + 100 and times>0 then gc.unlocked[id] = true end
	end
	gc.cogs = granted - spent
	gc.known = true
	if ACH and ACH.on_gc_event_points then ACH.on_gc_event_points(response) end
	if not gc.tokens then event.request("inventory") end
	Log.Write(string.format("[DCAutoplay] " .. S.status_points, math.floor(gc.level), math.floor(gc.cogs)))
end

local function decode(name, msg)
	if not (protobuf and protobuf.decodeToJSON) then return nil end
	local ok, js = pcall(protobuf.decodeToJSON, name, msg.binary_buffer_recv, msg.size)
	if not (ok and js) then return nil end
	return json_decode(js)
end

function autoplay.OnGCMessage(msg)
	if not (msg and msg.binary_buffer_recv and not msg.binary_buffer_send) then return true end
	local t = tonumber(msg.msg_type)
	if t == MSG.points_reply then
		local r = decode("CMsgDOTAGetEventPointsResponse", msg)
		read_points(r)
	elseif t == 8945 and gc.inventory then
		event.accept_inventory(decode("CMsgClientToGCOverworldGetUserDataResponse", msg))
	elseif t == MSG.buy_level_reply then
		local r = decode("CMsgClientToGCDarkCarnivalPurchaseBlessingLevelResponse", msg)
		if not event.belongs(r) then return true end
		gc.pending, gc.known = nil, false
		gc.points = nil
		ask_event_points()
		if r then Log.Write("[DCAutoplay] buy points: " .. tostring(r.result) .. " level " .. tostring(r.blessing_level)) end
	elseif t == MSG.unlock_reply then
		local r = decode("CMsgClientToGCDarkCarnivalPurchaseHeroUnlockResponse", msg)
		if not event.belongs(r) then return true end
		gc.pending, gc.known = nil, false
		gc.points = nil
		ask_event_points()
		if r then Log.Write("[DCAutoplay] unlock: " .. tostring(r.result)) end
	elseif t == MSG.save_reply then
		local r = decode("CMsgClientToGCDarkCarnivalSaveActivatedBlessingsResponse", msg)
		if not event.belongs(r) then return true end
		gc.pending, gc.saved = nil, true
		if r then Log.Write("[DCAutoplay] save upgrades: " .. tostring(r.result)) end
	end
	return true
end

local function my_slot_index()
	local lp = Players and Players.GetLocal and Players.GetLocal() or nil
	if not lp then return 1, 1 end
	local ok_mp, my_pid = pcall(Player.GetPlayerID, lp)
	if not (ok_mp and type(my_pid) == "number") then return 1, 1 end
	local my_team = Entity.GetTeamNum and Entity.GetTeamNum(lp) or nil
	local pids = {}
	local ok_all, plist = pcall(Players.GetAll)
	if ok_all and type(plist) == "table" then
		for _, p in ipairs(plist) do
			local ok_id, pid = pcall(Player.GetPlayerID, p)
			if ok_id and type(pid) == "number" and pid >= 0 then
				local pteam = Entity.GetTeamNum and Entity.GetTeamNum(p) or nil
				if not my_team or not pteam or pteam == my_team then
					pids[#pids + 1] = pid
				end
			end
		end
	end
	table.sort(pids)
	for i = 1, #pids do
		if pids[i] == my_pid then return i, #pids end
	end
	return 1, math.max(1, #pids)
end

-- Role-aware draft ordering when the user's pool is open (>=4 heroes) and Diff 5+ rotation is off:
-- balances 1 frontline (TANK_AURA) + 1 sustain/auras (SUPPORT_HEAL) + 2 strong DPS using live dc-build-brain WR + Tier S bot bonuses.
local function role_ranked_order(order, picked_names)
	local tanks, supports, aoe_dps, boss_dps = 0, 0, 0, 0
	for _, nm in ipairs(picked_names) do
		local pr = TEAM.hero_primary_role(nm)
		if pr == "TANK_AURA" then tanks = tanks + 1
		elseif pr == "SUPPORT_HEAL" then supports = supports + 1
		elseif pr == "CARRY_AOE" then aoe_dps = aoe_dps + 1
		else boss_dps = boss_dps + 1 end
	end
	local need = "CARRY_AOE"
	if tanks == 0 then
		need = "TANK_AURA"
	elseif supports == 0 then
		need = "SUPPORT_HEAL"
	elseif aoe_dps <= boss_dps then
		need = "CARRY_AOE"
	else
		need = "CARRY_BOSS"
	end

	local wr_delta = {}
	if STATS and STATS.tiers then
		local rows, _, overall = STATS.tiers()
		if type(rows) == "table" then
			local base = (overall and overall.wr) or 0.5
			for _, row in ipairs(rows) do
				if type(row.hero) == "string" and type(row.wr) == "number" then
					local short = row.hero:lower():gsub("^npc_dota_hero_", "")
					wr_delta[short] = math.max(-10, math.min(20, (row.wr - base) * 100))
				end
			end
		end
	end

	local scored = {}
	local n = #order
	for i, name in ipairs(order) do
		local pr = TEAM.hero_primary_role(name)
		local sc = (TEAM.BOT_TIER_BONUS[name] or 0) + (wr_delta[name] or 0) + (1 - i / (n + 1)) * 2.0
		if pr == need then
			sc = sc + 36
		elseif (need == "CARRY_AOE" or need == "CARRY_BOSS") and (pr == "CARRY_AOE" or pr == "CARRY_BOSS") then
			sc = sc + 26
		elseif TEAM.role_score(name, need) >= 80 then
			sc = sc + 16
		end
		scored[#scored + 1] = {name = name, sc = sc, i = i}
	end
	table.sort(scored, function(a, b)
		if a.sc ~= b.sc then return a.sc > b.sc end
		return a.i < b.i
	end)
	local out = {}
	for i = 1, #scored do out[i] = scored[i].name end
	return out, need
end

local function rotated_order(order)
	-- Deterministic-per-match shuffle cached for this hero-select session; avoids repeating last match's hero
	local signature=table.concat(order,",")
	if pick.rot_order and pick.rot_signature==signature then return pick.rot_order end
	pick.rot_signature=signature
	local fresh, last_h = {}, nil
	for _, nm in ipairs(order) do
		if nm == pick.last_picked then last_h = nm else fresh[#fresh + 1] = nm end
	end
	for i = #fresh, 2, -1 do
		local j = math.random(1, i)
		fresh[i], fresh[j] = fresh[j], fresh[i]
	end
	if last_h then fresh[#fresh + 1] = last_h end
	pick.rot_order = fresh
	return fresh
end

local function try_pick()
	if pick.done then return end
	local cur_hid = selected_hero_id()
	if cur_hid > 0 then
		pick.done = true
		remember_selection(HERO_BY_ID[cur_hid])
		pool_status(nil)
		return
	end
	-- Wait briefly if we just triggered an auto-unlock for a Diff 5+ hero so we pick the newly unlocked hero!
	if gc.pending == MSG.unlock_reply and (now() - (gc.pending_since or 0)) < 4.5 then
		return
	end
	if diff5_active() and not gc.known then
		local stalled=gc.points and gc.points.exhausted and now()>=(gc.points.due or 0)
		if stalled then
			pool_status(PAGES.is_ru and "5+ · нет данных о победах, выберите вручную" or "5+ · no progress data, pick manually")
		else
			pool_status(PAGES.is_ru and "5+ · жду данные о победах и доступных героях" or "5+ · waiting for clears and available heroes")
		end
		return
	end
	local waiting=souvenir_wait()
	if waiting then pool_status(waiting);return end
	if event.waiting() then return end
	local order,checked = hero_order()
	-- User-configurable initial pick delay + per-slot party stagger so teammates don't collide on the same hero
	local slot, team_sz = my_slot_index()
	if not pick.current and pick.select_started and pick.select_started > 0 then
		local base_d = (ui.pick_delay and tonumber(ui.pick_delay:Get())) or 0
		local stag_ms = (ui.slot_stagger and tonumber(ui.slot_stagger:Get())) or 600
		local stag_s = (team_sz >= 2 and #order >= 2) and ((slot - 1) * (stag_ms / 1000.0)) or 0
		local wait_s = math.max(0, base_d) + math.max(0, stag_s)
		if wait_s > 0 and now() - pick.select_started < wait_s then return end
	end
	-- wait for the engine to register the previous selection instead of re-firing too early
	local retry_s = math.max(1, (ui.pick_retry and tonumber(ui.pick_retry:Get())) or 4)
	if pick.current and now() - pick.since < retry_s then return end
	if pick.current then
		pick.tried[pick.current] = true
		Log.Write(string.format("[DCAutoplay] Пик %s не подтвердился за %.1f с",pick.current,now()-pick.since))
		-- re-check once before advancing to a different hero
		local re_hid = selected_hero_id()
		if re_hid > 0 then
			pick.done = true
			remember_selection(HERO_BY_ID[re_hid])
			pool_status(nil)
			pick.current = nil
			return
		end
	end
	pick.current = nil
	local mode_idx = (ui.pick_mode and ui.pick_mode:Get()) or 0
	local diff5_rot = diff5_active()
	if (mode_idx==3 or mode_idx==7) and ACH and not ACH.mode_diff5 then
		sync_diff5_from_mode()
	end
	-- If Diff 5+ mode is active, put un-cleared heroes first (append remaining unlocked un-cleared heroes too)
	-- and rank un-cleared heroes by Diff 5 role/WR strength so the bot picks viable heroes first!
	local taken, picked_names = teammate_picked_info()
	if diff5_rot and mode_idx~=7 then
		if not ui.diff5_only:Get() then
			local listed={}
			for _,n in ipairs(order) do listed[n]=true end
			for _,n in ipairs(ORDER) do
				if not listed[n] and not ACH.has_diff5(n) and is_unlocked(n) then order[#order+1]=n end
			end
		end
		if #order>=2 then order=role_ranked_order(order,picked_names) end
	end
	local mode_tag = "list"
	if diff5_rot then
		mode_tag = ui.diff5_only:Get() and "diff5/list" or "diff5"
	elseif mode_idx == 1 and #order >= 2 then
		local need_role
		order, need_role = role_ranked_order(order, picked_names)
		mode_tag = "role:" .. tostring(need_role)
	elseif mode_idx == 2 and #order >= 2 then
		order = rotated_order(order) or order
		mode_tag = "rotate"
	end
	local detail,locked
	order,detail,locked=ranked(order)
	if mode_idx==7 then
		-- The list is a separate tier. Re-ranking the merged list would put
		-- an unchecked support ahead of an available favorite in a public team.
		mode_tag="diff5/list+auto"
		local listed,open={},{}
		for _,n in ipairs(order) do listed[n]=true end
		for _,n in ipairs(ORDER) do
			local h=HEROES[n]
			if h and not listed[n] and not ACH.has_diff5(n) and not taken[h.id] and is_unlocked(n) then
				open[#open+1]=n
			end
		end
		if #open>1 then open=role_ranked_order(open,picked_names) end
		for _,n in ipairs(open) do order[#order+1]=n end
	elseif mode_idx>=4 then mode_tag=({"souvenirs","relics","collection"})[mode_idx-3] or "list" end
	local sig = mode_tag .. "|" .. table.concat(order, ",")
	if pick.last_order ~= sig then
		pick.last_order = sig
		Log.Write(string.format("[DCAutoplay] Порядок пика (slot=%d/%d, mode=%s): %s",
			slot, team_sz, mode_tag, #order > 0 and table.concat(order, ",") or "(пусто)"))
	end
	local strict=diff5_rot or mode_idx>=4
	for pass = 1, (mode_idx==4 or diff5_rot or (strict and gc.known)) and 1 or 2 do
		for index, name in ipairs(order) do
			local hid = HEROES[name] and HEROES[name].id or 0
			local by_ally = (hid > 0 and taken[hid] == true)
			local eligible=not diff5_rot or not ACH.has_diff5(name)
			if eligible and not pick.tried[name] and not by_ally and (pass == 2 or is_unlocked(name)) then
				pool_status(nil)
				if detail and detail[index] then
					local row=detail[index]
					Log.Write(string.format("[DCAutoplay] %s · именные сувениры %d, подходящие реликвии %d",name,row.unique,row.relics))
				end
				pick.current, pick.since = name, now()
				gc.saved = false
				Log.Write(string.format("[DCAutoplay] Авто-пик героя: %s (slot=%d/%d, mode=%s%s)",
					name, slot, team_sz, mode_tag,
					pass == 2 and ", GC-данные неполные" or ""))
				pcall(Engine.ExecuteCommand, "dota_select_hero npc_dota_hero_" .. name)
				return
			end
		end
	end
	if mode_idx==4 then
		if #order>0 then
			pool_status(PAGES.is_ru and "Нет свободных целей · выберите вручную" or "No eligible hero available · pick manually")
		elseif locked==0 then
			pool_status(PAGES.is_ru and "Все именные сувениры собраны" or "All hero-specific souvenirs collected")
		elseif gc.known then
			pool_status(PAGES.is_ru and "Остались только закрытые герои" or "Only locked heroes need souvenirs")
		else
			pool_status(PAGES.is_ru and "Жду данные об открытых героях" or "Waiting for hero unlocks")
		end
	elseif strict then
		if diff5_rot and #order==0 and ((checked or 0)>0 or diff5_fallback()) then
			pool_status(PAGES.is_ru and "5+ · все подходящие герои пройдены" or "5+ · all eligible heroes cleared")
		elseif diff5_rot and #order>0 then
			pool_status(unlock_status(taken) or (PAGES.is_ru and "5+ · нет свободных героев без победы" or "5+ · no available uncleared heroes"))
		elseif #order==0 and mode_idx~=7 then
			pool_status(PAGES.is_ru and "Отметьте героев в списке" or "Check heroes in Hero Priority")
		else
			pool_status(PAGES.is_ru and "Нет доступных героев · выберите вручную" or "No available picks · select manually")
		end
	end
end

scope.collection={rank=collection_order,remember=remember_selection,pick=try_pick,next_unlock=next_unlock,
	order=hero_order,chosen=chosen_hero,fit=fit_for,purchase=diff5_purchase,saving=saving_for_diff5}

local READY_BTN_JS = [[
(function(){
	try {
		var root = $.GetContextPanel();
		if (!root) return;
		var isReadyBlocked = function(p) {
			if (!p || !p.IsValid || !p.IsValid()) return true;
			if (p.visible === false || p.enabled === false) return true;
			if ((p.actuallayoutwidth || 0) <= 20 || (p.actuallayoutheight || 0) <= 14) return true;
			if (p.actualopacity !== undefined && p.actualopacity <= 0.1) return true;
			if (p.BHasClass && (p.BHasClass("Disabled") || p.BHasClass("AlreadyReady") || p.BHasClass("IsReady") || p.BHasClass("Ready") || p.BHasClass("Checked") || p.BHasClass("Hidden"))) return true;
			return false;
		};
		var ids = [
			"ReadyUpButton", "ReadyButton", "LockInButton", "LockInHeroButton",
			"SkipIntoGameButton", "ConfirmPickButton", "HeroPickReadyButton",
			"DarkCarnivalReadyButton", "StrategyReadyButton", "ReadyCheckButton",
			"EnterGameButton", "StartGameButton", "PlayButton"
		];
		for (var i = 0; i < ids.length; i++) {
			var p = root.FindChildTraverse ? root.FindChildTraverse(ids[i]) : null;
			if (p && !isReadyBlocked(p)) {
				$.DispatchEvent("Activated", p, "mouse");
				return;
			}
		}
		// Localized EN/RU fallback inside PreGame / CustomUIRoot (after Russian localization patch)
		var badRe = /(cancel|decline|disconnect|leave|abandon|random|repick|suggest|ban|unlock|upgrade|buy|shop|settings|close|back|exit|chat|отмен|отклон|отключ|выйт|покин|случайн|репик|предлож|бан|открыт|разблок|улучш|куп|лавк|настрой|закры|назад|чат|ожидан|не\s+готов)/i;
		var okExact = /^(ready|ready\s*up|i'?m\s*ready|lock\s*in|confirm|confirm\s*pick|skip|enter\s*game|start\s*game|continue|готов[аы]?|к\s*игре\s*готов[аы]?|подтвердить|подтверди|зафиксировать|пропустить|в\s*игру|начать\s*игру|продолжить)!?$/i;
		var skipSub = {'hudchat':1,'scoreboard':1,'minimap_container':1,'combat_events':1,'HeroGrid':1};
		var found = null;
		var walk = function(p, d) {
			if (!p || found || d > 11 || p.visible === false) return;
			var pid = p.id || '';
			if (skipSub[pid] || skipSub[pid.toLowerCase()]) return;
			if (p.actualopacity !== undefined && p.actualopacity <= 0.1) return;
			var pt = p.paneltype || '';
			if (pt === 'Button' || pt === 'TextButton' || pt === 'ToggleButton') {
				if (!isReadyBlocked(p) && !badRe.test(pid)) {
					var lblText = '';
					var collect = function(q, qd) {
						if (!q || qd > 4 || q.visible === false) return;
						if (q.paneltype === 'Label' && q.text) {
							var tx = String(q.text).trim();
							if (tx) lblText = lblText ? (lblText + ' ' + tx) : tx;
						}
						var cn = q.GetChildCount ? q.GetChildCount() : 0;
						for (var j = 0; j < cn; j++) collect(q.GetChild(j), qd + 1);
					};
					collect(p, 0);
					if (lblText && lblText.length <= 28 && !badRe.test(lblText) && okExact.test(lblText)) {
						var lid = pid.toLowerCase();
						if (lid.indexOf('ready') !== -1 || lid.indexOf('lock') !== -1 || lid.indexOf('confirm') !== -1
							|| lid.indexOf('skip') !== -1 || lid.indexOf('start') !== -1 || lid.indexOf('play') !== -1
							|| (p.actuallayoutwidth || 0) >= 90) {
							found = p;
							return;
						}
					}
				}
			}
			var n = p.GetChildCount ? p.GetChildCount() : 0;
			for (var k = 0; k < n; k++) walk(p.GetChild(k), d + 1);
		};
		walk(root, 0);
		if (found) $.DispatchEvent("Activated", found, "mouse");
	} catch (e) {}
})();
]]

local function send_ready()
	pcall(Engine.ExecuteCommand, "skip_into_game")
	if not (Panorama and Panorama.GetPanelByName and Engine and Engine.RunScript) then return end
	local ok_h, hud = pcall(Panorama.GetPanelByName, "DotaHud", false)
	if ok_h and hud then
		pcall(Engine.RunScript, READY_BTN_JS, hud)
	end
	local ok_c, cur = pcall(Panorama.GetPanelByName, "CustomUIRoot", false)
	if ok_c and cur and cur ~= hud then
		pcall(Engine.RunScript, READY_BTN_JS, cur)
	end
end

-- Record a local result even with all reporting turned off. Require the
-- exact running match and a real victory, never a cleared intermediate act.
local function local_result(t,ending)
	if not post.match_id or not post.saw_in_progress then return end
	if not ending then
		if post.diff5_hero or not (STATS and STATS.read_difficulty) then return end
		local d=tonumber(STATS.read_difficulty()) or 0
		if d<5 or d>6 or not STATS._diff_from_hud then return end
		local hero=Heroes.GetLocal()
		if not (hero and Entity.IsEntity(hero)) then return end
		local name=(NPC.GetUnitName(hero) or ""):gsub("^npc_dota_hero_","")
		if HEROES[name] then post.diff5_hero=name end
		return
	end
	if (not post.diff5_hero and not shared.finish_build and not shared.finish_run) or post.result_done or (post.result_next and t and t<post.result_next) then return end
	post.result_next=t and t+1 or nil
	local ok,raw=pcall(GameRules.GetLobbyObjectJson)
	if not (ok and raw) then return end
	local outcome,mid=ACH.parse_lobby_outcome(raw)
	if not outcome or mid=="" or mid~=tostring(post.match_id) then return end
	post.result_done=true
	if shared.finish_build then shared.finish_build(mid,outcome) end
	if shared.finish_run then shared.finish_run(mid,outcome) end
	if outcome=="win" and post.diff5_hero then ACH.mark_diff5(post.diff5_hero) end
end

local function reset_post()
	post.diff5_hero,post.result_done,post.result_next=nil,nil,nil
	post.in_progress_since = nil
	post.saw_in_progress = false
	post.saw_zero_end_time = false
	post.end_seen_at = nil
	post.next_dc = 0
	post.tries = 0
end

local function in_mode()
	return Engine.GetLevelNameShort() == "camp"
end

local was_selecting = false
local manual = false

function autoplay.OnFrame()
	local t = now()
	if (gc.points and not gc.points.done and not gc.points.exhausted) or (gc.inventory and not gc.inventory.done and not gc.inventory.exhausted) then
		event.poll()
	end
	if not manual and t < (post.frame_next or 0) then return end
	if in_mode() and stats_enabled() and STATS and STATS.load_hero and t >= (gc.stats_next or 0) then
		gc.stats_next = t + 5.0
		STATS.load_index()
		local lh = Heroes and Heroes.GetLocal and Heroes.GetLocal() or nil
		if not lh then
			local ch = chosen_hero()
			if ch then STATS.load_hero("npc_dota_hero_" .. ch) end
		end
	end
	if manual then
		upgrade_step()
		if gc.saved and not gc.pending then manual = false end
	end
	if not in_mode() then
		was_selecting = false
		reset_post()
		post.match_id = nil
		post.frame_next = t + 0.5
		return
	end
	local ok_ig, in_game = pcall(Engine.IsInGame)
	in_game = (ok_ig and in_game == true)
	local ok_st, state = pcall(GameRules.GetGameState)
	state = ok_st and state or 0
	post.frame_next = t + ((state == STATE_GAME_IN_PROGRESS) and 0.45 or 0.15)

	if in_game then
		local ok_mid, mid = false, 0
		if GameRules.GetMatchID then ok_mid, mid = pcall(GameRules.GetMatchID) end
		if ok_mid and mid and mid ~= 0 and post.match_id ~= mid then
			post.match_id = mid
			reset_post()
		end
		local ok_et, end_t = false, 0
		if GameRules.GetGameEndTime then ok_et, end_t = pcall(GameRules.GetGameEndTime) end
		end_t = (ok_et and type(end_t) == "number") and end_t or 0

		if state == STATE_GAME_IN_PROGRESS then
			if not post.saw_in_progress then
				post.saw_in_progress = true
				post.in_progress_since = t
			end
			if end_t <= 0 then
				post.saw_zero_end_time = true
			end
			local_result(t,false)
		elseif state==STATE_POST_GAME or (end_t>0 and post.saw_zero_end_time) then
			local_result(t,true)
		end

		-- Fast post-game disconnect (ONLY after real GAME_IN_PROGRESS >= 15s and true POST_GAME transition!
		-- Never checks GetServerGameState() [can be SIGNONSTATE_FULL=6] or hidden opacity:0 HUD containers.)
		if not post.dc_w then post.dc_w = PAGES.find(PAGES.autoplay, "Auto-Leave", "Auto Disconnect End") end

		local want_dc = post.dc_w and post.dc_w:Get() and routines.play_switch and routines.play_switch:Get()
		if want_dc and post.saw_in_progress and post.in_progress_since and (t - post.in_progress_since >= 15) then
			local by_state = (state == STATE_POST_GAME)
			local by_end_t = (post.saw_zero_end_time and end_t > 1
				and state ~= STATE_GAME_IN_PROGRESS
				and state ~= STATE_HERO_SELECTION
				and state ~= STATE_STRATEGY)
			if by_state or by_end_t then
				post.end_seen_at = post.end_seen_at or t
				if not post.del_w then post.del_w = (shared and shared.auto_dc_delay_w) or PAGES.find(PAGES.autoplay, "Auto-Leave", "End Disconnect Delay") end
				local delay = (post.del_w and post.del_w:Get()) or 3
				if t - post.end_seen_at >= delay and t >= (post.next_dc or 0) and post.tries < 3 then
					post.next_dc = t + 3.0
					post.tries = post.tries + 1
					-- Continue may tear down HUD panels synchronously inside RunScript.
					routines.leaving_at=os.clock()
					-- Attempt 1: prefer pressing native Continue button so DotaDashboard opens DOTAPostGameDarkCarnival
					-- (allowing exact official PostGame stats parsing); fallback to raw disconnect on attempt 2+ or if unavailable.
					local clicked_continue = false
					if post.tries == 1 and Panorama and Panorama.GetPanelByName and Engine and Engine.RunScript then
						local hud = Panorama.GetPanelByName("DotaHud", false)
						if hud and hud:IsValid() and hud:IsVisible() then
							local btn = hud:FindChildTraverse("DarkCarnivalContinueButton") or hud:FindChildTraverse("ContinueButton")
							if btn and btn:IsValid() and btn:IsVisible() then
								local ok_c, r_c = pcall(Engine.RunScript, "try { $.DispatchEvent('Activated', $.GetContextPanel(), 'mouse'); } catch (e) {}", btn)
								if ok_c and r_c ~= false then clicked_continue = true end
							end
						end
					end
					if clicked_continue then
						Log.Write(string.format("[DCAutoplay] Матч завершён (state=%s, end_t=%.1f, why=%s) — нажата кнопка Продолжить (попытка %d/3).",
							tostring(state), end_t, by_state and "POST_GAME" or "end_time", math.floor(post.tries)))
					else
						Log.Write(string.format("[DCAutoplay] Матч завершён (state=%s, end_t=%.1f, why=%s) — быстрый disconnect (попытка %d/3).",
							tostring(state), end_t, by_state and "POST_GAME" or "end_time", math.floor(post.tries)))
						pcall(Engine.ExecuteCommand, "disconnect")
					end
				end
				return
			else
				post.end_seen_at = nil
			end
		else
			post.end_seen_at = nil
		end
	else
		reset_post()
	end

	-- Hero select, upgrades & Ready Up
	if not routines.play_switch or not routines.play_switch:Get() then was_selecting = false; return end
	local selecting = state == STATE_HERO_SELECTION or state == STATE_STRATEGY
	if selecting and not was_selecting then
		pool_status(nil)
		pick.last_order,pick.check_at,pick.unlock_sent,pick.unlock_retry=nil,nil,nil,nil
		gc.known, gc.saved, gc.pending = false, false, nil
		gc.inventory, gc.tokens = nil, nil
		ask_event_points()
		if ui.auto_pick:Get() and ui.pick_mode:Get()==4 then ACH.request_gc_sync(false) end
		pick.tried, pick.current, pick.since, pick.select_started, pick.done, pick.ready_sent, pick.ready_at, pick.ready_tries, pick.rot_order = {}, nil, 0, t, false, false, 0, 0, nil
		pick.last_state = state
	elseif selecting and pick.last_state ~= state then
		-- Transition HERO_SELECTION -> STRATEGY: allow immediate Ready Up click again on the Strategy screen!
		pick.last_state = state
		pick.ready_sent, pick.ready_at, pick.ready_tries = false, 0, 0
	end
	was_selecting = selecting
	if not selecting or not ui.auto_pick:Get() then pool_status(nil) end
	if not selecting then return end
	if ui.auto_pick:Get() and not pick.done and state==STATE_STRATEGY then
		local name=HERO_BY_ID[selected_hero_id()]
		if name then
			remember_selection(name)
			pick.done=true
			pool_status(nil)
		end
	end

	if ui.apply:Get() or ui.buy_points:Get() or ui.unlock:Get() or (ACH and ACH.diff5_mode and ACH.diff5_mode() and ACH.mode_diff5_autobuy) then
		upgrade_step()
	end
	if state == STATE_HERO_SELECTION and ui.auto_pick:Get() and (gc.known or t - gc.asked_at > 4)
		and (not pick.check_at or t>=pick.check_at or t<pick.check_at-0.18) then
		pick.check_at=t+0.12
		try_pick()
	end
	if ui.ready:Get() and selected_hero_id() > 0 then
		local upgrades_busy = protobuf ~= nil and ((ui.apply:Get() and not gc.saved and gc.level > 0 and t - gc.asked_at < 12) or gc.pending ~= nil)
		if not upgrades_busy then
			if not pick.ready_sent then
				pick.ready_sent = true
				pick.ready_at = t
				pick.ready_tries = 1
				Log.Write("[DCAutoplay] Герой выбран — жмём Ready Up (skip_into_game + UI).")
				send_ready()
			elseif (pick.ready_tries or 0) < 8 and t - (pick.ready_at or 0) >= 3.0 then
				pick.ready_at = t
				pick.ready_tries = (pick.ready_tries or 0) + 1
				send_ready()
			end
		end
	end
end

function autoplay.OnGameEnd()
	local_result(nil,true)
	reset_post()
	gc.known, gc.points, gc.inventory, gc.tokens = false, nil, nil, nil
	gc.pending, gc.season, gc.saved = nil, nil, false
	post.match_id = nil
	post.frame_next = nil
	was_selecting = false
end

ui.apply_now:SetCallback(function()
	gc.known, gc.saved, gc.pending = false, false, nil
	manual = true
	ask_event_points()
end)

return autoplay
end
