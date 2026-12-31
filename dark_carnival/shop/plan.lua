return function(scope)
local recover_dialog, SHOPKEEPER, B, augment_worth = scope.recover_dialog, scope.SHOPKEEPER, scope.B, scope.augment_worth
local slot_change, ITEM_DATA, ACH, apply_purchase = scope.slot_change, scope.ITEM_DATA, scope.ACH, scope.apply_purchase
local shard_worth, SOUVENIR_TIER, TIER_GOLD, S = scope.shard_worth, scope.SOUVENIR_TIER, scope.TIER_GOLD, scope.S
local TOOL_GOLD, use, ui, shop = scope.TOOL_GOLD, scope.use, scope.ui, scope.shop
local item_worth, hero_profile, PAGES, gold = scope.item_worth, scope.hero_profile, scope.PAGES, scope.gold
local inventory_state, read_offer, read_specials, find = scope.inventory_state, scope.read_offer, scope.read_specials, scope.find
local round, measure, font, STATS = scope.round, scope.measure, scope.font, scope.STATS
local upper, item_title, TEXT, bounds = scope.upper, scope.item_title, scope.TEXT, scope.bounds
local each_child, image_src, read_augment = scope.each_child, scope.image_src, scope.read_augment

local function shop_open()
	recover_dialog()
	return scope.dialog ~= nil and scope.dialog.npc == SHOPKEEPER and B.shop_panel_visible()
end

