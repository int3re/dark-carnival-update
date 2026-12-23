return function(scope)
local B,ui,items=scope.B,scope.ui,scope.ITEM_DATA
local clamp=B.clamp
local function owned(st,id)
	return B.same_count(st.counts,id)>0
end
-- Popular end items are alternatives. A completed personal lifesteal
-- route is a commitment. An ally's aura or a loose mask isn't one.
local aura_path={item_vladmir=true,item_ristuls_devotion=true,item_wraith_pact=true}
local function sustain_conflict(p,id,counts)
	if not p or not p.sustain_pair or (id~="item_satanic" and not aura_path[id]) then return false end
	counts=counts or p.counts
	if B.wanted(id) then return false end
	if id=="item_satanic" then
		return B.same_count(counts,"item_vladmir")>0 or B.same_count(counts,"item_ristuls_devotion")>0
			or B.same_count(counts,"item_wraith_pact")>0
	end
	-- Allow upgrading Vladmir already on the hero. Do not start it from
	-- scratch after Satanic. Explicit requests for its upgrades count too.
	return B.same_count(counts,"item_satanic")>0 and B.same_count(counts,"item_vladmir")==0
		and not (id=="item_vladmir" and (B.wanted("item_ristuls_devotion") or B.wanted("item_wraith_pact")))
end
function B.sustain_conflict(c,o,counts)
	return sustain_conflict(c and c.six,o.parent_item or o.item,counts) and not (o.manual_pin and ui.manual_pin:Get())
end

