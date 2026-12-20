-- KILL THE LIGHT
-- First-person escape horror. You have a flashlight. It has ears.
--
-- One Layout script drives everything:
--   3D   : a real GPU pipeline (scene.wgsl on a GPU canvas): every visible box
--          face is a world-space quad in one vertex buffer, the hardware depth
--          buffer (write on, compare less, near plane 0.05) keeps walls from
--          clipping out, and the fragment shader does the flashlight 3D
--          spotlight, distance fog and procedural patterns per pixel
--   2D   : HUD, vignette, flashlight glow and the start / win / death screens
--   AI   : a blind 4-state monster (patrol / investigate / hunt / search)
--   audio: distance-attenuated loops + one-shots (mono, faked spatial)
--
-- Looking around (the OS cursor is hidden during play; Rive has no pointer lock):
--   keyboard  left/right arrows or Q / E yaw continuously, up/down arrows pitch
--   mouse     1:1 mouse delta across the screen; holding against the outer ~24 pt
--             window border continues turning smoothly for endless 360° rotation

type Vec3 = { x: number, y: number, z: number }

-- material ids (drive the shading table)
local MAT = {
    floor = 0.0, wall = 1.0, ceiling = 2.0, pillar = 3.0, closet = 4.0,
    door = 5.0, fallenTile = 6.0, frame = 7.0,
    led = 8.0,        -- + 0..3 instance; flag 0 = red blink, 1 = green
    sign = 12.0,
    monBody = 13.0,
    monEye = 14.0,
    item = 15.0,      -- puzzle item; flag 1..10 encodes kind/color
    hand = 16.0,      -- first-person hands, sleeves & tool metals
    glow = 17.0,      -- emissive thrown glowstick beacon
    modColor = 19.0,  -- custom RGB carried in material, flag, and UV channels
}

local PHASE = { menu = 0, play = 1, dead = 2, won = 3, paused = 4 }
local MSTATE = { patrol = 0, investigate = 1, hunt = 2, search = 3, peek = 4 }

-- key codes exactly as `rive schema KeyboardInput` reports
local KEY = {
    a = 65, c = 67, d = 68, e = 69, f = 70, g = 71, h = 72, j = 74, l = 76, n = 78, q = 81, r = 82, s = 83, t = 84, w = 87, x = 88,
    space = 32, enter = 257, tab = 258, kpEnter = 335, esc = 256, bs = 259, shiftL = 340, shiftR = 344,
    up = 265, down = 264, left = 263, right = 262,
    k0 = 48, k1 = 49, k2 = 50, k3 = 51, k4 = 52, k5 = 53, k6 = 54, k7 = 55,
    kp0 = 320, kp1 = 321, kp2 = 322, kp3 = 323, kp4 = 324, kp5 = 325, kp6 = 326, kp7 = 327,
}

type Box = {
    x: number, y: number, z: number,   -- center
    sx: number, sy: number, sz: number, -- full size
    mat: number,
    flag: number,
    collide: boolean,
    tag: string,
    floor: number, -- 0 = shared/stairwell, 1 = floor 1, 2 = floor 2
    color: Vec3?,
}

type Breaker = { pos: Vec3, on: boolean, ledIdx: number, faceYaw: number, leverAnim: number }
type Hazard = { pos: Vec3, kind: number, armed: boolean, floor: number }
type LocalMesh = {
    v: { number },
    mf: { number },
    count: number,
}
type AnimClip = {
    buf: buffer,
    frames: number,
    bones: number,
    dur: number,
}
type ClosetPart = {
    rbIdx: number,
    u: number,
    v: number,
    yOff: number,
}
type Closet = {
    pos: Vec3,
    faceYaw: number,
    prompt: Vec3,
    kind: string, -- "locker" or "bench"
    sx: number,
    sz: number,
    exitPos: Vec3,
    floor: number,
    occupiedBy: number, -- 0 = free, 1 = host, 2 = guest
    hingeX: number?,
    hingeZ: number?,
    ox: number?,
    oz: number?,
    tx: number?,
    tz: number?,
    doorAnim: number?,
    doorParts: { ClosetPart }?,
}
type Item = {
    id: number,
    name: string,
    pos: Vec3,
    initPos: Vec3,
    boxIdx: number,
    sx: number,
    sy: number,
    sz: number,
    heldBy: number, -- 0 = world, 1 = host, 2 = guest
}
type IntDoor = {
    pos: Vec3,
    open: boolean,
    boxIdx: number,
    horiz: boolean, -- true = spans X (blocks N/S), false = spans Z (blocks E/W)
    bashT: number,
}
type PuzState = {
    fuseCoverOpen: boolean,
    fuseInserted: boolean,
    workshopUnlocked: boolean,
    closetOpen: boolean,
    safeOpen: boolean,
    escapeChainCut: boolean,
    escapePlanksRemoved: boolean,
    deadboltUnlocked: boolean,
    escapeOpen: boolean,
    l3VentOpen: boolean,
    l3CageOpen: boolean,
    l3UtilityOpen: boolean,
    l3HatchOpen: boolean,
    l3ExitOpen: boolean,
    swStairDone: boolean,
    swEscapeDone: boolean,
}
type PartnerState = {
    connected: boolean,
    pos: Vec3,
    smoothPos: Vec3,
    yaw: number,
    smoothYaw: number,
    pitch: number,
    smoothPitch: number,
    flashOn: boolean,
    glowHolding: boolean,
    hidden: boolean,
    hiddenSlot: number,
    heldItem: number,
    walkAmp: number,
    walkT: number,
    walkBobPhase: number,
    flashRaise: number,
    itemRaise: number,
    sprinting: boolean,
    noiseLevel: number,
    wadeT: number,
    stepT: number,
}
type RotBox = {
    x: number, y: number, z: number,
    sx: number, sy: number, sz: number,
    rx: number, ry: number, rz: number,
    mat: number, flag: number, floor: number,
    tag: string?,
    color: Vec3?,
}
type ModProp = {
    id: string, map: number | string, x: number, y: number, z: number,
    sx: number, sy: number, sz: number, mat: number, floor: number,
}
type ModStroke = {
    id: string, map: number | string, x: number, y: number, z: number,
    yaw: number, floor: number, color: Vec3,
    x1: number, y1: number, x2: number, y2: number,
}
type InstalledMod = {
    id: string, name: string, description: string, author: string, version: string,
    enabled: boolean, status: string, error: string, removable: boolean,
}
type DrySpot = { x: number, z: number, hx: number, hz: number }
type Keycard = { id: number, pos: Vec3, taken: boolean, boxIdx: number, gateTag: string }
type GlowPickup = { pos: Vec3, count: number, taken: boolean, boxIdx: number, gateTag: string }
type LiveGlow = {
    pos: Vec3, vel: Vec3,
    rot: Vec3, spin: Vec3,
    life: number, maxLife: number,
    bounced: boolean,
}
type SecLight = { pos: Vec3, seed: number }
type PipeLeak = { pos: Vec3, dir: Vec3, floor: number, z: number, hissT: number, seed: number }
type Monster = {
    id: number,
    pale: number,
    pos: Vec3,
    state: number,
    target: Vec3,
    headYaw: number,
    stateT: number,
    listenT: number,
    listenMax: number,
    swirlT: number,
    angle: number,
    stuckT: number,
    progPos: Vec3,
    noProgT: number,
    stepPhase: number,
    lightExposure: number,
    lightPos: Vec3,
    animPhase: number,
    animHunch: number,
    animStride: number,
    animReach: number,
    animTilt: number,
    animFreq: number,
    animCrawl: number,
    crawlTime: number,
    runTime: number,
    watchSlot: number,
    watchHostile: boolean,
    peekCd: number,
    patrolVol: number,
    patrolDelay: number,
    patrolOutT: number,
    patrolSnd: AudioSound?,
    lastSectors: { number },
    ubo: GPUBuffer?,
    uboStag: buffer,
    bg: GPUBindGroup?,
    world: { Mat4 },
    skin: { Mat4 },
    hospKind: number?,
    hospWing: string?,
    hospHome: Vec3?,
    hospSurgeT: number?,
    hospCured: boolean?,
    hospDead: boolean?,
    hospNeutralized: boolean?,
    hospBayWait: boolean?,
    hospLeapT: number?,
    stalkerFrozen: boolean?,
    hospStalkMem: number?,
    hospStalkPos: Vec3?,
    hospMoveSpeed: number?,
    limperBg: GPUBindGroup?,
    limperSkin: any?,
    stuckRescue: number?,
    lastRescuePos: Vec3?,
}

type Voice = { src: AudioSource?, snd: AudioSound?, vol: number, base: number }

type WraithBone = {
    parent: number,       -- 0 for root, 1..69 otherwise
    localRest: Mat4,
    ibm: Mat4,
    axX: { number },      -- character +X in bone local space
    axY: { number },      -- character +Y in bone local space
    axZ: { number },      -- character +Z in bone local space
}

type Game = {
    context: Context?,
    font: Font?,
    size: Vector,
    scale: number,
    time: number,

    phase: number,
    deadT: number,
    scareDist: number,
    wonT: number,
    winTime: number,
    pauseT: number,

    pos: Vec3,
    yaw: number,
    pitch: number,
    vel: Vec3,
    stamina: number,
    sprinting: boolean,
    flashOn: boolean,
    hidden: boolean,
    hiddenSlot: number,
    seenEntering: boolean,
    noiseLevel: number,
    lightExposure: number,
    lightPos: Vec3,
    walkBobPhase: number,
    walkBobAmp: number,

    mpos: Vec3,
    mstate: number,
    mtarget: Vec3,
    mheadYaw: number,
    mstateT: number,
    mlistenT: number,
    mSwirlT: number,
    mangle: number,
    mStuckT: number,
    mProgPos: Vec3,
    mNoProgT: number,
    mStepPhase: number,

    boxes: { Box },
    modProps: { ModProp },
    modStrokes: { ModStroke },
    modTints: { [number]: Vec3 },
    modMechanics: { [string]: number },
    installedMods: { InstalledMod },
    modManagerError: string,
    modPage: number,
    grid: { [number]: { number } },
    navBlocked: { boolean },
    navGate: { number },
    waypoints: { Vec3 },
    waypoints2: { Vec3 },
    waypoints3: { Vec3 },
    rotBoxes: { RotBox },
    drySpots: { DrySpot },
    keycards: { Keycard },
    glowPickups: { GlowPickup },
    liveGlows: { LiveGlow },
    secLights: { SecLight },
    pipeLeaks: { PipeLeak },
    monsters: { Monster },
    killerIdx: number,
    deathVictim: number,
    downed: boolean,
    downT: number,
    reviveGraceT: number,
    keycardsHeld: number,
    glowSticks: number,
    glowHolding: boolean,
    walkSplashT: number,
    suppressLeftClick: boolean,
    breakers: { Breaker },
    hazards: { Hazard },
    closets: { Closet },
    items: { Item },
    intDoors: { IntDoor },
    heldItem: number,
    puz: PuzState,
    doorOpen: boolean,
    doorUnlocked: boolean,
    breakersOn: number,
    signOn: boolean,
    powerSurgeT: number,
    grabT: number,
    grabDur: number,
    actLeftKind: string,
    actLeftT: number,
    actLeftDur: number,
    landDip: number,
    landVel: number,
    prevGroundY: number,
    wasSprinting: boolean,
    stepShake: number,
    stepShakeDir: number,
    checkpointLevel: number,
    cpDoorOpen: boolean,
    cpNoticeT: number,
    coopMode: boolean,
    builtCoopMap: boolean,
    cfg: any,
    lobbySub: string,
    joinInput: string,
    netRole: string,
    netRoom: string,
    netStatus: string,
    netSeqOut: number,
    netSeqIn: number,
    netSendAcc: number,
    netWarnT: number,
    netWarnText: string,
    partner: PartnerState,
    swStair: { number },
    swEscape: { number },
    swExit: { number },
    guestActSeq: number,
    guestDropSeq: number,
    guestThrowSeq: number,
    guestThrowVel: Vec3,
    lastGuestActSeq: number,
    lastGuestDropSeq: number,
    lastGuestThrowSeq: number,
    lastSfxSeq: number,
    txSfxSeq: number,
    txSfxName: string,
    txSfxX: number,
    txSfxY: number,
    txSfxZ: number,
    txSfxRad: number,
    txSfxVol: number,
    keys: { [number]: boolean },

    -- GPU scene (scene.wgsl): the GPU resources are built in init and
    -- rebuilt on resize; the world-space staging buffers are built here
    canvas: GPUCanvas?,
    depthTex: GPUTexture?,
    depthView: GPUTextureView?,
    vbufO: GPUBuffer?,
    vbufE: GPUBuffer?,
    uboBuf: GPUBuffer?,
    bindGroup: GPUBindGroup?,
    sceneLayout: GPUBindGroupLayout?,
    puddleSamp: GPUSampler?,
    puddleAlb: Image?,
    puddleNrm: Image?,
    puddleRgh: Image?,
    puddleBound: boolean,
    medAlb: Image?,
    medBound: boolean,
    pipeO: GPUPipeline?,
    pipeE: GPUPipeline?,
    pipeM: GPUPipeline?,
    pipeS: GPUPipeline?,
    pipeFX: GPUPipeline?,
    fxVBuf: GPUBuffer?,
    fxStag: buffer,
    fxVerts: number,
    shroudVBuf: GPUBuffer?,
    shroudStag: buffer,
    wraithVBuf: GPUBuffer?,
    wraithIBuf: GPUBuffer?,
    wraithIdxCount: number,
    wraithUbo: GPUBuffer?,
    wraithUboStag: buffer,
    wraithLayout: GPUBindGroupLayout?,
    wraithBG: GPUBindGroup?,
    wraithImg: Image?,
    wraithSampler: GPUSampler?,
    wraithBones: { WraithBone }?,
    wraithWorld: { Mat4 },
    wraithSkin: { Mat4 },
    wraithCrawl: AnimClip?,
    wraithDragCrawl: AnimClip?,
    wraithRun: AnimClip?,
    wraithBite: AnimClip?,
    wraithLook: AnimClip?,
    crawlTime: number,
    runTime: number,
    pipeP: GPUPipeline?,
    playerVBuf: GPUBuffer?,
    playerIBuf: GPUBuffer?,
    playerIdxCount: number,
    playerUbo: GPUBuffer?,
    playerUboStag: buffer,
    playerBG: GPUBindGroup?,
    playerImg: Image?,
    playerBones: { WraithBone }?,
    playerWorld: { Mat4 },
    playerSkin: { Mat4 },
    armsVBuf: GPUBuffer?,
    armsIBuf: GPUBuffer?,
    armsIdxCount: number,
    armsUbo: GPUBuffer?,
    armsUboStag: buffer,
    armsBG: GPUBindGroup?,
    armsWorld: { Mat4 },
    armsSkin: { Mat4 },
    partnerVBuf: GPUBuffer?,
    partnerIBuf: GPUBuffer?,
    partnerIdxCount: number,
    partnerUbo: GPUBuffer?,
    partnerUboStag: buffer,
    partnerBG: GPUBindGroup?,
    partnerWorld: { Mat4 },
    partnerSkin: { Mat4 },
    devMode: boolean,
    tDev: Text,
    hideDoorT: number,
    menuHoverId: string,
    hoverX: number,
    hoverY: number,
    flashRaise: number,
    itemRaise: number,
    viewMeshes: { [string]: LocalMesh }?,
    animPhase: number,
    animHunch: number,
    animStride: number,
    animReach: number,
    animTilt: number,
    animFreq: number,
    animCrawl: number,
    imgSampler: ImageSampler?,
    stageO: buffer,       -- opaque vertex staging (world space, 64 B/vertex)
    stageE: buffer,       -- emissive vertex staging
    uboStag: buffer,      -- the per-frame camera / light uniform
    vertO: number,        -- opaque vertex count this frame
    vertE: number,        -- emissive vertex count this frame
    turnVel: number,      -- smoothed keyboard yaw rate (rad/s)
    pitchVel: number,     -- smoothed keyboard pitch rate (rad/s)
    darkPaint: Paint,

    -- HUD
    hum: Voice,
    breath: Voice,
    heartbeat: Voice,
    sprint: Voice,
    playerBreath: Voice,
    stepPatrol: Voice,
    stepFast: Voice,
    tension: Voice,
    patrolSrc: AudioSource?,
    patrolSnd: AudioSound?,
    patrolVol: number,
    patrolDelay: number,
    patrolOutT: number,
    ambientT: number,
    tBreakers: { Text },
    tEscapeLocks: { Text },
    tPrompt: { Text },
    tDynPrompt: Text,
    tDynPromptKey: string,
    tHandText: Text,
    tHandKey: string,
    tDropHint: Text,
    tKeycardText: Text,
    tKeycardKey: string,
    tGlowText: Text,
    tGlowKey: string,
    tMenu: { Text },
    tDeath: { Text },
    tWin: { Text },
    tPause: { Text },
    tFlick: Text,
    tCpNotice: Text,
    tCpDeath: { Text },
    vign: Paint,
    vign2: Paint,
    slatPaint: Paint,
    barBg: Paint,
    barFg: Paint,
    dotPaint: Paint,
    rect: Path,
    oval: Path,
    faceBody: Path,
    faceEyes: Path,
    faceMouth: Path,
    overlay: Paint,
    -- one scratch path per HUD element (a path may not be re-drawn the frame it was reset)
    poolRect: Path,
    slatPath: Path,
    dimRect: Path,
    crossRect: Path,
    barBgRect: Path,
    barFgRect: Path,
    vignRect: Path,
    vign2Rect: Path,
    blackRect: Path,

    lastPointerX: number?,
    lastPointerY: number?,

    sensMult: number,
    masterVol: number,
    brightness: number,
    invertY: boolean,
    nightmare: boolean,
    menuSub: string,
    pauseSub: string,
    dragSlider: string,
    noisePulseT: number,
    noisePulseAmt: number,
    crossNoise: number,
    crossAlert: number,
    actKind: string,
    actDur: number,
    actT: number,
    actSub: number,
    actStepDone: number,
    actFired: boolean,
    actPos: Vec3,
    actArmRaise: number,
    fuseScrewMask: number,
    ventScrewMask: number,
    atmoSubT: number,

    vmPhase: PropertyEnum?,
    vmMonster: PropertyEnum?,
    vmBreakers: Property<number>?,
    vmStamina: Property<number>?,
    vmFlash: Property<boolean>?,
    vmHidden: Property<boolean>?,
    vmMdist: Property<number>?,
    vmPx: Property<number>?,
    vmPz: Property<number>?,
    vmMx: Property<number>?,
    vmMz: Property<number>?,
    vmCursor: Property<string>?,
    vmLookDX: Property<number>?,
    vmLookDY: Property<number>?,
    vmPtrLock: Property<boolean>?,
    vmRightClick: Property<number>?,
    lastRightClick: number,
    vmNetAvail: Property<boolean>?,
    vmNetCmd: Property<string>?,
    vmNetStatus: Property<string>?,
    vmNetRoom: Property<string>?,
    vmNetOut: Property<string>?,
    vmNetIn: Property<string>?,
    vmNetSeqOut: Property<number>?,
    vmNetSeqIn: Property<number>?,
    tWarn: Text,
    tWarnKey: string,
    tLobby: { Text },
    hosp: any?,
    slowWalking: boolean?,
    cctvRenderFloor4: boolean?,
    stageCCTV: buffer,
    vertCCTV: number,
    vbufCCTV: GPUBuffer?,
    pipeCCTV: GPUPipeline?,
    cctvUboBG: GPUBindGroup?,
    cctvImgBG: GPUBindGroup?,
    cctvTargets: { any }?,
    dummyView: GPUTextureView?,
    activeMonHospKind: number?, hospStaticUbos: { any }?,
    activeMonFrozen: boolean?, activeMonBayWait: boolean?, activeMonSpeed: number?,
    docMonsters: { any }?, zombieWalk: AnimClip?, zombieRun: AnimClip?, zombieCrawl: AnimClip?,
    loadWraithSkelFn: ((data: buffer) -> (any, any, any))?,
    waypoints4: { Vec3 }?, guestCureFireSeq: number?,

    -- protocol hooks
    init: ((self: Game, context: Context) -> boolean)?,
    advance: ((self: Game, seconds: number) -> boolean)?,
    draw: ((self: Game, renderer: Renderer) -> ())?,
    resize: ((self: Game, size: Vector, scale: number) -> ())?,
    keyboardEvent: ((self: Game, event: KeyboardEvent) -> boolean)?,
    pointerDown: ((self: Game, event: PointerEvent) -> ())?,
    pointerMove: ((self: Game, event: PointerEvent) -> ())?,
    pointerExit: ((self: Game, event: PointerEvent) -> ())?,
}

-- ---------------------------------------------------------------------------
-- math helpers
-- ---------------------------------------------------------------------------

local function v3(x: number, y: number, z: number): Vec3
    return { x = x, y = y, z = z }
end

local function clampN(v: number, lo: number, hi: number): number
    return math.min(hi, math.max(lo, v))
end

local function lerp(a: number, b: number, t: number): number
    return a + (b - a) * t
end

local function smoothstep(edge0: number, edge1: number, x: number): number
    local t = clampN((x - edge0) / (edge1 - edge0), 0, 1)
    return t * t * (3 - 2 * t)
end

local function dist2(ax: number, az: number, bx: number, bz: number): number
    local dx = ax - bx
    local dz = az - bz
    return math.sqrt(dx * dx + dz * dz)
end

local function _dist3(a: Vec3, b: Vec3): number
    local dx = a.x - b.x
    local dy = a.y - b.y
    local dz = a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function _dot3(a: Vec3, b: Vec3): number
    return a.x * b.x + a.y * b.y + a.z * b.z
end

local function angleLerp(a: number, b: number, t: number): number
    local d = (b - a + 3 * math.pi) % (2 * math.pi) - math.pi
    return a + d * t
end

-- push a circle (x, z, r) out of an axis-aligned box
local function pushCircle(x: number, z: number, r: number, b: Box): (number, number)
    local hx = b.sx / 2
    local hz = b.sz / 2
    local dx = x - b.x
    local dz = z - b.z
    if math.abs(dx) < hx + r and math.abs(dz) < hz + r then
        local px = hx + r - math.abs(dx)
        local pz = hz + r + 0.001 - math.abs(dz)
        if px < pz then
            x = b.x + (dx >= 0 and (hx + r) or -(hx + r))
        else
            z = b.z + (dz >= 0 and (hz + r + 0.001) or -(hz + r + 0.001))
        end
    end
    return x, z
end

local function pointInBox(px: number, pz: number, b: Box, pad: number): boolean
    return math.abs(px - b.x) < b.sx / 2 + pad and math.abs(pz - b.z) < b.sz / 2 + pad
end

-- ---------------------------------------------------------------------------
-- sound: distance-attenuated mono loops + one-shots (faked spatial)
-- ---------------------------------------------------------------------------

local function newVoice(base: number): Voice
    return { src = nil, snd = nil, vol = 0, base = base }
end

local function volFor(d: number, radius: number): number
    return clampN(1 - d / radius, 0, 1)
end

-- Level 3 state & helpers packed into a single top-level table to stay well under Luau's 200-local limit
local L3: any = {}
L3.masterVol = 1.0
L3.pianoVoice = newVoice(0.55)

-- keep a looping voice alive at the target volume; recycles when its buffer ends
local function updateVoice(v: Voice, target: number, dt: number)
    v.vol = lerp(v.vol, target, 1 - math.exp(-10 * dt))
    local mv = L3.masterVol or 1.0
    local src = v.src
    if v.snd == nil then
        if v.vol > 0.004 and mv > 0.004 and src ~= nil then
            v.snd = Audio.play(src)
        end
    else
        if v.vol <= 0.004 or mv <= 0.004 then
            v.snd:stop(0.05)
            v.snd = nil
        else
            v.snd.volume = v.vol * v.base * mv
        end
    end
end

local function stopVoice(v: Voice)
    if v.snd ~= nil then
        v.snd:stop(0.08)
        v.snd = nil
        v.vol = 0
    end
end

local function allVoices(self: Game): { Voice }
    local list: { Voice } = { self.hum, self.breath, self.heartbeat, self.sprint, self.playerBreath, self.stepPatrol, self.stepFast, self.tension }
    if L3 ~= nil and L3.wadeVoice ~= nil then list[#list + 1] = L3.wadeVoice end
    if L3 ~= nil and L3.pianoVoice ~= nil then list[#list + 1] = L3.pianoVoice end
    return list
end

local function stopAll(self: Game)
    for _, v in allVoices(self) do
        stopVoice(v)
    end
    if self.patrolSnd ~= nil then
        self.patrolSnd:stop(0.08)
        self.patrolSnd = nil
    end
    self.patrolVol = 0
    self.patrolDelay = 0
    self.patrolOutT = 0
end

-- a one-shot sound at a world position: loud at the source, quiet with distance + vertical floor offset
local function sfxAt(self: Game, name: string, wx: number, wz: number, radius: number, base: number, wy: number?)
    local ctx = self.context
    if ctx == nil then
        return
    end
    local src = ctx:audio(name)
    if src == nil then
        return
    end
    local snd = Audio.play(src)
    if snd ~= nil then
        local dy = if wy ~= nil then math.abs(wy - self.pos.y) * 1.4 else 0
        snd.volume = volFor(dist2(self.pos.x, self.pos.z, wx, wz) + dy, radius) * base * self.masterVol
    end
end

local function isLoopDone(v: Voice): boolean
    return v.snd ~= nil and v.snd:completed()
end

local function restartVoice(v: Voice)
    local src = v.src
    local mv = L3.masterVol or 1.0
    if src ~= nil and v.vol > 0.004 and mv > 0.004 then
        v.snd = Audio.play(src)
    end
    if v.snd ~= nil then
        v.snd.volume = v.vol * v.base * mv
    end
end


-- ---------------------------------------------------------------------------
-- text helpers (VT323: an 8x16 pixel terminal face)
-- ---------------------------------------------------------------------------

local TEXT_CACHE: { [string]: Text } = {}
local TEXT_CACHE_N = 0
local TEXT_CACHE_FONT: any = nil

local function makeText(self: Game, text: string, size: number, color: Color): Text
    local f = self.font
    if f ~= TEXT_CACHE_FONT then
        TEXT_CACHE = {}
        TEXT_CACHE_N = 0
        TEXT_CACHE_FONT = f
    end
    local key = text .. "\0" .. tostring(size) .. "\0" .. tostring(color)
    local cached = TEXT_CACHE[key]
    if cached ~= nil then
        return cached
    end
    local t = Text.new()
    if f ~= nil then
        t:append(text, { font = f, size = size, paint = Paint.with({ color = color, style = 'fill' }) })
    end
    if TEXT_CACHE_N > 240 then
        TEXT_CACHE = {}
        TEXT_CACHE_N = 0
    end
    TEXT_CACHE[key] = t
    TEXT_CACHE_N += 1
    return t
end

local function drawTextCentered(t: Text, renderer: Renderer, cx: number, cy: number)
    local lo, hi = t:bounds()
    renderer:save()
    renderer:transform(Mat2D.withTranslation(Vector.xy(cx - (hi.x - lo.x) / 2, cy - (hi.y - lo.y) / 2)))
    t:draw(renderer)
    renderer:restore()
end

local function drawTextLeft(t: Text, renderer: Renderer, x: number, y: number)
    local lo, _ = t:bounds()
    renderer:save()
    renderer:transform(Mat2D.withTranslation(Vector.xy(x - lo.x, y - lo.y)))
    t:draw(renderer)
    renderer:restore()
end

local function drawTextRight(t: Text, renderer: Renderer, rx: number, y: number)
    local lo, hi = t:bounds()
    renderer:save()
    renderer:transform(Mat2D.withTranslation(Vector.xy(rx - hi.x, y - lo.y)))
    t:draw(renderer)
    renderer:restore()
end

-- ---------------------------------------------------------------------------
-- the level: a 15 x 10 grid of 3 m cells (45 x 30 m), built from rooms.
-- Room cells are open floor; everything else is wall. Narrow doorways carve
-- the walls between rooms so the maze is connected but not one open slab.
-- ---------------------------------------------------------------------------

local CoopMod: any = require("coop_mod")
local COOP: any = CoopMod
local HospMod: any = COOP.Hosp

local MAPH = 10
local CELL = 3
local WALLH = 3.0
local FLOOR_H = 3.6

local function floorForY(y: number): number
    return if y >= 3.25 then 2 else 1
end

function COOP.inStairZone(self: Game, x: number, z: number): boolean
    local c = self.cfg
    return x >= c.stairZoneXMin and z >= c.stairZoneZMin and z <= c.stairZoneZMax
end

local function groundY(self: Game, x: number, z: number, curY: number): number
    local c = self.cfg
    if COOP.inStairZone(self, x, z) then
        local t = if c.stairDir < 0 then clampN((c.stairZLo - z) / 4.8, 0, 1) else clampN((z - c.stairZLo) / 4.8, 0, 1)
        return t * FLOOR_H
    end
    return if curY >= 1.8 then FLOOR_H else 0
end

local function boxActiveForY(b: Box, y: number): boolean
    if b.floor == 0 then
        return true
    elseif b.floor == 1 then
        return y < 3.3
    else
        return y >= 2.2
    end
end

local PLAYER_R = 0.42
local CAM_R = 0.36
local MON_R = 0.45

local function boxSolidForY(self: Game, b: Box, y: number, isLos: boolean): boolean
    if not b.collide or not boxActiveForY(b, y) then
        return false
    end
    if b.tag == "door" and self.doorOpen then
        return false
    end
    if b.tag == "wsDoor" and self.puz.workshopUnlocked then
        return false
    end
    if b.tag == "escapeDoor" and self.puz.escapeOpen then
        return false
    end
    if b.tag == "l3VentDoor" and self.puz.l3VentOpen then
        return false
    end
    if b.tag == "l3CageDoor" and self.puz.l3CageOpen then
        return false
    end
    if b.tag == "l3UtilityDoor" and self.puz.l3UtilityOpen then
        return false
    end
    if b.tag == "l3HatchDoor" and self.puz.l3HatchOpen then
        return false
    end
    if b.tag == "l3ExitDoor" and self.puz.l3ExitOpen then
        return false
    end
    if HospMod.doorOpen(self, b) then
        return false
    end
    if isLos and (b.tag == "low" or b.tag == "rail" or b.tag == "hospGlassCol" or b.tag == "hospPaneInvis") then
        return false
    end
    return true
end

-- push the player/monster/camera out of every solid wall & prop on their floor (2 passes for crisp corners)
local function collide(self: Game, x: number, z: number, r: number, yOpt: number?): (number, number)
    local y = yOpt or 0
    local minX = math.floor((x - r - 2) / 4)
    local maxX = math.floor((x + r + 2) / 4)
    local minZ = math.floor((z - r - 2) / 4)
    local maxZ = math.floor((z + r + 2) / 4)
    for _pass = 1, 2 do
        for gx = minX, maxX do
            for gz = minZ, maxZ do
                local list = self.grid[gx * 1000 + gz]
                if list ~= nil then
                    for _, i in list do
                        local b = self.boxes[i]
                        if b ~= nil and boxSolidForY(self, b, y, false) then
                            x, z = pushCircle(x, z, r, b)
                        end
                    end
                end
            end
        end
    end
    x = clampN(x, 0.5, self.cfg.maxX)
    z = clampN(z, 0.5, self.cfg.maxZ)
    return x, z
end

local function cellCenter(c: number, r: number): (number, number)
    return CoopMod.cellCenter(c, r)
end
local function isOpenCell(self: Game, c: number, r: number): boolean
    return CoopMod.isOpenCell1(self, c, r)
end
local function isOpenCell2(self: Game, c: number, r: number): boolean
    return CoopMod.isOpenCell2(self, c, r)
end

L3.wadeVoice = newVoice(0.88)
L3.wadeVolTarget = 0.0
L3.dryStepT = 0.35
L3.playerWalk = nil :: AnimClip?
L3.playerDying = nil :: AnimClip?
L3.playerWalkT = 0.0
L3.playerRootY = 0.0
L3.hideBenchT = 1.0
L3.hideFromX = 0.0
L3.hideFromY = 0.0
L3.hideFromZ = 0.0
L3.leaveBenchT = 1.0
L3.leaveFromX = 0.0
L3.leaveFromY = 0.0
L3.leaveFromZ = 0.0
L3.p2CrouchT = 0.0
L3.activeMonId = 1

function L3.isOpenCell(self: Game, c: number, r: number): boolean
    return CoopMod.isOpenL3(self, c, r)
end

function L3.isDoorTag(tag: string): boolean
    return tag == "l3VentDoor" or tag == "l3CageDoor" or tag == "l3UtilityDoor"
        or tag == "l3HatchDoor" or tag == "l3ExitDoor"
end

function COOP.isL3Z(self: Game, z: number): boolean
    return z >= self.cfg.f2SplitZ
end

function L3.showFloor(self: Game, fl: number, bz: number): boolean
    if self.cctvRenderFloor4 then
        return fl == 4 or ((fl == 3 or fl == 2) and bz >= (self.cfg.l3ExitPos and self.cfg.l3ExitPos.z - 12 or 90))
    end
    local splitZ = self.cfg.f2SplitZ
    local stairX = self.cfg.stairZoneXMin - 4.3
    local hospNear = self.cfg.l3ExitPos ~= nil and self.pos.z >= (self.cfg.l3ExitPos.z - 16.0)
    if self.phase == PHASE.menu then
        return fl == 0 or fl == 1
    end
    if hospNear and floorForY(self.pos.y) == 2 then
        return fl == 4 or ((fl == 3 or fl == 2) and bz >= self.cfg.l3ExitPos.z - 22.0)
    end
    if self.pos.x >= stairX and self.pos.z < splitZ then
        return fl <= 2 or (fl == 3 and bz < splitZ + 15.0)
    end
    local pFloor = floorForY(self.pos.y)
    if pFloor == 1 then
        return fl == 0 or fl == 1
    end
    if self.pos.z < splitZ then
        return fl == 0 or fl == 2 or (fl == 3 and bz < splitZ + 19.0)
    end
    return fl == 0 or fl == 3 or (fl == 2 and bz >= splitZ - 12.0) or (hospNear and fl == 4)
end

function L3.isOnDrySpot(self: Game, px: number, pz: number): boolean
    for _, ds in self.drySpots do
        if math.abs(px - ds.x) <= ds.hx and math.abs(pz - ds.z) <= ds.hz then
            return true
        end
    end
    return false
end

function L3.makeMonster(id: number, pale: number, x: number, y: number, z: number, tx: number, tz: number): Monster
    local world: { Mat4 } = {}
    local skin: { Mat4 } = {}
    for i = 1, 69 do
        world[i] = Mat4.identity()
        skin[i] = Mat4.identity()
    end
    return {
        id = id, pale = pale,
        pos = v3(x, y, z), state = MSTATE.patrol, target = v3(tx, y, tz),
        headYaw = 0, stateT = 0, listenT = 0, listenMax = 3.2,
        swirlT = 0, angle = 0, stuckT = 0,
        progPos = v3(x, y, z), noProgT = 0, stepPhase = 0,
        lightExposure = 0, lightPos = v3(x, y, z),
        animPhase = 0, animHunch = 0.52, animStride = 0.58, animReach = 1.48,
        animTilt = 0.16, animFreq = 5.4, animCrawl = 1.0,
        crawlTime = 0, runTime = 0,
        watchSlot = 0, watchHostile = false, peekCd = 14 + math.random() * 10,
        patrolVol = 0, patrolDelay = 0, patrolOutT = 0, patrolSnd = nil,
        lastSectors = {},
        ubo = nil, uboStag = buffer.create(32 + 69 * 64), bg = nil,
        world = world, skin = skin,
    }
end

function L3.syncActiveMonster(self: Game, m: Monster)
    self.mpos = m.pos
    self.mstate = m.state
    self.mtarget = m.target
    self.mheadYaw = m.headYaw
    self.mstateT = m.stateT
    self.mlistenT = m.listenT
    self.mSwirlT = m.swirlT
    self.mangle = m.angle
    self.mStuckT = m.stuckT
    self.mProgPos = m.progPos
    self.mNoProgT = m.noProgT
    self.mStepPhase = m.stepPhase
    self.lightExposure = m.lightExposure
    self.lightPos = m.lightPos
    self.animPhase = m.animPhase
    self.animHunch = m.animHunch
    self.animStride = m.animStride
    self.animReach = m.animReach
    self.animTilt = m.animTilt
    self.animFreq = m.animFreq
    self.animCrawl = m.animCrawl
    self.crawlTime = m.crawlTime
    self.runTime = m.runTime
    L3.activeMonId = m.id
end

function L3.saveActiveMonster(self: Game, m: Monster)
    m.pos = self.mpos
    m.state = self.mstate
    m.target = self.mtarget
    m.headYaw = self.mheadYaw
    m.stateT = self.mstateT
    m.listenT = self.mlistenT
    m.swirlT = self.mSwirlT
    m.angle = self.mangle
    m.stuckT = self.mStuckT
    m.progPos = self.mProgPos
    m.noProgT = self.mNoProgT
    m.stepPhase = self.mStepPhase
    m.lightExposure = self.lightExposure
    m.lightPos = self.lightPos
    m.animPhase = self.animPhase
    m.animHunch = self.animHunch
    m.animStride = self.animStride
    m.animReach = self.animReach
    m.animTilt = self.animTilt
    m.animFreq = self.animFreq
    m.animCrawl = self.animCrawl
    m.crawlTime = self.crawlTime
    m.runTime = self.runTime
end

local function addBox(self: Game, x: number, y: number, z: number,
    sx: number, sy: number, sz: number, mat: number, flag: number, collide: boolean, tag: string,
    floorOpt: number?, colorOpt: Vec3?): number
    local fl = if floorOpt ~= nil then floorOpt else (if y >= 2.2 then 2 else 1)
    local b: Box = {
        x = x, y = y, z = z, sx = sx, sy = sy, sz = sz, mat = mat, flag = flag,
        collide = collide, tag = tag, floor = fl, color = colorOpt,
    }
    local idx = #self.boxes + 1
    self.boxes[idx] = b
    return idx
end


-- Industrial brushed-steel utility locker: sides, back, roof, and louvered door panels
-- dir: 0 wall +x (face -x)  1 wall -x (face +x)  2 wall +z (face -z)  3 wall -z (face +z)
local function addLocker(self: Game, px: number, pz: number, dir: number, fyOpt: number?, flOpt: number?)
    local fy = fyOpt or 0
    local fl = flOpt or (if fy >= 1.8 then 2 else 1)
    local ox, oz, tx, tz = 0, 0, 0, 0
    if dir == 0 then
        ox, oz, tx, tz = 1, 0, 0, 1
    elseif dir == 1 then
        ox, oz, tx, tz = -1, 0, 0, 1
    elseif dir == 2 then
        ox, oz, tx, tz = 0, 1, 1, 0
    else
        ox, oz, tx, tz = 0, -1, 1, 0
    end
    local horiz = dir >= 2 -- back/front span along X, depth along Z
    local sideSx = if horiz then 0.08 else 0.94
    local sideSz = if horiz then 0.94 else 0.08
    local backSx = if horiz then 1.16 else 0.08
    local backSz = if horiz then 0.08 else 1.16
    local roofSx = if horiz then 1.16 else 0.90
    local roofSz = if horiz then 0.90 else 1.16

    -- Back wall + left/right walls + roof
    addBox(self, px + ox * 0.44, fy + 1.10, pz + oz * 0.44, backSx, 2.10, backSz, MAT.closet, 0, true, "", fl)
    for _, s in { -1, 1 } do
        addBox(self, px + tx * s * 0.54, fy + 1.10, pz + tz * s * 0.54, sideSx, 2.10, sideSz, MAT.closet, 0, true, "", fl)
    end
    addBox(self, px, fy + 2.11, pz, roofSx, 0.08, roofSz, MAT.closet, 0, false, "", fl)

    -- Single hinged 3D steel door with eye-level open horizontal louver slats (swings outward when open, shuts on enter)
    local hingeX = px - ox * 0.41 - tx * 0.50
    local hingeZ = pz - oz * 0.41 - tz * 0.50
    local doorParts: { ClosetPart } = {}
    local function addDoorPiece(u: number, v: number, yOff: number, pw: number, ph: number, pthick: number, mat: number)
        self.rotBoxes[#self.rotBoxes + 1] = {
            x = hingeX, y = fy + yOff, z = hingeZ,
            sx = pw, sy = ph, sz = pthick,
            rx = 0, ry = 0, rz = 0, mat = mat, flag = 0, floor = fl,
        }
        doorParts[#doorParts + 1] = { rbIdx = #self.rotBoxes, u = u, v = v, yOff = yOff }
    end
    addDoorPiece(0.50, 0.0, 0.69, 0.98, 1.26, 0.05, MAT.closet) -- lower door leaf (0.06 .. 1.32)
    addDoorPiece(0.50, 0.0, 1.92, 0.98, 0.36, 0.05, MAT.closet) -- upper door header (1.74 .. 2.10)
    addDoorPiece(0.075, 0.0, 1.53, 0.13, 0.42, 0.05, MAT.closet) -- left vent stile
    addDoorPiece(0.925, 0.0, 1.53, 0.13, 0.42, 0.05, MAT.closet) -- right vent stile
    addDoorPiece(0.90, 0.032, 1.10, 0.04, 0.18, 0.035, MAT.frame) -- exterior latch handle
    for _, slatY in { 1.41, 1.52, 1.63 } do
        addDoorPiece(0.50, 0.0, slatY, 0.72, 0.022, 0.05, MAT.closet) -- physical horizontal 3D slats
    end

    local faceYaw = 0
    if dir == 0 then
        faceYaw = -math.pi / 2
    elseif dir == 1 then
        faceYaw = math.pi / 2
    elseif dir == 2 then
        faceYaw = math.pi
    end
    local front = v3(px - ox * 0.95, fy, pz - oz * 0.95)
    local cl: Closet = {
        pos = v3(px, fy, pz),
        faceYaw = faceYaw,
        prompt = front,
        kind = "locker",
        sx = if horiz then 1.16 else 0.90,
        sz = if horiz then 0.90 else 1.16,
        exitPos = front,
        floor = fl,
        occupiedBy = 0,
        hingeX = hingeX,
        hingeZ = hingeZ,
        ox = ox,
        oz = oz,
        tx = tx,
        tz = tz,
        doorAnim = 0,
        doorParts = doorParts,
    }
    -- Initialize door to open outward pose (doorAnim = 0)
    local openTh = 1.32
    local cth, sth = math.cos(openTh), math.sin(openTh)
    local ax = cth * tx - sth * ox
    local az = cth * tz - sth * oz
    local nx = -sth * tx - cth * ox
    local nz = -sth * tz - cth * oz
    local openRy = math.atan2(-az, ax)
    for _, dp in doorParts do
        local rb = self.rotBoxes[dp.rbIdx]
        if rb ~= nil then
            rb.x = hingeX + ax * dp.u + nx * dp.v
            rb.z = hingeZ + az * dp.u + nz * dp.v
            rb.ry = openRy
        end
    end
    self.closets[#self.closets + 1] = cl
end

-- Tall crawl-under workbench/table/bed: open floor space beneath a wood top
local function addBench(self: Game, cx: number, cz: number, horiz: boolean, fyOpt: number?, flOpt: number?, isBed: boolean?)
    local fy = fyOpt or 0
    local fl = flOpt or (if fy >= 1.8 then 2 else 1)
    local sx = if horiz then 2.10 else 0.96
    local sz = if horiz then 0.96 else 2.10
    if isBed then
        sx = if horiz then 2.20 else 1.35
        sz = if horiz then 1.35 else 2.20
    end
    -- Tabletop/bed frame at waist height; tag="low" blocks walking/pathing but keeps room/floor LOS open
    addBox(self, cx, fy + 1.01, cz, sx, 0.10, sz, MAT.door, 0, true, "low", fl)
    if isBed then
        addBox(self, cx, fy + 1.16, cz, sx - 0.10, 0.18, sz - 0.08, MAT.closet, 0, false, "", fl)
        local hbX = if horiz then cx + sx * 0.5 - 0.06 else cx
        local hbZ = if horiz then cz else cz + sz * 0.5 - 0.06
        addBox(self, hbX, fy + 1.48, hbZ, if horiz then 0.10 else sz, 0.72, if horiz then sx * 0 + sz else 0.10, MAT.door, 0, false, "", fl)
    end
    local lx = sx * 0.5 - 0.07
    local lz = sz * 0.5 - 0.07
    for _, sxSign in { -1, 1 } do
        for _, szSign in { -1, 1 } do
            addBox(self, cx + sxSign * lx, fy + 0.52, cz + szSign * lz, 0.09, 0.92, 0.09, MAT.frame, 0, false, "", fl)
        end
    end
    self.closets[#self.closets + 1] = {
        pos = v3(cx, fy, cz),
        faceYaw = if horiz then 0 else math.pi / 2,
        prompt = v3(cx, fy + 0.5, cz),
        kind = "bench",
        sx = sx,
        sz = sz,
        exitPos = v3(cx, fy, cz + (if horiz then sz * 0.5 + 0.52 else 0)),
        floor = fl,
        occupiedBy = 0,
    }
end

-- Tall industrial storage shelf rack (blocks movement and Wraith line-of-sight)
local function addShelf(self: Game, cx: number, cz: number, horiz: boolean, fyOpt: number?, flOpt: number?)
    local fy = fyOpt or 0
    local fl = flOpt or (if fy >= 1.8 then 2 else 1)
    local sx = if horiz then 2.10 else 0.72
    local sz = if horiz then 0.72 else 2.10
    local lx = sx * 0.5 - 0.05
    local lz = sz * 0.5 - 0.05
    for _, sxSign in { -1, 1 } do
        for _, szSign in { -1, 1 } do
            addBox(self, cx + sxSign * lx, fy + 1.12, cz + szSign * lz, 0.08, 2.20, 0.08, MAT.frame, 0, false, "", fl)
        end
    end
    -- Central backing panel breaks Wraith LOS; middle shelf plank enforces full-footprint physical/camera collision
    local pSx = if horiz then sx - 0.12 else 0.06
    local pSz = if horiz then 0.06 else sz - 0.12
    addBox(self, cx, fy + 1.12, cz, pSx, 2.08, pSz, MAT.frame, 0, true, "", fl)
    for _, sy in { 0.42, 1.12, 1.82 } do
        local isMid = math.abs(sy - 1.12) < 0.05
        addBox(self, cx, fy + sy, cz, sx, 0.06, sz, MAT.door, 0, isMid, if isMid then "low" else "", fl)
    end
    -- Small crates sitting on shelves
    addBox(self, cx - (if horiz then 0.45 else 0), fy + 1.32, cz - (if horiz then 0 else 0.45), 0.48, 0.34, 0.42, MAT.closet, 0, false, "", fl)
    addBox(self, cx + (if horiz then 0.42 else 0), fy + 0.64, cz + (if horiz then 0 else 0.42), 0.52, 0.38, 0.44, MAT.closet, 0, false, "", fl)
end

-- Abandoned waist-high office desk / console
local function addDesk(self: Game, cx: number, cz: number, horiz: boolean, fyOpt: number?, flOpt: number?)
    local fy = fyOpt or 0
    local fl = flOpt or (if fy >= 1.8 then 2 else 1)
    local sx = if horiz then 1.70 else 0.84
    local sz = if horiz then 0.84 else 1.70
    addBox(self, cx, fy + 0.78, cz, sx, 0.08, sz, MAT.door, 0, true, "low", fl)
    -- Drawer pedestal on one side + leg frame on the other
    local off = (if horiz then sx else sz) * 0.5 - 0.28
    local dSx = if horiz then 0.50 else sz - 0.08
    local dSz = if horiz then sz - 0.08 else 0.50
    addBox(self, cx + (if horiz then off else 0), fy + 0.41, cz + (if horiz then 0 else off), dSx, 0.68, dSz, MAT.closet, 0, false, "", fl)
    local legOff = (if horiz then sx else sz) * 0.5 - 0.06
    local lSide = (if horiz then sz else sx) * 0.5 - 0.06
    for _, s in { -1, 1 } do
        local lx = if horiz then cx - legOff else cx + s * lSide
        local lz = if horiz then cz + s * lSide else cz - legOff
        addBox(self, lx, fy + 0.41, lz, 0.07, 0.68, 0.07, MAT.frame, 0, false, "", fl)
    end
end

local function addItem(self: Game, id: number, name: string, pos: Vec3, sx: number, sy: number, sz: number, fl: number)
    local bIdx = addBox(self, pos.x, pos.y, pos.z, sx, sy, sz, MAT.item, id, false, "item", fl)
    self.items[id] = {
        id = id,
        name = name,
        pos = v3(pos.x, pos.y, pos.z),
        initPos = v3(pos.x, pos.y, pos.z),
        boxIdx = bIdx,
        sx = sx, sy = sy, sz = sz,
        heldBy = 0,
    }
end

local function addIntDoor(self: Game, cx: number, cz: number, horiz: boolean)
    local fy = FLOOR_H
    local sx = if horiz then 2.86 else 0.16
    local sz = if horiz then 0.16 else 2.86
    local idx = addBox(self, cx, fy + 1.3, cz, sx, 2.6, sz, MAT.door, 0, true, "intDoor", 2)
    -- Jamb frame accents
    if horiz then
        addBox(self, cx - 1.45, fy + 1.3, cz, 0.14, 2.6, 0.28, MAT.frame, 0, false, "", 2)
        addBox(self, cx + 1.45, fy + 1.3, cz, 0.14, 2.6, 0.28, MAT.frame, 0, false, "", 2)
    else
        addBox(self, cx, fy + 1.3, cz - 1.45, 0.28, 2.6, 0.14, MAT.frame, 0, false, "", 2)
        addBox(self, cx, fy + 1.3, cz + 1.45, 0.28, 2.6, 0.14, MAT.frame, 0, false, "", 2)
    end
    self.intDoors[#self.intDoors + 1] = {
        pos = v3(cx, fy, cz),
        open = false,
        boxIdx = idx,
        horiz = horiz,
        bashT = 0,
    }
end

-- Level 3 world builder: flooded floor, surreal ceiling/wall props, tipped obstacles, 4 locks, 8 keycards, glowsticks
function L3.addRotBox(self: Game, x: number, y: number, z: number, sx: number, sy: number, sz: number,
    rx: number, ry: number, rz: number, mat: number, flag: number)
    self.rotBoxes[#self.rotBoxes + 1] = {
        x = x, y = y, z = z, sx = sx, sy = sy, sz = sz,
        rx = rx, ry = ry, rz = rz, mat = mat, flag = flag, floor = 3,
    }
end

function L3.addChairWall(self: Game, wx: number, wy: number, wz: number, faceDir: number, roll: number)
    -- Chair bolted horizontally out of the wall (backrest flush on wall, seat & legs jutting out)
    local cx, sx = math.cos(faceDir), math.sin(faceDir)
    local rx = if math.abs(cx) > 0.5 then 0 else math.pi * 0.5 * (if sx > 0 then -1 else 1)
    local rz = if math.abs(cx) > 0.5 then math.pi * 0.5 * (if cx > 0 then 1 else -1) else 0
    local bx, bz = wx + cx * 0.22, wz + sx * 0.22
    L3.addRotBox(self, bx + cx * 0.08, wy, bz + sx * 0.08, 0.50, 0.08, 0.48, rx, roll, rz, MAT.door, 0)
    L3.addRotBox(self, bx + cx * 0.02, wy + 0.36, bz + sx * 0.02, 0.50, 0.52, 0.07, rx, roll, rz, MAT.door, 0)
    L3.addRotBox(self, bx + cx * 0.34, wy - 0.16, bz + sx * 0.34, 0.06, 0.34, 0.06, rx, roll, rz, MAT.frame, 0)
    L3.addRotBox(self, bx + cx * 0.34, wy + 0.16, bz + sx * 0.34, 0.06, 0.34, 0.06, rx, roll, rz, MAT.frame, 0)
end

function L3.addCeilingDoor(self: Game, cx: number, cz: number, yaw: number)
    local cy = FLOOR_H + WALLH - 0.05
    L3.addRotBox(self, cx, cy, cz, 1.45, 0.10, 2.35, 0, yaw, 0, MAT.door, 0)
    L3.addRotBox(self, cx, cy - 0.05, cz, 1.56, 0.06, 0.14, 0, yaw, 0, MAT.frame, 0)
    L3.addRotBox(self, cx + math.cos(yaw) * 0.52, cy - 0.08, cz - math.sin(yaw) * 0.52, 0.10, 0.08, 0.10, 0, yaw, 0, MAT.item, 5)
end

function L3.addTippedDesk(self: Game, cx: number, cz: number, ry: number, tiltX: number, tiltZ: number)
    local fy = FLOOR_H
    L3.addRotBox(self, cx, fy + 0.44, cz, 1.48, 0.09, 0.78, tiltX, ry, tiltZ, MAT.door, 0)
    L3.addRotBox(self, cx - 0.45, fy + 0.28, cz + 0.15, 0.44, 0.42, 0.62, tiltX, ry, tiltZ + 0.12, MAT.closet, 0)
    -- Solid floor collider so player/monsters cannot walk straight through overturned desks
    addBox(self, cx, fy + 0.46, cz, 1.24, 0.88, 0.92, MAT.frame, 0, true, "rail", 3)
end

function L3.addTippedShelf(self: Game, cx: number, cz: number, ry: number, tiltX: number, tiltZ: number)
    local fy = FLOOR_H
    L3.addRotBox(self, cx, fy + 0.42, cz, 2.05, 0.68, 0.78, tiltX, ry, tiltZ, MAT.closet, 0)
    L3.addRotBox(self, cx, fy + 0.46, cz, 2.12, 0.08, 0.82, tiltX, ry, tiltZ, MAT.frame, 0)
    addBox(self, cx, fy + 0.48, cz, 1.58, 0.88, 1.24, MAT.frame, 0, true, "rail", 3)
end

function L3.addDryPallet(self: Game, cx: number, cz: number)
    local fy = FLOOR_H
    addBox(self, cx, fy + 0.055, cz, 2.20, 0.04, 1.80, MAT.frame, 0, false, "", 3)
    for _, dz in { -0.62, -0.21, 0.21, 0.62 } do
        addBox(self, cx, fy + 0.085, cz + dz, 2.16, 0.03, 0.26, MAT.door, 0, false, "", 3)
    end
    self.drySpots[#self.drySpots + 1] = { x = cx, z = cz, hx = 1.12, hz = 0.92 }
end

function L3.addKeycard(self: Game, id: number, cx: number, cy: number, cz: number, gateTag: string)
    local bIdx = addBox(self, cx, cy, cz, 0.22, 0.05, 0.14, MAT.item, 9, false, "keycard", 3)
    self.keycards[id] = { id = id, pos = v3(cx, cy, cz), taken = false, boxIdx = bIdx, gateTag = gateTag }
end

function L3.addGlowPickup(self: Game, cx: number, cy: number, cz: number, count: number, gateTag: string)
    local sx = if count > 1 then 0.26 else 0.16
    local sz = if count > 1 then 0.18 else 0.12
    local bIdx = addBox(self, cx, cy, cz, sx, 0.07, sz, MAT.item, 10, false, "glowPickup", 3)
    self.glowPickups[#self.glowPickups + 1] = {
        pos = v3(cx, cy, cz), count = count, taken = false, boxIdx = bIdx, gateTag = gateTag,
    }
end

function L3.addSecLight(self: Game, x: number, y: number, z: number, seed: number)
    if #self.secLights < 4 then
        self.secLights[#self.secLights + 1] = { pos = v3(x, y, z), seed = seed }
    end
    addBox(self, x, y, z, 0.22, 0.12, 0.22, MAT.frame, 0, false, "", 3)
    addBox(self, x, y - 0.05, z, 0.14, 0.08, 0.14, MAT.led, 0, false, "secBulb", 3)
end

-- Shared Level 3 Lock Doors, Exit Door & Keycard LEDs
local function addL3Doors(self: Game, fy: number, nCards: number)
    local cfg = self.cfg
    local u, c, v, h, ex = cfg.l3UtilityPos, cfg.l3CagePos, cfg.l3VentPos, cfg.l3HatchPos, cfg.l3ExitPos
    -- 1) Utility Closet (Utility Key #7)
    addBox(self, u.x, u.y, u.z, 0.18, 2.6, 3.0, MAT.door, 0, true, "l3UtilityDoor", 3)
    addBox(self, u.x, u.y, u.z - 1.45, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    addBox(self, u.x, u.y, u.z + 1.45, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    -- 2) Chained Wire Cage (Bolt Cutters #2)
    addBox(self, c.x, c.y, c.z, 3.0, 2.6, 0.18, MAT.closet, 0, true, "l3CageDoor", 3)
    addBox(self, c.x - 1.45, c.y, c.z, 0.20, 2.6, 0.34, MAT.frame, 0, false, "", 3)
    addBox(self, c.x + 1.45, c.y, c.z, 0.20, 2.6, 0.34, MAT.frame, 0, false, "", 3)
    -- 3) Screwed Service Vent (Screwdriver #1)
    addBox(self, v.x, v.y, v.z, 0.18, 2.6, 3.0, MAT.closet, 0, true, "l3VentDoor", 3)
    addBox(self, v.x, v.y, v.z - 1.45, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    addBox(self, v.x, v.y, v.z + 1.45, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    -- 4) Bolted Valve Hatch (Pipe Wrench #8)
    addBox(self, h.x, h.y, h.z, 0.18, 2.6, 3.0, MAT.closet, 0, true, "l3HatchDoor", 3)
    addBox(self, h.x, h.y, h.z - 1.45, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    addBox(self, h.x, h.y, h.z + 1.45, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    -- 5) Final Keycard Security Exit Door
    addBox(self, ex.x, ex.y, ex.z, 3.0, 2.6, 0.18, MAT.closet, 0, true, "l3ExitDoor", 3)
    addBox(self, ex.x - 1.45, ex.y, ex.z, 0.24, 2.6, 0.42, MAT.frame, 0, false, "", 3)
    addBox(self, ex.x + 1.45, ex.y, ex.z, 0.24, 2.6, 0.42, MAT.frame, 0, false, "", 3)
    addBox(self, ex.x, fy + 2.85, ex.z - 0.05, 2.6, 0.36, 0.30, MAT.sign, 2, false, "l3ExitSign", 3)
    local span = 2.16 / math.max(1, nCards - 1)
    for k = 1, nCards do
        local lx = (ex.x - 1.08) + (k - 1) * span
        addBox(self, lx, fy + 2.50, ex.z - 0.12, 0.08, 0.08, 0.08, MAT.led + ((k - 1) % 4), 0, false, "l3ExitLed" .. tostring(k), 3)
    end
end

function L3.build(self: Game)
    if self.cfg.coop then
        COOP.buildL3(self)
        return
    end
    local fy = FLOOR_H
    local ceilY = FLOOR_H + WALLH + 0.04
    for r = 9, 35 do
        for c = 0, 18 do
            local x, z = cellCenter(c, r)
            if L3.isOpenCell(self, c, r) then
                if not (c == 12 and (r == 9 or r == 35)) then
                    addBox(self, x, fy - 0.04, z, CELL, 0.16, CELL, MAT.floor, 2, false, "", 3)
                    addBox(self, x, ceilY, z, CELL, 0.08, CELL, MAT.ceiling, 0, false, "", 3)
                end
            else
                -- Skip row-9 seam cells already built by Floor 2 loop
                local f2Done = (r == 9) and ((c >= 6 and c <= 8) or (c >= 10 and c <= 13))
                if not f2Done then
                    local adj = false
                    for dr = -1, 1 do
                        for dc = -1, 1 do
                            if L3.isOpenCell(self, c + dc, r + dr) then
                                adj = true
                                break
                            end
                        end
                        if adj then break end
                    end
                    if adj then
                        addBox(self, x, fy + WALLH / 2, z, CELL, WALLH + 0.12, CELL, MAT.wall, 0, true, "", 3)
                    end
                end
            end
        end
    end

    addL3Doors(self, fy, 8)

    -- Floor 2 Boiler shelf for Utility Key (#7) & Room 1 West Archive desk for Glowstick 5-Pack
    addShelf(self, 22.8, 26.25, true, fy, 2)
    addDesk(self, 20.5, 32.0, true, fy, 3)

    -- Chaotic tipped/overturned junk clusters pushed toward hallway/room centers (forces weaving!)
    L3.addTippedDesk(self, 37.3, 35.8, 0.42, 0.08, -0.35)
    L3.addTippedShelf(self, 35.8, 43.2, 0.65, 0.20, 0.14)
    L3.addTippedDesk(self, 38.0, 52.8, -0.55, 0.22, 0.18)
    L3.addTippedShelf(self, 37.1, 63.5, 0.30, -0.18, 0.26)
    L3.addTippedDesk(self, 35.6, 77.2, 1.05, 0.15, -0.30)
    L3.addTippedShelf(self, 37.9, 86.2, -0.45, 0.24, -0.16)
    L3.addTippedDesk(self, 37.2, 97.4, 0.62, -0.12, 0.32)

    -- Side room chaotic rings/piles
    L3.addTippedShelf(self, 22.6, 39.0, 0.22, 0.15, -0.22) -- W Archive center
    L3.addTippedDesk(self, 21.8, 42.4, -0.80, 0.18, 0.18)
    L3.addTippedShelf(self, 49.0, 39.2, 1.20, -0.16, 0.22) -- E Generator center
    L3.addTippedDesk(self, 51.8, 35.2, 0.15, 0.0, 0.0)     -- E Generator console for Keycard #3
    L3.addTippedShelf(self, 19.8, 61.5, 0.72, 0.22, 0.15)  -- Cafeteria center junk
    L3.addTippedDesk(self, 22.5, 67.5, -0.38, -0.25, 0.12)
    L3.addTippedDesk(self, 13.5, 56.8, 0.32, 0.05, -0.10)  -- Cafeteria NW table (Keycard #5)
    L3.addTippedShelf(self, 49.4, 77.0, 0.95, 0.20, -0.18) -- E Pump center junk
    L3.addTippedDesk(self, 52.0, 82.5, -0.18, 0.06, 0.04)  -- E Pump Keycard #7 spot
    L3.addTippedShelf(self, 25.0, 96.5, -0.52, -0.18, 0.25)-- S Vault center junk
    L3.addTippedDesk(self, 10.6, 97.5, 0.20, 0.04, -0.05)  -- Hatch Vault Keycard #8 spot
    L3.addTippedDesk(self, 11.4, 32.5, -0.24, 0.06, 0.04)  -- Utility Closet table (Keycard #2 + Glowstick)

    -- Surreal madness props: Doors bolted upside-down on ceilings & Chairs jutting off walls!
    L3.addCeilingDoor(self, 37.5, 41.5, 0.32)
    L3.addCeilingDoor(self, 23.0, 62.0, 1.15)
    L3.addCeilingDoor(self, 37.5, 76.0, -0.45)
    L3.addCeilingDoor(self, 25.5, 93.0, 0.85)
    L3.addChairWall(self, 38.88, fy + 2.15, 34.0, math.pi, 0.25)
    L3.addChairWall(self, 36.12, fy + 2.05, 59.0, 0, -0.30)
    L3.addChairWall(self, 38.88, fy + 2.25, 83.0, math.pi, 0.18)
    L3.addChairWall(self, 29.88, fy + 2.05, 65.0, math.pi, -0.20)
    L3.addChairWall(self, 42.12, fy + 2.15, 41.0, 0, 0.28)
    L3.addChairWall(self, 18.12, fy + 2.10, 92.0, 0, -0.22)

    -- Flickering Wall Security Lights (up to 4 hardware shader point lights)
    L3.addSecLight(self, 36.20, fy + 2.45, 33.2, 1.1)
    L3.addSecLight(self, 53.75, fy + 2.45, 39.5, 2.7)
    L3.addSecLight(self, 12.25, fy + 2.45, 66.0, 4.3)
    L3.addSecLight(self, 38.75, fy + 2.45, 96.5, 5.9)

    -- Dry Stealth Safe Spots (wooden pallets raised cleanly above the flooded water)
    L3.addDryPallet(self, 37.5, 32.0)
    L3.addDryPallet(self, 34.5, 44.5)
    L3.addDryPallet(self, 37.5, 58.2)
    L3.addDryPallet(self, 34.5, 76.2)
    L3.addDryPallet(self, 37.5, 90.0)
    L3.addDryPallet(self, 37.5, 102.0)
    L3.addDryPallet(self, 20.5, 34.5)
    L3.addDryPallet(self, 46.5, 40.5)
    L3.addDryPallet(self, 18.5, 68.5)
    L3.addDryPallet(self, 46.5, 74.5)
    L3.addDryPallet(self, 24.5, 92.0)

    -- Level 3 Hiding Lockers & Crawl-under Benches
    addLocker(self, 29.4, 42.0, 0, fy, 3)   -- Room 1 east wall
    addLocker(self, 53.4, 43.5, 0, fy, 3)   -- Room 2 east wall
    addLocker(self, 12.6, 61.5, 1, fy, 3)   -- Room 3 west wall
    addLocker(self, 53.4, 88.5, 0, fy, 3)   -- Room 4 east wall
    addLocker(self, 32.4, 97.5, 0, fy, 3)   -- Room 5 east wall
    addBench(self, 25.0, 32.8, true, fy, 3, false) -- Room 1 bench
    addBench(self, 26.8, 73.5, true, fy, 3, false) -- Room 3 bench
    addBench(self, 45.2, 70.5, false, fy, 3, false)-- Room 4 bench
    addBench(self, 21.0, 99.5, true, fy, 3, false) -- Room 5 bench

    -- 8 Security Keycards scattered across tricky/risky & tool-locked Level 3 rooms
    L3.addKeycard(self, 1, 22.6, fy + 0.89, 39.0, "")               -- Room 1 W Archive center
    L3.addKeycard(self, 2, 11.4, fy + 0.89, 32.4, "l3UtilityDoor")  -- Utility Closet (Utility Key #7)
    L3.addKeycard(self, 3, 51.8, fy + 0.56, 35.2, "")               -- Room 2 E Generator console
    L3.addKeycard(self, 4, 51.8, fy + 0.50, 54.0, "l3CageDoor")     -- Chained Cage (Bolt Cutters #2)
    L3.addKeycard(self, 5, 13.5, fy + 0.56, 56.8, "")               -- Room 3 Cafeteria NW
    L3.addKeycard(self, 6, 7.5,  fy + 0.50, 66.5, "l3VentDoor")     -- Screwed Vent (Screwdriver #1)
    L3.addKeycard(self, 7, 52.0, fy + 0.56, 82.5, "")               -- Room 4 E Pump Gallery
    L3.addKeycard(self, 8, 10.6, fy + 0.56, 97.5, "l3HatchDoor")    -- Bolted Hatch Vault (Pipe Wrench #8)

    -- Glowstick Pickups: 1 pack of 5 on Room 1 Archive desk + 3 single sticks
    L3.addGlowPickup(self, 20.5,  fy + 0.87, 32.0, 5, "")              -- Room 1 West Archive desk 5-Pack
    L3.addGlowPickup(self, 10.8,  fy + 0.56, 33.8, 1, "l3UtilityDoor")  -- Hidden inside Utility Closet
    L3.addGlowPickup(self, 22.5,  fy + 0.56, 67.5, 1, "")               -- Room 3 Cafeteria table
    L3.addGlowPickup(self, 49.5,  fy + 0.14, 91.5, 1, "")               -- Room 4 Pump Gallery south

    -- Leaking overhead pipes (Level 3 Solo)
    CoopMod.addPipeLeak(self, 37.5, fy, 42.0, false, 3, 0.12, 0.05)
    CoopMod.addPipeLeak(self, 22.5, fy, 37.5, true,  3, -0.10, 0.10)
    CoopMod.addPipeLeak(self, 37.5, fy, 68.5, false, 3, -0.14, 0.06)
    CoopMod.addPipeLeak(self, 46.5, fy, 76.5, true,  3, 0.08, -0.12)
    -- Level 4 Hospital Wing + Level 1 Front Exit Door
    HospMod.build(self)
end

-- the whole level: Floor 1 + Connecting Stairwell + Floor 2 + Level 3 + Props + Items + Grid + Waypoints
local EXIT_C, EXIT_R = 14, 7      -- Floor 1 Breaker Door (opens to Stairwell)
local ESCAPE_C, ESCAPE_R = 12, 9  -- Floor 2 True Escape Door (south boundary of Foyer)

local function modMapMatches(map: number | string, preset: number): boolean
    return map == "all" or map == preset
end

local function applyModsToWorld(self: any)
    for i = #self.boxes, 1, -1 do
        if string.sub(self.boxes[i].tag, 1, 4) == "mod:" then
            table.remove(self.boxes, i)
        end
    end
    for i = #self.rotBoxes, 1, -1 do
        if self.rotBoxes[i].tag ~= nil and string.sub(self.rotBoxes[i].tag, 1, 4) == "mod:" then
            table.remove(self.rotBoxes, i)
        end
    end

    local preset = math.clamp(math.floor(self.mapPreset or 1), 1, 3)
    for _, prop in self.modProps do
        if modMapMatches(prop.map, preset) then
            addBox(self, prop.x, prop.y, prop.z, prop.sx, prop.sy, prop.sz, prop.mat, 0,
                false, "mod:" .. prop.id, prop.floor)
        end
    end
    for index, stroke in self.modStrokes do
        if not modMapMatches(stroke.map, preset) then continue end
        local dx, dy = stroke.x2 - stroke.x1, stroke.y2 - stroke.y1
        local length = math.sqrt(dx * dx + dy * dy)
        if length < 0.01 then continue end
        local localX, localY = (stroke.x1 + stroke.x2) * 0.5, (stroke.y1 + stroke.y2) * 0.5
        local yaw = stroke.yaw
        local cx = stroke.x + math.cos(yaw) * localX
        local cz = stroke.z - math.sin(yaw) * localX
        local weight = 0.020 + (index % 3) * 0.004
        self.rotBoxes[#self.rotBoxes + 1] = {
            x = cx, y = stroke.y + localY, z = cz, sx = length, sy = weight, sz = 0.012,
            rx = 0, ry = yaw, rz = math.atan2(dy, dx), mat = MAT.modColor,
            flag = stroke.color.x, floor = stroke.floor, color = stroke.color, tag = "mod:" .. stroke.id,
        }
    end
end

local function parseModColor(raw: string): Vec3?
    if string.len(raw) ~= 7 or string.sub(raw, 1, 1) ~= "#" then return nil end
    local r = tonumber(string.sub(raw, 2, 3), 16)
    local g = tonumber(string.sub(raw, 4, 5), 16)
    local b = tonumber(string.sub(raw, 6, 7), 16)
    if r == nil or g == nil or b == nil then return nil end
    return v3(r / 255, g / 255, b / 255)
end

local function applyModState(self: any, wire: string)
    local installed: { InstalledMod } = {}
    local tints: { [number]: Vec3 } = {}
    local props: { ModProp } = {}
    local strokes: { ModStroke } = {}
    local mechanics: { [string]: number } = {
        walkSpeedMultiplier = 1, sprintSpeedMultiplier = 1, monsterSpeedMultiplier = 1,
    }
    for _, row in string.split(wire, "~") do
        local f = string.split(row, "|")
        if f[1] == "M" and #f >= 10 then
            installed[#installed + 1] = {
                id = f[2], name = f[3], version = f[4], author = f[5], description = f[6],
                enabled = f[7] == "1", status = f[8], error = f[9], removable = f[10] == "1",
            }
        elseif f[1] == "T" and #f >= 6 then
            local mat, r, g, b = tonumber(f[3]), tonumber(f[4]), tonumber(f[5]), tonumber(f[6])
            if mat ~= nil and mat >= 0 and mat <= 7 and r ~= nil and g ~= nil and b ~= nil then
                tints[mat] = v3(math.clamp(r, 0, 1), math.clamp(g, 0, 1), math.clamp(b, 0, 1))
            end
        elseif f[1] == "P" and #f >= 11 then
            local map = if f[3] == "all" then "all" else tonumber(f[3])
            local values = { tonumber(f[4]), tonumber(f[5]), tonumber(f[6]), tonumber(f[7]), tonumber(f[8]), tonumber(f[9]), tonumber(f[10]), tonumber(f[11]) }
            if map ~= nil and values[1] ~= nil and values[2] ~= nil and values[3] ~= nil
                and values[4] ~= nil and values[5] ~= nil and values[6] ~= nil
                and values[7] ~= nil and values[8] ~= nil and values[7] >= 0 and values[7] <= 7
                and values[8] >= 1 and values[8] <= 4 then
                props[#props + 1] = {
                    id = f[2], map = map, x = values[1], y = values[2], z = values[3],
                    sx = values[4], sy = values[5], sz = values[6], mat = values[7], floor = values[8],
                }
            end
        elseif f[1] == "E" and #f >= 14 then
            local map = if f[3] == "all" then "all" else tonumber(f[3])
            local color = parseModColor(f[10])
            local values = {
                tonumber(f[4]), tonumber(f[5]), tonumber(f[6]), tonumber(f[7]), tonumber(f[8]),
                tonumber(f[11]), tonumber(f[12]), tonumber(f[13]), tonumber(f[14]),
            }
            if map ~= nil and color ~= nil and values[1] ~= nil and values[2] ~= nil and values[3] ~= nil
                and values[4] ~= nil and values[5] ~= nil and values[6] ~= nil and values[7] ~= nil
                and values[8] ~= nil and values[9] ~= nil then
                strokes[#strokes + 1] = {
                    id = f[2], map = map, x = values[1], y = values[2], z = values[3], yaw = values[4],
                    floor = values[5], color = color, x1 = values[6], y1 = values[7], x2 = values[8], y2 = values[9],
                }
            end
        elseif f[1] == "G" and #f >= 4 and mechanics[f[3]] ~= nil then
            local value = tonumber(f[4])
            if value ~= nil then
                mechanics[f[3]] = math.clamp(mechanics[f[3]] * value, 0.5, 2.0)
            end
        end
    end
    self.installedMods = installed
    self.modTints = tints
    self.modProps = props
    self.modStrokes = strokes
    self.modMechanics = mechanics
    self.modPage = math.min(math.max(0, self.modPage or 0), math.max(0, math.ceil(#installed / 5) - 1))
    self.modManagerError = ""
    applyModsToWorld(self)
end

local function buildMaze(self: Game)
    if self.cfg.coop then
        COOP.buildF12(self)
        COOP.bakeGridAndNav(self)
        return
    end
    -- 1. Floor 1 structure (cols 0..14)
    for r = 0, MAPH - 1 do
        for c = 0, 14 do
            local x, z = cellCenter(c, r)
            local doorway = (c == EXIT_C and r == EXIT_R)
            if isOpenCell(self, c, r) or doorway then
                addBox(self, x, 0.04, z, CELL, 0.08, CELL, MAT.floor, 0, false, "", 1)
                addBox(self, x, WALLH + 0.04, z, CELL, 0.08, CELL, MAT.ceiling, 0, false, "", 1)
            else
                local seesRoom = isOpenCell(self, c - 1, r) or isOpenCell(self, c + 1, r)
                    or isOpenCell(self, c, r - 1) or isOpenCell(self, c, r + 1)
                if seesRoom then
                    if c == 14 and r == 5 then
                        addBox(self, x, 1.76, z, CELL, 3.52, CELL, MAT.pillar, 0, true, "", 1)
                    elseif c == 14 and r == 6 then
                        addBox(self, x, WALLH / 2, z, CELL, WALLH, CELL, MAT.pillar, 0, true, "", 0)
                        addBox(self, x, WALLH + 0.30, z, CELL, 0.60, CELL, MAT.pillar, 0, false, "", 0)
                        addBox(self, x, FLOOR_H + WALLH / 2, z, CELL, WALLH, CELL, MAT.pillar, 0, true, "", 0)
                    else
                        addBox(self, x, WALLH / 2, z, CELL, WALLH, CELL, MAT.wall, 0, true, "", 1)
                    end
                end
            end
        end
    end

    -- 2. Connecting East Concrete Stairwell (col 15, rows 5..7 -> y = 0.0m to 3.6m)
    local function addStairWallCol(wx: number, wz: number, sx: number, sz: number)
        addBox(self, wx, WALLH / 2, wz, sx, WALLH, sz, MAT.pillar, 0, true, "", 0)
        addBox(self, wx, WALLH + 0.30, wz, sx, 0.60, sz, MAT.pillar, 0, false, "", 0)
        addBox(self, wx, FLOOR_H + WALLH / 2, wz, sx, WALLH, sz, MAT.pillar, 0, true, "", 0)
    end
    addStairWallCol(46.5, 13.5, 3.0, 3.0)
    addStairWallCol(46.5, 25.5, 3.0, 3.0)
    for r = 4, 8 do
        addStairWallCol(48.5, r * CELL + CELL / 2, 1.0, 3.0)
    end
    for r = 5, 7 do
        addBox(self, 46.5, FLOOR_H + WALLH + 0.04, r * CELL + CELL / 2, 3.0, 0.08, 3.0, MAT.ceiling, 0, false, "", 0)
    end
    addBox(self, 46.5, 0.04, 22.5, 3.0, 0.08, 3.0, MAT.pillar, 0, false, "", 0)
    addBox(self, 46.5, FLOOR_H + 0.04, 15.6, 3.0, 0.08, 1.2, MAT.pillar, 0, false, "", 0)
    local stepN = 12
    local run = 4.8 / stepN
    local rise = FLOOR_H / stepN
    for s = 1, stepN do
        local sz = 21.0 - (s - 0.5) * run
        local sy = s * rise
        addBox(self, 46.5, sy * 0.5, sz, 2.96, sy, run + 0.02, MAT.pillar, 0, false, "", 0)
    end
    local railN = 24
    local railRun = 4.8 / railN
    local railRise = FLOOR_H / railN
    for s = 1, railN do
        local sz = 21.0 - (s - 0.5) * railRun
        local ry = (s - 0.5) * railRise + 0.82
        addBox(self, 45.10, ry, sz, 0.06, railRise + 0.06, railRun + 0.03, MAT.frame, 0, false, "", 0)
        addBox(self, 47.90, ry, sz, 0.06, railRise + 0.06, railRun + 0.03, MAT.frame, 0, false, "", 0)
    end
    addBox(self, 45.10, 0.48, 21.0, 0.08, 0.96, 0.08, MAT.frame, 0, false, "", 0)
    addBox(self, 47.90, 0.48, 21.0, 0.08, 0.96, 0.08, MAT.frame, 0, false, "", 0)
    addBox(self, 45.10, FLOOR_H + 0.44, 16.2, 0.08, 0.88, 0.08, MAT.frame, 0, false, "", 0)
    addBox(self, 47.90, FLOOR_H + 0.44, 16.2, 0.08, 0.88, 0.08, MAT.frame, 0, false, "", 0)
    addBox(self, 45.05, FLOOR_H + 0.44, 18.6, 0.14, 0.88, 4.80, MAT.frame, 0, true, "rail", 0)

    -- 3. Floor 2 structure (y = FLOOR_H = 3.6m, cols 0..14)
    local f2CeilY = FLOOR_H + WALLH + 0.04
    for r = 0, MAPH - 1 do
        for c = 0, 14 do
            local x, z = cellCenter(c, r)
            local escDoor = (c == ESCAPE_C and r == ESCAPE_R)
            if isOpenCell2(self, c, r) or escDoor then
                addBox(self, x, FLOOR_H - 0.04, z, CELL, 0.16, CELL, MAT.floor, if escDoor then 2 else 0, false, "", if escDoor then 3 else 2)
                addBox(self, x, f2CeilY, z, CELL, 0.08, CELL, MAT.ceiling, 0, false, "", if escDoor then 3 else 2)
            elseif not (c == 14 and r == 6) then
                local sees2 = isOpenCell2(self, c - 1, r) or isOpenCell2(self, c + 1, r)
                    or isOpenCell2(self, c, r - 1) or isOpenCell2(self, c, r + 1)
                if sees2 then
                    addBox(self, x, FLOOR_H + WALLH / 2, z, CELL, WALLH + 0.12, CELL, MAT.wall, 0, true, "", 2)
                    if c == 14 and r == 7 then
                        addBox(self, x, 3.28, z, CELL, 0.56, CELL, MAT.pillar, 0, false, "", 0)
                    end
                end
            end
        end
    end

    if COOP.buildSoloPresetInterior(self) then
        COOP.bakeGridAndNav(self)
        return
    end

    -- Concrete pillars: Floor 1 + Floor 2
    local pillars = {
        { 2, 2 }, { 3, 3 }, { 7, 2 }, { 8, 1 }, { 11, 2 }, { 13, 2 },
        { 1, 6 }, { 4, 6 }, { 8, 6 }, { 7, 8 }, { 12, 6 }, { 13, 7 },
    }
    for _, p in pillars do
        local x, z = cellCenter(p[1], p[2])
        addBox(self, x, WALLH / 2, z, 1, WALLH, 1, MAT.pillar, 0, true, "", 1)
    end
    local pillars2 = { { 11, 6 }, { 12, 7 }, { 11, 2 }, { 7, 2 } }
    for _, p in pillars2 do
        local x, z = cellCenter(p[1], p[2])
        addBox(self, x, FLOOR_H + WALLH / 2, z, 1, WALLH, 1, MAT.pillar, 0, true, "", 2)
    end

    -- Floor 1 breakers
    local brSpecs = {
        { pos = v3(18.04, 1.2, 4.5),  yaw = math.pi * 0.5 },
        { pos = v3(30.5,  1.2, 3.04), yaw = 0 },
        { pos = v3(26.96, 1.2, 24.0), yaw = -math.pi * 0.5 },
        { pos = v3(33.3,  1.2, 26.96), yaw = math.pi },
    }
    for i, spec in brSpecs do
        local p, yaw = spec.pos, spec.yaw
        self.breakers[i] = { pos = p, on = false, ledIdx = i - 1, faceYaw = yaw, leverAnim = 0 }
        local ca, sa = math.cos(yaw), math.sin(yaw)
        local lx = p.x + ca * 0.125 + sa * 0.152
        local lz = p.z - sa * 0.125 + ca * 0.152
        addBox(self, lx, p.y + 0.17, lz, 0.055, 0.055, 0.055, MAT.led + (i - 1), 0, false, "brLed" .. tostring(i), 1)
    end

    -- Floor 1 Breaker Door
    addBox(self, 43.5, 1.3, 22.5, 0.15, 2.6, 3.0, MAT.door, 0, true, "door", 1)
    addBox(self, 43.5, 2.85, 22.5, 0.4, 0.4, 3.0, MAT.sign, 0, false, "sign", 1)
    addBox(self, 43.5, 1.3, 21.0, 0.4, 2.6, 0.35, MAT.frame, 0, false, "", 1)
    addBox(self, 43.5, 1.3, 24.0, 0.4, 2.6, 0.35, MAT.frame, 0, false, "", 1)

    COOP.addFloor2LockKit(self, false)

    -- Floor 2 Closeable Interior Wooden Doors
    addIntDoor(self, 28.5, 16.5, false) -- Main Foyer <-> Guest Bedroom
    addIntDoor(self, 22.5, 13.5, true)  -- Guest Bedroom <-> Study
    addIntDoor(self, 28.5, 25.5, false) -- Boiler Loop <-> Main Foyer

    -- Utility lockers: Floor 1 + Floor 2
    addLocker(self, 3.6, 10.5, 1, 0, 1)    -- C1 west wall
    addLocker(self, 14.4, 10.5, 0, 0, 1)    -- C1 east wall (clear of north-east desk)
    addLocker(self, 22.5, 3.6, 3, 0, 1)    -- R1 north wall
    addLocker(self, 34.0, 3.6, 3, 0, 1)    -- R2 north wall (clear of R2 rack)
    addLocker(self, 9.0, 23.4, 2, 0, 1)    -- C2 south wall (clear of C2 rack)
    addLocker(self, 18.6, 22.5, 1, 0, 1)   -- E west wall
    addLocker(self, 39.0, 15.6, 3, 0, 1)   -- R3 north wall
    addLocker(self, 38.5, 26.4, 2, 0, 1)   -- R3 south-east (near Breaker #4 & Exit)
    addLocker(self, 41.4, 22.5, 0, FLOOR_H, 2) -- Foyer east wall
    addLocker(self, 30.6, 7.0, 1, FLOOR_H, 2)  -- Workshop west wall (clear of Workshop rack)
    addLocker(self, 25.5, 15.6, 3, FLOOR_H, 2) -- Guest Bedroom north-east
    addLocker(self, 18.6, 6.2, 1, FLOOR_H, 2)  -- Study west wall
    addLocker(self, 18.6, 25.5, 1, FLOOR_H, 2) -- Boiler loop west nook

    -- Crawl-under workbenches & Guest Bed (open floor stealth underneath)
    addBench(self, 10.0, 13.0, true, 0, 1, false)      -- C1
    addBench(self, 24.8, 10.3, true, 0, 1, false)      -- R1
    addBench(self, 37.5, 10.4, true, 0, 1, false)      -- R2
    addBench(self, 9.2, 17.0, true, 0, 1, false)       -- C2
    addBench(self, 23.3, 17.0, true, 0, 1, false)      -- E (clear of E rack)
    addBench(self, 35.0, 22.2, true, 0, 1, false)      -- R3
    addBench(self, 34.5, 23.0, true, FLOOR_H, 2, false) -- Foyer bench
    addBench(self, 38.2, 9.8, true, FLOOR_H, 2, false)  -- Workshop bench
    addBench(self, 24.5, 19.3, true, FLOOR_H, 2, true)  -- Guest Bedroom crawl-under Bed!
    addBench(self, 20.2, 9.8, true, FLOOR_H, 2, false)  -- Study console table

    -- Storage racks & abandoned desks: Floor 1 + Floor 2
    addShelf(self, 5.5, 4.8, true, 0, 1)               -- C1 north-west
    addDesk(self, 11.8, 4.8, true, 0, 1)               -- C1 north-east (Screwdriver!)
    addDesk(self, 19.8, 10.2, false, 0, 1)             -- R1 south-west (Power Fuse!)
    addShelf(self, 37.5, 5.2, true, 0, 1)              -- R2 north-east
    addShelf(self, 5.5, 22.2, true, 0, 1)              -- C2 south-west (Bolt Cutters!)
    addShelf(self, 19.8, 16.4, true, 0, 1)             -- E north-west
    addDesk(self, 25.6, 26.0, true, 0, 1)              -- E south-east
    addShelf(self, 32.0, 17.0, true, 0, 1)             -- R3 north-west
    addShelf(self, 38.8, 16.6, true, FLOOR_H, 2)       -- Foyer rack
    addDesk(self, 38.8, 5.2, true, FLOOR_H, 2)         -- Workshop table (Crowbar!)
    addShelf(self, 32.2, 4.2, true, FLOOR_H, 2)        -- Workshop rack
    addDesk(self, 24.8, 5.2, true, FLOOR_H, 2)         -- Study Director's desk
    addShelf(self, 25.6, 10.2, false, FLOOR_H, 2)      -- Study bookshelf

    -- Puzzle Items (id 1..8): 3 downstairs (#1-3), 3 Floor 2 (#4-6), 2 Level 2 tools FOR Level 3 (#7-8)
    addItem(self, 1, "SCREWDRIVER",  v3(11.6, 0.86, 4.8),           0.07, 0.07, 0.34, 1)
    addItem(self, 2, "BOLT CUTTERS", v3(5.95, 1.19, 22.38),         0.34, 0.08, 0.14, 1)
    addItem(self, 3, "POWER FUSE",   v3(19.8, 0.89, 10.0),          0.11, 0.15, 0.11, 1)
    addItem(self, 4, "CROWBAR",      v3(38.8, FLOOR_H + 0.86, 5.2), 0.46, 0.07, 0.10, 2)
    addItem(self, 5, "SAFE KEY",     v3(18.28, FLOOR_H + 0.98, 18.22), 0.20, 0.06, 0.10, 2)
    addItem(self, 6, "MASTER KEY",   v3(20.0, FLOOR_H + 0.52, 3.65), 0.24, 0.06, 0.12, 2)
    addItem(self, 7, "UTILITY KEY",  v3(22.8, FLOOR_H + 1.19, 26.25), 0.22, 0.06, 0.11, 2)
    addItem(self, 8, "PIPE WRENCH",  v3(24.8, FLOOR_H + 0.86, 5.2),  0.42, 0.07, 0.12, 2)

    -- Level 3 structure, flooded clutter, locks, 8 keycards, glowsticks & security lights
    COOP.randomizeItems(self)
    COOP.buildLivedInBoxes(self)
    L3.build(self)

    -- Floor hazards (puddles + loose creaking floorboards): Floor 1 + Floor 2
    local puddles = { { 7.5, 20.0 }, { 25.5, 7.5 }, { 22.5, 22.5 }, { 31.5, 10.5 }, { 31.5, 22.5 } }
    for _, p in puddles do
        addBox(self, p[1], 0.09, p[2], 1.5, 0.02, 1.5, MAT.floor, 1, false, "", 1)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], 0, p[2]), kind = 0, armed = true, floor = 1 }
    end
    local boards = { { 19.5, 4.5 }, { 19.5, 25.5 }, { 34.5, 25.5 }, { 10.5, 22.5 } }
    for _, p in boards do
        addBox(self, p[1], 0.095, p[2], 1.15, 0.035, 0.42, MAT.door, 0, false, "", 1)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], 0, p[2]), kind = 1, armed = true, floor = 1 }
    end
    local puddles2 = { { 31.5, 19.5 }, { 25.5, 25.5 } }
    for _, p in puddles2 do
        addBox(self, p[1], FLOOR_H + 0.05, p[2], 1.5, 0.02, 1.5, MAT.floor, 1, false, "", 2)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], FLOOR_H, p[2]), kind = 0, armed = true, floor = 2 }
    end
    local boards2 = { { 37.5, 19.5 }, { 22.5, 16.5 }, { 25.5, 7.5 }, { 31.5, 10.5 } }
    for _, p in boards2 do
        addBox(self, p[1], FLOOR_H + 0.055, p[2], 1.15, 0.035, 0.42, MAT.door, 0, false, "", 2)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], FLOOR_H, p[2]), kind = 1, armed = true, floor = 2 }
    end

    -- Missing ceiling tiles
    local holes = { { 7.5, 20 }, { 25.5, 7.5 }, { 22.5, 22.5 }, { 34.5, 10.5 }, { 13.5, 25.5 } }
    for _, p in holes do
        addBox(self, p[1], WALLH - 0.02, p[2], 1.2, 0.05, 1.2, MAT.ceiling, 1, false, "", 1)
    end
    local holes2 = { { 34.5, 19.5 }, { 22.5, 4.5 }, { 25.5, 19.5 } }
    for _, p in holes2 do
        addBox(self, p[1], FLOOR_H + WALLH - 0.02, p[2], 1.2, 0.05, 1.2, MAT.ceiling, 1, false, "", 2)
    end

    -- Leaking overhead corridor pipes (Floors 1 & 2 Solo — open pillar-free spans)
    CoopMod.addPipeLeak(self, 10.5, 0,       7.5,  true,  1, 0.12, 0.08)
    CoopMod.addPipeLeak(self, 22.5, 0,       10.5, true,  1, -0.10, 0.08)
    CoopMod.addPipeLeak(self, 37.5, 0,       22.5, false, 1, 0.08, -0.12)
    CoopMod.addPipeLeak(self, 37.5, FLOOR_H, 19.5, true,  2, -0.08, 0.10)
    CoopMod.addPipeLeak(self, 25.5, FLOOR_H, 7.5,  true,  2, 0.10, -0.08)

    COOP.bakeGridAndNav(self)
end

local WRAITH_BONE_COUNT = 69
local WRAITH_UBO_SIZE = 32 + WRAITH_BONE_COUNT * 64

function COOP.rebuildMaze(self: any, coop: boolean)
    local preset = math.clamp(math.floor(self.mapPreset or 1), 1, 3)
    local rSeed = self.runSeed or 1
    if self.builtCoopMap == coop and self.builtMapPreset == preset and self.builtRunSeed == rSeed and #self.boxes > 0 then
        return
    end
    self.cfg = COOP.makeCfg(coop, preset)
    self.builtCoopMap = coop
    self.builtMapPreset = preset
    self.builtRunSeed = rSeed
    self.boxes = {}
    self.grid = {}
    self.navBlocked = {}
    self.navGate = {}
    self.waypoints = {}
    self.waypoints2 = {}
    self.waypoints3 = {}
    self.rotBoxes = {}
    self.drySpots = {}
    self.keycards = {}
    self.glowPickups = {}
    self.liveGlows = {}
    self.secLights = {}
    self.pipeLeaks = {}
    self.breakers = {}
    self.hazards = {}
    self.closets = {}
    self.items = {}
    self.intDoors = {}
    -- Clear existing monster patrol voices cleanly before rebuilding roster
    for _, m in self.monsters do
        if m.patrolSnd ~= nil then
            m.patrolSnd:stop(0.05)
            m.patrolSnd = nil
        end
    end
    if coop then
        self.monsters = {
            L3.makeMonster(1, 0.0,  46.5, 0, 22.5, 40.5, 22.5),
            L3.makeMonster(2, 1.0,  40.5, -24.0, 7.5, 37.5, 7.5), -- wakes at 3/6 F1 breakers
            L3.makeMonster(3, 0.35, 40.5, FLOOR_H, 85.5, 28.5, 76.5), -- Level 3 third threat
        }
    else
        self.monsters = {
            L3.makeMonster(1, 0.0, 37.5, 0, 7.5, 31.5, 7.5),
            L3.makeMonster(2, 1.0, 37.5, FLOOR_H, 43.5, 37.5, 36.0),
        }
    end
    buildMaze(self)
    applyModsToWorld(self)
    -- Transfer GPU uniform & bind groups onto ALL rebuilt monsters (including Level 4 Hospital roster) if GPU is ready
    if self.wraithBones ~= nil and self.wraithImg ~= nil and self.wraithLayout ~= nil and self.wraithSampler ~= nil then
        local bones = self.wraithBones :: { WraithBone }
        for idx, m in self.monsters do
            m.world, m.skin = {}, {}
            for bi = 1, #bones do
                m.world[bi] = Mat4.identity()
                m.skin[bi] = Mat4.identity()
            end
            m.limperBg = nil
            m.limperSkin = nil
            m.ubo = GPUBuffer.new({size = WRAITH_UBO_SIZE, usage = 'uniform', data = m.uboStag})
            if self.wraithImg.width > 0 and m.ubo ~= nil then
                m.bg = GPUBindGroup.new({
                    layout = self.wraithLayout,
                    ubos = {{slot = 0, buffer = m.ubo}},
                    textures = {{slot = 1, view = self.wraithImg:view()}},
                    samplers = {{slot = 2, sampler = self.wraithSampler}},
                })
            end
            if idx == 1 then
                self.wraithUbo = m.ubo
                self.wraithBG = m.bg
            end
        end
    end
end


-- ---------------------------------------------------------------------------
-- software 3D: project boxes to screen and draw them as depth-sorted quads
-- ---------------------------------------------------------------------------

local FOV = math.rad(72)          -- vertical field of view
local NEAR = 0.05                 -- projection near plane (m); the 0.35 m player radius keeps
                                  -- the eye off walls, and the GPU clip handles any corner that pokes through
local FARDIST = 30                -- beyond this the fog is total black (the far cull)
local FARP = FARDIST + 8          -- projection far plane (m), past the total-fog line
local FOGD = 0.13                 -- exponential fog density
local AMBIENT = 0.055             -- base light: dark corridors outside the cone
local BEAMGAIN = 3.2              -- flashlight strength (the 3D spot)
local CONE_COS_IN = math.cos(math.rad(7.5))   -- tight tactical core of the beam
local CONE_COS_OUT = math.cos(math.rad(21))   -- crisp beam edge
local CONE_COS_SPILL = math.cos(math.rad(42)) -- faint lens spill past the edge
local ATT_IN = 3.5                -- the spot is full strength out to here (m)
local ATT_OUT = 25.0              -- long throw reach across rooms/hallways (m)
local CULL_BRIGHT = 0.010         -- fog-black faces never upload (black on black)
local MARGIN = 16                 -- off-screen cull margin (px)

-- the GPU vertex upload budget: a face is one 6-vertex quad (triangle list). The
-- level has ~270 boxes; the far / behind / back-face / off-screen / fog
-- culls keep the live count far below this, so the overflow drop never fires
local VSTRIDE = 64                -- bytes/vertex: pos (vec4) + normal (vec4) + mat/flag (vec4)
local VERT_MAX_O = 393216         -- opaque budget (Floors 1-4 + high-detail 3D hospital props + viewmodels)
local VERT_MAX_E = 2048           -- emissive budget
local FX_MAX_VERTS = 4096         -- volumetric beam shafts, dust motes & pipe spray
local FX_STRIDE = 32              -- bytes/vertex: pos_u (vec4) + misc (vec4)
local UBO_SIZE = 528              -- the per-frame uniform (layout matches scene.wgsl + hospLights)

-- look controls: direct 1:1 mouse / pointer-lock delta + crisp keyboard turning
local TURN_RATE = 2.4             -- rad/s at full key hold (arrows / Q E)
local PITCH_RATE = 1.6            -- rad/s at full key hold (up / down)
local PITCH_MAX = 1.48            -- allow full look-down at feet/clothes (matches mouse look clamp)

local MATAmb: { [number]: number } = {
    [0] = 1.0, [1] = 1.25, [2] = 0.70, [3] = 0.95, [4] = 1.0, [5] = 1.0, [6] = 1.0, [7] = 1.0, [15] = 1.35, [16] = 1.0, [17] = 1.0,
}

-- base albedo per material (0..1). 8..14, 17 are emissive.
local MATCOLOR: { [number]: { number } } = {
    [0] = { 0.30, 0.26, 0.21 },   -- damp carpet / flooded water
    [1] = { 0.62, 0.50, 0.26 },   -- yellow wallpaper
    [2] = { 0.42, 0.42, 0.40 },   -- dropped ceiling
    [3] = { 0.36, 0.34, 0.32 },   -- concrete pillar
    [4] = { 0.30, 0.34, 0.33 },   -- brushed steel utility locker
    [5] = { 0.36, 0.25, 0.16 },   -- door / wood tabletop
    [6] = { 0.30, 0.30, 0.28 },   -- fallen tile
    [7] = { 0.22, 0.23, 0.24 },   -- dark steel frame / legs / racks
    [8] = { 0.01, 0.01, 0.01 },   -- breaker LED (emissive)
    [9] = { 0.01, 0.01, 0.01 },
    [10] = { 0.01, 0.01, 0.01 },
    [11] = { 0.01, 0.01, 0.01 },
    [12] = { 0.01, 0.01, 0.01 },  -- exit sign (emissive)
    [13] = { 0.14, 0.13, 0.17 },  -- the thing
    [14] = { 0.02, 0.02, 0.02 },  -- the thing's eyes (emissive)
    [15] = { 0.85, 0.85, 0.85 },  -- puzzle items
    [16] = { 0.85, 0.85, 0.85 },  -- first-person hands & metals
    [17] = { 0.02, 0.02, 0.02 },  -- thrown glowsticks (emissive)
}

-- 8 unit corners of the box, in a fixed order
local CORNERS = {
    v3(-1, -1, -1), v3(1, -1, -1), v3(1, 1, -1), v3(-1, 1, -1),
    v3(-1, -1, 1), v3(1, -1, 1), v3(1, 1, 1), v3(-1, 1, 1),
}

-- 6 faces: four corner indices (in a cycle) + the outward normal
local FACES = {
    { 0, 3, 2, 1, 0, 0, -1 },
    { 4, 5, 6, 7, 0, 0, 1 },
    { 0, 4, 7, 3, -1, 0, 0 },
    { 1, 2, 6, 5, 1, 0, 0 },
    { 0, 1, 5, 4, 0, -1, 0 },
    { 3, 7, 6, 2, 0, 1, 0 },
}

-- orthonormal camera basis from yaw / pitch
local function camBasis(yaw: number, pitch: number): (Vec3, Vec3, Vec3)
    local cp, sp = math.cos(pitch), math.sin(pitch)
    local cy, sy = math.cos(yaw), math.sin(yaw)
    local fwd = v3(sy * cp, sp, cy * cp)
    local right = v3(cy, 0, -sy)
    local up = v3(-sy * sp, cp, -cy * sp)
    return fwd, right, up
end

-- scratch: the four face corners in view space (the culling only; the upload
-- is world space, so the script no longer projects anything it will draw)
local VX = { 0, 0, 0, 0 }
local VY = { 0, 0, 0, 0 }
local VZ = { 0, 0, 0, 0 }

-- one cell lit by the flashlight as a true 3D spot: the light sits at the eye
-- and travels eye -> cell, so brightness falls off with real world distance
-- (near walls visibly brighter than far corridors) and with the angle between
-- the cell direction and the camera forward vector.
local function shadeCell(self: Game, eyex: number, eyey: number, eyez: number,
    fwx: number, fwy: number, fwz: number,
    nx: number, ny: number, nz: number,
    wx: number, wy: number, wz: number,
    mat: number, flash: boolean, flicker: number): number
    local dx = wx - eyex
    local dy = wy - eyey
    local dz = wz - eyez
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d < 0.01 then d = 0.01 end
    local inv = 1 / d
    local lx, ly, lz = dx * inv, dy * inv, dz * inv
    local beam = 0
    if flash then
        -- cone: angle from the camera forward, plus a dim spill past the edge
        local dot = fwx * lx + fwy * ly + fwz * lz
        local core = smoothstep(CONE_COS_OUT, CONE_COS_IN, dot)
        local cone = core + 0.3 * (1 - core) * smoothstep(CONE_COS_SPILL, CONE_COS_OUT, dot)
        -- distance attenuation
        local att = 1 - smoothstep(ATT_IN, ATT_OUT, d)
        -- lambert: the normal must face the eye, or the beam glances off
        local lambert = -(nx * lx + ny * ly + nz * lz)
        if lambert < 0 then lambert = 0 end
        beam = BEAMGAIN * cone * att * flicker * (0.25 + 0.75 * lambert)
    end
    local brGlow = 0
    for _, br in self.breakers do
        if br.on then
            local bx, by, bz = br.pos.x - wx, (br.pos.y + 0.35) - wy, br.pos.z - wz
            local bd = math.sqrt(bx * bx + by * by + bz * bz)
            if bd < 5.4 then
                brGlow += 0.72 * (1 - smoothstep(0.35, 5.2, bd))
            end
        end
    end
    for _, lg in self.liveGlows do
        if lg.life > 0 then
            local gx, gy, gz = lg.pos.x - wx, lg.pos.y - wy, lg.pos.z - wz
            local gd = math.sqrt(gx * gx + gy * gy + gz * gz)
            if gd < 6.6 then
                brGlow += 0.95 * (lg.life / lg.maxLife) * (1 - smoothstep(0.25, 6.4, gd))
            end
        end
    end
    for _, sl in self.secLights do
        local sx, sy, sz = sl.pos.x - wx, sl.pos.y - wy, sl.pos.z - wz
        local sd = math.sqrt(sx * sx + sy * sy + sz * sz)
        if sd < 7.4 then
            brGlow += 0.65 * (1 - smoothstep(0.4, 7.2, sd))
        end
    end
    -- Floor 1 permanent dim emergency lighting once power is restored
    if self.signOn and wy < 3.35 and wy > -0.5 then
        brGlow += 0.24
    end
    -- ambient: per material, and per face normal so corners / pillars read
    local amb = AMBIENT * (MATAmb[mat] or 1) * (1 + 0.18 * ny)
    return (amb + beam + brGlow) * math.exp(-FOGD * d)
end

-- upload the four corners of one face as two triangles (6 vertices in
-- triangle-list topology). 64-byte stride, all vec4: pos | normal | material data.
-- The Rive buffer is written through Vector:writeVec4 (no raw float writer)
local QUAD_VERTS = { 1, 2, 3, 1, 3, 4 }

local function emitQuad(self: Game, st: buffer, base: number,
    cx: number, cy: number, cz: number, hx: number, hy: number, hz: number,
    f: { number }, nx: number, ny: number, nz: number, mat: number, flag: number, color: Vec3?)
    local byteBase = base * VSTRIDE
    for i = 1, 6 do
        local c = CORNERS[f[QUAD_VERTS[i]] + 1]
        local wx, wy, wz = c.x * hx + cx, c.y * hy + cy, c.z * hz + cz
        local off = byteBase + (i - 1) * VSTRIDE
        Vector.xyz(wx, wy, wz):writeVec4(st, off, 0)
        Vector.xyz(nx, ny, nz):writeVec4(st, off + 16, 0)
        if color ~= nil then
            Vector.xyz(MAT.modColor, color.x, color.y):writeVec4(st, off + 32, color.z)
        else
            Vector.xyz(mat, flag, 0):writeVec4(st, off + 32, 0)
        end
    end
end


-- the thing, as eight boxes in local space (y up); part 8 = 1 means it follows the head yaw
local MON_PARTS = {
    { 0, 1.15, 0, 0.5, 2.3, 0.55, MAT.monBody, 0 },       -- body
    { 0, 2.52, 0, 0.4, 0.45, 0.45, MAT.monBody, 1 },      -- head
    { -0.42, 1.25, 0, 0.16, 1.8, 0.18, MAT.monBody, 0 },  -- arm
    { 0.42, 1.25, 0, 0.16, 1.8, 0.18, MAT.monBody, 0 },   -- arm
    { -0.13, 0.3, 0, 0.2, 0.6, 0.24, MAT.monBody, 0 },    -- leg
    { 0.13, 0.3, 0, 0.2, 0.6, 0.24, MAT.monBody, 0 },     -- leg
    { -0.1, 2.55, 0.24, 0.06, 0.05, 0.05, MAT.monEye, 1 },-- eyes
    { 0.1, 2.55, 0.24, 0.06, 0.05, 0.05, MAT.monEye, 1 },
}

-- upload one box's faces into the GPU quad stream (with culling).
-- Each visible face is one 4-vertex quad in WORLD space; scene.wgsl does the
-- perspective projection (near plane 0.05), the hardware depth buffer is the
-- real depth test (the nearest surface always wins, so walls can not see
-- through), and the fragment stage lights per pixel. What the script still
-- decides per face, to keep the upload small: a far cull (beyond FARDIST the
-- fog is total black), a behind-the-eye cull, a back-face cull (a convex box
-- face is visible iff its normal points at the eye, so no face can vanish),
-- an off-screen cull, and a fog-black cull.
local function addBoxFaces(self: Game, b: Box, eye: Vec3, fwd: Vec3, right: Vec3, up: Vec3,
    w: number, h: number, focal: number, flash: boolean, flicker: number)
    if (b.sx <= 0.021 and b.sy <= 0.021) or b.tag == "item" or b.tag == "rail"
        or b.tag == "hospGlassCol" or b.tag == "hospPaneInvis"
        or b.tag == "fuseCover" or b.tag == "fuseCore"
        or b.tag == "escapeChain" or b.tag == "wsChain" or b.tag == "escapeDeadbolt"
        or b.tag == "keycard" or b.tag == "glowPickup" then
        return
    end
    local cx, cy, cz = b.x, b.y, b.z
    local dcx, dcy, dcz = cx - eye.x, cy - eye.y, cz - eye.z
    local cd = math.sqrt(dcx * dcx + dcy * dcy + dcz * dcz)
    local rad = (b.sx + b.sy + b.sz) * 0.5
    if cd > FARDIST + rad then
        return
    end
    local cvz = dcx * fwd.x + dcy * fwd.y + dcz * fwd.z
    if cvz < -rad then
        return
    end
    local baseMat = b.mat
    local color = b.color or self.modTints[baseMat]
    local mat = if color ~= nil then MAT.modColor else baseMat
    local albedo = MATCOLOR[baseMat]
    local isGlow = albedo[1] < 0.05
    local flag = b.flag
    local hx, hy, hz = b.sx * 0.5, b.sy * 0.5, b.sz * 0.5
    local rx, ry, rz = right.x, right.y, right.z
    local ux, uy, uz = up.x, up.y, up.z
    local fx, fy, fz = fwd.x, fwd.y, fwd.z
    for fi = 1, 6 do
        local f = FACES[fi]
        local nx, ny, nz = f[5], f[6], f[7]
        if nx * dcx + ny * dcy + nz * dcz > 0 then
            continue  -- back-face cull: convex bodies make this exact
        end
        -- the four face corners in view space (x right, y up, z forward)
        local allBehind = true
        local allFront = true
        for i = 1, 4 do
            local c = CORNERS[f[i] + 1]
            local dxp = c.x * hx + cx - eye.x
            local dyp = c.y * hy + cy - eye.y
            local dzp = c.z * hz + cz - eye.z
            VX[i] = dxp * rx + dyp * ry + dzp * rz
            VY[i] = dxp * ux + dyp * uy + dzp * uz
            VZ[i] = dxp * fx + dyp * fy + dzp * fz
            if VZ[i] < NEAR then
                allFront = false
            else
                allBehind = false
            end
        end
        if allBehind then
            continue  -- the whole face is behind the eye
        end
        -- fully off screen? Test the BOUNDING BOX, not the corners: a wall
        -- close enough to fill the whole view has all four corners OFF screen
        if allFront then
            local xMin, xMax = math.huge, -math.huge
            local yMin, yMax = math.huge, -math.huge
            for i = 1, 4 do
                local s = focal / VZ[i]
                local qx = w * 0.5 + VX[i] * s
                local qy = h * 0.5 - VY[i] * s
                if qx < xMin then xMin = qx end
                if qx > xMax then xMax = qx end
                if qy < yMin then yMin = qy end
                if qy > yMax then yMax = qy end
            end
            if xMax < -MARGIN or xMin > w + MARGIN or yMax < -MARGIN or yMin > h + MARGIN then
                continue
            end
        end
        if not isGlow and (cd - rad) > 14.0 then
            -- fog-black cull only beyond close range so tall/nearby stairwell walls & steps never drop out
            local hn
            if nx ~= 0 then
                hn = hx
            elseif ny ~= 0 then
                hn = hy
            else
                hn = hz
            end
            local fcx, fcy, fcz = cx + nx * hn, cy + ny * hn, cz + nz * hn
            if shadeCell(self, eye.x, eye.y, eye.z, fx, fy, fz, nx, ny, nz, fcx, fcy, fcz,
                baseMat, flash, flicker) < CULL_BRIGHT then
                continue  -- fog-black face: invisible on the black background
            end
        end
        local maxV = if isGlow then VERT_MAX_E else VERT_MAX_O
        local n = if isGlow then self.vertE else self.vertO
        if n + 6 > maxV then
            continue  -- budget full (the far, fog-black faces are culled first)
        end
        if isGlow then
            self.vertE = n + 6
            emitQuad(self, self.stageE, n, cx, cy, cz, hx, hy, hz, f, nx, ny, nz, mat, flag, color)
        else
            self.vertO = n + 6
            emitQuad(self, self.stageO, n, cx, cy, cz, hx, hy, hz, f, nx, ny, nz, mat, flag, color)
        end
    end
end

function L3.emitRotBoxes(self: Game, eye: Vec3, fwd: Vec3, right: Vec3, up: Vec3,
    w: number, h: number, focal: number, flash: boolean, flicker: number)
    local rxv, ryv, rzv = right.x, right.y, right.z
    local uxv, uyv, uzv = up.x, up.y, up.z
    local fxv, fyv, fzv = fwd.x, fwd.y, fwd.z
    for _, rb in self.rotBoxes do
        if not L3.showFloor(self, rb.floor, rb.z) then continue end
        local cx, cy, cz = rb.x, rb.y, rb.z
        local dcx, dcy, dcz = cx - eye.x, cy - eye.y, cz - eye.z
        local cd = math.sqrt(dcx * dcx + dcy * dcy + dcz * dcz)
        local rad = (rb.sx + rb.sy + rb.sz) * 0.55
        if cd > FARDIST + rad then continue end
        if dcx * fxv + dcy * fyv + dcz * fzv < -rad then continue end

        local cx0, sx0 = math.cos(rb.rx), math.sin(rb.rx)
        local cy0, sy0 = math.cos(rb.ry), math.sin(rb.ry)
        local cz0, sz0 = math.cos(rb.rz), math.sin(rb.rz)
        -- R = Ry * Rx * Rz local basis axes in world space
        local axX, axY, axZ = cy0 * cz0 + sy0 * sx0 * sz0, cx0 * sz0, -sy0 * cz0 + cy0 * sx0 * sz0
        local ayX, ayY, ayZ = -cy0 * sz0 + sy0 * sx0 * cz0, cx0 * cz0, sy0 * sz0 + cy0 * sx0 * cz0
        local azX, azY, azZ = sy0 * cx0, -sx0, cy0 * cx0

        local hx, hy, hz = rb.sx * 0.5, rb.sy * 0.5, rb.sz * 0.5
        local mat, flag = rb.mat, rb.flag
        for fi = 1, 6 do
            local f = FACES[fi]
            local lnx, lny, lnz = f[5], f[6], f[7]
            local wnx = axX * lnx + ayX * lny + azX * lnz
            local wny = axY * lnx + ayY * lny + azY * lnz
            local wnz = axZ * lnx + ayZ * lny + azZ * lnz
            if wnx * dcx + wny * dcy + wnz * dcz > 0 then continue end
            local allBehind, allFront = true, true
            local wxArr, wyArr, wzArr = { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }
            for i = 1, 4 do
                local c = CORNERS[f[i] + 1]
                local lx, ly, lz = c.x * hx, c.y * hy, c.z * hz
                local wx = cx + axX * lx + ayX * ly + azX * lz
                local wy = cy + axY * lx + ayY * ly + azY * lz
                local wz = cz + axZ * lx + ayZ * ly + azZ * lz
                wxArr[i], wyArr[i], wzArr[i] = wx, wy, wz
                local dxp, dyp, dzp = wx - eye.x, wy - eye.y, wz - eye.z
                VX[i] = dxp * rxv + dyp * ryv + dzp * rzv
                VY[i] = dxp * uxv + dyp * uyv + dzp * uzv
                VZ[i] = dxp * fxv + dyp * fyv + dzp * fzv
                if VZ[i] < NEAR then allFront = false else allBehind = false end
            end
            if allBehind then continue end
            if allFront then
                local xMin, xMax = math.huge, -math.huge
                local yMin, yMax = math.huge, -math.huge
                for i = 1, 4 do
                    local s = focal / VZ[i]
                    local qx, qy = w * 0.5 + VX[i] * s, h * 0.5 - VY[i] * s
                    if qx < xMin then xMin = qx end
                    if qx > xMax then xMax = qx end
                    if qy < yMin then yMin = qy end
                    if qy > yMax then yMax = qy end
                end
                if xMax < -MARGIN or xMin > w + MARGIN or yMax < -MARGIN or yMin > h + MARGIN then continue end
            end
            if cd > 14.0 then
                local fcx = 0.25 * (wxArr[1] + wxArr[2] + wxArr[3] + wxArr[4])
                local fcy = 0.25 * (wyArr[1] + wyArr[2] + wyArr[3] + wyArr[4])
                local fcz = 0.25 * (wzArr[1] + wzArr[2] + wzArr[3] + wzArr[4])
                if shadeCell(self, eye.x, eye.y, eye.z, fxv, fyv, fzv, wnx, wny, wnz, fcx, fcy, fcz, mat, flash, flicker) < CULL_BRIGHT then
                    continue
                end
            end
            local n = self.vertO
            if n + 6 > VERT_MAX_O then return end
            self.vertO = n + 6
            local byteBase = n * VSTRIDE
            for i = 1, 6 do
                local ci = QUAD_VERTS[i]
                local off = byteBase + (i - 1) * VSTRIDE
                Vector.xyz(wxArr[ci], wyArr[ci], wzArr[ci]):writeVec4(self.stageO, off, 0)
                Vector.xyz(wnx, wny, wnz):writeVec4(self.stageO, off + 16, 0)
                if rb.color ~= nil then
                    Vector.xyz(MAT.modColor, rb.color.x, rb.color.y):writeVec4(self.stageO, off + 32, rb.color.z)
                else
                    Vector.xyz(mat, flag, 0):writeVec4(self.stageO, off + 32, 0)
                end
            end
        end
    end
end

-- the thing: build its eight part-boxes (rotated to face its heading) and upload them
local function addMonsterFaces(self: Game, eye: Vec3, fwd: Vec3, right: Vec3, up: Vec3,
    w: number, h: number, focal: number, flash: boolean, flicker: number)
    local mx, mz = self.mpos.x, self.mpos.z
    local moving = self.phase == PHASE.play and self.mstate ~= MSTATE.search
    local bob = if moving then math.abs(math.sin(self.time * 5.5)) * 0.06 else 0
    local ca, sa = math.cos(self.mheadYaw), math.sin(self.mheadYaw)
    for _, p in MON_PARTS do
        local lx, ly, lz = p[1], p[2] + bob, p[3]
        local wx, wz
        if p[8] == 1 then
            -- head + eyes rotate with the heading (local +z -> forward)
            wx = lx * ca + lz * sa
            wz = -lx * sa + lz * ca
        else
            wx, wz = lx, lz
        end
        local part: Box = {
            x = mx + wx, y = self.mpos.y + ly, z = mz + wz,
            sx = p[4], sy = p[5], sz = p[6], mat = p[7], flag = 0, collide = false, tag = "",
            floor = floorForY(self.mpos.y),
        }
        addBoxFaces(self, part, eye, fwd, right, up, w, h, focal, flash, flicker)
    end
end


-- 1-based sorted joint indices from wraith_skel.bin
local JB = {
    pelvis = 1, hips = 1, spine1 = 3, rThigh = 2, lThigh = 57,
    spine2 = 4, rShin = 62, lShin = 58, chest = 4, rFoot = 63,
    lFoot = 59, upperChest = 5, neck = 6, lShoulder = 9, rShoulder = 33,
    head = 7, lUpperArm = 10, rUpperArm = 34, lForearm = 11, rForearm = 35,
    lHand = 12, rHand = 36,
}

local function readMat4(buf: buffer, off: number): Mat4
    return Mat4.values(
        buffer.readf32(buf, off + 0),  buffer.readf32(buf, off + 4),  buffer.readf32(buf, off + 8),  buffer.readf32(buf, off + 12),
        buffer.readf32(buf, off + 16), buffer.readf32(buf, off + 20), buffer.readf32(buf, off + 24), buffer.readf32(buf, off + 28),
        buffer.readf32(buf, off + 32), buffer.readf32(buf, off + 36), buffer.readf32(buf, off + 40), buffer.readf32(buf, off + 44),
        buffer.readf32(buf, off + 48), buffer.readf32(buf, off + 52), buffer.readf32(buf, off + 56), buffer.readf32(buf, off + 60)
    )
end

local function norm3(x: number, y: number, z: number): { number }
    local len = math.sqrt(x * x + y * y + z * z)
    if len < 1e-6 then
        return { 1, 0, 0 }
    end
    return { x / len, y / len, z / len }
end

local Anim = require('anim_mod')
local axisAngleMat4 = Anim.axisAngleMat4

local function loadWraithSkel(buf: buffer): ({ WraithBone }, { Mat4 }, { Mat4 })
    local count = buffer.readu32(buf, 0)
    local bones: { WraithBone } = {}
    local world: { Mat4 } = {}
    local skin: { Mat4 } = {}
    local worldRest: { Mat4 } = {}
    for i = 1, count do
        local off = 16 + (i - 1) * 144
        local p0 = buffer.readi32(buf, off)
        local parent = if p0 >= 0 then p0 + 1 else 0
        local lmat = readMat4(buf, off + 16)
        local ibm = readMat4(buf, off + 80)
        local wr = if parent > 0 then worldRest[parent] * lmat else lmat
        worldRest[i] = wr
        world[i] = Mat4.identity()
        skin[i] = Mat4.identity()
        bones[i] = {
            parent = parent,
            localRest = lmat,
            ibm = ibm,
            axX = norm3(wr.m11, wr.m12, wr.m13),
            axY = norm3(wr.m21, wr.m22, wr.m23),
            axZ = norm3(wr.m31, wr.m32, wr.m33),
        }
    end
    return bones, world, skin
end

local function chaos(t: number, a: number, b: number, c: number): number
    return 0.48 * math.sin(t * a) + 0.34 * math.sin(t * b + 1.3) + 0.18 * math.tanh(2.5 * math.sin(t * c + 2.7))
end

local function updateWraithAnim(self: Game, dt: number)
    local isPatrolIdle = self.phase == PHASE.play and self.mstate == MSTATE.patrol
        and dist2(self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z) < 0.8
    -- Animalistic all-fours crawl during normal movement (patrol / search / investigate);
    -- rises onto two feet and sprints upright like a human during active pursuit (hunt).
    local nmRate = if self.nightmare then 1.15 else 1.0
    local onSurface = COOP.isSurfaceCrawl(L3.activeMonId or 1)
    local isDragCrawler = self.activeMonHospKind == HospMod.KIND.crawler
    local targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.52, 0.58, 1.48, 0.16, 5.4, 1.0
    if self.phase == PHASE.dead then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = -0.16, 0.05, 1.45, 0.16, 0.0, 0.0
    elseif self.activeMonHospKind == HospMod.KIND.stalker then
        local sp = self.activeMonSpeed or 0
        if self.activeMonFrozen or sp < 0.15 then
            targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.08, 0.0, 0.05, 0.0, 0.0, 0.0
        elseif self.mstate == MSTATE.hunt and sp > 2.2 then
            targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.22, 0.90, 0.10, 0.0, 9.4, 0.0
        else
            targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.14, 0.42, 0.08, 0.0, 4.0, 0.0
        end
    elseif self.activeMonBayWait then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.34, 0.0, 0.25, 0.22, 1.8, 0.0
    elseif self.mstate == MSTATE.hunt and isDragCrawler then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.58, 0.88, 1.54, 0.22, 6.4, 1.0
    elseif self.mstate == MSTATE.hunt and not onSurface then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.22, 0.90, 0.10, 0.0, 9.6, 0.0
    elseif self.mstate == MSTATE.hunt and onSurface then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.58, 0.88, 1.54, 0.26, 9.6, 1.0
    elseif self.mstate == MSTATE.peek then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.42, 0.0, 0.0, 0.08, 1.8, 0.0
    elseif self.mstate == MSTATE.investigate then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.56, 0.72, 1.50, 0.22, 7.8, 1.0
    elseif self.mstate == MSTATE.search then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.52, 0.62, 1.48, 0.30, 6.2, 1.0
    elseif isPatrolIdle then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.50, 0.06, 1.46, 0.20, 1.4, 1.0
    end
    -- Stand up fast enough to surprise the player while visibly rising off all fours
    local rate = if self.phase == PHASE.dead then 14 elseif self.activeMonFrozen then 16 elseif self.mstate == MSTATE.hunt then 6.5 elseif self.mstate == MSTATE.peek then 7.5 else 5.5
    local k = 1 - math.exp(-rate * dt)
    self.animHunch = lerp(self.animHunch, targetHunch, k)
    self.animStride = lerp(self.animStride, targetStride, k)
    self.animReach = lerp(self.animReach, targetReach, k)
    self.animTilt = lerp(self.animTilt, targetTilt, k)
    self.animFreq = lerp(self.animFreq, targetFreq, k)
    self.animCrawl = lerp(self.animCrawl, targetCrawl, k)
    local crawlRate = 0.95 * nmRate
    if self.activeMonHospKind == HospMod.KIND.stalker or self.activeMonBayWait then
        crawlRate = 0.0
    elseif isDragCrawler then
        if self.phase == PHASE.dead or self.mstate == MSTATE.peek then
            crawlRate = 0.0
        elseif self.mstate == MSTATE.hunt then
            crawlRate = 1.40 * nmRate
        elseif self.mstate == MSTATE.investigate then
            crawlRate = 1.18 * nmRate
        elseif self.mstate == MSTATE.search then
            crawlRate = 1.00 * nmRate
        elseif isPatrolIdle then
            crawlRate = 0.15
        else
            crawlRate = 0.95 * nmRate
        end
    elseif self.phase == PHASE.dead or self.mstate == MSTATE.peek then
        crawlRate = 0.0
    elseif self.mstate == MSTATE.hunt then
        crawlRate = if onSurface then (1.70 * nmRate) else 0.0
    elseif self.mstate == MSTATE.investigate then
        crawlRate = 1.30 * nmRate
    elseif self.mstate == MSTATE.search then
        crawlRate = 1.05 * nmRate
    elseif isPatrolIdle then
        crawlRate = 0.08
    end
    self.crawlTime += crawlRate * dt
    local runRate = if (self.mstate == MSTATE.hunt or self.mstate == MSTATE.investigate or self.mstate == MSTATE.search)
        and self.phase == PHASE.play and not onSurface and not self.activeMonFrozen then (0.90 * nmRate) else 0.0
    self.runTime += runRate * dt
    if not self.activeMonFrozen then
        self.animPhase += self.animFreq * dt
    end
end

-- Evaluate all 69 bones, smoothly blending quadruped animal crawl (c=1) to upright human sprint (c=0)
local function evalWraithPose(self: any, uboStagOpt: buffer?, worldOpt: { Mat4 }?, skinOpt: { Mat4 }?, rootFrameOpt: Mat4?)
    local bones = self.wraithBones
    if bones == nil then
        return
    end
    local world = worldOpt or self.wraithWorld
    local skin = skinOpt or self.wraithSkin
    local uboStag = uboStagOpt or self.wraithUboStag
    local ph = self.animPhase
    local c = clampN(self.animCrawl, 0, 1)
    local u = 1 - c
    local hunting = self.mstate == MSTATE.hunt
    local searching = self.mstate == MSTATE.search
    local peeking = self.mstate == MSTATE.peek
    local dead = self.phase == PHASE.dead
    local frozenStalker = self.activeMonHospKind == HospMod.KIND.stalker and (self.activeMonFrozen == true or (self.activeMonSpeed or 0) < 0.15)
    local bayWait = self.activeMonBayWait == true
    local t = if frozenStalker then 0 else self.time
    local stride = if frozenStalker or bayWait then 0 else self.animStride

    local sPh = math.sin(ph)
    local cPh = math.cos(ph)
    local phL = ph + 0.08 * c * math.sin(2 * ph)
    local phR = ph + math.pi - 0.08 * c * math.cos(2 * ph)
    local sL, cL = math.sin(phL), math.cos(phL)
    local sR, cR = math.sin(phR), math.cos(phR)

    -- Pelvis / spine: horizontal predator posture when crawling; looming forward stare when peeking/waiting
    local hipPitch = if dead then -0.04 elseif frozenStalker then 0.06 elseif peeking or bayWait then 0.16 else lerp(0.24, 0.88, c)
    local hipYaw = if dead then 0.04 * math.sin(t * 21) elseif frozenStalker then 0 elseif peeking or bayWait then 0.03 * math.sin(t * 1.4) else lerp(0.16, 0.14, c) * sPh
    local hipRoll = if dead or frozenStalker or peeking or bayWait then 0 else -0.14 * c * sPh

    -- Hind legs: kneeling digitigrade drive in crawl; planted stance when peeking/frozen/waiting; sprint stride in pursuit
    local standingStill = peeking or frozenStalker or bayWait
    local lLegU = if standingStill then 0.0 else (-0.22 - stride * sL)
    local rLegU = if standingStill then 0.0 else (-0.22 - stride * sR)
    local lLegC = -1.34 - stride * 0.52 * sL
    local rLegC = -1.34 - stride * 0.52 * sR
    local lLeg = lerp(lLegU, lLegC, c)
    local rLeg = lerp(rLegU, rLegC, c)
    if self.activeMonHospKind == 1 then
        lLeg, rLeg = -1.58, -1.58
    end
    local lHipRoll = lerp(-0.02, 0.08, c)
    local rHipRoll = lerp(0.02, -0.08, c)
    local lHipYaw = 0.03 * u
    local rHipYaw = -0.03 * u

    local lKneeU = if standingStill then 0.06 else (0.25 + stride * 1.42 * math.max(0, math.cos(phL + 0.45)) + 0.46 * math.max(0, math.sin(phL - 0.55)))
    local rKneeU = if standingStill then 0.06 else (0.25 + stride * 1.42 * math.max(0, math.cos(phR + 0.45)) + 0.46 * math.max(0, math.sin(phR - 0.55)))
    local lKneeC = 1.62 + stride * 0.55 * math.max(0, cL)
    local rKneeC = 1.62 + stride * 0.55 * math.max(0, cR)
    local lKnee = lerp(lKneeU, lKneeC, c)
    local rKnee = lerp(rKneeU, rKneeC, c)
    if self.activeMonHospKind == 1 then
        lKnee, rKnee = 0.08, 0.08
    end
    local lFootBend = lerp(0.42 * sL - 0.22 * math.max(0, cL), -0.45 - 0.25 * sL, c)
    local rFootBend = lerp(0.42 * sR - 0.22 * math.max(0, cR), -0.45 - 0.25 * sR, c)

    -- Spine: supple lateral animal slink when crawling; clean rotational counter-twist (zero wobble) when sprinting
    local hunch = self.animHunch + 0.05 * c * math.cos(2 * ph)
    local spineTwist = -lerp(0.20, 0.22, c) * sPh
    local spineRoll = 0.10 * c * cPh + 0.04 * c * math.sin(t * 0.8)
    local upperTwist = -lerp(0.22, 0.24, c) * sPh
    local upperRoll = spineRoll * 0.85

    local lShLift = if frozenStalker or bayWait then 0.14 else (0.14 * c - 0.10 * c * sPh)
    local rShLift = if frozenStalker or bayWait then -0.14 else (-0.14 * c + 0.10 * c * sPh)
    local lShFwd = if frozenStalker or bayWait then 0 else (0.20 * u * (-sPh) + 0.14 * c * (-sR) + 0.08)
    local rShFwd = if frozenStalker or bayWait then 0 else (0.20 * u * sPh + 0.14 * c * (-sL) + 0.08)

    local lArmF, rArmF, lArmOut, rArmOut, lArmTwist, rArmTwist
    local lElbow, rElbow, lElbowLat, rElbowLat, lHandPitch, rHandPitch, lHandRoll, rHandRoll
    if dead then
        lArmF, rArmF = -1.45, -1.45
        lArmOut, rArmOut = 0.15, -0.15
        lArmTwist, rArmTwist = 0.12 * chaos(t, 17, 29, 41), -0.12 * chaos(t + 1, 19, 31, 43)
        lElbow, rElbow = -0.42, -0.42
        lElbowLat, rElbowLat = 0, 0
        lHandPitch, rHandPitch = 0.20 * math.sin(t * 28), -0.20 * math.cos(t * 31)
        lHandRoll, rHandRoll = 0.15 * math.sin(t * 23), 0.15 * math.cos(t * 25)
    else
        -- Upright human sprint (c=0), statue Stalker, or tense standing stare behind glass/locker:
        local lArmFU = if frozenStalker then -0.06 elseif peeking then (-1.36 + 0.04 * math.sin(t * 2.1)) elseif bayWait then (-0.14 + 0.04 * math.sin(t * 2.1)) else (0.25 + 0.55 * sL)
        local rArmFU = if frozenStalker then -0.06 elseif peeking then (-1.36 - 0.04 * math.sin(t * 2.1)) elseif bayWait then (-0.14 - 0.04 * math.sin(t * 2.1)) else (0.25 + 0.55 * sR)
        local lElbowU = if frozenStalker then -0.22 elseif peeking then -0.34 elseif bayWait then -0.34 else (-1.08 + 0.14 * sL)
        local rElbowU = if frozenStalker then -0.22 elseif peeking then -0.34 elseif bayWait then -0.34 else (-1.08 + 0.14 * sR)

        -- Quadruped animal crawl (c=1): diagonal forelimb stride reaching straight down to floor
        local ampArmC = stride * 0.72
        local lArmFC = -1.48 - ampArmC * sR
        local rArmFC = -1.48 - ampArmC * sL
        local lElbowC = -0.22 - stride * 0.65 * math.max(0, cR)
        local rElbowC = -0.22 - stride * 0.65 * math.max(0, cL)

        lArmF = lerp(lArmFU, lArmFC, c)
        rArmF = lerp(rArmFU, rArmFC, c)
        lArmOut = lerp(if frozenStalker or bayWait then -1.24 elseif peeking then 0.04 else -0.32, -0.06, c)
        rArmOut = lerp(if frozenStalker or bayWait then 1.24 elseif peeking then -0.04 else 0.32, 0.06, c)
        -- Compensate rest upperChest asymmetry + A-pose forearm flare so both hands pump strictly parallel to ribs
        lArmTwist = if frozenStalker or bayWait then 0 else lerp(-0.18, -0.06 * sR, c)
        rArmTwist = if frozenStalker or bayWait then 0 else lerp(0.06, 0.06 * sL, c)
        lElbow = lerp(lElbowU, lElbowC, c)
        rElbow = lerp(rElbowU, rElbowC, c)
        lElbowLat = if frozenStalker or bayWait then 0 else lerp(-0.22, 0.04, c)
        rElbowLat = if frozenStalker or bayWait then 0 else lerp(0.16, -0.04, c)
        lHandPitch = lerp(-0.08 + 0.14 * math.cos(phL - 0.4), 0.95 - 0.35 * math.max(0, cR), c)
        rHandPitch = lerp(-0.08 + 0.14 * math.cos(phR - 0.4), 0.95 - 0.35 * math.max(0, cL), c)
        lHandRoll = lerp(0.04 * sL, 0.08 * math.sin(phR), c)
        rHandRoll = lerp(-0.04 * sR, -0.08 * math.sin(phL), c)
    end

    -- Head & neck: crane neck up while crawling; eerie cocked-head stare when peeking into lockers
    local snapBurst = math.pow(math.max(0, math.sin(t * 0.85)), 12) * math.sin(t * 21)
    local headYaw = if searching then 0.56 * math.sin(t * 1.4) + 0.14 * snapBurst
        elseif dead then 0.08 * math.sin(t * 43)
        elseif peeking then 0.12 * math.sin(t * 1.4) + 0.06 * snapBurst
        elseif hunting then -hipYaw * 0.35
        else 0.18 * math.sin(t * 0.55) + 0.16 * snapBurst
    local headTilt = if hunting then 0
        elseif dead then 0.16 * math.sin(t * 37)
        elseif peeking then 0.22 * math.sin(t * 1.9 + 0.4) + 0.10 * snapBurst
        else self.animTilt * math.sin(t * 0.6 + 0.5) + 0.18 * snapBurst
    local neckNod = if dead then -0.22 elseif peeking then -0.22 else -0.22 * u - 0.56 * c
    local headNod = if dead then -0.18
        elseif peeking then -0.22 + 0.04 * math.sin(t * 2.6)
        else -0.18 * u - 0.62 * c + (if hunting then 0.04 * math.cos(2 * ph) else 0.06 * math.sin(2 * ph))

    local cClip = if self.activeMonHospKind == HospMod.KIND.crawler and self.wraithDragCrawl ~= nil
        then self.wraithDragCrawl
        else self.wraithCrawl
    local rClip = self.wraithRun
    local bClip = self.wraithBite
    local lClip = self.wraithLook
    local hasCrawl = cClip ~= nil and cClip.bones == #bones
    local hasRun = rClip ~= nil and rClip.bones == #bones
    local hasBite = bClip ~= nil and bClip.bones == #bones
    local hasLook = lClip ~= nil and lClip.bones == #bones
    local cf0, cf1, cAlpha = 0, 0, 0
    if hasCrawl and cClip ~= nil and c > 0.005 then
        cf0, cf1, cAlpha = Anim.sampleParams(cClip, self.crawlTime)
    end
    local rf0, rf1, rAlpha = 0, 0, 0
    if hasRun and rClip ~= nil and not dead and not peeking and c < 0.995 then
        rf0, rf1, rAlpha = Anim.sampleParams(rClip, self.runTime)
    end
    local bf0, bf1, bAlpha = 0, 0, 0
    if hasBite and self.phase == PHASE.dead and bClip ~= nil then
        bf0, bf1, bAlpha = Anim.sampleClamped(bClip, 0.55 + self.deadT * 1.25)
    end
    local lf0, lf1, lAlpha = 0, 0, 0
    local ryPeek, lxPeek, lzPeek = 0, 0, 0
    if hasLook and not dead and peeking and lClip ~= nil then
        local lt = clampN(1.1 + self.mstateT * 1.4, 0, 4.4)
        lf0, lf1, lAlpha = Anim.sampleClamped(lClip, lt)
        lxPeek, ryPeek, lzPeek = Anim.sampleRootClamped(lClip, lt)
    end

    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        local delta: Mat4? = nil
        if dead and hasBite and bClip ~= nil then
            local qx, qy, qz, qw = Anim.sampleQuat(bClip, bf0, bf1, bAlpha, i)
            delta = Anim.quatMat4(qx, qy, qz, qw)
        elseif not dead and peeking and hasLook and lClip ~= nil then
            if c <= 0.005 or not hasCrawl or cClip == nil then
                local qx, qy, qz, qw = Anim.sampleQuat(lClip, lf0, lf1, lAlpha, i)
                delta = Anim.quatMat4(qx, qy, qz, qw)
            elseif c >= 0.995 then
                local qx, qy, qz, qw = Anim.sampleQuat(cClip, cf0, cf1, cAlpha, i)
                delta = Anim.quatMat4(qx, qy, qz, qw)
            else
                local lx, ly, lz, lw = Anim.sampleQuat(lClip, lf0, lf1, lAlpha, i)
                local cx, cy, cz, cw = Anim.sampleQuat(cClip, cf0, cf1, cAlpha, i)
                local bx, by, bz, bw = Anim.nlerpQuat(lx, ly, lz, lw, cx, cy, cz, cw, c)
                delta = Anim.quatMat4(bx, by, bz, bw)
            end
        elseif not dead and not frozenStalker and not bayWait and not peeking and hasCrawl and cClip ~= nil and hasRun and rClip ~= nil then
            if c >= 0.995 then
                local qx, qy, qz, qw = Anim.sampleQuat(cClip, cf0, cf1, cAlpha, i)
                delta = Anim.quatMat4(qx, qy, qz, qw)
            elseif c <= 0.005 then
                local qx, qy, qz, qw = Anim.sampleQuat(rClip, rf0, rf1, rAlpha, i)
                delta = Anim.quatMat4(qx, qy, qz, qw)
            else
                local rx, ry, rz, rw = Anim.sampleQuat(rClip, rf0, rf1, rAlpha, i)
                local cx, cy, cz, cw = Anim.sampleQuat(cClip, cf0, cf1, cAlpha, i)
                local bx, by, bz, bw = Anim.nlerpQuat(rx, ry, rz, rw, cx, cy, cz, cw, c)
                delta = Anim.quatMat4(bx, by, bz, bw)
            end
        elseif hasCrawl and cClip ~= nil and c >= 0.995 then
            local qx, qy, qz, qw = Anim.sampleQuat(cClip, cf0, cf1, cAlpha, i)
            delta = Anim.quatMat4(qx, qy, qz, qw)
        else
            if i == JB.hips then
                delta = axisAngleMat4(b.axX, hipPitch) * axisAngleMat4(b.axY, hipYaw) * axisAngleMat4(b.axZ, hipRoll)
            elseif i == JB.spine1 or i == JB.spine2 then
                delta = axisAngleMat4(b.axX, hunch * 0.28) * axisAngleMat4(b.axY, spineTwist * 0.35) * axisAngleMat4(b.axZ, spineRoll * 0.45)
            elseif i == JB.chest then
                delta = axisAngleMat4(b.axX, hunch * 0.24) * axisAngleMat4(b.axY, upperTwist * 0.50) * axisAngleMat4(b.axZ, upperRoll * 0.50)
            elseif i == JB.upperChest then
                delta = axisAngleMat4(b.axX, hunch * 0.20) * axisAngleMat4(b.axY, upperTwist * 0.55) * axisAngleMat4(b.axZ, upperRoll * 0.35)
            elseif i == JB.neck then
                delta = axisAngleMat4(b.axX, neckNod) * axisAngleMat4(b.axY, headYaw * 0.4) * axisAngleMat4(b.axZ, headTilt * 0.4)
            elseif i == JB.head then
                delta = axisAngleMat4(b.axX, headNod) * axisAngleMat4(b.axY, headYaw * 0.6) * axisAngleMat4(b.axZ, headTilt * 0.6)
            elseif i == JB.lThigh then
                delta = axisAngleMat4(b.axX, lLeg) * axisAngleMat4(b.axZ, lHipRoll) * axisAngleMat4(b.axY, lHipYaw)
            elseif i == JB.rThigh then
                delta = axisAngleMat4(b.axX, rLeg) * axisAngleMat4(b.axZ, rHipRoll) * axisAngleMat4(b.axY, rHipYaw)
            elseif i == JB.lShin then
                delta = axisAngleMat4(b.axX, lKnee)
            elseif i == JB.rShin then
                delta = axisAngleMat4(b.axX, rKnee)
            elseif i == JB.lFoot then
                delta = axisAngleMat4(b.axX, lFootBend)
            elseif i == JB.rFoot then
                delta = axisAngleMat4(b.axX, rFootBend)
            elseif i == JB.lShoulder then
                delta = axisAngleMat4(b.axZ, lShLift) * axisAngleMat4(b.axY, lShFwd)
            elseif i == JB.rShoulder then
                delta = axisAngleMat4(b.axZ, rShLift) * axisAngleMat4(b.axY, rShFwd)
            elseif i == JB.lUpperArm then
                if dead then
                    delta = axisAngleMat4(b.axY, 1.22 + 0.08 * math.sin(t * 24)) * axisAngleMat4(b.axZ, 0.18 + 0.06 * math.cos(t * 19))
                else
                    delta = axisAngleMat4(b.axX, lArmF) * axisAngleMat4(b.axZ, lArmOut) * axisAngleMat4(b.axY, lArmTwist)
                end
            elseif i == JB.rUpperArm then
                if dead then
                    delta = axisAngleMat4(b.axY, -1.22 + 0.08 * math.cos(t * 26)) * axisAngleMat4(b.axZ, -0.18 + 0.06 * math.sin(t * 21))
                else
                    delta = axisAngleMat4(b.axX, rArmF) * axisAngleMat4(b.axZ, rArmOut) * axisAngleMat4(b.axY, rArmTwist)
                end
            elseif i == JB.lForearm then
                if dead then
                    delta = axisAngleMat4(b.axY, 0.65)
                else
                    delta = axisAngleMat4(b.axX, lElbow) * axisAngleMat4(b.axZ, lElbowLat)
                end
            elseif i == JB.rForearm then
                if dead then
                    delta = axisAngleMat4(b.axY, -0.65)
                else
                    delta = axisAngleMat4(b.axX, rElbow) * axisAngleMat4(b.axZ, rElbowLat)
                end
            elseif i == JB.lHand then
                if dead then
                    delta = axisAngleMat4(b.axY, -0.20 + 0.14 * math.sin(t * 28)) * axisAngleMat4(b.axZ, 0.15 * math.sin(t * 23))
                else
                    delta = axisAngleMat4(b.axX, lHandPitch) * axisAngleMat4(b.axZ, lHandRoll)
                end
            elseif i == JB.rHand then
                if dead then
                    delta = axisAngleMat4(b.axY, 0.20 - 0.14 * math.cos(t * 31)) * axisAngleMat4(b.axZ, 0.15 * math.cos(t * 25))
                else
                    delta = axisAngleMat4(b.axX, rHandPitch) * axisAngleMat4(b.axZ, rHandRoll)
                end
            end
            if hasCrawl and cClip ~= nil and c > 0.005 then
                local cx, cy, cz, cw = Anim.sampleQuat(cClip, cf0, cf1, cAlpha, i)
                local ux, uy, uz, uw = 0, 0, 0, 1
                if delta ~= nil then
                    ux, uy, uz, uw = Anim.mat4ToQuat(delta)
                end
                local bx, by, bz, bw = Anim.nlerpQuat(ux, uy, uz, uw, cx, cy, cz, cw, c)
                delta = Anim.quatMat4(bx, by, bz, bw)
            end
        end

        local lmat = if delta ~= nil then Mat4.multiplyAffine(tmp, b.localRest, delta) else b.localRest
        if b.parent > 0 then
            Mat4.multiplyAffine(world[i], world[b.parent], lmat)
        elseif rootFrameOpt ~= nil then
            Mat4.multiplyAffine(world[i], rootFrameOpt, lmat)
        else
            Mat4.multiplyAffine(world[i], Mat4.identity(), lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(uboStag, 32 + (i - 1) * 64)
    end
    if not dead and peeking and c < 0.99 then
        COOP.solvePeekPose(bones, world, skin, uboStag, self.mstateT, t, c, ryPeek, lxPeek, lzPeek)
    end
end

-- Natural motionless supine corpse pose (arms resting naturally alongside body on table/floor, orthonormal supine rootFrame)
local function evalWraithSupine(self: any, uboStagOpt: buffer?, worldOpt: { Mat4 }?, skinOpt: { Mat4 }?)
    local bones = self.wraithBones
    if bones == nil then return end
    local world = worldOpt or self.wraithWorld
    local skin = skinOpt or self.wraithSkin
    local uboStag = uboStagOpt or self.wraithUboStag
    local supineRoot = Mat4.values(1, 0, 0, 0,  0, 0, -1, 0,  0, 1, 0, 0,  0, 0, 0, 1)
    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        local delta: Mat4? = nil
        if i == JB.head then
            delta = axisAngleMat4(b.axX, 0.08) * axisAngleMat4(b.axY, 0.14)
        elseif i == JB.lThigh then
            delta = axisAngleMat4(b.axX, -0.05) * axisAngleMat4(b.axZ, -0.05)
        elseif i == JB.rThigh then
            delta = axisAngleMat4(b.axX, -0.07) * axisAngleMat4(b.axZ, 0.06)
        elseif i == JB.lShin or i == JB.rShin then
            delta = axisAngleMat4(b.axX, 0.12)
        elseif i == JB.lShoulder then
            delta = axisAngleMat4(b.axZ, 0.12)
        elseif i == JB.rShoulder then
            delta = axisAngleMat4(b.axZ, -0.12)
        elseif i == JB.lUpperArm then
            delta = axisAngleMat4(b.axX, -0.08) * axisAngleMat4(b.axZ, -1.22)
        elseif i == JB.rUpperArm then
            delta = axisAngleMat4(b.axX, -0.08) * axisAngleMat4(b.axZ, 1.22)
        elseif i == JB.lForearm or i == JB.rForearm then
            delta = axisAngleMat4(b.axX, -0.22)
        end
        local lmat = if delta ~= nil then Mat4.multiplyAffine(tmp, b.localRest, delta) else b.localRest
        if b.parent > 0 then
            Mat4.multiplyAffine(world[i], world[b.parent], lmat)
        else
            Mat4.multiplyAffine(world[i], supineRoot, lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(uboStag, 32 + (i - 1) * 64)
    end
end

local MeshMod: any = require("mesh_mod")
local function buildViewMeshes(): { [string]: LocalMesh }
    return MeshMod.build(MAT)
end

-- Transform & upload a cached LocalMesh via basis vectors (wx, wy, wz) at world center (wcx, wcy, wcz)
local function emitWorldMesh(self: Game, m: LocalMesh,
    wcx: number, wcy: number, wcz: number,
    wxx: number, wxy: number, wxz: number,
    wyx: number, wyy: number, wyz: number,
    wzx: number, wzy: number, wzz: number,
    scale: number)
    local nVerts = m.count * 3
    if self.vertO + nVerts > VERT_MAX_O then
        return
    end
    local st = self.stageO
    local mv, mf = m.v, m.mf
    local byteBase = self.vertO * VSTRIDE
    self.vertO += nVerts
    for t = 0, m.count - 1 do
        local vb = t * 24
        local mb = t * 2
        local mat, flag = mf[mb + 1], mf[mb + 2]
        for k = 0, 2 do
            local vi = vb + k * 8
            local lx, ly, lz = mv[vi + 1] * scale, mv[vi + 2] * scale, mv[vi + 3] * scale
            local nx, ny, nz = mv[vi + 4], mv[vi + 5], mv[vi + 6]
            local lu, lv = mv[vi + 7], mv[vi + 8]
            local vx = wcx + wxx * lx + wyx * ly + wzx * lz
            local vy = wcy + wxy * lx + wyy * ly + wzy * lz
            local vz = wcz + wxz * lx + wyz * ly + wzz * lz
            local wnx = wxx * nx + wyx * ny + wzx * nz
            local wny = wxy * nx + wyy * ny + wzy * nz
            local wnz = wxz * nx + wyz * ny + wzz * nz
            local off = byteBase + (t * 3 + k) * VSTRIDE
            Vector.xyz(vx, vy, vz):writeVec4(st, off, 0)
            Vector.xyz(wnx, wny, wnz):writeVec4(st, off + 16, 0)
            Vector.xyz(mat, flag, lu):writeVec4(st, off + 32, lv)
        end
    end
end

-- World-space pickup tools/keys, keycards, glowsticks, breaker boxes, and 3D lock hardware
local function addWorldItems(self: any, eye: Vec3, fwd: Vec3, right: Vec3, up: Vec3, w: number, h: number, focal: number)
    local meshes = self.viewMeshes
    if meshes == nil then return end
    local function inView(wx: number, wy: number, wz: number, maxD: number): boolean
        local dcx, dcy, dcz = wx - eye.x, wy - eye.y, wz - eye.z
        local cd = math.sqrt(dcx * dcx + dcy * dcy + dcz * dcz)
        return cd <= maxD and (dcx * fwd.x + dcy * fwd.y + dcz * fwd.z) >= -1.2
    end

    -- 1. Pickup Tools & Keys resting cleanly on desks, shelves, and floors
    for _, it in self.items do
        local b = self.boxes[it.boxIdx]
        if b == nil or b.y < -2 then continue end
        if not L3.showFloor(self, b.floor, b.z) then continue end
        if not inView(b.x, b.y, b.z, 16.0) then continue end
        local mesh = if it.id == 10 then meshes["item3"] else meshes["item" .. tostring(it.id)]
        if mesh == nil then continue end
        local ang = it.id * 0.72 + 0.35
        local ca, sa = math.cos(ang), math.sin(ang)
        if it.id == 3 or it.id == 10 then
            emitWorldMesh(self, mesh, b.x, b.y - 0.055, b.z - 0.048,
                ca, 0, -sa,  0, 1, 0,  sa, 0, ca, 2.0)
        else
            local sc = if it.id >= 5 and it.id <= 7 then 2.5 else 2.2
            emitWorldMesh(self, mesh, b.x, b.y + 0.005, b.z - 0.05 * sc,
                0, -1, 0,  ca, 0, -sa,  sa, 0, ca, sc)
        end
    end

    -- 2. Floor 1 Industrial Breaker Panels + Animated Throw Levers (UP = unflipped, DOWN = flipped!)
    if L3.showFloor(self, 1, 15.0) then
        local bp = meshes["breakerPanel"]
        local bl = meshes["breakerLever"]
        if bp ~= nil and bl ~= nil then
            for _, br in self.breakers do
                local p = br.pos
                if not inView(p.x, p.y, p.z, 18.0) then continue end
                local ca, sa = math.cos(br.faceYaw), math.sin(br.faceYaw)
                emitWorldMesh(self, bp, p.x, p.y, p.z, ca, 0, -sa,  0, 1, 0,  sa, 0, ca, 1.0)
                -- Lever pivot at local (0, -0.01, 0.145); swings from -0.75 rad (UP) -> +0.78 rad (DOWN)
                local th = lerp(-0.75, 0.78, br.leverAnim)
                local ct, st = math.cos(th), math.sin(th)
                local px = p.x + sa * 0.145
                local pz = p.z + ca * 0.145
                emitWorldMesh(self, bl, px, p.y - 0.01, pz,
                    ca, 0, -sa,  sa * st, ct, ca * st,  sa * ct, -st, ca * ct, 1.0)
            end
        end
    end

    -- 3. Floor 2 Locks, Fuse Box, Barricade Nails, Chains + Padlocks, Deadbolt & Iron Safe Face
    local cfg = self.cfg
    if L3.showFloor(self, 2, cfg.f2SplitZ - 0.2) then
        local fbPos = cfg.fuseBoxPos
        if inView(fbPos.x, fbPos.y, cfg.fuseWallZ, 18.0) then
            local fb = meshes["fuseBox"]
            if fb ~= nil then
                emitWorldMesh(self, fb, fbPos.x, fbPos.y, cfg.fuseWallZ, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
            if not self.puz.fuseCoverOpen then
                local fc = meshes["fuseCoverPanel"]
                if fc ~= nil then
                    emitWorldMesh(self, fc, fbPos.x, fbPos.y, cfg.fuseWallZ, -1,0,0, 0,1,0, 0,0,-1, 1.0)
                end
                local sc = meshes["screw"]
                if sc ~= nil then
                    local scOff = { { -0.20, 0.28 }, { 0.20, 0.28 }, { -0.20, -0.28 }, { 0.20, -0.28 } }
                    for si = 1, 4 do
                        if bit32.btest(self.fuseScrewMask, bit32.lshift(1, si - 1)) then
                            emitWorldMesh(self, sc, fbPos.x - scOff[si][1], fbPos.y + scOff[si][2], cfg.fuseWallZ - 0.202,
                                -1,0,0, 0,1,0, 0,0,-1, 1.0)
                        end
                    end
                end
            elseif self.puz.fuseInserted then
                local f3 = meshes["item3"]
                if f3 ~= nil then
                    emitWorldMesh(self, f3, fbPos.x, fbPos.y - 0.10, cfg.fuseWallZ - 0.14, -1,0,0, 0,1,0, 0,0,-1, 2.5)
                end
            end
        end

        local ws = cfg.wsDoorPos
        if not self.puz.workshopUnlocked and inView(ws.x, FLOOR_H + 1.15, ws.z, 18.0) then
            local ch = meshes["chainLock"]
            if ch ~= nil then
                emitWorldMesh(self, ch, ws.x, FLOOR_H + 1.15, ws.z + 0.10,  1,0,0, 0,1,0,  0,0,1, 1.0)
                emitWorldMesh(self, ch, ws.x, FLOOR_H + 1.15, ws.z - 0.10, -1,0,0, 0,1,0,  0,0,-1, 1.0)
            end
        end

        local ec = cfg.escapeChainPos
        if not self.puz.escapeChainCut and inView(ec.x, ec.y, ec.z, 18.0) then
            local ch = meshes["chainLock"]
            if ch ~= nil then
                emitWorldMesh(self, ch, ec.x, ec.y, ec.z, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
        end

        local ed = cfg.escapeDeadboltPos
        if not self.puz.deadboltUnlocked and inView(ed.x, ed.y, ed.z, 18.0) then
            local dl = meshes["deadboltLock"]
            if dl ~= nil then
                emitWorldMesh(self, dl, ed.x, ed.y, ed.z, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
        end

        local pn = meshes["plankNails"]
        if pn ~= nil then
            local ep = cfg.escapePlankPos
            if not self.puz.escapePlanksRemoved and inView(ep.x, ep.y, ep.z, 18.0) then
                emitWorldMesh(self, pn, ep.x, FLOOR_H + 1.68, ep.z, -1,0,0, 0,1,0, 0,0,-1, 1.0)
                emitWorldMesh(self, pn, ep.x, FLOOR_H + 0.68, ep.z, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
            local cl = cfg.closetPos
            if not self.puz.closetOpen and inView(cl.x + 0.03, FLOOR_H + 1.12, cl.z, 18.0) then
                for _, pb in self.boxes do
                    if pb.tag == "closetPlank" and pb.sy > 0.05 then
                        emitWorldMesh(self, pn, pb.x + 0.035, pb.y, pb.z, 0,0,-1, 0,1,0, 1,0,0, 0.46)
                    end
                end
            end
        end

        local sfPos = cfg.safePos
        if not self.puz.safeOpen and inView(sfPos.x, FLOOR_H + 0.55, sfPos.z + 0.04, 18.0) then
            local sf = meshes["safeFace"]
            if sf ~= nil then
                emitWorldMesh(self, sf, sfPos.x, FLOOR_H + 0.55, sfPos.z + 0.04, 1,0,0, 0,1,0, 0,0,1, 1.0)
            end
        end
    end
    if L3.showFloor(self, 4, (cfg.hospZ0 or 108) + 21.6) then
        HospMod.emitMeshes(self, emitWorldMesh, meshes, inView)
    end

    -- 4. Level 3 Security Keycards, Glowstick Pickups, Thrown Live Glowsticks & Level 3 Lock Hardware
    if L3.showFloor(self, 3, cfg.f2SplitZ + 3.0) then
        local km = meshes["item9"]
        if km ~= nil then
            for _, kc in self.keycards do
                if not kc.taken and inView(kc.pos.x, kc.pos.y, kc.pos.z, 18.0) then
                    local ang = kc.id * 0.9 + math.sin(self.time * 1.4 + kc.id) * 0.08
                    local ca, sa = math.cos(ang), math.sin(ang)
                    emitWorldMesh(self, km, kc.pos.x, kc.pos.y, kc.pos.z,
                        ca, 0, -sa,  0, 1, 0,  sa, 0, ca, 2.5)
                end
            end
        end
        -- Level 3 Door Lock Hardware
        local cp = cfg.l3CagePos
        if not self.puz.l3CageOpen and inView(cp.x, FLOOR_H + 1.15, cp.z, 18.0) then
            local ch = meshes["chainLock"]
            if ch ~= nil then
                emitWorldMesh(self, ch, cp.x, FLOOR_H + 1.15, cp.z - 0.14, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
        end
        local vp = cfg.l3VentPos
        if not self.puz.l3VentOpen and inView(vp.x, FLOOR_H + 1.25, vp.z, 18.0) then
            local fc = meshes["fuseCoverPanel"]
            if fc ~= nil then
                emitWorldMesh(self, fc, vp.x + 0.14, FLOOR_H + 1.25, vp.z, 0,0,1, 0,1,0, 1,0,0, 1.6)
            end
            local sc = meshes["screw"]
            if sc ~= nil then
                local scOff = { { -0.32, 0.45 }, { 0.32, 0.45 }, { -0.32, -0.45 }, { 0.32, -0.45 } }
                for si = 1, 4 do
                    if bit32.btest(self.ventScrewMask, bit32.lshift(1, si - 1)) then
                        emitWorldMesh(self, sc, vp.x + 0.14 + 0.32, FLOOR_H + 1.25 + scOff[si][2], vp.z + scOff[si][1],
                            0,0,1, 0,1,0, 1,0,0, 1.35)
                    end
                end
            end
        end
        local hp = cfg.l3HatchPos
        if not self.puz.l3HatchOpen and inView(hp.x, FLOOR_H + 1.25, hp.z, 18.0) then
            local sf = meshes["safeFace"]
            if sf ~= nil then
                emitWorldMesh(self, sf, hp.x + 0.14, FLOOR_H + 1.25, hp.z, 0,0,1, 0,1,0, 1,0,0, 0.9)
            end
        end
    end

    -- Glowstick Pickups & Thrown Live Glowsticks (all floors + Staging Lobby)
    local gpM, gsM = meshes["glowPack"], meshes["item10"]
    for i, gp in self.glowPickups do
        if not gp.taken then
            local gpFl = if HospMod.isHospZ(self, gp.pos.z) and floorForY(gp.pos.y) == 2 then 4
                elseif floorForY(gp.pos.y) == 2 and COOP.isL3Z(self, gp.pos.z) then 3
                else floorForY(gp.pos.y)
            if L3.showFloor(self, gpFl, gp.pos.z) and inView(gp.pos.x, gp.pos.y, gp.pos.z, 18.0) then
                local m: LocalMesh? = nil
                if gp.count > 1 then m = gpM else m = gsM end
                if m ~= nil then
                    local ang = i * 1.15 + 0.4
                    local ca, sa = math.cos(ang), math.sin(ang)
                    emitWorldMesh(self, m, gp.pos.x, gp.pos.y, gp.pos.z,
                        ca, 0, -sa,  0, 1, 0,  sa, 0, ca, 2.4)
                end
            end
        end
    end
    for _, lg in self.liveGlows do
        if lg.life > 0 and inView(lg.pos.x, lg.pos.y, lg.pos.z, 22.0) then
            if gsM ~= nil then
                local ca, sa = math.cos(lg.rot.y), math.sin(lg.rot.y)
                local cb, sb = math.cos(lg.rot.x), math.sin(lg.rot.x)
                emitWorldMesh(self, gsM, lg.pos.x, lg.pos.y, lg.pos.z,
                    ca, 0, -sa,  sa * sb, cb, ca * sb,  sa * cb, -sb, ca * cb, 2.2)
            end
            local intensity = clampN(lg.life / 2.5, 0.15, 1.0)
            local halo: Box = {
                x = lg.pos.x, y = lg.pos.y + 0.02, z = lg.pos.z,
                sx = 0.09, sy = 0.09, sz = 0.09, mat = MAT.glow, flag = intensity,
                collide = false, tag = "", floor = 1,
            }
            addBoxFaces(self, halo, eye, fwd, right, up, w, h, focal, false, 1)
        end
    end
    COOP.emitWorldExtras(self, eye, inView, emitWorldMesh)
end

-- Shared rigged-hand grip transform helper (used by both local FPS arms and remote 3P partner hands)
local function emitGripTransformed(self: Game, m: LocalMesh, pw: { Mat4 },
    bx: number, by: number, bz: number, cy: number, sy: number,
    idxB: number, pnkB: number, mid1B: number, mid2B: number, mid3B: number, thmB: number,
    fwdPush: number, upShift: number)
    local function boneW(idx: number): (number, number, number)
        local bm = pw[idx]
        local lx, ly, lz = bm.m14, bm.m24, bm.m34
        return bx + lx * cy + lz * sy, by + ly, bz - lx * sy + lz * cy
    end
    local ix, iy, iz = boneW(idxB)
    local kx, ky, kz = boneW(pnkB)
    local m1x, m1y, m1z = boneW(mid1B)
    local m2x, m2y, m2z = boneW(mid2B)
    local m3x, m3y, m3z = boneW(mid3B)
    local tx, ty, tz = boneW(thmB)
    local cx = 0.25 * (m1x + m2x + m3x + tx)
    local cyc = 0.25 * (m1y + m2y + m3y + ty)
    local cz = 0.25 * (m1z + m2z + m3z + tz)
    local fzx, fzy, fzz = ix - kx, iy - ky, iz - kz
    local fl = math.sqrt(fzx * fzx + fzy * fzy + fzz * fzz)
    if fl < 1e-4 then fl = 1 end
    fzx, fzy, fzz = fzx / fl, fzy / fl, fzz / fl
    local uhx, uhy, uhz = tx - cx, ty - cyc + 0.35, tz - cz
    local rxx, rxy, rxz = uhy * fzz - uhz * fzy, uhz * fzx - uhx * fzz, uhx * fzy - uhy * fzx
    local rl = math.sqrt(rxx * rxx + rxy * rxy + rxz * rxz)
    if rl < 1e-4 then rl = 1 end
    rxx, rxy, rxz = rxx / rl, rxy / rl, rxz / rl
    local uxx, uxy, uxz = fzy * rxz - fzz * rxy, fzz * rxx - fzx * rxz, fzx * rxy - fzy * rxx
    emitWorldMesh(self, m,
        cx + fzx * fwdPush + uxx * upShift,
        cyc + fzy * fwdPush + uxy * upShift,
        cz + fzz * fwdPush + uxz * upShift,
        rxx, rxy, rxz, uxx, uxy, uxz, fzx, fzy, fzz, 1.0)
end

-- First-person sculpted hands & procedural 3D held items
local function addViewModel(self: any, eye: Vec3, fwd: Vec3, right: Vec3, up: Vec3, yaw: number)
    local hiddenSpot = if self.hidden and self.hiddenSlot > 0 then self.closets[self.hiddenSlot] else nil
    local benchHide = hiddenSpot ~= nil and hiddenSpot.kind == "bench"
    local inWorld = self.phase == PHASE.play or self.phase == PHASE.paused or COOP.inLobby(self)
    if not inWorld or (self.hidden and not benchHide) then
        return
    end
    local meshes = self.viewMeshes
    if meshes == nil then
        return
    end
    local pw = self.armsWorld
    local hasRig = self.playerBones ~= nil and #pw >= 56
    local function emitGripMesh(m: LocalMesh, idxB: number, pnkB: number, mid1B: number, mid2B: number, mid3B: number, thmB: number, fwdPush: number, upShift: number)
        emitGripTransformed(self, m, pw, eye.x, eye.y, eye.z, 1, 0, idxB, pnkB, mid1B, mid2B, mid3B, thmB, fwdPush, upShift)
    end
    local function emitCamMesh(m: LocalMesh, ox: number, oy: number, oz: number, yawOff: number, pitchOff: number)
        local ca, sa = math.cos(yawOff), math.sin(yawOff)
        local cb, sb = math.cos(pitchOff), math.sin(pitchOff)
        local lxx, lxy, lxz = ca, 0, -sa
        local lyx, lyy, lyz = -sa * sb, cb, -ca * sb
        local lzx, lzy, lzz = sa * cb, sb, ca * cb
        local function toWorld(ax: number, ay: number, az: number): (number, number, number)
            return right.x * ax + up.x * ay + fwd.x * az,
                   right.y * ax + up.y * ay + fwd.y * az,
                   right.z * ax + up.z * ay + fwd.z * az
        end
        local wxx, wxy, wxz = toWorld(lxx, lxy, lxz)
        local wyx, wyy, wyz = toWorld(lyx, lyy, lyz)
        local wzx, wzy, wzz = toWorld(lzx, lzy, lzz)
        local dxw, dyw, dzw = toWorld(ox, oy, oz)
        emitWorldMesh(self, m, eye.x + dxw, eye.y + dyw, eye.z + dzw,
            wxx, wxy, wxz, wyx, wyy, wyz, wzx, wzy, wzz, 1.0)
    end
    local bobY = -0.007 * self.walkBobAmp * math.abs(math.sin(self.walkBobPhase))
    local bobX = 0.005 * self.walkBobAmp * math.cos(self.walkBobPhase * 0.5)

    -- Flashlight OR held Glowstick gripped inside Remy's real left hand
    if self.glowHolding then
        local gm = meshes["leftGlow"]
        if gm ~= nil then
            if hasRig then
                emitGripMesh(gm, 26, 21, 19, 20, 24, 13, 0.004, -0.007)
            else
                emitCamMesh(gm, -0.142 - bobX * 0.7, -0.124 + bobY, 0.216, 0.14, 0.18)
            end
        end
    elseif self.flashOn then
        local lm = meshes["leftFlash"]
        if lm ~= nil then
            if hasRig then
                emitGripMesh(lm, 26, 21, 19, 20, 24, 13, 0.004, -0.007)
            else
                emitCamMesh(lm, -0.142 - bobX * 0.7, -0.124 + bobY, 0.216, 0.14, 0.08)
            end
        end
    end

    -- Currently held puzzle item gripped inside Remy's real right hand
    local hid = self.heldItem
    if hid > 0 then
        local im = if hid == 9 then meshes["cureGun"] elseif hid == 10 then meshes["item3"] else meshes["item" .. tostring(hid)]
        if im ~= nil then
            if hasRig then
                emitGripMesh(im, 48, 56, 40, 41, 42, 45, 0.004, -0.007)
            else
                emitCamMesh(im, 0.146 + bobX, -0.124 + bobY, 0.210, -0.34, 0.30)
            end
        end
    end
end

-- Emit an axis-aligned 0..1 UV-mapped vertical quad into dedicated stageCCTV (SECURITY Room 3D CCTV screens)
local function emitTexturedQuad(self: Game, cx: number, cy: number, cz: number, qw: number, qh: number,
    nx: number, ny: number, nz: number, _mat: number, flag: number)
    local n = self.vertCCTV or 0
    if n + 6 > 64 or self.stageCCTV == nil then return end
    self.vertCCTV = n + 6
    local camIdx = math.max(0, math.floor(flag - 20 + 0.5))
    local hw, hh = qw * 0.5, qh * 0.5
    -- facing +Z toward operator looking -Z: screen-left is +X (u=0), screen-right is -X (u=1)
    local p1 = { cx + hw, cy + hh, cz, 0, 0 }
    local p2 = { cx - hw, cy + hh, cz, 1, 0 }
    local p3 = { cx - hw, cy - hh, cz, 1, 1 }
    local p4 = { cx + hw, cy - hh, cz, 0, 1 }
    local pts = { p1, p2, p3, p1, p3, p4 }
    local byteBase = n * VSTRIDE
    for i = 1, 6 do
        local pt = pts[i]
        local off = byteBase + (i - 1) * VSTRIDE
        Vector.xyz(pt[1], pt[2], pt[3]):writeVec4(self.stageCCTV, off, 0)
        Vector.xyz(nx, ny, nz):writeVec4(self.stageCCTV, off + 16, 0)
        Vector.xyz(camIdx, 0, pt[4]):writeVec4(self.stageCCTV, off + 32, pt[5])
    end
end

-- Emit a single oriented bounding box directly into stageO (e.g. Cure Dart beam tracer)
local function emitRotBoxQuad(self: Game, cx: number, cy: number, cz: number, sx: number, sy: number, sz: number,
    rx: number, ry: number, rz: number, mat: number, flag: number)
    local cx0, sx0 = math.cos(rx), math.sin(rx)
    local cy0, sy0 = math.cos(ry), math.sin(ry)
    local cz0, sz0 = math.cos(rz), math.sin(rz)
    local axX, axY, axZ = cy0 * cz0 + sy0 * sx0 * sz0, cx0 * sz0, -sy0 * cz0 + cy0 * sx0 * sz0
    local ayX, ayY, ayZ = -cy0 * sz0 + sy0 * sx0 * cz0, cx0 * cz0, sy0 * sz0 + cy0 * sx0 * cz0
    local azX, azY, azZ = sy0 * cx0, -sx0, cy0 * cx0
    local hx, hy, hz = sx * 0.5, sy * 0.5, sz * 0.5
    for fi = 1, 6 do
        local n = self.vertO
        if n + 6 > VERT_MAX_O then return end
        self.vertO = n + 6
        local f = FACES[fi]
        local wnx = axX * f[5] + ayX * f[6] + azX * f[7]
        local wny = axY * f[5] + ayY * f[6] + azY * f[7]
        local wnz = axZ * f[5] + ayZ * f[6] + azZ * f[7]
        local byteBase = n * VSTRIDE
        for i = 1, 6 do
            local c = CORNERS[f[QUAD_VERTS[i]] + 1]
            local lx, ly, lz = c.x * hx, c.y * hy, c.z * hz
            local wx = cx + axX * lx + ayX * ly + azX * lz
            local wy = cy + axY * lx + ayY * ly + azY * lz
            local wz = cz + axZ * lx + ayZ * ly + azZ * lz
            local off = byteBase + (i - 1) * VSTRIDE
            Vector.xyz(wx, wy, wz):writeVec4(self.stageO, off, 0)
            Vector.xyz(wnx, wny, wnz):writeVec4(self.stageO, off + 16, 0)
            Vector.xyz(mat, flag, 0):writeVec4(self.stageO, off + 32, 0)
        end
    end
end

-- Action arm blending moved cleanly to Anim.evalActionArm(self) in anim_mod.luau

-- render the whole 3D scene through the GPU pipeline: upload the world-space
-- quads + the camera uniform, run one render pass (the hardware depth buffer
-- resolves all the ordering), and composite the canvas over the artboard
local ensureDocAssets: (self: any) -> ()

local function drawScene(self: any, renderer: Renderer)
    local canvas, depthView = self.canvas, self.depthView
    local pipeO, pipeE = self.pipeO, self.pipeE
    local vbufO, vbufE = self.vbufO, self.vbufE
    local pOk = self.puddleAlb ~= nil and self.puddleNrm ~= nil and self.puddleRgh ~= nil
        and self.puddleAlb.width > 0 and self.puddleNrm.width > 0 and self.puddleRgh.width > 0
    local mOk = self.medAlb ~= nil and self.medAlb.width > 0
    if ((not self.puddleBound and pOk) or (not self.medBound and mOk))
        and self.sceneLayout ~= nil and self.uboBuf ~= nil and self.puddleSamp ~= nil then
        local dv = self.dummyView :: any
        self.bindGroup = GPUBindGroup.new({
            layout = self.sceneLayout,
            ubos = {{slot = 0, buffer = self.uboBuf}},
            textures = {
                {slot = 1, view = if pOk and self.puddleAlb ~= nil then self.puddleAlb:view() else dv},
                {slot = 2, view = if pOk and self.puddleNrm ~= nil then self.puddleNrm:view() else dv},
                {slot = 3, view = if pOk and self.puddleRgh ~= nil then self.puddleRgh:view() else dv},
                {slot = 5, view = if mOk and self.medAlb ~= nil then self.medAlb:view() else dv},
            },
            samplers = {{slot = 4, sampler = self.puddleSamp}},
        })
        if pOk then self.puddleBound = true end
        if mOk then self.medBound = true end
    end
    local uboBuf, bindGroup, imgSampler = self.uboBuf, self.bindGroup, self.imgSampler
    if canvas == nil or depthView == nil or pipeO == nil or pipeE == nil
        or vbufO == nil or vbufE == nil or uboBuf == nil
        or bindGroup == nil or imgSampler == nil then
        return  -- the GPU scene is unavailable; the HUD below still runs
    end
    local stageO, stageE, uboStag = self.stageO, self.stageE, self.uboStag
    local w, h = self.size.x, self.size.y
    local focal = (h * 0.5) / math.tan(FOV * 0.5)

    local exhaust = clampN((78 - self.stamina) / 55, 0, 1)
    local hiddenSpot = if self.hidden then self.closets[self.hiddenSlot] else nil
    local eyeY = self.pos.y + (if hiddenSpot ~= nil then (if hiddenSpot.kind == "bench" then 0.42 else 1.54) else 1.6)
    local yaw, pitch = self.yaw, self.pitch
    local bobSwayX = 0
    local inWorld = self.phase == PHASE.play or self.phase == PHASE.paused or COOP.inLobby(self)
    if self.phase == PHASE.play and self.downed then
        local fallK = clampN((self.downT or 0) / 2.2, 0, 1)
        local ease = fallK * fallK
        eyeY = lerp(self.pos.y + 1.56, self.pos.y + 0.18, ease)
        pitch = clampN(pitch + 0.35 * ease, -0.25, 1.30)
    elseif inWorld and not self.hidden then
        local sprintFrac = if self.sprinting then 1 else 0
        local vBob = lerp(0.028, 0.056, sprintFrac) * self.walkBobAmp
        local hSway = lerp(0.008, 0.018, sprintFrac) * self.walkBobAmp
        local pBob = lerp(0.003, 0.008, sprintFrac) * self.walkBobAmp
        local breathe = math.sin(self.time * 3.4) * 0.011 * exhaust
        local sh = (self.stepShake or 0) * math.sin(self.time * 54)
        eyeY += math.sin(self.walkBobPhase) * vBob + breathe - (self.landDip or 0) + sh * 0.016
        bobSwayX = math.cos(self.walkBobPhase * 0.5) * hSway + (self.stepShake or 0) * (self.stepShakeDir or 1) * 0.012 * math.cos(self.time * 47)
        pitch = clampN(pitch + math.sin(self.walkBobPhase) * pBob + math.sin(self.time * 3.4) * 0.005 * exhaust - (self.landDip or 0) * 0.35 + sh * 0.011, -PITCH_MAX, PITCH_MAX)
    elseif inWorld and self.hidden then
        local sh = (self.stepShake or 0) * math.sin(self.time * 54)
        eyeY += sh * 0.014
        bobSwayX = (self.stepShake or 0) * (self.stepShakeDir or 1) * 0.010 * math.cos(self.time * 47)
        pitch = clampN(pitch + sh * 0.009, -PITCH_MAX, PITCH_MAX)
    end
    local eye = v3(self.pos.x + math.cos(yaw) * bobSwayX, eyeY, self.pos.z - math.sin(yaw) * bobSwayX)
    if inWorld and not self.hidden then
        -- Collide camera position directly against walls/props/furniture + clamp vertically within room/stair bounds
        eye.x, eye.z = collide(self, eye.x, eye.z, CAM_R, eye.y)
        local floorBase = groundY(self, eye.x, eye.z, self.pos.y)
        local ceilTop = if COOP.inStairZone(self, eye.x, eye.z) or floorForY(eye.y) == 2 then FLOOR_H + WALLH else WALLH
        eye.y = clampN(eye.y, floorBase + 0.25, ceilTop - 0.25)
    end
    if self.phase == PHASE.play and hiddenSpot ~= nil and hiddenSpot.kind == "bench" and L3.hideBenchT < 1 then
        local s = L3.hideBenchT
        s = s * s * (3 - 2 * s)
        eye.x = lerp(L3.hideFromX, eye.x, s)
        eye.z = lerp(L3.hideFromZ, eye.z, s)
        eye.y = lerp(L3.hideFromY, eye.y, s) - math.sin(s * math.pi) * 0.08
    elseif self.phase == PHASE.play and not self.hidden and L3.leaveBenchT < 1 then
        local s = L3.leaveBenchT
        s = s * s * (3 - 2 * s)
        eye.x = lerp(L3.leaveFromX, eye.x, s)
        eye.z = lerp(L3.leaveFromZ, eye.z, s)
        eye.y = lerp(L3.leaveFromY, eye.y, s) - math.sin(s * math.pi) * 0.06
    end
    local mx, mz, mYaw = self.mpos.x, self.mpos.z, self.mheadYaw
    local scareFlash = 0
    if self.phase == PHASE.dead and self.deadT < 2.85 then
        -- First-person floor knockdown: watch creature dive onto you, then stare straight up as it bites your face
        local fallK = clampN(self.deadT / 0.28, 0, 1)
        local fallEase = fallK * fallK
        local panK = clampN((self.deadT - 0.18) / 0.36, 0, 1)
        local panEase = 1 - (1 - panK) * (1 - panK) * (1 - panK)
        local baseEyeY = eye.y
        local bounce = math.sin(clampN((self.deadT - 0.28) / 0.18, 0, 1) * math.pi) * 0.025
        eye.y = lerp(baseEyeY, self.pos.y + 0.06, fallEase) + bounce

        local fx, fz = math.sin(yaw), math.cos(yaw)
        local rx, rz = math.cos(yaw), -math.sin(yaw)
        local dist = lerp(math.min(1.56, self.scareDist), self.scareDist, panEase)
        local biteShift = lerp(-0.14, -0.44, panEase)
        mx = eye.x + fx * dist + rx * biteShift
        mz = eye.z + fz * dist + rz * biteShift
        mYaw = yaw + math.pi + lerp(0.06, 0.15, panEase)

        local impactDip = lerp(pitch, -0.16, fallEase)
        local biteShake = if self.deadT > 0.35 then 0.055 * math.sin(self.time * 47) else 0.026 * math.sin(self.time * 55)
        pitch = lerp(impactDip, 1.28, panEase) + biteShake
        yaw = yaw + 0.048 * math.cos(self.time * 53)
        local fadeOut = 1 - clampN((self.deadT - 2.35) / 0.50, 0, 1)
        scareFlash = math.max(0.28, 0.80 - self.deadT * 0.22) * fadeOut
    end
    local fwd, right, up = camBasis(yaw, pitch)

    local flash = self.flashOn and (inWorld or (self.phase == PHASE.menu and self.menuSub == "character"))
    local flicker = 1
    if flash then
        flicker = (0.9 + 0.1 * math.sin(self.time * 31) + 0.06 * math.sin(self.time * 7.1)) * COOP.batteryFlicker(self)
    end
    local eyeGlow = if self.phase == PHASE.dead then 2.2 else 1.0

    -- the per-frame uniform (layout matches the U struct in scene.wgsl):
    -- three vec3 slots (16 B) + two vec4 slots, written through Vector
    Vector.xyz(eye.x, eye.y, eye.z):writeVec4(uboStag, 0, self.brightness)
    Vector.xyz(fwd.x, fwd.y, fwd.z):writeVec4(uboStag, 16, 0)
    Vector.xyz(right.x, right.y, right.z):writeVec4(uboStag, 32, 0)
    Vector.xyz(up.x, up.y, up.z):writeVec4(uboStag, 48, 0)
    Vector.xyz(focal, w, h):writeVec4(uboStag, 64, self.time)
    Vector.xyz(if flash then 1 else 0, flicker, if self.signOn then 1 else 0):writeVec4(uboStag, 80, eyeGlow)
    for i = 1, 6 do
        local br = self.breakers[i]
        if br ~= nil then
            Vector.xyz(br.pos.x, br.pos.y + 0.35, br.pos.z):writeVec4(uboStag, 96 + (i - 1) * 16, if br.on then 1 else 0)
        else
            Vector.xyz(0, 0, 0):writeVec4(uboStag, 96 + (i - 1) * 16, 0)
        end
    end
    -- Slots 0..5 (192..272): 4 thrown active glowsticks + local held glowstick + nearest partner held glowstick
    for i = 1, 6 do
        local off = 192 + (i - 1) * 16
        if i <= 4 then
            local lg = self.liveGlows[i]
            if lg ~= nil and lg.life > 0 then
                local fade = clampN(lg.life / 3.0, 0, 1)
                Vector.xyz(lg.pos.x, lg.pos.y + 0.08, lg.pos.z):writeVec4(uboStag, off, fade)
            else
                Vector.xyz(0, 0, 0):writeVec4(uboStag, off, 0)
            end
        elseif i == 5 then
            if self.glowHolding and inWorld and not self.hidden then
                Vector.xyz(eye.x + fwd.x * 0.36 - right.x * 0.16 - up.x * 0.12,
                    eye.y + fwd.y * 0.36 - right.y * 0.16 - up.y * 0.12,
                    eye.z + fwd.z * 0.36 - right.z * 0.16 - up.z * 0.12):writeVec4(uboStag, off, 0.72)
            else
                Vector.xyz(0, 0, 0):writeVec4(uboStag, off, 0)
            end
        else
            local rg = if inWorld then COOP.bestRemoteGlow(self, eye) else nil
            if rg ~= nil then
                local rgf = camBasis(rg.smoothYaw, rg.smoothPitch)
                Vector.xyz(rg.smoothPos.x + rgf.x * 0.32, rg.smoothPos.y + 1.32, rg.smoothPos.z + rgf.z * 0.32):writeVec4(uboStag, off, 0.72)
            else
                Vector.xyz(0, 0, 0):writeVec4(uboStag, off, 0)
            end
        end
    end
    -- Flickering Level 3 wall security lights (288..336)
    for i = 1, 4 do
        local sl = self.secLights[i]
        local off = 288 + (i - 1) * 16
        if sl ~= nil then
            Vector.xyz(sl.pos.x, sl.pos.y, sl.pos.z):writeVec4(uboStag, off, sl.seed)
        else
            Vector.xyz(0, 0, 0):writeVec4(uboStag, off, 0)
        end
    end
    -- Floor 1 permanent dim emergency power + brief overload flicker on final breaker flip
    local f1EmAmt = 0
    if self.signOn then
        local surge = if (self.powerSurgeT or 0) > 0
            then (self.powerSurgeT / 2.2) * (0.65 + 0.90 * math.abs(math.sin(self.time * 43)))
            else 0
        f1EmAmt = 0.62 + surge
    end
    local rayFn: ((any, number, number, number, number, number, number, number) -> number)? = L3.rayDist3D
    local myHitDist = if flash and rayFn ~= nil
        then rayFn(self, eye.x, eye.y, eye.z, fwd.x, fwd.y, fwd.z, ATT_OUT + 1.0)
        else (ATT_OUT + 1.0)

    -- Nearest remote partner flashlight cone uniforms (352..384)
    local rf = if inWorld then COOP.bestRemoteFlash(self, eye) else nil
    local p2ShowFlash = rf ~= nil
    local p2EyeVec = if rf ~= nil then v3(rf.smoothPos.x, rf.smoothPos.y + 1.48, rf.smoothPos.z) else v3(0, 0, 0)
    local p2FwdVec = if rf ~= nil then camBasis(rf.smoothYaw, rf.smoothPitch) else v3(0, 0, 1)
    local p2FlickVal = 0.90 + 0.10 * math.sin(self.time * 27 + 1.1)
    local p2HitDist = if p2ShowFlash and rayFn ~= nil
        then rayFn(self, p2EyeVec.x, p2EyeVec.y, p2EyeVec.z, p2FwdVec.x, p2FwdVec.y, p2FwdVec.z, ATT_OUT + 1.0)
        else (ATT_OUT + 1.0)
    if p2ShowFlash then
        Vector.xyz(p2EyeVec.x, p2EyeVec.y, p2EyeVec.z):writeVec4(uboStag, 352, 1)
        Vector.xyz(p2FwdVec.x, p2FwdVec.y, p2FwdVec.z):writeVec4(uboStag, 368, p2FlickVal)
    else
        Vector.xyz(0, 0, 0):writeVec4(uboStag, 352, 0)
        Vector.xyz(0, 0, 1):writeVec4(uboStag, 368, 0)
    end
    Vector.xyz(f1EmAmt, p2HitDist, myHitDist):writeVec4(uboStag, 384, 0)
    HospMod.writeLightsUbo(self, uboStag, 400)

    -- Update 1 offscreen CCTV camera texture per frame when inside Hospital Wing (scene bindGroup stays free of CCTV targets)
    if self.phase == PHASE.play and bindGroup ~= nil then
        HospMod.stepCctvRender(self, function(gs: any, cx: number, cy: number, cz: number, cYaw: number, cPitch: number, _idx: number, camCanvas: any, camDepthView: any)
            local cfwd, cright, cup = camBasis(cYaw, cPitch)
            local cEye = v3(cx, cy, cz)
            local cW, cH = 256, 144
            local cFocal = (cH * 0.5) / math.tan(math.rad(68) * 0.5)
            gs.cctvRenderFloor4 = true
            Vector.xyz(cx, cy, cz):writeVec4(uboStag, 0, math.max(1.35, gs.brightness))
            Vector.xyz(cfwd.x, cfwd.y, cfwd.z):writeVec4(uboStag, 16, 0)
            Vector.xyz(cright.x, cright.y, cright.z):writeVec4(uboStag, 32, 0)
            Vector.xyz(cup.x, cup.y, cup.z):writeVec4(uboStag, 48, 0)
            Vector.xyz(cFocal, cW, cH):writeVec4(uboStag, 64, gs.time)
            Vector.xyz(0, 1, 0):writeVec4(uboStag, 80, 1.0)
            uboBuf:write(uboStag, 0, 0, UBO_SIZE)
            gs.vertO = 0
            gs.vertE = 0
            for _, b in gs.boxes do
                if L3.showFloor(gs, b.floor, b.z) and string.sub(b.tag, 1, 8) ~= "hospMonitor" then
                    addBoxFaces(gs, b, cEye, cfwd, cright, cup, cW, cH, cFocal, false, 1)
                end
            end
            if gs.vertO > 0 then vbufO:write(stageO, 0, 0, gs.vertO * VSTRIDE) end
            if gs.vertE > 0 then vbufE:write(stageE, 0, 0, gs.vertE * VSTRIDE) end
            local cPass = camCanvas:beginRenderPass({
                color = {{loadOp = 'clear', storeOp = 'store', clearColor = {0.02, 0.04, 0.04, 1}}},
                depthStencil = {view = camDepthView, depthLoadOp = 'clear', depthStoreOp = 'discard', depthClearValue = 1.0},
            })
            cPass:setViewport(0, 0, cW, cH)
            cPass:setBindGroup(0, bindGroup)
            cPass:setPipeline(pipeO)
            cPass:setVertexBuffer(0, vbufO)
            if gs.vertO > 0 then cPass:draw(gs.vertO) end
            if gs.pipeM ~= nil and gs.wraithVBuf ~= nil and gs.wraithIBuf ~= nil then
                for _, hm in gs.monsters do
                    if hm.bg ~= nil and not hm.hospNeutralized and hm.pos.y > 2.0 and HospMod.isHospZ(gs, hm.pos.z) then
                        if hm.hospKind == HospMod.KIND.limper and hm.limperBg ~= nil and hm.limperSkin ~= nil then
                            cPass:setPipeline(gs.pipeP)
                            cPass:setBindGroup(1, hm.limperBg)
                            cPass:setVertexBuffer(0, hm.limperSkin.vBuf)
                            cPass:setIndexBuffer(hm.limperSkin.fullIBuf, 'uint16')
                            cPass:drawIndexed(hm.limperSkin.fullIdxCount)
                        else
                            cPass:setPipeline(gs.pipeM)
                            cPass:setBindGroup(1, hm.bg)
                            cPass:setVertexBuffer(0, gs.wraithVBuf)
                            cPass:setIndexBuffer(gs.wraithIBuf, 'uint16')
                            cPass:drawIndexed(gs.wraithIdxCount)
                        end
                    end
                end
            end
            if gs.pipeP ~= nil and gs.playerBG ~= nil and gs.playerVBuf ~= nil and gs.playerIBuf ~= nil and gs.pos.y > 2.0 then
                cPass:setPipeline(gs.pipeP)
                cPass:setBindGroup(1, gs.playerBG)
                cPass:setVertexBuffer(0, gs.playerVBuf)
                cPass:setIndexBuffer(gs.playerIBuf, 'uint16')
                cPass:drawIndexed(gs.playerIdxCount)
            end
            if gs.pipeFX ~= nil and gs.vertE > 0 then
                cPass:setPipeline(pipeE)
                cPass:setVertexBuffer(0, vbufE)
                cPass:draw(gs.vertE)
            end
            cPass:finish()
            gs.cctvRenderFloor4 = false
        end)
        -- Restore main camera uniform after offscreen CCTV pass
        Vector.xyz(eye.x, eye.y, eye.z):writeVec4(uboStag, 0, self.brightness)
        Vector.xyz(fwd.x, fwd.y, fwd.z):writeVec4(uboStag, 16, 0)
        Vector.xyz(right.x, right.y, right.z):writeVec4(uboStag, 32, 0)
        Vector.xyz(up.x, up.y, up.z):writeVec4(uboStag, 48, 0)
        Vector.xyz(focal, w, h):writeVec4(uboStag, 64, self.time)
        Vector.xyz(if flash then 1 else 0, flicker, if self.signOn then 1 else 0):writeVec4(uboStag, 80, eyeGlow)
    end
    uboBuf:write(uboStag, 0, 0, UBO_SIZE)

    -- one fresh quad stream per frame (the depth buffer is cleared in the pass)
    self.vertO = 0
    self.vertE = 0
    self.vertCCTV = 0
    for _, b in self.boxes do
        if not L3.showFloor(self, b.floor, b.z) then
            continue
        end
        addBoxFaces(self, b, eye, fwd, right, up, w, h, focal, flash, flicker)
    end
    L3.emitRotBoxes(self, eye, fwd, right, up, w, h, focal, flash, flicker)
    if not (self.phase == PHASE.menu and self.menuSub ~= "character" and not COOP.inLobby(self)) then
        addWorldItems(self, eye, fwd, right, up, w, h, focal)
        HospMod.emitWorldExtras(self, eye, fwd, right, up, w, h, focal)
    end
    local usePlayerMesh = inWorld and not self.hidden
        and self.pipeP ~= nil and self.playerVBuf ~= nil and self.playerIBuf ~= nil and self.playerIdxCount > 0
    if usePlayerMesh and self.playerUbo ~= nil then
        local pSy, pCy = math.sin(yaw), math.cos(yaw)
        if self.downed and L3.playerDying ~= nil then
            local rx, ry, rz = Anim.sampleRootClamped(L3.playerDying, self.downT or 0)
            L3.playerRootY = ry
            Vector.xyz(eye.x + pCy * rx + pSy * rz, self.pos.y + ry, eye.z - pSy * rx + pCy * rz):writeVec4(self.playerUboStag, 0, 1.0)
            Vector.xyz(pSy, pCy, self.time):writeVec4(self.playerUboStag, 16, 0)
            if self.playerBones ~= nil then
                Anim.evalDyingPlayer(self.playerBones, self.playerWorld, self.playerSkin, self.playerUboStag,
                    L3.playerDying, self.downT or 0)
            end
            self.playerUbo:write(self.playerUboStag, 0, 0, WRAITH_UBO_SIZE)
        else
            local pRootY = 0
            if L3.playerWalk ~= nil and self.walkBobAmp > 0.01 then
                local _, ry = Anim.sampleRoot(L3.playerWalk, L3.playerWalkT)
                pRootY = ry * clampN(self.walkBobAmp, 0, 1)
            end
            L3.playerRootY = pRootY
            Vector.xyz(eye.x - pSy * 0.22, eye.y - 1.60 + pRootY, eye.z - pCy * 0.22):writeVec4(self.playerUboStag, 0, 1.0)
            Vector.xyz(pSy, pCy, self.time):writeVec4(self.playerUboStag, 16, 0)
            if self.playerBones ~= nil then
                Anim.evalPlayer(self.playerBones, self.playerWorld, self.playerSkin, self.playerUboStag,
                    L3.playerWalk :: AnimClip?, L3.playerWalkT, pitch, self.walkBobAmp, self.walkBobPhase)
            end
            self.playerUbo:write(self.playerUboStag, 0, 0, WRAITH_UBO_SIZE)
        end
    else
        L3.playerRootY = 0
    end
    if self.armsBG == nil and self.armsUbo ~= nil and self.playerImg ~= nil and self.playerImg.width > 0
        and self.wraithLayout ~= nil and self.wraithSampler ~= nil then
        self.armsBG = GPUBindGroup.new({
            layout = self.wraithLayout,
            ubos = {{slot = 0, buffer = self.armsUbo}},
            textures = {{slot = 1, view = self.playerImg:view()}},
            samplers = {{slot = 2, sampler = self.wraithSampler}},
        })
    end
    local benchHide = hiddenSpot ~= nil and hiddenSpot.kind == "bench"
    local showArms = inWorld and (not self.hidden or benchHide) and not self.downed
    local useArmsMesh = showArms
        and self.pipeP ~= nil and self.armsBG ~= nil and self.armsVBuf ~= nil and self.armsIBuf ~= nil
        and self.armsIdxCount > 0 and (self.flashRaise > 0.01 or self.itemRaise > 0.01
            or (self.actArmRaise or 0) > 0.01 or (self.grabT or 0) > 0.005 or (self.actLeftT or 0) > 0.005)
    if self.armsUbo ~= nil and showArms then
        Vector.xyz(eye.x, eye.y, eye.z):writeVec4(self.armsUboStag, 0, 1.0)
        Vector.xyz(0, 1, self.time):writeVec4(self.armsUboStag, 16, 0)
        if self.playerBones ~= nil then
            local aReach, aPush, aLift, aYaw, aPitch, aRoll = Anim.evalActionRightArm(self)
            local lReach, lPush, lLift, lYaw, lPitch, lRoll = Anim.evalActionLeftArm(self)
            Anim.evalFpsArms(self.playerBones, self.armsWorld, self.armsSkin, self.armsUboStag,
                self.flashRaise, self.itemRaise, self.walkBobAmp, self.walkBobPhase, fwd, right, up,
                aReach, aPush, aLift, aYaw, aPitch, aRoll,
                lReach, lPush, lLift, lYaw, lPitch, lRoll)
        end
        self.armsUbo:write(self.armsUboStag, 0, 0, WRAITH_UBO_SIZE)
    end
    addViewModel(self, eye, fwd, right, up, yaw)
    local drawRemotes: { any } = COOP.prepareRemoteMeshes(self, Anim, emitGripTransformed, WRAITH_UBO_SIZE, eye, fwd)
    CoopMod.populatePreviewAndTags(self, Anim, drawRemotes, WRAITH_UBO_SIZE, FOGD, eye, fwd, right, up, focal, w, h)
    local useWraithMesh = self.pipeM ~= nil and self.wraithVBuf ~= nil and self.wraithIBuf ~= nil and self.wraithIdxCount > 0
    if useWraithMesh and self.wraithImg ~= nil and self.wraithImg.width > 0
        and self.wraithLayout ~= nil and self.wraithSampler ~= nil then
        for idx, m in self.monsters do
            if m.bg == nil and m.ubo ~= nil then
                m.bg = GPUBindGroup.new({
                    layout = self.wraithLayout,
                    ubos = {{slot = 0, buffer = m.ubo}},
                    textures = {{slot = 1, view = self.wraithImg:view()}},
                    samplers = {{slot = 2, sampler = self.wraithSampler}},
                })
                if idx == 1 then self.wraithBG = m.bg end
            end
        end
    end
    if usePlayerMesh and self.playerBG == nil and self.playerImg ~= nil and self.playerImg.width > 0
        and self.wraithLayout ~= nil and self.playerUbo ~= nil and self.wraithSampler ~= nil then
        self.playerBG = GPUBindGroup.new({
            layout = self.wraithLayout,
            ubos = {{slot = 0, buffer = self.playerUbo}},
            textures = {{slot = 1, view = self.playerImg:view()}},
            samplers = {{slot = 2, sampler = self.wraithSampler}},
        })
    end
    if not useWraithMesh or self.wraithBG == nil then
        addMonsterFaces(self, eye, fwd, right, up, w, h, focal, flash, flicker)
    end

    if self.vertO > 0 then
        vbufO:write(stageO, 0, 0, self.vertO * VSTRIDE)
    end
    if self.vertE > 0 then
        vbufE:write(stageE, 0, 0, self.vertE * VSTRIDE)
    end
    local wraithScale = 1.52
    local drawMonsters: { Monster } = {}
    if useWraithMesh then
        local nowT = self.time
        local renderDt = clampN(nowT - (L3.prevDrawT or nowT), 0.001, 0.05)
        L3.prevDrawT = nowT
        local list: { Monster } = if self.phase == PHASE.dead then { self.monsters[self.killerIdx] or self.monsters[1] } else self.monsters
        local svPos, svState, svPhase, svHunch, svStride, svReach, svTilt, svFreq, svCrawl, svCT, svRT =
            self.mpos, self.mstate, self.animPhase, self.animHunch, self.animStride, self.animReach,
            self.animTilt, self.animFreq, self.animCrawl, self.crawlTime, self.runTime
        for idx, m in list do
            if m.ubo == nil then continue end
            local mFl = if HospMod.isHospZ(self, m.pos.z) and floorForY(m.pos.y) == 2 then 4 else floorForY(m.pos.y)
            if self.phase ~= PHASE.dead and (m.pos.y < -5.0 or not L3.showFloor(self, mFl, m.pos.z)) then
                continue
            end
            if m.hospNeutralized then
                local sy, cy = math.sin(m.headYaw), math.cos(m.headYaw)
                local isZombie = (m.hospKind == HospMod.KIND.limper)
                if isZombie and self.playerBones ~= nil then
                    ensureDocAssets(self)
                    local dm = self.docMonsters
                    local fallback = COOP.getSkinAsset(self, if (m.id % 2) == 0 then 2 else 4)
                    local sk = m.limperSkin or (if dm ~= nil and #dm >= 2 then dm[(m.id % 2) + 1] elseif dm ~= nil and dm[1] ~= nil then dm[1] else fallback)
                    if sk ~= nil and sk.img ~= nil and sk.img.width > 0 and m.limperBg == nil and self.wraithLayout ~= nil then
                        m.limperSkin = sk
                        m.limperBg = GPUBindGroup.new({
                            layout = self.wraithLayout,
                            ubos = {{ slot = 0, buffer = m.ubo }},
                            textures = {{ slot = 1, view = sk.img:view() }},
                            samplers = {{ slot = 2, sampler = self.wraithSampler }},
                        })
                    end
                    local endT = if L3.playerDying ~= nil then L3.playerDying.dur else 2.0
                    Anim.evalDyingPlayer(if sk then sk.bones else self.playerBones, m.world, m.skin, m.uboStag, L3.playerDying, endT)
                    local rx, ry, rz = 0, 0, 0
                    if L3.playerDying ~= nil then rx, ry, rz = Anim.sampleRootClamped(L3.playerDying, endT) end
                    Vector.xyz(m.pos.x + cy * rx + sy * rz, m.pos.y + ry, m.pos.z - sy * rx + cy * rz):writeVec4(m.uboStag, 0, 1.0)
                    Vector.xyz(sy, cy, self.time):writeVec4(m.uboStag, 16, if m.hospCured then 0.0 else 2.0)
                else
                    evalWraithSupine(self, m.uboStag, m.world, m.skin)
                    Vector.xyz(m.pos.x, m.pos.y + 0.11, m.pos.z):writeVec4(m.uboStag, 0, 1.38)
                    Vector.xyz(sy, cy, m.pale):writeVec4(m.uboStag, 16, 0)
                end
                m.ubo:write(m.uboStag, 0, 0, WRAITH_UBO_SIZE)
                drawMonsters[#drawMonsters + 1] = m
                continue
            end
            if m.hospKind == HospMod.KIND.limper and self.playerBones ~= nil then
                ensureDocAssets(self)
                local dm = self.docMonsters
                local fallback = COOP.getSkinAsset(self, if (m.id % 2) == 0 then 2 else 4)
                local sk = m.limperSkin or (if dm ~= nil and #dm >= 2 then dm[(m.id % 2) + 1] elseif dm ~= nil and dm[1] ~= nil then dm[1] else fallback)
                if sk ~= nil and sk.img ~= nil and sk.img.width > 0 and m.limperBg == nil and self.wraithLayout ~= nil then
                    m.limperSkin = sk
                    m.limperBg = GPUBindGroup.new({
                        layout = self.wraithLayout,
                        ubos = {{ slot = 0, buffer = m.ubo }},
                        textures = {{ slot = 1, view = sk.img:view() }},
                        samplers = {{ slot = 2, sampler = self.wraithSampler }},
                    })
                end
                local sy, cy = math.sin(m.headYaw), math.cos(m.headYaw)
                local isCrawl = m.hospKind == HospMod.KIND.crawler
                local useBones = if sk ~= nil then sk.bones else self.playerBones
                local ry = Anim.evalZombie(useBones, m.world, m.skin, m.uboStag,
                    self.zombieWalk or L3.playerWalk, self.zombieRun, self.zombieCrawl,
                    m.runTime, m.crawlTime, isCrawl, m.state ~= MSTATE.patrol, self.time)
                Vector.xyz(m.pos.x, m.pos.y + ry, m.pos.z):writeVec4(m.uboStag, 0, 1.02)
                Vector.xyz(sy, cy, self.time):writeVec4(m.uboStag, 16, 1.0)
                m.ubo:write(m.uboStag, 0, 0, WRAITH_UBO_SIZE)
                drawMonsters[#drawMonsters + 1] = m
                continue
            end
            L3.syncActiveMonster(self, m)
            self.activeMonHospKind = m.hospKind or 0
            self.activeMonFrozen = (m.hospKind == HospMod.KIND.stalker and (m.stalkerFrozen == true or (m.hospMoveSpeed or 0) < 0.15))
            self.activeMonBayWait = (m.hospBayWait == true)
            self.activeMonSpeed = m.hospMoveSpeed or 0
            local mpx = if self.phase == PHASE.dead then mx else m.pos.x
            local mpz = if self.phase == PHASE.dead then mz else m.pos.z
            local mpYaw = if self.phase == PHASE.dead then mYaw else m.headYaw
            local frozenStalker = self.activeMonFrozen == true
            local bayWait = self.activeMonBayWait == true
            local moving = self.phase == PHASE.play and m.state ~= MSTATE.search and m.state ~= MSTATE.peek and not frozenStalker and not bayWait
            local ph = m.animPhase
            local runShift, runBob = 0, 0
            local lxOff, lzOff = 0, 0
            local lClip = self.wraithLook
            if frozenStalker or bayWait then
                runShift, runBob = 0, -0.02
            elseif m.state == MSTATE.peek then
                if lClip ~= nil and self.wraithBones ~= nil and lClip.bones == #self.wraithBones then
                    local sxL, syL, szL = Anim.sampleRootClamped(lClip, clampN(1.1 + m.stateT * 1.4, 0, 4.4))
                    lxOff, runBob, lzOff = sxL, syL - 0.18, szL
                else
                    runBob = -0.21
                end
            elseif self.wraithRun ~= nil then
                runShift, runBob = Anim.sampleRoot(self.wraithRun, m.runTime)
            elseif moving and m.state == MSTATE.hunt then
                runBob = (-0.01 - 0.09 * math.cos(2 * ph)) / wraithScale
            end
            local crawlShift, crawlBob = 0, -0.45
            local activeCrawlClip = if m.hospKind == HospMod.KIND.crawler and self.wraithDragCrawl ~= nil
                then self.wraithDragCrawl
                else self.wraithCrawl
            if activeCrawlClip ~= nil then
                crawlShift, crawlBob = Anim.sampleRoot(activeCrawlClip, m.crawlTime)
            end
            local bob = lerp(runBob, crawlBob, m.animCrawl) * wraithScale
            local wyBase = if self.phase == PHASE.dead and self.deadT < 2.85 then self.pos.y else m.pos.y
            local bx, bz = 0, 0
            if self.phase == PHASE.dead then
                local bClip = self.wraithBite
                if bClip ~= nil and self.wraithBones ~= nil and bClip.bones == #self.wraithBones then
                    local bShiftX, bBob, bShiftZ = Anim.sampleRootClamped(bClip, 0.55 + self.deadT * 1.25)
                    bx = bShiftX * wraithScale
                    bob = bBob * wraithScale
                    bz = bShiftZ * wraithScale
                else
                    bob = -0.05
                end
            end
            local sy, cy = math.sin(mpYaw), math.cos(mpYaw)
            local rootFrame, ux, uy, uz, rvx, rvy, rvz = COOP.monsterPoseFrame(self, m, renderDt)
            local weightShift = if moving then lerp(runShift, crawlShift, m.animCrawl) * wraithScale else 0
            if rootFrame ~= nil then
                Vector.xyz(mpx + ux * bob + rvx * weightShift, wyBase + uy * bob + rvy * weightShift, mpz + uz * bob + rvz * weightShift):writeVec4(m.uboStag, 0, wraithScale)
                Vector.xyz(0, 1, m.pale):writeVec4(m.uboStag, 16, scareFlash)
            else
                local offX = if self.phase == PHASE.dead then (bx * cy + bz * sy)
                    elseif m.state == MSTATE.peek then ((lxOff * cy + lzOff * sy) * (1 - m.animCrawl) * wraithScale)
                    else (cy * weightShift)
                local offZ = if self.phase == PHASE.dead then (-bx * sy + bz * cy)
                    elseif m.state == MSTATE.peek then ((-lxOff * sy + lzOff * cy) * (1 - m.animCrawl) * wraithScale)
                    else (-sy * weightShift)
                Vector.xyz(mpx + offX, wyBase + bob, mpz + offZ):writeVec4(m.uboStag, 0, wraithScale)
                Vector.xyz(sy, cy, m.pale):writeVec4(m.uboStag, 16, scareFlash)
            end
            evalWraithPose(self, m.uboStag, m.world, m.skin, rootFrame)
            self.activeMonHospKind = 0
            self.activeMonFrozen = false
            self.activeMonBayWait = false
            self.activeMonSpeed = nil
            m.ubo:write(m.uboStag, 0, 0, WRAITH_UBO_SIZE)
            drawMonsters[#drawMonsters + 1] = m
        end
        self.mpos, self.mstate, self.animPhase, self.animHunch, self.animStride, self.animReach,
            self.animTilt, self.animFreq, self.animCrawl, self.crawlTime, self.runTime =
            svPos, svState, svPhase, svHunch, svStride, svReach, svTilt, svFreq, svCrawl, svCT, svRT
    end

    local pass = canvas:beginRenderPass({
        color = {{loadOp = 'clear', storeOp = 'store', clearColor = {0, 0, 0, 1}}},
        depthStencil = {view = depthView, depthLoadOp = 'clear', depthStoreOp = 'discard', depthClearValue = 1.0},
    })
    pass:setViewport(0, 0, w, h)
    pass:setBindGroup(0, bindGroup)
    pass:setPipeline(pipeO)
    pass:setVertexBuffer(0, vbufO)
    if self.vertO > 0 then
        pass:draw(self.vertO)
    end
    if useWraithMesh and self.pipeM ~= nil and self.wraithVBuf ~= nil and self.wraithIBuf ~= nil then
        for _, m in drawMonsters do
            if m.hospKind == HospMod.KIND.limper and m.limperBg ~= nil and m.limperSkin ~= nil and self.pipeP ~= nil then
                pass:setPipeline(self.pipeP)
                pass:setBindGroup(1, m.limperBg)
                pass:setVertexBuffer(0, m.limperSkin.vBuf)
                pass:setIndexBuffer(m.limperSkin.fullIBuf, 'uint16')
                pass:drawIndexed(m.limperSkin.fullIdxCount)
            elseif m.bg ~= nil then
                pass:setPipeline(self.pipeM)
                pass:setBindGroup(1, m.bg)
                pass:setVertexBuffer(0, self.wraithVBuf)
                pass:setIndexBuffer(self.wraithIBuf, 'uint16')
                pass:drawIndexed(self.wraithIdxCount)
            end
        end
    end
    HospMod.drawStaticBodies(self, pass)
    if usePlayerMesh and self.pipeP ~= nil and self.playerBG ~= nil and self.playerVBuf ~= nil and self.playerIBuf ~= nil then
        pass:setPipeline(self.pipeP)
        pass:setBindGroup(1, self.playerBG)
        pass:setVertexBuffer(0, self.playerVBuf)
        pass:setIndexBuffer(self.playerIBuf, 'uint16')
        pass:drawIndexed(self.playerIdxCount)
    end
    if useArmsMesh and self.pipeP ~= nil and self.armsBG ~= nil and self.armsVBuf ~= nil and self.armsIBuf ~= nil then
        pass:setPipeline(self.pipeP)
        pass:setBindGroup(1, self.armsBG)
        pass:setVertexBuffer(0, self.armsVBuf)
        pass:setIndexBuffer(self.armsIBuf, 'uint16')
        pass:drawIndexed(self.armsIdxCount)
    end
    if #drawRemotes > 0 and self.pipeP ~= nil then
        pass:setPipeline(self.pipeP)
        for _, rm in drawRemotes do
            pass:setVertexBuffer(0, rm.vBuf)
            pass:setIndexBuffer(rm.iBuf, 'uint16')
            pass:setBindGroup(1, rm.bg)
            pass:drawIndexed(rm.idxCount)
        end
    end
    pass:setPipeline(pipeE)
    pass:setVertexBuffer(0, vbufE)
    if self.vertE > 0 then
        pass:draw(self.vertE)
    end
    self.fxVerts = 0
    if self.pipeFX ~= nil and self.fxVBuf ~= nil and (self.phase == PHASE.play or self.phase == PHASE.paused) then
        CoopMod.emitSceneFX(self, eye, fwd, right, up, flash, flicker, myHitDist, p2ShowFlash, p2EyeVec, p2FwdVec, p2HitDist, p2FlickVal, f1EmAmt)
        if self.fxVerts > 0 then
            self.fxVBuf:write(self.fxStag, 0, 0, self.fxVerts * FX_STRIDE)
            pass:setPipeline(self.pipeFX)
            pass:setVertexBuffer(0, self.fxVBuf)
            pass:draw(self.fxVerts)
        end
    end
    if (self.vertCCTV or 0) > 0 and self.pipeCCTV ~= nil and self.vbufCCTV ~= nil and self.cctvUboBG ~= nil and self.cctvImgBG ~= nil then
        self.vbufCCTV:write(self.stageCCTV, 0, 0, self.vertCCTV * VSTRIDE)
        pass:setPipeline(self.pipeCCTV)
        pass:setBindGroup(0, self.cctvUboBG)
        pass:setBindGroup(1, self.cctvImgBG)
        pass:setVertexBuffer(0, self.vbufCCTV)
        pass:draw(self.vertCCTV)
    end
    pass:finish()
    renderer:drawImage(canvas.image, imgSampler, 'srcOver', 1)
end

-- ---------------------------------------------------------------------------
-- construction + reset
-- ---------------------------------------------------------------------------

function ensureDocAssets(self: any)
    if self.docMonsters ~= nil then
        return
    end
    local ctx = self.context
    local skelFn = self.loadWraithSkelFn
    self.docMonsters = {}
    if ctx == nil or skelFn == nil then
        return
    end
    for di, pre in { "docf", "docm" } do
        local dv = ctx:blob(pre .. "Verts")
        local dsk = ctx:blob(pre .. "Skel")
        local dfi = ctx:blob(pre .. "Idx")
        local dimg = ctx:image(pre .. "Albedo")
        if dv ~= nil and dsk ~= nil and dfi ~= nil and dimg ~= nil then
            local cnt = math.floor(dfi.size / 2)
            if (cnt % 3) ~= 0 then cnt -= (cnt % 3) end
            self.docMonsters[di] = {
                vBuf = GPUBuffer.new({size = dv.size, usage = 'vertex', data = dv.data, immutable = true}),
                fullIBuf = GPUBuffer.new({size = dfi.size, usage = 'index', data = dfi.data, immutable = true}),
                fullIdxCount = cnt,
                bones = skelFn(dsk.data),
                img = dimg,
            }
        end
    end
    local zw = ctx:blob("zombieWalk")
    if zw ~= nil then self.zombieWalk = Anim.loadClip(zw.data) end
    local zr = ctx:blob("zombieRun")
    if zr ~= nil then self.zombieRun = Anim.loadClip(zr.data) end
    local zc = ctx:blob("zombieCrawl")
    if zc ~= nil then self.zombieCrawl = Anim.loadClip(zc.data) end
end

-- ---------------------------------------------------------------------------
-- the GPU scene: the canvas, the real hardware depth buffer, the vertex
-- buffers, the per-frame uniform, and the two pipelines from scene.wgsl
-- ---------------------------------------------------------------------------

local function buildGpu(self: any, context: Context): boolean
    local shader = context:shader("scene")
    if shader == nil then
        print("scene.wgsl shader asset missing; the GPU scene is disabled")
        return false
    end
    if self.canvas ~= nil then
        return true  -- already built (resize() rebuilds the frame-sized bits)
    end
    local w = math.floor(self.size.x)
    local h = math.floor(self.size.y)
    if w < 32 or h < 32 then
        w, h = 1280, 720
    end
    local canvas = context:gpuCanvas({width = w, height = h})
    if canvas == nil then
        print("gpuCanvas unavailable on this host; the GPU scene is disabled")
        return false
    end
    local depth = GPUTexture.new({width = w, height = h, format = 'depth32float', renderTarget = true})
    local depthView = depth:view()
    local vbufO = GPUBuffer.new({size = VERT_MAX_O * VSTRIDE, usage = 'vertex', data = self.stageO})
    local vbufE = GPUBuffer.new({size = VERT_MAX_E * VSTRIDE, usage = 'vertex', data = self.stageE})
    local uboBuf = GPUBuffer.new({size = UBO_SIZE, usage = 'uniform', data = self.uboStag})
    -- one shared camera / light group, so both pipelines take one bind group
    local layout = GPUBindGroupLayout.new({shader = shader, groupIndex = 0})
    local pSamp = GPUSampler.new({min = 'linear', mag = 'linear', mipmap = 'nearest', wrapU = 'repeat', wrapV = 'repeat'})
    local pAlb = context:image("puddleAlbedo")
    local pNrm = context:image("puddleNormal")
    local pRgh = context:image("puddleRough")
    local mAlb = context:image("medAtlas")
    local dummyTex = GPUTexture.new({width = 1, height = 1, format = 'rgba8unorm'})
    local dummyView = dummyTex:view()
    self.sceneLayout = layout
    self.puddleSamp = pSamp
    self.puddleAlb = pAlb
    self.puddleNrm = pNrm
    self.puddleRgh = pRgh
    self.medAlb = mAlb
    local pReady = pAlb ~= nil and pNrm ~= nil and pRgh ~= nil and pAlb.width > 0 and pNrm.width > 0 and pRgh.width > 0
    local mReady = mAlb ~= nil and mAlb.width > 0
    self.puddleBound = pReady
    self.medBound = mReady
    local cctvTargets: { any } = {}
    for ci = 1, 4 do
        local cCanv = context:gpuCanvas({ width = 256, height = 144 })
        local cDep = GPUTexture.new({ width = 256, height = 144, format = 'depth32float', renderTarget = true })
        if cCanv ~= nil and cDep ~= nil then
            cctvTargets[ci] = { canvas = cCanv, depthTex = cDep, depthView = cDep:view() }
        end
    end
    self.cctvTargets = cctvTargets
    self.dummyView = dummyView
    local v5 = if cctvTargets[1] then cctvTargets[1].canvas:colorView() else dummyView
    local v6 = if cctvTargets[2] then cctvTargets[2].canvas:colorView() else dummyView
    local v7 = if cctvTargets[3] then cctvTargets[3].canvas:colorView() else dummyView
    local v8 = if cctvTargets[4] then cctvTargets[4].canvas:colorView() else dummyView
    local bindGroup = GPUBindGroup.new({
        layout = layout,
        ubos = {{slot = 0, buffer = uboBuf}},
        textures = {
            {slot = 1, view = if pReady and pAlb ~= nil then pAlb:view() else dummyView},
            {slot = 2, view = if pReady and pNrm ~= nil then pNrm:view() else dummyView},
            {slot = 3, view = if pReady and pRgh ~= nil then pRgh:view() else dummyView},
            {slot = 5, view = if mReady and mAlb ~= nil then mAlb:view() else dummyView},
        },
        samplers = {{slot = 4, sampler = pSamp}},
    })
    local vlayout: VertexBufferLayout = {
        stride = VSTRIDE,
        attributes = ({
            {format = 'float32x4', slot = 0},
            {format = 'float32x4', slot = 1, offset = 16},
            {format = 'float32x4', slot = 2, offset = 32},
        } :: { VertexAttribute }),
    }
    local fmt = canvas.format
    local cctvShader = context:shader("cctv")
    if cctvShader ~= nil then
        local cLayout0 = GPUBindGroupLayout.new({shader = cctvShader, groupIndex = 0})
        local cLayout1 = GPUBindGroupLayout.new({shader = cctvShader, groupIndex = 1})
        self.vbufCCTV = GPUBuffer.new({size = 64 * VSTRIDE, usage = 'vertex', data = self.stageCCTV})
        self.cctvUboBG = GPUBindGroup.new({
            layout = cLayout0,
            ubos = {{slot = 0, buffer = uboBuf}},
        })
        self.cctvImgBG = GPUBindGroup.new({
            layout = cLayout1,
            textures = {
                {slot = 0, view = v5},
                {slot = 1, view = v6},
                {slot = 2, view = v7},
                {slot = 3, view = v8},
            },
            samplers = {{slot = 4, sampler = pSamp}},
        })
        self.pipeCCTV = GPUPipeline.new({
            vertex = {module = cctvShader, entryPoint = 'vsCctv'},
            fragment = {module = cctvShader, entryPoint = 'fsCctv'},
            vertexLayout = {vlayout},
            bindGroupLayouts = {cLayout0, cLayout1},
            colorTargets = {{format = fmt}},
            depthStencil = {format = 'depth32float', compare = 'less', write = true},
            cullMode = 'none',
            topology = 'triangle-list',
        })
    end
    local pipeO = GPUPipeline.new({
        vertex = {module = shader, entryPoint = 'vs'},
        fragment = {module = shader, entryPoint = 'fsO'},
        vertexLayout = {vlayout},
        bindGroupLayouts = {layout},
        colorTargets = {{format = fmt}},
        depthStencil = {format = 'depth32float', compare = 'less', write = true},
        cullMode = 'none',
        topology = 'triangle-list',
    })
    local pipeE = GPUPipeline.new({
        vertex = {module = shader, entryPoint = 'vs'},
        fragment = {module = shader, entryPoint = 'fsE'},
        vertexLayout = {vlayout},
        bindGroupLayouts = {layout},
        colorTargets = {{format = fmt, blend = {
            srcColor = 'one', dstColor = 'one', srcAlpha = 'one', dstAlpha = 'one',
            colorOp = 'add', alphaOp = 'add'}}},
        depthStencil = {format = 'depth32float', compare = 'less', write = false},
        cullMode = 'none',
        topology = 'triangle-list',
    })
    local fxVLayout: VertexBufferLayout = {
        stride = FX_STRIDE,
        attributes = ({
            {format = 'float32x4', slot = 0},
            {format = 'float32x4', slot = 1, offset = 16},
        } :: { VertexAttribute }),
    }
    local pipeFX = GPUPipeline.new({
        vertex = {module = shader, entryPoint = 'vsFX'},
        fragment = {module = shader, entryPoint = 'fsFX'},
        vertexLayout = {fxVLayout},
        bindGroupLayouts = {layout},
        colorTargets = {{format = fmt, blend = {
            srcColor = 'src-alpha', dstColor = 'one', srcAlpha = 'one', dstAlpha = 'one',
            colorOp = 'add', alphaOp = 'add'}}},
        depthStencil = {format = 'depth32float', compare = 'less', write = false},
        cullMode = 'none',
        topology = 'triangle-list',
    })
    self.canvas = canvas
    self.depthTex = depth
    self.depthView = depthView
    self.vbufO = vbufO
    self.vbufE = vbufE
    self.fxVBuf = GPUBuffer.new({size = FX_MAX_VERTS * FX_STRIDE, usage = 'vertex', data = self.fxStag})
    self.uboBuf = uboBuf
    self.bindGroup = bindGroup
    self.pipeO = pipeO
    self.pipeE = pipeE
    self.pipeFX = pipeFX

    local wVerts = context:blob("wraithVerts")
    local wIdx = context:blob("wraithIdx")
    local wSkel = context:blob("wraithSkel")
    local wImg = context:image("wraithAlbedo")
    if wVerts ~= nil and wIdx ~= nil and wSkel ~= nil and wImg ~= nil then
        local wLayout = GPUBindGroupLayout.new({shader = shader, groupIndex = 1})
        local wVLayout: VertexBufferLayout = {
            stride = 64,
            attributes = ({
                {format = 'float32x4', slot = 0},
                {format = 'float32x4', slot = 1, offset = 16},
                {format = 'float32x4', slot = 2, offset = 32},
                {format = 'float32x4', slot = 3, offset = 48},
            } :: { VertexAttribute }),
        }
        local pipeM = GPUPipeline.new({
            vertex = {module = shader, entryPoint = 'vsM'},
            fragment = {module = shader, entryPoint = 'fsM'},
            vertexLayout = {wVLayout},
            bindGroupLayouts = {layout, wLayout},
            colorTargets = {{format = fmt}},
            depthStencil = {format = 'depth32float', compare = 'less', write = true},
            cullMode = 'none',
            topology = 'triangle-list',
        })
        self.pipeM = pipeM
        self.wraithLayout = wLayout
        self.wraithVBuf = GPUBuffer.new({size = wVerts.size, usage = 'vertex', data = wVerts.data, immutable = true})
        self.wraithIBuf = GPUBuffer.new({size = wIdx.size, usage = 'index', data = wIdx.data, immutable = true})
        self.wraithIdxCount = math.floor(wIdx.size / 2)
        if (self.wraithIdxCount % 3) ~= 0 then
            self.wraithIdxCount -= (self.wraithIdxCount % 3)
        end
        local bones, world, skin = loadWraithSkel(wSkel.data)
        self.wraithBones = bones
        self.wraithWorld = world
        self.wraithSkin = skin
        local wCrawl = context:blob("wraithCrawl")
        if wCrawl ~= nil then
            self.wraithCrawl = Anim.loadClip(wCrawl.data)
        end
        local wDragCrawl = context:blob("wraithDragCrawl")
        if wDragCrawl ~= nil then
            self.wraithDragCrawl = Anim.loadClip(wDragCrawl.data)
        end
        local wRun = context:blob("wraithRun")
        if wRun ~= nil then
            self.wraithRun = Anim.loadClip(wRun.data)
        end
        local wBite = context:blob("wraithBite")
        if wBite ~= nil then
            self.wraithBite = Anim.loadClip(wBite.data)
        end
        local wLook = context:blob("wraithLook")
        if wLook ~= nil then
            self.wraithLook = Anim.loadClip(wLook.data)
        end
        local wSamp = GPUSampler.new({min = 'linear', mag = 'linear', mipmap = 'nearest', wrapU = 'repeat', wrapV = 'repeat'})
        self.wraithImg = wImg
        self.wraithSampler = wSamp
        for idx, m in self.monsters do
            if #m.world ~= #bones then
                m.world = {}
                m.skin = {}
                for bi = 1, #bones do
                    m.world[bi] = Mat4.identity()
                    m.skin[bi] = Mat4.identity()
                end
            end
            evalWraithPose(self, m.uboStag, m.world, m.skin)
            local mUbo = GPUBuffer.new({size = WRAITH_UBO_SIZE, usage = 'uniform', data = m.uboStag})
            m.ubo = mUbo
            if wImg.width > 0 then
                m.bg = GPUBindGroup.new({
                    layout = wLayout,
                    ubos = {{slot = 0, buffer = mUbo}},
                    textures = {{slot = 1, view = wImg:view()}},
                    samplers = {{slot = 2, sampler = wSamp}},
                })
            end
            if idx == 1 then
                self.wraithUbo = mUbo
                self.wraithBG = m.bg
            end
        end
        local sVLayout: VertexBufferLayout = {
            stride = 32,
            attributes = ({
                {format = 'float32x4', slot = 0},
                {format = 'float32x4', slot = 1, offset = 16},
            } :: { VertexAttribute }),
        }
        self.pipeS = GPUPipeline.new({
            vertex = {module = shader, entryPoint = 'vsS'},
            fragment = {module = shader, entryPoint = 'fsS'},
            vertexLayout = {sVLayout},
            bindGroupLayouts = {layout},
            colorTargets = {{format = fmt, blend = {
                srcColor = 'src-alpha', dstColor = 'one-minus-src-alpha',
                srcAlpha = 'one', dstAlpha = 'one-minus-src-alpha',
                colorOp = 'add', alphaOp = 'add'}}},
            depthStencil = {format = 'depth32float', compare = 'less', write = false},
            cullMode = 'none',
            topology = 'triangle-strip',
        })
        self.shroudVBuf = GPUBuffer.new({size = 128, usage = 'vertex', data = self.shroudStag})

        local pVerts = context:blob("playerVerts")
        local pIdx = context:blob("playerIdx")
        local pSkel = context:blob("playerSkel")
        local pImg = context:image("playerAlbedo")
        if pVerts ~= nil and pIdx ~= nil and pSkel ~= nil and pImg ~= nil then
            self.pipeP = GPUPipeline.new({
                vertex = {module = shader, entryPoint = 'vsM'},
                fragment = {module = shader, entryPoint = 'fsP'},
                vertexLayout = {wVLayout},
                bindGroupLayouts = {layout, wLayout},
                colorTargets = {{format = fmt}},
                depthStencil = {format = 'depth32float', compare = 'less', write = true},
                cullMode = 'none',
                topology = 'triangle-list',
            })
            self.playerVBuf = GPUBuffer.new({size = pVerts.size, usage = 'vertex', data = pVerts.data, immutable = true})
            self.playerIBuf = GPUBuffer.new({size = pIdx.size, usage = 'index', data = pIdx.data, immutable = true})
            self.playerIdxCount = math.floor(pIdx.size / 2)
            if (self.playerIdxCount % 3) ~= 0 then
                self.playerIdxCount -= (self.playerIdxCount % 3)
            end
            local pBones, pWorld, pSkin = loadWraithSkel(pSkel.data)
            self.playerBones = pBones
            self.playerWorld = pWorld
            self.playerSkin = pSkin
            local pWalk = context:blob("playerWalk")
            if pWalk ~= nil then
                L3.playerWalk = Anim.loadClip(pWalk.data)
            end
            local pDying = context:blob("playerDying")
            if pDying ~= nil then
                L3.playerDying = Anim.loadClip(pDying.data)
            end
            Anim.evalPlayer(pBones, pWorld, pSkin, self.playerUboStag, L3.playerWalk :: AnimClip?, L3.playerWalkT, 0, 0, 0)
            local pUbo = GPUBuffer.new({size = WRAITH_UBO_SIZE, usage = 'uniform', data = self.playerUboStag})
            self.playerUbo = pUbo
            self.playerImg = pImg
            if pImg.width > 0 then
                self.playerBG = GPUBindGroup.new({
                    layout = wLayout,
                    ubos = {{slot = 0, buffer = pUbo}},
                    textures = {{slot = 1, view = pImg:view()}},
                    samplers = {{slot = 2, sampler = wSamp}},
                })
            end
            local paVerts = context:blob("playerArmsVerts")
            local paIdx = context:blob("playerArmsIdx")
            if paVerts ~= nil and paIdx ~= nil then
                self.armsVBuf = GPUBuffer.new({size = paVerts.size, usage = 'vertex', data = paVerts.data, immutable = true})
                self.armsIBuf = GPUBuffer.new({size = paIdx.size, usage = 'index', data = paIdx.data, immutable = true})
                local ac = math.floor(paIdx.size / 2)
                if (ac % 3) ~= 0 then
                    ac -= (ac % 3)
                end
                self.armsIdxCount = ac
                self.armsWorld = {}
                self.armsSkin = {}
                for bi = 1, #pBones do
                    self.armsWorld[bi] = Mat4.identity()
                    self.armsSkin[bi] = Mat4.identity()
                end
                Anim.evalFpsArms(pBones, self.armsWorld, self.armsSkin, self.armsUboStag, 0, 0, 0, 0, v3(0, 0, 1), v3(1, 0, 0), v3(0, 1, 0))
                local paUbo = GPUBuffer.new({size = WRAITH_UBO_SIZE, usage = 'uniform', data = self.armsUboStag})
                self.armsUbo = paUbo
                if pImg.width > 0 then
                    self.armsBG = GPUBindGroup.new({
                        layout = wLayout,
                        ubos = {{slot = 0, buffer = paUbo}},
                        textures = {{slot = 1, view = pImg:view()}},
                        samplers = {{slot = 2, sampler = wSamp}},
                    })
                end
            end
            local pfVerts = context:blob("playerFullVerts")
            local pfIdx = context:blob("playerFullIdx")
            if pfVerts ~= nil and pfIdx ~= nil then
                self.partnerVBuf = GPUBuffer.new({size = pfVerts.size, usage = 'vertex', data = pfVerts.data, immutable = true})
                self.partnerIBuf = GPUBuffer.new({size = pfIdx.size, usage = 'index', data = pfIdx.data, immutable = true})
                local fc = math.floor(pfIdx.size / 2)
                if (fc % 3) ~= 0 then
                    fc -= (fc % 3)
                end
                self.partnerIdxCount = fc
                self.partnerWorld = {}
                self.partnerSkin = {}
                for bi = 1, #pBones do
                    self.partnerWorld[bi] = Mat4.identity()
                    self.partnerSkin[bi] = Mat4.identity()
                end
                Anim.evalRemotePlayer(pBones, self.partnerWorld, self.partnerSkin, self.partnerUboStag,
                    L3.playerWalk :: AnimClip?, 0, 0, 0, 0, 0, 0)
                local ptUbo = GPUBuffer.new({size = WRAITH_UBO_SIZE, usage = 'uniform', data = self.partnerUboStag})
                self.partnerUbo = ptUbo
                if pImg.width > 0 then
                    self.partnerBG = GPUBindGroup.new({
                        layout = wLayout,
                        ubos = {{slot = 0, buffer = ptUbo}},
                        textures = {{slot = 1, view = pImg:view()}},
                        samplers = {{slot = 2, sampler = wSamp}},
                    })
                end
            end
            CoopMod.initSkins(self, context, loadWraithSkel, pBones, pImg)
            self.loadWraithSkelFn = loadWraithSkel
        end
    end
    local compBlob = context:blob("computerMesh")
    if compBlob ~= nil then
        COOP.loadComputerMesh(compBlob.data)
    end
    for _, mp in {
        { "med_stretcher", "medStretcher" },
        { "med_mri",       "medMri" },
        { "med_drip",      "medDrip" },
        { "med_vitals1",   "medVitals1" },
        { "med_vitals2",   "medVitals2" },
        { "med_tower",     "medTower" },
    } do
        local mb = context:blob(mp[2])
        if mb ~= nil then
            HospMod.loadPropMesh(mp[1], mb.data)
        end
    end

    self.imgSampler = ImageSampler('clamp', 'clamp', 'bilinear')
    print(("GPU scene ready: %dx%d canvas, near 0.05m far %.0fm"):format(w, h, FARP))
    return true
end

local function newGame(): Game
    return {
        context = nil, font = nil,
        size = Vector.xy(1280, 720), scale = 1, time = 0,
        phase = PHASE.menu, deadT = 0, scareDist = 1.64, wonT = 0, winTime = 0, pauseT = 0,
        pos = v3(4.5, 0, 13.5), yaw = 0, pitch = 0, vel = v3(0, 0, 0),
        stamina = 100, sprinting = false, flashOn = false, hidden = false, hiddenSlot = -1, seenEntering = false,
        noiseLevel = 0, lightExposure = 0, lightPos = v3(4.5, 0, 13.5),
        walkBobPhase = 0, walkBobAmp = 0,
        mpos = v3(37.5, 0, 7.5), mstate = MSTATE.patrol, mtarget = v3(31.5, 0, 7.5),
        mheadYaw = 0, mstateT = 0, mlistenT = 0, mSwirlT = 0, mangle = 0, mStuckT = 0,
        mProgPos = v3(37.5, 0, 7.5), mNoProgT = 0, mStepPhase = 0,
        boxes = {}, modProps = {}, modStrokes = {}, modTints = {},
        modMechanics = { walkSpeedMultiplier = 1, sprintSpeedMultiplier = 1, monsterSpeedMultiplier = 1 },
        installedMods = {}, modManagerError = "", modPage = 0,
        grid = {}, navBlocked = {}, navGate = {}, waypoints = {}, waypoints2 = {}, waypoints3 = {},
        rotBoxes = {}, drySpots = {}, keycards = {}, glowPickups = {}, liveGlows = {}, secLights = {}, pipeLeaks = {},
        monsters = {
            L3.makeMonster(1, 0.0, 37.5, 0, 7.5, 31.5, 7.5),
            L3.makeMonster(2, 1.0, 37.5, FLOOR_H, 43.5, 37.5, 36.0),
        },
        killerIdx = 1, deathVictim = 0, downed = false, downT = 0, reviveGraceT = 0, keycardsHeld = 0, glowSticks = 0, glowHolding = false,
        walkSplashT = 0.25, suppressLeftClick = false,
        breakers = {}, hazards = {}, closets = {},
        items = {}, intDoors = {}, heldItem = 0,
        puz = {
            fuseCoverOpen = false, fuseInserted = false, workshopUnlocked = false,
            closetOpen = false, safeOpen = false,
            escapeChainCut = false, escapePlanksRemoved = false, deadboltUnlocked = false, escapeOpen = false,
            l3VentOpen = false, l3CageOpen = false, l3UtilityOpen = false, l3HatchOpen = false, l3ExitOpen = false,
            swStairDone = false, swEscapeDone = false,
        },
        doorOpen = false, doorUnlocked = false, breakersOn = 0, signOn = false,
        powerSurgeT = 0, grabT = 0, grabDur = 0.24, actLeftKind = "", actLeftT = 0, actLeftDur = 0.36,
        landDip = 0, landVel = 0, prevGroundY = 0, wasSprinting = false, stepShake = 0, stepShakeDir = 1,
        checkpointLevel = 1, cpDoorOpen = false, cpNoticeT = 0,
        coopMode = false, builtCoopMap = false, cfg = COOP.makeCfg(false),
        lobbySub = "root", joinInput = "", netRole = "", netRoom = "", netStatus = "offline",
        netSeqOut = 0, netSeqIn = 0, netSendAcc = 0, netWarnT = 0, netWarnText = "",
        partner = COOP.emptyPartner(),
        swStair = { 0, 0 }, swEscape = { 0, 0 }, swExit = { 0, 0 },
        guestActSeq = 0, guestDropSeq = 0, guestThrowSeq = 0, guestThrowVel = v3(0, 0, 0),
        lastGuestActSeq = 0, lastGuestDropSeq = 0, lastGuestThrowSeq = 0,
        lastSfxSeq = 0, txSfxSeq = 0, txSfxName = "", txSfxX = 0, txSfxY = 0, txSfxZ = 0, txSfxRad = 12, txSfxVol = 0,
        keys = {},
        canvas = nil, depthTex = nil, depthView = nil,
        vbufO = nil, vbufE = nil, uboBuf = nil, bindGroup = nil,
        sceneLayout = nil, puddleSamp = nil, puddleAlb = nil, puddleNrm = nil, puddleRgh = nil, puddleBound = false, medAlb = nil, medBound = false,
        pipeO = nil, pipeE = nil, pipeM = nil, pipeS = nil, pipeFX = nil,
        fxVBuf = nil, fxStag = buffer.create(FX_MAX_VERTS * FX_STRIDE), fxVerts = 0,
        shroudVBuf = nil, shroudStag = buffer.create(128),
        wraithVBuf = nil, wraithIBuf = nil, wraithIdxCount = 0,
        wraithUbo = nil, wraithUboStag = buffer.create(WRAITH_UBO_SIZE),
        wraithLayout = nil, wraithBG = nil, wraithImg = nil, wraithSampler = nil,
        wraithBones = nil, wraithWorld = {}, wraithSkin = {},
        wraithCrawl = nil, wraithDragCrawl = nil, wraithRun = nil, wraithBite = nil, wraithLook = nil, crawlTime = 0, runTime = 0,
        pipeP = nil, playerVBuf = nil, playerIBuf = nil, playerIdxCount = 0,
        playerUbo = nil, playerUboStag = buffer.create(WRAITH_UBO_SIZE),
        playerBG = nil, playerImg = nil,
        playerBones = nil, playerWorld = {}, playerSkin = {},
        armsVBuf = nil, armsIBuf = nil, armsIdxCount = 0,
        armsUbo = nil, armsUboStag = buffer.create(WRAITH_UBO_SIZE),
        armsBG = nil, armsWorld = {}, armsSkin = {},
        partnerVBuf = nil, partnerIBuf = nil, partnerIdxCount = 0,
        partnerUbo = nil, partnerUboStag = buffer.create(WRAITH_UBO_SIZE),
        partnerBG = nil, partnerWorld = {}, partnerSkin = {},
        devMode = false, tDev = Text.new(), hideDoorT = 0, menuHoverId = "", hoverX = -1, hoverY = -1,
        flashRaise = 0, itemRaise = 0,
        viewMeshes = buildViewMeshes(),
        animPhase = 0, animHunch = 0.52, animStride = 0.58, animReach = 1.48, animTilt = 0.16, animFreq = 5.4, animCrawl = 1.0,
        imgSampler = nil,
        stageO = buffer.create(VERT_MAX_O * VSTRIDE),
        stageE = buffer.create(VERT_MAX_E * VSTRIDE),
        uboStag = buffer.create(UBO_SIZE),
        vertO = 0, vertE = 0, turnVel = 0, pitchVel = 0,
        darkPaint = Paint.with({ color = Color.rgb(0, 0, 0), style = 'fill' }),
        hum = newVoice(1), breath = newVoice(1), heartbeat = newVoice(1),
        sprint = newVoice(1), playerBreath = newVoice(1), stepPatrol = newVoice(1), stepFast = newVoice(1),
        tension = newVoice(1),
        patrolSrc = nil, patrolSnd = nil, patrolVol = 0, patrolDelay = 0, patrolOutT = 0,
        ambientT = 8.0,
        tBreakers = {}, tEscapeLocks = {}, tPrompt = {},
        tDynPrompt = Text.new(), tDynPromptKey = "",
        tHandText = Text.new(), tHandKey = "", tDropHint = Text.new(),
        tKeycardText = Text.new(), tKeycardKey = "",
        tGlowText = Text.new(), tGlowKey = "",
        tMenu = {}, tDeath = {}, tWin = {}, tPause = {}, tFlick = Text.new(),
        tCpNotice = Text.new(), tCpDeath = {},
        vign = Paint.with({ color = Color.rgb(0, 0, 0), style = 'fill' }),
        vign2 = Paint.with({ color = Color.rgb(0, 0, 0), style = 'fill' }),
        slatPaint = Paint.with({ color = Color.rgb(0, 0, 0), style = 'fill' }),
        barBg = Paint.with({ color = Color.rgb(40, 40, 40), style = 'fill' }),
        barFg = Paint.with({ color = Color.rgb(190, 180, 150), style = 'fill' }),
        dotPaint = Paint.with({ color = Color.rgb(160, 158, 150), style = 'fill' }),
        rect = Path.new(), oval = Path.new(), faceBody = Path.new(), faceEyes = Path.new(), faceMouth = Path.new(),
        overlay = Paint.with({ color = Color.rgb(0, 0, 0), style = 'fill' }),
        poolRect = Path.new(), slatPath = Path.new(), dimRect = Path.new(), crossRect = Path.new(),
        barBgRect = Path.new(), barFgRect = Path.new(), vignRect = Path.new(), vign2Rect = Path.new(), blackRect = Path.new(),
        lastPointerX = nil, lastPointerY = nil,
        sensMult = 1.0, masterVol = 1.0, brightness = 1.0, invertY = false, nightmare = false,
        menuSub = "main", pauseSub = "main", dragSlider = "",
        noisePulseT = 0, noisePulseAmt = 0, crossNoise = 0, crossAlert = 0,
        actKind = "", actDur = 0, actT = 0, actSub = 0, actStepDone = 0, actFired = false,
        actPos = v3(0, 0, 0), actArmRaise = 0, fuseScrewMask = 15, ventScrewMask = 15, atmoSubT = 5.0,
        vmPhase = nil, vmMonster = nil, vmBreakers = nil, vmStamina = nil, vmFlash = nil,
        vmHidden = nil, vmMdist = nil, vmPx = nil, vmPz = nil, vmMx = nil, vmMz = nil, vmCursor = nil,
        vmLookDX = nil, vmLookDY = nil, vmPtrLock = nil, vmRightClick = nil, lastRightClick = 0,
        vmNetAvail = nil, vmNetCmd = nil, vmNetStatus = nil, vmNetRoom = nil,
        vmNetOut = nil, vmNetIn = nil, vmNetSeqOut = nil, vmNetSeqIn = nil,
        tWarn = Text.new(), tWarnKey = "", tLobby = {},
    hosp = nil, slowWalking = false, cctvRenderFloor4 = false,
    stageCCTV = buffer.create(64 * VSTRIDE), vertCCTV = 0,
    vbufCCTV = nil, pipeCCTV = nil, cctvUboBG = nil, cctvImgBG = nil,
    cctvTargets = nil, dummyView = nil,
    activeMonHospKind = 0, hospStaticUbos = nil,
    docMonsters = nil, zombieWalk = nil, zombieRun = nil, zombieCrawl = nil, loadWraithSkelFn = nil,
    waypoints4 = {}, guestCureFireSeq = 0,
    }
end

-- begin (or restart) a run; keepCheckpoint restores unlocked level progression while resetting items to spawn
local function resetGame(self: any, keepCheckpoint: boolean?)
    if COOP.noCheckpoints(self) then
        keepCheckpoint = false
    end
    if not keepCheckpoint and self.netRole ~= "guest" then
        self.runSeed = math.random(1, 999999)
        COOP.advanceAutoMap(self)
        COOP.resetRunStats(self)
    end
    self.battery = 100
    self.batteryOut = false
    self.lastStimPid = 1
    if not keepCheckpoint or COOP.noCheckpoints(self) then
        self.checkpointLevel = 1
        self.cpDoorOpen = false
    end
    COOP.rebuildMaze(self, self.coopMode)
    COOP.randomizeItems(self)
    COOP.onResetRun(self, keepCheckpoint == true)
    COOP.clearPathMemo()
    local cfg = self.cfg
    local myId = COOP.myId(self)
    local spX, spY, spZ, spYaw = COOP.checkpointSpawn(self, myId)
    self.pos = v3(spX, spY, spZ)
    self.yaw = spYaw
    self.pitch = 0
    self.vel = v3(0, 0, 0)
    self.stamina = 100
    self.sprinting = false
    self.flashOn = false
    self.hidden = false
    self.hiddenSlot = -1
    self.hideDoorT = 0
    self.seenEntering = false
    self.noiseLevel = 0
    self.lightExposure = 0
    self.lightPos = v3(spX, spY, spZ)
    self.walkBobPhase = 0
    self.walkBobAmp = 0
    L3.playerWalkT = 0
    L3.hideBenchT = 1.0
    L3.leaveBenchT = 1.0
    L3.p2CrouchT = 0.0
    L3.dryStepT = 0.35
    L3.wadeVolTarget = 0
    self.flashRaise = 0
    self.itemRaise = 0
    self.phase = PHASE.play
    self.deadT = 0
    self.scareDist = 1.64
    self.wonT = 0
    self.winTime = 0
    self.killerIdx = 1
    self.deathVictim = 0
    self.downed = false
    self.downT = 0
    self.reviveGraceT = 0
    self.keycardsHeld = 0
    self.glowSticks = 0
    self.glowHolding = false
    self.walkSplashT = 0.25
    self.suppressLeftClick = false
    self.pauseSub = "main"
    self.menuSub = "main"
    self.dragSlider = ""
    self.noisePulseT = 0
    self.noisePulseAmt = 0
    self.crossNoise = 0
    self.crossAlert = 0
    self.actKind = ""
    self.actDur = 0
    self.actT = 0
    self.actSub = 0
    self.actStepDone = 0
    self.actFired = false
    self.actPos = v3(0, 0, 0)
    self.actArmRaise = 0
    self.fuseScrewMask = 15
    self.ventScrewMask = 15
    self.atmoSubT = 5.0 + math.random() * 5.0
    self.liveGlows = {}
    self.netWarnT = 0
    self.netWarnText = ""
    COOP.resetPartners(self, keepCheckpoint == true)

    local function resetMon(m: Monster?, mx: number, my: number, mz: number, tx: number, ty: number, tz: number)
        if m == nil then return end
        m.pos = v3(mx, my, mz); m.state = MSTATE.patrol; m.target = v3(tx, ty, tz)
        m.headYaw = 0; m.stateT = 0; m.listenT = 0; m.listenMax = 3.2; m.swirlT = 0; m.angle = 0
        m.stuckT = 0; m.progPos = v3(mx, my, mz); m.noProgT = 0; m.stepPhase = 0
        m.lightExposure = 0; m.lightPos = v3(mx, my, mz)
        m.animPhase = 0; m.animHunch = 0.52; m.animStride = 0.58; m.animReach = 1.48
        m.animTilt = 0.16; m.animFreq = 5.4; m.animCrawl = 1.0; m.crawlTime = 0; m.runTime = 0
        m.watchSlot = 0; m.watchHostile = false; m.peekCd = 14 + math.random() * 10
        m.lastSectors = {}
    end
    COOP.resetMonsterSurfaces()
    if cfg.coop then
        resetMon(self.monsters[1], 46.5, 0, 22.5, 40.5, 0, 22.5)
        resetMon(self.monsters[2], 40.5, -24.0, 7.5, 37.5, 0, 7.5)
        resetMon(self.monsters[3], 40.5, FLOOR_H, 85.5, 28.5, FLOOR_H, 76.5)
    else
        resetMon(self.monsters[1], 37.5, 0, 7.5, 31.5, 0, 7.5)
        resetMon(self.monsters[2], 37.5, FLOOR_H, 43.5, 37.5, FLOOR_H, 36.0)
    end
    COOP.Maps.applyMonsterSpawns(self)
    if self.monsters[1] ~= nil then
        L3.syncActiveMonster(self, self.monsters[1])
    end
    self.patrolVol = 0
    self.patrolDelay = 0
    self.patrolOutT = 0
    self.ambientT = 8.0
    self.breakersOn = 0
    self.doorOpen = false
    self.doorUnlocked = false
    self.signOn = false
    self.powerSurgeT = 0
    self.grabT = 0
    self.actLeftKind = ""
    self.actLeftT = 0
    self.landDip = 0
    self.landVel = 0
    self.prevGroundY = spY
    self.wasSprinting = false
    self.stepShake = 0
    self.heldItem = 0
    self.swStair = { 0, 0 }
    self.swEscape = { 0, 0 }
    self.swExit = { 0, 0 }
    self.puz = {
        fuseCoverOpen = false, fuseInserted = false, workshopUnlocked = false,
        closetOpen = false, safeOpen = false,
        escapeChainCut = false, escapePlanksRemoved = false, deadboltUnlocked = false, escapeOpen = false,
        l3VentOpen = false, l3CageOpen = false, l3UtilityOpen = false, l3HatchOpen = false, l3ExitOpen = false,
        swStairDone = false, swEscapeDone = false,
    }
    for _, cl in self.closets do
        cl.occupiedBy = 0
    end
    for _, br in self.breakers do
        br.on = false
        br.leverAnim = 0
    end
    for _, hz in self.hazards do
        hz.armed = true
    end
    for _, it in self.items do
        it.heldBy = 0
        it.pos = v3(it.initPos.x, it.initPos.y, it.initPos.z)
        local bx = self.boxes[it.boxIdx]
        if bx ~= nil then
            bx.x, bx.y, bx.z = it.initPos.x, it.initPos.y, it.initPos.z
            bx.sx, bx.sy, bx.sz = it.sx, it.sy, it.sz
            bx.floor = floorForY(it.initPos.y)
        end
    end
    for _, kc in self.keycards do
        kc.taken = false
    end
    for _, gp in self.glowPickups do
        gp.taken = false
    end
    for _, dr in self.intDoors do
        dr.open = false
        dr.bashT = 0
        local bx = self.boxes[dr.boxIdx]
        if bx ~= nil then
            bx.x, bx.y, bx.z = dr.pos.x, FLOOR_H + 1.3, dr.pos.z
            bx.sx = if dr.horiz then 2.86 else 0.16
            bx.sz = if dr.horiz then 0.16 else 2.86
            bx.collide = true
        end
    end
    -- restore Floor 1 + Floor 2 doors, locks, safe, closet, and LED states via cfg
    for _, b in self.boxes do
        if b.tag == "door" then
            b.x, b.y, b.z = cfg.doorPos.x, cfg.doorPos.y, cfg.doorPos.z
            b.sx, b.sy, b.sz = 0.15, 2.6, 3.0
        elseif b.tag == "escapeDoor" then
            b.x, b.y, b.z = cfg.escapePos.x, cfg.escapePos.y, cfg.escapePos.z
            b.sx, b.sy, b.sz = 3.0, 2.6, 0.16
            b.collide = true
        elseif b.tag == "escapeSign" then
            b.flag = 2
        elseif b.tag == "fuseCover" then
            b.x, b.y, b.z = cfg.fuseBoxPos.x, cfg.fuseBoxPos.y, cfg.fuseWallZ - 0.24
            b.sx, b.sy, b.sz = 0.52, 0.68, 0.06
        elseif b.tag == "fuseCore" then
            b.x, b.y, b.z = cfg.fuseCorePos.x, -10.0, cfg.fuseCorePos.z
            b.sx, b.sy, b.sz = 0.14, 0.22, 0.10
        elseif b.tag == "escapeChain" then
            b.sx = if b.mat == MAT.frame then 2.75 else 0.20
            b.sy = if b.mat == MAT.frame then 0.10 else 0.26
            b.sz = if b.mat == MAT.frame then 0.10 else 0.12
        elseif b.tag == "escapePlank" then
            b.sx, b.sy, b.sz = 2.84, 0.20, 0.08
        elseif b.tag == "escapeDeadbolt" then
            b.sx, b.sy, b.sz = 0.28, 0.28, 0.12
        elseif b.tag == "wsDoor" then
            b.sx, b.sy, b.sz = 3.0, 2.6, 0.16
            b.collide = true
        elseif b.tag == "wsChain" then
            b.sx = if b.mat == MAT.frame then 2.75 else 0.20
            b.sy = if b.mat == MAT.frame then 0.10 else 0.26
            b.sz = if b.mat == MAT.frame then 0.28 else 0.10
        elseif b.tag == "closetPlank" then
            b.sx, b.sy, b.sz = 0.07, 0.28, 1.32
            b.collide = true
        elseif b.tag == "safeDoor" then
            b.x, b.y, b.z = cfg.safePos.x, cfg.safePos.y, cfg.safePos.z
            b.sx, b.sy, b.sz = 0.96, 1.04, 0.08
            b.collide = true
        elseif b.tag == "l3UtilityDoor" then
            b.x, b.y, b.z = cfg.l3UtilityPos.x, cfg.l3UtilityPos.y, cfg.l3UtilityPos.z
            b.sx, b.sy, b.sz = 0.18, 2.6, 3.0
            b.collide = true
        elseif b.tag == "l3CageDoor" then
            b.x, b.y, b.z = cfg.l3CagePos.x, cfg.l3CagePos.y, cfg.l3CagePos.z
            b.sx, b.sy, b.sz = 3.0, 2.6, 0.18
            b.collide = true
        elseif b.tag == "l3VentDoor" then
            b.x, b.y, b.z = cfg.l3VentPos.x, cfg.l3VentPos.y, cfg.l3VentPos.z
            b.sx, b.sy, b.sz = 0.18, 2.6, 3.0
            b.collide = true
        elseif b.tag == "l3HatchDoor" then
            b.x, b.y, b.z = cfg.l3HatchPos.x, cfg.l3HatchPos.y, cfg.l3HatchPos.z
            b.sx, b.sy, b.sz = 0.18, 2.6, 3.0
            b.collide = true
        elseif b.tag == "l3ExitDoor" then
            b.x, b.y, b.z = cfg.l3ExitPos.x, cfg.l3ExitPos.y, cfg.l3ExitPos.z
            b.sx, b.sy, b.sz = 3.0, 2.6, 0.18
            b.collide = true
        elseif b.tag == "l3ExitSign" then
            b.flag = 2
        elseif string.sub(b.tag, 1, 9) == "l3ExitLed" or string.sub(b.tag, 1, 5) == "brLed"
            or string.sub(b.tag, 1, 8) == "swStairL" or string.sub(b.tag, 1, 6) == "swEscL" or string.sub(b.tag, 1, 7) == "swExitL" then
            b.flag = 0
        elseif b.mat >= 8 and b.mat < 12 then
            b.flag = 0
        end
    end
    HospMod.onReset(self)
    stopAll(self)
    self.keys = {}
    self.turnVel = 0
    self.pitchVel = 0
    self.lastPointerX = nil
    self.lastPointerY = nil
    self.cpNoticeT = 0
    if keepCheckpoint and self.checkpointLevel >= 2 then
        L3.applyLevelUnlocks(self, self.checkpointLevel, self.cpDoorOpen)
    end
    L3.stepClosetDoors(self, 10)
end



-- build the HUD text runs + the gradient overlay paints (needs the font)
local function buildHud(self: Game)
    local grey = Color.rgb(170, 168, 158)
    local dim = Color.rgb(120, 118, 110)
    local red = Color.rgb(200, 60, 45)
    local green = Color.rgb(120, 220, 120)

    self.tBreakers = {
        makeText(self, "BREAKERS 0/4", 26, grey),
        makeText(self, "BREAKERS 1/4", 26, grey),
        makeText(self, "BREAKERS 2/4", 26, grey),
        makeText(self, "BREAKERS 3/4", 26, grey),
        makeText(self, "BREAKERS 4/4", 26, green),
        makeText(self, "BREAKERS 5/6", 26, grey),
        makeText(self, "BREAKERS 6/6", 26, green),
    }
    self.tEscapeLocks = {
        makeText(self, "ESCAPE LOCKS 0/4", 26, grey),
        makeText(self, "ESCAPE LOCKS 1/4", 26, grey),
        makeText(self, "ESCAPE LOCKS 2/4", 26, grey),
        makeText(self, "ESCAPE LOCKS 3/4", 26, grey),
        makeText(self, "ESCAPE UNLOCKED", 26, green),
    }
    self.tDropHint = makeText(self, "[G] DROP", 20, dim)
    self.tDev = if self.devMode then makeText(self, "DEV MODE: [N] NEXT  [1/2/3]  [4] HOSP  [5] CURE  [6] SEC  [7] EXIT", 18, Color.rgb(235, 190, 90)) else Text.new()
    self.tHandText = makeText(self, "HAND: EMPTY", 24, dim)
    self.tHandKey = "EMPTY"
    self.tDynPrompt = makeText(self, "", 26, grey)
    self.tDynPromptKey = ""
    self.tPrompt = {
        makeText(self, "[E] FLIP BREAKER", 26, green),
        makeText(self, "[E] HIDE IN LOCKER", 26, grey),
        makeText(self, "[E] LEAVE", 26, grey),
        makeText(self, "[E] OPEN DOOR", 26, green),
        makeText(self, "THE DOOR IS LOCKED", 22, red),
        makeText(self, "", 26, grey),
        makeText(self, "[E] HIDE UNDER", 26, grey),
    }
    self.tMenu = {
        makeText(self, "K I L L   T H E   L I G H T", 64, Color.rgb(215, 205, 180)),
        makeText(self, "THREE ZONES. BLIND THREATS. ONE WAY OUT.", 24, dim),
        makeText(self, "WASD  MOVE      ARROWS / MOUSE  LOOK      SHIFT  SPRINT", 24, dim),
        makeText(self, "LMB / F  FLASHLIGHT    E  HIDE / USE    RMB  TAKE    R  GLOWSTICK    G  DROP", 24, dim),
        makeText(self, "THEY ARE BLIND. STAND STILL OR STAY DRY IN THE FLOOD.", 24, dim),
        makeText(self, "", 22, Color.rgb(220, 210, 180)),
    }
    self.tLobby = {
        makeText(self, "2 - P L A Y E R   C O - O P   L O B B Y", 40, Color.rgb(215, 205, 180)),
        makeText(self, "REARRANGED LARGER MAP  |  6 BREAKERS  |  12 KEYCARDS  |  3 MONSTERS", 20, dim),
        makeText(self, "ONE OF EACH TOOL PER MAP  |  1 PER LOCKER  |  IF ONE DIES, BOTH RESET", 20, dim),
        makeText(self, "PRESS [ESC] TO GO BACK", 22, dim),
    }
    self.tFlick = makeText(self, "S O M E T H I N G   I S   I N   H E R E", 22, red)
    self.tDeath = {
        makeText(self, "I T   F O U N D   Y O U", 64, red),
        makeText(self, "PRESS SPACE TO WAKE UP AND TRY AGAIN", 24, dim),
    }
    self.tWin = {
        makeText(self, "Y O U   E S C A P E D", 64, green),
        makeText(self, "THE HUM GETS QUIETER BEHIND YOU", 24, dim),
        makeText(self, "PRESS SPACE TO LOSE AGAIN", 24, dim),
    }
    self.tPause = {
        makeText(self, "P A U S E D", 64, Color.rgb(215, 205, 180)),
        makeText(self, "PRESS ESC OR SPACE TO RESUME", 28, Color.rgb(220, 210, 180)),
        makeText(self, "PRESS R TO RESTART", 22, dim),
    }
    self.tCpNotice = makeText(self, "CHECKPOINT SAVED", 24, green)
    self.tCpDeath = {
        makeText(self, "CHECKPOINT: LEVEL 2 UNLOCKED", 24, green),
        makeText(self, "CHECKPOINT: LEVEL 3 UNLOCKED", 24, green),
        makeText(self, "CHECKPOINT: LEVEL 4 HOSPITAL UNLOCKED", 24, green),
        makeText(self, "PRESS SPACE TO RESPAWN AT CHECKPOINT", 24, dim),
    }

    -- fear vignette: transparent centre, dark red edges (repositioned per frame)
    self.vign = Paint.with({
        color = Color.rgb(120, 10, 10), style = 'fill', blendMode = 'srcOver',
        gradient = Gradient.radial(Vector.xy(0, 0), 1, {
            { position = 0.55, color = Color.rgba(0, 0, 0, 0) },
            { position = 1.0, color = Color.rgba(120, 10, 10, 200) },
        }),
        gradientTransform = Mat2D.identity(),
    })
    self.vign2 = Paint.with({
        color = Color.rgb(200, 40, 30), style = 'fill', blendMode = 'srcOver',
        gradient = Gradient.radial(Vector.xy(0, 0), 1, {
            { position = 0.6, color = Color.rgba(0, 0, 0, 0) },
            { position = 1.0, color = Color.rgba(200, 40, 30, 150) },
        }),
        gradientTransform = Mat2D.identity(),
    })
    -- the flashlight pool: warm, additive, soft-edged (repositioned per frame)
    self.darkPaint = Paint.with({
        color = Color.rgb(255, 220, 150), style = 'fill', blendMode = 'additive',
        gradient = Gradient.radial(Vector.xy(0, 0), 1, {
            { position = 0.0, color = Color.rgba(255, 224, 160, 210) },
            { position = 0.7, color = Color.rgba(255, 210, 140, 90) },
            { position = 1.0, color = Color.rgba(255, 200, 130, 0) },
        }),
        gradientTransform = Mat2D.identity(),
    })
end


-- ---------------------------------------------------------------------------
-- 2D path helpers (rect / oval into a shared scratch path)
-- ---------------------------------------------------------------------------

local function addRect(p: Path, x: number, y: number, w: number, h: number)
    p:moveTo(Vector.xy(x, y))
    p:lineTo(Vector.xy(x + w, y))
    p:lineTo(Vector.xy(x + w, y + h))
    p:lineTo(Vector.xy(x, y + h))
    p:close()
end

local function rect(p: Path, x: number, y: number, w: number, h: number)
    p:reset()
    addRect(p, x, y, w, h)
end

local function addOval(p: Path, x: number, y: number, w: number, h: number)
    local cx, cy = x + w / 2, y + h / 2
    local kx, ky = w * 0.5523, h * 0.5523
    p:moveTo(Vector.xy(cx, cy - h / 2))
    p:cubicTo(Vector.xy(cx + kx, cy - h / 2), Vector.xy(cx + w / 2, cy - ky), Vector.xy(cx + w / 2, cy))
    p:cubicTo(Vector.xy(cx + w / 2, cy + ky), Vector.xy(cx + kx, cy + h / 2), Vector.xy(cx, cy + h / 2))
    p:cubicTo(Vector.xy(cx - kx, cy + h / 2), Vector.xy(cx - w / 2, cy + ky), Vector.xy(cx - w / 2, cy))
    p:cubicTo(Vector.xy(cx - w / 2, cy - ky), Vector.xy(cx - kx, cy - h / 2), Vector.xy(cx, cy - h / 2))
    p:close()
end

local function oval(p: Path, x: number, y: number, w: number, h: number)
    p:reset()
    addOval(p, x, y, w, h)
end


-- ---------------------------------------------------------------------------
-- player movement + collision + stamina + hazards
-- ---------------------------------------------------------------------------

local WALK = 2.3
local SPRINT = 4.6
local SPRINT_DRAIN = 30
local SPRINT_REGEN = 16

-- segment-vs-AABB intersection against collidable walls, pillars, and closed doors.
-- Returns hit fraction t in (0, 1] or nil when unobstructed.
local function segmentBlocked(self: Game, ax: number, az: number, bx: number, bz: number, pad: number, yOpt: number?): number?
    local y = yOpt or 0
    local dx = bx - ax
    local dz = bz - az
    local minX = math.floor((math.min(ax, bx) - pad - 2) / 4)
    local maxX = math.floor((math.max(ax, bx) + pad + 2) / 4)
    local minZ = math.floor((math.min(az, bz) - pad - 2) / 4)
    local maxZ = math.floor((math.max(az, bz) + pad + 2) / 4)
    local bestT: number? = nil
    for gx = minX, maxX do
        for gz = minZ, maxZ do
            local list = self.grid[gx * 1000 + gz]
            if list ~= nil then
                for _, idx in list do
                    local b = self.boxes[idx]
                    if b ~= nil and boxSolidForY(self, b, y, pad == 0) then
                        local hx = b.sx * 0.5 + pad
                        local hz = b.sz * 0.5 + pad
                        local tmin, tmax = 0, 1
                        if math.abs(dx) < 1e-6 then
                            if ax < b.x - hx or ax > b.x + hx then
                                continue
                            end
                        else
                            local inv = 1 / dx
                            local t1 = (b.x - hx - ax) * inv
                            local t2 = (b.x + hx - ax) * inv
                            if t1 > t2 then t1, t2 = t2, t1 end
                            tmin = math.max(tmin, t1)
                            tmax = math.min(tmax, t2)
                            if tmin > tmax then continue end
                        end
                        if math.abs(dz) < 1e-6 then
                            if az < b.z - hz or az > b.z + hz then
                                continue
                            end
                        else
                            local inv = 1 / dz
                            local t1 = (b.z - hz - az) * inv
                            local t2 = (b.z + hz - az) * inv
                            if t1 > t2 then t1, t2 = t2, t1 end
                            tmin = math.max(tmin, t1)
                            tmax = math.min(tmax, t2)
                            if tmin > tmax then continue end
                        end
                        if tmin > 0 and tmin <= 1 and (bestT == nil or tmin < bestT) then
                            bestT = tmin
                        end
                    end
                end
            end
        end
    end
    return bestT
end

-- 3D raycast against Floor 1/2 slab and collidable boxes along actual interpolated height.
local function segmentBlocked3D(self: Game, ax: number, ay: number, az: number, bx: number, by: number, bz: number): boolean
    local dy = by - ay
    if (ay - 3.56) * (by - 3.56) <= 0 and math.abs(dy) > 1e-4 then
        local tSlab = (3.56 - ay) / dy
        local sx = ax + (bx - ax) * tSlab
        local sz = az + (bz - az) * tSlab
        if not (sx >= 44.95 and sz >= 15.0 and sz <= 24.0) then
            return true
        end
    end
    local dx = bx - ax
    local dz = bz - az
    local minX = math.floor((math.min(ax, bx) - 2) / 4)
    local maxX = math.floor((math.max(ax, bx) + 2) / 4)
    local minZ = math.floor((math.min(az, bz) - 2) / 4)
    local maxZ = math.floor((math.max(az, bz) + 2) / 4)
    for gx = minX, maxX do
        for gz = minZ, maxZ do
            local list = self.grid[gx * 1000 + gz]
            if list ~= nil then
                for _, idx in list do
                    local b = self.boxes[idx]
                    if b ~= nil and b.collide
                        and b.tag ~= "low" and b.tag ~= "rail"
                        and b.tag ~= "hospGlassCol" and b.tag ~= "hospPaneInvis"
                        and not (b.tag == "door" and self.doorOpen)
                        and not (b.tag == "wsDoor" and self.puz.workshopUnlocked)
                        and not (b.tag == "escapeDoor" and self.puz.escapeOpen) then
                        local hx = b.sx * 0.5
                        local hz = b.sz * 0.5
                        local tmin, tmax = 0, 1
                        if math.abs(dx) < 1e-6 then
                            if ax < b.x - hx or ax > b.x + hx then
                                continue
                            end
                        else
                            local inv = 1 / dx
                            local t1 = (b.x - hx - ax) * inv
                            local t2 = (b.x + hx - ax) * inv
                            if t1 > t2 then t1, t2 = t2, t1 end
                            tmin = math.max(tmin, t1)
                            tmax = math.min(tmax, t2)
                            if tmin > tmax then continue end
                        end
                        if math.abs(dz) < 1e-6 then
                            if az < b.z - hz or az > b.z + hz then
                                continue
                            end
                        else
                            local inv = 1 / dz
                            local t1 = (b.z - hz - az) * inv
                            local t2 = (b.z + hz - az) * inv
                            if t1 > t2 then t1, t2 = t2, t1 end
                            tmin = math.max(tmin, t1)
                            tmax = math.min(tmax, t2)
                            if tmin > tmax then continue end
                        end
                        if tmax > 0 and tmin <= 1 then
                            local ry0 = ay + dy * math.max(0, tmin)
                            local ry1 = ay + dy * math.min(1, tmax)
                            local rMinY, rMaxY = math.min(ry0, ry1), math.max(ry0, ry1)
                            local bMinY = if b.floor == 0 then -1.0 else b.y - b.sy * 0.5
                            local bMaxY = if b.floor == 0 then FLOOR_H + WALLH + 1.0 else b.y + b.sy * 0.5
                            if rMaxY >= bMinY and rMinY <= bMaxY then
                                return true
                            end
                        end
                    end
                end
            end
        end
    end
    return false
end

local function hasLineOfSight(self: Game, ax: number, az: number, bx: number, bz: number, ayOpt: number?, byOpt: number?): boolean
    local ay = (ayOpt or 0) + 1.45
    local by = (byOpt or ayOpt or 0) + 1.45
    return not segmentBlocked3D(self, ax, ay, az, bx, by, bz)
end

-- Exact 3D raycast distance along unit direction (dx, dy, dz) against walls, closed doors & ceiling/floor slabs
function L3.rayDist3D(self: Game, ox: number, oy: number, oz: number, dx: number, dy: number, dz: number, maxD: number): number
    local tWall = segmentBlocked(self, ox, oz, ox + dx * maxD, oz + dz * maxD, 0, oy)
    local hitD = if tWall ~= nil then tWall * maxD else maxD
    if not COOP.inStairZone(self, ox, oz) then
        local floorY = if oy < 3.4 then 0.08 else FLOOR_H + 0.04
        local ceilY = if oy < 3.4 then WALLH else FLOOR_H + WALLH
        if dy > 0.005 then
            hitD = math.min(hitD, (ceilY - oy) / dy)
        elseif dy < -0.005 then
            hitD = math.min(hitD, (floorY - oy) / dy)
        end
    end
    return clampN(hitD, 0.25, maxD)
end

local steerAroundProps: (Game, number, number, number, number, number) -> (number, number) = COOP.steerAroundProps
local nextMazeStep: (Game, number, number, number, number, number, number) -> (number, number) = COOP.nextMazeStep

-- a loud one-shot in the world: draws monsters across floors once accessible
local function loudSound(self: Game, wx: number, wz: number, radius: number, wyOpt: number?, listenDurOpt: number?)
    if self.phase ~= PHASE.play then
        return
    end
    local wy = wyOpt or 0
    if dist2(self.pos.x, self.pos.z, wx, wz) < 3.5 and math.abs(wy - self.pos.y) < 1.5 then
        self.noisePulseT = 0.75
        self.noisePulseAmt = math.max(self.noisePulseAmt, clampN(radius / 18, 0.42, 1.0))
    end
    local srcZone3 = floorForY(wy) == 2 and COOP.isL3Z(self, wz)
    local srcFl = floorForY(wy)
    for _, m in self.monsters do
        if m.pos.y < -5.0 then continue end
        if self.cfg.coop and m.id == 3 and srcFl == 1 then continue end
        if m.watchHostile and self.nightmare then continue end
        local mFl = floorForY(m.pos.y)
        local mZone3 = mFl == 2 and COOP.isL3Z(self, m.pos.z)
        if mFl ~= srcFl and not self.doorOpen then continue end
        if mZone3 ~= srcZone3 and not self.puz.escapeOpen then continue end
        local offX = if m.id == 2 then 0.85 elseif m.id == 3 then -0.85 else 0
        local offZ = if m.id == 2 then -0.85 elseif m.id == 3 then 0.85 else 0
        local tx, tz = collide(self, wx + offX, wz + offZ, MON_R, wy)
        local dy = math.abs(wy - m.pos.y) * 1.2
        local d = dist2(m.pos.x, m.pos.z, wx, wz) + dy
        if d < radius then
            m.watchSlot = 0
            m.watchHostile = false
            if m.state == MSTATE.patrol or m.state == MSTATE.search or m.state == MSTATE.peek then
                m.state = MSTATE.investigate
                m.target = v3(tx, wy, tz)
                m.stateT = 0
                m.listenT = 0
                m.listenMax = listenDurOpt or 3.2
            elseif m.state == MSTATE.investigate or m.state == MSTATE.hunt then
                m.target = v3(tx, wy, tz)
                m.listenT = 0
                m.listenMax = listenDurOpt or 3.2
            end
        end
    end
end

function L3.attractGlowstick(self: Game, gx: number, gy: number, gz: number)
    if self.phase ~= PHASE.play then return end
    for _, m in self.monsters do
        if m.pos.y < -5.0 then continue end
        local mFl = floorForY(m.pos.y)
        local gFl = floorForY(gy)
        if mFl ~= gFl and not self.doorOpen then continue end
        if COOP.isL3Z(self, m.pos.z) ~= COOP.isL3Z(self, gz) and not self.puz.escapeOpen then continue end
        local dy = math.abs(gy - m.pos.y) * 1.4
        local d = dist2(m.pos.x, m.pos.z, gx, gz) + dy
        -- Only attract a monster that is fairly nearby (<= 19m); investigate & linger ~5 seconds
        if d <= 19.0 then
            local pNear = dist2(self.pos.x, self.pos.z, m.pos.x, m.pos.z) <= 6.5
            local p2Near = false
            if self.coopMode then
                for _, rp in COOP.remotePlayers(self) do
                    if not rp.hidden and dist2(rp.pos.x, rp.pos.z, m.pos.x, m.pos.z) <= 6.5 then
                        p2Near = true
                        break
                    end
                end
            end
            if m.state ~= MSTATE.hunt or (not pNear and not p2Near) then
                local off = if m.id == 2 then 0.9 elseif m.id == 3 then -0.9 else 0
                local tx, tz = collide(self, gx + off, gz - off, MON_R, gy)
                m.state = MSTATE.investigate
                m.target = v3(tx, gy, tz)
                m.stateT = 0
                m.listenT = 0
                m.listenMax = 5.0
                m.angle = 0
            end
        end
    end
end

function L3.updateGlowsticks(self: Game, dt: number)
    local i = 1
    while i <= #self.liveGlows do
        local lg = self.liveGlows[i]
        lg.life -= dt
        if lg.life <= 0 then
            table.remove(self.liveGlows, i)
            continue
        end
        local spd = math.sqrt(lg.vel.x * lg.vel.x + lg.vel.y * lg.vel.y + lg.vel.z * lg.vel.z)
        if spd > 0.04 or lg.pos.y > groundY(self, lg.pos.x, lg.pos.z, lg.pos.y) + 0.055 then
            lg.vel.y -= 14.5 * dt
            local ox, oz = lg.pos.x, lg.pos.z
            local nx = ox + lg.vel.x * dt
            local ny = lg.pos.y + lg.vel.y * dt
            local nz = oz + lg.vel.z * dt
            local cx, cz = collide(self, nx, nz, 0.08, lg.pos.y)
            if math.abs(cx - nx) > 0.005 then
                lg.vel.x = -lg.vel.x * 0.45
            end
            if math.abs(cz - nz) > 0.005 then
                lg.vel.z = -lg.vel.z * 0.45
            end
            nx, nz = cx, cz
            local ceilY = groundY(self, nx, nz, lg.pos.y) + WALLH - 0.08
            if ny > ceilY then
                ny = ceilY
                lg.vel.y = -math.abs(lg.vel.y) * 0.35
            end
            local flY = groundY(self, nx, nz, lg.pos.y) + 0.045
            if ny <= flY then
                ny = flY
                if not lg.bounced then
                    lg.bounced = true
                    local isWater = floorForY(flY) == 2 and COOP.isL3Z(self, nz) and not L3.isOnDrySpot(self, nx, nz)
                    sfxAt(self, if isWater then "splash" else "crunch", nx, nz, 12, 0.40, flY)
                    if self.netRole ~= "guest" then
                        L3.attractGlowstick(self, nx, flY, nz)
                    end
                end
                if math.abs(lg.vel.y) > 0.8 then
                    lg.vel.y = -lg.vel.y * 0.34
                    lg.vel.x *= 0.72
                    lg.vel.z *= 0.72
                else
                    lg.vel.y = 0
                    local damp = math.exp(-6.5 * dt)
                    lg.vel.x *= damp
                    lg.vel.z *= damp
                end
            end
            lg.pos.x, lg.pos.y, lg.pos.z = nx, ny, nz
            local spinScale = clampN(spd / 4.0, 0.05, 1.0)
            lg.rot.x += lg.spin.x * spinScale * dt
            lg.rot.y += lg.spin.y * spinScale * dt
        end
        i += 1
    end
end

local function clampHiddenLook(self: Game)
    if not self.hidden then
        return
    end
    local cl = self.closets[self.hiddenSlot]
    if cl == nil or cl.kind ~= "bench" then
        return
    end
    -- Full 360-degree yaw rotation under tables; clamp pitch so camera clears floor & tabletop
    self.pitch = clampN(self.pitch, -0.50, 0.35)
end

function L3.stepClosetDoors(self: Game, dt: number)
    local rate = 1 - math.exp(-8.5 * dt)
    for i, cl in self.closets do
        if cl.doorParts ~= nil and cl.hingeX ~= nil and cl.hingeZ ~= nil
            and cl.ox ~= nil and cl.oz ~= nil and cl.tx ~= nil and cl.tz ~= nil then
            local wantShut = (cl.occupiedBy ~= 0) or (self.hidden and self.hiddenSlot == i)
            local target = if wantShut then 1 else 0
            local anim = lerp(cl.doorAnim or 0, target, rate)
            if math.abs(anim - target) < 0.002 then anim = target end
            cl.doorAnim = anim
            local s = anim * anim * (3 - 2 * anim)
            local theta = (1 - s) * 1.32
            local cth, sth = math.cos(theta), math.sin(theta)
            local ax = cth * cl.tx - sth * cl.ox
            local az = cth * cl.tz - sth * cl.oz
            local nx = -sth * cl.tx - cth * cl.ox
            local nz = -sth * cl.tz - cth * cl.oz
            local ry = math.atan2(-az, ax)
            for _, dp in cl.doorParts do
                local rb = self.rotBoxes[dp.rbIdx]
                if rb ~= nil then
                    rb.x = cl.hingeX + ax * dp.u + nx * dp.v
                    rb.z = cl.hingeZ + az * dp.u + nz * dp.v
                    rb.ry = ry
                end
            end
        end
    end
end

local function updatePlayer(self: any, dt: number)
    if self.phase ~= PHASE.play and not COOP.inLobby(self) then
        return
    end
    if self.grabT > 0 then
        self.grabT = math.max(0, self.grabT - dt)
    end
    if self.actLeftT > 0 then
        self.actLeftT = math.max(0, self.actLeftT - dt)
        if self.actLeftT == 0 then self.actLeftKind = "" end
    end
    if self.powerSurgeT > 0 then
        self.powerSurgeT = math.max(0, self.powerSurgeT - dt)
    end
    if self.stepShake > 0 then
        self.stepShake = math.max(0, self.stepShake - dt * 4.8)
    end
    if (self.reviveGraceT or 0) > 0 then
        self.reviveGraceT = math.max(0, self.reviveGraceT - dt)
    end
    if self.downed then
        self.downT = (self.downT or 0) + dt
        self.landDip = lerp(self.landDip, 0, 1 - math.exp(-12 * dt))
        self.landVel = 0
        self.wasSprinting = false
        self.vel.x = 0
        self.vel.z = 0
        self.sprinting = false
        self.flashOn = false
        self.glowHolding = false
        self.walkBobAmp = 0
        updateVoice(self.sprint, 0, dt)
        self.stamina = math.min(100, self.stamina + SPRINT_REGEN * dt)
        self.noiseLevel = 0
        local turn = 0
        if self.keys[KEY.left] or self.keys[KEY.q] then turn -= 1 end
        if self.keys[KEY.right] then turn += 1 end
        local look = 0
        if self.keys[KEY.up] then look += 1 end
        if self.keys[KEY.down] then look -= 1 end
        self.yaw += turn * TURN_RATE * 0.5 * dt
        self.pitch = clampN(self.pitch + look * PITCH_RATE * 0.5 * dt, -0.25, 1.30)
        return
    end
    if self.hidden then
        self.landDip = lerp(self.landDip, 0, 1 - math.exp(-12 * dt))
        self.landVel = 0
        self.wasSprinting = false
        self.hideDoorT = math.min(1, self.hideDoorT + dt * 6.5)
        L3.hideBenchT = math.min(1, L3.hideBenchT + dt * 3.8)
        self.vel.x = 0
        self.vel.z = 0
        self.sprinting = false
        updateVoice(self.sprint, 0, dt)
        self.stamina = math.min(100, self.stamina + SPRINT_REGEN * dt)
        self.noiseLevel = math.max(0, self.noiseLevel - dt)
        -- Normal camera control inside the closed locker (moving camera does not move the locker)
        local turn = 0
        if self.keys[KEY.left] or self.keys[KEY.q] then turn -= 1 end
        if self.keys[KEY.right] then turn += 1 end
        local look = 0
        if self.keys[KEY.up] then look += 1 end
        if self.keys[KEY.down] then look -= 1 end
        self.yaw += turn * TURN_RATE * dt
        self.pitch = clampN(self.pitch + look * PITCH_RATE * dt, -PITCH_MAX, PITCH_MAX)
        clampHiddenLook(self)
        return
    end
    L3.leaveBenchT = math.min(1, L3.leaveBenchT + dt * 4.2)

    local fwd, strafe = 0, 0
    if self.keys[KEY.w] then fwd += 1 end
    if self.keys[KEY.s] then fwd -= 1 end
    if self.keys[KEY.d] then strafe += 1 end
    if self.keys[KEY.a] then strafe -= 1 end
    local mag = math.sqrt(fwd * fwd + strafe * strafe)
    if mag > 0 then
        fwd, strafe = fwd / mag, strafe / mag
    end

    self.slowWalking = self.keys[KEY.space] == true and mag > 0
    self.sprinting = not self.slowWalking and (self.keys[KEY.shiftL] or self.keys[KEY.shiftR]) == true
        and self.stamina > 0 and mag > 0

    local speed = if self.slowWalking then 1.25 elseif self.sprinting then SPRINT else WALK
    if not self.cfg.coop then
        speed *= if self.sprinting then self.modMechanics.sprintSpeedMultiplier else self.modMechanics.walkSpeedMultiplier
    end
    -- W/S along the camera forward (sin, cos); A/D along its right (cos, -sin)
    local sy, cy = math.sin(self.yaw), math.cos(self.yaw)
    local dvx = (fwd * sy + strafe * cy) * speed
    local dvz = (fwd * cy - strafe * sy) * speed
    local k = 1 - math.exp(-10 * dt)
    self.vel.x = lerp(self.vel.x, dvx, k)
    self.vel.z = lerp(self.vel.z, dvz, k)

    self.pos.x += self.vel.x * dt
    self.pos.z += self.vel.z * dt
    self.pos.x, self.pos.z = collide(self, self.pos.x, self.pos.z, PLAYER_R, self.pos.y)
    local newY = groundY(self, self.pos.x, self.pos.z, self.pos.y)
    local dropY = (self.prevGroundY or newY) - newY
    if dropY > 0.025 then
        self.landVel += math.min(0.45, dropY * 1.45)
    end
    if self.wasSprinting and not self.sprinting then
        self.landVel += 0.20
    end
    self.wasSprinting = self.sprinting
    self.prevGroundY = newY
    self.pos.y = newY
    self.landVel += (-95 * self.landDip - 15 * self.landVel) * dt
    self.landDip = clampN(self.landDip + self.landVel * dt, -0.02, 0.075)

    -- crisp keyboard look: stops immediately when keys are released (no sliding)
    local turn = 0
    if self.keys[KEY.left] or self.keys[KEY.q] then turn -= 1 end
    if self.keys[KEY.right] then turn += 1 end
    local look = 0
    if self.keys[KEY.up] then look += 1 end
    if self.keys[KEY.down] then look -= 1 end
    self.turnVel = turn * TURN_RATE
    self.pitchVel = look * PITCH_RATE
    self.yaw += self.turnVel * dt
    self.pitch = clampN(self.pitch + self.pitchVel * dt, -PITCH_MAX, PITCH_MAX)

    if self.sprinting then
        self.stamina = math.max(0, self.stamina - SPRINT_DRAIN * dt)
    else
        self.stamina = math.min(100, self.stamina + SPRINT_REGEN * dt)
    end

local NOISE_BUILD = 1.4           -- sustained sprinting seconds before monster hears you
local NOISE_DECAY = 1.0           -- seconds to quiet back down when walking/still

    -- sprinting builds footstep noise over time: short dashes stay quiet,
    -- walking too fast for too long alerts the monster within hearing range
    local speedMag = math.sqrt(self.vel.x * self.vel.x + self.vel.z * self.vel.z)
    local moving = speedMag > 0.25 and not self.hidden
    local bobTarget = if moving then clampN(speedMag / WALK, 0, 1) else 0
    self.walkBobAmp = lerp(self.walkBobAmp, bobTarget, 1 - math.exp(-10 * dt))
    local raiseK = 1 - math.exp(-16 * dt)
    self.flashRaise = lerp(self.flashRaise, if (self.flashOn or self.glowHolding) then 1 else 0, raiseK)
    self.itemRaise = lerp(self.itemRaise, if self.heldItem > 0 then 1 else 0, raiseK)
    if moving then
        local bobRate = if self.sprinting then 13.5 else 7.6
        self.walkBobPhase += bobRate * dt
        L3.playerWalkT += (speedMag / WALK) * dt * 0.85
    end
    local runningFast = self.sprinting or speedMag > WALK + 0.6
    updateVoice(self.sprint, if self.sprinting then 1 else 0, dt)
    if runningFast then
        self.noiseLevel = math.min(1, self.noiseLevel + dt / NOISE_BUILD)
    else
        self.noiseLevel = math.max(0, self.noiseLevel - dt / NOISE_DECAY)
    end

    -- Water-only audio: Hold Space (slowWalking) glides silently through L3 water & L4 broken glass!
    local inL3Water = floorForY(self.pos.y) == 2 and COOP.isL3Z(self, self.pos.z) and not HospMod.isHospZ(self, self.pos.z) and not L3.isOnDrySpot(self, self.pos.x, self.pos.z)
    if moving and inL3Water and not self.slowWalking then
        if self.sprinting or speedMag > WALK + 0.5 then
            L3.wadeVolTarget = lerp(0.62, 0.94, clampN(speedMag / SPRINT, 0, 1))
            L3.dryStepT = 0.35
        else
            L3.wadeVolTarget = 0
            L3.dryStepT += dt
            if L3.dryStepT >= 0.48 then
                L3.dryStepT = 0
                sfxAt(self, "waterStep", self.pos.x, self.pos.z, 10, 0.58, self.pos.y)
            end
        end
        local interval = if self.sprinting then 0.29 else 0.48
        self.walkSplashT += dt
        if self.walkSplashT >= interval then
            self.walkSplashT = 0
            if self.netRole ~= "guest" then
                loudSound(self, self.pos.x, self.pos.z, 5.75, self.pos.y)
            end
        end
    else
        L3.wadeVolTarget = 0
        L3.dryStepT = 0.38
        self.walkSplashT = 0.25
    end
    L3.updateGlowsticks(self, dt)
    if COOP.inLobby(self) then
        return
    end
    HospMod.step(self, dt)
    COOP.stepToolAction(self, dt)
    -- Subtle spatial hiss/drip pulse when walking right under a leaking ceiling pipe
    for _, pl in self.pipeLeaks do
        if L3.showFloor(self, pl.floor, pl.z) and dist2(self.pos.x, self.pos.z, pl.pos.x, pl.pos.z) < 6.8 then
            pl.hissT -= dt
            if pl.hissT <= 0 then
                pl.hissT = 0.38 + math.random() * 0.24
                sfxAt(self, "waterStep", pl.pos.x, pl.pos.z, 7.5, 0.09, pl.pos.y)
            end
        end
    end

    COOP.stepBattery(self, dt)

    if self.netRole ~= "guest" then
        -- Floor hazards, partner wading audio, and shared exit check across all connected players (1..4)
        if COOP.stepRemoteHazardsAndExit(self, dt) then
            self.phase = PHASE.won
            self.winTime = self.time
            self.wonT = 0
            self.flashOn = false
            self.glowHolding = false
            COOP.buildRunSummary(self, true)
            COOP.playWorldSfx(self, "exitBuzzer", self.pos.x, self.pos.y, self.pos.z, 30, 0.6)
            HospMod.onReset(self)
    stopAll(self)
        end
    end
end



-- ---------------------------------------------------------------------------
-- the thing: a blind 4-state machine (patrol / investigate / hunt / search)
-- It cannot see in the dark; it reacts to sustained sprinting noise and to
-- flashlight light held too long inside its detection radius (with wall LOS).
-- ---------------------------------------------------------------------------

local MON_SPEED: { [number]: number } = { [0] = 1.45, [1] = 3.25, [2] = 4.24, [3] = 1.75 }
local BEAM_HALF = math.rad(21)
local CATCH_DIST = 0.85
local HEAR_OPEN = 16.0            -- hearing radius with clear line of sight (m)
local HEAR_WALL = 10.5            -- hearing radius through walls (m)
local LIGHT_DETECT_R = 13.0       -- monster detection radius for wall/close spill (m)
local LIGHT_BEAM_MAX = 25.5       -- realistic far beam reach that alerts on direct LOS hit (m)
local LIGHT_CLOSE_R = 6.0         -- ambient light spill around player when light is on
local LIGHT_INVESTIGATE_AT = 0.42 -- moderate exposure -> investigate the light
local LIGHT_HUNT_AT = 1.0         -- left on too long in spill -> hunt
local LIGHT_DECAY = 0.50          -- exposure decay/s when light is off or out of range

local function inBeamFor(self: Game, px: number, py: number, pz: number, yaw: number, pitch: number, flashOn: boolean, hidden: boolean): boolean
    if not flashOn or hidden then
        return false
    end
    local mxC, myC, mzC, losY = COOP.monsterEye(self)
    local dx, dy, dz = mxC - px, myC - (py + 1.45), mzC - pz
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d > LIGHT_BEAM_MAX or d < 0.001 then
        return false
    end
    local fwd = camBasis(yaw, pitch)
    local dot = (dx * fwd.x + dy * fwd.y + dz * fwd.z) / d
    if dot <= math.cos(BEAM_HALF) then
        return false
    end
    return hasLineOfSight(self, px, pz, mxC, mzC, py, losY)
end

local function senseLightFor(self: Game, px: number, py: number, pz: number, yaw: number, pitch: number, flashOn: boolean, hidden: boolean, pd: number, losPlayer: boolean): (number, number, number, boolean)
    if not flashOn or hidden then
        return 0, 0, 0, false
    end
    local dy = self.mpos.y - py
    local pd3 = math.sqrt(pd * pd + dy * dy)
    if inBeamFor(self, px, py, pz, yaw, pitch, flashOn, hidden) then
        return 99, px, pz, true
    end
    local fwd = camBasis(yaw, pitch)
    local hitFrac = segmentBlocked(self, px, pz,
        px + fwd.x * LIGHT_BEAM_MAX, pz + fwd.z * LIGHT_BEAM_MAX, 0, py)
    local hitD = (hitFrac or 1) * LIGHT_BEAM_MAX
    local bestD = LIGHT_DETECT_R + 1
    local bestLx, bestLz = 0, 0
    local cands: { { number } } = {}
    for _, stepD in { math.min(12.0, hitD * 0.5), math.max(0.1, hitD - 0.15) } do
        local cx, cz = px + fwd.x * stepD, pz + fwd.z * stepD
        cands[#cands + 1] = { cx, cz, math.max(groundY(self, cx, cz, py), py + fwd.y * stepD) }
    end
    if pd3 < LIGHT_CLOSE_R then
        cands[#cands + 1] = { px, pz, py }
    end
    for _, pt in cands do
        local lx, lz, ly = pt[1], pt[2], pt[3]
        local d = math.sqrt(dist2(self.mpos.x, self.mpos.z, lx, lz) ^ 2 + (self.mpos.y - ly) ^ 2)
        if d <= LIGHT_DETECT_R and d < bestD and hasLineOfSight(self, self.mpos.x, self.mpos.z, lx, lz, self.mpos.y, ly) then
            bestD = d
            bestLx, bestLz = lx, lz
        end
    end
    if bestD > LIGHT_DETECT_R then
        return 0, 0, 0, false
    end
    local rate = 0.38 + 0.72 * (1 - bestD / LIGHT_DETECT_R)
    if losPlayer and pd3 < LIGHT_DETECT_R then
        return rate, px, pz, false
    end
    return rate, bestLx, bestLz, false
end

-- Pick a patrol waypoint across active zones while circulating rooms and separating multiple monsters.
local function pickWaypoint(self: Game, minDistOpt: number?, monIdOpt: number?): Vec3
    return CoopMod.pickWaypoint(self, minDistOpt, monIdOpt)
end

local function setMonsterState(self: Game, s: number, target: Vec3?)
    self.mstate = s
    self.mstateT = 0
    self.mangle = 0
    self.mStuckT = 0
    self.mProgPos = v3(self.mpos.x, self.mpos.y, self.mpos.z)
    self.mNoProgT = 0
    if target ~= nil then
        self.mtarget = target
    end
    if s == MSTATE.investigate then
        self.mlistenT = 0
    elseif s == MSTATE.search then
        self.mSwirlT = 0
    end
end

local function toggleIntDoor(self: Game, dr: IntDoor, open: boolean, quiet: boolean?)
    dr.open = open
    dr.bashT = 0
    local bx = self.boxes[dr.boxIdx]
    if bx ~= nil then
        bx.collide = not open
        if open then
            -- Swing the wooden leaf flush against the north/west door jamb
            if dr.horiz then
                bx.x = dr.pos.x - 1.38
                bx.z = dr.pos.z + 0.62
                bx.sx = 0.16
                bx.sz = 1.32
            else
                bx.x = dr.pos.x + 0.62
                bx.z = dr.pos.z - 1.38
                bx.sx = 1.32
                bx.sz = 0.16
            end
        else
            bx.x, bx.z = dr.pos.x, dr.pos.z
            bx.sx = if dr.horiz then 2.86 else 0.16
            bx.sz = if dr.horiz then 0.16 else 2.86
        end
    end
    if not quiet then
        sfxAt(self, "breakerClunk", dr.pos.x, dr.pos.z, 14, 0.38, dr.pos.y)
    end
end

local function moveMonster(self: Game, dir: number, speed: number, dt: number, curIdOpt: number?)
    local px, pz = self.mpos.x, self.mpos.z
    local nx = px + math.cos(dir) * speed * dt
    local nz = pz + math.sin(dir) * speed * dt
    nx, nz = collide(self, nx, nz, MON_R, self.mpos.y)
    -- Personal-space separation between monsters so two Wraiths never fuse/clip into one mesh
    local curId = curIdOpt or 1
    for _, other in self.monsters do
        if other.id ~= curId and math.abs(other.pos.y - self.mpos.y) < 1.3 then
            local dx, dz = nx - other.pos.x, nz - other.pos.z
            local md = math.sqrt(dx * dx + dz * dz)
            if md < 1.45 then
                local sx = if md > 0.01 then dx / md else (if curId == 2 then 1 else -1)
                local sz = if md > 0.01 then dz / md else 0
                local push = (1.45 - md) * 0.65
                nx, nz = collide(self, nx + sx * push, nz + sz * push, MON_R, self.mpos.y)
            end
        end
    end
    -- If Wraith encounters a shut Floor 2 interior door, slam it open instead of snagging
    if floorForY(self.mpos.y) == 2 and speed > 0 then
        local bashNeed = if self.mstate == MSTATE.patrol then 1.25 else 0.70
        for _, dr in self.intDoors do
            if not dr.open and dist2(self.mpos.x, self.mpos.z, dr.pos.x, dr.pos.z) < 1.55 then
                dr.bashT += dt
                if dr.bashT >= bashNeed then
                    toggleIntDoor(self, dr, true, false)
                end
            else
                dr.bashT = math.max(0, dr.bashT - dt * 0.5)
            end
        end
    end
    local moved = dist2(px, pz, nx, nz)
    local aheadClear = segmentBlocked(self, nx, nz,
        nx + math.cos(dir) * 0.9, nz + math.sin(dir) * 0.9, MON_R, self.mpos.y) == nil
    if aheadClear and (speed <= 0 or moved > speed * dt * 0.55) then
        self.mStuckT = 0
        self.mangle = lerp(self.mangle, 0, 1 - math.exp(-8 * dt))
    elseif speed > 0 and moved < speed * dt * 0.55 then
        self.mStuckT += dt
        if self.mStuckT > 0.75 then
            self.mStuckT = 0
            self.mangle = 0
        elseif self.mStuckT > 0.18 then
            local hR = segmentBlocked(self, px, pz, px + math.cos(dir + 0.70) * 1.1, pz + math.sin(dir + 0.70) * 1.1, MON_R, self.mpos.y)
            local hL = segmentBlocked(self, px, pz, px + math.cos(dir - 0.70) * 1.1, pz + math.sin(dir - 0.70) * 1.1, MON_R, self.mpos.y)
            local dirSign = if hR == nil then 1 elseif hL == nil then -1 elseif hR >= hL then 1 else -1
            self.mangle = clampN(self.mangle + dirSign * math.rad(35), -math.rad(75), math.rad(75))
        end
    end
    self.mpos.x = nx
    self.mpos.z = nz
    self.mpos.y = groundY(self, nx, nz, self.mpos.y)
end

local function alignLocalDeathCam(self: Game, monPos: Vec3)
    self.hidden = false
    self.flashOn = false
    self.glowHolding = false
    local dx = monPos.x - self.pos.x
    local dz = monPos.z - self.pos.z
    if dx * dx + dz * dz > 0.0001 then
        self.yaw = math.atan2(dx, dz)
    end
    local fx, fz = math.sin(self.yaw), math.cos(self.yaw)
    local targetDist = 1.64
    local hitAhead = segmentBlocked(self, self.pos.x, self.pos.z, self.pos.x + fx * targetDist, self.pos.z + fz * targetDist, 0.24, self.pos.y)
    if hitAhead ~= nil then
        local clearAhead = targetDist * hitAhead - 0.18
        local needBack = math.max(0, targetDist - clearAhead)
        if needBack > 0.01 then
            local backFrac = segmentBlocked(self, self.pos.x, self.pos.z, self.pos.x - fx * needBack, self.pos.z - fz * needBack, 0.24, self.pos.y)
            local backDist = if backFrac ~= nil then math.max(0, needBack * backFrac - 0.16) else needBack
            self.pos.x -= fx * backDist
            self.pos.z -= fz * backDist
            clearAhead += backDist
        end
        targetDist = math.max(1.52, math.min(targetDist, clearAhead))
    end
    self.scareDist = targetDist
end

function L3.onLocalDowned(self: Game, tOpt: number?)
    if self.hidden and self.hiddenSlot > 0 then
        local cl = self.closets[self.hiddenSlot]
        if cl ~= nil then
            if cl.occupiedBy == COOP.myId(self) then cl.occupiedBy = 0 end
            self.pos = v3(cl.exitPos.x, cl.pos.y, cl.exitPos.z)
        end
    end
    self.downed = true
    self.downT = tOpt or 0
    self.hidden = false
    self.hiddenSlot = -1
    self.flashOn = false
    self.glowHolding = false
    self.actKind = ""
    self.actT = 0
    self.actDur = 0
    self.vel = v3(0, 0, 0)
    self.sprinting = false
    self.walkBobAmp = 0
    self.noiseLevel = 0
    COOP.playWorldSfx(self, "jumpscare", self.mpos.x, self.mpos.y, self.mpos.z, 24, 0.72)
end

function L3.onLocalRevived(self: Game)
    self.downed = false
    self.downT = 0
    self.reviveGraceT = 2.8
    self.stamina = 100
    self.noiseLevel = 0
    self.netWarnText = "REVIVED BY TEAMMATE!"
    self.netWarnT = 2.5
end

local function triggerDeath(self: Game, idxOpt: number?, victimOpt: number?)
    local victim = victimOpt or 1
    if self.coopMode and COOP.isPlayerDowned(self, victim) then
        return
    end
    COOP.statBump(self, victim, "downs", 1)
    if self.coopMode and COOP.countAlivePlayers(self) > 1 then
        for _, cl in self.closets do
            if cl.occupiedBy == victim then
                cl.occupiedBy = 0
            end
        end
        if victim == 1 then
            if self.heldItem > 0 then
                COOP.dropItemFor(self, 1, self.pos.x, self.pos.y, self.pos.z, self.yaw, true)
            end
            alignLocalDeathCam(self, self.mpos)
            L3.onLocalDowned(self, 0)
        else
            local gp = COOP.getPartner(self, victim)
            if gp.hidden and gp.hiddenSlot > 0 then
                local cl = self.closets[gp.hiddenSlot]
                if cl ~= nil then
                    gp.pos = v3(cl.exitPos.x, cl.pos.y, cl.exitPos.z)
                end
            end
            if gp.heldItem > 0 then
                COOP.dropItemFor(self, victim, gp.pos.x, gp.pos.y, gp.pos.z, gp.yaw, true)
            end
            gp.downed = true
            gp.downT = 0
            gp.hidden = false
            gp.hiddenSlot = -1
            gp.flashOn = false
            gp.glowHolding = false
            COOP.playWorldSfx(self, "jumpscare", gp.pos.x, gp.pos.y, gp.pos.z, 26, 0.72)
        end
        self.netWarnText = if COOP.hasMod(self, COOP.MOD_PERMADEATH)
            then "TEAMMATE DOWN — HARDCORE PERMADEATH (NO REVIVES)"
            else "TEAMMATE DOWN — REVIVE THEM ([E])!"
        self.netWarnT = 3.5
        setMonsterState(self, MSTATE.patrol, pickWaypoint(self, 12.0, idxOpt or 1))
        return
    end
    COOP.onTeamWipe(self)
    self.phase = PHASE.dead
    self.deadT = 0
    self.killerIdx = idxOpt or 1
    self.deathVictim = victim
    self.downed = false
    self.hidden = false
    self.flashOn = false
    self.glowHolding = false
    if victim == 1 then
        alignLocalDeathCam(self, self.mpos)
    end
    COOP.clearMonsterSurface(self.killerIdx)
    COOP.playWorldSfx(self, "jumpscare", self.mpos.x, self.mpos.y, self.mpos.z, 40, 1.0)
    HospMod.onReset(self)
    stopAll(self)
end

-- Evaluate detection/chase against whichever player (1=Host or 2=Guest) is closest/visible/noisy
function L3.updateSingleMonster(self: Game, dt: number, m: Monster, idx: number)
    if m.pos.y < -5.0 or m.hospNeutralized then
        return
    end
    self.activeMonHospKind = m.hospKind or 0
    if m.hospBayWait then
        -- Wait hunched/pacing visibly inside the breached Containment Bay behind the broken floor-to-ceiling window
        m.state = MSTATE.patrol
        m.stateT += dt
        local home = m.hospHome or m.pos
        local osc = math.sin(self.time * 1.1 + m.id) * 0.55
        local tx, tz = home.x + math.cos(self.time * 0.5) * 0.25, home.z + osc
        local dx, dz = tx - m.pos.x, tz - m.pos.z
        if dx * dx + dz * dz > 0.04 then
            local ang = math.atan2(dz, dx)
            m.pos.x += math.cos(ang) * 0.65 * dt
            m.pos.z += math.sin(ang) * 0.65 * dt
        end
        m.headYaw = math.atan2(-1, 0) -- Facing out the broken window toward the corridor!
        L3.syncActiveMonster(self, m)
        self.activeMonHospKind = m.hospKind or 0
        self.activeMonBayWait = true
        updateWraithAnim(self, dt)
        L3.saveActiveMonster(self, m)
        return
    end
    if (m.hospLeapT or 0) > 0 then
        -- Just spotted/triggered: screech and stand upright inside bay briefly, then charge physically out through the broken glass!
        m.hospLeapT = math.max(0, (m.hospLeapT or 0) - dt)
        m.state = MSTATE.hunt
        m.animCrawl = 0.0
        m.headYaw = math.atan2(-1, 0)
        L3.syncActiveMonster(self, m)
        self.activeMonHospKind = m.hospKind or 0
        updateWraithAnim(self, dt)
        L3.saveActiveMonster(self, m)
        return
    end
    self.mstateT += dt

    local function evalPlayerStim(px: number, py: number, pz: number, yaw: number, pitch: number,
        flashOn: boolean, hidden: boolean, noise: number, activelyMoving: boolean): (boolean, number, boolean, number, number, number, number, boolean)
        local pd = dist2(self.mpos.x, self.mpos.z, px, pz)
        local sameHeight = math.abs(self.mpos.y - py) < 1.35
        if not hidden and sameHeight and pd < CATCH_DIST then
            return true, pd, true, 0, 0, 0, 0, false
        end
        local monX, _, monZ, monY = COOP.monsterEye(self)
        local los = hasLineOfSight(self, monX, monZ, px, pz, monY, py)
        if self.cfg.coop and m.id == 3 and floorForY(py) == 1 then
            return false, pd, false, 0, 0, 0, 4.0, false
        end
        local hearR = if los then HEAR_OPEN else HEAR_WALL
        local hearing = (sameHeight or los) and noise >= 1 and pd < hearR
        local lRate, ltx, ltz, directBeam = 0, 0, 0, false
        if m.hospKind ~= HospMod.KIND.limper then
            lRate, ltx, ltz, directBeam = senseLightFor(self, px, py, pz, yaw, pitch, flashOn, hidden, pd, los)
            if not directBeam and not hidden then
                local sightRate = COOP.monsterSightRate(self, monX, monY, monZ, px, py, pz, pd, los, activelyMoving)
                if sightRate > lRate then
                    lRate, ltx, ltz = sightRate, px, pz
                end
            end
        end
        return false, pd, hearing, lRate, ltx, ltz, (if los then 0 else 4.0), directBeam
    end

    local p1Moving = not self.hidden and not self.downed and (self.vel.x * self.vel.x + self.vel.z * self.vel.z) > 0.25
    local c1, pd1, hear1, lr1, lx1, lz1, pen1, dir1 = false, 999, false, 0, 0, 0, 4.0, false
    if not self.downed and (self.reviveGraceT or 0) <= 0 then
        c1, pd1, hear1, lr1, lx1, lz1, pen1, dir1 = evalPlayerStim(self.pos.x, self.pos.y, self.pos.z,
            self.yaw, self.pitch, self.flashOn, self.hidden, self.noiseLevel, p1Moving)
    end
    if c1 then
        L3.saveActiveMonster(self, m)
        triggerDeath(self, idx, 1)
        return
    end

    local tPos: Vec3 = self.pos
    local pd: number = pd1
    local hearingFast: boolean = hear1
    local lightRate: number, ltx: number, ltz: number, directAggro: boolean = lr1, lx1, lz1, dir1
    COOP.setStimPid(self, 1)

    if self.coopMode then
        local score1 = if hear1 or lr1 > 0 then (30 - pd1 - pen1) else -100
        local fnEval: (any, any, Vec3, number, boolean, number, number, number, boolean, number) -> (number, Vec3, number, boolean, number, number, number, boolean) = COOP.evalRemoteStimAll
        local cVic: number
        cVic, tPos, pd, hearingFast, lightRate, ltx, ltz, directAggro = fnEval(
            self, evalPlayerStim, tPos, pd, hearingFast, lightRate, ltx, ltz, directAggro, score1)
        if cVic > 0 then
            L3.saveActiveMonster(self, m)
            triggerDeath(self, idx, cVic)
            return
        end
    end

    local nmLockHunt = self.nightmare and m.watchHostile and m.watchSlot > 0
    local isStalker = (m.hospKind == HospMod.KIND.stalker)

    -- 1) sound: walking/running too fast for too long within hearing range (Stalker ignores sound; driven purely by sight & darkness)
    if hearingFast and not nmLockHunt and not isStalker then
        m.listenMax = if COOP.hasMod(self, COOP.MOD_PARANOID) then 4.2 else 3.2
        m.watchSlot = 0
        m.watchHostile = false
        if self.mstate == MSTATE.patrol or self.mstate == MSTATE.search or self.mstate == MSTATE.peek then
            setMonsterState(self, MSTATE.investigate, v3(tPos.x, tPos.y, tPos.z))
        elseif self.mstate == MSTATE.investigate then
            if dist2(self.mtarget.x, self.mtarget.z, tPos.x, tPos.z) > 1.5 then
                self.mangle = 0
            end
            self.mtarget = v3(tPos.x, tPos.y, tPos.z)
            self.mlistenT = 0
            if pd < 7.0 then
                setMonsterState(self, MSTATE.hunt, v3(tPos.x, tPos.y, tPos.z))
                COOP.onHuntAggro(self)
                COOP.playWorldSfx(self, "huntCue", self.mpos.x, self.mpos.y, self.mpos.z, 30, 1.0)
            end
        else
            if dist2(self.mtarget.x, self.mtarget.z, tPos.x, tPos.z) > 1.5 then
                self.mangle = 0
            end
            self.mtarget = v3(tPos.x, tPos.y, tPos.z)
        end
    end

    -- 2) light: direct beam hits or lit Floor 1 LOS trigger immediate hunt; wall spill builds exposure
    if lightRate > 0 and not nmLockHunt and not isStalker then
        m.listenMax = if COOP.hasMod(self, COOP.MOD_PARANOID) then 4.2 else 3.2
        self.lightExposure = if directAggro then 1.0 else math.min(1, self.lightExposure + lightRate * dt)
        self.lightPos = v3(ltx, tPos.y, ltz)
        if self.lightExposure >= LIGHT_HUNT_AT then
            m.watchSlot = 0
            m.watchHostile = false
            if self.mstate ~= MSTATE.hunt then
                setMonsterState(self, MSTATE.hunt, v3(ltx, tPos.y, ltz))
                COOP.onHuntAggro(self)
                COOP.playWorldSfx(self, "huntCue", self.mpos.x, self.mpos.y, self.mpos.z, 30, 1.0)
            else
                if dist2(self.mtarget.x, self.mtarget.z, ltx, ltz) > 1.5 then
                    self.mangle = 0
                end
                self.mtarget = v3(ltx, tPos.y, ltz)
            end
        elseif self.lightExposure >= LIGHT_INVESTIGATE_AT then
            m.watchSlot = 0
            m.watchHostile = false
            if self.mstate == MSTATE.patrol or self.mstate == MSTATE.search or self.mstate == MSTATE.peek then
                setMonsterState(self, MSTATE.investigate, v3(ltx, tPos.y, ltz))
            elseif self.mstate == MSTATE.investigate then
                if dist2(self.mtarget.x, self.mtarget.z, ltx, ltz) > 1.5 then
                    self.mangle = 0
                end
                self.mtarget = v3(ltx, tPos.y, ltz)
                self.mlistenT = 0
            end
        end
    else
        self.lightExposure = math.max(0, self.lightExposure - LIGHT_DECAY * dt)
    end

    -- 3) locker chase yank (Nightmare) or stand-and-stare locker peek (Normal + rare patrol curiosity)
    if COOP.stepMonsterLocker(self, dt, m, idx) then
        return
    end
    -- 4) wall & ceiling surface crawling (stays crawling fast on walls/ceiling; only stands upright to sprint on ground)
    if (m.hospKind == nil or m.hospKind == HospMod.KIND.wraith) and COOP.stepMonsterSurface(self, dt, m, pd, nmLockHunt) then
        updateWraithAnim(self, dt)
        return
    end

    local dir, speed = 0, 0
    if self.mstate == MSTATE.patrol then
        COOP.stepMonsterPatrolPeek(self, dt, m)
        local td = dist2(self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z)
        local tSame = math.abs(self.mpos.y - self.mtarget.y) < 1.2
        local tZone = if floorForY(self.mtarget.y) == 1 then 1 elseif COOP.isL3Z(self, self.mtarget.z) then 3 else 2
        local mZone = if floorForY(self.mpos.y) == 1 then 1 elseif COOP.isL3Z(self, self.mpos.z) then 3 else 2
        local patTimeout = if tSame and tZone == mZone then 18.0 else 42.0
        if (td < 0.8 and tSame) or self.mstateT > patTimeout then
            if self.mstateT > 2.5 then
                m.watchSlot = 0
                m.watchHostile = false
                self.mtarget = pickWaypoint(self, 5.0, m.id)
                self.mstateT = 0
            end
        else
            local sx, sz = nextMazeStep(self, self.mpos.x, self.mpos.y, self.mpos.z, self.mtarget.x, self.mtarget.y, self.mtarget.z)
            dir, speed = math.atan2(sz - self.mpos.z, sx - self.mpos.x), MON_SPEED[MSTATE.patrol]
        end
    elseif self.mstate == MSTATE.peek then
        local cl: Closet? = self.closets[m.watchSlot]
        if cl == nil or self.mstateT >= (m.listenMax or 2.8) then
            m.watchSlot = 0
            m.watchHostile = false
            m.peekCd = 15 + math.random() * 11
            setMonsterState(self, MSTATE.patrol, pickWaypoint(self, 9.0, m.id))
        else
            local sx, sz = COOP.lockerStandSpot(cl)
            local lk = 1 - math.exp(-5.0 * dt)
            self.mpos.x = lerp(self.mpos.x, sx, lk)
            self.mpos.z = lerp(self.mpos.z, sz, lk)
            local lookYaw = math.atan2(cl.pos.x - self.mpos.x, cl.pos.z - self.mpos.z)
            self.mheadYaw = angleLerp(self.mheadYaw, lookYaw, 1 - math.exp(-9 * dt))
            speed = 0
        end
    elseif self.mstate == MSTATE.investigate then
        local td = dist2(self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z)
        local tSame = math.abs(self.mpos.y - self.mtarget.y) < 1.2
        local lMax = m.listenMax or 3.2
        if (td < 1.25 and tSame) or self.mstateT > (8.0 + lMax) then
            self.mlistenT += dt
            if hearingFast and pd < 7.0 then
                setMonsterState(self, MSTATE.hunt, v3(tPos.x, tPos.y, tPos.z))
                COOP.onHuntAggro(self)
                COOP.playWorldSfx(self, "huntCue", self.mpos.x, self.mpos.y, self.mpos.z, 30, 1.0)
            elseif self.mlistenT > lMax or self.mstateT > (9.2 + lMax) then
                m.listenMax = 3.2
                setMonsterState(self, MSTATE.patrol)
                self.mtarget = pickWaypoint(self, 9.0, m.id)
            end
        else
            if td < 2.2 and self.mangle ~= 0 then
                self.mlistenT += dt
            end
            if self.mlistenT > lMax then
                m.listenMax = 3.2
                setMonsterState(self, MSTATE.patrol)
                self.mtarget = pickWaypoint(self, 9.0, m.id)
            else
                local sx, sz = nextMazeStep(self, self.mpos.x, self.mpos.y, self.mpos.z, self.mtarget.x, self.mtarget.y, self.mtarget.z)
                dir, speed = math.atan2(sz - self.mpos.z, sx - self.mpos.x), MON_SPEED[MSTATE.investigate]
            end
        end
    elseif self.mstate == MSTATE.hunt then
        local td = dist2(self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z)
        local tSame = math.abs(self.mpos.y - self.mtarget.y) < 1.2
        if ((td < 0.55 and tSame) or self.mstateT > 12.0) and lightRate == 0 and not hearingFast then
            setMonsterState(self, MSTATE.search)
        else
            local sx, sz
            if td < 6.5 and tSame and segmentBlocked(self, self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z, MON_R, self.mpos.y) == nil then
                sx, sz = steerAroundProps(self, self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z, self.mpos.y)
            else
                sx, sz = nextMazeStep(self, self.mpos.x, self.mpos.y, self.mpos.z, self.mtarget.x, self.mtarget.y, self.mtarget.z)
            end
            dir, speed = math.atan2(sz - self.mpos.z, sx - self.mpos.x), MON_SPEED[MSTATE.hunt]
        end
    else
        self.mSwirlT += dt
        local td = dist2(self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z)
        local tSame = math.abs(self.mpos.y - self.mtarget.y) < 1.2
        if self.mSwirlT > 4.2 then
            setMonsterState(self, MSTATE.patrol)
            self.mtarget = pickWaypoint(self, 9.0, m.id)
        elseif td > 0.65 and tSame and self.mSwirlT < 1.2 then
            local sx, sz = steerAroundProps(self, self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z, self.mpos.y)
            dir, speed = math.atan2(sz - self.mpos.z, sx - self.mpos.x), MON_SPEED[MSTATE.search]
        else
            local base = math.atan2(self.mtarget.z - self.mpos.z, self.mtarget.x - self.mpos.x)
            local ang = base + self.mSwirlT * 1.1
            local wx = self.mpos.x + math.cos(ang) * 2.0
            local wz = self.mpos.z + math.sin(ang) * 2.0
            local sx, sz = steerAroundProps(self, self.mpos.x, self.mpos.z, wx, wz, self.mpos.y)
            dir, speed = math.atan2(sz - self.mpos.z, sx - self.mpos.x), MON_SPEED[MSTATE.search]
        end
    end

    if m.hospKind == HospMod.KIND.crawler then
        if speed > 0 then
            local avgSpeed = if self.mstate == MSTATE.hunt then 0.56 elseif self.mstate == MSTATE.investigate then 0.46 else 0.34
            local cadence = 1.0
            if self.wraithDragCrawl ~= nil then
                local _, _, cVal = Anim.sampleRootDrag(self.wraithDragCrawl, self.crawlTime)
                cadence = cVal
            end
            speed = avgSpeed * cadence
        end
        self.animCrawl = 1.0
        if pd < 3.6 and self.mstate ~= MSTATE.hunt and not self.hidden and p1Moving then
            setMonsterState(self, MSTATE.hunt, v3(tPos.x, tPos.y, tPos.z))
            COOP.playWorldSfx(self, "huntCue", self.mpos.x, self.mpos.y, self.mpos.z, 36, 0.90)
            loudSound(self, self.mpos.x, self.mpos.z, 38, self.mpos.y)
        end
    elseif m.hospKind == HospMod.KIND.limper then
        if speed > 0 then
            speed = if self.mstate == MSTATE.hunt then 1.88 elseif self.mstate == MSTATE.investigate then 1.55 else 1.18
        end
        self.animCrawl = 0.0
    elseif m.hospKind == HospMod.KIND.stalker then
        self.animCrawl = 0.0
        -- Only perceive players within actual clear line-of-sight (never wallhack across rooms or closed CCTV!)
        local monX, _, monZ, monY = COOP.monsterEye(self)
        local stalkLos, stalkD, stalkPos: Vec3? = false, 999, nil
        if not self.downed and not self.hidden and math.abs(self.mpos.y - self.pos.y) < 1.35 then
            local d1 = dist2(self.mpos.x, self.mpos.z, self.pos.x, self.pos.z)
            if d1 < 22.0 and hasLineOfSight(self, monX, monZ, self.pos.x, self.pos.z, monY, self.pos.y) then
                stalkLos, stalkD, stalkPos = true, d1, v3(self.pos.x, self.pos.y, self.pos.z)
            end
        end
        if self.coopMode then
            for _, rp in COOP.remotePlayers(self) do
                if not rp.downed and not rp.hidden and math.abs(self.mpos.y - rp.pos.y) < 1.35 then
                    local dr = dist2(self.mpos.x, self.mpos.z, rp.pos.x, rp.pos.z)
                    if dr < 22.0 and dr < stalkD and hasLineOfSight(self, monX, monZ, rp.pos.x, rp.pos.z, monY, rp.pos.y) then
                        stalkLos, stalkD, stalkPos = true, dr, v3(rp.pos.x, rp.pos.y, rp.pos.z)
                    end
                end
            end
        end
        local obs, obsPx, obsPz = HospMod.isStalkerObserved(self, self.mpos.x, self.mpos.y, self.mpos.z)
        if stalkLos and stalkPos ~= nil then
            m.hospStalkMem = 4.5
            m.hospStalkPos = stalkPos
        elseif not obs then
            m.hospStalkMem = math.max(0, (m.hospStalkMem or 0) - dt)
        end
        if obs then
            m.stalkerFrozen = true
            speed = 0
            self.mheadYaw = math.atan2(obsPx - self.mpos.x, obsPz - self.mpos.z)
        else
            m.stalkerFrozen = false
            local memPos = m.hospStalkPos
            if (m.hospStalkMem or 0) > 0 and memPos ~= nil and self.mNoProgT > 0.65 then
                -- Blocked by a closed door or wall (e.g. CCTV room): drop aggro instead of sprinting against the door
                m.hospStalkMem = 0
                m.hospStalkPos = nil
                setMonsterState(self, MSTATE.patrol, pickWaypoint(self, 8.0, m.id))
            end
            if (m.hospStalkMem or 0) > 0 and m.hospStalkPos ~= nil then
                local gp = m.hospStalkPos :: Vec3
                if not stalkLos and dist2(self.mpos.x, self.mpos.z, gp.x, gp.z) < 0.95 then
                    m.hospStalkMem = 0
                    m.hospStalkPos = nil
                    setMonsterState(self, MSTATE.patrol, pickWaypoint(self, 8.0, m.id))
                    speed = 0.90
                else
                    local anotherHunting = false
                    for _, om in self.monsters do
                        if om.id ~= m.id and not om.hospNeutralized and om.state == MSTATE.hunt
                            and dist2(om.pos.x, om.pos.z, gp.x, gp.z) < 9.5 then
                            anotherHunting = true
                            break
                        end
                    end
                    local sx, sz = nextMazeStep(self, self.mpos.x, self.mpos.y, self.mpos.z, gp.x, gp.y, gp.z)
                    dir = math.atan2(sz - self.mpos.z, sx - self.mpos.x)
                    self.mangle = 0
                    if anotherHunting and stalkD > 7.0 then
                        speed = 1.45
                        self.mstate = MSTATE.investigate
                    else
                        speed = 3.55
                        self.mstate = MSTATE.hunt
                    end
                end
            else
                if self.mstate ~= MSTATE.patrol then
                    setMonsterState(self, MSTATE.patrol, pickWaypoint(self, 6.0, m.id))
                end
                speed = if speed > 0 then 0.90 else 0
            end
        end
    elseif m.id == 2 and speed > 0 and self.mstate ~= MSTATE.hunt then
        speed *= (if self.mstate == MSTATE.investigate then 0.94 else 0.89)
    elseif m.id == 3 and speed > 0 and self.mstate ~= MSTATE.hunt then
        speed *= 0.96
    end
    if self.nightmare and speed > 0 then
        speed *= 1.15
    end
    if COOP.hasMod(self, COOP.MOD_PARANOID) and speed > 0 then
        speed *= 1.12
    end
    if not self.cfg.coop and speed > 0 then
        speed *= self.modMechanics.monsterSpeedMultiplier
    end
    if m.hospKind == HospMod.KIND.limper then
        HospMod.stepDoorOpening(self, m, speed, dt)
    end
    local moveDir = dir + self.mangle
    if speed > 0 then
        local faceYaw = math.atan2(math.cos(moveDir), math.sin(moveDir))
        self.mheadYaw = angleLerp(self.mheadYaw, faceYaw, 1 - math.exp(-8 * dt))
    end
    local prevMx, prevMz = self.mpos.x, self.mpos.z
    moveMonster(self, moveDir, speed, dt, m.id)
    local actualDisp = dist2(prevMx, prevMz, self.mpos.x, self.mpos.z)
    local animSpeed = if speed <= 0.05 or (dt > 0.001 and actualDisp < 0.12 * speed * dt) then 0 else speed
    m.hospMoveSpeed = animSpeed

    if speed > 0 then
        if dist2(self.mpos.x, self.mpos.z, self.mProgPos.x, self.mProgPos.z) > 0.45
            or math.abs(self.mpos.y - self.mProgPos.y) > 0.45 then
            self.mProgPos = v3(self.mpos.x, self.mpos.y, self.mpos.z)
            self.mNoProgT = 0
            if m.lastRescuePos ~= nil and dist2(self.mpos.x, self.mpos.z, m.lastRescuePos.x, m.lastRescuePos.z) > 1.8 then
                m.stuckRescue = 0
            end
        else
            self.mNoProgT += dt
            local noProgLimit = if m.hospKind == HospMod.KIND.crawler then 3.2 else 1.25
            if self.mNoProgT > noProgLimit then
                COOP.clearPathMemoFor(m.id)
                local sameSpot = m.lastRescuePos ~= nil and dist2(self.mpos.x, self.mpos.z, m.lastRescuePos.x, m.lastRescuePos.z) < 1.15
                m.stuckRescue = if sameSpot then ((m.stuckRescue or 0) + 1) else 1
                m.lastRescuePos = v3(self.mpos.x, self.mpos.y, self.mpos.z)
                if (m.stuckRescue or 0) >= 2 then
                    local nx, nz = COOP.nudgeToOpenNav(self, self.mpos.x, self.mpos.y, self.mpos.z, (m.hospKind or 0) == 2)
                    if dist2(nx, nz, self.mpos.x, self.mpos.z) > 0.08 then
                        self.mpos.x, self.mpos.z = collide(self, nx, nz, MON_R, self.mpos.y)
                    elseif m.hospHome ~= nil then
                        self.mpos.x, self.mpos.z = m.hospHome.x, m.hospHome.z
                    end
                    m.stuckRescue = 0
                end
                self.mangle = 0
                self.mStuckT = 0
                self.mNoProgT = 0
                self.mProgPos = v3(self.mpos.x, self.mpos.y, self.mpos.z)
                if self.mstate == MSTATE.patrol or (m.stuckRescue == 0 and self.mstate ~= MSTATE.peek) then
                    setMonsterState(self, MSTATE.patrol, pickWaypoint(self, 6.0, m.id))
                elseif self.mstate == MSTATE.search or self.mstate == MSTATE.investigate or self.mstate == MSTATE.hunt then
                    m.listenMax = 3.2
                    setMonsterState(self, MSTATE.patrol, pickWaypoint(self, 9.0, m.id))
                end
            end
        end
    else
        self.mNoProgT = 0
        self.mProgPos = v3(self.mpos.x, self.mpos.y, self.mpos.z)
    end

    local stride = 1.08
    if self.mstate == MSTATE.hunt then
        stride = 1.45
    elseif self.mstate == MSTATE.investigate then
        stride = 1.32
    elseif self.mstate == MSTATE.search then
        stride = 1.20
    end
    if animSpeed > 0.05 then
        self.mStepPhase += animSpeed * dt
        if self.mStepPhase > stride then
            self.mStepPhase = 0
            local localDist = dist2(self.mpos.x, self.mpos.z, self.pos.x, self.pos.z) + math.abs(self.mpos.y - self.pos.y) * 1.8
            local maxShakeR = if self.mstate == MSTATE.hunt then 15.5 else 10.5
            if localDist < maxShakeR then
                local amt = (1 - localDist / maxShakeR) * (if self.mstate == MSTATE.hunt then 0.85 else 0.42)
                self.stepShake = math.min(1.0, math.max(self.stepShake or 0, amt))
                self.stepShakeDir = -(self.stepShakeDir or 1)
            end
            local mInWater = floorForY(self.mpos.y) == 2 and COOP.isL3Z(self, self.mpos.z) and not L3.isOnDrySpot(self, self.mpos.x, self.mpos.z)
            if mInWater then
                sfxAt(self, "monWade", self.mpos.x, self.mpos.z, 26, if self.mstate == MSTATE.hunt then 0.96 else 0.72, self.mpos.y)
                if self.mstate == MSTATE.hunt then
                    sfxAt(self, "monStepFast", self.mpos.x, self.mpos.z, 26, 0.45, self.mpos.y)
                end
            else
                sfxAt(self, if self.mstate == MSTATE.hunt then "monStepFast" else "monStepPatrol",
                    self.mpos.x, self.mpos.z, 26, 1.0, self.mpos.y)
            end
        end
    else
        self.mStepPhase = 0
    end
    self.activeMonHospKind = m.hospKind or 0
    self.activeMonFrozen = (m.hospKind == HospMod.KIND.stalker and (m.stalkerFrozen == true or animSpeed < 0.15))
    self.activeMonSpeed = animSpeed
    updateWraithAnim(self, dt)
    self.activeMonHospKind = 0
    self.activeMonFrozen = false
    self.activeMonSpeed = nil
end

local function updateMonster(self: Game, dt: number)
    if self.phase ~= PHASE.play then
        return
    end
    local bestIdx, bestD = 1, math.huge
    for idx, m in self.monsters do
        if m.pos.y < -5.0 then
            continue
        end
        L3.syncActiveMonster(self, m)
        L3.updateSingleMonster(self, dt, m, idx)
        L3.saveActiveMonster(self, m)
        if self.phase ~= PHASE.play then
            return
        end
        local d = dist2(m.pos.x, m.pos.z, self.pos.x, self.pos.z) + math.abs(m.pos.y - self.pos.y) * 1.6
        if d < bestD then
            bestD = d
            bestIdx = idx
        end
    end
    local nearest = self.monsters[bestIdx]
    if nearest ~= nil then
        L3.syncActiveMonster(self, nearest)
    end
end

function COOP.playWorldSfx(self: Game, name: string, wx: number, wy: number, wz: number, rad: number, vol: number)
    sfxAt(self, name, wx, wz, rad, vol, wy)
    if self.coopMode and self.netRole == "host" then
        self.txSfxSeq += 1
        self.txSfxName = name
        self.txSfxX = wx
        self.txSfxY = wy
        self.txSfxZ = wz
        self.txSfxRad = rad
        self.txSfxVol = vol
    end
end

local function escapeLocksCleared(self: Game): number
    local n = 0
    if self.puz.fuseInserted then n += 1 end
    if self.puz.escapeChainCut then n += 1 end
    if self.puz.escapePlanksRemoved then n += 1 end
    if self.puz.deadboltUnlocked then n += 1 end
    return n
end

local function itemSelectable(self: Game, it: Item): boolean
    if it.heldBy ~= 0 or self.heldItem == it.id then
        return false
    end
    if self.coopMode then
        for _, rp in COOP.remotePlayers(self) do
            if rp.heldItem == it.id then
                return false
            end
        end
    end
    if it.id == 5 and not self.puz.closetOpen then
        return false
    end
    if it.id == 6 and not self.puz.safeOpen then
        return false
    end
    if it.id == 9 or (it.id == 10 and self.hosp ~= nil and self.hosp.activeFuse ~= 0) then
        return false
    end
    return true
end

local function shrinkTagged(self: Game, tag: string, clearCollide: boolean)
    for _, b in self.boxes do
        if b.tag == tag then
            b.sx, b.sy, b.sz = 0.01, 0.01, 0.01
            if clearCollide then
                b.collide = false
            end
        end
    end
end

-- Apply progression state up to unlocked level (shared by checkpoint respawn & devSkip)
function L3.applyLevelUnlocks(self: Game, level: number, openStairDoor: boolean)
    COOP.applyLevelUnlocks(self, level, openStairDoor)
end

function COOP.getHeld(self: Game, actorId: number): number
    local myId = COOP.myId(self)
    return if actorId == myId then self.heldItem else COOP.getPartner(self, actorId).heldItem
end

function COOP.setHeld(self: Game, actorId: number, itemId: number)
    local myId = COOP.myId(self)
    if actorId == myId then
        self.heldItem = itemId
    else
        COOP.getPartner(self, actorId).heldItem = itemId
    end
end

function COOP.dropItemFor(self: Game, actorId: number, px: number, py: number, pz: number, yaw: number, quiet: boolean?)
    local hid = COOP.getHeld(self, actorId)
    if hid == 0 then return end
    local it = self.items[hid]
    if it ~= nil then
        local dx = px + math.sin(yaw) * 0.48
        local dz = pz + math.cos(yaw) * 0.48
        dx, dz = collide(self, dx, dz, 0.16, py)
        local dy = groundY(self, dx, dz, py) + math.max(0.06, it.sy * 0.5)
        it.pos = v3(dx, dy, dz)
        it.heldBy = 0
        local bx = self.boxes[it.boxIdx]
        if bx ~= nil then
            bx.x, bx.y, bx.z = dx, dy, dz
            bx.sx, bx.sy, bx.sz = it.sx, it.sy, it.sz
            bx.floor = floorForY(dy)
        end
        if not quiet then
            COOP.playWorldSfx(self, "breakerClunk", dx, dy, dz, 10, 0.22)
            loudSound(self, dx, dz, 10, dy)
        end
    end
    COOP.setHeld(self, actorId, 0)
end

local function dropHeldItem(self: Game, quiet: boolean?)
    if self.netRole == "guest" then
        self.guestDropSeq += 1
        return
    end
    COOP.dropItemFor(self, 1, self.pos.x, self.pos.y, self.pos.z, self.yaw, quiet)
end

function COOP.pickUpItemFor(self: Game, actorId: number, it: Item, px: number, py: number, pz: number, yaw: number)
    if it.heldBy ~= 0 then return end
    if COOP.getHeld(self, actorId) ~= 0 then
        COOP.dropItemFor(self, actorId, px, py, pz, yaw, true)
    end
    COOP.setHeld(self, actorId, it.id)
    it.heldBy = actorId
    local bx = self.boxes[it.boxIdx]
    if bx ~= nil then
        bx.x, bx.y, bx.z = 0, -10, 0
        bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01
    end
    COOP.playWorldSfx(self, "flashClick", px, py, pz, 6, 0.45)
end

local function nearHideSpot(px: number, py: number, pz: number, cl: Closet): boolean
    if math.abs(py - cl.pos.y) > 1.8 then
        return false
    end
    if cl.kind == "bench" then
        return math.abs(px - cl.pos.x) < cl.sx * 0.5 + 0.85 and math.abs(pz - cl.pos.z) < cl.sz * 0.5 + 0.85
    end
    return dist2(px, pz, cl.prompt.x, cl.prompt.z) < 1.5
end

local function flipBreaker(self: Game, br: Breaker)
    if br.on then return end
    br.on = true
    self.breakersOn += 1
    COOP.playWorldSfx(self, "breakerClunk", br.pos.x, br.pos.y, br.pos.z, 18, 1.0)
    local notHunting = self.mstate ~= MSTATE.hunt
    loudSound(self, br.pos.x, br.pos.z, 100, br.pos.y)
    if notHunting then
        COOP.playWorldSfx(self, "huntCue", self.mpos.x, self.mpos.y, self.mpos.z, 60, if self.breakersOn >= self.cfg.breakerGoal then 0.65 else 0.45)
    end
    local ledTag = "brLed" .. tostring(br.ledIdx + 1)
    for _, b in self.boxes do
        if b.tag == ledTag then
            b.flag = 1
        end
    end
    if self.cfg.coop and self.breakersOn == 3 and self.monsters[2] ~= nil and self.monsters[2].pos.y < -5.0 then
        local m2 = self.monsters[2]
        m2.pos = v3(40.5, 0, 7.5)
        m2.progPos = v3(40.5, 0, 7.5)
        m2.target = v3(31.5, 0, 7.5)
        m2.state = MSTATE.investigate
        m2.stateT = 0
        m2.listenT = 0
        COOP.playWorldSfx(self, "huntCue", m2.pos.x, m2.pos.y, m2.pos.z, 70, 0.75)
        self.netWarnText = "A SECOND THREAT AWAKENED!"
        self.netWarnT = 3.2
    end
    if self.breakersOn >= self.cfg.breakerGoal then
        self.signOn = true
        self.doorUnlocked = true
        self.powerSurgeT = 2.2
        self.netWarnText = "POWER SURGE — LIGHTS ON (FREEZE OR HIDE!)"
        self.netWarnT = 4.2
        if not COOP.noCheckpoints(self) and self.checkpointLevel < 2 then
            self.checkpointLevel = 2
            self.cpNoticeT = 3.2
        end
        local dp = self.cfg.doorPos
        COOP.playWorldSfx(self, "exitBuzzer", dp.x, 0, dp.z, 60, 0.4)
    end
end

local function doHide(self: Game, slot: number)
    local cl = self.closets[slot]
    if cl == nil then return end
    local myId = COOP.myId(self)
    if self.coopMode and cl.occupiedBy ~= 0 and cl.occupiedBy ~= myId then
        sfxAt(self, "breakerClunk", cl.pos.x, cl.pos.z, 8, 0.35, cl.pos.y)
        self.netWarnText = "OCCUPIED! SPOT TAKEN"
        self.netWarnT = 1.6
        return
    end
    local preX, preY, preZ = self.pos.x, self.pos.y, self.pos.z
    cl.occupiedBy = myId
    local cy = cl.pos.y
    self.hidden = true
    self.hiddenSlot = slot
    self.hideDoorT = 0
    self.flashOn = false
    self.glowHolding = false
    self.seenEntering = false
    self.actKind = ""
    self.actT = 0
    self.actDur = 0
    self.actArmRaise = 0
    self.lightExposure = 0
    self.noiseLevel = 0
    if cl.kind == "bench" then
        local dx, dz = self.pos.x - cl.pos.x, self.pos.z - cl.pos.z
        if math.abs(dz) * cl.sx >= math.abs(dx) * cl.sz then
            local sgn = if dz >= 0 then 1 else -1
            cl.exitPos = v3(clampN(self.pos.x, cl.pos.x - cl.sx * 0.4, cl.pos.x + cl.sx * 0.4), cy, cl.pos.z + sgn * (cl.sz * 0.5 + 0.52))
            cl.faceYaw = if sgn > 0 then 0 else math.pi
        else
            local sgn = if dx >= 0 then 1 else -1
            cl.exitPos = v3(cl.pos.x + sgn * (cl.sx * 0.5 + 0.52), cy, clampN(self.pos.z, cl.pos.z - cl.sz * 0.4, cl.pos.z + cl.sz * 0.4))
            cl.faceYaw = if sgn > 0 then math.pi / 2 else -math.pi / 2
        end
        sfxAt(self, "monStepPatrol", cl.pos.x, cl.pos.z, 8, 0.25, cy)
    else
        cl.exitPos = v3(cl.prompt.x, cy, cl.prompt.z)
        sfxAt(self, "breakerClunk", cl.pos.x, cl.pos.z, 10, 0.22, cy)
    end
    if self.netRole ~= "guest" then
        COOP.onPlayerEnteredHideSpot(self, slot, myId, preX, preY, preZ)
    end
    self.pos = v3(cl.pos.x, cy, cl.pos.z)
    if cl.kind == "bench" then
        L3.hideFromX, L3.hideFromY, L3.hideFromZ = preX, preY + 1.6, preZ
        L3.hideBenchT = 0
        L3.leaveBenchT = 1
        self.pitch = clampN(self.pitch, -0.50, 0.35)
        L3.triggerLeftArm(self, "locker", 0.28)
    else
        L3.hideBenchT = 1
        self.yaw = cl.faceYaw
        self.pitch = 0
    end
    self.vel = v3(0, 0, 0)
end

local function doLeave(self: Game)
    local myId = COOP.myId(self)
    local cl = self.closets[self.hiddenSlot]
    if cl ~= nil and cl.occupiedBy == myId then
        cl.occupiedBy = 0
    end
    self.hidden = false
    self.hiddenSlot = -1
    self.hideDoorT = 0
    self.seenEntering = false
    self.noiseLevel = 0
    self.lightExposure = 0
    self.lightPos = v3(self.pos.x, self.pos.y, self.pos.z)
    self.walkBobPhase = 0
    self.walkBobAmp = 0
    L3.playerWalkT = 0
    L3.dryStepT = 0.35
    L3.wadeVolTarget = 0
    if cl ~= nil then
        local ex = COOP.pickSafeExit(self, cl)
        if cl.kind == "bench" then
            L3.leaveFromX, L3.leaveFromY, L3.leaveFromZ = cl.pos.x, cl.pos.y + 0.42, cl.pos.z
            L3.leaveBenchT = 0
            L3.hideBenchT = 1
        else
            L3.leaveBenchT = 1
            self.yaw = cl.faceYaw
        end
        self.pos = v3(ex.x, cl.pos.y, ex.z)
    end
    self.vel = v3(0, 0, 0)
    self.prevGroundY = self.pos.y
    L3.triggerLeftArm(self, "locker", 0.36)
end

function COOP.spawnGlowstick(self: Game, startPos: Vec3, vx: number, vy: number, vz: number, yaw: number)
    if #self.liveGlows >= 4 then
        table.remove(self.liveGlows, 1)
    end
    self.liveGlows[#self.liveGlows + 1] = {
        pos = startPos, vel = v3(vx, vy, vz),
        rot = v3(math.random() * 6.28, yaw, 0),
        spin = v3(6.5 + math.random() * 5, 4.5 + math.random() * 5, 0),
        life = 20.0, maxLife = 20.0, bounced = false,
    }
    COOP.playWorldSfx(self, "crunch", startPos.x, startPos.y, startPos.z, 10, 0.35)
end

function L3.handleGlowstickAction(self: Game)
    if (self.phase ~= PHASE.play and not COOP.inLobby(self)) or self.downed then return end
    if self.glowSticks <= 0 and not self.glowHolding then
        return
    end
    if not self.glowHolding then
        if self.hidden then
            doLeave(self)
        end
        self.glowHolding = true
        self.flashOn = false
        sfxAt(self, "flashClick", self.pos.x, self.pos.z, 6, 0.55)
    else
        self.glowHolding = false
        local eye = v3(self.pos.x, self.pos.y + 1.56, self.pos.z)
        local fwd, right, up = camBasis(self.yaw, self.pitch)
        local startPos = v3(
            eye.x + fwd.x * 0.44 - right.x * 0.14 - up.x * 0.08,
            eye.y + fwd.y * 0.44 - right.y * 0.14 - up.y * 0.08,
            eye.z + fwd.z * 0.44 - right.z * 0.14 - up.z * 0.08
        )
        local throwSpeed = 11.8
        local vx = fwd.x * throwSpeed + self.vel.x * 0.30
        local vy = fwd.y * throwSpeed + 3.1
        local vz = fwd.z * throwSpeed + self.vel.z * 0.30
        if self.netRole == "guest" then
            self.guestThrowVel = v3(vx, vy, vz)
            self.guestThrowSeq += 1
        else
            self.glowSticks = math.max(0, self.glowSticks - 1)
            COOP.spawnGlowstick(self, startPos, vx, vy, vz, self.yaw)
        end
        L3.triggerLeftArm(self, "throwGlow", 0.36)
    end
end

function L3.triggerGrab(self: any)
    if self.hidden or self.actKind ~= "" then return end
    self.grabDur = 0.24
    self.grabT = 0.24
end

function L3.triggerLeftArm(self: any, kind: string, dur: number)
    self.actLeftKind = kind
    self.actLeftDur = dur
    self.actLeftT = dur
end


local function interactOrPrompt(self: Game, act: boolean): (string, string)
    if self.phase ~= PHASE.play or self.downed then
        return "", ""
    end
    if self.hidden then
        if act then doLeave(self) end
        return "[E] LEAVE", "grey"
    end
    local handled, lMsg, lTone = COOP.tryLocalOverlay(self, act)
    if handled then
        return lMsg, lTone
    end
    local myId: number = COOP.myId(self)
    local rMsg: string, rTone: string = COOP.interactPlayer(self, myId, self.pos.x, self.pos.y, self.pos.z, self.yaw, false)
    if rMsg ~= "" then
        if act then
            if self.netRole == "guest" then
                self.guestActSeq += 1
            else
                COOP.interactPlayer(self, myId, self.pos.x, self.pos.y, self.pos.z, self.yaw, true)
            end
        end
        return rMsg, rTone
    end
    local hMsg: string, hTone: string = COOP.hideOrPrompt(self, myId, self.pos.x, self.pos.y, self.pos.z, act)
    return hMsg, hTone
end

local function interact(self: Game)
    interactOrPrompt(self, true)
end


-- ---------------------------------------------------------------------------
-- looping ambience & suspense mix: room drone, tension riser, breath, pulse
-- ---------------------------------------------------------------------------

local PATROL_AUDIO_R = 26.5
local PATROL_AUDIO_CUTOFF = 25.5

local function updatePatrolAudio(self: Game, pd: number, dt: number)
    local wantPlay = self.phase == PHASE.play and self.mstate ~= MSTATE.hunt
    local targetVol = 0
    if wantPlay and pd < PATROL_AUDIO_CUTOFF then
        local u = clampN(1 - pd / PATROL_AUDIO_R, 0, 1)
        local fade = clampN((PATROL_AUDIO_CUTOFF - pd) / 4.5, 0, 1)
        local los = hasLineOfSight(self, self.pos.x, self.pos.z, self.mpos.x, self.mpos.z, self.pos.y, self.mpos.y)
        local losMul = if los then 1.0 else 0.84
        local stateMul = if self.mstate == MSTATE.investigate then 1.0 elseif self.mstate == MSTATE.search then 0.94 else 0.90
        targetVol = clampN((u ^ 0.68) * fade * losMul * stateMul, 0, 1)
    end

    local snd = self.patrolSnd
    if snd ~= nil then
        if snd:completed() then
            self.patrolSnd = nil
            self.patrolVol = 0
            self.patrolDelay = 4.4 + math.random() * 1.2
        elseif not wantPlay then
            snd:stop(0.12)
            self.patrolSnd = nil
            self.patrolVol = 0
            self.patrolDelay = 0.8
        elseif targetVol <= 0.008 then
            self.patrolVol = lerp(self.patrolVol, 0, 1 - math.exp(-7 * dt))
            if self.patrolVol <= 0.008 then
                snd:stop(0.10)
                self.patrolSnd = nil
                self.patrolVol = 0
                self.patrolDelay = 0
            else
                snd.volume = self.patrolVol * self.masterVol
            end
        else
            self.patrolVol = lerp(self.patrolVol, targetVol, 1 - math.exp(-8 * dt))
            snd.volume = self.patrolVol * self.masterVol
        end
    else
        if wantPlay and targetVol > 0.008 then
            self.patrolOutT = 0
            self.patrolDelay -= dt
            if self.patrolDelay <= 0 and self.patrolSrc ~= nil then
                local nextSnd = Audio.play(self.patrolSrc)
                self.patrolVol = targetVol
                if nextSnd ~= nil then
                    nextSnd.volume = self.patrolVol * self.masterVol
                    self.patrolSnd = nextSnd
                end
            end
        else
            -- Reset delay if the Wraith genuinely leaves range or game stops so it announces itself immediately on return
            if self.phase ~= PHASE.play then
                self.patrolDelay = 0
                self.patrolOutT = 0
            elseif targetVol <= 0.008 then
                self.patrolOutT += dt
                if self.patrolOutT > 1.5 then
                    self.patrolDelay = 0
                end
            end
        end
    end
end

local function updateLoops(self: any, dt: number)
    local dy = math.abs(self.mpos.y - self.pos.y)
    local pd = dist2(self.mpos.x, self.mpos.z, self.pos.x, self.pos.z) + dy * 1.6
    updatePatrolAudio(self, pd, dt)
    if self.phase == PHASE.play then
        local prox = clampN(1 - pd / 15.0, 0, 1)
        local stateThreat = if self.mstate == MSTATE.hunt then 1.0
            elseif self.mstate == MSTATE.investigate then 0.58
            elseif self.mstate == MSTATE.search then 0.45
            else 0.0
        local danger = clampN(math.max(prox, math.max(self.lightExposure * 0.9, math.max(self.noiseLevel * 0.65, stateThreat))), 0, 1)

        -- Keep ambient room hum subdued so approaching Wraith growls stand out clearly
        updateVoice(self.hum, lerp(0.62, 0.34, danger), dt)
        local tensionScale = if self.mstate == MSTATE.hunt then 0.85 elseif self.mstate == MSTATE.investigate then 0.65 else 0.50
        updateVoice(self.tension, danger * tensionScale, dt)

        local breathGain = if self.mstate == MSTATE.hunt then volFor(pd, 13.5) * 0.85 else 0
        updateVoice(self.breath, clampN(breathGain, 0, 1), dt)

        -- Player heavy breathing: swells with stamina drain, lingers while catching breath, rises in panic
        local exhaust = clampN((78 - self.stamina) / 55, 0, 1)
        local pBreathTarget = math.max(
            if self.sprinting then 0.36 else 0,
            math.max(exhaust * 0.85, if self.mstate == MSTATE.hunt and pd < 14 then 0.45 else 0)
        )
        if self.hidden then
            pBreathTarget *= 0.45
        end
        updateVoice(self.playerBreath, clampN(pBreathTarget, 0, 0.9), dt)

        -- Dynamic heartbeat volume + faster BPM as danger/proximity escalates
        local beatProx = if pd < 11 then (1 - pd / 11) else 0
        local beatVol = clampN(math.max(beatProx, self.lightExposure * 0.65) * (if self.mstate == MSTATE.hunt then 1.1 else 0.9), 0, 1)
        updateVoice(self.heartbeat, beatVol, dt)
        local beatPeriod = lerp(0.95, 0.42, danger)
        if self.heartbeat.snd ~= nil and beatVol > 0.05 and self.heartbeat.snd:time() >= beatPeriod then
            self.heartbeat.snd:seek(0)
        end

        -- Occasional distant eerie groan only when the Wraith is far away
        self.ambientT -= dt
        if self.ambientT <= 0 then
            self.ambientT = 13 + math.random() * 11
            if self.mstate ~= MSTATE.hunt and pd > 22.0 and self.patrolSnd == nil then
                local ctx = self.context
                local src = if ctx ~= nil then ctx:audio("ambientCreep") else nil
                if src ~= nil then
                    local snd = Audio.play(src)
                    if snd ~= nil then
                        snd.volume = (0.22 + math.random() * 0.10) * self.masterVol
                    end
                end
            end
        end

        -- Random subtle atmospheric noise around the player (drips, pipe clanks, distant steps/creaks)
        self.atmoSubT -= dt
        if self.atmoSubT <= 0 then
            self.atmoSubT = 7.0 + math.random() * 8.5
            if self.mstate ~= MSTATE.hunt then
                local ang = math.random() * 6.28318
                local distOff = 8.0 + math.random() * 11.0
                local sx = self.pos.x + math.cos(ang) * distOff
                local sz = self.pos.z + math.sin(ang) * distOff
                local inL3 = floorForY(self.pos.y) == 2 and COOP.isL3Z(self, self.pos.z)
                local roll = math.random()
                if inL3 then
                    if roll < 0.42 then
                        sfxAt(self, "waterStep", sx, sz, 19, 0.24 + math.random() * 0.14, self.pos.y)
                    elseif roll < 0.72 then
                        sfxAt(self, "splash", sx, sz, 22, 0.16 + math.random() * 0.12, self.pos.y)
                    elseif roll < 0.90 then
                        sfxAt(self, "breakerClunk", sx, sz, 24, 0.15 + math.random() * 0.10, self.pos.y)
                    else
                        sfxAt(self, "ambientCreep", sx, sz, 26, 0.18, self.pos.y)
                    end
                else
                    if roll < 0.36 then
                        sfxAt(self, "breakerClunk", sx, sz, 24, 0.14 + math.random() * 0.10, self.pos.y)
                    elseif roll < 0.66 then
                        sfxAt(self, "crunch", sx, sz, 20, 0.16 + math.random() * 0.10, self.pos.y)
                    elseif roll < 0.88 then
                        sfxAt(self, "monStepPatrol", sx, sz, 22, 0.20 + math.random() * 0.10, self.pos.y)
                    else
                        sfxAt(self, "ambientCreep", sx, sz, 26, 0.18, self.pos.y)
                    end
                end
            end
        end
    else
        updateVoice(self.hum, if self.phase == PHASE.menu then 0 else 0.30, dt)
        updateVoice(self.tension, 0, dt)
        updateVoice(self.breath, 0, dt)
        updateVoice(self.playerBreath, 0, dt)
        updateVoice(self.heartbeat, 0, dt)
        L3.wadeVolTarget = 0
    end
    local menuPianoTarget = if self.phase == PHASE.menu then (if COOP.inLobby(self) then 0.55 else 1.0) else 0
    updateVoice(L3.pianoVoice, menuPianoTarget, dt)
    if isLoopDone(L3.pianoVoice) then
        restartVoice(L3.pianoVoice)
    end
    updateVoice(L3.wadeVoice, if self.phase == PHASE.play and not self.hidden then L3.wadeVolTarget else 0, dt)
    if isLoopDone(L3.wadeVoice) then
        restartVoice(L3.wadeVoice)
    end
    if isLoopDone(self.tension) then
        restartVoice(self.tension)
    end
    if isLoopDone(self.breath) then
        restartVoice(self.breath)
    end
    if isLoopDone(self.playerBreath) then
        restartVoice(self.playerBreath)
    end
    if isLoopDone(self.heartbeat) then
        restartVoice(self.heartbeat)
    end
    if isLoopDone(self.hum) then
        restartVoice(self.hum)
    end
    if isLoopDone(self.sprint) then
        restartVoice(self.sprint)
    end
    COOP.stepPartner(self, dt)
end
-- ---------------------------------------------------------------------------
-- the in-game frame: 3D scene + HUD + tension cues
-- ---------------------------------------------------------------------------

local UiMod: any = require("ui_mod")
L3.drawPlay = UiMod.drawPlay
L3.drawMenu = UiMod.drawMenu
L3.drawDead = UiMod.drawDead
L3.drawWon = UiMod.drawWon
L3.drawPaused = UiMod.drawPaused



-- ---------------------------------------------------------------------------
-- the loop + input
-- ---------------------------------------------------------------------------

function L3.phaseKey(p: number): string
    if p == PHASE.play then
        return "play"
    elseif p == PHASE.dead then
        return "dead"
    elseif p == PHASE.won then
        return "won"
    elseif p == PHASE.paused then
        return "paused"
    end
    return "menu"
end

function L3.stateKey(s: number): string
    if s == MSTATE.investigate or s == MSTATE.peek then
        return "investigate"
    elseif s == MSTATE.hunt then
        return "hunt"
    elseif s == MSTATE.search then
        return "search"
    end
    return "patrol"
end

function L3.writeVm(self: Game)
    if self.vmCursor == nil then
        return
    end
    local dx = self.mpos.x - self.pos.x
    local dy = self.mpos.y - self.pos.y
    local dz = self.mpos.z - self.pos.z
    local pd = math.sqrt(dx * dx + dy * dy + dz * dz)
    self.vmCursor.value = if self.phase == PHASE.play or (COOP.inLobby(self) and COOP.Lobby.lookLock) then "hidden"
        elseif (self.phase == PHASE.menu or self.phase == PHASE.paused) and (self.menuHoverId ~= "" or self.dragSlider ~= "") then "pointer"
        else "arrow"
    local ph = self.vmPhase
    if ph ~= nil then
        ph.value = L3.phaseKey(self.phase)
    end
    local ms = self.vmMonster
    if ms ~= nil then
        ms.value = L3.stateKey(self.mstate)
    end
    local b = self.vmBreakers
    if b ~= nil then
        b.value = self.breakersOn
    end
    local st = self.vmStamina
    if st ~= nil then
        st.value = self.stamina
    end
    local fl = self.vmFlash
    if fl ~= nil then
        fl.value = self.flashOn
    end
    local hd = self.vmHidden
    if hd ~= nil then
        hd.value = self.hidden
    end
    local md = self.vmMdist
    if md ~= nil then
        md.value = pd
    end
    local px = self.vmPx
    if px ~= nil then
        px.value = self.pos.x
    end
    local pz = self.vmPz
    if pz ~= nil then
        pz.value = self.pos.z
    end
    local mx = self.vmMx
    if mx ~= nil then
        mx.value = self.mpos.x
    end
    local mz = self.vmMz
    if mz ~= nil then
        mz.value = self.mpos.z
    end
end

function L3.pauseGame(self: Game)
    self.phase = PHASE.paused
    self.pauseT = 0
    self.pauseSub = "main"
    self.dragSlider = ""
    self.menuHoverId = ""
    self.actKind = ""
    self.actT = 0
    self.actDur = 0
    self.actArmRaise = 0
    self.keys = {}
    self.turnVel = 0
    self.pitchVel = 0
    self.lastPointerX = nil
    self.lastPointerY = nil
    HospMod.onReset(self)
    stopAll(self)
end

function L3.resumeGame(self: Game)
    self.phase = PHASE.play
    self.pauseSub = "main"
    self.dragSlider = ""
    self.menuHoverId = ""
    self.keys = {}
    self.turnVel = 0
    self.pitchVel = 0
    self.lastPointerX = nil
    self.lastPointerY = nil
end

L3.LOOK_SENS = 0.0026

function L3.applyLookDelta(self: Game, dx: number, dy: number, maxDelta: number)
    local sens = L3.LOOK_SENS * self.sensMult
    local inv = if self.invertY then -1 else 1
    self.yaw = self.yaw + clampN(dx, -maxDelta, maxDelta) * sens
    self.pitch = clampN(self.pitch - clampN(dy, -maxDelta, maxDelta) * sens * inv, -1.35, 1.35)
    clampHiddenLook(self)
end

function L3.applyPointerLockLook(self: Game)
    local ldx, ldy = self.vmLookDX, self.vmLookDY
    if ldx ~= nil and ldy ~= nil then
        local dx, dy = ldx.value, ldy.value
        if dx ~= 0 or dy ~= 0 then
            ldx.value = 0
            ldy.value = 0
            if self.phase == PHASE.play or COOP.inLobby(self) then
                L3.applyLookDelta(self, dx, dy, 240)
            end
        end
    end
end

local function setNetCmd(self: any, cmd: string, room: string)
    if cmd == "leave" then
        CoopMod.myPlayerId = 1
        CoopMod.connectedGuests = 0
    end
    self.netRoom = room
    if self.vmNetRoom ~= nil then self.vmNetRoom.value = room end
    if self.vmNetCmd ~= nil then self.vmNetCmd.value = cmd end
end

local function keyToChar(key: number): string?
    if key >= 48 and key <= 57 then
        return string.char(key)
    elseif key >= 320 and key <= 329 then
        return string.char(48 + (key - 320))
    elseif key >= 65 and key <= 90 then
        return string.char(key)
    end
    return nil
end

local function keyToNameChar(key: number): string?
    local c = keyToChar(key)
    if c ~= nil then return c end
    if key == 32 then return " "
    elseif key == 45 or key == 333 then return "-"
    elseif key == 95 then return "_"
    end
    return nil
end

CoopMod.bind({
    MAT = MAT, PHASE = PHASE, MSTATE = MSTATE, L3 = L3, KEY = KEY,
    camBasis = camBasis, floorForY = floorForY, dist2 = dist2, pointInBox = pointInBox, collide = collide,
    addBox = addBox, addL3Doors = addL3Doors, addIntDoor = addIntDoor, addLocker = addLocker,
    applyModState = applyModState,
    addBench = addBench, addDesk = addDesk, addShelf = addShelf, addItem = addItem,
    toggleIntDoor = toggleIntDoor, sfxAt = sfxAt, rebuildMaze = COOP.rebuildMaze,
    resetGame = resetGame, alignLocalDeathCam = alignLocalDeathCam, stopAll = stopAll,
    interactPlayer = COOP.interactPlayer, dropItemFor = COOP.dropItemFor, interact = interact,
    spawnGlowstick = COOP.spawnGlowstick, isSwitchActive = COOP.isSwitchActive,
    flipBreaker = flipBreaker, doHide = doHide, doLeave = doLeave, escapeLocksCleared = escapeLocksCleared,
    hasLineOfSight = hasLineOfSight, pickWaypoint = pickWaypoint, setMonsterState = setMonsterState,
    triggerDeath = triggerDeath,
    itemSelectable = itemSelectable, loudSound = loudSound, nearHideSpot = nearHideSpot,
    shrinkTagged = shrinkTagged,
    getHeld = COOP.getHeld, setHeld = COOP.setHeld, pickUpItemFor = COOP.pickUpItemFor,
    playWorldSfx = COOP.playWorldSfx, isL3Z = COOP.isL3Z, triggerGrab = L3.triggerGrab,
    myId = COOP.myId, netCount = COOP.netCount, segmentBlocked = segmentBlocked,
    segmentBlocked3D = segmentBlocked3D,
    onLocalDowned = L3.onLocalDowned, onLocalRevived = L3.onLocalRevived,
    setLocalProfile = COOP.setLocalProfile,
    emitTexturedQuad = emitTexturedQuad, emitRotBoxQuad = emitRotBoxQuad,
    evalWraithPoseStatic = evalWraithPose, evalWraithSupine = evalWraithSupine,
})
UiMod.bind({
    PHASE = PHASE, KEY = KEY, COOP = CoopMod,
    drawScene = drawScene, dist2 = dist2, rect = rect, addRect = addRect,
    oval = oval, addOval = addOval, clampN = clampN,
    makeText = makeText, drawTextLeft = drawTextLeft,
    drawTextCentered = drawTextCentered, drawTextRight = drawTextRight,
    escapeLocksCleared = escapeLocksCleared, interactOrPrompt = interactOrPrompt,
    myId = COOP.myId, netCount = COOP.netCount, countAlivePlayers = COOP.countAlivePlayers,
    hideOrPrompt = COOP.hideOrPrompt, pickupOrPrompt = COOP.pickupOrPrompt, handleGlowstick = L3.handleGlowstickAction,
    skinNames = COOP.SKIN_NAMES, remotePlayers = COOP.remotePlayers, sanitizeName = COOP.sanitizeName,
    keyToChar = keyToChar, keyToNameChar = keyToNameChar,
    setNetCmd = setNetCmd,
    genRoomCode = COOP.genRoomCode, rebuildMaze = COOP.rebuildMaze, resetGame = resetGame,
    sendHostSnapshot = COOP.sendHostSnapshot, resumeGame = L3.resumeGame, stopAll = stopAll,
})

function L3.advance(self: any, seconds: number): boolean
    local dt = math.min(seconds, 0.05)
    self.time += seconds
    L3.masterVol = self.masterVol
    COOP.tickNet(self, dt)
    COOP.stepVoice(self, dt)
    if self.phase == PHASE.paused then
        self.pauseT += dt
        updateLoops(self, dt)
        L3.writeVm(self)
        return true
    end
    if self.phase == PHASE.play then
        COOP.stepRunStats(self, dt)
        COOP.stepOverlays(self, dt)
        L3.applyPointerLockLook(self)
        if (L3.suppressT or 0) > 0 then
            L3.suppressT = math.max(0, L3.suppressT - dt)
            if L3.suppressT == 0 then self.suppressLeftClick = false end
        end
        local rc = self.vmRightClick
        if rc ~= nil and rc.value ~= self.lastRightClick then
            self.lastRightClick = rc.value
            self.suppressLeftClick = true
            L3.suppressT = 0.12
            COOP.pickupOrPrompt(self, true)
        end
        updatePlayer(self, dt)
        if self.netRole ~= "guest" then
            COOP.stepDualSwitches(self, dt)
            updateMonster(self, dt)
        else
            for _, m in self.monsters do
                if m.pos.y > -5.0 then
                    COOP.smoothGuestMonster(m, dt)
                    L3.syncActiveMonster(self, m)
                    self.mstateT += dt
                    updateWraithAnim(self, dt)
                    L3.saveActiveMonster(self, m)
                end
            end
        end
        -- Compute live crosshair noise & detection telemetry
        if self.noisePulseT > 0 then
            self.noisePulseT = math.max(0, self.noisePulseT - dt)
            if self.noisePulseT == 0 then self.noisePulseAmt = 0 end
        end
        local speedMag = math.sqrt(self.vel.x * self.vel.x + self.vel.z * self.vel.z)
        local moving = speedMag > 0.25 and not self.hidden
        local inL3Water = floorForY(self.pos.y) == 2 and COOP.isL3Z(self, self.pos.z) and not HospMod.isHospZ(self, self.pos.z) and not L3.isOnDrySpot(self, self.pos.x, self.pos.z)
        local waterNoise = if moving and inL3Water and not self.slowWalking then (if self.sprinting or speedMag > WALK + 0.5 then 0.92 else 0.44) else 0
        local actTarget = if self.actKind ~= "" then 1 else 0
        self.actArmRaise = lerp(self.actArmRaise, actTarget, 1 - math.exp(-20 * dt))
        local sprintNoise = if self.noiseLevel > 0.05 then (0.35 + 0.65 * self.noiseLevel) elseif self.sprinting then 0.40 else 0
        local actNoise = if self.actKind ~= "" and self.actKind ~= "breaker" then 0.34 else 0
        local targetNoise = math.max(waterNoise, math.max(sprintNoise, math.max(actNoise, if self.noisePulseT > 0 then self.noisePulseAmt * clampN(self.noisePulseT / 0.75, 0, 1) else 0)))
        self.crossNoise = lerp(self.crossNoise, clampN(targetNoise, 0, 1), 1 - math.exp(-12 * dt))
        local alert = 0
        local maxExp = 0
        for _, m in self.monsters do
            if m.pos.y < -5.0 or m.hospNeutralized then continue end
            maxExp = math.max(maxExp, m.lightExposure)
            local md = dist2(m.pos.x, m.pos.z, self.pos.x, self.pos.z) + math.abs(m.pos.y - self.pos.y) * 1.4
            if m.state == MSTATE.hunt and md < 30.0 then
                alert = 2
                break
            elseif (m.state == MSTATE.investigate or m.state == MSTATE.search or m.state == MSTATE.peek) and md < 22.0 then
                alert = math.max(alert, 1)
            end
        end
        if alert < 2 and maxExp > 0.25 then
            alert = math.max(alert, 1)
        end
        self.crossAlert = alert
        if self.cpNoticeT > 0 then
            self.cpNoticeT = math.max(0, self.cpNoticeT - dt)
        end
        if self.netWarnT > 0 then
            self.netWarnT = math.max(0, self.netWarnT - dt)
        end
        for _, br in self.breakers do
            if br.on and br.leverAnim < 1 then
                br.leverAnim = math.min(1, br.leverAnim + dt * 6.5)
            end
        end
    elseif self.phase == PHASE.dead then
        self.deadT += dt
        local km = self.monsters[self.killerIdx] or self.monsters[1]
        if km ~= nil then
            L3.syncActiveMonster(self, km)
            updateWraithAnim(self, dt)
            L3.saveActiveMonster(self, km)
        else
            updateWraithAnim(self, dt)
        end
    elseif self.phase == PHASE.won then
        self.wonT += dt
    elseif self.phase == PHASE.menu and COOP.inLobby(self) then
        L3.applyPointerLockLook(self)
        if (L3.suppressT or 0) > 0 then
            L3.suppressT = math.max(0, L3.suppressT - dt)
            if L3.suppressT == 0 then self.suppressLeftClick = false end
        end
        local rc = self.vmRightClick
        if rc ~= nil and rc.value ~= self.lastRightClick then
            self.lastRightClick = rc.value
            self.suppressLeftClick = true
            L3.suppressT = 0.12
            COOP.pickupOrPrompt(self, true)
        end
        updatePlayer(self, dt)
        COOP.Lobby.step(self, dt)
    end
    L3.stepClosetDoors(self, dt)
    updateLoops(self, dt)
    L3.writeVm(self)
    if self.context ~= nil then
        self.context:markNeedsUpdate()
    end
    return true
end

function L3.resize(self: Game, size: Vector, scale: number)
    self.size = size
    self.scale = scale
    if self.canvas ~= nil then
        local w = math.floor(size.x)
        local h = math.floor(size.y)
        if w < 32 or h < 32 then
            w, h = 1280, 720
        end
        if w ~= self.canvas.width or h ~= self.canvas.height then
            self.canvas:resize(w, h)
            local depth = GPUTexture.new({width = w, height = h, format = 'depth32float', renderTarget = true})
            self.depthTex = depth
            self.depthView = depth:view()
        end
    elseif self.context ~= nil then
        buildGpu(self, self.context)
    end
end

function L3.draw(self: Game, renderer: Renderer)
    if self.phase == PHASE.play then
        L3.drawPlay(self, renderer)
    elseif self.phase == PHASE.paused then
        L3.drawPaused(self, renderer)
    elseif self.phase == PHASE.menu then
        L3.drawMenu(self, renderer)
    elseif self.phase == PHASE.dead then
        L3.drawDead(self, renderer)
    else
        L3.drawWon(self, renderer)
    end
end

function L3.keyboardEvent(self: any, event: KeyboardEvent): boolean
    local key = event.key
    if event.phase == "down" or event.phase == "repeat" then
        self.keys[key] = true
    elseif event.phase == "up" then
        self.keys[key] = false
    end
    if event.phase ~= "down" then
        return true
    end
    if self.phase == PHASE.paused then
        if key == KEY.esc then
            if self.pauseSub ~= "main" then
                self.pauseSub = "main"
                self.dragSlider = ""
                self.menuHoverId = ""
            else
                L3.resumeGame(self)
                L3.writeVm(self)
            end
        elseif self.pauseSub == "main" and (key == KEY.space or key == KEY.enter or key == KEY.kpEnter) then
            L3.resumeGame(self)
            L3.writeVm(self)
        elseif key == KEY.r and self.netRole ~= "guest" and self.pauseSub == "main" then
            resetGame(self, self.checkpointLevel >= 2 and not COOP.noCheckpoints(self))
            if self.coopMode then COOP.sendHostSnapshot(self) end
            L3.writeVm(self)
        end
        return true
    end
    if self.phase == PHASE.dead then
        if self.netRole ~= "guest" then
            if key == KEY.space or key == KEY.enter or key == KEY.kpEnter then
                resetGame(self, self.checkpointLevel >= 2 and not COOP.noCheckpoints(self))
                if self.coopMode then COOP.sendHostSnapshot(self) end
            elseif key == KEY.r then
                resetGame(self, false)
                if self.coopMode then COOP.sendHostSnapshot(self) end
            end
        end
        return true
    end
    if self.phase == PHASE.won then
        if (key == KEY.space or key == KEY.enter or key == KEY.kpEnter) and self.netRole ~= "guest" then
            resetGame(self, false)
            if self.coopMode then COOP.sendHostSnapshot(self) end
        elseif key == KEY.esc then
            self.phase = PHASE.menu
            self.lobbySub = "root"
        end
        return true
    end
    if self.phase == PHASE.menu then
        local res = UiMod.handleMenuKey(self, key)
        L3.writeVm(self)
        return res
    end
    if key == KEY.esc then
        L3.pauseGame(self)
        L3.writeVm(self)
        return true
    end
    if self.downed then
        return true
    end
    if COOP.handlePlayKey(self, key) then
        return true
    end
    if key == KEY.f then
        COOP.toggleFlash(self)
    elseif key == KEY.r or key == KEY.t then
        L3.handleGlowstickAction(self)
    elseif key == KEY.e then
        if self.hidden then
            interact(self)
        elseif not COOP.triggerToolAction(self) then
            interact(self)
        end
    elseif key == KEY.x then
        COOP.pickupOrPrompt(self, true)
    elseif key == KEY.g then
        if not self.hidden then
            dropHeldItem(self, false)
        end
    end
    return true
end


function L3.pointerMove(self: any, event: PointerEvent)
    if (self.phase == PHASE.menu or self.phase == PHASE.paused) and not COOP.inLobby(self) then
        local x, y = event.position.x, event.position.y
        self.hoverX, self.hoverY = x, y
        if self.dragSlider ~= "" then
            UiMod.applySliderX(self, self.dragSlider, x)
            self.menuHoverId = self.dragSlider
        else
            local hid = UiMod.hitUiId(self, x, y)
            self.menuHoverId = hid
        end
        return
    end
    if COOP.inLobby(self) then
        local px, py = event.position.x, event.position.y
        self.hoverX, self.hoverY = px, py
        if self.vmPtrLock ~= nil and self.vmPtrLock.value == true then
            self.menuHoverId = ""
            self.lastPointerX, self.lastPointerY = nil, nil
            return
        end
        if not COOP.Lobby.lookLock and not COOP.Lobby.dragDown then
            self.menuHoverId = UiMod.hitUiId(self, px, py)
            self.lastPointerX, self.lastPointerY = nil, nil
            return
        end
        if COOP.Lobby.dragDown and not COOP.Lobby.dragMoved then
            local dx = px - COOP.Lobby.dragStartX
            local dy = py - COOP.Lobby.dragStartY
            if dx * dx + dy * dy > 25 then
                COOP.Lobby.dragMoved = true
            end
        end
        local lx, ly = self.lastPointerX, self.lastPointerY
        self.lastPointerX, self.lastPointerY = px, py
        if lx ~= nil and ly ~= nil then
            L3.applyLookDelta(self, px - lx, py - ly, 120)
        end
        return
    end
    self.dragSlider = ""
    if self.phase ~= PHASE.play or (self.vmPtrLock ~= nil and self.vmPtrLock.value == true) then
        self.lastPointerX = nil
        self.lastPointerY = nil
        return
    end
    local lx, ly = self.lastPointerX, self.lastPointerY
    local px, py = event.position.x, event.position.y
    self.lastPointerX, self.lastPointerY = px, py
    if lx == nil or ly == nil then
        return
    end
    L3.applyLookDelta(self, px - lx, py - ly, 120)
end

function L3.pointerExit(self: Game, event: PointerEvent)
    self.lastPointerX = nil
    self.lastPointerY = nil
    self.menuHoverId = ""
    self.dragSlider = ""
end

function L3.pointerUp(self: Game, event: PointerEvent)
    self.dragSlider = ""
    if COOP.inLobby(self) and COOP.Lobby.dragDown then
        local wasMoved = COOP.Lobby.dragMoved
        COOP.Lobby.dragDown = false
        COOP.Lobby.dragMoved = false
        if not wasMoved then
            COOP.Lobby.clickAt(self, event.position.x, event.position.y)
        end
    end
end

function L3.pointerDown(self: any, event: PointerEvent)
    if COOP.inLobby(self) then
        event:hit()
        local x, y = event.position.x, event.position.y
        if not COOP.Lobby.lookLock and UiMod.hitMenuButton(self, x, y) ~= nil then
            UiMod.handleMenuClick(self, x, y)
            L3.writeVm(self)
            return
        end
        if COOP.Lobby.lookLock or (self.vmPtrLock ~= nil and self.vmPtrLock.value == true) then
            COOP.Lobby.interact(self)
        elseif self.vmNetAvail ~= nil and self.vmNetAvail.value == true and y > 96 then
            COOP.Lobby.lookLock = true
            self.menuHoverId = ""
            self.lastPointerX, self.lastPointerY = nil, nil
            L3.writeVm(self)
        else
            COOP.Lobby.dragDown = true
            COOP.Lobby.dragMoved = false
            COOP.Lobby.dragStartX = x
            COOP.Lobby.dragStartY = y
            self.lastPointerX = x
            self.lastPointerY = y
        end
        return
    end
    if self.phase == PHASE.menu or self.phase == PHASE.paused then
        event:hit()
        UiMod.handleMenuClick(self, event.position.x, event.position.y)
        L3.writeVm(self)
        return
    end
    if self.phase ~= PHASE.play or self.downed then
        return
    end
    event:hit()
    if COOP.handlePlayClick(self, event.position.x, event.position.y) then
        return
    end
    if self.suppressLeftClick then
        self.suppressLeftClick = false
        return
    end
    if self.heldItem == 9 then
        local fwd = camBasis(self.yaw, self.pitch)
        HospMod.fireCureGun(self, v3(self.pos.x, self.pos.y + 1.56, self.pos.z), fwd)
        return
    end
    COOP.toggleFlash(self)
end

function L3.init(self: Game, context: Context): boolean
    self.context = context
    self.font = context:font("vt323")
    if #self.boxes == 0 then
        buildMaze(self)
    end
    if #self.tMenu == 0 and self.font ~= nil then
        buildHud(self)
    end
    self.hum.src = context:audio("backroomsHum")
    self.tension.src = context:audio("tensionDrone")
    self.breath.src = context:audio("monBreath")
    self.heartbeat.src = context:audio("heartbeat")
    self.sprint.src = context:audio("sprintNoise")
    self.playerBreath.src = context:audio("playerBreath")
    self.stepPatrol.src = context:audio("monStepPatrol")
    self.stepFast.src = context:audio("monStepFast")
    self.patrolSrc = context:audio("monPatrol")
    L3.wadeVoice.src = context:audio("waterWade")
    L3.pianoVoice.src = context:audio("titlePiano")
    if self.canvas == nil then
        buildGpu(self, context)
    end
    local vm = context:viewModel()
    if vm ~= nil then
        self.vmCursor = vm:getString("cursor")
        self.vmPhase = vm:getEnum("phase")
        self.vmMonster = vm:getEnum("monsterState")
        self.vmBreakers = vm:getNumber("breakersOn")
        self.vmStamina = vm:getNumber("stamina")
        self.vmFlash = vm:getBoolean("flashlightOn")
        self.vmHidden = vm:getBoolean("hidden")
        self.vmMdist = vm:getNumber("monsterDist")
        self.vmPx = vm:getNumber("playerX")
        self.vmPz = vm:getNumber("playerZ")
        self.vmMx = vm:getNumber("monsterX")
        self.vmMz = vm:getNumber("monsterZ")
        self.vmLookDX = vm:getNumber("lookDX")
        self.vmLookDY = vm:getNumber("lookDY")
        self.vmPtrLock = vm:getBoolean("pointerLock")
        self.vmRightClick = vm:getNumber("rightClick")
        if self.vmRightClick ~= nil then
            self.lastRightClick = self.vmRightClick.value
        end
        self.vmNetAvail = vm:getBoolean("netAvailable")
        self.vmNetCmd = vm:getString("netCmd")
        self.vmNetStatus = vm:getString("netStatus")
        self.vmNetRoom = vm:getString("netRoom")
        self.vmNetOut = vm:getString("netOut")
        self.vmNetIn = vm:getString("netIn")
        self.vmNetSeqOut = vm:getNumber("netSeqOut")
        self.vmNetSeqIn = vm:getNumber("netSeqIn")
        if self.vmNetSeqIn ~= nil then
            self.netSeqIn = self.vmNetSeqIn.value
        end
        COOP.bindVoiceVM(vm)
    end
    return true
end

-- ---------------------------------------------------------------------------
-- the protocol return
-- ---------------------------------------------------------------------------

return function(context: Context): Layout<Game>
    -- cast through any: the checker's intersection matching rejects the
    -- Game alias against Node<Game> even though every field matches
    local g = newGame() :: any
    COOP.initRunFields(g)
    g.init = L3.init
    g.advance = L3.advance
    g.draw = L3.draw
    g.resize = L3.resize
    g.keyboardEvent = L3.keyboardEvent
    g.pointerMove = L3.pointerMove
    g.pointerExit = L3.pointerExit
    g.pointerUp = L3.pointerUp
    g.pointerDown = L3.pointerDown
    return g
end

