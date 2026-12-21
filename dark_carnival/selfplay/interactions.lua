return function(scope)
local run, ui, now, set_task = scope.run, scope.ui, scope.now, scope.set_task
local I = {}
local elite = "npc_dota_dark_carnival_elite_chest"

function I.deferred(target)
	local retry = run.interact_retry and run.interact_retry[target]
	return retry and retry.after > now()
end

-- Only the team completion event is conclusive for all posts. A single
-- captured entity or an expired channel must not complete the entire task.
function I.finish_outposts()
	run.outposts_cleared=true
	if run.interaction and run.interaction.kind=="outpost" then
		run.interaction,run.channel_wait=nil,nil
	end
	if scope.__suppress_pchan then scope.__suppress_pchan(os.clock()+1.0) end
	run.next_think,run.next_order=0,0
	scope.log("outposts complete",run.encounter)
end

local function chest_done(target, name)
	if name == elite and run.objectives and run.objectives.OpenEliteChest == true then return true end
	if NPC.HasModifier(target, "modifier_dark_carnival_teleport_then_delete") then return true end
	for _, m in ipairs(NPC.GetModifiers(target) or {}) do
		local s = (Modifier.GetName(m) or ""):lower()
		if s:find("_opened",1,true) or s:find("_looted",1,true) or s:find("_empty",1,true)
			or s:find("_claimed",1,true) or s:find("_reward_given",1,true) or s:find("_chest_used",1,true)
			or s:find("_complete",1,true) or s:find("_chest_open$") then return true end
	end
	return false
end

-- Filter before distance ranking. A prop being removed can remain
-- closer than the next usable crate for several ticks.
function I.resource_crate(hero,target,name)
	if name~="npc_dota_crate" and name~="npc_dota_vase" then return false end
	if not hero or not Entity.IsAlive(target) or Entity.IsDormant(target) or Entity.IsSameTeam(hero,target)
		or NPC.IsWaitingToSpawn(target) or (Entity.GetHealth(target) or 0)<=0
		or NPC.HasModifier(target,"modifier_dark_carnival_teleport_then_delete") then return false end
	local st=Enum.ModifierState
	return not (NPC.HasState(target,st.MODIFIER_STATE_INVULNERABLE)
		or NPC.HasState(target,st.MODIFIER_STATE_UNTARGETABLE)
		or NPC.HasState(target,st.MODIFIER_STATE_OUT_OF_GAME)
		or (st.MODIFIER_STATE_ATTACK_IMMUNE and NPC.HasState(target,st.MODIFIER_STATE_ATTACK_IMMUNE)))
end

function I.chest_available(target, name, hero)
	if not name or name:find("ringmaster_box",1,true) or name:find("mystery_box",1,true)
		or name:find("thinker",1,true) or name:find("shopkeeper",1,true) then return false end
	if not (name:find("chest",1,true) or name:find("treasure",1,true) or name:find("coffer",1,true)
		or name:find("strongbox",1,true) or name=="npc_dota_crate" or name=="npc_dota_vase") then return false end
	if I.deferred(target) or (run.opened_chests and run.opened_chests[Entity.GetIndex(target)]) then return false end
	if name=="npc_dota_crate" or name=="npc_dota_vase" then
		return I.resource_crate(hero or Heroes.GetLocal(),target,name) and not chest_done(target,name)
	end
	return not NPC.HasState(target, Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) and not chest_done(target,name)
end

function I.cancel()
	run.interaction, run.channel_wait, run.chest_watch = nil, nil, nil
end

local function capture_threat(hero)
	if run.in_airlock or run.minigame or not ui.native_dodge:Get() then return nil end
	local dd=run._dodger or scope.use("assets.dc_dodger")
	return dd.objective_danger(hero,run._dctx and run._dctx.diff)
end

