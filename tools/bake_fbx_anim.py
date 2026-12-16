#!/usr/bin/env python3
"""Retarget a Mixamo FBX animation onto assets/wraith_skel.bin and bake a compact loopable clip."""

import json
import math
import os
import struct
import sys
import zlib
import numpy as np


def read_fbx_prop(buf: bytes, p: int):
    t = chr(buf[p])
    p += 1
    if t == "Y":
        return t, struct.unpack_from("<h", buf, p)[0], p + 2
    if t == "C":
        return t, buf[p] != 0, p + 1
    if t == "I":
        return t, struct.unpack_from("<i", buf, p)[0], p + 4
    if t == "F":
        return t, struct.unpack_from("<f", buf, p)[0], p + 4
    if t == "D":
        return t, struct.unpack_from("<d", buf, p)[0], p + 8
    if t == "L":
        return t, struct.unpack_from("<q", buf, p)[0], p + 8
    if t in "SR":
        n = struct.unpack_from("<I", buf, p)[0]
        p += 4
        v = buf[p : p + n]
        if t == "S":
            v = v.decode("utf-8", "replace")
        return t, v, p + n
    if t in "fidlcb":
        arr_len, enc, comp_len = struct.unpack_from("<3I", buf, p)
        p += 12
        raw = buf[p : p + comp_len]
        p += comp_len
        if enc == 1:
            raw = zlib.decompress(raw)
        fmt_map = {"f": "f", "i": "i", "d": "d", "l": "q", "c": "B", "b": "B"}
        vals = struct.unpack(f"<{arr_len}{fmt_map[t]}", raw) if arr_len else ()
        return t, vals, p
    raise ValueError(f"Unknown FBX property type {t!r}")


def read_fbx_node(buf: bytes, p: int, is64: bool):
    if is64:
        end_off, num_props, _prop_len, name_len = struct.unpack_from("<3QB", buf, p)
        p += 25
    else:
        end_off, num_props, _prop_len, name_len = struct.unpack_from("<3IB", buf, p)
        p += 13
    if end_off == 0:
        return None, p
    name = buf[p : p + name_len].decode("utf-8", "replace")
    p += name_len
    props = []
    for _ in range(num_props):
        _, v, p = read_fbx_prop(buf, p)
        props.append(v)
    children = []
    null_size = 25 if is64 else 13
    while p < end_off - null_size:
        ch, p = read_fbx_node(buf, p, is64)
        if ch is None:
            break
        children.append(ch)
    return (name, props, children), end_off


def parse_fbx(path: str):
    with open(path, "rb") as f:
        data = f.read()
    assert data[:20].lower() == b"kaydara fbx binary  ", "Expected binary FBX"
    version = struct.unpack_from("<I", data, 23)[0]
    is64 = version >= 7500
    pos = 27
    nodes = []
    null_size = 25 if is64 else 13
    while pos < len(data) - null_size:
        nd, pos = read_fbx_node(data, pos, is64)
        if nd is None:
            break
        nodes.append(nd)
    return nodes


def euler_xyz(deg):
    rx, ry, rz = [math.radians(a) for a in deg]
    cx, sx = math.cos(rx), math.sin(rx)
    cy, sy = math.cos(ry), math.sin(ry)
    cz, sz = math.cos(rz), math.sin(rz)
    rxm = np.array([[1.0, 0.0, 0.0], [0.0, cx, -sx], [0.0, sx, cx]])
    rym = np.array([[cy, 0.0, sy], [0.0, 1.0, 0.0], [-sy, 0.0, cy]])
    rzm = np.array([[cz, -sz, 0.0], [sz, cz, 0.0], [0.0, 0.0, 1.0]])
    return rzm @ rym @ rxm


def min_arc(u: np.ndarray, v: np.ndarray) -> np.ndarray:
    nu, nv = np.linalg.norm(u), np.linalg.norm(v)
    if nu < 1e-6 or nv < 1e-6:
        return np.eye(3)
    u = u / nu
    v = v / nv
    d = float(np.clip(np.dot(u, v), -1.0, 1.0))
    if d > 0.99999:
        return np.eye(3)
    if d < -0.99999:
        ax = np.cross(u, [1.0, 0.0, 0.0]) if abs(u[0]) < 0.9 else np.cross(u, [0.0, 1.0, 0.0])
        ax /= np.linalg.norm(ax)
        return -np.eye(3) + 2.0 * np.outer(ax, ax)
    c = np.cross(u, v)
    k = np.array([[0.0, -c[2], c[1]], [c[2], 0.0, -c[0]], [-c[1], c[0], 0.0]])
    return np.eye(3) + k + (k @ k) / (1.0 + d)


