--[[
	Police siren settings. Edit them in dev/siren_studio.html and paste its export over this file.

	volume       playback volume of every tone, 0..1 (x the tone's own level)
	soundLevel   Source sound level in dB: how far it carries. The cars' engines play at 85, high-powered
	             ones at 92: a few dB over the car's own keeps the siren heard first, but not much further
	soundLevels  the same per car model, for cars whose engine is louder (lower-case model path)
	distance     the siren's own fade with distance, on top of the game's: full volume up to `full` m, falling
	             evenly to `volume` at `at` m and on (the game's alone hardly told how far a siren was)
	street       the street around the siren, built into its sound: `level` of the reflections (the asphalt's
	             bounce, then the buildings' echoes, duller and later; 0 = dry) and the street's `size`
	             (x their delays: 1 = a town street, 2 = wide open, 0.5 = a narrow lane)
	air          wind and air turbulence: a slow random waver in a distant siren's loudness, `depth` dB at `at` m
	             (none up close, growing with distance, at most twice that), about `rate` times a second
	doppler      Doppler pitch shift of passing cars: 0 = off, 1 = real, 0.5 = half (capped at +4 / -5 semitones).
	             Each player scales it with audio_engine_police_doppler (1 = this)
	attack       seconds a tone takes to fade in when it starts
	release      seconds it takes to fade out when it stops or changes
	stopPitch    pitch it falls to while fading out (1 = none, 0.6 = winds down like a motor siren)
	pitch        overall pitch of every tone
	sampleRate   44100 or 22050
	lightTones   the tone each light mode starts: [1] = CODE 2, [2] = CODE 3 ("" = none)
	cycle        the tones the tone key steps through, in order (then off, then the first again)
	honkTone     the tone the car horn's key plays while the siren sounds, instead of the horn (as a real
	             siren's horn override; "" = the horn honks as ever). Lights alone (no tone): the horn
	schemes      lightTones, cycle and honkTone for the other light schemes (the lights' NW2
	             audio_lightscheme: fire, medical); a police car, or any scheme not listed, uses the ones above
	cabin        inside the car (driver and passengers): volume x this, muffled above `muffle` Hz
	keys         default keys (players can rebind: police_siren_tonekey)

	tones[id]
	  name       shown in the studio
	  level      the tone's own volume, 0..1
	  pattern    the pitch over one loop, a list of points. Each glides from the previous point
	             (the last one before the first) to f (Hz) in `glide` s, shaped by `curve`
	             (1 = even, below 1 = fast at first, above 1 = slow at first), then holds `hold` s
	  logGlide   glide in musical steps (true) or in Hz (false)
	  harmonics  level of harmonic 1, 2, 3...: the tone colour (1, 0, 0.33, 0, 0.2... = square)
	  voice2     a second tone: on, semitones above the first, cents of detune, level,
	             offset = how far along the pattern it runs (0..1 of the loop)
	  vibrato    rate (Hz) and depth (cents) of a pitch wobble
	  tremolo    rate (Hz) and depth (0..1) of a volume wobble
	  speaker    highpass / lowpass (Hz), drive (0 = clean, more = a harsher driver),
	             resonance (Hz), resonanceQ, resonanceGain (dB): the horn speaker's peak
]]
POLICE_SIREN = POLICE_SIREN or {}

POLICE_SIREN.CONFIG = {
	volume = 0.75,
	soundLevel = 85,
	soundLevels = {
		["models/tdmcars/cayenne.mdl"] = 89,
		["models/tdmcars/sl65amg.mdl"] = 92,
	},
	distance = { full = 20, at = 150, volume = 0.4 },
	street = { level = 0.35, size = 1 },
	air = { depth = 2, at = 150, rate = 0.5 },
	doppler = 0.375,
	attack = 0.05,
	release = 0.08,
	stopPitch = 1,
	pitch = 1,
	sampleRate = 44100,
	lightTones = { "", "wail" },
	cycle = { "wail", "yelp" },
	honkTone = "phaser",
	schemes = {
		fire = { lightTones = { "", "firewail" }, cycle = { "firewail", "fireyelp" }, honkTone = "firephaser" },
		medical = { lightTones = { "", "emswail" }, cycle = { "emswail", "hilo" }, honkTone = "emsyelp" },
	},
	cabin = { volume = 0.35, muffle = 1400 },
	keys = { tone = "q" },
	tones = {
		wail = {
			name = "Wail",
			level = 1,
			pattern = {
				{ f = 1190, glide = 1.5, hold = 0.05, curve = 0.25 },
				{ f = 613, glide = 3.15, hold = 0, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.055, 0.082, 0.021, 0.024, 0.008, 0.008, 0.002, 0.002 },
			voice2 = { on = false, semitones = 0, cents = 6, level = 0.6, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 300, lowpass = 8000, drive = 0, resonance = 1000, resonanceQ = 1, resonanceGain = 0 },
		},
		yelp = {
			name = "Yelp",
			level = 1,
			pattern = {
				{ f = 1190, glide = 0.15, hold = 0, curve = 0.5 },
				{ f = 613, glide = 0.18, hold = 0, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.055, 0.082, 0.021, 0.024, 0.008, 0.008, 0.002, 0.002 },
			voice2 = { on = false, semitones = 0, cents = 6, level = 0.6, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 300, lowpass = 8000, drive = 0, resonance = 1000, resonanceQ = 1, resonanceGain = 0 },
		},
		phaser = {
			name = "Phaser",
			level = 0.9,
			pattern = {
				{ f = 1190, glide = 0.045, hold = 0, curve = 0.6 },
				{ f = 613, glide = 0.055, hold = 0, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.055, 0.082, 0.021, 0.024, 0.008, 0.008, 0.002, 0.002 },
			voice2 = { on = false, semitones = 0, cents = 6, level = 0.6, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 300, lowpass = 8000, drive = 0, resonance = 1000, resonanceQ = 1, resonanceGain = 0 },
		},
		hilo = {
			name = "Hi-lo",
			level = 0.9,
			pattern = {
				{ f = 960, glide = 0.01, hold = 0.45, curve = 1 },
				{ f = 770, glide = 0.01, hold = 0.45, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.055, 0.082, 0.021, 0.024, 0.008, 0.008, 0.002, 0.002 },
			voice2 = { on = false, semitones = 0, cents = 6, level = 0.6, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 300, lowpass = 8000, drive = 0, resonance = 1000, resonanceQ = 1, resonanceGain = 0 },
		},
		firewail = {
			name = "Fire wail",
			level = 0.9,
			pattern = {
				{ f = 900, glide = 1.9277, hold = 0.0857, curve = 0.275 },
				{ f = 560, glide = 1.8851, hold = 0, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.0881, 0.1123, 0.0222, 0.0406, 0.0099, 0.0208, 0.0056, 0.0126, 0.0036, 0.0085, 0.0025, 0.0061, 0.0018, 0.0046, 0.0014 },
			voice2 = { on = false, semitones = 0, cents = 6, level = 0.6, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 303, lowpass = 8482, drive = 0.758, resonance = 1315, resonanceQ = 1, resonanceGain = 3 },
		},
		fireyelp = {
			name = "Fire yelp",
			level = 0.9,
			pattern = {
				{ f = 1200, glide = 0.16, hold = 0, curve = 0.5 },
				{ f = 560, glide = 0.18, hold = 0, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.05, 0.2, 0.03, 0.1, 0.02, 0.06, 0.01, 0.04 },
			voice2 = { on = false, semitones = 0, cents = 6, level = 0.6, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 250, lowpass = 6500, drive = 0.6, resonance = 1200, resonanceQ = 1.2, resonanceGain = 3 },
		},
		firephaser = {
			name = "Fire phaser",
			level = 0.85,
			pattern = {
				{ f = 1200, glide = 0.05, hold = 0, curve = 0.6 },
				{ f = 560, glide = 0.06, hold = 0, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.05, 0.2, 0.03, 0.1, 0.02, 0.06, 0.01, 0.04 },
			voice2 = { on = false, semitones = 0, cents = 6, level = 0.6, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 250, lowpass = 6500, drive = 0.6, resonance = 1200, resonanceQ = 1.2, resonanceGain = 3 },
		},
		emswail = {
			name = "EMS wail",
			level = 1,
			pattern = {
				{ f = 1372.7, glide = 1.3879, hold = 0.0417, curve = 0.3506 },
				{ f = 686.59, glide = 1.3571, hold = 0, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.0596, 0.0351, 0.0072, 0.0074, 0.0021, 0.0027, 0.0009, 0.0012, 0, 0.0007 },
			voice2 = { on = false, semitones = 0, cents = 4.4, level = 0.7, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 350, lowpass = 3911, drive = 0.003, resonance = 1000, resonanceQ = 1, resonanceGain = 0 },
		},
		emsyelp = {
			name = "EMS yelp",
			level = 1,
			pattern = {
				{ f = 1480, glide = 0.1407, hold = 0, curve = 0.6132 },
				{ f = 720, glide = 0.1636, hold = 0, curve = 1 },
			},
			logGlide = true,
			harmonics = { 1, 0.0693, 0.0452, 0.0098, 0.0107, 0.0031, 0.0041, 0.0014, 0.002, 0.0007, 0.0012, 0, 0.0007 },
			voice2 = { on = false, semitones = 0, cents = 6, level = 0.6, offset = 0 },
			vibrato = { rate = 0, depth = 0 },
			tremolo = { rate = 0, depth = 0 },
			speaker = { highpass = 350, lowpass = 4624, drive = 0, resonance = 1000, resonanceQ = 1, resonanceGain = 0 },
		},
	},
}
