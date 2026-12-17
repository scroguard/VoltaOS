#!/usr/bin/env python3
"""
Procedural glTF 2.0 (.glb) generator for a Summit White 2007 Chevrolet Tahoe (GMT900)
with OEM 17" (P265/70R17) 5-spoke alloy wheels, rigged for Volta OS (CarModelManager / UserCar).

Coordinate conventions (Volta OS / glTF 2.0):
  +Y = up (ground plane at Y = 0.0)
  +Z = front of vehicle
  +X = driver's left side
  Dimensions = real GMT900 Tahoe meters (L=5.13, W=2.01, H=1.95, WB=2.946)

Auto-detected Volta OS nodes & materials:
  - body (main SUV body, open wheel arches, greenhouse, roof rack, bumpers, grille, lights, interior)
  - hood (pivoted at rear windshield edge)
  - trunk (rear liftgate pivoted at top roofline)
  - door_fl, door_fr, door_rl, door_rr (pivoted at front hinge edges)
  - wheel_fl, wheel_fr, wheel_rl, wheel_rr (pivoted at axle centers for spinning)
  - Material "CarPaint_1" (Summit White) recognized by Volta OS paint colorizer
"""

import json
import math
import struct
import sys
from pathlib import Path


# ── Vector helpers ───────────────────────────────────────────────────────────

def v_sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def v_cross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def v_norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if l < 1e-12:
        return (0.0, 1.0, 0.0)
    return (v[0] / l, v[1] / l, v[2] / l)


# ── Mesh builder per material ────────────────────────────────────────────────

