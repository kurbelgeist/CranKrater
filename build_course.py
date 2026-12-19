#!/usr/bin/env python3
"""course/legs.txt -> source/course.lua (NEVER EDIT the output). Rejects, exit 1:
  - a crater wider than the rover can clear at top speed with the pilot's margin
  - two jump hazards (crater, mine, boulder, roller) closer than the flight at
    the speed they ask for (a roller adds its own speed)
  - anything within 200 px after a beacon or 320 px after the start (respawn points)
  - a leg that is not exactly four beacons, the last at its end
  - a leg easier than the one before (hazards per 1000 px, widest crater,
    moth count, bomb interval, roll speed: none may relax)
  - an unknown token
    python3 build_course.py
"""
import os
import re
import sys

import physics

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "source", "course.lua")
P = physics.read()
SIZE = {"r": ("rock", 16, 14, 1), "R": ("boulder", 28, 24, 3), "m": ("mine", 12, 6, 1), "o": ("roller", 20, 20, 1)}


def need(k, w):
    if k != "crater":
        return P["CRUISE"]
    return max(P["CRUISE"], min(P["VMAX"], (w - 2 * P["EDGE"] + 12) / P["AIR"] * 1.12 + 10))


def max_crater():
    return int((P["VMAX"] * P["AIR"] / 1.12) - 12 + 2 * P["EDGE"] - 1)


class Bad(Exception):
    pass


def parse(text):
    legs = []
    cur = None
    for ln, line in enumerate(text.splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        m = re.match(r"^leg (\d+) drop=([\d.]+) roll=([\d.]+)$", line)
        if m:
            cur = {"n": int(m.group(1)), "drop": float(m.group(2)), "roll": float(m.group(3)), "toks": []}
            legs.append(cur)
            continue
        if cur is None:
            raise Bad("line %d: tokens before a leg header" % ln)
        cur["toks"] += line.split()
    return legs


def lay(leg):
    x, items, beacons = 0, [], []
    for t in leg["toks"]:
        if re.fullmatch(r"_\d+", t):
            x += int(t[1:]) * 8
        elif re.fullmatch(r"c\d+", t):
            w = int(t[1:])
            items.append({"k": "crater", "x": x, "w": w, "h": 0, "hp": 0}); x += w
        elif t in SIZE:
            k, w, h, hp = SIZE[t]
            items.append({"k": k, "x": x, "w": w, "h": h, "hp": hp}); x += w
        elif re.fullmatch(r"[MD]\d", t):
            items.append({"k": "moth" if t[0] == "M" else "diver", "x": x, "n": int(t[1])})
        elif t == "|":
            beacons.append(x)
        else:
            raise Bad("leg %d: unknown token %r" % (leg["n"], t))
    return x, items, beacons


def check(legs):
    errs = []
    prev = None
    for i, leg in enumerate(legs, 1):
        if leg["n"] != i:
            errs.append("leg %d: numbered %d" % (i, leg["n"]))
        length, items, beacons = lay(leg)
        leg["len"], leg["items"], leg["beacons"] = length, items, beacons
        if len(beacons) != 4 or beacons[-1] != length:
            errs.append("leg %d: needs exactly 4 beacons, the last at the end" % i)
        ground = [it for it in items if it["k"] not in ("moth", "diver")]
        for it in ground:
            if it["k"] == "crater" and it["w"] > max_crater():
                errs.append("leg %d: crater %d px at x=%d is wider than %d (top speed)" % (i, it["w"], it["x"], max_crater()))
            if it["x"] < 320:
                errs.append("leg %d: %s at x=%d inside the start's quiet road" % (i, it["k"], it["x"]))
            for b in beacons[:-1]:
                if b <= it["x"] < b + 200 or b - it.get("w", 0) < it["x"] < b:
                    errs.append("leg %d: %s at x=%d too close to the beacon at %d" % (i, it["k"], it["x"], b))
        jumps = [it for it in ground if it["k"] in ("crater", "mine", "roller", "boulder")]
        for a, b in zip(jumps, jumps[1:]):
            # a roller comes toward the rover: it closes the gap at its own speed too
            v = max(need(a["k"], a["w"]), need(b["k"], b["w"]))
            room = v * P["AIR"] + 28
            if b["k"] == "roller":
                # it rolls from WAKE px out: it covers this much before the rover meets it
                r = P["ROLL"] * leg["roll"] * 1.6
                room = (v + r) * P["AIR"] + 28 + r * P["WAKE"] / (v + r)
            ca, cb = a["x"] + a["w"] / 2, b["x"] + b["w"] / 2
            if cb - ca < room:
                errs.append("leg %d: %s at %d and %s at %d too close for two jumps at %d px/s" % (i, a["k"], a["x"], b["k"], b["x"], v))
        dens = len(ground) * 1000 / max(1, length)
        widest = max([it["w"] for it in ground if it["k"] == "crater"] or [0])
        moths = sum(it["n"] for it in items if it["k"] in ("moth", "diver"))
        stats = {"dens": dens, "widest": widest, "moths": moths, "drop": leg["drop"], "roll": leg["roll"]}
        if prev:
            for k in ("dens", "widest", "moths", "roll"):
                if stats[k] < prev[k] - 1e-9:
                    errs.append("leg %d: %s relaxes (%.2f < %.2f)" % (i, k, stats[k], prev[k]))
            if stats["drop"] > prev["drop"] + 1e-9:
                errs.append("leg %d: bombs fall slower (drop %.2f > %.2f)" % (i, stats["drop"], prev["drop"]))
        leg["stats"] = stats
        prev = stats
    return errs


def emit(legs):
    out = ["-- Generated by build_course.py from course/legs.txt. NEVER EDIT.", "Course = { legs = {"]
    for leg in legs:
        par = int(leg["len"] / P["CRUISE"] * 1.05) + 1
        out.append("\t{ len = %d, par = %d, drop = %.2f, roll = %.2f, beacons = { %s }, items = {"
                   % (leg["len"], par, leg["drop"], leg["roll"], ", ".join(map(str, leg["beacons"]))))
        for it in leg["items"]:
            if it["k"] in ("moth", "diver"):
                out.append('\t\t{ k = "%s", x = %d, n = %d },' % (it["k"], it["x"], it["n"]))
            else:
                out.append('\t\t{ k = "%s", x = %d, w = %d, h = %d, hp = %d },' % (it["k"], it["x"], it["w"], it["h"], it["hp"]))
        out.append("\t} },")
    out.append("} }")
    return "\n".join(out) + "\n"


def build(text):
    legs = parse(text)
    if not legs:
        raise Bad("no legs")
    errs = check(legs)
    if errs:
        raise Bad("\n".join(errs))
    return legs


def main():
    try:
        legs = build(open(os.path.join(HERE, "course", "legs.txt")).read())
    except Bad as e:
        print("REJECTED:\n" + str(e))
        sys.exit(1)
    open(OUT, "w").write(emit(legs))
    for leg in legs:
        s = leg["stats"]
        print("leg %d: %5d px, %4.1f hazards/1000 px, widest crater %3d, %d moths" % (leg["n"], leg["len"], s["dens"], s["widest"], s["moths"]))
    print("wrote", os.path.relpath(OUT, HERE))


if __name__ == "__main__":
    main()
