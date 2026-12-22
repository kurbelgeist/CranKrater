-- rover.lua: the rules of CranKrater, plain Lua (no playdate global), so the
-- tests drive the real game with no stub. Rover.tick(R, input, dt) -> events.
--
-- A rover drives right along a moon road, leg by leg. The crank is the wheel:
-- turning forward speeds it up, back slows it, and with the crank still it
-- eases back to cruising speed. A jumps, B fires one shell up and one ahead.
-- A jump always lasts the same time (Rover.AIR), so how far it carries is
-- the speed you took off at: a wide crater asks for speed, a rock right
-- behind a crater asks you to come in slow. World x grows to the right; y is
-- the rover's height above the road. Course content comes from course.lua
-- (build_course.py, NEVER EDIT).

Rover = {}

-- ------------------------------------------------------------------ dials

Rover.VMIN, Rover.CRUISE, Rover.VMAX = 60, 115, 200   -- px/s
Rover.JUMPV, Rover.GRAV = 260, 700                     -- px/s, px/s^2
Rover.AIR = 2 * Rover.JUMPV / Rover.GRAV               -- 0.743 s in the air
Rover.HALF = 22                                        -- half the rover's wheelbase footprint
Rover.BODY = 15                                        -- half the body, for things from the sky
Rover.HEIGHT = 26                                      -- body height for hits
Rover.EDGE = 6                                         -- a wheel may hang this far into a crater
Rover.SHOT_UP, Rover.SHOT_FWD = 380, 360               -- shell speeds
Rover.RANGE = 250                                      -- a forward shell's reach
Rover.MAX_UP, Rover.MAX_FWD = 3, 1                     -- shells alive at once
Rover.ROLL = 55                                        -- a rolling boulder's speed (leg 1)
Rover.WAKE = 260                                       -- a roller starts rolling this far ahead
Rover.EXTRA = { 10000, 30000, 60000, 100000, 160000 }
Rover.LIVES = 3
Rover.CARD = 1.8                                       -- the leg card
Rover.DEATH = 1.6                                      -- the crash before the respawn

-- crank presets: A wheel (default), B heavy, C gears
Rover.PRESETS = {
	A = { gain = 0.9, coast = 50, name = "wheel" },
	B = { gain = 0.45, coast = 25, name = "heavy" },
	C = { gears = { 75, 118, 190 }, step = 75, name = "gears" },
}

-- per-leg hazards are authored; these dials scale with the lap (capped)
local function lapScale(R, base, per, cap)
	return math.min(cap, base * (1 + per * (R.lap - 1)))
end

-- ------------------------------------------------------------------ setup

