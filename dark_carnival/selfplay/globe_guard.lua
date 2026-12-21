return function(scope)
local run, ui, side = scope.run, scope.ui, scope.side
local dash = "dark_carnival_rolling_globe_mad_dash"
local mount = "modifier_dark_carnival_rolling_globe_on_ball"

-- Mad Dash locks facing. A fast roll, an ordinary turn or a single bump is not a gust.
-- Require sustained displacement against the direction the dash would actually push.
function side.sample_drift(hero, t)
	local g = side.globe
	if not run.minigame or side.globe_done or not ui.sideshows:Get() or not Entity.IsAlive(hero)
		or NPC.IsStunned(hero) or not (NPC.HasModifier(hero, mount) or NPC.GetAbility(hero, dash)) then
		g.drift = nil
		return
	end
	local prev = g.drift
	local dt = prev and t - prev.t or 0
	if prev and prev.hero == hero and dt >= 0 and dt < 0.05 then return end
	local p, f = Entity.GetAbsOrigin(hero), Entity.GetRotation(hero):GetForward()
	local cur = {hero=hero, x=p.x, y=p.y, fx=f.x, fy=f.y, t=t}
	g.drift = cur
	if not prev or prev.hero ~= hero or dt < 0.05 or dt > 0.25 or f.x*prev.fx + f.y*prev.fy < 0.94 then return end
	local vx, vy = (p.x-prev.x)/dt, (p.y-prev.y)/dt
	if vx*vx + vy*vy > 1100*1100 then return end
	local against = -(vx*f.x + vy*f.y)
	if against < 55 then return end
	cur.against = against
	-- After a turn the ball coasts briefly, but its reverse speed decays.
	if prev.against and against >= prev.against * (1 - 0.6*dt) then
		cur.since = prev.since or prev.t
		cur.confirmed = t - cur.since >= 0.16 and against >= 75
	end
end

function side.block_dash(data)
	if ui.native_games:Get() then return false end
	if not run.on or not ui.enable:Get() or not ui.sideshows:Get() or not data or not data.ability
		or data.order ~= Enum.UnitOrder.DOTA_UNIT_ORDER_CAST_NO_TARGET or not data.identifier
		or data.identifier == "" or data.identifier == "dc_combo" then return false end
	local hero = Heroes.GetLocal()
	if not hero or (data.npc and data.npc ~= hero) or (data.player and data.player ~= Players.GetLocal())
		or data.ability ~= NPC.GetAbility(hero, dash) then return false end
	local t = scope.now()
	local g = side.globe
	local sample = g.drift
	local allow = sample and sample.confirmed and sample.hero == hero and t >= sample.t and t - sample.t < 0.16
	if allow then
		local f = Entity.GetRotation(hero):GetForward()
		allow = f.x*sample.fx + f.y*sample.fy >= 0.94 and not NPC.IsStunned(hero)
	end
	if not g.dash_log or t >= g.dash_log then
		g.dash_log = t + 1
		scope.log("globe dash", allow and "against drift" or "blocked: no drift", data.identifier)
	end
	return not allow
end
end
