--[[
	Audio Engine debug module (shared)

	Tuning tools on top of the core addon, for testing on a dev server. Loaded by
	autorun/audio_engine_init.lua whenever this folder is there; to ship the addon without them,
	delete lua/audio_engine_debug/. On by default (audio_engine_debug 1; 0 switches them off), and
	only superadmins (or the host of a listen / single-player game) may use them.

	What it changes live goes through the core's own data paths, so a result can be pasted back:
	  gearing         NW2 audio_dbg_gear on the car  -> sh_carlist.lua AudioEngine.CAR_GEARING (AudioEngine.ApplyGearing)
	  rev response    NW2 audio_dbg_rev on the car, or Global2 audio_dbg_rev for every car
	                                                 -> AudioEngine.CAR_REV / sh_drivetrain.lua Drivetrain.REV
	  handling script the car's params (server)      -> the vehicle script txt (copied out)
	  handling model  audio_engine_drivemodel and AudioEngine.HANDLING values (sh_handling.lua), on the server
	                  and, through Global2 audio_dbg_handling, every client (the debug menu shows them)
]]

local AudioEngine = AUDIO_ENGINE
local EngineDebug = AudioEngine.Debug or {}
AudioEngine.Debug = EngineDebug

EngineDebug.debugConVar = CreateConVar("audio_engine_debug", "1", FCVAR_ARCHIVE + FCVAR_REPLICATED,
	"1 = the Audio Engine debug tools (audio_engine_debug_menu, !enginedebug) for superadmins (default); 0 = off")

