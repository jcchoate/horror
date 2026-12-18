-- Co-op map layouts, Floor 1/2/3 geometry builders, navgrid baking & network state codec

local CoopMod: any = {}
local RaidMod: any = require("raid_mod")
local VoiceMod: any = require("voice_mod")
local LobbyMod: any = require("lobby_mod")
local HospMod: any = require("hosp_mod")
local OPS: any = {}

local CELL = 3
local WALLH = 3.0
local FLOOR_H = 3.6
local MON_R = 0.45
local NAV_STEP = 0.5
local NAV_W, NAV_H = 144, 400
local NAV_CELLS = NAV_W * NAV_H

local GATE_TAG_ID: { [string]: number } = {
    door = 1, wsDoor = 2, escapeDoor = 3, l3UtilityDoor = 4,
    l3CageDoor = 5, l3VentDoor = 6, l3HatchDoor = 7, l3ExitDoor = 8,
    hospGate1 = 11, hospGate2 = 12, hospGate3 = 13, hospGate4 = 14,
    hospSecDoor = 15, hospVaultDoor = 16, hospFrontExit = 17,
}
CoopMod.Hosp = HospMod

CoopMod.MOD_BATTERY = RaidMod.MOD_BATTERY
CoopMod.MOD_PARANOID = RaidMod.MOD_PARANOID
CoopMod.MOD_NO_TABLES = RaidMod.MOD_NO_TABLES
CoopMod.MOD_PERMADEATH = RaidMod.MOD_PERMADEATH
CoopMod.MOD_STRICT_RAID = RaidMod.MOD_STRICT_RAID
CoopMod.MOD_LIST = RaidMod.MOD_LIST

CoopMod.hasMod = RaidMod.hasMod
CoopMod.toggleMod = RaidMod.toggleMod
CoopMod.modCount = RaidMod.modCount
CoopMod.noCheckpoints = RaidMod.noCheckpoints
CoopMod.scoreMult = RaidMod.scoreMult
CoopMod.fmtDur = RaidMod.fmtDur
CoopMod.resetRunStats = RaidMod.resetRunStats
CoopMod.statBump = RaidMod.statBump
CoopMod.stepRunStats = RaidMod.stepRunStats
CoopMod.initRunFields = RaidMod.initRunFields
CoopMod.stepBattery = RaidMod.stepBattery
CoopMod.batteryFlicker = RaidMod.batteryFlicker
CoopMod.toggleFlash = RaidMod.toggleFlash
CoopMod.buildRunSummary = RaidMod.buildRunSummary
CoopMod.randomizeItems = RaidMod.randomizeItems
CoopMod.addRaidHardware = RaidMod.addRaidHardware
CoopMod.buildLivedInBoxes = RaidMod.buildLivedInBoxes
CoopMod.refreshNotesAndCode = RaidMod.refreshNotesAndCode
CoopMod.onResetRun = RaidMod.onResetRun
CoopMod.initRaidState = RaidMod.initRaidState
CoopMod.rollRaidSeq = RaidMod.rollRaidSeq
CoopMod.triggerRaidAlarm = RaidMod.triggerRaidAlarm
CoopMod.pressRaidButton = RaidMod.pressRaidButton
CoopMod.tryLocalOverlay = RaidMod.tryLocalOverlay
CoopMod.stepOverlays = RaidMod.stepOverlays
CoopMod.handlePlayKey = RaidMod.handlePlayKey
CoopMod.keypadButtons = RaidMod.keypadButtons
CoopMod.handlePlayClick = RaidMod.handlePlayClick
CoopMod.isRaidMonitorNear = RaidMod.isRaidMonitorNear
CoopMod.syncMonitorDisplay = RaidMod.syncMonitorDisplay
CoopMod.loadComputerMesh = RaidMod.loadComputerMesh
function CoopMod.emitWorldExtras(self: any, eye: any, inView: any, emitWorldMesh: any)
    RaidMod.emitWorldExtras(self, eye, inView, emitWorldMesh)
    HospMod.emitPropMeshes(self, eye, inView, emitWorldMesh)
end
CoopMod.Maps = RaidMod.Maps
CoopMod.Lobby = LobbyMod
CoopMod.inLobby = LobbyMod.isActive
CoopMod.pickupSeq = 0
CoopMod.lanUrl = ""
CoopMod.lanMode = false
CoopMod.steamMode = false
CoopMod.lanLobbies = {} :: { { code: string, name: string, players: number, map: number } }
CoopMod.Voice = VoiceMod
CoopMod.stepVoice = VoiceMod.step
CoopMod.bindVoiceVM = VoiceMod.bindVM
CoopMod.cycleMapOption = RaidMod.cycleMapOption
CoopMod.mapMenuLabel = RaidMod.mapMenuLabel
CoopMod.advanceAutoMap = RaidMod.advanceAutoMap
CoopMod.sectorLabel = RaidMod.sectorLabel

function CoopMod.buildSoloPresetInterior(self: any): boolean
    return RaidMod.Maps.buildPresetInterior(self, false, RaidMod)
end

function CoopMod.setStimPid(self: any, pid: number)
    self.lastStimPid = pid
end

function CoopMod.onHuntAggro(self: any)
    RaidMod.statBump(self, self.lastStimPid or 1, "aggros", 1)
end

function CoopMod.onTeamWipe(self: any)
    self.runWipes = (self.runWipes or 0) + 1
    if RaidMod.noCheckpoints(self) then
        RaidMod.buildRunSummary(self, false)
    end
end

-- Floor 1 solo rooms as { colStart, rowStart, colEnd, rowEnd }
CoopMod.SOLO_ROOMS = {
    { 1, 1, 4, 4 },   -- C1 (spawn)
    { 6, 1, 8, 3 },   -- R1
    { 10, 1, 13, 3 }, -- R2
    { 1, 5, 4, 7 },   -- C2
    { 6, 5, 8, 8 },   -- E
    { 10, 5, 13, 8 }, -- R3
}

CoopMod.SOLO_DOORS = {
    { 5, 2 }, { 9, 2 }, { 11, 4 }, { 9, 6 }, { 5, 6 }, { 14, 7 },
}

CoopMod.SOLO_FLOOR2_ROOMS = {
    { 10, 5, 13, 8 }, -- Main Foyer
    { 10, 1, 13, 3 }, -- Maintenance Workshop
    { 6, 5, 8, 6 },   -- Guest Bedroom
    { 6, 1, 8, 3 },   -- Study / Director's Office
    { 6, 8, 8, 8 },   -- Boiler Corridor
}

CoopMod.SOLO_FLOOR2_DOORS = {
    { 14, 5 }, { 11, 4 }, { 9, 5 }, { 7, 4 }, { 7, 7 }, { 9, 8 }, { 12, 9 },
}

CoopMod.SOLO_L3_RECTS = {
    { 12, 9, 12, 35 },  -- Long flooded spine corridor + Exit Airlock
    { 11, 13, 12, 15 }, -- Spine Hub A
    { 11, 24, 12, 26 }, -- Spine Hub B
    { 3, 10, 4, 11 },   -- Utility Closet
    { 6, 10, 9, 15 },   -- Room 1: West Archive (north-east)
    { 3, 13, 5, 15 },   -- Room 1: West Archive (south-west wing)
    { 5, 16, 5, 17 },   -- West Bypass
    { 14, 11, 17, 15 }, -- Room 2: East Generator Bay
    { 16, 17, 17, 18 }, -- Chained Cage
    { 14, 16, 14, 21 }, -- East Catwalk Bypass
    { 4, 18, 9, 25 },   -- Room 3: West Submerged Cafeteria
    { 2, 21, 2, 24 },   -- Screwed Service Vent
    { 14, 22, 17, 31 }, -- Room 4: East Pump Gallery
    { 6, 26, 6, 27 },   -- SW Bypass
    { 6, 28, 10, 33 },  -- Room 5: South Security Vault
    { 3, 30, 4, 33 },   -- Bolted Pressure Hatch Vault
}

CoopMod.SOLO_L3_DOORS = {
    { 5, 11 },
    { 10, 11 }, { 11, 11 }, { 10, 14 },
    { 13, 12 }, { 13, 15 },
    { 16, 16 },
    { 10, 20 }, { 11, 20 }, { 10, 24 },
    { 3, 23 },
    { 13, 23 }, { 13, 30 },
    { 11, 29 }, { 11, 32 },
    { 5, 31 },
}

CoopMod.COOP_F1_ROOMS = {
    { 1, 6, 5, 9 },   -- SW Spawn Hall
    { 1, 1, 5, 4 },   -- NW Archive Wing
    { 7, 1, 11, 3 },  -- N Lab
    { 7, 5, 11, 7 },  -- Central Atrium
    { 7, 9, 11, 10 }, -- S Gallery Loop
    { 13, 1, 17, 4 }, -- NE Power Hall (Stairwell Door at 18,2)
    { 13, 6, 17, 9 }, -- SE Storage Bay
}

CoopMod.COOP_F1_DOORS = {
    { 3, 5 },
    { 6, 2 }, { 6, 6 }, { 6, 9 },
    { 9, 4 }, { 9, 8 },
    { 12, 2 }, { 12, 6 }, { 12, 9 },
    { 15, 5 },
    { 18, 2 }, -- NE Power -> Stairwell lower landing (19, 2)
}

CoopMod.COOP_F2_ROOMS = {
    { 13, 4, 17, 7 }, -- East Foyer (from Stairwell 18, 5)
    { 13, 1, 17, 2 }, -- NE Chained Workshop (behind 15, 3)
    { 7, 1, 11, 3 },  -- N Dormitory (Boarded Closet)
    { 1, 1, 5, 4 },   -- NW Director's Office (Iron Safe)
    { 1, 6, 5, 9 },   -- SW Pump Annex
    { 7, 5, 11, 10 }, -- South Escape Gallery (Escape Door at 9, 11)
}

CoopMod.COOP_F2_DOORS = {
    { 18, 5 }, { 15, 3 }, { 12, 5 }, { 12, 2 }, { 9, 4 }, { 6, 2 }, { 3, 5 }, { 6, 8 }, { 9, 11 },
}

CoopMod.COOP_L3_RECTS = {
    { 9, 11, 9, 40 },   -- Flooded Spine + Exit Airlock (row 40 behind l3ExitDoor)
    { 8, 16, 10, 18 },  -- Spine Hub A
    { 8, 26, 10, 28 },  -- Spine Hub B
    { 8, 35, 10, 38 },  -- Exit Foyer (dual exit terminals flanking 9,39)
    { 1, 14, 2, 16 },   -- Utility Closet (behind l3UtilityDoor at 3,15)
    { 4, 13, 7, 18 },   -- West Turbine Hall
    { 4, 20, 7, 27 },   -- West Flooded Cafeteria
    { 1, 22, 2, 25 },   -- Screwed Service Vent (behind l3VentDoor at 3,24)
    { 4, 29, 7, 36 },   -- South-West Archive Vault
    { 1, 32, 2, 35 },   -- Bolted Hatch Vault (behind l3HatchDoor at 3,33)
    { 11, 12, 16, 17 }, -- East Generator Hall
    { 14, 19, 16, 21 }, -- Chained Cage (behind l3CageDoor at 15,18)
    { 11, 18, 12, 24 }, -- East Catwalk Bypass
    { 11, 25, 16, 31 }, -- East Pump Gallery
    { 11, 33, 15, 38 }, -- South-East Locker & Relay Wing
}

CoopMod.COOP_L3_DOORS = {
    { 3, 15 }, { 8, 14 }, { 5, 19 }, { 3, 24 }, { 8, 22 }, { 5, 28 }, { 8, 31 },
    { 3, 33 }, { 10, 14 }, { 15, 18 }, { 13, 26 }, { 10, 28 }, { 13, 32 }, { 10, 34 },
}

local function v3(x: number, y: number, z: number): { x: number, y: number, z: number }
    return { x = x, y = y, z = z }
end

function CoopMod.bind(ops: any)
    OPS = ops
    RaidMod.bind(ops, CoopMod)
    VoiceMod.bind(ops, CoopMod)
    LobbyMod.bind(ops, CoopMod, RaidMod)
    HospMod.bind(ops, CoopMod)
end

function CoopMod.cellCenter(c: number, r: number): (number, number)
    return c * CELL + CELL / 2, r * CELL + CELL / 2
end

function CoopMod.inRectList(c: number, r: number, rects: { { number } }): boolean
    for _, rm in rects do
        if c >= rm[1] and c <= rm[3] and r >= rm[2] and r <= rm[4] then
            return true
        end
    end
    return false
end

function CoopMod.inPairList(c: number, r: number, pairs: { { number } }): boolean
    for _, d in pairs do
        if d[1] == c and d[2] == r then
            return true
        end
    end
    return false
end

function CoopMod.isOpenCell1(self: any, c: number, r: number): boolean
    local ov = RaidMod.Maps.isOpenCell1(self.cfg.coop == true, self.mapPreset or 1, c, r)
    if ov ~= nil then return ov end
    if self.cfg.coop then
        return CoopMod.inRectList(c, r, CoopMod.COOP_F1_ROOMS) or CoopMod.inPairList(c, r, CoopMod.COOP_F1_DOORS)
    end
    return CoopMod.inRectList(c, r, CoopMod.SOLO_ROOMS) or CoopMod.inPairList(c, r, CoopMod.SOLO_DOORS)
end

function CoopMod.isOpenCell2(self: any, c: number, r: number): boolean
    local ov = RaidMod.Maps.isOpenCell2(self.cfg.coop == true, self.mapPreset or 1, c, r)
    if ov ~= nil then return ov end
    if self.cfg.coop then
        return CoopMod.inRectList(c, r, CoopMod.COOP_F2_ROOMS) or CoopMod.inPairList(c, r, CoopMod.COOP_F2_DOORS)
    end
    return CoopMod.inRectList(c, r, CoopMod.SOLO_FLOOR2_ROOMS) or CoopMod.inPairList(c, r, CoopMod.SOLO_FLOOR2_DOORS)
end

function CoopMod.isOpenL3(self: any, c: number, r: number): boolean
    if self.cfg.coop then
        return r >= 11 and (CoopMod.inRectList(c, r, CoopMod.COOP_L3_RECTS) or CoopMod.inPairList(c, r, CoopMod.COOP_L3_DOORS))
    end
    return r >= 9 and (CoopMod.inRectList(c, r, CoopMod.SOLO_L3_RECTS) or CoopMod.inPairList(c, r, CoopMod.SOLO_L3_DOORS))
end

function CoopMod.makeCfg(coop: boolean, presetOpt: number?): any
    if not coop then
        return RaidMod.Maps.applyCfg({
            coop = false,
            f1MapW = 16, f1MapH = 10, l3MaxR = 35, l3MaxC = 18,
            maxX = 56.5, maxZ = 107.5,
            stairCol = 15, stairPartCol = 14, stairDoorRow = 7, stairUpperDoorRow = 5,
            stairDir = -1, stairX = 46.5, stairZLo = 21.0, stairZHi = 16.2,
            stairZoneXMin = 44.8, stairZoneZMin = 15.0, stairZoneZMax = 24.0,
            stairBridgeLowZ = 42, stairBridgeHiZ = 41, stairBridgeXMin = 91, stairBridgeXMax = 95,
            f2SplitZ = 27.0,
            spawn1 = v3(4.5, 0, 13.5), spawn2 = v3(4.5, 0, 13.5),
            breakerGoal = 4, keycardGoal = 8,
            doorPos = v3(43.5, 1.3, 22.5),
            escapePos = v3(37.5, FLOOR_H + 1.3, 27.0),
            fuseBoxPos = v3(34.8, FLOOR_H + 1.25, 26.82), fuseBoxYaw = math.pi,
            fuseCorePos = v3(34.8, FLOOR_H + 1.25, 26.72), fuseWallZ = 26.94,
            wsDoorPos = v3(34.5, FLOOR_H + 1.3, 13.5), wsHoriz = true,
            closetPos = v3(18.85, FLOOR_H + 1.1, 18.0),
            safePos = v3(20.0, FLOOR_H + 0.55, 4.02),
            escapeChainPos = v3(37.5, FLOOR_H + 1.15, 26.78),
            escapeDeadboltPos = v3(38.62, FLOOR_H + 1.24, 26.86),
            escapePlankPos = v3(37.5, FLOOR_H + 1.18, 26.80),
            l3UtilityPos = v3(16.5, FLOOR_H + 1.3, 34.5), l3UtilityHoriz = false,
            l3CagePos = v3(49.5, FLOOR_H + 1.3, 49.5), l3CageHoriz = true,
            l3VentPos = v3(10.5, FLOOR_H + 1.3, 70.5), l3VentHoriz = false,
            l3HatchPos = v3(16.5, FLOOR_H + 1.3, 94.5), l3HatchHoriz = false,
            l3ExitPos = v3(37.5, FLOOR_H + 1.3, 105.0), l3ExitWinZ = 105.2,
            swStair = {}, swEscape = {}, swExit = {},
            raidBtns = {}, raidMonitor = nil,
        }, presetOpt)
    end
    return RaidMod.Maps.applyCfg({
        coop = true,
        f1MapW = 20, f1MapH = 12, l3MaxR = 40, l3MaxC = 17,
        maxX = 62.5, maxZ = 122.5,
        stairCol = 19, stairPartCol = 18, stairDoorRow = 2, stairUpperDoorRow = 5,
        stairDir = 1, stairX = 58.5, stairZLo = 9.0, stairZHi = 13.8,
        stairZoneXMin = 56.8, stairZoneZMin = 6.0, stairZoneZMax = 16.5,
        stairBridgeLowZ = 17, stairBridgeHiZ = 18, stairBridgeXMin = 115, stairBridgeXMax = 119,
        f2SplitZ = 33.0,
        spawn1 = v3(4.5, 0, 22.5), spawn2 = v3(5.8, 0, 24.5),
        breakerGoal = 6, keycardGoal = 12,
        doorPos = v3(55.5, 1.3, 7.5),
        escapePos = v3(28.5, FLOOR_H + 1.3, 33.0),
        fuseBoxPos = v3(25.8, FLOOR_H + 1.25, 32.82), fuseBoxYaw = math.pi,
        fuseCorePos = v3(25.8, FLOOR_H + 1.25, 32.72), fuseWallZ = 32.94,
        wsDoorPos = v3(46.5, FLOOR_H + 1.3, 10.5), wsHoriz = true,
        closetPos = v3(21.45, FLOOR_H + 1.1, 10.5),
        safePos = v3(5.0, FLOOR_H + 0.55, 4.02),
        escapeChainPos = v3(28.5, FLOOR_H + 1.15, 32.78),
        escapeDeadboltPos = v3(29.62, FLOOR_H + 1.24, 32.86),
        escapePlankPos = v3(28.5, FLOOR_H + 1.18, 32.80),
        l3UtilityPos = v3(10.5, FLOOR_H + 1.3, 46.5), l3UtilityHoriz = false,
        l3CagePos = v3(46.5, FLOOR_H + 1.3, 55.5), l3CageHoriz = true,
        l3VentPos = v3(10.5, FLOOR_H + 1.3, 73.5), l3VentHoriz = false,
        l3HatchPos = v3(10.5, FLOOR_H + 1.3, 100.5), l3HatchHoriz = false,
        l3ExitPos = v3(28.5, FLOOR_H + 1.3, 117.0), l3ExitWinZ = 117.2,
        swStair = { v3(34.5, 1.25, 11.92), v3(49.5, 1.25, 14.92) },
        swEscape = { v3(22.5, FLOOR_H + 1.25, 32.92), v3(34.5, FLOOR_H + 1.25, 32.92) },
        swExit = { v3(25.5, FLOOR_H + 1.25, 116.92), v3(31.5, FLOOR_H + 1.25, 116.92) },
        raidBtns = {
            v3(11.5, 1.25, 3.08),
            v3(34.5, 1.25, 15.08),
            v3(50.5, 1.25, 14.92),
            v3(43.5, 1.25, 29.92),
        },
        raidMonitor = v3(13.5, 1.25, 29.88),
    }, presetOpt)
end

local function safePlayerName(raw: string?, fallback: string): string
    local s = string.upper(tostring(raw or ""))
    local cleaned = string.gsub(s, "[^A-Z0-9 _%-]", "")
    cleaned = string.gsub(cleaned, "^%s+", "")
    cleaned = string.gsub(cleaned, "%s+$", "")
    if #cleaned > 14 then
        cleaned = string.sub(cleaned, 1, 14)
        cleaned = string.gsub(cleaned, "%s+$", "")
    end
    if cleaned == "" then
        return fallback
    end
    return cleaned
end

CoopMod.sanitizeName = safePlayerName

function CoopMod.emptyPartner(): any
    return {
        id = 2,
        connected = false,
        name = "", skinId = 1, bgSkinId = 0,
        pos = v3(4.5, 0, 13.5), smoothPos = v3(4.5, 0, 13.5),
        yaw = 0, smoothYaw = 0, pitch = 0, smoothPitch = 0,
        flashOn = false, glowHolding = false, hidden = false, hiddenSlot = -1,
        heldItem = 0, walkAmp = 0, walkT = 0, walkBobPhase = 0,
        flashRaise = 0, itemRaise = 0, sprinting = false, noiseLevel = 0, wadeT = 0, stepT = 0,
        crouchT = 0, lastActSeq = 0, lastDropSeq = 0, lastThrowSeq = 0,
        downed = false, downT = 0, reviveGraceT = 0,
    }
end

local PARTNERS: { [number]: any } = {}
CoopMod.myPlayerId = 1
CoopMod.connectedGuests = 0

function CoopMod.myId(self: any): number
    return if self.netRole == "guest" then (CoopMod.myPlayerId or 2) else 1
end

local MAX_PLAYERS = 30
local REMOTE_FRAME_SEQ = 0

function CoopMod.netCount(self: any): number
    if self.netRole == "host" then
        return 1 + math.max(if self.netStatus == "connected" then 1 else 0, CoopMod.connectedGuests or 0)
    end
    local n = 1
    for id = 1, MAX_PLAYERS do
        if id ~= CoopMod.myId(self) and PARTNERS[id] ~= nil and PARTNERS[id].connected then
            n += 1
        end
    end
    return n
end

function CoopMod.getPartner(self: any, slot: number): any
    local p = PARTNERS[slot]
    if p == nil then
        p = if slot == 2 and self ~= nil and self.partner ~= nil then self.partner else CoopMod.emptyPartner()
        p.id = slot
        PARTNERS[slot] = p
    end
    return p
end

