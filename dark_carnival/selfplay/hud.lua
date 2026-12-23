return function(scope)
local Config = scope.Config
local run, shared, now, plates = scope.run, scope.shared, scope.now, scope.plates
local log, fight, SHOPKEEPER, PLATE = scope.log, scope.fight, scope.SHOPKEEPER, scope.PLATE
local ACH, ui, selfplay, net = scope.ACH, scope.ui, scope.selfplay, scope.net
local ext, in_mode = scope.ext, scope.in_mode

--#region Hud and events
local hud_cache = {}
local hud_misses = {}
function run.clear_hud_cache()
	hud_cache = {}
	hud_misses = {}
end
local function hud_panel(id)
	local p = hud_cache[id]
	if p and p:IsValid() then return p end
	local t = os.clock()
	if not p and t < (hud_misses[id] or 0) then return nil end
	local root = Panorama.GetPanelByName("DotaHud", false)
	p = root and root:FindChildTraverse(id)
	hud_cache[id] = p
	hud_misses[id] = not p and t + 0.08 or nil
	return p
end

-- objective type -> done, straight from the stage list classes
-- Panorama can keep a valid but stale Airlock panel after the next wave starts.
local function has_hostiles(hero, radius)
	for _,u in ipairs(fight.enemies(hero,Entity.GetAbsOrigin(hero),radius)) do
		local name=u.name or ""
		if not u.attack_only and not u.prio_destroy and u.visible~=false and not name:find("crate",1,true)
			and not name:find("vase",1,true) and not name:find("chest",1,true) and not name:find("dummy",1,true) then
			return true
		end
	end
	return false
end

function ext.live_wave_over_airlock(raw,left,t)
	if not raw then
		run.al_clock,run.al_suspect,run.al_wave=nil,nil,nil
		return false
	end
	local prev=run.al_clock
	if left then
		run.al_clock=left
		if prev and prev<=8 and left>=40 and left<=180 and run.airlock_at and t-run.airlock_at>=8 then
			run.al_suspect=t+15
			run.clear_hud_cache()
			run._obj_hud_next=0
		end
	end
	if run.al_wave then
		if t<run.al_wave then return true end
		run.al_wave,run.al_suspect=nil,nil
	end
	if not run.al_suspect then return false end
	if t>run.al_suspect then run.al_suspect=nil return false end
	local hero=Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) or not has_hostiles(hero,850) then return false end
	run.al_wave,run.al_suspect=t+(left or 120)+3,nil
	run.chest_stick,run.dialog,shared.shop_entindex=nil,nil,nil
	log("airlock: timer restarted with enemies nearby, resuming combat")
	return true
end

-- Revalidate on download completion and again immediately before reloading.
local function waiting_for_team(hero)
	local pos=Entity.GetAbsOrigin(hero)
	for _,ally in pairs(Heroes.GetAll() or {}) do
		if ally~=hero and Entity.IsEntity(ally) and Entity.IsAlive(ally) and not Entity.IsDormant(ally)
			and Entity.GetTeamNum(ally)==Entity.GetTeamNum(hero) and not NPC.IsIllusion(ally)
			and not (scope.optional.isDouble and scope.optional.isDouble(ally))
			and not NPC.HasModifier(ally,PLATE) and (Entity.GetAbsOrigin(ally)-pos):Length2D()>300 then
			return true
		end
	end
end

function shared.backstage_update_window(check_only)
	local t=now()
	if not run.in_airlock or not shared.in_airlock or not run.airlock_at or t-run.airlock_at<2
		or run.al_suspect or run.al_wave or not in_mode()
		or not run.al_read_at or t<run.al_read_at or t-run.al_read_at>0.75 then return nil end
	local o=run.objectives or {}
	if o.StandOnPressurePlate==nil or o.Survive~=nil or o.DefeatBoss~=nil then return nil end
	local left=scope.phase_left()
	if not left or left<20 or left>180 or not run.al_clock or left>run.al_clock+2 then return nil end
	local hero=Heroes.GetLocal()
	local panel,root=hud_panel("DarkCarnivalGameHUD"),hud_panel("CustomUIRoot")
	if not panel or not panel:HasClass("Airlock") or not root
		or not hero or not Entity.IsAlive(hero) or NPC.IsChannellingAbility(hero)
		or has_hostiles(hero,900) then return nil end
	local on_plate=NPC.HasModifier(hero,PLATE)
	if on_plate or o.StandOnPressurePlate then
		if not on_plate or not o.StandOnPressurePlate or left<35 or not waiting_for_team(hero) then return nil end
	end
	if not check_only and (run.dialog or run.interaction or (run.task=="pickup" and run.pickup_watch) or shared.shop_entindex or root:HasClass("ShopIsOpen")
		or o.GoShopping==false or o.OpenEliteChest==false or o.TalkToEventNPC==false) then return nil end
	return run.airlock_at
end

-- Encounter 46 continues encounter 20 in the same arena. Its first HUD
-- poll can still contain the completed objective of the previous form.
local function stage_clear()
	local room=run.encounter
	if room=="combat_16_cogliacci_transformed" or room=="combat_15_aghanim" then
		shared.final_boss_killed,shared.match_final_clear=true,true
	end
end

-- Only a recent cast by this hero near the actual landing can explain a
-- long jump. A new stage or an airlock always wins over a pending Blink.
function shared.note_blink(hero,pos)
	if not hero or not pos or hero~=Heroes.GetLocal() then return end
	run.blink={hero=hero,x=pos.x,y=pos.y,room=run.encounter or "",at=now()}
end

