"""
Re-renders the shared bank's noise loops (sound/audio_engine/<env dir>/<name>.wav: wind, road) as longer,
seamless loops with the same sound. Plain Python (no numpy), as dev/popgen/backfire.py.

  python -I env_loop.py <addon root> [names]            # writes <name>_preview.wav next to this script
  python -I env_loop.py <addon root> [names] --write    # replaces the bank's files and their peaks in cl_baked.lua

names: any of LOOPS (default all). Run each file through once only: a re-run starts from the new loop.
The old loops (wind 3 s, road 2 s, from the removed Lua synth) had seamless seams but a dip and swell once a
pass (wind ~6 dB, road ~3 dB), and a few seconds of noise is short enough to hear repeat (the user: "doesn't
seem to perfectly loop", "I can still hear it when it loops": the road, ~50 dB over the wind at speed).
Each takes the old file's average spectrum (Welch, SEGMENT-point Hann windows), gives every bin of an N-point
spectrum that magnitude and a random phase and transforms it back: noise that is periodic in N samples,
so it loops by construction, with no built-in swell. A gentle drift (LOOPS[name]: (cycles per loop, dB), whole
cycles so the seam stays seamless) keeps it from sounding dead steady. Levelled to the old file's RMS.
The file keeps the bake layout: one pre-roll sample (the loop's last) then the loop, a cue at sample 1
(the game loops from the cue; without the pre-roll every pass would skip the first sample).
"""
import cmath, math, os, random, re, struct, sys

N = 1 << 18             # loop length in samples: 11.9 s at 22050 Hz
SEGMENT = 2048          # Welch segment for the old file's spectrum
SEED = 20261215
# per sound: its drift, (cycles per loop, dB) each; wind gusts about +-1.6 dB, tyre roar steadier (+-0.8)
LOOPS = {
    'wind': ((2, 1.0), (5, 0.6), (9, 0.3)),
    'road': ((3, 0.5), (7, 0.3)),
}
OUTPUT_PEAK_LIMIT = 0.95