local function ev(evs, kind, t)
	t = t or {}
	t.kind = kind
	evs[#evs + 1] = t
	return t
end

-- items of the current leg from x onward, fresh (rocks whole, rollers parked)
local function loadItems(R, fromX)
	local L = Course.legs[R.leg]
	R.items, R.waves = {}, {}
	for _, it in ipairs(L.items) do
		if it.x >= fromX then
			local c = { k = it.k, x = it.x, w = it.w, h = it.h, hp = it.hp, n = it.n }
			if c.k == "moth" or c.k == "diver" then R.waves[#R.waves + 1] = c else R.items[#R.items + 1] = c end
		end
	end
	R.moths, R.bombs, R.shots, R.puffs = {}, {}, {}, {}
end

function Rover.new(preset, seed)
	local R = {
		t = 0, preset = Rover.PRESETS[preset] and preset or "A",
		leg = 1, lap = 1, lives = Rover.LIVES, score = 0, extra = 1,
		x = 40, v = Rover.CRUISE, y = 0, vy = 0, air = false,
		gear = 2, gearAcc = 0,
		lit = 0, check = 40, legTime = 0,
		card = Rover.CARD, clear = nil, dead = 0, over = false, overT = 0,
		rng = seed or 7, cooldown = 0, jumped = {},
	}
	loadItems(R, 0)
	return R
end

function Rover.setPreset(R, p) if Rover.PRESETS[p] then R.preset = p end end

local function rand(R)
	-- (integers only: Playdate numbers are 32-bit, and "% 2^31" makes a float there)
	R.rng = (R.rng * 1103515245 + 12345) & 0x7fffffff
	return (R.rng >> 7) / 16777216
end

function Rover.leg(R) return Course.legs[R.leg] end

-- the beacons of the current leg (four, the last at the leg's end)
function Rover.beacons(R) return Course.legs[R.leg].beacons end

-- ------------------------------------------------------------------ helpers

local function addScore(R, evs, pts, x, y)
	R.score = R.score + pts
	ev(evs, "points", { pts = pts, x = x, y = y })
	while Rover.EXTRA[R.extra] and R.score >= Rover.EXTRA[R.extra] do
		R.extra = R.extra + 1
		R.lives = R.lives + 1
		ev(evs, "extra")
	end
end

local function crash(R, evs, why)
	if R.dead > 0 or R.over then return end
	R.dead = Rover.DEATH
	R.why = why
	ev(evs, "crash", { why = why, x = R.x })
end

local function respawn(R, evs)
	R.lives = R.lives - 1
	if R.lives <= 0 then
		R.over, R.overT = true, 0
		ev(evs, "over", { score = R.score, leg = R.leg, lap = R.lap })
		return
	end
	R.x, R.v, R.y, R.vy, R.air = R.check, Rover.CRUISE, 0, 0, false
	R.gear, R.gearAcc = 2, 0
	-- respawn: everything past the last beacon comes back as it was
	loadItems(R, R.check + 1)
	ev(evs, "respawn")
end

-- the next leg, or the next lap with the dials turned up
local function nextLeg(R, evs)
	R.leg = R.leg + 1
	if R.leg > #Course.legs then
		R.leg, R.lap = 1, R.lap + 1
		ev(evs, "lap", { lap = R.lap })
	end
	R.x, R.check, R.lit, R.legTime = 40, 40, 0, 0
	R.v, R.y, R.vy, R.air = Rover.CRUISE, 0, 0, false
	R.clear, R.card = nil, Rover.CARD
	loadItems(R, 0)
	ev(evs, "leg", { leg = R.leg, lap = R.lap })
end

-- ------------------------------------------------------------------ speed

local function drive(R, inp, dt, evs)
	local P = Rover.PRESETS[R.preset]
	local c = inp.crank or 0
	if P.gears then
		R.gearAcc = R.gearAcc + c
		if (c > 0 and R.gearAcc < 0) or (c < 0 and R.gearAcc > 0) then R.gearAcc = c end
		if inp.rightP then R.gearAcc = P.step end
		if inp.leftP then R.gearAcc = -P.step end
		if R.gearAcc >= P.step and R.gear < #P.gears then
			R.gear, R.gearAcc = R.gear + 1, 0
			ev(evs, "gear", { gear = R.gear })
		elseif R.gearAcc <= -P.step and R.gear > 1 then
			R.gear, R.gearAcc = R.gear - 1, 0
			ev(evs, "gear", { gear = R.gear })
		end
		local want = P.gears[R.gear]
		local d = want - R.v
		local step = 300 * dt
		R.v = R.v + math.max(-step, math.min(step, d))
	else
		if c ~= 0 then
			R.v = R.v + c * P.gain
		elseif inp.right then
			R.v = R.v + 260 * dt
		elseif inp.left then
			R.v = R.v - 260 * dt
		else
			-- the crank still: ease back to cruising speed
			local d = Rover.CRUISE - R.v
			local step = P.coast * dt
			R.v = R.v + math.max(-step, math.min(step, d))
		end
	end
	R.v = math.max(Rover.VMIN, math.min(Rover.VMAX, R.v))
end

-- ------------------------------------------------------------------ hazards

local function overlapsRover(R, x0, x1)
	return x1 > R.x - Rover.HALF + 4 and x0 < R.x + Rover.HALF - 4
end

local function hazards(R, evs, dt)
	local roll = lapScale(R, Rover.ROLL * (Course.legs[R.leg].roll or 1), 0.15, 95)
	for i = #R.items, 1, -1 do
		local it = R.items[i]
		if it.k == "roller" and it.hp > 0 and (it.rolling or it.x - R.x < Rover.WAKE) then
			it.rolling = true
			it.x = it.x - roll * dt
			it.spin = (it.spin or 0) + roll * dt
		end
		if it.k == "crater" then
			if not R.air and R.x > it.x + Rover.EDGE and R.x < it.x + it.w - Rover.EDGE then
				crash(R, evs, "crater")
				return
			end
			-- a crater crossed in the air is worth a little, once
			if R.air and not it.done and R.x > it.x + it.w then
				it.done = true
				addScore(R, evs, 50, it.x + it.w / 2, 0)
			end
		elseif it.hp > 0 then
			if overlapsRover(R, it.x, it.x + it.w) and R.y < it.h - 2 then
				crash(R, evs, it.k)
				return
			end
		end
		if it.x + (it.w or 0) < R.x - 300 then table.remove(R.items, i) end
	end
end

-- a bomb that lands ahead of the rover leaves a fresh small crater
local function pock(R, evs, x)
	if x > R.x + 40 then
		local c = { k = "crater", x = math.floor(x - 14), w = 28, h = 0, hp = 0, fresh = true }
		local at = #R.items + 1
		for i, it in ipairs(R.items) do if it.x > c.x then at = i break end end
		table.insert(R.items, at, c)
		ev(evs, "pock", { x = x })
	else
		ev(evs, "puff", { x = x })
	end
	R.puffs[#R.puffs + 1] = { x = x, t = 0 }
end

-- ------------------------------------------------------------------ the sky

-- a wave of moths (drop bombs) or divers (swoop at the rover) is triggered
-- when the rover reaches its x; they fly relative to the rover, ahead of it
local function sky(R, evs, dt)
	local L = Course.legs[R.leg]
	for i = #R.waves, 1, -1 do
		local w = R.waves[i]
		if R.x >= w.x then
			for j = 1, w.n do
				R.moths[#R.moths + 1] = {
					k = w.k, rel = 260 + j * 46, h = 130 + (j % 3) * 18, phase = j * 1.7 + rand(R) * 6,
					t = -j * 0.35, drop = 1.2 + j * 0.7, hp = 1, life = 0,
				}
			end
			ev(evs, "wave", { k = w.k, n = w.n })
			table.remove(R.waves, i)
		end
	end
	local every = lapScale(R, L.drop or 2.6, -0.12, 99)
	every = math.max(1.2, every)
	local bombV = lapScale(R, 80, 0.12, 140)
	for i = #R.moths, 1, -1 do
		local m = R.moths[i]
		m.t, m.life = m.t + dt, m.life + dt
		if m.t >= 0 then
			if m.k == "diver" and m.life > 3.2 and not m.dive then
				-- the dive commits to a line in the world: speed changes dodge it
				m.dive = { wx = R.x + m.rel + (m.wx or 0), vx = -50, vh = -110 }
				m.wx = 0
				ev(evs, "dive")
			end
			if m.dive then
				m.dive.wx = m.dive.wx + m.dive.vx * dt
				m.rel = m.dive.wx - R.x
				m.h = m.h + m.dive.vh * dt
				m.dive.vh = m.dive.vh - 60 * dt
			else
				-- hover ahead of the rover on a slow figure of eight, drifting in
				local home = -10 + (m.phase * 37) % 150
				m.rel = m.rel + (home - m.rel) * math.min(1, dt * 0.8)
				m.wx = math.sin(m.life * 1.3 + m.phase) * 40
				m.wy = math.sin(m.life * 2.6 + m.phase) * 10
				m.drop = m.drop - dt
				local cap = math.min(4, 2 + R.leg // 4 + (R.lap - 1))
				if m.drop <= 0 and #R.bombs < cap and m.life < 14 and m.rel + (m.wx or 0) > -20 and m.rel + (m.wx or 0) < 150 then
					m.drop = every + rand(R) * 1.2
					R.bombs[#R.bombs + 1] = { x = R.x + m.rel + (m.wx or 0), h = m.h + (m.wy or 0) - 8, v = bombV }
					ev(evs, "drop")
				end
				-- after a while a wave leaves upward
				if m.life > 15 then m.h = m.h + 80 * dt end
			end
		end
		local mx, mh = R.x + m.rel + (m.wx or 0), m.h + (m.wy or 0)
		m.x, m.y = mx, mh
		-- a diver that reaches the rover's height is a hit if it is on it
		if m.dive and mh < Rover.HEIGHT + R.y + 4 and mh > R.y - 4 and math.abs(mx - R.x) < Rover.BODY + 6 then
			crash(R, evs, "diver")
			table.remove(R.moths, i)
		elseif mh > 260 or mh < -10 or m.rel < -60 then
			table.remove(R.moths, i)
		end
	end
	for i = #R.bombs, 1, -1 do
		local b = R.bombs[i]
		b.h = b.h - b.v * dt
		if b.h < Rover.HEIGHT + R.y and b.h > R.y - 2 and math.abs(b.x - R.x) < Rover.BODY then
			crash(R, evs, "bomb")
			table.remove(R.bombs, i)
		elseif b.h <= 0 then
			pock(R, evs, b.x)
			table.remove(R.bombs, i)
		end
	end
end

-- ------------------------------------------------------------------ shots

local function fire(R, evs)
	local up, fwd = 0, 0
	for _, s in ipairs(R.shots) do if s.up then up = up + 1 else fwd = fwd + 1 end end
	local any = false
	if up < Rover.MAX_UP then
		R.shots[#R.shots + 1] = { up = true, x = R.x - 4, h = R.y + Rover.HEIGHT + 2 }
		any = true
	end
	if fwd < Rover.MAX_FWD then
		R.shots[#R.shots + 1] = { x = R.x + Rover.HALF + 4, h = R.y + 12, from = R.x }
		any = true
	end
	if any then ev(evs, "fire") end
end

local function shots(R, evs, dt)
	for i = #R.shots, 1, -1 do
		local s = R.shots[i]
		local gone = false
		if s.up then
			s.h = s.h + Rover.SHOT_UP * dt
			s.x = s.x + R.v * dt
			for j = #R.moths, 1, -1 do
				local m = R.moths[j]
				if m.t >= 0 and math.abs(m.x - s.x) < 13 and math.abs(m.y - s.h) < 11 then
					addScore(R, evs, m.k == "diver" and 300 or 200, m.x, m.y)
					ev(evs, "pop", { x = m.x, y = m.y, k = m.k })
					table.remove(R.moths, j)
					gone = true
					break
				end
			end
			if not gone then
				for j = #R.bombs, 1, -1 do
					local b = R.bombs[j]
					if math.abs(b.x - s.x) < 7 and math.abs(b.h - s.h) < 9 then
						addScore(R, evs, 50, b.x, b.h)
						ev(evs, "flak", { x = b.x, y = b.h })
						table.remove(R.bombs, j)
						gone = true
						break
					end
				end
			end
			if s.h > 250 then gone = true end
		else
			s.x = s.x + (R.v + Rover.SHOT_FWD) * dt
			for _, it in ipairs(R.items) do
				if it.k ~= "crater" and it.k ~= "mine" and it.hp > 0 and s.x >= it.x and s.x <= it.x + it.w + 6 and s.h < it.h + 4 then
					it.hp = it.hp - 1
					gone = true
					if it.hp <= 0 then
						local pts = ({ rock = 100, boulder = 300, roller = 200 })[it.k] or 100
						addScore(R, evs, pts, it.x + it.w / 2, it.h)
						ev(evs, "smash", { x = it.x + it.w / 2, k = it.k })
					else
						ev(evs, "chip", { x = it.x, k = it.k })
					end
					break
				end
			end
			if s.x > s.from + Rover.RANGE + R.v * 0.7 then gone = true end
		end
		if gone then table.remove(R.shots, i) end
	end
end

-- ------------------------------------------------------------------ tick

function Rover.tick(R, inp, dt)
	local evs = {}
	R.t = R.t + dt
	for i = #R.puffs, 1, -1 do
		R.puffs[i].t = R.puffs[i].t + dt
		if R.puffs[i].t > 0.5 then table.remove(R.puffs, i) end
	end
	if R.over then
		R.overT = R.overT + dt
		-- a fresh press only (bP): B held to keep firing must not skip the screen
		-- or a third of a turn, once the hand that was driving has come to rest
		local turn = math.abs(inp.crank or 0)
		if turn < 0.5 then R.overRest = true
		elseif R.overRest and R.overT > 1.5 then R.overCrank = (R.overCrank or 0) + turn end
		if R.overT > 1.5 and (inp.a or inp.bP or (R.overCrank or 0) > 120) then ev(evs, "restart") end
		return evs
	end
	if R.clear then
		-- the leg tally: the bonus counts down into the score
		local C = R.clear
		C.t = C.t + dt
		if C.t > 0.8 and C.left > 0 then
			local step = math.min(C.left, math.max(10, math.floor(C.bonus * dt / 1.2 / 10) * 10))
			C.left = C.left - step
			R.score = R.score + step
			if math.floor(C.t * 12) ~= math.floor((C.t - dt) * 12) then ev(evs, "tally") end
			while Rover.EXTRA[R.extra] and R.score >= Rover.EXTRA[R.extra] do
				R.extra, R.lives = R.extra + 1, R.lives + 1
				ev(evs, "extra")
			end
		end
		if C.left == 0 and not C.stamped then C.stamped = true; ev(evs, "stamp") end
		if C.t > 4.2 or ((inp.a or inp.bP) and C.t > 1.2) then
			if C.left > 0 then
				R.score = R.score + C.left; C.left = 0
				while Rover.EXTRA[R.extra] and R.score >= Rover.EXTRA[R.extra] do
					R.extra, R.lives = R.extra + 1, R.lives + 1
					ev(evs, "extra")
				end
			end
			nextLeg(R, evs)
		end
		return evs
	end
	if R.dead > 0 then
		R.dead = R.dead - dt
		for _, m in ipairs(R.moths) do m.rel = m.rel + 120 * dt end
		if R.dead <= 0 then respawn(R, evs) end
		return evs
	end
	if R.card > 0 then R.card = R.card - dt end
	R.legTime = R.legTime + dt

	drive(R, inp, dt, evs)
	if (inp.a or inp.up) and not R.air then
		R.air, R.vy = true, Rover.JUMPV
		ev(evs, "jump", { v = R.v })
	end
	if R.air then
		R.y = R.y + R.vy * dt
		R.vy = R.vy - Rover.GRAV * dt
		if R.y <= 0 then
			R.y, R.vy, R.air = 0, 0, false
			ev(evs, "land", { v = R.v })
		end
	end
	R.x = R.x + R.v * dt
	R.cooldown = math.max(0, R.cooldown - dt)
	if inp.b and R.cooldown <= 0 then
		fire(R, evs)
		R.cooldown = 0.12
	end
	shots(R, evs, dt)
	hazards(R, evs, dt)
	if R.dead > 0 then return evs end
	sky(R, evs, dt)
	if R.dead > 0 then return evs end

	-- beacons: each one lit is a checkpoint; the fourth ends the leg
	local B = Rover.beacons(R)
	while R.lit < #B and R.x >= B[R.lit + 1] do
		R.lit = R.lit + 1
		R.check = B[R.lit]
		addScore(R, evs, 500, B[R.lit], 60)
		ev(evs, "beacon", { n = R.lit })
		if R.lit == #B then
			local par = Course.legs[R.leg].par
			local bonus = 1000 * R.leg + math.max(0, math.floor((par - R.legTime) * 10)) * 10
			R.clear = { t = 0, bonus = bonus, left = bonus, time = R.legTime, par = par, under = R.legTime <= par }
			R.moths, R.bombs, R.shots = {}, {}, {}
			ev(evs, "clear", { leg = R.leg, time = R.legTime, par = par, bonus = bonus })
		end
	end
	return evs
end

-- ------------------------------------------------------------------ pilot

-- the attract demo's driver and the probe's player: plans its speed for the
-- next thing ahead, jumps so the rover's centre lands mid-way past it, and
-- keeps firing while there is anything to hit. skill 0..1 blurs its timing.
function Rover.pilot(R, skill, dt)
	skill = skill or 1
	dt = dt or 1 / 30
	local inp = { crank = 0 }
	if R.over then inp.a = R.overT > 2; return inp end
	if R.clear then inp.a = R.clear.t > 1.5; return inp end
	if R.dead > 0 then return inp end
	local T = Rover.AIR
	local want = Rover.CRUISE
	local target, tx
	for _, it in ipairs(R.items) do
		local blocks = it.k == "crater" or it.k == "mine" or (it.hp > 0)
		if blocks and it.x + (it.w or 0) > R.x - Rover.EDGE then
			target = it
			break
		end
	end
	local fireAt = false
	for _, it in ipairs(R.items) do
		if it.hp > 0 and it.k ~= "mine" and it.k ~= "crater" and it.x > R.x and it.x - R.x < Rover.RANGE + 60 then fireAt = true break end
	end
	-- an upward shell rises from the rover and keeps its pace: fire when
	-- the rover will be under the target as the shell reaches its height
	for _, m in ipairs(R.moths) do
		if m.t >= 0 and m.x and m.y then
			local fall = m.dive and -m.dive.vh or 0
			local tm = (m.y - R.y - Rover.HEIGHT) / (Rover.SHOT_UP + fall)
			local mvx = m.dive and m.dive.vx or 0
			local mv = m.dive and mvx or R.v * 0.9
			if tm > 0 and math.abs(R.x + R.v * tm - (m.x + mv * tm)) < 9 then inp.flak = true end
			-- a diver coming down on the rover: be somewhere else when it lands
			if m.dive and fall > 0 then
				local tl = (m.y - Rover.HEIGHT) / fall
				local lx = m.x + mvx * tl
				if math.abs(R.x + R.v * tl - lx) < Rover.BODY + 14 then m.threat = lx else m.threat = nil end
			end
		end
	end
	if target then
		local d = target.x - R.x
		local span = target.k == "crater" and (target.w - 2 * Rover.EDGE + 12) or (target.w + 2 * Rover.HALF)
		-- speed: wide enough craters need a run-up; a rock comes in slow
		local need = span / T * 1.12
		if target.k == "crater" then
			want = math.max(Rover.CRUISE, math.min(Rover.VMAX, need + 10))
		end
		local shootable = target.k ~= "crater" and target.k ~= "mine"
		if shootable and d < Rover.RANGE + 90 then fireAt = true end
		-- the next thing right behind this one: land short of it
		-- jump: centre the flight over the hazard
		local mid
		if target.k == "crater" then mid = target.x + target.w / 2 else mid = target.x + target.w / 2 end
		-- a roller closes on the rover: plan on the closing speed
		local close = R.v
		if target.k == "roller" then close = R.v + Rover.ROLL * (Course.legs[R.leg].roll or 1) * math.min(1.73, 1 + 0.15 * (R.lap - 1)) end
		local takeoff = mid - close * T / 2
		if target.k == "crater" then takeoff = math.min(takeoff, target.x + Rover.EDGE - 2) end
		if not shootable or target.hp > 1 or d < 70 then
			local slop = (1 - skill) * 18
			if R.x + slop >= takeoff - close * dt and R.x < mid then inp.a = true end
		end
	end
	-- would this jump fly into a falling bomb? then wait while the hazard allows
	if inp.a and not R.air and target then
		for _, b in ipairs(R.bombs) do
			for k = 1, 10 do
				local tt = T * k / 10
				local ry = Rover.JUMPV * tt - Rover.GRAV * tt * tt / 2
				local bh = b.h - b.v * tt
				if math.abs(R.x + R.v * tt - b.x) < Rover.BODY + 2 and bh < ry + Rover.HEIGHT and bh > ry - 2 then
					local latest = target.k == "crater" and (target.x + Rover.EDGE - 4) or (target.x - Rover.HALF - 2)
					if R.x + R.v * dt * 2 < latest then inp.a = false end
					inp.flak = true
				end
			end
		end
	end
	if R.air and R.y < 6 then inp.a = false end
	-- a bomb that will meet the rover: shoot it if it is overhead, else
	-- change speed so the rover is somewhere else when it lands
	local craterSoon = target and target.k == "crater" and target.x - R.x < 160
	for _, b in ipairs(R.bombs) do
		local tb = (b.h - Rover.HEIGHT) / b.v
		if tb > 0 then
			local at = R.x + R.v * tb
			if math.abs(at - b.x) < Rover.BODY + 12 then
				-- an upward shell meets it if fired when the rover will be under it
				local tm = (b.h - (R.y + Rover.HEIGHT)) / (Rover.SHOT_UP + b.v)
				if tm > 0 and math.abs(R.x + R.v * tm - b.x) < 11 then inp.flak = true end
				if not craterSoon then
					local fast = R.x + math.min(Rover.VMAX, R.v + 70) * tb - b.x
					local slow = R.x + math.max(Rover.VMIN, R.v - 70) * tb - b.x
					want = (math.abs(fast) > math.abs(slow)) and Rover.VMAX or Rover.VMIN
				end
			end
		end
	end
	-- in the air the crank still sets the speed: pick the one that lands past
	-- the crater and is not under a bomb on the way down
	if R.air then
		local tl = (R.vy + math.sqrt(R.vy * R.vy + 2 * Rover.GRAV * R.y)) / Rover.GRAV
		local best, bestScore
		for _, v in ipairs({ R.v, Rover.VMAX, Rover.VMIN, Rover.CRUISE }) do
			local land = R.x + v * tl
			local ok = true
			for _, it in ipairs(R.items) do
				if it.k == "crater" and land > it.x + Rover.EDGE and land < it.x + it.w - Rover.EDGE then ok = false end
			end
			if ok then
				local clear = 999
				for _, b in ipairs(R.bombs) do
					for k = 0, 8 do
						local tt = tl * k / 8
						local ry = R.y + R.vy * tt - Rover.GRAV * tt * tt / 2
						local bh = b.h - b.v * tt
						if bh < ry + Rover.HEIGHT + 6 and bh > ry - 6 then
							clear = math.min(clear, math.abs(R.x + v * tt - b.x))
						end
					end
				end
				if not bestScore or clear > bestScore + 4 then best, bestScore = v, clear end
			end
		end
		if best and bestScore < 999 then want = best; craterSoon = true end
	end
	for _, m in ipairs(R.moths) do
		if m.threat and not craterSoon then
			want = (m.threat > R.x) and Rover.VMIN or Rover.VMAX
		end
	end
	local dv = want - R.v
	local P = Rover.PRESETS[R.preset]
	if P.gears then
		local g = dv > 25 and 1 or (dv < -25 and -1 or 0)
		inp.crank = g * 40
	else
		inp.crank = math.max(-30, math.min(30, dv / P.gain * 0.5))
		if math.abs(dv) < 4 then inp.crank = 0 end
	end
	if fireAt then inp.b = (math.floor(R.t * 8) % 2 == 0) end
	if inp.flak then inp.b, inp.flak = true, nil end
	return inp
end
