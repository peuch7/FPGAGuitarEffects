#!/usr/bin/env python3
"""Generate the phaser's all-pass coefficient table.

    python3 effects/phaser/gen_coef_table.py

Each all-pass stage is H(z) = (a + z^-1) / (1 + a z^-1), whose phase passes
through -90 degrees at frequency f when

    a = (tan(pi f / fs) - 1) / (tan(pi f / fs) + 1).

tan() can't be synthesised, so the RTL looks a up here: ENTRIES + 1 points along
a log-frequency sweep from F_MIN to F_MAX (one extra so the interpolation's
upper neighbour always exists). Position 0 is F_MIN, position ENTRIES is F_MAX;
the RTL interpolates between points with the low byte of the position.

Explicit assignments in an initial block, as effects/chorus/gen_sine_table.py
does, because that is the ROM form Vivado, Verilator and Icarus all accept.
Standard library only.
"""

from __future__ import annotations

import math
from pathlib import Path

OUT_PATH = Path(__file__).resolve().parent / "rtl" / "phaser_coef_table.svh"

SAMPLE_RATE = 48000
F_MIN = 100.0       # Hz, the bottom of the sweep (manual = 0)
F_MAX = 4000.0      # Hz, the top (manual + depth = 1)
ENTRIES = 256       # intervals along the sweep; the table has ENTRIES + 1 points
WIDTH = 18          # signed, Q16: -65536 is -1.0
SCALE = 1 << 16


def coef(f: float) -> float:
    t = math.tan(math.pi * f / SAMPLE_RATE)
    return (t - 1.0) / (t + 1.0)


def main() -> int:
    values = []
    for i in range(ENTRIES + 1):
        f = F_MIN * (F_MAX / F_MIN) ** (i / ENTRIES)
        values.append(int(round(coef(f) * SCALE)))
    # Below fs/4 every coefficient is in (-1, 0): check, since an out-of-range
    # literal would silently truncate in the RTL.
    assert all(-SCALE < v < 0 for v in values), "a coefficient left (-1, 0)"

    lines = [
        "// phaser_coef_table.svh - GENERATED, do not edit.",
        "//",
        f"// All-pass coefficients a = (tan(pi f/fs) - 1) / (tan(pi f/fs) + 1), Q16 signed,",
        f"// at {ENTRIES + 1} points from {F_MIN:g} Hz to {F_MAX:g} Hz on a log scale (fs = {SAMPLE_RATE}).",
        "// Regenerate with: python3 effects/phaser/gen_coef_table.py",
        "",
        "`ifndef PHASER_COEF_TABLE_SVH",
        "`define PHASER_COEF_TABLE_SVH",
        "",
        f"`define PHASER_COEF_ENTRIES {ENTRIES + 1}",
        f"`define PHASER_COEF_WIDTH   {WIDTH}",
        f"`define PHASER_F_MIN_HZ     {F_MIN:g}",
        f"`define PHASER_F_MAX_HZ     {F_MAX:g}",
        "",
        "`define PHASER_COEF_INIT \\",
    ]
    body = [f"    coef_tab[{i}] = -{WIDTH}'sd{-v};" for i, v in enumerate(values)]
    lines += [f"{line} \\" for line in body[:-1]]
    lines.append(body[-1])
    lines += ["", "`endif", ""]
    OUT_PATH.write_text("\n".join(lines), encoding="utf-8")
    print(f"wrote {OUT_PATH} ({ENTRIES + 1} coefficients, {values[0]} .. {values[-1]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
