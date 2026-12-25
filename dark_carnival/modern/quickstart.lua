return function(scope)
local P=scope.use("assets.dc_menu")
local ru,panel=P.is_ru,P.start
local bot,pick,shop,ach,combo=P.bot_ui,P.pick_ui,P.shop_ui,P.ach_ui,P.combo_ui
local function tr(a,b) if ru then return a else return b end end
panel:ForceLocalization(tr("Быстрый старт","Quick start"))
local function label(id)
    return panel:Find(id) or panel:Label(id)
end
local state,keys=label("Run status"),label("Current binds")
local protection=label("Box protection")
protection:ToolTip(tr("Лавка → Свап предметов. Для быстрого свапа хватит одного свободного места или разрешённой подмены. Бонусы вернутся примерно через 6 с.",
    "Shop → Item swaps. Fast swaps need one free backpack slot or an allowed substitute. Bonuses take about 6s to return."))
keys:ToolTip(tr("Пауза меняется в «Бот → Автоигра». Клавиша комбо — в «Бой (вручную) → Ручное комбо».",
    "Change Pause in Autoplay → Self-Play and Combo Key in Combat → Combo."))
local function button(id,title,tip,cb)
    local btn=panel:Find(id) or panel:Button(id,function() end)
    btn:ForceLocalization(title)
    btn:ToolTip(tip)
    btn:SetCallback(cb)
    return btn
end

-- The two original binds remain the only editable sources of truth.
local key_names={}
local function key_name(n)
    if type(n)~="number" or n<=0 then return end
    if not key_names[n] then
        local name
        pcall(function()
            for id,code in pairs(Enum.ButtonCode) do
                if code==n and type(id)=="string" and not id:find("_FIRST") and not id:find("_LAST") then
                    name=id:gsub("^KEY_",""):gsub("^MOUSE_","MOUSE "):gsub("_"," ")
                    break
                end
            end
        end)
        key_names[n]=name or ("#"..n)
    end
    return key_names[n]
end
local function binding(w)
    local ok,a,b=pcall(function() return w:Buttons() end)
    if not ok or type(a)~="number" then a,b=w:Get(),nil end
    local x,y=key_name(a),key_name(b)
    if x and y then return x.."+"..y end
    return x or y or tr("нет","unset")
end
local targets=tr({"Сувениры","Реликвии","Сувениры + реликвии","Герои 5+"},
                 {"Souvenirs","Relics","Souvenirs + relics","Heroes 5+"})
local modes={4,5,6,7}
local titles={[4]=targets[1],[5]=targets[2],[6]=targets[3],[7]=targets[4],[3]=targets[4]}
local old_state,old_keys,old_box,next_check
local function refresh()
    local playing=scope.routines.autoplay_state()
    local mode
    if bot.enable:Get() then
        mode=pick.auto_pick:Get() and (titles[pick.pick_mode:Get()] or tr("Автовыбор","Auto pick"))
            or tr("Выбор вручную","Manual pick")
        mode=(playing and tr("Бот включён","Bot on") or tr("Пауза","Paused")).." · "..mode
    else
        mode=tr("Бот выключен","Bot off")
        if bot.manual_dodge:Get() and bot.native_dodge:Get() then mode=tr("Ручная игра · доджер","Manual · dodger") end
    end
    if old_state~=mode then old_state=mode;state:ForceLocalization(mode) end
    local box=bot.enable:Get() and P.box_status() or false
    if box~=old_box then
        protection:Visible(box~=false)
        if box then protection:ForceLocalization(box) end
        old_box=box
    end
    local text=tr("Пауза ","Pause ")..binding(bot.key)..tr(" · Комбо "," · Combo ")..binding(combo.key)
    if old_keys~=text then old_keys=text;keys:ForceLocalization(text) end
