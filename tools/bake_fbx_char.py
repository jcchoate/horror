#!/usr/bin/env python3
"""Bake a Mixamo binary FBX character (With Skin) into wraith_skel.bin, wraith_verts.bin, wraith_idx.bin."""

import json
import math
import os
import struct
import sys
import numpy as np

from bake_fbx_anim import euler_xyz, parse_fbx


def bake_character(fbx_path: str, assets_dir: str = "/Users/jared/horror/assets", target_height_m: float = 1.70):
    nodes = parse_fbx(fbx_path)
    objs = [n for n in nodes if n[0] == "Objects"][0]
    conns = [n for n in nodes if n[0] == "Connections"][0]
    by_id = {c[1][0]: c for c in objs[2] if c[1] and isinstance(c[1][0], int)}

    # 1. Collect mixamorig skeleton Models and hierarchy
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

    # Topological order (Hips first, parents always before children)
    order = []
    seen = set()

    def dfs(mid):
        if mid in seen:
            return
        if mid in parent_of:
            dfs(parent_of[mid])
        seen.add(mid)
        order.append(mid)

    # Start from Hips to guarantee root is bone index 0 (1-based: 1)
    if "Hips" in name_to_id:
        dfs(name_to_id["Hips"])
    for mid in sorted(models.keys()):
        dfs(mid)

    mid_to_idx0 = {mid: i for i, mid in enumerate(order)}
    bone_names = [models[mid]["name"] for mid in order]

    # 2. Load geometry & scale to target_height_m with soles at y = 0
    geom = [c for c in objs[2] if c[0] == "Geometry"][0]
    raw_verts = [ch[1][0] for ch in geom[2] if ch[0] == "Vertices"][0]
    pvi = [ch[1][0] for ch in geom[2] if ch[0] == "PolygonVertexIndex"][0]
    nrm = [x[1][0] for x in [ch for ch in geom[2] if ch[0] == "LayerElementNormal"][0][2] if x[0] == "Normals"][0]
    uv_node = [ch for ch in geom[2] if ch[0] == "LayerElementUV"][0]
    uvs = [x[1][0] for x in uv_node[2] if x[0] == "UV"][0]
    uv_idx = [x[1][0] for x in uv_node[2] if x[0] == "UVIndex"][0]
    mats = [x[1][0] for x in [ch for ch in geom[2] if ch[0] == "LayerElementMaterial"][0][2] if x[0] == "Materials"][0]

    ys_raw = raw_verts[1::3]
    min_y_cm, max_y_cm = min(ys_raw), max(ys_raw)
    scale_m = target_height_m / (max_y_cm - min_y_cm)
    y_shift_m = -min_y_cm * scale_m

    # Evaluate bind-pose world matrices in meters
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

    # Override with BindPose if available for exact skinning alignment
    poses = [c for c in objs[2] if c[0] == "Pose"]
    if poses:
        for ch in poses[0][2]:
            if ch[0] == "PoseNode":
                nid = [x[1][0] for x in ch[2] if x[0] == "Node"][0]
                if nid in models:
                    pm = np.array([x[1][0] for x in ch[2] if x[0] == "Matrix"][0]).reshape(4, 4).T.copy()
                    pm[:3, 3] = pm[:3, 3] * scale_m
                    pm[1, 3] += y_shift_m
                    w_bind[nid] = pm

    # Build wraith_skel.bin (column-major Mat4 layout matching game.luau readMat4)
    skel_out = bytearray(struct.pack("<IIII", len(order), 0, 0, 0))
    for i, mid in enumerate(order):
        p_idx0 = mid_to_idx0[parent_of[mid]] if mid in parent_of else -1
        wr = w_bind[mid]
        if mid in parent_of:
            lmat = np.linalg.inv(w_bind[parent_of[mid]]) @ wr
        else:
            lmat = wr.copy()
        ibm = np.linalg.inv(wr)
        skel_out.extend(struct.pack("<iiii", p_idx0, 0, 0, 0))
        skel_out.extend(struct.pack("<16f", *lmat.T.reshape(-1)))
        skel_out.extend(struct.pack("<16f", *ibm.T.reshape(-1)))

    # 3. Gather skin cluster weights per control point
    nv_ctrl = len(raw_verts) // 3
    ctrl_weights = [[] for _ in range(nv_ctrl)]
    for conn in conns[2]:
        if conn[1][0] == "OO" and conn[1][1] in models and conn[1][2] in by_id:
            dn = by_id[conn[1][2]]
            if dn[0] == "Deformer" and dn[1][2] == "Cluster":
                b_idx0 = mid_to_idx0[conn[1][1]]
                idxs = next((x[1][0] for x in dn[2] if x[0] == "Indexes"), ())
                wts = next((x[1][0] for x in dn[2] if x[0] == "Weights"), ())
                for vi, wt in zip(idxs, wts):
                    if wt > 1e-5:
                        ctrl_weights[vi].append((b_idx0, float(wt)))

    ctrl_jw = []
    for vi in range(nv_ctrl):
        lst = sorted(ctrl_weights[vi], key=lambda x: -x[1])[:4]
        s = sum(w for _, w in lst)
        if s <= 1e-6:
            lst = [(0, 1.0)]
            s = 1.0
        j = [b for b, _ in lst] + [0] * (4 - len(lst))
        w = [wt / s for _, wt in lst] + [0.0] * (4 - len(lst))
        ctrl_jw.append((j, w))

    # 4. Build deduplicated vertex buffer & uint16 index buffer (2-tile horizontal UV atlas)
    # mat[0] = Ch30_Body1 (Ch30_1002_Diffuse) -> left half [0.0, 0.5]
    # mat[1] = Ch30_Body  (Ch30_1001_Diffuse) -> right half [0.5, 1.0]
    polys, cur = [], []
    for idx in pvi:
        if idx < 0:
            cur.append(~idx)
            polys.append(cur)
            cur = []
        else:
            cur.append(idx)

    vert_map = {}
    verts_list = []
    indices = []
    k = 0
    for pi, p in enumerate(polys):
        mat = mats[pi]
        tri_corners = []
        for vi in p:
            ui = uv_idx[k]
            nx, ny, nz = nrm[3 * k], nrm[3 * k + 1], nrm[3 * k + 2]
            nl = math.sqrt(nx * nx + ny * ny + nz * nz) or 1.0
            nx, ny, nz = nx / nl, ny / nl, nz / nl

            u0 = max(0.004, min(0.996, uvs[2 * ui]))
            v0 = max(0.004, min(0.996, 1.0 - uvs[2 * ui + 1]))
            u_atlas = (u0 * 0.5) if mat == 0 else (0.5 + u0 * 0.5)

            key = (vi, mat, round(nx, 3), round(ny, 3), round(nz, 3), round(u_atlas, 4), round(v0, 4))
            idx_out = vert_map.get(key)
            if idx_out is None:
                px = raw_verts[3 * vi] * scale_m
                py = raw_verts[3 * vi + 1] * scale_m + y_shift_m
                pz = raw_verts[3 * vi + 2] * scale_m
                j, w = ctrl_jw[vi]
                idx_out = len(verts_list)
                vert_map[key] = idx_out
                verts_list.append((px, py, pz, u_atlas, nx, ny, nz, v0, *j, *w))
            tri_corners.append(idx_out)
            k += 1

        for t in range(1, len(tri_corners) - 1):
            indices.extend((tri_corners[0], tri_corners[t], tri_corners[t + 1]))

    assert len(verts_list) <= 65535, f"Too many vertices ({len(verts_list)}) for uint16 index buffer"

    v_out = bytearray()
    for v in verts_list:
        v_out.extend(struct.pack("<16f", *v))
    i_out = struct.pack(f"<{len(indices)}H", *indices)

    with open(os.path.join(assets_dir, "wraith_skel.bin"), "wb") as f:
        f.write(skel_out)
    with open(os.path.join(assets_dir, "wraith_verts.bin"), "wb") as f:
        f.write(v_out)
    with open(os.path.join(assets_dir, "wraith_idx.bin"), "wb") as f:
        f.write(i_out)

    bones_meta_path = "/Users/jared/horror/tools/wraith_bones.json"
    with open(bones_meta_path, "w") as f:
        json.dump(bone_names, f, indent=2)

    print(f"Baked character: {len(order)} bones, {len(verts_list)} verts ({len(v_out)/1024:.1f} KiB), {len(indices)//3} tris ({len(i_out)/1024:.1f} KiB)")
    print(f"Height={target_height_m:.2f}m, scale={scale_m:.6f}, bounds y=[{min(v[1] for v in verts_list):.3f}, {max(v[1] for v in verts_list):.3f}]")
    jb_print = {
        "hips": "Hips", "spine1": "Spine", "spine2": "Spine1", "upperChest": "Spine2",
        "neck": "Neck", "head": "Head",
        "rThigh": "RightUpLeg", "rShin": "RightLeg", "rFoot": "RightFoot",
        "lThigh": "LeftUpLeg", "lShin": "LeftLeg", "lFoot": "LeftFoot",
        "lShoulder": "LeftShoulder", "lUpperArm": "LeftArm", "lForearm": "LeftForeArm", "lHand": "LeftHand",
        "rShoulder": "RightShoulder", "rUpperArm": "RightArm", "rForearm": "RightForeArm", "rHand": "RightHand",
    }
    print("JB mapping (1-based):", {k: bone_names.index(v) + 1 for k, v in jb_print.items()})


if __name__ == "__main__":
    bake_character(sys.argv[1] if len(sys.argv) > 1 else "/Users/jared/horror/assets/monster-reskin.fbx")
