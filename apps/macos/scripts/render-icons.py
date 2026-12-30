#!/usr/bin/env python3
"""Draws Boltty's icons: only lines and true circular arcs, every turn a tangent
fillet from a few radii, so nothing is sharp, crooked or curved by hand.

    scripts/render-icons.py        # writes Resources/Icons/*.svg
    scripts/render-icons.py DIR    # writes them elsewhere, to look at first
    scripts/check-icons.py         # then judges what was written

Change an icon here, never in its file. Standard library only.
"""
import math, os, sys

OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Icons")
os.makedirs(OUT, exist_ok=True)
HEAD = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" fill="none" stroke="#000" '
        'stroke-width="1.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">')

S, J, M, B = 0.75, 1.25, 2.0, 3.25


def n(v):
    s = f"{v:.3f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def p2(x, y):
    return f"{n(x)} {n(y)}"


def poly(points, r=J, closed=False, then=""):
    """Points are (x, y) or (x, y, radius). Open ends get no fillet; every other vertex must."""
    pts = [(q[0], q[1], q[2] if len(q) > 2 else r) for q in points]
    count = len(pts)
    idx = range(count) if closed else range(1, count - 1)
    joints = {}
    for i in idx:
        a, b, c = pts[(i - 1) % count], pts[i], pts[(i + 1) % count]
        ux, uy = b[0] - a[0], b[1] - a[1]
        vx, vy = c[0] - b[0], c[1] - b[1]
        lu, lv = math.hypot(ux, uy), math.hypot(vx, vy)
        ux, uy, vx, vy = ux / lu, uy / lu, vx / lv, vy / lv
        cross = ux * vy - uy * vx
        turn = math.atan2(abs(cross), ux * vx + uy * vy)
        t = b[2] * math.tan(turn / 2)
        joints[i] = dict(t=t, enter=(b[0] - ux * t, b[1] - uy * t),
                         leave=(b[0] + vx * t, b[1] + vy * t), r=b[2], sweep=1 if cross > 0 else 0,
                         lu=lu, lv=lv)
    for i, j in joints.items():
        nxt = joints.get((i + 1) % count)
        room = j["lv"] - j["t"] - (nxt["t"] if nxt else 0)
        if room < -1e-3:
            sys.exit(f"A fillet does not fit at {pts[i][:2]}, by {-room:.3f}")
    if closed:
        d = "M" + p2(*joints[0]["leave"])
        order = list(range(1, count)) + [0]
    else:
        d = "M" + p2(pts[0][0], pts[0][1])
        order = list(range(1, count - 1))
    for i in order:
        j = joints[i]
        d += "L" + p2(*j["enter"]) + f"A{n(j['r'])} {n(j['r'])} 0 0 {j['sweep']} " + p2(*j["leave"])
    if closed:
        d += "Z"
    else:
        d += "L" + p2(pts[-1][0], pts[-1][1]) + then
    return d


def pol(cx, cy, r, a):
    return (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))


def arc(cx, cy, r, a0, a1):
    """Degrees, rising clockwise on screen. Split so a long sweep is never ambiguous."""
    d = "M" + p2(*pol(cx, cy, r, a0))
    sweep = 1 if a1 > a0 else 0
    steps = max(1, math.ceil(abs(a1 - a0) / 170))
    for s in range(1, steps + 1):
        d += f"A{n(r)} {n(r)} 0 0 {sweep} " + p2(*pol(cx, cy, r, a0 + (a1 - a0) * s / steps))
    return d


def line(*pts):
    return "M" + "L".join(p2(*q) for q in pts)


def rot(points, quarter):
    out = []
    for q in points:
        x, y = q[0] - 8, q[1] - 8
        for _ in range(quarter % 4):
            x, y = -y, x
        out.append((x + 8, y + 8) + tuple(q[2:]))
    return out


def P(*ds):
    return f'<path d="{"".join(ds)}"/>'


def C(cx, cy, r):
    return f'<circle cx="{n(cx)}" cy="{n(cy)}" r="{n(r)}"/>'


def D(cx, cy, r):
    return f'<circle cx="{n(cx)}" cy="{n(cy)}" r="{n(r)}" fill="#000" stroke="none"/>'


