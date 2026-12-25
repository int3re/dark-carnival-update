return function(scope)
local Config = scope.Config
local B, use, build, ui = scope.B, scope.use, scope.build, scope.ui
local hero_key, plan, ITEM_DATA, TOOL_GOLD = scope.hero_key, scope.plan, scope.ITEM_DATA, scope.TOOL_GOLD
local shop, read_shop, routines, buyer = scope.shop, scope.read_shop, scope.routines, scope.buyer
local recover_dialog, update_sockets, shop_open, publish_npc_pick = scope.recover_dialog, scope.update_sockets, scope.shop_open, scope.publish_npc_pick
local selfplay_on, socket_step, auto_buy, draw_sockets = scope.selfplay_on, scope.socket_step, scope.auto_buy, scope.draw_sockets
local draw_shop, draw_npc, sockets = scope.draw_shop, scope.draw_npc, scope.sockets

--#region PvE purchase strategy
-- Early priorities, not a mandatory queue. The regular hero plan still
-- supplies the full build, skills and alternative late-game branches.
local profiles = {
	crystal_maiden = {"channel", "arcane_boots", "kaya", "black_king_bar", "aether_lens"},
	lina = {"ranged", "power_treads", "maelstrom", "dragon_lance"},
	gyrocopter = {"ranged", "power_treads", "maelstrom", "lesser_crit"},
	dark_seer = {"frontline", "arcane_boots", "veil_of_discord", "kaya_and_sange"},
	legion_commander = {"duelist", "phase_boots", "armlet", "echo_sabre"},
	shredder = {"frontline", "arcane_boots", "kaya", "bloodstone"},
	kunkka = {"cleave", "phase_boots", "lesser_crit", "echo_sabre"},
	hoodwink = {"ranged", "power_treads", "maelstrom", "aether_lens"},
	axe = {"frontline", "phase_boots", "blade_mail", "vanguard"},
	largo = {"support", "arcane_boots", "mekansm", "kaya_and_sange", "kaya"},
	mars = {"cleave", "phase_boots", "echo_sabre", "sange"},
	sniper = {"ranged", "power_treads", "maelstrom", "dragon_lance"},
	techies = {"burst", "arcane_boots", "kaya", "veil_of_discord"},
	snapfire = {"ranged", "power_treads", "lesser_crit", "dragon_lance"},
	venomancer = {"summon", "arcane_boots", "veil_of_discord", "ultimate_scepter"},
	mirana = {"ranged", "power_treads", "maelstrom", "yasha"},
	void_spirit = {"burst", "arcane_boots", "kaya", "echo_sabre"},
	windrunner = {"ranged", "power_treads", "maelstrom", "dragon_lance"},
	muerta = {"ranged", "power_treads", "maelstrom", "dragon_lance"},
	marci = {"duelist", "phase_boots", "armlet", "basher"},
	troll_warlord = {"duelist", "power_treads", "maelstrom", "yasha"},
	kez = {"duelist", "phase_boots", "lesser_crit", "yasha"},
	dazzle = {"support", "arcane_boots", "mekansm", "aether_lens", "kaya"},
	arc_warden = {"summon", "power_treads", "maelstrom", "ultimate_scepter"},

	invoker = {"burst", "arcane_boots", "kaya", "ultimate_scepter"},
	keeper_of_the_light = {"burst", "tranquil_boots", "kaya", "aether_lens"},
	bex = {"channel", "arcane_boots", "kaya", "aether_lens"},
	dawnbreaker = {"cleave", "phase_boots", "echo_sabre", "armlet"},
	ursa = {"duelist", "phase_boots", "bfury", "basher"},
	spirit_breaker = {"cleave", "phase_boots", "sange", "yasha"},
	oracle = {"support", "arcane_boots", "aether_lens", "mekansm", "kaya", "kaya_and_sange", "ultimate_scepter", "octarine_core"},
}
B.pve_profiles = profiles

-- Keep only aggregated observations of the last combat room. No world
-- scans during shopping and no dependence on damage events being enabled.
local pve_shared = use("assets.dc_shared")
function B.observe_combat(hero,t)
	if t < (B.sample_at or 0) or (GameRules and GameRules.IsPaused and GameRules.IsPaused()) then return end
	B.sample_at = t + 0.5
	local stage = pve_shared.run_stage or ""
	if pve_shared.in_airlock or not stage:find("^combat_") or not Entity.IsEntity(hero) then return end
	local r = B.room
	if not r or r.stage ~= stage or r.hero ~= hero then
		r = {hero=hero,stage=stage,n=0,low=0,dry=0,attacks=0,crowd=0,deaths=0,incoming=0,spells=0}
		B.room = r
	end
	if not Entity.IsAlive(hero) then
		if not r.dead then r.deaths=r.deaths+1 end
		r.dead=true
		return
	end
	r.dead=false
	local pos=Entity.GetAbsOrigin(hero)
	local enemies=use("assets.dc_fight").enemies(hero,pos,1000)
	if #enemies==0 then return end
	-- Sample the nearest visible target once per half second. Extra reach
	-- only counts if enemies actually spent time just outside attack range.
	if NPC.IsRanged(hero) and NPC.GetAttackRange then
		local reach=(NPC.GetAttackRange(hero) or 0)+(NPC.GetAttackRangeBonus and NPC.GetAttackRangeBonus(hero) or 0)
		local near=math.huge
		for _,u in ipairs(enemies) do
			if u.visible~=false and u.x and u.y then near=math.min(near,(u.x-pos.x)^2+(u.y-pos.y)^2) end
		end
		if reach>0 and near<math.huge then
			local bin=math.ceil((math.sqrt(near)-reach)/10)
			r.reach=r.reach or {}
			r.reach[bin]=(r.reach[bin] or 0)+1
		end
	end
	r.n=r.n+1
	r.seconds=r.n*0.5
	r.foes=(r.foes or 0)+#enemies
	B.confirm_loadout(hero)
	if (r.n-1)%10==0 then
		r.mana_cycle=0
		for i=0,5 do
			local ab=NPC.GetAbilityByIndex(hero,i)
			if ab and (Ability.GetLevel(ab) or 0)>0 and not Ability.IsHidden(ab) then
				r.mana_cycle=r.mana_cycle+math.max(0,Ability.GetManaCost(ab) or 0)
			end
		end
	end
	if #enemies>=5 then r.crowd=r.crowd+1 end
	if NPC.IsAttacking(hero) then r.attacks=r.attacks+1 end
	r.max_hp=Entity.GetMaxHealth(hero)
	if Entity.GetHealth(hero)<r.max_hp*0.32 then r.low=r.low+1 end
	local mp=NPC.GetMaxMana and NPC.GetMaxMana(hero) or 0
	if mp>0 and NPC.GetMana(hero)<mp*0.18 then r.dry=r.dry+1 end
end

function build.OnEntityHurt(data)
	local r=B.room
	if not r or pve_shared.in_airlock or pve_shared.run_stage~=r.stage or not data then return end
	local amount=tonumber(data.damage) or 0
	if not (amount>0 and amount<math.huge) then return end
	if data.source==r.hero then
		local foe=data.target
		if not foe or foe==r.hero or not Entity.IsEntity(foe) or not Entity.IsEntity(r.hero)
			or Entity.IsSameTeam(r.hero,foe) then return end
		if data.isAttack==true and not data.ability then
			r.hit_dmg=(r.hit_dmg or 0)+amount
		elseif data.ability then r.cast_dmg=(r.cast_dmg or 0)+amount
		else return end
		r.events=(r.events or 0)+1
		return
	end
	if data.target~=r.hero then return end
	if (r.max_hp or 0)>0 then r.peak=math.max(r.peak or 0,amount/r.max_hp) end
	r.incoming=r.incoming+amount
	if data.ability then r.spells=r.spells+amount end
end

