#!/usr/bin/env python3
"""Bake a Mixamo FBX animation onto Remy's assets/player_skel.bin (S-mirrored +X right, +Z fwd)."""

import json
import os
import struct
import sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bake_fbx_anim import euler_xyz, mat3_to_quat, parse_fbx


def bake_player_anim(
    fbx_path: str = "/Users/jared/horror/assets/Walking.fbx",
    skel_path: str = "/Users/jared/horror/assets/player_skel.bin",
    bones_json: str = "/Users/jared/horror/tools/player_bones.json",
    out_path: str = "/Users/jared/horror/assets/player_walk.bin",
    num_frames: int = 44,
    write_root_z: bool = False,
    use_abs: bool = False,
    clamp_end: bool = False,
):
    with open(skel_path, "rb") as f:
        pdata = f.read()
    pcount = struct.unpack_from("<I", pdata, 0)[0]
    pparents = [0] * (pcount + 1)
    plocal = [None] * (pcount + 1)
    pwr = [None] * (pcount + 1)
    for i in range(1, pcount + 1):
        off = 16 + (i - 1) * 144
        p = struct.unpack_from("<i", pdata, off)[0] + 1
        pparents[i] = p
        m = np.array(struct.unpack_from("<16f", pdata, off + 16)).reshape(4, 4).T
        plocal[i] = m
        pwr[i] = pwr[p] @ m if p > 0 else m

    with open(bones_json) as f:
        pnames = json.load(f)
    assert len(pnames) == pcount, f"Mismatch {len(pnames)} vs {pcount}"

    nodes = parse_fbx(fbx_path)
    objs = [n for n in nodes if n[0] == "Objects"][0]
    conns = [n for n in nodes if n[0] == "Connections"][0]
    by_id = {c[1][0]: c for c in objs[2] if c[1] and isinstance(c[1][0], int)}

    models, name_to_id, parent_of = {}, {}, {}
    for c in objs[2]:
        if c[0] == "Model" and "mixamorig:" in c[1][1]:
            mid = c[1][0]
            mname = c[1][1].split("\x00")[0].replace("mixamorig:", "")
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

    stacks = [c for c in objs[2] if c[0] == "AnimationStack"]
    target_stack = next((s for s in stacks if "mixamo" in s[1][1].lower()), stacks[-1])
    layer_id = [c[1][1] for c in conns[2] if c[1][0] == "OO" and c[1][2] == target_stack[1][0]][0]
    dur = 1.0
    for ch in target_stack[2]:
        if ch[0] == "Properties70":
            for p in ch[2]:
                if p[1][0] == "LocalStop":
                    dur = float(p[1][4]) / 46186158000.0

    layer_nodes = set(c[1][1] for c in conns[2] if c[1][0] == "OO" and c[1][2] == layer_id)
    anim_tr = {}
    for conn in conns[2]:
        if len(conn[1]) >= 4 and conn[1][0] == "OP" and conn[1][1] in layer_nodes and conn[1][2] in models:
            cn_id, mid, prop = conn[1][1], conn[1][2], conn[1][3]
            kind = "T" if "Translation" in prop else ("R" if "Rotation" in prop else None)
            if not kind:
                continue
            axes = {}
            for c2 in conns[2]:
                if len(c2[1]) >= 4 and c2[1][0] == "OP" and c2[1][2] == cn_id and c2[1][1] in by_id:
                    crv = by_id[c2[1][1]]
                    kt = [x[1][0] for x in crv[2] if x[0] == "KeyTime"][0]
                    kv = [x[1][0] for x in crv[2] if x[0] == "KeyValueFloat"][0]
                    axes[c2[1][3].split("|")[-1]] = (np.array(kt) / 46186158000.0, np.array(kv))
            anim_tr[(mid, kind)] = axes

    order, seen = [], set()

    def dfs(mid):
        if mid in seen:
            return
        if mid in parent_of:
            dfs(parent_of[mid])
        seen.add(mid)
        order.append(mid)

    if "Hips" in name_to_id:
        dfs(name_to_id["Hips"])
    for mid in sorted(models.keys()):
        dfs(mid)

    # Engine coordinate mirror matching bake_player_fbx.py: S = diag([-1, 1, 1, 1])
    S = np.diag([-1.0, 1.0, 1.0, 1.0])
    w_bind = {}
    for mid in order:
        pr = models[mid]["props"]
        m = np.eye(4)
        m[:3, :3] = euler_xyz(pr["PreRotation"]) @ euler_xyz(pr["Lcl Rotation"])
        m[:3, 3] = pr["Lcl Translation"]
        w_bind[mid] = w_bind[parent_of[mid]] @ m if mid in parent_of else m

    hips_bind_y = w_bind[name_to_id["Hips"]][1, 3] / 100.0
    char_hips_y = float(pwr[1][1, 3])
    scale_hips = (char_hips_y / hips_bind_y) if hips_bind_y > 1e-4 else 1.0

    # Verify mirrored bind orientation matches player_skel.bin
    w_bind_mir = {mid: S @ w_bind[mid] @ S for mid in order}
    max_err = max(
        np.max(np.abs(w_bind_mir[name_to_id[pnames[w - 1]]][:3, :3] - pwr[w][:3, :3]))
        for w in range(1, pcount + 1)
        if pnames[w - 1] in name_to_id
    )
    print(f"Bind-pose orientation max diff vs player_skel.bin: {max_err:.6f}")

    def eval_mix(t: float):
        w = {}
        for mid in order:
            pr = models[mid]["props"]
            tr = list(pr["Lcl Translation"])
            rt = list(pr["Lcl Rotation"])
            if (mid, "T") in anim_tr:
                for k, i in (("X", 0), ("Y", 1), ("Z", 2)):
                    if k in anim_tr[(mid, "T")]:
                        tr[i] = float(np.interp(t, *anim_tr[(mid, "T")][k]))
            if (mid, "R") in anim_tr:
                for k, i in (("X", 0), ("Y", 1), ("Z", 2)):
                    if k in anim_tr[(mid, "R")]:
                        rt[i] = float(np.interp(t, *anim_tr[(mid, "R")][k]))
            m = np.eye(4)
            m[:3, :3] = euler_xyz(pr["PreRotation"]) @ euler_xyz(rt)
            m[:3, 3] = tr
            w[mid] = w[parent_of[mid]] @ m if mid in parent_of else m
        return {mid: S @ w[mid] @ S for mid in order}

    out = bytearray(struct.pack("<IIff", num_frames, pcount, dur, 0.0))
    denom = max(1, num_frames - 1) if clamp_end else num_frames
    for k in range(num_frames):
        t = (k / denom) * dur
        wm = eval_mix(t)
        mix_hips = wm[name_to_id["Hips"]][:3, 3] / 100.0
        root_x = float(mix_hips[0] * scale_hips)
        root_y = float((mix_hips[1] - hips_bind_y) * scale_hips)
        root_z = float(mix_hips[2] * scale_hips) if write_root_z else 0.0
        out.extend(struct.pack("<ffff", root_x, root_y, root_z, 0.0))

        ww = [None] * (pcount + 1)
        for w in range(1, pcount + 1):
            p = pparents[w]
            bname = pnames[w - 1]
            if bname in name_to_id:
                mid = name_to_id[bname]
                if use_abs:
                    r_target = wm[mid][:3, :3]
                else:
                    d_m = wm[mid][:3, :3] @ w_bind_mir[mid][:3, :3].T
                    r_target = d_m @ pwr[w][:3, :3]
                parent_rot = ww[p][:3, :3] if p > 0 else np.eye(3)
                r_base = parent_rot @ plocal[w][:3, :3]
                r_delta = r_base.T @ r_target
                m_delta = np.eye(4)
                m_delta[:3, :3] = r_delta
                lmat = plocal[w] @ m_delta
                q = mat3_to_quat(r_delta)
                out.extend(struct.pack("<ffff", *q))
            else:
                lmat = plocal[w]
                out.extend(struct.pack("<ffff", 0.0, 0.0, 0.0, 1.0))
            ww[w] = ww[p] @ lmat if p > 0 else lmat.copy()

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(out)
    print(f"Baked {num_frames} frames x {pcount} bones ({dur:.3f}s) -> {out_path} ({len(out)} bytes)")


if __name__ == "__main__":
    bake_player_anim()
