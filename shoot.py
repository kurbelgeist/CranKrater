#!/usr/bin/env python3
"""Still captures of the poser build for screenshots and review.

    ./make_poser.sh && python3 shoot.py <outdir> [--seconds 60] [--every 1.0]

Launches the poser in its own simulator window (other sessions' simulators
are left alone), takes a window still every `every` seconds (stills carry no
mouse pointer, unlike screen recordings), crops the LCD and writes clean
1-bit 400x240 PNGs (sim panel colours mapped to black and white) plus a
contact sheet. Recipe: memory playdate-simulator-automation.
"""
import argparse
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "tools"))
import record_play as R  # noqa: E402
from PIL import Image  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("outdir")
    ap.add_argument("--seconds", type=float, default=60)
    ap.add_argument("--every", type=float, default=1.0)
    ap.add_argument("--pdx", default=os.path.join(HERE, "CranKraterPoser.pdx"))
    a = ap.parse_args()
    os.makedirs(a.outdir, exist_ok=True)
    pdx = os.path.abspath(a.pdx)
    tag = os.path.basename(pdx)
    for pid in subprocess.run(["pgrep", "-f", "Playdate Simulator"], capture_output=True, text=True).stdout.split():
        if tag in subprocess.run(["ps", "-o", "command=", "-p", pid], capture_output=True, text=True).stdout:
            subprocess.run(["kill", "-9", pid])
    time.sleep(1.5)
    before = set(R.windows())
    proc = subprocess.Popen([R.SIM, pdx], stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
    time.sleep(3)
    subprocess.run(["osascript", "-e", 'tell application "Playdate Simulator" to activate'], capture_output=True)
    wid = None
    for w, (title, size) in R.windows().items():
        if w not in before and title.startswith("Playdate Simulator") and size == "485x685":
            wid = w
    if wid is None:
        proc.kill()
        sys.exit("no new simulator window")
    box, shots, t0 = None, [], time.time()
    k = 0
    while time.time() - t0 < a.seconds:
        raw = os.path.join(a.outdir, "_raw.png")
        subprocess.run(["screencapture", "-o", "-x", f"-l{wid}", raw], capture_output=True)
        if box is None:
            box = R.lcd_box(raw)
            if box is None:
                continue
        x, y, w, h = box
        im = Image.open(raw).convert("L").crop((x, y, x + w, y + h)).resize((400, 240), Image.NEAREST)
        im = im.point(lambda v: 255 if v > 128 else 0).convert("1")
        k += 1
        path = os.path.join(a.outdir, f"{k:03d}.png")
        im.save(path)
        shots.append(path)
        time.sleep(max(0, a.every - 0.8))
    proc.kill()
    os.remove(os.path.join(a.outdir, "_raw.png"))
    cols = 4
    rows = (len(shots) + cols - 1) // cols
    sheet = Image.new("L", (cols * 200, rows * 120), 128)
    for i, p in enumerate(shots):
        sheet.paste(Image.open(p).convert("L").resize((200, 120)), ((i % cols) * 200, (i // cols) * 120))
    sheet.save(os.path.join(a.outdir, "sheet.png"))
    print(len(shots), "stills ->", a.outdir)


if __name__ == "__main__":
    main()