local function fraction(x) return math.max(0,math.min(1,x)) end
-- Also used at event NPCs, where no shop inventory has been read.
function B.room_profile(prof)
	local hero=Heroes.GetLocal()
	local round_n=B.current_round()
	local r=B.room
	if r and (r.hero~=hero or (round_n>0 and round_n-(tonumber(r.stage:match("^combat_(%d+)")) or round_n)>2)) then r=nil end
	local samples=r and r.n or 0
	local enough=samples>=8
	prof.pressure=r and (r.deaths>0 or (r.peak or 0)>=1 or (enough and r.low/r.n>=0.15)) or false
	prof.dry=enough and r.dry/r.n>=0.20
	return round_n,r,enough
end

-- Only prefer a different branch when the card or one of its rows really
-- offers the boots now. A replay recommendation is not a purchase order.
local function opening_boot(profile,prof,v,options,money)
	if not profile[2] then return end
	local default="item_"..profile[2]
	local choice,weight=default,0
	local function consider(id,score)
		local d=ITEM_DATA[id]
		if not d or not d.boots or score<=weight or B.purchase_block(id) then return end
		local base=(d.parts and d.parts[1]) or id
		if base=="item_boots" then base=id end
		if B.same_item(base,"item_tranquil_boots") then base="item_tranquil_boots" end
		local physical=base=="item_power_treads" or base=="item_phase_boots"
		local magic=base=="item_arcane_boots" or base=="item_tranquil_boots"
		if (prof.attacker and physical) or (not prof.attacker and magic) then choice,weight=base,score end
	end
	if not prof.attacker and (prof.dry or profile[1]=="support") then
		choice="item_arcane_boots"
	else
		consider((plan().items or {})[1],0.25)
		if v and v.data and (v.data.games or 0)>=40 then
			for _,step in ipairs(v.data.build_path or {}) do
				if (step.share or 0)>=0.30 then consider(step.item,step.share) end
			end
		end
	end
	if default==choice then return default end
	local function available(item,price)
		return price and price>0 and price<=money and B.same_item(item,choice)
	end
	for _,o in ipairs(options) do
		if o.item and o.aug_fit~="curse" and not B.purchase_block(o.item) then
			if available(o.item,o.cost) then return choice end
			for _,p in ipairs(o.parts or {}) do
				if not p.disabled and not p.owned and available(p.item,p.price) then return choice end
			end
		end
	end
	return default
end

function B.shop_context(prof,v,options,money)
	local hero=Heroes.GetLocal()
	local profile=profiles[hero_key()] or {prof.attacker and "ranged" or "burst"}
	local role=profile[1]
	if prof.bias and prof.bias.focus=="spell"
		and (role=="ranged" or role=="cleave" and prof.hero~="spirit_breaker") then
		profile={"burst","arcane_boots","kaya","veil_of_discord"}
		role=profile[1]
	elseif prof.bias and prof.bias.focus=="attack" and (role=="burst" or role=="support" or role=="frontline" and prof.hero=="dark_seer") then
		profile={"ranged","power_treads","maelstrom","lesser_crit"}
		role=prof.ranged and "ranged" or "duelist"
	end
	local round_n,r,enough=B.room_profile(prof)
	local aps=hero and NPC.GetAttacksPerSecond and NPC.GetAttacksPerSecond(hero,false) or 0
	local dmg=hero and NPC.GetMinDamage and (NPC.GetMinDamage(hero) or 0)+(NPC.GetBonusDamage(hero) or 0) or 0
	local plan_set,preferred={},{}
	for _,id in ipairs(plan().items or {}) do plan_set[id]=true end
	local boot=profile[2] and "item_"..profile[2]
	if options and money and round_n<=3 then boot=opening_boot(profile,prof,v,options,money) end
	if boot then preferred[boot]=true end
	if boot=="item_tranquil_boots" then preferred.item_dc_tranquil_boots=true end
	for i=3,#profile do preferred["item_"..profile[i]]=true end
	prof.opening=round_n<=3 and preferred or nil
	local phase=round_n>=13 and "final" or round_n>=10 and "late" or round_n>=7 and "boss"
		or round_n>=4 and "mid" or "start"
	-- Some hosts omit isAttack completely. Spells alone cannot establish
	-- that the hero never attacks.
	local share
	if enough and (r.events or 0)>=8 and r.hit_dmg then share=r.hit_dmg/(r.hit_dmg+(r.cast_dmg or 0)) end
	local spike=r and (r.peak or 0)>=(r.deaths>0 and 0.75 or 1)
	return {round=round_n,phase=phase,role=role,attack=prof.attacker==true,view=v,plan=plan_set,preferred=preferred,
		prof=prof,share=share,spike=spike,boss=B.is_pre_boss_shop(),hurt=prof.pressure,dry=prof.dry,
		packs=r and enough and r.crowd/r.n>=0.35,uptime=r and enough and r.attacks/r.n or nil,
		spells=r and r.incoming>=300 and r.spells/r.incoming>=0.6,
		aps=aps,dmg=dmg,vector=B.run_vector()}
end

local function item_set(list)
	local result={}
	for name in list:gmatch("%S+") do result["item_"..name]=true end
	return result
end
local pve_items={}
pve_items.physical=item_set("greater_crit lesser_crit satanic desolator butterfly mjollnir maelstrom bfury armlet monkey_king_bar echo_sabre harpoon sange_and_yasha mask_of_madness basher abyssal_blade hydras_breath dc_ballista")
pve_items.spell=item_set("kaya kaya_and_sange octarine_core aether_lens veil_of_discord bloodstone dc_timeless_relic wand_of_the_brine")
pve_items.clear=item_set("maelstrom mjollnir bfury radiance shivas_guard veil_of_discord")
pve_items.late=item_set("greater_crit butterfly satanic skadi octarine_core heart mjollnir hydras_breath assault bloodthorn")
pve_items.defense=item_set("black_king_bar shivas_guard heart eternal_shroud pipe vanguard blade_mail crimson_guard sange kaya_and_sange")
pve_items.mana=item_set("arcane_boots guardian_greaves kaya soul_booster aether_lens octarine_core")
pve_items.tempo=item_set("maelstrom lesser_crit armlet echo_sabre dragon_lance yasha kaya veil_of_discord aether_lens sange phase_boots power_treads arcane_boots tranquil_boots")
local function equipped_roles(st)
	local boots,damage,speed,cores,aoe=false,false,false,0,false
	local drain,spell_drain,spell=false,false,false
	for _,e in ipairs(st.equipped) do
		local d=ITEM_DATA[e.name] or {}
		local s=d.s or {}
		if d.boots then boots=true
		elseif e.cost>=1500 and not B.is_raw_component(e.name) then
			cores=cores+1
			if pve_items.physical[e.name] or (s.damage or 0)>=20 or (s.agi or 0)>=15 then damage=true end
			if pve_items.clear[e.name] then aoe=true end
		end
		if (s.attack_speed or 0)>=15 or (s.agi or 0)>=15 then speed=true end
		if (s.lifesteal or 0)>0 then drain=true end
		if (s.spell_lifesteal or 0)>0 then spell_drain=true end
		if pve_items.spell[e.name] then spell=true end
	end
	return boots,damage,speed,cores,aoe,drain,spell_drain,spell
end

-- Stage estimates on the scan, then commit only after price, inventory,
-- card and dialog validation. Reopening the same round yields no income.
function B.shop_budget(round,cash)
	local prev=B.departure
	if prev and prev.hero==Heroes.GetLocal() and round>prev.round and cash>prev.left then
		local sample=(cash-prev.left)/(round-prev.round)
		return B.clamp(B.income and (0.6*B.income+0.4*sample) or sample,800,4000),true
	end
	return B.income or 1800,false
end

function B.saving_value(o,c,cash)
	local gap=math.max(0,o.cost-cash)
	local visits=math.ceil(gap/(c.income or 1800))
	if c.round and c.round>0 and not o.is_ach_relic and not o.is_ach_relic_part then
		if visits>math.min(3,13-c.round) then return nil end
		if visits>1 and not o.is_upgrade and (c.boss or c.hurt or c.round<=3)
			and not B.trident_part(c,o) and not B.wind_step(c,o) and not B.prism_step(c,o)
			and not (visits<=2 and B.priority_part(c,o)) then
			local part=o.parts and B.next_unowned_part(o,nil,cash,c)
			if not part or not c.preferred[part.item] then return nil end
		end
	end
	return gap*(c.boss and 0.55 or 0.30)+math.max(0,visits-1)*380
