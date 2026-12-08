# Light bar lens materials (this addon's materials/police_lightbar/)

The cars carry PERP's light bar, `models/perpheads/props/police_lightbar.mdl` (PERPHeads content, workshop
2897742669, required). Since 2026-12 every LED cell of it is its own material (`led_<l|r>_<f|r|s>_<n>`), which
PERP's gamemode lights from Lua. This addon lights them itself: the server puts one of these flashing materials on
each cell (`sh_police.lua` `AudioEngine.LightbarCellMaterial`, `sv_police.lua` `SetSubMaterial`, on a mode change
only), and the material runs the CODE 2 / CODE 3 pattern in its own VMT proxies. No Lua per frame.

(Until 2026-12-08 this addon shipped its own rebuild of the older bar, which had all its lenses on two shared
materials, lit through the rebuild's skins. It was removed once PERP's bar had a material per cell; it is in
git history, with the decompiler and the studiomdl QC that made it.)

## Lens texture

`python -I make_vtf.py <materials/police_lightbar> <source folder>` builds `leds_small.vtf` (256x128) from
`led_small.bmp` (unlit) and `led_small_<red|white|blue|yellow>.png` (the user's lit versions): 5 frames, 0 unlit,
1 red, 2 white, 3 blue, 4 yellow; uncompressed BGRA8888 with mipmaps (no image library: `imageio.py` reads PNG / BMP).
The lit frames' alpha is 255, the unlit frame's 0: the materials' `$selfillum` mask, so a lit lens glows in the dark.
Every cell of PERP's bar maps its whole texture (UV 0..1).

## The flashing materials

`python -I make_vmts.py <materials/police_lightbar>` writes `flash_small_<colour>_<code2|code3>_<a|b>.vmt` (16):
proxies CurrentTime, Add, WrapMinMax, LessOrEqual set `$frame`; a / b are the two wig-wag halves (b half a period
later). A car's phase 1 (`EntIndex % 2`) swaps a and b, so cars side by side alternate.

`node check_cells.js` checks it end to end: for every scheme, mode, phase and cell it runs sh_police's
`LightbarCellMaterial` (the real Lua, through dev/baker's wasmoon), then that material's proxies every 5 ms, against
cl_police's `isLit` (which the glow and the HUD follow): must report 0 differences.
