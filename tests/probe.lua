-- probe.lua: the pilot drives the whole rim road through the real Rover.tick
-- (no stub): every leg must be clearable, and the crash reasons are counted.
--   lua tests/probe.lua [preset] [skill]
dofile("source/course.lua")
dofile("source/rover.lua")
local skill = tonumber(arg[2] or "1")
local DT = 1 / 30
local bad = 0
for _, preset in ipairs(arg[1] and { arg[1] } or { "A", "B", "C" }) do
	local R = Rover.new(preset, 11)
	R.lives = 99
	local why, perLeg = {}, {}
	local t = 0
	while t < 60 * 20 and R.lap == 1 do
		local evs = Rover.tick(R, Rover.pilot(R, skill, DT), DT)
		for _, e in ipairs(evs) do
			if e.kind == "crash" then
				why[e.why] = (why[e.why] or 0) + 1
				perLeg[R.leg] = (perLeg[R.leg] or 0) + 1
			end
		end
		t = t + DT
	end
	local total, parts = 0, {}
	for k, n in pairs(why) do parts[#parts + 1] = k .. " " .. n; total = total + n end
	local legs = {}
	for l = 1, #Course.legs do legs[#legs + 1] = tostring(perLeg[l] or 0) end
	local ok = R.lap > 1 and total <= 60
	if not ok then bad = bad + 1 end
	print(string.format("preset %s: %s, %.0f s, %d crashes (per leg %s; %s), score %d", preset,
		R.lap > 1 and "lap cleared" or ("stuck on leg " .. R.leg), t, total, table.concat(legs, " "), table.concat(parts, ", "), R.score))
end
os.exit(bad == 0 and 0 or 1)
