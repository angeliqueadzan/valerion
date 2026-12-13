#!/usr/bin/env python3
r"""Convert MobiAct trial CSVs into the FallGuard replay schema.

Output schema (see lib/fall_detection/fall_trace.dart):
    timestamp_ms,ax,ay,az,gx,gy,gz,label
one file per trial, whole file labelled `fall` or `nonfall`, so the existing
`dart run tools/fall_replay.dart --ablation --per-file` evaluates each trial as
one episode and the frozen detector code is untouched.

ASSUMPTIONS (Not verified against real MobiAct files; this tool was written
before the dataset was available -- run `--inspect` on a real file first):
  A1. Each trial is one CSV with a header containing the columns
      timestamp, acc_x, acc_y, acc_z, gyro_x, gyro_y, gyro_z (extra columns
      such as rel_time, azimuth, pitch, roll, label are ignored). Column names
      are matched case-insensitively; override with --map if they differ.
  A2. `timestamp` is in nanoseconds (converted to ms by integer division).
      Override with --time-unit {ns,us,ms}.
  A3. acc is in m/s^2 (gravity included) and gyro in rad/s, i.e. no unit
      conversion is needed. Verified only by the plausibility check below
      (median |a| should be ~9.8 for resting data); the tool warns otherwise.
  A4. The trial's class is the first `_`-separated token of the file name
      (e.g. FOL_1_1_annotated.csv -> FOL). Fall classes: FOL FKL BSC SDL.
      Everything else is a non-fall ADL. Override with --fall-codes.

Selection rule (fixed BEFORE looking at results, to avoid post-hoc tuning):
  A fall trial is `eligible` only if the recording continues at least
  STILLNESS_MS + SETTLE_MS (10.8 s) after its peak acceleration, because the
  detector cannot confirm a fall without that tail. Ineligible falls are NOT
  silently dropped: they stay in manifest.csv with eligible=0 and are listed in
  all_list.txt; eligible_list.txt omits them. Report both numbers.

Usage:
  python mobiact_to_trace.py --inspect  <one_mobiact_file.csv>
  python mobiact_to_trace.py <mobiact_dir_or_files...> --out <out_dir>
Then (PowerShell, from code/valerion_app):
  dart run tools/fall_replay.dart --ablation --per-file `
      (Get-Content <out_dir>\eligible_list.txt)
Standard library only. Deterministic: same input -> byte-identical output.
"""
from __future__ import annotations

import argparse
import csv
import math
import statistics
import sys
from pathlib import Path

STILLNESS_MS = 10_000  # fall_trace.dart stillnessWindowMs
SETTLE_MS = 800  # fall_trace.dart postImpactSettleGraceMs
DEFAULT_FALL_CODES = ("FOL", "FKL", "BSC", "SDL")
G = 9.80665
UNIT_DIV = {"ns": 1_000_000, "us": 1_000, "ms": 1}

# canonical name -> accepted header spellings (lower-case)
DEFAULT_MAP = {
    "t": ("timestamp", "time", "ts"),
    "ax": ("acc_x", "ax", "accx", "x"),
    "ay": ("acc_y", "ay", "accy", "y"),
    "az": ("acc_z", "az", "accz", "z"),
    "gx": ("gyro_x", "gx", "gyrox"),
    "gy": ("gyro_y", "gy", "gyroy"),
    "gz": ("gyro_z", "gz", "gyroz"),
}


class ConvertError(Exception):
    pass


def resolve_columns(header: list[str], overrides: dict[str, str]) -> dict[str, int]:
    low = [h.strip().lower() for h in header]
    cols: dict[str, int] = {}
    for key, names in DEFAULT_MAP.items():
        want = (overrides[key].lower(),) if key in overrides else names
        for n in want:
            if n in low:
                cols[key] = low.index(n)
                break
        else:
            raise ConvertError(f"column for {key!r} not found (tried {want}); header={header}")
    return cols


def parse_float(s: str) -> float | None:
    s = s.strip()
    if not s:
        return None
    try:
        v = float(s)
    except ValueError:
        return None
    return v if math.isfinite(v) else None