local function read_hud()
	local was_airlock = run.in_airlock
	local game_hud = hud_panel("DarkCarnivalGameHUD")
	local raw = game_hud ~= nil and game_hud:HasClass("Airlock")
	run.al_read_at=now()
	local wave=ext.live_wave_over_airlock(raw,raw and scope.phase_left(),run.al_read_at)
	run.in_airlock = raw and not wave
	shared.in_airlock = run.in_airlock
	if run.in_airlock and not was_airlock then
		local hero = Heroes.GetLocal()
		shared.dodge_until = 0
		run.talked, run.visits, run.talk_retries, run.shop_finishes, run.shop_timeout_at = {}, {}, {}, {}, {}
		run.shop_premature = 0
		run.talk_watch, run.airlock_at, run.backstage_since, run.plate_direct_until = nil, now(), nil, nil
		run.airlock_clock_seen, run.airlock_open_at = nil, nil
		run.talk_direct_until, run.shop_closed, run.walk_direct = nil, nil, nil
		run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.barrier_walk_since, run.in_vestibule, run.exit_commit_until = nil, nil, nil, nil, nil, nil
		run.plate_unmet_since, run.shop_click_at = nil, nil
		run.wall_cells, run.path, run.last_move = nil, nil, nil
		run.plate_try, run.plate_spot, run.plate_arrived, run.plate_spot_advance = 0, nil, nil, nil
		run.backstage_open, run.ten_left, run.timed_stage = false, nil, nil
		run.stage_teleported = false
		-- Drop stage exit markers, cached arch & temporary door walls so we never stick to the entrance curtain
		run.airlock, run.arrow, run.exit_cache, run.exit_last = nil, nil, nil, nil
		run.last_exit_goal, run.to_exit_lock, run.exit_route, run.exit_push, run.exit_push_ban = nil, nil, nil, nil, nil
		run.opt_open_since, run.finale_commit_until = nil, nil
		run.wall_cells, run.wall_version = nil, (run.wall_version or 0) + 1
		run.path, run.progress, run.spot, run.last_move = nil, nil, nil, nil
		run.bad_airlocks, run.entry_airlocks = {}, {}
		run.bad_airlock_npcs, run.cur_airlock_seen, run.approach_watch, run.explore_pt, run.explore_prev = {}, {npcs = {}, als = {}}, nil, nil, nil
		run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = 0, nil, nil, 0
		run.plate_lock_until = nil
		run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache, run.walk_detour, run.walk_osc = nil, 0, nil, nil, nil, nil
		run.opened_chests, run.chest_watch, run.chest_loot_until = {}, nil, nil
		plates.reset_drops()
		run.chest_site,run.chest_detour,run.chest_opened,run.next_pickup_scan=nil,nil,nil,0
		run.airlock_entry = hero and Entity.GetAbsOrigin(hero) or nil
		run.last_al_pos = run.airlock_entry
		if run.airlock_entry and plates.mark_entry_airlock then
			plates.mark_entry_airlock(run.airlock_entry)
		end
		Config.WriteString("dc_shared", "shop_done", "")
	elseif run.in_airlock and was_airlock then
		local hero = Heroes.GetLocal()
		if hero then
			local hpos = Entity.GetAbsOrigin(hero)
			-- Detect direct jump between two backstages (>1400u teleport without Airlock class toggling off)
			if run.last_al_pos and (hpos - run.last_al_pos):Length2D() > 1400 then
				if plates.retire_airlock then plates.retire_airlock() end
				run.airlock_entry = hpos
				run.bad_airlocks, run.entry_airlocks, run.bad_airlock_npcs = {}, {}, {}
				run.cur_airlock_seen, run.approach_watch, run.explore_pt, run.explore_prev = {npcs = {}, als = {}}, nil, nil, nil
				run.airlock_clock_seen, run.airlock_open_at, run.shop_timeout_at = nil, nil, {}
		run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = 0, nil, nil, 0
				run.plate_spot, run.plate_arrived, run.plate_spot_advance, run.path = nil, nil, nil, nil
			run.nav_stick = nil
				run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache, run.walk_detour, run.walk_osc = nil, 0, nil, nil, nil, nil
				if plates.mark_entry_airlock then plates.mark_entry_airlock(hpos) end
			end
			run.last_al_pos = hpos
			if plates.track_airlock_entities then plates.track_airlock_entities(hero) end
		end
	elseif was_airlock and not run.in_airlock then
		-- Leaving backstage for the next stage: retire its NPCs/arch and clear all stage-exit state
		run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.barrier_walk_since, run.in_vestibule, run.exit_commit_until = nil, nil, nil, nil, nil, nil
		run.airlock_clock_seen, run.airlock_open_at, run.shop_timeout_at = nil, nil, nil
		run.opt_open_since, run.finale_commit_until = nil, nil
		run.plate_unmet_since, run.shop_click_at = nil, nil
		run.wall_cells, run.path, run.last_move, run.channel_wait = nil, nil, nil, nil
		if plates.retire_airlock then plates.retire_airlock() end
		local lh = Heroes.GetLocal()
		run.breakout,run.phase_retry_at,run.boss_stop_at,run.body_trapped_until,run.body_trapped_pos=nil,nil,nil,nil,nil
		run.stage_start_at = now()
		run.orbit_commit_until = nil
		run.stage_start_pos = lh and Entity.GetAbsOrigin(lh) or run.last_al_pos
		run.stage_teleported = false
		run.backstage_open, run.backstage_event, run.ten_left, run.backstage_since, run.timed_stage = false, false, nil, nil, nil
		run.had_boss_obj, run.had_survive_obj, run.boss_killed, run.boss_killed_at = false, false, false, nil
		shared.boss_killed = nil
		shared.final_boss_killed = nil
		run.last_boss_pos, run.boss_center_pt = nil, nil
		run.front_boss, run.front_until = nil, nil
		run.opened_chests, run.chest_watch, run.chest_loot_until = {}, nil, nil
		plates.reset_drops()
		run.airlock, run.arrow, run.exit_cache, run.exit_last = nil, nil, nil, nil
		run.last_exit_goal, run.to_exit_lock, run.exit_route, run.exit_push, run.exit_push_ban = nil, nil, nil, nil, nil
		run.hold, run.hold_override, run.safe = nil, nil, nil
		run.plate_try, run.plate_spot, run.plate_arrived, run.plate_spot_advance, run.plate_direct_until, run.plate_lock_until = 0, nil, nil, nil, nil, nil
		run.wall_cells, run.wall_version = nil, (run.wall_version or 0) + 1
		run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.walk_detour, run.walk_direct = nil, 0, nil, nil, nil
		run.ent_cache = nil
		run.path, run.progress, run.spot, run.last_move = nil, nil, nil, nil
		run.airlock_entry, run.entry_airlocks, run.bad_airlocks = nil, {}, {}
		run.bad_airlock_npcs, run.cur_airlock_seen, run.approach_watch, run.explore_pt, run.explore_prev, run.last_al_pos = {}, {npcs = {}, als = {}}, nil, nil, nil, nil
		run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = 0, nil, nil, 0
		run.plate_avoid, run.plate_entered_at, run.plate_overlap_since = nil, nil, nil
		run.escort_vip, run.escort_since, run.escort_rocks, run.escort_watch, run.escort_roam, run.escort_waiting = nil, nil, nil, nil, nil, nil
		run.hurt_by, run.opt_yield_until,run.hit_at,run.pressure,run.heavy_melee = nil,nil,nil,nil,nil
		shared.static_watch,shared.static_hits,run._unit_stat_c,run.hit_cleanup=nil,nil,nil,nil
		if run.side_reset then run.side_reset() end
		if run.sready_reset then run.sready_reset(run.encounter or "") end
		if plates.get_scene_lists then plates.get_scene_lists(true) end
	end
	local prev_enc = run.encounter or ""
	local t_hud = os.clock()
	if run.blink and (run.al_read_at<run.blink.at or run.al_read_at-run.blink.at>1.2
		or run.in_airlock or was_airlock or run.blink.hero~=Heroes.GetLocal()) then run.blink=nil end
	local lh_tp=Heroes.GetLocal()
	local hp_tp=lh_tp and Entity.IsAlive(lh_tp) and Entity.GetAbsOrigin(lh_tp)
	local jumped=hp_tp and run.last_hero_pos and (hp_tp-run.last_hero_pos):Length2D()>950
	local need_hud_poll = jumped or (run.in_airlock ~= was_airlock) or (t_hud >= (run._obj_hud_next or 0))
	if need_hud_poll then
		run.encounter = ""
		shared.next_boss_stage=nil
		for _, class in ipairs(game_hud and game_hud:GetClassList() or {}) do
			if class:find("^next_combat_") or class:find("^upcoming_combat_") then shared.next_boss_stage=class end
			if class:find("^combat_") or class:find("^bonus_") or class:find("^sideshow_") or class:find("^minigame_") then
				run.encounter = class
				if class=="combat_16_cogliacci_transformed" then break end
			end
		end
		shared.run_stage = run.encounter
		shared.encounter = run.encounter
	end
	-- Also detect instant room-to-room teleports (>950u jump, e.g. entering a minigame or boss arena)
	-- so stale backstage pads/props/paths behind walls are purged immediately!
	if hp_tp then
		if jumped then
			local b=run.blink
			run.blink=nil
			local landed=b and run.encounter==b.room
				and (hp_tp.x-b.x)^2+(hp_tp.y-b.y)^2<=160^2
			if landed then
				-- The path starts behind us, but the stage and its objectives are unchanged.
				run.path,run.progress,run.walk_detour,run.walk_direct=nil,nil,nil,nil
			elseif not run.in_airlock then
				local prev_pos = Vector(run.last_hero_pos.x, run.last_hero_pos.y, run.last_hero_pos.z or 0)
				run.prev_room_pos = prev_pos
				if plates.retire_airlock then plates.retire_airlock(prev_pos) end
				run.stage_start_pos = hp_tp
				run.stage_start_at = now()
				run.stage_teleported = true
				run.plate_spot, run.plate_arrived, run.plate_avoid, run.plate_lock_until = nil, nil, nil, nil
				run.airlock, run.path, run.progress, run.walk_detour, run.walk_direct = nil, nil, nil, nil, nil
				run.last_exit_goal, run.to_exit_lock, run.exit_route, run.exit_push, run.exit_push_ban = nil, nil, nil, nil, nil
				run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache = nil, 0, nil, nil
				run.boss_center_pt, run.pickup_watch, run.pickup_meta = nil, nil, nil
				if run.side_reset then run.side_reset() end
				if run.sready_reset then run.sready_reset(run.encounter or "") end
				if plates.get_scene_lists then plates.get_scene_lists(true) end
			end
		end
		run.last_hero_pos = hp_tp
	end
	if run.encounter ~= prev_enc then
		run.blink=nil
		if run.encounter ~= "" and run.outpost_room~=run.encounter then
			run.outpost_room=run.encounter
			run.outposts_cleared,run.obj_done=nil,nil
		end
		if run.encounter ~= "" then
			shared.final_boss_killed = nil
			local prior=run.last_combat_room or prev_enc
			run.last_combat_room=run.encounter
			run.cog_wait_objective=run.encounter=="combat_16_cogliacci_transformed"
				and (prior=="combat_15_cogliacci" or run.cog_wait_objective) or nil
			if prior~=run.encounter and (run.encounter=="combat_16_cogliacci_transformed"
				or run.encounter=="combat_15_cogliacci" or run.encounter=="combat_15_aghanim") then
				shared.match_final_clear,shared.boss_killed=nil,nil
				run.had_boss_obj,run.had_survive_obj=false,false
				run.boss_dps_t,run.cog_chase,run.final_transition=nil,nil,nil
				run.focus,run.swing,run.last_move,run.redirect_move=nil,nil,nil,nil
				run._boss_st,run._boss_aoe,run._unit_stat_c=nil,nil,nil
				if scope.spot then scope.spot._any_boss,scope.spot.boss,scope.spot.boss_next=nil,nil,0 end
			end
			if prev_enc ~= "" or (prior~="" and prior~=run.encounter) then
				run.exit_cache,run.exit_last,run.arrow,run.backstage_since = nil,nil,nil,nil
				run.in_vestibule,run.finale_commit_until,run.backstage_event = nil,nil,nil
				run.backstage_open,run.boss_killed,run.boss_killed_at = false,false,nil
				run.hold,run.hold_override,run.exit_commit_until=nil,nil,nil
			end
		end
		run.plate_avoid, run.plate_entered_at, run.plate_overlap_since, run.plate_lock_until = nil, nil, nil, nil
		run.last_exit_goal, run.to_exit_lock, run.exit_route, run.exit_push, run.exit_push_ban = nil, nil, nil, nil, nil
		run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache = nil, 0, nil, nil
		run.boss_center_pt, run.last_boss_pos, run.pickup_watch, run.brawl_state, run.brawl_done, run.last_ping = nil, nil, nil, nil, false, nil
		local entering_bonus = run.encounter:find("^bonus_") or run.encounter:find("^sideshow_") or run.encounter:find("^minigame_")
		local leaving_bonus = prev_enc:find("^bonus_") or prev_enc:find("^sideshow_") or prev_enc:find("^minigame_")
		if (entering_bonus or leaving_bonus) and run.side_reset then
			run.side_reset()
		end
		if entering_bonus then
			if plates.retire_airlock and run.prev_room_pos then plates.retire_airlock(run.prev_room_pos) end
			if run.sready_reset then run.sready_reset(run.encounter) end
			if plates.clear_nav_cache then plates.clear_nav_cache() elseif plates.get_scene_lists then plates.get_scene_lists(true) end
			local lh_b = Heroes.GetLocal()
			if lh_b then run.stage_start_pos = Entity.GetAbsOrigin(lh_b) end
			run.stage_start_at = now()
			log("encounter bonus enter", run.encounter)
		end
	end
	-- Keep fight.brawl OFF during Big Top Brawl pre-start (while standing on the 4 corner start buttons!)
	-- and OFF once the round ends (run.brawl_done / run.backstage_open).
	fight.brawl = run.encounter == "bonus_player_battle" and not run.brawl_done
		and (run.brawl_state ~= nil and run.brawl_state.started == true and not run.brawl_state.done)
		and not run.backstage_open
	if need_hud_poll or run.encounter ~= prev_enc then
		run._obj_hud_next = t_hud + 0.25
		local list = hud_panel("StageObjectiveList")
		local out = {}
		if list and list:IsVisible() then
			for i = 0, list:GetChildCount() - 1 do
				local entry = list:GetChild(i)
				if entry and entry:IsVisible() then
					for _, class in ipairs(entry:GetClassList() or {}) do
						local kind = class:match("^DarkCarnival_StageObjective_(%w+)$")
						if kind then
							-- Multiple rows of the same kind (e.g. 2 event NPCs in one airlock):
							-- only Complete when ALL visible entries of that kind are complete.
							-- NOTE: explicit if/else (never Lua `and done or ...`, which turns `false` into `nil`!).
							local done = entry:HasClass("Complete")
							if out[kind] == nil then
								out[kind] = done
							else
								out[kind] = out[kind] and done
							end
						end
					end
				end
			end
		end
		-- Panorama occasionally hides just the Survive row for one poll.
		-- GetBackstage can already be visible a minute before the gate opens.
		if prev_enc==run.encounter and run.objectives and run.objectives.Survive==false and out.Survive==nil and out.DefeatBoss==nil
			and not run.backstage_event and not run.in_airlock then
			local gm=run.gamemode
			local left=gm and Entities.Contains(gm) and Entity.GetField(gm,"m_nPhaseTimeLeft")
			if type(left)=="number" and left>3 then out.Survive=false end
		end
		if wave then
			out.GoShopping,out.OpenEliteChest,out.StandOnPressurePlate,out.TalkToEventNPC=nil,nil,nil,nil
			if out.DefeatBoss==nil and out.Survive==nil then out.Survive=false end
		end
		-- Objective completion can come from an ally while we are still walking
		-- to the chest, or already looking at the shop.
		if run.in_airlock and out.OpenEliteChest==true and not run.chest_opened then
			run.chest_opened,run.chest_loot_until,run.next_pickup_scan=now(),now()+18,0
		end
		-- A completed row in form one means transformation. Only an
		-- explicit exit signal can open the backstage path at this point.
		local room=run.encounter~="" and run.encounter or run.last_combat_room
		if room=="combat_15_cogliacci" and not run.backstage_event and not run.in_airlock
			and not run.arrow and (out.DefeatBoss==true or (run.had_boss_obj and out.GetBackstage==false)) then
			out.DefeatBoss=false
		end
		if run.cog_wait_objective and room=="combat_16_cogliacci_transformed" then
			if (out.DefeatBoss==false and run.encounter==room) or run.backstage_event or run.in_airlock then
				run.cog_wait_objective=nil
			else
				out.DefeatBoss=false
			end
		end
		run.objectives = out
	end
	local out = run.objectives or {}
	if out.Survive ~= nil or out.DefeatBoss ~= nil then run.timed_stage = true end
	if out.DefeatBoss == false then
		run.had_boss_obj = true
		if run.encounter=="combat_16_cogliacci_transformed" and not run.backstage_event then
			shared.boss_killed,shared.final_boss_killed,shared.match_final_clear=nil,nil,nil
		end
	end
	if out.Survive == false then run.had_survive_obj = true end
	if out.DefeatBoss == true then
		if not run.boss_killed then run.boss_killed_at = now() end
		run.boss_killed = true
		shared.boss_killed = true
		stage_clear()
		run.backstage_open = true
	elseif run.had_boss_obj and out.DefeatBoss == nil and out.Survive == nil and out.GetBackstage == false then
		-- Boss objective row was replaced by GetBackstage after boss kill: gate is OPEN!
		run.boss_killed = true
		run.backstage_open = true
	elseif run.had_survive_obj and out.Survive == nil and out.DefeatBoss == nil and out.GetBackstage == false then
		run.backstage_open = true
	end
	-- Guard against a stale/false backstage_open carried into an active Survive or DefeatBoss round.
	-- NEVER clear it once ui_notification=2 / airlock arrow fired in THIS round or DefeatBoss turned true/nil.
	if out.Survive == false and out.DefeatBoss == nil and run.backstage_open and not run.backstage_event and not run.arrow then
		local gm = run.gamemode
		local tl = (gm and Entities.Contains(gm)) and Entity.GetField(gm, "m_nPhaseTimeLeft") or nil
		if type(tl) == "number" and tl > 3 then
			run.backstage_open = false
		end
	end
	if out.DefeatBoss == false and (run.backstage_open or run.boss_killed) and not run.backstage_event and not run.arrow then
		run.backstage_open, run.boss_killed, run.backstage_since = false, false, nil
	end
