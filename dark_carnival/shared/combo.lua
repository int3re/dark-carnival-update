return function(scope)
local Config = scope.Config
local use = scope.use

-- Act 2 combo: hold the key and the hero spends the chosen spells and items on whatever is under
-- the cursor. Creep packs get the AoE aimed at their thickest spot; in the FFA arena heroes come first.
local combo = {}

local fight = use("assets.dc_fight")
local PAGES = use("assets.dc_menu")
local shared = use("assets.dc_shared")

--#region Text
local TEXT = {
	en = {
		group = "Combo", enable = "Enable", key = "Combo Key", abilities = "Abilities", items = "Items",
		enable_tip = "Hold the key: spells and items go off on the enemies near\nyour cursor. AoE is aimed where it hits the most, ultimates\nwait for heroes, bosses or a real pack, and creeps your\nattacks finish anyway don't get spells.\nHeroes in the FFA arena come first.",
		key_tip = "Held, not toggled.",
		abilities_tip = "Spells of your current hero. Sniper’s Take Aim slows movement and is off by default.",
		items_tip = "Fight items this mode sells. BKB, Manta and Eul's start off\nso the dodger keeps them for dodging.",
		no_hero = "Pick a hero first",
	},
	ru = {
		group = "Комбо", enable = "Включить", key = "Клавиша комбо", abilities = "Способности", items = "Предметы",
		enable_tip = "Держите клавишу: способности и предметы летят во врагов у\nкурсора. AoE бьёт туда, где заденет больше всего, ульта ждёт\nгероя, босса или большую пачку, а крипов, которых добьют\nатаки, спеллами не трогает. На FFA-арене сначала герои.",
		key_tip = "Нужно держать, а не нажать один раз.",
		abilities_tip = "Способности текущего героя. Take Aim у Снайпера замедляет движение и по умолчанию выключен.",
		items_tip = "Боевые предметы этого режима. BKB, Manta и Eul's выключены:\nих бережёт доджер.",
		no_hero = "Сначала выберите героя",
	},
}

local language_code = PAGES.language
local S = TEXT[language_code] or TEXT.en
--#endregion

--#region Menu
local CONFIG = "dc_combo"
local menu = PAGES.group(PAGES.fight, "Combo")
menu:ForceLocalization(language_code == "ru" and "Ручное комбо" or "Manual combo")
pcall(menu.Label, menu, language_code == "ru" and "Удержание клавиши приостанавливает бота" or "Hold key in fight (pauses Self-Play while held)", "\u{f05a}")

local ui = {}
PAGES.combo_ui=ui
ui.enable = menu:Find("Enable") or menu:Switch("Enable", true, "\u{f0e7}")
ui.enable:ForceLocalization(S.enable)
ui.enable:ToolTip(S.enable_tip)
ui.key = menu:Find("Combo Key") or menu:Bind("Combo Key", Enum.ButtonCode.KEY_SPACE, "\u{f11c}")
ui.key:ForceLocalization(S.key)
ui.key:ToolTip(S.key_tip)
-- Space typed in chat must not start a combo as the chat closes.
local combo_blocked = false
function shared.combo_held()
	if not ui.enable:Get() or not ui.key:IsDown() then
		combo_blocked = false
		return false
	end
	if shared.input_captured() or (shared.native_minigame and shared.native_minigame()) then combo_blocked = true end
	return not combo_blocked
end

-- the hero's spells; filled in once we know the hero
ui.abilities = menu:Find("Combo Abilities") or menu:MultiSelect("Combo Abilities", {}, true)
ui.abilities:ForceLocalization(S.abilities)
ui.abilities:ToolTip(S.abilities_tip)

