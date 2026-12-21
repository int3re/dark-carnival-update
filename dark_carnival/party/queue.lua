return function(scope)
local Config = scope.Config
local language_code = scope.language_code
local get_client_version = scope.get_client_version
local access = scope.access
local invalidate_party_sync = scope.invalidate_party_sync
local selected_difficulty = scope.selected_difficulty
local reset_party_search = scope.reset_party_search
local update_search_settings = scope.update_search_settings
local tick_outgoing_invites = scope.tick_outgoing_invites
local check_party_access = scope.check_party_access
local gc_party, ui, auth, get_steam_info = scope.gc_party, scope.ui, scope.auth, scope.get_steam_info
local aq_state, act_cd, apply_auto_queue, leave_party = scope.aq_state, scope.act_cd, scope.apply_auto_queue, scope.leave_party
local cached_dash_child, set_tg_status, S = scope.cached_dash_child, scope.set_tg_status, scope.S
local verify_key, save_creds, send_bug_report, apply_auto_queue_difficulty = scope.verify_key, scope.save_creds, scope.send_bug_report, scope.apply_auto_queue_difficulty
local render_status, post_json, get_tg_key, tg = scope.render_status, scope.post_json, scope.get_tg_key, scope.tg
local protobuf, MIN_CLIENT_VERSION, CFG, j_decode = scope.protobuf, scope.MIN_CLIENT_VERSION, scope.CFG, scope.j_decode
local decode_so_object, match, record_incoming_hurt, shared = scope.decode_so_object, scope.match, scope.record_incoming_hurt, scope.shared
local boss_stats_tick, STATE_IN_PROGRESS, read_dota_duration, STATS = scope.boss_stats_tick, scope.STATE_IN_PROGRESS, scope.read_dota_duration, scope.STATS
local capture_death_diag, scan_team_auras, read_post_game_ui, send_match_log = scope.capture_death_diag, scope.scan_team_auras, scope.read_post_game_ui, scope.send_match_log
local STATE_POST_GAME, read_engine_outcome, get_base_url, accept_party_invite = scope.STATE_POST_GAME, scope.read_engine_outcome, scope.get_base_url, scope.accept_party_invite
local read_party_snapshot, get_aq_widget, get_target_size, send_party_invite = scope.read_party_snapshot, scope.get_aq_widget, scope.get_target_size, scope.send_party_invite
local finalize_boss_stats, reset_match = scope.finalize_boss_stats, scope.reset_match

--#region Non-Event Queue Escape + Per-Peer Avoid List (leave All Pick / Ranked / Turbo parties and keep searching others)
gc_party.avoid_peers = gc_party.avoid_peers or {}

function gc_party.is_auto_party_active()
	if not ui.network:Get() then return false end
	if Engine and Engine.IsInGame and Engine.IsInGame() == true then return false end
	return (ui.party_on and ui.party_on:Get() == true) or auth.remote_search == true
end

function gc_party.is_peer_avoided(sid)
	local s = tostring(sid or "")
	if s == "" then return false end
	if gc_party.skipped[s] then return true end
	local until_t = gc_party.avoid_peers[s]
	if not until_t then return false end
	if os.clock() >= until_t then
		gc_party.avoid_peers[s] = nil
		return false
	end
	return true
end

