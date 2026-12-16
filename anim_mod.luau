-- Shared skeletal animation math & Mixamo Remy / FPS viewmodel evaluation

export type Vec3 = { x: number, y: number, z: number }

export type AnimBone = {
    parent: number,
    localRest: Mat4,
    ibm: Mat4,
    axX: { number },
    axY: { number },
    axZ: { number },
}

export type AnimClip = {
    buf: buffer,
    frames: number,
    bones: number,
    dur: number,
}

local Anim = {}

local function clampN(x: number, lo: number, hi: number): number
    if x < lo then return lo elseif x > hi then return hi else return x end
end

local function lerp(a: number, b: number, t: number): number
    return a + (b - a) * t
end

function Anim.axisAngleMat4(ax: { number }, rad: number): Mat4
    if math.abs(rad) < 1e-5 then
        return Mat4.identity()
    end
    local x, y, z = ax[1], ax[2], ax[3]
    local c = math.cos(rad)
    local s = math.sin(rad)
    local t = 1 - c
    return Mat4.values(
        t * x * x + c,     t * x * y + s * z, t * x * z - s * y, 0,
        t * x * y - s * z, t * y * y + c,     t * y * z + s * x, 0,
        t * x * z + s * y, t * y * z - s * x, t * z * z + c,     0,
        0, 0, 0, 1
    )
end

function Anim.quatMat4(x: number, y: number, z: number, w: number): Mat4
    local xx, yy, zz = x * x, y * y, z * z
    local xy, xz, yz = x * y, x * z, y * z
    local wx, wy, wz = w * x, w * y, w * z
    return Mat4.values(
        1 - 2 * (yy + zz), 2 * (xy + wz),     2 * (xz - wy),     0,
        2 * (xy - wz),     1 - 2 * (xx + zz), 2 * (yz + wx),     0,
        2 * (xz + wy),     2 * (yz - wx),     1 - 2 * (xx + yy), 0,
        0, 0, 0, 1
    )
end

function Anim.mat4ToQuat(m: Mat4): (number, number, number, number)
    local tr = m.m11 + m.m22 + m.m33
    local x, y, z, w
    if tr > 0 then
        local s = math.sqrt(tr + 1) * 2
        w = 0.25 * s
        x = (m.m23 - m.m32) / s
        y = (m.m31 - m.m13) / s
        z = (m.m12 - m.m21) / s
    elseif m.m11 > m.m22 and m.m11 > m.m33 then
        local s = math.sqrt(1 + m.m11 - m.m22 - m.m33) * 2
        w = (m.m23 - m.m32) / s
        x = 0.25 * s
        y = (m.m21 + m.m12) / s
        z = (m.m31 + m.m13) / s
    elseif m.m22 > m.m33 then
        local s = math.sqrt(1 + m.m22 - m.m11 - m.m33) * 2
        w = (m.m31 - m.m13) / s
        x = (m.m21 + m.m12) / s
        y = 0.25 * s
        z = (m.m32 + m.m23) / s
    else
        local s = math.sqrt(1 + m.m33 - m.m11 - m.m22) * 2
        w = (m.m12 - m.m21) / s
        x = (m.m31 + m.m13) / s
        y = (m.m32 + m.m23) / s
        z = 0.25 * s
    end
    local n = math.sqrt(x * x + y * y + z * z + w * w)
    if n < 1e-6 then
        return 0, 0, 0, 1
    end
    return x / n, y / n, z / n, w / n
end

function Anim.nlerpQuat(x0: number, y0: number, z0: number, w0: number,
    x1: number, y1: number, z1: number, w1: number, a: number): (number, number, number, number)
    if x0 * x1 + y0 * y1 + z0 * z1 + w0 * w1 < 0 then
        x1, y1, z1, w1 = -x1, -y1, -z1, -w1
    end
    local x = x0 + (x1 - x0) * a
    local y = y0 + (y1 - y0) * a
    local z = z0 + (z1 - z0) * a
    local w = w0 + (w1 - w0) * a
    local n = math.sqrt(x * x + y * y + z * z + w * w)
    if n < 1e-6 then
        return 0, 0, 0, 1
    end
    return x / n, y / n, z / n, w / n
end

function Anim.sampleParams(clip: AnimClip, time: number): (number, number, number)
    local frames, dur = clip.frames, clip.dur
    if frames <= 0 or dur <= 0 then
        return 0, 0, 0
    end
    local u = ((time % dur) / dur) * frames
    local f0 = math.floor(u) % frames
    local f1 = (f0 + 1) % frames
    return f0, f1, u - math.floor(u)
end

function Anim.sampleClamped(clip: AnimClip, time: number): (number, number, number)
    local frames, dur = clip.frames, clip.dur
    if frames <= 1 or dur <= 0 then
        return 0, 0, 0
    end
    local u = clampN(time / dur, 0, 1) * (frames - 1)
    local f0 = math.min(math.floor(u), frames - 2)
    local f1 = f0 + 1
    return f0, f1, u - f0
end

function Anim.sampleRoot(clip: AnimClip, time: number): (number, number)
    local f0, f1, alpha = Anim.sampleParams(clip, time)
    local stride = 16 + clip.bones * 16
    local off0 = 16 + f0 * stride
    local off1 = 16 + f1 * stride
    local rx = lerp(buffer.readf32(clip.buf, off0), buffer.readf32(clip.buf, off1), alpha)
    local ry = lerp(buffer.readf32(clip.buf, off0 + 4), buffer.readf32(clip.buf, off1 + 4), alpha)
    return rx, ry
