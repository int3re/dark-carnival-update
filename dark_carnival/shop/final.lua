return function(scope)
local B, buyer, shop = scope.B, scope.buyer, scope.shop
local F = {}
	-- Keep failed destinations through a brief reopen of the same shop.
	local retry
scope.final_shop = F

-- The normal queue waits for the shop to close. In the last shop use direct
-- placement only. Closing the inventory grid here can dismiss the whole shop.
local function allowed(name, hk, known)
	local n = name:gsub("^item_dark_carnival_affix_", "")
	if B.block_auto_affix(n) then return false end
	if B.augment_relic(n) then return known end
	return (hk ~= "" and n:sub(1,#hk+1) == hk.."_") or n:match("^item_")
		or n:match("^support_") or n:match("^event_npc_")
end

local function wake(t)
	local sh = scope.use("assets.dc_shared")
	if sh then sh.shop_active_at = t end
	buyer.next = t+0.18
	return true
end

-- Returns busy while waiting for one placement, otherwise an affordable scroll
-- (if any). Never buy an augment without a matching empty equipped socket.
function F.step(t, money, key)
	local hero = Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then return false end
	local lib = B.AUG or scope.use("assets.dc_augments")
	local by_item,slotted,counts,ids=lib.read_affix_manager(B.game_mode())
	-- Backpack purchases never create a new equipped socket. Keep the
	-- failure budget across backpack changes and short shop reopens.
	if B.pending_loose_move then return wake(t) end
	local sig = B.socket_signature()
	if not retry or retry.hero~=hero or retry.sig~=sig or t<retry.last or t-retry.last>35 then
		retry={hero=hero,sig=sig,failed={},misses={},slots={}}
	end
	retry.last=t
	local f = buyer.final
	if not f or f.sig ~= sig or f.misses~=retry.misses then
		local same=f and f.hero==hero and t>=f.start
		f = {hero=hero,sig=sig, start=t, misses=retry.misses, placed={},
			pending=same and f.pending or nil,bought=same and f.bought or nil}
		buyer.final=f
	end
	local pending = f.pending
	if pending then
		-- The change event is global and the item may have changed slots.
		-- Track the specific scroll, including a manual move to another item.
		local value=ids[pending.item] and ids[pending.item][pending.socket]
		local result=B.socket_result(pending,value,slotted)
		if result=="lost" or result=="recycled" then
			B.retire_socket(pending,result)
			f.pending=nil
			return wake(t)
		elseif result then
			if result=="landed" and not value then B.hold_socket(pending,t) end
			B.slotted_affixes = B.slotted_affixes or {}
			B.slotted_affixes[pending.id] = true
			f.placed[pending.id] = true
			B.trace_socket(result=="landed" and "final-confirm" or "final-redirect",pending.id,pending.slot)
			retry.stalls=0
			retry.failed[pending.id]=nil
			if result=="landed" then retry.slots[pending.slot]=nil end
			if retry.unplaced==pending.id then retry.unplaced=nil end
			f.pending = nil
			Log.Write("[Build] Финал — подтверждена вставка #" .. pending.id)
		elseif not value and t-pending.at>=1.15 and B.socket_progress(pending) then
			B.hold_socket(pending,t)
			B.bad_affixes=B.bad_affixes or {}
			B.bad_affixes[pending.id]=t
			B.trace_socket("final-grid-filled",pending.id,pending.slot)
			f.pending=nil
			retry.stalls=0
			if retry.unplaced==pending.id then retry.unplaced=nil end
		elseif t-pending.at < 1.15 then return wake(t)
		else
			B.hold_socket(pending,t,counts[pending.item] and 2)
			f.misses[pending.id] = (f.misses[pending.id] or 0)+1
			retry.stalls=(retry.stalls or 0)+1
			retry.failed[pending.id]=pending.slot
			B.need_hud_loose_click=true
			B.trace_socket("final-timeout",pending.id,pending.slot)
			if pending.paid then retry.unplaced=pending.id end
			retry.slots[pending.slot]=(retry.slots[pending.slot] or 0)+1
			f.pending = nil
			Log.Write("[Build] Финал — нет подтверждения вставки #" .. pending.id)
		end
	end
	local view=lib.charge_grid(hero,counts,by_item,ids,scope.read_grid(true))
	if #view.cells == 0 and t-f.start < 1.2 then return wake(t) end
	local free=false
	for _,cell in ipairs(view.cells) do
		for _,sock in ipairs(cell.sockets) do if sock.empty then free=true;break end end
		if free then break end
	end
	if not free then return false end
	local stalled=(retry.stalls or 0)>=3
	B.sockets_full_sig = nil
	local v = B.stats_view()
	local prof = scope.hero_profile(v)
	local ctx = {affix_by_item=by_item, sock_counts=counts, keep_score=B.keep_score, augment_relic=B.augment_relic,
		item_data=scope.ITEM_DATA, prof=prof, v=v, state=shop.state}
	local blocked=B.socket_blocks(hero,t)
	for key,n in pairs(retry.slots) do if stalled or n>=2 then blocked[key]=true end end
	ctx.bad_slots=blocked
	local function target(aug, name, id)
		if lib.classify(aug,name) == "curse" then return end
		local previous=id and retry.failed[id]
		local avoid=previous and not blocked[previous]
		if avoid then blocked[previous]=true end
		local adv=lib.best_socket(view,aug,name,hero,ctx)
		if avoid then blocked[previous]=nil end
		if adv and adv.kind=="place" then
			local dst=adv.target
			-- After a series of timeouts never spend on a HUD-only socket.
			if not stalled or (counts[Entity.GetIndex(dst.item)] or 0)>dst.sock.index then return dst end
		end
	end
	local hk = scope.hero_key():lower()
	local cur,owners={},{}
	if not stalled or f.bought then cur,owners=scope.affix_set() end
	local own,uncertain=B.track_rewards(cur,owners or {},t)
	local candidates = {}
	local covered=B.socket_coverage(view,cur,slotted)
	local managed = next(slotted) ~= nil and next(counts) ~= nil
	local queued = {}
	for _, id in ipairs(B.loose_queue or {}) do queued[id]=true end
	for id,name in pairs(cur) do
		local known = own[id] or queued[id] or (B.deferred_loose and B.deferred_loose[id]) or id==f.bought
		-- The global ability list and shop_new_affixes include allies.
		-- A generic affix seen there alone is not a placement candidate.
		local own_skill=hk~="" and name:find("affix_"..hk.."_",1,true)
		if (not uncertain[id] or id==f.bought) and (not stalled or id==f.bought) and (known or own_skill) and allowed(name,hk,known)
			and not (B.perm_bad_affixes and B.perm_bad_affixes[id]) and not slotted[id] and not f.placed[id] and (f.misses[id] or 0)<2
			and (managed or known) and not covered[id] and not (B.slotted_affixes and B.slotted_affixes[id])
			and not (B.bad_affixes and B.bad_affixes[id]) then
			local rank = id==f.bought and 4 or (own_skill and 3 or 2)
			candidates[#candidates+1] = {id=id,name=name,rank=rank-(f.misses[id] or 0)*5}
		end
	end
	table.sort(candidates,function(a,b) if a.rank==b.rank then return a.id<b.id end return a.rank>b.rank end)
	for _,c in ipairs(candidates) do
		local dst=target(nil,c.name,c.id)
		if dst and t-f.start < 12 then
			local item=Entity.GetIndex(dst.item)
			f.pending={id=c.id,scroll=B.scroll_handles and B.scroll_handles[c.id],host=dst.item,name=c.name,empty=true,item=item,socket=dst.sock.index,dest=item..":"..dst.sock.index,slot=dst.slot..":"..dst.sock.index,at=t}
			f.pending.paid=c.id==f.bought
			scope.net.send("dark_carnival_move_affix", {{"affix",c.id},{"dest_item",item},{"dest_slot",-1},{"dest_socket",dst.sock.index}})
			Log.Write(string.format("[Build] Финал — вставляю #%d в %s, гнездо %d", c.id,Ability.GetName(dst.item),dst.sock.index))
			return wake(t)
		end
	end
	-- A failed purchase placement must not turn into a second purchase.
	if retry.unplaced and not slotted[retry.unplaced] then return false end
	retry.unplaced=nil
	local best, score
	for _,p in ipairs((shop.specials and shop.specials.scrolls) or {}) do
		local cost = p.price or p.cost
		local value = p.aug and p.aug.worth or 0
		if p.index ~= nil and cost and cost>0 and cost<=money and value>0 and not p.is_curse and p.aug.fit ~= "bad" and not buyer.skip[key(p)]
			and target(p.aug,nil) and (not best or value>score or (value==score and cost<best.cost)) then
			p.cost=cost
			best,score=p,value
		end
	end
	return false,best
end
end
