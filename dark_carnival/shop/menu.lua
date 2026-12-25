return function(scope)
local Config = scope.Config
local use, find_widget, routines = scope.use, scope.find_widget, scope.routines

local build = {}

local protobuf = use("protobuf")
local JSON = use("assets.JSON")
local PAGES = use("assets.dc_menu")
local STATS = use("assets.dc_stats")
local ACH = use("assets.dc_ach")

--#region Text
local TEXT = {
	en = {
		group = "Build Helper", enable = "Enable",
		enable_tip = "Shows winrates, item picks, build guide and skill hints.\nRequired for bot auto-buy.",
		profile = "Perf Log", profile_tip = "Logs shop parsing and render timings every 5s.",
		survivability = "Prefer Tank Items",
		survivability_tip = "Favors HP, armor, magic resist and lifesteal when auto-buying.",
		max_lives = "Keep Target Lives",
	max_lives_tip = "Buys lives on regular stages up to 'Hearts on Regular Rounds' (gear).\nBefore boss stages it buys up to 'Hearts Before Boss' (gear). Max is 4 hearts.\nTurn OFF to save gold for core items (optionally buying lives only before bosses).",
	target_lives = "Hearts on Regular Rounds",
	target_lives_tip = "How many hearts to keep between regular rounds (0-4; 0 = never buy on regular rounds).",
	target_lives_boss = "Hearts Before Boss",
	target_lives_boss_tip = "How many hearts to have before every boss and in the final shop (0-4, max is 4).",
		boss_lives = "Lives Only Before Boss",
	boss_lives_tip = "When Keep Target Lives is OFF: skips buying hearts on regular stages so gold goes into items, and buys up to 'Hearts Before Boss' right before every boss.",
		auto_reroll = "Auto-Reroll",
		auto_reroll_tip = "Rerolls the shop when spare gold allows and offers are weak.",
		auto_pin = "Auto-Pin",
		auto_pin_tip = "Saves cards needed for your build. When you reopen the shop, it only adds pins for unfinished items and key components. It never spends gold or removes pins during review.",
		pinned_badge = "PINNED",
		save_for = "Save for", life = "Life", advice = "Build Helper", nothing = "Nothing here beats what you have",
		why_copy = "copy: unique effect won't stack", why_cant = "can't afford", why_have_shard = "shard already owned",
		why_life = "lives %d/%d", why_tier = "%s tier", recommended = "pick this", plan_title = "Build",
		worth_price = "worth %s · price %s", socket_short = "into", reroll_chip = "Re-roll the shop · %d",
		buy_n = "BUY %d", best_buy = "Best buy", also_buy = "Worth buying too", worse_than = "worse than your %s",
		not_now = "not worth it now", sock_place = "best socket", sock_swap = "replace this one",
		sock_park = "park it here (inactive)", sock_keep = "keep it in the stash for now",
		sock_inactive = "backpack: augments off", core = "core item", core_share = "CORE · %d%% OF WINNERS", core_part = "PART OF", win_word = "win", of_winners = "% of winners", wr_caption = "win rate", usually_on = "winners put it here", runs = "%d runs", best_pick = "BEST PICK", guide = "BUILD GUIDE", guide_custom = "Custom RU Guide Panel", guide_custom_tip = "Draws our extra localized build panel to the right of the shop frame.\nTurn this off to avoid a second panel overlapping the game's own guide.", core_items = "CORE ITEMS", situational = "SITUATIONAL", augments_title = "AUGMENTS", souvenirs_title = "SOUVENIRS", skills_title = "SKILL BUILD", games_n = "%d games", all_diff = "all difficulties", no_data = "no replay data yet", win_runs = "win · %d runs", picked_word = "picked", aug_great = "top aug", aug_good = "good aug", aug_weak = "weak aug", aug_curse = "curse",
		npc_hint = {
			scroll_dealer = "Random Augment", tubby_melee = "Grow (+25% HP)", tubby_ranged = "Take the gold",
			ogre_magi = "Reach for the Chest (100-1000 gold)", tonko_caster = "Area of Effect augment",
			tonko_other = "Cooldown Reduction augment", bashy = "Take the gold", splashy = "Take the gold",
			zappy_caster = "Spell Amplification augment", zappy_other = "Magic Resistance augment",
			life_broker = "Don't trade lives", augment_smith = "Fill sockets on an item you won't sell",
			augment_tuner = "Tune augments onto your main spell", scrappy = "Only scrap an item you've outgrown",
			ditto = "Duplicate on the item with main-spell augments", doozy = "Augment Amplifier on your best item",
			egg_keeper = "Take the egg, turn it in after the boss", rubick = "Buy the Tome of Aghanim",
			souvenir = "Best souvenir: %s (%s tier)",
		},
	},
	ru = {
		group = "Помощник сборки", enable = "Включить",
		enable_tip = "Показывает винрейты, гайд, сувениры и подсказки в лавке.\nНужен для авто-закупа бота.",
		profile = "Лог таймингов", profile_tip = "Пишет в консоль время разбора лавки и отрисовки каждые 5с.",
		survivability = "Приоритет защиты",
		survivability_tip = "Приоритет на HP, броню, резист и вампиризм при авто-закупе.",
		max_lives = "Пополнять запас жизней",
	max_lives_tip = "На обычных раундах держит жизни до значения «Жизней на раундах» (шестерёнка).\nПеред боссами докупает до «Жизней перед боссом» (максимум 4).\nВыключи, чтобы экономить золото на билд (или покупать жизни только перед боссом).",
	target_lives = "Жизней на обычных раундах",
	target_lives_tip = "Сколько сердец держать между обычными раундами (0–4; 0 = на раундах не покупать).",
	target_lives_boss = "Жизней перед боссом",
	target_lives_boss_tip = "Сколько сердец иметь перед каждым боссом и в финальной лавке (0–4, максимум 4).",
		boss_lives = "Жизни только перед боссом",
	boss_lives_tip = "Если «Пополнять запас жизней» выключено: на обычных этапах жизни не покупаются (экономия на билд), а перед каждым боссом докупаются до «Жизней перед боссом».",
		auto_reroll = "Обновлять ассортимент",
		auto_reroll_tip = "Обновляет лавку при хорошем запасе золота и слабых слотах.",
		auto_pin = "Закреплять предметы",
		auto_pin_tip = "Закрепляет нужные карточки сборки. При повторном открытии лавки только добавляет закрепы начатых предметов и важных компонентов. Золото не тратит, закрепы не снимает.",
		pinned_badge = "ЗАКРЕП",
		save_for = "Копить на", life = "Жизнь", advice = "Помощник сборки", nothing = "Ничего лучше ваших предметов",
		why_copy = "копия: эффект не складывается", why_cant = "не хватает", why_have_shard = "шард уже есть",
		why_life = "жизни %d/%d", why_tier = "ранг %s", recommended = "берите это", plan_title = "Сборка",
		worth_price = "ценность %s · цена %s", socket_short = "в", reroll_chip = "Обновить лавку · %d",
		buy_n = "КУПИТЬ %d", best_buy = "Лучшая покупка", also_buy = "Тоже стоит взять", worse_than = "хуже вашего %s",
		not_now = "сейчас не стоит", sock_place = "лучше сюда", sock_swap = "заменить эту",
		sock_park = "в запас (не работает)", sock_keep = "пока оставьте в запасе",
		sock_inactive = "в рюкзаке: примочки выкл.", core = "основной", core_share = "ОСНОВНОЙ · У %d%% ПОБЕДИТЕЛЕЙ", core_part = "ЧАСТЬ", win_word = "побед", of_winners = "% победителей", wr_caption = "% побед", usually_on = "победители ставят сюда", runs = "игр: %d", best_pick = "ЛУЧШИЙ ВЫБОР", guide = "ГАЙД ПО СБОРКЕ", guide_custom = "Свой RU-гайд", guide_custom_tip = "Рисует дополнительную локализованную панель сборки справа от окна магазина.\nВыключи, чтобы не было второй панели поверх гайда игры.", core_items = "ОСНОВНЫЕ ПРЕДМЕТЫ", situational = "ПО СИТУАЦИИ", augments_title = "ПРИМОЧКИ", souvenirs_title = "СУВЕНИРЫ", skills_title = "ПРОКАЧКА", games_n = "игр: %d", all_diff = "все сложности", no_data = "пока нет данных", win_runs = "побед · игр: %d", picked_word = "берут", aug_great = "топ прим.", aug_good = "примочка", aug_weak = "слаб. прим.", aug_curse = "проклятие",
		npc_hint = {
			scroll_dealer = "Случайная примочка", tubby_melee = "Рост (+25% здоровья)", tubby_ranged = "Взять золото",
			ogre_magi = "Открыть шкатулку (100-1000 золота)", tonko_caster = "Примочка на радиус",
			tonko_other = "Примочка на перезарядку", bashy = "Взять золото", splashy = "Взять золото",
			zappy_caster = "Примочка на усиление заклинаний", zappy_other = "Примочка на сопротивление магии",
			life_broker = "Не менять жизни", augment_smith = "Заполнить ячейки предмета, который не продадите",
			augment_tuner = "Перенастроить примочки на главный навык", scrappy = "Разбирать только ненужный предмет",
			ditto = "Копировать на предмете с примочками главного навыка", doozy = "Усилитель на лучший предмет",
			egg_keeper = "Взять яйцо и сдать после босса", rubick = "Купить Tome of Aghanim",
			souvenir = "Лучший сувенир: %s (ранг %s)",
		},
	},
}

