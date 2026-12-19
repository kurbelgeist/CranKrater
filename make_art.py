#!/usr/bin/env python3
"""Baked art for CranKrater, in the "white moon" direction (art/dir-a.png,
picked 2026-12-19 over ink-silhouette and line-art): the ringed planet, the
far ridge and the near hills (both tile seamlessly for parallax), the road
tile (cut from the direction frame), the title logo, and the launcher card,
icon and launch image. Pure 1-bit; transparent where the sky shows through.
    python3 make_art.py
"""
import math
import os
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ART = os.path.join(HERE, "..", "art")
IMG = os.path.join(HERE, "source", "images")
LAUNCH = os.path.join(HERE, "source", "launcher")
FUTURA = "/System/Library/Fonts/Supplemental/Futura.ttc"
CLEAR, BLACK, WHITE = (0, 0, 0, 0), (0, 0, 0, 255), (255, 255, 255, 255)
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def dith(x, y, level):
    """Ordered dither: True (white) for a share `level` (0..1) of pixels."""
    return BAYER[y % 4][x % 4] < level * 16


def planet():
    W, H = 168, 96
    im = Image.new("RGBA", (W, H), CLEAR)
    px = im.load()
    cx, cy, r = 70, 50, 40
    tilt = -0.18
    def ring(x, y, a, b):
        dx, dy = x - cx, y - cy
        rx = dx * math.cos(tilt) + dy * math.sin(tilt)
        ry = -dx * math.sin(tilt) + dy * math.cos(tilt)
        return (rx / a) ** 2 + (ry / b) ** 2
    for y in range(H):
        for x in range(W):
            d = math.hypot(x - cx, y - cy)
            inside = d <= r
            # the ring: two bands, hatched; the far half hides behind the disc
            q1, q2 = ring(x, y, 80, 17), ring(x, y, 64, 12)
            q3, q4 = ring(x, y, 92, 21), ring(x, y, 84, 18.5)
            rx = (x - cx) * math.cos(tilt) + (y - cy) * math.sin(tilt)
            ry = -(x - cx) * math.sin(tilt) + (y - cy) * math.cos(tilt)
            behind = ry < 0 and inside
            onring = (q2 >= 1 and q1 <= 1) or (q4 >= 1 and q3 <= 1)
            if onring and not behind:
                if (q1 > 0.86 and q1 <= 1) or (q3 > 0.9 and q3 <= 1) or ((x + y) % 3 == 0):
                    px[x, y] = WHITE
                else:
                    px[x, y] = BLACK
                continue
            if inside:
                if d > r - 1.2:
                    px[x, y] = WHITE
                    continue
                # bands of the gas giant, lit from the upper left
                band = int((y - cy + r) / 9) % 4
                light = max(0.0, 1 - math.hypot(x - (cx - 16), y - (cy - 16)) / (r * 1.6))
                level = [0.55, 0.25, 0.4, 0.12][band] * (0.5 + light)
                if band == 1 and (x - y) % 4 == 0:
                    px[x, y] = WHITE
                else:
                    px[x, y] = WHITE if dith(x, y, level) else BLACK
    return im


def ridge():
    """Far mountains: a white outline with hatched shade, black below."""
    W, H = 480, 52
    im = Image.new("RGBA", (W, H), CLEAR)
    px = im.load()
    def top(x):
        t = x / W * 2 * math.pi
        v = (math.sin(t * 3 + 0.4) * 9 + math.sin(t * 7 + 1.1) * 6 + abs(math.sin(t * 11 + 0.3)) * -9
             + math.sin(t * 17) * 3)
        return int(26 + v)
    tops = [top(x) for x in range(W)]
    for x in range(W):
        t = tops[x]
        for y in range(t, H):
            px[x, y] = BLACK
        # the outline, joined to its neighbour so steep slopes stay connected
        n = tops[(x + 1) % W]
        for y in range(min(t, n), max(t, n) + 1):
            px[x, y] = WHITE
        # shade the slopes that fall to the right with a hatch near the crest
        if n > t:
            for y in range(t + 2, min(H, t + 16)):
                if (x + y) % 4 == 0 and y < t + 6 + (x % 7):
                    px[x, y] = WHITE
    return im


def hills():
    """Near hills: a dithered band with a soft wavy top, fading into black."""
    W, H = 400, 34
    im = Image.new("RGBA", (W, H), CLEAR)
    px = im.load()
    for x in range(W):
        t = x / W * 2 * math.pi
        top = int(10 + math.sin(t * 4 + 0.7) * 5 + math.sin(t * 9) * 2)
        for y in range(top, H):
            depth = (y - top) / (H - top)
            level = 0.3 * (1 - depth) ** 1.6
            px[x, y] = WHITE if (dith(x, y, level) or y == top) else BLACK
    return im


