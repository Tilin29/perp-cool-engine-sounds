/*
  Checks the light bar's flashing end to end, offline:
    node check_cells.js            (from anywhere; needs dev/baker's npm install for wasmoon)
  For every scheme, light mode, phase and LED cell of PERP's bar, runs sh_police's
  AudioEngine.LightbarCellMaterial (the real Lua) for the material the server would set, then runs that
  material's VMT proxies as Source does (CurrentTime, Add, WrapMinMax, LessOrEqual) every 5 ms over
  2.4 s and compares the frame with cl_police's isLit for the cell (its timings read from cl_police.lua)
  in the scheme's colour: the glow and the HUD follow isLit, so the cells must agree with it.
*/
const fs = require('fs')
const path = require('path')
const ADDON = path.resolve(__dirname, '..', '..')
const { LuaFactory } = require(path.join(ADDON, 'dev', 'baker', 'node_modules', 'wasmoon'))

const FRAMES = { red: 1, white: 2, blue: 3, yellow: 4 }
const PASSENGER = { police: 'blue', fire: 'yellow', medical: 'white' }

// cl_police's timings
const clPolice = fs.readFileSync(path.join(ADDON, 'lua', 'audio_engine', 'cl_police.lua'), 'utf8')
const table = name => {
  const body = clPolice.match(new RegExp('local ' + name + ' = \\{([^}]*)\\}'))[1]
  return Object.fromEntries([...body.matchAll(/(\w+) = ([\d.]+)/g)].map(m => [m[1], +m[2]]))
}
const CODE2 = table('CODE2'), CODE3 = table('CODE3')

// cl_police's isLit for a lamp { side -1 / 1, group i inner, o outer, k corner }
const wigWagHalf = lamp => (lamp.group === 'i' ? -lamp.side : lamp.side)
function isLit(lamp, mode, t) {
  if (mode === 1) {
    const phase = ((t % CODE2.period) + CODE2.period) % CODE2.period
    if (wigWagHalf(lamp) !== (phase < CODE2.period / 2 ? -1 : 1)) return false
    return phase % (CODE2.period / 2) < CODE2.onTime
  }
  const phase = t % CODE3.period
  if (wigWagHalf(lamp) !== (phase < CODE3.period / 2 ? -1 : 1)) return false
  return (phase % (CODE3.period / 2)) % CODE3.flashPeriod < CODE3.flashOnTime
}

// a VMT's frame at time t, its proxies run as Source does
function runVmt(text, t) {
  const vars = {}
  for (const m of text.matchAll(/^\t"(\$\w+)" "([^"]*)"/gm)) vars[m[1].toLowerCase()] = m[2]
  const num = x => (x.startsWith('$') ? +vars[x.toLowerCase()] : +x)
  for (const m of text.matchAll(/^\t\t"(\w+)" \{ (.*?) \}$/gm)) {
    const a = Object.fromEntries([...m[2].matchAll(/"(\w+)" "([^"]*)"/g)].map(x => [x[1], x[2]]))
    const out = (a.resultVar || '').toLowerCase()
    if (m[1] === 'CurrentTime') vars[out] = t
    else if (m[1] === 'Add') vars[out] = num(a.srcVar1) + num(a.srcVar2)
    else if (m[1] === 'WrapMinMax') { const lo = num(a.minVal), hi = num(a.maxVal); vars[out] = lo + (((num(a.srcVar1) - lo) % (hi - lo)) + (hi - lo)) % (hi - lo) }
    else if (m[1] === 'LessOrEqual') vars[out] = num(a.srcVar1) <= num(a.srcVar2) ? num(a.lessEqualVar) : num(a.greaterVar)
    else throw new Error('unknown proxy ' + m[1])
  }
  return Math.trunc(+vars.$frame)
}

;(async () => {
  const police = fs.readFileSync(path.join(ADDON, 'lua', 'audio_engine', 'sh_police.lua'), 'utf8')
  // the light modes, phase and cell material functions (the file's head needs the game: file, util, the car list)
  const start = police.indexOf('AudioEngine.LIGHT_MODES =')
  const L = await new LuaFactory().createEngine()
  let out = ''
  L.global.set('__out', s => { out = s })
  await L.doString('AUDIO_ENGINE = {} local AudioEngine = AUDIO_ENGINE CurTime = function() return 0 end\n' + police.slice(start) + `
    local lines = {}
    for _, scheme in ipairs({ "police", "fire", "medical" }) do
      for mode = 1, 2 do
        for phase = 0, 1 do
          local vehicle = { EntIndex = function() return phase end, GetNW2String = function() return scheme end }
          for _, side in ipairs({ "L", "R" }) do
            for _, face in ipairs({ "F", "R", "S" }) do
              for n = 1, face == "S" and 3 or 4 do
                local cell = "LED_" .. side .. "_" .. face .. "_" .. n
                lines[#lines + 1] = table.concat({ scheme, mode, phase, cell, tostring(AudioEngine.LightbarCellMaterial(vehicle, mode, cell)) }, " ")
              end
            end
          end
        end
      end
    end
    __out(table.concat(lines, ";"))`)

  const periods = [CODE2.period, CODE3.period]
  let checked = 0, bad = 0, missing = new Set()
  for (const line of out.split(';')) {
    const [scheme, modeText, phaseText, cell, material] = line.split(' ')
    const mode = +modeText, phase = +phaseText
    const [, s, f, n] = cell.match(/LED_([LR])_([FRS])_(\d)/)
    const lamp = { side: s === 'L' ? -1 : 1, group: f === 'S' ? 'k' : (+n <= 2 ? 'i' : 'o') }
    const colour = lamp.side < 0 ? 'red' : PASSENGER[scheme]
    const file = path.join(ADDON, 'materials', material + '.vmt')
    if (!fs.existsSync(file)) { missing.add(material); continue }
    const text = fs.readFileSync(file, 'utf8')
    for (let step = 0; step < 480; step++) {
      const t = 1000 + step * 0.005
      const tp = t + (phase ? periods[mode - 1] / 2 : 0)
      const want = isLit(lamp, mode, tp) ? FRAMES[colour] : 0
      // (an exact boundary instant can differ: < in Lua, <= in LessOrEqual)
      const nearEdge = [-1e-6, 1e-6].some(e => isLit(lamp, mode, tp + e) !== isLit(lamp, mode, tp))
      checked++
      if (runVmt(text, t) !== want && !nearEdge) {
        bad++
        if (bad <= 5) console.log('mismatch', scheme, mode, phase, cell, material, t.toFixed(3), runVmt(text, t), want)
      }
    }
  }
  console.log(`${checked} cell frames checked, ${bad} differ from cl_police, ${missing.size} materials missing ${[...missing].join(' ')}`)
  process.exit(bad || missing.size ? 1 : 0)
})()