local language_setting = find_widget("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local language_code = language_name and language_name:match("%a+")
local S = TEXT[language_code] or TEXT.en
--#endregion

--#region Menu
local menu = PAGES.group(PAGES.shop, "Build Helper")
menu:ForceLocalization(language_code == "ru" and "Помощник сборки" or "Build helper")
local ui = {}
PAGES.shop_ui=ui
local result_help,plan_help
do
	ui.enable = menu:Find("Enable") or menu:Switch("Enable", true, "\u{f0ad}")
	routines.build_switch = ui.enable
	ui.enable:ForceLocalization(language_code == "ru" and "Включить" or "Enable")
	ui.enable:ToolTip(S.enable_tip)
	local ov_gear = ui.enable:Gear("Overlay Settings")
	ui.custom_guide = ov_gear:Find("Custom RU Guide Panel") or ov_gear:Switch("Custom RU Guide Panel", false, "\u{f2be}")
	ui.custom_guide:ForceLocalization(S.guide_custom)
	ui.custom_guide:ToolTip(S.guide_custom_tip)
	ui.profile = ov_gear:Find("Profile Shop Performance") or ov_gear:Switch("Profile Shop Performance", false, "\u{f201}")
	ui.profile:ForceLocalization(S.profile)
	ui.profile:ToolTip(S.profile_tip)

	ui.refresh_stats = menu:Find("Refresh Stats") or menu:Button("Refresh Stats", function() end)
	ui.refresh_stats:SetCallback(function()
		if STATS and STATS.force_refresh then STATS.force_refresh() end
	end)
	ui.refresh_stats:ForceLocalization(language_code == "ru" and "Обновить статистику" or "Refresh Stats")
	ui.refresh_stats:ToolTip(language_code == "ru"
		and "Загрузить свежую статистику сборок и винрейтов."
		or "Re-download latest replay stats and item builds.")

	local inventory = PAGES.group(PAGES.shop, "Inventory")
	inventory:ForceLocalization(language_code=="ru" and "Свап предметов" or "Item swaps")
	local ru=PAGES.is_ru
	ui.swap_mode=inventory:Find("Swap Controller") or inventory:Combo("Swap Controller",
		ru and {"Наш свапер","Umbrella · ящик","Выключено"} or {"Custom","Umbrella · box","Off"},0)
	ui.swap_mode:ForceLocalization(ru and "Кто перекладывает" or "Swap controller")
	ui.swap_mode:ToolTip(ru and "Umbrella управляет только защитой от ящика. В этом режиме обе наши функции свапа отключены."
		or "Umbrella controls the box shuffle only. Both custom swaps are disabled in this mode.")
	ui.swap_status=inventory:Find("Swap Status") or inventory:Label("Swap Status")
	ui.box_eul=inventory:Find("Eul Before Box") or inventory:Switch("Eul Before Box",true,"\u{f72e}")
	ui.box_eul:ForceLocalization(ru and "Еул на себя перед ящиком" or "Self-cyclone before a box")
	ui.box_eul:ToolTip(ru and "В автоигре с применением предметов используем Еул или Wind Waker до кражи. Если предмет готов, временно приостанавливаем штатный свапер Umbrella с уведомлением. При неудаче возвращаем выбранный свапер. Выключение свапа не отключает Еул."
		or "During autoplay with items enabled, use Eul's or Wind Waker before theft. While ready, temporarily pause Umbrella's box shuffle with a notice. Restore the selected swapper on failure. Turning swaps off still permits self-cyclone.")
	ui.auto_swap = inventory:Find("Auto Swap Backpack") or inventory:Switch("Auto Swap Backpack", true, "\u{f362}")
	ui.auto_swap:ForceLocalization(language_code=="ru" and "Автосвап из рюкзака" or "Auto swap backpack")
	ui.auto_swap:ToolTip(language_code=="ru" and "В автоигре заполняет свободные слоты и сравнивает вещи и компоненты из рюкзака. За кулисами после выхода из лавки проверяет также тайник. Защита от кражи настраивается отдельно."
		or "During autoplay, fill empty slots and equip better items or components from the backpack. Check the stash backstage after closing the shop. Theft protection is independent.")
	ui.equip_only=inventory:Find("Equip Selection Only") or inventory:Switch("Equip Selection Only",false,"\u{f0ca}")
	ui.equip_only:ForceLocalization(ru and "Брать только «В основу»" or "Only items marked Equip")
	ui.equip_only:ToolTip(ru and "Обычный автосвап берёт из рюкзака только отмеченные «В основу» вещи. Возврат после ящика работает отдельно."
		or "Only bring items marked Equip out of the backpack. Box recovery is independent.")
	ui.box_swap = inventory:Find("Protect Items From Cogliacci") or inventory:Switch("Protect Items From Cogliacci", true, "\u{f3ed}")
	ui.box_swap:ForceLocalization(language_code=="ru" and "Прятать вещи от Кольяччи" or "Protect items from Cogliacci")
	ui.box_swap:ToolTip(ru and "В автоигре использует пустые ячейки рюкзака или «Подмену». Без быстрого свапа оставляет там до трёх вещей до конца угрозы."
		or "During autoplay, use empty backpack slots or substitutes. With fast swaps off, hold up to three items until the danger passes.")
	ui.box_cycle=inventory:Find("Fast box swaps") or inventory:Switch("Fast box swaps",false)
	ui.box_cycle:ForceLocalization(ru and "Быстрый свап · до 6 вещей" or "Fast swaps · up to 6 items")
	ui.box_cycle:ToolTip(ru and "По очереди отправляет вещи в рюкзак и сразу возвращает. Хватит одной ячейки. Бонусы, включая здоровье, пропадут примерно на 6 с. Кража всё ещё возможна. «Не трогать» и «В основу» сохраняются."
		or "Move each eligible item to the backpack and back immediately. One slot is enough. Bonuses including HP deactivate for about 6s. Theft is still possible. Never move and Equip are respected.")
	ui.swap_limit=inventory:Find("Shelter Limit") or inventory:Slider("Shelter Limit",1,3,3,"%d")
	ui.swap_limit:ForceLocalization(ru and "Сколько вещей прятать" or "Max items to hide")
	ui.swap_limit:ToolTip(ru and "Максимум вещей в рюкзаке от ящика за один раз. После возврата бонусы могут быть недоступны ещё 6 секунд. Уменьшите лимит или выберите «Не трогать» для важных вещей."
		or "Limit the items hidden at once. After returning, bonuses may take another 6 seconds to reactivate. Reduce the limit or mark essential items Keep.")
	ui.swap_only=inventory:Find("Only Prioritized Items") or inventory:Switch("Only Prioritized Items",false,"\u{f0ca}")
	ui.swap_only:ForceLocalization(ru and "Прятать только выбранные" or "Hide priority items only")
	ui.swap_only:ToolTip(ru and "От Кольяччи скрываются только предметы с пометкой «Прятать первым». Без отметок ничего не прячется."
		or "Only hide items marked Hide first against Cogliacci. With no priority items, nothing is hidden.")
	ui.swap_health=inventory:Find("Keep HP Bonuses") or inventory:Switch("Keep HP Bonuses",false,"\u{f004}")
	ui.swap_health:ForceLocalization(ru and "Оставлять бонусы HP" or "Keep HP bonuses")
	ui.swap_health:ToolTip(ru and "В режиме «Авто» оставляет в основе вещи с известным бонусом к здоровью, силе или всем атрибутам. Ящик всё ещё может их украсть. «Прятать первым» важнее этой настройки."
		or "In Auto, keep items with a known health, strength or all attributes bonus equipped. The box can still steal them. Hide first overrides this.")
	ui.swap_rules=PAGES.group(PAGES.shop,"Swap rules")
	ui.swap_rules:ForceLocalization(ru and "Что свапать" or "What to swap")
	ui.swap_hint=ui.swap_rules:Find("Swap Rules Hint") or ui.swap_rules:Label("Swap Rules Hint")
	ui.swap_plan=ui.swap_rules:Find("Swap Preview") or ui.swap_rules:Label("Swap Preview")
	ui.swap_risk=ui.swap_rules:Find("HP at Risk") or ui.swap_rules:Label("HP at Risk")
	ui.swap_risk:ToolTip(ru and "Макс. HP может снизиться до возврата бонусов примерно через 6 с. Учтены известные бонусы вещей, примочки Tiny и Splashy на HP и силу, возможная сила Power Treads."
		or "Max HP may drop until bonuses return after about 6 s. Includes known item bonuses, Tiny and Splashy HP or strength augments and possible Power Treads strength.")
	ui.swap_result=ui.swap_rules:Find("Last Box Pass") or ui.swap_rules:Label("Last Box Pass")
	ui.swap_lock=ui.swap_rules:Find("Swap Delay") or ui.swap_rules:Label("Swap Delay")
	ui.swap_lock:ToolTip(ru and "Показывает время оглушения или поддержания способности во время возврата. Если задержки не было, показывает, сколько раз новая угроза прервала возврат."
		or "Time spent stunned or channeling while restoring. When unblocked, shows how often a new threat interrupted the restore.")
	result_help=ru and "Последний проезд. Сколько вещей одновременно было в рюкзаке и за сколько секунд после опасности они вернулись в свои слоты. Игровая задержка бонусов считается отдельно."
		or "Last pass. Peak number of sheltered items and time to restore their slots after the threat. Item bonuses can reactivate later."
	ui.swap_result:ToolTip(result_help)
	plan_help=ru and "Порядок переноса от ящика. Быстрый свап использует одно и то же место по очереди. При равной цене первым идёт меньший номер."
		or "Main slots in hiding order. Fast swaps reuse a single backpack slot. Equal prices use the lower slot first."
	ui.swap_plan:ToolTip(plan_help)
	local ab_menu = PAGES.group(PAGES.shop, "Auto-Buy")
	ab_menu:ForceLocalization(language_code == "ru" and "Автозакупка" or "Auto-buy")
	-- Hide legacy widgets moved into Overlay Settings gear on hot-reload
	do
		local old_g = ab_menu:Find("Custom RU Guide Panel")
		if old_g and old_g.Visible then pcall(old_g.Visible, old_g, false) end
		local old_p = PAGES.find(PAGES.shop, "Shop Debug", "Profile Shop Performance")
		if old_p and old_p.Visible then pcall(old_p.Visible, old_p, false) end
	end
	ui.max_lives = ab_menu:Find("Max Lives First") or ab_menu:Switch("Max Lives First", true, "\u{f21e}")
	ui.max_lives:ForceLocalization(S.max_lives)
	ui.max_lives:ToolTip(S.max_lives_tip)
	local life_gear = ui.max_lives:Gear("Lives Settings")
	local old_tl = life_gear:Find("Target Lives")
	if old_tl and old_tl.Visible then pcall(old_tl.Visible, old_tl, false) end
	local old_th = life_gear:Find("Target Hearts")
	if old_th and old_th.Visible then pcall(old_th.Visible, old_th, false) end
	ui.target_lives = life_gear:Find("Hearts Regular") or life_gear:Slider("Hearts Regular", 0, 4, 2, "%d")
	ui.target_lives:Icon("\u{f004}")
	ui.target_lives:ForceLocalization(S.target_lives)
	ui.target_lives:ToolTip(S.target_lives_tip)
	ui.target_lives_boss = life_gear:Find("Hearts Boss") or life_gear:Slider("Hearts Boss", 0, 4, 4, "%d")
	ui.target_lives_boss:Icon("\u{f004}")
	ui.target_lives_boss:ForceLocalization(S.target_lives_boss)
	ui.target_lives_boss:ToolTip(S.target_lives_boss_tip)
	ui.boss_lives = ab_menu:Find("Lives Only Before Boss") or ab_menu:Switch("Lives Only Before Boss", true, "\u{f6e2}")
	ui.boss_lives:ForceLocalization(S.boss_lives)
	ui.boss_lives:ToolTip(S.boss_lives_tip)
	local function sync_lives_vis()
		local show_boss = not (ui.max_lives and ui.max_lives:Get() == true)
		if ui.boss_lives and ui.boss_lives.Visible then pcall(ui.boss_lives.Visible, ui.boss_lives, show_boss) end
	end
	ui.max_lives:SetCallback(sync_lives_vis)
	sync_lives_vis()
	ui.survivability = ab_menu:Find("Favor Survivability") or ab_menu:Switch("Favor Survivability", false, "\u{f004}")
	ui.survivability:ForceLocalization(S.survivability)
	ui.survivability:ToolTip(S.survivability_tip)
	ui.auto_pin = ab_menu:Find("Auto-Pin Build Items") or ab_menu:Switch("Auto-Pin Build Items", true, "\u{f08d}")
	ui.auto_pin:ForceLocalization(S.auto_pin)
	ui.auto_pin:ToolTip(S.auto_pin_tip)
	ui.manual_pin = ab_menu:Find("Build Manually Pinned Items") or ab_menu:Switch("Build Manually Pinned Items", true, "\u{f08d}")
	ui.manual_pin:ForceLocalization(language_code=="ru" and "Собирать закреплённые вручную" or "Build manually pinned items")
	ui.manual_pin:ToolTip(language_code=="ru" and "Покупает закреплённые вручную вещи и их доступные части, даже вне меты. Работает и при повторном открытии лавки. Снимите закреп, чтобы остановить сборку."
		or "Buy manually pinned items and affordable parts, even outside the build or after reopening the shop. Unpin to stop.")
	ui.auto_reroll = ab_menu:Find("Auto-Reroll Shop") or ab_menu:Switch("Auto-Reroll Shop", true, "\u{f021}")
	ui.auto_reroll:ForceLocalization(S.auto_reroll)
	ui.auto_reroll:ToolTip(S.auto_reroll_tip..(ru and " Откройте шестерёнку, чтобы задать способ, приоритет и бюджет." or " Open the gear to set payment, priority and budget."))
	local previous_roll_link=ab_menu:Find("Go to free rolls")
	if previous_roll_link then previous_roll_link:Visible(false) end
	ui.cleanse=ab_menu:Find("Cleanse cursed augments") or ab_menu:Switch("Cleanse cursed augments",true,"\u{f0d0}")
	ui.cleanse:ForceLocalization(ru and "Снимать проклятия примочек" or "Cleanse cursed augments")
	ui.cleanse:ToolTip(ru and "Покупает очиститель для подтверждённой жуткой примочки в основных слотах. Перед применением перепроверяет предмет и гнездо." or "Buy a cleanser for a confirmed curse in equipped gear. Recheck the item and socket before use.")
	ui.final_hearts=life_gear:Find("Spend spare gold on final lives") or life_gear:Switch("Spend spare gold on final lives",true)
	ui.final_hearts:ForceLocalization(ru and "Остаток на жизни перед финалом" or "Buy extra lives with final surplus")
	ui.final_hearts:ToolTip(ru and "Если закупка и поиск завершены, докупает доступные жизни сверх цели перед боссом. Требуется включённая покупка жизней." or "After purchases and searches, use spare gold to fill remaining hearts above the boss target. Requires life purchases.")
	ui.ach_buy = ab_menu:Find("Achievement Purchases") or ab_menu:Switch("Achievement Purchases", false, "\u{f091}")
	ui.ach_buy:ForceLocalization(language_code == "ru" and "Покупки для достижений" or "Achievement purchases")
	ui.ach_buy:ToolTip(language_code == "ru" and "Приоритет только для недостающих реликвий. На Snapfire и Venomancer для MoM нужны Phase Boots и два основных предмета без Armlet. Для платных сувениров также включите «Собирать сувениры». Если выключено, лавка выбирает вещи по сборке. Прогресс достижений сохраняется."
		or "Only prioritize missing relics. Snapfire and Venomancer need Phase Boots and two core items without Armlet for MoM. Paid souvenirs also require Farm Souvenirs. Turn off to shop by build while keeping achievement progress.")
	ui.protect = ab_menu:Find("Protect Components") or ab_menu:Switch("Protect Components", true, "\u{f023}")
	ui.protect:ForceLocalization(language_code == "ru" and "Защита от автосборки" or "Protect Components from Auto-Combine")
	ui.protect:ToolTip(language_code == "ru" and "Временно блокировать конфликтующую сборку Kaya, Yasha и Sange. Ручные блокировки сохраняются."
		or "Prevent unintended Kaya, Yasha and Sange combinations. Manual locks are preserved.")
	ui.protect:SetCallback(function() if not ui.protect:Get() then routines.unlock_parts(true) end end)
	ui.sell_weak = ab_menu:Find("Sell a Weak Item for a Strong One") or ab_menu:Switch("Sell a Weak Item for a Strong One", true, "\u{f155}")
	ui.sell_weak:ForceLocalization(language_code == "ru" and "Продавать слабые предметы" or "Sell a Weak Item for a Strong One")
	ui.sell_weak:ToolTip(language_code == "ru" and "Освобождает место для более сильной покупки. После покупки готовой вещи продаёт лишние базовые части без примочек, если они не нужны в других рецептах или закрепах."
		or "Make room for a stronger purchase. After a direct purchase sell unused, unsocketed raw parts only if no other recipe or pin needs them.")
	routines.build = ui
end

local font = Render.LoadFont("Inter", Enum.FontCreate.FONTFLAG_ANTIALIAS, 600)

-- cached text widths
scope.sizes, scope.sizes_n = {}, 0
---@param size number
---@param text string
---@return Vec2
local function measure(size, text)
	local key = size .. "\0" .. text
	local v = scope.sizes[key]
	if v then return v end
	if scope.sizes_n > 4000 then scope.sizes, scope.sizes_n = {}, 0 end
	v = Render.TextSize(font, size, text)
	scope.sizes[key] = v
	scope.sizes_n = scope.sizes_n + 1
	return v
end
--#endregion

--#region Data
local HERO_PLAN = use("assets.dc_hero_plan")
local BDATA = use("assets.dc_build_data")
local SOUVENIR_TIER = BDATA.SOUVENIR_TIER
local OPTION_TITLES = BDATA.OPTION_TITLES
local ITEM_BY_TITLE = BDATA.ITEM_BY_TITLE
local GOLD_PER = BDATA.GOLD_PER
local ITEM_DATA = BDATA.ITEM_DATA
local SHARD_OF = BDATA.SHARD_OF
local RARITY = BDATA.RARITY
local TIER_POINTS = BDATA.TIER_POINTS
local SHOPKEEPER = BDATA.SHOPKEEPER
--#endregion
--#region Events
-- shop and dialog open/close arrive as CUserMsg_CustomGameEvent (148): event name + base64 KV blob
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64_index = {}
for i = 1, #B64 do b64_index[B64:sub(i, i)] = i - 1 end

local function from_base64(text)
	local out, bits, count = {}, 0, 0
	for ch in text:gmatch("[%w%+/]") do
		bits = bits * 64 + b64_index[ch]
		count = count + 6
		if count >= 8 then
			count = count - 8
			local byte = math.floor(bits / 2 ^ count) % 256
			out[#out + 1] = string.char(byte)
			-- keep only the bits not used yet, or the number grows past float precision
			bits = bits % 2 ^ count
		end
	end
	return table.concat(out)
end

-- "VBKV" | crc32 | body; body = 0x00 name 0x00 | (type, key, value)... | 0x0B
local function read_kv(blob)
	if blob:sub(1, 4) ~= "VBKV" then return nil end
	local pos = 9
	local function cstring()
		local stop = blob:find("\0", pos, true)
		if not stop then return nil end
		local s = blob:sub(pos, stop - 1)
		pos = stop + 1
		return s
	end
	if blob:byte(pos) ~= 0 then return nil end
	pos = pos + 1
	cstring()
	local out = {}
	while pos <= #blob do
		local kind = blob:byte(pos)
		pos = pos + 1
		if kind == 8 or kind == 11 then return out,true end
		local key = cstring()
		if not key then break end
		if kind == 1 then
			out[key] = cstring()
		elseif kind == 2 or kind == 3 then
			local fmt = kind == 2 and "<i4" or "<f"
			out[key] = string.unpack(fmt, blob, pos)
			pos = pos + 4
		else
			break
		end
	end
	return out
end

local B = {} -- forward declaration so net handlers, read_craftable_specials & refresh_shop can access B at runtime
---@type {npc:string, entindex:integer?, opened:number, options_logged?:boolean}?
-- Track the native toggle without binding callbacks to or replacing Umbrella widgets.
do
	local ru=PAGES.is_ru
	local custom,native,disabled=0,1,2
	local rows,choices={},ru and {"Авто","Не трогать","Прятать первым","В основу","Подмена"} or {"Auto","Never move","Hide first","Equip","Substitute"}
	local last_native,initialized,busy,waiting
	local previous_risk,previous_report,previous_names
	local next_read,next_rows,previous_status,previous_hint,previous_plan,previous_result,previous_lock=0,0
	local titles={item_ultimate_scepter="Aghanim's Scepter",item_ultimate_scepter_2="Aghanim's Blessing",
		item_greater_crit="Daedalus",item_lesser_crit="Crystalys",item_travel_boots="Boots of Travel",
		item_travel_boots_2="Boots of Travel 2",item_assault="Assault Cuirass",item_sheepstick="Scythe of Vyse",
		item_boots="Boots of Speed",item_basher="Skull Basher",item_vladmir="Vladmir's Offering"}
	local function title(name)
		return titles[name] or (name:gsub("^item_",""):gsub("^dc_",""):gsub("_"," "):gsub("%f[%a]%a",string.upper))
	end
	local function invalidate()
		B._swap_skip_sig=nil
		B.swap_next=0
		next_rows=0
	end
	local function rule(name)
		local row=rows[name]
		if not row then
			local id="Swap policy "..name
			local w=ui.swap_rules:Find(id) or ui.swap_rules:Combo(id,choices,0)
			w:ToolTip(ru and "«Не трогать» запрещает оба свапа. «Прятать первым» действует даже для Аганима и сапог. «В основу» возвращает вещь в 1–6 и не прячет. «Подмена» разрешает временно вынуть вещь из рюкзака. Её может украсть ящик."
				or "Never move excludes both swaps. Hide first includes boots and Scepter. Equip prioritizes slots 1–6 and never hides the item. Substitute allows temporary use of its backpack slot. The box may steal the substitute.")
			w:SetCallback(invalidate)
			w:ForceLocalization(title(name))
			row={w=w}
			rows[name]=row
		end
		return row.w:Get()
	end
	B.swap_rule=rule
	B.swap_rows=rows
	-- Share the existing, throttled inventory preview with Quick start and
	-- the in-game notice. A slot in use by our own swap isn't a full pack.
	local shared=use("assets.dc_shared")
	local pack_full,warning
	local function box_issue()
		if B.swap_native or B.box_native_paused or waiting then return end
		if not ui.enable:Get() then return "helper" end
		if not B.swap_custom or not ui.box_swap:Get() then return "off" end
		if pack_full and not B.pending_swap and not (B.box_layout and B.box_layout.current>0) then return "full" end
	end
	local messages={
		helper={"Гробы · включите «Лавка → Помощник сборки»","Boxes · enable Shop → Build helper"},
		off={"Гробы · свап выключен. Проверьте «Лавка → Свап предметов»","Box swaps off. Check Shop → Item swaps"},
		full={"Гробы · освободите место в рюкзаке или выберите «Подмена»","Boxes · free a backpack slot or mark a Substitute"},
	}
	function PAGES.box_status()
		local issue=box_issue()
		if issue then return messages[issue][ru and 1 or 2] end
		if B.box_native_paused or B.box_eul_hold then return ru and "Гробы · сначала Еул" or "Boxes · cyclone first" end
		if B.swap_native or waiting then return ru and "Гробы · Umbrella" or "Boxes · Umbrella" end
		return ui.box_cycle:Get() and (ru and "Гробы · быстрый свап" or "Boxes · fast swaps")
			or (ru and "Гробы · прятать до конца угрозы" or "Boxes · hold until safe")
	end
	function B.clear_box_warning()
		pack_full=nil
		if not warning then return end
		warning=nil
		local notices=routines.notices
		for i=#notices,1,-1 do
			if notices[i].key=="box_warning" then table.remove(notices,i) end
		end
	end
	local function check_protection(hero,full)
		local issue
		pack_full=full
		if hero and B.box_final() and not shared.in_airlock and routines.autoplay_state() and Entity.IsAlive(hero) then
			issue=box_issue()
		end
		if issue==warning then return end
		B.clear_box_warning()
		pack_full,warning=full,issue
		if issue then
			routines.notice("box_warning",messages[issue][1],messages[issue][2])
			Log.Write("[Build] "..messages[issue][1])
		end
	end
	local function refresh_rows(hero)
		local show=B.swap_custom and (ui.auto_swap:Get() or ui.box_swap:Get())
		local visible,priority,capacity,equipped={},0,0,0
		if hero and show then
			for i=0,8 do
				local it=NPC.GetItemByIndex(hero,i)
				local name=it and Ability.GetName(it)
				if i>=6 and (not name or B.swap_substitute(hero,name,it)) then capacity=capacity+1 end
				if name and rule(name)==3 then equipped=equipped+1 end
				if name and not visible[name] then
					if rule(name)==2 and i<6 then priority=priority+1 end
					visible[name]=i
				end
			end
		end
		check_protection(hero,hero and show and capacity==0)
		for name,row in pairs(rows) do
			local slot=visible[name]
			if slot~=row.slot or not row.ready then
				row.w:Visible(slot~=nil)
				if slot then
					local prefix=slot>=6 and (ru and "Р" or "B")..(slot-5) or tostring(slot+1)
					row.w:ForceLocalization(prefix.." · "..title(name))
				end
				row.slot,row.ready=slot,true
			end
		end
		local hint
		local o=B.swap_observation
		if not show and B.swap_native and o and o.hero==hero and o.mode=="Umbrella" and o.before
			and o.hp<o.before and GameRules.GetGameTime()<=o.until_t then
			hint=string.format(ru and "Umbrella · макс. HP %d из %d до свапа" or "Umbrella · max HP %d of %d before swap",o.hp,o.before)
		end
		if show then
			local check=B.box_recovery
			local hp=hero and hero==B.swap_hero and check and ui.box_swap:Get() and not B.box_layout
				and B.swap_report and B.swap_report.peak>0 and GameRules.GetGameTime()>=check.at
				and GameRules.GetGameTime()-check.at<9 and Entity.GetMaxHealth(hero)
			if hp and hp<check.hp then
				hint=string.format(ru and "Макс. HP · %d из %d до свапа" or "Max HP · %d of %d before swap",hp,check.hp)
			elseif not next(visible) then hint=ru and "Вещи появятся в матче" or "Items appear during play"
			elseif ui.box_swap:Get() and ui.swap_only:Get() and priority==0 then hint=ru and "Нет выбранных в 1–6" or "No priorities in slots 1–6"
			elseif ui.box_swap:Get() and capacity==0 then hint=ru and "Рюкзак полон · выберите «Подмена»" or "Full backpack · select Substitute"
			elseif ui.auto_swap:Get() and ui.equip_only:Get() and equipped==0 then hint=ru and "Выберите вещи «В основу»" or "Mark items as Equip"
			else hint=ru and "1–6 · слоты, Р · рюкзак" or "1–6 · slots, B · backpack" end
		end
		local plan,risk,names
		if hero and show and ui.box_swap:Get() and B.box_plan then
			if B.box_layout then
				plan=B.box_layout.cycle and (ru and "Вернул вещей · " or "Items cycled · ")..B.box_layout.cycled
					or (ru and "В рюкзаке · " or "Sheltered · ")..B.box_layout.current
			elseif capacity>0 then
				local list=B.box_plan(hero)
				local slots={}
				local important,selected={},{}
				for i=1,(ui.box_cycle:Get() and #list or math.min(capacity,#list)) do
					local row=list[i]
					slots[i]=tostring(row.slot+1)
					selected[i]=slots[i].." · "..title(row.name)
					if B.swap_hp_bonus(row.slot,row.item,row.name) then important[#important+1]=slots[i] end
				end
				if #important>0 then risk=(ru and "Риск снижения HP · " or "HP at risk · ")..table.concat(important,", ") end
				if #slots>0 then
					names=table.concat(selected,"\n")
					local prefix=ui.box_cycle:Get() and (ru and "Порядок свапа · " or "Fast swap order · ")
						or (ru and "Спрячет слоты · " or "Will hide · ")
					plan=prefix..table.concat(slots,", ")
				else
					plan=ru and "Нет вещей для ящика" or "No items to hide"
				end
			end
		end
		local result,report
		if hero and show and ui.box_swap:Get() then
			local layout,last=B.box_layout,B.swap_report
			if layout then
				if layout.failed and layout.failed>=2 then
					result=ru and "Перенос не подтверждён" or "Move unconfirmed"
				elseif layout.clear then
					result=ru and "Возвращаю в слоты" or "Restoring slots"
				elseif B.pending_swap then
					result=ru and "Жду подтверждения" or "Waiting for confirmation"
				elseif layout.resumes then
					result=ru and "Новая угроза при возврате" or "New threat during restore"
				end
			elseif last and last.hero==hero and GameRules.GetGameTime()>=last.at then
				report=last
				if last.timeout then
					result=ru and "Вернулись не все вещи" or "Restore incomplete"
				elseif last.peak==0 then
					result=ru and "Ящик · перенос не подтверждён" or "Box · no confirmed move"
				elseif last.cycled then
					result=string.format(ru and "Быстрый свап · вернул %d за %.2f с" or "Fast swaps · %d returned in %.2fs",last.cycled,last.cycle_time)
				else
					result=string.format(ru and "Ящик · %d шт. · возврат %.2f с" or "Box · %d held · back in %.2fs",last.peak,last.elapsed)
				end
			end
		end
		local lock
		if hero and show and ui.box_swap:Get() then
			local layout,last=B.box_layout,B.swap_report
			if layout then
				if layout.locked_since then lock=ru and "Ждём конца оглушения или каста" or "Waiting for stun or channel" end
			elseif last and last.hero==hero and last.peak>0 and GameRules.GetGameTime()>=last.at then
				if (last.locked or 0)>=0.05 then
					lock=string.format(ru and "Из них под контролем · %.2f с" or "Stun or channel · %.2fs",last.locked)
				elseif last.resumes then
					lock=string.format(ru and "Прерываний возврата · %d" or "Restores interrupted · %d",last.resumes)
				end
			end
		end
		if previous_lock~=(lock or false) then
			if lock then ui.swap_lock:ForceLocalization(lock) end
			ui.swap_lock:Visible(lock~=nil)
			previous_lock=lock or false
		end
		if previous_report~=report then
			local tip=result_help
			if report then
				local lines={}
				if report.redirected then
					lines[#lines+1]=ru and "Исходный слот занят, предмет возвращён в свободный" or "Original slot occupied, item equipped in a free slot"
				end
				for slot=1,6 do
					local name=report.items and report.items[slot]
					if name then lines[#lines+1]=slot.." · "..title(name) end
				end
				if report.orders then
					lines[#lines+1]=string.format(ru and "Подтверждено переносов · %d из %d" or "Confirmed moves · %d of %d",
						report.confirmed or 0,report.orders)
				end
				if (report.resumes or 0)>0 then
					lines[#lines+1]=(ru and "Прерываний возврата · " or "Restores interrupted · ")..report.resumes
				end
				if (report.locked or 0)>=0.05 then
					lines[#lines+1]=string.format(ru and "Под контролем · %.2f с" or "Stun or channel · %.2fs",report.locked)
				end
				if #lines>0 then tip=table.concat(lines,"\n").."\n\n"..tip end
			end
			ui.swap_result:ToolTip(tip)
			previous_report=report
		end
		if previous_names~=names then
			ui.swap_plan:ToolTip(names and (names.."\n\n"..plan_help) or plan_help)
			previous_names=names
		end
		if previous_result~=(result or false) then
			if result then ui.swap_result:ForceLocalization(result) end
			ui.swap_result:Visible(result~=nil)
			previous_result=result or false
		end
		if previous_risk~=(risk or false) then
			if risk then ui.swap_risk:ForceLocalization(risk) end
			ui.swap_risk:Visible(risk~=nil)
			previous_risk=risk or false
		end
		if previous_plan~=(plan or false) then
			if plan then ui.swap_plan:ForceLocalization(plan) end
			ui.swap_plan:Visible(plan~=nil)
			previous_plan=plan or false
		end
		if previous_hint~=(hint or false) then
			if hint then ui.swap_hint:ForceLocalization(hint) end
			ui.swap_hint:Visible(hint~=nil)
			previous_hint=hint or false
		end
	end
	local function native_widget()
		local w=PAGES.find("Main","Final Boss","The Box Inventory Shuffle") or PAGES.find("","Final Boss","The Box Inventory Shuffle")
		if w and w.Get and w.Set then
			local ok,on=pcall(w.Get,w)
			if ok and type(on)=="boolean" then return w,on end
		end
	end
	local prefer_eul,paused,manual
	local function sync_mode(changed)
		if busy then return end
		busy=true
		local widget,on=native_widget()
		local mode=ui.swap_mode:Get()
		local restoring=B.box_layout or B.pending_swap
		-- An explicit change in either menu supersedes a temporary pause.
		if paused and (on or changed and mode~=native) then
			paused=nil
			manual=on and prefer_eul
		end
		-- An existing or manually enabled native helper owns the inventory.
		if widget and not changed and not waiting and not paused and on~=last_native then
			if on then mode=native
			elseif initialized and last_native==true and mode==native then mode=disabled end
			if ui.swap_mode:Get()~=mode then ui.swap_mode:Set(mode) end
		end
		-- A user can also toggle the built-in switch on its own page, mid-return.
		waiting=mode==native and not not restoring
		local pause=mode==native and prefer_eul and not manual and not waiting and (paused or on)
		local desired=mode==native and not waiting and not pause
		if pause and on then
			routines.notice("box_eul","Готов Еул · временно отключаем свап Umbrella, затем восстановим",
				"Cyclone ready · temporarily pausing Umbrella box shuffle, then restoring it")
		end
		if widget and on~=desired and (changed or desired or waiting or pause) then
			pcall(widget.Set,widget,desired)
			widget,on=native_widget()
			if pause and on==false then
				paused=true
			elseif pause and on then
				manual=true
				routines.notice("box_eul","Не удалось приостановить свап Umbrella · контроль остаётся у Umbrella",
					"Could not pause Umbrella shuffle · Umbrella retains control")
			elseif on==desired then
				paused=nil
				routines.notice("swap",desired and "Umbrella · автосвап финала включён" or "Umbrella · автосвап финала выключен",
					desired and "Umbrella · final boss swap enabled" or "Umbrella · final boss swap disabled")
			end
		end
		B.box_native_paused=paused
		last_native=on
		initialized=true
		local ours=mode==custom and not on
		if ours~=B.swap_custom then invalidate() end
		B.swap_custom=ours
		B.swap_native=on==true
		local text
		if B.box_layout and not (ours and ui.box_swap:Get()) and (B.box_until or 0)>GameRules.GetGameTime() then
			text=ru and "Ждём проезда ящика" or "Waiting for box to pass"
		elseif waiting or (B.box_layout and not (ours and ui.box_swap:Get())) then text=ru and "Сначала вернём вещи" or "Restoring items first"
		elseif mode==native and not widget then text=ru and "Umbrella недоступна" or "Umbrella unavailable"
		elseif paused and pause then text=ru and "Сначала Еул · свап Umbrella на паузе" or "Cyclone first · Umbrella shuffle paused"
		elseif (on==true)~=desired then text=ru and "Проверьте Main → Final Boss" or "Check Main → Final Boss"
		elseif on then text=ru and "Ящик · Umbrella включена" or "Box · Umbrella enabled"
		elseif ours then text=ru and "Работает в автоигре" or "Runs during autoplay"
		else text=ru and "Свап выключен" or "Swaps disabled" end
		if text~=previous_status or changed then
			ui.swap_status:ForceLocalization(text)
			ui.auto_swap:Visible(ours)
				ui.equip_only:Visible(ours and ui.auto_swap:Get())
			ui.box_swap:Visible(ours)
			ui.box_cycle:Visible(ours and ui.box_swap:Get())
			ui.swap_limit:Visible(ours and ui.box_swap:Get() and not ui.box_cycle:Get())
			ui.swap_only:Visible(ours and ui.box_swap:Get())
			ui.swap_health:Visible(ours and ui.box_swap:Get())
			previous_status=text
			invalidate()
		end
		busy=false
	end
	function B.hold_box_native(want)
		want=want==true
		if prefer_eul==want then return end
		prefer_eul=want
		if not want then manual=nil end
		if paused or ui.swap_mode:Get()==native then sync_mode(false) end
	end
	function B.update_swap_ui(hero,now)
		now=now or os.clock()
		if now>=next_read or waiting and not (B.pending_swap or B.box_layout) then
			next_read=now+0.40
			sync_mode(false)
		end
		if now>=next_rows then
			next_rows=now+0.32
			refresh_rows(hero)
		end
	end
	ui.swap_mode:SetCallback(function() sync_mode(true) end)
	ui.box_eul:SetCallback(function()
		if not ui.box_eul:Get() then B.hold_box_native(false) end
	end)
	local function visibility()
		ui.box_cycle:Visible(B.swap_custom and ui.box_swap:Get())
		ui.swap_limit:Visible(B.swap_custom and ui.box_swap:Get() and not ui.box_cycle:Get())
		ui.swap_only:Visible(B.swap_custom and ui.box_swap:Get())
		ui.swap_health:Visible(B.swap_custom and ui.box_swap:Get())
		ui.equip_only:Visible(B.swap_custom and ui.auto_swap:Get())
		invalidate()
	end
	ui.box_swap:SetCallback(visibility)
	ui.box_cycle:SetCallback(visibility)
	ui.auto_swap:SetCallback(visibility)
	ui.swap_limit:SetCallback(invalidate)
	ui.swap_only:SetCallback(invalidate)
	ui.swap_health:SetCallback(invalidate)
	ui.equip_only:SetCallback(invalidate)
	sync_mode(false)
end

scope.dialog = nil -- {npc = unit name, entindex, opened}

local function on_custom_event(name, data)
	local hero = Heroes.GetLocal()
	local lp = Players and Players.GetLocal and Players.GetLocal() or nil
	local my_pid = lp and Player and Player.GetPlayerID and Player.GetPlayerID(lp) or nil
	if my_pid ~= nil and data.player_id ~= nil and data.player_id ~= my_pid then return end
	if hero and data.entindex_hero ~= nil and data.entindex_hero ~= Entity.GetIndex(hero) then return end
	if name == "interact_event_npc" then
		local npc_nm = data.event_npc_name or ""
		if npc_nm == SHOPKEEPER and scope.dialog and scope.dialog.npc == SHOPKEEPER and B and B.shop_panel_visible and B.shop_panel_visible() then
			-- Teammate opened shop while OUR shop is already open: keep our visit timestamp so buyer state doesn't reset!
			return
		end
		scope.dialog = {npc = npc_nm, entindex = data.entindex_event_npc, opened = os.clock()}
	elseif name == "interact_event_npc_response" then
		local dismissed = (data.dismiss or 0) == 1 or (data.event_npc_response or 0) == 0
		local non_shop_pick = scope.dialog and scope.dialog.npc ~= SHOPKEEPER and (data.event_npc_response or 0) > 0
		if dismissed or non_shop_pick then
			-- Ignore teammate shop close broadcast while OUR ShopIsOpen panel is still actively visible!
			if scope.dialog and scope.dialog.npc == SHOPKEEPER and B and B.shop_panel_visible and B.shop_panel_visible() then
				return
			end
			-- Clear immediately so souvenir/NPC hints vanish right after clicking an option;
			-- multi-step NPCs re-attach automatically via recover_dialog() if EventDialogActive stays set.
			scope.dialog = nil
			Config.WriteString("dc_shared", "npc_pick", "")
		end
	end
end

function build.OnPostReceivedNetMessage(msg)
	if msg.message_id ~= 148 then return end
	local js = protobuf.decodeToJSONfromObject(msg.msg_object)
	local name = js:match('"event_name":%s*"([^"]*)"')
	if name == "on_affix_socket_changed" then
		if B then
			local now = os.clock()
			B.socket_changed_at = now
			if B.socket_event then
				local encoded=js:match('"data":%s*"([^"]*)"')
				pcall(function()
					if not encoded then return B.socket_event({},now) end
					local data,complete=read_kv(from_base64(encoded))
					if complete then B.socket_event(data,now) end
				end)
			end
			B.sockets_full_sig = nil
			if B.pending_loose_move then
				B.loose_next = math.min(B.loose_next or (now + 0.18), now + 0.18)
			end
		end
		return
	end
	if name ~= "interact_event_npc" and name ~= "interact_event_npc_response" then return end
	local data64 = js:match('"data":%s*"([^"]*)"')
	local kv = data64 and read_kv(from_base64(data64)) or {}
	on_custom_event(name, kv)
end
--#endregion

--#region Hero
local function title_case(text)
	return (text:lower():gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end))
end

local function hero_key()
	local hero = Heroes.GetLocal()
	local key=hero and NPC.GetUnitName(hero):gsub("^npc_dota_hero_", "") or ""
	local base=key:gsub("_dc$","")
	return (base=="hoodwink" or HERO_PLAN[base]) and base or key
end

local function plan()
	return HERO_PLAN[hero_key()] or {items = {}, abilities = {}}
end

local function is_caster()
	return not plan().attacker
end

local ATTRIBUTE = {[0] = "str", [1] = "agi", [2] = "int"}

-- per-stat multiplier on gold value for this hero; primary attribute counts extra since it adds damage
local function hero_profile(v)
	local hero = Heroes.GetLocal()
	local is_att = plan().attacker
	local bias=B.loadout and B.loadout(hero_key())
	-- if replay data clearly builds right-click core (e.g. Act 2 Lina), adapt weights automatically
	if not bias and v and v.path then
		local att_c, spl_c = 0, 0
		for name in pairs(v.path) do
			local d = ITEM_DATA[name]
			if d and d.e == "a" then att_c = att_c + 1
			elseif d and d.e == "s" then spl_c = spl_c + 1 end
		end
		if att_c >= 3 and att_c > spl_c then is_att = true
		elseif spl_c >= 3 and spl_c > att_c then is_att = false end
	end
	if bias then is_att=bias.focus=="attack" end
	local attack = bias and bias.attack or (is_att and 0.78 or 0.25)
	local spell = 1 - attack
	local ranged = hero and NPC.IsRanged(hero)
	local surv = ui.survivability ~= nil and ui.survivability:Get() == true
	local w = {
		damage = 0.35 + 1.15 * attack, attack_speed = 0.35 + 1.15 * attack,
		lifesteal = (surv and 0.45 or 0.30) + attack * 0.95,
		attack_range = ranged and 0.35 + 1.1 * attack or 0,
		spell_amp = 0.35 + 1.18 * spell, cdr = 0.45 + 1.05 * spell, cast_range = 0.28 + 0.78 * spell,
		spell_lifesteal = (surv and 0.45 or 0.30) + spell * 0.95,
		mana = 0.40 + 0.50 * spell, mana_regen = 0.40 + 0.50 * spell,
		hp = surv and 1.08 or 0.80, armor = surv and 0.98 or 0.80, magic_res = surv and 0.98 or 0.78,
		hp_regen = surv and 0.85 or 0.60, evasion = 0.85, status_res = 0.82, ms = 0.65,
		str = surv and 0.88 or 0.72, agi = 0.78, int = 0.76,
	}
	local primary = hero and ATTRIBUTE[Hero.GetPrimaryAttribute(hero)]
	if primary then w[primary] = math.max(w[primary], 1.2) else w.str, w.agi, w.int = 1, 1, 1 end
	w.all = (w.str + w.agi + w.int) / 3
	return {w = w, effect = {a = 0.4 + attack, s = 0.4 + spell, n = 1}, surv = surv, attacker = is_att,
		hero=hero_key(),primary=primary,ranged=ranged,bias=bias}
end

local function strip_dc(name)
	return (name:gsub("_dc$", ""))
end

-- weight of an augment on this ability; nil when it isn't one of ours
local function ability_factor(ability)
	local hero = Heroes.GetLocal()
	if not hero then return nil end
	local key = hero_key()
	local short = strip_dc(ability)
	if short:sub(1, #key + 1) ~= key .. "_" then return nil end
	for i, stem in ipairs(plan().abilities) do
		if short:find(stem, 1, true) then return i == 1 and 1.6 or 1.2, i == 1 end
	end
	for i = 0, 23 do
		local a = NPC.GetAbilityByIndex(hero, i)
		if a and strip_dc(Ability.GetName(a)) == short then
			if Ability.IsUltimate(a) then return 1.1, false end
			-- the game rolls innate augments at half weight
			if Ability.IsInnate(a) then return 0.5, false end
			return Ability.GetLevel(a) > 0 and 0.9 or 0.6, false
		end
	end
	return 0.6, false
end
--#endregion

scope.B = B
	local function sync_ach_buy()
		local enabled=ui.ach_buy:Get()==true
		if ACH.mode_relics==enabled then return end
		ACH.mode_relics=enabled
		if B.release_shop then B.release_shop() end
	end
	ui.ach_buy:SetCallback(sync_ach_buy)
	sync_ach_buy()
scope.ITEM_BY_TITLE = ITEM_BY_TITLE
scope.RARITY = RARITY
scope.hero_key = hero_key
scope.plan = plan
scope.strip_dc = strip_dc
scope.ITEM_DATA = ITEM_DATA
scope.item_icon_path = BDATA.item_icon_path
scope.GOLD_PER = GOLD_PER
scope.STATS = STATS
scope.ui = ui
scope.HERO_PLAN = HERO_PLAN
scope.ability_factor = ability_factor
scope.S = S
scope.SHARD_OF = SHARD_OF
scope.title_case = title_case
scope.ACH = ACH
scope.SHOPKEEPER = SHOPKEEPER
scope.SOUVENIR_TIER = SOUVENIR_TIER
scope.hero_profile = hero_profile
scope.PAGES = PAGES
scope.measure = measure
scope.font = font
scope.TEXT = TEXT
scope.is_caster = is_caster
scope.TIER_POINTS = TIER_POINTS
scope.OPTION_TITLES = OPTION_TITLES
scope.build = build
end
