/*
  Offline drive demo: the addon's real drivetrain (sh_drivetrain.lua, fitted gears from
  sh_presets.lua) runs a scripted drive, and the car's baked WAVs are mixed the way cl_engine.lua
  plays them (log-spaced band cross-fade with pitch, on/off throttle layers, limiter loop, turbo
  whistle and blow-off, supercharger whine, road and wind, start-up one-shot, backfires).
  The car's speed comes from the gear spacing's acceleration model (E.GearAccel), not Source.
  Heard from the driver's seat: no Doppler, pass-by or headroom.

    node dev/drive_demo/render.js "Audi S5" "Volvo S60" ...   -> dev/drive_demo/out/<car>.wav

  DRIVE=pops: blips in neutral, then lifts in gear; POPLOG=1 prints each trigger and pop. The backfires
  mirror cl_engine's controller with its own AudioEngine.BACKFIRE values (read from cl_engine.lua), the
  near files (BF_VARIANT=cabin / mid / far: that version; cabin also BACKFIRE.cabinDb down); not mirrored:
  the headroom, the exhaust position, the light.
  AE_SOUND=<dir> plays a test bake instead (bake.js --out <dir> --only ...: its WAVs and its
  <dir>/cl_baked.lua; the env bank stays the addon's); AE_OUT=<dir> writes there.
*/
const fs = require('fs'), path = require('path')
const { LuaFactory } = require(path.resolve(__dirname, '../baker/node_modules/wasmoon'))
const ADDON = path.resolve(__dirname, '../..'), LUA = path.join(ADDON, 'lua/audio_engine')
// cl_engine's AudioEngine.BACKFIRE table, run as Lua below (kept in step with the game by reading it)
const BACKFIRE_LUA = (fs.readFileSync(path.join(ADDON, 'lua/audio_engine/cl_engine.lua'), 'utf8').match(/\nAudioEngine\.BACKFIRE = \{[\s\S]*?\n\}/) || [''])[0]
const BF_VARIANT = process.env.BF_VARIANT || 'near'
const OUT = process.env.AE_OUT || path.join(__dirname, 'out'); fs.mkdirSync(OUT, { recursive: true })
const SOUND = process.env.AE_SOUND || path.join(ADDON, 'sound/audio_engine')
const SR = 44100, FPS = 60
// electric motors play at this share of their banks in game (cl_engine.lua)
const CL_ENGINE = fs.readFileSync(path.join(LUA, 'cl_engine.lua'), 'utf8')
const EV_VOLUME = +(CL_ENGINE.match(/AudioEngine\.EV_VOLUME = ([\d.]+)/) || [0, 1])[1]
const EV_HUM_VOLUME = +(CL_ENGINE.match(/AudioEngine\.EV_HUM_VOLUME = ([\d.]+)/) || [0, 1])[1]
const EV_HUM_MOVING_GAIN = +(CL_ENGINE.match(/AudioEngine\.EV_HUM_MOVING_GAIN = ([\d.]+)/) || [0, 1])[1]
const EV_HUM_FULL_MPH = +(CL_ENGINE.match(/AudioEngine\.EV_HUM_FULL_MPH = ([\d.]+)/) || [0, 30])[1]
// cl_engine's BAND_CROSSFADE_WIDTH (CROSSFADE_WIDTH=1: the old whole-gap fade)
const CROSSFADE_WIDTH = +(process.env.CROSSFADE_WIDTH || (CL_ENGINE.match(/local BAND_CROSSFADE_WIDTH = ([\d.]+)/) || [0, 1])[1])
const crossfadeShare = (x) => Math.min(1, Math.max(0, (x - 0.5) / CROSSFADE_WIDTH + 0.5))
const EV_HUM_GONE_MPH = +(CL_ENGINE.match(/AudioEngine\.EV_HUM_GONE_MPH = ([\d.]+)/) || [0, 35])[1]

