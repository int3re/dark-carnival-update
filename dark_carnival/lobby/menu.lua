return function(scope)
local use, integration, find_widget = scope.use, scope.integration, scope.find_widget

-- Act 2 hero select, Ready Up, Strange Exchange upgrades, and fast post-game disconnect.
-- (Match search itself is handled by Umbrella's built-in Auto-Search.)
local autoplay = {}

local ok_pb, protobuf = pcall(use, "protobuf")
if not ok_pb then protobuf = nil end
local ok_js, JSON_MOD = pcall(use, "assets.JSON")
if not ok_js then JSON_MOD = integration("json") end
local PAGES = use("assets.dc_menu")
local STATS = use("assets.dc_stats")
local ACH = use("assets.dc_ach")
local TEAM = use("assets.dc_team")
local shared = use("assets.dc_shared")

--#region Text
local TEXT = {
	en = {
		pick = "Hero Select", auto_pick = "Auto Pick", ready = "Auto Ready",
		pick_tip = "Automatically picks a free, unlocked hero using the selected mode.\nClick the gear icon to tune pick delay and party slot stagger.",
		pick_delay = "Pick Delay",
		pick_delay_tip = "Seconds to wait after Hero Select opens before auto-picking (0 = instant).",
		slot_stagger = "Party Slot Stagger",
		slot_stagger_tip = "Extra delay per party slot (Slot 2 = 1x, Slot 3 = 2x, Slot 4 = 3x) so bots don't collide on the same hero.",
		pick_retry = "Retry Delay",
		pick_retry_tip = "Seconds to wait before trying the next hero if the previous pick didn't go through.",
		pick_mode = "Pick Mode",
		pick_modes = {"List Order", "Role-Balanced (Party)", "Rotate Checked", "Diff 5+ Heroes", "Souvenirs", "Relics", "Souvenirs + Relics", "5+ List + Auto"},
		pick_mode_tip = "List order, party role or rotation use checked heroes. Both 5+ modes skip cleared heroes, even on retries. Souvenirs uses all unlocked heroes missing a hero-specific souvenir, regardless of Hero Priority. Relics matches missing recipes to hero builds. Both combines those goals. 5+ List + Auto checks Hero Priority first, then uses a free unlocked hero suited to the team. Works in solo queue. Shop preferences remain separate.",
		ready_tip = "Clicks Ready once your hero is locked and upgrades are applied.",
		heroes = "Hero Priority", heroes_tip = "Checked heroes form the pool for Auto Pick (order matters in 'List Order' mode).",
		upgrades = "Upgrades", apply = "Auto-Spend Points",
		apply_tip = "Applies the best upgrade path for the picked hero.",
		buy_points = "Buy Points (Cogs)", buy_tip = "Spends Cogs on extra points. Cannot be refunded.",
		unlock = "Unlock Heroes (Cogs)", unlock_tip = "Unlocks the next locked hero in your list (100 Cogs).",
		build = "Preset", build_modes = {"Auto", "Caster", "Right-Click"},
		apply_now = "Apply Now",
		status_points = "points: %d · cogs: %d",
	},
	ru = {
		pick = "Выбор героя", auto_pick = "Автовыбор героя", ready = "Подтверждать готовность",
		pick_tip = "Автоматически выбирает свободного открытого героя по правилам выбранного режима.\nНажми на шестерёнку, чтобы настроить задержку выбора и сдвиг по слоту.",
		pick_delay = "Задержка перед пиком",
		pick_delay_tip = "Сколько секунд ждать после открытия экрана выбора героя перед авто-пиком (0 = сразу).",
		slot_stagger = "Сдвиг по слоту (пати)",
		slot_stagger_tip = "Доп. задержка на каждый слот в пати (2-й = 1x, 3-й = 2x, 4-й = 3x), чтобы боты не тыкали одного героя одновременно.",
		pick_retry = "Пауза между попытками",
		pick_retry_tip = "Сколько секунд ждать перед переходом к следующему герою, если прошлый не пикнулся.",
		pick_mode = "Порядок выбора",
		pick_modes = {"По списку", "Ролевой (пати)", "Ротация из списка", "Герои 5+ (ачивка)", "Сувениры", "Реликвии", "Сувениры + реликвии", "5+ Список + авто"},
		pick_mode_tip = "Список, роли и ротация работают с отмеченными героями. Оба режима 5+ пропускают героев с победой, в том числе при повторном выборе. «Сувениры» берут всех открытых героев с недостающими именными наградами независимо от отметок. Реликвии учитывают совместимость со сборкой. Можно совместить обе цели. В режиме «5+ Список + авто» сначала проверяется ваш список. Если все пройдены, заняты или закрыты, подбирается открытый герой без победы по роли. Работает и с рандомами.",
		ready_tip = "Нажимает «Готов» после выбора героя и прокачки дерева.",
		heroes = "Список героев", heroes_tip = "Отмеченные герои участвуют в авто-пике (порядок сверху вниз важен в режиме «По списку»).",
		upgrades = "Дерево улучшений", apply = "Тратить очки",
		apply_tip = "Автоматически распределяет очки улучшений под выбранного героя.",
		buy_points = "Покупать очки", buy_tip = "Тратит шестерёнки на очки улучшений. Не возвращаются.",
		unlock = "Открывать героев", unlock_tip = "Открывает следующего закрытого героя из списка (100 шестерёнок).",
		build = "Стиль", build_modes = {"Авто", "Маг", "Физ. урон"},
		apply_now = "Применить сейчас",
		status_points = "очки: %d · шестерёнки: %d",
	},
}

local language_setting = find_widget("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local language_code = language_name and language_name:match("%a+")
local S = TEXT[language_code] or TEXT.en
--#endregion

--#region Menu
local function group(name, title)
	local g = PAGES.group(PAGES.pick, name)
	g:ForceLocalization(title)
	return g
end

local ui = {}
PAGES.pick_ui=ui
local pick_group = group("Hero Select", S.pick)
ui.auto_pick = pick_group:Find("Auto Pick") or pick_group:Switch("Auto Pick", true, "\u{f007}")
ui.auto_pick:ForceLocalization(S.auto_pick)
ui.auto_pick:ToolTip(S.pick_tip)
ui.farm = pick_group:Find("Farm Scarce Tickets") or pick_group:Switch("Farm Scarce Tickets", false, "\u{f145}")
ui.farm:ForceLocalization(PAGES.is_ru and "Фармить дефицитные билеты" or "Farm Scarce Tickets")
ui.farm:ToolTip(PAGES.is_ru and "Учитывать сумму билетов героя при выборе и открытии. При равенстве сохраняется текущий порядок. Покупки требуют отдельного разрешения."
	or "Prioritize scarce event tickets. Keep the existing order on ties. Unlocking requires its own permission.")
local pick_gear = ui.auto_pick:Gear("Pick Delay Settings")
ui.pick_delay = pick_gear:Find("Pick Delay") or pick_gear:Slider("Pick Delay", 0, 20, 0, "%ds")
ui.pick_delay:Icon("\u{f017}")
ui.pick_delay:ForceLocalization(S.pick_delay)
ui.pick_delay:ToolTip(S.pick_delay_tip)
ui.slot_stagger = pick_gear:Find("Slot Stagger") or pick_gear:Slider("Slot Stagger", 0, 3000, 600, "%dms")
ui.slot_stagger:Icon("\u{f0c0}")
ui.slot_stagger:ForceLocalization(S.slot_stagger)
ui.slot_stagger:ToolTip(S.slot_stagger_tip)
ui.pick_retry = pick_gear:Find("Pick Retry Delay") or pick_gear:Slider("Pick Retry Delay", 1, 10, 4, "%ds")
ui.pick_retry:Icon("\u{f021}")
ui.pick_retry:ForceLocalization(S.pick_retry)
ui.pick_retry:ToolTip(S.pick_retry_tip)

do
	-- Hide legacy combos cleanly when hot-reloading over older builds
	for _, old_name in ipairs({"Hero Order", "Pick Mode"}) do
		local ow = pick_group:Find(old_name)
		if ow and ow.Visible then pcall(ow.Visible, ow, false) end
	end
end
ui.pick_mode = pick_group:Find("Pick Mode v2") or pick_group:Combo("Pick Mode v2", S.pick_modes, 0)
ui.pick_mode:Icon("\u{f0cb}")
ui.pick_mode:ForceLocalization(S.pick_mode)
ui.pick_mode:ToolTip(S.pick_mode_tip)
ui.diff5_only=pick_group:Find("Diff 5+ Checked Only") or pick_group:Switch("Diff 5+ Checked Only",true)
ui.diff5_only:ForceLocalization(PAGES.is_ru and "5+ · только из списка" or "5+ · Hero Priority only")
ui.diff5_only:ToolTip(PAGES.is_ru and "Исключает неотмеченных героев из выбора и покупки за шестерёнки. Если никто из списка не доступен, выберите героя вручную."
	or "Never select or unlock unchecked heroes for Diff 5+. If none are available, select manually.")
ui.souvenir_pool=pick_group:Find("Souvenir Pool") or pick_group:Label("Souvenir Pool")
ui.souvenir_pool:ForceLocalization(PAGES.is_ru and "Все открытые с неполной коллекцией" or "All unlocked heroes missing souvenirs")
ui.souvenir_pool:ToolTip(PAGES.is_ru and "Отметки не нужны. Герои со всеми именными сувенирами исключены. Открытие героев за шестерёнки отключено. Для новых наград включите «Собирать сувениры» в достижениях. Для платных предложений также включите «Покупки для достижений» в автозакупке."
	or "Hero Priority is ignored. Heroes with all their unique souvenirs are skipped. No cogs are spent unlocking heroes. For new rewards enable Farm Souvenirs in Achievements. Paid offers also need Achievement purchases in Auto Buy.")
ui.pool_status=pick_group:Find("Pool Status") or pick_group:Label("Pool Status")
ui.pool_status:Visible(false)
local function sync_diff5_from_mode()
	local mode=ui.pick_mode:Get()
	local is_d5=mode==3 or mode==7
	ACH.mode_diff5 = is_d5
	if scope.sync_lobby_vis then scope.sync_lobby_vis() end
	ui.pool_status:Visible(false)
	if scope.pick then scope.pick.pool_status=nil end
	local d5_sw = PAGES.find(PAGES.pick, "Achievements", "Diff 5 Hero Order")
	if d5_sw and d5_sw.Get and d5_sw.Set and (d5_sw:Get() == true) ~= is_d5 then
		pcall(d5_sw.Set, d5_sw, is_d5)
	end
end
ui.pick_mode:SetCallback(sync_diff5_from_mode)
if ui.pick_mode:Get()==3 or ui.pick_mode:Get()==7 then ACH.mode_diff5=true end
ui.ready = pick_group:Find("Ready Up") or pick_group:Switch("Ready Up", true, "\u{f00c}")
ui.ready:ForceLocalization(S.ready)
ui.ready:ToolTip(S.ready_tip)

local upgrade_group = group("Upgrades", S.upgrades)
for _, old_w in ipairs({"Buy Points With Cogs", "Apply Now"}) do
	local ow = upgrade_group:Find(old_w)
	if ow and ow.Visible then pcall(ow.Visible, ow, false) end
end
ui.apply = upgrade_group:Find("Spend Upgrade Points") or upgrade_group:Switch("Spend Upgrade Points", true, "\u{f062}")
ui.apply:ForceLocalization(S.apply)
ui.apply:ToolTip(S.apply_tip)
local upg_gear = ui.apply:Gear("Upgrade Settings")
ui.buy_points = upg_gear:Find("Buy Points With Cogs") or upg_gear:Switch("Buy Points With Cogs", false, "\u{f013}")
ui.buy_points:ForceLocalization(S.buy_points)
ui.buy_points:ToolTip(S.buy_tip..(PAGES.is_ru
	and " При включённом автооткрытии в режиме 5+ сначала завершите прохождения за подходящих героев. До этого шестерёнки сохраняются."
	or " With 5+ auto-unlock enabled, cogs are saved until all eligible heroes have a Difficulty 5 clear."))
ui.apply_now = upg_gear:Find("Apply Now") or upg_gear:Button("Apply Now", function() end)
ui.apply_now:ForceLocalization(S.apply_now)

ui.build = upgrade_group:Find("Build") or upgrade_group:Combo("Build", S.build_modes, 0)
ui.build:Icon("\u{f0ad}")
ui.build:ForceLocalization(S.build)
ui.unlock = upgrade_group:Find("Unlock Heroes With Cogs") or upgrade_group:Switch("Unlock Heroes With Cogs", false, "\u{f09c}")
ui.unlock:ForceLocalization(S.unlock)
ui.unlock:ToolTip(S.unlock_tip)

local function sync_lobby_vis()
	local ap_on = ui.auto_pick and ui.auto_pick:Get() == true
	if ui.pick_mode and ui.pick_mode.Visible then pcall(ui.pick_mode.Visible, ui.pick_mode, ap_on) end
	if ui.farm.Visible then ui.farm:Visible(ap_on) end
	ui.diff5_only:Visible(ap_on and (ui.pick_mode:Get()==3 or (ui.pick_mode:Get()<3 and ACH.diff5_mode())))
	if not ap_on then ui.pool_status:Visible(false) end
	local souvenirs=ui.pick_mode:Get()==4
	ui.souvenir_pool:Visible(ap_on and souvenirs)
	if ui.heroes and ui.heroes.Visible then pcall(ui.heroes.Visible, ui.heroes, ap_on and not souvenirs) end
	ui.unlock:Visible(not souvenirs)
	local up_on = ui.apply and ui.apply:Get() == true
	if ui.build and ui.build.Visible then pcall(ui.build.Visible, ui.build, up_on) end
end
ui.auto_pick:SetCallback(sync_lobby_vis)
ui.apply:SetCallback(sync_lobby_vis)

--#endregion

scope.ui = ui
scope.pick_group = pick_group
scope.S = S
scope.sync_lobby_vis = sync_lobby_vis
scope.JSON_MOD = JSON_MOD
scope.protobuf = protobuf
scope.ACH = ACH
scope.STATS = STATS
scope.autoplay = autoplay
scope.TEAM = TEAM
scope.sync_diff5_from_mode = sync_diff5_from_mode
scope.PAGES = PAGES
scope.shared = shared
end
