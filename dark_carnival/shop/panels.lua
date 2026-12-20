return function(scope)
local B, use, ITEM_BY_TITLE, RARITY = scope.B, scope.use, scope.ITEM_BY_TITLE, scope.RARITY
local hero_key, plan, strip_dc, ITEM_DATA = scope.hero_key, scope.plan, scope.strip_dc, scope.ITEM_DATA
local optional = scope.optional

--#region Panels
scope.cached = {}
function B.clear_panel_cache()
	scope.cached = {}
	B._find_next = nil
	B._life_probe_key, B._life_probe_val = nil, nil
	B._craft_scan_sig, B._synth_craft_sig, B._synth_craft_list = nil, nil, nil
	B._emp_sock_sig, B._emp_sock_val = nil, nil
end
-- Optional framework lookup for a stale hidden copy after a HUD rebuild.
-- Accept only an exact match in the active custom HUD, never a menu lookalike.
local function recover_custom(hud,id)
	local api=type(XHelpers)=="table" and XHelpers.XPanorama
	if type(api)~="table" or type(api.GetPanelsByPath)~="function" then return end
	local path="DotaHud/CustomUIRoot"..(id=="CustomUIRoot" and "" or "/"..id)
	local candidates=api:GetPanelsByPath(path,false)
	if type(candidates)~="table" then return end
	for _,p in pairs(candidates) do
		if B._pvalid(p) and B._pvis(p) and p:GetID()==id then
			local node,custom=p,false
			for i=1,18 do
				if node==hud then
					if custom then return p end
					break
				end
				if not node or not B._pvalid(node) or not B._pvis(node) then break end
				if node:GetID()=="CustomUIRoot" then custom=true end
				node=node:GetParent()
			end
		end
	end
end

local function find(id, prefer_custom)
	local panel = scope.cached[id]
	local t_now = os.clock()
	B._find_next = B._find_next or {}
	if panel then
		local ok_v, valid = pcall(B._pvalid, panel)
		if ok_v and valid then
			if not prefer_custom then return panel end
			local ok_vis, vis = pcall(B._pvis, panel)
			-- Panorama can keep stale hidden panels alive with IsValid()==true after reloads/respawns:
			-- re-resolve if a cached CustomUI/shop panel is hidden (throttled so combat never hammers DOM).
			if (ok_vis and vis) or t_now < (B._find_next[id] or 0) then return panel end
		else
			scope.cached[id] = nil
			panel = nil
		end
	elseif t_now < (B._find_next[id] or 0) then
		return nil
	end
	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not hud then
		B._find_next[id] = t_now + 1.0
		return nil
	end
	local found
	if prefer_custom then
		local ok_cr, croot = pcall(B._pfind, hud, "CustomUIRoot")
		if ok_cr and croot then
			local ok_cf, cf = pcall(B._pfind, croot, id)
			if ok_cf and cf then found = cf end
		end
	end
	if not found then
		local ok_f, hf = pcall(B._pfind, hud, id)
		if ok_f and hf then found = hf end
	end
	if prefer_custom and type(XHelpers)=="table" then
		local ok,visible
		if found then ok,visible=pcall(B._pvis,found) end
		if not (ok and visible) then
			local recovered,p=pcall(recover_custom,hud,id)
			if recovered and p then found=p end
		end
	end
	-- Back off missing panels aggressively (1.5s) so absent HUD nodes never hammer DotaHud:FindChildTraverse 4x/sec!
	local retry = found and 0.40 or ((B._shop_vis_v and (id == "ShopFrame" or id == "BasicItemsContainer")) and 0.45 or 1.50)
	B._find_next[id] = t_now + retry
	scope.cached[id] = found or panel
	return scope.cached[id]
end

local function each_child(panel, fn, depth, max_depth)
	if not panel then return end
	depth = depth or 0
	max_depth = max_depth or 14
	if depth > max_depth then return end
	local ok_v, valid = pcall(B._pvalid, panel)
	if not (ok_v and valid) then return end
	local ok_n, count = pcall(B._pchild_cnt, panel)
	if not (ok_n and type(count) == "number") then return end
	for i = 0, count - 1 do
		local ok_c, child = pcall(B._pchild_at, panel, i)
		if ok_c and child then
			local ok_f, res = pcall(fn, child)
			if ok_f and res ~= false and depth < max_depth then each_child(child, fn, depth + 1, max_depth) end
		end
	end
end

local function text_of(panel)
	if not panel then return nil end
	local ok_t, txt = pcall(B._ptext, panel)
	return ok_t and txt or nil
end

local function bounds(panel)
	if not panel then return nil end
	local ok_b, b = pcall(B._pbounds, panel)
	if not (ok_b and b) then return nil end
	return b
end

local function item_from_src(src)
	if not src then return nil end
	local name = src:match("items/dark_carnival_game_mode/([%w_]+)%.png") or src:match("items/([%w_]+)%.png")
	return name and ("item_" .. name) or nil
end

-- GetImageSrc logs an engine error on anything but plain Image panels (item pictures are DOTAItemImage)
local function image_src(panel)
	if not panel then return nil end
	local ok_t, pt = pcall(panel.GetPanelType, panel)
	if ok_t and pt == "Image" then
		local ok_s, src = pcall(panel.GetImageSrc, panel)
		return ok_s and src or nil
	end
end

local augments=use("assets.dc_augments")
local upper=augments.upper

local ITEM_IDS = use("assets.dc_item_ids")

local function item_by_title(text)
	if not text or text == "" then return nil end
	return ITEM_BY_TITLE[text] or ITEM_BY_TITLE[upper(text)]
end

local function number_of(text)
	if not text then return nil end
	local digits = text:gsub("[^%d]", "")
	return tonumber(digits)
end

local function is_number(text)
	if not text then return false end
	-- Strip NBSP (U+00A0), narrow NBSP (U+202F), and Unicode spaces (U+2000..U+200B) used by RU/ICU locale
	local clean = text:gsub("\194\160", " "):gsub("\226\128\175", " "):gsub("\226\128[\128-\139]", " ")
	return clean:find("%d") ~= nil and clean:match("^%s*[%d%., ]+%s*$") ~= nil
end

local function gold()
	-- Fast path: reuse last confirmed visible Currency panel (1 C++ call instead of 5-10 FindChildTraverse walks!)
	local gp = B._gold_panel
	if gp then
		local ok_v, valid = pcall(B._pvalid, gp)
		if ok_v and valid then
			local ok_vis, vis = pcall(B._pvis, gp)
			if ok_vis and vis then
				local gt = text_of(gp)
				if gt and gt:match("%d") then
					local gn = number_of(gt)
					if gn and gn >= 0 then
						B.last_gold_src = "cached_gold"
						return gn
					end
				end
			end
		end
		B._gold_panel = nil
	end
	local best_pos, best_panel, saw_zero, zero_panel, src_tag = nil, nil, false, nil, "none"
	local function scan_panel(panel, tag)
		if not panel then return end
		local ok_vis, pvis = pcall(B._pvis, panel)
		if not (ok_vis and pvis) then return end
		local own_t = text_of(panel)
		if own_t and own_t:match("%d") then
			local n = number_of(own_t)
			if n then
				if n > 0 and (best_pos == nil or n > best_pos) then
					best_pos, best_panel, src_tag = n, panel, tag
				elseif n == 0 then
					saw_zero, zero_panel = true, zero_panel or panel
				end
			end
		end
		each_child(panel, function(p)
			if not p:IsVisible() then return false end
			local t = text_of(p)
			if t and t:match("%d") then
				local n = number_of(t)
				if n then
					if n > 0 and (best_pos == nil or n > best_pos) then
						best_pos, best_panel, src_tag = n, p, tag
					elseif n == 0 then
						saw_zero, zero_panel = true, zero_panel or p
					end
				end
			end
		end)
	end
	local ids = {"Currency", "ShopCurrency", "GoldLabel", "CurrencyLabel", "PlayerGold"}
	-- 1) Prefer ShopFrame & CustomUIRoot; break immediately once found (never hammer 5x FindChildTraverse!)
	local frame = find("ShopFrame", true)
	if frame then
		for _, pid in ipairs(ids) do
			local ok_f, sp = pcall(B._pfind, frame, pid)
			if ok_f and sp then
				scan_panel(sp, "shop:" .. pid)
				if best_pos or saw_zero then break end
			end
		end
	end
	if not best_pos and not saw_zero then
		for _, pid in ipairs(ids) do
			local cp = find(pid, true)
			if cp then
				scan_panel(cp, "ui:" .. pid)
				if best_pos or saw_zero then break end
			end
		end
	end
	-- 2) If still 0/nil (and not confirmed visible 0), search visible ShopFrame header labels (throttled 0.8s)
	local t_g = os.clock()
	if not best_pos and not saw_zero and frame and t_g >= (B._gold_hdr_next or 0) then
		B._gold_hdr_next = t_g + 0.80
		local skip_sub = {
			BasicItemsContainer = true, EnchantmentScrollsContainer = true,
			LimitedTimeOffersContainer = true, LifeItem = true, RerollItem = true,
		}
		each_child(frame, function(p)
			if not p:IsVisible() then return false end
			local ok_id, pid = pcall(B._pid, p)
			if ok_id and pid then
				if skip_sub[pid] then return false end
				local lp = pid:lower()
				if lp:find("currency", 1, true) or lp == "gold" or lp:find("goldlabel", 1, true)
					or lp:find("goldamount", 1, true) or lp:find("playergold", 1, true) then
					local t = text_of(p)
					if t and t:match("%d") and is_number(t) then
						local n = number_of(t)
						if n and n > 0 and (best_pos == nil or n > best_pos) then
							best_pos, best_panel, src_tag = n, p, "hdr:" .. pid
						end
					end
				end
			end
		end)
	end
	-- 3) Last-resort Dota engine Player API (guarded with pcall)
	if not best_pos and not saw_zero and Players and Players.GetLocal and Player and Player.GetTotalGold then
		local ok_g, pg = pcall(function()
			local lp = Players.GetLocal()
			return lp and Player.GetTotalGold(lp) or nil
		end)
		if ok_g and type(pg) == "number" and pg > 0 then
			best_pos, src_tag = math.floor(pg), "player_api"
		end
	end
	if best_panel then B._gold_panel = best_panel
	elseif zero_panel then B._gold_panel = zero_panel end
	if not best_pos then
		B.last_gold_src = saw_zero and "zero_vis" or src_tag
		return 0
	end
	B.last_gold_src = src_tag
	return best_pos
