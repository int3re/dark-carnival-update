return function(scope)
local use, routines, find_widget = scope.use, scope.routines, scope.find_widget

-- Act 2 self-play: plays the run on its own. Fights with the shared fight module (dc_fight), levels
-- spells, works the airlock list (event NPCs, door prize, shop, chest, plates) and heads backstage
-- when told to. NPC choices come from the Build Helper (dc_build publishes its pick).
local selfplay = {}

local fight = use("assets.dc_fight")
local net = use("assets.dc_net")
local HERO_PLAN = use("assets.dc_hero_plan")
local STATS = use("assets.dc_stats")
local PAGES = use("assets.dc_menu")
local shared = use("assets.dc_shared")
local ACH = use("assets.dc_ach")
local TEAM = use("assets.dc_team")

-- Session and pickup handlers close over these before the later parts
-- initialize combat targeting and sideshow state.
local spot, sready = {}, {}
local function hp_frac(npc)
	return Entity.GetHealth(npc) / math.max(1, Entity.GetMaxHealth(npc))
end

--#region Text
local TEXT = {
	en = {
		group = "Autoplay", tasks = "Combat and objectives",
		leave_grp = "End of match", compat_grp = "Controls and dodging",
		enable = "Enable autoplay", enable_tip = "Runs the full match automatically.\nPause anytime with the key below or while holding Combo.",
		key = "Pause Key", key_tip = "Toggle pause during a match.",
		lock_camera = "Lock Camera", lock_camera_tip = "Follows your hero. Hold middle mouse to look around.",
		auto_dc_end = "Fast Leave After Match", auto_dc_end_tip = "Disconnects on the post-game screen so Auto-Search queues faster.",
		auto_dc_delay = "Leave Delay", auto_dc_delay_tip = "Seconds to wait after victory or defeat before disconnecting.",
		fight = "Hero abilities", fight_tip = "Runs dedicated 32-hero combat brains, souvenir logic, 60 Hz saves, and debuff-first combos.",
		level = "Auto-Level Spells", level_tip = "Levels ultimate first, then priority spells for your hero.",
		objectives = "Quests & Shop", objectives_tip = "Talks to NPCs, opens chests, buys items, steps on ready plates.",
		optional = "Bonus Tasks", optional_tip = "Cages, outposts, buttons, capture rings, crystals and VIP escort.",
		party_roles = "Party Roles", party_roles_tip = "Splits objectives across teammates: 1 per button, 2 capture / 2 guard on rings.\nCapturers fall back to fight or kite if swarmed or low HP.",
		sideshows = "Minigames", sideshows_tip = "Walks into bonus stages and steps on start buttons.\nOpen the gear to manage Umbrella and backup controls for Mystery Boxes.",
	spotlight = "Boss Spotlight", spotlight_tip = "Moves into Puppet King's safe ring when it spawns far away.",
		boss_coins = "Boss Coins", boss_coins_tip = "Collects coins dropped during boss phases and after the kill.",
		items = "Combat items", items_tip = "Activates offensive, heal, and 60 Hz reactive save items (BKB, Manta, Satanic, Ghost, Force Boots, Shukuchi).",
		status = "Match panel", status_tip = "Shows current bot action at the top of the screen.",
		yield_manual = "Manual Override",
		yield_manual_tip = "Move, stop and held right-click always take priority. Also pause on attacks and casts and extend the backstage pause.",
		safe_leave = "Auto Safe Leave",
		safe_leave_tip = "Leaves cleanly when the match becomes safe to leave.\nNever clicks Abandon; reconnects automatically if the button doesn't show.",
		auto_reconnect = "Auto Reconnect",
		auto_reconnect_tip = "Reconnects automatically after an unexpected disconnect.",
		session_lbl = "Status: ",
		sess = {
			idle = "Idle", in_match = "In match", in_safe = "Safe to leave",
			leaving = "Leaving...", waiting_play = "Loading menu",
			waiting_safe = "Waiting safe leave (%ds)", reconnecting = "Reconnecting...",
			reconnect_try = "Reconnect #%d", dc_off = "Disconnected",
		},
		auto_leave = "On Ally Leave",
		auto_leave_tip = "Disconnects if teammates abandon so the bot doesn't sit idle.\nPress Pause Key during countdown to cancel.",
		auto_leave_modes = {"Off", "When alone (3 left)", "2+ allies left", "Any ally left"},
		leave_dc_wait = "DC Timeout",
		leave_dc_wait_tip = "Wait time before treating a disconnected ally as a leaver.",
	surrender = "Surrender Hopeless Solo",
	surrender_tip = "If you are the last one alive (teammates dead for 20s+ = no lives left) and the boss would take longer than the limit to kill at your current DPS, leave the match instead of dragging it out.",
	surrender_time = "Max Kill Time",
	surrender_time_tip = "Projected seconds to kill the boss at your current DPS. Above this - surrender.",
		leave_abandon = "Confirm in Menu",
		leave_abandon_tip = "Clicks Safe Leave in the main menu after disconnecting (never Abandon).",
		debug = "Console Log", debug_tip = "Prints verbose low-level debug lines to the Umbrella console.",
		trace = "Decision log", trace_tip = "Explains every bot decision in console (where it goes, why it kites/orbits/casts/saves/buys) without spam — ideal for bugfixing.",
		state = {
			off = "paused", idle = "waiting", barrier = "waiting at barrier", fight = "fighting", approach = "closing in", hunt = "roaming", talk = "NPC: %s",
			shop = "shopping", plate = "ready", plate_go = "to plate", backstage = "to backstage", explore = "advancing",
			leaving = "leaving in %ds",
			chest = "opening chest", dead = "dead", pickup = "looting", paused = "paused (combo)", optional = "task: %s", sideshow = "minigame: %s", retreat = "retreating", hold = "holding", reposition = "positioning", spotlight = "to spotlight", spotlight_in = "in spotlight", dodge = "dodging", dc_dodge = "dodge · %s", dodge_ext = "external dodge", dodge_manual = "manual", to_exit = "to exit", regroup = "regrouping", pull = "pulling", cornered = "fighting out", kite = "kiting", breakout = "breaking out", evade = "evading",
		},
	},
	ru = {
		group = "Автоигра", tasks = "Бой и задания",
		leave_grp = "Завершение матча", compat_grp = "Управление и уклонение",
		enable = "Включить бота", enable_tip = "Полностью играет матч за вас.\nПауза по кнопке ниже или пока зажато комбо.",
		key = "Пауза", key_tip = "Временно поставить бота на паузу или продолжить.",
		lock_camera = "Камера на герое", lock_camera_tip = "Держит героя в центре экрана. Зажмите СКМ, чтобы осмотреться.",
		auto_dc_end = "Быстрый выход в конце", auto_dc_end_tip = "Сразу делает disconnect после матча, чтобы быстрее искать новый.",
		auto_dc_delay = "Задержка выхода", auto_dc_delay_tip = "Пауза на экране итогов перед выходом.",
		fight = "Способности героя", fight_tip = "Подбирает способности и их порядок для каждого героя. В настройках можно изменить командную тактику и прокачку.",
		level = "Прокачка способностей", level_tip = "Автоматически качает ульту и приоритетные навыки героя.",
		objectives = "Задания и лавка", objectives_tip = "NPC, сундуки, автозакуп в лавке, плиты готовности и выход за кулисы.",
		optional = "Доп. задания", optional_tip = "Клетка, аванпосты, кнопки, захват точек, кристаллы и VIP.",
		party_roles = "Роли в пати", party_roles_tip = "Распределяет команду по целям: по 1 на кнопку, 2 захват / 2 охрана на точках.\nПри низком HP или толпе захватывающий отходит и отбивается.",
		sideshows = "Мини-игры", sideshows_tip = "Заходит на мини-игры и встаёт на стартовые кнопки.\nНастройки шкатулок Umbrella и резервного режима находятся в шестерёнке.",
	spotlight = "Прожектор босса", spotlight_tip = "Заводит героя в безопасный круг Короля кукол, если он далеко.",
		boss_coins = "Монеты с босса", boss_coins_tip = "Собирает монеты на фазах босса и сразу после его убийства.",
		items = "Боевые предметы", items_tip = "Использует предметы для атаки, лечения и защиты (BKB, Manta, Satanic, Ghost, Force Boots, Shukuchi).",
		status = "Панель в матче", status_tip = "Действие бота вверху экрана. Номер этапа и таймер можно убрать в настройках панели.",
		yield_manual = "Ручной перехват",
		yield_manual_tip = "Движение, остановка и удержание ПКМ всегда в приоритете. Включите для паузы при атаках и заклинаниях и более долгого перехвата за кулисами.",
		safe_leave = "Безопасный выход",
		safe_leave_tip = "Сам выходит, когда игру можно покинуть без штрафа.\nНикогда не жмёт Abandon — если кнопки нет, вернётся в матч.",
		auto_reconnect = "Авто-реконнект",
		auto_reconnect_tip = "Возвращает в игру после случайного разрыва связи.",
		session_lbl = "Статус: ",
		sess = {
			idle = "Ожидание", in_match = "В матче", in_safe = "Можно выйти",
			leaving = "Выход...", waiting_play = "Загрузка меню",
			waiting_safe = "Ждём выход (%dс)", reconnecting = "Переподключение...",
			reconnect_try = "Реконнект #%d", dc_off = "Отключён",
		},
		auto_leave = "Выход вслед за командой",
		auto_leave_tip = "Выходит из матча после ухода союзников.\nОтмена — клавиша паузы во время отсчёта.",
		auto_leave_modes = {"Выкл", "Остался один", "Вышли 2+", "Вышел один"},
		leave_dc_wait = "Ждать дисконнект",
		leave_dc_wait_tip = "Через сколько секунд считать вылетевшего игрока ливером.",
	surrender = "Выйти при затяжном соло-бое",
	surrender_tip = "Если ты остался последним живым (тиммейты мертвы 20с+ = жизней нет) и босса при текущем ДПС убивать дольше лимита — выходит из матча, чтобы не тянуть время.",
	surrender_time = "Макс. время убийства босса",
	surrender_time_tip = "Расчётное время убийства босса при текущем ДПС (сек). Дольше — слив.",
		leave_abandon = "Подтверждать в меню",
		leave_abandon_tip = "После disconnect жмёт безопасный выход в меню (без Abandon).",
		debug = "Лог в консоль", debug_tip = "Подробный технический лог бота в консоль Umbrella.",
		trace = "Журнал решений", trace_tip = "Записывает в консоль смену задачи, маршрут, покупки и решения в бою.",
		state = {
			off = "пауза", idle = "ждёт", barrier = "ждёт у барьера", fight = "бой", approach = "сближается", hunt = "ищет мобов", talk = "NPC: %s",
			shop = "в лавке", plate = "готов", plate_go = "к плите", backstage = "за кулисы", explore = "проходит вперёд",
			leaving = "выход через %dс",
			chest = "сундук", dead = "мёртв", pickup = "лутает", paused = "пауза (комбо)", optional = "задание: %s", sideshow = "мини-игра: %s", retreat = "отходит", hold = "держит точку", reposition = "позиция", spotlight = "в прожектор", spotlight_in = "в прожекторе", dodge = "уклонение", dc_dodge = "уклонение · %s", dodge_ext = "внешнее уклонение", dodge_manual = "вручную", to_exit = "к выходу", regroup = "к команде", pull = "кайт пачки", cornered = "отбивается", kite = "кайтит", breakout = "выходит из толпы", evade = "отбегает",
		},
	},
}