def R(x, y, w, h, r):
    return f'<rect x="{n(x)}" y="{n(y)}" width="{n(w)}" height="{n(h)}" rx="{n(r)}"/>'


def w(name, *parts):
    with open(os.path.join(OUT, name + ".svg"), "w") as f:
        f.write(HEAD + "".join(parts) + "</svg>\n")


APEX = J * (math.sqrt(2) - 1)  # how far a right-angled fillet stands inside its vertex
BOX = lambda: R(2.25, 2.25, 11.5, 11.5, B)

w("plus", P(line((8, 2.25), (8, 13.75)), line((2.25, 8), (13.75, 8))))
w("xmark", P(line((3.25, 3.25), (12.75, 12.75)), line((12.75, 3.25), (3.25, 12.75))))
w("check", P(poly([(2.75, 8.25), (6.25, 11.75), (13.25, 4.25)])))

CHEV = [(2.75, 5.625), (8, 10.875), (13.25, 5.625)]
w("chevron-down", P(poly(CHEV)))
w("chevron-left", P(poly(rot(CHEV, 1))))
w("chevron-up", P(poly(rot(CHEV, 2))))
w("chevron-right", P(poly(rot(CHEV, 3))))
w("chevrons-up-down", P(poly([(4, 6.625), (8, 2.625), (12, 6.625)]), poly([(4, 9.375), (8, 13.375), (12, 9.375)])))

w("arrow-down", P(line((8, 2.25), (8, 13.5 - APEX)), poly([(3.25, 8.75), (8, 13.5), (12.75, 8.75)])))

w("circle", C(8, 8, 6.25))
w("clock", C(8, 8, 6.25), P(poly([(8, 4.25), (8, 8), (10.25, 10.25)])))
w("stop", R(4.25, 4.25, 7.5, 7.5, J).replace("/>", ' fill="#000"/>'))
w("circle-dashed", *[P(arc(8, 8, 6.25, k * 45 - 90 + 9.5, k * 45 - 90 + 35.5)) for k in range(8)])
w("ellipsis", D(3, 8, 1.25), D(8, 8, 1.25), D(13, 8, 1.25))
w("circle-dotted", *[D(*pol(8, 8, 6.25, k * 30 - 90), 0.8) for k in range(12)])
w("check-circle", P(arc(8, 8, 6.25, -5, 293)), P(poly([(5, 7.75), (7.5, 10.25), (13.5, 3.75)])))
w("hex-grid", D(8, 8, 1.05), *[D(*pol(8, 8, 5.25, k * 60 - 90), 1.05) for k in range(6)])
w("pin", P(line((5, 2), (11, 2))),
  P(poly([(6.25, 2), (6.25, 5.5), (3.75, 8), (3.75, 10.25), (12.25, 10.25), (12.25, 8), (9.75, 5.5), (9.75, 2)])),
  P(line((8, 10.25), (8, 14))))
w("power", P(line((8, 2), (8, 7.25))), P(arc(8, 8.5, 5.75, -50, 230)))
w("magnifier", C(7, 7, 5), P(line(pol(7, 7, 5, 45), (14, 14))))

# A turning arrow's head is a right angle, upright, its corner on the arc's end: tangent to the arc it closed to a blob.
TURN_HEAD, TURN = [(13.5, 2), (13.5, 5.5), (10, 5.5)], 6
TURN_END = math.degrees(math.asin((5.5 - 8) / TURN))
corner = lambda q: P(line(*q[:2]) + line(*q[1:]))
w("sync", P(arc(8, 8, TURN, 184, 360 + TURN_END)), P(arc(8, 8, TURN, 4, 180 + TURN_END)),
  corner(TURN_HEAD), corner(rot(TURN_HEAD, 2)))
w("reload", P(arc(8, 8, TURN, 12, 360 + TURN_END)), corner(TURN_HEAD))