def mat3_to_quat(m: np.ndarray):
    """Convert orthonormal 3x3 rotation matrix to unit quaternion (x, y, z, w)."""
    tr = float(m[0, 0] + m[1, 1] + m[2, 2])
    if tr > 0.0:
        s = math.sqrt(tr + 1.0) * 2.0
        w = 0.25 * s
        x = (m[2, 1] - m[1, 2]) / s
        y = (m[0, 2] - m[2, 0]) / s
        z = (m[1, 0] - m[0, 1]) / s
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = math.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2.0
        w = (m[2, 1] - m[1, 2]) / s
        x = 0.25 * s
        y = (m[0, 1] + m[1, 0]) / s
        z = (m[0, 2] + m[2, 0]) / s
    elif m[1, 1] > m[2, 2]:
        s = math.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2.0
        w = (m[0, 2] - m[2, 0]) / s
        x = (m[0, 1] + m[1, 0]) / s
        y = 0.25 * s
        z = (m[1, 2] + m[2, 1]) / s
    else:
        s = math.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2.0
        w = (m[1, 0] - m[0, 1]) / s
        x = (m[0, 2] + m[2, 0]) / s
        y = (m[1, 2] + m[2, 1]) / s
        z = 0.25 * s
    n = math.sqrt(x * x + y * y + z * z + w * w)
    return (x / n, y / n, z / n, w / n)


def quat_to_mat3(q):
    x, y, z, w = q
    xx, yy, zz = x * x, y * y, z * z
    xy, xz, yz = x * y, x * z, y * z
    wx, wy, wz = w * x, w * y, w * z
    return np.array([
        [1.0 - 2.0 * (yy + zz), 2.0 * (xy - wz), 2.0 * (xz + wy)],
        [2.0 * (xy + wz), 1.0 - 2.0 * (xx + zz), 2.0 * (yz - wx)],
        [2.0 * (xz - wy), 2.0 * (yz + wx), 1.0 - 2.0 * (xx + yy)],
    ])


