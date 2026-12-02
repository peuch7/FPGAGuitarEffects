#!/usr/bin/env python3
"""Host tests for the CLI firmware (sw/fx_cli), against a fake patch memory.

Builds sw/fx_cli with sim/host/host_*.c in place of board.c, codec.c and panel_zynq.c,
types commands at it, and checks the words left in patch memory against what
the generator says that chain must look like (fxlib.routermap.bank_writes,
the same stores the ARM's router_map.h makes). Also checks that the
C knob parser agrees with the Python one bit for bit, rounding included.

    python3 sim/host/test_cli.py
"""

from __future__ import annotations

import os
import random
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

from fxlib import routermap as rm  # noqa: E402
from fxlib.project import Project  # noqa: E402
from fxlib.spec import SpecError  # noqa: E402

CFLAGS = ["-std=c11", "-D_DEFAULT_SOURCE", "-Wall", "-Wextra", "-Werror", "-O1",
          "-I", str(ROOT / "sw" / "fx_cli"), "-I", str(ROOT / "gen" / "sw")]
FIRMWARE = ["cli.c", "chain.c", "knob.c", "patch.c", "main.c", "ui.c", "lcd.c"]
HOST = ["host_platform.c", "host_panel.c", "host_store.c"]

project = Project()
SPECS = {s.name: (s, i) for s, i in project.effects()}
PRESETS = {name: [stage for _, stage in stages] for name, _, stages in project.presets()}
failures = []


def check(cond: bool, what: str) -> None:
    print(("  ok    " if cond else "  FAIL  ") + what)
    if not cond:
        failures.append(what)


def build(work: Path) -> tuple:
    cli = work / "fx_cli_host"
    kc = work / "knob_check"
    common = [str(ROOT / "gen" / "sw" / "fx_table.c"), "-lm"]
    subprocess.run(["cc", *CFLAGS, "-o", str(cli), *[str(ROOT / "sw" / "fx_cli" / f) for f in FIRMWARE],
                    *[str(ROOT / "sim" / "host" / f) for f in HOST], *common], check=True)
    subprocess.run(["cc", *CFLAGS, "-o", str(kc), str(ROOT / "sw" / "fx_cli" / "knob.c"),
                    str(ROOT / "sim" / "host" / "knob_check.c"), *common], check=True)
    return cli, kc


def stage(name: str, **params) -> rm.Stage:
    spec, fx_id = SPECS[name]
    return fx_id, spec.resolve(params)


def run(cli: Path, work: Path, commands, init=None, env=None):
    init_path, dump_path = work / "init.txt", work / "dump.txt"
    init_path.write_text("".join(f"{a:x} {v:x}\n" for a, v in (init or {}).items()))
    e = dict(os.environ, FX_BRAM_INIT=str(init_path), FX_BRAM_DUMP=str(dump_path), **(env or {}))
    res = subprocess.run([str(cli)], input="\n".join(commands) + "\n", capture_output=True,
                         text=True, env=e, timeout=30)
    mem = {}
    for line in dump_path.read_text().splitlines():
        a, v = line.split()
        mem[int(a, 16)] = int(v, 16)
    return res.stdout, mem


def with_knob(st: rm.Stage, name: str, value: str) -> rm.Stage:
    """A resolved stage with one knob set from text, the rest bit for bit as they were."""
    fx_id, bits = st
    spec = next(s for s, i in SPECS.values() if i == fx_id)
    p = next(p for p in spec.params if p.name == name)
    bits = list(bits)
    bits[p.index] = p.to_bits(value)
    return fx_id, bits


def active_chain_ok(mem, expected) -> bool:
    bank = mem[rm.CTRL_WORD] & 1
    return all(mem[a] == v for a, v in rm.bank_writes(expected, bank))


def power_on_image(name: str):
    return rm.power_on_image(PRESETS[name])


