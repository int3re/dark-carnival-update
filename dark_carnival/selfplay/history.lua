return function(scope)
local Config, pages = scope.Config, scope.use("assets.dc_menu")
local ru = pages.is_ru
local group = pages.group(pages.autoplay, "Run History")
group:ForceLocalization(ru and "История забегов" or "Run history")
local enabled = group:Find("Record Runs") or group:Switch("Record Runs", false)
enabled:ForceLocalization(ru and "Записывать забеги" or "Record runs")
enabled:ToolTip(ru and "Последние пять забегов автоигры. История сохраняется локально при перезагрузке. Результат появляется после подтверждения матча. Последний удар может не быть причиной смерти."
	or "Last five local autoplay runs, preserved on reload. Results require match confirmation. The last hit may not have caused death.")
local shared=scope.use("assets.dc_shared")
local section = "dc_int3re_runs"
local rows = {}
for i = 1, 5 do
	local label = "Run " .. i
	rows[i] = group:Find(label) or group:Label(label)
end
local clear = group:Find("Clear history") or group:Button("Clear history", function() end)
clear:ForceLocalization(ru and "Очистить историю" or "Clear history")

local function result_text(result)
	if result=="win" then return ru and "Победа" or "Win" end
	if result=="loss" then return ru and "Поражение" or "Loss" end
end
local function restore()
	local any = false
	for i, label in ipairs(rows) do
		local text = Config.ReadString(section, "run" .. i, "")
		local used = text ~= ""
		if used then
			local result=result_text(Config.ReadString(section,"result"..i,""))
			local id=Config.ReadString(section,"id"..i,"")
			label:ForceLocalization(i.."  ·  "..(result and result.." · " or "")..text)
			label:ToolTip(id~="" and ("Match ID "..id) or "")
		end
		label:Visible(used)
		any = any or used
	end
	clear:Visible(any)
end
restore()

local history = {}
local run, next_sample = nil, nil
local function match_id()
	if not GameRules.GetMatchID then return end
	local ok,id=pcall(GameRules.GetMatchID)
	if ok and tostring(id):match("^[1-9]%d*$") then return tostring(id) end
end
local function checkpoint()
	if not run or not run.id then return end
	Config.WriteString(section,"current",table.concat({run.id,run.hero,run.start,run.last,run.deaths,
		run.stage,run.source or "",run.result or ""},"|"))
	run.save_at=run.last+15
end
local function resume(id,hero,now)
	if not id then return end
	local raw=Config.ReadString(section,"current","")
	local mid,key,start,last,deaths,stage,source,result=raw:match("^(%d+)|([%w_]+)|([^|]+)|([^|]+)|(%d+)|([^|]*)|([^|]*)|(%a*)$")
	start,last,deaths=tonumber(start),tonumber(last),tonumber(deaths)
	if id~=mid or key~=hero or not start or not last or start>last or now<last-1 or not deaths then return end
	return {id=id,hero=hero,start=start,last=last,deaths=deaths,stage=stage,
		source=source~="" and source or nil,result=result_text(result) and result or nil}
end
local function reset()
	run, next_sample = nil, nil
end
clear:SetCallback(function()
	reset()
	Config.WriteString(section,"current","")
	for i=1,5 do
		for _,key in ipairs({"run","id","result"}) do Config.WriteString(section,key..i,"") end
	end
	restore()
end)
enabled:SetCallback(function()
	if not enabled:Get() then reset(); Config.WriteString(section,"current","") end
end)

-- The lobby can confirm a result before or after the game-end callback.
-- Never infer a loss from the last death, a disconnect or a script reload.
function shared.finish_run(id,result)
	if not enabled:Get() or not result_text(result) or not id then return end
	id=tostring(id)
	if not id:match("^[1-9]%d*$") then return end
	if run and run.id==id then run.result=result; checkpoint(); return end
	for i=1,5 do
		if Config.ReadString(section,"id"..i,"")==id then
			Config.WriteString(section,"result"..i,result)
			restore()
			return
		end
	end
end

