return function(scope)
local fight, use, origin, special = scope.fight, scope.use, scope.origin, scope.special
local dist, SILENCED, has, B_UNIT = scope.dist, scope.SILENCED, scope.has, scope.B_UNIT
local TEAM_ENEMY_BIT, B_NO_TARGET, B_POINT, log = scope.TEAM_ENEMY_BIT, scope.B_NO_TARGET, scope.B_POINT, scope.log
local B_TOGGLE, MAGIC_IMMUNE, TEAM_FRIENDLY_BIT, circle_score = scope.B_TOGGLE, scope.MAGIC_IMMUNE, scope.TEAM_FRIENDLY_BIT, scope.circle_score
local B_PASSIVE, B_HIDDEN, B_AOE = scope.B_PASSIVE, scope.B_HIDDEN, scope.B_AOE

-- The passive Shell barrier is not the 1.2 s reflection window.
-- Guard only directed orders, including items, immediately before sending.
function fight.reflecting(hero,target)
	return target and target~=hero and NPC.HasModifier(target,"modifier_dark_carnival_elite_shell_counterspell")
		and hero and Entity.GetTeamNum(hero)~=Entity.GetTeamNum(target)
end

-- A cached target can leave play between selection and the actual order.
function fight.live_target(hero,target)
	if not target or not Entity.IsEntity(target) or not Entity.IsAlive(target) or Entity.IsDormant(target) then return false end
	local st=Enum.ModifierState
	if st.MODIFIER_STATE_OUT_OF_GAME and NPC.HasState(target,st.MODIFIER_STATE_OUT_OF_GAME) then return false end
	if hero and Entity.GetTeamNum(hero)~=Entity.GetTeamNum(target) then
		if (Entity.GetHealth(target) or 0)<=0 or fight.transforming(target) or (st.MODIFIER_STATE_INVULNERABLE and NPC.HasState(target,st.MODIFIER_STATE_INVULNERABLE))
			or (st.MODIFIER_STATE_UNTARGETABLE and NPC.HasState(target,st.MODIFIER_STATE_UNTARGETABLE))
			or (st.MODIFIER_STATE_UNTARGETABLE_ENEMY and NPC.HasState(target,st.MODIFIER_STATE_UNTARGETABLE_ENEMY))
			or fight.reflecting(hero,target) then return false end
	end
	return true
end

-- While retreating, an out-of-range targeted cast is a move order in disguise.
-- Use the ability's actual range before scoring, then recheck the live target.
local function kite_limit(ctx,ab)
	if ctx.tag~="dc_selfplay" or not ctx.kiting or not ab then return end
	local r=Ability.GetCastRange(ab) or 0
	if r>0 then return r+(NPC.GetCastRangeBonus(ctx.hero) or 0) end
end

function fight.kite_unit(ctx,ab,hx,hy,units,range,radius,focus,magic)
	local limit=kite_limit(ctx,ab)
	return fight.best_unit(hx,hy,units,limit and math.min(limit,range) or range,radius,focus,magic,limit~=nil)
end

function fight.target_ready(ctx,ab,target)
	if not fight.live_target(ctx.hero,target) then return false end
	local limit=kite_limit(ctx,ab)
	if limit and Entity.GetTeamNum(ctx.hero)~=Entity.GetTeamNum(target) then
		local x,y=origin(ctx.hero)
		local tx,ty=origin(target)
		if (x-tx)^2+(y-ty)^2>limit*limit then return false end
	end
	return true
end

function fight.target_order(ctx,ab,target)
	if not fight.target_ready(ctx,ab,target) then return false end
	return Ability.CastTarget(ab,target,false,ctx.push==true,true,ctx.tag)
end

--#region Casting
-- One fight snapshot, built once per tick by the caller.
---@class CarnivalFightCtx
---@field kiting? boolean
---@field caster? boolean
---@field trapped? boolean
---@field _ally_done? boolean
---@field _ally_hp? number
---@field _ally_mana? number
---@field _ally_unit? CNPC
---@field hero CHero
---@field player CPlayer
---@field units table[]
---@field focus table|nil
---@field big boolean        a hero, a boss or a crowd is in the fight
---@field hp number          our health share, 0..1
---@field mana number        our mana share, 0..1
---@field tag string         order identifier, so the dodger and the other scripts can tell us apart
---@field push boolean|nil   when true, pushes orders to OnPrepareUnitOrders
---@field min_hits number    how many creeps an AoE has to catch when there is no hero in it

---@param hero CHero
---@param units table[]
---@param focus table|nil
---@param tag string
---@param push boolean|nil
---@return CarnivalFightCtx
function fight.context(hero, units, focus, tag, push)
	local big, heroes = false, 0
	for _, u in ipairs(units) do
		if u.big then big = true end
		if u.hero then heroes = heroes + 1 end
	end
	if #units >= 4 then big = true end
	return {
		hero = hero, player = Players.GetLocal(), units = units, focus = focus, big = big, heroes = heroes,
		hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero)),
		mana = NPC.GetMana(hero) / math.max(1, NPC.GetMaxMana(hero)),
		tag = tag, push = push == true, min_hits = 2,
	}
end

-- an order just sent hasn't started the cooldown yet; don't send it twice
local sent = {}

local sent_sweep=0
local function mark(ability)
	local t=GameRules.GetGameTime()
	if t>=sent_sweep or t<sent_sweep-15 then
		for idx,at in pairs(sent) do if at>t or t-at>15 then sent[idx]=nil end end
		sent_sweep=t+15
	end
	sent[Entity.GetIndex(ability)] = t
end

-- Spells that provide high value even on a single chasing target (wards, mines, persistent AoE zones, active Counter Helix)
-- The neutral slot is shared with other active souvenirs. A speed
-- boost must neither dismount Unicycle nor cast an unrelated item.
function fight.shukuchi(hero,tag,push)
	if not fight.has_relic(hero,"shukuchi") or fight.has_relic(hero,"unicycle")
		or NPC.HasModifier(hero,"modifier_weaver_shukuchi")
		or NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_shukuchi_active")
		or (Enum.ModifierState.MODIFIER_STATE_MUTED and NPC.HasState(hero,Enum.ModifierState.MODIFIER_STATE_MUTED)) then return false end
	local mod=NPC.GetModifier and NPC.GetModifier(hero,"modifier_item_dark_carnival_relic_shukuchi")
	local source=mod and Modifier.GetAbility and Modifier.GetAbility(mod)
	if source and Entity.IsAbility(source) and (Ability.GetCooldown(source) or 0)>0 then return false end
	local name="item_dark_carnival_souvenir_activator"
	local it=NPC.GetItemByIndex(hero,16)
	if not it or Ability.GetName(it)~=name then it=NPC.GetItem(hero,name,false) end
	if not (it and Entity.IsAbility(it) and Ability.GetName(it)==name and Ability.IsCastable(it,NPC.GetMana(hero))) then return false end
	local last=sent[Entity.GetIndex(it)]
	local t=GameRules.GetGameTime()
	if last and t>=last and t-last<4 then return false end
	if Ability.CastNoTarget(it,false,push==true,true,tag)==false then return false end
	mark(it)
	return true
end

local SINGLE_OK = {"plague_ward", "land_mines", "sticky_bomb", "the_calling", "frogstomp", "shrapnel", "ion_shell"}

local function single_ok_spell(ability)
	local name = Ability.GetName(ability) or ""
	for _, kw in ipairs(SINGLE_OK) do
		if name:find(kw, 1, true) then return true end
	end
	return false
end