def main() -> int:
    work = ROOT / "build" / "sim" / "cli"
    work.mkdir(parents=True, exist_ok=True)
    cli, kc = build(work)
    print("built the CLI for the host")

    # 1. A preset lands in patch memory exactly as the generator writes it.
    for name, stages in PRESETS.items():
        _, mem = run(cli, work, [f"preset {name}"], init=power_on_image(project.registry.power_on))
        check(active_chain_ok(mem, stages) and mem[rm.CTRL_WORD] == 1, f"preset {name} -> bank 1")

    # 2. Editing commands.
    cmds = ["clear", "add delay delay_samples=24000 mix=0.5", "add reverb",
            "insert 1 chorus rate=1.5 depth=3.0", "set delay feedback=45%", "mv 3 1"]
    expected = [stage("reverb"), stage("chorus", rate=1.5, depth=3.0),
                stage("delay", delay_samples=24000, mix=0.5, feedback="45%")]
    out, mem = run(cli, work, cmds)
    check(active_chain_ok(mem, expected), "clear/add/insert/set/mv build the expected chain")
    check(mem[rm.CTRL_WORD] == len(cmds) % 2, "each edit switches bank once")

    # 3. Bad commands change nothing.
    bad = ["add nope", "add delay", "add delay", "set 5 mix=0.1", "set delay nope=1",
           "set delay mix=2.0", "set delay delay_samples=60000", "rm 9", "mv 1 9", "frobnicate",
           "bypass 9", "bypass delay maybe"]
    out, mem = run(cli, work, ["clear"] + bad)
    check(active_chain_ok(mem, [stage("delay")]), "rejected commands leave the chain alone")
    for msg in ("no effect 'nope'", "already in the chain", "not in the chain", "has no knob",
                "outside", "unknown command", "usage: bypass"):
        check(msg in out, f"error message: {msg!r}")

    # 4. At boot the CLI shows whatever the BRAM holds (the bitstream's power-on patch).
    out, _ = run(cli, work, ["show"], init=power_on_image("pedalboard"))
    check("1. overdrive" in out and "drive=8.000" in out and "3. reverb" in out,
          "boot reads back the power-on patch")

    # 5. No audio clock: a warning, not a hang.
    out, mem = run(cli, work, ["add delay"], env={"FX_NO_AUDIO": "1"})
    check("has not picked up" in out and active_chain_ok(mem, [stage("delay")]),
          "no audio: warns and still writes the patch")

    # 5b. Malformed positions and argument lists are refused, not half-read.
    out, mem = run(cli, work, ["clear", "add delay", "add reverb", "mv 1x 2", "insert 1x chorus",
                               "rm 0", "set 3 mix=0.1", "gain 1e300", "vol abc",
                               "set delay " + " ".join(["mix=0.2"] * 25)])
    check(active_chain_ok(mem, [stage("delay"), stage("reverb")]), "malformed arguments change nothing")
    check(out.count("position must be") == 1 and "usage: mv" in out and "usage: gain" in out
          and "usage: vol" in out and "too many arguments" in out, "malformed arguments are reported")

    # 6. A full chain: seven stages fit, and an eighth effect is refused.
    names = list(SPECS)
    out, mem = run(cli, work, ["clear"] + [f"add {n}" for n in names])
    check(active_chain_ok(mem, [stage(n) for n in names[:7]]) and "the chain is full (7 stages)" in out,
          "seven effects in one chain; an eighth is refused, and the seven stay")

    # 6b. Bypass: the stage leaves patch memory but stays in the chain, knobs and all.
    out, mem = run(cli, work, ["clear", "add delay mix=0.3", "add reverb", "bypass delay"])
    check(active_chain_ok(mem, [stage("reverb")]) and "(bypassed)" in out and "1 bypassed" in out,
          "bypass: the stage leaves patch memory, show still lists it")
    out, mem = run(cli, work, ["clear", "add delay mix=0.3", "add reverb", "bypass 1", "add delay",
                               "set delay feedback=0.2", "bypass delay off"])
    check(active_chain_ok(mem, [stage("delay", mix=0.3, feedback=0.2), stage("reverb")])
          and "already in the chain" in out, "bypass off: back in place, with knobs set while bypassed")
    out, mem = run(cli, work, ["clear", "add delay", "bypass delay", "bypass delay"])
    check(active_chain_ok(mem, [stage("delay")]), "bypass with no on/off toggles")

    # 6c. Bypass all: the router gets the dry signal, the chain stays, edits still land.
    pedal = PRESETS["pedalboard"]
    out, mem = run(cli, work, ["preset pedalboard", "bypass all"])
    check(active_chain_ok(mem, []) and "3 stages, ALL BYPASSED" in out,
          "bypass all: patch memory empty, show still lists the chain")
    out, mem = run(cli, work, ["preset pedalboard", "bypass all on", "set delay mix=0.2", "bypass all"])
    check(active_chain_ok(mem, [pedal[0], with_knob(pedal[1], "mix", "0.2"), pedal[2]]),
          "bypass all off (toggle): the chain comes back, with knobs set while bypassed")
    out, mem = run(cli, work, ["preset pedalboard", "bypass all on", "preset ambient"])
    check(active_chain_ok(mem, PRESETS["ambient"]), "loading a preset turns bypass all off")
    out, _ = run(cli, work, ["bypass all maybe"])
    check("usage: bypass all" in out, "bypass all: bad word reported")

    # 6d. Stored presets: save, load, and kept in the store across a restart.
    store = work / "fx_presets.bin"
    store.unlink(missing_ok=True)
    env = {"FX_STORE": str(store)}
    out, mem = run(cli, work, ["preset pedalboard", "bypass delay", "save 2", "clear", "preset 2"], env=env)
    check("presets 1-3: on the SD card, none saved yet" in out and "saved preset 2: overdrive > delay "
          "(bypassed) > reverb (on the SD card)" in out and active_chain_ok(mem, [pedal[0], pedal[2]]),
          "save 2, then preset 2: the same chain, per-stage bypass included")
    out, mem = run(cli, work, ["preset 2", "preset 1", "preset"], env=env)
    check(active_chain_ok(mem, [pedal[0], pedal[2]]) and "preset 1 is empty" in out
          and "presets 1-3: on the SD card\n" in out and "  1              (empty)" in out
          and "  2              overdrive > delay (bypassed) > reverb" in out,
          "after a restart: preset 2 is still there, preset 1 is empty, and preset lists them")
    out, mem = run(cli, work, ["preset ambient", "save 2", "preset clean", "preset 2"], env=env)
    check(active_chain_ok(mem, PRESETS["ambient"]), "saving again replaces the preset")
    out, mem = run(cli, work, ["preset pedalboard", "save 3", "clear", "preset 3"])
    check(active_chain_ok(mem, pedal) and "presets 1-3: no SD card" in out
          and "(until power-off: no SD card)" in out, "no SD card: presets still work until power-off")
    store.write_bytes(b"not a preset file")
    out, mem = run(cli, work, ["preset 2"], env=env)
    check("unreadable: starting empty" in out and "preset 2 is empty" in out,
          "a corrupt preset file is ignored, not trusted")
    out, _ = run(cli, work, ["save", "save 4", "save x", "preset 9"])
    check(out.count("usage: save <1-3>") == 3 and "no preset '9'" in out, "save and preset: bad numbers")
    store.unlink(missing_ok=True)

    # 7. Knob parsing: C and Python agree, rounding and ranges included.
    rng = random.Random(7)
    cases = []
    for name, (spec, _) in SPECS.items():
        for p in spec.params:
            texts = [str(p.lo), str(p.hi), str(p.hi + 1), "0.5", "50%", "1.0", "0.0", "-0.1",
                     "12.5%", "0x10", "1e-3",
                     # the grammar's edges: C and Python must refuse the same things
                     "0b101", "1_000", "0X1E", "0x1.8p1", "1e999", "-1e999", "+5", "-0x10", "nan",
                     "inf", ".5", "5.", "1.5e", "e5", "50%%", "%", "0x", "+", "1e+2", "010",
                     "99999999999999999999", "0xFFFFFFFFFFFF"]
            for _ in range(40):
                v = rng.uniform(-0.1, 1.1) * (p.natural(p.hi) - p.natural(p.lo)) + p.natural(p.lo)
                texts.append(f"{v:.{rng.randint(1, 6)}f}")
            # Exact halves, where round-half-even matters.
            if p.scale == "q16":
                texts += [f"{(k + 0.5) / 65535:.17g}" for k in (0, 1, 2, 32766, 32767)]
            cases += [(name, p, t) for t in texts]
    stdin = "".join(f"{n} {p.name} {t}\n" for n, p, t in cases)
    got = subprocess.run([str(kc)], input=stdin, capture_output=True, text=True).stdout.split()
    mismatches = []
    for (name, p, text), c in zip(cases, got):
        try:
            py = str(p.to_bits(text))
        except SpecError:
            py = "error"
        if py != c:
            mismatches.append(f"{name}.{p.name}={text}: python {py}, C {c}")
    check(len(got) == len(cases) and not mismatches,
          f"C and Python knob parsing agree on {len(cases)} values" +
          (f" ({len(mismatches)} differ, e.g. {mismatches[:3]})" if mismatches else ""))

    print("PASS" if not failures else f"FAIL: {len(failures)} check(s)")
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
