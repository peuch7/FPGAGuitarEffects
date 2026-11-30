# Block diagrams

Simple block diagrams of the design, for the project report and the poster. Each
is an SVG, so it scales to any size without blurring. They show what each part
does, not every register; the RTL and the other documents have the details.

| diagram | shows | details in |
|---|---|---|
| [overview.svg](overview.svg) | the whole pedal: audio path, processor, programmable logic, controls | [architecture.md](../architecture.md) |
| [routing.svg](routing.svg) | how the routing block runs a sample through the chain held in patch memory | [router.md](../router.md) |
| [overdrive.svg](overdrive.svg) | drive with asymmetry, soft clip (tanh), auto level, level | [effects.md](../effects.md#overdrive-id-1) |
| [distortion.svg](distortion.svg) | drive, hard clip, tone filter, auto level, level | [effects.md](../effects.md#distortion-id-2) |
| [delay.svg](delay.svg) | delay line with feedback; repeats added to the full dry signal | [effects.md](../effects.md#delay-id-3) |
| [chorus.svg](chorus.svg) | LFO-swept short delay mixed with the dry signal | [effects.md](../effects.md#chorus-id-4) |
| [reverb.svg](reverb.svg) | four comb filters, two all-passes, dry/wet mix | [effects.md](../effects.md#reverb-id-5) |
| [flanger.svg](flanger.svg) | triangle-swept short delay with resonance | [effects.md](../effects.md#flanger-id-6) |
| [lowpass.svg](lowpass.svg) | first-order low-pass filter | [effects.md](../effects.md#lowpass-id-7) |
| [highpass.svg](highpass.svg) | first-order high-pass filter | [effects.md](../effects.md#highpass-id-8) |
| [phaser.svg](phaser.svg) | four swept all-pass stages, resonance and mix | [effects.md](../effects.md#phaser-id-9) |
| [vibrato.svg](vibrato.svg) | a smoothly swept delay, wet only | [effects.md](../effects.md#vibrato-id-10) |

## Colors

- **Navy:** the processing system and the audio codec.
- **Teal:** the programmable logic: effects (white), and routing, memory and mix
  stages (filled).
- **Amber:** what the player controls: the encoders, the screen, the serial
  terminal, and each effect's knobs.
- **Lavender:** the analog parts outside the Zybo.

Solid arrows carry audio. Dashed arrows carry settings: amber from the knobs and
controls, navy from the processor. Triangles are gain stages.

## Overview

![Overview of the whole design](overview.svg)

## Routing block

![The routing block](routing.svg)

## Effects

![Overdrive](overdrive.svg)

![Distortion](distortion.svg)

![Delay](delay.svg)

![Chorus](chorus.svg)

![Reverb](reverb.svg)

![Flanger](flanger.svg)

![Lowpass](lowpass.svg)

![Highpass](highpass.svg)

![Phaser](phaser.svg)

![Vibrato](vibrato.svg)