-- BKB, Manta and the cyclones start off: the dodger keeps them for dodging
local item_list = {}
for _, name in ipairs(fight.COMBO_ITEMS) do
	item_list[#item_list + 1] = {name, fight.item_icon_path(name), not fight.ITEMS[name].dodge}
end
ui.items = menu:Find("Combo Items") or menu:MultiSelect("Combo Items", item_list, false)
ui.items:ForceLocalization(S.items)
ui.items:ToolTip(S.items_tip)
PAGES.reveal(ui.enable, ui.key, ui.abilities, ui.items)
--#endregion

--#region Abilities list
-- Each hero keeps its own picks, saved per spell name, so switching heroes doesn't lose them.
local shown = ""

---@param name string
---@return boolean
local function spell_allowed(name)
	local key,default=fight.spell_setting(name)
    return Config.ReadInt(CONFIG,key,default)==1
end

local function refresh_abilities(hero)
	local names = {}
	for _, ab in ipairs(fight.hero_spells(hero)) do names[#names + 1] = Ability.GetName(ab) end
	local key = table.concat(names, ",")
	if key == shown then return end
	shown = key
	local list = {}
	for _, name in ipairs(names) do list[#list + 1] = {name, fight.spell_icon_path(name), spell_allowed(name)} end
	ui.abilities:Update(list, true)
end

ui.abilities:SetCallback(function(this)
	for _, name in ipairs(this:List()) do
		local key=fight.spell_setting(name)
        Config.WriteInt(CONFIG,key,this:Get(name) and 1 or 0)
	end
end)
--#endregion

--#region Combo
local TAG = "dc_combo"
local SEARCH = 1600
local EARLY = {blink = true, toggle = true, buff = true, self = true, disable = true, pull = true}

local state = {next_action = 0, next_attack = 0, attack_target = nil, next_list = 0}

local function in_mode()
	return use("assets.dc_shared").level() == "camp"
end

-- Heroes near the cursor first (the FFA arena), then whatever is closest to the cursor.
local function pick_focus(units, cx, cy, hx, hy)
	local best, pick = math.huge, nil
	for _, u in ipairs(units) do
		local d = fight.dist(cx, cy, u.x, u.y)
		if u.hero and d < 900 and d < best then best, pick = d, u end
	end
	if pick then return pick end
	for _, u in ipairs(units) do
		local d = fight.dist(cx, cy, u.x, u.y)
		if d < 600 and d < best then best, pick = d, u end
	end
	return pick or fight.nearest(hx, hy, units)
end

local function try_items(ctx, early)
	local items = fight.items_in_order(ctx.hero, function(name) return fight.ITEMS[name] ~= nil and ui.items:Get(name) end)
	for _, item in ipairs(items) do
		local spec = fight.item_spec(item)
		if spec and (EARLY[spec.role] == true) == early and fight.use_item(item, ctx) then return true end
	end
	return false
end

local function try_spells(ctx)
	local name=NPC.GetUnitName(ctx.hero)
	local squirrel=name=="npc_dota_hero_hoodwink" or name=="npc_dota_hero_hoodwink_dc"
	local sniper=name=="npc_dota_hero_sniper" or name=="npc_dota_hero_sniper_dc"
	local timber=name=="npc_dota_hero_shredder" or name=="npc_dota_hero_shredder_dc"
	if timber then
		ctx.danger_fn,ctx.landing_safe=shared.danger_at,shared.landing_safe
		ctx.dodge_pending=shared.dc_dodger_pending
	end
	if sniper or squirrel or timber or name=="npc_dota_hero_kunkka" or name=="npc_dota_hero_kunkka_dc" then
		local fired,cp=fight.hero_brain_step(ctx.hero,ctx,function(ab)
			return ui.abilities:Get(Ability.GetName(ab))
		end)
		if fired then return cp end
		if sniper or squirrel or timber or fight.ship_pending(ctx.hero,TAG) then return nil end
	end
	for _, ab in ipairs(fight.hero_spells(ctx.hero)) do
		if ui.abilities:Get(Ability.GetName(ab)) and fight.cast_spell(ab, ctx) then
			return Ability.GetCastPoint(ab, true) or 0
		end
	end
	return nil
end

-- with nothing to press, keep hitting the focus, or walk to the cursor if there is nothing to hit
local function keep_attacking(ctx, now, cursor)
	if now < state.next_attack then return end
	local hero, player = ctx.hero, ctx.player
	if fight.largo_active(hero) then state.attack_target=nil; return end
	local target = ctx.focus
	if target then
		if state.attack_target ~= target.npc or not NPC.IsAttacking(hero) then
			Player.AttackTarget(player, hero, target.npc, false, ctx.push == true, true, TAG)
			state.attack_target = target.npc
		end
		state.next_attack = now + 0.3
	else
		if ctx.push then
			Player.PrepareUnitOrders(player, Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, cursor, nil,
				Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, hero, false, false, true, true, TAG)
		else
			NPC.MoveTo(hero, cursor, false, false, nil, true, TAG)
		end
		state.attack_target = nil
		state.next_attack = now + 0.15
	end
end

function combo.OnUpdate()
	if not ui.enable:Get() or not in_mode() then return end
	local hero = Heroes.GetLocal()
	if not hero then return end
	local now = shared.now()
	if now >= state.next_list then
		state.next_list = now + 1
		refresh_abilities(hero)
	end
	if not shared.combo_held() or (shared.player_driving and shared.player_driving(hero)) then
		state.attack_target = nil
		return
	end
	if not Entity.IsAlive(hero) or shared.dodging() then return end
	if fight.hw_charge(hero,GameRules.GetGameTime(),TAG,function(ab)
		return ui.abilities:Get(Ability.GetName(ab))
	end,shared.danger_at) then return end
	if now<state.next_action or fight.busy(hero) then return end
	local push = true
	if fight.recall_chakram(hero, TAG, push) then
		state.next_action = now + 0.1
		return
	end

	local hx, hy = fight.origin(hero)
	local cursor = Input.GetWorldCursorPos()
	local units = fight.enemies(hero, Entity.GetAbsOrigin(hero), SEARCH)
	local focus = #units > 0 and pick_focus(units, cursor.x, cursor.y, hx, hy) or nil
	local ctx = fight.context(hero, units, focus, TAG, push)

	if #units > 0 then
		if not fight.ship_pending(hero,TAG) and try_items(ctx, true) then
			state.next_action = now + 0.1
			return
		end
		local cast_point = try_spells(ctx)
		if cast_point then
			state.next_action = now + cast_point + 0.12
			state.attack_target = nil
			return
		end
		if fight.ship_pending(hero,TAG) then return end
		if try_items(ctx, false) then
			state.next_action = now + 0.1
			return
		end
	end
	keep_attacking(ctx, now, cursor)
end

function combo.OnGameEnd()
	combo_blocked = false
	shown = ""
	state.attack_target = nil
end
--#endregion

return combo
end