w("code", BOX(), P(poly([(6.75, 5.75), (4.5, 8), (6.75, 10.25)]), poly([(9.25, 5.75), (11.5, 8), (9.25, 10.25)])))
w("terminal", BOX(), P(poly([(5, 5.5), (7.5, 8), (5, 10.5)]), line((8.75, 10.5), (11, 10.5))))
w("sort", P(line((2.75, 4.5), (13.25, 4.5))), P(line((2.75, 8), (10.25, 8))), P(line((2.75, 11.5), (7.25, 11.5))))
w("photo", BOX(), P(poly([(2.25, 10.25), (5.5, 7, M), (9, 10.5, J), (11.5, 8, J), (13.75, 10.25)])), D(10.25, 4.75, 1.25))
w("keyboard", R(1.75, 3.25, 12.5, 9.5, B), *[D(x, 6.5, 0.7) for x in (4.7, 6.9, 9.1, 11.3)],
  P(line((5, 9.6), (11, 9.6))))
w("copy", R(1.75, 5, 9.25, 9.25, 2.5), P(arc(11.75, 8.75, 2.5, 90, 0), "L14.25 4.5A2.5 2.5 0 0 0 11.75 2L7.5 2A2.5 2.5 0 0 0 5 4.5"))
w("folder", P(poly([(1.75, 2.5, M), (6.25, 2.5), (8.25, 4.75), (14.25, 4.75, B), (14.25, 13.5, B), (1.75, 13.5, B)], closed=True)))
w("git-branch", C(12.25, 3.75, 2.25), C(3.75, 12.25, 2.25), P(line((3.75, 1.5), (3.75, 10))), P(arc(6, 6, 6.25, 0, 90)))
w("lock", R(2.75, 6.75, 10.5, 7.5, B), P(poly([(5, 6.75), (5, 1.75, 3), (11, 1.75, 3), (11, 6.75)])), D(8, 10.5, 1.1))

CORNER = [(1.75, 5), (1.75, 1.75, B), (5, 1.75)]
corners = "".join(poly(rot(CORNER, k)) for k in range(4))
dash = "".join(line(*rot([(7, 1.75), (9, 1.75)], k)) for k in range(4))
w("region", P(corners, dash))

DOME = (3.75, 2, 4.25)
SIDES = [(12.25, 9, M), (13.75, 11.75), (2.25, 11.75), (3.75, 9, M)]
CLAPPER = line((6.75, 14.25), (9.25, 14.25))
top = pol(8, 6.25, 4.25, -70)
w("bell-badge", P(poly([(12.25, 6.25)] + SIDES + [DOME, (8, 2)],
                       then=f"A4.25 4.25 0 0 1 {p2(*top)}")), P(CLAPPER), D(12.5, 3.25, 1.5))
w("bell-slash",
  P(arc(8, 6.25, 4.25, -125, 0), line((12.25, 6.25), (12.25, 8.5))),
  P(poly([(3.75, 6.5), (3.75, 9, M), (2.25, 11.75), (9.25, 11.75)])), P(CLAPPER),
  P(line((2.5, 2.5), (13.5, 13.5))))

hw, c, top_y = 6.25, J, 3.75
half = 8 - top_y
d_ = ((hw - c) ** 2 - (half - c) ** 2) / (2 * (half - c))
big = d_ + half
ux, uy = (hw - c) / (big - c), d_ / (big - c)
tx, ty = hw - c + c * ux, c * uy  # tangent point's offsets from the middle
w("eye", P(f"M{p2(8 - tx, 8 - ty)}A{n(big)} {n(big)} 0 0 1 {p2(8 + tx, 8 - ty)}"
           f"A{n(c)} {n(c)} 0 0 1 {p2(8 + tx, 8 + ty)}"
           f"A{n(big)} {n(big)} 0 0 1 {p2(8 - tx, 8 + ty)}"
           f"A{n(c)} {n(c)} 0 0 1 {p2(8 - tx, 8 - ty)}Z"), D(8, 8, 1.7))

HEX = [pol(8, 8, 6.5, k * 60 - 90) for k in range(6)]
w("settings", P(poly(HEX, r=M, closed=True)), C(8, 8, 2))
w("warning", P(poly([(8, -0.25), (15.75, 13.75), (0.25, 13.75)], r=M, closed=True)),
  P(line((8, 5.75), (8, 8.75))), D(8, 11.25, 0.85))
w("pointer-rays", P(poly([(5.75, 5.75), (14.5, 9), (10.5, 10.5), (9, 14.5)], r=S, closed=True)),
  P(line((6, 1.75), (6, 3.25)), line((1.75, 6), (3.25, 6)), line((2.75, 2.75), (3.85, 3.85)),
    line((9.25, 2.75), (8.15, 3.85)), line((2.75, 9.25), (3.85, 8.15))))

