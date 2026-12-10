-- THE BACKROOMS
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
}

local PHASE = { menu = 0, play = 1, dead = 2, won = 3, paused = 4 }
local MSTATE = { patrol = 0, investigate = 1, hunt = 2, search = 3 }

-- key codes exactly as `rive schema KeyboardInput` reports
local KEY = {
    a = 65, d = 68, s = 83, w = 87, e = 69, f = 70, g = 71, q = 81, r = 82, t = 84, space = 32,
    enter = 257, esc = 256, shiftL = 340, shiftR = 344,
    up = 265, down = 264, left = 263, right = 262,
}

type Box = {
    x: number, y: number, z: number,   -- center
    sx: number, sy: number, sz: number, -- full size
    mat: number,
    flag: number,
    collide: boolean,
    tag: string,
    floor: number, -- 0 = shared/stairwell, 1 = floor 1, 2 = floor 2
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
type Closet = {
    pos: Vec3,
    faceYaw: number,
    prompt: Vec3,
    kind: string, -- "locker" or "bench"
    sx: number,
    sz: number,
    exitPos: Vec3,
    floor: number,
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
}
type RotBox = {
    x: number, y: number, z: number,
    sx: number, sy: number, sz: number,
    rx: number, ry: number, rz: number,
    mat: number, flag: number, floor: number,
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
    patrolVol: number,
    patrolDelay: number,
    patrolOutT: number,
    patrolSnd: AudioSound?,
    ubo: GPUBuffer?,
    uboStag: buffer,
    bg: GPUBindGroup?,
    world: { Mat4 },
    skin: { Mat4 },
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
    grid: { [number]: { number } },
    navBlocked: { boolean },
    waypoints: { Vec3 },
    waypoints2: { Vec3 },
    waypoints3: { Vec3 },
    rotBoxes: { RotBox },
    drySpots: { DrySpot },
    keycards: { Keycard },
    glowPickups: { GlowPickup },
    liveGlows: { LiveGlow },
    secLights: { SecLight },
    monsters: { Monster },
    killerIdx: number,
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
    pipeO: GPUPipeline?,
    pipeE: GPUPipeline?,
    pipeM: GPUPipeline?,
    pipeS: GPUPipeline?,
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
    wraithRun: AnimClip?,
    wraithBite: AnimClip?,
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

-- keep a looping voice alive at the target volume; recycles when its buffer ends
local function updateVoice(v: Voice, target: number, dt: number)
    v.vol = lerp(v.vol, target, 1 - math.exp(-10 * dt))
    local src = v.src
    if v.snd == nil then
        if v.vol > 0.004 and src ~= nil then
            v.snd = Audio.play(src)
        end
    else
        if v.vol <= 0.004 then
            v.snd:stop(0.05)
            v.snd = nil
        else
            v.snd.volume = v.vol * v.base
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

-- Level 3 state & helpers packed into a single top-level table to stay well under Luau's 200-local limit
local L3: any = {}

local function allVoices(self: Game): { Voice }
    if L3 ~= nil and L3.wadeVoice ~= nil then
        return { self.hum, self.breath, self.heartbeat, self.sprint, self.playerBreath, self.stepPatrol, self.stepFast, self.tension, L3.wadeVoice }
    end
    return { self.hum, self.breath, self.heartbeat, self.sprint, self.playerBreath, self.stepPatrol, self.stepFast, self.tension }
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
        snd.volume = volFor(dist2(self.pos.x, self.pos.z, wx, wz) + dy, radius) * base
    end
end

local function isLoopDone(v: Voice): boolean
    return v.snd ~= nil and v.snd:completed()
end

local function restartVoice(v: Voice)
    local src = v.src
    if src ~= nil and v.vol > 0.004 then
        v.snd = Audio.play(src)
    end
    if v.snd ~= nil then
        v.snd.volume = v.vol * v.base
    end
end


-- ---------------------------------------------------------------------------
-- text helpers (VT323: an 8x16 pixel terminal face)
-- ---------------------------------------------------------------------------

local function makeText(self: Game, text: string, size: number, color: Color): Text
    local t = Text.new()
    local f = self.font
    if f ~= nil then
        t:append(text, { font = f, size = size, paint = Paint.with({ color = color, style = 'fill' }) })
    end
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

local MAPW, MAPH = 16, 10
local CELL = 3
local WALLH = 3.0
local FLOOR_H = 3.6

local function floorForY(y: number): number
    return if y >= 1.8 then 2 else 1
end

local function groundY(x: number, z: number, curY: number): number
    -- Connecting East Stairwell (c = 15: x = 45..48): climbs z = 21.0 (0.0m) -> z = 16.2 (3.6m)
    if x >= 44.8 and z >= 15.0 and z <= 24.0 then
        local t = clampN((21.0 - z) / 4.8, 0, 1)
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
local NAV_STEP = 0.5
local NAV_W, NAV_H = 116, 218
local NAV_CELLS = NAV_W * NAV_H -- 25288 nodes per floor plane (sample points at ix*0.5, iz*0.5)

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
    if isLos and (b.tag == "low" or b.tag == "rail") then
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
    x = clampN(x, 0.5, 56.5)
    z = clampN(z, 0.5, 107.5)
    return x, z
end

-- Floor 1 rooms as { colStart, rowStart, colEnd, rowEnd } (0-based, inclusive)
local ROOMS = {
    { 1, 1, 4, 4 },   -- C1  (spawn)
    { 6, 1, 8, 3 },   -- R1
    { 10, 1, 13, 3 }, -- R2  (the thing starts here)
    { 1, 5, 4, 7 },   -- C2
    { 6, 5, 8, 8 },   -- E
    { 10, 5, 13, 8 }, -- R3  (breaker door to stairwell on the east wall)
}

-- Floor 1 doorway cells carved through the walls (col, row)
local DOORS = {
    { 5, 2 },   -- C1 -> R1
    { 9, 2 },   -- R1 -> R2
    { 11, 4 },  -- R2 -> R3
    { 9, 6 },   -- E  -> R3
    { 5, 6 },   -- C2 -> E
    { 14, 7 },  -- R3 -> Stairwell lower landing (col 15, row 7)
}

-- Floor 2 rooms (y = FLOOR_H = 3.6): Main Foyer, Workshop, Guest Bedroom, Study, Boiler Loop
local FLOOR2_ROOMS = {
    { 10, 5, 13, 8 }, -- Main Foyer (Escape Door on south wall at 12,9)
    { 10, 1, 13, 3 }, -- Maintenance Workshop (behind Chained Gate at 11,4)
    { 6, 5, 8, 6 },   -- Guest Bedroom (Boarded Closet on west wall)
    { 6, 1, 8, 3 },   -- Study / Director's Office (Iron Safe)
    { 6, 8, 8, 8 },   -- Boiler Corridor loop (Bedroom <-> Foyer)
}

local FLOOR2_DOORS = {
    { 14, 5 }, -- Stairwell upper landing (15,5) -> Main Foyer
    { 11, 4 }, -- Main Foyer <-> Chained Workshop Gate
    { 9, 5 },  -- Main Foyer <-> Guest Bedroom (interior wooden door)
    { 7, 4 },  -- Guest Bedroom <-> Study (interior wooden door)
    { 7, 7 },  -- Guest Bedroom <-> Boiler Corridor
    { 9, 8 },  -- Boiler Corridor <-> Main Foyer (interior wooden door)
    { 12, 9 }, -- True Escape Door (south boundary of Main Foyer)
}

local function cellCenter(c: number, r: number): (number, number)
    return c * CELL + CELL / 2, r * CELL + CELL / 2
end

local function inRectList(c: number, r: number, rects: { { number } }): boolean
    for _, rm in rects do
        if c >= rm[1] and c <= rm[3] and r >= rm[2] and r <= rm[4] then
            return true
        end
    end
    return false
end

local function inPairList(c: number, r: number, pairs: { { number } }): boolean
    for _, d in pairs do
        if d[1] == c and d[2] == r then
            return true
        end
    end
    return false
end

local function inRoom(c: number, r: number): boolean
    return inRectList(c, r, ROOMS)
end

local function isDoor(c: number, r: number): boolean
    return inPairList(c, r, DOORS)
end

local function isOpenCell(c: number, r: number): boolean
    return inRoom(c, r) or isDoor(c, r)
end

local function isOpenCell2(c: number, r: number): boolean
    return inRectList(c, r, FLOOR2_ROOMS) or inPairList(c, r, FLOOR2_DOORS)
end

L3.wadeVoice = newVoice(0.88)
L3.wadeVolTarget = 0.0
L3.dryStepT = 0.35
L3.playerWalk = nil :: AnimClip?
L3.playerWalkT = 0.0
L3.playerRootY = 0.0

L3.RECTS = {
    { 12, 9, 12, 35 },  -- Long flooded spine corridor + Exit Airlock (row 35 behind l3ExitDoor)
    { 11, 13, 12, 15 }, -- Spine Hub A
    { 11, 24, 12, 26 }, -- Spine Hub B
    { 3, 10, 4, 11 },   -- Utility Closet (behind l3UtilityDoor at 5,11)
    { 6, 10, 9, 15 },   -- Room 1: West Archive (north-east)
    { 3, 13, 5, 15 },   -- Room 1: West Archive (south-west wing)
    { 5, 16, 5, 17 },   -- West Bypass (Room 1 -> Room 3)
    { 14, 11, 17, 15 }, -- Room 2: East Generator Bay
    { 16, 17, 17, 18 }, -- Chained Cage (behind l3CageDoor at 16,16)
    { 14, 16, 14, 21 }, -- East Catwalk Bypass (Room 2 -> Room 4)
    { 4, 18, 9, 25 },   -- Room 3: West Submerged Cafeteria
    { 2, 21, 2, 24 },   -- Screwed Service Vent (behind l3VentDoor at 3,23)
    { 14, 22, 17, 31 }, -- Room 4: East Pump Gallery
    { 6, 26, 6, 27 },   -- SW Bypass (Room 3 -> Room 5)
    { 6, 28, 10, 33 },  -- Room 5: South Security Vault
    { 3, 30, 4, 33 },   -- Bolted Pressure Hatch Vault (behind l3HatchDoor at 5,31)
}

L3.DOORS = {
    { 5, 11 },  -- l3UtilityDoor
    { 10, 11 }, { 11, 11 }, { 10, 14 },
    { 13, 12 }, { 13, 15 },
    { 16, 16 }, -- l3CageDoor
    { 10, 20 }, { 11, 20 }, { 10, 24 },
    { 3, 23 },  -- l3VentDoor
    { 13, 23 }, { 13, 30 },
    { 11, 29 }, { 11, 32 },
    { 5, 31 },  -- l3HatchDoor
}

function L3.isOpenCell(c: number, r: number): boolean
    return r >= 9 and (inRectList(c, r, L3.RECTS) or inPairList(c, r, L3.DOORS))
end

function L3.isDoorTag(tag: string): boolean
    return tag == "l3VentDoor" or tag == "l3CageDoor" or tag == "l3UtilityDoor"
        or tag == "l3HatchDoor" or tag == "l3ExitDoor"
end

function L3.showFloor(self: Game, fl: number, bz: number): boolean
    if self.phase ~= PHASE.play then
        return fl <= 2 or (fl == 3 and bz < 44.0)
    end
    if self.pos.x >= 40.5 and self.pos.z < 27.0 then
        return fl <= 2 or (fl == 3 and bz < 42.0)
    end
    local pFloor = floorForY(self.pos.y)
    if pFloor == 1 then
        return fl == 0 or fl == 1
    end
    if self.pos.z < 27.0 then
        return fl == 0 or fl == 2 or (fl == 3 and bz < 46.0)
    end
    return fl == 0 or fl == 3 or (fl == 2 and bz >= 15.0)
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
        patrolVol = 0, patrolDelay = 0, patrolOutT = 0, patrolSnd = nil,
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
    sx: number, sy: number, sz: number, mat: number, flag: number, collide: boolean, tag: string, floorOpt: number?): number
    local fl = if floorOpt ~= nil then floorOpt else (if y >= 2.2 then 2 else 1)
    local b: Box = { x = x, y = y, z = z, sx = sx, sy = sy, sz = sz, mat = mat, flag = flag, collide = collide, tag = tag, floor = fl }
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
    local doorSx = if horiz then 0.36 else 0.08
    local doorSz = if horiz then 0.08 else 0.36

    -- Back wall + left/right walls + roof
    addBox(self, px + ox * 0.44, fy + 1.10, pz + oz * 0.44, backSx, 2.10, backSz, MAT.closet, 0, true, "", fl)
    for _, s in { -1, 1 } do
        addBox(self, px + tx * s * 0.54, fy + 1.10, pz + tz * s * 0.54, sideSx, 2.10, sideSz, MAT.closet, 0, true, "", fl)
        -- Slightly ajar louvered locker doors on the front face (flag = 1 -> vent slats)
        addBox(self, px - ox * 0.41 + tx * s * 0.36, fy + 1.08, pz - oz * 0.41 + tz * s * 0.36,
            doorSx, 2.04, doorSz, MAT.closet, 1, false, "", fl)
    end
    addBox(self, px, fy + 2.11, pz, roofSx, 0.08, roofSz, MAT.closet, 0, false, "", fl)

    local faceYaw = 0
    if dir == 0 then
        faceYaw = -math.pi / 2
    elseif dir == 1 then
        faceYaw = math.pi / 2
    elseif dir == 2 then
        faceYaw = math.pi
    end
    local front = v3(px - ox * 0.95, fy, pz - oz * 0.95)
    self.closets[#self.closets + 1] = {
        pos = v3(px, fy, pz),
        faceYaw = faceYaw,
        prompt = front,
        kind = "locker",
        sx = if horiz then 1.16 else 0.90,
        sz = if horiz then 0.90 else 1.16,
        exitPos = front,
        floor = fl,
    }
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

function L3.build(self: Game)
    local fy = FLOOR_H
    local ceilY = FLOOR_H + WALLH + 0.04
    for r = 9, 35 do
        for c = 0, 18 do
            local x, z = cellCenter(c, r)
            if L3.isOpenCell(c, r) then
                if not (c == 12 and r == 9) then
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
                            if L3.isOpenCell(c + dc, r + dr) then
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

    -- Level 3 Locked Doors & Exit Door
    -- 1) NW Utility Closet (c=5, r=11 -> x=16.5, z=34.5) - Floor 2 Utility Key (#7)
    addBox(self, 16.5, fy + 1.3, 34.5, 0.18, 2.6, 3.0, MAT.door, 0, true, "l3UtilityDoor", 3)
    addBox(self, 16.5, fy + 1.3, 33.05, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    addBox(self, 16.5, fy + 1.3, 35.95, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    -- 2) East Chained Wire Cage (c=16, r=16 -> x=49.5, z=49.5) - Floor 1 Bolt Cutters (#2)
    addBox(self, 49.5, fy + 1.3, 49.5, 3.0, 2.6, 0.18, MAT.closet, 0, true, "l3CageDoor", 3)
    addBox(self, 48.05, fy + 1.3, 49.5, 0.20, 2.6, 0.34, MAT.frame, 0, false, "", 3)
    addBox(self, 50.95, fy + 1.3, 49.5, 0.20, 2.6, 0.34, MAT.frame, 0, false, "", 3)
    -- 3) Mid-West Screwed Vent Room (c=3, r=23 -> x=10.5, z=70.5) - Floor 1 Screwdriver (#1)
    addBox(self, 10.5, fy + 1.3, 70.5, 0.18, 2.6, 3.0, MAT.closet, 0, true, "l3VentDoor", 3)
    addBox(self, 10.5, fy + 1.3, 69.05, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    addBox(self, 10.5, fy + 1.3, 71.95, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    -- 4) SW Bolted Valve Hatch (c=5, r=31 -> x=16.5, z=94.5) - Floor 2 Pipe Wrench (#8)
    addBox(self, 16.5, fy + 1.3, 94.5, 0.18, 2.6, 3.0, MAT.closet, 0, true, "l3HatchDoor", 3)
    addBox(self, 16.5, fy + 1.3, 93.05, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    addBox(self, 16.5, fy + 1.3, 95.95, 0.34, 2.6, 0.20, MAT.frame, 0, false, "", 3)
    -- 5) Final 8-Keycard Security Exit Door (c=12, r=35 seam -> x=37.5, z=105.0)
    addBox(self, 37.5, fy + 1.3, 105.0, 3.0, 2.6, 0.18, MAT.closet, 0, true, "l3ExitDoor", 3)
    addBox(self, 36.05, fy + 1.3, 105.0, 0.24, 2.6, 0.42, MAT.frame, 0, false, "", 3)
    addBox(self, 38.95, fy + 1.3, 105.0, 0.24, 2.6, 0.42, MAT.frame, 0, false, "", 3)
    addBox(self, 37.5, fy + 2.85, 104.95, 2.6, 0.36, 0.30, MAT.sign, 2, false, "l3ExitSign", 3)
    for k = 1, 8 do
        local lx = 36.55 + (k - 1) * 0.27
        addBox(self, lx, fy + 2.50, 104.88, 0.08, 0.08, 0.08, MAT.led + ((k - 1) % 4), 0, false, "l3ExitLed" .. tostring(k), 3)
    end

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
end

-- the whole level: Floor 1 + Connecting Stairwell + Floor 2 + Level 3 + Props + Items + Grid + Waypoints
local EXIT_C, EXIT_R = 14, 7      -- Floor 1 Breaker Door (opens to Stairwell)
local ESCAPE_C, ESCAPE_R = 12, 9  -- Floor 2 True Escape Door (south boundary of Foyer)

local function buildMaze(self: Game)
    -- 1. Floor 1 structure (cols 0..14)
    for r = 0, MAPH - 1 do
        for c = 0, 14 do
            local x, z = cellCenter(c, r)
            local doorway = (c == EXIT_C and r == EXIT_R)
            if isOpenCell(c, r) or doorway then
                addBox(self, x, 0.04, z, CELL, 0.08, CELL, MAT.floor, 0, false, "", 1)
                addBox(self, x, WALLH + 0.04, z, CELL, 0.08, CELL, MAT.ceiling, 0, false, "", 1)
            else
                local seesRoom = isOpenCell(c - 1, r) or isOpenCell(c + 1, r)
                    or isOpenCell(c, r - 1) or isOpenCell(c, r + 1)
                if seesRoom then
                    if c == 14 and r == 5 then
                        -- Solid on Floor 1 up to flush underside of Floor 2 slab (y=3.52)
                        addBox(self, x, 1.76, z, CELL, 3.52, CELL, MAT.pillar, 0, true, "", 1)
                    elseif c == 14 and r == 6 then
                        -- Split Floor 1+2 partition into standard per-floor heights so lighting stays solid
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
    -- All outer stairwell walls split cleanly into 3m vertical tiers (no giant cullable quads)
    local function addStairWallCol(wx: number, wz: number, sx: number, sz: number)
        addBox(self, wx, WALLH / 2, wz, sx, WALLH, sz, MAT.pillar, 0, true, "", 0)
        addBox(self, wx, WALLH + 0.30, wz, sx, 0.60, sz, MAT.pillar, 0, false, "", 0)
        addBox(self, wx, FLOOR_H + WALLH / 2, wz, sx, WALLH, sz, MAT.pillar, 0, true, "", 0)
    end
    addStairWallCol(46.5, 13.5, 3.0, 3.0) -- (15, 4) North stairwell wall
    addStairWallCol(46.5, 25.5, 3.0, 3.0) -- (15, 8) South stairwell wall
    for r = 4, 8 do
        addStairWallCol(48.5, r * CELL + CELL / 2, 1.0, 3.0) -- East stairwell wall split per row
    end
    -- Ceiling split per stairwell cell at Floor 2 ceiling height (y = 6.64)
    for r = 5, 7 do
        addBox(self, 46.5, FLOOR_H + WALLH + 0.04, r * CELL + CELL / 2, 3.0, 0.08, 3.0, MAT.ceiling, 0, false, "", 0)
    end
    addBox(self, 46.5, 0.04, 22.5, 3.0, 0.08, 3.0, MAT.pillar, 0, false, "", 0) -- Lower landing floor (15, 7)
    addBox(self, 46.5, FLOOR_H + 0.04, 15.6, 3.0, 0.08, 1.2, MAT.pillar, 0, false, "", 0) -- Upper landing (15, 5)
    -- 12 concrete steps climbing North (z = 21.0 -> z = 16.2, y = 0.0 -> 3.6) + continuous stepped side rails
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
    -- Newel posts anchoring the bottom & top of the handrails
    addBox(self, 45.10, 0.48, 21.0, 0.08, 0.96, 0.08, MAT.frame, 0, false, "", 0)
    addBox(self, 47.90, 0.48, 21.0, 0.08, 0.96, 0.08, MAT.frame, 0, false, "", 0)
    addBox(self, 45.10, FLOOR_H + 0.44, 16.2, 0.08, 0.88, 0.08, MAT.frame, 0, false, "", 0)
    addBox(self, 47.90, FLOOR_H + 0.44, 16.2, 0.08, 0.88, 0.08, MAT.frame, 0, false, "", 0)
    -- Invisible low collider along the west stair rail so player/Wraith exit onto the upper landing (z <= 16.2)
    addBox(self, 45.05, FLOOR_H + 0.44, 18.6, 0.14, 0.88, 4.80, MAT.frame, 0, true, "rail", 0)

    -- 3. Floor 2 structure (y = FLOOR_H = 3.6m, cols 0..14)
    local f2CeilY = FLOOR_H + WALLH + 0.04
    for r = 0, MAPH - 1 do
        for c = 0, 14 do
            local x, z = cellCenter(c, r)
            local escDoor = (c == ESCAPE_C and r == ESCAPE_R)
            if isOpenCell2(c, r) or escDoor then
                addBox(self, x, FLOOR_H - 0.04, z, CELL, 0.16, CELL, MAT.floor, if escDoor then 2 else 0, false, "", if escDoor then 3 else 2)
                addBox(self, x, f2CeilY, z, CELL, 0.08, CELL, MAT.ceiling, 0, false, "", if escDoor then 3 else 2)
            elseif not (c == 14 and r == 6) then
                local sees2 = isOpenCell2(c - 1, r) or isOpenCell2(c + 1, r)
                    or isOpenCell2(c, r - 1) or isOpenCell2(c, r + 1)
                if sees2 then
                    addBox(self, x, FLOOR_H + WALLH / 2, z, CELL, WALLH + 0.12, CELL, MAT.wall, 0, true, "", 2)
                    if c == 14 and r == 7 then
                        -- Solid soffit filling the 3.00..3.60m structural band above Floor 1's doorway
                        addBox(self, x, 3.28, z, CELL, 0.56, CELL, MAT.pillar, 0, false, "", 0)
                    end
                end
            end
        end
    end

    -- Concrete pillars: Floor 1 + Floor 2
    local pillars = {
        { 2, 2 }, { 3, 3 },
        { 7, 2 }, { 8, 1 },
        { 11, 2 }, { 13, 2 },
        { 1, 6 }, { 4, 6 },
        { 8, 6 }, { 7, 8 },
        { 12, 6 }, { 13, 7 },
    }
    for _, p in pillars do
        local x, z = cellCenter(p[1], p[2])
        addBox(self, x, WALLH / 2, z, 1, WALLH, 1, MAT.pillar, 0, true, "", 1)
    end
    local pillars2 = {
        { 11, 6 }, { 12, 7 }, -- Main Foyer
        { 11, 2 },            -- Workshop
        { 7, 2 },             -- Study
    }
    for _, p in pillars2 do
        local x, z = cellCenter(p[1], p[2])
        addBox(self, x, FLOOR_H + WALLH / 2, z, 1, WALLH, 1, MAT.pillar, 0, true, "", 2)
    end

    -- Floor 1 breakers: detailed 3D electrical box with animated throw lever + status LED
    local brSpecs = {
        { pos = v3(18.04, 1.2, 4.5),  yaw = math.pi * 0.5 },   -- R1 West wall -> East
        { pos = v3(30.5,  1.2, 3.04), yaw = 0 },               -- R2 North wall -> South
        { pos = v3(26.96, 1.2, 24.0), yaw = -math.pi * 0.5 },  -- E East wall -> West
        { pos = v3(33.3,  1.2, 26.96), yaw = math.pi },        -- R3 South wall -> North
    }
    for i, spec in brSpecs do
        local p, yaw = spec.pos, spec.yaw
        self.breakers[i] = { pos = p, on = false, ledIdx = i - 1, faceYaw = yaw, leverAnim = 0 }
        local ca, sa = math.cos(yaw), math.sin(yaw)
        -- Align LED cleanly in the upper-right bezel window (local +0.125, +0.17, +0.152)
        local lx = p.x + ca * 0.125 + sa * 0.152
        local lz = p.z - sa * 0.125 + ca * 0.152
        addBox(self, lx, p.y + 0.17, lz, 0.055, 0.055, 0.055, MAT.led + (i - 1), 0, false, "", 1)
    end

    -- Floor 1 Breaker Door (east wall to Stairwell) + illuminated EXIT sign above it
    addBox(self, 43.5, 1.3, 22.5, 0.15, 2.6, 3.0, MAT.door, 0, true, "door", 1)
    addBox(self, 43.5, 2.85, 22.5, 0.4, 0.4, 3.0, MAT.sign, 0, false, "sign", 1)
    addBox(self, 43.5, 1.3, 21.0, 0.4, 2.6, 0.35, MAT.frame, 0, false, "", 1)
    addBox(self, 43.5, 1.3, 24.0, 0.4, 2.6, 0.35, MAT.frame, 0, false, "", 1)

    -- Floor 2 True Escape Door (Foyer South wall x=37.5, z=27.0) + 4 visible locks
    addBox(self, 37.5, FLOOR_H + 1.3, 27.0, 3.0, 2.6, 0.16, MAT.door, 0, true, "escapeDoor", 2)
    addBox(self, 37.5, FLOOR_H + 2.85, 27.0, 3.0, 0.4, 0.4, MAT.sign, 2, false, "escapeSign", 2)
    addBox(self, 36.0, FLOOR_H + 1.3, 27.0, 0.35, 2.6, 0.4, MAT.frame, 0, false, "", 2)
    addBox(self, 39.0, FLOOR_H + 1.3, 27.0, 0.35, 2.6, 0.4, MAT.frame, 0, false, "", 2)
    -- Escape Lock #1: Wall Fuse Box beside Escape Door (34.8, z=26.92, rendered as 3D model)
    addBox(self, 34.8, FLOOR_H + 1.25, 26.70, 0.52, 0.68, 0.06, MAT.closet, 1, false, "fuseCover", 2)
    addBox(self, 34.8, -10.0, 26.72, 0.14, 0.22, 0.10, MAT.item, 3, false, "fuseCore", 2)
    -- Escape Lock #2: Steel Chain & Padlock across Escape Door
    addBox(self, 37.5, FLOOR_H + 1.15, 26.86, 2.75, 0.10, 0.10, MAT.frame, 0, false, "escapeChain", 2)
    addBox(self, 37.5, FLOOR_H + 1.02, 26.82, 0.20, 0.26, 0.12, MAT.item, 2, false, "escapeChain", 2)
    -- Escape Lock #3: Nailed Wooden Planks across Escape Door
    addBox(self, 37.5, FLOOR_H + 1.68, 26.84, 2.84, 0.20, 0.08, MAT.door, 0, false, "escapePlank", 2)
    addBox(self, 37.5, FLOOR_H + 0.68, 26.84, 2.84, 0.20, 0.08, MAT.door, 0, false, "escapePlank", 2)
    -- Escape Lock #4: Heavy Brass Master Deadbolt
    addBox(self, 38.62, FLOOR_H + 1.24, 26.85, 0.28, 0.28, 0.12, MAT.item, 6, false, "escapeDeadbolt", 2)

    -- Floor 2 Chained Workshop Door (Foyer <-> Workshop at x=34.5, z=13.5)
    addBox(self, 34.5, FLOOR_H + 1.3, 13.5, 3.0, 2.6, 0.16, MAT.door, 0, true, "wsDoor", 2)
    addBox(self, 33.0, FLOOR_H + 1.3, 13.5, 0.32, 2.6, 0.36, MAT.frame, 0, false, "", 2)
    addBox(self, 36.0, FLOOR_H + 1.3, 13.5, 0.32, 2.6, 0.36, MAT.frame, 0, false, "", 2)
    addBox(self, 34.5, FLOOR_H + 1.20, 13.5, 2.75, 0.10, 0.28, MAT.frame, 0, false, "wsChain", 2)
    addBox(self, 34.5, FLOOR_H + 1.06, 13.66, 0.20, 0.26, 0.10, MAT.item, 2, false, "wsChain", 2)

    -- Floor 2 Guest Bedroom Boarded Supply Closet (west wall x=18.5, z=18.0)
    addBox(self, 18.45, FLOOR_H + 1.10, 17.34, 0.85, 2.20, 0.08, MAT.closet, 0, true, "", 2)
    addBox(self, 18.45, FLOOR_H + 1.10, 18.66, 0.85, 2.20, 0.08, MAT.closet, 0, true, "", 2)
    addBox(self, 18.45, FLOOR_H + 2.16, 18.00, 0.85, 0.08, 1.40, MAT.closet, 0, false, "", 2)
    addBox(self, 18.45, FLOOR_H + 0.90, 18.00, 0.78, 0.06, 1.26, MAT.door, 0, false, "", 2)
    addBox(self, 18.84, FLOOR_H + 1.42, 18.00, 0.08, 0.20, 1.36, MAT.door, 0, true, "closetPlank", 2)
    addBox(self, 18.84, FLOOR_H + 0.82, 18.00, 0.08, 0.20, 1.36, MAT.door, 0, true, "closetPlank", 2)

    -- Floor 2 Study Iron Safe (north wall x=20.0, z=3.60)
    addBox(self, 20.0, FLOOR_H + 0.55, 3.16, 1.02, 1.10, 0.08, MAT.frame, 0, true, "", 2)
    addBox(self, 19.53, FLOOR_H + 0.55, 3.60, 0.08, 1.10, 0.86, MAT.frame, 0, true, "", 2)
    addBox(self, 20.47, FLOOR_H + 0.55, 3.60, 0.08, 1.10, 0.86, MAT.frame, 0, true, "", 2)
    addBox(self, 20.0, FLOOR_H + 1.06, 3.60, 1.02, 0.08, 0.86, MAT.frame, 0, false, "", 2)
    addBox(self, 20.0, FLOOR_H + 0.44, 3.60, 0.86, 0.06, 0.76, MAT.closet, 0, false, "", 2)
    addBox(self, 20.0, FLOOR_H + 0.55, 4.02, 0.96, 1.04, 0.08, MAT.closet, 0, true, "safeDoor", 2)

    -- Floor 2 Closeable Interior Wooden Doors
    addIntDoor(self, 28.5, 16.5, false) -- Main Foyer <-> Guest Bedroom
    addIntDoor(self, 22.5, 13.5, true)  -- Guest Bedroom <-> Study
    addIntDoor(self, 28.5, 25.5, false) -- Boiler Loop <-> Main Foyer

    -- Utility lockers: Floor 1 + Floor 2
    addLocker(self, 3.6, 10.5, 1, 0, 1)    -- C1 west wall
    addLocker(self, 14.4, 4.5, 0, 0, 1)    -- C1 north-east
    addLocker(self, 22.5, 3.6, 3, 0, 1)    -- R1 north wall
    addLocker(self, 34.0, 3.6, 3, 0, 1)    -- R2 north wall (clear of R2 rack)
    addLocker(self, 9.0, 23.4, 2, 0, 1)    -- C2 south wall (clear of C2 rack)
    addLocker(self, 18.6, 22.5, 1, 0, 1)   -- E west wall
    addLocker(self, 39.0, 15.6, 3, 0, 1)   -- R3 north wall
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
    addItem(self, 5, "SAFE KEY",     v3(18.45, FLOOR_H + 0.98, 18.0), 0.20, 0.06, 0.10, 2)
    addItem(self, 6, "MASTER KEY",   v3(20.0, FLOOR_H + 0.52, 3.65), 0.24, 0.06, 0.12, 2)
    addItem(self, 7, "UTILITY KEY",  v3(22.8, FLOOR_H + 1.19, 26.25), 0.22, 0.06, 0.11, 2)
    addItem(self, 8, "PIPE WRENCH",  v3(24.8, FLOOR_H + 0.86, 5.2),  0.42, 0.07, 0.12, 2)

    -- Level 3 structure, flooded clutter, locks, 8 keycards, glowsticks & security lights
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

    -- collision grid: 4 m buckets of collidable box indices
    for i, b in self.boxes do
        if b.collide then
            for gx = math.floor((b.x - b.sx / 2) / 4), math.floor((b.x + b.sx / 2) / 4) do
                for gz = math.floor((b.z - b.sz / 2) / 4), math.floor((b.z + b.sz / 2) / 4) do
                    local key = gx * 1000 + gz
                    local list = self.grid[key]
                    if list == nil then
                        list = {}
                        self.grid[key] = list
                    end
                    list[#list + 1] = i
                end
            end
        end
    end

    -- waypoints: standing spots on Floor 1, Floor 2 & Level 3
    for r = 0, 35 do
        for c = 0, 18 do
            if r < MAPH and c < MAPW and isOpenCell(c, r) then
                local x, z = cellCenter(c, r)
                local blocked = false
                for _, b in self.boxes do
                    if b.collide and b.floor == 1 and pointInBox(x, z, b, 0.5) then
                        blocked = true
                        break
                    end
                end
                if not blocked then
                    self.waypoints[#self.waypoints + 1] = v3(x, 0, z)
                end
            end
            if r < MAPH and c < MAPW and isOpenCell2(c, r) then
                local x, z = cellCenter(c, r)
                local blocked = false
                for _, b in self.boxes do
                    if b.collide and b.floor == 2 and pointInBox(x, z, b, 0.5) then
                        blocked = true
                        break
                    end
                end
                if not blocked then
                    self.waypoints2[#self.waypoints2 + 1] = v3(x, FLOOR_H, z)
                end
            end
            if r >= 9 and r <= 34 and L3.isOpenCell(c, r) then
                local x, z = cellCenter(c, r)
                local blocked = false
                for _, b in self.boxes do
                    if b.collide and b.floor >= 2 and pointInBox(x, z, b, 0.5) then
                        blocked = true
                        break
                    end
                end
                if not blocked then
                    self.waypoints3[#self.waypoints3 + 1] = v3(x, FLOOR_H, z)
                end
            end
        end
    end

    -- Fine 0.5m x 0.5m static navigation grid (2 planes: y=0 and y=FLOOR_H across 58m x 109m)
    -- bakes walls, pillars, lockers, benches, beds, desks, shelves & Level 3 chaos junk with MON_R clearance
    local function bakeStaticNavBlocked(fl: number, cx: number, cz: number): boolean
        for _, b in self.boxes do
            local matchFloor = (b.floor == 0) or (fl == 1 and b.floor == 1) or (fl >= 2 and b.floor >= 2)
            if b.collide and matchFloor
                and b.tag ~= "door" and b.tag ~= "wsDoor" and b.tag ~= "escapeDoor" and b.tag ~= "intDoor"
                and not L3.isDoorTag(b.tag) then
                if pointInBox(cx, cz, b, MON_R + 0.01) then
                    return true
                end
            end
        end
        return false
    end
    for f = 0, 1 do
        for iz = 0, NAV_H - 1 do
            for ix = 0, NAV_W - 1 do
                local idx = f * NAV_CELLS + iz * NAV_W + ix + 1
                local cx, cz = ix * NAV_STEP, iz * NAV_STEP
                local mc, mr = math.floor(cx / CELL), math.floor(cz / CELL)
                local open
                if f == 0 then
                    open = mc < MAPW and mr < MAPH and (isOpenCell(mc, mr) or (mc == 15 and mr == 7))
                else
                    if mr >= 9 then
                        open = L3.isOpenCell(mc, mr)
                    else
                        open = mc < MAPW and (isOpenCell2(mc, mr) or (mc == 15 and (mr == 5 or mr == 6)))
                    end
                end
                self.navBlocked[idx] = (not open) or bakeStaticNavBlocked(f + 1, cx, cz)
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
local FARDIST = 22                -- beyond this the fog is total black (the far cull)
local FARP = FARDIST + 10         -- projection far plane (m), past the total-fog line
local FOGD = 0.22                 -- exponential fog density
local AMBIENT = 0.06             -- base light: the room is near-black
local BEAMGAIN = 2.6             -- flashlight strength (the 3D spot)
local CONE_COS_IN = math.cos(math.rad(10))   -- bright core of the beam
local CONE_COS_OUT = math.cos(math.rad(30))  -- soft edge of the beam
local CONE_COS_SPILL = math.cos(math.rad(50)) -- dim spill past the edge
local ATT_IN = 2.5                -- the spot is full strength out to here (m)
local ATT_OUT = 11.0              -- ... and faded to nothing by here (m)
local CULL_BRIGHT = 0.012         -- fog-black faces never upload (black on black)
local MARGIN = 16                 -- off-screen cull margin (px)

-- the GPU vertex upload budget: a face is one 6-vertex quad (triangle list). The
-- level has ~270 boxes; the far / behind / back-face / off-screen / fog
-- culls keep the live count far below this, so the overflow drop never fires
local VSTRIDE = 64                -- bytes/vertex: pos (vec4) + normal (vec4) + mat/flag (vec4)
local VERT_MAX_O = 65536          -- opaque budget (Floors 1-3 + flooded clutter + viewmodels)
local VERT_MAX_E = 2048           -- emissive budget
local UBO_SIZE = 304              -- the per-frame uniform (layout matches scene.wgsl)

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
    -- ambient: per material, and per face normal so corners / pillars read
    local amb = AMBIENT * (MATAmb[mat] or 1) * (1 + 0.18 * ny)
    return (amb + beam + brGlow) * math.exp(-FOGD * d)
end

-- upload the four corners of one face as two triangles (6 vertices in
-- triangle-list topology). 64-byte stride, all vec4: pos | normal | (mat, flag, 0, 0).
-- The Rive buffer is written through Vector:writeVec4 (no raw float writer)
local QUAD_VERTS = { 1, 2, 3, 1, 3, 4 }

local function emitQuad(self: Game, st: buffer, base: number,
    cx: number, cy: number, cz: number, hx: number, hy: number, hz: number,
    f: { number }, nx: number, ny: number, nz: number, mat: number, flag: number)
    local byteBase = base * VSTRIDE
    for i = 1, 6 do
        local c = CORNERS[f[QUAD_VERTS[i]] + 1]
        local wx, wy, wz = c.x * hx + cx, c.y * hy + cy, c.z * hz + cz
        local off = byteBase + (i - 1) * VSTRIDE
        Vector.xyz(wx, wy, wz):writeVec4(st, off, 0)
        Vector.xyz(nx, ny, nz):writeVec4(st, off + 16, 0)
        Vector.xyz(mat, flag, 0):writeVec4(st, off + 32, 0)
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
    local mat = b.mat
    local albedo = MATCOLOR[mat]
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
        if not isGlow and cd > 14.0 then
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
                mat, flash, flicker) < CULL_BRIGHT then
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
            emitQuad(self, self.stageE, n, cx, cy, cz, hx, hy, hz, f, nx, ny, nz, mat, flag)
        else
            self.vertO = n + 6
            emitQuad(self, self.stageO, n, cx, cy, cz, hx, hy, hz, f, nx, ny, nz, mat, flag)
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
                Vector.xyz(mat, flag, 0):writeVec4(self.stageO, off + 32, 0)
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

local WRAITH_BONE_COUNT = 69
local WRAITH_UBO_SIZE = 32 + WRAITH_BONE_COUNT * 64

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

local function axisAngleMat4(ax: { number }, rad: number): Mat4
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

local Anim = {}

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
    local targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.52, 0.58, 1.48, 0.16, 5.4, 1.0
    if self.phase == PHASE.dead then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = -0.16, 0.05, 1.45, 0.16, 0.0, 0.0
    elseif self.mstate == MSTATE.hunt then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.22, 0.90, 0.10, 0.0, 9.6, 0.0
    elseif self.mstate == MSTATE.investigate then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.56, 0.72, 1.50, 0.22, 7.8, 1.0
    elseif self.mstate == MSTATE.search then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.52, 0.62, 1.48, 0.30, 6.2, 1.0
    elseif isPatrolIdle then
        targetHunch, targetStride, targetReach, targetTilt, targetFreq, targetCrawl = 0.50, 0.06, 1.46, 0.20, 1.4, 1.0
    end
    -- Stand up fast enough to surprise the player while visibly rising off all fours
    local rate = if self.phase == PHASE.dead then 14 elseif self.mstate == MSTATE.hunt then 6.5 else 5.5
    local k = 1 - math.exp(-rate * dt)
    self.animHunch = lerp(self.animHunch, targetHunch, k)
    self.animStride = lerp(self.animStride, targetStride, k)
    self.animReach = lerp(self.animReach, targetReach, k)
    self.animTilt = lerp(self.animTilt, targetTilt, k)
    self.animFreq = lerp(self.animFreq, targetFreq, k)
    self.animCrawl = lerp(self.animCrawl, targetCrawl, k)
    local crawlRate = 1.45
    if self.phase == PHASE.dead then
        crawlRate = 0.0
    elseif self.mstate == MSTATE.hunt then
        crawlRate = 0.0
    elseif self.mstate == MSTATE.investigate then
        crawlRate = 2.6
    elseif self.mstate == MSTATE.search then
        crawlRate = 1.65
    elseif isPatrolIdle then
        crawlRate = 0.15
    end
    self.crawlTime += crawlRate * dt
    local runRate = if self.mstate == MSTATE.hunt and self.phase == PHASE.play then 0.85 else 0.0
    self.runTime += runRate * dt
    self.animPhase += self.animFreq * dt
end

-- Evaluate all 69 bones, smoothly blending quadruped animal crawl (c=1) to upright human sprint (c=0)
local function evalWraithPose(self: Game, uboStagOpt: buffer?, worldOpt: { Mat4 }?, skinOpt: { Mat4 }?)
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
    local dead = self.phase == PHASE.dead
    local t = self.time
    local stride = self.animStride

    local sPh = math.sin(ph)
    local cPh = math.cos(ph)
    local phL = ph + 0.08 * c * math.sin(2 * ph)
    local phR = ph + math.pi - 0.08 * c * math.cos(2 * ph)
    local sL, cL = math.sin(phL), math.cos(phL)
    local sR, cR = math.sin(phR), math.cos(phR)

    -- Pelvis / spine: horizontal predator posture when crawling; looming forward lunge on catch
    local hipPitch = if dead then -0.04 else lerp(0.24, 0.88, c)
    local hipYaw = if dead then 0.04 * math.sin(t * 21) else lerp(0.16, 0.14, c) * sPh
    local hipRoll = if dead then 0 else -0.14 * c * sPh

    -- Hind legs: kneeling digitigrade drive in crawl; full human flight-and-contact stride in pursuit
    local lLegU = -0.22 - stride * sL
    local rLegU = -0.22 - stride * sR
    local lLegC = -1.34 - stride * 0.52 * sL
    local rLegC = -1.34 - stride * 0.52 * sR
    local lLeg = lerp(lLegU, lLegC, c)
    local rLeg = lerp(rLegU, rLegC, c)
    local lHipRoll = lerp(-0.02, 0.08, c)
    local rHipRoll = lerp(0.02, -0.08, c)
    local lHipYaw = 0.03 * u
    local rHipYaw = -0.03 * u

    local lKneeU = 0.25 + stride * 1.42 * math.max(0, math.cos(phL + 0.45)) + 0.46 * math.max(0, math.sin(phL - 0.55))
    local rKneeU = 0.25 + stride * 1.42 * math.max(0, math.cos(phR + 0.45)) + 0.46 * math.max(0, math.sin(phR - 0.55))
    local lKneeC = 1.62 + stride * 0.55 * math.max(0, cL)
    local rKneeC = 1.62 + stride * 0.55 * math.max(0, cR)
    local lKnee = lerp(lKneeU, lKneeC, c)
    local rKnee = lerp(rKneeU, rKneeC, c)
    local lFootBend = lerp(0.42 * sL - 0.22 * math.max(0, cL), -0.45 - 0.25 * sL, c)
    local rFootBend = lerp(0.42 * sR - 0.22 * math.max(0, cR), -0.45 - 0.25 * sR, c)

    -- Spine: supple lateral animal slink when crawling; clean rotational counter-twist (zero wobble) when sprinting
    local hunch = self.animHunch + 0.05 * c * math.cos(2 * ph)
    local spineTwist = -lerp(0.20, 0.22, c) * sPh
    local spineRoll = 0.10 * c * cPh + 0.04 * c * math.sin(t * 0.8)
    local upperTwist = -lerp(0.22, 0.24, c) * sPh
    local upperRoll = spineRoll * 0.85

    local lShLift = 0.14 * c - 0.10 * c * sPh
    local rShLift = -0.14 * c + 0.10 * c * sPh
    local lShFwd = 0.20 * u * (-sPh) + 0.14 * c * (-sR) + 0.08
    local rShFwd = 0.20 * u * sPh + 0.14 * c * (-sL) + 0.08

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
        -- Upright human sprint (c=0) matched to running.mov:
        -- sagittal elbow drive keeping claws below sternum height in front and sweeping behind hips in back
        local lArmFU = 0.25 + 0.55 * sL
        local rArmFU = 0.25 + 0.55 * sR
        local lElbowU = -1.08 + 0.14 * sL
        local rElbowU = -1.08 + 0.14 * sR

        -- Quadruped animal crawl (c=1): diagonal forelimb stride reaching straight down to floor
        local ampArmC = stride * 0.72
        local lArmFC = -1.48 - ampArmC * sR
        local rArmFC = -1.48 - ampArmC * sL
        local lElbowC = -0.22 - stride * 0.65 * math.max(0, cR)
        local rElbowC = -0.22 - stride * 0.65 * math.max(0, cL)

        lArmF = lerp(lArmFU, lArmFC, c)
        rArmF = lerp(rArmFU, rArmFC, c)
        lArmOut = lerp(-0.32, -0.06, c)
        rArmOut = lerp(0.32, 0.06, c)
        -- Compensate rest upperChest asymmetry + A-pose forearm flare so both hands pump strictly parallel to ribs
        lArmTwist = lerp(-0.18, -0.06 * sR, c)
        rArmTwist = lerp(0.06, 0.06 * sL, c)
        lElbow = lerp(lElbowU, lElbowC, c)
        rElbow = lerp(rElbowU, rElbowC, c)
        lElbowLat = lerp(-0.22, 0.04, c)
        rElbowLat = lerp(0.16, -0.04, c)
        lHandPitch = lerp(-0.08 + 0.14 * math.cos(phL - 0.4), 0.95 - 0.35 * math.max(0, cR), c)
        rHandPitch = lerp(-0.08 + 0.14 * math.cos(phR - 0.4), 0.95 - 0.35 * math.max(0, cL), c)
        lHandRoll = lerp(0.04 * sL, 0.08 * math.sin(phR), c)
        rHandRoll = lerp(-0.04 * sR, -0.08 * math.sin(phL), c)
    end

    -- Head & neck: crane neck up while crawling; steady forward focus counteracting torso lean when sprinting
    local snapBurst = math.pow(math.max(0, math.sin(t * 0.85)), 12) * math.sin(t * 21)
    local headYaw = if searching then 0.56 * math.sin(t * 1.4) + 0.14 * snapBurst
        elseif dead then 0.08 * math.sin(t * 43)
        elseif hunting then -hipYaw * 0.35
        else 0.18 * math.sin(t * 0.55) + 0.16 * snapBurst
    local headTilt = if hunting then 0
        elseif dead then 0.16 * math.sin(t * 37)
        else self.animTilt * math.sin(t * 0.6 + 0.5) + 0.18 * snapBurst
    local neckNod = if dead then -0.22 else -0.22 * u - 0.56 * c
    local headNod = if dead then -0.18
        else -0.18 * u - 0.62 * c + (if hunting then 0.04 * math.cos(2 * ph) else 0.06 * math.sin(2 * ph))

    local cClip = self.wraithCrawl
    local rClip = self.wraithRun
    local bClip = self.wraithBite
    local hasCrawl = cClip ~= nil and cClip.bones == #bones
    local hasRun = rClip ~= nil and rClip.bones == #bones
    local hasBite = bClip ~= nil and bClip.bones == #bones
    local cf0, cf1, cAlpha = 0, 0, 0
    if hasCrawl and cClip ~= nil and c > 0.005 then
        cf0, cf1, cAlpha = Anim.sampleParams(cClip, self.crawlTime)
    end
    local rf0, rf1, rAlpha = 0, 0, 0
    if hasRun and rClip ~= nil and not dead and c < 0.995 then
        rf0, rf1, rAlpha = Anim.sampleParams(rClip, self.runTime)
    end
    local bf0, bf1, bAlpha = 0, 0, 0
    if hasBite and self.phase == PHASE.dead and bClip ~= nil then
        bf0, bf1, bAlpha = Anim.sampleClamped(bClip, 0.55 + self.deadT * 1.25)
    end

    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        local delta: Mat4? = nil
        if dead and hasBite and bClip ~= nil then
            local qx, qy, qz, qw = Anim.sampleQuat(bClip, bf0, bf1, bAlpha, i)
            delta = Anim.quatMat4(qx, qy, qz, qw)
        elseif not dead and hasCrawl and cClip ~= nil and hasRun and rClip ~= nil then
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
        else
            Mat4.multiplyAffine(world[i], Mat4.identity(), lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(uboStag, 32 + (i - 1) * 64)
    end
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

-- First-person Remy pose: baked Mixamo Walking.fbx lower body & idle swing + raised flashlight/item arms
function Anim.evalPlayer(self: Game, pitch: number)
    local bones = self.playerBones
    if bones == nil then
        return
    end
    local world = self.playerWorld
    local skin = self.playerSkin
    local rig = Anim.playerRig
    local pb = rig.PB
    local lThumb, lFinger = rig.lThumb, rig.lFinger
    local rThumb, rFinger = rig.rThumb, rig.rFinger
    local f = clampN(self.flashRaise, 0, 1)
    local r = clampN(self.itemRaise, 0, 1)
    local aim = -clampN(pitch, -1.05, 0.70) * 0.62
    local downK = clampN((-pitch - 0.55) / 0.75, 0, 1)
    local wAmp = clampN(self.walkBobAmp, 0, 1)
    local ph = self.walkBobPhase
    local sPh = math.sin(ph)
    local cPh = math.cos(ph)

    local wClip = L3.playerWalk :: AnimClip?
    local hasWalk = wClip ~= nil and wClip.bones == #bones
    local wf0, wf1, wAlpha = 0, 0, 0
    if hasWalk and wClip ~= nil and wAmp > 0.01 then
        wf0, wf1, wAlpha = Anim.sampleParams(wClip, L3.playerWalkT)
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
    local gaitLift = math.max(0, -(L3.playerRootY or 0)) * 1.4
    local lSwayP = 0.045 * wAmp * sPh + gaitLift
    local rSwayP = -0.045 * wAmp * sPh + gaitLift
    local swayY = 0.03 * wAmp * cPh
    local lCurl = lerp(0.28, 1.05, f)
    local rCurl = lerp(0.28, 1.05, r)
    local lThmCurl = lerp(-0.15, -0.55, f)
    local rThmCurl = lerp(0.15, 0.55, r)

    local tmp = Mat4.identity()
    for i = 1, #bones do
        local b = bones[i]
        local delta: Mat4? = nil
        if i == pb.hips then
            if hasWalk then
                delta = sampleWalkDelta(i, wAmp)
            elseif math.abs(hipYaw) > 1e-4 then
                delta = axisAngleMat4(b.axY, hipYaw)
            end
        elseif i == pb.spine then
            local comp = if math.abs(hipYaw) > 1e-4 or downK > 0.005
                then axisAngleMat4(b.axX, -0.16 * downK) * axisAngleMat4(b.axY, -hipYaw * 0.45)
                else Mat4.identity()
            if hasWalk and wAmp > 0.01 then
                delta = Anim.blendDelta(comp, sampleWalkDelta(i, 0.35 * wAmp), wAmp * 0.45)
            elseif math.abs(hipYaw) > 1e-4 or downK > 0.005 then
                delta = comp
            end
        elseif i == pb.spine1 then
            if math.abs(hipYaw) > 1e-4 or downK > 0.005 then
                delta = axisAngleMat4(b.axX, -0.14 * downK) * axisAngleMat4(b.axY, -hipYaw * 0.45)
            end
        elseif i == pb.lThigh or i == pb.rThigh or i == pb.lShin or i == pb.rShin
            or i == pb.lFoot or i == pb.rFoot or i == pb.lToe or i == pb.rToe then
            if hasWalk then
                delta = sampleWalkDelta(i, wAmp)
            elseif i == pb.lThigh then delta = axisAngleMat4(b.axX, lLeg)
            elseif i == pb.rThigh then delta = axisAngleMat4(b.axX, rLeg)
            elseif i == pb.lShin then delta = axisAngleMat4(b.axX, lKnee)
            elseif i == pb.rShin then delta = axisAngleMat4(b.axX, rKnee)
            elseif i == pb.lFoot then delta = axisAngleMat4(b.axX, lFoot)
            elseif i == pb.rFoot then delta = axisAngleMat4(b.axX, rFoot)
            end
        elseif i == pb.lShoulder then
            local idle = if hasWalk then sampleWalkDelta(i, wAmp) else Mat4.identity()
            local raised = axisAngleMat4(b.axZ, -0.08) * axisAngleMat4(b.axY, 0.14)
            delta = Anim.blendDelta(idle, raised, f)
        elseif i == pb.rShoulder then
            local idle = if hasWalk then sampleWalkDelta(i, wAmp) else Mat4.identity()
            local raised = axisAngleMat4(b.axZ, 0.08) * axisAngleMat4(b.axY, -0.14)
            delta = Anim.blendDelta(idle, raised, r)
        elseif i == pb.lUpperArm then
            local restArm = axisAngleMat4(b.axY, 0.20) * axisAngleMat4(b.axZ, 1.20)
            local idle = if hasWalk and wAmp > 0.01 then Anim.blendDelta(restArm, sampleWalkDelta(i, 1), wAmp * 0.65) else restArm
            local raised = axisAngleMat4(b.axX, aim + lSwayP) * axisAngleMat4(b.axY, 1.36 + swayY) * axisAngleMat4(b.axZ, 0.20)
            delta = Anim.blendDelta(idle, raised, f)
        elseif i == pb.lForearm then
            local restArm = axisAngleMat4(b.axY, 0.50) * axisAngleMat4(b.axZ, 0.30)
            local idle = if hasWalk and wAmp > 0.01 then Anim.blendDelta(restArm, sampleWalkDelta(i, 1), wAmp * 0.65) else restArm
            local raised = axisAngleMat4(b.axY, -0.06) * axisAngleMat4(b.axZ, -0.72 + lSwayP * 0.5)
            delta = Anim.blendDelta(idle, raised, f)
        elseif i == pb.lHand then
            local idle = if hasWalk then sampleWalkDelta(i, wAmp) else Mat4.identity()
            local raised = axisAngleMat4(b.axX, 0.20) * axisAngleMat4(b.axY, -0.46) * axisAngleMat4(b.axZ, 0.42)
            delta = Anim.blendDelta(idle, raised, f)
        elseif i == pb.rUpperArm then
            local restArm = axisAngleMat4(b.axY, -0.20) * axisAngleMat4(b.axZ, -1.20)
            local idle = if hasWalk and wAmp > 0.01 then Anim.blendDelta(restArm, sampleWalkDelta(i, 1), wAmp * 0.65) else restArm
            local raised = axisAngleMat4(b.axX, aim + rSwayP) * axisAngleMat4(b.axY, -1.36 + swayY) * axisAngleMat4(b.axZ, -0.20)
            delta = Anim.blendDelta(idle, raised, r)
        elseif i == pb.rForearm then
            local restArm = axisAngleMat4(b.axY, -0.50) * axisAngleMat4(b.axZ, -0.30)
            local idle = if hasWalk and wAmp > 0.01 then Anim.blendDelta(restArm, sampleWalkDelta(i, 1), wAmp * 0.65) else restArm
            local raised = axisAngleMat4(b.axY, 0.06) * axisAngleMat4(b.axZ, 0.72 - rSwayP * 0.5)
            delta = Anim.blendDelta(idle, raised, r)
        elseif i == pb.rHand then
            local idle = if hasWalk then sampleWalkDelta(i, wAmp) else Mat4.identity()
            local raised = axisAngleMat4(b.axX, 0.20) * axisAngleMat4(b.axY, 0.46) * axisAngleMat4(b.axZ, -0.42)
            delta = Anim.blendDelta(idle, raised, r)
        elseif lThumb[i] then
            delta = axisAngleMat4(b.axY, lThmCurl)
        elseif lFinger[i] then
            delta = axisAngleMat4(b.axZ, lCurl)
        elseif rThumb[i] then
            delta = axisAngleMat4(b.axY, rThmCurl)
        elseif rFinger[i] then
            delta = axisAngleMat4(b.axZ, -rCurl)
        end

        local lmat = if delta ~= nil then Mat4.multiplyAffine(tmp, b.localRest, delta) else b.localRest
        if b.parent > 0 then
            Mat4.multiplyAffine(world[i], world[b.parent], lmat)
        else
            Mat4.multiplyAffine(world[i], Mat4.identity(), lmat)
        end
        Mat4.multiplyAffine(skin[i], world[i], b.ibm)
        skin[i]:writeToBuffer(self.playerUboStag, 32 + (i - 1) * 64)
    end
end

local function buildViewMeshes(): { [string]: LocalMesh }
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

    -- Screwed steel access panel covering the Fuse Box (with 4 visible steel screws!)
    local fc = newMesh()
    addBoxMesh(fc, 0.0, 0.0, 0.192, 0.255, 0.345, 0.014, MAT.hand, 2)
    for _, sx in { -0.20, 0.20 } do
        for _, sy in { -0.28, 0.28 } do
            addTubeMesh(fc, { { sx, sy, 0.202 }, { sx, sy, 0.222 } }, { 0.016, 0.016 }, { 0.016, 0.016 }, 8, MAT.hand, 3, false, true)
        end
    end
    meshes["fuseCoverPanel"] = fc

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

    return meshes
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
local function addWorldItems(self: Game, eye: Vec3, fwd: Vec3, right: Vec3, up: Vec3, w: number, h: number, focal: number)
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
        local mesh = meshes["item" .. tostring(it.id)]
        if mesh == nil then continue end
        local ang = it.id * 0.72 + 0.35
        local ca, sa = math.cos(ang), math.sin(ang)
        if it.id == 3 then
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
    if L3.showFloor(self, 2, 26.8) then
        -- Wall Fuse Box at (34.8, FLOOR_H + 1.25, 26.96) facing North (-Z -> yaw = pi)
        if inView(34.8, FLOOR_H + 1.25, 26.86, 18.0) then
            local fb = meshes["fuseBox"]
            if fb ~= nil then
                emitWorldMesh(self, fb, 34.8, FLOOR_H + 1.25, 26.94, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
            if not self.puz.fuseCoverOpen then
                local fc = meshes["fuseCoverPanel"]
                if fc ~= nil then
                    emitWorldMesh(self, fc, 34.8, FLOOR_H + 1.25, 26.94, -1,0,0, 0,1,0, 0,0,-1, 1.0)
                end
            elseif self.puz.fuseInserted then
                local f3 = meshes["item3"]
                if f3 ~= nil then
                    emitWorldMesh(self, f3, 34.8, FLOOR_H + 1.15, 26.80, -1,0,0, 0,1,0, 0,0,-1, 2.5)
                end
            end
        end

        -- Workshop Gate Chain & Padlock (34.5, FLOOR_H + 1.15, 13.5)
        if not self.puz.workshopUnlocked and inView(34.5, FLOOR_H + 1.15, 13.5, 18.0) then
            local ch = meshes["chainLock"]
            if ch ~= nil then
                emitWorldMesh(self, ch, 34.5, FLOOR_H + 1.15, 13.60,  1,0,0, 0,1,0,  0,0,1, 1.0)
                emitWorldMesh(self, ch, 34.5, FLOOR_H + 1.15, 13.40, -1,0,0, 0,1,0,  0,0,-1, 1.0)
            end
        end

        -- Escape Door Chain & Padlock (37.5, FLOOR_H + 1.15, 26.78 — sits cleanly in front of door & planks)
        if not self.puz.escapeChainCut and inView(37.5, FLOOR_H + 1.15, 26.78, 18.0) then
            local ch = meshes["chainLock"]
            if ch ~= nil then
                emitWorldMesh(self, ch, 37.5, FLOOR_H + 1.15, 26.78, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
        end

        -- Escape Door Master Brass Deadbolt (38.62, FLOOR_H + 1.24, 26.86)
        if not self.puz.deadboltUnlocked and inView(38.62, FLOOR_H + 1.24, 26.86, 18.0) then
            local dl = meshes["deadboltLock"]
            if dl ~= nil then
                emitWorldMesh(self, dl, 38.62, FLOOR_H + 1.24, 26.86, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
        end

        -- Hammered Nails on Escape Planks & Closet Planks
        local pn = meshes["plankNails"]
        if pn ~= nil then
            if not self.puz.escapePlanksRemoved and inView(37.5, FLOOR_H + 1.18, 26.80, 18.0) then
                emitWorldMesh(self, pn, 37.5, FLOOR_H + 1.68, 26.80, -1,0,0, 0,1,0, 0,0,-1, 1.0)
                emitWorldMesh(self, pn, 37.5, FLOOR_H + 0.68, 26.80, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
            if not self.puz.closetOpen and inView(18.88, FLOOR_H + 1.12, 18.0, 18.0) then
                emitWorldMesh(self, pn, 18.88, FLOOR_H + 1.42, 18.0, 0,0,-1, 0,1,0, 1,0,0, 0.48)
                emitWorldMesh(self, pn, 18.88, FLOOR_H + 0.82, 18.0, 0,0,-1, 0,1,0, 1,0,0, 0.48)
            end
        end

        -- Study Iron Safe Face (3-spoke wheel + dial + keyhole) when closed
        if not self.puz.safeOpen and inView(20.0, FLOOR_H + 0.55, 4.06, 18.0) then
            local sf = meshes["safeFace"]
            if sf ~= nil then
                emitWorldMesh(self, sf, 20.0, FLOOR_H + 0.55, 4.06, 1,0,0, 0,1,0, 0,0,1, 1.0)
            end
        end
    end

    -- 4. Level 3 Security Keycards, Glowstick Pickups, Thrown Live Glowsticks & Level 3 Lock Hardware
    if L3.showFloor(self, 3, 30.0) then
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
        local gpM, gsM = meshes["glowPack"], meshes["item10"]
        for i, gp in self.glowPickups do
            if not gp.taken and inView(gp.pos.x, gp.pos.y, gp.pos.z, 18.0) then
                local m = if gp.count > 1 then gpM else gsM
                if m ~= nil then
                    local ang = i * 1.15 + 0.4
                    local ca, sa = math.cos(ang), math.sin(ang)
                    emitWorldMesh(self, m, gp.pos.x, gp.pos.y, gp.pos.z,
                        ca, 0, -sa,  0, 1, 0,  sa, 0, ca, 2.4)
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
                    collide = false, tag = "", floor = 3,
                }
                addBoxFaces(self, halo, eye, fwd, right, up, w, h, focal, false, 1)
            end
        end
        -- Level 3 Door Lock Hardware
        if not self.puz.l3CageOpen and inView(49.5, FLOOR_H + 1.15, 49.5, 18.0) then
            local ch = meshes["chainLock"]
            if ch ~= nil then
                emitWorldMesh(self, ch, 49.5, FLOOR_H + 1.15, 49.36, -1,0,0, 0,1,0, 0,0,-1, 1.0)
            end
        end
        if not self.puz.l3VentOpen and inView(10.5, FLOOR_H + 1.25, 70.5, 18.0) then
            local fc = meshes["fuseCoverPanel"]
            if fc ~= nil then
                emitWorldMesh(self, fc, 10.64, FLOOR_H + 1.25, 70.5, 0,0,1, 0,1,0, 1,0,0, 1.6)
            end
        end
        if not self.puz.l3HatchOpen and inView(16.5, FLOOR_H + 1.25, 94.5, 18.0) then
            local sf = meshes["safeFace"]
            if sf ~= nil then
                emitWorldMesh(self, sf, 16.64, FLOOR_H + 1.25, 94.5, 0,0,1, 0,1,0, 1,0,0, 0.9)
            end
        end
    end
end

-- First-person sculpted hands & procedural 3D held items
local function addViewModel(self: Game, eye: Vec3, fwd: Vec3, right: Vec3, up: Vec3, yaw: number)
    if (self.phase ~= PHASE.play and self.phase ~= PHASE.paused) or self.hidden then
        return
    end
    local meshes = self.viewMeshes
    if meshes == nil then
        return
    end
    local pw = self.playerWorld
    local hasRig = self.playerBones ~= nil and #pw >= 56
    local pSy, pCy = math.sin(yaw), math.cos(yaw)
    local px0, py0, pz0 = eye.x - pSy * 0.22, eye.y - 1.60 + (L3.playerRootY or 0), eye.z - pCy * 0.22
    local function boneWorld(idx: number): (number, number, number)
        local m = pw[idx]
        local lx, ly, lz = m.m14, m.m24, m.m34
        return px0 + lx * pCy + lz * pSy, py0 + ly, pz0 - lx * pSy + lz * pCy
    end
    local function emitGripMesh(m: LocalMesh, idxB: number, pnkB: number, mid1B: number, mid2B: number, mid3B: number, thmB: number, fwdPush: number, upShift: number)
        local ix, iy, iz = boneWorld(idxB)
        local kx, ky, kz = boneWorld(pnkB)
        local m1x, m1y, m1z = boneWorld(mid1B)
        local m2x, m2y, m2z = boneWorld(mid2B)
        local m3x, m3y, m3z = boneWorld(mid3B)
        local tx, ty, tz = boneWorld(thmB)
        local cx = 0.25 * (m1x + m2x + m3x + tx)
        local cy = 0.25 * (m1y + m2y + m3y + ty)
        local cz = 0.25 * (m1z + m2z + m3z + tz)
        local fzx, fzy, fzz = ix - kx, iy - ky, iz - kz
        local fl = math.sqrt(fzx * fzx + fzy * fzy + fzz * fzz)
        if fl < 1e-4 then fl = 1 end
        fzx, fzy, fzz = fzx / fl, fzy / fl, fzz / fl
        local uhx, uhy, uhz = tx - cx, ty - cy + 0.35, tz - cz
        local rxx, rxy, rxz = uhy * fzz - uhz * fzy, uhz * fzx - uhx * fzz, uhx * fzy - uhy * fzx
        local rl = math.sqrt(rxx * rxx + rxy * rxy + rxz * rxz)
        if rl < 1e-4 then rl = 1 end
        rxx, rxy, rxz = rxx / rl, rxy / rl, rxz / rl
        local uxx, uxy, uxz = fzy * rxz - fzz * rxy, fzz * rxx - fzx * rxz, fzx * rxy - fzy * rxx
        emitWorldMesh(self, m,
            cx + fzx * fwdPush + uxx * upShift,
            cy + fzy * fwdPush + uxy * upShift,
            cz + fzz * fwdPush + uxz * upShift,
            rxx, rxy, rxz, uxx, uxy, uxz, fzx, fzy, fzz, 1.0)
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
        local im = meshes["item" .. tostring(hid)]
        if im ~= nil then
            if hasRig then
                emitGripMesh(im, 48, 56, 40, 41, 42, 45, 0.004, -0.007)
            else
                emitCamMesh(im, 0.146 + bobX, -0.124 + bobY, 0.210, -0.34, 0.30)
            end
        end
    end
end

-- render the whole 3D scene through the GPU pipeline: upload the world-space
-- quads + the camera uniform, run one render pass (the hardware depth buffer
-- resolves all the ordering), and composite the canvas over the artboard
local function drawScene(self: Game, renderer: Renderer)
    local canvas, depthView = self.canvas, self.depthView
    local pipeO, pipeE = self.pipeO, self.pipeE
    local vbufO, vbufE = self.vbufO, self.vbufE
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
    local eyeY = self.pos.y + (if hiddenSpot ~= nil then (if hiddenSpot.kind == "bench" then 0.42 else 1.25) else 1.6)
    local yaw, pitch = self.yaw, self.pitch
    local bobSwayX = 0
    if self.phase == PHASE.play and not self.hidden then
        local sprintFrac = if self.sprinting then 1 else 0
        local vBob = lerp(0.028, 0.056, sprintFrac) * self.walkBobAmp
        local hSway = lerp(0.008, 0.018, sprintFrac) * self.walkBobAmp
        local pBob = lerp(0.003, 0.008, sprintFrac) * self.walkBobAmp
        local breathe = math.sin(self.time * 3.4) * 0.011 * exhaust
        eyeY += math.sin(self.walkBobPhase) * vBob + breathe
        bobSwayX = math.cos(self.walkBobPhase * 0.5) * hSway
        pitch = clampN(pitch + math.sin(self.walkBobPhase) * pBob + math.sin(self.time * 3.4) * 0.005 * exhaust, -PITCH_MAX, PITCH_MAX)
    end
    local eye = v3(self.pos.x + math.cos(yaw) * bobSwayX, eyeY, self.pos.z - math.sin(yaw) * bobSwayX)
    if (self.phase == PHASE.play or self.phase == PHASE.paused) and not self.hidden then
        -- Collide camera position directly against walls/props/furniture + clamp vertically within room/stair bounds
        eye.x, eye.z = collide(self, eye.x, eye.z, CAM_R, eye.y)
        local floorBase = groundY(eye.x, eye.z, self.pos.y)
        local ceilTop = if eye.x >= 44.8 or floorForY(eye.y) == 2 then FLOOR_H + WALLH else WALLH
        eye.y = clampN(eye.y, floorBase + 0.25, ceilTop - 0.25)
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

    local flash = self.flashOn and self.phase == PHASE.play
    local flicker = 1
    if flash then
        flicker = 0.9 + 0.1 * math.sin(self.time * 31) + 0.06 * math.sin(self.time * 7.1)
    end
    local eyeGlow = if self.phase == PHASE.dead then 2.2 else 1.0

    -- the per-frame uniform (layout matches the U struct in scene.wgsl):
    -- three vec3 slots (16 B) + two vec4 slots, written through Vector
    Vector.xyz(eye.x, eye.y, eye.z):writeVec4(uboStag, 0, 0)
    Vector.xyz(fwd.x, fwd.y, fwd.z):writeVec4(uboStag, 16, 0)
    Vector.xyz(right.x, right.y, right.z):writeVec4(uboStag, 32, 0)
    Vector.xyz(up.x, up.y, up.z):writeVec4(uboStag, 48, 0)
    Vector.xyz(focal, w, h):writeVec4(uboStag, 64, self.time)
    Vector.xyz(if flash then 1 else 0, flicker, if self.signOn then 1 else 0):writeVec4(uboStag, 80, eyeGlow)
    for i = 1, 4 do
        local br = self.breakers[i]
        if br ~= nil then
            Vector.xyz(br.pos.x, br.pos.y + 0.35, br.pos.z):writeVec4(uboStag, 96 + (i - 1) * 16, if br.on then 1 else 0)
        else
            Vector.xyz(0, 0, 0):writeVec4(uboStag, 96 + (i - 1) * 16, 0)
        end
    end
    -- Slots 0..4 (160..224): thrown active glowsticks + held left-hand glowstick in slot 4
    for i = 1, 5 do
        local off = 160 + (i - 1) * 16
        if i <= 4 then
            local lg = self.liveGlows[i]
            if lg ~= nil and lg.life > 0 then
                local fade = clampN(lg.life / 3.0, 0, 1)
                Vector.xyz(lg.pos.x, lg.pos.y + 0.08, lg.pos.z):writeVec4(uboStag, off, fade)
            else
                Vector.xyz(0, 0, 0):writeVec4(uboStag, off, 0)
            end
        elseif self.glowHolding and self.phase == PHASE.play and not self.hidden then
            Vector.xyz(eye.x + fwd.x * 0.36 - right.x * 0.16 - up.x * 0.12,
                eye.y + fwd.y * 0.36 - right.y * 0.16 - up.y * 0.12,
                eye.z + fwd.z * 0.36 - right.z * 0.16 - up.z * 0.12):writeVec4(uboStag, off, 0.72)
        else
            Vector.xyz(0, 0, 0):writeVec4(uboStag, off, 0)
        end
    end
    -- Flickering Level 3 wall security lights (240..288)
    for i = 1, 4 do
        local sl = self.secLights[i]
        local off = 240 + (i - 1) * 16
        if sl ~= nil then
            Vector.xyz(sl.pos.x, sl.pos.y, sl.pos.z):writeVec4(uboStag, off, sl.seed)
        else
            Vector.xyz(0, 0, 0):writeVec4(uboStag, off, 0)
        end
    end
    uboBuf:write(uboStag, 0, 0, UBO_SIZE)

    -- one fresh quad stream per frame (the depth buffer is cleared in the pass)
    self.vertO = 0
    self.vertE = 0
    for _, b in self.boxes do
        if not L3.showFloor(self, b.floor, b.z) then
            continue
        end
        addBoxFaces(self, b, eye, fwd, right, up, w, h, focal, flash, flicker)
    end
    L3.emitRotBoxes(self, eye, fwd, right, up, w, h, focal, flash, flicker)
    addWorldItems(self, eye, fwd, right, up, w, h, focal)
    local usePlayerMesh = (self.phase == PHASE.play or self.phase == PHASE.paused) and not self.hidden
        and self.pipeP ~= nil and self.playerVBuf ~= nil and self.playerIBuf ~= nil and self.playerIdxCount > 0
    if usePlayerMesh and self.playerUbo ~= nil then
        local pSy, pCy = math.sin(yaw), math.cos(yaw)
        local pRootY = 0
        if L3.playerWalk ~= nil and self.walkBobAmp > 0.01 then
            local _, ry = Anim.sampleRoot(L3.playerWalk, L3.playerWalkT)
            pRootY = ry * clampN(self.walkBobAmp, 0, 1)
        end
        L3.playerRootY = pRootY
        Vector.xyz(eye.x - pSy * 0.22, eye.y - 1.60 + pRootY, eye.z - pCy * 0.22):writeVec4(self.playerUboStag, 0, 1.0)
        Vector.xyz(pSy, pCy, self.time):writeVec4(self.playerUboStag, 16, 0)
        Anim.evalPlayer(self, pitch)
        self.playerUbo:write(self.playerUboStag, 0, 0, WRAITH_UBO_SIZE)
    else
        L3.playerRootY = 0
    end
    addViewModel(self, eye, fwd, right, up, yaw)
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
    local shroudRatio = wraithScale / 1.32
    local drawMonsters: { Monster } = {}
    if useWraithMesh then
        local list: { Monster } = if self.phase == PHASE.dead then { self.monsters[self.killerIdx] or self.monsters[1] } else self.monsters
        local svPos, svState, svPhase, svHunch, svStride, svReach, svTilt, svFreq, svCrawl, svCT, svRT =
            self.mpos, self.mstate, self.animPhase, self.animHunch, self.animStride, self.animReach,
            self.animTilt, self.animFreq, self.animCrawl, self.crawlTime, self.runTime
        for idx, m in list do
            if m.ubo == nil then continue end
            if self.phase ~= PHASE.dead and not L3.showFloor(self, floorForY(m.pos.y), m.pos.z) then
                continue
            end
            L3.syncActiveMonster(self, m)
            local mpx = if self.phase == PHASE.dead then mx else m.pos.x
            local mpz = if self.phase == PHASE.dead then mz else m.pos.z
            local mpYaw = if self.phase == PHASE.dead then mYaw else m.headYaw
            local moving = self.phase == PHASE.play and m.state ~= MSTATE.search
            local ph = m.animPhase
            local runShift, runBob = 0, 0
            if self.wraithRun ~= nil then
                runShift, runBob = Anim.sampleRoot(self.wraithRun, m.runTime)
            elseif moving and m.state == MSTATE.hunt then
                runBob = (-0.01 - 0.09 * math.cos(2 * ph)) / wraithScale
            end
            local crawlShift, crawlBob = 0, -0.45
            if self.wraithCrawl ~= nil then
                crawlShift, crawlBob = Anim.sampleRoot(self.wraithCrawl, m.crawlTime)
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
            local weightShift = if moving then lerp(runShift, crawlShift, m.animCrawl) * wraithScale else 0
            local offX = if self.phase == PHASE.dead then (bx * cy + bz * sy) else (cy * weightShift)
            local offZ = if self.phase == PHASE.dead then (-bx * sy + bz * cy) else (-sy * weightShift)
            Vector.xyz(mpx + offX, wyBase + bob, mpz + offZ):writeVec4(m.uboStag, 0, wraithScale)
            Vector.xyz(sy, cy, m.pale):writeVec4(m.uboStag, 16, scareFlash)
            evalWraithPose(self, m.uboStag, m.world, m.skin)
            m.ubo:write(m.uboStag, 0, 0, WRAITH_UBO_SIZE)
            drawMonsters[#drawMonsters + 1] = m
        end
        self.mpos, self.mstate, self.animPhase, self.animHunch, self.animStride, self.animReach,
            self.animTilt, self.animFreq, self.animCrawl, self.crawlTime, self.runTime =
            svPos, svState, svPhase, svHunch, svStride, svReach, svTilt, svFreq, svCrawl, svCT, svRT
    end
    local drawShroud = false
    if drawShroud and self.shroudVBuf ~= nil then
        local toEyeX, toEyeZ = eye.x - mx, eye.z - mz
        local dXZ = math.sqrt(toEyeX * toEyeX + toEyeZ * toEyeZ)
        local dirX, dirZ = 0, 1
        if dXZ > 0.01 then
            dirX, dirZ = toEyeX / dXZ, toEyeZ / dXZ
        end
        local wyBase = if self.phase == PHASE.dead and self.deadT < 1.0 then self.pos.y else self.mpos.y
        local cy = wyBase + lerp(1.08, 0.54, self.animCrawl) * shroudRatio
        local d3 = math.sqrt(toEyeX * toEyeX + (eye.y - cy) * (eye.y - cy) + toEyeZ * toEyeZ)
        -- billboard right/up in world space, shifted in front of torso
        local rx, rz = -dirZ, dirX
        local shift = 0.38 * shroudRatio
        local cx, cz = mx + dirX * shift, mz + dirZ * shift
        local hw = lerp(1.05, 1.25, self.animCrawl) * shroudRatio
        local hh = lerp(1.18, 0.72, self.animCrawl) * shroudRatio
        local st = self.shroudStag
        local corners = {
            { cx - rx * hw, cy - hh, cz - rz * hw, -1, -1 },
            { cx + rx * hw, cy - hh, cz + rz * hw,  1, -1 },
            { cx - rx * hw, cy + hh, cz - rz * hw, -1,  1 },
            { cx + rx * hw, cy + hh, cz + rz * hw,  1,  1 },
        }
        for i = 1, 4 do
            local c = corners[i]
            local off = (i - 1) * 32
            Vector.xyz(c[1], c[2], c[3]):writeVec4(st, off, c[4])
            Vector.xyz(c[5], d3, scareFlash):writeVec4(st, off + 16, 0)
        end
        self.shroudVBuf:write(st, 0, 0, 128)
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
            if m.bg ~= nil then
                pass:setPipeline(self.pipeM)
                pass:setBindGroup(1, m.bg)
                pass:setVertexBuffer(0, self.wraithVBuf)
                pass:setIndexBuffer(self.wraithIBuf, 'uint16')
                pass:drawIndexed(self.wraithIdxCount)
            end
        end
    end
    if usePlayerMesh and self.pipeP ~= nil and self.playerBG ~= nil and self.playerVBuf ~= nil and self.playerIBuf ~= nil then
        pass:setPipeline(self.pipeP)
        pass:setBindGroup(1, self.playerBG)
        pass:setVertexBuffer(0, self.playerVBuf)
        pass:setIndexBuffer(self.playerIBuf, 'uint16')
        pass:drawIndexed(self.playerIdxCount)
    end
    if drawShroud and self.pipeS ~= nil and self.shroudVBuf ~= nil then
        pass:setPipeline(self.pipeS)
        pass:setVertexBuffer(0, self.shroudVBuf)
        pass:draw(4)
    end
    pass:setPipeline(pipeE)
    pass:setVertexBuffer(0, vbufE)
    if self.vertE > 0 then
        pass:draw(self.vertE)
    end
    pass:finish()
    renderer:drawImage(canvas.image, imgSampler, 'srcOver', 1)
end

-- ---------------------------------------------------------------------------
-- construction + reset
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- the GPU scene: the canvas, the real hardware depth buffer, the vertex
-- buffers, the per-frame uniform, and the two pipelines from scene.wgsl
-- ---------------------------------------------------------------------------

local function buildGpu(self: Game, context: Context): boolean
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
    local bindGroup = GPUBindGroup.new({layout = layout, ubos = {{slot = 0, buffer = uboBuf}}})
    local vlayout: VertexBufferLayout = {
        stride = VSTRIDE,
        attributes = ({
            {format = 'float32x4', slot = 0},
            {format = 'float32x4', slot = 1, offset = 16},
            {format = 'float32x4', slot = 2, offset = 32},
        } :: { VertexAttribute }),
    }
    local fmt = canvas.format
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
    self.canvas = canvas
    self.depthTex = depth
    self.depthView = depthView
    self.vbufO = vbufO
    self.vbufE = vbufE
    self.uboBuf = uboBuf
    self.bindGroup = bindGroup
    self.pipeO = pipeO
    self.pipeE = pipeE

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
        local wRun = context:blob("wraithRun")
        if wRun ~= nil then
            self.wraithRun = Anim.loadClip(wRun.data)
        end
        local wBite = context:blob("wraithBite")
        if wBite ~= nil then
            self.wraithBite = Anim.loadClip(wBite.data)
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
            Anim.evalPlayer(self, 0)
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
        boxes = {}, grid = {}, navBlocked = {}, waypoints = {}, waypoints2 = {}, waypoints3 = {},
        rotBoxes = {}, drySpots = {}, keycards = {}, glowPickups = {}, liveGlows = {}, secLights = {},
        monsters = {
            L3.makeMonster(1, 0.0, 37.5, 0, 7.5, 31.5, 7.5),
            L3.makeMonster(2, 1.0, 37.5, FLOOR_H, 43.5, 37.5, 36.0),
        },
        killerIdx = 1, keycardsHeld = 0, glowSticks = 0, glowHolding = false,
        walkSplashT = 0.25, suppressLeftClick = false,
        breakers = {}, hazards = {}, closets = {},
        items = {}, intDoors = {}, heldItem = 0,
        puz = {
            fuseCoverOpen = false, fuseInserted = false, workshopUnlocked = false,
            closetOpen = false, safeOpen = false,
            escapeChainCut = false, escapePlanksRemoved = false, deadboltUnlocked = false, escapeOpen = false,
            l3VentOpen = false, l3CageOpen = false, l3UtilityOpen = false, l3HatchOpen = false, l3ExitOpen = false,
        },
        doorOpen = false, doorUnlocked = false, breakersOn = 0, signOn = false, keys = {},
        canvas = nil, depthTex = nil, depthView = nil,
        vbufO = nil, vbufE = nil, uboBuf = nil, bindGroup = nil,
        pipeO = nil, pipeE = nil, pipeM = nil, pipeS = nil,
        shroudVBuf = nil, shroudStag = buffer.create(128),
        wraithVBuf = nil, wraithIBuf = nil, wraithIdxCount = 0,
        wraithUbo = nil, wraithUboStag = buffer.create(WRAITH_UBO_SIZE),
        wraithLayout = nil, wraithBG = nil, wraithImg = nil, wraithSampler = nil,
        wraithBones = nil, wraithWorld = {}, wraithSkin = {},
        wraithCrawl = nil, wraithRun = nil, wraithBite = nil, crawlTime = 0, runTime = 0,
        pipeP = nil, playerVBuf = nil, playerIBuf = nil, playerIdxCount = 0,
        playerUbo = nil, playerUboStag = buffer.create(WRAITH_UBO_SIZE),
        playerBG = nil, playerImg = nil,
        playerBones = nil, playerWorld = {}, playerSkin = {},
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
        vmPhase = nil, vmMonster = nil, vmBreakers = nil, vmStamina = nil, vmFlash = nil,
        vmHidden = nil, vmMdist = nil, vmPx = nil, vmPz = nil, vmMx = nil, vmMz = nil, vmCursor = nil,
        vmLookDX = nil, vmLookDY = nil, vmPtrLock = nil, vmRightClick = nil, lastRightClick = 0,
    }
end

-- begin (or restart) a run
local function resetGame(self: Game)
    self.pos = v3(4.5, 0, 13.5)
    self.yaw = 0
    self.pitch = 0
    self.vel = v3(0, 0, 0)
    self.stamina = 100
    self.sprinting = false
    self.flashOn = false
    self.hidden = false
    self.hiddenSlot = -1
    self.seenEntering = false
    self.noiseLevel = 0
    self.lightExposure = 0
    self.lightPos = v3(4.5, 0, 13.5)
    self.walkBobPhase = 0
    self.walkBobAmp = 0
    L3.playerWalkT = 0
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
    self.keycardsHeld = 0
    self.glowSticks = 0
    self.glowHolding = false
    self.walkSplashT = 0.25
    self.suppressLeftClick = false
    self.liveGlows = {}
    if self.monsters[1] ~= nil then
        local m1 = self.monsters[1]
        m1.pos = v3(37.5, 0, 7.5); m1.state = MSTATE.patrol; m1.target = v3(31.5, 0, 7.5)
        m1.headYaw = 0; m1.stateT = 0; m1.listenT = 0; m1.listenMax = 3.2; m1.swirlT = 0; m1.angle = 0
        m1.stuckT = 0; m1.progPos = v3(37.5, 0, 7.5); m1.noProgT = 0; m1.stepPhase = 0
        m1.lightExposure = 0; m1.lightPos = v3(37.5, 0, 7.5)
        m1.animPhase = 0; m1.animHunch = 0.52; m1.animStride = 0.58; m1.animReach = 1.48
        m1.animTilt = 0.16; m1.animFreq = 5.4; m1.animCrawl = 1.0; m1.crawlTime = 0; m1.runTime = 0
    end
    if self.monsters[2] ~= nil then
        local m2 = self.monsters[2]
        m2.pos = v3(37.5, FLOOR_H, 43.5); m2.state = MSTATE.patrol; m2.target = v3(37.5, FLOOR_H, 36.0)
        m2.headYaw = 0; m2.stateT = 0; m2.listenT = 0; m2.listenMax = 3.2; m2.swirlT = 0; m2.angle = 0
        m2.stuckT = 0; m2.progPos = v3(37.5, FLOOR_H, 43.5); m2.noProgT = 0; m2.stepPhase = 0
        m2.lightExposure = 0; m2.lightPos = v3(37.5, FLOOR_H, 43.5)
        m2.animPhase = 0; m2.animHunch = 0.52; m2.animStride = 0.58; m2.animReach = 1.48
        m2.animTilt = 0.16; m2.animFreq = 5.4; m2.animCrawl = 1.0; m2.crawlTime = 0; m2.runTime = 0
    end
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
    self.heldItem = 0
    self.puz = {
        fuseCoverOpen = false, fuseInserted = false, workshopUnlocked = false,
        closetOpen = false, safeOpen = false,
        escapeChainCut = false, escapePlanksRemoved = false, deadboltUnlocked = false, escapeOpen = false,
        l3VentOpen = false, l3CageOpen = false, l3UtilityOpen = false, l3HatchOpen = false, l3ExitOpen = false,
    }
    for _, br in self.breakers do
        br.on = false
        br.leverAnim = 0
    end
    for _, hz in self.hazards do
        hz.armed = true
    end
    for _, it in self.items do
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
    -- restore Floor 1 + Floor 2 doors, locks, safe, closet, and LED states
    for _, b in self.boxes do
        if b.tag == "door" then
            b.x, b.y, b.z = 43.5, 1.3, 22.5
            b.sx, b.sy, b.sz = 0.15, 2.6, 3.0
        elseif b.tag == "escapeDoor" then
            b.x, b.y, b.z = 37.5, FLOOR_H + 1.3, 27.0
            b.sx, b.sy, b.sz = 3.0, 2.6, 0.16
            b.collide = true
        elseif b.tag == "escapeSign" then
            b.flag = 2
        elseif b.tag == "fuseCover" then
            b.x, b.y, b.z = 34.8, FLOOR_H + 1.25, 26.70
            b.sx, b.sy, b.sz = 0.52, 0.68, 0.06
        elseif b.tag == "fuseCore" then
            b.x, b.y, b.z = 34.8, -10.0, 26.72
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
            b.sx, b.sy, b.sz = 0.08, 0.20, 1.36
            b.collide = true
        elseif b.tag == "safeDoor" then
            b.x, b.y, b.z = 20.0, FLOOR_H + 0.55, 4.02
            b.sx, b.sy, b.sz = 0.96, 1.04, 0.08
            b.collide = true
        elseif b.tag == "l3UtilityDoor" then
            b.x, b.y, b.z = 16.5, FLOOR_H + 1.3, 34.5
            b.sx, b.sy, b.sz = 0.18, 2.6, 3.0
            b.collide = true
        elseif b.tag == "l3CageDoor" then
            b.x, b.y, b.z = 49.5, FLOOR_H + 1.3, 49.5
            b.sx, b.sy, b.sz = 3.0, 2.6, 0.18
            b.collide = true
        elseif b.tag == "l3VentDoor" then
            b.x, b.y, b.z = 10.5, FLOOR_H + 1.3, 70.5
            b.sx, b.sy, b.sz = 0.18, 2.6, 3.0
            b.collide = true
        elseif b.tag == "l3HatchDoor" then
            b.x, b.y, b.z = 16.5, FLOOR_H + 1.3, 94.5
            b.sx, b.sy, b.sz = 0.18, 2.6, 3.0
            b.collide = true
        elseif b.tag == "l3ExitDoor" then
            b.x, b.y, b.z = 37.5, FLOOR_H + 1.3, 105.0
            b.sx, b.sy, b.sz = 3.0, 2.6, 0.18
            b.collide = true
        elseif b.tag == "l3ExitSign" then
            b.flag = 2
        elseif string.sub(b.tag, 1, 9) == "l3ExitLed" then
            b.flag = 0
        elseif b.mat >= 8 and b.mat < 12 then
            b.flag = 0
        end
    end
    stopAll(self)
    self.keys = {}
    self.turnVel = 0
    self.pitchVel = 0
    -- re-baseline the mouse so a stale pointer position can't twitch the camera
    self.lastPointerX = nil
    self.lastPointerY = nil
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
    }
    self.tEscapeLocks = {
        makeText(self, "ESCAPE LOCKS 0/4", 26, grey),
        makeText(self, "ESCAPE LOCKS 1/4", 26, grey),
        makeText(self, "ESCAPE LOCKS 2/4", 26, grey),
        makeText(self, "ESCAPE LOCKS 3/4", 26, grey),
        makeText(self, "ESCAPE UNLOCKED", 26, green),
    }
    self.tDropHint = makeText(self, "[G] DROP", 20, dim)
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
        makeText(self, "T H E   B A C K R O O M S", 64, Color.rgb(215, 205, 180)),
        makeText(self, "THREE ZONES. TWO THREATS. ONE WAY OUT.", 24, dim),
        makeText(self, "WASD  MOVE      ARROWS / MOUSE  LOOK      SHIFT  SPRINT", 24, dim),
        makeText(self, "CLICK / F  FLASHLIGHT    RMB / R  GLOWSTICK    E  USE    G  DROP", 24, dim),
        makeText(self, "THEY ARE BLIND. STAND STILL OR STAY DRY IN THE FLOOD.", 24, dim),
        makeText(self, "PRESS SPACE TO ENTER", 30, Color.rgb(220, 210, 180)),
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

local function navNodeForWorld(x: number, y: number, z: number): (number, number, number)
    local ix = clampN(math.floor(x / NAV_STEP + 0.5), 0, NAV_W - 1)
    local iz = clampN(math.floor(z / NAV_STEP + 0.5), 0, NAV_H - 1)
    local f = if ix >= 90 and iz >= 30 and iz <= 41 then 1
        elseif ix >= 90 and iz >= 42 and iz <= 48 then 0
        elseif y >= 1.8 then 1
        else 0
    return f, ix, iz
end

local function isNavWalkable(self: Game, f: number, ix: number, iz: number): boolean
    if ix < 0 or ix >= NAV_W or iz < 0 or iz >= NAV_H then
        return false
    end
    local idx = f * NAV_CELLS + iz * NAV_W + ix + 1
    if self.navBlocked[idx] then
        return false
    end
    if f == 0 then
        if ix >= 84 and iz >= 42 and iz <= 48 then
            return self.doorOpen
        end
    else
        if ix >= 84 and iz >= 30 and iz <= 41 then
            return self.doorOpen
        end
        if ix >= 66 and ix <= 72 and iz >= 25 and iz <= 29 then
            return self.puz.workshopUnlocked
        end
        if iz == 54 then
            return self.puz.escapeOpen
        end
        if ix >= 30 and ix <= 35 and iz >= 66 and iz <= 71 then
            return self.puz.l3UtilityOpen
        end
        if ix >= 96 and ix <= 101 and iz >= 96 and iz <= 101 then
            return self.puz.l3CageOpen
        end
        if ix >= 18 and ix <= 23 and iz >= 138 and iz <= 143 then
            return self.puz.l3VentOpen
        end
        if ix >= 30 and ix <= 35 and iz >= 186 and iz <= 191 then
            return self.puz.l3HatchOpen
        end
        if iz >= 210 then
            return self.puz.l3ExitOpen
        end
    end
    return true
end

local function snapToWalkable(self: Game, f: number, ix: number, iz: number, wx: number, wz: number): (number, number)
    if isNavWalkable(self, f, ix, iz) then
        return ix, iz
    end
    local bestD = math.huge
    local bx, bz = ix, iz
    for rad = 1, 3 do
        for dz = -rad, rad do
            for dx = -rad, rad do
                local nx, nz = ix + dx, iz + dz
                if isNavWalkable(self, f, nx, nz) then
                    local d = dist2(wx, wz, nx * NAV_STEP, nz * NAV_STEP)
                    if d < bestD then
                        bestD = d
                        bx, bz = nx, nz
                    end
                end
            end
        end
        if bestD < math.huge then
            return bx, bz
        end
    end
    return ix, iz
end

local DIRS8 = {
    { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
    { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 },
}

local STEER_ANGLES = { 0.45, -0.45, 0.85, -0.85, 1.30, -1.30, 1.75, -1.75, 2.25, -2.25 }

-- Local fallback ray-fan avoidance around dynamic close-range props
local function steerAroundProps(self: Game, sx: number, sz: number, tx: number, tz: number, y: number): (number, number)
    local pad = MON_R - 0.04
    if segmentBlocked(self, sx, sz, tx, tz, pad, y) == nil then
        return tx, tz
    end
    local dx, dz = tx - sx, tz - sz
    local d = math.sqrt(dx * dx + dz * dz)
    if d < 0.05 then
        return tx, tz
    end
    local base = math.atan2(dz, dx)
    local probeD = math.min(2.2, math.max(1.1, d))
    local flip = if self.mangle < 0 then -1 else 1
    local bestFrac = -1.0
    local bestX, bestZ = tx, tz
    for _, rawOff in STEER_ANGLES do
        local ang = base + rawOff * flip
        local px = sx + math.cos(ang) * probeD
        local pz = sz + math.sin(ang) * probeD
        local hit = segmentBlocked(self, sx, sz, px, pz, pad - 0.02, y)
        if hit == nil then
            return px, pz
        end
        if hit > bestFrac then
            bestFrac = hit
            bestX, bestZ = px, pz
        end
    end
    return bestX, bestZ
end

-- 0.5m x 0.5m 8-way BFS across both floors (with 8-step string-pulling) so the
-- Wraith routes smoothly around benches, desks, lockers, shelves, pillars, and stairs
local function nextMazeStep(self: Game, sx: number, sy: number, sz: number, tx: number, ty: number, tz: number): (number, number)
    local sf, sRawX, sRawZ = navNodeForWorld(sx, sy, sz)
    local tf, tRawX, tRawZ = navNodeForWorld(tx, ty, tz)
    if sf == tf and math.abs(sy - ty) < 1.2 and segmentBlocked(self, sx, sz, tx, tz, MON_R - 0.02, sy) == nil then
        return tx, tz
    end
    local sxCell, szCell = snapToWalkable(self, sf, sRawX, sRawZ, sx, sz)
    local txCell, tzCell = snapToWalkable(self, tf, tRawX, tRawZ, tx, tz)
    if sf == tf and sxCell == txCell and szCell == tzCell then
        return steerAroundProps(self, sx, sz, tx, tz, sy)
    end
    local total = NAV_CELLS * 2
    local parent = table.create(total, 0)
    local queue = table.create(total, 0)
    local tIdx = tf * NAV_CELLS + tzCell * NAV_W + txCell + 1
    local sIdx = sf * NAV_CELLS + szCell * NAV_W + sxCell + 1
    parent[tIdx] = tIdx
    local head, tail = 1, 1
    queue[1] = tIdx
    local found = false
    while head <= tail do
        local cur = queue[head]
        head += 1
        if cur == sIdx then
            found = true
            break
        end
        local rem = cur - 1
        local cf = math.floor(rem / NAV_CELLS)
        local rem2 = rem % NAV_CELLS
        local cz = math.floor(rem2 / NAV_W)
        local cx = rem2 % NAV_W
        for _, d in DIRS8 do
            local dx, dz = d[1], d[2]
            local nx, nz = cx + dx, cz + dz
            if isNavWalkable(self, cf, nx, nz) then
                -- Prevent corner cutting on diagonal steps
                if dx == 0 or dz == 0 or (isNavWalkable(self, cf, cx + dx, cz) and isNavWalkable(self, cf, cx, cz + dz)) then
                    local nIdx = cf * NAV_CELLS + nz * NAV_W + nx + 1
                    if parent[nIdx] == 0 then
                        parent[nIdx] = cur
                        tail += 1
                        queue[tail] = nIdx
                    end
                end
            end
        end
        -- Stairwell bridge: connect Floor 1 lower landing seam (iz=42) <-> Stair ramp (iz=41) across walkable width
        if self.doorOpen then
            if cf == 0 and cz == 42 and cx >= 91 and cx <= 95 and isNavWalkable(self, 1, cx, 41) then
                local nIdx = NAV_CELLS + 41 * NAV_W + cx + 1
                if parent[nIdx] == 0 then
                    parent[nIdx] = cur
                    tail += 1
                    queue[tail] = nIdx
                end
            elseif cf == 1 and cz == 41 and cx >= 91 and cx <= 95 and isNavWalkable(self, 0, cx, 42) then
                local nIdx = 42 * NAV_W + cx + 1
                if parent[nIdx] == 0 then
                    parent[nIdx] = cur
                    tail += 1
                    queue[tail] = nIdx
                end
            end
        end
    end
    if not found or parent[sIdx] == 0 or parent[sIdx] == sIdx then
        return steerAroundProps(self, sx, sz, tx, tz, sy)
    end
    -- String-pull up to 8 steps (4.0m) ahead for smooth paths around furniture & pillars
    local cur = parent[sIdx]
    local bestX, bestZ = 0, 0
    local haveBest = false
    for step = 1, 8 do
        local remN = cur - 1
        local nf = math.floor(remN / NAV_CELLS)
        local remN2 = remN % NAV_CELLS
        local ncz = math.floor(remN2 / NAV_W)
        local ncx = remN2 % NAV_W
        local wx, wz = ncx * NAV_STEP, ncz * NAV_STEP
        if step == 1 then
            bestX, bestZ, haveBest = wx, wz, true
        elseif nf == sf and segmentBlocked(self, sx, sz, wx, wz, MON_R - 0.02, sy) == nil then
            bestX, bestZ = wx, wz
        else
            break
        end
        if cur == tIdx or parent[cur] == 0 or parent[cur] == cur then
            break
        end
        cur = parent[cur]
    end
    if haveBest then
        return bestX, bestZ
    end
    return steerAroundProps(self, sx, sz, tx, tz, sy)
end

-- a loud one-shot in the world: draws monsters across floors once accessible
local function loudSound(self: Game, wx: number, wz: number, radius: number, wyOpt: number?, listenDurOpt: number?)
    if self.phase ~= PHASE.play then
        return
    end
    local wy = wyOpt or 0
    local srcZone3 = floorForY(wy) == 2 and wz >= 27.0
    local srcFl = floorForY(wy)
    for _, m in self.monsters do
        local mFl = floorForY(m.pos.y)
        local mZone3 = mFl == 2 and m.pos.z >= 27.0
        if mFl ~= srcFl and not self.doorOpen then continue end
        if mZone3 ~= srcZone3 and not self.puz.escapeOpen then continue end
        local offX = if m.id == 2 then 0.85 else 0
        local offZ = if m.id == 2 then -0.85 else 0
        local tx, tz = collide(self, wx + offX, wz + offZ, MON_R, wy)
        local dy = math.abs(wy - m.pos.y) * 1.2
        local d = dist2(m.pos.x, m.pos.z, wx, wz) + dy
        if d < radius then
            if m.state == MSTATE.patrol or m.state == MSTATE.search then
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
        local mFl = floorForY(m.pos.y)
        local gFl = floorForY(gy)
        if mFl ~= gFl and not self.doorOpen then continue end
        if (m.pos.z >= 27.0) ~= (gz >= 27.0) and not self.puz.escapeOpen then continue end
        local dy = math.abs(gy - m.pos.y) * 1.4
        local d = dist2(m.pos.x, m.pos.z, gx, gz) + dy
        -- Only attract a monster that is fairly nearby (<= 19m); investigate & linger ~5 seconds
        if d <= 19.0 then
            if m.state ~= MSTATE.hunt or dist2(self.pos.x, self.pos.z, m.pos.x, m.pos.z) > 6.5 then
                local off = if m.id == 2 then 0.9 else 0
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
        if spd > 0.04 or lg.pos.y > groundY(lg.pos.x, lg.pos.z, lg.pos.y) + 0.055 then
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
            local ceilY = groundY(nx, nz, lg.pos.y) + WALLH - 0.08
            if ny > ceilY then
                ny = ceilY
                lg.vel.y = -math.abs(lg.vel.y) * 0.35
            end
            local flY = groundY(nx, nz, lg.pos.y) + 0.045
            if ny <= flY then
                ny = flY
                if not lg.bounced then
                    lg.bounced = true
                    local isWater = floorForY(flY) == 2 and nz >= 27.0 and not L3.isOnDrySpot(self, nx, nz)
                    sfxAt(self, if isWater then "splash" else "crunch", nx, nz, 12, 0.40, flY)
                    L3.attractGlowstick(self, nx, flY, nz)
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
    if cl == nil then
        return
    end
    local maxYaw = if cl.kind == "bench" then 1.75 else 0.95
    local dYaw = (self.yaw - cl.faceYaw) % (2 * math.pi)
    if dYaw > math.pi then
        dYaw -= 2 * math.pi
    end
    if math.abs(dYaw) > maxYaw then
        self.yaw = cl.faceYaw + clampN(dYaw, -maxYaw, maxYaw)
    end
    if cl.kind == "bench" then
        self.pitch = clampN(self.pitch, -0.35, 0.30)
    else
        self.pitch = clampN(self.pitch, -0.65, 0.65)
    end
end

local function updatePlayer(self: Game, dt: number)
    if self.phase ~= PHASE.play then
        return
    end
    if self.hidden then
        self.vel.x = 0
        self.vel.z = 0
        self.sprinting = false
        updateVoice(self.sprint, 0, dt)
        self.stamina = math.min(100, self.stamina + SPRINT_REGEN * dt)
        self.noiseLevel = math.max(0, self.noiseLevel - dt)
        -- Allow subtle peek with arrows while hidden
        local turn = 0
        if self.keys[KEY.left] or self.keys[KEY.q] then turn -= 1 end
        if self.keys[KEY.right] then turn += 1 end
        local look = 0
        if self.keys[KEY.up] then look += 1 end
        if self.keys[KEY.down] then look -= 1 end
        self.yaw += turn * TURN_RATE * 0.7 * dt
        self.pitch += look * PITCH_RATE * 0.7 * dt
        clampHiddenLook(self)
        return
    end

    local fwd, strafe = 0, 0
    if self.keys[KEY.w] then fwd += 1 end
    if self.keys[KEY.s] then fwd -= 1 end
    if self.keys[KEY.d] then strafe += 1 end
    if self.keys[KEY.a] then strafe -= 1 end
    local mag = math.sqrt(fwd * fwd + strafe * strafe)
    if mag > 0 then
        fwd, strafe = fwd / mag, strafe / mag
    end

    self.sprinting = (self.keys[KEY.shiftL] or self.keys[KEY.shiftR]) == true
        and self.stamina > 0 and mag > 0

    local speed = if self.sprinting then SPRINT else WALK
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
    self.pos.y = groundY(self.pos.x, self.pos.z, self.pos.y)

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

    -- Water-only audio: slow water steps play single_step_water; fast/sprint wading plays waterWade loop; dry floors stay silent
    local inL3Water = floorForY(self.pos.y) == 2 and self.pos.z >= 28.0 and not L3.isOnDrySpot(self, self.pos.x, self.pos.z)
    if moving and inL3Water then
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
            loudSound(self, self.pos.x, self.pos.z, 5.75, self.pos.y)
        end
    else
        L3.wadeVolTarget = 0
        L3.dryStepT = 0.38
        self.walkSplashT = 0.25
    end
    L3.updateGlowsticks(self, dt)

    -- floor hazards: one loud bang each time you step in (draws the Wraith from anywhere!)
    for _, hz in self.hazards do
        if math.abs(hz.pos.y - self.pos.y) < 1.2 then
            local d = dist2(self.pos.x, self.pos.z, hz.pos.x, hz.pos.z)
            if hz.armed and d < 0.6 then
                hz.armed = false
                sfxAt(self, if hz.kind == 0 then "splash" else "crunch", hz.pos.x, hz.pos.z, 16, 0.9, hz.pos.y)
                local wasPatrol = self.mstate ~= MSTATE.hunt
                loudSound(self, hz.pos.x, hz.pos.z, 100, hz.pos.y)
                if wasPatrol then
                    sfxAt(self, "huntCue", self.mpos.x, self.mpos.z, 60, 0.55, self.mpos.y)
                end
            elseif not hz.armed and d > 2.0 then
                hz.armed = true
            end
        end
    end

    -- stepping outside through the unlocked Level 3 Final Keycard Exit Door wins the run
    if self.puz.l3ExitOpen and floorForY(self.pos.y) == 2 and self.pos.z > 105.2 then
        self.phase = PHASE.won
        self.winTime = self.time
        self.wonT = 0
        self.flashOn = false
        self.glowHolding = false
        sfxAt(self, "exitBuzzer", self.pos.x, self.pos.z, 30, 0.6, self.pos.y)
        stopAll(self)
    end
end



-- ---------------------------------------------------------------------------
-- the thing: a blind 4-state machine (patrol / investigate / hunt / search)
-- It cannot see in the dark; it reacts to sustained sprinting noise and to
-- flashlight light held too long inside its detection radius (with wall LOS).
-- ---------------------------------------------------------------------------

local MON_SPEED: { [number]: number } = { [0] = 1.45, [1] = 3.25, [2] = 4.24, [3] = 1.75 }
local BEAM_HALF = math.rad(34)
local CATCH_DIST = 0.85
local HEAR_OPEN = 16.0            -- hearing radius with clear line of sight (m)
local HEAR_WALL = 10.5            -- hearing radius through walls (m)
local LIGHT_DETECT_R = 12.0       -- monster detection radius for seeing light (m)
local LIGHT_BEAM_MAX = 14.0       -- max flashlight beam reach that can alert (m)
local LIGHT_CLOSE_R = 6.0         -- ambient light spill around player when light is on
local LIGHT_INVESTIGATE_AT = 0.42 -- moderate exposure -> investigate the light
local LIGHT_HUNT_AT = 1.0         -- left on too long in radius -> hunt
local LIGHT_DECAY = 0.50          -- exposure decay/s when light is off or out of range

-- is the thing inside the player's direct 3D flashlight cone with clear line of sight?
local function inBeam(self: Game): boolean
    if not self.flashOn or self.hidden then
        return false
    end
    local dx = self.mpos.x - self.pos.x
    local dy = self.mpos.y - self.pos.y
    local dz = self.mpos.z - self.pos.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d > LIGHT_BEAM_MAX or d < 0.001 then
        return false
    end
    local fwd = camBasis(self.yaw, self.pitch)
    local dot = (dx * fwd.x + dy * fwd.y + dz * fwd.z) / d
    if dot <= math.cos(BEAM_HALF) then
        return false
    end
    return hasLineOfSight(self, self.pos.x, self.pos.z, self.mpos.x, self.mpos.z, self.pos.y, self.mpos.y)
end

-- how strongly the monster currently sees your flashlight (0 = none).
-- Checks direct 3D beam on the monster as well as lit beam points or close spill
-- inside LIGHT_DETECT_R with unobstructed 3D line of sight.
local function senseLight(self: Game, pd: number, losPlayer: boolean): (number, number, number)
    if not self.flashOn or self.hidden then
        return 0, 0, 0
    end
    local dy = self.mpos.y - self.pos.y
    local pd3 = math.sqrt(pd * pd + dy * dy)
    if inBeam(self) then
        local rate = 0.55 + 0.75 * (1 - clampN(pd3 / LIGHT_BEAM_MAX, 0, 1))
        return rate, self.pos.x, self.pos.z
    end
    local fwd = camBasis(self.yaw, self.pitch)
    local hitFrac = segmentBlocked(self, self.pos.x, self.pos.z,
        self.pos.x + fwd.x * LIGHT_BEAM_MAX, self.pos.z + fwd.z * LIGHT_BEAM_MAX, 0, self.pos.y)
    local hitD = (hitFrac or 1) * LIGHT_BEAM_MAX
    local bestD = LIGHT_DETECT_R + 1
    local bestLx, bestLz = 0, 0
    local cands: { { number } } = {}
    for _, stepD in { hitD * 0.5, math.max(0.1, hitD - 0.15) } do
        local cx, cz = self.pos.x + fwd.x * stepD, self.pos.z + fwd.z * stepD
        cands[#cands + 1] = { cx, cz, math.max(groundY(cx, cz, self.pos.y), self.pos.y + fwd.y * stepD) }
    end
    if pd3 < LIGHT_CLOSE_R then
        cands[#cands + 1] = { self.pos.x, self.pos.z, self.pos.y }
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
        return 0, 0, 0
    end
    local rate = 0.38 + 0.72 * (1 - bestD / LIGHT_DETECT_R)
    if losPlayer and pd3 < LIGHT_DETECT_R then
        return rate, self.pos.x, self.pos.z
    end
    return rate, bestLx, bestLz
end

-- a random waypoint across accessible floors, strongly preferring the player's current zone
local function pickWaypoint(self: Game, minDistOpt: number?, monIdOpt: number?): Vec3
    local minD = minDistOpt or 4.0
    local monId = monIdOpt or 1
    local pFloor = floorForY(self.pos.y)
    local pZone = if pFloor == 1 then 1 elseif self.pos.z >= 27.0 then 3 else 2
    local wp = self.waypoints
    if monId == 2 then
        if not self.puz.escapeOpen or #self.waypoints3 == 0 then
            wp = self.waypoints3
        elseif pZone == 3 then
            wp = if math.random() < 0.88 or #self.waypoints2 == 0 then self.waypoints3 else self.waypoints2
        elseif pZone == 2 then
            wp = if math.random() < 0.72 and #self.waypoints2 > 0 then self.waypoints2 else self.waypoints3
        elseif self.doorOpen and #self.waypoints > 0 then
            local r = math.random()
            wp = if r < 0.45 then self.waypoints elseif r < 0.80 and #self.waypoints2 > 0 then self.waypoints2 else self.waypoints3
        else
            wp = if #self.waypoints2 > 0 and math.random() < 0.5 then self.waypoints2 else self.waypoints3
        end
    else
        if not self.doorOpen then
            wp = self.waypoints
        elseif pZone == 3 and self.puz.escapeOpen and #self.waypoints3 > 0 then
            wp = if math.random() < 0.80 or #self.waypoints2 == 0 then self.waypoints3 else self.waypoints2
        elseif pZone == 2 and #self.waypoints2 > 0 then
            wp = if math.random() < 0.75 then self.waypoints2 else self.waypoints
        elseif #self.waypoints2 > 0 and math.random() < 0.30 then
            wp = self.waypoints2
        end
    end
    if #wp == 0 then
        return self.mpos
    end
    local otherM: Monster? = nil
    for _, om in self.monsters do
        if om.id ~= monId then
            otherM = om
            break
        end
    end
    local maxD = if wp == self.waypoints3 then 42 else 26
    local forTries = 0
    repeat
        local w = wp[math.random(1, #wp)]
        local d = dist2(self.mpos.x, self.mpos.z, w.x, w.z)
        local spreadOk = otherM == nil
            or (dist2(otherM.pos.x, otherM.pos.z, w.x, w.z) > 9.0 and dist2(otherM.target.x, otherM.target.z, w.x, w.z) > 7.5)
        if d > minD and d < maxD and spreadOk then
            return w
        end
        forTries += 1
    until forTries > 34
    return wp[math.random(1, #wp)]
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
                    loudSound(self, dr.pos.x, dr.pos.z, 18, dr.pos.y)
                end
            else
                dr.bashT = math.max(0, dr.bashT - dt * 0.5)
            end
        end
    end
    local moved = dist2(px, pz, nx, nz)
    local aheadClear = segmentBlocked(self, nx, nz,
        nx + math.cos(dir) * 0.9, nz + math.sin(dir) * 0.9, MON_R - 0.05, self.mpos.y) == nil
    if aheadClear or (speed > 0 and moved > speed * dt * 0.70) then
        self.mStuckT = 0
        self.mangle = lerp(self.mangle, 0, 1 - math.exp(-8 * dt))
    elseif speed > 0 and moved < speed * dt * 0.55 then
        -- Snagged on an edge or closed dynamic door: bounded lateral slide (±75° max so it never turns 135° backwards)
        self.mStuckT += dt
        if self.mStuckT > 0.75 then
            self.mStuckT = 0
            self.mangle = 0
        elseif self.mStuckT > 0.22 then
            local hR = segmentBlocked(self, px, pz, px + math.cos(dir + 0.70) * 1.1, pz + math.sin(dir + 0.70) * 1.1, MON_R - 0.05, self.mpos.y)
            local hL = segmentBlocked(self, px, pz, px + math.cos(dir - 0.70) * 1.1, pz + math.sin(dir - 0.70) * 1.1, MON_R - 0.05, self.mpos.y)
            local dirSign = if hR == nil then 1 elseif hL == nil then -1 elseif hR >= hL then 1 else -1
            self.mangle = clampN(self.mangle + dirSign * math.rad(35), -math.rad(75), math.rad(75))
        end
    end
    self.mpos.x = nx
    self.mpos.z = nz
    self.mpos.y = groundY(nx, nz, self.mpos.y)
end

local function triggerDeath(self: Game, idxOpt: number?)
    self.phase = PHASE.dead
    self.deadT = 0
    self.killerIdx = idxOpt or 1
    self.hidden = false
    self.flashOn = false
    self.glowHolding = false
    local dx = self.mpos.x - self.pos.x
    local dz = self.mpos.z - self.pos.z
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
    sfxAt(self, "jumpscare", self.mpos.x, self.mpos.z, 40, 1.0, self.mpos.y)
    stopAll(self)
end

-- one frame of one monster + multi-monster coordinator syncing nearest active monster to self.mpos
function L3.updateSingleMonster(self: Game, dt: number, m: Monster, idx: number)
    self.mstateT += dt

    local pd = dist2(self.mpos.x, self.mpos.z, self.pos.x, self.pos.z)
    local sameHeight = math.abs(self.mpos.y - self.pos.y) < 1.35
    local visible = not self.hidden
    if visible and sameHeight and pd < CATCH_DIST then
        L3.saveActiveMonster(self, m)
        triggerDeath(self, idx)
        return
    end

    local losPlayer = hasLineOfSight(self, self.mpos.x, self.mpos.z, self.pos.x, self.pos.z, self.mpos.y, self.pos.y)

    -- 1) sound: walking/running too fast for too long within hearing range
    local hearR = if losPlayer then HEAR_OPEN else HEAR_WALL
    local hearingFast = (sameHeight or losPlayer) and self.noiseLevel >= 1 and pd < hearR
    if hearingFast then
        m.listenMax = 3.2
        if self.mstate == MSTATE.patrol or self.mstate == MSTATE.search then
            setMonsterState(self, MSTATE.investigate, v3(self.pos.x, self.pos.y, self.pos.z))
        elseif self.mstate == MSTATE.investigate then
            if dist2(self.mtarget.x, self.mtarget.z, self.pos.x, self.pos.z) > 1.5 then
                self.mangle = 0
            end
            self.mtarget = v3(self.pos.x, self.pos.y, self.pos.z)
            self.mlistenT = 0
            if pd < 7.0 then
                setMonsterState(self, MSTATE.hunt, v3(self.pos.x, self.pos.y, self.pos.z))
                sfxAt(self, "huntCue", self.mpos.x, self.mpos.z, 30, 1.0, self.mpos.y)
            end
        else
            if dist2(self.mtarget.x, self.mtarget.z, self.pos.x, self.pos.z) > 1.5 then
                self.mangle = 0
            end
            self.mtarget = v3(self.pos.x, self.pos.y, self.pos.z)
        end
    end

    -- 2) light: builds exposure while your light is inside its detection radius + 3D LOS
    local lightRate, ltx, ltz = senseLight(self, pd, losPlayer)
    if lightRate > 0 then
        m.listenMax = 3.2
        self.lightExposure = math.min(1, self.lightExposure + lightRate * dt)
        self.lightPos = v3(ltx, self.pos.y, ltz)
        if self.lightExposure >= LIGHT_HUNT_AT then
            if self.mstate ~= MSTATE.hunt then
                setMonsterState(self, MSTATE.hunt, v3(ltx, self.pos.y, ltz))
                sfxAt(self, "huntCue", self.mpos.x, self.mpos.z, 30, 1.0, self.mpos.y)
            else
                if dist2(self.mtarget.x, self.mtarget.z, ltx, ltz) > 1.5 then
                    self.mangle = 0
                end
                self.mtarget = v3(ltx, self.pos.y, ltz)
            end
        elseif self.lightExposure >= LIGHT_INVESTIGATE_AT then
            if self.mstate == MSTATE.patrol or self.mstate == MSTATE.search then
                setMonsterState(self, MSTATE.investigate, v3(ltx, self.pos.y, ltz))
            elseif self.mstate == MSTATE.investigate then
                if dist2(self.mtarget.x, self.mtarget.z, ltx, ltz) > 1.5 then
                    self.mangle = 0
                end
                self.mtarget = v3(ltx, self.pos.y, ltz)
                self.mlistenT = 0
            end
        end
    else
        self.lightExposure = math.max(0, self.lightExposure - LIGHT_DECAY * dt)
    end

    local dir, speed = 0, 0
    if self.mstate == MSTATE.patrol then
        local td = dist2(self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z)
        local tSame = math.abs(self.mpos.y - self.mtarget.y) < 1.2
        if (td < 0.8 and tSame) or self.mstateT > 16 then
            if self.mstateT > 2.5 then
                self.mtarget = pickWaypoint(self, 4.0, m.id)
                self.mstateT = 0
            end
        else
            local sx, sz = nextMazeStep(self, self.mpos.x, self.mpos.y, self.mpos.z, self.mtarget.x, self.mtarget.y, self.mtarget.z)
            dir, speed = math.atan2(sz - self.mpos.z, sx - self.mpos.x), MON_SPEED[MSTATE.patrol]
        end
    elseif self.mstate == MSTATE.investigate then
        local td = dist2(self.mpos.x, self.mpos.z, self.mtarget.x, self.mtarget.z)
        local tSame = math.abs(self.mpos.y - self.mtarget.y) < 1.2
        local lMax = m.listenMax or 3.2
        if (td < 1.25 and tSame) or self.mstateT > (8.0 + lMax) then
            self.mlistenT += dt
            if hearingFast and pd < 7.0 then
                setMonsterState(self, MSTATE.hunt, v3(self.pos.x, self.pos.y, self.pos.z))
                sfxAt(self, "huntCue", self.mpos.x, self.mpos.z, 30, 1.0, self.mpos.y)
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
        if ((td < 1.15 and tSame) or self.mstateT > 12.0) and lightRate == 0 and not hearingFast then
            setMonsterState(self, MSTATE.search)
        else
            local sx, sz = nextMazeStep(self, self.mpos.x, self.mpos.y, self.mpos.z, self.mtarget.x, self.mtarget.y, self.mtarget.z)
            dir, speed = math.atan2(sz - self.mpos.z, sx - self.mpos.x), MON_SPEED[MSTATE.hunt]
        end
    else
        self.mSwirlT += dt
        if self.mSwirlT > 4.2 then
            setMonsterState(self, MSTATE.patrol)
            self.mtarget = pickWaypoint(self, 9.0, m.id)
        else
            local base = math.atan2(self.mtarget.z - self.mpos.z, self.mtarget.x - self.mpos.x)
            local ang = base + self.mSwirlT * 1.1
            local wx = self.mpos.x + math.cos(ang) * 2.0
            local wz = self.mpos.z + math.sin(ang) * 2.0
            local sx, sz = steerAroundProps(self, self.mpos.x, self.mpos.z, wx, wz, self.mpos.y)
            dir, speed = math.atan2(sz - self.mpos.z, sx - self.mpos.x), MON_SPEED[MSTATE.search]
        end
    end

    if m.id == 2 and speed > 0 and self.mstate ~= MSTATE.hunt then
        speed *= (if self.mstate == MSTATE.investigate then 0.94 else 0.89)
    end
    local moveDir = dir + self.mangle
    if speed > 0 then
        local faceYaw = math.atan2(math.cos(moveDir), math.sin(moveDir))
        self.mheadYaw = angleLerp(self.mheadYaw, faceYaw, 1 - math.exp(-8 * dt))
    end
    moveMonster(self, moveDir, speed, dt, m.id)

    if speed > 0 then
        if dist2(self.mpos.x, self.mpos.z, self.mProgPos.x, self.mProgPos.z) > 0.45
            or math.abs(self.mpos.y - self.mProgPos.y) > 0.45 then
            self.mProgPos = v3(self.mpos.x, self.mpos.y, self.mpos.z)
            self.mNoProgT = 0
        else
            self.mNoProgT += dt
            if self.mNoProgT > 1.35 then
                self.mangle = 0
                self.mStuckT = 0
                self.mNoProgT = 0
                self.mProgPos = v3(self.mpos.x, self.mpos.y, self.mpos.z)
                if self.mstate == MSTATE.patrol then
                    self.mtarget = pickWaypoint(self, 6.0, m.id)
                    self.mstateT = 0
                elseif self.mstate == MSTATE.search or self.mstate == MSTATE.investigate
                    or (self.mstate == MSTATE.hunt and lightRate == 0 and not hearingFast) then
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
    if speed > 0 then
        self.mStepPhase += speed * dt
        if self.mStepPhase > stride then
            self.mStepPhase = 0
            local mInWater = floorForY(self.mpos.y) == 2 and self.mpos.z >= 28.0 and not L3.isOnDrySpot(self, self.mpos.x, self.mpos.z)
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
    updateWraithAnim(self, dt)
end

local function updateMonster(self: Game, dt: number)
    if self.phase ~= PHASE.play then
        return
    end
    local bestIdx, bestD = 1, math.huge
    for idx, m in self.monsters do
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


-- ---------------------------------------------------------------------------
-- E / G: 1-hand item pickup/swap/drop, breakers, doors, Floor 2 puzzles, hiding
-- ---------------------------------------------------------------------------

local DOOR_X, DOOR_Z = 43.5, 22.5

local function escapeLocksCleared(self: Game): number
    local n = 0
    if self.puz.fuseInserted then n += 1 end
    if self.puz.escapeChainCut then n += 1 end
    if self.puz.escapePlanksRemoved then n += 1 end
    if self.puz.deadboltUnlocked then n += 1 end
    return n
end

local function itemSelectable(self: Game, it: Item): boolean
    if self.heldItem == it.id then
        return false
    end
    if it.id == 5 and not self.puz.closetOpen then
        return false
    end
    if it.id == 6 and not self.puz.safeOpen then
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

local function dropHeldItem(self: Game, quiet: boolean?)
    local hid = self.heldItem
    if hid == 0 then
        return
    end
    local it = self.items[hid]
    if it ~= nil then
        local dx = self.pos.x + math.sin(self.yaw) * 0.48
        local dz = self.pos.z + math.cos(self.yaw) * 0.48
        dx, dz = collide(self, dx, dz, 0.16, self.pos.y)
        local dy = groundY(dx, dz, self.pos.y) + math.max(0.06, it.sy * 0.5)
        it.pos = v3(dx, dy, dz)
        local bx = self.boxes[it.boxIdx]
        if bx ~= nil then
            bx.x, bx.y, bx.z = dx, dy, dz
            bx.sx, bx.sy, bx.sz = it.sx, it.sy, it.sz
            bx.floor = floorForY(dy)
        end
        if not quiet then
            sfxAt(self, "breakerClunk", dx, dz, 10, 0.22, dy)
            loudSound(self, dx, dz, 10, dy)
        end
    end
    self.heldItem = 0
end

local function pickUpItem(self: Game, it: Item)
    if self.heldItem ~= 0 then
        dropHeldItem(self, true)
    end
    self.heldItem = it.id
    local bx = self.boxes[it.boxIdx]
    if bx ~= nil then
        bx.x, bx.y, bx.z = 0, -10, 0
        bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01
    end
    sfxAt(self, "flashClick", self.pos.x, self.pos.z, 6, 0.45, self.pos.y)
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
    br.on = true
    self.breakersOn += 1
    sfxAt(self, "breakerClunk", br.pos.x, br.pos.z, 18, 1.0, br.pos.y)
    local notHunting = self.mstate ~= MSTATE.hunt
    loudSound(self, br.pos.x, br.pos.z, 100, br.pos.y)
    if notHunting then
        sfxAt(self, "huntCue", self.mpos.x, self.mpos.z, 60, if self.breakersOn >= 4 then 0.65 else 0.45, self.mpos.y)
    end
    for _, b in self.boxes do
        if b.mat == MAT.led + br.ledIdx then
            b.flag = 1
        end
    end
    if self.breakersOn >= 4 then
        self.signOn = true
        self.doorUnlocked = true
        sfxAt(self, "exitBuzzer", DOOR_X, DOOR_Z, 60, 0.4, 0) -- a distant buzzer
    end
end

local function doHide(self: Game, slot: number)
    local cl = self.closets[slot]
    if cl == nil then
        return
    end
    local cy = cl.pos.y
    self.hidden = true
    self.hiddenSlot = slot
    self.flashOn = false
    self.glowHolding = false
    self.seenEntering = false
    self.lightExposure = 0
    self.noiseLevel = 0
    if cl.kind == "bench" then
        -- Slide under from current side and face back out across the floor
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
    -- Break chase immediately and split up nearby/chasing monsters so they never camp/stack together
    local ex = cl.exitPos
    local keepIdx, keepD = 0, math.huge
    for idx, m in self.monsters do
        m.lightExposure = 0
        if m.state == MSTATE.hunt or m.state == MSTATE.investigate then
            local d = dist2(m.pos.x, m.pos.z, ex.x, ex.z)
            if d < keepD then
                keepD = d
                keepIdx = idx
            end
        end
    end
    local svPos = self.mpos
    for idx, m in self.monsters do
        if m.state == MSTATE.hunt or m.state == MSTATE.investigate or dist2(m.pos.x, m.pos.z, ex.x, ex.z) < 6.5 then
            if idx == keepIdx then
                if m.state == MSTATE.hunt then
                    m.state = MSTATE.investigate
                    m.target = v3(ex.x, cy, ex.z)
                    m.stateT = 0
                    m.listenT = 0
                    m.listenMax = 3.0
                end
            else
                self.mpos = m.pos
                local splitWp = pickWaypoint(self, 12.0, m.id)
                m.state = MSTATE.patrol
                m.target = splitWp
                m.stateT = 0
                m.listenT = 0
                m.listenMax = 3.2
                m.angle = 0
            end
        end
    end
    self.mpos = svPos
    if keepIdx > 0 and self.monsters[keepIdx] ~= nil then
        L3.syncActiveMonster(self, self.monsters[keepIdx])
    elseif self.mstate == MSTATE.hunt then
        setMonsterState(self, MSTATE.investigate, v3(ex.x, cy, ex.z))
    end
    self.pos = v3(cl.pos.x, cy, cl.pos.z)
    self.yaw = cl.faceYaw
    self.pitch = 0
    self.vel = v3(0, 0, 0)
end

local function doLeave(self: Game)
    local cl = self.closets[self.hiddenSlot]
    self.hidden = false
    self.hiddenSlot = -1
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
        local ex = cl.exitPos
        self.pos = v3(ex.x, cl.pos.y, ex.z)
        self.yaw = cl.faceYaw
    end
    self.vel = v3(0, 0, 0)
end

function L3.handleGlowstickAction(self: Game)
    if self.phase ~= PHASE.play then return end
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
        self.glowSticks = math.max(0, self.glowSticks - 1)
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
        if #self.liveGlows >= 4 then
            table.remove(self.liveGlows, 1)
        end
        self.liveGlows[#self.liveGlows + 1] = {
            pos = startPos, vel = v3(vx, vy, vz),
            rot = v3(math.random() * 6.28, self.yaw, 0),
            spin = v3(6.5 + math.random() * 5, 4.5 + math.random() * 5, 0),
            life = 20.0, maxLife = 20.0, bounced = false,
        }
        sfxAt(self, "crunch", startPos.x, startPos.z, 10, 0.35, startPos.y)
    end
end

-- Unified prompt & [E] execution so UI prompts and interactions never diverge
local function interactOrPrompt(self: Game, act: boolean): (string, string)
    if self.phase ~= PHASE.play then
        return "", ""
    end
    if self.hidden then
        if act then doLeave(self) end
        return "[E] LEAVE", "grey"
    end
    local px, py, pz = self.pos.x, self.pos.y, self.pos.z
    local pfl = floorForY(py)

    -- 1. Floor 1 Breakers
    if pfl == 1 then
        for _, br in self.breakers do
            if not br.on and dist2(px, pz, br.pos.x, br.pos.z) < 1.65 then
                if act then flipBreaker(self, br) end
                return "[E] FLIP BREAKER", "green"
            end
        end
    end

    -- 2. Floor 1 Breaker Door -> Connecting Stairwell
    if pfl == 1 and not self.doorOpen and dist2(px, pz, DOOR_X, DOOR_Z) < 2.1 then
        if self.doorUnlocked then
            if act then
                self.doorOpen = true
                sfxAt(self, "breakerClunk", DOOR_X, DOOR_Z, 14, 0.5, 0)
                shrinkTagged(self, "door", false)
            end
            return "[E] OPEN STAIRWELL DOOR", "green"
        end
        return "LOCKED (NEED 4/4 BREAKERS)", "red"
    end

    -- 3. Floor 2 Fuse Box (beside Escape Door at 34.8, 26.82)
    if pfl == 2 and not self.puz.fuseInserted and dist2(px, pz, 34.8, 26.82) < 1.75 then
        if not self.puz.fuseCoverOpen then
            if self.heldItem == 1 then
                if act then
                    self.puz.fuseCoverOpen = true
                    shrinkTagged(self, "fuseCover", false)
                    sfxAt(self, "breakerClunk", 34.8, 26.8, 12, 0.4, FLOOR_H)
                end
                return "[E] UNSCREW FUSE COVER", "green"
            end
            return "FUSE BOX COVERED (NEEDS SCREWDRIVER)", "red"
        else
            if self.heldItem == 3 then
                if act then
                    self.puz.fuseInserted = true
                    self.heldItem = 0
                    for _, b in self.boxes do
                        if b.tag == "fuseCore" then
                            b.x, b.y, b.z = 34.8, FLOOR_H + 1.25, 26.72
                            b.sx, b.sy, b.sz = 0.14, 0.22, 0.10
                        elseif b.tag == "escapeSign" then
                            b.flag = 3
                        end
                    end
                    sfxAt(self, "exitBuzzer", 34.8, 26.8, 20, 0.45, FLOOR_H)
                end
                return "[E] INSERT POWER FUSE", "green"
            end
            return "EMPTY FUSE SOCKET (NEEDS POWER FUSE)", "red"
        end
    end

    -- 4. Floor 2 Chained Workshop Gate (34.5, 13.5)
    if pfl == 2 and not self.puz.workshopUnlocked and dist2(px, pz, 34.5, 13.5) < 2.1 then
        if self.heldItem == 2 then
            if act then
                self.puz.workshopUnlocked = true
                shrinkTagged(self, "wsChain", false)
                shrinkTagged(self, "wsDoor", false)
                sfxAt(self, "breakerClunk", 34.5, 13.5, 18, 0.65, FLOOR_H)
                loudSound(self, 34.5, 13.5, 22, FLOOR_H)
            end
            return "[E] CUT CHAIN (BOLT CUTTERS)", "green"
        end
        return "CHAINED DOOR (NEEDS BOLT CUTTERS)", "red"
    end

    -- 5. Floor 2 Guest Bedroom Boarded Closet (18.85, 18.0)
    if pfl == 2 and not self.puz.closetOpen and dist2(px, pz, 18.85, 18.0) < 1.9 then
        if self.heldItem == 4 then
            if act then
                self.puz.closetOpen = true
                shrinkTagged(self, "closetPlank", true)
                sfxAt(self, "crunch", 18.85, 18.0, 18, 0.55, FLOOR_H)
                loudSound(self, 18.85, 18.0, 20, FLOOR_H)
            end
            return "[E] PRY CLOSET BOARDS (CROWBAR)", "green"
        end
        return "BOARDED CLOSET (NEEDS CROWBAR)", "red"
    end

    -- 6. Floor 2 Study Iron Safe (20.0, 4.02)
    if pfl == 2 and not self.puz.safeOpen and dist2(px, pz, 20.0, 4.02) < 1.9 then
        if self.heldItem == 5 then
            if act then
                self.puz.safeOpen = true
                self.heldItem = 0
                shrinkTagged(self, "safeDoor", true)
                sfxAt(self, "breakerClunk", 20.0, 4.02, 16, 0.55, FLOOR_H)
            end
            return "[E] UNLOCK IRON SAFE (SAFE KEY)", "green"
        end
        return "IRON SAFE LOCKED (NEEDS SAFE KEY)", "red"
    end

    -- 7. Floor 2 True Escape Door & remaining locks (37.5, 27.0)
    if pfl == 2 and not self.puz.escapeOpen and dist2(px, pz, 37.5, 27.0) < 2.2 then
        if not self.puz.escapeChainCut and self.heldItem == 2 then
            if act then
                self.puz.escapeChainCut = true
                shrinkTagged(self, "escapeChain", false)
                sfxAt(self, "breakerClunk", 37.5, 27.0, 18, 0.6, FLOOR_H)
                loudSound(self, 37.5, 27.0, 20, FLOOR_H)
            end
            return "[E] CUT ESCAPE CHAIN", "green"
        elseif not self.puz.escapePlanksRemoved and self.heldItem == 4 then
            if act then
                self.puz.escapePlanksRemoved = true
                shrinkTagged(self, "escapePlank", false)
                sfxAt(self, "crunch", 37.5, 27.0, 18, 0.55, FLOOR_H)
                loudSound(self, 37.5, 27.0, 20, FLOOR_H)
            end
            return "[E] PRY ESCAPE PLANKS", "green"
        elseif not self.puz.deadboltUnlocked and self.heldItem == 6 then
            if act then
                self.puz.deadboltUnlocked = true
                self.heldItem = 0
                shrinkTagged(self, "escapeDeadbolt", false)
                sfxAt(self, "breakerClunk", 37.5, 27.0, 14, 0.55, FLOOR_H)
            end
            return "[E] UNLOCK MASTER DEADBOLT", "green"
        elseif escapeLocksCleared(self) == 4 then
            if act then
                self.puz.escapeOpen = true
                shrinkTagged(self, "escapeDoor", false)
                sfxAt(self, "exitBuzzer", 37.5, 27.0, 35, 0.7, FLOOR_H)
            end
            return "[E] OPEN ESCAPE DOOR", "green"
        else
            return string.format("ESCAPE SEALED (%d/4 LOCKS CLEARED)", escapeLocksCleared(self)), "red"
        end
    end

    -- 7b. Level 3 Tool Locks (Utility Closet #7, Chained Cage #2, Screwed Vent #1, Pressure Hatch #8) & Final Exit
    if pfl == 2 and pz >= 27.0 then
        if not self.puz.l3UtilityOpen and dist2(px, pz, 16.5, 34.5) < 2.1 then
            if self.heldItem == 7 then
                if act then
                    self.puz.l3UtilityOpen = true
                    self.heldItem = 0
                    shrinkTagged(self, "l3UtilityDoor", false)
                    sfxAt(self, "breakerClunk", 16.5, 34.5, 16, 0.55, FLOOR_H)
                end
                return "[E] UNLOCK UTILITY CLOSET (UTILITY KEY)", "green"
            end
            return "UTILITY CLOSET LOCKED (NEEDS UTILITY KEY)", "red"
        end
        if not self.puz.l3CageOpen and dist2(px, pz, 49.5, 49.5) < 2.1 then
            if self.heldItem == 2 then
                if act then
                    self.puz.l3CageOpen = true
                    shrinkTagged(self, "l3CageDoor", false)
                    sfxAt(self, "breakerClunk", 49.5, 49.5, 18, 0.65, FLOOR_H)
                    loudSound(self, 49.5, 49.5, 22, FLOOR_H)
                end
                return "[E] CUT CAGE CHAIN (BOLT CUTTERS)", "green"
            end
            return "CHAINED CAGE (NEEDS BOLT CUTTERS)", "red"
        end
        if not self.puz.l3VentOpen and dist2(px, pz, 10.5, 70.5) < 2.1 then
            if self.heldItem == 1 then
                if act then
                    self.puz.l3VentOpen = true
                    shrinkTagged(self, "l3VentDoor", false)
                    sfxAt(self, "breakerClunk", 10.5, 70.5, 16, 0.55, FLOOR_H)
                    loudSound(self, 10.5, 70.5, 18, FLOOR_H)
                end
                return "[E] UNSCREW SERVICE VENT (SCREWDRIVER)", "green"
            end
            return "SCREWED PANEL (NEEDS SCREWDRIVER)", "red"
        end
        if not self.puz.l3HatchOpen and dist2(px, pz, 16.5, 94.5) < 2.1 then
            if self.heldItem == 8 then
                if act then
                    self.puz.l3HatchOpen = true
                    self.heldItem = 0
                    shrinkTagged(self, "l3HatchDoor", false)
                    sfxAt(self, "breakerClunk", 16.5, 94.5, 18, 0.65, FLOOR_H)
                    loudSound(self, 16.5, 94.5, 22, FLOOR_H)
                end
                return "[E] UNBOLT PRESSURE HATCH (PIPE WRENCH)", "green"
            end
            return "BOLTED HATCH (NEEDS PIPE WRENCH)", "red"
        end
        if not self.puz.l3ExitOpen and dist2(px, pz, 37.5, 105.0) < 2.3 then
            if self.keycardsHeld >= 8 then
                if act then
                    self.puz.l3ExitOpen = true
                    shrinkTagged(self, "l3ExitDoor", false)
                    sfxAt(self, "exitBuzzer", 37.5, 105.0, 35, 0.7, FLOOR_H)
                end
                return "[E] UNLOCK EXIT (8/8 KEYCARDS)", "green"
            end
            return string.format("SECURITY EXIT LOCKED (%d/8 KEYCARDS)", self.keycardsHeld), "red"
        end
        -- Level 3 Keycards & Glowsticks
        local function gateUnlocked(tag: string): boolean
            if tag == "" then return true
            elseif tag == "l3UtilityDoor" then return self.puz.l3UtilityOpen
            elseif tag == "l3CageDoor" then return self.puz.l3CageOpen
            elseif tag == "l3VentDoor" then return self.puz.l3VentOpen
            elseif tag == "l3HatchDoor" then return self.puz.l3HatchOpen
            end
            return false
        end
        for _, kc in self.keycards do
            if not kc.taken and gateUnlocked(kc.gateTag) and dist2(px, pz, kc.pos.x, kc.pos.z) < 2.0 then
                if act then
                    kc.taken = true
                    self.keycardsHeld += 1
                    sfxAt(self, "flashClick", kc.pos.x, kc.pos.z, 8, 0.7, FLOOR_H)
                    local ledTag = "l3ExitLed" .. tostring(self.keycardsHeld)
                    for _, bx in self.boxes do
                        if bx.tag == ledTag then
                            bx.flag = 1
                        elseif self.keycardsHeld >= 8 and bx.tag == "l3ExitSign" then
                            bx.flag = 3
                        end
                    end
                end
                return "[E] TAKE SECURITY KEYCARD", "green"
            end
        end
        for _, gp in self.glowPickups do
            if not gp.taken and gateUnlocked(gp.gateTag) and dist2(px, pz, gp.pos.x, gp.pos.z) < 2.0 then
                if act then
                    gp.taken = true
                    self.glowSticks += gp.count
                    sfxAt(self, "flashClick", gp.pos.x, gp.pos.z, 8, 0.65, FLOOR_H)
                end
                return if gp.count > 1 then "[E] TAKE GLOWSTICK PACK (x5)" else "[E] TAKE GLOWSTICK", "green"
            end
        end
    end

    -- 8. Puzzle Items on furniture/floor (closest within reach)
    local bestIt: Item? = nil
    local bestD = 2.0
    for _, it in self.items do
        if itemSelectable(self, it) and math.abs(it.pos.y - py) < 2.0 then
            local d = dist2(px, pz, it.pos.x, it.pos.z)
            if d < bestD then
                bestD = d
                bestIt = it
            end
        end
    end
    if bestIt ~= nil then
        if act then pickUpItem(self, bestIt) end
        if self.heldItem == 0 then
            return "[E] TAKE " .. bestIt.name, "green"
        else
            return "[E] SWAP FOR " .. bestIt.name, "green"
        end
    end

    -- 9. Closeable Floor 2 Interior Wooden Doors
    if pfl == 2 then
        for _, dr in self.intDoors do
            if dist2(px, pz, dr.pos.x, dr.pos.z) < 1.9 then
                if act then toggleIntDoor(self, dr, not dr.open, false) end
                return if dr.open then "[E] CLOSE DOOR" else "[E] OPEN DOOR", "grey"
            end
        end
    end

    -- 10. Stealth Lockers / Crawl-under Benches & Bed
    for i, cl in self.closets do
        if nearHideSpot(px, py, pz, cl) then
            if act then doHide(self, i) end
            return if cl.kind == "bench" then "[E] HIDE UNDER" else "[E] HIDE IN LOCKER", "grey"
        end
    end

    return "", ""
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
                snd.volume = self.patrolVol
            end
        else
            self.patrolVol = lerp(self.patrolVol, targetVol, 1 - math.exp(-8 * dt))
            snd.volume = self.patrolVol
        end
    else
        if wantPlay and targetVol > 0.008 then
            self.patrolOutT = 0
            self.patrolDelay -= dt
            if self.patrolDelay <= 0 and self.patrolSrc ~= nil then
                local nextSnd = Audio.play(self.patrolSrc)
                self.patrolVol = targetVol
                if nextSnd ~= nil then
                    nextSnd.volume = self.patrolVol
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

local function updateLoops(self: Game, dt: number)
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
                        snd.volume = 0.22 + math.random() * 0.10
                    end
                end
            end
        end
    else
        updateVoice(self.hum, if self.phase == PHASE.menu then 0.55 else 0.30, dt)
        updateVoice(self.tension, 0, dt)
        updateVoice(self.breath, 0, dt)
        updateVoice(self.playerBreath, 0, dt)
        updateVoice(self.heartbeat, 0, dt)
        L3.wadeVolTarget = 0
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
end
-- ---------------------------------------------------------------------------
-- the in-game frame: 3D scene + HUD + tension cues
-- ---------------------------------------------------------------------------

function L3.drawPlay(self: Game, renderer: Renderer)
    drawScene(self, renderer)
    local w, h = self.size.x, self.size.y
    local dy = math.abs(self.mpos.y - self.pos.y)
    local pd = dist2(self.mpos.x, self.mpos.z, self.pos.x, self.pos.z) + dy * 1.4

    -- 2D flashlight pool fallback when the GPU scene is unavailable
    if self.canvas == nil and self.flashOn and not self.hidden then
        local flick = 0.92 + 0.08 * math.sin(self.time * 29) + 0.05 * math.sin(self.time * 7.1)
        local R = h * 0.55 * flick
        self.darkPaint.gradientTransform = Mat2D.withTranslation(w * 0.5, h * 0.62) * Mat2D.withScale(R, R * 0.85)
        rect(self.poolRect, -8, -8, w + 16, h + 16)
        renderer:modulateOpacity(0.8 * flick)
        renderer:drawPath(self.poolRect, self.darkPaint)
        renderer:modulateOpacity(1)
    end

    -- hidden: locker slats vs under-bench top shadow overhang
    if self.hidden then
        local cl = self.closets[self.hiddenSlot]
        if cl ~= nil and cl.kind == "bench" then
            rect(self.dimRect, 0, 0, w, h * 0.16)
            renderer:modulateOpacity(0.75)
            renderer:drawPath(self.dimRect, self.overlay)
            renderer:modulateOpacity(0.28)
            rect(self.dimRect, 0, 0, w, h)
            renderer:drawPath(self.dimRect, self.overlay)
            renderer:modulateOpacity(1)
        else
            self.slatPath:reset()
            local n = math.floor(w / 64)
            for i = 0, n do
                addRect(self.slatPath, i * 64, -2, 20, h + 4)
            end
            renderer:modulateOpacity(0.93)
            renderer:drawPath(self.slatPath, self.slatPaint)
            renderer:modulateOpacity(1)
            rect(self.dimRect, 0, 0, w, h)
            renderer:modulateOpacity(0.5)
            renderer:drawPath(self.dimRect, self.overlay)
            renderer:modulateOpacity(1)
        end
    end

    -- crosshair
    rect(self.crossRect, w / 2 - 1, h / 2 - 1, 2, 2)
    renderer:modulateOpacity(0.7)
    renderer:drawPath(self.crossRect, self.dotPaint)
    renderer:modulateOpacity(1)

    -- objective tracker, top-left (breakers downstairs -> escape locks -> Level 3 8 keycards)
    if self.puz.escapeOpen then
        local kcStr = if self.puz.l3ExitOpen then "SOUTH EXIT UNLOCKED"
            elseif self.keycardsHeld >= 8 then "KEYCARDS 8/8  ->  UNLOCK SOUTH EXIT"
            else string.format("KEYCARDS %d/8", self.keycardsHeld)
        if kcStr ~= self.tKeycardKey then
            local kCol = if self.keycardsHeld >= 8 then Color.rgb(120, 220, 120) else Color.rgb(170, 168, 158)
            self.tKeycardText = makeText(self, kcStr, 26, kCol)
            self.tKeycardKey = kcStr
        end
        drawTextLeft(self.tKeycardText, renderer, 26, 20)
    elseif self.doorOpen then
        local locks = escapeLocksCleared(self)
        drawTextLeft(self.tEscapeLocks[locks + 1], renderer, 26, 20)
    else
        drawTextLeft(self.tBreakers[self.breakersOn + 1], renderer, 26, 20)
    end

    -- dynamic interaction prompt, lower centre
    local pStr, pTone = interactOrPrompt(self, false)
    if pStr ~= "" then
        local cacheKey = pStr .. "|" .. pTone
        if cacheKey ~= self.tDynPromptKey then
            local col = if pTone == "green" then Color.rgb(120, 220, 120)
                elseif pTone == "red" then Color.rgb(200, 60, 45)
                else Color.rgb(190, 188, 178)
            self.tDynPrompt = makeText(self, pStr, 26, col)
            self.tDynPromptKey = cacheKey
        end
        drawTextCentered(self.tDynPrompt, renderer, w / 2, h - 60)
    end

    -- 1-hand held item + glowsticks readout, bottom-right
    local heldName = if self.heldItem > 0 and self.items[self.heldItem] ~= nil then self.items[self.heldItem].name else "EMPTY"
    local handStr = "HAND: " .. heldName
    if handStr ~= self.tHandKey then
        local hCol = if self.heldItem > 0 then Color.rgb(235, 210, 130) else Color.rgb(120, 118, 110)
        self.tHandText = makeText(self, handStr, 24, hCol)
        self.tHandKey = handStr
    end
    local showGlowHud = self.glowSticks > 0 or self.glowHolding
    local handBaseY = if self.heldItem > 0 then h - 62 else h - 42
    if showGlowHud then
        local glowStr = if self.glowHolding
            then string.format("GLOWSTICK READY (%d LEFT) [RMB / R THROW]", self.glowSticks)
            else string.format("GLOWSTICKS: %d  [RMB / R]", self.glowSticks)
        if glowStr ~= self.tGlowKey then
            local gCol = if self.glowHolding then Color.rgb(110, 245, 145) else Color.rgb(145, 205, 160)
            self.tGlowText = makeText(self, glowStr, 22, gCol)
            self.tGlowKey = glowStr
        end
        drawTextRight(self.tGlowText, renderer, w - 26, handBaseY - 28)
    end
    drawTextRight(self.tHandText, renderer, w - 26, handBaseY)
    if self.heldItem > 0 then
        drawTextRight(self.tDropHint, renderer, w - 26, h - 36)
    end

    -- stamina bar: only appears when it matters
    if self.sprinting or self.stamina < 99 then
        rect(self.barBgRect, 26, h - 44, 220, 10)
        renderer:drawPath(self.barBgRect, self.barBg)
        rect(self.barFgRect, 28, h - 42, 216 * (self.stamina / 100), 6)
        renderer:drawPath(self.barFgRect, self.barFg)
    end

    -- heartbeat vignette + directional edge pulse when it is close
    if pd < 10 and not self.hidden then
        local fear = 1 - pd / 10
        local pulse = (0.5 + 0.5 * math.sin(self.time * (2 + 7 * fear))) * fear
        local R = math.max(w, h) * 0.75
        self.vign.gradientTransform = Mat2D.withTranslation(w / 2, h / 2) * Mat2D.withScale(R, R)
        rect(self.vignRect, -8, -8, w + 16, h + 16)
        renderer:modulateOpacity(clampN(pulse * 0.9, 0, 1))
        renderer:drawPath(self.vignRect, self.vign)
        -- which edge should the pulse come from? (behind the camera-relative)
        local ang = math.atan2(self.mpos.x - self.pos.x, self.mpos.z - self.pos.z) - self.yaw
        local ex = math.sin(ang) * w * 0.5
        local ey = math.cos(ang) * h * 0.5
        self.vign2.gradientTransform = Mat2D.withTranslation(w / 2 + ex, h / 2 + ey) * Mat2D.withScale(R, R)
        rect(self.vign2Rect, -8, -8, w + 16, h + 16)
        renderer:modulateOpacity(clampN(pulse * 0.6, 0, 1))
        renderer:drawPath(self.vign2Rect, self.vign2)
        renderer:modulateOpacity(1)
    end
end

-- the title: a slow orbiting camera over the dark maze
function L3.drawMenu(self: Game, renderer: Renderer)
    local t = self.time * 0.06
    local savePos = self.pos
    local saveYaw, savePitch, saveFlash, saveHidden = self.yaw, self.pitch, self.flashOn, self.hidden
    self.pos = v3(22.5 + math.cos(t) * 12, 2.2, 15 + math.sin(t) * 8)
    self.yaw = math.atan2(22.5 - self.pos.x, 15 - self.pos.z)
    self.pitch = -0.25
    self.flashOn = false
    self.hidden = false
    drawScene(self, renderer)
    self.pos, self.yaw, self.pitch, self.flashOn, self.hidden = savePos, saveYaw, savePitch, saveFlash, saveHidden

    local w, h = self.size.x, self.size.y
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.6)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:modulateOpacity(1)
    drawTextCentered(self.tMenu[1], renderer, w / 2, h * 0.30)
    drawTextCentered(self.tMenu[2], renderer, w / 2, h * 0.42)
    drawTextCentered(self.tMenu[3], renderer, w / 2, h * 0.52)
    drawTextCentered(self.tMenu[4], renderer, w / 2, h * 0.58)
    drawTextCentered(self.tMenu[5], renderer, w / 2, h * 0.64)
    renderer:modulateOpacity(0.55 + 0.45 * math.sin(self.time * 2.2))
    drawTextCentered(self.tMenu[6], renderer, w / 2, h * 0.78)
    renderer:modulateOpacity(1)
    if math.sin(self.time * 0.9) > 0.86 then
        drawTextCentered(self.tFlick, renderer, w / 2, h * 0.16)
    end
end

-- jumpscare (0-2.85 s): knocked to the floor as the monster crashes on top of you; then the death screen
function L3.drawDead(self: Game, renderer: Renderer)
    local w, h = self.size.x, self.size.y
    if self.deadT < 2.85 then
        drawScene(self, renderer)
        local flash = math.max(0, 1 - self.deadT * 2.4)
        if flash > 0 then
            rect(self.blackRect, 0, 0, w, h)
            renderer:modulateOpacity(flash * 0.78)
            renderer:drawPath(self.blackRect, self.vign2)
            renderer:modulateOpacity(1)
        end
        local fadeBlack = clampN((self.deadT - 2.35) / 0.50, 0, 1)
        if fadeBlack > 0 then
            rect(self.blackRect, 0, 0, w, h)
            renderer:modulateOpacity(fadeBlack)
            renderer:drawPath(self.blackRect, self.overlay)
            renderer:modulateOpacity(1)
        end
        -- 2D face fallback only if the 3D Wraith mesh isn't loaded
        if self.wraithBG == nil and self.deadT > 0.18 then
            local k = clampN((self.deadT - 0.18) / 0.3, 0, 1)
            local shake = (1 - self.deadT) * 10
            local cx = w / 2 + math.sin(self.time * 71) * shake
            local cy = h / 2 + math.cos(self.time * 59) * shake
            oval(self.oval, cx - 90 * k, cy - 130 * k, 180 * k, 270 * k)
            renderer:modulateOpacity(0.96)
            renderer:drawPath(self.oval, self.barFg) -- pale
            self.faceEyes:reset()
            addOval(self.faceEyes, cx - 55 * k, cy - 62 * k, 34 * k, 26 * k)
            addOval(self.faceEyes, cx + 21 * k, cy - 62 * k, 34 * k, 26 * k)
            renderer:drawPath(self.faceEyes, self.overlay)
            oval(self.faceMouth, cx - 24 * k, cy + 5 * k, 48 * k, 95 * k)
            renderer:drawPath(self.faceMouth, self.overlay)
            renderer:modulateOpacity(1)
        end
    else
        rect(self.blackRect, 0, 0, w, h)
        renderer:drawPath(self.blackRect, self.overlay)
        drawTextCentered(self.tDeath[1], renderer, w / 2, h * 0.42)
        renderer:modulateOpacity(0.55 + 0.45 * math.sin(self.time * 2.2))
        drawTextCentered(self.tDeath[2], renderer, w / 2, h * 0.58)
        renderer:modulateOpacity(1)
    end
end

function L3.drawWon(self: Game, renderer: Renderer)
    local w, h = self.size.x, self.size.y
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.88)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:modulateOpacity(1)
    drawTextCentered(self.tWin[1], renderer, w / 2, h * 0.38)
    drawTextCentered(self.tWin[2], renderer, w / 2, h * 0.52)
    renderer:modulateOpacity(0.55 + 0.45 * math.sin(self.time * 2.2))
    drawTextCentered(self.tWin[3], renderer, w / 2, h * 0.60)
    renderer:modulateOpacity(1)
end

function L3.drawPaused(self: Game, renderer: Renderer)
    L3.drawPlay(self, renderer)
    local w, h = self.size.x, self.size.y
    rect(self.blackRect, 0, 0, w, h)
    renderer:modulateOpacity(0.62)
    renderer:drawPath(self.blackRect, self.overlay)
    renderer:modulateOpacity(1)
    drawTextCentered(self.tPause[1], renderer, w / 2, h * 0.38)
    renderer:modulateOpacity(0.60 + 0.40 * math.sin(self.pauseT * 2.4))
    drawTextCentered(self.tPause[2], renderer, w / 2, h * 0.53)
    renderer:modulateOpacity(1)
    drawTextCentered(self.tPause[3], renderer, w / 2, h * 0.62)
end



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
    if s == MSTATE.investigate then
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
    self.vmCursor.value = if self.phase == PHASE.play then "hidden" else "arrow"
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
    self.keys = {}
    self.turnVel = 0
    self.pitchVel = 0
    self.lastPointerX = nil
    self.lastPointerY = nil
    stopAll(self)
end

function L3.resumeGame(self: Game)
    self.phase = PHASE.play
    self.keys = {}
    self.turnVel = 0
    self.pitchVel = 0
    self.lastPointerX = nil
    self.lastPointerY = nil
end

L3.LOOK_SENS = 0.0026

function L3.applyLookDelta(self: Game, dx: number, dy: number, maxDelta: number)
    self.yaw = self.yaw + clampN(dx, -maxDelta, maxDelta) * L3.LOOK_SENS
    self.pitch = clampN(self.pitch - clampN(dy, -maxDelta, maxDelta) * L3.LOOK_SENS, -1.35, 1.35)
    clampHiddenLook(self)
end

function L3.applyPointerLockLook(self: Game)
    local ldx, ldy = self.vmLookDX, self.vmLookDY
    if ldx ~= nil and ldy ~= nil then
        local dx, dy = ldx.value, ldy.value
        if dx ~= 0 or dy ~= 0 then
            ldx.value = 0
            ldy.value = 0
            if self.phase == PHASE.play then
                L3.applyLookDelta(self, dx, dy, 240)
            end
        end
    end
end

function L3.advance(self: Game, seconds: number): boolean
    if self.phase == PHASE.paused then
        self.pauseT += math.min(seconds, 0.05)
        L3.writeVm(self)
        return true
    end
    self.time += seconds
    local dt = math.min(seconds, 0.05)
    if self.phase == PHASE.play then
        L3.applyPointerLockLook(self)
        local rc = self.vmRightClick
        if rc ~= nil and rc.value ~= self.lastRightClick then
            self.lastRightClick = rc.value
            self.suppressLeftClick = true
            L3.handleGlowstickAction(self)
        end
        updatePlayer(self, dt)
        updateMonster(self, dt)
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
    end
    updateLoops(self, dt)
    L3.writeVm(self)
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

function L3.keyboardEvent(self: Game, event: KeyboardEvent): boolean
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
        if key == KEY.esc or key == KEY.space or key == KEY.enter then
            L3.resumeGame(self)
        elseif key == KEY.r then
            resetGame(self)
        end
        return true
    end
    if self.phase == PHASE.menu or self.phase == PHASE.dead or self.phase == PHASE.won then
        if key == KEY.space or key == KEY.enter then
            resetGame(self)
        end
        return true
    end
    if key == KEY.f then
        if self.hidden then
            doLeave(self)
            self.flashOn = true
        else
            self.flashOn = not self.flashOn
        end
        if self.flashOn then
            self.glowHolding = false
        end
        sfxAt(self, "flashClick", self.pos.x, self.pos.z, 5, 0.5)
    elseif key == KEY.r or key == KEY.t then
        L3.handleGlowstickAction(self)
    elseif key == KEY.e then
        interact(self)
    elseif key == KEY.g then
        if not self.hidden then
            dropHeldItem(self, false)
        end
    elseif key == KEY.esc then
        L3.pauseGame(self)
    end
    return true
end


function L3.pointerMove(self: Game, event: PointerEvent)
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
end

function L3.pointerDown(self: Game, event: PointerEvent)
    if self.phase ~= PHASE.play then
        return
    end
    event:hit()
    if self.suppressLeftClick then
        self.suppressLeftClick = false
        return
    end
    if self.hidden then
        doLeave(self)
        self.flashOn = true
    else
        self.flashOn = not self.flashOn
    end
    if self.flashOn then
        self.glowHolding = false
    end
    sfxAt(self, "flashClick", self.pos.x, self.pos.z, 5, 0.5)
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
    g.init = L3.init
    g.advance = L3.advance
    g.draw = L3.draw
    g.resize = L3.resize
    g.keyboardEvent = L3.keyboardEvent
    g.pointerMove = L3.pointerMove
    g.pointerExit = L3.pointerExit
    g.pointerDown = L3.pointerDown
    return g
end

