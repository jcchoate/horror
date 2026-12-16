#!/usr/bin/env python3
"""Bake Hospital Infected Staff models (doctorF.fbx, doctorM.fbx) + 3 zombie animations.

Outputs into /Users/jared/horror/assets/:
  - docf_skel.bin, docf_verts.bin, docf_idx.bin, docf_albedo.png
  - docm_skel.bin, docm_verts.bin, docm_idx.bin, docm_albedo.png
  - zombie_walk.bin, zombie_run.bin, zombie_crawl.bin

Corrupts the clean nurse/doctor textures into pale necrotic infected monsters
with blood-soaked hands, chest/mask gore, blackened eye sockets, and alpha=140
tagged glowing pinprick irises for scene.wgsl fsP.
"""

import json
import math
import os
import struct
import sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bake_fbx_anim import euler_xyz, parse_fbx
from bake_playables import decode_png_rgba, downsample_box, encode_png_rgba
from bake_player_anim import bake_player_anim


def _fbm_grid(h: int, w: int, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    acc = np.zeros((h, w), dtype=np.float32)
    amp = 0.55
    yy = np.linspace(0.0, 1.0, h, endpoint=False)[:, None]
    xx = np.linspace(0.0, 1.0, w, endpoint=False)[None, :]
    for grid in (6, 12, 24, 52):
        low = rng.random((grid, grid), dtype=np.float32)
        gy = yy * grid
        gx = xx * grid
        y0 = np.floor(gy).astype(np.int32) % grid
        x0 = np.floor(gx).astype(np.int32) % grid
        y1 = (y0 + 1) % grid
        x1 = (x0 + 1) % grid
        fy = gy - np.floor(gy)
        fx = gx - np.floor(gx)
        fy = fy * fy * (3.0 - 2.0 * fy)
        fx = fx * fx * (3.0 - 2.0 * fx)
        up = (
            low[y0, x0] * (1.0 - fy) * (1.0 - fx)
            + low[y0, x1] * (1.0 - fy) * fx
            + low[y1, x0] * fy * (1.0 - fx)
            + low[y1, x1] * fy * fx
        )
        acc += amp * up
        amp *= 0.52
    return (acc - acc.min()) / max(1e-5, acc.max() - acc.min())


def _splatter(uv_y: np.ndarray, uv_x: np.ndarray, spots: list, noise: np.ndarray) -> np.ndarray:
    mask = np.zeros_like(uv_x, dtype=np.float32)
    for cx, cy, rx, ry, w_amp in spots:
        dx = (uv_x - cx) / rx
        dy = (uv_y - cy) / ry
        d = np.sqrt(dx * dx + dy * dy) + (noise - 0.5) * 0.65
        m = np.clip(1.0 - (d - 0.55) / 0.45, 0.0, 1.0) * w_amp
        mask = np.maximum(mask, m)
    return np.clip(mask, 0.0, 1.0)


def corrupt_doctor_atlas(mat0_rgba: np.ndarray, mat1_rgba: np.ndarray, is_female: bool) -> np.ndarray:
    """Apply corpse pallor, heavy crimson gore, bloodied hands/mouth/mask & pinprick eyes."""
    # mat1 = body/face/scrubs (left 256x256, u=0..0.5), mat0 = accessory/gloves/mask (right 256x256, u=0.5..1)
    m1 = mat1_rgba.astype(np.float32).copy()
    m0 = mat0_rgba.astype(np.float32).copy()
    h, w = 256, 256
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    ux = xx / w
    vy = yy / h

    n1 = _fbm_grid(h, w, 101 if is_female else 202)
    n0 = _fbm_grid(h, w, 303 if is_female else 404)

    # 1. Desaturate & shift toward cold corpse-green-grey necrotic pallor + dark hospital filth
    def rot_pass(img: np.ndarray, nz: np.ndarray, rot_amt: float, grime_amt: float) -> np.ndarray:
        rgb = img[:, :, :3] / 255.0
        lum = (rgb[:, :, 0] * 0.299 + rgb[:, :, 1] * 0.587 + rgb[:, :, 2] * 0.114)[:, :, None]
        corpse = lum * np.array([[[0.78, 0.88, 0.80]]], dtype=np.float32)
        out = rgb * (1.0 - rot_amt) + corpse * rot_amt
        filth = np.clip((nz - 0.42) * 1.9, 0.0, 1.0)[:, :, None] * grime_amt
        out = out * (1.0 - filth * 0.68) + np.array([[[0.14, 0.13, 0.11]]], dtype=np.float32) * (filth * 0.68)
        img[:, :, :3] = np.clip(out * 255.0, 0, 255)
        img[:, :, 3] = 255.0
        return img

    m1 = rot_pass(m1, n1, 0.66, 0.58)
    m0 = rot_pass(m0, n0, 0.62, 0.55)

    def paint_blood(img: np.ndarray, mask: np.ndarray, noise: np.ndarray):
        rgb = img[:, :, :3] / 255.0
        fresh = np.clip((noise - 0.35) * 1.6, 0.0, 1.0)[:, :, None]
        bcol = np.array([[[0.26, 0.015, 0.015]]], dtype=np.float32) * (1.0 - fresh) + np.array([[[0.56, 0.025, 0.02]]], dtype=np.float32) * fresh
        a = mask[:, :, None]
        rgb = rgb * (1.0 - a) + bcol * a
        img[:, :, :3] = np.clip(rgb * 255.0, 0, 255)

    def paint_eyeballs(img: np.ndarray, centers: list, rad: float):
        """Blacken sclera and tag tiny glowing pinprick irises with alpha=140."""
        rgb = img[:, :, :3] / 255.0
        for cx, cy in centers:
            d = np.sqrt((ux - cx) ** 2 + (vy - cy) ** 2)
            sclera = np.clip(1.0 - (d - rad * 0.72) / (rad * 0.35), 0.0, 1.0)
            rgb = rgb * (1.0 - sclera[:, :, None]) + np.array([[[0.03, 0.01, 0.01]]], dtype=np.float32) * sclera[:, :, None]
            iris = d < (rad * 0.34)
            rgb[iris] = np.array([0.96, 0.18, 0.12], dtype=np.float32)
            img[iris, 3] = 140.0
        img[:, :, :3] = np.clip(rgb * 255.0, 0, 255)

    if is_female:
        # Nurse (doctorF): dress/chest blood soak + bloody mouth & sunken sockets + crimson cuffs/gloves
        b_m1 = _splatter(vy, ux, [
            (0.28, 0.42, 0.22, 0.24, 0.94),  # chest/torso blood soak on white nurse uniform
            (0.45, 0.58, 0.20, 0.22, 0.88),  # apron splatter & drips
            (0.84, 0.55, 0.16, 0.22, 0.86),  # sleeves/forearms
            (0.79, 0.24, 0.075, 0.070, 0.96), # bloody smeared mouth/chin/jaw
            (0.73, 0.155, 0.038, 0.030, 0.80), # dark orbital smudge L
            (0.85, 0.155, 0.038, 0.030, 0.80), # dark orbital smudge R
        ], n1)
        paint_blood(m1, b_m1, n1)
        # Sunken dark orbital sockets on face skin
        for ex, ey in [(0.735, 0.155), (0.845, 0.155)]:
            sock = np.clip(1.0 - np.sqrt(((ux - ex) / 0.034) ** 2 + ((vy - ey) / 0.025) ** 2), 0.0, 1.0)
            m1[:, :, :3] *= (1.0 - 0.72 * sock[:, :, None])
        # Glow pinprick monster irises inside eyeball UVs
        paint_eyeballs(m1, [(0.668, 0.365), (0.916, 0.365)], 0.048)

        # Blood-soaked blue surgical gloves / apron / nurse cap accents on mat0 (file9)
        b_m0 = _splatter(vy, ux, [
            (0.18, 0.58, 0.18, 0.14, 0.95),  # blue cuff/scrub blood soak
            (0.68, 0.86, 0.26, 0.16, 0.92),  # hands/collar/gloves drenched crimson
            (0.44, 0.55, 0.14, 0.16, 0.82),  # collar/stethoscope drips
        ], n0)
        paint_blood(m0, b_m0, n0)
    else:
        # DoctorM: heavily bloodstained scrubs + soaked fingers/arms + ripped crimson mouth/jaw + bloodied surgical mask
        b_m1 = _splatter(vy, ux, [
            (0.68, 0.35, 0.26, 0.14, 0.96),  # BOTH hands/fingers soaked in fresh blood!
            (0.32, 0.45, 0.26, 0.30, 0.90),  # surgical scrub shirt torso gore
            (0.68, 0.78, 0.24, 0.22, 0.86),  # scrub sleeve splatter
            (0.73, 0.155, 0.070, 0.055, 0.95), # mouth/jaw blood beneath mask
        ], n1)
        paint_blood(m1, b_m1, n1)
        for ex, ey in [(0.700, 0.098), (0.768, 0.098)]:
            sock = np.clip(1.0 - np.sqrt(((ux - ex) / 0.028) ** 2 + ((vy - ey) / 0.022) ** 2), 0.0, 1.0)
            m1[:, :, :3] *= (1.0 - 0.75 * sock[:, :, None])
        paint_eyeballs(m1, [(0.710, 0.455), (0.790, 0.455)], 0.042)

        # Surgical mask (right side of file8) soaked with central mouth bite blood + dark cap gore
        b_m0 = _splatter(vy, ux, [
            (0.76, 0.58, 0.18, 0.15, 0.98),  # crimson-soaked surgical mask!
            (0.48, 0.86, 0.36, 0.12, 0.85),  # surgical cap front blood smear
            (0.72, 0.26, 0.16, 0.16, 0.75),
        ], n0)
        paint_blood(m0, b_m0, n0)

    return np.concatenate([m1, m0], axis=1).astype(np.uint8)


def bake_doctor_model(prefix: str, fbx_path: str, assets_dir: str, remy_bones: list, is_female: bool, target_height_m: float = 1.72):
    nodes = parse_fbx(fbx_path)
    objs = [n for n in nodes if n[0] == "Objects"][0]
    conns = [n for n in nodes if n[0] == "Connections"][0]
    by_id = {c[1][0]: c for c in objs[2] if c[1] and isinstance(c[1][0], int)}

    models, name_to_id, parent_of = {}, {}, {}
    for c in objs[2]:
        if c[0] == "Model" and len(c[1]) >= 3 and c[1][2] == "LimbNode":
            mid = c[1][0]
            mname = c[1][1].split("\x00")[0].split(":")[-1]
            props = {"Lcl Translation": [0.0, 0.0, 0.0], "Lcl Rotation": [0.0, 0.0, 0.0], "PreRotation": [0.0, 0.0, 0.0]}
            for ch in c[2]:
                if ch[0] == "Properties70":
                    for p in ch[2]:
                        if p[1][0] in props:
                            props[p[1][0]] = [float(v) for v in p[1][4:7]]
            models[mid] = {"id": mid, "name": mname, "props": props}
            name_to_id[mname] = mid

    for conn in conns[2]:
        if conn[1][0] == "OO" and conn[1][1] in models and conn[1][2] in models:
            parent_of[conn[1][1]] = conn[1][2]

    remy_idx = {bn: i for i, bn in enumerate(remy_bones)}
    bone_parent0 = [-1] * len(remy_bones)
    for i, bn in enumerate(remy_bones):
        if bn in ("LeftEye", "RightEye") and bn not in name_to_id:
            bone_parent0[i] = remy_idx["Head"]
        else:
            mid = name_to_id[bn]
            if mid in parent_of:
                p_name = models[parent_of[mid]]["name"]
                bone_parent0[i] = remy_idx[p_name]

    geom_to_model = {}
    model_mats = {}
    mat_to_diff_vid = {}
    tex_to_vid = {}
    for conn in conns[2]:
        if conn[1][0] == "OO" and conn[1][1] in by_id and conn[1][2] in by_id:
            a, b = by_id[conn[1][1]], by_id[conn[1][2]]
            if a[0] == "Geometry" and b[0] == "Model":
                geom_to_model[a[1][0]] = b[1][1].split("\x00")[0]
            elif a[0] == "Material" and b[0] == "Model":
                model_mats.setdefault(b[1][1].split("\x00")[0], []).append(a[1][1].split("\x00")[0])
            elif a[0] == "Video" and b[0] == "Texture":
                tex_to_vid[b[1][0]] = a[1][0]
    for conn in conns[2]:
        if len(conn[1]) >= 4 and conn[1][0] == "OP" and conn[1][1] in by_id and conn[1][2] in by_id:
            a, b = by_id[conn[1][1]], by_id[conn[1][2]]
            if a[0] == "Texture" and b[0] == "Material" and "Diffuse" in conn[1][3]:
                vid = tex_to_vid.get(a[1][0])
                if vid is not None:
                    mat_to_diff_vid[b[1][1].split("\x00")[0]] = vid

    geoms = []
    min_y_raw, max_y_raw = 1e9, -1e9
    for c in objs[2]:
        if c[0] == "Geometry" and c[1][0] in geom_to_model:
            mn = geom_to_model[c[1][0]]
            if "Eyelash" in mn:
                continue
            mats = model_mats.get(mn, [])
            geoms.append((mn, c, mats))
            vs = [ch[1][0] for ch in c[2] if ch[0] == "Vertices"][0]
            ys = vs[1::3]
            min_y_raw = min(min_y_raw, min(ys))
            max_y_raw = max(max_y_raw, max(ys))

    scale_m = target_height_m / (max_y_raw - min_y_raw)
    y_shift_m = -min_y_raw * scale_m

    S = np.diag([-1.0, 1.0, 1.0, 1.0])
    w_bind = [None] * len(remy_bones)
    eval_done = [False] * len(remy_bones)

    def eval_bone(i: int):
        if eval_done[i]:
            return
        p = bone_parent0[i]
        if p >= 0:
            eval_bone(p)
        bn = remy_bones[i]
        if bn in name_to_id:
            pr = models[name_to_id[bn]]["props"]
            m = np.eye(4)
            m[:3, :3] = euler_xyz(pr["PreRotation"]) @ euler_xyz(pr["Lcl Rotation"])
            m[:3, 3] = np.array(pr["Lcl Translation"]) * scale_m
            if p >= 0:
                w_bind[i] = w_bind[p] @ m
            else:
                m[1, 3] += y_shift_m
                w_bind[i] = m
        else:
            m = np.eye(4)
            m[1, 3] = 0.08
            m[2, 3] = 0.08
            w_bind[i] = w_bind[p] @ m
        eval_done[i] = True

    for i in range(len(remy_bones)):
        eval_bone(i)
    for i in range(len(remy_bones)):
        w_bind[i] = S @ w_bind[i] @ S

    skel_out = bytearray(struct.pack("<IIII", len(remy_bones), 0, 0, 0))
    for i in range(len(remy_bones)):
        p = bone_parent0[i]
        wr = w_bind[i]
        lmat = (np.linalg.inv(w_bind[p]) @ wr) if p >= 0 else wr.copy()
        ibm = np.linalg.inv(wr)
        skel_out.extend(struct.pack("<iiii", p, 0, 0, 0))
        skel_out.extend(struct.pack("<16f", *lmat.T.reshape(-1)))
        skel_out.extend(struct.pack("<16f", *ibm.T.reshape(-1)))

    skin_to_geom, cluster_to_skin, cluster_to_bone = {}, {}, {}
    for conn in conns[2]:
        if conn[1][0] == "OO" and conn[1][1] in by_id and conn[1][2] in by_id:
            s_id, d_id = conn[1][1], conn[1][2]
            sn, dn = by_id[s_id], by_id[d_id]
            if sn[0] == "Deformer" and sn[1][2] == "Skin" and dn[0] == "Geometry":
                skin_to_geom[s_id] = d_id
            elif sn[0] == "Deformer" and sn[1][2] == "Cluster" and dn[0] == "Deformer" and dn[1][2] == "Skin":
                cluster_to_skin[s_id] = d_id
            elif s_id in models and dn[0] == "Deformer" and dn[1][2] == "Cluster":
                cluster_to_bone[d_id] = remy_idx[models[s_id]["name"]]

    # Assign material slot -> left/right atlas half: body material -> u=0..0.5, secondary gear -> u=0.5..1.0
    body_mat_name = "Ch11_body" if is_female else "Ch16_Body"
    sec_mat_name = "Ch11_body1" if is_female else "Ch16_body1"

    vmap, vlist, full_idx = {}, [], []
    for mn, g, mats in geoms:
        gid = g[1][0]
        raw_verts = [ch[1][0] for ch in g[2] if ch[0] == "Vertices"][0]
        pvi = [ch[1][0] for ch in g[2] if ch[0] == "PolygonVertexIndex"][0]
        nrm_node = [ch for ch in g[2] if ch[0] == "LayerElementNormal"][0]
        nrm = [x[1][0] for x in nrm_node[2] if x[0] == "Normals"][0]
        nrm_map = [x[1][0] for x in nrm_node[2] if x[0] == "MappingInformationType"][0]
        uv_node = [ch for ch in g[2] if ch[0] == "LayerElementUV"][0]
        uvs = [x[1][0] for x in uv_node[2] if x[0] == "UV"][0]
        uv_idx = [x[1][0] for x in uv_node[2] if x[0] == "UVIndex"][0]
        lem = next((ch for ch in g[2] if ch[0] == "LayerElementMaterial"), None)
        mats_arr = next((x[1][0] for x in lem[2] if x[0] == "Materials"), ()) if lem else ()

        nv_ctrl = len(raw_verts) // 3
        ctrl_weights = [[] for _ in range(nv_ctrl)]
        for cl_id, sk_id in cluster_to_skin.items():
            if skin_to_geom.get(sk_id) == gid and cl_id in cluster_to_bone:
                b_idx0 = cluster_to_bone[cl_id]
                cl_node = by_id[cl_id]
                idxs = next((x[1][0] for x in cl_node[2] if x[0] == "Indexes" and x[1]), ())
                wts = next((x[1][0] for x in cl_node[2] if x[0] == "Weights" and x[1]), ())
                for vi, wt in zip(idxs, wts):
                    if wt > 1e-5:
                        ctrl_weights[vi].append((b_idx0, float(wt)))

        ctrl_jw = []
        for vi in range(nv_ctrl):
            lst = sorted(ctrl_weights[vi], key=lambda x: -x[1])[:4]
            s = sum(w for _, w in lst) or 1.0
            j = [b for b, _ in lst] + [0] * (4 - len(lst))
            w = [wt / s for _, wt in lst] + [0.0] * (4 - len(lst))
            ctrl_jw.append((j, w))

        polys, cur = [], []
        for idx in pvi:
            if idx < 0:
                cur.append(~idx)
                polys.append(cur)
                cur = []
            else:
                cur.append(idx)

        k = 0
        for p_i, p in enumerate(polys):
            m_slot = mats_arr[p_i] if p_i < len(mats_arr) else 0
            m_name = mats[m_slot] if m_slot < len(mats) else mats[0]
            u_off = 0.0 if m_name == body_mat_name else 0.5
            tri = []
            kk = k
            for vi in p:
                ui = uv_idx[kk]
                if nrm_map == "ByVertice":
                    nx, ny, nz = -nrm[3 * vi], nrm[3 * vi + 1], nrm[3 * vi + 2]
                else:
                    nx, ny, nz = -nrm[3 * kk], nrm[3 * kk + 1], nrm[3 * kk + 2]
                nl = math.sqrt(nx * nx + ny * ny + nz * nz) or 1.0
                nx, ny, nz = nx / nl, ny / nl, nz / nl

                u0 = max(0.004, min(0.996, uvs[2 * ui]))
                v0 = max(0.004, min(0.996, 1.0 - uvs[2 * ui + 1]))
                u_atlas = u_off + u0 * 0.5
                v_atlas = v0

                key = (mn, vi, u_off, round(nx, 2), round(ny, 2), round(nz, 2), round(u_atlas, 3), round(v_atlas, 3))
                idx_out = vmap.get(key)
                if idx_out is None:
                    px = -raw_verts[3 * vi] * scale_m
                    py = raw_verts[3 * vi + 1] * scale_m + y_shift_m
                    pz = raw_verts[3 * vi + 2] * scale_m
                    j, w = ctrl_jw[vi]
                    idx_out = len(vlist)
                    vmap[key] = idx_out
                    vlist.append((px, py, pz, u_atlas, nx, ny, nz, v_atlas, *j, *w))
                tri.append(idx_out)
                kk += 1

            for t in range(1, len(tri) - 1):
                full_idx.extend((tri[0], tri[t + 1], tri[t]))
            k += len(p)

    assert len(vlist) <= 65535, f"{prefix} exceeded uint16 limit: {len(vlist)}"

    # Decode & downsample body + secondary textures to 256x256 and apply monster gore corruption
    body_vid = mat_to_diff_vid[body_mat_name]
    sec_vid = mat_to_diff_vid[sec_mat_name]
    body_png = [ch[1][0] for ch in by_id[body_vid][2] if ch[0] == "Content"][0]
    sec_png = [ch[1][0] for ch in by_id[sec_vid][2] if ch[0] == "Content"][0]
    b_256 = downsample_box(decode_png_rgba(body_png), 256)
    s_256 = downsample_box(decode_png_rgba(sec_png), 256)
    atlas = corrupt_doctor_atlas(s_256, b_256, is_female)
    atlas_bytes = encode_png_rgba(atlas)

    vo = bytearray()
    for v in vlist:
        vo.extend(struct.pack("<16f", *v))

    def write_f(name: str, data: bytes):
        path = os.path.join(assets_dir, name)
        with open(path, "wb") as f:
            f.write(data)
        return len(data)

    sk_b = write_f(f"{prefix}_skel.bin", skel_out)
    v_b = write_f(f"{prefix}_verts.bin", bytes(vo))
    fi_b = write_f(f"{prefix}_idx.bin", struct.pack(f"<{len(full_idx)}H", *full_idx))
    tx_b = write_f(f"{prefix}_albedo.png", atlas_bytes)
    print(f"{prefix}: verts={len(vlist)} ({v_b/1024:.0f}K) tris={len(full_idx)//3} atlas={tx_b/1024:.0f}K total={(sk_b+v_b+fi_b+tx_b)/1024:.0f}K")


if __name__ == "__main__":
    assets = "/Users/jared/horror/assets"
    with open("/Users/jared/horror/tools/player_bones.json") as f:
        remy_bones = json.load(f)

    bake_doctor_model("docf", os.path.join(assets, "Monster Models", "doctorF.fbx"), assets, remy_bones, True)
    bake_doctor_model("docm", os.path.join(assets, "Monster Models", "doctorM.fbx"), assets, remy_bones, False)

    bake_player_anim(
        fbx_path=os.path.join(assets, "zombie walk.fbx"),
        skel_path=os.path.join(assets, "docf_skel.bin"),
        out_path=os.path.join(assets, "zombie_walk.bin"),
        num_frames=64,
        write_root_z=False,
        clamp_end=False,
    )
    bake_player_anim(
        fbx_path=os.path.join(assets, "zombie run.fbx"),
        skel_path=os.path.join(assets, "docf_skel.bin"),
        out_path=os.path.join(assets, "zombie_run.bin"),
        num_frames=24,
        write_root_z=False,
        clamp_end=False,
    )
    bake_player_anim(
        fbx_path=os.path.join(assets, "zombie crawl.fbx"),
        skel_path=os.path.join(assets, "docf_skel.bin"),
        out_path=os.path.join(assets, "zombie_crawl.bin"),
        num_frames=80,
        write_root_z=False,
        clamp_end=False,
    )
