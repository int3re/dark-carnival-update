return function(scope)
local Config = scope.Config
local use, preset_switch = scope.use, scope.preset_switch

local M = {}
local PAGES = use("assets.dc_menu")

-- Hide legacy Umbrella CFG test widgets on hot-reload
for _, wn in ipairs({"Auto Apply CFG", "Apply Umbrella CFG", "Test Auto Queue", "CFG Status"}) do
	local ow = PAGES.find(PAGES.autoplay, "Umbrella CFG", wn)
	if ow and ow.Visible then pcall(ow.Visible, ow, false) end
end

-- Combat setup is scoped to the current Dark Carnival session. The old
-- optional first-run profile below still owns the global lobby preferences.
local settings,ru=scope.settings,PAGES.is_ru
local dodger=use("assets.dc_dodger")
local auto=settings:Find("Automatic setup") or settings:Switch("Automatic setup",true)
PAGES.setup=auto
auto:ForceLocalization(ru and "Автонастройка" or "Automatic setup")
auto:ToolTip(ru and "Временно отключает дублирующие автопик, комбо, Armlet и подсказки лавки. Включает помощников мини-игр Umbrella. Наш доджер сам временно выключает оба доджера Umbrella даже без автонастройки. Вернуть их можно в разделе «Бот» → «Управление и уклонение»."
    or "Temporarily pauses duplicate auto pick, combo, Armlet and shop hints. Enables Umbrella minigame helpers. Our dodger temporarily disables both Umbrella dodgers even when automatic setup is off. Restore them in Autoplay → Controls and dodging.")
local apply=settings:Find("Apply combat setup") or settings:Button("Apply combat setup",function() end)
apply:ForceLocalization(ru and "Настроить совместимость" or "Set up compatibility")
apply:ToolTip(ru and "Включает доджер Curtain Call. Если бот выключен, включает уклонение при ручной игре. В матче временно отключает общий доджер Umbrella и доджер Балагана. Автоигру и поиск не запускает."
    or "Enable the Curtain Call dodger, including manual dodging if autoplay is off. Temporarily disable both Umbrella dodgers in the event. Does not start autoplay or matchmaking.")
local status=settings:Find("Setup status") or settings:Label("Setup status")
local checks=settings:Find("Native dodger checks") or settings:Label("Native dodger checks")
checks:Visible(false)
local labels=ru and {off="выкл.",missing="не найден",conflict="конфликт"}
    or {off="off",missing="not found",conflict="conflict"}
local last_checks
local function show_checks(global,event)
    local text=global and ((ru and "Umbrella · общий " or "Umbrella · global ")..labels[global]
        ..(ru and " · Балаган " or " · Carnival ")..labels[event])
    if text==last_checks then return end
    last_checks=text
    if text then checks:ForceLocalization(text) end
    checks:Visible(text~=nil)
end
local last_status,next_setup,stopped=nil,0,false
local notices,notice=scope.routines.notices,scope.routines.notice
local notice_font
function M.OnDraw()
    if #notices==0 then return end
    local now=os.clock()
    for i=#notices,1,-1 do
        if now>=notices[i].expires then table.remove(notices,i) end
    end
    if #notices==0 or not Render or not Render.LoadFont then return end
    notice_font=notice_font or Render.LoadFont("Inter",Enum.FontCreate.FONTFLAG_ANTIALIAS,600)
    if not notice_font then return end
    local screen=Render.ScreenSize()
    if not screen or screen.x<1 or screen.y<1 then return end
    local size=math.max(13,math.min(18,math.floor(screen.y/72)))
    local y=math.floor(screen.y*0.32)
    for _,entry in ipairs(notices) do
        if entry.width~=screen.x or entry.size~=size then
            local line=ru and entry.ru or entry.en
            local w=Render.TextSize(notice_font,size,line).x
            entry.size,entry.width,entry.line,entry.w=size,screen.x,line,w
        end
        Render.FilledRect(Vec2(16,y),Vec2(40+entry.w,y+size+14),Color(14,22,34,244),6,Enum.DrawFlags.RoundCornersAll)
        Render.Text(notice_font,size,entry.line,Vec2(28,y+5),Color(255,215,132,255))
        y=y+size+18
    end