end

function Anim.sampleRootDrag(clip: AnimClip, time: number): (number, number, number)
    local f0, f1, alpha = Anim.sampleParams(clip, time)
    local stride = 16 + clip.bones * 16
    local off0 = 16 + f0 * stride
    local off1 = 16 + f1 * stride
    local rx = lerp(buffer.readf32(clip.buf, off0), buffer.readf32(clip.buf, off1), alpha)
    local ry = lerp(buffer.readf32(clip.buf, off0 + 4), buffer.readf32(clip.buf, off1 + 4), alpha)
    local cad = lerp(buffer.readf32(clip.buf, off0 + 12), buffer.readf32(clip.buf, off1 + 12), alpha)
    return rx, ry, cad
end

function Anim.sampleRootClamped(clip: AnimClip, time: number): (number, number, number)
    local f0, f1, alpha = Anim.sampleClamped(clip, time)
    local stride = 16 + clip.bones * 16
    local off0 = 16 + f0 * stride
    local off1 = 16 + f1 * stride
    local rx = lerp(buffer.readf32(clip.buf, off0), buffer.readf32(clip.buf, off1), alpha)
    local ry = lerp(buffer.readf32(clip.buf, off0 + 4), buffer.readf32(clip.buf, off1 + 4), alpha)
    local rz = lerp(buffer.readf32(clip.buf, off0 + 8), buffer.readf32(clip.buf, off1 + 8), alpha)
    return rx, ry, rz
end

function Anim.sampleQuat(clip: AnimClip, f0: number, f1: number, alpha: number, i: number): (number, number, number, number)
    local stride = 16 + clip.bones * 16
    local qOff0 = 16 + f0 * stride + 16 + (i - 1) * 16
    local qOff1 = 16 + f1 * stride + 16 + (i - 1) * 16
    return Anim.nlerpQuat(
        buffer.readf32(clip.buf, qOff0), buffer.readf32(clip.buf, qOff0 + 4), buffer.readf32(clip.buf, qOff0 + 8), buffer.readf32(clip.buf, qOff0 + 12),
        buffer.readf32(clip.buf, qOff1), buffer.readf32(clip.buf, qOff1 + 4), buffer.readf32(clip.buf, qOff1 + 8), buffer.readf32(clip.buf, qOff1 + 12),
        alpha
    )
end

function Anim.loadClip(data: buffer): AnimClip?
    if buffer.len(data) < 16 then
        return nil
    end
    return {
        buf = data,
        frames = buffer.readu32(data, 0),
        bones = buffer.readu32(data, 4),
        dur = buffer.readf32(data, 8),
    }
end

function Anim.blendDelta(a: Mat4, b: Mat4, alpha: number): Mat4
    if alpha <= 0.005 then
        return a
    elseif alpha >= 0.995 then
        return b
    end
    local ax, ay, az, aw = Anim.mat4ToQuat(a)
    local bx, by, bz, bw = Anim.mat4ToQuat(b)
    local cx, cy, cz, cw = Anim.nlerpQuat(ax, ay, az, aw, bx, by, bz, bw, alpha)
    return Anim.quatMat4(cx, cy, cz, cw)
end

-- 1-based bone indices from assets/player_skel.bin (Mixamo Remy, 67 bones)
Anim.playerRig = {
    PB = {
        hips = 1, spine = 2, spine1 = 3, spine2 = 4, neck = 5, head = 6,
        lShoulder = 8, lUpperArm = 9, lForearm = 10, lHand = 11,
        rShoulder = 36, rUpperArm = 37, rForearm = 38, rHand = 39,
        lThigh = 60, lShin = 61, lFoot = 62, lToe = 63,
        rThigh = 33, rShin = 34, rFoot = 65, rToe = 66,
    },
    lThumb = { [12] = true, [13] = true, [30] = true, [31] = true } :: { [number]: boolean },
    lFinger = {
        [16] = true, [17] = true, [18] = true, [19] = true, [20] = true, [21] = true, [22] = true, [23] = true,
        [24] = true, [25] = true, [26] = true, [27] = true, [28] = true, [29] = true, [32] = true, [35] = true,
    } :: { [number]: boolean },
    rThumb = { [44] = true, [45] = true, [46] = true, [47] = true } :: { [number]: boolean },
    rFinger = {
        [40] = true, [41] = true, [42] = true, [43] = true,
        [48] = true, [49] = true, [50] = true, [51] = true,
        [52] = true, [53] = true, [54] = true, [55] = true,
        [56] = true, [57] = true, [58] = true, [59] = true,
    } :: { [number]: boolean },
}