end

local mana_branch=item_set("soul_booster octarine_core bloodstone tiara_of_selemene kaya")
local mana_parents={
	item_soul_booster={"item_octarine_core","item_bloodstone"},
	item_tiara_of_selemene={"item_octarine_core"},
	item_kaya={"item_yasha_and_kaya","item_kaya_and_sange","item_dc_trident"},
}
local function unsupported(id,c)
	if not c.attack or not mana_branch[id] or c.plan[id] or c.preferred[id] then return false end
	local path=B.path_step(c.view,id)
	for _,parent in ipairs(mana_parents[id] or {}) do
		if c.plan[parent] then return false end
		path=path or B.path_step(c.view,parent)
	end
	local v=c.vector
	return not (path and c.view.data and (c.view.data.games or 0)>=40 and v.spell>=2 and v.spell>v.phys)
end

local function fill_budget(c,st,money)
	local visits=math.max(0,13-c.round)
	if c.round<11 or st.free<=visits then return 0 end
	local reserve=visits>0 and math.max(0,4500-visits*c.income) or 0
	return math.max(0,money-reserve)
end

local ranged_only=item_set("dragon_lance hydras_breath dc_ballista")
local melee_only=item_set("echo_sabre basher bfury harpoon abyssal_blade")
function B.late_fill(id,prof,slots,tag,cost)
	if not prof.fill_budget or cost>prof.fill_budget or (slots or 0)<=0 or B.is_semi_component(id) then return false end
	if tag~="offmeta" and tag~="offmeta_end" and tag~="cheap" and not tag:find("^shop ") then return false end
	if not prof.attacker then return pve_items.spell[id] end
	if ranged_only[id] then return prof.ranged end
	return pve_items.physical[id] and not (melee_only[id] and prof.ranged)
		and id~="item_armlet" and id~="item_mask_of_madness"
end

local alternatives={
	ranged=item_set("maelstrom lesser_crit yasha dragon_lance desolator"),
	melee=item_set("echo_sabre armlet lesser_crit basher yasha sange"),
	magic=item_set("kaya aether_lens veil_of_discord"),
	tank=item_set("vanguard blade_mail sange"),
}
function B.prepare_route(c,st,options)
	local prof=c.prof
	c.income,c.sampled=B.shop_budget(c.round,st.money)
	prof.fill_budget=fill_budget(c,st,st.money)
	if prof.bias then
		B.history_for(c,st)
		B.adapt_route(c,st,B.boss_hint(c))
		c.six=B.plan_six(c,st,options)
		prof.meta_plan=c.six and c.six.flexible and c.six or nil
		if c.six then
			if c.six.flexible then
				c.targets,c.preferred={},{}
				for id,grade in pairs(c.six.meta) do
					if grade==2 then c.targets[id]=true end
					c.preferred[id]=true
				end
			end
			for _,r in ipairs(c.six.slots) do
				c.targets[r.id],c.preferred[r.id]=true,true
			end
			for id in pairs(c.six.path) do c.preferred[id]=true end
		end
	end
	local boots,damage,speed,cores,aoe,_,_,spell=equipped_roles(st)
	local hero=Heroes.GetLocal()
	c.jaw=hero and use("assets.dc_fight").has_relic(hero,"jaw_of_the_vile")
	c.gem=hero and use("assets.dc_fight").has_relic(hero,"gorgons_gem")
	local need={}
	prof.need=need
	if c.round<=6 and (st.real_items or 0)<2 and st.free>=2 then
		local group=c.attack and (prof.ranged and alternatives.ranged or alternatives.melee) or alternatives.magic
		if (c.attack and not damage) or (not c.attack and not spell) then
			for name in pairs(group) do need[name]=true end
		end
	end
	if c.attack and c.packs and not aoe then need.item_maelstrom=true end
	if c.attack and prof.ranged and (c.uptime or 1)<0.35 then need.item_dragon_lance=true end
	if c.dry and not c.attack then need.item_aether_lens=true end
	if c.hurt and c.role=="frontline" and (st.surv_owned or 0)==0 then
		for name in pairs(alternatives.tank) do need[name]=true end
	end
	-- Alternative end items from the hero plans. Keep the existing escape
	-- options and prefer an available alternative only for a matching need.
	if prof.hero=="ursa" and c.packs and not aoe then need.item_bfury=true end
	if c.round>=7 then
		if prof.hero=="mars" and (c.hurt or not speed) then need.item_sange_and_yasha=true end
		if prof.hero=="sniper" and (c.hurt or c.dry) then need.item_skadi=true end
		if prof.hero=="muerta" and c.hurt and (c.share or 1)<0.50 then need.item_dc_paladin_sword=true end
	end
	if prof.hero=="oracle" then
		need.item_ultimate_scepter,need.item_kaya_and_sange=true,true
		if c.dry or (st.counts.item_tiara_of_selemene or 0)>0 then need.item_octarine_core=true end
		if c.hurt then need.item_bloodstone,need.item_shivas_guard=true,true end
	end
	if c.spike then c.goal="health";if c.attack then need.item_sange=true end
	elseif c.dry and not c.attack then c.goal="mana"
	elseif not boots and (cores>0 or (c.uptime or 1)<0.20) then c.goal="mobility"
	elseif c.attack and not damage then c.goal="damage"
	elseif not c.attack and not spell then c.goal="spells"
	elseif c.attack and not speed then c.goal="speed";need.item_yasha=true
	else c.goal="upgrade" end
	if prof.bias then
		prof.targets=c.targets
		for id in pairs(c.targets or {}) do
			if not (ITEM_DATA[id].boots or B.TEAM_AURAS[id]) then need[id]=true end
		end
		for id in pairs(need) do if B.route_reject(id,prof.bias) then need[id]=nil end end
	end
	if c.six then
		local target=c.six.next
		if target and target.paid>0 then c.finish=target.id end
		return
	end
	if c.spike or c.dry or cores==0 and not boots then return end
	local route=B.route
	local function allowed(id)
		return id and not B.route_reject(id,prof.bias) and B.same_count(st.counts,id)==0 and not B.is_banned_item(id,c.view) and not unsupported(id,c)
	end
	local best=0
	for _,e in ipairs(st.equipped) do
		if not B.is_raw_component(e.name) then
			if route and route.hero==hero and route.attack==c.attack and route.part==e.name
				and c.round>=route.round and c.round-route.round<=2 and allowed(route.item) then
				c.route,c.finish=route,route.item
				return
			end
			local weight=(e.boots and 0.4 or 1)*e.cost
			if weight>best then
				local target,_,depth=B.core_part_of(e.name,c.view,st.counts)
				if depth==1 and allowed(target) then
					best,c.finish=weight,target
					c.route={hero=hero,part=e.name,item=target,round=c.round,attack=c.attack}
				end
			end
		end
	end
end

local function can_drain(c,physical)
	if not (c.attack or physical) or c.spike or c.gem or (c.share and c.share<0.24) or (c.uptime and c.uptime<0.20) then return false end
	if c.role=="frontline" and (c.share or 0)<0.50 and not ((c.uptime or 0)>=0.45 and c.vector.phys>c.vector.tank) then return false end
	return not c.aps or c.aps==0 or c.aps>=0.65
end

local function stats(a,primary)
	local all=a.all or 0
	return (a.damage or 0)+(primary and ((a[primary] or 0)+all) or 0),
		(a.attack_speed or 0)+(a.agi or 0)+all,a.spell_amp or 0,a.cdr or 0,
		(a.hp or 0)+22*((a.str or 0)+all)
end

-- Decisions are shared by card, reserve, pin, partial craft and fallback.
-- A recipe with all parts, an achievement and the last shop are special.
-- Buying the standalone Yasha can immediately consume Sange. A complete
-- Trident card is a separate purchase and is evaluated on its own merits.
local oracle_attack=item_set("yasha sange_and_yasha yasha_and_kaya maelstrom mjollnir lesser_crit greater_crit desolator monkey_king_bar butterfly echo_sabre harpoon")
function B.oracle_skip(o,c,counts)
	if o.item=="item_yasha" and B.trident_part(c,o,counts)=="finish" then return false end
	return oracle_attack[o.item] and hero_key()=="oracle" and not o.is_ach_relic and not o.is_ach_relic_part
		and not B.keep_pin(o) and not B.wanted(o.item) and not B.target_relic(o.item)
