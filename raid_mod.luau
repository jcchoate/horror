-- Modifiers, Randomizer, Post-Run Summary, Floor 1 Rolling Raid, Lived-In Notes/Split Codes & Drop 3 Extensions

local RaidMod: any = {}
local MapsMod: any = require("maps_mod")
local OPS: any = {}
local COOP: any = {}

RaidMod.Maps = MapsMod
RaidMod.cycleMapOption = MapsMod.cycleOption
RaidMod.mapMenuLabel = MapsMod.menuLabel
RaidMod.advanceAutoMap = MapsMod.advanceAutoMap
RaidMod.sectorLabel = MapsMod.sectorLabel
RaidMod.computerMesh = nil

function RaidMod.loadComputerMesh(blobData: buffer)
    if blobData == nil then return end
    local vCount = buffer.readu32(blobData, 0)
    local tCount = buffer.readu32(blobData, 4)
    local vBase = 8
    local iBase = vBase + vCount * 24
    local mBase = iBase + tCount * 6
    local verts: { number } = {}
    local mf: { number } = {}
    for t = 0, tCount - 1 do
        local matId = buffer.readu8(blobData, mBase + t)
        mf[t * 2 + 1] = matId
        mf[t * 2 + 2] = 0
        for k = 0, 2 do
            local vi = buffer.readu16(blobData, iBase + (t * 3 + k) * 2)
            local vo = vBase + vi * 24
            local o = t * 24 + k * 8
            verts[o + 1] = buffer.readf32(blobData, vo + 0)
            verts[o + 2] = buffer.readf32(blobData, vo + 4)
            verts[o + 3] = buffer.readf32(blobData, vo + 8)
            verts[o + 4] = buffer.readf32(blobData, vo + 12)
            verts[o + 5] = buffer.readf32(blobData, vo + 16)
            verts[o + 6] = buffer.readf32(blobData, vo + 20)
            verts[o + 7] = 0
            verts[o + 8] = 0
        end
    end
    RaidMod.computerMesh = { v = verts, mf = mf, count = tCount }
end

function RaidMod.emitWorldExtras(self: any, eye: any, inView: (number, number, number, number) -> boolean, emitWorldMesh: any)
    if RaidMod.computerMesh == nil or OPS.floorForY(eye.y) ~= 1 then return end
    local inLobbyFn: ((any) -> boolean)? = COOP.inLobby
    if inLobbyFn ~= nil and inLobbyFn(self) then
        if inView(2.35, 1.25, 8.20, 28.0) then
            emitWorldMesh(self, RaidMod.computerMesh, 2.35, 0.84, 8.20, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0.28)
        end
        return
    end
    if not self.coopMode then return end
    local mp = self.cfg.raidMonitor
    if mp ~= nil and inView(mp.x, 1.25, mp.z - 0.68, 28.0) then
        emitWorldMesh(self, RaidMod.computerMesh, mp.x, 0.84, mp.z - 0.68, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0.28)
    end
end

local FLOOR_H = 3.6
local _WALLH = 3.0

RaidMod.MOD_BATTERY = 1
RaidMod.MOD_PARANOID = 2
RaidMod.MOD_NO_TABLES = 4
RaidMod.MOD_PERMADEATH = 8
RaidMod.MOD_STRICT_RAID = 16

RaidMod.MOD_LIST = {
    { bit = 1,  name = "FLICKER BATTERIES", desc = "FLASHLIGHT DRAINS & RECHARGES WHEN OFF", bonus = 0.15 },
    { bit = 2,  name = "PARANOID STALKERS", desc = "+12% MONSTER SPEED & 2X LOCKER PEEKS",  bonus = 0.20 },
    { bit = 4,  name = "LOCKERS ONLY",      desc = "TABLES & BEDS UNSAFE FOR HIDING",      bonus = 0.15 },
    { bit = 8,  name = "HARDCORE 1-LIFE",   desc = "NO CHECKPOINTS & NO CO-OP REVIVES",    bonus = 0.25 },
    { bit = 16, name = "STRICT RAID",       desc = "TIGHTER TIMERS & HARSH ALARM HUNTS",   bonus = 0.15 },
}

local function v3(x: number, y: number, z: number): { x: number, y: number, z: number }
    return { x = x, y = y, z = z }
end

function RaidMod.bind(ops: any, coop: any)
    OPS = ops
    COOP = coop
    MapsMod.bind(ops, coop)
end

function RaidMod.hasMod(self: any, bit: number): boolean
    return bit32.btest(self.modMask or 0, bit)
end

function RaidMod.toggleMod(self: any, bit: number)
    self.modMask = bit32.bxor(self.modMask or 0, bit)
end

function RaidMod.modCount(self: any): number
    local n = 0
    for _, md in RaidMod.MOD_LIST do
        if RaidMod.hasMod(self, md.bit) then n += 1 end
    end
    return n
end

function RaidMod.noCheckpoints(self: any): boolean
    return self.nightmare == true or RaidMod.hasMod(self, RaidMod.MOD_PERMADEATH)
end

function RaidMod.scoreMult(self: any): number
    local mult = if self.nightmare then 1.35 else 1.0
    for _, md in RaidMod.MOD_LIST do
        if RaidMod.hasMod(self, md.bit) then
            mult += md.bonus
        end
    end
    return mult
end

function RaidMod.fmtDur(sec: number): string
    local s = math.max(0, math.floor(sec or 0))
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

local function makeBlankStat(): any
    return { breakers = 0, tasks = 0, revives = 0, downs = 0, aggros = 0, alarms = 0, hideSec = 0 }
end

function RaidMod.resetRunStats(self: any)
    self.runElapsed = 0
    self.runWipes = 0
    self.summaryGrade = ""
    self.summaryMode = ""
    self.summaryMods = ""
    self.summarySuperlatives = {}
    self.runStats = { makeBlankStat(), makeBlankStat(), makeBlankStat(), makeBlankStat() }
end

function RaidMod.statBump(self: any, actorId: number, field: string, amt: number?)
    if self.netRole == "guest" then return end
    local id = math.clamp(math.floor(actorId or 1), 1, 4)
    if self.runStats == nil then
        self.runStats = { makeBlankStat(), makeBlankStat(), makeBlankStat(), makeBlankStat() }
    end
    local st = self.runStats[id]
    if st ~= nil and st[field] ~= nil then
        st[field] += (amt or 1)
    end
end

function RaidMod.stepRunStats(self: any, dt: number)
    if self.phase ~= OPS.PHASE.play or self.netRole == "guest" then return end
    self.runElapsed = (self.runElapsed or 0) + dt
    if self.runStats == nil then
        self.runStats = { makeBlankStat(), makeBlankStat(), makeBlankStat(), makeBlankStat() }
    end
    if self.hidden and not self.downed then
        self.runStats[1].hideSec += dt
    end
    if self.coopMode then
        for pid = 2, 4 do
            local p = COOP.getPartner(self, pid)
            if p ~= nil and p.connected and p.hidden and not p.downed and self.runStats[pid] ~= nil then
                self.runStats[pid].hideSec += dt
            end
        end
    end