function gc_party.get_avoid_list()
	local now_t = os.clock()
	local out = {}
	for sid in pairs(gc_party.skipped) do out[#out + 1] = sid end
	for sid, until_t in pairs(gc_party.avoid_peers) do
		if now_t >= until_t then
			gc_party.avoid_peers[sid] = nil
		elseif not gc_party.skipped[sid] then
			out[#out + 1] = sid
		end
	end
	return out
end

function gc_party.avoid_current_party(extra_leader_sid, duration_sec)
	local my_sid = get_steam_info()
	local until_t = os.clock() + (duration_sec or 300)
	local added = {}
	local function add_sid(raw)
		local s = tostring(raw or "")
		if s ~= "" and s ~= my_sid and not s:find("^slot_") then
			gc_party.avoid_peers[s] = math.max(gc_party.avoid_peers[s] or 0, until_t)
			added[#added + 1] = s
		end
	end
	add_sid(extra_leader_sid)
	add_sid(gc_party.leader_id)
	for _, m in ipairs(gc_party.members or {}) do
		add_sid(m.steam_id)
	end
	return added
end

function gc_party.describe_game_modes(mask)
	local n = tonumber(mask)
	if not n or n <= 0 then return nil end
	local names = {}
	if (n & 2) ~= 0 then names[#names + 1] = "All Pick" end
	if (n & 4) ~= 0 then names[#names + 1] = "Captains Mode" end
	if (n & 8) ~= 0 then names[#names + 1] = "Random Draft" end
	if (n & 16) ~= 0 then names[#names + 1] = "Single Draft" end
	if (n & 32) ~= 0 then names[#names + 1] = "All Random" end
	if (n & 262144) ~= 0 then names[#names + 1] = "Ability Draft" end
	if (n & 4194304) ~= 0 then names[#names + 1] = "Ranked All Pick" end
	if (n & 8388608) ~= 0 then names[#names + 1] = "Turbo" end
	if #names > 0 then return table.concat(names, "+") end
	return "mask=" .. tostring(math.floor(n))
end

-- Returns (is_wrong: boolean, reason: string?)
-- Strictly conservative: only flags non-Event when match_type or game_modes explicitly proves a non-Dark Carnival search.
function gc_party.check_search_mode(tbl, require_finding)
	if type(tbl) ~= "table" then return false, nil end
	if require_finding then
		local st = tbl.state
		local is_finding = (st == 1) or (tostring(st or ""):upper():find("FINDING_MATCH", 1, true) ~= nil)
		if not is_finding then return false, nil end
	end
	local mt = tbl.match_type
	local gm = tonumber(tbl.game_modes)
	if mt ~= nil and tostring(mt) ~= "" then
		local mt_u = tostring(mt):upper()
		local is_ev_mt = (mt == 5) or (mt_u == "5") or (mt_u == "MATCH_TYPE_EVENT")
		if not is_ev_mt then
			local gm_txt = (gm and gm > 0 and gm ~= 524288) and ("/" .. tostring(gc_party.describe_game_modes(gm))) or ""
			return true, tostring(mt) .. gm_txt
		end
	end
	-- DOTA_GAMEMODE_EVENT = 19 -> bitmask (1 << 19) = 524288
	if gm and gm > 0 and gm ~= 524288 then
		return true, tostring(gc_party.describe_game_modes(gm) or ("game_modes=" .. tostring(gm)))
	end
	return false, nil
end

function gc_party.check_lobby_mode(tbl)
	if type(tbl) ~= "table" then return false, nil end
	local st = tostring(tbl.state or ""):upper()
	local pre_game = (tbl.state == 0 or tbl.state == 4 or st == "UI" or st == "READYUP" or st == "SERVERSETUP")
	if not pre_game then return false, nil end
	local cmap = tostring(tbl.custom_map_name or ""):lower()
	local gname = tostring(tbl.game_name or ""):lower()
	local gm = tbl.game_mode
	local gm_u = tostring(gm or ""):upper()
	local mt = tbl.match_type
	local mt_u = tostring(mt or ""):upper()
	if cmap == "camp" or gname:find("carnival", 1, true)
		or gm == 19 or gm_u == "19" or gm_u == "DOTA_GAMEMODE_EVENT"
		or mt == 5 or mt_u == "5" or mt_u == "MATCH_TYPE_EVENT" then
		return false, nil
	end
	local bad_gm_map = {
		[1] = "All Pick", [2] = "Captains Mode", [3] = "Random Draft", [4] = "Single Draft",
		[5] = "All Random", [16] = "Captains Draft", [18] = "Ability Draft",
		[22] = "Ranked All Pick", [23] = "Turbo",
	}
	local gm_n = tonumber(gm)
	if gm_n and bad_gm_map[gm_n] then
		return true, bad_gm_map[gm_n]
	end
	if gm_u:find("DOTA_GAMEMODE_", 1, true) and gm_u ~= "DOTA_GAMEMODE_EVENT" and gm_u ~= "DOTA_GAMEMODE_CUSTOM" and gm_u ~= "DOTA_GAMEMODE_NONE" then
		return true, gm_u:gsub("^DOTA_GAMEMODE_", "")
	end
	if mt ~= nil and mt_u ~= "" and mt_u ~= "MATCH_TYPE_EVENT" and mt_u ~= "5" and mt_u ~= "MATCH_TYPE_CUSTOM_GAMES" then
		return true, tostring(mt)
	end
	return false, nil
end

local function accept_widget()
	local ok,w=pcall(Menu.Find,"Miscellaneous","Other","Match Accept","Main","Auto Accept","Enable")
	if ok and w then return w end
end

function gc_party.pause_auto_accept(reason)
	local w=accept_widget()
	if not w then return end
	local ok,cur=pcall(w.Get,w)
	if ok and cur==true and pcall(w.Set,w,false) then
		local check,v=pcall(w.Get,w)
		if check and v==true then aq_state.restore_accept_at=nil; return end
		aq_state.restore_accept_at=os.clock()+15
		if check and v==false then
			scope.routines.notice("accept","Umbrella · автопринятие на паузе 15 с, выбран другой режим",
				"Umbrella · auto accept paused for 15 s, wrong mode")
			Log.Write("[DC-Party] Auto Accept paused, "..tostring(reason))
		end
	elseif aq_state.restore_accept_at then
		aq_state.restore_accept_at=os.clock()+15
	end
end

function gc_party.tick_auto_accept_restore(t)
	if not aq_state.restore_accept_at or t<aq_state.restore_accept_at then return end
	local w=accept_widget()
	aq_state.restore_accept_at=os.clock()+1
	if not w then return end
	local ok,v=pcall(w.Get,w)
	if ok and v==false and pcall(w.Set,w,true) then ok,v=pcall(w.Get,w) end
	if not ok or v~=true then return end
	aq_state.restore_accept_at=nil
	scope.routines.notice("accept","Umbrella · автопринятие восстановлено","Umbrella · auto accept restored")
	Log.Write("[DC-Party] Auto Accept restored")
end

function tg.OnPreReload()
	gc_party.tick_auto_accept_restore(math.huge)
end

function gc_party.handle_wrong_queue(mode_desc, leader_sid, from_lobby)
	local t = os.clock()
	if t < (act_cd.wrong_q or 0) then return end
	act_cd.wrong_q = t + 2.5
	local desc = tostring(mode_desc or "All Pick / не ивент")
	local avoided = gc_party.avoid_current_party(leader_sid, 300)
	Log.Write(string.format("[DC-Party] В пати запущен НЕ ивент (%s%s) — выходим и ищем другое пати (избегаем %d чел. на 5м)",
		desc, from_lobby and ", ReadyUp" or "", #avoided))
	gc_party.pause_auto_accept(desc)
	apply_auto_queue(false, nil, "выход из не-ивент пати: " .. desc)
	auth.want_accept_from = nil
	gc_party.pending_accept_pid = nil
	leave_party()
	gc_party.force_sync = true
end

function gc_party.scan_dashboard_wrong_queue(t)
	if t < (act_cd.dash_q_scan or 0) then return end
	act_cd.dash_q_scan = t + 1.5
	if not gc_party.is_auto_party_active() then return end
	if #gc_party.members < 2 then return end
	if not (Panorama and Panorama.GetPanelByName) then return end
	local function pcall1(fn, ...) local ok, r = pcall(fn, ...); return ok and r or nil end
	local dash = scope.dash_cache.dash
	if not (dash and pcall1(dash.IsValid, dash)) then
		dash = pcall1(Panorama.GetPanelByName, "DotaDashboard", false)
		scope.dash_cache = {dash = dash}
	end
	if not (dash and pcall1(dash.IsValid, dash)) then return end
	local ids = {"FindMatchStatusLabel", "SearchStatusLabel", "FindingMatchLabel", "MatchmakingStatusLabel", "QueueStatusLabel"}
	for _, id in ipairs(ids) do
		local lbl = cached_dash_child(dash, id, pcall1)
		if lbl and pcall1(lbl.IsValid, lbl) and pcall1(lbl.IsVisible, lbl) == true and pcall1(lbl.GetPanelType, lbl) == "Label" then
			local txt = tostring(pcall1(lbl.GetText, lbl) or "")
			if txt ~= "" then
				local u = txt:upper()
				local is_dc = u:find("CARNIVAL", 1, true) or u:find("EVENT", 1, true)
					or txt:find("Карнавал", 1, true) or txt:find("КАРНАВАЛ", 1, true)
					or txt:find("Событ", 1, true) or txt:find("СОБЫТ", 1, true)
				if not is_dc then
					local bad_ui = u:find("ALL PICK", 1, true) or u:find("TURBO", 1, true)
						or u:find("RANKED", 1, true) or u:find("SINGLE DRAFT", 1, true)
						or u:find("RANDOM DRAFT", 1, true) or u:find("ABILITY DRAFT", 1, true)
						or u:find("CAPTAINS MODE", 1, true) or u:find("ALL RANDOM", 1, true)
						or txt:find("Турбо", 1, true) or txt:find("ТУРБО", 1, true)
						or txt:find("Рейтинг", 1, true) or txt:find("РЕЙТИНГ", 1, true)
					if bad_ui then
						gc_party.handle_wrong_queue("UI:" .. txt:sub(1, 48), gc_party.leader_id, false)
						return
					end
				end
			end
		end
	end
end
--#endregion
--#endregion

local next_sync_t = 0
local init_verified = false
local key_debounce_t = 0
local function reset_connection()
	scope.reset_party_server()
	invalidate_party_sync()
	reset_party_search()
	auth.want_accept_from, gc_party.pending_accept_pid = nil, nil
	init_verified, auth.verified, auth.remote_search = false, false, false
	auth.last_key, auth.who, auth.party_txt = "", nil, nil
	auth.was_party_active, auth.ui_override = false, false
	act_cd.last_leave_seq, key_debounce_t, next_sync_t = 0, 0, 0
	set_tg_status(S.unlinked)
end
ui.network:SetCallback(function()
	scope.refresh_reports()
	reset_connection()
	if not ui.network:Get() then gc_party.tick_auto_accept_restore(math.huge) end
end)
ui.apply:SetCallback(function()
	scope.reset_party_server()
	invalidate_party_sync()
	init_verified, key_debounce_t = true, 0
	verify_key(false)
end)
local function server_changed()
	save_creds()
	reset_connection()
end
ui.server_url:SetCallback(server_changed)
ui.original_vps:SetCallback(server_changed)
ui.key:SetCallback(function()
	save_creds()
	reset_connection()
	init_verified = true
	key_debounce_t = os.clock() + 0.65
end)
if ui.bug_btn then ui.bug_btn:SetCallback(function() send_bug_report("button") end) end
ui.party_on:SetCallback(function()
	if not ui.network:Get() then return end
	invalidate_party_sync()
	auth.ui_override = true
	next_sync_t = 0
	if ui.party_on:Get() then
		access.dirty = true
		apply_auto_queue_difficulty(selected_difficulty())
	else
		auth.party_txt = nil
		reset_party_search()
		auth.want_accept_from = nil
		auth.was_party_active = false
		apply_auto_queue(false, nil, "авто-поиск пати выключен")
	end
	render_status()
end)
if ui.diff then
	ui.diff:SetCallback(function()
		if not ui.network:Get() then return end
		if access.setting then return end
		auth.want_accept_from, gc_party.pending_accept_pid = nil, nil
		access.dirty, access.editing = true, true
		local d = selected_difficulty()
		update_search_settings(d, get_target_size())
		apply_auto_queue_difficulty(d)
		next_sync_t = 0
	end)
end
if ui.party_size then ui.party_size:SetCallback(function()
		if not ui.network:Get() then return end
	update_search_settings(selected_difficulty(), get_target_size())
	next_sync_t = 0
	render_status()
end) end
ui.test_log:SetCallback(function()
	if not ui.network:Get() or not ui.log_matches:Get() then return end
	save_creds()
	local sid = get_steam_info()
	post_json("/api/match/log", {
		key = get_tg_key(),
		match_id = "test_" .. tostring(os.time()),
		steam_id = sid,
		outcome = "win",
		hero = "npc_dota_hero_axe",
		difficulty = (ui.diff:Get() or 4) + 1,
		duration_sec = 1325,
		damage_dealt = 1845230,
		damage_source = "Test",
		kills = 42, deaths = 1, assists = 19,
		networth = 28400,
		stage = "boss_cogliacci",
		is_test = true,
	}, function(ok, _d, code)
		Log.Write(ok and "[DC-TG] Тестовый лог успешно отправлен в Telegram!" or ("[DC-TG] Ошибка теста лога: " .. tostring(code)))
	end, "dc_tg_test")
end)

function tg.OnGCMessage(msg)
	if not ui.network:Get() then return end
	if not msg then return true end
	local mt = msg.msg_type
	if mt then gc_party.msg_counts[mt] = (gc_party.msg_counts[mt] or 0) + 1 end
	-- Passively sniff live client_version & log party-related outgoing GC messages (4500..4525)
	if msg.binary_buffer_send then
		if mt and mt >= 4500 and mt <= 4525 and ((ui.party_on and ui.party_on:Get()) or auth.remote_search) then
			Log.Write(string.format("[DC-Party] GC SEND mt=%d size=%s", mt, tostring(msg.size)))
		end
		if protobuf and protobuf.decodeToJSON then
			local send_proto = (mt == 7033 and "CMsgStartFindingMatch")
				or (mt == 4501 and "CMsgInviteToParty")
				or (mt == 4503 and "CMsgPartyInviteResponse")
				or (mt == 4006 and "CMsgClientHello")
			if send_proto then
				local ok_s, js_s = pcall(protobuf.decodeToJSON, send_proto, msg.binary_buffer_send, msg.size)
				if ok_s and type(js_s) == "string" then
					local field = mt == 4006 and "version" or "client_version"
					local cv = tonumber(js_s:match('"' .. field .. '"%s*:%s*"?(%d+)'))
					if not gc_party.sending_versioned and cv and cv >= MIN_CLIENT_VERSION and cv <= 99999 then
						gc_party.observed_version = math.max(gc_party.observed_version or 0, cv)
						if gc_party.client_version ~= cv then
							gc_party.client_version = cv
							pcall(Config.WriteInt, CFG, "client_version", cv)
						end
					end
					-- Block outgoing non-Event search while Auto Party Finder is ON
					if mt == 7033 and gc_party.is_auto_party_active and gc_party.is_auto_party_active() then
						local tbl_s = j_decode(js_s)
						local bad_s, bad_desc = gc_party.check_search_mode(tbl_s, false)
						if bad_s then
							Log.Write(string.format("[DC-Party] БЛОК исходящего поиска НЕ ивента (%s)!", tostring(bad_desc)))
							return false
						end
						access.queue = {diff = (ui.diff:Get() or 4) + 1, pid = gc_party.party_id, at = os.clock()}
					end
				end
			end
		end
	end
	if msg.binary_buffer_recv and protobuf and protobuf.decodeToJSON then
		if mt == 21 or mt == 22 or mt == 23 or mt == 24 or mt == 25 or mt == 26 then
			local proto_name = (mt == 24 and "CMsgSOCacheSubscribed")
				or (mt == 25 and "CMsgSOCacheUnsubscribed")
				or (mt == 26 and "CMsgSOMultipleObjects")
				or "CMsgSOSingleObject"
			local ok, js = pcall(protobuf.decodeToJSON, proto_name, msg.binary_buffer_recv, msg.size)
			if ok and type(js) == "string" then
				local tbl = j_decode(js)
				if tbl then
					if mt == 24 and type(tbl.objects) == "table" then
						for _, obj in ipairs(tbl.objects) do
							decode_so_object(obj.type_id, obj.object_data, false)
						end
					elseif mt == 25 then
						local otype = tonumber(tbl.owner_soid and tbl.owner_soid.type)
						local oid = tostring(tbl.owner_soid and tbl.owner_soid.id or "")
						if otype == 2 then
							if oid == "" or not gc_party.party_id or oid == tostring(gc_party.party_id) then
								gc_party.party_id, gc_party.leader_id, gc_party.state, gc_party.members = nil, nil, nil, {}
								gc_party.queue_fail = nil
								gc_party.last_logged_sig = nil
								Log.Write(string.format("[DC-Party] GC Party отписка (SO Unsubscribed type=2 id=%s)", oid))
							else
								Log.Write(string.format("[DC-Party] GC Party отписка проигнорирована (старый id=%s != cur=%s)", oid, tostring(gc_party.party_id)))
							end
						elseif otype == 4 then
							gc_party.invites = {}
						end
					elseif mt == 26 then
						for _, obj in ipairs(tbl.objects_added or {}) do decode_so_object(obj.type_id, obj.object_data, false) end
						for _, obj in ipairs(tbl.objects_modified or {}) do decode_so_object(obj.type_id, obj.object_data, false) end
						for _, obj in ipairs(tbl.objects_removed or {}) do decode_so_object(obj.type_id, obj.object_data, true) end
					elseif mt == 21 or mt == 22 then
						decode_so_object(tbl.type_id, tbl.object_data, false)
					elseif mt == 23 then
						decode_so_object(tbl.type_id, tbl.object_data, true)
					end
				end
			end
		elseif mt == 8055 then
			local ok, js = pcall(protobuf.decodeToJSON, "CMsgStartFindingMatchResult", msg.binary_buffer_recv, msg.size)
			if ok and type(js) == "string" then
				local tbl = j_decode(js)
				if tbl and gc_party.parse_queue_result then
					gc_party.parse_queue_result(tbl)
				end
			end
		elseif mt == 4502 then
			local ok, js = pcall(protobuf.decodeToJSON, "CMsgInvitationCreated", msg.binary_buffer_recv, msg.size)
			if ok and type(js) == "string" then
				local tbl = j_decode(js)
				if tbl then
					gc_party.invitation_created(tbl)
					Log.Write(string.format("[DC-Party] GC подтвердил инвайт (4502): group_id=%s steam_id=%s",
						tostring(tbl.group_id or ""), tostring(tbl.steam_id or "")))
				end
			end
		elseif mt and mt >= 4500 and mt <= 4525 and ((ui.party_on and ui.party_on:Get()) or auth.remote_search) then
			Log.Write(string.format("[DC-Party] GC RECV mt=%d size=%s", mt, tostring(msg.size)))
		end
	end
	return true
end

function tg.OnEntityHurt(data)
	if not ui.network:Get() then return end
	if not match.want_hurt then return end
	if not (data and data.damage and data.damage > 0) then return end
	local hero = match.local_hero
	if not hero then return end
	-- Track incoming damage to local hero for Phase 6 death diagnostics (top-3 causes before death),
	-- then return so self/incoming damage is NEVER counted as outgoing damage dealt.
	if data.target and Entity.IsEntity(data.target) then
		if data.target == hero then
			record_incoming_hurt(data, hero)
			if match.boss_cur then
				match.boss_cur.hurt_events = (match.boss_cur.hurt_events or 0) + 1
				match.boss_cur.dmg_taken = (match.boss_cur.dmg_taken or 0) + data.damage
			end
			return
		end
		local ok_st, same = pcall(Entity.IsSameTeam, hero, data.target)
		if ok_st and same and match.stage ~= "bonus_player_battle" then return end
	end
	if not data.source then return end
	local src = data.source
	local mine = (src == hero)
	if not mine and Entity.IsEntity(src) then
		-- Follow ownership chain up to 3 hops (summons, wards, abilities, projectiles, Blade Mail/reflect)
		local cur = src
		for _ = 1, 3 do
			local ok_o, owner = pcall(Entity.GetOwner, cur)
			if not (ok_o and owner and Entity.IsEntity(owner)) then break end
			if owner == hero then mine = true; break end
			cur = owner
		end
	end
	if mine then
		match.hurt_dmg = (match.hurt_dmg or 0) + data.damage
		local bc,target=match.boss_cur,data.target
		if not bc then return end
		bc.hurt_events=(bc.hurt_events or 0)+1
		bc.encounter_dmg=(bc.encounter_dmg or 0)+data.damage
		if not (target and Entity.IsEntity(target) and Entity.IsNPC(target)) then return end
		local ok,name=pcall(NPC.GetUnitName,target)
		if not ok or not name or name=="" then return end
		if name~=bc.raw_name and not (shared.is_stage_boss and shared.is_stage_boss(target,name)) then
			bc.add_dmg=(bc.add_dmg or 0)+data.damage
			return
		end
		if name~=bc.raw_name then bc.coboss=name:gsub("^npc_dota_", ""):gsub("^dark_carnival_", "") end
		bc.dmg_dealt=(bc.dmg_dealt or 0)+data.damage
		if src~=hero or data.ability then return end
		local valid,gt=pcall(GameRules.GetGameTime)
		if not valid or type(gt)~="number" then return end
		bc.last_hit_gt,bc.hits=gt,(bc.hits or 0)+1
		-- An arrow already in flight at dodge end must not start a sample.
		local resume=shared.dodge_resume_at
		if resume and resume~=bc.last_resume and shared.last_attack_t and shared.last_attack_t>=resume
			and shared.last_attack_t<=gt and gt>=resume and gt-resume<=5 then
			bc.last_resume=resume
			bc.resume_count=(bc.resume_count or 0)+1
			bc.resume_total=(bc.resume_total or 0)+(gt-resume)
		end
	end
end

function tg.OnUpdate()
	if not ui.network:Get() then return end
	local t = os.clock()
	if match.active and match.local_hero then
		boss_stats_tick(match.local_hero, t)
	end
	if t < match.next_snap then return end
	match.next_snap = t + 0.5
	if not (Engine and Engine.IsInGame and Engine.IsInGame() and Engine.GetLevelNameShort() == "camp") then
		match.want_hurt = false
		match.local_hero = nil
		return
	end
	match.active = true

	local ok_st, st = pcall(GameRules.GetGameState)
	if ok_st and st == STATE_IN_PROGRESS then
		local ok_gt, gt = pcall(GameRules.GetGameTime)
		if not match.saw_in_progress then
			match.saw_in_progress = true
			match.start_wall = t
			if ok_gt and type(gt) == "number" then match.start_gt = gt end
		elseif ok_gt and type(gt) == "number" and match.start_gt and gt > match.start_gt then
			local pt = gt - match.start_gt
			if pt > (match.max_play_time or 0) then match.max_play_time = pt end
		end
	end
	local dt_now = read_dota_duration()
	if dt_now > (match.max_dota_time or 0) then match.max_dota_time = dt_now end
	if match.match_id == 0 and GameRules and GameRules.GetMatchID then
		local ok_m, mid = pcall(GameRules.GetMatchID)
		if ok_m and mid and mid ~= 0 then match.match_id = mid end
	end
	if (match.diff == 0 or not match.diff_hud) and STATS and STATS.read_difficulty then
		local d_val = tonumber(STATS.read_difficulty()) or 0
		if d_val > 0 then
			match.diff = d_val
			if STATS._diff_from_hud then
				match.diff_hud=true
				Log.Write(string.format("[DC-TG] HUD подтвердил сложность %d (матч %s)",d_val,tostring(match.match_id)))
			end
		end
	end
	if shared.run_stage and shared.run_stage ~= "" then
		match.stage = shared.run_stage
	end

	local hero = Heroes.GetLocal()
	if hero and Entity.IsEntity(hero) then
		match.local_hero = hero
		match.want_hurt = true
		local ok_hn, hname = pcall(NPC.GetUnitName, hero)
		if ok_hn and type(hname) == "string" and hname ~= "" then match.hero = hname end
		local alive_now = Entity.IsAlive(hero) == true
		if match.was_alive == true and not alive_now then
			local stg = tostring(match.stage or ""):lower()
			if not stg:find("^bonus_") then
				match.real_deaths = (match.real_deaths or 0) + 1
				capture_death_diag(hero)
			end
		end
		match.was_alive = alive_now
		if t >= (match.next_aura_scan or 0) then
			match.next_aura_scan = t + 5.0
			scan_team_auras(hero)
		end
	else
		match.local_hero = nil
		match.want_hurt = false
	end

	local lp = Players and Players.GetLocal and Players.GetLocal() or nil
	if lp then
		if Player.GetTeamPlayer then
			local ok_tp, tp = pcall(Player.GetTeamPlayer, lp)
			if ok_tp and type(tp) == "table" then
				if type(tp.hero_damage) == "number" and tp.hero_damage > match.tp_dmg then match.tp_dmg = tp.hero_damage end
				if type(tp.healing) == "number" and tp.healing > match.healing then match.healing = tp.healing end
				if type(tp.networth) == "number" and tp.networth > match.networth then match.networth = tp.networth end
				if type(tp.lasthit_count) == "number" and tp.lasthit_count > (match.lasthits or 0) then match.lasthits = tp.lasthit_count end
			end
		end
		if Player.GetTeamData then
			local ok_td, td = pcall(Player.GetTeamData, lp)
			if ok_td and type(td) == "table" then
				match.kills = td.kills or match.kills
				match.deaths = td.deaths or match.deaths
				match.assists = td.assists or match.assists
			end
		end
	end

	if #match.teammates == 0 and Players and Players.GetAll and Player.GetPlayerData then
		local ok_all, plist = pcall(Players.GetAll)
		if ok_all and type(plist) == "table" then
			local mates = {}
			for _, p in ipairs(plist) do
				if p ~= lp then
					local ok_pd, pd = pcall(Player.GetPlayerData, p)
					if ok_pd and type(pd) == "table" and pd.PlayerName and pd.PlayerName ~= "" then
						mates[#mates + 1] = pd.PlayerName
					end
				end
			end
			if #mates > 0 then match.teammates = mates end
		end
	end
end

-- Only explicit outcomes count. A disconnect or the post-game state
-- alone says nothing about which side won.
function tg.resolve_result(safe, pg, mid, cleared, captured, lobby)
	if safe then return "safe_leave" end
	if pg.dc_result and pg.pg_mid and pg.pg_mid == tostring(mid) and tonumber(mid) ~= 0 then
		return pg.dc_result
	end
	if cleared then return "win" end
	return lobby or captured or pg.dc_result or pg.outcome or "unknown"
end

function tg.OnFrame()
	if not ui.network:Get() then return end
	local t = os.clock()
	if ui.bug_key and ui.bug_key.IsPressed and ui.bug_key:IsPressed() and not shared.input_captured() then
		send_bug_report("keybind")
	end
	-- Delayed post-game dashboard reader (after disconnect, DotaDashboard shows the Dark Carnival summary screen!)
	if not ui.log_matches:Get() then match.pending_post = nil; return end
	local pp = match.pending_post
	if pp then
		if t >= (pp.next_scan or 0) then
			pp.next_scan = t + 0.85
			local _, _, pname = get_steam_info()
			local exp_diff = (pp.snap.diff_hud and tonumber(pp.snap.diff) or 0)
			local exp_dur = math.max(pp.snap.max_play_time or 0, pp.snap.max_dota_time or 0)
			local pg = read_post_game_ui(pp.snap.hero, pname, pp.snap.match_id, exp_diff, exp_dur)
			local exact_mid = (pp.snap.match_id and pp.snap.match_id ~= 0 and pg.pg_mid == tostring(pp.snap.match_id))
			local fresh_ok = exact_mid or (t >= (pp.min_accept_t or 0))
			local got_good = fresh_ok and (
				(pg.has_col and (pg.has_dmg or pg.has_kills or pg.has_gold))
				or (exact_mid and pg.has_dc_pg and pg.outcome ~= nil and pg.dur > 0)
			)
			if (got_good and (pg.outcome or pp.snap.in_game_outcome or pp.final_boss_killed or pp.safe_leave)) or t >= pp.deadline then
				local lob_o = nil
				if match.lobby_outcome then
					local pmid = tostring(pp.snap.match_id or "")
					if pmid == "" or pmid == "0" or match.lobby_outcome_mid == "" or match.lobby_outcome_mid == pmid then
						lob_o = match.lobby_outcome
					end
				end
				local outcome = tg.resolve_result(pp.safe_leave, pg, pp.snap.match_id,
					pp.final_boss_killed, pp.snap.in_game_outcome, lob_o)
				match.pending_post = nil
				send_match_log(outcome, pg, pp.snap)
			end
		end
		return
	end
	if match.logged or not match.saw_in_progress then return end
	if t < match.next_post_scan then return end
	match.next_post_scan = t + 0.85
	if not (Engine and Engine.IsInGame and Engine.IsInGame() and Engine.GetLevelNameShort() == "camp") then return end

	local ok_st, st = pcall(GameRules.GetGameState)
	local state = ok_st and st or 0
	local ok_et, et = pcall(GameRules.GetGameEndTime)
	local end_t = (ok_et and type(et) == "number") and et or 0
	if state == STATE_POST_GAME or (end_t > 1 and state ~= STATE_IN_PROGRESS) then
		match.post_seen_at = match.post_seen_at or t
		match.was_post_game = true
		-- Immediately capture authoritative engine/HUD outcome (RadiantWin/DireWin, LobbyJSON, m_nGameWinner)
		-- BEFORE fast post-game disconnect fires!
		local eng_o = read_engine_outcome(true)
		if eng_o then match.in_game_outcome = eng_o end
		local _, _, pname = get_steam_info()
		local exp_diff = (match.diff_hud and tonumber(match.diff) or 0)
		local exp_dur = math.max(match.max_play_time or 0, match.max_dota_time or 0)
		local pg = read_post_game_ui(match.hero, pname, match.match_id, exp_diff, exp_dur)
		if pg.dc_result and pg.pg_mid == tostring(match.match_id) then match.in_game_outcome = pg.dc_result end
		local waited = t - match.post_seen_at
		-- Do NOT fire prematurely while still in-game before disconnect opens DotaDashboard's DOTAPostGameDarkCarnival!
		-- Only send in-game immediately if we actually parsed PostGame stats (pg.has_col and pg.dmg > 0), or after 45s AFK on end screen.
		local outcome = tg.resolve_result(shared.tg_safe_leave, pg, match.match_id,
			shared.match_final_clear or shared.final_boss_killed, match.in_game_outcome, match.lobby_outcome)
		if outcome ~= "unknown" and ((pg.has_col and pg.dmg > 0) or waited >= 45.0) then
			send_match_log(outcome, pg)
		end
	else
		match.post_seen_at = nil
	end
end

-- Сервер подбирает состав. Вступление и поиск подтверждает клиент Dota.
function gc_party.live_status(tag,action,server_size,target,stopped)
	local live=read_party_snapshot()
	if not stopped then
		if live.state=="FINDING_MATCH" then
			tag=language_code=="ru" and "Dota ищет матч" or "Dota is finding a match"
		elseif live.size<target and (action=="accept_invite"
			or (action=="wait_in_pool" and gc_party.waiting_for_invite(os.clock()))) then
			tag=language_code=="ru" and "Ждём приглашение Dota" or "Waiting for Dota invite"
		elseif live.size<target and (server_size>=target or action=="ready_to_queue" or action=="ready") then
			tag=language_code=="ru" and "Ждём входа игроков" or "Waiting for players to join"
		end
	end
	return string.format(S.party_fmt,live.size,target,tag)
end

local key_poll_t = 0
local was_in_game = false
function tg.OnUpdateEx()
	local t = os.clock()
	if not ui.network:Get() then
		gc_party.tick_auto_accept_restore(t)
		return
	end
	if not init_verified then
		init_verified = true
		if scope.trim(ui.key:Get()) ~= "" and get_base_url() ~= "" then
			verify_key(true)
		end
	end
	if key_debounce_t == 0 and t >= key_poll_t then
		key_poll_t = t + 1.0
		local cur_k = get_tg_key()
		if cur_k ~= "" and cur_k ~= auth.last_key and cur_k:match("^DC%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x$") then
			verify_key(false)
		end
	end
	if key_debounce_t > 0 and t >= key_debounce_t then
		key_debounce_t = 0
		local cur_k = get_tg_key()
		if cur_k == "" or cur_k ~= auth.last_key then
			verify_key(false)
		end
	end
	-- Restore Umbrella Auto Accept after temporary pause & react immediately if party queued non-Event (All Pick / Turbo / Ranked)
	if gc_party.tick_auto_accept_restore then gc_party.tick_auto_accept_restore(t) end
	if gc_party.pending_wrong_action then
		local pwa = gc_party.pending_wrong_action
		gc_party.pending_wrong_action = nil
		if gc_party.is_auto_party_active and gc_party.is_auto_party_active() then
			gc_party.handle_wrong_queue(pwa.mode, pwa.leader, pwa.from_lobby)
		end
	end
	if gc_party.scan_dashboard_wrong_queue then gc_party.scan_dashboard_wrong_queue(t) end
	-- Auto-decline incoming GC party invites while already in a match (when Auto Party Finder is enabled)
	if gc_party.pending_decline_pid then
		local dpid = gc_party.pending_decline_pid
		gc_party.pending_decline_pid = nil
		if Engine and Engine.IsInGame and Engine.IsInGame() == true and ((ui.party_on:Get() == true) or auth.remote_search) then
			gc_party.decline_invite(dpid)
		end
	end
	-- Immediate local recovery when GC 8055 reports a party member is already in-game / in-lobby
	if gc_party.pending_in_game_culprits then
		local ig_c = gc_party.pending_in_game_culprits
		gc_party.pending_in_game_culprits = nil
		local in_g_c = Engine and Engine.IsInGame and Engine.IsInGame() == true
		if not in_g_c and ((ui.party_on:Get() == true) or auth.remote_search) then
			local my_sid_c = get_steam_info()
			local am_ldr = gc_party.leader_id ~= nil and gc_party.leader_id ~= "" and tostring(gc_party.leader_id) == my_sid_c
			if am_ldr then
				for _, cid in ipairs(ig_c) do
					if tostring(cid) ~= my_sid_c then
						gc_party.kick_member(cid, "gc8055_in_game")
						gc_party.avoid_peers[tostring(cid)] = os.clock() + 90.0
					end
				end
			else
				for _, cid in ipairs(ig_c) do
					if tostring(cid) ~= my_sid_c then
						gc_party.avoid_peers[tostring(cid)] = os.clock() + 90.0
					end
				end
				leave_party()
			end
		end
	end
	local in_game = Engine and Engine.IsInGame and Engine.IsInGame() == true
	-- Trigger immediate sync on BOTH entering and exiting a match so the hub never matches an in-game player!
	if was_in_game ~= in_game then
		invalidate_party_sync()
		next_sync_t = 0
		if in_game then
			auth.want_accept_from = nil
			gc_party.pending_accept_pid = nil
		end
	end
	was_in_game = in_game
	if in_game then
		if access.queue or access.report or next(access.limits) or next(access.rejected) then
			access.limits, access.rejected, access.queue, access.next_refresh = {}, {}, nil, 0
			access.report, access.badge_at = nil, nil
		end
	elseif access.dirty or t >= next_sync_t or gc_party.force_sync or
		(not access.report and gc_party.is_auto_party_active() and t >= (access.badge_at or 0)) then
		check_party_access(t)
		update_search_settings(selected_difficulty(), get_target_size())
		if aq_state.last_set and gc_party.is_auto_party_active() and gc_party.state ~= "IN_MATCH"
			and (#gc_party.members < get_target_size() or gc_party.leader_id ~= get_steam_info())
			and (gc_party.roster or gc_party.force_sync) then
			apply_auto_queue(false, nil, "изменился состав группы")
		end
	end
	tick_outgoing_invites(t, in_game)
	if auth.want_accept_from and not gc_party.waiting_for_invite(t) then
		if not in_game and #gc_party.members<2 and t>(auth.want_accept_until or 0) then
			Log.Write("[DC-Party] Вход в пати не подтверждён за 12 с, запрашиваем актуальный состав")
			gc_party.force_sync=true
		end
		gc_party.clear_expected()
	end
	if gc_party.pending_accept_pid and (gc_party.pending_accept_pid ~= act_cd.accept_pid or t >= act_cd.accept) then
		accept_party_invite()
	end
	-- Trigger immediate sync when GC party membership changed (e.g. just joined 2/2 or 2/4!)
	if gc_party.force_sync then
		gc_party.force_sync = nil
		next_sync_t = 0
	end
	if t < next_sync_t then return end
	local active_search = (ui.party_on:Get() == true) or auth.remote_search
	local in_party_now = #gc_party.members >= 2
	next_sync_t = t + (in_game and (active_search and (in_party_now and 18.0 or 45.0) or 90.0) or (active_search and 6.0 or 45.0))

	local key = get_tg_key()
	if key == "" or get_base_url() == "" then return end
	if key_debounce_t > 0 or (not ui.party_on:Get() and not auth.verified) then return end

	local sid, aid, pname = get_steam_info()
	if sid == "" then return end

	if not in_game and active_search then get_client_version() end
	local snap = read_party_snapshot()
	local aq_on = false
	local aqw = get_aq_widget()
	if aqw then
		local ok_aq, v = pcall(aqw.Get, aqw)
		if ok_aq then aq_on = (v == true) end
	end

	local cur_diff = selected_difficulty()
	local report = not in_game and active_search and access.report or nil
	if report and report.steam_id ~= sid then report = nil end
	local cur_tsz = get_target_size()
	local ui_ov = auth.ui_override
	auth.ui_override = false

	local avoid_list = gc_party.get_avoid_list and gc_party.get_avoid_list() or {}
	local now_u = os.time()
	local mm_ban_until = (gc_party.self_mm_ban_until and gc_party.self_mm_ban_until > now_u) and gc_party.self_mm_ban_until or nil
	local qf_payload = nil
	if gc_party.queue_fail then
		if (t - (gc_party.queue_fail.ts or 0)) <= 90.0 then
			qf_payload = {
				result = gc_party.queue_fail.result,
				error_token = gc_party.queue_fail.error_token,
				debug_message = gc_party.queue_fail.debug_message,
				culprits = gc_party.queue_fail.culprits,
				metadata = gc_party.queue_fail.metadata,
				in_game_blocker = gc_party.queue_fail.in_game_blocker == true,
				party_id = gc_party.queue_fail.party_id,
				leader_id = gc_party.queue_fail.leader_id,
				age_sec = math.max(0, math.floor(t - (gc_party.queue_fail.ts or t))),
			}
		else
			gc_party.queue_fail = nil
		end
	end
	gc_party.sync_seq = (gc_party.sync_seq or 0) + 1
	local seq, revision = gc_party.sync_seq, gc_party.revision
	post_json("/api/party/sync", {
		key = key,
		steam_id = sid,
		account_id = aid,
		persona_name = pname,
		in_game = in_game,
		ui_state = in_game and "in_game" or "menu",
		want_search = ui.party_on:Get() == true,
		ui_override = ui_ov,
		difficulty = cur_diff,
		difficulty_access = report,
		target_size = cur_tsz,
		auto_queue_on = aq_on,
		avoid_steam_ids = (#avoid_list > 0) and avoid_list or nil,
		mm_ban_until = mm_ban_until,
		queue_fail = qf_payload,
		party = snap,
		hero = match.hero,
	}, function(ok, resp)
		if not (ok and type(resp) == "table") then return end
		if revision ~= gc_party.revision or seq <= (gc_party.applied_seq or 0)
			or os.clock() - t >= 15 or key ~= get_tg_key() then return end
		gc_party.applied_seq = seq
		if sid ~= get_steam_info() or cur_tsz ~= get_target_size() or cur_diff ~= selected_difficulty()
			or (tonumber(resp.difficulty) or cur_diff) ~= cur_diff or (not in_game and active_search and report ~= access.report) then
			next_sync_t = 0
			return
		end
		if resp.remote_leave_seq and resp.remote_leave_seq > act_cd.last_leave_seq then
			if act_cd.last_leave_seq > 0 then
				leave_party()
			end
			act_cd.last_leave_seq = resp.remote_leave_seq
		end
		local psz = tonumber(resp.party_size) or snap.size or 1
		local tsz = tonumber(resp.target_size) or cur_tsz
		local pool_same = tonumber(resp.pool_same_diff) or tonumber(resp.pool_searching) or 0
		local raw_act = tostring(resp.action or "OK")
		local tag = raw_act
		if resp.remote_search == 0 and ui.party_on:Get() then
			tag = S.ptags.tg_stop
		elseif raw_act == "difficulty_unverified" then
			tag = string.format(language_code == "ru" and "D%d не подтверждена. Откройте значок сложности в Dota"
				or "D%d unconfirmed. Open the difficulty badge in Dota", cur_diff)
		elseif raw_act == "search" or raw_act == "searching" or raw_act == "wait_in_pool" then
			tag = string.format(S.queue_fmt, S.ptags.search, pool_same, tonumber(resp.difficulty) or cur_diff)
		elseif raw_act == "wait_more" then
			tag = string.format(S.more_fmt, S.ptags.more, math.max(1, tsz - psz))
		elseif raw_act == "idle" then tag = S.ptags.idle
		elseif raw_act == "invite_members" then tag = S.ptags.invite
		elseif raw_act == "accept_invite" then tag = S.ptags.accept
		elseif raw_act == "wait_party_leader" then tag = S.ptags.wait
		elseif raw_act == "leave_party" then tag = S.ptags.leave
		elseif raw_act == "kick_members" then tag = S.ptags.kick or S.ptags.leave
		elseif raw_act == "mm_banned" then tag = S.ptags.mm_banned
		elseif raw_act == "ready" or raw_act == "ready_to_queue" then tag = S.ptags.ready end
		if not ui.party_on:Get() and resp.remote_search ~= 1 and raw_act == "idle" then
			auth.party_txt = nil
		else
			auth.party_txt=gc_party.live_status(tag,raw_act,psz,cur_tsz,resp.remote_search==0)
		end
		render_status()

		auth.remote_search = (resp.remote_search == 1)
		local party_active = auth.remote_search or (resp.remote_search ~= 0 and ui.party_on:Get() == true)
		if auth.was_party_active and not party_active then
			reset_party_search()
			apply_auto_queue(false, nil, resp.remote_search == 0 and "стоп из ТГ" or "авто-поиск пати выключен")
		end
		auth.was_party_active = party_active
		if not in_game and party_active then
			local now_t = os.clock()
			if raw_act == "invite_members" or raw_act == "accept_invite" or raw_act == "wait_more" or raw_act == "leave_party" or raw_act == "kick_members" then
				next_sync_t = math.min(next_sync_t, now_t + 2.5)
			elseif raw_act == "ready_to_queue" or raw_act == "wait_party_leader" or (raw_act == "wait_in_pool" and pool_same <= 1) then
				next_sync_t = math.max(next_sync_t, now_t + 8.0)
			end
		end
		local n_tgt = (type(resp.targets) == "table") and #resp.targets or 0
		local sync_sig = string.format("%s|%d/%d|t=%d|from=%s|act=%s", raw_act, psz, tsz, n_tgt, tostring(resp.from_steam_id or ""), tostring(party_active))
		if party_active and sync_sig ~= auth.last_sync_sig then
			auth.last_sync_sig = sync_sig
			Log.Write(string.format("[DC-Party] Sync: action=%s party=%d/%d diff=%d targets=%d%s",
				raw_act, psz, tsz, tonumber(resp.difficulty) or cur_diff, n_tgt,
				resp.from_steam_id and (" from=" .. tostring(resp.from_steam_id)) or ""))
		end
		if not in_game and party_active then
			if (Engine and Engine.IsInGame and Engine.IsInGame()) or check_party_access(os.clock())
				or cur_diff ~= selected_difficulty() then
				auth.want_accept_from = nil
				return
			end
			gc_party.invite_action(raw_act,resp,os.clock())
			if gc_party.waiting_for_invite(os.clock()) then
				next_sync_t=math.min(next_sync_t,os.clock()+2.5)
			end
			if resp.manage_auto_queue then
				if resp.auto_queue == true then
					local live = read_party_snapshot()
					if not live.is_leader or live.size ~= cur_tsz or tsz ~= cur_tsz or raw_act=="accept_invite" then
						apply_auto_queue(false, nil, "состав не готов")
						next_sync_t = math.min(next_sync_t, os.clock() + 2.5)
						return
					end
				end
				apply_auto_queue(resp.auto_queue == true, tonumber(resp.difficulty) or cur_diff)
			end
			-- Kick any in-game / blocked member still sitting inside our Dota party if we are the leader
			if type(resp.kick_steam_ids) == "table" and #resp.kick_steam_ids > 0 then
				for _, ksid in ipairs(resp.kick_steam_ids) do
					if ksid and tostring(ksid) ~= "" then
						gc_party.kick_member(ksid, "hub_in_game_kick")
					end
				end
			end
			if raw_act == "leave_party" then
				auth.want_accept_from = nil
				leave_party()
			elseif raw_act == "kick_members" then
				auth.want_accept_from = nil
			elseif raw_act == "invite_members" and type(resp.targets) == "table" then
				auth.want_accept_from = nil
				for _, tgt in ipairs(resp.targets) do
					if tgt.steam_id then
						send_party_invite(tgt.steam_id, tgt.account_id or "")
					end
				end
			end
		elseif in_game and party_active and raw_act == "leave_party" and resp.in_game_leave == true then
			-- Mixed party: we are in a match while party mates are in menu searching -> leave ONLY the party (GC 4505)
			-- without leaving our active match, so menu teammates can queue cleanly!
			auth.want_accept_from = nil
			leave_party()
			next_sync_t = math.min(next_sync_t, os.clock() + 5.0)
		else
			auth.want_accept_from = nil
		end
	end, "dc_party_sync")
end

function tg.OnGameEnd()
	if match.boss_cur then
		finalize_boss_stats(shared.boss_killed == true or shared.final_boss_killed == true)
	end
	if ui.network:Get() and ui.log_matches:Get() and match.saw_in_progress and not match.logged then
		-- One final authoritative engine/HUD outcome probe right as match ends (before entities/HUD tear down)
		local eng_o = read_engine_outcome(true)
		local ig_out = match.in_game_outcome or eng_o or match.lobby_outcome
		-- Snapshot match telemetry and wait in Main Menu so DotaDashboard's DOTAPostGameDarkCarnival screen can be read!
		local snap = {
			match_id = match.match_id,
			start_gt = match.start_gt,
			start_wall = match.start_wall,
			max_dota_time = match.max_dota_time,
			max_play_time = match.max_play_time,
			hero = match.hero,
			diff = match.diff,
			diff_hud = match.diff_hud,
			stage = match.stage,
			in_game_outcome = ig_out,
			death_stage = match.death_stage,
			death_cause = match.death_cause,
			unused_saves = match.unused_saves,
			death_log = match.death_log,
			team_auras = match.team_auras,
			boss_stats = match.boss_stats,
			hurt_dmg = match.hurt_dmg,
			tp_dmg = match.tp_dmg,
			healing = match.healing,
			kills = match.kills,
			lasthits = match.lasthits,
			deaths = match.deaths,
			real_deaths = match.real_deaths,
			assists = match.assists,
			networth = match.networth,
			teammates = match.teammates,
		}
		match.pending_post = {
			snap = snap,
			safe_leave = shared.tg_safe_leave == true,
			final_boss_killed = shared.match_final_clear == true or shared.final_boss_killed == true,
			min_accept_t = os.clock() + 1.8,
			deadline = os.clock() + 24.0,
			next_scan = os.clock() + 0.55,
		}
	end
	reset_match()
	next_sync_t = 0
	if ui.party_on:Get() and ui.manage_aq:Get() then
		apply_auto_queue(false)
	end
end

return tg
end
