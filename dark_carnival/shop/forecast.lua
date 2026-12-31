return function(scope)
local B,ui,P,items=scope.B,scope.ui,scope.PAGES,scope.ITEM_DATA
local shared=scope.use("assets.dc_shared")
local cfg=scope.Config
local function tr(ru,en) return P.is_ru and ru or en end
local group=P.group(P.shop,"Build plan")
group:ForceLocalization(tr("План сборки","Build plan"))
local names={shredder="Timbersaw",windrunner="Windranger",keeper_of_the_light="Keeper of the Light",
	item_greater_crit="Daedalus",item_ultimate_scepter="Aghanim's Scepter",item_lesser_crit="Crystalys",item_assault="Assault Cuirass"}
local function title(id)
	return names[id] or (id:gsub("^item_",""):gsub("^dc_",""):gsub("_"," "):gsub("%f[%a]%a",string.upper))
end
local keys,choices,ids,index={},{},{},{}
for id,d in pairs(items) do
	if d.c and d.c>0 and not id:find("^item_recipe_") and not id:find("^item_dark_carnival_") then keys[#keys+1]=id end
end
table.sort(keys)
for _,id in ipairs(keys) do
	local text=title(id)
	if ids[text] then text=text.." (DC)" end
	ids[text]=id
	index[id]=#choices+1
	choices[index[id]]={text,scope.item_icon_path(id),false}
end
local function toggle(id,label,value)
	local a=group:Find(id) or group:Switch(id,value)
	a:ForceLocalization(label)
	return a
end
ui.adaptive=toggle("Adaptive Build",tr("Адаптивная сборка","Adaptive build"),true)
ui.meta=toggle("Battlepass hero builds",tr("Мета Battlepass.ru","Battlepass.ru builds"),true)
ui.meta:ToolTip(tr("Автообновление сборок «Безумия» с GitHub. Смена плана по сувенирам и примочкам. Помятыш может предложить улучшение. Нужна адаптивная сборка.",
	"Insanity builds, updated from GitHub. Adapts to souvenirs and augments, including Crumpy's upgrades. Requires Adaptive build."))
ui.history=toggle("Local build history",tr("Личная статистика на ПК","Local build history"),true)
ui.history:ToolTip(tr("Учитываются только ваши завершённые матчи с подтверждённым результатом. Отключение останавливает запись и использование истории.","Only confirmed outcomes count. Disable to stop saving and using local history."))
local modes={"strict","adaptive","survival","damage","collection","custom"}
ui.build_mode=group:Find("Purchase Mode") or group:Combo("Purchase Mode",P.is_ru and
	{"Строгая мета","Адаптивная мета","Выживаемость","Максимальный урон","Фарм достижений","Пользовательская"} or
	{"Strict meta","Adaptive meta","Survival","Maximum damage","Achievements","Custom"},1)
ui.build_mode:ForceLocalization(tr("Режим закупки","Purchase mode"))
ui.build_mode:ToolTip(tr("Нужны адаптивная сборка и мета. В обоих режимах меты закупка зависит от наличия и цены. Закреп сохраняет карточку. Строгая мета следует выбранной ветке. У Legion Commander адаптивная мета также допускает Spell Prism из ветки Gladiators, Unite! при совпадении сапог и пяти предметов. Для фарма включите покупки для достижений и сбор сувениров. В своём плане укажите до шести целей по порядку.",
	"Requires adaptive builds and meta. Both meta modes buy by availability and price. Pins preserve cards. Strict mode stays on the selected path. Adaptive mode also allows Legion Commander to finish Spell Prism from Gladiators, Unite! when boots and five items match. Enable achievement purchases and souvenir collection for farming. Custom mode accepts six ordered goals."))
function B.build_mode() return modes[ui.build_mode:Get()+1] or "adaptive" end
-- Only show a report group when it contains at least one current row.
local rows,last,owner={},{},{}
local function report(key,label,indices)
	local pane=P.group(P.shop,key)
	pane:ForceLocalization(label)
	pane:Visible(false)
	local state={pane=pane,count=0}
	for _,i in ipairs(indices) do
		local id="Build row "..i
		owner[i]=state
		rows[i]=pane:Find(id) or pane:Label(id)
		rows[i]:Visible(false)
		local old=group:Find(id)
		if old then old:Visible(false) end
	end
end
report("Plan targets",tr("Цели сборки","Build targets"),{1,11,6,12,13,14,15,16,17,18})
report("Shop decisions",tr("Решения в лавке","Shop decisions"),{2,3,4,5,19,20,21,22})
report("Build details",tr("Расчёты и статистика","Estimates and results"),{7,8,9,10})
local function show(i,s,hint)
	s=s or nil
	if s==last[i] and (not s or (hint or s)==last[-i]) then return end
	if (not last[i])~=(not s) then
		local state=owner[i]
		state.count=state.count+(s and 1 or -1)
		if state.count==0 or (s and state.count==1) then state.pane:Visible(state.count>0) end
	end
	last[-i]=hint or s
	last[i]=s
	rows[i]:Visible(s~=nil)
	if s then rows[i]:ForceLocalization(s);rows[i]:ToolTip(hint or s) end
end
local rules,saved={},{}
local current
local values={tr("Авто","Auto")}
for _,choice in ipairs(choices) do values[#values+1]=choice[1] end

-- Persist item IDs rather than combo indices or translated labels. A dash
-- keeps an Auto slot in place when another goal follows it.
local function selected(w)
	local list={}
	for _,text in ipairs(w:ListEnabled() or {}) do list[#list+1]=ids[text] end
	return table.concat(list,",")
end
local function snapshot(a)
	local goals={}
	for i,w in ipairs(a.order) do goals[i]=keys[w:Get()] or "-" end
	return table.concat({"v1",table.concat(goals,","),selected(a.want),selected(a.ban)},"|")
end
local empty="v1|-,-,-,-,-,-||"
local function profile(h)
	if saved[h]==nil then
		local raw=cfg.ReadString("dc_build_items",h,"") or ""
		saved[h]=raw:match("^v1|[^|]+|[^|]*|[^|]*$") or ""
	end
	return saved[h]
end
local function save(a)
	local raw=snapshot(a)
	if raw==profile(a.hero) or (raw==empty and saved[a.hero]=="") then return end
	saved[a.hero]=raw
	cfg.WriteString("dc_build_items",a.hero,raw)
end
local function changed(a)
	if a.restoring or a~=current then return end
	a.cache={}
	save(a)
	if B.release_shop then B.release_shop() end
end
local function set_list(w,list)
	local wanted={}
	for id in list:gmatch("[^,]+") do
		if index[id] then wanted[choices[index[id]][1]]=true end
	end
	for _,text in ipairs(w:ListEnabled() or {}) do
		if not wanted[text] then w:Set(text,false) end
		wanted[text]=nil
	end
	for text in pairs(wanted) do w:Set(text,true) end
end
local function restore(a,raw)
	local goals,want,ban=raw:match("^v1|([^|]+)|([^|]*)|([^|]*)$")
	if not goals then return end
	a.restoring=true
	local next_goal=goals:gmatch("[^,]+")
	for _,w in ipairs(a.order) do
		local value=index[next_goal()] or 0
		if w:Get()~=value then w:Set(value) end
	end
	set_list(a.want,want)
	set_list(a.ban,ban)
	a.cache={}
	a.restoring=nil
end
local function create_rules(h)
	local a={hero=h,order={},cache={}}
	local function edit() changed(a) end
	local function selector(id,ru,en)
		local k=id.." "..h
		local existing=group:Find(k)
		local w=existing or group:MultiSelect(k,choices,false)
		if existing then
			-- A script reload may reuse a widget with the old icon paths.
			local prior=selected(w)
			w:Update(choices,false,false)
			set_list(w,prior)
		end
		w:ForceLocalization(tr(ru,en).." · "..title(h))
		w:ToolTip(tr("Запрет сильнее приоритета. Бот сохраняет запас жизней и проверяет совместимость предметов.","Exclusions override priorities. Life reserves and item restrictions still apply."))
		w:SetCallback(edit)
		return w
	end
	a.want=selector("Build targets","Обязательные","Required")
	a.ban=selector("Build exclusions","Не покупать","Never buy")
	for i=1,6 do
		local key="Build order "..h.." "..i
		local w=group:Find(key) or group:Combo(key,values,0)
		w:ForceLocalization(tr("Цель ","Goal ")..i.." · "..title(h))
		w:SetCallback(edit)
		a.order[i]=w
	end
	-- Import the original Umbrella widgets once, before the first edit.
	if profile(h)=="" then save(a) else restore(a,profile(h)) end
	return a
end

local prompt=tr("Выберите героя","Choose a hero")
local source=group:Find("Copy build from") or group:Combo("Copy build from",{prompt},0)
local copy=group:Find("Copy hero build") or group:Button("Copy hero build",function() end)
ui.copy_source,ui.copy_build=source,copy
source:ForceLocalization(tr("Скопировать от","Copy from"))
copy:ForceLocalization(tr("Скопировать набор","Copy build"))
copy:ToolTip(tr("Заменяет шесть целей, обязательные предметы и запреты текущего героя. Дальше наборы редактируются отдельно.",
	"Replaces all six goals, required items and exclusions for your current hero. Future edits stay separate."))
local sources={}
local function hide(a)
	if a then
		a.want:Visible(false);a.ban:Visible(false)
		for _,w in ipairs(a.order) do w:Visible(false) end
	end
	source:Visible(false);copy:Visible(false)
end
hide()
local function copy_choices(h)
	sources={}
	for hero in pairs(B.offline_core) do
		local raw=profile(hero)
		if hero~=h and raw~="" and raw~=empty then sources[#sources+1]=hero end
	end
	table.sort(sources,function(a,b) return title(a)<title(b) end)
	local labels={prompt}
	for _,hero in ipairs(sources) do labels[#labels+1]=title(hero) end
	source:Update(labels,0)
	source:Set(0)
	source:Visible(#sources>0)
	copy:Visible(false)
end
source:SetCallback(function() copy:Visible(current~=nil and sources[source:Get()]~=nil) end)
copy:SetCallback(function()
	local h=sources[source:Get()]
	if not current or not h or h==current.hero or scope.hero_key():gsub("_dc$","")~=current.hero then return end
	restore(current,profile(h))
	changed(current)
	source:Set(0)
	copy:Visible(false)
end)
function B.custom_order(h)
	local result,seen={},{}
	local function add(id)
		if id and not seen[id] and not B.excluded(id) then result[#result+1]=id;seen[id]=true end
	end
	if current and current.hero==h then
		if B.build_mode()=="custom" then
			for _,w in ipairs(current.order or {}) do add(keys[w:Get()]) end
		end
		for _,text in ipairs(current.want:ListEnabled() or {}) do add(ids[text]) end
	end
	return result
end
local function refresh()
	local h=scope.hero_key()
	if not B.offline_core[h] then h=h:gsub("_dc$","") end
	if current and current.hero==h then return current end
	if not current and not B.offline_core[h] then return end
	hide(current)
	current=nil
	if not B.offline_core[h] then
		if last[1] then for i=1,#rows do show(i,nil) end end
		return
	end
	if not rules[h] then rules[h]=create_rules(h) end
	current=rules[h]
	local enabled=B.build_mode()=="custom" and ui.meta:Get() and ui.adaptive:Get()
	for _,w in ipairs(current.order) do w:Visible(enabled) end
	current.want:Visible(true);current.ban:Visible(true)
	copy_choices(h)
	return current
end
local function checked(id,field)
	local a=current
	if not id or not a or not items[id] then return false end
	local cache=a.cache
	local key=field..id
	if cache[key]==nil then
		local choice=choices[index[id]]
		cache[key]=choice~=nil and a[field]:Get(choice[1])==true
	end
	return cache[key]
end
function B.excluded(id) return checked(id,"ban") end
local legacy=P.group(P.shop,"Shop tricks")
legacy:Visible(false)
local search=P.group(P.tricks,"Shop tricks")
search:ForceLocalization(tr("Поиск в лавке","Shop search"))
local function option(to,id,ru,tip,en)
	local a=P.moved_switch(legacy,to,id,false,"\u{f0d0}",function()
		B._emp_sock_sig,B._npc_board_c,B.loadout_cache,B.branch=nil,nil,nil,nil
		if B.release_shop then B.release_shop() end
	end)
	a:ForceLocalization(tr(ru,id))
	a:ToolTip(tr(tip,en))
	return a
end
ui.kunkka_sabre=option(P.group(P.tricks,"Item tricks"),"Kunkka Echo Sabre","Кунка · Сабля с зарядом",
	"Сохраняет Echo Sabre под +1 заряд. Блокирует Гарпун и Dragon Lance. С Fishing Pole ищет Penta-Edged Sword.",
	"Keep Echo Sabre for +1 charge. Skip Harpoon and Dragon Lance. Seek Penta-Edged Sword with Fishing Pole.")
local previous=option(search,"Free rolls only","Только бесплатно","","")
previous:Visible(false)
local rolls=ui.auto_reroll:Gear("Reroll Settings")
ui.roll_payment=rolls:Find("Roll payment") or rolls:Combo("Roll payment",P.is_ru and
	{"Только бесплатно","Платно только в финале","Бесплатно и за золото"} or
	{"Free only","Paid only in final shop","Free and paid"},previous:Get() and 0 or 2)
ui.roll_payment:ForceLocalization(tr("Способ обновления","Roll payment"))
ui.roll_payment:ToolTip(tr("Бесплатные замены доступны во всех режимах. До 6 за раунд. В финале платные замены ограничены 25% начального баланса и 2 400 золота.",
	"All modes allow up to six free rolls each round. Final paid rolls are capped at 25% of opening gold and 2,400 gold."))
ui.roll_priority=rolls:Find("Roll priority") or rolls:Combo("Roll priority",P.is_ru and
	{"После всех покупок","Сначала предметы сборки","Сначала поиск основы"} or
	{"After all purchases","Build items first","Search for core first"},1)
ui.roll_priority:ForceLocalization(tr("Когда начинать поиск","When to start rolling"))
ui.roll_priority:ToolTip(tr("До одной замены перед второстепенной покупкой, в последнем режиме также перед обычной примочкой. До финала допускаются две платные замены подряд без покупки. Жизни, ручные закрепы, очиститель и доступные улучшения сохраняют приоритет.",
	"Build first can defer a secondary purchase for one roll. Core first also applies this to ordinary scrolls. Before the final shop, at most two paid rolls in a row without a purchase. Lives, manual pins, cleansers and affordable upgrades keep priority."))
ui.roll_round=rolls:Find("First roll round") or rolls:Slider("First roll round",1,13,1,"%d")
ui.roll_round:ForceLocalization(tr("С какого этапа","First round"))
ui.roll_gold=rolls:Find("Minimum roll balance") or rolls:Slider("Minimum roll balance",0,12000,0,"%d")
ui.roll_gold:ForceLocalization(tr("Минимум золота для старта","Minimum balance to start"))
ui.roll_reserve=rolls:Find("Gold after paid roll") or rolls:Slider("Gold after paid roll",0,8000,1000,"%d")
ui.roll_reserve:ForceLocalization(tr("Оставлять на закупку","Keep for purchases"))
local function refresh_rolls()
	local payment=ui.roll_payment:Get()
	ui.roll_reserve:Visible(payment~=0)
	if (payment==0)~=previous:Get() then previous:Set(payment==0) end
end
ui.roll_payment:SetCallback(refresh_rolls)
refresh_rolls()
P.link(search,"Go to rerolls","\u{f021}",tr("Настроить обновление товаров","Configure auto-reroll"),P.group(P.shop,"Auto-Buy"))
function B.kunkka_sabre()
	return ui.kunkka_sabre:Get() and scope.hero_key():gsub("_dc$","")=="kunkka"
end
local sword="item_dc_penta_edged_sword"
function B.wanted(id)
	if not id or B.excluded(id) then return false end
	if checked(id,"want") then return true end
	if (id=="item_echo_sabre" or id==sword) and B.kunkka_sabre() then
		return id=="item_echo_sabre" or scope.use("assets.dc_fight").has_relic(Heroes.GetLocal(),"kraken_shell")
	end
	return false
end
scope.use("assets.dc_augments").is_equipment=function(name) return B.is_cap_item(name) end
scope.use("assets.dc_augments").sabre_enabled=function()
	return B.kunkka_sabre() and not B.excluded("item_echo_sabre")
end
B.build_rules=refresh

local lookup={"life_stealer","tidehunter","pugna","sven","morphling","lich","cogliacci","aghanim"}
local labels={tr("Авто","Auto"),"Lifestealer","Tidehunter","Pugna","Sven","Morphling","Lich","Cogliacci","Aghanim"}
ui.next_boss=group:Find("Next Boss") or group:Combo("Next Boss",labels,0)
ui.next_boss:ForceLocalization(tr("Босс перед боем","Boss preview"))
ui.next_boss:ToolTip(tr("Если имя следующего босса ещё скрыто, можно указать его вручную. Действует только в предбоссовой лавке.","If the upcoming boss is hidden, select one here. Only affects the shop before a boss."))
function B.boss_hint(c)
	if not c.boss then return end
	local key=lookup[ui.next_boss:Get()]
	if key then return key end
	local stage=shared.next_boss_stage or ""
	for _,id in ipairs(lookup) do if stage:find(id,1,true) then return id end end
	if c.round>=13 then return "cogliacci" end
end

-- One local aggregate per hero, difficulty, purchase stage and budget band.
-- Store no names, account identifiers or teammates in the record.
local history={}
local pending
local function record(key)
	if not history[key] then
		local ok,raw=pcall(cfg.ReadString,"dc_build_results",key,"")
		local r={}
		if ok and type(raw)=="string" then
			for id,n,wins in raw:gmatch("([%w_]+),(%d+),(%d+);") do
				r[id]={tonumber(n),tonumber(wins)}
			end
		end
		history[key]=r
	end
	return history[key]
end
function B.finish_history(mid,outcome)
	if not ui.history:Get() or not pending or pending.mid~=tostring(mid) or (outcome~="win" and outcome~="loss") then return end
	local data=pending
	pending=nil
	if cfg.ReadString("dc_build_results","last","")==data.mid then return end
	for key,owned in pairs(data.sets) do
		local r=record(key)
		owned.total=true
		for id in pairs(owned) do
			local row=r[id] or {0,0}
			row[1],row[2]=row[1]+1,row[2]+(outcome=="win" and 1 or 0)
			r[id]=row
		end
		local parts={}
		for id,row in pairs(r) do parts[#parts+1]=id..","..row[1]..","..row[2]..";" end
		cfg.WriteString("dc_build_results",key,table.concat(parts))
	end
	cfg.WriteString("dc_build_results","last",data.mid)
end
shared.finish_build=B.finish_history
function B.history_for(c,st)
	if not ui.history:Get() or not GameRules.GetMatchID or not scope.selfplay_on() then return end
	local mid=tostring(GameRules.GetMatchID() or 0)
	if mid=="0" or not c.round or c.round<=0 then return end
	if not pending or pending.mid~=mid then pending={mid=mid,sets={},budgets={}} end
	local band=pending.budgets[c.round] or math.min(4,math.floor((st.money or 0)/1500))
	pending.budgets[c.round]=band
	local key=table.concat({c.prof.hero,B.match_difficulty() or 0,c.round,band},"_")
	local owned={}
	for _,e in ipairs(st.equipped or {}) do if e.name then owned[e.name]=true end end
	pending.sets[key]=owned
	pending.latest=key
	c.history=record(key)
end
-- Capture what was actually carried into combat, even if the shop
-- closed immediately after a purchase or a manual rearrangement.
function B.confirm_loadout(hero)
	if not pending or not pending.latest or tostring(GameRules.GetMatchID())~=pending.mid then return end
	local owned={}
	for i=0,5 do
		local item=NPC.GetItemByIndex(hero,i)
		local id=item and Ability.GetName(item)
		if id and items[id] then owned[id]=true end
	end
	pending.sets[pending.latest]=owned
	pending.latest=nil
end
ui.history:SetCallback(function()
	if not ui.history:Get() then pending=nil end
	if B.release_shop then B.release_shop() end
end)
ui.next_boss:SetCallback(function() if B.release_shop then B.release_shop() end end)

local function list(a,limit)
	local result={}
	for i=1,math.min(limit or 3,#a) do result[i]=title(a[i]) end
	return table.concat(result," · ")
end
local reasons={
	survival={"защита","survival"},branch={"другая ветка","other path"},covered={"уже есть","covered"},
	clear={"зачистка","wave clear"},upgrade={"улучшение","upgrade"},mobility={"мобильность","mobility"},
	meta={"мета","meta"},boots={"обувь","boots"},owned={"уже есть","equipped"},affix={"примочка","augment"},
	health={"защита","survival"},mana={"мана","mana"},cooldown={"перезарядка","cooldown"},packs={"группы","waves"},
	priority={"ваш выбор","custom"},damage={"урон","damage"},spells={"способности","spells"},dodge={"уклонение","dodge"},
	alternative={"вне плана","alternative"},reserve={"резерв","saving"},fallback={"запасная цель","fallback"},
	covered_part={"компонент уже есть","already covered"},sword_owned={"уже собран","already built"},strict={"вне плана","outside plan"},protect={"сохранить основной предмет","keep core"},opening={"старт","opening"},
	horizon={"не успеет собрать","too late"},hero_route={"не подходит герою","incompatible"},ally_aura={"аура союзника","ally aura"},
	user_ban={"запрещено","excluded"},timing={"слишком рано","too early"},sustain={"рано для вампиризма","early sustain"},
}
local function reason(code)
	local pair=reasons[code]
	return pair and tr(pair[1],pair[2]) or code or ""
end
local function missing_parts(row)
	local order,counts={},{}
	for _,id in ipairs(row.missing or {}) do
		if not counts[id] then order[#order+1]=id end
		counts[id]=(counts[id] or 0)+1
	end
	local list={}
	for _,id in ipairs(order) do
		local name=id:find("^item_recipe_") and tr("Рецепт","Recipe") or title(id)
		list[#list+1]=(counts[id]>1 and counts[id].." × " or "")..name
	end
	return table.concat(list,", ")
end
local function details(job)
	local six=job.ctx.six
	local orders={}
	for _,o in ipairs(job.picked or {}) do orders[o.parent_item or o.item or false]=o end
	for i=1,6 do
		local s=six and six.slots[i]
		local label,tip
		if s then
			local state=s.done and tr("готово","done") or s.paid>0 and ("~"..math.min(99,math.floor(100*s.paid/items[s.id].c)).."%") or reason(s.reason)
			label=i..". "..title(s.id).." · "..state
			tip=reason(s.reason)..string.format(tr(" · осталось ~%.0f золота"," · ~%.0f gold left"),s.cost)
			if not s.done and s.missing and #s.missing>0 then
				tip=tip..tr("\nНе хватает · ","\nMissing · ")..missing_parts(s)
			end
			if not s.done then tip=tip..string.format(tr("\nПо порядку плана ~%d раунд. Осталось %d","\nIn plan order ~%d rounds. Remaining %d"),s.visits,six.visits) end
		end
		show(i+11,label,tip)
	end
	local r=six and six.finish
	local label,tip
	if six then
		local saved=math.max(six.reserve,r and r.amount or 0)
		label=string.format(tr("Резерв ~%.0f · бюджет ~%.0f","Reserve ~%.0f · budget ~%.0f"),saved,six.budget)
		tip=string.format(tr("План ~%.0f · замен бесплатно %d","Plan ~%.0f · free rolls %d"),six.forecast,job.specials and job.specials.free_left or 0)
		if r then
			label=string.format(tr("Для %s · %.0f золота","For %s · %.0f gold"),title(r.id),r.amount)
			tip=tip..string.format(tr("\nБюджет ~%.0f · резерв на обновления %.0f","\nBudget ~%.0f · reroll reserve %.0f"),six.budget,saved)
				..(r.craft and tr("\nГотов крафт","\nReady to craft") or tr("\nНачатая сборка","\nStarted item"))
				..string.format(tr(" · цена %.0f · не хватает %.0f"," · cost %.0f · short %.0f"),r.price,math.max(0,r.price-job.money))
		elseif six.next and saved>0 then tip=tip.."\n"..title(six.next.id) end
	end
	show(18,label,tip)
	for i=1,4 do
		local o=six and job.offers and job.offers[i]
		local label,tip
		if o and o.item then
			local buy=orders[o.item]
			local action=buy and (buy.kind=="part" and tr("часть","part") or tr("купить","buy"))
				or o.pinned and tr("закреплено","pinned") or o==job.save_target and tr("копить","save") or tr("пропуск","skip")
			local score=(o.gain or 0)-(job.lambda or 1)*(o.cost or 0)
			local why=reason(o.defer or o.plan_reason or o.strategy or o.tag)
			if not buy and not o.defer then
				if (o.cost or 0)>job.money then why=tr("не хватает золота","not enough gold")
				elseif o.aug_fit=="curse" then why=tr("проклятие","curse")
				elseif (o.gain or 0)<=0 then why=tr("нет прироста","no gain")
				elseif (o.net or score)<=0 then why=tr("цена выше выгоды","cost exceeds value")
				else why=why..tr(" · ниже приоритет"," · lower priority") end
			end
			label=title(o.item).." · "..action
			tip=why..string.format(tr("\nЦена %.0f · баланс %.0f","\nCost %.0f · balance %.0f"),o.cost or 0,job.money)
			if not o.defer and (o.gain or 0)>-5000 then
				tip=tip..string.format(tr("\nВыгода с учётом цены %+.0f","\nNet value %+.0f"),score)
			end
			local a=o.projection
			if a then
				local b=job.ctx.baseline
				tip=tip..string.format(tr("\nБосс за 10 с ~%+.0f · EHP %+.0f","\nBoss in 10s ~%+.0f · EHP %+.0f"),10*(a.boss-b.boss),a.ehp-b.ehp)
				if a.reach_seconds and a.reach_seconds~=0 then tip=tip..string.format(tr("\nВ радиусе за 10 с ~%+.1f с","\nIn range per 10s ~%+.1f s"),a.reach_seconds) end
				if a.enrage then tip=tip..string.format("\nEnrage / 60s ~%+.1f s",a.enrage-b.enrage) end
				if a.shock and a.skill~="ursa_earthshock" then tip=tip..string.format("\nEarthshock / 60s ~%+.2f",a.shock-b.shock) end
				if a.healing then tip=tip..string.format("\nPurifying Flames / 60s ~%+.0f HP",a.healing-b.healing) end
				if a.acorn then tip=tip..string.format("\nAcorn Shot ~%+.0f",a.acorn-b.acorn) end
				if a.casts then tip=tip..string.format(tr("\n%s за 60 с ~%+.2f примен.","\n%s per 60s ~%+.2f casts"),a.skill,a.casts-b.casts) end
			end
		end
		show(i+18,label,tip)
	end
end
local function show_plan(job)
	local c=job.ctx
	if not c or not c.prof or not c.prof.bias or not c.metrics then for i=1,#rows do show(i,nil) end;return end
	details(job)
	local h=c.prof.hero
	local bias=c.prof.bias
	local p=job.picked and job.picked[1] or job.save_target
	local goal=p and (p.part_item or p.item or p.parent_item)
	local stats=c.view and c.view.data
	local focus=c.role=="frontline" and tr("защита","frontline") or c.role=="support" and tr("поддержка","support")
		or c.focus=="attack" and tr("атаки","attacks") or tr("заклинания","spells")
	show(1,title(h).." · "..focus.." · "..(bias.live and "DC Brain "..(stats.games or 0) or tr("встроенный план","offline plan")))
	local route=bias.meta
	show(11,route and ("Battlepass · "..route.skill),route and (
		B.meta_status().."\n"..list(route.items,6).."\n"..(route.boot and title(route.boot) or tr("Обувь по ситуации","Adaptive boots")).."\n"..list(route.relics).."\n"..
		tr("Забегов · ","Runs · ")..route.n..(route.delta and string.format(" · %+.1f pp",route.delta) or tr(" · мало данных"," · limited data"))))
	show(2,(job.picked and job.picked[1] and tr("Купить · ","Buy · ") or tr("Копить · ","Save · "))..
		(goal and title(goal) or p and title(p.kind or "offer") or tr("ждём выбор","waiting")))
	local reasons={meta="мета",cooldown="перезарядка",affix="примочка",dodge="уклонение",health="защита",mana="мана",mobility="мобильность",damage="урон",spells="заклинания",speed="скорость атак",upgrade="улучшение",finish="завершение сборки",priority="ваш выбор"}
	local why=p and (p.plan_reason or p.strategy or c.goal) or c.goal
	show(3,p and string.format("%.0f / %.0f · %s",job.money,p.cost or 0,P.is_ru and reasons[why] or reason(why or "core")))
	local targets,seen={},{}
	local function add(id)
		if id and id~=goal and not seen[id] and #targets<3 and ((job.state.counts or {})[id] or 0)==0 and not B.is_banned_item(id,c.view) and B.plan_allows(c,{item=id},job.state.counts)
			and not B.plan_covered(c,{item=id},job.state.counts) and not B.route_blocked(c,{item=id},job.state.counts)
			and not B.conflicting_boot(id,job.state.counts) then
			targets[#targets+1]=id;seen[id]=true
		end
	end
	add(p and p.parent_item)
	if c.six then
		add(c.six.next and c.six.next.id)
		for _,r in ipairs(c.six.slots) do if not r.done then add(r.id) end end
	end
	add(c.finish)
	if B.kunkka_sabre() then
		add("item_echo_sabre")
		if B.wanted(sword) then add(sword) end
	end
	if current and current.hero==h then
		for _,text in ipairs(current.want:ListEnabled() or {}) do add(ids[text]) end
	end
	for _,o in ipairs(job.picked or {}) do add(o.item) end
	if route then
		for _,id in ipairs(route.items) do if c.targets[id] then add(id) end end
	end
	local ranked={}
	for _,id in ipairs(bias.core) do ranked[#ranked+1]=id end
	for id,w in pairs(c.edges) do if w>=0.15 then ranked[#ranked+1]=id end end
	table.sort(ranked,function(x,y)
		local a,b=c.edges[x] or 0,c.edges[y] or 0
		if a==b then return x<y end
		return a>b
	end)
	for _,id in ipairs(ranked) do add(id) end
	for _,id in ipairs(scope.plan().items or {}) do add(id) end
	show(4,#targets>0 and tr("Далее · ","Next · ")..list(targets))
	if c.six and c.six.mode=="collection" and not scope.ACH.relic_mode() then
		show(4,tr("Включите покупки для достижений","Enable achievement purchases"))
	end
	local budget=job.left or job.money
	local next_goal=job.save_target or (p and p.parent_item and {item=p.parent_item,cost=(p.parent_cost or 0)-(p.cost or 0)})
	local target=next_goal and next_goal.item or targets[1]
	local price=next_goal and next_goal.cost or (c.six and c.six.by[target] and c.six.by[target].cost)
	if not price and target and items[target] then
		price=items[target].c
		local used={}
		for _,part in ipairs(items[target].parts or {}) do
			if (job.state.counts[part] or 0)>(used[part] or 0) then
				used[part]=(used[part] or 0)+1
				price=price-((items[part] or {}).c or 0)
			end
		end
	end
	local gap=math.max(0,(price or 0)-budget)
	local visits=math.ceil(gap/math.max(1,c.income or 1800))
	show(5,target and gap>0 and c.round<13 and string.format(tr("Ещё %.0f · ~%d раунд.","Gap %.0f · ~%d rounds"),gap,visits),
		target and (title(target).." · ~"..math.floor(c.income or 1800)..tr(" золота за раунд"," gold per round")))
	show(6,(#bias.sources>0 or #bias.affixes>0) and string.format(tr("Сувениры %d · Примочки %d","Souvenirs %d · Affixes %d"),#bias.sources,#bias.affixes),
		table.concat(bias.sources,", ").."\n"..table.concat(bias.affixes,", "))
	local a=p and p.projection or (p and p.part_item and items[p.part_item] and B.estimate(c,p.part_item)) or c.baseline
	show(7,string.format("~DPS %.0f + %.0f · EHP %.0f",a.phys,a.spell,a.ehp),
		string.format(tr("Модель после покупки. Босс %.0f. Группы 5/10/20 — %.0f / %.0f / %.0f DPS. Урон заклинаний по прошлому бою.","Estimate after purchase. Boss %.0f. Groups of 5/10/20 — %.0f / %.0f / %.0f DPS. Spell damage from previous combat."),a.boss,a.wave5,a.wave10,a.wave20))
	show(8,string.format("~HP/s %.0f · MP %+.0f · %s",a.heal,a.mana,a.ttd and ("~"..math.ceil(a.ttd).."s") or "—"))
	show(9,p and p.per1000 and string.format("Δ DPS / 1000g  %+.1f",p.per1000))
	local total=c.history and c.history.total
	show(10,(c.boss and (title(c.boss_key or "boss").." · ") or "")..(total and string.format(tr("Побед %d/%d","Wins %d/%d"),total[2],total[1]) or tr("Нет похожих игр","No similar games")))
end
B.show_plan=show_plan
function B.reset_forecast()
	for i=1,#rows do show(i,nil) end
	hide(current);current=nil
end
local function mode_visibility()
	ui.meta:Visible(ui.adaptive:Get())
	ui.build_mode:Visible(ui.adaptive:Get() and ui.meta:Get())
end
mode_visibility()
ui.build_mode:SetCallback(function()
	B.branch=nil
	B.reset_forecast()
	if B.release_shop then B.release_shop() end
end)
ui.meta:SetCallback(function()
	mode_visibility()
	B.loadout_cache,B.branch=nil,nil
	if B.release_shop then B.release_shop() end
	B.reset_forecast()
end)
ui.adaptive:SetCallback(function()
	mode_visibility()
	B.loadout_cache,B.branch=nil,nil
	if B.release_shop then B.release_shop() end
	B.reset_forecast()
end)
-- A download never mutates an in-progress shop plan. Cache the newest
-- verified data in the other slot so a torn write leaves a usable version.
local feed={next_check=0,stamp="",slot=0}
local endpoint="https://raw.githubusercontent.com/int3re/dark-carnival-update/meta-data/routes-full.txt"
local function cache_path(i)
	return Engine.GetCheatDirectory():gsub("[\\/]$","").."\\assets\\data\\dc_meta_v2_"..i..".txt"
end
local function read_cache(i)
	local file=io.open(cache_path(i),"rb")
	if not file then return end
	local data=file:read(48001)
	file:close()
	return data
end
local function save_cache(i,data)
	local file=io.open(cache_path(i),"wb")
	if not file then return false end
	local ok=file:write(data)
	file:close()
	return ok and read_cache(i)==data
end
local function accept(data,slot)
	local routes,stamp=B.decode_meta(data)
	if not routes then return false end
	if stamp<B.embedded_stamp or stamp<=feed.stamp then return true end
	if not slot then
		local i=3-feed.slot
		if i==3 then i=1 end
		local ok,saved=pcall(save_cache,i,data)
		if ok and saved then slot=i else Log.Write("[Build] Meta cache unavailable") end
	end
	feed.slot,feed.stamp=slot or feed.slot,stamp
	B.meta_routes,B.loadout_cache,B._npc_board_c,B._emp_sock_sig=routes,nil,nil,nil
	B.reset_forecast()
	Log.Write("[Build] Battlepass.ru "..stamp.." UTC")
	return true
end
function B.meta_status()
	local s=feed.stamp
	if s=="" then return tr("встроенная 20.12.2026","bundled 20 Dec 2026") end
	return s:sub(7,8).."."..s:sub(5,6).."."..s:sub(1,4).." "..s:sub(9,10)..":"..s:sub(11,12).." UTC"
end
function B.poll_meta(now)
	if not ui.meta:Get() or not ui.adaptive:Get() then return end
	if not feed.loaded then
		feed.loaded=true
		for i=1,2 do
			local ok,data=pcall(read_cache,i)
			if ok and data then accept(data,i) end
		end
	end
	if feed.pending then
		if now<feed.deadline then return end
		feed.pending=nil
	end
	if feed.reply~=nil then
		local data=feed.reply
		feed.reply=nil
		if accept(data) then feed.next_check=now+3600
		else Log.Write("[Build] Battlepass.ru unavailable or invalid, keeping "..B.meta_status()) end
	end
	if now<feed.next_check then return end
	feed.next_check=now+600
	local ticket={}
	feed.pending,feed.deadline=ticket,now+20
	local ok,sent=pcall(HTTP.Request,"GET",endpoint,{timeout=12},function(res)
		if feed.pending~=ticket then return end
		feed.pending=nil
		feed.reply=res and tonumber(res.code)==200 and type(res.response)=="string" and #res.response<=48000 and res.response or false
	end,"dc_meta_v2")
	if not ok or sent==false then feed.pending=nil end
end
function B.preview_hero()
	local prior=current
	local a=refresh()
	if a and prior~=a and ui.adaptive:Get() then
		for i=2,#rows do show(i,nil) end
		show(1,title(a.hero).." · "..tr("до лавки","preview"))
		local bias=B.loadout(a.hero)
		local meta=bias and bias.meta
		show(4,list(meta and meta.items or B.offline_core[a.hero],6))
		show(11,meta and ("Battlepass · "..meta.skill),meta and (B.meta_status().."\n"..list(meta.relics)))
	end
end
end
