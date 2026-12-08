--[[
	Audio Engine - server side
	Switches the engine on/off as drivers get in and out, and networks the driver's
	throttle/brake/handbrake keys so every client can run the rpm model and sound.
]]

local AudioEngine = AUDIO_ENGINE

-- not archived: an old saved "0" (the default before) kept switching engines off; set it in server.cfg to change it
local keepRunningConVar = CreateConVar("audio_engine_keeprunning", "1", FCVAR_NONE,
	"1 = cars keep idling after the driver gets out (the driver switches them off); 0 = getting out switches the engine off")
local emotionStartConVar = CreateConVar("audio_engine_emotionstart", "1", FCVAR_ARCHIVE,
	"1 = rev flare on start-up (Rev Bench 'emotion start')")
local autoStartConVar = CreateConVar("audio_engine_autostart", "0", FCVAR_ARCHIVE + FCVAR_REPLICATED,
	"1 = the engine starts by itself when a driver gets in; 0 = the driver starts it (start key or audio_engine_toggle)")

local trackedVehicles = {}
AudioEngine.TrackedVehicles = trackedVehicles
-- the tracked cars someone drives, kept by the Think hook below: sv_handling's tick goes over these
-- only, not every car on the map with GetDriver each tick
local drivenVehicles = {}
AudioEngine.DrivenVehicles = drivenVehicles

local function isOurs(entity)
	return IsValid(entity) and entity:IsVehicle() and AudioEngine.GetCarConfig(entity) ~= nil
end

---------------------------------------------------------------------------
-- real performance: the profile's acceleration and top speed are applied to the car's
-- physics (Source vehicle params), starting from what its own vehicle script set up
---------------------------------------------------------------------------
local HU_PER_MPH = AudioEngine.HU_PER_MPH   -- GetVehicleParams speeds are inches/s (sv_handling.lua: AudioEngine.SetParams)

--[[
	The top speed the fitted gearing is made for (sh_presets.lua AudioEngine.FitGearEnds / FitFinal). PERP
	spawns a car on one of its tier scripts: base, upgrade_1/, upgrade_2/ (each its own top speed, so its
	own gearing), used/ (worn) or spiked/ (tyres shot). A used or spiked car keeps the gearing of the tier
	it came from, so it revs as that car would, only slower: used = the base script's top speed; spiked =
	the tier of the car it replaced (the same model removed where it spawned, just before: PERP respawning
	it on the spiked script), else the base script's.
]]
local GEARING_TIERS = { used = true, spiked = true }
local REPLACED_WITHIN, REPLACED_DISTANCE = 2, 200   -- s, inches

-- "upgrade_1", "used", ... (nil for a base script) and the base script next to it
function AudioEngine.ScriptTier(script)
	local directory, tier, fileName = string.match(script or "", "^(.+)/([^/]+)/([^/]+)$")
	if directory and (GEARING_TIERS[tier] or tier == "upgrade_1" or tier == "upgrade_2") then return tier, directory .. "/" .. fileName end
	return nil, script
end

-- a vehicle script's MaxSpeed in km/h: read from the file (mounted on the PERP server), else the
-- generated PERP physics (sv_perp_physics.lua, base scripts only)
local scriptTopSpeeds = {}
function AudioEngine.ScriptTopSpeed(script)
	if scriptTopSpeeds[script] ~= nil then return scriptTopSpeeds[script] or nil end
	local mph
	local scriptText = file.Read(script, "GAME")
	if scriptText then
		scriptText = string.lower(scriptText):gsub("//[^\n]*", "")
		mph = tonumber(string.match(scriptText, "[%s\"{]maxspeed[\"%s]+\"?([%d%.]+)"))
	end
	local perpPhysics = AudioEngine.PERP_PHYSICS and AudioEngine.PERP_PHYSICS[script]
	if not mph and perpPhysics and perpPhysics.engine then mph = tonumber(perpPhysics.engine.maxspeed) end
	local topSpeed = mph and mph > 0 and mph * 1.609344 or nil
	scriptTopSpeeds[script] = topSpeed or false
	return topSpeed
end

function AudioEngine.GearingTopSpeed(vehicle, ownTopSpeed)
	local tier, baseScript = AudioEngine.ScriptTier(vehicle.audioScript or (AudioEngine.VehicleScriptOf and AudioEngine.VehicleScriptOf(vehicle)))
	if not GEARING_TIERS[tier] then return ownTopSpeed end
	if tier == "spiked" and vehicle.audioReplacedGearing then return vehicle.audioReplacedGearing end
	return AudioEngine.ScriptTopSpeed(baseScript) or ownTopSpeed
