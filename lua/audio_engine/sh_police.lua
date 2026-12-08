--[[
	Emergency lights. The marked police cars and the fire and medical job vehicles
	(AudioEngine.JOB_VEHICLES entries named here) get PERP's light bar on the roof and spawn in their
	livery; the ambulances and the fire truck have lights of their own in the model
	(AudioEngine.BUILTIN_LIGHTS), which light up instead (cl_police.lua draws those). sv_police.lua
	attaches the bar and switches the lights.

	scheme: the colours and the siren's tones: "police" (red / white / blue, the default),
	"fire" (red / yellow), "medical" (red / white). Networked as NW2 audio_lightscheme.

	The bar: PERP's, models/perpheads/props/police_lightbar.mdl (PERPHeads content, workshop 2897742669,
	required). Model space: long axis X (-29.7..29.7), front +Y, base at z 0, lenses z 3.3..5.0: the
	same way round as the TDM cars (nose +Y, -X the driver's side), so it mounts unturned. Since
	2026-12 every LED cell is its own material, materials/models/jarheads/props/police_lightbar/
	led_<l|r>_<f|r|s>_<n>.vmt (L = -X, the driver's side; F front, R rear: n 1..4 out from the middle;
	S the rounded end: 1 front corner, 2 end, 3 rear corner; PERP's LIGHTBAR_CELLS has their
	positions). PERP's are plain textures (its gamemode lights them from Lua); the server puts this
	addon's flashing materials (materials/police_lightbar/flash_small_*, dev/police_lightbar) on the
	cells with SetSubMaterial (AudioEngine.LightbarCellMaterial, on a mode change only), whose VMT
	proxies run the pattern. No centre lens. (This addon's own rebuild of the bar, lit by its skins,
	was removed 2026-12-08.) An older PERP bar without the cell materials stays unlit.
]]
local AudioEngine = AUDIO_ENGINE

AudioEngine.LIGHTBAR_MODEL = "models/perpheads/props/police_lightbar.mdl"
-- PERP's 2026-12 bar, a material per LED cell (one of its cell materials is on disk)
AudioEngine.LIGHTBAR_CELLS = file.Exists("materials/models/jarheads/props/police_lightbar/led_l_f_1.vmt", "GAME")
AudioEngine.LIGHTBAR_ANGLE = Angle(0, 0, 0)

