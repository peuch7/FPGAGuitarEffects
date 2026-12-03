"""Effect specs: the one file that says what an effect is (effects/<name>/effect.json).

    "name", "description", "owner", "status"
    "sources"                       RTL files, relative to the spec
    "top": "delay_top"              EITHER a contract wrapper among the sources...
    "module": "highpass"            ...OR the core module; fx.py generates highpass_top
    "ports":  {"sample_in": "x",    core port names that differ from the contract's
               "rst_n": null}       null: the core has no such port (rst_n only)
    "params": [...]                 the knobs; params[i].port is the core port
                                    carrying that knob (default: its name)

Knob values follow one set of rules, so `0.5` means the same thing in a spec, a
preset and on the CLI (sw/fx_cli/knob.c implements the same grammar in C):

    0.5  50%  1e-3   natural units: (value - offset) / factor, then x 65535 for a
                     q16 knob, rounded half to even
    32768  0x8000    a plain decimal or hex integer is the raw 16-bit value

Anything else (underscores, 0b/0o prefixes, hex floats, inf/nan) is refused,
here and in C, so the two can never disagree about what a value means.
"""

from __future__ import annotations

import json
import math
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Union

from .textio import read_text

PARAM_WIDTH = 16
PARAM_MAX = (1 << PARAM_WIDTH) - 1
N_PARAMS = 8
SCALES = ("raw", "q16")

# The contract every <name>_top presents (router/rtl/effect_contract.svh).
CONTRACT_PORTS = ("clk", "rst_n", "sample_in", "sample_in_valid", "params",
                  "sample_out", "sample_out_valid")
# Contract ports a core module may rename; only rst_n may be absent.
CORE_PORTS = ("clk", "rst_n", "sample_in", "sample_in_valid", "sample_out", "sample_out_valid")
# Headers the router provides to every effect; never copied with an effect.
PROVIDED_HEADERS = ("effect_contract.svh", "router_patch.svh", "fx_mix.svh")

NAME_RE = re.compile(r"^[a-z][a-z0-9_]*$")
HEADER_EXTS = (".svh", ".vh")
RTL_EXTS = (".sv", ".v")

# The value grammar. [0-9] rather than \d, which also matches non-ASCII digits.
_DEC_RE = re.compile(r"[+-]?[0-9]+\Z")
_HEX_RE = re.compile(r"0[xX][0-9a-fA-F]+\Z")
_FLOAT_RE = re.compile(r"[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?\Z")

_NUMBER = (int, float)
_PARAM_TYPES = {
    "name": (str,), "index": (int,), "default": (int, float, str), "scale": (str,),
    "min": (int, type(None)), "max": (int, type(None)), "unit": (str,), "doc": (str,),
    "factor": _NUMBER, "offset": _NUMBER, "port": (str, type(None)), "step": _NUMBER,
}

# Every key a spec may have; anything else is a typo and is refused.
_KNOWN = {"name", "description", "owner", "status", "top", "module", "ports", "sources", "params"}

Value = Union[int, float, str]


class SpecError(Exception):
    pass