class MeshBuilder:
    def __init__(self, pivot=(0.0, 0.0, 0.0)):
        self.pivot = pivot
        self.prims = {}

    def _p(self, mat):
        if mat not in self.prims:
            self.prims[mat] = {"pos": [], "nrm": [], "idx": []}
        return self.prims[mat]

    def _to_local(self, pt):
        return (pt[0] - self.pivot[0], pt[1] - self.pivot[1], pt[2] - self.pivot[2])

    def add_tri(self, mat, a, b, c, nrm=None):
        p = self._p(mat)
        la, lb, lc = self._to_local(a), self._to_local(b), self._to_local(c)
        if nrm is None:
            n = v_norm(v_cross(v_sub(lb, la), v_sub(lc, la)))
            na = nb = nc = n
        else:
            na, nb, nc = nrm
        base = len(p["pos"])
        p["pos"].extend([la, lb, lc])
        p["nrm"].extend([na, nb, nc])
        p["idx"].extend([base, base + 1, base + 2])

    def add_quad(self, mat, a, b, c, d, nrm=None):
        if nrm is None:
            self.add_tri(mat, a, b, c)
            self.add_tri(mat, a, c, d)
        else:
            na, nb, nc, nd = nrm
            self.add_tri(mat, a, b, c, (na, nb, nc))
            self.add_tri(mat, a, c, d, (na, nc, nd))

    def add_box(self, mat, x0, x1, y0, y1, z0, z1, bevel=0.0):
        if x0 > x1:
            x0, x1 = x1, x0
        if y0 > y1:
            y0, y1 = y1, y0
        if z0 > z1:
            z0, z1 = z1, z0

        b = min(bevel, (x1 - x0) * 0.25, (y1 - y0) * 0.25, (z1 - z0) * 0.25)
        if b <= 1e-5:
            self.add_quad(mat, (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1))
            self.add_quad(mat, (x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0))
            self.add_quad(mat, (x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1))
            self.add_quad(mat, (x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0))
            self.add_quad(mat, (x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0))
            self.add_quad(mat, (x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1))
            return

        def rect_loop(xa, xb, ya, yb, z, r):
            return [
                (xa + r, ya, z), (xb - r, ya, z),
                (xb, ya + r, z), (xb, yb - r, z),
                (xb - r, yb, z), (xa + r, yb, z),
                (xa, yb - r, z), (xa, ya + r, z),
            ]

        r0 = rect_loop(x0 + b, x1 - b, y0 + b, y1 - b, z0, b * 0.5)
        r1 = rect_loop(x0, x1, y0, y1, z0 + b, b)
        r2 = rect_loop(x0, x1, y0, y1, z1 - b, b)
        r3 = rect_loop(x0 + b, x1 - b, y0 + b, y1 - b, z1, b * 0.5)
        self.add_loft(mat, [r0, r1, r2, r3], cap_start=True, cap_end=True)

    def add_loft(self, mat, rings, cap_start=True, cap_end=True):
        n = len(rings[0])
        for r in range(len(rings) - 1):
            a = rings[r]
            b = rings[r + 1]
            for i in range(n):
                j = (i + 1) % n
                self.add_quad(mat, a[i], a[j], b[j], b[i])

        if cap_start:
            ring = rings[0]
            c = (sum(p[0] for p in ring) / n, sum(p[1] for p in ring) / n, sum(p[2] for p in ring) / n)
            for i in range(n):
                j = (i + 1) % n
                self.add_tri(mat, c, ring[j], ring[i])

        if cap_end:
            ring = rings[-1]
            c = (sum(p[0] for p in ring) / n, sum(p[1] for p in ring) / n, sum(p[2] for p in ring) / n)
            for i in range(n):
                j = (i + 1) % n
                self.add_tri(mat, c, ring[i], ring[j])

    def add_cylinder_x(self, mat, x0, x1, cy, cz, radius, segs=32, cap0=True, cap1=True, smooth=True):
        if x0 > x1:
            x0, x1 = x1, x0
        ring0, ring1, nrms = [], [], []
        for i in range(segs):
            th = 2.0 * math.pi * i / segs
            ny, nz = math.cos(th), math.sin(th)
            ring0.append((x0, cy + radius * ny, cz + radius * nz))
            ring1.append((x1, cy + radius * ny, cz + radius * nz))
            nrms.append((0.0, ny, nz))

        for i in range(segs):
            j = (i + 1) % segs
            if smooth:
                self.add_quad(mat, ring0[i], ring1[i], ring1[j], ring0[j],
                              (nrms[i], nrms[i], nrms[j], nrms[j]))
            else:
                self.add_quad(mat, ring0[i], ring1[i], ring1[j], ring0[j])

        if cap0:
            c0 = (x0, cy, cz)
            for i in range(segs):
                j = (i + 1) % segs
                self.add_tri(mat, c0, ring0[i], ring0[j], ((-1, 0, 0),) * 3)
        if cap1:
            c1 = (x1, cy, cz)
            for i in range(segs):
                j = (i + 1) % segs
                self.add_tri(mat, c1, ring1[j], ring1[i], ((1, 0, 0),) * 3)

    def add_torus_tire_x(self, mat, cx, cy, cz, width, r_outer, r_rim, segs=36):
        hw = width * 0.5
        prof = [
            (-hw * 0.90, r_rim),
            (-hw,        r_rim + (r_outer - r_rim) * 0.45),
            (-hw * 0.94, r_outer - 0.028),
            (-hw * 0.78, r_outer),
            ( hw * 0.78, r_outer),
            ( hw * 0.94, r_outer - 0.028),
            ( hw,        r_rim + (r_outer - r_rim) * 0.45),
            ( hw * 0.90, r_rim),
        ]
        pn = []
        for k in range(len(prof)):
            p_prev = prof[max(0, k - 1)]
            p_next = prof[min(len(prof) - 1, k + 1)]
            dx, dr = p_next[0] - p_prev[0], p_next[1] - p_prev[1]
            nx, nr = -dr, dx
            l = math.hypot(nx, nr) or 1.0
            pn.append((nx / l, nr / l))

        rings, ring_nrms = [], []
        for k, (xo, rad) in enumerate(prof):
            ring, rn = [], []
            nx2, nr2 = pn[k]
            for i in range(segs):
                th = 2.0 * math.pi * i / segs
                c, s = math.cos(th), math.sin(th)
                ring.append((cx + xo, cy + rad * c, cz + rad * s))
                rn.append(v_norm((nx2, nr2 * c, nr2 * s)))
            rings.append(ring)
            ring_nrms.append(rn)

        for k in range(len(rings) - 1):
            for i in range(segs):
                j = (i + 1) % segs
                self.add_quad(
                    mat,
                    rings[k][i], rings[k + 1][i], rings[k + 1][j], rings[k][j],
                    (ring_nrms[k][i], ring_nrms[k + 1][i], ring_nrms[k + 1][j], ring_nrms[k][j]),
                )

    def add_extruded_poly_x(self, mat, x0, x1, pts_yz):
        if x0 > x1:
            x0, x1 = x1, x0
        n = len(pts_yz)
        area = sum(pts_yz[i][0] * pts_yz[(i + 1) % n][1] - pts_yz[(i + 1) % n][0] * pts_yz[i][1] for i in range(n))
        if area < 0:
            pts_yz = list(reversed(pts_yz))
        for i in range(n):
            j = (i + 1) % n
            y0, z0 = pts_yz[i]
            y1, z1 = pts_yz[j]
            self.add_quad(mat, (x0, y0, z0), (x1, y0, z0), (x1, y1, z1), (x0, y1, z1))
        cy = sum(p[0] for p in pts_yz) / n
        cz = sum(p[1] for p in pts_yz) / n
        for i in range(n):
            j = (i + 1) % n
            y0, z0 = pts_yz[i]
            y1, z1 = pts_yz[j]
            self.add_tri(mat, (x1, cy, cz), (x1, y1, z1), (x1, y0, z0), ((1, 0, 0),) * 3)
            self.add_tri(mat, (x0, cy, cz), (x0, y0, z0), (x0, y1, z1), ((-1, 0, 0),) * 3)

    def add_slanted_panel_x(self, mat, x0_bot, x0_top, x1_bot, x1_top, y_bot, y_top, z0, z1):
        p000 = (x0_bot, y_bot, z0)
        p100 = (x1_bot, y_bot, z0)
        p110 = (x1_top, y_top, z0)
        p010 = (x0_top, y_top, z0)
        p001 = (x0_bot, y_bot, z1)
        p101 = (x1_bot, y_bot, z1)
        p111 = (x1_top, y_top, z1)
        p011 = (x0_top, y_top, z1)
        if x1_bot < x0_bot:
            p000, p100 = p100, p000
            p010, p110 = p110, p010
            p001, p101 = p101, p001
            p011, p111 = p111, p011
        self.add_quad(mat, p001, p101, p111, p011)
        self.add_quad(mat, p100, p000, p010, p110)
        self.add_quad(mat, p101, p100, p110, p111)
        self.add_quad(mat, p000, p001, p011, p010)
        self.add_quad(mat, p011, p111, p110, p010)
        self.add_quad(mat, p000, p100, p101, p001)


