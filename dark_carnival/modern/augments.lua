return function()
-- Dark Carnival v4.0: Smart Augment Grid & Event NPC Intelligence Engine.
-- Understands all Valve Dark Carnival affix mechanics from `npc_items_affixes.txt`:
--   * item_extra_charge    -> strictly high-impact ACTIVE items (BKB/Satanic/Refresher/Dagon/Bloodthorn/Shiva/Pipe/Crimson)
--   * item_active_bonus    -> strictly scaling ACTIVE items (+30..105% active values)
--   * item_stat_bonus      -> highest stat/passive value core items (Skadi/Heart/Butterfly/Trident/Daedalus/Octarine/AC)
--   * support_adjacent     -> middle socket (index 1 of 3) directly between highest-value augments (+25..100% above & below)
--   * support_all          -> 3+ socket core item holding the highest total worth of other augments (+15..35% to all)
--   * eldritch / curse     -> NEVER equipped core items (park in backpack or skip)
--   * hero / event ability -> magnet toward existing support_adjacent / support_all sockets + leave middle open for future Adjacent Amp!
local M = {}

local ACTIVE_CHARGE_SCORE = {
	item_black_king_bar = 100,
	item_satanic = 98,
	item_slippers_of_the_abyss = 97, item_dc_slippers_of_the_abyss = 97,
	item_refresher = 96,
	item_dagon_5 = 95, item_dagon_4 = 90, item_dagon_3 = 84,
	item_bloodthorn = 94,
	item_shivas_guard = 92,
	item_bloodstone = 91,
	item_pipe = 89,
	item_crimson_guard = 89,
	item_guardian_greaves = 87,
	item_ethereal_blade = 86,
	item_mjollnir = 84,
	item_blade_mail = 83,
	item_wind_waker = 82,
	item_necronomicon_4 = 81, item_necronomicon_3 = 76,
	item_dc_force_boots = 79, item_force_boots = 79,
	item_manta = 77,
	item_gleipnir = 76,
	item_crellas_crozier = 75,
	item_dc_boots_of_bearing = 75, item_boots_of_bearing = 73,
	item_lotus_orb = 74,
	item_disperser = 74,
	item_veil_of_discord = 72,
	item_sheepstick = 72,
	item_orchid = 71,
	item_abyssal_blade = 71,
	item_silver_edge = 70,
	item_nullifier = 68,
	item_glimmer_cape = 66,
	item_solar_crest = 65,
	item_mekansm = 64,
	item_hurricane_pike = 62,
	item_arcane_blink = 65, item_swift_blink = 65, item_overwhelming_blink = 65,
	item_ghost = 58,
	item_phase_boots = 35,
	item_arcane_boots = 38,
}

local ACTIVE_BONUS_SCORE = {
	item_treads_of_ermacor = 105, -- selected bonuses only, never extra charges
	item_dagon_5 = 100, item_dagon_4 = 94, item_dagon_3 = 86,
	item_shivas_guard = 96,
	item_bloodthorn = 95,
	item_satanic = 94,
	item_bloodstone = 93,
	item_pipe = 92,
	item_crimson_guard = 92,
	item_guardian_greaves = 90,
	item_ethereal_blade = 89,
	item_mjollnir = 88,
	item_blade_mail = 86,
	item_black_king_bar = 85,
	item_crellas_crozier = 84,
	item_gleipnir = 82,
	item_veil_of_discord = 80,
	item_dc_boots_of_bearing = 79, item_boots_of_bearing = 77,
	item_wind_waker = 76,
	item_dc_force_boots = 75, item_force_boots = 75,
	item_disperser = 74,
	item_manta = 73,
	item_parasma = 72,
	item_lotus_orb = 71,
	item_necronomicon_4 = 75, item_necronomicon_3 = 70,
	item_orchid = 70,
	item_mekansm = 68,
	item_solar_crest = 66,
	item_glimmer_cape = 64,
	item_abyssal_blade = 64,
	item_silver_edge = 62,
	item_phase_boots = 36,
	item_arcane_boots = 40,
}

local STAT_STICK_BONUS = {
	item_dc_trident = 2200,
	item_skadi = 2000,
	item_heart = 1950,
	item_butterfly = 1850,
	item_greater_crit = 1800,
	item_bloodthorn = 1750,
	item_satanic = 1700,
	item_octarine_core = 1700,
	item_assault = 1650,
	item_shivas_guard = 1600,
	item_kaya_and_sange = 1550,
	item_yasha_and_kaya = 1550,
	item_sange_and_yasha = 1550,
	item_parasma = 1550,
	item_dc_giants_ring = 1650,
	item_monkey_king_bar = 1500,
	item_mjollnir = 1450,
	item_desolator = 1400,
	item_dc_stygian_desolator = 1750,
	item_bloodstone = 1450,
	item_eternal_shroud = 1350,
	item_ultimate_scepter = 1200,
	item_manta = 1300,
	item_berserkers_sabatons = 1350,
	item_slippers_of_the_abyss = 1350,
	item_treads_of_ermacor = 1300,
}