-- Some event interactions never set IsChannellingAbility. Protect the whole interval,
-- including the first few frames before any modifier arrives. A timeout is not success.
function I.wait(hero, t)
	local w = run.interaction
	if not w then return false end
	local chest = w.kind == "chest"
	if hero ~= w.hero or not Entity.IsAlive(hero) or not ui.objectives:Get() or (not chest and not ui.optional:Get())
		or t < w.start or (w.room and w.room ~= "" and run.encounter and run.encounter ~= "" and w.room ~= run.encounter)
		or w.airlock ~= (run.in_airlock == true)
		or (not chest and (run.backstage_open or scope.spot.active)) then
		I.cancel()
		return false
	end
	local n = w.target
	if not Entities.Contains(n) or not Entity.IsAlive(n) or (chest and chest_done(n,w.name))
		or (not chest and scope.outpost_done(n)) then
		if chest then
			run.opened_chests = run.opened_chests or {}
			run.opened_chests[w.idx] = true
			run.chest_stick, run.chest_loot_until, run.next_pickup_scan = nil, t+2.6, 0
		end
		run.interact_retry[n] = nil
		I.cancel()
		return false
	end
	if (Entity.GetAbsOrigin(n)-Entity.GetAbsOrigin(hero)):Length2D() > 390 then I.cancel(); return false end
	local threat=not chest and capture_threat(hero)
	if threat then
		run.interact_retry[n].after=t+2.6
		scope.log("outpost: dodge",threat)
		I.cancel()
		if scope.__suppress_pchan then scope.__suppress_pchan(os.clock()+0.85) end
		run.next_think,run.next_order=0,0
		return false
	end
	if not chest and t-w.start>=0.55 and not NPC.IsChannellingAbility(hero)
		and Entity.GetHealth(hero)<math.min(w.hp-0.12*w.maxhp,0.52*w.maxhp) then
		run.interact_retry[n].after=t+3
		scope.log("outpost: under fire, no channel",w.name)
		I.cancel()
		return false
	end
	if scope.__hero_channel_like(hero) then
		w.seen, w.ended = true, nil
	elseif w.seen then
		w.ended = w.ended or t
	end
	if (w.ended and t - w.ended >= 0.4) or (t >= w.deadline and not NPC.IsChannellingAbility(hero)
		and (not chest or not w.seen or t-w.start>=6)) then
		local retry = run.interact_retry[n]
		if not chest then retry.after=t+1.25 end
		if retry.tries >= 3 then
			retry.tries, retry.after = 0, t + 5
			run.chest_stick = nil
		end
		scope.log("interaction: retry, no completion", w.name)
		I.cancel()
		return false
	end
	if chest then set_task("chest") else set_task("optional","channel") end
	return true
end

function I.begin(hero, target, kind)
	local t = now()
	if run.interaction then return I.wait(hero,t) end
	if I.deferred(target) or (kind=="outpost" and scope.outpost_done(target)) then return false end
	local chest = kind == "chest"
	run.interact_retry = run.interact_retry or {}
	local retry = run.interact_retry[target] or {tries=0,after=0}
	run.interact_retry[target] = retry
	if not chest and capture_threat(hero) then
		retry.after=t+1.25
		return false
	end
	retry.tries = retry.tries + 1
	local spell
	if chest then
		spell = NPC.GetAbility(hero,"ability_dark_carnival_open_chest") or NPC.GetAbility(hero,"ability_dark_carnival_channel_chest")
	else
		spell = NPC.GetAbility(hero,"ability_dark_carnival_channel_outpost") or NPC.GetAbility(hero,"ability_capture")
	end
	local sent = false
	run.last_move, run.swing = nil, nil
	if spell and (chest and retry.tries==1 or not chest and retry.tries~=2) and Ability.IsCastable(spell,NPC.GetMana(hero)) then
		sent = Ability.CastTarget(spell,target,false,false,true,scope.TAG) ~= false
	end
	if not sent and chest and retry.tries~=2 then
		sent=scope.order(scope.ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET,target,Entity.GetAbsOrigin(target),nil,true)
	end
	if not sent then sent=scope.order_interact(target) end
	if not sent and chest and retry.tries==2 then
		sent=scope.order(scope.ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET,target,Entity.GetAbsOrigin(target),nil,true)
	end
	if not sent then retry.after = t + 0.5; return false end
	local w = {target=target, hero=hero, name=NPC.GetUnitName(target), idx=Entity.GetIndex(target), kind=kind,
		hp=Entity.GetHealth(hero),maxhp=math.max(1,Entity.GetMaxHealth(hero)),
		start=t, deadline=t+(chest and 1.15 or 6.6), room=run.encounter, airlock=run.in_airlock == true}
	run.interaction = w
	if chest then run.chest_watch = w; set_task("chest")
	else run.channel_wait = w; set_task("optional","channel") end
	return true
end

function I.chest(hero, target)
	local name = NPC.GetUnitName(target)
	if not I.chest_available(target,name,hero) then return false end
	local point = Entity.GetAbsOrigin(target)
	if run.in_airlock and name==elite then
		run.chest_site={p=point,at=now()}
	end
	set_task("chest")
	if (point-Entity.GetAbsOrigin(hero)):Length2D() > 155 then
		if not scope.plates.watch_approach(hero,target,name) then return false end
		scope.walk_to(point,false)
		return true
	end
	if name=="npc_dota_crate" or name=="npc_dota_vase" then
		return scope.attack_once(hero,target)
	end
	return I.begin(hero,target,"chest")
end
scope.interact = I
end