end
local function report(text)
    if text==last_status then return end
    status:ForceLocalization(text)
    last_status=text
    if Log and Log.Write then Log.Write("[DarkCarnival] Setup "..text) end
end
local waiting=ru and "Ожидает автоигру" or "Waiting for autoplay"
local disabled=ru and "Ручные настройки" or "Manual settings"
local names={shredder="Timbersaw",windrunner="Windranger",zuus="Zeus",skeleton_king="Wraith King",
    nevermore="Shadow Fiend",furion="Nature's Prophet",rattletrap="Clockwerk",obsidian_destroyer="Outworld Destroyer"}
local function display_name(hero)
    local key=(NPC.GetUnitName(hero) or ""):match("^npc_dota_hero_(.+)$")
    if not key then return end
    key=key:gsub("_dc$","")
    return names[key] or key:gsub("_"," "):gsub("%f[%a]%a",string.upper)
end
local function hero_widget(name,id)
    return scope.find_widget("Heroes","Hero List",name,"Main Settings","Hero Settings",id)
end
local function switch_value(w)
    if not w or not w.Get or not w.Set then return nil end
    local ok,v=pcall(w.Get,w)
    if ok and type(v)=="boolean" then return v end
end
local function write_switch(w,v)
    return pcall(w.Set,w,v) and switch_value(w)==v
end
-- Some profiles expose Auto Combo as a bind, not a switch. Never write
-- a boolean to a bind, a gear, an ability list or a per-ability setting.
local changed={}
local function hero_setup(name)
    local clean=true
    for old,id in pairs(changed) do
        if old~=name then
            local w=hero_widget(old,id)
            local state=switch_value(w)
            if state or (state==false and write_switch(w,true)) then
                changed[old]=nil
                notice("combo","Umbrella · профиль "..old.." восстановлен","Umbrella · restored "..old.." profile")
            else clean=false end
        end
    end
    if not name then return clean end
    local id=changed[name] or "Auto Combo"
    local w=hero_widget(name,id)
    local enabled=switch_value(w)
    if enabled==nil and not changed[name] then
        id="Enable"
        w=hero_widget(name,id)
        enabled=switch_value(w)
    end
    if enabled==nil then return false end
    if enabled then
        -- Keep the prior value even if a later readback is delayed.
        if not pcall(w.Set,w,false) then return false end
        changed[name]=id
        if switch_value(w)~=false then return false end
        local label=id=="Enable" and (ru and "профиль" or "profile") or (ru and "автокомбо" or "auto combo")
        notice("combo","Umbrella · "..name.." · временно отключено управление ("..label.."). Возврат через автонастройку",
            "Umbrella · paused "..name.." "..label..". Turn off Automatic setup to restore")
    end
    return clean
end

local function find_umb(group, widget)
	if not (Menu and Menu.Find) then return nil end
	local ok, w = pcall(Menu.Find, "Miscellaneous", "Other", "Dark Carnival", "Main", group, widget)
	if ok and w then return w end
	local ok2, w2 = pcall(Menu.Find, "Miscellaneous", "Other", "Dark Carnival", "", group, widget)
	if ok2 and w2 then return w2 end
	return nil
end

-- Temporarily own only switches that overlap with enabled features.
-- Resolve widgets again on restore since Umbrella can rebuild the menu.
local games={"Cannonball Auto Fire","Collect Unicycle Race Rewards","Mystery Boxes Auto Open",
    "Mystery Boxes Reveal","Rolling Globe Helper","Tightrope Helper","Unicycle Race Helper"}
