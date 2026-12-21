return function(scope)
local find_widget = scope.find_widget

-- Dark Carnival script tabs inside Miscellaneous > Other > Dark Carnival
-- (right next to Auto-Search and Minigames Helpers).
-- Third-level tab titles cannot be relabeled dynamically, so they follow the menu language.
local language_setting = find_widget("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local language = language_name and language_name:match("%a+")
local ru = language == "ru"

local M = {
	is_ru = ru,
	language = language,
	fight = ru and "Бой (вручную)" or "Combat",
	helpers = ru and "Помощники и ESP" or "Helpers & ESP",
	autoplay = ru and "Бот" or "Autoplay",
	pick = ru and "Лобби" or "Lobby",
	shop = ru and "Лавка" or "Shop",
	tricks = ru and "Абузы" or "Tricks",
}

-- Create the groups in reading order. Controllers still start in dependency order.
local groups = {}
---@param page string
---@param name string
---@return CMenuGroup
function M.group(page, name)
	local section = groups[page]
	if not section then section = {}; groups[page] = section end
	if not section[name] then section[name] = Menu.Create("Miscellaneous", "Other", "Dark Carnival", page, name) end
	return section[name]
end

-- Preserve per-profile options when moving them between tabs. The legacy
-- control is hidden and kept in sync for users who roll back.
function M.moved_switch(from,to,id,default,icon,changed)
	local saved=from:Find(id) or from:Switch(id,default)
	saved:Visible(false)
	local control=to:Find(id) or to:Switch(id,saved:Get(),icon)
	control:SetCallback(function()
		if saved:Get()~=control:Get() then saved:Set(control:Get()) end
		if changed then changed() end
	end)
	return control
end

function M.link(from,id,icon,title,to)
	local button=from:Find(id) or from:Button(id,function() end)
	button:Icon(icon)
	button:ForceLocalization(title)
	button:SetCallback(function() to:Open() end)
	return button
end

function M.prepare()
	M.start=M.group("Dark Carnival","Quick start")
	local quick = M.group("Dark Carnival", "Navigation")
	quick:ForceLocalization(ru and "Быстрый доступ" or "Quick access")
	M.group("Dark Carnival", "Updates")
	local function tab(page, id, icon, names)
		for _, name in ipairs(names) do M.group(page, name) end
		M.link(quick,id,icon,page,M.group(page,names[1]))
	end
	tab(M.autoplay, "Go to bot", "\u{f544}", {
		"Self-Play", "What It Does", "Summons", "Compatibility", "Dodger v4", "Auto-Leave", "Run History",
	})
	tab(M.pick, "Go to lobby", "\u{f007}", {"Hero Select", "Upgrades", "Achievements", "Telegram & Party"})
	tab(M.shop, "Go to shop", "\u{f290}", {
		"Build Helper", "Build plan", "Auto-Buy", "Plan targets", "Shop decisions", "Build details", "Inventory", "Swap rules",
	})
	tab(M.tricks, "Go to tricks", "\u{f0d0}", {"Item tricks", "Shop tricks"})
	tab(M.fight, "Go to combat", "\u{f05b}", {"Combo", "Sniper"})
	tab(M.helpers, "Go to helpers", "\u{f06e}", {"Visuals"})
	local plan,swap=M.group(M.shop,"Build plan"),M.group(M.shop,"Inventory")
	local dodge=M.group(M.autoplay,"Compatibility")
	for _,where in ipairs({quick,M.group(M.autoplay,"Self-Play")}) do
		M.link(where,"Go to build plan","\u{f0ae}",ru and "План сборки" or "Build plan",plan)
		M.link(where,"Go to item swaps","\u{f362}",ru and "Свап предметов" or "Item swaps",swap)
	end
	for _,where in ipairs({quick,M.group(M.fight,"Combo")}) do
		M.link(where,"Go to dodger","\u{f3ed}",ru and "Настройки доджера" or "Dodger settings",dodge)
	end
	M.link(M.group(M.helpers,"Visuals"),"Go to hazards","\u{f06e}",ru and "Карта угроз" or "Threat map",M.group(M.autoplay,"Dodger v4"))
end

-- Keep saved values when a dependent field is folded away.
function M.reveal(toggle, ...)
	local children = {...}
	local function refresh()
		local on = toggle:Get()
		for _, child in ipairs(children) do child:Visible(on) end
	end
	toggle:SetCallback(refresh)
	refresh()
end

---@param page string
---@param group string
---@param widget string
function M.find(page, group, widget)
	return find_widget("Miscellaneous", "Other", "Dark Carnival", page, group, widget)
end

return M
end
