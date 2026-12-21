return function(scope)
local use = scope.use

local helper = {}
local PAGES = use("assets.dc_menu")

--#region Text
local TEXT = {
	en = {
		boxes = "Mystery Shuffle", esp = "Show Prizes", unknown = "Show Unknown Boxes", auto = "Auto Open",
		life = "Extra Life", life_modes = {"Before 150 gold", "After 150 gold", "Last"},
		open_unknown = "Open Unknown Boxes",
		auto_tip = "Opens the three best boxes once the shuffle stops.\nBoxes with no known prize are skipped unless allowed below.",
		unknown_tip = "When fewer than three prizes are known, opens unlabelled boxes too.",
		visuals = "Visuals", roshan = "R'shan Danger Zone", objectives = "Objective Labels",
		roshan_tip = "R'shan's grab kills anything within 400.\nThe ring is drawn at 600 so there is time to turn away.",
		life_label = "+1 life", roshan_label = "R'shan %.0f",
		shrine = "Shrine", chest = "Chest", vip = "Pogo", crystal = "Crystal", cage = "Cage", outpost = "Outpost",
		button = "Button", egg = "Egg", tombstone = "Tombstone", lantern = "Lantern",
	},
	ru = {
		boxes = "Шкатулки-перевёртыши", esp = "Показывать призы", unknown = "Показывать неизвестные", auto = "Авто-открытие",
		life = "Доп. жизнь", life_modes = {"Перед 150 золота", "После 150 золота", "В конце"},
		open_unknown = "Открывать неизвестные",
		auto_tip = "Открывает три лучшие шкатулки, когда перемешивание\nзакончится. Шкатулки без известного приза пропускаются, если\nне разрешено ниже.",
		unknown_tip = "Если известно меньше трёх призов, открывает и шкатулки без метки.",
		visuals = "Визуал", roshan = "Зона Р'шана", objectives = "Метки целей",
		roshan_tip = "Захват Р'шана убивает в радиусе 400.\nКруг рисуется на 600, чтобы успеть отвернуть.",
		life_label = "+1 жизнь", roshan_label = "Р'шан %.0f",
		shrine = "Святыня", chest = "Сундук", vip = "Пого", crystal = "Кристалл", cage = "Клетка", outpost = "Аванпост",
		button = "Кнопка", egg = "Яйцо", tombstone = "Надгробие", lantern = "Фонарь",
	},
}

local language_code = PAGES.language
local S = TEXT[language_code] or TEXT.en
--#endregion

--#region Menu
---@param name string
---@param title string
---@return CMenuGroup
local function group(name, title)
	local g = PAGES.group(PAGES.helpers, name)
	g:ForceLocalization(title)
	return g
end

local ui = {}

local boxes_group = PAGES.minigames
local ru = PAGES.is_ru
-- Remove duplicate controls left over after a hot reload.
for _, name in ipairs({"Show Prizes","Show Unknown Boxes","Auto Open","Extra Life","Open Unknown Boxes"}) do
	local old=PAGES.find(PAGES.helpers,"Mystery Shuffle",name)
	if old then old:Visible(false) end
end

local function toggle(id,label,default,icon)
	local w=boxes_group:Find(id) or boxes_group:Switch(id,default,icon)
	w:ForceLocalization(label)
	return w
end