end

local function modNamesText(self: any): string
    local parts: { string } = {}
    if self.nightmare then parts[#parts + 1] = "NIGHTMARE" end
    for _, md in RaidMod.MOD_LIST do
        if RaidMod.hasMod(self, md.bit) then
            parts[#parts + 1] = md.name
        end
    end
    return if #parts > 0 then table.concat(parts, " + ") else "STANDARD"
end

function RaidMod.buildRunSummary(self: any, won: boolean)
    local elapsed: number = tonumber(self.runElapsed) or 0
    local wipes: number = math.floor(tonumber(self.runWipes) or 0)
    local stats = self.runStats or { makeBlankStat(), makeBlankStat(), makeBlankStat(), makeBlankStat() }
    local totalDowns: number, totalRevives: number, totalTasks: number, totalAggros: number = 0, 0, 0, 0
    for pid = 1, 4 do
        local st = stats[pid]
        if st ~= nil then
            totalDowns += math.floor(tonumber(st.downs) or 0)
            totalRevives += math.floor(tonumber(st.revives) or 0)
            totalTasks += math.floor(tonumber(st.breakers) or 0) + math.floor(tonumber(st.tasks) or 0)
            totalAggros += math.floor(tonumber(st.aggros) or 0)
        end
    end
    local parSec = if self.coopMode then 540 else 420
    local timeScore = math.max(15, 100 - math.max(0, elapsed - parSec) * 0.08)
    local rawScore = (timeScore - totalDowns * 7 - wipes * 18) * RaidMod.scoreMult(self)
    local grade = if not won then "F"
        elseif rawScore >= 98 then "S"
        elseif rawScore >= 76 then "A"
        elseif rawScore >= 52 then "B"
        else "C"
    self.summaryGrade = grade
    local modeLabel = if self.coopMode then string.format("CO-OP (%dP)", math.max(1, OPS.netCount(self))) else "SOLO"
    self.summaryMode = string.format("%s  |  TIME %s  |  WIPES %d  |  DOWNS %d", modeLabel, RaidMod.fmtDur(elapsed), wipes, totalDowns)
    self.summaryMods = MapsMod.sectorLabel(self.coopMode == true, self.mapPreset) .. "  |  MODS: " .. modNamesText(self)

    local sups: { string } = {}
    if self.coopMode then
        local active: { { id: number, name: string, st: any } } = {}
        active[1] = { id = 1, name = COOP.sanitizeName(COOP.playerName, "HOST"), st = stats[1] or makeBlankStat() }
        for pid = 2, 4 do
            local p = COOP.getPartner(self, pid)
            if p ~= nil and p.connected then
                active[#active + 1] = { id = pid, name = COOP.sanitizeName(p.name, "P" .. tostring(pid)), st = stats[pid] or makeBlankStat() }
            end
        end
        local used: { [number]: boolean } = {}
        local function pickBest(scoreFn: (any) -> number, minVal: number): any?
            local best: any = nil
            local bestV = minVal - 0.0001
            for _, a in active do
                if not used[a.id] then
                    local v = scoreFn(a.st)
                    if v > bestV then bestV = v; best = a end
                end
            end
            if best == nil then
                for _, a in active do
                    local v = scoreFn(a.st)
                    if v > bestV then bestV = v; best = a end
                end
            end
            if best ~= nil then used[best.id] = true end
            return best
        end
        local mvp = pickBest(function(st) return (st.revives or 0) * 6 + (st.breakers or 0) * 2 + (st.tasks or 0) end, 1)
        if mvp ~= nil then
            local s = mvp.st
            sups[#sups + 1] = string.format("MVP / LIFESAVER: %s (%d OBJ, %d REV)", mvp.name, (s.breakers or 0) + (s.tasks or 0), s.revives or 0)
        end
        local bait = pickBest(function(st) return st.aggros or 0 end, 1)
        if bait ~= nil then
            sups[#sups + 1] = string.format("HUMAN BAIT: %s (%d AGGROS)", bait.name, bait.st.aggros or 0)
        end
        local gob = pickBest(function(st) return st.hideSec or 0 end, 8)
        if gob ~= nil then
            sups[#sups + 1] = string.format("LOCKER GOBLIN: %s (%s HIDDEN)", gob.name, RaidMod.fmtDur(gob.st.hideSec or 0))
        end
        local flr = pickBest(function(st) return st.downs or 0 end, 1)
        if flr ~= nil then
            sups[#sups + 1] = string.format("FLOOR INSPECTOR: %s (%d DOWNS)", flr.name, flr.st.downs or 0)
        end
        local alm = pickBest(function(st) return st.alarms or 0 end, 1)
        if alm ~= nil then
            sups[#sups + 1] = string.format("ALARM TRIPPER: %s (%d ALARMS)", alm.name, alm.st.alarms or 0)
        end
    else
        sups[1] = string.format("OBJECTIVES CLEARED: %d  |  CLOSE CALLS: %d  |  HIDDEN: %s",
            totalTasks, totalAggros, RaidMod.fmtDur((stats[1] and stats[1].hideSec) or 0))
    end
    self.summarySuperlatives = sups
end

function RaidMod.initRunFields(g: any)
    g.modMask = g.modMask or 0
    g.battery = 100
    g.batteryOut = false
    g.runSeed = g.runSeed or math.random(1, 999999)
    g.runElapsed = 0
    g.runWipes = 0
    g.runStats = g.runStats or {}
    g.lastStimPid = 1
    g.summaryGrade = g.summaryGrade or ""
    g.summaryMode = g.summaryMode or ""
    g.summaryMods = g.summaryMods or ""
    g.summarySuperlatives = g.summarySuperlatives or {}
    g.notes = g.notes or {}
    g.safeCode = g.safeCode or "4827"
    g.inspectNote = nil
    g.keypadOpen = false
    g.keypadBuf = ""
    g.keypadErrT = 0
    g.guestCodeSeq = g.guestCodeSeq or 0
    g.lastGuestCodeSeq = g.lastGuestCodeSeq or 0
    g.raid = g.raid or { seq = { 1, 2, 3 }, len = 3, step = 0, stepT = 0, shiftT = 12, failT = 0, failWho = "", window = 5.0 }
    g.mapPreset = g.mapPreset or 1
    if g.mapAutoCycle == nil then g.mapAutoCycle = true end
end

function RaidMod.stepBattery(self: any, dt: number)
    if RaidMod.hasMod(self, RaidMod.MOD_BATTERY) then
        if self.flashOn and not self.hidden and not self.downed then
            self.battery = math.max(0, (self.battery or 100) - dt * 1.85)
            if self.battery <= 0 then
                self.flashOn = false
                self.batteryOut = true
                OPS.sfxAt(self, "flashClick", self.pos.x, self.pos.z, 5, 0.5)
                self.netWarnText = "FLASHLIGHT BATTERY DEPLETED — RECHARGING"
                self.netWarnT = 1.8
            end
        else
            self.battery = math.min(100, (self.battery or 100) + dt * 15.0)
            if self.battery >= 18 then
                self.batteryOut = false
            end
        end
    else
        self.battery = 100
        self.batteryOut = false
    end
end

function RaidMod.batteryFlicker(self: any): number
    if RaidMod.hasMod(self, RaidMod.MOD_BATTERY) and (self.battery or 100) < 22 then
        if math.sin(self.time * 19.3) * math.sin(self.time * 43.7) > 0.68 then
            return 0.14
        end
    end
    return 1.0
end

function RaidMod.toggleFlash(self: any)
    if self.hidden then
        OPS.doLeave(self)
        self.flashOn = true
    else
        self.flashOn = not self.flashOn
    end
    if self.flashOn and RaidMod.hasMod(self, RaidMod.MOD_BATTERY) and self.batteryOut then
        self.flashOn = false
        self.netWarnText = "BATTERY DEPLETED — RECHARGING"
        self.netWarnT = 1.6
    end
    if self.flashOn then
        self.glowHolding = false
    end
    OPS.sfxAt(self, "flashClick", self.pos.x, self.pos.z, 5, 0.5)
end

local ITEM_POOLS_SOLO_F1 = {
    { x = 5.95,  z = 4.8,   desk = false },
    { x = 11.6,  z = 4.8,   desk = true },
    { x = 19.8,  z = 10.0,  desk = true },
    { x = 37.95, z = 5.2,   desk = false },
    { x = 5.95,  z = 22.2,  desk = false },
    { x = 20.25, z = 16.4,  desk = false },
    { x = 25.4,  z = 26.0,  desk = true },
    { x = 32.45, z = 17.0,  desk = false },
}
local ITEM_POOLS_SOLO_F2 = {
    { x = 39.25, z = 16.6,  desk = false },
    { x = 38.8,  z = 5.2,   desk = true },
    { x = 32.65, z = 4.2,   desk = false },
    { x = 24.8,  z = 5.2,   desk = true },
    { x = 25.6,  z = 10.65, desk = false },
    { x = 22.8,  z = 26.25, desk = false },
}
local ITEM_POOLS_COOP_F1 = {
    { x = 4.8,   z = 12.2,  desk = true },
    { x = 31.8,  z = 30.2,  desk = true },
    { x = 46.5,  z = 25.2,  desk = true },
    { x = 26.5,  z = 5.0,   desk = true },
    { x = 51.2,  z = 22.45, desk = false },
    { x = 24.0,  z = 20.95, desk = false },
}
local ITEM_POOLS_COOP_F2 = {
    { x = 50.8,  z = 5.2,   desk = true },
    { x = 5.65,  z = 24.5,  desk = false },
    { x = 13.5,  z = 5.2,   desk = true },
    { x = 32.95, z = 20.5,  desk = false },
    { x = 49.5,  z = 14.2,  desk = true },
    { x = 32.5,  z = 5.0,   desk = true },
}

function RaidMod.randomizeItems(self: any)
    if self.items == nil or #self.items < 8 then return end
    local seed = math.max(1, math.floor(self.runSeed or 1))
    local function nextRand(): number
        seed = (seed * 1664525 + 1013904223) % 2147483648
        return seed / 2147483648
    end
    local function shuffleCopy(src: { any }): { any }
        local t: { any } = {}
        for i, v in src do t[i] = v end
        for i = #t, 2, -1 do
            local j = math.floor(nextRand() * i) + 1
            t[i], t[j] = t[j], t[i]
        end
        return t
    end
    local pDef = MapsMod.getDef(self.cfg.coop == true, self.mapPreset)
    local f1Pool = shuffleCopy(if pDef ~= nil then pDef.itemSpotsF1 elseif self.cfg.coop then ITEM_POOLS_COOP_F1 else ITEM_POOLS_SOLO_F1)
    local f2Pool = shuffleCopy(if pDef ~= nil then pDef.itemSpotsF2 elseif self.cfg.coop then ITEM_POOLS_COOP_F2 else ITEM_POOLS_SOLO_F2)
    local function placeOn(itemId: number, spot: any, baseY: number)
        local it = self.items[itemId]
        if it == nil or spot == nil then return end
        local surfTop = baseY + (if spot.desk then 0.82 else 1.15)
        local py = surfTop + math.max(0.04, (it.sy or 0.08) * 0.5)
        it.initPos = v3(spot.x, py, spot.z)
        if it.heldBy == 0 then
            it.pos = v3(spot.x, py, spot.z)
            local bx = self.boxes[it.boxIdx]
            if bx ~= nil then
                bx.x, bx.y, bx.z = spot.x, py, spot.z
                bx.floor = OPS.floorForY(py)
            end
        end
    end
    placeOn(1, f1Pool[1], 0)
    placeOn(2, f1Pool[2], 0)
    placeOn(3, f1Pool[3], 0)
    placeOn(4, f2Pool[1], FLOOR_H)
    placeOn(7, f2Pool[2], FLOOR_H)
    placeOn(8, f2Pool[3], FLOOR_H)
end

local function pushDigitSegs(self: any, x: number, y: number, z: number, digit: number, faceSign: number, fl: number)
    local MAT = OPS.MAT
    local segMap: { [number]: { boolean } } = {
        [1] = { false, true,  true,  false, false, false, false },
        [2] = { true,  true,  false, true,  true,  false, true },
        [3] = { true,  true,  true,  true,  false, false, true },
        [4] = { false, true,  true,  false, false, true,  true },
    }
    local mask = segMap[digit] or segMap[1]
    local wz = z + faceSign * 0.04
    OPS.addBox(self, x, y, z, 0.34, 0.44, 0.05, MAT.frame, 0, false, "", fl)
    local hW, hH, vW, vH = 0.16, 0.04, 0.04, 0.14
    local specs = {
        { 0,     0.15,  hW, hH },
        { 0.07,  0.075, vW, vH },
        { 0.07, -0.075, vW, vH },
        { 0,    -0.15,  hW, hH },
        { -0.07,-0.075, vW, vH },
        { -0.07, 0.075, vW, vH },
        { 0,     0,     hW, hH },
    }
    for si = 1, 7 do
        if mask[si] then
            local sp = specs[si]
            OPS.addBox(self, x + sp[1], y + sp[2], wz, sp[3], sp[4], 0.04, MAT.sign, 3, false, "raidDigit" .. tostring(digit), fl)
        end
    end
end

local DIGIT_MASKS: { [number]: { boolean } } = {
    [1] = { false, true,  true,  false, false, false, false },
    [2] = { true,  true,  false, true,  true,  false, true },
    [3] = { true,  true,  true,  true,  false, false, true },
    [4] = { false, true,  true,  false, false, true,  true },
}

local MON_SEG_SPECS = {
    { 0,      0.082, 0.082, 0.020 }, -- a (top)
    { 0.036,  0.041, 0.020, 0.072 }, -- b (top-right)
    { 0.036, -0.041, 0.020, 0.072 }, -- c (bot-right)
    { 0,     -0.082, 0.082, 0.020 }, -- d (bottom)
    { -0.036,-0.041, 0.020, 0.072 }, -- e (bot-left)
    { -0.036, 0.041, 0.020, 0.072 }, -- f (top-left)
    { 0,      0,     0.082, 0.020 }, -- g (mid)
}

local monDisplay: any = nil

function RaidMod.syncMonitorDisplay(self: any)
    if monDisplay == nil or self.boxes == nil then return end
    local r: any = self.raid
    local doorUnl = self.doorUnlocked == true
    local done = self.puz ~= nil and self.puz.swStairDone == true
    local fail = doorUnl and not done and r ~= nil and (r.failT or 0) > 0
    local len = if r ~= nil then math.clamp(math.floor(tonumber(r.len) or 2), 2, 3) else 2
    local step = if r ~= nil then math.floor(tonumber(r.step) or 0) else 0
    local seq = if r ~= nil and r.seq ~= nil then r.seq else { 1, 2, 3 }

    local tint = self.boxes[monDisplay.tintIdx]
    if tint ~= nil then
        tint.flag = if fail then 0.02 elseif doorUnl then 0.08 else 0.055
    end

    for _, abIdx in monDisplay.alarmBars do
        local ab = self.boxes[abIdx]
        if ab ~= nil then
            ab.sz = if fail then 0.016 else 0
            ab.flag = if fail then 2 else 0
        end
    end

    local slotCenters = if len == 2 then { -0.085, 0.085, 0.14 } else { -0.135, 0, 0.135 }
    local dashCenters = if len == 2 then { 0, 0 } else { -0.068, 0.068 }
    for di = 1, 2 do
        local db = self.boxes[monDisplay.dashes[di]]
        if db ~= nil then
            local showDash = not fail and ((len == 2 and di == 1) or len == 3)
            db.x = monDisplay.cx + dashCenters[di]
            db.sz = if showDash then 0.014 else 0
            db.flag = if showDash then 0.65 else 0
        end
    end

    for slot = 1, 3 do
        local dVal = math.floor(tonumber(seq[slot]) or slot)
        local mask = DIGIT_MASKS[dVal] or DIGIT_MASKS[1]
        local showSlot = not fail and slot <= len
        local bright = if not doorUnl then 0.92 elseif done then 0.95 elseif slot <= step then 0.22 elseif slot == step + 1 then 1.28 else 0.92
        local baseC = monDisplay.cx + slotCenters[slot]
        for si = 1, 7 do
            local bx = self.boxes[monDisplay.segs[slot][si]]
            if bx ~= nil then
                local sp = MON_SEG_SPECS[si]
                bx.x = baseC + sp[1]
                if showSlot and mask[si] then
                    bx.sz = 0.014
                    bx.flag = bright
                else
                    bx.sz = 0
                    bx.flag = 0
                end
            end
        end
    end
end

function RaidMod.addRaidHardware(self: any)
    local MAT = OPS.MAT
    monDisplay = nil
    local btns = self.cfg.raidBtns
    if btns ~= nil then
        for k = 1, 4 do
            local p = btns[k]
            if p ~= nil then
                local fs = if k <= 2 then 1 else -1
                OPS.addBox(self, p.x, p.y, p.z, 0.36, 0.44, 0.14, MAT.closet, 0, false, "raidBtn" .. tostring(k), 1)
                OPS.addBox(self, p.x, p.y - 0.05, p.z + fs * 0.08, 0.16, 0.16, 0.04, MAT.item, 2, false, "", 1)
                OPS.addBox(self, p.x, p.y + 0.13, p.z + fs * 0.09, 0.08, 0.08, 0.05, MAT.led, 0, false, "raidLed" .. tostring(k), 1)
                pushDigitSegs(self, p.x + fs * 0.36, p.y + 0.02, p.z, k, fs, 1)
            end
        end
    end
    local mp = self.cfg.raidMonitor
    if mp ~= nil then
        -- Desk supporting Computer.fbx + aligned live phosphor CRT screen digits
        local deskZ = mp.z - 0.68
        OPS.addBox(self, mp.x, 0.80, deskZ, 2.00, 0.08, 1.26, MAT.door, 0, true, "low", 1)
        OPS.addBox(self, mp.x, 0.40, mp.z - 0.08, 1.84, 0.72, 0.04, MAT.door, 0, false, "", 1)
        for _, lx in { -0.90, 0.90 } do
            for _, lz in { -0.12, -1.24 } do
                OPS.addBox(self, mp.x + lx, 0.40, mp.z + lz, 0.07, 0.72, 0.07, MAT.frame, 0, false, "", 1)
            end
        end
        local cx = mp.x + 0.1455 * 0.28
        local cy = 0.84 + 1.7982 * 0.28
        local fz = deskZ - 0.6840 * 0.28
        local tintIdx = OPS.addBox(self, cx, cy, fz - 0.004, 0.44, 0.28, 0.006, MAT.glow, 0.055, false, "", 1)
        local scrZ = fz - 0.010
        local alarmBars = {
            OPS.addBox(self, cx, cy + 0.045, scrZ, 0.36, 0.028, 0.0, MAT.sign, 2, false, "", 1),
            OPS.addBox(self, cx, cy - 0.045, scrZ, 0.36, 0.028, 0.0, MAT.sign, 2, false, "", 1),
        }
        local dashes = {
            OPS.addBox(self, cx, cy, scrZ, 0.032, 0.016, 0.0, MAT.glow, 0, false, "", 1),
            OPS.addBox(self, cx, cy, scrZ, 0.032, 0.016, 0.0, MAT.glow, 0, false, "", 1),
        }
        local segs: { { number } } = { {}, {}, {} }
        for slot = 1, 3 do
            for si = 1, 7 do
                local sp = MON_SEG_SPECS[si]
                segs[slot][si] = OPS.addBox(self, cx + sp[1], cy + sp[2], scrZ, sp[3], sp[4], 0.0, MAT.glow, 0, false, "", 1)
            end
        end
        monDisplay = {
            cx = cx, tintIdx = tintIdx,
            alarmBars = alarmBars, dashes = dashes, segs = segs,
        }
        RaidMod.syncMonitorDisplay(self)
    end
end

local function addDeskClutter(self: any, cx: number, cz: number, fy: number, fl: number, seed: number)
    local MAT = OPS.MAT
    local top = fy + 0.82
    local offX = ((seed % 5) - 2) * 0.12
    OPS.addBox(self, cx + offX - 0.22, top + 0.03, cz - 0.10, 0.26, 0.05, 0.20, MAT.closet, 0, false, "", fl)
    OPS.addBox(self, cx + offX - 0.20, top + 0.075, cz - 0.08, 0.22, 0.04, 0.18, MAT.door, 0, false, "", fl)
    OPS.addBox(self, cx + offX + 0.24, top + 0.008, cz + 0.12, 0.22, 0.015, 0.28, MAT.sign, 0, false, "", fl)
end

local function addNoteBox(self: any, x: number, y: number, z: number, fl: number, wall: boolean)
    local MAT = OPS.MAT
    if wall then
        OPS.addBox(self, x, y, z, 0.42, 0.34, 0.04, MAT.door, 0, false, "", fl)
        OPS.addBox(self, x, y, z, 0.32, 0.24, 0.06, MAT.sign, 0, false, "", fl)
    else
        OPS.addBox(self, x, y, z, 0.24, 0.02, 0.30, MAT.sign, 0, false, "", fl)
    end
end

function RaidMod.buildLivedInBoxes(self: any)
    local pDef = MapsMod.getDef(self.cfg.coop == true, self.mapPreset)
    if pDef ~= nil then
        for _, dc in pDef.clutterDesks do
            addDeskClutter(self, dc[1], dc[2], dc[3], dc[4], dc[5])
        end
        for _, n in pDef.notes do
            addNoteBox(self, n.x, n.y, n.z, n.fl, n.wall)
        end
    elseif self.cfg.coop then
        addDeskClutter(self, 4.8, 12.2, 0, 1, 1)
        addDeskClutter(self, 26.5, 5.0, 0, 1, 2)
        addDeskClutter(self, 31.8, 30.2, 0, 1, 3)
        addDeskClutter(self, 46.5, 25.2, 0, 1, 4)
        addDeskClutter(self, 13.5, 5.2, FLOOR_H, 2, 5)
        addDeskClutter(self, 32.5, 5.0, FLOOR_H, 2, 6)
        addDeskClutter(self, 49.5, 14.2, FLOOR_H, 2, 7)
        OPS.addDesk(self, 11.0, 13.8, true, 0, 1)
        addNoteBox(self, 11.0, 0.85, 13.8, 1, false)
        addNoteBox(self, 28.5, 1.42, 29.88, 1, true)
        addNoteBox(self, 4.8, 0.85, 12.2, 1, false)
        addNoteBox(self, 21.6, FLOOR_H + 1.45, 7.08, 2, true)
        addNoteBox(self, 49.5, FLOOR_H + 0.85, 14.2, 2, false)
    else
        addDeskClutter(self, 11.8, 4.8, 0, 1, 1)
        addDeskClutter(self, 19.8, 10.2, 0, 1, 2)
        addDeskClutter(self, 25.6, 26.0, 0, 1, 3)
        addDeskClutter(self, 24.8, 5.2, FLOOR_H, 2, 4)
        addDeskClutter(self, 38.8, 5.2, FLOOR_H, 2, 5)
        addNoteBox(self, 11.8, 0.85, 4.8, 1, false)
        addNoteBox(self, 39.2, 1.42, 16.88, 1, true)
        addNoteBox(self, 25.6, 0.85, 26.0, 1, false)
        addNoteBox(self, 24.8, FLOOR_H + 0.85, 5.2, 2, false)
    end
    RaidMod.refreshNotesAndCode(self)
end

function RaidMod.refreshNotesAndCode(self: any)
    local seed = math.max(1, math.floor(self.runSeed or 1))
    local function nextR(): number
        seed = (seed * 1664525 + 1013904223) % 2147483648
        return seed / 2147483648
    end
    local function rDigit(): string
        return tostring(1 + math.floor(nextR() * 9))
    end
    local c1, c2, c3, c4 = rDigit(), rDigit(), rDigit(), rDigit()
    if c1 == c2 and c2 == c3 then c3 = tostring(((tonumber(c3) or 1) % 9) + 1) end
    self.safeCode = c1 .. c2 .. c3 .. c4
    local halfA = c1 .. c2
    local halfB = c3 .. c4

    local notes: { any } = {}
    local function pushNote(kind: string, title: string, lines: { string }, x: number, y: number, z: number, fl: number, wall: boolean)
        notes[#notes + 1] = { id = #notes + 1, kind = kind, title = title, lines = lines, x = x, y = y, z = z, floor = fl, wall = wall }
    end

    local pDef = MapsMod.getDef(self.cfg.coop == true, self.mapPreset)
    if pDef ~= nil then
        for _, n in pDef.notes do
            local body = if n.half == "A" then string.format(n.msg, halfA)
                elseif n.half == "B" then string.format(n.msg, halfB)
                else n.msg
            pushNote(n.kind, n.title, { body }, n.x, n.y, n.z, n.fl, n.wall)
        end
    elseif self.cfg.coop then
        pushNote("LEDGER BOOK", "DIRECTOR'S SHIFT LEDGER", {
            "Changed the upstairs iron safe keypad after the east blowout.",
            "First two digits of safe combination:  [ " .. halfA .. " _ _ ]",
            "Maintenance scribbled the other half near the south gallery pipe.",
        }, 11.0, 0.85, 13.8, 1, false)
        pushNote("WALL WRITING", "SCRATCHED ON CONCRETE WALL", {
            "Chalked over old paint:",
            "\"LAST TWO:  _ _ " .. halfB .. "\"",
            "\"IT CLIMBS THE PIPES IF YOU SHINE THE BEAM.\"",
        }, 28.5, 1.42, 29.88, 1, true)
        pushNote("CLIPBOARD", "LOCKER ROOM NOTICE", {
            "SHIFT ORDER #4091 — DO NOT SHARE LOCKERS.",
            "Latch jams if two people force the door at once.",
            "Nightmare patrols check occupied bays immediately.",
        }, 4.8, 0.85, 12.2, 1, false)
        pushNote("CHALK NOTE", "DORMITORY WALL NOTE", {
            "Safe Key was boarded inside the Dormitory closet.",
            "Workshop chain blocks the heavy crowbar bay.",
            "Take bolt cutters upstairs with you.",
        }, 21.6, FLOOR_H + 1.45, 7.08, 2, true)
        pushNote("BOOK", "MAINTENANCE LOGBOOK", {
            "Escape Airlock requires 4 clearances before relay power:",
            "Screwed Fuse Panel -> Power Fuse -> Chain -> Planks -> Deadbolt.",
            "Bay 7 water floods deep past the airlock. Walk slow or stay on pallets.",
        }, 49.5, FLOOR_H + 0.85, 14.2, 2, false)
    else
        pushNote("LEDGER BOOK", "MAINTENANCE LEDGER", {
            "Director locked the Master Key inside the Study Iron Safe.",
            "First two keypad digits:  [ " .. halfA .. " _ _ ]",
            "Check the east wall past the broken pillar for the rest.",
        }, 11.8, 0.85, 4.8, 1, false)
        pushNote("WALL WRITING", "SCRATCHED ON BRICK WALL", {
            "Smeared in black marker:",
            "\"SAFE CODE TAIL:  _ _ " .. halfB .. "\"",
            "\"DO NOT USE FLASHLIGHT IN THE EAST HALL.\"",
        }, 39.2, 1.42, 16.88, 1, true)
        pushNote("CLIPBOARD", "FACILITY SHIFT LOG #3914", {
            "4 breakers must be thrown before the stairwell unlocks.",
            "When power surges, freeze when it looks or find a locker.",
        }, 25.6, 0.85, 26.0, 1, false)
        pushNote("CHALK NOTE", "STUDY WALL SCRIBBLE", {
            "Boarded closet holds the Safe Key.",
            "Workshop gate needs bolt cutters from Floor 1.",
        }, 24.8, FLOOR_H + 0.85, 5.2, 2, false)
    end
    self.notes = notes
end

function RaidMod.rollRaidSeq(self: any)
    local r = self.raid
    if r == nil then return end
    local pool = { 1, 2, 3, 4 }
    for i = 4, 2, -1 do
        local j = math.random(1, i)
        pool[i], pool[j] = pool[j], pool[i]
    end
    r.seq = { pool[1], pool[2], pool[3] }
    r.shiftT = if RaidMod.hasMod(self, RaidMod.MOD_STRICT_RAID) then 8.5 else 11.5
end

local function desiredRaidRules(self: any): (number, number)
    local strict = RaidMod.hasMod(self, RaidMod.MOD_STRICT_RAID)
    local active = math.max(1, COOP.countAlivePlayers(self))
    -- 2 players: 2 buttons + 30s window; 3 players: 2 buttons (1 caller + 2 pressers); 4 players: 3 buttons (1 caller + 3 pressers)
    local len = if active >= 4 then 3 else 2
    local win = if active <= 2 then (if strict then 20.0 else 30.0) else (if strict then 3.5 else 5.0)
    return len, win
end

function RaidMod.initRaidState(self: any)
    local len, win = desiredRaidRules(self)
    self.raid = {
        seq = { 3, 1, 4 },
        len = len,
        step = 0,
        stepT = 0,
        shiftT = 11.5,
        failT = 0,
        failWho = "",
        window = win,
    }
    RaidMod.rollRaidSeq(self)
end

function RaidMod.triggerRaidAlarm(self: any, actorId: number, who: string, wx: number, wy: number, wz: number)
    local r = self.raid
    if r == nil then return end
    r.step = 0
    r.stepT = 0
    r.failT = 3.8
    r.failWho = who
    RaidMod.rollRaidSeq(self)
    if actorId > 0 then
        RaidMod.statBump(self, actorId, "alarms", 1)
        RaidMod.statBump(self, actorId, "aggros", 1)
    end
    OPS.playWorldSfx(self, "exitBuzzer", wx, wy, wz, 85, 0.95)
    OPS.playWorldSfx(self, "huntCue", wx, wy, wz, 80, 1.0)
    OPS.loudSound(self, wx, wz, 100, wy)
    local MSTATE = OPS.MSTATE
    local bestM: any = nil
    local bestD = math.huge
    for _, m in self.monsters do
        if m.pos.y > -5.0 and OPS.floorForY(m.pos.y) == 1 then
            local d = OPS.dist2(m.pos.x, m.pos.z, wx, wz)
            if d < bestD then bestD = d; bestM = m end
        end
    end
    if bestM == nil then bestM = self.monsters[1] end
    if bestM ~= nil and bestM.pos.y > -5.0 then
        bestM.state = MSTATE.hunt
        bestM.stateT = 0
        bestM.watchSlot = 0
        bestM.watchHostile = false
        bestM.target = v3(wx, wy, wz)
        COOP.clearMonsterSurface(bestM.id)
    end
    self.netWarnText = "ALARM TRIPPED (" .. who .. ") — MONSTER HUNTING!"
    self.netWarnT = 3.6
end

function RaidMod.pressRaidButton(self: any, actorId: number, btnIdx: number, px: number, py: number, pz: number)
    local r = self.raid
    if r == nil or not self.doorUnlocked or self.puz.swStairDone then return end
    local expected = r.seq[r.step + 1]
    if btnIdx ~= expected then
        local nm = if actorId == 1 then COOP.sanitizeName(COOP.playerName, "HOST")
            else COOP.sanitizeName(COOP.getPartner(self, actorId).name, "P" .. tostring(actorId))
        RaidMod.triggerRaidAlarm(self, actorId, nm, px, py, pz)
        return
    end
    RaidMod.statBump(self, actorId, "tasks", 1)
    r.step += 1
    local bp = self.cfg.raidBtns[btnIdx]
    OPS.playWorldSfx(self, "breakerClunk", bp.x, bp.y, bp.z, 26, 0.85)
    OPS.loudSound(self, bp.x, bp.z, 22, 0)
    if r.step >= r.len then
        self.puz.swStairDone = true
        self.netWarnText = "STAIRWELL OVERRIDE COMPLETE — OPEN STAIR DOOR!"
        self.netWarnT = 4.2
        OPS.playWorldSfx(self, "exitBuzzer", self.cfg.doorPos.x, 0, self.cfg.doorPos.z, 70, 0.78)
    else
        r.stepT = r.window
        self.netWarnText = string.format("OVERRIDE %d/%d — NEXT BUTTON WITHIN %ds!", r.step, r.len, math.floor(r.window + 0.5))
        self.netWarnT = 2.6
    end
end

function RaidMod.stepRaid(self: any, dt: number)
    if not self.cfg.coop then return end
    if self.raid == nil then RaidMod.initRaidState(self) end
    local r = self.raid
    if r.failT > 0 then r.failT = math.max(0, r.failT - dt) end
    if not self.puz.swStairDone then
        local desiredLen, desiredWin = desiredRaidRules(self)
        if not self.doorUnlocked or r.step == 0 then
            r.len = desiredLen
            r.window = desiredWin
            r.shiftT -= dt
            if r.shiftT <= 0 then
                RaidMod.rollRaidSeq(self)
                local mp = self.cfg.raidMonitor
                if self.doorUnlocked and mp ~= nil then
                    OPS.playWorldSfx(self, "flashClick", mp.x, mp.y, mp.z, 10, 0.35)
                end
            end
        else
            r.stepT -= dt
            if r.stepT <= 0 then
                local nextBtn = r.seq[r.step + 1] or 1
                local bp = self.cfg.raidBtns[nextBtn] or self.cfg.doorPos
                RaidMod.triggerRaidAlarm(self, 0, "TIMEOUT", bp.x, bp.y, bp.z)
            end
        end
    end
    for k = 1, 4 do
        local lit = self.puz.swStairDone == true
        if not lit and self.doorUnlocked then
            for si = 1, r.step do
                if r.seq[si] == k then lit = true; break end
            end
        end
        local tag = "raidLed" .. tostring(k)
        for _, b in self.boxes do
            if b.tag == tag then b.flag = if lit then 1 else 0 end
        end
    end
    RaidMod.syncMonitorDisplay(self)
end

function RaidMod.onResetRun(self: any, _keepCheckpoint: boolean)
    self.puz.safeCodeOk = false
    self.inspectNote = nil
    self.keypadOpen = false
    self.keypadBuf = ""
    self.keypadErrT = 0
    self.guestCodeSeq = 0
    self.lastGuestCodeSeq = 0
    RaidMod.refreshNotesAndCode(self)
    RaidMod.initRaidState(self)
end

function RaidMod.tryLocalOverlay(self: any, act: boolean): (boolean, string, string)
    if self.phase ~= OPS.PHASE.play or self.downed or self.hidden then
        return false, "", ""
    end
    if self.inspectNote ~= nil then
        if act then self.inspectNote = nil end
        return true, "[E / ESC] CLOSE NOTE", "grey"
    end
    if self.keypadOpen then
        if act then
            self.keypadOpen = false
            self.keypadBuf = ""
        end
        return true, "[0-9] CODE  |  [ESC] CANCEL", "grey"
    end
    if self.netRole == "guest" then
        local myId = COOP.myId(self)
        local pMsg = COOP.interactPlayer(self, myId, self.pos.x, self.pos.y, self.pos.z, self.yaw, false)
        if pMsg == "[E] ENTER 4-DIGIT SAFE CODE" then
            if act then
                self.keypadOpen = true
                self.keypadBuf = ""
                self.keypadErrT = 0
            end
            return true, pMsg, "green"
        end
        if string.sub(pMsg, 1, 8) == "[E] READ" then
            local pfl = OPS.floorForY(self.pos.y)
            if self.notes ~= nil then
                for _, nt in self.notes do
                    if nt.floor == pfl and OPS.dist2(self.pos.x, self.pos.z, nt.x, nt.z) < 1.85 then
                        if act then
                            self.inspectNote = nt
                            OPS.sfxAt(self, "flashClick", self.pos.x, self.pos.z, 4, 0.25, self.pos.y)
                        end
                        return true, pMsg, "grey"
                    end
                end
            end
        end
    end
    return false, "", ""
end

function RaidMod.stepOverlays(self: any, dt: number)
    if (self.keypadErrT or 0) > 0 then
        self.keypadErrT = math.max(0, self.keypadErrT - dt)
    end
    if self.inspectNote ~= nil then
        if OPS.floorForY(self.pos.y) ~= self.inspectNote.floor
            or OPS.dist2(self.pos.x, self.pos.z, self.inspectNote.x, self.inspectNote.z) > 2.45 then
            self.inspectNote = nil
        end
    end
    if self.keypadOpen then
        local sfp = self.cfg.safePos
        if OPS.floorForY(self.pos.y) ~= 2 or self.puz.safeOpen or self.puz.safeCodeOk
            or OPS.dist2(self.pos.x, self.pos.z, sfp.x, sfp.z) > 2.45 then
            self.keypadOpen = false
            self.keypadBuf = ""
        end
    end
end

local function submitKeypadDigit(self: any, d: string)
    if not self.keypadOpen then return end
    if d == "CLR" then
        self.keypadBuf = ""
        return
    elseif d == "CLOSE" then
        self.keypadOpen = false
        self.keypadBuf = ""
        return
    elseif d == "BS" then
        if #self.keypadBuf > 0 then
            self.keypadBuf = string.sub(self.keypadBuf, 1, #self.keypadBuf - 1)
        end
        return
    end
    if #self.keypadBuf >= 4 then return end
    self.keypadBuf ..= d
    OPS.sfxAt(self, "flashClick", self.pos.x, self.pos.z, 5, 0.35, self.pos.y)
    if #self.keypadBuf == 4 then
        if self.keypadBuf == (self.safeCode or "4827") then
            self.keypadOpen = false
            self.keypadBuf = ""
            if self.netRole == "guest" then
                self.guestCodeSeq = (self.guestCodeSeq or 0) + 1
                self.puz.safeCodeOk = true
            else
                self.puz.safeCodeOk = true
                RaidMod.statBump(self, 1, "tasks", 1)
                OPS.playWorldSfx(self, "exitBuzzer", self.cfg.safePos.x, FLOOR_H, self.cfg.safePos.z, 20, 0.45)
            end
            self.netWarnText = "SAFE KEYPAD UNLOCKED!"
            self.netWarnT = 2.4
        else
            self.keypadErrT = 0.9
            self.keypadBuf = ""
            OPS.sfxAt(self, "breakerClunk", self.pos.x, self.pos.z, 8, 0.35, self.pos.y)
        end
    end
end

function RaidMod.handlePlayKey(self: any, key: number): boolean
    local KEY = OPS.KEY
    if self.inspectNote ~= nil then
        if key == KEY.esc or key == KEY.e or key == KEY.w or key == KEY.a or key == KEY.s or key == KEY.d then
            self.inspectNote = nil
            return key == KEY.esc or key == KEY.e
        end
        return false
    end
    if self.keypadOpen then
        if key == KEY.esc or key == KEY.e then
            self.keypadOpen = false
            self.keypadBuf = ""
            return true
        elseif key == KEY.bs then
            submitKeypadDigit(self, "BS")
            return true
        elseif key >= 48 and key <= 57 then
            submitKeypadDigit(self, string.char(key))
            return true
        elseif key >= 320 and key <= 329 then
            submitKeypadDigit(self, string.char(48 + (key - 320)))
            return true
        end
        return false
    end
    if COOP.Voice ~= nil and COOP.Voice.handlePlayKey(self, key) then
        return true
    end
    return false
end

function RaidMod.keypadButtons(self: any): { any }
    if not self.keypadOpen then return {} end
    local w, h = self.size.x, self.size.y
    local cx, cy = w * 0.5, h * 0.52
    local btns: { any } = {}
    local bw, bh, gap = 64, 50, 10
    local startX = cx - (bw * 3 + gap * 2) * 0.5
    local startY = cy - 42
    for n = 1, 9 do
        local col = (n - 1) % 3
        local row = math.floor((n - 1) / 3)
        btns[#btns + 1] = { id = tostring(n), x = startX + col * (bw + gap), y = startY + row * (bh + gap), w = bw, h = bh }
    end
    btns[#btns + 1] = { id = "CLR", x = startX, y = startY + 3 * (bh + gap), w = bw, h = bh }
    btns[#btns + 1] = { id = "0", x = startX + (bw + gap), y = startY + 3 * (bh + gap), w = bw, h = bh }
    btns[#btns + 1] = { id = "CLOSE", x = startX + 2 * (bw + gap), y = startY + 3 * (bh + gap), w = bw, h = bh }
    return btns
end

function RaidMod.handlePlayClick(self: any, x: number, y: number): boolean
    if self.inspectNote ~= nil then
        self.inspectNote = nil
        return true
    end
    if self.keypadOpen then
        for _, b in RaidMod.keypadButtons(self) do
            if x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h then
                submitKeypadDigit(self, b.id)
                return true
            end
        end
        return true
    end
    return false
end

function RaidMod.isRaidMonitorNear(self: any): boolean
    if not self.cfg.coop or self.phase ~= OPS.PHASE.play or self.hidden or self.downed then return false end
    local rmp = self.cfg.raidMonitor
    if rmp == nil or OPS.floorForY(self.pos.y) ~= 1 then return false end
    return OPS.dist2(self.pos.x, self.pos.z, rmp.x, rmp.z) < 3.4
end

function RaidMod.pushWorldTags(self: any, eye: any, pushTag: (number, number, number, string, boolean) -> ())
    if self.phase == OPS.PHASE.play and self.notes ~= nil then
        local pfl = OPS.floorForY(self.pos.y)
        for _, nt in self.notes do
            if nt.floor == pfl and OPS.dist2(eye.x, eye.z, nt.x, nt.z) < 3.6 then
                if not OPS.segmentBlocked3D(self, eye.x, eye.y, eye.z, nt.x, nt.y + 0.12, nt.z) then
                    pushTag(nt.x, nt.y + 0.24, nt.z, nt.kind, false)
                end
            end
        end
    end
end

local function boxHitsCircle(b: any, x: number, z: number, r: number): boolean
    return math.abs(x - b.x) < b.sx * 0.5 + r and math.abs(z - b.z) < b.sz * 0.5 + r
end

local function isSpotFreeBoxes(self: any, cl: any, x: number, z: number, r: number): boolean
    for _, b in self.boxes do
        if b.collide and b.floor == cl.floor then
            local ownWall = math.abs(b.x - cl.pos.x) < 0.72 and math.abs(b.z - cl.pos.z) < 0.72
            if not ownWall and boxHitsCircle(b, x, z, r) then
                return false
            end
        end
    end
    return true
end

local function hasEscapeNeighborBoxes(self: any, cl: any, x: number, z: number): boolean
    local step = 0.52
    return isSpotFreeBoxes(self, cl, x + step, z, 0.42)
        or isSpotFreeBoxes(self, cl, x - step, z, 0.42)
        or isSpotFreeBoxes(self, cl, x, z + step, 0.42)
        or isSpotFreeBoxes(self, cl, x, z - step, 0.42)
end

-- Ensure every locker exit/prompt spot across all maps has clearance to enter & leave cleanly.
function RaidMod.ensureLockerClearance(self: any)
    if self.closets == nil then return end
    for _, cl in self.closets do
        if cl.kind == "locker" and cl.ox ~= nil and cl.tx ~= nil then
            local fx, fz = -cl.ox, -cl.oz
            local tx, tz = cl.tx, cl.tz
            local px, py, pz = cl.pos.x, cl.pos.y, cl.pos.z
            local cands: { { number } } = {
                { px + fx * 0.95, pz + fz * 0.95 },
                { px + fx * 1.15, pz + fz * 1.15 },
                { px + fx * 0.80, pz + fz * 0.80 },
                { px + fx * 1.35, pz + fz * 1.35 },
                { px + fx * 0.95 + tx * 0.48, pz + fz * 0.95 + tz * 0.48 },
                { px + fx * 0.95 - tx * 0.48, pz + fz * 0.95 - tz * 0.48 },
                { px + fx * 1.18 + tx * 0.55, pz + fz * 1.18 + tz * 0.55 },
                { px + fx * 1.18 - tx * 0.55, pz + fz * 1.18 - tz * 0.55 },
                { px + fx * 0.85 + tx * 0.82, pz + fz * 0.85 + tz * 0.82 },
                { px + fx * 0.85 - tx * 0.82, pz + fz * 0.85 - tz * 0.82 },
                { px + fx * 1.45 + tx * 0.45, pz + fz * 1.45 + tz * 0.45 },
                { px + fx * 1.45 - tx * 0.45, pz + fz * 1.45 - tz * 0.45 },
            }
            local chosen: { number }? = nil
            for _, pt in cands do
                if isSpotFreeBoxes(self, cl, pt[1], pt[2], 0.45) and hasEscapeNeighborBoxes(self, cl, pt[1], pt[2]) then
                    chosen = pt
                    break
                end
            end
            if chosen == nil then
                for _, pt in cands do
                    if isSpotFreeBoxes(self, cl, pt[1], pt[2], 0.42) then
                        chosen = pt
                        break
                    end
                end
            end
            if chosen ~= nil then
                cl.exitPos = v3(chosen[1], py, chosen[2])
                cl.prompt = v3(chosen[1], py, chosen[2])
            end
        end
    end
end

-- Runtime exit verification so doLeave can never place the player inside furniture or a boxed pocket.
function RaidMod.pickSafeExit(self: any, cl: any): { x: number, y: number, z: number }
    local ex = cl.exitPos
    local cy = cl.pos.y
    local function canLeaveAt(x: number, z: number): boolean
        if OPS.collide(self, x, z, 0.42, cy) then return false end
        local step = 0.48
        return not OPS.collide(self, x + step, z, 0.42, cy)
            or not OPS.collide(self, x - step, z, 0.42, cy)
            or not OPS.collide(self, x, z + step, 0.42, cy)
            or not OPS.collide(self, x, z - step, 0.42, cy)
    end
    if canLeaveAt(ex.x, ex.z) then
        return ex
    end
    if cl.kind == "locker" and cl.ox ~= nil and cl.tx ~= nil then
        local fx, fz = -cl.ox, -cl.oz
        local tx, tz = cl.tx, cl.tz
        local px, pz = cl.pos.x, cl.pos.z
        for _, dist in { 0.95, 1.18, 1.42, 0.80, 1.65 } do
            for _, lat in { 0, 0.45, -0.45, 0.80, -0.80 } do
                local cx, cz = px + fx * dist + tx * lat, pz + fz * dist + tz * lat
                if canLeaveAt(cx, cz) then
                    return v3(cx, cy, cz)
                end
            end
        end
    end
    for _, rad in { 0.95, 1.25, 1.55, 0.72 } do
        for k = 0, 11 do
            local ang = k * (math.pi / 6)
            local cx, cz = cl.pos.x + math.cos(ang) * rad, cl.pos.z + math.sin(ang) * rad
            if canLeaveAt(cx, cz) then
                return v3(cx, cy, cz)
            end
        end
    end
    if not OPS.collide(self, ex.x, ex.z, 0.42, cy) then
        return ex
    end
    return ex
end

return RaidMod
