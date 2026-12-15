# Audio Engine addon: notes for Claude Code

Garry's Mod addon for the PERPHeads server (128 players, up to ~40 cars in one area, 170 car models).
It started as a police RTU Mercedes SL65 AMG (TDM Cars based), and has grown into a shared engine
system for every car. Every engine's sounds are **rendered offline and shipped as WAVs** (`sound/audio_engine/`, described by
`cl_baked.lua`); nothing is generated in game any more, and there's no in-game engine editor. The sounds are synthesized, not
recorded (no recordings). The old Lua synth, its baker and the editing pages (Tone Studio, the Rev Bench page) were removed
(2026-11-26, the user: not enough control, and vague); a new offline generator, not in Lua, is being started from scratch. Until it
exists the shipped WAVs can't be re-rendered (the old baker is in git history before branch `cc/baked-only`).
Porting the sounds into PERP: `PORTING.md`.
What real engines and pops measure like against ours, and the targets for the new generator: `SOUND_IMPROVEMENTS.md`
(2026-11-27; its measuring scripts and a list of 443 CC BY Commons engine recordings in `dev/sound_research/`).

## Layout
- `lua/autorun/audio_engine_init.lua`: loader. Shared: sh_config, sh_presets, sh_drivetrain, sh_handling, sh_carlist, sh_perp, sh_police. Client: cl_baked, cl_soundbank, cl_engine, cl_hud, cl_police, cl_camera. Server: sv_perp_physics, sv_handling, sv_car_contact, sv_engine, sv_cruise, sv_police, sv_seats.
  Then the debug module (`lua/audio_engine_debug/`, see "Debug module" below), if that folder exists: deleting it is all it takes to ship without it.