# ── 2007 Chevrolet Tahoe (GMT900) Geometry ───────────────────────────────────

def add_fender_arch(mb, side, z_axle, z_min, z_max, y_bot=0.37, y_top=1.22, x_in=0.92, x_out=0.985, r_arch=0.455, y_axle=0.402):
    """Build a solid fender panel from z_min..z_max with a true semicircular wheel arch cutout!"""
    segs = 20
    # Upper body strip completely above the wheel opening + triangular spandrels down to y_bot
    arch_top = y_axle + r_arch  # ~0.857
    for i in range(segs):
        a0 = math.pi * i / segs
        a1 = math.pi * (i + 1) / segs
        za0 = z_axle + r_arch * math.cos(a0)
        ya0 = max(y_bot, y_axle + r_arch * math.sin(a0))
        za1 = z_axle + r_arch * math.cos(a1)
        ya1 = max(y_bot, y_axle + r_arch * math.sin(a1))

        # Outer fender skin from arch curve up to beltline y_top
        xo = side * x_out
        xi = side * x_in
        if side > 0:
            mb.add_quad("CarPaint_1", (xo, ya0, za0), (xo, ya1, za1), (xo, y_top, za1), (xo, y_top, za0))
            # Inner dark wheel well lip (depth from x_out inward to x_in - 0.22)
            mb.add_quad("TrimBlack", (xo, ya0, za0), (side * 0.68, ya0, za0), (side * 0.68, ya1, za1), (xo, ya1, za1))
            # Top beltline cap
            mb.add_quad("CarPaint_1", (xi, y_top, za0), (xo, y_top, za0), (xo, y_top, za1), (xi, y_top, za1))
        else:
            mb.add_quad("CarPaint_1", (xo, ya1, za1), (xo, ya0, za0), (xo, y_top, za0), (xo, y_top, za1))
            mb.add_quad("TrimBlack", (side * 0.68, ya0, za0), (xo, ya0, za0), (xo, ya1, za1), (side * 0.68, ya1, za1))
            mb.add_quad("CarPaint_1", (xo, y_top, za0), (xi, y_top, za0), (xi, y_top, za1), (xo, y_top, za1))

        # Subtle GMT900 flared wheel-arch brow (outer ring)
        r_fl = r_arch + 0.055
        yf0, zf0 = max(y_bot, y_axle + r_fl * math.sin(a0)), z_axle + r_fl * math.cos(a0)
        yf1, zf1 = max(y_bot, y_axle + r_fl * math.sin(a1)), z_axle + r_fl * math.cos(a1)
        xfl = side * (x_out + 0.025)
        if side > 0:
            mb.add_quad("CarPaint_1", (xfl, ya0, za0), (xfl, ya1, za1), (xfl, yf1, zf1), (xfl, yf0, zf0))
            mb.add_quad("CarPaint_1", (xo, yf0, zf0), (xfl, yf0, zf0), (xfl, yf1, zf1), (xo, yf1, zf1))
        else:
            mb.add_quad("CarPaint_1", (xfl, ya1, za1), (xfl, ya0, za0), (xfl, yf0, zf0), (xfl, yf1, zf1))
            mb.add_quad("CarPaint_1", (xfl, yf0, zf0), (xo, yf0, zf0), (xo, yf1, zf1), (xfl, yf1, zf1))

    # Solid lower corner pieces in front of and behind the arch opening
    z_a_front = z_axle + r_arch
    z_a_rear = z_axle - r_arch
    if z_max > z_a_front:
        mb.add_box("CarPaint_1", side * x_in, side * x_out, y_bot, y_top, z_a_front, z_max, bevel=0.015)
    if z_a_rear > z_min:
        mb.add_box("CarPaint_1", side * x_in, side * x_out, y_bot, y_top, z_min, z_a_rear, bevel=0.015)
    # Dark inner wheel well bulkhead (so you never see daylight through the wheel well!)
    mb.add_box("TrimBlack", side * 0.64, side * 0.69, 0.36, arch_top, z_a_rear - 0.04, z_a_front + 0.04)