star = []
for k in range(4):
    star.append(pol(6.75, 9.25, 6.5, k * 90 - 90) + (S,))
    star.append(pol(6.75, 9.25, 2.2, k * 90 - 45) + (S,))

w("speaker", P(poly([(1.75, 5.75), (4.5, 5.75), (8.75, 2.25), (8.75, 13.75), (4.5, 10.25), (1.75, 10.25)], closed=True)),
  P(arc(8.75, 8, 2.75, -50, 50), arc(8.75, 8, 5.5, -50, 50)))

w("speaking-person", C(6, 5.25, 2.75), P(arc(6, 14.25, 4.25, 180, 360)),
  P(arc(8, 5.5, 3, -45, 45), arc(8, 5.5, 5.25, -45, 45)))

def uv(u, v):
    k = math.sqrt(0.5)
    return (8 + (u + v) * k, 8 + (v - u) * k)


rr = 2.75
w("link", P(f"M{p2(*uv(1.25, rr))}L{p2(*uv(4.25, rr))}A{n(rr)} {n(rr)} 0 0 0 {p2(*uv(4.25, -rr))}L{p2(*uv(1.25, -rr))}",
            f"M{p2(*uv(-1.25, -rr))}L{p2(*uv(-4.25, -rr))}A{n(rr)} {n(rr)} 0 0 0 {p2(*uv(-4.25, rr))}L{p2(*uv(-1.25, rr))}",
            line(uv(-2.25, 0), uv(2.25, 0))))


NE = [(9.25, 3.25), (9.25, 6.75), (12.75, 6.75)]
apex_d = APEX * math.sqrt(0.5)
NE_LINE = [(13.75, 2.25), (9.25 + apex_d, 6.75 - apex_d)]
w("compact", P(poly(NE)), P(line(*NE_LINE)), P(poly(rot(NE, 2))), P(line(*rot(NE_LINE, 2))))

NE_OUT = [(10.25, 2.25), (13.75, 2.25), (13.75, 5.75)]
NE_OUT_LINE = [(9.25, 6.75), (13.75 - apex_d, 2.25 + apex_d)]
w("expand", P(poly(NE_OUT)), P(line(*NE_OUT_LINE)), P(poly(rot(NE_OUT, 2))), P(line(*rot(NE_OUT_LINE, 2))))

k = 1.75
w("key-command", P(f"M5.75 8L5.75 4A{k} {k} 0 1 0 4 5.75L12 5.75A{k} {k} 0 1 0 10.25 4L10.25 12"
                   f"A{k} {k} 0 1 0 12 10.25L4 10.25A{k} {k} 0 1 0 5.75 12Z"))
w("key-control", P(poly([(3.25, 10.125), (8, 5.375), (12.75, 10.125)])))
w("key-delete", P(poly([(5.5, 3.25), (14, 3.25, 2.5), (14, 12.75, 2.5), (5.5, 12.75), (1.5, 8)], closed=True)),
  P(line((7.75, 6.5), (11, 9.75)), line((11, 6.5), (7.75, 9.75))))
w("key-option", P(poly([(1.75, 3.5), (5, 3.5), (10.75, 12.5), (14.25, 12.5)])), P(line((10.25, 3.5), (14.25, 3.5))))
w("key-shift", P(poly([(8, 1.5), (14.5, 8.25, 1), (10.75, 8.25, 1), (10.75, 14), (5.25, 14), (5.25, 8.25, 1), (1.5, 8.25, 1)], closed=True)))
w("key-tab", P(line((1.75, 8), (11.75 - APEX, 8))), P(poly([(8, 4.25), (11.75, 8), (8, 11.75)])), P(line((14.25, 3), (14.25, 13))))

def head(tip, heading, wing=3.0):
    return "".join(line(pol(tip[0], tip[1], wing, heading + 180 + side), tip) for side in (-45, 45))


