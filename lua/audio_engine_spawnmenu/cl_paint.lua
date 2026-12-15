--[[
	PERP Cars spawn menu, client: a car's paint, done the way PERPHeads' VehicleMaterials does it (PERP's gamemode,
	read from its client Lua; the method, not its code). Only the paint material is recoloured, never the whole
	car: the model's material named *skin (or *skin<n> on skin n) is copied into a material of its own with the
	colour in $color / $color2 and the phong / envmap tints PERP derives from it ($phongfix, $envfix, $envbase in
	the TDM VMTs), then put on that sub-material slot. Off when PERP's own VehicleMaterials is loaded: it reads
	the same NWVector "color" itself.
]]

local AudioEngine = AUDIO_ENGINE
local SpawnMenu = AudioEngine.SpawnMenu

local MATERIAL_PREFIX = "audio_engine_paint_"
local LAST_FINISH_SKIN = 7
local SMOOTH_METALLIC_SKIN = 5
local SMOOTH_METALLIC_PHONG = 0.01
local RETRY_DELAYS = {0, 0.5, 1.5} -- s: networked vars and sub-materials can arrive after the entity
local VECTOR_NUMBER_PATTERN = "[-%d%.eE]+"

local freeMaterials = {}
local materialCount = 0

local function resetMaterial(material)
	for key in pairs(material:GetKeyValues()) do material:SetUndefined(key) end
	material:Recompute()
end

local function readVector(source, key)
	local components = {}
	for number in string.gmatch(source:GetString(key) or "", VECTOR_NUMBER_PATTERN) do
		components[#components + 1] = tonumber(number) or 0
	end

	return Vector(components[1] or 0, components[2] or 0, components[3] or 0)
end

-- Material:GetVector clamps to 0..1, so vectors are read from their string
local function copyKeyValues(source, target)
	for key, value in pairs(source:GetKeyValues()) do
		local valueType = type(value)
		if valueType == "string" then
			target:SetString(key, value)
		elseif valueType == "ITexture" then
			target:SetTexture(key, value)
		elseif valueType == "Vector" then
			target:SetVector(key, readVector(source, key))
		elseif valueType == "number" then
			target:SetInt(key, value)
			target:SetFloat(key, value)
		elseif valueType == "VMatrix" then
			target:SetMatrix(key, value)
		end
	end
end

local function takeMaterial()
	local material = table.remove(freeMaterials)
	if material then
		resetMaterial(material)

		return material
	end
	materialCount = materialCount + 1

	return CreateMaterial(MATERIAL_PREFIX .. materialCount, "VertexLitGeneric", {})
end

local function paintMaterialOf(vehicle)
	local skin = vehicle:GetSkin() or 0
	local suffix = skin > 0 and "skin" .. skin or "skin"
	for index, name in ipairs(vehicle:GetMaterials() or {}) do
		if string.EndsWith(string.lower(name), suffix) then return Material(name), index - 1 end
	end
end

local function addToVector(vector, amount)
	return Vector(vector) + Vector(amount, amount, amount)
end

local function tint(material, original, skin, color)
	if skin <= LAST_FINISH_SKIN then
		local phongTint, envMapTint
		if skin == SMOOTH_METALLIC_SKIN then
			phongTint = addToVector(color, SMOOTH_METALLIC_PHONG)
			envMapTint = color
		else
			local phongFix = original:GetFloat("$phongfix")
			phongTint = color + addToVector(color * (phongFix or 1), phongFix or 0)
			local envMapScaled = color * (original:GetFloat("$envfix") or 0)
			envMapTint = addToVector(envMapScaled, original:GetFloat("$envbase") or 0)
		end
		material:SetVector("$phongtint", phongTint)
		material:SetVector("$envmaptint", envMapTint)
	end
	material:SetVector("$color", color)
	material:SetVector("$color2", color)
	material:Recompute()
end

local function removePaint(vehicle)
	if vehicle.audioPaintIndex then vehicle:SetSubMaterial(vehicle.audioPaintIndex, "") end
	if vehicle.audioPaintMaterial then freeMaterials[#freeMaterials + 1] = vehicle.audioPaintMaterial end
	vehicle.audioPaintIndex = nil
	vehicle.audioPaintMaterial = nil
end

local function applyPaint(vehicle)
	if VehicleMaterials or not IsValid(vehicle) then return end
	if not vehicle:GetNWBool(SpawnMenu.PAINTED_NW, false) then
		removePaint(vehicle)

		return
	end
	local original, index = paintMaterialOf(vehicle)
	if not original then
		removePaint(vehicle)

		return
	end
	if vehicle.audioPaintIndex and vehicle.audioPaintIndex ~= index then
		vehicle:SetSubMaterial(vehicle.audioPaintIndex, "")
	end
	local material = vehicle.audioPaintMaterial or takeMaterial()
	resetMaterial(material)
	copyKeyValues(original, material)
	tint(material, original, vehicle:GetSkin() or 0, vehicle:GetNWVector(SpawnMenu.COLOR_NW))
	vehicle:SetSubMaterial(index, "!" .. material:GetName())
	vehicle.audioPaintMaterial = material
	vehicle.audioPaintIndex = index
end

local function applyPaintSoon(vehicle)
	for _, delay in ipairs(RETRY_DELAYS) do
		timer.Simple(delay, function()
			if IsValid(vehicle) then applyPaint(vehicle) end
		end)
	end
end

local function isPaintableCar(entity)
	return entity:GetClass() == "prop_vehicle_jeep" and SpawnMenu.IsPaintableModel(entity:GetModel())
end

net.Receive(SpawnMenu.REPAINT_NET, function()
	local vehicle = net.ReadEntity()
	if IsValid(vehicle) then applyPaintSoon(vehicle) end
end)

hook.Add("OnEntityCreated", "audio_engine/spawnmenu/paint-new-cars", function(entity)
	timer.Simple(0, function()
		if IsValid(entity) and isPaintableCar(entity) then applyPaintSoon(entity) end
	end)
end)

hook.Add("NotifyShouldTransmit", "audio_engine/spawnmenu/paint-returning-cars", function(entity, shouldTransmit)
	if shouldTransmit and isPaintableCar(entity) then applyPaintSoon(entity) end
end)

hook.Add("EntityRemoved", "audio_engine/spawnmenu/free-paint", function(entity, fullUpdate)
	if fullUpdate or not entity.audioPaintMaterial then return end
	freeMaterials[#freeMaterials + 1] = entity.audioPaintMaterial
	entity.audioPaintMaterial = nil
end)
