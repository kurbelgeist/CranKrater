-- test_game.lua: the real main.lua and the real pd.update under a stub, so
-- every path is reached the way a player reaches it (title -> play). Also a
-- pilot soak through pd.update and a randomised input soak.
--   cd CranKrater/CranKrater && lua tests/test_game.lua
local passes, fails = 0, 0
local function ok(c, m)
	if c then passes = passes + 1 else fails = fails + 1; print("FAIL: " .. m) end
end

local held, taps, crank, ms, played, menuCb, docked = {}, {}, 0, 0, 0, {}, false
local texts, offscreen, drawn = 0, 0, 0
local function num(...)
	for _, v in ipairs({ ... }) do if type(v) == "number" and v ~= v then error("NaN draw arg") end end
end
local function rec() return function(...) num(...) end end
local function rect(x, y, w, h)
	num(x, y, w, h)
	if x + w < 0 or x > 400 or y + h < 0 or y > 240 then
		offscreen = offscreen + 1
		if offscreen <= 3 then print("offscreen", x, y, w, h, debug.traceback("", 2):match("main.lua:(%d+)")) end
	end
end
local function img(name, w, h)
	return { draw = function(_, x, y) num(x, y); drawn = drawn + 1 end, getSize = function() return w or 40, h or 40 end }
end
local gfx = setmetatable({
	kColorBlack = 0, kColorWhite = 1, kDrawModeFillWhite = 2, kDrawModeCopy = 3, kDrawModeFillBlack = 4,
	kImageFlippedX = 1, kImageUnflipped = 0, kImageFlippedY = 2, kImageFlippedXY = 3,
	fillRect = rect, drawRect = rect, fillRoundRect = rect, drawRoundRect = rect,
	font = { new = function(path)
		assert(io.open("source/" .. path .. ".fnt"), "missing font " .. path)
		return { getTextWidth = function(_, s) assert(type(s) == "string"); return #s * 7 end,
			drawText = function(_, s, x, y) num(x, y); texts = texts + 1 end }
	end },
	image = { new = function(path)
		assert(io.open("source/" .. path .. ".png"), "missing image " .. path)
		return img(path, 400, 50)
	end },
	imagetable = { new = function(path)
		local name = path:match("images/(%w+)")
		local sp = Sprites[name]
		assert(sp, "no sprite meta for " .. name)
		assert(io.open(("source/%s-table-%d-%d.png"):format(path, sp.cw, sp.ch)), "missing image table " .. path)
		return { getImage = function(_, i) assert(i >= 1 and i <= sp.n, name .. " frame " .. i); return img(name) end }
	end },
}, { __index = function() return rec() end })
local syn = { setADSR = function() end, setVolume = function() end, playMIDINote = function() played = played + 1 end }
playdate = {
	graphics = gfx,
	sound = { kWaveSquare = 1, kWaveTriangle = 2, kWaveNoise = 3, kWaveSine = 4,
		synth = { new = function() return syn end }, getCurrentTime = function() return ms / 1000 end },
	display = { setRefreshRate = function() end },
	getSystemMenu = function()
		return { addOptionsMenuItem = function(_, title, _, _, cb) menuCb[title] = cb end,
			addCheckmarkMenuItem = function(_, title, _, cb) menuCb[title] = cb end }
	end,
	kButtonUp = "up", kButtonDown = "down", kButtonLeft = "left", kButtonRight = "right", kButtonA = "a", kButtonB = "b",
	buttonIsPressed = function(b) return held[b] == true end,
	buttonJustPressed = function(b) return taps[b] == true end,
	getCrankPosition = function() return crank end,
	isCrankDocked = function() return docked end,
	getCurrentTimeMilliseconds = function() return ms end,
}
function import(name)
	if not name:find("CoreLibs") then dofile("source/" .. name .. ".lua") end
end
local stored
playdate.datastore = { read = function() return stored end, write = function(t)
	stored = {}
	for k, v in pairs(t) do stored[k] = v end
end }
dofile("source/main.lua")
ok(mode == "title", "boots to the title")

local function frames(n, step)
	for _ = 1, n do
		crank = (crank + (step or 0)) % 360
		ms = ms + 33
		texts = 0
		playdate.update()
		taps = {}
	end
end

