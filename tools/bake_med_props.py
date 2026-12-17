#!/usr/bin/env python3
"""Bake MeshyAI hospital props into QEM-decimated binaries + 3x2 crisp UV texture atlas.

Reads assets/*.zip containing MeshyAI FBX + PNG textures, builds:
  - assets/med_atlas.jpg   (1152x768, 3x2 tiles of 384x384 with clamp gutters)
  - assets/med_*.bin       (v2: u32 vCount, u32 tCount,
                            vCount * 8f32 (px, py, pz, nx, ny, nz, u, v),
                            tCount * 3u16 indices,
                            tCount * 1u8 emissiveFlag)

Dense Meshy scans (mri, vitals1, vitals2, tower) whose raw UVs are fragmented into
tiny Voronoi charts are unwrapped cleanly into non-overlapping planar charts after
pure geometric QEM, and their 384x384 tile is baked directly from the full-res
original mesh + 2048x2048 PNG via multi-resolution oriented surfel lookup.
"""

import heapq
import math
import os
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets")
SCRATCH = os.path.join(ROOT, "scratch")

# (zip_glob_prefix, out_bin_name, target_tris, atlas_col, atlas_row, em_mode, rebake_uv)
SPECS = [
    ("Meshy_AI_low_poly_hospital_stretcher_", "med_stretcher", 3600, 0, 0, "map", False),
    ("Meshy_AI_Hospital_MRI_Scanner_", "med_mri", 4500, 1, 0, "none", True),
    ("Meshy_AI_Iv_Drip_Stand_", "med_drip", 4000, 2, 0, "none", True),
    ("Meshy_AI_Vital_Signs_Monitor_", "med_vitals1", 6000, 0, 1, "screen", True),
    ("Meshy_AI_Silent_Vigil_", "med_vitals2", 6000, 1, 1, "screen", True),
    ("Meshy_AI_Anesly_ASeries_Tower_Plus_", "med_tower", 5500, 2, 1, "screen", True),
]

QEM_BIN = "/tmp/qem_bake"

TILE_SIZE = 512
GUTTER = 4
ATLAS_COLS = 3
ATLAS_ROWS = 2
ATLAS_W = ATLAS_COLS * TILE_SIZE  # 1536
ATLAS_H = ATLAS_ROWS * TILE_SIZE  # 1024


# ---------------------------------------------------------------------------
# Binary FBX parser (Kaydara FBX 7.x)
# ---------------------------------------------------------------------------
def _read_fbx_prop(data: bytes, pos: int):
    tc = chr(data[pos])
    pos += 1
    if tc == "Y":
        return struct.unpack_from("<h", data, pos)[0], pos + 2
    if tc == "C":
        return bool(data[pos]), pos + 1
    if tc == "I":
        return struct.unpack_from("<i", data, pos)[0], pos + 4
    if tc == "F":
        return struct.unpack_from("<f", data, pos)[0], pos + 4
    if tc == "D":
        return struct.unpack_from("<d", data, pos)[0], pos + 8
    if tc == "L":
        return struct.unpack_from("<q", data, pos)[0], pos + 8
    if tc in ("S", "R"):
        ln = struct.unpack_from("<I", data, pos)[0]
        pos += 4
        raw = data[pos : pos + ln]
        val = raw.decode("utf-8", "replace") if tc == "S" else raw
        return val, pos + ln
    arr_len, enc, comp_len = struct.unpack_from("<III", data, pos)
    pos += 12
    raw = data[pos : pos + comp_len]
    pos += comp_len
    if enc == 1:
        raw = zlib.decompress(raw)
    dt_map = {"f": np.float32, "d": np.float64, "i": np.int32, "l": np.int64, "b": np.uint8, "c": np.uint8}
    arr = np.frombuffer(raw, dtype=dt_map[tc], count=arr_len).copy()
    return arr, pos


def _euler_xyz_mat(rx_deg: float, ry_deg: float, rz_deg: float) -> np.ndarray:
    rx, ry, rz = np.radians([rx_deg, ry_deg, rz_deg])
    cx, sx = math.cos(rx), math.sin(rx)
    cy, sy = math.cos(ry), math.sin(ry)
    cz, sz = math.cos(rz), math.sin(rz)
    mx = np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]], dtype=np.float64)
    my = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]], dtype=np.float64)
    mz = np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]], dtype=np.float64)
    return mz @ my @ mx


