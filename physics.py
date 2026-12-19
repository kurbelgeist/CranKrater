"""Physics dials read from source/rover.lua, so the compiler and the game
can never disagree (test_build_course.py checks the regexes still match)."""
import os
import re

SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "source", "rover.lua")


def read():
    s = open(SRC, encoding="utf-8").read()
    def num(name):
        m = re.search(r"Rover\.%s\s*=\s*([\d.]+)" % name, s)
        return float(m.group(1)) if m else None
    vmin, cruise, vmax = map(float, re.search(r"Rover\.VMIN, Rover\.CRUISE, Rover\.VMAX = (\d+), (\d+), (\d+)", s).groups())
    jumpv, grav = map(float, re.search(r"Rover\.JUMPV, Rover\.GRAV = (\d+), (\d+)", s).groups())
    return {
        "VMIN": vmin, "CRUISE": cruise, "VMAX": vmax, "AIR": 2 * jumpv / grav,
        "EDGE": num("EDGE"), "HALF": num("HALF"), "ROLL": num("ROLL"), "WAKE": num("WAKE"),
    }
