"""
Backfire pops (2026-12-09): six one-shot pops recorded from one real car (dev/popgen/natural/, the user's,
with BACKFIRE_AUDIO.md, the brief cl_engine's backfire controller follows), shared by every engine.

  python backfire.py <addon root> --write      write sound/audio_engine/backfire/ and E.BAKED_BACKFIRE into cl_baked.lua
  python backfire.py <addon root>              measure only (print the per-bank gains)
  python backfire.py <addon root> --preview <dir>   write the files there only (to listen first)

As recorded they sounded "like claps or popcorn popping" (the user), so each is reshaped into a pop first (`to_pop`,
the constants under VARIANTS), then downmixed to mono (stereo doesn't spatialize in Source), at the recording's peak:
  pop<n>    the pop
  mid<n>    the same low-passed at MID_HZ: heard from cl_engine BACKFIRE.midFrom m
  far<n>    low-passed at FAR_HZ: from BACKFIRE.farFrom m, distant pops are dull thuds
  cabin<n>  low-passed at CABIN_HZ: heard inside the car (first person); cl_engine also drops it BACKFIRE.cabinDb
Source has no per-sound filter, so the distance and cabin low-passes are these files, picked per pop.

Level: one gain per engine bank (E.BAKED_BACKFIRE.gain[dir], played on top of the car's pop volume), so a pop's
loudest 50 ms, perceived (popgen.py's perceived_db: 100 Hz high-pass, +4 dB over 2 kHz), sits OVER_ENGINE_DB against
the bank's on-throttle loop at 60% redline as cl_engine plays it.

Plain Python (no numpy): the files are tiny. WAVs written as a new file + rename; cl_baked.lua in binary, LF.
"""
import array, math, os, re, sys, wave

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE_DIR = os.path.join(HERE, "natural")
SOURCE_NAME = "natural_pop_%02d.wav"
COUNT = 6
SR = 44100
OUT_DIR = "backfire"
MID_HZ, FAR_HZ, CABIN_HZ = 2200, 1200, 1400
# The recordings as they are sounded "like claps or popcorn popping" (the user, 2026-12-09): their energy sits at
# 320 Hz - 2.5 kHz and is gone in ~50 ms (a hand clap); the old pops the user settled on were mostly under 160 Hz,
# ringing 125-155 ms. So each is made a pop (`to_pop`): the crack's top cut (`top` low-pass), its clap band
# dipped (`clapHz`, `clapDb`), its attack eased (`attack` s: a raised cosine from 2 ms before its onset; a clap is
# an instant slap) and a low thump laid under its onset (`kick*`: a sine falling kickFrom -> kickTo Hz over kickSweep s,
# decaying kickDecay s, kickLevel x the crack's peak), each shape back to the recording's peak; the pop = the SHAPES
# mixed by `share`, back to that peak. The user's verdicts on the way (2026-12-09): 3.5 kHz / -6 dB / 1.4 x / 70 ms
# "too thuddy"; 5 kHz / -3 dB / 0.6 x / 40 ms "back towards clap"; then halfway ("take 4", below) "maybe still too
# much of a pop"; 3.8 kHz the same, "too clappy"; take 6 (below) "sounds like a drum"; "mix version 4 with version 6";
# then "it lacks some punch": the thump from 160 Hz falling fast (30 ms; was 125 Hz over 65 ms), level -3.5 (was -4.5).
SHAPES = (
    dict(share=0.5, top=4200, clapHz=700, clapQ=0.8, clapDb=-4.5, attack=0.0,           # take 4
         kickFrom=160, kickTo=65, kickSweep=0.03, kickDecay=0.055, kickLevel=1.0),
    dict(share=0.5, top=3800, clapHz=750, clapQ=0.6, clapDb=-8, attack=0.006,          # take 6
         kickFrom=160, kickTo=65, kickSweep=0.03, kickDecay=0.055, kickLevel=1.2),
)
TAIL = 0.12                   # s added for the thump's ring
# perceived over the on loop at 60% redline: was 2 (the old pops' level), "maybe they're a bit too loud", then -2: "slightly quieter",
# then -4.5: "lacks some punch"; then -3.5: "make them quieter" (the user)
OVER_ENGINE_DB = -6.5
PLAYBACK = 1.0                       # cl_engine plays a burst's first pop at 1 (x +-2 dB), later ones lower
# cl_engine's CYLINDER_GAIN_DB (engineLoudness): the loops play this much louder
CYLINDER_GAIN_DB = {5: 0.5, 6: 1, 8: 2, 10: 2.5, 12: 3, 16: 3.5}
VARIANTS = (("pop", None), ("mid", MID_HZ), ("far", FAR_HZ), ("cabin", CABIN_HZ))


def read_wav(path):
    with wave.open(path, "rb") as w:
        assert w.getsampwidth() == 2, path
        channels, rate = w.getnchannels(), w.getframerate()
        data = array.array("h", w.readframes(w.getnframes()))
    if sys.byteorder == "big": data.byteswap()
    return [sum(data[i:i + channels]) / channels / 32768 for i in range(0, len(data), channels)], rate


