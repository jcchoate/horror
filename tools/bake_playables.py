#!/usr/bin/env python3
"""Bake Ch07, Ch21, Ch22, Ch31 Mixamo FBX models into compact skin{2..5} blobs + atlas PNGs.

Each skin shares canonical 67-bone ordering from tools/player_bones.json so
playerWalk, playerDying, Anim.playerRig, and item grips work across all skins.
One shared vertex buffer per skin serves 3 index buffers (body, fps_arms, full).
"""

import json
import math
import os
import struct
import sys
import zlib
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bake_fbx_anim import euler_xyz, parse_fbx


SKINS = [
    (2, "Ch07_nonPBR.fbx", "SUIT"),
    (3, "Ch21_nonPBR.fbx", "DENIM"),
    (4, "Ch22_nonPBR.fbx", "CASUAL"),
    (5, "Ch31_nonPBR.fbx", "DARK"),
]


def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png_rgba(png_bytes: bytes) -> np.ndarray:
    """Decode 8-bit PNG (RGB or RGBA) bytes into an (H, W, 4) uint8 numpy array."""
    assert png_bytes[:8] == b"\x89PNG\r\n\x1a\n"
    pos = 8
    idat = bytearray()
    w = h = bd = ct = 0
    while pos < len(png_bytes):
        ln = struct.unpack_from(">I", png_bytes, pos)[0]
        ctype = png_bytes[pos + 4 : pos + 8]
        cdata = png_bytes[pos + 8 : pos + 8 + ln]
        pos += 12 + ln
        if ctype == b"IHDR":
            w, h, bd, ct = struct.unpack(">IIBB", cdata[:10])
            assert bd == 8 and ct in (2, 6), f"Unsupported PNG bd={bd} ct={ct}"
        elif ctype == b"IDAT":
            idat.extend(cdata)
        elif ctype == b"IEND":
            break
    bpp = 4 if ct == 6 else 3
    stride = w * bpp
    raw = zlib.decompress(bytes(idat))
    arr = np.frombuffer(raw, dtype=np.uint8).reshape(h, stride + 1)
    recon = np.zeros((h, stride), dtype=np.uint8)
    for y in range(h):
        ftype = int(arr[y, 0])
        row = arr[y, 1:].astype(np.int32)
        prev = recon[y - 1].astype(np.int32) if y > 0 else np.zeros(stride, dtype=np.int32)
        if ftype == 0:
            cur = row
        elif ftype == 1:
            cur = row.copy()
            for x in range(bpp, stride):
                cur[x] = (cur[x] + cur[x - bpp]) & 0xFF
        elif ftype == 2:
            cur = (row + prev) & 0xFF
        elif ftype == 3:
            cur = row.copy()
            for x in range(stride):
                left = int(cur[x - bpp]) if x >= bpp else 0
                cur[x] = (cur[x] + ((left + int(prev[x])) >> 1)) & 0xFF
        elif ftype == 4:
            cur = row.copy()
            for x in range(stride):
                left = int(cur[x - bpp]) if x >= bpp else 0
                up = int(prev[x])
                upleft = int(prev[x - bpp]) if x >= bpp else 0
                cur[x] = (cur[x] + _paeth(left, up, upleft)) & 0xFF
        else:
            raise ValueError(f"Unknown PNG filter {ftype}")
        recon[y] = cur.astype(np.uint8)
    rgba = recon.reshape(h, w, bpp)
    if bpp == 3:
        out = np.empty((h, w, 4), dtype=np.uint8)
        out[:, :, :3] = rgba
        out[:, :, 3] = 255
        return out
    return rgba


def encode_png_rgba(rgba: np.ndarray) -> bytes:
    """Encode (H, W, 4) uint8 numpy array as compressed RGBA PNG."""
    h, w, _ = rgba.shape
    raw = b"".join(b"\x02" + ((rgba[y].astype(np.int16) - (rgba[y - 1].astype(np.int16) if y > 0 else 0)) & 0xFF).astype(np.uint8).tobytes() for y in range(h))

    def chunk(t: bytes, d: bytes) -> bytes:
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def downsample_box(rgba: np.ndarray, target_size: int) -> np.ndarray:
    h, w, c = rgba.shape
    assert h == w and h % target_size == 0
    f = h // target_size
    return np.round(rgba.reshape(target_size, f, target_size, f, c).mean(axis=(1, 3))).astype(np.uint8)