--[[
	spawn name (AudioEngine.JOB_VEHICLES) -> where the bar sits, in the car's model space. PERP's own
	placement (2026-12-08, from its vehicle definitions): the car model's "vehicle_engine" attachment
	+ VEHICLE.LightBarOffset (perpOffset here), angles 0. mount = that, with the attachment where the
	model's idle pose puts it (the 340i raises its body bone 12 there: 68.5, what the user had set in
	game). Read offline from the models (MDL reader, dev scratch); the old mounts were measured from
	the meshes (+10.5 guessed from the 340i), five of them ~11.5 too high.
	bodygroups: by name, set on spawn (the Crown Vic shares its model with the taxi: no roof sign, no meter)
	builtin: the model's own lights (AudioEngine.BUILTIN_LIGHTS), no bar
	PERP's bar colours (LightBarColors, its left = driver's side first): police blue / red, fire
	yellow / red, medical white / red; ours are the other way round (driver's side red), not changed.
]]
AudioEngine.POLICE_VEHICLES = {
	["BMW 340i Police"] = { mount = Vector(0, -8.52, 68.5), perpOffset = Vector(0, -100, 12.5) },
	["BMW M5 E60 Police"] = { mount = Vector(0, -5, 71), perpOffset = Vector(0, -80, 41) },
	["Dodge Charger 2012 Police"] = { mount = Vector(0, -3, 71.8), perpOffset = Vector(0, -88, 40) },
	["Dodge Charger SRT-8 Police"] = { mount = Vector(0, 0, 67), perpOffset = Vector(0, -90, 27) },
	["Ford Crown Victoria Police"] = { mount = Vector(0, 5, 69.5), perpOffset = Vector(0, -85, 29.5), bodygroups = { sign = 1, stuff = 1 } },
	["Ford Transit 2016 (Police)"] = { mount = Vector(0, 0, 111.77), perpOffset = Vector(0, -100, 71) },
	["Land Rover Range Rover 2012 Police"] = { mount = Vector(0, 0, 91), perpOffset = Vector(0, -70, 61) },
	["Mercedes SL65 AMG Police"] = { mount = Vector(0, -17, 58), perpOffset = Vector(0, -90, 27) },
	["Porsche Cayenne Turbo S Police"] = { mount = Vector(0, -10, 82.98), perpOffset = Vector(0, -90, 48) },
	-- fire (the F350's own roof lights are amber clearance lights: it gets a bar behind them)
	["Dodge RAM SRT10 Fire Rescue"] = { mount = Vector(0, -5, 85.5), perpOffset = Vector(0, -90, 45.5), scheme = "fire" },
	["Ford F350 Fire Rescue"] = { mount = Vector(0, 10, 80.5), perpOffset = Vector(0, -90, 40.5), scheme = "fire" },
	["Land Rover Defender Fire"] = { mount = Vector(0.21, 0.59, 103.71), perpOffset = Vector(-37, -18, -8), scheme = "fire" },
	["Fire Truck"] = { builtin = true, scheme = "fire" },
	-- medical
	["Audi RS4 Avant First Responder"] = { mount = Vector(0, -15, 69), perpOffset = Vector(0, -105, 39), scheme = "medical" },
	["Toyota Prius Medic"] = { mount = Vector(0, -5, 72), perpOffset = Vector(0, -95, 42), scheme = "medical" },
	["Ambulance"] = { builtin = true, scheme = "medical" },
	["Ford F450 Ambulance"] = { builtin = true, scheme = "medical" },
}

--[[
	Lights built into the model (lower-case model path), placed from the meshes: each lamp's lens
	(pos, n = outward normal, w x h) in the space of the model's body bone, so in game they follow
	the bone (cl_police.lua, GetBoneMatrix): the GTA IV ports have their body bone turned 90 deg,
	and TDM models move theirs in the idle pose. color: a lamp colour of cl_police.lua (the lens
	texture's own); side -1 = driver's side, 1 = passenger's, 0 = centre; group as the bar's
	modules (o / i: the two halves of the wig-wag, c: centre). Headlights, tail lights and
	indicators are left out. Made with an MDL/VVD reader from the lens material's vertices.
]]
AudioEngine.BUILTIN_LIGHTS = {
	["models/sickness/meatwagon.mdl"] = { bone = "car.body", lamps = {
		{ position = Vector(41.52, 78.31, -20.52), normal = Vector(0.97, 0.24, -0), width = 6.5, height = 4.5, color = "red", side = -1, group = "o" },
		{ position = Vector(32.02, 78.31, -20.52), normal = Vector(-0.97, 0.24, -0), width = 6.5, height = 4.5, color = "red", side = -1, group = "o" },
		{ position = Vector(45.02, 78.31, -13.62), normal = Vector(0.97, 0.24, -0), width = 6.5, height = 4.5, color = "white", side = -1, group = "o" },
		{ position = Vector(35.52, 78.31, -13.62), normal = Vector(-0.97, 0.24, -0), width = 6.5, height = 4.5, color = "white", side = -1, group = "o" },
		{ position = Vector(48.42, 78.31, -6.82), normal = Vector(0.97, 0.24, -0), width = 6.5, height = 4.5, color = "red", side = -1, group = "i" },
		{ position = Vector(38.92, 78.31, -6.82), normal = Vector(-0.97, 0.24, -0), width = 6.5, height = 4.5, color = "red", side = -1, group = "i" },
		{ position = Vector(51.82, 78.31, -0.02), normal = Vector(0.97, 0.24, -0), width = 6.5, height = 4.5, color = "white", side = 0, group = "c" },
		{ position = Vector(42.32, 78.31, -0.02), normal = Vector(-0.97, 0.24, -0), width = 6.5, height = 4.5, color = "white", side = 0, group = "c" },
		{ position = Vector(48.42, 78.31, 6.78), normal = Vector(0.97, 0.24, -0), width = 6.5, height = 4.5, color = "red", side = 1, group = "i" },
		{ position = Vector(38.92, 78.31, 6.78), normal = Vector(-0.97, 0.24, -0), width = 6.5, height = 4.5, color = "red", side = 1, group = "i" },
		{ position = Vector(45.02, 78.31, 13.58), normal = Vector(0.97, 0.24, -0), width = 6.5, height = 4.5, color = "white", side = 1, group = "o" },
		{ position = Vector(35.52, 78.31, 13.58), normal = Vector(-0.97, 0.24, -0), width = 6.5, height = 4.5, color = "white", side = 1, group = "o" },
		{ position = Vector(41.52, 78.31, 20.48), normal = Vector(0.97, 0.24, -0), width = 6.5, height = 4.5, color = "red", side = 1, group = "o" },
		{ position = Vector(32.02, 78.31, 20.48), normal = Vector(-0.97, 0.24, -0), width = 6.5, height = 4.5, color = "red", side = 1, group = "o" },
		{ position = Vector(-144.98, 86.21, -5.22), normal = Vector(-1, 0.1, -0), width = 8, height = 4, color = "white", side = -1, group = "i" },
		{ position = Vector(-144.98, 86.21, 5.58), normal = Vector(-1, 0.1, -0), width = 8, height = 4, color = "white", side = 1, group = "i" },
		{ position = Vector(-144.98, 86.21, -15.92), normal = Vector(-1, 0.1, -0), width = 8, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(-144.98, 86.21, 16.28), normal = Vector(-1, 0.1, -0), width = 8, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(-144.98, 86.21, -26.32), normal = Vector(-1, 0.1, -0), width = 8, height = 4, color = "white", side = -1, group = "i" },
		{ position = Vector(-144.98, 86.21, 26.68), normal = Vector(-1, 0.1, -0), width = 8, height = 4, color = "white", side = 1, group = "i" },
		{ position = Vector(-144.98, 86.21, -34.92), normal = Vector(-1, 0.1, -0), width = 8, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(-144.98, 86.21, 35.28), normal = Vector(-1, 0.1, -0), width = 8, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(-144.98, 86.21, -44.72), normal = Vector(-1, 0.1, -0), width = 6, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(-144.98, 86.21, 45.08), normal = Vector(-1, 0.1, -0), width = 6, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(-144.48, 80.21, -37.62), normal = Vector(-1, 0, -0), width = 7, height = 5.5, color = "red", side = -1, group = "i" },
		{ position = Vector(-144.48, 80.21, 37.98), normal = Vector(-1, 0, -0), width = 7, height = 5.5, color = "red", side = 1, group = "i" },
		{ position = Vector(1.82, 77.51, -49.22), normal = Vector(0, 0, -1), width = 7, height = 5.5, color = "red", side = -1, group = "o" },
		{ position = Vector(1.82, 77.51, 49.58), normal = Vector(0, 0, 1), width = 7, height = 5.5, color = "red", side = 1, group = "o" },
		{ position = Vector(-17.38, 77.51, -49.22), normal = Vector(0, 0, -1), width = 7, height = 5.5, color = "white", side = -1, group = "i" },
		{ position = Vector(-17.38, 77.51, 49.58), normal = Vector(0, 0, 1), width = 7, height = 5.5, color = "white", side = 1, group = "i" },
		{ position = Vector(-111.18, 77.51, -49.22), normal = Vector(0, 0, -1), width = 7, height = 5.5, color = "white", side = -1, group = "i" },
		{ position = Vector(-111.18, 77.51, 49.58), normal = Vector(0, 0, 1), width = 7, height = 5.5, color = "white", side = 1, group = "i" },
		{ position = Vector(-130.38, 77.51, -49.22), normal = Vector(0, 0, -1), width = 7, height = 5.5, color = "red", side = -1, group = "o" },
		{ position = Vector(-130.38, 77.51, 49.58), normal = Vector(0, 0, 1), width = 7, height = 5.5, color = "red", side = 1, group = "o" },
		{ position = Vector(117.92, 30.01, -17.32), normal = Vector(1, 0, -0), width = 5, height = 3, color = "red", side = -1, group = "o" },
		{ position = Vector(117.92, 30.01, 17.68), normal = Vector(1, 0, -0), width = 5, height = 3, color = "red", side = 1, group = "o" },
		{ position = Vector(117.92, 30.01, -10.62), normal = Vector(1, 0, -0), width = 5, height = 3, color = "red", side = -1, group = "i" },
		{ position = Vector(117.92, 30.01, 10.98), normal = Vector(1, 0, -0), width = 5, height = 3, color = "red", side = 1, group = "i" },
	} },
	["models/tdmcars/truckfire.mdl"] = { bone = "car.body", lamps = {
		{ position = Vector(175.3, 99.87, 0.06), normal = Vector(0.98, 0.2, -0), width = 7, height = 4, color = "yellow", side = 0, group = "c" },
		{ position = Vector(164.3, 99.87, 0.06), normal = Vector(-0.98, 0.2, -0), width = 7, height = 4, color = "yellow", side = 0, group = "c" },
		{ position = Vector(175.3, 99.87, -12.54), normal = Vector(0.98, 0.2, -0), width = 7, height = 4, color = "yellow", side = -1, group = "i" },
		{ position = Vector(164.3, 99.87, -12.54), normal = Vector(-0.98, 0.2, -0), width = 7, height = 4, color = "yellow", side = -1, group = "i" },
		{ position = Vector(175.3, 99.87, 13.06), normal = Vector(0.98, 0.2, -0), width = 7, height = 4, color = "yellow", side = 1, group = "i" },
		{ position = Vector(164.3, 99.87, 13.06), normal = Vector(-0.98, 0.2, -0), width = 7, height = 4, color = "yellow", side = 1, group = "i" },
		{ position = Vector(175.3, 99.87, -30.74), normal = Vector(0.98, 0.2, -0), width = 7, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(147.8, 99.87, -39.24), normal = Vector(-0.98, 0.2, -0), width = 7, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(175.3, 99.87, 31.26), normal = Vector(0.98, 0.2, -0), width = 7, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(147.8, 99.87, 39.76), normal = Vector(-0.98, 0.2, -0), width = 7, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(154.8, 99.87, -48.24), normal = Vector(0, 0.2, -0.98), width = 7, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(154.8, 99.87, 48.76), normal = Vector(0, 0.2, 0.98), width = 7, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(82.3, 99.87, -35.34), normal = Vector(0.98, 0.2, -0), width = 8, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(54.3, 99.87, -35.34), normal = Vector(-0.98, 0.2, -0), width = 8, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(68.3, 99.87, -41.74), normal = Vector(0, 0.2, -0.98), width = 8, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(82.3, 99.87, 35.86), normal = Vector(0.98, 0.2, -0), width = 8, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(54.3, 99.87, 35.86), normal = Vector(-0.98, 0.2, -0), width = 8, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(68.3, 99.87, 42.26), normal = Vector(0, 0.2, 0.98), width = 8, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(-167.7, 98.97, -26.14), normal = Vector(-0.98, 0.2, -0), width = 8, height = 4.5, color = "yellow", side = -1, group = "i" },
		{ position = Vector(-167.7, 98.97, 26.66), normal = Vector(-0.98, 0.2, -0), width = 8, height = 4.5, color = "yellow", side = 1, group = "i" },
		{ position = Vector(-167.7, 98.97, -44.54), normal = Vector(-0.98, 0.2, -0), width = 8, height = 4.5, color = "yellow", side = -1, group = "o" },
		{ position = Vector(-167.7, 98.97, 45.06), normal = Vector(-0.98, 0.2, -0), width = 8, height = 4.5, color = "yellow", side = 1, group = "o" },
		{ position = Vector(199.1, 44.27, -18.44), normal = Vector(1, 0, -0), width = 4, height = 8, color = "red", side = -1, group = "i" },
		{ position = Vector(199.1, 44.27, 18.96), normal = Vector(1, 0, -0), width = 4, height = 8, color = "red", side = 1, group = "i" },
		{ position = Vector(199.1, 44.27, -23.24), normal = Vector(1, 0, -0), width = 4, height = 8, color = "yellow", side = -1, group = "o" },
		{ position = Vector(199.1, 44.27, 23.76), normal = Vector(1, 0, -0), width = 4, height = 8, color = "yellow", side = 1, group = "o" },
	} },
	["models/tdmcars/f450_ambo.mdl"] = { bone = "Bone001", lamps = {
		{ position = Vector(-35.5, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 8, height = 4.5, color = "red", side = -1, group = "o" },
		{ position = Vector(-26, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 5, height = 4.5, color = "red", side = -1, group = "o" },
		{ position = Vector(-21.6, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 5, height = 4.5, color = "white", side = -1, group = "o" },
		{ position = Vector(-17.2, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 5, height = 4.5, color = "red", side = -1, group = "i" },
		{ position = Vector(-6, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 5, height = 4.5, color = "white", side = -1, group = "i" },
		{ position = Vector(6, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 5, height = 4.5, color = "white", side = 1, group = "i" },
		{ position = Vector(18.6, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 5, height = 4.5, color = "red", side = 1, group = "i" },
		{ position = Vector(23, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 5, height = 4.5, color = "white", side = 1, group = "o" },
		{ position = Vector(27.3, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 5, height = 4.5, color = "red", side = 1, group = "o" },
		{ position = Vector(36, 23.5, 95.6), normal = Vector(0, 0.99, 0.15), width = 8, height = 4.5, color = "red", side = 1, group = "o" },
		{ position = Vector(-44.2, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(-34.4, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "white", side = -1, group = "o" },
		{ position = Vector(-25.8, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "red", side = -1, group = "o" },
		{ position = Vector(-15.5, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "white", side = -1, group = "i" },
		{ position = Vector(-4.7, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "red", side = -1, group = "i" },
		{ position = Vector(6, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "white", side = 1, group = "i" },
		{ position = Vector(16.8, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "red", side = 1, group = "i" },
		{ position = Vector(27.2, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "white", side = 1, group = "o" },
		{ position = Vector(35.7, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(45.6, -148, 106.5), normal = Vector(0, -1, 0.1), width = 8, height = 4, color = "red", side = 1, group = "o" },
		{ position = Vector(-48.6, -133.5, 98), normal = Vector(-1, 0, 0), width = 7, height = 6, color = "red", side = -1, group = "o" },
		{ position = Vector(-48.6, -114.3, 98), normal = Vector(-1, 0, 0), width = 7, height = 6, color = "white", side = -1, group = "i" },
		{ position = Vector(-48.6, -20.5, 98), normal = Vector(-1, 0, 0), width = 7, height = 6, color = "white", side = -1, group = "i" },
		{ position = Vector(-48.6, -1.3, 98), normal = Vector(-1, 0, 0), width = 7, height = 6, color = "red", side = -1, group = "o" },
		{ position = Vector(49.9, -133.5, 98), normal = Vector(1, 0, 0), width = 7, height = 6, color = "red", side = 1, group = "o" },
		{ position = Vector(49.9, -114.3, 98), normal = Vector(1, 0, 0), width = 7, height = 6, color = "white", side = 1, group = "i" },
		{ position = Vector(49.9, -1.3, 98), normal = Vector(1, 0, 0), width = 7, height = 6, color = "red", side = 1, group = "o" },
	} },
}

-- the livery: the job vehicle's skin (11 on the TDM models; the Crown Vic's police one is 12, 11 is
-- its taxi; the Transit has only one)
AudioEngine.POLICE_BY_SCRIPT = {}
for _, job in ipairs(AudioEngine.JOB_VEHICLES) do
	local police = AudioEngine.POLICE_VEHICLES[job[1]]
	if police then
		police.script = job[3]
		police.skin = job[4]
		AudioEngine.POLICE_BY_SCRIPT[job[3]] = police
	end
end

AudioEngine.LIGHT_MODES = { "CODE 2", "CODE 3" }

--[[
	Phase: half the cars run their pattern half a period later (cars side by side alternate rather
	than flash together): the car's EntIndex picks it. The cell materials (the other wig-wag half's
	material) and cl_police's drawn lights, glow and the HUD all follow it (AudioEngine.LightPhaseTime).
]]
AudioEngine.LIGHT_PERIODS = { 1.2, 0.5 }   -- CODE 2, CODE 3 (cl_police's CODE2 / CODE3, the VMTs' timings)

function AudioEngine.LightPhase(vehicle)
	return vehicle:EntIndex() % 2
end

-- the time a car's light pattern is at (its phase offset added)
function AudioEngine.LightPhaseTime(vehicle, mode)
	local period = AudioEngine.LIGHT_PERIODS[mode]
	if not period or AudioEngine.LightPhase(vehicle) == 0 then return CurTime() end
	return CurTime() + period / 2
end

--[[
	PERP's bar (AudioEngine.LIGHTBAR_CELLS): the flashing material for one of its LED cells (the pattern
	the removed rebuild's skins gave its lenses): the driver's side red, the passenger's side the
	scheme's colour; cells 1-2 of a face (inner) and 3-4 (outer) flash in opposite wig-wag halves, the
	end cells (S) with the outer ones; phase 0: driver inner b, outer a, end a, the passenger's the other
	way round; phase 1 swapped. cl_police's isLit is the same pattern (dev/police_lightbar/check_cells.js).
	Every cell maps its whole texture (UV 0..1), so the lens's frames fit. nil = unlit (PERP's own).
	cell: the material's name, led_<l|r>_<f|r|s>_<n> (any case).
]]
local PASSENGER_COLORS = { police = "blue", fire = "yellow", medical = "white" }

function AudioEngine.LightbarCellMaterial(vehicle, mode, cell)
	if mode < 1 or mode > #AudioEngine.LIGHT_MODES then return nil end
	local side, face, number = string.match(string.lower(cell), "led_([lr])_([frs])_(%d)$")
	if not side then return nil end
	local driver = side == "l"
	local first   -- the cell's half of the wig-wag in phase 0
	if face == "s" then
		first = driver
	elseif tonumber(number) <= 2 then
		first = not driver
	else
		first = driver
	end
	if AudioEngine.LightPhase(vehicle) == 1 then first = not first end
	local color = driver and "red" or (PASSENGER_COLORS[vehicle:GetNW2String("audio_lightscheme", "police")] or "blue")
	return "police_lightbar/flash_small_" .. color .. "_code" .. (mode + 1) .. "_" .. (first and "a" or "b")
end

