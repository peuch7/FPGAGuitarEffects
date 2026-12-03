#!/usr/bin/env python3
"""Generate the highpass filter's coefficient table.

    python3 effects/highpass/gen_alpha_table.py

The filter is the one-pole y[n] = alpha * (y[n-1] + x[n] - x[n-1]), that is
H(z) = alpha (1 - z^-1) / (1 - alpha z^-1). For it to be exactly 3 dB down at
the cutoff f, with c = cos(2 pi f / fs), alpha solves
alpha^2 (3 - 4c) + 2c alpha - 1 = 0:

    alpha = (sqrt((1 - c)(3 - c)) - c) / (3 - 4c).

The usual shortcut alpha = (fs / 2 pi) / (f + fs / 2 pi) lands above the knob
at high cutoffs (a 2 kHz setting cut at 2.34 kHz) and needs a divider in
hardware. Instead the RTL looks alpha up here, at every STEP_HZ, and
interpolates between neighbours with the cutoff's low bits.

Explicit assignments in an initial block, as effects/phaser/gen_coef_table.py
does, because that is the ROM form Vivado, Verilator and Icarus all accept.
Standard library only.
"""

from __future__ import annotations

import math
from pathlib import Path

OUT_PATH = Path(__file__).resolve().parent / "rtl" / "highpass_alpha_table.svh"

SAMPLE_RATE = 48000
STEP_BITS = 6               # one entry every 64 Hz
STEP_HZ = 1 << STEP_BITS
F_TOP = 2000                # the spec's top cutoff; the RTL clamps to 100..F_TOP
ENTRIES = F_TOP // STEP_HZ + 2   # the entry above the top, for interpolation
WIDTH = 17                  # unsigned Q16: 65536 is 1.0, the 0 Hz entry
SCALE = 1 << 16


def alpha(f: float) -> float:
    if f <= 0:
        return 1.0
    c = math.cos(2.0 * math.pi * f / SAMPLE_RATE)
    return (math.sqrt((1.0 - c) * (3.0 - c)) - c) / (3.0 - 4.0 * c)


def main() -> int:
    values = [int(round(alpha(i * STEP_HZ) * SCALE)) for i in range(ENTRIES)]
    assert all(0 <= v < (1 << WIDTH) for v in values), "an entry left the table's width"

    lines = [
        "// highpass_alpha_table.svh - GENERATED, do not edit.",
        "//",
        "// One-pole highpass coefficients alpha = (sqrt((1-c)(3-c)) - c) / (3 - 4c),",
        "// c = cos(2 pi f / fs): exactly -3 dB at f. Unsigned Q16, one entry every",
        f"// {STEP_HZ} Hz from 0 Hz (fs = {SAMPLE_RATE}).",
        "// Regenerate with: python3 effects/highpass/gen_alpha_table.py",
        "",
        "`ifndef HIGHPASS_ALPHA_TABLE_SVH",
        "`define HIGHPASS_ALPHA_TABLE_SVH",
        "",
        f"`define HIGHPASS_ALPHA_ENTRIES   {ENTRIES}",
        f"`define HIGHPASS_ALPHA_WIDTH     {WIDTH}",
        f"`define HIGHPASS_ALPHA_STEP_BITS {STEP_BITS}",
        f"`define HIGHPASS_F_TOP_HZ        {F_TOP}",
        "",
        "`define HIGHPASS_ALPHA_INIT \\",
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