end
local saved,undo,result
local function preset(mode)
    if mode=="stop" then
        return {{bot.enable,false},{bot.manual_dodge,false},{bot.native_dodge,false},{combo.enable,false},
            {pick.auto_pick,false},{pick.ready,false}}
    end
    local manual=mode=="manual"
    local farm=type(mode)=="number"
    local rows={
        {P.setup,true},{bot.native_dodge,true},{bot.manual_dodge,manual},
        {bot.status,true},{bot.yield_manual,true},{combo.enable,true},
    }
    if manual then
        rows[#rows+1]={pick.auto_pick,false}
        rows[#rows+1]={pick.ready,false}
    else
        local collection=farm and mode~=7
        local extra={
            {bot.fight,true},{bot.items,true},{bot.objectives,true},{bot.level,true},
            {bot.sideshows,true},{bot.native_games,true},
            {shop.enable,true},{shop.adaptive,true},{shop.meta,true},{shop.build_mode,1},
            {shop.auto_pin,true},{shop.ach_buy,collection},
            {shop.swap_mode,0},{shop.box_swap,true},{shop.box_cycle,true},
            {shop.swap_only,false},{shop.swap_health,false},
            {ach.souvenirs,mode==4 or mode==6},
            {pick.farm,false},{pick.unlock,false},{ach.diff5_buy,false},
            {pick.pick_mode,farm and mode or 0},{pick.auto_pick,farm},{pick.ready,farm},
        }
        for _,r in ipairs(extra) do rows[#rows+1]=r end
    end
    rows[#rows+1]={bot.enable,not manual}
    return rows
end

-- Read every value before writing. Some callbacks update other controls.
local function snapshot(rows)
    local copy={}
    for i,r in ipairs(rows) do
        local old=r[1]:Get()
        assert(type(old)==type(r[2]))
        copy[i]={r[1],old}
    end
    return copy
end
local function write(r)
    local w,v=r[1],r[2]
    if w:Get()~=v then w:Set(v) end
    assert(w:Get()==v)
end
local function apply(mode)
    local restoring=mode=="undo"
    local rows=saved
    if not restoring then rows=preset(mode) end
    if not rows then return end
    local ok,prior=pcall(snapshot,rows)
    if not ok then
        result:ForceLocalization(tr("Проверьте установку скрипта","Check the script installation"))
        return
    end
    for _,r in ipairs(rows) do
        if not pcall(write,r) then
            local clean=true
            for _,old in ipairs(prior) do if not pcall(write,old) then clean=false end end
            result:ForceLocalization(clean and tr("Изменения отменены","Changes reverted")
                or tr("Проверьте настройки вручную","Check settings manually"))
            refresh()
            return
        end
    end
    if restoring then
        saved=nil
    else
        saved=saved or {}
        for _,old in ipairs(prior) do
            local found=false
            for _,original in ipairs(saved) do if original[1]==old[1] then found=true;break end end
            if not found then saved[#saved+1]=old end
        end
    end
    undo:Visible(saved~=nil)
    result:ForceLocalization(restoring and tr("Настройки возвращены","Settings restored")
        or mode=="stop" and tr("Автоигра, автовыбор, комбо и доджер выключены","Autoplay, auto pick, combo and dodger off")
        or mode==7 and tr("Выберите сложность 5+ в игре","Choose difficulty 5+ in game")
        or mode=="manual" and tr("Удерживайте клавишу комбо","Hold the combo key")
        or mode=="normal" and tr("Выберите героя и нажмите «Готов»","Pick a hero and ready up")
        or tr("Автовыбор и готовность включены","Auto pick and ready enabled"))
    if P.refresh_setup then P.refresh_setup() end
    refresh()
end
local protection_tip=tr(" Включает быстрый свап от гробов Кольяччи. Бонусы предметов временно пропадут.",
    " Enables fast swaps against Cogliacci’s boxes. Item bonuses temporarily deactivate.")
button("Normal run",tr("Автоматическое прохождение","Automatic run"),
    tr("Выберите героя сами. Бот играет, покупает по адаптивной мете и проходит этапы. Поиск матча вручную.",
       "Pick and ready manually. Autoplay with adaptive builds. Start the queue yourself.")..protection_tip,function() apply("normal") end)
local goal=panel:Find("Collection goal") or panel:Combo("Collection goal",targets,0)
goal:ForceLocalization(tr("Цель фарма","Achievement goal"))
goal:ToolTip(tr("Выберите цель, затем нажмите «Фарм достижений». Сложность 5+ выберите в самой игре.",
    "Choose a goal, then press Farm achievements. Set difficulty 5+ in game."))
button("Farm achievements",tr("Фарм достижений","Farm achievements"),
    tr("Автовыбор и готовность. Для коллекций включаются покупки за золото. Новые герои за шестерёнки не открываются.",
       "Auto pick and ready. Collections allow achievement purchases with gold. No hero unlocks with cogs.")..protection_tip,
    function() apply(modes[goal:Get()+1] or 4) end)
button("Manual run",tr("Ручная игра","Manual play"),
    tr("Отключить бота, автовыбор и автоготовность. Оставить ручное комбо и уклонение. Бинды сохраняются.",
       "Stop autoplay, auto pick and auto ready. Keep manual combo and dodging with your binds."),function() apply("manual") end)
result=label("Start tip")
result:ForceLocalization(tr("Выберите режим. Поиск запускается вручную","Choose a mode. Queue manually"))
undo=button("Undo start",tr("Вернуть мои настройки","Restore my settings"),
    tr("Возвращает настройки до первого выбора режима. Доступно до перезагрузки Lua.",
       "Restore settings from before the first preset. Available until Lua reload."),function() apply("undo") end)
undo:Visible(false)
button("Release controls",tr("Отключить и вернуть Umbrella","Stop and restore Umbrella"),
    tr("Выключает бота, автовыбор, готовность, комбо и доджер. Возвращает временно изменённые настройки Umbrella.",
       "Stop autoplay, auto pick, ready, combo and dodging. Restore temporary Umbrella changes."),
    function() apply("stop") end)
refresh()
return {OnFrame=function()
    if not Menu.Opened() then return end
    local t=os.clock()
    if next_check and t<next_check then return end
    next_check=t+0.25
    refresh()
end}
end
