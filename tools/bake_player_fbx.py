#!/usr/bin/env python3
"""Bake Mixamo Remy.fbx into player_skel.bin, player_verts.bin, player_idx.bin (headless FPS body)."""

import json
import math
import os
import struct
import sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bake_fbx_anim import euler_xyz, parse_fbx


# Map Remy geometry names -> quadrant inside 1024x1024 player_albedo.jpg
# Note GPU UV (0,0) = top-left:
#   Tops    -> top-left     u in [0.0, 0.5], v in [0.0, 0.5]
#   Bottoms -> top-right    u in [0.5, 1.0], v in [0.0, 0.5]
#   Shoes   -> bottom-left  u in [0.0, 0.5], v in [0.5, 1.0]
#   Body    -> bottom-right u in [0.5, 1.0], v in [0.5, 1.0]
QUADRANT_OFFSET = {
    "Tops": (0.0, 0.0),
    "Bottoms": (0.5, 0.0),
    "Shoes": (0.0, 0.5),
    "Body": (0.5, 0.5),
}


def bake_player(fbx_path: str = "/Users/jared/horror/assets/Remy.fbx", assets_dir: str = "/Users/jared/horror/assets", target_height_m: float = 1.72):
    nodes = parse_fbx(fbx_path)
    objs = [n for n in nodes if n[0] == "Objects"][0]
    conns = [n for n in nodes if n[0] == "Connections"][0]
    by_id = {c[1][0]: c for c in objs[2] if c[1] and isinstance(c[1][0], int)}

    # 1. Collect mixamorig skeleton Models and topological order (Hips first)
    models = {}
    name_to_id = {}
    parent_of = {}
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

    order = []
    seen = set()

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

    mid_to_idx0 = {mid: i for i, mid in enumerate(order)}
    bone_names = [models[mid]["name"] for mid in order]
    assert len(bone_names) <= 69, f"Too many bones ({len(bone_names)}) for 69-bone UBO"

    # Compute overall raw Y bounds from Shoes + Body so soles sit at y=0 and eyes ~1.60m
    geoms_wanted = {}
    for c in objs[2]:
        if c[0] == "Geometry":
            nm = c[1][1].split("\x00")[0]
            if nm in QUADRANT_OFFSET:
                geoms_wanted[nm] = c

    min_y_raw, max_y_raw = 1e9, -1e9
    for c in geoms_wanted.values():
        vs = [ch[1][0] for ch in c[2] if ch[0] == "Vertices"][0]
        ys = vs[1::3]
        min_y_raw = min(min_y_raw, min(ys))
        max_y_raw = max(max_y_raw, max(ys))

    scale_m = target_height_m / (max_y_raw - min_y_raw)
    y_shift_m = -min_y_raw * scale_m

    # Convert Mixamo right-handed (+X=left, +Z=fwd) into engine view coordinates (+X=right, +Z=fwd)
    S = np.diag([-1.0, 1.0, 1.0, 1.0])

    # Evaluate bind pose world matrices in meters (verified exact match to Cluster TransformLink)
    w_bind = {}
    for mid in order:
        pr = models[mid]["props"]
        m = np.eye(4)
        m[:3, :3] = euler_xyz(pr["PreRotation"]) @ euler_xyz(pr["Lcl Rotation"])
        m[:3, 3] = np.array(pr["Lcl Translation"]) * scale_m
        if mid in parent_of:
            w_bind[mid] = w_bind[parent_of[mid]] @ m
        else:
            m[1, 3] += y_shift_m
            w_bind[mid] = m

    for mid in order:
        w_bind[mid] = S @ w_bind[mid] @ S

    skel_out = bytearray(struct.pack("<IIII", len(order), 0, 0, 0))
    for i, mid in enumerate(order):
        p_idx0 = mid_to_idx0[parent_of[mid]] if mid in parent_of else -1
        wr = w_bind[mid]
        lmat = (np.linalg.inv(w_bind[parent_of[mid]]) @ wr) if mid in parent_of else wr.copy()
        ibm = np.linalg.inv(wr)
        skel_out.extend(struct.pack("<iiii", p_idx0, 0, 0, 0))
        skel_out.extend(struct.pack("<16f", *lmat.T.reshape(-1)))
        skel_out.extend(struct.pack("<16f", *ibm.T.reshape(-1)))

    # Map Skin -> Geometry and Cluster -> Skin -> Bone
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
                cluster_to_bone[d_id] = mid_to_idx0[s_id]

    head_bones = {bone_names.index(b) for b in ("Head", "HeadTop_End", "LeftEye", "RightEye") if b in bone_names}
    neck_idx = bone_names.index("Neck") if "Neck" in bone_names else -1

    vert_map = {}
    verts_list = []
    indices = []

    for gname in ("Tops", "Bottoms", "Shoes", "Body"):
        g = geoms_wanted[gname]
        gid = g[1][0]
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
        for vi in range(nv_ctrl):
            lst = sorted(ctrl_weights[vi], key=lambda x: -x[1])[:4]
            s = sum(w for _, w in lst) or 1.0
            j = [b for b, _ in lst] + [0] * (4 - len(lst))
            w = [wt / s for _, wt in lst] + [0.0] * (4 - len(lst))
            ctrl_jw.append((j, w))
            if gname == "Body":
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

        q_u, q_v = QUADRANT_OFFSET[gname]
        k = 0
        for p in polys:
            skip_poly = gname == "Body" and any(ctrl_is_head[vi] for vi in p)
            tri_corners = []
            for vi in p:
                if not skip_poly:
                    ui = uv_idx[k]
                    if nrm_map == "ByVertice":
                        nx, ny, nz = -nrm[3 * vi], nrm[3 * vi + 1], nrm[3 * vi + 2]
                    else:
                        nx, ny, nz = -nrm[3 * k], nrm[3 * k + 1], nrm[3 * k + 2]
                    nl = math.sqrt(nx * nx + ny * ny + nz * nz) or 1.0
                    nx, ny, nz = nx / nl, ny / nl, nz / nl

                    u0 = max(0.004, min(0.996, uvs[2 * ui]))
                    v0 = max(0.004, min(0.996, 1.0 - uvs[2 * ui + 1]))
                    u_atlas = q_u + u0 * 0.5
                    v_atlas = q_v + v0 * 0.5

                    key = (gname, vi, round(nx, 3), round(ny, 3), round(nz, 3), round(u_atlas, 4), round(v_atlas, 4))
                    idx_out = vert_map.get(key)
                    if idx_out is None:
                        px = -raw_verts[3 * vi] * scale_m
                        py = raw_verts[3 * vi + 1] * scale_m + y_shift_m
                        pz = raw_verts[3 * vi + 2] * scale_m
                        j, w = ctrl_jw[vi]
                        idx_out = len(verts_list)
                        vert_map[key] = idx_out
                        verts_list.append((px, py, pz, u_atlas, nx, ny, nz, v_atlas, *j, *w))
                    tri_corners.append(idx_out)
                k += 1

            if not skip_poly:
                for t in range(1, len(tri_corners) - 1):
                    indices.extend((tri_corners[0], tri_corners[t + 1], tri_corners[t]))

    assert len(verts_list) <= 65535, f"Too many vertices ({len(verts_list)}) for uint16"

    v_out = bytearray()
    for v in verts_list:
        v_out.extend(struct.pack("<16f", *v))
    i_out = struct.pack(f"<{len(indices)}H", *indices)

    with open(os.path.join(assets_dir, "player_skel.bin"), "wb") as f:
        f.write(skel_out)
    with open(os.path.join(assets_dir, "player_verts.bin"), "wb") as f:
        f.write(v_out)
    with open(os.path.join(assets_dir, "player_idx.bin"), "wb") as f:
        f.write(i_out)

    with open("/Users/jared/horror/tools/player_bones.json", "w") as f:
        json.dump(bone_names, f, indent=2)

    print(f"Baked Remy FPS player: {len(order)} bones, {len(verts_list)} verts ({len(v_out)/1024:.1f} KiB), {len(indices)//3} tris ({len(i_out)/1024:.1f} KiB)")
    print(f"Height scale={scale_m:.6f}, Eye bones y={[round(float(w_bind[name_to_id[e]][1,3]), 3) for e in ('LeftEye','RightEye') if e in name_to_id]}")
    pb_names = {
        "hips": "Hips", "spine": "Spine", "spine1": "Spine1", "spine2": "Spine2", "neck": "Neck", "head": "Head",
        "lShoulder": "LeftShoulder", "lUpperArm": "LeftArm", "lForearm": "LeftForeArm", "lHand": "LeftHand",
        "rShoulder": "RightShoulder", "rUpperArm": "RightArm", "rForearm": "RightForeArm", "rHand": "RightHand",
        "lThigh": "LeftUpLeg", "lShin": "LeftLeg", "lFoot": "LeftFoot", "lToe": "LeftToeBase",
        "rThigh": "RightUpLeg", "rShin": "RightLeg", "rFoot": "RightFoot", "rToe": "RightToeBase",
    }
    print("PB (1-based):", {k: bone_names.index(v) + 1 for k, v in pb_names.items() if v in bone_names})
    print("LFingers (1-based):", {b: bone_names.index(b) + 1 for b in bone_names if b.startswith("LeftHand") and b != "LeftHand"})
    print("RFingers (1-based):", {b: bone_names.index(b) + 1 for b in bone_names if b.startswith("RightHand") and b != "RightHand"})


if __name__ == "__main__":
    bake_player()
