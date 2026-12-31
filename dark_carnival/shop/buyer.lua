return function(scope)
local Config = scope.Config
local use, PAGES, ITEM_BY_TITLE, upper = scope.use, scope.PAGES, scope.ITEM_BY_TITLE, scope.upper
local ITEM_IDS, B, shop, shop_open = scope.ITEM_IDS, scope.B, scope.shop, scope.shop_open
local ITEM_DATA, hero_profile, read_grid, ACH = scope.ITEM_DATA, scope.hero_profile, scope.read_grid, scope.ACH
local ui, find, grid_open, sockets = scope.ui, scope.find, scope.grid_open, scope.sockets
local inventory_state, augment_worth, hero_key, socket_advice = scope.inventory_state, scope.augment_worth, scope.hero_key, scope.socket_advice
local HERO_PLAN, routines, gold = scope.HERO_PLAN, scope.routines, scope.gold
local read_shop, TOOL_GOLD = scope.read_shop, scope.TOOL_GOLD

--#region Self-play buying
-- one purchase per step; one that doesn't move the gold gets one retry another way, then is skipped
local net = use("assets.dc_net")

local buyer = {next = 0, gold = nil, key = nil, misses = 0, way = 1, done = false, visit = nil, skip = {}, bought_at = {}}

-- Hosts returning no value still require a later receipt. An explicit
-- refusal is never an accepted click, even when pcall itself succeeded.
local function click(script,panel)
	local ok,result=pcall(Engine.RunScript,script,panel)
	return ok and result~=false
end

local function selfplay_on()
	local w = PAGES.find(PAGES.autoplay, "Self-Play", "Enable")
	return w ~= nil and w:Get()
end

-- the augment riding on a part row, as the shop event wants it: id and level, or -1 for none
local function row_affix(part, way)
	local aug = part.augments and part.augments[1]
	if not aug or way > 1 then return -1, 0 end
	local name = aug.title and ITEM_BY_TITLE[upper(aug.title)]
	local id = name and ITEM_IDS[name]
	if not id then return -1, 0 end
	local lvl = (aug.rarity and aug.rarity > 0) and math.floor(aug.rarity) or 1
	return id, lvl
end