local PASSIVE_ONLY_ITEMS = {
	item_heart = true, item_skadi = true, item_butterfly = true, item_greater_crit = true,
	item_assault = true, item_octarine_core = true, item_kaya_and_sange = true,
	item_yasha_and_kaya = true, item_sange_and_yasha = true, item_dc_trident = true,
	item_monkey_king_bar = true, item_desolator = true, item_dc_stygian_desolator = true,
	item_eternal_shroud = true, item_ultimate_scepter = true, item_radiance = true,
	item_boots = true, item_power_treads = true, item_tranquil_boots = true,
	item_aether_lens = true, item_kaya = true, item_sange = true, item_yasha = true,
	item_mage_slayer = true, item_echo_sabre = true, item_harpoon = false,
	item_basher = true, item_crystalys = true, item_maelstrom = true, item_hyperstone = true,
	item_moon_shard = true, item_vladmir = true, item_vanguard = true,
	item_dc_giants_ring = true, item_parasma = true,
}

-- Heroes strongly benefiting from Tonko +65 AoE vs +9% CDR
local TONKO_AOE_HEROES = {
	axe = true, mars = true, tidehunter = true, shredder = true, kunkka = true,
	dawnbreaker = true, crystal_maiden = true, venomancer = true, gyrocopter = true,
	snapfire = true, hoodwink = true, muerta = true, dark_seer = true, techies = true,
	lina = true, mirana = true, largo = true, bex = true,
}
local TONKO_CDR_HEROES = {
	invoker = true, oracle = true, dazzle = true, keeper_of_the_light = true,
	arc_warden = true, void_spirit = true, marci = true,
	legion_commander = true, windrunner = true,
}
local ZAPPY_SPELL_HEROES = {
	invoker = true, lina = true, crystal_maiden = true, venomancer = true,
	shredder = true, muerta = true, bex = true, techies = true,
	keeper_of_the_light = true, dark_seer = true, gyrocopter = true,
	snapfire = true, hoodwink = true, mirana = true,
}
local TUBBY_TANK_HEROES = {
	axe = true, mars = true, legion_commander = true, dawnbreaker = true,
	kunkka = true, shredder = true, largo = true, spirit_breaker = true, ursa = true,
}

M.ACTIVE_CHARGE_SCORE = ACTIVE_CHARGE_SCORE
M.ACTIVE_BONUS_SCORE = ACTIVE_BONUS_SCORE

-- Avoid byte-wise locale conversion of UTF-8 in the Russian shop.
function M.upper(s)
	if not s:find("[\128-\255]") then return s:upper() end
	s=s:gsub("[a-z]",string.upper)
	if not s:find("[\xD0\xD1]") then return s end
	s=s:gsub("\xD0([\xB0-\xBF])",function(c) return "\xD0"..string.char(c:byte()-32) end)
	s=s:gsub("\xD1([\x80-\x8F])",function(c) return "\xD0"..string.char(c:byte()+32) end)
	return (s:gsub("\xD1\x91","\xD0\x81"))
end

local function lower(s)
	if not s:find("[\xD0\xD1]") then return s:lower() end
	s=s:gsub("[A-Z]",string.lower)
	s=s:gsub("\xD0([\x90-\x9F])",function(c) return "\xD0"..string.char(c:byte()+32) end)
	s=s:gsub("\xD0([\xA0-\xAF])",function(c) return "\xD1"..string.char(c:byte()-32) end)
	return (s:gsub("\xD0\x81","\xD1\x91"))
end

-- The names of Bex's Eldritch Grasp and Curse Whistle are not penalties.
function M.curse_id(id)
	if type(id)~="string" or id=="" then return false end
	local key=id:lower():gsub("^item_dark_carnival_affix_","")
	return key=="eldritch" or key=="curse" or key=="cursed"
		or (key:find("^eldritch_")~=nil and not key:find("^eldritch_grasp"))
		or (key:find("^cursed?_")~=nil and not key:find("^curse_whistle"))
end

-- Classify any augment (UI `aug` table and/or internal entity `raw_name`) into exact mechanical role.
function M.classify(aug, raw_name)
	local rar = (type(aug) == "table" and tonumber(aug.rarity)) or 1
	local ab = (type(aug) == "table" and tostring(aug.ability or "")) or ""
	local title = (type(aug) == "table" and tostring(aug.title or "")) or ""
	local icon = (type(aug) == "table" and tostring(aug.icon or "")) or ""
	local lines = (type(aug) == "table" and aug.lines) or {}
	local blob = lower(tostring(raw_name or "") .. " " .. ab .. " " .. title .. " " .. icon .. " " .. table.concat(lines, " "))

	if rar < 0 or (type(aug) == "table" and aug.eldritch)
		or M.curse_id(raw_name) or M.curse_id(ab) or M.curse_id(title)
		or icon:lower():find("/eldritch[._]") or blob:find("weakens you", 1, true)
		or blob:find("жуткая примочка",1,true) or lower(title):find("^проклят") or lower(title):find("^жутк") then
		return "curse"
	end
	if blob:find("extra_charge", 1, true) or blob:find("second charge", 1, true)
		or blob:find("extra charge", 1, true) or blob:find("второй заряд", 1, true) or blob:find("доп. заряд предмета",1,true)
		or blob:find("+1 заряд", 1, true) or blob:find("дополнительный заряд", 1, true) then
		return "extra_charge"
	end
	if blob:find("active_bonus", 1, true) or blob:find("active ability", 1, true)
		or blob:find("active values", 1, true) or blob:find("активной способност", 1, true)
		or blob:find("активных способност", 1, true) then
		return "active_bonus"
	end
	if blob:find("stat_bonus", 1, true) or blob:find("stat bonuses and passive", 1, true)
		or blob:find("бонусы характеристик", 1, true) or blob:find("пассивных способност", 1, true) then
		return "stat_bonus"
	end
	if blob:find("support_adjacent", 1, true) or blob:find("adjacent amplifier", 1, true)
		or blob:find("above and below", 1, true) or blob:find("выше и ниже", 1, true)
		or blob:find("соседн", 1, true) then
		return "support_adjacent"
	end
	if blob:find("support_all", 1, true) or blob:find("universal_amplifier", 1, true)
		or blob:find("augment amplifier", 1, true) or blob:find("every other augment", 1, true)
		or blob:find("всех остальных примочек", 1, true) or blob:find("усилитель примочек", 1, true)
		or blob:find("усилитель улучшений", 1, true) then
		return "support_all"
	end
	return "hero_ability"