-- Ability.IsCastable can stay true during Berserk. Item orders are still legal.
function fight.spell_silenced(hero)
	return NPC.HasState(hero,SILENCED) or NPC.HasModifier(hero,"modifier_item_mask_of_madness_berserk")
end

-- Instant item bursts can precede a spell in the same decision. The network
-- mana sample may lag behind accepted orders, or already include the deduction.
function fight.order_mana(hero,ctx)
	local live=NPC.GetMana(hero) or 0
	if ctx and ctx.burst_owner==hero and ctx.burst_at==GameRules.GetGameTime() then
		return math.min(live,ctx.burst_left)
	end
	return live
end

function fight.burst_spent(hero,ctx,item,before)
	local left=math.max(0,before-math.max(0,Ability.GetManaCost(item) or 0))
	ctx.burst_owner,ctx.burst_at,ctx.burst_left=hero,GameRules.GetGameTime(),left
	return math.min(left,NPC.GetMana(hero) or 0)
end

local function ready(hero, ability, ctx)
	if not ability or Ability.GetLevel(ability) <= 0 or Ability.IsHidden(ability)
		or (Ability.IsActivated and Ability.IsActivated(ability)==false) then return false end
	if not (Ability.GetName(ability) or ""):find("^item_") and fight.spell_silenced(hero) then return false end
	local idx = Entity.GetIndex(ability)
	local last = sent[idx]
	if last then
		local dt = GameRules.GetGameTime() - last
		if dt < 0 then
			sent[idx] = nil
		else
			local min_gap = 0.32 + (Ability.GetCastPoint(ability, true) or 0)
			-- Axe's Raging Rotor souvenir requires 5 Counter Helix activations within 2.0s to trigger Flight Frenzy!
			local aname = Ability.GetName(ability) or ""
			if aname:find("counter_helix", 1, true) and fight.has_relic(hero,"raging_rotor") then
				min_gap = 0.14
			end
			if dt < min_gap then
				return false
			end
		end
	end
	return Ability.IsCastable(ability, fight.order_mana(hero,ctx))
end

-- a chakram keeps burning mana until called back; where ours landed
local CHAKRAMS = {
	{"shredder_chakram", "shredder_return_chakram"},
	{"shredder_chakram_2", "shredder_return_chakram_2"},
	{"shredder_twisted_chakram", "shredder_return_twisted_chakram"},
}
local chakram_spot = {}

-- A spell inside attack range can still consume the entire time left
-- before a sidestep. Price turning at the position of the final order.
-- Dedicated escape orders are dispatched by the dodger itself.
local control=use("assets.dc_shared")
local forced={
	axe_culling_blade=true,dazzle_nothl_projection=true,marci_companion_run=true,
	void_spirit_astral_step=true,void_spirit_dissimilate=true,mirana_leap=true,
	ursa_earthshock=true,techies_suicide=true,shredder_timber_chain=true,kez_grappling_claw=true,
	dawnbreaker_fire_wreath=true,dawnbreaker_converge=true,dawnbreaker_solar_guardian=true,
	spirit_breaker_charge_of_darkness=true,spirit_breaker_nether_strike=true,
	troll_warlord_battle_trance=true,snapfire_firesnap_cookie=true,item_fallen_sky=true,
	item_blink=true,item_arcane_blink=true,item_overwhelming_blink=true,item_swift_blink=true,
	item_harpoon=true,item_force_boots=true,item_dc_force_boots=true,
}
function fight.fits_before_dodge(hero,ab,window,pos)
	if not window then return true end
	local cp=Ability.GetCastPoint(ab,false) or Ability.GetCastPoint(ab,true) or 0
	if cp+0.06>window or has(Ability.GetBehavior(ab,false) or 0,128)
		or forced[(Ability.GetName(ab) or ""):gsub("_dc$","")] then return false end
	if not pos then return true end
	local x,y=origin(hero)
	local distance=dist(x,y,pos.x,pos.y)
	if distance<=1 then return true end
	local range=Ability.GetCastRange(ab) or 0
	if range<=0 or distance>range+(NPC.GetCastRangeBonus(hero) or 0)-8 then return false end
	local ok,sec=pcall(NPC.GetTimeToFacePosition or NPC.GetTimeToFace,hero,pos)
	local turn=ok and type(sec)=="number" and sec>=0 and sec or 0.36
	return cp+turn+0.06<=window
end

local function cast_route_ok(tag, ab, pos, caster)
	if tag ~= "dc_selfplay" then return true end
	local hero = caster or Heroes.GetLocal()
	local pending=control.dc_dodger_pending
	if pending and hero and (not caster or caster==Heroes.GetLocal())
		and not fight.fits_before_dodge(hero,ab,type(pending)=="table" and pending.free_window or 0,pos) then return false end
	return hero and use("assets.dc_dodger").can_cast_at(hero, ab, pos)
end

local function cast_point(ability, x, y, ctx)
	local pos = Vector(x, y, Entity.GetAbsOrigin(ctx.hero).z)
	if not cast_route_ok(ctx.tag, ability, pos) then return false end
	local accepted = Ability.CastPosition(ability, pos, false, ctx.push == true, true, ctx.tag)
	if accepted == false then return false end
	local name = Ability.GetName(ability)
	if control.note_blink and fight.ITEMS[name] and fight.ITEMS[name].role=="blink" then
		control.note_blink(ctx.hero,pos)
	end
	if name == "shredder_chakram" or name == "shredder_chakram_2" or name == "shredder_twisted_chakram" then
		local hx, hy = origin(ctx.hero)
		local speed = special(ability, {"speed", "projectile_speed"})
		local radius = special(ability, {"radius", "damage_radius"})
		local flight = dist(hx, hy, x, y) / (speed > 0 and speed or 900)
		local t = GameRules.GetGameTime()
		chakram_spot[name] = {
			owner = ctx.hero, pos = pos, at = t, retry = 0,
			land = t + (Ability.GetCastPoint(ability, false) or 0) + math.min(1.5, flight),
			radius = (radius >= 100 and radius <= 600) and radius or 240,
		}
	end
	mark(ability)
	return true
end

local function cast_vector(ability, sx, sy, ex, ey, ctx)
	local player = ctx.player or Players.GetLocal()
	if not player then return false end
	local hz = Entity.GetAbsOrigin(ctx.hero).z
	local sp, ep = Vector(sx, sy, hz), Vector(ex, ey, hz)
	if not cast_route_ok(ctx.tag, ability, sp) then return false end
	local push = ctx.push == true
	local v_ord = (Enum and Enum.UnitOrder and Enum.UnitOrder.DOTA_UNIT_ORDER_VECTOR_TARGET_POSITION) or 30
	if Player.PrepareUnitOrders(player, v_ord, nil, ep, ability,
		Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, ctx.hero, false, false, push, true, ctx.tag)==false then return false end
	if Player.PrepareUnitOrders(player, Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_POSITION, nil, sp, ability,
		Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, ctx.hero, false, false, push, true, ctx.tag)==false then return false end
	mark(ability)
	return true
end

local function attack_damage(hero)
	return (NPC.GetMinDamage(hero) or 0) + (NPC.GetBonusDamage(hero) or 0)
end

-- Clone/summon spells (Arc Warden Tempest Double, Chaos Knight Phantasm, golems, broodlings…):
-- they are never "precious" — the arena full of creeps is exactly when you want the double out.
local SUMMON_KEYS = {"tempest_double", "phantasm", "summon", "golem", "serpent_ward", "exorcism",
	"call_of_the_wild", "spirit_bear", "broodmother_spider", "familiar", "hound", "warlock_golem", "clone",
	"forge_spirit", "fury_swipes"}
