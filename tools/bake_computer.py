#!/usr/bin/env python3
"""Bake assets/Computer.fbx into compact indexed binary assets/computer_mesh.bin."""

import os
import struct
import sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bake_fbx_anim import euler_xyz, parse_fbx

# Material IDs matching MAT in game.luau / scene.wgsl:
# 2 = dropped ceiling (light cool beige/grey retro CRT & tower casing)
# 3 = concrete pillar (mid warm grey mouse/accents)
# 7 = dark steel frame (dark monitor glass, keyboard keys, mousepad, drive bays, cables)
MAT_BY_MODEL = {
    "Cube": 2,
    "Cube.001": 2,
    "Cube.002": 2,
    "Cube.003": 3,
    "Cube.004": 7,
    "Plane": 7,
    "BézierCurve": 7,
    "BézierCurve.001": 7,
    "BézierCurve.002": 7,
}


def resolve_normal(ln_node, pvi_pos: int, vert_idx: int) -> np.ndarray:
    map_t = [ch[1][0] for ch in ln_node[2] if ch[0] == "MappingInformationType"][0]
    ref_t = [ch[1][0] for ch in ln_node[2] if ch[0] == "ReferenceInformationType"][0]
    nrms = [ch[1][0] for ch in ln_node[2] if ch[0] == "Normals"][0]
    idx_list = [ch[1][0] for ch in ln_node[2] if ch[0] == "NormalsIndex"]

    slot = vert_idx if map_t == "ByVertice" else pvi_pos
    if ref_t == "IndexToDirect" and idx_list:
        ni = idx_list[0][slot]
    else:
        ni = slot
    ni = max(0, min(ni, len(nrms) // 3 - 1))
    return np.array([nrms[ni * 3], nrms[ni * 3 + 1], nrms[ni * 3 + 2]], dtype=np.float64)


def bake_computer(fbx_path: str, out_path: str):
    nodes = parse_fbx(fbx_path)
    objs = [n for n in nodes if n[0] == "Objects"][0]
    conns = [n for n in nodes if n[0] == "Connections"][0]
    by_id = {c[1][0]: c for c in objs[2] if c[1] and isinstance(c[1][0], int)}

    geom_to_model = {}
    for cn in conns[2]:
        if cn[1][0] == "OO" and cn[1][1] in by_id and cn[1][2] in by_id:
            if by_id[cn[1][1]][0] == "Geometry" and by_id[cn[1][2]][0] == "Model":
                geom_to_model[cn[1][1]] = cn[1][2]

    raw_tris = []
    all_pts = []

    for gid, mid in sorted(geom_to_model.items(), key=lambda kv: by_id[kv[1]][1][1]):
        g = by_id[gid]
        m = by_id[mid]
        mname = m[1][1].split("\x00")[0]

        t = [0.0, 0.0, 0.0]
        r = [0.0, 0.0, 0.0]
        s = [1.0, 1.0, 1.0]
        for ch in m[2]:
            if ch[0] == "Properties70":
                for p in ch[2]:
                    if p[1][0] == "Lcl Translation":
                        t = [float(x) for x in p[1][4:7]]
                    elif p[1][0] == "Lcl Rotation":
                        r = [float(x) for x in p[1][4:7]]
                    elif p[1][0] == "Lcl Scaling":
                        s = [float(x) for x in p[1][4:7]]

        rs = euler_xyz(r) @ np.diag(s)
        M = np.eye(4)
        M[:3, :3] = rs
        M[:3, 3] = t
        nrm_mat = np.linalg.inv(rs).T

        vs = [ch[1][0] for ch in g[2] if ch[0] == "Vertices"][0]
        pts_raw = np.array([[vs[i], vs[i + 1], vs[i + 2], 1.0] for i in range(0, len(vs), 3)], dtype=np.float64)
        pts_m = (M @ pts_raw.T).T[:, :3] / 100.0
        all_pts.append(pts_m)

        pvi = [ch[1][0] for ch in g[2] if ch[0] == "PolygonVertexIndex"][0]
        ln = [ch for ch in g[2] if ch[0] == "LayerElementNormal"][0]

        base_mat = MAT_BY_MODEL.get(mname, 2)
        poly = []
        for pvi_i, raw_idx in enumerate(pvi):
            vi = -raw_idx - 1 if raw_idx < 0 else raw_idx
            wn = nrm_mat @ resolve_normal(ln, pvi_i, vi)
            nl = np.linalg.norm(wn)
            wn = wn / nl if nl > 1e-8 else np.array([0.0, 1.0, 0.0])
            poly.append((pts_m[vi], wn))
            if raw_idx < 0:
                if len(poly) >= 3:
                    # Determine per-polygon material overrides for CRT glass & keyboard keys
                    fpts = np.array([p[0] for p in poly])
                    fnrm = np.mean([p[1] for p in poly], axis=0)
                    fl = np.linalg.norm(fnrm)
                    if fl > 1e-8:
                        fnrm /= fl
                    tri_mat = base_mat
                    if mname == "Cube":
                        # Recessed front CRT cavity glass faces -Z inside outer bezel
                        if fnrm[2] < -0.5 and fpts[:, 2].mean() > -0.97 and np.max(np.abs(fpts[:, 0])) < 1.02 and fpts[:, 1].min() > -0.65:
                            tri_mat = 7
                    elif mname == "Cube.001":
                        # Raised keycap surface on keyboard
                        if fpts[:, 1].max() > -1.61:
                            tri_mat = 7

                    for k in range(1, len(poly) - 1):
                        raw_tris.append((poly[0], poly[k], poly[k + 1], tri_mat))
                poly = []

    merged = np.vstack(all_pts)
    mn = merged.min(axis=0)
    mx = merged.max(axis=0)
    cx = 0.5 * (mn[0] + mx[0])
    cz = 0.5 * (mn[2] + mx[2])
    y_min = mn[1]

    # Deduplicate (pos, normal) into compact indexed vertex buffer
    verts = []
    vert_map = {}
    tri_indices = []
    tri_mats = []

    def intern(pos_raw, nrm):
        px = float(pos_raw[0] - cx)
        py = float(pos_raw[1] - y_min)
        pz = float(pos_raw[2] - cz)
        nx, ny, nz = float(nrm[0]), float(nrm[1]), float(nrm[2])
        key = (round(px, 5), round(py, 5), round(pz, 5), round(nx, 3), round(ny, 3), round(nz, 3))
        idx = vert_map.get(key)
        if idx is None:
            idx = len(verts)
            vert_map[key] = idx
            verts.append((px, py, pz, nx, ny, nz))
        return idx

    for v0, v1, v2, mat_id in raw_tris:
        i0 = intern(*v0)
        i1 = intern(*v1)
        i2 = intern(*v2)
        tri_indices.append((i0, i1, i2))
        tri_mats.append(mat_id)

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(struct.pack("<II", len(verts), len(tri_indices)))
        for vx, vy, vz, nx, ny, nz in verts:
            f.write(struct.pack("<6f", vx, vy, vz, nx, ny, nz))
        for i0, i1, i2 in tri_indices:
            f.write(struct.pack("<3H", i0, i1, i2))
        f.write(bytes(tri_mats))

    # Print normalized screen cavity position so 7-segment display aligns flush
    scr_cx = -0.01 - cx
    scr_cy = 0.03 - y_min
    scr_fz = -0.962 - cz
    print(f"Baked {out_path}: {len(verts)} verts, {len(tri_indices)} tris, {os.path.getsize(out_path)} bytes")
    print(f"Normalized bounds (m at 1.0x): x=[{mn[0]-cx:.3f},{mx[0]-cx:.3f}] y=[0.000,{mx[1]-y_min:.3f}] z=[{mn[2]-cz:.3f},{mx[2]-cz:.3f}]")
    print(f"Screen center @1.0x: cx={scr_cx:.4f} cy={scr_cy:.4f} frontGlassZ={scr_fz:.4f}")


if __name__ == "__main__":
    bake_computer("/Users/jared/horror/assets/Computer.fbx", "/Users/jared/horror/assets/computer_mesh.bin")