def bake_skin(skin_id: int, fbx_path: str, assets_dir: str, remy_bones: list, target_height_m: float = 1.72):
    nodes = parse_fbx(fbx_path)
    objs = [n for n in nodes if n[0] == "Objects"][0]
    conns = [n for n in nodes if n[0] == "Connections"][0]
    by_id = {c[1][0]: c for c in objs[2] if c[1] and isinstance(c[1][0], int)}

    # 1. Collect skeleton LimbNode Models (strip any mixamorigN: prefix)
    models = {}
    name_to_id = {}
    parent_of = {}
    for c in objs[2]:
        if c[0] == "Model" and c[1][2] == "LimbNode":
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

    # Build canonical 67-bone list matching tools/player_bones.json
    # Insert virtual LeftEye/RightEye leaf bones under Head if missing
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

    # Map Geometry -> Model -> Material -> Diffuse Video Content
    geom_to_model = {}
    model_to_mat = {}
    mat_to_diff_vid = {}
    tex_to_vid = {}
    for conn in conns[2]:
        if conn[1][0] == "OO" and conn[1][1] in by_id and conn[1][2] in by_id:
            a, b = by_id[conn[1][1]], by_id[conn[1][2]]
            if a[0] == "Geometry" and b[0] == "Model":
                geom_to_model[a[1][0]] = b[1][1].split("\x00")[0]
            elif a[0] == "Material" and b[0] == "Model":
                model_to_mat[b[1][1].split("\x00")[0]] = a[1][1].split("\x00")[0]
            elif a[0] == "Video" and b[0] == "Texture":
                tex_to_vid[b[1][0]] = a[1][0]
    for conn in conns[2]:
        if len(conn[1]) >= 4 and conn[1][0] == "OP" and conn[1][1] in by_id and conn[1][2] in by_id:
            a, b = by_id[conn[1][1]], by_id[conn[1][2]]
            if a[0] == "Texture" and b[0] == "Material" and "Diffuse" in conn[1][3]:
                vid = tex_to_vid.get(a[1][0])
                if vid is not None:
                    mat_to_diff_vid[b[1][1].split("\x00")[0]] = vid

    # Separate body-atlas geometries (1001_Diffuse) and hair geometry (1002_Diffuse)
    geoms = {}
    body_vid = None
    hair_vid = None
    for c in objs[2]:
        if c[0] == "Geometry" and c[1][0] in geom_to_model:
            mn = geom_to_model[c[1][0]]
            mat = model_to_mat.get(mn, "")
            vid = mat_to_diff_vid.get(mat)
            if "Eyelash" in mn or "Eyelassh" in mn:
                continue  # skip eye-lash micro cards
            geoms[mn] = (c, mat)
            if mat.endswith("_hair"):
                hair_vid = vid
            else:
                body_vid = vid

    # Scale soles -> crown using Body & Shoe geometries (ignore big hair puffs)
    min_y_raw, max_y_raw = 1e9, -1e9
    for mn, (g, mat) in geoms.items():
        if mat.endswith("_hair"):
            continue
        vs = [ch[1][0] for ch in g[2] if ch[0] == "Vertices"][0]
        ys = vs[1::3]
        min_y_raw = min(min_y_raw, min(ys))
        max_y_raw = max(max_y_raw, max(ys))
    scale_m = target_height_m / (max_y_raw - min_y_raw)
    y_shift_m = -min_y_raw * scale_m

    S = np.diag([-1.0, 1.0, 1.0, 1.0])
    w_bind = [None] * len(remy_bones)
    # Topological evaluate via depth-first on parent0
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
            # Dummy Eye bone relative to Head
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

    # Map Skin -> Geometry and Cluster -> Skin -> canonical bone index (0..66)
    skin_to_geom = {}
    cluster_to_skin = {}
    cluster_to_bone = {}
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

    head_bones = {remy_idx[b] for b in ("Head", "HeadTop_End", "LeftEye", "RightEye") if b in remy_idx}
    neck_idx = remy_idx["Neck"]
    arm_bones = {
        i for i, b in enumerate(remy_bones)
        if b.startswith("LeftArm") or b.startswith("LeftForeArm") or b.startswith("LeftHand")
        or b.startswith("RightArm") or b.startswith("RightForeArm") or b.startswith("RightHand")
    }
    shoulder_bones = {remy_idx["LeftShoulder"], remy_idx["RightShoulder"]}

    vmap = {}
    vlist = []
    body_idx = []
    arms_idx = []
    full_idx = []

    for mn, (g, mat) in geoms.items():
        gid = g[1][0]
        is_hair = mat.endswith("_hair")
        is_top_or_body = ("Body" in mn or "Shirt" in mn or "Suit" in mn or "Sweater" in mn)
        raw_verts = [ch[1][0] for ch in g[2] if ch[0] == "Vertices"][0]
        pvi = [ch[1][0] for ch in g[2] if ch[0] == "PolygonVertexIndex"][0]
        nrm_node = [ch for ch in g[2] if ch[0] == "LayerElementNormal"][0]
        nrm = [x[1][0] for x in nrm_node[2] if x[0] == "Normals"][0]
        nrm_map = [x[1][0] for x in nrm_node[2] if x[0] == "MappingInformationType"][0]
        uv_node = [ch for ch in g[2] if ch[0] == "LayerElementUV"][0]
        uvs = [x[1][0] for x in uv_node[2] if x[0] == "UV"][0]
        uv_idx = [x[1][0] for x in uv_node[2] if x[0] == "UVIndex"][0]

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
        ctrl_is_head = [False] * nv_ctrl
        ctrl_is_arm = [False] * nv_ctrl
        ctrl_arm_only = [False] * nv_ctrl
        for vi in range(nv_ctrl):
            lst = sorted(ctrl_weights[vi], key=lambda x: -x[1])[:4]
            s = sum(w for _, w in lst) or 1.0
            j = [b for b, _ in lst] + [0] * (4 - len(lst))
            w = [wt / s for _, wt in lst] + [0.0] * (4 - len(lst))
            ctrl_jw.append((j, w))
            aw = sum(wt for b, wt in lst if b in arm_bones) / s
            sw = sum(wt for b, wt in lst if b in shoulder_bones) / s
            if aw > 0.18 or sw > 0.45:
                ctrl_is_arm[vi] = True
            if aw > 0.35:
                ctrl_arm_only[vi] = True
            py_m = raw_verts[3 * vi + 1] * scale_m + y_shift_m
            hw = sum(wt for b, wt in lst if b in head_bones) / s
            nw = sum(wt for b, wt in lst if b == neck_idx) / s
            if hw > 0.08 or (nw > 0.35 and py_m > 1.43) or py_m > 1.44:
                ctrl_is_head[vi] = True

        polys, cur = [], []
        for idx in pvi:
            if idx < 0:
                cur.append(~idx)
                polys.append(cur)
                cur = []
            else:
                cur.append(idx)

        u_off = 0.5 if is_hair else 0.0
        k = 0
        for p in polys:
            is_head = is_hair or any(ctrl_is_head[vi] for vi in p)
            is_arm_body = is_top_or_body and any(ctrl_is_arm[vi] for vi in p)
            is_detached_arm = is_top_or_body and (not is_head) and all(ctrl_arm_only[vi] for vi in p)
            skip_body = is_head or is_arm_body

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

                key = (mn, vi, round(nx, 2), round(ny, 2), round(nz, 2), round(u_atlas, 3), round(v_atlas, 3))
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
                a, b, c_ = tri[0], tri[t + 1], tri[t]
                full_idx.extend((a, b, c_))
                if not skip_body:
                    body_idx.extend((a, b, c_))
                if is_detached_arm:
                    arms_idx.extend((a, b, c_))
            k += len(p)

    assert len(vlist) <= 65535, f"Skin {skin_id} exceeded uint16 limit: {len(vlist)}"

    # Pack 512x256 RGBA atlas (left 256x256 = 1001_Diffuse opaque, right 256x256 = 1002_Diffuse hair RGBA)
    body_png = [ch[1][0] for ch in by_id[body_vid][2] if ch[0] == "Content"][0]
    hair_png = [ch[1][0] for ch in by_id[hair_vid][2] if ch[0] == "Content"][0]
    b_rgba = downsample_box(decode_png_rgba(body_png), 256)
    b_rgba[:, :, 3] = 255
    h_rgba = downsample_box(decode_png_rgba(hair_png), 256)
    atlas = np.concatenate([b_rgba, h_rgba], axis=1)
    atlas_bytes = encode_png_rgba(atlas)

    vo = bytearray()
    for v in vlist:
        vo.extend(struct.pack("<16f", *v))

    def write_f(name: str, data: bytes):
        path = os.path.join(assets_dir, name)
        with open(path, "wb") as f:
            f.write(data)
        return len(data)

    sk_b = write_f(f"skin{skin_id}_skel.bin", skel_out)
    v_b = write_f(f"skin{skin_id}_verts.bin", bytes(vo))
    bi_b = write_f(f"skin{skin_id}_body_idx.bin", struct.pack(f"<{len(body_idx)}H", *body_idx))
    ai_b = write_f(f"skin{skin_id}_arms_idx.bin", struct.pack(f"<{len(arms_idx)}H", *arms_idx))
    fi_b = write_f(f"skin{skin_id}_full_idx.bin", struct.pack(f"<{len(full_idx)}H", *full_idx))
    tx_b = write_f(f"skin{skin_id}_albedo.png", atlas_bytes)

    total = sk_b + v_b + bi_b + ai_b + fi_b + tx_b
    head_y = float(w_bind[remy_idx["Head"]][1, 3])
    print(f"Skin {skin_id} ({os.path.basename(fbx_path)}): verts={len(vlist)} ({v_b/1024:.0f}K) "
          f"tris full/body/arms={len(full_idx)//3}/{len(body_idx)//3}/{len(arms_idx)//3} "
          f"atlas={tx_b/1024:.0f}K total={total/1024:.0f}K headY={head_y:.3f}")


if __name__ == "__main__":
    with open("/Users/jared/horror/tools/player_bones.json") as f:
        remy_bones = json.load(f)
    char_dir = "/Users/jared/horror/assets/Playable Characters"
    assets_dir = "/Users/jared/horror/assets"
    for sid, fname, _label in SKINS:
        bake_skin(sid, os.path.join(char_dir, fname), assets_dir, remy_bones)
