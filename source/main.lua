-- main.lua: CranKrater. The only module that touches playdate: input,
-- drawing, sound, music, save, system menu. The rules live in rover.lua
-- (plain Lua); the course in course.lua (build_course.py); sprite sizes in
-- sprites.lua (art/export_sprites.py).
--
-- The title is live: the pilot drives a real run behind the logo. Crank or A
-- starts; left/right picks a leg already reached. System menu: "crank" (wheel
-- / heavy / gears = presets A/B/C) and "music".

import "CoreLibs/graphics"
import "course"
import "rover"
import "sprites"

local pd <const> = playdate
local gfx <const> = pd.graphics
local snd <const> = playdate.sound
local W <const>, B <const> = gfx.kColorWhite, gfx.kColorBlack

local GY <const> = 188              -- the road's top edge on screen
local GREY <const> = { 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55 }
local DARK <const> = { 0x88, 0x00, 0x22, 0x00, 0x88, 0x00, 0x22, 0x00 }
local HATCH <const> = { 0x11, 0x22, 0x44, 0x88, 0x11, 0x22, 0x44, 0x88 }

-- ------------------------------------------------------------------ save

local CRANK <const> = { wheel = "A", heavy = "B", gears = "C" }
local function loadSave()
	local d = pd.datastore.read() or {}
	local function num(v, hi) return type(v) == "number" and v >= 0 and v < (hi or 1e9) and math.floor(v) or 0 end
	return {
		best = num(d.best), bestLeg = num(d.bestLeg, 1000),
		reached = math.max(1, math.min(#Course.legs, num(d.reached, 100))),
		crank = CRANK[d.crank] and d.crank or "wheel",
		music = d.music ~= false,
	}
end
save = loadSave()
local function writeSave() pd.datastore.write(save) end

local function seed() return pd.getSecondsSinceEpoch and (pd.getSecondsSinceEpoch() % 100000 + 7) or 7 end
R = Rover.new(CRANK[save.crank], seed())
mode = "title"                      -- "title" | "play"
startLeg = 1
local titleT, newBest = 0, false
local lastCrank = pd.getCrankPosition()
local lastMs = pd.getCurrentTimeMilliseconds()
local pops, bursts, debris = {}, {}, {}
local shake, flash = 0, 0
local camX = 0                      -- the rover's screen x, eased with speed
local putt = 0                      -- wheel travel since the last engine note

pd.display.setRefreshRate(30)

-- ------------------------------------------------------------------ art

local fonts = {
	big = gfx.font.new("fonts/Roobert-24-Medium"),
	mid = gfx.font.new("fonts/Roobert-20-Medium"),
	bold = gfx.font.new("fonts/Roobert-11-Bold"),
	small = gfx.font.new("fonts/Roobert-10-Bold"),
	tiny = gfx.font.new("fonts/Nontendo-Bold"),
}
local roverImg = gfx.imagetable.new("images/rover")
local mothImg = gfx.imagetable.new("images/moth")
local thingImg = gfx.imagetable.new("images/thing")
local fxImg = gfx.imagetable.new("images/fx")
local beaconImg = gfx.imagetable.new("images/beacon")
local planet = gfx.image.new("images/planet")
local ridge = gfx.image.new("images/ridge")
local hills = gfx.image.new("images/hills")
local ground = gfx.image.new("images/ground")
local logo = gfx.image.new("images/logo")
local THING <const> = { rock = 1, boulder = 2, roller = 3, mine = 4 }

local function text(s, x, y, font, align, black)
	font = font or fonts.bold
	gfx.setImageDrawMode(black and gfx.kDrawModeFillBlack or gfx.kDrawModeFillWhite)
	local w = font:getTextWidth(s)
	if align == "center" then x = x - w // 2 elseif align == "right" then x = x - w end
	font:drawText(s, x, y)
	gfx.setImageDrawMode(gfx.kDrawModeCopy)
	return w
end

-- a table frame drawn with its bottom centre at (x, y)
local function sprite(tbl, meta, i, x, y, flip)
	local img = tbl:getImage(i)
	img:draw(math.floor(x) - meta.cw // 2, math.floor(y) - meta.ch, flip or gfx.kImageUnflipped)
end

local function sx(wx) return wx - (R.x - camX) end

local STARS = {}
for i = 1, 46 do STARS[i] = { (i * 89 + i * i * 7) % 400, 18 + (i * 37 + i * i) % 96, i % 5 } end

local function drawSky()
	gfx.clear(B)
	gfx.setColor(W)
	for _, s in ipairs(STARS) do
		local x = (s[1] - (R.x * 0.02)) % 400
		if (math.floor(R.t * 2) + s[3]) % 9 ~= 0 then gfx.fillRect(x, s[2], 1, 1) end
		if s[3] == 0 then gfx.fillRect(x - 1, s[2], 3, 1); gfx.fillRect(x, s[2] - 1, 1, 3) end
	end
	planet:draw(14, 22)
	-- far ridge and near hills scroll slower than the road
	local rw = ridge:getSize()
	local ox = -math.floor(R.x * 0.12) % rw
	ridge:draw(ox - rw, 96); ridge:draw(ox, 96)
	local hw = hills:getSize()
	ox = -math.floor(R.x * 0.3) % hw
	hills:draw(ox - hw, 118); hills:draw(ox, 118)
end

-- the road: a white mass with pits scrolling at road speed, craters cut in
local function drawRoad()
	local gw = ground:getSize()
	local ox = -math.floor(R.x - camX) % gw
	for x = ox - gw, 400, gw do ground:draw(x, GY) end
	for _, it in ipairs(R.items) do
		if it.k == "crater" then
			local x0, x1 = math.floor(sx(it.x)), math.floor(sx(it.x + it.w))
			if x1 > -10 and x0 < 410 then
				gfx.setColor(B)
				gfx.fillPolygon(x0, GY, x1, GY, x1 - 7, 240, x0 + 7, 240)
				-- hatched walls catch the light
				gfx.setPattern(HATCH)
				gfx.fillPolygon(x0, GY, x0 + 6, GY, x0 + 13, 240, x0 + 7, 240)
				gfx.fillPolygon(x1 - 6, GY, x1, GY, x1 - 7, 240, x1 - 13, 240)
				gfx.setColor(B)
				gfx.drawLine(x0, GY, x0 + 7, 240)
				gfx.drawLine(x1, GY, x1 - 7, 240)
			end
		end
	end
	-- the road's top edge
	gfx.setColor(W)
	gfx.fillRect(0, GY, 400, 1)
end

local function drawBeacons()
	local L = Rover.leg(R)
	for n, bx in ipairs(L.beacons) do
		local x = sx(bx)
		if x > -20 and x < 420 then
			local lit = n <= R.lit
			sprite(beaconImg, Sprites.beacon, lit and 2 or 1, x, GY + 1)
			if lit and math.floor(R.t * 4) % 2 == 0 then
				gfx.setColor(W)
				gfx.drawCircleAtPoint(x, GY - Sprites.beacon.ch + 6, 9)
			end
		end
	end
end

local function drawThings()
	for _, it in ipairs(R.items) do
		if it.k ~= "crater" and it.hp > 0 then
			local x = sx(it.x + it.w / 2)
			if x > -30 and x < 430 then
				local flip = gfx.kImageUnflipped
				if it.k == "roller" then
					local q = math.floor((it.spin or 0) / 9) % 4
					flip = ({ gfx.kImageUnflipped, gfx.kImageFlippedX, gfx.kImageFlippedXY, gfx.kImageFlippedY })[q + 1]
				end
				if it.k == "mine" and math.floor(R.t * 3) % 2 == 0 then
					sprite(thingImg, Sprites.thing, 4, x, GY + 1)
					gfx.setColor(W)
					if x > 1 and x < 399 then gfx.fillRect(math.floor(x) - 1, GY - 9, 3, 2) end
				else
					sprite(thingImg, Sprites.thing, THING[it.k], x, GY + 1, flip)
				end
			end
		end
	end
end

-- where a jump started now would land: the core skill, shown on the road
-- where a jump started now would land: the core skill, drawn as the flight
-- itself (a dotted arc) and a bold marker on the road
local function drawReach()
	if R.air or R.dead > 0 or R.clear or R.over or R.card > 0 then return end
	local reach = R.v * Rover.AIR
	gfx.setColor(W)
	-- the arc stays in the black strip above the road (y 152..186)
	for i = 3, 8 do
		local t = Rover.AIR * i / 9
		local h = Rover.JUMPV * t - Rover.GRAV * t * t / 2
		local x = math.floor(camX + R.v * t)
		if x > camX + Sprites.rover.cw // 2 + 2 then
			gfx.fillRect(x, math.floor(GY - 6 - h * 0.6), 2, 2)
		end
	end
	local x = math.floor(camX + reach)
	gfx.setColor(B)
	gfx.fillTriangle(x - 6, GY + 12, x + 6, GY + 12, x, GY + 3)
	gfx.fillRect(x - 6, GY + 13, 13, 2)
end

local function drawRover()
	if R.over then return end
	local x, y = camX, GY + 1 - math.floor(R.y)
	if R.dead > 0 then
		sprite(roverImg, Sprites.rover, 4, x, GY + 1)
		return
	end
	local frame
	if R.air then frame = 3 else frame = (math.floor(R.x / 7) % 2 == 0) and 1 or 2 end
	local bob = (not R.air and frame == 2) and 1 or 0
	sprite(roverImg, Sprites.rover, frame, x, y + bob)
end

local function drawSky2()
	-- shells
	gfx.setColor(W)
	for _, s in ipairs(R.shots) do
		local x = math.floor(sx(s.x))
		local y = GY - math.floor(s.h)
		if y < 0 or x < -16 or x > 416 then
			-- gone off screen: nothing to draw
		elseif s.up then gfx.fillRect(x - 1, y - 6, 3, 7)
		else gfx.fillRect(x - 6, y - 1, 8, 3); gfx.fillRect(x - 14, y, 5, 1) end
	end
	for _, b in ipairs(R.bombs) do
		sprite(fxImg, Sprites.fx, 1, sx(b.x), GY - b.h + Sprites.fx.ch // 2)
	end
	for _, m in ipairs(R.moths) do
		if m.t >= 0 and m.x then
			local f
			if m.k == "diver" then f = 4
			else
				local s = math.sin(m.life * 14 + m.phase)
				f = s > 0.4 and 1 or (s < -0.4 and 3 or 2)
			end
			sprite(mothImg, Sprites.moth, f, sx(m.x), GY - m.y + Sprites.moth.ch // 2)
		end
	end
end

local function drawFx(dt)
	for i = #bursts, 1, -1 do
		local b = bursts[i]
		b.t = b.t + dt
		local x, y = math.floor(sx(b.x)), math.floor(b.y)
		if b.t < 0.18 then
			sprite(fxImg, Sprites.fx, 2, x, y + Sprites.fx.ch // 2)
		else
			gfx.setColor(W)
			gfx.drawCircleAtPoint(x, y, math.floor(6 + b.t * 70))
		end
		if b.t > 0.4 then table.remove(bursts, i) end
	end
	gfx.setColor(W)
	for i = #debris, 1, -1 do
		local d = debris[i]
		d.t = d.t + dt
		d.x, d.y, d.vy = d.x + d.vx * dt, d.y + d.vy * dt, d.vy + 500 * dt
		local x = math.floor(sx(d.x))
		if d.t > 1.2 or d.y > 238 or x < -2 or x > 400 then table.remove(debris, i)
		elseif d.y > -2 then gfx.fillRect(x, math.floor(d.y), 2, 2) end
	end
	for i = #pops, 1, -1 do
		local p = pops[i]
		p.t = p.t + dt
		text(p.s, math.floor(sx(p.x)), math.floor(p.y - p.t * 30), fonts.tiny, "center")
		if p.t > 0.8 then table.remove(pops, i) end
	end
	for _, p in ipairs(R.puffs) do
		gfx.setColor(W)
		gfx.drawCircleAtPoint(math.floor(sx(p.x)), GY - 2, math.floor(3 + p.t * 30))
	end
end

-- top bar: score, the leg's road with its four beacons, lives
local function drawHud()
	gfx.setColor(B)
	gfx.fillRect(0, 0, 400, 17)
	text(string.format("%06d", R.score), 6, 2, fonts.bold)
	local L = Rover.leg(R)
	local x0, x1 = 150, 300
	gfx.setColor(W)
	gfx.drawRoundRect(x0, 4, x1 - x0, 9, 3)
	local f = math.max(0, math.min(1, R.x / L.len))
	gfx.fillRect(x0 + 2, 6, math.floor((x1 - x0 - 4) * f), 5)
	for n, bx in ipairs(L.beacons) do
		local x = x0 + math.floor((x1 - x0) * bx / L.len)
		if n <= R.lit then gfx.setColor(W); gfx.fillCircleAtPoint(x, 8, 4)
		else gfx.setColor(B); gfx.fillCircleAtPoint(x, 8, 4); gfx.setColor(W); gfx.drawCircleAtPoint(x, 8, 4) end
	end
	text("LEG " .. R.leg, x0 - 8, 3, fonts.tiny, "right")
	-- lives: little domes
	gfx.setColor(W)
	for i = 1, math.min(R.lives, 5) do
		local x = 389 - (i - 1) * 16
		gfx.fillRect(x - 6, 9, 13, 4)
		gfx.fillCircleAtPoint(x, 8, 4)
		gfx.fillRect(x - 5, 13, 3, 2); gfx.fillRect(x - 1, 13, 3, 2); gfx.fillRect(x + 3, 13, 3, 2)
	end
end

-- the speed gauge sits in the white road: five black bars
local function drawGauge()
	local f = (R.v - Rover.VMIN) / (Rover.VMAX - Rover.VMIN)
	gfx.setColor(B)
	for i = 0, 4 do
		local h = 3 + i * 2
		if f >= i / 5 - 0.02 then gfx.fillRect(10 + i * 8, 232 - h, 6, h)
		else gfx.drawRect(10 + i * 8, 232 - h, 6, h) end
	end
	if Rover.PRESETS[R.preset].gears then
		text(tostring(R.gear), 54, 220, fonts.small, "left", true)
	end
end

local function plate(x, y, w, h)
	gfx.setColor(B)
	gfx.fillRoundRect(x, y, w, h, 6)
	gfx.setColor(W)
	gfx.setLineWidth(2)
	gfx.drawRoundRect(x, y, w, h, 6)
	gfx.setLineWidth(1)
end

local NEWS <const> = {
	"crank: speed   A: jump   B: fire",
	"mines: jump them, they take no shell",
	"boulders take three shells",
	"rolling boulders come at you",
	"divers swoop: be elsewhere",
	"the far side: faster bombs",
	"heavier skies",
	"the rim road",
}

local function drawCard()
	if R.card <= 0 or R.clear or R.over then return end
	local a = math.min(1, (Rover.CARD - R.card) / 0.15)
	local y = 52 - math.floor((1 - a) * 30)
	plate(70, y, 260, 52)
	local head = "LEG " .. R.leg .. (R.lap > 1 and ("  LAP " .. R.lap) or "")
	text(head, 200, y + 6, fonts.mid, "center")
	text(NEWS[R.leg] or "", 200, y + 32, fonts.small, "center")
end

-- the leg tally: three beats (head, time against par, the bonus counting in)
local function drawClear()
	local C = R.clear
	if not C then return end
	local y = 28
	plate(60, y, 280, 150)
	local drop = math.max(0, 1 - C.t / 0.25)
	text("LEG " .. R.leg .. " CLEAR", 200, y + 8 - math.floor(drop * 20), fonts.mid, "center")
	-- beat 2: the four beacons light one by one, standing on the plate's floor
	for n = 1, 4 do
		local x = 140 + (n - 1) * 40
		sprite(beaconImg, Sprites.beacon, C.t > 0.3 + n * 0.12 and 2 or 1, x, y + 92)
	end
	-- beat 3: time against par, then the bonus counting in
	if C.t > 0.6 then
		local function clock(s) s = math.floor(s); return string.format("%d:%02d", s // 60, s % 60) end
		text("time " .. clock(C.time) .. "   par " .. clock(C.par), 200, y + 100, fonts.bold, "center")
	end
	if C.t > 0.8 then
		text("bonus " .. (C.bonus - C.left), 200, y + 122, fonts.bold, "center")
	end
	-- beat 4: the stamp
	if C.stamped and C.under then
		gfx.setColor(B)
		gfx.fillRoundRect(250, y + 112, 84, 22, 4)
		gfx.setColor(W)
		gfx.drawRoundRect(250, y + 112, 84, 22, 4)
		text("UNDER PAR", 292, y + 116, fonts.small, "center")
	end
end

local function drawOver()
	if not R.over then return end
	plate(80, 60, 240, 96)
	text(newBest and "NEW BEST" or "GAME OVER", 200, 68, fonts.mid, "center")
	text(string.format("%06d", R.score), 200, 98, fonts.big, "center")
	local reached = "reached leg " .. R.leg .. (R.lap > 1 and (" lap " .. R.lap) or "")
	text(R.overT > 2 and "crank or A" or (newBest and reached or (startLeg > 1 and "a best counts from leg 1") or ("best " .. save.best)), 200, 132, fonts.small, "center")
end

-- ------------------------------------------------------------------ sound

local function voice(wave, a, d, r, v)
	local s = snd.synth.new(wave)
	s:setADSR(a, d, 0, r)
	s:setVolume(v)
	return s
end
local engine = voice(snd.kWaveSquare, 0, 0.04, 0.02, 0.10)
local zap = voice(snd.kWaveSquare, 0, 0.05, 0.03, 0.22)
local boom = voice(snd.kWaveNoise, 0, 0.35, 0.2, 0.6)
local chime = voice(snd.kWaveTriangle, 0, 0.12, 0.1, 0.5)
local tick = voice(snd.kWaveSine, 0, 0.03, 0.02, 0.35)
local hop = voice(snd.kWaveTriangle, 0, 0.12, 0.06, 0.45)
local thud = voice(snd.kWaveTriangle, 0, 0.18, 0.1, 0.7)
local whistle = voice(snd.kWaveSine, 0.02, 0.4, 0.1, 0.18)

local function seq(s, notes, gap, len)
	local now = snd.getCurrentTime()
	for i, n in ipairs(notes) do s:playMIDINote(n, 0.8, len or gap, now + (i - 1) * gap) end
end

local function burst(x, y, n)
	bursts[#bursts + 1] = { x = x, y = y, t = 0 }
	for i = 1, n or 6 do
		debris[#debris + 1] = { x = x, y = y, vx = (i * 53 % 160) - 80, vy = -60 - (i * 37 % 120), t = 0 }
	end
end

local function handle(evs, quiet)
	for _, e in ipairs(evs) do
		local k = e.kind
		if k == "points" then
			if e.pts >= 100 then pops[#pops + 1] = { x = e.x, y = GY - (e.y or 0) - 16, t = 0, s = tostring(e.pts) } end
		elseif k == "smash" then
			burst(e.x, GY - 10, 8)
			shake = math.max(shake, e.k == "boulder" and 4 or 2)
		elseif k == "pop" then
			burst(e.x, GY - e.y, 6)
		elseif k == "flak" then
			burst(e.x, GY - e.y, 3)
		elseif k == "crash" then
			burst(R.x, GY - 14, 14)
			shake, flash = 8, 2
		elseif k == "beacon" then
			flash = 1
		end
		if not quiet then
			if k == "jump" then hop:playMIDINote(57 + math.floor(e.v / 20), 0.7, 0.12)
			elseif k == "land" then thud:playMIDINote(40, 0.6, 0.06)
			elseif k == "fire" then seq(zap, { 81, 76 }, 0.03, 0.03)
			elseif k == "smash" then boom:playMIDINote(e.k == "boulder" and 36 or 45, 0.8, 0.2)
			elseif k == "chip" then tick:playMIDINote(64, 0.5, 0.02)
			elseif k == "pop" then seq(chime, { 76, 81, 88 }, 0.04, 0.06)
			elseif k == "flak" then tick:playMIDINote(93, 0.5, 0.03)
			elseif k == "drop" then whistle:playMIDINote(84, 0.4, 0.5)
			elseif k == "pock" or k == "puff" then boom:playMIDINote(52, 0.5, 0.12)
			elseif k == "crash" then seq(boom, { 40, 33, 28 }, 0.12, 0.3)
			elseif k == "beacon" then seq(chime, { 69, 76, 81 }, 0.07, 0.12)
			elseif k == "clear" then seq(chime, { 69, 72, 76, 81, 84 }, 0.08, 0.14)
			elseif k == "tally" then tick:playMIDINote(88, 0.3, 0.02)
			elseif k == "stamp" then seq(thud, { 45, 33 }, 0.08, 0.12)
			elseif k == "extra" then seq(chime, { 81, 88, 93 }, 0.07, 0.1)
			elseif k == "gear" then tick:playMIDINote(60 + e.gear * 7, 0.6, 0.04)
			elseif k == "dive" then seq(whistle, { 88, 76 }, 0.15, 0.3)
			elseif k == "over" then seq(thud, { 57, 52, 48, 45, 40 }, 0.16, 0.2)
			elseif k == "leg" then seq(chime, { 69, 76 }, 0.09, 0.12)
			end
		end
	end
end

-- ------------------------------------------------------------------ music

-- A minor, 132 BPM, a 2-bar loop per mode, scheduled a little ahead so it
-- never stutters with the frame rate. The engine putts in time with the road.
local STEP <const> = 60 / 132 / 4
local bass = voice(snd.kWaveTriangle, 0, 0.16, 0.05, 0.45)
local lead = voice(snd.kWaveSquare, 0, 0.1, 0.06, 0.10)
local hat = voice(snd.kWaveNoise, 0, 0.02, 0.01, 0.10)
local SONGS <const> = {
	play = {
		bass = { 45, 0, 45, 57, 0, 45, 0, 43, 41, 0, 41, 53, 0, 41, 43, 0, 45, 0, 45, 57, 0, 45, 0, 48, 40, 0, 40, 52, 0, 43, 40, 0 },
		lead = { 69, 0, 0, 72, 0, 76, 0, 0, 74, 0, 72, 0, 69, 0, 0, 0, 69, 0, 0, 72, 0, 76, 0, 79, 76, 0, 74, 0, 71, 0, 0, 0 },
		hat = true,
	},
	title = {
		bass = { 45, 0, 0, 0, 0, 0, 52, 0, 41, 0, 0, 0, 0, 0, 48, 0, 43, 0, 0, 0, 0, 0, 50, 0, 40, 0, 0, 0, 44, 0, 0, 0 },
		lead = { 76, 0, 0, 0, 72, 0, 0, 0, 74, 0, 0, 0, 69, 0, 0, 0, 71, 0, 0, 72, 74, 0, 0, 0, 68, 0, 0, 0, 0, 0, 0, 0 },
	},
}
local nextStep, stepN = 0, 0
local function music()
	local now = snd.getCurrentTime()
	if nextStep < now then nextStep, stepN = now + 0.05, 0 end
	if not save.music then return end
	local song = SONGS[(mode == "play" and not R.over) and "play" or "title"]
	while nextStep < now + 0.12 do
		local i = stepN % 32 + 1
		if song.bass[i] > 0 then bass:playMIDINote(song.bass[i], 0.7, STEP * 1.6, nextStep) end
		if song.lead[i] > 0 then lead:playMIDINote(song.lead[i], 0.5, STEP * 1.2, nextStep) end
		if song.hat and i % 2 == 1 then hat:playMIDINote(90, i % 8 == 1 and 0.5 or 0.25, 0.02, nextStep) end
		nextStep, stepN = nextStep + STEP, stepN + 1
	end
end

-- ------------------------------------------------------------------ input

local menu = pd.getSystemMenu()
menu:addOptionsMenuItem("crank", { "wheel", "heavy", "gears" }, save.crank, function(name)
	save.crank = name; Rover.setPreset(R, CRANK[name]); writeSave()
end)
menu:addCheckmarkMenuItem("music", save.music, function(on) save.music = on; writeSave() end)

local function keepBest()
	if mode == "play" and startLeg == 1 and R.score > save.best then
		save.best, save.bestLeg, newBest = R.score, R.leg + (R.lap - 1) * #Course.legs, true
	end
	writeSave()
end
function pd.gameWillPause() keepBest() end
function pd.gameWillTerminate() keepBest() end
function pd.deviceWillSleep() keepBest() end

-- cranking inside the system menu must not throttle on resume
function pd.gameWillResume()
	lastCrank = pd.getCrankPosition()
	lastMs = pd.getCurrentTimeMilliseconds()
end
pd.deviceDidUnlock = pd.gameWillResume   -- unlocking does not go through resume

local fireHeld = 0
local function readInput(dt)
	local pos = pd.getCrankPosition()
	local d = pos - lastCrank
	if d > 180 then d = d - 360 elseif d < -180 then d = d + 360 end
	lastCrank = pos
	local docked = pd.isCrankDocked()
	-- B held keeps firing, about five times a second
	local b = pd.buttonJustPressed(pd.kButtonB)
	if pd.buttonIsPressed(pd.kButtonB) then
		fireHeld = fireHeld + dt
		if fireHeld > 0.2 then fireHeld, b = 0, true end
	else
		fireHeld = 0
	end
	return {
		crank = docked and 0 or d,
		left = pd.buttonIsPressed(pd.kButtonLeft), right = pd.buttonIsPressed(pd.kButtonRight),
		leftP = pd.buttonJustPressed(pd.kButtonLeft), rightP = pd.buttonJustPressed(pd.kButtonRight),
		a = pd.buttonJustPressed(pd.kButtonA), up = pd.buttonJustPressed(pd.kButtonUp),
		b = b, bP = pd.buttonJustPressed(pd.kButtonB),
	}
end

-- ------------------------------------------------------------------ flow

-- effects live in world x: a new run must not inherit the last one's
local function clearFx()
	for _, t in ipairs({ pops, bursts, debris }) do
		for k in pairs(t) do t[k] = nil end
	end
	shake, flash = 0, 0
end

local function startGame()
	clearFx()
	R = Rover.new(CRANK[save.crank], seed())
	if startLeg > 1 then
		R.leg = startLeg
		R.x, R.check = 40, 40
		R.items, R.waves = nil, nil
		-- reload the chosen leg through the rules' own loader: one tick of nextLeg
		R.leg = startLeg - 1
		R.clear = { t = 99, bonus = 0, left = 0 }
		Rover.tick(R, { a = true }, 0)
		R.score = 0
	end
	mode, newBest = "play", false
	camX = 80
end

local titleCrank = 0
local function attract()
	clearFx()
	R = Rover.new(CRANK[save.crank], seed())
	R.lives = 99
end
attract()

local function drawTitle()
	if logo then logo:draw(0, 18) end
	local best = save.best > 0 and ("best " .. save.best) or "the speed you jump at is how far you fly"
	gfx.setColor(B)
	gfx.fillRect(0, 222, 400, 18)
	text(best, 200, 225, fonts.small, "center")
	if math.floor(titleT * 2) % 2 == 0 then
		local s = "crank or A to drive"
		if save.reached > 1 then s = "< leg " .. startLeg .. " >  crank or A" end
		local w = fonts.bold:getTextWidth(s) + 28
		plate(200 - w // 2, 180, w, 28)
		text(s, 200, 186, fonts.bold, "center")
	end
end

function pd.update()
	local now = pd.getCurrentTimeMilliseconds()
	local dt = math.min(0.05, (now - lastMs) / 1000)
	lastMs = now
	music()
	local inp = readInput(dt)
	if Poser then inp = Poser(inp, dt) or inp end   -- the poser build only
	if mode == "title" then
		titleT = titleT + dt
		if inp.leftP and startLeg > 1 then startLeg = startLeg - 1 end
		if inp.rightP and startLeg < save.reached then startLeg = startLeg + 1 end
		-- a quarter turn at any pace starts (not in the first moment: a hand
		-- still cranking from the game-over screen must not)
		titleCrank = titleT < 0.8 and 0 or math.max(0, titleCrank + math.abs(inp.crank) - 40 * dt)
		if inp.a or titleCrank > 90 then titleCrank = 0; startGame() return end
		inp = Rover.pilot(R, 1, dt)
		if R.over or R.lap > 1 then attract() end
	end
	local evs = Rover.tick(R, inp, dt)
	for _, e in ipairs(evs) do
		if mode == "play" then
			if e.kind == "restart" then mode, titleT = "title", 0; attract(); return end
			if e.kind == "over" then
				if startLeg == 1 and e.score > save.best then
					save.best, save.bestLeg, newBest = e.score, e.leg + (e.lap - 1) * #Course.legs, true
				end
				writeSave()
			end
			if e.kind == "leg" and e.lap == 1 and e.leg > save.reached then save.reached = e.leg; writeSave() end
		end
	end
	handle(evs, mode == "title")

	-- the camera: the rover sits further right the faster it goes
	local want = 70 + (R.v - Rover.VMIN) / (Rover.VMAX - Rover.VMIN) * 70
	camX = camX + (want - camX) * math.min(1, dt * 2)
	-- the engine putts once per wheel turn: faster road, faster putts
	if mode == "play" and R.dead <= 0 and not R.clear and not R.over and not R.air then
		putt = putt + R.v * dt
		if putt > 22 then putt = 0; engine:playMIDINote(33 + math.floor(R.v / 14), 0.5, 0.03) end
	end

	local ox = shake > 0 and math.random(-shake, shake) or 0
	shake = math.max(0, shake - 1)
	gfx.setDrawOffset(ox, 0)
	drawSky()
	drawSky2()
	drawRoad()
	drawBeacons()
	drawThings()
	drawReach()
	drawRover()
	drawFx(dt)
	gfx.setDrawOffset(0, 0)
	if flash > 0 then
		flash = flash - 1
		gfx.setColor(W)
		gfx.drawRect(0, 0, 400, 240)
		gfx.drawRect(1, 1, 398, 238)
	end
	if mode == "title" then
		drawTitle()
		return
	end
	drawHud()
	drawGauge()
	drawCard()
	drawClear()
	drawOver()
end