-- Per-hero fallback for the flexible slot. Keep it independent of the
-- replay sample and preserve the selected Battlepass path as the main plan.
-- Columns: emergency, attack pressure, cast pressure, late escape.
local flex={
	arc_warden={"hurricane_pike","mjollnir","octarine_core","hurricane_pike"},
	axe={"heart","assault","octarine_core","wind_waker"},
	bex={"shivas_guard","ristuls_devotion","dc_spell_prism","wind_waker"},
	crystal_maiden={"black_king_bar","ultimate_scepter","dc_spell_prism","force_staff"},
	dark_seer={"shivas_guard","assault","octarine_core","wind_waker"},
	dawnbreaker={"satanic","echo_sabre","ultimate_scepter","black_king_bar"},
	dazzle={"guardian_greaves","ultimate_scepter","octarine_core","wind_waker"},
	gyrocopter={"satanic","greater_crit","ultimate_scepter","hurricane_pike"},
	hoodwink={"hurricane_pike","mjollnir","ultimate_scepter","hurricane_pike"},
	invoker={"shivas_guard","bloodthorn","octarine_core","wind_waker"},
	keeper_of_the_light={"guardian_greaves","ultimate_scepter","dc_spell_prism","wind_waker"},
	kez={"satanic","greater_crit","ultimate_scepter","black_king_bar"},
	kunkka={"heart","echo_sabre","octarine_core","wind_waker"},
	largo={"guardian_greaves","ristuls_devotion","ultimate_scepter","wind_waker"},
	legion_commander={"satanic","assault","ultimate_scepter","black_king_bar"},
	lina={"satanic","greater_crit","ultimate_scepter","hurricane_pike"},
	marci={"satanic","greater_crit","ultimate_scepter","black_king_bar"},
	mars={"shivas_guard","assault","ultimate_scepter","wind_waker"},
	mirana={"hurricane_pike","mjollnir","ultimate_scepter","hurricane_pike"},
	muerta={"hurricane_pike","greater_crit","ultimate_scepter","hurricane_pike"},
	oracle={"shivas_guard","ultimate_scepter","octarine_core","wind_waker"},
	shredder={"bloodstone","shivas_guard","octarine_core","wind_waker"},
	snapfire={"satanic","greater_crit","ultimate_scepter","hurricane_pike"},
	sniper={"satanic","greater_crit","mjollnir","hurricane_pike"},
	spirit_breaker={"shivas_guard","assault","octarine_core","wind_waker"},
	techies={"black_king_bar","ultimate_scepter","octarine_core","wind_waker"},
	troll_warlord={"satanic","greater_crit","ultimate_scepter","black_king_bar"},
	ursa={"black_king_bar","greater_crit","ultimate_scepter","cyclone"},
	venomancer={"guardian_greaves","ristuls_devotion","octarine_core","wind_waker"},
	void_spirit={"shivas_guard","greater_crit","octarine_core","wind_waker"},
	windrunner={"satanic","greater_crit","ultimate_scepter","hurricane_pike"},
}
B.hero_flex=flex
local function parts(id,pool,seen,depth,missing)
	if depth>8 or seen[id] then return 0 end
	seen[id]=true
	local cost=0
	for _,key in ipairs(B.recipe_parts(id,pool)) do
		local data=items[key]
		if data and not key:find("^item_recipe_") then
			local token=key
			if (pool[key] or 0)==0 and B.same_count(pool,key)>0 then
				for alias,n in pairs(pool) do if n>0 and B.same_item(key,alias) then token=alias;break end end
			end
			if (pool[token] or 0)>0 then
				pool[token]=pool[token]-1
				cost=cost+(data.c or 0)
			else
				if missing then missing[#missing+1]=key end
				cost=cost+parts(key,pool,seen,depth+1)
			end
		elseif missing and key:find("^item_recipe_") then
			missing[#missing+1]=key
		end
	end
	seen[id]=nil
	return math.min(cost,items[id].c or cost)
end
local function clone(st)
	local t={}
	for k,v in pairs(st.counts) do t[k]=v end
	return t
end
local function available(offers)
	local prices={}
	for _,o in ipairs(offers or {}) do
		if o.item and o.cost and o.cost>0 and o.aug_fit~="curse" and (not o.kind or o.kind=="offer" or o.kind=="craft") then
			prices[o.item]=math.min(prices[o.item] or math.huge,o.cost)
		end
	end
	return prices
end
local function rank(a,b)
	if a.weight==b.weight then return a.id<b.id end
	return a.weight>b.weight
end
local function conflict(a,b)
	return B.same_item(a,b) or (items[a].boots and items[b].boots) or B.is_part_of(a,b) or B.is_part_of(b,a)
end

-- A slot is a final target. Its intermediate items are valid purchases but
-- never take another slot. A shared component can fund only one target.
function B.plan_six(c,st,options)
	local bias=c.prof.bias
	local route=bias and bias.meta
	local h=bias and bias.hero
	local cfg=flex[h]
	if not route or not cfg or not ui.meta:Get() or not ui.adaptive:Get() then return end
	local mode=B.build_mode()
	local custom=B.custom_order(h)
	local strict=mode=="strict"
	local cash=st.money or 0
	local visits=math.max(0,13-(c.round or 0))
	local income=math.max(1,c.income or 1800)
	local prices=available(options)
	local p={mode=mode,hero=h,slots={},by={},path={},visits=visits,budget=cash+income*visits,prices=prices,
		reserve=0,forecast=0,route=route,open={},alternatives={},strict=strict}
	-- The HUD shows six projected slots. The shop can offer any item in
	-- the selected path, including a seventh alternative and its recipe.
	p.flexible=mode=="adaptive" or strict
	if p.flexible then
		local aura,drain=false,false
		for _,id in ipairs(route.items) do
			aura=aura or aura_path[id]
			drain=drain or id=="item_satanic"
		end
		p.sustain_pair=aura and drain
	end
	p.meta,p.required,p.counts,p.parents={},{},clone(st),{}
	-- Index the whole route, but stop descending through an item already
	-- held. Alternative rows share a budget; identical parts in one row
	-- need distinct copies. An unfinished parent can require another copy
	-- even when an unrelated finished parent already contains this part.
	local function include(id,grade,need,depth)
		if not id or not items[id] or depth>8 or id:find("^item_recipe_") then return end
		p.meta[id]=math.max(grade,p.meta[id] or 0)
		need[id]=(need[id] or 0)+1
		if B.same_count(st.counts,id)>=need[id] then return end
		local choices=B.recipe_variants(id)
		local selected=B.recipe_parts(id,st.counts)
		local function descend(row,out)
			for _,key in ipairs(row) do
				p.parents[key]=p.parents[key] or {}
				p.parents[key][id]=true
				include(key,1,out,depth+1)
			end
		end
		if not choices then descend(selected,need);return end
		local seen={}
		for _,row in ipairs(choices) do
			local candidate
			for _,key in ipairs(row) do
				if not key:find("^item_recipe_") and not owned(st,key) then candidate=key end
			end
			local active=B.recipe_parts(id,st.counts,candidate)
			if not seen[active] then
				seen[active]=true
				local tmp={}
				descend(active,tmp)
				for key,n in pairs(tmp) do need[key]=math.max(n,need[key] or 0) end
			end
		end
	end
	local function target(id)
		if sustain_conflict(p,id) and not owned(st,id) then return end
		if not id or not items[id] or B.excluded(id) or B.is_banned_item(id,c.view)
			or (not owned(st,id) and B.conflicting_boot(id,st.counts)) then return end
		for key,n in pairs(st.counts) do
			if n>0 and key~=id and B.is_part_of(id,key) then return end
		end
		local need={}
		include(id,2,need,1)
		for key,n in pairs(need) do p.required[key]=math.max(n,p.required[key] or 0) end
	end
	for _,id in ipairs(route.items) do target(id) end
	target(route.boot)
	-- The Odds/Courage and Warhorn builds share their boots and five items.
	-- Keep the sixth slot open to the Warhorn finish when it is offered,
	-- pinned or already started. Do not mix unrelated branches or modes.
	local bridge=false
	if h=="legion_commander" and mode=="adaptive" and not p.meta.item_dc_spell_prism
		and not owned(st,"item_watchers_gaze") and not owned(st,"item_desolator")
		and not B.wanted("item_watchers_gaze") and not B.wanted("item_desolator")
		and (prices.item_pers or prices.item_dc_quickening_charm or prices.item_dc_spell_prism
			or owned(st,"item_pers") or owned(st,"item_dc_quickening_charm") or owned(st,"item_dc_spell_prism")
			or bias.held.commanders_warhorn) then
		for _,alt in ipairs(B.meta_routes[h] or {}) do
			if alt.boot==route.boot and alt.prefix=="legion_commander_gladiators_unite" then
				local shared,prism=0,false
				for _,id in ipairs(alt.items) do
					if id=="item_dc_spell_prism" then prism=true
					elseif bias.meta_index and bias.meta_index[id] then shared=shared+1 end
				end
				if prism and shared>=5 and not B.purchase_block("item_dc_spell_prism") and not B.purchase_block("item_dc_quickening_charm") then
					target("item_dc_spell_prism")
					bridge=p.meta.item_dc_spell_prism==2
				end
				break
			end
		end
	end
	local pool,by={},{}
	local boot_branch=B.owned_boot_branch(st.counts)
	local function add(id,w,why)
		if sustain_conflict(p,id) and not owned(st,id) then return end
		local d=items[id]
		if not d or not d.c or d.c<=0 or id:find("^item_recipe_") then return end
		local old=by[id]
		if old then
			if old.base<w then old.base,old.reason=w,why end
			return
		end
		local done=owned(st,id)
		if B.excluded(id) or B.route_reject(id,bias) or (not done and (B.conflicting_boot(id,st.counts) or B.is_banned_item(id,c.view))) then return end
		if not done then
			if p.flexible and not p.meta[id] and why~="priority" and why~="fallback" then return end
			for key,n in pairs(st.counts) do
				if n>0 and key~=id and B.is_part_of(id,key) then return end
			end
		end
		local row={id=id,base=w,reason=why,done=done}
		pool[#pool+1]=row
		by[id]=row
	end
	local rule=B.hero_routes[h]
	for i,id in ipairs(route.items) do
		local w=135-9*i
		if i>3 and id=="item_bfury" and not c.packs and not owned(st,"item_pers") and not strict then w=w-28 end
		add(id,w,"meta")
	end
	if bridge then add("item_dc_spell_prism",owned(st,"item_pers") and 105 or 84,"cooldown") end
	if route.boot then add(route.boot,146,"boots") end
	if c.round<=3 then
		for i,id in ipairs(route.opening) do
			if p.meta[id] or not p.flexible then p.open[id]=i end
		end
	end
	for _,e in ipairs(st.equipped or {}) do
		local d=items[e.name]
		if d and d.boots then
			if boot_branch=="t3_done" then add(e.name,155,"owned")
			else add(e.name,42,"owned") end
		elseif not strict and d and (d.c or 0)>=3000 and not B.is_raw_component(e.name) then
			add(e.name,85,"owned")
		end
	end
	for _,id in ipairs({"item_treads_of_ermacor","item_berserkers_sabatons","item_guardian_greaves","item_dc_boots_of_bearing"}) do
		if not by[route.boot] and boot_branch then add(id,130,"boots") end
	end
	for i,id in ipairs(custom) do add(id,mode=="custom" and (300-i*16) or (180-i),"priority") end
	if B.kunkka_sabre() then
		add("item_echo_sabre",205,"priority")
		if B.wanted("item_dc_penta_edged_sword") then add("item_dc_penta_edged_sword",195,"priority") end
	end
	if not strict then
		local danger=c.hurt or c.spike or mode=="survival"
		if danger then
			add("item_"..cfg[1],c.spike and 195 or 132,"health")
			add(rule.defense,mode=="survival" and 124 or 87,"health")
		end
		if c.round>=10 or c.boss or mode=="survival" then
			add("item_"..cfg[4],(c.round>=12 or mode=="survival") and 121 or 101,"dodge")
		end
		local output="item_"..cfg[c.focus=="attack" and 2 or 3]
		add(output,mode=="damage" and 143 or 89,c.focus=="attack" and "damage" or "spells")
		if c.dry and c.focus~="attack" then add("item_octarine_core",119,"mana") end
		if bias.held.raging_rotor then add("item_octarine_core",124,"cooldown") end
		if bias.held.frosty_locket then add("item_dc_spell_prism",126,"cooldown") end
		if bias.conifer then add("item_treads_of_ermacor",152,"boots") end
		if bias.held.flak_bombs and c.packs or bias.held.moonstrider_saddle then add("item_mjollnir",124,"affix") end
		if h=="ursa" and c.packs and not c.boss then add("item_bfury",111,"packs") end
	end
	-- Nested goals (Eul's and Wind Waker, for example) may leave a
	-- slot empty. Don't fill it by importing another path's equipment.
	if not p.flexible then
		for i,id in ipairs(rule.core) do add(id,51-i,"fallback") end
		for i,id in ipairs(rule[c.focus] or {}) do add(id,48-i,"fallback") end
		for i,id in ipairs(bias.core or {}) do add(id,42-i,"fallback") end
		add(rule.defense,37,"fallback")
		for _,id in ipairs({"item_ultimate_scepter","item_heart","item_black_king_bar","item_shivas_guard","item_assault","item_force_staff"}) do
			add(id,25,"fallback")
		end
	end
	for _,r in ipairs(pool) do
		local id=r.id
		local full=items[id].c
		local paid=r.done and full or (next(st.counts) and parts(id,clone(st),{},1) or 0)
		r.possible=paid
		local cost=prices[id] or full-paid
		local adjust=0
		if not strict and r.base<180 then
			adjust=math.min(19,(c.edges[id] or 0)*20)+math.min(21,paid/math.max(1,full)*24)
			if not r.done and cost>p.budget then adjust=adjust-32 end
			if mode=="damage" and c.baseline and c.metrics then
				local target=c.packs and not c.boss and c.metrics.group or "boss"
				local gain=B.estimate(c,id)[target]-c.baseline[target]
				adjust=adjust+clamp(gain/math.max(50,c.baseline[target])*36,0,24)
			end
		end
		r.weight=r.base+adjust
		if mode=="adaptive" and p.meta[id]==2 and r.base<180 then
			r.weight=r.weight+44
		end
	end
	table.sort(pool,rank)
	for _,r in ipairs(pool) do
		local same=false
		for _,s in ipairs(p.slots) do
			if conflict(s.id,r.id) then same=true;break end
		end
		if not same and #p.slots<6 then
			p.slots[#p.slots+1]=r
			r.index=#p.slots
			p.by[r.id]=r
		elseif not same and r.base>=70 then p.alternatives[r.id]=true end
	end
	local left=clone(st)
	local early=c.round<=3
	local top=-math.huge
	for _,r in ipairs(p.slots) do
		local id=r.id
		local full=items[id].c
		r.missing={}
		r.paid=r.done and full or parts(id,left,{},1,r.missing)
		-- If two cards both quote a discount for the same part, restore
		-- its price on the second card in the budget forecast only.
		local nominal=prices[id]
		if nominal and not r.done then nominal=nominal+math.max(0,r.possible-r.paid) end
		r.cost=r.done and 0 or nominal or math.max(0,full-r.paid)
		p.forecast=p.forecast+r.cost
		r.visits=math.ceil(math.max(0,p.forecast-cash)/income)
		if not r.done then
			local function index(key,depth)
				if depth>8 then return end
				for _,part in ipairs(B.recipe_parts(key,st.counts)) do
					if items[part] and not part:find("^item_recipe_") and not p.path[part] then
						p.path[part]=r
						index(part,depth+1)
					end
				end
			end
			index(id,1)
			local score=r.weight+(r.paid>0 and 24 or 0)+(prices[id] and 10 or 0)
			if items[id].boots and boot_branch and not early then score=score-36 end
			if r.cost>p.budget then score=score-120 end
			if mode=="custom" and r.reason=="priority" then score=400-r.index end
			if score>top then top,p.next=score,r end
		end
	end
	local target=p.next
	if target and visits>0 and not c.spike and not c.hurt and target.cost<=p.budget then
		p.reserve=clamp(target.cost-income,0,cash)
	end
	return p
end
-- The final guard is shared by the planner, partial purchases and the
-- buyer's fallback paths. Dedicated lives, tools and scrolls keep their gates.
function B.meta_grade(c,o)
	local p=c and c.six
	local id=o.parent_item or o.item
	if not (p and p.flexible and id) then return 0 end
	local grade=p.meta[id] or p.meta[id:gsub("^item_dc_","item_")] or p.meta[id:gsub("^item_","item_dc_")] or (p.open[id] and 1) or 0
	return o.kind=="part" and math.min(grade,1) or grade
end
function B.plan_allows(c,o,counts)
	if B.sustain_conflict(c,o,counts) then return false end
	local p=c and c.six
	if o.recipe_only and not (p and p.flexible and B.same_count(p.required,o.item)>0) then return false end
	if not p or not p.flexible or not o.item or (o.manual_pin and ui.manual_pin:Get()) or o.is_ach_relic or o.is_ach_relic_part or o.tag=="ach_souvenir" then return true end
	local id=o.parent_item or o.item
	if B.meta_grade(c,o)>0 or B.wanted(id) then return true end
	if id:find("^item_dark_carnival_relic_") then return o.souvenir_rank~=nil end
	if o.kind=="life" or o.kind=="scroll" or scope.TOOL_GOLD[id] or id=="item_aghanims_shard" then return true end
	local row=p.by[id] or p.path[id]
	return row~=nil and row.reason=="priority" and not row.done
end

function B.needs_copy(c,id,counts)
	local p=c and c.six
	if not (p and p.flexible and p.required and id) then return false end
	local n=B.same_count(counts or p.counts,id)
	return n>0 and n<B.same_count(p.required,id)
end

-- Reserve one card for mutually exclusive build choices. An explicit
-- player pin keeps its slot even when it overrides this preference.
function B.pin_group(c,id)
	local p=c and c.six
	if not (p and p.flexible) then return end
	if p.sustain_pair and (id=="item_satanic" or aura_path[id]) then return "lifesteal" end
	if B.repeat_craft[id] and p.required and p.required.item_dc_vambrace then return "vambrace" end
end

-- A simulated purchase of a complete item can close an entire recipe
-- before the next inventory read. Keep shared parts for other open goals.
local function has_open_parent(p,id,counts,depth)
	if not p.parents or not p.parents[id] or depth>8 then return true end
	for parent in pairs(p.parents[id]) do
		if not sustain_conflict(p,parent,counts) and B.same_count(counts,parent)<(p.required[parent] or 1)
			and has_open_parent(p,parent,counts,depth+1) then return true end
	end
	return false
end

-- A completed item can contain the same component as a different
-- unfinished goal. Only the remaining recipe justifies buying it again.
function B.open_component(p,id,counts)
	return p and p.flexible and p.parents and p.parents[id]~=nil and p.required and p.required[id]~=nil
		and B.same_count(counts,id)<p.required[id] and has_open_parent(p,id,counts,1)
end

function B.plan_covered(c,o,counts)
	local p=c and c.six
	local id=o.item
	if not (p and p.flexible and p.required and id and items[id]) or o.kind=="scroll"
		or o.kind=="life" or scope.TOOL_GOLD[id] or id=="item_aghanims_shard" then return false end
	counts=counts or p.counts
	-- Two unaffordable cards may quote the same missing component.
	-- Re-read the shop after the first purchase before assuming we need another.
	if o.kind=="part" and o.part_item and B.same_count(counts,o.part_item)>B.same_count(p.counts,o.part_item)
		and B.same_count(counts,o.part_item)>=math.max(1,B.same_count(p.required,o.part_item)) then return true end
	local n=B.same_count(counts,id)
	if n>0 then return not B.needs_copy(c,id,counts) end
	-- The simulation can buy two cards before the next scan. Once one
	-- Vambrace pair starts, do not pay for a different pair in the same visit.
	if B.repeat_craft[id] and p.meta[id]==1 and p.required.item_dc_vambrace then
		local row=B.recipe_parts("item_dc_vambrace",counts,id)
		if not B.same_item(row[1],id) or B.same_count(counts,"item_dc_vambrace")>0 then return true end
	end
	if B.same_count(p.required,id)>0 then
		return p.parents~=nil and not has_open_parent(p,id,counts,1)
	end
	for key,num in pairs(counts) do
		if num>0 and B.is_part_of(id,key) then return true end
	end
	return false
end

-- Protect only the copies that are still used by a live recipe. The
-- loose-slot seller must apply this to every candidate before extraction.
function B.plan_keep(c,id,counts,offers)
	if B.wanted(id) then return true end
	local p=c and c.six
	if p and p.flexible then
		local required=B.same_count(p.required,id)
		if required>0 and B.same_count(counts or p.counts,id)<=required then return true end
	end
	for _,card in ipairs(offers or {}) do
		if card.pinned and card.item and (B.same_item(id,card.item) or B.is_part_of(id,card.item)) then return true end
	end
	return false
end

-- Reserve for an actual craft or a started shop card. A hypothetical
-- future offer or a component with no remaining visits cannot lock cash.
function B.finish_reserve(c,options,money,final)
	local p=c and c.six
	if not p then return end
	p.finish=nil
	if not p.flexible or final or (p.visits or 0)<=0 then return end
	local income=math.max(1,c.income or 1800)
	local best
	local buyer=scope.buyer
	for _,o in ipairs(options) do
		local id=o.item
		local price=math.max(o.cost or 0,o.parts_sum or 0)
		if id and (o.kind=="craft" or (not o.kind and o.parts)) and not o.defer
			and price>0 and price<=money+income and (o.gain or 0)>0 and o.aug_fit~="curse"
			and B.meta_grade(c,o)>0 and not B.plan_covered(c,o) and not B.purchase_block(id)
			and not (buyer and buyer.skip and buyer.skip[id..":"..tostring(o.slot or o.index or 0)]) then
			local _,held,_,missing=B.card_part_counts(o)
			local craft=o.kind=="craft" and not o.unknown_craft and not (buyer and buyer.craft_disabled)
			local started=not o.kind and held>0 and missing<=1 and (o.pinned or missing==0
				or (buyer and buyer.crafted_items and buyer.crafted_items[id]))
			if craft or started then
				local rank=(price<=money and 8 or 0)+(craft and 4 or 0)+B.meta_grade(c,o)
				if not best or rank>best.rank or (rank==best.rank and price<best.price) then
					-- For next visit keep at least 85% of the quote or enough
					-- to close the gap with one projected round of income.
					local keep=price<=money and price or math.min(money,math.max(math.ceil(price*0.85),price-income))
					best={id=id,price=price,amount=keep,rank=rank,craft=craft,offer=o}
				end
			end
		end
	end
	p.finish=best
	return best
end

function B.spend_allowed(c,o,money,cost,counts)
	local p=c and c.six
	local r=p and p.finish
	if not r or B.same_count(counts,r.id)>B.same_count(p.counts,r.id) then return true end
	local price=cost or o.cost or o.price or 0
	if money-price>=r.amount then return true end
	if o.kind=="life" then
		return (o.filled or 0)<1 or B.is_pre_boss_shop() or B.is_final_shop()
	end
	local id=o.parent_item or o.item
	-- An automatic pin on an expensive unfinished card must not freeze
	-- the whole loadout. Keep real recipe combines and user priorities safe.
	if not r.craft and r.price>money and price>0 and price<=money
		and not (r.offer.manual_pin and ui.manual_pin:Get()) and not B.wanted(r.id)
		and id and (not o.kind or o.kind=="part" or o.kind=="craft") and not o.defer
		and o.aug_fit~="curse" and B.meta_grade(c,o)>0 and B.same_count(p.required,id)>0
		and not B.sustain_conflict(c,o,counts) and not B.plan_covered(c,o,counts) then
		local total=math.max(o.parent_cost or o.cost or 0,o.parts_sum or 0)
		if total<=money or ((o.pinned or (o.parts and B.card_part_counts(o)>0))
			and B.partial_useful(c,o,money,false)) then return true end
	end
	-- A craft already has every ingredient. Only fund a different
	-- card out of this reserve if it fills an actual missing row.
	if id and not r.craft then
		for _,part in ipairs(r.offer.parts or {}) do
			if not part.owned and B.same_item(id,part.item) then return true end
		end
	end
	return (id and (B.same_item(id,r.id) or B.wanted(id))) or
		(o.manual_pin and ui.manual_pin:Get()) or false
end

-- A mask fills an active slot immediately even if the remaining shops
-- cannot pay for Reaver. Never extend the forecast to other ingredients.
function B.late_mask(c,o,money,counts)
	if B.sustain_conflict(c,o,counts) then return end
	if o.item~="item_satanic" or (o.defer and o.defer~="horizon") or not c or (c.round or 0)<12 then return end
	local p=c.six
	if not (p and p.flexible and p.meta.item_satanic==2) or B.excluded("item_lifesteal")
		or B.purchase_block(o.item) or B.excluded(o.item) then return end
	counts=counts or p.counts
	if B.same_count(counts,"item_lifesteal")>0 or B.same_count(counts,o.item)>0 then return end
	for _,part in ipairs(o.parts or {}) do
		if part.item=="item_lifesteal" and not part.owned and not part.recipe and not part.disabled
			and (part.price or 0)>0 and part.price<=money and part.price<=1250 then
			for _,aug in ipairs(part.augments or {}) do if (aug.rarity or 0)<0 then return end end
			return B.next_unowned_part({item=o.item,parts={part}},nil,money)
		end
	end
end

function B.partial_useful(c,o,money,final)
	if o.part_item=="item_lifesteal" and B.late_mask(c,o,money) then return true end
	local p=c and c.six
	if not (p and p.flexible) or (o.manual_pin and ui.manual_pin:Get()) or B.wanted(o.item)
		or o.is_ach_relic or o.is_ach_relic_part then return true end
	local cost=math.max(o.parent_cost or o.cost or 0,o.parts_sum or 0)
	if cost<=money then return true end
	if final or cost>money+math.max(0,p.visits or 0)*(c.income or 1800) then return false end
	return B.meta_grade(c,o)>0
end

-- Boots have a separate Battlepass column. Give their missing tier and
-- siblings the same protection as a ranked final item, including Force Boots.
function B.boot_step(c,o,counts)
	local p=c and c.six
	local id=o and o.item
	local boot=p and p.route and p.route.boot
	if not (id and boot and p.flexible and p.meta[boot]==2 and p.required[id]
		and B.is_part_of(id,boot) and not B.is_raw_component(id)) then return false end
	counts=counts or p.counts
	if B.same_count(counts,boot)>0 or B.plan_covered(c,o,counts)
		or B.conflicting_boot(boot,counts) or B.is_wrong_boot_sibling(id,B.owned_boot_branch(counts),counts)
		or B.purchase_block(id) or B.purchase_block(boot) or not B.pin_affixes_ok(o,p) then return false end
	return true
end

-- Prioritise a real, unfinished parent even if it is later in the
-- selected route. Never turn a cheap raw stat item into a forced pin.
function B.priority_part(c,o,counts)
	local p=c and c.six
	local id=o and o.item
	if not (id and p and p.flexible and p.required and p.required[id]) or B.is_raw_component(id) then return end
	if B.boot_step(c,o,counts) then return p.route.boot end
	if p.meta[id]~=1 or o.aug_fit=="curse" or B.purchase_block(id) or B.plan_covered(c,o,counts)
		or B.route_blocked(c,o,counts) or B.sustain_conflict(c,o,counts) then return end
	counts=counts or p.counts
	local row=p.path and p.path[id]
	local parent=row and not row.done and row.id
	-- An alternate seventh goal has no HUD row. Its parts are still
	-- relevant if the live recipe tree needs them.
	if not parent and p.route and p.route.items and B.open_component(p,id,counts) then
		for _,goal in ipairs(p.route.items) do
			if p.meta[goal]==2 and B.same_count(counts,goal)==0 and B.is_part_of(id,goal)
				and not B.purchase_block(goal) then parent=goal;break end
		end
	end
	if not parent or B.same_count(counts,parent)>0 or B.purchase_block(parent)
		or sustain_conflict(p,parent,counts) then return end
	local ranks=c.prof and c.prof.bias and c.prof.bias.meta_index
	if id=="item_sange" and parent=="item_kaya_and_sange" and B.same_count(counts,"item_kaya")==0
		and (not ranks or (ranks[parent] or 99)>3) then return end
	return parent
end

-- Perseverance is two recipes away from Spell Prism.
function B.prism_step(c,o,counts)
	local id=o and o.item
	if id~="item_pers" and id~="item_dc_quickening_charm" then return false end
	local p=c and c.six
	if not (p and p.flexible and p.meta.item_dc_spell_prism==2 and p.required[id]) then return false end
	counts=counts or p.counts
	if B.same_count(counts,"item_dc_spell_prism")>0 or B.same_count(counts,"item_dc_quickening_charm")>0
		or B.same_count(counts,id)>0 or B.purchase_block("item_dc_spell_prism")
		or B.purchase_block("item_dc_quickening_charm") or B.purchase_block(id) then return false end
	return B.pin_affixes_ok(o,p)
end

-- Compare the cost of a small stat penalty with the usable hero bonuses
-- on the remaining components. Never infer a benefit from an unknown row.
function B.pin_affixes_ok(o,p)
	if o.aug_fit=="curse" then
		local loss,bonus=0,0
		for _,a in ipairs(o.augments or {}) do
			if a.fit=="curse" then loss=loss+math.max(0,-(a.worth or 0))
			elseif type(a.ability)=="string" and (a.fit=="great" or a.fit=="good"
				or (p.hero and p.hero~="" and a.ability:find(p.hero,1,true))) then
				bonus=bonus+math.max(0,a.worth or 0)
			end
		end
		if loss<=0 or loss>400 or bonus<=0 or loss-bonus>240 then return false end
	end
	return true
end

-- Eul's is a playable intermediate, even before a final Wind Waker is affordable.
function B.wind_step(c,o,counts)
	if not o or o.item~="item_cyclone" or o.aug_fit=="curse" then return false end
	local p=c and c.six
	if not (p and p.flexible and p.meta.item_wind_waker==2 and p.required.item_cyclone) then return false end
	counts=counts or p.counts
	return B.same_count(counts,"item_cyclone")==0 and B.same_count(counts,"item_wind_waker")==0
		and not B.purchase_block("item_wind_waker") and not B.purchase_block("item_cyclone")
end

-- A sword may be a required intermediate even if its standalone
-- attributes are off-role. Check the whole route, including slot seven.
function B.trident_part(c,o,counts)
	local p=c and c.six
	local id=o.item
	if not (id=="item_yasha" or id=="item_kaya" or id=="item_sange") then return end
	if not (p and p.flexible and (p.meta.item_dc_trident==2 or p.by.item_dc_trident))
		or o.aug_fit=="curse" or B.purchase_block("item_dc_trident") then return end
	counts=counts or p.counts
	if B.same_count(counts,"item_dc_trident")>0 or B.sword_covered(id,counts) then return end
	local need,missing=false,0
	for _,key in ipairs(B.recipe_parts("item_dc_trident",counts)) do
		if not key:find("^item_recipe_") and B.same_count(counts,key)==0 then
			if key==id then need=true end
			missing=missing+1
		end
	end
	if not need then return end
	return missing==1 and "finish" or "hold"
end

function B.route_blocked(c,o,counts,partial)
	if not B.route_skip(o,partial) then return false end
	local part=B.trident_part(c,o,counts)
	return not part
end

function B.plan_rank(c,o)
	local p=c and c.six
	if not p or not o.item or o.aug_fit=="curse" or o.defer then return 0 end
	if not p.by[o.item] and B.is_raw_component(o.item) then return 0 end
	local row=p.by[o.item] or p.path[o.item]
	if not row then return B.meta_grade(c,o)*2 end
	if row.done then return 0 end
	return (row==p.next and 8 or 0)+7-row.index
end

function B.plan_gain(o,value,rep,st,c)
	local p=c.six
	if not p or value<=0 or not o.item then return value end
	if not B.plan_allows(c,o,st.counts) then o.defer="strict";return -9999 end
	if o.is_ach_relic or o.is_ach_relic_part or o.tag=="ach_souvenir" then
		return p.mode=="collection" and value*1.35 or value
	end
	local id=o.parent_item or o.item
	if not items[id] or id:find("^item_dark_carnival_") or scope.TOOL_GOLD[id] or id=="item_aghanims_shard" then return value end
	local row=p.by[id] or p.path[id]
	if p.mode=="custom" and p.next and p.next.reason=="priority" and p.next~=row
		and not c.spike and not c.hurt and not o.pinned and not o.is_upgrade and not o.is_boots_upgrade
		and not owned(st,p.next.id) and not p.prices[p.next.id] and p.visits>0 and p.next.cost<=p.budget
		and (st.money or 0)-(o.cost or 0)<p.reserve then
		o.plan_reason="reserve"
		return value*0.25
	end
	if type(rep)=="table" and rep.name and p.by[rep.name] and not row and not c.spike and not B.wanted(id) then
		o.defer="protect";return -9999
	end
	if o.aug_fit=="curse" then return value end
	local mult=1
	if row and not row.done then
		local main=p.by[id] and o.kind~="part"
		mult=1+(main and 0.63 or 0.34)*(1-0.07*row.index)
		if row==p.next then mult=mult+(p.mode=="custom" and 0.75 or 0.28) end
		if row.paid>0 and main then mult=mult+0.12 end
		if c.spike and row.reason~="health" and row.reason~="dodge" then mult=1+(mult-1)*0.20 end
		o.plan_reason=row.reason
	elseif B.meta_grade(c,o)==2 then mult=1.48;o.plan_reason="meta"
	elseif p.open[id] then mult=1.2;o.plan_reason="opening"
	elseif p.flexible and p.meta[id]==1 and not B.is_raw_component(id) then
		mult=1.08;o.plan_reason="meta_part"
	elseif not o.is_upgrade and not o.pinned and not o.signature_aug and not B.wanted(id) and not c.spike
		and not c.hurt and o.strategy~="dodge" and not c.dry and p.visits>0 and B.is_cap_item(id) then
		mult=p.alternatives[id] and 0.91 or 0.72
		if p.reserve>0 and (st.money or 0)-(o.cost or 0)<p.reserve and p.next and
			not owned(st,p.next.id) and (o.cost or 0)>math.max(900,(st.money or 0)*0.35) then
			mult=mult*0.52
			o.plan_reason="reserve"
		else o.plan_reason="alternative" end
	end
	local after,base=o.projection,c.baseline
	if after and base then
		local group=c.packs and not c.boss and c.metrics.group or "boss"
		if p.mode=="damage" then
			mult=mult+clamp((after[group]-base[group])/math.max(50,base[group]),-0.12,0.44)
		elseif p.mode=="survival" then
			mult=mult+clamp((after.ehp-base.ehp)/math.max(500,base.ehp)+(after.heal-base.heal)/300,-0.12,0.45)
		end
	end
	return value*mult
end

-- Publish only complete shop scans. Don't commit a tentative choice from
-- a projected inventory, aborted scan, or another match.
function B.commit_branch(c)
	local p=c and c.six
	if not p then B.branch=nil;return end
	local invested=0
	for _,r in ipairs(p.slots) do
		if c.prof.bias.meta_index[r.id] then invested=invested+r.paid end
	end
	B.branch={hero=Heroes.GetLocal(),route=p.route,round=c.round,invested=invested}
end
end
