#!/usr/bin/env python3
"""Synthesises the game's placeholder sound effects (original work, 22.05 kHz mono 16-bit WAV, no third-party samples)."""
import math, random, struct, wave

RATE = 22050
OUT = "assets/audio"


def write(name, samples):
    peak = max(1e-6, max(abs(s) for s in samples))
    with wave.open(f"{OUT}/{name}.wav", "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s / peak * 0.9)) * 32767)) for s in samples))


def env(t, attack, decay):
    return min(1.0, t / attack) * math.exp(-t / decay) if attack > 0 else math.exp(-t / decay)


def noise_burst(dur, decay, lowpass=0.0, seed=1):
    rnd = random.Random(seed)
    out, prev = [], 0.0
    for i in range(int(dur * RATE)):
        t = i / RATE
        n = rnd.uniform(-1, 1)
        prev = prev + (n - prev) * (1.0 - lowpass) if lowpass else n
        out.append(prev * env(t, 0.001, decay))
    return out


def tone(dur, f0, f1, decay):
    out, phase = [], 0.0
    n = int(dur * RATE)
    for i in range(n):
        t = i / RATE
        f = f0 + (f1 - f0) * (i / n)
        phase += 2 * math.pi * f / RATE
        out.append(math.sin(phase) * env(t, 0.002, decay))
    return out


def mix(*parts):
    n = max(len(p) for p in parts)
    return [sum(p[i] if i < len(p) else 0.0 for p in parts) for i in range(n)]


def delay(sig, seconds):
    return [0.0] * int(seconds * RATE) + sig


write("shot", mix(noise_burst(0.22, 0.05, 0.35, 1), [s * 0.9 for s in tone(0.2, 150, 45, 0.07)]))
write("dry", mix(noise_burst(0.05, 0.008, 0.0, 2), tone(0.05, 1800, 1200, 0.01)))
write("reload", mix(delay(mix(noise_burst(0.06, 0.012, 0.2, 3), tone(0.06, 900, 500, 0.015)), 0.0),
                    delay(mix(noise_burst(0.08, 0.02, 0.3, 4), tone(0.08, 500, 250, 0.03)), 0.55)))
write("hit", mix(noise_burst(0.07, 0.015, 0.1, 5), tone(0.07, 1400, 900, 0.02)))
write("enemy_die", mix(tone(0.5, 220, 55, 0.2), noise_burst(0.3, 0.08, 0.6, 6)))
write("player_hurt", mix(tone(0.25, 110, 60, 0.09), noise_burst(0.12, 0.03, 0.7, 7)))
print("ok")
