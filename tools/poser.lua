-- poser.lua: appended to main.lua in the poser build (make_poser.sh). Cycles
-- the screens a store page and a reviewer need, 8 s each, the pilot driving:
-- 1 title, 2 leg 3 mid-run, 3 leg 6 under a moth swarm, 4 a crash, 5 the
-- leg tally, 6 game over.
local pd <const> = playdate
local T, pose = 0, 0
local POSES <const> = 6
local function enter(n)
	newBest = false
	if n == 1 then
		mode = "title"
		R = Rover.new("A", 11); R.lives = 99
		return
	end
	startLeg = 1
	mode = "play"
	R = Rover.new("A", 20 + n)
	local leg = ({ 0, 3, 6, 5, 4, 2 })[n]
	R.leg = leg - 1
	R.clear = { t = 99, bonus = 0, left = 0 }
	Rover.tick(R, { a = true }, 0)
	R.score = ({ 0, 0, 23450, 41800, 61250, 28730 })[n]
	R.card = 0
	R.lives = 3
	-- drive a little way in so the road is busy
	local L = Rover.leg(R)
	local start = ({ 0, 0.30, 0.55, 0.40, 0, 0.62 })[n]
	if start > 0 then
		R.x, R.check = L.len * start, L.len * start
		local keep = {}
		for _, it in ipairs(R.items) do if it.x > R.x + 60 then keep[#keep + 1] = it end end
		R.items = keep
		R.lit = 0
		for i, bx in ipairs(L.beacons) do if bx < R.x then R.lit = i end end
	end
	if n == 5 then
		R.legTime = 38
		R.lit = 3
		R.x = L.beacons[4] - 30
		R.items = {}
	end
	if n == 6 then R.lives = 1 end
end
function Poser(inp, dt)
	T = T + dt
	local n = math.floor(T / 8) % POSES + 1
	if n ~= pose then pose = n; enter(n) end
	if mode ~= "play" then return nil end
	if pose == 4 then
		-- drive straight into the next crater for the crash still
		return { crank = 0 }
	end
	if pose == 6 and not R.over then
		return { crank = 0 }
	end
	return Rover.pilot(R, 1, dt)
end