def build_tahoe_body():
    mb = MeshBuilder(pivot=(0.0, 0.0, 0.0))

    # ── 1. Central Chassis Tub & Lower Body (narrowed at axles so tires sit in true open arches!) ──
    # Main undercarriage / frame rails (between left & right inner wheel tubs)
    mb.add_box("TrimBlack", -0.66, 0.66, 0.27, 0.42, -2.42, 2.38)
    # Lower cabin floor & sills between axles (z = -1.02..+1.02, recessed slightly for doors)
    mb.add_box("CarPaint_1", -0.94, 0.94, 0.36, 1.22, -1.02, 1.02, bevel=0.02)
    # Engine bay core & upper front fender crowns (above front wheel arches)
    mb.add_box("CarPaint_1", -0.90, 0.90, 0.86, 1.18, 1.00, 2.40, bevel=0.03)
    mb.add_box("TrimBlack", -0.65, 0.65, 0.40, 1.08, 1.02, 2.42)
    # Rear cargo floor & upper rear quarter core (above rear wheel arches)
    mb.add_box("CarPaint_1", -0.92, 0.92, 0.86, 1.22, -2.44, -1.00, bevel=0.03)
    mb.add_box("TrimBlack", -0.65, 0.65, 0.40, 0.92, -2.42, -1.02)

    # ── 2. Sculpted Front & Rear Fender Panels with True Open Semicircular Wheel Arches ──
    for side in (-1.0, 1.0):
        # Front fender (z = 0.96 .. 2.38, axle at 1.473)
        add_fender_arch(mb, side, z_axle=1.473, z_min=0.96, z_max=2.38, y_bot=0.38, y_top=1.18, x_in=0.88, x_out=0.985)
        # Rear quarter fender (z = -2.42 .. -0.98, axle at -1.473)
        add_fender_arch(mb, side, z_axle=-1.473, z_min=-2.42, z_max=-0.98, y_bot=0.38, y_top=1.22, x_in=0.88, x_out=0.985)

    # ── 3. Greenhouse Roof, Pillars, Recessed Dark Cabin Interior & Crisp Outward Glass ──
    # Dark interior cabin core (narrower than glass so windows look genuinely translucent/tinted,
    # and when doors open you see a dark cabin instead of a white block!)
    mb.add_box("InteriorDark", -0.74, 0.74, 0.50, 1.30, 0.58, 1.08, bevel=0.04)          # dashboard
    for sx in (-0.42, 0.42):
        mb.add_box("InteriorDark", sx - 0.21, sx + 0.21, 0.55, 1.58, -0.05, 0.24, bevel=0.05)   # front seats
        mb.add_box("InteriorDark", sx - 0.21, sx + 0.21, 0.55, 1.54, -1.05, -0.76, bevel=0.05)  # 2nd row seats
    mb.add_box("InteriorDark", -0.74, 0.74, 0.55, 1.48, -1.95, -1.62, bevel=0.05)               # 3rd row bench
    mb.add_box("InteriorDark", -0.80, 0.80, 1.22, 1.82, -2.25, 0.68)                            # dark cabin backdrop

    # Summit White SUV Roof Cap (long flat GMT900 roofline from windshield header z=0.70 to liftgate z=-2.36)
    roof_rings = [
        [(-0.79, 1.82, -2.36), (0.79, 1.82, -2.36), (0.83, 1.85, -2.36), (0.74, 1.91, -2.36), (-0.74, 1.91, -2.36), (-0.83, 1.85, -2.36)],
        [(-0.82, 1.82, -1.20), (0.82, 1.82, -1.20), (0.85, 1.85, -1.20), (0.76, 1.92, -1.20), (-0.76, 1.92, -1.20), (-0.85, 1.85, -1.20)],
        [(-0.82, 1.82,  0.66), (0.82, 1.82,  0.66), (0.85, 1.85,  0.66), (0.75, 1.90,  0.66), (-0.75, 1.90,  0.66), (-0.85, 1.85,  0.66)],
    ]
    mb.add_loft("CarPaint_1", roof_rings, cap_start=True, cap_end=True)

    # Summit White A-pillars (sloping from cowl z=1.18 to roof header z=0.68)
    for side in (-1.0, 1.0):
        # Slanted A-pillar beams
        a0 = (side * 0.91, 1.21, 1.18)
        a1 = (side * 0.96, 1.21, 1.13)
        a2 = (side * 0.85, 1.86, 0.65)
        a3 = (side * 0.80, 1.86, 0.70)
        b0 = (side * 0.84, 1.21, 1.18)
        b1 = (side * 0.89, 1.21, 1.13)
        b2 = (side * 0.78, 1.86, 0.65)
        b3 = (side * 0.73, 1.86, 0.70)
        mb.add_loft("CarPaint_1", [[b0, a0, a1, b1], [b3, a3, a2, b2]], cap_start=True, cap_end=True)

        # Summit White roof side rail above doors & quarter windows
        mb.add_box("CarPaint_1", side * 0.79, side * 0.86, 1.80, 1.89, -2.35, 0.68, bevel=0.015)

        # Classic blacked-out GMT900 C-pillar and D-pillar trim + rear quarter privacy glass
        mb.add_slanted_panel_x("TrimBlack", side * 0.955, side * 0.825, side * 0.985, side * 0.850, 1.22, 1.83, -1.11, -0.97)
        mb.add_slanted_panel_x("Glass_Tinted", side * 0.955, side * 0.825, side * 0.982, side * 0.848, 1.23, 1.82, -2.23, -1.10)
        mb.add_slanted_panel_x("TrimBlack", side * 0.950, side * 0.820, side * 0.985, side * 0.852, 1.22, 1.84, -2.38, -2.22)

    # Sloped Windshield Glass (cleanly proud of cabin interior, framed by dark bezel & A-pillars)
    mb.add_quad("TrimBlack",
                (-0.88, 1.22, 1.175), ( 0.88, 1.22, 1.175),
                ( 0.80, 1.87, 0.685), (-0.80, 1.87, 0.685))
    mb.add_quad("Glass_Windshield",
                (-0.84, 1.25, 1.190), ( 0.84, 1.25, 1.190),
                ( 0.76, 1.84, 0.705), (-0.76, 1.84, 0.705))
    # Windshield cowl & wipers
    mb.add_box("TrimBlack", -0.89, 0.89, 1.19, 1.245, 1.15, 1.23, bevel=0.008)
    mb.add_box("TrimBlack", -0.58, -0.05, 1.25, 1.272, 1.17, 1.205, bevel=0.004)
    mb.add_box("TrimBlack",  0.05,  0.58, 1.25, 1.272, 1.17, 1.205, bevel=0.004)

    # ── 4. Front Bumper, Air Dam, Fog Lights, Split Twin-Port Chevy Grille & Bowtie ──
    mb.add_box("CarPaint_1", -0.97, 0.97, 0.36, 0.62, 2.30, 2.555, bevel=0.045)
    mb.add_box("TrimBlack", -0.90, 0.90, 0.25, 0.38, 2.32, 2.52, bevel=0.02)
    mb.add_box("Chrome", -0.93, 0.93, 0.56, 0.60, 2.48, 2.565, bevel=0.008)
    for sx in (-0.42, 0.42):
        mb.add_box("TrimBlack", sx - 0.045, sx + 0.045, 0.34, 0.41, 2.50, 2.58, bevel=0.01)
    for sx in (-0.73, 0.73):
        mb.add_box("TrimBlack", sx - 0.085, sx + 0.085, 0.40, 0.52, 2.51, 2.565, bevel=0.015)
        mb.add_box("HeadlightLens", sx - 0.055, sx + 0.055, 0.425, 0.495, 2.54, 2.572, bevel=0.015)

    # Front header fascia behind grille & headlights
    mb.add_box("CarPaint_1", -0.96, 0.96, 0.62, 1.10, 2.28, 2.48, bevel=0.03)

    # Signature GMT900 Split Twin-Port Grille (deep black mesh + chrome surround + white crossbar + gold bowtie)
    mb.add_box("Chrome", -0.56, 0.56, 0.63, 1.09, 2.44, 2.535, bevel=0.022)
    mb.add_box("GrilleMesh", -0.515, 0.515, 0.885, 1.05, 2.47, 2.544, bevel=0.006)
    mb.add_box("GrilleMesh", -0.515, 0.515, 0.665, 0.805, 2.47, 2.544, bevel=0.006)
    mb.add_box("CarPaint_1", -0.555, 0.555, 0.805, 0.885, 2.47, 2.556, bevel=0.012)
    # Iconic Gold Chevy Bowtie
    mb.add_box("Chrome", -0.14, 0.14, 0.815, 0.875, 2.545, 2.568, bevel=0.005)
    mb.add_box("ChevyGold", -0.125, 0.125, 0.822, 0.868, 2.555, 2.576, bevel=0.004)
    mb.add_box("ChevyGold", -0.055, 0.055, 0.804, 0.886, 2.555, 2.576, bevel=0.004)

    # GMT900 Dual-Stack Wraparound Headlights + Slim Recessed Amber Side Markers
    for side in (-1.0, 1.0):
        x_in = side * 0.575
        x_out = side * 0.965
        mb.add_box("TrimBlack", x_in, x_out, 0.72, 1.075, 2.34, 2.515, bevel=0.015)
        mb.add_box("HeadlightLens", x_in + side * 0.015, x_out - side * 0.055, 0.90, 1.055, 2.43, 2.534, bevel=0.014)
        mb.add_box("HeadlightLens", x_in + side * 0.015, x_out - side * 0.055, 0.74, 0.88, 2.43, 2.532, bevel=0.014)
        # Slim amber side-marker strip tucked flush into outer headlight housing
        mb.add_box("AmberLens", x_out - side * 0.052, x_out + side * 0.004, 0.75, 1.045, 2.33, 2.522, bevel=0.01)

    # ── 5. Rear Bumper, Hitch Receiver, Exhaust & Vertical Pillar Taillights ──
    mb.add_box("CarPaint_1", -0.97, 0.97, 0.36, 0.58, -2.555, -2.32, bevel=0.04)
    mb.add_box("TrimBlack", -0.82, 0.82, 0.54, 0.60, -2.56, -2.42, bevel=0.012)
    mb.add_box("TrimBlack", -0.08, 0.08, 0.28, 0.38, -2.56, -2.40, bevel=0.01)
    mb.add_cylinder_x("Chrome", -0.72, -0.60, 0.30, -2.43, 0.042, segs=16)

    for side in (-1.0, 1.0):
        x_in = side * 0.76
        x_out = side * 0.965
        mb.add_box("TaillightRed", x_in, x_out, 0.62, 1.24, -2.50, -2.28, bevel=0.024)
        mb.add_box("HeadlightLens", x_in + side * 0.02, x_out - side * 0.03, 0.83, 0.92, -2.51, -2.42, bevel=0.008)

    # ── 6. Running Boards & Lower Chrome Molding ──
    for side in (-1.0, 1.0):
        mb.add_box("TrimBlack", side * 0.88, side * 1.055, 0.25, 0.315, -0.96, 0.96, bevel=0.014)
        mb.add_box("Chrome", side * 1.03, side * 1.062, 0.265, 0.30, -0.94, 0.94, bevel=0.007)

    # ── 7. Roof Luggage Rack (Rails + Crossbars) & Antenna ──
    for side in (-1.0, 1.0):
        mb.add_box("TrimBlack", side * 0.67, side * 0.73, 1.91, 1.965, -2.18, 0.45, bevel=0.012)
        mb.add_box("Chrome", side * 0.685, side * 0.715, 1.935, 1.968, -2.05, 0.32, bevel=0.006)
        for zs in (-2.12, -0.85, 0.38):
            mb.add_box("TrimBlack", side * 0.66, side * 0.74, 1.88, 1.94, zs - 0.06, zs + 0.06, bevel=0.01)
    for zc in (-1.75, -0.45):
        mb.add_box("TrimBlack", -0.68, 0.68, 1.925, 1.955, zc - 0.035, zc + 0.035, bevel=0.008)
    mb.add_box("TrimBlack", -0.04, 0.04, 1.90, 1.96, 0.50, 0.62, bevel=0.015)

    return mb


