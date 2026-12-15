--[[
	PERP Cars spawn menu: what the server and the clients share. The tiers are PERP's tier scripts next to a
	car's base script (upgrade_1/, upgrade_2/), the finishes PERP's paint types (GM.CarPaintTypes: the
	finish is the model's skin 0-7) and the colour PERP's NWVector "color", so on a server running PERP's
	own VehicleMaterials the paint follows PERP's code.
]]

local AudioEngine = AUDIO_ENGINE
local SpawnMenu = AudioEngine.SpawnMenu or {}
AudioEngine.SpawnMenu = SpawnMenu

SpawnMenu.CARS_NET = "audio_engine/spawnmenu/top-speeds"
SpawnMenu.SPAWN_NET = "audio_engine/spawnmenu/spawn"
SpawnMenu.PAINT_NET = "audio_engine/spawnmenu/paint"
SpawnMenu.REPAINT_NET = "audio_engine/spawnmenu/repaint"

SpawnMenu.COLOR_NW = "color"
SpawnMenu.PAINTED_NW = "audio_painted"

SpawnMenu.KMH_PER_MPH = 1.609344

SpawnMenu.TIERS = {
	{label = "Base", short = "BASE"},
	{label = "Upgrade 1", short = "U1", folder = "upgrade_1"},
	{label = "Upgrade 2", short = "U2", folder = "upgrade_2"},
}

SpawnMenu.FINISHES = {
	"Standard",
	"Polish",
	"Matte",
	"Flake gloss",
	"Pearlescent",
	"Smooth metallic",
	"Candy metallic",
	"Chromed",
}

local ENTRY_CATEGORY_TAG = "(Audio Engine)"
local JOB_CATEGORY_TAG = "job vehicles"
local PAINTABLE_MODEL_TAGS = {"tdmcars", "crsk"}

function SpawnMenu.IsEngineEntry(entry)
	return isstring(entry.Category) and string.find(entry.Category, ENTRY_CATEGORY_TAG, 1, true) ~= nil
end

-- job vehicles keep their livery (a skin of its own): no paint
function SpawnMenu.IsJobEntry(entry)
	return isstring(entry.Category) and string.find(entry.Category, JOB_CATEGORY_TAG, 1, true) ~= nil
end

-- PERP paints only these models (VehicleMaterials' OnEntityCreated): their paint is the material named *skin<n>
function SpawnMenu.IsPaintableModel(model)
	local lowerModel = string.lower(model or "")
	for _, tag in ipairs(PAINTABLE_MODEL_TAGS) do
		if string.find(lowerModel, tag, 1, true) then return true end
	end

	return false
end

-- scripts/vehicles/tdmcars/x.txt -> scripts/vehicles/tdmcars/upgrade_1/x.txt
function SpawnMenu.TierScript(script, tier)
	local folder = SpawnMenu.TIERS[tier] and SpawnMenu.TIERS[tier].folder
	if not folder then return script end
	local directory, fileName = string.match(script, "^(.+)/([^/]+)$")
	if not directory then return nil end

	return directory .. "/" .. folder .. "/" .. fileName
end

function SpawnMenu.WritePaint(paint)
	net.WriteBool(paint.custom)
	net.WriteUInt(paint.color.r, 8)
	net.WriteUInt(paint.color.g, 8)
	net.WriteUInt(paint.color.b, 8)
	net.WriteUInt(paint.finish - 1, 3)
end

function SpawnMenu.ReadPaint()
	local custom = net.ReadBool()
	local color = Color(net.ReadUInt(8), net.ReadUInt(8), net.ReadUInt(8))
	local finish = net.ReadUInt(3) + 1

	return {custom = custom, color = color, finish = finish}
end