def parse_fbx_mesh(fbx_bytes: bytes):
    ver = struct.unpack_from("<I", fbx_bytes, 23)[0]
    hdr_fmt = "<QQQ" if ver >= 7500 else "<III"
    hdr_sz = 25 if ver >= 7500 else 13
    pos = [27]

    geoms = []
    lcl_rot = [0.0, 0.0, 0.0]
    lcl_scale = [1.0, 1.0, 1.0]
    lcl_trans = [0.0, 0.0, 0.0]
    cur_section = None
    cur_geom = None
    cur_uv_layer = None

    def walk(end: int, depth: int = 0):
        nonlocal cur_section, cur_geom, cur_uv_layer, lcl_rot, lcl_scale, lcl_trans
        while pos[0] < end:
            eo, nprops, _ = struct.unpack_from(hdr_fmt, fbx_bytes, pos[0])
            nl = fbx_bytes[pos[0] + hdr_sz - 1]
            if eo == 0:
                pos[0] += hdr_sz
                break
            name = fbx_bytes[pos[0] + hdr_sz : pos[0] + hdr_sz + nl].decode("utf-8", "replace")
            pos[0] += hdr_sz + nl
            props = []
            for _ in range(nprops):
                v, pos[0] = _read_fbx_prop(fbx_bytes, pos[0])
                props.append(v)

            prev_sec, prev_geom, prev_uv = cur_section, cur_geom, cur_uv_layer
            if name == "Geometry":
                cur_section = "Geometry"
                cur_geom = {"verts": None, "pvi": None, "uv": None, "uv_idx": None, "uv_map": "", "uv_ref": ""}
                geoms.append(cur_geom)
            elif name == "Model":
                cur_section = "Model"
            elif name == "LayerElementUV" and cur_geom is not None:
                cur_uv_layer = True
            elif name == "Vertices" and cur_geom is not None:
                cur_geom["verts"] = props[0].reshape(-1, 3).astype(np.float64)
            elif name == "PolygonVertexIndex" and cur_geom is not None:
                cur_geom["pvi"] = props[0].astype(np.int64)
            elif name == "UV" and cur_geom is not None and cur_uv_layer:
                cur_geom["uv"] = props[0].reshape(-1, 2).astype(np.float64)
            elif name == "UVIndex" and cur_geom is not None and cur_uv_layer:
                cur_geom["uv_idx"] = props[0].astype(np.int64)
            elif name == "MappingInformationType" and cur_geom is not None and cur_uv_layer:
                cur_geom["uv_map"] = str(props[0])
            elif name == "ReferenceInformationType" and cur_geom is not None and cur_uv_layer:
                cur_geom["uv_ref"] = str(props[0])
            elif name == "P" and cur_section == "Model" and len(props) >= 7:
                if props[0] == "Lcl Rotation":
                    lcl_rot = [float(props[4]), float(props[5]), float(props[6])]
                elif props[0] == "Lcl Scaling":
                    lcl_scale = [float(props[4]), float(props[5]), float(props[6])]
                elif props[0] == "Lcl Translation":
                    lcl_trans = [float(props[4]), float(props[5]), float(props[6])]

            if pos[0] < eo:
                walk(eo, depth + 1)
            pos[0] = eo
            cur_section, cur_geom, cur_uv_layer = prev_sec, prev_geom, prev_uv

    walk(len(fbx_bytes))

    rot_m = _euler_xyz_mat(*lcl_rot)
    all_pts, all_tris, all_tri_uvs = [], [], []
    v_offset = 0

    for g in geoms:
        if g["verts"] is None or g["pvi"] is None:
            continue
        verts = g["verts"] * np.array(lcl_scale, dtype=np.float64)
        verts = verts @ rot_m.T + np.array(lcl_trans, dtype=np.float64)
        pvi = g["pvi"]
        uv_arr = g["uv"]
        uv_idx = g["uv_idx"]
        uv_map = g["uv_map"]
        uv_ref = g["uv_ref"]

        neg_mask = pvi < 0
        ends = np.flatnonzero(neg_mask)
        starts = np.empty_like(ends)
        starts[0] = 0
        starts[1:] = ends[:-1] + 1
        lens = ends - starts + 1

        if np.all(lens == 3):
            tris = pvi.reshape(-1, 3).copy()
            tris[:, 2] = -tris[:, 2] - 1
            if uv_arr is not None:
                if uv_map == "ByPolygonVertex":
                    if uv_ref == "IndexToDirect" and uv_idx is not None:
                        tri_uvs = uv_arr[uv_idx.reshape(-1, 3)]
                    else:
                        tri_uvs = uv_arr[: len(pvi)].reshape(-1, 3, 2)
                elif uv_map == "ByVertice":
                    if uv_ref == "IndexToDirect" and uv_idx is not None:
                        tri_uvs = uv_arr[uv_idx[tris]]
                    else:
                        tri_uvs = uv_arr[tris]
                else:
                    tri_uvs = np.zeros((len(tris), 3, 2), dtype=np.float64)
            else:
                tri_uvs = np.zeros((len(tris), 3, 2), dtype=np.float64)
        else:
            tris_list, uvs_list = [], []
            for s, e in zip(starts.tolist(), ends.tolist()):
                n_poly = e - s + 1
                poly_vi = [int(pvi[k]) if pvi[k] >= 0 else int(-pvi[k] - 1) for k in range(s, e + 1)]
                if uv_arr is not None:
                    if uv_map == "ByPolygonVertex":
                        if uv_ref == "IndexToDirect" and uv_idx is not None:
                            poly_uv = [uv_arr[int(uv_idx[k])] for k in range(s, e + 1)]
                        else:
                            poly_uv = [uv_arr[k] for k in range(s, e + 1)]
                    elif uv_map == "ByVertice":
                        poly_uv = [uv_arr[int(uv_idx[vi])] if (uv_ref == "IndexToDirect" and uv_idx is not None) else uv_arr[vi] for vi in poly_vi]
                    else:
                        poly_uv = [np.zeros(2)] * n_poly
                else:
                    poly_uv = [np.zeros(2)] * n_poly
                for k in range(1, n_poly - 1):
                    tris_list.append((poly_vi[0], poly_vi[k], poly_vi[k + 1]))
                    uvs_list.append((poly_uv[0], poly_uv[k], poly_uv[k + 1]))
            tris = np.array(tris_list, dtype=np.int64)
            tri_uvs = np.array(uvs_list, dtype=np.float64)

        all_pts.append(verts)
        all_tris.append(tris + v_offset)
        all_tri_uvs.append(tri_uvs)
        v_offset += len(verts)

    pts = np.vstack(all_pts)
    tris = np.vstack(all_tris)
    tri_uvs = np.vstack(all_tri_uvs)

    mn, mx = pts.min(axis=0), pts.max(axis=0)
    span = mx - mn
    scale = 1.90 / max(float(span.max()), 1e-6)
    cx = 0.5 * (mn[0] + mx[0])
    cz = 0.5 * (mn[2] + mx[2])
    pts[:, 0] = (pts[:, 0] - cx) * scale
    pts[:, 1] = (pts[:, 1] - mn[1]) * scale
    pts[:, 2] = (pts[:, 2] - cz) * scale
    return pts, tris, tri_uvs


def _face_normals(pts: np.ndarray, tris: np.ndarray):
    e1 = pts[tris[:, 1]] - pts[tris[:, 0]]
    e2 = pts[tris[:, 2]] - pts[tris[:, 0]]
    cr = np.cross(e1, e2)
    lens = np.linalg.norm(cr, axis=1)
    safe = np.maximum(lens, 1e-12)
    return cr / safe[:, None], 0.5 * lens


def _compute_vertex_lum(pts: np.ndarray, tris: np.ndarray, tri_uvs: np.ndarray,
                        tex_hires: np.ndarray) -> np.ndarray:
    v_lum_sum = np.zeros(len(pts), dtype=np.float64)
    v_lum_cnt = np.zeros(len(pts), dtype=np.float64)
    th, tw, _ = tex_hires.shape
    uv_c = np.clip(tri_uvs, 0.0, 1.0)
    for ci in range(3):
        px = np.clip((uv_c[:, ci, 0] * (tw - 1)).astype(np.int32), 0, tw - 1)
        py = np.clip(((1.0 - uv_c[:, ci, 1]) * (th - 1)).astype(np.int32), 0, th - 1)
        lum = tex_hires[py, px].mean(axis=1) / 255.0
        np.add.at(v_lum_sum, tris[:, ci], lum)
        np.add.at(v_lum_cnt, tris[:, ci], 1.0)
    return (v_lum_sum / np.maximum(v_lum_cnt, 1.0)).astype(np.float32)