end

-- The way backstage is open: always on stages without a clock (once HUD objectives load),
-- on timed ones once the clock runs out (ui_notification=2 / Survive Complete), the boss drops
-- (DefeatBoss Complete / replaced by GetBackstage / run.boss_killed), or the server shows the airlock arrow.
-- Note: GetBackstage==false can be displayed from the very start of a timed round while the gate is SHUT!
local function backstage_open()
	if run.backstage_event then return true end
	if run.objectives.Survive == false or run.objectives.DefeatBoss == false then return false end
	if run.objectives.GetBackstage == true then return true end
	if run.backstage_open or run.boss_killed or run.objectives.Survive == true or run.objectives.DefeatBoss == true then return true end
	if run.arrow then return true end
	if run.objectives.StandOnPressurePlate == false then return false end
	local enc = (run.encounter or ""):lower()
	local is_bonus = enc:find("^bonus_") ~= nil or enc:find("^sideshow_") ~= nil or enc:find("^minigame_") ~= nil
	if is_bonus then
		if run.objectives.GetBackstage == false and (now() - (run.stage_start_at or 0)) >= 4.0 then
			return true
		end
		return false
	end
	if run.timed_stage then return false end
	-- An optional objective alone never proves that the curtain opened.
	return run.objectives.GetBackstage == false