local function finish()
	if not run then return end
	if not enabled:Get() then reset() return end
	local elapsed = math.max(0, math.floor(run.last - run.start))
	local text = string.format("%s · %02d:%02d · %s · %s %d", run.hero, elapsed // 60,
		elapsed % 60, run.stage, ru and "смертей" or "deaths", run.deaths)
	if run.source then text = text .. (ru and " · удар " or " · hit ") .. run.source end
	local id,result=run.id or "",run.result or ""
	reset()
	Config.WriteString(section,"current","")
	if id=="" or Config.ReadString(section,"id1","")~=id then
		for i=5,2,-1 do
			for _,key in ipairs({"run","id","result"}) do
				Config.WriteString(section,key..i,Config.ReadString(section,key..(i-1),""))
			end
		end
	elseif result=="" then result=Config.ReadString(section,"result1","") end
	Config.WriteString(section,"result1",result)
	Config.WriteString(section,"id1",id)
	Config.WriteString(section, "run1", text)
	restore()
end

-- Only keep the last 16 observed hits for the current life. No unit
-- handles or player names go into the local history.
local function active()
	local state=scope.routines.session
	return run and enabled:Get() and state and state.on
end

function history.OnEntityHurt(data)
	if not active() or not run.alive or not data or not data.target or data.target~=Heroes.GetLocal() then return end
	local damage=tonumber(data.damage)
	if not damage or not (damage>0 and damage<math.huge) then return end
	if not data.source or not Entity.IsEntity(data.source) or not Entity.IsNPC(data.source) then return end
	local t=GameRules.GetGameTime()
	local hits=run.hits
	if not hits or t<hits.last then hits={idx=0}; run.hits=hits end
	hits.idx,hits.last=hits.idx%16+1,t
	local slot=hits[hits.idx] or {}
	if slot.time then hits.dropped=slot.time end
	slot.time,slot.damage=t,damage
	slot.source=(NPC.GetUnitName(data.source) or "?"):gsub("^npc_dota_", ""):gsub("^dark_carnival_", "")
	hits[hits.idx]=slot
end

local function death(now)
	if not run.alive then return end
	run.alive,run.deaths,run.source=false,run.deaths+1,nil
	local hits=run.hits
	run.hits=nil
	if not hits or now<hits.last or now-hits.last>2 then return end
	local last=hits[hits.idx]
	run.source=last.source.." ("..math.floor(last.damage)..")"
	local total,count=0,0
	for _,h in ipairs(hits) do
		if now-h.time<=2 then total,count=total+h.damage,count+1 end
	end
	if count>1 then
		local suffix=hits.dropped and now-hits.dropped<=2 and "+" or ""
		run.source=run.source..(ru and " · за 2 с " or " · 2s ")..count..suffix.." / "..math.floor(total)..suffix
	end
end

function history.OnNpcDying(npc)
	if active() and npc and npc==Heroes.GetLocal() then
		local now=GameRules.GetGameTime()
		if now>=run.last and run.alive then death(now); run.last=now; checkpoint() end
	end
end

function history.OnUpdate()
	if not enabled:Get() then return end
	if not Engine.IsInGame() or Engine.GetLevelNameShort() ~= "camp" then finish() return end
	local now = GameRules.GetGameTime()
	if run and now < run.last - 1 then finish() end
	local state = scope.routines.session
	if not state or not state.on then
		if run then run.alive,run.hits=nil,nil end
		next_sample=nil
		return
	end
	if next_sample and now < next_sample and now>=next_sample-0.25 then return end
	next_sample = now + 0.25
	local hero = Heroes.GetLocal()
	if not hero then return end
	local alive = Entity.IsAlive(hero)
	if not run then
		local name=(NPC.GetUnitName(hero) or "?"):gsub("^npc_dota_hero_","")
		local id=match_id()
		run=resume(id,name,now) or {hero=name,id=id,start=now,last=now,stage="—",deaths=0}
		run.alive=alive
	end
	if now<run.last then run.hits=nil end
	run.last = now
	local changed=state.encounter and state.encounter~="" and run.stage~=state.encounter
	if changed then run.stage=state.encounter end
	local died=run.alive and not alive
	if died then death(now) end
	run.alive=alive
	if changed or died or not run.save_at or now>=run.save_at then
		run.id=run.id or match_id()
		run.save_at=now+15
		checkpoint()
	end
end

history.OnGameEnd = finish
function history.OnPreReload()
	if run and not run.id then run.id=match_id() end
	if run and run.id and enabled:Get() then checkpoint() else finish() end
end
return history
end
