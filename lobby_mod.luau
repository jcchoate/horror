-- Confined Interactive 3D Staging Lobby while waiting for Host to start Co-op
local LobbyMod: any = {}
local OPS: any = {}
local COOP: any = {}
local RaidMod: any = {}

LobbyMod.lightsOn = true
LobbyMod.buzzCount = 0
LobbyMod.buzzFlashT = 0
LobbyMod.pcToneIdx = 0
LobbyMod.pcScreenT = 0
LobbyMod.toastText = ""
LobbyMod.toastT = 0
LobbyMod.lookLock = true
LobbyMod.dragDown = false
LobbyMod.dragMoved = false
LobbyMod.dragStartX = 0
LobbyMod.dragStartY = 0
LobbyMod.builtForRoom = false

local switchLeverIdx = 0
local ceilingGlowIdx = 0
local buzzLedIdx = 0
local doorLedIdx = 0
local pcScreenIdx = 0

local function v3(x: number, y: number, z: number): { x: number, y: number, z: number }
    return { x = x, y = y, z = z }
end

function LobbyMod.bind(ops: any, coop: any, raid: any)
    OPS = ops
    COOP = coop
    RaidMod = raid
end

function LobbyMod.isActive(self: any): boolean
    if self == nil or self.phase ~= OPS.PHASE.menu or self.menuSub ~= "main" then
        return false
    end
    return self.lobbySub == "host" or (self.lobbySub == "join" and self.netStatus == "connected")
end

local function showToast(msg: string)
    LobbyMod.toastText = msg
    LobbyMod.toastT = 2.6
end