end

-- Read exact slotted affix internal names & real server socket counts per item entity from `m_hAffixManager`.
-- Returns: by_item[item_ent_idx][sock_idx] = affix_name, slotted_set[affix_ent_idx] = true, sock_counts[item_ent_idx] = n_sockets
-- ids[item_ent_idx][sock_idx] is the actual affix entity even when its name is unavailable.
local function handle_index(h)
	if type(h)=="userdata" or type(h)=="table" then
		local ok,id=pcall(Entity.GetIndex,h)
		if ok and id and id>0 then return id end
	elseif type(h)=="number" and h>0 and h~=16777215 and h~=4294967295 then
		local id=h & 0x3fff
		if id>0 then return id end
	end
end

local function resolve_handle(h,id)
	if type(h)=="userdata" or type(h)=="table" then return h end
	if id and Entity.Get then
		local ok,ent=pcall(Entity.Get,id)
		if ok and ent then return ent end
	end
end

-- Some clients expose a vector as a table instead of a length and indexed fields.
-- A sparse or unreadable row must never turn into a list of free sockets.
local function vector(v,limit)
	if type(v)~="table" then return tonumber(v) end
	local offset=v[0]~=nil and 0 or 1
	local n=0
	for k in pairs(v) do
		if type(k)~="number" or k%1~=0 or k<offset or k>=limit+offset then return nil end
		n=math.max(n,k-offset+1)
	end
	return n,offset
end

local function read_item(mgr,ii,by_item,slotted,counts,ids,row)
	local key=string.format("m_vecItemState.%04d",ii)
	local base=key..".m_vecSocketState"
	local h,sockets
	if row then h,sockets=row.m_hItem,row.m_vecSocketState
	else h,sockets=Entity.GetField(mgr,key..".m_hItem"),Entity.GetField(mgr,base) end
	local item=handle_index(h)
	local n,offset=vector(sockets,7)
	if not n or n%1~=0 or n<0 or n>7 then return end
	local complete=true
	for j=0,n-1 do
		local handle
		if offset then
			local socket=sockets[j+offset]
			handle=socket and socket.m_hAffix
		else
			handle=Entity.GetField(mgr,string.format("%s.%04d.m_hAffix",base,j))
		end
		local id=handle_index(handle)
		if not id and handle~=0 and handle~=-1 and handle~=16777215 and handle~=4294967295 then complete=false end
		if id then
			slotted[id]=true
			if item then
				ids[item]=ids[item] or {}
				ids[item][j]=id
				by_item[item]=by_item[item] or {}
				by_item[item][j]=""
				local ent=resolve_handle(handle,id)
				if ent then
					local ok,name=pcall(Ability.GetName,ent)
					if ok and type(name)=="string" then by_item[item][j]=name end
				end
			end
		end
	end
	-- Never expose the unread tail of a partially replicated row as free.
	if item and complete then counts[item]=n end
end

function M.read_affix_manager(gm_ent)
	local by_item,slotted,counts,ids={},{},{},{}
	if gm_ent and Entity and Entity.GetField and Entities and Entities.Contains and Entities.Contains(gm_ent) then
		pcall(function()
			local h=Entity.GetField(gm_ent,"m_hAffixManager")
			local mgr=resolve_handle(h,handle_index(h))
			if not mgr then return end
			local rows=type(mgr)=="table" and mgr.m_vecItemState or Entity.GetField(mgr,"m_vecItemState")
			local n,offset=vector(rows,256)
			for i=0,math.min(n or 0,256)-1 do
				-- One stale item must not hide the rest of the party inventory.
				pcall(read_item,mgr,i,by_item,slotted,counts,ids,offset and rows[i+offset])
			end
		end)
	end
	return by_item,slotted,counts,ids
end

local function is_active_item(name, item_data, kind)
	if not name or name == "" then return false end
	if name=="item_treads_of_ermacor" then return kind=="active_bonus" end
	if PASSIVE_ONLY_ITEMS[name] or name=="item_armlet"
		or name=="item_dc_armlet" or name=="item_dc_radiance" then return false end
	if ACTIVE_CHARGE_SCORE[name] or ACTIVE_BONUS_SCORE[name] then return true end
	local d = item_data and item_data[name]
	return d ~= nil and d.act == true
end