def build_hood():
    """Front hood pivoted at rear windshield/cowl edge."""
    pivot = (0.0, 1.22, 1.18)
    mb = MeshBuilder(pivot=pivot)

    def hood_ring(z, hw, y_edge, y_mid):
        return [
            (-hw,         y_edge - 0.03, z),
            ( hw,         y_edge - 0.03, z),
            ( hw,         y_edge,        z),
            ( hw * 0.55,  y_mid,         z),
            ( 0.0,        y_mid + 0.020, z),
            (-hw * 0.55,  y_mid,         z),
            (-hw,         y_edge,        z),
        ]

    rings = [
        hood_ring(1.18, 0.88, 1.22, 1.26),
        hood_ring(1.65, 0.87, 1.19, 1.24),
        hood_ring(2.15, 0.84, 1.15, 1.19),
        hood_ring(2.47, 0.78, 1.09, 1.12),
    ]
    mb.add_loft("CarPaint_1", rings, cap_start=True, cap_end=True)
    return mb


def build_trunk():
    """Rear liftgate pivoted at top rear roofline with proud tinted rear window + CHMSL spoiler."""
    pivot = (0.0, 1.86, -2.35)
    mb = MeshBuilder(pivot=pivot)
    # Lower painted tailgate panel (y=0.60..1.25)
    mb.add_box("CarPaint_1", -0.75, 0.75, 0.60, 1.25, -2.495, -2.39, bevel=0.025)
    # Upper liftgate painted surround + rear glass proud at z=-2.48..-2.42
    mb.add_box("CarPaint_1", -0.75, 0.75, 1.79, 1.86, -2.46, -2.34, bevel=0.018)
    mb.add_quad("TrimBlack",
                ( 0.75, 1.24, -2.482), (-0.75, 1.24, -2.482),
                (-0.73, 1.81, -2.432), ( 0.73, 1.81, -2.432))
    mb.add_quad("Glass_Tinted",
                ( 0.69, 1.27, -2.495), (-0.69, 1.27, -2.495),
                (-0.67, 1.78, -2.448), ( 0.67, 1.78, -2.448))
    # Top CHMSL 3rd brake light spoiler
    mb.add_box("CarPaint_1", -0.74, 0.74, 1.83, 1.88, -2.51, -2.36, bevel=0.018)
    mb.add_box("TaillightRed", -0.22, 0.22, 1.84, 1.87, -2.52, -2.49, bevel=0.006)
    # Chrome rear liftgate handle trim + gold Chevy bowtie + license plate recess + rear wiper
    mb.add_box("Chrome", -0.30, 0.30, 0.99, 1.045, -2.52, -2.48, bevel=0.008)
    mb.add_box("ChevyGold", -0.09, 0.09, 1.07, 1.12, -2.515, -2.49, bevel=0.004)
    mb.add_box("TrimBlack", -0.18, 0.18, 0.76, 0.96, -2.502, -2.485, bevel=0.005)
    mb.add_box("TrimBlack", -0.24, 0.02, 1.28, 1.305, -2.512, -2.485, bevel=0.004)
    return mb