@dataclass
class Param:
    name: str
    index: int
    default: Value = 0
    scale: str = "raw"
    min: Optional[int] = None
    max: Optional[int] = None
    unit: str = ""
    doc: str = ""
    factor: float = 1.0
    offset: float = 0.0
    port: Optional[str] = None
    step: float = 0.0     # natural units per panel detent (0: about 1% of the range)

    @classmethod
    def from_json(cls, raw: dict, where: str) -> "Param":
        if not isinstance(raw, dict):
            raise SpecError(f"{where}: each param must be an object, got {raw!r}")
        unknown = set(raw) - set(_PARAM_TYPES)
        if unknown:
            raise SpecError(f"{where}: param {raw.get('name')!r} has unknown keys {sorted(unknown)}")
        if "name" not in raw or "index" not in raw:
            raise SpecError(f"{where}: every param needs a name and an index")
        for key, value in raw.items():
            types = _PARAM_TYPES[key]
            if isinstance(value, bool) or not isinstance(value, types):
                want = " or ".join("null" if t is type(None) else t.__name__ for t in types)
                raise SpecError(f"{where}: param {raw.get('name')!r}: {key} must be {want}, got {value!r}")
            if isinstance(value, float) and not math.isfinite(value):
                raise SpecError(f"{where}: param {raw.get('name')!r}: {key} must be finite")
        return cls(**raw)

    def to_json(self) -> dict:
        out = {"name": self.name, "index": self.index, "default": self.default, "scale": self.scale}
        for key in ("min", "max"):
            if getattr(self, key) is not None:
                out[key] = getattr(self, key)
        if self.unit:
            out["unit"] = self.unit
        if self.factor != 1.0:
            out["factor"] = self.factor
        if self.offset != 0.0:
            out["offset"] = self.offset
        if self.port and self.port != self.name:
            out["port"] = self.port
        if self.step:
            out["step"] = self.step
        if self.doc:
            out["doc"] = self.doc
        return out

    @property
    def core_port(self) -> str:
        return self.port or self.name

    @property
    def lo(self) -> int:
        return 0 if self.min is None else int(self.min)

    @property
    def hi(self) -> int:
        # A spec may say 65536; the slot is 16 bits, so that is 65535.
        return PARAM_MAX if self.max is None else min(int(self.max), PARAM_MAX)

    def to_bits(self, value: Value) -> int:
        """A user value -> the 16-bit field (see the module docstring)."""
        raw = self._normalise(value)
        if raw < self.lo or raw > self.hi:
            raise SpecError(f"{self.name}={value} resolves to {raw}, outside [{self.lo}, {self.hi}]")
        return raw

    def _normalise(self, value: Value) -> int:
        if isinstance(value, bool) or not isinstance(value, (int, float, str)):
            raise SpecError(f"{self.name}: {value!r} is not a number")
        if isinstance(value, float):
            return self._scaled(value, value)
        if isinstance(value, int):
            return value
        text = value.strip()
        percent = text.endswith("%")
        body = text[:-1] if percent else text
        # Natural units: a %, a decimal point or an exponent. Otherwise raw.
        if percent or "." in body or "e" in body.lower():
            if not _FLOAT_RE.match(body):
                raise SpecError(f"{self.name}: cannot read {value!r} as a number")
            return self._scaled(float(body) / (100.0 if percent else 1.0), value)
        if _HEX_RE.match(body):
            return int(body, 16)
        if _DEC_RE.match(body):
            return int(body)
        raise SpecError(f"{self.name}: cannot read {value!r} as a number")

    def _scaled(self, value: float, original: Value) -> int:
        v = (value - self.offset) / self.factor
        if self.scale == "q16":
            v *= PARAM_MAX
        if not math.isfinite(v):
            raise SpecError(f"{self.name}: {original!r} is out of range")
        return int(round(v))     # half to even, as rint() in knob.c

    def natural(self, bits: int) -> float:
        value = bits / PARAM_MAX if self.scale == "q16" else bits
        return value * self.factor + self.offset

    @property
    def percent(self) -> bool:
        """A q16 knob with unit "%" reads 0..100 %; its values are still 0..1 (or "50%")."""
        return self.scale == "q16" and self.unit == "%"

    def describe(self) -> str:
        lo, hi = self.natural(self.lo), self.natural(self.hi)
        if self.percent:
            kind, unit = f"{lo * 100:g}..{hi * 100:g}%", ""
        else:
            kind, unit = f"{lo:g}..{hi:g}", f" {self.unit}" if self.unit else ""
        return f"{self.name} [{kind}{unit}] default {self.default}"