def read_wav(path):
    data = open(path, 'rb').read()
    position, chunks = 12, {}
    while position + 8 <= len(data):
        chunk_id, size = data[position:position + 4], struct.unpack('<I', data[position + 4:position + 8])[0]
        chunks[chunk_id] = data[position + 8:position + 8 + size]
        position += 8 + size + (size & 1)
    audio_format, channels, rate, _, _, bits = struct.unpack('<HHIIHH', chunks[b'fmt '][:16])
    assert audio_format == 1 and channels == 1 and bits == 16, 'expected 16-bit mono PCM'
    raw = chunks[b'data']
    samples = [value / 32768 for value in struct.unpack('<%dh' % (len(raw) // 2), raw)]
    return rate, samples, chunks.get(b'cue ')


def write_wav(path, rate, samples, cue):
    frames = struct.pack('<%dh' % len(samples), *[max(-32768, min(32767, round(v * 32767))) for v in samples])
    fmt = struct.pack('<HHIIHH', 1, 1, rate, rate * 2, 2, 16)
    body = b'WAVE' + b'fmt ' + struct.pack('<I', len(fmt)) + fmt
    if cue:
        body += b'cue ' + struct.pack('<I', len(cue)) + cue
    body += b'data' + struct.pack('<I', len(frames)) + frames
    temporary = path + '.new'
    with open(temporary, 'wb') as handle:
        handle.write(b'RIFF' + struct.pack('<I', len(body)) + body)
    os.replace(temporary, path)


def fft(values, inverse=False):
    """iterative radix-2 FFT of a list of complex numbers (length a power of two)"""
    count = len(values)
    result = list(values)
    j = 0
    for i in range(1, count):
        bit = count >> 1
        while j & bit:
            j ^= bit
            bit >>= 1
        j |= bit
        if i < j:
            result[i], result[j] = result[j], result[i]
    sign = 1 if inverse else -1
    length = 2
    while length <= count:
        step = cmath.exp(sign * 2j * math.pi / length)
        half = length // 2
        twiddles = [1 + 0j]
        for _ in range(half - 1):
            twiddles.append(twiddles[-1] * step)
        for start in range(0, count, length):
            for k in range(half):
                even = result[start + k]
                odd = result[start + k + half] * twiddles[k]
                result[start + k] = even + odd
                result[start + k + half] = even - odd
        length <<= 1
    if inverse:
        result = [value / count for value in result]
    return result


def average_spectrum(samples):
    """Welch: mean power per bin over half-overlapping Hann-windowed segments, as magnitudes"""
    window = [0.5 - 0.5 * math.cos(2 * math.pi * i / SEGMENT) for i in range(SEGMENT)]
    power = [0.0] * (SEGMENT // 2 + 1)
    segments = 0
    # the loop wraps: segments read around the end, so the seam's region counts like any other
    for start in range(0, len(samples), SEGMENT // 2):
        segment = [samples[(start + i) % len(samples)] * window[i] for i in range(SEGMENT)]
        spectrum = fft(segment)
        for k in range(len(power)):
            power[k] += abs(spectrum[k]) ** 2
        segments += 1
    return [math.sqrt(value / segments) for value in power]


def magnitude_at(magnitudes, fraction):
    """the old spectrum at a share of the Nyquist frequency, interpolated between its bins"""
    position = fraction * (len(magnitudes) - 1)
    low = int(position)
    high = min(low + 1, len(magnitudes) - 1)
    weight = position - low
    return magnitudes[low] * (1 - weight) + magnitudes[high] * weight


def render(samples, gusts, seed):
    magnitudes = average_spectrum(samples)
    generator = random.Random(seed)
    half = N // 2
    spectrum = [0j] * N
    for k in range(1, half):
        phase = generator.uniform(0, 2 * math.pi)
        value = magnitude_at(magnitudes, k / half) * cmath.exp(1j * phase)
        spectrum[k] = value
        spectrum[N - k] = value.conjugate()
    loop = [value.real for value in fft(spectrum, inverse=True)]
    gust_phases = [generator.uniform(0, 2 * math.pi) for _ in gusts]
    for i in range(N):
        gust_db = sum(depth * math.sin(2 * math.pi * cycles * i / N + phase)
                      for (cycles, depth), phase in zip(gusts, gust_phases))
        loop[i] *= 10 ** (gust_db / 20)
    old_rms = math.sqrt(sum(v * v for v in samples) / len(samples))
    new_rms = math.sqrt(sum(v * v for v in loop) / len(loop))
    loop = [v * old_rms / new_rms for v in loop]
    peak = max(abs(v) for v in loop)
    assert peak < OUTPUT_PEAK_LIMIT, 'peak %.3f over the limit' % peak
    return loop, peak


def main():
    arguments = [argument for argument in sys.argv[1:] if not argument.startswith('--')]
    if not arguments:
        sys.exit(__doc__)
    root, names, write = arguments[0], arguments[1:] or sorted(LOOPS), '--write' in sys.argv
    unknown = [name for name in names if name not in LOOPS]
    if unknown:
        sys.exit('unknown loop(s): %s (known: %s)' % (', '.join(unknown), ', '.join(sorted(LOOPS))))
    baked_path = os.path.join(root, 'lua', 'audio_engine', 'cl_baked.lua')
    baked = open(baked_path, 'rb').read().decode('utf-8')
    env_dir = re.search(r'E\.BAKED_ENV = \{\s*dir = "([^"]+)"', baked).group(1)
    here = os.path.dirname(os.path.abspath(__file__))
    for index, name in enumerate(names):
        path = os.path.join(root, 'sound', 'audio_engine', env_dir, name + '.wav')
        rate, samples, cue = read_wav(path)
        # the bake layout: drop the pre-roll sample, the loop is samples[1:]
        loop, peak = render(samples[1:], LOOPS[name], SEED + index)
        output = [loop[-1]] + loop
        # a cue at sample 1 (the bake's): one cue point, its position and sample offset 1
        cue = cue or struct.pack('<I', 1) + struct.pack('<II4sIII', 1, 1, b'data', 0, 0, 1)
        target = path if write else os.path.join(here, name + '_preview.wav')
        write_wav(target, rate, output, cue)
        print('%s: %.2f s, peak %.4f -> %s' % (name, N / rate, peak, target))
        if write:
            pattern = re.compile(r'(E\.BAKED_ENV = \{.*?\n\t\t' + name + r' = )[0-9.]+(,)', re.S)
            replacement = lambda match: match.group(1) + ('%g' % round(peak, 6)) + match.group(2)
            baked, count = pattern.subn(replacement, baked)
            assert count == 1, name + ' peak not found in cl_baked.lua'
            print('cl_baked.lua: %s peak %g' % (name, round(peak, 6)))
    if write:
        with open(baked_path, 'wb') as handle:
            handle.write(baked.encode('utf-8'))


if __name__ == '__main__':
    main()