- `sh_config.lua`: `RegisterCar(model, cfg)`, `GetCarConfig` (keeps each model path's lower case: called per car per tick/frame).
- `sh_presets.lua`: layouts, gearbox presets, 39 engine presets, profile Sanitize/Encode/Decode
  (21 pipe-separated fields, ending `...|popTone|turboVol|bovVol`), `ResolveProfile`, `CarStockProfile`.
  `config.soundKey` (`config.id`) = which baked bank a car plays (layout, pitch, tone, idle, redline, realism, gurgle, popTone, voice):
  the manifest's keys. Turbo, BOV, volumes and pop frequency are runtime-only. Profiles (`audio_prof` NW2) are always stock now: nothing sets one.
- `sh_carlist.lua`: `CAR_ENGINES[name] = { preset, stock = {overrides} }` for all 170 cars from the engine list (Engine Types.xlsx; the last 5, Chiron Pur Sport, Regera, Emira, Cyberster, Octavia vRS Estate, added 2026-12-08 from the content packs, on existing banks), and
  `CAR_MODELS[name] = { model, PERP base script, wheel radius }` (built by `dev/perp_carmodels.py`); all 170 are registered
  with `RegisterCarNamed`, the handling model on (`AudioEngine.PERP_STABILITY` true; false registers them with `stability = false`). Models are TDM/PERP content paths, never copied here.
  11 work/emergency vehicles on their own models (BearCat, ambulances, F350 fire/tow, stockade, fire truck, Transit 2016s, courier truck,
  the Senior Couriers' Transit High Roof: script transit20, skin 12, added 2026-12-08; it shares the Ford Transit's transit_* sounds, which stayed
  unmuted while it was unregistered). The 2026-12 content packs moved four of them to models/tdmcars/ (truckfire, f450_ambo, stretchdr,
  plpd_2016transit; were models/sickness, forest, ezza): same bones and body meshes, rebuilt wheels, so lamps / bar mounts are unchanged.
  Check for new or moved PERP vehicles: dev/perp_carmodels.py (MISSING MODEL) against PERP's cached vehicle definitions. All of them
  reuse baked families (H1 diesel, F350 V8, Transit). `AudioEngine.JOB_VEHICLES` { spawn name, car, script, skin }: police/fire/EMS/taxi variants
  on their own scripts (`_cop`, `_medic`, `dodgeramff`...), job livery = skin 11 on TDM models (0-10 paint, 12 often chief; Crown Vic
  11 taxi / 12 police). Left out: perp2/bus, tdmcars/airtug (raw .wav engine sounds, can't be muted), porcycle (pedal), lee/subimpreza/
  perp2/towtruck (no model in the content packs). CrSk GT63s/Phantom materials ship without models.
  Stock pops/BOV are per car, not per preset: `CAR_POPS[name]` (frequency, unlisted = off; 47 cars (Civic Type R, Evo VIII, 370Z dropped later that day) and the 19 on `CAR_NO_FLAME` set by the user 2026-12-14 on the Backfire Tuning page, claude.ai artifact 3pRThaQ3FewFdLQ5CNWBuk, photos from cars.perpheads.com; the same crops are the spawn icons `materials/entities/perp_<carId>.png`), `CAR_BOV[name]` (audible stock
  blow-off only), volumes `STOCK_POP_VOLUME` 0.7 / `STOCK_BOV_VOLUME` 0.6, applied in `CarStockProfile` (runtime only: no re-bake).
  Preset pops/bov are just the starting point when retuning in the menu. Big pop events scale with pops^2 (cl_engine).
  Backfires (cl_engine `AudioEngine.BACKFIRE` + `updateBackfire`, 2026-12-09, after the user's brief BACKFIRE_AUDIO.md (Downloads, not in
  the repo) with six one-shot pops recorded from one real car, `dev/popgen/natural/` (the user's; source and licence not stated): the overrun pops
  of every car on CAR_POPS, replacing the old lift pops (the burble / POP_ONCE_PER_LIFT / POPS_ON_LIFT, off since 2026-11-27: the bank's pop1-5
  files are now unused, still shipped). Shared by every engine (`Bank.GetBackfire`, `sound/audio_engine/backfire/`). As recorded they sounded
  "like claps or popcorn popping" (the user: energy at 320 Hz-2.5 kHz, gone in ~50 ms; the old pops were mostly under 160 Hz, ringing 125-155 ms),
  so backfire.py's `to_pop` reshapes each: two shapes (`SHAPES`) mixed 50/50, each a low-pass, a dip of the clap band,
  a 160 -> 65 Hz thump under the onset (sweep 30 ms, decay 55 ms; 125 Hz over 65 ms "lacks some punch"): take 4 (4.2 kHz, -4.5 dB at 700 Hz, instant crack, thump 1.0 x the crack's peak; "maybe
  still too much of a pop") and take 6 (3.8 kHz, -8 dB at 750 Hz, crack eased in over 6 ms, 1.2 x; "sounds like a drum"), the user's "mix version 4
  with version 6"; earlier takes "too thuddy" (3.5 kHz / -6 dB / 1.4 x / 70 ms) and "back towards clap" (5 kHz / -3 dB / 0.6 x / 40 ms); mono, -1 dBFS;
  mid<n> / far<n> / cabin<n> low-passed 2.2 / 1.2 / 1.4 kHz (Source has no per-sound filter: picked
  per pop from `midFrom` 35 m, `farFrom` 80 m, inside the car in first person = cabin, `cabinDb` -6). Level per engine
  `E.BAKED_BACKFIRE.gain[dir]` (cl_baked.lua, `bank.backfireGain`): perceived 6.5 dB under the on loop at 60% redline (was +2, the
  old pops' level: "maybe they're a bit too loud", the user; then -2, "slightly quieter"; then -4.5, "lacks some punch"; then -3.5, "make them quieter"). `dev/popgen/backfire.py <root> --write` (plain Python, no
  numpy) writes the files and that block. Triggers, chance t^`curve` 1.5 x aggression (t = the revs between the trigger's floor and
  redline; aggression = CAR_POPS x `aggression` 2): a lift (pedal over 0.6 to under 0.2 within 0.15 s) over 0.55 x redline: a burst of 1-6
  (now mostly 1-2, weights 3 / 3 / 1.5 / 0.5; at most 1 + 5 x aggression; was 1-6 weighted 2-4 at 90-230 ms gaps: popcorn); a flat-out upshift over 0.6 x redline, chance 0.8 x min(1, aggression) x t^1.5: 1 pop (not on
  CAR_ANTILAG cars: their upshift is the blat); a coast (pedal ~0, revs falling, over 0.45 x redline): `crackleRate` 0.5 x aggression x
  t^1.5 single pops a second; held on the limiter (pedal over `limiterPedal` 0.8, revs over `limiterFloor` 0.95 x redline, the drivetrain's limiterHoldTimer running; 2026-12-15, the user: an ignition-cut limiter bangs; every car on CAR_POPS): `limiterRate` 1.5 x aggression bursts a second at random, 1-3 bangs (`limiterWeights` 3 / 1.5 / 0.5), the cooldown between; a limiter burst runs on with the pedal down and ends with no cooldown when it's let go (so the lift still pops; the old pops on every fuel cut were the "popcorn"). Pops 130-280 ms apart at random, each 1-2 dB down, first 20-60 ms after the trigger; back on the throttle
  or the revs under 0.45 x redline end a burst (an upshift's runs on); 0.4-0.8 s cooldown after. Each pop: a shuffle bag of the six (never
  twice running), pitch +-4% (+ up to 5% with the revs), +-2 dB, no Doppler, played with `EmitSound` in the middle of the exhaust tips (flames out of every tip at once, each missing one pop in `muzzleMiss` 0.12, never all) (the models' `exhaust` /
  `exhaust2` attachments; over them the tips picked in game, sh_carlist `AudioEngine.CAR_EXHAUSTS[model]` { Vector local } (26 models picked by the user 2026-12-15; the Chiron's on its render box, its mesh unreadable; `CAR_EXHAUST_YAW[model]` turns a model's flames from straight back, + = to the right: the Bowler's side pipe 60), debug `audio_engine_exhaust_pick` (the outermost mesh point within 3 in of the aim line, `util.GetModelMeshes`; the render box sat behind the pipes) / `_pick_mirror` (+ its mirror across the centre line between the wheels, nudged and undone as a pair) / `_nudge` / `_undo` / `_clear` / `_print`, `audio_engine_exhaust_show`; else the body's rear) at the car's sound level + 3, in its tunnel DSP; the engine's loops duck 1.5 dB
  for 80 ms; inside the pops' headroom (POP_HEADROOM). No cap on overlapping pops (the user, 2026-11-26). Hook `audio_engine/backfire`
  (vehicle, intensity, position) per pop + a 0.06 s orange DynamicLight (index 0x50000 + EntIndex; `flash` off since 2026-12-14, the user: just the flame) and a flame out of the back, drawn riding on the car (`muzzle`, `muzzleScale` x the pop's level, `muzzleLength` / `muzzleWidth` / `muzzleLife`: an HL2 muzzle-flash beam, no glow; util.Effect "MuzzleEffect" stayed where it was fired, the car drove out of it; per car off: sh_carlist `CAR_NO_FLAME` -> `config.popFlame`; 2026-12-14, not yet seen in game) within 60 m. Cabin pops only in first person (third person: the near ones). Debug module
  `cl_backfire_debug.lua`: `audio_engine_backfire_test [n]` (a burst on your car or the one you look at, only you hear it),
  `audio_engine_backfire_overlay 1` (revs, pedal, aggression, last trigger and chance, burst, cooldown). The drive demo mirrors it, the limiter trigger too
  (`DRIVE=pops POPLOG=1`, reads the BACKFIRE table from cl_engine.lua; `BF_VARIANT=cabin|mid|far`). Not yet heard in game.
  Lessons from the old pops (2026-11-27): bursts of single cracks 20-60 ms apart, random 0.03-0.35 s delays and a per-frame coast
  chance "sounded like popcorn"; pops on the limiter's fuel cuts (~7 a second) were the "popcorn when revving"; a lift registered
  only as "over 0.8 last frame, under 0.5 now" missed every lift over ~23 fps (the pedal falls ~0.12 a frame); chance 0.6 + 0.4 P
  made the GTI (P 0.1) pop on most lifts, "acts like a pressure relief valve"; back on the throttle = the pedal, not the sound
  throttle (still ~0.4 when a lift fires).
  Upshift anti-lag (unchanged): the bank's bang files (the recorded anti-lag blat) play on EVERY flat-out upshift over 0.75 x redline
  of a car on `AudioEngine.CAR_ANTILAG` (sh_carlist, `config.antiLag`; 17 cars with dual-clutch / fast automated gearboxes: VW group DSG / S tronic,
  AMG, M DCT, Ferrari, PDK, the P1, the Gallardo Performante, the Furai; 2026-12-08, separate from the pops: on all 87 cars with pops it made
  them sound alike, the user) (the user: "100% of the time", "slightly louder": full level, baked +1 dB), pitch `ANTILAG_PITCH` 96-104%, and dip
  the engine's loops `ANTILAG_DIP` 0.6 (-8 dB, 0.08 s + 0.17 s back: the ignition cut; without it the Furai's were masked). `playPop` (bangs
  only now) never repeats one of the last two names (a repeat cuts the one still ringing). Pops and bangs play at `POP_GAIN` 1 (was 0.7);
  their headroom check allows pop peak + the engine's worst-case mixPeak up to `POP_HEADROOM` 1.5 (was 0.98: the anti-lag came out ~7 dB
  down); `popPeakLoad` decays at 0.06 s.
  `CAR_SUPERCHARGER[name]` = "sport" | "regular" | "heavy" (13 cars; heavy: trucks, none stock): the blower whine, locked to the revs
  (env loops `sc_<v>_<k>` in octave bands (cl_engine `SUPERCHARGER_BANDS`) 375..6000 rpm, cross-faded by rpm x scPitch so the pitch stays ~55-200%:
  one loop at rpm / 2800 played at 27% at idle, stepping 3.7% a whole-percent pitch step; level x `SC_VARIANTS[v].level` x (rpm/redline)^0.9,
  off throttle the bypass loop `sc_<v>_<k>_off` at half). The bypass follows the throttle, not the limiter's fuel cuts (`car.superchargerThrottle`,
  shuts 0.15 s / opens 0.1 s), and on the limiter the whine holds at 0.985 x redline (`superchargerRpm`): following the cuts it warbled.
  Played at `SC_GAIN` 0.7; at speed it fades to `SC_FAST_GAIN` 0.4 (-8 dB) between `SC_FADE_FROM` 0.4 and `SC_FADE_TO` 0.8 of
  `config.topSpeed` (fixed km/h: slow cars never faded). `AudioEngine.SC_PITCH[name]` (config.scPitch) for a blower geared unlike the ~20 lobe
  passes per crank turn (twin-screws SLR, C32, Ford GT, Hellcat 0.52; hot-rod Roots 0.35). The loops are seamless (every tone and wobble whole cycles over the loop, only
  the air noise cross-faded): random wobbles put the tone out of phase at the seam, a 5 dB dip each pass.
  A supercharged car's preset turbo/BOV is off (CarStockProfile). Runtime only.
  `CAR_EMOTION[name]`: high-powered cars that rev-flare on start-up (`config.emotionStart`, picked by sv_engine; runtime only); others get the gentle start.
  `ECONOMY[name]` + `ECONOMY_SOUND`: economy cars get tone x0.5 and gurgle 0 (in the sound key: re-bake), volume 0.8, soundLevel 80.
  `CAR_LOUDNESS[name]` { engineVolume, soundLevel } (runtime): the Chiron (on the Veyrons' W16 bank, which reads quiet: ~5 dB darker over 250 Hz at high
  revs than the other big banks) x1.3 on its engine sounds only (`config.engineVolume`, cl_engine masterVolume and the start/stop one-shots; road/wind
  keep `config.volume`) and sound level 95; its stock turboVol 1.6. Flat out the headroom ceiling holds it (~+1 dB there): the real fix is its own bank.
- `sh_perp.lua`: mutes the TDM engine soundscripts named in registered cars' PERP scripts (base + used/upgrade_1/upgrade_2/spiked
  + `<base>_*` variants), keeping names other vehicles share; `audio_engine_mutestock`. Also the TDM brake screech
  (Skid_* soundscripts `tdmcars_skid`/`_less`, global to all TDM cars; spiked rim scrape kept): `audio_engine_muteskid`.
  Sliding tyres scrape with their surface material's sound (PERP uses `glassbottle` on ~1/3 of scripts, rubber = `Dirt.Scrape`):
  `audio_engine_mutetyrescrape` mutes `AudioEngine.TYRE_SCRAPE_SOUNDS` (global game soundscripts). Spawn-menu categories for testing: PERP cars, and PERP job vehicles (the photo icons `materials/entities/perp_<carId>.png` via `IconOverride`, not on job vehicles: a model render in their livery; also the stand-alone "PERP Cars" tab / `audio_engine_spawnmenu` window, loader `lua/autorun/audio_engine_spawnmenu.lua` + `lua/audio_engine_spawnmenu/` (delete both to drop it), grouped by brand, top speed or engine family, photo tiles, a model render for the work vehicles; 2026-12-15, not yet seen in game: a right column (`SIDE_SHARE` 0.2) with the tier a click spawns (Base / Upgrade 1 / Upgrade 2: PERP's `upgrade_1/` / `upgrade_2/` scripts, spawned through server-only copies of the spawn entry, `AudioTierOf`; a car without it spawns the highest it has under it, tag on its photo; right click = any tier) and the paint (colour + PERP's finish = skin 0-7, PERP's `GM.CarPaintTypes`; only the body paint: `cl_paint.lua` does what PERP's VehicleMaterials does, the model's `*skin<n>` material copied with `$color`/`$color2` and PERP's phong/envmap tints, NWVector `color` (PERP's key) + NWBool `audio_painted`, off when PERP's `VehicleMaterials` exists; job vehicles keep their livery, only tdmcars/crsk models), "Repaint my car" (the car you sit in or look at, yours or admin), and a light/dark switch top right (`audio_engine_spawnmenu_dark`, dark by default: switched on once for everyone, cookie `audio_engine_spawnmenu_dark_default`; group headers drawn tall with an accent stripe, arrow, bold title and a count badge; also `_tier`, `_paint`, `_color`, `_finish`)) (own script, skin via `PlayerSpawnedVehicle`;
  `AudioPerpScript` picks the fallback physics). Door soundscripts are never muted. `AudioEngine.PERP_SCRIPT_UNUSED`: model-less scripts ignored.
- Emergency lights: `sh_police.lua` (`AudioEngine.POLICE_VEHICLES` = the 9 marked police job vehicles + fire (RAM SRT10, F350 Fire Rescue:
  its own roof lights are amber, so it gets a bar too, Defender, Fire Truck) and medical (RS4 Avant, Prius, Ambulance, F450 Ambulance)
  by spawn name: roof `mount` in the car's model space = PERP's own placement (2026-12-08): the model's `vehicle_engine` attachment in its idle pose
  + PERP's `VEHICLE.LightBarOffset` (kept as `perpOffset`), read offline from the models (the 340i's idle pose raises its body 12: 68.5, the height
  the user had set in game; five of the old mesh-measured mounts, RAM, F350, Defender, RS4, Prius, were ~11.5 too high). (Was: measured from the meshes, mesh tops ~10.5 under the game's:
  the user fixed the 340i 57.5 -> 68.5; the new mounts have +10.5 and may need nudging, `lua_run ... GetNW2Entity("audio_lightbar"):SetLocalPos`),
  + `bodygroups`, `scheme` police / fire (red, yellow) / medical (red, white), NW2 `audio_lightscheme`; `builtin` = no bar,
  the model's own lamps `AudioEngine.BUILTIN_LIGHTS[model]` { bone, lamps { pos, n, w, h, color, side, group } } in the body bone's space
  (GTA IV ports turn car.body 90 deg; drawn through `GetBoneMatrix`), picked from the lens material's vertices and texture colours
  with an MDL/VVD reader (headlights, tail lights, indicators left out); such a car is its own NW2 `audio_lightbar`; `AudioEngine.POLICE_BY_SCRIPT` from `AudioEngine.JOB_VEHICLES`; the bar = PERP's `models/perpheads/props/police_lightbar.mdl`
  (PERPHeads content, workshop 2897742669, required; see "Police lightbar" below): model space long axis X, front +Y like the cars, so
  `AudioEngine.LIGHTBAR_ANGLE` 0; -X driver's side, red; +X blue). `sv_police.lua`: on spawn (script, or the
  spawn entry's `AudioPerpScript`) sets the livery skin (11; Crown Vic police 12, its 11 is the taxi; Transit has one skin), hides the
  Crown Vic's taxi sign/meter, parents a `prop_dynamic` bar (NW2 `audio_lightbar`); `audio_engine_lights [0-2]` (driver only) steps
  off / CODE 2 / CODE 3 (NW2 `audio_lights`). `cl_police.lua`: the bar's LED cells light themselves (the flash
  materials the server sets on them); nothing is drawn over a bar (the user: no overlaid colours); built-in lamps still get a drawn
  additive lens quad per lit module; sv_police prints which bar model is in use at load; the glow
  is one dynamic light per car (the nearest `MAX_DLIGHT_CARS` 8) in the colour flashing then, over the side it flashes on (the user:
  `BAR_LIGHT_OFFSETS` x -22 driver's / +22 passenger's / front centre; built-in lamps: that side's lamps' middle), colours `COLORS` = the lit
  lens PNGs' average, at full brightness (blue 45, 139, 255: the old 25, 70, 255 looked wrong in the dark, the user) (the user: one light source,
  not a sprite per lens + a light per side); key `audio_engine_lightkey` (default lshift;
  no police script has a Source boost block, so shift is free). HUD shows the mode, plus whatever the `audio_engine/lights-label`
  hook returns (veh) after a dot: the police siren module (below) answers with its tone.
- Passenger seats: `sv_seats.lua` (`audio_engine_seats`, default 1). PERP's own: `AudioEngine.PERP_SEATS[name]` { seats { x, y, z, p, y, r }
  = the airboat-seat pod's origin + angles in the car's space, exits { x, y, z } } (sh_carlist, `config.perpSeats`), 179 of 181 cars, written
  by `dev/perp_seats.py <garrysmod/cache/lua> <sh_carlist.lua>` from the PERP gamemode's VEHICLE.PassengerSeats / ExitPoints (shared files in
  a client's Lua cache: 32-byte hash + LZMA alone; replayed statement by statement, job variants are copies of their civilian car).
  The others (Transit 2016 Prisoner Transport, SWAT Stockade) keep the estimate `AudioEngine.CAR_SEATS[name]` (`config.seats`):
  laid out from the driver's `vehicle_feet_passenger0`, front passenger mirrored, back row `AudioEngine.SEAT_REAR_PITCH` 0.3 x wheelbase
  behind, `SEAT_REAR_RISE` 4 up; unlisted 4, lists { side, back, up[, width] }. E (`PlayerUse`) enters the free seat nearest the
  player (the driver's = Source's own entering); a seat is a no-draw `prop_vehicle_prisoner_pod` made only while occupied
  (physics frozen, collision group world), entered a tick after it's made and checked a tick after that (entered in the
  PlayerUse tick it was created, the user got a view snapped to the floor and no seat), failures printed to the player's
  console (incl. CanPlayerEnterVehicle refusing it), eyes set forward (0, 90, 0); removed on getting out, the player put at the nearest clear PERP exit point (looked for `EXIT_LIFT` 16 up: they sit at the car's origin), else beside their door (else other side / behind / roof, hull-traced). With no driver, E at a passenger door takes the driver's seat (the user's, 2026-12-14): a tap (let go within `LONG_PRESS` 0.4 s)
  = the driver's seat (`enterAsDriver`: the other PlayerUse hooks / gamemode and CanPlayerEnterVehicle asked first, then
  `player:EnterVehicle` a tick later; someone took it meanwhile = the nearest passenger seat), held that long = the nearest passenger
  seat (`player.audioSeatPending`, resolved by KeyRelease or the timer; Source's use held off meanwhile; within `USE_REACH` 120 of the
  car). At the driver's door, Source's own entering as before; with a driver in, a passenger seat at once. Not yet run in game. Locked cars refuse passengers. Out of any seat (the driver's too) no seat is entered until E is let go (`audioSeatUseHeld`, KeyRelease) and `USE_COOLDOWN` 0.75 s is over: the E that got the driver out went on to put them in the nearest free seat, now and then the passenger's. Getting out of any seat you keep looking where you looked (the game turned you to look at the ground): `CanExitVehicle` takes the view in world angles as you ask to get out (`audioSeatView`, the seat's LocalToWorldAngles of EyeAngles, roll 0; PlayerLeaveVehicle may already see the turned ones), set back a tick after leaving.
  `AudioEngine.RiddenCar(player)` (sh_config): the car a player drives or sits in; cl_engine treats it as the listener's own car.
- `cl_baked.lua`: GENERATED (by the old `dev/baker/bake.js`; the new offline generator must write the same format). Per sound key: folder under `sound/audio_engine/`, band rpms, peaks, timings.
  Redline families: `config.familyKey` = sound key minus redline (not electric). Each family is baked once at its highest redline;
  `AudioEngine.BAKED_FAMILY[familyKey]` points lower redlines at it (unused top bands stay silent, cl_engine pitches the limiter loop by
  `config.redline / bank.limiter.rpm`). The emotion start flares to 0.55 x redline, so families also ship `starte_<flare>.wav`
  variants (`startEmoAt`); an engine whose flare has no variant gets the closest one.
- `sh_drivetrain.lua`: rpm/gear model shared by client and server. Start-up sequence (catch, flare, settle: drivable after 2.2 s, 3.6 s with the emotion flare; electric = `Drivetrain.EV_START_SECONDS` 3 s power-up, the user's: it was 0.6 s),
  arcade automatic driven by RPM thresholds (W/S/Space are on/off keys), torque converter, turbo boost and BOV event.
  Upshift point follows the car's acceleration (`upRpm` pulling hard .. `lazyUpRpm` creeping), so power-limited cars reach top gear.
  Past `upRpm` it changes up even inside the post-shift hold (close-geared hard pullers like the M5 E60 hit the in-gear limiter).
  Neutral (Space+W rev) latches until W or S is pressed. Space drops into it only after `Drivetrain.NEUTRAL_HOLD` 0.35 s at a standstill
  (tapping Space with W held swung the revs 3000 <-> 7000 twice a second: the user's "alien noise"; `DRIVE=spam` in dev/drive_demo, SPAM_W / SPAM_SPACE). The limiter loop (cl_engine) plays only while W is held near redline.
  Free-revving uses `Drivetrain.REV` { rise, fall } 500/500 (`Drivetrain.FreeSpinRate`; per car `config.revRise/revFall` from `AudioEngine.CAR_REV`), not
  `Drivetrain.TMAX` 320, which stays for the synth's baked limiter loops and start tails (changing TMAX needs a re-bake). 500 falls from 90% to near idle in ~2.5 s (320: ~3.8 s).
  A car's own gearing (`AudioEngine.CAR_GEARING[name]` -> `car.gearing`, sh_presets `AudioEngine.ApplyGearing`, only with `fit > 0`): per gear `{ mph, rpm }` where it
  changes up flat out (lazy upshifts at the same lazyUpRpm/upRpm share of it), `down` mph to change down coasting/braking, last entry = top gear
  (`topRpm` at `config.topSpeed`); sets `config.gears` as overall ratios, `final = 1`, `config.shiftPlan` { up = rpm[g], down = m/s[g] }. Each gear at least
  `AudioEngine.GEAR_MIN_STEP` 1.1 taller. Kickdown/corner landings also stay under the target gear's up rpm.
  Fitted gearing comes from the top speed only, deliberately not realistic (the user's choice; a time-based, realistic spacing
  with up to 7 gears was tried and reverted) (`AudioEngine.FitGearEnds`, `AudioEngine.GEAR_FIT`): 1 gear per `kmhPerGear` 20 km/h, steps at most
  `stepMax` 2.3x, 1st ends at `firstShare` 0.28 of top speed (at least `firstMin` 25 km/h), gear ends evenly spaced in speed^`spread` 3
  (was 40 / 2.2: most PERP cars, under ~140 km/h, got 3 gears and sat in the last for about half a flat-out pull, the user's complaint;
  now ~0.2 of it, median, in the drive demo's acceleration model);
  2 to `maxCount` 5 gears (or the box's count if lower). The top speed is the tier script's MaxSpeed (PERP spawns base / upgrade_1 / upgrade_2,
  each with its own, so each tier has its own gearing; NW2 `audio_vmax`); used/ and spiked/ cars keep the gearing of the tier they came from
  (`config.gearTopSpeed`, NW2 `audio_gear_vmax`, sv_engine `AudioEngine.GearingTopSpeed`): used = the base script's MaxSpeed (read from the file,
  else `PERP_PHYSICS`), spiked = the car of the same model removed within 2 s / 200 units of where it spawned (PERP respawning it), else the base's.
  `config.topSpeed` stays the car's own (supercharger fade, debug chart). `CAR_GEARS[name]` overrides the count, 2..8: Furai 6 (the only 6-speed), both Mini Coopers 3.
  Manual gearing (`AudioEngine.CAR_GEARING`, debug gearing editor) still replaces the fitted gears.
  `AudioEngine.GearAccel`/`AudioEngine.GEAR_ACCEL` (pull `perWkg` 0.035 x power to weight, W/kg from NW2 `audio_pwr`) is now only the model that
  `audio_engine_accel_log` and dev/drive_demo compare against, not used for the gear spacing. HUD speed defaults to mph (`audio_engine_units`).
  The top gear never reaches redline: at top speed it turns `AudioEngine.TOP_GEAR_DROP` 1000 rpm under redline (`AudioEngine.TopGearShare`, at least
  `AudioEngine.TOP_GEAR_MIN` 0.7 of it, the user's rule; FitFinal; test_debug.js checks every car at 0.8-1.3x its base top speed), the gears are spaced up to
  that gear's redline speed, and there's no lazy upshift into it: the car changes up near top speed and settles lower.
  Cruise (`inp.cruise`): highest gear above `cruiseLand` 0.45, down only below `sagRpm`, no kickdown, steady `cruiseThr` 0.8 (pedal 80% down).
  Cornering (A/D, networked as input bit 8; `inp.steer`): no lazy/stall upshifts, changes down below `cornerRpm` 0.65 (to under `cornerLand` 0.88); coasting lugRpm 0.4.
  Downshifts with W held (kick/sag/corner) judge the wheels' revs, not `st.rpm`: converter slip keeps that over ~0.47 x redline
  with W held, so a car slowed by a turn stuck in its gear. No lazy upshift while slowing (`st.accel > 0`), and slowing isn't a stall.
  Upshifts under load: a torque cut `Drivetrain.UPSHIFT_CUT` 0.09 s (sound throttle 0.05) then `UPSHIFT_TAKE_UP` 0.12 s back,
  the revs dropping at `Drivetrain.UPSHIFT_REV_RATE` 8 (~0.28 s; 14, ~0.15 s, swept the pitch down so fast the user heard it as
  robotic; was 7 with an ease from 0.3 over 0.32 s); cl_engine
  follows the throttle at 30/s through it (12 otherwise), dev/drive_demo too.
  Braking downshifts are low and gentle (`brakeRpm` 0.45, `brakeLand` 0.70, `softShift`: blip 0.25, rise rate 8): at 0.80/0.96 with
  a full blip hard braking ran a sawtooth near redline that sounded cartoonish. cl_engine feeds the model the car's full speed
  signed by the nose (`car.driveSpeed`), not the speed along the nose, which collapsed in a slide (revs plunged, then shot back up).
- What the baked WAVs are (the contract cl_soundbank / cl_engine play, which the new generator must keep or replace together with them):
  per engine one seamless on / off-throttle loop pair per rpm band (bands ~1.26x apart, electric 1.35x), a limiter loop, start (+ emotion
  start variants), stop, 5 pops and 3 bangs; per band a `trim` (loops stored at 0.95 peak, the trim is the volume that restores their
  level) and every file's peak; the shared env bank: road, wind, turbo, evhum, evchime, evpowerup, bov1/2 and the supercharger loops
  `sc_<sport|regular|heavy>_<1..5>` (+ `_off`, the bypass) at the rpm `SUPERCHARGER_BANDS` 375..6000 in cl_engine, levels `SUPERCHARGER_LEVELS`.
  Levels are natural (the user's: matching every band of every engine to -21 dB made them sound alike): one gain for all, a band's on loop
  (rms above 250 Hz) capped at -18.4 dB (the user: never louder than that); electric: the top band's on loop at -22 dB rms full band.
  Pops and bangs are RECORDINGS (2026-11-27; the user, after six generated versions: "you're not that great at generating
  these"), an exception to "synthesized, not recorded": three cuts the user picked by ear from CC0 Freesound clips, bass
  added, the 1-5 kHz chuff cut and a kick-like low punch at the onset (the first install sounded "like exhaust or valve", too
  loud, lacking a pop's bass), in `dev/popgen/recorded/` (README: sources, cut times, processing). `dev/popgen/popgen.py <root>
  --write` (Python + numpy/scipy; header line in cl_baked.lua) installs them: pop1-5 = `antique_2_thumpH_cutkickH` ("for
  more sporty cars") or, on `BASSY_LAYOUTS` (crossplane V8s, v10l, v12r, v12t, sl65, w16, v6odd), `antique_3_both_cutkickD`
  ("for sporty bassy cars"), at pitch 0.96 / 0.98 / 1 / 1.02 / 1.04; bang1-3 = `antilag_3_both_cutkickL` (an anti-lag blat,
  "sounds like a DSG fart kind of": cl_engine plays it on upshifts) at 0.97 / 1 / 1.03. Levelled by perceived loudness
  (`perceived_db`: K-weighting-like, the loudest 50 ms) to `RECORDED_OVER_ENGINE_DB` +2 dB over the bank's on loop at 60%
  redline as cl_engine plays them (`POP_PLAYBACK` / `BANG_PLAYBACK` 0.9); the anti-lag (bang files) to max(the off loop at 95%
  redline + 6, the on loop there + the 4 dB load lift - 3): it plays in an upshift's cut; peaks over half of 0.95 soft-limited (`soft_limit`,
  up to ~7 dB on the kicks). Levelled by peak (and -4 dB) they played no louder than the off-throttle loop: "too quiet, can
  barely hear them", then "still needs to be louder" (the user). Writes the WAVs (new file + rename) and their peaks into cl_baked.lua. `--preview <dir>` renders elsewhere. `--synth` renders the generated ones instead (popgen-6: exhaust-pulse
  trains; the user's verdicts on the way: single cracks "like popcorn", brighter trains "like tin foil being shouted into",
  then not "BRAP" / bassy enough, then "nope"). All 79 candidates and the bass versions were cut by scratchpad scripts
  (`cut_pops.py`, `bassup.py`, `punch.py`, not in the repo).
- The user's verdicts on the old synth's sound (worth keeping in mind for the new one): engines all sounded alike with one random seed
  ("too similar, robotic": every engine needs its own unevenness); intake, valvetrain and gear whine must stay faint (louder they covered
  the engine, "mainly the gears", revving sounded like a vacuum cleaner; a steady whine sounded robotic); compared with recordings (M3 E92,
  S2000, Mustang GT, R8 V10) real engines above ~1 kHz are rev-locked harmonics where ours were noise, the low pipe mode rang as a fixed
  75-110 Hz drone, and gear changes glided; still "not crisp enough" and too little, too vague control. Pops: a 0.4 ms click sounded like
  firecrackers (a ~1 ms thump + muffler scatter, 140-190 Hz body, worked). EV (after the e-NVH literature, the user asked for real EV sound):
  gear-mesh / motor orders 9.5, 19, 24 (31 and 48 faint: louder whistled at 7-11 kHz), housing passing 0.3-4 kHz; no inverter tone (doesn't
  follow the revs). AVAS warning sound: 330 Hz + octave + faint 800 Hz (1.25 kHz and more air was an "idle fan"); the power-up chime: soft
  rising E5 A5 C#6 bells (three equal 880 Hz dings sounded like an error warning). Playback levels for EVs live in cl_engine (below).
- `cl_soundbank.lua`: loads baked banks only (nothing generated in game). `Bank.Get(config, fallback)`: the engine's own bank
  (`Bank.BakedEntry`: own sound key or its redline family, + the files exist), else the car's stock engine's, else nil (silent, printed
  once). Names are file paths `audio_engine/<dir>/<stem>.wav`, loaded lazily when a car using them is in hearing. `Bank.GetEnv()` the
  shared bank (nil without the content; cl_engine restarts a car's loops when it appears, `car.envBank`).
  EV playback (cl_engine): motor at `AudioEngine.EV_VOLUME` 0.1 (the user's: 0.5, then 0.2, too loud, 0.05 too quiet), warning sound
  `EV_HUM_VOLUME` 0.2 x 0.35 x (0.35 standing .. `EV_HUM_MOVING_GAIN` 2 moving), standing heard only within `EV_HUM_FULL_DISTANCE` 3 to
  `EV_HUM_SILENT_DISTANCE` 5 m of the body (not for whoever sits in it), moving it carries like the motor, full to 30 mph, gone by 35,
  pitch +0.8% per km/h (the UN rule); chime once the car is ready, only in the car (2D) at `EV_CHIME_VOLUME` 0.3; power-up at the key
  at `EV_POWERUP_VOLUME` 0.06, sound level 65.- `cl_engine.lua`: per-car playback.
  - band crossfade with pitch, only over the middle `BAND_CROSSFADE_WIDTH` 0.4 of the (log) gap between two bands (engine and supercharger bands; 1 = the old whole-gap fade): one band alone elsewhere, ~2.8 engine loops a car instead of 4, no loop pitched further than before (2026-11-27; drive demo mirrors it, `CROSSFADE_WIDTH` env for A/B; not yet heard in game); volumes glide (VOLUME_SLEW), which avoids per-frame zipper clicks
  - engine loudness (`engineLoudness`, runtime): band + limiter loops get `LOAD_LIFT_DB` 4 at full throttle from `LOAD_LIFT_FROM` 0.25 x redline up
    (smoothstep) and `CYLINDER_GAIN_DB` by the bank's `cyl` (8: 2, 10: 2.5, 12: 3, 16: 3.5 dB), inside the headroom estimate. Players found big engines quiet and
    high revs weak / screamy: measured, every bank plays its top band 2-7 dB under idle (low end 7-8 dB down), V12/W16 idle ~-17 dB vs ~-13 for many I4s.
    The rumble balance itself is baked (mixing in the off loop gained ~1 dB): for the new generator. Not yet heard in game.
  - per-car headroom (ceiling 0.66 driving / 0.68 neutral, leaving room for band peaks lining up mid cross-fade, using measured peaks; pops/BOV limited with `popPeakLoad`)
  - Doppler pitch bends over past `DOPPLER_KNEE` 4 semitones towards `DOPPLER_MAX` 7 (`softPitch`): at four times real it was nearly an octave at 40 m/s
  - tunnels (`isTunnelAt`: roof, close walls, long open run, map only; 17 traces, listener at 4 Hz, cars one per frame): only for listeners outside a car (sitting in one, nothing changes): a car in one or any car while you're in one gets DSP
    `audio_engine_tunnel` (0 = off, default 1 = Source's auto preset, 7 = large tunnel, `CSoundPatch:SetDSP`); a car in one carries `TUNNEL_LEVEL` 8 dB further; both inside: no pass-by drop with range.
    SetDSP/SetSoundLevel go on before PlayEx (`startPatch`) and loops restart when the room changes (`roomGeneration`): not known to reach a playing sound
  - once a second each active loop is checked with `IsPlaying` and restarted if the game dropped it (`car.revive`)
  - `stopsound` kills every channel but not a CSoundPatch's own playing flag (Source's soundenvelope: `IsPlaying` is that flag,
    only `Stop()` clears it), so the revive never fired and cars stayed silent. Lua isn't told when stopsound runs: a key bound to
    it is caught (`PlayerBindPress`, 0.1 s later), typed in the console it needs `audio_engine_restart_sounds` (`AudioEngine.RestartSounds`:
    stopAll on every car, groups start again next update). The siren and horn restart theirs on the generic `audio_engine/restart-sounds`
    hook and catch the bind themselves too (each works without the engine)
    A typed stopsound (sirens stayed dead, the user): a volume change on a sound whose channel is gone starts it again (Source's
    S_StartSound falls through to starting it), so loops whose volume moves came back alone and steady ones didn't. Once a second
    every playing loop gets a volume change (`KEEPALIVE_SHARE` 0.002 under its level, alternating, ~0.02 dB): engine groups
    (`car.keepAliveLow`), sirens, held honks. Didn't bring the sirens back (the user), nor did a Stop + PlayEx: stopsound seems
    to drop sound.Generate data (the siren and horn are generated; the engines' WAV files came back). So the siren's and horn's
    restarts build every tone again under a new serial (`police_siren_restart`, `car_horn_restart`, also run by
    audio_engine_restart_sounds). Not yet confirmed in game; if it works, WAV files baked offline would survive a typed stopsound
    "Clean up everything" (game.CleanUpMap) broke the sirens the same way (the user); it's announced: `PostCleanupMap` restarts the
    engine (stopAll), the siren and the horn (each hooks it itself)
  - each car's update runs in a pcall (`updateCarSafely`, printed once per car): one failing car stopped every car after it.
    Every client `EntityRemoved` hook (cl_engine, cl_handling, cl_siren, cl_horn; cl_handling is gone) ignores `fullUpdate` (entities stay).
    Back from dormancy a car takes the engine state as it is (no shut-down sound for an engine switched off out of view).
    Out of range / over budget: no bank lookup, Doppler or swell (`car.position` = this frame's GetPos, reused).
    `Drivetrain.Step` clamps the gear to `#config.gears` (a rebuilt config with fewer gears errored) and ignores a zero step
  - performance (`updateRestState()`, `car.restState`, shown by `audio_engine_perf_snapshot`): engine off, standing, silent = asleep, looked at every
    `SLEEP_STEP` 0.25 s; idling, standing, no keys, not your car = parked: only the engine's idle plays (supercharger whine, turbo fade out;
    the EV hum stays: it's the EV's idle), every `PARKED_STEP` 0.1 s while the listener is under `PARKED_LISTENER_SPEED` 6 m/s, volume/pitch gliding over
    that (`car.changeFadeTime`). Dormancy, ignition or a key wakes them that frame (`needsUpdateNow()`). A resting car's longer step runs the rpm model in
    `DRIVETRAIN_SLICE` 0.02 s slices (one 0.1 s step: the idle control swung 640-760 rpm), keeping limiter/BOV events from any slice; frame steps are unsliced.
    Not "in neutral": a car driven and stopped stays in D. `audio_engine_range` (client, m, default 250, 0 = off) for an 85 dB car, scaled
    by (level - 50) / 35 (Source falloff ~ distance x 20/(level-50)): past it silent (`car.outOfRange`, stopAll, no one-shots, rpm model still runs),
    fading over the last 25%, back on inside 95%. Volume/pitch only sent on change (`sendPatch`: pitch by its whole number, volume over
    1% + 0.0005), tracked in `car.sentVolumes/sentPitches` (set by startPatch). setGroup's name/volume lists are reused (`singleNameList`, `namePairOf`, `volumeList`),
    silent inactive groups skipped, settings read once a frame (`settings`). Tunnel probes skip cars that moved under 1 m since their last one.
  - sound budget (`rankCars`, `audio_engine_maxcars` client, default 16, 0 = all): only the nearest cars with something to play are
    heard; one past it fades over `BUDGET_FADE` 0.5 s and goes silent like an out-of-range car, back at `BUDGET_MARGIN` 2 places inside.
    The game mixes only so many sounds (a few hundred, the siren's and its own included): a car holds ~6 loops driving, up to ~16 while
    its revs sweep the bands (the converter flare crosses 5 in ~0.3 s), and 40 cars setting off together (perf_spawn race) took them all:
    sirens and the game's own sounds went missing. Groups also start only at `GROUP_START_VOLUME` 0.01 (~-40 dB; was any trace) and stop
    once under `GROUP_STOP_VOLUME` 0.004 for `GROUP_STOP_HOLD` 0.1 s (was 0.002 for 0.3 s).
    Offline check: the scratchpad-style mock test (mocked client + real sh_config/sh_presets/sh_drivetrain/cl_engine) is not in the repo.
  - speed (`sampleSpeed`): position change over real time, sampled every 0.05 s or more, median of 3, frames over 0.3 s held, motion along the car's up axis left out (your own car too: Source's position is ~a ping + interp late, so are the revs and gear changes pulling away / braking);
    the gearbox's speed (`car.driveSpeed`) moves at most `SPEED_SLEW` 40 m/s2. Dividing by the capped frame dt made stutters read as several times the real speed
  - Doppler (`audio_engine_doppler`: 1 = default, real, 4 = maximum, four times real. The scale was 0.25 = real until the user asked for 1:
    clients with the old `audio_engine_doppler_moved` cookie get their saved value x4 once (`audio_engine_doppler_real1` cookie)), road/wind, turbo/BOV from the env bank, pops logic
  - `audio_engine_reset_settings` (client): every engine player setting (`AudioEngine.PLAYER_SETTINGS` in sh_config: the client convars of
    cl_engine, cl_hud, cl_police) back to its default, printing each changed one's old value.
    The siren and horn have their own: `police_siren_reset_settings`, `car_horn_reset_settings`.
    `audio_engine_settings` (sh_config, both realms): prints every convar with its value (+ default where it differs): in a client's
    console theirs + the server's replicated ones (others "only the server can read it"), in the server console / rcon the server's.
    The engine's come from `AudioEngine.PLAYER_SETTINGS` / `SERVER_SETTINGS` (a new convar goes in one of them); the siren (cl_siren),
    horn (sh_horn) and debug module (sh_debug) append theirs through the generic `audio_engine/settings` hook { title, player, server }
  - pass-by swell (`audio_engine_passby`): other cars follow (5 m / distance)^curve down to 30 m (after the headroom; start/stop one-shots too), up to x2 at 2.5 m, all by speed
    (`pace` 5-30 m/s): curve 0.35 (-5.4 dB at 30 m) to 0.7 (-10.9 dB; steep on every car, slow ones stopped carrying), the part over 1 scales with pace and is held under a 0.95 peak;
    a car counts as 0.2 s of its speed closer (a 60 m/s pass is otherwise a blink); combustion cars at full pace are 5 dB down from the front, 3 dB up from behind (exhaust direction);
    `car.rushAmount` adds a road/wind whoosh within 10 m of cars over 12 m/s, after the headroom.
    Speed here = the car's own, capped at its speed relative to the listener: a car keeping pace beside you gets no swell, whoosh or
    exhaust bias (it drowned out your own engine). Sitting in a car, other cars are `CABIN_DB` 3 dB down, even with the swell off. The car you sit in (`car.listenerInside`) at speed (2026-12-15, the user; not yet heard in game): its engine loops (bands, limiter, turbo, blower, BOV) ease down from `CABIN_QUIET_FROM` 60 to `CABIN_QUIET_TO` 100 mph by `CABIN_QUIET_DB` 4 (smoothstep), (first person; in the car's third-person view, `GetThirdPersonMode` of the seat, they fall instead from `CHASE_QUIET_FROM` 40 mph, even in dB, to -`CHASE_QUIET_DB` 9 at `CHASE_QUIET_TO` 140: the user, the Furai too loud at speed, first person kept), its wind `CABIN_WIND_DB` +6 (the wind was nearly silent: ~-80 dBFS at 100 mph against the engine's ~-14). The env bank's wind.wav and road.wav are `dev/env_loops/env_loop.py <root> [wind|road] --write` (plain Python; 2026-12-15): the old loops (wind 3 s, road 2 s: seamless, but a dip and swell each pass, wind ~6 dB, road ~3 dB, short enough to hear repeat; "I can still hear it when it loops", the user: the road, ~50 dB over the wind at speed) re-rendered as 11.9 s of noise with their average spectrum and random phases (periodic by construction) and a slow drift in whole cycles (wind +-1.6 dB, road +-0.8), same RMS; also writes their peaks into cl_baked.lua. Run each once (a re-run starts from the new loop).
    Doppler and swell apply unless you're in the car and looking from it (a camera view entity counts as outside);
    `CAR_EMOTION` cars get sound level `AudioEngine.EMOTION_SOUNDLEVEL` 92 (others 85, economy 80)
  - the `vehicle_guage` pose follows the revs (tach needle), except on `AudioEngine.GAUGE_PARTS` cars (sh_carlist): 14 TDM models
    also animate wings/vents on that pose (flapped with the revs; Source's speed value folds the R8 Plus/LaFerrari wings back
    down near the top). Those follow speed through per-model {rest, up} pose ranges: up from `AudioEngine.WING_UP` 0.7 x top speed,
    down under `AudioEngine.WING_DOWN_MPH` 30 (`config.topSpeed`, km/h). The server picks the position (`AudioEngine.WingPose`, sv_engine `Tick`) and sends it in 0.02 steps
    (NW2 `audio_wing`, set only when it changed); cl_engine glides to it at `AudioEngine.WING_RATE`. Parked cars (physics asleep, no driver) with
    settled wings are skipped (`vehicle.audioWingsSettled`; `audio_engine_wingflap` clears it). sv_handling's traction tick skips cars
    with no driver once the power trim is back to 1 and no limiter is set. Source writes its speed value to this pose in the driver's move: writing
    ours over it server-side stuttered on real servers (fine in single player), set in Think it lost to the networked value. Both this and the tach pose are applied in the car's `RenderOverride`
    (`ent.audioGaugePose`, chains any existing override)
  - brake wings `AudioEngine.BRAKE_WINGS` (P1, SLR, Regera; sv_engine, bone manipulation): S held 0.15 s rolling forwards over 15 mph (speed along the nose: reversing never counts) tilts the flap
    (up in ~0.2 s `WING_FLAP_RATE` 5, folds ~0.4 s; the user: was 0.5 s / 2, too slow; the P1 wing's rise out of its tuck, `WING_MAIN_RATE` 0.8, is a separate animation, left as it was) (P1 `spoilerbrake`
    pose, SLR `spoiler` bone 22.5 deg: its airbrake pose compiled empty); the P1 wing sits tucked (`tuck` = per-bone pos/ang, placed
    with the sandbox bone editor) and rises by the spoiler speed rules (`AudioEngine.WingSpeedUp`) only; its flap tilts only with the wing all the way out
    (the user: braking with the spoiler down raised it), and the wing stays out until the flap has folded.
    Regera (2026-12-08): `Wing01` has no animation and is modelled flush on the deck: `raise` (the opposite of `tuck`: offset reached
    once out) lifts it 8 in, its flap pitches it 25 deg about its mid-chord pivot (pos and angles on the same bone, each set by one of
    them). Read from the model (bone axes = model axes), not yet seen in game. The Chiron's wing has no bone (body mesh): it can't move;
    none of the five new cars moves anything on vehicle_guage.
    `audio_engine_bonedump` (superadmin) writes the car's bone manipulations to data/audio_engine_bones.txt; `audio_engine_wingflap`
    shows the flap for 10 s. `lua_run` lines over ~255 chars are cut, and pasting several lines joins them
- `cl_hud.lua`: the instrument cluster (the old panel is gone), centred at the bottom of the screen, no panel behind it
  (the user's), from the user's design canvas "Speedometer HUD" (claude.ai artifact 9u8bvacxqDaVy57zJ6s3tr: artboards A classic, B
  floating arc, C motorsport strip, A2 classic + police, A3 60s vintage, A4 80s digital, A5 German hatch, D modern digital, D2 wide-screen, D3 angled display; positions are its pixels x `CLUSTER_SIZE` x screen height / 1080 x
  `audio_engine_hud_scale`; the 1000 x 460 ones all use A's box, so they sit in the same place; the rev counter is always on the left of the speedometer, the user's: D, A5 and D2 were mirrored for it, in the design too). `audio_engine_cluster` 0..9 (the user's order: 1 = A, 2 = D,
  3 = A5, 4 = A3, 5 = A4, 6 = D2, 7 = D3 (its hexagonal screen and bezel drawn at `H.screenAlpha` 0.99, barely see-through: the user's, 0.8 and 0.9 were too much; the sweeps go through the stencil, their rectangles overlap, 8 = B, 9 = C; not yet seen in game); 0 = automatic = A; client, NOT archived: every load starts on 0).
  Clusters with emergency-light controls (`CLUSTERS[id].police`: A, D, A5, D2, D3 (its STATUS column): LIGHTS / SIREN in its centre panel over the warning / "Systems OK" line; its speed / revs / fuel are rings of bars on two round faces, solid digits (the design's outlined ones: the user didn't like them), every lamp in the centre panel (the user's design: outside the faces their grey was lost on bright scenery; dark pods were tried first), the gears N..top round the rev ring's foot) show them in any emergency car (a light bar or built-in lights, NW2 `audio_lightbar`:
  police, fire and medical, `EMERGENCY_SCHEMES` by `audio_lightscheme`; not unmarked cars): each scheme's siren buttons are named for its tones
  (police WAIL / YELP / PHASER, fire WAIL / YELP / PHASER matching FIRE WAIL ..., EMS WAIL / HI-LO / YELP matching EMS WAIL, HI-LO, EMS YELP: the
  siren module's tone names through `audio_engine/lights-label`; the third = the horn key's tone), CODE 2 / D's dot in the bar's second colour
  (blue, fire yellow, medical white). A becomes A2 (its palette `A2`, a metatable over `A`, + the panel), D shows LIGHTS (dot red/blue with the car's sides) / SIREN in its centre panel (other cars: the panel shrinks to just round the fuel),
  A5 CODE 2 / CODE 3 and WAIL / YELP / PHASER buttons (LED strip, flashing with the lights) under its LCD; elsewhere the light mode stays in the status line.
  Every cluster has a check-engine lamp (the user added it to the design): lit while the engine isn't running (off / starting), `engine` in the cluster-lights hook.
  New clusters' dial numbers are ~3 px over the design's (as A's). A2's panel: WAIL / YELP / PHASER lit by the
  `audio_engine/lights-label` hook's answer (the siren module returns the playing tone, PHASER while the horn plays its honk tone),
  CODE 2 / CODE 3 from NW2 `audio_lights`, the bar's LEDs flashing like the design. Dials scale per car (tach to redline + 500, red
  from redline; speedo from `config.topSpeed` x 1.1). Roboto Condensed (ships with the game) for the design's Barlow / Chakra Petch.
  Indicators, hazards and headlights are lamps on the cluster only, nothing on the car (the user's: "ready to be implemented into
  PERP"): left click = left indicator, right click = right, both within 0.15 s = hazards, F = headlights, Space = handbrake lamp.
  PERP's own vehicle methods win where they exist (IsIndicating / GetIndicatorDirection true = left / HasHazardLights /
  GetHeadlights / GetFuel 0..10000, low under 1000 / IsHandBraking;
  the indicators tick (the user: only for the driver and passengers): the driver's client sends its indicator mode on a change (net
  `audio_engine_indicator`, sv_engine: NW2 `audio_indicator` 0 off / 1 left / 2 right / 3 hazards, `audio_indicator_at` = when it
  went on, the flash starts lit then for everyone), every rider (`AudioEngine.RiddenCar`) plays a generated clock-like "tic" as the lamps
  come on and a lower "toc" as they go off (the user's pick of four takes; ringing tones + a thump were funny, filtered noise + contact bounces too clicky, dull and sharp), 2D on the listener (CreateSound on LocalPlayer, level 0), `audio_engine_indicator_volume`
  0.5; cars with PERP's own indicator methods keep PERP's tick; rebuilt on PostCleanupMap / `audio_engine/restart-sounds`. Not yet heard in game; `vehicle.indicatorOn` = PERP's flash phase, read from PERP's
  cached client Lua), and the `audio_engine/cluster-lights` hook (vehicle, lights { left, right, hazards, headlights, fuel 0..1,
  handbrake, engine }) can fill them in. No PERP: fuel shows full. Lamps just light up (the user: no circles round them); only the indicators keep a soft glow disc (`indicatorGlow`). A's dial numbers are 25/25/21 design px (the user: the design's 19/18/16 were small); A2's panel is buttons only (the user took the siren icon and LED strip off): WAIL / YELP / PHASER 80 x 30, CODE 2 / CODE 3 100 x 30, 16 px plain text (the design's 10 px with a blurred glow came out smeared); PHASER red like CODE 3; the active CODE button flashes with the car's own lights (`AudioEngine.PoliceSideLit(vehicle, side)` in cl_police, its isLit timing, either side), dim between flashes;
  on the classic CODE 3 blinks once a second instead (`CODE3_BUTTON_BLINK` 1 s, lit the first half, on `AudioEngine.LightPhaseTime`; the quick flashes flickered it, then 0.5 s was still too fast, the user); text drawn on whole pixels. Needles move like a stepper-motor gauge (`stepGauge`; the user: jittery on the speed limiter, then "should move robotically and not sway"): the value filtered (`SPEED_GAUGE` 0.25 s / `RPM_GAUGE` 0.15 s), the needle holds until that is `band` away (0.8 mph-or-km/h / 120 rpm), then travels to it eased at slowest..fastest per s and stops; digits show the needle (rpm in 50s). Offline: a cruise wobbling +-1 mph / +-150 rpm moves the needles ~0-2% of frames; pulling 10 mph/s the needle trails ~3.5 mph; a 6500 -> 4000 gear change lands in ~0.7 s. The speed needle no longer steps (the user: clunky, moved in steps, fast cars fluctuated a lot): its speed is a least squares line through the last `SPEED_FIT_SECONDS` 0.3 s of positions on CurTime (`fittedSpeed`; the frame-to-frame position speed jittered more the faster the car); the needle follows smoothly over `SPEED_NEEDLE_TIME` 0.15 s, the digits move once it is `SPEED_DIGIT_HOLD` 0.6 past them. The rpm needle (A, A2) keeps `stepGauge`, but once caught up it follows while the revs keep moving one way faster than `drift` 40 rpm/s (rate over `rateTime` 0.3 s; the user: at top speed it went up in steps; offline a 50 rpm/s climb is followed within the band, a +-150 rpm cruise wobble and limiter bounce still hold it); B's rev bar, C's LED segments, D's lit arcs and A4's blocks follow `smoothRpmValue` (`RPM_SMOOTH_TIME` 0.05 s, digits held `RPM_DIGIT_HOLD` 75 rpm; `CLUSTERS[id].smoothRevs`): with the stepper value they moved in steps (the user: A fine, the other two buggy). Not yet seen in game. Engine-off prompt and (unless the cluster shows the police controls) the light mode sit above it.
  Speed limiter on every cluster (the design's, `Limiter` in cl_hud): a "LIM 70" badge (limit in the HUD's units) where the design puts it, outlined
  in the cluster's dim colours, filled amber with dark text once the car is held at it (within `Limiter.REACHED_MPH` 1 mph, or `audio_limst` 2);
  round speed dials (A/A2, D, A5, A3, D2) and D3's speed scale also get a 4 px mark at the limit (dimmed until held at it). D3 has a "Limiter"
  status row instead of a badge, and its Fuel row carries a level bar along its foot (the design's latest). The old "LIMIT n mph" text above the cluster is gone.
  Offline render check (mocked GMod -> SVG -> headless Chrome) lives in the scratchpad, not the repo.
- `sv_engine.lua`: ignition, run by the server.
  - Engine off on entry; start key `audio_engine_startkey` (default R; polled by cl_engine, which sends `audio_engine_toggle`: the server's
    PlayerButtonDown rides on usercmds and missed presses). A press within 1.5 s of starting can't switch it off (`START_LOCK`: at 150 ms ping a second press did). Getting out leaves it
    idling (`audio_engine_keeprunning` 1, default, not archived: a saved 0 from the old default overrode it); getting back in drives off.
  - The server runs `Drivetrain.StartSequence` and keeps `EnableEngine(false)` until the start-up reaches idle.
  - Parking brake (`updateParkBrake`, NW2 `audio_parkbrake`, default on = Source's driverless handbrake): getting out with the engine
    on, it's on if Space is held as you get out, else off; engine off (or starting) in the car, Space toggles it (switching the engine
    off: on if Space is held then), getting out keeps it. Off = neutral, the car rolls (woken on exit; a released one is released
    again every Think while driverless). Engine off it's set on Source's controls every Think (+ throttle 0); driving, Space is
    Source's handbrake and the latch is off. The cluster's handbrake lamp shows it while the engine isn't running.
    Released = SetHandbrake(false) + ReleaseHandbrake() (Source holds a driverless jeep's handbrake on: getting out with it off,
    the car stayed braked, the user), also the tick after getting out. On when a car spawns (the user, 2026-12-08: it was off and new cars rolled away) and off on getting in, always
    (the user's rule: only on if switched on with the engine off, or Space held getting out with the engine on). What held the cars
    (the user: getting out without Space, the car stopped rolling) wasn't the handbrake: vphysics `CVehicleController::Update` turns
    throttle 0 + brake 0 + no handbrake into brake 0.1 (~0.2 g, sign flipping at a standstill: holds a car on slopes and against
    pushing). Released, the car gets `COAST_THROTTLE` 0.001 (~10 N) signed by `GetOperatingParams().speed` (against the roll Source's
    "overcome gravity" hack would lock the wheels), set every tick for `PARK_RELEASE_SECONDS` 1 after getting out (exit's
    TurnOff -> ResetControls puts the handbrake on after the hook) and while its physics are awake. Source code checked: SDK 2013
    vehicle_base / fourwheelvehiclephysics / hl2 vehicle_jeep, vphysics physics_vehicle.cpp (nillerusr/source-engine).
    With nothing slowing it (and the coast throttle nudging it along its roll) a released driverless car rolled on and on, "as if
    weightless" (the user): it gets a rolling resistance, `AudioEngine.PARK_ROLL_DECEL` 0.6 m/s2 off its speed along its nose every Think
    while awake (a real car in neutral ~0.15, Source's driverless brake ~2): a push or a gentle slope dies out, over ~3.5 deg it still rolls.
    Engine off, Source doesn't steer: sv_handling's tick puts the model's steering (`state.steer`) on with `SetSteering(-steer, 0)`.
    The user's design; not yet run in game (whether Source re-applies a driverless handbrake by itself is unknown).
  - Also: `audio_engine_autostart`, input bits NW2, `ApplyPerformance` (accel/top speed), the tuning net message.
- `sv_cruise.lua`: speed limiter (was cruise control). Middle mouse on at exactly the current speed / off; mouse wheel moves the
  limit to the next 5 mph step (`StartCommand`: `cmd:GetMouseWheel()`). The driver's own W drives: from `band` 6 mph under the limit
  the horsepower is trimmed (`vehicle.audioLimiterPower`, sv_cruise's `powerTrim`, applied in `ApplyPerformance` on a 0.02 change) by tracking a wanted acceleration
  `k` x (mph to go), which finds the holding power for any car (a PI on the speed error overshot 1-2 mph). Over the limit (lowered,
  downhill): power off and a braking impulse from 0.6 mph over until 0.15 (0.6 + 0.7/mph, max 3.5 m/s2: 60 to 40 mph in ~2.5 s).
  Exit/engine off cancel. NW2 `audio_cruise` (limit, mph) for the HUD ("LIMIT"), `audio_limst` 0 free / 1 holding (sounds like
  steady part throttle, `inp.cruise`) / 2 over (throttle shut). `audio_engine_cruise`.
- Handling (the user scrapped the old assists, sv_stability / anti-spin / traction control / lock at speed, for this): every car's motion
  is the server's alone (Source's jeep: engine, brakes, suspension, all collisions), so crashes between players agree. The average PERP player has 150 ms ping: a key shows ~0.25 s late (half ping up, half down, cl_interp 0.1).
  - `sh_handling.lua` (`AudioEngine.Handling`): the model, plain Lua on numbers (no Vector/Angle: no allocations, and it runs offline).
    Bodies { px.. position, vx.. velocity (in/s), ax.. model x axis, bx.. y (left), cx.. z (up), yawRate (deg/s, left +), groundShare,
    controlShare }. `Control` per tick: keyboard steering ramps (`steerRate` 7 / `steerReturn` 8 / `steerReverse` 9 per s; were 4.5 / 6), the yaw rate
    follows a bicycle-model target (on grip: the target eased at `yawFollow` 12/s (was 8: ~0.5 s to the full turn) and the car put on it every tick, `state.yawTarget`, sent to the
    driver; closing 12% of the gap a tick, Source's tyres held it well short: "barely turns" at 40-70 mph; not yet run in game; handbrake/drift:
    drawn at their follow rates) (lock `lockSlow` 32 -> `lockFast` 5 deg by `lockFadeSpeed` 40 m/s (was 30: the lock, not the tyres, capped the turn at 40-60 mph, the user found cars stiff there; full lock now 86 deg/s at 40, 74 at 50, 65 at 60 mph on a 3.4 m wheelbase, was 68 / 60 / 49; measured in game at the old values: set = measured), wheelbase from the
    attachments, `AudioEngine.CarGeometry`, moved here from sv_stability) capped at `grip` x g / speed, and sideways speed goes at up to
    `grip` g towards a rolling car's (the rear axle along its wheels: the middle moves into the turn at wheelbase/2 x yaw rate; slip
    angles are the rear axle's): held at 0 it set the rear tyres across their path, Source's tyres fought the model and W-held turns bled
    speed, as the old sv_stability's turn-in help / side grip did (both were off there for it); 0 in a handbrake slide or drift.
    The car's speed is never raised (no launching). Handbrake (Space, forward): grip x0.35, rotation x1.6,
    follow 2/s; over `driftMinSpeed` 7 m/s starts a drift that lasts while the slip angle > `driftHold` 10 (grip x0.6, follow 2.5);
    past `spinAngle` 70 it's caught. Under `minSpeed` 1.5 m/s (+ `fadeSpeed` 3) Source alone. `AudioEngine.HANDLING` (debug-tunable, also
    sent to clients: Global2 `audio_dbg_handling`), per car `AudioEngine.CAR_HANDLING[name]` (sh_carlist: CAR_EMOTION grip 1.3, ECONOMY 1.05,
    others 1.15; CAR_EMOTION also `downforce` 0.5: grip x (1 + downforce x (speed / `downforceSpeed` 50 m/s)^2, capped at 1),
    `Handling.GripAt`, the user asked fast cars to turn more at speed: 15 -> 22 deg/s at 50 m/s); every car: `cornerGrip` 0.5 (x grip on the keys' turn, not slides: `Handling.SlideGripAt`), all of it to
    `cornerGripFrom` 11 m/s, none from `cornerGripTo` 36 (smoothstep): the turn went from the lock's to grip's at ~20 mph and the circle doubled
    by 30 (the user: "instantly stiff at 25 mph"); full lock now 85 deg/s at 25 mph easing to 51 at 40, 28 at 60, unchanged from 80. `sideHold`
    1.15: sideways held that much over the turn (it's held on its target every tick, so at the limit it drifted wide). Source's DegreesFast
    is now fitted to the model's turn at FastCarSpeed x1.1 + 0.5 (at most DegreesSlow; was at most the script's DegreesFast).
    `turnFloor` (every car 53, AudioEngine.HANDLING: per car it left lower tiers turning badly at 50 mph, the user: the turn shouldn't follow
    a car's class; `Handling.TurnLimit`): the full-lock turn at least turnFloor deg/s at `turnFloorSpeed` 36 m/s,
    x (that / speed)^`turnFloorPower` 0.7 elsewhere (0.5 left 50-60 mph short) (the user: the SLR should do a tight 180 at 80 mph; tyres alone gave 26 deg/s, a 180 in 7 s;
    now 3.9 s, 2.8 at 40 mph), the sideways grip raised to cover it. Control also returns `forwardChange` (4th): the sideways change only
    turns the velocity, the speed is kept (pushed along the right alone, a held turn gained speed: offline the SLR circling from 20 mph
    reached 60 in 10 s), read through `Handling.SettingsFor` (HANDLING is the same table over a Lua refresh, set to the file's values on every load, the debug
    module putting tuned values back on top: it follows `AudioEngine.HANDLING_DEFAULTS`; it kept its own copy from its first load and put every
    value back to it on each refresh, so a changed default never reached a running server, the SRT-8's turn floor; CAR_HANDLING is built anew
    on every load; a live proxy: the car's CAR_HANDLING entry, then HANDLING, read on every access; it copied the
    entry once, so cars spawned before a Lua refresh kept old values: the SLR's turn floor never arrived). Buttons are a number (1 W, 2 S, 4 A, 8 D, 16 Space; no bit lib).
    `audio_engine_drivemodel` (replicated, archived, default 1) is created here.
  - `sv_handling.lua`: on spawn `AudioEngine.PrepareHandling` (before `captureBase`): body lean (`steadyRoll`, also in RebaseHandling, every car, model on or off; 2026-12-15, the user: cars leaned too much): each axle's anti-roll bar at least `HANDLING.antiRoll` 1 x its spring constant (PERP: all 380 axles had a weaker one, mostly 0; test_car 120 bar / 110 spring), debug-tunable, cars spawned after; not yet run in game. PERP base physics from generated `sv_perp_physics.lua` onto
    cars on `test_car.txt` (as ratios to test_car's values: keep the `TEST` table in step with the file), nothing else changed except, where
    the model runs (`steerForModel`, also in RebaseHandling; the drivemodel convar's change rebases every car), Source's steering: turnThrottleReduce 0
    and degreesFast = the model's grip-capped turn at `STEER_FIT_SPEED` = FastCarSpeed 35 mph (`Handling.TurnAngle`, ~7.5 deg; PERP ~11; fitted at 25 m/s, ~3 deg, Source held 3 deg from 35 mph where the model asks ~7 and cars under throttle hardly turned): both braked cars in a turn
    (throttle cut up to 90%, front tyres scrubbing across the path). Source's steering rates are the model's too (`steeringRate*` = steerRate,
    `steeringRestRate*` = steerReturn, brake/throttle/boost factors 1): at a script's ~2-3/s its wheels were still turned ~0.3 s
    after letting go and kept rotating the car between ticks, which the prediction (since removed) couldn't know (drawn car short in turns, snapping
    round on release, the user). Other cars' wheels (Source's pose) now reach full lock in ~0.14 s. `audioScriptParams` stays the script's own; adds the
    PhysicsCollide callback (`audioImpactAt` on a velocity change over `impactSpeed` 120 in/s, not floor/ceiling normals: the model is off
    `impactHold` 0.35 s, eases back over `impactEase` 0.5). Tick: on driven cars (`AudioEngine.DrivenVehicles`, kept by sv_engine's
    Think; sv_engine's OnEntityCreated only times jeeps), reads the physics, ground share from `GetWheelContactPoint`
    (trace fallback), runs Control and applies it (`AddAngleVelocity` local z, `AddVelocity` along the right; tried and reverted for the Furai
    climbing walls: a wall check leaving pushes into walls out (scraping a wall should still slow the car) and the push laid flat (it
    didn't help, and measured along the car's right but pushed flat, on cambered roads it never converged and dragged the car, a Mini
    struggled up a forest hill).
    Control's `forwardChange` only takes speed off (a held turn gains none), never adds it: keeping the speed both ways turned a slide's
    (a wall's) velocity back along the nose at full speed, and scraping a wall the car kept its speed and climbed it. Obstructed
    (`blockedYaw` 15 + `blockedShare` 0.5 x the turn under what was set last tick, `state.yawSet`): `blockedTime` 0.3 s of the gentle
    yawFollow pull instead of the every-tick hold, only while touching something (`body.touching`: a side PhysicsCollide, any speed, within
    `contactHold` 0.5 s, `vehicle.audioContactAt`; without it Source's own tyres taking the rotation back tripped it and cars turned much
    less, the user's "used to turn a lot better"; not yet run in game); controlShare 0 on spiked cars,
    `carConfig.stability == false`, or with the convar off. The model runs on the driver's newest keys, as Source has them (`player:KeyDown`).
    `AudioEngine.SetParams` checks the speed unit once (`speedsInMph`), not on every re-send. No vehicle params set while
    driving, except Source's wheels over FastCarSpeed (`matchSteering`, `AudioEngine.MatchedSteering`): the params get DegreesFast = the model's
    turn x1.1 + 0.5 deg at the car's speed and FastCarSpeed = that speed (`vehicle.audioSteerOverride`, put on by `AudioEngine.SetParams`,
    re-sent through ApplyPerformance every 2 mph / 0.2 deg; off under FastCarSpeed, getting out, model off). Source holds DegreesFast (~8)
    over 35 mph, where the model's turn shrinks (~1.2 deg at 112 mph): the front tyres braked fast cars in turns (the user, after downforce).
    The steering params' speeds are mph (Source compares them with the speed in mph). `SetSteeringDegrees` was tried first: it sets
    DegreesSlow too, and Source draws the wheels' turn as a share of DegreesSlow (full lock shown at any speed; the user: the wheels
    turned way too much, slow cars couldn't turn). Simulated on all 175 scripts: under FastCarSpeed identical, over it never under the
    model, excess over it at most 1.2 deg (3 between updates; was up to 17). Not yet run in game. Known, old: scripts with DegreesSlow
    under the model's lockSlow 32 (1970 Challenger 26, Carrera GT 28, ...) steer a few degrees under the model at parking speeds. `AudioEngine.RebaseHandling(veh[, params])` rebuilds `vehicle.audioBase` from `vehicle.audioScriptParams`, refreshes NW2
    `audio_vmax`/`audio_pwr` (`AudioEngine.RefreshCarStats`, sv_engine) and re-applies performance. `audio_engine_accel_log`, `audio_engine_handling_info`.
  - The driver's prediction (cl_handling, the server's input buffer and `audio_engine_drive` states, test_prediction /
    test_client_prediction) was removed 2026-11-26 (the user): on the dedicated test server it felt bad though the offline tests
    passed: the whole car drawn ahead put every client on a different street ("lagging behind a lot", "completely desynced"), and the
    heading-only version that followed rubber-banded accelerating. Cars are drawn where Source has them; the model only runs on the server.
  - Cars passing through each other ("nocollided" in multiplayer, model on or off; 2026-11-27): Source runs one physics step
    per tick (physics.cpp), at 22 tick 45 ms (tuned for 15): cars end up partly inside each other in one step, and once the
    hulls overlap vphysics stops treating them as touching (only IVP's weak rescue push once a step; stuck 3 s, both are put
    to sleep). Nothing in this addon disables collisions. `sv_car_contact.lua`: every prop_vehicle_jeep whose physics
    report `IsPenetrating`, paired with the other overlapping car whose box it's in (flat separating-axis test on the OBBs),
    is pushed apart along the shallowest axis, flat, at `separateRate` 8 /s per inch past `separateSkin` 4 in, at most
    `separateMax` 3 m/s, only the separating speed still missing, the lighter car moving more (AudioEngine.HANDLING,
    debug-tunable; separateMax 0 = off). And the model lets go on any car contact (PhysicsCollide with a vehicle, or a
    push apart: `vehicle.audioCarContactAt`): `carContactShare` 0.25 for `carContactHold` 0.15 s, back over
    `carContactEase` 0.4 s (held every tick it pressed the cars' corners into each other). Offline: a mock check of the
    push (scratchpad, not in the repo). Not yet run in game.
  - `cl_camera.lua`: the third-person car camera (a `CalcView` hook, registered cars in third person only): it orbits the car's middle
    (`CAMERA_RISE` 0.35 of its height up), not the driver's eyes (the user's), at `CAMERA_DISTANCE` 0.7 x the car's render bounds diagonal
    (the user's; 1.7 was too far), hull-traced off walls: pulled in at once, back out over `CAMERA_REACH_RETURN` 0.25 s. No mouse-wheel
    zoom (the wheel is the speed limiter's). Not yet run in game in this form (it was part of cl_handling).
    The lean levelling (`CAR_LEAN_LEVEL`, `audio_engine_lean_info` / `_set`) described in older notes isn't in the code (lost in a rollback).  - Speed limiter (`sv_cruise`) still trims horsepower through `ApplyPerformance`, nothing else does now.
- The server also has its own `sl65amg_cop.txt` (fixed copy given to the user separately).

## SL65 AMG RTU (separate addon, temporary)
`addons/sl65amg_rtu/`: the original example police car, its own GMod addon (copied into garrysmod/addons/ next to this one; GMod doesn't load
addons nested in an addon), not part of the final addon: delete the folder to drop it. Holds the model/materials (`models/plpd`, `materials/plpd`),
its handling `scripts/vehicles/plpd/sl65amg_rtu.txt`, the spawn entries (Vehicles > Police, skins 0-2) and `lua/sl65amg_rtu/sh_car.lua`: its
`AudioEngine.RegisterCar("models/plpd/sl65amg_rtu.mdl", ...)` (shift points, stability, wheel radius; plain Lua), included by its autorun file
once `AUDIO_ENGINE.RegisterCar` exists (autorun goes in name order, else at Initialize), which also gives it the trumpet horn in `CAR_HORN.CONFIG.models`.
The core never names it. The dev harnesses still use it as their test car: they dofile sh_car.lua after sh_config.
`dev/baker/check_syntax.js` also compiles `addons/*/lua`.

## Police lightbar
The bar is PERP's, `models/perpheads/props/police_lightbar.mdl` (PERPHeads content, workshop 2897742669: required, the user), referenced
from its content. Since its 2026-12 update every LED cell is its own material (`led_<l|r>_<f|r|s>_<n>`: L = -X the driver's side, F front /
R rear n 1..4 from the middle, S the rounded end 1..3; plain VMTs, PERP lights them from Lua: `VehicleMaterials` + `LIGHTBAR_CELLS` /
`LIGHTBAR_PATTERNS` in its gamemode, which also has their positions and normals). `AudioEngine.LIGHTBAR_CELLS` = that bar is there.
- The cells light themselves, in VMTs (the user: not Lua; a Lua material proxy was tried first): the server puts this addon's
  `materials/police_lightbar/flash_small_<colour>_<code2|code3>_<a|b>.vmt` on each cell (`AudioEngine.LightbarCellMaterial` in sh_police,
  `AudioEngine.SetLights` in sv_police: `SetSubMaterial`, networked, set on a mode change only; every `audio_lights` change goes through it),
  whose Source proxies (CurrentTime, Add, WrapMinMax, LessOrEqual) run the pattern into `$frame` of `leds_small.vtf` (5 frames: 0 unlit,
  1 red, 2 white, 3 blue, 4 yellow; the user's PNGs; lit frames' alpha = the `$selfillum` mask; every cell maps it whole, UV 0..1).
  Driver's side red, passenger's the scheme's (blue / yellow / white); cells 1-2 and 3-4 of a face in opposite wig-wag halves, the ends with
  3-4. Phase = EntIndex % 2, half a period later (`AudioEngine.LightPhaseTime`, which cl_police's drawn lights, glow and the HUD's
  `PoliceSideLit` use too): neighbours alternate. No centre lens: no CODE 3 centre double flash on a bar (the glow skips it).
  `dev/police_lightbar/` (README): `make_vtf.py`, `make_vmts.py`, `check_cells.js` (the real Lua + the VMTs' proxies against cl_police's
  `isLit`, 126,720 cell frames: 0 differences). Nothing is drawn over the bar. An older PERP bar without cell materials stays unlit.
- PERP's colours differ: its left (driver's) side blue, right red (fire yellow / red, medical white / red); ours not changed.
- Until 2026-12-08 this addon shipped its own rebuild of the old bar (`police_lightbar_leds.mdl`, lenses lit by its skins, our own
  decompiler + studiomdl QC) and repaint copies of the bar's VTFs at PERP's paths (by then the old led_small / led_large, covering PERP's
  new ones): removed once PERP's bar had a cell material each (git history has them).
- Tester content pack `dev/package_testers.js` (the sounds the manifest uses + the addon's materials; no Lua, no SL65): checks that every
  material and texture its models use is in it (stops on a missing one). The "light bar for every player" change (resource.AddFile of
  the rebuilt LED bar, housing / plastic stand-in VMTs), made in parallel on the old rebuild, was dropped in the 2026-12-15 merge: PERP's
  bar takes its materials from models/jarheads/props/police_lightbar/ and .../lightbars/led_lightbar1/ (its $cdmaterials), PERP content.

## Police siren (separate module, may not stay)
Own loader `lua/autorun/police_siren_init.lua`, files in `lua/police_siren/`, studio in `dev/siren_studio/`: delete those three
to drop it. Never referenced by the audio engine and never calls it (the user wants them kept apart); it only reads the lights'
NW2 vars (`audio_lightbar`, `audio_lights`, `audio_lightscheme`: `PoliceSiren.LIGHTBAR_NW`/`PoliceSiren.LIGHTS_NW`/`PoliceSiren.SCHEME_NW`), so any car with a
lightbar (or built-in lights) has a siren. Fire and medical cars get their own tones (`CONFIG.schemes`): fire = an electronic
wail / yelp / phaser like a modern fire engine's (560 <-> 1200 Hz; the wail only to 900 Hz, the user's pick, 1.8 s up / 2.6 s down) with a brasher horn-speaker colour
(odd harmonics, light drive, a 1.2 kHz peak); a Q-siren style spin-up / coast-down growl sounded like an air raid siren (the user said no), medical = a higher, brighter electronic wail (emswail 720 <-> 1480 Hz, emsyelp) and the hi-lo. Global `POLICE_SIREN` (PS).
No horn (the user removed it). Tones copied from the reference recording the user picked (YouTube HKieGUH9pzg, "Police Siren Sound
Effect"), measured with an analyser in the browser: wail 613 <-> 1190 Hz, rise 1.5 s (spin-up, curve 0.25), fall 3.15 s (even in
log pitch), cycle 4.7 s; nearly pure: harmonics 2-10 at -25, -22, -34, -32, -42, -42, -54, -54, -61 dB, so a clean speaker (no drive,
no resonance). Yelp and phaser use the same range and colour. Easy to listen to for long, which the user asked for.
Tone sets (the user's): police cycle wail, yelp; EMS emswail, hilo; fire firewail, fireyelp. Horn override (`honkTone`, top
level for police and per scheme): police phaser, EMS emsyelp, fire firephaser. While a siren tone sounds, the car horn's key
(Alt) plays the honkTone instead of the horn, back to the siren tone on letting go; lights alone (no tone) = the horn.
`PoliceSiren.HonkTone(vehicle)` (sh_siren) answers the horn module's `car_horn/replace` hook (shared: the server then doesn't
charge that honk against the spam limit); cl_siren reads the key from the horn's NW2 `horn_on` / `horn_presses`
(`PoliceSiren.HORN_NW` / `HORN_PRESSES_NW`, a press = at least `HONK_MIN_OVERRIDE` 0.15 s) and, for your own car, the horn's
`car_horn/held` hook (no wait for the server). The honk tone is built as soon as the siren sounds; until then the siren tone
keeps playing. startTone cuts a fading patch of the same name on the car first (same entity + name = one sound to the game).
The siren studio plays it too (hold Alt with the lights on) and exports `honkTone` (scheme lines too).
In a siren car the spawn menu (Q) is blocked (`SpawnMenuOpen`), and the tone shows after the light mode on the engine's HUD through
the engine's generic `audio_engine/lights-label` hook (cl_hud; the engine still never names the siren).
- `sh_siren_config.lua`: `PoliceSiren.CONFIG`, written by the studio's export (the user pastes it back): volume, soundLevel (85, the engines' own: it was 88 = 85 + 3, the user lowered it, sirens carried too far) and
  `soundLevels[model]` (the user's: Cayenne 89, SL65 92; the 340i, M5 E60 and Charger SRT-8 were 94, then the base (88, now 85)
  (the user found the sirens carried a bit far); 95 was a touch far, 94 for all carried too far on the others, 86 lost to the SL65's engine), `distance` { full 20 m, at 150 m, volume 0.4 }: the siren's own fade on top of the game's (the user: "you can't really tell the
  distance"; the game keeps 85 dB at full volume ~16 m then 1/distance, and a near-pure tone gives no other cue; a muffled far
  version was ruled out: little change on a pure tone, and two copies cross-faded would partly cancel), even in dB over log
  distance, none inside; cl_siren `distanceGain`, sent when it moves over 0.005, glided 0.1 s; the studio's Drive past uses it,
  doppler (1 = real), attack/release (release 0.08: an electronic siren cuts off; 0.5 s with stopPitch 0.7, a motor wind-down, sounded wonky), stopPitch (pitch drop on fade-out, 1 = none), pitch,
  sampleRate, `lightTones` { CODE 2, CODE 3 }, `cycle`, `schemes[name]` { lightTones, cycle } (fire, medical; the studio keeps them
  through its export but plays the police rules), `cabin` { volume, muffle Hz }, `keys` { tone }, `tones[id]` (pattern of
  points { f, glide, hold, curve }, logGlide, harmonics, voice2, vibrato, tremolo, speaker). Must stay plain Lua (the studio runs it).
- `cl_siren_synth.lua`: plain Lua, game and studio. Glide shape `Synth.GlideShape`: curve < 1 eases out (1 - (1 - p)^(1/curve)),
  > 1 is p^curve. It was p^curve for both: the wail's 0.25 spin-up leapt 1.8 semitones in its first millisecond, a jump at the
  bottom of every cycle the user heard as a bad loop (the seam test can't see a pitch jump: `--test` now also fails a tone whose
  pitch moves over 0.75 semitones in a millisecond anywhere, across the seam too). The studio's pattern drawing mirrors it. Wavetable of the harmonics (bandlimited to the tone's top pitch), second voice,
  highpass -> tanh drive -> resonant peak -> lowpass (+ a 4-pole lowpass at cabin.muffle for the inside version). Seamless loops: each
  voice scaled to whole cycles per loop, vibrato/tremolo whole cycles, rendered twice and the second pass kept, peak 0.95.
- `sh_siren.lua`: `PoliceSiren.SoundingTone(veh)`: the driver's pick (NW2 `siren_tone`, valid while NW2 `siren_at` = the light mode it was
  picked in), else `lightTones[mode]` of the car's scheme (`PoliceSiren.Scheme`). `sv_siren.lua`: `police_siren_tone` (next in the scheme's cycle,
  then off), driver only, lights on. The driver getting out silences it, lights left on (the user): siren_tone "" at the current mode
  (`PlayerLeaveVehicle` on the car itself; passengers' pods have no lightbar), so it stays off back in until the tone key or a new mode.
- `cl_siren.lua`: builds a tone twice (outside / inside) in a coroutine (5 ms/frame; stored as the engine's loops are, one
  pre-roll sample [y_L, y_1 .. y_L] with loopStart 1: the game loops from sample 1, and without it every pass skipped y_1,
  a tick the user heard on the wail) the first time a car near sounds it (a failed one isn't retried); `sound.Generate`
  names carry `PoliceSiren.Serial` (lua refresh); one CSoundPatch per car (fade-in a frame after PlayEx; once a second it's checked with IsPlaying and restarted at full volume if the game dropped it; only the nearest `police_siren_maxcars` (12, 0 = all) sounding cars are heard, others released, back at 2 places inside: with many cars driving, the engines' loops took the channels and a siren, starting at volume 0, stayed silent), swapped in 0.15 s on getting in/out
  (without restarting the loop, the user: a car you sit in, or within `PARTNER_RANGE` ~30 m when its tone starts, plays both versions from
  the same moment, the unheard one at `PARTNER_VOLUME` 0.001 and the same pitch, so the swap is a cross-fade and the tone carries on;
  dropped past `PARTNER_DROP_RANGE` when you're not in it or if the game drops it; a car got into without one still restarts the tone)
  (driver or a seat parented to the car, and the view on the player: watching through a camera = outside, as the engine). Doppler from its own speed sampling (every siren car within `TRACK_MARGIN` 1.2 x the audible range, audio_engine_range at its siren level, tracked while silent too, `velocityTracks`, and a tone starts at its Doppler pitch: started at the plain pitch with an empty track, it swept to the Doppler one as it faded in, a "water drop" each time a passing siren started, the user, 30-car race; positions >= 0.05 s apart, gaps > 0.3 s and teleports
  dropped, smoothed); a siren already sounding when you start or stop hearing it (into / out of the budget, dormancy, first seen)
  fades over `HEARD_FADE` 0.5 s, not the tone's attack / release (the user: a "water drop" per car joining; `lastSoundingTone`),
  a tone switched on or changed keeps `CONFIG.attack`, the listener's too (the view entity or ply:EyePos(): global EyePos() in Think jittered), the pitch eased at 14/s,
  none inside the car. Tones are generated an octave low (rate sr/2) and played at pitch 200: Source pitch is whole percent, and on
  the near-pure tone 1 % Doppler steps were audible; so the pitch stays within 150..255 (-5..+4 semitones). Key `police_siren_tonekey` (q; alt/shift/ctrl = left one),
  `police_siren_volume`, `audio_engine_police_doppler` (0-2, x CONFIG.doppler 0.375: the user rescaled twice so the cvar's 1 is what they liked,
  first half of real (0.5), then that x 0.75; the user
  picked the name, it is the siren's).
- `dev/siren_studio/build.js [--test]` builds `dev/siren_studio.html` (wasmoon from dev/baker, opens from disk; Chrome automation needs
  it served over http). `--test` renders every tone in Node and checks length, peak and the loop seam. The page mirrors sh_siren's rules
  for its in-game test (Shift = lights), previews the inside version and a Doppler pass-by, and writes the export in the file's layout
  (header comment taken from the file). Saves edits in localStorage (`siren_studio_settings_v5`).
  Two views (`siren_studio_mode`): Easy (the default, the user: "so easy a child could do it") = siren cards, big plain-word
  sliders (how high / swoop size / speed / up-down balance / spin-up; soft-bright, clean-rough, thin-full, horn size, ring, one or
  two sirens, wobble, loudness), presets, Surprise me, Hear the old one (the file's version), Undo/Redo (also Ctrl+Z/Y), when it
  plays in game (police lightTones / cycle / honkTone), Copy for the game; Expert = the full editor. Easy stores nothing new:
  each slider reads the tone's own fields and writes only its own (`readDesign` / `writePitch` / `SOUND_WRITERS`, between
  DESIGNER-BEGIN/END), so the file format and the synth are unchanged; the file's 9 tones read back unchanged; glides are kept
  under 0.6 semitones a ms (the --test limit is 0.75). The page didn't load at all before 2026-11-29: three hint strings with an
  apostrophe in single quotes were a syntax error (since e068322).

## Car horns (separate module)
Own loader `lua/autorun/car_horn_init.lua`, files in `lua/car_horn/`, studio in `dev/honk_studio/`: delete those three to drop it.
Kept apart from the engine like the siren (never calls it; it only reads the `audio_engine_range` convar by name, falling back
to 250 m). Global `CAR_HORN` (`CarHorn`). Key: held `lalt` (`CONFIG.keys.honk`, the user's pick; client `car_horn_key`).
- `sh_horn.lua`: `CarHorn.HornOf(vehicle)` = `CONFIG.models[model]` or `CONFIG.default`, any prop_vehicle_jeep (passenger pods
  aren't: only the driver honks). NW2 `horn_on` + `horn_presses` (counted per press, wraps at 1024): a tap's press and release
  can land in one tick, the count still reaches every client.
- `sv_horn.lua`: net `car_horn` (bool, press/release), driver only, presses under 0.06 s apart ignored; off on PlayerLeaveVehicle.
- Hooks for other modules (the horn never names them): `car_horn/replace` (vehicle) -> true = something else plays this car's
  honk (the siren's horn override): no horn sound, no charge, horn_on still set so it hears the key; `car_horn/held`
  (vehicle or nil, held), client: your own key the moment it changes.
- Overuse (the user's pick; replicated `car_horn_limit` 1, `CONFIG.limit`): each player has `charge` 8 s of horn, drained
  while sounding + `pressCost` 0.15 s per press, refilled at 0.75 s/s (the user found the first 5 s / 0.3 / 0.25 / resume 1
  "way too much"); under `weakBelow` 0.3 of it the horn weakens to
  `weakVolume` 0.35 x / `weakPitch` 0.94 x (dying battery); run dry it's exhausted at once, croaks `croak` 0.15 s at its
  weakest, then presses are refused until `resume` 0.5 s is back; held over `relaxAfter` 4 s it eases to `relaxVolume` 0.6.
  The rules live in sh_horn.lua (`CarHorn.PressCharge/HoldCharge/ReleaseCharge/ChargeStrength/WeakFactors/RelaxFactor`),
  run by the server (Tick, only while someone honks; NW2 `horn_power` on the car, `horn_charge`/`horn_charge_at`/
  `horn_exhausted` on the player) and by the driver's client to predict their own horn. The studio mirrors them in JS (charge
  meter, "Overuse limit" box). No listener-side damping (the user said skip it). A single hold runs dry at ~8 s, easing
  down from 4 s.
- `cl_horn.lua`: builds horns ahead in a coroutine (4 ms/frame): the out version of every car within the silent range, the
  inside version of the car you sit in; a horn wanted before it's built goes next in the queue. One CSoundPatch per honking car:
  PlayEx at its volume (the attack is in the sound), loop while held, release = ChangeVolume(0, release.time) +
  ChangePitch(x release.pitch). A press sounds at least `MIN_HONK` 0.12 s; a new press while sounding restarts it (beep-beep).
  Each horn version is registered `COPIES` 4 times (samples shared) and a car's honks take turns: the game knows a playing
  sound by entity + name, so a fading honk's fade/stop killed a new one of the same name (the user: pressed twice, the horn
  never sounded again). Keep any sound that can overlap itself on one entity under distinct names.
  Your own car follows your key at once (not the server's echo; the count is still tracked so getting out isn't a "press").
  Generated an octave low, played at pitch 200 (half-percent Doppler steps, as the siren). Doppler from sampled positions,
  tracked while silent too so a honk starts at the right pitch. Fall-off `CONFIG.distance` { full 0.1, at 0.6, volume 0.3,
  silent 1 } in shares of the engine's range at the horn's soundLevel (the user's spec: loud close up, 30% at 60% of the
  engine's distance, still falling), x Source's own falloff; inside: cabin volume, no fall-off/Doppler. Nearest
  `car_horn_maxcars` 8 honking cars heard (yours always). Revived once a second if the game dropped it. Key ignored while
  typing, in menus or unfocused (alt-tab lets go). Client: `car_horn_volume`, `car_horn_doppler` (x CONFIG.doppler 0.5: the user's, half real is the new 1), `car_horn_maxcars`, `car_horn_key`.
  Offline check: a mock (mocked GMod + the real config/synth/cl_horn under the baker's wasmoon) is not in the repo.
- `sh_horn_config.lua`: `CAR_HORN.CONFIG` (volume, soundLevel, sampleRate, cabin, keys, `default` horn, `models[model]` = horn id,
  `horns[id]` { units { f, level }, harmonics, strike, rasp, air, jitter { rate, depth }, shimmer, grille, roughness, growl, flutter,
  direct, resonances { f, q, level }, attack { time, pitch, curve }, release { time, pitch }, speaker (+ asymmetry) }), written by
  the studio's export. Must stay plain Lua.
  Horns (the user kept these; a meep and a klaxon were dropped): dual (disc pair 415/520), trumpet, sport, american, airhorn
  (semi truck: two trumpets, the user's 190/246.4, 24 brassy harmonics, roughness 35 cents + growl 0.2 + heavy rasp, no
  grille, a ragged 0.12 s start with only a 5% pitch rise), police (a siren amplifier's electronic "air horn" through its PA speaker: `sweep`, a square wave swept
  `low` -> `high` and back `rate` times a second, `rise`/`hold` shares, `riseCurve`/`fallCurve`; the rate is the buzz you hear.
  Federal Signal patent US4980837: 500 -> 1650 Hz in 2.2 ms, hold 1.1, back over 8.4 ms, 85/s. Set from the user's recording
  (police Dacia Logan): 68.5/s, ~540 <-> 1200 Hz, rising slow then fast; PA speaker 500-1500 Hz, an 850 Hz body resonance at 1.5 with direct 0.59 (the user's tuning); the user: "perfect". `unlimited = true`: never runs out (the user's ask; `CarHorn.Limited(vehicle)` is false for it, server, own client and studio).
  A first try as a diaphragm horn at 156 Hz (from YouTube iG55bsscAHA) didn't sound right to the user; the user tunes it in the
  studio, which has a sweep section and presets; a sweep horn saved there before sweeps existed is replaced by the file's). Police cars: `CONFIG.scripts[script]` (horn per vehicle script, over `models`: the police cars share
  their civilian models; sv_horn reads the script on spawn, AudioPerpScript first, and sets NW2 `horn_id`, `CarHorn.ID_NW`,
  which `HornOf` checks first) for every police vehicle: the 9 marked cars, the Crown Victoria Unmarked, the BearCat, the SWAT Stockade and the Transit Prisoner Transport (own models also by model); the SL65 RTU addon picks it when
  it exists. Alt plays it; while the siren sounds Alt still plays the siren's honkTone (the user's pick).
  `models`: a horn per car model, picked by what the real car would have (the horn module doesn't read the engine's car list):
  trumpet = German/British luxury and classic GTs (Mercedes, BMW, Aston, Jaguar, Range Rover, Maserati, Lexus, Cayenne,
  Veyron, the 250s and Miura), sport = supercars, american = US cars/trucks/work vehicles (+ Holden, DeLorean, Tesla),
  airhorn = Fire Truck, Courier Truck, SWAT Stockade, Lenco BearCat (the user's pick); the other 62 (European/Japanese everyday cars, vans) the default dual. The user said a three-trumpet major chord and a smooth
  0.2 s glide up from 0.75 sounded "harmonic, not like an actual air horn, especially the wind up": no musical glides or chords.
  The user found the first versions "way too artificial" (the trumpet "out of GTA:SA"): they were dead steady with the note
  loudest. Now every horn has jitter (each unit's own random pitch drift), shimmer (per-cycle level) and, on cars, a grille
  (bumper reflections), and the disc horns' harmonics are weak at the note and loudest around 2-3 kHz, like a real disc horn.
  The user then still found them "very cartoonish", not fitting the game. Now (the 4 car horns; the air horn stays as the user
  tuned it, its new fields neutral: strike 0, direct 1, no resonances, asymmetry 0, rendering bit-identical to before):
  no pitch gestures (attack 10-15 ms from 0.97-0.98, was 20-35 ms from 0.92: a "bwah"; release 25-35 ms at pitch 1, was a fall
  to 0.94-0.95: a "boop"; jitter 3 Hz / 3 cents, was 8-10 Hz / 8-10 cents, a vibrato), and a source-filter horn: `strike` 0.8-1
  (harmonics in cosine phase: a kick each cycle), nearly flat harmonics (n^-0.35..0.5), the kicks ringing fixed `resonances`
  (disc: 2350/3500/1100 Hz Q 6/8/2, direct 0.25; sport 3000/4400/1400; trumpet 1250/2500/620 broad, direct 0.5; american
  "seashell" 1700/2900/800, direct 0.35) so each cycle is a knock + short ring that varies with rasp/roughness (4-6 cents),
  `asymmetry` 0.2 for the pair's difference tone; drive 3.2-3.5 on the disc/seashell horns keeps the loudness within ~1 dB
  of before (asymmetry costs peak headroom: 0.4 was 2.5 dB quieter). Not yet heard by the user in game.
- `cl_horn_synth.lua`: plain Lua, game and studio. One sound per horn: the attack (pitch scoop + level rise), `SETTLE_SECONDS`
  0.05 steady, then a `LOOP_SECONDS` 2 s seamless loop (every wobble and noise read by the position in the loop, units tuned to
  whole cycles; the settle is fed exactly what the loop's end is, so filters and grille wrap in the same state; `--test` checks
  that the two match); returns `loopStart` for `sound.Generate`'s loopStart. Rasp = noise burst each cycle where the diaphragm hits
  its stop. Chain: units (+ air) -> highpass -> `resonances` (band passes, peak 1, + `direct`) -> drive (tanh, `asymmetry` offset,
  then a 20 Hz DC block) -> peak -> lowpass -> grille -> cabin muffle. Without resonances the bare harmonics pass (direct 1). The release isn't rendered: played as a volume fade + pitch fall (in game ChangeVolume/ChangePitch over release.time).
- `dev/honk_studio/build.js [--test]` builds `dev/honk_studio.html` (as the siren studio; `--test` checks every horn, outside and
  inside, for length, peak and the loop seam). Hold the honk key or the Honk button; "Beep beep" = two taps. Saves edits in
  localStorage (`honk_studio_settings_v1`).

## Debug module (not part of the final addon)
`lua/audio_engine_debug/`, loaded by audio_engine_init.lua when the folder exists (delete it to ship). On by default (`audio_engine_debug` 1, shared; 0 = off);
superadmins, listen host or single player (`EngineDebug.Allowed`). `audio_engine_debug_menu`, `!enginedebug`, context menu. The core never refers to it:
it wraps `AudioEngine.GetEngineConfig` (`EngineDebug.Install`, `EngineDebug.BaseConfig` = the core's) and uses `AudioEngine.ApplyGearing`, `AudioEngine.RebaseHandling`, the E tables.
- `sh_kv.lua`: Valve KeyValues parse into entries with value spans (`KeyValues.Rebuild` keeps the file byte for byte; `root` = top block, `KeyValues.EntryId` = root/path|key|occurrence, the same across cars' scripts;
  `KeyValues.IsHandling`: false for all of vehicle_sounds and `KeyValues.NOT_HANDLING` (steering dustcloud): this addon never uses the scripts' sounds), `KeyValues.PARAMS` script key -> GetVehicleParams
  field, `KeyValues.ApplyValue` scales by new / file value (unit-free; a file 0 is taken as is, mph -> in/s for speeds). Unmapped keys (wheel radius, materials, sounds) = respawn.
- `sh_debug.lua`: `EngineDebug.SERVER_CVARS`, `EngineDebug.TUNABLES` (AudioEngine.HANDLING values set live; mirrored to clients through Global2 `audio_dbg_handling`, `EngineDebug.FollowGlobalHandling` in the GetEngineConfig wrapper), gearing text
  (`EngineDebug.EncodeGearing`), `EngineDebug.GearingFromConfig`, rev "rise,fall". Live overrides: NW2 `audio_dbg_gear` / `audio_dbg_rev` per car, Global2 `audio_dbg_rev` -> Drivetrain.REV.
- `sv_debug.lua`: net `audio_dbg_*` (`audio_dbg_copy_req`/`audio_dbg_copy`: another car's script text for copying: a spawned car's, or a path under scripts/vehicles/, PERP_PHYSICS fallback). Script = the car's `vehiclescript`, or on test_car the PERP script it stands for, synthesized as test_car.txt with
  `AudioEngine.PERP_PHYSICS` values; baseline (`vehicle.audioDebugBaseline`: file text, params, mass) taken on first request, edits always scaled from it. `audio_engine_debug 0` undoes everything.
- `cl_debug.lua`: script data per car (`EngineDebug.ScriptData(vehicle)`, `OnScript` listeners, `ApplyScript`; an apply's echo keeps edits made after it was sent).
  Pages Handling script (edit, apply live, copy, save to data/audio_engine_debug/scripts/; blocks fold by hand-laid sections, Vehicle_Sounds and
  non-handling "Effects" folded by default, fold state kept per session; "Copy handling from...": a spawned car or any CAR_MODELS / JOB_VEHICLES
  script + tier, chosen parts (body, engine, steering, axles; wheel radius off) into the editor unapplied, only keys both scripts have;
  save history: every Apply live / Save to data/ / overlay Save version adds v<n> + time + values changed from the file (unchanged = no new
  version) to data/audio_engine_debug/history/<script>.json, hover = changes from the previous version, click = load into the editor), Gearing (shift speeds, chart, audibility
  check, copies an AudioEngine.CAR_GEARING entry), Rev response (copies AudioEngine.CAR_REV / Drivetrain.REV), Handling (PERP default handling = audio_engine_drivemodel 0; the HANDLING values), Settings.
- `cl_handling_overlay.lua`: while driving, the pinned and changed values on the right of the HUD; holding C (sandbox
  context menu) shows an editable copy parented to `g_ContextMenu` (it needs `SetMouseInputEnabled(true)`: a context-menu child takes no clicks
  otherwise, the first version's buttons did nothing; keyboard via sandbox's OnTextEntryGetFocus/LoseFocus hooks). - / + / scroll (Shift finer) apply
  0.3 s after the last step, typing 1 s after the last key or at once on Enter / clicking away; chat quiet. Rows shown stay while you sit in
  that car (`overlayKept` in cl_debug, cleared on leaving it) until x or the menu's dot (= on the overlay or not: `EngineDebug.ToggleOverlay`)
  takes them off; a dismissed changed value comes back when it changes again. `audio_engine_debug_overlay`
  (client, 1; Hide sets 0, the menu's "C overlay in the car" box). Pins/dismissals: data/audio_engine_debug/overlay.json.
- `cl_layer_solo.lua`: `audio_engine_solo <layer>` (client, not archived): every car plays only that layer of its loops (engine, limiter, road, wind, turbo, blower, evhum), "" = all; through `AudioEngine.LayerGain(groupKey)`, which cl_engine's setGroup asks (nil without the module). Made 2026-12-15 to find a "really repetitive sound" the user heard driving (suspect: the 1.6 s engine band loops, many with a 3 dB, some 10-16 dB, level swell each pass, repeating at steady revs).
- `cl_perf.lua` / `sv_perf.lua`: profiler. Measures nothing until turned on (the user's rule): the wrappers on the addon's hooks
  (names `audio_engine*` / `police_siren*`), util.Trace*, CreateSound / CSoundPatch methods, DynamicLight, render quads/sprites,
  NW2 setters (`audio_*`/`siren_*`, changes only), net.Start/Send, and `AudioEngine.PerfCar` (cl_engine's per-car timing point, a nil check
  otherwise) go on only while a capture or the overlay runs and come off after; the server's poll timer exists only then; a Lua
  refresh takes the old wrappers off (`EngineDebug.PerfClient/PerfServer.Uninstall`). `audio_engine_perf [s] [client|server|both]` prints
  a console report; `audio_engine_perf_hud` live overlay (server figures once a second to subscribers; `SECTIONS` client / sound / memory /
  server: per figure now, average and peak (worst: lowest fps) over `HISTORY_SECONDS` 60 of 1 s samples + a bar graph of that minute,
  green / amber / red against each figure's good / warn, else the section's colour; then cars by state + the costliest, busiest
  hooks; scaled with the screen height; a CLEAR 60 s button in its header, clickable with C held (an invisible DButton on
  `g_ContextMenu` over it), or `audio_engine_perf_hud_clear`; smoke-tested in a mock, not yet seen in game); `audio_engine_perf_snapshot`
  cars, patches, memory with no timing; `audio_engine_perf_spawn <n> [car|mixed] [lights] [mph] [grid|race]` / `_clear` stress test.
  race: a column 60 m down the road coming at you, 5 m to your right, zig-zag +-1.4 m, random 8-25 m gaps (`RACE` in sv_perf),
  every car setting off together once all engines started, at 3x the grid's acceleration (21 m/s2): drive-by Doppler / pass-by.
  With mph the cars drive off: handbrake released (a driverless jeep holds it on: it kept them standing) and pushed along their nose each tick (~7 m/s2 up to mph, then held, kept straight; a car still standing after 3 s, or not started after 8, is reported to the console; hook
  `audio_dbg_perf_drive` only while any drive), sounding W held (NW2 audio_in 1) and at speed the limiter's hold (audio_limst 1).
  Memory: generated banks keep their samples in Lua tables (8 B each, held by the sound.Generate callbacks) + the engine's copy
  (~2 B); counted as `bank.samples` (cl_soundbank); baked banks = their WAV file sizes; the siren's `PoliceSiren.Stats()` (cl_siren).
  Smoke-tested in a mock (wrappers off after each run); not yet measured in game.

## dev/ (not needed in game)
- `dev/baker/` (Node + wasmoon@1.16.0, `npm install` there): the offline tests. The engine baker (`bake.js`, `bake_main.lua`) is
  gone with the Lua synth. `analyze_wav.js <wav|folder>` prints loudness and pitch per band. `test_handling.js` checks sv_handling (PERP
  physics on the test script) and the handling model with a fake vehicle. `test_debug.js` checks the gearing/rev core and the debug
  module's shared code. `check_syntax.js` compiles all Lua; `test_integration.js <mount folders>` checks muting and that every car's
  engine loads from baked files. `bake_shim.lua`: the GMod mocks the tests load.
  wasmoon leaks stack slots on `doString` return values: return results through a JS callback (`__result`).
- `dev/drive_demo/render.js`: a scripted drive mixed from the baked WAVs the way cl_engine plays them (`AE_SOUND=<dir>` for another
  manifest + WAVs, `AE_OUT`): compare against recordings. `DRIVE=pops`: blips in neutral then lifts in gear, with cl_engine's
  burble mirrored (`POPLOG=1` prints each pop); the normal drive never lifts high in the revs, so it never pops.
- Offline LuaJIT harnesses left: `presets_test.lua`, `sv_ignition_test.lua` (hard-coded paths at the top: /home/claude/...).
## Git
- Branches are named `cc/<feature>` (the user's rule), e.g. `cc/tier-gearing`: never the session's generated name.

## Naming (the code is reviewed by people: keep names spelled out)
- Module aliases: `local AudioEngine = AUDIO_ENGINE`, `Drivetrain`, `EngineDebug` (AUDIO_ENGINE.Debug), `KeyValues` (AUDIO_ENGINE.KV),
  `PoliceSiren` (POLICE_SIREN). Locals and fields are full words: `config` (was cfg), `engineState` (the drivetrain state, car.engineState),
  `deltaTime`, `vehicle`, `player` (`requester` where a file also uses the `player` library), `entity`.
- Drivetrain state: throttle, soundThrottle, fuelCut, limiterCutTimer, limiterHoldTimer, limiterEvent, shiftTimer, shiftDirection,
  gearHoldTimer, blowOffEvent, acceleration, ...; its controls { forward, backward, handbrake, steering, holdingSpeedLimit, speed }.
- Kept as they were, because something outside the code reads or writes them: convar, NW2, net, hook and concommand names, sound
  file names, profile fields (accel, vmax, popVol, turboVol, bovVol... and the pipe string), preset / CHARACTER (f1, w, o1, o05) /
  LAYOUTS fields, the bake manifest (cl_baked.lua: sr, cyl, dur ...), siren CONFIG fields, CAR_GEARING { mph, rpm, down, topRpm },
  the tables the debug menu tunes by key name (HANDLING, CRUISE, ...), sh_police lamp data keys
  (position, normal, width, height). Filter maths keeps the Audio EQ Cookbook names (b0..a2, w0, alpha).
- The baked folders' names carry a hash of the sound key and the old synth's version: a new generator can keep them (no re-download
  for players) only by writing the same folder names; new names mean a full re-download.

## Gotchas
- `sound.Generate` sounds (siren, horn, indicator ticks) can't be freed or overridden. Volume caps at 1, pitch 0-255 and truncates to an integer.
- CSoundPatch volume/pitch only change once per frame. Never jump volumes; use the glide.
- Lua 5.1/LuaJIT idiom bug to avoid: `x and (y == "1") or nil` returns nil for false (this broke the BOV toggle once).
- PERP's vehicle scripts (workshop 3792392486) are a server download: mounted only on the PERP server. A jeep spawned with a
  missing vehiclescript has no physics and can't drive; sh_perp's spawn entries fall back to `scripts/vehicles/audio_engine/test_car.txt`.
  For 1:1 local testing, `addons/perp_vehicle_scripts_local/` (outside this repo, never shipped) holds a copy of the pack's
  `scripts/vehicles`: cars then spawn on their real scripts and `applyPerpPhysics` is skipped.
- wasmoon: never return JS `null` to Lua (crashes); use `''`.

## Open ideas (not requested yet)
- Electric whine layer for hybrids; an inverter carrier tone for EVs (its own fixed-pitch loop); per-car EV voices (Leaf PMSM vs Model S induction); real diesel character (diesels currently use softened petrol presets).
- Confirm the uncertain car mappings (INTEGRATION.md section 8) against PERP's dealer table.
