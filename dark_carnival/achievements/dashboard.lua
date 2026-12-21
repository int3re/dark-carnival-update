return function(scope)
local use, find_widget, routines = scope.use, scope.find_widget, scope.routines

local ach_mod = {}

local protobuf = use("protobuf")
local JSON = use("assets.JSON")
local net = use("assets.dc_net")
local PAGES = use("assets.dc_menu")
local shared = use("assets.dc_shared")
local ACH = use("assets.dc_ach")

local TEXT = {
	en = {
		group = "Achievements",
		souvenirs = "Farm Souvenirs",
		souvenirs_tip = "Prefers new souvenirs in dialogs. Paid offers also require Achievement purchases.\nFalls back to normal best-pick when all offered souvenirs are already collected.",
		relics = "Achievement purchases → Shop / Auto-buy",
		relics_tip = "Progress is tracked even when achievement purchases are off.",
		diff5 = "Diff 5+ Hero Rotation",
		diff5_tip = "Auto-Pick only selects unlocked heroes that haven't beaten Difficulty 5 (Puppet King) yet.",
		diff5_buy = "Auto-Buy Diff 5+ Heroes",
		diff5_buy_tip = "Unlocks the next eligible hero for 100 Cogs when no open hero needs a Difficulty 5 clear. Saves Cogs until the eligible roster is complete.",
		diff5_warn = "[!] Select Difficulty 5 in game",
		dump = "Sync Achievements (GC)",
		dump_tip = "Instantly syncs Souvenirs (186), Relics (22) and Diff 5+ Heroes (31) directly from Dota GC (no Panorama needed).",
		status_sr = "Souv: %d/186 · Rel: %d/22",
		status_d5 = "Diff 5+ wins: %d/31",
		pending_fmt = " (+%d)",
	},
	ru = {
		group = "Достижения",
		souvenirs = "Собирать сувениры",
		souvenirs_tip = "В диалогах выбирает новые сувениры. Для платных предложений включите покупки для достижений.\nЕсли все предложенные уже собраны — работает обычная логика.",
		relics = "Покупки для достижений → Лавка / Автозакупка",
		relics_tip = "Прогресс сохраняется и при отключённой закупке.",
		diff5 = "Герои для сложности 5+",
		diff5_tip = "Авто-пик пропускает героев с победой на 5+. Если подходящих героев нет, доступен ручной выбор.",
		diff5_buy = "Покупать героев для 5+",
		diff5_buy_tip = "Открывает героя за 100 шестерёнок, когда свободных героев без победы на сложности 5 не осталось. Покупка уровней ждёт завершения прохождений за подходящих героев.",
		diff5_warn = "[!] Выберите 5-ю сложность в игре",
		dump = "Обновить прогресс",
		dump_tip = "Мгновенно синхронизирует сувениры (186), реликвии (22) и 5+ героев (31) напрямую с GC Доты без Панорамы.",
		status_sr = "Сувениры %d/186 · Реликвии %d/22",
		status_d5 = "Победы 5+: %d/31",
		pending_fmt = " (+%d)",
	},
}