end

function B.strategy_gain(o,base,st,c)
	local id=o.item
	local block=B.purchase_block(id)
	if block then return -9999,block end
	if B.oracle_skip(o,c,st.counts) then return -9999,"oracle_attack" end
	if B.route_blocked(c,o,st.counts,o.kind=="part") then return -9999,"hero_route" end
	-- Never reserve an unfinished mask at the expense of an urgent purchase.
	if id=="item_mask_of_madness" or id=="item_dc_mask_of_madness" then
		local key=hero_key():gsub("_dc$","")
		if key=="snapfire" or key=="venomancer" then
			local cost=o.cost or o.price or 0
			if c.hurt or o.aug_fit=="curse" or (st.free or 0)<1 or cost>(st.money or 0)
				or (st.counts and (st.counts.item_armlet or 0)>0) or (B.is_final_shop() and B.count_owned("item_talisman_of_evasion")==0) then
				return -9999,"relic_delay"
			end
		end
	end
	if not id or o.is_ach_relic or o.is_ach_relic_part or o.kind=="craft" then return base end
	if o.kind and o.kind~="offer" then return base end
	local d=ITEM_DATA[id]
	if not d or not B.is_cap_item(id) or TOOL_GOLD[id] then return base end
	local price=o.cost or 0
	local cost=B.item_cost(id,price)
	if (o.tag=="late_fill" or o.tag=="lto:late_fill") and price>fill_budget(c,st,st.money or 0) then return -9999,"branch" end
	if unsupported(id,c) and not o.is_upgrade and not o.pinned and not B.trident_part(c,o,st.counts) then return -9999,"branch" end
	local boots,damage,speed,cores,aoe,drain,spell_drain=equipped_roles(st)
	drain=drain or c.jaw or (st.relics and st.relics.jaw_of_the_vile)
	local early=c.round<=3 and cores<2
	local fresh=cores==0 and c.round<7
	local step=B.path_step(c.view,id)
	local typical=step and tonumber(step.round)
	local upgrade=o.is_upgrade and (o.pair_target or price<=cost*0.60)
	if id=="item_satanic" and upgrade and cores==0 and o.parts then
		upgrade=B.card_part_counts(o)>=2
	end
	local bargain=price<=cost*0.65 and not o.is_upgrade
	local standout=o.aug_fit=="great" or bargain
	local fit=c.preferred[id]
	local is_def=pve_items.defense[id] or (d.s and (d.s.armor or 0)>=5)
	local emergency=c.hurt and (is_def or id=="item_bloodstone")
	local before=c.round<10 and typical and typical-c.round>=3
	local catch_up=fresh and not early and not damage and c.attack and pve_items.physical[id]
		and not B.is_semi_component(id) and price<=(st.money or 0)
	-- Spell affixes can change the inferred role after physical cores are equipped.
	local physical=c.attack or (id=="item_satanic" and c.six and c.six.flexible
		and c.six.meta[id]==2 and cores>0 and damage and (speed or c.dmg>=145))
	if (id=="item_satanic" or id=="item_lifesteal") and not upgrade then
		if not can_drain(c,physical) then return -9999,"sustain" end
		if drain and not c.hurt and not o.is_upgrade then return -9999,"covered" end
	end
	local reason
	if c.phase~="final" and not upgrade then
		if id=="item_satanic" then
			local hits=c.uptime==nil or c.uptime>=0.20
			local ready=physical and hits and (damage or c.dmg>=145) and (speed or c.aps>=1.35)
			local exceptional=ready and (c.hurt or standout) and (cores>0 or c.dmg*c.aps>=240)
			if not exceptional and (not physical or not hits or early or cores==0 or (c.round<7 and not ready)) then
				reason="sustain"
			end
		elseif (early or fresh) and (pve_items.late[id] or (before and cost>=4000)) and not fit and not emergency
			and not standout and not d.boots and not o.is_upgrade and not catch_up then
			reason="timing"
		end
	end
	if reason then return -9999,reason end
	if base<=0 or not o.mult then return base end

	local s=d.s or {}
	local starter=pve_items.tempo[id] and (fit or (pve_items.physical[id] and c.attack) or (pve_items.spell[id] and not c.attack))
	local uses_mana=pve_items.mana[id] or (s.mana_regen or 0)>=1 or (s.mana or 0)>=175
	local needs_mana=c.dry or c.role=="shield"
	local active=(c.uptime or 0.5)
	-- Backpack components affect gold but supply no current combat stats.
	-- Reuse slot_change's exact matches, including repeated ingredients.
	local primary=c.prof and c.prof.primary
	local dmg,as,amp,cdr,hp=stats(s,primary)
	if o.consumed_equipped then
		for i in pairs(o.consumed_equipped) do
			local part=ITEM_DATA[st.equipped[i].name]
			if part and part.s then
				local a,b,e,f,h=stats(part.s,primary)
				dmg,as,amp,cdr,hp=dmg-a,as-b,amp-e,cdr-f,hp-h
			end
		end
	end
	local hit=fraction(((1+dmg/math.max(c.dmg,75))*(1+as/math.max(c.aps*160,120))-1)*2.1)
	local cast=fraction(amp/14+cdr/24)
	local output=c.attack and hit or cast
	if c.prof and c.prof.bias and c.prof.bias.attack then
		local share=c.prof.bias.attack
		output=hit*share+cast*(1-share)
	end
	if pve_items.clear[id] and not aoe and (not pve_items.physical[id] or c.attack) then
		output=math.max(output,c.packs and 1 or 0.72)
	elseif id=="item_greater_crit" and damage then
		output=math.max(output,fraction(0.45+active))
	elseif id=="item_ultimate_scepter" and c.plan[id] then
		output=math.max(output,fit and 0.9 or 0.56)
	end
	local defense_value=fraction(((s.hp or 0)+22*(s.str or 0))/650+(s.armor or 0)/14)
	if is_def then defense_value=math.max(defense_value,0.64) end
	if id=="item_satanic" then defense_value=fraction(active*1.6)*fraction(c.dmg*c.aps/200+0.45) end
	if c.spells and (id=="item_black_king_bar" or (s.magic_res or 0)>0) then defense_value=1 end
	if not c.hurt and not c.boss and c.role~="frontline" then defense_value=defense_value*0.55 end

	local timing=typical and fraction(0.75+(c.round-typical)/8) or 0.5
	if early and (starter or (d.boots and not boots)) then timing=1 end
	if c.phase=="late" or c.phase=="final" then timing=math.max(timing,0.7) end
	local role_fit=fit and 1 or c.plan[id] and 0.8 or 0.45
	if not fit and ((pve_items.physical[id] and not c.attack) or (pve_items.spell[id] and c.attack and not c.plan[id])) then
		role_fit=0
	end
	local synergy=standout and 1 or o.aug_fit=="good" and 0.75 or 0.35
	for k,n in pairs(c.vector) do
		if type(n)=="number" and n>=2 and B.SYNERGY_ITEMS[k] and B.SYNERGY_ITEMS[k][id] then synergy=math.max(synergy,0.85) end
	end
	local row=B.item_stat(c.view,id)
	local confidence=0.5
	if row and row.wr and c.view.data then
		local n=row.n or 0
		confidence=fraction(0.5+(row.wr-(c.view.data.wr or 0.5))*n/(n+80)*3)
	end
	local economy=upgrade and 1 or fraction(1-price/5500)
	-- Scale the adjustment in gold units. Replay WR remains a prior,
	-- never a substitute for utility on the next wave.
	local utility=0.25*output+0.20*defense_value+0.15*timing+0.15*role_fit
		+0.10*synergy+0.10*confidence+0.05*economy
	local bonus=(utility-0.42)*2350
	if c.finish==id and o.is_upgrade then bonus=bonus+450 end
	if c.targets and c.targets[id] and o.is_upgrade and not c.spike and o.aug_fit~="curse" and c.prof.hero~="oracle" then
		bonus=bonus+420
	end
	if c.prof and c.prof.hero=="oracle" and B.oracle_core[id] then
		bonus=bonus+(o.is_upgrade and 850 or 350)
		if id=="item_octarine_core" and c.dry or id=="item_bloodstone" and c.hurt then bonus=bonus+450 end
	end
	if c.spike then bonus=bonus+fraction(hp/500)*950
	elseif not c.attack and c.hurt and not spell_drain and (s.spell_lifesteal or 0)>0 then bonus=bonus+550
	elseif c.attack and not drain and (s.lifesteal or 0)>0 and can_drain(c) then bonus=bonus+(c.hurt and 850 or 450) end
	if c.goal=="damage" and not d.boots and dmg>=15 then bonus=bonus+400 end
	if c.goal=="speed" and as>=20 then bonus=bonus+350 end
	if needs_mana and uses_mana then bonus=bonus+(c.dry and 750 or 300) end
	if emergency then bonus=bonus+630 end
	if c.role=="frontline" and is_def and fit then bonus=bonus+400 end
	if c.role=="channel" and id=="item_black_king_bar" and (c.boss or c.spells) then bonus=bonus+600 end
	if c.role=="support" and B.TEAM_AURAS[id] and o.is_core then bonus=bonus+230 end
	if c.role=="summon" and id=="item_ultimate_scepter" then bonus=bonus+220 end
	if c.role=="cleave" and id=="item_lesser_crit" then bonus=bonus+190 end
	if c.role=="duelist" and id=="item_basher" and c.boss then bonus=bonus+180 end
	if c.role=="ranged" and (s.attack_range or 0)>0 and active<0.35 then bonus=bonus+350 end
	if c.role=="burst" and (s.spell_amp or 0)>0 and not c.dry then bonus=bonus+180 end
	if c.phase=="mid" and cores<2 and starter and not aoe and pve_items.clear[id] then bonus=bonus+280 end
	if c.phase=="boss" and (st.surv_owned or 0)==0 and is_def then bonus=bonus+210 end
	if early and starter then bonus=bonus+380 end
	if d.boots and not boots and cost<=2000 then bonus=bonus+520 end
	if c.boss and c.attack and damage and (s.attack_speed or 0)>=20 then bonus=bonus+220 end
	if c.packs and not aoe and pve_items.clear[id] and (c.attack or not pve_items.physical[id]) then bonus=bonus+410 end
	local gain=base
	if o.tag=="alternative" and cores<2 then bonus=bonus+(cores==0 and 520 or 290) end
	if o.aug_credit and o.aug_credit>0 and not o.is_core and not fit and not upgrade then
		gain=gain-math.max(0,o.aug_credit-cost*(o.signature_aug and 0.40 or 0.14))
	end
	if not upgrade and not d.boots and not emergency then
		if before then gain=gain*(1-math.min(0.34,(typical-c.round)*0.041)) end
		if early and cost>=3600 and not standout and not fit then gain=gain*0.78 end
	end
	if role_fit==0 and not o.is_core then gain=gain*(c.attack and 0.62 or 0.55) end
	if fit and not B.is_raw_component(id) then gain=gain*1.06 end
	local why
	if c.finish==id and o.is_upgrade then why="finish"
	elseif emergency then why="survival"
	elseif c.dry and uses_mana then why="mana"
	elseif d.boots and not boots then why="mobility"
	elseif pve_items.clear[id] and not aoe then why="clear"
	elseif upgrade then why="upgrade"
	elseif fit then why=c.role end
	return gain+bonus,nil,why