-- Reject toggle-only and passive equipment even if the static catalogue
-- lists the base item as active. Missing runtime flags retain its static fit.
local function active_host(name,item,data,kind)
	if not is_active_item(name,data,kind) then return false end
	if item and Ability.IsPassive then
		local ok,passive=pcall(Ability.IsPassive,item)
		if ok and passive then return false end
	end
	if item and Ability.GetBehavior then
		local ok,flags=pcall(Ability.GetBehavior,item,true)
		if ok and type(flags)=="number" and flags>0 and ((flags & 512)~=0 or ((flags & 2)~=0 and (flags & 28)==0)) then return false end
	end
	return true
end

-- The value of an extra use is different from the item's resale value.
-- A cheap, repeatable sprint has priority over a second Static Charge.
-- The custom charge scroll can target Echo Sabre in the optional Kunkka build.
-- Keep it passive for active-effect scrolls. Never infer a spare charge from an unresolved affix.
local function sabre_space(name,cell,affs)
	if name~="item_echo_sabre" or not M.sabre_enabled or not M.sabre_enabled()
		or (cell.slot or 9)>5 then return 0 end
	local free=0
	for _,s in ipairs(cell.sockets or {}) do
		local raw=affs and affs[s.index]
		if s.empty and not raw and not s.affix then
			free=free+1
		else
			local id=raw or s.ability
			if not id or id=="" or M.classify({ability=id,rarity=s.rarity or 1},id)=="extra_charge" then return 0 end
		end
	end
	return free
end
local function charge_priority(name,charged)
    if name=="item_echo_sabre" then return 180 end
    local rating=ACTIVE_CHARGE_SCORE[name] or 55
    return charged and rating-64 or rating
end

-- Grid information can lag behind the source of item sockets. Only infer
-- an empty socket when its item has a known socket count and no affix handle.
-- A quest item can inherit the old slot's Panorama cell. It must not be a
-- destination even for an initial probe with no manager snapshot yet.
function M.socket_host(name)
    return name~=nil and name~="" and name~="item_moon_shard" and name~="item_ultimate_scepter_roshan"
        and name~="item_dark_carnival_fragile_egg" and name~="item_dark_carnival_souvenir_activator"
        and (not M.is_equipment or M.is_equipment(name))
end

function M.charge_grid(hero,counts,by_item,ids,panorama)
    local view={cells={}}
    if not hero then return view end
    local shown={}
    for _,cell in ipairs(panorama and panorama.cells or {}) do
        if cell.slot then shown[cell.slot]=cell.sockets end
    end
    for slot=0,5 do
        local item=NPC.GetItemByIndex(hero,slot)
        local idx=item and Entity.GetIndex(item)
        local n=idx and counts and counts[idx]
        if idx and M.socket_host(Ability.GetName(item)) and ((n and n>0) or (not n and shown[slot])) then
            local visible={}
            for _,socket in ipairs(shown[slot] or {}) do
                if socket.index then visible[socket.index]=socket end
            end
            local sockets={}
            for i=0,n and math.min(6,n-1) or 6 do
                local ui=visible[i]
                if n or ui then
                    local raw=by_item and by_item[idx] and by_item[idx][i]
                    local id=ids and ids[idx] and ids[idx][i]
                    local empty=not raw and not id and (not ui or ui.empty==true)
                    sockets[#sockets+1]={index=i,empty=empty,ability=(raw~="" and raw) or (ui and ui.ability),
                        rarity=ui and ui.rarity,affix=id}
                end
            end
            if #sockets>0 then view.cells[#view.cells+1]={slot=slot,sockets=sockets,item_idx=idx} end
        end
    end
    return view
end

-- Count only usable slots before buying a charge. Read the manager once
-- per changed inventory, outside the shop's candidate loop.
function M.free_sockets(hero,view,counts,by_item,ids,item_data)
    if not hero then return 0,0,false,0,0,0 end
    view=M.charge_grid(hero,counts,by_item,ids,view)
    local empty,active,known,amplifier,sabre,ermacor=0,0,true,0,0,0
    -- Zero sockets and a missing snapshot have different meanings.
    for slot=0,5 do
        local it=NPC.GetItemByIndex(hero,slot)
        if it and M.socket_host(Ability.GetName(it)) and not (counts and counts[Entity.GetIndex(it)]~=nil) then known=false;break end
    end
    for _,cell in ipairs(view.cells or {}) do
        local slot=cell.slot
        local it=slot and slot>=0 and slot<=5 and NPC.GetItemByIndex(hero,slot)
        if it and M.socket_host(Ability.GetName(it)) then
            local name=Ability.GetName(it)
            local valid=active_host(name,it,item_data)
            local selected=name=="item_treads_of_ermacor" and active_host(name,it,item_data,"active_bonus")
            if sabre_space(Ability.GetName(it),cell,by_item and by_item[Entity.GetIndex(it)])>0 then sabre=1 end
            for _,sock in ipairs(cell.sockets or {}) do
                if sock.empty then
                    empty=empty+1
                    if valid then active=active+1 elseif selected then ermacor=ermacor+1 end
                    if #cell.sockets>1 then amplifier=amplifier+1 end
                end
            end
        end
    end
    return empty,active,known,amplifier,sabre,ermacor
end

local function socket_kind(sock, raw_aff)
	if raw_aff and raw_aff ~= "" then
		return M.classify({rarity = sock.rarity or 1, ability = sock.ability or ""}, raw_aff)
	end
	return M.classify({rarity = sock.rarity or 1, ability = sock.ability or ""}, nil)
end