-- the title is a live attract: the pilot drives a real run behind the logo
local x0 = R.x
frames(90)
ok(mode == "title" and R.x > x0 + 200, "the title's attract drives a real run (" .. math.floor(R.x - x0) .. " px)")
ok(texts <= 3, "title text budget <= 3 (" .. texts .. ")")
played = 0
frames(30)
ok(played > 0, "the title has music")
taps.a = true
frames(1)
ok(mode == "play" and R.leg == 1 and R.lives == Rover.LIVES and R.score == 0, "A starts leg 1 with fresh lives")
ok(R.card > 0, "the leg card shows")

-- keep the road clear for the feel checks
local function road()
	R.items, R.waves, R.moths, R.bombs, R.shots = {}, {}, {}, {}, {}
	R.cooldown = 0
	R.card, R.dead, R.air, R.y = 0, 0, false, 0
end

for _, name in ipairs({ "wheel", "heavy", "gears" }) do
	menuCb.crank(name)
	ok(R.preset == ({ wheel = "A", heavy = "B", gears = "C" })[name], name .. ": the menu switches the crank")
	road()
	R.v = Rover.CRUISE
	frames(20, 25)
	ok(R.v > Rover.CRUISE + 30, name .. ": cranking forward speeds up (" .. math.floor(R.v) .. ")")
	road()
	R.v = Rover.CRUISE
	frames(20, -25)
	ok(R.v < Rover.CRUISE - 20, name .. ": cranking back slows down (" .. math.floor(R.v) .. ")")
	if name ~= "gears" then
		road()
		R.v = Rover.VMAX
		frames(60)
		ok(math.abs(R.v - Rover.CRUISE) < 40, name .. ": with the crank still it eases back to cruise (" .. math.floor(R.v) .. ")")
	end
end
menuCb.crank("wheel")

-- docked crank: right and left hold the throttle
road()
docked = true
R.v = Rover.CRUISE
held.right = true
frames(15)
held.right = nil
ok(R.v > Rover.CRUISE + 30, "docked: right speeds up")
held.left = true
frames(25)
held.left = nil
ok(R.v < Rover.CRUISE, "docked: left slows down")
docked = false

-- jump: how far it carries is the speed you take off at
local function hop(v)
	road()
	R.v = v
	local from = R.x
	taps.a = true
	frames(1)
	local n = 0
	while R.air and n < 60 do frames(1); n = n + 1 end
	return R.x - from
end
local slow, fast = hop(Rover.VMIN), hop(Rover.VMAX)
ok(fast > slow * 2, "a fast jump carries much further (" .. math.floor(slow) .. " vs " .. math.floor(fast) .. " px)")
road()
taps.up = true
frames(1)
ok(R.air, "up jumps too")
frames(40)

-- fire: B sends one shell up and one ahead; held B keeps firing
road()
R.shots = {}
taps.b = true
frames(1)
local up, fwd = 0, 0
for _, s in ipairs(R.shots) do if s.up then up = up + 1 else fwd = fwd + 1 end end
ok(up == 1 and fwd == 1, "B fires one shell up and one ahead")
held.b = true
played = 0
frames(30)
held.b = nil
ok(played > 0, "held B keeps firing, with sound")

-- a rock ahead is shot to pieces
road()
R.items = { { k = "rock", x = R.x + 120, w = 16, h = 14, hp = 1 } }
local sc = R.score
taps.b = true
frames(12)
ok(R.items[1].hp == 0 and R.score > sc, "a forward shell breaks a rock and scores")

-- a crater under the wheels: crash, a life gone, back at the last beacon
road()
R.v = Rover.CRUISE
R.check = R.x - 100
R.items = { { k = "crater", x = R.x + 20, w = 60, h = 0, hp = 0 } }
local lives = R.lives
frames(10)
ok(R.dead > 0, "driving into a crater crashes")
frames(60)
ok(R.lives == lives - 1 and R.dead <= 0 and math.abs(R.x - R.check) < 80, "the rover comes back at the last beacon, one life down")

-- jumping that crater at speed clears it
road()
R.v = Rover.VMAX
R.items = { { k = "crater", x = R.x + 40, w = 96, h = 0, hp = 0 } }
local d = 0
while R.x < R.items[1].x - 10 and d < 30 do frames(1); d = d + 1 end
taps.a = true
frames(40)
ok(R.dead <= 0, "a 96 px crater taken at top speed is cleared")