-- option: cost, worth(state) in gold, apply(state) after buying
local function card_option(offer, prof, v, init_state)
	local consumed, parts_sum, unowned_all_priced, inv_matched_any = {}, 0, true, false
	local rem_inv,owned_rows = {},{}
	if init_state and init_state.counts then
		for k, cnt in pairs(init_state.counts) do if cnt > 0 then rem_inv[k] = cnt end end
	end
	-- Reserve explicitly owned rows first. With two Hyperstones a later
	-- owned row must not donate the same inventory item to the first row.
	for _,part in ipairs(offer.parts) do
		if part.owned and part.item then
			consumed[#consumed+1]=part.item
			for key,n in pairs(rem_inv) do
				if n>0 and B.same_item(key,part.item) then rem_inv[key]=n-1;break end
			end
		end
	end
	for _, part in ipairs(offer.parts) do
		if not part.owned then
			-- Also detect owned components in backpack or with socketed affixes even if Panorama omitted OwnedItem class
			local inv_match = nil
			if part.item and not part.recipe then
				for ok, ocnt in pairs(rem_inv) do
					if ocnt > 0 and B.same_item(ok, part.item) then inv_match = ok; break end
				end
			end
			if inv_match then
				rem_inv[inv_match] = rem_inv[inv_match] - 1
				consumed[#consumed + 1] = part.item
				-- flag the row as owned so the buyer never re-buys a part we already carry (bug #14)
				-- AND do not add its price to parts_sum!
				part.owned = true
				inv_matched_any = true
			elseif part.price and part.price > 0 then
				parts_sum = parts_sum + part.price
			else
				unowned_all_priced = false
			end
		end
		if part.owned and part.index~=nil then owned_rows[part.index]=true end
	end
	-- the card's TOTAL is what the shop charges; guard against under-read TOTAL vs sum of missing rows,
	-- BUT when we matched owned backpack/socketed parts that Panorama didn't deduct, trust parts_sum!
	local cost = parts_sum
	if offer.price and offer.price > 0 then
		if inv_matched_any and unowned_all_priced and parts_sum > 0 and parts_sum < offer.price then
			cost = parts_sum
		else
			cost = offer.price
			if unowned_all_priced and parts_sum > cost then cost = parts_sum end
		end
	end
	offer.parts_sum = unowned_all_priced and parts_sum or cost

	local aug_pos, aug_neg, has_great_aug, best_fit = 0, 0, false, nil
	local fit_rank = {curse = 4, great = 3, good = 2, weak = 1, bad = 0}
	for _, aug in ipairs(offer.augments) do
		-- An item matched in the backpack can still appear as for sale in
		-- Panorama. Its attached bonus was already paid for.
		if owned_rows[aug.row] then
			aug.worth,aug.fit=0,nil
		else
			local aw, _, is_great = augment_worth(aug, offer.item, prof, v, init_state)
			if aw>0 and (aug.is_main or (aug.rarity or 0)>=4) then offer.signature_aug=true end
			aug.worth = aw
			if aw >= 0 then
				aug_pos = aug_pos + aw
				if is_great or aug.fit == "great" then has_great_aug = true end
			else
				aug_neg = aug_neg + aw
			end
			if aug.fit and (not best_fit or (fit_rank[aug.fit] or 0) > (fit_rank[best_fit] or 0)) then
				best_fit = aug.fit
			end
		end
	end
	offer.cost, offer.aug_total, offer.aug_fit = cost, aug_pos + aug_neg, best_fit
	offer.worth = function(state,trial)
		local offer = trial or offer
		local gain, _, replaced, used_eq, _, _, mult, tag, is_core, used_n = slot_change(offer.item, consumed, state, prof, v, cost, offer.pinned)
		offer.consumed_equipped,offer.aug_credit=used_eq,nil
		local pair_p_co, pair_auto_co = B.pair_upgrade_info(offer.item, state and state.counts, v)
		offer.tag, offer.mult, offer.is_core = tag, mult, is_core
		offer.pair_target = pair_p_co
		offer.is_upgrade = (used_n or 0) > 0 or pair_auto_co == true
		offer.is_boots_upgrade = offer.is_upgrade and ((ITEM_DATA[offer.item] and ITEM_DATA[offer.item].boots == true) or (pair_p_co ~= nil and ITEM_DATA[pair_p_co] and ITEM_DATA[pair_p_co].boots == true) or false)
		local final_co = B.is_final_shop and B.is_final_shop() or false
		local min_m = offer.is_upgrade and (final_co and 0.55 or 0.68) or (has_great_aug and 0.74 or 0.78)
		local ach_relic = B.target_relic(offer.item) and offer.aug_fit ~= "curse" and B.count_owned(offer.item) == 0
		local ach_rp, ach_rp_sib = nil, 0
		if not ach_relic and offer.aug_fit ~= "curse" then
			ach_rp, ach_rp_sib = B.target_relic_part(offer.item, state and state.counts)
		end
		offer.is_ach_relic = ach_relic
		offer.is_ach_relic_part = ach_rp ~= nil
		if ach_relic then
			min_m = 0.0
			offer.tag = "ach_relic"
		elseif ach_rp then
			min_m = 0.35
			offer.tag = "ach_part->" .. tostring(ach_rp):gsub("^item_dc_", ""):gsub("^item_", "")
		end
		if mult < min_m then return gain + aug_neg * 1.65, replaced end
		-- Strongly reject cursed (Eldritch / Stage 3 negative) items unless the host is an essential core item
		if aug_neg < 0 and not is_core and mult < 1.15 then
			return gain + aug_pos * 0.45 + aug_neg * 1.95 - 450, replaced
		end
		-- Honor our own pinned / started-craft commitment (especially when filling the 6th slot at 5/6)
		-- so slot_tax never rejects a card we deliberately pinned and triggers endless rerolls!
		local commit_bonus = 0
		if gain > -5000 and (mult or 0) >= 0.82 then
			local _, owned_real_c = B.card_part_counts(offer)
			local is_started = (owned_real_c or 0) > 0 or (B.crafted_items and B.crafted_items[offer.item] == true)
			if is_started then commit_bonus = commit_bonus + 420 end
			if offer.pinned then
				commit_bonus = commit_bonus + 360
				if state and (state.free or 0) == 1 then commit_bonus = commit_bonus + 280 end
			end
			-- Early-game boot tempo: when hero still has NO T2+ boots (barefoot or brown boots only),
			-- prioritize upgrading into archetype T2/T3 boots over hoarding raw lategame components!
			local item_d = ITEM_DATA[offer.item]
			if item_d and item_d.boots == true and (mult or 0) >= 1.25 and B.item_cost(offer.item, 0) >= 900 then
				local cur_boot_c = 0
				for on, cnt in pairs((state and state.counts) or {}) do
					if cnt > 0 and ITEM_DATA[on] and ITEM_DATA[on].boots then
						local oc = B.item_cost(on, 0)
						if oc > cur_boot_c then cur_boot_c = oc end
					end
				end
				if cur_boot_c <= 550 then
					commit_bonus = commit_bonus + 520
				end
			end
		end
		if ach_relic then
			local rnd = B.current_round and B.current_round() or 0
			local real_n = state and (state.real_items or 0) or 0
			if B.is_final_shop and B.is_final_shop() then
				commit_bonus = commit_bonus + 4200
			elseif not replaced then
				commit_bonus = commit_bonus + ((rnd >= 3 or real_n >= 1 or offer.is_upgrade or offer.pinned) and 3200 or 1650)
			elseif rnd >= 5 then
				commit_bonus = commit_bonus + 2400
			end
		elseif ach_rp then
			commit_bonus = commit_bonus + (ach_rp_sib > 0 and 2100 or 1250)
		end
		-- Scale positive item-attached augments by how well the host item fits our build:
		-- full value (1.0-1.20x) on core/guided items, strong (0.82x) on solid items, blocked on junk (<0.74).
		local aug_scale
		if mult >= 1.05 then
			aug_scale = has_great_aug and 1.20 or 1.02
		elseif mult >= 0.85 then
			aug_scale = has_great_aug and 0.88 or 0.78
		elseif has_great_aug or offer.is_upgrade then
			aug_scale = 0.55
		else
			aug_scale = 0.15
		end
		offer.aug_credit=aug_pos*aug_scale
		return gain + commit_bonus + offer.aug_credit + aug_neg * 1.45, replaced
	end
	offer.apply = function(state) apply_purchase(offer.item, consumed, state, prof, v, cost) end
	return offer
end

B.card_option=card_option

function B.scroll_fits(entry,state)
	if not entry.needs_active then return true end
	return state and ((state.charge_sockets or 0)>0 or (entry.extra_charge and (state.sabre_socket or 0)>0)
		or (not entry.extra_charge and (state.ermacor_sockets or 0)>0))
end

function B.scroll_option(entry, prof, v, init_state)
	entry.cost = entry.price
	local kind=(B.AUG or use("assets.dc_augments")).classify(entry.aug)
	local active=kind=="extra_charge" or kind=="active_bonus"
	local amplifier=kind=="support_all" or kind=="support_adjacent"
	local inactive=B.inactive_affix(entry.aug.ability)
	local is_curse = not inactive and (kind=="curse" or B.block_auto_card(entry.aug))
	local w, _, top_scroll = augment_worth(entry.aug, nil, prof, v, init_state)
	if is_curse then w = math.min(w or -1500, -1500); top_scroll = false end
	entry.aug.worth = w
	entry.top_scroll = top_scroll
	entry.needs_active=active
	entry.extra_charge=kind=="extra_charge"
	entry.needs_neighbors=amplifier
	entry.is_curse = is_curse
	entry.tag = inactive and "inactive" or (is_curse and "curse_scroll" or (top_scroll and "top_scroll" or "scroll"))
	entry.worth = function(state)
		if inactive or is_curse or not B.scroll_fits(entry,state) then return -9999 end
		if amplifier and (not state or (state.amplifier_sockets or 0)<1) then return -9999 end
		if state and state.sockets_known and (state.empty_sockets or 0)==0 then return 0 end
		if state and #state.equipped == 0 then return 0 end
		if state and (state.sabre_socket or 0)>0 then
			if entry.extra_charge then return w end
			if (state.empty_sockets or 0)<=1 then return -9999 end
		end
		local emp = state and (state.empty_sockets or 0) or 0
		local phase = B.build_phase(state, v)
		local rem_gold = (state and state.money) or 0
		local final_s = B.is_final_shop()
		-- Phase 3 ("affixes"): all 6 items are built AND nothing left to upgrade -> aggressively buy affixes/scrolls!
		if phase == "affixes" then
			local mult_s = emp >= 6 and 1.72 or (emp >= 2 and 1.58 or 1.42)
			return w * mult_s
		end
		-- Pre-Cogliacci final shop: if we're STILL in "upgrade" phase with enough gold & rerolls left,
		-- hunt item upgrades first instead of blowing 3000g on average scrolls before rerolling!
		-- Once gold is below 2600g or after 4+ rerolls (or in "affixes" phase), dump leftover gold into scrolls.
		local rerolls_done = B.shop_rerolls_done or 0
		if final_s and emp > 0 then
			if phase == "upgrade" and rem_gold >= 2600 and rerolls_done < 4 then
				if rem_gold >= 8500 then return w * (top_scroll and 1.24 or 0.92) end
				return w * (top_scroll and 0.88 or 0.48)
			end
			return w * (top_scroll and 1.48 or 1.26)
		end
		-- Smart early window for proven S-tier scrolls: if dc-build-brain confirms top_scroll with WR delta >= +3%
		-- (or hero's main ability at rarity >= 3) and we have >= 2 equipped items + >= 2 empty sockets, don't choke it in phases 1-2!
		local wr_d = entry.aug and entry.aug.wr_delta or 0
		local is_main_s = entry.aug and entry.aug.is_main == true
		local rar_s = entry.aug and entry.aug.rarity or 1
		local s_tier_early = (emp >= 2 and state and #(state.equipped or {}) >= 2)
			and ((top_scroll and wr_d >= 0.03) or (is_main_s and rar_s >= 3 and wr_d >= -0.005))
		-- Phase 2 ("upgrade"): 6 items held with upgrades still pending -> save gold for item upgrades first!
		-- In late game (round 10+) with many empty sockets (>=5), stop starving strong scrolls so empty sockets get filled!
		if phase == "upgrade" then
			if rem_gold >= 10000 then return w * 1.20 end
			if s_tier_early and rem_gold >= (entry.cost or 0) + 500 then return w * 1.12 end
			if B.is_late_shop and B.is_late_shop() and emp >= 5 then
				if top_scroll and rem_gold >= (entry.cost or 0) + 400 then return w * 1.10 end
				if emp >= 8 and rem_gold >= (entry.cost or 0) + 600 then return w * 0.94 end
			end
			if rem_gold >= 6000 then return w * (top_scroll and 1.08 or 0.86) end
			if top_scroll and rem_gold >= 4200 then return w * 0.88 end
			return w * 0.46
		end
		-- Phase 1 ("build", < 6 items): ALWAYS fill all 6 real item slots BEFORE spending gold on scrolls!
		-- Only allow a proven S-tier scroll when we have plenty of gold left over (>= 2600g) for the next slot.
		local cap_n1 = B.owned_cap_count(state)
		if cap_n1 < B.max_items_cap() then
			if s_tier_early and (rem_gold - (entry.cost or 0)) >= 2600 then return w * 0.96 end
			local missing = B.max_items_cap() - cap_n1
			if missing >= 2 then return w * (top_scroll and 0.32 or 0.20) end
			return w * (top_scroll and 0.36 or 0.24)
		end
		return w * (top_scroll and 0.85 or 0.62)
	end
	-- augments only work in equipped items; pick the highest keep-score item
	entry.apply = function(state,trial)
		if entry.extra_charge and state and (state.sabre_socket or 0)>0 then state.sabre_socket=0
		elseif kind=="active_bonus" and state and (state.ermacor_sockets or 0)>0 then state.ermacor_sockets=state.ermacor_sockets-1
		elseif active and state then state.charge_sockets=math.max(0,(state.charge_sockets or 0)-1) end
		if amplifier and state then state.amplifier_sockets=math.max(0,(state.amplifier_sockets or 0)-1) end
		if state and (state.empty_sockets or 0) > 0 then
			state.empty_sockets = state.empty_sockets - 1
			if state.ermacor_sockets then state.ermacor_sockets=math.min(state.empty_sockets,state.ermacor_sockets) end
			if state.charge_sockets then state.charge_sockets=math.min(state.empty_sockets,state.charge_sockets) end
			if state.amplifier_sockets then state.amplifier_sockets=math.min(state.empty_sockets,state.amplifier_sockets) end
		end
		local best, best_k
		for _, e in ipairs(state.equipped) do
			local k = B.keep_score(e.name, prof, v, entry.aug)
			if not best or k > best_k then best, best_k = e, k end
		end
		local chosen=trial or entry
		chosen.host = best and best.name
	end
	return entry
end

local function lto_option(entry, prof, v, is_bot)
    entry.cost = entry.price
    local item = entry.item
    if B.skip_souvenir(item) then
        entry.defer,entry.tag,entry.is_good_souvenir="skip_souvenir","skip_souvenir",false
        entry.worth=function() return -9999 end
        entry.apply=function() end
        return entry
    end
	if item == "item_aghanims_shard" then
		local worth, note, ability = shard_worth()
		if worth > 0 and B.plan_index(item) then worth = math.max(worth, 1750) end
		entry.note, entry.shard_ability, entry.tag = note, ability, "shard"
		entry.worth = function() return worth end
		entry.apply = function() end
	elseif item:find("^item_dark_carnival_relic_") then
		local relic = item:gsub("^item_dark_carnival_relic_", "")
		local tier = SOUVENIR_TIER[relic] or "C"
		local val = TIER_GOLD[tier] or 1900
		local wr_good = false
		if v and v.souvenirs and v.souvenirs[relic] and (v.souvenirs[relic].n or 0) >= 6 and v.souvenirs[relic].wr then
			local sv = v.souvenirs[relic]
			local base_wr = v.data.wr or 0.5
			local delta = (sv.wr - base_wr) * (sv.n / (sv.n + 20))
			val = val * B.clamp(1 + delta * 3.4, 0.50, 1.65)
			if sv.wr >= base_wr - 0.015 then
				wr_good = true
				val = math.max(val, (entry.price or 0) * 1.18)
			end
		elseif tier == "S" or tier == "A" or tier == "B" then
			val = math.max(val, (entry.price or 0) * (tier == "S" and 1.45 or (tier == "A" and 1.28 or 1.12)))
		end
		entry.note, entry.tag = string.format(S.why_tier, tier), "relic_" .. tier
		local fit=B.souvenir_fit(relic,prof)
		local extra=0
		for _,aug in ipairs(entry.augments or {}) do
			if B.block_auto_card(aug,item) then fit=0;break end
			local w=augment_worth(aug,item,prof,v)
			if w<0 then fit=0;break end
			extra=extra+w
		end
		local rank=B.meta_rank(prof,relic)
		entry.souvenir_rank=rank
		if rank and fit>=0.9 then val=val*(1+(rank==1 and 0.45 or 0.18)*prof.bias.confidence) end
		entry.is_good_souvenir = fit>=0.95 and (tier == "S" or tier == "A" or tier == "B" or wr_good or rank==1)
		val=val*fit+math.min(val*0.25,extra)
		if fit>0 and ACH.relic_mode() and ACH.souvenir_mode() and not ACH.has_souvenir(relic) then
			local rnd = B.current_round and B.current_round() or 0
			val = val + (rnd >= 4 and 4600 or 2800)
			entry.tag = "ach_souvenir"
			entry.is_good_souvenir = true
		end
		entry.worth = function(st)
			if fit<=0 or B.souvenir_conflict(relic,st and st.relics) then return -9999 end
			return val
		end
		entry.apply = function(st)
			st.relics=st.relics or {}
			st.relics[relic]=true
		end
	elseif TOOL_GOLD[item] then
		-- Unlock Upgrade & Duplicate Socket Tools for both bot and overlay based on best inserted augment in read_grid!
		entry.tag = "tool"
		entry.worth = function(state)
			if B.eval_socket_tool then
				local tv = B.eval_socket_tool(item, entry.price, prof, v, state)
				if tv > 0 then return tv end
			end
			return is_bot and 0 or TOOL_GOLD[item]
		end
		entry.apply = function() end
	else
		local aug_pos, aug_neg, has_great_aug = 0, 0, false
		for _, aug in ipairs(entry.augments or {}) do
			local aw, _, is_great = augment_worth(aug, item, prof, v, nil)
			if aw>0 and (aug.is_main or (aug.rarity or 0)>=4) then entry.signature_aug=true end
			aug.worth = aw
			if aw >= 0 then
				aug_pos = aug_pos + aw
				if is_great or aug.fit == "great" then has_great_aug = true end
			else
				aug_neg = aug_neg + aw
			end
		end
		entry.worth = function(state,trial)
			local entry=trial or entry
			entry.aug_credit=nil
			local gain, _, replaced, _, _, _, mult, tag, is_core = slot_change(item, {}, state, prof, v, entry.price)
			local lto_ach_r = B.target_relic(item) and B.count_owned(item) == 0 and aug_neg >= 0
			local lto_ach_p, lto_ach_sib = nil, 0
			if not lto_ach_r and aug_neg >= 0 then
				lto_ach_p, lto_ach_sib = B.target_relic_part(item, state and state.counts)
			end
			entry.is_ach_relic = lto_ach_r
			entry.is_ach_relic_part = lto_ach_p ~= nil
			entry.tag, entry.mult, entry.is_core = lto_ach_r and "lto:ach_relic" or ("lto:" .. (tag or "")), mult, is_core
			local min_lm = lto_ach_r and 0.0 or (lto_ach_p and 0.35 or 0.76)
			if mult < min_lm then return gain + aug_neg * 1.65, replaced end
			if aug_neg < 0 and not is_core and mult < 1.15 then
				return gain + aug_pos * 0.45 + aug_neg * 1.95 - 450, replaced
			end
			local ach_b = lto_ach_r and 3400 or (lto_ach_p and (lto_ach_sib > 0 and 1900 or 1150) or 0)
			local aug_scale = mult >= 1.05 and (has_great_aug and 1.18 or 1.00) or (mult >= 0.85 and 0.74 or 0.35)
			entry.aug_credit=aug_pos*aug_scale
			return gain + ach_b + entry.aug_credit + aug_neg * 1.45, replaced
		end
		entry.apply = function(state) apply_purchase(item, {}, state, prof, v, entry.price) end
	end
	return entry
end

-- Detect shops right before actual boss fights ONLY:
--  * Act 1 Boss (combat_4_*_automaton): backstage right after round 3 (sn == 3 / rnd == 3)
--  * Act 2 Boss (combat_9_*_automaton): backstage right after round 8 (sn == 8 / rnd == 8)
--  * Final Boss Cogliacci (rounds 14+): final shop right after round 13 (sn >= 13 / rnd >= 13 / is_final_shop)
-- Note: rounds 4 & 9 are POST-boss shops, and rounds 10-12 are regular bonus/survive waves (not boss stages).
function B.is_pre_boss_shop()
	local rnd = B.current_round and B.current_round() or 0
	local sh = use("assets.dc_shared")
	local stg = (sh and type(sh.run_stage) == "string" and sh.run_stage or ""):lower()
	local sn = tonumber(stg:match("^combat_(%d+)"))
	if sn==1 or rnd==1 then return false end
	if B.is_final_shop and B.is_final_shop() then return true end
	if sn then
		return sn == 3 or sn == 8 or sn >= 13
	end
	if rnd == 3 or rnd == 8 or rnd >= 13 then return true end
	return false
end

-- Smart lives decision:
--  1) Before an actual boss stage (Act 1 Boss / Act 2 Boss / Cogliacci): buy up to `Hearts Before Boss` slider (0..4)
--     whenever either `Keep Target Lives` or `Lives Only Before Boss` is ON.
--  2) On regular stages with `Keep Target Lives` ON -> buy up to `Hearts on Regular Rounds` slider (0..4).
--  3) On regular stages with `Keep Target Lives` OFF -> skip hearts so 100% gold goes into core items.
function B.want_life_priority(life)
	if not (life and life.price and life.price > 0) then return false, "no_offer" end
	local filled = life.filled or 0
	local keep_on = ui.max_lives and ui.max_lives:Get() == true
	local boss_on = ui.boss_lives and ui.boss_lives:Get() == true
	local rnd = B.current_round and B.current_round() or 0
	local pre_boss = B.is_pre_boss_shop()
	local function slider(w, d)
		local v = w and tonumber(w:Get()) or d
		return math.max(0, math.min(4, math.floor(v or d)))
	end
	local tgt, why
	if pre_boss and (keep_on or boss_on) then
		tgt, why = slider(ui.target_lives_boss, 4), "boss"
	elseif keep_on then
		tgt, why = slider(ui.target_lives, 2), "regular"
	else
		return false, string.format("lives_off_r%d", rnd)
	end
	if life.raw_total==0 or type(life.filled)~="number" or life.filled<0 then
		return false,string.format("%s_r%d_unreadable(tgt=%d)",why,rnd,tgt)
	end
	if scope.dialog and B._life_visit_id==scope.dialog.opened then
		filled=math.max(filled,B._life_visit_floor or 0)
	end
	local want = filled < tgt
	local reason = string.format("%s_r%d(%d/%d)", why, rnd, filled, tgt)
	local now = os.clock()
	if now - (B._life_log_t or 0) > 6 or B._life_log_sig ~= reason then
		B._life_log_t = now
		B._life_log_sig = reason
		local sh_l = use("assets.dc_shared")
		local stg_l = (sh_l and type(sh_l.run_stage) == "string" and sh_l.run_stage ~= "") and sh_l.run_stage or "-"
		Log.Write(string.format("[Build] Жизни: %s [src=%s, hearts=%d/%d, stg=%s, pre_boss=%s] -> %s (цена=%d)",
			reason, tostring(life.src or "?"), math.floor(filled), math.floor(life.raw_total or life.total or 0),
			stg_l, tostring(pre_boss), want and "ПОКУПАТЬ" or "хватает", math.floor(life.price)))
	end
	return want, reason
end

local function life_option(life)
	life.cost = life.price
	life.note = string.format(S.why_life, life.filled, life.total)
	life.tag = string.format("life %d/%d", life.filled or 0, life.total or 0)
	life.worth = function()
		local want = not scope.buyer.life_blocked and B.want_life_priority(life)
		if want then
			return math.max(50000, (life.price or 0) * 10)
		end
		return 0
	end
	life.apply = function() end
	return life
end

-- Option builder for "CRAFTABLE FROM INVENTORY:" recipe buttons beneath the 3 shop cards
-- (e.g. Arcane Boots + Mekansm -> Guardian Greaves 1075g, Eul's + Mystic Staff -> Wind Waker 1400g).
-- Combining owned items frees 1-2 inventory/backpack slots immediately -> top priority!
function B.craft_option(entry, prof, v, init_state)
	entry.cost = entry.price
	entry.is_craft = true
	entry.is_upgrade = true
	local item = entry.item
	if B.purchase_block(item) then
		entry.defer=true
		entry.worth=function() return -9999 end
		entry.apply=function() end
		return entry
	end
	local consumed = entry.consumed or {}
	if entry.unknown_craft then
		entry.tag = "craft_recipe"
		entry.mult = 1.15
		entry.is_core = true
		entry.worth = function(state)
			local cap_n = B.owned_cap_count(state)
			local bonus = cap_n >= 6 and 2200 or 1400
			return (entry.price or 0) * 1.45 + bonus
		end
		entry.apply = function(state)
			if state and (state.cap_items or 0) > 1 then
				state.cap_items = state.cap_items - 1
			end
			if state and (state.bp_free or 0) < 3 then
				state.bp_free = state.bp_free + 1
			end
		end
		return entry
	end
	-- A second Band, Bracer or Null can finish Vambrace. Validate against
	-- the selected route once prepare_route has populated the plan.
	entry.recipe_only=B.repeat_craft[item]
	local is_banned = B.NEVER_BUY[item] == true or (B.EARLY_JUNK[item] and not entry.recipe_only)
	entry.worth = function(state,trial)
		local entry=trial or entry
		if is_banned then return -9999 end
		local gain, _, replaced, _, _, _, mult, tag, is_core, used_n = slot_change(item, consumed, state, prof, v, entry.price)
		entry.tag = "craft:" .. (tag or "upg")
		entry.mult = mult or 1.0
		local un = math.max(used_n or 0, #consumed)
		local cap_n = B.owned_cap_count(state)
		-- Huge bonus: we already own ALL components, buying just the recipe finishes a T3-T5 item AND frees slots!
		local slot_relief = (un >= 2 and (cap_n >= 6 and 2400 or 1650) or (cap_n >= 6 and 1100 or 750))
		entry.is_core = is_core or ((mult or 0) >= 0.80) or (un >= 2 and (mult or 0) >= 0.68)
		local floor_val = ((mult or 0) >= 0.72) and ((entry.price or 0) * 1.38 + slot_relief) or (gain + slot_relief)
		local ach_c = (B.target_relic(item) and B.count_owned(item) == 0) and 2400 or 0
		return math.max(gain + slot_relief, floor_val) + ach_c, replaced
	end
	entry.apply = function(state) apply_purchase(item, consumed, state, prof, v, entry.price) end
	return entry
end

-- Realistic gold valuation: save early for real items, relax when gold piles up on a full 6/6 inventory
-- so late-game slot upgrades actually happen instead of hoarding 9k+
-- Compare the optional scroll against a *finishable* upgrade using this
-- pass's prices, slots and build score. A component by itself is not a finish.
function B.finish_value(o,net,money,lambda)
    if not (o and o.item and o.cost and net and net>0) or o.defer or o.order
        or (o.kind and o.kind~="craft" and o.kind~="offer") then return end
    if not (o.kind=="craft" or o.is_upgrade or o.is_boots_upgrade or o.pair_target) then return end
    local need=math.max(o.cost,o.parts_sum or 0)
    if need>money or (o.kind~="craft" and need<=0) or B.purchase_block(o.item) then return end
    if o.parts and B.all_parts_buyable and not B.all_parts_buyable(o) then return end
    return net + (lambda or 0)*o.cost
end

-- Protect a ready upgrade when buying an optional souvenir would break
-- its budget. Collection objectives and the primary souvenir keep their value.
function B.compare_reward(best,net,finish,value,money,lambda,ctx)
	if not (ctx and ctx.prof and ctx.prof.bias and ctx.prof.bias.meta and best and finish and value
		and best.item and best.item:find("^item_dark_carnival_relic_") and best.tag~="ach_souvenir"
		and not best.pinned and not best.is_ach_relic and best.cost and finish.aug_fit~="curse") then return best end
	local need=math.max(finish.cost,finish.parts_sum or 0)
	if best.cost+need<=money then return best end
	local priority=finish.pinned or B.wanted(finish.item) or ctx.finish==finish.item
	local core=ctx.prof.bias.meta_index[finish.item] or finish.is_core
	local cost=(net or 0)+(lambda or 0)*best.cost
	local threshold=best.souvenir_rank==1 and 1.15 or best.souvenir_rank and 0.90 or 0.70
	if priority or (core and value>=cost*threshold) then return finish end
	return best
end

function B.compare_scroll(best,net,finish,value,money,lambda)
    if not (best and best.kind=="scroll" and finish and value and best.cost) then return best end
    local need=math.max(finish.cost,finish.parts_sum or 0)
    local both=money>=best.cost+need
    local paid=(net or 0)+(lambda or 0)*best.cost
    -- Craft first if both fit: combining parts changes the set of sockets.
    -- A pinned upgrade uses reserved gold. Otherwise compare the two gains
    -- on the same scale before spending the last gold in this shop.
    local upgrade=both or finish.pinned or value>=paid
    local pick=upgrade and finish or best
    pick.scroll_check=string.format("%s=%dg/%.0f %s=%dg/%.0f gold=%d",
        (finish.item or "?"):gsub("^item_",""),math.floor(need),value,
        best.aug and best.aug.ability or "scroll",math.floor(best.cost),paid,math.floor(money))
    return pick
end

function B.plan_shop(options, money, state, prof, job)
	local view=job.view
	local final_s = B.is_final_shop()
	local late_s = final_s or B.is_late_shop()
	local function eff_lambda(rem, st)
		if final_s then
			-- Final backstage shop before Cogliacci: gold left unspent is wasted!
			return rem >= 2200 and 0.44 or 0.56
		end
		local ph = B.build_phase(st, view)
		if ph == "affixes" then
			-- All 6 items are fully upgraded: lower threshold so gold gets converted into affixes/scrolls & lives
			if rem >= 3000 then return 0.52 end
			return (st.empty_sockets or 0) > 0 and 0.68 or 0.78
		end
		if (st.free or 0) == 0 then
			if rem <= 3000 then return late_s and 0.78 or 0.88 end
			return math.max(0.46, 0.88 - (rem - 3000) / 10000)
		end
		if (st.free or 0) == 1 and rem >= 2600 then
			-- Filling the 6th slot (5/6): relax smoothly as gold grows so we buy the 6th item instead of hoarding/rerolling
			local base_l = late_s and 0.78 or 0.86
			return math.max(0.56, base_l - (rem - 2600) / 12500)
		end
		if (st.real_items or 0) <= 1 and rem >= 1500 then
			return 0.86
		elseif rem >= 3600 then
			return math.max(late_s and 0.60 or 0.68, 0.92 - (rem - 3600) / 14500)
		end
		return late_s and 0.84 or 0.92
	end

	local ctx=job.ctx
	local reserve=B.finish_reserve(ctx,options,money,final_s)
	local synth = {}
	local active_slots_free = (state and state.free) or 0
	local part_slots_free = active_slots_free + ((state and state.bp_free) or 0)
	local cur_cap_sy = B.owned_cap_count(state)
	local cap_sy = B.max_items_cap()
	-- In the FINAL shop before Cogliacci (no next shop to finish an unaffordable card!),
	-- NEVER buy partial components when all 6 active slots are already full (state.free == 0):
	-- an unfinishable component (Vitality Booster / Staff of Wizardry) just rots in the inactive backpack
	-- with 0 stats instead of buying affix scrolls / tools / rerolls!
	local allow_synth_parts = part_slots_free > 0 and ((not final_s) or active_slots_free > 0)
	for _, o in ipairs(options) do
		local mask=active_slots_free>0 and o.kind==nil and (o.cost or 0)>money and B.late_mask(ctx,o,money,state.counts)
		if allow_synth_parts and (mask or not o.defer) and o.kind == nil and B.allow_partial_aura(o,money,ctx) and o.parts and o.slot ~= nil
			and (o.cost or 0) > money and (mask or B.partial_useful(ctx,o,money,final_s)) and B.can_reserve_part(o,options,final_s,ctx,state.counts) then
			local _, owned_real_sy = B.card_part_counts(o)
			-- At 6/6 items, NEVER start nibbling a brand-new unowned sibling item (e.g. 200g Fluffy Hat for 2200g Force Staff
			-- when only 699g left) — reserve that gold for direct boot/item upgrades, Shard, and empty sockets!
			local cap_part_ok = (cur_cap_sy < cap_sy)
				or (owned_real_sy > 0)
				or o.pinned
				or o.is_boots_upgrade
				or (o.is_ach_relic or o.is_ach_relic_part)
				or (final_s and money >= (o.cost or 0) * 0.50)
				or (o.is_upgrade and money >= (o.cost or 0) * 0.65)
			local want = cap_part_ok and (
				o.pinned or o.is_core or B.plan_rank(ctx,o)>0 or o.is_ach_relic or o.is_ach_relic_part
				or (o.is_upgrade and (o.mult or 0) >= (final_s and 0.60 or 0.85))
				or (final_s and owned_real_sy > 0 and (o.mult or 0) >= 0.60)
				or (o.mult or 0) >= 0.90
				or (final_s and (o.mult or 0) >= 0.78 and (o.gain or 0) > 0)
			)
			if want then
				-- Keep the quoted recipe cost available, then price the exact boot component we can still buy.
				local boots_step = not final_s and B.boot_step(ctx,o,state.counts)
				local budget = boots_step and reserve and reserve.craft and (money-reserve.amount) or money
				local part = mask or (B.next_unowned_part and B.next_unowned_part(o, nil, budget, ctx))
				if boots_step and part and B.part_priority(part)<0 then part=nil end
				local is_tiny_new = not boots_step and (owned_real_sy == 0) and (not o.is_boots_upgrade) and not (o.is_ach_relic or o.is_ach_relic_part)
					and part and B.is_raw_component(part.item) and (part.price or 0) < 900
					and (cur_cap_sy >= cap_sy - 1 or money < (o.cost or 0) * 0.36)
				if part and (not is_tiny_new) and (part.price or 0) > 0 and (part.price or 0) <= money then
					local unowned_non_recipe = 0
					for _, p in ipairs(o.parts) do
						if not p.owned and not p.recipe then unowned_non_recipe = unowned_non_recipe + 1 end
					end
					local base_w = item_worth(part.item, prof or {}, 0, part.price or 0)
					if not base_w then base_w = (part.price or 0) * 0.94 end
					local pw = base_w * 0.92 + ((unowned_non_recipe <= 1) and 650 or 0)
					pw = pw + (o.pinned and 140 or 0) + (o.is_boots_upgrade and 240 or 0) + (o.is_ach_relic and 1400 or (o.is_ach_relic_part and 750 or 0))
					if part.item=="item_boots" and not B.owned_boot_branch(state.counts) then
						pw=pw+300
					end
					local pin = part.item or ("row:" .. tostring(part.index))
					local ptag = string.format("шаг->%s:%s",
						tostring(o.item):gsub("^item_", ""), tostring(pin):gsub("^item_", ""))
					local plan=ctx and ctx.six
					if plan and plan.flexible and plan.meta[o.item] and o.aug_fit~="curse" then
						local started=o.pinned and owned_real_sy>0 and plan.required[o.item]
							and B.open_component(plan,part.item,state.counts) and B.part_priority(part)>=0
						if (started or plan.open[part.item]) and part.price<=B.item_cost(part.item,0)*(started and 1.35 or 1.12) then
							pw=math.max(pw,part.price+150)
						end
					end
					if boots_step and part.price<=B.item_cost(part.item,0)*1.65 then
						pw=math.max(pw,part.price+300)
					end
					if mask then pw=math.max(pw,part.price+450) end
					local popt = { kind = "part", item = o.item, slot = o.slot, parts = (mask or boots_step) and {part} or o.parts,
						cost = part.price, tag = ptag, mult = o.mult, is_core = o.is_core,
						is_ach_relic = o.is_ach_relic, is_ach_relic_part = o.is_ach_relic_part,
						is_upgrade = (not final_s) or (o.is_upgrade == true), is_save_step = true, pinned = o.pinned, manual_pin = o.manual_pin,
						parent_cost = o.cost, parent_item = o.item, part_item = part.item }
					popt.worth = function() return pw end
					o.part_net=pw-eff_lambda(money,state)*part.price
					popt.apply = function(st)
						apply_purchase(pin,{},st,prof,view,part.price)
					end
					synth[#synth + 1] = popt
				end
			end
		end
	end
	for _, p in ipairs(synth) do options[#options + 1] = p end
	local lambda = eff_lambda(money, state)

	-- Priority #1 save_target: any ready "CRAFTABLE FROM INVENTORY" recipe we can't quite afford yet!
	-- In the final shop before Cogliacci (round >= 13), never hold back gold for a future shop that won't happen.
	local save_target, save_net
	if not final_s then
		local best_craft_save, best_craft_cost
		for _, o in ipairs(options) do
			if o.kind == "craft" and o.cost and o.cost > money and (o.gain or 0) > lambda * o.cost then
				-- Prefer cheapest ready recipe first so we free a backpack slot fastest!
				if not best_craft_save or o.cost < best_craft_cost then
					best_craft_save, best_craft_cost = o, o.cost
				end
			end
		end
		if best_craft_save then
			save_target, save_net = best_craft_save, 1e9
		end
	end

	-- Otherwise, if a core/upgrade card in this shop is unaffordable, save/pin/partial-craft it instead of blowing gold on junk!
	-- At the fixed 6-item cap, NEVER set save_target to a brand-new 7th separate item (it would block buying affixes & rerolls!).
	-- In the final shop before Cogliacci (round >= 13), NEVER set save_target: there is no next shop to earn gold for!
	if not save_target and not final_s then
		local cur_cap_sv = B.owned_cap_count(state)
		local cap_sv = B.max_items_cap()
		for _, o in ipairs(options) do
			local ach_r_sv = B.target_relic(o.item) and o.aug_fit ~= "curse" and B.count_owned(o.item) == 0
			local high_prio = B.plan_rank(ctx,o)>0 or o.is_core or (o.is_upgrade and (o.mult or 0) >= 0.95) or ((o.mult or 0) >= 1.15 and o.parts) or ach_r_sv
			local allowed_sv = ((cur_cap_sv < cap_sv) or o.is_upgrade or (not B.is_cap_item(o.item))) or ach_r_sv
			if not o.defer and allowed_sv and high_prio and o.kind ~= "craft" and o.kind ~= "offer" and o.item and o.cost and o.cost > money and o.gain and o.gain > lambda * o.cost and o.aug_fit ~= "curse" then
				local min_frac = o.parts and 0.30 or 0.58
				local delay=B.saving_value(o,ctx,money)
				if delay and (money >= o.cost * min_frac or (o.cost - money) <= 2000 or o.pinned) then
					local sn = (o.gain - lambda * o.cost) + B.plan_rank(ctx,o)*110 + (o.pinned and 300 or 0) + (o.is_core and 430 or 0) + (o.is_upgrade and 350 or 0) - delay
					if not save_target or sn > save_net then save_target, save_net = o, sn end
				end
			end
		end
	end
	if reserve and reserve.price>money then save_target=reserve.offer end
	job.save_target = save_target

	local picked = {}
	-- After the first choice, prices and role gaps refer to a hypothetical
	-- inventory. Protect the live cards used by pins, sales and fallback.
	local projected=false
	local function project()
		if projected or #picked==0 then return end
		projected=true
		local remaining={}
		for _,live in ipairs(options) do
			if not live.order and not live.defer and live.cost and live.cost<=money then
				local trial={live=live}
				for k,v in pairs(live) do trial[k]=v end
				remaining[#remaining+1]=trial
			end
		end
		options=remaining
	end
	local check_scroll=(job.specials and job.specials.scrolls and #job.specials.scrolls>0) or (prof and prof.bias and prof.bias.meta)
	local function choose()
		local finish,finish_value
		state.money = money
		local lam = eff_lambda(money, state)
		local best, best_net
		local ordered,order_net,ready,ready_net,recipe
		local cards={}
		for _, o in ipairs(options) do
			if not o.order and not o.defer and o.cost and (o.cost > 0 or (o.kind == "craft" and o.cost == 0)) and o.cost <= money then
				local blocked_by_save = false
				local same_save_step = o.is_save_step and save_target and o.parent_item == save_target.item
				if save_target and o.kind ~= "life" and o.kind ~= "craft" and not same_save_step
					and (save_target.kind=="craft" or B.meta_grade(ctx,o)==0) then
					if save_target.kind == "craft" then
						-- Protect gold for pending inventory recipe combine (only allow cheap critical scrolls/shard if rich)
						local keep_need = save_target.cost * 0.85
						if (money - o.cost) < keep_need and not (o.item == "item_aghanims_shard" and money >= o.cost + save_target.cost * 0.5) then
							blocked_by_save = true
						end
					elseif o.kind == "part" and not final_s then
						-- Never spend gold reserved for save_target on an unrelated card's partial component
						if not (o.is_ach_relic and not save_target.is_ach_relic) then
							if (money - o.cost) < save_target.cost * 0.65 then
								blocked_by_save = true
							end
						end
					elseif not o.is_core
						and not o.is_ach_relic
						and not o.is_ach_relic_part
						and not o.is_good_souvenir
						and not o.is_boots_upgrade
						and not (o.is_upgrade and (o.mult or 0) >= 0.96)
						and not (o.item and B.is_part_of(o.item, save_target.item)) then
						if (money - o.cost) < save_target.cost * 0.62 then
							blocked_by_save = true
						end
					end
				end
				local space_for_part=o.kind~="part" or (state.free+state.bp_free>0 and (not final_s or state.free>0))
				if space_for_part and not blocked_by_save and B.spend_allowed(ctx,o,money,nil,state.counts) and (not o.parts or o.kind~=nil or B.parts_fit(o,state)) then
					local gain,replaced
					if #picked==0 and o.gain~=nil then
						gain,replaced=o.gain,o.replaced
					else
						gain,replaced=B.shop_gain(o,state,ctx,projected)
					end
					-- Guard low late-game lambda: slot replacements still require strong items
					local quality_ok = (not replaced) or o.kind == "craft" or o.is_core or (o.mult or 0) >= 0.92 or B.target_relic(o.item)
					local net = quality_ok and (gain - lam * o.cost) or -9999
					local fv=check_scroll and B.finish_value(o,net,money,lam)
					if fv and (not finish or fv>finish_value) then finish,finish_value=o,fv end
					if net > 0 and (not best or net > best_net) then best, best_net = o, net end
					if net>0 and o.kind=="craft" and B.meta_grade(ctx,o)==2 and (not recipe or net>recipe.net) then recipe=o end
					if net>0 and B.meta_grade(ctx,o)==2 and o.aug_fit~="curse"
						and (not ready or net>ready_net) then ready,ready_net=o,net end
					if net>0 and ctx and ctx.six and ctx.six.mode=="custom" and not ctx.spike and not ctx.hurt and o.item then
						local row=ctx.six.by[o.item] or ctx.six.path[o.item]
						if row and row.reason=="priority" and not row.done and
							(not ordered or row.index<ordered.index or (row.index==ordered.index and net>order_net)) then
							ordered,order_net={index=row.index,card=o},net
						end
					end
					o.net, o.replaced_now = net, replaced
					if net>0 and not replaced and o.kind==nil and o.parts and not o.is_ach_relic
						and not o.is_ach_relic_part and not o.pair_target then
						cards[#cards+1]=o
					end
				end
			end
		end
		if not best then return false end
		if ordered and best.kind~="life" and not best.is_ach_relic and best.tag~="ach_souvenir" and not best.manual_pin then
			best,best_net=ordered.card,order_net
		end
		-- A finished item anywhere on the chosen route beats a side
		-- purchase or unfinished card. Re-evaluate after every purchase.
		if recipe then ready,ready_net=recipe,recipe.net end
		if ready and best.kind~="life" and not best.is_ach_relic and not best.is_ach_relic_part
			and best.tag~="ach_souvenir" and not B.wanted(best.item) then
			best,best_net=ready,ready_net
		end
		local initial=best
		best=B.compare_reward(best,best_net,finish,finish_value,money,lam,ctx)
		best=B.compare_scroll(best,best_net,finish,finish_value,money,lam)
		if not ordered and best.kind==nil and best==initial and not best.scroll_check and not best.is_ach_relic and not best.is_ach_relic_part then
			local pair=B.best_pair(cards,best,money,state,ctx,eff_lambda)
			if not ready or B.meta_grade(ctx,pair)==2 then best=pair end
		end
		best.order, best.replaced_then = #picked + 1, best.replaced_now
		picked[#picked + 1] = best
		money = money - best.cost
		state.money = money
		best.apply(state,best)
		return true
	end
	local complete,extras=false,0
	return function()
		project()
		if not complete and #picked<10 and choose() then return false end
		complete=true

		if final_s and extras<8 then
			-- LAST SHOP BEFORE COGLIACCI: leftover gold evaporates, so keep spending until nothing useful is affordable.
			-- Ranking of "what is best for the last coins": a missing heart (esp. the 1st/2nd) > real upgrades/crafts >
			-- biggest positive-gain option we can actually fit & buy. While upgrades are still pending with >=2400g and
			-- rerolls available, hold back dumping gold on weak non-upgrade scrolls/parts so rerolls hunt item finishes first!
			local phase_fin = B.build_phase(state, view)
			local rr_avail = job.specials and job.specials.reroll_ready and (job.specials.reroll or 99999) <= money
				and B.roll_enabled(job.specials.reroll,money)
			local hunt_upgrades_first = ui.roll_priority:Get()>0 and (phase_fin == "upgrade") and rr_avail and (B.shop_rerolls_done or 0) < 6 and money >= 2400
			local free_tot_fin = B.free_total_slots and B.free_total_slots() or 0
			local best_left, best_gain, finish, finish_value
			for _, o in ipairs(options) do
				if not o.order and not o.defer and o.cost and (o.cost > 0 or o.kind == "craft") and o.cost <= money then
					local can_pick = not (hunt_upgrades_first and not TOOL_GOLD[o.item] and not o.pinned and o.kind ~= "life" and o.kind ~= "craft" and not o.is_upgrade)
					if can_pick then
						if o.kind == "part" then
							-- In the final shop, partial parts are ONLY useful if they equip into an active slot (0..5),
							-- never into an inactive backpack slot!
							if (state and (state.free or 0) or 0) < 1 or free_tot_fin < 1 then can_pick = false end
						elseif o.parts and o.slot ~= nil then
							local owned_l = math.max(B.card_part_counts(o), B.effective_owned_parts(o, state.counts))
							local pair_l = B.owned_pair_upgrade(o.item, state.counts or {}, view) ~= nil
							if not B.cap_allows(o.item, owned_l, state, o.is_core, o.cost, pair_l, o.pinned, view)
								or not B.parts_fit(o,state) or (B.slots_can_fit and not B.slots_can_fit(o)) then
								can_pick = false
							end
						end
					end
					if can_pick then
						local g = 0
						if o.kind == "life" then
							local f = o.filled or 0
							if B.want_life_priority(o) then g = (f <= 1 and 9000) or (f == 2 and 5200) or 3000 end
						else
							local wg = o.worth and B.shop_gain(o,state,ctx,projected)
							g = tonumber(wg) or o.gain or 0
							if o.is_upgrade and g > 0 then g = g + 900 end
						end
						local fv=check_scroll and B.finish_value(o,g,money,0)
						if fv and (not finish or fv>finish_value) then finish,finish_value=o,fv end
						if g > 0 and (not best_gain or g > best_gain) then best_left, best_gain = o, g end
					end
				end
			end
			if best_left then
				best_left=B.compare_reward(best_left,best_gain,finish,finish_value,money,0,ctx)
				best_left=B.compare_scroll(best_left,best_gain,finish,finish_value,money,0)
				if best_left==finish then best_gain=finish_value end
				Log.Write(string.format("[Build] Финальная лавка: тратим остаток (%dg) на %s (+%d)",
					math.floor(money), tostring(best_left.item or best_left.tag or best_left.kind or "?"):gsub("^item_", ""), math.floor(best_gain or 0)))
				best_left.order = #picked + 1
				picked[#picked + 1] = best_left
				money = money - best_left.cost
				state.money = money
				if best_left.apply then best_left.apply(state,best_left) end
				extras=extras+1
				return false
			end
		end
		job.picked,job.left,job.lambda=picked,money,lambda
		return true
	end
end

local function prepare_shop(job)
	local v,prof,state,need_plan=job.view,job.prof,job.state,job.plan
	local autoplay=PAGES.find(PAGES.autoplay,"Self-Play","Enable")
	local is_bot=autoplay~=nil and autoplay:Get()
	shop.read_counts=state.counts
	local prev_card_vis, prev_scroll_vis, prev_lto_vis = {}, {}, {}
	for _, po in ipairs(shop.offers or {}) do
		if po.visual and po.item then prev_card_vis[tostring(po.slot or -1) .. ":" .. po.item] = po.visual end
	end
	for _, ps in ipairs((shop.specials and shop.specials.scrolls) or {}) do
		if ps.visual and ps.aug then prev_scroll_vis[tostring(ps.index or -1) .. ":" .. tostring(ps.aug.ability or "")] = ps.visual end
	end
	for _, pl in ipairs((shop.specials and shop.specials.offers) or {}) do
		if pl.visual and pl.item then prev_lto_vis[tostring(pl.index or -1) .. ":" .. pl.item] = pl.visual end
	end

	local options = {}
	local offers = {}
	local fit_rank = {curse = 4, great = 3, good = 2, weak = 1, bad = 0}
	for i=0,job.size-1 do
		local offer=job.cards[i]
		if offer then
			offer.slot = i
			-- Missing titles are filtered out below. Never interpret a partial
			-- scan as confirmation that a reroll brought different stock.
			if need_plan and (not offer.item or #offer.parts==0) then job.unread=true end
			-- Preview outstanding toggles. A discarded scan cannot change
			-- the stored owner or acknowledge an in-flight command.
			B.sync_pin(offer, os.clock(),true)
			if offer.item then
				if need_plan then
					offers[#offers + 1] = card_option(offer, prof, v, state)
					options[#options + 1] = offer
				else
					-- Lightweight overlay mode: compute aug_fit for card badges without closures or plan_shop()
					local best_fit = nil
					for _, aug in ipairs(offer.augments) do
						augment_worth(aug, offer.item, prof, v, state)
						if aug.fit and (not best_fit or (fit_rank[aug.fit] or 0) > (fit_rank[best_fit] or 0)) then
							best_fit = aug.fit
						end
					end
					offer.aug_fit = best_fit
					offers[#offers + 1] = offer
				end
				local pvis = prev_card_vis[tostring(i) .. ":" .. offer.item]
				if pvis and pvis.view == v and pvis.aug_fit == offer.aug_fit then
					offer.visual = pvis
				end
			end
		end
	end
	local specials = job.specials
	for _, entry in ipairs(specials.scrolls or {}) do
		local psv = entry.aug and prev_scroll_vis[tostring(entry.index or -1) .. ":" .. tostring(entry.aug.ability or "")]
		if psv and psv.view == v then entry.visual = psv end
	end
	for _, entry in ipairs(specials.offers or {}) do
		local plv = entry.item and prev_lto_vis[tostring(entry.index or -1) .. ":" .. entry.item]
		if plv and plv.view == v then entry.visual = plv end
	end
	if not need_plan then
		job.offers,job.phase=offers,"ready"
		return
	end
	B.room_profile(prof)
	for _, entry in ipairs(specials.crafts or {}) do options[#options + 1] = B.craft_option(entry, prof, v, state) end
	for _, entry in ipairs(specials.scrolls) do options[#options + 1] = B.scroll_option(entry, prof, v, state) end
	for _, entry in ipairs(specials.offers) do options[#options + 1] = lto_option(entry, prof, v, is_bot) end
	if specials.life and is_bot then options[#options + 1] = life_option(specials.life) end

	-- Deep-clone inventory state before plan_shop simulates purchases!
	-- Otherwise apply_purchase() mutates shop.state in-place (e.g. turning 5/6 real items into fake 6/6),
	-- which makes auto_buy's B.cap_allows() block buying the 6th slot and switches build_phase to "upgrade"!
	job.sim=B.sim_state(state)
	job.sim.money=job.money
	job.options,job.offers,job.ctx=options,offers,B.shop_context(prof,v,options,job.money)
	B.prepare_route(job.ctx,job.sim,options)
	job.phase,job.cursor="score",1
end

local function score_shop(job)
	local start,first=os.clock(),job.cursor
	while job.cursor<=#job.options do
		local o=job.options[job.cursor]
		o.order,o.net,o.part_net,o.scroll_check=nil,nil,nil,nil
		o.gain,o.replaced=B.shop_gain(o,job.sim,job.ctx)
		if o.parts and o.cost and o.cost>job.money and job.ctx.round<13 and not B.keep_pin(o) and not o.defer
			and not B.saving_value(o,job.ctx,job.money) then o.defer="horizon" end
		job.cursor=job.cursor+1
		if job.cursor-first>=4 or os.clock()-start>=0.0015 then break end
	end
	if job.cursor>#job.options then job.phase="plan" end
end

local function publish_shop(job)
	for _,offer in ipairs(job.offers) do
		offer.pinned=offer.observed_pin
		B.sync_pin(offer,os.clock())
	end
	shop.prof,shop.view,shop.state=job.prof,job.view,job.state
	shop.counts={}
	for name,n in pairs(job.state.counts) do shop.counts[name]=n end
	shop.offers,shop.specials,shop.unread=job.offers,job.specials,job.unread
	if job.plan then
		shop.money,shop.strategy,shop.save_target=job.money,job.ctx,job.save_target
		B.route=job.ctx.route
		B.commit_branch(job.ctx)
		if job.ctx.sampled then B.income,B.departure=job.ctx.income,nil end
		shop.picked,shop.left,shop.lambda=job.picked,job.left,job.lambda
		B.show_plan(job)
	end
end

local function scan_cards(job)
	local start=os.clock()
	local first=job.index
	while job.index<job.size do
		local i=job.index
		local card=job.container:GetChild(i)
		if card and card:IsVisible() then
			job.cards[i]=read_offer(card,job.plan)
			if job.cards[i] then job.cards[i].pin_read_at=start end
		end
		job.index=i+1
		if job.index-first>=2 or os.clock()-start>=0.0015 then break end
	end
	if job.index==job.size then job.phase="inventory" end
end

local function scan_inventory(job)
	local v=B.stats_view()
	local prof=hero_profile(v)
	B.build_rules()
	if scope.ui.adaptive:Get() then B.sync_core(prof,v) end
	local state=inventory_state(prof,v,job.plan)
	job.view,job.prof,job.state=v,prof,state
	job.phase="specials"
end

function B.scan_ttl(job)
	local dt=math.max(shop.frame_dt or 0,job.slow_dt or 0)
	-- At 1 FPS a scan could restart indefinitely after just six frames.
	-- All prices, cards, money and layout still have to match at commit.
	return math.min(24,math.max(2.5,dt*18))
end

local function same_panel(container,i,was)
	local now=container:GetChild(i)
	-- Some hosts allocate new Lua wrappers on every GetChild call.
	return now and now:IsValid() and now:IsVisible() and (now==was or container:GetChild(i)~=now)
end

local function intact(entry)
	local icon,price,title=entry.icon,entry.price_label,entry.title_label
	return (not icon or (icon:IsValid() and icon:IsVisible() and image_src(icon)==entry.icon_src))
		and (not price or (price:IsValid() and price:IsVisible() and price:GetText()==entry.price_text))
		and (not title or (title:IsValid() and title:IsVisible() and title:GetText()==entry.title_text))
end

local function rows_intact(offer)
	if offer.pin_panel and not offer.pin_panel:IsValid() then return false end
	if B.pin_snapshot(offer.panel,offer.pin_panel)~=offer.pin_snapshot then return false end
	local rows=offer.rows
	if not rows then return true end
	if not rows:IsValid() or not rows:IsVisible() or rows:GetChildCount()~=offer.row_count then return false end
	for _,part in ipairs(offer.parts) do
		local row=part.panel
		if not row:IsValid() or not row:IsVisible() or not same_panel(rows,part.index,row) then return false end
		local locked=row:HasClass("Disabled") or row:HasClass("RecipeLocked") or row:HasClass("Locked")
		local recipe=row:HasClass("IsRecipe")
		if locked~=part.disabled or recipe~=part.recipe_class or (row:HasClass("OwnedItem") and not recipe)~=part.owned_class
			or not intact(part) then return false end
	end
	return true
end

local function same_scroll(entry)
	if not entry.details then return true end
	if not entry.details:IsValid() or not entry.details:IsVisible() then return false end
	local old,new=entry.aug,read_augment(entry.details)
	if not new or new.ability~=old.ability or new.title~=old.title or new.icon~=old.icon
		or new.rarity~=old.rarity or #new.lines~=#old.lines then return false end
	for i,line in ipairs(new.lines) do if line~=old.lines[i] then return false end end
	return true
end

local function valid_batch(job,final)
	if scope.dialog~=job.dialog or not job.container:IsValid() or not job.container:IsVisible()
		or job.size~=job.container:GetChildCount() then return false end
	if os.clock()-job.started>B.scan_ttl(job) then return false end
	if not final then return true end
	if B.inv_signature()~=job.inv or (job.plan and gold()~=job.money) then return false end
	for i=0,job.size-1 do
		local card=job.container:GetChild(i)
		local offer=job.cards[i]
		if card and card:IsVisible() then
			if not offer or not offer.panel:IsValid() or not offer.panel:IsVisible() then return false end
			if offer.panel~=card and job.container:GetChild(i)==card then return false end
			if not intact(offer) or (job.plan and not rows_intact(offer)) then return false end
		elseif offer then return false end
	end
	for _,group in ipairs({job.specials.scrolls,job.specials.offers,job.specials.crafts}) do
		for _,entry in ipairs(group) do
			if entry.panel and (not entry.panel:IsValid() or not entry.panel:IsVisible()) then return false end
			if entry.panel and (entry.kind=="scroll" or entry.kind=="offer") then
				local p=entry.panel
				if p:HasClass("Purchased") or p:HasClass("SoldOut") or p:HasClass("Disabled")
					or (entry.kind=="offer" and p:HasClass("Owned")) then return false end
				if not intact(entry) then return false end
				if job.plan then
					if entry.container and (not entry.container:IsValid() or not entry.container:IsVisible()
						or not same_panel(entry.container,entry.index,p)) then return false end
					if entry.kind=="scroll" and not same_scroll(entry) then return false end
				end
			end
		end
	end
	return true
end

local function progress(job)
	if not valid_batch(job,job.phase=="ready") then
		shop.batch=nil
		return false
	end
	if job.state then shop.read_counts=job.state.counts end
	if job.phase=="cards" then
		scan_cards(job)
	elseif job.phase=="inventory" then
		scan_inventory(job)
	elseif job.phase=="specials" then
		if not read_specials(job) then return false end
		if job.plan then job.phase="prepare" else prepare_shop(job) end
	elseif job.phase=="prepare" then
		prepare_shop(job)
	elseif job.phase=="score" then
		B._pair_cache=job.pairs
		score_shop(job)
	elseif job.phase=="plan" then
		B._pair_cache=job.pairs
		job.choose=job.choose or B.plan_shop(job.options,job.money,job.sim,job.prof,job)
		if job.choose() then job.phase="ready" end
	else
		shop.batch=nil
		publish_shop(job)
		return true
	end
	return false
end

function B.advance_shop()
	local job=shop.batch
	if not job then return false end
	local dt=shop.frame_dt or 0
	local budget=dt>=0.075 and math.min(0.008,dt*0.037) or 0
	local deadline=os.clock()+budget
	if dt>=0.25 and dt>(job.slow_dt or 0) then
		job.slow_dt=dt
		if job.plan and (not shop.slow_note or os.clock()-shop.slow_note>16) then
			shop.slow_note=os.clock()
			Log.Write(string.format("[Build] Редкие кадры %.0f мс, чтение лавки до %.0f мс за кадр",dt*1000,budget*1000))
		end
	end
	for i=1,28 do
		local started,phase=os.clock(),job.phase=="specials" and (job.section or "scrolls") or job.phase
		local ok,done=pcall(progress,job)
		local ms=(os.clock()-started)*1000
		if not shop.peak_ms or ms>shop.peak_ms then shop.peak_ms,shop.peak_phase=ms,phase end
		shop.read_counts,B._pair_cache=nil,nil
		if not ok then
			shop.batch=nil
			if not job.container:IsValid() then return false end
			error(done,0)
		end
		-- The buyer consumes and validates the ready snapshot itself on the next tick.
		if done or shop.batch~=job or job.phase=="ready" or budget==0 or os.clock()>=deadline then return done end
	end
	return false
end

local function read_shop(need_plan)
	local job=shop.batch
	if job and (job.dialog~=scope.dialog or job.plan~=need_plan) then shop.batch=nil end
	if not shop.batch then
		local container=find("BasicItemsContainer",true)
		if not container or not container:IsVisible() then return false end
		shop.batch={dialog=scope.dialog,container=container,size=container:GetChildCount(),index=0,
			phase="cards",plan=need_plan,cards={},pairs={},started=os.clock(),inv=B.inv_signature(),money=need_plan and gold() or 0}
	end
	local done=B.advance_shop()
	-- Only the requesting buyer may commit. Keep the final validation of
	-- the inventory, prices and panels even if planning took a single frame.
	if not done and need_plan and (shop.frame_dt or 0)>=0.25 and shop.batch and shop.batch.phase=="ready" then
		return B.advance_shop()
	end
	return done
end
--#endregion

--#region Drawing
local GOLD, image, fill, glow, frame_rect, ribbon, stats_view, sockets, grid_open, read_grid, socket_advice, update_sockets, draw_sockets, draw_shop
do
local GOOD, BAD = Color(110, 210, 110, 255), Color(230, 85, 80, 255)
GOLD = Color(255, 200, 90, 255)
local images = {}

function image(path)
	local handle = images[path]
	if handle == nil then
		-- a missing file comes back as handle 0
		local h = Render.LoadImage(path)
		handle = h ~= 0 and h or false
		images[path] = handle
	end
	return handle or nil
end

local function item_icon(item)
	if not item then return nil end
	if item:find("^item_recipe_") then return image("panorama/images/items/recipe_png.vtex_c") end
	local relic = item:match("^item_dark_carnival_relic_(.+)$")
	if relic then
		-- hero souvenirs without a picture of their own get the generic relic icon
		return image("panorama/images/items/dark_carnival_game_mode/dark_carnival_relic_" .. relic .. "_png.vtex_c")
			or image("panorama/images/dota_plus/relic_icon_png.vtex_c")
	end
	return image(scope.item_icon_path(item))
end

B.image_tints = {}
B.image_uv0, B.image_uv1 = Vec2(0, 0), Vec2(1, 1)
local function draw_image(handle, x, y, w, h, alpha, gray)
	if not handle then return end
	-- the grayscale flag draws nothing for these textures, so "gray" only fades the icon
	local a = alpha or (gray and 215) or 255
	local tint = B.image_tints[a]
	if not tint then
		tint = Color(255, 255, 255, a)
		B.image_tints[a] = tint
	end
	Render.Image(handle, Vec2(x, y), Vec2(w, h), tint, 4,
		Enum.DrawFlags.RoundCornersAll, B.image_uv0, B.image_uv1, 0)
end

local function fmt(n)
	local s = tostring(round(n))
	local sign, digits = s:match("^(-?)(%d+)$")
	if not digits then return s end
	return sign .. digits:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
end

function fill(x, y, w, h, color, r)
	Render.FilledRect(Vec2(x, y), Vec2(x + w, y + h), color, r or 6, Enum.DrawFlags.RoundCornersAll)
end

-- Pre-allocated static colors so 144+ FPS OnDraw does 0 Color allocations per frame
B._dc_col = {
	glow1 = Color(GOLD.r, GOLD.g, GOLD.b, 50),
	glow2 = Color(GOLD.r, GOLD.g, GOLD.b, 30),
	glow3 = Color(GOLD.r, GOLD.g, GOLD.b, 10),
	gold_part = Color(GOLD.r, GOLD.g, GOLD.b, 130),
	dark_txt = Color(30, 22, 10, 255),
	tail_col = Color(165, 165, 175, 255),
	pin_col = Color(115, 210, 255, 255),
	corner_bg = Color(14, 12, 18, 215),
	corner_sub = Color(160, 160, 170, 255),
}

-- soft glow from fading outlines
function glow(x, y, w, h, color, radius)
	local gc = B._dc_col
	local is_gold = (color == GOLD)
	for i = 1, 3 do
		local d = i * 2
		local col = is_gold and (i == 1 and gc.glow1 or (i == 2 and gc.glow2 or gc.glow3))
			or Color(color.r, color.g, color.b, 70 - i * 20)
		Render.Rect(Vec2(x - d, y - d), Vec2(x + w + d, y + h + d), col, radius + d,
			Enum.DrawFlags.RoundCornersAll, 2)
	end
end

function frame_rect(x, y, w, h, color, r, thick)
	Render.Rect(Vec2(x, y), Vec2(x + w, y + h), color, r or 6, Enum.DrawFlags.RoundCornersAll, thick or 1)
end

-- {"63.0%", "win", color, note = "13 runs"} -> "63.0% win · 13 runs"
local TAG_H = 20

local function tag_tail(tag)
	if tag[2] and tag.note then return tag[2] .. " · " .. tag.note end
	return tag[2] or tag.note
end

local function tag_width(tag)
	local w = 16 + measure(12, tag[1]).x
	local tail = tag_tail(tag)
	if tail then w = w + 5 + measure(11, tail).x end
	return w
end

-- past max_w tags wrap upwards, since rows sit on a card's bottom edge
-- Precomputes line wrapping & text metrics once on `tags` so 144+ FPS OnDraw does 0 allocations per frame.
local function tag_row(x, y, tags, bg, right, max_w)
	local lines = tags._lines
	if not lines or tags._max_w ~= max_w then
		lines = {}
		local line, used = {}, 0
		for _, tag in ipairs(tags) do
			local vs = measure(12, tag[1])
			local tail = tag_tail(tag)
			local ts = tail and measure(11, tail) or nil
			local w = 16 + vs.x + (ts and (5 + ts.x) or 0)
			local col = tag[3] or GOLD
			local item = {
				t1 = tag[1], vs = vs, tail = tail, ts = ts, w = w,
				col = col, br = Color(col.r, col.g, col.b, 60),
			}
			if #line > 0 and max_w and used + w > max_w then
				line._total = used
				lines[#lines + 1], line, used = line, {}, 0
			end
			line[#line + 1] = item
			used = used + w + 4
		end
		if #line > 0 then
			line._total = used
			lines[#lines + 1] = line
		end
		tags._lines, tags._max_w = lines, max_w
	end
	local bg_col = (shop._draw_c and shop._draw_c.bg_235) or Color(bg.r, bg.g, bg.b, 235)
	local tail_col = B._dc_col.tail_col
	local nlines = #lines
	for i = 1, nlines do
		local row = lines[i]
		local ly = y - (nlines - i) * (TAG_H + 4)
		local lx = right and (x - (row._total or 0) + 4) or x
		for j = 1, #row do
			local it = row[j]
			local w = it.w
			fill(lx, ly, w, TAG_H, bg_col, 5)
			frame_rect(lx, ly, w, TAG_H, it.br, 5, 1)
			Render.Text(font, 12, it.t1, Vec2(lx + 8, ly + TAG_H / 2 - it.vs.y / 2), it.col)
			if it.tail then
				Render.Text(font, 11, it.tail, Vec2(lx + 13 + it.vs.x, ly + TAG_H / 2 - it.ts.y / 2), tail_col)
			end
			lx = lx + w + 4
		end
	end
end

-- a gold label sitting on the card's top edge, clear of the title
function ribbon(r, label, cached_s)
	local s = cached_s or measure(12, label)
	local w, h = s.x + 20, s.y + 8
	local x, y = r.x + r.w / 2 - w / 2, r.y - h + 3
	fill(x, y, w, h, GOLD, h / 2)
	Render.Text(font, 12, label, Vec2(x + 10, y + 4), B._dc_col.dark_txt)
end

-- replay numbers for the local hero
function stats_view()
	local hero = Heroes.GetLocal()
	return hero and STATS.view(NPC.GetUnitName(hero)) or nil
end

-- green is good, red is bad, white is about average
local SCALE = {
	Color(95, 215, 105, 255), Color(170, 225, 120, 255), Color(235, 235, 240, 255), Color(240, 170, 90, 255), Color(235, 95, 90, 255),
}

-- win rate against the hero's own average, in points
local function wr_color(wr, base)
	local d = (wr - (base or 0.5)) * 100
	if d >= 5 then return SCALE[1] end
	if d >= 2 then return SCALE[2] end
	if d > -2 then return SCALE[3] end
	if d > -5 then return SCALE[4] end
	return SCALE[5]
end

-- how often players take it when it's offered
local function pick_color(rate)
	if rate >= 0.4 then return SCALE[1] end
	if rate >= 0.2 then return SCALE[2] end
	if rate >= 0.1 then return SCALE[3] end
	if rate >= 0.05 then return SCALE[4] end
	return SCALE[5]
end

local function offer_tags(v, row, tags)
	if row and row.wr and row.bought >= 2 then
		tags[#tags + 1] = {STATS.pct(row.wr), S.win_word, wr_color(row.wr, v.data.wr), note = string.format(S.runs, row.bought)}
	end
	if row and row.take_rate and row.offered >= 5 then
		tags[#tags + 1] = {STATS.pct(row.take_rate), S.picked_word, pick_color(row.take_rate)}
	end
	return tags
end

-- the core item a card counts toward: itself, or a core item it's a part of
---@return table? step build path entry
---@return boolean? part true when the card is only a part
local function core_of(v, item)
	if not item then return nil end
	local direct = B.path_step(v, item)
	if direct then return direct, false end
	local parent, pshare, pdepth = B.core_part_of(item, v, shop.counts)
	if parent and (pdepth or 99) <= 2 then
		local step = B.path_step(v, parent) or {item = parent, share = pshare or 0.35}
		return step, true
	end
	return nil
end

local function item_tags(v, item, row)
	local tags = {}
	if not (v and item) then return tags end
	offer_tags(v, row or v.shop[item], tags)
	return tags
end

local function special_row(v, e)
	if not v then return nil end
	if e.aug then
		local name = STATS.match_augment(v, e.aug.ability, e.aug.lines or {})
		return name and v.scrolls[name]
	end
	return v.lto[e.item] or v.shop[e.item]
end

local function draw_card(offer, c, v)
	local r = offer.rect
	if not (r and r.w > 0) then return end
	local visual = offer.visual
	if not visual or visual.view ~= v or visual.aug_fit ~= offer.aug_fit then
		local core, part = core_of(v, offer.item)
		local label = core and (part and S.core_part .. " " .. upper(item_title(core.item))
			or string.format(S.core_share, math.floor(core.share * 100 + 0.5)))
		local tags = item_tags(v, offer.item)
		if offer.aug_fit == "great" then
			tags[#tags + 1] = {"+", S.aug_great, Color(120, 225, 120, 255)}
		elseif offer.aug_fit == "good" then
			tags[#tags + 1] = {"+", S.aug_good, GOLD}
		elseif offer.aug_fit == "curse" then
			tags[#tags + 1] = {"!", S.aug_curse, Color(235, 105, 100, 255)}
		elseif offer.aug_fit == "weak" and (offer.augments and #offer.augments > 0) then
			tags[#tags + 1] = {"·", S.aug_weak, Color(165, 165, 178, 255)}
		end
		visual = {view = v, aug_fit = offer.aug_fit, core = core, part = part, label = label,
			label_s = label and measure(12, label) or nil, tags = tags}
		offer.visual = visual
	end
	-- owned items get no frame (cache per shop.counts table reference instead of rescanning every render frame)
	local core, part = visual.core, visual.part
	if core then
		if visual.counts_ref ~= shop.counts then
			visual.counts_ref = shop.counts
			visual.owned_zero = (B.same_count(shop.counts, offer.item) == 0)
		end
		if visual.owned_zero then
			if part then
				frame_rect(r.x + 1, r.y + 1, r.w - 2, r.h - 2, B._dc_col.gold_part, 8, 1.5)
				ribbon(r, visual.label, visual.label_s)
			else
				glow(r.x, r.y, r.w, r.h, GOLD, 8)
				frame_rect(r.x + 1, r.y + 1, r.w - 2, r.h - 2, GOLD, 8, 2.5)
				ribbon(r, visual.label, visual.label_s)
			end
		end
	end
	local tags = visual.tags
	if #tags > 0 then tag_row(r.x + 12, r.y + r.h - 32, tags, c.bg, false, r.w - 24) end
	if offer.pinned and S.pinned_badge then
		local ps = B._pin_badge_s
		if not ps then ps = measure(10, S.pinned_badge); B._pin_badge_s = ps end
		local pw, ph = ps.x + 12, ps.y + 4
		local px, py = r.x + r.w - pw - 8, r.y + 8
		local pin_col = B._dc_col.pin_col
		fill(px, py, pw, ph, (shop._draw_c and shop._draw_c.bg_230) or Color(c.bg.r, c.bg.g, c.bg.b, 230), 4)
		frame_rect(px, py, pw, ph, pin_col, 4, 1)
		Render.Text(font, 10, S.pinned_badge, Vec2(px + 6, py + 2), pin_col)
	end
end

-- scroll and offer cards keep their price mid bottom edge, so numbers go in the corners
local function corner_cell(x, y, big, small, color, right, cached_w)
	local w = cached_w or (math.max(measure(12, big).x, measure(10, small).x) + 12)
	local cx = right and (x - w) or x
	fill(cx, y, w, 30, B._dc_col.corner_bg, 5)
	Render.Text(font, 12, big, Vec2(cx + 6, y + 2), color)
	Render.Text(font, 10, small, Vec2(cx + 6, y + 16), B._dc_col.corner_sub)
end

local function draw_special(e, c, v)
	local r = e.rect
	if not (r and r.w > 0) then return end
	local visual = e.visual
	if not visual or visual.view ~= v then
		local row = special_row(v, e)
		visual = {view = v, row = row}
		if row then
			if row.wr and row.bought >= 2 then
				visual.wr_pct = STATS.pct(row.wr)
				visual.wr_sub = S.win_word .. " · " .. string.format(S.runs, row.bought)
				visual.wr_col = wr_color(row.wr, v.data.wr)
				visual.wr_w = math.max(measure(12, visual.wr_pct).x, measure(10, visual.wr_sub).x) + 12
			end
			if row.take_rate and row.offered >= 5 then
				visual.pk_pct = STATS.pct(row.take_rate)
				visual.pk_col = pick_color(row.take_rate)
				visual.pk_w = math.max(measure(12, visual.pk_pct).x, measure(10, S.picked_word).x) + 12
			end
		end
		e.visual = visual
	end
	if not visual.row then return end
	local y = r.y + r.h - 36
	if visual.wr_pct then
		corner_cell(r.x + 8, y, visual.wr_pct, visual.wr_sub, visual.wr_col, false, visual.wr_w)
	end
	if visual.pk_pct then
		corner_cell(r.x + r.w - 8, y, visual.pk_pct, S.picked_word, visual.pk_col, true, visual.pk_w)
	end
end

--#region Build guide
local GUIDE_W, GUIDE_PAD = 300, 12

local function spell_icon(ability)
	return image("panorama/images/spellicons/" .. ability:gsub("_dc$", "") .. "_png.vtex_c")
end

-- section title: small caps, centred, a line on each side
local function guide_title(x, y, w, text, caption)
	local s = measure(12, text)
	local cs = caption and measure(11, " · " .. caption) or Vec2(0, 0)
	local total = s.x + cs.x
	local left = x + w / 2 - total / 2
	Render.Text(font, 12, text, Vec2(left, y), Color(205, 205, 215, 255))
	if caption then Render.Text(font, 11, " · " .. caption, Vec2(left + s.x, y + 1), Color(140, 140, 150, 255)) end
	local ly = y + s.y / 2
	Render.Line(Vec2(x, ly), Vec2(left - 8, ly), Color(255, 255, 255, 30), 1)
	Render.Line(Vec2(left + total + 8, ly), Vec2(x + w, ly), Color(255, 255, 255, 30), 1)
	return 22
end

-- item pictures in rows, a small number under each; owned ones fade with a green edge
local function guide_items(x, y, w, list, draw, clip_bottom)
	local iw, ih, gap, row_h = 44, 32, 5, 50
	local per = math.max(1, math.floor((w + gap) / (iw + gap)))
	for i, e in ipairs(list) do
		local col, row = (i - 1) % per, math.floor((i - 1) / per)
		local ix, iy = x + col * (iw + gap), y + row * row_h
		if draw and (not clip_bottom or iy < clip_bottom) then
			local owned = B.same_count(shop.counts,e.item) > 0
			-- souvenir pictures are square
			local dx, dw = e.square and (iw - ih) / 2 or 0, e.square and ih or iw
			local ico = e.icon
			if ico == nil then
				ico = item_icon(e.item) or false
				e.icon = ico
			end
			if ico then draw_image(ico, ix + dx, iy, dw, ih, owned and 110 or 255) end
			if owned then frame_rect(ix, iy, iw, ih, GOOD, 4, 1.5) end
			if e.note then
				local ns = e.ns
				if not ns then ns = measure(11, e.note); e.ns = ns end
				Render.Text(font, 11, e.note, Vec2(ix + iw / 2 - ns.x / 2, iy + ih + 2), e.color or Color(175, 175, 185, 255))
			end
		end
	end
	return math.ceil(#list / per) * row_h
end

local function guide_lists(v)
	local d = v.data
	local core = {}
	for _, step in pairs(v.path) do if not B.skip_souvenir(step.item) then core[#core + 1] = step end end
	table.sort(core, function(a, b) return a.round < b.round end)
	local core_items = {}
	for i = 1, math.min(#core, 12) do
		core_items[i] = {item = core[i].item, note = string.format("%d%%", math.floor(core[i].share * 100 + 0.5)), color = GOLD}
	end
	-- situational: other items held at the end, best win rate first, seen at least twice
	local extra = {}
	for _, it in ipairs(d.items or {}) do
		if not v.path[it.item] and it.n >= 2 and not it.item:find("^item_dark_carnival_") then extra[#extra + 1] = it end
	end
	table.sort(extra, function(a, b) return a.wr > b.wr end)
	local situational = {}
	for i = 1, math.min(#extra, 6) do
		local it = extra[i]
		situational[i] = {item = it.item, note = STATS.pct(it.wr), color = STATS.tone(it.wr, d.wr)}
	end
	local souvenirs = {}
	for _, sv in ipairs(d.souvenirs or {}) do
		if #souvenirs < 6 and sv.n >= 2 and not B.skip_souvenir(sv.souvenir) then
			souvenirs[#souvenirs + 1] = {item = "item_dark_carnival_relic_" .. sv.souvenir, note = STATS.pct(sv.wr), color = STATS.tone(sv.wr, d.wr),
				square = true}
		end
	end
	local augments = {}
	for _, a in ipairs(d.augments or {}) do
		if #augments < 4 and a.ability and a.n >= 2 then augments[#augments + 1] = a end
	end
	return core_items, situational, souvenirs, augments
end

-- the winners' first 20 points on abilities that are on the bar
local function guide_skills(hero, v)
	local steps, seen, spent = {}, {}, 0
	for _, name in ipairs(v.data.skill_order or {}) do
		local base = name:gsub("_dc$", "")
		local ability = STATS.bar[base] and NPC.GetAbility(hero, name)
		if ability and #steps < 20 then
			steps[#steps + 1] = name
			if not seen[name] then
				seen[name] = true
				spent = spent + Ability.GetLevel(ability)
			end
		end
	end
	return steps, spent
end

scope.guide_cache = {at = 0}

function B._guide_layout(g, fr, x, inner, draw, clip_bottom)
	local core, situational, souvenirs, aug_rows, steps, spent = g.core, g.situational, g.souvenirs, g.aug_rows or {}, g.steps, g.spent
	local y = fr.y + GUIDE_PAD
	local ix = x + GUIDE_PAD
	if draw and y < clip_bottom then
		Render.Text(font, 15, S.guide, Vec2(ix, y), GOLD)
		Render.Text(font, 11, g.sub, Vec2(ix, y + 20), Color(165, 165, 175, 255))
	end
	y = y + 42
	if #core > 0 then
		if draw and y < clip_bottom then guide_title(ix, y, inner, S.core_items, S.of_winners) end
		y = y + 22
		y = y + guide_items(ix, y, inner, core, draw, clip_bottom) + 4
	end
	if #situational > 0 then
		if draw and y < clip_bottom then guide_title(ix, y, inner, S.situational, S.wr_caption) end
		y = y + 22
		y = y + guide_items(ix, y, inner, situational, draw, clip_bottom) + 4
	end
	if #aug_rows > 0 then
		if draw and y < clip_bottom then guide_title(ix, y, inner, S.augments_title) end
		y = y + 22
		for _, a in ipairs(aug_rows) do
			if draw and y < clip_bottom then
				if a.icon then draw_image(a.icon, ix, y, 26, 26) end
				Render.Text(font, 12, a.label, Vec2(ix + 34, y + 1), Color(225, 225, 230, 255))
				Render.Text(font, 11, a.wr_text, Vec2(ix + 34, y + 15), a.wr_col)
				if a.host_icon then draw_image(a.host_icon, ix + inner - 36, y + 1, 36, 26) end
			end
			y = y + 32
		end
		y = y + 4
	end
	if #souvenirs > 0 then
		if draw and y < clip_bottom then guide_title(ix, y, inner, S.souvenirs_title, S.wr_caption) end
		y = y + 22
		y = y + guide_items(ix, y, inner, souvenirs, draw, clip_bottom) + 4
	end
	if #steps > 0 then
		if draw and y < clip_bottom then guide_title(ix, y, inner, S.skills_title) end
		y = y + 22
		local size, gap = 24, 3
		local per = math.min(10, math.floor((inner + gap) / (size + gap)))
		local sicons, snums, sns = g.step_icons, g.step_nums, g.step_ns
		local num_col = Color(150, 150, 160, 255)
		for i = 1, #steps do
			local col, row = (i - 1) % per, math.floor((i - 1) / per)
			local sx, sy = ix + col * (size + gap), y + row * (size + 16)
			if draw and sy < clip_bottom then
				local done = i <= spent
				local sico = sicons and sicons[i]
				if sico then draw_image(sico, sx, sy, size, size, done and 90 or 255) end
				if i == spent + 1 then frame_rect(sx - 1, sy - 1, size + 2, size + 2, GOLD, 4, 2) end
				local ns = sns[i]
				Render.Text(font, 10, snums[i], Vec2(sx + size / 2 - ns.x / 2, sy + size + 1), num_col)
			end
		end
		y = y + math.ceil(#steps / per) * (size + 16)
	end
	return y + GUIDE_PAD - fr.y
end

local function draw_guide(fr, c, v)
	local hero = Heroes.GetLocal()
	if not (v and hero) then return end
	local screen = Render.ScreenSize()
	local x = fr.x + fr.w + 14
	local w = math.min(GUIDE_W, screen.x - x - 10)
	if w < 220 then return end
	local inner = w - GUIDE_PAD * 2
	local now = os.clock()
	local g = scope.guide_cache
	if now >= g.at or g.v ~= v or g.x ~= x or g.inner ~= inner then
		g = {at = now + 2.0, v = v, x = x, inner = inner}
		g.core, g.situational, g.souvenirs, g.augments = guide_lists(v)
		g.steps, g.spent = guide_skills(hero, v)
		local diff = v.key == "all" and S.all_diff or STATS.difficulty_name(v.key, S == TEXT.ru)
		g.sub = string.format("%s · %s %s · " .. S.games_n, diff, STATS.pct(v.data.wr), S.win_word, v.data.games)
		g.aug_rows = {}
		for _, a in ipairs(g.augments) do
			local host = a.hosts and a.hosts[1]
			local text_w = inner - 34 - (host and 40 or 0)
			local label = a.label or a.augment
			while #label > 1 and measure(12, label).x > text_w do label = label:sub(1, -2) end
			g.aug_rows[#g.aug_rows + 1] = {
				ability = a.ability, host = host, label = label,
				icon = spell_icon(a.ability) or false,
				host_icon = host and (item_icon(host) or false) or false,
				wr_text = STATS.pct(a.wr) .. " " .. S.win_word,
				wr_col = STATS.tone(a.wr, v.data.wr),
			}
		end
		g.step_icons, g.step_nums, g.step_ns = {}, {}, {}
		for i, name in ipairs(g.steps) do
			g.step_icons[i] = spell_icon(name) or false
			local n = tostring(i)
			g.step_nums[i] = n
			g.step_ns[i] = measure(10, n)
		end
		scope.guide_cache = g
	end

	-- stop above the stash, which sits under the shop's right edge
	if not g.h then g.h = math.min(B._guide_layout(g, fr, x, inner, false), fr.h - 70) end
	local h = g.h
	if h <= 0 then return end
	fill(x, fr.y, w, h, Color(18, 16, 24, 242), 10)
	frame_rect(x, fr.y, w, h, Color(255, 255, 255, 22), 10, 1)
	Render.PushClip(Vec2(x, fr.y), Vec2(x + w, fr.y + h), true)
	B._guide_layout(g, fr, x, inner, true, fr.y + h)
	Render.PopClip()
end
--#endregion

--#region Sockets
-- the socket grid only fills while it is open
local GEAR_RARITY = {Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Mythical = 4, Legendary = 5, Ancient = 6, Divine = 7, Immortal = 8, Eldritch = -3}
sockets = {next = 0, view = nil}

-- a closed grid only fades and keeps its cells, classes and bounds; ShowGrid + IsVisible are both checked
function grid_open()
	local grid = find("InventoryAugmentGrid")
	if not grid then return false end
	local ok_val, val = pcall(grid.IsValid, grid)
	if not (ok_val and val) then return false end
	local ok_v, vis = pcall(grid.IsVisible, grid)
	local ok_s, shown = pcall(grid.HasClass, grid, "ShowGrid")
	return ok_v and vis and ok_s and shown
end

function B.socket_icon(src)
	if type(src)~="string" then return end
	local path=src:lower():gsub("\\","/"):gsub("[?#].*","")
	if path:find("/",1,true) and not path:find("spellicons/",1,true) then return end
	local name=path:match("([^/]+)$")
	if name then
		return name:gsub("%.vtex_c$",""):gsub("%.vtex$",""):gsub("%.png$",""):gsub("_png$",""):match("^([%w_]+)$")
	end
end

---@param force boolean? read it even though we can't tell it's open (right after a scroll buy, it is)
function read_grid(force)
	local grid = find("InventoryAugmentGrid")
	if not grid or not (force or grid_open()) then return nil end
	local rows = grid:FindChildTraverse("InventoryGrid")
	if not rows or rows:GetChildCount() == 0 then return nil end
	local cells, slot = {}, 0
	for r = 0, rows:GetChildCount() - 1 do
		local row = rows:GetChild(r)
		local flat = row and row:HasClass("InventoryCell")
		for c = 0, flat and 0 or (row and row:GetChildCount() - 1 or -1) do
			local cell = flat and row or row:GetChild(c)
			if cell then
				local entry = {slot = slot, rect = bounds(cell), sockets = {}}
				local holder = cell:FindChildTraverse("CellSockets")
				for s = 0, holder and holder:GetChildCount() - 1 or -1 do
					local gear = holder:GetChild(s)
					if gear and gear:IsVisible() then
						local sock = {index = s, rect = bounds(gear), empty = gear:HasClass("EmptySocket"), panel = gear}
						each_child(gear, function(p)
							if p:GetID() == "AugmentGear" then
								for name, level in pairs(GEAR_RARITY) do
									if p:HasClass(name) then sock.rarity = level end
								end
							elseif not sock.empty and p:IsVisible() then
								if p:GetID()=="AugmentAbilityImage" then sock.ability=B.socket_icon(image_src(p))
								elseif p:GetID()=="AugmentSecondAbilityImage" then sock.second=B.socket_icon(image_src(p)) end
							end
						end)
						sock.ability=sock.ability or sock.second
						entry.sockets[#entry.sockets + 1] = sock
					end
				end
				cells[#cells + 1] = entry
				slot = slot + 1
			end
		end
	end
	local title = grid:FindChildTraverse("TitleAugmentDetails")
	---@type {ability?: string, lines: string[], rarity?: number, icon?: string}?
	local placing = title and title:IsVisible() and read_augment(title) or nil
	return {cells = cells, placing = placing, rect = bounds(grid)}
end
B.read_grid = read_grid

-- Smart Augment Grid solver (understands +1 Charge, Active Bonus, Stat Bonus, Adjacent/Universal Amplifiers & Eldritch curses)
function socket_advice(view, prof, retry_hud)
	local hero = Heroes.GetLocal()
	if not (hero and view and view.cells and view.placing) or B.block_auto_card(view.placing) then return nil end
	local v = B.stats_view()
	local state = inventory_state(prof, v)
	local aug_lib = B.AUG or use("assets.dc_augments")
	B.AUG = aug_lib
	local by_item, _, sock_counts = aug_lib.read_affix_manager(B.game_mode())
	return aug_lib.best_socket(view, view.placing, nil, hero, {
		affix_by_item = by_item,
		sock_counts = sock_counts,
		keep_score = B.keep_score, augment_relic=B.augment_relic,
		eval_worth = augment_worth,
		item_data = ITEM_DATA,
		prof = prof,
		v = v,
		state = state,
		bad_slots = retry_hud and {} or B.bad_sock_slots,
	})
end

function update_sockets()
	local now = os.clock()
	if now < sockets.next then return end
	sockets.next = now + 0.25
	local view = read_grid()
	if view then
		local sv = B.stats_view()
		view.advice = socket_advice(view, hero_profile(sv))
		-- Precompute usual host highlight here (4 Hz) instead of sorting augments 144x/sec in OnDraw!
		if view.placing and sv then
			local usual = STATS.augments_for(sv, view.placing.ability or "")[1]
			local host = usual and usual.hosts and usual.hosts[1]
			local hero = host and Heroes.GetLocal()
			if hero then
				for _, cell in ipairs(view.cells) do
					local item = cell.slot <= 5 and NPC.GetItemByIndex(hero, cell.slot)
					if cell.rect and item and Ability.GetName(item) == host then
						local empty_r = nil
						for _, sock in ipairs(cell.sockets) do
							if sock.empty and sock.rect then empty_r = sock.rect; break end
						end
						view.usual = {rect = cell.rect, empty_r = empty_r, label = S.usually_on .. " · W " .. STATS.pct(usual.wr)}
						break
					end
				end
			end
		end
	end
	sockets.view = view
	sockets._open_t = now + 0.08
end

local function pill(x, y, text, color, bg)
	local s = measure(12, text)
	local w, h = s.x + 14, s.y + 6
	fill(x - w / 2, y, w, h, Color(bg.r, bg.g, bg.b, 245), h / 2)
	frame_rect(x - w / 2, y, w, h, color, h / 2, 1.5)
	Render.Text(font, 12, text, Vec2(x - s.x / 2, y + 3), color)
end

function draw_sockets()
	local view = sockets.view
	if not view then return end
	local tc = os.clock()
	if tc >= (sockets._open_t or 0) then
		sockets._open_t = tc + 0.08
		if not grid_open() then sockets.view = nil; return end
	end
	if not sockets._style or tc >= (sockets._style_t or 0) then
		sockets._style = {accent = Menu.Style("primary"), bg = Menu.Style("additional_background")}
		sockets._style_t = tc + 0.50
	end
	local c = sockets._style
	-- augments in backpack items do nothing until the item is equipped
	for _, cell in ipairs(view.cells) do
		local r = cell.rect
		if cell.inactive and r then pill(r.x + r.w / 2, r.y + r.h - 22, S.sock_inactive, BAD, c.bg) end
	end
	local us = view.usual
	if us and us.rect then
		local r = us.rect
		glow(r.x, r.y, r.w, r.h, GOLD, 8)
		Render.Rect(Vec2(r.x - 3, r.y - 3), Vec2(r.x + r.w + 3, r.y + r.h + 3), GOLD, 8, Enum.DrawFlags.RoundCornersAll, 2)
		local sr = us.empty_r
		if sr then

			Render.Circle(Vec2(sr.x + sr.w / 2, sr.y + sr.h / 2), sr.w / 2 + 3, GOOD, 2.5)
		end
		pill(r.x + r.w / 2, r.y - 26, us.label, GOLD, c.bg)
		return
	end
	local advice = view.advice
	if not advice then return end
	if advice.kind == "keep" then
		local r = view.rect
		if r then pill(r.x + r.w / 2, r.y + r.h + 8, S.sock_keep, GOLD, c.bg) end
		return
	end
	local sock = advice.target.sock
	local r = sock.rect
	if not r then return end
	local color = advice.kind == "place" and GOOD or advice.kind == "swap" and GOLD or c.accent
	local cx, cy = r.x + r.w / 2, r.y + r.h / 2
	Render.Shadow(Vec2(r.x, r.y), Vec2(r.x + r.w, r.y + r.h), Color(color.r, color.g, color.b, 220), 18, r.w / 2,
		Enum.DrawFlags.ShadowCutOutShapeBackground)
	Render.Circle(Vec2(cx, cy), r.w / 2 + 3, color, 2.5)
	local label = advice.kind == "place" and S.sock_place or advice.kind == "swap" and S.sock_swap or S.sock_park
	pill(cx, r.y - 26, label, color, c.bg)
end
--#endregion

function draw_shop()
	if not B.shop_panel_visible() then return end
	local profile_started = shop.profile_start()
	local tc = os.clock()
	local dc = shop._draw_c
	if not dc or tc >= dc.at then
		local frame = find("ShopFrame", true)
		local bg = Menu.Style("additional_background")
		dc = {
			at = tc + 0.25,
			c = {accent = Menu.Style("primary"), bg = bg, shadow = Menu.Style("shadow")},
			bg_235 = Color(bg.r, bg.g, bg.b, 235),
			bg_230 = Color(bg.r, bg.g, bg.b, 230),
			v = stats_view(),
			fr = frame and bounds(frame) or nil,
			show_guide = (ui.custom_guide and ui.custom_guide:Get()) == true,
		}
		shop._draw_c = dc
	end
	local c, v = dc.c, dc.v
	for _, offer in ipairs(shop.offers) do draw_card(offer, c, v) end
	for _, e in ipairs(shop.specials.scrolls or {}) do draw_special(e, c, v) end
	for _, e in ipairs(shop.specials.offers or {}) do draw_special(e, c, v) end
	if dc.fr and dc.show_guide then draw_guide(dc.fr, c, v) end
	shop.profile_finish("draw", profile_started)
end
end
--#endregion

scope.stats_view = stats_view
scope.fill = fill
scope.GOLD = GOLD
scope.glow = glow
scope.frame_rect = frame_rect
scope.shop_open = shop_open
scope.read_grid = read_grid
scope.grid_open = grid_open
scope.sockets = sockets
scope.socket_advice = socket_advice
scope.read_shop = read_shop
scope.update_sockets = update_sockets
scope.draw_sockets = draw_sockets
scope.draw_shop = draw_shop
end
