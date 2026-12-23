return function(scope)
local has, B_TOGGLE, mark, sent = scope.has, scope.B_TOGGLE, scope.mark, scope.sent
local fight, origin, SILENCED = scope.fight, scope.origin, scope.SILENCED
local HEXED, dist, B_NO_TARGET, B_POINT = scope.HEXED, scope.dist, scope.B_NO_TARGET, scope.B_POINT
local B_UNIT, ready, TEAM_ENEMY_BIT, cast_route_ok = scope.B_UNIT, scope.ready, scope.TEAM_ENEMY_BIT, scope.cast_route_ok
local cast_point, special, RADIUS_KEYS = scope.cast_point, scope.special, scope.RADIUS_KEYS

--#region Largo: Amphibian Rhapsody brain
-- Play on the server beat. After E/W, return to R without waiting for another pack.
-- Between fights, heal or accelerate actual travel. Leave physical objectives to attacks.
local largo_mem = {
	next_beat = 0, on = false, last_seen = 0,
	toggled_on_at = 0, last_toggle = 0, song_since = nil,
	ult_mode = nil, pending_toggle = nil,
	beat_t0 = nil, last_beat_idx = 0, last_prev_tick = 0, last_strum_at = 0, last_hit_fx_t = 0, using_pt = false,
	phase_off = 0, phase_seq_idx = 1,
	phase_seq = {0, 0.04, -0.04, 0.08, -0.08},
	miss_streak = 0,

}

local function largo_kit(hero)
	local ult, blitz, hustle, elixir, frog, lick, croak
	for i = 0, 25 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab then
			local n = (Ability.GetName(ab) or ""):lower()
			if n ~= "" and not n:find("^special_bonus") then
				if not blitz and (n:find("bullbelly", 1, true) or n:find("blitz", 1, true) or n:find("fight_song", 1, true) or (n:find("largo", 1, true) and n:find("song_1", 1, true))) then
					blitz = ab
				elseif not hustle and (n:find("hotfeet", 1, true) or n:find("hustle", 1, true) or n:find("speed_song", 1, true) or n:find("double_time", 1, true) or (n:find("largo", 1, true) and n:find("song_2", 1, true))) then
					hustle = ab
				elseif not elixir and (n:find("island", 1, true) or n:find("elixir", 1, true) or n:find("good_vibrations", 1, true) or n:find("vibrat", 1, true) or n:find("healing_song", 1, true) or n:find("heal_song", 1, true) or (n:find("largo", 1, true) and n:find("song_3", 1, true))) then
					elixir = ab
				elseif not ult and (n:find("amphibian", 1, true) or n:find("rhapsody", 1, true))
					and not n:find("song", 1, true) and not n:find("end", 1, true) and not n:find("stop", 1, true) then
					ult = ab
				elseif not frog and n:find("frogstomp", 1, true) then
					frog = ab
				elseif not lick and (n:find("catchy_lick", 1, true) or (n:find("largo", 1, true) and n:find("lick", 1, true))) then
					lick = ab
				elseif not croak and (n:find("croak_of_genius", 1, true) or (n:find("largo", 1, true) and n:find("croak", 1, true))) then
					croak = ab
				end
			end
		end
	end
	-- Slot fallback while singing: Amphibian Rhapsody always swaps slots 0/1/2 (Q/W/E) to the 3 song buttons!
	if not blitz or not hustle or not elixir then
		local q, w, e = NPC.GetAbilityByIndex(hero, 0), NPC.GetAbilityByIndex(hero, 1), NPC.GetAbilityByIndex(hero, 2)
		local function is_song_slot(ab)
			if not ab or Ability.IsHidden(ab) then return false end
			local n = (Ability.GetName(ab) or ""):lower()
			return n:find("song", 1, true) ~= nil or (n:find("largo", 1, true) ~= nil
				and not n:find("frogstomp", 1, true) and not n:find("lick", 1, true)
				and not n:find("croak", 1, true) and not n:find("amphibian", 1, true) and not n:find("rhapsody", 1, true))
		end
		if not blitz and is_song_slot(q) then blitz = q end
		if not hustle and is_song_slot(w) then hustle = w end
		if not elixir and is_song_slot(e) then elixir = e end
	end
	if ult and not blitz and not hustle and not elixir and not largo_mem.diag and Log and Log.Write then
		largo_mem.diag = true
		for i = 0, 25 do
			local ab = NPC.GetAbilityByIndex(hero, i)
			if ab then
				local n = Ability.GetName(ab) or "?"
				if n:lower():find("largo", 1, true) then Log.Write("[DC-Largo] способность: " .. n) end
			end
		end
	end
	return ult, blitz, hustle, elixir, frog, lick, croak
end

local function largo_log(fmt, ...)
	if Log and Log.Write then Log.Write("[DC-Largo] " .. string.format(fmt, ...)) end
end

local function largo_rhapsody_mod(hero, since_t)
	local best, best_ct = nil, -1
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if (mn:match("largo_amphibian_rhapsody$") or mn:match("largo_rhapsody$") or mn:match("rhapsody_self_tracker$"))
			and not mn:find("cooldown", 1, true) and not mn:find("groovin", 1, true)
			and not mn:find("passive", 1, true)
			and not mn:find("intrinsic", 1, true) and not mn:find("aura", 1, true) then
			local ct = Modifier.GetCreationTime(m) or 0
			if (not since_t or since_t <= 0 or ct >= since_t - 2.0) and ct > best_ct then
				best, best_ct = m, ct
			end
		end
	end
	return best
end

local function largo_groovin_state(hero)
	local stacks, die, applied = 0, 0, 0
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if mn:find("groovin", 1, true) or mn:find("fight_song", 1, true) or mn:find("bullbelly", 1, true)
			or mn:find("healing_song", 1, true) or mn:find("island_elixir", 1, true)
			or mn:find("good_vibrations", 1, true) or mn:find("vibrat", 1, true)
			or mn:find("double_time", 1, true) or mn:find("hotfeet", 1, true) then
			local sc = Modifier.GetStackCount(m) or 0
			local dt = Modifier.GetDieTime(m) or 0
			local ap = (Modifier.GetLastAppliedTime and Modifier.GetLastAppliedTime(m)) or 0
			if sc > stacks then stacks = sc end
			if dt > die then die = dt end
			if ap > applied then applied = ap end
		end
	end
	return stacks, die, applied
end

local function performing(ult,blitz,hustle,elixir)
	-- Slots may be missing while the game swaps the bar, including slot one.
	if (blitz and not Ability.IsHidden(blitz)) or (hustle and not Ability.IsHidden(hustle))
		or (elixir and not Ability.IsHidden(elixir)) then return true end
	if not ult then return false end
	local ok,on=pcall(Ability.GetToggleState,ult)
	return ok and on==true
end

local function largo_is_singing(hero,ult,blitz,hustle,elixir,t)
	if performing(ult,blitz,hustle,elixir) then return true end
	local p=largo_mem.pending_toggle
	return p~=nil and p.hero==hero and p.want and t>=p.at and t-p.at<0.35
end

function fight.largo_active(hero)
	if not hero then return false end
	local name=NPC.GetUnitName(hero)
	if name~="npc_dota_hero_largo" and name~="npc_dota_hero_largo_dc" then return false end
	local ult,blitz,hustle,elixir=largo_kit(hero)
	return largo_is_singing(hero,ult,blitz,hustle,elixir,GameRules.GetGameTime())
end

