#!/usr/bin/env python3
"""Pixel checks for the GPU layer selftest captures (no third-party deps).

The demo (--selftest=DIR) makes the layer a solid magenta field, puts an opaque
green probe box above it (a UI sibling painted after the layer), captures two
frames (sidebar shown, then hidden -> viewport/layer resized) and prints the
viewport geometry. This script asserts, per phase:

  layer      : inside the viewport, away from the probe -> magenta
  z-order    : probe center -> green (UI above the GPU layer)
  clip       : the viewport's rounded corner -> NOT magenta outside the arc,
               magenta just inside it (layer clipped by the UI's rounded clip)
  bounds     : just outside the viewport -> NOT magenta (no bleed)
  resize     : phase 2 viewport is wider, layer target matches its physical size
"""
import re
import struct
import sys
import zlib
from pathlib import Path


def read_png(path):
    data = Path(path).read_bytes()
    assert data[:8] == b'\x89PNG\r\n\x1a\n', 'not a PNG'
    pos, idat, w, h, ct = 8, b'', 0, 0, 0
    while pos < len(data):
        n = struct.unpack('>I', data[pos:pos + 4])[0]
        tag = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + n]
        if tag == b'IHDR':
            w, h, depth, ct = struct.unpack('>IIBB', body[:10])
            assert depth == 8 and ct in (2, 6), 'expect 8-bit RGB/RGBA'
        elif tag == b'IDAT':
            idat += body
        pos += 12 + n
    bpp = 4 if ct == 6 else 3
    raw = zlib.decompress(idat)
    stride = w * bpp
    rows, prev = [], bytearray(stride)
    i = 0
    for _ in range(h):
        f = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        rows.append(bytes(line))
        prev = line
    def px(x, y):
        o = int(x) * bpp
        r = rows[int(y)]
        return r[o], r[o + 1], r[o + 2]
    return w, h, px


def is_magenta(c):
    return c[0] > 200 and c[1] < 60 and c[2] > 200


def is_green(c):
    return c[1] > 200 and c[0] < 60 and c[2] < 60


def main():
    out = Path(sys.argv[1])
    log = (out / 'run.log').read_text(errors='replace')
    geos = {}
    for m in re.finditer(r'SELFTEST_GEOMETRY phase=(\d) (.*)', log):
        geos[int(m.group(1))] = {k: float(v) for k, v in re.findall(r'(\w+)=([-\d.]+)', m.group(2))}
    failures = []

    def check(cond, msg):
        print(('PASS ' if cond else 'FAIL ') + msg)
        if not cond:
            failures.append(msg)

    for phase in (1, 2):
        g = geos.get(phase)
        check(g is not None, f'phase {phase}: geometry reported')
        if g is None:
            continue
        w, h, px = read_png(out / f'phase{phase}.png')
        s = g['scale']
        x0, y0, vw, vh, r = g['vx'] * s, g['vy'] * s, g['vw'] * s, g['vh'] * s, g['radius'] * s
        cx, cy = x0 + vw / 2, y0 + vh / 2
        check(is_magenta(px(x0 + vw * 0.15, cy)), f'phase {phase}: layer visible inside viewport {px(x0 + vw * 0.15, cy)}')
        check(is_magenta(px(x0 + vw * 0.85, y0 + vh * 0.85)), f'phase {phase}: layer fills to the far corner region')
        check(is_green(px(cx, cy)), f'phase {phase}: UI probe paints above the layer {px(cx, cy)}')
        # Rounded clip: the exact corner pixel is outside the arc, a pixel on the
        # diagonal past the arc is inside.
        # Past the 1px (scale-multiplied) border but still outside the arc: only
        # the rounded clip can keep the layer out of this pixel.
        k = 1 * s + 1.5  # 1 logical px border, then 1.5 physical px further in
        assert (r - k) * 1.4142 > r, 'probe point must lie outside the arc'
        check(not is_magenta(px(x0 + k, y0 + k)), f'phase {phase}: top-left corner clipped by radius {r:.0f}px {px(x0 + k, y0 + k)}')
        check(not is_magenta(px(x0 + vw - k, y0 + vh - k)), f'phase {phase}: bottom-right corner clipped {px(x0 + vw - k, y0 + vh - k)}')
        d = r * 0.5
        check(is_magenta(px(x0 + d + 2, y0 + d + 2)), f'phase {phase}: inside the arc is layer {px(x0 + d + 2, y0 + d + 2)}')
        check(not is_magenta(px(x0 - 4, cy)), f'phase {phase}: no bleed left of viewport')
        check(not is_magenta(px(min(w - 1, x0 + vw + 4), cy)), f'phase {phase}: no bleed right of viewport')
        check(abs(g['layer_w'] - round(vw)) <= 4 and abs(g['layer_h'] - round(vh)) <= 4,
              f"phase {phase}: layer target {g['layer_w']:.0f}x{g['layer_h']:.0f} ~ viewport {vw:.0f}x{vh:.0f} physical px")
    if 1 in geos and 2 in geos:
        check(geos[2]['vw'] > geos[1]['vw'] + 100, 'resize: viewport grew when the sidebar was hidden')
        check(geos[2]['layer_w'] > geos[1]['layer_w'] + 100, 'resize: layer target re-created at the new size')
    print(f'{len(failures)} failure(s)')
    sys.exit(1 if failures else 0)


if __name__ == '__main__':
    main()