@dataclass
class Spec:
    name: str
    sources: List[str]
    params: List[Param] = field(default_factory=list)
    top: Optional[str] = None
    module: Optional[str] = None
    ports: Dict[str, Optional[str]] = field(default_factory=dict)
    description: str = ""
    owner: str = ""
    status: str = ""                 # a known issue, shown by the CLI's `fx` and in the README
    path: Optional[Path] = None      # the spec file
    root: Optional[Path] = None      # what `sources` are relative to

    # -- loading -----------------------------------------------------------

    @classmethod
    def load(cls, path: Path, root: Optional[Path] = None) -> "Spec":
        path = Path(path)
        try:
            raw = json.loads(read_text(path))
        except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise SpecError(f"{path}: {exc}") from None
        return cls.from_json(raw, path, root or path.parent)

    @classmethod
    def from_json(cls, raw: dict, path: Path, root: Path) -> "Spec":
        where = str(path)
        if not isinstance(raw, dict):
            raise SpecError(f"{where}: a spec is a JSON object")
        for key in ("name", "sources"):
            if key not in raw:
                raise SpecError(f"{where}: missing required key {key!r}")
        unknown = sorted(set(raw) - _KNOWN)
        if unknown:
            raise SpecError(f"{where}: unknown keys {unknown}; a spec may have {sorted(_KNOWN)}")
        for key in ("name", "description", "owner", "status", "top", "module"):
            if key in raw and not isinstance(raw[key], (str, type(None))):
                raise SpecError(f"{where}: {key} must be a string")
        if not isinstance(raw["sources"], list) or not all(isinstance(s, str) for s in raw["sources"]):
            raise SpecError(f"{where}: sources must be a list of file names")
        if not isinstance(raw.get("params", []), list):
            raise SpecError(f"{where}: params must be a list")
        ports = raw.get("ports", {})
        if not isinstance(ports, dict) or not all(isinstance(v, (str, type(None))) for v in ports.values()):
            raise SpecError(f"{where}: ports must map contract port names to strings (or null)")
        if not raw.get("top") and not raw.get("module"):
            raise SpecError(f"{where}: give either \"top\" (a contract wrapper among the sources) "
                            f"or \"module\" (the core module, so fx.py generates the wrapper)")
        return cls(
            name=raw["name"],
            sources=list(raw["sources"]),
            params=[Param.from_json(p, where) for p in raw.get("params", [])],
            top=raw.get("top") or None,
            module=raw.get("module") or None,
            ports=dict(raw.get("ports", {})),
            description=raw.get("description") or "",
            owner=raw.get("owner") or "",
            status=raw.get("status") or "",
            path=Path(path),
            root=Path(root),
        )

    def to_json(self) -> dict:
        out = {"name": self.name, "description": self.description}
        if self.owner:
            out["owner"] = self.owner
        if self.module:
            out["module"] = self.module
        else:
            out["top"] = self.top
        if self.ports:
            out["ports"] = self.ports
        out["sources"] = self.sources
        out["params"] = [p.to_json() for p in sorted(self.params, key=lambda p: p.index)]
        if self.status:
            out["status"] = self.status
        return out

    # -- derived -----------------------------------------------------------

    @property
    def top_module(self) -> str:
        """The contract wrapper the effect bank instantiates."""
        return f"{self.name}_top" if self.generates_wrapper else self.top

    @property
    def generates_wrapper(self) -> bool:
        return self.module is not None

    def source_paths(self) -> List[Path]:
        return [(self.root / s).resolve() for s in self.sources]

    def rtl_paths(self) -> List[Path]:
        return [p for p in self.source_paths() if p.suffix not in HEADER_EXTS]

    def header_paths(self) -> List[Path]:
        return [p for p in self.source_paths() if p.suffix in HEADER_EXTS]

    def core_port(self, contract_name: str) -> Optional[str]:
        return self.ports.get(contract_name, contract_name)

    def by_name(self, name: str) -> Param:
        for p in self.params:
            if p.name == name:
                return p
        known = ", ".join(p.name for p in self.params) or "(none)"
        raise SpecError(f"{self.name} has no knob {name!r}; known: {known}")

    def resolve(self, overrides: Optional[Dict[str, Value]] = None) -> List[int]:
        """The 8-slot knob bus: defaults, then overrides."""
        overrides = overrides or {}
        for key in overrides:
            self.by_name(key)
        bus = [0] * N_PARAMS
        for p in self.params:
            bus[p.index] = p.to_bits(overrides.get(p.name, p.default))
        return bus

    # -- checks ------------------------------------------------------------

    def validate(self) -> List[str]:
        """Raise SpecError on anything that would break the build; return warnings."""
        where = str(self.path)
        warnings = []
        if not NAME_RE.match(self.name) or self.name == "end":
            raise SpecError(f"{where}: name {self.name!r} must be a lower-case identifier "
                            f"(it becomes FX_{self.name.upper()}), and not 'end'")
        if self.top and self.module:
            raise SpecError(f"{where}: give \"top\" or \"module\", not both")
        if len(self.params) > N_PARAMS:
            raise SpecError(f"{where}: {len(self.params)} params, the bus has {N_PARAMS} slots")

        seen_index: Dict[int, str] = {}
        seen_name = set()
        for p in self.params:
            if not NAME_RE.match(p.name):
                raise SpecError(f"{where}: param name {p.name!r} must be a lower-case identifier")
            if p.name in seen_name:
                raise SpecError(f"{where}: param {p.name} appears twice")
            seen_name.add(p.name)
            if not 0 <= p.index < N_PARAMS:
                raise SpecError(f"{where}: param {p.name} index {p.index} outside 0..{N_PARAMS - 1}")
            if p.index in seen_index:
                raise SpecError(f"{where}: params {seen_index[p.index]} and {p.name} share index {p.index}")
            seen_index[p.index] = p.name
            if p.scale not in SCALES:
                raise SpecError(f"{where}: param {p.name} scale {p.scale!r} is not one of {SCALES}")
            if p.factor == 0:
                raise SpecError(f"{where}: param {p.name} has factor 0")
            if p.step < 0:
                raise SpecError(f"{where}: param {p.name} has a negative step")
            if p.max is not None and int(p.max) > PARAM_MAX:
                warnings.append(f"{self.name}.{p.name}: max {p.max} does not fit 16 bits; using {PARAM_MAX}")
            if p.lo > p.hi:
                raise SpecError(f"{where}: param {p.name} has min {p.lo} > max {p.hi}")
            try:
                p.to_bits(p.default)
            except SpecError as exc:
                raise SpecError(f"{where}: default of {exc}") from None

        for key, value in self.ports.items():
            if key not in CORE_PORTS:
                raise SpecError(f"{where}: ports.{key} is not a contract port; expected one of {CORE_PORTS}")
            if value is None and key != "rst_n":
                raise SpecError(f"{where}: ports.{key} cannot be null; only rst_n is optional")
        if self.ports and not self.generates_wrapper:
            raise SpecError(f"{where}: \"ports\" only applies with \"module\" (a generated wrapper)")

        odd = [s for s in self.sources if Path(s).suffix not in RTL_EXTS + HEADER_EXTS]
        if odd:
            raise SpecError(f"{where}: sources must be {', '.join(RTL_EXTS + HEADER_EXTS)} files; got {odd}")
        missing = [s for s, p in zip(self.sources, self.source_paths()) if not p.is_file()]
        if missing:
            raise SpecError(f"{where}: source files not found (relative to {self.root}): {missing}")
        if not self.rtl_paths():
            raise SpecError(f"{where}: no .sv/.v sources")
        return warnings
