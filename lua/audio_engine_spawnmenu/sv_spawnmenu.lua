--[[
	PERP Cars spawn menu, server: which tiers each car's scripts have and their top speeds (PERP's scripts may
	be mounted only here), spawning a car on a tier's script with a paint, and repainting a car.
	A tier is spawned through a server-only copy of the car's spawn entry on the tier script (sandbox's
	Spawn_Vehicle looks entries up on the server, so the clients' Vehicles tab never lists them).
]]

local AudioEngine = AUDIO_ENGINE
local SpawnMenu = AudioEngine.SpawnMenu

util.AddNetworkString(SpawnMenu.CARS_NET)
util.AddNetworkString(SpawnMenu.SPAWN_NET)
util.AddNetworkString(SpawnMenu.PAINT_NET)
util.AddNetworkString(SpawnMenu.REPAINT_NET)

local COOLDOWNS = {
	cars = 2,
	spawn = 0.5,
	paint = 0.2,
}
local PAINT_REACH = 300 -- inches from the eyes
local TIER_COUNT = #SpawnMenu.TIERS

local lastRequests = {}

local function onCooldown(requester, kind)
	local now = RealTime()
	lastRequests[requester] = lastRequests[requester] or {}
	local last = lastRequests[requester][kind] or -math.huge
	if last + COOLDOWNS[kind] > now then return true end
	lastRequests[requester][kind] = now

	return false
end

-- the tier's script if it's there (tier 1 = the base script itself)
local function tierScriptOf(script, tier)
	if tier == 1 then return script end
	local tierScript = SpawnMenu.TierScript(script, tier)
	if tierScript and file.Exists(tierScript, "GAME") then return tierScript end
end

local function topSpeedMph(script)
	local kmh = AudioEngine.ScriptTopSpeed and AudioEngine.ScriptTopSpeed(script)

	return kmh and kmh / SpawnMenu.KMH_PER_MPH or 0
end

net.Receive(SpawnMenu.CARS_NET, function(_, requester)
	if onCooldown(requester, "cars") then return end
	local scripts, seen = {}, {}
	for _, entry in pairs(list.Get("Vehicles")) do
		local script = entry.AudioPerpScript
		local listed = SpawnMenu.IsEngineEntry(entry) and not entry.AudioTierOf
		if listed and isstring(script) and not seen[script] then
			seen[script] = true
			scripts[#scripts + 1] = script
		end
	end
	net.Start(SpawnMenu.CARS_NET)
	net.WriteUInt(#scripts, 12)
	for _, script in ipairs(scripts) do
		net.WriteString(script)
		for tier = 1, TIER_COUNT do
			local tierScript = tierScriptOf(script, tier)
			net.WriteBool(tierScript ~= nil)
			if tierScript then net.WriteFloat(topSpeedMph(tierScript)) end
		end
	end
	net.Send(requester)
end)

-- the highest tier up to the wanted one that the car has
local function spawnTierOf(script, wantedTier)
	for tier = wantedTier, 2, -1 do
		if tierScriptOf(script, tier) then return tier end
	end

	return 1
end

local function tierEntryId(entryId, entry, tier)
	if tier == 1 then return entryId end
	local tierId = entryId .. "__" .. SpawnMenu.TIERS[tier].folder
	if list.GetEntry("Vehicles", tierId) then return tierId end
	local tierScript = tierScriptOf(entry.AudioPerpScript, tier)
	local tierEntry = table.Copy(entry)
	tierEntry.Name = string.format("%s (%s)", entry.Name, SpawnMenu.TIERS[tier].label)
	tierEntry.KeyValues = {vehiclescript = tierScript}
	tierEntry.AudioPerpScript = tierScript
	tierEntry.AudioTierOf = entryId
	list.Set("Vehicles", tierId, tierEntry)

	return tierId
end

-- the spawn entry a car came from: sandbox sets VehicleName (MakeVehicle), VehicleTable isn't there yet on spawn
local function spawnEntryOf(vehicle)
	if istable(vehicle.VehicleTable) then return vehicle.VehicleTable end
	if isstring(vehicle.VehicleName) then return list.GetEntry("Vehicles", vehicle.VehicleName) end
end

-- job vehicles keep their livery skin: a finish (skin 0-7) would paint over it
local function canPaint(vehicle, entry)
	entry = entry or spawnEntryOf(vehicle)
	if istable(entry) and SpawnMenu.IsJobEntry(entry) then return false end

	return SpawnMenu.IsPaintableModel(vehicle:GetModel())
end

-- the finish is the skin (PERP's paint types 0-7), the colour PERP's NWVector; the clients repaint on the message
local function applyPaint(vehicle, paint)
	local finishSkin = math.Clamp(paint.finish - 1, 0, vehicle:SkinCount() - 1)
	vehicle:SetSkin(finishSkin)
	vehicle:SetNWBool(SpawnMenu.PAINTED_NW, paint.custom)
	vehicle:SetNWVector(SpawnMenu.COLOR_NW, paint.custom and paint.color:ToVector() or vector_origin)
	net.Start(SpawnMenu.REPAINT_NET)
	net.WriteEntity(vehicle)
	net.Broadcast()
end

net.Receive(SpawnMenu.SPAWN_NET, function(_, requester)
	local entryId = net.ReadString()
	local wantedTier = net.ReadUInt(2) + 1
	local paint = SpawnMenu.ReadPaint()
	if onCooldown(requester, "spawn") then return end
	local entry = list.GetEntry("Vehicles", entryId)
	local valid = entry and SpawnMenu.IsEngineEntry(entry) and not entry.AudioTierOf and isstring(entry.AudioPerpScript)
	if not valid then return end
	local tier = spawnTierOf(entry.AudioPerpScript, math.min(wantedTier, TIER_COUNT))
	local spawnId = tierEntryId(entryId, entry, tier)
	if not Spawn_Vehicle then
		requester:ConCommand("gm_spawnvehicle " .. spawnId)

		return
	end
	local vehicle = Spawn_Vehicle(requester, spawnId)
	if IsValid(vehicle) and canPaint(vehicle, entry) then applyPaint(vehicle, paint) end
end)

-- the car the player sits in, else the one they look at; theirs (spawned or driven), or any for admins
local function paintTargetOf(requester)
	local vehicle = AudioEngine.RiddenCar(requester)
	if not IsValid(vehicle) then
		local trace = requester:GetEyeTrace()
		local reachable = trace.HitPos:DistToSqr(requester:EyePos()) <= PAINT_REACH * PAINT_REACH
		vehicle = reachable and trace.Entity or nil
	end
	if not IsValid(vehicle) or vehicle:GetClass() ~= "prop_vehicle_jeep" then return nil, "Sit in or look at a car." end
	local owned = vehicle:GetCreator() == requester or vehicle:GetDriver() == requester
	if not owned and not requester:IsAdmin() then return nil, "That car isn't yours." end
	if not canPaint(vehicle) then return nil, "This car can't be painted (job livery or not a TDM model)." end

	return vehicle
end

net.Receive(SpawnMenu.PAINT_NET, function(_, requester)
	local paint = SpawnMenu.ReadPaint()
	if onCooldown(requester, "paint") then return end
	local vehicle, problem = paintTargetOf(requester)
	if not vehicle then
		requester:ChatPrint("[PERP Cars] " .. problem)

		return
	end
	applyPaint(vehicle, paint)
end)

hook.Add("PlayerDisconnected", "audio_engine/spawnmenu/forget-requests", function(leaving)
	lastRequests[leaving] = nil
end)