def chain(circles):
    d = ""
    count = len(circles)
    def touch(a, b):
        t = a[2] / (a[2] + b[2])
        return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
    start = touch(circles[-1], circles[0])
    d = "M" + p2(*start)
    at = start
    for i, c in enumerate(circles):
        to = touch(c, circles[(i + 1) % count])
        a0 = math.atan2(at[1] - c[1], at[0] - c[0])
        a1 = math.atan2(to[1] - c[1], to[0] - c[0])
        span = (a1 - a0) % (2 * math.pi) if c[3] else -((a0 - a1) % (2 * math.pi))
        for s in range(1, 3):
            q = (c[0] + c[2] * math.cos(a0 + span * s / 2), c[1] + c[2] * math.sin(a0 + span * s / 2))
            d += f"A{n(c[2])} {n(c[2])} 0 0 {c[3]} " + p2(*q)
        at = to
    return d + "Z"


def notch(a, b, s, side):
    """The small circle tangent to bumps a and b, on the given side of the line between them."""
    mx, my = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
    dx, dy = b[0] - a[0], b[1] - a[1]
    l = math.hypot(dx, dy)
    h = math.sqrt((a[2] + s) ** 2 - (l / 2) ** 2)
    return (mx + side * h * dy / l, my - side * h * dx / l, s, 0)


w("key-return", P(poly([(8, 3.25), (13.5, 3.25, 2.75), (13.5, 10, 2.75), (2.5, 10)])), P(head((2.5, 10), 180, 3.75)))
w("mic", R(5, 1.75, 6, 8.25, 3), P(arc(8, 7.25, 5.5, 0, 180), line((8, 12.75), (8, 14.25))))
w("arrow-down-circle", C(8, 8, 6.25), P(line((8, 5), (8, 11)), head((8, 11), 90, 3.25)))
w("arrow-up-circle", C(8, 8, 6.25), P(line((8, 11), (8, 5)), head((8, 5), -90, 3.25)))
w("undo-circle", C(8, 8, 6.25),
  P(line((5, 6.75), (8.5, 6.75)), "A2.25 2.25 0 0 1 8.5 11.25", "L7.25 11.25", head((5, 6.75), 180, 2.5)))
w("undo", P(line((2.5, 5.5), (9.875, 5.5)), "A3.625 3.625 0 0 1 9.875 12.75", "L6 12.75", head((2.5, 5.5), 180, 3.25)))
w("plus-minus", P(line((8, 2.25), (8, 9.25)), line((4.5, 5.75), (11.5, 5.75)), line((4.5, 13), (11.5, 13))))
w("ask", P(poly([(2, 2.5, B), (14, 2.5, B), (14, 11.25, B), (8.75, 11.25, J), (5.5, 14.25, S), (5.5, 11.25, S), (2, 11.25, 2.5)],
                closed=True)))
PENCIL_AXIS, PENCIL_SIDE = (math.sqrt(0.5), -math.sqrt(0.5)), (math.sqrt(0.5), math.sqrt(0.5))
pencil_at = lambda along, side: (2.25 + PENCIL_AXIS[0] * along + PENCIL_SIDE[0] * side,
                                 13.75 + PENCIL_AXIS[1] * along + PENCIL_SIDE[1] * side)
w("pencil", P(poly([pencil_at(0, 0) + (S,), pencil_at(3.5, 2) + (J,), pencil_at(14, 2) + (M,),
                    pencil_at(14, -2) + (M,), pencil_at(3.5, -2) + (J,)], closed=True)),
  P(line(pencil_at(11.25, 2), pencil_at(11.25, -2))))
w("doc", P(poly([(3.25, 1.75, 2.5), (9.5, 1.75, 2.5), (12.75, 5, 2.5), (12.75, 14.25, 2.5), (3.25, 14.25, 2.5)], closed=True)),
  P(line((5.75, 8.5), (10.25, 8.5)), line((5.75, 11.25), (8.5, 11.25))))