local function largo_beat_interval(hero, ult, rmod)
	-- 1) If the active Rhapsody modifier has an explicit server ThinkInterval in [0.45..2.0], trust it!
	if rmod and Modifier.GetThinkInterval then
		local ok_ti, ti = pcall(Modifier.GetThinkInterval, rmod)
		if ok_ti and type(ti) == "number" and ti >= 0.45 and ti <= 2.0 then
			return ti
		end
	end
	if ult then
		local lvl = Ability.GetLevel(ult)
		if lvl and lvl > 0 then
			for _, k in ipairs({"rhythm_interval", "beat_interval", "song_interval", "beat_period", "rhythm_period", "interval", "tempo"}) do
				local ok, v = pcall(Ability.GetLevelSpecialValueFor, ult, k)
				if ok and type(v) == "number" and v >= 0.45 and v <= 2.0 then
					return v
				end
			end
		end
	end
	-- Standard Amphibian Rhapsody tempo is 1.00s (60 BPM); note that largo_song_double_time is the W move-speed song, NOT 2x tempo!
	return 1.00
end

-- Auto-adapt Toggle vs CastNoTarget for Amphibian Rhapsody; use push=false so order callbacks never block instant songs/toggle!
local function largo_switch_ult(hero, ult, push, tag, want_on, t)
	local target_ab = ult
	-- When turning OFF, check if a dedicated visible end/stop/cancel sub-ability appeared
	if not want_on then
		for i = 0, 25 do
			local ab = NPC.GetAbilityByIndex(hero, i)
			if ab and ab ~= ult and not Ability.IsHidden(ab) and Ability.IsActivated(ab) then
				local n = (Ability.GetName(ab) or ""):lower()
				if (n:find("rhapsody", 1, true) or n:find("amphibian", 1, true))
					and (n:find("end", 1, true) or n:find("stop", 1, true) or n:find("cancel", 1, true) or n:find("off", 1, true)) then
					target_ab = ab
					break
				end
			end
		end
	end
	if not want_on and (Ability.IsHidden(target_ab) or (Ability.GetCooldown(target_ab) or 0)>0) then return false end
	local uflags = Ability.GetBehavior(target_ab, false) or Ability.GetBehavior(target_ab, true) or 0
	if not largo_mem.ult_mode then
		largo_mem.ult_mode = has(uflags, B_TOGGLE) and "toggle" or "cast"
	end
	local mode = (target_ab ~= ult) and "cast" or largo_mem.ult_mode
	local ok_c, err_c
	if mode == "toggle" then
		ok_c, err_c = pcall(Ability.Toggle, target_ab, false, false, true, tag)
	else
		ok_c, err_c = pcall(Ability.CastNoTarget, target_ab, false, false, true, tag)
	end
	if not ok_c or err_c==false then
		largo_log("ошибка переключения ульта (%s): %s", mode, tostring(err_c))
		return false
	end
	mark(target_ab)
	largo_mem.last_toggle = t
	if want_on then largo_mem.last_exit=nil end
	largo_mem.pending_toggle = {hero = hero, want = want_on, at = t, mode = mode, uflags = uflags, name = Ability.GetName(target_ab) or "?"}
	return true
end

local function largo_note_ready(hero, s)
	if not s or Ability.IsHidden(s) then return false end
	local idx = Entity.GetIndex(s)
	local last = sent[idx]
	if last then
		local dt = GameRules.GetGameTime() - last
		if dt < 0 then sent[idx] = nil elseif dt < 0.22 then return false end
	end
	local mana = NPC.GetMana(hero) or 0
	if Ability.IsCastable(s, mana) then return true end
	-- Fallback for swapped Rhapsody sub-abilities whose static level may report 0 while activated!
	if Ability.IsActivated(s) and (Ability.GetCooldown(s) or 0) <= 0.05 and mana >= (Ability.GetManaCost(s) or 0) then
		return true
	end
	return false
end