end

---@return table? augment {ability, title, rarity, lines}
local function read_augment(details)
	local aug = {lines = {}}
	local ok_cl, det_eld = pcall(function()
		return details:HasClass("Eldritch") or details:HasClass("IsEldritch") or details:HasClass("Cursed") or details:HasClass("IsCurse") or details:HasClass("Negative")
	end)
	if ok_cl and det_eld then aug.rarity = -3 end
	each_child(details, function(q)
		if not q:IsVisible() then return false end
		local id = q:GetID() or ""
		if id:find("^AugmentDetailsEldritch") or id:find("^AugmentDetailsCurse") or augments.curse_id(id) then
			-- eldritch / negative stage-3 augments list their penalties in their own block
			aug.rarity = -3
			each_child(q, function(r)
				if not r:IsVisible() then return false end
				local t = text_of(r)
				if t and t ~= "" then aug.lines[#aug.lines + 1] = t end
			end)
			return false
		end
		if q:HasClass("Eldritch") or q:HasClass("IsEldritch") or q:HasClass("Cursed") or q:HasClass("AffixEldritch") then
			aug.rarity = -3
		end
		local parent = q:GetParent()
		if parent and parent:GetID() == "AugmentDetailsSocket" and id ~= "" then aug.ability = id end
		if id == "AugmentAbilityImage" and not aug.icon then aug.icon = image_src(q) end
		if id == "AugmentDetailsRarityLabel" then
			local word = q:GetText() or ""
			local trimmed = word:match("^[ \r\n\t]*(.-)[ \r\n\t]*$") or word
			local rval = RARITY[trimmed] or RARITY[upper(trimmed)]
			if not rval then
				local uw = upper(trimmed)
				if uw:find("ELDRITCH", 1, true) or uw:find("CURS", 1, true)
					or trimmed:find("Жутк", 1, true) or trimmed:find("ЖУТК", 1, true)
					or trimmed:find("Проклят", 1, true) or trimmed:find("ПРОКЛЯТ", 1, true)
					or trimmed:find("Потусторон", 1, true) or trimmed:find("ПОТУСТОРОН", 1, true) then
					rval = -3
				elseif uw:find("IMMORTAL", 1, true) or trimmed:find("Бессмерт", 1, true) or trimmed:find("БЕССМЕРТ", 1, true) then
					rval = 8
				elseif uw:find("DIVINE", 1, true) or trimmed:find("Божеств", 1, true) or trimmed:find("БОЖЕСТВ", 1, true) then
					rval = 7
				elseif uw:find("ANCIENT", 1, true) or trimmed:find("Древн", 1, true) or trimmed:find("ДРЕВН", 1, true) then
					rval = 6
				elseif uw:find("LEGEND", 1, true) or trimmed:find("Легенд", 1, true) or trimmed:find("ЛЕГЕНД", 1, true) then
					rval = 5
				elseif uw:find("EPIC", 1, true) or uw:find("MYTH", 1, true)
					or trimmed:find("Эпичес", 1, true) or trimmed:find("ЭПИЧЕС", 1, true)
					or trimmed:find("Мифичес", 1, true) or trimmed:find("МИФИЧЕС", 1, true) then
					rval = 4
				elseif uw:find("RARE", 1, true) or trimmed:find("Редк", 1, true) or trimmed:find("РЕДК", 1, true) then
					rval = 3
				elseif uw:find("UNCOMMON", 1, true) or trimmed:find("Необыч", 1, true) or trimmed:find("НЕОБЫЧ", 1, true) then
					rval = 2
				end
			end
			if rval and rval < 0 then
				aug.rarity = rval
			else
				aug.rarity = aug.rarity or rval or 1
			end
		elseif q:HasClass("AffixName") then
			aug.title = q:GetText()
		elseif q:HasClass("AffixBodyLine") then
			aug.lines[#aug.lines + 1] = q:GetText() or ""
		end
	end)
	-- Catch Stage 3+ negative curse augments whose rarity label didn't carry the Eldritch word
	if (aug.rarity or 1) > 0 and #aug.lines > 0 then
		local neg_lines, pos_lines = 0, 0
		for _, ln in ipairs(aug.lines) do
			ln=ln:gsub("<[^>]+>"," "):gsub("−","-"):gsub("–","-"):gsub("—","-"):gsub(" "," ")
			local ul = upper(ln)
			local is_cd = ul:find("COOLDOWN", 1, true) or ul:find("ПЕРЕЗАР", 1, true)
				or ul:find("MANA COST", 1, true) or ul:find("РАСХОД МАН", 1, true)
				or ul:find("INTERVAL", 1, true) or ul:find("ИНТЕРВАЛ", 1, true)
				or ul:find("DELAY", 1, true) or ul:find("ЗАДЕРЖ", 1, true)
			local is_dmg_taken = ul:find("DAMAGE TAKEN", 1, true) or ul:find("INCOMING DAMAGE", 1, true)
				or ul:find("ПОЛУЧАЕМ", 1, true) or ul:find("SHOP COST", 1, true) or ul:find("GOLD COST", 1, true)
				or ul:find("СТОИМОСТ", 1, true)
			if ul:find("REDUCTION",1,true) or ul:find("СОКРАЩЕН",1,true) or ul:find("УМЕНЬШЕН",1,true) then
				is_cd,is_dmg_taken=false,false
			end
			if ln:find("^%s*%-%s*%d") or ln:find("[%s:]%-%s*%d") then
				if is_cd or is_dmg_taken then pos_lines = pos_lines + 1 else neg_lines = neg_lines + 1 end
			elseif ln:find("^%s*%+%s*%d") or ln:find("[%s:]%+%s*%d") then
				if is_dmg_taken or is_cd then
					neg_lines = neg_lines + 1
				else
					pos_lines = pos_lines + 1
				end
			end
		end
		if neg_lines > 0 and pos_lines == 0 then
			aug.rarity = -3
		end
	end
	if not aug.ability and aug.icon then
		local stem = aug.icon:match("([^/\\]+)_png") or aug.icon:match("([^/\\]+)%.png")
		-- Item Extra Charge and Item Active Ability share one texture.
		-- Use the translated name to disambiguate their entity IDs.
		if stem and stem:find("item_active_bonus",1,true) and augments.classify(aug)=="extra_charge" then
			aug.ability="item_extra_charge"
		elseif stem and stem ~= "" then aug.ability = stem end
	end
	if not aug.ability and aug.title and aug.title ~= "" then
		local up_t = upper(aug.title)
		if up_t:find("BASE STATS", 1, true) or up_t:find("БАЗОВЫЕ ХАРАКТЕР", 1, true) or up_t:find("ХАРАКТЕРИСТИКИ ПРЕДМЕТА", 1, true) then
			aug.ability = "item_stat_bonus"
		elseif up_t:find("EXTRA CHARGE", 1, true) or up_t:find("ДОП. ЗАРЯД", 1, true) or up_t:find("ЗАРЯД", 1, true) then
			aug.ability = "item_extra_charge"
		elseif up_t:find("ACTIVE", 1, true) or up_t:find("АКТИВН", 1, true) then
			aug.ability = "item_active_bonus"
		else
			-- Match title words against current hero's ability stems (handles localized & iconless item augments)
			local key = hero_key()
			local norm = up_t:gsub("[^%w%s]", " "):gsub("%s+", "_")
			for _, ab in ipairs(plan().abilities or {}) do
				if norm:find(ab:upper(), 1, true) then
					aug.ability = key .. "_" .. ab
					break
				end
			end
			if not aug.ability then
				local hero = Heroes.GetLocal()
				if hero then
					for i = 0, 15 do
						local a = NPC.GetAbilityByIndex(hero, i)
						if a then
							local an = strip_dc(Ability.GetName(a) or "")
							if an:sub(1, #key + 1) == key .. "_" then
								local suffix = an:sub(#key + 2):upper()
								if #suffix >= 4 and norm:find(suffix, 1, true) then
									aug.ability = an
									break
								end
							end
						end
					end
				end
			end
		end
	end
	if aug.ability or (aug.rarity or 1) < 0 or (aug.title and aug.title ~= "") or #aug.lines > 0 then
		return aug
	end
end

-- Keep the physical switch state separate from B.sync_pin's predicted
-- state during a delayed confirmation. A user can still toggle it mid-scan.
function B.pin_snapshot(card,pin)
	return card:HasClass("Pinned") or card:HasClass("IsPinned") or card:HasClass("Locked")
		or (pin~=nil and (pin:HasClass("Selected") or pin:HasClass("Checked") or pin:HasClass("Active")
			or pin:HasClass("Pinned") or pin:HasClass("IsPinned") or pin:HasClass("Locked")))
end

-- Hidden copies of "OWNED", rarity and old prices sit in every card, so only visible panels count.
---@return table offer {item, price, discount, augments, parts = {{item, price, old, owned, recipe}}, rect}
local function read_offer(card, need_plan)
	local offer = {augments = {}, parts = {}, discount = 0, pinned = false, rect = bounds(card)}
	local after_total = false
	local rows
	local card_ok, card_pin = pcall(function()
		return card:HasClass("Pinned") or card:HasClass("IsPinned") or card:HasClass("Locked") or card:HasClass("IsLocked")
			or card:HasClass("is_locked") or card:HasClass("ItemLocked") or card:HasClass("CardLocked") or card:HasClass("ShopItemLocked")
			or card:HasClass("ShopItemPinned") or card:HasClass("PinActive") or card:HasClass("Frozen")
	end)
	if card_ok and card_pin then offer.pinned = true end

	-- header: item name, TOTAL: price, and round Pin/Lock toggle button above ItemComponentContainer
	local fallback_hdr_btn
	local card_r = offer.rect
	local function check_pin_active(p, pt, cached_src)
		if p:HasClass("Pinned") or p:HasClass("IsPinned") or p:HasClass("Locked") or p:HasClass("IsLocked")
			or p:HasClass("is_locked") or p:HasClass("ItemLocked") or p:HasClass("CardLocked") or p:HasClass("ShopItemLocked")
			or p:HasClass("Selected") or p:HasClass("Active") or p:HasClass("Checked") or p:HasClass("Toggled")
			or p:HasClass("ShopItemPinned") or p:HasClass("PinActive") or p:HasClass("Frozen") then
			return true
		end
		if p.IsSelected then
			local ok_sel, sel = pcall(p.IsSelected, p)
			if ok_sel and sel == true then return true end
		end
		if (pt or p:GetPanelType() or "") == "Image" then
			local isrc = cached_src ~= nil and cached_src or image_src(p)
			if isrc then
				local lsrc = isrc:lower()
				if (lsrc:find("locked", 1, true) and not lsrc:find("unlocked", 1, true))
					or (lsrc:find("pinned", 1, true) and not lsrc:find("unpinned", 1, true)) then
					return true
				end
			end
		end
		return false
	end
	each_child(card, function(p)
		if not p:IsVisible() then return false end
		local pid = p:GetID() or ""
		if pid == "ItemComponentContainer" then rows = p return false end
		local lpid = pid:lower()
		local pt = p:GetPanelType() or ""
		local src_i = nil
		local is_pin_img = false
		if pt == "Image" then
			src_i = image_src(p)
			if src_i then
				local lsi = src_i:lower()
				if lsi:find("pin", 1, true) or lsi:find("lock", 1, true) then is_pin_img = true end
			end
		end
		if lpid:find("pin", 1, true) or lpid:find("lock", 1, true)
			or lpid:find("freeze", 1, true) or lpid:find("keep", 1, true)
			or p:HasClass("PinButton") or p:HasClass("LockButton") or p:HasClass("PinIcon")
			or p:HasClass("PinToggle") or p:HasClass("FreezeButton") or is_pin_img then
			local tgt = p
			if is_pin_img or pt == "Image" then
				local par = p:GetParent()
				if par and par ~= card then
					local ppt = par:GetPanelType() or ""
					local plid = (par:GetID() or ""):lower()
					if ppt == "Button" or ppt == "ToggleButton" or plid:find("pin", 1, true) or plid:find("lock", 1, true) then
						tgt = par
					end
				end
			end
			offer.pin_panel = tgt
			if check_pin_active(tgt) or check_pin_active(p, pt, src_i) then
				offer.pinned = true
			end
		elseif need_plan and not offer.pin_panel and pt ~= "DOTAItemImage" and pt ~= "Label" then
			local pr = bounds(p)
			local near_top = (not card_r) or (pr and pr.y <= card_r.y + 165)
			local is_btn = (pt == "Button" or pt == "ToggleButton" or pt == "TextButton")
			local is_centered_round = card_r and pr and pr.w >= 18 and pr.w <= 48 and pr.h >= 18 and pr.h <= 48
				and math.abs(pr.w - pr.h) <= 10
				and math.abs((pr.x + pr.w * 0.5) - (card_r.x + card_r.w * 0.5)) <= card_r.w * 0.25
				and pr.y >= card_r.y + 18 and pr.y <= card_r.y + 115
			if pr and near_top and ((is_btn and pr.w >= 14 and pr.w <= 68 and pr.h >= 14 and pr.h <= 68) or is_centered_round) then
				if is_btn or not fallback_hdr_btn then
					fallback_hdr_btn = p
				end
				if check_pin_active(p, pt, src_i) then offer.pinned = true end
			end
		end
		if not offer.item and src_i then
			local itn = item_from_src(src_i)
			if itn and not itn:find("pin", 1, true) and not itn:find("lock", 1, true) then
				offer.item = itn
				offer.icon,offer.icon_src=p,src_i
			end
		end
		if pt == "Label" then
			local t = p:GetText()
			if t and t ~= "" then
				if not offer.item and item_by_title(t) then
					offer.item = item_by_title(t)
					offer.title_label,offer.title_text=p,t
				elseif t:find(":") then
					local tail = t:match(":%s*(.+)$")
					if tail and not offer.price and is_number(tail) then
						offer.price = number_of(tail)
						offer.price_label,offer.price_text=p,t
					elseif not t:find("%d") then
						after_total = true
					end
				elseif after_total and not offer.price and is_number(t) then
					offer.price = number_of(t)
					offer.price_label,offer.price_text=p,t
				end
			end
		end
	end, 0, 8)
	if not offer.pin_panel and fallback_hdr_btn then
		offer.pin_panel = fallback_hdr_btn
	end
	if need_plan then
		offer.rows,offer.row_count=rows,rows and rows:GetChildCount()
		offer.pin_snapshot=B.pin_snapshot(card,offer.pin_panel)
	end

	-- one row per part; the row's classes say whether we own it and whether it is the recipe
	local vis_i = 0
	for i = 0, rows and rows:GetChildCount() - 1 or -1 do
		local row = rows:GetChild(i)
		if row and row:IsVisible() then
			-- recipe rows carry OwnedItem as styling even when not owned
			local recipe = row:HasClass("IsRecipe")
			local disabled = row:HasClass("Disabled") or row:HasClass("RecipeLocked") or row:HasClass("Locked")
			local part = {owned = row:HasClass("OwnedItem") and not recipe, recipe = recipe, disabled = disabled, augments = {}, index = i, vis_index = vis_i, panel = row, rect = bounds(row)}
			if need_plan then part.owned_class,part.recipe_class=part.owned,recipe end
			vis_i = vis_i + 1
			local numbers, saw_recipe_lbl = {}, false
			each_child(row, function(p)
				if not p:IsVisible() then return false end
				local pt = p:GetPanelType()
				if pt == "DOTADarkCarnivalAugmentDetails" then
					local aug = read_augment(p)
					if aug then
						aug.row=i
						part.augments[#part.augments + 1] = aug
					end
					return false
				end
				if not part.item and pt == "Image" then
					local src=image_src(p)
					local itn = item_from_src(src)
					if itn then
						part.item = itn
						if need_plan then part.icon,part.icon_src=p,src end
					end
				end
				local t = pt == "Label" and p:GetText() or nil
				if not t or t == "" then return end
				if t:find("%%") and t:find("-") then
					offer.discount = math.max(offer.discount, number_of(t) or 0)
				elseif is_number(t) then
					numbers[#numbers + 1] = number_of(t)
					if need_plan then part.price_label,part.price_text=p,t end
				else
					local up_t = upper(t)
					if up_t:find("RECIPE", 1, true) or up_t:find("РЕЦЕПТ", 1, true) then
						saw_recipe_lbl = true
					elseif not part.recipe and (up_t == "OWNED" or up_t == "ЕСТЬ"
						or up_t:find("ЕСТЬ У ВАС", 1, true) or up_t:find("ИМЕЕТСЯ", 1, true)
						or up_t:find("В НАЛИЧИИ", 1, true) or up_t:find("КУПЛЕНО", 1, true)
						or up_t:find("ПРИОБРЕТЕНО", 1, true)) then
						part.owned = true
					end
					if not part.item then
						part.item = item_by_title(t)
						if need_plan and part.item then part.title_label,part.title_text=p,t end
					end
				end
			end)
			-- a changed price prints the old one first
			part.price = numbers[#numbers]
			part.old = numbers[1]
			if not part.recipe and not part.item and part.price and rows and i == rows:GetChildCount() - 1 then
				local od = offer.item and ITEM_DATA[offer.item]
				local expects_recipe = not (od and od.parts)
				if od and od.parts then
					for _, cp in ipairs(od.parts) do
						if cp:find("^item_recipe_") then expects_recipe = true break end
					end
				end
				if expects_recipe then saw_recipe_lbl = true end
			end
			if saw_recipe_lbl and not part.recipe then
				part.recipe = true
				part.owned = false
			end
			if part.recipe and not part.item and offer.item then
				local base = offer.item:gsub("^item_", "")
				local rname = "item_recipe_" .. base
				if not ITEM_IDS[rname] then
					local dcr = "item_recipe_dc_" .. base:gsub("^dc_", "")
					if ITEM_IDS[dcr] then rname = dcr end
				end
				part.item = rname
			end
			if not part.owned then
				local row_disc = (part.price and part.old and part.price < part.old) or (offer.discount or 0) > 0
				for _, aug in ipairs(part.augments) do
					-- what the augment added to this part's price (if any surcharge over base price)
					if #part.augments == 1 and part.price and part.old and part.price > part.old then
						aug.premium = part.price - part.old
					end
					if row_disc then aug.discounted = true end
					offer.augments[#offer.augments + 1] = aug
				end
			end
			offer.parts[#offer.parts + 1] = part
		end
	end

	-- Fallback component resolver: if a row's title wasn't in ITEM_BY_TITLE (e.g. new patch/RU string),
	-- match it against remaining non-recipe entries of ITEM_DATA[offer.item].parts by base price or position.
	local odata = offer.item and ITEM_DATA[offer.item]
	if odata and odata.parts then
		local unresolved = {}
		for _, p in ipairs(offer.parts) do
			if not p.item and not p.recipe then unresolved[#unresolved + 1] = p end
		end
		if #unresolved > 0 then
			local rem = {}
			for _, cname in ipairs(odata.parts) do
				if not cname:find("^item_recipe_") then rem[#rem + 1] = cname end
			end
			for _, p in ipairs(offer.parts) do
				if p.item and not p.recipe then
					local pbase = p.item:gsub("^item_dc_", "item_")
					for ri, cname in ipairs(rem) do
						if cname == p.item or cname:gsub("^item_dc_", "item_") == pbase then
							table.remove(rem, ri)
							break
						end
					end
				end
			end
			-- Pass 1: exact base-cost match
			local left = {}
			for _, p in ipairs(unresolved) do
				local ref = p.old or p.price
				local hit_i
				if ref and ref > 0 then
					for ri, cname in ipairs(rem) do
						local cd = ITEM_DATA[cname]
						if cd and cd.c == ref then
							if hit_i then hit_i = nil break end
							hit_i = ri
						end
					end
				end
				if hit_i then
					p.item = table.remove(rem, hit_i)
				else
					left[#left + 1] = p
				end
			end
			-- Pass 2: 1-to-1 remaining parts
			if #left > 0 and #left == #rem then
				for i, p in ipairs(left) do p.item = rem[i] end
			end
		end
	end

	offer.panel = card
	return offer
end

local function visible_labels(panel)
	local out = {}
	each_child(panel, function(p)
		if not p:IsVisible() then return false end
		local t = text_of(p)
		if t and t ~= "" then out[#out + 1] = t end
	end)
	return out
end

-- B is forward-declared above build.OnPostReceivedNetMessage so helpers can access it at runtime

-- Match a "CRAFTABLE FROM INVENTORY" recipe button (price only, DOTAItemImage can't expose GetImageSrc in Lua)
-- against ITEM_DATA recipes whose non-recipe components are ALL currently owned in slots 0..8.
local function match_craftable_from_inv(price, counts, used_names)
	if not (counts and price and price >= 0) then return nil, {} end
	local best_name, best_parts, best_err = nil, nil, math.huge
	for cname, d in pairs(ITEM_DATA) do
		if cname~="item_trident" and d and not d.offer_only and d.parts and #d.parts >= 1 and not (used_names and used_names[cname])
			and B.same_count(counts, cname) == 0 then
			local need = {}
			local non_rec = 0
			local parts_cost = 0
			local has_recipe = false
			for _, p in ipairs(B.recipe_parts(cname,counts)) do
				if p:find("^item_recipe_") then
					has_recipe = true
				else
					non_rec = non_rec + 1
					need[p] = (need[p] or 0) + 1
					parts_cost = parts_cost + B.item_cost(p, 0)
				end
			end
			if non_rec >= 1 and (has_recipe or non_rec >= 2) then
				local ok_all = true
				local consumed = {}
				for pn, q in pairs(need) do
					if B.same_count(counts, pn) < q then ok_all = false break end
					for _ = 1, q do consumed[#consumed + 1] = pn end
				end
				if ok_all then
					local full_c = B.item_cost(cname, 0)
					local rec_c = math.max(0, full_c - parts_cost)
					if price == 0 then
						-- Free 0g recipe-less combines (e.g. Bloodstone = Veil + Soul Booster, Kaya & Sange, S&Y, Y&K, Octarine)
						if not has_recipe and non_rec >= 2 then
							local score_err = rec_c - non_rec * 100 - full_c * 0.001
							if score_err < best_err then
								best_name, best_parts, best_err = cname, consumed, score_err
							end
						end
					else
						-- Check both full recipe cost and -20% discounted / scaled DC recipe cost
						local err = math.min(
							math.abs(rec_c - price),
							math.abs(rec_c * 0.80 - price),
							math.abs(rec_c * 1.15 - price)
						)
						local tol = math.max(450, price * 0.45)
						if rec_c > 0 and err <= tol then
							-- Prefer exact cost match, breaking ties toward multi-slot combines
							local score_err = err - (non_rec >= 2 and 60 or 0)
							if score_err < best_err then
								best_name, best_parts, best_err = cname, consumed, score_err
							end
						elseif rec_c == 0 and non_rec >= 2 and price <= 2500 and best_err > 1200 then
							-- Custom Dark Carnival recipe cost (not listed in vanilla full_c - parts_cost)
							best_name, best_parts, best_err = cname, consumed, 1200 - non_rec * 80
						end
					end
				end
			end
		end
	end
	return best_name, best_parts or {}
end

-- Read "CRAFTABLE FROM INVENTORY:" recipe upgrade buttons beneath BasicItemsContainer (e.g. Wind Waker 1400g, Greaves 1075g)
local function read_craftable_specials(specials, counts)
	specials.crafts = {}
	-- Need at least 2 owned items/components before any inventory craft recipe can exist (skips Stage 1 DOM walk!).
	local owned_tot = 0
	for _, n in pairs(counts or {}) do owned_tot = owned_tot + (n or 0) end
	if owned_tot < 2 then return end
	local basic = find("BasicItemsContainer", true)
	if not basic then return end
	-- Stay strictly inside ShopFrame (never climb 5 parents up to CustomUIRoot/DotaHud!)
	local shop_root = find("ShopFrame", true)
	if not shop_root then
		shop_root = basic
		for _ = 1, 2 do
			local par = shop_root:GetParent()
			if not par then break end
			local pid = (par:GetID() or ""):lower()
			if pid == "customuiroot" or pid == "dotahud" or pid == "hudelements" then break end
			shop_root = par
			if pid:find("shop", 1, true) and not pid:find("container", 1, true) then break end
		end
	end

	local skip_ids = {
		BasicItemsContainer = true,
		EnchantmentScrollsContainer = true,
		LimitedTimeOffersContainer = true,
		LifeItem = true,
		RerollItem = true,
	}
	local function is_non_craft_str(s)
		if not s or s == "" then return false end
		local us = upper(s)
		return us:find("LIFE", 1, true) ~= nil or us:find("REROLL", 1, true) ~= nil
			or us:find("REFRESH", 1, true) ~= nil or us:find("TOME", 1, true) ~= nil
			or us:find("SOCKET", 1, true) ~= nil or us:find("SCROLL", 1, true) ~= nil
			or us:find("ENCHANT", 1, true) ~= nil or us:find("LOCK", 1, true) ~= nil
			or us:find("PIN", 1, true) ~= nil or us:find("TOOL", 1, true) ~= nil
			or us:find("ЖИЗН", 1, true) ~= nil or us:find("ОБНОВ", 1, true) ~= nil
			or us:find("СВИТОК", 1, true) ~= nil or us:find("СВИТК", 1, true) ~= nil
			or us:find("СОКЕТ", 1, true) ~= nil or us:find("ЯЧЕЙК", 1, true) ~= nil
			or us:find("РЕРОЛЛ", 1, true) ~= nil or us:find("КНИГ", 1, true) ~= nil
			or us:find("ФОЛИАНТ", 1, true) ~= nil or us:find("ПРИМОЧК", 1, true) ~= nil
			or us:find("ЗАКРЕП", 1, true) ~= nil or us:find("ЗАМЕНИТ", 1, true) ~= nil
			or us:find("ПЕРЕБРОС", 1, true) ~= nil or us:find("СМЕНИТ", 1, true) ~= nil
			or us:find("REPLACE", 1, true) ~= nil
	end
	local cand_btns, seen_p = {}, {}
	local function extract_craft_btn(btn)
		if not btn or seen_p[btn] or not btn:IsVisible() then return end
		if btn == specials.reroll_panel or (specials.life and btn == specials.life.panel) then return end
		local bid = btn:GetID() or ""
		if skip_ids[bid] or is_non_craft_str(bid) then return end
		if btn:HasClass("Purchased") or btn:HasClass("Hidden") or btn:HasClass("Empty") then return end
		local has_icon, price, title_item, rejected = false, nil, nil, false
		local icon_item = nil
		each_child(btn, function(p)
			if rejected or not p:IsVisible() then return false end
			if p == specials.reroll_panel or (specials.life and p == specials.life.panel) then rejected = true return false end
			local pid = p:GetID() or ""
			if skip_ids[pid] or is_non_craft_str(pid) then rejected = true return false end
			local pt = p:GetPanelType() or ""
			if pt == "DOTAItemImage" then
				has_icon = true
			elseif pt == "Image" then
				local src = image_src(p)
				local itn = item_from_src(src)
				if itn then has_icon = true; icon_item = icon_item or itn end
			elseif pt == "Label" then
				local txt = p:GetText()
				if txt and txt ~= "" then
					if is_non_craft_str(txt) then rejected = true return false end
					if is_number(txt) then
						local n = number_of(txt)
						if n and ((n == 0 and txt:match("^%s*0%s*$")) or (n >= 50 and n <= 15000)) then price = n end
					elseif not title_item then
						title_item = item_by_title(txt)
					end
				end
			end
		end)
		if not rejected and has_icon and price then
			seen_p[btn] = true
			cand_btns[#cand_btns + 1] = {
				panel = btn,
				rect = bounds(btn),
				price = price,
				hint_item = title_item or icon_item,
			}
		end
	end

	-- Single-pass Craftable container lookup (replaces 42x FindChildTraverse DOM walks that caused severe shop FPS drops!)
	local CRAFT_BOX_IDS = {
		CraftableItemsContainer = true, CraftableFromInventory = true, CraftableContainer = true,
		InventoryCraftContainer = true, CraftableRecipesContainer = true, CraftableItems = true,
		RecipeUpgradesContainer = true, UpgradeItemsContainer = true, InventoryUpgradesContainer = true,
		AvailableUpgradesContainer = true, AvailableRecipesContainer = true, CombineItemsContainer = true,
		QuickCraftContainer = true, QuickUpgradeContainer = true, OwnedRecipesContainer = true,
		ShopCraftableContainer = true, BottomCraftContainer = true, CraftableRow = true, CraftableRecipes = true,
		RecipeBar = true, CraftableBar = true,
	}
	local craft_box, craft_lbl = nil, nil
	local cb_c = B._craft_box_c
	if cb_c then
		local ok_cv, cval = pcall(B._pvalid, cb_c)
		local ok_cs, cvis = false, false
		if ok_cv and cval then ok_cs, cvis = pcall(B._pvis, cb_c) end
		if ok_cv and cval and ok_cs and cvis then
			craft_box = cb_c
		else
			B._craft_box_c = nil
		end
	end
	local t_cb = os.clock()
	local inv_sig_cb = B.inv_signature and B.inv_signature() or ""
	if not craft_box and (B._craft_scan_sig ~= inv_sig_cb or t_cb >= (B._craft_scan_next or 0)) then
		B._craft_scan_sig = inv_sig_cb
		B._craft_scan_next = t_cb + 4.0
		each_child(shop_root, function(p)
			if craft_box or not p:IsVisible() then return false end
			local pid = p:GetID() or ""
			if skip_ids[pid] then return false end
			if CRAFT_BOX_IDS[pid] then
				craft_box = p
				return false
			end
			if not craft_lbl and (p:GetPanelType() or "") == "Label" then
				local u = upper(p:GetText() or "")
				if u:find("CRAFTABLE", 1, true) or u:find("FROM INVENTORY", 1, true)
					or u:find("READY TO CRAFT", 1, true) or u:find("CAN BE CRAFTED", 1, true)
					or u:find("AVAILABLE RECIPE", 1, true) or u:find("AVAILABLE UPGRADE", 1, true)
					or u:find("МОЖНО СОБРАТ", 1, true) or u:find("МОЖНО СКРАФТ", 1, true)
					or u:find("МОЖНО СОЗДАТ", 1, true) or u:find("МОЖНО УЛУЧШ", 1, true)
					or u:find("ИЗ ИНВЕНТАР", 1, true) or u:find("ИЗ ПРЕДМЕТОВ", 1, true)
					or u:find("ДОСТУПНЫЕ РЕЦЕПТ", 1, true) or u:find("ДОСТУПНЫЕ УЛУЧШ", 1, true)
					or u:find("ДОСТУПНО ДЛЯ СБОРК", 1, true) or u:find("ГОТОВО К СБОРК", 1, true)
					or u:find("СОБРАТЬ ИЗ", 1, true) or u:find("СБОРКА ИЗ", 1, true)
					or u:find("КРАФТ ИЗ", 1, true) or u:find("РЕЦЕПТЫ ИЗ", 1, true) then
					craft_lbl = p
					return false
				end
			end
		end, 0, 5)
		if not craft_box and craft_lbl then
			craft_box = craft_lbl:GetParent()
		end
		if craft_box then B._craft_box_c = craft_box end
	end

	if craft_box then
		-- Scale max button dimensions with shop_root width so 1440p and 4K displays are never clipped!
		local sr = bounds(shop_root)
		local max_w = (sr and sr.w and sr.w > 400) and math.max(460, sr.w * 0.44) or 760
		local max_h = (sr and sr.h and sr.h > 300) and math.max(150, sr.h * 0.24) or 260
		local function scan_box(box, depth)
			if not box or depth > 4 or not box:IsVisible() then return end
			local bxid = box:GetID() or ""
			if skip_ids[bxid] then return end
			for i = 0, box:GetChildCount() - 1 do
				local ch = box:GetChild(i)
				if ch and ch:IsVisible() then
					local cid = ch:GetID() or ""
					if not skip_ids[cid] then
						local before = #cand_btns
						local pt = ch:GetPanelType() or ""
						local cr = bounds(ch)
						if cr and cr.w >= 55 and cr.w <= max_w and cr.h >= 22 and cr.h <= max_h then
							if pt == "Button" or pt == "TextButton" or pt == "ToggleButton" or ch:GetChildCount() >= 2 then
								extract_craft_btn(ch)
							end
						end
						if #cand_btns == before then
							scan_box(ch, depth + 1)
						end
					end
				end
			end
		end
		scan_box(craft_box, 0)
		-- If header label lives inside its own small wrapper panel, also check sibling row inside grandparent (still skipping main shop containers!)
		if #cand_btns == 0 and craft_lbl and craft_box ~= shop_root then
			local gp = craft_box:GetParent()
			if gp and gp ~= shop_root and not skip_ids[gp:GetID() or ""] then
				local gpr = bounds(gp)
				local ok_gp = not (sr and gpr and sr.h > 300 and gpr.h > sr.h * 0.55)
				if ok_gp then scan_box(gp, 0) end
			end
		end
	end

	-- Note: intentionally NO blind geometric fallback band (Method 3 removed in v24):
	-- without an explicit Craftable container or "CRAFTABLE FROM INVENTORY" header,
	-- a geometric band could match escalating buttons (Life/Tome/Socket/Reroll) and drain gold.

	-- Sort left-to-right for stable indexing and match item names against owned inventory components
	table.sort(cand_btns, function(a, b)
		local ax = a.rect and a.rect.x or 0
		local bx = b.rect and b.rect.x or 0
		return ax < bx
	end)
	local used_names = {}
	for idx, cb in ipairs(cand_btns) do
		local item_name, consumed = cb.hint_item, {}
		if item_name=="item_trident" then item_name="item_dc_trident" end
		if item_name and ITEM_DATA[item_name] and ITEM_DATA[item_name].parts then
			local used={}
			for _, pp in ipairs(B.recipe_parts(item_name,counts)) do
				if not pp:find("^item_recipe_") and B.same_count(counts,pp)>(used[pp] or 0) then
					used[pp]=(used[pp] or 0)+1
					consumed[#consumed + 1] = pp
				end
			end
		elseif not item_name then
			item_name, consumed = match_craftable_from_inv(cb.price, counts, used_names)
		end
		local unknown_craft = false
		if item_name then
			used_names[item_name] = true
		else
			item_name = "item_dc_craft_" .. tostring(idx - 1)
			unknown_craft = true
		end
		specials.crafts[#specials.crafts + 1] = {
			kind = "craft",
			index = idx - 1,
			item = item_name,
			consumed = consumed,
			unknown_craft = unknown_craft,
			price = cb.price,
			cost = cb.price,
			panel = cb.panel,
			rect = cb.rect,
		}
	end
	B.inventory_crafts(specials,counts,inv_sig_cb)
end

function B.inventory_crafts(specials,counts,inv_sig_cb)
	-- Synthesize net-only recipe crafts (cached per inventory signature instead of scanning 300 ITEM_DATA entries every second!)
	if counts and next(counts) and type(ITEM_DATA) == "table" and type(ITEM_IDS) == "table" then
		local have_craft = {}
		for _, cr in ipairs(specials.crafts) do
			if cr.item then have_craft[cr.item] = true end
		end
		if B._synth_craft_sig ~= inv_sig_cb or not B._synth_craft_list then
			local cached_sc = {}
			local boot_br = B.owned_boot_branch and B.owned_boot_branch(counts) or nil
			for cname, d in pairs(ITEM_DATA) do
				if cname~="item_trident" and d and not d.offer_only and d.parts and #d.parts >= 2
					and not (B.NEVER_BUY and B.NEVER_BUY[cname])
					and (B.repeat_craft[cname] and B.same_count(counts,cname)<2
						or (not B.EARLY_JUNK[cname] and B.same_count(counts,cname)==0))
					and not (boot_br and B.is_wrong_boot_sibling and B.is_wrong_boot_sibling(cname, boot_br)) then
					local rec_p, need_ok, non_rec_n, parts_sum = nil, true, 0, 0
					local rem = {}
					for ok, oc in pairs(counts) do rem[ok] = oc end
					local recipe=B.recipe_parts(cname,counts)
					for _, p in ipairs(recipe) do
						if p:find("^item_recipe_") then
							if rec_p then need_ok = false; break end
							rec_p = p
						else
							non_rec_n = non_rec_n + 1
							local fk = nil
							for ok, oc in pairs(rem) do
								if oc > 0 and (ok == p or (B.same_item and B.same_item(ok, p))) then
									fk = ok; break
								end
							end
							if fk then
								rem[fk] = rem[fk] - 1
								parts_sum = parts_sum + ((ITEM_DATA[p] and ITEM_DATA[p].c) or 0)
							else
								need_ok = false; break
							end
						end
					end
					if need_ok and (non_rec_n >= 2 or (rec_p and non_rec_n==1)) then
						local rid, rprice, no_rec = nil, nil, false
						if rec_p then
							rid = ITEM_IDS[rec_p]
							if not rid then
								local sh = cname:gsub("^item_", "")
								rid = ITEM_IDS["item_recipe_" .. sh]
									or (sh:find("^dc_") and ITEM_IDS["item_recipe_" .. sh:gsub("^dc_", "")])
									or ITEM_IDS["item_recipe_dc_" .. sh]
							end
							rprice = B.item_cost(rec_p,math.max(50, (d.c or 0) - parts_sum))
						else
							rid = ITEM_IDS[cname]
							rprice = 0
							no_rec = true
						end
						if rid then
							local cons = {}
							for _, p in ipairs(recipe) do
								if not p:find("^item_recipe_") then cons[#cons + 1] = p end
							end
							cached_sc[#cached_sc + 1] = {
								item = cname, consumed = cons, no_recipe = no_rec, price = rprice,
							}
						end
					end
				end
			end
			B._synth_craft_sig = inv_sig_cb
			B._synth_craft_list = cached_sc
		end
		for _, sc in ipairs(B._synth_craft_list or {}) do
			if not have_craft[sc.item] then
				have_craft[sc.item] = true
				specials.crafts[#specials.crafts + 1] = {
					kind = "craft",
					index = #specials.crafts,
					item = sc.item,
					consumed = sc.consumed,
					unknown_craft = false,
					synthetic = true,
					no_recipe = sc.no_recipe,
					price = sc.price,
					cost = sc.price,
				}
			end
		end
	end
end

-- The right column: augment scrolls, the limited-time offer, lives; the re-roll price; and craftable inventory recipes.
local function read_scrolls(need_plan)
	local specials = {scrolls = {}, offers = {}, crafts = {}}
	local scrolls = find("EnchantmentScrollsContainer")
	-- Detect the Pin button beside the AUGMENTS header ONLY when auto-buy needs it (never walk the whole right column while browsing!)
	if need_plan and scrolls then
		local sp_parent = scrolls:GetParent()
		if sp_parent then
			local skip_sib = {
				EnchantmentScrollsContainer = true, LimitedTimeOffersContainer = true,
				BasicItemsContainer = true, LifeItem = true, RerollItem = true,
			}
			each_child(sp_parent, function(p)
				if p == scrolls or not p:IsVisible() then return false end
				local pid = p:GetID() or ""
				if skip_sib[pid] then return false end
				local lpid = pid:lower()
				local pt = p:GetPanelType() or ""
				if lpid:find("pin", 1, true) or lpid:find("lock", 1, true) or p:HasClass("PinButton") or p:HasClass("LockButton")
					or ((pt == "Button" or pt == "ToggleButton") and not specials.aug_pin_panel and (function()
						local pr = bounds(p)
						local lt = text_of(p)
						return pr and pr.w >= 14 and pr.w <= 60 and pr.h >= 14 and pr.h <= 60 and (not lt or lt == "")
					end)()) then
					specials.aug_pin_panel = p
					specials.aug_pinned = p:HasClass("Pinned") or p:HasClass("IsPinned") or p:HasClass("Locked")
						or p:HasClass("Selected") or p:HasClass("Active") or p:HasClass("Checked")
						or sp_parent:HasClass("Pinned") or sp_parent:HasClass("IsPinned") or sp_parent:HasClass("Locked")
					return false
				end
			end, 0, 3)
		end
	end
	for i = 0, scrolls and scrolls:GetChildCount() - 1 or -1 do
		local card = scrolls and scrolls:GetChild(i)
		if card and card:IsVisible()
			and not card:HasClass("Purchased") and not card:HasClass("SoldOut") and not card:HasClass("Disabled") then
			local entry = {rect = bounds(card), panel = card, kind = "scroll", index = i, container=scrolls}
			each_child(card, function(p)
				if not p:IsVisible() then return false end
				local kind = p:GetPanelType()
				if kind == "DOTADarkCarnivalAugmentDetails" then entry.aug,entry.details = read_augment(p),p return false end
				local t = kind == "Label" and p:GetText()
				if t and is_number(t) then
					entry.price,entry.price_label,entry.price_text=number_of(t),p,t
				end
			end)
			if entry.aug and entry.price then
				entry.aug.scroll_price = entry.price
				specials.scrolls[#specials.scrolls + 1] = entry
			end
		end
	end
	return specials
end

local function read_limited(specials)
	local offers = find("LimitedTimeOffersContainer")
	for i = 0, offers and offers:GetChildCount() - 1 or -1 do
		local card = offers and offers:GetChild(i)
		if card and card:IsVisible()
			and not card:HasClass("Purchased") and not card:HasClass("SoldOut")
			and not card:HasClass("Disabled") and not card:HasClass("Owned") then
			local entry = {rect = bounds(card), panel = card, kind = "offer", index = i, augments = {}, discount = 0, container=offers}
			local numbers = {}
			each_child(card, function(p)
				if not p:IsVisible() then return false end
				local kind = p:GetPanelType()
				if kind == "DOTADarkCarnivalAugmentDetails" then
					local aug = read_augment(p)
					if aug then
						aug.discounted = true
						entry.augments[#entry.augments + 1] = aug
					end
					return false
				end
				if kind == "Label" then
					local t = p:GetText()
					if t and t ~= "" then
						if t:find("%%") and t:find("-") then
							entry.discount = math.max(entry.discount, number_of(t) or 0)
						elseif is_number(t) then
							numbers[#numbers + 1] = number_of(t)
							entry.price_label,entry.price_text=p,t
						elseif not entry.item then
							entry.item = item_by_title(t)
							if entry.item then entry.title_label,entry.title_text=p,t end
						end
					end
				end
			end)
			entry.price, entry.old = numbers[#numbers], numbers[1]
			if entry.item and entry.price then specials.offers[#specials.offers + 1] = entry end
		end
	end
end

-- Read real local player hearts directly from the top-bar portrait (#PlayerPortraits -> .PlayerPortrait.LocalPlayer -> .PlayerLives -> .LifeHeart).
-- Valve CSS uses `.LifeHeart.Missing` for empty hearts; synchronous Lua HasClass() has zero frame delay.
local function read_hud_lives()
	local root_p = find("PlayerPortraits")
	if not root_p then return nil, nil end
	local my_p = nil
	for i = 0, root_p:GetChildCount() - 1 do
		local ch = root_p:GetChild(i)
		if ch and ch:IsValid() and ch:HasClass("LocalPlayer") then
			my_p = ch
			break
		end
	end
	if not my_p then return nil, nil end
	local hf, ht = 0, 0
	each_child(my_p, function(p)
		if p:HasClass("LifeHeart") then
			ht = ht + 1
			local empty_h = p:HasClass("Missing") or p:HasClass("Empty") or p:HasClass("Lost") or p:HasClass("Broken")
			if not empty_h then hf = hf + 1 end
			return false
		end
	end)
	if ht == 0 then return nil, nil end
	if my_p:HasClass("OutOfLives") then hf = 0 end
	return hf, ht
end
B.read_hud_lives = read_hud_lives

function B.read_lives(specials,verify)
	local life = find("LifeItem")
	if not life or not life:IsVisible() then return end
	if life:HasClass("AtMaxLives") or life:HasClass("MaxLives") then
		specials.life_max_observed=true
		return
	end
	if not life:HasClass("Purchased") then
		-- 1) Read real entity lives field FIRST (instant C++ read, 0 Panorama/JS cost!).
		--    Accept 1..4 directly; never let an unused/default 0 field blindly zero out real UI hearts.
		local filled, total, ent_lives, life_src = 0, 0, nil, "lua"
		local lh = Heroes.GetLocal()
		if lh and Entity.GetField then
			for _, fld in ipairs({"m_nLivesRemaining", "m_nLives", "m_iLives"}) do
				local ok_l, lv = pcall(Entity.GetField, lh, fld, false)
				if ok_l and type(lv) == "number" and lv >= 1 and lv <= 4 then
					ent_lives = math.floor(lv)
					break
				end
			end
		end
		-- 2) Run the JS opacity/layout probe when entity field is unavailable, but NEVER cache
		--    during the initial shop fade-in (<0.60s) or right after buying a life (B._life_probe_ready_at)!
		local now_lp = os.clock()
		local opened_lp = scope.dialog and scope.dialog.opened or 0
		local settling = (opened_lp > 0 and (now_lp - opened_lp) < 0.60) or (now_lp < (B._life_probe_ready_at or 0))
		local js_filled, js_total, js_fading = nil, nil, false
		if (verify or ent_lives == nil) and Engine and Engine.RunScript and Panorama and Panorama.CreatePanel then
			local probe_key = tostring(opened_lp) .. ":" .. tostring(B._life_probe_gen or 0)
			if not verify and not settling and B._life_probe_key == probe_key and B._life_probe_val then
				js_filled, js_total = B._life_probe_val[1], B._life_probe_val[2]
			else
				local lbr = life:FindChildTraverse("__dc_life_probe")
				if not lbr then
					local ok_c, created = pcall(Panorama.CreatePanel, "Label", "__dc_life_probe", life, "", "visibility: collapse;")
					if ok_c and created then lbr = created end
				end
				if lbr and lbr:IsValid() then
					pcall(Engine.RunScript, [[
try {
  var root = $.GetContextPanel();
  var out = root && root.FindChildTraverse ? root.FindChildTraverse('__dc_life_probe') : null;
  if (root && out) {
    var rootOp = (root.actualopacity !== undefined) ? root.actualopacity : 1;
    var rootW = (root.actuallayoutwidth !== undefined) ? root.actuallayoutwidth : 1;
    if (rootOp < 0.5 || rootW <= 0) {
      out.text = 'fade/0';
    } else {
      var tot = 0, fil = 0, unknown = false;
      var findInner = function(p, d) {
        if (!p || d > 3) return null;
        var n = p.GetChildCount ? p.GetChildCount() : 0;
        for (var i = 0; i < n; i++) {
          var ch = p.GetChild(i);
          if (ch && ch.BHasClass && ch.BHasClass('ShopLifeHeartFilled')) return ch;
          var sub = findInner(ch, d + 1);
          if (sub) return sub;
        }
        return null;
      };
      var walk = function(p, d) {
        if (!p || d > 6) return;
        if (p.BHasClass && p.BHasClass('ShopLifeHeart')) {
          tot++;
          var isFull = false;
          var emptyCls = p.BHasClass('Empty') || p.BHasClass('Lost') || p.BHasClass('Unfilled') || p.BHasClass('Missing') || p.BHasClass('Broken') || p.BHasClass('NextLife') || p.BHasClass('Inactive') || p.BHasClass('Unowned');
          var fullCls = p.BHasClass('Filled') || p.BHasClass('Full') || p.BHasClass('HasLife') || p.BHasClass('Active') || p.BHasClass('Owned') || p.BHasClass('HasHeart') || p.BHasClass('HeartFilled') || p.BHasClass('LifeFilled');
          var ch = findInner(p, 0);
          if (ch) {
            var op = (ch.actualopacity !== undefined) ? ch.actualopacity : 1;
            var sop = ch.style && ch.style.opacity;
            if (sop !== undefined && sop !== null && sop !== '') {
              var sopN = parseFloat(sop);
              if (!isNaN(sopN) && sopN < op) op = sopN;
            }
            var pW = (p.actuallayoutwidth !== undefined) ? p.actuallayoutwidth : 0;
            var chW = (ch.actuallayoutwidth !== undefined) ? ch.actuallayoutwidth : 1;
            var chCollapsed = (pW > 0 && chW <= 0);
            var chEmpty = ch.BHasClass('Empty') || ch.BHasClass('Hidden') || ch.BHasClass('Lost') || ch.BHasClass('Unfilled');
            if (ch.visible !== false && !chCollapsed && !chEmpty && op > 0.25) isFull = true;
            if (emptyCls) isFull = false;
          } else {
            if (!fullCls && !emptyCls) unknown = true;
              isFull = fullCls && !emptyCls;
          }
          if (isFull) fil++;
          return;
        }
        var cn = p.GetChildCount ? p.GetChildCount() : 0;
        for (var k = 0; k < cn; k++) walk(p.GetChild(k), d + 1);
      };
      walk(root, 0);
      out.text = unknown ? '0/0' : fil + '/' + tot;
    }
  }
} catch (e) {}
]], life)
					local ok_t, ptxt = pcall(B._ptext, lbr)
					if ok_t and type(ptxt) == "string" then
						if ptxt:find("^fade/") then
							js_fading = true
						else
							local jf, jt = ptxt:match("^(%d+)/(%d+)$")
							if jf and jt then
								js_filled, js_total = tonumber(jf), tonumber(jt)
								if not settling and js_total > 0 then
									B._life_probe_key = probe_key
									B._life_probe_val = {js_filled, js_total}
								end
							end
						end
					end
				end
			end
		end
		-- 3) Lightweight Lua check of ShopLifeHeart visibility (catches CSS visibility:collapse even if JS .visible stayed true)
		local lua_filled, lua_total, unknown = 0, 0, false
		if (verify or ent_lives == nil) and not (js_total and js_total>0) then
			each_child(life, function(p)
				if p:HasClass("ShopLifeHeart") then
					lua_total = lua_total + 1
					local empty_p = p:HasClass("Empty") or p:HasClass("Lost") or p:HasClass("Unfilled")
						or p:HasClass("Missing") or p:HasClass("Broken") or p:HasClass("NextLife")
						or p:HasClass("Inactive") or p:HasClass("Unowned")
					local full_p = p:HasClass("Filled") or p:HasClass("Full") or p:HasClass("HasLife")
						or p:HasClass("Active") or p:HasClass("Owned") or p:HasClass("HasHeart")
						or p:HasClass("HeartFilled") or p:HasClass("LifeFilled")
					local full
					each_child(p, function(c)
						if c:HasClass("ShopLifeHeartFilled") then full = c return false end
					end, 0, 3)
					if full then
						if not empty_p and full:IsVisible()
							and not full:HasClass("Empty") and not full:HasClass("Hidden")
							and not full:HasClass("Lost") and not full:HasClass("Unfilled") then
							lua_filled = lua_filled + 1
						end
					elseif full_p and not empty_p then
						lua_filled = lua_filled + 1
					elseif not empty_p then
						unknown = true
					end
					return false
				end
			end, 0, 6)
		end
		-- Never lower the known count on a partial shop repaint. JS can also
		-- inspect CSS opacity, so only use the Lua shop tree when JS is absent.
		local function sample(n,cap,source)
			if not n or not cap or cap<1 or cap>4 or n<0 or n>cap then return end
			if total==0 or n>filled then filled,total,life_src=n,cap,source end
		end
		if ent_lives then sample(ent_lives,4,"ent") end
		sample(js_filled,js_total,"js")
		if not unknown then sample(lua_filled,lua_total,"lua") end
		if verify or not ent_lives then
			local ok,hf,ht=pcall(read_hud_lives)
			if ok then sample(hf,ht,"hud") end
		end
		-- Purchase receipts must never use our own optimistic display floor.
		if total>0 and not js_fading and not settling then specials.measured_hearts=filled end
		-- Enforce monotonic floor for hearts already bought during this shop visit (protects against Panorama transition lag!)
		if B._life_visit_id == opened_lp and (B._life_visit_floor or 0) > filled then
			filled = B._life_visit_floor
			life_src = life_src .. "+floor"
		end
		local price, fallback_price, saw_max_lbl = nil, nil, false
		for _, t in ipairs(visible_labels(life)) do
			local up_l = upper(t)
			if up_l == "MAX" or up_l:find("MAX ", 1, true) or up_l:find("FULL", 1, true)
				or up_l:find("МАКС", 1, true) or up_l:find("ПОЛН", 1, true) then
				saw_max_lbl = true
			elseif is_number(t) then
				local n = number_of(t)
				if n and n >= 50 then price = n elseif n and n > 0 then fallback_price = n end
			end
		end
		price = price or fallback_price
		local at_max = saw_max_lbl or life:HasClass("FullLives")
		if at_max and not js_fading and not settling then specials.life_max_observed=true end
		if filled>=4 or (total>0 and filled>=total and life:HasClass("Disabled")
			and not life:HasClass("CannotAfford")) then at_max=true end
		-- Skip emitting a transient 0/4 offer while LifeItem is still fading in or laying out
		if price and total>0 and not at_max and not js_fading and not settling then
			specials.life = {
				price = price, filled = filled, total = math.max(total, 4),
				raw_total = total, src = life_src,
				rect = bounds(life), panel = life, kind = "life",
			}
		end
	end
end

-- The shop hides RerollCostLabel and shows a localized FreeRerollLabel
-- with the number of remaining uses in parentheses. Never treat it as gold.
function B.roll_price(labels,free_label)
	local free,price,left=false,nil,nil
	for _,t in ipairs(labels) do
		local txt=upper(t):match("^%s*(.-)%s*$")
		local name,n=txt:match("^(.-)%s*%(%s*(%d+)%s*%)$")
		local title=name or txt
		local marked=free_label==t
		if marked or title=="FREE" or title=="БЕСПЛАТНО" or title:match(":%s*FREE$") or title:match(":%s*БЕСПЛАТНО$") then
			if n then
				n=tonumber(n)
				if n<=0 or (left and n~=left) or name:find("%d") then return nil end
				left=n
			elseif marked and txt~="FREE" and txt~="БЕСПЛАТНО" then
				return nil
			end
			free=true
		elseif is_number(t) then
			local amount=number_of(t)
			if price and price~=amount then return nil end
			price=amount
		elseif t:find("%d") then
			return nil
		end
	end
	if free and price and price>0 then return nil end
	return price or (free and 0 or nil),left
end

function B.read_reroll(specials)
	local reroll = find("RerollItem",true)
	if reroll and reroll:IsVisible() then
		local blocked = reroll:HasClass("Disabled") or reroll:HasClass("OutOfRerolls")
			or reroll:HasClass("NoRerolls") or reroll:HasClass("MaxRerolls")
			or reroll:HasClass("Locked") or reroll:HasClass("CannotAfford")
			or reroll:HasClass("Purchased") or reroll:HasClass("CantAfford") or reroll:HasClass("Bought")
		local ok_en, is_en = pcall(function() return optional.panelEnabled(reroll) end)
		if ok_en and is_en == false then blocked = true end
		local labels,free_label={},nil
		each_child(reroll,function(p)
			if not p:IsVisible() then return false end
			local txt=text_of(p)
			if txt and txt~="" then
				labels[#labels+1]=txt
				if p:HasClass("FreeRerollLabel") then free_label=txt end
			end
		end)
		specials.reroll,specials.free_left = B.roll_price(labels,free_label)
		specials.reroll_panel = reroll
		specials.reroll_ready = (not blocked) and (specials.reroll ~= nil)
	end
end

function B.live_free_roll(panel,expected)
	local now={}
	B.read_reroll(now)
	return now.reroll_ready and now.reroll==0 and now.reroll_panel==panel and now.free_left==expected
end

-- Keep browsing light. Never touch the life counter or crafting UI without a buyer.
local function read_specials(job)
	local start=os.clock()
	if not job.specials then
		job.specials=read_scrolls(job.plan)
		job.section="limited"
		if os.clock()-start>=0.0015 then return false end
	end
	if job.section=="limited" then
		read_limited(job.specials)
		if not job.plan then return true end
		job.section="lives"
		if os.clock()-start>=0.0015 then return false end
	end
	if job.section=="lives" then
		B.read_lives(job.specials)
		B.read_reroll(job.specials)
		job.section="craft"
		if os.clock()-start>=0.0015 then return false end
	end
	read_craftable_specials(job.specials,job.state.counts)
	return true
end
--#endregion

scope.upper = upper
scope.gold = gold
scope.find = find
scope.bounds = bounds
scope.read_offer = read_offer
scope.read_specials = read_specials
scope.each_child = each_child
scope.image_src = image_src
scope.read_augment = read_augment
scope.text_of = text_of
scope.item_by_title = item_by_title
scope.ITEM_IDS = ITEM_IDS
end
