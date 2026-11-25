#!/usr/bin/env python3
"""Write App/AppIcon.icon (Icon Composer format): a glass disk whose freed slice breaks off as dust,
over the window's backdrop (dot grid and light pools). Run it again after changing the geometry:
the dots under the disk are drawn magnified from it, as the app's glass bubbles bend the dot grid.

Icon Composer's SVG renderer ignores an inherited fill-opacity and evenodd clips, so every dot
carries its own colour and opacity, and the dots under the disk are picked here instead of clipped.
"""
import json, math, os, shutil, sys

# Optional: another output folder and disk radius, to compare sizes before changing R below.
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "App", "AppIcon.icon")
SVG = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">{}</svg>\n'

# The disk is centred on the canvas; the freed slice (A0° to A1°) is pulled out along its bisector.
CX, CY, A0, A1 = 512, 512, 10, 80
R = float(sys.argv[2]) if len(sys.argv) > 2 else 300
HUB, PULL = R * 0.243, R * 0.125
LENS = 1.28        # magnification of the dots seen through the disk
DOT_ALPHA = 0.16   # the grid stays faint


def polar(cx, cy, r, deg):
    return cx + r * math.cos(math.radians(deg)), cy - r * math.sin(math.radians(deg))


def ring_sector(cx, cy, a0, a1, large):
    """Ring sector between HUB and R, its outer arc drawn clockwise on screen from angle a0 to a1."""
    (ox0, oy0), (ox1, oy1) = polar(cx, cy, R, a0), polar(cx, cy, R, a1)
    (ix0, iy0), (ix1, iy1) = polar(cx, cy, HUB, a0), polar(cx, cy, HUB, a1)
    return ("M %.1f %.1f A %.1f %.1f 0 %d 1 %.1f %.1f L %.1f %.1f A %.1f %.1f 0 %d 0 %.1f %.1f Z"
            % (ox0, oy0, R, R, large, ox1, oy1, ix1, iy1, HUB, HUB, large, ix0, iy0))


SX, SY = polar(CX, CY, PULL, (A0 + A1) / 2)
PLATTER = ring_sector(CX, CY, A0, A1, 1)
SLICE = ring_sector(SX, SY, A1, A0, 0)
# (angle, distance beyond the rim from the slice's centre, radius)
DUST = [(*polar(SX, SY, R + d, a), r) for a, d, r in
        [(30, 52, 20), (55, 56, 22), (42, 103, 15), (65, 113, 12), (20, 103, 11), (48, 155, 9)]]


def on_platter(x, y):
    d = math.hypot(x - CX, y - CY)
    return HUB <= d <= R and not A0 <= math.degrees(math.atan2(CY - y, x - CX)) <= A1


def dot_grid():
    """The window's 20 × 20 dot lattice, dimmer toward the edges like the app's vignette."""
    step, out = 1024 / 20, []
    dot = '<circle cx="%.1f" cy="%.1f" r="%.1f" fill="#ffffff" fill-opacity="%.3f"/>'
    fade = lambda x, y: max(0.0, DOT_ALPHA * (1 - 0.75 * (math.hypot(x - 512, y - 512) / 724) ** 2))
    for i in range(-4, 24):
        for j in range(-4, 24):
            x, y = step * (i + 0.5), step * (j + 0.5)
            if 0 <= x <= 1024 and 0 <= y <= 1024 and not on_platter(x, y):
                out.append(dot % (x, y, 4.6, fade(x, y)))
            bx, by = CX + (x - CX) * LENS, CY + (y - CY) * LENS
            if on_platter(bx, by):
                out.append(dot % (bx, by, 4.6 * LENS, fade(bx, by) * 1.3))
    return "".join(out)


def pool(cx, cy, r, color, alpha):
    gid = "p%d_%d" % (cx, cy)
    return ('<defs><radialGradient id="%s" cx="%g" cy="%g" r="%g" gradientUnits="userSpaceOnUse">'
            '<stop offset="0" stop-color="%s" stop-opacity="%g"/><stop offset="1" stop-color="%s" stop-opacity="0"/>'
            '</radialGradient></defs><circle cx="%g" cy="%g" r="%g" fill="url(#%s)"/>'
            % (gid, cx, cy, r, color, alpha, color, cx, cy, r, gid))


# The app's light pools: ember bottom right, amber bottom left, mint behind the disk.
POOLS = pool(880, 900, 520, "#F2612E", 0.42) + pool(120, 940, 360, "#FFBD4D", 0.20) + pool(470, 420, 430, "#8CE6B8", 0.16)
ORANGE = ('<defs><linearGradient id="o" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFBD4D"/>'
          '<stop offset="1" stop-color="#F2612E"/></linearGradient></defs>')
GLASS = ('<defs><linearGradient id="g" x1="0" y1="0" x2="0.35" y2="1"><stop offset="0" stop-color="#ffffff" stop-opacity="0.42"/>'
         '<stop offset="1" stop-color="#ffffff" stop-opacity="0.12"/></linearGradient></defs>')

layers = {
    "dust": "".join('<circle cx="%.1f" cy="%.1f" r="%g" fill="#FFBD4D"/>' % d for d in DUST),
    "slice": ORANGE + '<path d="%s" fill="url(#o)"/>' % SLICE,
    "platter": GLASS + '<path d="%s" fill="url(#g)" stroke="#ffffff" stroke-opacity="0.75" stroke-width="5" '
                       'stroke-linejoin="round"/>' % PLATTER,
    "dots": dot_grid(),
    "pools": POOLS,
}

p3 = lambda c: "display-p3:%.5f,%.5f,%.5f,1.00000" % c
icon = {
    "fill": {"linear-gradient": [p3((0.05, 0.22, 0.18)), p3((0.02, 0.09, 0.07))],
             "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}}},
    "groups": [
        {"layers": [{"glass": True, "image-name": n + ".svg", "name": n} for n in ("dust", "slice", "platter")],
         "shadow": {"kind": "layer-color", "opacity": 0.5}, "specular": True,
         "translucency": {"enabled": True, "value": 0.5}},
        {"layers": [{"glass": False, "image-name": n + ".svg", "name": n} for n in ("dots", "pools")],
         "shadow": {"kind": "none", "opacity": 0}, "specular": False},
    ],
    "supported-platforms": {"squares": ["macOS"]},
}

shutil.rmtree(OUT, ignore_errors=True)
os.makedirs(os.path.join(OUT, "Assets"))
for name, body in layers.items():
    with open(os.path.join(OUT, "Assets", name + ".svg"), "w") as f:
        f.write(SVG.format(body))
with open(os.path.join(OUT, "icon.json"), "w") as f:
    json.dump(icon, f, indent=2)
    f.write("\n")
