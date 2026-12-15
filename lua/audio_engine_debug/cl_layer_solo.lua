--[[
	Audio Engine debug module - layer solo (client). Not part of the final addon (see sh_debug.lua).

	audio_engine_solo <layer>: every car plays only that layer of its looping sounds, the others silent, to
	pick out which one sounds wrong; "" (default) = all of them. Layers: engine (the rpm bands' on / off
	loops), limiter, road, wind, turbo, blower (supercharger), evhum. One-shots (start, stop, pops, BOV) and
	the siren / horn modules are untouched. cl_engine's setGroup asks AudioEngine.LayerGain(groupKey).
	Not archived: every session starts with all layers.
]]

local AudioEngine = AUDIO_ENGINE

local LAYERS = {
	engine = true,
	limiter = true,
	road = true,
	wind = true,
	turbo = true,
	blower = true,
	evhum = true,
}
local NAMED_GROUPS = {
	lim = "limiter",
	road = "road",
	wind = "wind",
	turbo = "turbo",
	evhum = "evhum",
}
local SUPERCHARGER_PREFIX = "sc"

local soloConVar = CreateClientConVar("audio_engine_solo", "", false, false,
	"Debug: play only this layer of every car (engine, limiter, road, wind, turbo, blower, evhum); empty = all")

local function layerOf(groupKey)
	if isnumber(groupKey) then return "engine" end
	if NAMED_GROUPS[groupKey] then return NAMED_GROUPS[groupKey] end
	if string.StartsWith(groupKey, SUPERCHARGER_PREFIX) then return "blower" end

	return groupKey
end

local function install(layer)
	if layer == "" then
		AudioEngine.LayerGain = nil

		return
	end
	if not LAYERS[layer] then
		print("[Audio Engine] audio_engine_solo: unknown layer \"" .. layer
			.. "\" (engine, limiter, road, wind, turbo, blower, evhum, or empty for all)")
		AudioEngine.LayerGain = nil

		return
	end
	print("[Audio Engine] only the " .. layer .. " layer plays (audio_engine_solo \"\" = all)")
	AudioEngine.LayerGain = function(groupKey)
		return layerOf(groupKey) == layer and 1 or 0
	end
end

install(string.lower(string.Trim(soloConVar:GetString())))
cvars.AddChangeCallback("audio_engine_solo", function(_, _, value)
	install(string.lower(string.Trim(value)))
end, "audio_engine/debug/layer-solo")