-- A stale Panorama context may resolve to the shop root or a reroll
-- child. Never search either for a fallback purchase button.
local buy_context = [[
try {
  var root = $.GetContextPanel();
  for (var owner = root; owner; owner = owner.GetParent ? owner.GetParent() : null) {
    if (owner.id === 'RerollItem') { root = null; break; }
  }
  if (root && root.IsValid && root.IsValid()
      && !(root.FindChildTraverse && root.FindChildTraverse('RerollItem'))) {
]]
B.BUY_ROW_JS = buy_context .. [[
    var target = null;
    var walk = function(p, depth) {
      if (!p || depth > 5 || target) return;
      if (p.visible === false) return;
      var pt = p.paneltype || '';
      var pid = (p.id || '').toLowerCase();
      if (p !== root && (pt === 'Button' || pt === 'TextButton' || pid.indexOf('buy') !== -1 || pid.indexOf('purchase') !== -1 || pid.indexOf('button') !== -1)) {
        if (p.enabled !== false && (!p.BHasClass || !p.BHasClass('Disabled'))) {
          target = p;
          return;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) walk(p.GetChild(i), depth + 1);
    };
    walk(root, 0);
    $.DispatchEvent('Activated', target || root, 'mouse');
  }
} catch (e) {}
]]

-- a bought scroll's augment is whichever index wasn't there before
-- Stores lowercased affix name as value (truthy for all set checks) so callers don't re-scan Abilities.GetAll().
-- A scroll in the local backpack may arrive before the global ability list.
-- Keep the actual handles to detect recycled entity indices on later scans.
function B.scroll_inventory()
	local hero=Heroes.GetLocal()
	local loose,hosts={},{}
	if hero then
		for slot=0,8 do
			local it=NPC.GetItemByIndex(hero,slot)
			if it then
				local name=Ability.GetName(it) or ""
				if name:find("^item_dark_carnival_affix_") then loose[Entity.GetIndex(it)]=it
				else hosts[it]=true end
			end
		end
	end
	return loose,hosts
end

function B.scroll_host(p)
	local id=p.affix or p.id
	if not id or not p.scroll or not Entity.GetOwner then return end
	local ok,host=pcall(function()
		if not Entities.Contains(p.scroll) or Entity.GetIndex(p.scroll)~=id then return end
		if p.name and Ability.GetName(p.scroll):lower()~=p.name then return end
		local item=Entity.GetOwner(p.scroll)
		if not item or not Entities.Contains(item) then return end
		-- An upgrade (or manual placement) can change the host before the
		-- socket manager catches up. Reject foreign items and stale owners.
		local loose,hosts=B.scroll_inventory()
		if not loose[id] and hosts[item] then return item end
	end)
	if not ok or not host then return end
	return host==p.host and Entity.GetIndex(host)==(p.item_idx or p.item),host
end

-- Shared by loose, shop and final placements. A redirected scroll does
-- not occupy the requested socket. An obsolete destination is not a miss.
function B.socket_result(p,actual,slotted)
	local id=p.affix or p.id
	if id then
		local live=p.scroll and Entity.Get and Entity.Get(id)
		if p.scroll and ((live and live~=p.scroll)
			or (B.scroll_handles and B.scroll_handles[id] and B.scroll_handles[id]~=p.scroll)) then
			return "recycled"
		end
		if actual==id then return "landed" end
		if slotted[id] then return "elsewhere" end
		local same,host=B.scroll_host(p)
		if host then
			B.attached_scrolls=B.attached_scrolls or {}
			B.attached_scrolls[id]=true
			if same and not actual then return "landed" end
			return "elsewhere"
		end
		if not actual and p.receipt==id then return "landed" end
	end
	if p.host and not Entities.Contains(p.host) then return "lost" end
end

function B.retire_socket(p,result)
	local id=p.affix or p.id
	B.trace_socket("destination-"..result,id,p.item_idx or p.item)
	if result=="lost" and id then
		B.deferred_loose=B.deferred_loose or {}
		B.deferred_loose[id]=true
	end
	B.sockets_full_sig,B._emp_sock_sig,B._npc_board_c,B._run_vec_c=nil,nil,nil,nil
	B.loose_next=0
end

local function affix_set()
	local set,owners,handles={},{},{}
	local loose,hosts=B.scroll_inventory()
	local player=Players and Players.GetLocal and Players.GetLocal()
	local me=player and Player and Player.GetPlayerID and Player.GetPlayerID(player)
	for _,ab in ipairs(Abilities.GetAll()) do
		local name=Ability.GetName(ab) or ""
		if name:find("^item_dark_carnival_affix_") then
			local id=Entity.GetIndex(ab)
			if type(me)=="number" and me>=0 and me<64 and Item and Item.GetPlayerOwnerID then
				local ok,pid=pcall(Item.GetPlayerOwnerID,ab)
				if ok and type(pid)=="number" and pid>=0 and pid<64 then owners[id]=pid==me end
			end
			if owners[id]~=false then set[id],handles[id]=name:lower(),ab end
		end
	end
	for id,it in pairs(loose) do
		set[id],handles[id],owners[id]=Ability.GetName(it):lower(),it,true
	end
	for id,it in pairs(handles) do
		local old=B.scroll_handles and B.scroll_handles[id]
		local attached=false
		if Entity.GetOwner then
			local ok,owner=pcall(Entity.GetOwner,it)
			attached=ok and owner and hosts[owner]
		end
		if (old and old~=it) or (loose[id] and B.attached_scrolls and B.attached_scrolls[id]) then
			for _,key in ipairs({"slotted_affixes","bad_affixes","bad_affix_fails","perm_bad_affixes","retry_socket","seen_affixes","deferred_loose","attached_scrolls"}) do
				if B[key] then B[key][id]=nil end
			end
		end
		if attached and not loose[id] then
			B.slotted_affixes=B.slotted_affixes or {}
			B.attached_scrolls=B.attached_scrolls or {}
			B.slotted_affixes[id],B.attached_scrolls[id]=true,true
		end
	end
	B.scroll_handles=handles
	return set,owners,loose
end

local function reward_source(nm)
	local key=nm:gsub("^item_dark_carnival_affix_","")
	if key=="support_all" or key=="item_extra_charge" then return "doozy" end
	if key=="event_npc_tiny_grow" then return "tubby" end
	return key:match("^event_npc_(%a+)_")
end

-- Capture only at the local option click. A teammate opening a dialog is
-- not evidence that the next globally spawned augment belongs to us.
local reward_npcs={doozy=true,zappy=true,tubby=true,tonko=true,splashy=true,tiny=true}
function B.begin_reward(npc)
	local key=npc:match("event_npc_(%a+)$")
	if not reward_npcs[key] then return end
	if key=="tiny" then key="tubby" end
	local t=os.clock()
	B.reward_watch=B.reward_watch or {}
	B.reward_watch[key]={before=affix_set(),at=t,seen={}}
	B.loose_next,B.loose_idle_scan=t+0.12,0
end
use("assets.dc_shared").before_reward=B.begin_reward

function B.track_rewards(cur,owners,t)
	local own,uncertain={},{}
	for key,r in pairs(B.reward_watch or {}) do
		if t<r.at or t-r.at>90 then
			B.reward_watch[key]=nil
		elseif t-r.at<=6 then
			for id,nm in pairs(cur) do
				if r.before[id]~=nm and reward_source(nm)==key and r.seen[nm]~=false and r.seen[nm]~=id then
					if r.seen[nm] then r.seen[nm]=false else r.seen[nm]=id end
					B.trace_socket("reward-"..key,id,r.seen[nm] and "new" or "ambiguous")
					B.hud_loose_sig,B.hud_loose_next,B.sockets_full_sig=nil,0,nil
				end
			end
			B.loose_next=math.min(B.loose_next or t+0.3,t+0.3)
		end
	end
	for id,nm in pairs(cur) do
		local key=reward_source(nm)
		local r=B.reward_watch and B.reward_watch[key]
		if owners[id] or (r and r.seen[nm]==id) then own[id]=true
		elseif key=="zappy" or (r and r.seen[nm]==false) then uncertain[id]=true end
	end
	return own,uncertain
end

function B.inv_signature(equipped_only)
	local hero = Heroes.GetLocal()
	if not hero then return "" end
	local parts = {}
	for slot = 0, equipped_only and 5 or 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		parts[#parts + 1] = it and (slot .. ":" .. Entity.GetIndex(it) .. ":" .. (Ability.GetName(it) or "")) or ""
	end
	return table.concat(parts, "|")
end

function B.count_owned(item_name)
	if shop.read_counts then return shop.read_counts[item_name] or 0 end
	local hero = Heroes.GetLocal()
	if not (hero and item_name) then return 0 end
	local n = 0
	for slot = 0, 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		if it and Ability.GetName(it) == item_name then n = n + 1 end
	end
	return n
end

function B.part_panel_valid(part)
	if not (part and part.panel) then return false end
	local ok_v, val = pcall(part.panel.IsValid, part.panel)
	return ok_v and val == true
end

function B.all_parts_buyable(offer)
	if not (offer and offer.parts and #offer.parts > 0 and offer.slot ~= nil) then
		return false, "нет списка частей"
	end
	local missing = 0
	for _, part in ipairs(offer.parts) do
		if not part.owned then
			missing = missing + 1
			local has_id = part.item ~= nil and ITEM_IDS[part.item] ~= nil
			local has_panel = B.part_panel_valid(part)
			if not has_id and not has_panel then
				if not part.item then
					return false, "не распознана часть #" .. tostring(part.index)
				end
				return false, "нет ITEM_ID для " .. tostring(part.item)
			end
			if part.index == nil then
				return false, "нет индекса части " .. tostring(part.item or "?")
			end
		end
	end
	if missing == 0 then return false, "все части уже есть" end
	return true, nil
end

function B.slots_can_fit(offer)
	local hero = Heroes.GetLocal()
	if not hero then return false, 0 end
	local main_free, bp_free, counts_now = 0, 0, {}
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(hero, slot)
		if not it then main_free = main_free + 1
		else local nm = Ability.GetName(it); if nm then counts_now[nm] = (counts_now[nm] or 0) + 1 end end
	end
	for slot = 6, 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		if not it then bp_free = bp_free + 1
		else local nm = Ability.GetName(it); if nm then counts_now[nm] = (counts_now[nm] or 0) + 1 end end
	end
	local total_free = main_free + bp_free
	local non_recipe_missing, owned_parts, has_recipe_missing = 0, 0, false
	for _, part in ipairs(offer.parts or {}) do
		if part.owned then
			owned_parts = owned_parts + 1
		elseif part.recipe then
			has_recipe_missing = true
		else
			non_recipe_missing = non_recipe_missing + 1
		end
	end
	if non_recipe_missing == 0 then return true, total_free end
	-- Single final piece of an owned upgrade combines directly into the existing slot
	if non_recipe_missing == 1 and owned_parts > 0 then return true, total_free end
	-- Single item that immediately auto-combines with an already-owned sibling (e.g. Veil + Soul Booster -> Bloodstone)
	if non_recipe_missing == 1 and offer.item then
		local _, auto_comb = B.pair_upgrade_info(offer.item, counts_now, nil)
		if auto_comb then return true, total_free end
	end
	-- Without a separate recipe, buying the last component auto-combines all parts immediately (needs 1 fewer free slot!)
	local need_free = (not has_recipe_missing and non_recipe_missing >= 2) and (non_recipe_missing - 1) or non_recipe_missing
	return total_free >= need_free, total_free
end

function B.part_priority(part)
	local sc = part.price or 0
	for _, aug in ipairs(part.augments or {}) do
		if aug.fit == "great" then sc = sc + 5000
		elseif aug.fit == "good" then sc = sc + 1800
		elseif (aug.rarity or 1) < 0 then sc = sc - 2500 end
	end
	if part.price and part.old and part.price < part.old then sc = sc + 900 end
	return sc
end

-- Non-recipe parts first (great augment -> discounted -> most expensive); recipe strictly last & never while disabled
function B.next_unowned_part(offer, skip_idx, max_price, ctx)
	if B.purchase_block(offer.item) then return nil end
	ctx=ctx or shop.strategy
	local plan=ctx and ctx.six
	local opening=plan and plan.flexible and plan.meta[offer.item] and plan.open
	local best, best_sc
	local any_non_recipe = false
	local bought_at = (buyer and buyer.bought_at) or nil
	for _, part in ipairs(offer.parts or {}) do
		local bought_recently = bought_at and part.item and bought_at[part.item] and (os.clock() - bought_at[part.item]) < 2.6
		if not part.owned and not part.recipe then any_non_recipe=true end
		if not bought_recently and not part.owned and part.index ~= nil then
			local can_buy = (part.item and ITEM_IDS[part.item]) or B.part_panel_valid(part)
			if not part.recipe then
				local p = part.price or 0
				if can_buy and part.index ~= skip_idx and not part.disabled and (not max_price or (p > 0 and p <= max_price)) then
					local sc = B.part_priority(part)
					if opening and opening[part.item] then sc=sc+500-75*opening[part.item] end
					if not best or sc > best_sc then best, best_sc = part, sc end
				end
			end
		end
	end
	if best then return best end
	-- Only allow buying the recipe once ALL non-recipe components are owned
	if any_non_recipe then return nil end
	for _, part in ipairs(offer.parts or {}) do
		if part.recipe and not part.owned and part.index ~= nil and part.index ~= skip_idx and not part.disabled then
			local can_buy = (part.item and ITEM_IDS[part.item]) or B.part_panel_valid(part)
			local p = part.price or 0
			if can_buy and (not max_price or (p > 0 and p <= max_price)) then
				return part
			end
		end
	end
	return nil
end

function B.find_offer(slot, item_name)
	for _, o in ipairs(shop.offers or {}) do
		if o.slot == slot and o.item == item_name then return o end
	end
	for _, o in ipairs(shop.offers or {}) do
		if o.item == item_name then return o end
	end
	return nil
end

-- Remember equipped instances before the boss takes them. Two identical
-- items can have different socket contents, so a name alone is not an ID.
-- Only the four chase boxes can steal. A lingering box, an ally's box
-- and a respawn box must not stall recovery for the whole summoning phase.
-- Several boxes can reach one hero in a staggered wave. A single
-- quiet scan between boxes is too short to restore even three slots.
-- Track only threats that targeted this hero, not every nearby summon.
local function box_clearance(t)
    local since=B.box_layout and B.box_layout.started or t
	local count=0
	for _,w in pairs(B.box_tracks) do
		if w.mine_at and w.mine_at>=since and t>=w.mine_at and t-w.mine_at<=0.62 then
			count=count+1
			if count>=2 then return 0.72 end
		end
	end
	return 0.27
end

local function box_near(hero,t,query,cycle)
	local h=Entity.GetAbsOrigin(hero)
	local team=Entity.GetTeamNum(hero)
	-- Allow enough lead for twelve acknowledgements. At longer range
	-- require a fast, nearly head-on approach and the same ally check.
	local extended=cycle or (query and B.swap_custom and ui.box_swap:Get() and ui.box_cycle:Get())
	local units=NPCs.InRadius(h,extended and 1450 or 1050,team,Enum.TeamType.TEAM_ENEMY)
	local tracks=query or B.box_tracks
	local eta,box,distance
	local near,threat=false,false
	for key,w in pairs(tracks) do
		if t-w.seen>4 then tracks[key]=nil end
	end
	for _,u in ipairs(units or {}) do
		if Entity.IsAlive(u) and not Entity.IsDormant(u) and NPC.GetUnitName(u)=="npc_dota_cogliacci_summon_box" then
			if NPC.HasModifier(u,"modifier_dark_carnival_cogliacci_respawn_box") then
				tracks[Entity.GetIndex(u)]=nil
				goto next_box
			end
			local p=Entity.GetAbsOrigin(u)
			local d=(p-h):Length2D()
			local key=Entity.GetIndex(u)
			local w=tracks[key]
			if not w or w.npc~=u then
				w={npc=u,start=t,x=p.x,y=p.y,d=d,at=t,speed=0,closing=0}
				tracks[key]=w
			end
			w.seen=t
			local dt=t-w.at
			if dt>=((query or cycle) and 0.035 or 0.075) then
				local dx,dy=p.x-w.x,p.y-w.y
				w.speed=math.sqrt(dx*dx+dy*dy)/dt
				w.closing=(dx*(h.x-p.x)+dy*(h.y-p.y))/math.max(1,d*dt)
				w.relative,w.d=(w.d-d)/dt,d
				w.x,w.y,w.at=p.x,p.y,t
			end
			if d<=125 then w.hit=w.hit or t end
			local chasing=w.closing>80 and w.closing>w.speed*0.68
			local live=(not w.hit or t-w.hit<=0.55) and t-w.start<3.6
				and (t-w.start<1.28 or w.speed>60) and (d<=215 or w.closing>=-60)
			-- Losing all six bonuses on a stationary prop is expensive. Start a
			-- rapid pass on an incoming track, or immediately at contact range.
			if d>1050 and (not extended or w.closing<w.speed*0.96 or (w.relative or 0)<d-100) then goto next_box end
			local incoming=cycle and not w.hit and (chasing or (d<=215 and not w.relative))
			if live and (query or incoming or not cycle and d<=math.min(1000,math.max(720,w.closing*0.65+160))) then
				local mine=true
				if d>215 or query or cycle then
					for _,ally in ipairs(Heroes.InRadius(p,d,team,Enum.TeamType.TEAM_FRIEND,true,true) or {}) do
						if ally~=hero and Entity.IsAlive(ally) and not NPC.IsIllusion(ally)
							and (Entity.GetAbsOrigin(ally)-p):Length2D()+40<d then mine=false; break end
					end
				end
				if query then
					if mine then threat=true end
					-- The target can move too. Direction is checked on the box
					-- itself so running toward a stationary prop never triggers Eul.
					local rate=w.relative or 0
					local close=d<=215 and not w.relative
					if mine and (close or chasing and rate>40) and (not w.hit or t-w.hit<=0.10) then
						local left=close and 0 or math.max(0,d-100)/rate
						if not eta or left<eta then eta,box,distance=left,u,d end
					end
				elseif mine and (d<=720 or chasing) then
					w.mine_at=t
					if not w.reported or t-w.reported>0.5 then
						Log.Write(string.format("[Build] %.2f угроза ящика #%d, дистанция %.0f, сближение %.0f, возраст %.2f с",t,key,d,w.closing,t-w.start))
					end
					w.reported=t
					threat=true
				elseif w.mine_at and t-w.mine_at<0.33 and d<=720 and w.closing>=-50 then
					-- Nearby teammates can alternate as the nearest hero on consecutive frames.
					-- Keep the existing shelter only while the same box is still approaching.
					if B.box_layout then threat=true end
				end
				if d<=520 then near=true end
			end
		end
		::next_box::
	end
	return near,threat,eta,box,distance
end

do
	local sh=use("assets.dc_shared")
	local samples={}
	local function final()
		return sh.run_stage=="combat_15_cogliacci" or sh.run_stage=="combat_16_cogliacci_transformed"
	end
	B.box_final=final
	function sh.box_eta(unit,t)
		if not final() or not unit or not Entity.IsAlive(unit) then return end
		local id=Entity.GetIndex(unit)
		local s=samples[id]
		if not s or s.unit~=unit or s.stage~=sh.run_stage or t<s.t then
			s={unit=unit,tracks={},stage=sh.run_stage}
			samples[id]=s
		elseif t-s.t<0.03 then return s.eta,s.box,s.d,s.threat end
		local _,threat,eta,box,d=box_near(unit,t,s.tracks)
		s.t,s.eta,s.box,s.d,s.threat=t,eta,box,d,threat
		return eta,box,d,threat
	end
	local function ready(hero,t)
		if NPC.IsStunned(hero) or NPC.IsChannellingAbility(hero)
			or NPC.HasModifier(hero,"modifier_dark_carnival_mystery_box_in_box") then return end
		local ms=Enum.ModifierState
		if (ms.MODIFIER_STATE_MUTED and NPC.HasState(hero,ms.MODIFIER_STATE_MUTED))
			or (ms.MODIFIER_STATE_HEXED and NPC.HasState(hero,ms.MODIFIER_STATE_HEXED))
			or (ms.MODIFIER_STATE_INVULNERABLE and NPC.HasState(hero,ms.MODIFIER_STATE_INVULNERABLE))
			or (ms.MODIFIER_STATE_COMMAND_RESTRICTED and NPC.HasState(hero,ms.MODIFIER_STATE_COMMAND_RESTRICTED))
			or (ms.MODIFIER_STATE_OUT_OF_GAME and NPC.HasState(hero,ms.MODIFIER_STATE_OUT_OF_GAME)) then return end
		local wind,found
		for slot=0,5 do
			local item=NPC.GetItemByIndex(hero,slot)
			local name=item and Ability.GetName(item)
			if name=="item_cyclone" or name=="item_wind_waker" then
				found=true
				if Ability.IsActivated(item) and not Ability.IsHidden(item) and Ability.IsCastable(item,NPC.GetMana(hero)) then
					if name=="item_cyclone" then return item end
					wind=item
				end
			end
		end
		if not found then B.no_box_eul_until=t+0.18 end
		return wind
	end
	local function airborne(hero)
		if NPC.HasModifier(hero,"modifier_eul_cyclone") or NPC.HasModifier(hero,"modifier_wind_waker_cyclone") then return true end
		local ms=Enum.ModifierState
		if NPC.IsStunned(hero) or (ms.MODIFIER_STATE_INVULNERABLE and NPC.HasState(hero,ms.MODIFIER_STATE_INVULNERABLE)) then
			for _,mod in ipairs(NPC.GetModifiers(hero) or {}) do
				if (Modifier.GetName(mod) or ""):find("cyclone",1,true) then return true end
			end
		end
		return false
	end
	local function lead()
		local lag=0
		if NetChannel and NetChannel.GetAvgLatency then
			for i=0,1 do
				local ok,n=pcall(NetChannel.GetAvgLatency,i)
				if ok and type(n)=="number" and n>0 then lag=lag+n end
			end
		end
		-- Leave time for the 150 ms cast receipt and the first fallback move.
		return 0.43+math.min(lag,0.22)
	end
	local function release()
		B.box_eul_hold=nil
		B.hold_box_native(false)
	end
	local function failed(t)
		B.box_eul_failed,B.box_eul_pending=t+0.9,nil
		B.swap_next,B._upd_next=0,0
		release()
	end
	function B.clear_box_eul()
		samples={}
		if B.box_eul_pending and sh.cyclone_until==B.box_eul_pending then sh.cyclone_until=nil end
		B.box_eul_pending,B.box_eul_failed,B.box_eul_hero,B.box_eul_at,B.no_box_eul_until=nil,nil,nil,nil,nil
		release()
	end
	function sh.box_self_save(hero,t)
		if final() and hero and hero==B.box_eul_hero and t>=B.box_eul_at and t<(B.no_box_eul_until or 0)
			and not B.box_eul_hold and not airborne(hero) then return false end
		if not final() or sh.in_airlock or not hero or not Entity.IsAlive(hero) or not ui.box_eul:Get()
			or not sh.box_items_allowed or not sh.box_items_allowed(t) then
			if B.box_eul_hero or B.box_eul_hold then B.clear_box_eul() end
			return false
		end
		if hero~=B.box_eul_hero or t<(B.box_eul_at or -1) then B.clear_box_eul() end
		B.box_eul_hero,B.box_eul_at=hero,t
		-- A successful API call or cooldown alone does not prove a self-lift.
		local lifted=airborne(hero)
		if lifted then
			if B.box_eul_pending then Log.Write("[Build] Ящик · подтверждён циклон на себе") end
			B.box_eul_pending,B.box_eul_failed=nil,nil
		elseif B.box_eul_pending and t>=B.box_eul_pending then
			Log.Write("[Build] Ящик · циклон не подтверждён, возвращаем выбранный свапер")
			failed(t)
			return false
		end
		if lifted or B.box_eul_pending then
			B.box_eul_hold=true
			B.hold_box_native(true)
			return true
		end
		if t<(B.box_eul_failed or 0) or t<(sh.cyclone_until or 0) or t<(sh.ally_cyclone_until or 0)
			or B.pending_swap or B.box_layout then release();return false end
		local item=ready(hero,t)
		if not item then release();return false end
		local eta,box,d,threat=sh.box_eta(hero,t)
		if not threat then release();return false end
		-- Reserve only the shuffle. Movement and the dodger remain available.
		B.box_eul_hold=true
		B.hold_box_native(true)
		if B.swap_native or not eta or eta>lead() then return false end
		local ok,result=pcall(Ability.CastTarget,item,hero,false,false,true,"dc_selfplay")
		if not ok or result==false then failed(t);return false end
		B.box_eul_pending=t+0.15
		sh.cyclone_until=B.box_eul_pending
		Log.Write(string.format("[Build] %.2f ящик #%d · %s на себя · дистанция %.0f · до контакта %.2f с",
			t,Entity.GetIndex(box),Ability.GetName(item),d,eta))
		return true
	end
	B.box_self_save=sh.box_self_save
	-- The combat controller may stop ticking while the hero is dead, under
	-- manual control, or outside the encounter. Never strand a paused widget.
	function B.check_box_hold(hero,t)
		if not B.box_eul_hero then return end
		if not final() or hero~=B.box_eul_hero or not Entity.IsAlive(hero) or sh.in_airlock or t<B.box_eul_at
			or B.box_eul_hold and (not ui.box_eul:Get() or not sh.box_items_allowed or not sh.box_items_allowed(t)) then
			B.clear_box_eul()
		elseif B.box_eul_pending and t>=B.box_eul_pending or t-B.box_eul_at>0.3 then
			if B.box_eul_hold and airborne(hero) then
				B.box_eul_at,B.box_eul_pending=t,nil
			elseif B.box_eul_pending then failed(t)
			else B.clear_box_eul() end
		end
	end
end

local function retry_swap(ps,t)
	local n=math.min(4,ps.failures+1)
	B.swap_retry[ps.idx]={failures=n,after=t+0.25*2^(n-1),src=ps.src,
		stash_block=ps.src>=9 and n>=2 and (use("assets.dc_shared").run_stage or "backstage") or nil}
	local layout=B.box_layout
	if layout and not ps.restore and ps.src<6 and ps.dst>=6 then
		layout.failed=(layout.failed or 0)+1
		layout.rejected=ps.dst
		if layout.failed<=2 then
			Log.Write(string.format("[Build] Ящик · %.2f нет подтверждения %s %d → Р%d за %.2f с",t,ps.bp_name,ps.src+1,ps.dst-5,t-ps.sent))
		end
		-- Back off across different items too. No delay for returning equipment.
		if layout.failed>=2 then layout.defer=t+math.min(0.7,0.17*(layout.failed-1)) end
	end
	B._swap_skip_sig=nil
end

local function send_swap(hero,best_bp,worst_main,t)
	local item_idx=Entity.GetIndex(best_bp.item)
	local hero_idx=Entity.GetIndex(hero)
	local retry=B.swap_retry[item_idx]
	if retry and t<retry.after then return end
	local current=NPC.GetItemByIndex(hero,worst_main.slot)
	if NPC.GetItemByIndex(hero,best_bp.slot)~=best_bp.item or current~=worst_main.item then return end
	local ps={src=best_bp.slot,dst=worst_main.slot,idx=item_idx,bp_name=best_bp.name,old_name=worst_main.name,
		failures=retry and retry.failures or 0,sent=t}
	local hud=Panorama.GetPanelByName("DotaHud",false)
	if not (hud and hud:IsValid()) then return end
	local js=string.format(
		"try{var ot=(typeof dotaunitorder_t!=='undefined'&&dotaunitorder_t.DOTA_UNIT_ORDER_MOVE_ITEM)||19;var oi=(typeof PlayerOrderIssuer_t!=='undefined'&&PlayerOrderIssuer_t.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY)||3;if(typeof Game!=='undefined'&&Game.PrepareUnitOrders){Game.PrepareUnitOrders({OrderType:ot,TargetIndex:%d,AbilityIndex:%d,UnitIndex:%d,OrderIssuer:oi,Queue:false,ShowEffects:false});}}catch(e){}",
		math.floor(ps.dst),math.floor(item_idx),math.floor(hero_idx)
	)
	local ok,result=pcall(Engine.RunScript,js,hud)
	if ok and result~=false then
		B.pending_swap=ps
		-- Poll fast swaps on the next frame, never send a second order
		-- before the server reports the previous destination.
		B.swap_next=t+(B.box_layout and B.box_layout.cycle and 0.005 or 0.045)
	else retry_swap(ps,t) end
end

-- Protect only free backpack slots. Never displace equipped items on return.
function B.keep_for_fight(hero,name)
	if name=="item_ultimate_scepter" or name=="item_ultimate_scepter_2" then
		local key=(NPC.GetUnitName(hero) or ""):gsub("_dc$","")
		return key=="npc_dota_hero_crystal_maiden" or key=="npc_dota_hero_largo"
	end
	return false
end

function B.swap_substitute(hero,name,item)
	return name and B.swap_rule(name)==4 and B.is_cap_item(name,item) and not B.keep_for_fight(hero,name)
end

-- Both the menu preview and the command use the same order. Equal
-- prices retain the actual slot order, even after a manual rearrangement.
-- Cache by active slot only. The preview and the actual move use the
-- same result without retaining past items or game objects.
local hp_slots={}
local hp_keys={"bonus_health","bonus_hp","bonus_strength","bonus_all_stats","bonus_str","strength","bonus_health_pct"}
local health_gear={item_octarine_core=true,item_bloodstone=true,item_heart=true,item_dc_trident=true,
	item_ultimate_scepter=true,item_skadi=true,item_satanic=true,item_black_king_bar=true,
	item_hydras_breath=true,item_power_treads=true}
-- Socket contents can change without changing an item's name or level.
-- One manager snapshot per interval, shared by preview and order selection.
local function hp_affix(idx)
	local hero,t=Heroes.GetLocal(),os.clock()
	local cache=B._hp_affixes
	local ttl=(B.swap_observation or B.box_layout) and 1.5 or 10
	if not cache or cache.hero~=hero or cache.changed~=B.socket_changed_at or t<cache.at or t-cache.at>=ttl then
		cache={hero=hero,changed=B.socket_changed_at,at=t}
		B._hp_affixes=cache
		local gm=B.game_mode()
		if gm then
			local by=(B.AUG or use("assets.dc_augments")).read_affix_manager(gm)
			for item,sockets in pairs(by) do
				for _,raw in pairs(sockets) do
					if raw=="item_dark_carnival_affix_event_npc_tiny_grow"
						or raw:match("^item_dark_carnival_affix_event_npc_splashy_plunge_str_")
						or raw:match("^item_dark_carnival_affix_event_npc_splashy_splash_str_") then
						cache[item]=true
						break
					end
				end
			end
		end
	end
	return cache[idx]==true
end
function B.swap_hp_bonus(slot,item,name)
	if health_gear[name] then return true end
	local stats=ITEM_DATA[name] and ITEM_DATA[name].s
	if stats and ((stats.str or 0)>0 or (stats.hp or 0)>0 or (stats.all or 0)>0) then return true end
	local idx=Entity.GetIndex(item)
	local entry=hp_slots[slot]
	local level=math.max(0,(Ability.GetLevel(item) or 1)-1)
	if entry and entry.id==idx and entry.name==name and entry.level==level then return entry.hp or hp_affix(idx) end
	local hp=false
	for _,key in ipairs(hp_keys) do
		local ok,v=pcall(Ability.GetLevelSpecialValueFor,item,key,level)
		if ok and type(v)=="number" and v>0 then hp=true;break end
	end
	hp_slots[slot]={id=idx,name=name,hp=hp,level=level}
	return hp or hp_affix(idx)
end

-- A controller setting is not proof of who issued an order. Observe actual
-- changes separately, including inventory managed outside this script.
function B.observe_swap(hero,stage,t)
	if not hero or (stage~="combat_15_cogliacci" and stage~="combat_16_cogliacci_transformed") then
		B.swap_observation=nil
		return
	end
	local mode=B.box_native_paused and "Umbrella/Eul" or B.swap_native and "Umbrella" or (B.swap_custom and ui.box_swap:Get() and "custom" or "off")
	local o=B.swap_observation
	if not o or o.hero~=hero or o.stage~=stage or t<o.at or mode~=o.mode then
		o={hero=hero,stage=stage,mode=mode}
		B.swap_observation=o
	elseif t-o.at<0.12 then return end
	o.at=t
	local hp=Entity.GetMaxHealth(hero) or 0
	-- The HP update can precede the inventory update by a few frames.
	if o.hp and hp<o.hp and (not o.drop_at or t-o.drop_at>0.6) then
		o.pre_drop,o.drop_at=o.hp,t
	end
	local changed,pack=false,false
	for i=0,8 do
		local item=NPC.GetItemByIndex(hero,i)
		local id=item and Entity.GetIndex(item)
		if id~=o[i] then
			changed=true
			if i>=6 then pack=true end
			o[i]=id
		end
	end
	if o.before and t>o.until_t then o.before=nil end
	if pack and o.hp and o.hp>0 then
		local recent=o.drop_at and t-o.drop_at<=0.6 and o.pre_drop or 0
		o.before,o.until_t=math.max(o.before or 0,o.hp,recent),t+9
	end
	if not o.hp or changed or math.abs(hp-o.logged)>=100 then
		local slots={}
		for i=0,8 do
			local item=NPC.GetItemByIndex(hero,i)
			slots[i+1]=item and Ability.GetName(item) or "-"
		end
		Log.Write(string.format("[Build] %.2f %s · режим %s · макс. HP %d · 1–6, Р1–3 [%s]",
			t,stage,mode.." · рюкзак "..(B.swap_custom and ui.auto_swap:Get() and "on" or "off"),hp,table.concat(slots,",")))
		o.logged=hp
	end
	o.hp=hp
end

function B.box_plan(hero,layout,t)
	local list={}
	local cycle=layout and layout.cycle or (not layout and ui.box_cycle:Get())
	local slots=cycle and 6 or math.min(3,math.max(1,ui.swap_limit:Get()))-(layout and layout.current or 0)
	if slots<=0 then return list end
	for i=0,5 do
		local item=NPC.GetItemByIndex(hero,i)
		if item then
			local name=Ability.GetName(item)
			local retry=layout and B.swap_retry[Entity.GetIndex(item)]
			local data=ITEM_DATA[name]
			local rule=B.swap_rule(name)
			local hold=not cycle and ((data and data.boots) or name:find("boots",1,true) or name:find("satanic",1,true)
				or name:find("armlet",1,true) or B.keep_for_fight(hero,name))
			local allowed=rule==2 or (rule==0 and not ui.swap_only:Get() and not hold
				and not (ui.swap_health:Get() and B.swap_hp_bonus(i,item,name)))
			local id=Entity.GetIndex(item)
			local recent=cycle and layout and B.box_cooldowns and B.box_cooldowns[id]
			if allowed and not (recent and recent.name==name and t<recent.until_t)
				and (not layout or (layout[i] and layout[i].idx==id))
				and B.is_cap_item(name,item) and (not retry or t>=retry.after) then
				local ok,cost=pcall(Item.GetCost,item)
				local price=B.item_cost(name,(ok and tonumber(cost)) or 0) or 0
				if rule==2 then price=price+100000 end
				list[#list+1]={slot=i,item=item,name=name,score=price}
			end
		end
	end
	table.sort(list,function(a,b)
		if a.score==b.score then return a.slot<b.slot end
		return a.score>b.score
	end)
	for i=#list,slots+1,-1 do list[i]=nil end
	return list
end

-- Accepted orders and server inventory snapshots are distinct. A delayed
-- update, rearrangement or manual swap can put an item in a different slot.
local function watch_pack(hero,layout,t)
	local count=0
	for slot=6,8 do
		local item=NPC.GetItemByIndex(hero,slot)
		if item then
			local id=Entity.GetIndex(item)
			local main=layout.main[id]
			if main and layout.owned[id]==Ability.GetName(item) then
				count=count+1
				if layout.cycle then layout.in_pack[id]=slot end
				local late=layout.late[id]
				if late then
					-- The game applied an order past the confirmation window.
					layout.late[id],B.swap_retry[id]=nil,nil
					layout.hidden=layout.hidden+1
					layout.failed,layout.rejected,layout.defer=nil,nil,nil
					Log.Write(string.format("[Build] Ящик · %.2f подтверждение %s через %.2f с",t,late.bp_name,t-late.sent))
				end
				if not layout.seen[id] then
					layout.seen[id]=true
				-- Retain only confirmed names and their original 1-based slots.
				layout.sheltered=layout.sheltered or {}
				layout.sheltered[main]=layout.owned[id]
					layout.seen_count=layout.seen_count+1
					if not layout.sent[id] or layout.sent[id]~=slot then
						Log.Write(string.format("[Build] Ящик · найден %s из %d в Р%d, ожидали %s",
							layout.owned[id],main,slot-5,layout.sent[id] and "Р"..(layout.sent[id]-5) or "без команды"))
					end
				end
			end
		end
	end
	-- Count a round trip only after observing this exact instance in both
	-- locations. The six seconds are a retry guard, not proof of immunity.
	if layout.cycle then
		for id in pairs(layout.in_pack) do
			local item=NPC.GetItemByIndex(hero,layout.main[id]-1)
			if item and Entity.GetIndex(item)==id and Ability.GetName(item)==layout.owned[id] then
				layout.in_pack[id]=nil
				layout.cycled=layout.cycled+1
				layout.cycle_time=t-layout.started
				B.box_cooldowns[id]={name=layout.owned[id],until_t=t+6}
			end
		end
	end
	layout.current=count
	layout.peak=math.max(count,layout.peak)
end

-- Return the currently borrowed slot immediately, even while the box is
-- approaching. A manual replacement is never displaced. Normal recovery
-- can still redirect the displaced item once the danger passes.
local function return_cycle(hero,layout,t)
	for id,slot in pairs(layout.in_pack) do
		local item=NPC.GetItemByIndex(hero,slot)
		local dst=layout.main[id]-1
		local occupant=NPC.GetItemByIndex(hero,dst)
		local substitute=layout[slot]
		if item and Entity.GetIndex(item)==id and Ability.GetName(item)==layout.owned[id]
			and (not occupant or (substitute and Entity.GetIndex(occupant)==substitute.idx
				and Ability.GetName(occupant)==substitute.name)) then
			send_swap(hero,{slot=slot,item=item,name=layout.owned[id]},
				{slot=dst,item=occupant,name=occupant and substitute.name or "<empty>"},t)
			if B.pending_swap then B.pending_swap.restore=true end
			return
		end
	end
end

local function shelter(hero,t)
	local layout=B.box_layout
	if layout.defer and t<layout.defer then return end
	-- Reserve the moving item and destination for one retry interval.
	-- A second MOVE_ITEM could otherwise displace the first one.
	if t<(layout.grace or 0) or layout.current>=ui.swap_limit:Get() then return end
	local dst,spare
	for i=6,8 do
		local item=NPC.GetItemByIndex(hero,i)
		if not item then
			if i~=layout.rejected then dst={slot=i,name="<empty>"}; break end
			spare={slot=i,name="<empty>"}
		end
		local name=item and Ability.GetName(item)
		if item and B.swap_substitute(hero,name,item)
			and (not layout.owned[Entity.GetIndex(item)]
				or (layout.cycle and layout[i] and layout[i].idx==Entity.GetIndex(item))) then
			-- Only an explicitly marked backpack item may be exposed to theft.
			local price=B.item_cost(name,0) or 0
			if not dst or price<dst.price then dst={slot=i,item=item,name=name,price=price} end
		end
	end
	if spare and (not dst or dst.item) then dst=spare end
	if not dst then
		if not layout.warned and layout.hidden==0 then
			layout.warned=true
			Log.Write("[Build] Ящик: нет свободных мест или разрешённой подмены в рюкзаке")
		end
		return
	end
	local best=B.box_plan(hero,layout,t)[1]
	if best then
		if dst.item then
			local idx=Entity.GetIndex(dst.item)
			layout.owned[idx]=dst.name
			layout[dst.slot]={idx=idx,name=dst.name}
		end
		send_swap(hero,best,dst,t)
		if B.pending_swap then
			layout.late[B.pending_swap.idx]=nil
			layout.sent[B.pending_swap.idx]=dst.slot
			layout.orders=layout.orders+1
		end
		if dst.item and not B.pending_swap then
			layout.owned[Entity.GetIndex(dst.item)],layout[dst.slot]=nil,nil
		end
	end
end

-- Keep the pre-wave layout even if the game drops a stolen item into
-- another free main slot. Only exchange two items from this snapshot.
local function recover_layout(hero,t)
	local layout=B.box_layout
	if not layout then return false end
	if t>layout.expires then
		B.swap_report={hero=hero,at=t,timeout=true,peak=layout.peak or 0,
			items=layout.sheltered,orders=layout.orders,confirmed=layout.hidden,resumes=layout.resumes,locked=layout.restore_lock}
		Log.Write(string.format("[Build] %.2f истекло время ожидания исходных предметов",t))
		B.box_layout=nil
		return false
	end
	local misplaced,missing=false,false
	-- Snapshot once. The same item can move between two polls, and a
	-- player may occupy its old slot with an item outside the snapshot.
	local at,by_id,spare={},{},nil
	for slot=0,8 do
		local item=NPC.GetItemByIndex(hero,slot)
		at[slot]=item
		if item then by_id[Entity.GetIndex(item)]=slot
		elseif slot<6 and not layout[slot] and spare==nil then spare=slot end
	end
	local choices={}
	for dst=0,8 do
		local original=layout[dst]
		if original then
			local cur=at[dst]
			if not cur or Entity.GetIndex(cur)~=original.idx or Ability.GetName(cur)~=original.name then
				local slot=by_id[original.idx]
				local src=slot and Ability.GetName(at[slot])==original.name and {slot=slot,item=at[slot],name=original.name}
				if not src then
					if dst<6 then missing=true end
				else
					misplaced=true
					local retry=B.swap_retry[original.idx]
					local other=cur and layout.owned[Entity.GetIndex(cur)]
					if (not retry or t>=retry.after) and (not cur or other==Ability.GetName(cur)) then
						local score=(dst<6 and 8 or 0)+(not cur and 4 or 0)+(src.slot>=6 and 2 or 0)
						if not choices.score or score>choices.score then
							choices={score=score,src=src,dst={slot=dst,item=cur,name=cur and other or "<empty>"}}
						end
					elseif dst<6 and src.slot>=6 and spare and not other and layout.seen[original.idx]
						and (not retry or t>=retry.after) and not choices.score then
						choices={score=0,src=src,dst={slot=spare,name="<empty>"},redirect=dst}
					end
				end
			end
		end
	end
	if choices.src then
		send_swap(hero,choices.src,choices.dst,t)
		if B.pending_swap then
			if choices.redirect then
				local old,new=choices.redirect,choices.dst.slot
				layout[new],layout[old]=layout[old],nil
				layout.main[B.pending_swap.idx]=new+1
				layout.redirected=true
				Log.Write(string.format("[Build] Слот %d занят вручную, возврат в свободный слот %d",old+1,new+1))
			end
			if not layout.return_at then
				layout.return_at=t
				Log.Write(string.format("[Build] %.2f начало возврата, без угрозы %.2f с%s",t,t-(layout.clear or t),layout.series and " (серия)" or ""))
			end
			B.pending_swap.restore=true
		end
		return true
	end
	if not misplaced and not missing then
		if t<(layout.grace or 0) and next(layout.late) then return true end
		if layout.hidden>0 or layout.seen_count>0 or layout.orders>0 then
			local hp=Entity.GetMaxHealth(hero)
			B.swap_report={hero=hero,at=t,peak=layout.peak,resumes=layout.resumes,
				cycled=layout.cycled,cycle_time=layout.cycle_time or 0,
				items=layout.sheltered,orders=layout.orders,confirmed=layout.hidden,elapsed=t-(layout.clear or t),redirected=layout.redirected,
				locked=math.min(layout.restore_lock or 0,t-(layout.clear or t))}
			if layout.peak==0 then
				Log.Write(string.format("[Build] %.2f ящик · ни один перенос не подтверждён, команд %d",t,layout.orders))
			else
				Log.Write(string.format("[Build] %.2f раскладка восстановлена, переносов в рюкзак %d, возврат %.2f с, максимум HP %d/%d",
					t,layout.hidden,t-(layout.clear or t),hp,layout.hp))
			end
			Log.Write(string.format("[Build] Ящик · команд %d, подтверждено %d, в рюкзаке замечено %d, одновременно %d, контроль %.2f с, всего %.2f с, блокировка возврата %.2f с, повторных угроз при возврате %d",
				layout.orders,layout.hidden,layout.seen_count,layout.peak,layout.locked,t-layout.started,B.swap_report.locked,layout.resumes or 0))
			if layout.cycle then
				Log.Write(string.format("[Build] Ящик · быстрый свап · вернул %d за %.2f с",layout.cycled,layout.cycle_time or 0))
			end
			if hp<layout.hp and layout.peak>0 then B.box_recovery={at=t,hp=layout.hp} end
		end
		B.box_layout=nil
	end
	return misplaced or missing
end

-- Sale discounts on unfinished recipes do not measure their equipped stats.
local function equip_score(name,item,prof,v,sockets)
	local ok,price=pcall(Item.GetCost,item)
	local cost=B.item_cost(name,ok and tonumber(price) or 0)
	local value=B.keep_score(name,prof,v,nil)
	if B.is_raw_component(name) or B.EARLY_JUNK[name] or B.SEMI_COMPONENTS[name] then
		value=math.max(value,cost)
	end
	return value+(sockets or 0)
end

function B.try_swap_backpack(drain_only)
	local enabled=not drain_only and B.swap_custom and selfplay_on()
	-- Changing modes must still settle the moves started by our controller.
	if not enabled and not (B.box_layout or B.pending_swap) then return end
	local playing=enabled and scope.routines.autoplay_state()
	local protect=playing and ui.box_swap:Get()
	local cycle=protect and ui.box_cycle:Get()
	local auto=playing and ui.auto_swap:Get()
	local hero=Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) or shop_open() then
		if B.box_layout then B.box_layout.paused=true end
		return
	end
	local t=GameRules.GetGameTime()
	if playing and not B.pending_swap and not B.box_layout then
		if B.box_self_save(hero,t) or B.box_eul_hold then return end
	end
	if hero~=B.swap_hero or t<(B.swap_last or -1) then
		B.swap_hero,B.swap_origin,B.swap_retry,B.box_layout=hero,{},{},nil
		B.pending_swap,B._swap_skip_sig,B.swap_next,B.box_until=nil,nil,0,nil
		B.box_tracks,B.box_recovery,B.swap_report,B.box_cooldowns={},nil,nil,{}
	end
	if t<B.swap_next then return end
	local check=B.box_recovery
	if check and not B.box_layout then
		local hp=Entity.GetMaxHealth(hero)
		if hp>=check.hp or t-check.at>=9 then
			Log.Write(string.format("[Build] %.2f через %.2f с после возврата максимум HP %d/%d",t,t-check.at,hp,check.hp))
			B.box_recovery=nil
		end
	end
	if not (protect or auto or B.pending_swap or B.box_layout or B.box_recovery) then return end
	local scanning=cycle and B.box_final()
	B.swap_last,B.swap_next=t,t+((B.pending_swap or B.box_layout or scanning) and 0.045 or 0.14)
	local free={}
	for slot=0,5 do
		local item=NPC.GetItemByIndex(hero,slot)
		if item then
			local idx=Entity.GetIndex(item)
			B.swap_origin[slot]={idx=idx,name=Ability.GetName(item),seen=t}
			local retry=B.swap_retry[idx]
			if retry and (retry.src~=slot or t>retry.after+5) then B.swap_retry[idx]=nil end
		else
			free[#free+1]=slot
		end
	end
	if B.box_layout then
		if B.box_layout.paused then
			B.box_layout.expires=math.max(B.box_layout.expires,t+3)
			B.box_layout.paused=nil
		end
		watch_pack(hero,B.box_layout,t)
	end
	local ps=B.pending_swap
	if ps then
		local cur=NPC.GetItemByIndex(hero,ps.dst)
		if cur and Entity.GetIndex(cur)==ps.idx and Ability.GetName(cur)==ps.bp_name then
			if ps.src and ps.src<6 and ps.dst<6 then
				Log.Write(string.format("[Build] Вернул %s из слота %d в %d",ps.bp_name,ps.src,ps.dst))
			elseif ps.dst>=6 and ps.src<6 and not ps.restore then
				if B.box_layout then
					B.box_layout.hidden=B.box_layout.hidden+1
					B.box_layout.failed,B.box_layout.rejected,B.box_layout.defer=nil,nil,nil
				end
				Log.Write(string.format("[Build] Убрал %s в рюкзак, слот %d",ps.bp_name,ps.dst))
			else
				Log.Write(string.format("[Build] Переложил %s из %s в слот %d вместо %s",ps.bp_name,ps.src>=9 and "тайника" or "рюкзака",ps.dst,ps.old_name))
			end
			B.swap_retry[ps.idx]=nil
		elseif t-ps.sent<(B.box_layout and 0.38 or 0.85) and (not cur or Ability.GetName(cur)==ps.old_name) then
			-- A missing first-frame receipt must not insert the background
			-- scan interval between each pair of inventory moves.
			if B.box_layout and B.box_layout.cycle then B.swap_next=t+0.005 end
			return
		else
			local layout=B.box_layout
			-- A delayed update may report a different backpack destination.
			local source=NPC.GetItemByIndex(hero,ps.src)
			if source and Entity.GetIndex(source)==ps.idx and Ability.GetName(source)==ps.bp_name then
				if layout and not ps.restore and ps.dst>=6 and ps.src<6 then
					layout.late[ps.idx]=ps
					layout.grace=t+0.24
				end
				retry_swap(ps,t)
			end
		end
		B.pending_swap=nil
		B._swap_skip_sig=nil
	end

-- Check backpack slots 6..8 BEFORE reading Panorama grid so empty backpacks cost 0ms!
	local bp_cands,restore,reserved,prefer={},nil,false,false
	local shared=use("assets.dc_shared")
	local backstage=auto and shared.in_airlock and not B.box_layout
	local spare_pack
	for slot=6,backstage and 14 or 8 do
		local it=NPC.GetItemByIndex(hero,slot)
		if it then
			local name,idx=Ability.GetName(it),Entity.GetIndex(it)
			local retry=B.swap_retry[idx]
			local consumable=name=="item_moon_shard" or name=="item_aghanims_shard" or name=="item_ultimate_scepter_roshan"
			local rule=B.swap_rule(name)
			if not consumable and B.is_cap_item(name,it) and rule~=1 and rule~=4 and (not ui.equip_only:Get() or rule==3) then
				local ready=not retry or (t>=retry.after and (not retry.stash_block or retry.stash_block~=(shared.run_stage or "backstage") or slot<9))
				local candidate={slot=slot,item=it,name=name,equip=rule==3}
				for _,dst in ipairs(free) do
					local old=B.swap_origin[dst]
					if old and old.idx==idx and old.name==name and t-old.seen<60 then
						reserved=true
						if ready and (not restore or old.seen>restore.seen) then restore={entry=candidate,dst=dst,seen=old.seen} end
					end
				end
				if ready and (slot<9 or #free>0 or spare_pack) then
					bp_cands[#bp_cands+1]=candidate
					prefer=prefer or candidate.equip
				end
			end
		elseif slot<9 then spare_pack=spare_pack or slot
		end
	end
	local blocked=NPC.IsStunned(hero) or NPC.IsChannellingAbility(hero)
	if blocked and not B.box_layout then return end
	local near,threat=false,false
	if protect or B.box_layout then near,threat=box_near(hero,t,nil,cycle) end
	if threat then
		local delay=box_clearance(t)
		-- Once a series starts, keep the same delay for the tail of the
		-- last box. Ignore a stale track from a previous layout.
		if B.box_layout and delay>0.27 then B.box_layout.series=true end
		if B.box_layout and B.box_layout.series then delay=0.72 end
		B.box_until=math.max(B.box_until or 0,t+delay)
	end
	if B.box_layout then
		local layout=B.box_layout
		-- A substitute may still be in the backpack on timeout. Keep the
		-- original pair until the same grace window as the delayed main item.
		if t>=(layout.grace or 0) then
			for idx,late in pairs(layout.late) do
				local old=layout[late.dst]
				local cur=old and NPC.GetItemByIndex(hero,late.dst)
				if cur and Entity.GetIndex(cur)==old.idx and Ability.GetName(cur)==old.name then
					layout.owned[old.idx],layout[late.dst]=nil,nil
				end
				layout.late[idx]=nil
			end
		end
		if threat then
			if layout.return_at then
				Log.Write(string.format("[Build] %.2f ящик при возврате через %.2f с, в рюкзаке %d",t,t-layout.return_at,layout.current))
				layout.return_at=nil
				layout.resumes=(layout.resumes or 0)+1
			end
			layout.restore_lock=0
		end
		if blocked then
			layout.locked_since=layout.locked_since or t
			if threat then
				layout.expires,layout.clear=t+15,nil
			else layout.clear=layout.clear or t end
			return
		end
		if layout.locked_since then
			layout.expires=math.max(layout.expires,t+3)
			if layout.clear and not threat then
				layout.restore_lock=(layout.restore_lock or 0)+t-math.max(layout.locked_since,layout.clear)
			end
			layout.locked=layout.locked+t-layout.locked_since
			layout.locked_since=nil
		end
	end
	-- A confirmed outbound move always gets its matching return, even
	-- after the threat disappears or the player stops automation.
	local active=B.box_layout
	if active and active.cycle and active.current>0 then
		if threat then active.expires,active.clear=t+15,nil end
		if t<=active.expires and (threat or t<(B.box_until or 0)) then
			return_cycle(hero,active,t)
			return
		end
	end
	-- A mode change cancels future shelter orders. Never expose the items
	-- already in our care until the theft window closes.
	if threat and not protect and B.box_layout then
		B.box_layout.expires,B.box_layout.clear=t+15,nil
		B.swap_next=t+0.045
		return
	end
	if threat then
		if not B.box_layout then
			-- A second box can arrive before the first set of item bonuses reactivates.
			local baseline=Entity.GetMaxHealth(hero)
			if check and check==B.box_recovery and t>=check.at and t-check.at<9 then
				baseline=math.max(baseline,check.hp)
			end
			local layout={owned={},guard_last=not reserved or #free<5,hp=baseline,hidden=0,
				main={},sent={},seen={},late={},orders=0,seen_count=0,peak=0,current=0,locked=0,started=t,
			series=B.box_until>t+0.28}
			for i=0,5 do
				local original=B.swap_origin[i]
				if original and t-original.seen<=0.4 then
					layout[i],layout.owned[original.idx]=original,original.name
					layout.main[original.idx]=i+1
				end
			end
			if cycle then
				layout.cycle,layout.cycled,layout.in_pack=true,0,{}
			end
			B.box_layout=layout
			watch_pack(hero,layout,t)
		end
		B.box_layout.expires,B.box_layout.clear=t+15,nil
		B.swap_next=t+0.045
		-- An empty MAIN slot does not consume any backpack capacity.
		if #free<5 or (#free==5 and (B.box_layout.cycle or B.box_layout.guard_last)) then shelter(hero,t) end
		return
	end
	if B.box_layout then B.box_layout.clear=B.box_layout.clear or t end
	if B.box_layout and t<(B.box_until or 0) then return end
	local restoring=B.box_layout~=nil
	if recover_layout(hero,t) then return end
	if restoring and not restore then return end
	if near or not auto then return end
	if not restore and (reserved or #bp_cands==0) then B._swap_skip_sig=nil return end
	if restore then
		send_swap(hero,restore.entry,{slot=restore.dst,name="<empty>"},t)
		return
	end
	-- An empty slot must stay eligible even when the inventory signature
	-- has not changed after a failed order or a second theft.
	if #free>0 then B._swap_skip_sig=nil end
	local order={tostring(B.socket_changed_at or 0),tostring(shared.run_stage)}
	for slot=0,5 do
		local item=NPC.GetItemByIndex(hero,slot)
		order[#order+1]=item and Entity.GetIndex(item) or "-"
	end
	for _,entry in ipairs(bp_cands) do
		order[#order+1]=entry.slot.."="..Entity.GetIndex(entry.item)
	end
	local inv_sig_sw=table.concat(order,"@")
	if B._swap_skip_sig == inv_sig_sw then return end

	-- Scan main slots 0..5 FIRST (cheap C++ calls) so we skip Panorama read_grid(true) & combat scans when nothing is swappable!
	local has_empty_main = false
	local any_maybe_swappable = false
	local boots_main = 0
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(hero, slot)
		if not it then
			has_empty_main = true
		else
			local nm = Ability.GetName(it)
			local d = nm and ITEM_DATA[nm]
			local is_b = d and d.boots == true
			if is_b then boots_main = boots_main + 1 end
			local is_aghs = (nm == "item_ultimate_scepter" or nm == "item_ultimate_scepter_2" or nm == "item_ultimate_scepter_roshan")
			local rule=nm and B.swap_rule(nm)
			if nm and not is_aghs and (rule==0 or rule==4) then
				local ok_c, ic = pcall(Item.GetCost, it)
				local mc = B.item_cost(nm, (ok_c and tonumber(ic)) or 1500)
				if prefer or B.is_raw_component(nm) or (B.SEMI_COMPONENTS and B.SEMI_COMPONENTS[nm] == true)
					or (B.EARLY_JUNK and B.EARLY_JUNK[nm] == true) or mc < 2600 or is_b then
					any_maybe_swappable = true
				end
			end
		end
	end
	if not has_empty_main and not any_maybe_swappable then
		B._swap_skip_sig = inv_sig_sw
		return
	end

	-- Check if hero is currently in combat (swapping non-empty slots mid-fight triggers a 6s backpack CD!)
	local in_combat = false
	if not has_empty_main then
		local sh_sw = use("assets.dc_shared")
		if not (sh_sw and sh_sw.in_airlock) then
			local fight_sw = use("assets.dc_fight")
			local hpos = Entity.GetAbsOrigin(hero)
			if shared.dc_dodger_pending or t<(shared.dodge_until or 0) or NPC.IsAttacking(hero)
				or (fight_sw and fight_sw.enemies and hpos and #(fight_sw.enemies(hero, hpos, 1050) or {}) > 0) then
				in_combat = true
			end
		end
		-- In combat with no empty active slot, never touch read_grid() or swap anything!
		if in_combat then return end
	end

	local v = B.stats_view()
	local prof = hero_profile(v)

	-- Bonus value for already-socketed augments so augmented items (e.g. Mekansm w/ 2 gems) move out of backpack into 0..5!
	local sock_bonus, sock_filled = {}, {}
	local gv = read_grid(true)
	if gv and gv.cells then
		for _, cell in ipairs(gv.cells) do
			local filled = 0
			for _, sk in ipairs(cell.sockets or {}) do
				if not sk.empty then
					filled = filled + ((sk.rarity or 1) >= 3 and 2 or 1)
				end
			end
			if filled > 0 then
				sock_filled[cell.slot] = filled
				sock_bonus[cell.slot] = filled * 340
			end
		end
	end

	local best_bp
	for _, bc in ipairs(bp_cands) do
		local is_offbuild_relic = ACH and ACH.is_relic and ACH.is_relic(bc.name) and not (v and v.path and v.path[bc.name]) and not B.plan_index(bc.name)
		if bc.equip or has_empty_main or not is_offbuild_relic then
			local k = equip_score(bc.name,bc.item,prof,v,sock_bonus[bc.slot]) + (bc.equip and 1000000 or 0)
			local bc_cost = B.item_cost(bc.name, 0)
			if not best_bp or k > best_bp.keep then
				best_bp = {slot = bc.slot, item = bc.item, name = bc.name, keep = k, cost = bc_cost,
					equip=bc.equip, offbuild_relic = not bc.equip and is_offbuild_relic, boots = ITEM_DATA[bc.name] and ITEM_DATA[bc.name].boots == true}
			end
		end
	end
	if not best_bp then
		B._swap_skip_sig = inv_sig_sw
		return
	end

	local worst_main
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(hero, slot)
		if not it then
			worst_main = {slot = slot, name = "<empty>", keep = 0, cost = 0, replaceable = true}
			break
		end
		if not in_combat and not best_bp.offbuild_relic then
			local name = Ability.GetName(it)
			local is_b = ITEM_DATA[name] and ITEM_DATA[name].boots == true
			-- NEVER evict Aghanim's Scepter, socketed items, or completed T3+ items (>= 2600g) into backpack!
			-- Only evict raw/semi components, early junk, duplicate boots, or cheap unsocketed mid items (< 2600g).
			local is_aghs = (name == "item_ultimate_scepter" or name == "item_ultimate_scepter_2" or name == "item_ultimate_scepter_roshan")
			local ok_c, ic = pcall(Item.GetCost, it)
			local mc = B.item_cost(name, (ok_c and tonumber(ic)) or 1500)
			local is_weak_or_part = B.is_raw_component(name) or (B.SEMI_COMPONENTS and B.SEMI_COMPONENTS[name] == true)
				or (B.EARLY_JUNK and B.EARLY_JUNK[name] == true) or (mc < 2600 and (sock_filled[slot] or 0) == 0)
			local dup_boot_swap = best_bp.boots and is_b and (sock_filled[slot] or 0) == 0
			local rule=B.swap_rule(name)
			if not is_aghs and (rule==0 or rule==4)
				and (best_bp.equip or ((is_weak_or_part or dup_boot_swap) and not (sock_filled[slot] and B.is_raw_component(best_bp.name)))) then
				local k = equip_score(name,it,prof,v,sock_bonus[slot])
				if best_bp.boots and boots_main>0 then
					if is_b and (not worst_main or k < worst_main.keep) then
						worst_main = {slot = slot, name = name, keep = k, cost = mc}
					end
				elseif not (is_b and boots_main <= 1) then
					if not worst_main or k < worst_main.keep then
						worst_main = {slot = slot, name = name, keep = k, cost = mc}
					end
				end
			end
		end
	end
	if not worst_main or (not best_bp.equip and worst_main.name ~= "<empty>" and best_bp.keep < worst_main.keep + math.max(150,worst_main.keep*0.15)) then
		B._swap_skip_sig = inv_sig_sw
		return
	end

	worst_main.item=NPC.GetItemByIndex(hero,worst_main.slot)
	if worst_main.name=="<empty>" and worst_main.item then return end
	if worst_main.name~="<empty>" and (not worst_main.item or Ability.GetName(worst_main.item)~=worst_main.name) then return end
	-- Never send a worn item to the stash. Stage the upgrade in the backpack
	-- and compare again after the engine confirms the move.
	if best_bp.slot>=9 and worst_main.item then
		if spare_pack then send_swap(hero,best_bp,{slot=spare_pack,name="<empty>"},t) end
		return
	end
	send_swap(hero,best_bp,worst_main,t)
end

B.REROLL_JS_1 = [[
try {
  var root = $.GetContextPanel();
  if (root && root.id !== 'RerollItem' && root.FindChildTraverse) {
    var found = root.FindChildTraverse('RerollItem');
    if (found) root = found;
  }
  if (root && root.id === 'RerollItem' && root.IsValid && root.IsValid()) {
    var target = null;
    var walk = function(p, depth) {
      if (!p || depth > 5 || target) return;
      if (p.visible === false) return;
      var pt = p.paneltype || '';
      var pid = (p.id || '').toLowerCase();
      if (p !== root && (pt === 'Button' || pt === 'TextButton' || pid.indexOf('button') !== -1 || pid.indexOf('btn') !== -1)) {
        if (p.enabled !== false && (!p.BHasClass || !p.BHasClass('Disabled'))) {
          target = p;
          return;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) walk(p.GetChild(i), depth + 1);
    };
    walk(root, 0);
    $.DispatchEvent('Activated', target || root, 'mouse');
  }
} catch (e) {}
]]

B.REROLL_JS_2 = [[
try {
  var root = $.GetContextPanel();
  if (root && root.id !== 'RerollItem' && root.FindChildTraverse) {
    var found = root.FindChildTraverse('RerollItem');
    if (found) root = found;
  }
  if (root && root.id === 'RerollItem' && root.IsValid && root.IsValid()) {
    $.DispatchEvent('Activated', root, 'mouse');
    var n = root.GetChildCount ? root.GetChildCount() : 0;
    for (var i = 0; i < n; i++) {
      var ch = root.GetChild(i);
      if (ch && ch.visible !== false && ch.enabled !== false) {
        var pt = ch.paneltype || '';
        if (pt === 'Button' || pt === 'TextButton') {
          $.DispatchEvent('Activated', ch, 'keyboard');
          break;
        }
      }
    }
  }
} catch (e) {}
]]

function B.shop_signature(stock_only)
	local parts = {}
	local open=false
	for _, o in ipairs(shop.offers or {}) do
		parts[#parts + 1] = tostring(o.item or "?") .. ":" .. tostring(o.cost or o.price or 0)
		if not o.pinned then open=true end
	end
	-- A side offer may animate in while the equipment cards are still stale.
	-- Only use side offers for confirmation if every equipment card was pinned.
	if stock_only and open then return table.concat(parts, "|") end
	for _, e in ipairs((shop.specials and shop.specials.scrolls) or {}) do
		parts[#parts + 1] = "s:" .. tostring(e.aug and e.aug.ability or "?") .. ":" .. tostring(e.price or 0)
	end
	for _, e in ipairs((shop.specials and shop.specials.offers) or {}) do
		parts[#parts + 1] = "o:" .. tostring(e.item or "?") .. ":" .. tostring(e.price or 0)
	end
	-- Gold, the button price and the free counter can update before the cards.
	if stock_only then return table.concat(parts, "|") end
	parts[#parts + 1] = "r:" .. tostring(shop.specials and shop.specials.reroll or -1)
	if shop.specials and shop.specials.free_left then
		parts[#parts+1]="free:"..tostring(shop.specials.free_left)
	end
	return table.concat(parts, "|")
end

function B.free_total_slots()
	local hero = Heroes.GetLocal()
	if not hero then return 0 end
	local free = 0
	for slot = 0, 8 do
		if not NPC.GetItemByIndex(hero, slot) then free = free + 1 end
	end
	return free
end

-- NOTE: dispatch Activated ONCE only (double-dispatching on child + parent toggles pin ON then OFF!).
B.TOGGLE_PIN_JS = [[
try {
  var p = $.GetContextPanel();
  if (p && p.IsValid && p.IsValid()) {
    var target = p;
    var pt = p.paneltype || '';
    if (pt !== 'Button' && pt !== 'ToggleButton' && p.GetChildCount) {
      var n = p.GetChildCount();
      for (var i = 0; i < n; i++) {
        var ch = p.GetChild(i);
        if (ch && ch.visible !== false) {
          var ct = ch.paneltype || '';
          if (ct === 'Button' || ct === 'ToggleButton') { target = ch; break; }
        }
      }
    }
    $.DispatchEvent('Activated', target, 'mouse');
  }
} catch (e) {}
]]

function B.toggle_pin_by_slot_js(slot_idx, mode)
	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not (hud and hud:IsValid()) then return false end
	local js = string.format([[
try {
  var hud = $.GetContextPanel();
  var c = hud && hud.FindChildTraverse ? hud.FindChildTraverse('BasicItemsContainer') : null;
  var card = c && c.GetChild ? c.GetChild(%d) : null;
  var mode = %d;
  if (card && card.visible !== false) {
    var cr = card.GetPositionWithinWindow ? card.GetPositionWithinWindow() : {x: 0, y: 0};
    var cw = card.actuallayoutwidth || 280;
    var found = null, btnFallback = null, geomFallback = null;
    var walk = function(p, d) {
      if (!p || d > 6 || p.visible === false) return;
      var pid = (p.id || '').toLowerCase();
      if (pid === 'itemcomponentcontainer') return;
      var pt = p.paneltype || '';
      var hasCls = p.BHasClass && (p.BHasClass('PinButton') || p.BHasClass('LockButton') || p.BHasClass('Pin')
        || p.BHasClass('PinToggle') || p.BHasClass('PinIcon') || p.BHasClass('FreezeButton'));
      if (pid.indexOf('pin') !== -1 || pid.indexOf('lock') !== -1 || pid.indexOf('freeze') !== -1 || pid.indexOf('keep') !== -1 || hasCls) {
        if (pt === 'Button' || pt === 'ToggleButton' || pt === 'TextButton') { found = p; return; }
        if (!found) found = p;
      }
      var w = p.actuallayoutwidth || 0, h = p.actuallayoutheight || 0;
      if (!btnFallback && (pt === 'Button' || pt === 'ToggleButton' || pt === 'TextButton') && w >= 14 && w <= 72 && h >= 14 && h <= 72) {
        btnFallback = p;
      }
      if (!geomFallback && pt !== 'Label' && pt !== 'DOTAItemImage' && w >= 18 && w <= 52 && h >= 18 && h <= 52 && Math.abs(w - h) <= 10) {
        var pp = p.GetPositionWithinWindow ? p.GetPositionWithinWindow() : {x: 0, y: 0};
        var relY = pp.y - cr.y;
        var relCx = Math.abs((pp.x + w * 0.5) - (cr.x + cw * 0.5));
        if (relY >= 14 && relY <= 130 && relCx <= cw * 0.30) {
          geomFallback = p;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
    };
    walk(card, 0);
    var tgt = found || btnFallback || geomFallback;
    if (tgt && mode === 2 && tgt.GetParent) {
      var par = tgt.GetParent();
      if (par && par !== card && (par.paneltype === 'Button' || par.paneltype === 'ToggleButton' || (par.actuallayoutwidth || 999) <= 90)) {
        tgt = par;
      }
    }
    if (tgt) {
      $.DispatchEvent('Activated', tgt, 'mouse');
    }
  }
} catch (e) {}
]], math.floor(slot_idx or 0), math.floor(mode or 1))
	return click(js,hud)
end

-- Auto-click helper for "CRAFTABLE FROM INVENTORY:" recipe buttons (fallback when recipe ID is unknown)
B.BUY_CRAFT_JS = [[
(function() {
try {
  var root = $.GetContextPanel();
  var badRe = /(life|reroll|refresh|replace|tome|socket|scroll|enchant|lock|pin|tool|жизн|обнов|переброс|заменит|сменит|свиток|свитк|сокет|ячейк|реролл|книг|фолиант|примочк|закреп)/i;
  var isBad = function(p) {
    if (!p) return false;
    var s = String(p.id || '') + ' ' + String(p.className || '');
    if (badRe.test(s)) return true;
    if (p.paneltype === 'Label' && p.text && badRe.test(String(p.text))) return true;
    return false;
  };
  var hasBadTree = function(p, d) {
    if (!p || d > 4) return false;
    if (isBad(p)) return true;
    var n = p.GetChildCount ? p.GetChildCount() : 0;
    for (var i = 0; i < n; i++) {
      if (hasBadTree(p.GetChild(i), d + 1)) return true;
    }
    return false;
  };
  if (root && root.IsValid && root.IsValid() && root.visible !== false) {
    var anc = root;
    for (var k = 0; k < 3 && anc; k++) {
      if (isBad(anc)) return;
      anc = anc.GetParent ? anc.GetParent() : null;
    }
    var tgt = root;
    var pt = root.paneltype || '';
    if (pt !== 'Button' && pt !== 'TextButton' && pt !== 'ToggleButton' && root.GetChildCount) {
      var walk = function(p, d) {
        if (!p || d > 3 || tgt !== root || p.visible === false || isBad(p)) return;
        var ct = p.paneltype || '';
        if ((ct === 'Button' || ct === 'TextButton' || ct === 'ToggleButton') && p.enabled !== false && !hasBadTree(p, 0)) {
          tgt = p; return;
        }
        var n = p.GetChildCount ? p.GetChildCount() : 0;
        for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
      };
      walk(root, 0);
    }
    if (hasBadTree(tgt, 0)) return;
    $.DispatchEvent('Activated', tgt, 'mouse');
  }
} catch (e) {}
})();
]]

-- Auto-click helper for "CRAFTABLE FROM INVENTORY:" recipe buttons (Way 2: root search by itemname / price / index)
function B.buy_craft_by_root_js(craft_idx, item_name, price)
	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not (hud and hud:IsValid()) then return false end
	local safe_name = tostring(item_name or ""):gsub("[^%w_]", "")
	local js = string.format([[
(function() {
try {
  var hud = $.GetContextPanel();
  var basic = hud && hud.FindChildTraverse ? hud.FindChildTraverse('BasicItemsContainer') : null;
  if (!basic) return;
  var root = basic;
  for (var k = 0; k < 5; k++) {
    if (!root.GetParent || !root.GetParent()) break;
    root = root.GetParent();
    var rid = (root.id || '').toLowerCase();
    if (rid.indexOf('shop') !== -1 && rid.indexOf('container') === -1) break;
  }
  var skip = {'BasicItemsContainer':1,'EnchantmentScrollsContainer':1,'LimitedTimeOffersContainer':1,'LifeItem':1,'RerollItem':1};
  var badRe = /(life|reroll|refresh|replace|tome|socket|scroll|enchant|lock|pin|tool|жизн|обнов|переброс|заменит|сменит|свиток|свитк|сокет|ячейк|реролл|книг|фолиант|примочк|закреп)/i;
  var box = null, foundHdr = false;
  var cids = [
    'CraftableItemsContainer','CraftableFromInventory','CraftableContainer','InventoryCraftContainer',
    'CraftableRecipesContainer','CraftableItems','RecipeUpgradesContainer','UpgradeItemsContainer',
    'InventoryUpgradesContainer','AvailableUpgradesContainer','AvailableRecipesContainer',
    'CombineItemsContainer','QuickCraftContainer','QuickUpgradeContainer','OwnedRecipesContainer',
    'ShopCraftableContainer','BottomCraftContainer','CraftableRow','CraftableRecipes','RecipeBar','CraftableBar'
  ];
  for (var ci = 0; ci < cids.length; ci++) {
    var cp = root.FindChildTraverse ? root.FindChildTraverse(cids[ci]) : null;
    if (cp && cp.visible !== false) { box = cp; break; }
  }
  if (!box) {
    var hdrRe = /(CRAFTABLE|FROM INVENTORY|READY TO CRAFT|CAN BE CRAFTED|AVAILABLE RECIPE|AVAILABLE UPGRADE|МОЖНО СОБРАТ|МОЖНО СКРАФТ|МОЖНО СОЗДАТ|МОЖНО УЛУЧШ|ИЗ ИНВЕНТАР|ИЗ ПРЕДМЕТОВ|ДОСТУПНЫЕ РЕЦЕПТ|ДОСТУПНЫЕ УЛУЧШ|ДОСТУПНО ДЛЯ СБОРК|ГОТОВО К СБОРК|СОБРАТЬ ИЗ|СБОРКА ИЗ|КРАФТ ИЗ|РЕЦЕПТЫ ИЗ)/i;
    var findHdr = function(p, d) {
      if (!p || box || d > 8 || p.visible === false || skip[p.id || '']) return;
      if (p.paneltype === 'Label' && p.text) {
        if (hdrRe.test(String(p.text))) {
          box = p.GetParent ? p.GetParent() : null;
          foundHdr = true;
          return;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) findHdr(p.GetChild(i), d + 1);
    };
    findHdr(root, 0);
  }
  if (!box) return;
  var scale = Math.max(1.0, (hud.actuallayoutwidth || 1920) / 1920);
  var maxW = Math.max(460, 420 * scale);
  var maxH = Math.max(150, 140 * scale);
  var wantName = '%s';
  var wantPrice = %d;
  var wantIdx = %d;
  var btns = [];
  var walk = function(p, d) {
    if (!p || d > 5 || p.visible === false) return;
    var pid = p.id || '';
    if (skip[pid] || badRe.test(pid)) return;
    var w = p.actuallayoutwidth || 0, h = p.actuallayoutheight || 0;
    var pp = p.GetPositionWithinWindow ? p.GetPositionWithinWindow() : {x:0,y:0};
    if (w >= 55 && w <= maxW && h >= 22 && h <= maxH) {
      var hasImg = false, bad = false, iname = '', pnum = -1;
      var scan = function(q, qd) {
        if (!q || bad || qd > 4 || q.visible === false) return;
        if (skip[q.id || ''] || badRe.test(q.id || '')) { bad = true; return; }
        if (q.paneltype === 'DOTAItemImage') { hasImg = true; if (q.itemname) iname = String(q.itemname); }
        else if (q.paneltype === 'Label' && q.text) {
          if (badRe.test(String(q.text))) { bad = true; return; }
          var dig = String(q.text).replace(/[^\d]/g, '');
          if (dig === '0' || (dig.length >= 2 && dig.length <= 5)) pnum = parseInt(dig, 10);
        }
        var cn = q.GetChildCount ? q.GetChildCount() : 0;
        for (var j = 0; j < cn; j++) scan(q.GetChild(j), qd + 1);
      };
      scan(p, 0);
      if (!bad && hasImg && pnum >= 0) {
        btns.push({p: p, x: pp.x, name: iname, price: pnum});
        return;
      }
    }
    var n = p.GetChildCount ? p.GetChildCount() : 0;
    for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
  };
  walk(box, 0);
  if (btns.length === 0 && foundHdr && box !== root && box.GetParent) {
    var gp = box.GetParent();
    if (gp && gp !== root && !skip[gp.id || '']) {
      var rh = root.actuallayoutheight || 1080;
      if ((gp.actuallayoutheight || 0) <= rh * 0.55) walk(gp, 0);
    }
  }
  btns.sort(function(a, b) { return a.x - b.x; });
  var pick = null;
  for (var i = 0; i < btns.length; i++) {
    if (wantName && btns[i].name && btns[i].name === wantName) { pick = btns[i].p; break; }
  }
  if (!pick && wantPrice >= 0) {
    for (var i = 0; i < btns.length; i++) {
      if (btns[i].price === wantPrice && (!wantName || !btns[i].name)) { pick = btns[i].p; break; }
    }
  }
  if (pick && wantIdx >= -1) $.DispatchEvent('Activated', pick, 'mouse');
} catch (e) {}
})();
]], safe_name, math.floor(price or 0), math.floor(craft_idx or 0))
	return click(js,hud)
end

B.BUY_PANEL_JS = buy_context .. [[
    var target = null;
    var walk = function(p, depth) {
      if (!p || depth > 5 || target) return;
      if (p.visible === false) return;
      var pid = (p.id || '').toLowerCase();
      if (pid.indexOf('pin') !== -1 || pid.indexOf('lock') !== -1) return;
      var pt = p.paneltype || '';
      if (pt === 'Button' || pt === 'TextButton' || pid.indexOf('buy') !== -1 || pid.indexOf('purchase') !== -1) {
        if (p.enabled !== false && (!p.BHasClass || !p.BHasClass('Disabled'))) {
          target = p;
          return;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) walk(p.GetChild(i), depth + 1);
    };
    walk(root, 0);
    $.DispatchEvent('Activated', target || root, 'mouse');
  }
} catch (e) {}
]]

function B.buy_row_by_root_js(slot_idx, row_idx, vis_idx)
	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not (hud and hud:IsValid()) then return false end
	local js = string.format(
		"try{var hud=$.GetContextPanel();var c=hud&&hud.FindChildTraverse?hud.FindChildTraverse('BasicItemsContainer'):null;if(c){var card=c.GetChild(%d);var rows=card&&card.FindChildTraverse?card.FindChildTraverse('ItemComponentContainer'):null;if(rows){var row=rows.GetChild(%d);if(!row||row.visible===false){var vi=0;var n=rows.GetChildCount();for(var i=0;i<n;i++){var r=rows.GetChild(i);if(r&&r.visible!==false){if(vi===%d){row=r;break;}vi++;}}}if(row&&row.visible!==false){var btn=null;var walk=function(p,d){if(!p||d>4||btn||p.visible===false)return;var pt=p.paneltype||'';if((pt==='Button'||pt==='TextButton')&&p.enabled!==false&&(!p.BHasClass||!p.BHasClass('Disabled'))){btn=p;return;}var m=p.GetChildCount?p.GetChildCount():0;for(var j=0;j<m;j++)walk(p.GetChild(j),d+1);};walk(row,0);$.DispatchEvent('Activated',btn||row,'mouse');}}}}catch(e){}",
		math.floor(slot_idx or 0), math.floor(row_idx or 0), math.floor(vis_idx or 0)
	)
	return click(js,hud)
end

function B.toggle_pin_panel(panel)
	if not panel then return false end
	local ok_v, val = pcall(panel.IsValid, panel)
	if not (ok_v and val) then return false end
	return click(B.TOGGLE_PIN_JS,panel)
end

-- Count owned parts on a card, separating real bought components from the free default starting item_boots.
function B.card_part_counts(offer)
	local owned_all, owned_real, missing_n, non_rec_miss = 0, 0, 0, 0
	for _, pt in ipairs(offer.parts or {}) do
		if pt.owned then
			owned_all = owned_all + 1
			if pt.item ~= "item_boots" then
				owned_real = owned_real + 1
			end
		else
			missing_n = missing_n + 1
			if not pt.recipe then non_rec_miss = non_rec_miss + 1 end
		end
	end
	return owned_all, owned_real, missing_n, non_rec_miss
end

-- Auto-pin/unpin needed build cards (partially crafted, core targets, direct upgrade steps) and strong augments
-- Direct Valve server net-event for toggling shop card pin/lock (verified via dc_action_dumper):
-- CClientMsg_CustomGameEvent (280) "dark_carnival_lock_item" { item_index = <0-based slot> }
-- Only toggles sent by this client belong to the automatic planner.
-- Only verified automatic pins in this match survive a Lua reload. With no
-- match ID the conservative fallback is to keep every unfamiliar pin.
local function remember_pin(slot,observed)
	if not (Config and Config.ReadString and Config.WriteString and GameRules and GameRules.GetMatchID) then return end
	local ok,mid=pcall(GameRules.GetMatchID)
	if not ok or not tonumber(mid) or tonumber(mid)<=0 or not slot or slot<0 or slot>12 then return end
	local id=tostring(mid)
	if B.pin_match~=id then B.pin_match,B.pin_seen=id,{} end
	local key="auto_pin_"..slot
	local old=B.pin_seen[slot]
	if not old then
		local good,val=pcall(Config.ReadString,"dc_shared",key,"")
		if not good then return end
		old=val or ""
		if observed and not B.locked_slots[slot] and old==id.."/"..observed then B.locked_slots[slot]=observed end
	end
	local current=observed and observed==B.locked_slots[slot] and id.."/"..observed or ""
	if old~=current then pcall(Config.WriteString,"dc_shared",key,current) end
	B.pin_seen[slot]=current
end

function B.sync_pin(o,t,preview)
	-- A blank card during Panorama refresh says nothing about the old pin.
	if not o.item then o.manual_pin=false; return end
	local i=o.slot
	B.locked_slots=B.locked_slots or {}
	B.lock_pending=B.lock_pending or {}
	local pending=B.lock_pending[i]
	if preview then o.observed_pin=o.pinned end
	if pending then
		if pending.item==o.item and (o.pin_read_at or t)<pending.until_t and o.pinned~=pending.want then
			o.pinned=pending.want
		elseif not preview then
			B.lock_pending[i]=nil
		end
	end
	if preview then
		o.manual_pin=o.pinned and B.locked_slots[i]~=o.item
		return
	end
	if not B.lock_pending[i] and o.item then remember_pin(i,o.pinned and o.item) end
	if not o.pinned or B.locked_slots[i]~=o.item then B.locked_slots[i]=nil end
	o.manual_pin=o.pinned and o.item~=nil and B.locked_slots[i]~=o.item
end

function B.keep_pin(o)
	return o.pinned and o.manual_pin and ui.manual_pin:Get()
end

function B.send_lock_item(slot_idx, item_name, want_lock)
	if slot_idx == nil then return false end
	local idx = math.floor(slot_idx)
	if idx < 0 then return false end
	B.locked_slots = B.locked_slots or {}
	B.lock_pending = B.lock_pending or {}
	local ok,sent = pcall(net.send, "dark_carnival_lock_item", {{"item_index", idx}})
	if not ok or sent==false then return false end
	-- A batch can take several seconds when the game is in the background.
	-- Never commit the pre-click card state after issuing a new lock.
	shop.batch,shop.next=nil,0
	local wl = want_lock == true
	B.lock_pending[idx] = {item = item_name, want = wl, until_t = os.clock() + 1.4}
	if wl then
		B.locked_slots[idx] = item_name or true
	else
		B.locked_slots[idx] = nil
	end
	return true
end

-- Score every shop card to choose up to 2 best unaffordable wanted cards (plus any actively started crafts!)
-- Works at ANY gold level (even 249g!) while respecting the max-items cap (default 7) and capping to top 2 pins.
-- UI may still be rendering the owned row on the first frame after a purchase.
function B.has_upgrade_part(o,counts)
	for _,p in ipairs(o.parts or {}) do
		if p.item and not p.recipe and p.item~="item_boots" and p.item~=o.item then
			if p.owned then return true end
			for name,n in pairs(counts or {}) do
				if n>0 and B.same_item(name,p.item) then return true end
			end
		end
	end
	return false
end

-- A partial purchase is a commitment to the parent, not a new bid for
-- a free slot after we have already paid. Manual pins always own their slots.
local MAX_PINS=3
-- Use the same inventory snapshot for decisions on the card, reroll and
-- fallback. Keep a second copy only when the recipe actually needs two.
local function covered(o)
	return B.plan_covered(shop.strategy,o,shop.counts) or B.sword_covered(o.item,shop.counts,shop.strategy and shop.strategy.six)
end
local function already_owned(o)
	return covered(o) or (B.count_owned(o.item)>0 and not B.needs_copy(shop.strategy,o.item,shop.counts))
end
function B.can_reserve_part(o,offers,final_s,ctx,counts)
	-- Planning runs before publish_shop. The previous scan may have
	-- different purchases, a different branch or even a different hero.
	ctx,counts=ctx or shop.strategy,counts or shop.counts
	if B.plan_covered(ctx,o,counts) or B.sword_covered(o.item,counts,ctx and ctx.six) or not B.plan_allows(ctx,o,counts)
		or B.oracle_skip(o,ctx,counts) or B.route_blocked(ctx,o,counts,true) then return false end
	if o.item=="item_dc_trident" and hero_key()=="oracle" and not B.keep_pin(o)
		and not (B.wanted(o.item) or B.target_relic(o.item)) then return false end
	if o.pinned or final_s or not ui.auto_pin:Get() then return true end
	local n=0
	for _,card in ipairs(offers or shop.offers or {}) do
		if card.slot~=nil and card.pinned and (card.parts or card.kind==nil) then n=n+1 end
	end
	return n<MAX_PINS
end

function B.part_paid(act,t)
	if not act or not act.partial or not act.item or act.slot==nil then return end
	if B.count_owned(act.item)>(act.before_count or 0) then return end
	buyer.crafted_items=buyer.crafted_items or {}
	buyer.crafted_items[act.item]=true
	B.crafted_items=buyer.crafted_items
	if ui.auto_pin:Get() and not act.was_pinned and not act.manual_pin then
		buyer.part_pin={item=act.item,slot=act.slot,at=t,tries=0}
	end
end

-- Read the settled card before sending a toggle. A pending toggle is
-- optimistic in sync_pin, so only a new HUD read can confirm the result.
local function keep_late_satanic(o,counts)
	local c=shop.strategy
	return o.item=="item_satanic" and o.defer=="horizon" and c and c.round==12
		and c.six and c.six.flexible and c.six.meta.item_satanic==2
		and B.same_count(counts,"item_lifesteal")>0 and B.same_count(counts,o.item)==0
		and not B.excluded(o.item)
end

function B.reserve_paid_part(t,money,final_s)
	local req=buyer.part_pin
	if not req then return false end
	local function finish(reason)
		buyer.part_pin=nil
		if reason then
			buyer.reroll_blocked=true
			Log.Write("[Build] Не закрепил "..req.item.." после покупки части ("..reason.."). Реролл пропущен")
		end
		return false
	end
	if final_s or not ui.auto_pin:Get() or t<req.at or already_owned(req)
		or B.NEVER_BUY[req.item] or B.purchase_block(req.item,true) then return finish() end
	local o=B.find_offer(req.slot,req.item)
	if not o or o.slot~=req.slot then
		if t-req.at<1.1 then buyer.next=t+0.12;return true end
		return finish("карточка сменилась")
	end
	if B.sustain_conflict(shop.strategy,o,shop.counts) then return finish() end
	if o.defer and not keep_late_satanic(o,shop.counts) then return finish("ограничение "..tostring(o.defer)) end
	local pending=B.lock_pending and B.lock_pending[o.slot]
	if pending and pending.item==o.item then
		if t-req.at>4 then return finish("нет ответа лавки") end
		buyer.next=math.max(t+0.12,math.min(pending.until_t,t+0.55))
		return true
	end
	if o.pinned then
		if req.tries>0 then Log.Write("[Build] Лавка подтвердила закреп "..req.item) end
		return finish()
	end
	if req.tries>=2 or t-req.at>4 then return finish("нет подтверждения") end
	if not B.can_reserve_part(o,shop.offers,false) then return finish("лимит закрепов") end
	if t<(buyer.pin_next or 0) then buyer.next=buyer.pin_next;return true end
	req.tries=req.tries+1
	buyer.pin_tries=buyer.pin_tries or {}
	buyer.pin_tries[string.format("slot:%d:%s:1",o.slot,o.item)]=1
	if B.send_lock_item(o.slot,o.item,true) then
		o.pinned=true
		Log.Write(string.format("[Build] Запрос закрепа %s после покупки части (слот %d, остаток %dg)",o.item,o.slot+1,money))
	end
	buyer.pin_next,buyer.next=t+0.45,t+0.45
	return true
end

-- The scroll header is a toggle just like item cards. Keep only a value
-- signature, never Panorama objects. Unknown pins belong to the user.
local function scroll_pin_key(sp)
	local keys={}
	for i,sc in ipairs(sp.scrolls or {}) do
		local aug=sc.aug or {}
		keys[i]=table.concat({sc.index or i,sc.price or 0,aug.ability or "",aug.title or "",aug.rarity or 0},":")
	end
	if #keys>0 then return table.concat(keys,"|") end
end

-- When revisiting a completed shop the player owns all purchases, rerolls
-- and existing pins. Only save unfinished build cards in free pin slots.
function B.manage_pins(money,reserve,review)
	if not (ui.auto_pin and ui.auto_pin:Get()) then return false end
	local t = os.clock()
	if t < (buyer.pin_next or 0) then return false end
	buyer.pin_tries = buyer.pin_tries or {}
	buyer.crafted_items = buyer.crafted_items or {}
	local save_it = shop.save_target and shop.save_target.kind ~= "craft" and shop.save_target.item or nil
	local counts = shop.counts or {}
	local v = shop.view
	local st = shop.state
	local final_s = B.is_final_shop and B.is_final_shop() or false

	-- Score every shop card once and cache per-offer metadata so Pass 1 & Pass 2 NEVER disagree.
	local want_map, cands, meta, reserved = {}, {}, {}, {}
	local manual_slots=0
	for _, o in ipairs(shop.offers or {}) do
		if o.item and o.slot ~= nil then
			local owned_all, owned_real, missing_n = B.card_part_counts(o)
			local eff_owned = math.max(owned_all, B.effective_owned_parts(o, counts))
			local already_have = already_owned(o)
			local is_banned = B.NEVER_BUY[o.item] == true or B.purchase_block(o.item)~=nil
			local paid=buyer.crafted_items[o.item] and B.has_upgrade_part(o,counts)
			local prism = B.prism_step(shop.strategy,o,counts)
			local wind=B.wind_step(shop.strategy,o,counts)
			local sword=B.trident_part(shop.strategy,o,counts)
			local primary_part=not (wind or sword or prism) and B.priority_part(shop.strategy,o,counts)
			local boot_part=primary_part and ITEM_DATA[primary_part] and ITEM_DATA[primary_part].boots
			local is_curse_noncore = (o.aug_fit == "curse") and not o.is_core and not paid and not prism
			local c_parent, _, c_depth, c_boot_p = B.core_part_of(o.item, v, counts)
			local c_pair = B.owned_pair_upgrade(o.item, counts, v)
			local is_guided_boot = o.is_boots_upgrade and (o.is_core or c_boot_p or (o.mult or 0) >= 1.0)
			local started_craft = B.has_upgrade_part(o,counts)
			local plan=shop.strategy and shop.strategy.six
			local finish=started_craft and plan and plan.flexible and plan.meta[o.item]==2
				and not B.plan_covered(shop.strategy,o,counts) and B.pin_affixes_ok(o,plan)
			if finish or boot_part then is_curse_noncore=false end
			local is_ach_relic = B.target_relic(o.item) and (o.aug_fit ~= "curse") and (not already_have)
			local ach_rp_pin, ach_rp_sib_pin = nil, 0
			if not is_ach_relic and o.aug_fit ~= "curse" then
				ach_rp_pin, ach_rp_sib_pin = B.target_relic_part(o.item, counts)
			end
			local is_ach_part = ach_rp_pin ~= nil
			local cap_ok = B.cap_allows(o.item, eff_owned, st, o.is_core, o.cost, c_pair ~= nil, o.pinned, v)
			local why_pin = started_craft and "начатый крафт"
				or (is_ach_relic and "реликвия")
				or (is_ach_part and "часть реликвии")
				or ((save_it ~= nil and o.item == save_it) and "копим")
				or (o.item=="item_sange" and c_parent=="item_kaya_and_sange" and "для Kaya and Sange")
				or (o.is_core and "кор")
				or "билд"
			meta[o] = {
				missing_n = missing_n, already_have = already_have, is_banned = is_banned,
				is_curse_noncore = is_curse_noncore, started_craft = started_craft,
				is_ach_relic = is_ach_relic, is_ach_part = is_ach_part, cap_ok = cap_ok,
				why_pin = why_pin,
			}
			-- Preserve an already-pinned wanted card even once affordable (don't unpin it right before buying it!)
			-- In the final shop before Cogliacci, NEVER pin unaffordable cards (no future shop exists -> unpin them so rerolls refresh all 4 slots!)
			local final_unaffordable = final_s and ((o.cost or 0) > money)
			if B.keep_pin(o) or (review and o.pinned) then
				if review then review[o.slot]=o.item end
				want_map[o]=true
				local group=B.pin_group(shop.strategy,o.item)
				if group then reserved[group]=true end
				manual_slots=manual_slots+1
			elseif B.sustain_conflict(shop.strategy,o,counts) then
				-- A previously purchased mask must not renew an obsolete auto-pin.
			elseif review and (review[o.slot]==o.item or (o.cost or 0)<=money or not (finish or prism or primary_part or sword or wind)) then
				-- A manual unpin or an affordable offer is the player's decision.
			elseif not final_s and finish and not already_have and not is_banned and not B.route_blocked(shop.strategy,o,shop.counts)
				and (not o.defer or o.defer=="horizon") and (o.pinned or (o.cost or 0)>money or reserve)
				and (o.cost or 0)<=money+math.min(3,plan.visits or 0)*(shop.strategy.income or 1800) then
				meta[o].why_pin="начатый предмет Battlepass, не хватает "..math.max(0,(o.cost or 0)-money).." зол."
				cands[#cands+1]={o=o,pri=(paid and 12000 or 0)+8500+B.plan_rank(shop.strategy,o)*260,force=true}
			elseif not final_s and not is_banned and not already_have and keep_late_satanic(o,counts) then
				meta[o].why_pin="Morbid Mask для Satanic"
				cands[#cands+1]={o=o,pri=paid and 17000 or 5000,premium=true}
			elseif not final_s and cap_ok and not is_banned and not already_have and (o.aug_fit~="curse" or prism or boot_part)
				and (not o.defer or o.defer=="hero_route" or o.defer=="branch" or o.defer=="horizon")
				and (sword or wind or ((prism or primary_part) and (o.pinned or started_craft or (o.cost or 0)>money)))
				and (o.cost or 0)<=money+math.min(primary_part and 2 or 3,shop.strategy.six.visits or 0)*(shop.strategy.income or 1800) then
				meta[o].why_pin=wind and "Eul’s для Wind Waker" or prism and "компонент Spell Prism"
					or primary_part and ("компонент "..primary_part:gsub("^item_","")) or "компонент Trident"
				cands[#cands+1]={o=o,pri=(paid and 12000 or 0)+(started_craft and 5000 or 0)
					+(wind and 3500 or prism and 3200 or primary_part and (boot_part and 3550 or plan.by[primary_part] and 3300 or 2200)
						or sword=="finish" and 4200 or 2600),premium=true}
			elseif not o.defer and B.plan_allows(shop.strategy,o) and not B.route_blocked(shop.strategy,o,shop.counts) and (not already_have) and (not is_banned) and (not is_curse_noncore) and (not final_unaffordable)
				and (started_craft or cap_ok or is_ach_relic or is_ach_part)
				and ((o.cost or 0) > money or o.pinned or (reserve and started_craft)) then
				local gain_ok = started_craft or (o.gain == nil) or (o.gain > 0)
				local is_good_part = c_parent ~= nil and c_depth == 1 and (o.mult or 0) >= 0.90 and not B.is_raw_component(o.item)
				local is_good_upg = (o.is_upgrade and owned_real > 0 and (o.mult or 0) >= 0.85) or is_guided_boot
				local plan_rank=B.plan_rank(shop.strategy,o)
				local is_wanted = started_craft or (gain_ok and (B.wanted(o.item) or plan_rank>0))
					or is_ach_relic
					or is_ach_part
					or (gain_ok and (
						(save_it ~= nil and o.item == save_it)
						or (o.is_core and (o.mult or 0) >= 0.88)
						or (c_pair ~= nil and (o.mult or 0) >= 0.85)
						or is_good_part
						or is_good_upg
						or (o.pinned and (o.mult or 0) >= 0.84)
					))
				if is_wanted then
					local pri = (started_craft and 5000 or 0) + (paid and 12000 or 0) + plan_rank*260
						+ (B.wanted(o.item) and 4200 or 0)
						+ (is_ach_relic and 4200 or 0)
						+ (is_ach_part and (ach_rp_sib_pin > 0 and 2700 or 1900) or 0)
						+ (o.is_core and 2900 or 0)
						+ (c_pair and 1800 or 0)
						+ (is_good_upg and 1400 or 0)
						+ (is_guided_boot and 1200 or 0)
						+ (is_good_part and 950 or 0)
						+ ((save_it and o.item == save_it) and 1100 or 0)
						+ ((o.mult or 0) * 500)
					-- Only off-build pure relics count against the 1-relic pin quota; core/started crafts keep normal build slots!
					local offbuild_relic = is_ach_relic and not o.is_core and not started_craft
					cands[#cands + 1] = {o = o, pri = pri, force = started_craft, offbuild_relic = offbuild_relic}
				end
			end
		end
	end
	-- Pin contest with INERTIA: an already-pinned card gets +1500 so evaluation noise never churns pins.
	local cand_score = {}
	for _, c in ipairs(cands) do
		local sc = c.pri + (c.o.pinned and 1500 or 0)
		if save_it and c.o.item == save_it then sc = sc + 2600 end
		c.score = sc
		cand_score[c.o] = sc
	end
	table.sort(cands, function(a, b) return (a.score or 0) > (b.score or 0) end)
	-- Smart pin cap: default 2 pins, expanding to 3 when a 3rd candidate is genuinely premium
	-- (started craft, top core item with mult >= 1.0, upgrade pair, or achievement relic)
	-- so we do not unpin a suitable core item just because 2 other good cards are already pinned!
	local base_pins = 2
	local max_pins = MAX_PINS
	local kept_pins, kept_relic_pins = manual_slots, 0
	for _, c in ipairs(cands) do
		local is_premium = c.force or c.premium
			or (c.o.is_core and (c.o.mult or 0) >= 1.00)
			or (meta[c.o] and meta[c.o].is_ach_relic)
			or (c.o.is_upgrade and (c.o.mult or 0) >= 1.00)
			or ((c.o.mult or 0) >= 1.15)
		local allow_slot = (kept_pins < base_pins) or (kept_pins < max_pins and is_premium)
		local group=B.pin_group(shop.strategy,c.o.item)
		if allow_slot and not reserved[group] then
			if not c.offbuild_relic or kept_relic_pins < 1 then
				want_map[c.o] = true
				if group then reserved[group]=true end
				kept_pins = kept_pins + 1
				if c.offbuild_relic then kept_relic_pins = kept_relic_pins + 1 end
			end
		end
	end
	local eff_max_pins = math.max(base_pins, kept_pins)
	-- Deterministic excess eviction: if more than eff_max_pins are currently pinned, evict the lowest-scored unwanted card first.
	local pinned_list = {}
	for _, o in ipairs(shop.offers or {}) do
		if o.pinned then
			pinned_list[#pinned_list + 1] = {o = o, score = cand_score[o] or -math.huge}
		end
	end
	table.sort(pinned_list, function(a, b) return a.score < b.score end)
	local excess = #pinned_list - eff_max_pins
	local forced_unpin = {}
	for _, pl in ipairs(pinned_list) do
		if excess <= 0 then break end
		if not want_map[pl.o] then
			forced_unpin[pl.o] = true
			excess = excess - 1
		end
	end

	for _, o in ipairs(shop.offers or {}) do
		local m = meta[o]
		if m and o.item and o.slot ~= nil and not B.keep_pin(o) then
			local want_pin = want_map[o] == true
			local off_plan=not B.plan_allows(shop.strategy,o,counts)
			local hard_invalid = off_plan or o.defer or m.already_have or m.is_banned or m.is_curse_noncore
				or (final_s and ((o.cost or 0) > money))
			local ach_exempt = m.is_ach_relic or m.is_ach_part
			local do_pin = want_pin and (not o.pinned) and #pinned_list < max_pins
			local unpin_why = nil
			if (not want_pin) and o.pinned then
				if o.defer=="sword_owned" or o.defer=="covered_part" then unpin_why="компонент уже собран"
				elseif B.sustain_conflict(shop.strategy,o,counts) then unpin_why="уже выбран другой источник вампиризма"
				elseif off_plan then unpin_why="вне плана Battlepass"
				elseif o.defer=="ally_aura" then unpin_why = "аура уже есть у союзника"
				elseif o.defer=="relic_delay" then unpin_why = "сохраняем основную сборку"
				elseif o.defer=="snap_mom" then unpin_why = "Slippers пока не подходят для сборки"
				elseif o.defer=="veno_mom" then unpin_why = "Веномансеру нужна свобода применения способностей"
				elseif o.defer=="largo_crit" then unpin_why = "Ларго не атакует во время пения"
				elseif o.defer then unpin_why = "не подходит для этого этапа"
				elseif m.already_have then unpin_why = "уже куплен"
				elseif m.is_banned then unpin_why = "в бане"
				elseif m.is_curse_noncore then unpin_why = "проклятье"
				elseif final_s and ((o.cost or 0) > money) then unpin_why = "финал, не хватает золота"
				elseif forced_unpin[o] then unpin_why = "лимит пинов"
				elseif (not m.cap_ok) and (not m.started_craft) and (not ach_exempt) then unpin_why = "лимит слотов"
				elseif (o.mult or 0) < 0.82 and (not m.started_craft) and (not ach_exempt) then
					unpin_why = (ACH.is_relic(o.item) and ACH.has_relic(o.item)) and "реликвия уже в ачивке" or "слабый предмет"
				end
			end
			local do_unpin = unpin_why ~= nil
			if o.pinned and not off_plan and o.defer~="relic_delay" and not m.already_have and not m.is_banned and not m.is_curse_noncore
				and (m.missing_n == 0 or m.started_craft) and not (final_s and (o.cost or 0) > money) then
				do_unpin = false
			end
			-- Never unpin a card we JUST pinned in this exact shop visit unless it became hard-invalid!
			local pin_k = string.format("slot:%d:%s:1", math.floor(o.slot), o.item)
			if do_unpin and (not hard_invalid) and (buyer.pin_tries[pin_k] or 0) > 0 then
				do_unpin = false
			end
			if do_pin or do_unpin then
				local target_state = do_pin
				local pk = string.format("slot:%d:%s:%s", math.floor(o.slot), o.item, target_state and "1" or "0")
				-- dark_carnival_lock_item is a SERVER TOGGLE: send strictly ONCE per (slot, item, state)!
				local tries = buyer.pin_tries[pk] or 0
				if tries < 1 then
					buyer.pin_tries[pk] = 1
					if hard_invalid and do_unpin then
						buyer.pin_tries[pin_k] = nil
					end
					if B.send_lock_item(o.slot, o.item, target_state) then
						if review then review[o.slot]=o.item end
						o.pinned = target_state
						shop.next = 0
						buyer.pin_next = t + 0.45
						local pmsg = string.format("[Build] %s %s (слот %d, %s)",
							target_state and "Закрепили" or "Открепили",
							(o.item or "?"):gsub("^item_", ""), math.floor(o.slot + 1),
							target_state and m.why_pin or tostring(unpin_why))
						Log.Write(pmsg)
						local sh_p = use("assets.dc_shared")
						if sh_p and sh_p.push_log then sh_p.push_log(pmsg) end
						return true
					end
				end
			end
		end
	end
	-- Pin AUGMENTS header if a strong (non-curse) scroll is offered and we have empty sockets & lack gold right now
	-- (never pin unaffordable scrolls in the final shop — unpin so rerolls refresh scrolls too!)
	if review then return false end
	local sp = shop.specials
	if sp and sp.aug_pin_panel then
		local key=scroll_pin_key(sp)
		local pending=B.aug_pin_pending
		if pending and pending.key==key and t<pending.until_t and (not not sp.aug_pinned)~=pending.want then
			return false
		end
		if pending then
			B.aug_pin_key=(pending.want and pending.key==key and sp.aug_pinned) and key or nil
			B.aug_pin_pending=nil
		end
		if not sp.aug_pinned or B.aug_pin_key~=key then B.aug_pin_key=nil end
		if sp.aug_pinned and ui.manual_pin:Get() and not B.aug_pin_key then return false end
		local emp = st and (st.empty_sockets or 0) or 1
		local want_aug_pin, all_weak_or_curse = false, true
		if not final_s then
			for _, sc in ipairs(sp.scrolls or {}) do
				if not sc.is_curse and sc.price and sc.price > 0 and B.scroll_fits(sc,st)
					and not (sc.needs_neighbors and (not st or (st.amplifier_sockets or 0)<1)) then
					local strong = sc.top_scroll or (sc.aug and (sc.aug.worth or 0) >= sc.price * 1.05)
					if strong and emp > 0 and sc.price > money then
						want_aug_pin = true
						all_weak_or_curse = false
					elseif strong then
						all_weak_or_curse = false
					end
				end
			end
		end
		local apk = "aug:" .. (want_aug_pin and "1" or "0")
		if (want_aug_pin and not sp.aug_pinned) or (sp.aug_pinned and (final_s or all_weak_or_curse) and not want_aug_pin) then
			local tries = buyer.pin_tries[apk] or 0
			if tries < 2 then
				buyer.pin_tries[apk] = tries + 1
				if B.toggle_pin_panel(sp.aug_pin_panel) then
					B.aug_pin_pending={key=key,want=want_aug_pin,until_t=t+1.4}
					shop.next,shop.batch = 0,nil
					buyer.pin_next = t + 0.45
					Log.Write(string.format("[Build] %s слот примочек", want_aug_pin and "Закреплён" or "Откреплён"))
					return true
				end
			end
		end
	end
	return false
end

-- Recursive / step-by-step partial crafting:
-- Respects the max-items cap (default 7) and saves gold when a "CRAFTABLE FROM INVENTORY" recipe is ready!
-- When the same saved card is already pinned, spending on a useful part
-- reduces the balance due by exactly the same amount. Leave room to combine.
function B.pinned_start(o,money,cost,cur_cap,free)
	if not o or B.route_blocked(shop.strategy,o,shop.counts,true) or not B.allow_partial_aura(o,money,shop.strategy) or not o.pinned or o.aug_fit=="curse" or o.defer or not o.item or not o.parts or #o.parts<2
		or (cost or 0)<=money or money<math.max(420,cost*0.36) or (cur_cap or 6)>3 or (free or 0)<3
		or B.NEVER_BUY[o.item] or B.purchase_block(o.item) or not B.slots_can_fit(o) then return false end
	local pt=B.next_unowned_part(o,nil,money)
	if not pt or pt.recipe or not pt.item or pt.price<300 or B.purchase_block(pt.item)
		or B.part_priority(pt)<0 then return false end
	return not buyer.skip[(o.item or "?")..":"..tostring(o.slot or 0)..":p"..tostring(pt.index)]
end

function B.pick_partial_craft(money)
	local free_tot = B.free_total_slots()
	if free_tot <= 0 then return nil, nil end
	local cap = B.max_items_cap()
	local cur_cap = B.owned_cap_count(shop.state)
	-- Never nibble on small parts like Fluffy Hat (250g) if a ready "CRAFTABLE FROM INVENTORY" recipe is waiting for gold!
	local crafts = shop.specials and shop.specials.crafts or {}
	if #crafts > 0 and not buyer.craft_disabled then
		for _, cr in ipairs(crafts) do
			local ck = (cr.item or cr.kind or "?") .. ":" .. tostring(cr.slot or cr.index or 0)
			if not cr.defer and not buyer.skip[ck] and cr.cost and cr.cost >= 0 and (cur_cap >= cap - 1 or money < cr.cost + 1200) then
				return nil, nil
			end
		end
	end
	local lam = shop.lambda or 0.90
	local final_s = B.is_final_shop and B.is_final_shop() or false
	-- Final shop before Cogliacci: there is NO next shop to finish an unaffordable multi-part card!
	-- When all 6 active slots are already full, buying a lone component (Vitality Booster / Staff of Wizardry)
	-- just leaves it dead in the inactive backpack instead of spending gold on scrolls / socket tools / rerolls.
	if final_s and ((shop.state and shop.state.free) or 0) <= 0 then
		return nil, nil
	end
	local st_item = shop.save_target and shop.save_target.kind ~= "craft" and shop.save_target.item or nil
	local st_cost = shop.save_target and shop.save_target.cost or 0
	-- Find any card we ALREADY started crafting (or pinned/core/relic save target) so we don't fragment saved gold
	-- onto a brand-new unrelated partial craft (e.g. buying Boots of Elves for Yasha right after pinning Consecrated Wraps!).
	local active_started, active_next_need = nil, 0
	if not final_s then
		for _, o in ipairs(shop.offers or {}) do
			if not o.defer and B.plan_allows(shop.strategy,o) and o.item and o.parts and not B.purchase_block(o.item) and B.allow_partial_aura(o,money,shop.strategy) and not already_owned(o) then
				local _, or_n, miss_n = B.card_part_counts(o)
				local is_st = (or_n > 0) or (buyer.crafted_items and buyer.crafted_items[o.item] == true)
				if miss_n > 0 and (is_st or o.pinned or (st_item ~= nil and o.item == st_item)) then
					local np = B.next_unowned_part(o, nil, nil)
					local need_p = (np and np.price) or o.cost or 0
					if is_st or (st_item ~= nil and o.item == st_item and (o.pinned or o.is_core or o.is_ach_relic or B.plan_index(o.item) ~= nil)) then
						if not active_started or is_st then
							active_started = o
							active_next_need = need_p
						end
					end
				end
			end
		end
	end
	local protect_save = (not final_s) and (
		(active_started ~= nil and (active_started.pinned == true or active_next_need <= 0 or money >= active_next_need * 0.35))
		or (st_item ~= nil and st_cost > 0
			and (shop.save_target.pinned == true
				or (money >= st_cost * 0.38 and (shop.save_target.is_core == true or shop.save_target.is_ach_relic == true or B.plan_index(st_item) ~= nil))))
	)
	local best_offer, best_part, best_score
	for _, o in ipairs(shop.offers or {}) do
		local k = (o.item or "?") .. ":" .. tostring(o.slot or 0)
		if not o.defer and o.parts and #o.parts>=2 and o.slot~=nil and B.partial_useful(shop.strategy,o,money,final_s) and B.can_reserve_part(o,shop.offers,final_s) and not buyer.skip[k] and not B.purchase_block(o.item) and B.allow_partial_aura(o,money,shop.strategy) and not already_owned(o) then
			local owned_n, owned_real, _, non_rec_miss = B.card_part_counts(o)
			local is_curse_noncore = (o.aug_fit == "curse") and not o.is_core
			local is_save_card = (st_item ~= nil and o.item == st_item) or (active_started ~= nil and o.item == active_started.item)
			local is_ach_r_pc = B.target_relic(o.item) and (o.aug_fit ~= "curse")
			local ach_rp_pc, ach_rp_sib_pc = nil, 0
			if not is_ach_r_pc and o.aug_fit ~= "curse" then
				ach_rp_pc, ach_rp_sib_pc = B.target_relic_part(o.item, shop.counts)
			end
			local is_ach_any = is_ach_r_pc or (ach_rp_pc ~= nil)
			local save_is_ach = active_started and active_started.is_ach_relic == true
			-- Don't blow saved gold on a brand-new unrelated partial craft when an active started/pinned/save card is waiting!
			if protect_save and not is_save_card and owned_real == 0 and not (is_ach_r_pc and not save_is_ach) then
				-- skip
			else
			local full_item_c = B.item_cost(o.item, o.cost or 0)
			-- Avoid accumulating orphaned raw components at 5/6: only start a fresh partial craft at 5/6
			-- for a real core/save T3+ item (>= 3200g) when not already holding an un-upgraded raw part.
			local raw_held = 0
			if cur_cap >= cap - 1 and owned_real == 0 and shop.counts then
				for on, cnt in pairs(shop.counts) do
					if cnt > 0 and B.is_cap_item(on) and B.is_raw_component(on) and not (ITEM_DATA[on] and ITEM_DATA[on].boots) then
						raw_held = raw_held + cnt
					end
				end
			end
			local fresh_5_ok = (cur_cap < cap - 1) or (owned_real > 0) or (raw_held == 0 and full_item_c >= 3200 and (o.is_core or is_save_card))
			-- Fixed 6-item cap: at 6+ items ONLY partial-craft cards that DIRECTLY upgrade an item we ALREADY own,
			-- OR uncollected achievement relics when Farm Relics is enabled (and backpack has room)!
			local allowed_by_cap = ((cur_cap < cap) and fresh_5_ok)
				or (owned_real > 0)
				or (o.is_boots_upgrade and owned_n > 0)
				or (is_ach_r_pc and free_tot >= 1)
				or (ach_rp_pc ~= nil and (ach_rp_sib_pc > 0 or o.item:find("^item_dc_") ~= nil) and free_tot >= 1)
			local worth_craft = allowed_by_cap and (not is_curse_noncore) and (
				is_ach_r_pc
				or (ach_rp_pc ~= nil)
				or (owned_real > 0 and (o.mult or 0) >= (final_s and 0.60 or 0.82))
				or (cur_cap < cap and o.is_core)
				or (cur_cap < cap - 1 and (o.mult or 0) >= 1.15 and (o.gain or 0) > lam * (o.cost or 0) * 0.95)
				or (cur_cap < cap and is_save_card)
			)
			local need_all = math.max(o.cost or 0, o.parts_sum or 0)
			-- Never revive a rejected speculative purchase via the alternate buyer.
			local pinned_step=not final_s and o.item==st_item and B.pinned_start(o,money,need_all,cur_cap,free_tot)
			local can_start=owned_real>0 or is_ach_any or final_s or (o.part_net or 0)>0 or pinned_step
			if can_start and worth_craft and non_rec_miss > 0 and need_all > money then
				-- Keep >= 2 free backpack craft buffer slots when starting a fresh card; >= 1 when finishing an upgrade or farming relics
				local slot_ok = (non_rec_miss == 1 and owned_n > 0) or is_ach_r_pc or (free_tot >= 2)
				if slot_ok then
					local pt = B.next_unowned_part(o, nil, money)
					if pt and not pt.recipe and (pt.price or 0) > 0 and (pt.price or 0) <= money then
						-- NEVER start a brand-new card by dropping a tiny <900g raw piece (e.g. 309g Orb of Frost for a 5768g Skadi!)
						-- into the 6th active slot or when we're broke (<38% of card cost): that clogs 6/6 and hijacks pins!
						local pt_is_tiny_raw = (owned_real == 0) and (not o.is_boots_upgrade) and (not is_ach_any) and B.is_raw_component(pt.item) and (pt.price or 0) < 900
						local clogs_6th_slot = (owned_real == 0) and (not o.is_boots_upgrade) and (not is_ach_any) and (cur_cap >= cap - 1) and (pt.price or 0) < 1200
						local too_broke_new = (owned_real == 0) and (not o.is_boots_upgrade) and (not is_ach_any) and (not final_s) and money < need_all * 0.36 and (pt.price or 0) < 1200
						local pk = k .. ":p" .. tostring(pt.index)
						if B.spend_allowed(shop.strategy,o,money,pt.price) and (not pt_is_tiny_raw or pinned_step) and not clogs_6th_slot and not too_broke_new and not buyer.skip[pk] then
							local sc = (is_ach_r_pc and 4200 or 0)
								+ (ach_rp_pc and (ach_rp_sib_pc > 0 and 2600 or 1600) or 0)
								+ (is_save_card and 2600 or 0)
								+ (o.is_core and 2600 or 0)
								+ (o.pinned and 1200 or 0)
								+ owned_real * 1100 + owned_n * 400
								+ (o.mult or 0) * 800
								+ B.part_priority(pt) * 0.15
								- (need_all - money) * 0.10
							if not best_score or sc > best_score then
								best_offer, best_part, best_score = o, pt, sc
							end
						end
					end
				end
			end
			end
		end
	end
	return best_offer, best_part
end

-- Late-game 6/6 weak-slot swap: when sitting on large excess gold (e.g. 6.5k-27k+) with no direct upgrade available,
-- safely replace 1 dead orphaned raw component (e.g. Blade of Alacrity / Talisman of Evasion) or wrong-boot-branch
-- item (e.g. Drums alongside Arcane Boots) ONLY when a strong finished T3/T4 card (>= 3800g) is affordable right now.
local function route_replaceable(name,slot,cost,filled,card,offers,targets)
	if slot>=6 or filled~=0 or cost>2100 or B.wanted(name) or B.target_relic(name)
		or targets[name] or B.is_part_of(name,card.item,1) then return false end
	for _,o in ipairs(offers or {}) do
		if o.pinned and (o.item==name or B.is_part_of(name,o.item,1)) then return false end
	end
	return (name=="item_yasha" and (hero_key()=="oracle" or B.route_skip({item=name}))) or B.EARLY_JUNK[name] or (B.is_raw_component(name) and cost<=1600)
end

-- A successful order is only a request. Count a replacement after two
-- separate inventory reads including the backpack, stash and neutral slot.
local function sold(job)
	if not Entity.IsEntity(job.hero) or not Entity.IsAlive(job.hero) then return false end
	for slot=0,16 do
		local item=NPC.GetItemByIndex(job.hero,slot)
		if item and (item==job.item or Entity.GetIndex(item)==job.idx) then return false end
	end
	return true
end

function B.settle_sale(t)
	local job=buyer.sale
	if not job then return false end
	local valid=Heroes.GetLocal()==job.hero and buyer.visit==job.visit and t>=job.sent
	if valid and t<job.poll then return true end
	local confirmed=false
	if valid then
		job.poll=t+0.10
		local ok,gone=pcall(sold,job)
		if not ok or not gone then job.absent=nil
		elseif not job.absent then job.absent=t
		else confirmed=(job.changed or t-job.sent>=0.35) and t-job.absent>=0.09 end
		-- The first inventory sample can arrive after the ordinary timeout.
		-- Still require a second, independent absence before resuming purchases.
		if not confirmed and (t-job.sent<1.6 or (job.absent==t and t-job.sent<8)) then return true end
	end
	buyer.sale,buyer.plan_logged=nil,false
	shop.batch,shop.plan_tick,shop.next=nil,nil,0
	if confirmed then
		Log.Write("[Build] После команды продажи "..tostring(job.name).." #"..job.idx.." отсутствует в инвентаре")
		if job.spare then
			if buyer.direct_parts then buyer.direct_parts[job.idx]=nil end
			buyer.skip={}
		else
			buyer.swaps=(buyer.swaps or 0)+1
			buyer.next_swap_t=t+3
		end
		buyer.skip[job.card]=nil
	else
		buyer.sale_blocked=true
		Log.Write("[Build] Продажа не подтверждена. Замены приостановлены до следующего посещения лавки.")
	end
	return false
end

local function request_sale(player,hero,item,t,card,spare)
	local idx=Entity.GetIndex(item)
	if not idx or idx<=0 or buyer.sale or buyer.sale_blocked then return false end
	local order=Enum.UnitOrder and Enum.UnitOrder.DOTA_UNIT_ORDER_SELL_ITEM or 17
	local issuer=Enum.PlayerOrderIssuer and Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY or 3
	buyer.sale={hero=hero,item=item,name=Ability.GetName(item),idx=idx,visit=buyer.visit,sent=t,poll=t+0.10,card=card,spare=spare}
	local ok,sent=pcall(Player.PrepareUnitOrders,player,order,nil,Vector(0,0,0),item,issuer,hero,false,false,false,true,"dc_build")
	if ok and sent~=false then return true end
	buyer.sale,buyer.sale_blocked=nil,true
	return false
end

-- A ready-made limited offer does not consume components the way crafting does.
-- Save only the raw items present BEFORE that purchase. New parts are not leftovers.
function B.direct_parts(hero,parent)
	if not hero or not ui.sell_weak:Get() or not (ITEM_DATA[parent] and ITEM_DATA[parent].parts) or B.same_count(shop.counts or {},parent)>0 then return end
	local rows={}
	for slot=0,8 do
		local item=NPC.GetItemByIndex(hero,slot)
		local name=item and Ability.GetName(item)
		if name and B.is_raw_component(name) and B.is_cap_item(name,item) and not name:find("^item_recipe_")
			and B.is_part_of(name,parent) and not B.wanted(name) then
			local idx=Entity.GetIndex(item)
			if idx and idx>0 then rows[#rows+1]={hero=hero,item=item,idx=idx,name=name,parent=parent} end
		end
	end
	return rows
end

function B.spare_part(row,c,counts,offers)
	local p=c and c.six
	local name=row.name
	if not (p and p.flexible and p.required and counts) or B.same_count(counts,row.parent)<1
		or B.same_count(counts,name)<1 or B.same_count(p.required,name)>0 or B.wanted(name)
		or B.target_relic(name) or B.target_relic_part(name,counts) then return false end
	for _,o in ipairs(offers or {}) do
		if o.item and (B.same_item(name,o.item) or B.is_part_of(name,o.item)) then
			if o.manual_pin or (o.pinned and not B.plan_covered(c,o,counts)) then return false end
		end
	end
	for _,entry in ipairs(shop.picked or {}) do
		local o=entry.live or entry
		if o.item and (B.same_item(name,o.item) or B.is_part_of(name,o.item)) and not B.plan_covered(c,o,counts) then return false end
	end
	return true
end

function B.sell_spare_part(t)
	local rows=buyer.direct_parts
	if not rows or not next(rows) or not ui.sell_weak:Get() or buyer.sale_blocked or buyer.sale or buyer.active
		or buyer.socket or buyer.tool_job or B.pending_loose_move or (buyer.final and buyer.final.pending) then return false end
	local hero=Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then return false end
	local player=Players.GetLocal()
	if not player then return false end
	for idx,row in pairs(rows) do
		if hero~=row.hero or row.visit~=buyer.visit or not Entity.IsEntity(row.item) then
			rows[idx]=nil
		elseif B.spare_part(row,shop.strategy,shop.counts,shop.offers) then
			local slot,parent
			for i=0,8 do
				local item=NPC.GetItemByIndex(hero,i)
				if item and B.same_item(Ability.GetName(item),row.parent) then parent=true end
				if item==row.item and Entity.GetIndex(item)==idx and Ability.GetName(item)==row.name then slot=i end
			end
			if slot and parent and not (B.extract_locks and B.extract_locks[idx]) and not (B.socket_holds and B.socket_holds[idx]) then
				local lib=B.AUG or use("assets.dc_augments")
				local raw,_,sizes,ids=lib.read_affix_manager(B.game_mode())
				local empty=sizes[idx]~=nil and not next(ids[idx] or {}) and not next(raw[idx] or {})
				if empty and NPC.GetItemByIndex(hero,slot)==row.item then
					if request_sale(player,hero,row.item,t,row.parent,true) then
						Log.Write("[Build] Продаю лишнюю часть "..row.name.." после покупки "..row.parent)
						return true
					end
					return false
				end
			end
		end
	end
	return false
end

function B.try_swap_weak_slot(money, final_s, t)
	if buyer.sale or buyer.sale_blocked then return false end
	if not ui.sell_weak:Get() then return false end
	if buyer.tool_job or buyer.socket then return false end
	local relic_mode_on = ACH and ACH.relic_mode and ACH.relic_mode()
	local ctx=shop.strategy
	local targets=hero_key()=="oracle" and B.oracle_core or ctx and ctx.prof and ctx.prof.hero==hero_key() and ctx.targets
	local late=targets and B.is_late_shop() and not final_s and not relic_mode_on
	local min_gold = relic_mode_on and 2400 or (final_s and 4000 or (late and 3800 or 6500))
	if (money or 0) < min_gold then return false end
	local max_swaps = final_s and 3 or 2
	if (buyer.swaps or 0) >= max_swaps or t < (buyer.next_swap_t or 0) then return false end
	local st = shop.state
	local cap = B.max_items_cap()
	if not st or B.owned_cap_count(st) < cap then return false end
	-- Never swap while a ready, unskipped craftable recipe exists
	for _, cr in ipairs((shop.specials and shop.specials.crafts) or {}) do
		local ck = (cr.item or cr.kind or "?") .. ":" .. tostring(cr.slot or cr.index or 0)
			if not cr.defer and not buyer.skip[ck] and cr.cost and cr.cost >= 0 and money >= cr.cost and not buyer.craft_disabled then
			return false
		end
	end
	local hero = Heroes.GetLocal()
	local player = Players and Players.GetLocal and Players.GetLocal() or nil
	if not (hero and player and Entity.IsAlive(hero)) then return false end

	-- 1) Confirm a strong, affordable T3/T4 replacement card (or uncollected achievement relic!) is actually on screen
	local best_card, best_cs = nil, -math.huge
	local free_now = B.free_total_slots()
	for _, o in ipairs(shop.offers or {}) do
		local k = (o.item or "?") .. ":" .. tostring(o.slot or 0)
		if not o.defer and B.plan_allows(shop.strategy,o) and not B.route_blocked(shop.strategy,o,shop.counts) and o.item and o.parts and o.slot ~= nil and not buyer.skip[k]
			and not B.NEVER_BUY[o.item] and not B.EARLY_JUNK[o.item]
			and not (B.REMOVED_742 and B.REMOVED_742[o.item])
			and not already_owned(o) then
			local od = ITEM_DATA[o.item]
			local is_ach_r = B.target_relic(o.item) and (o.aug_fit ~= "curse")
			local is_dup_boot = (not is_ach_r) and od and od.boots == true and B.owned_boot_branch(shop.counts) ~= nil
			local need_g = math.max(o.cost or 0, o.parts_sum or 0)
			local full_c = B.item_cost(o.item, need_g)
			local mult = o.mult or 0
			local curse_bad = (o.aug_fit == "curse") and not o.is_core
			local route_upgrade=late and targets[o.item] and mult>=1.05 and o.aug_fit~="curse"
				and not B.purchase_block(o.item) and not B.excluded(o.item) and (shop.state.free or 0)==0
			local qual_ok = is_ach_r or (full_c >= 3800 and mult >= (final_s and 0.95 or 1.05)
				and (money >= (final_s and 4000 or 6500) or route_upgrade))
			if B.spend_allowed(ctx,o,money,need_g) and (not is_dup_boot) and (not curse_bad) and qual_ok and need_g > 0 and money >= need_g and B.all_parts_buyable(o) then
				local _, _, _, non_rec_miss = B.card_part_counts(o)
				local req_slots = math.max(1, non_rec_miss or 1)
				if (free_now + 1) >= req_slots then
					local sc = full_c * math.max(mult, 0.85) + (o.is_core and 1800 or 0) + (is_ach_r and 6500 or 0)
					if sc > best_cs then best_card, best_cs = o, sc end
				end
			end
		end
	end
	if not best_card then return false end
	-- A blocked aura or an unavailable first component cannot replace the
	-- victim. Check before extracting, pinning or selling anything.
	local first=B.next_unowned_part(best_card)
	if not first or B.purchase_block(best_card.item,true) or B.purchase_block(first.item,true) then return false end
	local new_c = B.item_cost(best_card.item, best_card.cost or 0)
	local route_swap=late and targets[best_card.item] and best_card.aug_fit~="curse"
	if route_swap then
		for _,part in ipairs(best_card.parts) do
			if not part.owned and (not part.item or B.purchase_block(part.item,true) or B.excluded(part.item)) then return false end
		end
	end
	local swapping_for_relic = B.target_relic(best_card.item)

	-- 2) Count filled sockets & max augment rarity per slot (never throw away heavily-socketed core items;
	--    extract valuable augments with Extract Tool before selling when available!)
	local filled_by_slot, max_rar_by_slot, occupied = {}, {}, {}
	local aug_lib=B.AUG or use("assets.dc_augments")
	local _,_,counts,ids=aug_lib.read_affix_manager(B.game_mode())
	local function confirmed_other_item(job)
		if not job then return true end
		for other=0,8 do
			local it=NPC.GetItemByIndex(hero,other)
			local idx=it and Entity.GetIndex(it)
			if idx and idx~=job.item_idx then
				for _,aff in pairs(ids[idx] or {}) do
					if aff==job.aff_idx then return true end
				end
			end
		end
		return false
	end
	local gview = B.read_grid and B.read_grid(true) or nil
	if gview and gview.cells then
		for _, cell in ipairs(gview.cells) do
			if cell.slot ~= nil then
				local f, mr = 0, 0
				for _, sock in ipairs(cell.sockets or {}) do
					if not sock.empty then
						f = f + 1
						local r = sock.rarity or 99
						if r > mr then mr,occupied[cell.slot] = r,sock end
					end
				end
				filled_by_slot[cell.slot] = f
				max_rar_by_slot[cell.slot] = mr
			end
		end
	end

	-- 3) Pick the weakest replaceable victim slot (0..8)
	local cur_rnd = B.current_round and B.current_round() or 0
	local endgame_swap = (final_s or cur_rnd >= 11) and money >= 7500
	local boot_br = B.owned_boot_branch(shop.counts)
	local victim, victim_nm, victim_c, victim_pri, victim_slot = nil, nil, 0, -math.huge, nil
	for slot = 0, 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		if it then
			local nm = Ability.GetName(it)
			if nm and B.is_cap_item(nm, it) then
				local d = ITEM_DATA[nm]
				local is_boot = d and d.boots == true
				local ok_c, ic = pcall(Item.GetCost, it)
				local oc = B.item_cost(nm, (ok_c and tonumber(ic)) or 1500)
				local used_by_card = B.is_part_of and B.is_part_of(nm, best_card.item, 1)
				local idx=Entity.GetIndex(it)
				local lock=B.extract_locks and B.extract_locks[idx]
				if lock and confirmed_other_item(lock) then B.extract_locks[idx],lock=nil,nil end
				local filled=filled_by_slot[slot]
				if filled==nil then filled=counts[idx]==0 and 0 or 99 end
				if lock or (filled==0 and ids[idx] and next(ids[idx])) then filled=99 end
				local max_victim_c = swapping_for_relic and 2900 or (endgame_swap and 3600 or (final_s and 2900 or 2400))
				if (not is_boot) and (not used_by_card) and oc < max_victim_c and filled <= 1
					and not B.plan_keep(ctx,nm,shop.counts,shop.offers) then
					local wrong_boot = B.is_wrong_boot_sibling(nm, boot_br, shop.counts)
					local dup_base = B.has_finished_parent_of and (B.has_finished_parent_of(nm, shop.counts) ~= nil)
					local is_raw = B.is_raw_component(nm)
					local is_junk = B.EARLY_JUNK[nm] == true
					local pri = nil
					if route_swap then
						if route_replaceable(nm,slot,oc,filled,best_card,shop.offers,targets) and new_c>=oc+1800
							and not (Item.IsCombineLocked and Item.IsCombineLocked(it)) then
							pri=4800-oc
						end
					elseif (wrong_boot or dup_base) and (new_c >= 3800 or swapping_for_relic) then
						pri = 5000 - filled * 800 - oc
					elseif (is_raw or is_junk) and oc <= 1500 and filled == 0 then
						pri = 4200 - oc
					elseif swapping_for_relic and slot >= 6 and filled == 0 then
						pri = 3600 - oc
					elseif (is_raw or is_junk) and oc <= 1400 and filled == 1 and money >= 9000 and new_c >= oc + 3000 then
						pri = 3000 - oc
					elseif endgame_swap and oc <= 3400 and filled <= 1 and (best_card.mult or 0) >= 1.12 and new_c >= oc + 1600 then
						pri = 2600 - filled * 500 - oc
					elseif filled == 0 and oc <= (final_s and 2850 or 1950) and ((best_card.mult or 0) >= (final_s and 0.95 or 1.15) or swapping_for_relic)
						and (new_c >= math.max(4000, oc + 1400) or swapping_for_relic)
						and ((final_s and money >= 4000) or money >= 11000 or swapping_for_relic) then
						pri = 2200 - oc
					end
					if pri and pri > victim_pri then
						victim, victim_nm, victim_c, victim_pri, victim_slot = it, nm, oc, pri, slot
					end
				end
			end
		end
	end
	if not victim then return false end

	-- Phase 5: If the victim slot holds a valuable augment (rarity >= 3) and Extract Tool is offered in shop LTO,
	-- buy & extract the augment safely BEFORE selling the item so nothing valuable is ever lost!
	local v_filled = victim_slot ~= nil and (filled_by_slot[victim_slot] or 0) or 0
	local v_mrar = victim_slot ~= nil and (max_rar_by_slot[victim_slot] or 0) or 0
	if v_filled > 0 and v_mrar >= 3 then
		local item_idx=Entity.GetIndex(victim)
		local socket=occupied[victim_slot]
		local aff_idx=socket and ids[item_idx] and ids[item_idx][socket.index]
		if not aff_idx or v_mrar==99 or not (shop.specials and shop.specials.offers) then return false end
		local dest=B.extract_destination(hero,item_idx,gview,counts,ids)
		if not dest then return false end
		for _, lto in ipairs(shop.specials.offers) do
			if lto.item == "item_dark_carnival_socket_tool_extract" and lto.price and B.spend_allowed(ctx,lto,money,lto.price) and B.spend_allowed(ctx,best_card,money-lto.price,math.max(best_card.cost or 0,best_card.parts_sum or 0)) and money >= lto.price + math.max(best_card.cost or 0,best_card.parts_sum or 0) then
				if ui.auto_pin and ui.auto_pin:Get() and not best_card.pinned and best_card.slot ~= nil then
					if B.send_lock_item(best_card.slot, best_card.item, true) then best_card.pinned = true end
				end
				if lto.panel and lto.panel:IsValid() then
					if not click(B.BUY_ROW_JS,lto.panel) then return false end
					B.extract_locks=B.extract_locks or {}
					B.extract_locks[item_idx]={item_idx=item_idx,aff_idx=aff_idx}
					buyer.tool_job = {
						tool = "item_dark_carnival_socket_tool_extract",
						extract_slot = victim_slot,
						item_idx=item_idx, aff_idx=aff_idx, socket_idx=socket.index, expected_rarity=v_mrar,
						before_aff = affix_set(),
						started = t,
						until_t = t + 4.5,
					}
					buyer.next_swap_t = t + 4.0
					Log.Write(string.format("[Build] Покупаю Extract Tool перед продажей %s (сохраняем примочку r=%d)!",
						(victim_nm or "?"):gsub("^item_", ""), math.floor(v_mrar)))
					return true
				end
			end
		end
		return false -- No safe extraction available. Never fall through to selling.
	end

	-- Pin the replacement card first so nothing can lose it across the brief sell beat
	if ui.auto_pin and ui.auto_pin:Get() and not best_card.pinned and best_card.slot ~= nil then
		if B.send_lock_item(best_card.slot, best_card.item, true) then best_card.pinned = true end
	end
	local card=(best_card.item or "?")..":"..tostring(best_card.slot or 0)
	if request_sale(player,hero,victim,t,card) then
		Log.Write(string.format("[Build] Замена слабого слота: продаём %s (%dg) ради %s (%dg, gold=%d)",
			(victim_nm or "?"):gsub("^item_", ""), math.floor(victim_c),
			best_card.item:gsub("^item_", ""), math.floor(new_c), math.floor(money)))
		return true
	end
	return false
end

-- Closing the window and returning to the same shop does not refill its budget.
function B.reroll_visit(round,hero,t)
	local prev=buyer.reroll_round
	-- During an NPC dialog refresh the stage or hero may be temporarily
	-- unavailable. Only a known transition grants another shopping budget.
	if not prev or (hero and prev.hero and prev.hero~=hero) or t<prev.t
		or (round>0 and prev.round>0 and prev.round~=round) then
		buyer.rerolls,buyer.free_rerolls,buyer.reroll_spent,buyer.visit_money=0,0,0,nil
		buyer.reroll_blocked,buyer.paid_chain,buyer.deferred_buy=false,0,false
		buyer.cleanse_paid={}
	elseif buyer.reroll_wait then
		-- An interrupted click has no receipt. Do not retry on reopening.
		buyer.reroll_blocked=true
	end
	buyer.reroll_wait=nil
	buyer.reroll_round={round=round>0 and round or (prev and prev.round or 0),hero=hero or (prev and prev.hero),t=t}
	B.shop_rerolls_done=buyer.rerolls or 0
end

-- Called only after buying and pin management. A locked card will survive a roll.
local function underbuilt(money)
	local st=shop.state
	local slots=ui.roll_priority:Get()==2 and 1 or 2
	return money>=3500 and st and (st.free or 0)>=slots and B.owned_cap_count(st)<B.max_items_cap()
end

local function free_search(sp,st,can_socket,search_build)
	local c=shop.strategy or {}
	local open=false
	for _,o in ipairs(shop.offers or {}) do
		local id=o.item
		if not id then return false end
		if not o.pinned then
			open=true
			if not B.excluded(id) and not B.is_banned_item(id,shop.view) and not already_owned(o) then
				if B.wanted(id) or B.target_relic(id) or o.is_ach_relic or o.is_ach_relic_part then return false end
				-- At a large balance the planner already passed on generic cards.
				-- Preserve specific build goals and unfinished upgrades, even if too expensive.
				if not o.defer and B.plan_allows(c,o) and o.aug_fit~="curse" and not B.route_blocked(c,o,shop.counts)
					and (B.plan_rank(c,o)>0 or ((not c.six or not c.six.strict) and (o.is_core or o.is_upgrade)) or id==c.finish or (not c.six and c.targets and c.targets[id])
						or (buyer.crafted_items and buyer.crafted_items[id])
						or (not search_build and (o.mult or 0)>=1)) then return false end
			end
		end
	end
	if not sp.aug_pinned and can_socket then
		for _,sc in ipairs(sp.scrolls or {}) do
			if not sc.is_curse and B.scroll_fits(sc,st) and (sc.top_scroll
				or (sc.extra_charge and (st.sabre_socket or 0)>0)) then return false end
		end
	end
	return open
end

-- Shared by planning and by the last live check before activating the button.
function B.roll_enabled(cost,money)
	if not ui.auto_reroll:Get() or buyer.reroll_blocked or buyer.reroll_wait then return false,"выключено или нет подтверждения" end
	if type(cost)~="number" or cost<0 or cost>money then return false,"цена" end
	if math.max(1,B.current_round())<ui.roll_round:Get() then return false,"ранний этап" end
	if money<ui.roll_gold:Get() then return false,"порог баланса" end
	if cost==0 then return (buyer.free_rerolls or 0)<6,"лимит бесплатных" end
	local mode=ui.roll_payment:Get()
	local final=B.is_final_shop()
	if mode~=2 and not (mode==1 and final) then return false,"платные запрещены" end
	if not final and (buyer.paid_chain or 0)>=2 then return false,"две платные замены без покупки" end
	if money-cost<ui.roll_reserve:Get() then return false,"резерв на закупку" end
	local start=buyer.visit_money or money
	local budget=final and math.min(2400,math.floor(start*0.25)) or math.max(500,start*0.14)
	if (buyer.reroll_spent or 0)+cost>budget or (final and (buyer.rerolls or 0)>=6) then return false,"лимит за этап" end
	return true
end

function B.search_before_purchase(p,money)
	local c=shop.strategy
	local a=c and c.prof and c.prof.bias
	local priority=ui.roll_priority:Get()
	local sp=shop.specials
	if priority==0 or buyer.deferred_buy or not (a and a.meta and sp and sp.reroll_ready and B.roll_enabled(sp.reroll,money))
		or c.spike or shop.save_target or p.pinned or p.signature_aug or p.top_scroll or TOOL_GOLD[p.item]
		or not underbuilt(money) then return false end
	if sp.reroll>0 and (priority<2 or money-sp.reroll<(p.price or p.cost or 0)) then return false end
	if priority==2 and p.kind=="scroll" then return not p.extra_charge and not sp.aug_pinned end
	if not p.item or (p.kind and p.kind~="offer") or (p.cost or 0)<money*0.60
		or not B.is_cap_item(p.item) or p.pinned or p.is_upgrade or p.is_boots_upgrade or p.is_ach_relic
		or p.is_ach_relic_part or p.is_good_souvenir or p.signature_aug or p.strategy=="dodge"
		or p.item=="item_cyclone" or p.item=="item_wind_waker" or B.wanted(p.item)
		or p.item==c.finish or (ITEM_DATA[p.item] or {}).boots then return false end
	if c.six then
		if B.plan_rank(c,p)>0 then return false end
	else
		for _,id in ipairs(a.meta.items) do
			if id==p.item or B.is_part_of(p.item,id) then return false end
		end
	end
	for _,o in ipairs(shop.picked or {}) do
		local item=(o.live or o).item
		if item and ((c.six and c.six.by[item]) or (not c.six and a.meta_index[item])) then return false end
	end
	return true
end

function B.can_reroll(money, life, want_max_life)
	if not (ui.auto_reroll and ui.auto_reroll:Get()) then return false, nil end
	if buyer.reroll_blocked or shop.unread or not (shop.offers and shop.offers[1]) then return false, nil end
	local final_s = B.is_final_shop()
	local counts = shop.counts or {}
	-- NEVER reroll past an affordable, buyable pinned card (prevents rolling around the 6th pinned item!)
	for _, o in ipairs(shop.offers or {}) do
		if not o.defer and o.pinned and o.item and o.parts and o.slot ~= nil and not B.NEVER_BUY[o.item]
			and B.plan_allows(shop.strategy,o) and not B.route_blocked(shop.strategy,o,shop.counts) then
			local k = (o.item or "?") .. ":" .. tostring(o.slot or 0)
			if not buyer.skip[k] and not already_owned(o) then
				local need_g = math.max(o.cost or 0, o.parts_sum or 0)
				local owned_all = math.max(B.card_part_counts(o), B.effective_owned_parts(o, counts))
				local has_pair = B.owned_pair_upgrade(o.item, counts, shop.view) ~= nil
				if need_g > 0 and money >= need_g and ((o.mult or 0) >= 0.80 or o.is_ach_relic or o.is_ach_relic_part)
					and B.cap_allows(o.item, owned_all, shop.state, o.is_core, o.cost, has_pair, true)
					and B.all_parts_buyable(o) and B.slots_can_fit(o) then
					return false, nil
				end
			end
		end
	end
	-- Only block reroll for save_target when it is an unpinned card (and never in the final pre-boss shop)
	if not final_s and shop.save_target and shop.save_target.kind ~= "craft" and not shop.save_target.pinned then
		return false, nil
	end
	local sp = shop.specials
	if not (sp and sp.reroll_ready and sp.reroll ~= nil and sp.reroll_panel and sp.reroll_panel:IsValid()) then
		return false, nil
	end
	local cost = sp.reroll
	if not B.roll_enabled(cost,money) then return false,nil end
	if not final_s and ui.roll_payment:Get()==0 and shop.save_target and not shop.save_target.pinned then return false,nil end
	local st = shop.state
	local cap_n = B.owned_cap_count(st)
	local phase = B.build_phase(st, shop.view)
	local paid = buyer.rerolls or 0
	local has_open_sockets = st and (st.empty_sockets or 0) > 0 and not (B.sockets_full_sig and B.sockets_full_sig == B.socket_signature())
	-- Count pinned vs unpinned item offers and total gold still needed for pinned cards!
	local pinned_offers, unpinned_offers, pinned_need = 0, 0, 0
	local has_good_unpinned = false
	for _, o in ipairs(shop.offers or {}) do
		if o.item then
			if o.pinned then
				pinned_offers = pinned_offers + 1
				pinned_need = pinned_need + math.max(o.cost or 0, o.parts_sum or 0)
			else
				unpinned_offers = unpinned_offers + 1
				if not o.defer and B.plan_allows(shop.strategy,o) and (B.plan_rank(shop.strategy,o)>0 or o.is_core or (o.mult or 0) >= 1.00) and o.aug_fit ~= "curse" and not already_owned(o) then
					has_good_unpinned = true
				end
			end
		end
	end
	local aug_pinned = sp.aug_pinned == true
	if cost == 0 then
		if (buyer.free_rerolls or 0) >= 6 then return false, nil end
		local search_build=not final_s and underbuilt(money)
		if not final_s and (ui.roll_payment:Get()==0 or search_build) then
			if free_search(sp,st,has_open_sockets,search_build) then return true,0 end
			return false,nil
		end
		-- Skip even a free reroll if literally every item slot AND augments are pinned (or no open sockets)
		if unpinned_offers == 0 and (aug_pinned or not has_open_sockets) then return false, nil end
		if final_s then return true,0 end
		local any_buyable_now = false
		for _, o in ipairs(shop.offers or {}) do
			if o.item and not o.pinned then
				local need = math.max(o.cost or 0, o.parts_sum or 0)
				if o.defer or (need > 0 and money >= need) then any_buyable_now = true break end
			end
		end
		local aug_use = has_open_sockets and not aug_pinned
		if not any_buyable_now and not aug_use then return false, nil end
		-- Don't burn a free reroll when 2+ cards are already pinned and only 0-1 unpinned slot exists (unless hunting scrolls in affixes phase)
		if pinned_offers >= 2 and unpinned_offers <= 1 and not (phase == "affixes" and aug_use) then
			return false, nil
		end
		-- Don't roll away a genuinely strong unpinned card just to use a free reroll
		if has_good_unpinned and not final_s then return false, nil end
		return true, 0
	end
	-- Paid reroll budget: per-visit spend cap + never dip into the gold reserved for a hearts purchase we want.
	buyer.visit_money = buyer.visit_money or money
	local reserve = 0
	if life and life.price and not buyer.life_blocked and B.want_life_priority(life) and B.spend_allowed(shop.strategy,life,money,life.price) then reserve = life.price end
	if not final_s and shop.strategy and shop.strategy.six then
		local p=shop.strategy.six
		reserve=reserve+math.max(p.reserve or 0,p.finish and p.finish.amount or 0)
	end
	if (money - cost) < reserve then
		return false, nil
	end
	-- Hard low-gold floor: NEVER blow last gold on a paid reroll when we can't afford anything after!
	if (not final_s and (money < 1200 or (money - cost) < 750))
		or (final_s and (money < 650 or (money - cost) < 400)) then
		return false, nil
	end
	-- If 2+ item cards are ALREADY pinned (even in a 4-card shop!), stop burning paid reroll gold!
	-- Every gold spent rolling delays buying the 2-3 core items we ALREADY found and pinned.
	if unpinned_offers == 0 then
		if not (has_open_sockets and not aug_pinned and money >= (final_s and 1800 or 3600)) then
			return false, nil
		end
	elseif pinned_offers >= 2 then
		local hunting_scroll = phase == "affixes" and has_open_sockets and not aug_pinned and money >= 3200
		local rich_surplus = (final_s and money >= 1800)
			or (money >= math.max(7000, pinned_need + 2200) and (money - cost) >= 3500)
		if not hunting_scroll and not rich_surplus then
			return false, nil
		end
	end
	-- NEVER waste paid reroll gold while a ready "CRAFTABLE FROM INVENTORY" recipe is waiting to be combined!
	if not final_s then
		for _, cr in ipairs(sp.crafts or {}) do
			if not cr.defer and B.plan_allows(shop.strategy,cr) and not covered(cr) and cr.cost and cr.cost > 0 and money < cr.cost + 900 then
				return false, nil
			end
		end
		-- If we have a pinned save_target, protect gold once we're >=45% of the way (or within 1200g) to buying it!
		if shop.save_target and shop.save_target.cost and shop.save_target.cost > money then
			local gap = shop.save_target.cost - money
			if gap <= 1200 or (money >= shop.save_target.cost * 0.45 and money < 6000) then
				return false, nil
			end
		end
		-- Only protect gold for a LAST missing life (filled <= 1) when lives policy actually wants it & close to affording!
		local last_life = want_max_life and life and (life.filled or 0) <= 1
		if last_life and life.price and money < life.price
			and money >= life.price * 0.72 and (life.price - money) <= 1100 then
			return false, nil
		end
	end
	-- Apply phase-specific floors after checking the round budget.
	if final_s then
		if money >= 650 and cost <= money * 0.45 and money - cost >= 400 then
			return true, cost
		end
		return false, nil
	end
	if phase == "affixes" and has_open_sockets then
		local max_ap = money >= 9000 and 8 or 4
		if money >= 1600 and paid < max_ap and cost <= math.min(900, money * 0.16) and (money - cost) >= 900 then
			return true, cost
		end
		if money < 2400 then return false, nil end
	elseif cap_n >= B.max_items_cap() and money < 2400 then
		return false, nil
	end
	if st and (st.free or 0) <= 0 and (st.bp_free or 0) <= 0 and phase ~= "affixes" and money < 4200 then
		return false, nil
	end
	-- Achievement Relic / Souvenir hunt reroll: when farming missing relics with surplus gold & < 2 pins, roll to find them!
	if ACH and ACH.relic_mode and ACH.relic_mode() and pinned_offers < 2 and unpinned_offers >= 2 then
		local has_relic_shown = false
		for _, o in ipairs(shop.offers or {}) do
			if o.is_ach_relic then has_relic_shown = true break end
		end
		if not has_relic_shown and money >= 2600 and paid < 5 and cost <= math.min(600, money * 0.14) and (money - cost) >= 1800 then
			return true, cost
		end
	end
	-- Detect completely weak / off-build / cursed shop (worth an affordable early reroll!)
	local all_weak = unpinned_offers >= 2
	for _, o in ipairs(shop.offers or {}) do
		if not o.pinned and (o.is_core or (o.mult or 0) >= 0.96) and o.aug_fit ~= "curse" then
			all_weak = false
			break
		end
	end
	-- A paid reroll only makes sense when the current offers are really bad (nothing core / strong to roll around)
	if money < 11000 and not all_weak then return false, nil end
	if money >= 18000 then
		if paid < 12 and cost <= math.min(2400, money * 0.12) and (money - cost) >= 6500 then return true, cost end
	elseif money >= 11000 then
		if paid < 8 and cost <= math.min(1600, money * 0.14) and (money - cost) >= 4800 then return true, cost end
	elseif money >= 7000 then
		if paid < 6 and cost <= math.min(1200, money * 0.16) and (money - cost) >= 3400 then return true, cost end
	elseif money >= 4500 then
		if paid < 4 and cost <= math.min(800, money * 0.14) and (money - cost) >= 2600 then return true, cost end
	elseif money >= 2800 then
		if paid < 3 and cost <= math.min(500, money * 0.13) and (money - cost) >= 1700 then return true, cost end
	elseif money >= 1400 and unpinned_offers >= 2 and (all_weak or (st and (st.real_items or 0) <= 2)) then
		local max_p = all_weak and 2 or 1
		if paid < max_p and cost <= math.min(220, money * 0.12) and (money - cost) >= 1000 then return true, cost end
	end
	return false, nil
end

function B.trigger_reroll(way,cost)
	local panel = shop.specials and shop.specials.reroll_panel
	if way~=1 or not panel or not panel:IsValid() or shop.unread or not (shop.offers and shop.offers[1]) then return false end
	local money=gold()
	if not B.roll_enabled(cost,money) then return false end
	if cost==0 then
		if not B.live_free_roll(panel,shop.specials.free_left) then return false end
	else
		local now={}
		B.read_reroll(now)
		if not now.reroll_ready or now.reroll~=cost or now.reroll_panel~=panel then return false end
	end
	return click(B.REROLL_JS_1,panel)
end

-- JS helpers for socket picker (InventoryAugmentGrid):
-- 1) Click the exact socket panel directly (works for starting augments even without affix diff!)
B.CLICK_SOCKET_JS = [[
try {
  var p = $.GetContextPanel();
  if (p && p.IsValid && p.IsValid() && p.visible !== false && p.enabled !== false && p.BHasClass("EmptySocket")) {
    var target = p;
    var pt = p.paneltype || '';
    if (pt !== 'Button' && pt !== 'TextButton' && p.GetChildCount) {
      var n = p.GetChildCount();
      for (var i = 0; i < n; i++) {
        var ch = p.GetChild(i);
        if (ch && ch.visible !== false && (ch.paneltype === 'Button' || ch.paneltype === 'TextButton')) {
          target = ch; break;
        }
      }
    }
    $.DispatchEvent('Activated', target, 'mouse');
  }
} catch (e) {}
]]
B.CLICK_TOOL_JS=(B.CLICK_SOCKET_JS:gsub('p%.BHasClass%("EmptySocket"%)','!p.BHasClass("EmptySocket") && !p.BHasClass("Disabled")'))
-- 2) Close the InventoryAugmentGrid prompt ("Choose a socket to apply this augment to") after placing an augment
B.CLOSE_GRID_JS = [[
try {
  var grid = $.GetContextPanel();
  if (grid && grid.IsValid && grid.IsValid()) {
    var closed = false;
    var ids = ['CloseButton', 'CancelButton', 'ExitButton', 'DismissButton', 'Close'];
    for (var i = 0; i < ids.length; i++) {
      var b = grid.FindChildTraverse ? grid.FindChildTraverse(ids[i]) : null;
      if (b && b.IsValid && b.IsValid() && b.visible !== false && b.enabled !== false) {
        $.DispatchEvent('Activated', b, 'mouse');
        closed = true;
        break;
      }
    }
    if (!closed) {
      var gp = grid.GetParent ? grid.GetParent() : null;
      var searchRoot = gp || grid;
      var gr = grid.GetPositionWithinWindow ? grid.GetPositionWithinWindow() : {x: 0, y: 0};
      var gw = grid.actuallayoutwidth || 0;
      var bestBtn = null, bestScore = -1e9;
      var walk = function(p, d) {
        if (!p || d > 4 || p.visible === false) return;
        var pid = (p.id || '').toLowerCase();
        var pt = p.paneltype || '';
        if (pid === 'inventorygrid') return;
        if ((pt === 'Button' || pt === 'TextButton') || pid.indexOf('close') !== -1 || pid.indexOf('cancel') !== -1) {
          var pw = p.actuallayoutwidth || 0, ph = p.actuallayoutheight || 0;
          if (pw >= 16 && pw <= 88 && ph >= 16 && ph <= 88 && p.enabled !== false) {
            var pos = p.GetPositionWithinWindow ? p.GetPositionWithinWindow() : {x: 0, y: 0};
            var isClose = (pid.indexOf('close') !== -1 || pid.indexOf('cancel') !== -1) ? 5000 : 0;
            var sc = isClose + (pos.x - gr.x) - (pos.y - gr.y) * 2;
            if (isClose > 0 || (gw > 200 && pos.x >= gr.x + gw * 0.72 && pos.y <= gr.y + 120)) {
              if (sc > bestScore) { bestScore = sc; bestBtn = p; }
            }
          }
        }
        var n = p.GetChildCount ? p.GetChildCount() : 0;
        for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
      };
      walk(grid, 0);
      if (!bestBtn && searchRoot !== grid) walk(searchRoot, 0);
      if (bestBtn) {
        $.DispatchEvent('Activated', bestBtn, 'mouse');
        closed = true;
      }
    }
    if (!closed) {
      try { $.DispatchEvent('Cancel', grid); } catch (e2) {}
      try { $.DispatchEvent('UIPopupButtonClicked', grid); } catch (e3) {}
    }
  }
} catch (e) {}
]]

B.HIDE_GRID_JS = [[
try {
  var grid = $.GetContextPanel();
  if (grid && grid.IsValid && grid.IsValid() && grid.BHasClass && grid.BHasClass('ShowGrid')) {
    grid.RemoveClass('ShowGrid');
  }
} catch (e) {}
]]

-- 3) Only click an explicitly identified pending augment control.
-- (IMPORTANT: scan ALL of DotaHud, NOT CustomUIRoot — official Valve Dark Carnival HUD sits under HUDElements/DarkCarnivalGameHUD!)
B.OPEN_LOOSE_AUG_JS = [[
(function(){
try {
  var hud = $.GetContextPanel();
  if (!hud || !hud.IsValid || !hud.IsValid()) return;
  var best = null;
  var skipId = function(id) {
    return id === 'inventoryaugmentgrid' || id === 'darkcarnivalshop' || id === 'shoppanel'
      || id === 'basicitemscontainer' || id === 'enchantmentscrollscontainer'
      || id === 'limitedtimeofferscontainer' || id === 'npcdialogpanel'
      || id === 'minimap_container' || id === 'minimap_block'
      || id === 'inventory_list_container' || id === 'inventory_backpack_list'
      || id === 'inventory_tpscroll_container' || id === 'inventory_neutral_slot_container'
      || id === 'abilities' || id === 'ability_list' || id === 'scoreboard'
      || id === 'topbar' || id === 'killcam' || id === 'shop' || id === 'quickbuy'
      || id === 'combat_events' || id === 'hudchat' || id === 'shop_launcher_block';
  };
  // The permanent "All augments" button also has a gear icon.
  // Never infer a loose pickup from size, screen position or icon alone.
  var walk = function(p, d) {
    if (best || !p || d > 13 || p.visible === false || p.enabled === false || p.actualopacity <= 0.05) return;
    var id = (p.id || '').toLowerCase().replace(/[-_]/g,'');
    if (skipId((p.id || '').toLowerCase()) || /allaugment|allaffix|augmentall|affixall|affixviewer|augmentviewer|backpack|stash|library|collection|overview|inventoryslot/.test(id)) return;
    var cls = function(k) { return p.BHasClass && p.BHasClass(k); };
    if (cls('Hidden') || cls('Collapsed') || cls('Empty') || cls('EmptySocket') || cls('AllAugments') || cls('AugmentBackpack')) return;
    if ((p.paneltype === 'Button' || p.paneltype === 'TextButton') &&
        (/^(loose|pending|unassigned|queued|free)(augment|affix)(button|pickup|slot)?[0-9]*$/.test(id)
        || cls('LooseAugment') || cls('PendingAugment') || cls('UnassignedAugment'))) {
      best=p;
      return;
    }
    var n = p.GetChildCount ? p.GetChildCount() : 0;
    for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
  };
  walk(hud, 0);
  if (best) {
    $.DispatchEvent('Activated', best, 'mouse');
  }
} catch (e) {}
})();
]]

function B.schedule_close_grid(t, delay)
	B.close_grid_plan = {at = (t or os.clock()) + (delay or 0.35), tries = 0}
end

function B.close_socket_grid(force_hide)
	local grid = find("InventoryAugmentGrid")
	if not grid then return false end
	local ok_v, val = pcall(grid.IsValid, grid)
	if not (ok_v and val) then return false end
	if not grid_open() then return true end
	-- While the shop is open, NEVER run CLOSE_GRID_JS (it clicks parent CloseButton / dispatches Cancel,
	-- which closes the shop dialog itself!). Soft-hide the ShowGrid class instead.
	if shop_open() then
		pcall(Engine.RunScript, B.HIDE_GRID_JS, grid)
	else
		pcall(Engine.RunScript, B.CLOSE_GRID_JS, grid)
		if force_hide then
			pcall(Engine.RunScript, B.HIDE_GRID_JS, grid)
		end
	end
	sockets.next = 0
	return true
end

function B.tick_close_grid()
	local plan = B.close_grid_plan
	if not plan then return end
	local t = os.clock()
	if not grid_open() then
		B.close_grid_plan = nil
		sockets.view = nil
		return
	end
	if t < plan.at then return end
	plan.tries = (plan.tries or 0) + 1
	B.close_socket_grid(plan.tries >= 3)
	if plan.tries >= 4 then
		B.close_grid_plan = nil
	else
		plan.at = t + 0.45
	end
end

-- The global list can also gain an ally's augment on the same frame.
-- Match the ability stem and reject ambiguous batches instead of taking
-- the first entity in the hash iteration order.
-- Keep exact entity names for purchases. Normalize only the icon/skill comparison.
local icons={
	largo_song_fight_song="largo_fight_song",largo_song_good_vibrations="largo_healing_song",
	largo_song_double_time="largo_double_time",troll_warlord_whirling_axes_melee="troll_warlord_whirling_axes",
	troll_warlord_whirling_axes_ranged="troll_warlord_whirling_axes",tiny_grow="event_npc_tiny_grow",
	tubby_grow="event_npc_tiny_grow",zappy_spell_amp="event_npc_zappy_spell_amp",
	doozy_item_extra_charge="item_extra_charge",doozy_universal_amplifier="support_all",
}
local function skill_key(name)
	local key=(name or ""):lower():gsub("^item_dark_carnival_affix_",""):gsub("^dark_carnival_affix_","")
		:gsub("^item_dark_carnival_relic_","relic_"):gsub("_dc$",""):gsub("_dc_","_")
		:gsub("^hoodwink_bushwack%f[%A]","hoodwink_bushwhack")
	return icons[key] or key
end

local function matches_skill(ability,name)
	local want,key=skill_key(ability),skill_key(name)
	if want=="" then return false end
	if key==want then return true end
	if want=="keeper_of_the_light_spirit_form" and key:find("^keeper_of_the_light_spirit_form_illuminate_") then return false end
	return not ability:lower():find("dark_carnival_affix_",1,true) and not want:find("^item_")
		and key:sub(1,#want+1)==want.."_"
end

-- A paid scroll can arrive alongside another variant of the same
-- ability. Only disambiguate confirmed local items, and only on a
-- unique, recognised stat. Unknown or compound variants stay pending.
local scroll_stats={
	damage={"DAMAGE","УРОН"},radius={"RADIUS","РАДИУС"},width={"WIDTH","ШИРИН"},
	level={"LEVEL","УРОВ"},additional_charges={"CHARGE","ЗАРЯД"},
	abilitycooldown_abilitymanacost={"COOLDOWN","ПЕРЕЗАРЯД"},
	duration={"DURATION","ДЛИТЕЛЬНОСТ"},damage_per_stack={"DAMAGE PER STACK","УРОН ЗА ЭФФЕКТ"},
	max_swipe_stack={"MAX STACK","МАКСИМУМ ЭФФЕКТ"},bonus_reset_time={"RESET TIME","ВРЕМЯ СБРОСА"},
}
local function local_scroll_variant(cur,ids,aug)
	if not (aug and aug.ability and aug.lines and #aug.lines>0) then return end
	local text=(B.AUG or use("assets.dc_augments")).upper(table.concat(aug.lines," "):gsub("<[^>]*>",""))
	local stem=skill_key(aug.ability).."_"
	local best
	for _,id in ipairs(ids) do
		local key=skill_key(cur[id])
		if key:sub(1,#stem)~=stem then return end
		local words=scroll_stats[key:sub(#stem+1)]
		if not words then return end
		for _,word in ipairs(words) do
			if text:find(word,1,true) then
				if best then return end
				best=id
				break
			end
		end
	end
	return best
end

function B.scroll_receipt(before,cur,aug,local_items)
	local want=aug and aug.ability
	local found,ids
	for idx in pairs(local_items or {}) do
		local name=cur[idx]
		if name and not before[idx] and not B.block_auto_affix(name) and (not want or want=="" or matches_skill(want,name)) then
			if found then
				ids=ids or {found}
				ids[#ids+1]=idx
			else found=idx end
		end
	end
	if ids then return local_scroll_variant(cur,ids,aug) end
	if found then return found end
	for idx,name in pairs(cur) do
		if not before[idx] and not B.block_auto_affix(name) and (not want or want=="" or matches_skill(want,name)) then
			if found then return nil end
			found=idx
		end
	end
	return found
end

-- a bought scroll waits on the socket prompt; dark_carnival_move_affix answers it (slot -1)
-- Local bounded trace survives rotation of Umbrella's general debug.log.
function B.trace_socket(event,id,detail)
	pcall(function()
		local msg=table.concat({hero_key(),event,tostring(id or "-"),tostring(detail or "")}," ")
		if B.last_socket_msg==msg and os.clock()<(B.last_socket_log or 0)+8 then return end
		B.last_socket_msg,B.last_socket_log=msg,os.clock()
		local dir=Engine.GetCheatDirectory():gsub("[\\/]$","").."\\assets\\data\\"
		local file=dir.."dc_sockets.log"
		local input=io.open(file,"rb")
		local old=input and input:read(16384) or ""
		if input then input:close() end
		if #old>=12288 then old=old:sub(-8000):gsub("^[^\n]*\n","") end
		local out=io.open(file,"wb")
		if out then
			out:write(old,tostring(os.time())," ",msg:sub(1,180),"\n")
			out:close()
		end
	end)
end

-- An occupied socket can become free without changing the item handle.
-- Stale panels, a rejected click or an incompatible scroll are not evidence
-- that the entire inventory is full.
-- A missing row is not evidence that all slots are occupied. An affix
-- name without a resolved entity id is still an occupied socket.
function B.socket_capacity(hero,counts,ids,by)
	local eligible=use("assets.dc_augments").socket_host
	local known,partial=false,false
	for slot=0,5 do
		local it=NPC.GetItemByIndex(hero,slot)
		if it and eligible(Ability.GetName(it)) then
			local ix=Entity.GetIndex(it)
			local n=ix and counts[ix]
			if not n or n<0 or n>7 then partial=true
			else
				for i=0,n-1 do
					known=true
					if not ((ids[ix] and ids[ix][i]) or (by and by[ix] and by[ix][i])) then
						return "free"
					end
				end
			end
		end
	end
	if partial or not known then return "unknown" end
	return "full"
end

function B.recheck_sockets(t,cur,slotted,counts,ids,hero,by)
	local status=B.socket_capacity(hero,counts,ids,by)
	local free=status=="free"
	if status=="unknown" and next(B.perm_bad_affixes or {}) and t>=(B.socket_probe or 0) then
		B.socket_probe=t+1
		local grid=scope.read_grid(true)
		local skip=B.socket_blocks(hero,t,B.bad_sock_slots)
		for _,cell in ipairs(grid and grid.cells or {}) do
			local it=cell.slot<=5 and NPC.GetItemByIndex(hero,cell.slot)
			local ix=it and Entity.GetIndex(it)
			if ix and not counts[ix] then
				for _,sock in ipairs(cell.sockets) do
					if sock.empty and not skip[cell.slot..":"..sock.index] and not (ids[ix] and ids[ix][sock.index]) then free=true end
				end
			end
		end
	end
	if status~="full" then B.sockets_full_sig=nil end
	for id,since in pairs(B.perm_bad_affixes or {}) do
		if not cur[id] or slotted[id] then
			B.perm_bad_affixes[id],B.bad_affixes[id],B.bad_affix_fails[id]=nil,nil,nil
		elseif free and type(since)=="number" and t-since>=6 and (B.bad_affix_fails[id] or 0)==2 then
			-- One last attempt only after the manager or the HUD shows capacity.
			B.perm_bad_affixes[id],B.bad_affixes[id]=nil,nil
			local key=B.retry_socket and B.retry_socket[id]
			if key then B.bad_sock_slots[key],B.sock_slot_fails[key]=nil,nil end
			if B.loose_queue and not (B.slotted_affixes and B.slotted_affixes[id]) then
				local queued=false
				for _,other in ipairs(B.loose_queue) do if other==id then queued=true;break end end
				if not queued then B.loose_queue[#B.loose_queue+1]=id end
			end
			if B.retry_socket then B.retry_socket[id]=nil end
			B.trace_socket("retry-verified",id,key)
		end
	end
end

-- Global events are wakeups. Only an explicit local destination and affix
-- can acknowledge a pending move without waiting for replication.
function B.socket_event(data,now)
	local p=B.pending_loose_move or (buyer.socket and buyer.socket.pending) or (buyer.final and buyer.final.pending)
	if not p then return end
	local id=p.affix or p.id
	local sent=p.sent_at or p.sent or p.at
	if not id or not sent or now<sent or now-sent>2 or type(data)~="table" then return end
	if not B.socket_event_keys then
		local keys={}
		for key in pairs(data) do keys[#keys+1]=tostring(key) end
		table.sort(keys)
		B.socket_event_keys=true
		B.trace_socket("event-keys",id,table.concat(keys,","))
	end
	local pid=data.player_id or data.PlayerID
	if pid then
		local me=Players.GetLocal()
		if not me or not tonumber(pid) or tonumber(pid)<0 or tonumber(pid)~=Player.GetPlayerID(me) then return end
	end
	local hero=Heroes.GetLocal()
	if data.entindex_hero and (not hero or tonumber(data.entindex_hero)~=Entity.GetIndex(hero)) then return end
	if tonumber(data.dest_item or data.entindex_item or data.item_entindex or data.item_idx or data.item)==(p.item_idx or p.item)
		and tonumber(data.dest_socket or data.socket_index or data.socket_idx or data.socket)==(p.sock_idx or p.socket)
		and tonumber(data.new_affix or data.entindex_affix or data.affix_entindex or data.affix)==id then
		p.receipt=id
	end
end

-- A filled icon can prove progress, but cannot distinguish two copies.
function B.socket_progress(p,actual,cur)
	if not p.empty or not p.name then return false end
	if actual then return cur and cur[actual] and matches_skill(p.name,cur[actual]) end
	local hero=Heroes.GetLocal()
	if not hero then return false end
	local grid=scope.read_grid(true)
	for _,cell in ipairs(grid and grid.cells or {}) do
		local item=NPC.GetItemByIndex(hero,cell.slot)
		if item and Entity.GetIndex(item)==(p.item_idx or p.item) then
			for _,sock in ipairs(cell.sockets) do
				if sock.index==(p.sock_idx or p.socket) and sock.empty==false then
					return matches_skill(sock.ability,p.name) or matches_skill(sock.second,p.name)
				end
			end
		end
	end
	return false
end

-- Each occupied icon accounts for at most one copy. Keep this inference
-- local to the snapshot, never turn an icon into an entity confirmation.
function B.socket_coverage(view,cur,slotted)
	local covered,icons={},{}
	for _,cell in ipairs(view and view.cells or {}) do
		for _,sock in ipairs(cell.sockets or {}) do
			if sock.affix then covered[sock.affix]=true
			elseif sock.empty==false and sock.ability and sock.ability~="" then
				icons[#icons+1]=sock.ability
			end
		end
	end
	for _,icon in ipairs(icons) do
		local best,rank
		for id,name in pairs(cur) do
			if not covered[id] and not slotted[id] and matches_skill(icon,name) then
				local priority=(B.slotted_affixes and B.slotted_affixes[id]) and 2
					or ((B.bad_affixes and B.bad_affixes[id]) and 1 or 0)
				if not best or priority>rank or (priority==rank and id<best) then best,rank=id,priority end
			end
		end
		if best then covered[best]=true end
	end
	return covered
end

-- A timeout is not proof that the socket was empty. Quarantine that
-- physical destination across queues, including after an inventory reorder.
function B.hold_socket(p,t,delay)
	local item,index=p.item_idx or p.item,p.sock_idx or p.socket
	B.socket_holds=B.socket_holds or {}
	local row=B.socket_holds[item] or {}
	B.socket_holds[item]=row
	row[index]=t+(delay or 6)
end

function B.socket_blocks(hero,t,base)
	local blocked={}
	for key,v in pairs(base or {}) do blocked[key]=v end
	if buyer.direct_parts and next(buyer.direct_parts) and not buyer.sale_blocked and ui.sell_weak:Get() then
		for slot=0,5 do
			local item=NPC.GetItemByIndex(hero,slot)
			local row=item and buyer.direct_parts[Entity.GetIndex(item)]
			if row and row.item==item and row.visit==buyer.visit and B.spare_part(row,shop.strategy,shop.counts,shop.offers) then
				for i=0,7 do blocked[slot..":"..i]=true end
			end
		end
	end
	if not B.socket_holds then return blocked end
	for item,row in pairs(B.socket_holds) do
		for i,until_t in pairs(row) do if until_t<=t then row[i]=nil end end
		if not next(row) then B.socket_holds[item]=nil end
	end
	for slot=0,5 do
		local it=NPC.GetItemByIndex(hero,slot)
		local row=it and B.socket_holds[Entity.GetIndex(it)]
		for i in pairs(row or {}) do blocked[slot..":"..i]=true end
	end
	return blocked
end

local function socket_step()
	local job = buyer.socket
	if not job then return end
	local t = os.clock()
	if job.pending then
		local p=job.pending
		if t<(job.next or 0) then return end
		local lib=B.AUG or use("assets.dc_augments")
		local _,slotted,_,ids=lib.read_affix_manager(B.game_mode())
		local actual=ids[p.item] and ids[p.item][p.socket]
		local result=B.socket_result(p,actual,slotted)
		if result=="recycled" or result=="lost" then
			B.retire_socket(p,result)
		elseif result then
			if result=="landed" and not actual then B.hold_socket(p,t) end
			B.slotted_affixes=B.slotted_affixes or {}
			B.slotted_affixes[p.id]=true
			B.trace_socket(result=="landed" and "shop-confirm" or "shop-redirect",p.id,p.item..":"..p.socket)
			B._emp_sock_sig,B._npc_board_c,B._run_vec_c=nil,nil,nil
			Log.Write("[Build] Подтверждена вставка примочки #"..p.id)
		elseif not actual and B.socket_progress(p) then
			B.hold_socket(p,t)
			B.bad_affixes=B.bad_affixes or {}
			B.bad_affixes[p.id]=t
			B.trace_socket("shop-grid-filled",p.id,p.item..":"..p.socket)
		else
			if t-p.sent<1.15 then
				job.next=t+0.15
				return
			end
			B.deferred_loose=B.deferred_loose or {}
			B.hold_socket(p,t)
			B.deferred_loose[p.id]=true
			B.need_hud_loose_click=true
			B.trace_socket("shop-timeout",p.id,p.item..":"..p.socket)
			Log.Write("[Build] Вставка #"..p.id.." не подтверждена, повторная проверка после лавки")
		end
		B.schedule_close_grid(t,0.15)
		buyer.socket=nil
		return
	end
	if t > job.until_t then
		local why = job.why or "it never showed up"
		B.trace_socket("shop-timeout",nil,why)
		Log.Write("[Build] Примочка не вставлена: " .. why)
		B.loose_next,B.sockets_full_sig=0,nil
		if grid_open() then B.schedule_close_grid(t, 0.15) end
		buyer.socket = nil
		return
	end
	if t < (job.next or 0) then return end
	job.next = t + 0.3
	local cur_aff,_,loose = affix_set()
	local new=B.scroll_receipt(job.before,cur_aff,job.aug,loose)
	if not new then return end
	if job.final and buyer.final and shop_open() then
		buyer.final.bought, buyer.final.start = new, t
		B.loose_queue = B.loose_queue or {}
		B.loose_queue[#B.loose_queue+1] = new
		buyer.socket = nil
		return
	end
	local hero = Heroes.GetLocal()
	if not hero then return end
	local v = B.stats_view()
	local prof = hero_profile(v)
	local aug_lib = B.AUG or use("assets.dc_augments")
	B.AUG = aug_lib
	local by_item, slotted, sock_counts,ids = aug_lib.read_affix_manager(B.game_mode())
	if slotted[new] or (B.slotted_affixes and B.slotted_affixes[new]) then buyer.socket=nil;return end
	local grid=read_grid(true)
	local view=aug_lib.charge_grid(hero,sock_counts,by_item,ids,grid)
	if #view.cells==0 then job.why="no socket grid";return end
	local aug_hint = job.aug or (grid and grid.placing)
	local state = inventory_state(prof, v,false)
	local adv = aug_lib.best_socket(view, aug_hint, cur_aff[new], hero, {
		affix_by_item = by_item,
		sock_counts = sock_counts,
		keep_score = B.keep_score, augment_relic=B.augment_relic,
		eval_worth = augment_worth,
		item_data = ITEM_DATA,
		prof = prof,
		v = v,
		state = state,
		bad_slots = B.socket_blocks(hero,t,B.bad_sock_slots),
	})
	local best = adv and (adv.kind == "place" or adv.kind == "swap") and adv.target or nil
	local seen = {}
	for _, cell in ipairs(view.cells) do
		local item = hero and NPC.GetItemByIndex(hero, cell.slot)
		local free = 0
		for _, sock in ipairs(cell.sockets) do
			if sock.empty then free = free + 1 end
		end
		if item then seen[#seen + 1] = string.format("%d:%d/%d", math.floor(cell.slot or 0), math.floor(free), #cell.sockets) end
	end
	if not best then
		if adv and adv.kind == "keep" and (adv.aug_kind == "extra_charge" or adv.aug_kind == "active_bonus") then
			B.deferred_loose = B.deferred_loose or {}
			B.deferred_loose[new] = true
			Log.Write(string.format("[Build] Отложил примочку #%d (%s) до покупки активного предмета!", math.floor(new), tostring(adv.aug_kind)))
			B.schedule_close_grid(t, 0.20)
			buyer.socket = nil
			return
		end
		job.why = "no empty socket (" .. table.concat(seen, " ") .. ")"
		return
	end
	B.sockets_full_sig = nil
	job.pending={id=new,scroll=B.scroll_handles[new],host=best.item,item=Entity.GetIndex(best.item),socket=best.sock.index,sent=t,name=cur_aff[new],empty=best.sock.empty}
	net.send("dark_carnival_move_affix", {{"affix", new}, {"dest_item", Entity.GetIndex(best.item)},
		{"dest_slot", -1}, {"dest_socket", best.sock.index}})
	Log.Write(string.format("[Build] Вставляю примочку %d (%s) в %s (сокет %d | %s)",
		math.floor(new), tostring(adv and adv.aug_kind or "?"), Ability.GetName(best.item), math.floor(best.sock.index), table.concat(seen, " ")))
	if B.seen_affixes then B.seen_affixes[new] = true end
	B.trace_socket("shop-send",new,Ability.GetName(best.item)..":"..best.sock.index)
	job.next=t+0.15
end

-- Auto-socket loose augments obtained outside the shop:
--   * starting augments from the Strange Exchange upgrade tree (starting_augment_1/2/3 -> goes into starting item_boots!)
--   * augments dropped from NPC dialogs, chests, floor pickups
function B.grid_affix_id(ability,cur,slotted,include_failed)
	local id
	for idx,name in pairs(cur) do
		if matches_skill(ability,name) and not slotted[idx] and not B.slotted_affixes[idx]
			and (include_failed or not B.bad_affixes[idx]) then
			if id then return nil,true end
			id=idx
		end
	end
	return id
end

-- Swapping two equipped items or changing the backpack creates no new sockets.
function B.socket_signature()
	local hero=Heroes.GetLocal()
	if not hero then return "" end
	local items={}
	for slot=0,5 do
		local item=NPC.GetItemByIndex(hero,slot)
		if item then items[#items+1]=Entity.GetIndex(item)..":"..(Ability.GetName(item) or "") end
	end
	table.sort(items)
	return table.concat(items,"|")
end

local function request_loose_hud(t,sig)
	if B.hud_loose_sig~=sig then
		B.hud_loose_sig,B.hud_loose_tries=sig,0
	end
	local sh=use("assets.dc_shared")
	if not (sh and sh.in_airlock) or shop_open() or grid_open() or B.pending_loose_move
		or (B.hud_loose_tries or 0)>=1 or t<(B.hud_loose_next or 0) or B.close_grid_plan then return false end
	local hud=Panorama and Panorama.GetPanelByName and Panorama.GetPanelByName("DotaHud",false)
	if not (hud and hud:IsValid()) then return false end
	B.hud_loose_tries=B.hud_loose_tries+1
	B.hud_loose_next=t+4
	B.need_hud_loose_click=nil
	local sent,result=pcall(Engine.RunScript,B.OPEN_LOOSE_AUG_JS,hud)
	B.trace_socket("hud-open",nil,B.hud_loose_tries)
	if not sent or result==false then return false end
	if B._find_next then B._find_next.InventoryAugmentGrid=nil end
	B.hud_request_until,B.loose_open_next,B.loose_next=t+3,t+1.5,t+0.20
	return true
end

-- Panorama exposes the skill icon, which may represent several different
-- affixes. A newly filled socket proves progress, not the identity of a copy.
-- Grid clicks and direct moves share one outstanding request. A global
-- socket change can come from an ally and is never a receipt on its own.
function B.check_loose_move(t,cur,slotted,ids)
	local pm=B.pending_loose_move
	if not pm then return false end
	local id=pm.affix
	local actual=ids[pm.item_idx] and ids[pm.item_idx][pm.sock_idx]
	local result=B.socket_result(pm,actual,slotted)
	if result=="recycled" or result=="lost" then
		B.retire_socket(pm,result)
		B.pending_loose_move=nil
		return true
	end
	local landed=result=="landed"
	local exact=landed or result=="elsewhere"
	local elapsed=t-pm.sent_at
	if not exact and elapsed<0.45 then return true end
	local changed=not exact and (not id or not actual) and B.socket_progress(pm,actual,cur)
	if exact or changed then
		local confirmed=exact and id or actual
		if not actual and result~="elsewhere" then B.hold_socket(pm,t) end
		if confirmed then
			B.slotted_affixes[confirmed]=true
			if B.deferred_loose then B.deferred_loose[confirmed]=nil end
			if B.bad_affix_fails then B.bad_affix_fails[confirmed]=nil end
			if B.perm_bad_affixes then B.perm_bad_affixes[confirmed]=nil end
			B.bad_affixes[confirmed]=nil
		elseif id then
			-- The target changed as expected, but that icon cannot prove an
			-- entity ID. Suppress further blind sends for this inventory.
			B.bad_affixes[id]=t
		end
		B.trace_socket(landed and "confirmed" or exact and "redirected" or "grid-filled",confirmed,pm.item_idx..":"..pm.sock_idx)
		B.pending_loose_move,B.need_hud_loose_click=nil,nil
		B.hud_loose_tries,B.hud_loose_next,B.hud_request_until=0,t+0.5,nil
		B._emp_sock_sig,B._npc_board_c,B._run_vec_c=nil,nil,nil
		B.socket_changed_at,B.sockets_full_sig=t,nil
		if confirmed then
			Log.Write("[Build] "..((actual==confirmed or landed) and "Подтверждена авто-вставка #" or "Уже в другом гнезде #")..confirmed)
		else
			Log.Write("[Build] Гнездо заполнено через HUD, ожидаю ID для "..pm.name)
		end
		return true
	end
	if elapsed<1.6 then return true end
	B.hold_socket(pm,t)
	B.pending_loose_move=nil
	B.need_hud_loose_click=true
	if not id then
		B.trace_socket("hud-no-receipt",nil,pm.name)
		return true
	end
	if not cur[id] then return true end
	B.bad_affix_fails=B.bad_affix_fails or {}
	local fails=(B.bad_affix_fails[id] or 0)+1
	B.bad_affix_fails[id]=fails
	B.trace_socket("no-receipt",id,pm.item_idx..":"..pm.sock_idx.." observed="..tostring(actual).." tries="..fails)
	if not pm.guessed_sock and not actual then
		local key=pm.slot..":"..pm.sock_idx
		B.retry_socket=B.retry_socket or {}
		B.retry_socket[id]=key
		B.sock_slot_fails[key]=(B.sock_slot_fails[key] or 0)+1
		if B.sock_slot_fails[key]>=2 then B.bad_sock_slots[key]=true end
	end
	B.deferred_loose=B.deferred_loose or {}
	B.deferred_loose[id]=true
	B.sockets_full_sig=nil
	if fails>=2 then
		B.perm_bad_affixes=B.perm_bad_affixes or {}
		B.perm_bad_affixes[id],B.bad_affixes[id]=t,t
	else
		B.loose_next=t+1.5
	end
	Log.Write("[Build] Нет подтверждения #"..id..(fails>=2 and ", отложено до смены предметов" or ", перепроверю гнездо"))
	return true
end

function B.try_auto_socket_loose(sync_only)
	if buyer.tool_job or (not sync_only and buyer.socket) then return end
	local t = os.clock()
	if t < (B.loose_next or 0) then return end
	local sh=use("assets.dc_shared")
	if not sync_only and sh and not sh.in_airlock and not B.pending_loose_move then
		local gap=sh.last_attack_t and GameRules.GetGameTime()-sh.last_attack_t
		local finale=sh.run_stage=="combat_15_cogliacci" or sh.run_stage=="combat_16_cogliacci_transformed"
		if finale or sh.dc_dodger_pending or (gap and gap>=0 and gap<3) then
			B.loose_next=t+0.45
			return
		end
	end
	local gopen = grid_open()
	local active_ui = gopen or shop_open() or B.pending_loose_move ~= nil
	local has_q = (B.loose_queue and #B.loose_queue > 0) and not (B.sockets_full_sig and B.sockets_full_sig == B.last_inv_sig)
	-- Only scan Abilities.GetAll() rapidly while the socket grid is open or a move is in-flight;
	-- when sync_only (shop open, grid closed), 0.90s is plenty and avoids hammering Abilities.GetAll() during shopping!
	B.loose_next = t + ((gopen or B.pending_loose_move ~= nil) and 0.30 or (sync_only and 0.90 or (has_q and 1.1 or 2.5)))
	if not sync_only and not active_ui and B.seen_affixes ~= nil then
		local sh_al = use("assets.dc_shared")
		local in_al = sh_al and sh_al.in_airlock
		if in_al == nil then
			local gh = find("DarkCarnivalGameHUD")
			if gh then
				local ok_al, v_al = pcall(B._pclass, gh, "Airlock")
				in_al = ok_al and v_al == true
			end
		end
		if not in_al then
			local sig_now = B.socket_signature()
			if sig_now ~= "" and sig_now == B.last_inv_sig and not has_q then
				if t<(B.loose_idle_scan or 0) and not B.need_hud_loose_click then return end
				B.loose_idle_scan=t+6
			end
		end
	end
	local cur,owners = affix_set()
	local own,uncertain=B.track_rewards(cur,owners,t)
	-- Filter before discovery, reconciliation and HUD fallback. Abilities.GetAll
	-- can list a rejected card again after the grid closes or Lua reloads.
	local blocked = false
	for idx, nm in pairs(cur) do
		if B.block_auto_affix(nm) then
			cur[idx], blocked = nil, true
			if B.deferred_loose then B.deferred_loose[idx] = nil end
		end
	end
	local tick_new = {}
	if not B.seen_affixes then
		-- Do NOT silently swallow starting augments that already exist on match start!
		-- Keep seen_affixes populated AND queue any unslotted starting affixes belonging to our hero.
		B.seen_affixes = {}
		B.loose_queue = {}
		B.shop_new_affixes = {}
		local hk0 = hero_key():lower()
		local hp0 = hk0 ~= "" and ("item_dark_carnival_affix_" .. hk0 .. "_") or nil
		for idx, nm in pairs(cur) do
			B.seen_affixes[idx] = true
			local is_hero_aff = (not hp0) or (nm:sub(1, #hp0) == hp0)
			local is_gen_aff = nm:find("^item_dark_carnival_affix_item_") ~= nil
				or nm:find("^item_dark_carnival_affix_support_") ~= nil
				or nm:find("^item_dark_carnival_affix_event_npc_") ~= nil
				or nm:find("^item_dark_carnival_affix_relic_") ~= nil
			if is_hero_aff or is_gen_aff then
				B.loose_queue[#B.loose_queue + 1] = idx
			end
		end
	else
		B.loose_queue = B.loose_queue or {}
		B.shop_new_affixes = B.shop_new_affixes or {}
		for idx in pairs(cur) do
			if not B.seen_affixes[idx] then
				B.seen_affixes[idx] = true
				tick_new[#tick_new + 1] = idx
				if sync_only then
					B.shop_new_affixes[#B.shop_new_affixes + 1] = idx
				else
					B.loose_queue[#B.loose_queue + 1] = idx
				end
			end
		end
	end
	if sync_only and not B.pending_loose_move then return end

	-- Prune affixes that no longer exist
	local aug_lib = B.AUG or use("assets.dc_augments")
	B.AUG = aug_lib
	local affix_by_item,mgr_slotted,mgr_sock_counts,mgr_ids=aug_lib.read_affix_manager(B.game_mode())
	B.slotted_affixes=B.slotted_affixes or {}
	B.bad_affixes=B.bad_affixes or {}
	B.bad_sock_slots=B.bad_sock_slots or {}
	B.sock_slot_fails=B.sock_slot_fails or {}
	if B.check_loose_move(t,cur,mgr_slotted,mgr_ids) or sync_only then return end
	if not gopen and t<(B.loose_open_next or 0) and B.hud_request_until then
		B.loose_next=t+0.20
		return
	end
	local layout=B.inv_signature(true)
	if B.socket_layout and layout~=B.socket_layout then
		-- Slot numbers are positional. Only the per-affix budget survives a reorder.
		B.bad_sock_slots,B.sock_slot_fails,B.retry_socket={},{},{}
	end
	B.socket_layout=layout
	local me=Heroes.GetLocal()
	if me and (B.sockets_full_sig or next(B.perm_bad_affixes or {})) then
		B.recheck_sockets(t,cur,mgr_slotted,mgr_sock_counts,mgr_ids,me,affix_by_item)
	end
	local kept={}
	for _,idx in ipairs(B.loose_queue) do
		if cur[idx] and not mgr_slotted[idx] and not B.slotted_affixes[idx] and not B.bad_affixes[idx] then
			kept[#kept+1]=idx
		end
	end
	B.loose_queue=kept
	local open=gopen
	local view=open and read_grid() or nil
	if open then
		if not view then return end
		if view.placing then
			view.advice = socket_advice(view, hero_profile(B.stats_view()),t<=(B.hud_request_until or -1))
		end
		B.loose_grid_since = B.loose_grid_since or t
		local age = t - B.loose_grid_since
		-- If the socket menu is open with NO augment being placed (leftover after insertion), close it!
		if not view.placing then
			if age >= 0.80 then
				B.loose_grid_since = nil
				B.schedule_close_grid(t, 0.05)
			end
			return
		end
		-- Never auto-socket cursed Eldritch augments into our equipped items; close the menu instead
		if view.placing.eldritch or (view.placing.rarity and view.placing.rarity < 0)
			or B.block_auto_card(view.placing)
			or (blocked and not view.placing.ability and not view.placing.title) then
			if age >= 1.2 then
				Log.Write("[Build] Пропускаем опасную или неопознанную примочку, закрываем окно сокетов")
				B.loose_grid_since = nil
				B.loose_next = t + 2.5
				B.schedule_close_grid(t, 0.05)
			end
			return
		end
		if age < 0.45 then return end
		local adv = view.advice
		if not (adv and adv.kind == "place" and adv.target and adv.target.cell and adv.target.sock) then
			-- A charge with no matching active item must not block other augments.
			if age >= 2.2 then
				B.sockets_full_sig = nil
				B.trace_socket("grid-no-target",nil,adv and adv.kind)
				B.loose_grid_since = nil
				B.loose_next = t + 2.0
				B.schedule_close_grid(t, 0.05)
			end
			return
		end
		local hero = Heroes.GetLocal()
		local item = hero and NPC.GetItemByIndex(hero, adv.target.cell.slot)
		if not item or item~=adv.target.item or not aug_lib.socket_host(Ability.GetName(item)) then return end
		local sock = adv.target.sock
		local dest=Entity.GetIndex(item)
		local capacity=mgr_sock_counts[dest]
		local ability=view.placing.ability
		local requested=t<=(B.hud_request_until or -1)
		local id,ambiguous=B.grid_affix_id(ability,cur,mgr_slotted,requested)
		local local_card=requested and (ambiguous or (id and uncertain[id]))
			and (skill_key(ability):find("^event_npc_") or skill_key(ability)=="support_all" or skill_key(ability)=="item_extra_charge")
		if local_card then id=nil end
		-- The local prompt already owns its selected affix. With duplicate
		-- skill icons only click its own socket button, never guess an ID.
		local hk=hero_key():lower()
		local own_duplicate=requested and ambiguous and hk~="" and skill_key(ability):sub(1,#hk+1)==hk.."_"
		local occupied=not sock.empty or (capacity and sock.index>=capacity)
			or (mgr_ids[dest] and mgr_ids[dest][sock.index])
		if not (id or own_duplicate or local_card) or occupied then
			if age>=1.2 then
				B.loose_grid_since=nil
				B.schedule_close_grid(t,0.05)
			end
			return
		end
		local move={affix=id,scroll=B.scroll_handles[id],host=item,name=cur[id] or ability,empty=true,item_idx=dest,slot=adv.target.cell.slot,
			sock_idx=sock.index,queued=true,sent_at=t}
		local clicked=false
		if sock.panel then
			local ok,valid=pcall(sock.panel.IsValid,sock.panel)
			if ok and valid then
				B.pending_loose_move=move
				local sent,result=pcall(Engine.RunScript,B.CLICK_SOCKET_JS,sock.panel)
				clicked=sent and result~=false
			end
		end
		if not clicked then
			if not id or uncertain[id] or B.bad_affixes[id] then
				B.pending_loose_move=nil
				B.schedule_close_grid(t,0.05)
				return
			end
			B.pending_loose_move=move
			net.send("dark_carnival_move_affix",{{"affix",id},{"dest_item",dest},{"dest_socket",sock.index},{"dest_slot",-1}})
		end
		B.trace_socket(clicked and "grid-click" or "grid-send",id,Ability.GetName(item)..":"..sock.index)
		B.loose_grid_since,B.sockets_full_sig,B.loose_next,B.hud_request_until=nil,nil,t+0.25,nil
		Log.Write(string.format("[Build] Вставка %s -> %s (%d), жду подтверждения",id and "#"..id or ability,Ability.GetName(item),sock.index))
		B.schedule_close_grid(t,0.45)
		return
	end

	-- Grid is currently CLOSED: send direct Valve net-event "dark_carnival_move_affix"
	-- {affix=<idx>, dest_item=<item_idx>, dest_slot=-1, dest_socket=<sock_idx>} (verified via dc_action_dumper).
	-- Owner can be absent. Only a matching local item handle is evidence.
	-- We identify our own hero's augments via prefix "item_dark_carnival_affix_<hero_key>_" (coop enforces unique heroes),
	-- exclude teammates' hero prefixes, track confirmed slotted affixes + filled socket counts, and verify each move
	-- from the observed destination. Global notifications alone are not acknowledgements.
	B.loose_grid_since = nil

	local hero = Heroes.GetLocal()
	if not (hero and Entity.IsAlive(hero)) then return end
	local hk = hero_key():lower()
	local hero_pref = hk ~= "" and ("item_dark_carnival_affix_" .. hk .. "_") or nil

	-- Collect exact slotted entity indices, per-item affix map & real server socket counts from m_hAffixManager
	-- BEFORE scanning InventoryAugmentGrid so stale closed-grid child indices (e.g. phantom socket 4/5) are filtered out!
	local gview = read_grid(true)
	local blocks=B.socket_blocks(hero,t,B.bad_sock_slots)
	local merged=aug_lib.charge_grid(hero,mgr_sock_counts,affix_by_item,mgr_ids,gview)
	if #merged.cells>0 or gview then gview=merged end
	local best_sock, best_keep, filled_total, filled_hero_total = nil, -1e9, 0, 0
	local covered=B.socket_coverage(gview,cur,mgr_slotted)
	if gview and gview.cells then
		local v_s = B.stats_view()
		local prof_s = hero_profile(v_s)
		for _, cell in ipairs(gview.cells) do
			local it_c = NPC.GetItemByIndex(hero, cell.slot)
			local it_nm = it_c and Ability.GetName(it_c) or ""
			local it_idx = it_c and Entity.GetIndex(it_c) or nil
			local real_n_sk = it_idx and mgr_sock_counts[it_idx] or nil
			local cell_affs = it_idx and affix_by_item[it_idx] or nil
			for _, sk in ipairs(cell.sockets or {}) do
				local sidx = sk.index or 0
				if real_n_sk == nil or sidx < real_n_sk then
					local mgr_occ = cell_affs ~= nil and cell_affs[sidx] ~= nil
					if sk.empty and not mgr_occ then
						local sk_key = tostring(cell.slot) .. ":" .. tostring(sidx)
						if it_c and cell.slot <= 5 and not blocks[sk_key] then
							local ks = B.keep_score(it_nm, prof_s, v_s, nil)
							if aug_lib.socket_host(it_nm) and ks > best_keep then
								best_keep = ks
								best_sock = {item = it_c, slot = cell.slot, sock = sk}
							end
						end
					else
						filled_total = filled_total + 1
						local ab_txt = (sk.ability and sk.ability ~= "") and sk.ability or (cell_affs and cell_affs[sidx] or nil)
						if ab_txt and ab_txt ~= "" then
							local la = skill_key(ab_txt)
							if hk ~= "" and la:find("^" .. hk .. "_") then
								filled_hero_total = filled_hero_total + 1
							end
						end
					end
				end
			end
		end
	end

	-- The global event can accompany an unrelated craft. Only the exact
	-- destination confirms the command, even when Panorama has not opened.
	for idx in pairs(B.slotted_affixes) do if not cur[idx] then B.slotted_affixes[idx] = nil end end
	for idx in pairs(B.bad_affixes) do if not cur[idx] then B.bad_affixes[idx] = nil end end
	if B.perm_bad_affixes then
		for idx in pairs(B.perm_bad_affixes) do
			if not cur[idx] then
				B.perm_bad_affixes[idx] = nil
				if B.bad_affix_fails then B.bad_affix_fails[idx] = nil end
			end
		end
	end

	-- When filled_total grows right after new affixes appeared (e.g. bought an item carrying an augment in the shop),
	-- mark ONLY those newly spawned affixes (never older starting augments already waiting in B.loose_queue!)
	local fresh_batch = {}
	for _, sidx in ipairs(B.shop_new_affixes or {}) do
		if cur[sidx] then fresh_batch[#fresh_batch + 1] = sidx end
	end
	for _, nidx in ipairs(tick_new) do
		if cur[nidx] then fresh_batch[#fresh_batch + 1] = nidx end
	end
	B.shop_new_affixes = {}
	local queued={}
	for _,idx in ipairs(B.loose_queue) do queued[idx]=true end
	for _,idx in ipairs(fresh_batch) do
		if not mgr_slotted[idx] and not queued[idx] and not B.slotted_affixes[idx] and not B.bad_affixes[idx] then
			B.loose_queue[#B.loose_queue+1]=idx
			queued[idx]=true
		end
	end
	if gview and B.last_filled_total ~= nil and filled_total > B.last_filled_total then
		local gained = filled_total - B.last_filled_total
		if #fresh_batch > 0 and #fresh_batch <= gained then
			local fset = {}
			for _, fidx in ipairs(fresh_batch) do
				if mgr_slotted[fidx] then
					B.slotted_affixes[fidx] = true
					fset[fidx] = true
				end
			end
			local nq = {}
			for _, qidx in ipairs(B.loose_queue or {}) do
				if not fset[qidx] then nq[#nq + 1] = qidx end
			end
			B.loose_queue = nq
		end
	end
	if gview then B.last_filled_total = filled_total end

	if shop_open() or scope.dialog ~= nil then return end
	local cur_sig = B.socket_signature()
	if cur_sig == "" then return end
	B.deferred_loose = B.deferred_loose or {}
	for didx in pairs(B.deferred_loose) do
		if not cur[didx] or B.slotted_affixes[didx] then B.deferred_loose[didx] = nil end
	end
	-- Whenever inventory changes (new item/upgrade bought -> new empty socket!), reset sockets_full & bad_affixes
	-- and re-queue any loose/NPC augments that were deferred earlier while sockets were full!
	if B.last_inv_sig == nil then
		B.inv_sig_changed_at = t
	elseif B.last_inv_sig ~= cur_sig then
		B.sockets_full_sig = nil
		B.bad_affixes = {}
		B.perm_bad_affixes = {}
		B.bad_affix_fails = {}
		B.retry_socket={}
		B.bad_sock_slots = {}
		B.sock_slot_fails = {}
		B.hud_loose_next = 0
		B.hud_loose_tries = 0
		B.hud_loose_sig = nil
		B.inv_sig_changed_at = t
		local qset = {}
		for _, qidx in ipairs(B.loose_queue or {}) do qset[qidx] = true end
		for didx in pairs(B.deferred_loose) do
			if cur[didx] and not B.slotted_affixes[didx] and not (B.perm_bad_affixes and B.perm_bad_affixes[didx]) and not qset[didx] then
				B.loose_queue[#B.loose_queue + 1] = didx
				qset[didx] = true
			end
		end
	end
	B.last_inv_sig = cur_sig
	if best_sock then B.sockets_full_sig=nil end
	-- Give the native local prompt a turn before another blind global ID.
	if (B.need_hud_loose_click or (not gview and #B.loose_queue>0)) and t>=(B.loose_open_next or 0)
		and request_loose_hud(t,cur_sig) then return end
	if B.sockets_full_sig and B.sockets_full_sig == cur_sig then return end
	if gview and not best_sock then
		local status=B.socket_capacity(hero,mgr_sock_counts,mgr_ids,affix_by_item)
		if status~="full" then
			if #B.loose_queue>0 then
				B.trace_socket(status=="unknown" and "incomplete-grid" or "waiting-for-compatible-slot",B.loose_queue[1],#gview.cells)
				B.loose_next=t+0.75
			end
			return
		end
		if #B.loose_queue>0 then B.trace_socket("no-free-slot",B.loose_queue[1],#gview.cells) end
		-- All sockets are currently full: remember queued augments in B.deferred_loose so we auto-socket them
		-- immediately as soon as a new item with an empty socket enters the inventory!
		for _, qidx in ipairs(B.loose_queue or {}) do
			if cur[qidx] and not B.slotted_affixes[qidx] then B.deferred_loose[qidx] = true end
		end
		B.sockets_full_sig = cur_sig
		return
	end
	if t < (B.loose_open_next or 0) then return end

	-- Fallback item target when InventoryAugmentGrid hasn't initialized yet (very start of match)
	local guessed_sock = false
	if not best_sock then
		-- With no capacity data allow one probe per item. Never invent socket
		-- indices from a failed move, or keep probing the same item on reorder.
		B.socket_probed=B.socket_probed or {}
		local v_s = B.stats_view()
		local prof_s = hero_profile(v_s)
		for sl = 0, 5 do
			local it_c = NPC.GetItemByIndex(hero, sl)
			local ix=it_c and Entity.GetIndex(it_c)
			if ix and not B.socket_probed[ix] and not blocks[sl..":0"] and mgr_sock_counts[ix]==nil and not (mgr_ids[ix] and mgr_ids[ix][0])
				and aug_lib.socket_host(Ability.GetName(it_c)) then
				local ks = B.keep_score(Ability.GetName(it_c), prof_s, v_s, nil)
				if ks > best_keep then
					best_keep = ks
					best_sock = {item = it_c, slot = sl, sock = {index = 0}}
				end
			end
		end
		if not best_sock then
			if #B.loose_queue>0 then B.trace_socket("wait-grid",B.loose_queue[1],"no verified destination") end
			B.loose_next=t+0.75
			return
		end
		guessed_sock = true
	end

	-- Collect teammate hero prefixes so we NEVER try to move a teammate's augment in 4-player co-op
	local ally_prefs = {}
	local ok_hl, all_heroes = pcall(Heroes.GetAll)
	if ok_hl and type(all_heroes) == "table" then
		for _, h in ipairs(all_heroes) do
			if h and h ~= hero then
				local un = (NPC.GetUnitName(h) or ""):gsub("^npc_dota_hero_", ""):lower()
				if un ~= "" and un ~= hk then
					ally_prefs[#ally_prefs + 1] = "item_dark_carnival_affix_" .. un .. "_"
				end
			end
		end
	end

	local in_queue = {}
	for _, qidx in ipairs(B.loose_queue or {}) do in_queue[qidx] = true end

	-- Precompute HERO_PLAN affix prefixes once per hero instead of rebuilding strings in the inner loop
	if type(HERO_PLAN) == "table" and B._plan_pref_hk ~= hk then
		B._plan_pref_hk = hk
		local pp = {}
		for ohk in pairs(HERO_PLAN) do
			if ohk ~= hk and type(ohk) == "string" then
				pp[#pp + 1] = "item_dark_carnival_affix_" .. ohk:lower() .. "_"
			end
		end
		B._plan_prefs = pp
	end

	-- Reuse already-scanned cur affix map (no second Abilities.GetAll()!)
	local mgr_has_data = next(mgr_slotted) ~= nil and next(mgr_sock_counts) ~= nil
	local filled_generic = math.max(0, filled_total - filled_hero_total)
	local recent_inv_chg = B.inv_sig_changed_at ~= nil and (t - B.inv_sig_changed_at) < 45.0
	local has_deferred = next(B.deferred_loose or {}) ~= nil
	-- Also check once whenever inventory changed and we have a verified empty socket (covers NPC augments
	-- received earlier when sockets were full, or augments sitting in the backpack badge after hot-reload!).
	local allow_unqueued_gen = mgr_has_data
		or (gview and filled_generic == 0)
		or (gview and best_sock ~= nil and (recent_inv_chg or has_deferred))
		or (not gview and (next(B.slotted_affixes) == nil or has_deferred))
	local hero_affs, generic_affs = {}, {}
	for idx, nm in pairs(cur) do
		if not nm:find("^item_dark_carnival_affix_relic_") or (in_queue[idx] and B.augment_relic(nm)) then
			local is_my_hero_aff = hero_pref and nm:sub(1, #hero_pref) == hero_pref
			if idx and not mgr_slotted[idx] and not covered[idx] and not B.slotted_affixes[idx]
				and not B.bad_affixes[idx] and not (B.perm_bad_affixes and B.perm_bad_affixes[idx]) then
				if is_my_hero_aff then
					hero_affs[#hero_affs + 1] = {idx = idx, name = nm, queued = in_queue[idx] == true}
				elseif uncertain[idx] and not B.slotted_affixes[idx] then
					has_deferred=true
				elseif (own[idx] or in_queue[idx] or (B.deferred_loose and B.deferred_loose[idx]) or allow_unqueued_gen)
					and (not B.slotted_affixes[idx]) and (not B.bad_affixes[idx]) then
					local is_ally = false
					for _, ap in ipairs(ally_prefs) do
						if nm:sub(1, #ap) == ap then is_ally = true break end
					end
					if not is_ally and B._plan_prefs then
						for _, op in ipairs(B._plan_prefs) do
							if nm:sub(1, #op) == op then is_ally = true break end
						end
					end
					if not is_ally then
						generic_affs[#generic_affs + 1] = {idx = idx, name = nm, reward=own[idx], queued = in_queue[idx] == true or (B.deferred_loose and B.deferred_loose[idx] == true)}
					end
				end
			end
		end
	end
	local misses=B.bad_affix_fails or {}
	if #generic_affs > 1 then
		table.sort(generic_affs, function(a, b)
			if a.reward~=b.reward then return a.reward==true end
			if (misses[a.idx] or 0)~=(misses[b.idx] or 0) then return (misses[a.idx] or 0)<(misses[b.idx] or 0) end
			if a.queued ~= b.queued then return a.queued end
			return a.idx < b.idx
		end)
	end

	table.sort(hero_affs, function(a,b)
		if (misses[a.idx] or 0)~=(misses[b.idx] or 0) then return (misses[a.idx] or 0)<(misses[b.idx] or 0) end
		if a.queued~=b.queued then return a.queued end
		return a.idx<b.idx
	end)
	local target_aff=hero_affs[1]
	if B.kunkka_sabre() then
		for _,af in ipairs(generic_affs) do
			if aug_lib.classify(nil,af.name)=="extra_charge" then target_aff=af;break end
		end
	end
	if not target_aff and #generic_affs > 0 then
		target_aff = generic_affs[1]
	end

	if target_aff then
		-- Smart augment-aware socket selection: match target_aff (+1 Charge / Active Bonus / Stat Bonus / Adjacent & Universal Amp)
		-- to the geometrically & mechanically optimal item + socket!
		local chosen = best_sock
		local chosen_kind = aug_lib.classify(nil, target_aff.name)
		local restricted=chosen_kind=="extra_charge" or chosen_kind=="active_bonus" or chosen_kind=="support_all" or chosen_kind=="support_adjacent"
		-- Never fall back to an arbitrary affix on the reserved Sabre socket.
		if B.kunkka_sabre() and Ability.GetName(chosen.item)=="item_echo_sabre" then restricted=true end
		if guessed_sock and restricted then
			gview=aug_lib.charge_grid(hero,mgr_sock_counts,affix_by_item,mgr_ids)
			if #gview.cells==0 then
				B.need_hud_loose_click=true
				B.loose_open_next=t+0.65
				return
			end
			guessed_sock=false
		end
		if gview and not guessed_sock then
			local v_s = B.stats_view()
			local prof_s = hero_profile(v_s)
			local avoid=B.retry_socket and B.retry_socket[target_aff.idx]
			local skip=blocks
			if avoid then skip=setmetatable({[avoid]=true},{__index=skip}) end
			local adv_l = aug_lib.best_socket(gview, nil, target_aff.name, hero, {
				affix_by_item = affix_by_item,
				sock_counts = mgr_sock_counts,
				keep_score = B.keep_score, augment_relic=B.augment_relic,
				eval_worth = augment_worth,
				item_data = ITEM_DATA,
				prof = prof_s,
				v = v_s,
				state = inventory_state(prof_s, v_s,false),
				bad_slots = skip,
			})
			if adv_l and adv_l.kind == "place" and adv_l.target then
				chosen = adv_l.target
			elseif not restricted or avoid or next(B.socket_holds or {}) then
				-- The solver rejected every free destination. Do not silently
				-- reuse the blocked first socket through the fallback.
				B.loose_next=t+0.75
				if avoid then B.retry_socket[target_aff.idx]=nil end
				return
			else
				-- Don't waste +1 Item Charge / Active Bonus on passive-only items! Defer until an active item enters inventory.
				B.deferred_loose = B.deferred_loose or {}
				B.deferred_loose[target_aff.idx] = true
				B.bad_affixes[target_aff.idx] = t
				B.trace_socket("needs-compatible-slot",target_aff.idx,chosen_kind)
				local nq = {}
				for _, qidx in ipairs(B.loose_queue or {}) do
					if qidx ~= target_aff.idx then nq[#nq + 1] = qidx end
				end
				B.loose_queue = nq
				B.loose_open_next = t + 2.0
				Log.Write(string.format("[Build] Отложил примочку #%d (%s) до появления подходящего гнезда", math.floor(target_aff.idx), chosen_kind))
				return
			end
		end
		if NPC.GetItemByIndex(hero,chosen.slot)~=chosen.item or not aug_lib.socket_host(Ability.GetName(chosen.item)) then return end
		local sock_idx = chosen.sock.index
		if guessed_sock then B.socket_probed[Entity.GetIndex(chosen.item)]=true end
		local source=guessed_sock and "unverified" or (mgr_sock_counts[Entity.GetIndex(chosen.item)] and "manager" or "hud")
		local short_nm = target_aff.name:gsub("^item_dark_carnival_affix_", "")
		B.trace_socket("send",target_aff.idx,short_nm.." "..Ability.GetName(chosen.item)..":"..sock_idx.." via="..source)
		B.pending_loose_move = {
			affix = target_aff.idx, name=target_aff.name, empty=not guessed_sock,
			scroll=B.scroll_handles[target_aff.idx],host=chosen.item,
			item_idx = Entity.GetIndex(chosen.item),
			slot = chosen.slot,
			sock_idx = sock_idx,
			is_hero = (hero_pref ~= nil and target_aff.name:sub(1, #hero_pref) == hero_pref),
			queued = target_aff.queued == true,
			sent_at = t,
			guessed_sock = guessed_sock,
		}
		B.loose_open_next = t + 0.55
		B.loose_next = t + 0.25
		B.sockets_full_sig = nil
		-- Remove from loose_queue immediately
		local nq = {}
		for _, qidx in ipairs(B.loose_queue or {}) do
			if qidx ~= target_aff.idx then nq[#nq + 1] = qidx end
		end
		B.loose_queue = nq
		net.send("dark_carnival_move_affix", {
			{"affix", target_aff.idx},
			{"dest_item", Entity.GetIndex(chosen.item)},
			{"dest_slot", -1},
			{"dest_socket", sock_idx},
		})
		Log.Write(string.format("[Build] Авто-вставка примочки #%d (%s | %s) -> %s (сокет %d%s)",
			math.floor(target_aff.idx), short_nm, chosen_kind,
			Ability.GetName(chosen.item):gsub("^item_", ""), math.floor(sock_idx),
			guessed_sock and ", без грида" or ""))
		if buyer.socket and (not buyer.socket.before or not buyer.socket.before[target_aff.idx]) then
			buyer.socket = nil
		end
		return
	end
	local likely=B.need_hud_loose_click or #B.loose_queue>0 or has_deferred
		or (mgr_has_data and (#hero_affs>0 or #generic_affs>0))
	if likely and best_sock and not guessed_sock and request_loose_hud(t,cur_sig) then return end
	B.loose_open_next=t+1.5
end

-- Panel gold and inventory are delivered on different frames. A direct
-- buy and the next component of an active card need the same receipt check.
function B.part_request(act,part,t)
	if not act or not part then return end
	act.receipt={sent=t,name=part.item,count=B.count_owned(part.item)}
	buyer.next=math.max(buyer.next or 0,t+0.32)
end

function B.part_receipt(act,t,money)
	local rec=act and act.receipt
	if not rec then return end
	local age=t-rec.sent
	if age<0 then act.receipt=nil;return end
	local delivered=(rec.name and B.count_owned(rec.name)>rec.count)
		or B.count_owned(act.item)>(act.before_count or 0)
	if money<buyer.gold then act.receipt=nil;return "paid" end
	if age<0.92 or (delivered and age<1.38) then
		buyer.next=t+0.10
		return "wait"
	end
	act.receipt=nil
	if delivered then return "inventory" end
	if rec.name and buyer.bought_at then buyer.bought_at[rec.name]=nil end
	return "retry"
end

-- Unknown inventory recipes have no trusted target name. A manual slot
-- rearrangement must not look like a completed free combine.
function B.craft_signature()
	local hero=Heroes.GetLocal()
	if not hero then return "" end
	local items={}
	for i=0,8 do
		local it=NPC.GetItemByIndex(hero,i)
		if it then items[#items+1]=tostring(Entity.GetIndex(it))..":"..(Ability.GetName(it) or "") end
	end
	table.sort(items)
	return table.concat(items,"|")
end

-- A gold update and an inventory combine may arrive in either order.
-- Never resend a delivered recipe or disable crafting on the first frame
-- after the debit. A paid but unverified combine still stops the buyer.
function B.craft_receipt(ce,t,money)
	if not ce then return end
	local age=t-ce.sent
	local paid=money<buyer.gold
	local delivered=(ce.unknown and B.craft_signature()~=ce.sig)
		or (not ce.unknown and ce.item and B.count_owned(ce.item)>ce.before)
	if delivered and (paid or ce.price==0) then return "delivered" end
	if age>=0 and age<((paid or delivered) and 1.6 or 0.95) then
		buyer.next=t+0.12
		return "wait"
	end
	if delivered and not ce.unknown then return "inventory" end
	if paid then return "unverified" end
	return "retry"
end

local function send_purchase(pick, way, money, forced_part)
	if not B.spend_allowed(shop.strategy,pick,money,forced_part and forced_part.price) then return false end
	if not B.plan_allows(shop.strategy,pick,shop.counts) or covered(pick)
		or B.sword_covered(forced_part and forced_part.item or pick.part_item,shop.counts,shop.strategy and shop.strategy.six) then return false end
	if B.route_blocked(shop.strategy,pick,shop.counts,pick.kind=="part" or (forced_part and pick.cost and shop.money and pick.cost>shop.money)) then return false end
	-- A teammate may have completed the aura since the cards were scored.
	local blocked=B.purchase_block(pick.item,true) or (forced_part and B.purchase_block(forced_part.item,true))
	if not blocked and pick.kind=="part" and not B.allow_partial_aura(pick,shop.money,shop.strategy) then return false end
	if blocked then
		if blocked=="ally_aura" then Log.Write("[Build] Покупка отменена, аура уже у союзника: "..tostring(pick.item)) end
		return false
	end
	if ui.protect:Get() and (forced_part or pick.item) then
		local ready = routines.protect_part(pick, forced_part, B, shop.view, shop.counts)
		if ready == false then return false, nil, "wait_lock" end
		if ready == nil then return false end
	end
	if pick.kind == "craft" then
		-- "CRAFTABLE FROM INVENTORY:" recipe upgrade
		-- Way 1 (exact client protocol from dc_action_dumper): dark_carnival_buy_item with recipe item_id, affix_id=-1, shop_item_index=-1, shop_component_index=-1.
		-- Never touches Panorama DOM so it can NEVER accidentally click RerollButton!
		local rid, rec_name, item_id = nil, nil, nil
		local is_free_craft = (pick.no_recipe == true) or ((pick.cost or pick.price or 0) == 0)
		if pick.item and not pick.unknown_craft then
			item_id = ITEM_IDS[pick.item]
			local short = pick.item:gsub("^item_", "")
			rec_name = B.recipe_token(pick.item) or "item_recipe_" .. short
			rid = ITEM_IDS[rec_name]
			if not rid and short:find("^dc_") then
				local alt = "item_recipe_" .. short:gsub("^dc_", "")
				if ITEM_IDS[alt] then rec_name, rid = alt, ITEM_IDS[alt] end
			elseif not rid then
				local alt = "item_recipe_dc_" .. short
				if ITEM_IDS[alt] then rec_name, rid = alt, ITEM_IDS[alt] end
			end
		end
		if is_free_craft then
			-- 0g recipe-less combines (e.g. Bloodstone = Veil + Soul Booster, Kaya & Sange, S&Y, Y&K):
			-- way 1: direct net packet with final item_id (safe, never touches Panorama);
			-- way 2: click the exact bottom "CRAFTABLE FROM INVENTORY" button panel;
			-- way 3: root JS lookup inside Craftable container (strictly excludes RerollButton);
			-- way 4: fallback net packet with item_recipe_* id (in case server expects 0g recipe id).
			if way == 1 and item_id then
				net.send("dark_carnival_buy_item", {
					{"item_id", item_id},
					{"affix_id", -1},
					{"affix_level", 0},
					{"shop_item_index", -1},
					{"shop_component_index", -1},
				})
				Log.Write(string.format("[Build] Бесплатный крафт 0g (net #%d): %s (way=1)",
					math.floor(item_id), tostring(pick.item):gsub("^item_", "")))
				return true, nil
			end
			if way <= 2 and pick.panel and pick.panel ~= (shop.specials and shop.specials.reroll_panel) then
				local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
				if ok_v and val and click(B.BUY_CRAFT_JS,pick.panel) then
					Log.Write(string.format("[Build] Бесплатный крафт 0g (кнопка): %s (way=2)",
						tostring(pick.item or "?"):gsub("^item_", "")))
					return true, nil
				end
			end
			if way <= 3 and B.buy_craft_by_root_js(pick.index or 0, pick.unknown_craft and "" or pick.item, 0) then
				Log.Write(string.format("[Build] Бесплатный крафт 0g (JS): %s (way=3)",
					tostring(pick.item or "?"):gsub("^item_", "")))
				return true, nil
			end
			if rid then
				net.send("dark_carnival_buy_item", {
					{"item_id", rid},
					{"affix_id", -1},
					{"affix_level", 0},
					{"shop_item_index", -1},
					{"shop_component_index", -1},
				})
				Log.Write(string.format("[Build] Бесплатный крафт 0g (net recipe #%d): %s (way=4)",
					math.floor(rid), (rec_name or "?"):gsub("^item_recipe_", "")))
				return true, nil
			end
			return false, "free craft failed"
		end
		if way == 1 and rid then
			net.send("dark_carnival_buy_item", {
				{"item_id", rid},
				{"affix_id", -1},
				{"affix_level", 0},
				{"shop_item_index", -1},
				{"shop_component_index", -1},
			})
			Log.Write(string.format("[Build] Крафт рецепта (net #%d): %s (%dg, way=1)",
				math.floor(rid), (rec_name or "?"):gsub("^item_recipe_", ""), math.floor(pick.cost or 0)))
			return true, nil
		end
		if pick.synthetic then return false, "synthetic net recipe failed" end
		if way <= 2 and pick.panel and pick.panel ~= (shop.specials and shop.specials.reroll_panel) then
			local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
			if ok_v and val and click(B.BUY_CRAFT_JS,pick.panel) then
				Log.Write(string.format("[Build] Крафт из инвентаря: %s (%dg, way=2)",
					tostring(pick.item or "?"):gsub("^item_", ""), math.floor(pick.cost or 0)))
				return true, nil
			end
		end
		if way <= 3 and B.buy_craft_by_root_js(pick.index or 0, pick.unknown_craft and "" or pick.item, pick.cost or 0) then
			Log.Write(string.format("[Build] Крафт из инвентаря: %s (%dg, way=3)",
				tostring(pick.item or "?"):gsub("^item_", ""), math.floor(pick.cost or 0)))
			return true, nil
		end
		if rid then
			net.send("dark_carnival_buy_item", {
				{"item_id", rid},
				{"affix_id", -1},
				{"affix_level", 0},
				{"shop_item_index", -1},
				{"shop_component_index", -1},
			})
			return true, nil
		end
		return false, nil
	elseif pick.kind == "life" then
		if way == 2 and pick.panel then
			local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
			if ok_v and val and click(B.BUY_PANEL_JS,pick.panel) then return true, nil end
		end
		net.send("dark_carnival_purchase_life", {})
		return true, nil
	elseif pick.kind == "scroll" and pick.index ~= nil then
        if pick.needs_active or pick.needs_neighbors then
            -- A craft, swap or manual socket change can invalidate the plan.
            local aug=B.AUG or use("assets.dc_augments")
            local by,_,counts,ids=aug.read_affix_manager(B.game_mode())
            local _,free,_,multi,sabre,ermacor=aug.free_sockets(Heroes.GetLocal(),B.read_grid(true),counts,by,ids,ITEM_DATA)
            if not B.scroll_fits(pick,{charge_sockets=free,sabre_socket=sabre,ermacor_sockets=ermacor}) then return false,"нет свободного гнезда в активном предмете" end
            if pick.needs_neighbors and (multi or 0)==0 then return false,"нет соседнего гнезда для усилителя" end
        end
		-- the scroll lands as a loose augment; socket_step puts it in the best long-term item
		buyer.socket = {before = affix_set(), started = os.clock(), until_t = os.clock() + 2.8, aug = pick.aug, final = buyer.final ~= nil}
		if not buyer.final and way == 2 and pick.panel then
			local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
			if ok_v and val and click(B.BUY_PANEL_JS,pick.panel) then return true, nil end
		end
		net.send("dark_carnival_purchase_enchantment_scroll", {{"purchase_index", pick.index}})
		return true, nil
	elseif pick.kind == "offer" and pick.index ~= nil then
		buyer.before_offer=B.direct_parts(Heroes.GetLocal(),pick.item)
		buyer.pending_cleanse=nil
		if pick.item==B.CLEANSER then
			buyer.pending_cleanse=B.cleanse_target()
			if not buyer.pending_cleanse then return false,nil end
		end
		if pick.item==B.CLEANSER or pick.item == "item_dark_carnival_socket_tool_upgrade" or pick.item == "item_dark_carnival_socket_tool_duplicate" then
			buyer.pending_tool = pick.item
			buyer.pending_tool_aff = affix_set()
		else
			buyer.pending_tool = nil
			buyer.pending_tool_aff = nil
		end
		if way == 2 and pick.panel then
			local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
			if ok_v and val and click(B.BUY_PANEL_JS,pick.panel) then return true, nil end
		end
		net.send("dark_carnival_purchase_limited_time_offer", {{"purchase_index", pick.index}})
		return true, nil
	elseif pick.parts and pick.slot ~= nil then
		local part = forced_part or B.next_unowned_part(pick)
		local id = part and part.item and ITEM_IDS[part.item]
		if part and part.index ~= nil then
			B.part_request(buyer.active,part,os.clock())
			-- Rotate through 4 distinct delivery methods starting from the cached working one (`B.preferred_buy_way`):
			-- 1 = net event + affix_id, 2 = native Panorama row button JS, 3 = net event without affix_id, 4 = DotaHud root JS by slot+vis_index
			local pref = B.preferred_buy_way or 1
			local mode = ((pref - 1 + (way - 1)) % 4) + 1
			-- If ITEM_IDS lacks this component name (e.g. brand-new patch item), jump straight to JS click
			if not id and (mode == 1 or mode == 3) then mode = (way % 2 == 1) and 2 or 4 end
			if mode == 2 and B.part_panel_valid(part) then
				if click(B.BUY_ROW_JS,part.panel) then return true, part, mode end
			elseif mode == 4 then
				if B.buy_row_by_root_js(pick.slot, part.index, part.vis_index or part.index) then return true, part, mode end
			end
			if id then
				local affix, level = row_affix(part, mode == 3 and 2 or 1)
				net.send("dark_carnival_buy_item", {{"item_id", id}, {"affix_id", affix}, {"affix_level", level},
					{"shop_item_index", pick.slot}, {"shop_component_index", part.index}})
				buyer.bought_at[part.item or ("slot:" .. tostring(part.index))] = os.clock()
				return true, part, mode
			end
			if B.part_panel_valid(part) and click(B.BUY_ROW_JS,part.panel) then
				return true, part, 2
			end
			if B.buy_row_by_root_js(pick.slot, part.index, part.vis_index or part.index) then
				return true, part, 4
			end
		end
	end
	return false, nil, nil
end

local function pick_key(pick)
	return (pick.item or (pick.aug and pick.aug.ability) or pick.kind or "?") .. ":" .. tostring(pick.slot or pick.index or 0)
end

-- Respect the player's choice even when the ordinary build score is low.
function B.manual_choice(money,final_s,review)
	if not ui.manual_pin:Get() then return end
	local c=shop.strategy
	local flexible=c and c.six and c.six.flexible
	local save,partial
	for _,o in ipairs(shop.offers or {}) do
		if B.keep_pin(o) and not B.sword_covered(o.item,shop.counts,c and c.six) and not buyer.skip[pick_key(o)]
			and not B.NEVER_BUY[o.item] and not B.purchase_block(o.item) and not already_owned(o)
			and B.all_parts_buyable(o) and B.slots_can_fit(o) then
			local owned=math.max(B.card_part_counts(o),B.effective_owned_parts(o,shop.counts))
			local pair=B.owned_pair_upgrade(o.item,shop.counts or {},shop.view)~=nil
			local cost=math.max(o.cost or 0,o.parts_sum or 0)
			if cost>0 and B.cap_allows(o.item,owned,shop.state,o.is_core,cost,pair,true,shop.view) then
				if cost<=money then return o end
				if not final_s then
					if not flexible and not review then
						save=save or o
					elseif not partial and B.allow_partial_aura(o,money,c) then
						-- An explicit pin opts this one card into the build. Never
						-- copy its override to the other offers or reserve all cash.
						local pt=B.next_unowned_part(o,nil,money,c)
						if pt and not pt.recipe and pt.item and not B.purchase_block(pt.item)
							and not buyer.skip[pick_key(o)..":p"..tostring(pt.index)] then
							partial={}
							for k,v in pairs(o) do partial[k]=v end
							partial.kind,partial.parent_item,partial.part_item="part",o.item,pt.item
							partial.parent_cost,partial.cost,partial.parts=cost,pt.price,{pt}
						end
					end
				end
			end
		end
	end
	return partial,save
end

-- A player can reopen a finished shop and pin a card after auto-buy
-- stopped. Only service explicit pins here. Never restart sales, rolls,
-- life purchases or the normal plan, and never close the player's panel.
function B.review_manual(money,t)
	if not ui.manual_pin:Get() or not money or money<=0 or buyer.active or buyer.gold
		or buyer.socket or buyer.tool_job or buyer.reroll_wait or buyer.life_job then return false end
	local pending=buyer.review_order
	if pending then
		local card=B.find_offer(pending.slot,pending.item)
		if card and B.keep_pin(card) then
			local owned=B.card_part_counts(card)
			-- A gold change alone does not confirm the component. Require
			-- the shop to acknowledge a new row before a second hammer.
			if owned<=pending.owned or money>pending.gold-pending.price+2 then return true end
			-- A confirmed first hammer must not suppress the second one
			-- just because both rows have the same item name.
			if pending.part then buyer.bought_at[pending.part]=nil end
		end
		buyer.review_order=nil
	end
	local pick=B.manual_choice(money,B.is_final_shop(),true)
	if not pick then return false end
	local part=B.next_unowned_part(pick,nil,money)
	if not part or not part.price or part.price<=0 or part.price>money then return false end
	local sent,_,mode=send_purchase(pick,1,money,part)
	if sent then
		local card=B.find_offer(pick.slot,pick.item) or pick
		buyer.review_order={slot=pick.slot,item=pick.item,part=part.item,owned=B.card_part_counts(card),gold=money,price=part.price}
		Log.Write(string.format("[Build] Ручной закреп %s, покупаю %s за %d",pick.item,tostring(part.item),part.price))
		shop.next=t+0.38
	end
	return sent or mode=="wait_lock"
end

-- Keep the airlock and the Panorama buyer on the same visit, including
-- multi-frame planning and the delay between a life and the first gear buy.
function B.shop_heartbeat(t)
	local sh=use("assets.dc_shared")
	if not sh or not scope.dialog or not buyer.visit or buyer.done then return end
	local a=sh.shop_work
	if not a or a.visit~=buyer.visit or a.done or t<a.at then
		a={visit=buyer.visit,started=t,ent=scope.dialog.entindex or sh.shop_entindex,stage=sh.run_stage}
		sh.shop_work=a
	end
	a.at,sh.shop_active_at=t,t
	return a
end

function B.last_shop_check(t,money,final_s)
	if money<1500 or not buyer.visit then return false end
	if final_s then
		if buyer.rechecked==buyer.visit then return false end
		buyer.rechecked=buyer.visit
	else
		if not underbuilt(money) or shop.save_target or buyer.stock_check==buyer.visit then return false end
		buyer.stock_check=buyer.visit
	end
	scope.cached.RerollItem=nil
	if B._find_next then B._find_next.RerollItem=nil end
	buyer.plan_logged,buyer.next,shop.next=false,t+0.38,0
	shop.batch,shop.plan_tick,B._gold_panel=nil,nil,nil
	scope.cached["Currency"],scope.cached["ShopFrame"],scope.cached["BasicItemsContainer"]=nil,nil,nil
	Log.Write(string.format("[Build] %s ещё раз читаю лавку, золото %d, карточек %d, кадр %.0f мс, этап %s %.1f мс",
		final_s and "Перед финалом" or "Есть свободные слоты,",money,#(shop.offers or {}),(shop.frame_dt or 0)*1000,shop.peak_phase or "-",shop.peak_ms or 0))
	return true
end

local function finish_shopping(reason)
	routines.unlock_parts(true)
	buyer.done = true
	buyer.review_seen={}
	for _,o in ipairs(shop.offers or {}) do
		if o.pinned and o.slot~=nil then buyer.review_seen[o.slot]=o.item end
	end
	buyer.active = nil
	B.shop_done_at = os.clock()
	local sh = use("assets.dc_shared")
	if sh and sh.shop_work then sh.shop_work.done,sh.shop_work.completed=true,true end
	local eid = (scope.dialog and scope.dialog.entindex) or (sh and sh.shop_entindex) or -1
	Config.WriteString("dc_shared", "shop_done", tostring(eid))
	local extra = reason and (" (" .. reason .. ")") or ""
	local left=gold()
	local round=B.current_round()
	if left and left>=0 and round>0 then B.departure={hero=Heroes.GetLocal(),round=round,left=left} end
	local done_msg = "[Build] Лавка завершена, золото: " .. tostring(left) .. extra
	Log.Write(done_msg)
	if sh and sh.push_log then sh.push_log(done_msg) end
end

local function force_read_shop(t)
	if shop.plan_tick == t and shop.plan_visit == buyer.visit then return true end
	shop.next = t + 1.0
	local profile_started = shop.profile_start()
	local loaded = read_shop(true)
	shop.profile_finish("read", profile_started)
	if not loaded then
		buyer.next = shop.batch and t or t + 0.20
		return false
	end
	shop.plan_tick, shop.plan_visit = t, buyer.visit
	return true
end

local function log_shop_plan(money)
	if buyer.plan_logged then return end
	buyer.plan_logged = true
	local v = shop.view
	local src = (v and v.data and (v.data.games or 0) >= 12)
		and string.format("stats:%dg", math.floor(v.data.games)) or "offline_plan"
	local items = {}
	for i, p in ipairs(shop.picked or {}) do
		local nm = p.item or (p.aug and p.aug.ability) or p.kind or "?"
		items[#items + 1] = string.format("%d)%s[%s,c=%d,net=%+d]", i, nm:gsub("^item_", ""), tostring(p.tag or "")..(p.strategy and "/"..p.strategy or ""), math.floor(p.cost or 0), math.floor(p.net or 0))
	end
	local save_txt = ""
	if shop.save_target then
		local st_tag = shop.save_target.kind == "craft" and "рецепт " or ""
		save_txt = string.format(" | копим на %s%s (%d/%d)", st_tag, (shop.save_target.item or "?"):gsub("^item_", ""), math.floor(money), math.floor(shop.save_target.cost or 0))
	end
	local craft_txt = ""
	local crs = shop.specials and shop.specials.crafts or {}
	if #crs > 0 then
		local cn = {}
		for _, cr in ipairs(crs) do
			cn[#cn + 1] = string.format("%s(%dg)", (cr.item or "recipe"):gsub("^item_", ""), math.floor(cr.cost or 0))
		end
		craft_txt = " | craft: " .. table.concat(cn, ",")
	end
	local cap_n = B.owned_cap_count(shop.state)
	local off_n = #(shop.offers or {})
	local gnote = money == 0 and ("/" .. tostring(B.last_gold_src or "?")) or ""
	local ph = B.build_phase(shop.state, shop.view)
	local ph_ru = ph == "affixes" and "примочки" or (ph == "upgrade" and "апгрейд" or "сбор")
	local plan_msg = string.format("[Build] План (%s, gold=%d%s, offers=%d, items=%d/%d [%s], lam=%.2f): %s%s%s",
		src, math.floor(money), gnote, math.floor(off_n), math.floor(cap_n), math.floor(B.max_items_cap()), ph_ru, shop.lambda or 0.95,
		#items > 0 and table.concat(items, " ") or (B.is_final_shop() and "проверить примочки" or "копить"), save_txt, craft_txt)
	local ctx=shop.strategy
	if ctx then
		if ctx.six and ctx.six.flexible then
			local r=ctx.six.finish
			if r then
				plan_msg=plan_msg..string.format(" | резерв %dg на %s, осталось %dg",r.amount,r.id,math.max(0,r.price-money))
			end
			local pins={}
			for _,o in ipairs(shop.offers or {}) do
				if B.keep_pin(o) then pins[#pins+1]=o.item:gsub("^item_","") end
			end
			plan_msg=plan_msg.." | Battlepass "..tostring(ctx.six.route.skill)
				..(#pins>0 and " | ручные закрепы "..table.concat(pins,", ") or "")
		end
		local skipped={}
		for _,o in ipairs(shop.offers or {}) do
			if o.defer then
				local why=(o.defer=="sword_owned" or o.defer=="covered_part") and "компонент уже собран"
					or o.defer=="strict" and "вне выбранной сборки Battlepass"
					or o.defer=="hero_route" and "не подходит герою и текущей сборке"
					or o.defer=="oracle_attack" and "Ораклу нужна магическая сборка"
					or o.defer=="horizon" and "слишком долго копить"
					or o.defer=="branch" and "не подходит ветка или бюджет"
					or o.defer=="covered" and "уже есть вампиризм"
					or o.defer=="skip_souvenir" and "несовместимый сувенир"
					or o.defer=="relic_delay" and "сохраняем основную сборку"
					or o.defer=="snap_mom" and "нет цели Slippers или не готова основная сборка"
					or o.defer=="veno_mom" and "MoM мешает применять способности Веномансера"
					or o.defer=="ally_aura" and "аура уже у союзника"
					or o.defer=="largo_crit" and "Ларго не атакует во время пения"
					or o.defer=="timing" and "рано по этапу" or "мало урона или времени на атаки"
				skipped[#skipped+1]=o.item:gsub("^item_","").." ("..why..")"
			end
		end
		plan_msg=plan_msg..string.format(" | PvE R%d %s/%s%s%s%s%s%s",ctx.round,ctx.phase,ctx.role,
			ctx.hurt and " lowHP" or "",ctx.dry and " lowMP" or "",
			ctx.share and string.format(" атаки %.0f%%",ctx.share*100) or "",
			ctx.income and string.format(" доход ~%.0f",ctx.income) or "",
			#skipped>0 and (" | пропуск "..table.concat(skipped,", ")) or "")
	end
	if (#items==0 and (cap_n>=B.max_items_cap() or money>=3500)) or B.is_final_shop() then
		local cards={}
		for _,o in ipairs(shop.offers or {}) do
			if o.item then
				cards[#cards+1]=string.format("%s=%d (%s)",o.item:gsub("^item_",""),math.floor(o.cost or 0),o.defer or o.tag or "?")
			end
		end
		local sp=shop.specials or {}
		plan_msg=plan_msg.." | витрина "..table.concat(cards,", ")..string.format(
			" | замена=%s бесплатно=%s готова=%s авто=%s только0=%s блок=%s",
			tostring(sp.reroll),tostring(sp.free_left),tostring(sp.reroll_ready),
			tostring(ui.auto_reroll:Get()),tostring(ui.roll_payment:Get()==0),tostring(buyer.reroll_blocked==true))
	end
	Log.Write(plan_msg)
	local sh_bp = use("assets.dc_shared")
	if sh_bp and sh_bp.push_log then sh_bp.push_log(plan_msg) end
	if sh_bp and sh_bp.think_log then sh_bp.think_log("BUILD", "plan:" .. ph, plan_msg, 2.0) end
end

-- Hearts have their own receipt. A change to gold alone can be caused by
-- a reroll or a manual purchase. Never resubmit an ambiguous paid action.
function B.settle_life(t,money,work)
	local j=buyer.life_job
	if not j and not (buyer.key=="life:0" and buyer.gold~=nil) then return false end
	local confirmed
	if j and j.visit==buyer.visit and buyer.key=="life:0" then
		if money~=j.sample then j.sample,j.sample_t=money,t end
		if money<j.before and t-j.sent>=0.65 and t-j.sample_t>=0.18 then
			local check={}
			B.read_lives(check,true)
			local n=check.measured_hearts
			if check.life_max_observed then n=math.min(4,j.filled+1) end
			if n and n>j.filled then confirmed=n end
		end
		if not confirmed and t-j.sent<2.8 then buyer.next=t+0.25;return true end
	end
	if confirmed then
		B._life_visit_floor=math.max(B._life_visit_floor or 0,confirmed)
		Log.Write(string.format("[Build] Жизни подтверждены %d -> %d, цена %d, баланс %d -> %d",j.filled,confirmed,j.price,j.before,money))
		buyer.misses=0
	else
		buyer.life_blocked=true
		buyer.skip["life:0"]=true
		Log.Write("[Build] Сердце не подтверждено, до следующего визита покупаю только предметы")
	end
	B._life_probe_gen=(B._life_probe_gen or 0)+1
	B._life_probe_key,B._life_probe_val=nil,nil
	buyer.life_job,buyer.gold,buyer.expect_cost=nil,nil,nil
	buyer.key,buyer.way,buyer.plan_logged=nil,1,false
	if work then work.money,work.planned=money,false end
	shop.batch,shop.next,buyer.next=nil,0,t+0.25
	return true
end

local function auto_buy()
	local t = os.clock()
	local work=B.shop_heartbeat(t)
	-- a bought augment or socket tool gets applied before the next purchase
	if buyer.socket then
		local sh_s = use("assets.dc_shared")
		if sh_s then sh_s.shop_active_at = t end
		socket_step()
		return
	end
	if buyer.tool_job then
		local sh_t = use("assets.dc_shared")
		if sh_t then sh_t.shop_active_at = t end
		if B.tool_step then B.tool_step() end
		return
	end
	if buyer.done or t < buyer.next then return end

	local money = gold()
	-- A disappearing Currency panel returns zero with no source. This
	-- differs from a visible zero, especially after buying the last life.
	if money==0 and B.last_gold_src=="none" and (buyer.gold~=nil or buyer.reroll_wait) then
		buyer.missing_balance_since=buyer.missing_balance_since or t
		if t-buyer.missing_balance_since<2.8 then buyer.next=t+0.15;return end
		buyer.gold,buyer.reroll_wait,buyer.craft_expect=nil,nil,nil
		buyer.pending_tool,buyer.pending_tool_aff=nil,nil
		finish_shopping("не удалось подтвердить остаток золота")
		return
	end
	buyer.missing_balance_since=nil
	if B.settle_life(t,money,work) then return end

	-- Evaluate pending shop reroll click
	if buyer.reroll_wait then
		local rw = buyer.reroll_wait
		if not force_read_shop(t) then return end
		local sp=shop.specials or {}
		local changed=not shop.unread and #(shop.offers or {})>=rw.cards and B.shop_signature(true)~=rw.sig
		local spent=rw.gold-money
		local free=rw.cost==0
		local counter_ok=not rw.free_left or (sp.free_left and sp.free_left<rw.free_left)
			or (rw.free_left==1 and (sp.reroll or 0)>0)
		local paid=not free and spent>0 and math.abs(spent-rw.cost)<=2
		local confirmed=changed and ((free and spent==0 and counter_ok) or paid)
		if not confirmed and t<rw.until_t then
			buyer.next=t+0.25
			return
		end
		buyer.reroll_wait=nil
		if paid then
			-- Account for the debit even if the shop never rendered the replacement.
			buyer.rerolls=(buyer.rerolls or 0)+1
			buyer.reroll_spent=(buyer.reroll_spent or 0)+spent
			buyer.paid_chain=(buyer.paid_chain or 0)+1
			B.shop_rerolls_done=buyer.rerolls
		end
		if not confirmed then
			buyer.reroll_blocked=true
			Log.Write(string.format("[Build] Замена не подтверждена, цена %d, списано %d, новые товары %s. Проверяю покупки без новых замен",
				rw.cost,spent,tostring(not not changed)))
		else
			if free then
				buyer.free_rerolls=(buyer.free_rerolls or 0)+1
				Log.Write(string.format("[Build] Бесплатный реролл лавки #%d (осталось %d)", buyer.free_rerolls, math.floor(money)))
			else
				Log.Write(string.format("[Build] Реролл лавки #%d за %d (осталось %d)", buyer.rerolls, math.floor(spent), math.floor(money)))
			end
			buyer.skip,buyer.pin_tries,buyer.misses={},{},0
		end
		buyer.plan_logged,buyer.zero_gold_tries,buyer.next=false,0,t+0.35
		return
	end

	-- Evaluate outcome of previous purchase packet (including 0g free inventory combines where gold doesn't drop!)
	if buyer.gold ~= nil then
		local receipt=B.craft_receipt(buyer.craft_expect,t,money) or B.part_receipt(buyer.active,t,money)
		if receipt=="wait" then return end
		if money < buyer.gold or receipt=="delivered" or receipt=="inventory" then
			local spent = math.max(0, buyer.gold - money)
			local ce = buyer.craft_expect
			buyer.craft_expect = nil
			if ce then
				local price_ok = ((ce.price or 0) == 0 and spent == 0)
					or ((ce.price or 0) > 0 and math.abs(spent - ce.price) <= math.max(80, ce.price * 0.25))
				if receipt=="unverified" or (ce.unknown and not price_ok) then
					Log.Write(string.format("[Build] СТОП craft: списано %dg (ожидалось %dg), но %s не появился в инвентаре — отключаем craft в этой лавке!",
						math.floor(spent), math.floor(ce.price or 0), tostring(ce.item or "?")))
					buyer.skip[ce.key or buyer.key or "?"] = true
					buyer.craft_disabled = true
					buyer.misses, buyer.way, buyer.gold = 0, 1, nil
					shop.next = 0
					buyer.next = t + 0.50
					return
				end
			end
			local rr_c = shop.specials and shop.specials.reroll
			local exp_c = buyer.expect_cost or (buyer.active and (buyer.active.cost or buyer.active.price))
			-- A manual reroll during a purchase must not acknowledge the order
			-- or send the next component to a different card in the same slot.
			-- A normal purchase can cost exactly as much as the roll itself.
			if not ce and rr_c and rr_c>0 and math.abs(spent-rr_c)<=2 and exp_c and math.abs(spent-exp_c)>2 then
				buyer.reroll_blocked,buyer.active,buyer.plan_logged=true,nil,false
				if buyer.key then buyer.skip[buyer.key]=true end
				Log.Write(string.format("[Build] Списано %dg (= цена реролла %dg вместо %s) — обновляем витрину лавки",
					math.floor(spent), math.floor(rr_c), tostring(buyer.last_part_name or buyer.key or "?")))
				if buyer.last_kind=="scroll" then buyer.socket=nil end
				buyer.pending_tool,buyer.pending_tool_aff,buyer.pending_cleanse,buyer.before_offer=nil,nil,nil,nil
				buyer.misses, buyer.way, buyer.gold, buyer.expect_cost = 0, 1, nil, nil
				shop.next = 0
				buyer.next = t + 0.45
				return
			end
			if work then
				work.money=money
				work.gear=true
			end
			if buyer.final and buyer.last_kind == "scroll" and not buyer.active and buyer.key then
				buyer.skip[buyer.key] = true
			end
			if receipt=="inventory" or receipt=="delivered" or (exp_c and math.abs(spent-exp_c)<=2) then
				buyer.paid_chain,buyer.deferred_buy=0,false
			end
			if buyer.last_mode then B.preferred_buy_way = buyer.last_mode end
			local buy_msg = string.format("[Build] Куплено %s за %d (осталось %d%s)",
				buyer.last_part_name or buyer.key or "?", math.floor(spent), math.floor(money),
				buyer.active and buyer.active.partial and ", часть" or "")
			if receipt=="inventory" then
				buy_msg=string.format("[Build] %s уже в инвентаре, жду обновления баланса",buyer.last_part_name or buyer.key or "?")
			elseif exp_c and math.abs(spent-exp_c)>2 then
				buy_msg=string.format("[Build] После запроса %s баланс изменился на %d, ожидалось %d, осталось %d",
					buyer.last_part_name or buyer.key or "?",math.floor(spent),math.floor(exp_c),math.floor(money))
			end
			Log.Write(buy_msg)
			local sh_bb = use("assets.dc_shared")
			if sh_bb and sh_bb.push_log then sh_bb.push_log(buy_msg) end
			buyer.misses, buyer.way = 0, 1
			buyer.gold, buyer.expect_cost = nil, nil
			if buyer.last_kind=="offer" and buyer.before_offer and exp_c and math.abs(spent-exp_c)<=2 then
				buyer.direct_parts=buyer.direct_parts or {}
				for _,row in ipairs(buyer.before_offer) do
					row.visit=buyer.visit
					buyer.direct_parts[row.idx]=row
				end
			end
			buyer.before_offer=nil
			if buyer.pending_cleanse and (not exp_c or math.abs(spent-exp_c)>2) then
				buyer.pending_tool,buyer.pending_cleanse,buyer.pending_tool_aff=nil,nil,nil
			end
			if buyer.pending_tool then
				buyer.tool_job = {
					tool = buyer.pending_tool, cleanse=buyer.pending_cleanse,
					started = t,
					until_t = t + 4.8,
					clicked = false,
					before_aff = buyer.pending_tool_aff or affix_set(),
				}
				if buyer.pending_cleanse then
					buyer.cleanse_paid=buyer.cleanse_paid or {}
					buyer.cleanse_paid[buyer.pending_cleanse.id]=true
					buyer.pending_cleanse=nil
				end
				buyer.pending_tool, buyer.pending_tool_aff = nil, nil
			end
			if buyer.last_part_name == "item_aghanims_shard" then
				B.shard_bought_at = t
				if buyer.key then buyer.skip[buyer.key] = true end
				buyer.plan_logged = false
			end
			if buyer.active then
				buyer.active.wait_ui_until = t + 1.8
				buyer.active.last_spent_at = t
				buyer.active.sig_after = B.inv_signature()
				if buyer.active.partial then
					if receipt=="inventory" or not exp_c or math.abs(spent-exp_c)<=2 then
						B.part_paid(buyer.active,t)
					end
					buyer.active = nil
				end
			end
			-- The next decision reads the settled inventory and offers. A
			-- second simulation here would only see the purchase animation.
			buyer.next = t + (receipt=="inventory" and 0.62 or 0.30)
			return
		else
			buyer.misses = buyer.misses + 1
			buyer.way = buyer.way + 1
			buyer.gold = nil
			buyer.craft_expect = nil
			buyer.pending_tool,buyer.pending_tool_aff,buyer.pending_cleanse,buyer.before_offer=nil,nil,nil,nil
			local max_way = buyer.active and 4 or (buyer.last_kind == "craft" and 4 or 2)
			if buyer.way > max_way then
				-- Failed delivery is not evidence that the shelf is bad.
				if buyer.active or buyer.last_kind=="craft" then buyer.reroll_blocked=true end
				local pinfo = buyer.last_part_name and string.format(" (id=%s, free=%d)", tostring(ITEM_IDS[buyer.last_part_name]), B.free_total_slots()) or ""
				Log.Write("[Build] Не удалось купить " .. tostring(buyer.last_part_name or buyer.key) .. pinfo .. ", пропуск")
				if buyer.active and buyer.active.partial and buyer.active.last_part_idx ~= nil then
					buyer.skip[(buyer.key or "?") .. ":p" .. tostring(buyer.active.last_part_idx)] = true
				else
					buyer.skip[buyer.key or "?"] = true
				end
				buyer.way = 1
				buyer.active = nil
			elseif buyer.active then
				-- Retry the exact same component using the next delivery method (net+affix / row JS / net no-affix / root JS)
				buyer.active.last_part_idx = nil
				buyer.active.wait_ui_until = 0
			end
		end
	end

	buyer.next = t + 0.70
	if buyer.misses >= 11 then
		finish_shopping("слишком много отказов")
		return
	end

	-- Atomic completion of a started multi-part card (never leave orphaned Staff/Helm behind!)
	if buyer.active then
		local act = buyer.active
		if not force_read_shop(t) then return end
		-- Done if owned count of finished item increased
		if B.count_owned(act.item) > act.before_count then
			Log.Write("[Build] Собрано полностью: " .. tostring(act.item))
			buyer.active,buyer.plan_logged = nil,false
			B.sockets_full_sig = nil
			buyer.next = t + 0.35
			return
		end
		if B.purchase_block(act.item,true) then
			buyer.active,buyer.plan_logged,buyer.next=nil,false,t+0.12
			Log.Write("[Build] Остановлена начатая сборка "..tostring(act.item).." (повторная проверка)")
			return
		end
		local offer = B.find_offer(act.slot, act.item)
		if act.manual_pin and offer and not B.keep_pin(offer) then
			buyer.active=nil
			return
		end
		if not offer then
			Log.Write("[Build] Карточка завершена/закрыта: " .. tostring(act.item))
			buyer.active = nil
			buyer.next = t + 0.35
			return
		end
		-- Wait briefly for UI to flip the just-bought row to OwnedItem so we never double-buy it
		if act.last_part_idx ~= nil and t < (act.wait_ui_until or 0) then
			for _, pt in ipairs(offer.parts or {}) do
				if pt.index == act.last_part_idx and not pt.owned then
					buyer.next = t + 0.25
					return
				end
			end
			act.last_part_idx = nil
		end
		if covered(offer) or not B.plan_allows(shop.strategy,offer,shop.counts)
			or (act.partial and not act.manual_pin and not B.partial_useful(shop.strategy,offer,money,B.is_final_shop())) then
			buyer.active,buyer.plan_logged,buyer.next=nil,false,t+0.12
			return
		end
		local next_part = B.next_unowned_part(offer, act.last_part_idx, act.partial and money or nil)
		if not next_part then
			local still_missing = act.partial and B.next_unowned_part(offer, nil, nil) or nil
			if still_missing then
				-- Finished buying all affordable components of a partial craft (e.g. bought Ogre Axe for Sange):
				-- remember & pin the card immediately so it stays for the next backstage shop!
				buyer.crafted_items = buyer.crafted_items or {}
				buyer.crafted_items[act.item] = true
				if ui.auto_pin and ui.auto_pin:Get() and not offer.pinned and offer.slot ~= nil then
					if B.send_lock_item(offer.slot, offer.item, true) then
						offer.pinned = true
						buyer.pin_tries = buyer.pin_tries or {}
						buyer.pin_tries[string.format("slot:%d:%s:1", math.floor(offer.slot), offer.item)] = 1
						shop.next = 0
						buyer.pin_next = t + 0.45
						Log.Write(string.format("[Build] Куплена часть %s — закрепили карточку для докрафта (осталось %d)",
							(act.item or "?"):gsub("^item_", ""), math.floor(money)))
					end
				end
			elseif not act.partial then
				Log.Write("[Build] Все части куплены: " .. tostring(act.item))
			end
			buyer.active = nil
			buyer.next = t + 0.50
			return
		end
		if next_part.price and next_part.price > money then
			Log.Write(string.format("[Build] Не хватило золота дособрать %s (%s стоит %d, есть %d) — закрепляем",
				tostring(act.item), tostring(next_part.item), math.floor(next_part.price), math.floor(money)))
			buyer.crafted_items = buyer.crafted_items or {}
			buyer.crafted_items[act.item] = true
			if ui.auto_pin and ui.auto_pin:Get() and not offer.pinned and offer.slot ~= nil then
				if B.send_lock_item(offer.slot, offer.item, true) then
					offer.pinned = true
					buyer.pin_tries = buyer.pin_tries or {}
					buyer.pin_tries[string.format("slot:%d:%s:1", math.floor(offer.slot), offer.item)] = 1
					shop.next = 0
					buyer.pin_next = t + 0.45
				end
			end
			buyer.skip[pick_key(offer)] = true
			buyer.active = nil
			return
		end
		if t - act.started > 18 then
			Log.Write("[Build] Таймаут сборки карточки " .. tostring(act.item))
			buyer.skip[pick_key(offer)] = true
			buyer.active = nil
			return
		end
		buyer.key = pick_key(offer)
		buyer.last_part_name = next_part.item or ("part#" .. tostring(next_part.index))
		local ok_s, sent, mode = send_purchase(offer, buyer.way, money, next_part)
		if mode == "wait_lock" then return end
		if ok_s and sent then
			act.last_part_idx = type(sent) == "table" and sent.index or nil
			buyer.last_mode = mode
			buyer.gold = money
			buyer.expect_cost = next_part.price or 0
		else
			buyer.skip[buyer.key] = true
			buyer.active = nil
		end
		return
	end

	-- Fresh visit / next item from plan: wait up to 2 short beats if Panorama hasn't populated gold or shop cards yet
	if not buyer.plan_logged then
		local tries = buyer.zero_gold_tries or 0
		if tries < 2 and (money == 0 or #(shop.offers or {}) == 0) then
			scope.cached["Currency"], scope.cached["ShopFrame"], scope.cached["BasicItemsContainer"] = nil, nil, nil
			if not force_read_shop(t) then return end
			money = gold()
			if money == 0 or #(shop.offers or {}) == 0 then
				buyer.zero_gold_tries = tries + 1
				buyer.next = t + 0.55
				return
			end
		end
	end
	if not force_read_shop(t) then return end
	money = shop.money or gold()
	if money>0 and not buyer.visit_money then buyer.visit_money=money end
	if shop.unread and (buyer.zero_gold_tries or 0)<2 then
		buyer.zero_gold_tries=(buyer.zero_gold_tries or 0)+1
		buyer.next=t+0.35
		return
	end
	if work then work.planned,work.money=true,money end
	log_shop_plan(money)

	local cur_sig = B.socket_signature()
	local final_s = B.is_final_shop()
	if B.reserve_paid_part(t,money,final_s) then return end
	if B.sell_spare_part(t) then return end
	if final_s and buyer.final and (buyer.final.pending or buyer.final.bought) then
		if scope.final_shop.step(t,money,pick_key) then return end
		buyer.final.bought = nil
	end
	local sh_act = use("assets.dc_shared")
	if sh_act and sh_act.chest_before_shop and sh_act.chest_before_shop() then
		buyer.next=t+0.20
		return
	end
	local life = shop.specials and shop.specials.life
	local life_key = life and pick_key(life) or "life:0"
	local want_life_prio, life_why = B.want_life_priority(life)
	local want_max_life = want_life_prio and not buyer.life_blocked and not buyer.skip[life_key]
		and B.spend_allowed(shop.strategy,life,money,life and life.price)
	local pick
	-- The reserve may defer a spare life, never the first or a pre-boss life.
	-- Only the current offer can authorize a life purchase, including retries.
	-- The plan may predate a purchase, a teammate reward or a slider change.
	if want_life_prio and not buyer.life_blocked and not buyer.skip[life_key] and money>=life.price then
		local check={}
		B.read_lives(check,true)
		local fresh=check.life
		if fresh then
			fresh.filled=math.max(fresh.filled,life.filled)
			life=fresh
		end
		want_max_life,life_why=B.want_life_priority(fresh)
		if want_max_life then want_max_life=B.spend_allowed(shop.strategy,fresh,money,fresh.price) end
	end
	if want_max_life and money>=life.price then
		pick = life
		if sh_act and sh_act.think_log then
			sh_act.think_log("BUILD", "life:" .. tostring(life_why),
				string.format("Покупаю жизнь (%dg, золото=%dg, режим=%s)", math.floor(life.price or 0), math.floor(money), tostring(life_why)), 2.0)
		end
	end
	if not pick then
		local save
		pick,save=B.manual_choice(money,final_s)
		if save then
			-- Saving for a manual target blocks spending but must not lose available upgrades.
			if B.manage_pins(money,save) then
				if sh_act then sh_act.shop_active_at = t end
				buyer.next = t + 0.45
				return
			end
			if not want_max_life and B.pinned_start(save,money,math.max(save.cost or 0,save.parts_sum or 0),B.owned_cap_count(shop.state),B.free_total_slots()) then
				pick={}
				for key,val in pairs(save) do pick[key]=val end
				pick.kind="part"
			else
				finish_shopping("копим на закреплённый вручную "..save.item)
				return
			end
		end
	end
	if not pick then
		for _, projected in ipairs(shop.picked or {}) do
			local p=projected.live or projected
			local k = pick_key(p)
			if (not projected.live or (p.gain or 0)>0) and p.kind~="life" and B.spend_allowed(shop.strategy,p,money)
				and (p.kind~="part" or (B.partial_useful(shop.strategy,p,money,final_s) and B.can_reserve_part(p,shop.offers,final_s))) and not p.defer and not B.purchase_block(p.item) and not buyer.skip[k] and not (final_s and p.kind == "scroll") then
				if p.kind == "craft" and (p.cost or 0) <= money then
					if buyer.craft_disabled then
						buyer.skip[k] = true
					else
						-- Ready "CRAFTABLE FROM INVENTORY" recipe combines owned components and FREES slots (works even at 9/9!)
						pick = p
						break
					end
				elseif p.kind == "scroll" and B.sockets_full_sig and B.sockets_full_sig == cur_sig then
					buyer.skip[k] = true
					Log.Write("[Build] Пропуск свитка (нет пустых сокетов)")
				elseif p.parts and p.slot ~= nil then
					local need_gold = math.max(p.cost or 0, p.parts_sum or 0)
					local buyable, why_no = B.all_parts_buyable(p)
					local fits, free_tot
					if p.kind == "part" then
						free_tot = B.free_total_slots()
						fits = free_tot >= 1
					else
						fits, free_tot = B.slots_can_fit(p)
					end
					local owned_all = math.max(B.card_part_counts(p), B.effective_owned_parts(p, shop.counts))
					local has_pair = B.owned_pair_upgrade(p.item, shop.counts or {}, shop.view) ~= nil
					local active_free = (shop.state and shop.state.free) or 0
					local cap_ok = (final_s and p.kind == "part" and active_free >= 1)
						or B.cap_allows(p.item, owned_all, shop.state, p.is_core, p.cost, has_pair, p.pinned, shop.view)
					if not cap_ok then
						buyer.skip[k] = true
						Log.Write(string.format("[Build] Пропуск %s: лимит предметов (%d/%d, только апгрейды)",
							tostring(p.item):gsub("^item_", ""), math.floor(B.owned_cap_count(shop.state)), math.floor(B.max_items_cap())))
					elseif not buyable then
						buyer.skip[k] = true
						Log.Write("[Build] Пропуск " .. tostring(p.item) .. ": " .. tostring(why_no))
					elseif money < need_gold then
						buyer.skip[k] = true
					elseif not fits then
						buyer.skip[k] = true
						Log.Write(string.format("[Build] Пропуск %s: мало слотов (свободно %d)", tostring(p.item), math.floor(free_tot or 0)))
					else
						pick = p
						break
					end
				elseif (p.cost or 0) <= money then
					local is_equip_lto = p.kind == "offer" and p.item
						and p.item ~= "item_aghanims_shard"
						and not p.item:find("^item_dark_carnival_relic_")
						and not TOOL_GOLD[p.item]
					local lto_pair = is_equip_lto and B.owned_pair_upgrade(p.item, shop.counts or {}, shop.view) ~= nil
					if is_equip_lto and not B.cap_allows(p.item, 0, shop.state, p.is_core, p.cost, lto_pair, false, shop.view) then
						buyer.skip[k] = true
						Log.Write(string.format("[Build] Пропуск LTO %s: лимит предметов (%d/%d, только апгрейды)",
							tostring(p.item):gsub("^item_", ""), math.floor(B.owned_cap_count(shop.state)), math.floor(B.max_items_cap())))
					elseif is_equip_lto and B.free_total_slots() < 1 then
						buyer.skip[k] = true
						Log.Write("[Build] Пропуск LTO " .. tostring(p.item) .. ": нет свободных слотов (9/9)")
					else
						pick = p
						break
					end
				end
			end
		end
	end

	-- The optimizer can omit a live card (slot tax or projected purchases).
	-- Check outstanding build targets before replacing the shelf, including
	-- unpinned components. Never buy an unrelated card just to spend gold.
	local can_defer=pick and B.search_before_purchase(pick,money)
	if not pick or can_defer then
		local best_pin, best_pm
		for _, o in ipairs(shop.offers or {}) do
			local k = pick_key(o)
			if not o.defer and o.item and o.parts and o.slot ~= nil and not buyer.skip[k] and B.plan_allows(shop.strategy,o) and not B.purchase_block(o.item) and not B.NEVER_BUY[o.item] and not already_owned(o) then
				local owned_all, owned_real = B.card_part_counts(o)
				local eff_owned = math.max(owned_all, B.effective_owned_parts(o, shop.counts))
				local started = owned_real > 0 or (buyer.crafted_items and buyer.crafted_items[o.item] == true)
				local curse_bad = (o.aug_fit == "curse") and not o.is_core
				local rank=B.plan_rank(shop.strategy,o)
				local goal=(rank>0 or B.wanted(o.item)) and not o.replaced and (o.gain or 0)>0
					and o.plan_reason~="reserve" and o.aug_fit~="curse"
					and not (shop.save_target and shop.save_target.kind=="craft")
				local committed=(o.pinned or started) and not curse_bad
					and ((o.mult or 0) >= ((final_s and started) and 0.60 or 0.80) or o.is_ach_relic or o.is_ach_relic_part)
				if (goal or committed) and not B.route_blocked(shop.strategy,o,shop.counts) then
					local need_gold = math.max(o.cost or 0, o.parts_sum or 0)
					local has_pair = B.owned_pair_upgrade(o.item, shop.counts or {}, shop.view) ~= nil
					if need_gold > 0 and money >= need_gold and B.spend_allowed(shop.strategy,o,money,need_gold)
						and B.cap_allows(o.item, eff_owned, shop.state, o.is_core, o.cost, has_pair, o.pinned)
						and B.all_parts_buyable(o) and B.slots_can_fit(o) then
						local pm = rank + B.meta_grade(shop.strategy,o)*5 + (started and 2.0 or 0) + (o.is_core and 1.0 or 0) + (o.mult or 0)
						if not best_pin or pm > best_pm then best_pin, best_pm = o, pm end
					end
				end
			end
		end
		if best_pin then
			pick,can_defer = best_pin,false
			Log.Write(string.format("[Build] Покупаем по сборке или закрепу %s за %dg (items=%d/%d)",
				(pick.item or "?"):gsub("^item_", ""), math.floor(pick.cost or 0),
				math.floor(B.owned_cap_count(shop.state)), math.floor(B.max_items_cap())))
		end
	end

	-- Save for an unaffordable life ONLY when lives policy actually wants one, truly on last life (0-1 hearts),
	-- NOT in the final pre-boss shop, and within <=1000g (>=75% already in hand).
	local last_life = want_max_life and life and (life.filled or 0) <= 1
	local saving_last_life = (not final_s) and last_life and life.price and money < life.price
		and money >= life.price * 0.75 and (life.price - money) <= 1000
	if pick and pick.scroll_check and buyer.scroll_check~=pick.scroll_check then
		buyer.scroll_check=pick.scroll_check
		Log.Write("[Build] Сравнение примочки и сборки (цена/польза) "..pick.scroll_check.." выбор="..(pick.item or pick.kind))
	end
	if pick and saving_last_life and pick.kind ~= "life" and pick.kind ~= "craft" then
		if B.manage_pins(money) then
			if sh_act then sh_act.shop_active_at = t end
			buyer.next = t + 0.45
			return
		end
		finish_shopping(string.format("копим %d/%d на последнюю жизнь", math.floor(money), math.floor(life.price)))
		return
	end

	if not pick then
		if not final_s and not saving_last_life and B.last_shop_check(t,money,false) then return end
		-- Late-game 6/6 weak-slot swap (e.g. 27k gold stuck with orphaned raw components like Blade of Alacrity / Talisman of Evasion)
		if not saving_last_life and B.try_swap_weak_slot and B.try_swap_weak_slot(money, final_s, t) then
			if sh_act then sh_act.shop_active_at = t end
			buyer.next = t + 0.65
			return
		end
		-- Try step-by-step partial crafting of an unaffordable core/build card BEFORE rerolling or leaving!
		if not saving_last_life then
			local p_offer, p_part = B.pick_partial_craft(money)
			if p_offer and p_part then
				local pk = pick_key(p_offer)
				if pk ~= buyer.key then buyer.way = 1 end
				buyer.key = pk
				buyer.active = {
					item = p_offer.item,
					slot = p_offer.slot,
					started = t,
					before_count = B.count_owned(p_offer.item),
					last_part_idx = nil,
					wait_ui_until = 0,
					partial = true, was_pinned = p_offer.pinned,
				}
				buyer.last_part_name = p_part.item or ("part#" .. tostring(p_part.index))
				Log.Write(string.format("[Build] Пошаговый крафт %s: берём %s (%d/%d)",
					(p_offer.item or "?"):gsub("^item_", ""),
					(buyer.last_part_name):gsub("^item_", ""),
					math.floor(p_part.price or 0), math.floor(money)))
				local ok_s, sent, mode = send_purchase(p_offer, buyer.way, money, p_part)
				if mode == "wait_lock" then buyer.active = nil; return end
				if ok_s and sent then
					if sh_act then sh_act.shop_active_at = t end
					buyer.active.last_part_idx = type(sent) == "table" and sent.index or nil
					buyer.last_mode = mode
					buyer.gold = money
					buyer.expect_cost = p_part.price or 0
					return
				else
					buyer.skip[pk .. ":p" .. tostring(p_part.index)] = true
					buyer.active = nil
				end
			end
		end

		if final_s then
			local busy
			busy, pick = scope.final_shop.step(t, money, pick_key)
			if busy then return end
			can_defer=pick and B.search_before_purchase(pick,money)
		end
	end
	if not pick or can_defer then
		-- Manage Pin/Lock toggles BEFORE rerolling or exiting so partially crafted / save_target cards survive!
		if B.manage_pins(money) then
			if sh_act then sh_act.shop_active_at = t end
			buyer.next = t + 0.45
			return
		end

		local do_reroll, rcost = B.can_reroll(money, life, want_max_life)
		if do_reroll then
			local sig_before = B.shop_signature(true)
			if B.trigger_reroll(1,rcost) then
				if pick then
					buyer.deferred_buy=true
					Log.Write("[Build] Замена до покупки альтернативы "..tostring(pick.item or pick.kind))
				end
				if sh_act then
					sh_act.shop_active_at = t
					if sh_act.think_log then
						sh_act.think_log("BUILD", "reroll:" .. tostring(math.floor(money)),
							string.format("Реролл лавки (цена=%dg, золото=%dg)", math.floor(rcost or 0), math.floor(money)), 1.5)
					end
				end
				buyer.gold, buyer.expect_cost = nil, nil
				buyer.reroll_wait = {
					sig = sig_before,
					cards = #shop.offers,
					gold = money,
					cost = rcost,
					free_left = shop.specials.free_left,
					way = 1,
					until_t = t + 2.4,
				}
				buyer.next = t + 0.70
				return
			else
				buyer.reroll_blocked = true
				Log.Write("[Build] Замена отменена при повторной проверке кнопки или отказе интерфейса")
			end
		end
	end
	if not pick and final_s then
		if B.last_shop_check(t,money,true) then return end
		if life and ui.final_hearts:Get() and (ui.max_lives:Get() or ui.boss_lives:Get())
			and ui.target_lives_boss:Get()>0 and not buyer.life_blocked and not buyer.skip[life_key] then
			local check={}
			B.read_lives(check,true)
			local f=check.life
			if f and f.price and f.price>0 and f.price<=money and check.measured_hearts
				and f.filled>=life.filled and f.filled>=(B._life_visit_floor or 0)
				and f.filled<(f.raw_total or 0) then pick=f end
		end
		if not pick then
			local sp=shop.specials or {}
			local ok,reason=B.roll_enabled(sp.reroll,money)
			Log.Write(string.format("[Build] Финал: остаток %d, замена %s, %s, потрачено на поиск %d",
				money,tostring(sp.reroll),ok and "нет подходящих слотов или кнопка недоступна" or reason,buyer.reroll_spent or 0))
		end
	end
	if not pick then
		local why = shop.save_target
			and string.format("копим на %s (%d%s)", (shop.save_target.item or "?"):gsub("^item_", ""),
				math.floor(shop.save_target.cost or 0), shop.save_target.pinned and ", закреплён" or "")
			or (final_s and "финальный закуп завершён" or "нет выгодных покупок")
		finish_shopping(why)
		return
	end

	if sh_act then sh_act.shop_active_at = t end

	local key = pick_key(pick)
	if key ~= buyer.key then buyer.way = 1 end
	buyer.key = key
	if pick.parts and pick.slot ~= nil then
		local is_part_step = (pick.kind == "part")
		buyer.active = {
			item = pick.item,
			slot = pick.slot,
			started = t,
			before_count = B.count_owned(pick.item),
			last_part_idx = nil,
			wait_ui_until = 0,
			partial = is_part_step, was_pinned = pick.pinned,
			manual_pin = B.keep_pin(pick),
		}
		local first_part = B.next_unowned_part(pick, nil, is_part_step and money or nil)
		buyer.last_part_name = first_part and (first_part.item or ("part#" .. tostring(first_part.index))) or pick.item
		local ok_s, sent, mode = send_purchase(pick, buyer.way, money, first_part)
		if mode == "wait_lock" then buyer.active = nil; return end
		if ok_s and sent then
			if sh_act and sh_act.think_log then
				sh_act.think_log("BUILD", "buy:" .. tostring(buyer.last_part_name),
					string.format("Покупаю %s (для %s, цена=%dg, золото=%dg, тег=%s)",
						tostring(buyer.last_part_name or "?"):gsub("^item_", ""),
						tostring(pick.item or "?"):gsub("^item_", ""),
						math.floor((first_part and first_part.price) or pick.cost or 0),
						math.floor(money), tostring(pick.tag or pick.kind or "")), 1.0)
			end
			buyer.active.last_part_idx = type(sent) == "table" and sent.index or nil
			buyer.last_mode = mode
			buyer.gold = money
			buyer.expect_cost = first_part and first_part.price or pick.cost or pick.price or 0
		else
			Log.Write("[Build] Невозможно купить " .. key)
			buyer.skip[key] = true
			buyer.active = nil
		end
	else
		buyer.last_kind = pick.kind
		buyer.last_part_name = (pick.kind == "life" and (pick.tag or "life")) or pick.item or (pick.aug and pick.aug.ability) or pick.kind
		if pick.kind == "craft" then
			buyer.craft_expect = {
				key = key,
				item = pick.item,
				unknown = pick.unknown_craft == true,
				before = pick.item and B.count_owned(pick.item) or 0,
				sig = pick.unknown_craft and B.craft_signature() or nil,
				sent = t,
				price = pick.cost or pick.price or 0,
			}
		else
			buyer.craft_expect = nil
		end
		local ok_s, _, mode = send_purchase(pick, buyer.way, money)
		if mode == "wait_lock" then buyer.craft_expect=nil;return end
		if ok_s then
			if pick.kind=="life" then
				buyer.life_job={sent=t,visit=buyer.visit,filled=pick.filled,before=money,price=pick.price}
			end
			buyer.gold = money
			buyer.expect_cost = pick.cost or pick.price or 0
		else
			Log.Write("[Build] Невозможно купить " .. key)
			buyer.skip[key] = true
			buyer.craft_expect = nil
		end
	end
end

scope.affix_set = affix_set
scope.buyer = buyer
scope.net = net
scope.selfplay_on = selfplay_on
scope.socket_step = socket_step
scope.auto_buy = auto_buy
end