def build_door(side, is_front):
    """Side doors with proper front-edge hinge pivots, glass, chrome handle, trim molding & mirror."""
    if is_front:
        z_front, z_rear = 0.94, -0.06
    else:
        z_front, z_rear = -0.09, -0.97

    pivot = (side * 0.985, 0.85, z_front)
    mb = MeshBuilder(pivot=pivot)

    # Lower painted door skin + lower chrome Tahoe body molding
    mb.add_box("CarPaint_1", side * 0.945, side * 0.998, 0.38, 1.235, z_rear, z_front, bevel=0.015)
    mb.add_box("Chrome", side * 0.992, side * 1.012, 0.59, 0.625, z_rear + 0.02, z_front - 0.02, bevel=0.004)

    # Side window glass with tumblehome (proud of dark cabin core)
    mb.add_slanted_panel_x(
        "Glass_Tinted" if not is_front else "Glass_FrontSide",
        side * 0.955, side * 0.828,
        side * 0.985, side * 0.852,
        1.24, 1.81, z_rear + 0.04, z_front - (0.22 if is_front else 0.04),
    )
    # Black B-pillar vertical trim on door edge
    if is_front:
        mb.add_slanted_panel_x("TrimBlack", side * 0.955, side * 0.828, side * 0.990, side * 0.856, 1.23, 1.83, z_rear, z_rear + 0.05)
    else:
        mb.add_slanted_panel_x("TrimBlack", side * 0.955, side * 0.828, side * 0.990, side * 0.856, 1.23, 1.83, z_front - 0.05, z_front)

    # Chrome Tahoe pull door handle
    zh = z_rear + 0.16
    mb.add_box("Chrome", side * 0.995, side * 1.032, 1.06, 1.11, zh - 0.08, zh + 0.08, bevel=0.01)

    # Color-matched Tahoe side mirror on front doors
    if is_front:
        mb.add_box("TrimBlack", side * 0.96, side * 1.07, 1.22, 1.29, 0.72, 0.82, bevel=0.012)
        mb.add_box("CarPaint_1", side * 1.03, side * 1.22, 1.23, 1.40, 0.67, 0.84, bevel=0.025)
        mb.add_box("TrimBlack", side * 1.04, side * 1.20, 1.24, 1.38, 0.65, 0.69, bevel=0.008)

    return mb


