-- Procedural 3D item, lock & tool meshes for world pickups and FPS/3P hands

export type LocalMesh = { v: { number }, mf: { number }, count: number }

local function mv3(x: number, y: number, z: number): { x: number, y: number, z: number }
    return { x = x, y = y, z = z }
end

local CORNERS = {
    mv3(-1, -1, -1), mv3(1, -1, -1), mv3(1, 1, -1), mv3(-1, 1, -1),
    mv3(-1, -1, 1), mv3(1, -1, 1), mv3(1, 1, 1), mv3(-1, 1, 1),
}

local FACES = {
    { 0, 3, 2, 1, 0, 0, -1 },
    { 4, 5, 6, 7, 0, 0, 1 },
    { 0, 4, 7, 3, -1, 0, 0 },
    { 1, 2, 6, 5, 1, 0, 0 },
    { 0, 1, 5, 4, 0, -1, 0 },
    { 3, 7, 6, 2, 0, 1, 0 },
}

local MeshMod = {}

function MeshMod.build(MAT: any): { [string]: LocalMesh }
    local function newMesh(): LocalMesh
        return { v = {}, mf = {}, count = 0 }
    end

    local function pushMeshTri(m: LocalMesh,
        x1: number, y1: number, z1: number, nx1: number, ny1: number, nz1: number, u1: number, v1: number,
        x2: number, y2: number, z2: number, nx2: number, ny2: number, nz2: number, u2: number, v2: number,
        x3: number, y3: number, z3: number, nx3: number, ny3: number, nz3: number, u3: number, v3: number,
        mat: number, flag: number)
        local mv = m.v
        local base = #mv
        mv[base + 1], mv[base + 2], mv[base + 3] = x1, y1, z1
        mv[base + 4], mv[base + 5], mv[base + 6] = nx1, ny1, nz1
        mv[base + 7], mv[base + 8] = u1, v1
        mv[base + 9], mv[base + 10], mv[base + 11] = x2, y2, z2
        mv[base + 12], mv[base + 13], mv[base + 14] = nx2, ny2, nz2
        mv[base + 15], mv[base + 16] = u2, v2
        mv[base + 17], mv[base + 18], mv[base + 19] = x3, y3, z3
        mv[base + 20], mv[base + 21], mv[base + 22] = nx3, ny3, nz3
        mv[base + 23], mv[base + 24] = u3, v3
        local mf = m.mf
        local mb = #mf
        mf[mb + 1], mf[mb + 2] = mat, flag
        m.count += 1
    end

    local function pushMeshQuad(m: LocalMesh,
        ax: number, ay: number, az: number, anx: number, any: number, anz: number, au: number, av: number,
        bx: number, by: number, bz: number, bnx: number, bny: number, bnz: number, bu: number, bv: number,
        cx: number, cy: number, cz: number, cnx: number, cny: number, cnz: number, cu: number, cv: number,
        dx: number, dy: number, dz: number, dnx: number, dny: number, dnz: number, du: number, dv: number,
        mat: number, flag: number)
        pushMeshTri(m, ax, ay, az, anx, any, anz, au, av, bx, by, bz, bnx, bny, bnz, bu, bv, cx, cy, cz, cnx, cny, cnz, cu, cv, mat, flag)
        pushMeshTri(m, ax, ay, az, anx, any, anz, au, av, cx, cy, cz, cnx, cny, cnz, cu, cv, dx, dy, dz, dnx, dny, dnz, du, dv, mat, flag)
    end

    local function addTubeMesh(m: LocalMesh, pts: { { number } }, rxs: { number }, rys: { number },
        segs: number, mat: number, flag: number, capStart: boolean, capEnd: boolean, vOffsetOpt: number?, vScaleOpt: number?)
        local nPts = #pts
        if nPts < 2 then return end
        local vOff = vOffsetOpt or 0
        local vSc = vScaleOpt or 1

        local function norm3(x: number, y: number, z: number): (number, number, number)
            local l = math.sqrt(x * x + y * y + z * z)
            if l < 1e-6 then return 0, 1, 0 end
            return x / l, y / l, z / l
        end

        local tangs: { { number } } = {}
        for i = 1, nPts do
            local p0 = pts[math.max(1, i - 1)]
            local p1 = pts[math.min(nPts, i + 1)]
            local tx, ty, tz = norm3(p1[1] - p0[1], p1[2] - p0[2], p1[3] - p0[3])
            tangs[i] = { tx, ty, tz }
        end

        local rings: { { { number } } } = {}
        local nx, ny, nz = 0, 1, 0
        for i = 1, nPts do
            local t = tangs[i]
            local tx, ty, tz = t[1], t[2], t[3]
            if i == 1 then
                local rx, ry, rz = if math.abs(ty) > 0.90 then 1 else 0, if math.abs(ty) > 0.90 then 0 else 1, 0
                nx, ny, nz = norm3(ry * tz - rz * ty, rz * tx - rx * tz, rx * ty - ry * tx)
            else
                local dotNT = nx * tx + ny * ty + nz * tz
                nx, ny, nz = norm3(nx - tx * dotNT, ny - ty * dotNT, nz - tz * dotNT)
            end
            local bx, by, bz = ty * nz - tz * ny, tz * nx - tx * nz, tx * ny - ty * nx
            local rx, ry = rxs[i], rys[i]
            local px, py, pz = pts[i][1], pts[i][2], pts[i][3]
            local vCoord = vOff + ((i - 1) / (nPts - 1)) * vSc
            local ring: { { number } } = {}
            for s = 0, segs do
                local ang = (s / segs) * math.pi * 2
                local ca, sa = math.cos(ang), math.sin(ang)
                local vx = px + ca * rx * nx + sa * ry * bx
                local vy = py + ca * rx * ny + sa * ry * by
                local vz = pz + ca * rx * nz + sa * ry * bz
                local snx, sny, snz = norm3(
                    (ca / math.max(rx, 1e-4)) * nx + (sa / math.max(ry, 1e-4)) * bx,
                    (ca / math.max(rx, 1e-4)) * ny + (sa / math.max(ry, 1e-4)) * by,
                    (ca / math.max(rx, 1e-4)) * nz + (sa / math.max(ry, 1e-4)) * bz
                )
                ring[s + 1] = { vx, vy, vz, snx, sny, snz, s / segs, vCoord }
            end
            rings[i] = ring
        end

        for i = 1, nPts - 1 do
            local r0, r1 = rings[i], rings[i + 1]
            for s = 1, segs do
                local a, b, c, d = r0[s], r0[s + 1], r1[s + 1], r1[s]
                pushMeshQuad(m,
                    a[1],a[2],a[3], a[4],a[5],a[6], a[7],a[8],
                    b[1],b[2],b[3], b[4],b[5],b[6], b[7],b[8],
                    c[1],c[2],c[3], c[4],c[5],c[6], c[7],c[8],
                    d[1],d[2],d[3], d[4],d[5],d[6], d[7],d[8],
                    mat, flag)
            end
        end

        local function buildDome(endIdx: number, dirSign: number)
            local rBase = rings[endIdx]
            local p = pts[endIdx]
            local t = tangs[endIdx]
            local tx, ty, tz = t[1] * dirSign, t[2] * dirSign, t[3] * dirSign
            local avgR = (rxs[endIdx] + rys[endIdx]) * 0.5
            local midRing: { { number } } = {}
            local vMid = if dirSign < 0 then vOff else vOff + vSc
            for s = 0, segs do
                local b = rBase[s + 1]
                local mx = p[1] + (b[1] - p[1]) * 0.68 + tx * avgR * 0.56
                local my = p[2] + (b[2] - p[2]) * 0.68 + ty * avgR * 0.56
                local mz = p[3] + (b[3] - p[3]) * 0.68 + tz * avgR * 0.56
                local snx, sny, snz = norm3(b[4] * 0.65 + tx * 0.76, b[5] * 0.65 + ty * 0.76, b[6] * 0.65 + tz * 0.76)
                midRing[s + 1] = { mx, my, mz, snx, sny, snz, s / segs, vMid }
            end
            local ax = p[1] + tx * avgR * 0.92
            local ay = p[2] + ty * avgR * 0.92
            local az = p[3] + tz * avgR * 0.92
            for s = 1, segs do
                local a, b, c, d = rBase[s], rBase[s + 1], midRing[s + 1], midRing[s]
                if dirSign < 0 then
                    pushMeshQuad(m, c[1],c[2],c[3], c[4],c[5],c[6], c[7],c[8], b[1],b[2],b[3], b[4],b[5],b[6], b[7],b[8],
                        a[1],a[2],a[3], a[4],a[5],a[6], a[7],a[8], d[1],d[2],d[3], d[4],d[5],d[6], d[7],d[8], mat, flag)
                    pushMeshTri(m, d[1],d[2],d[3], d[4],d[5],d[6], d[7],d[8], c[1],c[2],c[3], c[4],c[5],c[6], c[7],c[8],
                        ax,ay,az, tx,ty,tz, 0.5, vMid, mat, flag)
                else
                    pushMeshQuad(m, a[1],a[2],a[3], a[4],a[5],a[6], a[7],a[8], b[1],b[2],b[3], b[4],b[5],b[6], b[7],b[8],
                        c[1],c[2],c[3], c[4],c[5],c[6], c[7],c[8], d[1],d[2],d[3], d[4],d[5],d[6], d[7],d[8], mat, flag)
                    pushMeshTri(m, d[1],d[2],d[3], d[4],d[5],d[6], d[7],d[8], c[1],c[2],c[3], c[4],c[5],c[6], c[7],c[8],
                        ax,ay,az, tx,ty,tz, 0.5, vMid, mat, flag)
                end
            end
        end
        if capStart then buildDome(1, -1) end
        if capEnd then buildDome(nPts, 1) end
    end

    local function addTorusMesh(m: LocalMesh, cx: number, cy: number, cz: number,
        ax: number, ay: number, az: number, bx: number, by: number, bz: number,
        r1: number, r2: number, rTube: number, segMaj: number, segMin: number, mat: number, flag: number)
        local nx = ay * bz - az * by
        local ny = az * bx - ax * bz
        local nz = ax * by - ay * bx
        local rings: { { { number } } } = {}
        for i = 0, segMaj do
            local th = (i / segMaj) * math.pi * 2
            local ct, st = math.cos(th), math.sin(th)
            local rx, ry, rz = ax * ct * r1 + bx * st * r2, ay * ct * r1 + by * st * r2, az * ct * r1 + bz * st * r2
            local ox, oy, oz = ax * ct + bx * st, ay * ct + by * st, az * ct + bz * st
            local ol = math.sqrt(ox * ox + oy * oy + oz * oz)
            ox, oy, oz = ox / ol, oy / ol, oz / ol
            local ring: { { number } } = {}
            for j = 0, segMin do
                local ph = (j / segMin) * math.pi * 2
                local cp, sp = math.cos(ph), math.sin(ph)
                local snx = ox * cp + nx * sp
                local sny = oy * cp + ny * sp
                local snz = oz * cp + nz * sp
                ring[j + 1] = {
                    cx + rx + snx * rTube, cy + ry + sny * rTube, cz + rz + snz * rTube,
                    snx, sny, snz, i / segMaj, j / segMin
                }
            end
            rings[i + 1] = ring
        end
        for i = 1, segMaj do
            local r0, r1g = rings[i], rings[i + 1]
            for j = 1, segMin do
                local a, b, c, d = r0[j], r0[j + 1], r1g[j + 1], r1g[j]
                pushMeshQuad(m,
                    a[1],a[2],a[3], a[4],a[5],a[6], a[7],a[8],
                    b[1],b[2],b[3], b[4],b[5],b[6], b[7],b[8],
                    c[1],c[2],c[3], c[4],c[5],c[6], c[7],c[8],
                    d[1],d[2],d[3], d[4],d[5],d[6], d[7],d[8],
                    mat, flag)
            end
        end
    end

    local function addBoxMesh(m: LocalMesh, cx: number, cy: number, cz: number,
        hx: number, hy: number, hz: number, mat: number, flag: number)
        for fi = 1, 6 do
            local f = FACES[fi]
            local nx, ny, nz = f[5], f[6], f[7]
            local verts = {}
            for k = 1, 4 do
                local c = CORNERS[f[k] + 1]
                local u = if k == 2 or k == 3 then 1 else 0
                local v = if k == 3 or k == 4 then 1 else 0
                verts[k] = { cx + c.x * hx, cy + c.y * hy, cz + c.z * hz, nx, ny, nz, u, v }
            end
            local a, b, c, d = verts[1], verts[2], verts[3], verts[4]
            pushMeshQuad(m,
                a[1],a[2],a[3], a[4],a[5],a[6], a[7],a[8],
                b[1],b[2],b[3], b[4],b[5],b[6], b[7],b[8],
                c[1],c[2],c[3], c[4],c[5],c[6], c[7],c[8],
                d[1],d[2],d[3], d[4],d[5],d[6], d[7],d[8],
                mat, flag)
        end
    end

    local meshes: { [string]: LocalMesh } = {}

    -- Smooth knurled flashlight + parabolic bezel + red switch (held by Remy's real left hand)
    local lf = newMesh()
    -- Flashlight barrel lathe (tail cap -> knurled grip -> cooling fins -> head)
    addTubeMesh(lf, {
        { 0.0, 0.007, -0.032 },
        { 0.0, 0.007, -0.028 },
        { 0.0, 0.007,  0.044 },
        { 0.0, 0.007,  0.052 },
        { 0.0, 0.007,  0.068 },
    }, { 0.010, 0.0125, 0.0125, 0.0165, 0.0170 }, { 0.010, 0.0125, 0.0125, 0.0165, 0.0170 }, 12, MAT.hand, 3, true, false)
    -- Chrome front bezel ring & red thumb switch + parabolic reflector lens
    addTorusMesh(lf, 0.0, 0.007, 0.069, 1,0,0, 0,1,0, 0.0156, 0.0156, 0.0020, 14, 6, MAT.hand, 2)
    addTubeMesh(lf, { { 0.0, 0.007, 0.066 }, { 0.0, 0.007, 0.070 } }, { 0.0145, 0.0135 }, { 0.0145, 0.0135 }, 12, MAT.hand, 5, false, true)
    addTubeMesh(lf, { { 0.0, 0.019, 0.024 }, { 0.0, 0.0225, 0.024 } }, { 0.0038, 0.0034 }, { 0.0055, 0.0048 }, 8, MAT.hand, 4, false, true)
    meshes["leftFlash"] = lf

    -- Item 1: Screwdriver (fluted amber acetate handle -> steel ferrule -> shank -> flathead blade)
    local it1 = newMesh()
    addTubeMesh(it1, {
        { 0.0, 0.007, -0.022 },
        { 0.0, 0.007, -0.014 },
        { 0.0, 0.007,  0.014 },
        { 0.0, 0.007,  0.032 },
        { 0.0, 0.007,  0.040 },
    }, { 0.009, 0.0145, 0.0138, 0.0110, 0.0128 }, { 0.009, 0.0145, 0.0138, 0.0110, 0.0128 }, 10, MAT.item, 1, true, true)
    addTubeMesh(it1, { { 0.0, 0.007, 0.040 }, { 0.0, 0.007, 0.048 } }, { 0.009, 0.006 }, { 0.009, 0.006 }, 8, MAT.hand, 2, false, false)
    addTubeMesh(it1, { { 0.0, 0.007, 0.048 }, { 0.0, 0.007, 0.112 } }, { 0.0034, 0.0032 }, { 0.0034, 0.0032 }, 8, MAT.hand, 2, false, false)
    addTubeMesh(it1, { { 0.0, 0.007, 0.112 }, { 0.0, 0.007, 0.126 } }, { 0.0058, 0.0062 }, { 0.0014, 0.0007 }, 6, MAT.hand, 2, false, true)
    meshes["item1"] = it1

    -- Item 2: Bolt Cutters (curved V-grips -> forged toggle plates -> pivot bolts -> angled cutting jaws)
    local it2 = newMesh()
    for _, sg in { -1, 1 } do
        addTubeMesh(it2, {
            { sg * 0.016, 0.007, -0.028 },
            { sg * 0.011, 0.007,  0.012 },
            { sg * 0.008, 0.007,  0.052 },
        }, { 0.0068, 0.0074, 0.0066 }, { 0.0068, 0.0074, 0.0066 }, 8, MAT.item, 2, true, false)
        addTubeMesh(it2, {
            { sg * 0.008, 0.007, 0.052 },
            { sg * 0.006, 0.007, 0.072 },
            { sg * 0.005, 0.007, 0.088 },
            { sg * 0.0018, 0.007, 0.104 },
        }, { 0.0064, 0.0078, 0.0068, 0.0022 }, { 0.0052, 0.0065, 0.0055, 0.0038 }, 6, MAT.hand, 2, false, true)
    end
    addTubeMesh(it2, { { 0.0, 0.001, 0.068 }, { 0.0, 0.013, 0.068 } }, { 0.004, 0.004 }, { 0.004, 0.004 }, 8, MAT.hand, 2, true, true)
    addTubeMesh(it2, { { 0.0, 0.001, 0.084 }, { 0.0, 0.013, 0.084 } }, { 0.0036, 0.0036 }, { 0.0036, 0.0036 }, 8, MAT.hand, 2, true, true)
    meshes["item2"] = it2

    -- Item 3: Power Fuse (chamfered industrial steel end-caps + glowing cyan coil core)
    local it3 = newMesh()
    addTubeMesh(it3, {
        { 0.0, 0.002, 0.024 }, { 0.0, 0.004, 0.024 }, { 0.0, 0.018, 0.024 }, { 0.0, 0.020, 0.024 },
    }, { 0.004, 0.0128, 0.0128, 0.0105 }, { 0.004, 0.0128, 0.0128, 0.0105 }, 12, MAT.hand, 2, false, false)
    addTubeMesh(it3, { { 0.0, 0.020, 0.024 }, { 0.0, 0.056, 0.024 } }, { 0.0108, 0.0108 }, { 0.0108, 0.0108 }, 12, MAT.item, 3, false, false)
    addTubeMesh(it3, {
        { 0.0, 0.056, 0.024 }, { 0.0, 0.058, 0.024 }, { 0.0, 0.072, 0.024 }, { 0.0, 0.074, 0.024 },
    }, { 0.0105, 0.0128, 0.0128, 0.004 }, { 0.0105, 0.0128, 0.0128, 0.004 }, 12, MAT.hand, 2, false, false)
    meshes["item3"] = it3

    -- Item 4: Crowbar (forged octagonal bar + sweeping curved J-hook gooseneck + flat pry tip)
    local it4 = newMesh()
    addTubeMesh(it4, {
        { 0.0, 0.005, -0.022 },
        { 0.0, 0.007,  0.030 },
        { 0.0, 0.007,  0.084 },
        { 0.0, 0.013,  0.106 },
        { 0.0, 0.026,  0.118 },
        { 0.0, 0.039,  0.112 },
        { 0.0, 0.044,  0.098 },
    }, { 0.0068, 0.0074, 0.0074, 0.0072, 0.0080, 0.0092, 0.0098 },
       { 0.0058, 0.0074, 0.0074, 0.0068, 0.0052, 0.0030, 0.0014 }, 8, MAT.item, 4, true, true)
    meshes["item4"] = it4

    -- Item 5: Safe Key (open circular antique brass torus bow + collar + shaft + machined bit teeth)
    local it5 = newMesh()
    addTorusMesh(it5, 0.0, 0.013, 0.006, 0,0,1, 0,1,0, 0.011, 0.011, 0.0028, 12, 6, MAT.item, 5)
    addTorusMesh(it5, 0.0, 0.013, 0.020, 1,0,0, 0,1,0, 0.0038, 0.0038, 0.0016, 10, 5, MAT.item, 5)
    addTubeMesh(it5, { { 0.0, 0.013, 0.018 }, { 0.0, 0.013, 0.072 } }, { 0.0030, 0.0028 }, { 0.0030, 0.0028 }, 8, MAT.item, 5, false, true)
    addBoxMesh(it5, 0.0, 0.0065, 0.056, 0.0014, 0.0045, 0.0035, MAT.item, 5)
    addBoxMesh(it5, 0.0, 0.0055, 0.064, 0.0014, 0.0055, 0.0032, MAT.item, 5)
    addBoxMesh(it5, 0.0, 0.0070, 0.070, 0.0014, 0.0040, 0.0028, MAT.item, 5)
    meshes["item5"] = it5

    -- Item 6: Master Key (ornate oval burnished gold bow + dual collars + long shaft + warded bit)
    local it6 = newMesh()
    addTorusMesh(it6, 0.0, 0.014, 0.004, 0,0,1, 0,1,0, 0.014, 0.016, 0.0032, 14, 6, MAT.item, 6)
    addTorusMesh(it6, 0.0, 0.014, 0.021, 1,0,0, 0,1,0, 0.0044, 0.0044, 0.0018, 10, 5, MAT.item, 6)
    addTorusMesh(it6, 0.0, 0.014, 0.027, 1,0,0, 0,1,0, 0.0038, 0.0038, 0.0014, 10, 5, MAT.item, 6)
    addTubeMesh(it6, { { 0.0, 0.014, 0.019 }, { 0.0, 0.014, 0.088 } }, { 0.0034, 0.0031 }, { 0.0034, 0.0031 }, 8, MAT.item, 6, false, true)
    addBoxMesh(it6, 0.0, 0.0065, 0.068, 0.0016, 0.0055, 0.0035, MAT.item, 6)
    addBoxMesh(it6, 0.0, 0.0045, 0.075, 0.0016, 0.0075, 0.0035, MAT.item, 6)
    addBoxMesh(it6, 0.0, 0.0060, 0.083, 0.0016, 0.0060, 0.0042, MAT.item, 6)
    meshes["item6"] = it6

    -- Item 7: Utility Key (heavy brushed steel utility key with slotted head & double bit)
    local it7 = newMesh()
    addTorusMesh(it7, 0.0, 0.013, 0.005, 0,0,1, 0,1,0, 0.012, 0.012, 0.0032, 12, 6, MAT.item, 7)
    addTubeMesh(it7, { { 0.0, 0.013, 0.017 }, { 0.0, 0.013, 0.078 } }, { 0.0034, 0.0030 }, { 0.0034, 0.0030 }, 8, MAT.item, 7, false, true)
    addBoxMesh(it7, 0.0, 0.0065, 0.060, 0.0016, 0.0050, 0.0045, MAT.item, 7)
    addBoxMesh(it7, 0.0, 0.0050, 0.072, 0.0016, 0.0065, 0.0038, MAT.item, 7)
    meshes["item7"] = it7

    -- Item 8: Heavy Red Pipe Wrench (I-beam handle + knurled adjusting nut + toothed hook & heel jaws)
    local it8 = newMesh()
    addBoxMesh(it8, 0.0, 0.007, 0.036, 0.007, 0.006, 0.056, MAT.item, 8)
    addTubeMesh(it8, { { 0.0, 0.007, 0.088 }, { 0.0, 0.007, 0.106 } }, { 0.011, 0.011 }, { 0.011, 0.011 }, 10, MAT.hand, 3, true, true)
    addBoxMesh(it8, 0.005, 0.007, 0.112, 0.013, 0.008, 0.016, MAT.hand, 2)
    addBoxMesh(it8, -0.004, 0.007, 0.130, 0.016, 0.008, 0.010, MAT.item, 8)
    addBoxMesh(it8, 0.012, 0.007, 0.124, 0.006, 0.007, 0.014, MAT.hand, 2)
    meshes["item8"] = it8

    -- Item 9: Security Keycard (laminated pass card + dark magnetic stripe + gold chip)
    local it9 = newMesh()
    addBoxMesh(it9, 0.0, 0.006, 0.018, 0.044, 0.0035, 0.028, MAT.item, 9)
    addBoxMesh(it9, 0.0, 0.010, 0.033, 0.042, 0.0012, 0.006, MAT.hand, 3)
    addBoxMesh(it9, -0.022, 0.010, 0.010, 0.008, 0.0012, 0.007, MAT.item, 5)
    meshes["item9"] = it9

    -- Item 10 / Held Left-Hand Glowstick (neon green glowing cylinder + dark crimp end-caps)
    local it10 = newMesh()
    addTubeMesh(it10, {
        { 0.0, 0.007, -0.042 },
        { 0.0, 0.007,  0.072 },
    }, { 0.0105, 0.0105 }, { 0.0105, 0.0105 }, 10, MAT.item, 10, true, true)
    addTubeMesh(it10, { { 0.0, 0.007, -0.052 }, { 0.0, 0.007, -0.042 } }, { 0.0115, 0.0115 }, { 0.0115, 0.0115 }, 10, MAT.hand, 3, true, false)
    addTubeMesh(it10, { { 0.0, 0.007,  0.072 }, { 0.0, 0.007,  0.084 } }, { 0.0110, 0.0090 }, { 0.0110, 0.0090 }, 10, MAT.hand, 3, false, true)
    meshes["item10"] = it10
    meshes["leftGlow"] = it10

    -- Glowstick 5-Pack Box (tray holding 5 green glowsticks side by side)
    local gp = newMesh()
    addBoxMesh(gp, 0.0, 0.004, 0.0, 0.068, 0.014, 0.064, MAT.hand, 6)
    for k = -2, 2 do
        addTubeMesh(gp, {
            { k * 0.022, 0.020, -0.052 },
            { k * 0.022, 0.020,  0.052 },
        }, { 0.009, 0.009 }, { 0.009, 0.009 }, 8, MAT.item, 10, true, true)
    end
    meshes["glowPack"] = gp

    -- Breaker Panel (wall contact at z=0, +Z faces room; vertical conduit + hazard header + switch slot + hinges)
    local bp = newMesh()
    addBoxMesh(bp, 0.0, 0.0, 0.070, 0.21, 0.29, 0.070, MAT.hand, 6) -- steel cabinet
    addBoxMesh(bp, 0.0, 0.0, 0.144, 0.19, 0.27, 0.006, MAT.hand, 6) -- front door plate
    -- Top conduit pipe running to ceiling + mounting clamps
    addTubeMesh(bp, { { 0.0, 0.28, 0.045 }, { 0.0, 1.82, 0.045 } }, { 0.022, 0.022 }, { 0.022, 0.022 }, 8, MAT.hand, 2, false, false)
    addTorusMesh(bp, 0.0, 0.56, 0.045, 1,0,0, 0,0,1, 0.024, 0.024, 0.007, 10, 5, MAT.hand, 3)
    addTorusMesh(bp, 0.0, 1.24, 0.045, 1,0,0, 0,0,1, 0.024, 0.024, 0.007, 10, 5, MAT.hand, 3)
    -- Dark recessed lever throw channel & LED window bezel
    addBoxMesh(bp, 0.0, -0.02, 0.148, 0.052, 0.145, 0.012, MAT.hand, 3)
    addBoxMesh(bp, 0.0, -0.02, 0.156, 0.018, 0.125, 0.006, MAT.hand, 3)
    addBoxMesh(bp, 0.125, 0.17, 0.146, 0.038, 0.038, 0.012, MAT.hand, 3)
    -- Left hinge barrels + right latch hasp
    addTubeMesh(bp, { { -0.212, 0.12, 0.132 }, { -0.212, 0.20, 0.132 } }, { 0.012, 0.012 }, { 0.012, 0.012 }, 6, MAT.hand, 2, true, true)
    addTubeMesh(bp, { { -0.212, -0.20, 0.132 }, { -0.212, -0.12, 0.132 } }, { 0.012, 0.012 }, { 0.012, 0.012 }, 6, MAT.hand, 2, true, true)
    addBoxMesh(bp, 0.214, 0.0, 0.130, 0.012, 0.040, 0.022, MAT.hand, 2)
    meshes["breakerPanel"] = bp

    -- Breaker Throw Lever (pivots cleanly at local (0,0,0): +Z rod + red T-handle grip)
    local bl = newMesh()
    addTubeMesh(bl, { { -0.032, 0.0, 0.0 }, { 0.032, 0.0, 0.0 } }, { 0.014, 0.014 }, { 0.014, 0.014 }, 8, MAT.hand, 2, true, true)
    addTubeMesh(bl, { { 0.0, 0.0, 0.0 }, { 0.0, 0.0, 0.155 } }, { 0.011, 0.011 }, { 0.011, 0.011 }, 8, MAT.hand, 2, false, true)
    addTubeMesh(bl, { { -0.068, 0.0, 0.155 }, { 0.068, 0.0, 0.155 } }, { 0.019, 0.019 }, { 0.019, 0.019 }, 10, MAT.hand, 4, true, true)
    meshes["breakerLever"] = bl

    -- Wall Fuse Box housing + top conduit + twin brass contact clips inside cavity
    local fb = newMesh()
    addBoxMesh(fb, 0.0, 0.0, 0.065, 0.27, 0.36, 0.065, MAT.hand, 6)
    addBoxMesh(fb, 0.0, 0.0, 0.132, 0.24, 0.33, 0.012, MAT.hand, 3) -- dark recessed socket plate
    addTubeMesh(fb, { { 0.0, 0.35, 0.045 }, { 0.0, 1.80, 0.045 } }, { 0.024, 0.024 }, { 0.024, 0.024 }, 8, MAT.hand, 2, false, false)
    -- Twin brass clip contacts (top + bottom cradles waiting for fuse)
    addBoxMesh(fb, 0.0,  0.105, 0.160, 0.045, 0.024, 0.026, MAT.item, 5)
    addBoxMesh(fb, 0.0, -0.105, 0.160, 0.045, 0.024, 0.026, MAT.item, 5)
    meshes["fuseBox"] = fb

    -- Screwed steel access panel covering the Fuse Box (screws drawn individually so screwdriver removes each!)
    local fc = newMesh()
    addBoxMesh(fc, 0.0, 0.0, 0.192, 0.255, 0.345, 0.014, MAT.hand, 2)
    meshes["fuseCoverPanel"] = fc

    -- Individual steel screw (for Fuse Box cover & L3 Service Vent corner unscrewing)
    local sc = newMesh()
    addTubeMesh(sc, { { 0.0, 0.0, 0.0 }, { 0.0, 0.0, 0.024 } }, { 0.018, 0.020 }, { 0.018, 0.020 }, 8, MAT.hand, 3, false, true)
    addBoxMesh(sc, 0.0, 0.0, 0.025, 0.016, 0.003, 0.003, MAT.hand, 1)
    meshes["screw"] = sc

    -- Chained Door Lock: interlocking steel torus chain links + center brass & steel padlock
    local cl = newMesh()
    for i = 0, 14 do
        local f = (i / 14) * 2 - 1
        local lx = f * 1.32
        local ly = -0.11 * (1 - f * f)
        if i % 2 == 0 then
            addTorusMesh(cl, lx, ly, 0.03, 1,0,0, 0,1,0, 0.062, 0.032, 0.014, 8, 4, MAT.hand, 2)
        else
            addTorusMesh(cl, lx, ly, 0.03, 1,0,0, 0,0,1, 0.062, 0.032, 0.014, 8, 4, MAT.hand, 2)
        end
    end
    -- Center Heavy Padlock (U-shaped steel shackle + wide flat brass padlock body + dark keyhole)
    addTorusMesh(cl, 0.0, -0.09, 0.05, 1,0,0, 0,1,0, 0.055, 0.068, 0.014, 12, 6, MAT.hand, 2)
    addTubeMesh(cl, { { 0.0, -0.23, 0.05 }, { 0.0, -0.10, 0.05 } }, { 0.032, 0.032 }, { 0.082, 0.082 }, 10, MAT.item, 5, true, true)
    addBoxMesh(cl, 0.0, -0.165, 0.085, 0.012, 0.036, 0.008, MAT.hand, 3)
    meshes["chainLock"] = cl

    -- Heavy Brass Master Deadbolt Assembly (Escape Lock #4)
    local dl = newMesh()
    addBoxMesh(dl, 0.0, 0.0, 0.020, 0.115, 0.155, 0.020, MAT.item, 6) -- brass backplate
    addTubeMesh(dl, { { 0.0, 0.025, 0.038 }, { 0.0, 0.025, 0.082 } }, { 0.064, 0.058 }, { 0.064, 0.058 }, 12, MAT.item, 6, false, true) -- lock cylinder
    addBoxMesh(dl, 0.0, 0.025, 0.088, 0.010, 0.036, 0.008, MAT.hand, 3) -- master keyhole
    addTubeMesh(dl, { { -0.02, -0.055, 0.052 }, { 0.20, -0.055, 0.052 } }, { 0.022, 0.022 }, { 0.022, 0.022 }, 8, MAT.item, 6, true, true) -- sliding bolt bar
    meshes["deadboltLock"] = dl

    -- Hammered Iron Nail Heads anchoring barricade planks (x = +-1.22 in local plank frame)
    local pn = newMesh()
    for _, nx in { -1.22, 1.22 } do
        for _, ny in { -0.045, 0.045 } do
            addTubeMesh(pn, { { nx, ny, 0.0 }, { nx, ny, 0.032 } }, { 0.014, 0.024 }, { 0.014, 0.024 }, 8, MAT.hand, 2, false, true)
        end
    end
    meshes["plankNails"] = pn

    -- Study Iron Safe Front Face: 3-spoke vault spin wheel + combination dial + brass keyhole + hinges
    local sf = newMesh()
    -- 3-spoke vault wheel
    addTorusMesh(sf, 0.08, 0.02, 0.052, 1,0,0, 0,1,0, 0.16, 0.16, 0.018, 16, 6, MAT.hand, 2)
    addTubeMesh(sf, { { 0.08, 0.02, 0.00 }, { 0.08, 0.02, 0.068 } }, { 0.038, 0.032 }, { 0.038, 0.032 }, 10, MAT.hand, 2, false, true)
    for k = 0, 2 do
        local a = (k / 3) * math.pi * 2
        addTubeMesh(sf, { { 0.08, 0.02, 0.052 }, { 0.08 + math.cos(a) * 0.155, 0.02 + math.sin(a) * 0.155, 0.052 } }, { 0.014, 0.014 }, { 0.014, 0.014 }, 6, MAT.hand, 2, false, false)
    end
    -- Combination dial + brass keyhole escutcheon + side hinges
    addTubeMesh(sf, { { -0.18, 0.18, 0.00 }, { -0.18, 0.18, 0.046 } }, { 0.065, 0.056 }, { 0.065, 0.056 }, 12, MAT.hand, 3, false, true)
    addTorusMesh(sf, -0.18, -0.06, 0.018, 1,0,0, 0,1,0, 0.034, 0.042, 0.010, 10, 5, MAT.item, 5)
    addTubeMesh(sf, { { -0.45, 0.24, 0.02 }, { -0.45, 0.38, 0.02 } }, { 0.022, 0.022 }, { 0.022, 0.022 }, 8, MAT.hand, 2, true, true)
    addTubeMesh(sf, { { -0.45, -0.38, 0.02 }, { -0.45, -0.24, 0.02 } }, { 0.022, 0.022 }, { 0.022, 0.022 }, 8, MAT.hand, 2, true, true)
    meshes["safeFace"] = sf

    -- Item 9 (held) / Cure Dart Gun: pneumatic barrel, grip, tactical sight + glowing cyan Cure Serum vial
    local cg = newMesh()
    addBoxMesh(cg, 0.0, 0.018, 0.085, 0.022, 0.024, 0.145, MAT.hand, 3)   -- receiver body
    addBoxMesh(cg, 0.0, -0.048, -0.022, 0.019, 0.056, 0.024, MAT.hand, 3) -- pistol grip
    addTubeMesh(cg, { { 0.0, 0.024, 0.220 }, { 0.0, 0.024, 0.395 } }, { 0.011, 0.009 }, { 0.011, 0.009 }, 10, MAT.hand, 2, false, true) -- stainless dart barrel
    addTubeMesh(cg, { { 0.0, 0.024, 0.030 }, { 0.0, 0.024, 0.175 } }, { 0.016, 0.016 }, { 0.016, 0.016 }, 10, MAT.item, 11, true, true) -- glowing Cure Vial chamber!
    addBoxMesh(cg, 0.0, 0.046, 0.065, 0.010, 0.010, 0.024, MAT.hand, 4)   -- crimson rear sight
    meshes["cureGun"] = cg

    return meshes

end

return MeshMod