end

-- Keep offer metadata from speculative purchases out of pinning and
-- the live buyer. A trial receives a shallow copy_shop_table and an isolated inventory.
-- Only value bonuses on parts we would actually buy. A curse on another
-- component still costs its full penalty, including the mana loss on Circlet.
local function has_bonus(o,prefix)
	for _,aug in ipairs(o.augments or {}) do
		local key=(aug.ability or ""):lower():gsub("^item_dark_carnival_affix_","")
		if (key==prefix or key:sub(1,#prefix+1)==prefix.."_") and (aug.worth or 0)>0 then return true end
	end
	return false
end

local function route_value(o,st,c,raw)
	local b=c.prof and c.prof.bias
	local id,price=o.item,o.cost or 0
	local plan=c.six and c.six.flexible and c.six
	local grade=plan and plan.meta[id]
	local offer=o.kind=="offer" and (grade or B.wind_step(c,o,st.counts))
	if not (b and b.meta and id and (offer or (o.parts and not o.kind)) and price>0 and price<=(st.money or 0))
		or raw<=-5000 or (st.free or 0)<1 or B.same_count(st.counts,id)>0 or B.is_banned_item(id,c.view)
		or (B.has_finished_parent_of(id,st.counts) and not B.open_component(plan,id,st.counts)) or (o.tag or ""):find("trap")
		or (o.tag or ""):find("ally_") then return end
	local rank=b.meta_index[id]
	local slot=c.six and c.six.by[id]
	if grade==1 and plan.open[id] and plan.required[id] and st.free>=3 and B.is_raw_component(id)
		and (o.mult or 0)>0 and o.aug_fit~="curse" and price<=B.item_cost(id,price)*1.12 then
		return price+150,"opening"
	end
	if slot and not slot.done and o.aug_fit~="curse" and (o.mult or 0)>=0.65 then
		return math.min(price,B.item_cost(id,price))*(slot==c.six.next and 1.32 or 1.12),slot.reason
	end
	if rank and not c.six and c.targets and c.targets[id] and o.aug_fit~="curse" and (o.mult or 0)>=0.78 then
		-- Use an actual shop price, never a nominal full price for a partial upgrade.
		local fair=math.min(price,B.item_cost(id,price))
		return fair*(rank<=3 and 1.28 or 1.05), "meta"
	end
	if id=="item_dc_quickening_charm" and (st.counts.item_pers or 0)>0 and price<=900
		and o.aug_fit~="curse" and (b.meta_index.item_dc_spell_prism or
			(b.hero=="ursa" and b.held.rampage_paws)) then
		return price+700,"cooldown"
	end
	if id=="item_wraith_band" and b.hero=="ursa" and (st.free or 0)>=3 and c.round<=9
		and price<=850 and (st.money or 0)-price>=1600 and has_bonus(o,"ursa_fury_swipes") then
		local loss=0
		for _,aug in ipairs(o.augments or {}) do loss=loss+math.max(0,-(aug.worth or 0)) end
		if loss<=300 then return price+640-loss,"affix" end
	end
	if B.boot_step(c,o,st.counts) and price<=B.item_cost(id,price)*1.25 then
		return price+math.max(180,500+math.min(0,o.aug_total or 0)),"boots"
	end
	if B.prism_step(c,o,st.counts) and price<=B.item_cost(id,price)*1.25 then
		return price+math.max(180,500+math.min(0,o.aug_total or 0)),"cooldown"
	end
	if B.wind_step(c,o,st.counts) and price<=B.item_cost(id,price)*1.25 then
		return price+700,"wind_waker"
	end
	if id=="item_cyclone" and price<=3000 and o.aug_fit~="curse"
		and (c.round>=10 or (b.hero=="ursa" and has_bonus(o,"ursa_enrage") and st.money-price>=2000)) then
		return price+550,"dodge"
	end
	if grade==1 and plan.visits>0 and price<=B.item_cost(id,price)*1.12
		and not c.spike and (o.mult or 0)>=0.85 and B.priority_part(c,o,st.counts) then
		return price+180,"meta_part"
	end
	-- A complete intermediate often has poor standalone stats. Count the
	-- investment only while an unfinished recipe and a spare slot exist.
	if grade==1 and plan.required[id] and plan.visits>0 and st.free>=2
		and (o.mult or 0)>=0.85 and not B.is_raw_component(id) and o.aug_fit~="curse"
		and not c.spike and price<=B.item_cost(id,price)*1.12 then
		return math.min(price,B.item_cost(id,price))*1.12,"meta_part"
	end
end

function B.shop_gain(o,st,ctx,trial)
	o.plan_reason=nil
	if B.sustain_conflict(ctx,o,st.counts) then o.defer="covered";return -9999 end
	if B.sword_covered(o.item,st.counts,ctx and ctx.six) or B.sword_covered(o.part_item,st.counts,ctx and ctx.six) then
		o.defer="sword_owned";return -9999
	end
	if B.plan_covered(ctx,o,st.counts) then o.defer="covered_part";return -9999 end
	if B.excluded(o.item) or B.excluded(o.part_item) then o.defer="user_ban";return -9999 end
	local raw,rep=o.worth(st,trial and o or nil)
	if not B.plan_allows(ctx,o,st.counts) then o.defer=B.purchase_block(o.item) or "strict";return -9999 end
	if not raw then return -9999,rep end
	-- The achievement bonus must never pay for displacing a finished core.
	if (o.is_ach_relic or o.is_ach_relic_part) and type(rep)=="table" and not rep.raw and (rep.cost or 0)>=1500 then
		o.defer="relic_delay"
		return -9999,rep
	end
	local floor,source
	if not rep and not o.is_ach_relic and not o.is_ach_relic_part then
		floor,source=route_value(o,st,ctx,raw)
		if B.needs_copy(ctx,o.item,st.counts) and raw>=0 and o.aug_fit~="curse" and (st.free or 0)>0 then
			floor,source=math.max(floor or 0,math.min(B.item_cost(o.item),o.cost or 0)*1.15),"upgrade"
		end
	end
	local value,defer,why=B.strategy_gain(o,raw,st,ctx)
	if floor and not defer and value<floor then value,why=floor,source end
	o.defer,o.strategy=defer,why
	if ctx.metrics then value=B.adaptive_gain(o,value,rep,st,ctx) end
	if ctx.six then value=B.plan_gain(o,value,rep,st,ctx) end
	if not defer and value>0 and not ctx.spike and (B.wanted(o.item) or B.wanted(o.parent_item)) then
		value=value+math.max(value*0.45,700)
		o.strategy="priority"
	end
	return value,rep
end

local function copy_shop_table(t)
	local out={}
	for k,v in pairs(t) do out[k]=v end
	return out
end

function B.sim_state(st)
	local out=copy_shop_table(st)
	out.counts=copy_shop_table(st.counts)
	out.equipped=copy_shop_table(st.equipped)
	out.backpack=copy_shop_table(st.backpack)
	if st.relics then out.relics=copy_shop_table(st.relics) end
	return out
end

-- Both costs came from the live shop. Two cards cannot consume the same
-- discounted part, use a different boot branch, or overfill the backpack.
function B.parts_fit(o,st)
	local used,missing,recipe={},0,false
	for _,p in ipairs(o.parts or {}) do
		if p.owned and p.item then
			if B.same_count(st.counts,p.item)<=B.same_count(used,p.item) then return false end
			used[p.item]=(used[p.item] or 0)+1
		elseif not p.owned and p.recipe then recipe=true
		elseif not p.owned then missing=missing+1 end
	end
	if missing<=1 and next(used) then return true end
	return missing-(not recipe and missing>=2 and 1 or 0)<=st.free+st.bp_free
end

-- Bounded two-card lookahead. Reprice the second purchase after the
-- first, including its opportunity cost, the slot tax and the new role gaps.
function B.best_pair(cards,best,money,st,ctx,lambda)
	if #cards<2 then return best end
	local top=best and best.net or 0
	for _,first in ipairs(cards) do
		local left=money-first.cost
		local sim, price_weight
		for _,next_card in ipairs(cards) do
			if first~=next_card and left>=next_card.cost and not B.same_item(first.item,next_card.item)
				and not B.is_part_of(first.item,next_card.item) and not B.is_part_of(next_card.item,first.item) then
				if not sim then
					sim=B.sim_state(st)
					sim.money=left
					first.apply(sim)
				end
				if B.parts_fit(next_card,sim) then
					local second=copy_shop_table(next_card)
					local gain,rep=B.shop_gain(second,sim,ctx,true)
					price_weight=price_weight or lambda(left,sim)
					local net=gain-price_weight*second.cost
					if not rep and net>0 and first.net+net>top then
						top,best=first.net+net,first
					end
				end
			end
		end
	end
	return best
end
--#endregion
local function in_mode()
	local tc = os.clock()
	if B._in_mode_t and tc < B._in_mode_t then return B._in_mode_v end
	local v = Engine.IsInGame() and Engine.GetLevelNameShort() == "camp"
	B._in_mode_v = v
	B._in_mode_t = tc + 0.25
	return v
end

-- also called from OnDraw, since OnUpdate stops while paused
local function refresh_shop(need_plan)
	local now = os.clock()
	if shop.visit ~= (scope.dialog and scope.dialog.opened) then
		shop.visit, shop.next = scope.dialog and scope.dialog.opened, 0
	end
	if now < shop.next then return end
	local profile_started = shop.profile_start()
	local done=read_shop(need_plan)
	shop.profile_finish("read", profile_started)
	if not done then shop.next=shop.batch and now or now+0.20; return end
	-- When user is browsing manually (or auto-buy finished), refresh every 2.5s instead of hammering DOM every 1s;
	-- if Panorama hadn't populated cards yet on the first frame, retry quickly in 0.55s.
	if need_plan then
		shop.next = now + 1.0
	elseif #(shop.offers or {}) == 0 then
		shop.next = now + 0.55
	else
		shop.next = now + 2.5
	end
	return true
end

function B.review_shop_pins()
	local enabled=selfplay_on()
	local manage=enabled and ui.auto_pin:Get() and not B.is_final_shop()
	local manual=enabled and ui.manual_pin:Get()
	if not refresh_shop(manage or manual) or not (manage or manual) then return end
	if not shop.strategy or not shop.money or shop.money<0 then return end
	if manual and B.review_manual(shop.money,os.clock()) then return end
	if not manage then return end
	buyer.review_seen=buyer.review_seen or {}
	B.manage_pins(shop.money,nil,buyer.review_seen)
end

-- In a stalled shop spend updates on purchases and receipts only. Keep the
-- user's overlay settings and restore drawing after a sustained recovery.
local function shop_frames(delta)
	local visit=scope.dialog and scope.dialog.npc==scope.SHOPKEEPER and scope.dialog.opened
	if not visit or visit~=shop.light_visit then
		shop.light_visit,shop.fast_frames,shop.next_affix_sync=nil,nil,nil
	end
	if not visit then return end
	if delta>=0.25 then
		if not shop.light_visit then
			Log.Write(string.format("[Build] Кадр %.0f мс. Приостанавливаю подсказки лавки до восстановления FPS",delta*1000))
		end
		shop.light_visit,shop.fast_frames=visit,0
		routines.slow_shop_frame=math.max(routines.slow_shop_frame or 0,delta)
	elseif shop.light_visit then
		shop.fast_frames=(delta>0 and delta<0.08) and (shop.fast_frames+1) or 0
		if shop.fast_frames>=12 then
			shop.light_visit,shop.fast_frames,shop.next_affix_sync=nil,nil,nil
			shop._draw_c=nil
		end
	end
end

function B.release_shop()
	shop.light_visit,shop.fast_frames,shop.next_affix_sync=nil,nil,nil
	B._ally_aura_c=nil
	if shop.peak_ms then
		shop.report_perf(string.format("visit peak %.2f ms (%s)",shop.peak_ms,shop.peak_phase or "?"))
		for k in pairs(shop.profile) do shop.profile[k]=0 end
	end
	shop.peak_ms,shop.peak_phase=nil,nil
	shop.batch,shop.plan_tick,shop.plan_visit,shop.visit,shop.next=nil,nil,nil,nil,0
	shop.offers,shop.specials,shop.picked={}, {scrolls={},offers={}},nil
	shop.prof,shop.state,shop.counts,shop.view,shop.read_counts,shop.save_target,shop.strategy=nil,nil,nil,nil,nil,nil,nil
	shop._draw_c,B._gold_panel,B._craft_box_c,B._last_grid_snap=nil,nil,nil,nil
	B._shop_vis_t,B._shop_vis_v,B._npc_vis_t,B._npc_vis_p=nil,nil,nil,nil
	scope.guide_cache={at=0}
	B.clear_panel_cache()
end

-- Inventory events can arrive in batches. The callback never walks the HUD.
function build.OnUnitInventoryUpdated(unit)
	if not unit or unit~=Heroes.GetLocal() then return end
	if buyer.sale and buyer.sale.hero==unit then buyer.sale.changed=true end
	B._run_vec_c,B.loadout_cache,B._emp_sock_sig,B._emp_sock_val=nil,nil,nil,nil
	B._craft_scan_sig,B._synth_craft_sig,B._synth_craft_list=nil,nil,nil
	if scope.dialog and scope.dialog.npc==scope.SHOPKEEPER and not B.inventory_due then
		B.inventory_due=math.max(os.clock()+0.12,B.inventory_resume or 0)
	end
end

function build.OnGameRulesStateChange()
	B._gs_next,B._gs_val,B._in_mode_t,B.inventory_due,B.inventory_resume=nil,nil,nil,nil,nil
end

function build.OnUpdate()
	B.update_swap_ui(in_mode() and Heroes.GetLocal() or nil)
	if B.box_eul_hero then B.check_box_hold(in_mode() and Heroes.GetLocal() or nil,GameRules.GetGameTime()) end
	routines.unlock_parts(not ui.enable:Get() or not in_mode())
	if not ui.enable:Get() or not in_mode() then
		B.swap_observation=nil
		if in_mode() and (B.box_layout or B.pending_swap) then B.try_swap_backpack(true) end
		if shop.batch or shop.state then B.release_shop() end
		return
	end
	if not Heroes.GetLocal() then
		if shop.batch or shop.state then B.release_shop() end
		return
	end
	local t_upd = os.clock()
	if t_upd >= (B._gs_next or 0) then
		B._gs_next = t_upd + 0.35
		local ok_gs, gsv = pcall(GameRules.GetGameState)
		B._gs_val = ok_gs and gsv or nil
	end
	local gs_prog = (Enum.GameState and Enum.GameState.DOTA_GAMERULES_STATE_GAME_IN_PROGRESS) or 5
	if B._gs_val ~= nil and B._gs_val ~= gs_prog then return end
	local delta=B._last_upd_t and t_upd-B._last_upd_t or 0
	B._last_upd_t=t_upd
	-- A background window can update just once per second. Give each callback
	-- more work only when there is time, preserving small slices at normal FPS.
	-- A gap above three seconds is still a slow frame. Resetting to zero
	-- would expire every unfinished scan before the next callback.
	shop.frame_dt=math.min(3,math.max(0,delta))
	shop_frames(delta)
	local hero=Heroes.GetLocal()
	if B.inventory_due and t_upd>=B.inventory_due then
		B.inventory_due=nil
		-- Give a multi-frame HUD scan time to finish even during a stream of updates.
		B.inventory_resume=t_upd+1.0
		shop.next,shop.plan_tick,shop.next_affix_sync=0,nil,nil
		-- An inventory notification is not necessarily a change. The final
		-- validation still rejects stale prices, panel rows and item handles.
		if not (shop.light_visit and shop.batch and shop.batch.inv==B.inv_signature()) then
			shop.batch=nil
		end
	end
	if buyer.sale and B.settle_sale(t_upd) and scope.dialog and scope.dialog.npc==scope.SHOPKEEPER then
		B.shop_heartbeat(t_upd)
		return
	end
	if not scope.dialog and not shop.batch and not buyer.active and not buyer.socket and not buyer.tool_job
		and not B.pending_loose_move and t_upd>=(B.meta_poll_at or 0) then
		B.meta_poll_at=t_upd+2
		B.poll_meta(os.time())
	end
	if hero then B.preview_hero() end
	B.observe_combat(hero,t_upd)
	B.observe_swap(hero,pve_shared.run_stage,GameRules.GetGameTime())
	-- Defer only inventory work. Never starve dodge or combat processing
	-- while the fighter is leaving a saw lane.
	local wheel=pve_shared.socket_wheel_at
	if wheel and not pve_shared.in_airlock then
		local elapsed=GameRules.GetGameTime()-wheel
		if elapsed>=0 and elapsed<1.25 then
			sockets.view=nil
			return
		end
	end
	local active_b = scope.dialog ~= nil or buyer.socket ~= nil or buyer.tool_job ~= nil or B.close_grid_plan ~= nil
	if shop.batch and t_upd-shop.batch.started>B.scan_ttl(shop.batch) then
		shop.batch=nil
	end
	if shop.batch then
		if shop.batch.dialog~=scope.dialog or not shop_open() then
			B.release_shop()
		elseif shop.batch.phase~="ready" then
			if shop.batch.plan then B.shop_heartbeat(t_upd) end
			local started=shop.profile_start()
			B.advance_shop()
			shop.profile_finish("read",started)
			-- At low FPS let auto_buy validate the snapshot this frame.
			if shop.frame_dt<0.25 or not shop.batch or not shop.batch.plan or shop.batch.phase~="ready" then return end
		end
		if shop.batch and shop.batch.phase=="ready" then
			if shop.batch.plan and (buyer.socket or buyer.tool_job or t_upd<(buyer.next or 0)) then
				shop.batch=nil
			else
				B._upd_next=0
			end
		end
	end
	-- Settle pending moves even when self-play was switched off and every
	-- frame is slower than the overlay refresh interval.
	local sweep=B.swap_custom and ui.box_swap:Get() and ui.box_cycle:Get() and B.box_final()
		and routines.autoplay_state() and not pve_shared.in_airlock
	if (B.pending_swap or B.box_layout or sweep) and not buyer.socket and not buyer.tool_job
		and (t_upd < (B._upd_next or 0) or not selfplay_on()) then
		B.try_swap_backpack()
	end
	if t_upd < (B._upd_next or 0) then return end
	B._upd_next = t_upd + (active_b and 0.08 or 0.14)
	shop.profile_enabled = ui.profile:Get()
	recover_dialog()
	if not shop.light_visit or buyer.socket or buyer.tool_job or B.pending_loose_move or B.close_grid_plan then
		update_sockets()
	end
	local is_shop = shop_open()
	if not is_shop and shop.state and (not scope.dialog or scope.dialog.npc~=scope.SHOPKEEPER) then B.release_shop() end
	if not (scope.dialog and is_shop) then publish_npc_pick() end
	-- the socket prompt may replace the shop view, so this runs whether or not the shop reads open
	B.tick_close_grid()
	if is_shop and pve_shared.shop_reviewing and pve_shared.shop_reviewing() then
		B.review_shop_pins()
		return
	end
	local buying = is_shop and selfplay_on()
	-- auto_buy owns these jobs while shopping. Never advance two steps
	-- against the same Panorama frame.
	if not buying then
		if buyer.socket then socket_step() end
		if buyer.tool_job and B.tool_step then B.tool_step() end
	end
	if buying and scope.dialog then
		if buyer.visit ~= scope.dialog.opened then
			buyer.life_job,buyer.life_blocked=nil,nil
			buyer.final = nil
			buyer.visit, buyer.done, buyer.gold, buyer.key, buyer.misses, buyer.way, buyer.skip = scope.dialog.opened, false, nil, nil, 0, 1, {}
			buyer.bought_at = {}
			buyer.active, buyer.last_part_name, buyer.plan_logged, buyer.zero_gold_tries = nil, nil, false, 0
			buyer.craft_expect, buyer.craft_disabled = nil, false
			buyer.pending_tool,buyer.pending_tool_aff,buyer.last_kind,buyer.expect_cost,buyer.shop_sig=nil,nil,nil,nil,nil
			buyer.missing_balance_since=nil
			buyer.swaps, buyer.next_swap_t = 0, 0
			buyer.sale,buyer.sale_blocked=nil,nil
			buyer.direct_parts,buyer.before_offer,buyer.pending_cleanse=nil,nil,nil
			B.reroll_visit(B.current_round(),Heroes.GetLocal(),GameRules.GetGameTime())
			buyer.reroll_wait,buyer.reroll_blocked,buyer.rechecked=nil,false,nil
			buyer.pin_tries, buyer.pin_next, buyer.last_mode, buyer.part_pin = {}, 0, nil, nil
			buyer.review_seen,buyer.review_order=nil,nil
			buyer.last_life_filled = 0
			B._life_visit_id, B._life_visit_floor = scope.dialog.opened, 0
			B._life_probe_key, B._life_probe_val, B._life_probe_ready_at, B._life_log_sig = nil, nil, 0, nil
			buyer.next = os.clock() + 0.65
			Config.WriteString("dc_shared", "shop_done", "")
		end
	end
	-- auto_buy reads the current offers on every decision. The periodic
	-- reader is for browsing only, never simulate purchases twice.
	if buying and buyer.done then B.review_shop_pins()
	elseif is_shop and not buying then refresh_shop(ui.adaptive:Get()) end
	if buying then
		auto_buy()
		-- Never click sockets or send Cancel/CloseGrid from loose auto-socketing while shop is open
		-- (that dismissed the shop before auto_buy could even make its first purchase!). Sync affixes only.
		if not shop.light_visit or B.pending_loose_move or t_upd>=(shop.next_affix_sync or 0) then
			B.try_auto_socket_loose(true)
			if shop.light_visit then shop.next_affix_sync=t_upd+4 end
		end
	elseif selfplay_on() and not buyer.socket and not buyer.tool_job then
		B.try_swap_backpack()
		if not B.pending_swap and not B.box_layout then B.try_auto_socket_loose(false) end
	end
end

function build.OnDraw()
	if not ui.enable:Get() or not in_mode() then return end
	if shop.light_visit and scope.dialog and scope.dialog.npc==scope.SHOPKEEPER
		and scope.dialog.opened==shop.light_visit and not (GameRules.IsPaused and GameRules.IsPaused()) then return end
	local wheel=pve_shared.socket_wheel_at
	if wheel and not pve_shared.in_airlock and math.abs(GameRules.GetGameTime()-wheel)<1.25 then return end
	if not Heroes.GetLocal() then return end
	local gs_prog = (Enum.GameState and Enum.GameState.DOTA_GAMERULES_STATE_GAME_IN_PROGRESS) or 5
	if B._gs_val ~= nil and B._gs_val ~= gs_prog then return end
	draw_sockets()
	-- OnUpdate stops while the game is paused, so the draw side recovers the dialog too
	recover_dialog()
	if not scope.dialog then return end
	if shop_open() then
		-- Only run DOM read_shop() inside OnDraw when game is paused (OnUpdate isn't ticking)
		if os.clock() - (B._last_upd_t or 0) > 0.35 and not (shop.batch and shop.batch.plan)
			and (not B._last_upd_t or not GameRules.IsPaused or GameRules.IsPaused()) then
			refresh_shop(false)
		end
		draw_shop()
	else
		draw_npc()
	end
end

function build.OnGameEnd()
	B.clear_box_warning()
	B.box_cooldowns=nil
	buyer.reroll_round=nil
	B.reset_forecast()
	B.clear_box_eul()
	B.release_shop()
	routines.unlock_parts(true)
	if shop.profile.read_count + shop.profile.draw_count > 0 then shop.report_perf("end") end
	for k in pairs(shop.profile) do shop.profile[k] = 0 end
	shop.specials, shop.prof, shop.counts, shop.read_counts = {scrolls = {}, offers = {}}, nil, nil, nil
	buyer.life_job,buyer.life_blocked=nil,nil
	shop.visit, shop.plan_visit, shop.plan_tick, shop.next, buyer.visit = nil, nil, nil, 0, nil
	B._gs_val, B._gs_next = nil, nil
	buyer.sale,buyer.sale_blocked,B.inventory_due,B.inventory_resume=nil,nil,nil,nil
	buyer.direct_parts,buyer.before_offer,buyer.pending_cleanse,buyer.cleanse_paid=nil,nil,nil,nil
	scope.sizes, scope.sizes_n = {}, 0
	B.room,B.sample_at,shop.strategy,B._gm_scan,B._npc_board_c=nil,nil,nil,nil,nil
	B.departure,B.income,B.route,B.branch=nil,nil,nil,nil
	buyer.final = nil
	buyer.craft_expect,buyer.pending_tool,buyer.pending_tool_aff=nil,nil,nil
	buyer.missing_balance_since=nil
	scope.dialog, shop.offers, shop.picked, shop.save_target, shop.state, shop.view = nil, {}, nil, nil, nil, nil
	buyer.active, buyer.socket, buyer.tool_job, buyer.done, buyer.gold, buyer.plan_logged = nil, nil, nil, false, nil, false
	buyer.rerolls, buyer.free_rerolls, buyer.reroll_wait, buyer.reroll_blocked = 0, 0, nil, false
			buyer.reroll_spent, buyer.visit_money, buyer.rechecked = 0, nil, nil
	B.shop_rerolls_done = 0
	B.swap_hero,B.swap_origin,B.swap_retry,B.pending_swap=nil,nil,nil,nil
	B.box_tracks,B.box_layout,B.box_until,B.box_recovery=nil,nil,nil,nil
	B._hp_affixes,B.swap_observation,B.swap_report=nil,nil,nil
	B.sockets_full_sig,B._swap_skip_sig=nil,nil
	B.scroll_handles,B.attached_scrolls=nil,nil
	B.retry_socket,B.loose_idle_scan,B.socket_probe,B.socket_probed=nil,nil,nil,nil
	B.deferred_loose, B.last_inv_sig, B.inv_sig_changed_at = {}, nil, nil
	B.bad_affix_fails, B.perm_bad_affixes, B.need_hud_loose_click, B.hud_loose_next = {}, {}, nil, 0
	B.bad_sock_slots, B.sock_slot_fails = {}, {}
	B.shop_done_at = nil
	buyer.review_seen,buyer.review_order=nil,nil
	B.shard_bought_at = nil
	B._life_log_sig, B._life_log_t = nil, nil
	B._in_mode_t, B._recover_next, B._upd_next, B._find_next = nil, nil, nil, nil
	B._shop_vis_t, B._shop_vis_v, B._npc_vis_t, B._npc_vis_v, B._npc_vis_p, shop._draw_c = nil, nil, nil, nil, nil, nil
	B._gold_panel, B._gold_hdr_next, B._craft_box_c, B._craft_scan_next, B._last_upd_t, B._life_probe_gen = nil, nil, nil, nil, nil, nil
	B._life_probe_key, B._life_probe_val, B._life_probe_ready_at, B._life_visit_id, B._life_visit_floor, B._life_log_sig = nil, nil, nil, nil, nil, nil
	scope.guide_cache = {at = 0}
	scope.npc_view = {at = 0, cards = {}}
	sockets.view = nil
	if B.clear_panel_cache then B.clear_panel_cache() end
	B.reward_watch=nil
	B.seen_affixes, B.loose_queue, B.loose_grid_since, B.loose_next = nil, nil, nil, 0
	B.loose_open_tries, B.loose_open_next, B.close_grid_plan, B.match_seen_at = {}, 0, nil, nil
	B.hud_loose_sig,B.hud_loose_tries,B.hud_request_until,B.socket_layout=nil,0,nil,nil
	B.slotted_affixes, B.bad_affixes, B.shop_new_affixes, B.pending_loose_move, B.last_filled_total, B.socket_changed_at, B.socket_holds, B.socket_event_keys = {}, {}, {}, nil, nil, nil, nil, nil
	B.locked_slots = {}
	B.lock_pending = {}
	B.aug_pin_pending,B.aug_pin_key=nil,nil
	buyer.crafted_items,buyer.part_pin = {},nil
	B.crafted_items = {}
	B.extract_locks=nil
	B._gm, B._plan_pref_hk, B._plan_prefs, B._ally_aura_c, B._run_vec_c, B._last_grid_snap = nil, nil, nil, nil, nil, nil
	Config.WriteString("dc_shared", "shop_done", "")
end

function build.OnPreReload() B.clear_box_eul(); B.release_shop(); routines.unlock_parts(true) end
return build
end