def read_trial(path: Path, overrides: dict[str, str], unit: str):
    """Return rows [(t_ms, ax, ay, az, gx|None, gy|None, gz|None)] sorted, de-duplicated."""
    with path.open(newline="", encoding="utf-8-sig") as f:
        reader = csv.reader(f)
        try:
            header = next(reader)
        except StopIteration:
            raise ConvertError("empty file")
        cols = resolve_columns(header, overrides)
        div = UNIT_DIV[unit]
        rows = []
        for rec in reader:
            if len(rec) <= max(cols.values()):
                continue
            t_raw = parse_float(rec[cols["t"]])
            a = [parse_float(rec[cols[k]]) for k in ("ax", "ay", "az")]
            if t_raw is None or any(v is None for v in a):
                continue
            g = [parse_float(rec[cols[k]]) for k in ("gx", "gy", "gz")]
            if any(v is None for v in g):
                g = [None, None, None]
            rows.append((int(t_raw) // div, *a, *g))
    rows.sort(key=lambda r: r[0])
    out, last_t = [], None
    for r in rows:
        if r[0] == last_t:  # duplicate timestamp: keep first, deterministic
            continue
        out.append(r)
        last_t = r[0]
    if len(out) < 2:
        raise ConvertError("fewer than 2 valid rows")
    return out


def trial_stats(rows):
    mags = [math.sqrt(r[1] ** 2 + r[2] ** 2 + r[3] ** 2) / G for r in rows]
    peak_i = max(range(len(mags)), key=mags.__getitem__)
    dts = [b[0] - a[0] for a, b in zip(rows, rows[1:])]
    t0, t1 = rows[0][0], rows[-1][0]
    return {
        "n_rows": len(rows),
        "duration_s": (t1 - t0) / 1000.0,
        "median_dt_ms": statistics.median(dts),
        "median_mag_g": statistics.median(mags),
        "peak_g": mags[peak_i],
        "tail_after_peak_s": (t1 - rows[peak_i][0]) / 1000.0,
        "gyro_rows": sum(1 for r in rows if r[4] is not None),
    }


def class_code(path: Path) -> str:
    return path.stem.split("_")[0].upper()


def fmt(v: float | None) -> str:
    return "" if v is None else repr(float(v))


def write_trace(path: Path, rows, label: str) -> None:
    with path.open("w", newline="", encoding="utf-8") as f:
        f.write("timestamp_ms,ax,ay,az,gx,gy,gz,label\n")
        for r in rows:
            f.write(",".join([str(r[0]), *(fmt(v) for v in r[1:])]) + f",{label}\n")


def collect(inputs: list[str]) -> list[Path]:
    files: list[Path] = []
    for p in map(Path, inputs):
        if p.is_dir():
            files += sorted(p.rglob("*.csv"))
        elif p.is_file():
            files.append(p)
        else:
            raise ConvertError(f"not found: {p}")
    return sorted(set(files))


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="MobiAct CSV files or directories (searched recursively)")
    ap.add_argument("--out", help="output directory (required unless --inspect)")
    ap.add_argument("--inspect", action="store_true", help="print header + stats of the given file(s) and exit")
    ap.add_argument("--time-unit", choices=sorted(UNIT_DIV), default="ns")
    ap.add_argument("--fall-codes", default=",".join(DEFAULT_FALL_CODES))
    ap.add_argument("--map", action="append", default=[], metavar="KEY=COLUMN",
                    help="override a column, KEY in t,ax,ay,az,gx,gy,gz (repeatable)")
    args = ap.parse_args(argv)

    overrides = {}
    for m in args.map:
        k, _, v = m.partition("=")
        if k not in DEFAULT_MAP or not v:
            ap.error(f"bad --map {m!r}")
        overrides[k] = v
    fall_codes = {c.strip().upper() for c in args.fall_codes.split(",") if c.strip()}

    try:
        files = collect(args.inputs)
    except ConvertError as e:
        print(e, file=sys.stderr)
        return 2
    if not files:
        print("no CSV files found", file=sys.stderr)
        return 2

    if args.inspect:
        for p in files:
            with p.open(newline="", encoding="utf-8-sig") as f:
                print(f"{p}\n  header: {next(csv.reader(f), None)}")
            try:
                st = trial_stats(read_trial(p, overrides, args.time_unit))
            except ConvertError as e:
                print(f"  ERROR: {e}")
                continue
            print("  " + ", ".join(f"{k}={v:.3f}" if isinstance(v, float) else f"{k}={v}" for k, v in st.items()))
            if not 9.0 <= st["median_mag_g"] * G <= 10.6:
                print("  WARNING: median |a| is not ~9.8 m/s^2 -- check acc unit (assumption A3)")
            print(f"  class={class_code(p)} -> {'fall' if class_code(p) in fall_codes else 'nonfall'}")
        return 0

    if not args.out:
        ap.error("--out is required")
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    manifest = []
    warnings = 0
    for p in files:
        code = class_code(p)
        label = "fall" if code in fall_codes else "nonfall"
        try:
            rows = read_trial(p, overrides, args.time_unit)
        except ConvertError as e:
            print(f"SKIP {p.name}: {e}", file=sys.stderr)
            manifest.append({"file": p.name, "class": code, "label": label, "status": f"error:{e}"})
            continue
        st = trial_stats(rows)
        if not 9.0 <= st["median_mag_g"] * G <= 10.6 and code in ("STD", "SIT", "LYI", "SCH"):
            print(f"WARN {p.name}: resting median |a| = {st['median_mag_g'] * G:.2f} m/s^2 (unit assumption A3?)", file=sys.stderr)
            warnings += 1
        need_s = (STILLNESS_MS + SETTLE_MS) / 1000.0
        eligible = 1 if (label == "nonfall" or st["tail_after_peak_s"] >= need_s) else 0
        dst = out / f"{p.stem}.csv"
        write_trace(dst, rows, label)
        manifest.append({"file": dst.name, "class": code, "label": label, "status": "ok",
                         "eligible": eligible, **{k: round(v, 3) if isinstance(v, float) else v for k, v in st.items()}})

    ok = [m for m in manifest if m["status"] == "ok"]
    fields = ["file", "class", "label", "status", "eligible", "n_rows", "duration_s", "median_dt_ms",
              "median_mag_g", "peak_g", "tail_after_peak_s", "gyro_rows"]
    with (out / "manifest.csv").open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        w.writerows(manifest)
    (out / "all_list.txt").write_text("\n".join(str((out / m["file"]).resolve()) for m in ok) + "\n", encoding="utf-8")
    (out / "eligible_list.txt").write_text(
        "\n".join(str((out / m["file"]).resolve()) for m in ok if m["eligible"]) + "\n", encoding="utf-8")

    falls = [m for m in ok if m["label"] == "fall"]
    print(f"converted {len(ok)}/{len(manifest)} trials -> {out}")
    print(f"  falls: {len(falls)} total, {sum(m['eligible'] for m in falls)} eligible "
          f"(tail >= {(STILLNESS_MS + SETTLE_MS) / 1000:.1f} s after peak)")
    print(f"  non-falls: {len(ok) - len(falls)}; unit warnings: {warnings}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