-- Evaluate the placement score of putting `aug` (of `aug_kind`) into empty socket `(cell, sock)` of `item_name`.
function M.score_socket(cell, sock, item_name, aug, aug_kind, cell_affixes, keep, ctx, relic)
	local socks = cell.sockets or {}
	local ns = #socks
	local sidx = sock.index or 0
	local equipped = (cell.slot or 9) <= 5
	local item_data = ctx.item_data
	local eval_worth = ctx.eval_worth
	local prof, v, state = ctx.prof, ctx.v, ctx.state

	-- 1) Eldritch / Cursed augment: NEVER in equipped items; park in backpack only
	if aug_kind == "curse" then
		if not equipped then return 500 - keep * 0.1 end
		return -50000
	end

	if not M.socket_host(item_name) then
		return -9000 + (equipped and 0 or -1000)
	end

	-- Inspect existing augments in the SAME item (for support_adjacent / support_all / duplicate checks)
	local other_worth_sum = 0
	local adj_worth_sum = 0
	local has_support_all = false
	local has_adj_neighbor = false
	local matching,foreign=0,0
	local has_extra_charge = false
	local adj_is_support = false

	for _, sk in ipairs(socks) do
		if sk.index ~= sidx and (not sk.empty or (cell_affixes and cell_affixes[sk.index])) then
			local raw_a = cell_affixes and cell_affixes[sk.index] or nil
			local sk_kind = socket_kind(sk, raw_a)
			if relic and sk_kind~="support_all" and sk_kind~="support_adjacent" then
				if sk_kind~="curse" and (ctx.augment_relic(raw_a) or ctx.augment_relic(sk.ability))==relic then
					matching=matching+1
				else foreign=foreign+1 end
			end
			local is_adj = math.abs((sk.index or 0) - sidx) == 1
			if sk_kind == "support_all" then
				has_support_all = true
				if is_adj then adj_is_support = true end
			elseif sk_kind == "support_adjacent" then
				if is_adj then
					has_adj_neighbor = true
					adj_is_support = true
				end
			elseif sk_kind == "extra_charge" then
				has_extra_charge = true
			end
			if sk_kind ~= "curse" and sk_kind ~= "support_all" and sk_kind ~= "support_adjacent" then
				local sw = 450
				if eval_worth then
					local fake = {ability = sk.ability or (raw_a or ""), rarity = sk.rarity or 1, lines = {}}
					sw = eval_worth(fake, item_name, prof, v, state) or 450
				else
					sw = (sk.rarity or 1) * 350
				end
				if sw > 0 then
					other_worth_sum = other_worth_sum + sw
					if is_adj then adj_worth_sum = adj_worth_sum + sw end
				end
			end
		end
	end

	local sc = keep

	-- 2) +1 Item Charge: MUST go on a high-impact ACTIVE item!
	if aug_kind == "extra_charge" then
		if is_active_item(item_name, item_data) or sabre_space(item_name,cell,cell_affixes)>0 then
			local act_s = charge_priority(item_name,has_extra_charge)
			sc = math.min(500,math.max(0,keep)*0.06) + act_s * 100
		else
			sc = -20000
		end
		if has_support_all then sc = sc + 320 end
		if has_adj_neighbor then sc = sc + 250 end
		return sc
	end

	-- 3) Item Active Bonus (+30..105% active values): MUST go on a scaling ACTIVE item!
	if aug_kind == "active_bonus" then
		if is_active_item(item_name, item_data, aug_kind) then
			local act_s = ACTIVE_BONUS_SCORE[item_name] or 52
			sc = keep * 0.65 + act_s * 45
		else
			sc = -15000 + keep * 0.05
		end
		if has_support_all then sc = sc + 900 end
		if has_adj_neighbor then sc = sc + 1200 end
		return sc
	end

	-- 4) Item Stat & Passive Bonus (+25..100%): prioritize massive stat sticks!
	if aug_kind == "stat_bonus" then
		local bonus = STAT_STICK_BONUS[item_name] or 0
		if item_name == "item_boots" or item_name == "item_blink" or item_name == "item_refresher"
			or item_name == "item_glimmer_cape" or item_name == "item_force_staff" then
			bonus = bonus - 1400
		end
		sc = keep * 0.85 + bonus
		if has_support_all then sc = sc + 1100 end
		if has_adj_neighbor then sc = sc + 1400 end
		return sc
	end

	-- 5) Adjacent Amplifier (+25..100% to sockets directly above & below): topology is EVERYTHING!
	if aug_kind == "support_adjacent" then
		if ns <= 1 then return -9000 end
		local is_mid = (sidx > 0 and sidx < ns - 1)
		sc = keep * 0.60 + adj_worth_sum * 1.9 + (is_mid and 1500 or -500) + math.min(ns, 4) * 280
		if adj_is_support and adj_worth_sum == 0 then sc = sc - 1200 end
		return sc
	end

	-- 6) Universal / Augment Amplifier (+15..35% to EVERY OTHER augment in this item):
	if aug_kind == "support_all" then
		if ns <= 1 then return -9000 end
		sc = keep * 0.55 + other_worth_sum * 1.35 + (ns - 1) * 580
		if has_support_all then sc = sc - 1400 end
		return sc
	end

	-- Group souvenir rewards for later copying and amplification.
	-- Never block placement when the only host is mixed.
	if relic and equipped and ns>=3 and foreign==0 then
		local data=item_data and item_data[item_name]
		if data and (data.c or 0)>=3800 then sc=sc+800+1000*matching end
	end
	-- 7) Standard Hero Ability / Event Stat Augment:
	--    Magnetize directly into sockets boosted by existing Adjacent / Universal Amplifiers!
	if has_adj_neighbor then
		sc = sc + 2400
	end
	if has_support_all then
		sc = sc + 1700
	end
	-- Leave the middle socket (index 1 of 3+) open when edges are still empty, saving it for a future Adjacent Amplifier!
	if ns >= 3 and not has_adj_neighbor and sidx == 1 then
		local has_empty_edge = false
		for _, sk in ipairs(socks) do
			if sk.empty and (sk.index == 0 or sk.index == ns - 1) then has_empty_edge = true; break end
		end
		if has_empty_edge then sc = sc - 320 end
	end
	return sc