local function largo_dump_song_diag(hero, ult, blitz, hustle, elixir, t, rmod)
	if largo_mem.diag_song or not (Log and Log.Write) then return end
	largo_mem.diag_song = true
	local sn = {}
	local mana = NPC.GetMana(hero) or 0
	for _, s in ipairs({blitz, hustle, elixir}) do
		if s then
			sn[#sn + 1] = string.format("%s(h=%s,a=%s,l=%d,cd=%.2f,mc=%.0f,c=%s)",
				tostring(Ability.GetName(s)),
				tostring(Ability.IsHidden(s)), tostring(Ability.IsActivated(s)),
				Ability.GetLevel(s) or 0, Ability.GetCooldown(s) or 0,
				Ability.GetManaCost(s) or 0, tostring(Ability.IsCastable(s, mana)))
		end
	end
	local rm_name = rmod and (Modifier.GetName(rmod) or "?") or "nil"
	local rm_ti = (rmod and Modifier.GetThinkInterval and select(2, pcall(Modifier.GetThinkInterval, rmod))) or 0
	local rm_pt = (rmod and Modifier.GetPreviousTick and select(2, pcall(Modifier.GetPreviousTick, rmod))) or 0
	local rm_ct = (rmod and Modifier.GetCreationTime(rmod)) or 0
	local mods_s = {}
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = Modifier.GetName(m) or ""
		if mn:lower():find("largo", 1, true) or mn:lower():find("rhapsody", 1, true) or mn:lower():find("groov", 1, true) or mn:lower():find("song", 1, true) then
			mods_s[#mods_s + 1] = string.format("%s(ct=%.2f,st=%d)", mn, Modifier.GetCreationTime(m) or 0, Modifier.GetStackCount(m) or 0)
		end
	end
	largo_log("вход в ноты: beat=%.2f rmod=%s(ct=%.2f,ti=%.2f,pt=%.2f) songs=[%s] mods=[%s]",
		largo_beat_interval(hero, ult, rmod), rm_name, rm_ct, tonumber(rm_ti) or 0, tonumber(rm_pt) or 0,
		table.concat(sn, ", "), table.concat(mods_s, ", "))
end

local function largo_has_buff(hero, pats)
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		for _, p in ipairs(pats) do
			if not mn:find("affix",1,true) and mn:find(p, 1, true) then return true end
		end
	end
	return false
end

-- Capture rhythm beat particles on Largo if Dota 2 spawns one per beat
function fight.largo_on_particle(data)
	if not data or not data.name then return end
	local nm = data.name:lower()
	if not (nm:find("largo", 1, true) or nm:find("rhapsody", 1, true)) then return end
	local hero = Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then return end
	if data.entity~=hero and data.entityForModifiers~=hero then return end
	if largo_mem.on then
		local p=largo_mem.pending_note
		local t = GameRules.GetGameTime()
		if not p or t<p.at or t>p.expire then return end
		-- Every successful on-beat note spawns song AoE/buff particles on Largo (authoritative HIT signal even at max stacks!)
		if nm:find("aoe", 1, true) or nm:find("fight_song",1,true) or nm:find("buff_caster", 1, true) or nm:find("fightsong", 1, true)
			or nm:find("double_time", 1, true) or nm:find("good_vibrations", 1, true)
			or nm:find("vibrat", 1, true) or nm:find("heal", 1, true) or nm:find("speed", 1, true) then
			local heal_fx=nm:find("vibrat",1,true) or nm:find("heal",1,true)
			local speed_fx=nm:find("double_time",1,true) or nm:find("speed",1,true)
			local damage_fx=nm:find("fightsong",1,true) or nm:find("fight_song",1,true)
			if heal_fx and p.heal then p.heal_fx=true end
			if speed_fx and p.speed then p.speed_fx=true end
			if damage_fx and p.damage then p.damage_fx=true end
			if (heal_fx and p.heal) or (speed_fx and p.speed) or (damage_fx and p.damage)
				or (not heal_fx and not speed_fx and not damage_fx and nm:find("amphibian_rhapsody",1,true)) then
				largo_mem.last_hit_fx_t=t
			end
		end

		largo_mem.fx_seen = largo_mem.fx_seen or {}
		if not largo_mem.fx_seen[nm] and (largo_mem.fx_seen_n or 0) < 4 then
			largo_mem.fx_seen[nm] = true
			largo_mem.fx_seen_n = (largo_mem.fx_seen_n or 0) + 1
			largo_log("fx: %s (dt=%.2f)", nm, t - (largo_mem.beat_t0 or t))
		end
	end
end

-- Sample real allies on a short cadence. A wounded hero just outside the
-- radius can steer the next step but must never trigger an empty heal.
local function support(hero,elixir,t,refresh)
	local m=largo_mem
	if not m.health or m.health.hero~=hero or t<m.health.t then
		m.health={hero=hero,t=t,history={},radius=780}
	end
	local state=m.health
	if elixir and (state.ab~=elixir or state.level~=Ability.GetLevel(elixir)) then
		state.ab,state.level=elixir,Ability.GetLevel(elixir)
		state.sample=nil
		local radius=special(elixir,{"radius","aoe_radius","song_radius","aura_radius"}) or 0
		state.radius=radius>=350 and radius<=1600 and radius or 780
	end
	if state.sample and (t==state.t or (not refresh and t-state.t<0.055)) then return state.sample end
	local hx,hy=origin(hero)
	local out={radius=state.radius,near=1,hurt=0,allies={},min=1,urgent=false}
	local function sample(unit,self)
		local hp=Entity.GetHealth(unit)/math.max(1,Entity.GetMaxHealth(unit))
		local x,y=origin(unit)
		local d=dist(hx,hy,x,y)
		local h=state.history[unit]
		if not h or t-h.seen>1 then h={t=t,hp=hp,until_t=0}; state.history[unit]=h end
		h.seen=t
		if hp>=0.87 then h.until_t=0
		elseif t-h.t<=0.45 and h.hp-hp>=0.075 then
			h.until_t=t+1.25
			h.hp,h.t=hp,t
		end
		if t-h.t>0.4 or hp>h.hp then h.hp,h.t=hp,t end
		local falling=t<h.until_t and hp<0.87
		if d<=state.radius and (hp<0.76 or falling) then
			h.since=h.since or t
		else
			h.since,h.served=nil,nil
		end
		local a={npc=unit,x=x,y=y,d=d,hp=hp,falling=falling,inside=d<=state.radius,wait=h.since and t-h.since or 0}
		if self then
			if not state.pos or t-state.pos.t>=0.18 then
				state.moving=state.pos and t-state.pos.t<=0.65 and dist(x,y,state.pos.x,state.pos.y)>20 or false
				state.pos={x=x,y=y,t=t}
			end
			out.moving=state.moving
		end
		if not self and d<state.radius+640 then out.allies[#out.allies+1]=a end
		if not a.inside then return end
		if not self then
			out.near=math.min(out.near,hp)
			if h.since and not h.served and (not out.first or h.since<out.first.since) then
				out.first={since=h.since,hp=hp,unit=unit}
			end
		end
		if hp<0.76 or falling then out.hurt=out.hurt+1 end
		if hp<0.55 or falling then out.urgent=true end
		out.min=math.min(out.min,hp)
		local priority=hp-(falling and 0.18 or 0)
		if not out.target or priority<out.priority then out.target,out.priority=a,priority end
	end
	sample(hero,true)
	for _,u in ipairs(fight.heroes()) do
		if u~=hero and Entity.IsAlive(u) and not Entity.IsDormant(u) and Entity.IsSameTeam(hero,u) and not NPC.IsIllusion(u) then
			if not fight.is_double(u) then sample(u,false) end
		end
	end
	-- Fundamental Threads links automatically. Infer one partner and retain it
	-- across the 600..1000 gap only after observing them in trigger range.
	if NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_tether_order")
		or NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_tether") then
		local best=math.huge
		for _,a in ipairs(out.allies) do
			if a.npc==state.link and a.d<=1000 then out.link=a; break end
			local score=a.d+(a.d>600 and 900 or 0)+220*a.hp-(a.falling and 120 or 0)
			if score<best then best,out.link=score,a end
		end
	end
	local link=out.link
	state.link=link and (link.d<=600 or (link.npc==state.link and link.d<=1000)) and link.npc or nil
	state.t,state.sample=t,out
	return out
end

function fight.largo_support(hero,t)
	return support(hero,nil,t)
end

function fight.largo_hold(hero,t)
	local m=largo_mem
	local pending=m.pending_toggle
	if pending and pending.hero==hero and pending.want and not m.on and t>=pending.at and t-pending.at<0.45 then return true end
	return m.order_hero==hero and t>=m.last_strum_at and t<(m.hold_until or 0)
end

local function resolve_note(hero,t,finish)
	local m=largo_mem
	local p=m.pending_note
	if not p then return end
	if t<p.at or hero~=p.hero then m.pending_note=nil; return end
	if not finish and t<p.check then return end
	local stacks,die,app=0,0,0
	local alive=hero and Entity.IsEntity(hero) and Entity.IsAlive(hero)
	if alive then stacks,die,app=largo_groovin_state(hero) end
	local fx=m.last_hit_fx_t~=nil and m.last_hit_fx_t>=p.at and (m.last_hit_fx_t or 0)<=p.expire
	local fresh=alive and t<=p.expire
	local hit=fx or (fresh and (stacks>p.stacks or die>p.die+0.10 or app>p.app+0.10))
	if not finish and t<p.expire-0.09 and (not hit or (p.second and stacks-p.stacks<2
		and not (p[p.first.."_fx"] and p[p.second.."_fx"]))) then return end
	local missed=not hit and fresh and t>=p.check and stacks<p.stacks
	local status=hit and "HIT" or missed and "MISS" or "UNKNOWN"
	local function evidence(kind)
		if not kind then return "-" end
		if p[kind.."_fx"] then return "fx" end
		if fresh and stacks-p.stacks>=2 and p.second then return "stacks" end
		if not p.second and hit then return "beat" end
		return "?"
	end
	local one,two=evidence(p.first),evidence(p.second)
	m.pending_note=nil
	m.counts=m.counts or {HIT=0,MISS=0,UNKNOWN=0}
	m.counts[status]=m.counts[status]+1
	local after=-1
	if p.target and Entity.IsEntity(p.target) and Entity.IsAlive(p.target) and not Entity.IsDormant(p.target) then
		after=Entity.GetHealth(p.target)/math.max(1,Entity.GetMaxHealth(p.target))
	end
	largo_log("t=%.2f beat=%d note=%s %s late=%.0fms stacks=%d->%d fx=%s ally=%.0f%% hurt=%d target=%s d=%.0f wait=%.2fs hp=%.0f->%s totals=%d/%d/%d first_ally=%s delay_ms=%d travel=%s agh=%s first=%s second=%s heal_ok=%s",
		p.at,p.idx,p.name,status,p.late*1000,p.stacks,stacks,tostring(fx),p.ally*100,p.hurt,p.unit,p.distance,
		p.wait,p.hp*100,after>=0 and string.format("%.0f%%",after*100) or "?",m.counts.HIT,m.counts.MISS,m.counts.UNKNOWN,p.first_name or "-",p.first_delay or -1,
		tostring(p.travel),tostring(p.scepter),one,two,p.heal and evidence("heal") or "-")
	if hit and p.heal and evidence("heal")~="?" and m.health and m.health.hero==hero then
		for _,h in pairs(m.health.history) do
			if h.since and h.since<=p.at and h.seen>=p.at then h.served=true end
		end
	end
	if hit then
		m.miss_streak=0
	elseif missed and not m.using_pt then
		m.miss_streak=(m.miss_streak or 0)+1
		if m.miss_streak>=2 then
			m.phase_seq_idx=m.phase_seq_idx%#m.phase_seq+1
			m.phase_off=m.phase_seq[m.phase_seq_idx]
			m.miss_streak=0
		end
	end
end

function fight.largo_results(finish)
	local m=largo_mem
	if m.pending_note then resolve_note(m.pending_note.hero,GameRules.GetGameTime(),finish) end
	if finish then
		m.pending_note,m.counts,m.health,m.order_hero=nil,nil,nil,nil
		m.prep,m.rest,m.last_exit,m.confirmed_mode,m.ult_mode,m.setup=nil,nil,nil,nil,nil,nil
		m.last_hit_fx_t,m.last_strum_at,m.speed_at=nil,0,nil
		m.phase_off,m.phase_seq_idx,m.miss_streak=0,1,0
		m.on,m.last_toggle,m.pending_toggle,m.in_fight_until=false,0,nil,nil
		m.retry_until,m.failures,m.basic=nil,0,nil
	end
end

local function largo_strum_on_beat(hero, ult, blitz, hustle, elixir, ctx, t)
	local switching=largo_mem.pending_toggle
	if switching and switching.hero==hero and not switching.want and t-switching.at<0.45 then return false end
	if NPC.IsStunned(hero) or NPC.HasState(hero, SILENCED) or NPC.HasState(hero, HEXED) then return false end
	local rmod = largo_rhapsody_mod(hero, largo_mem.song_since or t)
	local beat = largo_beat_interval(hero, ult, rmod)

	resolve_note(hero,t,false)
	if largo_mem.pending_note or (largo_mem.order_hero==hero and t>=largo_mem.last_strum_at
		and t-largo_mem.last_strum_at<beat*0.68) then return false end

	-- Prefer the server modifier's live interval-think clock (GetPreviousTick) ONLY when rmod actually ticks at beat cadence;
	-- once aligned to server_pt (`using_pt`), keep beat_t0 stable between ticks (never oscillate back to CreationTime!).
	local server_pt = 0
	if rmod and Modifier.GetPreviousTick and Modifier.GetThinkInterval then
		local ok_ti, ti = pcall(Modifier.GetThinkInterval, rmod)
		if ok_ti and type(ti) == "number" and ti >= 0.45 and ti <= 2.0 then
			local ok_pt, pt = pcall(Modifier.GetPreviousTick, rmod)
			if ok_pt and type(pt) == "number" and pt > 0 and (t - pt) >= -0.05 and (t - pt) <= beat * 1.5 then
				server_pt = pt
			end
		end
	end
	local fallback_t0=largo_mem.beat_t0 or largo_mem.song_since or t
	local t0=fallback_t0
	if server_pt > 0 and math.abs(server_pt - (largo_mem.last_prev_tick or 0)) > 0.25 then
		-- Align beat_t0 phase directly to the server's live beat tick (zero drift across pauses/lag!)
		local cur_t0 = largo_mem.beat_t0 or fallback_t0
		local k = math.max(0, math.floor((server_pt - cur_t0) / beat + 0.5))
		t0 = server_pt - k * beat
		largo_mem.last_prev_tick = server_pt
		largo_mem.using_pt = true
	end
	local off = largo_mem.phase_off or 0
	if not largo_mem.beat_t0 or math.abs(t0 - largo_mem.beat_t0) > 0.02 then
		largo_mem.beat_t0 = t0
		largo_mem.last_beat_idx = math.max(0, math.floor((t - t0 - off - 0.14) / beat))
	end
	local elapsed = t - largo_mem.beat_t0 - off
	if elapsed < beat * 0.72 then return false end
	local beat_idx = math.floor((elapsed + 0.05) / beat)
	if beat_idx < 1 or beat_idx <= (largo_mem.last_beat_idx or 0) then return false end
	local beat_t = largo_mem.beat_t0 + off + beat_idx * beat
	-- Fire centered on the server beat (with ping lead in `phase_off`), never way late (+0.22s+) where it misses!
	if t < beat_t - 0.015 then return false end
	-- The frame callback has no engagement list. Check the room only on a due beat.
	if ctx.probe_room then
		ctx.travel=#fight.enemies(hero,Entity.GetAbsOrigin(hero),1200)==0
		largo_mem.in_fight_until=not ctx.travel and t+0.15 or nil
	end
	if not ctx.travel and (ctx.healing_only or ctx.exit_rush) and support(hero,elixir,t,true).hurt==0 then return false end
	if t > beat_t + math.min(0.20,beat*0.23) + 0.0005 then
		largo_log("t=%.2f beat=%d SKIP late=%.0fms",t,beat_idx,(t-beat_t)*1000)
		-- Missed this window while stunned/silenced: skip cleanly to the next beat without strumming off-beat!
		largo_mem.last_beat_idx = beat_idx
		return false
	end

	local team=support(hero,elixir,t,true)
	local min_hp=math.min(ctx.hp or 1,team.min)
	local hx,hy=origin(hero)
	local running=NPC.IsRunning(hero) and team.moving
	local escaping=running and (ctx.travel or ctx.dodge_only or ctx.kiting or largo_mem.last_kiting or largo_mem.last_close_press)
	local speed=escaping and not largo_has_buff(hero,{"hotfeet","hustle","speed_song","double_time"})
		and (not largo_mem.speed_at or t<largo_mem.speed_at or t-largo_mem.speed_at>=2.4*beat)
	local heal=team.urgent or min_hp<0.76
	local scepter=(NPC.HasScepter and NPC.HasScepter(hero)) or NPC.HasModifier(hero,"modifier_item_ultimate_scepter_consumed")
		or NPC.HasModifier(hero,"modifier_item_ultimate_scepter")
	local pref
	if ctx.travel then
		local wounded=elixir and (heal or min_hp<0.95)
		if wounded then
			pref=speed and {elixir,hustle} or {elixir}
		elseif speed and hustle then
			pref={hustle}
		else
			largo_mem.last_beat_idx=beat_idx
			return false
		end
	elseif ctx.healing_only or ctx.exit_rush then
		if not heal or not elixir then return false end
		pref={elixir}
	elseif heal then
		pref=speed and {elixir,hustle,blitz} or {elixir,blitz,hustle}
	elseif scepter then
		-- Always offer a distinct second song in combat, even while stationary.
		if min_hp<0.98 then pref={blitz,elixir,hustle}
		elseif speed then pref={hustle,blitz}
		else pref={blitz,hustle} end
	elseif speed then
		pref={hustle,blitz}
	else
		pref={blitz}
	end
	local function usable(ab)
		if ctx.enabled and not ctx.enabled(ab) then return false end
		if not largo_note_ready(hero,ab) then return false end
		if not ctx.dodge_only then return true end
		return has(Ability.GetBehavior(ab,false) or 0,B_NO_TARGET) and (Ability.GetCastPoint(ab,false) or 0)<=0.03
	end
	local function play(ab,queue)
		local flags=Ability.GetBehavior(ab,false) or Ability.GetBehavior(ab,true) or 0
		local ok
		if has(flags,B_NO_TARGET) then
			ok=Ability.CastNoTarget(ab,queue,false,true,ctx.tag)
		elseif has(flags,B_POINT) then
			ok=Ability.CastPosition(ab,Vector(hx,hy,Entity.GetAbsOrigin(hero).z),queue,false,true,ctx.tag)
		elseif has(flags,B_UNIT) then
			ok=Ability.CastTarget(ab,hero,queue,false,true,ctx.tag)
		else
			ok=Ability.CastNoTarget(ab,queue,false,true,ctx.tag)
		end
		if ok==false then return false end
		mark(ab)
		if ab==hustle then largo_mem.speed_at=t end
		return true
	end
	local stacks,die,app=largo_groovin_state(hero)
	largo_mem.last_hit_fx_t=nil
	local note,second
	local budget=NPC.GetMana(hero) or 0
	local reserve=elixir and (Ability.GetManaCost(elixir) or 0) or 0
	for i=1,3 do
		local ab=pref[i]
		local keep=ab~=elixir and (team.hurt>0 or #team.allies>0) and reserve or 0
		if ab and note and (ab~=elixir or not heal) then keep=reserve end
		if ab and ab~=note and (Ability.GetManaCost(ab) or 0)+keep<=budget and usable(ab) and play(ab,note~=nil) then
			if note then second=ab; break end
			note=ab
			budget=budget-(Ability.GetManaCost(ab) or 0)
			if not scepter then break end
		end
	end
	if not note then return false end
	local first=team.first
	local a=team.target
	local function kind(ab)
		if ab then return ab==elixir and "heal" or ab==hustle and "speed" or "damage" end
	end
	local name=Ability.GetName(note) or "?"
	if second then name=name.."+"..(Ability.GetName(second) or "?") end
	largo_mem.pending_note={hero=hero,idx=beat_idx,at=t,late=t-beat_t,check=t+math.min(0.35,beat*0.42),
		expire=t+math.min(0.65,beat*0.82),name=name,stacks=stacks,die=die,app=app,
		travel=ctx.travel==true,scepter=scepter==true,first=kind(note),second=kind(second),
		heal=elixir~=nil and (note==elixir or second==elixir),speed=hustle~=nil and (note==hustle or second==hustle),
		damage=blitz~=nil and (note==blitz or second==blitz),
		first_name=first and NPC.GetUnitName(first.unit),first_delay=first and math.floor(1000*(t-first.since)+0.5),
		target=a.npc,unit=NPC.GetUnitName(a.npc) or "?",hp=a.hp,distance=a.d,wait=a.wait,ally=team.near,hurt=team.hurt}
	largo_mem.order_hero=hero
	local delay=(Ability.GetCastPoint(note,false) or 0)+(second and Ability.GetCastPoint(second,false) or 0)
	largo_mem.hold_until=t+math.max(second and 0.16 or 0.10,math.min(0.3,delay+0.04))
	largo_mem.last_beat_idx=beat_idx
	largo_mem.last_strum_at=t
	return true
end

local function song_state(hero,ult,blitz,hustle,elixir,t,active)
	local m=largo_mem
	if active then m.prep,m.last_exit,m.setup,m.basic=nil,nil,nil,nil end
	if active==m.on then return end
	if not active then m.last_exit=t end
	m.on,m.last_beat_idx,m.last_prev_tick,m.injured_at=active,0,0,nil
	m.using_pt,m.miss_streak=false,0
	if m.pending_toggle and m.pending_toggle.hero==hero and m.pending_toggle.want==active then
		if active then m.confirmed_mode=m.pending_toggle.mode end
		m.pending_toggle=nil
	end
	m.song_since,m.beat_t0=nil,nil
	if active then
		local rmod=largo_rhapsody_mod(hero,t)
		m.retry_until,m.failures=nil,0
		m.song_since,m.beat_t0=t,(rmod and Modifier.GetCreationTime(rmod)) or t
		m.speed_at,m.last_hit_fx_t=nil,nil
		largo_dump_song_diag(hero,ult,blitz,hustle,elixir,t,rmod)
	end
end

function fight.largo_step(hero, ctx)
	local ult, blitz, hustle, elixir, frog, lick, croak = largo_kit(hero)
	if not ult and not frog and not lick and not croak then return nil end
	local t = GameRules.GetGameTime()
	if (largo_mem.last_seen or 0) > t + 30 then
		largo_mem.retry_until,largo_mem.failures=nil,0
		largo_mem.next_beat, largo_mem.on, largo_mem.basic, largo_mem.diag = 0, false, nil, false
		largo_mem.toggled_on_at, largo_mem.last_toggle, largo_mem.song_since = 0, 0, nil
		largo_mem.ult_mode, largo_mem.pending_toggle, largo_mem.confirmed_mode = nil, nil, nil
		largo_mem.beat_t0, largo_mem.last_beat_idx, largo_mem.last_prev_tick, largo_mem.last_strum_at, largo_mem.using_pt = nil, 0, 0, 0, false
		largo_mem.phase_off, largo_mem.phase_seq_idx, largo_mem.miss_streak = 0, 1, 0

	end
	largo_mem.last_seen = t
	largo_mem.rest=nil

	local in_song = largo_is_singing(hero, ult, blitz, hustle, elixir, t)
	-- Verify whether our last ult toggle/cast actually switched Rhapsody; if not, flip mode (toggle <-> cast)!
	-- A death or stage transition can invalidate a pending request. Never switch APIs on a stale reply.
	if largo_mem.pending_toggle and (largo_mem.pending_toggle.hero~=hero or t-largo_mem.pending_toggle.at>1.5) then
		largo_mem.pending_toggle=nil
	end
	if largo_mem.pending_toggle and (t - largo_mem.pending_toggle.at) >= 0.45 then
		if in_song ~= largo_mem.pending_toggle.want then
			if largo_mem.pending_toggle.want then
				largo_mem.failures=(largo_mem.failures or 0)+1
				largo_mem.retry_until=largo_mem.failures==1 and t+0.9 or nil
			end
			-- A single interrupted order does not invalidate a previously working R.
			if not largo_mem.pending_toggle.want or not largo_mem.confirmed_mode or (largo_mem.failures or 0)>=2 then
				largo_mem.ult_mode = (largo_mem.pending_toggle.mode == "toggle") and "cast" or "toggle"
			else
				largo_mem.ult_mode = largo_mem.confirmed_mode
			end
			local ok_ts, tv = pcall(Ability.GetToggleState, ult)
			largo_log("t=%.2f нет подтверждения R, режим %s (ab=%s fl=%s ts=%s want=%s in=%s)",
				t,largo_mem.ult_mode, tostring(largo_mem.pending_toggle.name),
				tostring(largo_mem.pending_toggle.uflags), tostring(ok_ts and tv or "?"),
				tostring(largo_mem.pending_toggle.want), tostring(in_song))
		end
		largo_mem.pending_toggle = nil
	end
	local server_singing = performing(ult,blitz,hustle,elixir)
	song_state(hero,ult,blitz,hustle,elixir,t,server_singing)

	local bossish, heavy = false, 0
	local hx, hy = origin(hero)
	local close_p = false
	for _, u in ipairs(ctx.units) do
		local d=dist(hx,hy,u.x,u.y)
		if d<=fight.engage_radius.largo then
			if u.big or u.hero then bossish=true
			elseif (u.hits_to_kill or 99)>1.4 then heavy=heavy+1 end
		end
		if d<=360 then close_p=true end
	end
	largo_mem.last_kiting = ctx.kiting == true
	largo_mem.last_close_press = close_p
	ctx.travel=#ctx.units==0 and not ctx.physical_only
	largo_mem.in_fight_until=not ctx.travel and t+0.15 or nil
	local team=support(hero,elixir,t)
	local ahp=team.near
	local hurt_team=team.hurt>0 or ctx.hp<0.76
	local urgent_heal=team.urgent or ctx.hp<0.55 or team.hurt>=2 or ahp<0.76 or (ctx.wheels and ctx.hp<0.76)
	local has_songs = (blitz or hustle or elixir) ~= nil
	local silenced = NPC.HasState(hero, SILENCED)
	local cr_bonus = NPC.GetCastRangeBonus(hero) or 0
	local TEAM_FRIEND = Enum.TargetTeam.DOTA_UNIT_TARGET_TEAM_FRIENDLY

	local function spell_range(ab, fallback)
		local r = (Ability.GetCastRange(ab) or 0)
		if r <= 0 then return fallback or 900 end
		return r + cr_bonus
	end

	local function best_enemy_for(ab, fallback_r)
		local rng = spell_range(ab, fallback_r)
		local best_u, best_w = nil, -1
		for _, u in ipairs(ctx.units) do
			if not u.immune and not u.decoy and not u.attack_only and u.visible ~= false then
				local d = dist(hx, hy, u.x, u.y)
				if d <= rng + (u.hull or 24) + 25 then
					local w = (u.weight or 1) + (u.hero and 20 or u.big and 10 or 0) - d * 0.001
					if ctx.focus and u.npc == ctx.focus.npc then w = w + 1.5 end
					if w > best_w then best_u, best_w = u, w end
				end
			end
		end
		return best_u
	end

	local function has_croak_buff(unit)
		for _, m in ipairs(NPC.GetModifiers(unit) or {}) do
			local mn = (Modifier.GetName(m) or ""):lower()
			if mn:find("croak_of_genius",1,true) and not mn:find("affix",1,true)
				and not mn:find("passive",1,true) and not mn:find("intrinsic",1,true)
				and not mn:find("cooldown",1,true) and not mn:find("talent",1,true) then return true end
		end
		return false
	end

	if not in_song then
		-- An urgent heal takes priority over the basic spell rotation.
		--    Return "basic" + cast_point so fight_step holds long enough for the cast animation to finish!
		local heal_cost=elixir and (Ability.GetManaCost(elixir) or 0) or 0
		local attack_cost=blitz and (Ability.GetManaCost(blitz) or 0) or 0
		local basic=largo_mem.basic
		local after=basic and basic.hero==hero and t>=basic.at and t-basic.at<=2.2
		local top_up=ctx.travel and elixir and team.min<0.95 and (not ctx.enabled or ctx.enabled(elixir))
		local travel=ctx.travel and (top_up or (hustle and (NPC.IsRunning(hero) or after)
			and (not ctx.enabled or ctx.enabled(hustle))))
		local speed_cost=hustle and (Ability.GetManaCost(hustle) or 0) or 0
		local needed=(hurt_team or top_up) and heal_cost or (travel and speed_cost+heal_cost or attack_cost+(#team.allies>0 and heal_cost or 0))
		local recent_exit=largo_mem.last_exit and t>=largo_mem.last_exit and t-largo_mem.last_exit<1.8
		local retry=urgent_heal and (t<(largo_mem.retry_until or 0) or (recent_exit and not largo_mem.pending_toggle))
		local quick_return=(after or travel) and recent_exit and not largo_mem.pending_toggle and (largo_mem.failures or 0)==0
		local sing_ready=not silenced and (not ctx.enabled or (ult and ctx.enabled(ult))) and (not ctx.physical_only or urgent_heal) and has_songs and ult and Ability.GetLevel(ult)>0
			and ready(hero,ult) and fight.cast_window(ult,ctx)
			and (ctx.mana>=0.15 or (urgent_heal and elixir~=nil))
			and NPC.GetMana(hero)>=needed+(Ability.GetManaCost(ult) or 0)

		local elapsed=t-(largo_mem.last_toggle or 0)
		local retry_travel=travel and t<(largo_mem.retry_until or 0) and not largo_mem.pending_toggle
		local can_sing=sing_ready and elapsed>=((retry or quick_return) and 0.55 or (retry_travel and 0.90 or 1.8))
		if after and t<basic.resume and not (ctx.dodge_only or ctx.dodge_pending) then
			return "basic",basic.resume-t
		end
		-- The order lock ends at 450 ms, before the emergency retry at 550 ms.
		-- Do not start a basic cast or spend the last healing mana in this gap.
		local brief_retry=retry and elapsed>=0 and elapsed<0.55
		local almost_ready=urgent_heal and not can_sing and team.first and t-team.first.since<0.42
			and ult and (Ability.GetCooldown(ult) or 0)<=0.42 and (retry or elapsed>=1.38)
		if (brief_retry or almost_ready) and elixir and ult and not silenced
			and not (ctx.dodge_only or ctx.dodge_pending or ctx.breakout or ctx.trapped)
			and (not ctx.enabled or ctx.enabled(ult)) and Ability.GetLevel(ult)>0
			and NPC.GetMana(hero)>=heal_cost+(Ability.GetManaCost(ult) or 0) then
			return "song"
		end
		local pack=(ctx.near_count or #ctx.units)>=2
		if not pack and fight.has_relic(hero,"stomping_metronome") and not ctx.last_hit
			and scope.hb.future_hits(ctx.units,hx,hy,400,0.3)>0 and ctx.mana>=0.35 then pack=true end
		local resume=after and #ctx.units>0 and not (ctx.physical_only or ctx.last_hit or ctx.exit_rush or ctx.dodge_only)
			and (bossish or #ctx.units>=2 or heavy>0 or (basic.hits or 0)>=2)
		local want_song=urgent_heal or (not ctx.dodge_only and (travel or (not ctx.exit_rush and (bossish or hurt_team or pack or resume))))
		local rescue=can_sing and urgent_heal and elixir~=nil
		local pressure=ctx.trapped or ctx.breakout or (close_p and (ctx.kiting or ctx.hp<0.6))
		-- One cast per decision. Keep progress across cast locks, even with charges or delayed cooldown updates.
		local prep=largo_mem.prep
		local recent=largo_mem.setup
		if recent and (recent.hero~=hero or recent.ult~=ult or t<recent.at or t-recent.at>2.2) then
			recent,largo_mem.setup=nil,nil
		end
		local done=resume and (basic.ab==frog or basic.ab==lick)
		-- Never spend another charge while waiting a fraction of a second for R.
		if done and not can_sing and ult and Ability.GetLevel(ult)>0 and t-basic.at<0.70
			and (quick_return or elapsed>=1.38) and (Ability.GetCooldown(ult) or 0)<=0.35
			and not (ctx.trapped or ctx.breakout or ctx.dodge_pending or silenced)
			and (not ctx.enabled or ctx.enabled(ult)) and ctx.mana>=0.15
			and NPC.GetMana(hero)>=needed+(Ability.GetManaCost(ult) or 0) then return "song" end
		local planned=can_sing and want_song and not (done or rescue or ctx.wheels or ctx.dodge_only or ctx.dodge_pending
			or ctx.exit_rush or ctx.physical_only or ctx.last_hit or ctx.breakout or ctx.trapped) and #ctx.units>0
		if not planned then
			largo_mem.prep=nil
			prep=nil
		elseif not prep or prep.hero~=hero or prep.ult~=ult or t<prep.at or t-prep.at>2.2 then
			prep={hero=hero,ult=ult,at=t,croak=after and basic.ab==croak or false}
			largo_mem.prep=prep
		elseif t<(prep.resume or 0) then
			return "basic",prep.resume-t
		end
		if not (done and can_sing) and not (ctx.dodge_only or ctx.wheels or ctx.exit_rush or ctx.physical_only or ctx.last_hit or silenced or rescue
			or (ctx.dodge_pending and can_sing and want_song)) and #ctx.units>0 then
			local mana=NPC.GetMana(hero)
			local reserve=(can_sing or recent_exit) and want_song and (needed+(Ability.GetManaCost(ult) or 0)) or 0
			if urgent_heal and elixir and ult and Ability.GetLevel(ult)>0 and (not ctx.enabled or ctx.enabled(ult)) then
				reserve=math.max(reserve,heal_cost+(Ability.GetManaCost(ult) or 0))
			end
			if prep then
				-- Do not pay for a setup that would leave R unavailable on the next tick.
				reserve=math.max(reserve,0.15*NPC.GetMaxMana(hero))
			end
			local function available(ab)
				if after and basic.ab==ab and t-basic.at<1.20 and not pressure and ult and Ability.GetLevel(ult)>0 then return false end
				return ab and ready(hero,ab) and fight.cast_window(ab,ctx)
					and (not ctx.enabled or ctx.enabled(ab))
					and mana>=(Ability.GetManaCost(ab) or 0)+reserve
			end
			local function cast(ab,target,x,y,hits)
				local flags=Ability.GetBehavior(ab,false) or Ability.GetBehavior(ab,true) or 0
				local cp=Ability.GetCastPoint(ab,false) or Ability.GetCastPoint(ab,true) or 0.25
				if has(flags,B_NO_TARGET) then
					if Ability.CastNoTarget(ab,false,ctx.push==true,true,ctx.tag)==false then return end
					mark(ab)
				elseif has(flags,B_POINT) and x then
					if not cast_point(ab,x,y,ctx) then return end
				elseif has(flags,B_UNIT) and target then
					if not cast_route_ok(ctx.tag,ab,Entity.GetAbsOrigin(target)) then return end
					if fight.target_order(ctx,ab,target)==false then return end
					mark(ab)
				else return end
				largo_mem.basic={hero=hero,at=t,ab=ab,hits=hits,resume=t+math.max(0.14,cp+0.07)}
				if prep then
					largo_mem.setup=prep
					prep.resume=largo_mem.basic.resume
					if ab==croak then prep.croak=true end
					if ab==frog then prep.frog=true end
				end
				largo_log("t=%.2f basic=%s hp=%.2f predicted=%d pressure=%s setup=%s target=%s",
					t,Ability.GetName(ab),ctx.hp,hits or 1,tostring(pressure==true),tostring(prep~=nil),
					target==hero and "self" or (x and "point" or (target and "unit" or "none")))
				return cp
			end
			-- Before singing, buff the caster first. Under pressure keep the emergency stun available.
			if prep and not prep.croak and not prep.frog and available(croak) and not has_croak_buff(hero) then
				local flags=Ability.GetBehavior(croak,false) or 0
				local targets=Ability.GetTargetTeam(croak,false) or 0
				if has(flags,B_NO_TARGET) or not has(targets,TEAM_ENEMY_BIT) or has(targets,TEAM_FRIEND) then
					local held=cast(croak,hero,hx,hy)
					if held then return "basic",held end
				end
			end
			local frog_ready=not (prep and prep.frog) and available(frog)
			if frog_ready then
				local flags=Ability.GetBehavior(frog,false) or Ability.GetBehavior(frog,true) or 0
				local cp=Ability.GetCastPoint(frog,false) or 0.25
				local radius=special(frog,RADIUS_KEYS) or 0
				if radius<=0 then radius=260 end
				local range=spell_range(frog,950)
				local delay=cp+0.18
				local valid={}
				for _,u in ipairs(ctx.units) do
					if not u.immune and not u.decoy and not u.attack_only and u.visible~=false
						and (not pressure or dist(hx,hy,u.x,u.y)<=math.max(440,radius+190)) then
						valid[#valid+1]=u
					end
				end
				local x,y,hits,target
				if has(flags,B_POINT) then
					local score
					x,y,score,hits=fight.best_circle(hx,hy,valid,radius,range,delay,nil,true)
				elseif has(flags,B_NO_TARGET) then
					hits=0
					for _,u in ipairs(valid) do
						if dist(hx,hy,u.x+(u.vx or 0)*delay,u.y+(u.vy or 0)*delay)<=radius+(u.hull or 24)*0.5 then hits=hits+1 end
					end
				else
					local u=best_enemy_for(frog,950)
					if u and (not pressure or dist(hx,hy,u.x,u.y)<=440) then target,hits=u.npc,1 end
				end
				local strength=hits==1 and not want_song and ctx.mana>=0.45 and fight.has_relic(hero,"frogling_flippers")
					and Hero and Hero.GetStrengthTotal and Hero.GetStrengthTotal(hero)
				if hits and hits>0 and (prep or hits>=2 or pressure or bossish or (strength and strength>=80)
					or (not want_song and heavy>0 and ctx.mana>=0.35)) then
					local held=cast(frog,target,x,y,hits)
					if held then return "basic",held end
				end
			end
			if not (pressure or ctx.breakout or ctx.kiting or ctx.hp<0.48 or (want_song and can_sing)) then
				local chain=fight.has_relic(hero,"swan_song_score") and #ctx.units>=3
				if available(croak) and (bossish or heavy>0 or chain) then
					local flags=Ability.GetBehavior(croak,false) or 0
					local targets=Ability.GetTargetTeam(croak,false) or 0
					local ally_cast=has(flags,B_UNIT) and (not has(targets,TEAM_ENEMY_BIT) or has(targets,TEAM_FRIEND))
					local target,x,y
					if ally_cast then
						-- Prefer a caster already in contact when our own area spell is cooling down.
						local best=math.huge
						for _,a in ipairs(team.allies) do
							if a.d<=spell_range(croak,800) and not has_croak_buff(a.npc) then
								local near=fight.nearest(a.x,a.y,ctx.units)
								local gap=near and dist(a.x,a.y,near.x,near.y) or math.huge
								local victims=chain and scope.hb.future_hits(ctx.units,a.x,a.y,350,0.25) or 0
								local score=gap-110*math.min(5,victims)
								if gap<=650 and score<best then target,best=a.npc,score end
							end
						end
						if not target and not has_croak_buff(hero) then target=hero end
					else
						local u=best_enemy_for(croak,900)
						if u then target,x,y=u.npc,u.x,u.y end
					end
					if target then
						local held=cast(croak,target,x,y)
						if held then return "basic",held end
					end
				end
				if available(lick) then
					local u=best_enemy_for(lick,750)
					local range=spell_range(lick,750)
					if NPC.HasModifier(hero,"modifier_item_dark_carnival_relic_bottomless_gullet") then
						local low=520
						for _,v in ipairs(ctx.units) do
							if not v.immune and v.visible~=false and dist(hx,hy,v.x,v.y)<=range and (v.hp or 9999)<=low then
								low,u=v.hp,v
							end
						end
					end
					if u then
						local held=cast(lick,u.npc,u.x,u.y)
						if held then return "basic",held end
					elseif not hurt_team and not bossish and not close_p and Runes and Runes.GetAll
						and has(Ability.GetBehavior(lick,false) or 0,B_UNIT) then
						local ok,runes=pcall(Runes.GetAll)
						if ok and type(runes)=="table" then
							for _,r in pairs(runes) do
								if Entity.IsEntity(r) and not Entity.IsDormant(r) then
									local p=Entity.GetAbsOrigin(r)
									if p and dist(hx,hy,p.x,p.y)<=range then
										local success,held=pcall(cast,lick,r)
										if success and held then return "basic",held end
									end
								end
							end
						end
					end
				end
			end
		end
		if want_song and can_sing then
			if not largo_switch_ult(hero, ult, ctx.push, ctx.tag, true, t) then return nil end
			-- Do NOT prematurely lock largo_mem.on / beat_t0 before the server actually enters Rhapsody:
			-- let frame-accurate largo_beat_tick capture the exact server activation tick & modifier CreationTime!
			largo_mem.prep,largo_mem.setup=nil,nil
			largo_mem.toggled_on_at = t
			largo_log("t=%.2f запрос на вход в ноты (boss=%s hp=%.2f ahp=%.2f) E=%s W=%s rescue=%s travel=%s after_ms=%d",t,tostring(bossish),ctx.hp,ahp,
				tostring(recent and recent.croak or false),tostring(recent and recent.frog or false),tostring(rescue==true),
				tostring(ctx.travel),after and math.floor((t-basic.at)*1000+0.5) or -1)
			return "song"
		end
		return nil
	end

	-- Inside Amphibian Rhapsody: check if we should exit song mode (turning a toggle OFF costs 0 mana!)
	local can_toggle_off = ult and Ability.GetLevel(ult) > 0 and not silenced
		and (Ability.IsHidden(ult) or (Ability.GetCooldown(ult) or 0) <= 0) and (t - (largo_mem.last_toggle or 0)) >= 1.8
	-- Wait for server confirmation if we just sent toggle-ON this tick (never strum while song slots are still hidden!)
	if not server_singing then
		return "songmode"
	end

	-- Strum on the exact phase-locked server beat FIRST so we never cut a beat short when cycling out!
	if largo_strum_on_beat(hero, ult, blitz, hustle, elixir, ctx, t) then
		return "song"
	end

	-- Exit Rhapsody if out of mana, or after >= 12.0s when team is healthy AND Frogstomp/Croak are back off cooldown
	-- AND we just played a beat (clean window > 0.25s before next beat, never right before a note!)
	if ctx.travel then return "songmode" end
	local heal_cost=elixir and (Ability.GetManaCost(elixir) or 0) or 0
	local attack_cost=blitz and (Ability.GetManaCost(blitz) or 0) or 0
	local mana_now=NPC.GetMana(hero)
	local dry=mana_now<(hurt_team and heal_cost or attack_cost+(#team.allies>0 and heal_cost or 0))
	-- Retain a payable heal through a brief lull when an ally is still recovering.
	if team.hurt>0 then largo_mem.injured_at=t end
	local recovering=elixir and heal_cost>0 and mana_now>=heal_cost and team.near<0.87
		and largo_mem.injured_at and t>=largo_mem.injured_at and t-largo_mem.injured_at<1.15
	-- Basic slots may be hidden during R. Recheck castability after switching back.
	local function back(ab, range)
		if not ab or Ability.GetLevel(ab)<=0 or (Ability.GetCooldown(ab) or 99)>0.12
			or (ctx.enabled and not ctx.enabled(ab)) or not fight.cast_window(ab,ctx)
			or mana_now<(Ability.GetManaCost(ab) or 0)+heal_cost+attack_cost+(Ability.GetManaCost(ult) or 0) then return false end
		if ab==croak then
			return not ctx.kiting and (bossish or heavy>0) and not has_croak_buff(hero)
		end
		if ab==frog and has(Ability.GetBehavior(ab,false) or 0,B_NO_TARGET) then
			local radius=special(ab,RADIUS_KEYS) or 0
			local delay=(Ability.GetCastPoint(ab,false) or 0.25)+0.18
			-- Use the same impact test as Frogstomp, even with a distant boss in focus.
			for _,v in ipairs(ctx.units) do
				if not v.immune and not v.decoy and not v.attack_only and v.visible~=false
					and dist(hx,hy,v.x+(v.vx or 0)*delay,v.y+(v.vy or 0)*delay)
						<=(radius>0 and radius or 260)+(v.hull or 24)*0.5 then return true end
			end
			return false
		end
		return best_enemy_for(ab,range)~=nil
	end
	local since_strum = t - (largo_mem.last_strum_at or 0)
	local clean_exit_win = (since_strum >= 0.08 and since_strum <= 0.45) or since_strum > 2.5
	local cycle_out = can_toggle_off and (not ctx.enabled or ctx.enabled(ult)) and not (ctx.wheels or ctx.dodge_pending or ctx.dodge_only or ctx.exit_rush
		or ctx.trapped or ctx.breakout or ctx.physical_only or ctx.last_hit or hurt_team or team.urgent or silenced)
		and (bossish or heavy>0 or #ctx.units>=2) and team.min>=0.88 and ctx.mana>=0.22
		and (not ctx.kiting or (bossish and ctx.hp>=0.9)) and clean_exit_win
		and t-(largo_mem.song_since or t)>=3.0
		and (back(frog,950) or back(croak,800) or (not ctx.kiting and back(lick,750)))
	local physical=ctx.physical_only==true
	for _,u in ipairs(ctx.units) do
		if (u.prio_destroy or u.attack_only) and (not ctx.focus or ctx.focus.npc==u.npc) then physical=true; break end
	end
	local finish_creep=not ctx.wheels and #ctx.units==1 and heavy==0 and not (ctx.units[1].big or ctx.units[1].hero or hurt_team or ctx.kiting) and clean_exit_win
		and t-(largo_mem.song_since or t)>=2.0
	local need_attack=not ctx.dodge_only and not urgent_heal and not silenced and (physical or finish_creep)
	if not ctx.dodge_only and can_toggle_off and (((dry or (ctx.mana < 0.08 and not urgent_heal)) and not recovering) or cycle_out or need_attack) then
		if not largo_switch_ult(hero, ult, ctx.push, ctx.tag, false, t) then return "songmode" end
		largo_mem.toggled_on_at = 0

		largo_mem.miss_streak = 0
		largo_log((dry or ctx.mana < 0.08) and "ноты выключены (мало маны)" or (need_attack and "выход из нот для атаки" or "выход из нот под готовый навык"))
		return "song"
	end
	return "songmode"
end

-- Frame-accurate rhythm beat strummer (called directly from OnUpdate before the 0.1s think throttle!)
function fight.largo_beat_tick(hero, tag, push, dodging, healing_only, enabled)
	largo_mem.rest=nil
	if not hero or not Entity.IsAlive(hero) then return false end
	local ult, blitz, hustle, elixir, frog, lick, croak = largo_kit(hero)
	if not ult or not (blitz or hustle or elixir) then return false end
	local t = GameRules.GetGameTime()
	if (largo_mem.last_seen or 0) > t + 30 then
		largo_mem.retry_until,largo_mem.failures=nil,0
		largo_mem.on, largo_mem.song_since, largo_mem.beat_t0, largo_mem.last_beat_idx = false, nil, nil, 0
		largo_mem.last_prev_tick, largo_mem.last_strum_at, largo_mem.miss_streak, largo_mem.using_pt = 0, 0, 0, false
		largo_mem.phase_off, largo_mem.phase_seq_idx, largo_mem.diag_song = 0, 1, false

	end
	-- Wait for REAL server Rhapsody activation (song slots unhidden or ult toggle ON) — never lock beat_t0 on optimistic toggled_on_at!
	local in_song = performing(ult,blitz,hustle,elixir)
	song_state(hero,ult,blitz,hustle,elixir,t,in_song)
	if not in_song then return false end

	local ctx = fight.context(hero, {}, nil, tag, push)
	support(hero,elixir,t)
	ctx.probe_room,ctx.enabled=true,enabled
	ctx.healing_only=healing_only
	ctx.dodge_only=dodging==true
	return largo_strum_on_beat(hero, ult, blitz, hustle, elixir, ctx, t)
end

-- Pause songs in the shop, airlock and ready-plate states.
function fight.largo_between_rounds(run)
	return run.in_airlock or run.task=="shop" or run.task=="plate" or run.task=="plate_go"
		or (run.task=="backstage" and (run.detail=="cross" or run.detail=="wait"))
		or (run.task=="wait" and run.detail=="backstage")
end

function fight.largo_rest(hero,tag)
	-- The shop and ready plates keep showing song slots even though the round is over.
	local m,t=largo_mem,GameRules.GetGameTime()
	if m.rest==hero then return end
	m.prep,m.health,m.in_fight_until,m.setup,m.basic=nil,nil,nil,nil,nil
	m.pending_toggle,m.hold_until,m.order_hero=nil,nil,nil
	local ult,blitz,hustle,elixir=largo_kit(hero)
	if not ult or not performing(ult,blitz,hustle,elixir) then
		m.rest=hero
		song_state(hero,ult,blitz,hustle,elixir,t,false)
		return
	end
	if fight.busy(hero) or NPC.HasState(hero,SILENCED) or NPC.IsStunned(hero) then return end
	m.rest=hero
	largo_switch_ult(hero,ult,false,tag,false,t)
	m.pending_toggle=nil
	song_state(hero,ult,blitz,hustle,elixir,t,false)
end

function fight.largo_idle(hero, tag, push, rescue, enabled)
	local ult, blitz, hustle, elixir = largo_kit(hero)
	if not ult or NPC.IsStunned(hero) or fight.busy(hero) then return false end
	local t = GameRules.GetGameTime()
	if not largo_is_singing(hero, ult, blitz, hustle, elixir, t) then
		song_state(hero,ult,blitz,hustle,elixir,t,false)
		if not rescue or Ability.GetLevel(ult)<=0 or (enabled and not enabled(ult)) then return false end
		local team=support(hero,elixir,t)
		local basic=largo_mem.basic
		local recent=basic and basic.hero==hero and t>=basic.at and t-basic.at<=2.2
		if not (elixir and (team.urgent or team.min<0.95) or hustle and (NPC.IsRunning(hero) or recent)) then return false end
	end
	-- NEVER treat Largo as idle/out-of-combat when called from sustain() inside combat_step or while enemies are nearby!
	if largo_mem.in_fight_until and t <= largo_mem.in_fight_until then
		return false
	end
	if #fight.enemies(hero, Entity.GetAbsOrigin(hero), 1200) > 0 then
		largo_mem.in_fight_until = t + 0.15
		return false
	end
	local ctx = fight.context(hero, {}, nil, tag, push)
	ctx.enabled=enabled
	return fight.largo_step(hero, ctx) == "song"
end
--#endregion
end