function CoopMod.remotePlayers(self: any): { any }
    local out: { any } = {}
    if not self.coopMode then
        return out
    end
    local myId = CoopMod.myId(self)
    for id = 1, MAX_PLAYERS do
        if id ~= myId then
            local p = CoopMod.getPartner(self, id)
            if p.connected then
                out[#out + 1] = p
            end
        end
    end
    return out
end

function CoopMod.isPlayerDowned(self: any, actorId: number): boolean
    if not self.coopMode then
        return false
    end
    local myId = CoopMod.myId(self)
    if actorId == myId then
        return self.downed == true
    end
    local p = CoopMod.getPartner(self, actorId)
    return p ~= nil and p.connected and p.downed == true
end

function CoopMod.countAlivePlayers(self: any): number
    if not self.coopMode then
        return if self.phase == OPS.PHASE.dead then 0 else 1
    end
    local alive = if not self.downed then 1 else 0
    for _, rp in CoopMod.remotePlayers(self) do
        if not rp.downed then
            alive += 1
        end
    end
    return alive
end

function CoopMod.findDownedTarget(self: any, actorId: number, px: number, py: number, pz: number): number
    if not self.coopMode or CoopMod.hasMod(self, CoopMod.MOD_PERMADEATH) then
        return 0
    end
    local dist2 = OPS.dist2
    local myId = CoopMod.myId(self)
    local bestId, bestD = 0, 2.8
    for pid = 1, MAX_PLAYERS do
        if pid ~= actorId then
            local tpPos, tpYaw, tpDowned
            if pid == myId then
                tpPos, tpYaw, tpDowned = self.pos, self.yaw, self.downed == true
            else
                local p = CoopMod.getPartner(self, pid)
                if p ~= nil and p.connected then
                    tpPos, tpYaw, tpDowned = p.pos, p.yaw, p.downed == true
                end
            end
            if tpDowned and tpPos ~= nil and math.abs(py - tpPos.y) < 1.8 then
                local d0 = dist2(px, pz, tpPos.x, tpPos.z)
                local bx = tpPos.x - math.sin(tpYaw) * 0.75
                local bz = tpPos.z - math.cos(tpYaw) * 0.75
                local d1 = dist2(px, pz, bx, bz)
                local d = math.min(d0, d1)
                if d < bestD then
                    bestD = d
                    bestId = pid
                end
            end
        end
    end
    return bestId
end

function CoopMod.revivePlayer(self: any, reviverId: number, targetId: number)
    CoopMod.statBump(self, reviverId, "revives", 1)
    local myId = CoopMod.myId(self)
    local tx, ty, tz = self.pos.x, self.pos.y, self.pos.z
    if targetId == myId then
        OPS.onLocalRevived(self)
    else
        local tp = CoopMod.getPartner(self, targetId)
        tp.downed = false
        tp.downT = 0
        tp.reviveGraceT = 2.8
        tx, ty, tz = tp.pos.x, tp.pos.y, tp.pos.z
    end
    OPS.playWorldSfx(self, "flashClick", tx, ty, tz, 14, 0.75)
end

local function slotSpread(id: number, rx: number, rz: number): (number, number)
    if id <= 1 then return 0, 0 end
    local k = id - 2
    local ring = (math.floor(k / 6) % 3) + 1
    local frac = ring / 3
    local ang = (k % 6) * (math.pi / 3) + ring * 0.52
    return math.cos(ang) * rx * frac, math.sin(ang) * rz * frac
end

function CoopMod.checkpointSpawn(self: any, pid: number?): (number, number, number, number)
    local cfg = self.cfg
    local id = pid or 1
    local cp = math.floor(tonumber(self.checkpointLevel) or 1)
    if cp <= 1 then
        local sp = if id == 1 then cfg.spawn1 else (cfg.spawn2 or cfg.spawn1)
        local ox, oz = slotSpread(id, 1.15, 0.75)
        return sp.x + ox, sp.y, sp.z + oz, 0
    elseif cp == 2 then
        local ox, oz = slotSpread(id, 0.75, 0.85)
        if self.cpDoorOpen then
            local lx = (cfg.stairPartCol :: number) * CELL + 1.5
            local lz = (cfg.stairUpperDoorRow :: number) * CELL + 1.5
            return lx + ox, FLOOR_H, lz + oz, -math.pi * 0.5
        end
        local dp = cfg.doorPos
        return dp.x - 1.85 + ox, 0, dp.z + oz, math.pi * 0.5
    elseif cp == 3 then
        local ep = cfg.escapePos
        local ox, oz = slotSpread(id, 1.0, 0.75)
        return ep.x + ox, FLOOR_H, cfg.f2SplitZ + 1.8 + oz, 0
    else
        local Z0 = cfg.hospZ0 or (if cfg.coop then 123.0 else 108.0)
        local ox, oz = slotSpread(id, 1.5, 1.35)
        return 36.0 + ox, FLOOR_H, Z0 + 3.0 + oz, 0
    end
end

function CoopMod.resetPartners(self: any, keepConnected: boolean)
    local myId = CoopMod.myId(self)
    PARTNERS[2] = self.partner
    for id = 1, MAX_PLAYERS do
        local p = CoopMod.getPartner(self, id)
        local wasConn = keepConnected and p.connected
        local sx, sy, sz, syaw = CoopMod.checkpointSpawn(self, id)
        p.id = id
        p.connected = wasConn
        p.pos = v3(sx, sy, sz)
        p.smoothPos = v3(sx, sy, sz)
        p.yaw, p.smoothYaw, p.pitch, p.smoothPitch = syaw, syaw, 0, 0
        p.flashOn, p.glowHolding, p.hidden, p.hiddenSlot = false, false, false, -1
        p.heldItem, p.walkAmp, p.walkT, p.walkBobPhase = 0, 0, 0, 0
        p.flashRaise, p.itemRaise, p.sprinting, p.noiseLevel, p.wadeT, p.stepT = 0, 0, false, 0, 0, 0
        p.crouchT = 0
        p.downed, p.downT, p.reviveGraceT = false, 0, 0
        if p.skinId == nil or p.skinId < 1 then p.skinId = 1 end
        if p.name == nil then p.name = "" end
        if p.bgSkinId == nil then p.bgSkinId = 0 end
        if not keepConnected then
            p.lastActSeq, p.lastDropSeq, p.lastThrowSeq = 0, 0, 0
        end
    end
    if myId == 1 then
        PARTNERS[1].connected = false
    else
        PARTNERS[myId].connected = false
    end
end

-- Item randomization, Raid hardware, Lived-in notes/codes & Raid state live in raid_mod.luau

function CoopMod.addWallSwitchBox(self: any, p: any, tag: string, ledTag: string, fl: number)
    local MAT = OPS.MAT
    OPS.addBox(self, p.x, p.y, p.z, 0.32, 0.42, 0.16, MAT.closet, 0, false, tag, fl)
    OPS.addBox(self, p.x + 0.08, p.y + 0.14, p.z - 0.09, 0.06, 0.06, 0.06, MAT.led, 0, false, ledTag, fl)
end

function CoopMod.addPipeLeak(self: any, x: number, baseY: number, z: number, alongX: boolean, fl: number, sprayDx: number?, sprayDz: number?)
    local MAT = OPS.MAT
    local py = baseY + WALLH - 0.16
    local len = 2.85
    if alongX then
        OPS.addBox(self, x, py, z, len, 0.09, 0.09, MAT.frame, 0, false, "", fl)
        OPS.addBox(self, x - 0.12, py, z, 0.16, 0.14, 0.14, MAT.frame, 0, false, "", fl)
        OPS.addBox(self, x + 0.12, py, z, 0.16, 0.14, 0.14, MAT.frame, 0, false, "", fl)
    else
        OPS.addBox(self, x, py, z, 0.09, 0.09, len, MAT.frame, 0, false, "", fl)
        OPS.addBox(self, x, py, z - 0.12, 0.14, 0.14, 0.16, MAT.frame, 0, false, "", fl)
        OPS.addBox(self, x, py, z + 0.12, 0.14, 0.14, 0.16, MAT.frame, 0, false, "", fl)
    end
    self.pipeLeaks[#self.pipeLeaks + 1] = {
        pos = v3(x, py - 0.06, z),
        dir = v3(sprayDx or 0, -1, sprayDz or 0),
        floor = fl,
        z = z,
        hissT = 0,
        seed = #self.pipeLeaks * 2.17 + 0.3,
    }
end

function CoopMod.buildL3(self: any)
    local MAT = OPS.MAT
    local L3 = OPS.L3
    local fy = FLOOR_H
    local ceilY = FLOOR_H + WALLH + 0.04
    for r = 11, 40 do
        for c = 0, 17 do
            local x, z = CoopMod.cellCenter(c, r)
            if L3.isOpenCell(self, c, r) then
                if not (c == 9 and (r == 11 or r == 40)) then
                    OPS.addBox(self, x, fy - 0.04, z, CELL, 0.16, CELL, MAT.floor, 2, false, "", 3)
                    OPS.addBox(self, x, ceilY, z, CELL, 0.08, CELL, MAT.ceiling, 0, false, "", 3)
                end
            else
                local f2Done = (r == 11) and (c >= 7 and c <= 11)
                local hospAirlock = (r == 40) and (c >= 9 and c <= 12)
                if not f2Done and not hospAirlock then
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
                        OPS.addBox(self, x, fy + WALLH / 2, z, CELL, WALLH + 0.12, CELL, MAT.wall, 0, true, "", 3)
                    end
                end
            end
        end
    end

    OPS.addL3Doors(self, fy, 12)
    CoopMod.addWallSwitchBox(self, self.cfg.swExit[1], "swExit1", "swExitLed1", 3)
    CoopMod.addWallSwitchBox(self, self.cfg.swExit[2], "swExit2", "swExitLed2", 3)

    L3.addTippedDesk(self, 28.5, 42.5, 0.48, 0.08, -0.32)
    L3.addTippedShelf(self, 27.6, 52.0, -0.55, 0.20, 0.14)
    L3.addTippedDesk(self, 29.2, 65.5, 0.72, 0.18, 0.20)
    L3.addTippedShelf(self, 27.8, 79.5, -0.38, -0.18, 0.24)
    L3.addTippedDesk(self, 29.0, 93.0, 0.95, 0.14, -0.26)
    L3.addTippedShelf(self, 27.9, 105.0, -0.48, 0.22, -0.15)

    L3.addTippedDesk(self, 16.5, 42.0, 0.25, 0.05, -0.10)
    L3.addTippedShelf(self, 17.5, 49.0, 0.85, 0.18, 0.14)
    L3.addTippedDesk(self, 5.2,  46.5, -0.20, 0.04, 0.04)
    L3.addTippedDesk(self, 46.5, 40.5, 0.35, 0.06, -0.05)
    L3.addTippedShelf(self, 41.0, 44.0, 1.05, -0.16, 0.22)
    L3.addTippedDesk(self, 19.5, 51.0, 0.10, 0.0, 0.0)
    L3.addTippedDesk(self, 14.5, 64.5, -0.28, 0.08, -0.08)
    L3.addTippedShelf(self, 18.0, 72.0, 0.65, 0.22, 0.15)
    L3.addTippedDesk(self, 45.5, 81.0, 0.18, -0.06, 0.05)
    L3.addTippedShelf(self, 40.0, 88.5, -0.75, 0.18, -0.16)
    L3.addTippedDesk(self, 14.5, 93.0, 0.42, 0.06, 0.08)
    L3.addTippedShelf(self, 18.0, 101.0, -0.52, -0.18, 0.25)
    L3.addTippedDesk(self, 5.2,  103.5, 0.22, 0.04, -0.05)
    L3.addTippedDesk(self, 39.5, 112.0, -0.30, 0.05, 0.04)

    L3.addCeilingDoor(self, 28.5, 48.0, 0.42)
    L3.addCeilingDoor(self, 18.0, 68.0, 1.05)
    L3.addCeilingDoor(self, 41.0, 84.0, -0.55)
    L3.addCeilingDoor(self, 28.5, 102.0, 0.78)
    L3.addChairWall(self, 29.88, fy + 2.15, 39.0, math.pi, 0.24)
    L3.addChairWall(self, 27.12, fy + 2.05, 60.0, 0, -0.28)
    L3.addChairWall(self, 29.88, fy + 2.25, 88.0, math.pi, 0.18)
    L3.addChairWall(self, 27.12, fy + 2.10, 108.0, 0, -0.22)

    L3.addSecLight(self, 27.20, fy + 2.45, 37.5, 1.3)
    L3.addSecLight(self, 49.75, fy + 2.45, 43.0, 2.9)
    L3.addSecLight(self, 12.25, fy + 2.45, 71.0, 4.5)
    L3.addSecLight(self, 29.75, fy + 2.45, 112.0, 6.1)

    for _, ds in {
        {28.5, 37.5}, {25.5, 51.0}, {28.5, 62.5}, {25.5, 76.5}, {28.5, 90.0}, {28.5, 106.5},
        {17.0, 46.5}, {44.5, 46.5}, {17.0, 68.5}, {43.5, 84.0}, {17.0, 97.0}, {38.0, 105.0},
    } do
        L3.addDryPallet(self, ds[1], ds[2])
    end

    OPS.addLocker(self, 23.4, 53.0, 0, fy, 3)
    OPS.addLocker(self, 50.4, 48.0, 0, fy, 3)
    OPS.addLocker(self, 12.6, 69.0, 1, fy, 3)
    OPS.addLocker(self, 50.4, 91.5, 0, fy, 3)
    OPS.addLocker(self, 23.4, 102.0, 0, fy, 3)
    OPS.addLocker(self, 47.4, 111.0, 0, fy, 3)
    OPS.addBench(self, 18.0, 39.5, true, fy, 3, false)
    OPS.addBench(self, 20.5, 77.5, true, fy, 3, false)
    OPS.addBench(self, 37.5, 81.0, false, fy, 3, false)
    OPS.addBench(self, 15.5, 106.5, true, fy, 3, false)

    L3.addKeycard(self, 1,  16.5, fy + 0.89, 42.0,  "")
    L3.addKeycard(self, 2,  5.2,  fy + 0.89, 46.5,  "l3UtilityDoor")
    L3.addKeycard(self, 3,  46.5, fy + 0.89, 40.5,  "")
    L3.addKeycard(self, 4,  46.5, fy + 0.50, 63.0,  "l3CageDoor")
    L3.addKeycard(self, 5,  14.5, fy + 0.89, 64.5,  "")
    L3.addKeycard(self, 6,  5.2,  fy + 0.50, 73.5,  "l3VentDoor")
    L3.addKeycard(self, 7,  45.5, fy + 0.89, 81.0,  "")
    L3.addKeycard(self, 8,  41.0, fy + 0.14, 91.5,  "")
    L3.addKeycard(self, 9,  14.5, fy + 0.89, 93.0,  "")
    L3.addKeycard(self, 10, 5.2,  fy + 0.89, 103.5, "l3HatchDoor")
    L3.addKeycard(self, 11, 41.5, fy + 0.14, 108.0, "")
    L3.addKeycard(self, 12, 39.5, fy + 0.89, 112.0, "")

    L3.addGlowPickup(self, 19.5, fy + 0.89, 51.0,  5, "")
    L3.addGlowPickup(self, 4.5,  fy + 0.56, 43.5,  1, "l3UtilityDoor")
    L3.addGlowPickup(self, 19.5, fy + 0.56, 76.5,  1, "")
    L3.addGlowPickup(self, 37.5, fy + 0.14, 88.5,  1, "")
    L3.addGlowPickup(self, 43.5, fy + 0.14, 113.0, 1, "")

    -- Overhead leaking corridor pipes (spraying mist/water droplets through light beams)
    CoopMod.addPipeLeak(self, 28.5, fy, 45.0,  false, 3, 0.14, 0.06)
    CoopMod.addPipeLeak(self, 16.5, fy, 70.5,  true,  3, -0.10, 0.12)
    CoopMod.addPipeLeak(self, 40.5, fy, 88.5,  true,  3, 0.08, -0.14)
    CoopMod.addPipeLeak(self, 28.5, fy, 102.0, false, 3, -0.12, 0.08)

    HospMod.build(self)
end

function CoopMod.addFloor2LockKit(self: any, includeDualEscSw: boolean)
    local MAT = OPS.MAT
    local c = self.cfg
    local ex = c.escapePos
    local fb = c.fuseBoxPos
    local ws = c.wsDoorPos
    local cl = c.closetPos
    local sf = c.safePos

    OPS.addBox(self, ex.x, ex.y, ex.z, 3.0, 2.6, 0.16, MAT.door, 0, true, "escapeDoor", 2)
    OPS.addBox(self, ex.x, FLOOR_H + 2.85, ex.z, 3.0, 0.4, 0.4, MAT.sign, 2, false, "escapeSign", 2)
    OPS.addBox(self, ex.x - 1.5, ex.y, ex.z, 0.35, 2.6, 0.4, MAT.frame, 0, false, "", 2)
    OPS.addBox(self, ex.x + 1.5, ex.y, ex.z, 0.35, 2.6, 0.4, MAT.frame, 0, false, "", 2)
    OPS.addBox(self, fb.x, fb.y, fb.z - 0.12, 0.52, 0.68, 0.06, MAT.closet, 1, false, "fuseCover", 2)
    OPS.addBox(self, c.fuseCorePos.x, -10.0, c.fuseCorePos.z, 0.14, 0.22, 0.10, MAT.item, 3, false, "fuseCore", 2)
    OPS.addBox(self, ex.x, FLOOR_H + 1.15, ex.z - 0.14, 2.75, 0.10, 0.10, MAT.frame, 0, false, "escapeChain", 2)
    OPS.addBox(self, ex.x, FLOOR_H + 1.02, ex.z - 0.18, 0.20, 0.26, 0.12, MAT.item, 2, false, "escapeChain", 2)
    OPS.addBox(self, ex.x, FLOOR_H + 1.68, ex.z - 0.16, 2.84, 0.20, 0.08, MAT.door, 0, false, "escapePlank", 2)
    OPS.addBox(self, ex.x, FLOOR_H + 0.68, ex.z - 0.16, 2.84, 0.20, 0.08, MAT.door, 0, false, "escapePlank", 2)
    OPS.addBox(self, c.escapeDeadboltPos.x, c.escapeDeadboltPos.y, c.escapeDeadboltPos.z - 0.01, 0.28, 0.28, 0.12, MAT.item, 6, false, "escapeDeadbolt", 2)

    if includeDualEscSw then
        CoopMod.addWallSwitchBox(self, c.swEscape[1], "swEscape1", "swEscLed1", 2)
        CoopMod.addWallSwitchBox(self, c.swEscape[2], "swEscape2", "swEscLed2", 2)
    end

    OPS.addBox(self, ws.x, ws.y, ws.z, 3.0, 2.6, 0.16, MAT.door, 0, true, "wsDoor", 2)
    OPS.addBox(self, ws.x - 1.5, ws.y, ws.z, 0.32, 2.6, 0.36, MAT.frame, 0, false, "", 2)
    OPS.addBox(self, ws.x + 1.5, ws.y, ws.z, 0.32, 2.6, 0.36, MAT.frame, 0, false, "", 2)
    OPS.addBox(self, ws.x, FLOOR_H + 1.20, ws.z, 2.75, 0.10, 0.28, MAT.frame, 0, false, "wsChain", 2)
    OPS.addBox(self, ws.x, FLOOR_H + 1.06, ws.z + 0.16, 0.20, 0.26, 0.10, MAT.item, 2, false, "wsChain", 2)

    -- Boarded Closet: recessed dark alcove + doorframe stiles + 6 staggered broken planks blocking view/reach
    local clBase = cl.x - 0.42
    OPS.addBox(self, clBase - 0.40, FLOOR_H + 1.10, cl.z, 0.08, 2.20, 1.40, MAT.frame, 0, true, "", 2)
    OPS.addBox(self, clBase, FLOOR_H + 1.10, cl.z - 0.66, 0.88, 2.20, 0.08, MAT.closet, 0, true, "", 2)
    OPS.addBox(self, clBase, FLOOR_H + 1.10, cl.z + 0.66, 0.88, 2.20, 0.08, MAT.closet, 0, true, "", 2)
    OPS.addBox(self, clBase, FLOOR_H + 2.16, cl.z, 0.88, 0.08, 1.40, MAT.closet, 0, false, "", 2)
    OPS.addBox(self, clBase, FLOOR_H + 0.90, cl.z, 0.78, 0.06, 1.26, MAT.door, 0, false, "", 2)
    OPS.addBox(self, cl.x - 0.02, FLOOR_H + 1.10, cl.z - 0.62, 0.09, 2.12, 0.09, MAT.door, 0, false, "", 2)
    OPS.addBox(self, cl.x - 0.02, FLOOR_H + 1.10, cl.z + 0.62, 0.09, 2.12, 0.09, MAT.door, 0, false, "", 2)
    local plankY = { 0.24, 0.56, 0.89, 1.23, 1.56, 1.90 }
    local plankZ = { -0.07, 0.08, -0.05, 0.09, -0.06, 0.05 }
    for pi = 1, 6 do
        OPS.addBox(self, cl.x - 0.01 + (pi % 2) * 0.015, FLOOR_H + plankY[pi], cl.z + plankZ[pi], 0.07, 0.28, 1.32, MAT.door, pi, true, "closetPlank", 2)
    end

    local sfCenterZ = sf.z - 0.42
    OPS.addBox(self, sf.x, FLOOR_H + 0.55, sfCenterZ - 0.44, 1.02, 1.10, 0.08, MAT.frame, 0, true, "", 2)
    OPS.addBox(self, sf.x - 0.47, FLOOR_H + 0.55, sfCenterZ, 0.08, 1.10, 0.86, MAT.frame, 0, true, "", 2)
    OPS.addBox(self, sf.x + 0.47, FLOOR_H + 0.55, sfCenterZ, 0.08, 1.10, 0.86, MAT.frame, 0, true, "", 2)
    OPS.addBox(self, sf.x, FLOOR_H + 1.06, sfCenterZ, 1.02, 0.08, 0.86, MAT.frame, 0, false, "", 2)
    OPS.addBox(self, sf.x, FLOOR_H + 0.44, sfCenterZ, 0.86, 0.06, 0.76, MAT.closet, 0, false, "", 2)
    OPS.addBox(self, sf.x, FLOOR_H + 0.55, sf.z, 0.96, 1.04, 0.08, MAT.closet, 0, true, "safeDoor", 2)
end

function CoopMod.buildF12(self: any)
    local MAT = OPS.MAT
    local L3 = OPS.L3
    for r = 0, 11 do
        for c = 0, 18 do
            local x, z = CoopMod.cellCenter(c, r)
            local doorway = (c == 18 and r == 2)
            if CoopMod.isOpenCell1(self, c, r) or doorway then
                OPS.addBox(self, x, 0.04, z, CELL, 0.08, CELL, MAT.floor, 0, false, "", 1)
                OPS.addBox(self, x, WALLH + 0.04, z, CELL, 0.08, CELL, MAT.ceiling, 0, false, "", 1)
            else
                local seesRoom = CoopMod.isOpenCell1(self, c - 1, r) or CoopMod.isOpenCell1(self, c + 1, r)
                    or CoopMod.isOpenCell1(self, c, r - 1) or CoopMod.isOpenCell1(self, c, r + 1)
                if seesRoom then
                    if c == 18 and r == 5 then
                        OPS.addBox(self, x, 1.76, z, CELL, 3.52, CELL, MAT.pillar, 0, true, "", 1)
                    elseif c == 18 and (r == 3 or r == 4) then
                        OPS.addBox(self, x, WALLH / 2, z, CELL, WALLH, CELL, MAT.pillar, 0, true, "", 0)
                        OPS.addBox(self, x, WALLH + 0.30, z, CELL, 0.60, CELL, MAT.pillar, 0, false, "", 0)
                        OPS.addBox(self, x, FLOOR_H + WALLH / 2, z, CELL, WALLH, CELL, MAT.pillar, 0, true, "", 0)
                    else
                        OPS.addBox(self, x, WALLH / 2, z, CELL, WALLH, CELL, MAT.wall, 0, true, "", 1)
                    end
                end
            end
        end
    end

    local function addStairWallCol(wx: number, wz: number, sx: number, sz: number)
        OPS.addBox(self, wx, WALLH / 2, wz, sx, WALLH, sz, MAT.pillar, 0, true, "", 0)
        OPS.addBox(self, wx, WALLH + 0.30, wz, sx, 0.60, sz, MAT.pillar, 0, false, "", 0)
        OPS.addBox(self, wx, FLOOR_H + WALLH / 2, wz, sx, WALLH, sz, MAT.pillar, 0, true, "", 0)
    end
    addStairWallCol(58.5, 4.5, 3.0, 3.0)
    addStairWallCol(58.5, 19.5, 3.0, 3.0)
    for r = 1, 6 do
        addStairWallCol(60.5, r * CELL + CELL / 2, 1.0, 3.0)
    end
    for r = 2, 5 do
        OPS.addBox(self, 58.5, FLOOR_H + WALLH + 0.04, r * CELL + CELL / 2, 3.0, 0.08, 3.0, MAT.ceiling, 0, false, "", 0)
    end
    OPS.addBox(self, 58.5, 0.04, 7.5, 3.0, 0.08, 3.0, MAT.pillar, 0, false, "", 0)
    OPS.addBox(self, 58.5, FLOOR_H + 0.04, 15.15, 3.0, 0.08, 2.7, MAT.pillar, 0, false, "", 0)
    local stepN = 12
    local run = 4.8 / stepN
    local rise = FLOOR_H / stepN
    for s = 1, stepN do
        local sz = 9.0 + (s - 0.5) * run
        local sy = s * rise
        OPS.addBox(self, 58.5, sy * 0.5, sz, 2.96, sy, run + 0.02, MAT.pillar, 0, false, "", 0)
    end
    local railN = 24
    local railRun = 4.8 / railN
    local railRise = FLOOR_H / railN
    for s = 1, railN do
        local sz = 9.0 + (s - 0.5) * railRun
        local ry = (s - 0.5) * railRise + 0.82
        OPS.addBox(self, 57.10, ry, sz, 0.06, railRise + 0.06, railRun + 0.03, MAT.frame, 0, false, "", 0)
        OPS.addBox(self, 59.90, ry, sz, 0.06, railRise + 0.06, railRun + 0.03, MAT.frame, 0, false, "", 0)
    end
    OPS.addBox(self, 57.10, 0.48, 9.0, 0.08, 0.96, 0.08, MAT.frame, 0, false, "", 0)
    OPS.addBox(self, 59.90, 0.48, 9.0, 0.08, 0.96, 0.08, MAT.frame, 0, false, "", 0)
    OPS.addBox(self, 57.10, FLOOR_H + 0.44, 13.8, 0.08, 0.88, 0.08, MAT.frame, 0, false, "", 0)
    OPS.addBox(self, 59.90, FLOOR_H + 0.44, 13.8, 0.08, 0.88, 0.08, MAT.frame, 0, false, "", 0)
    OPS.addBox(self, 57.05, FLOOR_H + 0.44, 11.4, 0.14, 0.88, 4.80, MAT.frame, 0, true, "rail", 0)

    local f2CeilY = FLOOR_H + WALLH + 0.04
    for r = 0, 11 do
        for c = 0, 18 do
            local x, z = CoopMod.cellCenter(c, r)
            local escDoor = (c == 9 and r == 11)
            if CoopMod.isOpenCell2(self, c, r) or escDoor then
                OPS.addBox(self, x, FLOOR_H - 0.04, z, CELL, 0.16, CELL, MAT.floor, if escDoor then 2 else 0, false, "", if escDoor then 3 else 2)
                OPS.addBox(self, x, f2CeilY, z, CELL, 0.08, CELL, MAT.ceiling, 0, false, "", if escDoor then 3 else 2)
            elseif not (c == 18 and (r == 3 or r == 4)) then
                local sees2 = CoopMod.isOpenCell2(self, c - 1, r) or CoopMod.isOpenCell2(self, c + 1, r)
                    or CoopMod.isOpenCell2(self, c, r - 1) or CoopMod.isOpenCell2(self, c, r + 1)
                if sees2 then
                    OPS.addBox(self, x, FLOOR_H + WALLH / 2, z, CELL, WALLH + 0.12, CELL, MAT.wall, 0, true, "", 2)
                    if c == 18 and r == 2 then
                        OPS.addBox(self, x, 3.28, z, CELL, 0.56, CELL, MAT.pillar, 0, false, "", 0)
                    end
                end
            end
        end
    end

    if RaidMod.Maps.buildPresetInterior(self, true, RaidMod) then
        return
    end

    for _, p in {
        { 2, 7 }, { 4, 8 }, { 2, 2 }, { 4, 3 }, { 8, 2 }, { 10, 2 },
        { 8, 6 }, { 10, 6 }, { 8, 10 }, { 14, 2 }, { 16, 3 }, { 14, 7 }, { 16, 8 },
    } do
        local x, z = CoopMod.cellCenter(p[1], p[2])
        OPS.addBox(self, x, WALLH / 2, z, 1, WALLH, 1, MAT.pillar, 0, true, "", 1)
    end

    for _, p in { { 14, 5 }, { 16, 6 }, { 10, 2 }, { 3, 2 }, { 3, 8 }, { 8, 7 }, { 10, 8 } } do
        local x, z = CoopMod.cellCenter(p[1], p[2])
        OPS.addBox(self, x, FLOOR_H + WALLH / 2, z, 1, WALLH, 1, MAT.pillar, 0, true, "", 2)
    end

    local brSpecs = {
        { pos = v3(6.0,   1.2, 3.04),  yaw = 0 },
        { pos = v3(17.96, 1.2, 25.5),  yaw = -math.pi * 0.5 },
        { pos = v3(27.0,  1.2, 3.04),  yaw = 0 },
        { pos = v3(28.5,  1.2, 32.96), yaw = math.pi },
        { pos = v3(53.96, 1.2, 22.5),  yaw = -math.pi * 0.5 },
        { pos = v3(45.0,  1.2, 3.04),  yaw = 0 },
    }
    for i, spec in brSpecs do
        local p, yaw = spec.pos, spec.yaw
        self.breakers[i] = { pos = p, on = false, ledIdx = i - 1, faceYaw = yaw, leverAnim = 0 }
        local ca, sa = math.cos(yaw), math.sin(yaw)
        local lx = p.x + ca * 0.125 + sa * 0.152
        local lz = p.z - sa * 0.125 + ca * 0.152
        OPS.addBox(self, lx, p.y + 0.17, lz, 0.055, 0.055, 0.055, MAT.led + ((i - 1) % 4), 0, false, "brLed" .. tostring(i), 1)
    end

    CoopMod.addRaidHardware(self)

    OPS.addBox(self, 55.5, 1.3, 7.5, 0.15, 2.6, 3.0, MAT.door, 0, true, "door", 1)
    OPS.addBox(self, 55.5, 2.85, 7.5, 0.4, 0.4, 3.0, MAT.sign, 0, false, "sign", 1)
    OPS.addBox(self, 55.5, 1.3, 6.0, 0.4, 2.6, 0.35, MAT.frame, 0, false, "", 1)
    OPS.addBox(self, 55.5, 1.3, 9.0, 0.4, 2.6, 0.35, MAT.frame, 0, false, "", 1)

    CoopMod.addFloor2LockKit(self, true)

    OPS.addIntDoor(self, 37.5, 16.5, false)
    OPS.addIntDoor(self, 28.5, 13.5, true)
    OPS.addIntDoor(self, 19.5, 7.5, false)
    OPS.addIntDoor(self, 19.5, 25.5, false)

    -- Overhead leaking corridor pipes (Floors 1 & 2 Co-op)
    CoopMod.addPipeLeak(self, 10.5, 0, 22.5, true, 1, 0.10, 0.08)
    CoopMod.addPipeLeak(self, 28.5, 0, 19.5, true, 1, -0.12, 0.06)
    CoopMod.addPipeLeak(self, 46.5, 0, 7.5,  false, 1, 0.06, 0.12)
    CoopMod.addPipeLeak(self, 46.5, FLOOR_H, 16.5, true, 2, -0.08, -0.10)
    CoopMod.addPipeLeak(self, 28.5, FLOOR_H, 22.5, true, 2, 0.10, -0.06)

    OPS.addLocker(self, 3.6, 27.0, 1, 0, 1)    -- SW Spawn Hall
    OPS.addLocker(self, 16.5, 3.6, 3, 0, 1)    -- NW Archive north-east
    OPS.addLocker(self, 3.6, 6.0, 1, 0, 1)     -- NW Archive west
    OPS.addLocker(self, 21.6, 10.5, 1, 0, 1)   -- N Lab west
    OPS.addLocker(self, 30.0, 15.6, 3, 0, 1)   -- Central Atrium
    OPS.addLocker(self, 39.6, 24.0, 1, 0, 1)   -- SE Storage west (clear of doorway)
    OPS.addLocker(self, 52.0, 29.4, 2, 0, 1)   -- SE Storage south-east
    OPS.addLocker(self, 53.4, 13.5, 0, 0, 1)   -- NE Power Hall east (clear of swStair2)
    OPS.addLocker(self, 51.0, 3.6, 3, 0, 1)    -- NE Power Hall north-east
    OPS.addLocker(self, 22.5, 32.4, 2, 0, 1)   -- S Gallery south wall
    OPS.addLocker(self, 53.4, 19.5, 0, FLOOR_H, 2)
    OPS.addLocker(self, 34.5, 3.6, 3, FLOOR_H, 2)
    OPS.addLocker(self, 3.6, 9.0, 1, FLOOR_H, 2)
    OPS.addLocker(self, 21.6, 22.5, 1, FLOOR_H, 2)
    OPS.addLocker(self, 16.5, 27.0, 0, FLOOR_H, 2)

    OPS.addBench(self, 10.5, 21.0, true, 0, 1, false)  -- SW Spawn
    OPS.addBench(self, 25.5, 19.5, true, 0, 1, false)  -- Central Atrium
    OPS.addBench(self, 34.5, 4.8, true, 0, 1, false)   -- N Lab
    OPS.addBench(self, 46.5, 7.5, true, 0, 1, false)   -- NE Power Hall
    OPS.addBench(self, 46.5, 19.8, true, 0, 1, false)  -- SE Storage Bay
    OPS.addBench(self, 34.5, 29.0, true, 0, 1, false)  -- S Gallery Loop
    OPS.addBench(self, 10.5, 9.5, true, 0, 1, false)   -- NW Archive
    OPS.addBench(self, 43.5, 19.5, true, FLOOR_H, 2, false)
    OPS.addBench(self, 28.5, 6.2, true, FLOOR_H, 2, true)
    OPS.addBench(self, 10.5, 22.5, true, FLOOR_H, 2, false)
    OPS.addBench(self, 10.5, 10.0, true, FLOOR_H, 2, false)

    OPS.addDesk(self, 4.8, 12.2, true, 0, 1)
    OPS.addDesk(self, 31.8, 30.2, true, 0, 1)
    OPS.addDesk(self, 46.5, 25.2, false, 0, 1)
    OPS.addDesk(self, 26.5, 5.0, true, 0, 1)
    OPS.addShelf(self, 51.2, 22.0, false, 0, 1)
    OPS.addDesk(self, 50.8, 5.2, true, FLOOR_H, 2)
    OPS.addShelf(self, 5.2, 24.5, true, FLOOR_H, 2)
    OPS.addDesk(self, 13.5, 5.2, true, FLOOR_H, 2)
    OPS.addShelf(self, 32.5, 20.5, true, FLOOR_H, 2)
    OPS.addDesk(self, 49.5, 14.2, true, FLOOR_H, 2)
    OPS.addDesk(self, 32.5, 5.0, true, FLOOR_H, 2)
    OPS.addShelf(self, 24.0, 20.5, false, 0, 1)

    OPS.addItem(self, 1, "SCREWDRIVER",  v3(4.8,  0.86, 12.2),           0.07, 0.07, 0.34, 1)
    OPS.addItem(self, 2, "BOLT CUTTERS", v3(31.8, 0.86, 30.2),           0.34, 0.08, 0.14, 1)
    OPS.addItem(self, 3, "POWER FUSE",   v3(46.5, 0.89, 25.2),           0.11, 0.15, 0.11, 1)
    OPS.addItem(self, 4, "CROWBAR",      v3(50.8, FLOOR_H + 0.86, 5.2),  0.46, 0.07, 0.10, 2)
    OPS.addItem(self, 5, "SAFE KEY",     v3(20.96, FLOOR_H + 0.98, 10.72), 0.20, 0.06, 0.10, 2)
    OPS.addItem(self, 6, "MASTER KEY",   v3(5.0,  FLOOR_H + 0.52, 3.65), 0.24, 0.06, 0.12, 2)
    OPS.addItem(self, 7, "UTILITY KEY",  v3(5.2,  FLOOR_H + 1.19, 24.5), 0.22, 0.06, 0.11, 2)
    OPS.addItem(self, 8, "PIPE WRENCH",  v3(13.5, FLOOR_H + 0.86, 5.2),  0.42, 0.07, 0.12, 2)

    CoopMod.randomizeItems(self)
    CoopMod.buildLivedInBoxes(self)
    L3.build(self)

    for _, p in { {13.5, 19.5}, {25.5, 7.5}, {37.5, 19.5}, {49.5, 19.5} } do
        OPS.addBox(self, p[1], 0.09, p[2], 1.5, 0.02, 1.5, MAT.floor, 1, false, "", 1)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], 0, p[2]), kind = 0, armed = true, floor = 1 }
    end

    for _, p in { {19.5, 7.5}, {25.5, 25.5}, {37.5, 7.5}, {46.5, 19.5} } do
        OPS.addBox(self, p[1], 0.095, p[2], 1.15, 0.035, 0.42, MAT.door, 0, false, "", 1)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], 0, p[2]), kind = 1, armed = true, floor = 1 }
    end

    for _, p in { {43.5, 16.5}, {25.5, 19.5}, {10.5, 19.5} } do
        OPS.addBox(self, p[1], FLOOR_H + 0.05, p[2], 1.5, 0.02, 1.5, MAT.floor, 1, false, "", 2)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], FLOOR_H, p[2]), kind = 0, armed = true, floor = 2 }
    end

    for _, p in { {31.5, 25.5}, {25.5, 7.5}, {10.5, 16.5} } do
        OPS.addBox(self, p[1], FLOOR_H + 0.055, p[2], 1.15, 0.035, 0.42, MAT.door, 0, false, "", 2)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], FLOOR_H, p[2]), kind = 1, armed = true, floor = 2 }
    end
end