end

-- Unified best-socket resolver used by overlay (`08_drawing.lua`), shop scroll buying (`socket_step`),
-- AND loose/NPC auto-socketing (`try_auto_socket_loose`).
function M.best_socket(view, aug, raw_name, hero, ctx)
	if not (view and view.cells and hero) then return nil end
	local aug_kind = M.classify(aug, raw_name)
	local relic=ctx.augment_relic and (ctx.augment_relic(raw_name) or ctx.augment_relic(aug and aug.ability))
	local by_item = ctx.affix_by_item or {}
	local sock_counts = ctx.sock_counts or {}
	local bad_slots = ctx.bad_slots
	local keep_fn = ctx.keep_score
	local eval_worth = ctx.eval_worth
	local prof, v, state = ctx.prof, ctx.v, ctx.state

	local new_w = nil
	if aug and eval_worth then
		new_w = eval_worth(aug, nil, prof, v, state)
	end

	local best_place, best_place_sc = nil, -math.huge
	local best_park, best_park_sc = nil, -math.huge
	local best_swap, best_swap_gain = nil, 0
	local needs_active=aug_kind=="extra_charge" or aug_kind=="active_bonus"
	local amplifier=aug_kind=="support_all" or aug_kind=="support_adjacent"

	for _, cell in ipairs(view.cells) do
		local item = NPC.GetItemByIndex(hero, cell.slot)
		local iname = item and Ability.GetName(item) or nil
		local iidx = item and Entity.GetIndex(item) or nil
		local cell_affs = iidx and by_item[iidx] or nil
		local real_n_sk = iidx and sock_counts[iidx] or nil
		local reserve=sabre_space(iname,cell,cell_affs)
		local compatible=M.socket_host(iname)
			and (reserve~=1 or aug_kind=="extra_charge")
			and (not needs_active or active_host(iname,item,ctx.item_data,aug_kind) or (aug_kind=="extra_charge" and reserve>0))
			and (not amplifier or (real_n_sk or #cell.sockets)>1)
		local keep = (compatible and keep_fn) and keep_fn(iname, prof, v, aug) or 0
		local equipped = (cell.slot or 9) <= 5
		cell.inactive = false

		for _, sock in ipairs(cell.sockets or {}) do
			local sidx = sock.index or 0
			-- Ignore phantom/stale Panorama child indices beyond the server's real m_vecSocketState count
			if compatible and (real_n_sk == nil or sidx < real_n_sk) then
				local sk_key = tostring(cell.slot or 0) .. ":" .. tostring(sidx)
				local mgr_occupied = cell_affs ~= nil and cell_affs[sidx] ~= nil
				if sock.empty and not mgr_occupied then
					if item and iname and not (bad_slots and bad_slots[sk_key]) then
						local sc = M.score_socket(cell, sock, iname, aug, aug_kind, cell_affs, keep, ctx, relic)
						if equipped then
							if sc > best_place_sc then
								best_place_sc = sc
								best_place = {cell = cell, sock = sock, item = item, slot = cell.slot, iname = iname, score = sc}
							end
						else
							if sc > best_park_sc then
								best_park_sc = sc
								best_park = {cell = cell, sock = sock, item = item, slot = cell.slot, iname = iname, score = sc}
							end
						end
					end
				else
					if not equipped then cell.inactive = true end
					-- An unresolved handle is occupied, but its value is unknown.
					if equipped and new_w and new_w > 0 and aug_kind ~= "curse" and aug_kind~="extra_charge"
						and not sock.empty and (not mgr_occupied or cell_affs[sidx]~="")
						and (not sock.affix or (sock.ability and sock.ability~=""))
						and not (bad_slots and bad_slots[sk_key]) then
						local raw_a = cell_affs and cell_affs[sidx] or nil
						local old_kind = socket_kind(sock, raw_a)
						local old_rar = sock.rarity or 1
						-- Protect Legendary+ (rarity >= 5), Amplifiers, and Extra Charge from being overwritten by weaker augments
						local protected = (old_rar >= 5) or old_kind == "support_adjacent" or old_kind == "support_all" or old_kind == "extra_charge"
						local old_w = eval_worth({ability = sock.ability or (raw_a or ""), rarity = old_rar, lines = {}}, iname, prof, v, state) or 0
						sock.worth = old_w
						local threshold = protected and (old_w * 1.45 + 500) or (old_w * 1.20 + 140)
						if old_kind == "curse" then threshold = -9999 end -- always happy to overwrite a curse!
						if new_w > threshold then
							local gain = new_w - old_w
							if gain > best_swap_gain then
								best_swap_gain = gain
								best_swap = {cell = cell, sock = sock, item = item, slot = cell.slot, iname = iname, gain = gain}
							end
						end
					end
				end
			end
		end
	end

	-- Curse augment: prefer backpack parking, NEVER place into equipped gear!
	if aug_kind == "curse" then
		if best_park then return {kind = "park", target = best_park, aug_kind = aug_kind} end
		return {kind = "keep", aug_kind = aug_kind}
	end
	-- For +1 Charge / Active Bonus when ONLY passive items are equipped right now (score <= -10000):
	-- park/wait if backpack has a slot, otherwise only place if no choice
	if (aug_kind == "extra_charge" or aug_kind == "active_bonus") and best_place and best_place_sc <= -10000 then
		if best_park and best_park_sc > -10000 then
			return {kind = "park", target = best_park, aug_kind = aug_kind}
		end
		return {kind = "keep", aug_kind = aug_kind}
	end
	if best_place then return {kind = "place", target = best_place, aug_kind = aug_kind} end
	if best_swap then return {kind = "swap", target = best_swap, aug_kind = aug_kind} end
	if (aug_kind=="extra_charge" or aug_kind=="active_bonus") and best_park_sc<=-10000 then return {kind="keep",aug_kind=aug_kind} end
	if best_park then return {kind = "park", target = best_park, aug_kind = aug_kind} end
	return {kind = "keep", aug_kind = aug_kind}
end

-- Summarize current augment board for Event NPC decisions (Doozy, Ditto, AugmentSmith, AugmentTuner, ScrollDealer).
function M.board_summary(hero, view, ctx)
	local out = {
		empty_eq = 0, filled_eq = 0,
		has_curse = false, weak_count = 0, god_count = 0,
		best_dup_item = nil, best_dup_score = 0,
		best_fill_item = nil, best_fill_score = 0,
		best_tune_item = nil, best_tune_score = 0,
		best_active_item = nil, best_active_score = 0,
		best_amp_item_worth = 0, best_amp_item_sockets = 0,
	}
	if not (hero and view and view.cells) then return out end
	local by_item = ctx.affix_by_item or {}
	local keep_fn = ctx.keep_score
	local eval_worth = ctx.eval_worth
	local prof, v, state = ctx.prof, ctx.v, ctx.state

	for _, cell in ipairs(view.cells) do
		if (cell.slot or 9) <= 5 then
			local item = NPC.GetItemByIndex(hero, cell.slot)
			local iname = item and Ability.GetName(item) or nil
			if item and M.socket_host(iname) then
				local iidx = Entity.GetIndex(item)
				local cell_affs = by_item[iidx]
				local keep = keep_fn and keep_fn(iname, prof, v, nil) or 1000
				local socks = cell.sockets or {}
				local ns = #socks
				local emp, fil, charged = 0, 0, false
				local item_aug_w, item_god, item_weak, item_curse = 0, 0, 0, false
				local unresolved=false

				for _, sk in ipairs(socks) do
					if sk.empty and not (cell_affs and cell_affs[sk.index]) then
						emp = emp + 1
					else
						fil = fil + 1
						local raw_a = cell_affs and cell_affs[sk.index] or nil
						if raw_a=="" or (sk.affix and not sk.ability) then unresolved=true end
						local sk_kind = socket_kind(sk, raw_a)
						if sk_kind=="extra_charge" then charged=true end
						local rar = sk.rarity or 1
						if sk_kind == "curse" or rar < 0 then
							item_curse = true
							out.has_curse = true
							item_weak = item_weak + 2
						else
							local aw, is_main, is_top = 400, false, false
							if eval_worth then
								aw, is_main, is_top = eval_worth({ability = sk.ability or (raw_a or ""), rarity = rar, lines = {}}, iname, prof, v, state)
							end
							aw = aw or 400
							item_aug_w = item_aug_w + math.max(0, aw)
							if rar >= 5 or is_top or sk_kind == "extra_charge" or sk_kind == "support_all" then
								item_god = item_god + 1
								out.god_count = out.god_count + 1
							elseif rar <= 2 and not is_main and aw < 550 then
								item_weak = item_weak + 1
								out.weak_count = out.weak_count + 1
							end
						end
					end
				end

				out.empty_eq = out.empty_eq + emp
				out.filled_eq = out.filled_eq + fil

				-- Ditto chooses a random affix on the item. More filler
				-- must not win solely because the sum is higher.
				local copy_value=fil>0 and item_aug_w/fil or 0
				if not unresolved and copy_value > out.best_dup_score then
					out.best_dup_score = copy_value
					out.best_dup_item = iname
				end
				-- Best item for AugmentSmith Fill: permanent core item with most empty sockets!
				if emp > 0 then
					local fill_sc = emp * 1800 + keep * 0.45
					if fill_sc > out.best_fill_score then
						out.best_fill_score = fill_sc
						out.best_fill_item = iname
					end
				end
				-- Best item for AugmentTuner Reroll: has curse OR weak low-tier augments AND ZERO god augments!
				if not unresolved and (item_curse or item_weak >= 1) and item_god == 0 and fil > 0 then
					local tune_sc = (item_curse and 5000 or 0) + item_weak * 900 - item_aug_w * 0.25
					if tune_sc > out.best_tune_score then
						out.best_tune_score = tune_sc
						out.best_tune_item = iname
					end
				end
				-- Best active item for Doozy +1 Item Charge
				if emp > 0 and (active_host(iname,item,ctx.item_data) or sabre_space(iname,cell,cell_affs)>0) then
					local acs = charge_priority(iname,charged)
					if acs > out.best_active_score then
						out.best_active_score = acs
						out.best_active_item = iname
					end
				end
				-- Best loaded item for Doozy Universal Amplifier
				if ns >= 2 and emp > 0 and item_aug_w > out.best_amp_item_worth then
					out.best_amp_item_worth = item_aug_w
					out.best_amp_item_sockets = ns
				end
			end
		end
	end
	return out
end

-- Pick best option key from dc-build-brain `v.dialogs[npc_kind]` when sample size is reliable (>= 20 picks).
local function best_dialog_stat(v, npc_kind, allowed_keys)
	local opts = v and v.dialogs and v.dialogs[npc_kind]
	if not opts then return nil end
	local best_k, best_sc = nil, -math.huge
	local base_wr = (v.data and v.data.wr) or 0.5
	for _, k in ipairs(allowed_keys) do
		local o = opts[k]
		if o and (o.picked or 0) >= 20 and type(o.wr) == "number" then
			local adj_wr = base_wr + (o.wr - base_wr) * (o.picked / (o.picked + 25))
			if adj_wr > best_sc then
				best_sc = adj_wr
				best_k = k
			end
		end
	end
	return best_k
end

-- Intelligent decision for Event NPCs (returns preferred option_key, optional preferred item_name, optional safe_dismiss bool)
function M.npc_decision(short_npc, hero, hkey, diff, is_caster, board, v)
	local hk = (hkey or ""):lower()
	local ranged = hero and NPC.IsRanged(hero) or false

	if short_npc == "doozy" then
		-- +1 Item Charge is S+++ when we own a top active item (BKB/Satanic/Refresher/Dagon/Bloodthorn/Shiva/Pipe/Crimson)
		-- and don't already have a heavily-loaded 3-socket augment stack waiting for Universal Amplifier.
		local loaded_stack = board and board.best_amp_item_sockets >= 3 and board.best_amp_item_worth >= 2200
		if board and board.best_active_score >= 82 and (not loaded_stack or board.best_active_item=="item_echo_sabre") then
			return "doozy_item_extra_charge", nil, false
		end
		local stat_k = best_dialog_stat(v, "Doozy", {"item_extra_charge", "universal_amplifier"})
		if stat_k == "item_extra_charge" and board and board.best_active_score >= 70 then
			return "doozy_item_extra_charge", nil, false
		end
		return "doozy_universal_amplifier", nil, false
	end

	if short_npc == "ditto" then
		return "ditto_duplicate", board and board.best_dup_item or nil, false
	end

	if short_npc == "augment_smith" then
		return "augment_smith_fill", board and board.best_fill_item or nil, false
	end

	if short_npc == "augment_tuner" then
		-- NEVER reroll away god-tier augments! Only tune when there's a cursed or weak item to fix.
		if board and board.best_tune_item then
			return "augment_tuner_reroll", board.best_tune_item, false
		end
		if board and (board.has_curse or (board.weak_count >= 2 and board.god_count == 0)) then
			return "augment_tuner_reroll", nil, false
		end
		return nil, nil, true -- safe dismiss!
	end

	if short_npc == "scroll_dealer" then
		if board and board.has_curse then
			return "scroll_dealer_cleanse", nil, false
		end
		return "scroll_dealer_random_affix", nil, false
	end

	if short_npc == "tonko" then
		local stat_k = best_dialog_stat(v, "Tonko", {"aoe_bonus", "cooldown_reduction", "gold"})
		if stat_k then return "tonko_" .. stat_k, nil, false end
		if TONKO_AOE_HEROES[hk] then return "tonko_aoe_bonus", nil, false end
		if TONKO_CDR_HEROES[hk] then return "tonko_cooldown_reduction", nil, false end
		if is_caster then return "tonko_aoe_bonus", nil, false end
		return "tonko_gold", nil, false
	end

	if short_npc == "zappy" then
		local stat_k = best_dialog_stat(v, "Zappy", {"spell_amp", "magic_resistance", "gold"})
		if stat_k and (diff < 4 or stat_k ~= "gold") then return "zappy_" .. stat_k, nil, false end
		if ZAPPY_SPELL_HEROES[hk] then return "zappy_spell_amp", nil, false end
		if diff >= 3 or not is_caster then return "zappy_magic_resistance", nil, false end
		return "zappy_spell_amp", nil, false
	end

	if short_npc == "tubby" then
		if ranged then return "tubby_gold", nil, false end
		if TUBBY_TANK_HEROES[hk] then return "tubby_grow", nil, false end
		local stat_k = best_dialog_stat(v, "Tubby", {"grow", "gold"})
		if stat_k then return "tubby_" .. stat_k, nil, false end
		return "tubby_gold", nil, false
	end

	if short_npc == "bashy" then
		-- Never take Glass Cannon (+10% incoming damage) on Diff 3+
		return "bashy_gold", nil, false
	end

	if short_npc == "splashy" then
		return "splashy_gold", nil, false
	end

	return nil, nil, false
end

return M
end