local eye,gift="\u{f06e}","\u{f06b}"
local native={}
local refresh_status
local function mirror(name,label,icon)
	local w=toggle(name,label,false,icon)
	local entry={}
	native[#native+1]=entry
	-- Read native settings on load. A saved mirror must never overwrite Umbrella.
	local function sync(write)
		local real=PAGES.find("Main","Minigames Helpers",name) or PAGES.find("","Minigames Helpers",name)
		if write and real and real.Set then pcall(real.Set,real,w:Get()) end
		local ok,value=false,nil
		if real and real.Get then ok,value=pcall(real.Get,real) end
		local available=ok and type(value)=="boolean"
		if entry.available~=available then
			w:Visible(available)
			entry.available=available
		end
		-- If the switch exists but cannot be read, avoid competing orders.
		entry.active=real~=nil and (not available or value)
		if available and w:Get()~=value then
			entry.syncing=true
			w:Set(value)
			entry.syncing=false
		end
	end
	entry.sync=sync
	w:SetCallback(function()
		if entry.syncing then return end
		sync(true)
		if refresh_status then refresh_status() end
	end)
	return entry
end

local reveal=mirror("Mystery Boxes Reveal",ru and "Призы шкатулок · Umbrella" or "Reveal prizes · Umbrella",eye)
local opener=mirror("Mystery Boxes Auto Open",ru and "Автооткрытие · Umbrella" or "Auto open · Umbrella",gift)
ui.backup=toggle("Mystery Boxes Backup",ru and "Резерв для шкатулок" or "Mystery Boxes backup",false,"\u{f2ea}")
ui.backup:ToolTip(ru and "Подменяет только выключенные или отсутствующие функции Umbrella. Включите до начала перемешивания."
	or "Only takes over disabled or missing Umbrella functions. Enable before the shuffle.")
ui.esp=toggle("Show Prizes",S.esp,true,eye)
ui.unknown=toggle("Show Unknown Boxes",S.unknown,false,"\u{f128}")
ui.auto=toggle("Auto Open",S.auto,true,gift)
ui.auto:ToolTip(S.auto_tip)
ui.life=boxes_group:Find("Extra Life") or boxes_group:Combo("Extra Life",S.life_modes,0)
ui.life:Icon("\u{f004}")
ui.life:ForceLocalization(S.life)
ui.open_unknown=toggle("Open Unknown Boxes",S.open_unknown,false,"\u{f059}")
ui.open_unknown:ToolTip(S.unknown_tip)

local function use_native()
	local bot=PAGES.bot_ui
	return bot and bot.enable:Get() and bot.sideshows:Get() and bot.native_games:Get()
end
local status=boxes_group:Find("Box backup status") or boxes_group:Label("Box backup status")
local previous
refresh_status=function()
	local esp=ui.esp:Get() and not reveal.active
	local auto=ui.auto:Get() and not opener.active
	local text
	if use_native() then text=ru and "Шкатулки · Umbrella" or "Boxes · Umbrella"
	elseif esp and auto then text=ru and "Резерв · призы и открытие" or "Backup · prizes and opening"
	elseif esp then text=ru and "Резерв · только призы" or "Backup · prizes only"
	elseif auto then text=ru and "Резерв · только открытие" or "Backup · opening only"
	else text=ru and "Резерв не задействован" or "Backup idle" end
	if text~=previous then status:ForceLocalization(text); previous=text end
end

local function visibility()
	local backup=ui.backup:Get()
	status:Visible(backup)
	refresh_status()
	ui.esp:Visible(backup)
	ui.auto:Visible(backup)
	ui.unknown:Visible(backup and ui.esp:Get())
	ui.life:Visible(backup and ui.auto:Get())
	ui.open_unknown:Visible(backup and ui.auto:Get())
end
ui.backup:SetCallback(visibility)
ui.esp:SetCallback(visibility)
ui.auto:SetCallback(visibility)
visibility()

local next_sync=0
local function sync_settings()
	for _,entry in ipairs(native) do entry.sync(false) end
	refresh_status()
	next_sync=os.clock()+0.5
end
sync_settings()

function helper.OnFrame()
	if os.clock()>=next_sync and Menu.Opened() then sync_settings() end
end

local function draw_prizes()
	return ui.backup:Get() and not use_native() and ui.esp:Get() and not reveal.active
end

local function open_boxes()
	return ui.backup:Get() and not use_native() and ui.auto:Get() and not opener.active and use("assets.dc_shared").box_orders_allowed()
end

local visuals_group = group("Visuals", language_code == "ru" and "Метки на карте" or "Map markers")
ui.roshan = visuals_group:Find("R'shan Danger Zone") or visuals_group:Switch("R'shan Danger Zone", true, "\u{f714}")
ui.roshan:ForceLocalization(S.roshan)
ui.roshan:ToolTip(S.roshan_tip)
ui.objectives = visuals_group:Find("Objective Labels") or visuals_group:Switch("Objective Labels", true, "\u{f024}")
ui.objectives:ForceLocalization(S.objectives)

ui.font = Render.LoadFont("Inter", Enum.FontCreate.FONTFLAG_ANTIALIAS, 600)
--#endregion

local maps = {camp = true, funhouse = true, funhouse2 = true, funhouse3 = true, mystery_box_arena = true}

local function in_mode()
	return Engine.IsInGame() and maps[use("assets.dc_shared").level()] == true
end

local function position(v)
	if v and v:Length() < math.huge then
		return v:Clone()
	end
end

---@param center Vector
---@param radius number
---@param color Color
---@param thickness number
local function ground_circle(center, radius, color, thickness)
	local run = {}
	for i = 0, 40 do
		local angle = i / 40 * math.pi * 2
		local point = Vector(center.x + math.cos(angle) * radius, center.y + math.sin(angle) * radius, center.z)
		local screen, visible = Render.WorldToScreen(point)
		if visible and screen then
			run[#run + 1] = screen
		else
			if #run > 1 then Render.PolyLine(run, color, thickness) end
			run = {}
		end
	end
	if #run > 1 then Render.PolyLine(run, color, thickness) end
end

---@param text string
---@param world Vector
---@param color Color
---@param size number
local function label_at(text, world, color, size)
	local screen, visible = Render.WorldToScreen(world)
	if not visible or not screen then return end
	local width = Render.TextSize(ui.font, size, text).x
	local at = Vec2(screen.x - width / 2, screen.y)
	Render.Text(ui.font, size, text, Vec2(at.x + 1, at.y + 1), Menu.Style("shadow"))
	Render.Text(ui.font, size, text, at, color)
end

--#region Mystery Shuffle
-- the drop effect's control point 2 encodes the prize; tie it to the nearest box before the shuffle
local gold = Color(246, 209, 148, 255)
local white = Color(255, 244, 218, 255)
local gray = Color(205, 191, 159, 255)
local colors = {["500"] = gold, ["150"] = gold, ["+3"] = white, life = white}
local box_name = "npc_dota_dark_carnival_ringmaster_box"
local drop = "modifier_dark_carnival_mystery_box_drop"
local hidden = "modifier_dark_carnival_mystery_box_in_box"
local open_ability = "dark_carnival_mystery_box_open"
local owners = {"prize", "modifier", "attached"}

local state = {
	boxes = {},
	effects = {},
	locked = false,
}

function state.reset()
	state.boxes = {}
	state.effects = {}
	state.locked = false
	state.saw_any_label = false
	state.last_update = nil
	state.next_scan = nil
	state.last_move = nil
	-- Don't let stale Mystery Box pick state leak across resets/matches
	local sh = use("assets.dc_shared")
	if sh then sh.mbox = nil end
	state.order = nil
	state.ordered_at = nil
end

function state.lock()
	state.locked = true
	state.effects = {}
end

local function is_box(entity)
	if not entity or not Entity.IsEntity(entity) then
		return false
	end
	-- (the client-side class name too: from the v2.4.2 script by another author)
	local cn = Entity.GetClassName(entity)
	return cn == "CDOTA_DarkCarnival_RingmasterBox" or cn == "C_DOTA_DarkCarnival_RingmasterBox"
		or Entity.GetUnitName(entity) == box_name
end

local function still_closed(box)
	if box.opened then
		return false
	end

	local value = Entity.GetField(box.entity, "m_nBoxState", false)
	if not value or math.tointeger(value) ~= value then
		return false
	end

	-- any state from 5 up is an opened box (v2.4.2 script by another author; it was 5 alone)
	if value >= 5 then
		box.opened = true
		return false
	end
	return value >= 0 and value < 5
end

function state.scan()
	local entities = Entities.GetAll()
	if type(entities) ~= "table" then
		return
	end

	local found = {}
	local same_round = false
	for _, entity in pairs(entities) do
		local id = is_box(entity) and Entity.GetIndex(entity)
		if id then
			local box = state.boxes[id]
			if box and box.entity == entity then
				same_round = true
				found[id] = box
			else
				found[id] = {entity = entity}
			end
		end
	end
	if next(state.boxes) and not same_round then
		state.reset()
	end
	state.boxes = found
end

local function read_label(v)
	if not v then
		return
	end
	local x, y = v.x, v.y
	if math.abs(x) < 0.01 and math.abs(y - 1.5) < 0.06 then
		return "500"
	end
	if math.abs(x) < 0.01 and math.abs(y - 0.7) < 0.06 then
		return "150"
	end
	if math.abs(x - 2) < 0.01 and math.abs(y - 1) < 0.06 then
		return "+3"
	end
	if math.abs(x - 3) < 0.01 and math.abs(y - 1) < 0.06 then
		return "life"
	end
end

local function nearest_box(pos)
	local nearest
	local first, second = math.huge, math.huge
	for _, box in pairs(state.boxes) do
		if box.pos and not box.opened then
			local d = pos:Distance2D(box.pos)
			if d < first then
				second = first
				first = d
				nearest = box
			elseif d < second then
				second = d
			end
		end
	end
	if first <= 96 and second - first >= 24 then
		return nearest
	end
end

local function find_owner(id)
	if not id or math.tointeger(id) ~= id then
		return
	end
	if id < 0 or id >= 32768 then
		return
	end

	local entity = Entity.Get(id)
	if not entity or not Entity.IsEntity(entity) then
		return
	end
	if Entity.GetIndex(entity) == id then
		return entity
	end
end

local function locate_prize(effect)
	local box, origin, owner
	for _, field in ipairs(owners) do
		local entity = effect.owners[field]
		if entity and Entity.IsEntity(entity) then
			local visible_prize = effect.zero
			if Entity.IsNPC(entity) then
				if NPC.HasModifier(entity, hidden) then
					return
				end
				visible_prize = visible_prize or NPC.HasModifier(entity, drop)
			end
			if visible_prize then
				local pos = position(Entity.GetAbsOrigin(entity))
				local nearby = pos and nearest_box(pos)
				if nearby then
					if box and nearby ~= box then
						return
					end
					box, origin, owner = nearby, pos, entity
				end
			end
		end
	end
	if box then
		return box, origin, owner
	elseif effect.zero and effect.pos then
		return nearest_box(effect.pos), effect.pos, effect
	end
end

local function remember_prize(effect, now)
	local age = now - effect.created
	if age >= 0 and age < 0.75 then
		for field, id in pairs(effect.ids) do
			if not effect.owners[field] then
				effect.owners[field] = find_owner(id)
			end
		end
	end

	if not effect.label then
		return
	end
	local box, pos, owner = locate_prize(effect)
	if not pos or not box or box.label == false then
		effect.candidate = nil
		return
	end
	if effect.box and box ~= effect.box then
		effect.candidate = nil
		return
	end
	local same_prize = effect.candidate == box and effect.owner == owner
	if not same_prize or not effect.origin or pos:Distance2D(effect.origin) > 8 then
		effect.candidate = box
		effect.owner = owner
		effect.origin = pos
		effect.since = now
		return
	end
	if now - effect.since < 0.15 then
		return
	end

	if not box.label then
		box.label = effect.label
		box.owner = owner
		box.anchor = box.pos
		state.saw_any_label = true
	elseif box.label ~= effect.label or box.owner ~= owner then
		box.label = false
		return
	end
	effect.box = box
end

---@param label string|false|nil
---@return number|nil
local function prize_rank(label)
	if label == "500" then return 1 end
	local life_mode = ui.life:Get()
	if label == "life" then return life_mode == 0 and 2 or life_mode == 1 and 4 or 6 end
	if label == "150" then return 3 end
	if label == "+3" then return 5 end
	if label == nil and ui.open_unknown:Get() then return 7 end
end

-- Picks are worked out from every closed box at once, so the ESP can number them
-- and the opener can take them one by one without changing its mind halfway.
-- Among boxes of one prize (there are a dozen 500s) the order used to be whatever table.sort made of
-- them, different on every update: the numbers on screen jumped about, and so did the box to open first
-- (seventh test, 2026-12-09: the hero turned from 1 to 2 halfway there). Now: the prize, then the order
-- they had last time, then the nearest to the hero.
local function plan_picks()
	local hero = Heroes.GetLocal()
	local hp = hero and Entity.GetAbsOrigin(hero)
	local list = {}
	for _, box in pairs(state.boxes) do
		if box.pos and still_closed(box) then
			local rank = prize_rank(box.label)
			if rank then
				list[#list + 1] = {box = box, rank = rank, prev = box.prev_pick or 99,
					d = hp and box.pos:Distance2D(hp) or 0, id = Entity.GetIndex(box.entity)}
			end
		end
	end
	table.sort(list, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.prev ~= b.prev then return a.prev < b.prev end
		if math.abs(a.d - b.d) > 1 then return a.d < b.d end
		return a.id < b.id
	end)
	for _, box in pairs(state.boxes) do box.prev_pick = nil end
	local picks = {}
	for i = 1, math.min(3, #list) do
		picks[i] = list[i].box
		list[i].box.pick = i
		list[i].box.prev_pick = i
	end
	return picks
end


---@param target table the best closed box from plan_picks
local function auto_open(now, target)
	local hero = Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then return end
	if NPC.IsChannellingAbility(hero) then return end
	local sh = use("assets.dc_shared")
	if sh and sh.player_driving and sh.player_driving(hero) then return end
	local pick_phase = sh and sh.mbox_pick_phase ~= nil
	-- Check for dedicated Mystery Box open ability first (any visible activated open ability)
	local ability = use("assets.dc_shared").hero_spell(hero, open_ability, true)
	-- (hidden: dark_carnival_mystery_box_open is castable while hidden, and is how a box opens)
	local spell_ready = ability and Ability.IsActivated(ability)
	if not spell_ready then
		for i = 0, 23 do
			local a = NPC.GetAbilityByIndex(hero, i)
			if a and not Ability.IsHidden(a) and Ability.IsActivated(a) then
				local an = (Ability.GetName(a) or ""):lower()
				if an:find("mystery_box", 1, true) and an:find("open", 1, true) then
					ability, spell_ready = a, true
					break
				end
			end
		end
	end
	-- The boxes slide around for a while after the last swap; wait until they sit still
	local still_after_lock = state.locked and state.last_move and (now - state.last_move >= 1.1)
	local still_in_pick = pick_phase and (not state.last_move or now - state.last_move >= 0.9)
	if not still_after_lock and not still_in_pick then return end
	if state.order == target and state.ordered_at and now - state.ordered_at < 1.6 then return end
	-- Umbrella can be enabled directly between menu polls.
	opener.sync(false)
	refresh_status()
	if not open_boxes() then return end
	if spell_ready then
		if not Ability.IsCastable(ability, NPC.GetMana(hero)) then return end
		Ability.CastTarget(ability, target.entity, false, false, false, "dc_helper")
		state.order, state.ordered_at = target, now
	else
		-- Act 2 opens Ringmaster boxes via right-click interact (MOVE_TO_TARGET channel) without a separate spell
		local lp = Players.GetLocal()
		if not lp or not target.entity or not Entity.IsEntity(target.entity) then return end
		Player.PrepareUnitOrders(
			lp, Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_TARGET,
			target.entity, Vector(0, 0, 0), nil,
			Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, hero,
			false, false, false, false, "dc_helper"
		)
		state.order, state.ordered_at = target, now
	end
end

local function update_boxes(now)
	if state.last_update and now < state.last_update then
		state.reset()
	end
	if not state.next_scan or now >= state.next_scan then
		state.scan()
		-- Walk every entity rapidly during Mystery Box rounds; back off to 1.5s during normal combat to avoid FPS spikes
		local active_boxes = next(state.boxes) ~= nil or next(state.effects) ~= nil
		state.next_scan = now + (active_boxes and 0.45 or 1.5)
	end
	state.last_update = now

	local had_boxes = next(state.boxes) ~= nil
	for id, box in pairs(state.boxes) do
		if not is_box(box.entity) or Entity.GetIndex(box.entity) ~= id then
			state.boxes[id] = nil
		else
			still_closed(box)
			local pos = position(Entity.GetAbsOrigin(box.entity))
			if pos and box.pos and pos:Distance2D(box.pos) > 2 then
				state.last_move = now
			end
			box.pos = pos
			if not box.pos then
				box.label = false
			elseif box.anchor and not state.locked then
				if box.pos:Distance2D(box.anchor) > 12 then
					state.lock()
				end
			end
		end
	end
	if had_boxes and not next(state.boxes) then
		state.reset()
		return
	end
	for index, effect in pairs(state.effects) do
		local age = now - effect.created
		if age < 0 then
			state.effects[index] = nil
		elseif age > 15 and not effect.box then
			state.effects[index] = nil
		else
			remember_prize(effect, now)
		end
	end

	if next(state.boxes) then
		for _, box in pairs(state.boxes) do box.pick = nil end
		local picks = plan_picks()
		local sh = use("assets.dc_shared")
		if sh then
			-- The time marks go out on the shared clock, the one self-play reads them against. This module's
			-- own clock is GlobalVars.GetCurTime: put next to game time as it was, "fresh for 2.5 s" and
			-- "still for 1.5 s" compared two different clocks.
			local shared_now = sh.now()
			-- All the picks in their order, whether any prize was seen and the Open Unknown Boxes setting
			-- (self-play goes down the picks and opens an unknown box only when the settings allow it); sent
			-- while there are boxes, picks or not (from the v2.4.2 script by another author)
			local out_picks = {}
			for i, b in ipairs(picks) do out_picks[i] = {entity = b.entity, label = b.label} end
			sh.mbox = {
				pick = picks[1] and picks[1].entity or nil,
				label = picks[1] and picks[1].label or nil,
				picks = out_picks,
				saw_any_label = state.saw_any_label == true,
				open_unknown = ui.open_unknown:Get(),
				locked = state.locked,
				last_move = state.last_move and (shared_now - (now - state.last_move)) or nil,
				at = shared_now,
			}
		end
		if picks[1] and open_boxes() then
			auto_open(now, picks[1])
		end
	else
		local sh = use("assets.dc_shared")
		if sh and sh.mbox then sh.mbox = nil end
	end
end

local function draw_box(box)
	local label = box.label
	local text = label == "life" and S.life_label or label or "?"
	if not label and not ui.unknown:Get() then
		return
	end
	local pos = position(Entity.GetAbsOrigin(box.entity))
	if not pos then
		return
	end
	local screen, visible = Render.WorldToScreen(Vector(pos.x, pos.y, pos.z + 95))
	if not visible or not screen then
		return
	end

	local x = screen.x - Render.TextSize(ui.font, 22, text).x / 2
	Render.Text(ui.font, 22, text, Vec2(x, screen.y), colors[label] or gray)
	if box.pick then
		local mark = tostring(box.pick)
		local size = Render.TextSize(ui.font, 16, mark)
		local center = Vec2(screen.x, screen.y - 16)
		Render.FilledCircle(center, 11, Menu.Style("primary"))
		Render.Text(ui.font, 16, mark, Vec2(center.x - size.x / 2, center.y - size.y / 2), Menu.Style("primary_widgets_text"))
	end
end

local function on_drop_created(event)
	state.effects[event.index] = nil
	local short_name = event.name == "rolling_globe_drop" or event.name == "rolling_globe_drop.vpcf"
	if not short_name and event.fullName ~= "particles/gameplay/rolling_globe_drop.vpcf" then
		return
	end

	local old_boxes_gone = next(state.boxes) ~= nil
	for _, box in pairs(state.boxes) do
		if is_box(box.entity) then
			old_boxes_gone = false
			break
		end
	end
	if old_boxes_gone then
		state.reset()
	end
	if state.locked then
		return
	end

	state.effects[event.index] = {
		owners = {prize = event.entity, modifier = event.entityForModifiers},
		ids = {prize = event.entity_id, modifier = event.entity_for_modifiers_id},
		created = GlobalVars.GetCurTime(),
	}
	-- no box known yet: look for them on the next update, so the prize is matched to its box in time (the
	-- scan runs every 1.5 s with no boxes; from the v2.4.2 script by another author)
	if not next(state.boxes) then state.next_scan = 0 end
end
--#endregion

--#region World markers
local roshan_name = "npc_dota_cosmic_roshan"
local danger = Color(255, 92, 92, 230)
local objective_units = {
	npc_dota_dark_carnival_shrine = "shrine",
	npc_dota_dark_carnival_elite_chest = "chest",
	npc_dota_dark_carnival_escort_vip = "vip",
	npc_dota_dark_carnival_defend_vip = "vip",
	npc_dota_dark_carnival_retrieval_object = "crystal",
	npc_dota_dark_carnival_rescue_prison = "cage",
	npc_dota_dark_carnival_channel_outpost = "outpost",
	npc_dota_dark_carnival_press_button = "button",
	npc_dota_dark_carnival_broodmother_egg = "egg",
	npc_dota_dark_carnival_undying_clown_tombstone = "tombstone",
	npc_dota_dark_carnival_gaoler_lamp = "lantern",
}

local markers = {roshan = nil, objectives = {}, next_scan = 0}

-- the scan is cached for half a second, and R'shan is removed the moment a stage ends
local function alive(npc)
	return npc ~= nil and Entity.IsEntity(npc) and Entity.IsAlive(npc)
end

local function scan_markers(now)
	-- the clock starts over in a new match: a deadline further off than the interval itself is a stale one
	if now < markers.next_scan and markers.next_scan - now <= 0.5 then return end
	markers.next_scan = now + 0.5
	markers.roshan = nil
	markers.objectives = {}
	for _, npc in pairs(NPCs.GetAll()) do
		if Entity.IsAlive(npc) and not Entity.IsDormant(npc) then
			local name = NPC.GetUnitName(npc)
			if name == roshan_name then
				markers.roshan = npc
			elseif objective_units[name] then
				markers.objectives[#markers.objectives + 1] = {npc = npc, key = objective_units[name]}
			end
		end
	end
end

local function draw_markers()
	local roshan = markers.roshan
	if ui.roshan:Get() and roshan and alive(roshan) then
		local pos = Entity.GetAbsOrigin(roshan)
		ground_circle(pos, 600, danger, 2)
		ground_circle(pos, 400, danger, 1)
		local hero = Heroes.GetLocal()
		local distance = hero and Entity.GetAbsOrigin(hero):Distance2D(pos) or 0
		label_at(string.format(S.roshan_label, distance), Vector(pos.x, pos.y, pos.z + 260), danger, 18)
	end
	if ui.objectives:Get() then
		local accent = Menu.Style("primary")
		for _, row in ipairs(markers.objectives) do
			if alive(row.npc) then
				local pos = Entity.GetAbsOrigin(row.npc)
				label_at(S[row.key], Vector(pos.x, pos.y, pos.z + 140), accent, 16)
			end
		end
	end
end
--#endregion

function helper.OnUpdate()
	if not in_mode() then
		if state.last_update or next(state.effects) then
			state.reset()
		end
		markers.roshan, markers.objectives = nil, {}
		return
	end
	local now = GlobalVars.GetCurTime()
	if ui.backup:Get() and os.clock()>=next_sync then sync_settings() end
	if draw_prizes() or open_boxes() then
		update_boxes(now)
	elseif state.last_update or next(state.effects) then
		state.reset()
	end
	if ui.roshan:Get() or ui.objectives:Get() then
		scan_markers(now)
	end
end

function helper.OnParticleCreate(event)
	if not event or event.index == nil or not (draw_prizes() or open_boxes()) or not in_mode() then
		return
	end
	on_drop_created(event)
end

function helper.OnParticleUpdate(event)
	local effect = event and state.effects[event.index]
	if not effect or not in_mode() then
		return
	end

	if event.controlPoint == 0 then
		effect.pos = position(event.position)
		return
	elseif event.controlPoint == 1 then
		local pos = position(event.position)
		if pos then
			local size = math.max(math.abs(pos.x), math.abs(pos.y), math.abs(pos.z))
			if size < 0.01 then
				effect.zero = true
				return
			end
		end
		state.effects[event.index] = nil
	elseif event.controlPoint == 2 then
		local label = read_label(event.position)
		if effect.label == label then
			return
		end
		effect.label = label
		effect.candidate = nil
	else
		return
	end

	if effect.box and effect.box.label then
		effect.box.label = false
	end
end

helper.OnParticleUpdateFallback = helper.OnParticleUpdate

function helper.OnParticleUpdateEntity(event)
	if not event or event.controlPoint ~= 0 then
		return
	end

	local effect = state.effects[event.index]
	if not effect or effect.owners.attached or not in_mode() then
		return
	end
	local age = GlobalVars.GetCurTime() - effect.created
	if age < 0 or age >= 0.75 then
		return
	end
	if event.entity and Entity.IsEntity(event.entity) then
		effect.owners.attached = event.entity
	elseif event.entIdx then
		effect.ids.attached = event.entIdx
		effect.owners.attached = find_owner(event.entIdx)
	end
end

function helper.OnParticleDestroy(event)
	local effect = event and state.effects[event.index]
	if not effect then
		return
	end
	if effect.box and effect.box.label then
		state.lock()
	else
		state.effects[event.index] = nil
	end
end

function helper.OnEntityDestroy(entity)
	if markers.roshan == entity then
		markers.roshan = nil
	end
	for i = #markers.objectives, 1, -1 do
		if markers.objectives[i].npc == entity then
			table.remove(markers.objectives, i)
		end
	end
	for id, box in pairs(state.boxes) do
		if box.entity == entity then
			state.boxes[id] = nil
			if not next(state.boxes) then
				state.reset()
			end
			break
		end
	end
	for index, effect in pairs(state.effects) do
		for _, owner in pairs(effect.owners) do
			if owner == entity then
				if effect.box and effect.box.label then
					state.lock()
					return
				end
				state.effects[index] = nil
				break
			end
		end
	end
end

function helper.OnDraw()
	if not in_mode() then
		return
	end
	draw_markers()
	if not draw_prizes() or not next(state.boxes) then
		return
	end
	for _, box in pairs(state.boxes) do
		if is_box(box.entity) and still_closed(box) then
			draw_box(box)
		end
	end
end

function helper.OnGameEnd()
	state.reset()
	markers.roshan, markers.objectives, markers.next_scan = nil, {}, 0
end

return helper
end