local function clone_spell(ability)
	local n = ability and (Ability.GetName(ability) or ""):lower() or ""
	for _, k in ipairs(SUMMON_KEYS) do
		if n:find(k, 1, true) then return true end
	end
	return false
end

-- Hit points the spell would land on, minus one swing: when a single attack finishes everything
-- it hits, the spell is wasted.
local function hp_in(units, hits_of, hero)
	local total = 0
	for _, u in ipairs(units) do
		if hits_of(u) then total = total + (u.big and math.huge or u.hp) end
	end
	return total - attack_damage(hero) * 1.2
end

-- Unified balanced combat tuning (survival-first kiting + decisive ult usage on real packs/bosses).
local function precious(ability)
	if clone_spell(ability) then return false end
	if Ability.IsUltimate(ability) then return true end
	return (Ability.GetCooldownLength(ability) or 0) >= 30
end

local function precious_ok(ctx)
	local heavy = 0
	for _, u in ipairs(ctx.units or {}) do
		if u.big or u.hero then return true end
		if (u.hits_to_kill or 99) > 2.2 then heavy = heavy + 1 end
	end
	return heavy >= 4 or #(ctx.units or {}) >= 6
end

-- An AoE is worth it when it catches a hero or boss, enough creeps, or 1 meaningful target for short-CD spam.
-- Strong AoE ultimates / long-CD spells (precious) NEVER fire into 1 lone normal creep!
local function worth(score, hits, ctx, ability)
	if ability and clone_spell(ability) then return #ctx.units >= 1 end
	if hits <= 0 then return false end
	if ability and precious(ability) then
		if not precious_ok(ctx) then return false end
		-- 1 target inside AoE: ONLY if it's a boss or enemy hero (weight >= 3.0), never a single normal creep!
		if hits == 1 then
			return score >= 3.0
		end
		-- 2 targets inside AoE: only if a boss/hero is included (score >= 3.5)
		if hits == 2 then
			return score >= 3.5
		end
		return hits >= 3
	end
	local cd = (ability and Ability.GetCooldownLength(ability)) or 0
	if cd > 14 then
		-- Medium-CD AoE (15..29s): require 2+ targets or a boss/hero
		return hits >= 2 or score >= 2.8
	end
	if score >= 3 then return true end
	if hits >= ctx.min_hits then return true end
	if ability and not Ability.IsUltimate(ability) then
		if single_ok_spell(ability) and (ctx.mana >= 0.18 or (Ability.GetManaCost(ability) or 0) <= 0) then return true end
		if cd <= 14 and (ctx.mana >= 0.35 or (ctx.kiting and ctx.mana >= 0.25)) and score >= 1 then
			return true
		end
	end
	return false
end


-- In a big fight, don't spend the mana a ready ultimate needs on something smaller.
local function leaves_ult_mana(hero, ability, ctx)
	if not ctx.big then return true end
	for i = 0, 15 do
		local ult = NPC.GetAbilityByIndex(hero, i)
		if ult and ult~=ability and scope.hb.valid_ab(ult) and Ability.IsUltimate(ult)
			and Ability.GetLevel(ult)>0 and not Ability.IsHidden(ult) and Ability.GetCooldown(ult)<3
			and (not Ability.IsActivated or Ability.IsActivated(ult)~=false)
			and (not ctx.enabled or ctx.enabled(ult)) then
			if fight.order_mana(hero,ctx) - (Ability.GetManaCost(ability) or 0) < (Ability.GetManaCost(ult) or 0) then return false end
		end
	end
	return true
end

local function fighting_range(ctx)
	return NPC.GetAttackRange(ctx.hero) + NPC.GetAttackRangeBonus(ctx.hero) + 250
end

-- Is this worth a spell at all, given who it lands on?
local function spell_worth(ability, ctx, score, burn)
	if clone_spell(ability) then return true end
	if precious(ability) and not precious_ok(ctx) then return false end
	if burn <= 0 then return false end
	return leaves_ult_mana(ctx.hero, ability, ctx)
end

-- Cast one hero spell the best way it can be used right now. True when an order went out.

---@param ctx CarnivalFightCtx
---@return number?, number?, CNPC?
local function ally_stats(ctx)
	if ctx._ally_done then return ctx._ally_hp, ctx._ally_mana, ctx._ally_unit end
	ctx._ally_done = true
	local hero = ctx.hero
	local hx, hy = origin(hero)
	local min_hp, min_mp, hurt_u = 1, 1, nil
	local team = Entity.GetTeamNum(hero)
	local near = Heroes.InRadius(Vector(hx, hy, 0), 1150, team, Enum.TeamType.TEAM_FRIEND, true, true)
	for _, u in ipairs(near or {}) do
		if u ~= hero and Entity.IsAlive(u) and not NPC.IsIllusion(u) and not fight.is_double(u) then
			local uhp = Entity.GetHealth(u) / math.max(1, Entity.GetMaxHealth(u))
			if uhp < min_hp then min_hp, hurt_u = uhp, u end
			local mxm = NPC.GetMaxMana(u)
			if mxm and mxm > 0 then
				local ump = NPC.GetMana(u) / mxm
				if ump < min_mp then min_mp = ump end
			end
		end
	end
	ctx._ally_hp, ctx._ally_mana, ctx._ally_unit = min_hp, min_mp, hurt_u
	return min_hp, min_mp, hurt_u
end

-- Ion Shell («щиток») bookkeeping: never dump the carrier buff on creeps, and never
-- re-shell a friendly we covered in the last ~18s. Game time resets between matches, so the
-- table re-arms itself whenever the clock jumps backwards.
local shell_mem = {self_at = -99, ally = {}, last_seen = 0}