def ground():
    """The road tile, cut from the direction frame (art/dir-a.png at 1x)."""
    src = Image.open(os.path.join(ART, "dir-a.png")).convert("L")
    src = src.resize((400, 240), Image.NEAREST).point(lambda v: 255 if v > 127 else 0)
    tile = src.crop((0, 189, 160, 240))
    out = Image.new("L", (160, 52), 255)
    out.paste(tile, (0, 1))
    # the very top row is the road edge: keep it white
    return out.convert("1")


def logo():
    W, H = 400, 112
    im = Image.new("RGBA", (W, H), CLEAR)
    big = ImageFont.truetype(FUTURA, 52, index=4)
    mask = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(mask)
    tw = d.textlength("CranKrater", font=big)
    d.text(((W - tw) // 2, 6), "CranKrater", font=big, fill=255)
    m = mask.load()
    px = im.load()
    for y in range(H):
        for x in range(W):
            if m[x, y] > 127:
                px[x, y] = WHITE
            elif any(0 <= x + dx < W and 0 <= y + dy < H and m[x + dx, y + dy] > 127
                     for dx in (-2, -1, 0, 1, 2) for dy in (-2, -1, 0, 1, 2)):
                px[x, y] = BLACK
    return im


def scene(w, h, rover_x, planet_at=(14, 22)):
    """A still of the road for the card and launch image."""
    im = Image.new("RGBA", (w, h), BLACK)
    for i in range(1, 50):
        im.putpixel(((i * 97) % w, (i * 41 + i * i) % (h // 2)), WHITE)
    im.alpha_composite(planet(), planet_at)
    r = ridge()
    for x in range(0, w, r.size[0]):
        im.alpha_composite(r, (x, h - 100))
    hl = hills()
    for x in range(0, w, hl.size[0]):
        im.alpha_composite(hl, (x, h - 70))
    g = ground().convert("RGBA")
    for x in range(0, w, 160):
        im.alpha_composite(g, (x, h - 40))
    rover = Image.open(os.path.join(IMG, [f for f in os.listdir(IMG) if f.startswith("rover-table-")][0]))
    cw = rover.size[0] // 4
    im.alpha_composite(rover.crop((0, 0, cw, rover.size[1])), (rover_x, h - 40 - rover.size[1] + 1))
    return im


def flat(im):
    bg = Image.new("RGBA", im.size, BLACK)
    bg.alpha_composite(im)
    return bg.convert("L").point(lambda v: 255 if v > 127 else 0).convert("1")


def main():
    os.makedirs(IMG, exist_ok=True)
    os.makedirs(LAUNCH, exist_ok=True)
    planet().save(os.path.join(IMG, "planet.png"))
    ridge().save(os.path.join(IMG, "ridge.png"))
    hills().save(os.path.join(IMG, "hills.png"))
    ground().save(os.path.join(IMG, "ground.png"))
    logo().save(os.path.join(IMG, "logo.png"))
    card = scene(350, 155, 40, planet_at=(-24, 0))
    t = ImageDraw.Draw(card)
    t.text((160, 16), "CranKrater", font=ImageFont.truetype(FUTURA, 32, index=4), fill=WHITE)
    flat(card).save(os.path.join(LAUNCH, "card.png"))
    li = scene(400, 240, 70)
    li.alpha_composite(logo(), (0, 18))
    flat(li).save(os.path.join(LAUNCH, "launchImage.png"))
    # the icon: the rover's first frame at half size, white on black
    sheet = Image.open(os.path.join(IMG, [f for f in os.listdir(IMG) if f.startswith("rover-table-")][0])).convert("RGBA")
    cw = sheet.size[0] // 4
    fr = Image.new("L", (cw, sheet.size[1]), 0)
    fr.paste(sheet.crop((0, 0, cw, sheet.size[1])).convert("L"), (0, 0), sheet.crop((0, 0, cw, sheet.size[1])).split()[3])
    small = fr.resize((cw // 2, sheet.size[1] // 2), Image.BOX).point(lambda v: 255 if v > 70 else 0)
    ic = Image.new("L", (32, 32), 0)
    ic.paste(small, ((32 - small.size[0]) // 2, 32 - small.size[1] - 2))
    ic.convert("1").save(os.path.join(LAUNCH, "icon.png"))
    print("art ->", IMG)


if __name__ == "__main__":
    main()
