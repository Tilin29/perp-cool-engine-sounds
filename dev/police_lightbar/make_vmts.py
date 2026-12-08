# Writes the flashing lens materials that the server puts on PERP's light bar's LED cells (sh_police's
# AudioEngine.LightbarCellMaterial, sv_police's SetSubMaterial). The flashing lives in the VMTs: Source's own
# proxies (CurrentTime, Add, WrapMinMax, LessOrEqual) work out the cell's CODE 2 / CODE 3 pattern and set its
# texture frame (leds_small.vtf: 0 unlit, 1 red, 2 white, 3 blue, 4 yellow). a / b are the two wig-wag halves
# (b half a period later); a car's phase 1 swaps them, so cars side by side alternate.
# Keep the timings in step with cl_police.lua (CODE2 / CODE3) and sh_police.lua (LIGHT_PERIODS);
# check_cells.js checks them against cl_police's pattern.
# Usage: python -I make_vmts.py <materials/police_lightbar>
import sys
OUT = sys.argv[1]
FRAMES = {'red': 1, 'white': 2, 'blue': 3, 'yellow': 4}
CODE2 = dict(period=1.2, onTime=0.4)
CODE3 = dict(period=0.5, flashPeriod=0.0625, flashOnTime=0.04)


def flash(colour, code, part):
    timing = CODE2 if code == 'code2' else CODE3
    offset = timing['period'] / 2 if part == 'b' else 0
    v = ['\t"$frame" "0"', f'\t"$lit" "{FRAMES[colour]}"', '\t"$off" "0"', '\t"$time" "0"', f'\t"$offset" "{offset:.4f}"', '\t"$phase" "0"']
    p = ['\t\t"CurrentTime" { "resultVar" "$time" }',
         '\t\t"Add" { "srcVar1" "$time" "srcVar2" "$offset" "resultVar" "$time" }',
         f'\t\t"WrapMinMax" {{ "srcVar1" "$time" "minVal" "0" "maxVal" "{timing["period"]}" "resultVar" "$phase" }}']
    if code == 'code2':
        # lit for onTime at the start of its half
        v.append(f'\t"$ontime" "{timing["onTime"]}"')
        p.append('\t\t"LessOrEqual" { "srcVar1" "$phase" "srcVar2" "$ontime" "lessEqualVar" "$lit" "greaterVar" "$off" "resultVar" "$frame" }')
    else:
        # quick flashes through the first half of the period (0.1 ms short of it: LessOrEqual is <=, cl_police <)
        v += ['\t"$flash" "0"', '\t"$flashstate" "0"', f'\t"$flashperiod" "{timing["flashPeriod"]}"', f'\t"$flashon" "{timing["flashOnTime"]}"',
              f'\t"$half" "{timing["period"] / 2 - 0.0001:.4f}"']
        p += ['\t\t"WrapMinMax" { "srcVar1" "$phase" "minVal" "0" "maxVal" "$flashperiod" "resultVar" "$flash" }',
              '\t\t"LessOrEqual" { "srcVar1" "$flash" "srcVar2" "$flashon" "lessEqualVar" "$lit" "greaterVar" "$off" "resultVar" "$flashstate" }',
              '\t\t"LessOrEqual" { "srcVar1" "$phase" "srcVar2" "$half" "lessEqualVar" "$flashstate" "greaterVar" "$off" "resultVar" "$frame" }']
    name = f'flash_small_{colour}_{code}_{part}'
    body = (f'// a lit lens: {colour}, {code} {part} (made by dev/police_lightbar/make_vmts.py)\n"VertexlitGeneric"\n{{\n'
            '\t"$basetexture" "police_lightbar/leds_small"\n\t"$selfillum" "1"\n'
            + '\n'.join(v) + '\n\t"Proxies"\n\t{\n' + '\n'.join(p) + '\n\t}\n}\n')
    open(f'{OUT}/{name}.vmt', 'w', newline='\n').write(body)


count = 0
for colour in FRAMES:
    for code in ('code2', 'code3'):
        for part in ('a', 'b'):
            flash(colour, code, part)
            count += 1
print(count, 'flash materials')