local language_setting = find_widget("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local language_code = language_name and language_name:match("%a+")
local S = TEXT[language_code] or TEXT.en
--#endregion

--#region Menu
local main = PAGES.group(PAGES.autoplay, "Self-Play")
main:ForceLocalization(S.group)
local tasks = PAGES.group(PAGES.autoplay, "What It Does")
tasks:ForceLocalization(S.tasks)

local ui = {}
PAGES.bot_ui=ui
local function switch(group, id, default, icon, title, tip)
	local w = group:Find(id) or group:Switch(id, default, icon)
	w:ForceLocalization(title)
	w:ToolTip(tip)
	return w
end
do
	ui.enable = switch(main, "Enable", false, "\u{f544}", S.enable, S.enable_tip)
	routines.play_switch = ui.enable
	ui.key = main:Find("Pause Key") or main:Bind("Pause Key", Enum.ButtonCode.KEY_F7, "\u{f04c}")
	ui.key:ForceLocalization(S.key)
	ui.key:ToolTip(S.key_tip)
	ui.lock_camera = switch(main, "Lock Camera on Hero", true, "\u{f030}", S.lock_camera, S.lock_camera_tip)
	ui.status = switch(main, "Show Status", true, "\u{f108}", S.status, S.status_tip)
	local display = ui.status:Gear("Status Settings")
	ui.show_round = switch(display, "Show Round", true, "\u{f024}",
		PAGES.is_ru and "Номер этапа" or "Round number",
		PAGES.is_ru and "Показывать текущий этап слева от действия." or "Show the current round beside the action.")
	ui.show_timer = switch(display, "Show Timer", true, "\u{f017}",
		PAGES.is_ru and "Таймер этапа" or "Phase timer",
		PAGES.is_ru and "Выделять последние 10 секунд цветом." or "Highlight the last 10 seconds.")

	local function hide_old(grp, names)
		for _, wn in ipairs(names) do
			local ow = grp:Find(wn)
			if ow and ow.Visible then pcall(ow.Visible, ow, false) end
		end
	end

	ui.fight = switch(tasks, "Fight", true, "\u{f71d}", S.fight, S.fight_tip)
	local ru = PAGES.is_ru
	ui.chicken = switch(tasks, "Focus Bonus Chicken", true, "\u{f51e}",
		ru and "Фокус золотой курицы" or "Focus bonus chicken",
		ru and "Бить курицу ради золота, когда она в радиусе атаки и нет срочной угрозы."
		or "Prefer the bonus chicken for gold when in attack range and safe.")
	hide_old(tasks, {"Combat Style", "Level Spells", "Optional Objectives", "Party Roles", "Boss Spotlight", "Loot Boss Coins"})
	local fight_gear = ui.fight:Gear("Combat Settings")
	ui.formation = switch(fight_gear, "Arena Tactics", true, "\u{f132}",
		PAGES.is_ru and "Командная тактика" or "Arena Tactics",
		PAGES.is_ru and "Держаться в союзных аренах Марса и Легионки, пока можно атаковать или враг успевает подойти. Выход и уклонение важнее."
			or "Fight in allied Mars and Legion arenas while enemies are in reach or closing in time. Exits and dodges take priority.")
	ui.level = switch(fight_gear, "Level Spells", true, "\u{f062}", S.level, S.level_tip)
	ui.spotlight = switch(fight_gear, "Boss Spotlight", true, "\u{f185}", S.spotlight, S.spotlight_tip)
	ui.save_coffins = switch(fight_gear, "Cogliacci: Save Ally Coffins", true, "\u{f21e}",
		ru and "Кольяччи · спасать союзников из ящиков" or "Cogliacci · rescue trapped teammates",
		ru and "Выбирает ящик, который команда успеет разбить быстрее. Учитывает время подхода и помощь союзников. Если босса можно добить, продолжает бить босса."
			or "Prefer the fastest rescue, including travel time and allied damage. Keep attacking the boss when a quick finish is possible.")

	ui.items = switch(tasks, "Use Items", true, "\u{f290}", S.items, S.items_tip)

	ui.ally_wind = switch(fight_gear, "Wind Waker for Allies", true, "\u{f72e}",
		ru and "Wind Waker для союзников" or "Wind Waker for Allies",
		ru and "С автододжем и предметами спасает союзника от пилы или ящика Кольяччи. При угрозе своему герою оставляет предмет для себя."
			or "With dodge and items enabled, save a teammate from a wheel or box. Reserve Wind Waker for yourself when threatened.")
	local tricks=PAGES.group(PAGES.tricks,"Item tricks")
	tricks:ForceLocalization(ru and "Предметы" or "Items")
	ui.pt_abuse=PAGES.moved_switch(tasks,tricks,"Power Treads Abuse",true,"\u{f362}")
	ui.pt_abuse:ForceLocalization(ru and "Переключать Power Treads" or "Switch Power Treads")
	ui.pt_abuse:ToolTip(
		ru and "Поддерживает основной атрибут героя. На время подготовки заклинания переключает на интеллект. На Arc Warden сохраняет ловкость даже при касте. Отключите для ручного управления или переключения через Umbrella."
			or "Keep the primary attribute and briefly switch to Intelligence during casts. Arc Warden stays on Agility even while casting. Turn off to manage treads manually or through Umbrella.")
	ui.objectives = switch(tasks, "Objectives", true, "\u{f0ae}", S.objectives, S.objectives_tip)
	local obj_gear = ui.objectives:Gear("Objective Settings")
	ui.optional = switch(obj_gear, "Optional Objectives", true, "\u{f005}", S.optional, S.optional_tip)
	ui.party_roles = switch(obj_gear, "Party Roles", true, "\u{f0c0}", S.party_roles, S.party_roles_tip)
	ui.exit_farm = switch(obj_gear, "Farm Open Gate", true, "\u{f51e}",
		ru and "Фарм у открытого выхода" or "Farm at the open exit",
		ru and "Бьёт с места, пока хватает времени уйти от Рошана. Отступает при угрозе, здоровье ниже 75% или мане ниже 35%."
		or "Attack in place while there is time to escape Roshan. Retreat under threat or below 75% health or 35% mana.")
	ui.boss_coins = switch(obj_gear, "Loot Boss Coins", true, "\u{f51e}", S.boss_coins, S.boss_coins_tip)

	ui.sideshows = switch(tasks, "Sideshows", true, "\u{f630}", S.sideshows, S.sideshows_tip)
	PAGES.minigames = ui.sideshows:Gear("Minigame Settings")
	ui.native_games = switch(PAGES.minigames,"Umbrella Minigames",true,"\u{f11b}",
		ru and "Мини-игры через Umbrella" or "Use Umbrella minigames",
		ru and "Бот занимает старт и выходит за кулисы. С автонастройкой включает помощников Umbrella на время забега. В Big Top Brawl сражается бот."
		or "Autoplay handles entry, exit and Big Top Brawl. Automatic setup enables Umbrella helpers for the run.")


	local leave_g = PAGES.group(PAGES.autoplay, "Auto-Leave")
	leave_g:ForceLocalization(S.leave_grp)
	hide_old(leave_g, {"End Disconnect Delay", "Auto Reconnect", "Disconnect Wait", "Leave Lobby"})

	ui.auto_dc_end = switch(leave_g, "Auto Disconnect End", true, "\u{f011}", S.auto_dc_end, S.auto_dc_end_tip)
	local dc_gear = ui.auto_dc_end:Gear("End Delay Settings")
	ui.auto_dc_delay = dc_gear:Find("End Disconnect Delay") or dc_gear:Slider("End Disconnect Delay", 1, 20, 3, "%ds")
	ui.auto_dc_delay:Icon("\u{f252}")
	ui.auto_dc_delay:ForceLocalization(S.auto_dc_delay)
	ui.auto_dc_delay:ToolTip(S.auto_dc_delay_tip)
	shared.auto_dc_delay_w = ui.auto_dc_delay

	ui.safe_leave = switch(leave_g, "Safe Leave", true, "\u{f2f5}", S.safe_leave, S.safe_leave_tip)
	local safe_gear = ui.safe_leave:Gear("Reconnect Settings")
	ui.auto_reconnect = switch(safe_gear, "Auto Reconnect", true, "\u{f021}", S.auto_reconnect, S.auto_reconnect_tip)

	ui.auto_leave = leave_g:Find("Auto Leave") or leave_g:Combo("Auto Leave", S.auto_leave_modes, 1)
	ui.auto_leave:Icon("\u{f2f5}")
	ui.auto_leave:ForceLocalization(S.auto_leave)
	ui.auto_leave:ToolTip(S.auto_leave_tip)
	local leave_gear = ui.auto_leave:Gear("Leaver Settings")
	ui.leave_dc_wait = leave_gear:Find("Disconnect Wait") or leave_gear:Slider("Disconnect Wait", 60, 600, 240, "%ds")
	ui.leave_dc_wait:Icon("\u{f017}")
	ui.leave_dc_wait:ForceLocalization(S.leave_dc_wait)
	ui.leave_dc_wait:ToolTip(S.leave_dc_wait_tip)
	ui.leave_abandon = switch(leave_gear, "Leave Lobby", true, "\u{f08b}", S.leave_abandon, S.leave_abandon_tip)

	ui.surrender = switch(leave_g, "Surrender Hopeless Solo", false, "\u{f024}", S.surrender, S.surrender_tip)
	local sur_gear = ui.surrender:Gear("Surrender Settings")
	ui.surrender_time = sur_gear:Find("Max Kill Time") or sur_gear:Slider("Max Kill Time", 60, 900, 300, "%ds")
	ui.surrender_time:Icon("\u{f252}")
	ui.surrender_time:ForceLocalization(S.surrender_time)
	ui.surrender_time:ToolTip(S.surrender_time_tip)

	ui.leave_status = leave_g:Find("Session Status") or leave_g:Label("Session Status")
	pcall(function() ui.leave_status:ForceLocalization(S.session_lbl .. S.sess.idle) end)

	local compat_g = PAGES.group(PAGES.autoplay, "Compatibility")
	compat_g:ForceLocalization(S.compat_grp)
	hide_old(compat_g, {"Debug Log"})

	ui.yield_manual = switch(compat_g, "Yield to Manual Clicks", true, "\u{f245}", S.yield_manual, S.yield_manual_tip)
	ui.native_dodge = switch(compat_g, "Native Dodger", true, "\u{f3ed}",
		ru and "Доджер" or "Dodger",
        ru and "Во время работы наш доджер временно выключает общий доджер Umbrella и встроенный доджер Dark Carnival, даже без автонастройки. Выключите здесь, чтобы вернуть прежние настройки."
            or "While active, our dodger temporarily disables Umbrella’s global and Dark Carnival dodgers, even without automatic setup. Turn this off to restore your previous settings.")

    shared.auto_dodge_v4=ui.native_dodge
    do
        local dodger=use("assets.dc_dodger")
        local status=compat_g:Find("Umbrella dodger status") or compat_g:Label("Umbrella dodger status")
        local back=compat_g:Find("Restore Umbrella dodger") or compat_g:Button("Restore Umbrella dodger",function() end)
        back:ForceLocalization(ru and "Вернуть Umbrella" or "Restore Umbrella")
        back:ToolTip(ru and "Отключить наш доджер для автоигры и ручной игры. Вернуть только те доджеры Umbrella, которые выключил скрипт. Остальные функции продолжат работать."
            or "Turn off our dodger for both autoplay and manual play. Restore only Umbrella dodgers disabled by the script. Other features stay on.")
        ui.native_dodge:SetCallback(function()
            if not ui.native_dodge:Get() then dodger.release() end
        end)
        back:SetCallback(function()
            ui.native_dodge:Set(false)
            if dodger.umbrella_notice and dodger.umbrella_notice.mask>0 then dodger.release() end
        end)
        local labels=ru and {"Umbrella · общий выключен","Umbrella · в режиме выключен","Umbrella · оба выключены"}
            or {"Umbrella · global disabled","Umbrella · mode disabled","Umbrella · both disabled"}
        dodger.on_umbrella_notice=function(ev)
            local visible=ev~=nil and ev.mask>0
            local pending=visible and ev.phase=="restoring"
            if visible then
                status:ForceLocalization(pending and (ru and "Возвращаю доджер Umbrella" or "Restoring Umbrella") or labels[ev.mask])
            end
            status:Visible(visible)
            back:Visible(visible and not pending)
        end
        dodger.on_umbrella_notice(dodger.umbrella_notice)
    end
	ui.manual_dodge=switch(compat_g, "Dodge Without Autoplay", false, "\u{f3ed}",
		ru and "Уклонение при ручной игре" or "Dodge without autoplay",
		ru and "Ваши команды движения и остановки имеют приоритет на всех этапах. На время работы отключает встроенные доджеры Umbrella." or "Your move and stop orders take priority in all rooms. Temporarily disables Umbrella’s built-in dodgers.")
	ui.manual_saves=switch(compat_g, "Manual Dodge Items", false, "\u{f132}",
		ru and "Защитные предметы при ручной игре" or "Defensive items in manual play",
		ru and "Разрешить доджеру использовать защитные предметы при ручной игре." or "Allow the manual dodger to use defensive items.")

	ui.dodge_yield = compat_g:Find("Dodge Yield") or compat_g:Slider("Dodge Yield", 200, 1500, 550, "%dms")
	ui.dodge_yield:Icon("\u{f252}")
	ui.dodge_yield:ForceLocalization(ru and "Пауза после уклонения" or "Dodger pause")
	ui.dodge_yield:ToolTip(ru and "Сколько ждать после внешней команды уклонения." or "How long to wait after an external dodge order.")
	ui.trace = switch(compat_g, "Brain Trace Logs", true, "\u{f5dc}", S.trace, S.trace_tip)
	local log_gear = ui.trace:Gear("Log Settings")
	ui.debug = switch(log_gear, "Debug Log", false, "\u{f188}", S.debug, S.debug_tip)
end

local font = Render.LoadFont("Inter", Enum.FontCreate.FONTFLAG_ANTIALIAS, 600)
--#endregion

scope.shared = shared
scope.ui = ui
scope.S = S
scope.ACH = ACH
scope.sready = sready
scope.fight = fight
scope.selfplay = selfplay
scope.net = net
scope.STATS = STATS
scope.HERO_PLAN = HERO_PLAN
scope.TEAM = TEAM
scope.spot = spot
scope.hp_frac = hp_frac
scope.font = font
end