def bake_fbx_to_wraith(
    fbx_path: str,
    skel_path: str,
    out_path: str,
    num_frames: int = 48,
    y_offset: float = 0.19,
    start_s: float = 0.0,
    end_s: float = -1.0,
    include_root_z: bool = False,
    bake_cadence: bool = False,
):
    with open(skel_path, "rb") as f:
        wdata = f.read()
    wcount = struct.unpack_from("<I", wdata, 0)[0]
    wparents = [0] * (wcount + 1)
    wlocal = [None] * (wcount + 1)
    wwr = [None] * (wcount + 1)
    for i in range(1, wcount + 1):
        off = 16 + (i - 1) * 144
        p = struct.unpack_from("<i", wdata, off)[0] + 1
        wparents[i] = p
        m = np.array(struct.unpack_from("<16f", wdata, off + 16)).reshape(4, 4).T
        wlocal[i] = m
        wwr[i] = wwr[p] @ m if p > 0 else m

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
                        k = p[1][0]
                        if k in props:
                            props[k] = [float(v) for v in p[1][4:7]]
            models[mid] = {"id": mid, "name": mname, "props": props}
            name_to_id[mname] = mid
    for conn in conns[2]:
        if conn[1][0] == "OO" and conn[1][1] in models and conn[1][2] in models:
            parent_of[conn[1][1]] = conn[1][2]

    # Pick the Mixamo stack with actual curve duration (prefer mixamo.com layer if present)
    stacks = [c for c in objs[2] if c[0] == "AnimationStack"]
    target_stack = next((s for s in stacks if "mixamo" in s[1][1].lower()), stacks[-1])
    target_layers = [c[1][1] for c in conns[2] if c[1][0] == "OO" and c[1][2] == target_stack[1][0]]
    layer_id = target_layers[0]
    duration = 1.0
    for ch in target_stack[2]:
        if ch[0] == "Properties70":
            for p in ch[2]:
                if p[1][0] == "LocalStop":
                    duration = float(p[1][4]) / 46186158000.0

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

    order = []
    visited = set()

    def dfs(mid):
        if mid in visited:
            return
        if mid in parent_of:
            dfs(parent_of[mid])
        visited.add(mid)
        order.append(mid)

    for mid in models:
        dfs(mid)

    w_bind = {}
    for mid in order:
        pr = models[mid]["props"]
        m = np.eye(4)
        m[:3, :3] = euler_xyz(pr["PreRotation"]) @ euler_xyz(pr["Lcl Rotation"])
        m[:3, 3] = pr["Lcl Translation"]
        w_bind[mid] = w_bind[parent_of[mid]] @ m if mid in parent_of else m

    hips_bind_y = w_bind[name_to_id["Hips"]][1, 3] / 100.0
    hips_bind_z = w_bind[name_to_id["Hips"]][2, 3] / 100.0
    char_hips_y = float(wwr[1][1, 3]) if wcount > 0 else hips_bind_y
    scale_hips = (char_hips_y / hips_bind_y) if hips_bind_y > 1e-4 else 1.0
    clip_end = duration if end_s <= 0.0 else min(duration, end_s)
    clip_dur = max(0.05, clip_end - start_s)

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
        return w

    bones_json = os.path.join(os.path.dirname(os.path.abspath(__file__)), "wraith_bones.json")
    if os.path.exists(bones_json):
        with open(bones_json) as f:
            bnames = json.load(f)
        bmap = {i + 1: bn for i, bn in enumerate(bnames) if i + 1 <= wcount and bn in name_to_id}
    else:
        bmap = {
            2: "Hips", 3: "Spine", 6: "Spine1", 9: "Spine1", 12: "Spine2",
            15: "Neck", 20: "Head",
            4: "RightUpLeg", 7: "RightLeg", 10: "RightFoot", 13: "RightToeBase",
            5: "LeftUpLeg", 8: "LeftLeg", 11: "LeftFoot", 14: "LeftToeBase",
            16: "LeftShoulder", 21: "LeftArm", 24: "LeftForeArm", 26: "LeftHand",
            17: "RightShoulder", 22: "RightArm", 25: "RightForeArm", 27: "RightHand",
            30: "LeftHandThumb1", 40: "LeftHandThumb2", 50: "LeftHandThumb3",
            31: "LeftHandPinky1", 41: "LeftHandPinky2", 51: "LeftHandPinky3",
            32: "LeftHandIndex1", 42: "LeftHandIndex2", 52: "LeftHandIndex3",
            33: "LeftHandRing1", 43: "LeftHandRing2", 53: "LeftHandRing3",
            34: "LeftHandMiddle1", 44: "LeftHandMiddle2", 54: "LeftHandMiddle3",
            35: "RightHandThumb1", 45: "RightHandThumb2", 55: "RightHandThumb3",
            36: "RightHandPinky1", 46: "RightHandPinky2", 56: "RightHandPinky3",
            37: "RightHandIndex1", 47: "RightHandIndex2", 57: "RightHandIndex3",
            38: "RightHandRing1", 48: "RightHandRing2", 58: "RightHandRing3",
            39: "RightHandMiddle1", 49: "RightHandMiddle2", 59: "RightHandMiddle3",
        }

    wchild = {}
    for w in range(1, wcount + 1):
        kids = [c for c in range(1, wcount + 1) if wparents[c] == w]
        bn = bmap.get(w, "")
        if bn == "Hips" and len(kids) > 1:
            spine_id = next((k for k in kids if bmap.get(k) == "Spine"), kids[0])
            wchild[w] = spine_id
        elif bn == "LeftHand" and len(kids) > 1:
            wchild[w] = next((k for k in kids if bmap.get(k) == "LeftHandMiddle1"), kids[0])
        elif bn == "RightHand" and len(kids) > 1:
            wchild[w] = next((k for k in kids if bmap.get(k) == "RightHandMiddle1"), kids[0])
        elif kids:
            wchild[w] = kids[0]

    mchild_map = {
        "Hips": "Spine", "Spine": "Spine1", "Spine1": "Spine2", "Spine2": "Neck", "Neck": "Head", "Head": "HeadTop_End",
        "LeftShoulder": "LeftArm", "LeftArm": "LeftForeArm", "LeftForeArm": "LeftHand", "LeftHand": "LeftHandMiddle1",
        "RightShoulder": "RightArm", "RightArm": "RightForeArm", "RightForeArm": "RightHand", "RightHand": "RightHandMiddle1",
        "LeftUpLeg": "LeftLeg", "LeftLeg": "LeftFoot", "LeftFoot": "LeftToeBase", "LeftToeBase": "LeftToe_End",
        "RightUpLeg": "RightLeg", "RightLeg": "RightFoot", "RightFoot": "RightToeBase", "RightToeBase": "RightToe_End",
    }
    for side in ("Left", "Right"):
        for fn in ("Thumb", "Index", "Middle", "Ring", "Pinky"):
            mchild_map[f"{side}Hand{fn}1"] = f"{side}Hand{fn}2"
            mchild_map[f"{side}Hand{fn}2"] = f"{side}Hand{fn}3"
            mchild_map[f"{side}Hand{fn}3"] = f"{side}Hand{fn}4"

    a_align = {}
    for w, mn in bmap.items():
        if any(k in mn for k in ("Arm", "ForeArm", "Hand", "Thumb", "Index", "Middle", "Ring", "Pinky")):
            wc = wchild.get(w)
            mc = mchild_map.get(mn)
            if wc and mc and mc in name_to_id:
                uw = wwr[wc][:3, 3] - wwr[w][:3, 3]
                um = w_bind[name_to_id[mc]][:3, 3] - w_bind[name_to_id[mn]][:3, 3]
                a_align[w] = min_arc(uw, um)
            else:
                a_align[w] = np.eye(3)
        else:
            a_align[w] = np.eye(3)

    hips_samples = []
    wm_samples = []
    for k in range(num_frames):
        denom = max(1, num_frames - 1) if include_root_z else num_frames
        t = start_s + (k / denom) * clip_dur
        wm = eval_mix(t)
        wm_samples.append(wm)
        hips_samples.append(wm[name_to_id["Hips"]][:3, 3] / 100.0)

    cadences = [0.0] * num_frames
    if bake_cadence and num_frames >= 3:
        dt_step = clip_dur / max(1, num_frames)
        vels = np.zeros(num_frames, dtype=np.float64)
        for k in range(num_frames):
            k_prev = max(0, k - 1)
            k_next = min(num_frames - 1, k + 1)
            span = max(1e-4, (k_next - k_prev) * dt_step)
            vels[k] = max(0.0, (hips_samples[k_next][2] - hips_samples[k_prev][2]) / span)
        # Keep only the active arm-pull scoot surges; pause cleanly during arm-reach frames
        thresh = float(np.percentile(vels, 42))
        raw_pulse = np.maximum(0.0, vels - thresh) ** 1.35
        # Smooth with [0.25, 0.5, 0.25] periodic filter so transitions into/out of scoot feel weighty
        sm = 0.25 * np.roll(raw_pulse, 1) + 0.5 * raw_pulse + 0.25 * np.roll(raw_pulse, -1)
        mean_val = float(np.mean(sm))
        if mean_val > 1e-5:
            sm = sm / mean_val
        cadences = [float(x) for x in sm]
        print(f"Cadence stats: thresh={thresh*100:.1f} cm/s, min={min(cadences):.2f}, max={max(cadences):.2f}, zero_frac={sum(1 for c in cadences if c < 0.05)/num_frames:.2f}")

    out = bytearray(struct.pack("<IIff", num_frames, wcount, clip_dur, 0.0))
    for k in range(num_frames):
        wm = wm_samples[k]
        mix_hips = hips_samples[k]
        root_x = float(mix_hips[0] * scale_hips)
        root_y = float((mix_hips[1] - hips_bind_y) * scale_hips + y_offset)
        root_z = float((mix_hips[2] - hips_bind_z) * scale_hips) if include_root_z else 0.0
        out.extend(struct.pack("<ffff", root_x, root_y, root_z, cadences[k]))

        ww = [None] * (wcount + 1)
        for w in range(1, wcount + 1):
            p = wparents[w]
            if w in bmap:
                mid = name_to_id[bmap[w]]
                d_m = wm[mid][:3, :3] @ w_bind[mid][:3, :3].T
                r_target = (d_m @ a_align[w]) @ wwr[w][:3, :3]
                parent_rot = ww[p][:3, :3] if p > 0 else np.eye(3)
                r_base = parent_rot @ wlocal[w][:3, :3]
                r_delta = r_base.T @ r_target
                m_delta = np.eye(4)
                m_delta[:3, :3] = r_delta
                lmat = wlocal[w] @ m_delta
                q = mat3_to_quat(r_delta)
                # Ensure shortest-path continuity relative to previous frame
                out.extend(struct.pack("<ffff", *q))
            else:
                lmat = wlocal[w]
                out.extend(struct.pack("<ffff", 0.0, 0.0, 0.0, 1.0))
            ww[w] = ww[p] @ lmat if p > 0 else lmat.copy()

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "wb") as f:
        f.write(out)
    print(f"Baked {num_frames} frames x {wcount} bones ({clip_dur:.3f}s) -> {out_path} ({len(out)} bytes)")


if __name__ == "__main__":
    fbx_in = sys.argv[1] if len(sys.argv) > 1 else "/Users/jared/horror/assets/running crawl.fbx"
    out_bin = sys.argv[2] if len(sys.argv) > 2 else "/Users/jared/horror/assets/wraith_crawl.bin"
    y_off = float(sys.argv[3]) if len(sys.argv) > 3 else 0.02
    n_frames = int(sys.argv[4]) if len(sys.argv) > 4 else 40
    s_t = float(sys.argv[5]) if len(sys.argv) > 5 else 0.0
    e_t = float(sys.argv[6]) if len(sys.argv) > 6 else -1.0
    use_rz = bool(int(sys.argv[7])) if len(sys.argv) > 7 else False
    use_cad = bool(int(sys.argv[8])) if len(sys.argv) > 8 else False
    bake_fbx_to_wraith(
        fbx_in,
        "/Users/jared/horror/assets/wraith_skel.bin",
        out_bin,
        num_frames=n_frames,
        y_offset=y_off,
        start_s=s_t,
        end_s=e_t,
        include_root_z=use_rz,
        bake_cadence=use_cad,
    )