BOLT = [(9.6, -0.6, 0.75), (2.7, 9.4, 0.9), (7.3, 9.4, 0.75)]
w("bolt", P(poly(BOLT + [(16 - x, 16 - y, r) for x, y, r in BOLT], closed=True)))
# The maintainer's own drawing, kept to the letter: its stars are curves, which is why
# check-icons.py passes this file over. Change it by replacing these, not by redrawing.
w("sparkles", '<path d="M1.75 3.25H14.25M1.75 7.75H6.75M1.75 12.25H4.5"/>',
  '<path d="M11.6691 6.252C11.6891 6.17954 11.7322 6.11564 11.792 6.07011C11.8518 6.02457 11.9249 5.99994 12 6C12.0751 5.99994 12.1482 6.02457 12.208 6.07011C12.2678 6.11564 12.3109 6.17954 12.3309 6.252C12.489 6.8302 12.795 7.35723 13.2189 7.78114C13.6428 8.20496 14.1698 8.51101 14.748 8.66914C14.8205 8.68906 14.8844 8.73222 14.9299 8.792C14.9754 8.85178 15.0001 8.92486 15 9C15.0001 9.07514 14.9754 9.14822 14.9299 9.208C14.8844 9.26778 14.8205 9.31094 14.748 9.33086C14.1698 9.48899 13.6428 9.79504 13.2189 10.2189C12.795 10.6428 12.489 11.1698 12.3309 11.748C12.3109 11.8205 12.2678 11.8844 12.208 11.9299C12.1482 11.9754 12.0751 12.0001 12 12C11.9249 12.0001 11.8518 11.9754 11.792 11.9299C11.7322 11.8844 11.6891 11.8205 11.6691 11.748C11.511 11.1698 11.205 10.6428 10.7811 10.2189C10.3572 9.79504 9.8302 9.48899 9.252 9.33086C9.17954 9.31094 9.11564 9.26778 9.0701 9.208C9.02457 9.14822 8.99994 9.07514 9 9C8.99994 8.92486 9.02457 8.85178 9.0701 8.792C9.11564 8.73222 9.17954 8.68906 9.252 8.66914C9.8302 8.51101 10.3572 8.20496 10.7811 7.78114C11.205 7.35723 11.511 6.8302 11.6691 6.252Z" fill="#000" stroke="none"/>',
  '<path d="M8.378 11.252C8.40764 11.1776 8.45895 11.1138 8.52527 11.0688C8.5916 11.0239 8.66989 10.9999 8.75 11C8.83011 10.9999 8.9084 11.0239 8.97473 11.0688C9.04105 11.1138 9.09236 11.1776 9.122 11.252C9.22325 11.5064 9.37535 11.7374 9.569 11.931C9.76256 12.1246 9.99361 12.2768 10.248 12.378C10.3224 12.4076 10.3862 12.4589 10.4312 12.5253C10.4761 12.5916 10.5001 12.6699 10.5 12.75C10.5001 12.8301 10.4761 12.9084 10.4312 12.9747C10.3862 13.0411 10.3224 13.0924 10.248 13.122C9.99361 13.2232 9.76256 13.3754 9.569 13.569C9.37535 13.7626 9.22325 13.9936 9.122 14.248C9.09236 14.3224 9.04105 14.3862 8.97473 14.4312C8.9084 14.4761 8.83011 14.5001 8.75 14.5C8.66989 14.5001 8.5916 14.4761 8.52527 14.4312C8.45895 14.3862 8.40764 14.3224 8.378 14.248C8.27675 13.9936 8.12465 13.7626 7.931 13.569C7.73744 13.3754 7.50639 13.2232 7.252 13.122C7.17757 13.0924 7.11376 13.0411 7.06883 12.9747C7.0239 12.9084 6.99992 12.8301 7 12.75C6.99992 12.6699 7.0239 12.5916 7.06883 12.5253C7.11376 12.4589 7.17757 12.4076 7.252 12.378C7.50639 12.2768 7.73744 12.1246 7.931 11.931C8.12465 11.7374 8.27675 11.5064 8.378 11.252Z" fill="#000" stroke="none"/>')