function readWav(f) {
  const b = fs.readFileSync(f); let o = 12, sr = 44100, ch = 1, bits = 16, data
  while (o < b.length) { const id = b.toString('ascii', o, o + 4), n = b.readUInt32LE(o + 4)
    if (id === 'fmt ') { ch = b.readUInt16LE(o + 10); sr = b.readUInt32LE(o + 12); bits = b.readUInt16LE(o + 22) }
    if (id === 'data') data = b.subarray(o + 8, o + 8 + n)
    o += 8 + n + (n & 1) }
  const len = data.length / (bits / 8) / ch, s = new Float32Array(len)
  for (let i = 0; i < len; i++) s[i] = bits === 16 ? data.readInt16LE(i * 2 * ch) / 32768 : (data[i * ch] - 128) / 128
  return { s, sr }
}
function writeWav(f, x) {
  const b = Buffer.alloc(44 + x.length * 2)
  b.write('RIFF', 0); b.writeUInt32LE(36 + x.length * 2, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16)
  b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22); b.writeUInt32LE(SR, 24); b.writeUInt32LE(SR * 2, 28)
  b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34); b.write('data', 36); b.writeUInt32LE(x.length * 2, 40)
  for (let i = 0; i < x.length; i++) b.writeInt16LE(Math.round(Math.max(-1, Math.min(1, x[i])) * 32767), 44 + i * 2)
  fs.writeFileSync(f, b)
}

const LUA_DRIVE = `
local E, DT = AUDIO_ENGINE, AUDIO_ENGINE.Drivetrain
local name = CAR_NAME
local SPAM = DRIVE_SPAM
local POPS = DRIVE_POPS
local m = E.CAR_MODELS[name]; local car = m and E.Cars[m[1]]
if not car then __result("ERR no car " .. name) return end
local p = PHYS[m[2]]
local c = {} for k, v in pairs(car) do c[k] = v end
c.topSpeed = math.min(400, math.max(40, math.floor(p.mph * 1.609344 / 5 + 0.5) * 5))
c.powerKg = math.floor(p.hp * 745.7 / p.mass + 0.5)
local cfg = E.ResolveProfile(c)
local bk = E.BAKED[cfg.soundKey] or (cfg.familyKey and E.BAKED[E.BAKED_FAMILY[cfg.familyKey] or ""])
if not bk then __result("ERR no baked bank") return end
local st = DT.New(); DT.Start(st, cfg.emotionStart)
local dt, t, v, out = 1 / ${FPS}, 0, 0, {}
local vmax = cfg.topSpeed / 3.6
-- the drive: start-up, idle, full throttle to ~93% of top speed (at most 26 s), lift and coast, brake to a stop, idle
local stage, stageT, pullT = "start", 0, 0
while t < 60 do
	local inp = { speed = v }
	if stage == "start" then if st.phase == "run" then stageT = stageT + dt end if stageT > 1.2 then stage, stageT = SPAM and "spam" or POPS and "blips" or "pull", 0 end
	elseif stage == "spam" then
		-- DRIVE=spam: W and Space mashed at a standstill for 6 s, each toggled every SPAM_W / SPAM_SPACE
		-- seconds (env; 0 = held; defaults 0.12 / 0.2)
		stageT = stageT + dt
		inp.forward = SPAM_W <= 0 or math.floor(stageT / SPAM_W) % 2 == 0
		inp.handbrake = SPAM_SPACE <= 0 or math.floor(stageT / SPAM_SPACE) % 2 == 0
		if stageT > 6 then stage, stageT = "idle", 0 end
	elseif stage == "blips" then
		-- DRIVE=pops: four blips in neutral (Space held, W for 0.7 s of every 2.4 s), then three lifts in
		-- gear (pull until 0.7 x redline in 2nd or higher, after any shift, coast 2.5 s), then the usual coast and brake
		stageT = stageT + dt; inp.handbrake = true; inp.forward = stageT > 0.6 and (stageT - 0.6) % 2.4 < 0.7
		if stageT > 10.2 then stage, stageT, POP_LIFTS = "lifts", 0, 0 end
	elseif stage == "lifts" then stageT = stageT + dt
		if LIFTING then if stageT > 2.5 then LIFTING, stageT = false, 0 end
		else inp.forward = true; PULL_T = (PULL_T or 0) + dt
			if PULL_T > 0.6 and st.gear >= 2 and st.shiftTimer <= 0 and st.rpm > cfg.redline * 0.7 then LIFTING, stageT, POP_LIFTS, PULL_T = true, 0, POP_LIFTS + 1, 0 end end
		if POP_LIFTS >= 3 and not LIFTING then stage, stageT = "coast", 0 end
	elseif stage == "pull" then inp.forward = true; pullT = pullT + dt
		if v > vmax * 0.93 or pullT > 26 then stage, stageT = "coast", 0 end
	elseif stage == "coast" then stageT = stageT + dt; if stageT > 3 then stage, stageT = "brake", 0 end
	elseif stage == "brake" then inp.backward = v > 0.3; if v < 0.05 then stage, stageT = "idle", 0 end
	elseif stage == "idle" then stageT = stageT + dt; if stageT > 2 then break end end
	DT.Step(st, cfg, dt, inp)
	local drive = st.phase == "run" and st.on
	if inp.handbrake then v = math.max(0, v - 6 * dt)
	elseif inp.forward and drive then v = v + E.GearAccel(v, vmax, cfg.powerKg) * dt * (st.shiftTimer > 0 and 0.3 or 1)
	elseif inp.backward then v = math.max(0, v - 7 * dt)
	else v = math.max(0, v - (0.4 + 0.0006 * v * v) * dt) end
	local limTarget = (drive and st.gear == 0 and st.limiterHoldTimer > 0 and st.lastPedal and st.rpm > cfg.redline * 0.9) and 1 or 0
	out[#out + 1] = string.format("%.1f,%.3f,%d,%.3f,%d,%.3f,%.3f,%d,%.3f,%d,%.3f,%d", st.rpm, st.soundThrottle, st.gear, v, limTarget,
		st.boost or 0, st.blowOffEvent or 0, (st.phase == "run") and 1 or 0, st.fuelCut and 1 or 0,
		(st.shiftTimer > 0 and st.shiftDirection == 1) and 1 or 0, st.throttle, st.limiterHoldTimer > 0 and 1 or 0)
	t = t + dt
end
local L = {} for i, r in ipairs(bk.layers) do L[i] = r end
local tr = {} for i, r in ipairs(bk.trims or {}) do tr[i] = r end
local se = {} for fk, s in pairs(bk.startEmoAt or {}) do se[#se + 1] = fk .. ":" .. s.fadeAt .. ":" .. s.dur end
local ends, K = {}, 60 / (2 * math.pi * cfg.wheelRadius)
for i, g in ipairs(cfg.gears) do ends[i] = string.format("%.0f", cfg.redline / (K * g * cfg.final) * 3.6) end
__result(table.concat({ bk.dir, table.concat(L, " "), table.concat(tr, " "), bk.limiter or cfg.redline, cfg.redline,
	bk.start.fadeAt, bk.start.dur, bk.startEmo and bk.startEmo.fadeAt or 0, bk.startEmo and bk.startEmo.dur or 0, table.concat(se, " "),
	cfg.emotionStart and 1 or 0, string.format("%.0f", DT.EmotionFlare(cfg)), cfg.turbo and 1 or 0, cfg.profile.bov and 1 or 0,
	cfg.supercharger or "", cfg.scPitch or 1, cfg.profile.pops or 0, bk.pops or 0, cfg.volume or 1, cfg.topSpeed, table.concat(ends, "/"),
	cfg.engineName, cfg.electric and 1 or 0, cfg.antiLag and 1 or 0, E.BAKED_BACKFIRE and E.BAKED_BACKFIRE.gain[bk.dir] or 1, table.concat(out, ";") }, "|"))
`