end

-- outstanding objective of this type (present and not complete)
local function wants(kind)
	return run.objectives[kind] == false
end

-- Both Panorama and the response event can report closure first.
function ext.shop_working(ent)
	local a=shared.shop_work
	if not a or a.done or (ent and a.ent and a.ent~=-1 and a.ent~=ent) then return end
	local age=os.clock()-a.at
	if age>=0 and age<3 and os.clock()-a.started<74 then return a end
end

-- If the player opens a finished store again while ready, leave the
-- panel to them. The initial automatic visit must still buy and close.
function scope.ext.review_shop(hero,idx)
	if not hero or not run.in_airlock or not NPC.HasModifier(hero,PLATE) then return false end
	local prev=shared.shop_work
	return (run.shop_finishes and run.shop_finishes[idx] or 0)>0
		or (prev and prev.completed==true and prev.ent==idx and prev.stage==run.encounter) or false
end

function shared.shop_reviewing()
	local d=run.dialog
	return d and d.npc==SHOPKEEPER and d.review==true and run.in_airlock and d.room==run.encounter
end

function ext.shop_exit(d, done)
	local t = now()
	local finished = run.shop_finishes or {}
	run.shop_finishes = finished
	local idx = d.entindex or -1
	local age = t - (d.opened or t)
	run.shop_closed = t
	local work=ext.shop_working(idx)
	local interrupted=work and (not work.planned or (not work.gear and (work.money or 0)>=1500))
	if work then work.done=true end
	if not done and (age<3.5 or interrupted) and next(finished)==nil and (run.shop_premature or 0)==0 then
		run.shop_premature = 1
		run.shop_closed = t - 2.6
		log("shop: early close, one retry",idx,"gold",work and work.money or "-","planned",work and work.planned or false)
	else
		run.shop_premature = 0
		finished[idx] = 1
	end
	shared.shop_entindex, run.dialog = nil, nil