w("agent", C(8, 8, 6.25), P(line((5.9, 6.75), (5.9, 8.75)), line((10.1, 6.75), (10.1, 8.75))))
FRONT, BACK = (6, 9.75, 4.25), (10.75, 5.25, 3.6)
behind = math.degrees(math.atan2(BACK[1] - FRONT[1], BACK[0] - FRONT[0]))
w("agents", C(*FRONT), P(line((4.55, 9), (4.55, 10.25)), line((7.45, 9), (7.45, 10.25))), P(arc(*BACK, behind - 108, behind + 108)))
w("slash", R(2.25, 2.25, 11.5, 11.5, B), P(line((6, 10), (10, 6))))
BR = 2.45
BUMPS_L = [(5.45, 4.3, BR, 1), (4.15, 8, BR, 1), (5.45, 11.7, BR, 1)]
top_l, mid_l, bot_l = BUMPS_L
top_r, mid_r, bot_r = [(16 - x, y, r, b) for x, y, r, b in BUMPS_L]
OUTLINE = [top_r, notch(top_r, mid_r, 0.6, 1), mid_r, notch(mid_r, bot_r, 0.6, 1), bot_r,
           notch(bot_r, bot_l, 0.6, 1), bot_l, notch(bot_l, mid_l, 0.6, 1), mid_l,
           notch(mid_l, top_l, 0.6, 1), top_l, notch(top_l, top_r, 0.6, 1)]
w("brain", P(chain(OUTLINE)), P(line((8, 3.25), (8, 12.75))))


# Solid marks, for a disc of colour: filled shapes with their marks cut out, or strokes as wide as a letter's.
def fill(*ds):
    return f'<path d="{"".join(ds)}" fill="#000" stroke="none" fill-rule="evenodd"/>'


w("notch", R(1.75, 3.25, 12.5, 9.5, B),
  fill(poly([(5.25, 3), (10.75, 3), (10.75, 6.25), (5.25, 6.25)], r=1.25, closed=True)))
w("film", BOX(), fill(poly([(6, 4.6, 0.9), (11.6, 8, 0.9), (6, 11.4, 0.9)], closed=True)))


def disc(cx, cy, r):
    return arc(cx, cy, r, 0, 360) + "Z"


def box(x, y, bw, bh, r):
    return poly([(x, y), (x + bw, y), (x + bw, y + bh), (x, y + bh)], r=r, closed=True)


def band(points, width, inner=0.3, joint=0.6):
    """The outline of a stroke of this width through the points, with round ends: a stroke that can be cut out."""
    h = width / 2
    dirs = []
    for a, b in zip(points, points[1:]):
        l = math.hypot(b[0] - a[0], b[1] - a[1])
        dirs.append(((b[0] - a[0]) / l, (b[1] - a[1]) / l))
    left, right = [], []
    for i, (x, y) in enumerate(points):
        if i in (0, len(points) - 1):
            ux, uy = dirs[0] if i == 0 else dirs[-1]
            s = -h if i == 0 else h
            left.append((x + ux * s + uy * h, y + uy * s - ux * h, h - 1e-4))
            right.append((x + ux * s - uy * h, y + uy * s + ux * h, h - 1e-4))
            continue
        (ax, ay), (bx, by) = dirs[i - 1], dirs[i]
        cross, dot = ax * by - ay * bx, ax * bx + ay * by
        k = h / (1 + dot)
        mx, my = (ay + by) * k, -(ax + bx) * k
        left.append((x + mx, y + my, joint + h if cross > 0 else inner))
        right.append((x - mx, y - my, inner if cross > 0 else joint + h))
    return poly(left + right[::-1], closed=True)


def heavy(d, width=2.25):
    return f'<path d="{d}" stroke-width="{n(width)}"/>'


w("solid-lock", fill(box(2.5, 6.75, 11, 7.75, 2.5), band([(8, 9.6), (8, 11.5)], 1.7)),
  heavy(poly([(5.1, 6.75), (5.1, 2.15, 2.9), (10.9, 2.15, 2.9), (10.9, 6.75)]), 1.8))
w("solid-alert", heavy(line((8, 2.9), (8, 8.6)), 2.6), D(8, 12.75, 1.6))

q_mid, q_r, q_turn = (8, 5.6), 2.75, 66
q_at = pol(*q_mid, q_r, q_turn)
q_small = (q_at[0] - 8) / (1 - math.cos(math.radians(q_turn)))
q_end = (8, q_at[1] + q_small * math.sin(math.radians(q_turn)))
w("solid-question", heavy(arc(*q_mid, q_r, 180, 360 + q_turn) + f"A{n(q_small)} {n(q_small)} 0 0 0 {p2(*q_end)}", 2.3),
  D(8, 13.1, 1.5))
w("solid-plan", *[D(3.1, y, 1.5) for y in (3.5, 8, 12.5)],
  heavy(line((7.2, 3.5), (13.7, 3.5)) + line((7.2, 8), (13.7, 8)) + line((7.2, 12.5), (11.2, 12.5)), 2.1))