function CoopMod.bakeGridAndNav(self: any)
    RaidMod.ensureLockerClearance(self)
    local L3 = OPS.L3
    for i, b in self.boxes do
        local isHospDynDoor = string.sub(b.tag, 1, 9) == "hospDoor_"
        if b.collide or isHospDynDoor or b.tag == "hospSecDoor" or b.tag == "hospVaultDoor" or b.tag == "hospFrontExit" or string.sub(b.tag, 1, 8) == "hospGate" then
            local pad = if (isHospDynDoor or b.tag == "hospSecDoor") then 1.05 else 0
            for gx = math.floor((b.x - math.max(b.sx / 2, pad)) / 4), math.floor((b.x + math.max(b.sx / 2, pad)) / 4) do
                for gz = math.floor((b.z - math.max(b.sz / 2, pad)) / 4), math.floor((b.z + math.max(b.sz / 2, pad)) / 4) do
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

    local cfg = self.cfg
    local l3StartR = if cfg.coop then 11 else 9
    for r = 0, cfg.l3MaxR do
        for c = 0, 19 do
            if r < cfg.f1MapH and c < cfg.f1MapW and CoopMod.isOpenCell1(self, c, r) then
                local x, z = CoopMod.cellCenter(c, r)
                local blocked = false
                for _, b in self.boxes do
                    if b.collide and b.floor == 1 and OPS.pointInBox(x, z, b, 0.5) then blocked = true; break end
                end
                if not blocked then self.waypoints[#self.waypoints + 1] = v3(x, 0, z) end
            end
            if r < cfg.f1MapH and c < cfg.f1MapW and CoopMod.isOpenCell2(self, c, r) then
                local x, z = CoopMod.cellCenter(c, r)
                local blocked = false
                for _, b in self.boxes do
                    if b.collide and b.floor == 2 and OPS.pointInBox(x, z, b, 0.5) then blocked = true; break end
                end
                if not blocked then self.waypoints2[#self.waypoints2 + 1] = v3(x, FLOOR_H, z) end
            end
            if r >= l3StartR and r < cfg.l3MaxR and L3.isOpenCell(self, c, r) then
                local x, z = CoopMod.cellCenter(c, r)
                local blocked = false
                for _, b in self.boxes do
                    if b.collide and b.floor >= 2 and OPS.pointInBox(x, z, b, 0.5) then blocked = true; break end
                end
                if not blocked then self.waypoints3[#self.waypoints3 + 1] = v3(x, FLOOR_H, z) end
            end
        end
    end

    local function bakeStaticNavCell(fl: number, cx: number, cz: number): (boolean, number)
        local gate = 0
        for _, b in self.boxes do
            local matchFloor = (b.floor == 0) or (fl == 1 and b.floor == 1) or (fl >= 2 and b.floor >= 2)
            local isIntDoor = (b.tag == "intDoor")
            local isHospDoor = string.sub(b.tag, 1, 9) == "hospDoor_"
            if matchFloor and isHospDoor then
                local di = tonumber(string.sub(b.tag, 10))
                if di ~= nil and OPS.pointInBox(cx, cz, b, MON_R + 0.01) then
                    gate = 100 + di
                end
            elseif b.collide and matchFloor and not isIntDoor then
                local gid = GATE_TAG_ID[b.tag] or 0
                if gid == 0 then
                    if OPS.pointInBox(cx, cz, b, MON_R + 0.01) then
                        return true, 0
                    end
                elseif OPS.pointInBox(cx, cz, b, MON_R + 0.01) then
                    gate = gid
                end
            elseif not b.collide and matchFloor and (GATE_TAG_ID[b.tag] or 0) >= 11 then
                local gid = GATE_TAG_ID[b.tag]
                if OPS.pointInBox(cx, cz, b, MON_R + 0.01) then
                    gate = gid
                end
            end
        end
        return false, gate
    end
    for f = 0, 1 do
        for iz = 0, NAV_H - 1 do
            for ix = 0, NAV_W - 1 do
                local idx = f * NAV_CELLS + iz * NAV_W + ix + 1
                local cx, cz = ix * NAV_STEP, iz * NAV_STEP
                local mc, mr = math.floor(cx / CELL), math.floor(cz / CELL)
                local open: boolean = false
                if f == 0 then
                    open = mc < cfg.f1MapW and mr < cfg.f1MapH and (CoopMod.isOpenCell1(self, mc, mr) or (mc == cfg.stairCol and mr == cfg.stairDoorRow))
                else
                    if cfg.hospBaseR ~= nil and mr >= cfg.hospBaseR and mr <= cfg.hospBaseR + 23 then
                        open = mc >= 1 and mc <= 22
                    elseif mr >= l3StartR then
                        if not cfg.coop and mr == 35 and mc >= 9 and mc <= 12 then
                            open = true
                        elseif cfg.coop and mr == 40 and mc >= 9 and mc <= 12 then
                            open = true
                        else
                            open = (L3.isOpenCell(self, mc, mr) :: boolean)
                        end
                    else
                        local onStair2 = if cfg.coop then (mc == 19 and mr >= 3 and mr <= 5) else (mc == 15 and (mr == 5 or mr == 6))
                        open = mc < cfg.f1MapW and (CoopMod.isOpenCell2(self, mc, mr) or onStair2)
                    end
                end
                if open then
                    local blk, gate = bakeStaticNavCell(f + 1, cx, cz)
                    self.navBlocked[idx] = blk
                    self.navGate[idx] = gate
                else
                    self.navBlocked[idx] = true
                    self.navGate[idx] = 0
                end
            end
        end
    end
end

function CoopMod.genRoomCode(): string
    local chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    local out = ""
    for _ = 1, 4 do
        local idx = math.random(1, #chars)
        out ..= string.sub(chars, idx, idx)
    end
    return out
end

function CoopMod.syncVisualsFromFlags(self: any)
    local MAT = OPS.MAT
    local cfg = self.cfg
    for i, br in self.breakers do
        if br.on then br.leverAnim = 1 end
        local ledTag = "brLed" .. tostring(i)
        for _, b in self.boxes do
            if b.tag == ledTag then b.flag = if br.on then 1 else 0 end
        end
    end
    local function setDoorOpen(tag: string, open: boolean, rx: number, ry: number, rz: number, sx: number, sy: number, sz: number)
        for _, b in self.boxes do
            if b.tag == tag then
                if open then
                    b.sx, b.sy, b.sz = 0.01, 0.01, 0.01
                    if tag ~= "door" and tag ~= "escapeDoor" then b.collide = false end
                else
                    b.x, b.y, b.z = rx, ry, rz
                    b.sx, b.sy, b.sz = sx, sy, sz
                    b.collide = true
                end
            end
        end
    end
    setDoorOpen("door", self.doorOpen, cfg.doorPos.x, cfg.doorPos.y, cfg.doorPos.z, 0.15, 2.6, 3.0)
    setDoorOpen("escapeDoor", self.puz.escapeOpen, cfg.escapePos.x, cfg.escapePos.y, cfg.escapePos.z, 3.0, 2.6, 0.16)
    setDoorOpen("wsDoor", self.puz.workshopUnlocked, cfg.wsDoorPos.x, cfg.wsDoorPos.y, cfg.wsDoorPos.z, 3.0, 2.6, 0.16)
    setDoorOpen("safeDoor", self.puz.safeOpen, cfg.safePos.x, cfg.safePos.y, cfg.safePos.z, 0.96, 1.04, 0.08)
    setDoorOpen("l3UtilityDoor", self.puz.l3UtilityOpen, cfg.l3UtilityPos.x, cfg.l3UtilityPos.y, cfg.l3UtilityPos.z, 0.18, 2.6, 3.0)
    setDoorOpen("l3CageDoor", self.puz.l3CageOpen, cfg.l3CagePos.x, cfg.l3CagePos.y, cfg.l3CagePos.z, 3.0, 2.6, 0.18)
    setDoorOpen("l3VentDoor", self.puz.l3VentOpen, cfg.l3VentPos.x, cfg.l3VentPos.y, cfg.l3VentPos.z, 0.18, 2.6, 3.0)
    setDoorOpen("l3HatchDoor", self.puz.l3HatchOpen, cfg.l3HatchPos.x, cfg.l3HatchPos.y, cfg.l3HatchPos.z, 0.18, 2.6, 3.0)
    setDoorOpen("l3ExitDoor", self.puz.l3ExitOpen, cfg.l3ExitPos.x, cfg.l3ExitPos.y, cfg.l3ExitPos.z, 3.0, 2.6, 0.18)
    self.fuseScrewMask = if self.puz.fuseCoverOpen then 0 elseif self.fuseScrewMask == 0 then 15 else self.fuseScrewMask
    self.ventScrewMask = if self.puz.l3VentOpen then 0 elseif self.ventScrewMask == 0 then 15 else self.ventScrewMask
    for _, b in self.boxes do
        if b.tag == "fuseCover" then
            if self.puz.fuseCoverOpen then b.sx, b.sy, b.sz = 0.01, 0.01, 0.01
            else b.x, b.y, b.z = cfg.fuseBoxPos.x, cfg.fuseBoxPos.y, cfg.fuseWallZ - 0.24; b.sx, b.sy, b.sz = 0.52, 0.68, 0.06 end
        elseif b.tag == "fuseCore" then
            if self.puz.fuseInserted then b.x, b.y, b.z = cfg.fuseCorePos.x, cfg.fuseCorePos.y, cfg.fuseCorePos.z; b.sx, b.sy, b.sz = 0.14, 0.22, 0.10
            else b.y = -10.0 end
        elseif b.tag == "escapeSign" then
            b.flag = if self.puz.fuseInserted then 3 else 2
        elseif b.tag == "escapeChain" then
            if self.puz.escapeChainCut then b.sx, b.sy, b.sz = 0.01, 0.01, 0.01
            else b.sx = if b.mat == MAT.frame then 2.75 else 0.20; b.sy = if b.mat == MAT.frame then 0.10 else 0.26; b.sz = if b.mat == MAT.frame then 0.10 else 0.12 end
        elseif b.tag == "escapePlank" then
            if self.puz.escapePlanksRemoved then b.sx, b.sy, b.sz = 0.01, 0.01, 0.01 else b.sx, b.sy, b.sz = 2.84, 0.20, 0.08 end
        elseif b.tag == "escapeDeadbolt" then
            if self.puz.deadboltUnlocked then b.sx, b.sy, b.sz = 0.01, 0.01, 0.01 else b.sx, b.sy, b.sz = 0.28, 0.28, 0.12 end
        elseif b.tag == "wsChain" then
            if self.puz.workshopUnlocked then b.sx, b.sy, b.sz = 0.01, 0.01, 0.01
            else b.sx = if b.mat == MAT.frame then 2.75 else 0.20; b.sy = if b.mat == MAT.frame then 0.10 else 0.26; b.sz = if b.mat == MAT.frame then 0.28 else 0.10 end
        elseif b.tag == "closetPlank" then
            if self.puz.closetOpen then b.sx, b.sy, b.sz = 0.01, 0.01, 0.01; b.collide = false
            else b.sx, b.sy, b.sz = 0.07, 0.28, 1.32; b.collide = true end
        elseif b.tag == "l3ExitSign" then
            b.flag = if self.keycardsHeld >= cfg.keycardGoal then 3 else 2
        elseif string.sub(b.tag, 1, 9) == "l3ExitLed" then
            local kIdx = tonumber(string.sub(b.tag, 10)) or 99
            b.flag = if kIdx <= self.keycardsHeld then 1 else 0
        end
    end
    for _, it in self.items do
        local bx = self.boxes[it.boxIdx]
        if bx ~= nil then
            if it.heldBy == 0 then
                bx.x, bx.y, bx.z = it.pos.x, it.pos.y, it.pos.z
                bx.sx, bx.sy, bx.sz = it.sx, it.sy, it.sz
                bx.floor = OPS.floorForY(it.pos.y)
            else
                bx.x, bx.y, bx.z = 0, -10, 0
                bx.sx, bx.sy, bx.sz = 0.01, 0.01, 0.01
            end
        end
    end
end

function CoopMod.encodePuzMask(p: any): number
    local m = 0
    local flags = {
        p.fuseCoverOpen, p.fuseInserted, p.workshopUnlocked, p.closetOpen, p.safeOpen,
        p.escapeChainCut, p.escapePlanksRemoved, p.deadboltUnlocked, p.escapeOpen,
        p.l3VentOpen, p.l3CageOpen, p.l3UtilityOpen, p.l3HatchOpen, p.l3ExitOpen,
        p.swStairDone, p.swEscapeDone, p.safeCodeOk,
    }
    for i, f in flags do
        if f then m += bit32.lshift(1, i - 1) end
    end
    return m
end

local function bitFlag(m: number, k: number): boolean
    return bit32.btest(m, bit32.lshift(1, k))
end

function CoopMod.decodePuzMask(p: any, m: number)
    p.fuseCoverOpen = bitFlag(m, 0)
    p.fuseInserted = bitFlag(m, 1)
    p.workshopUnlocked = bitFlag(m, 2)
    p.closetOpen = bitFlag(m, 3)
    p.safeOpen = bitFlag(m, 4)
    p.escapeChainCut = bitFlag(m, 5)
    p.escapePlanksRemoved = bitFlag(m, 6)
    p.deadboltUnlocked = bitFlag(m, 7)
    p.escapeOpen = bitFlag(m, 8)
    p.l3VentOpen = bitFlag(m, 9)
    p.l3CageOpen = bitFlag(m, 10)
    p.l3UtilityOpen = bitFlag(m, 11)
    p.l3HatchOpen = bitFlag(m, 12)
    p.l3ExitOpen = bitFlag(m, 13)
    p.swStairDone = bitFlag(m, 14)
    p.swEscapeDone = bitFlag(m, 15)
    p.safeCodeOk = bitFlag(m, 16)
end

local function b2i(v: any): number
    return if v then 1 else 0
end

function CoopMod.sendHostSnapshot(self: any)
    if self.vmNetOut == nil or self.vmNetSeqOut == nil then return end
    local L3 = OPS.L3
    local brMask = 0
    for i, br in self.breakers do if br.on then brMask += bit32.lshift(1, i - 1) end end
    local intMask = 0
    for i, dr in self.intDoors do if dr.open then intMask += bit32.lshift(1, i - 1) end end
    local kcMask = 0
    for i, kc in self.keycards do if kc.taken then kcMask += bit32.lshift(1, i - 1) end end
    local gpMask = 0
    for i, gp in self.glowPickups do if gp.taken then gpMask += bit32.lshift(1, i - 1) end end
    local puzMask = CoopMod.encodePuzMask(self.puz)
    local h1 = string.format("%d;%d;%d;%d;%d;%d;%d;%d;%d;%d;%d;%d",
        self.phase :: number, self.checkpointLevel :: number, b2i(self.cpDoorOpen),
        brMask, b2i(self.doorUnlocked), b2i(self.doorOpen),
        puzMask, intMask, kcMask, gpMask, self.keycardsHeld :: number, self.glowSticks :: number)
    local h2 = string.format("%d;%d;%d;%d;%d;%d;%d;%d",
        b2i(self.puz.swStairDone or OPS.isSwitchActive(self, self.swStair[1])),
        b2i(self.puz.swStairDone or OPS.isSwitchActive(self, self.swStair[2])),
        b2i(self.puz.swEscapeDone or OPS.isSwitchActive(self, self.swEscape[1])),
        b2i(self.puz.swEscapeDone or OPS.isSwitchActive(self, self.swEscape[2])),
        b2i(self.puz.l3ExitOpen or OPS.isSwitchActive(self, self.swExit[1])),
        b2i(self.puz.l3ExitOpen or OPS.isSwitchActive(self, self.swExit[2])),
        self.killerIdx :: number, self.deathVictim :: number)
    local h3 = string.format("%.2f;%.2f;%.2f;%.3f;%.3f;%d;%d;%d;%d;%.2f;%.2f;%.2f;%d;%d;%d;%.2f;%d;%s;%d;%d;%.1f;%d;%d",
        self.pos.x :: number, self.pos.y :: number, self.pos.z :: number, self.yaw :: number, self.pitch :: number,
        b2i(self.flashOn), b2i(self.glowHolding),
        b2i(self.hidden), self.hiddenSlot :: number, self.walkBobAmp :: number, L3.playerWalkT :: number,
        self.time :: number, self.partner.heldItem :: number, b2i(self.nightmare),
        b2i(self.downed), (self.downT or 0) :: number,
        math.floor(CoopMod.skinId or 1), safePlayerName(CoopMod.playerName, "HOST"),
        math.floor(self.runSeed or 1), math.floor(self.modMask or 0),
        (self.runElapsed or 0) :: number, math.floor(self.runWipes or 0),
        math.clamp(math.floor(self.mapPreset or 1), 1, 3))
    local head = h1 .. ";" .. h2 .. ";" .. h3
    local itParts: { string } = {}
    for _, it in self.items do
        itParts[#itParts + 1] = string.format("%d:%.2f:%.2f:%.2f", it.heldBy :: number, it.pos.x :: number, it.pos.y :: number, it.pos.z :: number)
    end
    local monParts: { string } = {}
    for _, m in self.monsters do
        local ms = CoopMod.getSurf(m.id)
        monParts[#monParts + 1] = string.format("%.2f,%.2f,%.2f,%.3f,%d,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%d,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%d",
            m.pos.x :: number, m.pos.y :: number, m.pos.z :: number, m.headYaw :: number, m.state :: number,
            m.animCrawl :: number, m.runTime :: number, m.crawlTime :: number, m.stateT :: number,
            m.target.x :: number, m.target.y :: number, m.target.z :: number,
            ms.mode :: number, ms.nx :: number, ms.ny :: number, ms.nz :: number,
            ms.fx :: number, ms.fy :: number, ms.fz :: number, b2i(m.underPeek))
    end
    local glParts: { string } = {}
    for _, lg in self.liveGlows do
        glParts[#glParts + 1] = string.format("%.2f,%.2f,%.2f,%.2f,%.2f,%.1f", lg.pos.x :: number, lg.pos.y :: number, lg.pos.z :: number, lg.rot.x :: number, lg.rot.y :: number, lg.life :: number)
    end
    local sfxStr = string.format("%d,%s,%.1f,%.1f,%.1f,%.0f,%.2f", self.txSfxSeq :: number, self.txSfxName :: string, self.txSfxX :: number, self.txSfxY :: number, self.txSfxZ :: number, self.txSfxRad :: number, self.txSfxVol :: number)
    local guestParts: { string } = {}
    for pid = 2, MAX_PLAYERS do
        local gp = CoopMod.getPartner(self, pid)
        if gp.connected then
            guestParts[#guestParts + 1] = string.format("%d,%.2f,%.2f,%.2f,%.3f,%.3f,%d,%d,%d,%d,%.2f,%.2f,%d,%d,%.2f,%d,%s",
                pid, gp.pos.x :: number, gp.pos.y :: number, gp.pos.z :: number,
                gp.yaw :: number, gp.pitch :: number,
                b2i(gp.flashOn), b2i(gp.glowHolding), b2i(gp.hidden), gp.hiddenSlot :: number,
                gp.walkAmp :: number, gp.walkT :: number, gp.heldItem :: number,
                b2i(gp.downed), (gp.downT or 0) :: number,
                math.floor(gp.skinId or 1), safePlayerName(gp.name, "P" .. tostring(pid)))
        end
    end
    local sumStr = ""
    if self.phase == OPS.PHASE.won or self.phase == OPS.PHASE.dead then
        local sups = table.concat(self.summarySuperlatives or {}, "^")
        sumStr = table.concat({ self.summaryGrade or "", self.summaryMode or "", self.summaryMods or "", sups }, "#")
    end
    local r = self.raid
    local raidStr = ""
    if r ~= nil then
        raidStr = string.format("%d;%d;%d;%d;%d;%.2f;%.2f;%.2f;%s;%.1f",
            r.step or 0, r.len or 2,
            (r.seq and r.seq[1]) or 1, (r.seq and r.seq[2]) or 2, (r.seq and r.seq[3]) or 3,
            r.stepT or 0, r.shiftT or 0, r.failT or 0, r.failWho or "", r.window or 5.0)
    end
    self.vmNetOut.value = table.concat({ "S", head, table.concat(itParts, ","), table.concat(monParts, "~"), table.concat(glParts, "~"), sfxStr, table.concat(guestParts, "~"), sumStr, raidStr, HospMod.encodeNet(self) }, "|")
    self.netSeqOut += 1
    self.vmNetSeqOut.value = self.netSeqOut
end

function CoopMod.sendGuestState(self: any)
    if self.vmNetOut == nil or self.vmNetSeqOut == nil then return end
    local L3 = OPS.L3
    local g1 = string.format("G;%.2f;%.2f;%.2f;%.3f;%.3f;%d;%d;%d;%d;%.2f;%.2f",
        self.pos.x :: number, self.pos.y :: number, self.pos.z :: number, self.yaw :: number, self.pitch :: number,
        b2i(self.flashOn), b2i(self.glowHolding),
        b2i(self.hidden), self.hiddenSlot :: number, self.walkBobAmp :: number, L3.playerWalkT :: number)
    local cfX: number = if self.hosp ~= nil and self.hosp.cureBeamFrom ~= nil then (self.hosp.cureBeamFrom.x or 0) else 0
    local cfY: number = if self.hosp ~= nil and self.hosp.cureBeamFrom ~= nil then (self.hosp.cureBeamFrom.y or 0) else 0
    local cfZ: number = if self.hosp ~= nil and self.hosp.cureBeamFrom ~= nil then (self.hosp.cureBeamFrom.z or 0) else 0
    local ctX: number = if self.hosp ~= nil and self.hosp.cureBeamTo ~= nil then (self.hosp.cureBeamTo.x or 0) else 0
    local ctY: number = if self.hosp ~= nil and self.hosp.cureBeamTo ~= nil then (self.hosp.cureBeamTo.y or 0) else 0
    local ctZ: number = if self.hosp ~= nil and self.hosp.cureBeamTo ~= nil then (self.hosp.cureBeamTo.z or 0) else 0
    local g2 = string.format("%d;%.2f;%d;%d;%d;%.2f;%.2f;%.2f;%d;%s;%d;%d;%d;%.2f;%.2f;%.2f;%.2f;%.2f;%.2f",
        b2i(self.sprinting), self.noiseLevel :: number,
        self.guestActSeq :: number, self.guestDropSeq :: number, self.guestThrowSeq :: number,
        self.guestThrowVel.x :: number, self.guestThrowVel.y :: number, self.guestThrowVel.z :: number,
        math.floor(CoopMod.skinId or 1), safePlayerName(CoopMod.playerName, "PLAYER"),
        math.floor(self.guestCodeSeq or 0), math.floor(CoopMod.pickupSeq or 0),
        math.floor(self.guestCureFireSeq or 0), cfX, cfY, cfZ, ctX, ctY, ctZ)
    self.vmNetOut.value = g1 .. ";" .. g2
    self.netSeqOut += 1
    self.vmNetSeqOut.value = self.netSeqOut
end

local function applyHostSnapshotTail(self: any, sec: { string }, startedPlay: boolean, newPhase: number, prevPhase: number)
    local PHASE = OPS.PHASE
    local L3 = OPS.L3
    local mList = string.split(sec[4], "~")
    for i, mStr in mList do
        local m = self.monsters[i]
        if m ~= nil then
            local mp = string.split(mStr, ",")
            if #mp >= 8 then
                local tx = tonumber(mp[1]) or m.pos.x
                local ty = tonumber(mp[2]) or m.pos.y
                local tz = tonumber(mp[3]) or m.pos.z
                local tyaw = tonumber(mp[4]) or m.headYaw
                local newState = math.floor(tonumber(mp[5]) or m.state)
                local stateChanged = newState ~= m.state or startedPlay
                local jumpDist = OPS.dist2(m.pos.x, m.pos.z, tx, tz) + math.abs(m.pos.y - ty)
                local gt = CoopMod.getGuestNet(m.id)
                gt.x, gt.y, gt.z, gt.yaw, gt.ok = tx, ty, tz, tyaw, true
                if startedPlay or jumpDist > 3.5 then
                    m.pos.x, m.pos.y, m.pos.z = tx, ty, tz
                    m.headYaw = tyaw
                end
                m.state = newState
                local netCrawl = tonumber(mp[6]) or m.animCrawl
                local netRunT = tonumber(mp[7]) or m.runTime
                local netCrawlT = tonumber(mp[8]) or m.crawlTime
                local netStateT = tonumber(mp[9]) or m.stateT
                if stateChanged then
                    m.animCrawl = netCrawl
                    m.runTime = netRunT
                    m.crawlTime = netCrawlT
                    m.stateT = netStateT
                else
                    if math.abs(netCrawl - m.animCrawl) > 0.25 then m.animCrawl = netCrawl end
                    if math.abs(netRunT - m.runTime) > 0.22 then m.runTime = netRunT end
                    if math.abs(netCrawlT - m.crawlTime) > 0.22 then m.crawlTime = netCrawlT end
                    if math.abs(netStateT - m.stateT) > 0.22 then m.stateT = netStateT end
                end
                if #mp >= 12 then
                    m.target.x = tonumber(mp[10]) or m.target.x
                    m.target.y = tonumber(mp[11]) or m.target.y
                    m.target.z = tonumber(mp[12]) or m.target.z
                end
                if #mp >= 19 then
                    local ms = CoopMod.getSurf(m.id)
                    ms.mode = math.floor(tonumber(mp[13]) or 0)
                    ms.nx = tonumber(mp[14]) or 0
                    ms.ny = tonumber(mp[15]) or 1
                    ms.nz = tonumber(mp[16]) or 0
                    ms.fx = tonumber(mp[17]) or 0
                    ms.fy = tonumber(mp[18]) or 0
                    ms.fz = tonumber(mp[19]) or 1
                end
                if #mp >= 20 then
                    m.underPeek = tonumber(mp[20]) == 1
                end
            end
        end
    end
    local bIdx, bD = 1, math.huge
    for i, m in self.monsters do
        if m.pos.y > -5.0 then
            local d = OPS.dist2(m.pos.x, m.pos.z, self.pos.x, self.pos.z) + math.abs(m.pos.y - self.pos.y) * 1.6
            if d < bD then bD = d; bIdx = i end
        end
    end
    if self.monsters[bIdx] ~= nil then
        L3.syncActiveMonster(self, self.monsters[bIdx])
    end

    local newGlows: { any } = {}
    if sec[5] ~= "" then
        for _, gStr in string.split(sec[5], "~") do
            local gp = string.split(gStr, ",")
            if #gp >= 6 then
                newGlows[#newGlows + 1] = {
                    pos = v3(tonumber(gp[1]) or 0, tonumber(gp[2]) or 0, tonumber(gp[3]) or 0),
                    vel = v3(0, 0, 0),
                    rot = v3(tonumber(gp[4]) or 0, tonumber(gp[5]) or 0, 0),
                    spin = v3(0, 0, 0),
                    life = tonumber(gp[6]) or 1, maxLife = 20.0, bounced = true,
                }
            end
        end
    end
    self.liveGlows = newGlows

    local sp = string.split(sec[6], ",")
    if #sp >= 7 then
        local sSeq = math.floor(tonumber(sp[1]) or 0)
        if sSeq ~= self.lastSfxSeq then
            self.lastSfxSeq = sSeq
            local sNm = sp[2]
            if sNm ~= "" then
                OPS.sfxAt(self, sNm, tonumber(sp[3]) or 0, tonumber(sp[5]) or 0, tonumber(sp[6]) or 12, tonumber(sp[7]) or 0.5, tonumber(sp[4]) or 0)
            end
        end
    end

    CoopMod.syncVisualsFromFlags(self)
    if #sec >= 10 then
        HospMod.applyNet(self, sec[10])
    end
    if startedPlay then
        self.phase = PHASE.play
    elseif newPhase == PHASE.dead and prevPhase ~= PHASE.dead then
        self.phase = PHASE.dead
        self.deadT = 0
        if self.deathVictim == CoopMod.myId(self) then
            local km = self.monsters[self.killerIdx] or self.monsters[1]
            if km ~= nil then OPS.alignLocalDeathCam(self, km.pos) end
        end
        OPS.stopAll(self)
    else
        self.phase = newPhase
    end
end

function CoopMod.applyIncoming(self: any, raw: string)
    if raw == "" then return end
    if string.find(raw, "\n", 1, true) ~= nil then
        for _, part in string.split(raw, "\n") do
            if part ~= "" then
                CoopMod.applyIncoming(self, part)
            end
        end
        return
    end
    local PHASE = OPS.PHASE
    local tag = string.sub(raw, 1, 2)
    local p3 = string.sub(raw, 1, 3)
    local p4 = string.sub(raw, 1, 4)
    local p7 = string.sub(raw, 1, 8)
    if p7 == "LANINFO|" then
        local info = string.sub(raw, 9)
        if info == "STEAM" then
            CoopMod.steamMode = true
        end
        CoopMod.lanUrl = info
        return
    elseif string.sub(raw, 1, 10) == "STEAMJOIN|" then
        local code = string.sub(raw, 11)
        self.phase = PHASE.menu
        self.menuSub = "main"
        self.lobbySub = "join"
        self.coopMode = true
        self.netRole = "guest"
        self.joinInput = code
        self.netRoom = code
        self.menuHoverId = ""
        CoopMod.steamMode = true
        CoopMod.lanMode = true
        return
    elseif p7 == "LANLIST|" then
        local body = string.sub(raw, 9)
        local list: { { code: string, name: string, players: number, map: number } } = {}
        if body ~= "" then
            for _, row in string.split(body, "~") do
                local f = string.split(row, ",")
                if #f >= 4 and f[1] ~= "" then
                    list[#list + 1] = {
                        code = f[1],
                        name = f[2],
                        players = math.clamp(math.floor(tonumber(f[3]) or 1), 1, 4),
                        map = math.clamp(math.floor(tonumber(f[4]) or 1), 1, 3),
                    }
                end
            end
        end
        CoopMod.lanLobbies = list
        return
    end
    local p5 = string.sub(raw, 1, 5)
    if p5 == "PREF;" then
        local pf = string.split(raw, ";")
        CoopMod.setLocalProfile(self, tonumber(pf[2]) or 1, pf[3] or "")
        return
    elseif p3 == "ID;" and self.netRole == "guest" then
        local sid = math.floor(tonumber(string.sub(raw, 4)) or 2)
        if sid >= 2 and sid <= MAX_PLAYERS then
            CoopMod.myPlayerId = sid
        end
        return
    elseif p4 == "CNT;" and self.netRole == "host" then
        CoopMod.connectedGuests = math.max(0, math.floor(tonumber(string.sub(raw, 5)) or 0))
        return
    elseif p5 == "LEFT;" and self.netRole == "host" then
        local slot = math.floor(tonumber(string.sub(raw, 6)) or 0)
        if slot >= 2 and slot <= MAX_PLAYERS then
            local p = CoopMod.getPartner(self, slot)
            if p.heldItem > 0 then
                OPS.dropItemFor(self, slot, p.pos.x, p.pos.y, p.pos.z, p.yaw, true)
            end
            for _, cl in self.closets do
                if cl.occupiedBy == slot then cl.occupiedBy = 0 end
            end
            p.connected = false
            p.hidden = false
            p.hiddenSlot = -1
            p.flashOn = false
            p.glowHolding = false
            p.downed = false
            p.downT = 0
            p.reviveGraceT = 0
            if self.phase == PHASE.play and CoopMod.countAlivePlayers(self) == 0 then
                OPS.triggerDeath(self, 1, 1)
            end
        end
        return
    end
    local semiPos = string.find(raw, ";", 1, true)
    local guestSlot = 0
    if tag == "G;" then
        guestSlot = 2
    elseif string.sub(raw, 1, 1) == "G" and semiPos ~= nil and semiPos >= 3 and semiPos <= 4 then
        local parsed = math.floor(tonumber(string.sub(raw, 2, semiPos - 1)) or 0)
        if parsed >= 2 and parsed <= MAX_PLAYERS then
            guestSlot = parsed
        end
    end
    if guestSlot > 0 and self.netRole == "host" then
        local f = string.split(raw, ";")
        if #f < 20 then return end
        local gp = CoopMod.getPartner(self, guestSlot)
        gp.connected = true
        if #f >= 21 then
            gp.skinId = math.clamp(math.floor(tonumber(f[21]) or gp.skinId or 1), 1, 5)
        end
        if #f >= 22 then
            gp.name = safePlayerName(f[22], "P" .. tostring(guestSlot))
        end
        if gp.downed then
            gp.yaw = tonumber(f[5]) or gp.yaw
            gp.pitch = tonumber(f[6]) or gp.pitch
            gp.flashOn = false
            gp.glowHolding = false
            gp.hidden = false
            gp.hiddenSlot = -1
            gp.walkAmp = 0
            gp.lastActSeq = math.floor(tonumber(f[15]) or gp.lastActSeq)
            gp.lastDropSeq = math.floor(tonumber(f[16]) or gp.lastDropSeq)
            gp.lastThrowSeq = math.floor(tonumber(f[17]) or gp.lastThrowSeq)
            return
        end
        gp.pos.x = tonumber(f[2]) or gp.pos.x
        gp.pos.y = tonumber(f[3]) or gp.pos.y
        gp.pos.z = tonumber(f[4]) or gp.pos.z
        gp.yaw = tonumber(f[5]) or gp.yaw
        gp.pitch = tonumber(f[6]) or gp.pitch
        gp.flashOn = (tonumber(f[7]) or 0) > 0.5
        gp.glowHolding = (tonumber(f[8]) or 0) > 0.5
        local wasHidden = gp.hidden
        gp.hidden = (tonumber(f[9]) or 0) > 0.5
        gp.hiddenSlot = math.floor(tonumber(f[10]) or -1)
        gp.walkAmp = tonumber(f[11]) or 0
        local netWalkT = tonumber(f[12]) or 0
        if math.abs(netWalkT - gp.walkT) > 0.25 or gp.walkAmp <= 0.05 then
            gp.walkT = netWalkT
        end
        gp.sprinting = (tonumber(f[13]) or 0) > 0.5
        gp.noiseLevel = tonumber(f[14]) or 0
        if gp.noiseLevel > 0.52 and not gp.downed and gp.walkAmp <= 0.25 and (self.time - (gp.lastVoiceAt or -9)) >= 0.65 then
            gp.lastVoiceAt = self.time
            OPS.loudSound(self, gp.pos.x, gp.pos.z, if gp.hidden then 9.5 else 18.0, gp.pos.y)
        end
        for i, cl in self.closets do
            if gp.hidden and gp.hiddenSlot == i and (cl.occupiedBy == 0 or cl.occupiedBy == guestSlot) then
                cl.occupiedBy = guestSlot
            elseif cl.occupiedBy == guestSlot then
                cl.occupiedBy = 0
            end
        end
        if not wasHidden and gp.hidden and gp.hiddenSlot > 0 then
            local cl = self.closets[gp.hiddenSlot]
            local hx, hy, hz = gp.pos.x, gp.pos.y, gp.pos.z
            if cl ~= nil then
                local ex = if cl.kind == "bench" then cl.exitPos else cl.prompt
                hx, hy, hz = ex.x, cl.pos.y, ex.z
            end
            CoopMod.onPlayerEnteredHideSpot(self, gp.hiddenSlot, guestSlot, hx, hy, hz)
        end
        local aSeq = math.floor(tonumber(f[15]) or 0)
        if aSeq ~= gp.lastActSeq then
            gp.lastActSeq = aSeq
            OPS.interactPlayer(self, guestSlot, gp.pos.x, gp.pos.y, gp.pos.z, gp.yaw, true)
        end
        if #f >= 23 then
            local cSeq = math.floor(tonumber(f[23]) or 0)
            if cSeq ~= (gp.lastCodeSeq or 0) then
                gp.lastCodeSeq = cSeq
                if not self.puz.safeCodeOk then
                    self.puz.safeCodeOk = true
                    CoopMod.statBump(self, guestSlot, "tasks", 1)
                    OPS.playWorldSfx(self, "exitBuzzer", self.cfg.safePos.x, FLOOR_H, self.cfg.safePos.z, 22, 0.45)
                end
            end
        end
        local dSeq = math.floor(tonumber(f[16]) or 0)
        if dSeq ~= gp.lastDropSeq then
            gp.lastDropSeq = dSeq
            OPS.dropItemFor(self, guestSlot, gp.pos.x, gp.pos.y, gp.pos.z, gp.yaw, false)
        end
        local tSeq = math.floor(tonumber(f[17]) or 0)
        if tSeq ~= gp.lastThrowSeq then
            gp.lastThrowSeq = tSeq
            if self.glowSticks > 0 or LobbyMod.isActive(self) then
                if self.glowSticks > 0 then self.glowSticks -= 1 end
                local fwd, right, up = OPS.camBasis(gp.yaw, gp.pitch)
                local sp = v3(gp.pos.x + fwd.x * 0.44 - right.x * 0.14 - up.x * 0.08,
                    gp.pos.y + 1.56 + fwd.y * 0.44 - right.y * 0.14 - up.y * 0.08,
                    gp.pos.z + fwd.z * 0.44 - right.z * 0.14 - up.z * 0.08)
                OPS.spawnGlowstick(self, sp, tonumber(f[18]) or 0, tonumber(f[19]) or 3, tonumber(f[20]) or 0, gp.yaw)
            end
        end
        if #f >= 24 then
            local pSeq = math.floor(tonumber(f[24]) or 0)
            if pSeq ~= (gp.lastPickupSeq or 0) then
                gp.lastPickupSeq = pSeq
                CoopMod.pickupFor(self, guestSlot, gp.pos.x, gp.pos.y, gp.pos.z, gp.yaw, true)
            end
        end
        if #f >= 31 then
            local cfSeq = math.floor(tonumber(f[25]) or 0)
            if cfSeq ~= (gp.lastCureFireSeq or 0) then
                gp.lastCureFireSeq = cfSeq
                local fx, fy, fz = tonumber(f[26]) or 0, tonumber(f[27]) or 0, tonumber(f[28]) or 0
                local tx, ty, tz = tonumber(f[29]) or 0, tonumber(f[30]) or 0, tonumber(f[31]) or 0
                local dx, dy, dz = tx - fx, ty - fy, tz - fz
                local ln = math.sqrt(dx * dx + dy * dy + dz * dz)
                if ln > 0.1 then
                    HospMod.applyDartRay(self, fx, fy, fz, dx / ln, dy / ln, dz / ln, math.min(24.0, ln + 0.5))
                end
            end
        end
    elseif tag == "S|" and self.netRole == "guest" then
        local sec = string.split(raw, "|")
        if #sec < 6 then return end
        local h = string.split(sec[2], ";")
        if #h < 33 then return end
        local netPreset = if #h >= 43 then math.clamp(math.floor(tonumber(h[43]) or 1), 1, 3) else (self.mapPreset or 1)
        local newPhase = math.floor(tonumber(h[1]) or PHASE.menu)
        local prevPhase = self.phase
        self.checkpointLevel = math.floor(tonumber(h[2]) or 1)
        self.cpDoorOpen = (tonumber(h[3]) or 0) > 0.5
        local startedPlay = newPhase == PHASE.play and (prevPhase == PHASE.menu or prevPhase == PHASE.dead or prevPhase == PHASE.won)
        if newPhase == PHASE.menu and LobbyMod.isActive(self) then
            self.mapPreset = netPreset
            self.coopMode = true
            LobbyMod.ensureEntered(self)
        elseif not startedPlay and (not self.coopMode or netPreset ~= (self.builtMapPreset or 1)) then
            self.mapPreset = netPreset
            self.coopMode = true
            OPS.rebuildMaze(self, true)
        else
            self.mapPreset = netPreset
            self.coopMode = true
        end
        if startedPlay then
            LobbyMod.leaveLobby(self)
            OPS.resetGame(self, prevPhase == PHASE.dead)
        end
        local brMask = math.floor(tonumber(h[4]) or 0)
        local brCount = 0
        for i, br in self.breakers do
            br.on = bit32.btest(brMask, bit32.lshift(1, i - 1))
            if br.on then brCount += 1 end
        end
        self.breakersOn = brCount
        local wasSignOn = self.signOn
        self.doorUnlocked = (tonumber(h[5]) or 0) > 0.5
        if newPhase == PHASE.menu and LobbyMod.isActive(self) then
            self.signOn = LobbyMod.lightsOn
        else
            self.signOn = self.doorUnlocked
        end
        if not wasSignOn and self.signOn and self.breakersOn >= self.cfg.breakerGoal then
            self.powerSurgeT = 2.0
            self.netWarnText = "POWER SURGE — LIGHTS ON (FREEZE OR HIDE!)"
            self.netWarnT = 4.0
        end
        self.doorOpen = (tonumber(h[6]) or 0) > 0.5
        CoopMod.decodePuzMask(self.puz, math.floor(tonumber(h[7]) or 0))
        local intMask = math.floor(tonumber(h[8]) or 0)
        for i, dr in self.intDoors do
            local op = bit32.btest(intMask, bit32.lshift(1, i - 1))
            if dr.open ~= op then OPS.toggleIntDoor(self, dr, op, true) end
        end
        local kcMask = math.floor(tonumber(h[9]) or 0)
        for i, kc in self.keycards do kc.taken = bit32.btest(kcMask, bit32.lshift(1, i - 1)) end
        local gpMask = math.floor(tonumber(h[10]) or 0)
        for i, gp in self.glowPickups do gp.taken = bit32.btest(gpMask, bit32.lshift(1, i - 1)) end
        self.keycardsHeld = math.floor(tonumber(h[11]) or 0)
        if newPhase ~= PHASE.menu or not LobbyMod.isActive(self) then
            self.glowSticks = math.floor(tonumber(h[12]) or 0)
        end
        self.swStair[1] = if (tonumber(h[13]) or 0) > 0.5 then self.time else 0
        self.swStair[2] = if (tonumber(h[14]) or 0) > 0.5 then self.time else 0
        self.swEscape[1] = if (tonumber(h[15]) or 0) > 0.5 then self.time else 0
        self.swEscape[2] = if (tonumber(h[16]) or 0) > 0.5 then self.time else 0
        self.swExit[1] = if (tonumber(h[17]) or 0) > 0.5 then self.time else 0
        self.swExit[2] = if (tonumber(h[18]) or 0) > 0.5 then self.time else 0
        self.killerIdx = math.floor(tonumber(h[19]) or 1)
        self.deathVictim = math.floor(tonumber(h[20]) or 0)

        local myId = CoopMod.myId(self)
        local pHost = CoopMod.getPartner(self, 1)
        pHost.connected = true
        pHost.pos.x = tonumber(h[21]) or pHost.pos.x
        pHost.pos.y = tonumber(h[22]) or pHost.pos.y
        pHost.pos.z = tonumber(h[23]) or pHost.pos.z
        pHost.yaw = tonumber(h[24]) or pHost.yaw
        pHost.pitch = tonumber(h[25]) or pHost.pitch
        pHost.flashOn = (tonumber(h[26]) or 0) > 0.5
        pHost.glowHolding = (tonumber(h[27]) or 0) > 0.5
        pHost.hidden = (tonumber(h[28]) or 0) > 0.5
        pHost.hiddenSlot = math.floor(tonumber(h[29]) or -1)
        pHost.walkAmp = tonumber(h[30]) or 0
        local netWalkT = tonumber(h[31]) or 0
        if startedPlay or math.abs(netWalkT - pHost.walkT) > 0.25 or pHost.walkAmp <= 0.05 then
            pHost.walkT = netWalkT
        end
        if #h >= 34 then
            self.nightmare = (tonumber(h[34]) or 0) > 0.5
        end
        if #h >= 36 then
            local hostDown = (tonumber(h[35]) or 0) > 0.5
            local hostDownT = tonumber(h[36]) or 0
            if not pHost.downed and hostDown then
                pHost.downT = hostDownT
            elseif not hostDown then
                pHost.downT = 0
            elseif math.abs(hostDownT - (pHost.downT or 0)) > 0.35 then
                pHost.downT = hostDownT
            end
            pHost.downed = hostDown
            if pHost.downed then
                pHost.flashOn = false
                pHost.glowHolding = false
                pHost.hidden = false
                pHost.hiddenSlot = -1
            end
        end
        if #h >= 37 then
            pHost.skinId = math.clamp(math.floor(tonumber(h[37]) or pHost.skinId or 1), 1, 5)
        end
        if #h >= 38 then
            pHost.name = safePlayerName(h[38], "HOST")
        end
        if #h >= 42 then
            local seedVal = math.floor(tonumber(h[39]) or self.runSeed or 1)
            local modVal = math.floor(tonumber(h[40]) or 0)
            self.runElapsed = tonumber(h[41]) or self.runElapsed or 0
            self.runWipes = math.floor(tonumber(h[42]) or self.runWipes or 0)
            if seedVal ~= self.runSeed then
                self.runSeed = seedVal
                CoopMod.randomizeItems(self)
                CoopMod.refreshNotesAndCode(self)
            end
            self.modMask = modVal
        end
        if #sec >= 9 and sec[9] ~= "" then
            local rp = string.split(sec[9], ";")
            if #rp >= 10 then
                if self.raid == nil then CoopMod.initRaidState(self) end
                local r = self.raid
                r.step = math.floor(tonumber(rp[1]) or 0)
                r.len = math.floor(tonumber(rp[2]) or 2)
                r.seq = { math.floor(tonumber(rp[3]) or 1), math.floor(tonumber(rp[4]) or 2), math.floor(tonumber(rp[5]) or 3) }
                r.stepT = tonumber(rp[6]) or 0
                r.shiftT = tonumber(rp[7]) or 0
                r.failT = tonumber(rp[8]) or 0
                r.failWho = rp[9] or ""
                r.window = tonumber(rp[10]) or 5.0
            end
            RaidMod.syncMonitorDisplay(self)
        end
        if #sec >= 8 and sec[8] ~= "" then
            local sp = string.split(sec[8], "#")
            if #sp >= 4 then
                self.summaryGrade = sp[1] or ""
                self.summaryMode = sp[2] or ""
                self.summaryMods = sp[3] or ""
                if sp[4] ~= "" then
                    self.summarySuperlatives = string.split(sp[4], "^")
                else
                    self.summarySuperlatives = {}
                end
            end
        end
        for pid = 2, MAX_PLAYERS do
            if pid ~= myId then
                CoopMod.getPartner(self, pid).connected = false
            end
        end
        if #sec >= 7 and sec[7] ~= "" then
            for _, gStr in string.split(sec[7], "~") do
                local gp = string.split(gStr, ",")
                if #gp >= 13 then
                    local pid = math.floor(tonumber(gp[1]) or 0)
                    if pid == myId then
                        if #gp >= 15 and not startedPlay then
                            local myDown = (tonumber(gp[14]) or 0) > 0.5
                            local myDownT = tonumber(gp[15]) or 0
                            if not self.downed and myDown then
                                OPS.onLocalDowned(self, myDownT)
                            elseif self.downed and not myDown and newPhase == PHASE.play then
                                OPS.onLocalRevived(self)
                            end
                        end
                    elseif pid >= 2 and pid <= MAX_PLAYERS then
                        local rp = CoopMod.getPartner(self, pid)
                        rp.connected = true
                        rp.pos.x = tonumber(gp[2]) or rp.pos.x
                        rp.pos.y = tonumber(gp[3]) or rp.pos.y
                        rp.pos.z = tonumber(gp[4]) or rp.pos.z
                        rp.yaw = tonumber(gp[5]) or rp.yaw
                        rp.pitch = tonumber(gp[6]) or rp.pitch
                        rp.flashOn = (tonumber(gp[7]) or 0) > 0.5
                        rp.glowHolding = (tonumber(gp[8]) or 0) > 0.5
                        rp.hidden = (tonumber(gp[9]) or 0) > 0.5
                        rp.hiddenSlot = math.floor(tonumber(gp[10]) or -1)
                        rp.walkAmp = tonumber(gp[11]) or 0
                        local nwT = tonumber(gp[12]) or 0
                        if startedPlay or math.abs(nwT - rp.walkT) > 0.25 or rp.walkAmp <= 0.05 then
                            rp.walkT = nwT
                        end
                        if #gp >= 15 then
                            local rDown = (tonumber(gp[14]) or 0) > 0.5
                            local rDownT = tonumber(gp[15]) or 0
                            if not rp.downed and rDown then
                                rp.downT = rDownT
                            elseif not rDown then
                                rp.downT = 0
                            elseif math.abs(rDownT - (rp.downT or 0)) > 0.35 then
                                rp.downT = rDownT
                            end
                            rp.downed = rDown
                            if rp.downed then
                                rp.flashOn = false
                                rp.glowHolding = false
                                rp.hidden = false
                                rp.hiddenSlot = -1
                            end
                        end
                        if #gp >= 16 then
                            rp.skinId = math.clamp(math.floor(tonumber(gp[16]) or rp.skinId or 1), 1, 5)
                        end
                        if #gp >= 17 then
                            rp.name = safePlayerName(gp[17], "P" .. tostring(pid))
                        end
                    end
                end
            end
        end

        for i, cl in self.closets do
            local occ = if cl.occupiedBy == myId then myId else 0
            if occ == 0 then
                for pid = 1, MAX_PLAYERS do
                    if pid ~= myId then
                        local rp = CoopMod.getPartner(self, pid)
                        if rp.connected and rp.hidden and rp.hiddenSlot == i then
                            occ = pid
                            break
                        end
                    end
                end
            end
            cl.occupiedBy = occ
        end

        local itList = string.split(sec[3], ",")
        self.heldItem = 0
        for pid = 1, MAX_PLAYERS do
            CoopMod.getPartner(self, pid).heldItem = 0
        end
        for i, itStr in itList do
            local it = self.items[i]
            if it ~= nil then
                local ip = string.split(itStr, ":")
                if #ip >= 4 then
                    it.heldBy = math.floor(tonumber(ip[1]) or 0)
                    it.pos.x = tonumber(ip[2]) or it.pos.x
                    it.pos.y = tonumber(ip[3]) or it.pos.y
                    it.pos.z = tonumber(ip[4]) or it.pos.z
                    if it.heldBy == myId then
                        self.heldItem = it.id
                    elseif it.heldBy >= 1 and it.heldBy <= MAX_PLAYERS then
                        CoopMod.getPartner(self, it.heldBy).heldItem = it.id
                    end
                end
            end
        end
        if startedPlay then
            for pid = 1, MAX_PLAYERS do
                if pid ~= myId then
                    local rp = CoopMod.getPartner(self, pid)
                    if rp.connected then
                        rp.smoothPos.x, rp.smoothPos.y, rp.smoothPos.z = rp.pos.x, rp.pos.y, rp.pos.z
                        rp.smoothYaw = rp.yaw
                        rp.smoothPitch = rp.pitch
                        rp.flashRaise = if rp.flashOn or rp.glowHolding then 1 else 0
                        rp.itemRaise = if rp.heldItem > 0 then 1 else 0
                    end
                end
            end
        end

        applyHostSnapshotTail(self, sec, startedPlay, newPhase, prevPhase)
    end
end

function CoopMod.tickNet(self: any, dt: number)
    if self.vmNetStatus ~= nil then
        local st = self.vmNetStatus.value
        if st ~= self.netStatus then
            self.netStatus = st
            if st == "connected" and self.coopMode and self.netRole == "guest" then
                CoopMod.getPartner(self, 1).connected = true
                if self.phase == OPS.PHASE.menu and self.lobbySub == "join" then
                    LobbyMod.enter(self, true)
                end
            elseif st == "waiting" or st == "offline" then
                CoopMod.connectedGuests = 0
                for pid = 1, MAX_PLAYERS do
                    CoopMod.getPartner(self, pid).connected = false
                end
            end
        end
    end
    if self.vmNetSeqIn ~= nil and self.vmNetIn ~= nil then
        local sq = self.vmNetSeqIn.value
        if sq ~= self.netSeqIn then
            self.netSeqIn = sq
            CoopMod.applyIncoming(self, self.vmNetIn.value)
        end
    end
    local sendInterval = if CoopMod.netCount(self) > 10 then 0.062 else 0.045
    if self.netRole == "host" and self.netStatus == "connected" then
        self.netSendAcc += dt
        if self.netSendAcc >= sendInterval then
            self.netSendAcc = 0
            CoopMod.sendHostSnapshot(self)
        end
    elseif self.netRole == "guest" and self.netStatus == "connected" then
        self.netSendAcc += dt
        if self.netSendAcc >= sendInterval then
            self.netSendAcc = 0
            CoopMod.sendGuestState(self)
        end
    end
end

local SYNC_SW_WINDOW = 7.0

function CoopMod.isSwitchActive(self: any, tVal: number): boolean
    return tVal > 0 and (self.time - tVal) < SYNC_SW_WINDOW
end

function CoopMod.stepDualSwitches(self: any, dt: number)
    local function syncLeds(swArr: { number }, prefix: string, lockedDone: boolean)
        for k = 1, 2 do
            local active = lockedDone or CoopMod.isSwitchActive(self, swArr[k])
            if not active and swArr[k] > 0 then
                swArr[k] = 0
            end
            local tag = prefix .. tostring(k)
            for _, b in self.boxes do
                if b.tag == tag then
                    b.flag = if active then 1 else 0
                end
            end
        end
    end
    if self.cfg.coop then
        RaidMod.stepRaid(self, dt)
        syncLeds(self.swEscape, "swEscLed", self.puz.swEscapeDone)
        syncLeds(self.swExit, "swExitLed", self.puz.l3ExitOpen)
    end
end

function CoopMod.lockerStandSpot(cl: any): (number, number)
    return cl.pos.x - (cl.ox or 0) * 1.34, cl.pos.z - (cl.oz or 0) * 1.34
end

function CoopMod.onPlayerEnteredHideSpot(self: any, slot: number, actorId: number, px: number, py: number, pz: number)
    local cl = self.closets[slot]
    if cl == nil or self.netRole == "guest" then
        return
    end
    local MSTATE = OPS.MSTATE
    local L3 = OPS.L3
    local dist2 = OPS.dist2
    local cy = cl.pos.y
    local ex = if cl.kind == "bench" then cl.exitPos else cl.prompt
    local standX, standZ = CoopMod.lockerStandSpot(cl)
    local keepIdx, keepD = 0, math.huge
    local sawEnter: { [number]: boolean } = {}
    for idx, m in self.monsters do
        if m.pos.y < -5.0 then continue end
        m.lightExposure = 0
        local sameH = math.abs(m.pos.y - py) < 1.35
        local dP = dist2(m.pos.x, m.pos.z, px, pz)
        local losP = sameH and OPS.hasLineOfSight(self, m.pos.x, m.pos.z, px, pz, m.pos.y, py)
        local saw = sameH and ((m.state == MSTATE.hunt and (losP or dP < 15.0))
            or (m.state == MSTATE.investigate and losP and dP < 9.0))
        sawEnter[idx] = saw
        if saw or m.state == MSTATE.hunt or m.state == MSTATE.investigate then
            local d = dist2(m.pos.x, m.pos.z, ex.x, ex.z)
            if d < keepD then
                keepD = d
                keepIdx = idx
            end
        end
    end
    if keepIdx > 0 then
        local km = self.monsters[keepIdx]
        if cl.kind == "locker" and sawEnter[keepIdx] then
            if actorId == 1 then self.seenEntering = true end
            km.watchSlot = slot
            km.watchHostile = true
            km.underPeek = false
            km.target = v3(standX, cy, standZ)
            km.stateT = 0
            km.listenT = 0
            km.listenMax = 5.5
            km.state = if self.nightmare then MSTATE.hunt else MSTATE.investigate
        elseif cl.kind == "bench" and (sawEnter[keepIdx] or km.state == MSTATE.hunt
            or (km.state == MSTATE.investigate and math.abs(km.pos.y - cy) < 1.35
                and dist2(km.pos.x, km.pos.z, ex.x, ex.z) < 9.0)) then
            km.watchSlot = slot
            km.watchHostile = false
            km.underPeek = false
            km.target = v3(ex.x, cy, ex.z)
            km.state = MSTATE.investigate
            km.stateT = 0
            km.listenT = 0
            km.listenMax = 3.2
        elseif km.state == MSTATE.hunt then
            km.state = MSTATE.investigate
            km.target = v3(ex.x, cy, ex.z)
            km.stateT = 0
            km.listenT = 0
            km.listenMax = 3.0
        end
    end
    local svPos = self.mpos
    for idx, m in self.monsters do
        if m.pos.y < -5.0 or idx == keepIdx then continue end
        if m.state == MSTATE.hunt or m.state == MSTATE.investigate or dist2(m.pos.x, m.pos.z, ex.x, ex.z) < 6.5 then
            self.mpos = m.pos
            local splitWp = OPS.pickWaypoint(self, 12.0, m.id)
            m.state = MSTATE.patrol
            m.target = splitWp
            m.stateT = 0
            m.listenT = 0
            m.listenMax = 3.2
            m.angle = 0
            m.watchSlot = 0
            m.watchHostile = false
            m.underPeek = false
        end
    end
    self.mpos = svPos
    if keepIdx > 0 and self.monsters[keepIdx] ~= nil then
        L3.syncActiveMonster(self, self.monsters[keepIdx])
    elseif self.mstate == MSTATE.hunt then
        OPS.setMonsterState(self, MSTATE.investigate, v3(ex.x, cy, ex.z))
    end
end

function CoopMod.stepMonsterLocker(self: any, _dt: number, m: any, idx: number): boolean
    if m.watchSlot <= 0 then
        return false
    end

    local MSTATE = OPS.MSTATE
    local L3 = OPS.L3
    local dist2 = OPS.dist2
    local cl = self.closets[m.watchSlot]
    if cl == nil or math.abs(self.mpos.y - cl.pos.y) > 1.45 then
        m.watchSlot = 0
        m.watchHostile = false
        m.underPeek = false
        return false
    end
    if cl.kind ~= "locker" then
        return false
    end
    local sx, sz = CoopMod.lockerStandSpot(cl)
    if self.nightmare and m.watchHostile then
        if cl.occupiedBy == 0 then
            m.watchSlot = 0
            m.watchHostile = false
            m.underPeek = false
            return false
        end
        self.mtarget = v3(sx, cl.pos.y, sz)
        if dist2(self.mpos.x, self.mpos.z, sx, sz) < 1.05 then
            local vic = cl.occupiedBy
            cl.occupiedBy = 0
            cl.doorAnim = 0
            m.watchSlot = 0
            m.watchHostile = false
            m.underPeek = false
            if vic == 1 then
                self.hidden = false
                self.hiddenSlot = -1
                self.pos = v3(cl.exitPos.x, cl.pos.y, cl.exitPos.z)
            elseif vic >= 2 and vic <= MAX_PLAYERS then
                local vp = CoopMod.getPartner(self, vic)
                vp.hidden = false
                vp.hiddenSlot = -1
            end
            OPS.playWorldSfx(self, "breakerClunk", cl.pos.x, cl.pos.y, cl.pos.z, 24, 1.0)
            L3.saveActiveMonster(self, m)
            OPS.triggerDeath(self, idx, vic)
            return true
        end
    elseif self.mstate ~= MSTATE.peek and self.mstate ~= MSTATE.hunt then
        self.mtarget = v3(sx, cl.pos.y, sz)
        if dist2(self.mpos.x, self.mpos.z, sx, sz) < 1.25 then
            OPS.setMonsterState(self, MSTATE.peek, v3(cl.pos.x, cl.pos.y, cl.pos.z))
            m.listenMax = if m.watchHostile then (2.8 + math.random() * 1.1) else (2.3 + math.random() * 0.9)
            OPS.playWorldSfx(self, "monBreath", sx, cl.pos.y, sz, 12, 0.72)
        end
    end
    return false
end

function CoopMod.stepMonsterBench(self: any, _dt: number, m: any)
    if m.watchSlot <= 0 then
        return
    end
    local MSTATE = OPS.MSTATE
    local cl = self.closets[m.watchSlot]
    if cl == nil or cl.kind ~= "bench" or math.abs(self.mpos.y - cl.pos.y) > 1.45 then
        m.watchSlot = 0
        m.watchHostile = false
        m.underPeek = false
        return
    end
    if self.mstate ~= MSTATE.investigate and self.mstate ~= MSTATE.peek then
        m.watchSlot = 0
        m.watchHostile = false
        m.underPeek = false
        return
    end

    local ex = cl.exitPos
    self.mtarget = v3(ex.x, cl.pos.y, ex.z)
    if self.mstate == MSTATE.investigate and OPS.dist2(self.mpos.x, self.mpos.z, ex.x, ex.z) < 0.8 then
        OPS.setMonsterState(self, MSTATE.peek, v3(cl.pos.x, cl.pos.y, cl.pos.z))
        m.underPeek = true
        m.listenMax = 3.4
        self.mheadYaw = math.atan2(cl.pos.x - ex.x, cl.pos.z - ex.z)
        m.headYaw = self.mheadYaw
        OPS.playWorldSfx(self, "monBreath", ex.x, cl.pos.y, ex.z, 12, 0.72)
    end
end

function CoopMod.stepMonsterPatrolPeek(self: any, dt: number, m: any)
    if m.watchSlot ~= 0 then
        return
    end
    m.peekCd = math.max(0, m.peekCd - dt)
    if m.peekCd > 0 then
        return
    end
    local dist2 = OPS.dist2
    local bestCli, bestCd = 0, 4.5
    for cli, cl in self.closets do
        if cl.kind == "locker" and math.abs(cl.pos.y - self.mpos.y) < 1.2 then
            local sx, sz = CoopMod.lockerStandSpot(cl)
            local cd = dist2(self.mpos.x, self.mpos.z, sx, sz)
            if cd < bestCd then
                bestCd = cd
                bestCli = cli
            end
        end
    end
    m.peekCd = (13 + math.random() * 11) * (if CoopMod.hasMod(self, CoopMod.MOD_PARANOID) then 0.5 else 1.0)
    if bestCli > 0 then
        local cl = self.closets[bestCli]
        local chance = if cl.occupiedBy ~= 0 then (if CoopMod.hasMod(self, CoopMod.MOD_PARANOID) then 0.90 else 0.72)
            else (if CoopMod.hasMod(self, CoopMod.MOD_PARANOID) then 0.52 else 0.28)
        if math.random() < chance then
            m.watchSlot = bestCli
            m.watchHostile = false
            m.underPeek = false
            local sx, sz = CoopMod.lockerStandSpot(cl)
            self.mtarget = v3(sx, cl.pos.y, sz)
            self.mstateT = 0
        end
    end
end

function CoopMod.getActionSpec(self: any, actorId: number, px: number, py: number, pz: number): (string, number, number, number, number, number)
    if self.phase ~= OPS.PHASE.play or self.hidden or CoopMod.isPlayerDowned(self, actorId) then
        return "", 0, 0, 0, 0, 0
    end
    local dist2, floorForY = OPS.dist2, OPS.floorForY
    if CoopMod.findDownedTarget(self, actorId, px, py, pz) > 0 then
        return "", 0, 0, 0, 0, 0
    end
    local escapeLocksCleared = OPS.escapeLocksCleared
    local held = OPS.getHeld(self, actorId)
    local pfl = floorForY(py)
    local cfg = self.cfg
    if pfl == 1 then
        for i, br in self.breakers do
            if not br.on and dist2(px, pz, br.pos.x, br.pos.z) < 1.65 then
                return "breaker", 0.48, i, br.pos.x, br.pos.y, br.pos.z
            end
        end
        if cfg.coop and self.doorUnlocked and not self.puz.swStairDone and cfg.raidBtns ~= nil then
            for k = 1, 4 do
                local bp = cfg.raidBtns[k]
                if bp ~= nil and dist2(px, pz, bp.x, bp.z) < 1.85 then
                    return "push", 0.36, k, bp.x, bp.y, bp.z
                end
            end
        end
        local dp = cfg.doorPos
        if not self.doorOpen and self.doorUnlocked and (not cfg.coop or self.puz.swStairDone) and dist2(px, pz, dp.x, dp.z) < 2.1 then
            return "push", 0.45, 0, dp.x, dp.y, dp.z
        end
    end
    local fb = cfg.fuseBoxPos
    if pfl == 2 and not self.puz.fuseInserted and dist2(px, pz, fb.x, fb.z) < 1.75 then
        if not self.puz.fuseCoverOpen and held == 1 then
            return "screwdriver", 1.36, 1, fb.x, fb.y, cfg.fuseWallZ
        elseif self.puz.fuseCoverOpen and held == 3 then
            return "push", 0.50, 0, fb.x, fb.y, cfg.fuseWallZ
        end
    end
    local ws = cfg.wsDoorPos
    if pfl == 2 and not self.puz.workshopUnlocked and held == 2 and dist2(px, pz, ws.x, ws.z) < 2.1 then
        return "cut", 0.62, 0, ws.x, ws.y, ws.z
    end
    local clp = cfg.closetPos
    if pfl == 2 and not self.puz.closetOpen and held == 4 and dist2(px, pz, clp.x, clp.z) < 1.9 then
        return "crowbar", 0.80, 1, clp.x, FLOOR_H + 1.1, clp.z
    end
    local sfp = cfg.safePos
    if pfl == 2 and not self.puz.safeOpen and self.puz.safeCodeOk and held == 5 and dist2(px, pz, sfp.x, sfp.z) < 1.9 then
        return "key", 0.58, 0, sfp.x, sfp.y, sfp.z
    end
    if cfg.coop and pfl == 2 and not self.puz.swEscapeDone and pz < cfg.f2SplitZ and escapeLocksCleared(self) == 4 then
        for k = 1, 2 do
            local sp = cfg.swEscape[k]
            if sp ~= nil and dist2(px, pz, sp.x, sp.z) < 1.85 and not CoopMod.isSwitchActive(self, self.swEscape[k]) then
                return "push", 0.44, k, sp.x, sp.y, sp.z
            end
        end
    end
    local ep = cfg.escapePos
    if pfl == 2 and not self.puz.escapeOpen and dist2(px, pz, ep.x, ep.z) < 2.2 then
        if not self.puz.escapeChainCut and held == 2 then
            return "cut", 0.62, 0, ep.x, FLOOR_H + 1.15, ep.z
        elseif not self.puz.escapePlanksRemoved and held == 4 then
            return "crowbar", 0.80, 2, ep.x, FLOOR_H + 1.15, ep.z
        elseif not self.puz.deadboltUnlocked and held == 6 then
            return "key", 0.58, 0, cfg.escapeDeadboltPos.x, cfg.escapeDeadboltPos.y, cfg.escapeDeadboltPos.z
        elseif escapeLocksCleared(self) == 4 and (not cfg.coop or self.puz.swEscapeDone) then
            return "push", 0.48, 0, ep.x, ep.y, ep.z
        end
    end
    if pfl == 2 and OPS.isL3Z(self, pz) then
        local up, cp, vp, hp, xp = cfg.l3UtilityPos, cfg.l3CagePos, cfg.l3VentPos, cfg.l3HatchPos, cfg.l3ExitPos
        if not self.puz.l3UtilityOpen and held == 7 and dist2(px, pz, up.x, up.z) < 2.1 then
            return "key", 0.58, 0, up.x, up.y, up.z
        elseif not self.puz.l3CageOpen and held == 2 and dist2(px, pz, cp.x, cp.z) < 2.1 then
            return "cut", 0.62, 0, cp.x, cp.y, cp.z
        elseif not self.puz.l3VentOpen and held == 1 and dist2(px, pz, vp.x, vp.z) < 2.1 then
            return "screwdriver", 1.36, 2, vp.x, vp.y, vp.z
        elseif not self.puz.l3HatchOpen and held == 8 and dist2(px, pz, hp.x, hp.z) < 2.1 then
            return "wrench", 0.78, 0, hp.x, hp.y, hp.z
        elseif cfg.coop and not self.puz.l3ExitOpen and self.keycardsHeld >= cfg.keycardGoal then
            for k = 1, 2 do
                local sp = cfg.swExit[k]
                if sp ~= nil and dist2(px, pz, sp.x, sp.z) < 1.9 and not CoopMod.isSwitchActive(self, self.swExit[k]) then
                    return "push", 0.48, k, sp.x, sp.y, sp.z
                end
            end
        elseif not cfg.coop and not self.puz.l3ExitOpen and self.keycardsHeld >= cfg.keycardGoal and dist2(px, pz, xp.x, xp.z) < 2.3 then
            return "push", 0.50, 0, xp.x, xp.y, xp.z
        end
    end
    return "", 0, 0, 0, 0, 0
end

function CoopMod.triggerToolAction(self: any): boolean
    if self.actKind ~= "" then
        return true
    end
    local myId = CoopMod.myId(self)
    local kind, dur, sub, wx, wy, wz = CoopMod.getActionSpec(self, myId, self.pos.x, self.pos.y, self.pos.z)
    if kind == "" then
        return false
    end
    self.actKind = kind
    self.actDur = dur
    self.actT = 0
    self.actSub = sub
    self.actStepDone = 0
    self.actFired = false
    self.actPos = { x = wx, y = wy, z = wz }
    if kind == "screwdriver" or kind == "key" or kind == "wrench" then
        OPS.sfxAt(self, "flashClick", self.pos.x, self.pos.z, 8, 0.45, self.pos.y)
    elseif kind == "cut" or kind == "breaker" then
        OPS.sfxAt(self, "flashClick", self.pos.x, self.pos.z, 6, 0.35, self.pos.y)
    end
    return true
end

function CoopMod.stepToolAction(self: any, dt: number)
    if self.actKind == "" then
        return
    end
    if self.phase ~= OPS.PHASE.play or self.hidden
        or OPS.dist2(self.pos.x, self.pos.z, self.actPos.x, self.actPos.z) > 2.9 then
        if self.actKind == "breaker" and not self.actFired then
            local br = self.breakers[self.actSub]
            if br ~= nil and not br.on then
                br.leverAnim = 0
            end
        end
        self.actKind = ""
        self.actT = 0
        self.actDur = 0
        return
    end
    self.actT += dt
    local p = self.actT / math.max(self.actDur, 0.01)
    if self.actKind == "breaker" then
        local br = self.breakers[self.actSub]
        if br ~= nil and not br.on then
            local throw = math.max(0, math.min(1, (p - 0.28) / 0.44))
            br.leverAnim = throw * throw * (3 - 2 * throw)
        end
        if not self.actFired and p >= 0.72 then
            self.actFired = true
            OPS.interact(self)
        end
    elseif self.actKind == "screwdriver" then
        local q = math.min(4, math.floor(p * 4) + 1)
        if q > self.actStepDone then
            for step = self.actStepDone + 1, q do
                if step >= 2 then
                    local bit = bit32.lshift(1, step - 2)
                    if self.actSub == 1 then
                        self.fuseScrewMask = bit32.band(self.fuseScrewMask, bit32.bnot(bit))
                    else
                        self.ventScrewMask = bit32.band(self.ventScrewMask, bit32.bnot(bit))
                    end
                    OPS.sfxAt(self, "flashClick", self.actPos.x, self.actPos.z, 10, 0.55, self.actPos.y)
                end
            end
            self.actStepDone = q
        end
        if not self.actFired and p >= 0.94 then
            self.actFired = true
            if self.actSub == 1 then self.fuseScrewMask = 0 else self.ventScrewMask = 0 end
            OPS.interact(self)
        end
    elseif self.actKind == "crowbar" then
        if self.actStepDone == 0 and p >= 0.36 then
            self.actStepDone = 1
            OPS.sfxAt(self, "crunch", self.actPos.x, self.actPos.z, 16, 0.55, self.actPos.y)
            if self.actSub == 1 then
                for _, b in self.boxes do
                    if b.tag == "closetPlank" and b.flag >= 4 then
                        b.sx, b.sy, b.sz = 0.01, 0.01, 0.01
                        b.collide = false
                    end
                end
            end
        end
        if not self.actFired and p >= 0.82 then
            self.actFired = true
            OPS.interact(self)
        end
    else
        if not self.actFired and p >= 0.72 then
            self.actFired = true
            OPS.interact(self)
        end
    end
    if self.actT >= self.actDur then
        self.actKind = ""
        self.actT = 0
        self.actDur = 0
    end
end

function CoopMod.interactPlayer(self: any, actorId: number, px: number, py: number, pz: number, yaw: number, act: boolean): (string, string)
    local PHASE = OPS.PHASE
    local dist2, floorForY = OPS.dist2, OPS.floorForY
    local flipBreaker, escapeLocksCleared = OPS.flipBreaker, OPS.escapeLocksCleared
    local loudSound = OPS.loudSound
    local sfxAt, shrinkTagged, toggleIntDoor = OPS.sfxAt, OPS.shrinkTagged, OPS.toggleIntDoor
    if self.phase ~= PHASE.play or CoopMod.isPlayerDowned(self, actorId) then
        return "", ""
    end
    local revId = CoopMod.findDownedTarget(self, actorId, px, py, pz)
    if revId > 0 then
        if act then
            CoopMod.revivePlayer(self, actorId, revId)
        end
        return "[E] REVIVE TEAMMATE", "green"
    end
    local held = OPS.getHeld(self, actorId)
    local pfl = floorForY(py)
    local cfg = self.cfg

    -- 1. Floor 1 Breakers
    if pfl == 1 then
        for _, br in self.breakers do
            if not br.on and dist2(px, pz, br.pos.x, br.pos.z) < 1.65 then
                if act then
                    flipBreaker(self, br)
                    CoopMod.statBump(self, actorId, "breakers", 1)
                end
                return "[E] FLIP BREAKER", "green"
            end
        end
    end

    -- 1b. Co-op Floor 1 Rolling Raid Override Buttons (#1-#4)
    if cfg.coop and pfl == 1 and self.doorUnlocked and not self.puz.swStairDone and cfg.raidBtns ~= nil then
        for k = 1, 4 do
            local bp = cfg.raidBtns[k]
            if bp ~= nil and dist2(px, pz, bp.x, bp.z) < 1.85 then
                if act then
                    CoopMod.pressRaidButton(self, actorId, k, px, py, pz)
                end
                local r: any = self.raid
                if r ~= nil and (r.step or 0) > 0 then
                    return string.format("[E] PRESS BUTTON #%d  (STEP %d/%d)", k, math.floor(tonumber(r.step) or 0) + 1, math.floor(tonumber(r.len) or 2)), "green"
                end
                return string.format("[E] PRESS OVERRIDE #%d", k), "green"
            end
        end
    end

    -- 2. Floor 1 Breaker Door -> Connecting Stairwell
    local dp = cfg.doorPos
    if pfl == 1 and not self.doorOpen and dist2(px, pz, dp.x, dp.z) < 2.1 then
        if self.doorUnlocked then
            if cfg.coop and not self.puz.swStairDone then
                return "NEEDS FLOOR 1 MONITOR OVERRIDE SEQUENCE", "red"
            end
            if act then
                self.doorOpen = true
                self.cpDoorOpen = true
                OPS.playWorldSfx(self, "breakerClunk", dp.x, 0, dp.z, 14, 0.5)
                shrinkTagged(self, "door", false)
            end
            return "[E] OPEN STAIRWELL DOOR", "green"
        end
        return string.format("LOCKED (NEED %d/%d BREAKERS)", cfg.breakerGoal, cfg.breakerGoal), "red"
    end

    -- 3. Floor 2 Fuse Box
    local fb = cfg.fuseBoxPos
    if pfl == 2 and not self.puz.fuseInserted and dist2(px, pz, fb.x, fb.z) < 1.75 then
        if not self.puz.fuseCoverOpen then
            if held == 1 then
                if act then
                    self.puz.fuseCoverOpen = true
                    CoopMod.statBump(self, actorId, "tasks", 1)
                    shrinkTagged(self, "fuseCover", false)
                    OPS.playWorldSfx(self, "breakerClunk", fb.x, FLOOR_H, fb.z, 12, 0.4)
                end
                return "[E] UNSCREW FUSE COVER", "green"
            end
            return "FUSE BOX COVERED (NEEDS SCREWDRIVER)", "red"
        else
            if held == 3 then
                if act then
                    self.puz.fuseInserted = true
                    CoopMod.statBump(self, actorId, "tasks", 1)
                    for _, it in self.items do
                        if it.id == 3 then it.heldBy = -1 end
                    end
                    OPS.setHeld(self, actorId, 0)
                    for _, b in self.boxes do
                        if b.tag == "fuseCore" then
                            b.x, b.y, b.z = cfg.fuseCorePos.x, cfg.fuseCorePos.y, cfg.fuseCorePos.z
                            b.sx, b.sy, b.sz = 0.14, 0.22, 0.10
                        elseif b.tag == "escapeSign" then
                            b.flag = 3
                        end
                    end
                    OPS.playWorldSfx(self, "exitBuzzer", fb.x, FLOOR_H, fb.z, 20, 0.45)
                end
                return "[E] INSERT POWER FUSE", "green"
            end
            return "EMPTY FUSE SOCKET (NEEDS POWER FUSE)", "red"
        end
    end

    -- 4. Floor 2 Chained Workshop Gate
    local ws = cfg.wsDoorPos
    if pfl == 2 and not self.puz.workshopUnlocked and dist2(px, pz, ws.x, ws.z) < 2.1 then
        if held == 2 then
            if act then
                self.puz.workshopUnlocked = true
                CoopMod.statBump(self, actorId, "tasks", 1)
                shrinkTagged(self, "wsChain", false)
                shrinkTagged(self, "wsDoor", false)
                OPS.playWorldSfx(self, "breakerClunk", ws.x, FLOOR_H, ws.z, 18, 0.65)
                loudSound(self, ws.x, ws.z, 22, FLOOR_H)
            end
            return "[E] CUT CHAIN (BOLT CUTTERS)", "green"
        end
        return "CHAINED DOOR (NEEDS BOLT CUTTERS)", "red"
    end

    -- 5. Floor 2 Boarded Closet
    local clp = cfg.closetPos
    if pfl == 2 and not self.puz.closetOpen and dist2(px, pz, clp.x, clp.z) < 1.9 then
        if held == 4 then
            if act then
                self.puz.closetOpen = true
                CoopMod.statBump(self, actorId, "tasks", 1)
                shrinkTagged(self, "closetPlank", true)
                OPS.playWorldSfx(self, "crunch", clp.x, FLOOR_H, clp.z, 18, 0.55)
                loudSound(self, clp.x, clp.z, 20, FLOOR_H)
            end
            return "[E] PRY CLOSET BOARDS (CROWBAR)", "green"
        end
        return "BOARDED CLOSET (NEEDS CROWBAR)", "red"
    end

    -- 6. Floor 2 Iron Safe (requires 4-digit Split Code + Safe Key)
    local sfp = cfg.safePos
    if pfl == 2 and not self.puz.safeOpen and dist2(px, pz, sfp.x, sfp.z) < 1.9 then
        if not self.puz.safeCodeOk then
            if act and actorId == CoopMod.myId(self) then
                self.keypadOpen = true
                self.keypadBuf = ""
                self.keypadErrT = 0
            end
            return "[E] ENTER 4-DIGIT SAFE CODE", "green"
        end
        if held == 5 then
            if act then
                self.puz.safeOpen = true
                CoopMod.statBump(self, actorId, "tasks", 1)
                for _, it in self.items do
                    if it.id == 5 then it.heldBy = -1 end
                end
                OPS.setHeld(self, actorId, 0)
                shrinkTagged(self, "safeDoor", true)
                OPS.playWorldSfx(self, "breakerClunk", sfp.x, FLOOR_H, sfp.z, 16, 0.55)
            end
            return "[E] UNLOCK IRON SAFE (SAFE KEY)", "green"
        end
        return "CODE ACCEPTED — NEEDS SAFE KEY", "red"
    end

    -- 6b. Co-op Dual Escape Door Relays
    if cfg.coop and pfl == 2 and not self.puz.swEscapeDone and pz < cfg.f2SplitZ then
        for k = 1, 2 do
            local sp = cfg.swEscape[k]
            if sp ~= nil and dist2(px, pz, sp.x, sp.z) < 1.85 then
                if escapeLocksCleared(self) < 4 then
                    return "CLEAR 4 ESCAPE LOCKS FIRST", "red"
                end
                if not CoopMod.isSwitchActive(self, self.swEscape[k]) then
                    if act then
                        self.swEscape[k] = self.time
                        OPS.playWorldSfx(self, "breakerClunk", sp.x, sp.y, sp.z, 18, 0.8)
                        loudSound(self, sp.x, sp.z, 24, FLOOR_H)
                        if CoopMod.isSwitchActive(self, self.swEscape[1]) and CoopMod.isSwitchActive(self, self.swEscape[2]) then
                            self.puz.swEscapeDone = true
                            OPS.playWorldSfx(self, "exitBuzzer", cfg.escapePos.x, FLOOR_H, cfg.escapePos.z, 55, 0.65)
                        end
                    end
                    return string.format("[E] PULL ESCAPE RELAY %d/2", if CoopMod.isSwitchActive(self, self.swEscape[3 - k]) then 2 else 1), "green"
                else
                    return "HOLDING RELAY — PARTNER PULL OTHER!", "grey"
                end
            end
        end
    end

    -- 7. Floor 2 True Escape Door & remaining locks
    local ep = cfg.escapePos
    if pfl == 2 and not self.puz.escapeOpen and dist2(px, pz, ep.x, ep.z) < 2.2 then
        if not self.puz.escapeChainCut and held == 2 then
            if act then
                self.puz.escapeChainCut = true
                CoopMod.statBump(self, actorId, "tasks", 1)
                shrinkTagged(self, "escapeChain", false)
                OPS.playWorldSfx(self, "breakerClunk", ep.x, FLOOR_H, ep.z, 18, 0.6)
                loudSound(self, ep.x, ep.z, 20, FLOOR_H)
            end
            return "[E] CUT ESCAPE CHAIN", "green"
        elseif not self.puz.escapePlanksRemoved and held == 4 then
            if act then
                self.puz.escapePlanksRemoved = true
                CoopMod.statBump(self, actorId, "tasks", 1)
                shrinkTagged(self, "escapePlank", false)
                OPS.playWorldSfx(self, "crunch", ep.x, FLOOR_H, ep.z, 18, 0.55)
                loudSound(self, ep.x, ep.z, 20, FLOOR_H)
            end
            return "[E] PRY ESCAPE PLANKS", "green"
        elseif not self.puz.deadboltUnlocked and held == 6 then
            if act then
                self.puz.deadboltUnlocked = true
                CoopMod.statBump(self, actorId, "tasks", 1)
                for _, it in self.items do
                    if it.id == 6 then it.heldBy = -1 end
                end
                OPS.setHeld(self, actorId, 0)
                shrinkTagged(self, "escapeDeadbolt", false)
                OPS.playWorldSfx(self, "breakerClunk", ep.x, FLOOR_H, ep.z, 14, 0.55)
            end
            return "[E] UNLOCK MASTER DEADBOLT", "green"
        elseif escapeLocksCleared(self) == 4 then
            if cfg.coop and not self.puz.swEscapeDone then
                return "NEEDS 2-MAN ESCAPE RELAYS!", "red"
            end
            if act then
                self.puz.escapeOpen = true
                self.cpDoorOpen = true
                if not CoopMod.noCheckpoints(self) and self.checkpointLevel < 3 then
                    self.checkpointLevel = 3
                    self.cpNoticeT = 3.2
                end
                shrinkTagged(self, "escapeDoor", false)
                OPS.playWorldSfx(self, "exitBuzzer", ep.x, FLOOR_H, ep.z, 35, 0.7)
            end
            return "[E] OPEN ESCAPE DOOR", "green"
        else
            return string.format("ESCAPE SEALED (%d/4 LOCKS CLEARED)", escapeLocksCleared(self)), "red"
        end
    end

    -- 7b. Level 3 Tool Locks & Final Keycard Exit
    if pfl == 2 and OPS.isL3Z(self, pz) then
        local up, cp, vp, hp, xp = cfg.l3UtilityPos, cfg.l3CagePos, cfg.l3VentPos, cfg.l3HatchPos, cfg.l3ExitPos
        if not self.puz.l3UtilityOpen and dist2(px, pz, up.x, up.z) < 2.1 then
            if held == 7 then
                if act then
                    self.puz.l3UtilityOpen = true
                    CoopMod.statBump(self, actorId, "tasks", 1)
                    for _, it in self.items do
                        if it.id == 7 then it.heldBy = -1 end
                    end
                    OPS.setHeld(self, actorId, 0)
                    shrinkTagged(self, "l3UtilityDoor", false)
                    OPS.playWorldSfx(self, "breakerClunk", up.x, FLOOR_H, up.z, 16, 0.55)
                end
                return "[E] UNLOCK UTILITY CLOSET (UTILITY KEY)", "green"
            end
            return "UTILITY CLOSET LOCKED (NEEDS UTILITY KEY)", "red"
        end
        if not self.puz.l3CageOpen and dist2(px, pz, cp.x, cp.z) < 2.1 then
            if held == 2 then
                if act then
                    self.puz.l3CageOpen = true
                    CoopMod.statBump(self, actorId, "tasks", 1)
                    shrinkTagged(self, "l3CageDoor", false)
                    OPS.playWorldSfx(self, "breakerClunk", cp.x, FLOOR_H, cp.z, 18, 0.65)
                    loudSound(self, cp.x, cp.z, 22, FLOOR_H)
                end
                return "[E] CUT CAGE CHAIN (BOLT CUTTERS)", "green"
            end
            return "CHAINED CAGE (NEEDS BOLT CUTTERS)", "red"
        end
        if not self.puz.l3VentOpen and dist2(px, pz, vp.x, vp.z) < 2.1 then
            if held == 1 then
                if act then
                    self.puz.l3VentOpen = true
                    CoopMod.statBump(self, actorId, "tasks", 1)
                    shrinkTagged(self, "l3VentDoor", false)
                    OPS.playWorldSfx(self, "breakerClunk", vp.x, FLOOR_H, vp.z, 16, 0.55)
                    loudSound(self, vp.x, vp.z, 18, FLOOR_H)
                end
                return "[E] UNSCREW SERVICE VENT (SCREWDRIVER)", "green"
            end
            return "SCREWED PANEL (NEEDS SCREWDRIVER)", "red"
        end
        if not self.puz.l3HatchOpen and dist2(px, pz, hp.x, hp.z) < 2.1 then
            if held == 8 then
                if act then
                    self.puz.l3HatchOpen = true
                    CoopMod.statBump(self, actorId, "tasks", 1)
                    for _, it in self.items do
                        if it.id == 8 then it.heldBy = -1 end
                    end
                    OPS.setHeld(self, actorId, 0)
                    shrinkTagged(self, "l3HatchDoor", false)
                    OPS.playWorldSfx(self, "breakerClunk", hp.x, FLOOR_H, hp.z, 18, 0.65)
                    loudSound(self, hp.x, hp.z, 22, FLOOR_H)
                end
                return "[E] UNBOLT PRESSURE HATCH (PIPE WRENCH)", "green"
            end
            return "BOLTED HATCH (NEEDS PIPE WRENCH)", "red"
        end
        if cfg.coop and not self.puz.l3ExitOpen then
            for k = 1, 2 do
                local sp = cfg.swExit[k]
                if sp ~= nil and dist2(px, pz, sp.x, sp.z) < 1.9 then
                    if self.keycardsHeld < cfg.keycardGoal then
                        return string.format("NEED %d/%d KEYCARDS FIRST", self.keycardsHeld, cfg.keycardGoal), "red"
                    end
                    if not CoopMod.isSwitchActive(self, self.swExit[k]) then
                        if act then
                            self.swExit[k] = self.time
                            OPS.playWorldSfx(self, "exitBuzzer", sp.x, FLOOR_H, sp.z, 40, 0.6)
                            loudSound(self, xp.x, xp.z, 75, FLOOR_H)
                            if CoopMod.isSwitchActive(self, self.swExit[1]) and CoopMod.isSwitchActive(self, self.swExit[2]) then
                                self.puz.l3ExitOpen = true
                                shrinkTagged(self, "l3ExitDoor", false)
                                OPS.playWorldSfx(self, "exitBuzzer", xp.x, FLOOR_H, xp.z, 60, 0.9)
                            end
                        end
                        return string.format("[E] SWIPE EXIT TERMINAL %d/2", if CoopMod.isSwitchActive(self, self.swExit[3 - k]) then 2 else 1), "green"
                    else
                        return "TERMINAL ACTIVE — PARTNER SWIPE OTHER!", "grey"
                    end
                end
            end
        end
        if not self.puz.l3ExitOpen and dist2(px, pz, xp.x, xp.z) < 2.3 then
            if self.keycardsHeld >= cfg.keycardGoal then
                if cfg.coop then
                    return "SWIPE BOTH SIDE TERMINALS TOGETHER!", "red"
                end
                if act then
                    self.puz.l3ExitOpen = true
                    shrinkTagged(self, "l3ExitDoor", false)
                    sfxAt(self, "exitBuzzer", xp.x, xp.z, 35, 0.7, FLOOR_H)
                end
                return "[E] UNLOCK EXIT (8/8 KEYCARDS)", "green"
            end
            return string.format("SECURITY EXIT LOCKED (%d/%d KEYCARDS)", self.keycardsHeld, cfg.keycardGoal), "red"
        end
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
                    CoopMod.statBump(self, actorId, "tasks", 1)
                    if actorId == 1 then OPS.triggerGrab(self) end
                    OPS.playWorldSfx(self, "flashClick", kc.pos.x, FLOOR_H, kc.pos.z, 8, 0.7)
                    local ledTag = "l3ExitLed" .. tostring(self.keycardsHeld)
                    for _, bx in self.boxes do
                        if bx.tag == ledTag then
                            bx.flag = 1
                        elseif self.keycardsHeld >= cfg.keycardGoal and bx.tag == "l3ExitSign" then
                            bx.flag = 3
                        end
                    end
                end
                return "[E] TAKE SECURITY KEYCARD", "green"
            end
        end
    end

    -- 9. Readable Books, Ledgers & Wall Notes
    if self.notes ~= nil then
        for _, nt in self.notes do
            local ntMatch = (nt.floor == pfl) or (nt.floor == 4 and pfl == 2 and HospMod.isHospZ(self, pz))
            if ntMatch and dist2(px, pz, nt.x, nt.z) < 1.85 then
                if act and actorId == CoopMod.myId(self) then
                    self.inspectNote = nt
                    OPS.sfxAt(self, "flashClick", self.pos.x, self.pos.z, 4, 0.25, self.pos.y)
                end
                return "[E] READ " .. nt.kind, "grey"
            end
        end
    end

    -- 9b. Hospital Wing & Cure Endgame Interactions
    local hPr, hCol = HospMod.interact(self, actorId, px, py, pz, act)
    if hPr ~= "" then
        return hPr, hCol
    end

    -- 10. Closeable Floor 2 Interior Wooden Doors
    if pfl == 2 then
        for _, dr in self.intDoors do
            if dist2(px, pz, dr.pos.x, dr.pos.z) < 1.9 then
                if act then
                    toggleIntDoor(self, dr, not dr.open, false)
                    if self.coopMode and self.netRole == "host" then
                        OPS.playWorldSfx(self, "breakerClunk", dr.pos.x, FLOOR_H, dr.pos.z, 14, 0.38)
                    end
                end
                return if dr.open then "[E] CLOSE DOOR" else "[E] OPEN DOOR", "grey"
            end
        end
    end

    return "", ""
end

-- Overlays & keypad UI logic live in raid_mod.luau

function CoopMod.pickupFor(self: any, actorId: number, px: number, py: number, pz: number, yaw: number, act: boolean): (string, string)
    if self.phase ~= OPS.PHASE.play or CoopMod.isPlayerDowned(self, actorId) then
        return "", ""
    end
    local dist2, floorForY, itemSelectable = OPS.dist2, OPS.floorForY, OPS.itemSelectable
    local pfl = floorForY(py)
    local function gateUnlocked(tag: string): boolean
        if tag == "" then return true
        elseif tag == "l3UtilityDoor" then return self.puz.l3UtilityOpen
        elseif tag == "l3CageDoor" then return self.puz.l3CageOpen
        elseif tag == "l3VentDoor" then return self.puz.l3VentOpen
        elseif tag == "l3HatchDoor" then return self.puz.l3HatchOpen
        end
        return false
    end
    if pfl == 2 then
        for _, gp in self.glowPickups do
            if not gp.taken and gateUnlocked(gp.gateTag) and dist2(px, pz, gp.pos.x, gp.pos.z) < 2.0 then
                if act then
                    gp.taken = true
                    self.glowSticks += gp.count
                    if actorId == CoopMod.myId(self) then OPS.triggerGrab(self) end
                    OPS.playWorldSfx(self, "flashClick", gp.pos.x, FLOOR_H, gp.pos.z, 8, 0.65)
                end
                return if gp.count > 1 then "[RMB] TAKE GLOWSTICK PACK (x5)" else "[RMB] TAKE GLOWSTICK", "green"
            end
        end
    end
    local hfPr, hfCol = HospMod.pickup(self, actorId, px, py, pz, act)
    if hfPr ~= "" then
        return hfPr, hfCol
    end
    local bestIt: any = nil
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
        if act then
            if actorId == CoopMod.myId(self) then OPS.triggerGrab(self) end
            OPS.pickUpItemFor(self, actorId, bestIt, px, py, pz, yaw)
        end
        if OPS.getHeld(self, actorId) == 0 then
            return "[RMB] TAKE " .. bestIt.name, "green"
        end
        return "[RMB] SWAP FOR " .. bestIt.name, "green"
    end
    return "", ""
end

function CoopMod.pickupOrPrompt(self: any, act: boolean): (string, string)
    if self.phase ~= OPS.PHASE.play or self.downed or self.hidden then
        return "", ""
    end
    local myId = CoopMod.myId(self)
    if act and self.netRole == "guest" then
        CoopMod.pickupSeq += 1
        return "", ""
    end
    return CoopMod.pickupFor(self, myId, self.pos.x, self.pos.y, self.pos.z, self.yaw, act)
end

function CoopMod.hideOrPrompt(self: any, actorId: number, px: number, py: number, pz: number, act: boolean): (string, string)
    if (self.phase ~= OPS.PHASE.play and not LobbyMod.isActive(self)) or self.downed then
        return "", ""
    end
    if self.hidden then
        if act then OPS.doLeave(self) end
        return "[E] LEAVE", "grey"
    end
    local nearHideSpot, doHide, sfxAt = OPS.nearHideSpot, OPS.doHide, OPS.sfxAt
    for i, cl in self.closets do
        if nearHideSpot(px, py, pz, cl) then
            if cl.kind == "bench" and CoopMod.hasMod(self, CoopMod.MOD_NO_TABLES) then
                if act then
                    sfxAt(self, "breakerClunk", cl.pos.x, cl.pos.z, 8, 0.35, cl.pos.y)
                    self.netWarnText = "UNSAFE — LOCKERS ONLY MODIFIER ACTIVE"
                    self.netWarnT = 1.8
                end
                return "UNSAFE (LOCKERS ONLY MODIFIER)", "red"
            end
            if self.coopMode and cl.occupiedBy ~= 0 and cl.occupiedBy ~= actorId then
                if act then
                    sfxAt(self, "breakerClunk", cl.pos.x, cl.pos.z, 8, 0.35, cl.pos.y)
                    self.netWarnText = "OCCUPIED! SPOT TAKEN"
                    self.netWarnT = 1.6
                end
                return "OCCUPIED! (SPOT TAKEN)", "red"
            end
            if act then doHide(self, i) end
            return if cl.kind == "bench" then "[E] HIDE UNDER" else "[E] HIDE IN LOCKER", "grey"
        end
    end
    return "", ""
end

local FX_MAX_VERTS = 4096
local FX_STRIDE = 32
local CONE_COS_IN = math.cos(math.rad(7.5))
local CONE_COS_OUT = math.cos(math.rad(21))
local ATT_IN = 3.5
local ATT_OUT = 25.0

local function clampFX(x: number, a: number, b: number): number
    return if x < a then a elseif x > b then b else x
end
local function lerpFX(a: number, b: number, t: number): number
    return a + (b - a) * t
end
local function smoothstepFX(a: number, b: number, x: number): number
    local t = clampFX((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
end

-- Emit hardware depth-tested volumetric beam shafts, drifting dust motes & leaking pipe mist/spray
function CoopMod.emitSceneFX(self: any, eye: any, fwd: any, right: any, up: any,
    flash: boolean, flicker: number, myHitDist: number,
    p2ShowFlash: boolean, p2Eye: any, p2Fwd: any, p2HitDist: number, p2Flick: number, f1EmAmt: number)
    local st = self.fxStag
    local nVerts = self.fxVerts

    local function pushTriVert(vx: number, vy: number, vz: number, u: number, v: number, kind: number, alpha: number, seed: number)
        if nVerts >= FX_MAX_VERTS then return end
        local off = nVerts * FX_STRIDE
        Vector.xyz(vx, vy, vz):writeVec4(st, off, u)
        Vector.xyz(v, kind, alpha):writeVec4(st, off + 16, seed)
        nVerts += 1
    end

    local function pushBillboard(cx: number, cy: number, cz: number, radW: number, radH: number, kind: number, alpha: number, seed: number)
        if nVerts + 6 > FX_MAX_VERTS then return end
        local rx, ry, rz = right.x * radW, right.y * radW, right.z * radW
        local ux, uy, uz = up.x * radH, up.y * radH, up.z * radH
        pushTriVert(cx - rx - ux, cy - ry - uy, cz - rz - uz, -1, -1, kind, alpha, seed)
        pushTriVert(cx + rx - ux, cy + ry - uy, cz + rz - uz,  1, -1, kind, alpha, seed)
        pushTriVert(cx + rx + ux, cy + ry + uy, cz + rz + uz,  1,  1, kind, alpha, seed)
        pushTriVert(cx - rx - ux, cy - ry - uy, cz - rz - uz, -1, -1, kind, alpha, seed)
        pushTriVert(cx + rx + ux, cy + ry + uy, cz + rz + uz,  1,  1, kind, alpha, seed)
        pushTriVert(cx - rx + ux, cy - ry + uy, cz - rz + uz, -1,  1, kind, alpha, seed)
    end

    local function emitBeamRibbon(ox: number, oy: number, oz: number, bdx: number, bdy: number, bdz: number,
        startD: number, hitD: number, r0: number, r1: number, gain: number, seed: number)
        if hitD <= startD + 0.15 or nVerts + 36 > FX_MAX_VERTS then return end
        local segs = 6
        local px0, py0, pz0 = ox + bdx * startD, oy + bdy * startD, oz + bdz * startD
        local vx0, vy0, vz0 = eye.x - px0, eye.y - py0, eye.z - pz0
        local sx0, sy0, sz0 = vy0 * bdz - vz0 * bdy, vz0 * bdx - vx0 * bdz, vx0 * bdy - vy0 * bdx
        local sm0 = math.sqrt(sx0 * sx0 + sy0 * sy0 + sz0 * sz0)
        if sm0 < 1e-4 then sx0, sy0, sz0 = right.x, right.y, right.z else local inv = 1 / sm0; sx0, sy0, sz0 = sx0 * inv, sy0 * inv, sz0 * inv end
        local t0 = 0
        for s = 1, segs do
            local t1 = s / segs
            local d1 = lerpFX(startD, hitD, t1)
            local px1, py1, pz1 = ox + bdx * d1, oy + bdy * d1, oz + bdz * d1
            local vx1, vy1, vz1 = eye.x - px1, eye.y - py1, eye.z - pz1
            local sx1, sy1, sz1 = vy1 * bdz - vz1 * bdy, vz1 * bdx - vx1 * bdz, vx1 * bdy - vy1 * bdx
            local sm1 = math.sqrt(sx1 * sx1 + sy1 * sy1 + sz1 * sz1)
            if sm1 < 1e-4 then sx1, sy1, sz1 = right.x, right.y, right.z else local inv = 1 / sm1; sx1, sy1, sz1 = sx1 * inv, sy1 * inv, sz1 * inv end
            local hw0, hw1 = lerpFX(r0, r1, t0), lerpFX(r0, r1, t1)
            pushTriVert(px0 - sx0 * hw0, py0 - sy0 * hw0, pz0 - sz0 * hw0, -1, t0, 0, gain, seed)
            pushTriVert(px0 + sx0 * hw0, py0 + sy0 * hw0, pz0 + sz0 * hw0,  1, t0, 0, gain, seed)
            pushTriVert(px1 + sx1 * hw1, py1 + sy1 * hw1, pz1 + sz1 * hw1,  1, t1, 0, gain, seed)
            pushTriVert(px0 - sx0 * hw0, py0 - sy0 * hw0, pz0 - sz0 * hw0, -1, t0, 0, gain, seed)
            pushTriVert(px1 + sx1 * hw1, py1 + sy1 * hw1, pz1 + sz1 * hw1,  1, t1, 0, gain, seed)
            pushTriVert(px1 - sx1 * hw1, py1 - sy1 * hw1, pz1 - sz1 * hw1, -1, t1, 0, gain, seed)
            px0, py0, pz0, sx0, sy0, sz0, t0 = px1, py1, pz1, sx1, sy1, sz1, t1
        end
    end

    if flash and not self.hidden then
        local lensX = eye.x - right.x * 0.14 - up.x * 0.11 + fwd.x * 0.26
        local lensY = eye.y - right.y * 0.14 - up.y * 0.11 + fwd.y * 0.26
        local lensZ = eye.z - right.z * 0.14 - up.z * 0.11 + fwd.z * 0.26
        local aimD = math.min(myHitDist, 23.0)
        local ax, ay, az = eye.x + fwd.x * aimD - lensX, eye.y + fwd.y * aimD - lensY, eye.z + fwd.z * aimD - lensZ
        local am = math.max(0.01, math.sqrt(ax * ax + ay * ay + az * az))
        local bdx, bdy, bdz = ax / am, ay / am, az / am
        emitBeamRibbon(lensX, lensY, lensZ, bdx, bdy, bdz, 0.08, am, 0.06, 0.06 + am * 0.34, 0.052 * flicker, 0.4)
        emitBeamRibbon(lensX, lensY, lensZ, bdx, bdy, bdz, 0.08, am, 0.038, 0.038 + am * 0.17, 0.048 * flicker, 1.7)
        emitBeamRibbon(lensX, lensY, lensZ, bdx, bdy, bdz, 0.08, am, 0.020, 0.020 + am * 0.08, 0.036 * flicker, 2.9)
    end
    if p2ShowFlash then
        local pAim = math.min(p2HitDist, 23.0)
        emitBeamRibbon(p2Eye.x, p2Eye.y, p2Eye.z, p2Fwd.x, p2Fwd.y, p2Fwd.z, 0.16, pAim, 0.07, 0.07 + pAim * 0.34, 0.12 * p2Flick, 2.3)
        emitBeamRibbon(p2Eye.x, p2Eye.y, p2Eye.z, p2Fwd.x, p2Fwd.y, p2Fwd.z, 0.16, pAim, 0.035, 0.035 + pAim * 0.16, 0.09 * p2Flick, 3.1)
    end

    local function evalPtLight(wx: number, wy: number, wz: number): (number, number)
        local bAmt, gAmt = 0, 0
        if flash then
            local vx, vy, vz = wx - eye.x, wy - eye.y, wz - eye.z
            local d = math.sqrt(vx * vx + vy * vy + vz * vz)
            if d > 0.35 and d <= math.min(myHitDist + 0.4, 22.0) then
                local dot = (vx * fwd.x + vy * fwd.y + vz * fwd.z) / d
                if dot > CONE_COS_OUT then
                    local cone = smoothstepFX(CONE_COS_OUT, CONE_COS_IN, dot)
                    local att = 1 - smoothstepFX(ATT_IN, ATT_OUT, d)
                    bAmt = math.max(bAmt, (0.32 + 0.68 * cone) * att * flicker)
                end
            end
        end
        if p2ShowFlash then
            local vx, vy, vz = wx - p2Eye.x, wy - p2Eye.y, wz - p2Eye.z
            local d = math.sqrt(vx * vx + vy * vy + vz * vz)
            if d > 0.25 and d <= math.min(p2HitDist + 0.4, 22.0) then
                local dot = (vx * p2Fwd.x + vy * p2Fwd.y + vz * p2Fwd.z) / d
                if dot > CONE_COS_OUT then
                    local cone = smoothstepFX(CONE_COS_OUT, CONE_COS_IN, dot)
                    local att = 1 - smoothstepFX(ATT_IN, ATT_OUT, d)
                    bAmt = math.max(bAmt, (0.32 + 0.68 * cone) * att * p2Flick)
                end
            end
        end
        for _, lg in self.liveGlows do
            if lg.life > 0 then
                local gx, gy, gz = lg.pos.x - wx, lg.pos.y - wy, lg.pos.z - wz
                local gd = math.sqrt(gx * gx + gy * gy + gz * gz)
                if gd < 5.5 then
                    gAmt = math.max(gAmt, (lg.life / lg.maxLife) * (1 - smoothstepFX(0.3, 5.5, gd)))
                end
            end
        end
        if f1EmAmt > 0.01 and wy < 3.35 then
            bAmt = math.max(bAmt, 0.22 * math.min(f1EmAmt, 1.0))
        end
        return bAmt, gAmt
    end

    local tNow = self.time
    local L3 = OPS.L3
    for _, pl in self.pipeLeaks do
        if not L3.showFloor(self, pl.floor, pl.z) then continue end
        local dxp, dyp, dzp = pl.pos.x - eye.x, pl.pos.y - eye.y, pl.pos.z - eye.z
        local dSq = dxp * dxp + dyp * dyp + dzp * dzp
        if dSq > 380 or (dxp * fwd.x + dyp * fwd.y + dzp * fwd.z) < -1.8 then continue end
        local flBase = if pl.floor == 1 then 0.08 else FLOOR_H + 0.06
        for k = 1, 24 do
            local phase = (tNow * 1.45 + pl.seed + k / 24) % 1
            local s1 = math.sin(k * 12.9898 + pl.seed * 7.3)
            local s2 = math.cos(k * 78.233 + pl.seed * 3.1)
            local px = pl.pos.x + (pl.dir.x + s1 * 0.30) * phase
            local py = math.max(flBase, pl.pos.y - 0.25 * phase - 2.45 * phase * phase)
            local pz = pl.pos.z + (pl.dir.z + s2 * 0.30) * phase
            local bl = evalPtLight(px, py, pz)
            local amp = (0.12 + 0.52 * bl) * (1 - phase * 0.38) * math.min(1, phase * 5.0)
            local r = lerpFX(0.024, 0.062, phase)
            pushBillboard(px, py, pz, r, r * lerpFX(2.2, 1.15, phase), 2, amp, if phase < 0.45 then 0.85 else 0.25)
        end
    end

    local hasAnyLight = flash or p2ShowFlash or (#self.liveGlows > 0) or (f1EmAmt > 0.01 and eye.y < 3.4)
    if hasAnyLight then
        local cSize = 1.8
        local gx0 = math.floor(eye.x / cSize)
        local gz0 = math.floor(eye.z / cSize)
        local flLo = if eye.y < 3.2 then 0.25 else FLOOR_H + 0.25
        for gx = gx0 - 6, gx0 + 6 do
            for gz = gz0 - 6, gz0 + 6 do
                local cx, cz = (gx + 0.5) * cSize, (gz + 0.5) * cSize
                local dvx, dvz = cx - eye.x, cz - eye.z
                if dvx * dvx + dvz * dvz > 165 then continue end
                if (dvx * fwd.x + dvz * fwd.z) < -1.5 and not p2ShowFlash then continue end
                for m = 1, 3 do
                    local h1 = ((gx * 73.1 + gz * 139.7 + m * 41.3) % 1)
                    if h1 < 0 then h1 += 1 end
                    local h2 = ((gx * 19.3 + gz * 89.1 + m * 67.9) % 1)
                    if h2 < 0 then h2 += 1 end
                    local h3 = ((gx * 47.7 + gz * 29.3 + m * 17.1) % 1)
                    if h3 < 0 then h3 += 1 end
                    local mx = gx * cSize + h1 * cSize + math.sin(tNow * 0.52 + h2 * 6.28) * 0.28
                    local my = flLo + h3 * 2.55 + math.sin(tNow * 0.38 + h1 * 6.28) * 0.18
                    local mz = gz * cSize + h2 * cSize + math.cos(tNow * 0.46 + h3 * 6.28) * 0.28
                    local bl, gl = evalPtLight(mx, my, mz)
                    local lum = math.max(bl, gl * 0.78)
                    if lum > 0.05 then
                        local kind = if gl * 0.78 > bl then 3 else 1
                        local rad = 0.016 + 0.013 * h2
                        pushBillboard(mx, my, mz, rad, rad, kind, clampFX(lum * 0.48, 0, 0.56), h1 + h2)
                    end
                end
            end
        end
    end
    self.fxVerts = nVerts
end

function CoopMod.pickWaypoint(self: any, minDistOpt: number?, monIdOpt: number?): any
    local floorForY, dist2 = OPS.floorForY, OPS.dist2
    local minD = minDistOpt or 5.0
    local monId = monIdOpt or 1
    local function zoneOf(y: number, z: number): number
        return if floorForY(y) == 1 then 1 elseif OPS.isL3Z(self, z) then 3 else 2
    end
    local function sectorOf(zNum: number, x: number, z: number): number
        return zNum * 10000 + math.floor(x / 11.0) * 100 + math.floor(z / 11.0)
    end
    local pZone = zoneOf(self.pos.y, self.pos.z)
    if self.coopMode then
        local remotes = CoopMod.remotePlayers(self)
        if #remotes > 0 and monId >= 2 then
            local rp = remotes[(monId - 2) % #remotes + 1]
            local rpZone = zoneOf(rp.pos.y, rp.pos.z)
            if rpZone ~= pZone then
                pZone = rpZone
            end
        end
    end
    local mZone = zoneOf(self.mpos.y, self.mpos.z)

    local others: { any } = {}
    for _, om in self.monsters do
        if om.id ~= monId and om.pos.y > -5.0 then
            others[#others + 1] = om
        end
    end
    local otherZone = if #others > 0 then zoneOf(others[1].pos.y, others[1].pos.z) else 0

    local zoneA, zoneB = 1, 2
    if self.cfg.coop then
        -- Co-op Monster #3 is strictly the Level 3 / Floor 2 threat and NEVER drops into Level 1
        if monId == 3 then
            if not self.puz.escapeOpen or pZone == 1 then
                zoneA, zoneB = 3, 3
            else
                zoneA, zoneB = 3, 2
            end
        elseif not self.doorOpen then
            zoneA, zoneB = 1, 1
        elseif pZone == 3 and self.puz.escapeOpen then
            zoneA, zoneB = 3, 2
        else
            zoneA, zoneB = 1, 2
        end
    else
        if monId == 2 and not self.puz.escapeOpen then
            zoneA, zoneB = 3, 3
        elseif monId == 1 and not self.doorOpen then
            zoneA, zoneB = 1, 1
        elseif pZone == 3 and self.puz.escapeOpen then
            zoneA, zoneB = 3, 2
        elseif self.doorOpen then
            zoneA, zoneB = 1, 2
        else
            zoneA, zoneB = 1, 1
        end
    end

    local function zoneWps(z: number): { any }
        if z == 3 and #self.waypoints3 > 0 then
            return self.waypoints3
        elseif z == 2 and #self.waypoints2 > 0 then
            return self.waypoints2
        end
        return self.waypoints
    end

    local targetZone = zoneA
    if zoneA ~= zoneB then
        if mZone == zoneA or mZone == zoneB then
            local altZone = if mZone == zoneA then zoneB else zoneA
            local altBusy = 0
            for _, om in others do
                if zoneOf(om.pos.y, om.pos.z) == mZone then
                    altBusy += 1
                end
            end
            local crossChance = if altBusy > 0 then 0.44 else 0.28
            targetZone = if math.random() < crossChance then altZone else mZone
        else
            if otherZone == zoneA then
                targetZone = zoneB
            elseif otherZone == zoneB then
                targetZone = zoneA
            else
                targetZone = if math.random() < 0.62 then zoneA else zoneB
            end
        end
    end

    local wp = zoneWps(targetZone)
    if #wp == 0 then
        return self.mpos
    end

    local curM = self.monsters[monId]
    if curM ~= nil and curM.hospKind ~= nil then
        local hw = HospMod.pickWingWaypoint(self, curM)
        if hw ~= nil then return hw end
    end
    local curSec = sectorOf(targetZone, self.mpos.x, self.mpos.z)
    local crossZone = targetZone ~= mZone
    local maxD = if crossZone then 95 elseif wp == self.waypoints3 then 42 else 30

    local bestW = wp[math.random(1, #wp)]
    local bestScore = -1e9
    local samples = math.min(#wp, 32)
    for _ = 1, samples do
        local w = wp[math.random(1, #wp)]
        local d = dist2(self.mpos.x, self.mpos.z, w.x, w.z)
        local score = math.random() * 3.0
        if d < minD then
            score -= 45.0
        elseif d > maxD then
            score -= 22.0
        else
            score += math.min(d, 22.0) * 0.45
        end
        local wSec = sectorOf(targetZone, w.x, w.z)
        if wSec == curSec then
            score -= 28.0
        end
        if curM ~= nil then
            local rec = curM.lastSectors
            for ri = 1, #rec do
                if rec[ri] == wSec then
                    score -= (32.0 - (#rec - ri) * 5.0)
                end
            end
        end
        for _, om in others do
            local od = dist2(om.pos.x, om.pos.z, w.x, w.z)
            local otd = dist2(om.target.x, om.target.z, w.x, w.z)
            if od < 12.5 then
                score -= (12.5 - od) * 3.4
            elseif od > 18.0 then
                score += 10.0
            end
            if otd < 11.0 then
                score -= (11.0 - otd) * 3.2
            end
            if sectorOf(targetZone, om.target.x, om.target.z) == wSec then
                score -= 24.0
            end
        end
        if score > bestScore then
            bestScore = score
            bestW = w
        end
    end

    if curM ~= nil then
        local chosenSec = sectorOf(targetZone, bestW.x, bestW.z)
        curM.lastSectors[#curM.lastSectors + 1] = chosenSec
        if #curM.lastSectors > 4 then
            table.remove(curM.lastSectors, 1)
        end
    end
    return bestW
end

function CoopMod.stepPartner(self: any, dt: number)
    if not self.coopMode then
        return
    end
    local L3 = OPS.L3
    local sm = 1 - math.exp(-16 * dt)
    local ck = 1 - math.exp(-11 * dt)
    for _, rp in CoopMod.remotePlayers(self) do
        if (rp.reviveGraceT or 0) > 0 then
            rp.reviveGraceT = math.max(0, rp.reviveGraceT - dt)
        end
        if rp.downed then
            rp.downT = (rp.downT or 0) + dt
            rp.flashOn = false
            rp.glowHolding = false
            rp.flashRaise = 0
            rp.itemRaise = 0
            rp.crouchT = 0
            rp.walkAmp = 0
            rp.smoothPos.x = rp.smoothPos.x + (rp.pos.x - rp.smoothPos.x) * sm
            rp.smoothPos.y = rp.smoothPos.y + (rp.pos.y - rp.smoothPos.y) * sm
            rp.smoothPos.z = rp.smoothPos.z + (rp.pos.z - rp.smoothPos.z) * sm
            continue
        end
        rp.smoothPos.x = rp.smoothPos.x + (rp.pos.x - rp.smoothPos.x) * sm
        rp.smoothPos.y = rp.smoothPos.y + (rp.pos.y - rp.smoothPos.y) * sm
        rp.smoothPos.z = rp.smoothPos.z + (rp.pos.z - rp.smoothPos.z) * sm
        local dy = (rp.yaw - rp.smoothYaw) % (2 * math.pi)
        if dy > math.pi then dy -= 2 * math.pi end
        rp.smoothYaw = rp.smoothYaw + dy * sm
        rp.smoothPitch = rp.smoothPitch + (rp.pitch - rp.smoothPitch) * sm
        rp.flashRaise = rp.flashRaise + ((if (rp.flashOn or rp.glowHolding) then 1 else 0) - rp.flashRaise) * sm
        rp.itemRaise = rp.itemRaise + ((if rp.heldItem > 0 then 1 else 0) - rp.itemRaise) * sm
        local rpSpot = if rp.hidden and rp.hiddenSlot > 0 then self.closets[rp.hiddenSlot] else nil
        local rpUnderBench = rpSpot ~= nil and rpSpot.kind == "bench"
        rp.crouchT = (rp.crouchT or 0) + ((if rpUnderBench then 1 else 0) - (rp.crouchT or 0)) * ck
        if rp.id == 2 then
            L3.p2CrouchT = rp.crouchT
        end
        if rp.walkAmp > 0.02 and not rp.hidden and (self.phase == OPS.PHASE.play or LobbyMod.isActive(self)) then
            rp.walkT += rp.walkAmp * dt * 0.85
        end
        if rp.walkAmp > 0.25 and not rp.hidden and (self.phase == OPS.PHASE.play or LobbyMod.isActive(self)) then
            local bobR = if rp.sprinting then 13.5 else 7.6
            rp.walkBobPhase += bobR * dt
            rp.stepT += dt
            local rpWater = OPS.floorForY(rp.smoothPos.y) == 2 and OPS.isL3Z(self, rp.smoothPos.z) and not L3.isOnDrySpot(self, rp.smoothPos.x, rp.smoothPos.z)
            local stepIv = if rp.sprinting then 0.32 else 0.50
            if rp.stepT >= stepIv then
                rp.stepT = 0
                OPS.sfxAt(self, if rpWater then "waterStep" else "monStepPatrol", rp.smoothPos.x, rp.smoothPos.z, 12, if rpWater then 0.45 else 0.16, rp.smoothPos.y)
            end
        else
            rp.stepT = 0.35
        end
    end
end

function CoopMod.stepRemoteHazardsAndExit(self: any, dt: number): boolean
    local floorForY, dist2 = OPS.floorForY, OPS.dist2
    local remotes = CoopMod.remotePlayers(self)
    for _, rp in remotes do
        if not rp.hidden and not rp.downed then
            local rpWater = floorForY(rp.pos.y) == 2 and OPS.isL3Z(self, rp.pos.z) and not OPS.L3.isOnDrySpot(self, rp.pos.x, rp.pos.z)
            if rp.walkAmp > 0.25 and rpWater then
                rp.wadeT = (rp.wadeT or 0) + dt
                local iv = if rp.sprinting then 0.29 else 0.48
                if rp.wadeT >= iv then
                    rp.wadeT = 0
                    OPS.loudSound(self, rp.pos.x, rp.pos.z, 5.75, rp.pos.y)
                end
            else
                rp.wadeT = 0
            end
        end
    end
    for _, hz in self.hazards do
        local hitAny = not self.downed and math.abs(hz.pos.y - self.pos.y) < 1.2 and dist2(self.pos.x, self.pos.z, hz.pos.x, hz.pos.z) < 0.6
        local dMin = if self.downed then 99 else dist2(self.pos.x, self.pos.z, hz.pos.x, hz.pos.z)
        for _, rp in remotes do
            if not rp.hidden and not rp.downed and math.abs(hz.pos.y - rp.pos.y) < 1.2 and dist2(rp.pos.x, rp.pos.z, hz.pos.x, hz.pos.z) < 0.6 then
                hitAny = true
            end
            if not rp.downed then
                dMin = math.min(dMin, dist2(rp.pos.x, rp.pos.z, hz.pos.x, hz.pos.z))
            end
        end
        if hz.armed and hitAny then
            hz.armed = false
            local sndName = if hz.kind == 0 then "splash" else "crunch"
            OPS.playWorldSfx(self, sndName, hz.pos.x, hz.pos.y, hz.pos.z, 16, 0.9)
            local wasPatrol = self.mstate ~= OPS.MSTATE.hunt
            OPS.loudSound(self, hz.pos.x, hz.pos.z, 100, hz.pos.y)
            if wasPatrol then
                OPS.playWorldSfx(self, "huntCue", self.mpos.x, self.mpos.y, self.mpos.z, 60, 0.55)
            end
        elseif not hz.armed and dMin > 2.0 then
            hz.armed = true
        end
    end
    local enterZ = self.cfg.l3ExitWinZ
    local reachedHosp = not self.downed and floorForY(self.pos.y) == 2 and self.pos.z > enterZ
    if not reachedHosp and self.coopMode then
        for _, rp in CoopMod.remotePlayers(self) do
            if not rp.downed and floorForY(rp.pos.y) == 2 and rp.pos.z > enterZ then
                reachedHosp = true
                break
            end
        end
    end
    if self.puz.l3ExitOpen and reachedHosp then
        if not CoopMod.noCheckpoints(self) and self.checkpointLevel < 4 then
            self.checkpointLevel = 4
            self.cpNoticeT = 3.2
        end
    end
    return false
end

function CoopMod.evalRemoteStimAll(self: any, evalFn: any, tPos: any, pd: number, hearingFast: boolean,
    lightRate: number, ltx: number, ltz: number, directAggro: boolean, bestScore: number): (number, any, number, boolean, number, number, number, boolean)
    if not self.coopMode then
        return 0, tPos, pd, hearingFast, lightRate, ltx, ltz, directAggro
    end
    for _, rp in CoopMod.remotePlayers(self) do
        if rp.downed or (rp.reviveGraceT or 0) > 0 then continue end
        local rpMoving = not rp.hidden and rp.walkAmp > 0.15
        local cR, pdR, hearR, lrR, lxR, lzR, penR, dirR = evalFn(rp.pos.x, rp.pos.y, rp.pos.z,
            rp.yaw, rp.pitch, rp.flashOn, rp.hidden, rp.noiseLevel, rpMoving)
        if cR then
            return rp.id, tPos, pd, hearingFast, lightRate, ltx, ltz, directAggro
        end
        local sc = if hearR or lrR > 0 then (30 - pdR - penR) else -100
        if sc > bestScore or (self.mstate == OPS.MSTATE.hunt and self.mstateT > 8.0 and pdR < pd * 0.85 and (hearR or lrR > 0)) then
            bestScore = sc
            self.lastStimPid = rp.id
            tPos, pd, hearingFast = rp.pos, pdR, hearR
            lightRate, ltx, ltz, directAggro = lrR, lxR, lzR, dirR
        end
    end
    return 0, tPos, pd, hearingFast, lightRate, ltx, ltz, directAggro
end

function CoopMod.bestRemoteGlow(self: any, eye: any): any
    if not self.coopMode then return nil end
    local best, bestD = nil, math.huge
    for _, rp in CoopMod.remotePlayers(self) do
        if rp.glowHolding and not rp.hidden and not rp.downed then
            local d = OPS.dist2(eye.x, eye.z, rp.smoothPos.x, rp.smoothPos.z) + math.abs(eye.y - rp.smoothPos.y)
            if d < bestD then bestD = d; best = rp end
        end
    end
    return best
end

function CoopMod.bestRemoteFlash(self: any, eye: any): any
    if not self.coopMode then return nil end
    local best, bestD = nil, math.huge
    for _, rp in CoopMod.remotePlayers(self) do
        if rp.flashOn and not rp.hidden and not rp.downed then
            local d = OPS.dist2(eye.x, eye.z, rp.smoothPos.x, rp.smoothPos.z) + math.abs(eye.y - rp.smoothPos.y)
            if d < bestD then bestD = d; best = rp end
        end
    end
    return best
end

function CoopMod.prepareRemoteMeshes(self: any, AnimMod: any, emitGripFn: any, uboSize: number, eye: any?, fwd: any?): { any }
    local drawRemotes: { any } = {}
    local canDrawPartner = self.coopMode
        and (self.phase == OPS.PHASE.play or self.phase == OPS.PHASE.paused or self.phase == OPS.PHASE.dead or LobbyMod.isActive(self))
        and self.pipeP ~= nil and self.partnerVBuf ~= nil and self.partnerIBuf ~= nil and self.partnerIdxCount > 0
        and self.playerBones ~= nil
    if not canDrawPartner then
        return drawRemotes
    end
    REMOTE_FRAME_SEQ += 1
    local L3 = OPS.L3
    local meshes = self.viewMeshes
    local crowded = CoopMod.netCount(self) > 10
    local entries: { { rp: any, d2: number, dist: number, evalEvery: number, showItems: boolean } } = {}
    for _, rp in CoopMod.remotePlayers(self) do
        if not L3.showFloor(self, OPS.floorForY(rp.smoothPos.y), rp.smoothPos.z) then continue end
        if crowded and eye ~= nil and fwd ~= nil then
            local dcx = rp.smoothPos.x - eye.x
            local dcy = (rp.smoothPos.y + 1.0) - eye.y
            local dcz = rp.smoothPos.z - eye.z
            local d2 = dcx * dcx + dcy * dcy + dcz * dcz
            if d2 > 32 * 32 then continue end
            local cd = math.sqrt(d2)
            local dot = dcx * fwd.x + dcy * fwd.y + dcz * fwd.z
            if cd >= 3.5 and dot < -0.25 * cd then continue end
            entries[#entries + 1] = { rp = rp, d2 = d2, dist = cd, evalEvery = 1, showItems = true }
        else
            entries[#entries + 1] = { rp = rp, d2 = 0, dist = 0, evalEvery = 1, showItems = true }
        end
    end
    if crowded and #entries > 0 then
        table.sort(entries, function(a: any, b: any) return a.d2 < b.d2 end)
        while #entries > 16 do
            entries[#entries] = nil
        end
        for idx, e in entries do
            if idx <= 8 and e.dist <= 12 then
                e.evalEvery = 1
                e.showItems = true
            elseif e.dist <= 22 and idx <= 12 then
                e.evalEvery = 2
                e.showItems = false
            else
                e.evalEvery = 4
                e.showItems = false
            end
        end
    end
    for _, ent in entries do
        local rp = ent.rp
        local rpSpot = if not rp.downed and rp.hidden and rp.hiddenSlot > 0 then self.closets[rp.hiddenSlot] else nil
        local skId = math.clamp(math.floor(rp.skinId or 1), 1, 5)
        local sk = CoopMod.ensureSkin(skId) or CoopMod.SKINS[1]
        local rBones = if sk ~= nil and sk.bones ~= nil then sk.bones else self.playerBones
        local rImg: any = if sk ~= nil and sk.img ~= nil then sk.img else self.playerImg
        local rVBuf = if sk ~= nil and sk.fullVBuf ~= nil then sk.fullVBuf else self.partnerVBuf
        local rIBuf = if sk ~= nil and sk.fullIBuf ~= nil then sk.fullIBuf else self.partnerIBuf
        local rIdxCount = if sk ~= nil and sk.fullIdxCount > 0 then sk.fullIdxCount else self.partnerIdxCount
        local isSlot2 = (rp == self.partner)
        if isSlot2 then
            rp.uboStag = self.partnerUboStag
            rp.ubo = self.partnerUbo
            rp.world = self.partnerWorld
            rp.skin = self.partnerSkin
        end
        if rp.uboStag == nil then
            rp.uboStag = buffer.create(uboSize)
            rp.world = {}
            rp.skin = {}
            for bi = 1, #rBones do
                rp.world[bi] = Mat4.identity()
                rp.skin[bi] = Mat4.identity()
            end
        end
        local needEval = rp.ubo == nil or ent.evalEvery <= 1 or ((REMOTE_FRAME_SEQ + rp.id) % ent.evalEvery) == 0 or rp.lodLastDown ~= rp.downed
        local rSy, rCy = math.sin(rp.smoothYaw), math.cos(rp.smoothYaw)
        local rbx, rby, rbz = rp.smoothPos.x, rp.smoothPos.y, rp.smoothPos.z
        local inLocker = not rp.downed and rpSpot ~= nil and rpSpot.kind == "locker"
        if rp.downed then
            local rx, ry, rz = 0, -0.85, 0
            if needEval and L3.playerDying ~= nil then
                rx, ry, rz = AnimMod.sampleRootClamped(L3.playerDying, rp.downT or 0)
            end
            rbx = rp.smoothPos.x + rCy * rx + rSy * rz
            rby = rp.smoothPos.y + ry
            rbz = rp.smoothPos.z - rSy * rx + rCy * rz
            if needEval then
                Vector.xyz(rbx, rby, rbz):writeVec4(rp.uboStag, 0, 1.0)
                Vector.xyz(rSy, rCy, self.time):writeVec4(rp.uboStag, 16, 0)
                AnimMod.evalDyingPlayer(rBones, rp.world, rp.skin, rp.uboStag, L3.playerDying, rp.downT or 0)
            end
        else
            local crouchK = if inLocker then 0 else (rp.crouchT or 0)
            local walkA = if inLocker then 0 else rp.walkAmp
            local rRootY = 0
            if needEval and L3.playerWalk ~= nil and walkA > 0.01 and crouchK < 0.99 then
                local _, ry = AnimMod.sampleRoot(L3.playerWalk, rp.walkT)
                rRootY = ry * math.max(0, math.min(1, walkA)) * (1 - crouchK)
            end
            rRootY = rRootY + (-0.588 - rRootY) * crouchK
            if inLocker and rpSpot ~= nil then
                -- Keep remote player cleanly centered inside locker behind louver slats
                rbx = rpSpot.pos.x + (rpSpot.ox or 0) * 0.12
                rby = rpSpot.pos.y
                rbz = rpSpot.pos.z + (rpSpot.oz or 0) * 0.12
            else
                rbx = rp.smoothPos.x - rSy * 0.12 * crouchK
                rby = rp.smoothPos.y + rRootY
                rbz = rp.smoothPos.z - rCy * 0.12 * crouchK
            end
            if needEval then
                Vector.xyz(rbx, rby, rbz):writeVec4(rp.uboStag, 0, 1.0)
                Vector.xyz(rSy, rCy, self.time):writeVec4(rp.uboStag, 16, 0)
                AnimMod.evalRemotePlayer(rBones, rp.world, rp.skin, rp.uboStag,
                    L3.playerWalk, rp.walkT, rp.smoothPitch, walkA * (1 - crouchK), rp.walkBobPhase,
                    if inLocker then 0 else rp.flashRaise, if inLocker then 0 else rp.itemRaise, crouchK)
            end
        end
        rp.lodLastDown = rp.downed
        if rp.ubo == nil then
            rp.ubo = GPUBuffer.new({size = uboSize, usage = 'uniform', data = rp.uboStag})
        elseif needEval then
            rp.ubo:write(rp.uboStag, 0, 0, uboSize)
        end
        if (rp.bg == nil or rp.bgSkinId ~= skId) and rp.ubo ~= nil and rImg ~= nil and rImg.width > 0
            and self.wraithLayout ~= nil and self.wraithSampler ~= nil then
            rp.bg = GPUBindGroup.new({
                layout = self.wraithLayout,
                ubos = {{slot = 0, buffer = rp.ubo}},
                textures = {{slot = 1, view = rImg:view()}},
                samplers = {{slot = 2, sampler = self.wraithSampler}},
            })
            rp.bgSkinId = skId
            if isSlot2 then
                self.partnerUbo = rp.ubo
                self.partnerBG = rp.bg
            end
        end
        if ent.showItems and not rp.downed and meshes ~= nil and #rp.world >= 56 then
            if rp.glowHolding then
                local gm = meshes["leftGlow"]
                if gm ~= nil then
                    emitGripFn(self, gm, rp.world, rbx, rby, rbz, rCy, rSy, 26, 21, 19, 20, 24, 13, 0.004, -0.007)
                end
            elseif rp.flashOn then
                local lm = meshes["leftFlash"]
                if lm ~= nil then
                    emitGripFn(self, lm, rp.world, rbx, rby, rbz, rCy, rSy, 26, 21, 19, 20, 24, 13, 0.004, -0.007)
                end
            end
            if rp.heldItem > 0 then
                local im = if rp.heldItem == 9 then meshes["cureGun"]
                    elseif rp.heldItem == 10 then meshes["item3"]
                    else meshes["item" .. tostring(rp.heldItem)]
                if im ~= nil then
                    emitGripFn(self, im, rp.world, rbx, rby, rbz, rCy, rSy, 48, 56, 40, 41, 42, 45, 0.004, -0.007)
                end
            end
        end
        if rp.bg ~= nil then
            drawRemotes[#drawRemotes + 1] = { bg = rp.bg, vBuf = rVBuf, iBuf = rIBuf, idxCount = rIdxCount }
        end
    end
    return drawRemotes
end

local GUEST_NET: { [number]: { x: number, y: number, z: number, yaw: number, ok: boolean } } = {}

function CoopMod.getGuestNet(id: number)
    local gt = GUEST_NET[id]
    if gt == nil then
        gt = { x = 0, y = -20, z = 0, yaw = 0, ok = false }
        GUEST_NET[id] = gt
    end
    return gt
end

function CoopMod.smoothGuestMonster(m: any, dt: number)
    local gt = GUEST_NET[m.id]
    if gt ~= nil and gt.ok then
        local mk = 1 - math.exp(-16 * dt)
        m.pos.x = m.pos.x + (gt.x - m.pos.x) * mk
        m.pos.y = m.pos.y + (gt.y - m.pos.y) * mk
        m.pos.z = m.pos.z + (gt.z - m.pos.z) * mk
        local da = ((gt.yaw - m.headYaw) % (2 * math.pi))
        if da > math.pi then da -= 2 * math.pi end
        m.headYaw += da * mk
    end
end

local function inStairZone(self: any, x: number, z: number): boolean
    local c = self.cfg
    return x >= c.stairZoneXMin and z >= c.stairZoneZMin and z <= c.stairZoneZMax
end

local function ceilingBoxSolid(self: any, b: any, flBase: number): boolean
    if not b.collide or b.sy < 2.2 then
        return false
    end
    if flBase < 1.8 then
        if b.floor ~= 0 and b.floor ~= 1 then return false end
    else
        if b.floor == 1 then return false end
    end
    if b.tag == "door" and self.doorOpen then return false end
    if b.tag == "wsDoor" and self.puz.workshopUnlocked then return false end
    if b.tag == "escapeDoor" and self.puz.escapeOpen then return false end
    if b.tag == "l3VentDoor" and self.puz.l3VentOpen then return false end
    if b.tag == "l3CageDoor" and self.puz.l3CageOpen then return false end
    if b.tag == "l3UtilityDoor" and self.puz.l3UtilityOpen then return false end
    if b.tag == "l3HatchDoor" and self.puz.l3HatchOpen then return false end
    if b.tag == "l3ExitDoor" and self.puz.l3ExitOpen then return false end
    return true
end

local function collideCeiling(self: any, x: number, z: number, r: number, flBase: number): (number, number)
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
                        if b ~= nil and ceilingBoxSolid(self, b, flBase) then
                            local hx, hz = b.sx * 0.5, b.sz * 0.5
                            local dx, dz = x - b.x, z - b.z
                            if math.abs(dx) < hx + r and math.abs(dz) < hz + r then
                                local px = hx + r - math.abs(dx)
                                local pz = hz + r + 0.001 - math.abs(dz)
                                if px < pz then
                                    x = b.x + (if dx >= 0 then (hx + r) else -(hx + r))
                                else
                                    z = b.z + (if dz >= 0 then (hz + r + 0.001) else -(hz + r + 0.001))
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    x = math.max(0.5, math.min(self.cfg.maxX, x))
    z = math.max(0.5, math.min(self.cfg.maxZ, z))
    return x, z
end

local function ceilSpotOpen(self: any, fl: number, x: number, z: number): boolean
    if inStairZone(self, x, z) or x < 0.6 or x > self.cfg.maxX - 0.1 or z < 0.6 or z > self.cfg.maxZ - 0.1 then
        return false
    end
    local flBase = if fl == 2 then FLOOR_H else 0
    for _, b in self.boxes do
        if ceilingBoxSolid(self, b, flBase) and OPS.pointInBox(x, z, b, 0.36) then
            return false
        end
    end
    return true
end

function CoopMod.findWallFace(self: any, x: number, flBase: number, z: number, rad: number, exNx: number, exNz: number): (boolean, number, number, number, number)
    local fl = if flBase >= 1.8 then 2 else 1
    local bestD = rad
    local hit, bx, bz, bnx, bnz = false, x, z, 0, 0
    for _, b in self.boxes do
        if b.passable or b.sy < 2.4 or (b.tag ~= nil and b.tag ~= "") then
            continue
        end
        if b.sx < 1.2 and b.sz < 1.2 then
            continue
        end
        local matchF = (b.floor == 0) or (fl == 1 and b.floor == 1) or (fl >= 2 and b.floor >= 2)
        if not matchF or inStairZone(self, b.x, b.z) then
            continue
        end
        local hx, hz = b.sx * 0.5, b.sz * 0.5
        if b.sz >= 1.2 then
            local cz = math.max(b.z - hz + 0.36, math.min(b.z + hz - 0.36, z))
            for _, sgn in { -1, 1 } do
                if not ((exNx ~= 0 or exNz ~= 0) and (sgn * exNx) > 0.7) then
                    local fx = b.x + sgn * hx
                    local d = OPS.dist2(x, z, fx, cz)
                    if d < bestD and ceilSpotOpen(self, fl, fx + sgn * 0.55, cz) then
                        bestD = d
                        hit, bx, bz, bnx, bnz = true, fx, cz, sgn, 0
                    end
                end
            end
        end
        if b.sx >= 1.2 then
            local cx = math.max(b.x - hx + 0.36, math.min(b.x + hx - 0.36, x))
            for _, sgn in { -1, 1 } do
                if not ((exNx ~= 0 or exNz ~= 0) and (sgn * exNz) > 0.7) then
                    local fz = b.z + sgn * hz
                    local d = OPS.dist2(x, z, cx, fz)
                    if d < bestD and ceilSpotOpen(self, fl, cx, fz + sgn * 0.55) then
                        bestD = d
                        hit, bx, bz, bnx, bnz = true, cx, fz, 0, sgn
                    end
                end
            end
        end
    end
    return hit, bx, bz, bnx, bnz
end

local SURF_BY_ID: { [number]: any } = {}

function CoopMod.getSurf(id: number): any
    local ms = SURF_BY_ID[id]
    if ms == nil then
        ms = {
            mode = 0, descend = false, nx = 0, ny = 1, nz = 0, snx = 0, sny = 1, snz = 0,
            fx = 0, fy = 0, fz = 1, sfx = 0, sfy = 0, sfz = 1,
            t = 0, cd = 3.5 + id * 1.5, ang = 0, spin = 0,
        }
        SURF_BY_ID[id] = ms
    end
    return ms
end

function CoopMod.resetMonsterSurfaces()
    GUEST_NET = {}
    for i = 1, 3 do
        SURF_BY_ID[i] = {
            mode = 0, descend = false, nx = 0, ny = 1, nz = 0, snx = 0, sny = 1, snz = 0,
            fx = 0, fy = 0, fz = 1, sfx = 0, sfy = 0, sfz = 1,
            t = 0, cd = 3.5 + math.random() * 4.0, ang = 0, spin = 0,
        }
    end
end

function CoopMod.clearMonsterSurface(id: number)
    local ms = CoopMod.getSurf(id)
    ms.mode = 0; ms.descend = false
    ms.nx, ms.ny, ms.nz = 0, 1, 0; ms.snx, ms.sny, ms.snz = 0, 1, 0
    ms.t = 0; ms.cd = 8.0
end

function CoopMod.isSurfaceCrawl(id: number): boolean
    local ms = SURF_BY_ID[id]
    return ms ~= nil and ms.mode ~= 0
end

local function normSurfVec(x: number, y: number, z: number): (number, number, number)
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-4 then return 0, 1, 0 end
    return x / l, y / l, z / l
end

local function landOnFloorSmooth(self: any, m: any, ms: any, flBase: number, x: number, z: number, outNx: number, outNz: number)
    local cx, cz = OPS.collide(self, x, z, MON_R, flBase)
    ms.mode = 0
    ms.descend = false
    ms.nx, ms.ny, ms.nz = 0, 1, 0
    ms.sny = math.max(ms.sny, 0.08)
    ms.snx, ms.sny, ms.snz = normSurfVec(ms.snx, ms.sny, ms.snz)
    ms.t = 0
    ms.cd = 7.5 + math.random() * 6.5
    m.pos.x, m.pos.y, m.pos.z = cx, flBase, cz
    self.mpos = m.pos
    local fAng = math.atan2(outNx, outNz)
    if outNx == 0 and outNz == 0 then fAng = ms.ang end
    self.mheadYaw = fAng
    m.headYaw = fAng
    ms.fx, ms.fy, ms.fz = math.sin(fAng), 0, math.cos(fAng)
end

function CoopMod.stepMonsterSurface(self: any, dt: number, m: any, pd: number, nmLockHunt: boolean): boolean
    local ms = CoopMod.getSurf(m.id)
    local fl = if ms.mode == 0 then OPS.floorForY(self.mpos.y) else (ms.fl or OPS.floorForY(self.mpos.y))
    local flBase = if fl == 2 then FLOOR_H else 0
    local ceilY = flBase + WALLH - 0.04
    local nmMult = (if self.nightmare then 1.15 else 1.0) * (if CoopMod.hasMod(self, CoopMod.MOD_PARANOID) then 1.12 else 1.0)
    local st = self.mstate
    local wantDown = (st == OPS.MSTATE.peek) or nmLockHunt or inStairZone(self, self.mpos.x, self.mpos.z)

    if ms.mode == 0 then
        if wantDown then
            return false
        end
        ms.fl = fl
        ms.descend = false
        ms.nx, ms.ny, ms.nz = 0, 1, 0
        ms.fx, ms.fy, ms.fz = math.sin(self.mheadYaw), 0, math.cos(self.mheadYaw)
        ms.cd -= dt
        local canClimb = (st == OPS.MSTATE.patrol or st == OPS.MSTATE.search or st == OPS.MSTATE.investigate)
            or (st == OPS.MSTATE.hunt and pd > 8.0 and math.random() < 0.25)
        if ms.cd <= 0 and canClimb and math.abs(self.mpos.y - flBase) < 0.25 then
            local ok, wx, wz, nx, nz = CoopMod.findWallFace(self, self.mpos.x, flBase, self.mpos.z, 0.72, 0, 0)
            if ok then
                ms.mode = 1
                ms.descend = false
                ms.nx, ms.ny, ms.nz = nx, 0, nz
                ms.snx, ms.sny, ms.snz = normSurfVec(ms.snx + nx * 0.08, ms.sny, ms.snz + nz * 0.08)
                ms.t = 0
                ms.cd = 6.5 + math.random() * 5.5
                ms.ang = math.pi * 0.5 + (math.random() - 0.5) * 0.8
                ms.spin = (math.random() - 0.5) * 1.4
                local tx, tz = wx + nx * 0.06, wz + nz * 0.06
                m.pos = {
                    x = self.mpos.x + (tx - self.mpos.x) * 0.35,
                    y = flBase + 0.06,
                    z = self.mpos.z + (tz - self.mpos.z) * 0.35,
                }
                ms.fx, ms.fy, ms.fz = 0, 1, 0
                self.mpos = m.pos
                OPS.sfxAt(self, "monStepPatrol", m.pos.x, m.pos.z, 16, 0.45, m.pos.y)
            else
                ms.cd = 0.25
                return false
            end
        else
            return false
        end
    end

    local speed = if st == OPS.MSTATE.hunt then 4.60
        elseif st == OPS.MSTATE.investigate then 3.35
        elseif st == OPS.MSTATE.search then 2.45
        else 2.20
    if m.id == 2 and st ~= OPS.MSTATE.hunt then speed *= 0.92 end
    speed *= nmMult
    ms.t += dt

    if ms.mode == 1 then
        if wantDown or ms.t > ms.cd + 3.5 or (st == OPS.MSTATE.hunt and pd < 5.2 and ms.t > 1.2) then
            ms.descend = true
        end
        local nx, nz = ms.nx, ms.nz
        local hx, hz = -nz, nx
        if ms.descend then
            local downAng = -math.pi * 0.5
            local da = (downAng - ms.ang) % (2 * math.pi)
            if da > math.pi then da -= 2 * math.pi end
            ms.ang += da * math.min(1, dt * 6.0)
            speed *= 1.15
        elseif st == OPS.MSTATE.hunt or st == OPS.MSTATE.investigate then
            local hProj = (self.mtarget.x - self.mpos.x) * hx + (self.mtarget.z - self.mpos.z) * hz
            local desH = if hProj >= 0 then 1 else -1
            local weaveV = 0.72 * math.sin(self.time * 2.4 + m.id * 1.9)
            if ms.t > 2.2 and (pd < 5.5 or ms.t > 7.5) then weaveV = -0.92 end
            local wantAng = math.atan2(weaveV, desH * 0.85)
            local da = (wantAng - ms.ang) % (2 * math.pi)
            if da > math.pi then da -= 2 * math.pi end
            ms.ang += da * math.min(1, dt * 2.4)
        else
            if math.random() < dt * 0.75 then ms.spin = (math.random() - 0.5) * 2.0 end
            ms.ang += ms.spin * dt
            if self.mpos.y > ceilY - 0.65 then ms.ang += dt * 0.8 end
            if self.mpos.y < flBase + 0.75 then ms.ang -= dt * 0.8 end
        end
        local ca, sa = math.cos(ms.ang), math.sin(ms.ang)
        local fx, fy, fz = hx * ca, sa, hz * ca
        local flen = math.sqrt(fx * fx + fy * fy + fz * fz)
        if flen > 1e-4 then fx, fy, fz = fx / flen, fy / flen, fz / flen end
        ms.fx, ms.fy, ms.fz = fx, fy, fz
        local px = self.mpos.x + fx * speed * dt
        local py = self.mpos.y + fy * speed * dt
        local pz = self.mpos.z + fz * speed * dt

        if not ms.descend and py >= ceilY - 0.14 and fy > 0.04 and ms.t > 0.55
            and ceilSpotOpen(self, fl, px + nx * 0.55, pz + nz * 0.55) then
            ms.mode = 2; ms.descend = false
            ms.nx, ms.ny, ms.nz = 0, -1, 0
            ms.sny = math.min(ms.sny, -0.08)
            ms.snx, ms.sny, ms.snz = normSurfVec(ms.snx, ms.sny, ms.snz)
            ms.t = 0; ms.cd = 6.0 + math.random() * 5.0
            ms.ang = math.atan2(nx, nz) + (math.random() - 0.5) * 0.7
            ms.spin = (math.random() - 0.5) * 1.5
            ms.fx, ms.fy, ms.fz = nx, 0, nz
            m.pos = { x = px + nx * 0.14, y = ceilY - 0.03, z = pz + nz * 0.14 }
            self.mpos = m.pos
        elseif py <= flBase + 0.14 and (fy < -0.04 or ms.descend) and ms.t > 0.35 then
            landOnFloorSmooth(self, m, ms, flBase, px + nx * 0.18, pz + nz * 0.18, nx, nz)
            return false
        else
            py = math.max(flBase + 0.08, math.min(ceilY - 0.08, py))
            local ok, wx, wz, cnx, cnz = CoopMod.findWallFace(self, px, flBase, pz, 0.85, 0, 0)
            if ok and ceilSpotOpen(self, fl, wx + cnx * 0.52, wz + cnz * 0.52) then
                ms.nx, ms.ny, ms.nz = cnx, 0, cnz
                local pull = math.min(1, dt * 10.0)
                local tx, tz = wx + cnx * 0.06, wz + cnz * 0.06
                m.pos = {
                    x = self.mpos.x + (tx - self.mpos.x) * pull,
                    y = py,
                    z = self.mpos.z + (tz - self.mpos.z) * pull,
                }
                self.mpos = m.pos
            else
                -- Wall edge / doorway reached: stay cleanly on wall and turn horizontally back (or straight down if descending)
                if ms.descend then
                    ms.ang = -math.pi * 0.5
                else
                    ms.ang = math.atan2(sa, -ca)
                    ms.spin = -ms.spin
                end
                m.pos = { x = self.mpos.x, y = py, z = self.mpos.z }
                self.mpos = m.pos
            end
        end
        self.mheadYaw = math.atan2(ms.fx + ms.nx * 0.25, ms.fz + ms.nz * 0.25)
    elseif ms.mode == 2 then
        ms.nx, ms.ny, ms.nz = 0, -1, 0
        if wantDown or ms.t > ms.cd or (st == OPS.MSTATE.hunt and pd < 5.5 and ms.t > 1.3) then
            ms.descend = true
        end
        local curY = self.mpos.y + (ceilY - self.mpos.y) * math.min(1, dt * 12.0)

        if ms.descend then
            local okW, wx, wz, wnx, wnz = CoopMod.findWallFace(self, self.mpos.x, flBase, self.mpos.z, 10.0, 0, 0)
            if okW then
                local tx, tz = wx + wnx * 0.10, wz + wnz * 0.10
                local wantAng = math.atan2(tx - self.mpos.x, tz - self.mpos.z)
                local da = (wantAng - ms.ang) % (2 * math.pi)
                if da > math.pi then da -= 2 * math.pi end
                ms.ang += da * math.min(1, dt * 7.0)
                speed *= 1.18
                local fx, fz = math.sin(ms.ang), math.cos(ms.ang)
                ms.fx, ms.fy, ms.fz = fx, 0, fz
                local cx, cz = collideCeiling(self, self.mpos.x + fx * speed * dt, self.mpos.z + fz * speed * dt, 0.48, flBase)
                m.pos = { x = cx, y = curY, z = cz }
                self.mpos = m.pos
                local dWall = OPS.dist2(cx, cz, tx, tz)
                local moved = OPS.dist2(self.mpos.x - fx * speed * dt, self.mpos.z - fz * speed * dt, cx, cz)
                if dWall <= 0.52 and not inStairZone(self, cx, cz) then
                    ms.mode = 1; ms.descend = true
                    ms.nx, ms.ny, ms.nz = wnx, 0, wnz
                    ms.snx, ms.sny, ms.snz = normSurfVec(ms.snx + wnx * 0.08, ms.sny, ms.snz + wnz * 0.08)
                    ms.t = 0; ms.ang = -math.pi * 0.5
                    ms.fx, ms.fy, ms.fz = 0, -1, 0
                    m.pos = { x = cx + (wx + wnx * 0.06 - cx) * 0.35, y = ceilY - 0.08, z = cz + (wz + wnz * 0.06 - cz) * 0.35 }
                    self.mpos = m.pos
                elseif dWall < 1.25 and moved < 0.01 then
                    ms.ang += math.pi * 0.35
                end
            else
                -- Open room with no nearby wall: descend smoothly instead of teleporting
                curY = math.max(flBase, self.mpos.y - speed * dt)
                m.pos.y = curY
                self.mpos = m.pos
                if curY <= flBase + 0.08 then
                    landOnFloorSmooth(self, m, ms, flBase, self.mpos.x, self.mpos.z, math.sin(ms.ang), math.cos(ms.ang))
                    return false
                end
            end
        else
            if math.random() < dt * 0.65 then ms.spin = (math.random() - 0.5) * 1.9 end
            if st == OPS.MSTATE.hunt or st == OPS.MSTATE.investigate then
                local baseA = math.atan2(self.mtarget.x - self.mpos.x, self.mtarget.z - self.mpos.z)
                local wantAng = baseA + 0.95 * math.sin(self.time * 2.3 + m.id * 1.7)
                local da = (wantAng - ms.ang) % (2 * math.pi)
                if da > math.pi then da -= 2 * math.pi end
                ms.ang += da * math.min(1, dt * 2.2)
            else
                ms.ang += ms.spin * dt
            end
            local fx, fz = math.sin(ms.ang), math.cos(ms.ang)
            ms.fx, ms.fy, ms.fz = fx, 0, fz
            local prevX, prevZ = self.mpos.x, self.mpos.z
            local cx, cz = collideCeiling(self, prevX + fx * speed * dt, prevZ + fz * speed * dt, 0.55, flBase)
            local moved = OPS.dist2(prevX, prevZ, cx, cz)
            if inStairZone(self, cx, cz) then
                ms.descend = true
                m.pos = { x = prevX, y = curY, z = prevZ }
                self.mpos = m.pos
            elseif moved < speed * dt * 0.40 then
                local okW, wx, wz, wnx, wnz = CoopMod.findWallFace(self, cx, flBase, cz, 0.95, 0, 0)
                if okW and not inStairZone(self, cx, cz) and math.random() < 0.72 then
                    ms.mode = 1; ms.descend = (math.random() < 0.45)
                    ms.nx, ms.ny, ms.nz = wnx, 0, wnz
                    ms.snx, ms.sny, ms.snz = normSurfVec(ms.snx + wnx * 0.08, ms.sny, ms.snz + wnz * 0.08)
                    ms.t = 0; ms.ang = -math.pi * 0.5 + (math.random() - 0.5) * 0.65
                    ms.fx, ms.fy, ms.fz = 0, -1, 0
                    m.pos = { x = cx + (wx + wnx * 0.06 - cx) * 0.35, y = ceilY - 0.08, z = cz + (wz + wnz * 0.06 - cz) * 0.35 }
                    self.mpos = m.pos
                else
                    ms.ang += math.pi * (0.55 + math.random() * 0.5)
                    m.pos = { x = cx, y = curY, z = cz }
                    self.mpos = m.pos
                end
            else
                m.pos = { x = cx, y = curY, z = cz }
                self.mpos = m.pos
            end
        end
        self.mheadYaw = ms.ang
    end

    self.mNoProgT = 0
    self.mStepPhase += speed * dt
    local stride = if st == OPS.MSTATE.hunt then 1.30 else 1.05
    if self.mStepPhase > stride then
        self.mStepPhase = 0
        local ld = OPS.dist2(self.mpos.x, self.mpos.z, self.pos.x, self.pos.z) + math.abs(self.mpos.y - self.pos.y) * 1.6
        local maxR = if st == OPS.MSTATE.hunt then 15.5 else 10.5
        if ld < maxR then
            local amt = (1 - ld / maxR) * (if st == OPS.MSTATE.hunt then 0.65 else 0.34)
            self.stepShake = math.min(1.0, math.max(self.stepShake or 0, amt))
            self.stepShakeDir = -(self.stepShakeDir or 1)
        end
        OPS.sfxAt(self, if st == OPS.MSTATE.hunt then "monStepFast" else "monStepPatrol", self.mpos.x, self.mpos.z, 24, 0.85, self.mpos.y)
    end
    return true
end

function CoopMod.monsterPoseFrame(self: any, m: any, dt: number): (Mat4?, number, number, number, number, number, number)
    local ms = CoopMod.getSurf(m.id)
    local k = 1 - math.exp(-10.0 * dt)
    local tnx = if self.phase == OPS.PHASE.dead then 0 else (ms.nx :: number)
    local tny = if self.phase == OPS.PHASE.dead then 1 else (ms.ny :: number)
    local tnz = if self.phase == OPS.PHASE.dead then 0 else (ms.nz :: number)
    local tfx = if self.phase == OPS.PHASE.dead then 0 else (ms.fx :: number)
    local tfy = if self.phase == OPS.PHASE.dead then 0 else (ms.fy :: number)
    local tfz = if self.phase == OPS.PHASE.dead then 1 else (ms.fz :: number)
    ms.snx = ms.snx + (tnx - ms.snx) * k
    ms.sny = ms.sny + (tny - ms.sny) * k
    ms.snz = ms.snz + (tnz - ms.snz) * k
    local nl = math.sqrt(ms.snx * ms.snx + ms.sny * ms.sny + ms.snz * ms.snz)
    if nl > 1e-4 then ms.snx, ms.sny, ms.snz = ms.snx / nl, ms.sny / nl, ms.snz / nl else ms.snx, ms.sny, ms.snz = 0, 1, 0 end
    ms.sfx = ms.sfx + (tfx - ms.sfx) * k
    ms.sfy = ms.sfy + (tfy - ms.sfy) * k
    ms.sfz = ms.sfz + (tfz - ms.sfz) * k
    local fl = math.sqrt(ms.sfx * ms.sfx + ms.sfy * ms.sfy + ms.sfz * ms.sfz)
    if fl > 1e-4 then ms.sfx, ms.sfy, ms.sfz = ms.sfx / fl, ms.sfy / fl, ms.sfz / fl else ms.sfx, ms.sfy, ms.sfz = 0, 0, 1 end

    if self.phase == OPS.PHASE.dead or (ms.mode == 0 and ms.sny > 0.998) then
        return nil, 0, 1, 0, 0, 0, 0
    end
    local dotFN = ms.sfx * ms.snx + ms.sfy * ms.sny + ms.sfz * ms.snz
    local fx, fy, fz = ms.sfx - ms.snx * dotFN, ms.sfy - ms.sny * dotFN, ms.sfz - ms.snz * dotFN
    local fn = math.sqrt(fx * fx + fy * fy + fz * fz)
    if fn < 1e-3 then
        if math.abs(ms.sny) < 0.9 then fx, fy, fz = 0, 1, 0 else fx, fy, fz = 0, 0, 1 end
        local d2 = fx * ms.snx + fy * ms.sny + fz * ms.snz
        fx, fy, fz = fx - ms.snx * d2, fy - ms.sny * d2, fz - ms.snz * d2
        fn = math.sqrt(fx * fx + fy * fy + fz * fz)
    end
    fx, fy, fz = fx / fn, fy / fn, fz / fn
    local rx = ms.sny * fz - ms.snz * fy
    local ry = ms.snz * fx - ms.snx * fz
    local rz = ms.snx * fy - ms.sny * fx
    local rn = math.sqrt(rx * rx + ry * ry + rz * rz)
    if rn > 1e-4 then rx, ry, rz = rx / rn, ry / rn, rz / rn else rx, ry, rz = 1, 0, 0 end
    local frame = Mat4.values(
        rx, ry, rz, 0,
        ms.snx, ms.sny, ms.snz, 0,
        fx, fy, fz, 0,
        0, 0, 0, 1
    )
    return frame, ms.snx, ms.sny, ms.snz, rx, ry, rz
end

function CoopMod.monsterEye(self: any): (number, number, number, number)
    local ms = CoopMod.getSurf(OPS.L3.activeMonId or 1)
    local onSurf = ms.mode ~= 0
    local mxC = self.mpos.x + (if onSurf then ms.nx * 0.45 else 0)
    local myC = if onSurf then (self.mpos.y + ms.ny * 0.45) else (self.mpos.y + 1.0)
    local mzC = self.mpos.z + (if onSurf then ms.nz * 0.45 else 0)
    local mFl = if OPS.floorForY(self.mpos.y) == 2 then FLOOR_H else 0
    local losY = if onSurf then math.max(mFl - 1.1, math.min(mFl + WALLH - 1.65, myC - 1.45)) else self.mpos.y
    return mxC, myC, mzC, losY
end

function CoopMod.monsterSightRate(self: any, mxC: number, losY: number, mzC: number, px: number, py: number, pz: number, pd: number, los: boolean, activelyMoving: boolean): number
    if not self.signOn or not activelyMoving or not los
        or OPS.floorForY(py) ~= 1 or OPS.floorForY(self.mpos.y) ~= 1 or pd >= 18.0 then
        return 0
    end
    local ms = CoopMod.getSurf(OPS.L3.activeMonId or 1)
    local fx, fy, fz = math.sin(self.mheadYaw), 0, math.cos(self.mheadYaw)
    if ms.mode ~= 0 then
        fx, fy, fz = ms.fx * 0.82 + ms.nx * 0.57, ms.fy * 0.82 + ms.ny * 0.57, ms.fz * 0.82 + ms.nz * 0.57
    end
    local dtx, dty, dtz = px - mxC, (py + 1.2) - (losY + 1.45), pz - mzC
    local pd3 = math.max(0.01, math.sqrt(dtx * dtx + dty * dty + dtz * dtz))
    local dotF = (dtx * fx + dty * fy + dtz * fz) / pd3
    if dotF >= 0.36 or pd3 < 5.0 then
        return 1.65 + 1.85 * (1 - pd / 18.0)
    end
    return 0
end

function CoopMod.applyLevelUnlocks(self: any, level: number, openStairDoor: boolean)
    if level < 2 then return end
    for i, br in self.breakers do
        br.on = true
        br.leverAnim = 1
        local ledTag = "brLed" .. tostring(i)
        for _, b in self.boxes do
            if b.tag == ledTag then b.flag = 1 end
        end
    end
    self.breakersOn = #self.breakers
    self.signOn = true
    self.doorUnlocked = true
    if self.cfg.coop and self.monsters[2] ~= nil and self.monsters[2].pos.y < -1.0 then
        self.monsters[2].pos = { x = 40.5, y = 0, z = 7.5 }
        self.monsters[2].progPos = { x = 40.5, y = 0, z = 7.5 }
        self.monsters[2].target = { x = 31.5, y = 0, z = 7.5 }
    end
    if openStairDoor or level >= 3 then
        self.puz.swStairDone = true
        self.doorOpen = true
        OPS.shrinkTagged(self, "door", false)
        for _, b in self.boxes do
            if string.sub(b.tag, 1, 7) == "raidLed" or b.tag == "swStairLed1" or b.tag == "swStairLed2" then
                b.flag = 1
            end
        end
        RaidMod.syncMonitorDisplay(self)
    end
    if level < 3 then return end
    self.fuseScrewMask = 0
    self.puz.fuseCoverOpen = true
    self.puz.fuseInserted = true
    self.puz.workshopUnlocked = true
    self.puz.closetOpen = true
    self.puz.safeCodeOk = true
    self.puz.safeOpen = true
    self.puz.escapeChainCut = true
    self.puz.escapePlanksRemoved = true
    self.puz.deadboltUnlocked = true
    self.puz.swEscapeDone = true
    self.puz.escapeOpen = true
    OPS.shrinkTagged(self, "fuseCover", false)
    OPS.shrinkTagged(self, "wsChain", false)
    OPS.shrinkTagged(self, "wsDoor", false)
    OPS.shrinkTagged(self, "closetPlank", true)
    OPS.shrinkTagged(self, "safeDoor", true)
    OPS.shrinkTagged(self, "escapeChain", false)
    OPS.shrinkTagged(self, "escapePlank", false)
    OPS.shrinkTagged(self, "escapeDeadbolt", false)
    OPS.shrinkTagged(self, "escapeDoor", false)
    for _, b in self.boxes do
        if b.tag == "fuseCore" then
            b.x, b.y, b.z = self.cfg.fuseCorePos.x, self.cfg.fuseCorePos.y, self.cfg.fuseCorePos.z
            b.sx, b.sy, b.sz = 0.14, 0.22, 0.10
        elseif b.tag == "escapeSign" then
            b.flag = 3
        elseif b.tag == "swEscLed1" or b.tag == "swEscLed2" then
            b.flag = 1
        end
    end
    if level >= 4 then
        self.puz.l3ExitOpen = true
        OPS.shrinkTagged(self, "l3ExitDoor", false)
        for _, kc in self.keycards do kc.taken = true end
        self.keycardsHeld = self.cfg.keycardGoal
        for _, b in self.boxes do
            if b.tag == "l3ExitSign" then b.flag = 3
            elseif string.sub(b.tag, 1, 9) == "l3ExitLed" then b.flag = 1 end
        end
    end
end

function CoopMod.solvePeekPose(bones: any, world: { Mat4 }, skin: { Mat4 }, uboStag: buffer,
    stateT: number, t: number, animCrawl: number, ry: number, lxOff: number, lzOff: number)
    local grabK = math.max(0, math.min(1, (stateT - 0.05) / 0.38)) * (1 - animCrawl)
    if grabK <= 0.01 then
        return
    end
    local s = 1.52
    local bob = (ry - 0.18) * s
    local function normV(x: number, y: number, z: number): (number, number, number)
        local d = math.sqrt(x * x + y * y + z * z)
        if d < 1e-5 then return 0, 1, 0 end
        return x / d, y / d, z / d
    end
    local function basisMat(yx: number, yy: number, yz: number, rzx: number, rzy: number, rzz: number, px: number, py: number, pz: number): Mat4
        local uyx, uyy, uyz = normV(yx, yy, yz)
        local xx = uyy * rzz - uyz * rzy
        local xy = uyz * rzx - uyx * rzz
        local xz = uyx * rzy - uyy * rzx
        local uxx, uxy, uxz = normV(xx, xy, xz)
        local zx = uxy * uyz - uxz * uyy
        local zy = uxz * uyx - uxx * uyz
        local zz = uxx * uyy - uxy * uyx
        return Mat4.values(
            uxx, uxy, uxz, 0,
            uyx, uyy, uyz, 0,
            zx, zy, zz, 0,
            px, py, pz, 1
        )
    end
    local function blendRotMat(orig: Mat4, tgt: Mat4, alpha: number, px: number, py: number, pz: number): Mat4
        if alpha >= 0.995 then
            return Mat4.values(tgt.m11, tgt.m21, tgt.m31, 0, tgt.m12, tgt.m22, tgt.m32, 0, tgt.m13, tgt.m23, tgt.m33, 0, px, py, pz, 1)
        end
        local rx, ry2, rz = normV(orig.m11 + (tgt.m11 - orig.m11) * alpha, orig.m21 + (tgt.m21 - orig.m21) * alpha, orig.m31 + (tgt.m31 - orig.m31) * alpha)
        local ux, uy, uz = normV(orig.m12 + (tgt.m12 - orig.m12) * alpha, orig.m22 + (tgt.m22 - orig.m22) * alpha, orig.m32 + (tgt.m32 - orig.m32) * alpha)
        local fx, fy, fz = normV(ry2 * uz - rz * uy, rz * ux - rx * uz, rx * uy - ry2 * ux)
        ux, uy, uz = normV(fy * rz - fz * ry2, fz * rx - fx * rz, fx * ry2 - fy * rx)
        return Mat4.values(rx, ry2, rz, 0, ux, uy, uz, 0, fx, fy, fz, 0, px, py, pz, 1)
    end
    local function setBone(idx: number, m: Mat4)
        world[idx] = m
        Mat4.multiplyAffine(skin[idx], world[idx], bones[idx].ibm)
        skin[idx]:writeToBuffer(uboStag, 32 + (idx - 1) * 64)
    end

    -- 1. Slow creepy head scan & tilt peering straight into locker slats
    local hYaw = 0.30 * math.sin(t * 0.95)
    local hRoll = 0.22 * math.sin(t * 0.65 + 0.5)
    local hPitch = 0.12 + 0.05 * math.sin(t * 1.35)
    local nRot = Mat4.fromRotationY(hYaw * 0.5) * Mat4.fromRotationX(0.36) * Mat4.fromRotationZ(hRoll * 0.45)
    local hRot = Mat4.fromRotationY(hYaw) * Mat4.fromRotationX(hPitch) * Mat4.fromRotationZ(hRoll)
    local nW = world[6]
    setBone(6, blendRotMat(nW, nRot, grabK, nW.m14, nW.m24, nW.m34))
    Mat4.multiplyAffine(world[7], world[6], bones[7].localRest)
    local hW = world[7]
    setBone(7, blendRotMat(hW, hRot, grabK, hW.m14, hW.m24, hW.m34))

    -- 2. Two-bone arm IK: both hands reach out and grab the left & right edges of the locker vent frame
    local L1, L2 = 0.259, 0.223
    local armSpecs = {
        { 10, 11, 12, 13, 32,  1 }, -- Left arm (+X)
        { 34, 35, 36, 37, 56, -1 }, -- Right arm (-X)
    }
    for _, sp in armSpecs do
        local uIdx, fIdx, hIdx, cLo, cHi, side = sp[1], sp[2], sp[3], sp[4], sp[5], sp[6]
        local uW = world[uIdx]
        local sx, sy, sz = uW.m14, uW.m24, uW.m34
        local tx = side * (0.455 / s) - lxOff * (1 - animCrawl)
        local ty = (1.49 - bob) / s
        local tz = (0.855 / s) - lzOff * (1 - animCrawl)
        local dx, dy, dz = tx - sx, ty - sy, tz - sz
        local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
        local clD = math.max(0.14, math.min(L1 + L2 - 0.014, dist))
        local dirX, dirY, dirZ = dx / math.max(dist, 1e-4), dy / math.max(dist, 1e-4), dz / math.max(dist, 1e-4)
        -- Pole vector pointing elbows outward & down
        local px0, py0, pz0 = side * 0.85, -0.58, -0.22
        local dotP = px0 * dirX + py0 * dirY + pz0 * dirZ
        local ex0, ey0, ez0 = normV(px0 - dirX * dotP, py0 - dirY * dotP, pz0 - dirZ * dotP)
        local cosA = math.max(-0.98, math.min(0.98, (L1 * L1 + clD * clD - L2 * L2) / (2 * L1 * clD)))
        local sinA = math.sqrt(math.max(0, 1 - cosA * cosA))
        local ex = sx + (dirX * cosA + ex0 * sinA) * L1
        local ey = sy + (dirY * cosA + ey0 * sinA) * L1
        local ez = sz + (dirZ * cosA + ez0 * sinA) * L1
        local uTarget = basisMat(ex - sx, ey - sy, ez - sz, -side * 0.20, -0.82, -0.54, sx, sy, sz)
        setBone(uIdx, blendRotMat(uW, uTarget, grabK, sx, sy, sz))

        local uNow = world[uIdx]
        local enx, eny, enz = uNow.m14 + uNow.m12 * L1, uNow.m24 + uNow.m22 * L1, uNow.m34 + uNow.m32 * L1
        local fW = world[fIdx]
        local fTarget = basisMat(tx - enx, ty - eny, tz - enz, -side * 0.45, -0.65, -0.60, enx, eny, enz)
        setBone(fIdx, blendRotMat(fW, fTarget, grabK, enx, eny, enz))

        local fNow = world[fIdx]
        local hnx, hny, hnz = fNow.m14 + fNow.m12 * L2, fNow.m24 + fNow.m22 * L2, fNow.m34 + fNow.m32 * L2
        local hW2 = world[hIdx]
        local hTarget = basisMat(-side * 0.68, 0.14, 0.72, -side * 0.85, 0.0, -0.52, hnx, hny, hnz)
        setBone(hIdx, blendRotMat(hW2, hTarget, grabK, hnx, hny, hnz))

        for ci = cLo, cHi do
            local cb = bones[ci]
            if cb.parent > 0 then
                Mat4.multiplyAffine(world[ci], world[cb.parent], cb.localRest)
                Mat4.multiplyAffine(skin[ci], world[ci], cb.ibm)
                skin[ci]:writeToBuffer(uboStag, 32 + (ci - 1) * 64)
            end
        end
    end
end

local function navNodeForWorld(self: any, x: number, y: number, z: number): (number, number, number)
    local ix = math.max(0, math.min(NAV_W - 1, math.floor(x / NAV_STEP + 0.5)))
    local iz = math.max(0, math.min(NAV_H - 1, math.floor(z / NAV_STEP + 0.5)))
    local f: number
    if self.cfg.coop then
        f = if ix >= 114 and iz >= 18 and iz <= 35 then 1
            elseif ix >= 114 and iz >= 12 and iz <= 17 then 0
            elseif y >= 3.25 then 1
            else 0
    else
        f = if ix >= 90 and iz >= 30 and iz <= 41 then 1
            elseif ix >= 90 and iz >= 42 and iz <= 48 then 0
            elseif y >= 3.25 then 1
            else 0
    end
    return f, ix, iz
end

local function gateOpenById(self: any, gid: number, canOpenHosp: boolean?): boolean
    if gid >= 100 then
        if canOpenHosp then return true end
        local h = self.hosp
        local dr = if h ~= nil and h.hospDoors ~= nil then h.hospDoors[gid - 100] else nil
        return dr == nil or dr.open == true
    end
    if gid == 1 then return self.doorOpen
    elseif gid == 2 then return self.puz.workshopUnlocked
    elseif gid == 3 then return self.puz.escapeOpen
    elseif gid == 4 then return self.puz.l3UtilityOpen
    elseif gid == 5 then return self.puz.l3CageOpen
    elseif gid == 6 then return self.puz.l3VentOpen
    elseif gid == 7 then return self.puz.l3HatchOpen
    elseif gid == 8 then return self.puz.l3ExitOpen
    elseif gid >= 11 and gid <= 14 then return (self.hosp == nil) or (self.hosp.activeFuse ~= (gid - 10))
    elseif gid == 15 then return self.hosp == nil or self.hosp.secDoorOpen
    elseif gid == 16 then return self.hosp == nil or self.hosp.vaultOpen
    elseif gid == 17 then return self.hosp ~= nil and self.hosp.frontDoorOpen
    end
    return true
end

local function isNavWalkable(self: any, f: number, ix: number, iz: number, canOpenHosp: boolean?): boolean
    if ix < 0 or ix >= NAV_W or iz < 0 or iz >= NAV_H then
        return false
    end
    local idx = f * NAV_CELLS + iz * NAV_W + ix + 1
    if self.navBlocked[idx] then
        return false
    end
    local gid = self.navGate[idx] or 0
    if gid > 0 and not gateOpenById(self, gid, canOpenHosp) then
        return false
    end
    return true
end

local function snapToWalkable(self: any, f: number, ix: number, iz: number, wx: number, wz: number, canOpenHosp: boolean?): (number, number)
    if isNavWalkable(self, f, ix, iz, canOpenHosp) then
        return ix, iz
    end
    local bestD = math.huge
    local bx, bz = ix, iz
    for rad = 1, 5 do
        for dz = -rad, rad do
            for dx = -rad, rad do
                local nx, nz = ix + dx, iz + dz
                if isNavWalkable(self, f, nx, nz, canOpenHosp) then
                    local d = OPS.dist2(wx, wz, nx * NAV_STEP, nz * NAV_STEP)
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

function CoopMod.steerAroundProps(self: any, sx: number, sz: number, tx: number, tz: number, y: number): (number, number)
    local pad = MON_R
    if OPS.segmentBlocked(self, sx, sz, tx, tz, pad, y) == nil then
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
        local hit = OPS.segmentBlocked(self, sx, sz, px, pz, pad - 0.02, y)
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

local NAV_TOTAL = NAV_CELLS * 2
local NAV_MEMO: any = {
    stamp = 0,
    mark = table.create(NAV_TOTAL, 0),
    parent = table.create(NAV_TOTAL, 0),
    queue = table.create(NAV_TOTAL, 0),
    paths = {},
}
function CoopMod.clearPathMemo()
    NAV_MEMO.paths = {}
end
function CoopMod.clearPathMemoFor(monId: number)
    NAV_MEMO.paths[monId] = nil
end
function CoopMod.nudgeToOpenNav(self: any, x: number, y: number, z: number, canOpenHosp: boolean?): (number, number)
    local f, ix, iz = navNodeForWorld(self, x, y, z)
    local bestD, bestX, bestZ = math.huge, x, z
    for rad = 1, 4 do
        for dz = -rad, rad do
            for dx = -rad, rad do
                local nx, nz = ix + dx, iz + dz
                if isNavWalkable(self, f, nx, nz, canOpenHosp) then
                    local openAdj = 0
                    for _, d in DIRS8 do
                        if isNavWalkable(self, f, nx + d[1], nz + d[2], canOpenHosp) then
                            openAdj += 1
                        end
                    end
                    if openAdj >= 6 then
                        local wx, wz = nx * NAV_STEP, nz * NAV_STEP
                        local d = OPS.dist2(x, z, wx, wz)
                        if d > 0.35 and d < bestD then
                            bestD, bestX, bestZ = d, wx, wz
                        end
                    end
                end
            end
        end
        if bestD < math.huge then
            return bestX, bestZ
        end
    end
    local bx, bz = snapToWalkable(self, f, ix, iz, x, z, canOpenHosp)
    if isNavWalkable(self, f, bx, bz, canOpenHosp) then
        return bx * NAV_STEP, bz * NAV_STEP
    end
    return x, z
end

local function gateStateKey(self: any): number
    local p = self.puz
    return (if self.doorOpen then 1 else 0)
        + (if p.workshopUnlocked then 2 else 0)
        + (if p.escapeOpen then 4 else 0)
        + (if p.l3UtilityOpen then 8 else 0)
        + (if p.l3CageOpen then 16 else 0)
        + (if p.l3VentOpen then 32 else 0)
        + (if p.l3HatchOpen then 64 else 0)
        + (if p.l3ExitOpen then 128 else 0)
        + (if self.hosp ~= nil then (self.hosp.activeFuse * 256 + (if self.hosp.secDoorOpen then 2048 else 0) + (if self.hosp.vaultOpen then 4096 else 0)) else 0)
end

function CoopMod.nextMazeStep(self: any, sx: number, sy: number, sz: number, tx: number, ty: number, tz: number): (number, number)
    local canOpenHosp = (self.activeMonHospKind or 0) == 2
    local sf, sRawX, sRawZ = navNodeForWorld(self, sx, sy, sz)
    local tf, tRawX, tRawZ = navNodeForWorld(self, tx, ty, tz)
    if sf == tf and math.abs(sy - ty) < 1.2 and OPS.segmentBlocked(self, sx, sz, tx, tz, MON_R, sy) == nil then
        return tx, tz
    end
    local sxCell, szCell = snapToWalkable(self, sf, sRawX, sRawZ, sx, sz, canOpenHosp)
    local txCell, tzCell = snapToWalkable(self, tf, tRawX, tRawZ, tx, tz, canOpenHosp)
    if sf == tf and sxCell == txCell and szCell == tzCell then
        return CoopMod.steerAroundProps(self, sx, sz, tx, tz, sy)
    end
    local monId: number = OPS.L3.activeMonId or 1
    local gKey = gateStateKey(self) + (if canOpenHosp then 8192 else 0)
    local ce = NAV_MEMO.paths[monId]
    if ce ~= nil and self.time < ce.expTime and ce.gateKey == gKey and ce.sf == sf and ce.tf == tf
        and math.abs(ce.tx - txCell) <= 1 and math.abs(ce.tz - tzCell) <= 1
        and OPS.dist2(sx, sz, ce.sx, ce.sz) < 1.20 and OPS.dist2(sx, sz, ce.nextX, ce.nextZ) > 0.35 then
        return ce.nextX, ce.nextZ
    end
    NAV_MEMO.stamp += 1
    local stamp = NAV_MEMO.stamp
    local mark = NAV_MEMO.mark
    local parent = NAV_MEMO.parent
    local queue = NAV_MEMO.queue
    if stamp > 1000000000 then
        mark = table.create(NAV_TOTAL, 0)
        NAV_MEMO.mark = mark
        NAV_MEMO.stamp = 1
        stamp = 1
    end
    local tIdx = tf * NAV_CELLS + tzCell * NAV_W + txCell + 1
    local sIdx = sf * NAV_CELLS + szCell * NAV_W + sxCell + 1
    mark[tIdx] = stamp
    parent[tIdx] = tIdx
    local head, tail = 1, 1
    queue[1] = tIdx
    local found = false
    while head <= tail and head <= 18000 do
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
            if isNavWalkable(self, cf, nx, nz, canOpenHosp) then
                if dx == 0 or dz == 0 or (isNavWalkable(self, cf, cx + dx, cz, canOpenHosp) and isNavWalkable(self, cf, cx, cz + dz, canOpenHosp)) then
                    local nIdx = cf * NAV_CELLS + nz * NAV_W + nx + 1
                    if mark[nIdx] ~= stamp then
                        mark[nIdx] = stamp
                        parent[nIdx] = cur
                        tail += 1
                        queue[tail] = nIdx
                    end
                end
            end
        end
        if self.doorOpen then
            local c = self.cfg
            local loZ, hiZ, xMin, xMax = c.stairBridgeLowZ, c.stairBridgeHiZ, c.stairBridgeXMin, c.stairBridgeXMax
            if cf == 0 and cz == loZ and cx >= xMin and cx <= xMax and isNavWalkable(self, 1, cx, hiZ, canOpenHosp) then
                local nIdx = NAV_CELLS + hiZ * NAV_W + cx + 1
                if mark[nIdx] ~= stamp then
                    mark[nIdx] = stamp
                    parent[nIdx] = cur
                    tail += 1
                    queue[tail] = nIdx
                end
            elseif cf == 1 and cz == hiZ and cx >= xMin and cx <= xMax and isNavWalkable(self, 0, cx, loZ, canOpenHosp) then
                local nIdx = loZ * NAV_W + cx + 1
                if mark[nIdx] ~= stamp then
                    mark[nIdx] = stamp
                    parent[nIdx] = cur
                    tail += 1
                    queue[tail] = nIdx
                end
            end
        end
    end
    local resX: number, resZ: number = 0, 0
    if not found or mark[sIdx] ~= stamp or parent[sIdx] == sIdx then
        resX, resZ = CoopMod.steerAroundProps(self, sx, sz, tx, tz, sy)
    else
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
            elseif nf == sf and OPS.segmentBlocked(self, sx, sz, wx, wz, MON_R, sy) == nil then
                bestX, bestZ = wx, wz
            else
                break
            end
            if cur == tIdx or mark[cur] ~= stamp or parent[cur] == cur then
                break
            end
            cur = parent[cur]
        end
        if haveBest then
            resX, resZ = bestX, bestZ
        else
            resX, resZ = CoopMod.steerAroundProps(self, sx, sz, tx, tz, sy)
        end
    end
    NAV_MEMO.paths[monId] = {
        gateKey = gKey, sf = sf, tf = tf, tx = txCell, tz = tzCell,
        sx = sx, sz = sz, nextX = resX, nextZ = resZ,
        expTime = self.time + (if found then 0.28 else 0.70),
    }
    return resX, resZ
end

CoopMod.SKIN_NAMES = { "REMY", "SUIT", "DENIM", "CASUAL", "DARK" }
CoopMod.SKINS = {} :: { [number]: any }
CoopMod.NAME_TAGS = {} :: { any }
CoopMod.skinId = 1
CoopMod.playerName = "PLAYER"
CoopMod.editingName = false

local function safeIdxCount(sz: number): number
    local c = math.floor(sz / 2)
    if (c % 3) ~= 0 then
        c -= (c % 3)
    end
    return c
end

local SKIN_LOADER: { context: Context?, loadSkel: ((buffer) -> any)? }? = nil

function CoopMod.ensureSkin(sid: number): any?
    local id = math.clamp(math.floor(sid), 1, #CoopMod.SKIN_NAMES)
    if CoopMod.SKINS[id] ~= nil then
        return CoopMod.SKINS[id]
    end
    local ldr = SKIN_LOADER
    if id <= 1 or ldr == nil then
        return CoopMod.SKINS[1]
    end
    local ctx = ldr.context
    local loadSkelFn = ldr.loadSkel
    if ctx == nil or loadSkelFn == nil then
        return CoopMod.SKINS[1]
    end
    local pre = "skin" .. tostring(id)
    local sv = ctx:blob(pre .. "Verts")
    local ssk = ctx:blob(pre .. "Skel")
    local sbi = ctx:blob(pre .. "BodyIdx")
    local sai = ctx:blob(pre .. "ArmsIdx")
    local sfi = ctx:blob(pre .. "FullIdx")
    local simg = ctx:image(pre .. "Albedo")
    if sv ~= nil and ssk ~= nil and sbi ~= nil and sai ~= nil and sfi ~= nil and simg ~= nil then
        local svb = GPUBuffer.new({size = sv.size, usage = 'vertex', data = sv.data, immutable = true})
        CoopMod.SKINS[id] = {
            id = id, name = CoopMod.SKIN_NAMES[id], bones = loadSkelFn(ssk.data),
            bodyVBuf = svb,
            bodyIBuf = GPUBuffer.new({size = sbi.size, usage = 'index', data = sbi.data, immutable = true}),
            bodyIdxCount = safeIdxCount(sbi.size),
            armsVBuf = svb,
            armsIBuf = GPUBuffer.new({size = sai.size, usage = 'index', data = sai.data, immutable = true}),
            armsIdxCount = safeIdxCount(sai.size),
            fullVBuf = svb,
            fullIBuf = GPUBuffer.new({size = sfi.size, usage = 'index', data = sfi.data, immutable = true}),
            fullIdxCount = safeIdxCount(sfi.size),
            img = simg,
        }
    end
    return CoopMod.SKINS[id] or CoopMod.SKINS[1]
end

function CoopMod.applyLocalSkin(self: any, sid: number)
    local id = math.clamp(math.floor(sid), 1, #CoopMod.SKIN_NAMES)
    CoopMod.skinId = id
    local sk = CoopMod.ensureSkin(id) or CoopMod.SKINS[1]
    if sk == nil then return end
    self.playerBones = sk.bones
    self.playerVBuf = sk.bodyVBuf
    self.playerIBuf = sk.bodyIBuf
    self.playerIdxCount = sk.bodyIdxCount
    self.armsVBuf = sk.armsVBuf
    self.armsIBuf = sk.armsIBuf
    self.armsIdxCount = sk.armsIdxCount
    self.playerImg = sk.img
    self.playerBG = nil
    self.armsBG = nil
    if self.wraithLayout ~= nil and self.wraithSampler ~= nil and sk.img.width > 0 then
        if self.playerUbo ~= nil then
            self.playerBG = GPUBindGroup.new({
                layout = self.wraithLayout,
                ubos = {{slot = 0, buffer = self.playerUbo}},
                textures = {{slot = 1, view = sk.img:view()}},
                samplers = {{slot = 2, sampler = self.wraithSampler}},
            })
        end
        if self.armsUbo ~= nil then
            self.armsBG = GPUBindGroup.new({
                layout = self.wraithLayout,
                ubos = {{slot = 0, buffer = self.armsUbo}},
                textures = {{slot = 1, view = sk.img:view()}},
                samplers = {{slot = 2, sampler = self.wraithSampler}},
            })
        end
    end
end

function CoopMod.setLocalProfile(self: any, sid: number, name: string)
    CoopMod.playerName = safePlayerName(name, "PLAYER")
    CoopMod.applyLocalSkin(self, sid)
end

function CoopMod.saveLocalProfile(self: any)
    if self.vmNetCmd ~= nil then
        self.vmNetCmd.value = "pref:" .. tostring(CoopMod.skinId) .. ":" .. safePlayerName(CoopMod.playerName, "PLAYER")
    end
end

function CoopMod.initSkins(self: any, context: any, loadSkelFn: any, pBones: any, pImg: any)
    SKIN_LOADER = { context = context, loadSkel = loadSkelFn }
    CoopMod.SKINS[1] = {
        id = 1, name = CoopMod.SKIN_NAMES[1], bones = pBones,
        bodyVBuf = self.playerVBuf, bodyIBuf = self.playerIBuf, bodyIdxCount = self.playerIdxCount,
        armsVBuf = self.armsVBuf, armsIBuf = self.armsIBuf, armsIdxCount = self.armsIdxCount,
        fullVBuf = self.partnerVBuf, fullIBuf = self.partnerIBuf, fullIdxCount = self.partnerIdxCount,
        img = pImg,
    }
    CoopMod.applyLocalSkin(self, CoopMod.skinId or 1)
end

function CoopMod.getSkinAsset(_self: any, sid: number): any?
    local sk = CoopMod.ensureSkin(sid) or CoopMod.SKINS[1]
    if sk == nil then
        return nil
    end
    return {
        vBuf = sk.fullVBuf,
        fullIBuf = sk.fullIBuf,
        fullIdxCount = sk.fullIdxCount,
        img = sk.img,
        bones = sk.bones,
    }
end

local PREVIEW_STATE: { ubo: GPUBuffer?, stag: buffer?, bg: GPUBindGroup?, skinId: number, world: { Mat4 }, skin: { Mat4 } } = {
    ubo = nil, stag = nil, bg = nil, skinId = 0, world = {}, skin = {},
}

function CoopMod.populatePreviewAndTags(self: any, AnimMod: any, drawRemotes: { any }, uboSize: number, fogD: number,
    eye: any, fwd: any, right: any, up: any, focal: number, w: number, h: number)
    CoopMod.NAME_TAGS = {}
    local function pushTag(wx: number, wy: number, wz: number, text: string, downed: boolean)
        local rx, ry, rz = wx - eye.x, wy - eye.y, wz - eye.z
        local zc = rx * fwd.x + ry * fwd.y + rz * fwd.z
        if zc <= 0.25 or zc >= 18.0 then return end
        local xc = rx * right.x + ry * right.y + rz * right.z
        local yc = rx * up.x + ry * up.y + rz * up.z
        local sx = w * 0.5 + xc * focal / zc
        local sy = h * 0.5 - yc * focal / zc
        if sx < -120 or sx > w + 120 or sy < -60 or sy > h + 60 then return end
        local fogAlpha = math.exp(-fogD * 0.52 * zc)
        local edgeAlpha = if zc > 14.0 then math.clamp((18.0 - zc) / 4.0, 0, 1) else 1.0
        local alpha = math.clamp(fogAlpha * edgeAlpha, 0, 1)
        if alpha < 0.05 then return end
        CoopMod.NAME_TAGS[#CoopMod.NAME_TAGS + 1] = {
            text = text, sx = sx, sy = sy, alpha = alpha, downed = downed,
        }
    end
    local L3 = OPS.L3
    local isCharPreview = self.phase == OPS.PHASE.menu and self.menuSub == "character"
    if isCharPreview and self.pipeP ~= nil and self.wraithLayout ~= nil and self.wraithSampler ~= nil then
        local sk = CoopMod.ensureSkin(CoopMod.skinId) or CoopMod.SKINS[1]
        if sk ~= nil and sk.fullVBuf ~= nil and sk.fullIBuf ~= nil and sk.fullIdxCount > 0 and sk.img.width > 0 then
            if PREVIEW_STATE.stag == nil then
                PREVIEW_STATE.stag = buffer.create(uboSize)
                for bi = 1, 67 do
                    PREVIEW_STATE.world[bi] = Mat4.identity()
                    PREVIEW_STATE.skin[bi] = Mat4.identity()
                end
            end
            local stag = PREVIEW_STATE.stag :: buffer
            local px, py, pz = 5.7, 0.0, 13.7
            local pYaw = math.pi + math.sin(self.time * 0.55) * 0.35 + self.time * 0.65
            Vector.xyz(px, py, pz):writeVec4(stag, 0, 1.0)
            Vector.xyz(math.sin(pYaw), math.cos(pYaw), self.time):writeVec4(stag, 16, 0)
            AnimMod.evalRemotePlayer(sk.bones, PREVIEW_STATE.world, PREVIEW_STATE.skin, stag,
                L3.playerWalk, 0, 0, 0.04, self.time * 2.2, 0, 0, 0)
            if PREVIEW_STATE.ubo == nil then
                PREVIEW_STATE.ubo = GPUBuffer.new({size = uboSize, usage = 'uniform', data = stag})
            else
                (PREVIEW_STATE.ubo :: GPUBuffer):write(stag, 0, 0, uboSize)
            end
            if PREVIEW_STATE.bg == nil or PREVIEW_STATE.skinId ~= sk.id then
                PREVIEW_STATE.bg = GPUBindGroup.new({
                    layout = self.wraithLayout,
                    ubos = {{slot = 0, buffer = PREVIEW_STATE.ubo :: GPUBuffer}},
                    textures = {{slot = 1, view = sk.img:view()}},
                    samplers = {{slot = 2, sampler = self.wraithSampler}},
                })
                PREVIEW_STATE.skinId = sk.id
            end
            if PREVIEW_STATE.bg ~= nil then
                drawRemotes[#drawRemotes + 1] = {
                    bg = PREVIEW_STATE.bg, vBuf = sk.fullVBuf, iBuf = sk.fullIBuf, idxCount = sk.fullIdxCount,
                }
            end
            pushTag(px, py + 1.92, pz, safePlayerName(CoopMod.playerName, "PLAYER"), false)
        end
    elseif self.coopMode and (self.phase == OPS.PHASE.play or self.phase == OPS.PHASE.paused or self.phase == OPS.PHASE.dead or LobbyMod.isActive(self)) then
        local crowded = CoopMod.netCount(self) > 10
        local tagCands: { { d2: number, x: number, y: number, z: number, nm: string, downed: boolean } } = {}
        for _, rp in CoopMod.remotePlayers(self) do
            local rpSpot = if not rp.downed and rp.hidden and rp.hiddenSlot > 0 then self.closets[rp.hiddenSlot] else nil
            local inLocker = rpSpot ~= nil and rpSpot.kind == "locker"
            if not L3.showFloor(self, OPS.floorForY(rp.smoothPos.y), rp.smoothPos.z) then continue end
            if math.abs(rp.smoothPos.y - self.pos.y) > 2.6 then continue end
            local crouchK = if inLocker then 0 else (rp.crouchT or 0)
            local visY = if inLocker and rpSpot ~= nil then (rpSpot.pos.y + 1.54) else ((rp.smoothPos.y + 1.94 + (1.38 - 1.94) * crouchK) - 0.16)
            local labelY = if rp.downed then (rp.smoothPos.y + 0.62) elseif inLocker and rpSpot ~= nil then (rpSpot.pos.y + 2.05) else (rp.smoothPos.y + 1.94 + (1.38 - 1.94) * crouchK)
            local visX = if inLocker and rpSpot ~= nil then rpSpot.pos.x else rp.smoothPos.x
            local visZ = if inLocker and rpSpot ~= nil then rpSpot.pos.z else rp.smoothPos.z
            local dcx, dcy, dcz = visX - eye.x, visY - eye.y, visZ - eye.z
            local d2 = dcx * dcx + dcy * dcy + dcz * dcz
            if d2 > 18 * 18 then continue end
            if not OPS.segmentBlocked3D(self, eye.x, eye.y, eye.z, visX, visY, visZ) then
                local nm = safePlayerName(rp.name, if rp.id == 1 then "HOST" else ("P" .. tostring(rp.id)))
                if rp.downed then nm = "[DOWNED] " .. nm end
                if crowded then
                    if d2 <= 16 * 16 then
                        tagCands[#tagCands + 1] = { d2 = d2, x = visX, y = labelY, z = visZ, nm = nm, downed = rp.downed == true }
                    end
                else
                    pushTag(visX, labelY, visZ, nm, rp.downed == true)
                end
            end
        end
        if crowded and #tagCands > 0 then
            table.sort(tagCands, function(a: any, b: any) return a.d2 < b.d2 end)
            for ti = 1, math.min(8, #tagCands) do
                local t = tagCands[ti]
                pushTag(t.x, t.y, t.z, t.nm, t.downed)
            end
        end
    end
    RaidMod.pushWorldTags(self, eye, pushTag)
    LobbyMod.pushTags(self, eye, pushTag)
end

CoopMod.pickSafeExit = RaidMod.pickSafeExit

return CoopMod