def build_wheel(side, z_axle):
    """OEM 17-inch 2007 Tahoe 5-spoke satin alloy wheel + P265/70R17 tire + brake rotor."""
    pivot = (side * 0.860, 0.402, z_axle)
    mb = MeshBuilder(pivot=pivot)
    cx, cy, cz = pivot

    # P265/70R17 tire: outer radius 0.402 m (~31.6" OD), 17" rim radius 0.222 m, beefy sidewall
    mb.add_torus_tire_x("TireRubber", cx, cy, cz, width=0.265, r_outer=0.402, r_rim=0.222, segs=36)

    # Inner dark barrel & outer 17" satin alloy lip
    mb.add_cylinder_x("TrimBlack", cx - 0.115, cx + 0.115, cy, cz, 0.220, segs=32, cap0=True, cap1=True)
    x_face = cx + side * 0.112
    mb.add_cylinder_x("AlloySilver", x_face - side * 0.022, x_face + side * 0.010, cy, cz, 0.228, segs=32, cap0=False, cap1=False)

    # Brake rotor & caliper recessed inside wheel
    x_rot = cx + side * 0.01
    mb.add_cylinder_x("BrakeRotor", x_rot - 0.016, x_rot + 0.016, cy, cz, 0.155, segs=24)
    mb.add_box("BrakeCaliper", x_rot - 0.028, x_rot + 0.028, cy - 0.055, cy + 0.07, cz + 0.09, cz + 0.17, bevel=0.01)

    # Center hub cap + Chevy gold center emblem
    mb.add_cylinder_x("AlloySilver", x_face - side * 0.030, x_face + side * 0.016, cy, cz, 0.064, segs=20)
    mb.add_cylinder_x("ChevyGold", x_face + side * 0.012, x_face + side * 0.022, cy, cz, 0.024, segs=16)

    # 5 classic chunky GMT900 17" satin aluminum spokes
    for k in range(5):
        ang = 2.0 * math.pi * k / 5.0
        ca, sa = math.cos(ang), math.sin(ang)
        ta, tb = -sa, ca
        r0, r1 = 0.052, 0.220
        hw0, hw1 = 0.036, 0.048
        xa = x_face - side * 0.024
        xb = x_face + side * 0.014
        pts = [
            (cy + r0 * ca - hw0 * ta, cz + r0 * sa - hw0 * tb),
            (cy + r0 * ca + hw0 * ta, cz + r0 * sa + hw0 * tb),
            (cy + r1 * ca + hw1 * ta, cz + r1 * sa + hw1 * tb),
            (cy + r1 * ca - hw1 * ta, cz + r1 * sa - hw1 * tb),
        ]
        mb.add_extruded_poly_x("AlloySilver", xa, xb, pts)

    return mb


# ── PBR Material Definitions ─────────────────────────────────────────────────

MATERIALS = [
    ("CarPaint_1",       [0.95, 0.96, 0.94, 1.0], 0.08, 0.18, "OPAQUE", None),
    ("Glass_Tinted",     [0.04, 0.05, 0.07, 0.92], 0.15, 0.06, "BLEND",  None),
    ("Glass_FrontSide",  [0.07, 0.09, 0.12, 0.84], 0.15, 0.06, "BLEND",  None),
    ("Glass_Windshield", [0.08, 0.11, 0.15, 0.78], 0.15, 0.06, "BLEND",  None),
    ("Chrome",           [0.86, 0.88, 0.90, 1.0], 0.94, 0.14, "OPAQUE", None),
    ("AlloySilver",      [0.78, 0.80, 0.82, 1.0], 0.82, 0.26, "OPAQUE", None),
    ("ChevyGold",        [0.82, 0.63, 0.18, 1.0], 0.72, 0.24, "OPAQUE", None),
    ("GrilleMesh",       [0.03, 0.035, 0.04, 1.0], 0.10, 0.78, "OPAQUE", None),
    ("TrimBlack",        [0.08, 0.09, 0.10, 1.0], 0.05, 0.68, "OPAQUE", None),
    ("TireRubber",       [0.065, 0.07, 0.075, 1.0], 0.00, 0.90, "OPAQUE", None),
    ("BrakeRotor",       [0.52, 0.54, 0.56, 1.0], 0.80, 0.38, "OPAQUE", None),
    ("BrakeCaliper",     [0.24, 0.26, 0.28, 1.0], 0.40, 0.55, "OPAQUE", None),
    ("HeadlightLens",    [0.95, 0.97, 1.00, 1.0], 0.10, 0.08, "OPAQUE", [0.35, 0.38, 0.42]),
    ("AmberLens",        [0.88, 0.44, 0.03, 1.0], 0.05, 0.15, "OPAQUE", [0.22, 0.09, 0.00]),
    ("TaillightRed",     [0.68, 0.05, 0.06, 1.0], 0.05, 0.14, "OPAQUE", [0.25, 0.01, 0.01]),
    ("InteriorDark",     [0.06, 0.065, 0.075, 1.0], 0.00, 0.88, "OPAQUE", None),
]


