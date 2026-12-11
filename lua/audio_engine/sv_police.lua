--[[
	Emergency lights (sh_police.lua): on spawn a police, fire or medical car gets its livery and
	the bar, parented to the car (a car with lights of its own in the model carries them itself:
	the car is its own audio_lightbar). The driver switches the lights (audio_engine_lights, sent
	by the light key in cl_police.lua): off -> CODE 2 -> CODE 3 -> off. The mode is NW2
	audio_lights on the car, the bar NW2 audio_lightbar, the colours NW2 audio_lightscheme; the
	clients draw the flashing.
]]
local AudioEngine = AUDIO_ENGINE

local KEY_COOLDOWN = 0.25
local warnedModel = false

-- spawn-menu cars that fell back to the test script keep the PERP script they stand for (sh_perp.lua)
local function policeEntry(vehicle)
	local vehicleTable = vehicle.VehicleTable
	local script = istable(vehicleTable) and vehicleTable.AudioPerpScript or AudioEngine.VehicleScriptOf(vehicle)

	return script and AudioEngine.POLICE_BY_SCRIPT[string.lower(script)]
end

local function attachLightbar(vehicle, police)
	if IsValid(vehicle.audioLightbar) then return end
	vehicle:SetNW2String("audio_lightscheme", police.scheme or "police")
	if police.builtin then
		vehicle.audioLightbar = vehicle
		vehicle:SetNW2Entity("audio_lightbar", vehicle)
		return
	end
	if not util.IsValidModel(AudioEngine.LIGHTBAR_MODEL) then
		if not warnedModel then
			warnedModel = true
			MsgN("[Audio Engine] police cars get no lightbar: ", AudioEngine.LIGHTBAR_MODEL, " isn't mounted")
		end
		return
	end
	local lightbar = ents.Create("prop_dynamic")
	lightbar:SetModel(AudioEngine.LIGHTBAR_MODEL)
	lightbar:SetPos(vehicle:LocalToWorld(police.mount))
	lightbar:SetAngles(vehicle:LocalToWorldAngles(AudioEngine.LIGHTBAR_ANGLE))
	lightbar:SetParent(vehicle)
	lightbar:Spawn()
	lightbar:SetSolid(SOLID_NONE)
	lightbar:DrawShadow(false)
	vehicle:DeleteOnRemove(lightbar)
	vehicle.audioLightbar = lightbar
	vehicle:SetNW2Entity("audio_lightbar", lightbar)
end

local function setupPolice(vehicle)
	if not IsValid(vehicle) or not vehicle:IsVehicle() then return end
	local police = policeEntry(vehicle)
	if not police then return end
	if police.skin > 0 and police.skin < vehicle:SkinCount() then vehicle:SetSkin(police.skin) end
	for name, value in pairs(police.bodygroups or {}) do
		local bodygroupId = vehicle:FindBodygroupByName(name)
		if bodygroupId >= 0 then vehicle:SetBodygroup(bodygroupId, value) end
	end
	attachLightbar(vehicle, police)
end

hook.Add("OnEntityCreated", "audio_engine_police", function(entity)
	if entity:GetClass() ~= "prop_vehicle_jeep" then return end
	timer.Simple(0, function() setupPolice(entity) end)
end)

-- lua refresh: cars already out there
for _, vehicle in ipairs(ents.FindByClass("prop_vehicle_jeep")) do setupPolice(vehicle) end

-- which bar the cars get: the LED one (this addon's models/ and materials/), PERP's original if it's missing
if AudioEngine.LIGHTBAR_MODEL == AudioEngine.LIGHTBAR_LED_MODEL then
	MsgN("[Audio Engine] light bars: ", AudioEngine.LIGHTBAR_MODEL, " (lenses lit by its skins)")
else
	-- (not on disk = the addon isn't mounted; on disk but not valid = the game couldn't load the model)
	local reason = file.Exists(AudioEngine.LIGHTBAR_LED_MODEL, "GAME")
		and " is there but the game won't load it"
		or " isn't mounted: this addon's models/ folder is missing"
	MsgN("[Audio Engine] light bars: ", AudioEngine.LIGHTBAR_MODEL, " (", AudioEngine.LIGHTBAR_LED_MODEL, reason, ")")
end

-- a car's light mode (0 off, 1 CODE 2, 2 CODE 3) and, on the LED bar, its skin: the flashing itself
-- runs in the skin's materials (sh_police's AudioEngine.LightbarSkin)
function AudioEngine.SetLights(vehicle, mode)
	vehicle:SetNW2Int("audio_lights", mode)
	local lightbar = vehicle.audioLightbar
	if IsValid(lightbar) and lightbar ~= vehicle and string.lower(lightbar:GetModel() or "") == AudioEngine.LIGHTBAR_LED_MODEL then
		lightbar:SetSkin(AudioEngine.LightbarSkin(vehicle, mode))
	end
end

-- no argument: the next mode; 0 = off, 1 = CODE 2, 2 = CODE 3
concommand.Add("audio_engine_lights", function(player, _, args)
	if not IsValid(player) then return end
	local vehicle = player:GetVehicle()
	if not IsValid(vehicle) or vehicle:GetDriver() ~= player or not IsValid(vehicle.audioLightbar) then return end
	if (player.audioLightsAllowedAt or 0) > CurTime() then return end
	player.audioLightsAllowedAt = CurTime() + KEY_COOLDOWN
	local modeCount = #AudioEngine.LIGHT_MODES
	local mode = tonumber(args[1])
	if mode then
		mode = math.Clamp(math.floor(mode), 0, modeCount)
	else
		mode = (vehicle:GetNW2Int("audio_lights", 0) + 1) % (modeCount + 1)
	end
	AudioEngine.SetLights(vehicle, mode)
end, nil, "Emergency lights of the car you're driving: no argument = next mode, 0 = off, 1 = CODE 2, 2 = CODE 3")

-- Every player joining downloads the LED bar from this server (~3 MB: the model, its lens and flash
-- materials, the LED and housing textures): without it a player saw no bar at all (the server spawns
-- this model; a client that doesn't have it draws nothing), and those without PERP's workshop item
-- (2897742669) were missing the housing materials. resource.AddFile on a model also sends its .vvd /
-- .vtx / .phy; materials are added one by one (AddFile on a .vmt only adds its $basetexture).
-- Needs sv_allowdownload 1 (the default) or the files on the sv_downloadurl host.
if AudioEngine.LIGHTBAR_MODEL == AudioEngine.LIGHTBAR_LED_MODEL then
	resource.AddFile(AudioEngine.LIGHTBAR_LED_MODEL)
	local downloads = 0
	for _, folder in ipairs({ "materials/police_lightbar/", "materials/models/jarheads/props/police_lightbar/" }) do
		for _, fileName in ipairs(file.Find(folder .. "*", "GAME") or {}) do
			local extension = string.GetExtensionFromFilename(fileName)
			if extension == "vmt" or extension == "vtf" then
				resource.AddSingleFile(folder .. fileName)
				downloads = downloads + 1
			end
		end
	end
	MsgN("[Audio Engine] light bar: ", downloads, " material files + the model sent to joining players")
end