local language_setting = find_widget("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local language_code = language_name and language_name:match("%a+")
local S = TEXT[language_code] or TEXT.en

local ach_group = PAGES.group(PAGES.pick, "Achievements")
ach_group:ForceLocalization(S.group)

-- Hide legacy widgets on hot-reload
for _, old_w in ipairs({"Diff 5 Reminder", "Dump Achievements", "Farm Relics"}) do
	local ow = ach_group:Find(old_w)
	if ow and ow.Visible then pcall(ow.Visible, ow, false) end
end

local ui = {}
PAGES.ach_ui=ui
ui.souvenirs = ach_group:Find("Farm Souvenirs") or ach_group:Switch("Farm Souvenirs", false, "\u{f06b}")
ui.souvenirs:ForceLocalization(S.souvenirs)
ui.souvenirs:ToolTip(S.souvenirs_tip)

ui.relics = ach_group:Find("Achievement Shop Hint") or ach_group:Label("Achievement Shop Hint")
ui.relics:ForceLocalization(S.relics)
ui.relics:ToolTip(S.relics_tip)

ui.diff5 = ach_group:Find("Diff 5 Hero Order") or ach_group:Switch("Diff 5 Hero Order", false, "\u{f521}")
ui.diff5:ForceLocalization(S.diff5)
ui.diff5:ToolTip(S.diff5_tip)

local diff5_gear = ui.diff5:Gear("Diff 5 Settings")
ui.diff5_buy = diff5_gear:Find("Auto-Buy Diff5 Heroes") or diff5_gear:Switch("Auto-Buy Diff5 Heroes", true, "\u{f09c}")
ui.diff5_buy:ForceLocalization(S.diff5_buy)
ui.diff5_buy:ToolTip(S.diff5_buy_tip)

ui.status = ach_group:Find("Achievement Progress") or ach_group:Label("Achievement Progress")
pcall(function() ui.status:ForceLocalization(string.format(S.status_sr, 0, 0)) end)

ui.status_d5 = ach_group:Find("Achievement Diff5 Progress") or ach_group:Label("Achievement Diff5 Progress")
pcall(function() ui.status_d5:ForceLocalization(string.format(S.status_d5, 0)) end)

ui.diff5_warn = ach_group:Find("Diff5 Warning") or ach_group:Label("Diff5 Warning")
pcall(function() ui.diff5_warn:ForceLocalization(S.diff5_warn) end)

ui.dump = ach_group:Find("Scan Achievements") or ach_group:Button("Scan Achievements", function() end)
ui.dump:Icon("\u{f002}")
ui.dump:ForceLocalization(S.dump)
ui.dump:ToolTip(S.dump_tip)

local function sync_modes()
	ACH.mode_souvenirs = ui.souvenirs:Get() == true
	ACH.mode_diff5 = ui.diff5:Get() == true
	ACH.mode_diff5_autobuy = ui.diff5_buy and (ui.diff5_buy:Get() == true) or false
	if ui.diff5_warn and ui.diff5_warn.Visible then
		pcall(ui.diff5_warn.Visible, ui.diff5_warn, ACH.mode_diff5)
	end
end

local last_sig = ""
local function refresh_status()
	local sv, rl, h5, pend = ACH.counts()
	local d5_flag = ACH.mode_diff5 and "1" or "0"
	local sig = string.format("%d:%d:%d:%d:%s", sv, rl, h5, pend, d5_flag)
	if sig ~= last_sig then
		last_sig = sig
		local sr_txt = string.format(S.status_sr, sv, rl)
		if pend > 0 then sr_txt = sr_txt .. string.format(S.pending_fmt, pend) end
		pcall(function() ui.status:ForceLocalization(sr_txt) end)
		pcall(function() ui.status_d5:ForceLocalization(string.format(S.status_d5, h5)) end)
		if ui.diff5_warn and ui.diff5_warn.Visible then
			pcall(ui.diff5_warn.Visible, ui.diff5_warn, ACH.mode_diff5)
		end
	end
end

local function ask_gc_event_points(force)
	if ACH and ACH.request_gc_sync then
		ACH.request_gc_sync(force == true)
	end
end

ui.souvenirs:SetCallback(function() sync_modes() end)
ui.diff5:SetCallback(function()
	sync_modes()
	local pm = PAGES.find(PAGES.pick, "Hero Select", "Pick Mode v2")
	if pm and pm.Get and pm.Set then
		if ACH.mode_diff5 and pm:Get() ~= 3 and pm:Get() ~= 7 then
			pcall(pm.Set, pm, 3)
		elseif (not ACH.mode_diff5) and (pm:Get()==3 or pm:Get()==7) then
			pcall(pm.Set, pm, 0)
		end
	end
end)
ui.diff5_buy:SetCallback(function() sync_modes() end)

ui.dump:SetCallback(function()
	sync_modes()
	ask_gc_event_points(true)
	if ACH and ACH.capture_live_tooltip then ACH.capture_live_tooltip(true) end
	Log.Write("[DC-Ach] Запрошена мгновенная синхронизация достижений с GC (7387 + 9143) + сканирование тултипов...")
	refresh_status()
end)

sync_modes()
refresh_status()

local next_scan_t, next_inv_t, next_gc_ask_t = 0, 0, 0
local stats_attempts = 0

function ach_mod.OnGCMessage(msg)
	if not (msg and msg.binary_buffer_recv and protobuf and protobuf.decodeToJSON) then
		return true
	end
	local mt = tonumber(msg.msg_type)
	if mt == 9144 then
		local ok, js = pcall(protobuf.decodeToJSON, "CMsgClientToGCDarkCarnivalGetPlayerStatsResponse", msg.binary_buffer_recv, msg.size)
		if ok and type(js) == "string" and JSON and JSON.decode then
			local okd, tbl = pcall(JSON.decode, JSON, js)
			if okd and type(tbl) == "table" then
				ACH.on_gc_player_stats(tbl)
				refresh_status()
			end
		end
	end
	return true
end

function ach_mod.OnFrame()
	local t = os.clock()
	if t < next_scan_t then return end
	next_scan_t = t + 1.2
	sync_modes()
	if not (ACH.mode_souvenirs or ACH.mode_relics or ACH.mode_diff5 or (routines.play_switch and routines.play_switch:Get())) then return end
	local in_game = Engine and Engine.IsInGame and Engine.IsInGame() == true
	if t >= next_gc_ask_t and stats_attempts < 3 then
		stats_attempts = stats_attempts + 1
		next_gc_ask_t = t + 6
		ask_gc_event_points(false)
		if ACH.gc_ready and ACH.gc_ready.stats then stats_attempts = 3 end
	end
	-- Passive tooltip scanner in Main Menu (backup if GC 9144 hasn't responded yet!)
	if not in_game and ACH and ACH.capture_live_tooltip then
		ACH.capture_live_tooltip(false)
	end
	refresh_status()
end

function ach_mod.OnUpdate()
	local t = os.clock()
	if t < next_inv_t then return end
	next_inv_t = t + 1.5
	if not (Engine and Engine.IsInGame and Engine.IsInGame() and Engine.GetLevelNameShort() == "camp") then return end
	local hero = Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then return end
	if shared.boss_killed or (shared.round_num or 0) >= 5 then
		local had_pend = (next(ACH.pending_souvenirs) ~= nil) or (next(ACH.pending_relics) ~= nil)
		ACH.commit_pending_souvenirs()
		if had_pend then
			next_gc_ask_t = math.min(next_gc_ask_t, t + 4.0)
			stats_attempts = 0
			ACH.gc_ready.stats = false
		end
	end
	for _, slot in ipairs({0, 1, 2, 3, 4, 5, 6, 7, 8, 15, 16}) do
		local it = NPC.GetItemByIndex(hero, slot)
		if it and Entity.IsAbility(it) then
			local ok_n, nm = pcall(Ability.GetName, it)
			if ok_n and type(nm) == "string" then
				if ACH.is_relic(nm) then
					ACH.mark_relic(nm)
				elseif nm:find("^item_dark_carnival_relic_") then
					ACH.mark_pending_souvenir(nm)
				end
			end
		end
	end
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local ok_m, mn = pcall(Modifier.GetName, m)
		if ok_m and type(mn) == "string" and (mn:find("^modifier_item_dark_carnival_relic_") or mn:find("^modifier_dark_carnival_relic_")) then
			ACH.mark_pending_souvenir(mn)
		end
	end
	refresh_status()
end

function ach_mod.OnGameEnd()
	ACH.reset_run()
	-- Force authoritative GC re-sync shortly after match finishes (both 7387 + 9143)
	if ACH.gc_ready then ACH.gc_ready.event, ACH.gc_ready.stats = false, false end
	next_gc_ask_t = os.clock() + 2.5
	stats_attempts = 0
	refresh_status()
end

return ach_mod
end