# ── glTF 2.0 Binary (.glb) Writer ────────────────────────────────────────────

def export_glb(parts: list[tuple[str, MeshBuilder]], out_path: Path):
    mat_idx = {m[0]: i for i, m in enumerate(MATERIALS)}
    gltf_mats = []
    for name, rgba, metal, rough, alpha_mode, emissive in MATERIALS:
        m = {
            "name": name,
            "pbrMetallicRoughness": {
                "baseColorFactor": rgba,
                "metallicFactor": metal,
                "roughnessFactor": rough,
            },
            "doubleSided": alpha_mode == "BLEND",
        }
        if alpha_mode != "OPAQUE":
            m["alphaMode"] = alpha_mode
        if emissive:
            m["emissiveFactor"] = emissive
        gltf_mats.append(m)

    bin_buf = bytearray()
    buffer_views = []
    accessors = []
    meshes = []
    nodes = []

    def append_bytes(data: bytes, target: int) -> int:
        while len(bin_buf) % 4:
            bin_buf.append(0)
        offset = len(bin_buf)
        bin_buf.extend(data)
        bv_idx = len(buffer_views)
        buffer_views.append({
            "buffer": 0,
            "byteOffset": offset,
            "byteLength": len(data),
            "target": target,
        })
        return bv_idx

    total_tris = 0
    for node_name, mb in parts:
        gltf_prims = []
        for mat_name, pdata in mb.prims.items():
            pos, nrm, idx = pdata["pos"], pdata["nrm"], pdata["idx"]
            if not idx:
                continue
            total_tris += len(idx) // 3
            xs = [v[0] for v in pos]
            ys = [v[1] for v in pos]
            zs = [v[2] for v in pos]
            p_bv = append_bytes(b"".join(struct.pack("<3f", *v) for v in pos), 34962)
            n_bv = append_bytes(b"".join(struct.pack("<3f", *v) for v in nrm), 34962)
            i_bv = append_bytes(b"".join(struct.pack("<I", i) for i in idx), 34963)

            p_acc = len(accessors)
            accessors.append({
                "bufferView": p_bv, "componentType": 5126, "count": len(pos), "type": "VEC3",
                "min": [min(xs), min(ys), min(zs)], "max": [max(xs), max(ys), max(zs)],
            })
            n_acc = len(accessors)
            accessors.append({"bufferView": n_bv, "componentType": 5126, "count": len(nrm), "type": "VEC3"})
            i_acc = len(accessors)
            accessors.append({"bufferView": i_bv, "componentType": 5125, "count": len(idx), "type": "SCALAR"})

            gltf_prims.append({
                "attributes": {"POSITION": p_acc, "NORMAL": n_acc},
                "indices": i_acc,
                "material": mat_idx[mat_name],
            })

        mesh_idx = len(meshes)
        meshes.append({"name": node_name, "primitives": gltf_prims})
        node_obj = {"name": node_name, "mesh": mesh_idx}
        if any(abs(c) > 1e-6 for c in mb.pivot):
            node_obj["translation"] = [round(c, 5) for c in mb.pivot]
        nodes.append(node_obj)

    while len(bin_buf) % 4:
        bin_buf.append(0)

    gltf = {
        "asset": {"version": "2.0", "generator": "VoltaOS 2007 Tahoe GMT900 Generator"},
        "scene": 0,
        "scenes": [{"name": "Tahoe2007", "nodes": list(range(len(nodes)))}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": gltf_mats,
        "accessors": accessors,
        "bufferViews": buffer_views,
        "buffers": [{"byteLength": len(bin_buf)}],
    }

    js_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(js_bytes) % 4:
        js_bytes += b" "

    total_len = 12 + 8 + len(js_bytes) + 8 + len(bin_buf)
    header = struct.pack("<4sII", b"glTF", 2, total_len)
    js_chunk = struct.pack("<I4s", len(js_bytes), b"JSON") + js_bytes
    bin_chunk = struct.pack("<I4s", len(bin_buf), b"BIN\x00") + bytes(bin_buf)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(header + js_chunk + bin_chunk)
    return total_tris, len(nodes), total_len


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("assets/car3d/tahoe_2007_white.glb")
    parts = [
        ("body",     build_tahoe_body()),
        ("hood",     build_hood()),
        ("trunk",    build_trunk()),
        ("door_fl",  build_door(+1.0, True)),
        ("door_fr",  build_door(-1.0, True)),
        ("door_rl",  build_door(+1.0, False)),
        ("door_rr",  build_door(-1.0, False)),
        ("wheel_fl", build_wheel(+1.0,  1.473)),
        ("wheel_fr", build_wheel(-1.0,  1.473)),
        ("wheel_rl", build_wheel(+1.0, -1.473)),
        ("wheel_rr", build_wheel(-1.0, -1.473)),
    ]
    tris, n_nodes, size = export_glb(parts, out)
    print(f"Generated {out}: {n_nodes} nodes, {tris} triangles, {size / 1024:.1f} KiB")


if __name__ == "__main__":
    main()