end

-- cars just removed (model, where, their gearing's top speed), for a spiked car spawned in their place
local removedCars = {}
hook.Add("EntityRemoved", "audio_engine_gearing", function(entity)
	if not trackedVehicles[entity] or entity.audioSpiked then return end
	local gearTopSpeed = entity:GetNW2Float("audio_gear_vmax", 0)
	if gearTopSpeed <= 0 then return end
	local now = CurTime()
	for i = #removedCars, 1, -1 do if now - removedCars[i].time > REPLACED_WITHIN then table.remove(removedCars, i) end end
	removedCars[#removedCars + 1] = { model = string.lower(entity:GetModel() or ""), position = entity:GetPos(), gearTopSpeed = gearTopSpeed, time = now }
end)

local function findReplacedCar(vehicle)
	local model, position, now = string.lower(vehicle:GetModel() or ""), vehicle:GetPos(), CurTime()
	for i = #removedCars, 1, -1 do
		local removed = removedCars[i]
		if now - removed.time <= REPLACED_WITHIN and removed.model == model and removed.position:Distance(position) <= REPLACED_DISTANCE then
			table.remove(removedCars, i)
			return removed.gearTopSpeed
		end
	end
end

-- what the clients need of the car's physics (params as GetVehicleParams gives them)
function AudioEngine.RefreshCarStats(vehicle, params)
	-- the car's own top speed, for "fit gearing" and the menu; the gearing's (its tier's)
	if (params.engine.maxSpeed or 0) > 0 then
		local topSpeed = params.engine.maxSpeed / HU_PER_MPH * 1.609344
		vehicle:SetNW2Float("audio_vmax", topSpeed)
		vehicle:SetNW2Float("audio_gear_vmax", AudioEngine.GearingTopSpeed(vehicle, topSpeed))
	end
	-- its power to weight (W/kg), for audio_engine_accel_log's model (sh_presets.lua AudioEngine.GearAccel)
	local physics = vehicle:GetPhysicsObject()
	local mass = IsValid(physics) and physics:GetMass() or 0
	if (params.engine.horsepower or 0) > 0 and mass > 0 then
		vehicle:SetNW2Float("audio_pwr", params.engine.horsepower * 745.7 / mass)
	end
end

local function captureBase(vehicle)
	if vehicle.audioBase then return vehicle.audioBase end
	local succeeded, params = pcall(vehicle.GetVehicleParams, vehicle)
	if not succeeded or not istable(params) or not istable(params.engine) then return nil end
	vehicle.audioBase = table.Copy(params)
	AudioEngine.RefreshCarStats(vehicle, params)
	return vehicle.audioBase
end

function AudioEngine.ApplyPerformance(vehicle, profile)
	local base = captureBase(vehicle)
	if not base then return end
	local accelerationScale = profile and profile.accel or 1
	local topSpeedOverride = profile and profile.vmax or 0
	local adjusted = table.Copy(base)
	-- audioLimiterPower: the speed limiter's power trim (sv_cruise.lua)
	adjusted.engine.horsepower = base.engine.horsepower * accelerationScale * (vehicle.audioLimiterPower or 1)
	if topSpeedOverride > 0 then adjusted.engine.maxSpeed = topSpeedOverride / 1.609344 * HU_PER_MPH end
	AudioEngine.SetParams(vehicle, adjusted)
end

local function track(entity)
	if not isOurs(entity) then return end
	trackedVehicles[entity] = true
	-- PERP physics on the test script (sv_handling.lua), before the car's physics are captured
	-- as the base the tuning menu works from
	AudioEngine.PrepareHandling(entity)
	-- a spiked car PERP spawned in place of one it removed keeps that one's gearing
	if entity.audioReplacedGearing == nil then entity.audioReplacedGearing = entity.audioSpiked and findReplacedCar(entity) or false end
	captureBase(entity)
	-- after a lua refresh, a car that is already running stays drivable
	if entity.audioDrivable == nil then entity.audioDrivable = entity:GetNW2Bool("audio_on", false) end
	-- a new car spawns with the parking brake on (the user; it started released and rolled); after a
	-- lua refresh a car keeps what it had. Source spawns a jeep braked too
	if entity.audioParkBrake == nil then
		entity.audioParkBrake = true
		entity:SetNW2Bool("audio_parkbrake", true)
		if entity.SetHandbrake then entity:SetHandbrake(true) end
	end
	local profile = AudioEngine.DecodeProfile(entity:GetNW2String("audio_prof", ""))
	if profile then AudioEngine.ApplyPerformance(entity, profile) end
end

hook.Add("OnEntityCreated", "audio_engine", function(entity)
	-- (a timer for every entity the server makes, props and effects included, was for nothing;
	-- passenger pods are vehicles too, but not jeeps)
	if entity:GetClass() ~= "prop_vehicle_jeep" then return end
	timer.Simple(0, function() track(entity) end)
end)

--[[
	Ignition. With the engine off the car is silent and can't drive. Switching it on runs the
	start-up sequence (crank, catch, rev flare, settle to idle); the car only drives once that
	has finished. The server runs the same start-up model as the clients (sh_drivetrain.lua),
	so the car is released exactly when the sound reaches idle.
]]
local Drivetrain = AudioEngine.Drivetrain

-- whether Source may drive the car: engine on and the start-up sequence finished
local function setDrivable(vehicle, drivable)
	vehicle.audioDrivable = drivable
	if vehicle.EnableEngine then pcall(vehicle.EnableEngine, vehicle, drivable) end
	if vehicle.StartEngine then pcall(vehicle.StartEngine, vehicle, drivable) end
end

-- rev flare on start-up: only cars listed as high-powered (sh_carlist.lua CAR_EMOTION)
local function wantsEmotion(vehicle)
	local carConfig = AudioEngine.GetCarConfig(vehicle)
	return emotionStartConVar:GetBool() and carConfig ~= nil and carConfig.emotionStart == true
end

local function setEngine(vehicle, turnOn, instant)
	vehicle:SetNW2Bool("audio_on", turnOn)
	if turnOn then
		local emotion = wantsEmotion(vehicle)
		vehicle:SetNW2Float("audio_on_t", CurTime())
		vehicle:SetNW2Bool("audio_emo", emotion)
		if instant then
			vehicle.audioStart = nil
			setDrivable(vehicle, true)
		else
			local startState = Drivetrain.New()
			Drivetrain.Start(startState, emotion)
			vehicle.audioStart = startState
			setDrivable(vehicle, false)
		end
	else
		vehicle.audioStart = nil
		setDrivable(vehicle, false)
	end
end
AudioEngine.SetEngine = setEngine

function AudioEngine.ToggleEngine(vehicle)
	setEngine(vehicle, not vehicle:GetNW2Bool("audio_on", false))
end

--[[
	The parking brake (NW2 audio_parkbrake, the cluster's handbrake lamp while the engine is off).
	  * Getting out with the engine on: on if Space is held as you get out, else off.
	  * Engine off, in the car: Space switches it on / off (switching the engine off: on if Space is
	    held then). Getting out keeps it as it is.
	  * Off, the car is in neutral: it rolls (downhill, pushed). Engine running and driven, Space is
	    Source's own handbrake as ever.
	  * Getting in always sets it off (the user's rule).
	  * A new car spawns with it on (the user, 2026-12-08: it used to start released and roll away).
	Source brakes a car with nobody on the pedals (vphysics CVehicleController::Update): throttle 0,
	brake 0 and no handbrake becomes brake 0.1, ~0.2 g against the wheels' turning, its sign
	flipping at a standstill, so it holds a car on most slopes and against pushing (the user: the
	brake "gets applied" getting out). Released, the car gets a throttle too small to drive it
	(COAST_THROTTLE, ~10 N) the way it rolls, which skips that brake; against the roll it would lock
	the wheels (Source's "overcome gravity" hack, over 5 in/s). Getting out, Source also puts the
	handbrake on (ExitVehicle -> TurnOff -> ResetControls), after the hook: a released driverless car
	is set every tick for PARK_RELEASE_SECONDS after getting out and while its physics are awake
	(rolling, pushed); asleep the controls stay as they were last set.
	Skipping Source's brake left nothing slowing a released car (and the coast throttle kept nudging
	it along its roll): it rolled on and on, "as if weightless" (the user). So a released car nobody
	drives gets a rolling resistance, AudioEngine.PARK_ROLL_DECEL m/s2 against its speed along its
	nose (more than a real car's ~0.15 in neutral, under Source's ~2 with nobody on the pedals): a push
	or a gentle slope dies out in a few metres, a slope over ~3.5 deg still rolls it.
]]
local PARK_RELEASE_SECONDS = 1
local COAST_THROTTLE = 0.001
AudioEngine.PARK_ROLL_DECEL = 0.6
local INCHES_PER_METRE = 39.37

-- which way the car rolls, by Source's own sign (+ forward); 0 when it can't be read
local function rollingSign(vehicle)
	if not vehicle.GetOperatingParams then return 0 end
	local succeeded, params = pcall(vehicle.GetOperatingParams, vehicle)
	local speed = succeeded and istable(params) and tonumber(params.speed) or 0
	if speed < 0 then return -1 end
	return 1
end

local function parkBrakeOf(vehicle)
	return vehicle.audioParkBrake == true
end
AudioEngine.ParkBrakeOf = parkBrakeOf

local function setParkBrake(vehicle, on)
	vehicle.audioParkBrake = on
	if vehicle:GetNW2Bool("audio_parkbrake", false) ~= on then vehicle:SetNW2Bool("audio_parkbrake", on) end
end

-- the brake on Source's controls: on = handbrake, no throttle; off = released, coasting (see above)
local function applyParkBrake(vehicle, on)
	if vehicle.SetHandbrake then vehicle:SetHandbrake(on) end
	if not on and vehicle.ReleaseHandbrake then vehicle:ReleaseHandbrake() end
	if vehicle.SetThrottle then vehicle:SetThrottle(on and 0 or COAST_THROTTLE * rollingSign(vehicle)) end
end

-- a released car's rolling resistance: its speed along its nose taken down by PARK_ROLL_DECEL (never
-- past a standstill; sideways is the tyres' job)
local function rollingResistance(vehicle, physics, deltaTime)
	local velocity = physics:GetVelocity()
	local forward = vehicle:LocalToWorld(AudioEngine.CarGeometry(vehicle).forward) - vehicle:GetPos()
	local alongNose = velocity:Dot(forward)
	if alongNose == 0 then return end
	local change = math.min(math.abs(alongNose), AudioEngine.PARK_ROLL_DECEL * INCHES_PER_METRE * deltaTime)
	physics:AddVelocity(forward * (alongNose > 0 and -change or change))
end

-- a released car nobody drives (see above)
local function releaseDriverless(vehicle, deltaTime)
	local physics = vehicle:GetPhysicsObject()
	local awake = IsValid(physics) and not physics:IsAsleep()
	if not awake and CurTime() > (vehicle.audioParkReleaseUntil or 0) then return end
	applyParkBrake(vehicle, false)
	if IsValid(physics) and not awake then physics:Wake() end
	if awake then rollingResistance(vehicle, physics, deltaTime) end
end

local function updateParkBrake(vehicle, driver, deltaTime)
	if not IsValid(driver) then
		vehicle.audioParkSpace, vehicle.audioParkWasDrivable = nil, nil
		if not parkBrakeOf(vehicle) then releaseDriverless(vehicle, deltaTime) end
		return
	end
	local space = driver:KeyDown(IN_JUMP)
	local pressed = space and not vehicle.audioParkSpace
	vehicle.audioParkSpace = space
	if vehicle.audioDrivable then
		-- driving: Space is the handbrake, Source's own
		vehicle.audioParkWasDrivable = true
		if parkBrakeOf(vehicle) then setParkBrake(vehicle, false) end
		return
	end
	if vehicle.audioParkWasDrivable then
		-- the engine just went off (or is restarting): on if Space is held
		vehicle.audioParkWasDrivable = false
		setParkBrake(vehicle, space)
	elseif pressed then
		setParkBrake(vehicle, not parkBrakeOf(vehicle))
	end
	-- (every Think: Source doesn't run a disabled engine's controls, so nothing else sets them)
	applyParkBrake(vehicle, parkBrakeOf(vehicle))
end

-- what holds a car: the parking brake as this file has it, and what Source / PERP have
concommand.Add("audio_engine_parkbrake_info", function(requester)
	if IsValid(requester) and not requester:IsSuperAdmin() then return end
	local function say(text)
		if IsValid(requester) then requester:PrintMessage(HUD_PRINTCONSOLE, text) else print(text) end
	end
	local vehicle = IsValid(requester) and requester:GetVehicle()
	if IsValid(requester) and not (IsValid(vehicle) and trackedVehicles[vehicle]) then
		local entity = requester:GetEyeTrace().Entity
		vehicle = IsValid(entity) and trackedVehicles[entity] and entity or nil
	end
	if not IsValid(vehicle) then say("[Audio Engine] sit in or look at a car") return end
	local physics = vehicle:GetPhysicsObject()
	local succeeded, params = pcall(vehicle.GetOperatingParams, vehicle)
	local function call(name)
		if not vehicle[name] then return "n/a" end
		local ok, value = pcall(vehicle[name], vehicle)
		return ok and tostring(value) or "error"
	end
	say(string.format("[Audio Engine] parking brake of %s (sv_engine build: coast throttle)", tostring(vehicle)))
	say(string.format("  ours: %s  NW2 audio_parkbrake: %s  release window: %.2f s left",
		tostring(vehicle.audioParkBrake), tostring(vehicle:GetNW2Bool("audio_parkbrake", false)),
		math.max(0, (vehicle.audioParkReleaseUntil or 0) - CurTime())))
	say(string.format("  driver: %s  engine audio_on: %s  drivable: %s  IsEngineStarted: %s  IsEngineEnabled: %s",
		tostring(vehicle:GetDriver()), tostring(vehicle:GetNW2Bool("audio_on", false)), tostring(vehicle.audioDrivable),
		call("IsEngineStarted"), call("IsEngineEnabled")))
	say(string.format("  Source speed: %s in/s  gear: %s  physics asleep: %s  PERP IsHandBraking: %s  PERP IsTurnedOn: %s",
		succeeded and istable(params) and tostring(params.speed) or "?", succeeded and istable(params) and tostring(params.gear) or "?",
		IsValid(physics) and tostring(physics:IsAsleep()) or "?", call("IsHandBraking"), call("IsTurnedOn")))
end, nil, "Print the parking brake state of the car you sit in or look at (superadmin)")

hook.Add("PlayerEnteredVehicle", "audio_engine", function(player, vehicle)
	if not isOurs(vehicle) then return end
	trackedVehicles[vehicle] = true
	-- getting in, the parking brake is off (the user's rule): it's only on again once the driver
	-- switches it on with the engine off, or holds Space getting out with the engine on
	setParkBrake(vehicle, false)
	local running = vehicle:GetNW2Bool("audio_on", false)
	if running then
		-- still idling (audio_engine_keeprunning): drive off straight away, unless it's mid start-up
		setDrivable(vehicle, vehicle.audioStart == nil)
	elseif autoStartConVar:GetBool() then
		setEngine(vehicle, true)
	else
		setDrivable(vehicle, false)
	end
	-- Source starts the engine as you get in; switch it back off after that has happened
	timer.Simple(0, function()
		if IsValid(vehicle) then setDrivable(vehicle, vehicle.audioDrivable and true or false) end
	end)
end)

hook.Add("PlayerLeaveVehicle", "audio_engine", function(player, vehicle)
	if not trackedVehicles[vehicle] then return end
	-- the parking brake: engine on, Space held as you get out; engine off, as it was set
	if vehicle:GetNW2Bool("audio_on", false) then setParkBrake(vehicle, player:KeyDown(IN_JUMP)) end
	local braked = parkBrakeOf(vehicle)
	applyParkBrake(vehicle, braked)
	if not braked then
		local physics = vehicle:GetPhysicsObject()
		if IsValid(physics) then physics:Wake() end
		-- (Source resets the controls to braked after this hook: Think releases it again every
		-- tick for a while, the car's own Think run each time)
		vehicle.audioParkReleaseUntil = CurTime() + PARK_RELEASE_SECONDS
	end
	if not keepRunningConVar:GetBool() then setEngine(vehicle, false) end
end)

-- the start key (audio_engine_startkey, read by cl_engine.lua) sends this too;
-- bindable: `bind <key> audio_engine_toggle`
-- Nothing is heard until the server's answer is back, so a second press can come in right after
-- the first: for START_LOCK s it doesn't count, or it would switch the engine straight off again
local START_LOCK = 1.5
concommand.Add("audio_engine_toggle", function(player)
	if not IsValid(player) then return end
	local vehicle = player:GetVehicle()
	if not IsValid(vehicle) or not trackedVehicles[vehicle] or vehicle:GetDriver() ~= player then return end
	if (player.audioToggleAllowedAt or 0) > CurTime() then return end
	player.audioToggleAllowedAt = CurTime() + 0.4
	if vehicle:GetNW2Bool("audio_on", false) and CurTime() - vehicle:GetNW2Float("audio_on_t", 0) < START_LOCK then return end
	AudioEngine.ToggleEngine(vehicle)
end, nil, "Switch the engine of the car you're driving on or off")

hook.Add("Think", "audio_engine", function()
	for vehicle in pairs(trackedVehicles) do
		if not IsValid(vehicle) then
			trackedVehicles[vehicle], drivenVehicles[vehicle] = nil, nil
		else
			local driver = vehicle:GetDriver()
			drivenVehicles[vehicle] = IsValid(driver) or nil
			local inputBits = 0
			if IsValid(driver) then
				if driver:KeyDown(IN_FORWARD) then inputBits = inputBits + 1 end
				if driver:KeyDown(IN_BACK) then inputBits = inputBits + 2 end
				if driver:KeyDown(IN_JUMP) then inputBits = inputBits + 4 end
				if driver:KeyDown(IN_MOVELEFT) ~= driver:KeyDown(IN_MOVERIGHT) then inputBits = inputBits + 8 end   -- steering
			end
			if inputBits ~= vehicle.audioInputBits then
				vehicle.audioInputBits = inputBits
				vehicle:SetNW2Int("audio_in", inputBits)
			end
			-- start-up in progress: release the car once it has settled to idle
			local startState = vehicle.audioStart
			if startState then
				local config = AudioEngine.GetEngineConfig(vehicle)
				if config then
					Drivetrain.StartSequence(startState, config, FrameTime())
					if startState.phase == "run" then
						vehicle.audioStart = nil
						setDrivable(vehicle, vehicle:GetNW2Bool("audio_on", false))
					end
				end
			end
			-- keep Source from driving a car whose engine is off or still starting
			if IsValid(driver) and vehicle.IsEngineEnabled then
				local wantEnabled = vehicle.audioDrivable and true or false
				local succeeded, engineEnabled = pcall(vehicle.IsEngineEnabled, vehicle)
				if succeeded and engineEnabled ~= wantEnabled then setDrivable(vehicle, wantEnabled) end
			end
			updateParkBrake(vehicle, driver, FrameTime())
		end
	end
end)

-- lua refresh
for _, entity in ipairs(ents.GetAll()) do track(entity) end

---------------------------------------------------------------------------
-- the indicators (cl_hud's cluster lights): the driver's client sends them, NW2 audio_indicator
-- (0 off, 1 left, 2 right, 3 hazards) and audio_indicator_at (CurTime it went on: the flash's start)
-- let everyone in the car hear the tick in step
---------------------------------------------------------------------------
util.AddNetworkString("audio_engine_indicator")

net.Receive("audio_engine_indicator", function(_, player)
	local mode = net.ReadUInt(2)
	local vehicle = player:GetVehicle()
	if not IsValid(vehicle) or vehicle:GetClass() ~= "prop_vehicle_jeep" or vehicle:GetDriver() ~= player then return end
	-- (only changes are sent; dropping one would leave the passengers' tick out of step)
	if vehicle:GetNW2Int("audio_indicator", 0) == mode then return end
	local now = CurTime()
	vehicle:SetNW2Int("audio_indicator", mode)
	-- (half the sender's ping back: the flash then starts when it did on the driver's screen)
	vehicle:SetNW2Float("audio_indicator_at", now - player:Ping() / 2000)
end)


--[[
	Wings and vents (AudioEngine.GAUGE_PARTS cars): their parts hang off the vehicle_guage pose, which
	Source sets from speed / the script's top speed in the driver's move (the Murcielago's vents
	opened from half its top speed, the R8 Plus folded its wing away near the top). That pose can't
	be held from here: on a real server Source's write and ours both reached the clients and the
	parts stuttered. So the server only picks the position, in steps so it's sent a few times a
	second at most, and cl_engine sets the pose right before the car is drawn, like the tach needle.
	Brake wings (AudioEngine.BRAKE_WINGS: P1, SLR, Regera) are moved here too, through bone manipulation.
]]
local function glide(current, target, maxUp, maxDown)
	return current + math.Clamp(target - current, -maxDown, maxUp)
end

local function toVector(values) return values and Vector(values[1], values[2], values[3]) or nil end
local function toAngle(values) return values and Angle(values[1], values[2], values[3]) or nil end

-- bone manipulations scaled by frac, re-sent only when frac moved enough to see (they're networked)
local function manipulateBone(vehicle, manipulationKey, boneName, fraction, position, angles)
	local boneId = vehicle:LookupBone(boneName)
	if not boneId then return end
	vehicle.audioSentBoneManipulations = vehicle.audioSentBoneManipulations or {}
	local sentFraction = vehicle.audioSentBoneManipulations[manipulationKey]
	if sentFraction and math.abs(fraction - sentFraction) < 0.01 and (fraction > 0 or sentFraction == 0) then return end
	vehicle.audioSentBoneManipulations[manipulationKey] = fraction
	if position then vehicle:ManipulateBonePosition(boneId, toVector(position) * fraction) end
	if angles then vehicle:ManipulateBoneAngles(boneId, toAngle(angles) * fraction) end
end

local function updateBrakeWing(vehicle, brakeWingConfig, speedKmh, topSpeed, deltaTime, braking)
	local wingUp = AudioEngine.WingSpeedUp(vehicle, speedKmh, topSpeed)
	vehicle.audioBrakeHeldTime = braking and (vehicle.audioBrakeHeldTime or 0) + deltaTime or 0
	local previewing = (vehicle.audioFlapShow or 0) > CurTime()   -- (wingflap preview)
	local flapOn = vehicle.audioBrakeHeldTime >= AudioEngine.WING_BRAKE_HOLD or previewing
	if brakeWingConfig.tuck or brakeWingConfig.raise then
		-- the wing rises out of its tucked place by the speed rules only (braking doesn't raise it),
		-- and stays out until the flap has folded; the flap tilts only once the wing is all the way out.
		-- tuck: modelled raised, offset while stowed; raise: modelled stowed, offset while out
		local flapRaised = (vehicle.audioFlapRaise or 0) > 0
		local mainFraction = glide(vehicle.audioWingRaise or 0, (wingUp or previewing or flapRaised) and 1 or 0, deltaTime * AudioEngine.WING_MAIN_RATE, deltaTime * AudioEngine.WING_MAIN_RATE)
		vehicle.audioWingRaise = mainFraction
		for i, tuck in ipairs(brakeWingConfig.tuck or {}) do manipulateBone(vehicle, "tuck" .. i, tuck.bone, 1 - mainFraction, tuck.pos, tuck.ang) end
		for i, raise in ipairs(brakeWingConfig.raise or {}) do manipulateBone(vehicle, "raise" .. i, raise.bone, mainFraction, raise.pos, raise.ang) end
		flapOn = flapOn and mainFraction >= 1
	end
	local flapFraction = glide(vehicle.audioFlapRaise or 0, flapOn and 1 or 0, deltaTime * AudioEngine.WING_FLAP_RATE, deltaTime * AudioEngine.WING_FLAP_RATE * 0.5)
	vehicle.audioFlapRaise = flapFraction
	if brakeWingConfig.flapPose then
		vehicle:SetPoseParameter(brakeWingConfig.flapPose, flapFraction)
	elseif brakeWingConfig.flapBone then
		manipulateBone(vehicle, "flap", brakeWingConfig.flapBone, flapFraction, nil, brakeWingConfig.flapAng)
	end
end

local WING_STEP = 0.02

hook.Add("Tick", "audio_engine_wings", function()
	local deltaTime = engine.TickInterval()
	for vehicle in pairs(trackedVehicles) do
		if IsValid(vehicle) then
			-- (the model doesn't change: looked up once per car)
			local carConfig = vehicle.audioCarConfig
			if carConfig == nil then
				carConfig = AudioEngine.GetCarConfig(vehicle) or false
				vehicle.audioCarConfig = carConfig
			end
			local gaugeParts, brakeWingConfig = carConfig and carConfig.gaugeParts, carConfig and carConfig.brakeWing
			local physics = (gaugeParts or brakeWingConfig) and vehicle:GetPhysicsObject()
			-- parked (physics asleep, no driver) with its wings settled: nothing moves until it's woken
			local asleep = physics and IsValid(physics) and physics:IsAsleep() and not IsValid(vehicle:GetDriver())
			if (gaugeParts or brakeWingConfig) and not (asleep and vehicle.audioWingsSettled) then
				local speedKmh = IsValid(physics) and physics:GetVelocity():Length() * 0.09144 or 0   -- in/s -> km/h
				local topSpeed = AudioEngine.CarTopSpeed(vehicle, carConfig)
				if gaugeParts then
					-- (set only when it moved: the NW2 setter compares too, but that's a call into the engine every tick)
					local pose = math.Round(AudioEngine.WingPose(vehicle, gaugeParts, speedKmh, topSpeed) / WING_STEP) * WING_STEP
					if pose ~= vehicle.audioWingSent then
						vehicle.audioWingSent = pose
						vehicle:SetNW2Float("audio_wing", pose)
					end
				end
				if brakeWingConfig then
					-- braking = S held while rolling forwards: the speed along the nose (from the wheel
					-- attachments, AudioEngine.CarGeometry), so S held reversing never counts
					local driver = vehicle:GetDriver()
					local noseDirection = vehicle:LocalToWorld(AudioEngine.CarGeometry(vehicle).forward) - vehicle:GetPos()
					local forwardKmh = IsValid(physics) and physics:GetVelocity():Dot(noseDirection) * 0.09144 or 0
					local braking = IsValid(driver) and driver:KeyDown(IN_BACK) and not driver:KeyDown(IN_FORWARD)
						and forwardKmh > AudioEngine.WING_BRAKE_MPH * 1.609344
					updateBrakeWing(vehicle, brakeWingConfig, speedKmh, topSpeed, deltaTime, braking)
				end
				vehicle.audioWingsSettled = asleep and (vehicle.audioFlapRaise or 0) == 0 and (vehicle.audioWingRaise or 0) == 0
					and (vehicle.audioFlapShow or 0) <= CurTime()
			end
		end
	end
end)

--[[
	Tuning wings in game (superadmin, or the host in single player), on the car you sit in or look at:
	  audio_engine_wingflap      shows the brake flap for 10 s
	  audio_engine_bonedump      the car's bone manipulations (e.g. from the sandbox bone editor),
	                             printed and written to data/audio_engine_bones.txt
	To place a tucked wing: park the car, move the bones with the bone editor, run bonedump and put
	the values into AudioEngine.BRAKE_WINGS (tuck = { bone, pos, ang }).
]]
local function tuneTarget(player)
	if IsValid(player) and not player:IsSuperAdmin() and not (game.SinglePlayer() or player:IsListenServerHost()) then return end
	if not IsValid(player) then return end
	local vehicle = player:GetVehicle()
	if not (IsValid(vehicle) and AudioEngine.GetCarConfig(vehicle)) then vehicle = player:GetEyeTrace().Entity end
	return IsValid(vehicle) and vehicle or nil
end

concommand.Add("audio_engine_wingflap", function(player)
	local vehicle = tuneTarget(player)
	local carConfig = vehicle and AudioEngine.GetCarConfig(vehicle)
	if not (carConfig and carConfig.brakeWing) then
		if IsValid(player) then player:PrintMessage(HUD_PRINTTALK, "[Audio Engine] sit in or look at a brake-wing car (P1, SLR, Regera)") end
		return
	end
	vehicle.audioFlapShow = CurTime() + 10
	vehicle.audioWingsSettled = false   -- (a parked car's wings are otherwise left alone)
end)

concommand.Add("audio_engine_bonedump", function(player)
	local vehicle = tuneTarget(player)
	if not vehicle then return end
	local carConfig = AudioEngine.GetCarConfig(vehicle)
	local lines = { string.format("%s  %s", carConfig and carConfig.name or vehicle:GetClass(), vehicle:GetModel()) }
	for boneId = 0, vehicle:GetBoneCount() - 1 do
		local positionOffset, angleOffset = vehicle:GetManipulateBonePosition(boneId), vehicle:GetManipulateBoneAngles(boneId)
		if not positionOffset:IsZero() or not angleOffset:IsZero() then
			lines[#lines + 1] = string.format('{ bone = "%s", pos = { %g, %g, %g }, ang = { %g, %g, %g } },', vehicle:GetBoneName(boneId),
				math.Round(positionOffset.x, 2), math.Round(positionOffset.y, 2), math.Round(positionOffset.z, 2),
				math.Round(angleOffset.p, 2), math.Round(angleOffset.y, 2), math.Round(angleOffset.r, 2))
		end
	end
	if #lines == 1 then lines[2] = "(no bone manipulations)" end
	file.Write("audio_engine_bones.txt", table.concat(lines, "\n") .. "\n")
	for _, line in ipairs(lines) do player:PrintMessage(HUD_PRINTCONSOLE, line .. "\n") end
	player:PrintMessage(HUD_PRINTTALK, "[Audio Engine] bones written to data/audio_engine_bones.txt")
end)