-- Ground cast range (including range bonuses) is not the damage radius.
-- Require contact now and at impact; never aim past a nearby valid unit.
function fight.contact_targets(ab, units, hx, hy, fallback)
	local r = special(ab, {"radius", "whirling_radius", "rebuke_radius"})
	if r < 100 or r > 1000 then r = fallback end
	local limit = (r - 18) ^ 2
	local lead = math.min(0.55, (Ability.GetCastPoint(ab, false) or 0) + 0.06)
	local hits, score = {}, 0
	for _, u in ipairs(units) do
		if u.visible ~= false and not u.decoy and not u.attack_only then
			local dx, dy = u.x - hx, u.y - hy
			local px, py = dx + (u.vx or 0) * lead, dy + (u.vy or 0) * lead
			if dx*dx + dy*dy <= limit and px*px + py*py <= limit then
				hits[#hits+1] = u
				score = score + (u.weight or 1)
			end
		end
	end
	return #hits, score, hits
end

function fight.cast_spell(ability, ctx)
	if ctx.rejected and ctx.rejected[ability] then return false end
	local hero = ctx.hero
	if not ready(hero, ability,ctx) or NPC.HasState(hero, SILENCED) or #ctx.units == 0 then return false end
	if (ctx.boss_fight or ctx.free_window) and not fight.cast_window(ability,ctx) then return false end
	-- Timbersaw Chakrams are owned strictly by hb.timber (never bypassed by generic caster or dodge_cast)
	local ab_nm_chk = Ability.GetName(ability) or ""
	if (ab_nm_chk=="kunkka_tidal_wave" or ab_nm_chk=="kunkka_tidal_wave_dc") and fight.kunkka_wave_blocked(hero) then return false end
	if ab_nm_chk:match("^kunkka_") and (fight.managed_spell(ab_nm_chk) or fight.ship_pending(ctx.hero,ctx.tag)) then return false end
	if ctx.tag == "dc_selfplay" and (fight.managed_spell(ab_nm_chk) or fight.hold_damage(ability,ctx)) then return false end
	-- Dedicated brains already checked these. Generic line/ground scoring
	-- can otherwise cast past the cone, even during dodge_cast.
	if ctx.tag=="dc_selfplay" and (ab_nm_chk:match("^snapfire_firesnap_cookie") or ab_nm_chk:match("^snapfire_lil_shredder")) then return false end
	if ab_nm_chk == "snapfire_scatterblast" or ab_nm_chk == "snapfire_scatterblast_dc"
		or ab_nm_chk == "snapfire_mortimer_kisses" or ab_nm_chk == "snapfire_mortimer_kisses_dc"
		or ab_nm_chk == "mars_gods_rebuke" or ab_nm_chk == "mars_gods_rebuke_dc"
		or ab_nm_chk == "shredder_timber_chain" or ab_nm_chk == "shredder_timber_chain_dc"
		or ab_nm_chk == "shredder_whirling_death" or ab_nm_chk == "shredder_whirling_death_dc"
		or ab_nm_chk == "sniper_shrapnel" or ab_nm_chk == "sniper_shrapnel_dc"
		or ab_nm_chk == "sniper_assassinate" or ab_nm_chk == "sniper_assassinate_dc"
		or ab_nm_chk == "crystal_maiden_freezing_field" or ab_nm_chk == "crystal_maiden_freezing_field_dc"
		or ab_nm_chk == "crystal_maiden_brilliance_aura_dc"
		or ab_nm_chk == "axe_counter_helix" or ab_nm_chk == "axe_counter_helix_dc"
		or ab_nm_chk == "legion_commander_overwhelming_odds" or ab_nm_chk == "legion_commander_overwhelming_odds_dc"
		or ab_nm_chk == "legion_commander_press_the_attack" or ab_nm_chk == "legion_commander_press_the_attack_dc"
		or ab_nm_chk == "legion_commander_gladiators_unite" or ab_nm_chk == "legion_commander_gladiators_unite_dc"
		or ab_nm_chk == "legion_commander_duel" then return false end
	if ab_nm_chk == "shredder_chakram" or ab_nm_chk == "shredder_chakram_2" or ab_nm_chk == "shredder_twisted_chakram" then
		return false
	end
	local info = fight.spell_info(ability)
	if not info and Ability.IsUltimate(ability) then
		-- A unit/no-target ult whose behavior we cannot classify (e.g. Legion Commander's Duel,
		-- Venomancer's noxious_plague when the AoE radius special is unreadable) must still be
		-- castable — silently never firing is the reported bug. Rebuild a sane shape instead.
		local b = (Ability.GetBehavior and (Ability.GetBehavior(ability, true) or Ability.GetBehavior(ability, false))) or 0
		local team = (Ability.GetTargetTeam and Ability.GetTargetTeam(ability)) or 0
		local base = {radius = 300, width = 0, length = 0, speed = 0,
			delay = (Ability.GetCastPoint and Ability.GetCastPoint(ability, false)) or 0,
			range = (Ability.GetCastRange and Ability.GetCastRange(ability)) or 0}
		if has(b, B_UNIT) then
			base.kind = has(team, TEAM_ENEMY_BIT) and "unit" or "self"
		elseif has(b, B_NO_TARGET) then
			base.kind = "around"
		elseif has(b, B_POINT) then
			base.kind = "ground"
		end
		if base.kind then
			log("ult fallback:", Ability.GetName(ability), "=>", base.kind)
			info = base
		end
	end
	if not info then return false end
	if ctx.max_cast_point and (info.delay or 0) > ctx.max_cast_point then return false end
	local hx, hy = origin(hero)
	local range = info.range + NPC.GetCastRangeBonus(hero)
	local units = ctx.units

	if info.kind == "save" then
		local ab_nm = (Ability.GetName(ability) or ""):lower()
		local beh = Ability.GetBehavior(ability, false) or Ability.GetBehavior(ability) or 0
		local near = fight.nearest(hx, hy, units)
		local near_d = near and dist(hx, hy, near.x, near.y) or 99999
		local ahp, _, au = ally_stats(ctx)
		if has(beh, B_TOGGLE) then
			local is_on = Ability.GetToggleState(ability)
			if not is_on and ctx.mana >= 0.12 and (ctx.hp < 0.72 or (au and ahp < 0.72)) then
				if Ability.Toggle(ability, false, ctx.push == true, true, ctx.tag)==false then return false end
				mark(ability)
				return true
			elseif is_on and ((ctx.hp > 0.92 and ahp > 0.90) or ctx.mana < 0.08) then
				if Ability.Toggle(ability, false, ctx.push == true, true, ctx.tag)==false then return false end
				mark(ability)
				return true
			end
			return false
		elseif has(beh, B_NO_TARGET) and not has(beh, B_UNIT) then
			local ok_cast = false
			if ab_nm:find("time_lapse", 1, true) then
				ok_cast = ctx.hp <= 0.36 and near_d <= 950
			elseif ab_nm:find("shadow_dance", 1, true) then
				ok_cast = near_d <= 950 and (ctx.hp <= 0.45 or (ctx.big and ctx.hp <= 0.60 and near_d <= 450))
			elseif ab_nm:find("windrun", 1, true) then
				ok_cast = near_d <= 950 and (ctx.hp <= 0.68 or ctx.kiting or near_d <= 380)
			elseif ab_nm:find("resonant_pulse", 1, true) then
				ok_cast = near_d <= 520 and (ctx.hp <= 0.78 or #units >= 2 or ctx.big)
			elseif ab_nm:find("blade_fury", 1, true) then
				ok_cast = not NPC.HasState(hero, MAGIC_IMMUNE)
					and ((ctx.hp <= 0.45 and near_d <= 950) or (near_d <= 280 and (#units >= 3 or ctx.big)))
			else
				ok_cast = near_d <= 950 and (ctx.hp <= 0.48 or (ctx.big and near_d <= 650))
			end
			if ok_cast then
				if Ability.CastNoTarget(ability, false, ctx.push == true, true, ctx.tag)==false then return false end
				mark(ability)
				return true
			end
			return false
		elseif has(beh, B_POINT) and not has(beh, B_UNIT) then
			if ab_nm:find("solar_guardian", 1, true) then
				return fight.solar_guardian(hero,ability,ctx)
			end
			if ctx.hp <= 0.58 and near_d <= 950 then
				return cast_point(ability, hx, hy, ctx)
			end
			if au and ahp <= 0.55 then
				local ap = Entity.GetAbsOrigin(au)
				if range <= 0 or dist(hx, hy, ap.x, ap.y) <= range + 60 then
					return cast_point(ability, ap.x, ap.y, ctx)
				end
			end
			return false
		end
		local hard_save = ab_nm:find("shallow_grave", 1, true) or ab_nm:find("false_promise", 1, true)
			or ab_nm:find("cold_embrace", 1, true)
		if hard_save and ctx.tag == "dc_selfplay" and not ctx.dodge_only and not ab_nm:find("cold_embrace", 1, true) then return false end
		local self_thr = hard_save and 0.32 or (ab_nm:find("shadow_wave", 1, true) and 0.68 or 0.62)
		local ally_thr = hard_save and 0.32 or (ab_nm:find("shadow_wave", 1, true) and 0.65 or 0.58)
		local is_bodyguard = ab_nm:find("bodyguard", 1, true) ~= nil
		local is_surge = ab_nm:find("surge", 1, true) ~= nil
		if is_bodyguard then
			if au then
				local ap = Entity.GetAbsOrigin(au)
				if (range <= 0 or dist(hx, hy, ap.x, ap.y) <= range + 60) and (ahp <= 0.78 or ctx.big) then
					if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(au)) then return false end
					if fight.target_order(ctx,ability,au)==false then return false end
					mark(ability)
					return true
				end
			end
			if ctx.hp <= self_thr and near_d <= 950 then
				if fight.target_order(ctx,ability,hero)==false then return false end
				mark(ability)
				return true
			end
			return false
		end
		if (ctx.hp <= self_thr or (is_surge and ctx.kiting)) and near_d <= 950 then
			if fight.target_order(ctx,ability,hero)==false then return false end
			mark(ability)
			return true
		end
		if au and ahp <= ally_thr then
			local ap = Entity.GetAbsOrigin(au)
			if range <= 0 or dist(hx, hy, ap.x, ap.y) <= range + 80 then
				if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(au)) then return false end
				if fight.target_order(ctx,ability,au)==false then return false end
				mark(ability)
				return true
			end
		end
		return false
	elseif info.kind == "chakra" then
		-- KotL Chakra Magic: self-cast for cooldown reduction & mana battery, or top off a mana-starved ally
		local self_need = ctx.mana < 0.78
		if not self_need then
			for i = 0, 5 do
				local oab = NPC.GetAbilityByIndex(hero, i)
				if oab and oab ~= ability and Ability.GetLevel(oab) > 0 and not Ability.IsHidden(oab) then
					local ocd = Ability.GetCooldown(oab) or 0
					if ocd > 1.5 and not Ability.IsUltimate(oab) then self_need = true; break end
				end
			end
		end
		local tgt = self_need and hero or nil
		if not tgt then
			local team = Entity.GetTeamNum(hero)
			local ok_r, allies = pcall(Heroes.InRadius, Vector(hx, hy, 0), math.max(range, 900) + 60, team, Enum.TeamType.TEAM_FRIEND, true, true)
			local best_mp = 0.55
			if ok_r and type(allies) == "table" then
				for _, a in ipairs(allies) do
					if a ~= hero and Entity.IsAlive(a) and not NPC.IsIllusion(a) and not fight.is_double(a) then
						local mx = NPC.GetMaxMana(a) or 0
						if mx > 0 then
							local mp = (NPC.GetMana(a) or 0) / mx
							if mp < best_mp then best_mp, tgt = mp, a end
						end
					end
				end
			end
		end
		if not tgt then return false end
		if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(tgt)) then return false end
		if fight.target_order(ctx,ability,tgt)==false then return false end
		mark(ability)
		return true
	elseif info.kind == "edict" then
		-- Dark Carnival Oracle Fate's Edict is FRIENDLY-ONLY (damage reduction shield + Purifying Flames self-dmg reduction!)
		local tteam = Ability.GetTargetTeam(ability) or 0
		if has(tteam, TEAM_FRIENDLY_BIT) and not has(tteam, TEAM_ENEMY_BIT) then
			local ahp, _, au = ally_stats(ctx)
			local near = fight.nearest(hx, hy, units)
			local near_d = near and dist(hx, hy, near.x, near.y) or 99999
			local tgt = nil
			if au and ahp < 0.72 and ahp <= ctx.hp + 0.08 then
				local ap = Entity.GetAbsOrigin(au)
				if range <= 0 or dist(hx, hy, ap.x, ap.y) <= range + 60 then tgt = au end
			end
			if not tgt and (ctx.hp < 0.74 or (near_d <= 480 and (ctx.big or #units >= 2))) then
				tgt = hero
			end
			if not tgt then return false end
			if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(tgt)) then return false end
			if fight.target_order(ctx,ability,tgt)==false then return false end
			mark(ability)
			return true
		end
		-- Vanilla fallback if ever enemy-targetable
		local u = fight.kite_unit(ctx, ability, hx, hy, units, math.max(range, 850), 0, ctx.focus, true)
		if not u or not (u.big or u.hero or u.hp > 600) then return false end
		if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(u.npc)) then return false end
		if fight.target_order(ctx,ability,u.npc)==false then return false end
		mark(ability)
		return true
	elseif info.kind == "self_point" then
		-- Friendly / self-area POINT spells (Arc Warden Magnetic Field / Summon Runes / Tempest Double, Dazzle Nothl Projection)
		local near = fight.nearest(hx, hy, units)
		local reach = math.max(fighting_range(ctx), 950)
		if not near or dist(hx, hy, near.x, near.y) > reach then return false end
		local ab_nm = (Ability.GetName(ability) or ""):lower()
		if ab_nm:find("magnetic_field",1,true) then
			return scope.hb.aw_main_field(hero,scope.hb.aw_find_clones(hero)[1],units,ability,ctx,GameRules.GetGameTime())
		end
		if ab_nm:find("nothl_projection", 1, true) and not (ctx.big or #units >= 3 or ctx.hp < 0.55) then
			return false
		end
		local off = info.self_offset or 0
		local px, py = hx, hy
		if off > 0 then
			local dx, dy = near.x - hx, near.y - hy
			local dl = math.sqrt(dx * dx + dy * dy)
			if dl > 1 then
				-- Tempest Double spawns slightly behind/beside; Runes/Nothl spawn slightly in front
				local dir = ab_nm:find("tempest_double", 1, true) and -1 or 1
				px, py = hx + (dx / dl) * off * dir, hy + (dy / dl) * off * dir
			end
		end
		return cast_point(ability, px, py, ctx)
	elseif info.kind == "take_aim" then
        -- Only the Sniper controller can opt into this self-slow. Do not retry
        -- it in the generic fallback after a movement or safety veto.
        return false
    elseif info.kind == "focusfire" then
		-- Windranger Focus Fire + Scattering Prism souvenir (self-cast Whirlwind AoE!)
		local tteam = Ability.GetTargetTeam(ability) or 0
		local can_whirl = has(tteam, TEAM_FRIENDLY_BIT) or NPC.HasModifier(hero, "modifier_item_dark_carnival_relic_scattering_prism")
		if can_whirl and #units >= 3 and not (ctx.focus and ctx.focus.big and #units <= 2) then
			local near = fight.nearest(hx, hy, units)
			if near and dist(hx, hy, near.x, near.y) <= fighting_range(ctx) + 120 then
				if fight.target_order(ctx,ability,hero)==false then return false end
				mark(ability)
				return true
			end
		end
		local u = fight.kite_unit(ctx, ability, hx, hy, units, math.max(range, 600), 0, ctx.focus, false)
		if not u or (not u.big and not u.hero and (u.hp or 0) < attack_damage(hero) * 3.0) then return false end
		if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(u.npc)) then return false end
		if fight.target_order(ctx,ability,u.npc)==false then return false end
		mark(ability)
		return true
	elseif info.kind == "vector" then
		-- Generic vector-targeted spells (Wall of Replica, Void Spirit Aether Remnant, WR Gale Force, Muerta Dead Shot)
		local ab_nm = (Ability.GetName(ability) or ""):lower()
		local eff_rng = math.max(range, 700)
		local x, y, score, hits = fight.best_circle(hx, hy, units, math.max(info.radius, 260), eff_rng, info.delay, ctx.focus)
		if not x or not worth(score, hits, ctx, ability) then return false end
		if not spell_worth(ability, ctx, score, math.huge) then return false end
		local dx, dy = x - hx, y - hy
		local dl = math.sqrt(dx * dx + dy * dy)
		if dl < 1 then dx, dy, dl = 1, 0, 1 end
		local nx, ny = dx / dl, dy / dl
		local sx, sy, ex, ey = x, y, x + nx * 400, y + ny * 400
		if ab_nm:find("wall_of_replica", 1, true) then
			-- Perpendicular wall across the enemy cluster
			ex, ey = x - ny * 450, y + nx * 450
		elseif ab_nm:find("aether_remnant", 1, true) then
			-- Place slightly in front of cluster facing directly through enemies
			sx, sy = x - nx * 130, y - ny * 130
			ex, ey = x + nx * 350, y + ny * 350
		elseif ab_nm:find("gale_force", 1, true) then
			-- Push enemies AWAY from hero/allies!
			ex, ey = x + nx * 500, y + ny * 500
		end
		return cast_vector(ability, sx, sy, ex, ey, ctx)
	elseif info.kind == "flames" then
		-- Oracle Purifying Flames: heal False-Promised or hurt ally, else nuke focus/boss/killable enemy
		local team = Entity.GetTeamNum(hero)
		local ok_r, allies = pcall(Heroes.InRadius, Vector(hx, hy, 0), math.max(range, 850) + 60, team, Enum.TeamType.TEAM_FRIEND, true, true)
		local heal_t, heal_p = nil, 0.45
		if ok_r and type(allies) == "table" then
			for _, a in ipairs(allies) do
				if Entity.IsAlive(a) and not NPC.IsIllusion(a) and not fight.is_double(a) then
					local ahp = Entity.GetHealth(a) / math.max(1, Entity.GetMaxHealth(a))
					if NPC.HasModifier(a, "modifier_oracle_false_promise") or NPC.HasModifier(a, "modifier_oracle_false_promise_timer") then
						heal_t = a; break
					elseif ahp < heal_p then
						heal_p, heal_t = ahp, a
					end
				end
			end
		end
		if heal_t then
			if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(heal_t)) then return false end
			if fight.target_order(ctx,ability,heal_t)==false then return false end
			mark(ability)
			return true
		end
		local u = fight.kite_unit(ctx, ability, hx, hy, units, math.max(range, 850), 0, ctx.focus, true)
		if not u then return false end
		if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(u.npc)) then return false end
		if fight.target_order(ctx,ability,u.npc)==false then return false end
		mark(ability)
		return true
	elseif info.kind == "shell" then
		-- Ion Shell & Bex Eldritch Grasp: never on creeps; ride whichever friendly hero has the most enemies nearby.
		local t = GameRules.GetGameTime()
		if (shell_mem.last_seen or 0) > t + 30 then shell_mem.self_at, shell_mem.ally = -99, {} end
		shell_mem.last_seen = t
		local shell_cd = info.shell_cd or 18
		local function enemies_around(px, py)
			local n = 0
			for _, u in ipairs(units) do
				if dist(px, py, u.x, u.y) <= 340 then n = n + 1 end
			end
			return n
		end
		local best, best_n = nil, -1
		if (t - (shell_mem.self_at or -99)) >= shell_cd then
			best, best_n = hero, enemies_around(hx, hy)
		end
		local team = Entity.GetTeamNum(hero)
		local ok_r, allies = pcall(Heroes.InRadius, Vector(hx, hy, 0), math.max(range, 820), team, Enum.TeamType.TEAM_FRIEND, true, true)
		if ok_r and type(allies) == "table" then
			for _, a in ipairs(allies) do
				if a ~= hero and Entity.IsAlive(a) and not NPC.IsIllusion(a) then
					local ai = Entity.GetIndex(a)
					if (t - (shell_mem.ally[ai] or -99)) >= shell_cd then
						local ap = Entity.GetAbsOrigin(a)
						local n = enemies_around(ap.x, ap.y)
						if n > best_n then best, best_n = a, n end
					end
				end
			end
		end
		if not best or (shell_cd <= 10 and best_n <= 0 and not ctx.big) then return false end
		if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(best)) then return false end
		if fight.target_order(ctx,ability,best)==false then return false end
		mark(ability)
		if best == hero then
			shell_mem.self_at = t
		else
			shell_mem.ally[Entity.GetIndex(best)] = t
			for k, v in pairs(shell_mem.ally) do if t - v > 30 then shell_mem.ally[k] = nil end end
		end
		return true
	elseif info.kind == "toggle" then
		if Ability.GetToggleState(ability) then return false end
		if Ability.Toggle(ability, false, ctx.push == true, true, ctx.tag)==false then return false end
		mark(ability)
		return true
	elseif info.kind == "buff" or info.kind == "self" then
		-- self buffs (Croak, Ion Shell, Surge, Press the Attack, Scurry...) fire while kiting/casting too, not only in melee range
		local near = fight.nearest(hx, hy, units)
		local reach = math.max(fighting_range(ctx), range, (ctx.kiting or ctx.caster) and 920 or 650)
		if not near or dist(hx, hy, near.x, near.y) > reach then return false end
		local burn = hp_in(units, function(u) return dist(hx, hy, u.x, u.y) <= math.max(920, reach) end, hero)
		local need_n = (clone_spell(ability) or ctx.kiting or ctx.hp < 0.65 or (ctx.caster and ctx.mana >= 0.4)) and 1 or 2
		if not (ctx.big or #units >= need_n) or not spell_worth(ability, ctx, near.weight, burn) then return false end
		if info.kind == "self" then
			-- unit-friendly spells go to the teammate in real trouble when we are clearly healthier
			-- (Surge on the fleeing ally, Press the Attack on the burning carry), else on us
			local tgt = hero
			local ahp, _, au = ally_stats(ctx)
			if au then
				local ap = Entity.GetAbsOrigin(au)
				local d = dist(hx, hy, ap.x, ap.y)
				if ahp < 0.60 and ctx.hp > ahp + 0.25 and (range <= 0 or d <= range + 80) then tgt = au end
			end
			if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(tgt)) then return false end
			if fight.target_order(ctx,ability,tgt)==false then return false end
			mark(ability)
		else
			if Ability.CastNoTarget(ability, false, ctx.push == true, true, ctx.tag)==false then return false end
			mark(ability)
		end
		return true
	elseif info.kind == "around" then
		if info.radius > 0 and info.radius <= 500
			and fight.contact_targets(ability, units, hx, hy, info.radius) == 0 then return false end
		local ab_nm = (Ability.GetName(ability) or ""):lower()
		-- Don't start channeling Freezing Field at critical HP without BKB
		if ab_nm:find("freezing_field", 1, true) and ctx.hp < 0.34 and not NPC.HasState(hero, MAGIC_IMMUNE) then
			return false
		end
		local score, hits = circle_score(units, hx, hy, info.radius, info.delay)
		local burn = hp_in(units, function(u) return dist(hx, hy, u.x, u.y) <= info.radius end, hero)
		if not worth(score, hits, ctx, ability) or not spell_worth(ability, ctx, score, burn) then return false end
		if Ability.CastNoTarget(ability, false, ctx.push == true, true, ctx.tag)==false then return false end
		mark(ability)
		return true
	elseif info.kind == "unit" then
		local u = fight.kite_unit(ctx, ability, hx, hy, units, math.max(range, 150), info.radius, ctx.focus, true)
		if not u then return false end
		-- Never waste a single-target ultimate (Laguna, Finger, Assassinate, Nether Strike, Omni Slash...) on a low-HP trash creep!
		if precious(ability) and not u.big and not u.hero and (u.hp or 0) < attack_damage(hero) * 2.5 then
			return false
		end
		local score, burn = u.weight, hp_in({u}, function() return true end, hero)
		if info.radius > 0 then
			score = circle_score(units, u.x, u.y, info.radius, 0)
			burn = hp_in(units, function(o) return dist(u.x, u.y, o.x, o.y) <= info.radius end, hero)
		end
		if not spell_worth(ability, ctx, score, burn) then return false end
		if not cast_route_ok(ctx.tag, ability, Entity.GetAbsOrigin(u.npc)) then return false end
		if fight.target_order(ctx,ability,u.npc)==false then return false end
		mark(ability)
		return true
	elseif info.kind == "ground" then
		local radius = math.max(info.radius, 150)
		local x, y, score, hits = fight.best_circle(hx, hy, units, radius, math.max(range, 200), info.delay, ctx.focus)
		if not x or not worth(score, hits, ctx, ability) then return false end
		local burn = hp_in(units, function(u) return dist(x, y, u.x, u.y) <= radius end, hero)
		if not single_ok_spell(ability) and not spell_worth(ability, ctx, score, burn) then return false end
		if single_ok_spell(ability) and not leaves_ult_mana(hero, ability, ctx) then return false end
		return cast_point(ability, x, y, ctx)
	elseif info.kind == "line" then
		local x, y, score, hits = fight.best_line(hx, hy, units, info.width, info.length, info.speed, info.delay, ctx.focus)
		if not x or not worth(score, hits, ctx, ability) then return false end
		if not spell_worth(ability, ctx, score, math.huge) then return false end
		return cast_point(ability, x, y, ctx)
	end
	return false
end

-- Never auto-infer these utility/stat-switch/consumable/mobility items when absent from fight.ITEMS
local AUTO_ITEM_SKIP = {
	item_tpscroll = true, item_travel_boots = true, item_travel_boots_2 = true,
	item_power_treads = true, item_vambrace = true, item_dc_vambrace = true,
	item_quelling_blade = true, item_bfury = true, item_branches = true, item_ironwood_tree = true, item_dc_ironwood_tree = true,
	item_ward_observer = true, item_ward_sentry = true, item_ward_dispenser = true,
	item_smoke_of_deceit = true, item_dust = true, item_gem = true, item_rapier = true, item_aegis = true,
	item_tango = true, item_tango_single = true, item_shadow_amulet = true, item_radiance = true,
	item_force_staff = true, item_hurricane_pike = true, item_sphere = true,
	item_moon_shard = true, item_ultimate_scepter = true, item_ultimate_scepter_roshan = true,
	item_aghanims_shard = true, item_aghanims_shard_roshan = true,
	item_courier = true, item_flying_courier = true, item_tome_of_knowledge = true,
	item_helm_of_the_dominator = true, item_helm_of_the_overlord = true,
	item_ofrenda_shovel = true, item_ofrenda_pledge = true, item_dc_unknown_antique = true,
	item_dark_carnival_souvenir_activator = true,
}

local function item_charges(item)
	local ok, v = pcall(Entity.GetField, item, "m_iCurrentCharges")
	if ok and type(v) == "number" then return v end
	return 0
end

local function item_cd_len(item)
	if Ability.GetCooldownLength then
		local ok, v = pcall(Ability.GetCooldownLength, item)
		if ok and type(v) == "number" and v > 0 then return v end
	end
	return Ability.GetLevelSpecialValueFor(item, "AbilityCooldown", 1) or 0
end

local function item_is_active(item)
	if not item then return false end
	if Ability.IsPassive and Ability.IsPassive(item) then return false end
	if Ability.IsHidden and Ability.IsHidden(item) then return false end
	if Ability.IsActivated and not Ability.IsActivated(item) then return false end
	local beh = Ability.GetBehavior(item, true) or 0
	if has(beh, B_PASSIVE) or has(beh, B_HIDDEN) then return false end
	return true, beh
end

-- Returns explicit spec from fight.ITEMS, or safely infers a buff/ground spec for unknown active mode items.
function fight.item_spec(item)
	if not item then return nil end
	local name = Ability.GetName(item)
	if not name or name == "" then return nil end
	local spec = fight.ITEMS[name]
	if spec then return spec, name end
	local idx = Entity.GetIndex(item)
	local now_c = os.clock()
	local ic = fight._ispec
	if ic and now_c>=(fight._ispec_next or 0) then
		fight._ispec_next=now_c+3
		for id,e in pairs(ic) do if e.until_t<=now_c then ic[id]=nil end end
	end
	if ic then
		local hit = ic[idx]
		if hit and hit.name == name and now_c < hit.until_t then
			return hit.spec or nil, name
		end
	else
		ic = {}
		fight._ispec = ic
	end
	if AUTO_ITEM_SKIP[name] or name:find("^item_recipe_") or name:find("^item_dark_carnival_affix_")
		or name:find("^item_dark_carnival_relic_") or name:find("_tome$") then
		ic[idx] = {name = name, until_t = now_c + 2.0, spec = false}
		return nil, name
	end
	local active, beh = item_is_active(item)
	if not active or has(beh, B_TOGGLE) then
		ic[idx] = {name = name, until_t = now_c + 0.5, spec = false}
		return nil, name
	end
	-- Require a real cooldown (>= 3s) so stat-switches or zero-cd toys are never spammed
	if item_cd_len(item) < 3 then
		ic[idx] = {name = name, until_t = now_c + 0.5, spec = false}
		return nil, name
	end
	---@type table|false
	local res = false
	if has(beh, B_NO_TARGET) then
		res = {role = "buff", when = "danger", auto = true}
	elseif has(beh, B_POINT) and has(beh, B_AOE) then
		res = {role = "ground", when = "big", auto = true}
	end
	ic[idx] = {name = name, until_t = now_c + 0.5, spec = res}
	return res or nil, name
end

-- Lazily compute lowest living ally HP/mana within 1150u once per CarnivalFightCtx (shared by heals/auras)
-- Extra charges can remain castable while the previous active is still running.
-- Passive stats and aura modifiers must not block a first use.
local bearing={"modifier_item_boots_of_bearing_active","modifier_item_ancient_janggo_active","modifier_item_dc_boots_of_bearing_active"}
local active_alias={
	item_boots_of_bearing=bearing,item_dc_boots_of_bearing=bearing,item_ancient_janggo=bearing,
	item_bloodstone={"modifier_item_bloodstone_active","modifier_item_bloodstone_bloodpact"},
	item_pipe={"modifier_item_pipe_barrier"},item_crimson_guard={"modifier_item_crimson_guard_extra"},
	item_satanic={"modifier_item_satanic_unholy"},item_black_king_bar={"modifier_black_king_bar_immune"},
	item_ghost={"modifier_ghost_state"},item_mask_of_madness={"modifier_item_mask_of_madness_berserk"},
	item_mjollnir={"modifier_item_mjollnir_static","modifier_item_mjollnir_static_charge"},
    item_slippers_of_the_abyss={"modifier_item_slippers_of_the_abyss_berserk","modifier_item_slippers_of_the_abyss_sprint"},
    item_blade_mail={"modifier_item_blade_mail_reflect"},
	item_lotus_orb={"modifier_item_lotus_orb_active"},item_glimmer_cape={"modifier_item_glimmer_cape_fade"},
}
active_alias.item_dc_mjollnir=active_alias.item_mjollnir
active_alias.item_dc_slippers_of_the_abyss=active_alias.item_slippers_of_the_abyss
local effects={}
local last_owner,last_time
function fight.item_buff_active(owner,item)
	local name=Ability.GetName(item)
	if not name or not name:find("^item_") then return false end
	local spec=fight.ITEMS[name]
	if spec and spec.skip_mod and NPC.HasModifier(owner,spec.skip_mod) then return true end
	if spec and spec.role~="self" and spec.role~="buff" and spec.role~="heal" and not active_alias[name] then return false end
	if NPC.HasModifier(owner,"modifier_"..name.."_active") then return true end
	local aliases=active_alias[name]
	if aliases then
		for _,mod in ipairs(aliases) do if NPC.HasModifier(owner,mod) then return true end end
	end
	-- Custom items may use unrelated effect names. Share one snapshot across slots this tick.
	if not (NPC.GetModifiers and Modifier and Modifier.GetAbility and Modifier.GetDuration) then return false end
	local now=GameRules.GetGameTime()
	if last_owner~=owner or last_time~=now then
		last_owner,last_time=owner,now
		for k in pairs(effects) do effects[k]=nil end
		for _,mod in ipairs(NPC.GetModifiers(owner) or {}) do
			local ok,duration=pcall(Modifier.GetDuration,mod)
			if ok and type(duration)=="number" and duration>0 then
				local mn=Modifier.GetName(mod) or ""
				if not (mn:find("cooldown",1,true) or mn:find("_aura",1,true) or mn:find("_debuff",1,true)) then
					local valid,source=pcall(Modifier.GetAbility,mod)
					if valid and source then
						local named,id=pcall(Ability.GetName,source)
						if named and id then effects[id]=true end
					end
				end
			end
		end
	end
	return effects[name]==true
end
use("assets.dc_shared").item_buff_active=fight.item_buff_active

function fight.need_bloodstone(hero,units)
	local hp=Entity.GetHealth(hero)/math.max(1,Entity.GetMaxHealth(hero))
	if hp<=0 or hp>0.60 then return false end
	local x,y=origin(hero)
	local reach=hp<=0.35 and 750 or 520
	for _,u in ipairs(units) do
		if u.visible~=false and not (u.decoy or u.immune or u.attack_only) and (u.hp or 1)>0
			and dist(x,y,u.x,u.y)<=reach and u.npc and Entity.IsAlive(u.npc)
			and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_INVULNERABLE)
			and not NPC.HasState(u.npc,Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME) then return true end
	end
	return false
