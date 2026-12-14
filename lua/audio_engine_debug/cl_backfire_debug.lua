--[[
	Audio Engine debug module - backfire testing (client). Not part of the final addon (see sh_debug.lua).

	audio_engine_backfire_test [pops 1-6, default 4]: a burst on the car you sit in, else the one you
	look at, now, whether its engine pops or not (only you hear it: it's played on your client).
	audio_engine_backfire_overlay (client, default 0): 1 = the backfire controller of that car on
	screen: revs, pedal, its aggression, the last trigger and its chance, the burst being played and
	the cooldown. The rules and every value: AudioEngine.BACKFIRE in cl_engine.lua.
	Superadmins, listen host or single player (EngineDebug.Allowed), audio_engine_debug 1.
]]

local AudioEngine = AUDIO_ENGINE
local EngineDebug = AudioEngine.Debug

local overlayConVar = CreateClientConVar("audio_engine_backfire_overlay", "0", true, false,
	"1 = the backfire controller of your car (or the one you look at) on screen (debug tools)")

local COLORS = {
	background = Color(18, 21, 26, 225), text = Color(232, 227, 214), muted = Color(150, 156, 165),
	amber = Color(255, 165, 61), green = Color(95, 211, 138),
}

-- the car you ride in, else the one you look at (within 1000 units)
local function targetCar()
	local player = LocalPlayer()
	if not (IsValid(player) and EngineDebug.Allowed(player)) then return nil end
	local vehicle = AudioEngine.RiddenCar and AudioEngine.RiddenCar(player)
	if not IsValid(vehicle) then
		local trace = player:GetEyeTrace()
		if IsValid(trace.Entity) and trace.Entity:GetClass() == "prop_vehicle_jeep" and trace.HitPos:Distance(player:EyePos()) < 1000 then vehicle = trace.Entity end
	end
	return IsValid(vehicle) and AudioEngine.GetClientCar(vehicle) or nil
end

concommand.Add("audio_engine_backfire_test", function(_, _, arguments)
	local car = targetCar()
	if not car then print("audio_engine_backfire_test: sit in a car or look at one (debug tools: superadmin, audio_engine_debug 1)") return end
	if not (car.engineState.on and car.engineState.phase == "run") then print("audio_engine_backfire_test: its engine isn't running") return end
	AudioEngine.TestBackfire(car, tonumber(arguments[1]) or 4)
end, nil, "A burst of backfire pops on your car or the one you look at (debug tools; only you hear it)")

-- the overlay's own record of the pops played (the audio_engine/backfire hook), newest last
local recentPops = {}
hook.Add("audio_engine/backfire", "audio_engine_backfire_debug", function(vehicle, intensity)
	if not overlayConVar:GetBool() then return end
	recentPops[#recentPops + 1] = { vehicle = vehicle, intensity = intensity, at = RealTime() }
	if #recentPops > 12 then table.remove(recentPops, 1) end
end)

hook.Add("HUDPaint", "audio_engine_backfire_debug", function()
	if not overlayConVar:GetBool() then return end
	local car = targetCar()
	if not car or not car.config then return end
	local B, engineState, info, now = AudioEngine.BACKFIRE, car.engineState, car.backfireInfo or {}, RealTime()
	local lines = {
		{ "BACKFIRE · " .. tostring(car.config.name or "?"), COLORS.amber },
		{ string.format("revs %5d / %d  (%.0f%%)   pedal %.2f", engineState.rpm, car.config.redline, 100 * engineState.rpm / car.config.redline, engineState.throttle), COLORS.text },
		{ string.format("aggression %.2f  (pops %.2f x %.1f)%s", info.aggression or 0, car.config.profile.pops or 0, B.aggression,
			car.config.antiLag and "   anti-lag car: upshifts blat" or ""), COLORS.text },
		{ info.kind and string.format("last trigger: %s %.1f s ago, chance %.0f%%", info.kind, now - (info.at or now), 100 * (info.chance or 0)) or "last trigger: none yet", COLORS.text },
		{ string.format("crackle now: %.2f pops/s", (engineState.throttle < B.cracklePedal and info.crackleRate) or 0), COLORS.muted },
	}
	local burst = car.backfireBurst
	if burst then
		lines[#lines + 1] = { string.format("BURST %s: %d of %d left, next in %.0f ms, level %.1f dB", burst.kind, burst.left, burst.count,
			math.max(0, burst.nextAt - now) * 1000, 20 * math.log10(burst.level)), COLORS.green }
	elseif (car.backfireReadyAt or 0) > now then
		lines[#lines + 1] = { string.format("cooldown %.2f s", car.backfireReadyAt - now), COLORS.muted }
	else
		lines[#lines + 1] = { "ready", COLORS.muted }
	end
	local played = {}
	for i = #recentPops, 1, -1 do
		local pop = recentPops[i]
		if pop.vehicle == car.entity and now - pop.at < 3 then played[#played + 1] = string.format("%.2f", now - pop.at) end
	end
	lines[#lines + 1] = { "pops played (s ago): " .. (#played > 0 and table.concat(played, "  ") or "-"), COLORS.muted }

	local x, y, width, rowHeight = 20, ScrH() * 0.3, 420, 16
	draw.RoundedBox(4, x, y, width, #lines * rowHeight + 10, COLORS.background)
	for i, line in ipairs(lines) do
		draw.SimpleText(line[1], i == 1 and "DermaDefaultBold" or "DermaDefault", x + 8, y + 5 + (i - 1) * rowHeight, line[2])
	end
end)

--[[
	Exhaust tips (AudioEngine.CAR_EXHAUSTS in sh_carlist): where a model's backfires sound and flame.
	Stand behind the car and look at the middle of a pipe:
	  audio_engine_exhaust_pick                  a tip on your aim line at the outermost part of the car's
	                                             own mesh within AIM_RADIUS of it: aiming into a pipe, its
	                                             rim (the render box's face, which sat behind the pipes,
	                                             only when the mesh can't be read)
	  audio_engine_exhaust_pick_mirror           the same and its mirror image across the car's centre line
	                                             (half way between the wheels), as a pair
	  audio_engine_exhaust_nudge <fwd> <right> <up>   move the last pick that many units along the car's
	                                             axes (negative = back / left / down); a mirrored pair
	                                             moves together, mirrored
	  audio_engine_exhaust_undo / _clear         drop the last pick (a pair: both) / all of the model's
	  audio_engine_exhaust_print                 the lines for sh_carlist: console, clipboard and
	                                             data/audio_engine_debug/exhausts.txt
	audio_engine_exhaust_show 1 (a pick turns it on): green = the tips, numbered, a line out of the back;
	amber = where a pick would land. Every tip flames on each pop.
]]
local exhaustShowConVar = CreateClientConVar("audio_engine_exhaust_show", "0", false, false,
	"1 = mark the picked exhaust tips and where audio_engine_exhaust_pick would put one (debug tools)")
local EXHAUST_REACH = 1000
local AIM_RADIUS = 3            -- in: mesh points this close to the aim line count (a pipe's rim)
local editedExhaustModels = {}
-- the last pick: { vehicle, model, count = 1 or 2 (a mirrored pair: the last two tips) }
local lastPick

local function modelKey(vehicle) return string.lower(vehicle:GetModel() or "") end

local function noseOf(vehicle)
	local car = AudioEngine.GetClientCar and AudioEngine.GetClientCar(vehicle)
	return (car and car.localNoseDirection) or Vector(0, 1, 0)
end
local function axesOf(vehicle)
	local forward, up = Vector(noseOf(vehicle)), Vector(0, 0, 1)
	local right = forward:Cross(up)
	right:Normalize()
	return forward, right, up
end

-- every vertex of a model's mesh (bind pose = the car's own space), as x, y, z runs; false if unreadable
local meshPoints = {}
local function pointsOf(model)
	local points = meshPoints[model]
	if points ~= nil then return points end
	points = false
	local succeeded, meshes = pcall(util.GetModelMeshes, model, 0, 0)
	if succeeded and istable(meshes) then
		local flat, count = {}, 0
		for _, mesh in ipairs(meshes) do
			for _, vertex in ipairs(mesh.verticies or mesh.triangles or {}) do
				local position = vertex.pos
				if position then
					flat[count + 1], flat[count + 2], flat[count + 3] = position.x, position.y, position.z
					count = count + 3
				end
			end
		end
		if count > 0 then points = flat end
	end
	meshPoints[model] = points
	return points
end

-- along the aim line (in the car's space), the first point level with mesh within AIM_RADIUS of the line
local function meshAim(vehicle, origin, direction)
	local points = pointsOf(vehicle:GetModel() or "")
	if not points then return nil end
	local localOrigin = vehicle:WorldToLocal(origin)
	local localDirection = vehicle:WorldToLocal(origin + direction) - localOrigin
	local ox, oy, oz = localOrigin.x, localOrigin.y, localOrigin.z
	local dx, dy, dz = localDirection.x, localDirection.y, localDirection.z
	local radiusSquared, nearest = AIM_RADIUS * AIM_RADIUS, math.huge
	for i = 1, #points, 3 do
		local vx, vy, vz = points[i] - ox, points[i + 1] - oy, points[i + 2] - oz
		local along = vx * dx + vy * dy + vz * dz
		if along > 0 and along < nearest then
			local px, py, pz = vx - along * dx, vy - along * dy, vz - along * dz
			if px * px + py * py + pz * pz <= radiusSquared then nearest = along end
		end
	end
	if nearest == math.huge then return nil end
	return Vector(ox + dx * nearest, oy + dy * nearest, oz + dz * nearest)
end

-- the car your aim reaches first (its render box), and the pick there in its own space
local function exhaustAim()
	local player = LocalPlayer()
	if not (IsValid(player) and EngineDebug.Allowed(player)) then return nil end
	local origin, direction = player:EyePos(), player:GetAimVector()
	local delta = direction * EXHAUST_REACH
	local bestVehicle, bestFraction, bestPosition
	for _, vehicle in ipairs(ents.FindByClass("prop_vehicle_jeep")) do
		if vehicle:GetPos():DistToSqr(origin) < EXHAUST_REACH * EXHAUST_REACH * 1.5 then
			local mins, maxs = vehicle:GetRenderBounds()
			local hit, _, fraction = util.IntersectRayWithOBB(origin, delta, vehicle:GetPos(), vehicle:GetAngles(), mins, maxs)
			if hit and fraction and fraction > 0 and (not bestFraction or fraction < bestFraction) then
				bestVehicle, bestFraction, bestPosition = vehicle, fraction, hit
			end
		end
	end
	if not bestVehicle then return nil end
	local onMesh = meshAim(bestVehicle, origin, direction)
	if onMesh then return bestVehicle, onMesh, "mesh" end
	return bestVehicle, bestVehicle:WorldToLocal(bestPosition), "box"
end

-- a point on the car's centre plane: half way between its wheels (else its origin)
local function centreOf(vehicle)
	local sum, count = Vector(0, 0, 0), 0
	for _, name in ipairs({ "wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr" }) do
		local id = vehicle:LookupAttachment(name)
		local attachment = id and id > 0 and vehicle:GetAttachment(id)
		if attachment then sum:Add(vehicle:WorldToLocal(attachment.Pos)); count = count + 1 end
	end
	if count == 0 then return sum end
	sum:Div(count)
	return sum
end
local function mirrorOf(vehicle, position)
	local _, right = axesOf(vehicle)
	return position - right * (2 * (position - centreOf(vehicle)):Dot(right))
end

local function describe(position) return string.format("Vector(%.1f, %.1f, %.1f)", position.x, position.y, position.z) end

local function addTips(mirrored)
	local vehicle, position, how = exhaustAim()
	if not vehicle then print("audio_engine_exhaust_pick: stand outside a car and look at an exhaust pipe (debug tools: superadmin, audio_engine_debug 1)") return end
	local model = modelKey(vehicle)
	AudioEngine.CAR_EXHAUSTS[model] = AudioEngine.CAR_EXHAUSTS[model] or {}
	local tips = AudioEngine.CAR_EXHAUSTS[model]
	tips[#tips + 1] = position
	if mirrored then tips[#tips + 1] = mirrorOf(vehicle, position) end
	lastPick, editedExhaustModels[model] = { vehicle = vehicle, model = model, count = mirrored and 2 or 1 }, true
	RunConsoleCommand("audio_engine_exhaust_show", "1")
	local note = how == "box" and "  (the car's box: its mesh couldn't be read; nudge it forward)" or ""
	print(string.format("exhaust tip %d of %s: %s%s", mirrored and #tips - 1 or #tips, model, describe(position), note))
	if mirrored then print(string.format("exhaust tip %d (mirror): %s", #tips, describe(tips[#tips]))) end
end
concommand.Add("audio_engine_exhaust_pick", function() addTips(false) end, nil,
	"Add an exhaust tip where you look at a car (debug tools)")
concommand.Add("audio_engine_exhaust_pick_mirror", function() addTips(true) end, nil,
	"Add an exhaust tip where you look and its mirror image on the other side of the car (debug tools)")

local function lastTips()
	local tips = lastPick and AudioEngine.CAR_EXHAUSTS[lastPick.model]
	if not tips or #tips < lastPick.count then return nil end
	return tips
end

concommand.Add("audio_engine_exhaust_nudge", function(_, _, arguments)
	local tips = lastTips()
	if not tips then print("audio_engine_exhaust_nudge: pick a tip first") return end
	local forward, right, up = Vector(0, 1, 0), Vector(1, 0, 0), Vector(0, 0, 1)
	if IsValid(lastPick.vehicle) then forward, right, up = axesOf(lastPick.vehicle) end
	local alongForward, alongRight, alongUp = tonumber(arguments[1]) or 0, tonumber(arguments[2]) or 0, tonumber(arguments[3]) or 0
	-- a mirrored pair: the first moves as asked, its mirror the other way sideways
	local first = #tips - lastPick.count + 1
	for index = first, #tips do
		local sideways = index == first and alongRight or -alongRight
		tips[index] = tips[index] + forward * alongForward + right * sideways + up * alongUp
		print(string.format("exhaust tip %d of %s: %s", index, lastPick.model, describe(tips[index])))
	end
end, nil, "Move the last exhaust tip (or mirrored pair): <forward> <right> <up> units (debug tools)")

concommand.Add("audio_engine_exhaust_undo", function()
	local tips = lastTips()
	if not tips or #tips == 0 then print("audio_engine_exhaust_undo: nothing to undo") return end
	for _ = 1, lastPick.count do tips[#tips] = nil end
	print(string.format("%s: %d exhaust tip(s) left", lastPick.model, #tips))
	lastPick.count = 1   -- a further undo drops one tip at a time
end, nil, "Drop the last exhaust tip, or the last mirrored pair (debug tools)")

concommand.Add("audio_engine_exhaust_clear", function()
	local vehicle = exhaustAim()
	local model = vehicle and modelKey(vehicle) or (lastPick and lastPick.model)
	if not model then print("audio_engine_exhaust_clear: look at a car") return end
	AudioEngine.CAR_EXHAUSTS[model] = nil
	editedExhaustModels[model] = true
	if lastPick and lastPick.model == model then lastPick = nil end
	print(model .. ": exhaust tips cleared (back to the model's attachments)")
end, nil, "Clear the exhaust tips of the car you look at (debug tools)")

concommand.Add("audio_engine_exhaust_print", function()
	local lines = {}
	for model in SortedPairs(editedExhaustModels) do
		local tips = AudioEngine.CAR_EXHAUSTS[model]
		if tips and #tips > 0 then
			local described = {}
			for i, tip in ipairs(tips) do described[i] = describe(tip) end
			lines[#lines + 1] = string.format('\t["%s"] = { %s },', model, table.concat(described, ", "))
		end
	end
	if #lines == 0 then print("audio_engine_exhaust_print: no tips picked yet") return end
	local text = table.concat(lines, "\n")
	print(text)
	SetClipboardText(text)
	file.CreateDir("audio_engine_debug")
	file.Write("audio_engine_debug/exhausts.txt", text .. "\n")
	print("(copied to the clipboard and written to data/audio_engine_debug/exhausts.txt)")
end, nil, "Print the picked exhaust tips as sh_carlist lines (debug tools)")

local TIP_COLOR, AIM_COLOR = Color(95, 211, 138), Color(255, 165, 61)
local TIP_DRAW_RANGE = 1500
local AIM_PREVIEW_STEP = 0.1
local aimPreview = { nextAt = 0 }

-- the cars near you with picked tips, and their tips
local function eachShownTip(callback)
	local player = LocalPlayer()
	if not (IsValid(player) and EngineDebug.Allowed(player)) then return end
	local eye = player:EyePos()
	for _, vehicle in ipairs(ents.FindByClass("prop_vehicle_jeep")) do
		local tips = vehicle:GetPos():DistToSqr(eye) < TIP_DRAW_RANGE * TIP_DRAW_RANGE and AudioEngine.CAR_EXHAUSTS[modelKey(vehicle)]
		if tips then
			for i, tip in ipairs(tips) do callback(vehicle, i, vehicle:LocalToWorld(tip)) end
		end
	end
end

hook.Add("PostDrawTranslucentRenderables", "audio_engine_exhaust_debug", function(_, skybox)
	if skybox or not exhaustShowConVar:GetBool() then return end
	eachShownTip(function(vehicle, _, position)
		local rearward = -Vector(noseOf(vehicle))
		rearward:Rotate(vehicle:GetAngles())
		render.DrawWireframeSphere(position, 1.5, 8, 8, TIP_COLOR, true)
		render.DrawLine(position, position + rearward * 12, TIP_COLOR, true)
	end)
	-- where a pick would land: worked out 10 times a second (it walks the car's mesh)
	local now = RealTime()
	if now >= aimPreview.nextAt then
		aimPreview.nextAt = now + AIM_PREVIEW_STEP
		aimPreview.vehicle, aimPreview.position = exhaustAim()
	end
	if IsValid(aimPreview.vehicle) then render.DrawWireframeSphere(aimPreview.vehicle:LocalToWorld(aimPreview.position), 1, 6, 6, AIM_COLOR, true) end
end)

hook.Add("HUDPaint", "audio_engine_exhaust_debug", function()
	if not exhaustShowConVar:GetBool() then return end
	eachShownTip(function(_, index, position)
		local screen = position:ToScreen()
		if screen.visible then draw.SimpleText(tostring(index), "DermaDefaultBold", screen.x + 6, screen.y - 14, TIP_COLOR) end
	end)
end)