w("solid-terminal", heavy(poly([(3, 3.9), (7.1, 8), (3, 12.1)], r=0.75) + line((9, 12.2), (13.2, 12.2)), 2.2))
w("solid-check", heavy(poly([(3, 8.6), (6.4, 12), (13, 4.4)], r=0.75), 2.4))
w("solid-thinking", D(3, 8, 1.75), D(8, 8, 1.75), D(13, 8, 1.75))
w("solid-magnifier", heavy(arc(6.9, 6.9, 4.3, 0, 360) + "Z", 2.1), heavy(line(pol(6.9, 6.9, 5, 45), (13.5, 13.5)), 2.5))
w("solid-doc", fill(poly([(2.75, 1.25, 2.5), (9.5, 1.25, 1.5), (13.25, 5, 1.5), (13.25, 14.75, 2.5), (2.75, 14.75, 2.5)], closed=True),
                    band([(5.75, 8), (10.25, 8)], 1.5), band([(5.75, 11.25), (8.5, 11.25)], 1.5)))
w("solid-folder", fill(poly([(1.25, 2.25, 2), (6.4, 2.25, 1.25), (8.2, 4.25, 1.25), (14.75, 4.25, 2.5), (14.75, 13.75, 2.5), (1.25, 13.75, 2.5)],
                            closed=True)))
w("solid-person", D(8, 4.7, 3.2), fill(poly([(2, 14.5, 1.5), (2, 9.2, 3.75), (14, 9.2, 3.75), (14, 14.5, 1.5)], closed=True)))
w("solid-power", heavy(line((8, 2.4), (8, 7.4)), 2.3), heavy(arc(8, 8.6, 5.1, -48, 228), 2.2))
w("solid-arrow-up", heavy(line((8, 13), (8, 3.4)) + poly([(3.9, 7.1), (8, 3), (12.1, 7.1)], r=0.5), 2.3))
w("solid-arrow-down", heavy(line((8, 3), (8, 12.6)) + poly([(3.9, 8.9), (8, 13), (12.1, 8.9)], r=0.5), 2.3))
w("solid-link", f'<g stroke-width="2.1">{P(f"M{p2(*uv(1.6, 2.5))}L{p2(*uv(3.6, 2.5))}A2.5 2.5 0 0 0 {p2(*uv(3.6, -2.5))}L{p2(*uv(1.6, -2.5))}", f"M{p2(*uv(-1.6, -2.5))}L{p2(*uv(-3.6, -2.5))}A2.5 2.5 0 0 0 {p2(*uv(-3.6, 2.5))}L{p2(*uv(-1.6, 2.5))}", line(uv(-1.7, 0), uv(1.7, 0)))}</g>')
w("solid-pencil", fill(poly([pencil_at(-0.6, 0) + (0.9,), pencil_at(3.6, 2.45) + (J,), pencil_at(14.6, 2.45) + (1.7,),
                             pencil_at(14.6, -2.45) + (1.7,), pencil_at(3.6, -2.45) + (J,)], closed=True),
                       band([pencil_at(10.7, -1.35), pencil_at(10.7, 1.35)], 1.15)))


w("solid-agent", fill(disc(8, 8, 6.75), box(4.65, 5.4, 1.9, 4, 0.95), box(9.45, 5.4, 1.9, 4, 0.95)))
w("solid-clock", heavy(poly([(8, 2.6), (8, 8.7), (12.3, 11.2)], r=0.75), 2.4))
w("solid-stop", fill(poly([(3.6, 3.6, 2), (12.4, 3.6, 2), (12.4, 12.4, 2), (3.6, 12.4, 2)], closed=True)))
w("solid-hourglass", fill(poly([(3.6, 2.1, 1), (12.4, 2.1, 1), (12.4, 5, 2), (9.4, 8, 0.6), (12.4, 11, 2), (12.4, 13.9, 1), (3.6, 13.9, 1), (3.6, 11, 2), (6.6, 8, 0.6), (3.6, 5, 2)], closed=True)),
  heavy(line((3.2, 2.2), (12.8, 2.2)) + line((3.2, 13.8), (12.8, 13.8)), 1.9))
