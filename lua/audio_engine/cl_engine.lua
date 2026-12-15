--[[
	Audio Engine - per-car engine sound (client)

	Each client runs the rpm/gear model for every registered car near it (from the car's speed and
	the driver's keys, which the server networks) and plays the baked loops:
	  * two neighbouring rpm bands at a time, pitched to the exact rpm and cross-faded
	  * on/off throttle layers of a band cross-faded by throttle (they share firing phase)
	  * a rev-limiter loop, start-up / shut-down one-shots and overrun pops
]]

local AudioEngine = AUDIO_ENGINE
local Drivetrain = AudioEngine.Drivetrain
local Bank = AudioEngine.Bank

local volumeConVar = CreateClientConVar("audio_engine_volume", "1", true, false, "Engine sound volume (0-2)", 0, 2)
-- the key that switches the engine on and off, e.g. i, k, f1, or none
local startKeyConVar = CreateClientConVar("audio_engine_startkey", "r", true, false, "Key that starts/stops the engine of the car you drive (a key name such as r, k or f1; none = off)")
local roadNoiseConVar = CreateClientConVar("audio_engine_roadnoise", "1", true, false, "Tyre roar volume (0-2)", 0, 2)
local windNoiseConVar = CreateClientConVar("audio_engine_windnoise", "1", true, false, "Wind noise volume (0-2)", 0, 2)
local dopplerConVar = CreateClientConVar("audio_engine_doppler", "1", true, false, "Doppler pitch shift of passing cars (0 = off, 1 = default, real, 4 = four times real)", 0, 4)
-- the default was 1 and clients saved it, so a new default alone wouldn't reach them: moved over
-- once, leaving any other value someone picked
-- The scale moved: it was 0.25 = real (1 = four times real), now 1 = real. Every client that ran
-- the old scale has the audio_engine_doppler_moved cookie (from the move before that): its saved
-- value is turned into the new scale once (x4); new clients start on the default
if cookie.GetNumber("audio_engine_doppler_real1", 0) == 0 then
	cookie.Set("audio_engine_doppler_real1", "1")
	if cookie.GetNumber("audio_engine_doppler_moved", 0) == 1 then
		RunConsoleCommand("audio_engine_doppler", tostring(math.min(dopplerConVar:GetFloat() * 4, 4)))
	end
end
local passbyConVar = CreateClientConVar("audio_engine_passby", "1", true, false, "How much other cars swell in loudness as they pass close by (0 = off, 1 = default)", 0, 2)
local tunnelConVar = CreateClientConVar("audio_engine_tunnel", "1", true, false,
	"Source DSP preset for cars in a tunnel (0 = no tunnel effect, 1 = default, the map's own, 6 = medium tunnel, 7 = large tunnel)", 0, 133)
local maxCarsConVar = CreateClientConVar("audio_engine_maxcars", "16", true, false,
	"How many cars you hear at once, the nearest ones (0 = all): the game mixes only so many sounds", 0, 64)
local rangeConVar = CreateClientConVar("audio_engine_range", "250", true, false,
	"Metres past which a car's engine goes quiet and stops playing (for an ordinary car; louder ones carry further; 0 = no limit)", 0, 2000)

-- puts every player setting of the engine (sh_config.lua AudioEngine.PLAYER_SETTINGS) back to its default,
-- printing what each one was. The siren and horn have their own reset commands.
concommand.Add("audio_engine_reset_settings", function()
	local PLAYER_SETTINGS = AudioEngine.PLAYER_SETTINGS
	local changed = 0
	for _, name in ipairs(PLAYER_SETTINGS) do
		local conVar = GetConVar(name)
		if conVar and conVar:GetString() ~= conVar:GetDefault() then
			print(string.format("  %s: %s -> %s", name, conVar:GetString(), conVar:GetDefault()))
			conVar:Revert()
			changed = changed + 1
		end
	end
	print(string.format("Audio engine: %d setting(s) reset to default, %d already were", changed, #PLAYER_SETTINGS - changed))
end, nil, "Put every engine sound / HUD / driving setting back to its default, printing the old values")

-- the settings, read once a frame for every car (the Think hook below)
local settings = { volume = 1, roadNoise = 1, windNoise = 1, doppler = 1, passby = 1, tunnel = 1, range = 250, maxCars = 16 }
local function readSettings()
	settings.volume, settings.roadNoise, settings.windNoise = volumeConVar:GetFloat(), roadNoiseConVar:GetFloat(), windNoiseConVar:GetFloat()
	settings.doppler, settings.passby = dopplerConVar:GetFloat(), passbyConVar:GetFloat()
	settings.tunnel, settings.range = tunnelConVar:GetInt(), rangeConVar:GetFloat()
	settings.maxCars = maxCarsConVar:GetInt()
end
readSettings()

local cars = {}
AudioEngine.ClientCars = cars

-- the listener (whoever's ears the sound reaches): position and velocity, once per frame (updateListener)
local listener = { position = Vector(0, 0, 0), velocity = Vector(0, 0, 0), valid = false, tunnelWeight = 0 }

local min, max, abs, log, sin, cos, pi, floor = math.min, math.max, math.abs, math.log, math.sin, math.cos, math.pi, math.floor
local bitAnd = bit.band

local function approach(value, target, maxStep)
	if value < target then return min(target, value + maxStep) end
	return max(target, value - maxStep)
end

---------------------------------------------------------------------------
-- sound patches
---------------------------------------------------------------------------
local function getPatch(car, name)
	local patch = car.patches[name]
	if not patch then
		patch = CreateSound(car.entity, name)
		car.patches[name] = patch
	end
	return patch
end

-- every sound starts here: the sound level and DSP go on before it plays (see updateRoom)
local function startPatch(car, name, volume, pitch)
	local patch = getPatch(car, name)
	patch:SetSoundLevel(car.currentSoundLevel or car.config.soundLevel or 85)
	patch:SetDSP(car.dspPreset)
	patch:PlayEx(volume, pitch)
	-- (PlayEx sets both: what's sent from here on only needs to differ from these)
	car.sentVolumes[name], car.sentPitches[name] = volume, floor(pitch)
end

--[[
	A playing loop's volume and pitch, sent only when they change: most loops sit still from one
	frame to the next (idling, cruising), and each call goes into the engine's sound system. The
	game only uses whole-number pitch, so a pitch is new when its whole number is; a volume when it
	moved over VOLUME_CHANGE_SHARE of itself (+ VOLUME_CHANGE_FLOOR: ~0.1 dB, far under a step anyone hears).
	car.changeFadeTime: the time the change glides over, for cars updated less than every frame (parked).
]]
local VOLUME_CHANGE_SHARE, VOLUME_CHANGE_FLOOR = 0.01, 0.0005
local function sendPatch(car, name, patch, volume, pitch)
	local sent = car.sentVolumes[name]
	if not sent or abs(volume - sent) > VOLUME_CHANGE_FLOOR + VOLUME_CHANGE_SHARE * sent then
		patch:ChangeVolume(volume, car.changeFadeTime)
		car.sentVolumes[name] = volume
	end
	local whole = floor(pitch)
	if whole ~= car.sentPitches[name] then
		patch:ChangePitch(pitch, car.changeFadeTime)
		car.sentPitches[name] = whole
	end
end

local function stopAll(car)
	for _, patch in pairs(car.patches) do patch:Stop() end
	car.patches = {}
	car.activeGroups = {}
	car.silentTime = {}
	car.currentVolumes = {}
	car.groupRoomGeneration = {}
	car.sentVolumes, car.sentPitches = {}, {}
	if car.oneShot then car.oneShot.patch:Stop(); car.oneShot = nil end
end

-- name lists and volume lists for setGroup, made once and reused: building them anew for every
-- band of every car each frame came to tens of thousands of tables a second for the GC
local singleNameLists = {}
local function singleNameList(name)
	local list = singleNameLists[name]
	if not list then
		list = { name }
		singleNameLists[name] = list
	end
	return list
end

local function namePairOf(layer)
	local pair = layer.namePair
	if not pair then
		pair = { layer.on, layer.off }
		layer.namePair = pair
	end
	return pair
end

local function volumeList(car, groupKey, first, second)
	local list = car.volumeLists[groupKey]
	if not list then
		list = {}
		car.volumeLists[groupKey] = list
	end
	list[1], list[2] = first, second
	return list
end

--[[
	Play/update a group of loops that must start together (on/off layers of one band).
	Volume only changes once a frame, and a big jump in one go is an audible click (zipper
	noise), so every loop glides to its target: smoothed, and never more than VOLUME_SLEW per
	second. Loops start from silence and fade out before they stop.
]]
local VOLUME_SLEW = 4
-- the supercharger whine plays at SC_GAIN (-3 dB) and fades from SC_FADE_FROM to SC_FADE_TO of
-- the car's top speed, down to SC_FAST_GAIN (-8 dB): by km/h slow cars never reached the fade
local SC_GAIN = 0.7
local SC_FADE_FROM, SC_FADE_TO, SC_FAST_GAIN = 0.4, 0.8, 0.4
--[[
	The band cross-fade (engine bands and the supercharger's) runs over the middle BAND_CROSSFADE_WIDTH
	of the (log) gap between two bands; either side of it one band plays alone. Across the whole gap
	two bands (four loops with their on/off pairs) always played. No loop is pitched further than
	before: alone, a band goes at most to the gap's middle, where both played before. 1 = the old
	whole-gap fade. (Fewer sounds for the game to mix: see the sound budget at rankCars.)
]]
local BAND_CROSSFADE_WIDTH = 0.4
-- a position 0..1 across a band gap -> the upper band's share of the cross-fade, 0..1
local function bandCrossfadeShare(position)
	return math.Clamp((position - 0.5) / BAND_CROSSFADE_WIDTH + 0.5, 0, 1)
end
-- the whine's baked loops (env bank sc_<variant>_<band>): the rpm each band was rendered at, and
-- each variant's level (as the old synth baked them)
local SUPERCHARGER_BANDS = { 375, 750, 1500, 3000, 6000 }
local SUPERCHARGER_LEVELS = { sport = 1, regular = 0.6, heavy = 0.45 }
-- setGroup keys of the whine's bands, and each env bank's { on, off } sound names per variant
local SUPERCHARGER_GROUP_KEYS = {}
for bandIndex = 1, #SUPERCHARGER_BANDS do SUPERCHARGER_GROUP_KEYS[bandIndex] = "sc" .. bandIndex end
local superchargerNameCache = setmetatable({}, { __mode = "k" })
local function superchargerBandNames(env, variant)
	local byVariant = superchargerNameCache[env]
	if not byVariant then
		byVariant = {}
		superchargerNameCache[env] = byVariant
	end
	local names = byVariant[variant]
	if names == nil then
		names = {}
		for bandIndex = 1, #SUPERCHARGER_BANDS do
			local onName = env["sc_" .. variant .. "_" .. bandIndex]
			local offName = env["sc_" .. variant .. "_" .. bandIndex .. "_off"]
			if not (onName and offName) then
				names = false
				break
			end
			names[bandIndex] = { onName, offName }
		end
		byVariant[variant] = names
	end
	return names or nil
end
-- electric motors play at this fraction of their banks: a real EV is quieter than an engine,
-- though its whine sits where the ear is keenest (1-8 kHz)
AudioEngine.EV_VOLUME = 0.1   -- (0.5 and 0.2 were too loud, 0.05 too quiet)
-- and their warning sound at walking pace, what you hear from an EV idling (set apart from the whine)
AudioEngine.EV_HUM_VOLUME = 0.2
-- standing still, heard only close by (meters from the car's body): full up to EV_HUM_FULL_DISTANCE,
-- silent from EV_HUM_SILENT_DISTANCE (about three player heights); moving (2 m/s and up) it carries
-- like the motor's own sound. Sitting in the car it plays as it is
AudioEngine.EV_HUM_FULL_DISTANCE = 3
AudioEngine.EV_HUM_SILENT_DISTANCE = 5
-- moving, the warning sound plays this much louder than standing (the user: louder driving slow;
-- standing it stays as it was, idling it had been too loud)
AudioEngine.EV_HUM_MOVING_GAIN = 2
-- full up to EV_HUM_FULL_MPH, gone by EV_HUM_GONE_MPH (the user: up to 30 mph; was 20 -> 30 km/h)
AudioEngine.EV_HUM_FULL_MPH = 30
AudioEngine.EV_HUM_GONE_MPH = 35
local function glide(current, target, deltaTime)
	local nextValue = current + (target - current) * min(1, deltaTime * 18)
	local maxStep = VOLUME_SLEW * deltaTime
	if nextValue > current + maxStep then nextValue = current + maxStep elseif nextValue < current - maxStep then nextValue = current - maxStep end
	return nextValue
end

--[[
	A group that isn't playing starts only once it would be heard (GROUP_START_VOLUME, about -40 dB).
	Starting at any trace of volume, a car sweeping its revs opened every band it passed, and each
	stayed open while it faded: ~22 loops a car for a moment, and 40 cars setting off together
	asked the game for ~900 sounds at once, more than it mixes (sirens and the game's own sounds
	went missing). A group already playing still fades all the way out as before.
]]
local GROUP_START_VOLUME = 0.01
-- ...and stops once it has been under GROUP_STOP_VOLUME (~-48 dB) for GROUP_STOP_HOLD: the gap to the
-- start level keeps a band at the edge of the cross-fade from flickering on and off (it held 0.3 s
-- under 0.002 before, so a fast rev sweep kept six or seven bands open as they faded)
local GROUP_STOP_VOLUME, GROUP_STOP_HOLD = 0.004, 0.1

--[[
	stopsound kills every channel, but a CSoundPatch still says it plays (IsPlaying is its own flag,
	cleared only by Stop()), so the revive never saw it. A volume change on a sound whose channel is
	gone starts it again (Source's S_StartSound: a change it can't apply to a playing channel falls
	through to starting the sound). Loops whose volume moves came back by themselves; steady ones
	(idling, a siren from inside) stayed silent. So once a second (car.reviveCheckDue) every playing
	loop gets a volume change, alternating between its level and KEEPALIVE_SHARE under it (~0.02 dB)
]]
local KEEPALIVE_SHARE = 0.002

local function setGroup(car, groupKey, names, targetVolumes, pitch, deltaTime)
	-- the debug module's layer solo (audio_engine_solo) scales a group's volumes; nil when it isn't loaded
	local layerGain = AudioEngine.LayerGain and AudioEngine.LayerGain(groupKey) or 1
	if layerGain ~= 1 then
		for i = 1, #targetVolumes do targetVolumes[i] = targetVolumes[i] * layerGain end
	end
	local total = 0
	for i = 1, #targetVolumes do total = total + targetVolumes[i] end
	local currentVolumes = car.currentVolumes[groupKey]
	if total > 0.0005 and (car.activeGroups[groupKey] or total >= GROUP_START_VOLUME) then
		car.silentTime[groupKey] = 0
		if not car.activeGroups[groupKey] then
			currentVolumes = {}
			for i = 1, #names do
				currentVolumes[i] = glide(0, targetVolumes[i], deltaTime)
				startPatch(car, names[i], max(currentVolumes[i], 0.001), pitch)
			end
			car.currentVolumes[groupKey] = currentVolumes
			car.activeGroups[groupKey] = true
			car.groupRoomGeneration[groupKey] = car.roomGeneration
		else
			-- restarted when the room changed, or if the game dropped the loop (out of channels
			-- with many cars around): nothing else would start it again, the car just went silent
			local roomChanged = car.groupRoomGeneration[groupKey] ~= car.roomGeneration
			car.groupRoomGeneration[groupKey] = car.roomGeneration
			for i = 1, #names do
				currentVolumes[i] = glide(currentVolumes[i], targetVolumes[i], deltaTime)
				local patch = getPatch(car, names[i])
				if roomChanged or (car.reviveCheckDue and not patch:IsPlaying()) then
					patch:Stop()
					startPatch(car, names[i], max(currentVolumes[i], 0.001), pitch)
				elseif car.reviveCheckDue then
					-- (stopsound: see KEEPALIVE_SHARE)
					local volume = max(currentVolumes[i], 0.001) * (car.keepAliveLow and 1 - KEEPALIVE_SHARE or 1)
					patch:ChangeVolume(volume, 0)
					car.sentVolumes[names[i]] = volume
					-- (the pitch as every frame: the nudge is under sendPatch's volume step)
					sendPatch(car, names[i], patch, volume, pitch)
				else
					sendPatch(car, names[i], patch, max(currentVolumes[i], 0.001), pitch)
				end
			end
		end
	elseif car.activeGroups[groupKey] then
		car.silentTime[groupKey] = (car.silentTime[groupKey] or 0) + deltaTime
		local loudest = 0
		for i = 1, #names do
			currentVolumes[i] = glide(currentVolumes[i], 0, deltaTime)
			loudest = max(loudest, currentVolumes[i])
			sendPatch(car, names[i], getPatch(car, names[i]), max(currentVolumes[i], 0.001), pitch)
		end
		if loudest < GROUP_STOP_VOLUME and car.silentTime[groupKey] > GROUP_STOP_HOLD then
			for i = 1, #names do
				local patch = car.patches[names[i]]
				if patch then patch:Stop() end
			end
			car.activeGroups[groupKey] = false
		end
	end
end

local function playOneShot(car, kind, name, volume, pitch, fadeAt, duration)
	if car.oneShot then car.oneShot.patch:FadeOut(0.1) end
	local patch = CreateSound(car.entity, name)
	patch:SetSoundLevel(car.currentSoundLevel or car.config.soundLevel or 85)
	patch:SetDSP(car.dspPreset)
	patch:PlayEx(volume, pitch)
	car.oneShot = { kind = kind, patch = patch, startTime = RealTime(), fadeAt = fadeAt or 0, duration = duration }
end

-- an electric car's dash chime once it is ready to drive (Drivetrain.EV_START_SECONDS after the
-- key; it played at the key while the car was ready at once), for whoever sits in it only:
-- a client-side sound on the local player, 2D (sound level 0), so nobody outside hears it
AudioEngine.EV_CHIME_VOLUME = 0.3
-- and its power-up (contactors clunking, the motor energising into the warning hum: env bank
-- evpowerup), at the car, for anyone near: a quiet sound level, so it carries only a few meters
-- (the user: 0.03 was a bit quiet; the swell eases back 6 dB at its end, so it still meets the
-- standing warning hum it turns into, ~4 dB over it)
AudioEngine.EV_POWERUP_VOLUME = 0.06
AudioEngine.EV_POWERUP_SOUNDLEVEL = 65
local function playPowerUp(car, volume)
	local sharedBank = Bank.env
	if not (sharedBank and sharedBank.ready and sharedBank.evpowerup) then return end
	if car.powerUpPatch then car.powerUpPatch:Stop() end
	local patch = CreateSound(car.entity, sharedBank.evpowerup)
	patch:SetSoundLevel(AudioEngine.EV_POWERUP_SOUNDLEVEL)
	patch:SetDSP(car.dspPreset)
	patch:PlayEx(min(1, volume * AudioEngine.EV_POWERUP_VOLUME), 100)
	car.powerUpPatch = patch
end
local function playIgnitionChime(car)
	local sharedBank = Bank.env
	local player = LocalPlayer()
	if not (sharedBank and sharedBank.ready and sharedBank.evchime and IsValid(player)) then return end
	if car.chimePatch then car.chimePatch:Stop() end
	local patch = CreateSound(player, sharedBank.evchime)
	patch:SetSoundLevel(0)
	patch:PlayEx(min(1, settings.volume * AudioEngine.EV_CHIME_VOLUME), 100)
	car.chimePatch = patch
end

local POP_HEADROOM = 1.5                -- see playPop
local POP_GAIN = 1.0                    -- pops' playback level (x masterVolume, loop gain, popVol; popgen.py's POP_PLAYBACK)
local ANTILAG_DIP, ANTILAG_DIP_HOLD, ANTILAG_DIP_RELEASE = 0.6, 0.08, 0.17   -- the engine's dip under the upshift anti-lag (-8 dB)
local ANTILAG_PITCH = { 96, 104 }      -- its pitch spread, percent (the user: only slight)

--[[
	Backfires (2026-12-09, after the user's brief BACKFIRE_AUDIO.md, with six recorded pops of one real
	car shared by every engine: Bank.GetBackfire, dev/popgen/backfire.py). Unburnt fuel lighting in the
	exhaust: on a lift high in the revs, on an upshift (the ignition cut) and now and then on a long
	overrun; never cruising or idling. Every value is here, live-tunable (lua_run_cl AUDIO_ENGINE.BACKFIRE.x = y).
	  Chance: t = where the revs are between the trigger's floor (x redline) and redline, chance =
	    t^curve x aggression, aggression = the car's stock pop frequency (sh_carlist CAR_POPS, 0.1..0.6;
	    unlisted cars never pop) x `aggression`. A lift = the pedal from over liftFrom to under liftTo
	    within liftWindow s.
	  Bursts: a trigger starts a burst of pops (lift: 1-4, mostly 1-2, at most 1 + 5 x aggression; upshift and
	    overrun crackle 1; was 1-6 weighted 2-4 at 90-230 ms, "like claps or popcorn popping", the user) `gap` s apart at random (the recording's: 218, 134, 125, 141,
	    192 ms; fixed gaps sound synthetic), each `decayDb` quieter than the one before; back on the
	    throttle or the revs under crackleFloor end it; then nothing for `cooldown` s.
	  Each pop: the six files from a shuffle bag (never the same twice running), pitch +-pitchSpread %
	    (+ up to rpmPitch % with the revs), level +-levelSpreadDb. No start offset (Source can't).
	  Where: at the exhaust (the model's `exhaust` / `exhaust2` attachments, alternating; else the rear of
	    the body), as a world sound (EmitSound at that point: the car's own sounds play at its origin),
	    at the car's sound level + soundLevelBoost (they carry), in the car's tunnel DSP. Source has no
	    per-sound filter: from midFrom m the mid file (2.2 kHz low-pass), from farFrom m the far one (1.2 kHz),
	    and inside the car (first person) the cabin one (1.4 kHz) cabinDb down. No Doppler (`doppler` 0).
	  Mix: on top of the engine, never instead; the engine's loops duck duckDb for duckTime s under each.
	    The level is per engine (bank.backfireGain: perceived 6.5 dB under its on loop at 60% redline; the
	    old pops sat 2 dB over: "a bit too loud") x `gain`, in the pops' headroom (POP_HEADROOM). No cap on overlapping pops (the
	    user, 2026-11-26): the gaps keep it to 2. Only cars in the sound budget pop at all.
	  Hook `audio_engine/backfire` (vehicle, intensity 0..1, position) on each pop, the frame it plays;
	    a brief orange light at the exhaust within flashRange m (flash = false: off).
	  Testing: the debug module's audio_engine_backfire_test / audio_engine_backfire_overlay.
]]
AudioEngine.BACKFIRE = {
	aggression = 2,
	curve = 1.5,
	liftFrom = 0.6, liftTo = 0.2, liftWindow = 0.15, liftFloor = 0.55,
	upshiftChance = 0.8, upshiftFloor = 0.6, upshiftPedal = 0.8,
	crackleRate = 0.5, crackleFloor = 0.45, cracklePedal = 0.05,   -- crackle: pops a second at redline x aggression
	-- held on the limiter (pedal over limiterPedal, revs over limiterFloor x redline, the limiter cutting): limiterRate
	-- bursts a second x aggression, at random, the cooldown between (2026-12-15, the user: an ignition-cut limiter bangs)
	limiterRate = 1.5, limiterFloor = 0.95, limiterPedal = 0.8,
	liftWeights = { 3, 3, 1.5, 0.5 }, upshiftWeights = { 1 }, crackleWeights = { 1 }, limiterWeights = { 3, 1.5, 0.5 },
	firstDelay = { 0.02, 0.06 }, gap = { 0.13, 0.28 }, decayDb = { 1, 2 }, cooldown = { 0.4, 0.8 },
	pitchSpread = 4, rpmPitch = 5, levelSpreadDb = 2,
	gain = 1, cabinDb = -6, midFrom = 35, farFrom = 80, soundLevelBoost = 3, doppler = 0,
	duckDb = 1.5, duckTime = 0.08,
	flash = false, flashRange = 60,   -- flash: the orange DynamicLight on each pop (off: "just keep the muzzle", the user)
	-- flames out of every exhaust tip at once (drawn riding on the car, within flashRange): muzzleLength x
	-- muzzleWidth in, x muzzleScale x the pop's level, gone in muzzleLife s; each tip misses one pop in
	-- muzzleMiss (one always fires)
	muzzle = true, muzzleScale = 1, muzzleMiss = 0.12, muzzleLength = 22, muzzleWidth = 8.5, muzzleLife = 0.07,   -- (length / width were 18 / 7: "slightly bigger", the user)
}

local function randomBetween(range) return range[1] + (range[2] - range[1]) * math.random() end
local function weightedCount(weights, cap)
	local total = 0
	for count = 1, min(cap, #weights) do total = total + weights[count] end
	local pick = math.random() * total
	for count = 1, min(cap, #weights) do
		pick = pick - weights[count]
		if pick <= 0 then return count end
	end
	return 1
end

-- the model's exhaust attachments (ids), looked up once per model; false = none (the body's rear instead)
local exhaustAttachments = {}
local EXHAUST_FALLBACK_HEIGHT = 14       -- in over the body's floor
-- every exhaust tip of the car, in the world: the tips picked in game (sh_carlist CAR_EXHAUSTS),
-- else the model's attachments, else one point at the rear of the body
local function exhaustTips(car)
	local entity = car.entity
	local model = entity:GetModel() or ""
	local tips = {}
	local picked = AudioEngine.CAR_EXHAUSTS and AudioEngine.CAR_EXHAUSTS[string.lower(model)]
	if picked and #picked > 0 then
		for i, tip in ipairs(picked) do tips[i] = entity:LocalToWorld(tip) end
		return tips
	end
	local ids = exhaustAttachments[model]
	if ids == nil then
		ids = {}
		for _, name in ipairs({ "exhaust", "exhaust2" }) do
			local id = entity:LookupAttachment(name)
			if id and id > 0 then ids[#ids + 1] = id end
		end
		if #ids == 0 then ids = false end
		exhaustAttachments[model] = ids
	end
	if ids then
		for _, id in ipairs(ids) do
			local attachment = entity:GetAttachment(id)
			if attachment then tips[#tips + 1] = attachment.Pos end
		end
		if #tips > 0 then return tips end
	end
	local mins, maxs = entity:OBBMins(), entity:OBBMaxs()
	local forward = car.localNoseDirection or Vector(0, 1, 0)
	local center = (mins + maxs) * 0.5
	local halfLength = abs((maxs - mins):Dot(forward)) * 0.5
	local rear = center - forward * halfLength
	rear.z = mins.z + EXHAUST_FALLBACK_HEIGHT
	tips[1] = entity:LocalToWorld(rear)
	return tips
end

-- the next of the six from the car's shuffle bag (never the one just played, across a refill too)
local function nextBackfireIndex(car, count)
	local bag = car.backfireBag
	if not bag or #bag == 0 then
		bag = {}
		for i = 1, count do bag[i] = i end
		for i = count, 2, -1 do
			local j = math.random(i)
			bag[i], bag[j] = bag[j], bag[i]
		end
		if bag[#bag] == car.lastBackfireIndex and count > 1 then bag[#bag], bag[1] = bag[1], bag[#bag] end
		car.backfireBag = bag
	end
	local index = table.remove(bag)
	car.lastBackfireIndex = index
	return index
end

--[[
	The exhaust flames: drawn here, not as an effect. Kept in the car's own space and placed on it every
	frame, so they ride with it (util.Effect "MuzzleEffect" stayed where it was fired: at 30 m/s the car was
	~2 m on before it faded, the user: "it just stays behind"). Each one: a beam of an HL2 muzzle-flash
	texture out of the back, shrinking over muzzleLife s (the glow sprite on the tip was taken off: "just
	keep the muzzle", the user).
]]
-- (each Material() call in parentheses: it also returns its load time, and the last call in a table
-- constructor would add that number as a fifth "material")
local FLAME_MATERIALS = {
	(Material("effects/muzzleflash1")), (Material("effects/muzzleflash2")),
	(Material("effects/muzzleflash3")), (Material("effects/muzzleflash4")),
}
local activeFlames = {}
-- the flame's direction in the car's space: straight back, turned by the model's CAR_EXHAUST_YAW
-- (degrees seen from above, + = towards the car's right) for side pipes
local function flameDirection(car)
	local nose = Vector(car.localNoseDirection or Vector(0, 1, 0))
	local yaw = AudioEngine.CAR_EXHAUST_YAW and AudioEngine.CAR_EXHAUST_YAW[string.lower(car.entity:GetModel() or "")]
	if not yaw or yaw == 0 then return -nose end
	local right = nose:Cross(Vector(0, 0, 1))
	right:Normalize()
	local radians = math.rad(yaw)
	return -nose * math.cos(radians) + right * math.sin(radians)
end
local function addFlame(car, localPosition, size)
	activeFlames[#activeFlames + 1] = {
		entity = car.entity, position = localPosition, size = size, born = RealTime(),
		rearward = flameDirection(car),
		material = FLAME_MATERIALS[math.random(#FLAME_MATERIALS)], stretch = 0.8 + 0.4 * math.random(),
	}
end
hook.Add("PostDrawTranslucentRenderables", "audio_engine_backfire_flames", function(_, skybox)
	if skybox or #activeFlames == 0 then return end
	local B, now = AudioEngine.BACKFIRE, RealTime()
	for i = #activeFlames, 1, -1 do
		local flame = activeFlames[i]
		local age = now - flame.born
		if age >= B.muzzleLife or not IsValid(flame.entity) or flame.entity:IsDormant() then
			table.remove(activeFlames, i)
		else
			local entity, fade = flame.entity, 1 - age / B.muzzleLife
			local start = entity:LocalToWorld(flame.position)
			local direction = entity:LocalToWorld(flame.position + flame.rearward) - start
			local length = B.muzzleLength * flame.size * flame.stretch * (0.5 + 0.5 * fade)
			local width = B.muzzleWidth * flame.size * (0.6 + 0.4 * fade)
			local color = Color(255 * fade, 255 * fade, 255 * fade)   -- additive: dimmer = fainter
			render.SetMaterial(flame.material)
			render.DrawBeam(start, start + direction * length, width, 0, 1, color)
		end
	end
end)

local BACKFIRE_DLIGHT_BASE = 0x50000      -- (cl_police's bar glow uses 0x40000 + the car's index)
local METERS_PER_UNIT = 0.0254
-- one pop: volume = the car's pop volume x the burst's level (before the engine's gain and spread)
local function playBackfire(car, set, volume, level, rpmShare)
	local B = AudioEngine.BACKFIRE
	local entity, config = car.entity, car.config
	-- one sound and one light in the middle of the tips (a pipe each would stack the level); a flame out of each
	local tips = exhaustTips(car)
	local position = Vector(0, 0, 0)
	for _, tip in ipairs(tips) do position:Add(tip) end
	position:Div(#tips)
	local index = nextBackfireIndex(car, set.count)
	local distance = listener.valid and listener.position:Distance(position) * METERS_PER_UNIT or 0
	-- the cabin version only in first person: car.listenerInside is also true in the vehicle's third-person view
	-- (the view entity is still the player), where the camera hangs outside the car (cl_camera)
	local seat = LocalPlayer():GetVehicle()
	local thirdPerson = IsValid(seat) and seat.GetThirdPersonMode and seat:GetThirdPersonMode()
	local variant = (car.listenerInside and not thirdPerson and "cabin") or (distance >= B.farFrom and "far") or (distance >= B.midFrom and "mid") or "near"
	local name = set[variant][index]
	local peak = set.peak[name] or 0.95
	volume = volume * level * (car.bank.backfireGain or 1) * B.gain * 10 ^ ((math.random() * 2 - 1) * B.levelSpreadDb / 20)
	if variant == "cabin" then volume = volume * 10 ^ (B.cabinDb / 20) end
	-- the pops' headroom (see playPop)
	volume = min(1, volume, max(0.05, POP_HEADROOM - (car.mixPeak or 0) - (car.popPeakLoad or 0)) / max(peak, 0.05))
	car.popPeakLoad = (car.popPeakLoad or 0) + volume * peak
	local pitch = 100 * (1 + ((math.random() * 2 - 1) * B.pitchSpread + B.rpmPitch * math.Clamp(rpmShare, 0, 1)) / 100)
		* (car.dopplerRatio or 1) ^ B.doppler
	local soundLevel = (car.currentSoundLevel or config.soundLevel or 85) + B.soundLevelBoost
	EmitSound(name, position, 0, CHAN_STATIC, volume, soundLevel, 0, math.Clamp(floor(pitch + 0.5), 20, 255), car.dspPreset or 0)
	car.backfireDuckAt = RealTime()
	if B.flash and distance < B.flashRange then
		local light = DynamicLight(BACKFIRE_DLIGHT_BASE + entity:EntIndex())
		if light then
			light.pos = position
			light.r, light.g, light.b = 255, 120, 30
			light.brightness = 2 * level
			light.size = 110
			light.decay = 2000
			light.dietime = CurTime() + 0.06
		end
	end
	-- the flames, pointing out of the back of the car (the exhaust attachments' own angles vary by model):
	-- out of every tip at once, now and then one missing (muzzleMiss each), never none
	if B.muzzle and config.popFlame ~= false and distance < B.flashRange then   -- (sh_carlist CAR_NO_FLAME)
		local spared = math.random(#tips)   -- fires whatever the others do
		for i, tip in ipairs(tips) do
			if i == spared or math.random() >= B.muzzleMiss then addFlame(car, entity:WorldToLocal(tip), B.muzzleScale * level) end
		end
	end
	hook.Run("audio_engine/backfire", entity, level, position)
end

-- a burst: kind "lift" / "upshift" / "crackle" / "limiter" / "test"
local function startBackfireBurst(car, kind, count, now)
	car.backfireBurst = { kind = kind, left = count, level = 1, nextAt = now + randomBetween(AudioEngine.BACKFIRE.firstDelay), started = now, count = count }
end
-- for the debug module's audio_engine_backfire_test: a burst on this client car now, popping or not
function AudioEngine.TestBackfire(car, count)
	if not car then return false end
	startBackfireBurst(car, "test", math.Clamp(count or 4, 1, 6), RealTime())
	return true
end

--[[
	Once a frame per heard car (updateSound): the triggers and the burst being played. popVolume = the
	car's pop volume (master, loop gain, popVol, pass-by). car.backfireInfo is for the debug overlay.
]]
local function updateBackfire(car, popVolume, deltaTime)
	local B = AudioEngine.BACKFIRE
	local config, engineState = car.config, car.engineState
	local set = Bank.GetBackfire()
	local running = engineState.on and engineState.phase == "run"
	local now, redline, rpm, pedal = RealTime(), config.redline, engineState.rpm, engineState.throttle
	local aggression = (config.profile.pops or 0) * B.aggression
	local info = car.backfireInfo or {}
	car.backfireInfo = info
	info.aggression = aggression

	-- the pedal's lift (tracked even while a burst plays or cools down, so a lift isn't missed)
	if pedal > B.liftFrom then car.pedalHighAt = now end
	local lifted = pedal < B.liftTo and car.pedalHighAt ~= nil and now - car.pedalHighAt <= B.liftWindow
	if lifted then car.pedalHighAt = nil end
	local lastGear, lastRpm = car.lastGear or 0, car.lastRpm or rpm
	local upshifted = engineState.gear > lastGear and lastGear > 0 and engineState.shiftDirection == 1 and pedal > B.upshiftPedal

	local burst = car.backfireBurst
	if not set or not running or popVolume <= 0 or car.oneShot then
		car.backfireBurst = nil
		return
	end
	if burst and burst.kind == "limiter" and pedal < B.liftTo then
		-- let go of the limiter: its burst ends with no cooldown, so the lift can start one of its own
		car.backfireBurst, burst = nil, nil
	end
	if burst then
		local testing = burst.kind == "test"
		-- (an upshift's and a limiter burst run on with the pedal down; any other ends when it's pressed)
		local pedalEnds = burst.kind ~= "upshift" and burst.kind ~= "limiter" and pedal > B.liftFrom
		if not testing and (pedalEnds or rpm < redline * B.crackleFloor) then
			car.backfireBurst, car.backfireReadyAt = nil, now + randomBetween(B.cooldown)
		elseif now >= burst.nextAt then
			playBackfire(car, set, popVolume, burst.level, rpm / redline)
			burst.left = burst.left - 1
			burst.level = burst.level * 10 ^ (-randomBetween(B.decayDb) / 20)
			if burst.left <= 0 then
				car.backfireBurst, car.backfireReadyAt = nil, now + randomBetween(B.cooldown)
			else
				burst.nextAt = now + randomBetween(B.gap)
			end
		end
		return
	end
	if aggression <= 0 or now < (car.backfireReadyAt or 0) then return end

	local function chanceAbove(floorShare, revs)
		local t = math.Clamp((revs - floorShare * redline) / ((1 - floorShare) * redline), 0, 1)
		return t ^ B.curve
	end
	if lifted and rpm > redline * B.liftFloor then
		local chance = min(1, chanceAbove(B.liftFloor, rpm) * aggression)
		info.kind, info.chance, info.at = "lift", chance, now
		if math.random() < chance then
			startBackfireBurst(car, "lift", weightedCount(B.liftWeights, 1 + floor(aggression * 5)), now)
		end
	-- (a CAR_ANTILAG car's upshift is its anti-lag blat, below)
	elseif upshifted and not config.antiLag and lastRpm > redline * B.upshiftFloor then
		local chance = B.upshiftChance * min(1, aggression) * chanceAbove(B.upshiftFloor, lastRpm)
		info.kind, info.chance, info.at = "upshift", chance, now
		if math.random() < chance then startBackfireBurst(car, "upshift", weightedCount(B.upshiftWeights, #B.upshiftWeights), now) end
	elseif pedal < B.cracklePedal and rpm < lastRpm and rpm > redline * B.crackleFloor and engineState.soundThrottle < 0.04 then
		local rate = B.crackleRate * aggression * chanceAbove(B.crackleFloor, rpm)
		info.crackleRate = rate
		if math.random() < rate * deltaTime then
			info.kind, info.chance, info.at = "crackle", rate, now
			startBackfireBurst(car, "crackle", weightedCount(B.crackleWeights, #B.crackleWeights), now)
		end
	elseif pedal > B.limiterPedal and rpm > redline * B.limiterFloor and engineState.limiterHoldTimer > 0 then
		local rate = B.limiterRate * aggression
		info.limiterRate = rate
		if math.random() < rate * deltaTime then
			info.kind, info.chance, info.at = "limiter", rate, now
			startBackfireBurst(car, "limiter", weightedCount(B.limiterWeights, #B.limiterWeights), now)
		end
	end
end

-- (the upshift anti-lag's bang files; the bank's pop files are unused since the backfire set)
-- pitchRange: { low, high } percent, default 92-108
local function playPop(car, volume, isBang, pitchRange)
	local bank = car.bank
	local sounds = isBang and bank.bangs or bank.pops
	if not sounds or #sounds == 0 then return end
	-- never one of the last two played (bursts overlap now and then: the same name again would cut
	-- the one still ringing, the game knows a sound by entity + name)
	local pickField = isBang and "lastBangIndex" or "lastPopIndex"
	local previousField = isBang and "previousBangIndex" or "previousPopIndex"
	local pickIndex = math.random(#sounds)
	for _ = 1, #sounds do
		local recent = pickIndex == car[pickField] or (#sounds > 2 and pickIndex == car[previousField])
		if not recent then break end
		pickIndex = pickIndex % #sounds + 1
	end
	car[previousField] = car[pickField]
	car[pickField] = pickIndex
	-- headroom: the pop's peak on top of the engine's (mixPeak: every loop's peak lined up, a worst case)
	-- and of any pop still ringing stays under POP_HEADROOM. It was 0.98: on a flat-out upshift (mixPeak ~0.66)
	-- the anti-lag came out ~7 dB down, lift pops ~2 dB ("too quiet, can barely hear them", the user); a pop is
	-- too short for its peak to land on the engine's often
	local peak = bank.peak and bank.peak[sounds[pickIndex]] or 0.98
	volume = min(volume, max(0.05, POP_HEADROOM - (car.mixPeak or 0) - (car.popPeakLoad or 0)) / max(peak, 0.05))
	car.popPeakLoad = (car.popPeakLoad or 0) + volume * peak
	getPatch(car, sounds[car[pickField]]):Stop()
	startPatch(car, sounds[car[pickField]], math.min(1, volume), math.Clamp(math.random(pitchRange and pitchRange[1] or 92, pitchRange and pitchRange[2] or 108) * (car.dopplerRatio or 1), 20, 255))
end

---------------------------------------------------------------------------
-- car state
---------------------------------------------------------------------------
local function newCar(entity, carConfig)
	return {
		entity = entity, config = AudioEngine.GetEngineConfig(entity), stockConfig = AudioEngine.ResolveProfile(carConfig), engineState = Drivetrain.New(),
		lastEngineOn = nil, firstUpdate = true,
		patches = {}, activeGroups = {}, silentTime = {}, currentVolumes = {}, headroomGain = 1, popPeak = 0, crossfadeLogRpm = nil,
		sentVolumes = {}, sentPitches = {}, volumeLists = {}, bandWeights = {}, changeFadeTime = 0, rangeGain = 1,
		loopGain = 0, smoothedThrottle = 0, limiterWeight = 0,
		-- no two cars are tuned exactly alike: +-1.5% so a row of them doesn't phase
		detune = 1 + (math.random() - 0.5) * 0.03,
		speedAlongNose = 0, velocity = Vector(0, 0, 0), dopplerRatio = 1,
		dspPreset = 0, roomGeneration = 0, groupRoomGeneration = {}, tunnelWeight = 0, nextReviveCheck = RealTime() + 1,
		samplePosition = entity:GetPos(), sampleTime = RealTime(), speedAlongNoseSamples = { 0, 0, 0 }, flatSpeedSamples = { 0, 0, 0 }, measuredSpeedAlongNose = 0, flatSpeed = 0,
	}
end

-- the car's nose direction in local space, from the wheel attachments (falls back to +Y,
-- the usual Source vehicle convention)
local function localForward(car)
	if car.localNoseDirection then return car.localNoseDirection end
	local entity = car.entity
	local wheelPositions = {}
	for _, attachmentName in ipairs({ "wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr" }) do
		local attachmentId = entity:LookupAttachment(attachmentName)
		local attachment = attachmentId and attachmentId > 0 and entity:GetAttachment(attachmentId)
		if not attachment then return Vector(0, 1, 0) end
		wheelPositions[attachmentName] = entity:WorldToLocal(attachment.Pos)
	end
	local forward = (wheelPositions.wheel_fl + wheelPositions.wheel_fr) - (wheelPositions.wheel_rl + wheelPositions.wheel_rr)
	forward.z = 0
	if forward:Length() < 1 then return Vector(0, 1, 0) end
	forward:Normalize()
	car.localNoseDirection = forward
	return forward
end

local function readInputs(car)
	local entity = car.entity
	local inputBits = entity:GetNW2Int("audio_in", 0)
	local forwardHeld, backwardHeld, handbrakeHeld, steeringHeld = bitAnd(inputBits, 1) ~= 0, bitAnd(inputBits, 2) ~= 0, bitAnd(inputBits, 4) ~= 0, bitAnd(inputBits, 8) ~= 0
	local player = LocalPlayer()
	if IsValid(player) and player:GetVehicle() == entity then
		-- the local driver: use their own keys for zero latency, once we know they register
		local forwardKey, backwardKey, handbrakeKey = player:KeyDown(IN_FORWARD), player:KeyDown(IN_BACK), player:KeyDown(IN_JUMP)
		if forwardKey or backwardKey or handbrakeKey then car.usesLocalKeys = true end
		if car.usesLocalKeys then
			forwardHeld, backwardHeld, handbrakeHeld, steeringHeld = forwardKey, backwardKey, handbrakeKey, player:KeyDown(IN_MOVELEFT) ~= player:KeyDown(IN_MOVERIGHT)
		end
	end
	-- speed limiter (sv_cruise.lua): holding at the limit sounds like steady part throttle;
	-- over it the throttle is shut even with W held
	local limiterState = entity:GetNW2Int("audio_limst", 0)
	if limiterState == 2 then forwardHeld = false end
	return forwardHeld, backwardHeld, handbrakeHeld, steeringHeld, forwardHeld and limiterState == 1
end

-- (the listener table is declared at the top: the backfires read it too)
local SPEED_OF_SOUND = 343 / 0.0254   -- in inches/s

local function updateListener(deltaTime)
	local player = LocalPlayer()
	if not IsValid(player) then return end
	local viewEntity = GetViewEntity()
	local position = (IsValid(viewEntity) and viewEntity ~= player) and viewEntity:GetPos() or player:EyePos()
	local now = RealTime()
	if listener.valid and now > listener.time then
		local measuredVelocity = (position - listener.position) / (now - listener.time)
		if measuredVelocity:Length() > 6000 then measuredVelocity = listener.velocity end          -- teleported / respawned
		listener.velocity = listener.velocity + (measuredVelocity - listener.velocity) * min(1, deltaTime * 8)
	end
	listener.position, listener.time = position, now
	listener.valid = true
	listener.inCabin = IsValid(player:GetVehicle()) and viewEntity == player
end

-- f' = f (c + v_listener) / (c - v_source), both measured toward each other. Sound travels at
-- c / audio_engine_doppler: the default 1 is the real speed of sound, where an 80 mph drive-by
-- bends 3-4 semitones; 4 is four times that
-- The full boost goes shrill at speed: closing at 40 m/s came out almost an octave up. Up to
-- DOPPLER_KNEE semitones it's left alone (an ordinary pass), past it the shift bends over towards
-- DOPPLER_MAX, which a head-on pass at any speed never goes over
local DOPPLER_KNEE, DOPPLER_MAX = 4, 7
local function softPitch(ratio)
	local semitones = 12 * log(ratio) / log(2)
	local beyondKnee = abs(semitones) - DOPPLER_KNEE
	if beyondKnee <= 0 then return ratio end
	local bendRange = DOPPLER_MAX - DOPPLER_KNEE
	local bentSemitones = DOPPLER_KNEE + bendRange * math.tanh(beyondKnee / bendRange)
	return 2 ^ ((semitones > 0 and bentSemitones or -bentSemitones) / 12)
end

-- scratch vectors, filled in place: two new Vectors per car per frame for Doppler and the swell
-- were most of this file's garbage with 40 cars around
local toListener, toEar = Vector(0, 0, 0), Vector(0, 0, 0)
local function dopplerFactor(car, deltaTime, listenerInside)
	local strength = settings.doppler
	local targetRatio = 1
	if strength > 0 and not listenerInside and listener.valid then
		toListener:Set(listener.position)
		toListener:Sub(car.position)
		local distance = toListener:Length()
		if distance > 1 then
			toListener:Mul(1 / distance)
			local sourceClosingSpeed = car.velocity:Dot(toListener)            -- source toward listener
			local listenerClosingSpeed = -listener.velocity:Dot(toListener)      -- listener toward source
			local soundSpeed = SPEED_OF_SOUND / strength
			targetRatio = softPitch(max(soundSpeed * 0.25, soundSpeed + listenerClosingSpeed) / max(soundSpeed * 0.5, soundSpeed - sourceClosingSpeed))
		end
	end
	-- quick enough to keep up with the pitch drop: a fast close pass is over in about 0.2 s
	car.dopplerRatio = car.dopplerRatio + (targetRatio - car.dopplerRatio) * min(1, deltaTime * 14)
	return car.dopplerRatio
end

--[[
	Pass-by swell, for everyone but the car's own driver. Close up the game already plays a car
	at full level (its distance falloff only starts some 20-40 m out), so a drive-by had no
	loudness peak. Instead a car is turned down at range and rises as it gets close, the way
	distance really works: steepest right next to you, so the peak is sharp. It reaches full level
	at PASSBY_REF and keeps rising to PASSBY_NEAR, over the car's headroom ceiling: a pass is too
	short for the ceiling's margin to matter, so updateSound only holds the peak under PASSBY_PEAK.
	All of this is for fast cars: pace (0-1, PASSBY_SLOW to PASSBY_FAST m/s) sets how steep the
	drop is, from PASSBY_CURVE_SLOW (-5.4 dB at PASSBY_FAR) to PASSBY_CURVE_FAST (-10.9 dB), and how
	much of the extra near the car and of the exhaust direction it gets. The steep curve on every
	car cut how far slow ones carried, and made a crawl past sound like a fly-by.
	A fast car is judged PASSBY_LEAD seconds closer than it is: at 60 m/s it's inside 5 m for a
	blink, too short for the volume glide to follow or the ear to register as loud.
	Past PASSBY_FAR the game's own falloff has taken over and the drop stays put.

	The exhaust points backward: a fast car is EXHAUST_FRONT_DB down coming at you and
	EXHAUST_REAR_DB up once it's past, so the hit lands just as the pitch drops (electric cars have
	none). Close to a fast car you also hear what the driver doesn't: car.rushAmount (0-1) brings up the
	tyre roar and wind, tuned low for the cabin, as a whoosh over RUSH_FAR to PASSBY_NEAR.

	Speed here means how fast the car goes past you: its own speed, but no more than its speed
	relative to the listener. A car keeping pace beside you isn't passing, and on its own speed it
	got the whole swell and whoosh while your own engine stayed at 1, so it drowned yours out.
	Sitting in a car, every other car is CABIN_DB down: it comes through the bodywork, yours doesn't.
	A tunnel carries sound along it, so with both you and the car inside there's no drop with range.
]]
local PASSBY_NEAR, PASSBY_REF, PASSBY_FAR = 2.5 / 0.0254, 5 / 0.0254, 30 / 0.0254   -- inches
local PASSBY_CURVE_SLOW, PASSBY_CURVE_FAST = 0.35, 0.7
local PASSBY_SLOW, PASSBY_FAST, PASSBY_PEAK, PASSBY_LEAD = 5, 30, 0.95, 0.2
local EXHAUST_FRONT_DB, EXHAUST_REAR_DB = 5, 3
local CABIN_DB = 3
-- the car you sit in at speed: the engine eases down from CABIN_QUIET_FROM to CABIN_QUIET_TO mph (smoothstep, by
-- CABIN_QUIET_DB) and the wind comes up CABIN_WIND_DB (the user: at speed the engine should step back, the wind come in)
local CABIN_QUIET_FROM, CABIN_QUIET_TO, CABIN_QUIET_DB, CABIN_WIND_DB = 60, 100, 4, 6
-- in the car's third-person view (cl_camera) it keeps falling with speed instead: CHASE_QUIET_DB at CHASE_QUIET_TO mph,
-- even in dB from CHASE_QUIET_FROM (the user: fast cars like the Furai too loud at speed, first person kept as it is)
local CHASE_QUIET_FROM, CHASE_QUIET_TO, CHASE_QUIET_DB = 40, 140, 9
local MS_PER_MPH = 0.44704
local RUSH_FAR, RUSH_SLOW, RUSH_FAST, RUSH_ROAD, RUSH_WIND = 10 / 0.0254, 12, 40, 0.7, 1   -- inches; m/s; volumes
local function proximityGain(car, listenerInside, noseDirection)
	car.rushAmount = 0
	if listenerInside or not listener.valid then return 1 end
	local cabinGain = listener.inCabin and 10 ^ (-CABIN_DB / 20) or 1
	local strength = settings.passby
	if strength <= 0 then return cabinGain end
	toEar:Set(listener.position)
	toEar:Sub(car.position)
	local distance = toEar:Length()
	local carVelocity, listenerVelocity = car.velocity, listener.velocity
	local relativeX, relativeY, relativeZ = carVelocity.x - listenerVelocity.x, carVelocity.y - listenerVelocity.y, carVelocity.z - listenerVelocity.z
	local passingSpeed = min(carVelocity:Length(), math.sqrt(relativeX * relativeX + relativeY * relativeY + relativeZ * relativeZ))   -- inches/s
	local passingSpeedMs = passingSpeed * 0.0254
	local judgedDistance = math.Clamp(distance - passingSpeed * PASSBY_LEAD, PASSBY_NEAR, PASSBY_FAR)
	local pace = math.Clamp((passingSpeedMs - PASSBY_SLOW) / (PASSBY_FAST - PASSBY_SLOW), 0, 1)
	local gain
	if judgedDistance > PASSBY_REF then
		gain = (PASSBY_REF / judgedDistance) ^ ((PASSBY_CURVE_SLOW + (PASSBY_CURVE_FAST - PASSBY_CURVE_SLOW) * pace) * strength
			* (1 - listener.tunnelWeight * car.tunnelWeight))
	else
		gain = 1 + ((PASSBY_REF / judgedDistance) ^ strength - 1) * pace
	end
	car.rushAmount = strength * math.Clamp((RUSH_FAR - distance) / (RUSH_FAR - PASSBY_NEAR), 0, 1) ^ 2
		* math.Clamp((passingSpeedMs - RUSH_SLOW) / (RUSH_FAST - RUSH_SLOW), 0, 1)
	if car.config.electric or distance < 1 then return gain * cabinGain end
	local aheadShare = noseDirection:Dot(toEar) / distance                     -- 1 in front of the car, -1 behind it
	local exhaustDb = -aheadShare * (aheadShare > 0 and EXHAUST_FRONT_DB or EXHAUST_REAR_DB)
	return gain * cabinGain * 10 ^ (exhaustDb * pace * strength / 20)
end

local NO_PEAKS = {}

--[[
	Engine loudness on top of the baked levels (runtime: no re-bake). The bands are baked capped at
	the same level above 250 Hz, so the brighter top bands came out 2-7 dB quieter than idle on every
	engine (the low end ~7-8 dB down by redline), and a W16 or V12 no louder than a four-cylinder:
	pulling hard sounded weak and screamy, big engines quiet (players' complaint, 2026-11-27).
	  LOAD_LIFT_DB       at full throttle, from LOAD_LIFT_FROM x redline up to redline (smoothstep),
	                     the band loops and the limiter loop go up by this much; off throttle none
	  CYLINDER_GAIN_DB   by the bank's cylinder count, on the engine's loops always
	Both are under the car's headroom ceiling like everything else: an engine whose idle band
	already sits at it (peaky V8s) only gets louder where there's room, i.e. higher up.
]]
local LOAD_LIFT_DB, LOAD_LIFT_FROM = 4, 0.25
local CYLINDER_GAIN_DB = { [5] = 0.5, [6] = 1, [8] = 2, [10] = 2.5, [12] = 3, [16] = 3.5 }

local function engineLoudness(bank, config, rpm, throttle)
	if config.electric then return 1 end
	local cylinders = bank.cyl or 4
	local cylinderDb = 0
	for count, gainDb in pairs(CYLINDER_GAIN_DB) do
		if cylinders >= count and gainDb > cylinderDb then cylinderDb = gainDb end
	end
	local share = math.Clamp((rpm / config.redline - LOAD_LIFT_FROM) / (1 - LOAD_LIFT_FROM), 0, 1)
	share = share * share * (3 - 2 * share)
	return 10 ^ ((cylinderDb + LOAD_LIFT_DB * throttle * share) / 20)
end

local function updateSound(car, deltaTime)
	local bank, config, engineState, entity = car.bank, car.config, car.engineState, car.entity
	if not bank or not bank.ready then return end

	-- (rangeGain: fading out towards audio_engine_range, see updateCar; engineVolume: sh_carlist CAR_LOUDNESS,
	-- the engine's own sounds only: road and wind below use config.volume alone)
	local masterVolume = settings.volume * (config.volume or 1) * (config.engineVolume or 1) * car.rangeGain
	-- parked (engine idling, standing, no keys, not your own car): only the engine's idle plays,
	-- the extras (supercharger whine, turbo) fade out and stop
	local idleOnly = car.parked

	-- loops are muted while a start-up one-shot plays, and faded out for shut-down
	local targetLoopGain, loopGainRate = 1, 1 / 0.12
	local oneShot = car.oneShot
	if oneShot then
		local elapsed = RealTime() - oneShot.startTime
		if oneShot.kind == "start" then
			if elapsed < oneShot.fadeAt then
				if engineState.phase ~= "run" then
					targetLoopGain = 0
				else
					-- driver hit the throttle during the flare: hand over now
					oneShot.patch:FadeOut(0.12)
					car.oneShot = nil
				end
			else
				loopGainRate = 1 / max(0.05, oneShot.duration - oneShot.fadeAt)
			end
		end
		if car.oneShot and elapsed > oneShot.duration + 0.1 then
			oneShot.patch:Stop()
			car.oneShot = nil
		end
	end
	if not engineState.on then targetLoopGain, loopGainRate = 0, 1 / 0.08 end
	car.loopGain = approach(car.loopGain, targetLoopGain, loopGainRate * deltaTime)

	-- (faster through an upshift's torque cut, or the glide smears it away)
	local throttleFollow = (engineState.shiftTimer > 0 and engineState.shiftDirection == 1) and 30 or 12
	car.smoothedThrottle = car.smoothedThrottle + (engineState.soundThrottle - car.smoothedThrottle) * min(1, deltaTime * throttleFollow)
	-- the limiter loop only while the throttle is held against it: let go and the revs fall
	-- straight away, so the loop must too (it used to stutter on for its hold time)
	local limiterTarget = (engineState.on and engineState.phase == "run" and engineState.gear == 0 and engineState.limiterHoldTimer > 0
		and engineState.lastPedal and engineState.rpm > config.redline * 0.9) and 1 or 0
	car.limiterWeight = approach(car.limiterWeight, limiterTarget, deltaTime / (limiterTarget > car.limiterWeight and 0.06 or 0.03))

	--[[
		Headroom. Everything this car plays is summed by the game and clips (crackles) past
		full scale, so the car's own mix is kept under a ceiling: driving leaves headroom,
		revving in neutral may go a little louder. Loops are normalised to a 0.9 peak; loops
		that aren't phase-locked add up by power. The estimate is by power, but mid cross-fade
		two bands' peaks do line up now and then (up to ~1.4x the estimate on the heavily
		limited V8 / flat-4 banks), so the ceilings leave room for that: at 0.72 / 0.85 most
		engines crackled idling in neutral.
	]]
	local inNeutral = engineState.on and engineState.phase == "run" and engineState.gear == 0
	local targetCeiling = inNeutral and 0.68 or 0.66
	car.headroomCeiling = approach(car.headroomCeiling or 0.66, targetCeiling, deltaTime * 0.5)
	-- revving in neutral sits a few dB above driving (driving leaves that headroom)
	car.neutralRevGain = approach(car.neutralRevGain or 0.85, inNeutral and 1.2 or 0.85, deltaTime * 2)
	-- the upshift anti-lag (a DSG "fart") comes with the ignition cut: the engine's loops dip under it,
	-- ANTILAG_DIP for ANTILAG_DIP_HOLD s, back over ANTILAG_DIP_RELEASE s (VOLUME_SLEW smooths the edges).
	-- Without it the torque cut's partial dip left the anti-lag under the flat-out engine ("cannot really
	-- hear the DSG farts on the Furai", the user)
	local antilagDip = 1
	if car.antilagAt then
		local age = RealTime() - car.antilagAt
		if age < ANTILAG_DIP_HOLD + ANTILAG_DIP_RELEASE then
			antilagDip = 1 - ANTILAG_DIP * (age < ANTILAG_DIP_HOLD and 1 or 1 - (age - ANTILAG_DIP_HOLD) / ANTILAG_DIP_RELEASE)
		else
			car.antilagAt = nil
		end
	end
	-- and a backfire ducks them a little (AudioEngine.BACKFIRE duckDb for duckTime s), so the crack punches through
	if car.backfireDuckAt then
		if RealTime() - car.backfireDuckAt < AudioEngine.BACKFIRE.duckTime then
			antilagDip = min(antilagDip, 10 ^ (-AudioEngine.BACKFIRE.duckDb / 20))
		else
			car.backfireDuckAt = nil
		end
	end
	-- sitting in it at speed the engine steps back: loops, limiter, turbo, blower, BOV. First person CABIN_QUIET_*,
	-- the third-person view CHASE_QUIET_* (car.listenerInside covers both: the view entity is still the player)
	local cabinQuietDb = 0
	if car.listenerInside then
		local speedMph = abs(car.speedAlongNose) / MS_PER_MPH
		local seat = LocalPlayer():GetVehicle()
		local thirdPerson = IsValid(seat) and seat.GetThirdPersonMode and seat:GetThirdPersonMode()
		if thirdPerson then
			local chaseShare = math.Clamp((speedMph - CHASE_QUIET_FROM) / (CHASE_QUIET_TO - CHASE_QUIET_FROM), 0, 1)
			cabinQuietDb = CHASE_QUIET_DB * chaseShare
		else
			local cabinShare = math.Clamp((speedMph - CABIN_QUIET_FROM) / (CABIN_QUIET_TO - CABIN_QUIET_FROM), 0, 1)
			cabinQuietDb = CABIN_QUIET_DB * cabinShare * cabinShare * (3 - 2 * cabinShare)
		end
	end
	local cabinEngineGain = 10 ^ (-cabinQuietDb / 20)
	local loopVolume = masterVolume * car.loopGain * car.neutralRevGain * (config.electric and AudioEngine.EV_VOLUME or 1)
		* antilagDip * cabinEngineGain
	local rpm = max(engineState.rpm, 50)
	local layers = bank.layers
	local bandCount = #layers

	-- equal-power cross-fade between the two bands around the current rpm (log spaced, over the
	-- middle BAND_CROSSFADE_WIDTH of their gap).
	-- The fade position follows the rpm a touch smoothed, so a quick blip doesn't swing the
	-- loop volumes from one frame to the next (the pitch still follows the exact rpm).
	local logRpm = log(rpm)
	car.crossfadeLogRpm = car.crossfadeLogRpm and (car.crossfadeLogRpm + (logRpm - car.crossfadeLogRpm) * min(1, deltaTime * 20)) or logRpm
	local crossfadeRpm = math.exp(car.crossfadeLogRpm)
	local bandWeights = car.bandWeights
	for i = 1, bandCount do bandWeights[i] = 0 end
	if crossfadeRpm <= layers[1].rpm then
		bandWeights[1] = 1
	elseif crossfadeRpm >= layers[bandCount].rpm then
		bandWeights[bandCount] = 1
	else
		for i = 1, bandCount - 1 do
			if crossfadeRpm < layers[i + 1].rpm then
				local crossfadePosition = bandCrossfadeShare((car.crossfadeLogRpm - log(layers[i].rpm)) / (log(layers[i + 1].rpm) - log(layers[i].rpm)))
				bandWeights[i] = cos(crossfadePosition * pi / 2)
				bandWeights[i + 1] = sin(crossfadePosition * pi / 2)
				break
			end
		end
	end

	-- the rolling-noise levels are needed for the headroom estimate
	local sharedBank = Bank.env
	local roadLevel = settings.roadNoise * (config.volume or 1) * car.rangeGain
	local windLevel = settings.windNoise * (config.volume or 1) * car.rangeGain
	local roadVolume, windVolume, rollingShare = 0, 0, 0
	if sharedBank and sharedBank.ready then
		local speedKmh = abs(car.speedAlongNose) * 3.6
		rollingShare = math.Clamp((speedKmh - 3) / 120, 0, 1)
		-- the tyre roar eases back again past 60 km/h (about -5 dB from 160 km/h): pitched up and
		-- at full level it was a rushing-air hiss over the engine on fast cars
		roadVolume = roadLevel * (rollingShare ^ 1.2) * 0.7 * (1 - 0.45 * math.Clamp((speedKmh - 60) / 100, 0, 1))
		-- wind stays in the background: from 80 km/h, and well under the engine even flat out
		-- (0.06 from 60 km/h roared over the engine on fast cars)
		windVolume = windLevel * math.Clamp((speedKmh - 80) / 240, 0, 1) ^ 2 * 0.015
		if car.listenerInside then windVolume = windVolume * 10 ^ (CABIN_WIND_DB / 20) end
	end
	-- each sound's real peak (measured when it was rendered); the on/off layers of a band
	-- share their firing phase so they add directly, separate sounds add by power
	local peaks = bank.peak or NO_PEAKS
	-- turbo sounds live in the shared bank (Bank.env): any engine can have them
	local turboPlaying = config.turbo and sharedBank and sharedBank.ready and sharedBank.turbo and not idleOnly
	local boost = turboPlaying and (engineState.boost or 0) or 0
	-- electric: the pedestrian warning sound at walking pace (UN R138 / FMVSS 141), its pitch
	-- rising ~0.8% per km/h as the UN rule asks; full up to EV_HUM_FULL_MPH, gone by EV_HUM_GONE_MPH,
	-- while the motor whine, rising with speed, takes over
	local evSpeedKmh = abs(car.speedAlongNose) * 3.6
	local humVolume = 0
	if config.electric and sharedBank and sharedBank.ready and sharedBank.evhum and engineState.on and engineState.phase == "run" then
		local evSpeedMph = evSpeedKmh / 1.609344
		local humFade = 1 - math.Clamp((evSpeedMph - AudioEngine.EV_HUM_FULL_MPH) / (AudioEngine.EV_HUM_GONE_MPH - AudioEngine.EV_HUM_FULL_MPH), 0, 1)
		-- quiet standing still (everyone around a parked EV hears it), up once it moves
		-- (was 0.6 x (0.6 .. 1): too loud idling; moving was x1, the user wanted it louder)
		local movingShare = math.Clamp(abs(car.speedAlongNose) / 2, 0, 1)
		humVolume = loopVolume / AudioEngine.EV_VOLUME * AudioEngine.EV_HUM_VOLUME * 0.35 * humFade
			* (0.35 + (AudioEngine.EV_HUM_MOVING_GAIN - 0.35) * movingShare)
		-- standing, it's heard only right by the car; moving, it carries like the motor (the user:
		-- the short range is for a stationary car only. It was near-only at any speed, so a Tesla
		-- driving by at 20 mph was all but silent past 5 m)
		if not car.listenerInside and listener.valid and movingShare < 1 then
			local bodyDistance = entity:NearestPoint(listener.position):Distance(listener.position) * 0.0254   -- meters
			local nearShare = math.Clamp((AudioEngine.EV_HUM_SILENT_DISTANCE - bodyDistance)
				/ (AudioEngine.EV_HUM_SILENT_DISTANCE - AudioEngine.EV_HUM_FULL_DISTANCE), 0, 1)
			local nearGain = nearShare * nearShare * (3 - 2 * nearShare)   -- (smoothstep)
			humVolume = humVolume * (nearGain + (1 - nearGain) * movingShare)
		end
	end
	--[[
		Supercharger (sh_carlist CAR_SUPERCHARGER): belt-driven, so its whine follows the revs, not
		boost. Louder with the revs; off the throttle the bypass valve opens: the duller, quieter loop.
		The bypass is a vacuum-worked valve on the throttle plate's side, not on the fuel: at the rev
		limiter the throttle stays open, so it stays shut and the blower keeps whining on boost (fed
		the limiter's fuel cuts, the whine flipped to the bypass loop ~12 times a second). It moves
		like a valve too: shuts in ~0.15 s as the throttle opens, opens in ~0.1 s on a lift.
		On the limiter the whine holds near redline: the limiter loop is steady, and a whine
		following every cut's 150 rpm bounce beat against it.
		At speed it fades back (to SC_FAST_GAIN by SC_FADE_TO of top speed): cruising, the steady
		whine wore on the ear over the engine; revving and pulling away it's at full level.
		config.scPitch (sh_carlist SC_PITCH) moves the whine for a blower geared unlike the others.
		The whine is in octave bands (SUPERCHARGER_BANDS), cross-faded at equal power by the revs x
		scPitch: one loop pitched from idle to redline stepped audibly at low revs.
	]]
	local superchargerKind = config.supercharger
	local superchargerLevel = superchargerKind and SUPERCHARGER_LEVELS[superchargerKind]
	local superchargerNames = superchargerLevel and not config.electric and sharedBank and sharedBank.ready and superchargerBandNames(sharedBank, superchargerKind)
	local superchargerPlaying = superchargerNames and true or false
	local superchargerRpm = rpm + (config.redline * 0.985 - rpm) * car.limiterWeight
	-- the two bands around the whine's rpm and their weights
	local lowerBand, lowerBandWeight, upperBandWeight = 1, 1, 0
	local whineRpm = (config.scPitch or 1) * superchargerRpm
	local whineBands = SUPERCHARGER_BANDS
	if not superchargerPlaying then
		-- no whine: nothing to weigh
	elseif whineRpm >= whineBands[#whineBands] then
		lowerBand = #whineBands
	elseif whineRpm > whineBands[1] then
		for bandIndex = 1, #whineBands - 1 do
			if whineRpm < whineBands[bandIndex + 1] then
				local crossfadePosition = bandCrossfadeShare(log(whineRpm / whineBands[bandIndex]) / log(whineBands[bandIndex + 1] / whineBands[bandIndex]))
				lowerBand, lowerBandWeight, upperBandWeight = bandIndex, cos(crossfadePosition * pi / 2), sin(crossfadePosition * pi / 2)
				break
			end
		end
	end
	local superchargerVolume = 0
	if superchargerPlaying and engineState.on and not idleOnly then
		local topSpeedShare = abs(car.speedAlongNose) * 3.6 / max(config.topSpeed or 250, 30)
		local fastFade = math.Clamp((topSpeedShare - SC_FADE_FROM) / (SC_FADE_TO - SC_FADE_FROM), 0, 1)
		superchargerVolume = loopVolume * SC_GAIN * superchargerLevel * min(1, superchargerRpm / config.redline) ^ 0.9 * (1 - (1 - SC_FAST_GAIN) * fastFade)
	end
	local bypassTarget = max(engineState.soundThrottle, engineState.fuelCut and engineState.throttle or 0)
	car.superchargerThrottle = approach(car.superchargerThrottle or 0, bypassTarget, deltaTime / (bypassTarget > (car.superchargerThrottle or 0) and 0.15 or 0.1))
	local superchargerThrottle = car.superchargerThrottle
	local smoothedThrottle = car.smoothedThrottle
	-- (the band and limiter loops' extra loudness, see engineLoudness: in the estimate too, so the headroom holds it)
	local engineGain = engineLoudness(bank, config, rpm, max(smoothedThrottle, car.limiterWeight))
	local estimatedPowerSum = (car.limiterWeight * loopVolume * engineGain * (peaks[bank.limiter.off] or 0.9)) ^ 2
		+ (superchargerPlaying and superchargerVolume * (superchargerThrottle * (sharedBank.peak[superchargerNames[lowerBand][1]] or 0.3)
			+ (1 - superchargerThrottle) * 0.5 * (sharedBank.peak[superchargerNames[lowerBand][2]] or 0.3)) or 0) ^ 2
		+ (humVolume * (sharedBank and sharedBank.peak and sharedBank.peak.evhum or 0.3)) ^ 2
		+ (turboPlaying and (loopVolume * boost ^ 1.5 * 0.5 * (config.profile.turboVol or 1) * (sharedBank.peak.turbo or 0.9)) or 0) ^ 2
		+ (sharedBank and (roadVolume * (sharedBank.peak and sharedBank.peak.road or 0.3)) or 0) ^ 2
		+ (sharedBank and (windVolume * (sharedBank.peak and sharedBank.peak.wind or 0.3)) or 0) ^ 2
	for i = 1, bandCount do
		local layer, bandVolume = layers[i], (bandWeights[i] or 0) * (1 - car.limiterWeight) * loopVolume * engineGain
		if bandVolume > 0 then
			estimatedPowerSum = estimatedPowerSum + (bandVolume * (smoothedThrottle * (peaks[layer.on] or 0.9) + (1 - smoothedThrottle) * (peaks[layer.off] or 0.9))) ^ 2
		end
	end
	local estimatedPeak = math.sqrt(estimatedPowerSum)
	local headroomTarget = estimatedPeak > car.headroomCeiling and car.headroomCeiling / estimatedPeak or 1
	-- pull down quickly, recover slowly
	if headroomTarget < car.headroomGain then car.headroomGain = car.headroomGain + (headroomTarget - car.headroomGain) * min(1, deltaTime * 30)
	else car.headroomGain = car.headroomGain + (headroomTarget - car.headroomGain) * min(1, deltaTime * 3) end
	-- (a pop is a 0.1-0.25 s burst of cracks: its peak load goes over about that)
	car.popPeakLoad = (car.popPeakLoad or 0) * math.exp(-deltaTime / 0.06)
	-- the pass-by swell goes on after the headroom, so a car pinned at its ceiling still swells
	local passbyGain = car.passbyGain or 1
	if passbyGain > 1 then
		passbyGain = max(1, min(passbyGain, PASSBY_PEAK / max(estimatedPeak * car.headroomGain, 0.01)))
		car.passbyGain = passbyGain
	end
	car.mixPeak = estimatedPeak * car.headroomGain * passbyGain
	loopVolume = loopVolume * car.headroomGain * passbyGain
	roadVolume, windVolume, humVolume = roadVolume * car.headroomGain * passbyGain, windVolume * car.headroomGain * passbyGain, humVolume * car.headroomGain * passbyGain
	-- after the headroom: the whoosh shouldn't pull the engine down just as it peaks
	local rushAmount = car.rushAmount or 0
	roadVolume, windVolume = roadVolume + roadLevel * rushAmount * RUSH_ROAD, windVolume + windLevel * rushAmount * RUSH_WIND

	local throttle = car.smoothedThrottle
	local pitchScale = car.detune * (car.dopplerRatio or 1)
	for i = 1, bandCount do
		local layer = layers[i]
		local bandVolume = (bandWeights[i] or 0) * (1 - car.limiterWeight) * loopVolume * engineGain
		-- (bands out of the cross-fade and silent: nothing to do)
		if bandVolume > 0 or car.activeGroups[i] then
			local pitch = math.Clamp(100 * pitchScale * rpm / layer.rpm, 5, 250)
			local trim = layer.trim or 1
			setGroup(car, i, namePairOf(layer), volumeList(car, i, bandVolume * throttle * trim, bandVolume * (1 - throttle) * trim), pitch, deltaTime)
		end
	end
	-- a family bank (or the stock fallback) may be rendered at another redline: pitch it to ours
	if car.limiterWeight > 0 or car.activeGroups.lim then
		local limiterPitch = math.Clamp(100 * pitchScale * config.redline / (bank.limiter.rpm or config.redline), 5, 250)
		setGroup(car, "lim", singleNameList(bank.limiter.off), volumeList(car, "lim", car.limiterWeight * loopVolume * engineGain), limiterPitch, deltaTime)
	end

	-- turbos: the whistle rises with boost, the blow-off valve sighs when the throttle shuts
	if turboPlaying then
		local pitch = math.Clamp(100 * pitchScale * (0.45 + 0.55 * boost) * (0.9 + 0.2 * rpm / config.redline), 20, 220)
		-- the turbo sounds are rendered 6 dB hot: half volume is the default level, so the
		-- profile's turbo and blow-off volumes can go to 200%
		local turboVolume = config.profile.turboVol or 1
		setGroup(car, "turbo", singleNameList(sharedBank.turbo), volumeList(car, "turbo", loopVolume * boost ^ 1.5 * 0.5 * turboVolume), pitch, deltaTime)
		local blowOffVolume = config.profile.bovVol or 1
		if engineState.blowOffEvent and config.profile.bov and blowOffVolume > 0 and #sharedBank.blowoff > 0 then
			local name = sharedBank.blowoff[math.random(#sharedBank.blowoff)]
			local volume = loopVolume * math.min(1, engineState.blowOffEvent * 1.2) * 0.5 * blowOffVolume
			-- headroom, like the pops
			local peak = sharedBank.peak[name] or 0.98
			volume = min(1, volume, max(0.05, 0.98 - (car.mixPeak or 0) - (car.popPeakLoad or 0)) / max(peak, 0.05))
			car.popPeakLoad = (car.popPeakLoad or 0) + volume * peak
			getPatch(car, name):Stop()
			startPatch(car, name, volume, math.Clamp(math.random(95, 105) * (car.dopplerRatio or 1), 20, 255))
		end
	elseif car.activeGroups.turbo and sharedBank and sharedBank.turbo then
		-- turbo switched off in the menu, or the car parked: fade the whistle out
		setGroup(car, "turbo", singleNameList(sharedBank.turbo), volumeList(car, "turbo", 0), 100, deltaTime)
	end
	if superchargerPlaying then
		superchargerVolume = superchargerVolume * car.headroomGain * (car.passbyGain or 1)
		for bandIndex = 1, #whineBands do
			local bandWeight = (bandIndex == lowerBand and lowerBandWeight) or (bandIndex == lowerBand + 1 and upperBandWeight) or 0
			local groupKey = SUPERCHARGER_GROUP_KEYS[bandIndex]
			if bandWeight > 0 or car.activeGroups[groupKey] then
				local pitch = math.Clamp(100 * pitchScale * whineRpm / whineBands[bandIndex], 5, 255)
				local onVolume = superchargerVolume * bandWeight * superchargerThrottle
				local bypassVolume = superchargerVolume * bandWeight * 0.5 * (1 - superchargerThrottle)
				setGroup(car, groupKey, superchargerNames[bandIndex], volumeList(car, groupKey, onVolume, bypassVolume), pitch, deltaTime)
			end
		end
	end
	if humVolume > 0 or (car.activeGroups.evhum and sharedBank and sharedBank.evhum) then
		local pitch = math.Clamp(100 * (car.dopplerRatio or 1) * (1 + 0.008 * math.min(evSpeedKmh, AudioEngine.EV_HUM_GONE_MPH * 1.609344)), 20, 220)
		setGroup(car, "evhum", singleNameList(sharedBank.evhum), volumeList(car, "evhum", humVolume), pitch, deltaTime)
	end

	-- overrun pops: the backfires (AudioEngine.BACKFIRE, above). profile "pops" = how often (0 = never),
	-- "popVol" = how loud (1 = default); POP_GAIN: the level popgen.py levelled the old pops for
	local popVolume = masterVolume * car.loopGain * POP_GAIN * (config.profile.popVol or 1) * (car.passbyGain or 1)
	updateBackfire(car, popVolume, deltaTime)
	--[[
		Anti-lag: the "DSG fart" on an upshift flat out high in the revs, the bang files (a recorded anti-lag
		blat). Only the cars on sh_carlist's AudioEngine.CAR_ANTILAG (config.antiLag: dual-clutch / fast
		automated gearboxes that cut the ignition on the shift, with a sports exhaust): on every car with
		pops it made them all sound alike (the user). Independent of the backfires (which skip its upshifts).
		On every such upshift (the user: "100% of the time"; it was a chance, 0.4 + P), at full level
		("slightly louder": was 0.8-1); the engine's loops dip under it (ANTILAG_DIP).
	]]
	if config.antiLag and popVolume > 0 and #bank.bangs > 0 and engineState.on and engineState.phase == "run"
		and engineState.gear > (car.lastGear or 0) and (car.lastGear or 0) > 0 and engineState.shiftDirection == 1
		and engineState.throttle > 0.8 and (car.lastRpm or 0) > config.redline * 0.75 then
		local now = RealTime()
		playPop(car, popVolume, true, ANTILAG_PITCH)
		car.lastPopAt, car.antilagAt = now, now
	end
	car.lastRpm = engineState.rpm
	car.lastThrottle = engineState.throttle
	car.lastGear = engineState.gear

	-- rolling noise: tyre roar grows with speed, wind takes over on the motorway.
	-- It doesn't depend on the engine running (a coasting car still roars).
	if sharedBank and sharedBank.ready then
		local dopplerRatio = car.dopplerRatio or 1
		if roadVolume > 0 or car.activeGroups.road then
			setGroup(car, "road", singleNameList(sharedBank.road), volumeList(car, "road", roadVolume), math.Clamp((75 + 30 * rollingShare) * dopplerRatio, 20, 255), deltaTime)
		end
		if windVolume > 0 or car.activeGroups.wind then
			setGroup(car, "wind", singleNameList(sharedBank.wind), volumeList(car, "wind", windVolume), math.Clamp((85 + 35 * rollingShare) * dopplerRatio, 20, 255), deltaTime)
		end
	end
end

--[[
	The vehicle_guage pose, set right before the car is drawn. The server sets it too (Source's
	speedometer) and networks it, and the client re-interpolates that value every frame after
	Think, so a value set in Think only showed now and then: the Murcielago's vents flickered
	open and shut wherever Source's value crossed their range. Keeps any existing override.
]]
local function guageOverride(entity)
	if entity.audioGaugeOverrideInstalled then return end
	entity.audioGaugeOverrideInstalled = true
	local previousOverride = entity.RenderOverride
	entity.RenderOverride = function(self, flags)
		if self.audioGaugePose then
			self:SetPoseParameter("vehicle_guage", self.audioGaugePose)
			self:InvalidateBoneCache()
		end
		if previousOverride then previousOverride(self, flags) else self:DrawModel(flags) end
	end
end

--[[
	Tunnels. A spot is in a tunnel when it has a roof, walls close on two opposite sides, and a long
	open run the other way: traced against the map only, so cars and props don't count. An overpass
	has no walls, a street no roof, and a room no long run.
	A car in one, or any car while you stand in one, gets a Source reverb (DSP preset
	audio_engine_tunnel, picked by ear), and a car in one
	carries TUNNEL_LEVEL dB further. Neither is known to reach a sound already playing, so loops are
	restarted when the room changes (setGroup).
	All of this is for people outside a car: sitting in one, cars sound as they do anywhere else.
]]
local TUNNEL_ROOF, TUNNEL_REACH = 25 / 0.0254, 50 / 0.0254   -- inches
local TUNNEL_WIDE, TUNNEL_LONG, TUNNEL_RATIO = 30 / 0.0254, 30 / 0.0254, 2.5
local TUNNEL_LEVEL, TUNNEL_FADE = 8, 0.6                     -- dB; s
local TUNNEL_UP, TUNNEL_CAR_HEIGHT = Vector(0, 0, 1), Vector(0, 0, 60)
local TUNNEL_AXES = {}
for i = 0, 7 do TUNNEL_AXES[i + 1] = Vector(cos(i * pi / 8), sin(i * pi / 8), 0) end

local tunnelTrace = { mask = MASK_SOLID_BRUSHONLY }
local function openDistance(position, direction, maxDistance)
	tunnelTrace.start, tunnelTrace.endpos = position, position + direction * maxDistance
	local trace = util.TraceLine(tunnelTrace)
	if not trace.Hit or trace.HitSky then return maxDistance end
	return maxDistance * trace.Fraction
end

local function isTunnelAt(position)
	if openDistance(position, TUNNEL_UP, TUNNEL_ROOF) >= TUNNEL_ROOF then return false end
	local narrowestSpan, longestSpan = math.huge, 0
	for _, axis in ipairs(TUNNEL_AXES) do
		local span = openDistance(position, axis, TUNNEL_REACH) + openDistance(position, -axis, TUNNEL_REACH)
		narrowestSpan, longestSpan = min(narrowestSpan, span), max(longestSpan, span)
	end
	return narrowestSpan <= TUNNEL_WIDE and longestSpan >= max(TUNNEL_LONG, narrowestSpan * TUNNEL_RATIO)
end

-- the listener a few times a second, the cars one per frame. A car that hasn't moved TUNNEL_MOVED
-- since its last probe keeps its answer (parked cars): no traces
local TUNNEL_MOVED = 1 / 0.0254   -- inches
local nextListenerProbe, probedEntity = 0, nil
local function probeTunnels(deltaTime)
	local tunnelsOn = settings.tunnel > 0
	local now = RealTime()
	if now >= nextListenerProbe and listener.valid then
		nextListenerProbe = now + 0.25
		listener.inTunnel = tunnelsOn and not listener.inCabin and isTunnelAt(listener.position)
	end
	listener.tunnelWeight = approach(listener.tunnelWeight, listener.inTunnel and 1 or 0, deltaTime / TUNNEL_FADE)
	if probedEntity and not cars[probedEntity] then probedEntity = nil end
	probedEntity = next(cars, probedEntity)
	local car = probedEntity and cars[probedEntity]
	if car and not car.dormant then
		if not tunnelsOn then
			car.inTunnel, car.tunnelProbePosition = false, nil
		else
			local position = probedEntity:GetPos()
			if not car.tunnelProbePosition or position:DistToSqr(car.tunnelProbePosition) > TUNNEL_MOVED * TUNNEL_MOVED then
				car.tunnelProbePosition = position
				car.inTunnel = isTunnelAt(position + TUNNEL_CAR_HEIGHT)
			end
		end
	end
end

local function updateRoom(car, deltaTime)
	car.tunnelWeight = approach(car.tunnelWeight, car.inTunnel and 1 or 0, deltaTime / TUNNEL_FADE)
	local listenerOutside = not listener.inCabin
	local dspPreset = listenerOutside and max(car.tunnelWeight, listener.tunnelWeight) > 0.5 and settings.tunnel or 0
	local soundLevel = (car.config.soundLevel or 85) + (listenerOutside and car.tunnelWeight > 0.5 and TUNNEL_LEVEL or 0)
	if dspPreset ~= car.dspPreset or soundLevel ~= car.currentSoundLevel then
		car.dspPreset, car.currentSoundLevel, car.roomGeneration = dspPreset, soundLevel, car.roomGeneration + 1
	end
end

--[[
	The car's speed, from position change (works for every car, not just our own). Measured over
	real time, at least SPEED_SAMPLE apart: a frame's dt is capped, so a stutter read as several
	times the real speed, and the revs and the gearbox jumped with it. A freeze over SPEED_GAP
	says nothing about the speed, so it's held. The median of three samples drops a lone bad one
	(a network stall reads as zero, then double), and flatSpeed leaves out motion along the car's own
	up axis, so a kerb or a seam kicking the car up doesn't count as speed.
]]
local SPEED_SAMPLE, SPEED_GAP, SPEED_SLEW = 0.05, 0.3, 40   -- s; s; m/s per second the gearbox's speed may change

local function median(samples, value)
	samples[1], samples[2], samples[3] = samples[2], samples[3], value
	return max(min(samples[1], samples[2]), min(max(samples[1], samples[2]), samples[3]))
end

local function sampleSpeed(car, noseDirection)
	local now = RealTime()
	local elapsed = now - car.sampleTime
	if elapsed < SPEED_SAMPLE then return end
	local position = car.position   -- (this frame's, from updateCar)
	local measuredVelocity = (position - car.samplePosition) / elapsed   -- inches/s
	car.samplePosition, car.sampleTime = position, now
	if elapsed > SPEED_GAP or measuredVelocity:Length() * 0.0254 > 150 then return end   -- (over 150 m/s: teleported)
	car.velocity = car.velocity + (measuredVelocity - car.velocity) * min(1, elapsed * 8)
	local upDirection = car.entity:GetUp()
	car.measuredSpeedAlongNose = median(car.speedAlongNoseSamples, measuredVelocity:Dot(noseDirection) * 0.0254)
	car.flatSpeed = median(car.flatSpeedSamples, (measuredVelocity - upDirection * measuredVelocity:Dot(upDirection)):Length() * 0.0254)
end

--[[
	Range (audio_engine_range, metres, for an ordinary 85 dB car): past it a car's sounds stop, and
	they fade out over the last RANGE_FADE share so the edge isn't heard. Its rpm model keeps
	running, so it comes back in step. Source's falloff goes with distance x the sound level's
	attenuation (20 / (level - 50)), so a louder car (92 dB, a tunnel's +8) reaches the same level
	further out and gets a longer range. Back inside RANGE_BACK of it the sounds start again.
]]
local RANGE_FADE, RANGE_BACK = 0.25, 0.95
-- the sound budget (rankCars, below): looked at every BUDGET_EVERY s, a car past it fades over BUDGET_FADE s
-- and comes back once it's BUDGET_MARGIN places inside it
local BUDGET_EVERY, BUDGET_FADE, BUDGET_MARGIN = 0.25, 0.5, 2
local function audibleRangeOf(car)
	if settings.range <= 0 then return nil end
	return settings.range / 0.0254 * ((car.currentSoundLevel or car.config.soundLevel or 85) - 50) / 35
end

--[[
	Cars that need little are looked at less than every frame (the Think hook below):
	  asleep   engine off, standing, nothing playing: SLEEP_STEP
	  parked   engine idling, standing, no keys pressed, not your car: only its idle plays (the
	           supercharger whine and turbo fade out, see updateSound); while the listener moves
	           slower than PARKED_LISTENER_SPEED (Doppler and the pass-by swell barely change) every PARKED_STEP,
	           the volume and pitch gliding over that time (car.changeFadeTime)
	Anything that changes (dormancy, ignition, a key) wakes them on the frame it happens (wakes()).
]]
local SLEEP_STEP, PARKED_STEP = 0.25, 0.1
local DRIVETRAIN_SLICE = 0.02           -- s: the rpm model's longest step
local PARKED_LISTENER_SPEED = 6 / 0.0254   -- inches/s
local STANDING_SPEED = 0.3               -- m/s

local function anyActive(car)
	for _, isActive in pairs(car.activeGroups) do
		if isActive then return true end
	end
	return false
end

local function updateRestState(car, isOwnCar, keysHeld)
	local engineState = car.engineState
	car.parked, car.restState, car.nextUpdateTime, car.changeFadeTime = false, nil, nil, 0
	if isOwnCar or abs(car.driveSpeed or 0) > STANDING_SPEED or car.flatSpeed > STANDING_SPEED or car.wingMoving then return end
	if not engineState.on then
		if engineState.rpm <= 0 and not car.oneShot and not anyActive(car) then
			car.restState, car.nextUpdateTime = "asleep", RealTime() + SLEEP_STEP
		end
	-- (in any gear: a car driven and stopped stays in D, idling the same)
	elseif engineState.phase == "run" and not keysHeld and car.limiterWeight <= 0 and engineState.rpm < car.config.idle * 1.15 then
		car.parked, car.restState = true, "parked"
		if listener.velocity:Length() < PARKED_LISTENER_SPEED then
			car.nextUpdateTime, car.changeFadeTime = RealTime() + PARKED_STEP, PARKED_STEP
		end
	end
end

local function updateCar(car, deltaTime)
	local entity, engineState = car.entity, car.engineState

	if entity:IsDormant() then
		if not car.dormant then stopAll(car); car.dormant = true end
		car.samplePosition, car.sampleTime, car.wingPose = entity:GetPos(), RealTime(), nil
		car.restState, car.nextUpdateTime, car.parked = "dormant", RealTime() + SLEEP_STEP, false
		return
	end
	local position = entity:GetPos()
	car.position = position
	local cameBackFromDormancy = false
	if car.dormant then
		-- back in view, maybe somewhere else: the next speed sample starts from here
		car.samplePosition, car.sampleTime = position, RealTime()
		car.dormant = false
		-- an engine switched off out of view went off long ago: no shut-down sound now
		cameBackFromDormancy = true
	end

	local config = AudioEngine.GetEngineConfig(entity) or car.config
	car.config = config
	local player = LocalPlayer()
	local isOwnCar = IsValid(player) and AudioEngine.RiddenCar(player) == entity

	-- out of range: silent (see audibleRangeOf)
	local audibleRange = not isOwnCar and listener.valid and audibleRangeOf(car)
	if audibleRange then
		local distance = listener.position:Distance(position)
		car.rangeGain = math.Clamp((audibleRange - distance) / (audibleRange * RANGE_FADE), 0, 1)
		car.outOfRange = distance > audibleRange or (car.outOfRange and distance > audibleRange * RANGE_BACK) or false
	else
		car.rangeGain, car.outOfRange = 1, false
	end
	-- past the nearest audio_engine_maxcars: fades out, then silent like a car out of range (see rankCars)
	car.budgetGain = approach(car.budgetGain or 1, car.overBudget and not isOwnCar and 0 or 1, deltaTime / BUDGET_FADE)
	car.rangeGain = car.rangeGain * car.budgetGain
	car.outOfRange = car.outOfRange or car.budgetGain <= 0
	if car.outOfRange and not car.silencedByRange then stopAll(car) end
	car.silencedByRange = car.outOfRange

	-- its sounds (baked files): loaded only once someone can hear the car
	if not car.outOfRange then
		local bank = Bank.Get(config, car.stockConfig)
		if bank and bank ~= car.bank then
			stopAll(car)
			car.bank = bank
		end
	end
	-- the shared bank loaded (the content mounted after joining): start over on it
	Bank.GetEnv()
	if Bank.env ~= car.envBank then
		if car.envBank then stopAll(car) end
		car.envBank = Bank.env
	end

	-- engine switched on / off by the server
	local engineOn = entity:GetNW2Bool("audio_on", false)
	if engineOn ~= car.lastEngineOn then
		local oneShotVolume = settings.volume * (config.volume or 1) * (config.engineVolume or 1) * (car.passbyGain or 1) * car.rangeGain
		if engineOn then
			local sinceStarted = CurTime() - entity:GetNW2Float("audio_on_t", 0)
			if car.firstUpdate or sinceStarted > 2 then
				Drivetrain.SkipStart(engineState, config)
				car.loopGain = 1
			else
				Drivetrain.Start(engineState, entity:GetNW2Bool("audio_emo", false))
				car.loopGain = 0
				if config.electric then
					car.chimeAtReady = true
					if not car.outOfRange then playPowerUp(car, oneShotVolume) end
				end
				if car.bank and car.bank.ready and not car.outOfRange then
					local startSound = engineState.emotion and car.bank.startEmo or car.bank.start
					playOneShot(car, "start", startSound.name, oneShotVolume, 100, startSound.fadeAt, startSound.dur)
				end
			end
		else
			if not car.firstUpdate and not cameBackFromDormancy and engineState.rpm > 100 and car.bank and car.bank.ready and not car.outOfRange then
				local pitch = math.Clamp(100 * engineState.rpm / config.idle, 70, 160)
				playOneShot(car, "stop", car.bank.stop.name, oneShotVolume, pitch, 0, car.bank.stop.dur)
			end
			Drivetrain.Stop(engineState)
			car.chimeAtReady = nil
			if car.powerUpPatch then car.powerUpPatch:FadeOut(0.1); car.powerUpPatch = nil end
			if car.firstUpdate or cameBackFromDormancy then engineState.rpm = 0 end
		end
		car.lastEngineOn = engineOn
	end
	car.firstUpdate = false

	-- speed along the nose
	local noseDirection = car.worldNoseDirection or Vector()
	car.worldNoseDirection = noseDirection
	noseDirection:Set(localForward(car))
	noseDirection:Rotate(entity:GetAngles())
	sampleSpeed(car, noseDirection)
	car.speedAlongNose = car.speedAlongNose + (car.measuredSpeedAlongNose - car.speedAlongNose) * min(1, deltaTime * 10)
	-- driving it but watching from a camera, you hear it from outside like anyone else
	local listenerInside = isOwnCar and GetViewEntity() == player
	car.listenerInside = listenerInside
	if not car.outOfRange then
		dopplerFactor(car, deltaTime, listenerInside)
		car.passbyGain = proximityGain(car, listenerInside, noseDirection)
	end

	-- the gearbox follows the wheels, and in a slide they still roll at the car's full speed: the
	-- speed along the nose collapsed as the car went sideways, the revs plunged and shot back up
	-- as it straightened (a cartoon "weee-ooo"). Full speed, signed by the nose, unless it has
	-- turned mostly backwards or sideways (a spin)
	local flatSpeed = car.flatSpeed
	local driveSpeed = car.speedAlongNose
	if flatSpeed > 2 and abs(car.speedAlongNose) > flatSpeed * 0.3 then driveSpeed = (car.speedAlongNose >= 0 and 1 or -1) * flatSpeed end
	-- no car really changes speed faster than SPEED_SLEW: what's left of a bump stops here
	car.driveSpeed = car.driveSpeed and approach(car.driveSpeed, car.driveSpeed + (driveSpeed - car.driveSpeed) * min(1, deltaTime * 10), deltaTime * SPEED_SLEW) or driveSpeed

	local forwardHeld, backwardHeld, handbrakeHeld, steeringHeld, holdingSpeedLimit = readInputs(car)
	local controls = car.controls or {}
	car.controls = controls
	controls.forward = forwardHeld
	controls.backward = backwardHeld
	controls.handbrake = handbrakeHeld
	controls.steering = steeringHeld
	controls.speed = car.driveSpeed
	controls.holdingSpeedLimit = holdingSpeedLimit
	-- a resting car's longer step goes in slices of at most DRIVETRAIN_SLICE: in one step the idle control
	-- overshot (the revs swung 640-760 at 0.1 s steps). A frame's step (up to 0.05 s) is left whole,
	-- as it always was. (Each step clears its events: one from any slice counts)
	local sliceCount = deltaTime > 0.05 and math.ceil(deltaTime / DRIVETRAIN_SLICE - 1e-6) or 1
	if sliceCount <= 1 then
		Drivetrain.Step(engineState, config, deltaTime, controls)
	else
		local limiterEvent, blowOffEvent = false, nil
		for _ = 1, sliceCount do
			Drivetrain.Step(engineState, config, deltaTime / sliceCount, controls)
			limiterEvent, blowOffEvent = limiterEvent or engineState.limiterEvent, blowOffEvent or engineState.blowOffEvent
		end
		engineState.limiterEvent, engineState.blowOffEvent = limiterEvent, blowOffEvent
	end
	-- an electric car just became ready to drive: the chime, if you sit in it
	if car.chimeAtReady and engineState.phase == "run" then
		car.chimeAtReady = nil
		if engineState.on and isOwnCar then playIgnitionChime(car) end
	end

	updateRoom(car, deltaTime)
	local now = RealTime()
	car.reviveCheckDue = now >= car.nextReviveCheck
	if car.reviveCheckDue then car.nextReviveCheck, car.keepAliveLow = now + 1, not car.keepAliveLow end
	if not car.outOfRange then updateSound(car, deltaTime) end

	-- the model's own dashboard tach needle follows the revs. Cars whose wings/vents also hang off
	-- that pose (AudioEngine.GAUGE_PARTS) follow the position the server picks from speed (sv_engine.lua)
	-- instead, glided here so they move smoothly between its updates
	if config.gaugeParts then
		local targetWingPose = entity:GetNW2Float("audio_wing", config.gaugeParts[1])
		car.wingPose = car.wingPose and approach(car.wingPose, targetWingPose, deltaTime * AudioEngine.WING_RATE) or targetWingPose
		car.wingMoving = car.wingPose ~= targetWingPose
		entity.audioGaugePose = car.wingPose
	else
		local gaugeMaxRpm = math.ceil((config.redline + 500) / 1000) * 1000
		entity.audioGaugePose = math.Clamp(engineState.rpm / gaugeMaxRpm, 0, 1)
	end
	guageOverride(entity)

	updateRestState(car, isOwnCar, forwardHeld or backwardHeld or handbrakeHeld or steeringHeld)
	if car.outOfRange then car.restState = "far" end   -- (for audio_engine_perf_snapshot)
end

-- something a resting car must hear about now, not at its next look
local function needsUpdateNow(car, entity)
	return entity:IsDormant() ~= (car.dormant or false)
		or entity:GetNW2Bool("audio_on", false) ~= car.lastEngineOn
		or entity:GetNW2Int("audio_in", 0) ~= 0
end

--[[
	The sound budget. The game mixes only so many sounds at once for everything (a few hundred
	channels, the siren's and the game's own included), and a car holds several loops: ~6 driving,
	up to ~16 for a moment while its revs sweep through the bands. 40 cars setting off together
	asked for far more than that, and sirens and the game's own sounds went missing. So only the
	nearest audio_engine_maxcars cars with something to play are heard; one further out fades over
	BUDGET_FADE and goes silent until it's among the nearest again (BUDGET_MARGIN places of slack, so
	two cars at the edge don't take turns). In a crowd that big the far ones are drowned out anyway.
]]
local nextBudget = 0
local ranked = {}
local function nearerCar(first, second) return first.budgetDistance < second.budgetDistance end

local function rankCars()
	if settings.maxCars <= 0 or not listener.valid then
		for _, car in pairs(cars) do car.overBudget = false end
		return
	end
	table.Empty(ranked)
	for entity, car in pairs(cars) do
		-- (asleep and dormant cars play nothing: they don't take a place)
		if IsValid(entity) and not car.dormant and (car.engineState.on or anyActive(car)) then
			car.budgetDistance = listener.position:DistToSqr(entity:GetPos())
			ranked[#ranked + 1] = car
		else
			car.overBudget = false
		end
	end
	table.sort(ranked, nearerCar)
	for rank, car in ipairs(ranked) do
		if car.overBudget then
			-- (at least the nearest place: with maxcars 1 or 2 the margin left none, and a car never came back)
			car.overBudget = rank > max(1, settings.maxCars - BUDGET_MARGIN)
		else
			car.overBudget = rank > settings.maxCars
		end
	end
end

---------------------------------------------------------------------------
-- tracking
---------------------------------------------------------------------------
local nextVehicleScan = 0
-- one car's error must not stop the others: the loop below went no further than the failing car,
-- every frame (and the tunnel probe after it). Printed once per car
local function updateCarSafely(car, stepTime)
	local succeeded, message = pcall(updateCar, car, stepTime)
	if not succeeded and not car.errorPrinted then
		car.errorPrinted = true
		ErrorNoHalt("[audio_engine] car " .. tostring(car.entity) .. ": " .. tostring(message) .. "\n")
	end
end
hook.Add("Think", "audio_engine_cars", function()
	local now = RealTime()
	if now >= nextVehicleScan then
		nextVehicleScan = now + 0.5
		for _, entity in ipairs(ents.FindByClass("prop_vehicle_jeep*")) do
			if not cars[entity] then
				local carConfig = AudioEngine.GetCarConfig(entity)
				if carConfig then cars[entity] = newCar(entity, carConfig) end
			end
		end
	end

	local deltaTime = min(FrameTime(), 0.05)
	if deltaTime > 0 then
		readSettings()
		updateListener(deltaTime)
	end
	if now >= nextBudget then
		nextBudget = now + BUDGET_EVERY
		rankCars()
	end
	-- AudioEngine.PerfCar(ent, seconds): set only while the debug module's profiler runs (audio_engine_perf)
	local perfCallback = AudioEngine.PerfCar
	for entity, car in pairs(cars) do
		if not IsValid(entity) then
			stopAll(car)
			cars[entity] = nil
		elseif deltaTime > 0 and (not car.nextUpdateTime or now >= car.nextUpdateTime or needsUpdateNow(car, entity)) then
			-- a resting car (rest()) is stepped over the time since its last look
			local stepTime = car.nextUpdateTime and car.lastUpdateTime and math.Clamp(now - car.lastUpdateTime, deltaTime, SLEEP_STEP) or deltaTime
			car.lastUpdateTime = now
			if perfCallback then
				local startTime = SysTime()
				updateCarSafely(car, stepTime)
				perfCallback(entity, SysTime() - startTime)
			else
				updateCarSafely(car, stepTime)
			end
		end
	end
	if deltaTime > 0 then probeTunnels(deltaTime) end
end)

-- the start key, read here and sent as a console command: the server's PlayerButtonDown rides on
-- the usercmds, so now and then a press never reached it and the car stayed off
-- key name -> KEY_ code, looked up once per name (a string built and looked up every frame otherwise)
local keyCodes = {}
local function keyCodeOf(keyName)
	local keyCode = keyCodes[keyName]
	if keyCode == nil then
		keyCode = _G["KEY_" .. string.upper(keyName)] or false
		keyCodes[keyName] = keyCode
	end
	return keyCode or nil
end
local startKeyHeld = false
hook.Add("Think", "audio_engine_startkey", function()
	local keyCode = keyCodeOf(startKeyConVar:GetString())
	local isDown = keyCode ~= nil and input.IsKeyDown(keyCode)
	local pressed = isDown and not startKeyHeld
	startKeyHeld = isDown
	if not pressed then return end
	local player = LocalPlayer()
	if not IsValid(player) or not IsValid(player:GetVehicle()) or player:IsTyping() then return end
	if gui.IsGameUIVisible() or IsValid(vgui.GetKeyboardFocus()) then return end
	RunConsoleCommand("audio_engine_toggle")
end)

-- (fullUpdate: the game "removes" every entity on a full update, after packet loss for one, but they
-- stay: dropping them cut every car's sound, which came back at idle in neutral)
hook.Add("EntityRemoved", "audio_engine_cars", function(entity, fullUpdate)
	if fullUpdate then return end
	local car = cars[entity]
	if car then
		stopAll(car)
		cars[entity] = nil
	end
end)

-- for the HUD
function AudioEngine.GetClientCar(entity)
	return cars[entity]
end

--[[
	stopsound (the console command) kills every channel the game plays, but a CSoundPatch keeps its
	own "playing" flag (Source's soundenvelope: IsPlaying() is that flag, only Stop() clears it), so
	the once-a-second revive never saw the loops were gone and the cars stayed silent. Lua isn't told
	when stopsound runs: it's caught from a key bound to it (PlayerBindPress), and
	audio_engine_restart_sounds does the same by hand. Every car's sounds are stopped and its groups
	start again on its next update (a short fade in). Other modules (siren, horn) restart theirs on
	the audio_engine/restart-sounds hook.
]]
-- (the banks are baked WAV files: they play again at once)
local function restartEngineSounds()
	for _, car in pairs(cars) do stopAll(car) end
end
function AudioEngine.RestartSounds()
	restartEngineSounds()
	hook.Run("audio_engine/restart-sounds")
end

-- "clean up everything" (game.CleanUpMap) stops the cars' loops as stopsound does (and leaves the
-- siren's generated tones silent: the user); unlike stopsound it's announced, so everything restarts at once.
-- The siren and horn modules hook it themselves (each works without the engine)
hook.Add("PostCleanupMap", "audio_engine_restart", restartEngineSounds)

concommand.Add("audio_engine_restart_sounds", function() AudioEngine.RestartSounds() end, nil,
	"Start every car sound again (after stopsound)")

-- (a moment later: the bind's stopsound runs after this hook)
hook.Add("PlayerBindPress", "audio_engine_stopsound", function(_, bind, pressed)
	if pressed and string.find(bind, "stopsound", 1, true) then timer.Simple(0.1, AudioEngine.RestartSounds) end
end)
