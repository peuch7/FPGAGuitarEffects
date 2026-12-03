# Effects reference

Each effect lives in `effects/<name>/`. Its `effect.json` is the authority on its
knobs; the tables below are drawn from it and from the RTL.

**Clocks per stage** is the router time the effect costs when it is in the chain:
about 9 clocks of router overhead plus the effect's own latency, as measured by
`fx.py check`. The budget is 256 per sample for the whole chain.

## Conventions

- **Samples** are signed 24-bit Q0.23. Every effect must saturate rather than wrap
  when a result leaves -1.0..+1.0.
- **`q16` knobs** are 0..65535 for 0..1.0. Applying one is a 24 × 17-bit product
  shifted right by 16 (`(x * {1'b0, k}) >>> 16`), so 65535 is 1 − 2⁻¹⁶: inaudibly
  less than unity.
- **`raw` knobs** are counts, sometimes scaled: chorus `rate` is in centi-hertz
  (`factor` 0.01), so `rate=1.5` is stored as 150.
- **Natural units.** On the CLI and in presets, a value with a `.`, an exponent or a
  `%` is in natural units; a plain integer is the raw field
  ([fx_tool.md](fx_tool.md#knob-values)).

## Summary

| id | effect | what it does | clocks per stage | block RAM (est.) | status |
|---:|---|---|---:|---:|---|
| 1 | overdrive | soft clipping through a tanh curve, with asymmetry | 13 | 0 (LUT ROM) | complete |
| 2 | distortion | hard clipping, one-pole tone filter | 12 | 0 | complete |
| 3 | delay | 1 s delay line with feedback | 11 | ~36 RAMB36 | complete; see the feedback note |
| 4 | chorus | LFO-modulated short delay | 22 | ~2.5 RAMB36 | complete |
| 5 | reverb | Schroeder reverb, 4 combs + 2 all-passes | 14 | ~10 RAMB36 | complete |
| 6 | flanger | swept short delay with resonance, BF-3 style | 18 | 0 (LUT RAM) | complete |
| 7 | lowpass | first-order low-pass filter | 10 | 0 | complete |
| 8 | highpass | first-order high-pass filter | 10 | 0 | complete |
| 9 | phaser | four swept all-pass stages with resonance | 17 | 0 (LUT ROM) | complete |
| 10 | vibrato | pitch wobble from a smoothly swept delay | 16 | 0 (LUT RAM) | complete |
| 11 | boost | clean gain, 0 to +12 dB | 10 | 0 | complete |

---

## overdrive (id 1)

`effects/overdrive/rtl/overdrive.sv`, `overdrive_top.sv`, `tanh_lut.svh`

```
g = drive · (1 ± asymmetry/2)            + for positive samples, − for negative
y = tanh(g · x) · comp(drive) · level    comp: keeps the loudness level as drive rises
```

**Pipeline, four clocks:**
1. Registers the sample and its drive: `drive` (Q8.8) times the asymmetry gain, which
   is 1 + `asymmetry`/2 for positive samples and 1 − `asymmetry`/2 for negative ones.
   Also looks up `comp(drive)` and latches `level`.
2. Registers `x · g`, scaled so 1.0 sits at 2³¹.
3. Looks it up in a 256-entry tanh table covering −4..+4, with 8-bit linear
   interpolation; beyond ±4 it holds the table's end value (tanh(±4) ≈ ±0.9993). Then
   scales by `comp(drive)`.
4. Scales by `level`.

**Output compensation.** More drive would otherwise mean more volume. `comp(drive)` is
a 257-point table, 32 points per octave of drive, interpolated. It is calibrated so a
sine at 0.1 of full scale comes out with the same RMS at any drive as at drive 1.0.
It never boosts: at drive 1.0 and below it is exactly 1.

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `drive` | raw, factor 0.00390625 | 1.0x..255.0x | 6.0x | 0.1x | Gain into the soft clipper, 1x to 255x (0 to 48 dB). The output level is compensated, so more drive means more grit, not more volume. |
| 1 | `level` | q16, shown in % | 0.0%..100.0% | 100.0% | 0.1% | Output level. |
| 2 | `asymmetry` | q16, shown in % | 0.0%..100.0% | 20.0% | 0.1% | 0% clips both halves alike; more drives the positive half harder for even harmonics, like a tube amp. |

**Latency:** 4 clocks. **Memory:** the tanh and compensation tables are read
combinationally, so Vivado builds them from LUTs.

**Notes:**
- `drive` is a gain in natural units: `drive=8.0` is 8x. A plain integer is the raw
  Q8.8 field (256 = 1x), so `drive=8` is refused as below the 1x minimum.
- **Using it:** 2x–8x is a light, touch-sensitive crunch; 10x–30x a classic
  overdrive; above about 50x the tanh is a near-square wave, closer to a fuzz. There
  is no tone control, so at high drive it is bright: follow it with `lowpass`
  (around 4–6 kHz) to tame the fizz, as an amp's speaker would.
- **Level against bypass,** measured on the board with guitar recordings (December
  2026): at drive 6x, `level` 100% is as loud as bypass, and the default. At 30x and
  up the compression makes it about 1 dB louder at the same level; the presets set
  `level` 65–95%.
- `asymmetry` also adds a small DC offset (even harmonics include one). It is
  inaudible, but feedback effects later in the chain carry it.

## distortion (id 2)

`effects/distortion/rtl/distortion.sv`, `distortion_top.sv`

```
c = clip(x · drive)                      hard clip to full scale
s = s + α(tone) · (c − s)                one-pole low-pass ("tone")
y = s · comp(drive) · level              comp: keeps the loudness level as drive rises
```

`α` comes from a 17-entry table for cutoffs swept logarithmically from about 800 Hz
(`tone` = 0) to 12 kHz (`tone` = 1), as α = 1 − exp(−2π f / 48000), interpolated with
the knob's low 12 bits.

**Output compensation,** as in the overdrive: a 257-point table, 16 points per octave
of drive, calibrated so a sine at 0.1 of full scale keeps the RMS it has at drive 1.
It is exactly 1 at drive 1.

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `drive` | raw | 1x..255x | 16x | 1x | Gain into the hard clipper, 1x to 255x (0 to 48 dB), as the overdrive. The output level is compensated. |
| 1 | `tone` | q16, shown in % | 0.0%..100.0% | 50.0% | 0.1% | 0% is dark (about 800 Hz), 100% open (about 12 kHz). |
| 2 | `level` | q16, shown in % | 0.0%..100.0% | 90.0% | 0.1% | Output level, after clipping. |

**Latency:** 3 clocks: the clipper and tone filter, the compensation, the level.
**Memory:** none.

**Level against bypass,** measured on the board with guitar recordings (December
2026), tone 50%: `level` 90% at 16x (the default) and about 63% at 40x are as loud as
bypass. Higher drive compresses more, so it needs less level.

**Using it:** a hard clipper only clips once `drive` × the signal reaches full scale.
With a guitar peaking around 0.1–0.3 of full scale, that starts at about 4x–10x;
below it the output is clean (the compensation keeps the level). 16x–40x is a
classic distortion, 60x and up a saturated lead sound. `tone` around 30–50% (2–3
kHz) keeps it from sounding harsh.

## delay (id 3)

`effects/delay/rtl/delay.sv`, `delay_top.sv`

A circular buffer of 48000 samples (1 s):

```
d   = buf[n]                             the sample written `time` ago (in samples: time × 48)
y   = sat(x + d · mix)                   the dry signal always at full level
buf[n] ← sat(x + d' · feedback)
```

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `time` | raw, factor 0.0208333 | 20.0 ms..1000.0 ms | 350.0 ms | 1 ms | Delay time, 20 ms to 1 s. Slapback is 80-130 ms; a dotted eighth at 120 BPM is 375 ms. |
| 1 | `feedback` | q16, shown in % | 0.0%..50.0% | 30.0% | 0.1% | How much of each repeat is fed back: 0% gives one repeat. Capped at 50%. |
| 2 | `mix` | q16, shown in % | 0.0%..100.0% | 35.0% | 0.1% | Level of the repeats; the dry signal always passes at full level. |

**Latency:** 2 clocks. **Memory:** 48000 × 24 bits, about 36 RAMB36, the largest
single user of block RAM.

**Notes:**
- **Feedback uses the previous sample's read.** `d'` is the delayed sample read for
  the previous input, not the current one. The first repeat lands after exactly
  `time`; later repeats are spaced one sample further apart. That's
  inaudible, but a reference model that feeds back the current read differs from
  this RTL by that one sample.
- **Changing `time` restarts the line.** The buffer is cleared and refilled, so the
  repeats stop and the first new one comes `time` later: nothing stale from the old
  setting is heard. The same happens when the audio stops for more than two sample
  periods. Turning the knob is therefore heard as the echoes dropping out, not a
  tape-style pitch bend. The regression test is `make -C sim delay`.
- **Mix adds the repeats; it doesn't trade the dry signal for them.** Dry plus
  repeats can reach twice full scale, so the output saturates there rather than
  wrapping to the opposite rail.
- **Feedback stops at 0.5:** `delay_top` clamps it, and the knob's range says so.
- **`time` is in milliseconds** (the factor is 1/48, so the RTL still gets samples:
  350 ms is 16800). Its range, 20 ms to 1 s, is the knob's; the RTL clamps above 48000
  samples, and 0 would give a one-sample delay.
- **How loud the repeats are:** the first is `mix` × the dry level, and each later one
  `feedback` × the one before. Mix 100% makes the first repeat as loud as the playing
  itself, which sounds like a second guitarist a beat behind (Brian May's
  "Brighton Rock" canon); a repeat that sits behind the playing needs much less.
- **Using it:** 80–130 ms with one repeat (feedback 0–15%) is a slapback; 300–500 ms
  with feedback 25–40% and mix 15–30% sits behind a lead; set `time` to the song's
  beat (60000 / BPM ms per quarter note, × 0.75 for a dotted eighth).
- `MAX_DELAY_SAMPLES` in `delay.sv` sets the buffer size. Halving it frees about 18
  RAMB36 if you need room for another memory-hungry effect.

## chorus (id 4)

`effects/chorus/rtl/chorus.sv`, `chorus_top.sv`, `chorus_sine_table.svh`

```
lfo   = sin(2π · rate · t)                         1024-point table, interpolated
delay = delay + depth · lfo                        fractional samples
wet   = buf[n − delay]                             linear interpolation between taps
y     = sat(x · cos(mix · π/2) + wet · sin(mix · π/2))     equal power (fx_mix.svh)
```

A 13-state sequencer handles each sample:
1. Advance the phase accumulator (48 bits, for an accurate low-frequency rate).
2. Read and interpolate the sine table.
3. Compute the fractional delay.
4. Read the two neighbouring buffer entries and interpolate.
5. Mix.

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `rate` | raw, factor 0.01 | 0.10 Hz..8.00 Hz | 0.80 Hz | 0.01 Hz | LFO speed, 0.1 to 8 Hz. |
| 1 | `depth` | raw, factor 0.01 | 0.00 ms..5.00 ms | 2.00 ms | 0.01 ms | How far the delay swings either side of its centre, 0 to 5 ms. |
| 2 | `mix` | q16, shown in % | 0.0%..100.0% | 50.0% | 0.1% | Dry/wet, an equal-power crossfade: 50% is the classic chorus, as loud as the dry signal. |
| 3 | `delay` | raw, factor 0.1 | 5.0 ms..30.0 ms | 8.0 ms | 0.1 ms | The centre delay, 5 to 30 ms. Shorter is tighter; above about 20 ms it doubles. Never below the depth, so the sweep stays smooth. |

**Latency:** 13 clocks. **Memory:** 2048 × 24-bit buffer (42.7 ms, enough for
`delay` + `depth` = 35 ms) and a 1024 × 24-bit sine table: about 2.5 RAMB36.

**Notes:**
- **`chorus_sine_table.svh` is generated** by `effects/chorus/gen_sine_table.py` from
  the `delay` and `depth` knob definitions: delay scaling, buffer size, the phase
  increment per centi-hertz. **Rerun it if you change those knobs** in `effect.json`.
- **No back-pressure.** A sample arriving less than 13 clocks after the previous one
  is dropped. The router never does that.
- **`delay` starts at 5 ms, the most `depth` can be,** so the swing never reaches
  zero delay, where the RTL would have to hold it at one sample and flatten the sine.
- **Using it:** rate 0.5–1 Hz with depth 1–3 ms is a classic lush chorus; shorter
  delays (5–8 ms) sound tighter, 15–30 ms more like a doubled part. Rate above about
  4 Hz with depth over 2 ms is a seasick warble, and mix 100% turns it into a
  vibrato.
- **The mix is an equal-power crossfade,** as a chorus pedal is voiced: at 50% dry
  and wet are both 0.707, equal but together as loud as the dry signal on average.
  The gains come from `router/rtl/fx_mix.svh`, shared with the phaser. Until
  December 2026 it was `x · (1 − mix) + wet · mix`, 3 dB quieter than bypass at 50%.
  The sum can pass full scale on a correlated input, so it is saturated.

## reverb (id 5)

`effects/reverb/rtl/reverb.sv`, `reverb_top.sv`

```
comb_k  = damped feedback comb, k = 0..3, delays 1687 / 1801 / 2113 / 2311 samples (35–48 ms):
          lp = (1 − damping) · buf[n − L] + damping · lp      one-pole low-pass in the loop
          buf[n] = x + decay · lp                             so the highs die first
          comb_k = buf[n − L]                                 the delayed sample, as in Freeverb
wet     = allpass_83( allpass_241( (comb_0 + comb_1 + comb_2 + comb_3) / 4 ) )    g = 0.5
y       = sat(x + wet · mix)                            the dry always at full level
```

Delay-line samples are Q23 kept in 32 bits, which gives 8 bits of headroom so comb
recirculation can't wrap. Products are rounded (half an LSB added before the shift)
and results saturated.

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `decay` | q16, shown in % | 0.0%..98.0% | 70.0% | 0.1% | How long the tail rings. Capped at 98%. |
| 1 | `damping` | q16, shown in % | 0.0%..70.0% | 30.0% | 0.1% | How fast the highs die away inside the tail: 0% is bright, 70% (the cap) dark and warm. |
| 2 | `mix` | q16, shown in % | 0.0%..100.0% | 30.0% | 0.1% | Reverb level, added to the dry signal, which always passes at full level. |

**Latency:** about 5 clocks (combs, all-pass 1, all-pass 2, mix). **Memory:**
8236 × 32 bits across six delay lines, about 10 RAMB36 after rounding each line up to
whole blocks.

**Notes:**
- The clamps keep the combs stable (feedback below 1) regardless of the knob.
- **`decay` sets the tail length,** steeply near the top: 30% rings about 0.25 s,
  50% 0.4 s, 70% 0.8 s (a room), 90% 2.7 s (a hall), 98% about 14 s.
- **`damping` is a low-pass in the loop,** with a gain of 1 at low frequencies, so it
  darkens the tail without shortening it. Each pass through a comb (about 40 ms)
  filters the tail again, so its effect builds: at 50% the tail is rolled off above
  about 2 kHz within half a second. It stops at 70% because higher settings leave
  only the bass.
- **The wet signal starts 35 ms after the dry,** when the shortest comb first answers:
  each comb's output is its delayed sample. Until December 2026 the combs output the
  sample being written, `x + decay · lp`. That put the dry input into the wet path
  with no delay, so the mix added the dry signal to an all-passed copy of itself.
  On the board, with decay 0 to isolate it, that notched the dry tone by up to 6 dB
  at mix 25% and 30 dB at mix 50% (at 0.8, 1.2 and 5.6 kHz), like a parked phaser.
  It also made the wet signal about 5 dB louder than the tail alone, so mixes set
  before the fix give less reverb after it.
- **`mix` adds the reverb; the dry signal always passes at full level,** as on a
  reverb pedal's effect-level knob, and as the delay adds its repeats. Until December
  2026 it was a crossfade, `x · (1 − mix) + wet · mix`, so turning the reverb up
  turned the guitar down. There is no fully wet setting any more.
- **How loud the tail is:** with mix 100% the tail alone, on a guitar, is about
  −5 dB against the dry at decay 30–50%, −3 dB at 70%, −1 dB at 85% and +1 dB at 90%.
  So mix 30% at decay 50% puts the tail about 15 dB under the playing, a touch of
  room; mix 40% at decay 85% about 9 dB under, a lead hall; mix 60–80% at decay
  80–90% is drenched (surf, ambient). These come from a model of the RTL, checked
  against the board before the change.
- **Using it:** decay 50–80% and damping 30–50% with mix 25–40% is a natural room or
  hall. At decay above 90% with a loud input and a high mix the sum can pass full
  scale; the output saturates.
- **Measured on the board** (before the comb-output fix, which doesn't change the
  tail's decay): RT60 0.24 s at decay 30%, 0.42 s at 50%, 0.80 s at 70%, 2.6 s at 90%,
  about 12 s at 98%. With damping at 70% the tail's 4–12 kHz content sits 46 dB
  below its 0.1–1 kHz content.
- **Tested** in `tb_router` after the fix: at mix 100% an impulse produces nothing
  for the first 35.1 ms. Before it, against a floating-point model of the old
  algorithm on a noise burst at decay 98%: within 193 LSB of a 1.9-million peak.


## flanger (id 6)

`effects/flanger/rtl/flanger.sv`, `flanger_top.sv`

In the spirit of the Boss BF-3's standard mode, for guitar: a very short delay swept up
and down by a triangle LFO and mixed 50/50 with the dry signal, so the comb filter's
notches sweep across the spectrum. RES feeds the delayed signal back for the sharper,
ringing sound.

```
lfo   = triangle at rate, 0..1                    40-bit phase accumulator
delay = manual + depth · lfo · 5 ms               fractional samples, at least 1
wet   = buf[n − delay]                            linear interpolation between taps
buf[n] = x + res · wet                            saturated to 24 bits
y     = sat((x + wet) · 0.707)                   equal parts (the deepest notches), equal power
```

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `rate` | raw, factor 0.01 | 0.10 Hz..10.00 Hz | 0.40 Hz | 0.01 Hz | LFO speed, 0.1 to 10 Hz. |
| 1 | `depth` | q16, shown in % | 0.0%..100.0% | 60.0% | 0.1% | How far the sweep travels above manual: 100% is 5 ms. |
| 2 | `res` | q16, shown in % | 0.0%..95.0% | 50.0% | 0.1% | Resonance: feedback around the delay. Higher rings and whooshes more. Capped at 95%. |
| 3 | `manual` | raw, factor 0.01 | 0.10 ms..5.00 ms | 1.00 ms | 0.01 ms | The shortest delay, where the sweep starts, 0.1 to 5 ms. |

Four knobs, one per panel knob. There's no mix knob: like the BF-3, dry and wet are
always equal, which gives the deepest notches.

**Left out, for now:** the BF-3's other modes (Ultra, Gate/Pan, Momentary), tap tempo,
its stereo outputs and its bass input.

**Latency:** 9 clocks. **Memory:** a 512 × 24-bit line (10.7 ms, enough for `manual`
+ the full sweep = 10 ms), in LUT RAM (about 200 LUTs): block RAM is full.

**Tested** against a floating-point model of the same algorithm, on noise, sines and
full-scale squares, with `res` at its cap: within 12 LSB.

**Using it:** rate 0.2–0.5 Hz, depth 50–80% and res 40–70% is the classic jet sweep;
res 0–20% is subtler, closer to a chorus. A low `manual` (0.1–1 ms) sweeps the
notches high and metallic, a higher one lower and darker.

**Level:** dry and wet are each scaled by 0.707, so on average it is as loud as
bypass, as a flanger pedal is voiced. Until December 2026 the output was
`(x + wet) / 2`, about 3 dB quieter. In phase the sum can pass full scale, so it is
saturated.

## lowpass (id 7)

`effects/lowpass/rtl/lowpass.sv`, `lowpass_top.sv`, `lowpass_alpha_table.svh`

```
y = y + α (x − y)              α from a table: exactly −3 dB at the cutoff
```

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `cutoff` | raw | 500 Hz..10000 Hz | 3000 Hz | 10 Hz | Cutoff frequency, 500 Hz to 10 kHz. Lower is darker. |

**Latency:** 1 clock. **Memory:** none.

**Notes:**
- **α comes from a table,** one entry every 256 Hz, interpolated with the cutoff's
  low byte. Each entry is the exact one-pole coefficient for that −3 dB point:
  α = 1 − p, p = b − √(b² − 1), b = 2 − cos(2π f / fs).
- **`lowpass_alpha_table.svh` is generated** by `effects/lowpass/gen_alpha_table.py`.
- The shortcut α = f / (f + fs/2π) it replaces put the cutoff well below the knob near
  the top (a 10 kHz setting cut at 6.8 kHz), and needed a divider every clock.
- **Tested:** at every setting tried from 500 Hz to 10 kHz the gain at the knob's
  frequency is −3.01 dB.
- **Using it:** 4–6 kHz after a drive tames fizz like a guitar speaker; 1–2 kHz is a
  dark, muffled tone.

## highpass (id 8)

`effects/highpass/rtl/highpass.sv`, `highpass_top.sv`, `highpass_alpha_table.svh`

```
y = α (y + x − x[n−1])         α from a table: exactly −3 dB at the cutoff
```

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `cutoff` | raw | 100 Hz..2000 Hz | 150 Hz | 1 Hz | Cutoff frequency, 100 Hz to 2 kHz. Higher is thinner. |

**Latency:** 1 clock. **Memory:** none.

**Notes:**
- Rounds symmetrically and saturates to 24 bits: a high-pass overshoots on sharp
  edges.
- **α comes from a table,** one entry every 64 Hz, interpolated: the exact
  coefficient for each −3 dB point, α = (√((1 − c)(3 − c)) − c) / (3 − 4c),
  c = cos(2π f / fs). **`highpass_alpha_table.svh` is generated** by
  `effects/highpass/gen_alpha_table.py`. The shortcut it replaces put a 2 kHz
  setting at 2.34 kHz and needed a divider every clock.
- **Tested:** −3.00 to −3.01 dB at the knob's frequency from 100 Hz to 2 kHz. This
  filter type loses up to 1 dB near 20 kHz at its top setting, far above the
  guitar.
- **Using it:** 80–150 Hz before a drive tightens the low end (like the bass cut in a
  Tube Screamer); 500 Hz–1 kHz is a thin, telephone-like sound.

## phaser (id 9)

`effects/phaser/rtl/phaser.sv`, `phaser_top.sv`, `phaser_coef_table.svh`

In the spirit of the classic guitar phasers: four first-order all-pass filters in a
row, their corner frequency swept by a triangle LFO, mixed with the dry signal. An
all-pass only shifts phase, so the mix cancels wherever the chain has turned the
signal half a cycle: two notches that glide up and down. RES feeds the output back,
sharpening them.

```
lfo  = triangle at rate, 0..1
f    = 174 Hz · (4000/174)^(depth · lfo)         log sweep, from a table
a    = (tan(π f/fs) − 1) / (tan(π f/fs) + 1)     the all-pass coefficient
v    = x + res · wet[n−1]                        saturated
wet  = AP(AP(AP(AP(v))))                         AP: y = a (v − y[n−1]) + v[n−1]
y    = sat(x · cos(mix · π/2) + wet · sin(mix · π/2))   equal power (fx_mix.svh)
```

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `rate` | raw, factor 0.01 | 0.10 Hz..10.00 Hz | 0.50 Hz | 0.01 Hz | LFO speed, 0.1 to 10 Hz. |
| 1 | `depth` | q16, shown in % | 0.0%..100.0% | 70.0% | 0.1% | How far the sweep travels: 0% parks it at about 175 Hz, 100% reaches 4 kHz. |
| 2 | `res` | q16, shown in % | 0.0%..90.0% | 30.0% | 0.1% | Resonance: feedback around the all-passes. Higher is more vocal. Capped at 90%. |
| 3 | `mix` | q16, shown in % | 0.0%..100.0% | 50.0% | 0.1% | Dry/wet, an equal-power crossfade: 50% gives the deepest notches, as loud as the dry signal. |

**Latency:** 8 clocks, one all-pass stage per clock through one multiplier.
**Memory:** none; the 257-entry coefficient table is LUT ROM.

**Notes:**
- **`phaser_coef_table.svh` is generated** by `effects/phaser/gen_coef_table.py`
  (tan() can't be synthesized). Rerun it after changing its sweep range.
- The sweep's start, 174 Hz, is fixed in `phaser.sv` (`SWEEP_START`); a `manual`
  knob could expose it. `depth` scales the rest of the span (`SWEEP_SPAN`), so 100%
  ends exactly at 4 kHz.
- **RES adds gain at the resonance:** the wet signal is up to 1 / (1 − res) louder
  there, 10x at the 90% cap. On a loud chord (0.3 of full scale) the wet peaks near
  0.94 of full scale at the cap; play harder and it saturates.
- **Using it:** rate 0.3–0.8 Hz, depth 60–100%, res 0–30% and mix 50% is the classic
  slow swirl; res 50–80% is more vocal; rate 3–6 Hz is a fast, rotary-like throb.
- **The mix is an equal-power crossfade** (`router/rtl/fx_mix.svh`, as the chorus): at
  50% dry and wet are both 0.707, equal, so the notches are as deep as ever, and the
  result is as loud as bypass on average. Until December 2026 it was
  `x · (1 − mix) + wet · mix`, 3 dB quieter at 50%. The sum is saturated.
- The all-pass products are rounded to nearest, not truncated: truncation's bias
  builds up in the recursion.
- **Tested:** with the sweep parked, the notches land on the predicted frequencies
  at −80 dB, the corner frequency passes at 0.00 dB, and a floating-point model
  agrees within 32 LSB, `res` at its cap included.

## vibrato (id 10)

`effects/vibrato/rtl/vibrato.sv`, `vibrato_top.sv`

In the spirit of the Boss VB-2: a short delay swung smoothly by an LFO, with only the
delayed signal at the output. A lengthening delay plays back flat and a shortening
one sharp, so the pitch wavers, with no dry signal to beat against.

```
lfo   = parabolic sine at rate, −1..1             4p(1−p) per half cycle
delay = 0.5 ms + depth · (1 + lfo)                fractional samples
y     = buf[n − delay]                            linear interpolation, wet only
```

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `rate` | raw, factor 0.01 | 1.00 Hz..15.00 Hz | 5.00 Hz | 0.01 Hz | LFO speed, 1 to 15 Hz. |
| 1 | `depth` | raw, factor 0.01 | 0.00 ms..4.00 ms | 0.60 ms | 0.01 ms | Swing either side of the centre delay, 0 to 4 ms. The pitch swings +-8 x rate x depth: 5 Hz and 1 ms is +-4%. |

**The pitch swings ±8 × rate × depth:** 5 Hz and 1 ms is ±4%, about two thirds of a
semitone; the full 15 Hz and 4 ms is a wild ±48%.

**Why not a triangle LFO,** as the flanger has: the pitch follows the delay's slope, so
a triangle would make it jump between two values. The parabolic sine is within 6% of
a true sine and its slope is continuous, so the pitch glides; it costs one multiply
and no table.

**Latency:** 7 clocks, plus the delay itself (0.5 ms + `depth`). **Memory:** a 512 ×
24-bit line in LUT RAM (about 200 LUTs).

**Tested:** a 1 kHz tone at the defaults swings 960..1040 Hz, exactly the predicted
±4%; depth 0 is a clean 24-sample delay; a floating-point model agrees within 1 LSB.

**Using it:** rate 4–7 Hz with depth 0.5–1.5 ms is a singer's vibrato (±2–6%, a
third to a full semitone); a slow 1–2 Hz rate with more depth is a seasick, tape-like
warble. Above about ±10% (rate × depth over 12.5 Hz·ms) it stops sounding like
vibrato and becomes a siren.

## boost (id 11)

`effects/boost/rtl/boost.sv`

```
y = sat(x · 10^(gain / 20))              gain 0 to +12 dB, 0.5 dB steps
```

| slot | knob | scale | range | default | step | meaning |
|---|---|---|---|---|---|---|
| 0 | `gain` | raw, factor 0.5 | 0.0 dB..12.0 dB | 3.0 dB | 0.5 dB | Gain, 0 to +12 dB. At the end of a chain it makes up level; before a drive it pushes the clipper harder. |

**Latency:** 1 clock. **Memory:** none; the gain is a 25-entry table.

**Using it:**
- The default, +3 dB, is a solo boost.
- At the end of a preset, to bring it back to the dry signal's loudness. The other
  effects never add gain, so a chain of modulation and reverb can only be as loud as
  bypass or quieter.
- As a solo boost: +2 to +4 dB at the end of the chain.
- In front of the overdrive or distortion, as a boost pedal in front of an amp:
  more saturation, without changing the drive's own setting.

It saturates at full scale, and the router clamps its output to −1 dBFS
([router.md](router.md#output-ceiling)), so too much boost sounds like clipping.

**Tested** in `tb_router`: 0.000, +6.000 and +12.000 dB on a sine; on a loud input
it saturates cleanly.

---

## Behavior shared by all effects

- **State freezes while an effect is out of the chain.** Its buffers keep whatever
  they held, and it resumes from there when it is added back.
- **Knob changes apply from the next sample routed through the effect.** The router
  latches knobs per effect just before dispatching it ([router.md](router.md)).
  Effects don't smooth knob changes, so a large jump (delay length, say) can click.
- **Reset** (`rst_n`, from `rst_audio`) clears registers, not memories. The delay
  lines (chorus, reverb, flanger, vibrato) start at zero when the FPGA is programmed
  and are cleared only by reprogramming. The delay effect is the exception in
  effect: after a reset it refills its line before playing any repeat.

## Measured on the board

December 2026, through the codec (line in at +12 dB, line out), with test tones and
recordings played from a computer and recorded with an audio interface. Before the
reverb, chorus, phaser and flanger mix changes above:

| effect | measured |
|---|---|
| dry path | unity gain, 0.05% THD at −20 dBFS, idle noise −79 dBFS |
| lowpass | −3 dB within 0.4% of the knob, 500 Hz to 10 kHz |
| highpass | matches its formula within 0.01 dB, 100 Hz to 2 kHz |
| overdrive | output level within 0.9 dB from 1x to 255x drive (0.1 FS sine); asymmetry adds even harmonics, 0% to 7.5% at 16x |
| distortion | clean to 8x, clipping from 10x on a 0.1 FS sine; tone −3 dB at 0.8, 1.6, 3.1, 6.4 and 16 kHz for 0–100% |
| delay | repeats within one sample of `time`; levels within 0.1 dB of `mix · feedback^n` |
| chorus | rate and pitch swing within 1% of `rate` and ±2π · rate · depth; centre delay exact |
| vibrato | rate exact; swing as documented |
| flanger | triangle sweep from `manual` to `manual + depth · 5 ms` at `rate` |
| phaser | parked notches at 70 and 422 Hz (predicted 72 and 420) |
| reverb | RT60 0.24 / 0.42 / 0.80 / 2.6 / 12 s at decay 30 / 50 / 70 / 90 / 98% |
| router | the slowest 7-stage chain ran 10 s with no dropped samples and no flags |

## Testing an effect

- `python3 scripts/fx.py check` proves each effect answers once per sample, never
  times out, and fits the cycle budget.
- `sim/tb_router.sv` plays any sample list through any patch ([verification.md](verification.md)).
- There are no reference models here. For how an effect *sounds*, listen on the
  board, or run a recording through `tb_router` and convert its `+out` file to a WAV.