-- Shared Remy armature evaluator: local FPS (pitch torso lean, legs only) or remote 3P (full body + head + raised hands)
local function evalRemyArmature(bones: { AnimBone }, world: { Mat4 }, skin: { Mat4 }, uboStag: buffer,
    wClip: AnimClip?, walkT: number, pitch: number, walkBobAmp: number, walkBobPhase: number,
    isRemote: boolean, flashRaise: number, itemRaise: number, crouchKOpt: number?)
    local rig = Anim.playerRig
    local pb = rig.PB
    local crouchK = clampN(crouchKOpt or 0, 0, 1)
    local downK = if isRemote then 0 else clampN((-pitch - 0.55) / 0.75, 0, 1)
    local wAmp = clampN(walkBobAmp, 0, 1)
    local sPh, cPh = math.sin(walkBobPhase), math.cos(walkBobPhase)

    local hasWalk = wClip ~= nil and wClip.bones == #bones
    local wf0, wf1, wAlpha = 0, 0, 0
    if hasWalk and wClip ~= nil and wAmp > 0.01 then
        wf0, wf1, wAlpha = Anim.sampleParams(wClip, walkT)
    end
    local function sampleWalkDelta(idx: number, weight: number): Mat4
        if not hasWalk or wClip == nil or weight <= 0.005 then
            return Mat4.identity()
        end
        local qx, qy, qz, qw = Anim.sampleQuat(wClip :: AnimClip, wf0, wf1, wAlpha, idx)
        if weight < 0.995 then
            qx, qy, qz, qw = Anim.nlerpQuat(0, 0, 0, 1, qx, qy, qz, qw, weight)
        end
        return Anim.quatMat4(qx, qy, qz, qw)
    end

    local lLeg = -0.42 * wAmp * sPh - 0.08 * downK
    local rLeg =  0.42 * wAmp * sPh - 0.08 * downK
    local lKnee = math.max(0, 0.48 * wAmp * (cPh + 0.35)) + 0.06 * downK
    local rKnee = math.max(0, 0.48 * wAmp * (-cPh + 0.35)) + 0.06 * downK
    local lFoot = 0.16 * wAmp * cPh
    local rFoot = -0.16 * wAmp * cPh
    local hipYaw = 0.05 * wAmp * sPh

    local fR, rR = clampN(flashRaise, 0, 1), clampN(itemRaise, 0, 1)
    local lSwayP, rSwayP, swayY = 0.045 * wAmp * sPh, -0.045 * wAmp * sPh, 0.03 * wAmp * cPh
    local lCurl, rCurl = lerp(0.28, 1.05, fR), lerp(0.28, 1.05, rR)
    local lThmCurl, rThmCurl = lerp(-0.15, -0.55, fR), lerp(0.15, 0.55, rR)
    local pitchAim = clampN(pitch, -0.85, 0.85)

    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        local delta: Mat4? = nil
        if i == pb.hips then
            if hasWalk then
                delta = sampleWalkDelta(i, wAmp)
            elseif math.abs(hipYaw) > 1e-4 then
                delta = Anim.axisAngleMat4(b.axY, hipYaw)
            end
            if crouchK > 0.005 then
                delta = Anim.blendDelta(delta or Mat4.identity(), Anim.axisAngleMat4(b.axX, 0.18), crouchK)
            end
        elseif i == pb.spine then
            local comp = if math.abs(hipYaw) > 1e-4 or downK > 0.005
                then Anim.axisAngleMat4(b.axX, -0.16 * downK) * Anim.axisAngleMat4(b.axY, -hipYaw * 0.45)
                else Mat4.identity()
            if hasWalk and wAmp > 0.01 then
                delta = Anim.blendDelta(comp, sampleWalkDelta(i, 0.35 * wAmp), wAmp * 0.45)
            elseif math.abs(hipYaw) > 1e-4 or downK > 0.005 then
                delta = comp
            end
            if crouchK > 0.005 then
                delta = Anim.blendDelta(delta or Mat4.identity(), Anim.axisAngleMat4(b.axX, 0.36), crouchK)
            end
        elseif i == pb.spine1 then
            if math.abs(hipYaw) > 1e-4 or downK > 0.005 then
                delta = Anim.axisAngleMat4(b.axX, -0.14 * downK) * Anim.axisAngleMat4(b.axY, -hipYaw * 0.45)
            end
            if crouchK > 0.005 then
                delta = Anim.blendDelta(delta or Mat4.identity(), Anim.axisAngleMat4(b.axX, 0.34), crouchK)
            end
        elseif i == pb.spine2 and crouchK > 0.005 then
            delta = Anim.axisAngleMat4(b.axX, 0.28 * crouchK)
        elseif isRemote and (i == pb.neck or i == pb.head) then
            local neckCrouch = if i == pb.neck then -0.58 * crouchK else 0
            delta = Anim.axisAngleMat4(b.axX, neckCrouch - pitchAim * (0.35 * (1 - 0.3 * crouchK)))
        elseif isRemote and (i == pb.lShoulder or i == pb.lUpperArm or i == pb.lForearm or i == pb.lHand) then
            local role = if i == pb.lShoulder then 1 elseif i == pb.lUpperArm then 2 elseif i == pb.lForearm then 3 else 4
            if fR > 0.02 then
                local aimX = if role == 2 then -pitchAim * 0.65 else 0
                delta = Anim.armSideDelta(b, role, fR, lSwayP + aimX, swayY, 1)
            else
                -- Natural relaxed hanging arms that swing slightly during walking (never T-pose)
                local hangWalk = if hasWalk and wAmp > 0.01 then sampleWalkDelta(i, wAmp) else nil
                if role == 1 then
                    delta = Anim.armEuler(b, -0.05, 0, 0.14)
                elseif role == 2 then
                    local rest = Anim.armEuler(b, -0.10 + 0.22 * wAmp * sPh, 0.10, 1.18)
                    local baseA = if hangWalk ~= nil then Anim.blendDelta(rest, hangWalk, 0.35 * wAmp) else rest
                    delta = if crouchK > 0.005 then Anim.blendDelta(baseA, Anim.armEuler(b, -0.42, 0.24, 1.02), crouchK) else baseA
                elseif role == 3 then
                    local restF = Anim.armEuler(b, 0.08, 0.18, -0.18)
                    delta = if crouchK > 0.005 then Anim.blendDelta(restF, Anim.armEuler(b, 0.16, 0.42, -0.82), crouchK) else restF
                else
                    delta = Anim.armEuler(b, 0.0, 0.0, 0.08)
                end
            end
        elseif isRemote and (i == pb.rShoulder or i == pb.rUpperArm or i == pb.rForearm or i == pb.rHand) then
            local role = if i == pb.rShoulder then 1 elseif i == pb.rUpperArm then 2 elseif i == pb.rForearm then 3 else 4
            if rR > 0.02 then
                delta = Anim.armSideDelta(b, role, rR, rSwayP, swayY, -1)
            else
                local hangWalk = if hasWalk and wAmp > 0.01 then sampleWalkDelta(i, wAmp) else nil
                if role == 1 then
                    delta = Anim.armEuler(b, -0.05, 0, -0.14)
                elseif role == 2 then
                    local rest = Anim.armEuler(b, -0.10 - 0.22 * wAmp * sPh, -0.10, -1.18)
                    local baseA = if hangWalk ~= nil then Anim.blendDelta(rest, hangWalk, 0.35 * wAmp) else rest
                    delta = if crouchK > 0.005 then Anim.blendDelta(baseA, Anim.armEuler(b, -0.42, -0.24, -1.02), crouchK) else baseA
                elseif role == 3 then
                    local restF = Anim.armEuler(b, 0.08, -0.18, 0.18)
                    delta = if crouchK > 0.005 then Anim.blendDelta(restF, Anim.armEuler(b, 0.16, -0.42, 0.82), crouchK) else restF
                else
                    delta = Anim.armEuler(b, 0.0, 0.0, -0.08)
                end
            end
        elseif isRemote and rig.lThumb[i] then delta = Anim.axisAngleMat4(b.axY, lThmCurl)
        elseif isRemote and rig.lFinger[i] then delta = Anim.axisAngleMat4(b.axZ, lCurl)
        elseif isRemote and rig.rThumb[i] then delta = Anim.axisAngleMat4(b.axY, rThmCurl)
        elseif isRemote and rig.rFinger[i] then delta = Anim.axisAngleMat4(b.axZ, -rCurl)
        elseif i == pb.lThigh or i == pb.rThigh or i == pb.lShin or i == pb.rShin
            or i == pb.lFoot or i == pb.rFoot or i == pb.lToe or i == pb.rToe then
            if hasWalk then
                delta = sampleWalkDelta(i, wAmp)
            elseif i == pb.lThigh then delta = Anim.axisAngleMat4(b.axX, lLeg)
            elseif i == pb.rThigh then delta = Anim.axisAngleMat4(b.axX, rLeg)
            elseif i == pb.lShin then delta = Anim.axisAngleMat4(b.axX, lKnee)
            elseif i == pb.rShin then delta = Anim.axisAngleMat4(b.axX, rKnee)
            elseif i == pb.lFoot then delta = Anim.axisAngleMat4(b.axX, lFoot)
            elseif i == pb.rFoot then delta = Anim.axisAngleMat4(b.axX, rFoot)
            end
            if crouchK > 0.005 then
                local cAng = if i == pb.lThigh or i == pb.rThigh then -2.05
                    elseif i == pb.lShin or i == pb.rShin then 2.40
                    elseif i == pb.lFoot or i == pb.rFoot then -0.55
                    else 0
                if cAng ~= 0 then
                    delta = Anim.blendDelta(delta or Mat4.identity(), Anim.axisAngleMat4(b.axX, cAng), crouchK)
                end
            end
        end

        local lmat = if delta ~= nil then Mat4.multiplyAffine(tmp, b.localRest, delta) else b.localRest
        if b.parent > 0 then
            Mat4.multiplyAffine(world[i], world[b.parent], lmat)
        else
            Mat4.multiplyAffine(world[i], Mat4.identity(), lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(uboStag, 32 + (i - 1) * 64)
    end
end

-- First-person Remy full-body pose (armless): Walking.fbx lower body & subtle downward pitch lean
function Anim.evalPlayer(bones: { AnimBone }, world: { Mat4 }, skin: { Mat4 }, uboStag: buffer,
    wClip: AnimClip?, walkT: number, pitch: number, walkBobAmp: number, walkBobPhase: number)
    evalRemyArmature(bones, world, skin, uboStag, wClip, walkT, pitch, walkBobAmp, walkBobPhase, false, 0, 0, 0)
end

-- Third-person partner Remy pose: complete connected head, arms, torso & legs with light/item raises & table crouch
function Anim.evalRemotePlayer(bones: { AnimBone }, world: { Mat4 }, skin: { Mat4 }, uboStag: buffer,
    wClip: AnimClip?, walkT: number, pitch: number, walkBobAmp: number, walkBobPhase: number,
    flashRaise: number, itemRaise: number, crouchKOpt: number?)
    evalRemyArmature(bones, world, skin, uboStag, wClip, walkT, pitch, walkBobAmp, walkBobPhase, true, flashRaise, itemRaise, crouchKOpt)
end

function Anim.armEuler(b: AnimBone, x: number, y: number, z: number): Mat4
    return Anim.axisAngleMat4(b.axX, x) * Anim.axisAngleMat4(b.axY, y) * Anim.axisAngleMat4(b.axZ, z)
end

function Anim.armSideDelta(b: AnimBone, role: number, raise: number, swayP: number, swayY: number, side: number): Mat4?
    if role == 1 then
        return Anim.blendDelta(Anim.armEuler(b, -0.35, 0, 0.25 * side), Anim.armEuler(b, 0, 0.14 * side, -0.08 * side), raise)
    elseif role == 2 then
        return Anim.blendDelta(Anim.armEuler(b, -0.55, 0.20 * side, 1.35 * side), Anim.armEuler(b, swayP, (1.36 + swayY * side) * side, 0.20 * side), raise)
    elseif role == 3 then
        return Anim.blendDelta(Anim.armEuler(b, 0, 0.50 * side, 0.30 * side), Anim.armEuler(b, 0, -0.06 * side, (-0.72 + swayP * 0.5 * side) * side), raise)
    end
    return Anim.blendDelta(Mat4.identity(), Anim.armEuler(b, 0.20, -0.46 * side, 0.42 * side), raise)
end

-- Detached floating FPS arms procedurally parented to camera eye & basis (right, up, fwd)
function Anim.evalFpsArms(bones: { AnimBone }, world: { Mat4 }, skin: { Mat4 }, armsStag: buffer,
    flashRaise: number, itemRaise: number, walkBobAmp: number, walkBobPhase: number,
    fwd: Vec3, right: Vec3, up: Vec3,
    actReachOpt: number?, actPushOpt: number?, actLiftOpt: number?, actYawOpt: number?, actPitchOpt: number?, actRollOpt: number?,
    actLReachOpt: number?, actLPushOpt: number?, actLLiftOpt: number?, actLYawOpt: number?, actLPitchOpt: number?, actLRollOpt: number?)
    if #world < #bones then
        return
    end
    local rig = Anim.playerRig
    local pb = rig.PB
    local actReach = clampN(actReachOpt or 0, 0, 1)
    local actPush = clampN(actPushOpt or 0, 0, 1)
    local actLift = actLiftOpt or 0
    local actYaw = actYawOpt or 0
    local actPitch = actPitchOpt or 0
    local actRoll = actRollOpt or 0
    local actLReach = clampN(actLReachOpt or 0, 0, 1)
    local actLPush = actLPushOpt or 0
    local actLLift = actLLiftOpt or 0
    local actLYaw = actLYawOpt or 0
    local actLPitch = actLPitchOpt or 0
    local actLRoll = actLRollOpt or 0
    local f = clampN(math.max(flashRaise, actLReach), 0, 1)
    local r = clampN(math.max(itemRaise, actReach), 0, 1)
    local wAmp = clampN(walkBobAmp, 0, 1)
    local sPh, cPh = math.sin(walkBobPhase), math.cos(walkBobPhase)
    local ox = 0.008 * wAmp * cPh + actYaw * 0.06 + actLYaw * 0.05
    local oy = -1.59 - 0.0045 * wAmp * math.abs(sPh) + actLift * 0.06 + actLLift * 0.05
    local oz = -0.22 + math.max(actPush, actLPush) * 0.14 + math.min(0, actLPush) * 0.06
    local camFrame = Mat4.values(
        right.x, right.y, right.z, 0, up.x, up.y, up.z, 0, fwd.x, fwd.y, fwd.z, 0,
        right.x * ox + up.x * oy + fwd.x * oz,
        right.y * ox + up.y * oy + fwd.y * oz,
        right.z * ox + up.z * oy + fwd.z * oz, 1
    )
    local hideMat = Mat4.values(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, -10, -10, 1)
    local lSwayP, rSwayP, swayY = 0.035 * wAmp * sPh, -0.035 * wAmp * sPh, 0.025 * wAmp * cPh
    local lCurl, rCurl = lerp(0.28, 1.05, f), lerp(0.28, 1.05, r)
    local lThmCurl, rThmCurl = lerp(-0.15, -0.55, f), lerp(0.15, 0.55, r)
    local actActive = math.abs(actPush) > 0.005 or math.abs(actLift) > 0.005 or math.abs(actYaw) > 0.005
        or math.abs(actPitch) > 0.005 or math.abs(actRoll) > 0.005
    local actLActive = math.abs(actLPush) > 0.005 or math.abs(actLLift) > 0.005 or math.abs(actLYaw) > 0.005
        or math.abs(actLPitch) > 0.005 or math.abs(actLRoll) > 0.005
    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        if (i == pb.lShoulder and f <= 0.01) or (i == pb.rShoulder and r <= 0.01) then
            world[i] = hideMat
            Mat4.multiplyAffine(skin[i], hideMat, b.ibm)
            skin[i]:writeToBuffer(armsStag, 32 + (i - 1) * 64)
            continue
        end
        local delta: Mat4? = nil
        if i == pb.lShoulder then delta = Anim.armSideDelta(b, 1, f, lSwayP, swayY, 1)
        elseif i == pb.rShoulder then delta = Anim.armSideDelta(b, 1, r, rSwayP, swayY, -1)
        elseif i == pb.lUpperArm then
            if actLActive then
                local pose = Anim.armEuler(b, lSwayP - actLLift * 0.92 + actLPitch * 0.25, 1.36 + actLPush * 0.18 + swayY + actLYaw * 0.65, 0.20 - actLPush * 0.12)
                delta = Anim.blendDelta(Anim.armEuler(b, -0.55, 0.20, 1.35), pose, f)
            else
                delta = Anim.armSideDelta(b, 2, f, lSwayP, swayY, 1)
            end
        elseif i == pb.rUpperArm then
            if actActive then
                local pose = Anim.armEuler(b, rSwayP - actLift * 0.95 + actPitch * 0.28, -(1.36 + actPush * 0.18 + swayY) + actYaw * 0.70, -0.20 + actPush * 0.12)
                delta = Anim.blendDelta(Anim.armEuler(b, -0.55, -0.20, -1.35), pose, r)
            else
                delta = Anim.armSideDelta(b, 2, r, rSwayP, swayY, -1)
            end
        elseif i == pb.lForearm then
            if actLActive then
                local pose = Anim.armEuler(b, actLPitch * 0.55, -0.06 - actLRoll * 0.35, -0.72 + actLPush * 0.48 + lSwayP * 0.5)
                delta = Anim.blendDelta(Anim.armEuler(b, 0, 0.50, 0.30), pose, f)
            else
                delta = Anim.armSideDelta(b, 3, f, lSwayP, swayY, 1)
            end
        elseif i == pb.rForearm then
            if actActive then
                local pose = Anim.armEuler(b, actPitch * 0.55, 0.06 + actRoll * 0.35, 0.72 - actPush * 0.44 - rSwayP * 0.5)
                delta = Anim.blendDelta(Anim.armEuler(b, 0, -0.50, -0.30), pose, r)
            else
                delta = Anim.armSideDelta(b, 3, r, rSwayP, swayY, -1)
            end
        elseif i == pb.lHand then
            if actLActive then
                local pose = Anim.armEuler(b, 0.20 + actLPitch * 0.65, -0.46 + actLYaw * 0.35, 0.42 - actLRoll * 0.85)
                delta = Anim.blendDelta(Mat4.identity(), pose, f)
            else
                delta = Anim.armSideDelta(b, 4, f, lSwayP, swayY, 1)
            end
        elseif i == pb.rHand then
            if actActive then
                local pose = Anim.armEuler(b, 0.20 + actPitch * 0.65, 0.46 + actYaw * 0.35, -0.42 + actRoll * 0.85)
                delta = Anim.blendDelta(Mat4.identity(), pose, r)
            else
                delta = Anim.armSideDelta(b, 4, r, rSwayP, swayY, -1)
            end
        elseif rig.lThumb[i] then delta = Anim.axisAngleMat4(b.axY, lThmCurl)
        elseif rig.lFinger[i] then delta = Anim.axisAngleMat4(b.axZ, lCurl)
        elseif rig.rThumb[i] then delta = Anim.axisAngleMat4(b.axY, rThmCurl)
        elseif rig.rFinger[i] then delta = Anim.axisAngleMat4(b.axZ, -rCurl)
        end
        local lmat = if delta ~= nil then Mat4.multiplyAffine(tmp, b.localRest, delta) else b.localRest
        if b.parent > 0 then
            Mat4.multiplyAffine(world[i], world[b.parent], lmat)
        else
            Mat4.multiplyAffine(world[i], camFrame, lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(armsStag, 32 + (i - 1) * 64)
    end
end

function Anim.evalActionRightArm(self: any): (number, number, number, number, number, number)
    local rReach: number, rPush: number, rLift: number, rYaw: number, rPitch: number, rRoll: number = 0, 0, 0, 0, 0, 0
    local k: string = self.actKind or ""
    local ar: number = self.actArmRaise or 0
    local aDur: number = self.actDur or 0
    local gT: number = self.grabT or 0
    local gDur: number = self.grabDur or 0
    if k ~= "" and aDur > 0 then
        local p = clampN((self.actT or 0) / aDur, 0, 1)
        if k == "breaker" then
            if p < 0.28 then
                local u = p / 0.28
                local s = u * u * (3 - 2 * u)
                rReach, rPush, rLift = ar, s * 0.92, s * 0.22
            elseif p < 0.72 then
                local w = (p - 0.28) / 0.44
                local s = w * w * (3 - 2 * w)
                rReach, rPush, rLift, rPitch = ar, 0.92, lerp(0.22, -0.18, s), s * 0.42
            else
                local w = (p - 0.72) / 0.28
                local s = w * w * (3 - 2 * w)
                rReach, rPush, rLift, rPitch = ar, lerp(0.92, 0, s), lerp(-0.18, 0, s), lerp(0.42, 0, s)
            end
        elseif k == "screwdriver" then
            local cX = { -0.14, 0.14, -0.14, 0.14 }
            local cY = { 0.15, 0.15, -0.10, -0.10 }
            local u = p * 4
            local q = math.min(4, math.floor(u) + 1)
            local pq = math.max(1, q - 1)
            local lp = u - math.floor(u)
            if q == 4 and u >= 4 then lp = 1 end
            local tr = clampN(lp / 0.22, 0, 1)
            local yaw = if q == 1 then lerp(0, cX[1], tr) else lerp(cX[pq], cX[q], tr)
            local lift = if q == 1 then lerp(0, cY[1], tr) else lerp(cY[pq], cY[q], tr)
            local spin = if lp > 0.18 then math.sin(lp * math.pi * 6.0) * 0.95 else 0
            local push = 0.92 * (if p > 0.90 then lerp(1, 0, (p - 0.90) / 0.10) else 1)
            rReach, rPush, rLift, rYaw, rPitch, rRoll = ar, push, lift, yaw, -0.14, spin
        elseif k == "crowbar" then
            local sp = (p * 2) % 1
            if sp < 0.45 then
                local w = sp / 0.45
                rReach, rPush, rLift, rYaw, rPitch = ar, 0.95 * math.sin(w * math.pi * 0.5), 0.08, -0.05, -0.35 * w
            else
                local w = (sp - 0.45) / 0.55
                local s = w * w * (3 - 2 * w)
                rReach, rPush, rLift, rYaw, rPitch, rRoll = ar, lerp(0.95, 0.42, s), lerp(0.08, -0.18, s), lerp(-0.05, 0.06, s), lerp(-0.35, 0.78, s), 0.22 * math.sin(w * math.pi)
            end
        elseif k == "cut" then
            local s = math.sin(p * math.pi)
            rReach, rPush, rLift, rPitch, rRoll = ar, 0.95 * s, 0.05 * s, 0.28 * s, -0.35 + 0.90 * s
        elseif k == "key" then
            local push = clampN(math.sin(p * math.pi) * 1.3, 0, 1)
            local twist = if p > 0.35 then math.sin(((p - 0.35) / 0.65) * math.pi) * 1.15 else 0
            rReach, rPush, rLift, rRoll = ar, push * 0.92, 0.04 * push, twist
        elseif k == "wrench" then
            rReach, rPush, rLift, rPitch, rRoll = ar, 0.90 * math.sin(p * math.pi), 0.04, 0.18 * math.sin(p * math.pi * 2), math.sin(p * math.pi * 3) * 0.85
        else
            local s = math.sin(p * math.pi)
            rReach, rPush, rLift, rPitch = ar, 0.92 * s, 0.06 * s, 0.20 * s
        end
    elseif gT > 0 and gDur > 0 then
        local gp = clampN(1 - gT / gDur, 0, 1)
        local s = math.sin(gp * math.pi)
        rReach, rPush, rLift, rYaw, rPitch = clampN(s * 1.4, 0, 1), 0.88 * s, -0.04 * s, -0.06 * s, 0.34 * s
    elseif self.hosp ~= nil and self.heldItem == 9 and (self.hosp.cureReloadT or 0) > 0 then
        local rt = self.hosp.cureReloadT or 0
        local dur = math.max(self.hosp.cureReloadDur or 2.1, 0.1)
        local p = clampN(1 - rt / dur, 0, 1)
        if p < 0.14 then
            local rk = math.sin((p / 0.14) * math.pi)
            rReach, rPush, rLift, rPitch = 1.0, -0.25 * rk, 0.09 * rk, -0.55 * rk
        elseif p < 0.82 then
            local w = clampN((p - 0.14) / 0.68, 0, 1)
            local dip = math.sin(w * math.pi)
            rReach, rPush, rLift, rYaw, rPitch, rRoll = 1.0, 0.10 * dip, -0.10 * dip, 0.24 * dip, 0.22 * dip, -0.95 * dip
        else
            local w = 1 - clampN((p - 0.82) / 0.18, 0, 1)
            rReach, rRoll = 1.0, -0.22 * w
        end
    elseif self.heldItem == 9 then
        -- Ready-aim tactical grip so Cure Dart Gun stays clearly visible in right hand
        rReach, rPush, rLift, rYaw, rPitch, rRoll = 1.0, 0.08, 0.04, 0.02, 0.0, 0.0
    end
    return rReach :: number, rPush :: number, rLift :: number, rYaw :: number, rPitch :: number, rRoll :: number
end

function Anim.evalActionLeftArm(self: any): (number, number, number, number, number, number)
    local lReach: number, lPush: number, lLift: number, lYaw: number, lPitch: number, lRoll: number = 0, 0, 0, 0, 0, 0
    local lk: string = self.actLeftKind or ""
    local lT: number = self.actLeftT or 0
    local lDur: number = self.actLeftDur or 0
    if lk ~= "" and lT > 0 and lDur > 0 then
        local lp = clampN(1 - lT / lDur, 0, 1)
        if lk == "throwGlow" then
            local bell = math.sin(lp * math.pi)
            lReach = clampN(bell * 1.5, 0, 1)
            if lp < 0.22 then
                local w = lp / 0.22
                lPush, lLift, lPitch = -0.35 * w, 0.18 * w, -0.45 * w
            elseif lp < 0.62 then
                local w = (lp - 0.22) / 0.40
                local s = 1 - (1 - w) * (1 - w)
                lPush, lLift, lPitch, lYaw = lerp(-0.35, 1.0, s), lerp(0.18, -0.06, s), lerp(-0.45, 0.58, s), 0.12 * s
            else
                local w = (lp - 0.62) / 0.38
                lPush, lLift, lPitch, lYaw = lerp(1.0, 0, w), lerp(-0.06, 0, w), lerp(0.58, 0, w), lerp(0.12, 0, w)
            end
        elseif lk == "locker" then
            local s = math.sin(lp * math.pi)
            lReach, lPush, lLift, lYaw, lPitch = clampN(s * 1.45, 0, 1), 0.92 * s, 0.08 * s, 0.14 * s, 0.22 * s
        end
    end
    return lReach :: number, lPush :: number, lLift :: number, lYaw :: number, lPitch :: number, lRoll :: number
end

-- Downed Remy full-body pose: plays Dying Backwards once and stays laying down on the final frame
function Anim.evalDyingPlayer(bones: { AnimBone }, world: { Mat4 }, skin: { Mat4 }, uboStag: buffer,
    dClip: AnimClip?, downT: number)
    while #world < #bones do
        world[#world + 1] = Mat4.identity()
        skin[#skin + 1] = Mat4.identity()
    end
    local hasClip = dClip ~= nil and dClip.bones == #bones and dClip.frames > 0
    local f0, f1, alpha = 0, 0, 0
    if hasClip and dClip ~= nil then
        f0, f1, alpha = Anim.sampleClamped(dClip, downT)
    end
    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        local lmat = b.localRest
        if hasClip and dClip ~= nil then
            local qx, qy, qz, qw = Anim.sampleQuat(dClip :: AnimClip, f0, f1, alpha, i)
            lmat = Mat4.multiplyAffine(tmp, b.localRest, Anim.quatMat4(qx, qy, qz, qw))
        end
        local pw = if b.parent > 0 then world[b.parent] else nil
        if pw ~= nil then
            Mat4.multiplyAffine(world[i], pw, lmat)
        else
            Mat4.multiplyAffine(world[i], Mat4.identity(), lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(uboStag, 32 + (i - 1) * 64)
    end
end

-- Infected Hospital Staff zombie-limp procedural clip blend (dragging foot, twisted neck, reaching hands)
function Anim.evalLimper(bones: { AnimBone }, world: { Mat4 }, skin: { Mat4 }, uboStag: buffer,
    walkClip: AnimClip?, walkT: number, t: number, alert: boolean)
    local pb = Anim.playerRig.PB
    local hasWalk = walkClip ~= nil and walkClip.bones == #bones and walkClip.frames > 0
    local f0, f1, alpha = 0, 0, 0
    if hasWalk and walkClip ~= nil then
        f0, f1, alpha = Anim.sampleParams(walkClip, walkT)
    end
    local ph = walkT * 5.0
    local limpBob = math.sin(ph)
    local reachAmt = if alert then 1.0 else 0.45
    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        local lmat = b.localRest
        if hasWalk and walkClip ~= nil then
            local qx, qy, qz, qw = Anim.sampleQuat(walkClip :: AnimClip, f0, f1, alpha, i)
            lmat = Mat4.multiplyAffine(tmp, b.localRest, Anim.quatMat4(qx, qy, qz, qw))
        end
        local delta: Mat4? = nil
        if i == pb.spine1 or i == pb.spine2 then
            delta = Anim.armEuler(b, 0.26 + 0.08 * limpBob, 0.12 * math.cos(ph), 0.22 * math.sin(ph * 0.5))
        elseif i == pb.neck or i == pb.head then
            delta = Anim.armEuler(b, -0.22, 0.28 * math.sin(t * 1.8), 0.42 + 0.12 * math.cos(t * 2.7))
        elseif i == pb.lUpperArm then
            delta = Anim.armEuler(b, -0.95 * reachAmt + 0.18 * limpBob, 0.35, 0.85)
        elseif i == pb.rUpperArm then
            delta = Anim.armEuler(b, -0.82 * reachAmt - 0.18 * limpBob, -0.35, -0.85)
        elseif i == pb.rForearm then
            delta = Anim.armEuler(b, -0.35 * reachAmt, 0.0, -0.30)
        end
        if delta ~= nil then
            lmat = Mat4.multiplyAffine(tmp, lmat, delta)
        end
        if b.parent > 0 then
            Mat4.multiplyAffine(world[i], world[b.parent], lmat)
        else
            Mat4.multiplyAffine(world[i], Mat4.identity(), lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(uboStag, 32 + (i - 1) * 64)
    end
end

-- Infected Hospital Doctor / Nurse evaluation using zombie_walk, zombie_run, and zombie_crawl
-- Returns vertical rootY offset so zombie_crawl lies flat on the hospital floor.
function Anim.evalZombie(bones: { AnimBone }, world: { Mat4 }, skin: { Mat4 }, uboStag: buffer,
    walkClip: AnimClip?, runClip: AnimClip?, crawlClip: AnimClip?,
    runTime: number, crawlTime: number, isCrawl: boolean, alert: boolean, t: number): number
    while #world < #bones do
        world[#world + 1] = Mat4.identity()
        skin[#skin + 1] = Mat4.identity()
    end
    local pb = Anim.playerRig.PB
    local clip: AnimClip? = if isCrawl then crawlClip elseif alert then (runClip or walkClip) else (walkClip or runClip)
    local animT = if isCrawl then (crawlTime * 0.92) elseif alert then runTime else (crawlTime * 0.85)
    local hasClip = clip ~= nil and clip.bones == #bones and clip.frames > 0
    local f0, f1, alpha = 0, 0, 0
    local ry = 0
    if hasClip and clip ~= nil then
        f0, f1, alpha = Anim.sampleParams(clip, animT)
        local _rx, rootY = Anim.sampleRoot(clip, animT)
        ry = rootY
    end
    local twitch = math.sin(t * 7.4) * (if math.sin(t * 1.9) > 0.55 then 0.22 else 0.04)
    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        local lmat = b.localRest
        if hasClip and clip ~= nil then
            local qx, qy, qz, qw = Anim.sampleQuat(clip :: AnimClip, f0, f1, alpha, i)
            lmat = Mat4.multiplyAffine(tmp, b.localRest, Anim.quatMat4(qx, qy, qz, qw))
        end
        if not isCrawl and (i == pb.neck or i == pb.head) then
            local tilt = Anim.armEuler(b, -0.08, twitch * 0.65, 0.24 + twitch)
            lmat = Mat4.multiplyAffine(tmp, lmat, tilt)
        end
        local pw = if b.parent > 0 then world[b.parent] else nil
        if pw ~= nil then
            Mat4.multiplyAffine(world[i], pw, lmat)
        else
            Mat4.multiplyAffine(world[i], Mat4.identity(), lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(uboStag, 32 + (i - 1) * 64)
    end
    return ry
end

return Anim