local game_status=settings:Find("Minigame status") or settings:Label("Minigame status")
game_status:Visible(false)
local original,last_missing={},nil
local function manage(id,desired,find,...)
    local restoring=desired==nil
    if restoring then desired=original[id] end
    if desired==nil then return end
    local w=find(...)
    local current=switch_value(w)
    if current==nil then return false end
    if current~=desired then
        if not restoring and original[id]==nil then original[id]=current end
        if not write_switch(w,desired) then return false end
    end
    if restoring then original[id]=nil end
    return true
end
local function sync_native(playing,selecting)
    if not (playing or selecting or last_missing or next(original)) then return end
    local bot=PAGES.bot_ui
    local native=playing and bot.sideshows:Get() and bot.native_games:Get() or nil
    local armlet,pick,shop
    if playing and bot.fight:Get() and bot.items:Get() then armlet=false end
    if selecting then pick=false end
    if playing and PAGES.shop_ui and PAGES.shop_ui.enable:Get() then shop=false end
    manage("pick",pick,scope.find_widget,"Miscellaneous","Other","Auto Pick","Auto Pick & Ban","Auto Pick","Enable")
    manage("armlet",armlet,scope.find_widget,"Miscellaneous","In Game","Armlet Abuse","Main","Armlet Abuse","Enable")
    manage("shop",shop,find_umb,"Meta","Shop Recommendations")
    local missing={}
    if native and not manage("master",true,find_umb,"General","Enable Dark Carnival") then
        missing[1]="Enable Dark Carnival"
    end
    for _,id in ipairs(games) do
        if not manage(id,native,find_umb,"Minigames Helpers",id) and native then
            missing[#missing+1]=id
        end
    end
    if not native then manage("master",nil,find_umb,"General","Enable Dark Carnival") end
    local message=native and table.concat(missing,", ") or nil
    if message==last_missing then return end
    last_missing=message
    game_status:Visible(native==true)
    if native then
        game_status:ForceLocalization(#missing==0 and (ru and "Мини-игры · Umbrella" or "Minigames · Umbrella")
            or (ru and "Umbrella · недоступно " or "Umbrella · missing ")..#missing)
        game_status:ToolTip(#missing==0 and table.concat(games,", ") or message)
        if #missing>0 then
            notice("minigames","Проверьте помощников Umbrella в настройках совместимости",
                "Check Umbrella minigame helpers in compatibility settings")
        end
    end
end
local function release_setup(selecting)
    sync_native(false,selecting)
    dodger.setup_umbrella(false)
    show_checks()
    local ok=hero_setup(nil)
    report(not ok and (ru and "Восстанавливаю профиль" or "Restoring profile")
        or (auto:Get() and waiting or disabled))
end

local function setup(force)
    local t=os.clock()
    if not force and t<next_setup then return end
    next_setup=t+0.25
    local playing,fighting,own=scope.routines.autoplay_state()
    if not Engine.IsInGame() or Engine.GetLevelNameShort()~="camp" then
        stopped=false
        return release_setup()
    end
    if not auto:Get() or stopped then return release_setup() end
    local state,gs=GameRules.GetGameState(),Enum.GameState
    if state~=(gs.DOTA_GAMERULES_STATE_GAME_IN_PROGRESS or 5) then
        return release_setup(playing and (state==(gs.DOTA_GAMERULES_STATE_HERO_SELECTION or 2)
            or state==(gs.DOTA_GAMERULES_STATE_STRATEGY_TIME or 3)))
    end
    local bot=PAGES.bot_ui
    -- Match the manual dodger's activation in selfplay/brain. The combo
    -- toggle controls hero automation only, never ownership of dodging.
    local manual=not bot.enable:Get() and bot.manual_dodge:Get()
    local manual_combo=manual and PAGES.combo_ui and PAGES.combo_ui.enable:Get()
    local use_own=own:Get() and (playing or manual)
    if not (playing or manual_combo or use_own) then return release_setup() end
    sync_native(playing,false)
    local ok,n,global,event=dodger.setup_umbrella(use_own,force)
    show_checks(global,event)
    local hero=Heroes.GetLocal()
    local needs_combo=(playing and fighting) or manual_combo
    local name=hero and needs_combo and display_name(hero) or nil
    local combo_ok=hero_setup(name)
    if not ok then report(ru and "Конфликт доджеров" or "Dodger conflict")
    elseif use_own and n<2 then report(ru and "Проверено доджеров "..n.."/2" or "Dodgers checked "..n.."/2")
    elseif not combo_ok or (needs_combo and not name) then report(ru and "Комбо не найдено" or "Combo unavailable")
    else
        local state=use_own and (ru and "Доджер" or "Dodger") or "Umbrella"
        report(name and name.." · "..state or state)
    end
end
PAGES.refresh_setup=function() setup(true) end
auto:SetCallback(PAGES.refresh_setup)
apply:SetCallback(function()
    local _,_,own=scope.routines.autoplay_state()
    local bot=PAGES.bot_ui
    if not bot.enable:Get() and not bot.manual_dodge:Get() then bot.manual_dodge:Set(true) end
    if not own:Get() then own:Set(true) end
    if not auto:Get() then auto:Set(true) end
    setup(true)
end)
report(auto:Get() and waiting or disabled)
function M.OnGameRulesStateChange()
    if GameRules.GetGameState()==Enum.GameState.DOTA_GAMERULES_STATE_GAME_IN_PROGRESS then
        stopped,next_setup=false,0
    end
    setup(true)
end
function M.OnGameEnd() stopped=true; release_setup() end
function M.OnPreReload() stopped=true; release_setup() end
function M.OnUpdate() setup(false) end

-- The lobby profile is opt-in. It can change developer mode and match acceptance.
local GLOBAL_SETTINGS = {
	{label = "Developer Mode",       val = true, path = {"SettingsHidden", "", "", "", "Main", "Developer Mode"}},
	{label = "Match Accept",         val = true, path = {"Miscellaneous", "Other", "Match Accept", "Main", "Auto Accept", "Enable"}},
	{label = "Match Accept Delay=0", val = 0,    path = {"Miscellaneous", "Other", "Match Accept", "Main", "Auto Accept", "Delay"}},
}

local UMB_BOOLS = {
	{"General", "Enable Dark Carnival", true},
	{"Minigames Helpers", "Cannonball Auto Fire", true},
	{"Minigames Helpers", "Collect Unicycle Race Rewards", true},
	{"Minigames Helpers", "Mystery Boxes Auto Open", true},
	{"Minigames Helpers", "Rolling Globe Helper", true},
	{"Minigames Helpers", "Unicycle Race Helper", true},
	{"Path Tokens", "Enabled", true},
}


local function find_path(p)
	if not (Menu and Menu.Find and type(p) == "table") then return nil end
	local ok, w = pcall(Menu.Find, p[1], p[2], p[3], p[4], p[5], p[6])
	return ok and w or nil
end

local done = Config.ReadInt("dc_first_run","applied_v2",0)==1
local tries, next_t = 0, 0
local applied = {}

-- Only opt-in changes with a saved prior value can be undone. Never guess
-- the state of a profile that was applied by an older version.
local section="dc_first_run"
local undo=settings:Find("Undo extra preset") or settings:Button("Undo extra preset",function() end)
undo:ForceLocalization(ru and "Вернуть дополнительные настройки" or "Undo extra settings")
local function each_setting(fn)
    for _,e in ipairs(GLOBAL_SETTINGS) do fn(e.label,e.val,find_path(e.path)) end
    for _,row in ipairs(UMB_BOOLS) do fn(row[2],row[3],find_umb(row[1],row[2])) end
end
local function snapshot_key(key)
    return "prior_"..key:gsub("[^a-zA-Z0-9]","_")
end
local function read_saved(key)
    local ok,str=pcall(Config.ReadString,section,snapshot_key(key),"")
    if not ok or type(str)~="string" then return nil,false end
    return str~="" and str or nil,true
end
local function store(key,value)
    if not pcall(Config.WriteString,section,snapshot_key(key),value) then return false end
    local saved,ok=read_saved(key)
    return ok and saved==(value~="" and value or nil)
end
local function restore_extra()
    -- A partial undo must stop the pending apply loop too.
    preset_switch:Set(false)
    done,tries,next_t,applied=false,0,0,{}
    pcall(Config.WriteInt,section,"applied_v2",0)
    local pending=false
    each_setting(function(key,expected,w)
        local old,valid=read_saved(key)
        if not valid then pending=true return end
        if not old then return end
        if not w or not w.Get or not w.Set then pending=true return end
        local ok,cur=pcall(w.Get,w)
        if not ok or type(cur)~=type(expected) then pending=true return end
        if cur==expected then
            local value
            if type(expected)=="boolean" then
                if old~="true" and old~="false" then pending=true return end
                value=old=="true"
            else value=tonumber(old) end
            if value==nil or not pcall(w.Set,w,value) then pending=true return end
            ok,cur=pcall(w.Get,w)
            if not ok or cur~=value then pending=true return end
        end
        if not store(key,"") then pending=true end
    end)
    undo:Visible(pending)
    if pending then
        notice("extra","Umbrella · часть настроек недоступна, повторите возврат","Umbrella · some settings unavailable, try undo again")
    else
        notice("extra","Umbrella · дополнительные настройки возвращены","Umbrella · restored extra settings")
    end
end
undo:SetCallback(restore_extra)
undo:Visible(false)
for _,e in ipairs(GLOBAL_SETTINGS) do if read_saved(e.label) then undo:Visible(true) end end
for _,e in ipairs(UMB_BOOLS) do if read_saved(e[2]) then undo:Visible(true) end end

local function apply_once()
    if done or not find_umb("General","Enable Dark Carnival") then return end
    if not scope.persistent then
        preset_switch:Set(false)
        notice("extra","Umbrella · нет постоянного хранилища для возврата настроек, профиль отключён",
            "Umbrella · cannot store original settings, extra profile disabled")
        return
    end
    local touched,failed=0,false
    each_setting(function(key,want,w)
        if applied[key] then return end
        if not w or not w.Get or not w.Set then
            -- Late menu construction is common. Some builds never offer
            -- every optional helper. Finish once after a bounded wait.
            if tries<15 then failed=true end
            return
        end
        local ok,cur=pcall(w.Get,w)
        if not ok or type(cur)~=type(want) then failed=true return end
        if cur==want then applied[key]=true return end
        local prior,valid=read_saved(key)
        if not valid then failed=true return end
        if prior and tostring(cur)~=prior then applied[key]=true return end
        if not prior and not store(key,tostring(cur)) then failed=true return end
        undo:Visible(true)
        if not pcall(w.Set,w,want) then failed=true return end
        local read,value=pcall(w.Get,w)
        if not read or value~=want then failed=true return end
        applied[key]=true
        touched=touched+1
    end)
    if touched>0 then
        notice("extra","Umbrella · изменено настроек "..touched..". Отмена в разделе «Система»",
            "Umbrella · changed "..touched.." settings. Undo in System")
    end
    if failed then
        if tries>=15 then preset_switch:Set(false) end
        notice("retry","Umbrella · не удалось подтвердить часть настроек","Umbrella · some changes could not be verified")
        return
    end
    local saved=pcall(Config.WriteInt,section,"applied_v2",1)
    local ok,value=pcall(Config.ReadInt,section,"applied_v2",0)
    done=saved and ok and value==1
    if not done then
        notice("retry","Umbrella · не удалось сохранить состояние профиля","Umbrella · failed to save profile state")
        return
    end
    Log.Write(string.format("[DarkCarnival] First-run Umbrella defaults applied (%d updated).",touched))
end

local function tick()
	if not preset_switch:Get() then
		if not done then tries,next_t=0,0 end
		return
	end
	if done or tries >= 15 then return end
	local t = os.clock()
	if t < next_t then return end
	next_t = t + 1.0
	tries = tries + 1
	apply_once()
end

function M.OnFrame() tick() end
function M.OnUpdateEx() tick() end

return M
end
