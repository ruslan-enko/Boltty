#!/usr/bin/env python3
import math
import pathlib

OUT = pathlib.Path(__file__).resolve().parent.parent / 'Sources/Boltty/Models/ColorScale.swift'

STEPS = [50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 950]
L = {50: .985, 100: .97, 200: .922, 300: .87, 400: .708, 500: .556, 600: .439, 700: .371, 800: .269, 900: .205, 950: .145}
SHAPE = {50: .12, 100: .25, 200: .5, 300: .8, 400: 1, 500: 1, 600: .9, 700: .78, 800: .62, 900: .5, 950: .4}


def oklab_to_lin_srgb(l, a, b):
    l_ = l + 0.3963377774 * a + 0.2158037573 * b
    m_ = l - 0.1055613458 * a - 0.0638541728 * b
    s_ = l - 0.0894841775 * a - 1.2914855480 * b
    l3, m3, s3 = l_ ** 3, m_ ** 3, s_ ** 3
    return (4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
            -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
            -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3)


def lin_srgb_to_p3(r, g, b):
    x = 0.4123908 * r + 0.3575843 * g + 0.1804808 * b
    y = 0.2126390 * r + 0.7151687 * g + 0.0721923 * b
    z = 0.0193308 * r + 0.1191948 * g + 0.9505322 * b
    return (2.4934969 * x - 0.9313836 * y - 0.4027108 * z,
            -0.8294890 * x + 1.7626641 * y + 0.0236247 * z,
            0.0358458 * x - 0.0761724 * y + 0.9568845 * z)


def lin(l, c, h):
    a, b = c * math.cos(math.radians(h)), c * math.sin(math.radians(h))
    return oklab_to_lin_srgb(l, a, b)


def in_p3(l, c, h):
    return all(-1e-4 <= v <= 1.0001 for v in lin_srgb_to_p3(*lin(l, c, h)))


def max_chroma(l, h):
    lo, hi = 0.0, 0.4
    for _ in range(30):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if in_p3(l, mid, h) else (lo, mid)
    return lo


HUES = {
    'neutral': dict(h=0, peak=0, anchors={950: (.145, 0)}),
    'yellow': dict(h=87.2, peak=.203, anchors={300: (.86, .203)}),
    'orange': dict(h=55, peak=.19, anchors={400: (.76, .19)}),
    'red': dict(h=29, peak=.24, anchors={400: (.68, .24)}),
    'green': dict(h=148, peak=.17, anchors={300: (.8, .15)}),
    'blue': dict(h=255.5, peak=.206, anchors={500: (.624, .206)}),
}


def rows():
    for name, spec in HUES.items():
        h = spec['h']
        for step in STEPS:
            if step in spec['anchors']:
                l, c = spec['anchors'][step]
            else:
                l = L[step]
                c = min(spec['peak'] * SHAPE[step], max_chroma(l, h)) if spec['peak'] else 0
            yield name, step, round(l, 3), round(c, 3), h


lines = ["import AppKit", "", "enum ColorScale: String, CaseIterable {"]
lines += [f"  case {name}" for name in HUES]
lines += ["", "  static let steps = [" + ", ".join(map(str, STEPS)) + "]", "",
          "  func step(_ step: Int) -> OKLCH {", "    guard let value = Self.table[self]?[step] else {",
          "      preconditionFailure(\"\\(self) has no step \\(step)\")", "    }", "    return value", "  }", "",
          "  func color(_ step: Int) -> NSColor { self.step(step).color }", "",
          "  private static let table: [ColorScale: [Int: OKLCH]] = ["]
current = None
for name, step, l, c, h in rows():
    if name != current:
        if current: lines.append("    ],")
        lines.append(f"    .{name}: [")
        current = name
    lines.append(f"      {step}: OKLCH({l}, {c}, {h}),")
lines += ["    ],", "  ]", "}", ""]
OUT.write_text("\n".join(lines))
print(f"wrote {OUT}")