end

local function gate(spec, ctx, target, item)
	if spec.skip_mod and NPC.HasModifier(ctx.hero, spec.skip_mod) then return false end
	if spec.min_cd and item and item_cd_len(item) < spec.min_cd then return false end
	local ch = spec.charges and item and item_charges(item) or nil
	local when = spec.when
	if when == "bloodstone" then return fight.need_bloodstone(ctx.hero,ctx.units) end
	if when == "always" then return true end
	if when == "wand" then
		if not ch or ch <= 0 then return false end
		if ctx.hp < 0.38 and ch >= 2 then return true end
		return ch >= spec.charges and (ctx.hp < 0.70 or ctx.mana < 0.38)
	end
	if ch ~= nil and ch < spec.charges then return false end
	if when == "necronomicon" then
		local hx,hy=origin(ctx.hero)
		local count=0
		for _,u in ipairs(ctx.units) do
			local d=dist(hx,hy,u.x,u.y)
			if u.visible~=false and not u.decoy and not u.attack_only and not u.prio_destroy and d<=1050 then
				if u.big or u.hero or u.captain or (ctx.hp<0.55 and d<=550) then return true end
				count=count+1
				if count>=2 then return true end
			end
		end
		return false
	end
	if when == "big" then return ctx.big end
	if when == "danger" then
		if ctx.big or ctx.hp < 0.78 then return true end
		local ahp = ally_stats(ctx)
		if ahp < 0.74 then return true end
		local hx, hy = origin(ctx.hero)
		local cnt = 0
		for _, u in ipairs(ctx.units) do
			if dist(hx, hy, u.x, u.y) <= 880 then
				cnt = cnt + 1
				if cnt >= 2 then return true end
			end
		end
		return false
	end
	if when == "close_danger" then
		local hx, hy = origin(ctx.hero)
		local cnt = 0
		for _, u in ipairs(ctx.units) do
			local ud = dist(hx, hy, u.x, u.y)
			if ud <= 560 then
				if u.big or u.hero or ctx.hp < 0.78 then return true end
				cnt = cnt + 1
				if cnt >= 2 then return true end
			end
		end
		return false
	end
	if when == "sustain_hp" then
		if ctx.hp < ((#ctx.units > 0) and 0.85 or 0.80) then return true end
		local ahp = ally_stats(ctx)
		return ahp < 0.72
	end
	if when == "team_hurt" then
		if ctx.hp < 0.72 then return true end
		local ahp = ally_stats(ctx)
		return ahp < 0.68
	end
	if when == "team_mana" then
		if ctx.mana < 0.62 then return true end
		local _, amp = ally_stats(ctx)
		return amp < 0.50
	end
	if when == "soul_mana" then
		return ctx.mana < 0.52 and ctx.hp > 0.38
	end
	if when == "hurt" then return ctx.hp < 0.62 end
	if when == "low_hp" then return ctx.hp < 0.36 end
	if when == "ooc_hurt" then return ctx.hp < 0.60 and #ctx.units == 0 end
	if when == "ooc_mana" then return ctx.mana < 0.48 and #ctx.units == 0 end
	if when == "mana" then return ctx.mana < 0.48 end
	if when == "hero" then return target ~= nil and target.hero end
	if when == "chase" then
		if ctx.dodge_only and spec.role=="buff" then return true end
		local hx, hy = origin(ctx.hero)
		return target ~= nil and dist(hx, hy, target.x, target.y) > fighting_range(ctx)
	end
	return true
end

-- Cast a friendly/self item matching its actual engine behavior (NO_TARGET vs UNIT_TARGET vs POINT),
-- so mode-reworked items like item_dc_tranquil_boots / item_dc_ofrenda / item_wraith_pact always trigger.
local function cast_friendly_item(item, beh, ctx, prefer_ally)
	local hero = ctx.hero
	if has(beh, B_NO_TARGET) then
		if fight.item_buff_active(hero,item) then return false end
		if Ability.CastNoTarget(item, false, ctx.push == true, true, ctx.tag)==false then return false end
		mark(item)
		return true
	elseif has(beh, B_UNIT) then
		local tgt = hero
		if prefer_ally then
			local ahp, _, au = ally_stats(ctx)
			if au and ahp < ctx.hp - 0.15 and ahp < 0.68 then
				local hx, hy = origin(hero)
				local ax, ay = origin(au)
				local rng = Ability.GetCastRange(item) + NPC.GetCastRangeBonus(hero)
				if rng <= 0 or dist(hx, hy, ax, ay) <= rng + 60 then tgt = au end
			end
		end
		if fight.item_buff_active(tgt,item) or not cast_route_ok(ctx.tag, item, Entity.GetAbsOrigin(tgt)) then return false end
		if fight.target_order(ctx,item,tgt)==false then return false end
		mark(item)
		return true
	elseif has(beh, B_POINT) then
		local hx, hy = origin(hero)
		return cast_point(item, hx, hy, ctx)
	end
	return false
end

scope.mark = mark
scope.sent = sent
scope.ready = ready
scope.cast_route_ok = cast_route_ok
scope.cast_point = cast_point
scope.attack_damage = attack_damage
scope.precious_ok = precious_ok
scope.chakram_spot = chakram_spot
scope.shell_mem = shell_mem
scope.item_is_active = item_is_active
scope.gate = gate
scope.cast_friendly_item = cast_friendly_item
scope.fighting_range = fighting_range
scope.worth = worth
scope.clone_spell = clone_spell
scope.CHAKRAMS = CHAKRAMS
scope.item_charges = item_charges
scope.cast_vector = cast_vector
end