def write_wav(path, x):
    data = array.array("h", (int(round(max(-1.0, min(1.0, v)) * 32767)) for v in x))
    if sys.byteorder == "big": data.byteswap()
    temporary = path + ".new"
    with wave.open(temporary, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(data.tobytes())
    os.replace(temporary, path)


def biquad(x, b, a):
    y = [0.0] * len(x); x1 = x2 = y1 = y2 = 0.0
    for i, v in enumerate(x):
        o = b[0] * v + b[1] * x1 + b[2] * x2 - a[1] * y1 - a[2] * y2
        x2, x1, y2, y1 = x1, v, y1, o
        y[i] = o
    return y


def lowpass2(fc, q, rate):
    k = math.tan(math.pi * fc / rate); n = 1 / (1 + k / q + k * k)
    return (k * k * n, 2 * k * k * n, k * k * n), (1, 2 * (k * k - 1) * n, (1 - k / q + k * k) * n)


def lowpass4(x, fc, rate):
    """4th-order Butterworth low-pass (two biquads)"""
    for q in (0.5412, 1.3066):
        b, a = lowpass2(fc, q, rate); x = biquad(x, b, a)
    return x


def peaking(fc, q, gain_db, rate):
    """Audio EQ Cookbook peaking filter"""
    A = 10 ** (gain_db / 40); w0 = 2 * math.pi * fc / rate; alpha = math.sin(w0) / (2 * q); a0 = 1 + alpha / A
    return ((1 + alpha * A) / a0, -2 * math.cos(w0) / a0, (1 - alpha * A) / a0), (1, -2 * math.cos(w0) / a0, (1 - alpha / A) / a0)


def shaped(x, rate, peak, shape):
    """one shape: top cut, clap band dipped, attack eased, a low thump under the onset; at `peak`"""
    crack = lowpass4(x + [0.0] * int(TAIL * rate), shape["top"], rate)
    b, a = peaking(shape["clapHz"], shape["clapQ"], shape["clapDb"], rate); crack = biquad(crack, b, a)
    onset = next(i for i, v in enumerate(x) if abs(v) > 0.3 * peak)
    if shape["attack"] > 0:
        start, attack = max(0, onset - int(0.002 * rate)), max(1, int(shape["attack"] * rate))
        for i in range(min(len(crack), start + attack)):
            crack[i] *= 0.0 if i < start else 0.5 - 0.5 * math.cos(math.pi * (i - start) / attack)
    level = shape["kickLevel"] * max(abs(v) for v in crack)
    phase, y = 0.0, list(crack)
    for i in range(onset, len(y)):
        t = (i - onset) / rate
        f = shape["kickTo"] + (shape["kickFrom"] - shape["kickTo"]) * math.exp(-t / shape["kickSweep"])
        phase += 2 * math.pi * f / rate
        y[i] += level * (1 - math.exp(-t / 0.002)) * math.exp(-t / shape["kickDecay"]) * math.sin(phase)
    fade = int(0.01 * rate)
    for j in range(fade): y[-1 - j] *= j / fade
    scale = peak / max(abs(v) for v in y)
    return [v * scale for v in y]


def to_pop(x, rate, peak):
    """a clap-like recording made a pop: the SHAPES mixed, at `peak`"""
    takes = [(shape["share"], shaped(x, rate, peak, shape)) for shape in SHAPES]
    y = [sum(share * take[i] for share, take in takes) for i in range(len(takes[0][1]))]
    scale = peak / max(abs(v) for v in y)
    return [v * scale for v in y]


def highpass2(fc, rate):
    k = math.tan(math.pi * fc / rate); q = 1 / math.sqrt(2); n = 1 / (1 + k / q + k * k)
    return (n, -2 * n, n), (1, 2 * (k * k - 1) * n, (1 - k / q + k * k) * n)


def highpass1(fc, rate):
    k = math.tan(math.pi * fc / rate); n = 1 / (1 + k)
    return (n, -n, 0), (1, (k - 1) * n, 0)


def perceived_db(x, rate, window=None):
    """popgen.py's perceived_db: 100 Hz high-pass, +4 dB over 2 kHz; the loudest `window` s, else the whole sound"""
    b, a = highpass2(100, rate); y = biquad(x, b, a)
    b, a = highpass1(2000, rate); z = biquad(y, b, a)
    power = [(p + 0.58 * q) ** 2 for p, q in zip(y, z)]
    if window:
        n = int(window * rate); total = sum(power[:n]); best = total
        for i in range(n, len(power)):
            total += power[i] - power[i - n]; best = max(best, total)
        mean = best / n
    else:
        mean = sum(power) / len(power)
    return 10 * math.log10(mean + 1e-12)


def read_manifest(path):
    text = open(path, "rb").read().decode("utf-8")
    start = text.index("E.BAKED = {")
    entries = []
    for match in re.finditer(r'\n\t\["([^"]+)"\] = \{\n(.*?)\n\t\},', text[start:], re.S):
        body = match.group(2)
        field = lambda name: re.search(r"\n\t\t" + name + r" = ([^\n]+),", "\n" + body).group(1)
        entries.append(dict(
            dir=re.search(r'dir = "([^"]+)"', body).group(1),
            cyl=int(field("cyl")), electric=int(field("pops")) == 0, limiter=float(field("limiter")),
            layers=[float(v) for v in re.search(r"layers = \{([^}]*)\}", body).group(1).split(",")],
            trims=[float(v) for v in re.search(r"trims = \{([^}]*)\}", body).group(1).split(",")],
        ))
    return text, entries


def engine_perceived_db(root, entry):
    """the on-throttle loop nearest 60% of redline, perceived, at cl_engine's level (trim, cylinder gain)"""
    target = 0.6 * entry["limiter"]
    index = min(range(len(entry["layers"])), key=lambda i: abs(entry["layers"][i] - target))
    loop, rate = read_wav(os.path.join(root, "sound", "audio_engine", entry["dir"], "b%don.wav" % (index + 1)))
    cylinder_db = max([gain for count, gain in CYLINDER_GAIN_DB.items() if entry["cyl"] >= count] or [0])
    return perceived_db(loop, rate) + 20 * math.log10(entry["trims"][index]) + cylinder_db


def main(argv):
    if len(argv) < 2:
        print(__doc__); return
    root, write = argv[1], "--write" in argv
    manifest_path = os.path.join(root, "lua", "audio_engine", "cl_baked.lua")
    text, entries = read_manifest(manifest_path)

    files, peaks, loudness = {}, {}, []
    for number in range(1, COUNT + 1):
        recording, rate = read_wav(os.path.join(SOURCE_DIR, SOURCE_NAME % number))
        assert rate == SR, "expected %d Hz: %s" % (SR, SOURCE_NAME % number)
        source = to_pop(recording, rate, max(abs(v) for v in recording))
        loudness.append(perceived_db(source, rate, 0.05))
        for stem, cutoff in VARIANTS:
            x = source if cutoff is None else lowpass4(source, cutoff, rate)
            files["%s%d" % (stem, number)] = x
            peaks["%s%d" % (stem, number)] = max(abs(v) for v in x)
        print("%s  %.0f ms  peak %.3f  perceived %.1f dB  far peak %.3f  cabin peak %.3f" % (
            SOURCE_NAME % number, 1000 * len(source) / rate, peaks["pop%d" % number], loudness[-1],
            peaks["far%d" % number], peaks["cabin%d" % number]))
    pop_db = sum(loudness) / len(loudness) + 20 * math.log10(PLAYBACK)

    gains = {}
    for entry in entries:
        if entry["electric"]: continue
        gains[entry["dir"]] = 10 ** ((engine_perceived_db(root, entry) + OVER_ENGINE_DB - pop_db) / 20)
        print("%-22s gain %.3f%s" % (entry["dir"], gains[entry["dir"]], "  (over 1: plays up to %.1f dB under)" % (20 * math.log10(gains[entry["dir"]])) if gains[entry["dir"]] > 1.12 else ""))

    if "--preview" in argv:
        folder = argv[argv.index("--preview") + 1]
        os.makedirs(folder, exist_ok=True)
        for stem, x in files.items():
            write_wav(os.path.join(folder, stem + ".wav"), x)
        print("previews in", folder)
        return
    if not write: return
    folder = os.path.join(root, "sound", "audio_engine", OUT_DIR)
    os.makedirs(folder, exist_ok=True)
    for stem, x in files.items():
        write_wav(os.path.join(folder, stem + ".wav"), x)
    lines = ["E.BAKED_BACKFIRE = {", '\tdir = "%s",' % OUT_DIR, "\tcount = %d," % COUNT, "\tpeak = {"]
    lines += ["\t\t%s = %g," % (stem, round(peaks[stem], 6)) for stem in sorted(peaks)]
    lines += ["\t},", "\tgain = {"]
    lines += ['\t\t["%s"] = %g,' % (d, round(gains[d], 4)) for d in sorted(gains)]
    lines += ["\t},", "}", ""]
    block = "\n".join(lines)
    note = "\tBackfire pops (E.BAKED_BACKFIRE, shared): dev/popgen/backfire.py (recorded: dev/popgen/natural)\n"
    if "dev/popgen/backfire.py" not in text:
        text = text.replace("\tSynth version:", note + "\tSynth version:", 1)
    if "E.BAKED_BACKFIRE = {" in text:
        text = re.sub(r"E\.BAKED_BACKFIRE = \{\n.*?\n\}\n", lambda m: block, text, count=1, flags=re.S)
    else:
        text = text.replace("E.BAKED_FAMILY = {", block + "E.BAKED_FAMILY = {", 1)
    open(manifest_path, "wb").write(text.encode("utf-8"))
    print("wrote %d files into %s and E.BAKED_BACKFIRE (%d banks) into %s" % (len(files), folder, len(gains), manifest_path))


if __name__ == "__main__":
    main(sys.argv)
