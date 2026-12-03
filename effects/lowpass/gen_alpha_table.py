#!/usr/bin/env python3
"""Generate the lowpass filter's coefficient table.

    python3 effects/lowpass/gen_alpha_table.py

The filter is the one-pole y[n] = y[n-1] + alpha * (x[n] - y[n-1]). For its
response to be exactly 3 dB down at the cutoff f, the pole p = 1 - alpha has to
satisfy |H| = 1/sqrt(2) there, which works out to

    p = b - sqrt(b^2 - 1),   b = 2 - cos(2 pi f / fs).

The usual shortcut alpha = f / (f + fs / (2 pi)) is close at low cutoffs but
lands well below the knob at high ones (a 10 kHz setting cut at 6.8 kHz), and
needs a divider in hardware. Instead the RTL looks alpha up here, at every
STEP_HZ, and interpolates between neighbours with the cutoff's low bits.

Explicit assignments in an initial block, as effects/phaser/gen_coef_table.py
does, because that is the ROM form Vivado, Verilator and Icarus all accept.
Standard library only.
"""

from __future__ import annotations

import math
from pathlib import Path

OUT_PATH = Path(__file__).resolve().parent / "rtl" / "lowpass_alpha_table.svh"

SAMPLE_RATE = 48000
STEP_BITS = 8               # one entry every 256 Hz
STEP_HZ = 1 << STEP_BITS
F_TOP = 10000               # the RTL clamps the cutoff to 100..10000 Hz
ENTRIES = F_TOP // STEP_HZ + 2   # the entry above the top, for interpolation
WIDTH = 17                  # unsigned Q16
SCALE = 1 << 16


def alpha(f: float) -> float:
    if f <= 0:
        return 0.0
    b = 2.0 - math.cos(2.0 * math.pi * f / SAMPLE_RATE)
    return 1.0 - (b - math.sqrt(b * b - 1.0))


def main() -> int:
    values = [int(round(alpha(i * STEP_HZ) * SCALE)) for i in range(ENTRIES)]
    assert all(0 <= v < (1 << WIDTH) for v in values), "an entry left the table's width"

    lines = [
        "// lowpass_alpha_table.svh - GENERATED, do not edit.",
        "//",
        "// One-pole lowpass coefficients alpha = 1 - p, with p = b - sqrt(b^2 - 1) and",
        "// b = 2 - cos(2 pi f / fs): exactly -3 dB at f. Unsigned Q16, one entry every",
        f"// {STEP_HZ} Hz from 0 Hz (fs = {SAMPLE_RATE}).",
        "// Regenerate with: python3 effects/lowpass/gen_alpha_table.py",
        "",
        "`ifndef LOWPASS_ALPHA_TABLE_SVH",
        "`define LOWPASS_ALPHA_TABLE_SVH",
        "",
        f"`define LOWPASS_ALPHA_ENTRIES   {ENTRIES}",
        f"`define LOWPASS_ALPHA_WIDTH     {WIDTH}",
        f"`define LOWPASS_ALPHA_STEP_BITS {STEP_BITS}",
        "",
        "`define LOWPASS_ALPHA_INIT \\",
    ]
    body = [f"    alpha_tab[{i}] = {WIDTH}'d{v};" for i, v in enumerate(values)]
    lines += [f"{line} \\" for line in body[:-1]]
    lines.append(body[-1])
    lines += ["", "`endif", ""]
    OUT_PATH.write_text("\n".join(lines), encoding="utf-8")
    print(f"wrote {OUT_PATH} ({ENTRIES} coefficients, {values[1]} .. {values[-1]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