end

local function on_event(name, data)
	local hero = Heroes.GetLocal()
	local lp = Players and Players.GetLocal and Players.GetLocal() or nil
	local my_pid = lp and Player and Player.GetPlayerID and Player.GetPlayerID(lp) or nil
	local pid_ok = my_pid == nil or (data.player_id == nil or data.player_id == my_pid)
	local mine = hero and pid_ok and (data.entindex_hero == nil or data.entindex_hero == Entity.GetIndex(hero))
	log("event", name, data.notification_type or data.event_npc_name or "")
	if name == "dark_carnival_show_airlock_arrow" or name == "dark_carnival_hide_airlock_arrow" then
		local pid,idx = tonumber(data.player_id),tonumber(data.entindex_hero)
		if pid and pid>=0 and my_pid and pid~=my_pid then return end
		if idx and idx>0 and hero and idx~=Entity.GetIndex(hero) then return end
	end
	if name == "dark_carnival_show_airlock_arrow" then
		local ax, ay, az = tonumber(data.x) or 0, tonumber(data.y) or 0, tonumber(data.z) or 0
		-- Ignore a junk/zero-coordinate arrow event (it poisoned nav goals with (0, ~50) move orders)
		if math.abs(ax) + math.abs(ay) <= 64 then
			log("show_airlock_arrow ignored: junk coordinates", string.format("%.0f,%.0f", ax, ay))
		else
			run.arrow = Vector(ax, ay, az)
			run.exit_last = run.arrow
			run.exit_cache = {pos=run.arrow,until_t=now()+2.5}
			-- On boss stages (or once Survive isn't counting down), the airlock arrow only appears when the exit unlocks
			if run.objectives.Survive ~= false then
				run.backstage_open = true
				run.backstage_event = true
				if run.had_boss_obj or run.objectives.DefeatBoss ~= nil then run.boss_killed = true end
				if plates.clear_nav_cache then plates.clear_nav_cache() end
			end
		end
	elseif name == "dark_carnival_hide_airlock_arrow" then
		-- An ally crossing or a hidden HUD may hide our arrow while we
		-- are still outside. Preserve the goal, never infer arrival here.
		if run.arrow then run.exit_last = run.arrow end
		run.arrow = nil
	elseif name == "dark_carnival_ping" then
		local px, py, pz = tonumber(data.x or data.pos_x), tonumber(data.y or data.pos_y), tonumber(data.z or data.pos_z) or 0
		if px and py and (px ~= 0 or py ~= 0) then
			run.last_ping = {pos = Vector(px, py, pz), at = now()}
		end
	elseif name == "dark_carnival_show_direction_hint" then
		run.hints[data.hint_id or 0] = {pos = Vector(data.x or 0, data.y or 0, data.z or 0), entindex = data.entindex}
	elseif name == "dark_carnival_hide_direction_hint" then
		run.hints[data.hint_id or 0] = nil
	elseif name == "interact_event_npc" and mine then
		local idx = data.entindex_event_npc or -1
		local npc_name = data.event_npc_name or ""
		if npc_name == SHOPKEEPER then
			-- Teammates' shop events broadcast without entindex_hero/player_id:
			-- if ShopIsOpen isn't actually visible on OUR screen, ONLY accept when WE clicked the shopkeeper recently,
			-- haven't already finished shopping here, and aren't parked on a ready pressure plate!
			local ui_root = hud_panel("CustomUIRoot")
			local ok_so, shop_vis = false, false
			if ui_root then ok_so, shop_vis = pcall(ui_root.HasClass, ui_root, "ShopIsOpen") end
			if not (ok_so and shop_vis) then
				local on_plate_now = hero and NPC.HasModifier(hero, PLATE)
				local already_done = run.shop_finishes and (run.shop_finishes[idx] or 0) > 0
				local recent_click = (now() - (run.shop_click_at or -99)) <= 3.8
				local near_shop = false
				if hero and recent_click and not on_plate_now and not already_done then
					local hpos = Entity.GetAbsOrigin(hero)
					for _, u in ipairs(fight.world()) do
						if (idx > 0 and Entity.GetIndex(u) == idx) or NPC.GetUnitName(u) == SHOPKEEPER then
							if (Entity.GetAbsOrigin(u) - hpos):Length2D() <= 460 then near_shop = true break end
						end
					end
				end
				if not near_shop then return end
			end
			shared.shop_entindex = idx
			Config.WriteString("dc_shared", "shop_done", "")
		end
		run.talk_watch = nil
		run.dialog = {npc = npc_name, entindex = idx, opened = now(), visit = (run.visits[idx] or 0) + 1}
		if npc_name==SHOPKEEPER and ext.review_shop(hero,idx) then
			run.dialog.review,run.dialog.room=true,run.encounter
		end
		run.visits[idx] = run.dialog.visit
	elseif name == "interact_event_npc_response" and mine then
		local is_dismiss = (data.dismiss or 0) == 1 or (data.event_npc_response or 0) == 0
		if is_dismiss then
			if run.dialog and run.dialog.npc == SHOPKEEPER then
				-- Never let a teammate's shop close event abort OUR open shop while ShopIsOpen is still visible!
				local ui_root = hud_panel("CustomUIRoot")
				local ok_so, shop_vis = false, false
				if ui_root then ok_so, shop_vis = pcall(ui_root.HasClass, ui_root, "ShopIsOpen") end
				if ok_so and shop_vis then return end
				local sd = Config.ReadString("dc_shared", "shop_done", "")
				ext.shop_exit(run.dialog, sd == "-1" or sd == tostring(run.dialog.entindex))
			end
			run.dialog = nil
			run.last_dialog_end = now()
		elseif run.dialog and run.dialog.npc ~= SHOPKEEPER and run.dialog.picked then
			-- Server acknowledged our non-shop option pick without dismiss=1: release after a brief 0.28s grace
			-- (multi-step dialogs send a fresh interact_event_npc if they stay open).
			run.dialog.picked = math.min(run.dialog.picked, now() - 0.45)
		end
	elseif name == "dark_carnival_respawn_used" then
		-- the server took our revive spot; only mark done when it matches our hero (teammates' revives fire it too!)
		local explicit_other = hero and data.entindex_hero ~= nil and tonumber(data.entindex_hero) ~= Entity.GetIndex(hero)
		if not explicit_other and run.revive_cast and run.revive_cast~="done" then
			run.revive_cast = "done"
			run.revive_done_at = now()
		end
	elseif name == "ui_notification" and data.notification_type == 1 then
		run.ten_left = now()
	elseif name == "ui_notification" and data.notification_type == 2 then
		run.backstage_open = true
		run.backstage_event = true
		fight.brawl = false
		if run.encounter == "bonus_player_battle" or run.brawl_state then
			run.brawl_done = true
			if run.brawl_state then run.brawl_state.done = true end
		end
		run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule = nil, nil, nil, nil
		if plates.clear_nav_cache then plates.clear_nav_cache() else run.wall_cells, run.path, run.last_move = nil, nil, nil end
		run.last_move = nil
		if run.had_boss_obj or run.objectives.DefeatBoss ~= nil then
			if not run.boss_killed then run.boss_killed_at = now() end
			run.boss_killed = true
			shared.boss_killed = true
			stage_clear()
			ACH.commit_pending_souvenirs()
		end
	elseif name == "ui_notification" and data.notification_type == 0 then
		-- Retire previous backstage arch/NPCs before forgetting them so we never backtrack
		local prev_exit = run.exit_last or (run.exit_cache and run.exit_cache.pos) or run.last_al_pos or (hero and Entity.GetAbsOrigin(hero) or nil)
		if prev_exit then run.prev_room_pos = Vector(prev_exit.x, prev_exit.y, prev_exit.z or 0) end
		if plates.retire_airlock then plates.retire_airlock() end
		run.backstage_open, run.backstage_event, run.ten_left, run.exit_cache, run.walls, run.stuck_dirs, run.ground = false, false, nil, nil, nil, nil, nil
		run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule, run.exit_commit_until, run.wall_cells, run.path = nil, nil, nil, nil, nil, nil, nil
		run.chest_stick = nil
		run.nav_stick = nil
	run.plate_unmet_since = nil
		run.had_boss_obj, run.had_survive_obj, run.boss_killed, run.boss_killed_at = false, false, false, nil
		shared.boss_killed = nil
		shared.final_boss_killed = nil
		local in_brawl_n0 = (run.encounter == "bonus_player_battle")
		if in_brawl_n0 and run.brawl_state then
			if run.brawl_state.done or run.brawl_done then
				run.brawl_done = true
				run.brawl_state.done = true
				fight.brawl = false
			elseif run.brawl_state.started then
				fight.brawl = true
			elseif (run.brawl_state.max_ready or 0) >= 2
				or (run.brawl_state.saw_ready and (now() - (run.brawl_state.entered or now())) >= 4.0) then
				run.brawl_state.started = true
				run.brawl_state.started_at = now()
				fight.brawl = true
				log("brawl: FIGHT started (ui_notification 0)")
			else
				-- Stage-entry curtain open before heroes stepped onto start buttons: stay in pre-start!
				fight.brawl = false
			end
		elseif not in_brawl_n0 then
			run.brawl_state, run.brawl_done, run.last_ping = nil, false, nil
		end
		run.last_boss_pos, run.boss_center_pt = nil, nil
		run.front_boss, run.front_until = nil, nil
		run.opened_chests, run.chest_watch, run.chest_loot_until, run.channel_wait = {}, nil, nil, nil
		plates.reset_drops()
		run.outposts_cleared,run.obj_done=nil,nil
		run.stage_start_at = now()
		run.curtain_opened_at = run.stage_start_at
		run.last_exit_goal, run.to_exit_lock, run.exit_route, run.exit_push, run.exit_push_ban = nil, nil, nil, nil, nil
		run.stage_start_pos = hero and Entity.GetAbsOrigin(hero) or run.stage_start_pos
		if run.stage_start_pos and plates.is_old_point and plates.is_old_point(run.stage_start_pos, 650) then
			run.stage_teleported = false
		end
		run.mbox_picking = false
		shared.mbox_pick_phase = nil
		run.exit_last = nil
		run.wall_cells, run.wall_version, run.path, run.progress, run.hold_override = nil, (run.wall_version or 0) + 1, nil, nil, nil
		run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.walk_detour, run.ent_cache = nil, 0, nil, nil, nil
		run.safe, run.hold, run.goal_stuck, run.wall_reset_at = nil, nil, nil, nil
		-- a stage started: forget the airlock
		run.talked, run.visits, run.talk_retries, run.talk_watch, run.shop_finishes, run.shop_premature = {}, {}, {}, nil, {}, 0
		run.al_clock,run.al_suspect,run.al_wave,run.al_read_at=nil,nil,nil,nil
	run.plate_try, run.plate_spot, run.airlock, run.plate_arrived, run.airlock_at, run.last_dialog_end, run.plate_lock_until = 0, nil, nil, nil, nil, nil, nil
		run.airlock_entry, run.entry_airlocks, run.bad_airlocks = nil, {}, {}
		run.backstage_since, run.plate_direct_until, run.talk_direct_until, run.shop_closed, run.walk_direct = nil, nil, nil, nil, nil
		Config.WriteString("dc_shared", "shop_done", "")
		run.hints = {}
		run.boss_watch, run.boss_hopeless, run.survive_boss, run.timed_stage, run.arrow = nil, nil, nil, nil, nil
		run.rope_fresh = true
		run.escort_vip, run.escort_since, run.escort_rocks, run.escort_watch, run.escort_roam, run.escort_waiting, run.next_channel_click = nil, nil, nil, nil, nil, nil, nil
		if not (in_brawl_n0 and (run.brawl_done or (run.brawl_state and (run.brawl_state.started or run.brawl_state.done)))) then
			if run.side_reset then run.side_reset() end
			if run.sready_reset then run.sready_reset(run.encounter or "") end
		end
		if plates.clear_nav_cache then plates.clear_nav_cache() elseif plates.get_scene_lists then plates.get_scene_lists(true) end
	elseif name == "ui_notification" and data.notification_type == 18 then
		-- Mystery Box shuffle/preview round started: lock out premature pick clicks until notification 7
		run.mbox_picking = false
		shared.mbox_pick_phase = nil
		if run.mbox_on_notif then run.mbox_on_notif(18) end
	elseif name == "ui_notification" and data.notification_type == 7 then
		-- Mystery Box picking timer started (45s) — safe to walk up and open best closed boxes
		run.mbox_picking = true
		shared.mbox_pick_phase = now()
		if run.mbox_on_notif then run.mbox_on_notif(7) end
	elseif name == "ui_notification" and data.notification_type == 15 and hero then
		-- an optional objective started: log its units (some names are still guesses)
		run.survey_optional_at = now() + 2
	elseif name == "ui_notification" and (data.notification_type == 16 or data.notification_type == 21 or data.notification_type == 22) then
		if data.notification_type==16 and tonumber(data.objective_type)==5 then
			scope.interact.finish_outposts()
		end
		-- Never mapped to a panel — log the payload so the next log names it.
		local kv = {}
		for k, v in pairs(data) do kv[#kv + 1] = tostring(k) .. "=" .. tostring(v) end
		log("notif", data.notification_type, table.concat(kv, " "))
	end
end

-- the objective's own units, once, a moment after it starts
local function survey_optional(hero)
	if not (run.survey_optional_at and now() >= run.survey_optional_at) then return end
	run.survey_optional_at = nil
	if not ui.debug:Get() then return end
	local team = Entity.GetTeamNum(hero)
	local seen = {}
	for _, npc in ipairs(fight.world()) do
		local name = NPC.GetUnitName(npc) or ""
		local objective_like = name:find("vip") or name:find("prison") or name:find("outpost") or name:find("crystal")
			or name:find("button") or name:find("capture") or name:find("retrieval") or name:find("escort")
		if name:find("dark_carnival", 1, true) and not name:find("funhouse_event_npc", 1, true)
			and (Entity.GetTeamNum(npc) == team or Entity.GetTeamNum(npc) == 4 or objective_like) then
			local m = NPC.GetModifierByIndex(npc, 0)
			local key = name .. "/" .. (m and Modifier.GetName(m) or "")
			seen[key] = (seen[key] or 0) + 1
		end
	end
	local parts = {}
	for k, n in pairs(seen) do parts[#parts + 1] = n .. "x " .. k end
	table.sort(parts)
	log("optional units", table.concat(parts, ", "))
end

-- the hero's attack animations drive the fight loop's attack clock
function selfplay.OnUnitAnimation(data)
	if not run.on or not data or not data.unit then return end
	local hidx = run._hero_idx
	if not hidx or Entity.GetIndex(data.unit) ~= hidx then return end
	local seq = string.lower(data.sequenceName or "")
	if seq:find("attack", 1, true) then
		local rate = (data.playbackRate and data.playbackRate > 0) and data.playbackRate or 1
		local gt = now()
		run.anim = {t = gt, point = (data.castpoint or 0.3) / rate}
		run.attacks = (run.attacks or 0) + 1
		shared.last_attack_t = gt
	elseif seq:find("cast", 1, true) or seq:find("channel", 1, true) then
		shared.last_cast_t = now()
	end
end

-- Track who recently damaged us (always active for real-time aggro detection) + debug hurt ledger.
-- Estimate the danger of a sustained stream of small hits from the same
-- two samples as the burst check. Count universal barriers only once.
function scope.pressure_time(hero,pressure,t)
	if not pressure.first or t-pressure.first<0.24 or (pressure.hits or 0)<2 then return math.huge end
	local age=math.max(0.6,math.min(1.2,t-pressure.first))
	local damage=(pressure.now+pressure.last)/age
	local regen=NPC.GetHealthRegen and NPC.GetHealthRegen(hero) or 0
	if damage<=regen then return math.huge end
	local hp=Entity.GetHealth(hero)
	if NPC.GetBarriers then
		local ok,b=pcall(NPC.GetBarriers,hero)
		if ok and type(b)=="table" and type(b.all)=="table" then hp=hp+math.max(0,tonumber(b.all.current) or 0) end
	end
	return hp/(damage-regen)
end

function selfplay.OnEntityHurt(data)
	fight.kunkka_damage(data)
	if not data or not data.target or not Entity.IsEntity(data.target) or type(data.damage)~="number" or data.damage<=0 then return end
	if (run._is_legion or run._is_timber) and Entity.IsNPC(data.target) and NPC.IsHero(data.target)
		and data.source and Entity.IsEntity(data.source) and not Entity.IsSameTeam(data.source,data.target) then
		fight.press_hit(data.target,now(),data.damage)
	end
	local hidx = run._hero_idx
	-- Melee attacks have no projectile. Share confirmed hits with the
	-- pressure model, Static Charge and team shields.
	if hidx and shared.static_watch and not data.ability and Entity.IsNPC(data.target) and NPC.IsHero(data.target)
		and data.source and Entity.IsEntity(data.source) and Entity.IsNPC(data.source)
		and not NPC.IsRanged(data.source) and not Entity.IsSameTeam(data.source,data.target) then
		local t,hero=GameRules.GetGameTime(),Heroes.GetLocal()
		if hero and t<=shared.static_watch and Entity.IsSameTeam(hero,data.target) and not NPC.IsIllusion(data.target) then
			shared.static_hits=shared.static_hits or {}
			shared.static_hits[Entity.GetIndex(data.source)]={source=data.source,unit=data.target,target_id=Entity.GetIndex(data.target),at=t}
		end
	end
	if not hidx or Entity.GetIndex(data.target) ~= hidx then return end
	if data.source and Entity.IsEntity(data.source) and Entity.IsNPC(data.source) then
		local sidx = Entity.GetIndex(data.source)
		if sidx and sidx ~= hidx then
			run.hurt_by = run.hurt_by or {}
			run.hurt_by[sidx] = now()
			run.hit_at=run.hurt_by[sidx]
			local amount=tonumber(data.damage) or 0
			if amount>0 then
				-- Two short buckets avoid allocating an entry for every creep hit.
				local t=run.hit_at
				if not data.ability and amount>=math.max(1,Entity.GetMaxHealth(data.target))*0.12
					and not NPC.IsRanged(data.source) then
					local old=run.heavy_melee
					if not old or old.room~=run.encounter or t<old.t or t-old.t>1.3 or old.amount<=amount or old.idx==sidx then
						run.heavy_melee={room=run.encounter,idx=sidx,npc=data.source,amount=amount,t=t}
					end
				end
				local p=run.pressure
				if not p or t<p.start or t-p.start>=1.2 or p.room~=run.encounter then
					p={room=run.encounter,start=t,first=t,last=0,now=0}
					run.pressure=p
				elseif t-p.start>=0.60 then
					p.last,p.now,p.start=p.now,0,p.start+0.60
					p.hits,p.current_hits=p.current_hits or 0,0
				end
				p.now=p.now+amount
				p.hits,p.current_hits=(p.hits or 0)+1,(p.current_hits or 0)+1
				local cap=math.max(1,Entity.GetMaxHealth(data.target))
				if p.now+p.last>=cap*0.15 then p.until_t=t+0.85
				elseif Entity.GetHealth(data.target)<cap*0.42 and scope.pressure_time(data.target,p,t)<1.65 then
					p.until_t=math.max(p.until_t or 0,t+0.55)
				end
			end
		end
	end
	if not run._ui_debug then return end
	local src=data.source and Entity.IsEntity(data.source) and Entity.IsNPC(data.source) and NPC.GetUnitName(data.source) or "?"
	local key=src:gsub("^npc_dota_",""):gsub("^dark_carnival_","")
	if data.ability then
		local ok,name=pcall(Ability.GetName,data.ability)
		key=key.."/"..(ok and type(name)=="string" and name:gsub("^dark_carnival_","") or "?")
	end
	run.hurt = run.hurt or {}
	run.hurt[key] = (run.hurt[key] or 0) + data.damage
	if run.encounter and run.encounter:find("cogliacci",1,true) and data.damage>=0.15*math.max(1,Entity.GetMaxHealth(data.target) or 0) then
		local p=Entity.GetAbsOrigin(data.target)
		local dd=run._dodger
		log("boss_hit",string.format("t=%.3f %s amount=%.0f pos=%.0f,%.0f task=%s dodge=%s",now(),key,data.damage,
			p and p.x or 0,p and p.y or 0,tostring(run.task),dd and dd.active and dd.last_reason or "-"))
	end
	if run.task=="dead" then scope.flush_hurt() end
end

function selfplay.OnNpcDying(npc)
	if run.hurt and npc and npc==Heroes.GetLocal() then scope.flush_hurt() end
end

function selfplay.OnPostReceivedNetMessage(msg)
	if not msg then return end
	if msg.message_id == 466 then
		local kind = net.parse_chat_event(msg)
		if kind ~= nil then ext.on_chat_event(kind) end
		return
	end
	if msg.message_id ~= 148 or not in_mode() then return end
	local name, data = net.parse(msg)
	if name then on_event(name, data or {}) end
end

function selfplay.OnChatEvent(data)
	if data and data.type ~= nil then ext.on_chat_event(data.type) end
end
--#endregion

scope.backstage_open = backstage_open
scope.wants = wants
scope.hud_panel = hud_panel
scope.read_hud = read_hud
scope.survey_optional = survey_optional
end