-- the debug module's convars in audio_engine_settings
hook.Add("audio_engine/settings", "audio_engine_debug", function(groups)
	groups[#groups + 1] = { title = "Debug module", player = { "audio_engine_debug_overlay", "audio_engine_backfire_overlay" }, server = { "audio_engine_debug" } }
end)

function EngineDebug.Enabled() return EngineDebug.debugConVar:GetBool() end

function EngineDebug.Allowed(requester)
	if not EngineDebug.Enabled() or not IsValid(requester) then return false end
	return requester:IsSuperAdmin() or game.SinglePlayer() or (requester.IsListenServerHost and requester:IsListenServerHost())
end

---------------------------------------------------------------------------
-- server convars the debug menu shows as controls (the client asks the server to set them)
---------------------------------------------------------------------------
EngineDebug.SERVER_CVARS = {
	{ "audio_engine_drivemodel", "bool", "Handling model (rotation follows the steering, grip limit, handbrake drifts)" },
	{ "audio_engine_cruise", "bool", "Speed limiter (middle mouse)" },
	{ "audio_engine_autostart", "bool", "Engine starts by itself on entering" },
	{ "audio_engine_keeprunning", "bool", "Engine keeps idling after getting out" },
	{ "audio_engine_emotionstart", "bool", "Rev flare on start-up (CAR_EMOTION cars)" },
	{ "audio_engine_mutestock", "bool", "Mute the TDM engine recordings" },
	{ "audio_engine_muteskid", "bool", "Mute the TDM brake screech" },
	{ "audio_engine_mutetyrescrape", "bool", "Mute the sliding tyre scrape" },
	{ "audio_engine_tuneaccess", "int", "Who may use the engine editor (0 driver, 1 admins, 2 superadmins)", 0, 2 },
	{ "audio_engine_tunecooldown", "float", "Seconds between engine editor changes", 0, 30 },
}
EngineDebug.SERVER_CVAR_SET = {}
for _, cvarEntry in ipairs(EngineDebug.SERVER_CVARS) do EngineDebug.SERVER_CVAR_SET[cvarEntry[1]] = cvarEntry end

-- the convars that are the addon's handling changes: all 0 = PERP's own handling
EngineDebug.HANDLING_CVARS = { "audio_engine_drivemodel" }

--[[
	Server tables tuned live: { table in E, key, min, max, decimals, label }. They reset to the
	file's values on a map change / restart: copy the changed lines out with the menu's button.
]]
EngineDebug.TUNABLES = {
	{ "HANDLING", "grip", 0.5, 2.5, 2, "Tyre grip (g): the tightest turn, and how slides stop" },
	{ "HANDLING", "downforce", 0, 2, 2, "Downforce: extra grip at speed (x grip, cars without their own)" },
	{ "HANDLING", "downforceSpeed", 10, 100, 0, "Downforce: all of it from (m/s)" },
	{ "HANDLING", "cornerGrip", 0, 2, 2, "Corner grip: extra grip on the turn at town speeds (x grip)" },
	{ "HANDLING", "cornerGripFrom", 0, 40, 0, "Corner grip: all of it up to (m/s)" },
	{ "HANDLING", "cornerGripTo", 5, 80, 0, "Corner grip: none from (m/s)" },
	{ "HANDLING", "sideHold", 1, 2, 2, "Sideways hold over the turn (x grip)" },
	{ "HANDLING", "blockedYaw", 5, 60, 0, "Obstructed: turned this much (deg/s) under what was set" },
	{ "HANDLING", "blockedTime", 0, 1, 2, "Obstructed: gentle follow for (s)" },
	{ "HANDLING", "turnFloor", 0, 120, 0, "Turn floor: full lock at least (deg/s at the floor speed, every car)" },
	{ "HANDLING", "turnFloorSpeed", 10, 80, 0, "Turn floor: at (m/s)" },
	{ "HANDLING", "turnFloorPower", 0, 1.5, 2, "Turn floor: eases off as (speed ratio)^this" },
	{ "HANDLING", "yawFollow", 1, 20, 1, "How firmly the rotation follows the steering (per s)" },
	{ "HANDLING", "steerRate", 1, 15, 1, "Steering: towards the key (per s)" },
	{ "HANDLING", "steerReturn", 1, 15, 1, "Steering: back to the centre (per s)" },
	{ "HANDLING", "lockSlow", 10, 50, 0, "Lock at parking speeds (deg)" },
	{ "HANDLING", "lockFast", 1, 20, 1, "Lock at speed (deg)" },
	{ "HANDLING", "lockFadeSpeed", 5, 60, 0, "Lock reaches the fast one at (m/s)" },
	{ "HANDLING", "handbrakeGrip", 0, 1, 2, "Handbrake: grip x" },
	{ "HANDLING", "handbrakeYaw", 1, 3, 2, "Handbrake: rotation x" },
	{ "HANDLING", "driftGrip", 0, 1, 2, "Drift: grip x" },
	{ "HANDLING", "driftHold", 2, 30, 0, "Drift lasts while sideways more than (deg)" },
	{ "HANDLING", "spinAngle", 30, 120, 0, "A drift past this is a spin, caught (deg)" },
	{ "HANDLING", "impactHold", 0, 2, 2, "After a crash: model off for (s)" },
	{ "HANDLING", "impactEase", 0, 2, 2, "After a crash: easing back over (s)" },
	{ "HANDLING", "carContactShare", 0, 1, 2, "Touching a car: model x" },
	{ "HANDLING", "carContactHold", 0, 1, 2, "Touching a car: held for (s) after the contact" },
	{ "HANDLING", "carContactEase", 0, 2, 2, "Touching a car: easing back over (s)" },
	{ "HANDLING", "separateSkin", 0, 20, 1, "Overlapping cars: box overlap left alone (inches)" },
	{ "HANDLING", "separateRate", 0, 30, 1, "Overlapping cars: push per inch of overlap (per s)" },
	{ "HANDLING", "separateMax", 0, 10, 1, "Overlapping cars: push at most (m/s)" },
	{ "HANDLING", "antiRoll", 0, 5, 2, "Body lean: anti-roll bar at least x the spring (0 = script's; cars spawned after)" },
}

-- AudioEngine.HANDLING values tuned live, as text for Global2 audio_dbg_handling ("key=value,key=value")
function EngineDebug.EncodeHandling(fileValues)
	local parts = {}
	for _, tunable in ipairs(EngineDebug.TUNABLES) do
		local key = tunable[2]
		if tunable[1] == "HANDLING" and AudioEngine.HANDLING[key] ~= fileValues[key] then
			parts[#parts + 1] = key .. "=" .. tostring(AudioEngine.HANDLING[key])
		end
	end
	return table.concat(parts, ",")
end

---------------------------------------------------------------------------
-- gearing by shift speeds (sh_presets.lua AudioEngine.ApplyGearing), as text for the network
-- "topRpm;mph,rpm,down;mph,rpm,down;...;,,down"
---------------------------------------------------------------------------
local function clampNumber(value, low, high, decimals)
	value = tonumber(value)
	if not value then return nil end
	value = math.Clamp(value, low, high)
	local rounding = 10 ^ (decimals or 0)
	return math.floor(value * rounding + 0.5) / rounding
end

function EngineDebug.SanitizeGearing(spec)
	if type(spec) ~= "table" then return nil end
	local gearCount = math.min(8, #spec)
	if gearCount < 1 then return nil end
	local clean = { topRpm = clampNumber(spec.topRpm, 500, 20000, 0) }
	for i = 1, gearCount do
		local gearSpec = type(spec[i]) == "table" and spec[i] or {}
		local downMph = clampNumber(gearSpec.down, 0, 300, 1)
		clean[i] = {
			mph = i < gearCount and (clampNumber(gearSpec.mph, 1, 300, 1) or 10) or nil,
			rpm = i < gearCount and (clampNumber(gearSpec.rpm, 500, 20000, 0) or 5000) or nil,
			down = (i > 1 and downMph and downMph > 0) and downMph or nil,
		}
	end
	return clean
end

function EngineDebug.EncodeGearing(spec)
	spec = EngineDebug.SanitizeGearing(spec)
	if not spec then return "" end
	local parts = { spec.topRpm and tostring(spec.topRpm) or "" }
	for i, gearSpec in ipairs(spec) do
		parts[i + 1] = (gearSpec.mph and tostring(gearSpec.mph) or "") .. "," .. (gearSpec.rpm and tostring(gearSpec.rpm) or "") .. "," .. (gearSpec.down and tostring(gearSpec.down) or "")
	end
	return table.concat(parts, ";")
end

function EngineDebug.DecodeGearing(text)
	if type(text) ~= "string" or text == "" or #text > 400 then return nil end
	local parts = string.Explode(";", text)
	local spec = { topRpm = tonumber(parts[1]) }
	for i = 2, #parts do
		local fields = string.Explode(",", parts[i])
		spec[i - 1] = { mph = tonumber(fields[1]), rpm = tonumber(fields[2]), down = tonumber(fields[3]) }
	end
	return EngineDebug.SanitizeGearing(spec)
end

-- the gearing a resolved config drives with, as shift speeds (what the editor starts from)
function EngineDebug.GearingFromConfig(config)
	local Drivetrain = AudioEngine.Drivetrain
	local shiftPoints = config.shift and Drivetrain.ShiftPoints(config.shift) or Drivetrain.SHIFT
	local rpmPerSpeed = 60 / (2 * math.pi * config.wheelRadius)
	local shiftPlan = config.shiftPlan
	local gearCount = #config.gears
	local spec = {}
	for i = 1, gearCount do
		local ratio = config.gears[i] * config.final
		local gearSpec = {}
		if i < gearCount then
			gearSpec.rpm = math.floor((shiftPlan and shiftPlan.up[i] or config.redline * shiftPoints.upRpm) + 0.5)
			gearSpec.mph = math.floor(gearSpec.rpm / (rpmPerSpeed * ratio) / 0.44704 * 10 + 0.5) / 10
		end
		if shiftPlan and shiftPlan.down[i] then gearSpec.down = math.floor(shiftPlan.down[i] / 0.44704 * 10 + 0.5) / 10 end
		spec[i] = gearSpec
	end
	spec.topRpm = math.floor((config.gearTopSpeed or config.topSpeed) / 3.6 * rpmPerSpeed * config.gears[gearCount] * config.final + 0.5)
	return spec
end

-- as an entry for sh_carlist.lua AudioEngine.CAR_GEARING
function EngineDebug.GearingLua(name, spec)
	local parts = {}
	for i, gearSpec in ipairs(spec) do
		local fields = {}
		if gearSpec.mph then fields[#fields + 1] = "mph = " .. gearSpec.mph end
		if gearSpec.rpm then fields[#fields + 1] = "rpm = " .. gearSpec.rpm end
		if gearSpec.down then fields[#fields + 1] = "down = " .. gearSpec.down end
		parts[i] = "{ " .. table.concat(fields, ", ") .. " }"
	end
	return string.format('["%s"] = { topRpm = %d, %s },', name, spec.topRpm or 0, table.concat(parts, ", "))
end

---------------------------------------------------------------------------
-- rev response: "rise,fall"
---------------------------------------------------------------------------
EngineDebug.REV_RANGE = { 100, 1500 }
function EngineDebug.DecodeRev(text)
	if type(text) ~= "string" or text == "" then return nil end
	local rise, fall = text:match("^([%d%.]+),([%d%.]+)$")
	rise, fall = tonumber(rise), tonumber(fall)
	if not (rise and fall) then return nil end
	local low, high = EngineDebug.REV_RANGE[1], EngineDebug.REV_RANGE[2]
	return math.Clamp(math.floor(rise + 0.5), low, high), math.Clamp(math.floor(fall + 0.5), low, high)
end
function EngineDebug.EncodeRev(rise, fall) return string.format("%d,%d", rise, fall) end

---------------------------------------------------------------------------
-- the live overrides, on top of the core's config (every client and the server)
---------------------------------------------------------------------------
local Drivetrain = AudioEngine.Drivetrain
EngineDebug.REV_DEFAULT = EngineDebug.REV_DEFAULT or { rise = Drivetrain.REV.rise, fall = Drivetrain.REV.fall }
local lastGlobalRev

-- the global rev response (Global2 audio_dbg_rev) onto Drivetrain.REV, back to the file's values when cleared
local function followGlobalRev()
	local globalRev = GetGlobal2String("audio_dbg_rev", "")
	if globalRev == lastGlobalRev then return end
	lastGlobalRev = globalRev
	local rise, fall = EngineDebug.DecodeRev(globalRev)
	Drivetrain.REV.rise, Drivetrain.REV.fall = rise or EngineDebug.REV_DEFAULT.rise, fall or EngineDebug.REV_DEFAULT.fall
end

-- the handling model's values tuned live (Global2 audio_dbg_handling) onto AudioEngine.HANDLING,
-- on the clients too: the debug menu shows the server's values
-- (the file's values: sh_handling.lua's own, renewed on every load of it. This was a copy taken when
-- the debug module first loaded, kept over refreshes: each refresh put every value back to it, and a
-- changed default (the turn floor) never reached a running server)
EngineDebug.HANDLING_DEFAULT = AudioEngine.HANDLING_DEFAULTS or {}
local lastGlobalHandling, lastDefaults
function EngineDebug.FollowGlobalHandling()
	local globalHandling = GetGlobal2String("audio_dbg_handling", "")
	local defaults = AudioEngine.HANDLING_DEFAULTS or EngineDebug.HANDLING_DEFAULT
	-- (again after sh_handling.lua reloaded: it set the file's values, the tuned ones go back on)
	if globalHandling == lastGlobalHandling and defaults == lastDefaults then return end
	lastGlobalHandling, lastDefaults = globalHandling, defaults
	EngineDebug.HANDLING_DEFAULT = defaults
	if not AudioEngine.HANDLING then return end
	for key, value in pairs(EngineDebug.HANDLING_DEFAULT) do AudioEngine.HANDLING[key] = value end
	for key, value in string.gmatch(globalHandling, "([%w_]+)=([^,]+)") do
		if EngineDebug.HANDLING_DEFAULT[key] ~= nil and tonumber(value) then AudioEngine.HANDLING[key] = tonumber(value) end
	end
end

local overrideCache = setmetatable({}, { __mode = "k" })

function EngineDebug.Install()
	if not AudioEngine.GetEngineConfig or AudioEngine.GetEngineConfig == EngineDebug.wrapper then return end
	local base = AudioEngine.GetEngineConfig
	EngineDebug.baseGetEngineConfig = base
	-- cl_engine and sv_engine call AudioEngine.GetEngineConfig every frame: the overrides ride on it
	EngineDebug.wrapper = function(ent)
		local config = base(ent)
		if not config then return config end
		followGlobalRev()
		EngineDebug.FollowGlobalHandling()
		local gearingString, revString = ent:GetNW2String("audio_dbg_gear", ""), ent:GetNW2String("audio_dbg_rev", "")
		if gearingString == "" and revString == "" then return config end
		local cached = overrideCache[ent]
		if cached and cached.baseConfig == config and cached.gearingString == gearingString and cached.revString == revString then return cached.config end
		local overridden = {}
		for key, value in pairs(config) do overridden[key] = value end
		local spec = EngineDebug.DecodeGearing(gearingString)
		if spec then AudioEngine.ApplyGearing(overridden, spec) end
		local rise, f = EngineDebug.DecodeRev(revString)
		if rise then overridden.revRise, overridden.revFall = rise, f end
		overrideCache[ent] = { baseConfig = config, gearingString = gearingString, revString = revString, config = overridden }
		return overridden
	end
	AudioEngine.GetEngineConfig = EngineDebug.wrapper
end

-- the core's own config (without the debug overrides)
function EngineDebug.BaseConfig(ent)
	return (EngineDebug.baseGetEngineConfig or AudioEngine.GetEngineConfig)(ent)
end

EngineDebug.Install()