-- a bomb on the rover's roof is a crash
road()
R.bombs = { { x = R.x, h = Rover.HEIGHT - 2, v = 100 } }
frames(2)
ok(R.dead > 0, "a bomb on the roof crashes")
frames(60)

-- the leg clear: tally, stamp, next leg, and the save remembers the leg reached
road()
R.lit = 3
R.x = Rover.leg(R).beacons[4] - 5
frames(3)
ok(R.clear ~= nil, "the fourth beacon clears the leg")
local clearTexts = 0
for _ = 1, 40 do frames(1); clearTexts = math.max(clearTexts, texts) end
ok(clearTexts <= 7, "results text budget <= 7 (" .. clearTexts .. ")")
frames(120)
ok(R.leg == 2 and not R.clear, "the tally hands over to leg 2")
ok(save.reached == 2, "the save remembers leg 2 is reached")

-- gameplay text budget
road()
local most = 0
for _ = 1, 30 do frames(1, 5); most = math.max(most, texts) end
ok(most <= 4, "gameplay text budget <= 4 (" .. most .. ")")

-- cranking inside the system menu must not throttle on resume
road()
R.v = Rover.CRUISE
playdate.gameWillPause()
crank = (crank + 170) % 360
playdate.gameWillResume()
frames(1)
ok(R.v <= Rover.CRUISE + 1, "crank turned in the menu is not applied on resume")

-- game over: the best is saved, A returns to the title
road()
R.lives = 1
R.items = { { k = "crater", x = R.x + 10, w = 60, h = 0, hp = 0 } }
R.score = save.best + 1000
frames(70)
ok(R.over, "the last life ends the run")
held.b = true
frames(75)
held.b = nil
ok(R.over and mode == "play", "B held from the run does not skip the game-over screen")
ok(save.best == R.score and stored and stored.best == R.score, "the best score is saved")
taps.a = true
frames(2)
ok(mode == "title", "A after game over returns to the title")

-- the title can start from a reached leg
held = {}
taps.right = true
frames(1)
ok(startLeg == 2, "right on the title picks leg 2 (reached)")
taps.right = true
frames(1)
ok(startLeg == 2, "but not past the furthest leg reached")
taps.a = true
frames(2)
ok(mode == "play" and R.leg == 2 and R.score == 0 and R.x < 300, "A starts at leg 2")
taps.left = nil

-- a pilot soak through the real pd.update: the pilot's decisions become
-- buttons and crank turns
local function soak(seconds)
	for _ = 1, seconds * 30 do
		local p = Rover.pilot(R, 1, 1 / 30)
		if p.a then taps.a = true end
		if p.b then taps.b = true end
		frames(1, p.crank or 0)
		if R.over then break end
	end
end
mode = "title"
taps.a = true
startLeg = 1
frames(1)
R.lives = 50
soak(240)
ok(R.leg >= 4 or R.lap > 1, "a 4-minute pilot soak through pd.update reaches leg 4 (leg " .. R.leg .. ")")
ok(offscreen == 0, "nothing is drawn entirely off screen (" .. offscreen .. ")")

-- "crank or A": the crank does it too, at an ordinary pace
docked = false
R.over, R.overT, R.overRest, R.overCrank = true, 0, nil, nil
frames(60, 12)
ok(mode == "play", "a hand still cranking does not skip the game-over screen")
frames(5)
frames(12, 12)
ok(mode == "title", "a fresh crank turn leaves the game-over screen")
frames(30)
frames(10, 12)
ok(mode == "play", "an ordinary crank turn starts the game")

-- random input for 3000 frames, through every state
math.randomseed(7)
for i = 1, 3000 do
	held = { left = math.random() < 0.1, right = math.random() < 0.1, b = math.random() < 0.3 }
	if math.random() < 0.05 then taps.a = true end
	if math.random() < 0.05 then taps.b = true end
	if math.random() < 0.02 then taps.up = true end
	docked = math.random() < 0.05
	frames(1, math.random(-40, 40))
	if R.over and math.random() < 0.02 then taps.a = true end
end
ok(true, "3000 frames of random input ran without an error")

print(passes .. " passed, " .. fails .. " failed")
os.exit(fails == 0 and 0 or 1)