local function hashLobbyGrid(self: any)
    self.grid = {}
    for i, b in self.boxes do
        if b.collide then
            for gx = math.floor((b.x - b.sx / 2) / 4), math.floor((b.x + b.sx / 2) / 4) do
                for gz = math.floor((b.z - b.sz / 2) / 4), math.floor((b.z + b.sz / 2) / 4) do
                    local key = gx * 1000 + gz
                    local list: { number }? = self.grid[key]
                    if list == nil then
                        local fresh: { number } = { i }
                        self.grid[key] = fresh
                    else
                        list[#list + 1] = i
                    end
                end
            end
        end
    end
end

local function syncLobbyProps(self: any)
    if switchLeverIdx > 0 then
        local lb = self.boxes[switchLeverIdx]
        if lb ~= nil then
            lb.y = if LobbyMod.lightsOn then 1.41 else 1.23
            lb.flag = if LobbyMod.lightsOn then 1 else 0
        end
    end
    if ceilingGlowIdx > 0 then
        local cb = self.boxes[ceilingGlowIdx]
        if cb ~= nil then
            cb.flag = if LobbyMod.lightsOn then 1 else 0
        end
    end
    if buzzLedIdx > 0 then
        local bl = self.boxes[buzzLedIdx]
        if bl ~= nil then
            bl.flag = if LobbyMod.buzzFlashT > 0 then 2 else 0
        end
    end
    if doorLedIdx > 0 then
        local dl = self.boxes[doorLedIdx]
        if dl ~= nil then
            local canGo = self.netRole == "host" and (self.netStatus == "connected" or self.devMode)
            dl.flag = if canGo then 1 elseif self.netRole == "host" then 2 else 0
        end
    end
    if pcScreenIdx > 0 then
        local pb = self.boxes[pcScreenIdx]
        if pb ~= nil then
            pb.flag = if LobbyMod.pcScreenT > 0 then 1.35 else (0.45 + LobbyMod.pcToneIdx * 0.25)
        end
    end
    self.signOn = LobbyMod.lightsOn
end

function LobbyMod.buildRoom(self: any)
    local MAT = OPS.MAT
    self.cfg = COOP.makeCfg(true, self.mapPreset)
    self.builtCoopMap = true
    self.builtMapPreset = -1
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
    self.notes = {}
    for _, m in self.monsters do
        if m.patrolSnd ~= nil then
            m.patrolSnd:stop(0.05)
            m.patrolSnd = nil
        end
        m.pos = v3(0, -60, 0)
        m.progPos = v3(0, -60, 0)
    end

    -- Confined 10m x 10m concrete holding bay (walkable interior x: 0.4..9.6, z: 0.4..9.6)
    OPS.addBox(self, 5.0, -0.05, 5.0, 10.4, 0.10, 10.4, MAT.floor, 0, false, "", 1)
    OPS.addBox(self, 5.0, 3.16, 5.0, 10.4, 0.12, 10.4, MAT.ceiling, 0, false, "", 1)
    ceilingGlowIdx = OPS.addBox(self, 5.0, 3.09, 5.0, 2.2, 0.04, 0.55, MAT.glow, 1, false, "", 1)

    -- Perimeter walls (confined bunker)
    OPS.addBox(self, 0.20, 1.55, 5.0, 0.40, 3.20, 10.4, MAT.wall, 0, true, "", 1)
    OPS.addBox(self, 9.80, 1.55, 5.0, 0.40, 3.20, 10.4, MAT.wall, 0, true, "", 1)
    OPS.addBox(self, 5.0, 1.55, 0.20, 10.4, 3.20, 0.40, MAT.wall, 0, true, "", 1)
    OPS.addBox(self, 5.0, 1.55, 9.80, 10.4, 3.20, 0.40, MAT.wall, 0, true, "", 1)

    -- Corner concrete columns
    for _, cp in { { 0.85, 0.85 }, { 9.15, 0.85 }, { 0.85, 9.15 }, { 9.15, 9.15 } } do
        OPS.addBox(self, cp[1], 1.55, cp[2], 0.90, 3.20, 0.90, MAT.pillar, 0, true, "", 1)
    end

    -- 1. North Exit Airlock Door (Launch Terminal)
    OPS.addBox(self, 5.0, 1.38, 9.52, 2.50, 2.76, 0.18, MAT.frame, 0, true, "", 1)
    OPS.addBox(self, 5.0, 1.28, 9.45, 2.15, 2.48, 0.14, MAT.door, 0, false, "", 1)
    doorLedIdx = OPS.addBox(self, 5.0, 2.66, 9.40, 0.85, 0.14, 0.06, MAT.led, 0, false, "", 1)

    -- 2. West Wall Overhead Light Switch
    OPS.addBox(self, 0.45, 1.32, 2.50, 0.10, 0.46, 0.34, MAT.closet, 0, false, "", 1)
    switchLeverIdx = OPS.addBox(self, 0.52, 1.41, 2.50, 0.08, 0.10, 0.16, MAT.led, 1, false, "", 1)

    -- 3. East Wall Interactive Buzzer
    OPS.addBox(self, 9.55, 1.26, 5.00, 0.10, 0.42, 0.36, MAT.closet, 0, false, "", 1)
    OPS.addBox(self, 9.48, 1.20, 5.00, 0.06, 0.16, 0.16, MAT.item, 2, false, "", 1)
    buzzLedIdx = OPS.addBox(self, 9.47, 1.40, 5.00, 0.05, 0.09, 0.09, MAT.led, 0, false, "", 1)

    -- 4. Practice Steel Hiding Locker (West-North wall, facing East +X)
    OPS.addLocker(self, 1.15, 5.60, 1, 0, 1)

    -- 5. Crawl-under Staging Bench (South center)
    OPS.addBench(self, 5.0, 2.10, true, 0, 1, false)

    -- 6. Desk + Diagnostic CRT Computer (NW corner)
    OPS.addDesk(self, 2.35, 8.20, true, 0, 1)
    pcScreenIdx = OPS.addBox(self, 2.35 + 0.1455 * 0.28, 0.84 + 1.7982 * 0.28, 8.20 - 0.695 * 0.28, 0.42, 0.26, 0.012, MAT.glow, 0.65, false, "", 1)

    -- 7. Glowstick Supply Crate (SE corner)
    OPS.addBox(self, 8.40, 0.38, 2.20, 1.05, 0.76, 0.85, MAT.door, 0, true, "low", 1)
    for _, gx in { -0.22, 0.0, 0.22 } do
        OPS.addBox(self, 8.40 + gx, 0.80, 2.20, 0.07, 0.07, 0.34, MAT.item, 0, false, "", 1)
    end

    RaidMod.ensureLockerClearance(self)
    hashLobbyGrid(self)
    LobbyMod.builtForRoom = true
    syncLobbyProps(self)
end

function LobbyMod.enter(self: any, resetPos: boolean?)
    LobbyMod.buildRoom(self)
    if resetPos ~= false or self.pos.x < 0.3 or self.pos.x > 9.7 or self.pos.z < 0.3 or self.pos.z > 9.7 or self.pos.y > 1.5 then
        local myId = COOP.myId(self)
        local cols = 6
        local idx = math.max(0, myId - 1)
        local gx = idx % cols
        local gz = math.floor(idx / cols)
        local sx = 2.6 + gx * 0.95
        local sz = 2.5 + gz * 0.85
        self.pos = v3(sx, 0, sz)
        self.yaw = 0
        self.pitch = 0
        self.vel = v3(0, 0, 0)
        self.hidden = false
        self.hiddenSlot = -1
        self.downed = false
        self.downT = 0
        self.stamina = 100
        self.glowSticks = 3
        self.glowHolding = false
        self.heldItem = 0
        LobbyMod.lookLock = true
        LobbyMod.dragDown = false
        LobbyMod.dragMoved = false
    end
end

function LobbyMod.ensureEntered(self: any)
    if not LobbyMod.isActive(self) then return end
    if self.builtMapPreset ~= -1 or not LobbyMod.builtForRoom then
        LobbyMod.enter(self, true)
    end
end

function LobbyMod.leaveLobby(self: any)
    LobbyMod.builtForRoom = false
    LobbyMod.lookLock = false
    LobbyMod.dragDown = false
    LobbyMod.dragMoved = false
    LobbyMod.toastText = ""
    LobbyMod.toastT = 0
    self.hidden = false
    self.hiddenSlot = -1
    self.glowHolding = false
    self.signOn = false
end

local PROPS: { { id: string, x: number, y: number, z: number, r: number, label: string } } = {
    { id = "switch", x = 0.50, y = 1.32, z = 2.50, r = 0.65, label = "LIGHT SWITCH" },
    { id = "buzzer", x = 9.50, y = 1.28, z = 5.00, r = 0.65, label = "TEST BUZZER" },
    { id = "crate",  x = 8.40, y = 0.60, z = 2.20, r = 0.90, label = "GLOWSTICK CRATE" },
    { id = "pc",     x = 2.35, y = 1.10, z = 8.20, r = 0.85, label = "TERMINAL" },
    { id = "door",   x = 5.00, y = 1.35, z = 9.45, r = 1.45, label = "SECTOR AIRLOCK" },
    { id = "locker", x = 1.15, y = 1.10, z = 5.60, r = 0.95, label = "LOCKER" },
}

local function triggerProp(self: any, propId: string): boolean
    if propId == "switch" then
        LobbyMod.lightsOn = not LobbyMod.lightsOn
        syncLobbyProps(self)
        OPS.sfxAt(self, "breakerClunk", 0.5, 2.5, 10, 0.65, 1.2)
        showToast(if LobbyMod.lightsOn then "LOBBY LIGHTS: ON" else "LOBBY LIGHTS: OFF (PRESS [F] FLASHLIGHT)")
        return true
    elseif propId == "buzzer" then
        LobbyMod.buzzCount += 1
        LobbyMod.buzzFlashT = 0.45
        syncLobbyProps(self)
        OPS.sfxAt(self, "exitBuzzer", 9.5, 5.0, 12, 0.52, 1.3)
        showToast(string.format("ALERT BUZZER TESTED (%dx)", LobbyMod.buzzCount))
        return true
    elseif propId == "crate" then
        self.glowSticks = 3
        self.glowHolding = true
        OPS.sfxAt(self, "flashClick", 8.4, 2.2, 8, 0.55, 0.9)
        showToast("GRABBED 3 GLOWSTICKS ([RMB / R] TO THROW)")
        return true
    elseif propId == "pc" then
        LobbyMod.pcToneIdx = (LobbyMod.pcToneIdx + 1) % 3
        LobbyMod.pcScreenT = 0.45
        syncLobbyProps(self)
        OPS.sfxAt(self, "flashClick", 2.35, 8.2, 8, 0.60, 1.1)
        local msgs = {
            "TERMINAL: CO-OP READY — SECTOR CLEARANCE STANDBY",
            "TERMINAL: ALL UNITS HOLD AT STAGING BAY",
            "TERMINAL: PROXIMITY AUDIO & FLASHLIGHTS ACTIVE",
        }
        showToast(msgs[LobbyMod.pcToneIdx + 1])
        return true
    elseif propId == "door" then
        if self.netRole == "host" and (self.netStatus == "connected" or self.devMode) then
            LobbyMod.leaveLobby(self)
            OPS.resetGame(self, false)
            if self.netStatus == "connected" then
                OPS.sendHostSnapshot(self)
            end
        elseif self.netRole == "host" then
            OPS.sfxAt(self, "breakerClunk", 5.0, 9.45, 10, 0.50, 1.2)
            showToast("WAITING FOR A PARTNER TO CONNECT (OR ENABLE DEV)")
        else
            OPS.sfxAt(self, "breakerClunk", 5.0, 9.45, 10, 0.45, 1.2)
            showToast("AIRLOCK SEALED — WAITING FOR HOST TO START")
        end
        return true
    elseif propId == "locker" then
        if self.hidden then
            OPS.doLeave(self)
        else
            COOP.hideOrPrompt(self, COOP.myId(self), self.pos.x, self.pos.y, self.pos.z, true)
        end
        return true
    end
    return false
end

local function rayHitDist(ex: number, ey: number, ez: number, dx: number, dy: number, dz: number, tx: number, ty: number, tz: number, rad: number, maxD: number): number?
    local ox, oy, oz = tx - ex, ty - ey, tz - ez
    local proj = ox * dx + oy * dy + oz * dz
    if proj < 0.15 or proj > maxD then return nil end
    local cx, cy, cz = ex + dx * proj - tx, ey + dy * proj - ty, ez + dz * proj - tz
    if cx * cx + cy * cy + cz * cz <= rad * rad then
        return proj
    end
    return nil
end

function LobbyMod.aimTarget(self: any, maxD: number?): (string, string, string)
    if not LobbyMod.isActive(self) then return "", "", "" end
    if self.hidden then
        return "locker", "[E / CLICK] LEAVE", "grey"
    end
    local limit: number = maxD or 3.6
    local fwd = OPS.camBasis(self.yaw, self.pitch)
    local ex: number, ey: number, ez: number = self.pos.x, self.pos.y + 1.6, self.pos.z
    local bestId: string = ""
    local bestDist: number = math.huge
    for _, pr in PROPS do
        local d = rayHitDist(ex, ey, ez, fwd.x, fwd.y, fwd.z, pr.x, pr.y, pr.z, pr.r, limit)
        if d ~= nil and d < bestDist then
            bestDist = d
            bestId = pr.id
        end
    end
    if bestId == "" then
        local closeD: number = math.huge
        for _, pr in PROPS do
            local d: number = OPS.dist2(ex, ez, pr.x, pr.z)
            if d < 2.05 and d < closeD then
                closeD = d
                bestId = pr.id
            end
        end
    end
    if bestId == "" then return "", "", "" end
    if bestId == "switch" then
        return bestId, "[E / CLICK] LIGHTS: " .. (if LobbyMod.lightsOn then "ON" else "OFF"), "green"
    elseif bestId == "buzzer" then
        return bestId, "[E / CLICK] RING BUZZER (" .. tostring(LobbyMod.buzzCount) .. "x)", "green"
    elseif bestId == "crate" then
        return bestId, "[E / CLICK] GRAB GLOWSTICKS", "green"
    elseif bestId == "pc" then
        return bestId, "[E / CLICK] PING TERMINAL", "green"
    elseif bestId == "locker" then
        return bestId, "[E / CLICK] TEST LOCKER", "green"
    elseif bestId == "door" then
        local ready = self.netRole == "host" and (self.netStatus == "connected" or self.devMode)
        if ready then
            return bestId, "[E / CLICK] START CO-OP RUN", "green"
        elseif self.netRole == "host" then
            return bestId, "AIRLOCK: WAITING FOR PARTNERS", "red"
        else
            return bestId, "AIRLOCK: HOST STARTS RUN", "grey"
        end
    end
    return "", "", ""
end

function LobbyMod.interact(self: any): boolean
    if not LobbyMod.isActive(self) then return false end
    if self.hidden then
        OPS.doLeave(self)
        return true
    end
    local id = LobbyMod.aimTarget(self, 3.8)
    if id ~= "" then
        return triggerProp(self, id)
    end
    return false
end

function LobbyMod.clickAt(self: any, sx: number, sy: number): boolean
    if not LobbyMod.isActive(self) then return false end
    if self.hidden then
        OPS.doLeave(self)
        return true
    end
    local w, h = self.size.x, self.size.y
    local focal = (h * 0.5) / math.tan(math.rad(72) * 0.5)
    local fwd, right, up = OPS.camBasis(self.yaw, self.pitch)
    local ux = (sx - w * 0.5) / math.max(1, focal)
    local uy = (h * 0.5 - sy) / math.max(1, focal)
    local rx = fwd.x + right.x * ux + up.x * uy
    local ry = fwd.y + right.y * ux + up.y * uy
    local rz = fwd.z + right.z * ux + up.z * uy
    local rLen = math.sqrt(rx * rx + ry * ry + rz * rz)
    if rLen > 1e-4 then rx, ry, rz = rx / rLen, ry / rLen, rz / rLen end

    local ex: number, ey: number, ez: number = self.pos.x, self.pos.y + 1.6, self.pos.z
    local bestId: string = ""
    local bestDist: number = math.huge
    for _, pr in PROPS do
        local d = rayHitDist(ex, ey, ez, rx, ry, rz, pr.x, pr.y, pr.z, pr.r * 1.15, 7.5)
        if d ~= nil and d < bestDist then
            bestDist = d
            bestId = pr.id
        end
    end
    if bestId ~= "" then
        return triggerProp(self, bestId)
    end
    -- Clicking the floor / wall checks nearby aim target
    local nearId: string = LobbyMod.aimTarget(self, 2.4)
    if nearId ~= "" then
        return triggerProp(self, nearId)
    end
    return false
end

function LobbyMod.pushTags(self: any, eye: any, pushTag: (number, number, number, string, boolean) -> ())
    if not LobbyMod.isActive(self) then return end
    for _, pr in PROPS do
        local d = OPS.dist2(eye.x, eye.z, pr.x, pr.z)
        if d < 5.5 then
            pushTag(pr.x, pr.y + 0.36, pr.z, pr.label, false)
        end
    end
end

function LobbyMod.step(self: any, dt: number)
    LobbyMod.ensureEntered(self)
    if LobbyMod.buzzFlashT > 0 then
        LobbyMod.buzzFlashT = math.max(0, LobbyMod.buzzFlashT - dt)
    end
    if LobbyMod.pcScreenT > 0 then
        LobbyMod.pcScreenT = math.max(0, LobbyMod.pcScreenT - dt)
    end
    if LobbyMod.toastT > 0 then
        LobbyMod.toastT = math.max(0, LobbyMod.toastT - dt)
    end
    syncLobbyProps(self)
end

return LobbyMod
