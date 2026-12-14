# Natural backfire pops

Given by the user on 2026-12-09 (`natural_backfire_pops.zip`, with the brief `BACKFIRE_AUDIO.md`): one-shot
overrun pops recorded from one real car, trimmed and peak-normalized to -1 dBFS, 44.1 kHz, 16-bit, stereo.
Source and licence weren't stated.

- `natural_pop_01.wav` ... `natural_pop_06.wav`: the six pops (120-204 ms).
- `natural_pops_full.wav`: the burst they were cut from (gaps 218, 134, 125, 141, 192 ms).

`../backfire.py <addon root> --write` turns them into `sound/audio_engine/backfire/` (mono, reshaped into pops: see `to_pop`; plain, and 2.2 / 1.2 / 1.4 kHz
low-passed for mid / far / cabin) and writes `E.BAKED_BACKFIRE` (peaks, per-engine gains) into `lua/audio_engine/cl_baked.lua`.
cl_engine.lua plays them (`AudioEngine.BACKFIRE`).