;(async () => {
  const L = await new LuaFactory().createEngine(); let res = ''; L.global.set('__result', v => { res = v })
  await L.doString(`math.Clamp=function(x,a,b) return math.max(a,math.min(b,x)) end
    IsValid=function(e) return e~=nil end; ErrorNoHalt=print; Vector=function(x,y,z) return {x=x,y=y,z=z} end; CLIENT=true; SERVER=false; table.Copy=function(t) local r={} for k,v in pairs(t) do r[k]=v end return r end
    AUDIO_ENGINE={}; local E=AUDIO_ENGINE; E.Cars={}; function E.RegisterCar(m,c) c.model=m; E.Cars[m]=c; return c end`)
  for (const f of ['sh_presets.lua', 'sh_drivetrain.lua', 'sh_carlist.lua', 'cl_baked.lua'])
    await L.doString(fs.readFileSync(f === 'cl_baked.lua' && process.env.AE_SOUND ? path.join(SOUND, f) : path.join(LUA, f), 'utf8'))
  const phys = fs.readFileSync(path.join(LUA, 'sv_perp_physics.lua'), 'utf8'); let pl = 'PHYS={}\n'
  for (const b of phys.split('\n\t["').slice(1)) { const s = b.split('"]')[0], g = k => { const m = b.match(new RegExp(k + ' = ([\\d.]+)')); return m ? +m[1] : 0 }
    pl += `PHYS[${JSON.stringify(s)}]={hp=${g('horsepower')},mph=${g('maxspeed')},mass=${g('massoverride') || 1500}}\n` }
  await L.doString(pl)
  // the backfire values, as JSON (numbers, booleans and lists of numbers)
  await L.doString(`local AudioEngine = AUDIO_ENGINE ${BACKFIRE_LUA}
    local parts = {}
    for k, v in pairs(AudioEngine.BACKFIRE or {}) do
      parts[#parts + 1] = string.format("%q:", k) .. (type(v) == "table" and "[" .. table.concat(v, ",") .. "]" or tostring(v))
    end
    __result("{" .. table.concat(parts, ",") .. "}")`)
  const B = JSON.parse(res)
  if (!B.gap) throw new Error('AudioEngine.BACKFIRE not found in cl_engine.lua')
  const BF_DIR = path.join(ADDON, 'sound/audio_engine/backfire'), BF_STEM = { near: 'pop', mid: 'mid', far: 'far', cabin: 'cabin' }[BF_VARIANT]
  const env = path.join(ADDON, 'sound/audio_engine', (fs.readdirSync(path.join(ADDON, 'sound/audio_engine')).find(d => d.startsWith('env_'))))
  const cache = {}; const W = f => cache[f] || (cache[f] = readWav(f))
  for (const name of process.argv.slice(2)) {
    L.global.set('CAR_NAME', name); L.global.set('DRIVE_SPAM', process.env.DRIVE === 'spam'); L.global.set('DRIVE_POPS', process.env.DRIVE === 'pops'); L.global.set('SPAM_W', +(process.env.SPAM_W || 0.12)); L.global.set('SPAM_SPACE', +(process.env.SPAM_SPACE || 0.2)); res = ''
    await L.doString(LUA_DRIVE)
    if (res.startsWith('ERR')) { console.log(name, res); continue }
    const f = res.split('|')
    const [dir, layersS, trimsS, limRpm, redline, sFade, sDur, eFade, eDur, emoS, emo, flare, turbo, bov, sc, scPitch, pops, nPops, volume, top, ends, engine, electric, antiLag, backfireGain, framesS] = f
    const layers = layersS.split(' ').map(Number), trims = trimsS ? trimsS.split(' ').map(Number) : layers.map(() => 1)
    const frames = framesS.split(';').map(r => r.split(',').map(Number))
    const D = path.join(SOUND, dir), red = +redline
    const on = layers.map((_, i) => W(path.join(D, `b${i + 1}on.wav`))), off = layers.map((_, i) => W(path.join(D, `b${i + 1}off.wav`)))
    const lim = W(path.join(D, 'lim.wav')), road = W(path.join(env, 'road.wav')), wind = W(path.join(env, 'wind.wav')), turboW = W(path.join(env, 'turbo.wav'))
    // the start-up one-shot: the emotion start's closest flare variant
    let startF = path.join(D, 'start.wav'), fadeAt = +sFade, sdur = +sDur
    if (+emo) { startF = path.join(D, 'starte.wav'); fadeAt = +eFade; sdur = +eDur
      let best = null; for (const s of emoS ? emoS.split(' ') : []) { const [fk, fa, du] = s.split(':').map(Number); if (!best || Math.abs(fk - flare) < Math.abs(best[0] - flare)) best = [fk, fa, du] }
      if (best && Math.abs(best[0] - flare) < Math.abs(+flare - 0)) { const p = path.join(D, `starte_${best[0]}.wav`); if (fs.existsSync(p)) { startF = p; fadeAt = best[1]; sdur = best[2] } } }
    const start = W(startF)
    const SCB = [375, 750, 1500, 3000, 6000]
    const scOn = sc ? SCB.map((_, k) => W(path.join(env, `sc_${sc}_${k + 1}.wav`))) : null, scOff = sc ? SCB.map((_, k) => W(path.join(env, `sc_${sc}_${k + 1}_off.wav`))) : null
    const popsW = []; for (let i = 1; i <= 6; i++) popsW.push(W(path.join(BF_DIR, `${BF_STEM}${i}.wav`)))
    const bangsW = []; for (let i = 1; i <= 3; i++) { const f = path.join(D, `bang${i}.wav`); if (fs.existsSync(f)) bangsW.push(W(f)) }
    let lastGear = 0, lastRpm = 0, lastPopAt = -1, antilagAt = -1, duckAt = -1, pedalHighAt = null, burst = null, readyAt = 0, bag = [], lastIndex = 0
    const N = Math.ceil(frames.length * SR / FPS) + SR, out = new Float32Array(N)
    // a voice: a loop (or one-shot) played at a pitch, its volume gliding per sample
    const voices = new Map()
    function voice(key, w, loop) { let vo = voices.get(key); if (!vo) { vo = { key, w, pos: 0, vol: 0, loop, pitch: 1 }; voices.set(key, vo) } return vo }
    // STEMS=1: the loops also go to one track each (motor / engine bands + limiter, hum, road + wind, other),
    // written next to the mix as <car>_<stem>.wav, to compare their levels
    const stems = process.env.STEMS ? { motor: new Float32Array(N), hum: new Float32Array(N), road: new Float32Array(N), other: new Float32Array(N) } : null
    const stemOf = (vo) => /^(on|off)\d|^lim$/.test(vo.key) ? 'motor' : vo.key === 'evhum' ? 'hum' : vo.key === 'road' || vo.key === 'wind' ? 'road' : 'other'
    const shots = []
    const spf = SR / FPS; let thrS = 0, limW = 0, xr = null, loopGain = 0, scThr = 0, lastThr = 0, rr = Math.random
    let seed = 7; rr = () => (seed = (seed * 16807) % 2147483647) / 2147483647
    shots.push({ w: start, pos: 0, vol: 0.9, pitch: 1 })
    if (+electric) shots.push({ w: W(path.join(env, 'evpowerup.wav')), pos: 0, vol: 0.03, pitch: 1 })   // cl_engine EV_POWERUP_VOLUME
    let chimed = !+electric   // the chime plays once the car is ready (cl_engine EV_CHIME_VOLUME)
    let tPhase = null
    for (let fi = 0; fi < frames.length; fi++) {
      const [rpm0, sThr, gear, v, limT, boost, bovE, run, cut, upshifting, pedal, limiting] = frames[fi]; const dt = 1 / FPS, t = fi * dt
      const rpm = Math.max(rpm0, 50)
      if (!chimed && +run) { chimed = true; shots.push({ w: W(path.join(env, 'evchime.wav')), pos: 0, vol: 0.3, pitch: 1, at: fi }) }
      // loops muted until the start one-shot reaches its fade point
      const target = t < fadeAt ? 0 : 1; const rate = t < fadeAt ? 8 : 1 / Math.max(0.05, sdur - fadeAt)
      loopGain += Math.max(-rate * dt, Math.min(rate * dt, target - loopGain))
      thrS += (sThr - thrS) * Math.min(1, dt * (upshifting ? 30 : 12))   // cl_engine: faster through an upshift's cut
      limW += Math.max(-dt / 0.03, Math.min(dt / 0.06, limT - limW))
      const lr = Math.log(rpm); xr = xr == null ? lr : xr + (lr - xr) * Math.min(1, dt * 20)
      const w = new Array(layers.length).fill(0), n = layers.length
      if (Math.exp(xr) <= layers[0]) w[0] = 1; else if (Math.exp(xr) >= layers[n - 1]) w[n - 1] = 1
      else for (let i = 0; i < n - 1; i++) if (Math.exp(xr) < layers[i + 1]) { const x = crossfadeShare((xr - Math.log(layers[i])) / (Math.log(layers[i + 1]) - Math.log(layers[i]))); w[i] = Math.cos(x * Math.PI / 2); w[i + 1] = Math.sin(x * Math.PI / 2); break }
      const gBase = 0.62 * loopGain * +volume * (+electric ? EV_VOLUME : 1)
      // cl_engine's ANTILAG_DIP: the engine's loops dip 8 dB under the upshift anti-lag (0.08 s, back over 0.17 s)
      const antilagAge = t - antilagAt, dip = antilagAge < 0.08 ? 0.4 : antilagAge < 0.25 ? 1 - 0.6 * (1 - (antilagAge - 0.08) / 0.17) : 1
      // and cl_engine's backfire duck (BACKFIRE.duckDb for duckTime s)
      const g = gBase * Math.min(dip, t - duckAt < B.duckTime ? 10 ** (-B.duckDb / 20) : 1)
      for (let i = 0; i < n; i++) {
        const wi = w[i] * (1 - limW) * g * trims[i], pitch = Math.min(2.5, rpm / layers[i])
        const a = voice('on' + i, on[i], true), b = voice('off' + i, off[i], true)
        a.target = wi * thrS; b.target = wi * (1 - thrS); a.pitch = b.pitch = pitch
      }
      const lv = voice('lim', lim, true); lv.target = limW * g; lv.pitch = red / +limRpm
      const kmh = v * 3.6, rrd = Math.min(1, Math.max(0, (kmh - 3) / 120))
      const rv = voice('road', road, true); rv.target = 0.5 * rrd ** 1.2 * 0.7 * (1 - 0.45 * Math.min(1, Math.max(0, (kmh - 60) / 100))) * loopGain; rv.pitch = 0.8 + 0.3 * rrd
      if (+electric) {   // the pedestrian warning sound (cl_engine): full to EV_HUM_FULL_MPH, gone by EV_HUM_GONE_MPH, +0.8% pitch per km/h
        const hv = voice('evhum', W(path.join(env, 'evhum.wav')), true), mph = kmh / 1.609344
        hv.target = g / EV_VOLUME * EV_HUM_VOLUME * 0.35 * (1 - Math.min(1, Math.max(0, (mph - EV_HUM_FULL_MPH) / (EV_HUM_GONE_MPH - EV_HUM_FULL_MPH))))
          * (0.35 + (EV_HUM_MOVING_GAIN - 0.35) * Math.min(1, v / 2)) * (+run ? 1 : 0)
        hv.pitch = 1 + 0.008 * Math.min(kmh, EV_HUM_GONE_MPH * 1.609344)
      }
      const wv = voice('wind', wind, true); wv.target = 0.5 * Math.min(1, Math.max(0, (kmh - 80) / 240)) ** 2 * 0.015; wv.pitch = 1
      if (+turbo) { const tv = voice('turbo', turboW, true); tv.target = g * boost ** 1.5 * 0.5; tv.pitch = (0.45 + 0.55 * boost) * (0.9 + 0.2 * rpm / red)
        if (bovE > 0 && +bov) shots.push({ w: W(path.join(env, rr() < 0.5 ? 'bov1.wav' : 'bov2.wav')), pos: 0, vol: g * Math.min(1, bovE * 1.2) * 0.5, pitch: 0.95 + 0.1 * rr(), at: fi }) }
      if (scOn) {
        const scRpm = rpm + (red * 0.985 - rpm) * limW, scE = +scPitch * scRpm
        let lo = 0, wl = 1, wh = 0
        if (scE >= SCB[SCB.length - 1]) lo = SCB.length - 1; else if (scE > SCB[0]) for (let k = 0; k < SCB.length - 1; k++) if (scE < SCB[k + 1]) { const x = crossfadeShare(Math.log(scE / SCB[k]) / Math.log(SCB[k + 1] / SCB[k])); lo = k; wl = Math.cos(x * Math.PI / 2); wh = Math.sin(x * Math.PI / 2); break }
        const share = kmh / Math.max(+top, 30), fast = Math.min(1, Math.max(0, (share - 0.4) / 0.4))
        const scVol = g * 0.7 * Math.min(1, scRpm / red) ** 0.9 * (1 - 0.6 * fast) * (run ? 1 : 0)
        const bypT = Math.max(sThr, cut ? 1 : 0); scThr += Math.max(-dt / 0.1, Math.min(dt / 0.15, bypT - scThr))
        for (let k = 0; k < SCB.length; k++) { const wk = k === lo ? wl : k === lo + 1 ? wh : 0
          const a = voice('sc' + k, scOn[k], true), b = voice('sco' + k, scOff[k], true)
          a.target = scVol * wk * scThr; b.target = scVol * wk * (1 - scThr) * 0.5; a.pitch = b.pitch = Math.min(2.55, scE / SCB[k]) }
      }
      // backfires: cl_engine's updateBackfire (see AudioEngine.BACKFIRE there)
      const between = (r) => r[0] + (r[1] - r[0]) * rr()
      const weighted = (weights, cap) => { const n = Math.min(cap, weights.length); let total = 0; for (let i = 0; i < n; i++) total += weights[i]
        let pick = rr() * total; for (let i = 0; i < n; i++) { pick -= weights[i]; if (pick <= 0) return i + 1 } return 1 }
      const aggression = +pops * B.aggression
      if (+pedal > B.liftFrom) pedalHighAt = t
      const lifted = +pedal < B.liftTo && pedalHighAt != null && t - pedalHighAt <= B.liftWindow; if (lifted) pedalHighAt = null
      const upshifted = +gear > lastGear && lastGear > 0 && +upshifting && +pedal > B.upshiftPedal
      const startBurst = (kind, count) => { burst = { kind, left: count, level: 1, nextAt: t + between(B.firstDelay) }; if (process.env.POPLOG) console.log(kind, 'burst of', count, 'at', t.toFixed(2), Math.round(rpm), 'rpm') }
      const chanceAbove = (floor, revs) => Math.min(1, Math.max(0, (revs - floor * red) / ((1 - floor) * red))) ** B.curve
      if (burst && burst.kind === 'limiter' && +pedal < B.liftTo) burst = null   // let go of the limiter: no cooldown
      if (!+run || t < sdur + 0.1) burst = null
      else if (burst) {
        if ((burst.kind !== 'upshift' && burst.kind !== 'limiter' && +pedal > B.liftFrom) || rpm < red * B.crackleFloor) { burst = null; readyAt = t + between(B.cooldown) }
        else if (t >= burst.nextAt) {
          if (!bag.length) { bag = [1, 2, 3, 4, 5, 6]; for (let i = 5; i > 0; i--) { const j = Math.floor(rr() * (i + 1)); [bag[i], bag[j]] = [bag[j], bag[i]] }
            if (bag[5] === lastIndex) [bag[5], bag[0]] = [bag[0], bag[5]] }
          const index = bag.pop(); lastIndex = index
          const vol = gBase * +backfireGain * B.gain * burst.level * 10 ** ((rr() * 2 - 1) * B.levelSpreadDb / 20) * (BF_VARIANT === 'cabin' ? 10 ** (B.cabinDb / 20) : 1)
          const pitch = 1 + ((rr() * 2 - 1) * B.pitchSpread + B.rpmPitch * Math.min(1, rpm / red)) / 100
          shots.push({ w: popsW[index - 1], pos: 0, vol: Math.min(1, vol), pitch: Math.round(pitch * 100) / 100, at: fi })
          if (process.env.POPLOG) console.log('  pop', index, t.toFixed(3), Math.round(rpm), 'rpm', (20 * Math.log10(burst.level)).toFixed(1), 'dB')
          duckAt = t; burst.left--; burst.level *= 10 ** (-between(B.decayDb) / 20)
          if (burst.left <= 0) { burst = null; readyAt = t + between(B.cooldown) } else burst.nextAt = t + between(B.gap)
        }
      } else if (aggression > 0 && t >= readyAt) {
        if (lifted && rpm > red * B.liftFloor) { const chance = Math.min(1, chanceAbove(B.liftFloor, rpm) * aggression)
          if (process.env.POPLOG) console.log('lift', t.toFixed(2), Math.round(rpm), 'chance', chance.toFixed(2))
          if (rr() < chance) startBurst('lift', weighted(B.liftWeights, 1 + Math.floor(aggression * 5))) }
        else if (upshifted && !+antiLag && lastRpm > red * B.upshiftFloor) { const chance = B.upshiftChance * Math.min(1, aggression) * chanceAbove(B.upshiftFloor, lastRpm)
          if (process.env.POPLOG) console.log('upshift', t.toFixed(2), Math.round(lastRpm), 'chance', chance.toFixed(2))
          if (rr() < chance) startBurst('upshift', weighted(B.upshiftWeights, 2)) }
        else if (+pedal < B.cracklePedal && rpm < lastRpm && rpm > red * B.crackleFloor && sThr < 0.04) {
          if (rr() < B.crackleRate * aggression * chanceAbove(B.crackleFloor, rpm) * dt) startBurst('crackle', weighted(B.crackleWeights, 2)) }
        else if (+pedal > B.limiterPedal && rpm > red * B.limiterFloor && +limiting) {
          if (rr() < B.limiterRate * aggression * dt) startBurst('limiter', weighted(B.limiterWeights, B.limiterWeights.length)) }
      }
      // the upshift anti-lag (cl_engine: AudioEngine.CAR_ANTILAG cars only, every flat-out upshift from over 0.75 x redline, full level, a bang file)
      if (+antiLag && bangsW.length && +gear > lastGear && lastGear > 0 && +upshifting && lastRpm > red * 0.75) {
        const fire = true   // every flat-out upshift (cl_engine)
        if (process.env.POPLOG) console.log('upshift', t.toFixed(2), lastGear, '->', +gear, Math.round(lastRpm), (lastRpm / red).toFixed(2), fire ? 'ANTILAG' : '-')
        if (fire) { shots.push({ w: bangsW[Math.floor(rr() * bangsW.length)], pos: 0, vol: gBase, pitch: 0.96 + 0.08 * rr(), at: fi }); antilagAt = t; lastPopAt = t }
      } else if (process.env.POPLOG && +gear > lastGear && lastGear > 0) console.log('upshift', t.toFixed(2), lastGear, '->', +gear, Math.round(lastRpm), (lastRpm / red).toFixed(2), 'not counted (upshifting', upshifting + ')')
      lastGear = +gear; lastRpm = rpm
      lastThr = sThr
      // render this frame
      const s0 = Math.round(fi * spf), s1 = Math.round((fi + 1) * spf)
      for (const vo of voices.values()) {
        const tg = vo.target || 0, step = vo.w.sr / SR * vo.pitch, len = vo.w.s.length
        if (tg === 0 && vo.vol < 1e-4) { vo.vol = 0; vo.pos = (vo.pos + step * (s1 - s0)) % len; continue }
        const dv = (tg - vo.vol) / (s1 - s0)
        for (let i = s0; i < s1; i++) { let p = vo.pos, k = Math.floor(p), fr = p - k
          const sample = vo.vol * (vo.w.s[k % len] * (1 - fr) + vo.w.s[(k + 1) % len] * fr)
          out[i] += sample
          if (stems) stems[stemOf(vo)][i] += sample
          vo.pos = (p + step) % len; vo.vol += dv }
      }
      for (const sh of shots) { if (sh.done || (sh.at != null && sh.at > fi)) continue
        const step = sh.w.sr / SR * sh.pitch
        for (let i = s0; i < s1; i++) { const k = Math.floor(sh.pos); if (k + 1 >= sh.w.s.length) { sh.done = true; break }
          const fr = sh.pos - k; out[i] += sh.vol * (sh.w.s[k] * (1 - fr) + sh.w.s[k + 1] * fr); sh.pos += step } }
    }
    // a gentle bus limiter so peaks lining up don't clip, then a short fade at the end
    let env2 = 0, pk = 0
    for (let i = 0; i < N; i++) { const a = Math.abs(out[i]); env2 = a > env2 ? a : env2 * 0.9995; const gg = env2 > 0.9 ? 0.9 / env2 : 1; out[i] *= gg; pk = Math.max(pk, Math.abs(out[i])) }
    const endS = Math.round(frames.length * spf); for (let i = 0; i < SR / 4; i++) { const j = endS - SR / 4 + i; if (j >= 0 && j < N) out[j] *= 1 - i / (SR / 4) }
    const file = path.join(OUT, name.replace(/[^\w]+/g, '_') + '.wav')
    writeWav(file, out.subarray(0, endS))
    if (stems) {
      for (const [stem, track] of Object.entries(stems)) writeWav(file.replace(/\.wav$/, `_${stem}.wav`), track.subarray(0, endS))
      fs.writeFileSync(file.replace(/\.wav$/, '_speed.json'), JSON.stringify(frames.map((r) => r[3])))
    }
    if (process.env.TRACE) for (let fi = 0; fi < frames.length; fi += (process.env.TRACE === "all" ? 1 : 30)) console.log((fi / FPS).toFixed(1), frames[fi].slice(0, process.env.TRACE === "all" ? 10 : 4).map(x => x.toFixed(2)).join(" "))
    const gearsUsed = new Set(frames.map(r => r[2]).filter(x => x > 0))
    console.log(`${name}: ${engine}, top ${top} km/h, gears end at ${ends} km/h, used ${Math.max(...gearsUsed)}; ${(endS / SR).toFixed(1)} s -> ${path.relative(ADDON, file)}`)
  }
})()