def cpp_qem_decimate(pts: np.ndarray, tris: np.ndarray, tri_uvs: np.ndarray,
                     target_tris: int, tex_hires: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Run compiled C++ QEM directly on full-resolution mesh with zero coarse voxel pre-weld."""
    if not os.path.exists(QEM_BIN):
        cpp_src = os.path.join(ROOT, "tools", "qem_bake.cpp")
        subprocess.run(["clang++", "-O3", "-std=c++17", cpp_src, "-o", QEM_BIN], check=True)

    vlum = _compute_vertex_lum(pts, tris, tri_uvs, tex_hires)
    with tempfile.NamedTemporaryFile(suffix=".bin", delete=False) as f_in, \
         tempfile.NamedTemporaryFile(suffix=".bin", delete=False) as f_out:
        in_p, out_p = f_in.name, f_out.name
    try:
        with open(in_p, "wb") as f:
            f.write(struct.pack("<III", len(pts), len(tris), target_tris))
            f.write(pts.astype("<f8").tobytes())
            f.write(tris.astype("<i4").tobytes())
            f.write(vlum.astype("<f4").tobytes())
        subprocess.run([QEM_BIN, in_p, out_p], check=True)
        with open(out_p, "rb") as f:
            ov, ot = struct.unpack("<II", f.read(8))
            out_pts = np.frombuffer(f.read(ov * 3 * 8), dtype="<f8").reshape(ov, 3).copy()
            out_tris = np.frombuffer(f.read(ot * 3 * 4), dtype="<i4").reshape(ot, 3).astype(np.int64).copy()
        return out_pts, out_tris
    finally:
        for p in (in_p, out_p):
            if os.path.exists(p):
                os.unlink(p)


def weld_high_res(pts: np.ndarray, tris: np.ndarray, tri_uvs: np.ndarray,
                  tex_hires: np.ndarray | None = None):
    n_tris = len(tris)
    mn = pts.min(axis=0)
    span = max(float((pts.max(axis=0) - mn).max()), 1e-6)

    if n_tris > 1_800_000:
        grid = 155
    elif n_tris > 600_000:
        grid = 200
    elif n_tris > 45_000:
        grid = 225
    else:
        grid = 2000

    fn_orig, area_orig = _face_normals(pts, tris)
    valid_orig = area_orig > 1e-10
    tris = tris[valid_orig]
    tri_uvs = tri_uvs[valid_orig]
    fn_orig = fn_orig[valid_orig]

    q = np.floor(((pts - mn) / span) * (grid - 1) + 0.5).astype(np.int64)
    B = grid + 4
    keys = q[:, 0] * (B * B) + q[:, 1] * B + q[:, 2]

    # Never weld dark screen vertices into bright white bezel vertices during pre-weld!
    if tex_hires is not None and n_tris > 45_000:
        v_lum_sum = np.zeros(len(pts), dtype=np.float64)
        v_lum_cnt = np.zeros(len(pts), dtype=np.float64)
        th, tw, _ = tex_hires.shape
        uv_c = np.clip(tri_uvs, 0.0, 1.0)
        for ci in range(3):
            px = np.clip((uv_c[:, ci, 0] * (tw - 1)).astype(np.int32), 0, tw - 1)
            py = np.clip(((1.0 - uv_c[:, ci, 1]) * (th - 1)).astype(np.int32), 0, th - 1)
            lum = tex_hires[py, px].mean(axis=1) / 255.0
            np.add.at(v_lum_sum, tris[:, ci], lum)
            np.add.at(v_lum_cnt, tris[:, ci], 1.0)
        v_lum = v_lum_sum / np.maximum(v_lum_cnt, 1.0)
        # Split into 4 brightness bands (dark glass vs grey vs bright white)
        lum_bin = np.clip(np.floor(v_lum * 3.99).astype(np.int64), 0, 3)
        keys = keys * 4 + lum_bin

    _, uniq_idx, inv = np.unique(keys, return_index=True, return_inverse=True)

    n_v = len(uniq_idx)
    new_pts = np.zeros((n_v, 3), dtype=np.float64)
    counts = np.bincount(inv, minlength=n_v).astype(np.float64)
    for ax in range(3):
        new_pts[:, ax] = np.bincount(inv, weights=pts[:, ax], minlength=n_v) / counts

    remapped = inv[tris]
    nondeg = (
        (remapped[:, 0] != remapped[:, 1])
        & (remapped[:, 1] != remapped[:, 2])
        & (remapped[:, 0] != remapped[:, 2])
    )
    remapped = remapped[nondeg]
    tri_uvs = tri_uvs[nondeg]
    fn_orig = fn_orig[nondeg]

    fn_new, area_new = _face_normals(new_pts, remapped)
    dots = np.sum(fn_new * fn_orig, axis=1)
    keep = (area_new > 1e-10) & (dots > -0.15)
    remapped = remapped[keep]
    tri_uvs = tri_uvs[keep]

    used, clean_inv = np.unique(remapped.ravel(), return_inverse=True)
    if tex_hires is not None and n_tris > 45_000:
        clean_v_lum = v_lum[uniq_idx][used]
    else:
        clean_v_lum = None
    return new_pts[used], clean_inv.reshape(-1, 3), tri_uvs, clean_v_lum


def qem_decimate(pts: np.ndarray, tris: np.ndarray, tri_uvs: np.ndarray, target_tris: int,
                 keep_uvs: bool, v_lum: np.ndarray | None = None):
    """Garland-Heckbert QEM edge collapse with optional high-contrast boundary preservation."""
    n_t = len(tris)
    if n_t <= target_tris:
        return pts, tris, tri_uvs

    pts = pts.copy()
    tris = tris.copy()
    tri_uvs = tri_uvs.copy()
    n_v = len(pts)

    fn, area = _face_normals(pts, tris)
    Q = np.zeros((n_v, 4, 4), dtype=np.float64)

    p0 = pts[tris[:, 0]]
    d = -np.sum(fn * p0, axis=1)
    planes = np.column_stack([fn, d])
    K = np.einsum("ti,tj->tij", planes, planes) * area[:, None, None]
    for c in range(3):
        np.add.at(Q, tris[:, c], K)

    v2t = [set() for _ in range(n_v)]
    edge_tris = {}
    for t_id in range(n_t):
        a, b, c = int(tris[t_id, 0]), int(tris[t_id, 1]), int(tris[t_id, 2])
        v2t[a].add(t_id)
        v2t[b].add(t_id)
        v2t[c].add(t_id)
        for u, v in ((a, b), (b, c), (c, a)):
            e = (u, v) if u < v else (v, u)
            edge_tris[e] = edge_tris.get(e, 0) + 1

    for (u, v), cnt in edge_tris.items():
        if cnt == 1:
            for t_id in v2t[u]:
                if t_id in v2t[v]:
                    ev = pts[v] - pts[u]
                    bn = np.cross(ev, fn[t_id])
                    bl = float(np.linalg.norm(bn))
                    if bl > 1e-10:
                        bn /= bl
                        bd = -float(np.dot(bn, pts[u]))
                        bp = np.array([bn[0], bn[1], bn[2], bd], dtype=np.float64)
                        elen = float(np.linalg.norm(ev))
                        bK = np.outer(bp, bp) * (elen * 2.5)
                        Q[u] += bK
                        Q[v] += bK
                    break

    t_alive = np.ones(n_t, dtype=bool)
    v_alive = np.ones(n_v, dtype=bool)
    v_ver = np.zeros(n_v, dtype=np.int32)
    live_tris = n_t

    def eval_collapse(u: int, v: int):
        pu, pv = pts[u], pts[v]
        pm = 0.5 * (pu + pv)
        Qsum = Q[u] + Q[v]
        best_c, best_m, best_p = 1e30, 2, pm
        for mode, p in ((0, pu), (1, pv), (2, pm)):
            ph = np.array([p[0], p[1], p[2], 1.0], dtype=np.float64)
            c = max(0.0, float(ph @ Qsum @ ph))
            if c < best_c:
                best_c, best_m, best_p = c, mode, p
        if v_lum is not None:
            dl = abs(float(v_lum[u] - v_lum[v]))
            if dl > 0.25:
                best_c += dl * 0.02
        elen = float(np.linalg.norm(pv - pu))
        best_c += elen * elen * 1e-5
        return best_c, best_m, best_p

    def is_valid_collapse(u: int, v: int, new_p: np.ndarray) -> bool:
        if float(np.linalg.norm(pts[v] - pts[u])) > 0.25:
            return False
        shared = v2t[u] & v2t[v]
        for t_id in v2t[u] | v2t[v]:
            if t_id in shared or not t_alive[t_id]:
                continue
            a, b, c = int(tris[t_id, 0]), int(tris[t_id, 1]), int(tris[t_id, 2])
            p0 = new_p if (a == u or a == v) else pts[a]
            p1 = new_p if (b == u or b == v) else pts[b]
            p2 = new_p if (c == u or c == v) else pts[c]
            cr = np.cross(p1 - p0, p2 - p0)
            ln = float(np.linalg.norm(cr))
            if ln < 1e-9:
                return False
            if float(np.dot(cr / ln, fn[t_id])) < 0.45:
                return False
        return True

    heap = []
    for u, v in edge_tris.keys():
        cost, _, _ = eval_collapse(u, v)
        heapq.heappush(heap, (cost, 0, 0, u, v))

    while live_tris > target_tris and heap:
        cost, vu, vv, u, v = heapq.heappop(heap)
        if not v_alive[u] or not v_alive[v] or v_ver[u] != vu or v_ver[v] != vv:
            continue

        cur_cost, mode, new_p = eval_collapse(u, v)
        if not is_valid_collapse(u, v, new_p):
            continue

        shared = [t_id for t_id in (v2t[u] & v2t[v]) if t_alive[t_id]]
        if not shared:
            continue

        target_uv = shared_uv_u = shared_uv_v = None
        if keep_uvs:
            st = shared[0]
            sc = tris[st]
            for ci in range(3):
                if sc[ci] == u:
                    shared_uv_u = tri_uvs[st, ci].copy()
                elif sc[ci] == v:
                    shared_uv_v = tri_uvs[st, ci].copy()
            if shared_uv_u is not None and shared_uv_v is not None:
                if mode == 0:
                    target_uv = shared_uv_u
                elif mode == 1:
                    target_uv = shared_uv_v
                else:
                    target_uv = 0.5 * (shared_uv_u + shared_uv_v)

        for t_id in shared:
            if t_alive[t_id]:
                t_alive[t_id] = False
                live_tris -= 1
                a, b, c = int(tris[t_id, 0]), int(tris[t_id, 1]), int(tris[t_id, 2])
                v2t[a].discard(t_id)
                v2t[b].discard(t_id)
                v2t[c].discard(t_id)

        pts[v] = new_p
        Q[v] = Q[v] + Q[u]
        if v_lum is not None and mode == 0:
            v_lum[v] = v_lum[u]
        elif v_lum is not None and mode == 2:
            v_lum[v] = 0.5 * (v_lum[v] + v_lum[u])
        v_alive[u] = False
        v_ver[v] += 1

        for t_id in list(v2t[u]):
            if not t_alive[t_id]:
                continue
            for ci in range(3):
                if tris[t_id, ci] == u:
                    tris[t_id, ci] = v
                    if target_uv is not None and shared_uv_u is not None:
                        if float(np.linalg.norm(tri_uvs[t_id, ci] - shared_uv_u)) < 0.08:
                            tri_uvs[t_id, ci] = target_uv
            v2t[v].add(t_id)

        if target_uv is not None and shared_uv_v is not None:
            for t_id in v2t[v]:
                if t_alive[t_id]:
                    for ci in range(3):
                        if tris[t_id, ci] == v:
                            if float(np.linalg.norm(tri_uvs[t_id, ci] - shared_uv_v)) < 0.08:
                                tri_uvs[t_id, ci] = target_uv

        v2t[u].clear()

        neighbors = set()
        for t_id in list(v2t[v]):
            if not t_alive[t_id]:
                continue
            a, b, c = int(tris[t_id, 0]), int(tris[t_id, 1]), int(tris[t_id, 2])
            if a == b or b == c or c == a:
                t_alive[t_id] = False
                live_tris -= 1
                v2t[a].discard(t_id)
                v2t[b].discard(t_id)
                v2t[c].discard(t_id)
                continue
            cr = np.cross(pts[b] - pts[a], pts[c] - pts[a])
            ln = float(np.linalg.norm(cr))
            if ln > 1e-12:
                fn[t_id] = cr / ln
            for nb in (a, b, c):
                if nb != v:
                    neighbors.add(nb)

        for nb in neighbors:
            if not v_alive[nb]:
                continue
            uu, vv_ = (v, nb) if v < nb else (nb, v)
            c_new, _, _ = eval_collapse(uu, vv_)
            heapq.heappush(heap, (c_new, int(v_ver[uu]), int(v_ver[vv_]), uu, vv_))

    kept = np.flatnonzero(t_alive)
    out_tris = tris[kept]
    out_uvs = tri_uvs[kept]
    used, clean_inv = np.unique(out_tris.ravel(), return_inverse=True)
    return pts[used], clean_inv.reshape(-1, 3), out_uvs


# ---------------------------------------------------------------------------
# Clean Planar-Chart UV Unwrap + Multi-Res Oriented Surfel Texel Re-Baking
# ---------------------------------------------------------------------------
def _dominant_dir_6(normals: np.ndarray) -> np.ndarray:
    """0:+X, 1:-X, 2:+Y, 3:-Y, 4:+Z, 5:-Z."""
    ax = np.argmax(np.abs(normals), axis=1)
    neg = (normals[np.arange(len(normals)), ax] < 0).astype(np.int32)
    return ax.astype(np.int32) * 2 + neg


def _project_2d(pts3: np.ndarray, dom: int) -> np.ndarray:
    if dom in (0, 1):
        return pts3[:, [2, 1]]
    if dom in (2, 3):
        return pts3[:, [0, 2]]
    return pts3[:, [0, 1]]


def unwrap_and_rebake_tile(
    dec_pts: np.ndarray,
    dec_tris: np.ndarray,
    raw_pts: np.ndarray,
    raw_tris: np.ndarray,
    raw_uvs: np.ndarray,
    raw_tex_hires: np.ndarray,
) -> tuple[np.ndarray, np.ndarray]:
    """Flood-fill contiguous planar charts on decimated mesh, pack into 378x378, bake from hi-res raw surfels."""
    inner = TILE_SIZE - 2 * GUTTER  # 378
    fn, area = _face_normals(dec_pts, dec_tris)
    dom = _dominant_dir_6(fn)
    n_t = len(dec_tris)

    # Edge -> triangle adjacency for flood fill
    e2t = {}
    for t_id in range(n_t):
        a, b, c = int(dec_tris[t_id, 0]), int(dec_tris[t_id, 1]), int(dec_tris[t_id, 2])
        for u, v in ((a, b), (b, c), (c, a)):
            e = (u, v) if u < v else (v, u)
            e2t.setdefault(e, []).append(t_id)

    adj = [[] for _ in range(n_t)]
    for tlist in e2t.values():
        if len(tlist) >= 2:
            for ti in tlist:
                for tj in tlist:
                    if ti != tj:
                        adj[ti].append(tj)

    visited = np.zeros(n_t, dtype=bool)
    charts = []  # list of (t_ids, dom_id, proj_2d_coords, bmin, bspan, px_scale_weight)
    for seed in range(n_t):
        if visited[seed]:
            continue
        d0 = int(dom[seed])
        n0 = fn[seed]
        visited[seed] = True
        stack = [seed]
        comp = [seed]
        while stack:
            cur = stack.pop()
            for nb in adj[cur]:
                if not visited[nb] and int(dom[nb]) == d0 and float(np.dot(fn[nb], fn[cur])) > 0.65 and float(np.dot(fn[nb], n0)) > 0.12:
                    visited[nb] = True
                    stack.append(nb)
                    comp.append(nb)
        comp_arr = np.array(comp, dtype=np.int64)
        p3 = dec_pts[dec_tris[comp_arr]]  # (k, 3, 3)
        uv2 = _project_2d(p3.reshape(-1, 3), d0).reshape(-1, 3, 2)
        mn2 = uv2.reshape(-1, 2).min(axis=0)
        mx2 = uv2.reshape(-1, 2).max(axis=0)
        span2 = np.maximum(mx2 - mn2, 1e-4)
        # Boost large flat screen/panel charts strongly while shrinking tiny noise shards
        flatness = float(np.mean(fn[comp_arr] @ n0))
        c_area = float(area[comp_arr].sum())
        if flatness > 0.94 and c_area > 0.035:
            w_boost = 3.2
        elif flatness > 0.90 and c_area > 0.008:
            w_boost = 1.6
        elif c_area < 0.0012:
            w_boost = 0.55
        else:
            w_boost = 1.0
        charts.append((comp_arr, uv2 - mn2[None, None, :], span2 * w_boost, w_boost))

    # Pack charts into [0..inner] x [0..inner] using shelf skyline + binary search pixel scale
    pad = 2
    sorted_idx = sorted(range(len(charts)), key=lambda i: -charts[i][2][1])

    def try_pack(px_per_m: float):
        placements = [None] * len(charts)
        x, y, row_h = pad, pad, 0
        for ci in sorted_idx:
            span2 = charts[ci][2]
            pw = max(2, int(math.ceil(float(span2[0]) * px_per_m)))
            ph = max(2, int(math.ceil(float(span2[1]) * px_per_m)))
            if pw + 2 * pad > inner or ph + 2 * pad > inner:
                return None
            if x + pw + pad > inner:
                x = pad
                y += row_h + pad
                row_h = 0
            if y + ph + pad > inner:
                return None
            placements[ci] = (x, y, pw, ph)
            x += pw + pad
            row_h = max(row_h, ph)
        return placements

    lo, hi = 10.0, 900.0
    best_pl = try_pack(lo)
    for _ in range(20):
        mid = 0.5 * (lo + hi)
        pl = try_pack(mid)
        if pl is not None:
            best_pl = pl
            lo = mid
        else:
            hi = mid

    # Assign normalized [0, 1] local UVs (with V top-down matching image pixel coords)
    local_uvs = np.empty((n_t, 3, 2), dtype=np.float64)
    for ci, (comp_arr, rel_uv, span2, w_boost) in enumerate(charts):
        px0, py0, pw, ph = best_pl[ci]
        # Inset by 0.5 px cleanly inside allocated chart rect
        norm_xy = (rel_uv * w_boost) / span2[None, None, :]  # [0..1]
        u_px = px0 + 0.5 + norm_xy[:, :, 0] * max(pw - 1.0, 0.5)
        v_px = py0 + 0.5 + norm_xy[:, :, 1] * max(ph - 1.0, 0.5)
        local_uvs[comp_arr, :, 0] = u_px / float(inner)
        # Note: build_crease_split_mesh flips (1 - v) for FBX UVs, so store (1 - v_px/inner) here
        local_uvs[comp_arr, :, 1] = 1.0 - (v_px / float(inner))

    # Sample raw triangles adaptively: dense 1mm tris get centroid, large screen/panel tris get barycentric grid!
    rn, _ = _face_normals(raw_pts, raw_tris)
    p0_r = raw_pts[raw_tris[:, 0]]
    p1_r = raw_pts[raw_tris[:, 1]]
    p2_r = raw_pts[raw_tris[:, 2]]
    rc = (p0_r + p1_r + p2_r) / 3.0
    uv_r = raw_uvs.copy()
    if uv_r.min() < -0.05 or uv_r.max() > 1.05:
        uv_r = np.mod(uv_r, 1.0)
    else:
        uv_r = np.clip(uv_r, 0.0, 1.0)
    c_uv = uv_r.mean(axis=1)
    th, tw, _ = raw_tex_hires.shape
    tpx = np.clip((c_uv[:, 0] * (tw - 1)).astype(np.int32), 0, tw - 1)
    tpy = np.clip(((1.0 - c_uv[:, 1]) * (th - 1)).astype(np.int32), 0, th - 1)
    r_rgb = raw_tex_hires[tpy, tpx].astype(np.float32)

    # Compute max edge length of each raw triangle to densely sub-sample large flat screen/panel tris
    e_max = np.maximum(
        np.linalg.norm(p1_r - p0_r, axis=1),
        np.maximum(np.linalg.norm(p2_r - p0_r, axis=1), np.linalg.norm(p2_r - p1_r, axis=1)),
    )
    large_idx = np.flatnonzero(e_max > 0.008)
    if len(large_idx) > 0:
        sub_p, sub_n, sub_c = [rc], [rn], [r_rgb]
        # Bin large triangles into k-step barycentric subdivisions up to 16x16 (~3mm spacing!)
        ks = np.clip(np.ceil(e_max[large_idx] / 0.003).astype(np.int32), 2, 16)
        for k_val in np.unique(ks).tolist():
            sub_ids = large_idx[ks == k_val]
            bary = []
            for i in range(k_val + 1):
                for j in range(k_val + 1 - i):
                    w0 = (i + 0.33) / (k_val + 1.0)
                    w1 = (j + 0.33) / (k_val + 1.0)
                    w2 = 1.0 - w0 - w1
                    if w2 >= -1e-6:
                        bary.append((w0, w1, max(0.0, w2)))
            bary = np.array(bary, dtype=np.float64)  # (S, 3)
            sp = (
                bary[None, :, 0:1] * p0_r[sub_ids, None, :]
                + bary[None, :, 1:2] * p1_r[sub_ids, None, :]
                + bary[None, :, 2:3] * p2_r[sub_ids, None, :]
            ).reshape(-1, 3)
            suv = (
                bary[None, :, 0:1] * uv_r[sub_ids, 0:1, :]
                + bary[None, :, 1:2] * uv_r[sub_ids, 1:2, :]
                + bary[None, :, 2:3] * uv_r[sub_ids, 2:3, :]
            ).reshape(-1, 2)
            sn = np.repeat(rn[sub_ids], len(bary), axis=0)
            sx = np.clip((suv[:, 0] * (tw - 1)).astype(np.int32), 0, tw - 1)
            sy = np.clip(((1.0 - suv[:, 1]) * (th - 1)).astype(np.int32), 0, th - 1)
            sc_rgb = raw_tex_hires[sy, sx].astype(np.float32)
            sub_p.append(sp)
            sub_n.append(sn)
            sub_c.append(sc_rgb)
        rc = np.vstack(sub_p)
        rn = np.vstack(sub_n)
        r_rgb = np.vstack(sub_c)

    r_dir = _dominant_dir_6(rn).astype(np.int64)
    mn_all = dec_pts.min(axis=0) - 0.02
    span_all = max(float((dec_pts.max(axis=0) - mn_all).max()) + 0.04, 1e-4)

    def build_surfel_level(B: int, use_dir: bool):
        q = np.clip(np.floor(((rc - mn_all) / span_all) * (B - 1)).astype(np.int64), 0, B - 1)
        keys = (q[:, 0] * B + q[:, 1]) * B + q[:, 2]
        if use_dir:
            keys = keys * 6 + r_dir
        order = np.argsort(keys)
        sk = keys[order]
        uniq_mask = np.empty(len(sk), dtype=bool)
        uniq_mask[0] = True
        uniq_mask[1:] = sk[1:] != sk[:-1]
        starts = np.flatnonzero(uniq_mask)
        ukeys = sk[starts]
        # Average surfel color & pos per unique bucket cleanly
        inv = np.cumsum(uniq_mask) - 1
        cnt = np.bincount(inv).astype(np.float32)
        ord_p = rc[order].astype(np.float32)
        ord_c = r_rgb[order]
        upos = np.column_stack([np.bincount(inv, weights=ord_p[:, ax]) / cnt for ax in range(3)])
        uc = np.column_stack([np.bincount(inv, weights=ord_c[:, ch]) / cnt for ch in range(3)])
        return ukeys, upos, uc

    lvl0 = build_surfel_level(400, True)
    lvl1 = build_surfel_level(160, True)
    lvl2 = build_surfel_level(64, True)

    # Rasterize all decimated triangles into pixel centers (px, py) -> P3D, N3D
    img = np.zeros((inner, inner, 3), dtype=np.uint8)
    filled = np.zeros((inner, inner), dtype=bool)
    q_px, q_py, q_p3, q_dir = [], [], [], []

    for ci, (comp_arr, _, _, _) in enumerate(charts):
        for t_id in comp_arr.tolist():
            p0, p1, p2 = dec_pts[dec_tris[t_id]]
            u0 = local_uvs[t_id, 0, 0] * inner
            v0 = (1.0 - local_uvs[t_id, 0, 1]) * inner
            u1 = local_uvs[t_id, 1, 0] * inner
            v1 = (1.0 - local_uvs[t_id, 1, 1]) * inner
            u2 = local_uvs[t_id, 2, 0] * inner
            v2 = (1.0 - local_uvs[t_id, 2, 1]) * inner

            denom = (v1 - v2) * (u0 - u2) + (u2 - u1) * (v0 - v2)
            if abs(denom) < 1e-4:
                continue
            bx0 = max(0, int(math.floor(min(u0, u1, u2) - 0.6)))
            bx1 = min(inner - 1, int(math.ceil(max(u0, u1, u2) + 0.6)))
            by0 = max(0, int(math.floor(min(v0, v1, v2) - 0.6)))
            by1 = min(inner - 1, int(math.ceil(max(v0, v1, v2) + 0.6)))
            if bx1 < bx0 or by1 < by0:
                continue

            xs = np.arange(bx0, bx1 + 1, dtype=np.float64)[None, :] + 0.5
            ys = np.arange(by0, by1 + 1, dtype=np.float64)[:, None] + 0.5
            w0 = ((v1 - v2) * (xs - u2) + (u2 - u1) * (ys - v2)) / denom
            w1 = ((v2 - v0) * (xs - u2) + (u0 - u2) * (ys - v2)) / denom
            w2 = 1.0 - w0 - w1
            # Slight -0.15 tolerance catches sub-pixel edges so dilation never misses triangle borders
            m = (w0 >= -0.06) & (w1 >= -0.06) & (w2 >= -0.06)
            if not np.any(m):
                continue
            py_i, px_i = np.nonzero(m)
            px_i += bx0
            py_i += by0
            ww0 = np.clip(w0[m], 0.0, 1.0)
            ww1 = np.clip(w1[m], 0.0, 1.0)
            ww2 = np.clip(w2[m], 0.0, 1.0)
            ws = ww0 + ww1 + ww2
            ww0 /= ws
            ww1 /= ws
            ww2 /= ws

            pts_pix = ww0[:, None] * p0 + ww1[:, None] * p1 + ww2[:, None] * p2
            q_px.append(px_i)
            q_py.append(py_i)
            q_p3.append(pts_pix)
            q_dir.append(np.full(len(px_i), int(dom[t_id]), dtype=np.int64))

    px_all = np.concatenate(q_px)
    py_all = np.concatenate(q_py)
    p3_all = np.vstack(q_p3).astype(np.float32)
    dir_all = np.concatenate(q_dir)

    M = len(px_all)
    best_dist = np.full(M, 1e30, dtype=np.float32)
    best_rgb = np.zeros((M, 3), dtype=np.float32)

    def query_level(lvl, B: int, use_dir: bool, mask_idx: np.ndarray):
        if len(mask_idx) == 0:
            return
        ukeys, upos, uc = lvl
        nu = len(ukeys)
        sub_p = p3_all[mask_idx]
        sub_d = dir_all[mask_idx]
        q0 = np.clip(np.floor(((sub_p - mn_all) / span_all) * (B - 1)).astype(np.int64), 0, B - 1)
        loc_best_d = np.full(len(mask_idx), 1e30, dtype=np.float32)
        loc_best_c = np.zeros((len(mask_idx), 3), dtype=np.float32)

        for dx in (-1, 0, 1):
            qx = np.clip(q0[:, 0] + dx, 0, B - 1)
            for dy in (-1, 0, 1):
                qy = np.clip(q0[:, 1] + dy, 0, B - 1)
                for dz in (-1, 0, 1):
                    qz = np.clip(q0[:, 2] + dz, 0, B - 1)
                    k = (qx * B + qy) * B + qz
                    if use_dir:
                        k = k * 6 + sub_d
                    idx = np.searchsorted(ukeys, k)
                    idx_clip = np.minimum(idx, nu - 1)
                    hit = ukeys[idx_clip] == k
                    if not np.any(hit):
                        continue
                    hi_loc = np.flatnonzero(hit)
                    hi_u = idx_clip[hi_loc]
                    diff = upos[hi_u] - sub_p[hi_loc]
                    d2 = np.sum(diff * diff, axis=1)
                    better = d2 < loc_best_d[hi_loc]
                    if np.any(better):
                        wb = hi_loc[better]
                        wu = hi_u[better]
                        loc_best_d[wb] = d2[better]
                        loc_best_c[wb] = uc[wu]

        found = loc_best_d < 1e20
        gi = mask_idx[found]
        best_dist[gi] = loc_best_d[found]
        best_rgb[gi] = loc_best_c[found]

    all_idx = np.arange(M, dtype=np.int64)
    query_level(lvl0, 400, True, all_idx)
    miss1 = all_idx[best_dist > 1e20]
    query_level(lvl1, 160, True, miss1)
    miss2 = all_idx[best_dist > 1e20]
    query_level(lvl2, 64, True, miss2)
    miss3 = all_idx[best_dist > 1e20]
    if len(miss3) > 0:
        lvl3 = build_surfel_level(32, False)
        query_level(lvl3, 32, False, miss3)

    img[py_all, px_all] = np.clip(best_rgb, 0, 255).astype(np.uint8)
    filled[py_all, px_all] = True

    # Dilate 2 pixels into empty chart margins so bilinear sampling never pulls black seams
    for _ in range(2):
        cur_f = filled.copy()
        cur_img = img.copy()
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            y0s, y1s = max(0, -dy), min(inner, inner - dy)
            x0s, x1s = max(0, -dx), min(inner, inner - dx)
            y0d, y1d = max(0, dy), min(inner, inner + dy)
            x0d, x1d = max(0, dx), min(inner, inner + dx)
            src_m = cur_f[y0s:y1s, x0s:x1s] & (~filled[y0d:y1d, x0d:x1d])
            dst_img = img[y0d:y1d, x0d:x1d]
            dst_img[src_m] = cur_img[y0s:y1s, x0s:x1s][src_m]
            filled[y0d:y1d, x0d:x1d] |= src_m

    return local_uvs, img


# ---------------------------------------------------------------------------
# Crease-split Normals (42 degrees) + Vertex Packing
# ---------------------------------------------------------------------------
def build_crease_split_mesh(pts: np.ndarray, tris: np.ndarray, tri_uvs: np.ndarray,
                            col: int, row: int, crease_deg: float = 42.0):
    cos_thresh = math.cos(math.radians(crease_deg))
    fn, area = _face_normals(pts, tris)
    n_t = len(tris)
    n_v = len(pts)

    u0 = (col * TILE_SIZE + GUTTER) / float(ATLAS_W)
    u1 = ((col + 1) * TILE_SIZE - GUTTER) / float(ATLAS_W)
    v0 = (row * TILE_SIZE + GUTTER) / float(ATLAS_H)
    v1 = ((row + 1) * TILE_SIZE - GUTTER) / float(ATLAS_H)

    uvs = tri_uvs.copy()
    if uvs.min() < -0.05 or uvs.max() > 1.05:
        uvs = np.mod(uvs, 1.0)
    else:
        uvs = np.clip(uvs, 0.0, 1.0)

    uv_atlas = np.empty_like(uvs)
    uv_atlas[:, :, 0] = u0 + uvs[:, :, 0] * (u1 - u0)
    uv_atlas[:, :, 1] = v0 + (1.0 - uvs[:, :, 1]) * (v1 - v0)

    v2t = [[] for _ in range(n_v)]
    for t_id in range(n_t):
        for ci in range(3):
            v2t[int(tris[t_id, ci])].append(t_id)

    corner_uv_smooth = uv_atlas.copy()
    for vi in range(n_v):
        t_list = v2t[vi]
        if len(t_list) < 2:
            continue
        corners = []
        for t_id in t_list:
            for ci in range(3):
                if tris[t_id, ci] == vi:
                    corners.append((t_id, ci, uv_atlas[t_id, ci]))
        clusters = []
        for t_id, ci, cuv in corners:
            placed = False
            for cl in clusters:
                avg = cl[0] / len(cl[1])
                if float(np.linalg.norm(cuv - avg)) < 0.012:
                    cl[0] += cuv
                    cl[1].append((t_id, ci))
                    placed = True
                    break
            if not placed:
                clusters.append([cuv.copy(), [(t_id, ci)]])
        for cl_sum, cl_items in clusters:
            avg = cl_sum / len(cl_items)
            for t_id, ci in cl_items:
                corner_uv_smooth[t_id, ci] = avg

    vert_map = {}
    out_verts = []
    out_tris = np.empty((n_t, 3), dtype=np.uint16)

    for t_id in range(n_t):
        n_face = fn[t_id]
        for ci in range(3):
            vi = int(tris[t_id, ci])
            acc = np.zeros(3, dtype=np.float64)
            for t2 in v2t[vi]:
                if float(np.dot(n_face, fn[t2])) >= cos_thresh:
                    acc += fn[t2] * max(float(area[t2]), 1e-8)
            al = float(np.linalg.norm(acc))
            cn = acc / al if al > 1e-12 else n_face

            au = float(corner_uv_smooth[t_id, ci, 0])
            av = float(corner_uv_smooth[t_id, ci, 1])
            key = (vi, int(round(cn[0] * 24)), int(round(cn[1] * 24)), int(round(cn[2] * 24)),
                   int(round(au * 768)), int(round(av * 768)))
            idx = vert_map.get(key)
            if idx is None:
                idx = len(out_verts)
                vert_map[key] = idx
                p = pts[vi]
                out_verts.append((p[0], p[1], p[2], cn[0], cn[1], cn[2], au, av))
            out_tris[t_id, ci] = idx

    return np.array(out_verts, dtype=np.float32), out_tris, uvs


# ---------------------------------------------------------------------------
# Texture Decoder + Atlas + Emissive + Software 3D Preview
# ---------------------------------------------------------------------------
def decode_png_rgb(png_bytes: bytes, target_size: int | None) -> np.ndarray:
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as tf:
        tf.write(png_bytes)
        tmp_path = tf.name
    try:
        if target_size is not None:
            cmd = [
                "ffmpeg", "-y", "-loglevel", "error",
                "-i", tmp_path,
                "-vf", f"scale={target_size}:{target_size}:flags=lanczos",
                "-f", "rawvideo", "-pix_fmt", "rgb24", "-"
            ]
            raw = subprocess.check_output(cmd)
            return np.frombuffer(raw, dtype=np.uint8).reshape(target_size, target_size, 3).copy()
        else:
            probe = subprocess.check_output([
                "ffprobe", "-v", "error", "-select_streams", "v:0",
                "-show_entries", "stream=width,height", "-of", "csv=p=0:s=x", tmp_path
            ]).decode().strip()
            w, h = map(int, probe.split("x"))
            raw = subprocess.check_output([
                "ffmpeg", "-y", "-loglevel", "error",
                "-i", tmp_path, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"
            ])
            return np.frombuffer(raw, dtype=np.uint8).reshape(h, w, 3).copy()
    finally:
        os.unlink(tmp_path)


def make_padded_tile(rgb: np.ndarray) -> np.ndarray:
    inner = TILE_SIZE - 2 * GUTTER
    assert rgb.shape == (inner, inner, 3)
    tile = np.empty((TILE_SIZE, TILE_SIZE, 3), dtype=np.uint8)
    tile[GUTTER : TILE_SIZE - GUTTER, GUTTER : TILE_SIZE - GUTTER] = rgb
    tile[:GUTTER, GUTTER : TILE_SIZE - GUTTER] = rgb[0:1, :]
    tile[TILE_SIZE - GUTTER :, GUTTER : TILE_SIZE - GUTTER] = rgb[-1:, :]
    tile[:, :GUTTER] = tile[:, GUTTER : GUTTER + 1]
    tile[:, TILE_SIZE - GUTTER :] = tile[:, TILE_SIZE - GUTTER - 1 : TILE_SIZE - GUTTER]
    return tile


def compute_tri_emissive(local_uvs: np.ndarray, mode: str,
                         tex_rgb: np.ndarray, em_rgb: np.ndarray | None) -> np.ndarray:
    n_t = len(local_uvs)
    flags = np.zeros(n_t, dtype=np.uint8)
    if mode == "none":
        return flags

    c_uv = local_uvs.mean(axis=1)
    h, w, _ = tex_rgb.shape
    px = np.clip((c_uv[:, 0] * (w - 1)).astype(np.int32), 0, w - 1)
    py = np.clip(((1.0 - c_uv[:, 1]) * (h - 1)).astype(np.int32), 0, h - 1)

    if mode == "map" and em_rgb is not None:
        eh, ew, _ = em_rgb.shape
        epx = np.clip((c_uv[:, 0] * (ew - 1)).astype(np.int32), 0, ew - 1)
        epy = np.clip(((1.0 - c_uv[:, 1]) * (eh - 1)).astype(np.int32), 0, eh - 1)
        col = em_rgb[epy, epx]
        flags[col.max(axis=1) > 45] = 1
        return flags

    if mode == "screen":
        col = tex_rgb[py, px].astype(np.int32)
        r, g, b = col[:, 0], col[:, 1], col[:, 2]
        bright_screen = ((g > 135) & (g > r + 50)) | ((b > 155) & (g > 115) & (b > r + 60))
        flags[bright_screen] = 1
    return flags


def render_3d_preview(baked_items, atlas: np.ndarray, out_path: str):
    W, H = 1440, 960
    img = np.full((H, W, 3), 26, dtype=np.uint8)
    cols_n, rows_n = 3, 2
    cw, ch = W // cols_n, H // rows_n
    light = np.array([0.45, 0.78, 0.43], dtype=np.float64)
    light /= np.linalg.norm(light)

    for idx, (name, verts, tris, em) in enumerate(baked_items):
        cx = (idx % cols_n) * cw
        cy = (idx // cols_n) * ch
        zbuf = np.full((ch, cw), 1e9, dtype=np.float32)

        pts = verts[:, :3].copy()
        nrm = verts[:, 3:6].copy()
        uvs = verts[:, 6:8].copy()

        yaw, pitch = math.radians(38), math.radians(24)
        cyw, syw = math.cos(yaw), math.sin(yaw)
        cpt, spt = math.cos(pitch), math.sin(pitch)
        ctr = np.array([0.0, float(pts[:, 1].max()) * 0.48, 0.0])
        p = pts - ctr

        px = p[:, 0] * cyw + p[:, 2] * syw
        pz = -p[:, 0] * syw + p[:, 2] * cyw
        py = p[:, 1]
        py2 = py * cpt - pz * spt
        pz2 = py * spt + pz * cpt

        nx = nrm[:, 0] * cyw + nrm[:, 2] * syw
        nz = -nrm[:, 0] * syw + nrm[:, 2] * cyw
        ny = nrm[:, 1]
        ny2 = ny * cpt - nz * spt
        nz2 = ny * spt + nz * cpt

        rad = max(float(np.linalg.norm(p, axis=1).max()), 0.5)
        cam_d = rad * 2.55
        zz = cam_d - pz2
        f = ch * 1.12
        sx = cw * 0.5 + (px / zz) * f
        sy = ch * 0.52 - (py2 / zz) * f

        tile_img = img[cy : cy + ch, cx : cx + cw]
        for ti, (i0, i1, i2) in enumerate(tris):
            x0, y0 = sx[i0], sy[i0]
            x1, y1 = sx[i1], sy[i1]
            x2, y2 = sx[i2], sy[i2]
            denom = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
            if abs(denom) < 0.05:
                continue
            bx0 = max(0, int(math.floor(min(x0, x1, x2))))
            bx1 = min(cw - 1, int(math.ceil(max(x0, x1, x2))))
            by0 = max(0, int(math.floor(min(y0, y1, y2))))
            by1 = min(ch - 1, int(math.ceil(max(y0, y1, y2))))
            if bx1 < bx0 or by1 < by0:
                continue

            xs = np.arange(bx0, bx1 + 1, dtype=np.float32)[None, :] + 0.5
            ys = np.arange(by0, by1 + 1, dtype=np.float32)[:, None] + 0.5
            w0 = ((y1 - y2) * (xs - x2) + (x2 - x1) * (ys - y2)) / denom
            w1 = ((y2 - y0) * (xs - x2) + (x0 - x2) * (ys - y2)) / denom
            w2 = 1.0 - w0 - w1
            m = (w0 >= -1e-4) & (w1 >= -1e-4) & (w2 >= -1e-4)
            if not np.any(m):
                continue

            z_interp = w0 * zz[i0] + w1 * zz[i1] + w2 * zz[i2]
            sub_z = zbuf[by0 : by1 + 1, bx0 : bx1 + 1]
            pass_m = m & (z_interp < sub_z)
            if not np.any(pass_m):
                continue

            sub_z[pass_m] = z_interp[pass_m]
            ww0, ww1, ww2 = w0[pass_m], w1[pass_m], w2[pass_m]
            nnx = ww0 * nx[i0] + ww1 * nx[i1] + ww2 * nx[i2]
            nny = ww0 * ny2[i0] + ww1 * ny2[i1] + ww2 * ny2[i2]
            nnz = ww0 * nz2[i0] + ww1 * nz2[i1] + ww2 * nz2[i2]
            ndotl = np.clip(nnx * light[0] + nny * light[1] + nnz * light[2], 0.0, 1.0)
            shade = 0.28 + 0.72 * ndotl
            if em[ti]:
                shade = np.maximum(shade, 0.92)

            uu = ww0 * uvs[i0, 0] + ww1 * uvs[i1, 0] + ww2 * uvs[i2, 0]
            vv = ww0 * uvs[i0, 1] + ww1 * uvs[i1, 1] + ww2 * uvs[i2, 1]
            tx = np.clip((uu * ATLAS_W).astype(np.int32), 0, ATLAS_W - 1)
            ty = np.clip((vv * ATLAS_H).astype(np.int32), 0, ATLAS_H - 1)
            tex = atlas[ty, tx].astype(np.float32) * shade[:, None]
            sub_img = tile_img[by0 : by1 + 1, bx0 : bx1 + 1]
            sub_img[pass_m] = np.clip(tex, 0, 255).astype(np.uint8)

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    cmd = [
        "ffmpeg", "-y", "-loglevel", "error",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-i", "-",
        out_path
    ]
    subprocess.run(cmd, input=img.tobytes(), check=True)
    print(f"Preview written: {out_path}")


def main():
    preview = "--preview" in sys.argv
    zip_files = sorted(f for f in os.listdir(ASSETS) if f.endswith(".zip"))
    atlas = np.zeros((ATLAS_H, ATLAS_W, 3), dtype=np.uint8)
    inner_size = TILE_SIZE - 2 * GUTTER
    baked_items = []
    total_bin_kb = 0.0

    for prefix, out_name, target_tris, col, row, em_mode, rebake_uv in SPECS:
        matches = [f for f in zip_files if f.startswith(prefix)]
        if not matches:
            raise FileNotFoundError(f"Missing zip for {prefix}")
        zpath = os.path.join(ASSETS, matches[0])
        with zipfile.ZipFile(zpath) as zf:
            names = zf.namelist()
            fbx_name = [n for n in names if n.lower().endswith(".fbx")][0]
            tex_name = [
                n for n in names
                if n.lower().endswith(".png")
                and not any(k in n.lower() for k in ("_normal", "_metallic", "_roughness", "_emission"))
            ][0]
            em_names = [n for n in names if "_emission" in n.lower() and n.lower().endswith(".png")]
            fbx_bytes = zf.read(fbx_name)
            tex_bytes = zf.read(tex_name)
            em_bytes = zf.read(em_names[0]) if em_names else None

        em_rgb = decode_png_rgb(em_bytes, 256) if em_bytes else None
        tex_hires = decode_png_rgb(tex_bytes, None)
        raw_pts, raw_tris, raw_uvs = parse_fbx_mesh(fbx_bytes)
        raw_t = len(raw_tris)

        if rebake_uv:
            weld_t = raw_t
            p2, t2 = cpp_qem_decimate(raw_pts, raw_tris, raw_uvs, target_tris, tex_hires)
            qem_t = len(t2)
            clean_uvs, tex_rgb = unwrap_and_rebake_tile(p2, t2, raw_pts, raw_tris, raw_uvs, tex_hires)
            tri_uvs_final = clean_uvs
        else:
            p1, t1, uv1, v_lum = weld_high_res(raw_pts, raw_tris, raw_uvs, tex_hires)
            weld_t = len(t1)
            p2, t2, uv2 = qem_decimate(p1, t1, uv1, target_tris, keep_uvs=True, v_lum=v_lum)
            qem_t = len(t2)
            tex_rgb = decode_png_rgb(tex_bytes, inner_size)
            tri_uvs_final = uv2

        tile = make_padded_tile(tex_rgb)
        atlas[row * TILE_SIZE : (row + 1) * TILE_SIZE, col * TILE_SIZE : (col + 1) * TILE_SIZE] = tile

        out_verts, out_tris, local_uvs = build_crease_split_mesh(p2, t2, tri_uvs_final, col, row)
        em_flags = compute_tri_emissive(local_uvs, em_mode, tex_rgb, em_rgb)

        out_path = os.path.join(ASSETS, f"{out_name}.bin")
        with open(out_path, "wb") as f:
            f.write(struct.pack("<II", len(out_verts), len(out_tris)))
            f.write(out_verts.astype("<f4").tobytes())
            f.write(out_tris.astype("<u2").tobytes())
            f.write(em_flags.astype("<u1").tobytes())

        kb = os.path.getsize(out_path) / 1024.0
        total_bin_kb += kb
        em_cnt = int(em_flags.sum())
        mn, mx = out_verts[:, :3].min(0), out_verts[:, :3].max(0)
        print(
            f"{out_name:14s} raw={raw_t:7d} -> weld={weld_t:6d} -> qem={qem_t:4d} "
            f"| split_v={len(out_verts):4d} em={em_cnt:4d} rebake={str(rebake_uv):5s} | {kb:5.1f} KB "
            f"| size={(mx - mn).round(3)}"
        )
        baked_items.append((out_name, out_verts, out_tris, em_flags))

    atlas_path = os.path.join(ASSETS, "med_atlas.jpg")
    cmd = [
        "ffmpeg", "-y", "-loglevel", "error",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{ATLAS_W}x{ATLAS_H}", "-i", "-",
        "-q:v", "5", atlas_path
    ]
    subprocess.run(cmd, input=atlas.tobytes(), check=True)
    atlas_kb = os.path.getsize(atlas_path) / 1024.0
    print(f"med_atlas.jpg: {ATLAS_W}x{ATLAS_H} ({atlas_kb:.1f} KB) | total props = {total_bin_kb + atlas_kb:.1f} KB")

    if preview:
        render_3d_preview(baked_items, atlas, os.path.join(SCRATCH, "props_3d_preview.png"))


if __name__ == "__main__":
    main()
